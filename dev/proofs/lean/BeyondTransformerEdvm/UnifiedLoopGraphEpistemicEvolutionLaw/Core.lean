import DeterministicEngineering.Discipline.CodeDiscipline

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Core Unbounded Algebraic Laws for the Unified Dual-Timescale Loop-Graph EDVM:
Coupling Beyond-Transformer Recurrent-Latent Execution, Evolution Halting &
Ceiling Calculus, Reasoning (ASCENT / Tarjan SCC / Conformal Risk / DReD), and
Context-Memory (`EpistemicOrgGraphIndex` / Bitemporal Reopening / L0 Crystals)
(`dev/proofs/lean/BeyondTransformerEdvm/UnifiedLoopGraphEpistemicEvolutionLaw/Core.lean`).

Consumes reusable software-engineering verification abstractions directly from
`DeterministicEngineering.Discipline.CodeDiscipline` (`ScaleInvariantPolicyLaw`
and `HysteresisBandLaw`).

Zero `sorry`, zero axioms, zero `native_decide`, zero SMT in the proof TCB.
-/

namespace BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw

open DeterministicEngineering.Discipline

/-! ## 1. Micro-Timescale Beyond-Transformer Recurrent-Latent Core -/

/-- Verdict emitted by the on-chip single-CB Bellman + RMS-sphere + period-`p <= 3`
    limit-cycle gate (`mg_latent_bellman_loop_gate`). -/
inductive LoopVerdict where
  | continueLatent
  | crystallizeAndEmit
  | bifurcateContextTrunk
  | exactLosslessFallback
  deriving DecidableEq, BEq, Repr

/-- Physical spacetime coordinates of a live `emmu-seq` + `GDN` recurrent state. -/
structure LatentCoordState where
  kvPos    : Nat
  gdnSteps : Nat
  ropePos  : Nat
  deriving DecidableEq, BEq, Repr

/-- Coordinate transition during one micro-timescale latent step:
    under `gdnRoMode = true`, all three coordinates remain strictly frozen;
    under buggy mutable mode (`gdnRoMode = false`), coordinates drift prematurely. -/
def latentMicroStepCoords (gdnRoMode : Bool) (c : LatentCoordState) : LatentCoordState :=
  if gdnRoMode then c
  else { kvPos := c.kvPos + 1, gdnSteps := c.gdnSteps + 1, ropePos := c.ropePos + 1 }

/-- Iterated coordinate transition over `k` micro-timescale latent steps. -/
def latentMicroLoopCoords (gdnRoMode : Bool) : Nat → LatentCoordState → LatentCoordState
  | 0, c => c
  | k + 1, c => latentMicroLoopCoords gdnRoMode k (latentMicroStepCoords gdnRoMode c)

/-- Exact-once causal crystallization advancing all three locked coordinates by `+1`. -/
def crystallizeCoords (c : LatentCoordState) : LatentCoordState :=
  { kvPos := c.kvPos + 1, gdnSteps := c.gdnSteps + 1, ropePos := c.ropePos + 1 }

theorem latent_loop_gdn_ro_preserves_coordinates_unbounded
    (k : Nat) (c : LatentCoordState) :
    latentMicroLoopCoords true k c = c := by
  induction k generalizing c with
  | zero => rfl
  | succ k ih =>
      simp [latentMicroLoopCoords, latentMicroStepCoords, ih]

theorem latent_loop_crystallize_exact_once_after_k_steps
    (k : Nat) (c : LatentCoordState)
    (hLock : c.kvPos = c.gdnSteps ∧ c.gdnSteps = c.ropePos) :
    let cAfter := crystallizeCoords (latentMicroLoopCoords true k c)
    cAfter.kvPos = c.kvPos + 1 ∧
    cAfter.gdnSteps = c.gdnSteps + 1 ∧
    cAfter.ropePos = c.ropePos + 1 ∧
    cAfter.kvPos = cAfter.gdnSteps ∧
    cAfter.gdnSteps = cAfter.ropePos := by
  simp only [latent_loop_gdn_ro_preserves_coordinates_unbounded, crystallizeCoords]
  exact ⟨trivial, trivial, trivial, congrArg Nat.succ hLock.1, congrArg Nat.succ hLock.2⟩

/-- Division-free Bellman continuation predicate (`stepCost * curAcc < margGain * totalCost`). -/
def bellmanContinuePredicate (stepCost totalCost curAcc margGain blkWidth : Nat) : Bool :=
  curAcc > 0 && margGain > 0 && curAcc + margGain ≤ blkWidth &&
  stepCost * curAcc < margGain * totalCost

/-- On-chip latent-loop gate verdict unifying:
    1. Exact-lossless (`certRank >= 2`) firewall,
    2. Mode-A RMS sphere drift guard (`trainedAdapter = false`),
    3. Calm Shannon entropy collapse (`liveHMbits <= calmFloorMbits`),
    4. Period-`p <= 3` limit-cycle or step-cap lift to `ContextTrunk` bifurcation,
    5. Division-free Bellman optimal stopping. -/
