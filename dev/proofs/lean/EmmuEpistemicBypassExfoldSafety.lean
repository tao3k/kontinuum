-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Lean 4 Mechanized Safety Proofs for REQ-EMMU-62..63:
--   Epistemic Shared-Only Bypass (K_eff = 0), Wave-Local Hot-Set ExFold-2
--   Cold-Tail Consolidation, Monotonic DRAM Reduction & Entropy-Adaptive OOPP-2.

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

namespace KontinuumEmmuEpistemicBypassExfold

def bpsScale : Nat := 10000
def maxFaninCap : Nat := 8

def bypassSelectK (isProt : Bool) (surp tau kMinProt kMinNorm kMax : Nat) : Nat :=
  if kMax == 0 then 0
  else
    let ep := min (if kMinProt == 0 then 1 else kMinProt) kMax
    let en := min (if kMinNorm == 0 then 1 else kMinNorm) kMax
    if isProt then ep
    else if tau > 0 && tau <= bpsScale && surp < tau then 0
    else en

def exfoldHotTailOk (src dst nExp srcCnt srcProt coldMax dstCnt minHot loss tau fanUsed maxFan : Nat) : Bool :=
  (nExp > 0) && (src < nExp) && (dst < nExp) && (src != dst) &&
  (tau > 0) && (tau <= bpsScale) && (loss < tau) &&
  (srcProt == 0) &&
  (coldMax > 0) && (srcCnt > 0) && (srcCnt <= coldMax) &&
  (minHot > coldMax) && (dstCnt >= minHot) &&
  (maxFan > 0) && (maxFan <= maxFaninCap) && (fanUsed < maxFan)

def dramReductionOk (folded raw nExp : Nat) : Bool :=
  (nExp > 0) && (raw <= nExp) && (folded <= raw)

def surprisalOctant (surp : Nat) : Nat :=
  (if surp >= 1250 then 1 else 0) +
  (if surp >= 2500 then 1 else 0) +
  (if surp >= 3750 then 1 else 0) +
  (if surp >= 5000 then 1 else 0) +
  (if surp >= 6250 then 1 else 0) +
  (if surp >= 7500 then 1 else 0) +
  (if surp >= 8750 then 1 else 0) +
  (if surp >= 10000 then 1 else 0)

def adaptiveSurvivalBps (surp minS maxS : Nat) : Nat :=
  let lo := min (max minS 1500) bpsScale
  let hi := max lo (min maxS bpsScale)
  lo + ((hi - lo) * surprisalOctant surp) / 8

-- Theorem 1: Protected Spine / Sink / Local-Tail tokens NEVER bypass to K=0 when kMax >= 1.
theorem protected_spine_never_bypasses (surp tau kMinProt kMinNorm kMax : Nat) (hk : kMax >= 1) :
    bypassSelectK true surp tau kMinProt kMinNorm kMax >= 1 := by
  unfold bypassSelectK
  have hne : (kMax == 0) = false := by
    cases kMax with
    | zero => omega
    | succ n => rfl
  simp [hne]
  split <;> omega

-- Theorem 2: Audit-0ULP mode (tau = 0) never bypasses any token when kMax >= 1.
theorem audit_zero_ulp_never_bypasses (isProt : Bool) (surp kMinProt kMinNorm kMax : Nat) (hk : kMax >= 1) :
    bypassSelectK isProt surp 0 kMinProt kMinNorm kMax >= 1 := by
  unfold bypassSelectK
  have hne : (kMax == 0) = false := by
    cases kMax with
    | zero => omega
    | succ n => rfl
  cases isProt <;> simp [hne] <;> split <;> omega

-- Theorem 3: Selected K never exceeds kMax.
theorem bypass_select_k_le_kmax (isProt : Bool) (surp tau kMinProt kMinNorm kMax : Nat) :
    bypassSelectK isProt surp tau kMinProt kMinNorm kMax <= kMax := by
  unfold bypassSelectK
  by_cases h0 : kMax == 0
  · simp [h0]
  · simp [h0]
    cases isProt
    · simp
      split
      · omega
      · omega
    · simp
      omega

-- Theorem 4: Non-protected low-surprisal token cleanly routes to Shared-Only K=0.
theorem low_surprisal_unprotected_bypasses (surp tau kMinProt kMinNorm kMax : Nat)
    (hk : kMax >= 1) (ht1 : tau > 0) (ht2 : tau <= bpsScale) (hs : surp < tau) :
    bypassSelectK false surp tau kMinProt kMinNorm kMax = 0 := by
  unfold bypassSelectK
  have hne : (kMax == 0) = false := by
    cases kMax with
    | zero => omega
    | succ n => rfl
  simp [hne, ht1, ht2, hs]

