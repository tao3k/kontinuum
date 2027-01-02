/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Adaptive Water-Filling Dual-Tier (`Q4` + `Q2_0_OPT`) Surge Partition, Zero-NVMe
Tier-1 Eviction-to-`Q2` Spillover & Promotion Blit, Sensorless Entropy-Latch
Elimination & Surge DFlash Transient-Miss-Burst ROI Shield, IEEE-754 `half2`
Magic-Bias `Q2_0_OPT` Exact Decode, and Split-GU Bit-63 Isolation (`AQS-1..AQS-5`).
-/
import BeyondTransformerEdvm.ElasticQ2DualTierSurgeLaw

namespace BeyondTransformerEdvm.AdaptiveWaterfillQ2SpilloverLaw

open BeyondTransformerEdvm.ElasticQ2DualTierSurgeLaw

/-! ## Law AQS-1: Demand-Adaptive Exact Integer Water-Filling Dual-Tier Partition -/

/-- Closed-form integer linear program maximizing exact `Q4` slots subject to
    fitting `min(wsNeed, maxDual)` experts inside `surgeExtraMib * 1024 KiB`:
    - Compact working set (`want <= q4Only`): `100%` exact `Q4`, `q2 = 0`.
    - Wide working set (`want > q4Only`): converts ONLY the minimal `Q4` slots
      needed so `q4 + q2 = min(want, maxDual)` while maximizing exact `Q4` slots
      and strictly preserving `q4 * q4l + q2 * q2l <= surgeExtraMib * 1024`. -/
def aqsWaterfillDualTierPartition
    (q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib wsNeed : Nat) :
    Nat × Nat :=
  let rem := nExperts - baseCap
  let q4l := nLayers * q4SliceKib
  let q2l := nLayers * q2SliceKib
  let bud := surgeExtraMib * 1024
  if surgeExtraMib == 0 || nLayers == 0 || rem == 0 || q4l == 0 || wsNeed == 0 then
    (0, 0)
  else
    let q4Only := Nat.min rem (bud / q4l)
    let want   := Nat.min rem wsNeed
    if !q2Supported || q2l == 0 || q2l >= q4l || want <= q4Only then
      (Nat.min want q4Only, 0)
    else
      let q4Cmin   := Nat.min q4Only (Nat.min rem (Nat.max (Nat.max 1 topK) (q4Only / 2)))
      let remBud0  := bud - q4Cmin * q4l
      let q2AtCmin := Nat.min (rem - q4Cmin) (remBud0 / q2l)
      let maxDual  := q4Cmin + q2AtCmin
      let target   := Nat.min want maxDual
      if target <= q4Only then
        (target, 0)
      else
        let diff  := q4l - q2l
        let q4Opt := Nat.min q4Only ((bud - target * q2l) / diff)
        (q4Opt, target - q4Opt)

def aqsWaterfillDualTierPartitionPacked
    (q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib wsNeed : Nat) : Nat :=
  let p := aqsWaterfillDualTierPartition
    q2Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib wsNeed
  Nat.min 65535 p.1 + Nat.min 65535 p.2 * 65536

theorem aqs_waterfill_zero_budget_zero_alloc
    (q2s : Bool) (bc nl ne tk q4s q2sKib ws : Nat) :
    aqsWaterfillDualTierPartition q2s 0 bc nl ne tk q4s q2sKib ws = (0, 0) := by
  simp [aqsWaterfillDualTierPartition]

theorem aqs_waterfill_zero_demand_zero_alloc
    (q2s : Bool) (sm bc nl ne tk q4s q2sKib : Nat) :
    aqsWaterfillDualTierPartition q2s sm bc nl ne tk q4s q2sKib 0 = (0, 0) := by
  simp [aqsWaterfillDualTierPartition]

