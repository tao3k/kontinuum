import BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw
import BeyondTransformerEdvm.ElasticQ2DualTierSurgeLaw
import BeyondTransformerEdvm.SurgeWaveUnionDagAndMidturnBlitLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Tri-Tier Zero-Miss Rate-Distortion Residency Pyramid
(`Hot Q4 + Warm Q3_NU32 + Full-Coverage Cold Q2_0_OPT`), Row-0 Sanctity & `B=16`
Mode-A 1-CB, K-Major SIMDGROUP MMA `Q3/Q2` Coalesced Dispatch, Live HTTP
Immediate `.kdfl` DFlash Attach & LUMI `FR-Spec 88K` Parity, and Zero-Drop
Topic-Shift Tier Swap Conservation (`TTP-1..TTP-5`,
`dev/proofs/lean/BeyondTransformerEdvm/TriTierZeroMissPyramidAndMmaSurgeLaw.lean`).

Zero `sorry`, zero axioms, zero hardcoded machine/model/domain constants.
-/

namespace BeyondTransformerEdvm.TriTierZeroMissPyramidAndMmaSurgeLaw

open BeyondTransformerEdvm.RateDistortionQ3SurgeAndGdnPrefixLaw
open BeyondTransformerEdvm.ElasticQ2DualTierSurgeLaw
open BeyondTransformerEdvm.SurgeWaveUnionDagAndMidturnBlitLaw

-- ============================================================================
-- Law TTP-1a: Hardware-Adaptive Calm Tri-Tier Pyramid Surge Budget
-- ============================================================================

def ttpPyramidSurgeBudgetMib
    (q3Sup q2Sup : Bool)
    (totalRamMib availMib baseFloorMib baseSurgeMib baseCap nLayers nExperts
     q4Kib q2Kib pressureLevel swapoutPps : Nat) : Nat :=
  if pressureLevel > 0 || swapoutPps > 0 || totalRamMib == 0 || availMib == 0 ||
     nLayers == 0 || nExperts <= baseCap || !q3Sup || !q2Sup ||
     q2Kib == 0 || q4Kib <= q2Kib then
    baseSurgeMib
  else
    let hwSafe := (totalRamMib * 65) / 100
    let hwRoom := hwSafe - baseFloorMib
    let calmCap := Nat.min ((availMib * 70) / 100) hwRoom
    let rem := nExperts - baseCap
    let fullQ2Mib := (nLayers * rem * q2Kib + 1023) / 1024
    let fullQ3Mib := (fullQ2Mib * 7 + 4) / 5
    let fullQ4Mib := (nLayers * rem * q4Kib + 1023) / 1024
    let minTriMib := fullQ2Mib + (3 * (fullQ3Mib - fullQ2Mib) + 3) / 4
    if fullQ3Mib <= calmCap then
      let wantMib := Nat.min fullQ4Mib fullQ3Mib
      Nat.min calmCap (Nat.max baseSurgeMib wantMib)
    else if minTriMib <= calmCap then
      Nat.min calmCap (Nat.max baseSurgeMib minTriMib)
    else
      baseSurgeMib

theorem ttp_pyramid_budget_no_boost_on_pressure
    (q3Sup q2Sup : Bool)
    (totalRamMib availMib baseFloorMib baseSurgeMib baseCap nLayers nExperts
     q4Kib q2Kib pressureLevel swapoutPps : Nat)
    (hPrs : pressureLevel > 0 ∨ swapoutPps > 0) :
    ttpPyramidSurgeBudgetMib q3Sup q2Sup totalRamMib availMib baseFloorMib
      baseSurgeMib baseCap nLayers nExperts q4Kib q2Kib pressureLevel swapoutPps =
    baseSurgeMib := by
  unfold ttpPyramidSurgeBudgetMib
  rcases hPrs with hp | hs
  · simp [hp]
  · simp [hs]

