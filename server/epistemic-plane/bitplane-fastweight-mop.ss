;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/epistemic-plane/bitplane-fastweight-mop
;;; Feature:   Progressive Multi-Plane (MSB -> Lazy LSB) Zero-ULP Decoding,
;;;            MoE Top-K Expert Interval Pruning, Local Input-Conditioned
;;;            Depth Early-Exit, Homoiconic Online Symbolic Fast-Weights
;;;            Distillation (Conservative Refinement via SelfEvolvingVerifier),
;;;            Plane-1/2/3 CLOS-MOP + Lock-Free True-SMP Dispatch, and Live
;;;            Executable Quint Trace-Refinement Checker.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `ObjectContract.`,
;;; `.mix` prototype inheritance only (zero `.cc`).

(import :std/interface
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .mix .@ object?)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/self-evolving-verifier
        :tao3k/kontinuum/std/algorithms/margin-certified-depth-exit
        "serving-regime-mop.ss"
        "mcone-hole-mop.ss")

(export
  ;; 1. Plane-3 Native `:std/interface` Unboxed Hot Vtables
  (interface-out ProgressiveBitPlaneIface)
  (interface-out MoEIntervalPrunerIface)
  (interface-out SymbolicFastWeightStoreIface)

  ;; 2. Typed `final: #t` Bit-Plane, MoE, Local-Exit & Fast-Weight Structs
  (struct-out msb-plane-probe)
  (struct-out lsb-upgrade-request)
  (struct-out lsb-upgrade-result)
  (struct-out moe-prune-decision)
  (struct-out local-depth-exit-decision)
  (struct-out closure-progressive-bitplane-decoder)
  make-closure-progressive-bitplane-decoder-iface
  (struct-out interval-moe-pruner)
  make-interval-moe-pruner-iface
  (struct-out fastweight-pattern-slot)
  (struct-out symbolic-fast-weight-rule)
  (struct-out fastweight-match-result)

  ;; 3. Pure 0-ULP Mathematical Oracles
  certify-msb-zero-ulp-skip?
  certify-moe-expert-prune?
  certify-local-interval-depth-exit

  ;; 4. Plane-1 CLOS-MOP Prototypes & Plane-2 Lock-Free True-SMP Fast Paths
  ProgressiveColdRegime.
  SymbolicFastWeightRegime.
  BitPlaneFastWeightEngine.
  select-bitplane-precision          select-bitplane-precision$clos-generic
  select-bitplane-precision-fast
  admit-moe-expert-prune?            admit-moe-expert-prune?$clos-generic
  admit-moe-expert-prune?-fast
  admit-symbolic-fastweight-rule?    admit-symbolic-fastweight-rule?$clos-generic
  admit-symbolic-fastweight-rule?-fast

  ;; 5. Live Executable Quint Trace-Refinement Checker
  (struct-out wave-f-trace-event)
  (struct-out wave-f-trace-recorder)
  make-wave-f-trace-recorder-empty
  record-wave-f-trace-event!
  wave-f-trace-recorder-events
  verify-wave-f-refinement-trace

  ;; 6. 128B `still` Telemetry Sink & Collector
  default-wave-f-mop-telemetry-sink
  BitPlaneFastWeightMopCollector.
  wave-f-mop-telemetry-snapshot
  reset-wave-f-mop-telemetry!)

;; ============================================================================
;; 1. 128B `still` Telemetry Sink & Collector
;; ============================================================================

;; Slots:
;;   0=msb-skips-certified    1=lsb-upgrades-required   2=moe-experts-pruned
;;   3=local-exits-admitted   4=fastweight-hits         5=fastweight-misses
;;   6=fastweight-distilled   7=fastweight-rejected     8=refinement-traces-ok
;;   9=refinement-traces-fail
(def default-wave-f-mop-telemetry-sink
  (make-still-telemetry-sink
    16
    '(wave-f-mop-msb-skips-certified
      wave-f-mop-lsb-upgrades-required
      wave-f-mop-moe-experts-pruned
      wave-f-mop-local-exits-admitted
      wave-f-mop-fastweight-hits
      wave-f-mop-fastweight-misses
      wave-f-mop-fastweight-distilled
      wave-f-mop-fastweight-rejected
      wave-f-mop-refinement-traces-ok
      wave-f-mop-refinement-traces-fail)))

(.def (BitPlaneFastWeightMopCollector. self [ServingPlaneTelemetryMixin.])
  feature-name:        'wave-f-bitplane-fastweight-mop-telemetry
  implementation-name: 'still-slab-backed-wave-f-mop-collector
  zero-ulp-exact?:     #t
  telemetry-sink:      default-wave-f-mop-telemetry-sink)

(def (reset-wave-f-mop-telemetry!) => :void
  (telemetry-sink-reset! default-wave-f-mop-telemetry-sink)
  (void))

(def (wave-f-mop-telemetry-snapshot) => :list
  (let ((rd (lambda (idx)
              (let-values (((_c s _mx _lv)
                            (telemetry-sink-read-slot default-wave-f-mop-telemetry-sink idx)))
                s))))
    `((msb-skips-certified  . ,(rd 0))
      (lsb-upgrades-needed  . ,(rd 1))
      (moe-experts-pruned   . ,(rd 2))
      (local-exits-admitted . ,(rd 3))
      (fastweight-hits      . ,(rd 4))
      (fastweight-misses    . ,(rd 5))
      (fastweight-distilled . ,(rd 6))
      (fastweight-rejected  . ,(rd 7))
      (refinement-traces-ok . ,(rd 8))
      (refinement-traces-ko . ,(rd 9)))))

;; ============================================================================
;; 2. Typed `final: #t` Value Structs
;; ============================================================================

(defstruct msb-plane-probe
  ((req-id       : :string)
   (step-idx     : :fixnum)
   (top-tok      : :fixnum)
   (runner-tok   : :fixnum)
   (top-logit    : :fixnum)   ;; scaled milli-logits
   (runner-logit : :fixnum)
   (msb-err-bound : :fixnum)  ;; outward-rounded worst-case LSB bound
   (msb-bytes    : :fixnum)
   (lsb-bytes    : :fixnum)
   (partial-text : :string))
  final: #t)

(defstruct lsb-upgrade-request
  ((req-id     : :string)
   (step-idx   : :fixnum)
   (probe      : msb-plane-probe)
   (dred-epoch : :fixnum))
  final: #t)

(defstruct lsb-upgrade-result
  ((req-id            : :string)
   (step-idx          : :fixnum)
   (final-tok         : :fixnum)
   (lsb-delta-top     : :fixnum)
   (lsb-delta-runner  : :fixnum)
   (final-text        : :string)
   (lsb-bytes-read    : :fixnum)
   (status            : :symbol)) ;; 'ok | 'aborted-dred | 'aborted-error
  final: #t)

(defstruct moe-prune-decision
  ((pruned?         : :boolean)
   (total-experts   : :fixnum)
   (visited-experts : :fixnum)
   (pruned-experts  : :fixnum)
   (margin          : :fixnum)
   (rem-bound       : :fixnum))
  final: #t)

(defstruct local-depth-exit-decision
  ((exited?        : :boolean)
   (exit-layer     : :fixnum)
   (total-layers   : :fixnum)
   (saved-layers   : :fixnum)
   (global-rem     : :fixnum)
   (local-rem      : :fixnum)
   (eff-rem        : :fixnum)
   (recurrent-ok?  : :boolean))
  final: #t)

(defstruct fastweight-pattern-slot
  ((var-name      : :symbol)
   (contract-kind : :symbol)) ;; 'ident | 'path | 'json-kv | 'expr | 'any-text
  final: #t)

(defstruct symbolic-fast-weight-rule
  ((rule-id        : :string)
   (regime-sym     : :symbol)
   (literals       : :list)    ;; list of :string (length = slots + 1)
   (slots          : :list)    ;; list of fastweight-pattern-slot
   (template-body  : :string)
   (sev-state-id   : :fixnum)
   (proposer-id    : :fixnum)
   (endorser-id    : :fixnum)
   (dred-epoch     : :fixnum)
   (cone-mask      : :fixnum)
   (residual-holes : :fixnum)
   (hits-box       : :t))      ;; atomic-fxbox
  final: #t)

(defstruct fastweight-match-result
  ((rule              : symbolic-fast-weight-rule)
   (bindings          : :list)    ;; alist of (var-sym . captured-string)
   (instantiated-text : :string)
   (residual-holes    : :fixnum))
  final: #t)

;; ============================================================================
;; 3. Plane-3 Native `:std/interface` Unboxed Hot Vtables
;; ============================================================================

(interface ProgressiveBitPlaneIface
  (eval-msb-plane! req-id step-idx prompt-hash) => msb-plane-probe
  (upgrade-lsb-batch! requests) => :list)

(interface MoEIntervalPrunerIface
  (prune-experts-interval total-experts visited-experts partial-top partial-runner rem-bound)
  => moe-prune-decision)

(interface SymbolicFastWeightStoreIface
  (match-prompt prompt-str regime-sym cur-epoch inv-cone-mask) => :t
  (distill-rule! rule proposer-id endorser-id root-valid?) => :t
  (invalidate-cone! new-epoch cone-mask) => :fixnum
  (rule-count) => :fixnum)

;; ============================================================================
;; 4. Pure 0-ULP Mathematical Oracles (1-to-1 with Lean 4 Theorems)
;; ============================================================================

;; Theorem `progressive_msb_interval_zero_ulp_exact`:
;;   msbTop - msbRunner > 2 * msbErrBound => zero-ULP argmax preservation!
(def (certify-msb-zero-ulp-skip? (top-logit : :fixnum)
                                 (runner-logit : :fixnum)
                                 (msb-err-bound : :fixnum)) => :boolean
  (and (fx>= msb-err-bound 0)
       (fx> (fx- top-logit runner-logit) (fx* 2 msb-err-bound))))

;; Theorem `moe_topk_expert_pruning_zero_ulp_exact`:
;;   visited < total AND partialTop - partialRunner > 2 * remBound => 0-ULP prune!
(def (certify-moe-expert-prune? (total-experts : :fixnum)
                                (visited-experts : :fixnum)
                                (partial-top : :fixnum)
                                (partial-runner : :fixnum)
                                (rem-bound : :fixnum)) => :boolean
  (and (fx> total-experts 0)
       (fx>= visited-experts 1)
       (fx< visited-experts total-experts)
       (fx>= rem-bound 0)
       (fx> (fx- partial-top partial-runner) (fx* 2 rem-bound))))

;; Theorem `local_interval_depth_exit_zero_ulp_exact` + `mcde-store`:
(def (certify-local-interval-depth-exit (mcde : mcde-store)
                                        (exit-layer : :fixnum)
                                        (z1 : :fixnum)
                                        (z2 : :fixnum)
                                        (local-rem-bound : :fixnum))
  => local-depth-exit-decision
  (let* ((total-l (mcde-total-layers mcde))
         (min-rec (mcde-min-rec-layer mcde)))
    (if (or (fx< exit-layer 1) (fx>= exit-layer total-l) (fx< local-rem-bound 0))
      (make-local-depth-exit-decision #f total-l total-l 0 0 local-rem-bound 0 #t)
      (let* ((global-rem (fxmax 0 (mcde-rem-bound-fast mcde exit-layer)))
             (tail-rec   (fxmax 0 (mcde-tail-rec-delta-fast mcde exit-layer)))
             (eff-rem    (fxmin global-rem local-rem-bound))
             (rec-ok?    (mcde-recurrent-safe? exit-layer min-rec tail-rec))
             (margin-ok? (fx> (fx- z1 z2) (fx* 2 eff-rem)))
             (admit?     (and rec-ok? margin-ok?)))
        (when admit?
          (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 3 1))
        (make-local-depth-exit-decision
          admit?
          (if admit? exit-layer total-l)
          total-l
          (if admit? (fx- total-l exit-layer) 0)
          global-rem local-rem-bound eff-rem rec-ok?)))))

;; ============================================================================
;; 5. Concrete Plane-3 Implementations
;; ============================================================================

(defstruct closure-progressive-bitplane-decoder
  ((msb-fn   : :procedure) ;; (req-id step-idx prompt-hash) -> msb-plane-probe
   (lsb-fn   : :procedure) ;; (requests) -> list of lsb-upgrade-result
   (msb-box  : :t)         ;; atomic-fxbox
   (lsb-box  : :t))        ;; atomic-fxbox
  final: #t)

(implement ProgressiveBitPlaneIface closure-progressive-bitplane-decoder
  (eval-msb-plane!
    (lambda (self req-id step-idx prompt-hash)
      (using (d self :- closure-progressive-bitplane-decoder)
        (atomic-fxbox-fetch-add! d.msb-box 1 (memory-order relaxed))
        (:- (d.msb-fn req-id step-idx prompt-hash) msb-plane-probe))))
  (upgrade-lsb-batch!
    (lambda (self requests)
      (using (d self :- closure-progressive-bitplane-decoder)
        (atomic-fxbox-fetch-add! d.lsb-box 1 (memory-order relaxed))
        (:- (d.lsb-fn requests) :list)))))

(def (make-closure-progressive-bitplane-decoder-iface (msb-fn : :procedure)
                                                      (lsb-fn : :procedure))
  (ProgressiveBitPlaneIface
    (make-closure-progressive-bitplane-decoder
      msb-fn lsb-fn (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(defstruct interval-moe-pruner
  ((pruned-total-box : :t))
  final: #t)

(implement MoEIntervalPrunerIface interval-moe-pruner
  (prune-experts-interval
    (lambda (self total-experts visited-experts partial-top partial-runner rem-bound)
      (using (p self :- interval-moe-pruner)
        (let* ((te      (:- total-experts :fixnum))
               (ve      (:- visited-experts :fixnum))
               (pt      (:- partial-top :fixnum))
               (pr      (:- partial-runner :fixnum))
               (rb      (:- rem-bound :fixnum))
               (margin  (fx- pt pr))
               (pruned? (certify-moe-expert-prune? te ve pt pr rb))
               (npruned (if pruned? (fx- te ve) 0)))
          (when (fx> npruned 0)
            (atomic-fxbox-fetch-add! p.pruned-total-box npruned (memory-order relaxed))
            (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 2 npruned))
          (make-moe-prune-decision pruned? te ve npruned margin rb))))))

(def (make-interval-moe-pruner-iface)
  (MoEIntervalPrunerIface (make-interval-moe-pruner (make-atomic-fxbox 0))))

;; ============================================================================
;; 6. Plane-1 CLOS-MOP Prototypes & Plane-2 Lock-Free True-SMP Dispatch
;; ============================================================================

(def ProgressiveColdRegime.
  (.mix (.o regime-symbol:      'progressive-cold-novelty
            msb-first?:         #t
            moe-interval-prune?: #t
            local-depth-exit?:  #t)
        ColdNoveltyRegime.))

(def SymbolicFastWeightRegime.
  (.mix (.o regime-symbol:       'symbolic-fast-weight
            homoiconic-rewrite?: #t
            sev-anchored?:       #t)
        MConeCodingEditRegime.))

(def BitPlaneFastWeightEngine.
  (.mix (.o engine-id:            'bitplane-fastweight-serving-engine
            feature-name:         'wave-f-bitplane-fastweight-actor-effect-kernel
            implementation-name:  'pure-scheme-progressive-bitplane-symbolic-fastweight-kernel
            progressive-bitplane?: #t
            symbolic-fastweight?:  #t
            zero-ulp-exact?:       #t)
        MConeHoleEngine.))

(.defgeneric select-bitplane-precision (engine regime probe))
(.defgeneric admit-moe-expert-prune? (engine regime decision)
             (method-combination contract-and))
(.defgeneric admit-symbolic-fastweight-rule? (engine regime rule-ctx)
             (method-combination contract-and))

(defmethod/tracked (select-bitplane-precision (engine (prototype BitPlaneFastWeightEngine.)) regime probe)
  (let ((p (:- probe msb-plane-probe)))
    (if (certify-msb-zero-ulp-skip?
          (msb-plane-probe-top-logit p)
          (msb-plane-probe-runner-logit p)
          (msb-plane-probe-msb-err-bound p))
      'msb-only
      'lazy-lsb-upgrade)))

(defmethod/tracked (admit-moe-expert-prune? (engine (prototype BitPlaneFastWeightEngine.)) regime decision)
  (qualifier (contract-and))
  (let ((d (:- decision moe-prune-decision)))
    (and (moe-prune-decision-pruned? d)
         (fx> (moe-prune-decision-pruned-experts d) 0)
         (fx> (moe-prune-decision-margin d) (fx* 2 (moe-prune-decision-rem-bound d))))))

(defmethod/tracked (admit-symbolic-fastweight-rule? (engine (prototype BitPlaneFastWeightEngine.)) regime rule-ctx)
  (qualifier (contract-and))
  (let* ((rule      (:- (vector-ref rule-ctx 0) symbolic-fast-weight-rule))
         (cur-ep    (:- (vector-ref rule-ctx 1) :fixnum))
         (inv-cone  (:- (vector-ref rule-ctx 2) :fixnum))
         (sev       (:- (vector-ref rule-ctx 3) sev-store)))
    (and (not (fx= (symbolic-fast-weight-rule-proposer-id rule)
                   (symbolic-fast-weight-rule-endorser-id rule)))
         (fx= (symbolic-fast-weight-rule-dred-epoch rule) cur-ep)
         (fx= (fxand (symbolic-fast-weight-rule-cone-mask rule) inv-cone) 0)
         (eq? (sev-fast-decide-state sev (symbolic-fast-weight-rule-sev-state-id rule))
              'fast-verified))))

;; Plane-2 Lock-Free True-SMP Atomic Epoch Fast Paths (Symbol-keyed!)
(def %select-bitplane-base-epoch
  (atomic-fxbox-ref (clos-epoch-box-for 'select-bitplane-precision) (memory-order acquire)))
(def %admit-moe-base-epoch
  (atomic-fxbox-ref (clos-epoch-box-for 'admit-moe-expert-prune?) (memory-order acquire)))
(def %admit-fw-base-epoch
  (atomic-fxbox-ref (clos-epoch-box-for 'admit-symbolic-fastweight-rule?) (memory-order acquire)))
(def %wave-f-clos-fallback-mu (make-mutex 'wave-f-clos-fallback))

(def (select-bitplane-precision-fast engine regime (probe : msb-plane-probe)) => :symbol
  (if (and (eq? engine BitPlaneFastWeightEngine.)
           (fx= (atomic-fxbox-ref (clos-epoch-box-for 'select-bitplane-precision)
                                  (memory-order acquire))
                %select-bitplane-base-epoch))
    (if (certify-msb-zero-ulp-skip?
          (msb-plane-probe-top-logit probe)
          (msb-plane-probe-runner-logit probe)
          (msb-plane-probe-msb-err-bound probe))
      'msb-only
      'lazy-lsb-upgrade)
    (begin
      (mutex-lock! %wave-f-clos-fallback-mu)
      (:- (unwind-protect
            (select-bitplane-precision engine regime probe)
            (mutex-unlock! %wave-f-clos-fallback-mu))
          :symbol))))

(def (admit-moe-expert-prune?-fast engine regime (decision : moe-prune-decision)) => :boolean
  (if (and (eq? engine BitPlaneFastWeightEngine.)
           (fx= (atomic-fxbox-ref (clos-epoch-box-for 'admit-moe-expert-prune?)
                                  (memory-order acquire))
                %admit-moe-base-epoch))
    (and (moe-prune-decision-pruned? decision)
         (fx> (moe-prune-decision-pruned-experts decision) 0)
         (fx> (moe-prune-decision-margin decision)
              (fx* 2 (moe-prune-decision-rem-bound decision))))
    (begin
      (mutex-lock! %wave-f-clos-fallback-mu)
      (:- (unwind-protect
            (admit-moe-expert-prune? engine regime decision)
            (mutex-unlock! %wave-f-clos-fallback-mu))
          :boolean))))

(def (admit-symbolic-fastweight-rule?-fast engine regime
                                           (rule : symbolic-fast-weight-rule)
                                           (cur-ep : :fixnum)
                                           (inv-cone : :fixnum)
                                           (sev : sev-store)) => :boolean
  (if (and (eq? engine BitPlaneFastWeightEngine.)
           (fx= (atomic-fxbox-ref (clos-epoch-box-for 'admit-symbolic-fastweight-rule?)
                                  (memory-order acquire))
                %admit-fw-base-epoch))
    (and (not (fx= (symbolic-fast-weight-rule-proposer-id rule)
                   (symbolic-fast-weight-rule-endorser-id rule)))
         (fx= (symbolic-fast-weight-rule-dred-epoch rule) cur-ep)
         (fx= (fxand (symbolic-fast-weight-rule-cone-mask rule) inv-cone) 0)
         (eq? (sev-fast-decide-state sev (symbolic-fast-weight-rule-sev-state-id rule))
              'fast-verified))
    (begin
      (mutex-lock! %wave-f-clos-fallback-mu)
      (:- (unwind-protect
            (admit-symbolic-fastweight-rule?
              engine regime (vector rule cur-ep inv-cone sev))
            (mutex-unlock! %wave-f-clos-fallback-mu))
          :boolean))))

;; ============================================================================
;; 7. Live Executable Quint Trace-Refinement Checker (Zero Model-Code Drift)
;; ============================================================================

(defstruct wave-f-trace-event
  ((kind               : :symbol)
   (msb-margin         : :fixnum)
   (msb-err-bound      : :fixnum)
   (lsb-reads          : :fixnum)
   (lsb-wasted         : :fixnum)
   (moe-pruned         : :fixnum)
   (local-exit-layer   : :fixnum)
   (min-rec-layer      : :fixnum)
   (tail-rec-delta     : :fixnum)
   (gpu-waves          : :fixnum)
   (ulp-flips          : :fixnum)
   (stale-resumes      : :fixnum)
   (active-lane-a      : :fixnum)
   (active-lane-b      : :fixnum)
   (done-count         : :fixnum)
   (tail-captures      : :fixnum)
   (lease-conserved?   : :boolean)
   (fw-sev-sound?      : :boolean))
  final: #t)

(defstruct wave-f-trace-recorder
  ((mu       : :t)
   (events-b : :t)) ;; box of reversed list
  final: #t)

(def (make-wave-f-trace-recorder-empty) => wave-f-trace-recorder
  (make-wave-f-trace-recorder (make-mutex 'wave-f-trace) (box '())))

(def (record-wave-f-trace-event! (rec : wave-f-trace-recorder)
                                 (ev : wave-f-trace-event)) => :void
  (mutex-lock! (wave-f-trace-recorder-mu rec))
  (unwind-protect
    (set-box! (wave-f-trace-recorder-events-b rec)
              (cons ev (unbox (wave-f-trace-recorder-events-b rec))))
    (mutex-unlock! (wave-f-trace-recorder-mu rec)))
  (void))

(def (wave-f-trace-recorder-events (rec : wave-f-trace-recorder)) => :list
  (mutex-lock! (wave-f-trace-recorder-mu rec))
  (unwind-protect
    (reverse (unbox (wave-f-trace-recorder-events-b rec)))
    (mutex-unlock! (wave-f-trace-recorder-mu rec))))

;; Validates every Quint `invMaster` invariant on the recorded runtime trace!
(def (verify-wave-f-refinement-trace (rec : wave-f-trace-recorder)
                                     (total-layers : :fixnum := 32))
  (let ((evs (wave-f-trace-recorder-events rec)))
    (let lp ((xs evs) (violations '()))
      (if (null? xs)
        (if (null? violations)
          (begin
            (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 8 1)
            (values #t '()))
          (begin
            (telemetry-sink-record-slot! default-wave-f-mop-telemetry-sink 9 1)
            (values #f (reverse violations))))
        (let* ((e   (:- (car xs) wave-f-trace-event))
               (k   (wave-f-trace-event-kind e))
               (v0  violations)
               (v1  (if (fx= (wave-f-trace-event-lsb-wasted e) 0)
                      v0 (cons 'invZeroLsbReadWhenMsbSeparated v0)))
               (v2  (if (fx= (wave-f-trace-event-ulp-flips e) 0)
                      v1 (cons 'invZeroUlpArgmaxFlip v1)))
               (v3  (if (or (fx>= (wave-f-trace-event-local-exit-layer e) total-layers)
                            (fx>= (wave-f-trace-event-local-exit-layer e)
                                  (wave-f-trace-event-min-rec-layer e))
                            (fx= (wave-f-trace-event-tail-rec-delta e) 0))
                      v2 (cons 'invRecurrentDepthSafe v2)))
               (v4  (if (wave-f-trace-event-fw-sev-sound? e)
                      v3 (cons 'invFastWeightConservativeRefinement v3)))
               (v5  (if (fx= (wave-f-trace-event-stale-resumes e) 0)
                      v4 (cons 'invNoStaleLsbResume v4)))
               (v6  (if (wave-f-trace-event-lease-conserved? e)
                      v5 (cons 'invFourDimLeaseConserved v5)))
               (v7  (if (or (not (or (eq? k 'done) (eq? k 'aborted)))
                            (and (fx= (wave-f-trace-event-active-lane-a e) 0)
                                 (fx= (wave-f-trace-event-active-lane-b e) 0)))
                      v6 (cons 'invZeroOrphanActorsOnTerminal v6)))
               (v8  (if (and (fx<= (wave-f-trace-event-done-count e) 1)
                             (or (not (eq? k 'done))
                                 (fx= (wave-f-trace-event-done-count e) 1)))
                      v7 (cons 'invExactOnceDone v7)))
               (v9  (if (fx= (wave-f-trace-event-tail-captures e) 0)
                      v8 (cons 'invTailEffectsZeroCapture v8))))
          (lp (cdr xs) v9))))))