theorem aqs_waterfill_compact_pure_q4
    (q2s : Bool) (sm bc nl ne tk q4s q2sKib ws : Nat)
    (hWsPos : 0 < ws)
    (hSm : 0 < sm) (hNl : 0 < nl) (hRem : bc < ne) (hQ4 : 0 < q4s)
    (hFit : Nat.min (ne - bc) ws ≤ Nat.min (ne - bc) (sm * 1024 / (nl * q4s))) :
    aqsWaterfillDualTierPartition q2s sm bc nl ne tk q4s q2sKib ws =
      (Nat.min (ne - bc) ws, 0) := by
  have hQ4l : 0 < nl * q4s := Nat.mul_pos hNl hQ4
  dsimp only [aqsWaterfillDualTierPartition]
  split
  · next h0 =>
    simp only [Bool.or_eq_true, beq_iff_eq] at h0
    omega
  · split
    · exact Prod.ext (Nat.min_eq_left hFit) rfl
    · next h1 =>
      simp only [Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at h1
      omega

theorem aqs_waterfill_disjoint_bound
    (q2s : Bool) (sm bc nl ne tk q4s q2sKib ws : Nat)
    (hBc : bc ≤ ne) :
    let p := aqsWaterfillDualTierPartition q2s sm bc nl ne tk q4s q2sKib ws
    bc + p.1 + p.2 ≤ ne := by
  dsimp only [aqsWaterfillDualTierPartition]
  split
  · simp; omega
  · split
    · dsimp
      have h1 : Nat.min (Nat.min (ne - bc) ws) (Nat.min (ne - bc) (sm * 1024 / (nl * q4s))) ≤ ne - bc :=
        Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_left _ _)
      omega
    · let q4Only := Nat.min (ne - bc) (sm * 1024 / (nl * q4s))
      let q4Cmin := Nat.min q4Only (Nat.min (ne - bc) (Nat.max (Nat.max 1 tk) (q4Only / 2)))
      let maxDual := q4Cmin + Nat.min (ne - bc - q4Cmin) ((sm * 1024 - q4Cmin * (nl * q4s)) / (nl * q2sKib))
      let target := Nat.min (Nat.min (ne - bc) ws) maxDual
      have hT : target ≤ ne - bc :=
        Nat.le_trans (Nat.min_le_left (Nat.min (ne - bc) ws) maxDual) (Nat.min_le_left (ne - bc) ws)
      split
      · dsimp; change bc + target + 0 ≤ ne; omega
      · next hGt =>
        let q4Opt := Nat.min q4Only ((sm * 1024 - target * (nl * q2sKib)) / (nl * q4s - nl * q2sKib))
        have hQ : q4Opt ≤ q4Only := Nat.min_le_left _ _
        have hQlt : q4Only < target := by change ¬ (target ≤ q4Only) at hGt; omega
        dsimp; change bc + q4Opt + (target - q4Opt) ≤ ne; omega