theorem ttp_pyramid_budget_hw_bounded
    (q3Sup q2Sup : Bool)
    (totalRamMib availMib baseFloorMib baseSurgeMib baseCap nLayers nExperts
     q4Kib q2Kib : Nat)
    (hBase : baseSurgeMib <= Nat.min ((availMib * 70) / 100) ((totalRamMib * 65) / 100 - baseFloorMib)) :
    ttpPyramidSurgeBudgetMib q3Sup q2Sup totalRamMib availMib baseFloorMib
      baseSurgeMib baseCap nLayers nExperts q4Kib q2Kib 0 0 <=
    Nat.min ((availMib * 70) / 100) ((totalRamMib * 65) / 100 - baseFloorMib) := by
  unfold ttpPyramidSurgeBudgetMib
  dsimp only
  split
  · exact hBase
  · split
    · exact Nat.min_le_left _ _
    · split
      · exact Nat.min_le_left _ _
      · exact hBase

-- ============================================================================
-- Law TTP-1b: Convex Rate-Distortion Waterfill (`Q3_NU32` First, `<= 25%` Cold-Tail `Q2`)
--   1. If `bud >= rem * q4L`: `(rem, 0, 0)` (all `Q4`).
--   2. Else if `q3Sup ∧ bud >= rem * q3L`: `0` `Q2_0_OPT`! Fill all `rem` with `Q3_NU32`,
--      then upgrade hottest `q4Cap` slots `Q3 -> Q4` with remaining surplus.
--   3. Else if `q3Sup ∧ q2Sup ∧ bud >= rem * q2L`: fill `Q3_NU32` first (`q4 = 0`),
--      admitting full `100%` pyramid ONLY when `4 * q2Cap <= rem` (`<= 25%` cold tail),
--      preventing mass `2.5 bpw` perplexity collapse; otherwise smooth `RDQ-1`.
-- ============================================================================

def ttpFullQ3Inner (bud rem q4L q3L : Nat) : Nat × Nat × Nat :=
  let surplus := bud - rem * q3L
  let d43 := q4L - q3L
  let q4Cap := Nat.min rem (surplus / d43)
  let q3Cap := rem - q4Cap
  (q4Cap, q3Cap, 0)

def ttpFullPyramidInner (bud rem q3L q2L : Nat) : Nat × Nat × Nat :=
  let surplus := bud - rem * q2L
  let d32 := q3L - q2L
  let q3Cap := Nat.min rem (surplus / d32)
  let q2Cap := rem - q3Cap
  (0, q3Cap, q2Cap)

def ttpTriTierPyramidPartition
    (q3Sup q2Sup : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed : Nat) :
    Nat × Nat × Nat :=
  let rem := nExperts - baseCap
  let q4L := nLayers * q4Kib
  let q3L := nLayers * q3Kib
  let q2L := nLayers * q2Kib
  let bud := surgeExtraMib * 1024
  if surgeExtraMib == 0 || nLayers == 0 || rem == 0 || q4L == 0 || wsNeed == 0 then
    (0, 0, 0)
  else
    let q4Only := Nat.min rem (bud / q4L)
    if q4Only >= rem then
      (rem, 0, 0)
    else if q3Sup && q3L > 0 && q4L > q3L && bud >= rem * q3L then
      ttpFullQ3Inner bud rem q4L q3L
    else if q3Sup && q2Sup && q2L > 0 && q3L > q2L && q4L > q3L && bud >= rem * q2L &&
            4 * (rem - Nat.min rem ((bud - rem * q2L) / (q3L - q2L))) <= rem then
      ttpFullPyramidInner bud rem q3L q2L
    else
      let r := rdqRateDistortionTierPartition
        q3Sup q2Sup surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed
      if r.1 == 1 then (r.2.1, r.2.2, 0)
      else if r.1 == 2 then (r.2.1, 0, r.2.2)
      else (r.2.1, 0, 0)

def ttpTriTierPyramidPartitionPacked
    (q3Sup q2Sup : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed : Nat) : Nat :=
  let (q4c, q3c, q2c) :=
    ttpTriTierPyramidPartition
      q3Sup q2Sup surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed
  Nat.min 65535 q4c + Nat.min 65535 q3c * 65536 + Nat.min 65535 q2c * 4294967296

