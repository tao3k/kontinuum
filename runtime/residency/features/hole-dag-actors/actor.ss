;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
;;; Feature:   ActorServingSupervisorProtocol
;;;
;;; Native `:std/actor` (`spawn-actor` + eager `actor-local-state`) supervisor
;;; facade for the Space-Like M-Cone parallel hole-filling kernel:
;;;   - Eliminates per-turn thread spawns via a persistent hardware-adaptive
;;;     `actor-dispatch-pool` (`actor-dispatch-pool-submit-reply!`).
;;;   - Closes the pre-increment `active-turns-b == 0` premature drain race by
;;;     completing 4-step Drain-Before-Stop (`actor-dispatch-pool-close!`)
;;;     before closing the lease ledger and epistemic backbone.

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
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        ./effects.ss
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
        ./turn-exec.ss)

(export
        (interface-out HoleDagActorsIface)
        make-hole-dag-actors-iface
  proto:/kontinuum-mcone-hole
  (struct-out mcone-hole-supervisor)
  (struct-out mcone-turn-request)
  start-mcone-hole-supervisor!
  stop-mcone-hole-supervisor!
  mcone-hole-supervisor-closed?
  mcone-hole-supervisor-stats
  mcone-supervisor-trigger-dred-invalidation!
  mcone-hole-call
  execute-mcone-turn-actor!
  serve-mcone-turn-via-actor!
  default-mcone-actor-telemetry-sink
  MConeHoleActorTelemetryCollector.
  mcone-actor-telemetry-snapshot
  reset-mcone-actor-telemetry!
  mcone-hole-teardown-fault-count
  reset-mcone-hole-teardown-fault-count!)

;; ============================================================================
;; 1. Telemetry Collector & Snapshot
;; ============================================================================

