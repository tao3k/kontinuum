;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/hole-dag-actors/effects
;;; Feature:   Compile-Time Certified Algebraic Effect Bus & Parked-Continuation
;;;            Coalescing Batch Barrier for Space-Like M-Cone Curry-Howard
;;;            Hole-Filling Execution.
;;;
;;; Unites all 4 Koka `KUse` prompt specialization modes + `with-certified-frame`:
;;;   1. `emit-hole-skeleton`   ('tail-resumptive, 0 continuation capture)
;;;   2. `resolve-hole-span`    ('tail-resumptive, 0 continuation capture)
;;;   3. `verify-hole-contract` ('tail-resumptive, 0 continuation capture)
;;;   4. `commit-hole-span`     ('tail-resumptive, 0 continuation capture)
;;;   5. `abort-hole-dag`       ('abort-only, 0 capture, fail-closed DAG rollback)
;;;   6. `await-mcone-wave`     ('one-shot linear CAS `park-effect-k!` + QSBR
;;;                              44-bit epoch pin + coalescing batch barrier!)
;;;   7. `speculate-hole-branch`('multi-shot COW `clone-effect-k!` race)
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`.

(import :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        :tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-hole-mop/engine)

(export
  ;; 1. Typed `final: #t` Hole-DAG Effect Payloads & Receipts
  (struct-out hole-skeleton-emit-effect)
  (struct-out hole-resolve-span-effect)
  (struct-out hole-resolve-span-result)
  (struct-out hole-contract-verify-effect)
  (struct-out hole-commit-span-effect)
  (struct-out mcone-wave-park-effect)
  (struct-out mcone-wave-hole-result)
  (struct-out hole-branch-speculate-effect)
  (struct-out hole-dag-abort-effect)
  (struct-out mcone-turn-receipt)

  ;; 2. Typed `perform!` Wrappers
  perform-emit-hole-skeleton!
  perform-resolve-hole-span!
  perform-verify-hole-contract!
  perform-commit-hole-span!
  perform-await-mcone-wave!
  perform-speculate-hole-branch!
  perform-abort-hole-dag!

  ;; 3. Compile-Time Certified Effect Manifests & Combinators
  +tail-hole-effects-manifest+
  +full-hole-dag-effects-manifest+
  with-tail-hole-effects
  with-full-hole-dag-effects
  with-hole-certified-frame

  ;; 4. Parked-Continuation M-Cone Coalescing Batch Barrier
  (struct-out mcone-parked-slot)
  (struct-out mcone-wave-coalescer)
  make-mcone-wave-coalescer-barrier
  mcone-coalescer-submit-parked!
  mcone-coalescer-retire-hole!
  mcone-coalescer-abort-all!
  mcone-coalescer-stats

  ;; 5. 128B `still` Telemetry Sink & Collector
  default-hole-dag-effects-telemetry-sink
  HoleDagEffectsTelemetryCollector.
  hole-dag-effects-metrics
  reset-hole-dag-effects-metrics!)

;; ============================================================================
;; 1. Typed `final: #t` Hole-DAG Effect Payloads & Receipts
;; ============================================================================

(defstruct hole-skeleton-emit-effect
  ((text        : :string)
   (token-count : :fixnum))
  final: #t)

(defstruct hole-resolve-span-effect
  ((hole-spec        : typed-hole-spec)
   (cur-tok          : :fixnum)
   (remaining-budget : :fixnum)
   (scratch-s32      : :s32vector))
  final: #t)

(defstruct hole-resolve-span-result
  ((tier        : :symbol)   ;; 'r1-forced | 'r2-draft | 'r3-bifurcation
   (token-count : :fixnum)
   (entropy-cb  : :fixnum))
  final: #t)

(defstruct hole-contract-verify-effect
  ((hole-spec : typed-hole-spec)
   (text      : :string))
  final: #t)

(defstruct hole-commit-span-effect
  ((hole-id     : :fixnum)
   (text        : :string)
   (token-count : :fixnum)
   (dred-epoch  : :fixnum))
  final: #t)

(defstruct mcone-wave-park-effect
  ((hole-id     : :fixnum)
   (cone-mask   : :fixnum)
   (sync-s32    : :s32vector)
   (sync-n      : :fixnum)
   (draft-s32   : :s32vector)
   (draft-n     : :fixnum)
   (mcde-ok?    : :boolean)
   (dred-epoch  : :fixnum))
  final: #t)

(defstruct mcone-wave-hole-result
  ((hole-id          : :fixnum)
   (status           : :symbol)  ;; 'ok | 'dred-invalidated | 'aborted | 'pressure-abort
   (accepted-draft   : :fixnum)
   (next-tok         : :fixnum)
   (entropy-cb       : :fixnum)
   (depth-exited?    : :boolean)
   (bitplane-exact?  : :boolean))
  final: #t)

(defstruct hole-branch-speculate-effect
  ((hole-id      : :fixnum)
   (branch-count : :fixnum)
   (base-tok     : :fixnum))
  final: #t)

(defstruct hole-dag-abort-effect
  ((reason : :symbol)
   (detail : :string))
  final: #t)

(defstruct mcone-turn-receipt
  ((req-id                  : :string)
   (regime-name             : :symbol)
   (status                  : :symbol)   ;; 'ok | 'pure-skeleton | 'aborted | 'dred-invalidated
   (finish-reason           : :symbol)   ;; 'stop | 'contract_unsat | 'dred_invalidated | 'pressure_abort | 'client_disconnect
   (num-holes               : :fixnum)
   (non-interfering?        : :boolean)
   (skeleton-tokens         : :fixnum)
   (hole-tokens-total       : :fixnum)
   (total-tokens            : :fixnum)
   (gpu-waves               : :fixnum)
   (coalesced-batches       : :fixnum)
   (max-batch-coalesced     : :fixnum)
   (redundant-serial-waves  : :fixnum)
   (bitplane-msb-certified  : :fixnum)
   (dred-invalidated-holes  : :fixnum)
   (stale-resumes-rejected  : :fixnum)
   (contract-failures       : :fixnum)
   (actor-forks             : :fixnum)
   (dram-bytes-read         : :integer)
   (dram-bytes-saved        : :integer)
   (sse-frames-emitted      : :fixnum)
   (done-emitted-count      : :fixnum)
   (active-hole-actors      : :fixnum)
   (lease-conserved?        : :boolean)
   (refinement-verified?    : :boolean)
   (refinement-steps        : :fixnum)
   (refinement-reason       : :symbol)
   (effective-speedup-x     : :flonum)
   (output-text             : :string)
   (trace-events            : :list))
  transparent: #t
  final: #t)

;; ============================================================================
;; 2. 128B `still` Telemetry Sink & Collector
;; ============================================================================

;; Slots:
;;   0=skeleton-emits       1=hole-resolves         2=contract-checks
;;   3=hole-commits         4=wave-parks            5=coalesced-batches
;;   6=stale-park-rejects   7=branch-speculations   8=dag-aborts
(def default-hole-dag-effects-telemetry-sink
  (make-still-telemetry-sink
    16
    '(hole-eff-skeleton-emit
      hole-eff-resolve-span
      hole-eff-verify-contract
      hole-eff-commit-span
      hole-eff-wave-park
      hole-eff-coalesced-batch
      hole-eff-stale-park-reject
      hole-eff-branch-speculate
      hole-eff-dag-abort)))

(.def (HoleDagEffectsTelemetryCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'hole-dag-algebraic-effects-telemetry
  implementation-name: 'still-slab-backed-hole-dag-effects-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-hole-dag-effects-telemetry-sink)

(def (reset-hole-dag-effects-metrics!) => :void
  (telemetry-sink-reset! default-hole-dag-effects-telemetry-sink)
  (void))

(def (hole-dag-effects-metrics)
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-hole-dag-effects-telemetry-sink idx)))
                s))))
    (list (cons 'skeleton-emits       (rd 0))
          (cons 'hole-resolves        (rd 1))
          (cons 'contract-checks      (rd 2))
          (cons 'hole-commits         (rd 3))
          (cons 'wave-parks           (rd 4))
          (cons 'coalesced-batches    (rd 5))
          (cons 'stale-park-rejects   (rd 6))
          (cons 'branch-speculations  (rd 7))
          (cons 'dag-aborts           (rd 8)))))

;; ============================================================================
;; 3. Typed `perform!` Wrappers
;; ============================================================================

(def (perform-emit-hole-skeleton! (req : hole-skeleton-emit-effect)) => :fixnum
  (telemetry-sink-record-slot! default-hole-dag-effects-telemetry-sink 0 1)
  (:- (perform! 'emit-hole-skeleton req) :fixnum))

(def (perform-resolve-hole-span! (req : hole-resolve-span-effect)) => hole-resolve-span-result
  (telemetry-sink-record-slot! default-hole-dag-effects-telemetry-sink 1 1)
  (:- (perform! 'resolve-hole-span req) hole-resolve-span-result))

(def (perform-verify-hole-contract! (req : hole-contract-verify-effect)) => :boolean
  (telemetry-sink-record-slot! default-hole-dag-effects-telemetry-sink 2 1)
  (and (perform! 'verify-hole-contract req) #t))

(def (perform-commit-hole-span! (req : hole-commit-span-effect)) => :boolean
  (telemetry-sink-record-slot! default-hole-dag-effects-telemetry-sink 3 1)
  (and (perform! 'commit-hole-span req) #t))

(def (perform-await-mcone-wave! (req : mcone-wave-park-effect)) => mcone-wave-hole-result
  (telemetry-sink-record-slot! default-hole-dag-effects-telemetry-sink 4 1)
  (:- (perform! 'await-mcone-wave req) mcone-wave-hole-result))

(def (perform-speculate-hole-branch! (req : hole-branch-speculate-effect))
  (telemetry-sink-record-slot! default-hole-dag-effects-telemetry-sink 7 1)
  (perform! 'speculate-hole-branch req))

(def (perform-abort-hole-dag! (req : hole-dag-abort-effect))
  (telemetry-sink-record-slot! default-hole-dag-effects-telemetry-sink 8 1)
  (perform! 'abort-hole-dag req))

;; ============================================================================
;; 4. Compile-Time Certified Algebraic Effect Manifests & Combinators
;; ============================================================================

;; Pure P-Core R0/R1/R2 hole hot-path: statically specialized to `'tail` (0 capture!).
(def +tail-hole-effects-manifest+
  (certified-effects-manifest
    ((emit-hole-skeleton   (req k) (resume-effect-k! k (on-skel req)))
     (resolve-hole-span    (req k) (resume-effect-k! k (on-res req)))
     (verify-hole-contract (req k) (resume-effect-k! k (on-ver req)))
     (commit-hole-span     (req k) (resume-effect-k! k (on-com req))))))

;; Full M-Cone Hole-DAG handler manifest: 4 zero-capture `'tail-resumptive`,
;; 1 zero-capture `'abort-only`, 1 linear `'one-shot` parked batch barrier,
;; and 1 COW `'multi-shot` speculative hole branch!
(def +full-hole-dag-effects-manifest+
  (certified-effects-manifest
    ((emit-hole-skeleton    (req k) (resume-effect-k! k (on-skel req)))
     (resolve-hole-span     (req k) (resume-effect-k! k (on-res req)))
     (verify-hole-contract  (req k) (resume-effect-k! k (on-ver req)))
     (commit-hole-span      (req k) (resume-effect-k! k (on-com req)))
     (abort-hole-dag        (req k) (on-abort req))
     (await-mcone-wave      (req k) (on-wave-park req k))
     (speculate-hole-branch (req k) (let ((k2 (fork-effect-k! k))) (on-spec req k k2))))))

(def (with-tail-hole-effects (on-skel : :procedure)
                             (on-res  : :procedure)
                             (on-ver  : :procedure)
                             (on-com  : :procedure)
                             (thunk   : :procedure))
  (with-certified-effects
    ((emit-hole-skeleton   (req k) (resume-effect-k! k (on-skel req)))
     (resolve-hole-span    (req k) (resume-effect-k! k (on-res req)))
     (verify-hole-contract (req k) (resume-effect-k! k (on-ver req)))
     (commit-hole-span     (req k) (resume-effect-k! k (on-com req))))
    (thunk)))

(def (with-full-hole-dag-effects (on-skel      : :procedure)
                                 (on-res       : :procedure)
                                 (on-ver       : :procedure)
                                 (on-com       : :procedure)
                                 (on-wave-park : :procedure)
                                 (on-spec      : :procedure)
                                 (on-abort     : :procedure)
                                 (thunk        : :procedure))
  (let ((tbl
         (make-effect-handler-table
           (cons 'emit-hole-skeleton    (make-tail-effect-handler on-skel))
           (cons 'resolve-hole-span     (make-tail-effect-handler on-res))
           (cons 'verify-hole-contract  (make-tail-effect-handler on-ver))
           (cons 'commit-hole-span      (make-tail-effect-handler on-com))
           (cons 'abort-hole-dag        (make-abort-effect-handler on-abort))
           (cons 'await-mcone-wave      (make-linear-park-effect-handler on-wave-park))
           (cons 'speculate-hole-branch (lambda (req k) (on-spec req k (clone-effect-k! k)))))))
    (with-effect-handlers/kind 'full tbl thunk 'mcone-hole-full-prompt #t)))

;; Attaches a compile-time `with-certified-frame` static demand descriptor to a
;; hole actor body so DRED / QSBR demand tracking knows the frame's static footprint.
(def (with-hole-certified-frame (thunk : :procedure))
  (with-certified-frame (1 (thunk) (mcone-hole-cone))
    (thunk)))

;; ============================================================================
;; 5. Parked-Continuation Coalescing Batch Barrier (`mcone-wave-coalescer`)
;; ============================================================================

(defstruct mcone-parked-slot
  ((hole-id : :fixnum)
   (req     : mcone-wave-park-effect)
   (ek      : effect-continuation)
   (done-c  : :t))     ;; `:std/sync/completion` waking the hole actor on its own thread
  final: #t)

(defstruct %mcone-barrier-state
  ((remaining-active : :fixnum)
   (parked-rev       : :list)
   (aborted?         : :boolean)
   (abort-reason     : :symbol))
  final: #t)

(defstruct mcone-wave-coalescer
  ((state           :- :t)          ;; inline atomic `%mcone-barrier-state` (single-CAS barrier, 0 mutexes)
   (dred-epoch-fn   : :procedure)
   (exec-batch-fn   : :procedure)   ;; `(slots-vec) -> results-vec` (runs ONE coalesced GPU wave!)
   (pre-fire-hook   : :t)           ;; #f or `(slots-vec) -> void` (adversarial test/DRED hook!)
   (trace-rec       : :t)           ;; #f or `mcone-trace-recorder`
   (batches-fired   :- :fixnum)
   (gpu-waves-fired :- :fixnum)
   (max-batch-size  :- :fixnum)
   (stale-rejected  :- :fixnum))
  final: #t)

(defrule (%mc-co-fx-add! obj slot delta)
  (let lp ()
    (let* ((cur (:- (struct-atomic-ref mcone-wave-coalescer obj slot acquire) :fixnum))
           (nxt (fx+ cur delta)))
      (unless (fx= (:- (struct-atomic-cas! mcone-wave-coalescer obj slot cur nxt acquire-release) :fixnum) cur)
        (lp)))))

(defrule (%mc-co-fx-max! obj slot cand)
  (let lp ()
    (let ((cur (:- (struct-atomic-ref mcone-wave-coalescer obj slot acquire) :fixnum)))
      (when (fx> cand cur)
        (unless (fx= (:- (struct-atomic-cas! mcone-wave-coalescer obj slot cur cand acquire-release) :fixnum) cur)
          (lp))))))

(def (make-mcone-wave-coalescer-barrier (num-holes : :fixnum)
                                        (dred-epoch-fn : :procedure)
                                        (exec-batch-fn : :procedure)
                                        (trace-rec #f)
                                        (pre-fire-hook #f))
  => mcone-wave-coalescer
  (make-mcone-wave-coalescer
    (make-%mcone-barrier-state (fxmax 0 num-holes) '() #f 'none)
    dred-epoch-fn exec-batch-fn pre-fire-hook trace-rec
    0 0 0 0))

;; Helper: wake every slot in `svec` with `reason` (idempotent via `completion-try-post!`).
(def (%fail-closed-slots! (svec : :vector) (reason : :symbol)) => :void
  (let ((n (vector-length svec)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let ((sl (:- (vector-ref svec i) mcone-parked-slot)))
          (completion-try-post!
            (mcone-parked-slot-done-c sl)
            (make-mcone-wave-hole-result (mcone-parked-slot-hole-id sl) reason 0 -1 0 #f #f)))
        (lp (fx+ i 1)))))
  (void))

;; Internal: fire ONE coalesced batch wave for `batch-slots` (called OUTSIDE `c.mu`!).
;; /b: fail-closed on pre-fire/epoch exceptions (zero waiter deadlock) AND
;; re-check `co.aborted?` right before `exec-batch-fn` (zero ghost GPU waves after abort).
(def (%dispatch-coalesced-batch! (c : mcone-wave-coalescer) (batch-slots : :list)) => :void
  (using (co c :- mcone-wave-coalescer)
    (when (pair? batch-slots)
      (let* ((svec (list->vector (reverse batch-slots)))
             (bn   (vector-length svec)))
        (with-catch
          (lambda (_e)
            (%fail-closed-slots! svec 'aborted))
          (lambda ()
            ;; Optional adversarial pre-fire hook (e.g., injects live DRED invalidation
            ;; or concurrent `mcone-coalescer-abort-all!` BEFORE wave dispatch!).
            (when (procedure? co.pre-fire-hook)
              (co.pre-fire-hook svec))
            ;; Re-verify abort fence wait-free AFTER pre-fire hook and BEFORE GPU batch execution.
            (let* ((bst    (:- (struct-atomic-ref mcone-wave-coalescer co state acquire) %mcone-barrier-state))
                   (ab?    (%mcone-barrier-state-aborted? bst))
                   (ab-rsn (%mcone-barrier-state-abort-reason bst)))
              (if ab?
                (%fail-closed-slots! svec ab-rsn)
                (let* ((cur-ep (:- (co.dred-epoch-fn) :fixnum))
                       (clean-rev '())
                       (dirty-rev '()))
                  (let scan ((i 0 :- :fixnum))
                    (when (fx< i bn)
                      (let* ((sl (:- (vector-ref svec i) mcone-parked-slot))
                             (ek (mcone-parked-slot-ek sl))
                             (rq (mcone-parked-slot-req sl))
                             (stale? (or (effect-continuation-dirty? ek)
                                         (not (fx= (mcone-wave-park-effect-dred-epoch rq) cur-ep)))))
                        (if stale?
                          (set! dirty-rev (cons sl dirty-rev))
                          (set! clean-rev (cons sl clean-rev))))
                      (scan (fx+ i 1))))
                  ;; Fail-closed every dirty/stale parked continuation (0 GPU waves wasted on them!).
                  (when (pair? dirty-rev)
                    (%mc-co-fx-add! co stale-rejected (length dirty-rev))
                    (for-each
                      (lambda ((sl :- mcone-parked-slot))
                        (telemetry-sink-record-slot! default-hole-dag-effects-telemetry-sink 6 1)
                        (completion-try-post!
                          sl.done-c
                          (make-mcone-wave-hole-result sl.hole-id 'dred-invalidated 0 -1 0 #f #f)))
                      dirty-rev))
                  ;; Record trace event matching `fireCoalescedMConeWave`
                  (when (mcone-trace-recorder? co.trace-rec)
                    (record-mcone-trace-event! co.trace-rec 'fire-coalesced-wave (length clean-rev) cur-ep #t))
                  ;; Dispatch ONE single coalesced wave for ALL clean parked holes!
                  (when (pair? clean-rev)
                    (let* ((cvec   (list->vector (reverse clean-rev)))
                           (cn     (vector-length cvec))
                           (bst2   (:- (struct-atomic-ref mcone-wave-coalescer co state acquire) %mcone-barrier-state))
                           (ab2?   (%mcone-barrier-state-aborted? bst2))
                           (ab2-rsn (%mcone-barrier-state-abort-reason bst2)))
                      (if ab2?
                        (%fail-closed-slots! cvec ab2-rsn)
                        (begin
                          (telemetry-sink-record-slot! default-hole-dag-effects-telemetry-sink 5 1)
                          (let ((res-vec
                                 (with-catch
                                   (lambda (_e)
                                     (let ((err-v (make-vector cn #f)))
                                       (let elp ((i 0))
                                         (when (fx< i cn)
                                           (let ((sl (:- (vector-ref cvec i) mcone-parked-slot)))
                                             (vector-set! err-v i
                                               (make-mcone-wave-hole-result
                                                 (mcone-parked-slot-hole-id sl) 'aborted 0 -1 0 #f #f)))
                                           (elp (fx+ i 1))))
                                       err-v))
                                   (lambda () (:- (co.exec-batch-fn cvec) :vector)))))
                            (%mc-co-fx-add! co batches-fired 1)
                            (%mc-co-fx-add! co gpu-waves-fired 1)
                            (%mc-co-fx-max! co max-batch-size cn)
                            (let wake ((i 0 :- :fixnum))
                              (when (fx< i cn)
                                (let* ((sl  (:- (vector-ref cvec i) mcone-parked-slot))
                                       (res (if (fx< i (vector-length res-vec))
                                              (vector-ref res-vec i)
                                              (make-mcone-wave-hole-result
                                                (mcone-parked-slot-hole-id sl) 'aborted 0 -1 0 #f #f))))
                                  (completion-try-post! (mcone-parked-slot-done-c sl) res))
                                (wake (fx+ i 1))))))))))))))))
  (void)))

;; Park a hole actor's linear `effect-continuation` at the single-CAS M-Cone batch barrier (0 mutexes).
(def (mcone-coalescer-submit-parked! (c : mcone-wave-coalescer)
                                     (req : mcone-wave-park-effect)
                                     (ek : effect-continuation))
  => mcone-wave-hole-result
  (using (co c :- mcone-wave-coalescer)
    (let* ((hid    (mcone-wave-park-effect-hole-id req))
           (done-c (make-completion (list 'mcone-hole-wave hid)))
           (slot   (make-mcone-parked-slot hid req ek done-c)))
      (let-values (((aborted-res to-fire)
                    (let cas ()
                      (let ((st (:- (struct-atomic-ref mcone-wave-coalescer co state acquire) %mcone-barrier-state)))
                        (if (%mcone-barrier-state-aborted? st)
                          (values (make-mcone-wave-hole-result hid (%mcone-barrier-state-abort-reason st) 0 -1 0 #f #f) #f)
                          (let* ((rem    (%mcone-barrier-state-remaining-active st))
                                 (parked (cons slot (%mcone-barrier-state-parked-rev st)))
                                 (fire?  (fx>= (length parked) rem))
                                 (nxt    (make-%mcone-barrier-state rem (if fire? '() parked) #f 'none)))
                            (if (eq? (struct-atomic-cas! mcone-wave-coalescer co state st nxt acquire-release) st)
                              (begin
                                (when (mcone-trace-recorder? co.trace-rec)
                                  (record-mcone-trace-event! co.trace-rec 'park-hole hid (mcone-wave-park-effect-dred-epoch req) #t))
                                (values #f (and fire? parked)))
                              (cas))))))))
        (cond
         (aborted-res (:- aborted-res mcone-wave-hole-result))
         (else
          (when to-fire
            (%dispatch-coalesced-batch! c to-fire))
          (:- (completion-wait! done-c) mcone-wave-hole-result)))))))

;; Retire a hole actor via single-CAS barrier transition (0 mutexes).
(def (mcone-coalescer-retire-hole! (c : mcone-wave-coalescer)) => :void
  (using (co c :- mcone-wave-coalescer)
    (let ((to-fire
           (let cas ()
             (let* ((st     (:- (struct-atomic-ref mcone-wave-coalescer co state acquire) %mcone-barrier-state))
                    (rem    (fxmax 0 (fx- (%mcone-barrier-state-remaining-active st) 1)))
                    (parked (%mcone-barrier-state-parked-rev st))
                    (ab?    (%mcone-barrier-state-aborted? st))
                    (rsn    (%mcone-barrier-state-abort-reason st))
                    (fire?  (and (not ab?) (pair? parked) (fx>= (length parked) rem)))
                    (nxt    (make-%mcone-barrier-state rem (if fire? '() parked) ab? rsn)))
               (if (eq? (struct-atomic-cas! mcone-wave-coalescer co state st nxt acquire-release) st)
                 (and fire? parked)
                 (cas))))))
      (when to-fire
        (%dispatch-coalesced-batch! c to-fire))))
  (void))

;; Fail-closed single-CAS abort waking all currently parked holes immediately (0 mutexes).
(def (mcone-coalescer-abort-all! (c : mcone-wave-coalescer) (reason : :symbol := 'aborted)) => :void
  (using (co c :- mcone-wave-coalescer)
    (let ((waiters
           (let cas ()
             (let* ((st  (:- (struct-atomic-ref mcone-wave-coalescer co state acquire) %mcone-barrier-state))
                    (nxt (make-%mcone-barrier-state (%mcone-barrier-state-remaining-active st) '() #t reason)))
               (if (eq? (struct-atomic-cas! mcone-wave-coalescer co state st nxt acquire-release) st)
                 (%mcone-barrier-state-parked-rev st)
                 (cas))))))
      (for-each
        (lambda ((sl :- mcone-parked-slot))
          (completion-try-post!
            sl.done-c
            (make-mcone-wave-hole-result sl.hole-id reason 0 -1 0 #f #f)))
        waiters)))
  (void))

(def (mcone-coalescer-stats (c : mcone-wave-coalescer))
  (using (co c :- mcone-wave-coalescer)
    (list (cons 'batches-fired  (:- (struct-atomic-ref mcone-wave-coalescer co batches-fired acquire) :fixnum))
          (cons 'gpu-waves      (:- (struct-atomic-ref mcone-wave-coalescer co gpu-waves-fired acquire) :fixnum))
          (cons 'max-batch-size (:- (struct-atomic-ref mcone-wave-coalescer co max-batch-size acquire) :fixnum))
          (cons 'stale-rejected (:- (struct-atomic-ref mcone-wave-coalescer co stale-rejected acquire) :fixnum)))))