-- Theorem 5: ExFold-2 strictly forbids folding any expert touched by a Protected Spine token.
theorem exfold_forbids_protected_expert (src dst nExp srcCnt srcProt coldMax dstCnt minHot loss tau fanUsed maxFan : Nat)
    (hp : srcProt > 0) :
    exfoldHotTailOk src dst nExp srcCnt srcProt coldMax dstCnt minHot loss tau fanUsed maxFan = false := by
  unfold exfoldHotTailOk
  have h0 : (srcProt == 0) = false := by
    cases srcProt with
    | zero => omega
    | succ n => rfl
  simp [h0]

-- Theorem 6: ExFold-2 strictly forbids self-folding cycles (src == dst).
theorem exfold_forbids_self_cycle (e nExp srcCnt srcProt coldMax dstCnt minHot loss tau fanUsed maxFan : Nat) :
    exfoldHotTailOk e e nExp srcCnt srcProt coldMax dstCnt minHot loss tau fanUsed maxFan = false := by
  unfold exfoldHotTailOk
  simp

-- Theorem 7: Admitted ExFold-2 target is strictly hotter than source (dstCnt > srcCnt -> zero new cold loads).
theorem exfold_target_strictly_hotter (src dst nExp srcCnt srcProt coldMax dstCnt minHot loss tau fanUsed maxFan : Nat)
    (h : exfoldHotTailOk src dst nExp srcCnt srcProt coldMax dstCnt minHot loss tau fanUsed maxFan = true) :
    dstCnt > srcCnt ∧ fanUsed < maxFan ∧ maxFan <= maxFaninCap := by
  unfold exfoldHotTailOk at h
  simp only [Bool.and_eq_true, decide_eq_true_eq, bne_iff_ne] at h
  omega

-- Theorem 8: ExFold-2 strictly enforces Audit-0ULP (tau = 0 rejects all folds).
theorem exfold_audit_zero_ulp_rejects (src dst nExp srcCnt srcProt coldMax dstCnt minHot loss fanUsed maxFan : Nat) :
    exfoldHotTailOk src dst nExp srcCnt srcProt coldMax dstCnt minHot loss 0 fanUsed maxFan = false := by
  unfold exfoldHotTailOk
  simp

-- Theorem 9: Monotonic DRAM expert-fetch reduction implies folded <= raw <= nExp.
theorem dram_fetch_reduction_bounds (folded raw nExp : Nat) (h : dramReductionOk folded raw nExp = true) :
    folded <= raw ∧ raw <= nExp := by
  unfold dramReductionOk at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  omega

private theorem ind_le_one (x t : Nat) : (if x >= t then 1 else 0) <= 1 := by
  split <;> omega

private theorem ind_mono (a b t : Nat) (h : a <= b) :
    (if a >= t then 1 else 0) <= (if b >= t then 1 else 0) := by
  split <;> split <;> omega

-- Theorem 10: Entropy-adaptive OOPP-2 survival always respects hard floor (>= 1500) and ceiling (<= 10000).
theorem adaptive_survival_bounds (surp minS maxS : Nat) :
    adaptiveSurvivalBps surp minS maxS >= 1500 ∧ adaptiveSurvivalBps surp minS maxS <= bpsScale := by
  unfold adaptiveSurvivalBps bpsScale
  dsimp only
  have ho : surprisalOctant surp <= 8 := by
    unfold surprisalOctant
    have h1 := ind_le_one surp 1250; have h2 := ind_le_one surp 2500
    have h3 := ind_le_one surp 3750; have h4 := ind_le_one surp 5000
    have h5 := ind_le_one surp 6250; have h6 := ind_le_one surp 7500
    have h7 := ind_le_one surp 8750; have h8 := ind_le_one surp 10000
    omega
  have h1 : ((max (min (max minS 1500) 10000) (min maxS 10000) - min (max minS 1500) 10000) * surprisalOctant surp) / 8
      <= max (min (max minS 1500) 10000) (min maxS 10000) - min (max minS 1500) 10000 := by
    apply Nat.div_le_of_le_mul
    calc _ <= (max (min (max minS 1500) 10000) (min maxS 10000) - min (max minS 1500) 10000) * 8 :=
            Nat.mul_le_mul_left _ ho
      _ = 8 * (max (min (max minS 1500) 10000) (min maxS 10000) - min (max minS 1500) 10000) :=
            Nat.mul_comm _ _
  omega

