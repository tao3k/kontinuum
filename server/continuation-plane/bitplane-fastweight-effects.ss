;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/continuation-plane/bitplane-fastweight-effects
;;; Feature:   Compile-Time Certified Algebraic Effect Bus & Parked-Continuation
;;;            LSB Plane Coalescing Barrier for Wave F (Progressive Bit-Plane
;;;            Zero-ULP Decoding, MoE Top-K Expert Interval Pruning, Local
;;;            Depth Early-Exit, and Online Symbolic Fast-Weights Distillation).
;;;
;;; Unites all 4 Koka `KUse` prompt specialization modes + `with-certified-frame`:
;;;   1. `probe-fast-weight`           ('tail-resumptive, 0 continuation capture)
;;;   2. `certify-msb-interval`        ('tail-resumptive, 0 continuation capture)
;;;   3. `prune-moe-experts`           ('tail-resumptive, 0 continuation capture)
;;;   4. `check-local-exit`            ('tail-resumptive, 0 continuation capture)
;;;   5. `abort-wave-f-turn`           ('abort-only, 0 capture, fail-closed abort)
;;;   6. `lazy-load-lsb-plane`         (linear CAS `park-effect-k!` + 44-bit QSBR
;;;                                     epoch pin + coalesced LSB upgrade barrier)
;;;   7. `speculate-fastweight-distill`('multi-shot COW `clone-effect-k!` branch)
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`.

(import :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/server/continuation-plane/effect-handlers
        :tao3k/kontinuum/server/continuation-plane/effect-syntax
        :tao3k/kontinuum/server/epistemic-plane/bitplane-fastweight-mop)

(export
  ;; 1. Typed `final: #t` Wave F Effect Payloads & Turn Receipt
  (struct-out ef-probe-fastweight-req)
  (struct-out ef-msb-interval-req)
  (struct-out ef-moe-prune-req)
  (struct-out ef-local-exit-req)
  (struct-out ef-lazy-lsb-req)
  (struct-out ef-distill-spec-req)
  (struct-out ef-abort-wave-f-req)
  (struct-out wave-f-turn-receipt)

  ;; 2. Typed `perform!` Wrappers
  perform-probe-fast-weight!
  perform-certify-msb-interval!
  perform-prune-moe-experts!
  perform-check-local-exit!
  perform-lazy-load-lsb-plane!
  perform-speculate-fastweight-distill!
  perform-abort-wave-f-turn!

  ;; 3. Compile-Time Certified Effect Manifests & Combinators
  +tail-wave-f-effects-manifest+
  +full-wave-f-effects-manifest+
  with-tail-wave-f-effects
  with-full-wave-f-effects
  with-wave-f-certified-frame

  ;; 4. Parked-Continuation Coalescing LSB Plane Barrier
  (struct-out lsb-parked-slot)
  (struct-out lsb-plane-coalescer)
  make-lsb-plane-coalescer-barrier
  lsb-coalescer-submit-parked!
  lsb-coalescer-retire-slot!
  lsb-coalescer-abort-all!
  lsb-coalescer-stats

  ;; 5. 128B `still` Telemetry Sink & Collector
  default-wave-f-effects-telemetry-sink
  BitPlaneFastWeightEffectsCollector.
  wave-f-effects-metrics
  reset-wave-f-effects-metrics!)

;; ============================================================================
;; 1. Typed `final: #t` Wave F Effect Payloads & Turn Receipt
;; ============================================================================

(defstruct ef-probe-fastweight-req
  ((prompt-str    : :string)
   (regime-sym    : :symbol)
   (cur-epoch     : :fixnum)
   (inv-cone-mask : :fixnum))
  final: #t)

(defstruct ef-msb-interval-req
  ((probe      : msb-plane-probe)
   (regime-sym : :symbol))
  final: #t)

(defstruct ef-moe-prune-req
  ((total-experts   : :fixnum)
   (visited-experts : :fixnum)
   (partial-top     : :fixnum)
   (partial-runner  : :fixnum)
   (rem-bound       : :fixnum))
  final: #t)

(defstruct ef-local-exit-req
  ((exit-layer      : :fixnum)
   (z1              : :fixnum)
   (z2              : :fixnum)
   (local-rem-bound : :fixnum))
  final: #t)

(defstruct ef-lazy-lsb-req
  ((req-id     : :string)
   (step-idx   : :fixnum)
   (probe      : msb-plane-probe)
   (dred-epoch : :fixnum))
  final: #t)

(defstruct ef-distill-spec-req
  ((rule        : symbolic-fast-weight-rule)
   (proposer-id : :fixnum)
   (endorser-id : :fixnum)
   (root-valid? : :boolean))
  final: #t)

(defstruct ef-abort-wave-f-req
  ((reason : :symbol)
   (detail : :string))
  final: #t)

(defstruct wave-f-turn-receipt
  ((req-id                  : :string)
   (status                  : :symbol) ;; 'ok-fastweight | 'ok-fastweight-mcone | 'ok-progressive | 'aborted-dred | 'aborted-error
   (abort-reason            : :symbol)
   (output-text             : :string)
   (tokens-emitted          : :fixnum)
   (gpu-waves-executed      : :fixnum)
   (msb-skips               : :fixnum)
   (lsb-upgrades            : :fixnum)
   (lsb-wasted              : :fixnum)
   (moe-experts-pruned      : :fixnum)
   (local-exit-layer        : :fixnum)
   (dram-bytes-read         : :fixnum)
   (dram-bytes-saved        : :fixnum)
   (fastweight-hit?         : :boolean)
   (fastweight-rule-id      : :string)
   (fastweight-distilled?   : :boolean)
   (dred-stale-rejects      : :fixnum)
   (done-emitted?           : :boolean)
   (lease-conserved?        : :boolean)
   (refinement-ok?          : :boolean)
   (refinement-violations   : :list))
  final: #t)

;; ============================================================================
;; 2. 128B `still` Telemetry Sink & Collector
;; ============================================================================

;; Slots:
;;   0=tail-fastweight-probes  1=tail-msb-checks       2=tail-moe-prunes
;;   3=tail-local-exits        4=abort-turns           5=lsb-continuations-parked
;;   6=lsb-batches-coalesced   7=lsb-slots-resumed     8=lsb-stale-dred-rejects
;;   9=distill-cow-clones
(def default-wave-f-effects-telemetry-sink
  (make-still-telemetry-sink
    16
    '(wave-f-fx-tail-fastweight-probes
      wave-f-fx-tail-msb-checks
      wave-f-fx-tail-moe-prunes
      wave-f-fx-tail-local-exits
      wave-f-fx-abort-turns
      wave-f-fx-lsb-continuations-parked
      wave-f-fx-lsb-batches-coalesced
      wave-f-fx-lsb-slots-resumed
      wave-f-fx-lsb-stale-dred-rejects
      wave-f-fx-distill-cow-clones)))

(.def (BitPlaneFastWeightEffectsCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'wave-f-bitplane-fastweight-effects-telemetry
  implementation-name: 'still-slab-backed-wave-f-effects-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-wave-f-effects-telemetry-sink)

(def (reset-wave-f-effects-metrics!) => :void
  (telemetry-sink-reset! default-wave-f-effects-telemetry-sink)
  (void))

(def (wave-f-effects-metrics) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-wave-f-effects-telemetry-sink idx)))
                s))))
    `((tail-fastweight-probes   . ,(rd 0))
      (tail-msb-checks          . ,(rd 1))
      (tail-moe-prunes          . ,(rd 2))
      (tail-local-exits         . ,(rd 3))
      (abort-turns              . ,(rd 4))
      (lsb-continuations-parked . ,(rd 5))
      (lsb-batches-coalesced    . ,(rd 6))
      (lsb-slots-resumed        . ,(rd 7))
      (lsb-stale-dred-rejects   . ,(rd 8))
      (distill-cow-clones       . ,(rd 9)))))

;; ============================================================================
;; 3. Typed `perform!` Effect Wrappers
;; ============================================================================

(def (perform-probe-fast-weight! (prompt-str : :string)
                                 (regime-sym : :symbol)
                                 (cur-epoch : :fixnum)
                                 (inv-cone-mask : :fixnum))
  (perform! 'probe-fast-weight
            (make-ef-probe-fastweight-req prompt-str regime-sym cur-epoch inv-cone-mask)))

(def (perform-certify-msb-interval! (probe : msb-plane-probe)
                                    (regime-sym : :symbol)) => :symbol
  (:- (perform! 'certify-msb-interval (make-ef-msb-interval-req probe regime-sym))
      :symbol))

(def (perform-prune-moe-experts! (total-experts : :fixnum)
                                 (visited-experts : :fixnum)
                                 (partial-top : :fixnum)
                                 (partial-runner : :fixnum)
                                 (rem-bound : :fixnum)) => moe-prune-decision
  (:- (perform! 'prune-moe-experts
                (make-ef-moe-prune-req
                  total-experts visited-experts partial-top partial-runner rem-bound))
      moe-prune-decision))

(def (perform-check-local-exit! (exit-layer : :fixnum)
                                (z1 : :fixnum)
                                (z2 : :fixnum)
                                (local-rem-bound : :fixnum)) => local-depth-exit-decision
  (:- (perform! 'check-local-exit
                (make-ef-local-exit-req exit-layer z1 z2 local-rem-bound))
      local-depth-exit-decision))

(def (perform-lazy-load-lsb-plane! (req-id : :string)
                                   (step-idx : :fixnum)
                                   (probe : msb-plane-probe)
                                   (dred-epoch : :fixnum)) => lsb-upgrade-result
  (:- (perform! 'lazy-load-lsb-plane
                (make-ef-lazy-lsb-req req-id step-idx probe dred-epoch))
      lsb-upgrade-result))

(def (perform-speculate-fastweight-distill! (rule : symbolic-fast-weight-rule)
                                            (proposer-id : :fixnum)
                                            (endorser-id : :fixnum)
                                            (root-valid? : :boolean))
  (perform! 'speculate-fastweight-distill
            (make-ef-distill-spec-req rule proposer-id endorser-id root-valid?)))

(def (perform-abort-wave-f-turn! (reason : :symbol) (detail : :string))
  (perform! 'abort-wave-f-turn (make-ef-abort-wave-f-req reason detail)))

;; ============================================================================
;; 4. Compile-Time Certified Algebraic Effect Manifests & Combinators
;; ============================================================================

;; Hot pure tail-resumptive manifest (zero continuation capture, dispatch-kind='tail!)
(def +tail-wave-f-effects-manifest+
  (certified-effects-manifest
    ((probe-fast-weight    (req k) (resume-effect-k! k req))
     (certify-msb-interval (req k) (resume-effect-k! k req))
     (prune-moe-experts    (req k) (resume-effect-k! k req))
     (check-local-exit     (req k) (resume-effect-k! k req)))))

;; Full 4-mode manifest covering tail-resumptive + abort-only + parked LSB + COW distill
(def +full-wave-f-effects-manifest+
  (certified-effects-manifest
    ((probe-fast-weight            (req k) (resume-effect-k! k req))
     (certify-msb-interval         (req k) (resume-effect-k! k req))
     (prune-moe-experts            (req k) (resume-effect-k! k req))
     (check-local-exit             (req k) (resume-effect-k! k req))
     (abort-wave-f-turn            (req _k) req)
     (lazy-load-lsb-plane          (req k) (let ((f (lambda (r kk) (resume-effect-k! kk r)))) (f req k)))
     (speculate-fastweight-distill (req k) (let ((k2 (clone-effect-k! k))) (list (resume-effect-k! k req) (resume-effect-k! k2 req)))))))

;; Zero-capture `'tail-resumptive` handler stack
(def (with-tail-wave-f-effects (on-probe-fw : :procedure)
                               (on-msb-check : :procedure)
                               (on-moe-prune : :procedure)
                               (on-local-exit : :procedure)
                               (thunk : :procedure))
  (with-certified-effects
    ((probe-fast-weight
       (req k)
       (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 0 1)
       (resume-effect-k! k (on-probe-fw (:- req ef-probe-fastweight-req))))
     (certify-msb-interval
       (req k)
       (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 1 1)
       (resume-effect-k! k (on-msb-check (:- req ef-msb-interval-req))))
     (prune-moe-experts
       (req k)
       (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 2 1)
       (resume-effect-k! k (on-moe-prune (:- req ef-moe-prune-req))))
     (check-local-exit
       (req k)
       (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 3 1)
       (resume-effect-k! k (on-local-exit (:- req ef-local-exit-req)))))
    (thunk)))

;; Full 4-mode handler stack: 4 zero-capture tail + 1 abort + 1 zero-GC linear-park LSB + 1 COW multi-shot distill
(def (with-full-wave-f-effects (on-probe-fw : :procedure)
                               (on-msb-check : :procedure)
                               (on-moe-prune : :procedure)
                               (on-local-exit : :procedure)
                               (on-abort : :procedure)
                               (on-lazy-lsb : :procedure)
                               (on-spec-distill : :procedure)
                               (thunk : :procedure))
  (let ((tbl
         (make-effect-handler-table
           (cons 'probe-fast-weight
                 (make-tail-effect-handler
                   (lambda (req)
                     (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 0 1)
                     (on-probe-fw (:- req ef-probe-fastweight-req)))))
           (cons 'certify-msb-interval
                 (make-tail-effect-handler
                   (lambda (req)
                     (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 1 1)
                     (on-msb-check (:- req ef-msb-interval-req)))))
           (cons 'prune-moe-experts
                 (make-tail-effect-handler
                   (lambda (req)
                     (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 2 1)
                     (on-moe-prune (:- req ef-moe-prune-req)))))
           (cons 'check-local-exit
                 (make-tail-effect-handler
                   (lambda (req)
                     (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 3 1)
                     (on-local-exit (:- req ef-local-exit-req)))))
           (cons 'abort-wave-f-turn
                 (make-abort-effect-handler
                   (lambda (req)
                     (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 4 1)
                     (on-abort (:- req ef-abort-wave-f-req)))))
           (cons 'lazy-load-lsb-plane
                 (make-linear-park-effect-handler
                   (lambda (req k)
                     (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 5 1)
                     (on-lazy-lsb (:- req ef-lazy-lsb-req) k))))
           (cons 'speculate-fastweight-distill
                 (lambda (req k)
                   (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 9 1)
                   (let ((dup (clone-effect-k! k)))
                     (on-spec-distill (:- req ef-distill-spec-req) k dup)))))))
    (with-effect-handlers/kind 'full tbl thunk 'wave-f-full-prompt #t)))

;; Compile-time `with-certified-frame` binding a static Wave F demand descriptor
(def (with-wave-f-certified-frame (thunk : :procedure))
  (with-certified-frame (1 (thunk) (wave-f-bitplane-fastweight-cone))
    (thunk)))

;; ============================================================================
;; 5. Parked-Continuation Coalescing LSB Plane Barrier
;; ============================================================================

(defstruct lsb-parked-slot
  ((req    : lsb-upgrade-request)
   (k      : :t)       ;; parked `effect-continuation` (44-bit QSBR epoch pinned!)
   (done-c : :t))      ;; completion holding resumed value
  final: #t)

(defstruct lsb-plane-coalescer
  ((decoder        : ProgressiveBitPlaneIface)
   (expected-box   : :t)   ;; atomic-fxbox of remaining active slots
   (mu             : :t)
   (parked-box     : :t)   ;; box of list of lsb-parked-slot
   (closed-box     : :t)   ;; atomic-fxbox (0=open, 1=flushed/aborted)
   (waves-box      : :t)   ;; atomic-fxbox coalesced LSB waves
   (resumed-box    : :t)   ;; atomic-fxbox live slots resumed
   (stale-box      : :t)   ;; atomic-fxbox DRED-invalidated stale rejections
   (pre-flush-hook : :t))  ;; #f or (slots-list) -> void (deterministic pre-flush DRED hook!)
  final: #t)

(def (make-lsb-plane-coalescer-barrier (decoder : ProgressiveBitPlaneIface)
                                       (expected-slots : :fixnum)
                                       (pre-flush-hook #f)) => lsb-plane-coalescer
  (make-lsb-plane-coalescer
    decoder
    (make-atomic-fxbox (fxmax 0 expected-slots))
    (make-mutex 'lsb-plane-coalescer)
    (box '())
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    pre-flush-hook))

(def (%lsb-slot-aborted-res (sl : lsb-parked-slot) (status : :symbol)) => lsb-upgrade-result
  (let* ((req   (lsb-parked-slot-req sl))
         (probe (lsb-upgrade-request-probe req)))
    (make-lsb-upgrade-result
      (lsb-upgrade-request-req-id req)
      (lsb-upgrade-request-step-idx req)
      (msb-plane-probe-top-tok probe)
      0 0 "" 0 status)))

(def (%lsb-post-slot-result! (c : lsb-plane-coalescer)
                             (sl : lsb-parked-slot)
                             (res : lsb-upgrade-result)) => :void
  (let ((dc (lsb-parked-slot-done-c sl)))
    (if (eq? (lsb-upgrade-result-status res) 'ok)
      (begin
        (atomic-fxbox-fetch-add! (lsb-plane-coalescer-resumed-box c) 1 (memory-order relaxed))
        (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 7 1))
      (begin
        (atomic-fxbox-fetch-add! (lsb-plane-coalescer-stale-box c) 1 (memory-order relaxed))
        (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 8 1)))
    (completion-try-post! dc res))
  (void))

(def (%lsb-flush-parked-slots! (c : lsb-plane-coalescer) (slots : :list)) => :void
  (unless (null? slots)
    (let* ((rev-slots (reverse slots))
           (hook      (lsb-plane-coalescer-pre-flush-hook c))
           (live-slots '())
           (dead-slots '()))
      ;; Optional deterministic pre-flush hook (e.g., adversarial DRED firing AFTER all
      ;; slots have parked at the LSB barrier and BEFORE the coalesced LSB wave executes!)
      (when (procedure? hook)
        (hook rev-slots))
      ;; Partition into live (dirty=0) vs DRED-invalidated (dirty=1):
      ;; DRED-invalidated slots NEVER hit the LSB DRAM decoder (0 wasted bytes!).
      (for-each
        (lambda (sl)
          (let ((s (:- sl lsb-parked-slot)))
            (if (effect-continuation-dirty? (:- (lsb-parked-slot-k s) effect-continuation))
              (set! dead-slots (cons s dead-slots))
              (set! live-slots (cons s live-slots)))))
        rev-slots)
      ;; Immediately fail-closed all dirty slots (0 LSB bytes read!)
      (for-each
        (lambda (sl)
          (%lsb-post-slot-result! c (:- sl lsb-parked-slot)
                                  (%lsb-slot-aborted-res (:- sl lsb-parked-slot) 'aborted-dred)))
        (reverse dead-slots))
      ;; Execute ONE coalesced LSB upgrade batch across all live ambiguous tokens!
      (let ((ordered-live (reverse live-slots)))
        (unless (null? ordered-live)
          (let* ((reqs (map (lambda (s) (lsb-parked-slot-req (:- s lsb-parked-slot)))
                            ordered-live))
                 (results
                  (with-catch
                    (lambda (_e)
                      (map (lambda (s)
                             (%lsb-slot-aborted-res (:- s lsb-parked-slot) 'aborted-error))
                           ordered-live))
                    (lambda ()
                      (atomic-fxbox-fetch-add! (lsb-plane-coalescer-waves-box c) 1 (memory-order relaxed))
                      (telemetry-sink-record-slot! default-wave-f-effects-telemetry-sink 6 1)
                      (using (dec (lsb-plane-coalescer-decoder c) :- ProgressiveBitPlaneIface)
                        (dec.upgrade-lsb-batch! reqs))))))
            (let lp ((ss ordered-live) (rs results))
              (when (pair? ss)
                (let* ((sl  (:- (car ss) lsb-parked-slot))
                       (res (if (pair? rs)
                              (:- (car rs) lsb-upgrade-result)
                              (%lsb-slot-aborted-res sl 'aborted-error))))
                  (%lsb-post-slot-result! c sl res)
                  (lp (cdr ss) (if (pair? rs) (cdr rs) '()))))))))))
  (void))

;; Submits an already-parked `effect-continuation` `ek` into the coalescing LSB
;; barrier and waits on its own thread until the coalesced batch completes!
(def (lsb-coalescer-submit-parked! (c : lsb-plane-coalescer)
                                   (ef-req : ef-lazy-lsb-req)
                                   (ek : effect-continuation)) => lsb-upgrade-result
  (let* ((dred-ep (ef-lazy-lsb-req-dred-epoch ef-req))
         (lreq    (make-lsb-upgrade-request
                    (ef-lazy-lsb-req-req-id ef-req)
                    (ef-lazy-lsb-req-step-idx ef-req)
                    (ef-lazy-lsb-req-probe ef-req)
                    dred-ep))
         (dc      (make-completion 'lsb-parked-slot))
         (sl      (make-lsb-parked-slot lreq ek dc))
         (to-flush #f))
    (mutex-lock! (lsb-plane-coalescer-mu c))
    (unwind-protect
      (if (fx= (atomic-fxbox-ref (lsb-plane-coalescer-closed-box c) (memory-order acquire)) 1)
        (begin
          (invalidate-effect-k! ek)
          (set! to-flush (list sl)))
        (let* ((cur (cons sl (unbox (lsb-plane-coalescer-parked-box c))))
               (exp (atomic-fxbox-ref (lsb-plane-coalescer-expected-box c) (memory-order acquire))))
          (set-box! (lsb-plane-coalescer-parked-box c) cur)
          (when (fx>= (length cur) exp)
            (set-box! (lsb-plane-coalescer-parked-box c) '())
            (atomic-fxbox-set! (lsb-plane-coalescer-closed-box c) 1 (memory-order release))
            (set! to-flush cur))))
      (mutex-unlock! (lsb-plane-coalescer-mu c)))
    (when to-flush
      (%lsb-flush-parked-slots! c to-flush))
    (:- (completion-wait! dc) lsb-upgrade-result)))

;; Retires one slot that was resolved via MSB-only (0 LSB bytes!), shrinking the
;; barrier quorum so parked ambiguous siblings flush immediately without deadlock.
(def (lsb-coalescer-retire-slot! (c : lsb-plane-coalescer)) => :void
  (let ((to-flush #f))
    (mutex-lock! (lsb-plane-coalescer-mu c))
    (unwind-protect
      (when (fx= (atomic-fxbox-ref (lsb-plane-coalescer-closed-box c) (memory-order acquire)) 0)
        (let* ((prev (atomic-fxbox-fetch-add! (lsb-plane-coalescer-expected-box c) -1
                                              (memory-order acquire-release)))
               (rem  (fxmax 0 (fx- prev 1)))
               (cur  (unbox (lsb-plane-coalescer-parked-box c))))
          (when (and (pair? cur) (fx>= (length cur) rem))
            (set-box! (lsb-plane-coalescer-parked-box c) '())
            (atomic-fxbox-set! (lsb-plane-coalescer-closed-box c) 1 (memory-order release))
            (set! to-flush cur))))
      (mutex-unlock! (lsb-plane-coalescer-mu c)))
    (when to-flush
      (%lsb-flush-parked-slots! c to-flush)))
  (void))

;; Instant causal DRED invalidation of all currently parked LSB continuations:
;; flips the 60-bit atomic `dirty` bit via `invalidate-effect-k!` (ZERO TOCTOU!)
;; and flushes them as aborted with ZERO LSB DRAM reads!
(def (lsb-coalescer-abort-all! (c : lsb-plane-coalescer)) => :fixnum
  (let ((to-abort '()))
    (mutex-lock! (lsb-plane-coalescer-mu c))
    (unwind-protect
      (begin
        (atomic-fxbox-set! (lsb-plane-coalescer-closed-box c) 1 (memory-order release))
        (set! to-abort (unbox (lsb-plane-coalescer-parked-box c)))
        (set-box! (lsb-plane-coalescer-parked-box c) '())
        (for-each
          (lambda (sl)
            (invalidate-effect-k! (:- (lsb-parked-slot-k (:- sl lsb-parked-slot)) effect-continuation)))
          to-abort))
      (mutex-unlock! (lsb-plane-coalescer-mu c)))
    (unless (null? to-abort)
      (%lsb-flush-parked-slots! c to-abort))
    (length to-abort)))

(def (lsb-coalescer-stats (c : lsb-plane-coalescer)) => :list
  `((lsb-waves-coalesced . ,(atomic-fxbox-ref (lsb-plane-coalescer-waves-box c) (memory-order acquire)))
    (lsb-slots-resumed   . ,(atomic-fxbox-ref (lsb-plane-coalescer-resumed-box c) (memory-order acquire)))
    (lsb-stale-rejects   . ,(atomic-fxbox-ref (lsb-plane-coalescer-stale-box c) (memory-order acquire)))))
