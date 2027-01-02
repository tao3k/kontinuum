;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/actor
;;; Feature:   ActorServingSupervisorProtocol
;;;
;;; Native `:std/actor` (`spawn-actor` + eager `actor-local-state`) supervisor
;;; facade for the progressive bit-plane decoding, MoE interval pruning, and
;;; online symbolic fast-weight distillation kernel:
;;;   - Eliminates all 3 per-request thread spawns (`serve-turn`, `distill-rule`,
;;;     `distill-observation`) via a persistent hardware-adaptive
;;;     `actor-dispatch-pool`.
;;;   - Gates supervisor startup on an explicit `sup-ready` completion barrier.
;;;   - Executes strict 4-step Drain-Before-Stop before closing the lease ledger
;;;     and owned child M-Cone supervisor.

(import "./types.ss"
        :gerbil/runtime/thread
        :std/actor
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        ./effects.ss
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/store
        :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/actor
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
        ./turn-exec.ss)

(export
        (interface-out BitplaneFastweightActorsIface)
        make-bitplane-fastweight-actors-iface
  proto:/kontinuum-bitplane-fastweight
  (struct-out bitplane-fw-kernel-supervisor)
  (struct-out bitplane-fw-turn-request)
  start-bitplane-fw-kernel-supervisor!
  stop-bitplane-fw-kernel-supervisor!
  bitplane-fw-kernel-supervisor-closed?
  bitplane-fw-kernel-supervisor-stats
  bitplane-fw-supervisor-distill-rule!
  bitplane-fw-supervisor-distill-observation!
  execute-bitplane-fw-distill-observation!
  bitplane-fw-supervisor-match-fastweight
  bitplane-fw-supervisor-trigger-dred-invalidation!
  start-bitplane-fastweight-supervisor!
  stop-bitplane-fastweight-supervisor!
  bitplane-fastweight-supervisor-closed?
  bitplane-fastweight-supervisor-stats
  bitplane-fastweight-supervisor-distill-observation!
  bitplane-fastweight-supervisor-trigger-dred-invalidation!
  bitplane-fastweight-supervisor-obs-count
  bitplane-fw-kernel-call
  execute-bitplane-fw-turn-actor!
  serve-bitplane-fw-turn-via-actor!
  default-bitplane-fw-actor-telemetry-sink
  BitPlaneFastWeightActorCollector.
  bitplane-fw-actor-telemetry-snapshot
  reset-bitplane-fw-actor-telemetry! bitplane-fastweight-actor-fault-count reset-bitplane-fastweight-actor-fault-count!)

(def *bitplane-fastweight-actor-fault-count* (make-atomic-fxbox 0))
(def (bitplane-fastweight-actor-fault-count) => :fixnum (atomic-fxbox-ref *bitplane-fastweight-actor-fault-count* (memory-order acquire)))
(def (reset-bitplane-fastweight-actor-fault-count!) => :void (atomic-fxbox-set! *bitplane-fastweight-actor-fault-count* 0 (memory-order release)) (void))
(def (%bitplane-fastweight-actor-record-fault! _e) (atomic-fxbox-fetch-add! *bitplane-fastweight-actor-fault-count* 1 (memory-order relaxed)) (void))

;; ============================================================================
;; 1. Telemetry Collector & Snapshot
;; ============================================================================

(.def (BitPlaneFastWeightActorCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'bitplane-fastweight-actor-telemetry
  implementation-name: 'still-slab-backed-bitplane-fastweight-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-bitplane-fw-actor-telemetry-sink)

(def (reset-bitplane-fw-actor-telemetry!) => :void
  (telemetry-sink-reset! default-bitplane-fw-actor-telemetry-sink)
  (void))

(def (bitplane-fw-actor-telemetry-snapshot) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-bitplane-fw-actor-telemetry-sink idx))) s))))
    `((turns-completed . ,(rd 0)) (fastweight-full-hits . ,(rd 1)) (fastweight-mcone-hits . ,(rd 2))
      (progressive-turns . ,(rd 3)) (turns-aborted . ,(rd 4)) (dred-invalidations . ,(rd 5))
      (msb-skips-total . ,(rd 6)) (lsb-upgrades-total . ,(rd 7)) (moe-pruned-total . ,(rd 8))
      (local-exits-total . ,(rd 9)) (lane-b-distillations . ,(rd 10))
      (refinement-ok . ,(rd 11)) (refinement-fail . ,(rd 12)))))

;; ============================================================================
;; 2. Native `:std/actor` Supervisor Lifecycle + Persistent Dispatch Pool
;; ============================================================================

(def (start-bitplane-fw-kernel-supervisor! (backbone :? epistemic-execution-backbone := #f)
                                      (mcone-sup :? mcone-hole-supervisor := #f)
                                      (lease-totals : :list := '(65536 65536 4096 1024)))
  => bitplane-fw-kernel-supervisor
  (let-values (((fw-iface fw-raw) (make-symbolic-fastweight-store-iface)))
    (let* ((bb        (or backbone (epistemic-backbone-create)))
           (creg      (make-parked-continuation-registry))
           (ms        (or mcone-sup (start-mcone-hole-supervisor! backbone: bb)))
           (owns-m?   (not mcone-sup))
           (ledger    (make-lease-ledger lease-totals LeasePolicyBase. #f 'bitplane-fastweight-lease))
           (lg-if     (cast LeaseLedgerIface ledger))
           (pruner    (make-interval-moe-pruner-iface))
           (dpool     (make-serving-supervisor-dispatch-pool "bitplane-fastweight-worker"))
           (sup-box   (make-atomic-box #f))
           (sup-ready (make-completion 'bitplane-fastweight-sup-published))
           (ready-c   (make-completion 'bitplane-fastweight-sup-ready))
           (th
            (spawn-actor
              (lambda ()
                (actor-local-state)
                (completion-try-post! ready-c #t)
                (completion-wait! sup-ready)
                (let ((sp (:- (atomic-box-ref sup-box (memory-order acquire)) bitplane-fw-kernel-supervisor)))
                  (let loop ()
                    (<- protocol: proto:/kontinuum-bitplane-fastweight
                        (['serve-turn treq]
                         (let ((in-env @envelope))
                           (actor-dispatch-pool-submit-reply!
                             dpool in-env
                             (lambda ()
                               (execute-bitplane-fw-turn-actor!
                                 sp (:- treq bitplane-fw-turn-request)))
                             on-error: (lambda (e) (list 'error (error-message e)))
                             closed-reply: (list 'error "supervisor-closed")))
                         (loop))
                        (['distill-rule rule proposer endorser root-valid?]
                         (let ((in-env @envelope))
                           (actor-dispatch-pool-submit-reply!
                             dpool in-env
                             (lambda ()
                               (%run-lane-b-distill-rule!
                                 sp (:- rule symbolic-fast-weight-rule)
                                 (:- proposer :fixnum)
                                 (:- endorser :fixnum)
                                 (and root-valid? #t)))
                             on-error: (lambda (_e) (cons #f 'distill-error))
                             closed-reply: (cons #f 'supervisor-closed)))
                         (loop))
                        (['distill-observation reg prompt out cmask prop endr]
                         (let ((in-env @envelope))
                           (actor-dispatch-pool-submit-reply!
                             dpool in-env
                             (lambda ()
                               (%run-lane-b-distill-observation!
                                 sp (:- reg :symbol)
                                 (:- prompt :string)
                                 (:- out :string)
                                 (:- cmask :fixnum)
                                 (:- prop :fixnum)
                                 (:- endr :fixnum)))
                             on-error: (lambda (_e) (cons #f 'distill-error))
                             closed-reply: (cons #f 'supervisor-closed)))
                         (loop))
                        (['trigger-dred cone-mask]
                         (let* ((new-ep
                                  (let cas ()
                                    (let* ((cur (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp dred-epoch-slot acquire) :fixnum))
                                           (nxt (fx+ cur 1)))
                                      (if (fx= (:- (struct-atomic-cas! bitplane-fw-kernel-supervisor sp dred-epoch-slot cur nxt acquire-release) :fixnum) cur)
                                        nxt (cas)))))
                                (cm (:- cone-mask :fixnum)))
                           (let cas ()
                             (let ((prev-m (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp inv-cone-slot acquire) :fixnum)))
                               (unless (fx= (:- (struct-atomic-cas! bitplane-fw-kernel-supervisor sp inv-cone-slot prev-m (fxior prev-m cm) acquire-release) :fixnum) prev-m)
                                 (cas))))
                           (epistemic-backbone-on-supersession! bb)
                           (using (fw fw-iface :- SymbolicFastWeightStoreIface)
                             (fw.invalidate-cone! new-ep cm))
                           (let ((cs (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp active-coalescers-slot acquire) :list)))
                             (let ((aborted-n 0))
                               (for-each
                                 (lambda (c)
                                   (set! aborted-n
                                         (fx+ aborted-n
                                              (lsb-coalescer-abort-all! (:- c lsb-plane-coalescer)))))
                                 cs)
                               (telemetry-sink-record-slot! default-bitplane-fw-actor-telemetry-sink 5 1)
                               (--> (cons new-ep aborted-n))))
                           (loop)))
                        (['stats]
                         (let ((rc (using (fw fw-iface :- SymbolicFastWeightStoreIface)
                                     (fw.rule-count))))
                           (--> `((dred-epoch       . ,(:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp dred-epoch-slot acquire) :fixnum))
                                  (inv-cone-mask    . ,(:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp inv-cone-slot acquire) :fixnum))
                                  (fastweight-rules . ,rc)
                                  (turns-processed  . ,(:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp turns-slot acquire) :fixnum))
                                  (dispatch-workers . ,(actor-dispatch-pool-worker-count dpool))
                                  (lease-conserved? . ,(lease-ledger-conserved? ledger)))))
                         (loop))
                        (['shutdown]
                         (actor-dispatch-pool-close! dpool)
                         (struct-atomic-fx-set! bitplane-fw-kernel-supervisor sp closed-slot 1 release)
                         (--> 'shutdown-ok))))))
              '() 'kontinuum-bitplane-fastweight-supervisor #f))
           (peer (LocalActor th))
           (sup  (make-bitplane-fw-kernel-supervisor
                   peer th fw-iface fw-raw pruner lg-if ledger bb creg ms owns-m?
                   1 0 '() '() 0 0 dpool)))
      (atomic-box-compare-and-swap! sup-box #f sup (memory-order release))
      (completion-try-post! sup-ready #t)
      (completion-wait! ready-c)
      sup)))

(def (bitplane-fw-kernel-call (sup : bitplane-fw-kernel-supervisor) msg (timeout-s : :real := 15.0))
  (actor-direct-call (:- (bitplane-fw-kernel-supervisor-peer sup) Peer)
                            msg proto:/kontinuum-bitplane-fastweight
                            timeout: timeout-s))

(def (stop-bitplane-fw-kernel-supervisor! (sup : bitplane-fw-kernel-supervisor)) => :void
  (unless (bitplane-fw-kernel-supervisor-closed? sup)
    (let ((dpool (bitplane-fw-kernel-supervisor-dispatch-pool sup)))
      (when (actor-dispatch-pool? dpool)
        (actor-dispatch-pool-close! (:- dpool actor-dispatch-pool))))
    (with-catch %bitplane-fastweight-actor-record-fault!
                (lambda () (bitplane-fw-kernel-call sup ['shutdown] 5.0)))
    (struct-atomic-fx-set! bitplane-fw-kernel-supervisor sup closed-slot 1 release)
    (lease-ledger-close! (bitplane-fw-kernel-supervisor-lease-ledger-raw sup))
    (when (bitplane-fw-kernel-supervisor-owns-mcone-sup? sup)
      (stop-mcone-hole-supervisor! (bitplane-fw-kernel-supervisor-mcone-sup sup))))
  (void))

(def (bitplane-fw-kernel-supervisor-stats (sup : bitplane-fw-kernel-supervisor)) => :list
  (:- (bitplane-fw-kernel-call sup ['stats] 5.0) :list))

(def (bitplane-fw-supervisor-distill-rule! (sup : bitplane-fw-kernel-supervisor)
                                      (rule : symbolic-fast-weight-rule)
                                      (proposer-id : :fixnum) (endorser-id : :fixnum)
                                      (root-valid? : :boolean := #t))
  (bitplane-fw-kernel-call sup ['distill-rule rule proposer-id endorser-id root-valid?] 10.0))

(def (execute-bitplane-fw-distill-observation! (sup : bitplane-fw-kernel-supervisor)
                                          (regime-sym : :symbol) (prompt-str : :string)
                                          (output-str : :string) (cone-mask : :fixnum := 1)
                                          (proposer-id : :fixnum := 1) (endorser-id : :fixnum := 2))
  (if (bitplane-fw-kernel-supervisor-closed? sup)
    (cons #f 'supervisor-closed)
    (%run-lane-b-distill-observation! sup regime-sym prompt-str output-str cone-mask proposer-id endorser-id)))

(def (bitplane-fw-supervisor-distill-observation! (sup : bitplane-fw-kernel-supervisor)
                                             (regime-sym : :symbol) (prompt-str : :string)
                                             (output-str : :string) (cone-mask : :fixnum := 1)
                                             (proposer-id : :fixnum := 1) (endorser-id : :fixnum := 2))
  (bitplane-fw-kernel-call sup ['distill-observation regime-sym prompt-str output-str cone-mask proposer-id endorser-id] 10.0))

(def (bitplane-fw-supervisor-match-fastweight (sup : bitplane-fw-kernel-supervisor)
                                         (prompt-str : :string) (regime-sym : :symbol := 'any))
  (using (sp sup :- bitplane-fw-kernel-supervisor)
    (let ((ep  (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp dred-epoch-slot acquire) :fixnum))
          (icm (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sp inv-cone-slot acquire) :fixnum)))
      (using (fw sp.fw-store-iface :- SymbolicFastWeightStoreIface)
        (fw.match-prompt prompt-str regime-sym ep icm)))))

(def (bitplane-fw-supervisor-trigger-dred-invalidation! (sup : bitplane-fw-kernel-supervisor) (cone-mask : :fixnum := 1))
  (bitplane-fw-kernel-call sup ['trigger-dred cone-mask] 5.0))

(def (serve-bitplane-fw-turn-via-actor! (sup : bitplane-fw-kernel-supervisor)
                                   (treq : bitplane-fw-turn-request) (timeout-s : :real := 15.0)) => bitplane-fw-turn-receipt
  (let ((ans (bitplane-fw-kernel-call sup ['serve-turn treq] timeout-s)))
    (if (bitplane-fw-turn-receipt? ans)
      (:- ans bitplane-fw-turn-receipt)
      (error "serve-bitplane-fw-turn-via-actor!: unexpected reply" ans))))

;; Clean domain-named aliases preserving full backward ABI compatibility.
(def start-bitplane-fastweight-supervisor! start-bitplane-fw-kernel-supervisor!)
(def stop-bitplane-fastweight-supervisor! stop-bitplane-fw-kernel-supervisor!)
(def bitplane-fastweight-supervisor-closed? bitplane-fw-kernel-supervisor-closed?)
(def bitplane-fastweight-supervisor-stats bitplane-fw-kernel-supervisor-stats)
(def bitplane-fastweight-supervisor-distill-observation! bitplane-fw-supervisor-distill-observation!)
(def bitplane-fastweight-supervisor-trigger-dred-invalidation! bitplane-fw-supervisor-trigger-dred-invalidation!)
(def (bitplane-fastweight-supervisor-obs-count (sup : bitplane-fw-kernel-supervisor)) => :fixnum
  (length (:- (struct-atomic-ref bitplane-fw-kernel-supervisor sup obs-slot acquire) :list)))

(defstruct %bitplane-fastweight-actors-adapter () final: #t)

(defmethod {reset-effects-metrics! %bitplane-fastweight-actors-adapter}
  (lambda (_self) (reset-bitplane-fw-effects-metrics!)))
(defmethod {effects-metrics %bitplane-fastweight-actors-adapter}
  (lambda (_self) (bitplane-fw-effects-metrics)))
(defmethod {reset-actor-telemetry! %bitplane-fastweight-actors-adapter}
  (lambda (_self) (reset-bitplane-fw-actor-telemetry!)))
(defmethod {actor-telemetry-snapshot %bitplane-fastweight-actors-adapter}
  (lambda (_self) (bitplane-fw-actor-telemetry-snapshot)))
(defmethod {start-supervisor! %bitplane-fastweight-actors-adapter}
  (lambda (_self backbone mcone-sup)
    (start-bitplane-fw-kernel-supervisor! backbone mcone-sup)))
(defmethod {supervisor-closed? %bitplane-fastweight-actors-adapter}
  (lambda (_self sup) (bitplane-fw-kernel-supervisor-closed? sup)))
(defmethod {supervisor-stats %bitplane-fastweight-actors-adapter}
  (lambda (_self sup) (bitplane-fw-kernel-supervisor-stats sup)))
(defmethod {supervisor-obs-count %bitplane-fastweight-actors-adapter}
  (lambda (_self sup) (bitplane-fastweight-supervisor-obs-count sup)))
(defmethod {match-fastweight %bitplane-fastweight-actors-adapter}
  (lambda (_self sup prompt-str regime-sym)
    (bitplane-fw-supervisor-match-fastweight sup prompt-str regime-sym)))
(defmethod {serve-turn! %bitplane-fastweight-actors-adapter}
  (lambda (_self sup treq timeout-s)
    (serve-bitplane-fw-turn-via-actor! sup treq timeout-s)))
(defmethod {stop-supervisor! %bitplane-fastweight-actors-adapter}
  (lambda (_self sup) (stop-bitplane-fw-kernel-supervisor! sup)))

(def (make-bitplane-fastweight-actors-iface)
  (BitplaneFastweightActorsIface (make-%bitplane-fastweight-actors-adapter)))