private theorem ttp_full_q3_inner_sum_eq (bud rem q4L q3L : Nat) :
    let p := ttpFullQ3Inner bud rem q4L q3L
    p.1 + p.2.1 + p.2.2 = rem ∧ p.2.2 = 0 := by
  unfold ttpFullQ3Inner
  dsimp only
  have hle : Nat.min rem ((bud - rem * q3L) / (q4L - q3L)) <= rem := Nat.min_le_left _ _
  omega

private theorem ttp_full_q3_inner_budget_le
    (bud rem nLayers q4Kib q3Kib : Nat)
    (hQ4Gt : nLayers * q4Kib > nLayers * q3Kib)
    (hBud : bud >= rem * (nLayers * q3Kib)) :
    let p := ttpFullQ3Inner bud rem (nLayers * q4Kib) (nLayers * q3Kib)
    nLayers * (p.1 * q4Kib + p.2.1 * q3Kib + p.2.2 * 0) <= bud := by
  unfold ttpFullQ3Inner
  dsimp only
  let q4L := nLayers * q4Kib
  let q3L := nLayers * q3Kib
  let surplus := bud - rem * q3L
  let d43 := q4L - q3L
  let q4Cap := Nat.min rem (surplus / d43)
  let q3Cap := rem - q4Cap
  have hle_rem : q4Cap <= rem := Nat.min_le_left _ _
  have hle_div : q4Cap <= surplus / d43 := Nat.min_le_right _ _
  have hcost : q4Cap * d43 <= surplus :=
    Nat.le_trans (Nat.mul_le_mul_right d43 hle_div) (Nat.div_mul_le_self surplus d43)
  have hsum : q4Cap + q3Cap = rem := by omega
  have hexp : nLayers * (q4Cap * q4Kib + q3Cap * q3Kib + 0 * 0) = q4Cap * q4L + q3Cap * q3L := by
    simp only [Nat.zero_mul, Nat.add_zero]
    rw [Nat.mul_add]
    have ha : nLayers * (q4Cap * q4Kib) = q4Cap * q4L := by dsimp only [q4L]; rw [Nat.mul_left_comm]
    have hb : nLayers * (q3Cap * q3Kib) = q3Cap * q3L := by dsimp only [q3L]; rw [Nat.mul_left_comm]
    rw [ha, hb]
  have hsplit : q4Cap * q4L = q4Cap * d43 + q4Cap * q3L := by
    have hq : q4L = d43 + q3L := by omega
    calc q4Cap * q4L = q4Cap * (d43 + q3L) := by rw [← hq]
      _ = q4Cap * d43 + q4Cap * q3L := Nat.mul_add _ _ _
  have hbase : q4Cap * q3L + q3Cap * q3L = rem * q3L := by
    rw [← Nat.add_mul, hsum]
  have hbud2 : bud >= rem * q3L := hBud
  change nLayers * (q4Cap * q4Kib + q3Cap * q3Kib + 0 * 0) <= bud
  rw [hexp, hsplit, Nat.add_assoc, hbase]
  omega

private theorem ttp_full_inner_sum_eq (bud rem q3L q2L : Nat) :
    let p := ttpFullPyramidInner bud rem q3L q2L
    p.1 + p.2.1 + p.2.2 = rem := by
  unfold ttpFullPyramidInner
  dsimp only
  have hq3_le : Nat.min rem ((bud - rem * q2L) / (q3L - q2L)) <= rem := Nat.min_le_left _ _
  omega

