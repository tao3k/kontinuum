import LeanPoo.Verification.AlgorithmicRefutation
import BeyondTransformerEdvm.SurgeWaveUnionDagAndMidturnBlitLaw

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Constitution for Elastic Dual-Tier (`Q4` Hot Core + `Q2_0_OPT` Warm Tail)
Quantized Surge, Bit-63 Zero-ULP-Isolated Indirect Dispatch, Retained-Turn
Dynamic Surge Expansion, Protected-Span Asymmetric Anti-Cliff, and Dual-Tier
Speculative Wave-Union Fidelity (`EQD-1..EQD-5`).

Pure Lean 4 stdlib (zero Mathlib, zero `sorry`, zero custom axioms).
Mirrored 1-to-1 by:
  - `runtime/wavefront/features/elastic-wavefront-moe/elastic-q2-dual-tier-policy.ss`
  - `dev/proofs/cbmc/elastic-q2-dual-tier-surge-c11/harness.c`
  - `dev/proofs/lean/BeyondTransformerEdvm/DomainEquivalenceOracle.lean`
-/

namespace BeyondTransformerEdvm.ElasticQ2DualTierSurgeLaw

open LeanPoo.Verification
open BeyondTransformerEdvm.SurgeWaveUnionDagAndMidturnBlitLaw

-- ============================================================================
-- Law EQD-1: Shannon Water-Filling Dual-Tier (`Q4` + `Q2_0_OPT`) Surge Partition
-- ============================================================================

def eqdDualTierSurgePartition
    (q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib : Nat) : Nat × Nat :=
  let remExp     := nExperts - baseCap
  let q4LayerKib := nLayers * q4SliceKib
  let q2LayerKib := nLayers * q2SliceKib
  let budgetKib  := surgeExtraMib * 1024
  if surgeExtraMib == 0 || nLayers == 0 || remExp == 0 || q4LayerKib == 0 then
    (0, 0)
  else
    let q4Only := Nat.min remExp (budgetKib / q4LayerKib)
    if !q2Supported || q2LayerKib == 0 || q2LayerKib >= q4LayerKib || q4Only >= remExp then
      (q4Only, 0)
    else
      let q4Half    := (budgetKib * 50 / 100) / q4LayerKib
      let q4CoreMin := Nat.min q4Only (Nat.min remExp (Nat.max 1 topK))
      let q4Init    := Nat.min q4Only (Nat.max q4Half q4CoreMin)
      let remKib0   := budgetKib - q4Init * q4LayerKib
      let q2Init    := Nat.min (remExp - q4Init) (remKib0 / q2LayerKib)
      let usedKib   := q4Init * q4LayerKib + q2Init * q2LayerKib
      let spareKib  := budgetKib - usedKib
      let diffKib   := q4LayerKib - q2LayerKib
      let upg       := if q4Init + q2Init >= remExp && diffKib > 0
                       then Nat.min q2Init (spareKib / diffKib)
                       else 0
      (q4Init + upg, q2Init - upg)

def eqdDualTierSurgePartitionPacked
    (q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib : Nat) : Nat :=
  let p := eqdDualTierSurgePartition
             q2Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib
  Nat.min 65535 p.1 + Nat.min 65535 p.2 * 65536

theorem eqd_dual_tier_zero_budget_empty
    (q2Supported : Bool) (baseCap nLayers nExperts topK q4SliceKib q2SliceKib : Nat) :
    eqdDualTierSurgePartition q2Supported 0 baseCap nLayers nExperts topK q4SliceKib q2SliceKib = (0, 0) := by
  unfold eqdDualTierSurgePartition
  simp