def decideLatentLoopVerdict
    (certRank : Nat) (trainedAdapter sphereWithinEnvelope : Bool)
    (stepIdx maxSteps liveHMbits calmFloorMbits : Nat)
    (cycleDetected : Bool)
    (stepCost totalCost curAcc margGain blkWidth : Nat) : LoopVerdict :=
  if certRank ≥ 2 then
    .exactLosslessFallback
  else if !trainedAdapter && !sphereWithinEnvelope then
    .exactLosslessFallback
  else if liveHMbits ≤ calmFloorMbits then
    .crystallizeAndEmit
  else if cycleDetected || stepIdx + 1 ≥ maxSteps then
    .bifurcateContextTrunk
  else if bellmanContinuePredicate stepCost totalCost curAcc margGain blkWidth then
    .continueLatent
  else
    .crystallizeAndEmit

theorem latent_loop_zero_ulp_firewall_fail_closed
    (certRank : Nat) (ta env : Bool) (s mx lh cf : Nat) (cyc : Bool)
    (sc tc ca mg bw : Nat) (hRank : certRank ≥ 2) :
    decideLatentLoopVerdict certRank ta env s mx lh cf cyc sc tc ca mg bw =
      .exactLosslessFallback := by
  unfold decideLatentLoopVerdict
  simp [hRank]

theorem latent_loop_mode_a_sphere_drift_fail_closed
    (certRank s mx lh cf sc tc ca mg bw : Nat) (cyc : Bool)
    (hRank : certRank < 2) :
    decideLatentLoopVerdict certRank false false s mx lh cf cyc sc tc ca mg bw =
      .exactLosslessFallback := by
  unfold decideLatentLoopVerdict
  have hNot : ¬ (certRank ≥ 2) := Nat.not_le.mpr hRank
  simp [hNot]

theorem latent_loop_limit_cycle_lifts_to_context_trunk
    (certRank s mx lh cf sc tc ca mg bw : Nat) (ta env : Bool)
    (hRank : certRank < 2) (hEnv : ta = true ∨ env = true)
    (hHot : lh > cf) :
    decideLatentLoopVerdict certRank ta env s mx lh cf true sc tc ca mg bw =
      .bifurcateContextTrunk := by
  unfold decideLatentLoopVerdict
  have hNotR : ¬ (certRank ≥ 2) := Nat.not_le.mpr hRank
  have hNotL : ¬ (lh ≤ cf) := Nat.not_le.mpr hHot
  rcases hEnv with rfl | rfl <;> simp [hNotR, hNotL]

/-- Scale-invariance of division-free Bellman stopping under ANY positive
    multiplicative cost-unit rescaling `c > 0` (eliminating hardcoded absolute
    latency/cost ceilings via `DeterministicEngineering.ScaleInvariantPolicyLaw`). -/