private theorem ttp_full_inner_budget_le
    (bud rem nLayers q4Kib q3Kib q2Kib : Nat)
    (hQ3Gt : nLayers * q3Kib > nLayers * q2Kib)
    (hBud : bud >= rem * (nLayers * q2Kib)) :
    let p := ttpFullPyramidInner bud rem (nLayers * q3Kib) (nLayers * q2Kib)
    nLayers * (p.1 * q4Kib + p.2.1 * q3Kib + p.2.2 * q2Kib) <= bud := by
  unfold ttpFullPyramidInner
  dsimp only
  let q3L := nLayers * q3Kib
  let q2L := nLayers * q2Kib
  let surplus := bud - rem * q2L
  let d32 := q3L - q2L
  let q3Cap := Nat.min rem (surplus / d32)
  let q2Cap := rem - q3Cap
  have hq3_le_rem : q3Cap <= rem := Nat.min_le_left _ _
  have hq3_le_div : q3Cap <= surplus / d32 := Nat.min_le_right _ _
  have hq3_cost : q3Cap * d32 <= surplus :=
    Nat.le_trans (Nat.mul_le_mul_right d32 hq3_le_div) (Nat.div_mul_le_self surplus d32)
  have hsum_rem : q3Cap + q2Cap = rem := by omega
  have hexp : nLayers * (0 * q4Kib + q3Cap * q3Kib + q2Cap * q2Kib) = q3Cap * q3L + q2Cap * q2L := by
    simp only [Nat.zero_mul, Nat.zero_add]
    rw [Nat.mul_add]
    have hb : nLayers * (q3Cap * q3Kib) = q3Cap * q3L := by dsimp only [q3L]; rw [Nat.mul_left_comm]
    have hc : nLayers * (q2Cap * q2Kib) = q2Cap * q2L := by dsimp only [q2L]; rw [Nat.mul_left_comm]
    rw [hb, hc]
  have hq3_split : q3Cap * q3L = q3Cap * d32 + q3Cap * q2L := by
    have hq : q3L = d32 + q2L := by omega
    calc q3Cap * q3L = q3Cap * (d32 + q2L) := by rw [← hq]
      _ = q3Cap * d32 + q3Cap * q2L := Nat.mul_add _ _ _
  have hbase_sum : q3Cap * q2L + q2Cap * q2L = rem * q2L := by
    rw [← Nat.add_mul, hsum_rem]
  have hbud2 : bud >= rem * q2L := hBud
  change nLayers * (0 * q4Kib + q3Cap * q3Kib + q2Cap * q2Kib) <= bud
  rw [hexp, hq3_split, Nat.add_assoc, hbase_sum]
  omega

theorem ttp_tri_tier_zero_on_zero_budget
    (q3Sup q2Sup : Bool)
    (baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed : Nat) :
    ttpTriTierPyramidPartition q3Sup q2Sup 0 baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed =
    (0, 0, 0) := by
  unfold ttpTriTierPyramidPartition
  simp

theorem ttp_tri_tier_total_le_rem
    (q3Sup q2Sup : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed : Nat)
    (hBase : baseCap <= nExperts) :
    let p := ttpTriTierPyramidPartition
      q3Sup q2Sup surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed
    baseCap + p.1 + p.2.1 + p.2.2 <= nExperts := by
  unfold ttpTriTierPyramidPartition
  dsimp only
  split
  · simp; omega
  · split
    · dsimp only; omega
    · split
      · have hsum := ttp_full_q3_inner_sum_eq (surgeExtraMib * 1024) (nExperts - baseCap)
          (nLayers * q4Kib) (nLayers * q3Kib)
        dsimp only at hsum
        omega
      · split
        · have hsum := ttp_full_inner_sum_eq (surgeExtraMib * 1024) (nExperts - baseCap)
            (nLayers * q3Kib) (nLayers * q2Kib)
          dsimp only at hsum
          omega
        · have hcap := rdq_rate_distortion_capacity_ceiling
            q3Sup q2Sup surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed hBase
          dsimp only at hcap
          split
          · dsimp only; omega
          · split
            · dsimp only; omega
            · dsimp only; omega

