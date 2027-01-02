/-
  EpistemicGraphLoopHaltingSafety.lean
  ------------------------------------
  Formal Lean 4 verification for the Epistemic & Evidence-Driven Graph Loop
  Engine (`tao3k/agentic-ai-lab/modules/graph-engine/epistemic-graph-loop.ss`)
  and Kontinuum's `Reasoning.Evolution` Graph-Loop Projection
  (`reasoning/evolution/features/optimizer/graph-loop-projection.ss`):

    1. Theorem 1 (`obligation_discharged_halts_zero_wasted_turns`):
       When ASCENT proves all goal obligations are discharged by endorsed
       evidence (and governance is healthy), the Epistemic Graph Loop halts
       immediately (`decision = .obligationDischarged`) with ZERO wasted LLM
       oracle invocations.
    2. Theorem 2 (`deterministic_first_precedence_blocks_oracle_calls`):
       Whenever `readyDetTasks > 0` (and the goal is not yet discharged,
       governance is healthy, state is non-oscillating, and safety fuse is not
       reached), the loop strictly selects `.continueDeterministic` and NEVER
       invokes the LLM synthesis oracle.
    3. Theorem 3 (`lyapunov_plateau_and_oscillation_halting_soundness`):
       (a) Any repeated state digest (`stateDigest ∈ visited`) immediately halts
           fail-closed with `.cycleOscillationDetected` (preventing infinite
           oscillation cycles regardless of budget).
       (b) When `plateauStreak ≥ plateauWindow` and `headroomMilli ≤ epsMilli`
           (with no ready deterministic tasks), the loop halts scientifically
           with `.lyapunovPlateauVerified` without exhausting arbitrary turn caps.
    4. Theorem 4 (`bitemporal_cone_dirtiness_selectively_reopens_scc`):
       When an external bitemporal perturbation dirties the causal cone
       (`coneDirty = true`) and retracts a goal's supporting evidence,
       `reopenLoop` advances `perturbationEpoch` by +1, clears stale cycle
       digests, resets `plateauStreak = 0`, and transitions the loop back to
       active synthesis; when `coneDirty = false` and no evidence is retracted,
       the loop remains strictly invariant (0 unnecessary re-work).

  Zero external dependencies (pure Lean 4 core). Zero `sorry`. Zero custom axioms.
-/

namespace Kontinuum.Reasoning.EpistemicGraphLoop

inductive LoopDecision where
  | continueDeterministic
  | continueSynthesis
  | obligationDischarged
  | frontierQuiescentFixedPoint
  | lyapunovPlateauVerified
  | cycleOscillationDetected
  | blockedOnGovernance
  | blockedOnHuman
  | safetyFuseTripped
  deriving DecidableEq, Repr

structure LoopPolicy where
  headroomEpsMilli : Nat
  plateauWindow    : Nat
  safetyFuseCap    : Nat
  deriving DecidableEq, Repr

structure LoopSnapshot where
  governanceHealthy  : Bool
  allGoalsDischarged : Bool
  readyDetTasks      : Nat
  readySynthHoles    : Nat
  blockedOnHuman     : Nat
  frontierRemaining  : Nat
  headroomMilli      : Nat
  plateauStreak      : Nat
  stepsExecuted      : Nat
  stateDigest        : Nat
  visitedDigests     : List Nat
  perturbationEpoch  : Nat
  reopenCount        : Nat
  deriving DecidableEq, Repr

