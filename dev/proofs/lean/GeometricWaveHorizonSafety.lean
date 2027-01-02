/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Zero-Import Formal Verification of the Single-Authority DecodeEngine
  Geometric Wave-Horizon, Compile-Only Dyadic Prewarm & Cost-Optimal
  Prefill Partition Backbone (`runtime/decode/geometric-wave-horizon.ss`).

  All proofs are constructive, self-contained in core Lean, and checked
  under `-DwarningAsError=true`.
-/

import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.Decode.GeometricWaveHorizon

def bpScale : Nat := 10000
def minLatUs : Nat := 1000
def maxLatUs : Nat := 500000
def maxPrefillChunk : Nat := 64

def clampNat (v lo hi : Nat) : Nat :=
  if v < lo then lo else if v > hi then hi else v

theorem clampNat_ge_lo (v lo hi : Nat) (h : lo ≤ hi) : lo ≤ clampNat v lo hi := by
  unfold clampNat; split <;> first | omega | (split <;> omega)

theorem clampNat_le_hi (v lo hi : Nat) (h : lo ≤ hi) : clampNat v lo hi ≤ hi := by
  unfold clampNat; split <;> first | omega | (split <;> omega)

theorem clampNat_eq_self (v lo hi : Nat) (hlo : lo ≤ v) (hhi : v ≤ hi) :
    clampNat v lo hi = v := by
  unfold clampNat; split <;> first | omega | (split <;> omega)

theorem clampNat_idempotent (v lo hi : Nat) (h : lo ≤ hi) :
    clampNat (clampNat v lo hi) lo hi = clampNat v lo hi :=
  clampNat_eq_self _ lo hi (clampNat_ge_lo v lo hi h) (clampNat_le_hi v lo hi h)

theorem clampNat_mono (a b lo hi : Nat) (h : lo ≤ hi) (hab : a ≤ b) :
    clampNat a lo hi ≤ clampNat b lo hi := by
  by_cases h1 : a < lo <;> by_cases h2 : a > hi <;> by_cases h3 : b < lo <;> by_cases h4 : b > hi <;>
    simp [clampNat, h1, h2, h3, h4] <;> omega

-- Exact Fixed-Point Geometric-Chain Survival Sum
def geomTerm : Nat → Nat → Nat
  | 0, _ => bpScale
  | k + 1, p => (geomTerm k p * p) / bpScale
def geomSum : Nat → Nat → Nat
  | 0, _ => 0
  | n + 1, p => geomSum n p + geomTerm n p
def geomExpectedBp (b pBp : Nat) : Nat :=
  let p := clampNat pBp 0 bpScale
  if b ≤ 1 then bpScale else geomSum b p
def linearUpperBp (b pBp : Nat) : Nat :=
  let p := clampNat pBp 0 bpScale
  if b ≤ 1 then bpScale else bpScale + (b - 1) * p

theorem geomTerm_zero (p : Nat) : geomTerm 0 p = bpScale := rfl
theorem geomTerm_succ (k p : Nat) : geomTerm (k + 1) p = (geomTerm k p * p) / bpScale := rfl
theorem geomTerm_zero_prob_succ (k : Nat) : geomTerm (k + 1) 0 = 0 := by simp [geomTerm]

theorem geomTerm_le_scale (k p : Nat) (hp : p ≤ bpScale) : geomTerm k p ≤ bpScale := by
  induction k with
  | zero => exact Nat.le_refl _
  | succ k ih =>
    simp only [geomTerm]
    have hdiv := Nat.div_le_div_right (c := bpScale) (Nat.mul_le_mul ih hp)
    have hsimp : (bpScale * bpScale) / bpScale = bpScale := by decide
    omega

theorem geomTerm_antitone_step (k p : Nat) (hp : p ≤ bpScale) :
    geomTerm (k + 1) p ≤ geomTerm k p := by
  simp only [geomTerm]
  have hdiv := Nat.div_le_div_right (c := bpScale) (Nat.mul_le_mul_left (geomTerm k p) hp)
  rw [Nat.mul_div_cancel _ (by decide : 0 < bpScale)] at hdiv; exact hdiv

theorem geomTerm_antitone (j k p : Nat) (hjk : j ≤ k) (hp : p ≤ bpScale) :
    geomTerm k p ≤ geomTerm j p := by
  induction hjk with
  | refl => exact Nat.le_refl _
  | step _ ih => exact Nat.le_trans (geomTerm_antitone_step _ p hp) ih

theorem geomTerm_mono_prob (k p q : Nat) (hpq : p ≤ q) : geomTerm k p ≤ geomTerm k q := by
  induction k with
  | zero => exact Nat.le_refl _
  | succ k ih => exact Nat.div_le_div_right (Nat.mul_le_mul ih hpq)

theorem geomTerm_full_prob (k : Nat) : geomTerm k bpScale = bpScale := by
  induction k with
  | zero => rfl
  | succ k ih => simp only [geomTerm, ih]; decide

theorem geomTerm_succ_le_prob (k p : Nat) (hp : p ≤ bpScale) : geomTerm (k + 1) p ≤ p := by
  simp only [geomTerm]
  have hdiv := Nat.div_le_div_right (c := bpScale) (Nat.mul_le_mul_right p (geomTerm_le_scale k p hp))
  rw [Nat.mul_div_cancel_left p (by decide : 0 < bpScale)] at hdiv; exact hdiv

theorem geomSum_zero (p : Nat) : geomSum 0 p = 0 := rfl
theorem geomSum_one (p : Nat) : geomSum 1 p = bpScale := by simp [geomSum, geomTerm]
theorem geomSum_succ (n p : Nat) : geomSum (n + 1) p = geomSum n p + geomTerm n p := rfl

theorem geomSum_mono_batch (m n p : Nat) (hmn : m ≤ n) : geomSum m p ≤ geomSum n p := by
  induction hmn with
  | refl => exact Nat.le_refl _
  | step _ ih => simp only [geomSum]; omega

theorem geomSum_mono_prob (n p q : Nat) (hpq : p ≤ q) : geomSum n p ≤ geomSum n q := by
  induction n with
  | zero => exact Nat.le_refl _
  | succ n ih => exact Nat.add_le_add ih (geomTerm_mono_prob n p q hpq)

theorem geomSum_lower_bound (n p : Nat) (hn : 1 ≤ n) : bpScale ≤ geomSum n p := by
  simpa [geomSum_one] using geomSum_mono_batch 1 n p hn