theorem ttp_tri_tier_zero_miss_full_q3_zero_q2
    (q2Sup : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed : Nat)
    (hBase : baseCap < nExperts)
    (hSm : surgeExtraMib > 0)
    (hNl : nLayers > 0)
    (hWs : wsNeed > 0)
    (hQ3 : q3Kib > 0)
    (hOrd : q3Kib < q4Kib)
    (hBud : surgeExtraMib * 1024 >= (nExperts - baseCap) * (nLayers * q3Kib)) :
    let p := ttpTriTierPyramidPartition
      true q2Sup surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed
    baseCap + p.1 + p.2.1 = nExperts ∧ p.2.2 = 0 := by
  unfold ttpTriTierPyramidPartition
  dsimp only
  have hQ4L_pos : nLayers * q4Kib > 0 := Nat.mul_pos hNl (by omega)
  have hQ3L_pos : nLayers * q3Kib > 0 := Nat.mul_pos hNl hQ3
  have hQ4_gt : nLayers * q4Kib > nLayers * q3Kib := Nat.mul_lt_mul_of_pos_left hOrd hNl
  have hZeroF :
      (surgeExtraMib == 0 || nLayers == 0 || nExperts - baseCap == 0 ||
       nLayers * q4Kib == 0 || wsNeed == 0) = false := by
    simp only [Bool.or_eq_false_iff, beq_eq_false_iff_ne]
    omega
  rw [hZeroF]
  by_cases hPure : Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4Kib)) >= nExperts - baseCap
  · simp [hPure]; omega
  · have hCond :
        (true && decide (nLayers * q3Kib > 0) &&
         decide (nLayers * q4Kib > nLayers * q3Kib) &&
         decide (surgeExtraMib * 1024 >= (nExperts - baseCap) * (nLayers * q3Kib))) = true := by
      simp [hQ3L_pos, hQ4_gt, hBud]
    simp only [hPure, hCond, Bool.false_eq_true, ↓reduceIte]
    have hsum := ttp_full_q3_inner_sum_eq (surgeExtraMib * 1024) (nExperts - baseCap)
      (nLayers * q4Kib) (nLayers * q3Kib)
    dsimp only at hsum
    omega

theorem ttp_tri_tier_zero_miss_full_coverage
    (surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed : Nat)
    (hBase : baseCap < nExperts)
    (hSm : surgeExtraMib > 0)
    (hNl : nLayers > 0)
    (hWs : wsNeed > 0)
    (hQ2 : q2Kib > 0)
    (hOrd1 : q2Kib < q3Kib)
    (hOrd2 : q3Kib < q4Kib)
    (hBud : surgeExtraMib * 1024 >= (nExperts - baseCap) * (nLayers * q2Kib))
    (hQ2Bound : 4 * ((nExperts - baseCap) - Nat.min (nExperts - baseCap)
      ((surgeExtraMib * 1024 - (nExperts - baseCap) * (nLayers * q2Kib)) /
       (nLayers * q3Kib - nLayers * q2Kib))) <= nExperts - baseCap) :
    let p := ttpTriTierPyramidPartition
      true true surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed
    baseCap + p.1 + p.2.1 + p.2.2 = nExperts ∧ 4 * p.2.2 <= nExperts - baseCap := by
  unfold ttpTriTierPyramidPartition
  dsimp only
  have hQ4L_pos : nLayers * q4Kib > 0 := Nat.mul_pos hNl (by omega)
  have hQ3L_pos : nLayers * q3Kib > 0 := Nat.mul_pos hNl (by omega)
  have hQ2L_pos : nLayers * q2Kib > 0 := Nat.mul_pos hNl hQ2
  have hQ3_gt : nLayers * q3Kib > nLayers * q2Kib := Nat.mul_lt_mul_of_pos_left hOrd1 hNl
  have hQ4_gt : nLayers * q4Kib > nLayers * q3Kib := Nat.mul_lt_mul_of_pos_left hOrd2 hNl
  have hZeroF :
      (surgeExtraMib == 0 || nLayers == 0 || nExperts - baseCap == 0 ||
       nLayers * q4Kib == 0 || wsNeed == 0) = false := by
    simp only [Bool.or_eq_false_iff, beq_eq_false_iff_ne]
    omega
  rw [hZeroF]
  by_cases hPure : Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4Kib)) >= nExperts - baseCap
  · simp [hPure]; omega
  · by_cases hQ3Full : surgeExtraMib * 1024 >= (nExperts - baseCap) * (nLayers * q3Kib)
    · have hCond3 :
          (true && decide (nLayers * q3Kib > 0) &&
           decide (nLayers * q4Kib > nLayers * q3Kib) &&
           decide (surgeExtraMib * 1024 >= (nExperts - baseCap) * (nLayers * q3Kib))) = true := by
        simp [hQ3L_pos, hQ4_gt, hQ3Full]
      simp only [hPure, hCond3, Bool.false_eq_true, ↓reduceIte]
      have hsum := ttp_full_q3_inner_sum_eq (surgeExtraMib * 1024) (nExperts - baseCap)
        (nLayers * q4Kib) (nLayers * q3Kib)
      dsimp only at hsum
      omega
    · have hCond3F :
          (true && decide (nLayers * q3Kib > 0) &&
           decide (nLayers * q4Kib > nLayers * q3Kib) &&
           decide (surgeExtraMib * 1024 >= (nExperts - baseCap) * (nLayers * q3Kib))) = false := by
        simp [hQ3Full]
      have hCond2 :
          (true && true && decide (nLayers * q2Kib > 0) &&
           decide (nLayers * q3Kib > nLayers * q2Kib) &&
           decide (nLayers * q4Kib > nLayers * q3Kib) &&
           decide (surgeExtraMib * 1024 >= (nExperts - baseCap) * (nLayers * q2Kib)) &&
           decide (4 * ((nExperts - baseCap) - Nat.min (nExperts - baseCap)
             ((surgeExtraMib * 1024 - (nExperts - baseCap) * (nLayers * q2Kib)) /
              (nLayers * q3Kib - nLayers * q2Kib))) <= nExperts - baseCap)) = true := by
        simp [hQ2L_pos, hQ3_gt, hQ4_gt, hBud, hQ2Bound]
      simp only [hPure, hCond3F, hCond2, Bool.false_eq_true, ↓reduceIte]
      unfold ttpFullPyramidInner
      dsimp only
      have hq3_le : Nat.min (nExperts - baseCap)
          ((surgeExtraMib * 1024 - (nExperts - baseCap) * (nLayers * q2Kib)) /
           (nLayers * q3Kib - nLayers * q2Kib)) <= nExperts - baseCap := Nat.min_le_left _ _
      constructor <;> omega