theorem eqd_dual_tier_exact_ram_conservation
    (q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib : Nat) :
    let p := eqdDualTierSurgePartition
               q2Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib
    p.1 * (nLayers * q4SliceKib) + p.2 * (nLayers * q2SliceKib) <= surgeExtraMib * 1024 := by
  dsimp only [eqdDualTierSurgePartition]
  by_cases h0 : (surgeExtraMib == 0 || nLayers == 0 || nExperts - baseCap == 0 || nLayers * q4SliceKib == 0) = true
  · simp only [h0, ↓reduceIte]; simp
  · simp only [h0, Bool.false_eq_true, ↓reduceIte]
    by_cases h1 : (!q2Supported || nLayers * q2SliceKib == 0 ||
                   decide (nLayers * q2SliceKib >= nLayers * q4SliceKib) ||
                   decide (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) >= nExperts - baseCap)) = true
    · simp only [h1, ↓reduceIte]
      have ha : Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib))
                <= surgeExtraMib * 1024 / (nLayers * q4SliceKib) := Nat.min_le_right _ _
      have hb := Nat.mul_le_mul_right (nLayers * q4SliceKib) ha
      have hc := Nat.div_mul_le_self (surgeExtraMib * 1024) (nLayers * q4SliceKib)
      omega
    · simp only [h1, Bool.false_eq_true, ↓reduceIte]
      have hq2Lt : nLayers * q2SliceKib < nLayers * q4SliceKib := by
        simp only [Bool.or_eq_true, Bool.not_eq_true', beq_iff_eq, decide_eq_true_eq] at h1
        omega
      let remE := nExperts - baseCap
      let q4L  := nLayers * q4SliceKib
      let q2L  := nLayers * q2SliceKib
      let bud  := surgeExtraMib * 1024
      let q4Only := Nat.min remE (bud / q4L)
      let q4Init := Nat.min q4Only (Nat.max ((bud * 50 / 100) / q4L) (Nat.min q4Only (Nat.min remE (Nat.max 1 topK))))
      have hq4InitLeBud : q4Init * q4L <= bud := by
        have ha : q4Init <= q4Only := Nat.min_le_left _ _
        have hb : q4Only <= bud / q4L := Nat.min_le_right _ _
        have hc := Nat.mul_le_mul_right q4L (Nat.le_trans ha hb)
        have hd := Nat.div_mul_le_self bud q4L
        omega
      let remKib0 := bud - q4Init * q4L
      let q2Init  := Nat.min (remE - q4Init) (remKib0 / q2L)
      have hq2InitLeRem : q2Init * q2L <= remKib0 := by
        have ha : q2Init <= remKib0 / q2L := Nat.min_le_right _ _
        have hb := Nat.mul_le_mul_right q2L ha
        have hc := Nat.div_mul_le_self remKib0 q2L
        omega
      let usedKib  := q4Init * q4L + q2Init * q2L
      let spareKib := bud - usedKib
      let diffKib  := q4L - q2L
      let upg := if (decide (q4Init + q2Init >= remE) && decide (diffKib > 0)) = true
                 then Nat.min q2Init (spareKib / diffKib) else 0
      have hUpgLeQ2 : upg <= q2Init := by
        dsimp only [upg]
        split
        · exact Nat.min_le_left _ _
        · omega
      have hUpgDiffLeSpare : upg * diffKib <= spareKib := by
        dsimp only [upg]
        split
        · have ha : Nat.min q2Init (spareKib / diffKib) <= spareKib / diffKib := Nat.min_le_right _ _
          have hb := Nat.mul_le_mul_right diffKib ha
          have hc := Nat.div_mul_le_self spareKib diffKib
          omega
        · simp
      have hEq : (q4Init + upg) * q4L + (q2Init - upg) * q2L = usedKib + upg * diffKib := by
        have ha : (q4Init + upg) * q4L = q4Init * q4L + upg * q4L := Nat.add_mul _ _ _
        have hb : (q2Init - upg) * q2L = q2Init * q2L - upg * q2L := Nat.sub_mul _ _ _
        have hc : upg * q2L <= q2Init * q2L := Nat.mul_le_mul_right q2L hUpgLeQ2
        have hd : upg * diffKib = upg * q4L - upg * q2L := Nat.mul_sub_left_distrib upg q4L q2L
        have he : upg * q2L <= upg * q4L := Nat.mul_le_mul_left upg (Nat.le_of_lt hq2Lt)
        omega
      change (q4Init + upg) * q4L + (q2Init - upg) * q2L <= bud
      omega

theorem eqd_dual_tier_no_expert_overflow
    (q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib : Nat)
    (hBase : baseCap <= nExperts) :
    let p := eqdDualTierSurgePartition
               q2Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib
    baseCap + p.1 + p.2 <= nExperts := by
  dsimp only [eqdDualTierSurgePartition]
  by_cases h0 : (surgeExtraMib == 0 || nLayers == 0 || nExperts - baseCap == 0 || nLayers * q4SliceKib == 0) = true
  · simp only [h0, ↓reduceIte]; omega
  · simp only [h0, Bool.false_eq_true, ↓reduceIte]
    by_cases h1 : (!q2Supported || nLayers * q2SliceKib == 0 ||
                   decide (nLayers * q2SliceKib >= nLayers * q4SliceKib) ||
                   decide (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) >= nExperts - baseCap)) = true
    · simp only [h1, ↓reduceIte]
      have ha : Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) <= nExperts - baseCap := Nat.min_le_left _ _
      omega
    · simp only [h1, Bool.false_eq_true, ↓reduceIte]
      let remE := nExperts - baseCap
      let q4L  := nLayers * q4SliceKib
      let q2L  := nLayers * q2SliceKib
      let bud  := surgeExtraMib * 1024
      let q4Only := Nat.min remE (bud / q4L)
      let q4Init := Nat.min q4Only (Nat.max ((bud * 50 / 100) / q4L) (Nat.min q4Only (Nat.min remE (Nat.max 1 topK))))
      have hq4LeRem : q4Init <= remE := Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_left _ _)
      let q2Init := Nat.min (remE - q4Init) ((bud - q4Init * q4L) / q2L)
      have hq2Le : q2Init <= remE - q4Init := Nat.min_le_left _ _
      let upg := if (decide (q4Init + q2Init >= remE) && decide (q4L - q2L > 0)) = true
                 then Nat.min q2Init ((bud - (q4Init * q4L + q2Init * q2L)) / (q4L - q2L)) else 0
      have hUpgLe : upg <= q2Init := by
        dsimp only [upg]
        split
        · exact Nat.min_le_left _ _
        · omega
      change baseCap + (q4Init + upg) + (q2Init - upg) <= nExperts
      omega