theorem geomSum_upper_bound (n p : Nat) (hp : p ≤ bpScale) : geomSum n p ≤ n * bpScale := by
  induction n with
  | zero => simp [geomSum]
  | succ n ih => simp only [geomSum, Nat.succ_mul]; exact Nat.add_le_add ih (geomTerm_le_scale n p hp)

theorem geomSum_le_linear (n p : Nat) (hn : 1 ≤ n) (hp : p ≤ bpScale) :
    geomSum n p ≤ bpScale + (n - 1) * p := by
  induction n with
  | zero => omega
  | succ m ih =>
    cases m with
    | zero => simp [geomSum, geomTerm]
    | succ k =>
      have hprev := ih (by omega)
      have hterm := geomTerm_succ_le_prob k p hp
      rw [geomSum_succ]
      have hmul : (k + 1) * p = k * p + p := Nat.succ_mul k p
      have h1 : k + 1 + 1 - 1 = k + 1 := by omega
      have h2 : k + 1 - 1 = k := by omega
      rw [h1]; rw [h2] at hprev; omega

theorem geomSum_zero_prob (n : Nat) (hn : 1 ≤ n) : geomSum n 0 = bpScale := by
  induction n with
  | zero => omega
  | succ m ih =>
    cases m with
    | zero => simp [geomSum, geomTerm]
    | succ k => rw [geomSum_succ, ih (by omega), geomTerm_zero_prob_succ, Nat.add_zero]

theorem geomSum_full_prob (n : Nat) : geomSum n bpScale = n * bpScale := by
  induction n with
  | zero => simp [geomSum]
  | succ n ih => simp only [geomSum, ih, geomTerm_full_prob, Nat.succ_mul]

theorem geomSum_concave_marginal (k p : Nat) (hp : p ≤ bpScale) :
    geomSum (k + 2) p - geomSum (k + 1) p ≤ geomSum (k + 1) p - geomSum k p := by
  simp only [geomSum]; have := geomTerm_antitone_step k p hp; omega

theorem geomExpectedBp_unit (pBp : Nat) : geomExpectedBp 1 pBp = bpScale := by simp [geomExpectedBp]
theorem geomExpectedBp_zero_batch (pBp : Nat) : geomExpectedBp 0 pBp = bpScale := by simp [geomExpectedBp]

theorem geomExpectedBp_zero_prob (b : Nat) : geomExpectedBp b 0 = bpScale := by
  unfold geomExpectedBp; rw [show clampNat 0 0 bpScale = 0 by decide]
  split; · rfl
  · exact geomSum_zero_prob b (by omega)

theorem geomExpectedBp_full_prob (b : Nat) (hb : 1 ≤ b) :
    geomExpectedBp b bpScale = b * bpScale := by
  unfold geomExpectedBp; rw [show clampNat bpScale 0 bpScale = bpScale by decide]
  split
  · have hb1 : b = 1 := by omega
    subst hb1; simp
  · exact geomSum_full_prob b
theorem geomExpectedBp_ge_scale (b pBp : Nat) : bpScale ≤ geomExpectedBp b pBp := by
  unfold geomExpectedBp; split; · exact Nat.le_refl _
  · exact geomSum_lower_bound b _ (by omega)
theorem geomExpectedBp_le_linear (b pBp : Nat) :
    geomExpectedBp b pBp ≤ linearUpperBp b pBp := by
  unfold geomExpectedBp linearUpperBp; split; · exact Nat.le_refl _
  · exact geomSum_le_linear b _ (by omega) (clampNat_le_hi pBp 0 bpScale (by decide))
theorem geomExpectedBp_le_batch_scale (b pBp : Nat) (hb : 1 ≤ b) :
    geomExpectedBp b pBp ≤ b * bpScale := by
  unfold geomExpectedBp; split
  · have hb1 : b = 1 := by omega
    subst hb1; simp
  · exact geomSum_upper_bound b _ (clampNat_le_hi pBp 0 bpScale (by decide))

theorem geomExpectedBp_mono_batch (a b pBp : Nat) (hab : a ≤ b) :
    geomExpectedBp a pBp ≤ geomExpectedBp b pBp := by
  unfold geomExpectedBp
  split; · split; · exact Nat.le_refl _
           · exact geomSum_lower_bound b _ (by omega)
  · split; · omega
    · exact geomSum_mono_batch a b _ hab

theorem geomExpectedBp_mono_prob (b p q : Nat) (hpq : p ≤ q) :
    geomExpectedBp b p ≤ geomExpectedBp b q := by
  unfold geomExpectedBp; split; · exact Nat.le_refl _
  · exact geomSum_mono_prob b _ _ (clampNat_mono p q 0 bpScale (by decide) hpq)

theorem geomExpectedBp_two (p : Nat) (hp : p ≤ bpScale) : geomExpectedBp 2 p = bpScale + p := by
  unfold geomExpectedBp; rw [clampNat_eq_self p 0 bpScale (Nat.zero_le p) hp]
  simp only [show ¬(2 ≤ 1) by omega, ↓reduceIte, geomSum, geomTerm]
  rw [Nat.mul_div_cancel_left p (by decide : 0 < bpScale)]; omega

theorem geomExpectedBp_strict_lt_linear_three (p : Nat) (hlo : 1 ≤ p) (hhi : p < bpScale) :
    geomExpectedBp 3 p < linearUpperBp 3 p := by
  unfold geomExpectedBp linearUpperBp
  rw [clampNat_eq_self p 0 bpScale (Nat.zero_le p) (Nat.le_of_lt hhi)]
  simp only [show ¬(3 ≤ 1) by omega, ↓reduceIte, geomSum, geomTerm]
  rw [Nat.mul_div_cancel_left p (by decide : 0 < bpScale)]
  have hlt : (p * p) / bpScale < p := by
    apply Nat.div_lt_of_lt_mul
    have hmul := Nat.mul_lt_mul_of_pos_left hhi (by omega : 0 < p)
    rw [Nat.mul_comm p bpScale] at hmul; exact hmul
  omega

-- Censoring-Aware Geometric Survival Estimator & Bounded EWMA
def observeSurvivalCore (a d : Nat) : Nat :=
  if a < d then (a * bpScale) / (a + 1) else bpScale
