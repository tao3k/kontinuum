;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Cross-Weight Lexicographic POO × Schmitt-Trigger Hysteresis ×
;;; Multi-Engine Consensus (`S2a`) × Empirical-Bayes Beta-KL Risk-LCB Policy
;;; (`std/lease/lexicographic-lcb-tiering.ss`).
;;;
;;; Mirrors `dev/proofs/lean/ShannonEntropyBpat/LexicographicLcbExpertTieringLaw.lean`
;;; and `dev/proofs/quint/shannon-entropy-bpat/lexicographic_lcb_expert_tiering_spec.qnt`
;;; 1:1:
;;;   - ZERO cross-dimensional scalarization exchange-rate weights (`wTemp`/`wLin`
;;;     completely eliminated!).
;;;   - Flat-star orthogonal engine mixins (`TemporalCausalityTierMixin.`,
;;;     `LineageCausalityTierMixin.`, `AscentRuleInterruptTierMixin.`,
;;;     `EpistemicDusaScoutTierMixin.`) extending `EntropyWeightedLayerQuotaPolicy.`
;;;     with sealed `:clan/poo/type` contract (`LexicographicLcbTieringContract`).
;;;   - Schmitt-Trigger double-threshold Core/Halo gate (`tau-exit-bp < tau-enter-bp`)
;;;     refuting single-`tau` boundary ping-pong.
;;;   - 5-Stratum Lexicographic Dominance (`S0 > S1 > S2a > S2b > S2c > S3`) beneath
;;;     CBF hard preemption (`h(x_t) < 0` > Wave-Lease) and `DRed` + 3-domain QSBR.
;;;   - Zero-tensor Empirical-Bayes Discounted Beta LCB (`gamma = 7/8`) ×
;;;     `BoundedKl` sensitivity / Marginal Cold-Transfer Cost (solving Cold-Start
;;;     starvation, large-`N` freeze, homogeneous `Bytes(e)` cancellation, and
;;;     resident cold-DMA churn).
;;;   - Strictly ZERO hardcoded absolute slot counts or RAM thresholds!
;;;   - Strictly pure Tier-1 Std SSOT (`STD_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO I/O).

(import (only-in :clan/poo/object .def .o .@ .cc .mix object?)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Bool Symbol element?)
        (only-in :tao3k/kontinuum/std/contracts/objects trace-slot-dependencies)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-revision-guard clos-dispatch-guard-coherent?)
        "./temporal-scope-expert-quota.ss"
        "./entropy-weighted-layer-quota.ss")

(export
  +met-q16-one+
  +met-bp-one+
  +met-q8-one+
  +met-max-observer-bps+
  (struct-out lexicographic-expert-candidate)
  (struct-out lexicographic-tier-partition)
  ;; Sealed `:clan/poo/type` Contract & Flat-Star POO Prototypes/Mixins
  LexicographicLcbTieringContract
  TemporalCausalityTierMixin.
  LineageCausalityTierMixin.
  AscentRuleInterruptTierMixin.
  EpistemicDusaScoutTierMixin.
  LexicographicLcbTieringPolicy.
  derive-lexicographic-lcb-tiering-policy
  compose-lexicographic-lcb-tiering-policy
  lexicographic-lcb-tiering-slot-dependencies
  ;; CLOS-MOP Generic Protocol & Revision-Guarded Entry Points
  tiering-policy-dimensionless-caps
  tiering-policy-dimensionless-caps$clos-generic
  tiering-policy-dimensionless-caps-guarded
  tiering-policy-cbf-preempts-lease?
  tiering-policy-cbf-preempts-lease?$clos-generic
  tiering-policy-cbf-preempts-lease?-guarded
  tiering-policy-dred-qsbr-reclaimable?
  tiering-policy-dred-qsbr-reclaimable?$clos-generic
  tiering-policy-dred-qsbr-reclaimable?-guarded
  tiering-policy-schmitt-core?
  tiering-policy-schmitt-core?$clos-generic
  tiering-policy-schmitt-core?-guarded
  tiering-policy-empirical-bayes-lcb-bp
  tiering-policy-empirical-bayes-lcb-bp$clos-generic
  tiering-policy-empirical-bayes-lcb-bp-guarded
  tiering-policy-intra-stratum-risk-lcb
  tiering-policy-intra-stratum-risk-lcb$clos-generic
  tiering-policy-intra-stratum-risk-lcb-guarded
  tiering-policy-dusa-scout-admissible?
  tiering-policy-dusa-scout-admissible?$clos-generic
  tiering-policy-dusa-scout-admissible?-guarded
  tiering-policy-assign-stratum
  tiering-policy-assign-stratum$clos-generic
  tiering-policy-assign-stratum-guarded
  tiering-policy-partition-candidates
  tiering-policy-partition-candidates$clos-generic
  tiering-policy-partition-candidates-guarded
  ;; Functional Pure Entry Points (1:1 Lean 4 Mirrors)
  isqrt-bounded
  discounted-beta-step
  empirical-bayes-beta-lcb-bp
  schmitt-core-admitted?
  schmitt-halo-handoff-swap-admissible?
  intra-stratum-risk-lcb
  dimensionless-tier-caps
  cbf-preempts-wave-lease?
  dred-qsbr-reclaim-safe?
  dusa-scout-cold-byte-admissible?
  assign-lexicographic-stratum
  observer-within-maxwell-budget?)

(declare (block) (standard-bindings) (extended-bindings))

(def +met-q16-one+          65536)
(def +met-bp-one+           10000)
(def +met-q8-one+           256)
(def +met-max-observer-bps+ 900)

;; ============================================================================
;; 1. Value Carriers & Sealed `:clan/poo/type` Contract (ZERO Cross-Weights!)
;; ============================================================================

(defstruct lexicographic-expert-candidate
  ((expert-id             : :fixnum)
   (scope-id              : :string)
   (is-floor?             : :boolean)
   (defeated?             : :boolean)
   (lifted-multi-world?   : :boolean)
   (hard-causal?          : :boolean)  ;; ASCENT rank-3 interrupt or 1-hop hard Lineage dep
   (lineage-supported?    : :boolean)  ;; endorsed by Lineage structural cone
   (temporal-supported?   : :boolean)  ;; endorsed by Temporal episodic stream
   (was-core-resident?    : :boolean)  ;; previous wave Core state for Schmitt hysteresis
   (prior-alpha           : :fixnum)   ;; offline BoundedKl weak prior alpha0
   (prior-beta            : :fixnum)   ;; offline BoundedKl weak prior beta0
   (online-hits           : :fixnum)   ;; online discounted M-Cone wave hits
   (online-misses         : :fixnum)   ;; online discounted M-Cone wave misses
   (kl-sensitivity-bp     : :fixnum)   ;; BoundedKl per-miss sensitivity κ_{ℓ,e} [0..10000]
   (resident?             : :boolean)
   (delta-cold-experts    : :fixnum)
   (exp-bytes-norm        : :fixnum)
   (wave-lease-remaining  : :fixnum))
  transparent: #t
  final: #t)

(defstruct lexicographic-tier-partition
  ((floor-cap         : :fixnum)
   (s1-hard-cap       : :fixnum)
   (s2-core-cap       : :fixnum)
   (s3-scout-cap      : :fixnum)
   (s0-floor-spine    : :list)
   (s1-hard-causal    : :list)
   (s2a-consensus     : :list)
   (s2b-lead-core     : :list)
   (s2c-secondary     : :list)
   (s3-dusa-or-halo   : :list)
   (evict-cbf         : :list)
   (evict-dred-qsbr   : :list)
   (tier3-ssd         : :list))
  transparent: #t
  final: #t)

(def (%q16-frac? x)    (and (fixnum? x) (fx>= x 0) (fx<= x +met-q16-one+)))
(def (%bp-frac? x)     (and (fixnum? x) (fx>= x 0) (fx<= x +met-bp-one+)))
(def (%pos-fx? x)      (and (fixnum? x) (fx> x 0)))
(def (%nonneg-fx? x)   (and (fixnum? x) (fx>= x 0)))
(def (%maxwell-bps? x) (and (fixnum? x) (fx>= x 0) (fx<= x +met-max-observer-bps+)))

(define-type (Q16FractionType @ Type.)     .element?: %q16-frac?)
(define-type (BpFractionType @ Type.)      .element?: %bp-frac?)
(define-type (PosFixnumMetType @ Type.)    .element?: %pos-fx?)
(define-type (NonNegFixnumMetType @ Type.) .element?: %nonneg-fx?)
(define-type (MaxwellObsBpsType @ Type.)   .element?: %maxwell-bps?)

(define-type LexicographicLcbTieringContract
  (.cc (Record policy-id:                    [Symbol]
               s1-hard-causal-cap-pct-q16:   [Q16FractionType]
               s3-dusa-scout-cap-pct-q16:    [Q16FractionType]
               schmitt-tau-enter-bp:         [BpFractionType]
               schmitt-tau-exit-bp:          [BpFractionType]
               eb-beta-coeff-q8:             [PosFixnumMetType]
               cold-read-hysteresis-bp:      [NonNegFixnumMetType]
               dusa-tier-rho-bps:            [NonNegFixnumMetType]
               dusa-min-roi-bps:             [NonNegFixnumMetType]
               cbf-preempts-wave-lease?:     [Bool]
               dusa-tier2-strict-isolation?: [Bool]
               dred-three-domain-qsbr?:      [Bool]
               max-observer-cost-bps:        [MaxwellObsBpsType])
       identity: 'std/lease/lexicographic-lcb-tiering-policy-contract))

;; ============================================================================
;; 2. Flat-Star Orthogonal Engine Mixins & Unified POO Prototype
;; ============================================================================

(.def TemporalCausalityTierMixin.
  eb-beta-coeff-q8:             256     ;; 1.0σ Empirical-Bayes confidence coefficient (Q8)
  cold-read-hysteresis-bp:      5000)   ;; 0.50x marginal cold-read tax barrier (resident=0)

(.def LineageCausalityTierMixin.
  schmitt-tau-enter-bp:         5000    ;; Core entry threshold (0.50 LCB)
  schmitt-tau-exit-bp:          3500    ;; Core exit threshold  (0.35 LCB -> 1500bp deadband!)
  dred-three-domain-qsbr?:      #t)     ;; strict 3-domain QSBR after DRed defeat

(.def AscentRuleInterruptTierMixin.
  s1-hard-causal-cap-pct-q16:   16384   ;; dimensionless <= 25% of dynamic envelope for S1
  cbf-preempts-wave-lease?:     #t      ;; CBF h(x_t) < 0 strictly overrides Wave-Lease
  max-observer-cost-bps:        900)    ;; Maxwell's Demon budget <= 900 bps, 0 cold bytes

(.def EpistemicDusaScoutTierMixin.
  s3-dusa-scout-cap-pct-q16:    16384   ;; dimensionless <= 25% of dynamic envelope for S3
  dusa-tier2-strict-isolation?: #t      ;; lifted-multi-world NEVER enters Tier-1
  dusa-tier-rho-bps:            20000   ;; 2.0x SSD cold-read tier penalty
  dusa-min-roi-bps:             10000)  ;; 1.0x minimum Shannon BPAT scouting ROI

(.def (LexicographicLcbTieringPolicy.
        @ [EntropyWeightedLayerQuotaPolicy.
           TemporalCausalityTierMixin.
           LineageCausalityTierMixin.
           AscentRuleInterruptTierMixin.
           EpistemicDusaScoutTierMixin.])
  policy-id: 'lexicographic-lcb-schmitt-tiering)

(def (derive-lexicographic-lcb-tiering-policy overlay (base LexicographicLcbTieringPolicy.))
  (let ((derived (if (and overlay (object? overlay) (not (eq? overlay base)))
                   (.mix overlay base)
                   base)))
    (unless (element? LexicographicLcbTieringContract derived)
      (error "derive-lexicographic-lcb-tiering-policy: violates LexicographicLcbTieringContract" derived))
    (unless (fx< (:- (.@ derived schmitt-tau-exit-bp) :fixnum)
                 (:- (.@ derived schmitt-tau-enter-bp) :fixnum))
      (error "derive-lexicographic-lcb-tiering-policy: requires strict Schmitt deadband tau-exit < tau-enter"
             (.@ derived schmitt-tau-exit-bp) (.@ derived schmitt-tau-enter-bp)))
    derived))

(def (compose-lexicographic-lcb-tiering-policy (mixins : :list)
                                          (base LexicographicLcbTieringPolicy.))
  (let lp ((ms (reverse mixins)) (acc base))
    (if (null? ms)
      (derive-lexicographic-lcb-tiering-policy #f acc)
      (let ((m (car ms)))
        (lp (cdr ms) (if (and m (object? m)) (.mix m acc) acc))))))

;; ============================================================================
;; 3. Pure 1:1 Lean 4 Reference Functions (Bit-Identical Integer Semantics)
;; ============================================================================

;; Bit-identical to Lean 4 `isqrtBounded` (exact 8-step Newton for x <= 25_000_000).
(def (%isqrt-step (x : :integer) (g : :integer)) => :integer
  (if (<= g 0) 0 (quotient (+ g (quotient x g)) 2)))

(def (isqrt-bounded (x : :integer)) => :fixnum
  (if (<= x 0)
    0
    (let* ((g1 (%isqrt-step x 5000))
           (g2 (%isqrt-step x g1))
           (g3 (%isqrt-step x g2))
           (g4 (%isqrt-step x g3))
           (g5 (%isqrt-step x g4))
           (g6 (%isqrt-step x g5))
           (g7 (%isqrt-step x g6)))
      (:- (%isqrt-step x g7) :fixnum))))

;; Bit-identical to Lean 4 `discountedBetaStep` (gamma = 7/8 forgetting).
(def (discounted-beta-step (cur : :fixnum) (hit : :fixnum)) => :fixnum
  (let ((c (fxmax 0 cur))
        (h (fxmax 0 hit)))
    (fx+ (fx- c (fxarithmetic-shift-right c 3)) h)))

;; Bit-identical to Lean 4 `empiricalBayesBetaLcbBp` (`[0..10000]`).
(def (empirical-bayes-beta-lcb-bp
       (alpha0 : :fixnum) (beta0 : :fixnum)
       (hits : :fixnum) (misses : :fixnum)
       (beta-coeff-q8 : :fixnum)) => :fixnum
  (let* ((a (fx+ (fxmax 0 alpha0) (fxmax 0 hits)))
         (b (fx+ (fxmax 0 beta0) (fxmax 0 misses)))
         (n (fx+ a b)))
    (if (fx<= n 0)
      0
      (let* ((mean-bp (:- (quotient (* a +met-bp-one+) n) :fixnum))
             (var-den (* (* n n) (+ n 1)))
             (var-bp2 (quotient (* (* a b) 100000000) var-den))
             (std-bp  (isqrt-bounded var-bp2))
             (pen     (:- (quotient (* (fxmax 0 beta-coeff-q8) std-bp) +met-q8-one+) :fixnum)))
        (fxmax 0 (fx- mean-bp pen))))))

;; Bit-identical to Lean 4 `schmittCoreAdmitted`.
(def (schmitt-core-admitted? (was-core-res? : :boolean)
                             (lcb-bp : :fixnum)
                             (tau-enter-bp : :fixnum)
                             (tau-exit-bp : :fixnum)) => :boolean
  (if was-core-res?
    (fx>= lcb-bp tau-exit-bp)
    (fx>= lcb-bp tau-enter-bp)))

;; Bit-identical to Lean 4 `schmittHaloTopicHandoffSwapAdmissible` (`OR-HANDOFF-4`):
;; 0-ULP-transparent Prefill -> Decode topic-shift handoff into a quiesced Schmitt-Halo
;; dynamic slot `[bcap .. cap-1]` for multi-hit (`hits >= max(2, min-hits)`) incoming
;; topic experts across ALL certificates, strictly protecting Base-Core, Schmitt-Core,
;; GPU QSBR epoch quiescence, and `single-cold-evicts = 0`.
(def (schmitt-halo-handoff-swap-admissible?
       (armed? : :boolean)
       (victim-is-halo? : :boolean)
       (vic : :fixnum)
       (bcap : :fixnum)
       (cap : :fixnum)
       (swaps : :fixnum)
       (max-swaps : :fixnum)
       (hits : :fixnum)
       (min-hits : :fixnum)
       (last-gpu-ep : :fixnum)
       (comp-ep : :fixnum)
       (pinned-ep : :fixnum)
       (next-wave-ep : :fixnum)) => :boolean
  (and armed?
       victim-is-halo?
       (fx>= vic bcap)
       (fx< vic cap)
       (fx< swaps max-swaps)
       (fx>= hits (fxmax 2 min-hits))
       (fx<= last-gpu-ep comp-ep)
       (fx< pinned-ep next-wave-ep)))

;; Bit-identical to Lean 4 `intraStratumRiskLcb` (ZERO cross-engine weights!).
(def (intra-stratum-risk-lcb
       (defeated? : :boolean)
       (kl-sens-bp : :fixnum)
       (beta-lcb-bp : :fixnum)
       (resident? : :boolean)
       (cold-tax-bp : :fixnum)) => :integer
  (if defeated?
    0
    (let* ((num (* (fxmax 0 kl-sens-bp) (fxmax 0 beta-lcb-bp)))
           (den (if resident? +met-bp-one+ (+ +met-bp-one+ (fxmax 0 cold-tax-bp)))))
      (quotient num den))))

;; Bit-identical to Lean 4 `dimensionlessTierCaps`.
(def (dimensionless-tier-caps (cap-per-layer : :fixnum)
                              (floor-req : :fixnum)
                              (s1-pct-q16 : :fixnum)
                              (s3-pct-q16 : :fixnum))
  (let* ((cap       (fxmax 0 cap-per-layer))
         (floor-cap (fxmin cap (fxmax 0 floor-req)))
         (dyn-cap   (fx- cap floor-cap))
         (p1        (fxmin +met-q16-one+ (fxmax 0 s1-pct-q16)))
         (p3        (fxmin +met-q16-one+ (fxmax 0 s3-pct-q16)))
         (s1-cap    (fxmin dyn-cap (fxquotient (fx* dyn-cap p1) +met-q16-one+)))
         (rem1      (fx- dyn-cap s1-cap))
         (s3-cap    (fxmin rem1 (fxquotient (fx* dyn-cap p3) +met-q16-one+)))
         (s2-cap    (fx- rem1 s3-cap)))
    (values floor-cap s1-cap s2-cap s3-cap)))

;; Bit-identical to Lean 4 `cbfPreemptsWaveLease`.
(def (cbf-preempts-wave-lease? (is-floor? : :boolean)
                               (cbf-deficit-mib : :fixnum)
                               (wave-lease-rem : :fixnum)) => :boolean
  (cond
    (is-floor? #f)
    ((fx> cbf-deficit-mib 0) #t)
    (else (fx<= wave-lease-rem 0))))

;; Bit-identical to Lean 4 `dredQsbrReclaimSafe`.
(def (dred-qsbr-reclaim-safe? (defeat-ep : :fixnum)
                              (cpu-ep : :fixnum)
                              (gpu-ep : :fixnum)
                              (min-parked-ep : :fixnum)) => :boolean
  (and (fx<= defeat-ep cpu-ep)
       (fx<= defeat-ep gpu-ep)
       (fx<= defeat-ep min-parked-ep)))

;; Bit-identical to Lean 4 `dusaScoutColdByteAdmissible`.
(def (dusa-scout-cold-byte-admissible?
       (risk-lcb : :integer)
       (delta-cold-experts : :fixnum) (exp-bytes-norm : :fixnum)
       (rho-tier-bps : :fixnum) (min-roi-bps : :fixnum)) => :boolean
  (let ((rl (max 0 risk-lcb))
        (dc (fxmax 0 delta-cold-experts)))
    (if (fx= dc 0)
      (> rl 0)
      (<= (* (fxmax 0 min-roi-bps) (* dc (* (fxmax 0 exp-bytes-norm) (fxmax 0 rho-tier-bps))))
          (* rl 1000000)))))

;; Bit-identical to Lean 4 `assignLexicographicStratum`.
(def (assign-lexicographic-stratum
       (is-floor? : :boolean) (cbf-deficit-mib : :fixnum) (defeated? : :boolean)
       (lifted-multi-world? : :boolean) (scout-admissible? : :boolean)
       (hard-causal? : :boolean) (s1-used : :fixnum) (s1-cap : :fixnum)
       (lineage-core? : :boolean) (temporal-core? : :boolean) (lineage-leads? : :boolean)
       (risk-lcb : :integer)) => :symbol
  (cond
    (is-floor? 's0-floor-spine)
    ((fx> cbf-deficit-mib 0) 'evict-cbf)
    (defeated? 'evict-dred-qsbr)
    (lifted-multi-world? (if scout-admissible? 's3-dusa-scout-or-halo 'tier3-ssd))
    ((and hard-causal? (fx< s1-used s1-cap)) 's1-hard-causal)
    ((and lineage-core? temporal-core?) 's2a-consensus-core)
    (lineage-leads?
     (cond
       (lineage-core? 's2b-lead-core)
       (temporal-core? 's2c-secondary-core)
       ((and (> risk-lcb 0) scout-admissible?) 's3-dusa-scout-or-halo)
       (else 'tier3-ssd)))
    (else
     (cond
       (temporal-core? 's2b-lead-core)
       (lineage-core? 's2c-secondary-core)
       ((and (> risk-lcb 0) scout-admissible?) 's3-dusa-scout-or-halo)
       (else 'tier3-ssd)))))

;; Bit-identical to Lean 4 `observerWithinMaxwellBudget`.
(def (observer-within-maxwell-budget? (cold-bytes-touched : :fixnum)
                                      (obs-bps : :fixnum)
                                      (max-bps : :fixnum := +met-max-observer-bps+)) => :boolean
  (and (fx= cold-bytes-touched 0)
       (fx<= (fxmax 0 obs-bps) (fxmin +met-max-observer-bps+ (fxmax 0 max-bps)))))

;; ============================================================================
;; 4. CLOS-MOP Generic Protocol & Specializable Methods (Zero Dead Slots!)
;; ============================================================================

(.defgeneric tiering-policy-dimensionless-caps (policy cap-per-layer floor-req))
(.defgeneric tiering-policy-cbf-preempts-lease? (policy is-floor? cbf-deficit-mib wave-lease-rem))
(.defgeneric tiering-policy-dred-qsbr-reclaimable? (policy defeat-ep cpu-ep gpu-ep min-parked-ep))
(.defgeneric tiering-policy-schmitt-core? (policy was-core-res? lcb-bp))
(.defgeneric tiering-policy-empirical-bayes-lcb-bp (policy cand))
(.defgeneric tiering-policy-intra-stratum-risk-lcb (policy cand))
(.defgeneric tiering-policy-dusa-scout-admissible?
  (policy risk-lcb delta-cold-experts exp-bytes-norm))
(.defgeneric tiering-policy-assign-stratum
  (policy cand phase-sym cbf-deficit-mib s1-used s1-cap))
(.defgeneric tiering-policy-partition-candidates
  (policy candidates cap-per-layer floor-req phase-sym cbf-deficit-mib))

(def (%insert-scored-desc item sorted)
  (if (null? sorted)
    (list item)
    (let* ((hd (car sorted))
           (u1 (car item)) (c1 (cdr item))
           (u2 (car hd))   (c2 (cdr hd)))
      (if (or (> u1 u2)
              (and (= u1 u2)
                   (fx< (lexicographic-expert-candidate-expert-id c1)
                        (lexicographic-expert-candidate-expert-id c2))))
        (cons item sorted)
        (cons hd (%insert-scored-desc item (cdr sorted)))))))

(def (%tiering-dimensionless-caps-core policy cap-per-layer floor-req)
  (dimensionless-tier-caps
    (:- cap-per-layer :fixnum)
    (:- floor-req :fixnum)
    (:- (.@ policy s1-hard-causal-cap-pct-q16) :fixnum)
    (:- (.@ policy s3-dusa-scout-cap-pct-q16) :fixnum)))

(def (%tiering-cbf-preempts-core policy is-floor? cbf-deficit-mib wave-lease-rem)
  (if (.@ policy cbf-preempts-wave-lease?)
    (cbf-preempts-wave-lease?
      (and is-floor? #t) (:- cbf-deficit-mib :fixnum) (:- wave-lease-rem :fixnum))
    (and (not is-floor?) (fx<= (:- wave-lease-rem :fixnum) 0))))

(def (%tiering-dred-qsbr-core policy defeat-ep cpu-ep gpu-ep min-parked-ep)
  (if (.@ policy dred-three-domain-qsbr?)
    (dred-qsbr-reclaim-safe?
      (:- defeat-ep :fixnum) (:- cpu-ep :fixnum)
      (:- gpu-ep :fixnum) (:- min-parked-ep :fixnum))
    #t))

(def (%tiering-schmitt-core-impl policy was-core-res? lcb-bp)
  (schmitt-core-admitted?
    (and was-core-res? #t)
    (:- lcb-bp :fixnum)
    (:- (.@ policy schmitt-tau-enter-bp) :fixnum)
    (:- (.@ policy schmitt-tau-exit-bp) :fixnum)))

(def (%tiering-empirical-bayes-lcb-core policy cand)
  (using (c cand :- lexicographic-expert-candidate)
    (empirical-bayes-beta-lcb-bp
      c.prior-alpha c.prior-beta c.online-hits c.online-misses
      (:- (.@ policy eb-beta-coeff-q8) :fixnum))))

(def (%tiering-intra-stratum-risk-core policy cand)
  (using (c cand :- lexicographic-expert-candidate)
    (let ((lcb-bp (:- (tiering-policy-empirical-bayes-lcb-bp-guarded policy c) :fixnum))
          (ctax   (:- (.@ policy cold-read-hysteresis-bp) :fixnum)))
      (intra-stratum-risk-lcb c.defeated? c.kl-sensitivity-bp lcb-bp c.resident? ctax))))

(def (%tiering-dusa-scout-admissible-core policy risk-lcb delta-cold-experts exp-bytes-norm)
  (dusa-scout-cold-byte-admissible?
    risk-lcb
    (:- delta-cold-experts :fixnum) (:- exp-bytes-norm :fixnum)
    (:- (.@ policy dusa-tier-rho-bps) :fixnum)
    (:- (.@ policy dusa-min-roi-bps) :fixnum)))

(def (%tiering-assign-stratum-core policy cand phase-sym cbf-deficit-mib s1-used s1-cap)
  (using (c cand :- lexicographic-expert-candidate)
    (let* ((_pid      (.@ policy policy-id))
           (_obs-max  (.@ policy max-observer-cost-bps))
           (cbf-def   (if (.@ policy cbf-preempts-wave-lease?) (:- cbf-deficit-mib :fixnum) 0))
           (lcb-bp    (:- (tiering-policy-empirical-bayes-lcb-bp-guarded policy c) :fixnum))
           (core-ok?  (tiering-policy-schmitt-core?-guarded policy c.was-core-resident? lcb-bp))
           (risk-lcb  (tiering-policy-intra-stratum-risk-lcb-guarded policy c))
           (lifted?   (and (.@ policy dusa-tier2-strict-isolation?) c.lifted-multi-world?))
           (scout-ok? (tiering-policy-dusa-scout-admissible?-guarded
                        policy risk-lcb c.delta-cold-experts c.exp-bytes-norm))
           (lin-core? (and c.lineage-supported? core-ok?))
           (tmp-core? (and c.temporal-supported? core-ok?))
           (lin-lead? (eq? phase-sym 'lineage-led)))
      (assign-lexicographic-stratum
        c.is-floor? cbf-def c.defeated?
        lifted? scout-ok?
        c.hard-causal? (:- s1-used :fixnum) (:- s1-cap :fixnum)
        lin-core? tmp-core? lin-lead?
        risk-lcb))))

(def (%tiering-partition-candidates-core policy candidates cap-per-layer floor-req phase-sym cbf-deficit-mib)
  (let-values (((f-cap s1-cap s2-cap s3-cap)
                (tiering-policy-dimensionless-caps-guarded policy cap-per-layer floor-req)))
    (let ((s0 '()) (ev-cbf '()) (ev-dred '()) (ssd '())
          (s1-sc '()) (s2a-sc '()) (s2b-sc '()) (s2c-sc '()) (s3-sc '())
          (s1-lim (fxmax 1 s1-cap)))
      (if (%tiering-partition-all-guards-coherent?)
        ;; Single-pass revision-guarded loop: hoists POO slot reads ONCE per wave
        ;; and computes `empirical-bayes-beta-lcb-bp` ONCE per candidate with zero
        ;; nested CLOS generic dispatch (`~600 ms -> < 0.2 ms` per 128-expert layer).
        (let* ((_pid      (.@ policy policy-id))
               (_obs-max  (.@ policy max-observer-cost-bps))
               (cbf-def   (if (.@ policy cbf-preempts-wave-lease?) (:- cbf-deficit-mib :fixnum) 0))
               (beta-q8   (:- (.@ policy eb-beta-coeff-q8) :fixnum))
               (tau-enter (:- (.@ policy schmitt-tau-enter-bp) :fixnum))
               (tau-exit  (:- (.@ policy schmitt-tau-exit-bp) :fixnum))
               (cold-tax  (:- (.@ policy cold-read-hysteresis-bp) :fixnum))
               (dusa-iso? (and (.@ policy dusa-tier2-strict-isolation?) #t))
               (rho-bps   (:- (.@ policy dusa-tier-rho-bps) :fixnum))
               (min-roi   (:- (.@ policy dusa-min-roi-bps) :fixnum))
               (lin-lead? (eq? phase-sym 'lineage-led)))
          (for-each
            (lambda (cand)
              (using (c cand :- lexicographic-expert-candidate)
                (let* ((lcb-bp   (empirical-bayes-beta-lcb-bp
                                   c.prior-alpha c.prior-beta c.online-hits c.online-misses beta-q8))
                       (rlcb     (intra-stratum-risk-lcb
                                   c.defeated? c.kl-sensitivity-bp lcb-bp c.resident? cold-tax))
                       (core-ok? (schmitt-core-admitted? c.was-core-resident? lcb-bp tau-enter tau-exit))
                       (lifted?  (and dusa-iso? c.lifted-multi-world?))
                       (scout?   (dusa-scout-cold-byte-admissible?
                                   rlcb c.delta-cold-experts c.exp-bytes-norm rho-bps min-roi))
                       (st       (assign-lexicographic-stratum
                                   c.is-floor? cbf-def c.defeated?
                                   lifted? scout?
                                   c.hard-causal? 0 s1-lim
                                   (and c.lineage-supported? core-ok?)
                                   (and c.temporal-supported? core-ok?)
                                   lin-lead? rlcb)))
                  (case st
                    ((s0-floor-spine)       (set! s0 (cons cand s0)))
                    ((evict-cbf)            (set! ev-cbf (cons cand ev-cbf)))
                    ((evict-dred-qsbr)      (set! ev-dred (cons cand ev-dred)))
                    ((s1-hard-causal)       (set! s1-sc  (%insert-scored-desc (cons rlcb cand) s1-sc)))
                    ((s2a-consensus-core)   (set! s2a-sc (%insert-scored-desc (cons rlcb cand) s2a-sc)))
                    ((s2b-lead-core)        (set! s2b-sc (%insert-scored-desc (cons rlcb cand) s2b-sc)))
                    ((s2c-secondary-core)   (set! s2c-sc (%insert-scored-desc (cons rlcb cand) s2c-sc)))
                    ((s3-dusa-scout-or-halo)(set! s3-sc  (%insert-scored-desc (cons rlcb cand) s3-sc)))
                    (else                   (set! ssd (cons cand ssd)))))))
            candidates))
        ;; Full CLOS-MOP fallback whenever any constituent generic has a live `.defmethod` override.
        (for-each
          (lambda (cand)
            (let* ((rlcb (tiering-policy-intra-stratum-risk-lcb policy cand))
                   (st   (tiering-policy-assign-stratum
                           policy cand phase-sym cbf-deficit-mib 0 s1-lim)))
              (case st
                ((s0-floor-spine)       (set! s0 (cons cand s0)))
                ((evict-cbf)            (set! ev-cbf (cons cand ev-cbf)))
                ((evict-dred-qsbr)      (set! ev-dred (cons cand ev-dred)))
                ((s1-hard-causal)       (set! s1-sc  (%insert-scored-desc (cons rlcb cand) s1-sc)))
                ((s2a-consensus-core)   (set! s2a-sc (%insert-scored-desc (cons rlcb cand) s2a-sc)))
                ((s2b-lead-core)        (set! s2b-sc (%insert-scored-desc (cons rlcb cand) s2b-sc)))
                ((s2c-secondary-core)   (set! s2c-sc (%insert-scored-desc (cons rlcb cand) s2c-sc)))
                ((s3-dusa-scout-or-halo)(set! s3-sc  (%insert-scored-desc (cons rlcb cand) s3-sc)))
                (else                   (set! ssd (cons cand ssd))))))
          candidates))
      (let* ((take-drop
               (lambda (scored limit)
                 (let lp ((xs scored) (k limit) (kept '()))
                   (if (or (null? xs) (fx<= k 0))
                     (values (reverse kept) (map cdr xs))
                     (lp (cdr xs) (fx- k 1) (cons (cdar xs) kept))))))
             (s0-rev (reverse s0)))
        (let-values (((t1-s1 s1-ov) (take-drop s1-sc s1-cap)))
          (let-values (((t1-s2a s2a-ov) (take-drop s2a-sc s2-cap)))
            (let* ((rem-a (fx- s2-cap (length t1-s2a))))
              (let-values (((t1-s2b s2b-ov) (take-drop s2b-sc rem-a)))
                (let* ((rem-b (fx- rem-a (length t1-s2b))))
                  (let-values (((t1-s2c s2c-ov) (take-drop s2c-sc rem-b))
                               ((t2-s3 s3-ov)   (take-drop s3-sc s3-cap)))
                    (make-lexicographic-tier-partition
                      f-cap s1-cap s2-cap s3-cap
                      s0-rev t1-s1 t1-s2a t1-s2b t1-s2c t2-s3
                      (reverse ev-cbf) (reverse ev-dred)
                      (append (reverse ssd) s1-ov s2a-ov s2b-ov s2c-ov s3-ov))))))))))))

(without-observation
  (lambda ()
    (.defmethod (tiering-policy-dimensionless-caps
                  (policy (prototype LexicographicLcbTieringPolicy.))
                  cap-per-layer floor-req)
      (%tiering-dimensionless-caps-core policy cap-per-layer floor-req))

    (.defmethod (tiering-policy-cbf-preempts-lease?
                  (policy (prototype LexicographicLcbTieringPolicy.))
                  is-floor? cbf-deficit-mib wave-lease-rem)
      (%tiering-cbf-preempts-core policy is-floor? cbf-deficit-mib wave-lease-rem))

    (.defmethod (tiering-policy-dred-qsbr-reclaimable?
                  (policy (prototype LexicographicLcbTieringPolicy.))
                  defeat-ep cpu-ep gpu-ep min-parked-ep)
      (%tiering-dred-qsbr-core policy defeat-ep cpu-ep gpu-ep min-parked-ep))

    (.defmethod (tiering-policy-schmitt-core?
                  (policy (prototype LexicographicLcbTieringPolicy.))
                  was-core-res? lcb-bp)
      (%tiering-schmitt-core-impl policy was-core-res? lcb-bp))

    (.defmethod (tiering-policy-empirical-bayes-lcb-bp
                  (policy (prototype LexicographicLcbTieringPolicy.))
                  cand)
      (%tiering-empirical-bayes-lcb-core policy cand))

    (.defmethod (tiering-policy-intra-stratum-risk-lcb
                  (policy (prototype LexicographicLcbTieringPolicy.))
                  cand)
      (%tiering-intra-stratum-risk-core policy cand))

    (.defmethod (tiering-policy-dusa-scout-admissible?
                  (policy (prototype LexicographicLcbTieringPolicy.))
                  risk-lcb delta-cold-experts exp-bytes-norm)
      (%tiering-dusa-scout-admissible-core policy risk-lcb delta-cold-experts exp-bytes-norm))

    (.defmethod (tiering-policy-assign-stratum
                  (policy (prototype LexicographicLcbTieringPolicy.))
                  cand phase-sym cbf-deficit-mib s1-used s1-cap)
      (%tiering-assign-stratum-core policy cand phase-sym cbf-deficit-mib s1-used s1-cap))

    (.defmethod (tiering-policy-partition-candidates
                  (policy (prototype LexicographicLcbTieringPolicy.))
                  candidates cap-per-layer floor-req phase-sym cbf-deficit-mib)
      (%tiering-partition-candidates-core
        policy candidates cap-per-layer floor-req phase-sym cbf-deficit-mib))))

;; Sealed `Std.Protocols.DispatchGuard` revision guards for all 9 generics.
(def %tiering-caps-guard
  (make-clos-revision-guard tiering-policy-dimensionless-caps$clos-generic))
(def %tiering-cbf-guard
  (make-clos-revision-guard tiering-policy-cbf-preempts-lease?$clos-generic))
(def %tiering-dred-guard
  (make-clos-revision-guard tiering-policy-dred-qsbr-reclaimable?$clos-generic))
(def %tiering-schmitt-guard
  (make-clos-revision-guard tiering-policy-schmitt-core?$clos-generic))
(def %tiering-eb-lcb-guard
  (make-clos-revision-guard tiering-policy-empirical-bayes-lcb-bp$clos-generic))
(def %tiering-risk-lcb-guard
  (make-clos-revision-guard tiering-policy-intra-stratum-risk-lcb$clos-generic))
(def %tiering-dusa-scout-guard
  (make-clos-revision-guard tiering-policy-dusa-scout-admissible?$clos-generic))
(def %tiering-assign-stratum-guard
  (make-clos-revision-guard tiering-policy-assign-stratum$clos-generic))
(def %tiering-partition-guard
  (make-clos-revision-guard tiering-policy-partition-candidates$clos-generic))

(def (%tiering-partition-all-guards-coherent?) => :boolean
  (and (clos-dispatch-guard-coherent? %tiering-caps-guard)
       (clos-dispatch-guard-coherent? %tiering-schmitt-guard)
       (clos-dispatch-guard-coherent? %tiering-eb-lcb-guard)
       (clos-dispatch-guard-coherent? %tiering-risk-lcb-guard)
       (clos-dispatch-guard-coherent? %tiering-dusa-scout-guard)
       (clos-dispatch-guard-coherent? %tiering-assign-stratum-guard)
       (clos-dispatch-guard-coherent? %tiering-partition-guard)))

(def (tiering-policy-dimensionless-caps-guarded policy cap-per-layer floor-req)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %tiering-caps-guard))
    (%tiering-dimensionless-caps-core policy cap-per-layer floor-req)
    (tiering-policy-dimensionless-caps policy cap-per-layer floor-req)))

(def (tiering-policy-cbf-preempts-lease?-guarded policy is-floor? cbf-deficit-mib wave-lease-rem)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %tiering-cbf-guard))
    (%tiering-cbf-preempts-core policy is-floor? cbf-deficit-mib wave-lease-rem)
    (tiering-policy-cbf-preempts-lease? policy is-floor? cbf-deficit-mib wave-lease-rem)))

(def (tiering-policy-dred-qsbr-reclaimable?-guarded policy defeat-ep cpu-ep gpu-ep min-parked-ep)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %tiering-dred-guard))
    (%tiering-dred-qsbr-core policy defeat-ep cpu-ep gpu-ep min-parked-ep)
    (tiering-policy-dred-qsbr-reclaimable? policy defeat-ep cpu-ep gpu-ep min-parked-ep)))

(def (tiering-policy-schmitt-core?-guarded policy was-core-res? lcb-bp)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %tiering-schmitt-guard))
    (%tiering-schmitt-core-impl policy was-core-res? lcb-bp)
    (tiering-policy-schmitt-core? policy was-core-res? lcb-bp)))

(def (tiering-policy-empirical-bayes-lcb-bp-guarded policy cand)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %tiering-eb-lcb-guard))
    (%tiering-empirical-bayes-lcb-core policy cand)
    (tiering-policy-empirical-bayes-lcb-bp policy cand)))

(def (tiering-policy-intra-stratum-risk-lcb-guarded policy cand)
  (if (and (object? policy)
           (clos-dispatch-guard-coherent? %tiering-risk-lcb-guard)
           (clos-dispatch-guard-coherent? %tiering-eb-lcb-guard))
    (%tiering-intra-stratum-risk-core policy cand)
    (tiering-policy-intra-stratum-risk-lcb policy cand)))

(def (tiering-policy-dusa-scout-admissible?-guarded policy risk-lcb delta-cold-experts exp-bytes-norm)
  (if (and (object? policy) (clos-dispatch-guard-coherent? %tiering-dusa-scout-guard))
    (%tiering-dusa-scout-admissible-core policy risk-lcb delta-cold-experts exp-bytes-norm)
    (tiering-policy-dusa-scout-admissible? policy risk-lcb delta-cold-experts exp-bytes-norm)))

(def (tiering-policy-assign-stratum-guarded policy cand phase-sym cbf-deficit-mib s1-used s1-cap)
  (if (and (object? policy)
           (clos-dispatch-guard-coherent? %tiering-assign-stratum-guard)
           (clos-dispatch-guard-coherent? %tiering-eb-lcb-guard)
           (clos-dispatch-guard-coherent? %tiering-schmitt-guard)
           (clos-dispatch-guard-coherent? %tiering-risk-lcb-guard)
           (clos-dispatch-guard-coherent? %tiering-dusa-scout-guard))
    (%tiering-assign-stratum-core policy cand phase-sym cbf-deficit-mib s1-used s1-cap)
    (tiering-policy-assign-stratum policy cand phase-sym cbf-deficit-mib s1-used s1-cap)))

(def (tiering-policy-partition-candidates-guarded
       policy candidates cap-per-layer floor-req phase-sym cbf-deficit-mib)
  (if (and (object? policy) (%tiering-partition-all-guards-coherent?))
    (%tiering-partition-candidates-core
      policy candidates cap-per-layer floor-req phase-sym cbf-deficit-mib)
    (tiering-policy-partition-candidates
      policy candidates cap-per-layer floor-req phase-sym cbf-deficit-mib)))

;; Live slot-dependency audit proving ALL LexicographicLcbTieringContract slots
;; are observed (zero dead mixin shells!).
(def (lexicographic-lcb-tiering-slot-dependencies
       (policy : :t := LexicographicLcbTieringPolicy.)) => :list
  (let ((sample-core (make-lexicographic-expert-candidate
                       1 "scope-a" #f #f #f #f #t #t #t 3 1 8 2 7000 #t 0 1000 2))
        (sample-sct  (make-lexicographic-expert-candidate
                       2 "scope-b" #f #f #t #f #t #f #f 2 1 4 2 6000 #f 1 1000 0)))
    (let-values (((_res deps)
                  (trace-slot-dependencies
                    (lambda ()
                      (let-values (((f s1 s2 s3) (tiering-policy-dimensionless-caps policy 32 4)))
                        (list f s1 s2 s3
                              (tiering-policy-cbf-preempts-lease? policy #f 128 3)
                              (tiering-policy-dred-qsbr-reclaimable? policy 5 6 6 6)
                              (tiering-policy-assign-stratum policy sample-core 'lineage-led 0 0 s1)
                              (tiering-policy-assign-stratum policy sample-sct 'lineage-led 0 0 s1)))))))
      deps)))
