;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/span-serving-actors/actor
;;; Feature:   ActorServingSupervisorProtocol
;;;
;;; Native `:std/actor` (`spawn-actor` + eager `actor-local-state`) supervisor
;;; facade for the entropy-driven span-first continuation serving kernel.
;;; Turn execution lives in `span-serving-turn-exec.ss` (`<= 650L` per module).

(import "./types.ss"
        :gerbil/runtime/thread
        :std/actor
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def force-object)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        ./effects.ss
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/epistemic-collapse/features/serving-regime-mop/engine
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/supervisor
        ./turn-exec.ss)

(export
        (interface-out SpanServingActorsIface)
        make-span-serving-actors-iface
  proto:/kontinuum-span-kernel
  (struct-out span-kernel-supervisor)
  (struct-out span-turn-request)
  start-span-kernel-supervisor!
  stop-span-kernel-supervisor!
  span-kernel-supervisor-closed?
  span-kernel-supervisor-stats
  span-kernel-call
  execute-span-turn-actor!
  serve-span-turn-via-actor!
  default-span-kernel-telemetry-sink
  SpanKernelTelemetryCollector.
  span-kernel-telemetry-snapshot
  reset-span-kernel-telemetry!
  span-kernel-fault-count
  reset-span-kernel-fault-count!)

;; ============================================================================
;; 1. Telemetry Collector & Snapshot
;; ============================================================================

(.def (SpanKernelTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'span-serving-actor-kernel-telemetry
  implementation-name: 'still-slab-backed-span-actor-kernel-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-span-kernel-telemetry-sink)
(force-object SpanKernelTelemetryCollector.)

(def %span-kernel-faults (make-atomic-fxbox 0))
(def (span-kernel-fault-count) => :fixnum
  (atomic-fxbox-ref %span-kernel-faults (memory-order acquire)))
(def (reset-span-kernel-fault-count!) => :void
  (atomic-fxbox-set! %span-kernel-faults 0 (memory-order release)) (void))
(def (%span-kernel-step! thunk) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %span-kernel-faults 1 (memory-order relaxed))
      (void))
    (lambda () (thunk) (void))))

(def (reset-span-kernel-telemetry!) => :void
  (telemetry-sink-reset! default-span-kernel-telemetry-sink)
  (void))