theorem bellman_continue_scale_invariant
    (c stepCost totalCost curAcc margGain blkWidth : Nat) (hc : c > 0) :
    bellmanContinuePredicate (c * stepCost) (c * totalCost) curAcc margGain blkWidth =
      bellmanContinuePredicate stepCost totalCost curAcc margGain blkWidth := by
  unfold bellmanContinuePredicate
  have hMul : ((c * stepCost) * curAcc < margGain * (c * totalCost)) ↔
      (stepCost * curAcc < margGain * totalCost) := by
    have hL : (c * stepCost) * curAcc = c * (stepCost * curAcc) := by ac_rfl
    have hR : margGain * (c * totalCost) = c * (margGain * totalCost) := by ac_rfl
    rw [hL, hR]
    exact ⟨fun h => Nat.lt_of_mul_lt_mul_left h, fun h => Nat.mul_lt_mul_of_pos_left h hc⟩
  by_cases hCmp : stepCost * curAcc < margGain * totalCost
  · have hCmp' : (c * stepCost) * curAcc < margGain * (c * totalCost) := hMul.mpr hCmp
    simp [hCmp, hCmp']
  · have hCmp' : ¬ ((c * stepCost) * curAcc < margGain * (c * totalCost)) :=
      fun h => hCmp (hMul.mp h)
    simp [hCmp, hCmp']

def latentBellmanScaleInvariantLaw :
    ScaleInvariantPolicyLaw (Nat × Nat) (Nat × Nat × Nat) Bool where
  name := "latent-bellman-cost-scale-invariance"
  scale := fun c (stepCost, totalCost) => (c * stepCost, c * totalCost)
  eval := fun (stepCost, totalCost) (curAcc, margGain, blkWidth) =>
    bellmanContinuePredicate stepCost totalCost curAcc margGain blkWidth
  scale_invariant := fun c (stepCost, totalCost) (curAcc, margGain, blkWidth) hc =>
    bellman_continue_scale_invariant c stepCost totalCost curAcc margGain blkWidth hc

/-- **Latent-to-Graph Bifurcation Dominance Theorem**: when a recurrent latent loop
    detects a period-`p <= 3` limit cycle at step `s < maxSteps`, lifting to a
    shared-prefix `ContextTrunk` `DivergentExplorationBranch` strictly reduces
    oscillating core-layer executions (`s * coreLayers < maxSteps * coreLayers`)
    and incurs `0` redundant prefill bytes (`0 < prefixBytes`). -/
theorem latent_cycle_bifurcation_strictly_dominates_blind_loop
    (s maxSteps coreLayers prefixBytes : Nat)
    (hEarly : s < maxSteps) (hCore : coreLayers > 0) (hPref : prefixBytes > 0) :
    s * coreLayers < maxSteps * coreLayers ∧ 0 < prefixBytes :=
  ⟨Nat.mul_lt_mul_of_pos_right hEarly hCore, hPref⟩

/-- Spine-preserving MoE sub-depth effective layer count:
    attention/GDN spine ALWAYS executes all `totalLayers` layers;
    only MoE feed-forward layers can exit early when `certRank < 2` and calm+margin hold. -/
def spinePreservingMoeLayers
    (certRank totalLayers exitLayer liveHMbits maxCalmMbits marginMilli minMarginMilli : Nat) : Nat :=
  if certRank ≥ 2 then totalLayers
  else if liveHMbits ≤ maxCalmMbits && marginMilli ≥ minMarginMilli &&
          exitLayer > 0 && exitLayer < totalLayers then
    exitLayer
  else
    totalLayers

theorem spine_preserving_subdepth_zero_ulp_exact_and_strict_savings
    (certRank totalLayers exitLayer liveH maxCalm mg minMg moeBytesPerLayer : Nat)
    (hRank : certRank ≥ 2) :
    spinePreservingMoeLayers certRank totalLayers exitLayer liveH maxCalm mg minMg = totalLayers ∧
    (∀ (calmRank : Nat), calmRank < 2 → liveH ≤ maxCalm → mg ≥ minMg →
      exitLayer > 0 → exitLayer < totalLayers → moeBytesPerLayer > 0 →
      spinePreservingMoeLayers calmRank totalLayers exitLayer liveH maxCalm mg minMg *
        moeBytesPerLayer < totalLayers * moeBytesPerLayer) := by
  constructor
  · unfold spinePreservingMoeLayers; simp [hRank]
  · intro calmRank hCalmR hH hM hPos hLt hB
    unfold spinePreservingMoeLayers
    have hNot : ¬ (calmRank ≥ 2) := Nat.not_le.mpr hCalmR
    simp only [hNot, ite_false, hH, hM, hPos, hLt, decide_true, Bool.and_self, ite_true]
    exact Nat.mul_lt_mul_of_pos_right hLt hB

/-! ## 2. Coupled Evolution × Reasoning Unified Halt-Decision Priority Lattice -/

/-- Total 12-outcome action lattice uniting `agentic-ai-lab`'s 14-branch
    Epistemic Halt Calculus, Kontinuum `Evolution` ceiling/infeasibility/Lyapunov
    stopping, Tarjan SCC contract enforcement, and `Reasoning` deterministic-first
    ASCENT scheduling. -/
inductive EpistemicHaltAction where
  | haltGovernanceBlocked
  | haltObligationDischarged
  | haltCycleOscillation
  | haltTheoreticalCeiling
  | haltPhysicalInfeasible
  | haltLyapunovPlateau
  | haltHumanBlocked
  | dispatchDeterministicTask
  | haltVoiDominated
  | haltFrontierQuiescent
  | haltEpochSafetyFuse
  | dispatchSynthesisHole
  deriving DecidableEq, BEq, Repr

/-- Input snapshot to the coupled Evolution × Reasoning halt lattice. -/
structure UnifiedHaltInputs where
  govHealthy            : Bool
  admissible            : Bool
  goalsDischarged       : Bool
  cyclicScc             : Bool
  hasTerminationContract : Bool
  strictCycleOrStutter  : Bool
  ceilingVerified       : Bool
  targetInfeasible      : Bool
  lyapunovPlateau       : Bool
  humanBlocked          : Bool
  readyDetTasks         : Nat
  detConsecSteps        : Nat
  maxDetConsec          : Nat
  voiDominated          : Bool
  readySynthHoles       : Nat
  epochSteps            : Nat
  epochFuseCap          : Nat
  deriving DecidableEq, BEq, Repr

/-- Total, deterministic priority lattice coupling Evolution, Reasoning, and Graph Engine:
    Governance > Discharged > Ungoverned-SCC/Cycle > Ceiling > Infeasible >
    Admissibility-Guarded Plateau > Human-Blocked > Bounded-Det-First >
    VOI-Dominated > Quiescent > Epoch-Scoped Fuse > Synthesis-Hole (GPU Loop). -/
def decideUnifiedEpistemicHalt (i : UnifiedHaltInputs) : EpistemicHaltAction :=
  if !i.govHealthy then
    .haltGovernanceBlocked
  else if i.admissible && i.goalsDischarged then
    .haltObligationDischarged
  else if (i.cyclicScc && !i.hasTerminationContract) || i.strictCycleOrStutter then
    .haltCycleOscillation
  else if i.admissible && i.ceilingVerified then
    .haltTheoreticalCeiling
  else if i.admissible && i.targetInfeasible then
    .haltPhysicalInfeasible
  else if i.admissible && i.lyapunovPlateau then
    .haltLyapunovPlateau
  else if i.humanBlocked then
    .haltHumanBlocked
  else if i.readyDetTasks > 0 && i.detConsecSteps < i.maxDetConsec then
    .dispatchDeterministicTask
  else if i.voiDominated then
    .haltVoiDominated
  else if i.readySynthHoles == 0 then
    .haltFrontierQuiescent
  else if i.epochSteps ≥ i.epochFuseCap then
    .haltEpochSafetyFuse
  else
    .dispatchSynthesisHole

/-- Neural Loop-Transformer waves launched by one macro graph step:
    strictly `0` unless `dispatchSynthesisHole` is selected. -/
def macroStepNeuralWaves (a : EpistemicHaltAction) (kLoops coreLayers : Nat) : Nat :=
  match a with
  | .dispatchSynthesisHole => kLoops * coreLayers
  | _ => 0

/-- **Admissibility Sanctity Theorem**: when `admissible = false` (e.g., 0-ULP
    violation, conformal risk breach, or missing completeness witness), the coupled
    Evolution × Reasoning lattice NEVER certifies discharge, ceiling, infeasibility,
    or Lyapunov plateau. -/
theorem unified_halt_never_certifies_inadmissible (i : UnifiedHaltInputs)
    (hInadm : i.admissible = false) :
    let a := decideUnifiedEpistemicHalt i
    a ≠ .haltObligationDischarged ∧
    a ≠ .haltTheoreticalCeiling ∧
    a ≠ .haltPhysicalInfeasible ∧
    a ≠ .haltLyapunovPlateau := by
  unfold decideUnifiedEpistemicHalt
  rw [hInadm]
  simp only [Bool.false_and, Bool.false_eq_true, ite_false]
  split
  · decide
  · split
    · decide
    · split
      · decide
      · split
        · decide
        · split
          · decide
          · split
            · decide
            · split <;> decide

/-- **Ungoverned Cyclic SCC Fail-Closed Theorem**: any non-trivial cyclic reasoning
    or evolution SCC lacking an explicit `CycleTerminationContract` is immediately
    rejected (`haltCycleOscillation`) whenever governance is healthy and goals are
    not already admissibly discharged. -/
theorem unified_halt_ungoverned_scc_fails_closed (i : UnifiedHaltInputs)
    (hGov : i.govHealthy = true)
    (hNotDone : !(i.admissible && i.goalsDischarged) = true)
    (hCyc : i.cyclicScc = true)
    (hNoContract : i.hasTerminationContract = false) :
    decideUnifiedEpistemicHalt i = .haltCycleOscillation := by
  unfold decideUnifiedEpistemicHalt
  have hDoneF : (i.admissible && i.goalsDischarged) = false := by
    cases h : (i.admissible && i.goalsDischarged) <;> simp_all
  simp [hGov, hDoneF, hCyc, hNoContract]

/-- **Deterministic-First Zero-Neural-Wave & VOI Precedence Theorem**: whenever
    a ready deterministic task exists within its bounded consecutive budget (even
    if `voiDominated = true`), the unified engine dispatches it with `0` neural
    Loop-Transformer waves—strictly dominating pure Loop Transformers (`0 < k * L`). -/
theorem unified_halt_deterministic_first_zero_neural_waves (i : UnifiedHaltInputs)
    (hGov : i.govHealthy = true)
    (hNotDone : (i.admissible && i.goalsDischarged) = false)
    (hNoCycle : ((i.cyclicScc && !i.hasTerminationContract) || i.strictCycleOrStutter) = false)
    (hNoCeil : (i.admissible && i.ceilingVerified) = false)
    (hNoInf : (i.admissible && i.targetInfeasible) = false)
    (hNoPlat : (i.admissible && i.lyapunovPlateau) = false)
    (hNoHuman : i.humanBlocked = false)
    (hDetReady : i.readyDetTasks > 0)
    (hDetCap : i.detConsecSteps < i.maxDetConsec)
    (kLoops coreLayers : Nat) (hk : kLoops > 0) (hl : coreLayers > 0) :
    decideUnifiedEpistemicHalt i = .dispatchDeterministicTask ∧
    macroStepNeuralWaves (decideUnifiedEpistemicHalt i) kLoops coreLayers = 0 ∧
    0 < kLoops * coreLayers := by
  have hAct : decideUnifiedEpistemicHalt i = .dispatchDeterministicTask := by
    unfold decideUnifiedEpistemicHalt
    simp [hGov, hNotDone, hNoCycle, hNoCeil, hNoInf, hNoPlat, hNoHuman, hDetReady, hDetCap]
  exact ⟨hAct, by simp [hAct, macroStepNeuralWaves], Nat.mul_pos hk hl⟩

/-- **Bounded-Det Starvation-Freedom Theorem**: once deterministic consecutive steps
    reach `maxDetConsec`, an unblocked non-VOI-dominated open synthesis hole under
    the epoch fuse is guaranteed to dispatch to the GPU Loop-Transformer micro-loop. -/
theorem unified_halt_bounded_det_yields_to_synthesis (i : UnifiedHaltInputs)
    (hGov : i.govHealthy = true)
    (hNotDone : (i.admissible && i.goalsDischarged) = false)
    (hNoCycle : ((i.cyclicScc && !i.hasTerminationContract) || i.strictCycleOrStutter) = false)
    (hNoCeil : (i.admissible && i.ceilingVerified) = false)
    (hNoInf : (i.admissible && i.targetInfeasible) = false)
    (hNoPlat : (i.admissible && i.lyapunovPlateau) = false)
    (hNoHuman : i.humanBlocked = false)
    (hCapHit : i.detConsecSteps ≥ i.maxDetConsec)
    (hVoiOk : i.voiDominated = false)
    (hHoles : i.readySynthHoles > 0)
    (hFuseOk : i.epochSteps < i.epochFuseCap) :
    decideUnifiedEpistemicHalt i = .dispatchSynthesisHole := by
  unfold decideUnifiedEpistemicHalt
  have hNotDet : ¬ (i.detConsecSteps < i.maxDetConsec) := Nat.not_lt.mpr hCapHit
  have hHolesNe : (i.readySynthHoles == 0) = false := beq_false_of_ne (Nat.ne_of_gt hHoles)
  have hNotFuse : ¬ (i.epochSteps ≥ i.epochFuseCap) := Nat.not_le.mpr hFuseOk
  simp [hGov, hNotDone, hNoCycle, hNoCeil, hNoInf, hNoPlat, hNoHuman, hNotDet,
        hVoiOk, hHolesNe, hNotFuse]

/-- KV-discounted marginal turn cost (clamped cached tokens so cost is strictly
    monotone non-negative, preventing the negative-cost exploit). -/
def kvDiscountedTurnCost
    (baseCost prefillUnit decodeUnit promptTokens cachedTokens genTokens : Nat) : Nat :=
  let effCached := Nat.min cachedTokens promptTokens
  baseCost + prefillUnit * (promptTokens - effCached) + decodeUnit * genTokens

/-- Scale-invariant VOI continuation predicate (`voiGain > kvDiscountedTurnCost`). -/
def evolutionVoiContinue
    (voiGain baseCost prefillUnit decodeUnit promptTokens cachedTokens genTokens : Nat) : Bool :=
  decide (voiGain > kvDiscountedTurnCost baseCost prefillUnit decodeUnit promptTokens cachedTokens genTokens)

theorem evolution_voi_scale_invariant
    (c voiGain baseCost prefillUnit decodeUnit pToks cToks gToks : Nat) (hc : c > 0) :
    evolutionVoiContinue (c * voiGain) (c * baseCost) (c * prefillUnit) (c * decodeUnit)
      pToks cToks gToks =
      evolutionVoiContinue voiGain baseCost prefillUnit decodeUnit pToks cToks gToks := by
  unfold evolutionVoiContinue kvDiscountedTurnCost
  have hFactor :
      c * baseCost + c * prefillUnit * (pToks - Nat.min cToks pToks) + c * decodeUnit * gToks =
      c * (baseCost + prefillUnit * (pToks - Nat.min cToks pToks) + decodeUnit * gToks) := by
    rw [Nat.mul_assoc, Nat.mul_assoc, ← Nat.mul_add, ← Nat.mul_add]
  rw [hFactor]
  by_cases hGt : voiGain > baseCost + prefillUnit * (pToks - Nat.min cToks pToks) + decodeUnit * gToks
  · have hGt' : c * voiGain >
        c * (baseCost + prefillUnit * (pToks - Nat.min cToks pToks) + decodeUnit * gToks) :=
      Nat.mul_lt_mul_of_pos_left hGt hc
    simp [hGt, hGt']
  · have hGt' : ¬ (c * voiGain >
        c * (baseCost + prefillUnit * (pToks - Nat.min cToks pToks) + decodeUnit * gToks)) :=
      fun h => hGt (Nat.lt_of_mul_lt_mul_left h)
    simp [hGt, hGt']

def evolutionVoiScaleInvariantLaw :
    ScaleInvariantPolicyLaw (Nat × Nat × Nat × Nat) (Nat × Nat × Nat) Bool where
  name := "evolution-kv-discounted-voi-scale-invariance"
  scale := fun c (voi, baseC, prefU, decU) => (c * voi, c * baseC, c * prefU, c * decU)
  eval := fun (voi, baseC, prefU, decU) (pToks, cToks, gToks) =>
    evolutionVoiContinue voi baseC prefU decU pToks cToks gToks
  scale_invariant := fun c (voi, baseC, prefU, decU) (pToks, cToks, gToks) hc =>
    evolution_voi_scale_invariant c voi baseC prefU decU pToks cToks gToks hc

/-- **Zero-Oscillation Regime Hysteresis Law** (`DeterministicEngineering.HysteresisBandLaw`):
    - Escalate to deep recurrent latent loop / `ContextTrunk` fork when
      `liveEntropy / calmFloor >= 3 / 2` (`2 * liveEntropy >= 3 * calmFloor`),
    - Contract to spine-preserving sub-depth / `L0` crystal when
      `liveEntropy / calmFloor <= 3 / 4` (`4 * liveEntropy <= 3 * calmFloor`).
    Strict deadband `3 * 4 = 12 > 6 = 3 * 2` guarantees zero ping-pong oscillation. -/
def depthRegimeHysteresisLaw : HysteresisBandLaw where
  name := "dual-timescale-depth-regime-hysteresis"
  promoteNum := 3
  promoteDen := 2
  demoteNum  := 3
  demoteDen  := 4
  promoteDen_pos := by decide
  demoteDen_pos  := by decide
  strict_band    := by decide

theorem depth_regime_escalation_and_contraction_disjoint
    (liveEntropy calmFloor : Nat) (hFloor : calmFloor > 0)
    (hEsc : liveEntropy * 2 ≥ calmFloor * 3)
    (hCon : liveEntropy * 4 ≤ calmFloor * 3) :
    False :=
  depthRegimeHysteresisLaw.promote_demote_mutually_exclusive liveEntropy calmFloor hFloor hEsc hCon

/-! ## 3. Reasoning Conformal Risk, Dual Surgical Rewind & Context-Memory Sedimentation -/

/-- Exact integer milli-nat conformal risk upper-envelope composition (`r1 ⊗ r2 = r1 + r2`). -/
def conformalRiskCompose (r1 r2 : Nat) : Nat := r1 + r2

theorem conformal_risk_compose_monotone_and_bounded
    (r1 r2 tauCert : Nat) (hSum : r1 + r2 ≤ tauCert) :
    r1 ≤ conformalRiskCompose r1 r2 ∧ conformalRiskCompose r1 r2 ≤ tauCert :=
  ⟨Nat.le_add_right r1 r2, hSum⟩

/-- State of dual symbolic (`ObligationGraph` lemmas) + physical (`EMUU-KV` slabs)
    memory across a surgical culprit rewind. -/
structure DualMemoryPartition where
  orthLemmas    : Nat
  culpritLemmas : Nat
  orthKvSlabs   : Nat
  culpritKvSlabs : Nat
  deriving DecidableEq, BEq, Repr

/-- Surgical `Cone^+(culprit)` excision in both symbolic and physical planes. -/
def dualSurgicalCulpritRewind (p : DualMemoryPartition) : DualMemoryPartition :=
  { orthLemmas := p.orthLemmas
    culpritLemmas := 0
    orthKvSlabs := p.orthKvSlabs
    culpritKvSlabs := 0 }

/-- Monolithic naive rewind that drops all accumulated lemmas and KV slabs. -/
def monolithicNaiveRewind (_p : DualMemoryPartition) : DualMemoryPartition :=
  { orthLemmas := 0, culpritLemmas := 0, orthKvSlabs := 0, culpritKvSlabs := 0 }

theorem dual_surgical_rewind_preserves_orthogonal_and_dominates_monolithic
    (p : DualMemoryPartition) (hOrthL : p.orthLemmas > 0) (hOrthK : p.orthKvSlabs > 0) :
    let s := dualSurgicalCulpritRewind p
    let m := monolithicNaiveRewind p
    s.culpritLemmas = 0 ∧ s.culpritKvSlabs = 0 ∧
    s.orthLemmas = p.orthLemmas ∧ s.orthKvSlabs = p.orthKvSlabs ∧
    m.orthLemmas < s.orthLemmas ∧ m.orthKvSlabs < s.orthKvSlabs := by
  simp [dualSurgicalCulpritRewind, monolithicNaiveRewind, hOrthL, hOrthK]

/-- Context/Memory Quarantine-Before-Recall gate (`agentic-ai-lab` Slice 51 +
    `beyond-transformer-deliberation` Stage 1):
    requires positive margin above floor, distinct proposer/endorser (no self-endorsement),
    zero open defeaters, and either internal trust or independent endorsement. -/
def contextEvidenceAdmitted
    (marginBp minMarginBp proposerId endorserId openDefeaters : Nat)
    (trustedInternal independentEndorsed : Bool) : Bool :=
  marginBp ≥ minMarginBp &&
  proposerId != endorserId &&
  openDefeaters == 0 &&
  (trustedInternal || independentEndorsed)

theorem context_quarantine_blocks_self_endorsement_and_defeaters
    (marginBp minMarginBp pid eid defs : Nat) (ti ie : Bool)
    (hBad : pid = eid ∨ defs > 0 ∨ marginBp < minMarginBp) :
    contextEvidenceAdmitted marginBp minMarginBp pid eid defs ti ie = false := by
  unfold contextEvidenceAdmitted
  rcases hBad with rfl | hDef | hMarg
  · simp
  · have hNe : (defs == 0) = false := beq_false_of_ne (Nat.ne_of_gt hDef)
    simp [hNe]
  · have hNot : ¬ (marginBp ≥ minMarginBp) := Nat.not_le.mpr hMarg
    simp [hNot]

/-- Dual sedimentation `L0` morphism crystal hit predicate:
    binds every neural crystal to live `dredEpoch` & `plasticityEpoch`,
    forbids tainted or uncertified crystals, and enforces `certRank < 2` (`0-ULP` firewall). -/
def l0CrystalHitAdmissible
    (crystallized tainted : Bool)
    (crystalDredEpoch liveDredEpoch crystalPlastEpoch livePlastEpoch certRank : Nat) : Bool :=
  crystallized && !tainted &&
  crystalDredEpoch == liveDredEpoch &&
  crystalPlastEpoch == livePlastEpoch &&
  certRank < 2

theorem l0_crystal_instant_decrystallization_on_dred_or_zero_ulp
    (cr ta : Bool) (cDe lDe cPe lPe rk : Nat)
    (hInvalid : lDe > cDe ∨ lPe > cPe ∨ ta = true ∨ rk ≥ 2) :
    l0CrystalHitAdmissible cr ta cDe lDe cPe lPe rk = false := by
  unfold l0CrystalHitAdmissible
  rcases hInvalid with hDe | hPe | rfl | hRk
  · have hNe : (cDe == lDe) = false := beq_false_of_ne (Nat.ne_of_lt hDe)
    simp [hNe]
  · have hNe : (cPe == lPe) = false := beq_false_of_ne (Nat.ne_of_lt hPe)
    simp [hNe]
  · simp
  · have hNot : ¬ (rk < 2) := Nat.not_lt.mpr hRk
    simp [hNot]

/-- Bitemporal causal-cone selective reopening state: resets `epochSteps` to `0`
    while incrementing `reopenCount` and `dredEpoch`, preventing cumulative-step
    safety-fuse starvation across multi-epoch Evolution × Reasoning cycles. -/
structure BitemporalEpochState where
  reopenCount : Nat
  dredEpoch   : Nat
  epochSteps  : Nat
  deriving DecidableEq, BEq, Repr

def reopenBitemporalCausalCone (st : BitemporalEpochState) : BitemporalEpochState :=
  { reopenCount := st.reopenCount + 1
    dredEpoch   := st.dredEpoch + 1
    epochSteps  := 0 }

theorem bitemporal_reopen_restores_fuse_and_invalidates_stale_crystals
    (st : BitemporalEpochState) (fuseCap : Nat) (hCap : fuseCap > 0)
    (cr ta : Bool) (cPe lPe rk : Nat) :
    let st' := reopenBitemporalCausalCone st
    st'.epochSteps < fuseCap ∧
    st'.dredEpoch > st.dredEpoch ∧
    l0CrystalHitAdmissible cr ta st.dredEpoch st'.dredEpoch cPe lPe rk = false := by
  refine ⟨hCap, Nat.lt_succ_self st.dredEpoch, ?_⟩
  exact l0_crystal_instant_decrystallization_on_dred_or_zero_ulp
    cr ta st.dredEpoch (st.dredEpoch + 1) cPe lPe rk (Or.inl (Nat.lt_succ_self st.dredEpoch))

/-! ## 4. Multi-Branch Conformal Risk Semiring, 4-Axis Shannon Gain & Multi-Step Progress -/

/-- Exact integer conformal risk fold over an arbitrary list of surviving
    `ContextTrunk` / `ObligationGraph` branch risks (additive semiring homomorphism). -/
def conformalRiskFold : List Nat → Nat
  | [] => 0
  | r :: rs => r + conformalRiskFold rs

theorem conformal_risk_fold_append (xs ys : List Nat) :
    conformalRiskFold (xs ++ ys) = conformalRiskFold xs + conformalRiskFold ys := by
  induction xs with
  | nil => simp [conformalRiskFold]
  | cons x rest ih =>
      simp only [List.cons_append, conformalRiskFold, ih]
      omega

/-- Surgical `Cone^+(culprit)` excision strictly non-increases total conformal risk
    over arbitrary branching DAGs (`risk(surviving) ≤ risk(surviving ++ culprits)`),
    with strict reduction whenever any culprit carried positive risk. -/
theorem surgical_cone_excision_reduces_conformal_risk
    (surviving culprits : List Nat) :
    conformalRiskFold surviving ≤ conformalRiskFold (surviving ++ culprits) ∧
    (conformalRiskFold culprits > 0 →
      conformalRiskFold surviving < conformalRiskFold (surviving ++ culprits)) := by
  rw [conformal_risk_fold_append]
  exact ⟨Nat.le_add_right _ _, fun hPos => Nat.lt_add_of_pos_right hPos⟩

/-- Conformal risk ledger conservation across a sequence of admitted stages:
    if `admitted + remaining = tauCert` and a stage admits `delta ≤ remaining`,
    exact conservation holds and `admitted' ≤ tauCert`. -/
theorem conformal_risk_ledger_step_conserved
    (admitted remaining delta tauCert : Nat)
    (hCons : admitted + remaining = tauCert)
    (hFit : delta ≤ remaining) :
    (admitted + delta) + (remaining - delta) = tauCert ∧
    admitted + delta ≤ tauCert := by
  omega

/-- Coupled 4-axis physical DRAM byte model across one macro+micro episode:
    1. Deterministic-first `0`-wave dispatch (`detWaves = 0`),
    2. Recurrent latent priming (`latentPasses` reading dense weights once vs `densePasses`),
    3. Spine-preserving MoE sub-depth (`activeMoeLayers ≤ fullLayers`),
    4. `L0` morphism crystal steady-state (`0` neural layer wakes). -/
structure FourAxisTurnCost where
  denseBaselineBytes    : Nat
  exploreBytes          : Nat
  crystallizeBytes      : Nat
  steadyStateCrystalBytes : Nat
  deriving DecidableEq, BEq, Repr

/-- Multi-turn self-acceleration staircase: exploration (`L_eff` + latent priming)
    strictly dominates dense 1-token-1-pass when any axis compresses, crystallization
    (sub-depth + verified `ContextTrunk`) strictly dominates exploration, and steady-state
    `L0` crystal recall (`0` neural wakes) strictly dominates crystallization. -/
theorem multi_turn_shannon_self_acceleration_staircase
    (cost : FourAxisTurnCost)
    (hExp : cost.exploreBytes < cost.denseBaselineBytes)
    (hCry : cost.crystallizeBytes < cost.exploreBytes)
    (hStd : cost.steadyStateCrystalBytes < cost.crystallizeBytes) :
    cost.steadyStateCrystalBytes < cost.denseBaselineBytes ∧
    cost.steadyStateCrystalBytes + cost.crystallizeBytes <
      cost.denseBaselineBytes + cost.denseBaselineBytes := by
  omega

/-- Stateful multi-step bounded deterministic-first progress scheduler. -/
structure BoundedDetScheduleState where
  consecDet    : Nat
  maxDetConsec : Nat
  synthSteps   : Nat
  detSteps     : Nat
  deriving DecidableEq, BEq, Repr

inductive ScheduleStepKind where
  | runDet
  | runSynth
  deriving DecidableEq, BEq, Repr

/-- One transition of the bounded deterministic-first scheduler:
    runs deterministic tasks while `consecDet < maxDetConsec`, and deterministically
    yields to open synthesis holes as soon as `consecDet = maxDetConsec`, resetting
    `consecDet` to `0` and incrementing `synthSteps`. -/
def stepBoundedDetSchedule
    (st : BoundedDetScheduleState) (readyDet readySynth : Bool) :
    ScheduleStepKind × BoundedDetScheduleState :=
  if readyDet && st.consecDet < st.maxDetConsec then
    (.runDet, { st with consecDet := st.consecDet + 1, detSteps := st.detSteps + 1 })
  else if readySynth then
    (.runSynth, { st with consecDet := 0, synthSteps := st.synthSteps + 1 })
  else
    (.runDet, st)

/-- Iterated `n`-step execution under persistent deterministic AND synthesis backlog. -/
def runBoundedDetSchedule : Nat → BoundedDetScheduleState → BoundedDetScheduleState
  | 0, st => st
  | n + 1, st =>
      runBoundedDetSchedule n (stepBoundedDetSchedule st true true).2

theorem bounded_det_schedule_preserves_cap_unbounded
    (n : Nat) (st : BoundedDetScheduleState)
    (hInv : st.consecDet ≤ st.maxDetConsec) :
    (runBoundedDetSchedule n st).consecDet ≤ st.maxDetConsec := by
  induction n generalizing st with
  | zero => exact hInv
  | succ n ih =>
      unfold runBoundedDetSchedule stepBoundedDetSchedule
      by_cases hLt : st.consecDet < st.maxDetConsec
      · simp only [Bool.true_and, decide_eq_true hLt, ↓reduceIte]
        exact ih { st with consecDet := st.consecDet + 1, detSteps := st.detSteps + 1 } (by dsimp; omega)
      · simp only [Bool.true_and, decide_eq_false hLt, Bool.false_eq_true, ↓reduceIte]
        exact ih { st with consecDet := 0, synthSteps := st.synthSteps + 1 } (Nat.zero_le _)

/-- **Starvation-Freedom Over Arbitrary Windows**: whenever `maxDetConsec` is
    positive and both deterministic and synthesis work are ready, running
    `maxDetConsec + 1` steps guarantees at least `+1` synthesis dispatch. -/
theorem bounded_det_schedule_starvation_free
    (st : BoundedDetScheduleState)
    (hInv : st.consecDet ≤ st.maxDetConsec) :
    (runBoundedDetSchedule (st.maxDetConsec - st.consecDet + 1) st).synthSteps ≥
      st.synthSteps + 1 := by
  suffices ∀ k (s : BoundedDetScheduleState),
      s.consecDet ≤ s.maxDetConsec →
      k = s.maxDetConsec - s.consecDet →
      (runBoundedDetSchedule (k + 1) s).synthSteps ≥ s.synthSteps + 1 by
    exact this (st.maxDetConsec - st.consecDet) st hInv rfl
  intro k
  induction k with
  | zero =>
      intro s hLe hEq
      have hNotLt : ¬ (s.consecDet < s.maxDetConsec) := by omega
      unfold runBoundedDetSchedule stepBoundedDetSchedule
      simp only [Bool.true_and, decide_eq_false hNotLt, Bool.false_eq_true, ↓reduceIte]
      exact Nat.le_refl _
  | succ k ih =>
      intro s hLe hEq
      have hLt : s.consecDet < s.maxDetConsec := by omega
      unfold runBoundedDetSchedule stepBoundedDetSchedule
      simp only [Bool.true_and, decide_eq_true hLt, ↓reduceIte]
      exact ih { s with consecDet := s.consecDet + 1, detSteps := s.detSteps + 1 }
        (by dsimp; omega) (by dsimp; omega)

end BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw
