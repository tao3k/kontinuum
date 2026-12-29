/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal safety proofs for Scale-Invariant Machine-Adaptive Elastic Sparse-MoE
Admission & Truthful Working-Set Accounting (`EA-1 .. EA-4`):
  - `EA-1`: Scale-invariant monotone elastic burst tiering (ZERO hardcoded GiB constants!)
  - `EA-2`: Anti-spoof dense-spine physical lower bound even at `burst = 1`
  - `EA-3`: Truthful elastic ledger conservation within WindowServer cap & anti-swap margin
  - `EA-4`: Lower-layer `PreWiredExpertSlabPool` `cap >= K` feasibility without `burst=3` inflation
-/

namespace Kontinuum.ElasticSparseMoeAdmission

def ceilDiv (a b : Nat) : Nat :=
  if b == 0 then 0 else (a + b - 1) / b

/-- Elastic working set (MiB) for a verified Sparse-MoE model at burst multiplier `b ∈ {1, 2, 3}`:
    strictly derived from GGUF file size `fileMib`, `densePct`, expert ratio `min(E, b*K) / E`,
    and `kvMib` — ZERO hardcoded GiB constants. -/
def elasticWeightsMib (fileMib densePct E K burst : Nat) : Nat :=
  min fileMib
    (max (ceilDiv (fileMib * densePct) 100)
         (ceilDiv (fileMib * densePct) 100 +
          ceilDiv ((fileMib - ceilDiv (fileMib * densePct) 100) * min E (K * burst)) E))

def elasticWorkingSetMib (fileMib kvMib densePct E K burst : Nat) : Nat :=
  elasticWeightsMib fileMib densePct E K burst + kvMib

/-- Proportional pressure throttle (`100%` calm, `75%` warn, `0%` critical/swap). -/
def pressureThrottlePct (pressureLvl swapoutPps : Nat) : Nat :=
  if pressureLvl >= 2 || swapoutPps > 0 then 0
  else if pressureLvl == 1 then 75
  else 100

/-- Scale-invariant effective elastic budget derived strictly from host cap, live avail,
    proportional anti-swap margin, and kernel pressure. -/
def effectiveElasticBudget (capMib effAvailMib marginMib pressureLvl swapoutPps : Nat) : Nat :=
  (min capMib (effAvailMib - marginMib) * pressureThrottlePct pressureLvl swapoutPps) / 100

inductive ElasticRegime where
  | inramFull
  | elasticWarm
  | elasticCompact
  | elasticMin
  | rejectInsufficient
  deriving DecidableEq, Repr

/-- Select scale-invariant residency regime strictly from live machine budget and model physics. -/
def selectElasticRegime
    (fileMib kvMib densePct E K capMib effAvailMib marginMib pressureLvl swapoutPps : Nat)
    : ElasticRegime × Nat :=
  if pressureLvl == 0 && swapoutPps == 0 &&
     fileMib + kvMib <= capMib &&
     fileMib + kvMib <= effAvailMib - marginMib then
    (.inramFull, fileMib + kvMib)
  else if elasticWorkingSetMib fileMib kvMib densePct E K 3
       <= effectiveElasticBudget capMib effAvailMib marginMib pressureLvl swapoutPps then
    (.elasticWarm, elasticWorkingSetMib fileMib kvMib densePct E K 3)
  else if elasticWorkingSetMib fileMib kvMib densePct E K 2
       <= effectiveElasticBudget capMib effAvailMib marginMib pressureLvl swapoutPps then
    (.elasticCompact, elasticWorkingSetMib fileMib kvMib densePct E K 2)
  else if elasticWorkingSetMib fileMib kvMib densePct E K 1
       <= effectiveElasticBudget capMib effAvailMib marginMib pressureLvl swapoutPps then
    (.elasticMin, elasticWorkingSetMib fileMib kvMib densePct E K 1)
  else
    (.rejectInsufficient, elasticWorkingSetMib fileMib kvMib densePct E K 1)

theorem ceilDiv_mono {a1 a2 b : Nat} (h : a1 <= a2) : ceilDiv a1 b <= ceilDiv a2 b := by
  unfold ceilDiv
  split
  · omega
  · exact Nat.div_le_div_right (by omega)

/-- `EA-1`: Elastic working set is monotone in burst factor `1 <= b1 <= b2`,
    and bounded above by `fileMib + kvMib`. -/
theorem ea1_elastic_ws_monotone
    (fileMib kvMib densePct E K b1 b2 : Nat)
    (hb : b1 <= b2) :
    elasticWorkingSetMib fileMib kvMib densePct E K b1
      <= elasticWorkingSetMib fileMib kvMib densePct E K b2 := by
  unfold elasticWorkingSetMib elasticWeightsMib
  have hHot : min E (K * b1) <= min E (K * b2) := by
    have hMul : K * b1 <= K * b2 := Nat.mul_le_mul_left K hb
    omega
  have hProd : (fileMib - ceilDiv (fileMib * densePct) 100) * min E (K * b1)
             <= (fileMib - ceilDiv (fileMib * densePct) 100) * min E (K * b2) :=
    Nat.mul_le_mul_left _ hHot
  have hCeil := ceilDiv_mono (b := E) hProd
  omega

theorem ea1_elastic_ws_le_full
    (fileMib kvMib densePct E K burst : Nat) :
    elasticWorkingSetMib fileMib kvMib densePct E K burst <= fileMib + kvMib := by
  unfold elasticWorkingSetMib elasticWeightsMib
  omega

/-- `EA-2`: Anti-spoof physical dense-spine lower bound holds for EVERY `E, K` even at `burst = 1`. -/
theorem ea2_anti_spoof_dense_spine_floor
    (fileMib kvMib densePct E K burst : Nat)
    (hPct : densePct <= 100) :
    ceilDiv (fileMib * densePct) 100 + kvMib
      <= elasticWorkingSetMib fileMib kvMib densePct E K burst := by
  unfold elasticWorkingSetMib elasticWeightsMib
  have hDenseLe : ceilDiv (fileMib * densePct) 100 <= fileMib := by
    unfold ceilDiv
    have h100 : (100 == 0) = false := rfl
    rw [h100]
    simp only [Bool.false_eq_true, ↓reduceIte]
    have hMul : fileMib * densePct <= fileMib * 100 := Nat.mul_le_mul_left fileMib hPct
    omega
  omega

/-- `EA-3`: Every admitted elastic regime satisfies both `reserved <= capMib`
    and `reserved + marginMib <= effAvailMib` (when `marginMib <= effAvailMib`). -/
theorem ea3_admitted_regime_within_cap_and_margin
    (fileMib kvMib densePct E K capMib effAvailMib marginMib pressureLvl swapoutPps : Nat)
    (hMargin : marginMib <= effAvailMib)
    (hAdmit : (selectElasticRegime fileMib kvMib densePct E K capMib effAvailMib marginMib pressureLvl swapoutPps).1
              ≠ .rejectInsufficient) :
    let res := (selectElasticRegime fileMib kvMib densePct E K capMib effAvailMib marginMib pressureLvl swapoutPps).2
    res <= capMib ∧ res + marginMib <= effAvailMib := by
  have hBudLe :
      effectiveElasticBudget capMib effAvailMib marginMib pressureLvl swapoutPps
        <= min capMib (effAvailMib - marginMib) := by
    unfold effectiveElasticBudget pressureThrottlePct
    split
    · simp
    · split
      · omega
      · omega
  dsimp only
  unfold selectElasticRegime at hAdmit ⊢
  split at hAdmit
  · rename_i hFull
    simp only [hFull, ↓reduceIte]
    simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hFull
    omega
  · rename_i hNotFull
    simp only [hNotFull, Bool.false_eq_true, ↓reduceIte] at hAdmit ⊢
    split at hAdmit
    · rename_i h3; simp only [h3, ↓reduceIte]; omega
    · rename_i hN3; simp only [hN3, ↓reduceIte] at hAdmit ⊢
      split at hAdmit
      · rename_i h2; simp only [h2, ↓reduceIte]; omega
      · rename_i hN2; simp only [hN2, ↓reduceIte] at hAdmit ⊢
        split at hAdmit
        · rename_i h1; simp only [h1, ↓reduceIte]; omega
        · contradiction

/-- `EA-4`: Lower-layer `PreWiredExpertSlabPool` elastic floor `physMinMib` admits
    at least `K` resident slots whenever `effBudget >= physMinMib` and `sliceBytes > 0`. -/
def elasticSlabCap (nLayers E K sliceBytes dkvmib effBudgetMib : Nat) : Nat :=
  if nLayers == 0 || K == 0 || sliceBytes == 0 || K >= E || effBudgetMib <= dkvmib then 0
  else
    let c := min E (((effBudgetMib - dkvmib) * 1048576) / (nLayers * sliceBytes))
    if c < K then 0 else c

theorem ea4_phys_min_guarantees_topk_cap
    (nLayers E K sliceBytes dkvmib effBudgetMib : Nat)
    (hL : nLayers > 0) (hK : K > 0) (hS : sliceBytes > 0) (hKE : K < E)
    (hBud : dkvmib + ceilDiv (nLayers * K * sliceBytes) 1048576 <= effBudgetMib) :
    elasticSlabCap nLayers E K sliceBytes dkvmib effBudgetMib >= K := by
  have hCostPos : 0 < nLayers * sliceBytes := Nat.mul_pos hL hS
  have hMib : (1048576 == 0) = false := rfl
  have hNeedPos : 0 < ceilDiv (nLayers * K * sliceBytes) 1048576 := by
    unfold ceilDiv
    rw [hMib]
    simp only [Bool.false_eq_true, ↓reduceIte]
    have hProdPos : 0 < nLayers * K * sliceBytes := Nat.mul_pos (Nat.mul_pos hL hK) hS
    omega
  have hGt : dkvmib < effBudgetMib := by omega
  have hCeilMul : nLayers * K * sliceBytes <= (effBudgetMib - dkvmib) * 1048576 := by
    have hDiff : ceilDiv (nLayers * K * sliceBytes) 1048576 <= effBudgetMib - dkvmib := by omega
    unfold ceilDiv at hDiff
    rw [hMib] at hDiff
    simp only [Bool.false_eq_true, ↓reduceIte] at hDiff
    omega
  have hDiv : K <= ((effBudgetMib - dkvmib) * 1048576) / (nLayers * sliceBytes) := by
    rw [Nat.le_div_iff_mul_le hCostPos]
    have hEq : K * (nLayers * sliceBytes) = nLayers * K * sliceBytes := by
      rw [Nat.mul_left_comm, Nat.mul_assoc]
    omega
  unfold elasticSlabCap
  have hCondFalse :
      (nLayers == 0 || K == 0 || sliceBytes == 0 || K >= E || effBudgetMib <= dkvmib) = false := by
    simp only [Bool.or_eq_false_iff, beq_eq_false_iff_ne, decide_eq_false_iff_not]
    omega
  simp only [hCondFalse, Bool.false_eq_true, ↓reduceIte]
  have hMinGe : K <= min E (((effBudgetMib - dkvmib) * 1048576) / (nLayers * sliceBytes)) := by omega
  have hNotLt : ¬ (min E (((effBudgetMib - dkvmib) * 1048576) / (nLayers * sliceBytes)) < K) := by omega
  simp only [hNotLt, ↓reduceIte]
  exact hMinGe

end Kontinuum.ElasticSparseMoeAdmission