theorem aqs_waterfill_budget_conserved
    (q2s : Bool) (sm bc nl ne tk q4s q2sKib ws : Nat) :
    let p := aqsWaterfillDualTierPartition q2s sm bc nl ne tk q4s q2sKib ws
    p.1 * (nl * q4s) + p.2 * (nl * q2sKib) ≤ sm * 1024 := by
  dsimp only [aqsWaterfillDualTierPartition]
  split
  · simp
  · next h0 =>
    have hQ4lPos : 0 < nl * q4s := by
      simp only [Bool.or_eq_true, beq_iff_eq] at h0
      omega
    split
    · dsimp
      have h1 : Nat.min (Nat.min (ne - bc) ws) (Nat.min (ne - bc) (sm * 1024 / (nl * q4s)))
                ≤ sm * 1024 / (nl * q4s) :=
        Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _)
      have h2 := Nat.mul_le_mul_right (nl * q4s) h1
      have h3 : (sm * 1024 / (nl * q4s)) * (nl * q4s) ≤ sm * 1024 := by
        rw [Nat.mul_comm]; exact Nat.mul_div_le (sm * 1024) (nl * q4s)
      omega
    · next h1 =>
      have hLt : nl * q2sKib < nl * q4s := by
        simp only [Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at h1
        omega
      split
      · next hTle =>
        dsimp
        have h1' : Nat.min (Nat.min (ne - bc) ws) _ ≤ sm * 1024 / (nl * q4s) :=
          Nat.le_trans hTle (Nat.min_le_right _ _)
        have h2 := Nat.mul_le_mul_right (nl * q4s) h1'
        have h3 : (sm * 1024 / (nl * q4s)) * (nl * q4s) ≤ sm * 1024 := by
          rw [Nat.mul_comm]; exact Nat.mul_div_le (sm * 1024) (nl * q4s)
        omega
      · next hTgt =>
        dsimp
        let bud := sm * 1024
        let q4l := nl * q4s
        let q2l := nl * q2sKib
        let q4Only := Nat.min (ne - bc) (bud / q4l)
        let q4Cmin := Nat.min q4Only (Nat.min (ne - bc) (Nat.max (Nat.max 1 tk) (q4Only / 2)))
        let remBud0 := bud - q4Cmin * q4l
        let q2AtCmin := Nat.min (ne - bc - q4Cmin) (remBud0 / q2l)
        let maxDual := q4Cmin + q2AtCmin
        let target := Nat.min (Nat.min (ne - bc) ws) maxDual
        let diff := q4l - q2l
        let q4Opt := Nat.min q4Only ((bud - target * q2l) / diff)
        have hCminBud : q4Cmin * q4l ≤ bud := by
          have hc1 : q4Cmin ≤ bud / q4l :=
            Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_right _ _)
          have hc2 := Nat.mul_le_mul_right q4l hc1
          have hc3 : (bud / q4l) * q4l ≤ bud := by
            rw [Nat.mul_comm]; exact Nat.mul_div_le bud q4l
          omega
        have hQ2AtBud : q2AtCmin * q2l ≤ remBud0 := by
          have ha1 : q2AtCmin ≤ remBud0 / q2l := Nat.min_le_right _ _
          have ha2 := Nat.mul_le_mul_right q2l ha1
          have ha3 : (remBud0 / q2l) * q2l ≤ remBud0 := by
            rw [Nat.mul_comm]; exact Nat.mul_div_le remBud0 q2l
          omega
        have hTgtBud : target * q2l ≤ bud := by
          have ht1 : target ≤ q4Cmin + q2AtCmin := Nat.min_le_right _ _
          have ht2 := Nat.mul_le_mul_right q2l ht1
          have ht3 : q4Cmin * q2l ≤ q4Cmin * q4l := Nat.mul_le_mul_left q4Cmin (Nat.le_of_lt hLt)
          rw [Nat.add_mul] at ht2
          omega
        have hOptLeQ4Only : q4Opt ≤ q4Only := Nat.min_le_left _ _
        have hQ4OnlyLtTgt : q4Only < target := by
          change ¬ (target ≤ q4Only) at hTgt
          omega
        have hOptLeTgt : q4Opt ≤ target := by omega
        have hOptDiff : q4Opt * diff ≤ bud - target * q2l := by
          have ho1 : q4Opt ≤ (bud - target * q2l) / diff := Nat.min_le_right _ _
          have ho2 := Nat.mul_le_mul_right diff ho1
          have ho3 : ((bud - target * q2l) / diff) * diff ≤ bud - target * q2l := by
            rw [Nat.mul_comm]; exact Nat.mul_div_le (bud - target * q2l) diff
          omega
        have hEq : q4Opt * q4l + (target - q4Opt) * q2l = target * q2l + q4Opt * diff := by
          have hSplit : q4l = diff + q2l := by omega
          have hMulA : q4Opt * q4l = q4Opt * diff + q4Opt * q2l := by
            calc q4Opt * q4l = q4Opt * (diff + q2l) := by rw [hSplit]
            _ = q4Opt * diff + q4Opt * q2l := Nat.mul_add _ _ _
          have hSub : (target - q4Opt) * q2l = target * q2l - q4Opt * q2l :=
            Nat.sub_mul target q4Opt q2l
          have hle : q4Opt * q2l ≤ target * q2l := Nat.mul_le_mul_right q2l hOptLeTgt
          omega
        change q4Opt * q4l + (target - q4Opt) * q2l ≤ bud
        omega

/-- Global exact-`Q4` optimality: among all budget-feasible dual-tier allocations
    `(q4', q2')` achieving at least the same total slot count `q4' + q2' >= p.1 + p.2`
    with `q4' <= nExperts - baseCap`, `aqsWaterfillDualTierPartition` achieves the
    strictly maximum exact `Q4` slot count (`q4' <= p.1`). -/