theorem eqd_dual_tier_dominates_q4_only_capacity
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib : Nat)
    (hQ2Pos : 0 < q2SliceKib) (hQ2Lt : q2SliceKib < q4SliceKib) :
    let p := eqdDualTierSurgePartition
               true surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib
    let q4Only := if surgeExtraMib == 0 || nLayers == 0 || nExperts - baseCap == 0 || nLayers * q4SliceKib == 0
                  then 0 else Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib))
    q4Only <= p.1 + p.2 := by
  dsimp only [eqdDualTierSurgePartition]
  by_cases h0 : (surgeExtraMib == 0 || nLayers == 0 || nExperts - baseCap == 0 || nLayers * q4SliceKib == 0) = true
  · simp only [h0, ↓reduceIte]; simp
  · simp only [h0, Bool.false_eq_true, ↓reduceIte]
    have hnlPos : 0 < nLayers := by
      simp only [Bool.or_eq_true, beq_iff_eq] at h0
      omega
    by_cases h1 : (!true || nLayers * q2SliceKib == 0 ||
                   decide (nLayers * q2SliceKib >= nLayers * q4SliceKib) ||
                   decide (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) >= nExperts - baseCap)) = true
    · simp only [h1, ↓reduceIte]; omega
    · simp only [h1, Bool.false_eq_true, ↓reduceIte]
      let remE := nExperts - baseCap
      let q4L  := nLayers * q4SliceKib
      let q2L  := nLayers * q2SliceKib
      let bud  := surgeExtraMib * 1024
      let q4Only := Nat.min remE (bud / q4L)
      let q4Init := Nat.min q4Only (Nat.max ((bud * 50 / 100) / q4L) (Nat.min q4Only (Nat.min remE (Nat.max 1 topK))))
      let remKib0 := bud - q4Init * q4L
      let q2Init := Nat.min (remE - q4Init) (remKib0 / q2L)
      let upg := if (decide (q4Init + q2Init >= remE) && decide (q4L - q2L > 0)) = true
                 then Nat.min q2Init ((bud - (q4Init * q4L + q2Init * q2L)) / (q4L - q2L)) else 0
      have hUpgLe : upg <= q2Init := by
        dsimp only [upg]
        split
        · exact Nat.min_le_left _ _
        · omega
      have hq4LeOnly : q4Init <= q4Only := Nat.min_le_left _ _
      have hq4LeRem : q4Init <= remE := Nat.le_trans hq4LeOnly (Nat.min_le_left _ _)
      have hq2LPos : 0 < q2L := Nat.mul_pos hnlPos hQ2Pos
      have hq2LLt : q2L < q4L := Nat.mul_lt_mul_of_pos_left hQ2Lt hnlPos
      have hSum : q4Only <= q4Init + q2Init := by
        by_cases hMin : remE - q4Init <= remKib0 / q2L
        · have hEq : q2Init = remE - q4Init := Nat.min_eq_left hMin
          have hOnlyLeRem : q4Only <= remE := Nat.min_le_left _ _
          omega
        · have hEq : q2Init = remKib0 / q2L := Nat.min_eq_right (Nat.le_of_not_le hMin)
          have hDivGe : remKib0 / q4L <= remKib0 / q2L :=
            Nat.div_le_div_left (Nat.le_of_lt hq2LLt) hq2LPos
          have hq4InitBud : q4Init * q4L <= bud := by
            have hb : q4Only <= bud / q4L := Nat.min_le_right _ _
            have hmul := Nat.mul_le_mul_right q4L (Nat.le_trans hq4LeOnly hb)
            have hd := Nat.div_mul_le_self bud q4L
            omega
          have hq4LPos : 0 < q4L := by omega
          have hRemDiv : q4Init + remKib0 / q4L = bud / q4L := by
            have hStep : q4Init * q4L + remKib0 = bud := by omega
            have h1' : (q4L * q4Init + remKib0) / q4L = q4Init + remKib0 / q4L := by
              rw [Nat.mul_add_div hq4LPos]
            have h2' : q4L * q4Init + remKib0 = bud := by rw [Nat.mul_comm]; exact hStep
            rw [← h1', h2']
          have hOnlyLeDiv : q4Only <= bud / q4L := Nat.min_le_right _ _
          omega
      change q4Only <= (q4Init + upg) + (q2Init - upg)
      omega

