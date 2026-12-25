;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
;;; Feature:   ActorServingSupervisorProtocol
;;;
;;; Reusable hardware-adaptive native `:std/actor` serving supervisor primitives:
;;;   - POO `ServingSupervisorPolicy.` (inherits `ActorDispatchPolicy.`)
;;;     deriving coordinator and background distiller shard cardinality from live
;;;     host hardware telemetry (`probe-adaptive-actor-hardware`, zero hardcoded
;;;     core counts) and matching Lean 4 Section D bounds & pressure antitonicity.
;;;   - Native `(spawn-actor thunk '() name #f)` + eager `(actor-local-state)`
;;;     event-driven burst actor (`spawn-event-burst-actor!` /
;;;     `stop-event-burst-actor!`) using `(mailbox-take-deadline! #f)` +
;;;     `(mailbox-take-nonblocking!)` burst drain and immediate `thread-send-fast!`
;;;     sentinel termination (zero timed poll sleeps).
;;;   - Persistent `actor-dispatch-pool` factory for serving supervisors so
;;;     all per-turn RPCs run with zero ephemeral thread spawns and atomic
;;;     pre-enqueue Drain-Before-Stop close ordering.
;;;
;;; Strictly pure Scheme: ZERO C/FFI, ZERO condition variables, ZERO raw mutexes.

(import :std/interface
        :gerbil/runtime/thread
        :std/actor
        :std/error
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def .@ force-object)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-plan/plan
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        "./types.ss"
        "./supervisor.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-os-port-capability host-os-port-processor-count)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export
  ServingSupervisorPolicy.
  compute-adaptive-coordinator-shards
  compute-adaptive-distiller-shards
  resolve-adaptive-serving-mesh-shards
  make-serving-supervisor-dispatch-pool
  (struct-out event-burst-actor)
  spawn-event-burst-actor!
  stop-event-burst-actor!
  (struct-out runtime-adaptive-actor-supervisor-adapter)
  make-adaptive-actor-supervisor-iface)

;; ============================================================================
;; 1. POO Policy & Unbounded Hardware-Adaptive Shard Sizing
;; ============================================================================

(.def (ServingSupervisorPolicy. self [ActorDispatchPolicy.])
  feature-name:                'actor-serving-supervisor-protocol
  max-coordinator-shards:      64
  max-distiller-shards:        32
  event-burst-drain-limit:     64)

(force-object ServingSupervisorPolicy.)

(def (%pressure-multiplier-num (pressure-pct : :fixnum)) => :fixnum
  (cond
   ((fx>= pressure-pct 90) 1)
   ((fx>= pressure-pct 75) 2)
   ((fx>= pressure-pct 50) 3)
   (else 4)))

;; Pure functional sizing matching Lean 4 `adaptiveCoordinatorShards`:
;;   1 <= result <= max(1, max-cap), antitone in `pressure-pct`.
(def (compute-adaptive-coordinator-shards (cores : :fixnum)
                                          (avail-mib : :fixnum)
                                          (pressure-pct : :fixnum)
                                          (max-cap : :fixnum := 64)) => :fixnum
  (let* ((cap       (fxmax 1 max-cap))
         (base-c    (fxmax 1 cores))
         (mem-bound (fxmax 1 (fxquotient (fxmax 0 avail-mib) 256)))
         (raw       (fxmin base-c mem-bound))
         (scaled    (fxquotient (fx* raw (%pressure-multiplier-num pressure-pct)) 4)))
    (fxmin cap (fxmax 1 scaled))))

;; Pure functional sizing matching Lean 4 `adaptiveDistillerShards`:
;;   1 <= result <= adaptiveCoordinatorShards(...).
(def (compute-adaptive-distiller-shards (cores : :fixnum)
                                        (avail-mib : :fixnum)
                                        (pressure-pct : :fixnum)
                                        (max-cap : :fixnum := 64)) => :fixnum
  (let ((c (compute-adaptive-coordinator-shards cores avail-mib pressure-pct max-cap)))
    (fxmax 1 (fxquotient c 2))))

