/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Formal Proofs for Zero-Legacy Speculative, Prefill, Shadow-DRAM &
  Causal-Dispatch Wave-Horizon Governance (`REQ-DELC-49`, `RT-146..RT-152`).

  Strictly owns UNBOUNDED algebraic, order-theoretic, C4-linearization, and
  arbitrary-list patch-composition properties directly on `tao3k/lean-poo`.
  Bounded concurrent runtime interleavings are verified orthogonally in
  `dev/proofs/quint/wave_horizon_zero_legacy_spec.qnt`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch

namespace Kontinuum.WaveHorizonZeroLegacySafety

open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- 1. C4 Linearization of WaveHorizonPolicy. < WaveHorizonBase.
-- ============================================================================

def horizonC4Graph : Graph :=
  ⟨[
    ⟨"WaveHorizonPolicy", [["WaveHorizonBase"]], false⟩,
    ⟨"WaveHorizonBase",   [],                    true⟩
  ]⟩

theorem c4_wave_horizon_policy_verified :
    (linearizeVerified horizonC4Graph "WaveHorizonPolicy").toOption.map (·.output)
      = some ["WaveHorizonPolicy", "WaveHorizonBase"] := by
  native_decide

theorem c4_wave_horizon_policy_head_strict :
    ((linearizeVerified horizonC4Graph "WaveHorizonPolicy").toOption.bind
      (fun vo => vo.output.head?)) = some "WaveHorizonPolicy" := by
  native_decide

-- ============================================================================
-- 2. Unbounded 5-Mode Wave-Horizon Precedence Algebra
-- ============================================================================

inductive HorizonMode where
  | zeroGpuCausalBypass
  | shadowZeroCopyReclaim
  | conservativeNoSpecWave
  | fullAdaptiveSpecWave
  | failClosedDeny
  deriving DecidableEq, Repr

def classifyWaveHorizonMode
    (zeroGpuBypass gpuAdmit shadowReclaimable : Bool)
    (pressureLevel : Nat) : HorizonMode :=
  if zeroGpuBypass then .zeroGpuCausalBypass
  else if !gpuAdmit || pressureLevel ≥ 3 then
    if shadowReclaimable then .shadowZeroCopyReclaim else .failClosedDeny
  else if pressureLevel ≥ 2 then
    if shadowReclaimable then .shadowZeroCopyReclaim else .conservativeNoSpecWave
  else if pressureLevel == 1 then
    .conservativeNoSpecWave
  else
    .fullAdaptiveSpecWave

theorem zero_gpu_causal_bypass_always_immune
    (gpuAdmit shadowReclaimable : Bool) (pressureLevel : Nat) :
    classifyWaveHorizonMode true gpuAdmit shadowReclaimable pressureLevel
      = .zeroGpuCausalBypass := by
  simp [classifyWaveHorizonMode]

theorem critical_pressure_reclaim_or_deny
    (gpuAdmit shadowReclaimable : Bool) (pressureLevel : Nat)
    (hcrit : !gpuAdmit || pressureLevel ≥ 3) :
    classifyWaveHorizonMode false gpuAdmit shadowReclaimable pressureLevel
      = if shadowReclaimable then .shadowZeroCopyReclaim else .failClosedDeny := by
  simp only [classifyWaveHorizonMode, Bool.false_eq_true, ↓reduceIte, hcrit]

theorem full_adaptive_spec_requires_nominal_admitted
    (zeroGpuBypass gpuAdmit shadowReclaimable : Bool) (pressureLevel : Nat)
    (h : classifyWaveHorizonMode zeroGpuBypass gpuAdmit shadowReclaimable pressureLevel
           = .fullAdaptiveSpecWave) :
    zeroGpuBypass = false ∧ gpuAdmit = true ∧ pressureLevel = 0 := by
  unfold classifyWaveHorizonMode at h
  cases zeroGpuBypass
  · cases gpuAdmit
    · cases shadowReclaimable <;> simp at h
    · cases pressureLevel with
      | zero => exact ⟨rfl, rfl, rfl⟩
      | succ p =>
        cases p with
        | zero => simp at h
        | succ q =>
          cases q with
          | zero => cases shadowReclaimable <;> simp at h
          | succ _ => cases shadowReclaimable <;> simp at h
  · simp at h

-- ============================================================================
-- 3. Unbounded AMX Lattice Downward Snap & Hardware-Proportional SSM Row Cap
-- ============================================================================

def snapAmxLattice (rawRows : Nat) : Nat :=
  if rawRows ≥ 32 then 32
  else if rawRows ≥ 24 then 24
  else if rawRows ≥ 16 then 16
  else if rawRows ≥ 12 then 12
  else if rawRows ≥ 8  then 8
  else if rawRows ≥ 4  then 4
  else 2

def ssmRowCap (isSsm : Bool) (budgetMb maxBatch pressureLevel ceilingRows : Nat) : Nat :=
  let capB := max 2 (min (max 2 maxBatch) (max 2 ceilingRows))
  if pressureLevel ≥ 2 then 2
  else if !isSsm || budgetMb == 0 then
    if pressureLevel == 1 then max 2 (capB / 2) else capB
  else
    let rawRows := budgetMb / 320
    let adjRows := if pressureLevel == 1 then rawRows / 2 else rawRows
    max 2 (min capB (snapAmxLattice adjRows))

theorem snap_amx_lattice_monotone (a b : Nat) (h : a ≤ b) :
    snapAmxLattice a ≤ snapAmxLattice b := by
  unfold snapAmxLattice
  repeat (split <;> try omega)

theorem snap_amx_lattice_downward_no_overalloc (n : Nat) :
    snapAmxLattice n ≤ max 2 n := by
  unfold snapAmxLattice
  repeat (split <;> try omega)

theorem ssm_row_cap_collapses_under_critical_pressure
    (isSsm : Bool) (budgetMb maxBatch pressureLevel ceilingRows : Nat)
    (hcrit : pressureLevel ≥ 2) :
    ssmRowCap isSsm budgetMb maxBatch pressureLevel ceilingRows = 2 := by
  unfold ssmRowCap
  simp [hcrit]

theorem ssm_row_cap_monotone_in_budget
    (b1 b2 maxBatch pressureLevel ceilingRows : Nat)
    (hb1 : b1 > 0) (hle : b1 ≤ b2) :
    ssmRowCap true b1 maxBatch pressureLevel ceilingRows
      ≤ ssmRowCap true b2 maxBatch pressureLevel ceilingRows := by
  unfold ssmRowCap
  have hb1ne : (b1 == 0) = false := by
    cases b1 with
    | zero => omega
    | succ _ => rfl
  have hb2ne : (b2 == 0) = false := by
    cases b2 with
    | zero => omega
    | succ _ => rfl
  simp only [Bool.not_true, Bool.false_or, hb1ne, hb2ne, Bool.false_eq_true, ↓reduceIte]
  by_cases hcrit : pressureLevel ≥ 2
  · simp [hcrit]
  · simp only [hcrit, ↓reduceIte]
    by_cases hp1 : (pressureLevel == 1) = true
    · simp only [hp1, ↓reduceIte]
      have hdiv : b1 / 320 / 2 ≤ b2 / 320 / 2 :=
        Nat.div_le_div_right (Nat.div_le_div_right hle)
      have hsnap := snap_amx_lattice_monotone _ _ hdiv
      omega
    · simp only [hp1, Bool.false_eq_true, ↓reduceIte]
      have hdiv : b1 / 320 ≤ b2 / 320 := Nat.div_le_div_right hle
      have hsnap := snap_amx_lattice_monotone _ _ hdiv
      omega

theorem ssm_row_cap_amx_reference_points :
    ssmRowCap true 4608 16 0 16 = 12 ∧
    ssmRowCap true 5120 16 0 16 = 16 ∧
    ssmRowCap true 7680 32 0 32 = 24 ∧
    ssmRowCap true 10240 32 0 32 = 32 := by
  native_decide

-- ============================================================================
-- 4. Unbounded Hardware-Adaptive VSync Speculative Tree Bounds (RT-148)
-- ============================================================================

def vsyncSpecBounds (vsyncCapUs pressureLevel baseVerifyUs perNodeUs : Nat) : Nat × Nat :=
  let effVsync := if vsyncCapUs > 0 then vsyncCapUs else 8000
  let effBase  := max 1 baseVerifyUs
  let effPer   := max 1 perNodeUs
  if pressureLevel ≥ 2 then
    (0, effBase)
  else
    let scaledUs := if pressureLevel == 1 then effVsync / 8 else (effVsync * 3) / 16
    let effSlice := min 1500 (max effBase scaledUs)
    let bySlice  := (effSlice - effBase) / effPer
    (min 16 bySlice, effSlice)

theorem vsync_spec_bounds_collapse_under_critical
    (vsyncCapUs pressureLevel baseVerifyUs perNodeUs : Nat)
    (hcrit : pressureLevel ≥ 2) :
    (vsyncSpecBounds vsyncCapUs pressureLevel baseVerifyUs perNodeUs).1 = 0 := by
  unfold vsyncSpecBounds
  simp [hcrit]

theorem vsync_spec_bounds_envelope_sound
    (vsyncCapUs pressureLevel baseVerifyUs perNodeUs : Nat)
    (hbase : baseVerifyUs ≤ 1500) :
    let res := vsyncSpecBounds vsyncCapUs pressureLevel baseVerifyUs perNodeUs
    res.1 ≤ 16 ∧ res.2 ≤ 1500 ∧ max 1 baseVerifyUs + res.1 * max 1 perNodeUs ≤ res.2 := by
  unfold vsyncSpecBounds
  dsimp only
  by_cases hcrit : pressureLevel ≥ 2
  · simp only [hcrit, ↓reduceIte]
    omega
  · simp only [hcrit, ↓reduceIte]
    generalize hslice :
      min 1500 (max (max 1 baseVerifyUs)
        (if (pressureLevel == 1) = true then (if vsyncCapUs > 0 then vsyncCapUs else 8000) / 8
         else (if vsyncCapUs > 0 then vsyncCapUs else 8000) * 3 / 16)) = effSlice
    have hle1500 : effSlice ≤ 1500 := by
      rw [← hslice]; exact Nat.min_le_left _ _
    have hgeBase : max 1 baseVerifyUs ≤ effSlice := by
      rw [← hslice]
      exact Nat.le_min.mpr ⟨by omega, Nat.le_max_left _ _⟩
    have hmul : min 16 ((effSlice - max 1 baseVerifyUs) / max 1 perNodeUs) * max 1 perNodeUs
        ≤ ((effSlice - max 1 baseVerifyUs) / max 1 perNodeUs) * max 1 perNodeUs :=
      Nat.mul_le_mul_right _ (Nat.min_le_right _ _)
    have hdiv := Nat.div_mul_le_self (effSlice - max 1 baseVerifyUs) (max 1 perNodeUs)
    refine ⟨Nat.min_le_left _ _, hle1500, ?_⟩
    omega

-- ============================================================================
-- 5. Unbounded Prefill Chunk Contraction & Shadow-DRAM Reclamation (RT-149/150)
-- ============================================================================

def prefillChunkCap (rawHardCap minChunk pressureLevel vsyncCapUs : Nat) : Nat :=
  let lo := max 1 minChunk
  let hi := max lo rawHardCap
  let effVsync := if vsyncCapUs > 0 then vsyncCapUs else 8000
  if pressureLevel ≥ 2 then lo
  else if pressureLevel == 1 then max lo (hi / 2)
  else if effVsync < 8000 then max lo (min hi ((hi * effVsync) / 8000))
  else hi

theorem prefill_chunk_cap_bounded
    (rawHardCap minChunk pressureLevel vsyncCapUs : Nat) :
    let lo := max 1 minChunk
    let hi := max lo rawHardCap
    lo ≤ prefillChunkCap rawHardCap minChunk pressureLevel vsyncCapUs ∧
    prefillChunkCap rawHardCap minChunk pressureLevel vsyncCapUs ≤ hi := by
  unfold prefillChunkCap
  dsimp only
  by_cases hcrit : pressureLevel ≥ 2
  · simp only [hcrit, ↓reduceIte]; omega
  · simp only [hcrit, ↓reduceIte]
    by_cases hp1 : (pressureLevel == 1) = true
    · simp only [hp1, ↓reduceIte]; omega
    · simp only [hp1, Bool.false_eq_true, ↓reduceIte]
      by_cases hv : (if vsyncCapUs > 0 then vsyncCapUs else 8000) < 8000
      · simp only [hv, ↓reduceIte]; omega
      · simp only [hv, ↓reduceIte]; omega

theorem prefill_chunk_cap_collapses_on_critical
    (rawHardCap minChunk pressureLevel vsyncCapUs : Nat)
    (hcrit : pressureLevel ≥ 2) :
    prefillChunkCap rawHardCap minChunk pressureLevel vsyncCapUs = max 1 minChunk := by
  unfold prefillChunkCap
  simp [hcrit]

def dramCapBytes (floorCapBytes hostBudgetMb arenaBytes : Nat) : Nat :=
  let mib := 1048576
  let minBytes := 64 * mib
  let arenaProp := max minBytes (4 * arenaBytes)
  let baseBytes :=
    if hostBudgetMb > 0 then
      let thirdHost := max minBytes ((hostBudgetMb / 3) * mib)
      min thirdHost (max (256 * mib) arenaProp)
    else
      min (4096 * mib) (max (256 * mib) arenaProp)
  if floorCapBytes > 0 then min baseBytes floorCapBytes else baseBytes

theorem dram_cap_respects_floor
    (floorCapBytes hostBudgetMb arenaBytes : Nat)
    (hf : floorCapBytes > 0) :
    dramCapBytes floorCapBytes hostBudgetMb arenaBytes ≤ floorCapBytes := by
  unfold dramCapBytes
  simp only [hf, ↓reduceIte]
  exact Nat.min_le_right _ _

inductive ReclaimTier where
  | zeroCopyShadowRedrop
  | hbmToDramOffload
  | hardEvict
  deriving DecidableEq, Repr

def selectReclaimTier (hasCleanShadow offloadEnabled : Bool) : ReclaimTier :=
  if hasCleanShadow then .zeroCopyShadowRedrop
  else if offloadEnabled then .hbmToDramOffload
  else .hardEvict

theorem shadow_redrop_always_precedes_memcpy (offloadEnabled : Bool) :
    selectReclaimTier true offloadEnabled = .zeroCopyShadowRedrop := by
  simp [selectReclaimTier]

-- ============================================================================
-- 6. Unbounded SSM Pin Admissibility & Tight-Pool Utilization (RT-149)
-- ============================================================================

def ssmPinAdmissible (headroomMb slotMb pressureLevel : Nat) : Bool :=
  if pressureLevel ≥ 2 then false
  else
    let effSlot := max 1 slotMb
    let margin := max 16 (effSlot / 2)
    let need := if pressureLevel == 1 then 2 * effSlot + margin else effSlot + margin
    decide (headroomMb ≥ need)

theorem ssm_pin_denied_under_critical (headroomMb slotMb pressureLevel : Nat)
    (hcrit : pressureLevel ≥ 2) :
    ssmPinAdmissible headroomMb slotMb pressureLevel = false := by
  unfold ssmPinAdmissible
  simp [hcrit]

theorem ssm_pin_monotone_in_headroom (h1 h2 slotMb pressureLevel : Nat)
    (hle : h1 ≤ h2) (hok : ssmPinAdmissible h1 slotMb pressureLevel = true) :
    ssmPinAdmissible h2 slotMb pressureLevel = true := by
  unfold ssmPinAdmissible at hok ⊢
  by_cases hcrit : pressureLevel ≥ 2
  · simp [hcrit] at hok
  · simp only [hcrit, ↓reduceIte] at hok ⊢
    simp only [decide_eq_true_eq] at hok ⊢
    omega

-- ============================================================================
-- 7. Unbounded Patch Composition on `tao3k/lean-poo` (`LeanPoo.Proof.Batch`)
-- ============================================================================

inductive HorizonSlot where
  | vsyncCapUs
  | pressureLevel
  | pressureCollapses
  | causalGpuDenies
  | shadowFirstRedrops
  deriving Repr, DecidableEq

abbrev HorizonSlotType : HorizonSlot → Type
  | .vsyncCapUs         => Nat
  | .pressureLevel      => Nat
  | .pressureCollapses  => Nat
  | .causalGpuDenies    => Nat
  | .shadowFirstRedrops => Nat

abbrev HorizonState := (s : HorizonSlot) → HorizonSlotType s

def recordHorizonTelemetryPatch (capUs plvl col den shd : Nat) :
    Patch HorizonSlot HorizonSlotType :=
  Patch.setMany
    [ ⟨.vsyncCapUs, capUs⟩
    , ⟨.pressureLevel, plvl⟩
    , ⟨.pressureCollapses, col⟩
    , ⟨.causalGpuDenies, den⟩
    , ⟨.shadowFirstRedrops, shd⟩ ]

theorem horizon_telemetry_patch_exact_unbounded
    (st : HorizonState) (capUs plvl col den shd : Nat) :
    let st' := (recordHorizonTelemetryPatch capUs plvl col den shd).apply st
    st' .vsyncCapUs = capUs ∧
    st' .pressureLevel = plvl ∧
    st' .pressureCollapses = col ∧
    st' .causalGpuDenies = den ∧
    st' .shadowFirstRedrops = shd := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;>
    simp [recordHorizonTelemetryPatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem horizon_patch_batch_fold_sound
    (obj : ProofObject HorizonSlot HorizonSlotType)
    (patches : List (Patch HorizonSlot HorizonSlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

end Kontinuum.WaveHorizonZeroLegacySafety
