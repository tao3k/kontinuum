/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Unbounded Formal Proofs for Post-Bandwidth Zero-Legacy Wave Pacing,
  Pressure-Rescue Convergence & Hardware-Adaptive Shedding (`REQ-DELC-48`, `RT-139..RT-145`).

  Strictly owns UNBOUNDED algebraic, order-theoretic, C4-linearization, and
  arbitrary-list patch-composition properties directly on `tao3k/lean-poo`.
  Bounded concurrent runtime interleavings are verified orthogonally in
  `dev/proofs/quint/post_bandwidth_zero_legacy_spec.qnt`.
-/

import LeanPoo.C4.VerifiedOrder
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Batch

namespace Kontinuum.PostBandwidthZeroLegacySafety

open LeanPoo.C4
open LeanPoo.Proof

-- ============================================================================
-- 1. C4 Linearization of PostBandwidthArbiterPolicy. < PostBandwidthArbiterBase.
-- ============================================================================

def arbiterC4Graph : Graph :=
  ⟨[
    ⟨"PostBandwidthArbiterPolicy", [["PostBandwidthArbiterBase"]], false⟩,
    ⟨"PostBandwidthArbiterBase",   [],                              true⟩
  ]⟩

theorem c4_post_bandwidth_policy_verified :
    (linearizeVerified arbiterC4Graph "PostBandwidthArbiterPolicy").toOption.map (·.output)
      = some ["PostBandwidthArbiterPolicy", "PostBandwidthArbiterBase"] := by
  native_decide

theorem c4_post_bandwidth_policy_head_strict :
    ((linearizeVerified arbiterC4Graph "PostBandwidthArbiterPolicy").toOption.bind
      (fun vo => vo.output.head?)) = some "PostBandwidthArbiterPolicy" := by
  native_decide

-- ============================================================================
-- 2. Unbounded 5-Mode Zero-Legacy Wave & Rescue Classification
-- ============================================================================

inductive ArbiterMode where
  | zeroGpuRescue
  | shadowDramShedAndPreempt
  | vsyncDeferAndYield
  | hardwareAdaptivePacedWave
  | failClosed503
  deriving DecidableEq, Repr

def classifyWaveMode
    (zeroGpuReady gpuAdmit vsyncAdmit activeWork : Bool)
    (pressureLevel : Nat) : ArbiterMode :=
  if zeroGpuReady then
    .zeroGpuRescue
  else if !gpuAdmit || pressureLevel ≥ 3 then
    if activeWork then .shadowDramShedAndPreempt else .failClosed503
  else if !vsyncAdmit then
    .vsyncDeferAndYield
  else
    .hardwareAdaptivePacedWave

theorem zero_gpu_rescue_unconditionally_dominates
    (gpuAdmit vsyncAdmit activeWork : Bool) (p : Nat) :
    classifyWaveMode true gpuAdmit vsyncAdmit activeWork p = .zeroGpuRescue := by
  simp [classifyWaveMode]

theorem breaker_deny_with_active_work_sheds_never_submits
    (vsyncAdmit : Bool) (p : Nat) :
    classifyWaveMode false false vsyncAdmit true p = .shadowDramShedAndPreempt := by
  simp [classifyWaveMode]

theorem breaker_deny_without_active_work_fails_closed_503
    (vsyncAdmit : Bool) (p : Nat) :
    classifyWaveMode false false vsyncAdmit false p = .failClosed503 := by
  simp [classifyWaveMode]

theorem critical_pressure_never_runs_gpu_wave
    (gpuAdmit vsyncAdmit activeWork : Bool) (p : Nat) (hp : p ≥ 3) :
    classifyWaveMode false gpuAdmit vsyncAdmit activeWork p ≠ .hardwareAdaptivePacedWave := by
  unfold classifyWaveMode
  have hcond : (!gpuAdmit || decide (p ≥ 3)) = true := by
    simp [hp]
  simp only [Bool.false_eq_true, ↓reduceIte, hcond]
  cases activeWork <;> decide