;; Live hardware-adaptive coordinator + distiller shard tuple derived from
;; `probe-adaptive-actor-hardware` (zero hardcoded thread counts).
(def (resolve-adaptive-serving-mesh-shards
       (policy ServingSupervisorPolicy.)
       (hw-opt #f))
  (let* ((hw       (if (adaptive-hardware-sample? hw-opt)
                     (:- hw-opt adaptive-hardware-sample)
                     (probe-adaptive-actor-hardware)))
         (vm-procs (fxmax 1 (host-os-port-processor-count)))
         (cores    (fxmax 1 (fxmin (adaptive-hardware-sample-total-cores hw) vm-procs)))
         (avail    (fxmax 256 (adaptive-hardware-sample-avail-mib hw)))
         (plevel   (adaptive-hardware-sample-pressure-level hw))
         (pressure (cond ((fx>= plevel 2) 90)
                         ((fx= plevel 1)  75)
                         (else            0)))
         (max-c    (fxmax 1 (:- (.@ policy max-coordinator-shards) :fixnum)))
         (max-d    (fxmax 1 (:- (.@ policy max-distiller-shards) :fixnum)))
         (n-coord  (compute-adaptive-coordinator-shards cores avail pressure max-c))
         (n-dist   (fxmin max-d (compute-adaptive-distiller-shards cores avail pressure max-c))))
    (values n-coord n-dist hw)))

;; Factory for a persistent hardware-adaptive `actor-dispatch-pool`
;; owned by a serving supervisor (eliminating per-turn thread spawns).
(def (make-serving-supervisor-dispatch-pool
       (name-prefix : :string)
       (policy ServingSupervisorPolicy.)
       (hw-opt #f))
  => actor-dispatch-pool
  (let ((wopt (if (adaptive-hardware-sample? hw-opt)
                (let-values (((nc _nd _hw) (resolve-adaptive-serving-mesh-shards policy hw-opt)))
                  nc)
                #f)))
    (start-actor-dispatch-pool!
      (string->symbol name-prefix)
      workers: wopt
      policy: policy)))

;; ============================================================================
;; 2. Native Event-Driven Burst Actor (Zero Poll Sleep, Immediate Sentinel Stop)
;; ============================================================================

(def +event-burst-stop-sentinel+ (gensym 'native-event-burst-stop))

(defstruct event-burst-actor
  ((thread    : :t)
   (stop-flag : :t)      ;; atomic-fxbox (0=open, 1=stopping)
   (processed : :t)      ;; atomic-fxbox
   (bursts    : :t))     ;; atomic-fxbox
  final: #t)

(def (spawn-event-burst-actor!
       (name : :t)
       (on-msg! : :procedure)
       actor-host:    (actor-host : :t := #f)
       register-name: (register-name : :t := #f)
       burst-limit:   (burst-limit : :fixnum := 64))
  => event-burst-actor
  (let* ((ready     (make-completion 'native-event-burst-ready))
         (stop-b    (make-atomic-fxbox 0))
         (proc-b    (make-atomic-fxbox 0))
         (burst-b   (make-atomic-fxbox 0))
         (blim      (fxmax 1 burst-limit))
         (run-loop
          (lambda ()
            (actor-local-state)
            (when (and actor-host (string? register-name))
              (ActorHost-register! (:- actor-host ActorHost) (:- register-name :string)))
            (completion-try-post! ready #t)
            (let outer ()
              (let ((first-msg (mailbox-take-deadline! #f)))
                (unless (eq? first-msg +event-burst-stop-sentinel+)
                  (atomic-fxbox-fetch-add! burst-b 1 (memory-order relaxed))
                  (let drain ((msg first-msg) (n 0))
                    (unless (eq? msg +event-burst-stop-sentinel+)
                      (with-catch
                        (lambda (e)
                          (display (string-append "[event-burst-actor] on-msg! fault: "
                                                  (error-message e) "\n")
                                   (host-console-error-port)))
                        (lambda () (on-msg! msg)))
                      (atomic-fxbox-fetch-add! proc-b 1 (memory-order relaxed))
                      (if (fx< n blim)
                        (let ((nxt (mailbox-take-nonblocking!)))
                          (if (eq? nxt mailbox-empty)
                            (outer)
                            (drain nxt (fx+ n 1))))
                        (outer)))))))))
         (th (spawn-actor
               (lambda ()
                 (if actor-host
                   (parameterize ((current-actor-host actor-host))
                     (run-loop))
                   (run-loop)))
               '() name #f)))
    (completion-wait! ready)
    (make-event-burst-actor th stop-b proc-b burst-b)))

(def (stop-event-burst-actor! (act : event-burst-actor)) => :void
  (using (a act :- event-burst-actor)
    (when (fx= (atomic-fxbox-swap! a.stop-flag 1 (memory-order acquire-release)) 0)
      (with-catch
        (lambda (_e) (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 14 1))
        (lambda () (thread-send-fast! a.thread +event-burst-stop-sentinel+))))
    (with-catch
      (lambda (_e) (telemetry-sink-record-slot! default-adaptive-actor-telemetry-sink 14 1))
      (lambda () (host-thread-join! a.thread))))
  (void))

(defstruct runtime-adaptive-actor-supervisor-adapter () final: #t)

(defmethod {start-supervisor! runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self)
    (start-adaptive-actor-supervisor!)))

(defmethod {stop-supervisor! runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self sup)
    (stop-adaptive-actor-supervisor! sup)))

(defmethod {supervisor-closed? runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self sup)
    (adaptive-actor-supervisor-closed? sup)))

(defmethod {supervisor-stats runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self sup)
    (adaptive-actor-supervisor-stats sup)))

(defmethod {dispatch-call! runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self sup payload)
    (adaptive-actor-dispatch-call! sup payload)))

(defmethod {dispatch-batch! runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self sup payloads)
    (adaptive-actor-dispatch-batch! sup payloads)))

(defmethod {compute-coordinator-shards runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self cores avail-mib pressure-pct max-cap)
    (compute-adaptive-coordinator-shards cores avail-mib pressure-pct max-cap)))

(defmethod {compute-distiller-shards runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self cores avail-mib pressure-pct max-cap)
    (compute-adaptive-distiller-shards cores avail-mib pressure-pct max-cap)))

(defmethod {spawn-event-burst-actor! runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self name handler)
    (spawn-event-burst-actor! name handler)))

(defmethod {stop-event-burst-actor! runtime-adaptive-actor-supervisor-adapter}
  (lambda (_self actor)
    (stop-event-burst-actor! actor)))

(def (make-adaptive-actor-supervisor-iface)
  (AdaptiveActorSupervisorIface (make-runtime-adaptive-actor-supervisor-adapter)))
