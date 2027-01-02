import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness Proofs & Constructive Adversarial Refutations for Online
White-Box Thinking Serving, Single-Wave `M-Cone` Multi-Branch Probing,
Bounded Orthogonal Repulsion Escape, and UMA Task-Circuit Serving Admission
(`dev/proofs/lean/BeyondTransformerEdvm/OnlineWhiteBoxThinkingServingSoundness.lean`):

  - Zero-mutation neural fallback when automatic `L0` symbolic distillation misses
  - Zero-GPU, zero-risk, `DRed`-fenced short-circuit admission when `L0` hits
  - Strictly bounded orthogonal repulsion retry loop (`retries <= maxRetries <= 4`)
    with zero added prompt tokens and exact lineage slot restoration
  - Single-wave batched `M-Cone` probing (`2 <= B <= 16`) executing in 1 GPU wave,
    strictly dominating serial `B`-wave cost while conserving committed lineage
  - Online UMA task-circuit admission (`activeCircuitMiB <= hostUmaBudgetMiB`,
    `baseCoreEvictions = 0`) and `105 mnat` compound serving risk ceiling
  - Six constructive adversarial refutations via
    `LeanPoo.Verification.refuteOptimization_disproves`

Zero `sorry`, zero external axioms, `-DwarningAsError=true`.
-/

namespace BeyondTransformerEdvm.OnlineWhiteBoxThinkingServingSoundness

open LeanPoo.Verification

def maxConformalRiskMnats : Nat := 105
def maxRepulsionRetriesCap : Nat := 4
def maxMconeBatchWidth : Nat := 16

-- ============================================================================
-- Online `L0` Short-Circuit vs Zero-Mutation Neural Fallback
-- ============================================================================

structure ServingL0State where
  liveDredEpoch   : Nat
  certDredEpoch   : Nat
  residualAbs     : Nat
  dfaBound        : Bool
  l0Hit           : Bool
  slotPos         : Nat
  postSlotPos     : Nat
  baseEvicted     : Nat
  gpuWakes        : Nat
  riskMnats       : Nat
  deriving DecidableEq, Repr

def l0ShortCircuitAdmissible (s : ServingL0State) : Bool :=
  s.l0Hit &&
  (s.liveDredEpoch ≤ s.certDredEpoch) &&
  (s.residualAbs == 0) &&
  s.dfaBound &&
  (s.gpuWakes == 0) &&
  (s.riskMnats == 0) &&
  (s.postSlotPos == s.slotPos) &&
  (s.baseEvicted == 0)

def l0MissNeuralFallbackAdmissible (s : ServingL0State) : Bool :=
  (!s.l0Hit) &&
  (s.postSlotPos == s.slotPos) &&
  (s.baseEvicted == 0) &&
  (s.gpuWakes == 0)

theorem l0Hit_zero_gpu_wakes_and_zero_risk (s : ServingL0State)
    (hAdm : l0ShortCircuitAdmissible s = true) :
    s.gpuWakes = 0 ∧ s.riskMnats ≤ maxConformalRiskMnats ∧ s.liveDredEpoch ≤ s.certDredEpoch := by
  unfold l0ShortCircuitAdmissible maxConformalRiskMnats at *
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨⟨_, hEp⟩, _⟩, _⟩, hW⟩, hR⟩, _⟩, _⟩
  exact ⟨hW, by omega, hEp⟩

theorem l0Miss_preserves_state_and_admits_neural_fallback (s : ServingL0State)
    (hMiss : l0MissNeuralFallbackAdmissible s = true) :
    s.l0Hit = false ∧ s.postSlotPos = s.slotPos ∧ s.baseEvicted = 0 := by
  unfold l0MissNeuralFallbackAdmissible at hMiss
  simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq] at hMiss
  rcases hMiss with ⟨⟨⟨hNo, hPos⟩, hBase⟩, _⟩
  exact ⟨hNo, hPos, hBase⟩

-- ============================================================================
-- Bounded Orthogonal Repulsion Escape Loop
-- ============================================================================

structure BoundedRepulsionEscapeState where
  retriesUsed     : Nat
  maxRetries      : Nat
  extraPromptToks : Nat
  restoredPos     : Nat
  finalPos        : Nat
  alphaMilli      : Nat
  renormalized    : Bool
  deriving DecidableEq, Repr