def observeSurvivalBp (acc draft : Nat) : Nat :=
  let d := if draft < 1 then 1 else draft
  observeSurvivalCore (clampNat acc 0 d) d
def ewmaBlend (oldVal sampleVal lo hi : Nat) : Nat :=
  let s := clampNat sampleVal lo hi
  clampNat ((oldVal * 3 + s) / 4) lo hi

theorem observeSurvivalCore_le_scale (a d : Nat) : observeSurvivalCore a d ≤ bpScale := by
  unfold observeSurvivalCore; split
  · have h := Nat.div_le_div_right (c := a + 1) (Nat.mul_le_mul_right bpScale (by omega : a ≤ a + 1))
    rw [Nat.mul_div_cancel_left bpScale (by omega)] at h; exact h
  · exact Nat.le_refl _
theorem observeSurvivalBp_le_scale (acc draft : Nat) : observeSurvivalBp acc draft ≤ bpScale :=
  observeSurvivalCore_le_scale _ _
theorem observeSurvivalBp_zero_acc (draft : Nat) : observeSurvivalBp 0 draft = 0 := by
  unfold observeSurvivalBp observeSurvivalCore; dsimp only
  have hd : 0 < (if draft < 1 then 1 else draft) := by split <;> omega
  rw [clampNat_eq_self 0 0 _ (Nat.le_refl 0) (by omega)]
  simp only [hd, ↓reduceIte]; simp
theorem observeSurvivalBp_uncensored_lt_scale (acc draft : Nat) (h : acc < draft) :
    observeSurvivalBp acc draft < bpScale := by
  unfold observeSurvivalBp observeSurvivalCore; dsimp only
  have hd : (if draft < 1 then 1 else draft) = draft := by split <;> omega
  simp only [hd, clampNat_eq_self acc 0 draft (Nat.zero_le acc) (Nat.le_of_lt h), h, ↓reduceIte]
  apply Nat.div_lt_of_lt_mul; rw [Nat.succ_mul]
  have hbp : 0 < bpScale := by decide
  omega
theorem observeSurvivalBp_censored_eq_scale (draft : Nat) (hd : 1 ≤ draft) :
    observeSurvivalBp draft draft = bpScale := by
  unfold observeSurvivalBp observeSurvivalCore; dsimp only
  have hdf : (if draft < 1 then 1 else draft) = draft := by split <;> omega
  simp only [hdf, clampNat_eq_self draft 0 draft (Nat.zero_le draft) (Nat.le_refl draft),
             Nat.lt_irrefl draft, ↓reduceIte]

theorem observeSurvivalBp_uncensored_tail_invariant (acc dOne dTwo : Nat)
    (hOne : acc < dOne) (hTwo : acc < dTwo) :
    observeSurvivalBp acc dOne = observeSurvivalBp acc dTwo := by
  unfold observeSurvivalBp observeSurvivalCore; dsimp only
  have h1 : (if dOne < 1 then 1 else dOne) = dOne := by split <;> omega
  have h2 : (if dTwo < 1 then 1 else dTwo) = dTwo := by split <;> omega
  simp only [h1, h2, clampNat_eq_self acc 0 dOne (Nat.zero_le acc) (Nat.le_of_lt hOne),
             clampNat_eq_self acc 0 dTwo (Nat.zero_le acc) (Nat.le_of_lt hTwo),
             hOne, hTwo, ↓reduceIte]

theorem observeSurvivalBp_censored_ge_uncensored (acc draft : Nat) (h : acc < draft) :
    observeSurvivalBp acc draft ≤ observeSurvivalBp draft draft := by
  rw [observeSurvivalBp_censored_eq_scale draft (by omega)]
  exact observeSurvivalBp_le_scale acc draft

theorem observeSurvivalBp_overflow_clamped (acc draft : Nat) (h : draft ≤ acc) (hd : 1 ≤ draft) :
    observeSurvivalBp acc draft = observeSurvivalBp draft draft := by
  unfold observeSurvivalBp; dsimp only
  have hdf : (if draft < 1 then 1 else draft) = draft := by split <;> omega
  have hc1 : clampNat acc 0 draft = draft := by
    unfold clampNat; split <;> first | omega | (split <;> omega)
  have hc2 := clampNat_eq_self draft 0 draft (Nat.zero_le draft) (Nat.le_refl draft)
  simp only [hdf, hc1, hc2]

theorem observeSurvivalBp_unit_miss : observeSurvivalBp 0 1 = 0 := by decide
theorem observeSurvivalBp_unit_hit : observeSurvivalBp 1 1 = bpScale := by decide
theorem observeSurvivalBp_seven_hit : observeSurvivalBp 7 7 = bpScale := by decide
theorem observeSurvivalBp_fifteen_hit : observeSurvivalBp 15 15 = bpScale := by decide
theorem ewmaBlend_climbs_on_full_accept (old : Nat) (h : old ≤ bpScale) :
    old ≤ ewmaBlend old bpScale 0 bpScale := by
  unfold ewmaBlend; dsimp only
  rw [show clampNat bpScale 0 bpScale = bpScale by decide]
  rw [clampNat_eq_self _ 0 bpScale (by omega) (by omega)]
  omega

theorem ewmaBlend_lower (o s lo hi : Nat) (h : lo ≤ hi) : lo ≤ ewmaBlend o s lo hi :=
  clampNat_ge_lo _ lo hi h
theorem ewmaBlend_upper (o s lo hi : Nat) (h : lo ≤ hi) : ewmaBlend o s lo hi ≤ hi :=
  clampNat_le_hi _ lo hi h
theorem ewmaBlend_idempotent (v lo hi : Nat) (hlo : lo ≤ v) (hhi : v ≤ hi) :
    ewmaBlend v v lo hi = v := by
  unfold ewmaBlend; dsimp only
  rw [clampNat_eq_self v lo hi hlo hhi, show (v * 3 + v) / 4 = v by omega]
  exact clampNat_eq_self v lo hi hlo hhi
theorem ewmaBlend_mono_old (a b s lo hi : Nat) (h : lo ≤ hi) (hab : a ≤ b) :
    ewmaBlend a s lo hi ≤ ewmaBlend b s lo hi :=
  clampNat_mono _ _ lo hi h (Nat.div_le_div_right (by omega))