(def (span-kernel-telemetry-snapshot)
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-span-kernel-telemetry-sink idx)))
                s))))
    (list (cons 'turns-completed    (rd 0))
          (cons 'turns-r0-hit       (rd 1))
          (cons 'turns-aborted      (rd 2))
          (cons 'r0-tokens          (rd 3))
          (cons 'r1-forced-tokens   (rd 4))
          (cons 'r2-draft-accepted  (rd 5))
          (cons 'r3-neural-tokens   (rd 6))
          (cons 'gpu-waves          (rd 7))
          (cons 'mcde-depth-exits   (rd 8))
          (cons 'actor-forks        (rd 9))
          (cons 'pressure-parks     (rd 10))
          (cons 'cold-novelty-turns (rd 11)))))

;; ============================================================================
;; 2. Native `:std/actor` Supervisor Lifecycle (`spawn-actor` + `actor-local-state`)
;; ============================================================================

(def (span-kernel-supervisor-stats (sup : span-kernel-supervisor))
  (using (sp sup :- span-kernel-supervisor)
    `((protocol . ,proto:/kontinuum-span-kernel)
      (closed? . ,(span-kernel-supervisor-closed? sup))
      (active-turns . ,(atomic-fxbox-ref sp.active-turns-b (memory-order acquire)))
      (active-children . ,(atomic-fxbox-ref sp.active-children-b (memory-order acquire)))
      (lease-conserved? . ,(lease-ledger-conserved? sp.lease-ledger))
      (lease-active-count . ,(lease-ledger-active-count sp.lease-ledger))
      (backbone-safe? . ,(epistemic-backbone-all-engines-safe? sp.backbone))
      (adaptive-actor-pool . ,(if (adaptive-actor-supervisor? sp.adaptive-pool)
                                (adaptive-actor-supervisor-stats sp.adaptive-pool)
                                '()))
      (telemetry . ,(span-kernel-telemetry-snapshot)))))

(def (start-span-kernel-supervisor!
       total-4d-vec:     (tot-vec-opt #f)
       lease-policy:     (lpol LeasePolicyBase.)
       backbone:         (bb-opt #f)
       admission-policy: (apol SpanServingAdmissionPolicyBase.)
       adaptive-policy:  (asap-pol AdaptiveActorPolicy.))
  => span-kernel-supervisor
  (let* ((hw      (probe-adaptive-actor-hardware))
         (apool   (start-adaptive-actor-supervisor! policy: asap-pol hardware-sample: hw))
         (aplan   (adaptive-actor-supervisor-plan apool))
         (tot-vec (or tot-vec-opt
                      (list (fxmax 4096 (adaptive-hardware-sample-avail-mib hw))
                            8333
                            35000
                            (fxmax 16 (adaptive-actor-plan-max-inflight aplan)))))
         (ledger  (make-lease-ledger tot-vec lpol #f 'span-kernel-4d))
         (lif     (cast LeaseLedgerIface ledger))
         (bb      (if (epistemic-execution-backbone? bb-opt) bb-opt (epistemic-backbone-create)))
         (sup     (make-span-kernel-supervisor
                    ledger lif bb apol
                    (make-atomic-fxbox 0)
                    (make-atomic-fxbox 0)
                    (make-atomic-fxbox 0)
                    apool
                    #f))
         (ready   (make-completion 'span-kernel-supervisor-ready))
         (th      (spawn-actor
                    (lambda ()
                      (actor-local-state)
                      (completion-try-post! ready #t)
                      (let serve ()
                        (<- protocol: proto:/kontinuum-span-kernel
                            (['health]
                             (--> `((status . "ok")
                                    (protocol . ,proto:/kontinuum-span-kernel)
                                    (closed? . ,(span-kernel-supervisor-closed? sup))
                                    (lease-conserved? . ,(lease-ledger-conserved? ledger))
                                    (backbone-safe? . ,(epistemic-backbone-all-engines-safe? bb))
                                    (adaptive-actor-pool . ,(adaptive-actor-supervisor-stats apool))))
                             (serve))
                            (['stats]
                             (--> (span-kernel-supervisor-stats sup))
                             (serve))
                            (['serve-turn treq]
                             (let* ((in-reply @envelope)
                                    (req-obj  (:- treq span-turn-request))
                                    (dispatched
                                     (adaptive-actor-dispatch-cast!
                                       apool
                                       (lambda ()
                                         (with-catch
                                           (lambda (ex)
                                             (%span-kernel-step!
                                               (lambda ()
                                                 (send-reply! (make-actor-fault-reply 0 1 ex) in-reply))))
                                           (lambda ()
                                             (let ((receipt (execute-span-turn-actor! sup req-obj)))
                                               (send-reply! receipt in-reply)))))
                                       context: (list (cons 'req-id (span-turn-request-req-id req-obj))))))
                               (when (actor-backpressure-shed? dispatched)
                                 (%span-kernel-step! (lambda () (send-reply! dispatched in-reply)))))
                             (serve))
                            ('stop
                             (when (fx= (atomic-fxbox-swap! (span-kernel-supervisor-closed-b sup) 1 (memory-order acquire-release)) 0)
                               (stop-adaptive-actor-supervisor! apool)
                               (lease-ledger-close! ledger))
                             (--> 'stopped)))))
                    '() 'kontinuum-span-kernel-supervisor #f)))
    (completion-wait! ready)
    (set! (span-kernel-supervisor-peer sup) (LocalActor th))
    sup))

(def (span-kernel-call (sup : span-kernel-supervisor) msg timeout: (timeo : :real := 30.0))
  (let ((peer (span-kernel-supervisor-peer sup)))
    (unless peer (error "span-kernel-supervisor peer not initialized"))
    (actor-direct-call (:- peer Peer) msg proto:/kontinuum-span-kernel timeout: timeo)))

(def (stop-span-kernel-supervisor! (sup : span-kernel-supervisor)) => :boolean
  (if (fx= (atomic-fxbox-swap! (span-kernel-supervisor-closed-b sup) 1 (memory-order acquire-release)) 0)
    (begin
      (%span-kernel-step! (lambda () (span-kernel-call sup 'stop timeout: 5.0)))
      (let ((apool (span-kernel-supervisor-adaptive-pool sup)))
        (when (adaptive-actor-supervisor? apool)
          (stop-adaptive-actor-supervisor! apool)))
      (lease-ledger-close! (span-kernel-supervisor-lease-ledger sup))
      #t)
    #f))

(def (serve-span-turn-via-actor! (sup : span-kernel-supervisor)
                                 (treq : span-turn-request)
                                 timeout: (timeo : :real := 60.0))
  => span-turn-receipt
  (:- (span-kernel-call sup (list 'serve-turn treq) timeout: timeo) span-turn-receipt))

(defstruct %span-serving-actors-adapter () final: #t)

(defmethod {reset-effects-metrics! %span-serving-actors-adapter}
  (lambda (_self) (reset-serving-effects-metrics!)))
(defmethod {effects-metrics %span-serving-actors-adapter}
  (lambda (_self) (serving-effects-metrics)))
(defmethod {evaluate-entropy-gate %span-serving-actors-adapter}
  (lambda (_self req) (evaluate-entropy-gate req)))
(defmethod {reset-actor-telemetry! %span-serving-actors-adapter}
  (lambda (_self) (reset-span-kernel-telemetry!)))
(defmethod {actor-telemetry-snapshot %span-serving-actors-adapter}
  (lambda (_self) (span-kernel-telemetry-snapshot)))
(defmethod {start-supervisor! %span-serving-actors-adapter}
  (lambda (_self) (start-span-kernel-supervisor!)))
(defmethod {supervisor-stats %span-serving-actors-adapter}
  (lambda (_self sup) (span-kernel-supervisor-stats sup)))
(defmethod {serve-turn! %span-serving-actors-adapter}
  (lambda (_self sup treq timeout-s)
    (serve-span-turn-via-actor! sup treq timeout: timeout-s)))
(defmethod {stop-supervisor! %span-serving-actors-adapter}
  (lambda (_self sup) (stop-span-kernel-supervisor! sup)))

(def (make-span-serving-actors-iface)
  (SpanServingActorsIface (make-%span-serving-actors-adapter)))