-- Theorem 11: Entropy-adaptive OOPP-2 survival is monotonically non-decreasing in wave surprisal.
theorem adaptive_survival_monotone (s1 s2 minS maxS : Nat) (hle : s1 <= s2) :
    adaptiveSurvivalBps s1 minS maxS <= adaptiveSurvivalBps s2 minS maxS := by
  unfold adaptiveSurvivalBps bpsScale
  dsimp only
  have ho : surprisalOctant s1 <= surprisalOctant s2 := by
    unfold surprisalOctant
    have h1 := ind_mono s1 s2 1250 hle; have h2 := ind_mono s1 s2 2500 hle
    have h3 := ind_mono s1 s2 3750 hle; have h4 := ind_mono s1 s2 5000 hle
    have h5 := ind_mono s1 s2 6250 hle; have h6 := ind_mono s1 s2 7500 hle
    have h7 := ind_mono s1 s2 8750 hle; have h8 := ind_mono s1 s2 10000 hle
    omega
  have hmul : (max (min (max minS 1500) 10000) (min maxS 10000) - min (max minS 1500) 10000) * surprisalOctant s1
      <= (max (min (max minS 1500) 10000) (min maxS 10000) - min (max minS 1500) 10000) * surprisalOctant s2 :=
    Nat.mul_le_mul_left _ ho
  have hdiv := Nat.div_le_div_right (c := 8) hmul
  omega

/-! ## Constructive Refutation of Naive Unprotected Spine Folding & Fanin Overflow -/

/-- Exact Protected-Spine-immune, fanin-bounded, Audit-0ULP-safe ExFold admission gate
    matching `std/lease/moe-exfold-tripath.ss` (`classify-single-moe-route`). -/
def moeExfoldSpineAndFaninGate (p : Bool × Nat × Nat × Nat × Nat) : Bool :=
  let (isProtected, lossBps, tauBps, fanUsed, maxFan) := p
  (!isProtected) && (tauBps > 0) && (lossBps < tauBps) && (fanUsed < maxFan)

/-- Naive ExFold ignores Protected Spine `N`, `tauBps == 0` Audit-0ULP, and `maxFan` cap,
    folding whenever `lossBps < 10000`. -/
def naiveUnprotectedUncappedExfoldGate (p : Bool × Nat × Nat × Nat × Nat) : Bool :=
  let (_, lossBps, _, _, _) := p
  lossBps < 10000

/-- Constructive `AlgorithmicRefutation`: on a Protected Spine token with low loss `50`,
    naive ExFold illegally folds it (`true`) while real `route-moe-prefill-tripath` keeps
    it strictly cold (`false`), enforcing spine immunity, fanin caps, and Audit-0ULP. -/
theorem moe_exfold_naive_spine_fold_and_fanin_overflow_refuted :
    ¬ (∀ x, (moeExfoldSpineAndFaninGate x == naiveUnprotectedUncappedExfoldGate x) = true) :=
  LeanPoo.Verification.refuteOptimization_disproves
    [(true, 50, 150, 0, 2)]
    moeExfoldSpineAndFaninGate
    naiveUnprotectedUncappedExfoldGate
    (fun _ s o => s == o)
    (true, 50, 150, 0, 2)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract moeExfoldTripathContract
  entry:          moeExfoldTripathEntry
  require_probes: [conformanceProbe "moe-exfold-tripath:quint-loader-check",
                   goalAttackProbe "moe-exfold-tripath:goal:exfold-tripath-fanin-and-reduction-corner",
                   goalAttackProbe "moe-exfold-tripath:goal:exfold-tripath-master-safety",
                   optimizationRefuteProbe "moe-exfold-tripath:attack:moe-exfold-naive-spine-fold-and-fanin-overflow-counterexample"]
  proves:         [exfold_audit_zero_ulp_rejects,
                   dram_fetch_reduction_bounds,
                   adaptive_survival_bounds,
                   adaptive_survival_monotone,
                   moe_exfold_naive_spine_fold_and_fanin_overflow_refuted]

end RealCodeBinding

end KontinuumEmmuEpistemicBypassExfold