theorem eqd_dual_tier_exact_q4_when_full_fits
    (q2Supported : Bool)
    (surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib : Nat)
    (hFits : nExperts - baseCap <= surgeExtraMib * 1024 / (nLayers * q4SliceKib)) :
    (eqdDualTierSurgePartition
      q2Supported surgeExtraMib baseCap nLayers nExperts topK q4SliceKib q2SliceKib).2 = 0 := by
  dsimp only [eqdDualTierSurgePartition]
  by_cases h0 : (surgeExtraMib == 0 || nLayers == 0 || nExperts - baseCap == 0 || nLayers * q4SliceKib == 0) = true
  · simp only [h0, ↓reduceIte]
  · simp only [h0, Bool.false_eq_true, ↓reduceIte]
    have hMin : Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) = nExperts - baseCap :=
      Nat.min_eq_left hFits
    have h1 : (!q2Supported || nLayers * q2SliceKib == 0 ||
               decide (nLayers * q2SliceKib >= nLayers * q4SliceKib) ||
               decide (Nat.min (nExperts - baseCap) (surgeExtraMib * 1024 / (nLayers * q4SliceKib)) >= nExperts - baseCap)) = true := by
      rw [hMin]
      simp
    simp only [h1, ↓reduceIte]

-- ============================================================================
-- Law EQD-2: Bit-63 Zero-ULP Exact Isolation & Dual-Tier Mid-Turn Blit Routing
-- ============================================================================

def eqdTaggedAddrAdmissible (addrNonZero addrIsQ2 : Bool) (floorQ16 : Nat) : Bool :=
  if floorQ16 >= 65536 then
    addrNonZero && !addrIsQ2
  else
    addrNonZero

theorem eqd_zero_ulp_never_admits_q2
    (addrNonZero : Bool) (floorQ16 : Nat) (hExact : floorQ16 >= 65536) :
    eqdTaggedAddrAdmissible addrNonZero true floorQ16 = false := by
  unfold eqdTaggedAddrAdmissible
  have h : decide (floorQ16 >= 65536) = true := decide_eq_true hExact
  simp [h]

theorem eqd_relaxed_admits_live_q2
    (floorQ16 : Nat) (hRel : floorQ16 < 65536) :
    eqdTaggedAddrAdmissible true true floorQ16 = true := by
  unfold eqdTaggedAddrAdmissible
  have h : decide (floorQ16 >= 65536) = false := decide_eq_false (by omega)
  simp [h]

/-- Mid-turn Dual-Tier Tier-2 promotion router:
    `0 = NOOP`, `1 = BLIT_Q4_FREE`, `2 = BLIT_Q4_REPLACE_DEMOTE_Q2`,
    `3 = REQUANT_T2_TO_Q2_FREE`, `4 = REQUANT_T2_TO_Q2_REPLACE_COLD`. -/
def eqdMidturnDualTierBlitAction
    (slabClosed isPrefill inTier1 inQ4Surge inQ2Surge t2Inflight : Bool)
    (certRank batch pressureLevel swapoutPps
     q4Cap q4Live q2Cap q2Live
     t2Slot stageCap t2GpuEp compEp
     waveBlits maxWaveBlits candAff q4VicAff q2VicAff hystPct : Nat) : Nat :=
  if slabClosed || isPrefill || inTier1 || inQ4Surge || t2Inflight ||
     batch < 1 || batch > 8 ||
     pressureLevel > 0 || swapoutPps > 0 ||
     t2Slot >= stageCap || compEp < t2GpuEp ||
     waveBlits >= maxWaveBlits then
    0
  else if q4Cap > 0 && q4Live < q4Cap then
    1
  else if !inQ2Surge && certRank < 2 && q2Cap > 0 && q2Live < q2Cap then
    3
  else if q4Cap >= 8 && waveBlits < Nat.min 2 maxWaveBlits &&
          candAff > 0 && candAff * 100 >= q4VicAff * (100 + hystPct) then
    2
  else if !inQ2Surge && certRank < 2 && q2Cap >= 8 &&
          waveBlits < Nat.min 2 maxWaveBlits &&
          candAff > 0 && candAff * 100 >= q2VicAff * (100 + hystPct) then
    4
  else
    0