theorem ewmaBlend_mono_sample (o a b lo hi : Nat) (h : lo ≤ hi) (hab : a ≤ b) :
    ewmaBlend o a lo hi ≤ ewmaBlend o b lo hi := by
  unfold ewmaBlend; dsimp only
  have hc := clampNat_mono a b lo hi h hab
  exact clampNat_mono _ _ lo hi h (Nat.div_le_div_right (by omega))

-- Epistemic Structural Draft-Confidence Fusion
def matchDepthConfidenceBp (depth : Nat) (treeMode : Bool) : Nat :=
  if treeMode then
    if depth = 0 then 5500 else if depth = 1 then 6500
    else if depth = 2 then 7600 else if depth = 3 then 8400 else 8900
  else
    if depth = 0 then 0 else if depth = 1 then 4500
    else if depth = 2 then 6800 else if depth = 3 then 8000
    else if depth = 4 then 8800 else if depth = 5 then 9300 else 9700
def fuseSurvivalConfidenceBp (postBp confBp : Nat) : Nat :=
  let p := clampNat postBp 0 bpScale
  let c := clampNat confBp 0 bpScale
  let blend := (p + c) / 2
  if c < blend then c else blend
theorem matchDepthConfidenceBp_le_scale (d : Nat) (tm : Bool) :
    matchDepthConfidenceBp d tm ≤ bpScale := by
  unfold matchDepthConfidenceBp bpScale
  cases tm <;> simp <;> repeat (split <;> try omega)
theorem matchDepthConfidenceBp_linear_zero : matchDepthConfidenceBp 0 false = 0 := by decide
theorem matchDepthConfidenceBp_tree_zero_pos : 0 < matchDepthConfidenceBp 0 true := by decide
theorem matchDepthConfidenceBp_shallow_linear_lt_deep :
    matchDepthConfidenceBp 2 false < matchDepthConfidenceBp 5 false := by decide
theorem matchDepthConfidenceBp_linear_mono (a b : Nat) (hab : a ≤ b) :
    matchDepthConfidenceBp a false ≤ matchDepthConfidenceBp b false := by
  unfold matchDepthConfidenceBp; simp only [Bool.false_eq_true, ↓reduceIte]
  repeat (split <;> try omega)
theorem matchDepthConfidenceBp_tree_mono (a b : Nat) (hab : a ≤ b) :
    matchDepthConfidenceBp a true ≤ matchDepthConfidenceBp b true := by
  unfold matchDepthConfidenceBp; simp only [↓reduceIte]
  repeat (split <;> try omega)
theorem fuseSurvivalConfidenceBp_le_scale (p c : Nat) :
    fuseSurvivalConfidenceBp p c ≤ bpScale := by
  unfold fuseSurvivalConfidenceBp; dsimp only
  have hp := clampNat_le_hi p 0 bpScale (by decide)
  have hc := clampNat_le_hi c 0 bpScale (by decide)
  split <;> omega
theorem fuseSurvivalConfidenceBp_le_conf (p c : Nat) :
    fuseSurvivalConfidenceBp p c ≤ clampNat c 0 bpScale := by
  unfold fuseSurvivalConfidenceBp; dsimp only; split <;> omega
theorem fuseSurvivalConfidenceBp_zero_conf (p : Nat) : fuseSurvivalConfidenceBp p 0 = 0 := by
  unfold fuseSurvivalConfidenceBp; dsimp only
  rw [show clampNat 0 0 bpScale = 0 by decide]; split <;> omega
theorem fuseSurvivalConfidenceBp_full_both :
    fuseSurvivalConfidenceBp bpScale bpScale = bpScale := by decide
theorem fuseSurvivalConfidenceBp_idempotent (v : Nat) (hv : v ≤ bpScale) :
    fuseSurvivalConfidenceBp v v = v := by
  unfold fuseSurvivalConfidenceBp; dsimp only
  rw [clampNat_eq_self v 0 bpScale (Nat.zero_le v) hv]; split <;> omega
theorem fuseSurvivalConfidenceBp_mono_post (pOne pTwo c : Nat) (hp : pOne ≤ pTwo) :
    fuseSurvivalConfidenceBp pOne c ≤ fuseSurvivalConfidenceBp pTwo c := by
  unfold fuseSurvivalConfidenceBp; dsimp only
  have := clampNat_mono pOne pTwo 0 bpScale (by decide) hp; split <;> split <;> omega
theorem fuseSurvivalConfidenceBp_mono_conf (p cOne cTwo : Nat) (hc : cOne ≤ cTwo) :
    fuseSurvivalConfidenceBp p cOne ≤ fuseSurvivalConfidenceBp p cTwo := by
  unfold fuseSurvivalConfidenceBp; dsimp only
  have := clampNat_mono cOne cTwo 0 bpScale (by decide) hc; split <;> split <;> omega
theorem fuseSurvivalConfidenceBp_caps_shallow_linear (postBp : Nat) :
    fuseSurvivalConfidenceBp postBp (matchDepthConfidenceBp 2 false) ≤ 6800 := by
  have h := fuseSurvivalConfidenceBp_le_conf postBp (matchDepthConfidenceBp 2 false)
  have hc : clampNat (matchDepthConfidenceBp 2 false) 0 bpScale = 6800 := by decide
  omega

-- Canonical Geometric Optimal-Stopping Batch Selector
def isCanonicalBatch (b : Nat) : Bool :=
  b == 1 || b == 2 || b == 4 || b == 8 || b == 16 || b == 32
def floorCanonicalBatch (cap : Nat) : Nat :=
  if cap ≥ 32 then 32 else if cap ≥ 16 then 16 else if cap ≥ 8 then 8
  else if cap ≥ 4 then 4 else if cap ≥ 2 then 2 else 1

structure LatTable where
  lOne : Nat
  lTwo : Nat
  lFour : Nat
  lEight : Nat
  lSixteen : Nat
  lThirtyTwo : Nat
  hPosOne : 0 < lOne
  hPosTwo : 0 < lTwo
  hPosFour : 0 < lFour
  hPosEight : 0 < lEight
  hPosSixteen : 0 < lSixteen
  hPosThirtyTwo : 0 < lThirtyTwo

def latAt (t : LatTable) (b : Nat) : Nat :=
  if b ≤ 1 then t.lOne else if b ≤ 2 then t.lTwo else if b ≤ 4 then t.lFour
  else if b ≤ 8 then t.lEight else if b ≤ 16 then t.lSixteen else t.lThirtyTwo

def geomYieldBeats (candB refB effP latCand latRef : Nat) : Bool :=
  decide (geomExpectedBp candB effP * latRef > geomExpectedBp refB effP * latCand)

def pickBetterGeom (t : LatTable) (effP bestB candB cap : Nat) : Nat :=
  if candB ≤ cap && geomYieldBeats candB bestB effP (latAt t candB) (latAt t bestB) then
    candB else bestB

def selectGeometricBatch (t : LatTable) (effP cap : Nat) : Nat :=
  if effP = 0 || cap ≤ 1 then 1
  else
    let bTwo := pickBetterGeom t effP 1 2 cap
    let bFour := pickBetterGeom t effP bTwo 4 cap
    let bEight := pickBetterGeom t effP bFour 8 cap
    let bSixteen := pickBetterGeom t effP bEight 16 cap
    pickBetterGeom t effP bSixteen 32 cap

theorem latAt_pos (t : LatTable) (b : Nat) : 0 < latAt t b := by
  unfold latAt
  split; · exact t.hPosOne
  · split; · exact t.hPosTwo
    · split; · exact t.hPosFour
      · split; · exact t.hPosEight
        · split; · exact t.hPosSixteen
          · exact t.hPosThirtyTwo

theorem floorCanonicalBatch_canonical (cap : Nat) :
    isCanonicalBatch (floorCanonicalBatch cap) = true := by
  unfold floorCanonicalBatch; repeat (split <;> first | decide | skip)
theorem floorCanonicalBatch_pos (cap : Nat) : 1 ≤ floorCanonicalBatch cap := by
  unfold floorCanonicalBatch; repeat (split <;> try omega)
theorem floorCanonicalBatch_le (cap : Nat) (h : 1 ≤ cap) : floorCanonicalBatch cap ≤ cap := by
  unfold floorCanonicalBatch; repeat (split <;> try omega)
theorem floorCanonicalBatch_idempotent (cap : Nat) :
    floorCanonicalBatch (floorCanonicalBatch cap) = floorCanonicalBatch cap := by
  by_cases h1 : cap ≥ 32 <;> by_cases h2 : cap ≥ 16 <;> by_cases h3 : cap ≥ 8 <;>
    by_cases h4 : cap ≥ 4 <;> by_cases h5 : cap ≥ 2 <;>
    simp [floorCanonicalBatch, h1, h2, h3, h4, h5]
theorem geomYieldBeats_irrefl (b p l : Nat) : geomYieldBeats b b p l l = false := by
  simp [geomYieldBeats]
theorem geomYieldBeats_asymm (a b p la lb : Nat) (h : geomYieldBeats a b p la lb = true) :
    geomYieldBeats b a p lb la = false := by
  unfold geomYieldBeats at h ⊢
  simp only [decide_eq_true_eq] at h; simp only [decide_eq_false_iff_not]; omega
theorem geomYieldBeats_zero_prob_false (candB refB latCand latRef : Nat) (hmon : latRef ≤ latCand) :
    geomYieldBeats candB refB 0 latCand latRef = false := by
  unfold geomYieldBeats; rw [geomExpectedBp_zero_prob, geomExpectedBp_zero_prob]
  simp only [decide_eq_false_iff_not]; have := Nat.mul_le_mul_left bpScale hmon; omega
theorem pickBetterGeom_preserves_canonical (t : LatTable) (effP bestB candB cap : Nat)
    (hb : isCanonicalBatch bestB = true) (hc : isCanonicalBatch candB = true) :
    isCanonicalBatch (pickBetterGeom t effP bestB candB cap) = true := by
  unfold pickBetterGeom; split <;> assumption
theorem pickBetterGeom_preserves_le_cap (t : LatTable) (effP bestB candB cap : Nat)
    (hb : bestB ≤ cap) : pickBetterGeom t effP bestB candB cap ≤ cap := by
  unfold pickBetterGeom; split
  · rename_i h; simp only [Bool.and_eq_true, decide_eq_true_eq] at h; exact h.1
  · exact hb
theorem pickBetterGeom_preserves_pos (t : LatTable) (effP bestB candB cap : Nat)
    (hb : 1 ≤ bestB) (hc : 1 ≤ candB) : 1 ≤ pickBetterGeom t effP bestB candB cap := by
  unfold pickBetterGeom; split <;> assumption
theorem pickBetterGeom_yield_ge_best (t : LatTable) (effP bestB candB cap : Nat) :
    geomExpectedBp (pickBetterGeom t effP bestB candB cap) effP * latAt t bestB ≥
    geomExpectedBp bestB effP * latAt t (pickBetterGeom t effP bestB candB cap) := by
  unfold pickBetterGeom; split
  · rename_i h; simp only [Bool.and_eq_true, geomYieldBeats, decide_eq_true_eq] at h
    exact Nat.le_of_lt h.2
  · exact Nat.le_refl _
theorem selectGeometricBatch_canonical (t : LatTable) (effP cap : Nat) :
    isCanonicalBatch (selectGeometricBatch t effP cap) = true := by
  unfold selectGeometricBatch; split; · decide
  · apply pickBetterGeom_preserves_canonical; apply pickBetterGeom_preserves_canonical
    apply pickBetterGeom_preserves_canonical; apply pickBetterGeom_preserves_canonical
    apply pickBetterGeom_preserves_canonical; all_goals decide
theorem selectGeometricBatch_pos (t : LatTable) (effP cap : Nat) :
    1 ≤ selectGeometricBatch t effP cap := by
  unfold selectGeometricBatch; split; · omega
  · apply pickBetterGeom_preserves_pos; apply pickBetterGeom_preserves_pos
    apply pickBetterGeom_preserves_pos; apply pickBetterGeom_preserves_pos
    apply pickBetterGeom_preserves_pos; all_goals omega
theorem selectGeometricBatch_le_cap (t : LatTable) (effP cap : Nat) (hcap : 1 ≤ cap) :
    selectGeometricBatch t effP cap ≤ cap := by
  unfold selectGeometricBatch; split; · exact hcap
  · apply pickBetterGeom_preserves_le_cap; apply pickBetterGeom_preserves_le_cap
    apply pickBetterGeom_preserves_le_cap; apply pickBetterGeom_preserves_le_cap
    apply pickBetterGeom_preserves_le_cap; exact hcap