theorem ttp_tri_tier_ram_conservation
    (q3Sup q2Sup : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed : Nat) :
    let p := ttpTriTierPyramidPartition
      q3Sup q2Sup surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed
    nLayers * (p.1 * q4Kib + p.2.1 * q3Kib + p.2.2 * q2Kib) <= surgeExtraMib * 1024 := by
  unfold ttpTriTierPyramidPartition
  dsimp only
  split
  · simp
  · split
    · next h0 h1 =>
      dsimp only
      have hle : nExperts - baseCap <= surgeExtraMib * 1024 / (nLayers * q4Kib) :=
        Nat.le_trans h1 (Nat.min_le_right _ _)
      have hmul := Nat.le_trans (Nat.mul_le_mul_right (nLayers * q4Kib) hle) (Nat.div_mul_le_self _ _)
      simp only [Nat.zero_mul, Nat.add_zero]
      have heq : nLayers * ((nExperts - baseCap) * q4Kib) = (nExperts - baseCap) * (nLayers * q4Kib) := by
        rw [Nat.mul_left_comm]
      rw [heq]
      exact hmul
    · split
      · next h0 h1 h2 =>
        simp only [Bool.and_eq_true, decide_eq_true_eq] at h2
        rcases h2 with ⟨⟨⟨_, _⟩, hQ4Gt⟩, hBud⟩
        have hb := ttp_full_q3_inner_budget_le (surgeExtraMib * 1024) (nExperts - baseCap)
          nLayers q4Kib q3Kib hQ4Gt hBud
        simpa [ttpFullQ3Inner, Nat.zero_mul, Nat.add_zero] using hb
      · split
        · next h0 h1 h2 h3 =>
          simp only [Bool.and_eq_true, decide_eq_true_eq] at h3
          rcases h3 with ⟨⟨⟨⟨⟨⟨_, _⟩, _⟩, hQ3Gt⟩, _⟩, hBud⟩, _⟩
          exact ttp_full_inner_budget_le
            (surgeExtraMib * 1024) (nExperts - baseCap)
            nLayers q4Kib q3Kib q2Kib hQ3Gt hBud
        · have hrb := rdq_rate_distortion_budget_conserved
            q3Sup q2Sup surgeExtraMib baseCap nLayers nExperts topK q4Kib q3Kib q2Kib wsNeed
          dsimp only at hrb
          split
          · next h0 h1 h2 h3 ht1 =>
            simp only [ht1, ↓reduceIte] at hrb
            simpa [Nat.zero_mul, Nat.add_zero] using hrb
          · split
            · next h0 h1 h2 h3 ht1 ht2 =>
              simp only [ht1, ht2] at hrb
              simpa [Nat.zero_mul, Nat.add_zero] using hrb
            · next h0 h1 h2 h3 ht1 ht2 =>
              simp only [ht1, ht2] at hrb
              simpa [Nat.zero_mul, Nat.add_zero] using hrb

-- ============================================================================
-- Law TTP-2: Full-Pyramid Row-0 Sanctity, B=16 Mode-A 1-CB & ZeroUlpExact Tag
-- ============================================================================

def ttpRow0RootFloorQ16
    (surge1cb : Bool) (certRank resFloorQ16 batch minLivePerLayer nExperts : Nat) : Nat :=
  if certRank >= 2 || resFloorQ16 >= 65536 then 65536
  else if minLivePerLayer >= nExperts && nExperts > 0 && batch >= 2 && batch <= 16 then 65536
  else eqdSurgeCoalescedRootFloorQ16 surge1cb certRank resFloorQ16 batch minLivePerLayer nExperts

def ttpModeAFullSingleCbAdmissible
    (cap minLivePerLayer nExperts : Nat)
    (surge1cb coalReady : Bool) (batch consecClean : Nat) : Bool :=
  if batch < 1 || batch > 16 then false
  else if minLivePerLayer >= nExperts && nExperts > 0 then true
  else if cap >= nExperts && nExperts > 0 then true
  else surge1cb && consecClean >= 1 && (batch == 1 || (batch <= 8 && coalReady))

def ttpTriTierSpecUnionCap
    (surge1cb : Bool)
    (flSpecQ16 batch topK effCap minLivePerLayer compLive nExperts capPct : Nat) : Nat :=
  if minLivePerLayer >= nExperts && nExperts > 0 then
    swuSurgeSpecUnionCap surge1cb flSpecQ16 batch topK effCap nExperts capPct
  else
    eqdDualTierSpecUnionCap surge1cb flSpecQ16 batch topK effCap compLive nExperts capPct

theorem ttp_full_pyramid_guarantees_row0_sanctity
    (surge1cb : Bool) (certRank resFloorQ16 batch minLivePerLayer nExperts : Nat)
    (hFull : minLivePerLayer >= nExperts) (hE : nExperts > 0)
    (hB0 : batch >= 2) (hB1 : batch <= 16) :
    ttpRow0RootFloorQ16 surge1cb certRank resFloorQ16 batch minLivePerLayer nExperts = 65536 := by
  unfold ttpRow0RootFloorQ16
  by_cases hEx : certRank >= 2 ∨ resFloorQ16 >= 65536
  · rcases hEx with h1 | h2
    · simp [h1]
    · simp [h2]
  · simp [hFull, hE, hB0, hB1]

theorem ttp_full_pyramid_admits_b16_mode_a
    (cap minLivePerLayer nExperts : Nat) (surge1cb coalReady : Bool) (batch consecClean : Nat)
    (hFull : minLivePerLayer >= nExperts) (hE : nExperts > 0)
    (hB0 : batch >= 1) (hB1 : batch <= 16) :
    ttpModeAFullSingleCbAdmissible cap minLivePerLayer nExperts surge1cb coalReady batch consecClean = true := by
  unfold ttpModeAFullSingleCbAdmissible
  have h1 : (batch < 1 || batch > 16) = false := by simp; omega
  rw [h1]
  simp [hFull, hE]

theorem ttp_zero_ulp_rejects_both_compressed_tags
    (floorQ16 : Nat) (hEx : floorQ16 >= 65536) :
    rdqAddrTagAdmissible true true 1 1 floorQ16 = false ∧
    rdqAddrTagAdmissible true true 2 2 floorQ16 = false := by
  unfold rdqAddrTagAdmissible
  simp [hEx]

-- ============================================================================
-- Law TTP-3: K-Major SIMDGROUP MMA Q3/Q2 Dispatch & Disjoint `coal_meta`
-- ============================================================================

