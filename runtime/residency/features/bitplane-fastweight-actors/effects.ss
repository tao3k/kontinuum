;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/bitplane-fastweight-actors/effects
;;; Feature:   Compile-Time Certified Algebraic Effect Bus & Parked-Continuation
;;;            LSB Plane Coalescing Barrier for execution wave (Progressive Bit-Plane
;;;            Zero-ULP Decoding, MoE Top-K Expert Interval Pruning, Local
;;;            Depth Early-Exit, and Online Symbolic Fast-Weights Distillation).
;;;
;;; Unites all 4 Koka `KUse` prompt specialization modes + `with-certified-frame`:
;;;   1. `probe-fast-weight`           ('tail-resumptive, 0 continuation capture)
;;;   2. `certify-msb-interval`        ('tail-resumptive, 0 continuation capture)
;;;   3. `prune-moe-experts`           ('tail-resumptive, 0 continuation capture)
;;;   4. `check-local-exit`            ('tail-resumptive, 0 continuation capture)
;;;   5. `abort-bitplane-fw-turn`           ('abort-only, 0 capture, fail-closed abort)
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
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/syntax
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/types
        :tao3k/kontinuum/runtime/epistemic-collapse/features/bitplane-fastweight/mop)

(export
  ;; 1. Typed `final: #t` execution wave Effect Payloads & Turn Receipt
  (struct-out ef-probe-fastweight-req)
  (struct-out ef-msb-interval-req)
  (struct-out ef-moe-prune-req)
  (struct-out ef-local-exit-req)
  (struct-out ef-lazy-lsb-req)
  (struct-out ef-distill-spec-req)
  (struct-out ef-abort-bitplane-fw-req)
  (struct-out bitplane-fw-turn-receipt)

  ;; 2. Typed `perform!` Wrappers
  perform-probe-fast-weight!
  perform-certify-msb-interval!
  perform-prune-moe-experts!
  perform-check-local-exit!
  perform-lazy-load-lsb-plane!
  perform-speculate-fastweight-distill!
  perform-abort-bitplane-fw-turn!

  ;; 3. Compile-Time Certified Effect Manifests & Combinators
  +tail-bitplane-fw-effects-manifest+
  +full-bitplane-fw-effects-manifest+
  with-tail-bitplane-fw-effects
  with-full-bitplane-fw-effects
  with-bitplane-fw-certified-frame

  ;; 4. Parked-Continuation Coalescing LSB Plane Barrier
  (struct-out lsb-parked-slot)
  (struct-out lsb-plane-coalescer)
  make-lsb-plane-coalescer-barrier
  lsb-coalescer-submit-parked!
  lsb-coalescer-retire-slot!
  lsb-coalescer-abort-all!
  lsb-coalescer-stats

  ;; 5. 128B `still` Telemetry Sink & Collector
  default-bitplane-fw-effects-telemetry-sink
  BitPlaneFastWeightEffectsCollector.
  bitplane-fw-effects-metrics
  reset-bitplane-fw-effects-metrics!)

;; ============================================================================
;; 1. Typed `final: #t` execution wave Effect Payloads & Turn Receipt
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

(defstruct ef-abort-bitplane-fw-req
  ((reason : :symbol)
   (detail : :string))
  final: #t)

(defstruct bitplane-fw-turn-receipt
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
(def default-bitplane-fw-effects-telemetry-sink
  (make-still-telemetry-sink
    16
    '(bitplane-fw-fx-tail-fastweight-probes
      bitplane-fw-fx-tail-msb-checks
      bitplane-fw-fx-tail-moe-prunes
      bitplane-fw-fx-tail-local-exits
      bitplane-fw-fx-abort-turns
      bitplane-fw-fx-lsb-continuations-parked
      bitplane-fw-fx-lsb-batches-coalesced
      bitplane-fw-fx-lsb-slots-resumed
      bitplane-fw-fx-lsb-stale-dred-rejects
      bitplane-fw-fx-distill-cow-clones)))

(.def (BitPlaneFastWeightEffectsCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'bitplane-fw-bitplane-fastweight-effects-telemetry
  implementation-name: 'still-slab-backed-bitplane-fw-effects-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-bitplane-fw-effects-telemetry-sink)

(def (reset-bitplane-fw-effects-metrics!) => :void
  (telemetry-sink-reset! default-bitplane-fw-effects-telemetry-sink)
  (void))

(def (bitplane-fw-effects-metrics) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-bitplane-fw-effects-telemetry-sink idx)))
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

(def (perform-abort-bitplane-fw-turn! (reason : :symbol) (detail : :string))
  (perform! 'abort-bitplane-fw-turn (make-ef-abort-bitplane-fw-req reason detail)))

;; ============================================================================
;; 4. Compile-Time Certified Algebraic Effect Manifests & Combinators
;; ============================================================================

;; Hot pure tail-resumptive manifest (zero continuation capture, dispatch-kind='tail!)
(def +tail-bitplane-fw-effects-manifest+
  (certified-effects-manifest
    ((probe-fast-weight    (req k) (resume-effect-k! k req))
     (certify-msb-interval (req k) (resume-effect-k! k req))
     (prune-moe-experts    (req k) (resume-effect-k! k req))
     (check-local-exit     (req k) (resume-effect-k! k req)))))

;; Full 4-mode manifest covering tail-resumptive + abort-only + parked LSB + COW distill
(def +full-bitplane-fw-effects-manifest+
  (certified-effects-manifest
    ((probe-fast-weight            (req k) (resume-effect-k! k req))
     (certify-msb-interval         (req k) (resume-effect-k! k req))
     (prune-moe-experts            (req k) (resume-effect-k! k req))
     (check-local-exit             (req k) (resume-effect-k! k req))
     (abort-bitplane-fw-turn            (req _k) req)
     (lazy-load-lsb-plane          (req k) (let ((f (lambda (r kk) (resume-effect-k! kk r)))) (f req k)))
     (speculate-fastweight-distill (req k) (let ((k2 (clone-effect-k! k))) (list (resume-effect-k! k req) (resume-effect-k! k2 req)))))))

;; Zero-capture `'tail-resumptive` handler stack
(def (with-tail-bitplane-fw-effects (on-probe-fw : :procedure)
                               (on-msb-check : :procedure)
                               (on-moe-prune : :procedure)
                               (on-local-exit : :procedure)
                               (thunk : :procedure))
  (with-certified-effects
    ((probe-fast-weight
       (req k)
       (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 0 1)
       (resume-effect-k! k (on-probe-fw (:- req ef-probe-fastweight-req))))
     (certify-msb-interval
       (req k)
       (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 1 1)
       (resume-effect-k! k (on-msb-check (:- req ef-msb-interval-req))))
     (prune-moe-experts
       (req k)
       (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 2 1)
       (resume-effect-k! k (on-moe-prune (:- req ef-moe-prune-req))))
     (check-local-exit
       (req k)
       (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 3 1)
       (resume-effect-k! k (on-local-exit (:- req ef-local-exit-req)))))
    (thunk)))

;; Full 4-mode handler stack: 4 zero-capture tail + 1 abort + 1 zero-GC linear-park LSB + 1 COW multi-shot distill
(def (with-full-bitplane-fw-effects (on-probe-fw : :procedure)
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
                     (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 0 1)
                     (on-probe-fw (:- req ef-probe-fastweight-req)))))
           (cons 'certify-msb-interval
                 (make-tail-effect-handler
                   (lambda (req)
                     (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 1 1)
                     (on-msb-check (:- req ef-msb-interval-req)))))
           (cons 'prune-moe-experts
                 (make-tail-effect-handler
                   (lambda (req)
                     (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 2 1)
                     (on-moe-prune (:- req ef-moe-prune-req)))))
           (cons 'check-local-exit
                 (make-tail-effect-handler
                   (lambda (req)
                     (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 3 1)
                     (on-local-exit (:- req ef-local-exit-req)))))
           (cons 'abort-bitplane-fw-turn
                 (make-abort-effect-handler
                   (lambda (req)
                     (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 4 1)
                     (on-abort (:- req ef-abort-bitplane-fw-req)))))
           (cons 'lazy-load-lsb-plane
                 (make-linear-park-effect-handler
                   (lambda (req k)
                     (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 5 1)
                     (on-lazy-lsb (:- req ef-lazy-lsb-req) k))))
           (cons 'speculate-fastweight-distill
                 (lambda (req k)
                   (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 9 1)
                   (let ((dup (clone-effect-k! k)))
                     (on-spec-distill (:- req ef-distill-spec-req) k dup)))))))
    (with-effect-handlers/kind 'full tbl thunk 'bitplane-fw-full-prompt #t)))

;; Compile-time `with-certified-frame` binding a static execution wave demand descriptor
(def (with-bitplane-fw-certified-frame (thunk : :procedure))
  (with-certified-frame (1 (thunk) (bitplane-fw-bitplane-fastweight-cone))
    (thunk)))

;; ============================================================================
;; 5. Parked-Continuation Coalescing LSB Plane Barrier
;; ============================================================================

(defstruct lsb-parked-slot
  ((req    : lsb-upgrade-request)
   (k      : :t)       ;; parked `effect-continuation` (44-bit QSBR epoch pinned!)
   (done-c : :t))      ;; completion holding resumed value
  final: #t)

(defstruct %lsb-barrier-state
  ((expected : :fixnum)
   (parked   : :list)
   (closed?  : :boolean))
  final: #t)

(defstruct lsb-plane-coalescer
  ((decoder        : ProgressiveBitPlaneIface)
   (state          :- :t)   ;; inline atomic `%lsb-barrier-state` (single-CAS barrier, 0 mutexes)
   (waves-box      : :t)    ;; atomic-fxbox coalesced LSB waves
   (resumed-box    : :t)    ;; atomic-fxbox live slots resumed
   (stale-box      : :t)    ;; atomic-fxbox DRED-invalidated stale rejections
   (pre-flush-hook : :t))   ;; #f or (slots-list) -> void (deterministic pre-flush DRED hook!)
  final: #t)

(def (make-lsb-plane-coalescer-barrier (decoder : ProgressiveBitPlaneIface)
                                       (expected-slots : :fixnum)
                                       (pre-flush-hook #f)) => lsb-plane-coalescer
  (make-lsb-plane-coalescer
    decoder
    (make-%lsb-barrier-state (fxmax 0 expected-slots) '() #f)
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
        (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 7 1))
      (begin
        (atomic-fxbox-fetch-add! (lsb-plane-coalescer-stale-box c) 1 (memory-order relaxed))
        (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 8 1)))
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
                      (telemetry-sink-record-slot! default-bitplane-fw-effects-telemetry-sink 6 1)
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

;; Submits an already-parked `effect-continuation` `ek` into the single-CAS coalescing
;; LSB barrier and waits on its own thread until the coalesced batch completes (0 mutexes).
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
         (to-flush
          (let cas ()
            (let ((st (:- (struct-atomic-ref lsb-plane-coalescer c state acquire) %lsb-barrier-state)))
              (if (%lsb-barrier-state-closed? st)
                (begin
                  (invalidate-effect-k! ek)
                  (list sl))
                (let* ((exp    (%lsb-barrier-state-expected st))
                       (parked (cons sl (%lsb-barrier-state-parked st)))
                       (fire?  (fx>= (length parked) exp))
                       (nxt    (if fire?
                                 (make-%lsb-barrier-state exp '() #t)
                                 (make-%lsb-barrier-state exp parked #f))))
                  (if (eq? (struct-atomic-cas! lsb-plane-coalescer c state st nxt acquire-release) st)
                    (and fire? parked)
                    (cas))))))))
    (when to-flush
      (%lsb-flush-parked-slots! c to-flush))
    (:- (completion-wait! dc) lsb-upgrade-result)))

;; Retires one slot resolved via MSB-only (0 LSB bytes!), shrinking barrier quorum via single CAS.
(def (lsb-coalescer-retire-slot! (c : lsb-plane-coalescer)) => :void
  (let ((to-flush
         (let cas ()
           (let ((st (:- (struct-atomic-ref lsb-plane-coalescer c state acquire) %lsb-barrier-state)))
             (if (%lsb-barrier-state-closed? st)
               #f
               (let* ((rem    (fxmax 0 (fx- (%lsb-barrier-state-expected st) 1)))
                      (parked (%lsb-barrier-state-parked st))
                      (fire?  (and (pair? parked) (fx>= (length parked) rem)))
                      (nxt    (if fire?
                                (make-%lsb-barrier-state rem '() #t)
                                (make-%lsb-barrier-state rem parked #f))))
                 (if (eq? (struct-atomic-cas! lsb-plane-coalescer c state st nxt acquire-release) st)
                   (and fire? parked)
                   (cas))))))))
    (when to-flush
      (%lsb-flush-parked-slots! c to-flush)))
  (void))

;; Instant causal DRED invalidation of all currently parked LSB continuations (0 mutexes).
(def (lsb-coalescer-abort-all! (c : lsb-plane-coalescer)) => :fixnum
  (let ((to-abort
         (let cas ()
           (let* ((st  (:- (struct-atomic-ref lsb-plane-coalescer c state acquire) %lsb-barrier-state))
                  (nxt (make-%lsb-barrier-state (%lsb-barrier-state-expected st) '() #t)))
             (if (eq? (struct-atomic-cas! lsb-plane-coalescer c state st nxt acquire-release) st)
               (%lsb-barrier-state-parked st)
               (cas))))))
    (for-each
      (lambda (sl)
        (invalidate-effect-k! (:- (lsb-parked-slot-k (:- sl lsb-parked-slot)) effect-continuation)))
      to-abort)
    (unless (null? to-abort)
      (%lsb-flush-parked-slots! c to-abort))
    (length to-abort)))

(def (lsb-coalescer-stats (c : lsb-plane-coalescer)) => :list
  `((lsb-waves-coalesced . ,(atomic-fxbox-ref (lsb-plane-coalescer-waves-box c) (memory-order acquire)))
    (lsb-slots-resumed   . ,(atomic-fxbox-ref (lsb-plane-coalescer-resumed-box c) (memory-order acquire)))
    (lsb-stale-rejects   . ,(atomic-fxbox-ref (lsb-plane-coalescer-stale-box c) (memory-order acquire)))))
