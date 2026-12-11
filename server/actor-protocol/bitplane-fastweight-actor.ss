;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/bitplane-fastweight-actor
;;; Feature:   ActorServingSupervisorProtocol
;;;
;;; Native `:std/actor` (`spawn-actor` + eager `actor-local-state`) supervisor
;;; facade for the progressive bit-plane decoding, MoE interval pruning, and
;;; online symbolic fast-weight distillation kernel:
;;;   - Eliminates all 3 per-request thread spawns (`serve-turn`, `distill-rule`,
;;;     `distill-observation`) via a persistent hardware-adaptive
;;;     `native-actor-dispatch-pool`.
;;;   - Gates supervisor startup on an explicit `sup-ready` completion barrier.
;;;   - Executes strict 4-step Drain-Before-Stop before closing the lease ledger
;;;     and owned child M-Cone supervisor.

(import :gerbil/runtime/thread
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
        :tao3k/kontinuum/server/continuation-plane/bitplane-fastweight-effects
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline
        :tao3k/kontinuum/server/epistemic-plane/bitplane-fastweight-mop
        :tao3k/kontinuum/runtime/decode/features/bitplane-fastweight/store
        :tao3k/kontinuum/server/actor-protocol/mcone-hole-actor
        :tao3k/kontinuum/runtime/concurrency/features/actor-dispatch-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/serving-runtime
        :tao3k/kontinuum/server/actor-protocol/bitplane-fastweight-turn-exec)

(export
  proto:/kontinuum-bitplane-fastweight
  (struct-out wave-f-kernel-supervisor)
  (struct-out wave-f-turn-request)
  start-wave-f-kernel-supervisor!
  stop-wave-f-kernel-supervisor!
  wave-f-kernel-supervisor-closed?
  wave-f-kernel-supervisor-stats
  wave-f-supervisor-distill-rule!
  wave-f-supervisor-distill-observation!
  execute-wave-f-distill-observation!
  wave-f-supervisor-match-fastweight
  wave-f-supervisor-trigger-dred-invalidation!
  start-bitplane-fastweight-supervisor!
  stop-bitplane-fastweight-supervisor!
  bitplane-fastweight-supervisor-closed?
  bitplane-fastweight-supervisor-stats
  bitplane-fastweight-supervisor-distill-observation!
  bitplane-fastweight-supervisor-trigger-dred-invalidation!
  bitplane-fastweight-supervisor-obs-count
  wave-f-kernel-call
  execute-wave-f-turn-actor!
  serve-wave-f-turn-via-actor!
  default-wave-f-actor-telemetry-sink
  BitPlaneFastWeightActorCollector.
  wave-f-actor-telemetry-snapshot
  reset-wave-f-actor-telemetry!)

;; ============================================================================
;; 1. Telemetry Collector & Snapshot
;; ============================================================================

(.def (BitPlaneFastWeightActorCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'bitplane-fastweight-actor-telemetry
  implementation-name: 'still-slab-backed-bitplane-fastweight-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-wave-f-actor-telemetry-sink)

(def (reset-wave-f-actor-telemetry!) => :void
  (telemetry-sink-reset! default-wave-f-actor-telemetry-sink)
  (void))

(def (wave-f-actor-telemetry-snapshot) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv) (telemetry-sink-read-slot default-wave-f-actor-telemetry-sink idx))) s))))
    `((turns-completed . ,(rd 0)) (fastweight-full-hits . ,(rd 1)) (fastweight-mcone-hits . ,(rd 2))
      (progressive-turns . ,(rd 3)) (turns-aborted . ,(rd 4)) (dred-invalidations . ,(rd 5))
      (msb-skips-total . ,(rd 6)) (lsb-upgrades-total . ,(rd 7)) (moe-pruned-total . ,(rd 8))
      (local-exits-total . ,(rd 9)) (lane-b-distillations . ,(rd 10))
      (refinement-ok . ,(rd 11)) (refinement-fail . ,(rd 12)))))

;; ============================================================================
;; 2. Native `:std/actor` Supervisor Lifecycle + Persistent Dispatch Pool
;; ============================================================================

(def (start-wave-f-kernel-supervisor! (backbone :? epistemic-execution-backbone := #f)
                                      (mcone-sup :? mcone-hole-supervisor := #f)
                                      (lease-totals : :list := '(65536 65536 4096 1024)))
  => wave-f-kernel-supervisor
  (let-values (((fw-iface fw-raw) (make-live-symbolic-fastweight-store-iface)))
    (let* ((bb        (or backbone (epistemic-backbone-create)))
           (creg      (make-parked-continuation-registry))
           (ms        (or mcone-sup (start-mcone-hole-supervisor! backbone: bb)))
           (owns-m?   (not mcone-sup))
           (ledger    (make-lease-ledger lease-totals LeasePolicyBase. #f 'bitplane-fastweight-lease))
           (lg-if     (cast LeaseLedgerIface ledger))
           (pruner    (make-interval-moe-pruner-iface))
           (dpool     (make-serving-supervisor-dispatch-pool "bitplane-fastweight-worker"))
           (sup-box   (box #f))
           (sup-ready (make-completion 'bitplane-fastweight-sup-published))
           (ready-c   (make-completion 'bitplane-fastweight-sup-ready))
           (th
            (spawn-actor
              (lambda ()
                (actor-local-state)
                (completion-try-post! ready-c #t)
                (completion-wait! sup-ready)
                (let ((sp (:- (unbox sup-box) wave-f-kernel-supervisor)))
                  (let loop ()
                    (<- protocol: proto:/kontinuum-bitplane-fastweight
                        (['serve-turn treq]
                         (let ((in-env @envelope))
                           (native-actor-dispatch-pool-submit-reply!
                             dpool in-env
                             (lambda ()
                               (execute-wave-f-turn-actor!
                                 sp (:- treq wave-f-turn-request)))
                             on-error: (lambda (e) (list 'error (error-message e)))
                             closed-reply: (list 'error "supervisor-closed")))
                         (loop))
                        (['distill-rule rule proposer endorser root-valid?]
                         (let ((in-env @envelope))
                           (native-actor-dispatch-pool-submit-reply!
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
                           (native-actor-dispatch-pool-submit-reply!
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
                                    (let* ((cur (:- (struct-atomic-ref wave-f-kernel-supervisor sp dred-epoch-slot acquire) :fixnum))
                                           (nxt (fx+ cur 1)))
                                      (if (fx= (:- (struct-atomic-cas! wave-f-kernel-supervisor sp dred-epoch-slot cur nxt acquire-release) :fixnum) cur)
                                        nxt (cas)))))
                                (cm (:- cone-mask :fixnum)))
                           (let cas ()
                             (let ((prev-m (:- (struct-atomic-ref wave-f-kernel-supervisor sp inv-cone-slot acquire) :fixnum)))
                               (unless (fx= (:- (struct-atomic-cas! wave-f-kernel-supervisor sp inv-cone-slot prev-m (fxior prev-m cm) acquire-release) :fixnum) prev-m)
                                 (cas))))
                           (epistemic-backbone-on-supersession! bb)
                           (using (fw fw-iface :- SymbolicFastWeightStoreIface)
                             (fw.invalidate-cone! new-ep cm))
                           (let ((cs (:- (struct-atomic-ref wave-f-kernel-supervisor sp active-coalescers-slot acquire) :list)))
                             (let ((aborted-n 0))
                               (for-each
                                 (lambda (c)
                                   (set! aborted-n
                                         (fx+ aborted-n
                                              (lsb-coalescer-abort-all! (:- c lsb-plane-coalescer)))))
                                 cs)
                               (telemetry-sink-record-slot! default-wave-f-actor-telemetry-sink 5 1)
                               (--> (cons new-ep aborted-n))))
                           (loop)))
                        (['stats]
                         (let ((rc (using (fw fw-iface :- SymbolicFastWeightStoreIface)
                                     (fw.rule-count))))
                           (--> `((dred-epoch       . ,(:- (struct-atomic-ref wave-f-kernel-supervisor sp dred-epoch-slot acquire) :fixnum))
                                  (inv-cone-mask    . ,(:- (struct-atomic-ref wave-f-kernel-supervisor sp inv-cone-slot acquire) :fixnum))
                                  (fastweight-rules . ,rc)
                                  (turns-processed  . ,(:- (struct-atomic-ref wave-f-kernel-supervisor sp turns-slot acquire) :fixnum))
                                  (dispatch-workers . ,(native-actor-dispatch-pool-worker-count dpool))
                                  (lease-conserved? . ,(lease-ledger-conserved? ledger)))))
                         (loop))
                        (['shutdown]
                         (native-actor-dispatch-pool-close! dpool)
                         (struct-atomic-fx-set! wave-f-kernel-supervisor sp closed-slot 1 release)
                         (--> 'shutdown-ok))))))
              '() 'kontinuum-bitplane-fastweight-supervisor #f))
           (peer (LocalActor th))
           (sup  (make-wave-f-kernel-supervisor
                   peer th fw-iface fw-raw pruner lg-if ledger bb creg ms owns-m?
                   1 0 '() '() 0 0 dpool)))
      (set-box! sup-box sup)
      (completion-try-post! sup-ready #t)
      (completion-wait! ready-c)
      sup)))

(def (wave-f-kernel-call (sup : wave-f-kernel-supervisor) msg (timeout-s : :real := 15.0))
  (native-actor-direct-call (:- (wave-f-kernel-supervisor-peer sup) Peer)
                            msg proto:/kontinuum-bitplane-fastweight
                            timeout: timeout-s))

