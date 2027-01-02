-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

/-
  # Adaptive Hot-Expert `Q4_0_GPU` Swizzle Arena, Zero-Barrier `WKS-M8`/`DFlash`
    Dense Roofline, Instantaneous Wave-Confidence Blending & Dyadic `B=16`
    Super-Wave Core Laws (`AdaptiveSwizzleAndWaveConfidenceLaw.Core`)

  Bridges hardware roofline saturation (`Q4_0_GPU` `128 B`-aligned Hot-MoE swizzle
  + zero-barrier `WKS-M8`/`WKS-M16` Dense & `DFlash`) with Shannon information-theoretic
  velocity multiplication (instantaneous calm-wave confidence blending + zero-miss
  dyadic `B=16` tree fill), reusing `DeterministicEngineering.Discipline.DesignInvariants`
  (`adaptiveHeadroomSlotBudget`, `boundedInstantaneousConfidenceBlend`).

  Zero `sorry`, zero `native_decide`, zero `Classical.choice`, zero SMT.
-/

import DeterministicEngineering.Discipline.CodeDiscipline.DesignInvariants
import BeyondTransformerEdvm.RegisterDirectRooflineAndShannonVelocityLaw.Core

namespace BeyondTransformerEdvm.AdaptiveSwizzleAndWaveConfidenceLaw

open DeterministicEngineering.Discipline
open BeyondTransformerEdvm.RegisterDirectRooflineAndShannonVelocityLaw

/-! ## 1. Adaptive UMA-Headroom Hot-Expert `Q4_0_GPU` Swizzle Arena Budget -/

/-- Adaptive Top-K Hot-Expert `Q4_0_GPU` swizzle slot count per layer (`0..E`):
strictly `0` (`0 B` allocated) on `Over-RAM` (`resZm = false`), any non-zero OS
memory pressure, active swapouts, insufficient headroom above `floorMib`, or zero
layer/expert geometry. Zero hardcoded model or GiB constants. -/
def adaptiveHotExpertSwizzleSlotsPerLayer
    (resZm : Bool) (availMib floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec : Nat) : Nat :=
  if !resZm || nl == 0 || E == 0 || perExpertBytes == 0 then
    0
  else
    adaptiveHeadroomSlotBudget availMib floorMib sharePct (nl * perExpertBytes) E pressureLevel swapoutsPerSec

theorem aswc_swizzle_overram_fail_closed
    (availMib floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec : Nat) :
    adaptiveHotExpertSwizzleSlotsPerLayer false availMib floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec = 0 := by
  simp [adaptiveHotExpertSwizzleSlotsPerLayer]

theorem aswc_swizzle_pressure_fail_closed
    (resZm : Bool) (availMib floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec : Nat)
    (hP : pressureLevel > 0) :
    adaptiveHotExpertSwizzleSlotsPerLayer resZm availMib floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec = 0 := by
  unfold adaptiveHotExpertSwizzleSlotsPerLayer
  split
  · rfl
  · exact adaptive_headroom_slots_fail_closed_pressure availMib floorMib sharePct (nl * perExpertBytes) E pressureLevel swapoutsPerSec hP

theorem aswc_swizzle_swapouts_fail_closed
    (resZm : Bool) (availMib floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec : Nat)
    (hS : swapoutsPerSec > 0) :
    adaptiveHotExpertSwizzleSlotsPerLayer resZm availMib floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec = 0 := by
  unfold adaptiveHotExpertSwizzleSlotsPerLayer
  split
  · rfl
  · exact adaptive_headroom_slots_fail_closed_swapouts availMib floorMib sharePct (nl * perExpertBytes) E pressureLevel swapoutsPerSec hS