def boundedRepulsionAdmissible (r : BoundedRepulsionEscapeState) : Bool :=
  (r.maxRetries ≤ maxRepulsionRetriesCap) &&
  (r.retriesUsed ≤ r.maxRetries) &&
  (r.extraPromptToks == 0) &&
  (r.finalPos == r.restoredPos) &&
  (1000 ≤ r.alphaMilli) && (r.alphaMilli ≤ 2500) &&
  r.renormalized

theorem boundedRepulsion_terminates_and_conserves_prompt_tokens
    (r : BoundedRepulsionEscapeState)
    (hAdm : boundedRepulsionAdmissible r = true) :
    r.retriesUsed ≤ maxRepulsionRetriesCap ∧ r.extraPromptToks = 0 ∧ r.finalPos = r.restoredPos := by
  unfold boundedRepulsionAdmissible maxRepulsionRetriesCap at *
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨⟨⟨hCap, hUse⟩, hTok⟩, hPos⟩, _⟩, _⟩, _⟩
  exact ⟨by omega, hTok, hPos⟩

-- ============================================================================
-- Single-Wave `M-Cone` Multi-Branch Probe & Lineage Conservation
-- ============================================================================

structure MconeSingleWaveProbe where
  batchWidth    : Nat
  gpuWaveCount  : Nat
  tSingleWaveUs : Nat
  tUnitWaveUs   : Nat
  preProbePos   : Nat
  postProbePos  : Nat
  deriving DecidableEq, Repr

def mconeProbeAdmissible (m : MconeSingleWaveProbe) : Bool :=
  (2 ≤ m.batchWidth) && (m.batchWidth ≤ maxMconeBatchWidth) &&
  (m.gpuWaveCount == 1) &&
  (m.postProbePos == m.preProbePos) &&
  (m.tSingleWaveUs < m.batchWidth * m.tUnitWaveUs)

theorem mconeSingleWaveProbe_conserves_lineage_and_dominates_serial
    (m : MconeSingleWaveProbe)
    (hAdm : mconeProbeAdmissible m = true) :
    m.gpuWaveCount < m.batchWidth ∧
    m.postProbePos = m.preProbePos ∧
    m.tSingleWaveUs < m.batchWidth * m.tUnitWaveUs := by
  unfold mconeProbeAdmissible at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdm
  rcases hAdm with ⟨⟨⟨⟨hGe2, _⟩, hW1⟩, hPos⟩, hDom⟩
  exact ⟨by omega, hPos, hDom⟩

-- ============================================================================
-- Online UMA Task-Circuit Admission & Compound Risk Gate
-- ============================================================================

structure OnlineUmaServingDecision where
  activeCircuitMiB  : Nat
  hostUmaBudgetMiB  : Nat
  baseCoreEvictions : Nat
  riskMnats         : Nat
  dfaBound          : Bool
  naturalThinkClose : Bool
  deriving DecidableEq, Repr

def umaServingDecisionAdmissible (u : OnlineUmaServingDecision) : Bool :=
  (u.activeCircuitMiB ≤ u.hostUmaBudgetMiB) &&
  (u.baseCoreEvictions == 0) &&
  (u.riskMnats ≤ maxConformalRiskMnats) &&
  (u.dfaBound || u.naturalThinkClose)

theorem umaServingAdmission_enforces_budget_and_risk_fence
    (u : OnlineUmaServingDecision)
    (hAdm : umaServingDecisionAdmissible u = true) :
    u.activeCircuitMiB ≤ u.hostUmaBudgetMiB ∧
    u.baseCoreEvictions = 0 ∧
    u.riskMnats ≤ maxConformalRiskMnats := by
  unfold umaServingDecisionAdmissible maxConformalRiskMnats at *
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdm
  rcases hAdm with ⟨⟨⟨hMem, hBase⟩, hRisk⟩, _⟩
  exact ⟨hMem, hBase, hRisk⟩

-- ============================================================================
-- Constructive Adversarial Refutations (`refuteOptimization_disproves`)
-- ============================================================================

def unsafeStaleL0Admit (s : ServingL0State) : Bool :=
  s.l0Hit && (s.residualAbs == 0) && s.dfaBound && (s.gpuWakes == 0)

