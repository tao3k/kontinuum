;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rules & POO Policies (`ND-4a..4e`) Serving Authoritative
;;; Scientific Laws (Hardware Memory-Bandwidth Physics, Shannon Predictive
;;; Entropy, MVCC/Causal Consistency & Formal Soundness):
;;;   Dependent-Tier Single-Hole Direct Fused No-Decode (`FPV`) Promotion,
;;;   Pre-Stratified Multi-Lane `M-Cone` Shared-Stem Prefix Folding,
;;;   Tight-MoE Layer-Union Staging-Fit Co-Routing Closure (`nw = 1`), &
;;;   Epoch-, Cut-Digest-, & Tenant-Fenced Drafter-Seed Memoization
;;;   (`std/lease/dependent-tier-fpv-and-zero-spill-moe.ss`).
;;;
;;; Formal Proofs:
;;;   - Pure Lean 4: `dev/proofs/lean/InferenceContextSystem/DependentTierFpvAndZeroSpillMoeSafety.lean`
;;;     (`12` positive theorems + `8` constructive refutations `RED-NEG-ND4-1..8`, `0 sorry`, `0 axiom`).
;;;   - Two-Layer `LeanPoo.Quint`:
;;;     `dev/proofs/lean/QuintProjection/IcsDependentTierFpvAndZeroSpillMoeSpec.lean`
;;;     -> `ics_dependent_tier_fpv_and_zero_spill_moe_spec.qnt` (`9/9` Quint, `8` delta mutants).
;;;
;;; Pure Tier-1 SSOT Algebra (`STD_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO raw mutex).

(import (only-in :clan/poo/object .def)
        "pre-wired-expert-slab-pool.ss"
        "tight-moe-shared-cut-nodecode.ss")

(export
  +nd4-union-fit-hard-floor-q16+
  nd4-single-hole-fpv-admissible?
  nd4-single-hole-mcone-serial-waves
  nd4-single-hole-fpv-waves
  nd4-mcone-shared-stem-fold-admissible?
  nd4-mcone-folded-stem-waves
  nd4-mcone-unfolded-stem-waves
  nd4-mcone-folded-kv-tokens
  nd4-mcone-unfolded-kv-tokens
  nd4-layer-union-staging-fit-admissible?
  nd4-layer-union-shed-count
  nd4-layer-union-micro-waves
  nd4-union-fit-row-allowed?
  nd4-drafter-cut-seed-hit?
  nd4-cut-rewind-exact?
  nd4-fit-layer-union-to-staging!
  DependentTierFpvPolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +nd4-union-fit-hard-floor-q16+ 52431) ;; 80.0% certified ArgmaxInvariantCert hard mass floor

;; ============================================================================
;; 1. `ND-4a`: Dependent-Tier Single-Hole Direct `FPV` Promotion
;; ============================================================================

;; Bit-identical to Lean 4 `nd4SingleHoleFpvAdmissible`.
(def (nd4-single-hole-fpv-admissible?
       (mqueue-len : :fixnum)
       (active-cut-len : :fixnum)
       (stale-in-cut : :fixnum)
       (unresolved-defeaters : :fixnum)
       (max-tokens : :fixnum)
       (cut-admitted? : :boolean)) => :boolean
  (and (fx= mqueue-len 1)
       cut-admitted?
       (fx> active-cut-len 0)
       (fx= stale-in-cut 0)
       (fx= unresolved-defeaters 0)
       (fx> max-tokens 0)))

;; Bit-identical to Lean 4 `nd4SingleHoleMconeSerialWaves`.
(def (nd4-single-hole-mcone-serial-waves (stem-len : :fixnum) (out-tokens : :fixnum)) => :fixnum
  (fx+ (fxmax 0 stem-len) (fxmax 0 out-tokens)))

;; Bit-identical to Lean 4 `nd4SingleHoleFpvWaves`.
(def (nd4-single-hole-fpv-waves (cold-tail-waves : :fixnum) (warm-hit? : :boolean)) => :fixnum
  (if warm-hit? 1 (fx+ 1 (fxmax 0 cold-tail-waves))))

;; ============================================================================
;; 2. `ND-4b`: Pre-Stratified Multi-Lane `M-Cone` Shared-Stem Prefix Folding
;; ============================================================================

;; Bit-identical to Lean 4 `nd4MconeSharedStemFoldAdmissible`.
(def (nd4-mcone-shared-stem-fold-admissible?
       (mqueue-len : :fixnum)
       (lcp-len : :fixnum)
       (min-stem-len : :fixnum)
       (active-cut-len : :fixnum)
       (max-seq : :fixnum)
       (stale-in-cut : :fixnum)) => :boolean
  (and (fx>= mqueue-len 2)
       (fx>= lcp-len 2)
       (fx< lcp-len min-stem-len)
       (fx< (fx+ (fxmax 0 active-cut-len) lcp-len) max-seq)
       (fx= stale-in-cut 0)))

;; Bit-identical to Lean 4 `nd4MconeFoldedStemWaves` & `nd4MconeUnfoldedStemWaves`.
(def (nd4-mcone-folded-stem-waves (max-tail-len : :fixnum)) => :fixnum
  (fx+ 1 (fxmax 0 max-tail-len)))

(def (nd4-mcone-unfolded-stem-waves (lcp-len : :fixnum) (max-tail-len : :fixnum)) => :fixnum
  (fx+ (fxmax 0 lcp-len) (fxmax 0 max-tail-len)))

;; Bit-identical to Lean 4 `nd4MconeFoldedKvTokens` & `nd4MconeUnfoldedKvTokens`.
(def (nd4-mcone-folded-kv-tokens (lcp-len : :fixnum) (sum-tail-len : :fixnum)) => :fixnum
  (fx+ (fxmax 0 lcp-len) (fxmax 0 sum-tail-len)))

(def (nd4-mcone-unfolded-kv-tokens
       (mqueue-len : :fixnum) (lcp-len : :fixnum) (sum-tail-len : :fixnum)) => :fixnum
  (fx+ (fx* (fxmax 0 mqueue-len) (fxmax 0 lcp-len)) (fxmax 0 sum-tail-len)))

;; ============================================================================
;; 3. `ND-4c`: Tight-MoE Layer-Union Staging-Fit Co-Routing Closure (`nw = 1`)
;; ============================================================================

;; Bit-identical to Lean 4 `nd4LayerUnionStagingFitAdmissible`.
(def (nd4-layer-union-staging-fit-admissible?
       (fused? : :boolean)
       (alpha-q16 : :fixnum)
       (env-cap : :fixnum)
       (live-hot : :fixnum)
       (stage-cap : :fixnum)
       (unique-cold : :fixnum)
       (protected-cold : :fixnum)) => :boolean
  (and fused?
       (fx> alpha-q16 0)
       (fx> env-cap 0)
       (fx< env-cap +nd3-tight-env-cap-threshold+)
       (fx>= (fx* (fxmax 0 live-hot) 4) (fx* env-cap 3))
       (fx> stage-cap 0)
       (fx> unique-cold stage-cap)
       (fx<= protected-cold stage-cap)))

;; Bit-identical to Lean 4 `nd4LayerUnionShedCount`.
(def (nd4-layer-union-shed-count
       (fused? : :boolean)
       (alpha-q16 : :fixnum)
       (env-cap : :fixnum)
       (live-hot : :fixnum)
       (stage-cap : :fixnum)
       (unique-cold : :fixnum)
       (protected-cold : :fixnum)
       (sheddable-avail : :fixnum)) => :fixnum
  (if (nd4-layer-union-staging-fit-admissible?
        fused? alpha-q16 env-cap live-hot stage-cap unique-cold protected-cold)
    (fxmin (fx- unique-cold stage-cap) (fxmax 0 sheddable-avail))
    0))

;; Bit-identical to Lean 4 `nd4LayerUnionMicroWaves`.
(def (nd4-layer-union-micro-waves (unique-cold-after : :fixnum) (stage-cap : :fixnum)) => :fixnum
  (if (or (fx<= stage-cap 0) (fx<= unique-cold-after 0))
    1
    (fxquotient (fx+ unique-cold-after (fx- stage-cap 1)) stage-cap)))

;; Bit-identical to Lean 4 `nd4UnionFitRowAllowed`.
(def (nd4-union-fit-row-allowed?
       (alpha-q16 : :fixnum)
       (is-spine? : :boolean)
       (is-verify-row? : :boolean)
       (is-top1? : :boolean)
       (is-resident? : :boolean)
       (rem-mass-q16 : :fixnum)) => :boolean
  (and (fx> alpha-q16 0)
       (not is-spine?)
       (not is-verify-row?)
       (not is-top1?)
       (not is-resident?)
       (fx>= rem-mass-q16 +nd4-union-fit-hard-floor-q16+)))

;; ============================================================================
;; 4. `ND-4d` & `ND-4e`: Cut-Digest Drafter Memoization & Rewind Exactness
;; ============================================================================

;; Bit-identical to Lean 4 `nd4DrafterCutSeedHit`.
(def (nd4-drafter-cut-seed-hit?
       (has-seeded? : :boolean)
       (seeded-epoch : :fixnum)
       (live-epoch : :fixnum)
       (seeded-cut-digest : :integer)
       (cut-digest : :integer)
       (seeded-tenant-id : :integer)
       (tenant-id : :integer)) => :boolean
  (and has-seeded?
       (fx= seeded-epoch live-epoch)
       (> cut-digest 0)
       (= seeded-cut-digest cut-digest)
       (= seeded-tenant-id tenant-id)))

;; Bit-identical to Lean 4 `nd4CutRewindExact`.
(def (nd4-cut-rewind-exact?
       (active-cut-len : :fixnum)
       (pos-after-restore : :fixnum)
       (has-recurrent? : :boolean)
       (gdn-restored? : :boolean)) => :boolean
  (and (fx= pos-after-restore active-cut-len)
       (or (not has-recurrent?) gdn-restored?)))

;; ============================================================================
;; 5. In-Place `ND-4c` Layer-Union Staging-Fit Co-Router (`nw = 1` Closure)
;; ============================================================================

(def (%nd4-sort-shed-asc (xs : :list)) => :list
  (let lp ((r xs) (acc '()))
    (if (null? r)
      acc
      (lp (cdr r)
          (let ins ((p (car r)) (ys acc))
            (if (or (null? ys)
                    (fl< (cdr p) (cdr (car ys)))
                    (and (fl= (cdr p) (cdr (car ys)))
                         (fx<= (car p) (car (car ys)))))
              (cons p ys)
              (cons (car ys) (ins p (cdr ys)))))))))

;; In-place tight-MoE layer-union staging-fit executor (`ND-4c`):
;; Runs right after `nd3-prune-fused-envelope-batch!` ONLY on tight warm Sparse-MoE
;; fused waves with `alpha-q16 > 0` (`ZeroUlpExactCert.` is unconditionally untouched!).
;; Never drops ANY spine row, ANY verify row (`b > max-sp`), ANY row's Top-1 expert,
;; or ANY resident Tier-1 Hot-Core expert; sheds only the lowest layer-wide mass
;; non-spine query-prefix tail cold experts down to `stage-cap`, preserving per-row
;; `>= 80.0%` (`52431/65536`) certified mass floor and exact L1 weight renormalization (`Σ w' == orig-s`).
;; Returns `(values dropped-slots renorm? shed-experts)`.
(def (nd4-fit-layer-union-to-staging!
       (pool : pre-wired-pool-state)
       (li : :fixnum)
       (B : :fixnum)
       (K : :fixnum)
       (n-experts : :fixnum)
       (ids-u32 : :u32vector)
       (ws-f32 : :f32vector)
       (alpha-q16 : :fixnum)
       (live-hot-slots : :fixnum)
       (env-cap : :fixnum)
       (stage-cap : :fixnum)
       (primary-spine : :fixnum)
       (spine-mask : :integer := 0))
  (if (or (fx<= alpha-q16 0) (fx<= env-cap 0) (fx>= env-cap +nd3-tight-env-cap-threshold+)
          (fx< (fx* (fxmax 0 live-hot-slots) 4) (fx* env-cap 3))
          (fx<= stage-cap 0) (fx<= B 0) (fx<= K 0) (fx<= n-experts 0))
    (values 0 #f 0)
    (let* ((max-sp    (nd3-max-spine-row primary-spine spine-mask B))
           (cold-st   (make-s32vector n-experts 0))     ;; `0=absent, 1=sheddable, 2=protected`
           (cold-mass (make-f32vector n-experts 0.0))
           (row-orig  (make-f32vector B 0.0))
           (row-cur   (make-f32vector B 0.0))
           (row-top1  (make-s32vector B -1))
           (row-prot  (make-vector B #f))
           (row-mod   (make-vector B #f)))
      ;; Pass 1: Classify every active cold expert as `protected (2)` or `sheddable (1)`.
      (do ((b 0 (fx+ b 1))) ((fx>= b B))
        (let* ((base  (fx* b K))
               (prot? (or (nd3-row-is-spine? b primary-spine spine-mask) (fx> b max-sp)))
               (os    0.0)
               (t1k   -1)
               (t1w   -1.0))
          (vector-set! row-prot b prot?)
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (let* ((idx (fx+ base k))
                   (eid (u32vector-ref ids-u32 idx))
                   (w   (f32vector-ref ws-f32 idx)))
              (when (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0))
                (set! os (fl+ os w))
                (when (fl> w t1w) (set! t1w w) (set! t1k k)))))
          (f32vector-set! row-orig b os)
          (f32vector-set! row-cur b os)
          (s32vector-set! row-top1 b t1k)
          (do ((k 0 (fx+ k 1))) ((fx>= k K))
            (let* ((idx (fx+ base k))
                   (eid (u32vector-ref ids-u32 idx))
                   (w   (f32vector-ref ws-f32 idx)))
              (when (and (fx>= eid 0) (fx< eid n-experts) (flfinite? w) (fl> w 0.0)
                         (fx< (pre-wired-pool-lookup-slot pool li eid) 0))
                (if (or prot? (fx= k t1k))
                  (s32vector-set! cold-st eid 2)
                  (begin
                    (when (fx= (s32vector-ref cold-st eid) 0)
                      (s32vector-set! cold-st eid 1))
                    (f32vector-set! cold-mass eid (fl+ (f32vector-ref cold-mass eid) w)))))))))
      ;; Pass 2: Check `nd4-layer-union-staging-fit-admissible?` and sort sheddable cold tail ascending.
      (let* ((u-cold 0)
             (p-cold 0)
             (scands '()))
        (do ((e 0 (fx+ e 1))) ((fx>= e n-experts))
          (let ((st (s32vector-ref cold-st e)))
            (when (fx> st 0)
              (set! u-cold (fx+ u-cold 1))
              (if (fx= st 2)
                (set! p-cold (fx+ p-cold 1))
                (set! scands (cons (cons e (f32vector-ref cold-mass e)) scands))))))
        (if (not (nd4-layer-union-staging-fit-admissible?
                   #t alpha-q16 env-cap live-hot-slots stage-cap u-cold p-cold))
          (values 0 #f 0)
          (let* ((need   (fx- u-cold stage-cap))
                 (sorted (%nd4-sort-shed-asc scands))
                 (hard-f (fl/ (exact->inexact +nd4-union-fit-hard-floor-q16+) 65536.0))
                 (shed-e 0)
                 (drop-n 0)
                 (scan-b (fxmin B (fx+ max-sp 1))))
            (let slp ((xs sorted))
              (when (and (pair? xs) (fx< shed-e need))
                (let* ((eid  (:- (caar xs) :fixnum))
                       ;; Verify dropping `eid` respects `>= 80.0%` certified floor on EVERY non-spine row using `eid`.
                       (safe?
                         (let rchk ((b 0))
                           (if (fx>= b scan-b)
                             #t
                             (if (vector-ref row-prot b)
                               (rchk (fx+ b 1))
                               (let* ((base (fx* b K))
                                      (t1k  (s32vector-ref row-top1 b))
                                      (dw   (let klp ((k 0) (acc 0.0))
                                              (if (fx>= k K) acc
                                                (let ((idx (fx+ base k)))
                                                  (if (and (not (fx= k t1k))
                                                           (fx= (u32vector-ref ids-u32 idx) eid))
                                                    (klp (fx+ k 1) (fl+ acc (f32vector-ref ws-f32 idx)))
                                                    (klp (fx+ k 1) acc)))))))
                                 (if (fl<= dw 0.0)
                                   (rchk (fx+ b 1))
                                   (let ((orig (f32vector-ref row-orig b))
                                         (rem  (fl- (f32vector-ref row-cur b) dw)))
                                     (if (and (fl> orig 1e-12) (fl>= rem (fl* hard-f orig)))
                                       (rchk (fx+ b 1))
                                       #f)))))))))
                  (when safe?
                    (do ((b 0 (fx+ b 1))) ((fx>= b scan-b))
                      (unless (vector-ref row-prot b)
                        (let ((base (fx* b K)) (t1k (s32vector-ref row-top1 b)))
                          (do ((k 0 (fx+ k 1))) ((fx>= k K))
                            (let ((idx (fx+ base k)))
                              (when (and (not (fx= k t1k)) (fx= (u32vector-ref ids-u32 idx) eid))
                                (let ((w (f32vector-ref ws-f32 idx)))
                                  (u32vector-set! ids-u32 idx n-experts)
                                  (f32vector-set! ws-f32 idx 0.0)
                                  (f32vector-set! row-cur b (fl- (f32vector-ref row-cur b) w))
                                  (vector-set! row-mod b #t)
                                  (set! drop-n (fx+ drop-n 1)))))))))
                    (set! shed-e (fx+ shed-e 1)))
                  (slp (cdr xs)))))
            ;; Pass 3: Exact L1 mass conservation renormalization on every modified non-spine prefix row!
            (when (fx> shed-e 0)
              (do ((b 0 (fx+ b 1))) ((fx>= b scan-b))
                (when (vector-ref row-mod b)
                  (let* ((base  (fx* b K))
                         (orig  (f32vector-ref row-orig b))
                         (cur   (f32vector-ref row-cur b))
                         (scale (if (fl> cur 1e-12) (fl/ orig cur) 1.0)))
                    (do ((k 0 (fx+ k 1))) ((fx>= k K))
                      (let* ((idx (fx+ base k))
                             (eid (u32vector-ref ids-u32 idx)))
                        (when (and (fx>= eid 0) (fx< eid n-experts))
                          (f32vector-set! ws-f32 idx (fl* (f32vector-ref ws-f32 idx) scale)))))))))
            (values drop-n (fx> shed-e 0) shed-e)))))))

(.def DependentTierFpvPolicy.
  policy-name:                  'nd-4-dependent-tier-fpv-and-zero-spill-moe-policy
  union-fit-hard-floor-q16:     +nd4-union-fit-hard-floor-q16+
  single-hole-fpv-admissible?:  nd4-single-hole-fpv-admissible?
  mcone-stem-fold-admissible?:  nd4-mcone-shared-stem-fold-admissible?
  layer-union-fit-admissible?:  nd4-layer-union-staging-fit-admissible?
  layer-union-shed-count:       nd4-layer-union-shed-count
  layer-union-micro-waves:      nd4-layer-union-micro-waves
  union-fit-row-allowed?:       nd4-union-fit-row-allowed?
  drafter-cut-seed-hit?:        nd4-drafter-cut-seed-hit?
  cut-rewind-exact?:            nd4-cut-rewind-exact?
  fit-layer-union-to-staging!:  nd4-fit-layer-union-to-staging!)