(def (stop-wave-f-kernel-supervisor! (sup : wave-f-kernel-supervisor)) => :void
  (unless (wave-f-kernel-supervisor-closed? sup)
    (let ((dpool (wave-f-kernel-supervisor-dispatch-pool sup)))
      (when (native-actor-dispatch-pool? dpool)
        (native-actor-dispatch-pool-close! (:- dpool native-actor-dispatch-pool))))
    (with-catch (lambda (_e) (void))
                (lambda () (wave-f-kernel-call sup ['shutdown] 5.0)))
    (struct-atomic-fx-set! wave-f-kernel-supervisor sup closed-slot 1 release)
    (lease-ledger-close! (wave-f-kernel-supervisor-lease-ledger-raw sup))
    (when (wave-f-kernel-supervisor-owns-mcone-sup? sup)
      (stop-mcone-hole-supervisor! (wave-f-kernel-supervisor-mcone-sup sup))))
  (void))

(def (wave-f-kernel-supervisor-stats (sup : wave-f-kernel-supervisor)) => :list
  (:- (wave-f-kernel-call sup ['stats] 5.0) :list))

(def (wave-f-supervisor-distill-rule! (sup : wave-f-kernel-supervisor)
                                      (rule : symbolic-fast-weight-rule)
                                      (proposer-id : :fixnum) (endorser-id : :fixnum)
                                      (root-valid? : :boolean := #t))
  (wave-f-kernel-call sup ['distill-rule rule proposer-id endorser-id root-valid?] 10.0))

(def (execute-wave-f-distill-observation! (sup : wave-f-kernel-supervisor)
                                          (regime-sym : :symbol) (prompt-str : :string)
                                          (output-str : :string) (cone-mask : :fixnum := 1)
                                          (proposer-id : :fixnum := 1) (endorser-id : :fixnum := 2))
  (if (wave-f-kernel-supervisor-closed? sup)
    (cons #f 'supervisor-closed)
    (%run-lane-b-distill-observation! sup regime-sym prompt-str output-str cone-mask proposer-id endorser-id)))

(def (wave-f-supervisor-distill-observation! (sup : wave-f-kernel-supervisor)
                                             (regime-sym : :symbol) (prompt-str : :string)
                                             (output-str : :string) (cone-mask : :fixnum := 1)
                                             (proposer-id : :fixnum := 1) (endorser-id : :fixnum := 2))
  (wave-f-kernel-call sup ['distill-observation regime-sym prompt-str output-str cone-mask proposer-id endorser-id] 10.0))

(def (wave-f-supervisor-match-fastweight (sup : wave-f-kernel-supervisor)
                                         (prompt-str : :string) (regime-sym : :symbol := 'any))
  (using (sp sup :- wave-f-kernel-supervisor)
    (let ((ep  (:- (struct-atomic-ref wave-f-kernel-supervisor sp dred-epoch-slot acquire) :fixnum))
          (icm (:- (struct-atomic-ref wave-f-kernel-supervisor sp inv-cone-slot acquire) :fixnum)))
      (using (fw sp.fw-store-iface :- SymbolicFastWeightStoreIface)
        (fw.match-prompt prompt-str regime-sym ep icm)))))

(def (wave-f-supervisor-trigger-dred-invalidation! (sup : wave-f-kernel-supervisor) (cone-mask : :fixnum := 1))
  (wave-f-kernel-call sup ['trigger-dred cone-mask] 5.0))

(def (serve-wave-f-turn-via-actor! (sup : wave-f-kernel-supervisor)
                                   (treq : wave-f-turn-request) (timeout-s : :real := 15.0)) => wave-f-turn-receipt
  (let ((ans (wave-f-kernel-call sup ['serve-turn treq] timeout-s)))
    (if (wave-f-turn-receipt? ans)
      (:- ans wave-f-turn-receipt)
      (error "serve-wave-f-turn-via-actor!: unexpected reply" ans))))

;; Clean domain-named aliases preserving full backward ABI compatibility.
(def start-bitplane-fastweight-supervisor! start-wave-f-kernel-supervisor!)
(def stop-bitplane-fastweight-supervisor! stop-wave-f-kernel-supervisor!)
(def bitplane-fastweight-supervisor-closed? wave-f-kernel-supervisor-closed?)
(def bitplane-fastweight-supervisor-stats wave-f-kernel-supervisor-stats)
(def bitplane-fastweight-supervisor-distill-observation! wave-f-supervisor-distill-observation!)
(def bitplane-fastweight-supervisor-trigger-dred-invalidation! wave-f-supervisor-trigger-dred-invalidation!)
(def (bitplane-fastweight-supervisor-obs-count (sup : wave-f-kernel-supervisor)) => :fixnum
  (length (:- (struct-atomic-ref wave-f-kernel-supervisor sup obs-slot acquire) :list)))
