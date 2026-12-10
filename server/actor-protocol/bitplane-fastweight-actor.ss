;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/actor-protocol/bitplane-fastweight-actor
;;; Feature:   NativeActorServingSupervisorProtocol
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

(import :std/actor
        :std/error
        :std/interface
        :std/sync/atomic
        :std/sync/completion
        (only-in :std/sync/mutex-guard with-owned-mutex-wait)
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/lease/objects
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/continuation-plane/bitplane-fastweight-effects
        :tao3k/kontinuum/server/epistemic-plane/epistemic-execution-backbone
        :tao3k/kontinuum/server/epistemic-plane/bitplane-fastweight-mop
        :tao3k/kontinuum/server/epistemic-plane/symbolic-fastweight-store
        :tao3k/kontinuum/server/actor-protocol/mcone-hole-actor
        :tao3k/kontinuum/server/actor-protocol/native-actor-dispatch-pool
        :tao3k/kontinuum/server/actor-protocol/native-serving-supervisor-runtime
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
           (dep-b     (make-atomic-fxbox 1))
           (icm-b     (make-atomic-fxbox 0))
           (ac-mu     (make-mutex 'bitplane-active-coalescers))
           (ac-b      (box '()))
           (obs-mu    (make-mutex 'bitplane-obs))
           (obs-b     (box '()))
           (turns-b   (make-atomic-fxbox 0))
           (cls-b     (make-atomic-fxbox 0))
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
                         (let* ((new-ep (fx+ (atomic-fxbox-fetch-add! dep-b 1 (memory-order acquire-release)) 1))
                                (cm     (:- cone-mask :fixnum))
                                (prev-m (atomic-fxbox-ref icm-b (memory-order acquire))))
                           (atomic-fxbox-set! icm-b (fxior prev-m cm) (memory-order release))
                           (epistemic-backbone-on-supersession! bb)
                           (using (fw fw-iface :- SymbolicFastWeightStoreIface)
                             (fw.invalidate-cone! new-ep cm))
                           (let ((cs (with-owned-mutex-wait ac-mu (unbox ac-b))))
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
                           (--> `((dred-epoch       . ,(atomic-fxbox-ref dep-b (memory-order acquire)))
                                  (inv-cone-mask    . ,(atomic-fxbox-ref icm-b (memory-order acquire)))
                                  (fastweight-rules . ,rc)
                                  (turns-processed  . ,(atomic-fxbox-ref turns-b (memory-order acquire)))
                                  (dispatch-workers . ,(native-actor-dispatch-pool-worker-count dpool))
                                  (lease-conserved? . ,(lease-ledger-conserved? ledger)))))
                         (loop))
                        (['shutdown]
                         (native-actor-dispatch-pool-close! dpool)
                         (atomic-fxbox-set! cls-b 1 (memory-order release))
                         (--> 'shutdown-ok))))))
              '() 'kontinuum-bitplane-fastweight-supervisor #f))
           (peer (LocalActor th))
           (sup  (make-wave-f-kernel-supervisor
                   peer th fw-iface fw-raw pruner lg-if ledger bb creg ms owns-m?
                   dep-b icm-b ac-mu ac-b obs-mu obs-b turns-b cls-b dpool)))
      (set-box! sup-box sup)
      (completion-try-post! sup-ready #t)
      (completion-wait! ready-c)
      sup)))

(def (wave-f-kernel-call (sup : wave-f-kernel-supervisor) msg (timeout-s : :real := 15.0))
  (actor-call (:- (wave-f-kernel-supervisor-peer sup) Peer)
              msg proto:/kontinuum-bitplane-fastweight
              timeout: timeout-s))

(def (stop-wave-f-kernel-supervisor! (sup : wave-f-kernel-supervisor)) => :void
  (unless (wave-f-kernel-supervisor-closed? sup)
    (let ((dpool (wave-f-kernel-supervisor-dispatch-pool sup)))
      (when (native-actor-dispatch-pool? dpool)
        (native-actor-dispatch-pool-close! (:- dpool native-actor-dispatch-pool))))
    (with-catch (lambda (_e) (void))
                (lambda () (wave-f-kernel-call sup ['shutdown] 5.0)))
    (atomic-fxbox-set! (wave-f-kernel-supervisor-closed-box sup) 1 (memory-order release))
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
    (let ((ep  (atomic-fxbox-ref sp.dred-epoch-box (memory-order acquire)))
          (icm (atomic-fxbox-ref sp.inv-cone-box (memory-order acquire))))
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