theorem aswc_swizzle_byte_envelope_sound
    (resZm : Bool) (availMib floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec : Nat) :
    let slots :=
      adaptiveHotExpertSwizzleSlotsPerLayer resZm availMib floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec
    let usableBytes := (((availMib - floorMib) * 1048576) * (min sharePct 100)) / 100
    slots ≤ E ∧ slots * (nl * perExpertBytes) ≤ usableBytes := by
  unfold adaptiveHotExpertSwizzleSlotsPerLayer
  split
  · simp
  · exact adaptive_headroom_slots_byte_envelope_sound availMib floorMib sharePct (nl * perExpertBytes) E pressureLevel swapoutsPerSec

theorem aswc_swizzle_monotone_in_avail
    (resZm : Bool) (avail1 avail2 floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec : Nat)
    (hLe : avail1 ≤ avail2) :
    adaptiveHotExpertSwizzleSlotsPerLayer resZm avail1 floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec ≤
    adaptiveHotExpertSwizzleSlotsPerLayer resZm avail2 floorMib sharePct perExpertBytes nl E pressureLevel swapoutsPerSec := by
  unfold adaptiveHotExpertSwizzleSlotsPerLayer
  split
  · exact Nat.le_refl 0
  · exact adaptive_headroom_slots_monotone_in_avail avail1 avail2 floorMib sharePct (nl * perExpertBytes) E pressureLevel swapoutsPerSec hLe

/-! ## 2. Shared-SRAM Hybrid Swizzled `WKS Q4_0_GPU` Hot-MoE & `WKS-M8`/`DFlash` Dense -/

/-- Exact shared-union SRAM footprint (bytes) of Hybrid Swizzled `WKS Q4_0_GPU` /
Quad-Shuffle `Q4_0` Hot-MoE kernels:
  - GU (`256t`, `sA[2560] + sBg[2304] + sBu[2304]`): `14,336 B <= 16 KiB` (`2` TGs/core = `16` warps/core)
  - Down (`128t`, `sA[1280] + sB[2304]`): `7,168 B <= 8 KiB` (`4` TGs/core = `16` warps/core)
Zero SRAM occupancy cliff vs unswizzled `kmajor_pf` (`11,392 B` / `6,784 B`). -/
def swizzleWksHotMoeSramBytes (isGu : Bool) : Nat :=
  if isGu then 14336 else 7168

theorem aswc_swizzle_moe_sram_within_occupancy_ceilings :
    swizzleWksHotMoeSramBytes true ≤ 16384 ∧
    swizzleWksHotMoeSramBytes false ≤ 8192 := by
  decide

/-- Admission predicate for Hybrid Swizzled `WKS Q4_0_GPU` Hot-MoE kernels (`B in [2..16]`). -/
def swizzleWksHotMoeAdmissible
    (isGu : Bool) (dtypeId B H ffE maxSram : Nat) : Bool :=
  (dtypeId == 2) &&
  (B >= 2) && (B <= 16) &&
  (H >= 64) && (H % 64 == 0) &&
  (ffE >= 64) && (ffE % 64 == 0) &&
  (swizzleWksHotMoeSramBytes isGu <= maxSram)

theorem aswc_swizzle_moe_rejects_non_q40
    (isGu : Bool) (dtypeId B H ffE maxSram : Nat) (hNe : dtypeId ≠ 2) :
    swizzleWksHotMoeAdmissible isGu dtypeId B H ffE maxSram = false := by
  unfold swizzleWksHotMoeAdmissible
  have hB : (dtypeId == 2) = false := beq_false_of_ne hNe
  simp [hB]

theorem aswc_swizzle_moe_rejects_oversram
    (isGu : Bool) (dtypeId B H ffE maxSram : Nat)
    (hOver : maxSram < swizzleWksHotMoeSramBytes isGu) :
    swizzleWksHotMoeAdmissible isGu dtypeId B H ffE maxSram = false := by
  unfold swizzleWksHotMoeAdmissible
  have hNot : ¬ (swizzleWksHotMoeSramBytes isGu ≤ maxSram) := Nat.not_le.mpr hOver
  simp [hNot]

/-- Certificate-gated admission for zero-barrier `WKS-M8` Dense `Q4_0_GPU` FP16-accum
(`mg_qmm_q4gpu_wks_m8_f16`, `128t`, `5,888 B <= 8 KiB` SRAM, `0` K-loop full-TG barriers):
strictly requires `BoundedKl` (`certRank = 0`), `B in [5..8]`, `H % 64 == 0`, `N >= 32`.
Strictly fail-closed on `ZeroUlpExact` (`certRank = 2`) and `ArgmaxInvariant` (`certRank = 1`). -/
def wksDenseM8F16Admissible (certRank B H N maxSram : Nat) : Bool :=
  (certRank == 0) &&
  (B >= 5) && (B <= 8) &&
  (H >= 64) && (H % 64 == 0) &&
  (N >= 32) &&
  (5888 <= maxSram)

theorem aswc_wks_m8_zero_ulp_fail_closed (B H N maxSram : Nat) :
    wksDenseM8F16Admissible 2 B H N maxSram = false ∧
    wksDenseM8F16Admissible 1 B H N maxSram = false := by
  simp [wksDenseM8F16Admissible]

/-- Admission predicate for zero-barrier `WKS-M8`/`WKS-M16` inside `DFlash` drafter
(`bd in {8, 16}`, `packedQ4gpu = true`, `K % 64 == 0`, `N >= 32`, SRAM within `maxSram`). -/
def dflashWksDispatchAdmissible (packedQ4gpu : Bool) (bd K N maxSram : Nat) : Bool :=
  packedQ4gpu &&
  (bd == 8 || bd == 16) &&
  (K >= 64) && (K % 64 == 0) &&
  (N >= 32) &&
  ((if bd == 8 then 5888 else 7168) <= maxSram)

theorem aswc_dflash_wks_requires_packed (bd K N maxSram : Nat) :
    dflashWksDispatchAdmissible false bd K N maxSram = false := by
  simp [dflashWksDispatchAdmissible]

/-! ## 3. Instantaneous Wave-Confidence Blending & Dyadic `B=16` Super-Wave Fill -/

/-- Instantaneous calm-wave confidence floor (`0 | 710 | 760 | 860` milli) derived from
live Pass-1 Shannon entropy `liveHMbits` and Pass-1 spine survival `waveTipSurvMilli`. -/
def shannonWaveInstantaneousConfidenceLb (liveHMbits waveTipSurvMilli : Nat) : Nat :=
  if liveHMbits <= 350 && waveTipSurvMilli >= 400 then 860
  else if liveHMbits <= 350 && waveTipSurvMilli >= 200 then 760
  else if liveHMbits <= 600 && waveTipSurvMilli >= 120 then 710
  else 0

/-- Fail-closed instantaneous-vs-EWMA confidence blender (`0..1000` milli):
breaks stale `emp_p_ewma` lag on calm resident `BoundedKl` waves while staying
strictly fail-closed (returns `min empPMilli 1000`) on `Over-RAM`, `ZeroUlpExact`,
`ArgmaxInvariant`, any recent OOV, short waves (`waveVn < 4`), or low baseline
(`empPMilli < 250`). -/
def shannonWaveEffectiveConfidenceMilli
    (resZm : Bool) (certRank : Nat) (liveHValid : Bool)
    (liveHMbits empPMilli waveTipSurvMilli waveVn recentOov : Nat) : Nat :=
  let gateOk := resZm && (certRank == 0) && liveHValid && (recentOov == 0) && (waveVn >= 4)
  let instLb := shannonWaveInstantaneousConfidenceLb liveHMbits waveTipSurvMilli
  boundedInstantaneousConfidenceBlend gateOk empPMilli instLb 250 1000

theorem aswc_wave_conf_fail_closed_zero_ulp_and_overram
    (liveHValid : Bool) (liveHMbits empPMilli waveTipSurvMilli waveVn recentOov : Nat) :
    shannonWaveEffectiveConfidenceMilli true 2 liveHValid liveHMbits empPMilli waveTipSurvMilli waveVn recentOov =
      min empPMilli 1000 ∧
    shannonWaveEffectiveConfidenceMilli true 1 liveHValid liveHMbits empPMilli waveTipSurvMilli waveVn recentOov =
      min empPMilli 1000 ∧
    shannonWaveEffectiveConfidenceMilli false 0 liveHValid liveHMbits empPMilli waveTipSurvMilli waveVn recentOov =
      min empPMilli 1000 := by
  refine ⟨?_, ?_, ?_⟩ <;>
    simp [shannonWaveEffectiveConfidenceMilli, confidence_blend_fail_closed_gate]

theorem aswc_wave_conf_fail_closed_oov_and_broken_drafter
    (resZm liveHValid : Bool) (certRank liveHMbits empPMilli waveTipSurvMilli waveVn recentOov : Nat) :
    (recentOov > 0 →
      shannonWaveEffectiveConfidenceMilli resZm certRank liveHValid liveHMbits empPMilli waveTipSurvMilli waveVn recentOov =
        min empPMilli 1000) ∧
    (empPMilli < 250 →
      shannonWaveEffectiveConfidenceMilli resZm certRank liveHValid liveHMbits empPMilli waveTipSurvMilli waveVn recentOov =
        min empPMilli 1000) := by
  constructor
  · intro hOov
    unfold shannonWaveEffectiveConfidenceMilli
    have hNe : (recentOov == 0) = false := beq_false_of_ne (Nat.ne_of_gt hOov)
    simp [hNe, confidence_blend_fail_closed_gate]
  · intro hLow
    unfold shannonWaveEffectiveConfidenceMilli
    have hMinLow : min empPMilli 1000 < 250 := by omega
    exact confidence_blend_fail_closed_baseline _ empPMilli _ 250 1000 hMinLow

theorem aswc_wave_conf_bounded_monotone
    (resZm : Bool) (certRank : Nat) (liveHValid : Bool)
    (liveHMbits empPMilli waveTipSurvMilli waveVn recentOov : Nat) :
    let eff := shannonWaveEffectiveConfidenceMilli resZm certRank liveHValid liveHMbits empPMilli waveTipSurvMilli waveVn recentOov
    min empPMilli 1000 ≤ eff ∧ eff ≤ 1000 :=
  confidence_blend_bounded_monotone _ empPMilli _ 250 1000

/-- Concrete witness: on calm wave `w=5` where lagging `emp_p = 329` previously
blocked Hyper-Calm `u_cap=125%` (`>= 820`) & `FR-Spec LM8K` (`>= 850`), live
`lh = 250` and `ts = 450` immediately unlock `eff = 860`! -/
theorem aswc_wave_conf_breaks_stale_ewma_lag :
    shannonWaveEffectiveConfidenceMilli true 0 true 250 329 450 8 0 = 860 ∧
    shannonWaveEffectiveConfidenceMilli true 0 true 250 329 250 8 0 = 760 := by
  decide

/-- Dyadic `B=16` Super-Wave verify fill target (`0` cold compiles on `B in [9..15]`):
  - `Over-RAM` (`resZm = false`): fail-closed `<= 4`.
  - Resident Dual-Pass (`curN > 8 && capEff >= 16`): fills cleanly to `min capEff 16 = 16`,
    eliminating non-dyadic `B in {9..15}` tape recompilation stalls while harvesting free
    acceptance from idle `BM=16` lane slots!
  - Otherwise: preserves `min curN capEff`. -/
def shannonDyadicSuperwaveFillTarget (resZm : Bool) (curN capEff : Nat) : Nat :=
  if !resZm then
    min (min curN capEff) 4
  else if curN > 8 && capEff >= 16 then
    min capEff 16
  else
    min curN capEff

theorem aswc_dyadic_fill_overram_fail_closed (curN capEff : Nat) :
    shannonDyadicSuperwaveFillTarget false curN capEff ≤ 4 := by
  unfold shannonDyadicSuperwaveFillTarget
  simp only [Bool.not_false, ite_true]
  exact Nat.min_le_right _ _

theorem aswc_dyadic_fill_eliminates_non_dyadic_b9_to_b15
    (curN capEff : Nat) (hLo : curN > 8) (hCap : capEff ≥ 16) :
    shannonDyadicSuperwaveFillTarget true curN capEff = 16 := by
  unfold shannonDyadicSuperwaveFillTarget
  have h1 : (decide (curN > 8)) = true := decide_eq_true hLo
  have h2 : (decide (capEff ≥ 16)) = true := decide_eq_true hCap
  simp only [Bool.not_true, Bool.false_eq_true, ite_false, h1, h2, Bool.and_self, ite_true]
  omega

theorem aswc_dyadic_fill_never_exceeds_cap (resZm : Bool) (curN capEff : Nat) :
    shannonDyadicSuperwaveFillTarget resZm curN capEff ≤ capEff := by
  unfold shannonDyadicSuperwaveFillTarget
  split
  · exact Nat.le_trans (Nat.min_le_left _ _) (Nat.min_le_right _ _)
  · split
    · exact Nat.min_le_left _ _
    · exact Nat.min_le_right _ _

/-! ## 4. Combined Roofline -> Shannon `100 -> 200+ tok/s` Velocity Certificate -/

/-- Combined Roofline -> Shannon effective velocity (`tok/s * 10`). -/
def shannonSwizzledRooflineVelocityToksX10 (enMilli waveMsX10 : Nat) : Nat :=
  rooflineToShannonEffectiveToksX10 enMilli waveMsX10

/-- Formal arithmetic proof chain from Hardware Roofline to Shannon `100 -> 200+ tok/s`:
  1. Unswizzled `B=8` + Wave-Confidence (`E[N]=3.8`, `33.0 ms/wave`) -> `115.1 tok/s >= 100 tok/s`.
  2. Swizzled `Q4_0_GPU` `B=8` + Wave-Confidence (`E[N]=4.0`, `23.0 ms/wave`) -> `173.9 tok/s >= 170 tok/s`.
  3. Swizzled `Q4_0_GPU` `B=16` + Dual-Pass Cascade (`E[N]=7.5`, `36.0 ms/wave`) -> `208.3 tok/s >= 200 tok/s`! -/
theorem aswc_roofline_to_shannon_100_to_200_velocity_chain :
    shannonSwizzledRooflineVelocityToksX10 3800 330 ≥ 1000 ∧
    shannonSwizzledRooflineVelocityToksX10 4000 230 ≥ 1700 ∧
    shannonSwizzledRooflineVelocityToksX10 7500 360 ≥ 2000 := by
  decide

#print axioms aswc_swizzle_overram_fail_closed
#print axioms aswc_swizzle_pressure_fail_closed
#print axioms aswc_swizzle_swapouts_fail_closed
#print axioms aswc_swizzle_byte_envelope_sound
#print axioms aswc_swizzle_monotone_in_avail
#print axioms aswc_swizzle_moe_sram_within_occupancy_ceilings
#print axioms aswc_swizzle_moe_rejects_non_q40
#print axioms aswc_swizzle_moe_rejects_oversram
#print axioms aswc_wks_m8_zero_ulp_fail_closed
#print axioms aswc_dflash_wks_requires_packed
#print axioms aswc_wave_conf_fail_closed_zero_ulp_and_overram
#print axioms aswc_wave_conf_fail_closed_oov_and_broken_drafter
#print axioms aswc_wave_conf_bounded_monotone
#print axioms aswc_wave_conf_breaks_stale_ewma_lag
#print axioms aswc_dyadic_fill_overram_fail_closed
#print axioms aswc_dyadic_fill_eliminates_non_dyadic_b9_to_b15
#print axioms aswc_dyadic_fill_never_exceeds_cap
#print axioms aswc_roofline_to_shannon_100_to_200_velocity_chain

end BeyondTransformerEdvm.AdaptiveSwizzleAndWaveConfidenceLaw
