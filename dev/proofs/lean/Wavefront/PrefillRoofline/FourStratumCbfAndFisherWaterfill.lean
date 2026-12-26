-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Submodule 5/8 of `PrefillRooflineAndDecodeVelocitySafety`:
--   41. Four-Stratum Thermodynamic Ledger, Stratum-2 Dispatch & CBF `h(x) >= 0`
--   42-44. `Q6_K` Down Wave Grouped-GEMM AMX, `64t` Dual-Warp Parallel `mg_moe_gu_split_ind`,
--          and Declarative Expert-Tile Density Pareto Split (`min-verify-gg-batch`)
--   45-47. Lagrangian Fisher Cross-Layer Non-Uniform Hot-Core Waterfilling,
--          Swap-Free Open-Recursion Warm-Prime & Transitive Cold-Taint Reload Check

import Wavefront.PrefillRoofline.SidecarMtpOoppSinkAndOpenRecursion

namespace Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity

-- ============================================================================
-- 41. Round-9: Four-Stratum Thermodynamic Ledger, Stratum-2 Dispatch & CBF h(x) >= 0
-- ============================================================================

def fourStratumFeasible (umaCeiling osFloor mSpine mEmuu : Nat) : Bool :=
  osFloor + mSpine + mEmuu ≤ umaCeiling

def fourStratumAvailForS2 (umaCeiling osFloor mSpine mEmuu : Nat) : Nat :=
  umaCeiling - (osFloor + mSpine + mEmuu)

def fourStratumUseInRam (umaCeiling osFloor mSpine mEmuu mRoutedFull : Nat) : Bool :=
  fourStratumFeasible umaCeiling osFloor mSpine mEmuu &&
  (mRoutedFull > 0) &&
  (mRoutedFull ≤ fourStratumAvailForS2 umaCeiling osFloor mSpine mEmuu)

def fourStratumStageMib (umaCeiling osFloor mSpine mEmuu mRoutedFull : Nat) : Nat :=
  if fourStratumUseInRam umaCeiling osFloor mSpine mEmuu mRoutedFull then 0
  else if fourStratumFeasible umaCeiling osFloor mSpine mEmuu then
    min 128 (fourStratumAvailForS2 umaCeiling osFloor mSpine mEmuu)
  else 0

def fourStratumHotCoreMib (umaCeiling osFloor mSpine mEmuu mRoutedFull : Nat) : Nat :=
  if fourStratumUseInRam umaCeiling osFloor mSpine mEmuu mRoutedFull then mRoutedFull
  else if fourStratumFeasible umaCeiling osFloor mSpine mEmuu then
    fourStratumAvailForS2 umaCeiling osFloor mSpine mEmuu -
    fourStratumStageMib umaCeiling osFloor mSpine mEmuu mRoutedFull
  else 0

def fourStratumTotalWiredMib (umaCeiling osFloor mSpine mEmuu mRoutedFull : Nat) : Nat :=
  osFloor + mSpine + mEmuu +
  fourStratumHotCoreMib umaCeiling osFloor mSpine mEmuu mRoutedFull +
  fourStratumStageMib umaCeiling osFloor mSpine mEmuu mRoutedFull

theorem four_stratum_thermodynamic_cbf_and_stratum2_dispatch_sound
    (umaCeiling osFloor mSpine mEmuu mRoutedFull : Nat) :
    (fourStratumFeasible umaCeiling osFloor mSpine mEmuu = true →
      fourStratumTotalWiredMib umaCeiling osFloor mSpine mEmuu mRoutedFull ≤ umaCeiling) ∧
    fourStratumUseInRam 32768 6144 2560 240 19200 = true ∧
    fourStratumStageMib 32768 6144 2560 240 19200 = 0 ∧
    fourStratumUseInRam 16384 4096 2560 240 19200 = false ∧
    fourStratumStageMib 16384 4096 2560 240 19200 = 128 ∧
    fourStratumHotCoreMib 16384 4096 2560 240 19200 = 9360 ∧
    fourStratumUseInRam 32768 6144 3200 240 123904 = false ∧
    fourStratumTotalWiredMib 32768 6144 3200 240 123904 ≤ 32768 ∧
    fourStratumFeasible 4096 3072 2560 240 = false := by
  refine ⟨?_, by native_decide, by native_decide, by native_decide,
          by native_decide, by native_decide, by native_decide, by native_decide,
          by native_decide⟩
  intro hfeas
  unfold fourStratumFeasible at hfeas
  simp only [decide_eq_true_eq] at hfeas
  unfold fourStratumTotalWiredMib fourStratumHotCoreMib fourStratumStageMib
  by_cases h1 : fourStratumUseInRam umaCeiling osFloor mSpine mEmuu mRoutedFull = true
  · simp only [h1, ↓reduceIte]
    unfold fourStratumUseInRam fourStratumAvailForS2 at h1
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h1
    omega
  · have h1f : fourStratumUseInRam umaCeiling osFloor mSpine mEmuu mRoutedFull = false :=
      Bool.eq_false_iff.mpr h1
    simp only [h1f, Bool.false_eq_true, ↓reduceIte]
    unfold fourStratumFeasible fourStratumAvailForS2
    simp only [hfeas, decide_true, ↓reduceIte]
    omega