theorem eqd_midturn_zero_ulp_never_requants_q2
    (slabClosed isPrefill inTier1 inQ4Surge inQ2Surge t2Inflight : Bool)
    (certRank batch pressureLevel swapoutPps
     q4Cap q4Live q2Cap q2Live
     t2Slot stageCap t2GpuEp compEp
     waveBlits maxWaveBlits candAff q4VicAff q2VicAff hystPct : Nat)
    (hExact : certRank >= 2) :
    let act := eqdMidturnDualTierBlitAction
                 slabClosed isPrefill inTier1 inQ4Surge inQ2Surge t2Inflight
                 certRank batch pressureLevel swapoutPps
                 q4Cap q4Live q2Cap q2Live
                 t2Slot stageCap t2GpuEp compEp
                 waveBlits maxWaveBlits candAff q4VicAff q2VicAff hystPct
    act != 3 && act != 4 := by
  dsimp only
  unfold eqdMidturnDualTierBlitAction
  have hc : decide (certRank < 2) = false := decide_eq_false (by omega)
  simp only [hc, Bool.and_false, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
  split
  · decide
  · split
    · decide
    · split <;> decide

theorem eqd_midturn_pressure_zero_action
    (slabClosed isPrefill inTier1 inQ4Surge inQ2Surge t2Inflight : Bool)
    (certRank batch pressureLevel swapoutPps
     q4Cap q4Live q2Cap q2Live
     t2Slot stageCap t2GpuEp compEp
     waveBlits maxWaveBlits candAff q4VicAff q2VicAff hystPct : Nat)
    (hPrs : pressureLevel > 0 ∨ swapoutPps > 0) :
    eqdMidturnDualTierBlitAction
      slabClosed isPrefill inTier1 inQ4Surge inQ2Surge t2Inflight
      certRank batch pressureLevel swapoutPps
      q4Cap q4Live q2Cap q2Live
      t2Slot stageCap t2GpuEp compEp
      waveBlits maxWaveBlits candAff q4VicAff q2VicAff hystPct = 0 := by
  unfold eqdMidturnDualTierBlitAction
  rcases hPrs with hp | hs
  · have h : decide (pressureLevel > 0) = true := decide_eq_true hp
    simp [h]
  · have h : decide (swapoutPps > 0) = true := decide_eq_true hs
    simp [h]

-- ============================================================================
-- Law EQD-3: Retained-Turn Dynamic Dual-Tier Surge Expansion Hysteresis
-- ============================================================================

/-- `0 = CONTRACT_OR_NOOP`, `1 = IN_PLACE_REFRESH`, `2 = EXPAND_REMOUNT`. -/
def eqdRetainedSurgeResizeAction
    (slabClosed activeSurge : Bool)
    (pressureLevel swapoutPps curTotalCap wantTotalCap : Nat) : Nat :=
  if slabClosed || pressureLevel > 0 || swapoutPps > 0 || wantTotalCap == 0 then
    0
  else if !activeSurge then
    2
  else if wantTotalCap >= curTotalCap + Nat.max 8 (curTotalCap / 4) then
    2
  else
    1

theorem eqd_retained_resize_pressure_fail_closed
    (slabClosed activeSurge : Bool)
    (pressureLevel swapoutPps curTotalCap wantTotalCap : Nat)
    (h : slabClosed = true ∨ pressureLevel > 0 ∨ swapoutPps > 0) :
    eqdRetainedSurgeResizeAction slabClosed activeSurge pressureLevel swapoutPps curTotalCap wantTotalCap = 0 := by
  unfold eqdRetainedSurgeResizeAction
  rcases h with h1 | h2 | h3
  · simp [h1]
  · have hp : decide (pressureLevel > 0) = true := decide_eq_true h2
    simp [hp]
  · have hs : decide (swapoutPps > 0) = true := decide_eq_true h3
    simp [hs]

theorem eqd_retained_resize_small_delta_no_thrash
    (curTotalCap wantTotalCap : Nat)
    (hw : wantTotalCap > 0) (hSmall : wantTotalCap < curTotalCap + Nat.max 8 (curTotalCap / 4)) :
    eqdRetainedSurgeResizeAction false true 0 0 curTotalCap wantTotalCap = 1 := by
  unfold eqdRetainedSurgeResizeAction
  have h1 : (wantTotalCap == 0) = false := beq_false_of_ne (by omega)
  simp [h1]
  exact hSmall

-- ============================================================================
-- Law EQD-4: Protected-Span Asymmetric Anti-Cliff on Dual-Tier Partial Surge
-- ============================================================================

def eqdPartialSurgeSpanCertOverrideAdmissible
    (asymRootExact partialSurge : Bool) (callerFloorRank : Nat) : Bool :=
  asymRootExact && partialSurge && callerFloorRank < 2

def eqdProtectedSpanCertNextState
    (curGovRank callerFloorRank calmDwell : Nat)
    (inProtectedSpan fresh : Bool)
    (hMbits marginMilli : Nat) : Nat × Nat × Nat :=
  let c := Nat.min 2 curGovRank
  let f := Nat.min 2 callerFloorRank
  if !fresh then
    (2, 2, 0)
  else if inProtectedSpan then
    if hMbits > 1800 || marginMilli < 750 then
      let tgt := Nat.max f 1
      (tgt, tgt, 0)
    else if hMbits > 1500 || marginMilli < 1000 then
      let tgt := Nat.max f c
      (tgt, tgt, 0)
    else if c <= f then
      (f, f, calmDwell + 1)
    else if calmDwell >= 1 then
      let nxt := Nat.max f (c - 1)
      (nxt, nxt, 0)
    else
      (c, Nat.max f c, calmDwell + 1)
  else
    if hMbits > 3500 || marginMilli < 250 then
      let tgt := Nat.max f 1
      (tgt, tgt, 0)
    else if hMbits > 2500 then
      if c == 2 && hMbits + 250 <= 3500 then
        if calmDwell >= 1 then
          let tgt := Nat.max f 1
          (tgt, tgt, 0)
        else
          (2, 2, calmDwell + 1)
      else
        let tgt := Nat.max f c
        (tgt, tgt, 0)
    else if c <= f then
      (f, f, calmDwell + 1)
    else if (c >= 2 && hMbits + 250 <= 3500) || (c < 2 && hMbits + 250 <= 2500) then
      if calmDwell >= 1 then
        let nxt := Nat.max f (c - 1)
        (nxt, nxt, 0)
      else
        (c, Nat.max f c, calmDwell + 1)
    else
      (c, Nat.max f c, 0)

def eqdProtectedSpanCertNextPacked
    (asymRootExact partialSurge inProtectedSpan fresh : Bool)
    (curGovRank callerFloorRank calmDwell hMbits marginMilli : Nat) : Nat :=
  if !eqdPartialSurgeSpanCertOverrideAdmissible asymRootExact partialSurge callerFloorRank then
    65535
  else
    let st := eqdProtectedSpanCertNextState
                curGovRank callerFloorRank calmDwell inProtectedSpan fresh hMbits marginMilli
    st.1 + st.2.1 * 4 + Nat.min 255 st.2.2 * 16

theorem eqd_protected_span_never_violates_caller_floor
    (curGovRank callerFloorRank calmDwell : Nat)
    (inProtectedSpan fresh : Bool) (hMbits marginMilli : Nat) :
    let st := eqdProtectedSpanCertNextState
                curGovRank callerFloorRank calmDwell inProtectedSpan fresh hMbits marginMilli
    Nat.min 2 callerFloorRank <= st.2.1 ∧ st.2.1 <= 2 := by
  dsimp only [eqdProtectedSpanCertNextState]
  have hf2 : Nat.min 2 callerFloorRank <= 2 := Nat.min_le_left _ _
  have hc2 : Nat.min 2 curGovRank <= 2 := Nat.min_le_left _ _
  cases fresh
  · simp only [Bool.not_false, ↓reduceIte]; exact ⟨hf2, Nat.le_refl 2⟩
  · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
    cases inProtectedSpan
    · simp only [Bool.false_eq_true, ↓reduceIte]
      split
      · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, by omega⟩⟩
      · split
        · split
          · split
            · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, by omega⟩⟩
            · exact ⟨hf2, Nat.le_refl 2⟩
          · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, hc2⟩⟩
        · split
          · exact ⟨Nat.le_refl _, hf2⟩
          · split
            · split
              · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, by omega⟩⟩
              · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, hc2⟩⟩
            · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, hc2⟩⟩
    · simp only [↓reduceIte]
      split
      · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, by omega⟩⟩
      · split
        · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, hc2⟩⟩
        · split
          · exact ⟨Nat.le_refl _, hf2⟩
          · split
            · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, by omega⟩⟩
            · exact ⟨Nat.le_max_left _ _, Nat.max_le.mpr ⟨hf2, hc2⟩⟩

theorem eqd_protected_span_zero_wave_snap_on_ambiguity
    (curGovRank callerFloorRank calmDwell hMbits marginMilli : Nat)
    (hAmb : hMbits > 1800 ∨ marginMilli < 750) :
    let st := eqdProtectedSpanCertNextState
                curGovRank callerFloorRank calmDwell true true hMbits marginMilli
    st.2.1 >= 1 ∧ st.2.2 = 0 := by
  dsimp only [eqdProtectedSpanCertNextState]
  rcases hAmb with hh | hm
  · have h1 : decide (hMbits > 1800) = true := decide_eq_true hh
    simp [h1]
    exact Nat.le_max_right _ _
  · have h2 : decide (marginMilli < 750) = true := decide_eq_true hm
    simp [h2]
    exact Nat.le_max_right _ _

theorem eqd_protected_span_relaxes_ultra_confident_code
    (calmDwell hMbits marginMilli : Nat)
    (hd : calmDwell >= 1) (hh : hMbits <= 1500) (hm : marginMilli >= 1000) :
    eqdProtectedSpanCertNextState 1 0 calmDwell true true hMbits marginMilli = (0, 0, 0) := by
  unfold eqdProtectedSpanCertNextState
  have h1 : decide (hMbits > 1800) = false := decide_eq_false (by omega)
  have h2 : decide (marginMilli < 750) = false := decide_eq_false (by omega)
  have h3 : decide (hMbits > 1500) = false := decide_eq_false (by omega)
  have h4 : decide (marginMilli < 1000) = false := decide_eq_false (by omega)
  simp [h1, h2, h3, h4]
  omega

-- ============================================================================
-- Law EQD-5: Dual-Tier Surge Speculative Wave-Union Fidelity Cap
-- ============================================================================

def eqdDualTierSpecUnionCap
    (surge1cb : Bool)
    (flSpecQ16 batch topK effCap q2Live nExperts capPct : Nat) : Nat :=
  if !surge1cb || flSpecQ16 >= 65536 || batch < 2 || batch > 16 ||
     topK == 0 || effCap == 0 || nExperts == 0 || capPct == 0 then
    0
  else
    let baseCap := swuSurgeSpecUnionCap true flSpecQ16 batch topK effCap nExperts capPct
    if q2Live > 0 && effCap * 100 >= nExperts * 50 then
      let fidPct  := Nat.max 200 (Nat.min 250 (capPct + 50))
      let rawFid  := (topK * fidPct + 99) / 100
      let bStep   := (topK + 1) / 2
      let bBudget := topK + (batch - 1) * bStep
      let target  := Nat.max baseCap (Nat.min rawFid bBudget)
      Nat.min 255 (Nat.min target (Nat.min effCap nExperts))
    else
      baseCap

theorem eqd_spec_union_cap_zero_ulp_unbounded
    (surge1cb : Bool) (flSpecQ16 batch topK effCap q2Live nExperts capPct : Nat)
    (hExact : flSpecQ16 >= 65536) :
    eqdDualTierSpecUnionCap surge1cb flSpecQ16 batch topK effCap q2Live nExperts capPct = 0 := by
  unfold eqdDualTierSpecUnionCap
  have hf : decide (flSpecQ16 >= 65536) = true := decide_eq_true hExact
  simp [hf]

theorem eqd_spec_union_cap_bounds_and_dominates_swu
    (surge1cb : Bool) (flSpecQ16 batch topK effCap q2Live nExperts capPct : Nat) :
    let u := eqdDualTierSpecUnionCap surge1cb flSpecQ16 batch topK effCap q2Live nExperts capPct
    u <= 255 ∧ u <= effCap ∧ u <= nExperts ∧
    swuSurgeSpecUnionCap surge1cb flSpecQ16 batch topK effCap nExperts capPct <= u := by
  dsimp only
  unfold eqdDualTierSpecUnionCap
  split
  · next hc =>
    have hSwu : swuSurgeSpecUnionCap surge1cb flSpecQ16 batch topK effCap nExperts capPct = 0 := by
      unfold swuSurgeSpecUnionCap
      simp [hc]
    omega
  · next hc =>
    have hSg : surge1cb = true := by
      cases surge1cb <;> simp at hc ⊢
    have hSwuB := swu_surge_union_cap_bounds true flSpecQ16 batch topK effCap nExperts capPct
    subst hSg
    split
    · dsimp only
      let bCap := swuSurgeSpecUnionCap true flSpecQ16 batch topK effCap nExperts capPct
      have h1 : Nat.min 255 (Nat.min (Nat.max bCap (Nat.min ((topK * Nat.max 200 (Nat.min 250 (capPct + 50)) + 99) / 100) (topK + (batch - 1) * ((topK + 1) / 2)))) (Nat.min effCap nExperts)) <= 255 :=
        Nat.min_le_left _ _
      have h2 : Nat.min 255 (Nat.min (Nat.max bCap (Nat.min ((topK * Nat.max 200 (Nat.min 250 (capPct + 50)) + 99) / 100) (topK + (batch - 1) * ((topK + 1) / 2)))) (Nat.min effCap nExperts)) <= effCap :=
        Nat.le_trans (Nat.min_le_right _ _) (Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_left _ _))
      have h3 : Nat.min 255 (Nat.min (Nat.max bCap (Nat.min ((topK * Nat.max 200 (Nat.min 250 (capPct + 50)) + 99) / 100) (topK + (batch - 1) * ((topK + 1) / 2)))) (Nat.min effCap nExperts)) <= nExperts :=
        Nat.le_trans (Nat.min_le_right _ _) (Nat.le_trans (Nat.min_le_right _ _) (Nat.min_le_right _ _))
      have h4 : bCap <= Nat.min 255 (Nat.min (Nat.max bCap (Nat.min ((topK * Nat.max 200 (Nat.min 250 (capPct + 50)) + 99) / 100) (topK + (batch - 1) * ((topK + 1) / 2)))) (Nat.min effCap nExperts)) :=
        Nat.le_min.mpr ⟨hSwuB.1, Nat.le_min.mpr ⟨Nat.le_max_left _ _, Nat.le_min.mpr ⟨hSwuB.2.1, hSwuB.2.2⟩⟩⟩
      exact ⟨h1, h2, h3, h4⟩
    · dsimp only
      exact ⟨hSwuB.1, hSwuB.2.1, hSwuB.2.2, Nat.le_refl _⟩