theorem selectGeometricBatch_unit_cap (t : LatTable) (effP : Nat) :
    selectGeometricBatch t effP 1 = 1 := by
  have := selectGeometricBatch_pos t effP 1
  have := selectGeometricBatch_le_cap t effP 1 (by omega); omega
theorem selectGeometricBatch_zero_prob (t : LatTable) (cap : Nat) :
    selectGeometricBatch t 0 cap = 1 := by simp [selectGeometricBatch]

def appleSiliconLatTable : LatTable :=
  ⟨17500, 22000, 31500, 43000, 63000, 115000,
   by decide, by decide, by decide, by decide, by decide, by decide⟩

theorem shallowMatchStopsOvershoot :
    selectGeometricBatch appleSiliconLatTable (matchDepthConfidenceBp 2 false) 32 ≤ 8 := by decide
theorem deepMatchUnlocksWideAmx :
    selectGeometricBatch appleSiliconLatTable (matchDepthConfidenceBp 6 false) 32 ≥ 16 := by decide
theorem mediumMatchSelectsOptimalEight :
    selectGeometricBatch appleSiliconLatTable 8500 32 = 8 := by decide

-- =========================================================================
-- Cost-Optimal Prefill Partition DP & Cliff Elimination
-- =========================================================================

def prefillChunkCostUs (c : Nat) : Nat :=
  if c = 0 then 0 else if c ≤ 1 then 17500 else if c ≤ 2 then 22000
  else if c ≤ 4 then 26500 else if c ≤ 8 then 37500
  else if c ≤ 16 then 54500 else if c ≤ 32 then 102000 else 175000

def optimalRemainderChunks (r : Nat) : List Nat :=
  if r = 0 then [] else if r ≤ 32 then [r]
  else if prefillChunkCostUs 32 + prefillChunkCostUs (r - 32) < prefillChunkCostUs r then
    [32, r - 32] else [r]

def listSum : List Nat → Nat
  | [] => 0
  | x :: xs => x + listSum xs

def listPrefillCost : List Nat → Nat
  | [] => 0
  | x :: xs => prefillChunkCostUs x + listPrefillCost xs

def optimalPrefillChunks (total : Nat) : List Nat :=
  List.replicate (total / maxPrefillChunk) maxPrefillChunk ++
    optimalRemainderChunks (total % maxPrefillChunk)

def greedyPrefillChunks (total : Nat) : List Nat :=
  let rem := total % maxPrefillChunk
  List.replicate (total / maxPrefillChunk) maxPrefillChunk ++
    (if rem = 0 then [] else [rem])

theorem prefillChunkCostUs_zero : prefillChunkCostUs 0 = 0 := by decide

theorem prefillChunkCostUs_pos (c : Nat) (hc : 1 ≤ c) : 0 < prefillChunkCostUs c := by
  unfold prefillChunkCostUs; repeat (split <;> try omega)

theorem prefillChunkCostUs_mono (a b : Nat) (hab : a ≤ b) :
    prefillChunkCostUs a ≤ prefillChunkCostUs b := by
  unfold prefillChunkCostUs; repeat (split <;> try omega)

theorem listSum_append (xs ys : List Nat) : listSum (xs ++ ys) = listSum xs + listSum ys := by
  induction xs with
  | nil => simp [listSum]
  | cons x xs ih => simp [listSum, ih]; omega

theorem listSum_replicate (n c : Nat) : listSum (List.replicate n c) = n * c := by
  induction n with
  | zero => simp [listSum]
  | succ n ih => simp only [List.replicate_succ, listSum, ih, Nat.succ_mul]; omega

theorem listPrefillCost_append (xs ys : List Nat) :
    listPrefillCost (xs ++ ys) = listPrefillCost xs + listPrefillCost ys := by
  induction xs with
  | nil => simp [listPrefillCost]
  | cons x xs ih => simp [listPrefillCost, ih]; omega

theorem optimalRemainderChunks_sum (r : Nat) : listSum (optimalRemainderChunks r) = r := by
  unfold optimalRemainderChunks
  split; · rename_i h; simp [listSum, h]
  · split; · simp [listSum]
    · split; · simp [listSum]; omega
      · simp [listSum]

theorem optimalRemainderChunks_le_single (r : Nat) :
    listPrefillCost (optimalRemainderChunks r) ≤ prefillChunkCostUs r := by
  unfold optimalRemainderChunks
  split; · rename_i h; simp [listPrefillCost, h, prefillChunkCostUs]
  · split; · simp [listPrefillCost]
    · split; · rename_i hlt; simp [listPrefillCost]; omega
      · simp [listPrefillCost]

theorem optimalRemainderChunks_bounded (r c : Nat) (hr : r ≤ maxPrefillChunk)
    (hmem : c ∈ optimalRemainderChunks r) : 1 ≤ c ∧ c ≤ maxPrefillChunk := by
  unfold optimalRemainderChunks maxPrefillChunk at *
  split at hmem; · simp at hmem
  · split at hmem; · simp at hmem; subst hmem; omega
    · split at hmem; · simp at hmem; rcases hmem with rfl | rfl <;> omega
      · simp at hmem; subst hmem; omega

theorem optimalPrefillChunks_conserves_tokens (total : Nat) :
    listSum (optimalPrefillChunks total) = total := by
  unfold optimalPrefillChunks
  rw [listSum_append, listSum_replicate, optimalRemainderChunks_sum]
  have hdiv := Nat.div_add_mod total maxPrefillChunk
  rw [Nat.mul_comm] at hdiv; exact hdiv

theorem optimalPrefillChunks_bounded (total c : Nat)
    (hmem : c ∈ optimalPrefillChunks total) : 1 ≤ c ∧ c ≤ maxPrefillChunk := by
  unfold optimalPrefillChunks at hmem; rw [List.mem_append] at hmem
  rcases hmem with hrep | hrem
  · rw [List.mem_replicate] at hrep; rw [hrep.2]; decide
  · exact optimalRemainderChunks_bounded _ c (Nat.le_of_lt (Nat.mod_lt total (by decide))) hrem

theorem optimalPrefillChunks_dominates_greedy (total : Nat) :
    listPrefillCost (optimalPrefillChunks total) ≤
    listPrefillCost (greedyPrefillChunks total) := by
  unfold optimalPrefillChunks greedyPrefillChunks; dsimp only
  rw [listPrefillCost_append, listPrefillCost_append]
  apply Nat.add_le_add_left
  split; · rename_i h; simp [optimalRemainderChunks, h, listPrefillCost]
  · simp only [listPrefillCost, Nat.add_zero]
    exact optimalRemainderChunks_le_single (total % maxPrefillChunk)