/-- Five-State Scientific Halting Calculus matching `evaluate-epistemic-loop-halt`. -/
def evaluateHalt (s : LoopSnapshot) (p : LoopPolicy) : LoopDecision :=
  if !s.governanceHealthy then
    .blockedOnGovernance
  else if s.allGoalsDischarged then
    .obligationDischarged
  else if s.stateDigest ∈ s.visitedDigests then
    .cycleOscillationDetected
  else if s.readyDetTasks > 0 && s.stepsExecuted < p.safetyFuseCap then
    .continueDeterministic
  else if s.plateauStreak ≥ p.plateauWindow && s.headroomMilli ≤ p.headroomEpsMilli then
    .lyapunovPlateauVerified
  else if s.readySynthHoles = 0 || s.frontierRemaining = 0 then
    if s.blockedOnHuman > 0 then
      .blockedOnHuman
    else
      .frontierQuiescentFixedPoint
  else if s.stepsExecuted ≥ p.safetyFuseCap then
    .safetyFuseTripped
  else
    .continueSynthesis

/-- Theorem 1: When governance is healthy and ASCENT proves all goal obligations
    are discharged, the Graph Loop halts immediately with `.obligationDischarged`
    (never dispatching deterministic work or LLM oracle calls). -/
theorem obligation_discharged_halts_zero_wasted_turns
    (s : LoopSnapshot) (p : LoopPolicy)
    (hGov  : s.governanceHealthy = true)
    (hGoal : s.allGoalsDischarged = true) :
    evaluateHalt s p = .obligationDischarged ∧
    evaluateHalt s p ≠ .continueSynthesis := by
  unfold evaluateHalt
  simp [hGov, hGoal]

/-- Theorem 2: Strict Deterministic-First Precedence — whenever `readyDetTasks > 0`
    (with healthy governance, undischarged goal, fresh non-oscillating state, and
    steps below safety fuse), the loop selects `.continueDeterministic` and NEVER
    invokes the LLM synthesis oracle. -/
theorem deterministic_first_precedence_blocks_oracle_calls
    (s : LoopSnapshot) (p : LoopPolicy)
    (hGov   : s.governanceHealthy = true)
    (hGoal  : s.allGoalsDischarged = false)
    (hFresh : s.stateDigest ∉ s.visitedDigests)
    (hDet   : s.readyDetTasks > 0)
    (hFuse  : s.stepsExecuted < p.safetyFuseCap) :
    evaluateHalt s p = .continueDeterministic ∧
    evaluateHalt s p ≠ .continueSynthesis := by
  unfold evaluateHalt
  simp [hGov, hGoal, hFresh, hDet, hFuse]

/-- Theorem 3: Oscillation & Verified Zero-Headroom Lyapunov Plateau Halting:
    (a) Repeating any previously visited state digest immediately halts with
        `.cycleOscillationDetected`.
    (b) Reaching `plateauStreak ≥ plateauWindow` with `headroomMilli ≤ headroomEpsMilli`
        (and no pending deterministic tasks) halts scientifically with
        `.lyapunovPlateauVerified` without waiting for `safetyFuseCap`. -/
theorem lyapunov_plateau_and_oscillation_halting_soundness
    (s : LoopSnapshot) (p : LoopPolicy)
    (hGov  : s.governanceHealthy = true)
    (hGoal : s.allGoalsDischarged = false) :
    (s.stateDigest ∈ s.visitedDigests →
      evaluateHalt s p = .cycleOscillationDetected) ∧
    (s.stateDigest ∉ s.visitedDigests →
      s.readyDetTasks = 0 →
      s.plateauStreak ≥ p.plateauWindow →
      s.headroomMilli ≤ p.headroomEpsMilli →
      evaluateHalt s p = .lyapunovPlateauVerified) := by
  refine ⟨?_, ?_⟩
  · intro hMem
    unfold evaluateHalt
    simp [hGov, hGoal, hMem]
  · intro hFresh hNoDet hStreak hHead
    unfold evaluateHalt
    simp [hGov, hGoal, hFresh, hNoDet, hStreak, hHead]