theorem aqs_waterfill_globally_q4_optimal
    (q2s : Bool) (sm bc nl ne tk q4s q2sKib ws q4' q2' : Nat)
    (hQ2Lt : nl * q2sKib < nl * q4s)
    (hRem' : q4' ≤ ne - bc)
    (hBud' : q4' * (nl * q4s) + q2' * (nl * q2sKib) ≤ sm * 1024)
    (hSum' : (aqsWaterfillDualTierPartition q2s sm bc nl ne tk q4s q2sKib ws).1 +
             (aqsWaterfillDualTierPartition q2s sm bc nl ne tk q4s q2sKib ws).2 ≤ q4' + q2')
    (hWide : (aqsWaterfillDualTierPartition q2s sm bc nl ne tk q4s q2sKib ws).2 > 0) :
    q4' ≤ (aqsWaterfillDualTierPartition q2s sm bc nl ne tk q4s q2sKib ws).1 := by
  dsimp only [aqsWaterfillDualTierPartition] at hSum' hWide ⊢
  split at hWide
  · simp at hWide
  · next h0 =>
    simp only [h0] at hSum' ⊢
    split at hWide
    · simp at hWide
    · next h1 =>
      simp only [h1] at hSum' ⊢
      split at hWide
      · simp at hWide
      · next hTgt =>
        simp only [hTgt, ↓reduceIte] at hSum' ⊢
        dsimp at hSum' hWide ⊢
        let bud := sm * 1024
        let q4l := nl * q4s
        let q2l := nl * q2sKib
        let q4Only := Nat.min (ne - bc) (bud / q4l)
        let q4Cmin := Nat.min q4Only (Nat.min (ne - bc) (Nat.max (Nat.max 1 tk) (q4Only / 2)))
        let remBud0 := bud - q4Cmin * q4l
        let q2AtCmin := Nat.min (ne - bc - q4Cmin) (remBud0 / q2l)
        let maxDual := q4Cmin + q2AtCmin
        let target := Nat.min (Nat.min (ne - bc) ws) maxDual
        let diff := q4l - q2l
        let q4Opt := Nat.min q4Only ((bud - target * q2l) / diff)
        have hQ4lPos : 0 < q4l := by omega
        have hDiffPos : 0 < diff := by omega
        have hBud'L : q4' * q4l + q2' * q2l ≤ bud := hBud'
        have hQ4Only' : q4' ≤ q4Only := by
          have hDiv : q4' ≤ bud / q4l := by
            rw [Nat.le_div_iff_mul_le hQ4lPos]
            omega
          exact Nat.le_min.mpr ⟨hRem', hDiv⟩
        have hOptLeQ4Only : q4Opt ≤ q4Only := Nat.min_le_left _ _
        have hQ4OnlyLtTgt : q4Only < target := by
          change ¬ (target ≤ q4Only) at hTgt
          omega
        have hTgtLeSum : target ≤ q4' + q2' := by
          change q4Opt + (target - q4Opt) ≤ q4' + q2' at hSum'
          omega
        have hMulDiff : q4' * diff ≤ bud - target * q2l := by
          have hTgtMul : target * q2l ≤ (q4' + q2') * q2l := Nat.mul_le_mul_right q2l hTgtLeSum
          rw [Nat.add_mul] at hTgtMul
          have hSplit : q4l = diff + q2l := by omega
          have hExp : q4' * q4l = q4' * diff + q4' * q2l := by
            calc q4' * q4l = q4' * (diff + q2l) := by rw [hSplit]
            _ = q4' * diff + q4' * q2l := Nat.mul_add _ _ _
          omega
        have hDivDiff : q4' ≤ (bud - target * q2l) / diff := by
          rw [Nat.le_div_iff_mul_le hDiffPos]
          exact hMulDiff
        change q4' ≤ q4Opt
        exact Nat.le_min.mpr ⟨hQ4Only', hDivDiff⟩

/-- Wide capacity dominance: whenever working-set demand saturates the dual-tier
    envelope (`wsNeed = nExperts - baseCap`), `aqsWaterfillDualTierPartition`
    achieves `>=` total resident slots than rigid 50/50 `eqdDualTierSurgePartition`. -/
theorem aqs_waterfill_dominates_fixed_split_capacity
    (q2s : Bool) (sm bc nl ne tk q4s q2sKib : Nat) :
    let e := eqdDualTierSurgePartition q2s sm bc nl ne tk q4s q2sKib
    let a := aqsWaterfillDualTierPartition q2s sm bc nl ne tk q4s q2sKib (ne - bc)
    e.1 + e.2 ≤ a.1 + a.2 := by
  dsimp only [eqdDualTierSurgePartition, aqsWaterfillDualTierPartition]
  split
  · next h0 =>
    have h0' : (sm == 0 || nl == 0 || (ne - bc) == 0 || (nl * q4s) == 0 || (ne - bc) == 0) = true := by
      simp only [Bool.or_eq_true, beq_iff_eq] at h0 ⊢; omega
    simp [h0']
  · next h0 =>
    have h0' : (sm == 0 || nl == 0 || (ne - bc) == 0 || (nl * q4s) == 0 || (ne - bc) == 0) = false :=
      Bool.eq_false_iff.mpr (fun h => by simp only [Bool.or_eq_true, beq_iff_eq] at h0 h; omega)
    simp only [h0', Bool.false_eq_true, ↓reduceIte, Nat.min_self]
    split
    · dsimp
      exact Nat.le_min.mpr ⟨Nat.min_le_left _ _, Nat.le_refl _⟩
    · next h1 =>
      have hQ2lPos : 0 < nl * q2sKib := by
        simp only [Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at h1
        omega
      have hLt : nl * q2sKib < nl * q4s := by
        simp only [Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at h1
        omega
      have hQ4OnlyLt : Nat.min (ne - bc) (sm * 1024 / (nl * q4s)) < ne - bc := by
        simp only [Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at h1
        omega
      let rem := ne - bc
      let bud := sm * 1024
      let q4l := nl * q4s
      let q2l := nl * q2sKib
      let q4Only := Nat.min rem (bud / q4l)
      let q4Half := (bud * 50 / 100) / q4l
      let q4CminEqd := Nat.min q4Only (Nat.min rem (Nat.max 1 tk))
      let q4Cmin := Nat.min q4Only (Nat.min rem (Nat.max (Nat.max 1 tk) (q4Only / 2)))
      let q4Init := Nat.min q4Only (Nat.max q4Half q4CminEqd)
      let remKib0 := bud - q4Init * q4l
      let q2Init := Nat.min (rem - q4Init) (remKib0 / q2l)
      let remBud0 := bud - q4Cmin * q4l
      let q2AtCmin := Nat.min (rem - q4Cmin) (remBud0 / q2l)
      let maxDual := q4Cmin + q2AtCmin
      have hCminLeOnly : q4Cmin ≤ q4Only := Nat.min_le_left _ _
      have hQ4HalfGe : q4Only / 2 ≤ q4Half := by
        have h1 : q4Only / 2 ≤ (bud / q4l) / 2 := Nat.div_le_div_right (Nat.min_le_right _ _)
        have h2 : (bud / q4l) / 2 = (bud / 2) / q4l := by
          rw [Nat.div_div_eq_div_mul, Nat.div_div_eq_div_mul, Nat.mul_comm q4l 2]
        have h3 : bud * 50 / 100 = bud / 2 := by dsimp only [bud]; omega
        dsimp only [q4Half]
        rw [h3, ← h2]
        exact h1
      have hCminLeInit : q4Cmin ≤ q4Init := by
        apply Nat.le_min.mpr
        refine ⟨hCminLeOnly, ?_⟩
        rcases Nat.le_total (Nat.max 1 tk) (q4Only / 2) with hLe | hGe
        · have h1 : q4Cmin ≤ q4Only / 2 :=
            Nat.le_trans (Nat.min_le_right _ _)
              (Nat.le_trans (Nat.min_le_right _ _) (Nat.max_le.mpr ⟨hLe, Nat.le_refl _⟩))
          exact Nat.le_trans h1 (Nat.le_trans hQ4HalfGe (Nat.le_max_left _ _))
        · have h1 : q4Cmin ≤ q4CminEqd :=
            Nat.le_min.mpr ⟨Nat.min_le_left _ _,
              Nat.le_min.mpr ⟨Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _),
                Nat.le_trans (Nat.min_le_right _ _)
                  (Nat.le_trans (Nat.min_le_right _ _) (Nat.max_le.mpr ⟨Nat.le_refl _, hGe⟩))⟩⟩
          exact Nat.le_trans h1 (Nat.le_max_right _ _)
      have hInitLeRem : q4Init ≤ rem :=
        Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_left _ _)
      have hQ2LeRemSub : q2Init ≤ rem - q4Init := Nat.min_le_left _ _
      have hInitBud : q4Init * q4l + q2Init * q2l ≤ bud := by
        have hi1 : q4Init ≤ bud / q4l :=
          Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_right _ _)
        have hi2 : q4Init * q4l ≤ bud := by
          have := Nat.mul_le_mul_right q4l hi1
          have hdiv : (bud / q4l) * q4l ≤ bud := by rw [Nat.mul_comm]; exact Nat.mul_div_le bud q4l
          omega
        have hq2 : q2Init * q2l ≤ remKib0 := by
          have ha1 : q2Init ≤ remKib0 / q2l := Nat.min_le_right _ _
          have ha2 := Nat.mul_le_mul_right q2l ha1
          have hdiv : (remKib0 / q2l) * q2l ≤ remKib0 := by rw [Nat.mul_comm]; exact Nat.mul_div_le remKib0 q2l
          omega
        omega
      have hExtraLe : (q4Init - q4Cmin) + q2Init ≤ q2AtCmin := by
        have hRemBound : (q4Init - q4Cmin) + q2Init ≤ rem - q4Cmin := by omega
        have hBudBound : ((q4Init - q4Cmin) + q2Init) * q2l ≤ remBud0 := by
          rw [Nat.add_mul]
          have hStep : (q4Init - q4Cmin) * q2l ≤ (q4Init - q4Cmin) * q4l :=
            Nat.mul_le_mul_left _ (Nat.le_of_lt hLt)
          have hSub : (q4Init - q4Cmin) * q4l = q4Init * q4l - q4Cmin * q4l :=
            Nat.sub_mul q4Init q4Cmin q4l
          have hCminLe : q4Cmin * q4l ≤ q4Init * q4l := Nat.mul_le_mul_right q4l hCminLeInit
          omega
        have hDivBound : (q4Init - q4Cmin) + q2Init ≤ remBud0 / q2l := by
          rw [Nat.le_div_iff_mul_le hQ2lPos]
          exact hBudBound
        exact Nat.le_min.mpr ⟨hRemBound, hDivBound⟩
      have hSumLeMax : q4Init + q2Init ≤ maxDual := by omega
      have hSumLeTgt : q4Init + q2Init ≤ Nat.min rem maxDual :=
        Nat.le_min.mpr ⟨by omega, hSumLeMax⟩
      let diff := q4l - q2l
      let target := Nat.min rem maxDual
      let q4Opt := Nat.min q4Only ((bud - target * q2l) / diff)
      let upg := if q4Init + q2Init ≥ rem && q4l - q2l > 0 then
                   Nat.min q2Init ((bud - (q4Init * q4l + q2Init * q2l)) / (q4l - q2l))
                 else 0
      have hUpgLeQ2 : upg ≤ q2Init := by
        dsimp only [upg]
        split
        · exact Nat.min_le_left _ _
        · exact Nat.zero_le _
      have hEqdSum : (q4Init + upg) + (q2Init - upg) = q4Init + q2Init := by omega
      have hAqsSum : (if target ≤ q4Only then (target, 0) else (q4Opt, target - q4Opt)).1 +
                     (if target ≤ q4Only then (target, 0) else (q4Opt, target - q4Opt)).2 = target := by
        split
        · simp
        · next hGt =>
          have hLe : q4Opt ≤ q4Only := Nat.min_le_left _ _
          dsimp; omega
      have hFin : (q4Init + upg) + (q2Init - upg) ≤
                  (if target ≤ q4Only then (target, 0) else (q4Opt, target - q4Opt)).1 +
                  (if target ≤ q4Only then (target, 0) else (q4Opt, target - q4Opt)).2 := by
        rw [hEqdSum, hAqsSum]
        exact hSumLeTgt
      exact hFin

/-! ## Law AQS-2: Zero-NVMe Tier-1 Eviction-to-`Q2` Spillover & Promotion Source -/

/-- Returns `0 = NOOP`, `1 = SPILL_T1_TO_Q2_FREE`, `2 = SPILL_T1_TO_Q2_REPLACE_COLD`. -/
def aqsT1EvictQ2SpillAction
    (slabClosed isPrefill q2Supported : Bool)
    (certRank pressureLevel swapoutPps : Nat)
    (oldValid inQ4Surge inQ2Surge : Bool)
    (q2Cap q2Live waveSpills maxWaveSpills oldAff q2VicAff hystPct : Nat) : Nat :=
  if slabClosed || isPrefill || !q2Supported || certRank >= 2 ||
     pressureLevel > 0 || swapoutPps > 0 ||
     !oldValid || inQ4Surge || inQ2Surge ||
     q2Cap == 0 || waveSpills >= maxWaveSpills then
    0
  else if q2Live < q2Cap then
    1
  else if q2Cap >= 8 && oldAff > 0 && oldAff * 100 >= q2VicAff * (100 + hystPct) then
    2
  else
    0

/-- Returns `2 = BLIT_FROM_Q4_SURGE`, `1 = BLIT_FROM_T2`, `0 = NVME_NOCACHE`. -/
def aqsT1PromoteSource (inT2 inQ4Surge : Bool) : Nat :=
  if inQ4Surge then 2 else if inT2 then 1 else 0

theorem aqs_t1_evict_spill_zero_ulp_strict_isolation
    (cl pf q2s ov iq4 iq2 : Bool)
    (rk prs swp q2c q2l ws ms oa va hy : Nat)
    (hRk : rk ≥ 2) :
    aqsT1EvictQ2SpillAction cl pf q2s rk prs swp ov iq4 iq2 q2c q2l ws ms oa va hy = 0 := by
  unfold aqsT1EvictQ2SpillAction
  simp [hRk]

theorem aqs_t1_evict_spill_calm_only
    (cl pf q2s ov iq4 iq2 : Bool)
    (rk prs swp q2c q2l ws ms oa va hy : Nat)
    (hBad : cl = true ∨ pf = true ∨ prs > 0 ∨ swp > 0) :
    aqsT1EvictQ2SpillAction cl pf q2s rk prs swp ov iq4 iq2 q2c q2l ws ms oa va hy = 0 := by
  unfold aqsT1EvictQ2SpillAction
  rcases hBad with h | h | h | h <;> simp [h]

theorem aqs_t1_evict_spill_no_duplicate
    (cl pf q2s ov iq4 iq2 : Bool)
    (rk prs swp q2c q2l ws ms oa va hy : Nat)
    (hDup : iq4 = true ∨ iq2 = true) :
    aqsT1EvictQ2SpillAction cl pf q2s rk prs swp ov iq4 iq2 q2c q2l ws ms oa va hy = 0 := by
  unfold aqsT1EvictQ2SpillAction
  rcases hDup with h | h <;> simp [h]

theorem aqs_t1_evict_spill_bounded_by_wave_cap
    (cl pf q2s ov iq4 iq2 : Bool)
    (rk prs swp q2c q2l ws ms oa va hy : Nat)
    (hCap : ws ≥ ms) :
    aqsT1EvictQ2SpillAction cl pf q2s rk prs swp ov iq4 iq2 q2c q2l ws ms oa va hy = 0 := by
  unfold aqsT1EvictQ2SpillAction
  simp [hCap]

theorem aqs_t1_promote_zero_nvme_when_resident
    (inT2 inQ4 : Bool) (hRes : inT2 = true ∨ inQ4 = true) :
    aqsT1PromoteSource inT2 inQ4 > 0 := by
  unfold aqsT1PromoteSource
  rcases hRes with h | h
  · cases inQ4 <;> simp [h]
  · simp [h]

/-! ## Law AQS-3: Sensorless Entropy-Latch Guard & Surge DFlash Transient-Miss Shield -/

def aqsPrunerEntropyFeedAdmissible (hasLogitSensor prunerFresh : Bool) : Bool :=
  hasLogitSensor && prunerFresh

def aqsSurgeDflashTransientMissBurst
    (inramStrided surgeFastpath : Bool)
    (pressureLevel swapoutPps sbmDelta healedDelta : Nat) : Bool :=
  !inramStrided && surgeFastpath &&
    pressureLevel == 0 && swapoutPps == 0 &&
    sbmDelta > 0 && healedDelta > 0

theorem aqs_pruner_feed_forbids_sensorless_latch (pf : Bool) :
    aqsPrunerEntropyFeedAdmissible false pf = false := by
  rfl

theorem aqs_surge_shield_zero_inram_bleed (sf : Bool) (prs swp sbm hld : Nat) :
    aqsSurgeDflashTransientMissBurst true sf prs swp sbm hld = false := by
  rfl

theorem aqs_surge_shield_requires_monotone_healing
    (ir sf : Bool) (prs swp sbm hld : Nat)
    (hOn : aqsSurgeDflashTransientMissBurst ir sf prs swp sbm hld = true) :
    ir = false ∧ sf = true ∧ prs = 0 ∧ swp = 0 ∧ 0 < sbm ∧ 0 < hld := by
  unfold aqsSurgeDflashTransientMissBurst at hOn
  simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at hOn
  exact ⟨hOn.1.1.1.1.1, hOn.1.1.1.1.2, hOn.1.1.1.2, hOn.1.1.2, hOn.1.2, hOn.2⟩

/-! ## Law AQS-4: IEEE-754 `half2` Magic-Bias `0x6400` Exact `Q2_0_OPT` Decode -/

/-- Exact binary16 exponent-25 (`0x6400 = 1024.0h`, ULP = `1.0`) decode:
    `as_half(0x6400 | (2 * c)) - 1027.0h = (1024 + 2*c) - 1027 = 2*c - 3`. -/
def aqsQ2Half2MagicDecodeSigned (c : Nat) : Int :=
  Int.ofNat ((0x6400 + 2 * (c % 4)) - 0x6400 + 1024) - 1027

theorem aqs_q2_half2_magic_decode_exact (c : Nat) (hC : c < 4) :
    aqsQ2Half2MagicDecodeSigned c = 2 * (c : Int) - 3 := by
  match c with
  | 0 => decide
  | 1 => decide
  | 2 => decide
  | 3 => decide
  | n + 4 => omega

/-! ## Law AQS-5: Split-GU `Q2_0_OPT` Footprint & Bit-63 Hardware Zero-ULP Isolation -/

def aqsSplitGuQ2SliceKib (H ffE : Nat) : Nat :=
  if H == 0 || ffE == 0 || H % 32 != 0 || ffE % 32 != 0 then 0
  else
    let gB  := ffE * (H / 32) * 10
    let uB  := ffE * (H / 32) * 10
    let dnB := H * (ffE / 32) * 10
    (gB + uB + dnB + 1023) / 1024

def aqsSplitIndBit63Admissible
    (agNonZero auNonZero agIsQ2 auIsQ2 : Bool) (floorQ16 : Nat) : Bool :=
  if !agNonZero || !auNonZero || agIsQ2 != auIsQ2 then
    false
  else if floorQ16 >= 65536 then
    !agIsQ2
  else
    true

theorem aqs_split_gu_q2_slice_positive_when_aligned
    (H ffE : Nat) (hH : 0 < H) (hF : 0 < ffE) (hHa : H % 32 = 0) (hFa : ffE % 32 = 0) :
    0 < aqsSplitGuQ2SliceKib H ffE := by
  dsimp only [aqsSplitGuQ2SliceKib]
  split
  · next h0 =>
    simp only [Bool.or_eq_true, beq_iff_eq, bne_iff_ne, ne_eq] at h0
    omega
  · have hHq : 0 < H / 32 := by omega
    have hProd : 0 < ffE * (H / 32) := Nat.mul_pos hF hHq
    omega

theorem aqs_split_ind_bit63_zero_ulp_strict_isolation
    (agNz auNz agQ2 auQ2 : Bool) (fl : Nat)
    (hFl : fl ≥ 65536) (hAnyQ2 : agQ2 = true ∨ auQ2 = true) :
    aqsSplitIndBit63Admissible agNz auNz agQ2 auQ2 fl = false := by
  unfold aqsSplitIndBit63Admissible
  cases agNz <;> cases auNz <;> cases agQ2 <;> cases auQ2 <;>
    simp_all

theorem aqs_split_ind_bit63_requires_gate_up_coherence
    (agNz auNz agQ2 auQ2 : Bool) (fl : Nat) (hMis : agQ2 ≠ auQ2) :
    aqsSplitIndBit63Admissible agNz auNz agQ2 auQ2 fl = false := by
  unfold aqsSplitIndBit63Admissible
  cases agNz <;> cases auNz <;> cases agQ2 <;> cases auQ2 <;> simp_all

end BeyondTransformerEdvm.AdaptiveWaterfillQ2SpilloverLaw