-- ============================================================================
-- Law EQD-5b: Partial-Surge Coalesced Row-0 Floor (Eliminates 8/8 Cliff)
-- ============================================================================
-- On `ZeroUlpExact` (`certRank >= 2` or `resFloorQ16 >= 65536`) or `In-RAM`
-- (`effCap >= nExperts` or `!surge1cb`), Row 0 strictly enforces `65536` (`8/8`
-- bit-exact). On partial Dual-Tier Surge (`surge1cb && effCap < nExperts`) for
-- speculative `B = 2..16`, `BoundedKl` admits Row 0 at `39322` (`60%` mass,
-- GPU `fl_admit = 32768 = 50%` + `bkl_mass`, ZERO resident experts pruned!) and
-- `ArgmaxInvariant` at `45875` (`70%` mass, GPU `fl_admit = 39322 = 60%` +
-- `top1` mandatory, ZERO resident experts pruned!), preventing 1 cold 3%-weight
-- tail expert from aborting an entire 30-layer 1-CB wave!

def eqdSurgeCoalescedRootFloorQ16
    (surge1cb : Bool)
    (certRank resFloorQ16 batch effCap nExperts : Nat) : Nat :=
  if certRank >= 2 || resFloorQ16 >= 65536 then
    65536
  else if !surge1cb || batch < 2 || batch > 16 || effCap >= nExperts then
    if batch >= 2 then 65536 else resFloorQ16
  else if certRank == 1 || resFloorQ16 >= 52429 then
    45875
  else
    39322