/-- Selective bitemporal perturbation re-opening matching `reopen-epistemic-graph-loop`. -/
def reopenLoop (s : LoopSnapshot) (coneDirty : Bool) (retractedGoalEv : Bool)
    (newHeadroom newFrontier : Nat) : Bool × LoopSnapshot :=
  if !(coneDirty || retractedGoalEv) then
    (false, s)
  else
    (true,
     { s with
       allGoalsDischarged := if retractedGoalEv then false else s.allGoalsDischarged
       headroomMilli      := newHeadroom
       frontierRemaining  := newFrontier
       readySynthHoles    := if newFrontier > 0 then 1 else 0
       plateauStreak      := 0
       visitedDigests     := []
       perturbationEpoch  := s.perturbationEpoch + 1
       reopenCount        := s.reopenCount + 1 })

/-- Theorem 4: Bitemporal Causal-Cone Selective Re-Opening:
    (a) Clean cone (`coneDirty = false ∧ retractedGoalEv = false`) leaves loop
        strictly invariant (`reopened = false`, 0 unnecessary re-work).
    (b) Dirty cone with retracted goal evidence (`retractedGoalEv = true`)
        re-opens the SCC at `perturbationEpoch + 1` with fresh digests, reset
        plateau streak, and immediately resumes `.continueSynthesis` (under
        healthy governance and positive frontier). -/
theorem bitemporal_cone_dirtiness_selectively_reopens_scc
    (s : LoopSnapshot) (p : LoopPolicy)
    (hGov  : s.governanceHealthy = true)
    (hDet  : s.readyDetTasks = 0)
    (hFuse : s.stepsExecuted < p.safetyFuseCap)
    (newHead newFront : Nat)
    (hFront : newFront > 0)
    (hWin   : p.plateauWindow > 0) :
    reopenLoop s false false newHead newFront = (false, s) ∧
    let (reopened, s') := reopenLoop s true true newHead newFront
    reopened = true ∧
    s'.perturbationEpoch = s.perturbationEpoch + 1 ∧
    s'.reopenCount = s.reopenCount + 1 ∧
    s'.visitedDigests = [] ∧
    s'.plateauStreak = 0 ∧
    evaluateHalt s' p = .continueSynthesis := by
  refine ⟨by unfold reopenLoop; rfl, ?_⟩
  unfold reopenLoop
  dsimp only
  refine ⟨rfl, rfl, rfl, rfl, rfl, ?_⟩
  unfold evaluateHalt
  have hNotGe : ¬ (0 ≥ p.plateauWindow) := by omega
  have hNotFuse : ¬ (s.stepsExecuted ≥ p.safetyFuseCap) := by omega
  have hFrontNe : newFront ≠ 0 := by omega
  simp [hGov, hDet, hFront, hNotGe, hNotFuse, hFrontNe]

/-- Theorem 5: Multi-Obligation Dependency DAG Forbids Premature Partial Halt —
    When a goal is the conjunction of 4 orthogonal obligations
    (`obParity ∧ obSram ∧ obHbm ∧ obRoofline`), if ANY single obligation remains
    unsatisfied (even when the other 3 are discharged), `allGoalsDischarged` is
    strictly `false` and `evaluateHalt` NEVER halts with `.obligationDischarged`. -/
theorem multi_obligation_dag_forbids_premature_partial_halt
    (s : LoopSnapshot) (p : LoopPolicy)
    (obParity obSram obHbm obRoofline : Bool)
    (hConj : s.allGoalsDischarged = (obParity && obSram && obHbm && obRoofline))
    (hIncomplete : obParity = false ∨ obSram = false ∨ obHbm = false ∨ obRoofline = false) :
    s.allGoalsDischarged = false ∧
    evaluateHalt s p ≠ .obligationDischarged := by
  have hFalse : s.allGoalsDischarged = false := by
    rcases hIncomplete with h | h | h | h <;> simp [hConj, h]
  refine ⟨hFalse, ?_⟩
  unfold evaluateHalt
  by_cases hGov : s.governanceHealthy = true
  · simp [hGov, hFalse]
    split <;> try decide
    split <;> try decide
    split <;> try decide
    split
    · split <;> decide
    · split <;> decide
  · simp [hGov]

end Kontinuum.Reasoning.EpistemicGraphLoop