theorem optimalPrefillCliffMidStrictlyBeatsGreedy :
    listPrefillCost (optimalPrefillChunks 44) < listPrefillCost (greedyPrefillChunks 44) := by decide
theorem optimalPrefillCliffLowStrictlyBeatsGreedy :
    listPrefillCost (optimalPrefillChunks 36) < listPrefillCost (greedyPrefillChunks 36) := by decide
theorem optimalPrefillCliffHighKeepsSingleWave : optimalRemainderChunks 56 = [56] := by decide
theorem optimalPrefillCliffMidSplitsThirtyTwoTwelve : optimalRemainderChunks 44 = [32, 12] := by decide

-- =========================================================================
-- Compile-Only Dyadic Prewarm Latch, Policy Fencing & Exact-Once Close
-- =========================================================================

structure PrewarmState where
  closed : Bool
  closeCount : Nat
  policyRev : Nat
  prewarmRev : Nat
  prewarmCount : Nat
  prewarmGpuWaves : Nat
  postCloseRejected : Nat

def initPrewarmState : PrewarmState := ⟨false, 0, 1, 0, 0, 0, 0⟩

def prewarmStrongInv (s : PrewarmState) : Prop :=
  1 ≤ s.policyRev ∧ s.prewarmRev ≤ s.policyRev ∧ s.prewarmCount ≤ s.prewarmRev ∧
  s.prewarmGpuWaves = 0 ∧ (if s.closed then s.closeCount = 1 else s.closeCount = 0)

def applyPrewarm (s : PrewarmState) : PrewarmState :=
  if s.closed then { s with postCloseRejected := s.postCloseRejected + 1 }
  else if s.prewarmRev = s.policyRev then s
  else { s with prewarmRev := s.policyRev, prewarmCount := s.prewarmCount + 1 }

def bumpPolicyRev (s : PrewarmState) : PrewarmState :=
  if s.closed then s else { s with policyRev := s.policyRev + 1 }

def applyClose (s : PrewarmState) : PrewarmState :=
  if s.closed then s else { s with closed := true, closeCount := s.closeCount + 1 }

theorem initPrewarmState_strong : prewarmStrongInv initPrewarmState := by
  simp [prewarmStrongInv, initPrewarmState]

theorem prewarmStrongInv_count_le_policy (s : PrewarmState) (h : prewarmStrongInv s) :
    s.prewarmCount ≤ s.policyRev := Nat.le_trans h.2.2.1 h.2.1

theorem applyPrewarm_zero_gpu_waves (s : PrewarmState) (h : s.prewarmGpuWaves = 0) :
    (applyPrewarm s).prewarmGpuWaves = 0 := by
  unfold applyPrewarm; split <;> first | exact h | (split <;> exact h)

theorem applyPrewarm_idempotent_same_rev (s : PrewarmState) (hopen : s.closed = false) :
    applyPrewarm (applyPrewarm s) = applyPrewarm s := by
  unfold applyPrewarm; simp only [hopen, Bool.false_eq_true, ↓reduceIte]
  split; · simp [hopen]
  · simp

theorem applyPrewarm_fail_closed (s : PrewarmState) (hclosed : s.closed = true) :
    (applyPrewarm s).prewarmCount = s.prewarmCount ∧
    (applyPrewarm s).prewarmRev = s.prewarmRev ∧
    (applyPrewarm s).postCloseRejected = s.postCloseRejected + 1 := by
  simp [applyPrewarm, hclosed]

theorem applyPrewarm_sets_rev_when_open (s : PrewarmState) (hopen : s.closed = false) :
    (applyPrewarm s).prewarmRev = s.policyRev := by
  unfold applyPrewarm; simp only [hopen, Bool.false_eq_true, ↓reduceIte]
  split; · assumption
  · rfl

theorem applyPrewarm_preserves_strong (s : PrewarmState) (h : prewarmStrongInv s) :
    prewarmStrongInv (applyPrewarm s) := by
  rcases h with ⟨hpol, hrev, hcnt, hgpu, hcl⟩
  by_cases hc : s.closed = true
  · simp [applyPrewarm, prewarmStrongInv, hc] at hcl ⊢; exact ⟨hpol, hrev, hcnt, hgpu, hcl⟩
  · have hcf : s.closed = false := by cases hx : s.closed <;> simp_all
    simp only [applyPrewarm, hcf, Bool.false_eq_true, ↓reduceIte]
    split
    · exact ⟨hpol, hrev, hcnt, hgpu, hcl⟩
    · rename_i hneq
      dsimp only [prewarmStrongInv]
      exact ⟨hpol, Nat.le_refl _, by omega, hgpu, by simp [hcf] at hcl ⊢; exact hcl⟩

theorem bumpPolicyRev_preserves_strong (s : PrewarmState) (h : prewarmStrongInv s) :
    prewarmStrongInv (bumpPolicyRev s) := by
  rcases h with ⟨hpol, hrev, hcnt, hgpu, hcl⟩
  by_cases hc : s.closed = true
  · simp [bumpPolicyRev, hc]; exact ⟨hpol, hrev, hcnt, hgpu, hcl⟩
  · have hcf : s.closed = false := by cases hx : s.closed <;> simp_all
    simp only [bumpPolicyRev, prewarmStrongInv, hcf, Bool.false_eq_true, ↓reduceIte] at hcl ⊢
    exact ⟨by omega, by omega, hcnt, hgpu, hcl⟩

theorem applyClose_preserves_strong (s : PrewarmState) (h : prewarmStrongInv s) :
    prewarmStrongInv (applyClose s) := by
  rcases h with ⟨hpol, hrev, hcnt, hgpu, hcl⟩
  by_cases hc : s.closed = true
  · simp [applyClose, hc]; exact ⟨hpol, hrev, hcnt, hgpu, hcl⟩
  · have hcf : s.closed = false := by cases hx : s.closed <;> simp_all
    simp only [applyClose, prewarmStrongInv, hcf, Bool.false_eq_true, ↓reduceIte] at hcl ⊢
    exact ⟨hpol, hrev, hcnt, hgpu, by omega⟩

theorem applyClose_idempotent (s : PrewarmState) : applyClose (applyClose s) = applyClose s := by
  cases hc : s.closed <;> simp [applyClose, hc]