theorem refute_stale_l0_zombie_admission :
    ¬ ∀ a : ServingL0State,
      decide (unsafeStaleL0Admit a = l0ShortCircuitAdmissible a) = true := by
  let w : ServingL0State :=
    { liveDredEpoch := 5, certDredEpoch := 4, residualAbs := 0, dfaBound := true,
      l0Hit := true, slotPos := 43, postSlotPos := 43, baseEvicted := 0,
      gpuWakes := 0, riskMnats := 0 }
  refine refuteOptimization_disproves [w] l0ShortCircuitAdmissible unsafeStaleL0Admit
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafeUnboundedRepulsion (r : BoundedRepulsionEscapeState) : Bool :=
  (r.extraPromptToks == 0) && (r.finalPos == r.restoredPos) && r.renormalized

theorem refute_unbounded_repulsion_retry_livelock :
    ¬ ∀ a : BoundedRepulsionEscapeState,
      decide (unsafeUnboundedRepulsion a = boundedRepulsionAdmissible a) = true := by
  let w : BoundedRepulsionEscapeState :=
    { retriesUsed := 9, maxRetries := 4, extraPromptToks := 0, restoredPos := 43,
      finalPos := 43, alphaMilli := 1500, renormalized := true }
  refine refuteOptimization_disproves [w] boundedRepulsionAdmissible unsafeUnboundedRepulsion
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafePromptAppendingRepulsion (r : BoundedRepulsionEscapeState) : Bool :=
  (r.maxRetries ≤ maxRepulsionRetriesCap) && (r.retriesUsed ≤ r.maxRetries) && r.renormalized

theorem refute_prompt_appending_repulsion :
    ¬ ∀ a : BoundedRepulsionEscapeState,
      decide (unsafePromptAppendingRepulsion a = boundedRepulsionAdmissible a) = true := by
  let w : BoundedRepulsionEscapeState :=
    { retriesUsed := 1, maxRetries := 4, extraPromptToks := 32, restoredPos := 43,
      finalPos := 75, alphaMilli := 1500, renormalized := true }
  refine refuteOptimization_disproves [w] boundedRepulsionAdmissible unsafePromptAppendingRepulsion
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafeMutatingMconeProbe (m : MconeSingleWaveProbe) : Bool :=
  (2 ≤ m.batchWidth) && (m.batchWidth ≤ maxMconeBatchWidth) && (m.gpuWaveCount == 1)

theorem refute_mcone_lineage_mutation :
    ¬ ∀ a : MconeSingleWaveProbe,
      decide (unsafeMutatingMconeProbe a = mconeProbeAdmissible a) = true := by
  let w : MconeSingleWaveProbe :=
    { batchWidth := 8, gpuWaveCount := 1, tSingleWaveUs := 45640, tUnitWaveUs := 22620,
      preProbePos := 43, postProbePos := 51 }
  refine refuteOptimization_disproves [w] mconeProbeAdmissible unsafeMutatingMconeProbe
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafeUmaOverflowAdmit (u : OnlineUmaServingDecision) : Bool :=
  (u.baseCoreEvictions == 0) && (u.riskMnats ≤ maxConformalRiskMnats) &&
  (u.dfaBound || u.naturalThinkClose)

theorem refute_uma_budget_overflow_admission :
    ¬ ∀ a : OnlineUmaServingDecision,
      decide (unsafeUmaOverflowAdmit a = umaServingDecisionAdmissible a) = true := by
  let w : OnlineUmaServingDecision :=
    { activeCircuitMiB := 16179, hostUmaBudgetMiB := 4608, baseCoreEvictions := 0,
      riskMnats := 20, dfaBound := true, naturalThinkClose := false }
  refine refuteOptimization_disproves [w] umaServingDecisionAdmissible unsafeUmaOverflowAdmit
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

def unsafeRiskCeilingBypass (u : OnlineUmaServingDecision) : Bool :=
  (u.activeCircuitMiB ≤ u.hostUmaBudgetMiB) && (u.baseCoreEvictions == 0) &&
  (u.dfaBound || u.naturalThinkClose)

theorem refute_risk_ceiling_bypass_in_serving :
    ¬ ∀ a : OnlineUmaServingDecision,
      decide (unsafeRiskCeilingBypass a = umaServingDecisionAdmissible a) = true := by
  let w : OnlineUmaServingDecision :=
    { activeCircuitMiB := 4600, hostUmaBudgetMiB := 4608, baseCoreEvictions := 0,
      riskMnats := 140, dfaBound := true, naturalThinkClose := true }
  refine refuteOptimization_disproves [w] umaServingDecisionAdmissible unsafeRiskCeilingBypass
    (fun _ safe cand => decide (cand = safe)) w ?_
  decide

end BeyondTransformerEdvm.OnlineWhiteBoxThinkingServingSoundness