(.def (MConeHoleActorTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'mcone-hole-actor-kernel-telemetry
  implementation-name: 'still-slab-backed-mcone-hole-actor-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-mcone-actor-telemetry-sink)
(force-object MConeHoleActorTelemetryCollector.)

(def %mcone-hole-teardown-faults (make-atomic-fxbox 0))
(def (mcone-hole-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %mcone-hole-teardown-faults (memory-order acquire)))
(def (reset-mcone-hole-teardown-fault-count!) => :void
  (atomic-fxbox-set! %mcone-hole-teardown-faults 0 (memory-order release)) (void))

(def (reset-mcone-actor-telemetry!) => :void
  (telemetry-sink-reset! default-mcone-actor-telemetry-sink)
  (void))

(def (mcone-actor-telemetry-snapshot)
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-mcone-actor-telemetry-sink idx)))
                s))))
    (list (cons 'turns-completed        (rd 0))
          (cons 'pure-skeleton-turns    (rd 1))
          (cons 'turns-aborted          (rd 2))
          (cons 'turns-dred-invalidated (rd 3))
          (cons 'holes-committed        (rd 4))
          (cons 'coalesced-waves        (rd 5))
          (cons 'holes-coalesced-total  (rd 6))
          (cons 'bitplane-msb-certified (rd 7))
          (cons 'actor-branch-forks     (rd 8))
          (cons 'refinement-verified    (rd 9))
          (cons 'refinement-failed      (rd 10)))))

;; ============================================================================
;; 2. Native `:std/actor` Supervisor Lifecycle + Pre-Enqueue Drain-Before-Stop
;; ============================================================================

(def (mcone-hole-supervisor-stats (sup : mcone-hole-supervisor))
  (using (sp sup :- mcone-hole-supervisor)
    (let ((dpool sp.dispatch-pool))
      (list (cons 'protocol            proto:/kontinuum-mcone-hole)
            (cons 'closed?             (mcone-hole-supervisor-closed? sup))
            (cons 'active-turns        (atomic-fxbox-ref sp.active-turns-b (memory-order acquire)))
            (cons 'active-hole-actors  (atomic-fxbox-ref sp.active-holes-b (memory-order acquire)))
            (cons 'lease-conserved?    (lease-ledger-conserved? sp.lease-ledger))
            (cons 'backbone-safe?      (epistemic-backbone-all-engines-safe? sp.backbone))
            (cons 'dred-epoch          (epistemic-backbone-dred-epoch sp.backbone))
            (cons 'dispatch-workers    (if (actor-dispatch-pool? dpool)
                                         (actor-dispatch-pool-worker-count
                                           (:- dpool actor-dispatch-pool))
                                         0))))))

(def (%mcone-supervisor-close-resources! (sup : mcone-hole-supervisor)) => :void
  ;; 1. Drain persistent dispatch pool FIRST (closes pre-increment active-turns race).
  ;; 2. Wait on any direct `execute-mcone-turn-actor!` active turns via completion.
  ;; 3. Exact-once ledger & backbone close.
  (using (sp sup :- mcone-hole-supervisor)
    (let ((dpool sp.dispatch-pool))
      (when (actor-dispatch-pool? dpool)
        (actor-dispatch-pool-close! (:- dpool actor-dispatch-pool))))
    (when (fx= (atomic-fxbox-ref sp.active-turns-b (memory-order acquire)) 0)
      (completion-try-post! sp.drain-comp #t))
    (completion-wait! sp.drain-comp)
    (when (fx= (atomic-fxbox-swap! sp.resources-closed-b 1 (memory-order acquire-release)) 0)
      (lease-ledger-close! sp.lease-ledger)
      (epistemic-backbone-close! sp.backbone)))
  (void))

(def (start-mcone-hole-supervisor!
       uma-cap-mib:    (uma-mib : :fixnum := 16384)
       vsync-cap-us:   (vsync-us : :fixnum := 8333)
       thermal-cap-mw: (thermal-mw : :fixnum := 35000)
       slot-cap:       (slots : :fixnum := 16)
       backbone:       (bb-opt #f)
       policy:         (pol MConeBatchAdmissionPolicy.))
  => mcone-hole-supervisor
  (let* ((ledger   (make-lease-ledger (list uma-mib vsync-us thermal-mw slots) LeasePolicyBase. #f 'mcone-hole-4d))
         (l-iface  (cast LeaseLedgerIface ledger))
         (bb       (if (epistemic-execution-backbone? bb-opt) bb-opt (epistemic-backbone-create)))
         (creg     (make-parked-continuation-registry))
         (dpool    (make-serving-supervisor-dispatch-pool "mcone-hole-turn"))
         (sup      (make-mcone-hole-supervisor
                     ledger l-iface bb pol creg
                     (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                     (make-atomic-fxbox 0) (make-atomic-fxbox 0)
                     (make-completion 'mcone-hole-drain)
                     dpool
                     #f))
         (ready    (make-completion 'mcone-hole-supervisor-ready))
         (th       (spawn-actor
                     (lambda ()
                       (actor-local-state)
                       (completion-try-post! ready #t)
                       (let serve ()
                         (<- protocol: proto:/kontinuum-mcone-hole
                             (['stats]
                              (--> (mcone-hole-supervisor-stats sup))
                              (serve))
                             (['serve-mcone-turn treq]
                              (if (mcone-hole-supervisor-closed? sup)
                                (begin
                                  (--> (execute-mcone-turn-actor! sup (:- treq mcone-turn-request)))
                                  (serve))
                                (let ((in-reply @envelope))
                                  (actor-dispatch-pool-submit-reply!
                                    dpool in-reply
                                    (lambda () (execute-mcone-turn-actor! sup (:- treq mcone-turn-request)))
                                    on-error: (lambda (e) (list 'error (error-message e)))
                                    closed-reply: (list 'error "mcone-supervisor-closed"))
                                  (serve))))
                             ('stop
                              (atomic-fxbox-swap! (mcone-hole-supervisor-closed-b sup) 1 (memory-order acquire-release))
                              (%mcone-supervisor-close-resources! sup)
                              (--> 'stopped)))))
                     '() 'kontinuum-mcone-hole-supervisor #f)))
    (completion-wait! ready)
    (set! (mcone-hole-supervisor-peer sup) (LocalActor th))
    sup))

(def (mcone-hole-call (sup : mcone-hole-supervisor) msg timeout: (timeo : :real := 30.0))
  (let ((peer (mcone-hole-supervisor-peer sup)))
    (unless peer (error "mcone-hole-supervisor peer not initialized"))
    (actor-direct-call (:- peer Peer) msg proto:/kontinuum-mcone-hole timeout: timeo)))

(def (serve-mcone-turn-via-actor! (sup : mcone-hole-supervisor)
                                  (treq : mcone-turn-request)
                                  timeout: (timeo : :real := 60.0))
  => mcone-turn-receipt
  (:- (mcone-hole-call sup (list 'serve-mcone-turn treq) timeout: timeo) mcone-turn-receipt))

(def (stop-mcone-hole-supervisor! (sup : mcone-hole-supervisor)) => :boolean
  (if (fx= (atomic-fxbox-swap! (mcone-hole-supervisor-closed-b sup) 1 (memory-order acquire-release)) 0)
    (begin
      (with-catch
        (lambda (_e)
          (atomic-fxbox-fetch-add! %mcone-hole-teardown-faults 1 (memory-order relaxed))
          (void))
        (lambda () (mcone-hole-call sup 'stop timeout: 5.0)))
      (%mcone-supervisor-close-resources! sup)
      #t)
    (begin
      (%mcone-supervisor-close-resources! sup)
      #f)))

(defstruct %hole-dag-actors-adapter () final: #t)

(defmethod {reset-effects-metrics! %hole-dag-actors-adapter}
  (lambda (_self) (reset-hole-dag-effects-metrics!)))
(defmethod {effects-metrics %hole-dag-actors-adapter}
  (lambda (_self) (hole-dag-effects-metrics)))
(defmethod {reset-actor-telemetry! %hole-dag-actors-adapter}
  (lambda (_self) (reset-mcone-actor-telemetry!)))
(defmethod {actor-telemetry-snapshot %hole-dag-actors-adapter}
  (lambda (_self) (mcone-actor-telemetry-snapshot)))
(defmethod {start-supervisor! %hole-dag-actors-adapter}
  (lambda (_self uma-mib vsync-us)
    (start-mcone-hole-supervisor! uma-cap-mib: uma-mib vsync-cap-us: vsync-us)))
(defmethod {supervisor-closed? %hole-dag-actors-adapter}
  (lambda (_self sup) (mcone-hole-supervisor-closed? sup)))
(defmethod {supervisor-stats %hole-dag-actors-adapter}
  (lambda (_self sup) (mcone-hole-supervisor-stats sup)))
(defmethod {serve-turn! %hole-dag-actors-adapter}
  (lambda (_self sup treq timeout-s)
    (serve-mcone-turn-via-actor! sup treq timeout: timeout-s)))
(defmethod {stop-supervisor! %hole-dag-actors-adapter}
  (lambda (_self sup) (stop-mcone-hole-supervisor! sup)))

(def (make-hole-dag-actors-iface)
  (HoleDagActorsIface (make-%hole-dag-actors-adapter)))