theorem vsync_exhausted_always_defers_never_overruns
    (activeWork : Bool) (p : Nat) (hp : p < 3) :
    classifyWaveMode false true false activeWork p = .vsyncDeferAndYield := by
  unfold classifyWaveMode
  have hnp : ¬ (p ≥ 3) := Nat.not_le.mpr hp
  simp [hnp]

-- ============================================================================
-- 3. Unbounded Hardware-Adaptive Threshold, Coalesce & K_max Contracts
-- ============================================================================

def minVsyncPressureUs : Nat := 1500
def defaultVsyncCapUs  : Nat := 8000

def vsyncPressureThresholdUs (vsyncCapUs : Nat) : Nat :=
  let effCap := if vsyncCapUs > 0 then vsyncCapUs else defaultVsyncCapUs
  max minVsyncPressureUs (effCap / 2)

theorem vsync_pressure_threshold_lower_bound (cap : Nat) :
    vsyncPressureThresholdUs cap ≥ minVsyncPressureUs := by
  unfold vsyncPressureThresholdUs
  exact Nat.le_max_left _ _

theorem vsync_pressure_threshold_monotone (c1 c2 : Nat) (h1 : c1 > 0) (hle : c1 ≤ c2) :
    vsyncPressureThresholdUs c1 ≤ vsyncPressureThresholdUs c2 := by
  have h2 : c2 > 0 := Nat.lt_of_lt_of_le h1 hle
  unfold vsyncPressureThresholdUs
  simp only [h1, h2, ↓reduceIte]
  have hdiv : c1 / 2 ≤ c2 / 2 := Nat.div_le_div_right hle
  omega

def coalesceTarget (budgetMb maxBatch pressureCode : Nat) (breakerOpen : Bool) : Nat :=
  let safeMax := max 1 maxBatch
  let cap :=
    if breakerOpen || pressureCode ≥ 3 then 1
    else if pressureCode ≥ 2 then 2
    else if budgetMb > 0 && budgetMb ≤ 4700 then 2
    else 4
  max 1 (min safeMax cap)

theorem coalesce_target_bounds (budgetMb maxBatch pressureCode : Nat) (breakerOpen : Bool) :
    1 ≤ coalesceTarget budgetMb maxBatch pressureCode breakerOpen
      ∧ coalesceTarget budgetMb maxBatch pressureCode breakerOpen ≤ max 1 maxBatch := by
  unfold coalesceTarget
  constructor
  · exact Nat.le_max_left 1 _
  · exact Nat.max_le.mpr ⟨Nat.le_max_left 1 maxBatch, Nat.min_le_left _ _⟩

theorem coalesce_target_collapses_on_breaker_open (budgetMb maxBatch pressureCode : Nat) :
    coalesceTarget budgetMb maxBatch pressureCode true = 1 := by
  unfold coalesceTarget
  have h1 : 1 ≤ max 1 maxBatch := Nat.le_max_left 1 maxBatch
  simp [Nat.min_eq_right h1]

def effectiveKMax (baseKMax pressureCode : Nat) (breakerOpen : Bool) : Nat :=
  let safeBase := max 1 baseKMax
  if breakerOpen || pressureCode ≥ 2 then 1 else safeBase

theorem effective_k_max_bounds (baseKMax pressureCode : Nat) (breakerOpen : Bool) :
    1 ≤ effectiveKMax baseKMax pressureCode breakerOpen
      ∧ effectiveKMax baseKMax pressureCode breakerOpen ≤ max 1 baseKMax := by
  unfold effectiveKMax
  split
  · exact ⟨Nat.le_refl 1, Nat.le_max_left 1 baseKMax⟩
  · exact ⟨Nat.le_max_left 1 baseKMax, Nat.le_refl _⟩

theorem effective_k_max_clamps_under_pressure (baseKMax pressureCode : Nat) (hp : pressureCode ≥ 2) :
    effectiveKMax baseKMax pressureCode false = 1 := by
  unfold effectiveKMax
  simp [hp]