theorem applyClose_sets_closed (s : PrewarmState) : (applyClose s).closed = true := by
  cases hc : s.closed <;> simp [applyClose, hc]

theorem applyClose_exact_once_count (s : PrewarmState) (h : prewarmStrongInv s) :
    (applyClose s).closeCount = 1 := by
  have hs := applyClose_preserves_strong s h
  have hc := applyClose_sets_closed s
  rcases hs with ⟨_, _, _, _, hcl⟩; simp [hc] at hcl; exact hcl

theorem applyPrewarm_after_bump_increments (s : PrewarmState)
    (hopen : s.closed = false) (hrev : s.prewarmRev = s.policyRev) :
    (applyPrewarm (bumpPolicyRev s)).prewarmCount = s.prewarmCount + 1 ∧
    (applyPrewarm (bumpPolicyRev s)).prewarmRev = s.policyRev + 1 := by
  unfold bumpPolicyRev applyPrewarm; simp only [hopen, Bool.false_eq_true, ↓reduceIte]
  have hneq : s.prewarmRev ≠ s.policyRev + 1 := by omega
  simp [hneq]

-- =========================================================================
-- Dual-Weight Compact-SRAM Occupancy & Multi-Step Trace Closure
-- =========================================================================

def tgsPerCore (coreSramBytes tileSramBytes : Nat) : Nat :=
  if tileSramBytes = 0 then 4 else max 1 (coreSramBytes / tileSramBytes)

def dualWeightOccupancyPenaltyBp (stagedWeights tileSramBytes coreSramBytes : Nat) : Nat :=
  if stagedWeights ≥ 2 && tileSramBytes > coreSramBytes / 4 then 12500 else bpScale

theorem tgsPerCore_pos (coreSram tileSram : Nat) : 1 ≤ tgsPerCore coreSram tileSram := by
  unfold tgsPerCore; split <;> omega

theorem tgsPerCore_antitone_sram (coreSram sOne sTwo : Nat)
    (hpos : 1 ≤ sOne) (hle : sOne ≤ sTwo) :
    tgsPerCore coreSram sTwo ≤ tgsPerCore coreSram sOne := by
  unfold tgsPerCore
  have h1 : sOne ≠ 0 := by omega
  have h2 : sTwo ≠ 0 := by omega
  simp only [h1, h2, ↓reduceIte]
  have hdiv : coreSram / sTwo ≤ coreSram / sOne := Nat.div_le_div_left hle (by omega)
  omega

theorem compactGluBeatsWideSramOccupancy : tgsPerCore 32768 5760 > tgsPerCore 32768 10880 := by decide
theorem dualWeightPenaltyFavorsCompactGlu :
    dualWeightOccupancyPenaltyBp 2 5760 32768 < dualWeightOccupancyPenaltyBp 2 10880 32768 := by decide
theorem dualWeightPenaltyNeutralForSingleWeight (tileSram coreSram : Nat) :
    dualWeightOccupancyPenaltyBp 1 tileSram coreSram = bpScale := by simp [dualWeightOccupancyPenaltyBp]
theorem dualWeightPenaltyLowerBound (sw ts cs : Nat) :
    bpScale ≤ dualWeightOccupancyPenaltyBp sw ts cs := by
  unfold dualWeightOccupancyPenaltyBp bpScale; split <;> omega
theorem dualWeightPenaltyUpperBound (sw ts cs : Nat) :
    dualWeightOccupancyPenaltyBp sw ts cs ≤ 12500 := by
  unfold dualWeightOccupancyPenaltyBp bpScale; split <;> omega

inductive PrewarmAction where
  | doPrewarm
  | doBumpPolicy
  | doClose

def stepPrewarm (s : PrewarmState) : PrewarmAction → PrewarmState
  | .doPrewarm => applyPrewarm s
  | .doBumpPolicy => bumpPolicyRev s
  | .doClose => applyClose s

def runPrewarmTrace (s : PrewarmState) : List PrewarmAction → PrewarmState
  | [] => s
  | a :: rest => runPrewarmTrace (stepPrewarm s a) rest

theorem stepPrewarm_preserves_strong (s : PrewarmState) (a : PrewarmAction)
    (h : prewarmStrongInv s) : prewarmStrongInv (stepPrewarm s a) := by
  cases a with
  | doPrewarm => exact applyPrewarm_preserves_strong s h
  | doBumpPolicy => exact bumpPolicyRev_preserves_strong s h
  | doClose => exact applyClose_preserves_strong s h

theorem runPrewarmTrace_preserves_strong (s : PrewarmState) (acts : List PrewarmAction)
    (h : prewarmStrongInv s) : prewarmStrongInv (runPrewarmTrace s acts) := by
  induction acts generalizing s with
  | nil => exact h
  | cons a rest ih => exact ih _ (stepPrewarm_preserves_strong s a h)

theorem runPrewarmTrace_from_init_zero_gpu_waves (acts : List PrewarmAction) :
    (runPrewarmTrace initPrewarmState acts).prewarmGpuWaves = 0 :=
  (runPrewarmTrace_preserves_strong initPrewarmState acts initPrewarmState_strong).2.2.2.1

theorem runPrewarmTrace_from_init_close_le_one (acts : List PrewarmAction) :
    (runPrewarmTrace initPrewarmState acts).closeCount ≤ 1 := by
  have h := (runPrewarmTrace_preserves_strong initPrewarmState acts initPrewarmState_strong).2.2.2.2
  split at h <;> omega

theorem runPrewarmTrace_from_init_prewarm_le_policy (acts : List PrewarmAction) :
    (runPrewarmTrace initPrewarmState acts).prewarmCount ≤
    (runPrewarmTrace initPrewarmState acts).policyRev :=
  prewarmStrongInv_count_le_policy _
    (runPrewarmTrace_preserves_strong initPrewarmState acts initPrewarmState_strong)

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  geometricWaveHorizonEntry
  proves: [optimalPrefillChunks_conserves_tokens, optimalPrefillChunks_dominates_greedy,
           applyPrewarm_zero_gpu_waves, applyPrewarm_fail_closed, applyClose_exact_once_count,
           runPrewarmTrace_from_init_zero_gpu_waves, runPrewarmTrace_from_init_close_le_one,
           runPrewarmTrace_from_init_prewarm_le_policy]

end Kontinuum.Decode.GeometricWaveHorizon