theorem eqd_surge_root_floor_zero_ulp_exact
    (surge1cb : Bool) (certRank resFloorQ16 batch effCap nExperts : Nat)
    (hExact : certRank >= 2 ∨ resFloorQ16 >= 65536) :
    eqdSurgeCoalescedRootFloorQ16 surge1cb certRank resFloorQ16 batch effCap nExperts = 65536 := by
  unfold eqdSurgeCoalescedRootFloorQ16
  cases hExact with
  | inl h1 =>
    have hc : decide (certRank >= 2) = true := decide_eq_true h1
    simp [hc]
  | inr h2 =>
    have hc : decide (resFloorQ16 >= 65536) = true := decide_eq_true h2
    simp [hc]

theorem eqd_surge_root_floor_inram_exact
    (surge1cb : Bool) (certRank resFloorQ16 batch effCap nExperts : Nat)
    (hb : batch >= 2) (hInram : effCap >= nExperts) :
    eqdSurgeCoalescedRootFloorQ16 surge1cb certRank resFloorQ16 batch effCap nExperts = 65536 := by
  unfold eqdSurgeCoalescedRootFloorQ16
  by_cases h0 : (decide (certRank >= 2) || decide (resFloorQ16 >= 65536)) = true
  · simp [h0]
  · have h1 : decide (effCap >= nExperts) = true := decide_eq_true hInram
    simp [h0, h1]
    omega

-- ============================================================================
-- Constructive Refutation of Naive Q2 Bleed into ZeroUlpExact
-- ============================================================================

private def naiveUntaggedAdmissible (addrNonZero _addrIsQ2 : Bool) (_floorQ16 : Nat) : Bool :=
  addrNonZero

theorem naive_q2_zero_ulp_bleed_refuted :
    ¬ (∀ fl : Nat, decide (naiveUntaggedAdmissible true true fl = eqdTaggedAddrAdmissible true true fl) = true) :=
  refuteOptimization_disproves
    [65536]
    (fun fl => eqdTaggedAddrAdmissible true true fl)
    (fun fl => naiveUntaggedAdmissible true true fl)
    (fun _ safe cand => decide (cand = safe))
    65536
    (by decide)

end BeyondTransformerEdvm.ElasticQ2DualTierSurgeLaw