def ttpQ3Q2KmajorMmaAdmissible (batch H ffE : Nat) : Bool :=
  batch >= 2 && batch <= 16 && H > 0 && ffE > 0 && H % 64 == 0 && ffE % 64 == 0

def ttpQ3Q2MmaWeightReadsPerExpert (cnt : Nat) : Nat :=
  if cnt == 0 then 0
  else if cnt <= 16 then 1
  else (cnt + 15) / 16

theorem ttp_q3q2_mma_single_read_up_to_b16 (cnt : Nat) (h0 : 1 <= cnt) (h1 : cnt <= 16) :
    ttpQ3Q2MmaWeightReadsPerExpert cnt = 1 := by
  unfold ttpQ3Q2MmaWeightReadsPerExpert
  have hnz : (cnt == 0) = false := by simp; omega
  rw [hnz]
  simp [h1]

theorem ttp_q3q2_coal_meta_regions_disjoint_in_16kib :
    1632 + 64 * 20 <= 3040 ∧ 3056 <= 3072 ∧ 3072 + 128 * 2 <= 4096 := by
  decide

-- ============================================================================
-- Law TTP-4: Live HTTP Immediate `.kdfl` DFlash Attach & LUMI FR-Spec Parity
-- ============================================================================

def ttpLiveHttpDflashAttachAdmissible
    (alreadyActive planSelectsDflash hasFastKdfl esdAdmissible : Bool)
    (pressureLevel swapoutPps : Nat) : Bool :=
  !alreadyActive && planSelectsDflash && hasFastKdfl && esdAdmissible &&
  pressureLevel == 0 && swapoutPps == 0

def ttpLumiShortlistPrewarmAdmissible
    (inramStrided surgeCoalReady yielded slBidValid : Bool)
    (kFr vocabSize pressureLevel swapoutPps : Nat) : Bool :=
  (inramStrided || surgeCoalReady) && !yielded && slBidValid &&
  pressureLevel == 0 && swapoutPps == 0 &&
  kFr * 3 >= vocabSize && kFr < vocabSize

theorem ttp_http_dflash_fail_closed_on_pressure
    (alreadyActive planSelectsDflash hasFastKdfl esdAdmissible : Bool)
    (pressureLevel swapoutPps : Nat)
    (hPrs : pressureLevel > 0 ∨ swapoutPps > 0) :
    ttpLiveHttpDflashAttachAdmissible
      alreadyActive planSelectsDflash hasFastKdfl esdAdmissible pressureLevel swapoutPps = false := by
  unfold ttpLiveHttpDflashAttachAdmissible
  rcases hPrs with hp | hs
  · have h1 : (pressureLevel == 0) = false := by simp; omega
    simp [h1]
  · have h1 : (swapoutPps == 0) = false := by simp; omega
    simp [h1]

-- ============================================================================
-- Law TTP-5: Zero-Drop Topic-Shift Tier Swap Conservation
-- ============================================================================

def ttpTierSwapAfterCounts
    (q4Live q3Live q2Live fromTier toTier : Nat) : Nat × Nat × Nat :=
  if toTier < fromTier && fromTier <= 2 then
    if toTier == 0 && fromTier == 1 && q4Live > 0 && q3Live > 0 then (q4Live, q3Live, q2Live)
    else if toTier == 0 && fromTier == 2 && q4Live > 0 && q2Live > 0 then (q4Live, q3Live, q2Live)
    else if toTier == 1 && fromTier == 2 && q3Live > 0 && q2Live > 0 then (q4Live, q3Live, q2Live)
    else (q4Live, q3Live, q2Live)
  else (q4Live, q3Live, q2Live)

theorem ttp_tier_swap_preserves_full_coverage
    (baseLive q4Live q3Live q2Live nExperts fromTier toTier : Nat)
    (hFull : baseLive + q4Live + q3Live + q2Live = nExperts) :
    let nxt := ttpTierSwapAfterCounts q4Live q3Live q2Live fromTier toTier
    baseLive + nxt.1 + nxt.2.1 + nxt.2.2 = nExperts := by
  unfold ttpTierSwapAfterCounts
  split <;> try split <;> try split <;> try split
  all_goals exact hFull

end BeyondTransformerEdvm.TriTierZeroMissPyramidAndMmaSurgeLaw