-- ============================================================================
-- 42. Round-9: `Q6_K` Down Wave Grouped-GEMM AMX (`210B/256`) Bounds & Coverage
-- ============================================================================

def dnCamxWaveDtypeSupported (dt : Nat) : Bool :=
  dt == 2 || dt == 6 || dt == 8 || dt == 12 || dt == 13 || dt == 14

def q6kWaveScaleIdx (k0 bh : Nat) : Nat :=
  let hi := (k0 / 128) % 2
  let sub4 := (k0 / 32) % 4
  hi * 8 + sub4 * 2 + bh

def q6kWaveQlMaxByte (k0 bh : Nat) : Nat :=
  let hi := (k0 / 128) % 2
  let sub4 := (k0 / 32) % 4
  hi * 64 + (sub4 % 2) * 32 + bh * 16 + 15

def q6kWaveQhMaxByte (k0 bh : Nat) : Nat :=
  let hi := (k0 / 128) % 2
  128 + hi * 32 + bh * 16 + 15

theorem q6k_wave_grouped_gemm_down_dispatch_sound (k0 bh : Nat) (hbh : bh < 2) :
    dnCamxWaveDtypeSupported 14 = true ∧
    dnCamxWaveDtypeSupported 12 = true ∧
    dnCamxWaveDtypeSupported 13 = true ∧
    dnCamxWaveDtypeSupported 8 = true ∧
    q6kWaveScaleIdx k0 bh < 16 ∧
    q6kWaveQlMaxByte k0 bh < 128 ∧
    q6kWaveQhMaxByte k0 bh < 192 := by
  refine ⟨by native_decide, by native_decide, by native_decide, by native_decide, ?_, ?_, ?_⟩
  · unfold q6kWaveScaleIdx; dsimp only
    have h1 : (k0 / 128) % 2 < 2 := Nat.mod_lt _ (by decide)
    have h2 : (k0 / 32) % 4 < 4 := Nat.mod_lt _ (by decide)
    omega
  · unfold q6kWaveQlMaxByte; dsimp only
    have h1 : (k0 / 128) % 2 < 2 := Nat.mod_lt _ (by decide)
    have h2 : ((k0 / 32) % 4) % 2 < 2 := Nat.mod_lt _ (by decide)
    omega
  · unfold q6kWaveQhMaxByte; dsimp only
    have h1 : (k0 / 128) % 2 < 2 := Nat.mod_lt _ (by decide)
    omega

-- ============================================================================
-- 43. Round-9: `64t` Dual-Warp Parallel Gate/Up `mg_moe_gu_split_ind` Equivalence
-- ============================================================================

def splitIndDualWarpSafe (tgThreads nBufs sramBytes : Nat) (uniformEarlyExit : Bool) : Bool :=
  (tgThreads == 64) && (nBufs ≤ 12) && (sramBytes ≤ 16384) && uniformEarlyExit

theorem split_ind_gu_64t_dual_warp_equivalence_sound :
    splitIndDualWarpSafe 32 8 0 true = false ∧
    splitIndDualWarpSafe 64 8 16 false = false ∧
    splitIndDualWarpSafe 64 8 16 true = true := by
  native_decide

-- ============================================================================
-- 44. Round-10: Declarative Expert-Tile Density Pareto Split (`min-verify-gg-batch`)
-- ============================================================================

def expertTileDensityMinGgBatch (nExperts topK baseMin : Nat) : Nat :=
  let effK := if topK == 0 then 1 else topK
  let num := nExperts * 25
  let den := effK * 100
  let densMin := (num + den - 1) / den
  min 16 (max baseMin densMin)

theorem expert_tile_density_min_gg_batch_sound (nExperts topK baseMin : Nat) (hBase : baseMin ≤ 16) :
    expertTileDensityMinGgBatch 128 8 8 = 8 ∧
    expertTileDensityMinGgBatch 256 8 8 = 8 ∧
    expertTileDensityMinGgBatch 512 10 8 = 13 ∧
    baseMin ≤ expertTileDensityMinGgBatch nExperts topK baseMin ∧
    expertTileDensityMinGgBatch nExperts topK baseMin ≤ 16 := by
  refine ⟨by native_decide, by native_decide, by native_decide, ?_, ?_⟩
  · unfold expertTileDensityMinGgBatch
    dsimp only
    have h1 : baseMin ≤ max baseMin ((nExperts * 25 + (if topK == 0 then 1 else topK) * 100 - 1) / ((if topK == 0 then 1 else topK) * 100)) :=
      Nat.le_max_left _ _
    omega
  · unfold expertTileDensityMinGgBatch
    dsimp only
    exact Nat.min_le_left 16 _

-- ============================================================================
-- 45. Round-10: Lagrangian Fisher Cross-Layer Non-Uniform Hot-Core Waterfilling
-- ============================================================================

def fisherBoundaryCount (nLayers boundaryLayers : Nat) : Nat :=
  min nLayers (2 * boundaryLayers)

def fisherMiddleCount (nLayers boundaryLayers : Nat) : Nat :=
  nLayers - fisherBoundaryCount nLayers boundaryLayers

def fisherBoundaryCap (nLayers nExperts topK hotCoreSlots boundaryLayers : Nat) : Nat :=
  if nLayers == 0 || nExperts == 0 then 0
  else if hotCoreSlots ≥ nLayers * nExperts then nExperts
  else if hotCoreSlots < nLayers * topK then min nExperts (hotCoreSlots / nLayers)
  else
    let nB := fisherBoundaryCount nLayers boundaryLayers
    let nM := fisherMiddleCount nLayers boundaryLayers
    let extra := hotCoreSlots - nLayers * topK
    let denom := 5 * nB + 4 * nM
    let dB := min (nExperts - topK) ((5 * extra) / denom)
    topK + dB

def fisherMiddleCap (nLayers nExperts topK hotCoreSlots boundaryLayers : Nat) : Nat :=
  if nLayers == 0 || nExperts == 0 then 0
  else if hotCoreSlots ≥ nLayers * nExperts then nExperts
  else if hotCoreSlots < nLayers * topK then min nExperts (hotCoreSlots / nLayers)
  else
    let nB := fisherBoundaryCount nLayers boundaryLayers
    let nM := fisherMiddleCount nLayers boundaryLayers
    let extra := hotCoreSlots - nLayers * topK
    let denom := 5 * nB + 4 * nM
    let dB := min (nExperts - topK) ((5 * extra) / denom)
    let rem := extra - nB * dB
    let dM := if nM = 0 then dB else min dB (min (nExperts - topK) (rem / nM))
    topK + dM

theorem four_stratum_fisher_waterfill_caps_sound
    (nLayers nExperts topK hotCoreSlots boundaryLayers : Nat)
    (hL : nLayers > 0) (hK : topK ≤ nExperts) (hE : nExperts > 0)
    (hMin : nLayers * topK ≤ hotCoreSlots) :
    fisherBoundaryCap 40 256 8 4000 4 = 117 ∧
    fisherMiddleCap 40 256 8 4000 4 = 95 ∧
    fisherBoundaryCap 40 256 8 10240 4 = 256 ∧
    fisherMiddleCap 40 256 8 10240 4 = 256 ∧
    topK ≤ fisherMiddleCap nLayers nExperts topK hotCoreSlots boundaryLayers ∧
    fisherMiddleCap nLayers nExperts topK hotCoreSlots boundaryLayers ≤
      fisherBoundaryCap nLayers nExperts topK hotCoreSlots boundaryLayers ∧
    fisherBoundaryCap nLayers nExperts topK hotCoreSlots boundaryLayers ≤ nExperts ∧
    fisherBoundaryCount nLayers boundaryLayers *
      fisherBoundaryCap nLayers nExperts topK hotCoreSlots boundaryLayers +
    fisherMiddleCount nLayers boundaryLayers *
      fisherMiddleCap nLayers nExperts topK hotCoreSlots boundaryLayers ≤ hotCoreSlots := by
  have hMain :
      topK ≤ fisherMiddleCap nLayers nExperts topK hotCoreSlots boundaryLayers ∧
      fisherMiddleCap nLayers nExperts topK hotCoreSlots boundaryLayers ≤
        fisherBoundaryCap nLayers nExperts topK hotCoreSlots boundaryLayers ∧
      fisherBoundaryCap nLayers nExperts topK hotCoreSlots boundaryLayers ≤ nExperts ∧
      fisherBoundaryCount nLayers boundaryLayers *
        fisherBoundaryCap nLayers nExperts topK hotCoreSlots boundaryLayers +
      fisherMiddleCount nLayers boundaryLayers *
        fisherMiddleCap nLayers nExperts topK hotCoreSlots boundaryLayers ≤ hotCoreSlots := by
    have hLz : (nLayers == 0) = false := by rw [beq_eq_false_iff_ne]; omega
    have hEz : (nExperts == 0) = false := by rw [beq_eq_false_iff_ne]; omega
    simp only [fisherBoundaryCap, fisherMiddleCap, fisherBoundaryCount, fisherMiddleCount,
               hLz, hEz, Bool.or_false, Bool.false_eq_true, ↓reduceIte]
    by_cases hFull : hotCoreSlots ≥ nLayers * nExperts
    · simp only [hFull, ↓reduceIte]
      have hBLe : min nLayers (2 * boundaryLayers) ≤ nLayers := Nat.min_le_left _ _
      have hSum : min nLayers (2 * boundaryLayers) * nExperts +
                  (nLayers - min nLayers (2 * boundaryLayers)) * nExperts = nLayers * nExperts := by
        rw [← Nat.add_mul, Nat.add_sub_cancel' hBLe]
      exact ⟨hK, Nat.le_refl _, Nat.le_refl _, by omega⟩
    · have hNotLt : ¬ (hotCoreSlots < nLayers * topK) := by omega
      simp only [hFull, hNotLt, ↓reduceIte]
      let nB := min nLayers (2 * boundaryLayers)
      let nM := nLayers - nB
      let extra := hotCoreSlots - nLayers * topK
      let denom := 5 * nB + 4 * nM
      let dB := min (nExperts - topK) ((5 * extra) / denom)
      have hBLe : nB ≤ nLayers := Nat.min_le_left _ _
      have hSumL : nB + nM = nLayers := Nat.add_sub_cancel' hBLe
      have hDenPos : denom > 0 := by omega
      have h5nBLe : 5 * nB ≤ denom := by omega
      have hProd : nB * ((5 * extra) / denom) ≤ extra := by
        have hMul : denom * (nB * ((5 * extra) / denom)) ≤ denom * extra := by
          calc denom * (nB * ((5 * extra) / denom))
              = nB * (denom * ((5 * extra) / denom)) := by
                  rw [← Nat.mul_assoc, Nat.mul_comm denom nB, Nat.mul_assoc]
            _ ≤ nB * (5 * extra) := Nat.mul_le_mul_left nB (Nat.mul_div_le (5 * extra) denom)
            _ = (5 * nB) * extra := by
                  rw [← Nat.mul_assoc, Nat.mul_comm nB 5]
            _ ≤ denom * extra := Nat.mul_le_mul_right extra h5nBLe
        exact Nat.le_of_mul_le_mul_left hMul hDenPos
      have hBdB : nB * dB ≤ extra :=
        Nat.le_trans (Nat.mul_le_mul_left nB (Nat.min_le_right _ _)) hProd
      have hdBLe : dB ≤ nExperts - topK := Nat.min_le_left _ _
      by_cases hM0 : nM = 0
      · have hIf : (if nM = 0 then dB else min dB (min (nExperts - topK) ((extra - nB * dB) / nM))) = dB := by
          simp [hM0]
        have hBaseSum : nB * (topK + dB) = nB * topK + nB * dB := Nat.mul_add _ _ _
        have hBtop : nB * topK = nLayers * topK := by rw [← hSumL, hM0, Nat.add_zero]
        change topK ≤ topK + (if nM = 0 then dB else min dB (min (nExperts - topK) ((extra - nB * dB) / nM))) ∧
               topK + (if nM = 0 then dB else min dB (min (nExperts - topK) ((extra - nB * dB) / nM))) ≤ topK + dB ∧
               topK + dB ≤ nExperts ∧
               nB * (topK + dB) + nM * (topK + (if nM = 0 then dB else min dB (min (nExperts - topK) ((extra - nB * dB) / nM)))) ≤ hotCoreSlots
        rw [hIf, hM0, Nat.zero_mul, Nat.add_zero, hBaseSum, hBtop]
        omega
      · let dM := min dB (min (nExperts - topK) ((extra - nB * dB) / nM))
        have hIf : (if nM = 0 then dB else dM) = dM := by simp [hM0]
        have hdMLeB : dM ≤ dB := Nat.min_le_left _ _
        have hMdM : nM * dM ≤ extra - nB * dB := by
          calc nM * dM
              ≤ nM * min (nExperts - topK) ((extra - nB * dB) / nM) :=
                Nat.mul_le_mul_left nM (Nat.min_le_right _ _)
            _ ≤ nM * ((extra - nB * dB) / nM) :=
                Nat.mul_le_mul_left nM (Nat.min_le_right _ _)
            _ ≤ extra - nB * dB := Nat.mul_div_le (extra - nB * dB) nM
        have hEq1 : nB * (topK + dB) = nB * topK + nB * dB := Nat.mul_add _ _ _
        have hEq2 : nM * (topK + dM) = nM * topK + nM * dM := Nat.mul_add _ _ _
        have hEq3 : nB * topK + nM * topK = nLayers * topK := by
          rw [← Nat.add_mul, hSumL]
        change topK ≤ topK + (if nM = 0 then dB else dM) ∧
               topK + (if nM = 0 then dB else dM) ≤ topK + dB ∧
               topK + dB ≤ nExperts ∧
               nB * (topK + dB) + nM * (topK + (if nM = 0 then dB else dM)) ≤ hotCoreSlots
        rw [hIf]
        omega
  exact ⟨by native_decide, by native_decide, by native_decide, by native_decide,
         hMain.1, hMain.2.1, hMain.2.2.1, hMain.2.2.2⟩

-- ============================================================================
-- 46. Round-10: Swap-Free Open-Recursion Warm-Prime & Compile-Only OOPP Closure
-- ============================================================================

def derivedFourStratumWarmPrimeBatch
    (inram oopp : Bool) (minGg cbfMarginMib availMib routedMib : Nat) : Nat :=
  if !inram then 4
  else if cbfMarginMib < 4096 || availMib < routedMib + 4096 then max 4 minGg
  else if oopp then max 320 minGg
  else max 64 minGg

def ooppCompileOnlyPrewarmRequired (inram oopp : Bool) (warmPrimeBatch tailLen : Nat) : Bool :=
  inram && oopp && (warmPrimeBatch ≤ tailLen)

theorem live_four_stratum_warm_prime_and_oopp_prewarm_sound :
    derivedFourStratumWarmPrimeBatch true true 8 6000 22000 14000 = 320 ∧
    ooppCompileOnlyPrewarmRequired true true 320 256 = false ∧
    derivedFourStratumWarmPrimeBatch true true 8 4624 18000 19200 = 8 ∧
    ooppCompileOnlyPrewarmRequired true true 8 256 = true ∧
    derivedFourStratumWarmPrimeBatch false true 8 0 8192 19200 = 4 := by
  native_decide

-- ============================================================================
-- 47. Round-10: Live Runtime-Graph Status & Transitive Cold-Taint Reload Check
-- ============================================================================

def runtimeGraphHotReloadDecision (hasActivePlan evalOk : Bool) (taintedColdCount : Nat) : Nat :=
  if !hasActivePlan then 0
  else if !evalOk then 1
  else if taintedColdCount > 0 then 2
  else 3

theorem live_runtime_graph_hot_reload_diff_sound
    (hasActive evalOk : Bool) (tainted : Nat) :
    runtimeGraphHotReloadDecision false true 0 = 0 ∧
    runtimeGraphHotReloadDecision true false 0 = 1 ∧
    runtimeGraphHotReloadDecision true true 1 = 2 ∧
    runtimeGraphHotReloadDecision true true 0 = 3 ∧
    (runtimeGraphHotReloadDecision hasActive evalOk tainted = 3 →
      hasActive = true ∧ evalOk = true ∧ tainted = 0) := by
  refine ⟨by native_decide, by native_decide, by native_decide, by native_decide, ?_⟩
  intro h
  unfold runtimeGraphHotReloadDecision at h
  cases hasActive <;> cases evalOk <;> simp_all

end Kontinuum.Wavefront.PrefillRooflineAndDecodeVelocity