theorem effective_k_max_clamps_on_breaker_open (baseKMax pressureCode : Nat) :
    effectiveKMax baseKMax pressureCode true = 1 := by
  unfold effectiveKMax
  simp

-- ============================================================================
-- 4. Unbounded Plain-Decode Bounds Firewall & Denial Plan Invariants
-- ============================================================================

def plainDecodeBoundsValid (plen pvecLen pos maxSeqLen inTok vocabSize : Nat) : Prop :=
  plen > 0 ∧ plen ≤ pvecLen ∧ pos < maxSeqLen ∧ inTok < vocabSize

theorem plain_decode_bounds_prevents_oob
    (plen pvecLen pos maxSeqLen inTok vocabSize : Nat)
    (h : plainDecodeBoundsValid plen pvecLen pos maxSeqLen inTok vocabSize) :
    pos < maxSeqLen ∧ inTok < vocabSize :=
  ⟨h.2.2.1, h.2.2.2⟩

inductive DenyReason where
  | residencyPressureCritical
  | breakerOpen
  | trackHibernatedOrSwitching
  | vsyncFrameExhausted
  deriving DecidableEq, Repr

structure DenialPlan where
  shedKv         : Bool
  preemptLevel   : Nat
  forceDrainLock : Bool
  deriving DecidableEq, Repr

def computeDenialPlan (r : DenyReason) (activeCount : Nat) : DenialPlan :=
  let hasAct := activeCount > 0
  match r with
  | .residencyPressureCritical | .breakerOpen =>
      ⟨hasAct, if hasAct then 3 else 0, true⟩
  | .trackHibernatedOrSwitching =>
      ⟨hasAct, if hasAct then 2 else 0, true⟩
  | .vsyncFrameExhausted =>
      ⟨false, 0, true⟩

theorem denial_plan_always_exits_hot_spin (r : DenyReason) (n : Nat) :
    (computeDenialPlan r n).forceDrainLock = true := by
  cases r <;> rfl

theorem critical_deny_with_active_sheds_and_preempts (n : Nat) (hn : n > 0) :
    (computeDenialPlan .residencyPressureCritical n).shedKv = true
      ∧ (computeDenialPlan .residencyPressureCritical n).preemptLevel = 3 := by
  simp [computeDenialPlan, hn]

-- ============================================================================
-- 5. Unbounded Patch Composition on `tao3k/lean-poo` (`LeanPoo.Proof.Batch`)
-- ============================================================================

inductive ArbiterSlot where
  | vsyncCapUs
  | pressureLevel
  | breakerOpen
  deriving Repr, DecidableEq

abbrev ArbiterSlotType : ArbiterSlot → Type
  | .vsyncCapUs    => Nat
  | .pressureLevel => Nat
  | .breakerOpen   => Bool

abbrev ArbiterState := (s : ArbiterSlot) → ArbiterSlotType s

def recordArbiterPressurePatch (capUs plvl : Nat) (bOpen : Bool) : Patch ArbiterSlot ArbiterSlotType :=
  Patch.setMany
    [ ⟨.vsyncCapUs, capUs⟩
    , ⟨.pressureLevel, plvl⟩
    , ⟨.breakerOpen, bOpen⟩ ]

theorem arbiter_pressure_patch_exact_unbounded (st : ArbiterState) (capUs plvl : Nat) (bOpen : Bool) :
    let st' := (recordArbiterPressurePatch capUs plvl bOpen).apply st
    st' .vsyncCapUs = capUs ∧ st' .pressureLevel = plvl ∧ st' .breakerOpen = bOpen := by
  refine ⟨?_, ?_, ?_⟩ <;>
    simp [recordArbiterPressurePatch, Patch.setMany, Patch.composeAll, Patch.then, Patch.empty, Patch.set]

theorem arbiter_patch_batch_fold_sound
    (obj : ProofObject ArbiterSlot ArbiterSlotType)
    (patches : List (Patch ArbiterSlot ArbiterSlotType)) :
    append obj (Patch.composeAll patches) = patches.foldl append obj :=
  append_composeAll obj patches

end Kontinuum.PostBandwidthZeroLegacySafety
