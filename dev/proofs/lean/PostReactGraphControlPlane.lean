/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal proofs for the Post-ReAct Graph-Engine Control Plane:
  deterministic-first zero-LLM precedence, Bernstein disjoint read/write
  footprint wave admission, Tarjan SCC ungoverned-cycle fail-closed guard,
  relational (hole, premiseDigest) idempotence, and transitive obligation
  invalidation under bi-temporal evidence retraction (Theorems 89--93).
-/

namespace Kontinuum.PostReactGraphControlPlane

inductive FrontierMode where
  | blockedOnGovernance
  | dispatchDeterministicFunflow
  | invokeTypedSynthesisOracle
  | quiescentFixedPoint
  deriving DecidableEq, Repr

structure FrontierDecision where
  mode           : FrontierMode
  selectedHoles  : List Nat
  llmTokensUsed  : Nat
  deriving DecidableEq, Repr

def selectFrontierDecision
    (govHealthy : Bool)
    (readyDetTasks : List Nat)
    (candidateHoles : List Nat)
    (llmBudget : Nat) : FrontierDecision :=
  if !govHealthy then
    { mode := .blockedOnGovernance, selectedHoles := [], llmTokensUsed := 0 }
  else if !readyDetTasks.isEmpty then
    { mode := .dispatchDeterministicFunflow, selectedHoles := [], llmTokensUsed := 0 }
  else if !candidateHoles.isEmpty then
    { mode := .invokeTypedSynthesisOracle, selectedHoles := candidateHoles, llmTokensUsed := llmBudget }
  else
    { mode := .quiescentFixedPoint, selectedHoles := [], llmTokensUsed := 0 }

/-- **Theorem 89 (`deterministic_first_zero_llm_precedence`)**:
    Whenever `govHealthy = true` and at least one deterministic FunFlow task is
    ready (`readyDetTasks ≠ []`), the frontier controller dispatches deterministic
    execution with zero synthesis holes exposed and zero LLM tokens consumed. -/
theorem deterministic_first_zero_llm_precedence
    (readyDetTasks candidateHoles : List Nat) (llmBudget : Nat)
    (hReady : readyDetTasks ≠ []) :
    let d := selectFrontierDecision true readyDetTasks candidateHoles llmBudget
    d.mode = .dispatchDeterministicFunflow ∧ d.selectedHoles = [] ∧ d.llmTokensUsed = 0 := by
  cases readyDetTasks with
  | nil => exact absurd rfl hReady
  | cons _ _ => simp [selectFrontierDecision]

structure TaskFootprint where
  taskId   : Nat
  reads    : List Nat
  writes   : List Nat
  deriving DecidableEq, Repr

def listsOverlap (xs ys : List Nat) : Bool :=
  xs.any fun x => ys.contains x

def footprintsCompatible (a b : TaskFootprint) : Bool :=
  !(listsOverlap a.writes b.writes) &&
  !(listsOverlap a.writes b.reads) &&
  !(listsOverlap a.reads b.writes)

def compatibleWithAll (t : TaskFootprint) (wave : List TaskFootprint) : Bool :=
  wave.all fun w => footprintsCompatible t w

def admitBernsteinWave : List TaskFootprint → List TaskFootprint → List TaskFootprint
  | [], acc => acc
  | t :: rest, acc =>
      if compatibleWithAll t acc then
        admitBernsteinWave rest (t :: acc)
      else
        admitBernsteinWave rest acc

def pairwiseCompatible : List TaskFootprint → Prop
  | [] => True
  | x :: xs => (∀ y ∈ xs, footprintsCompatible x y = true) ∧ pairwiseCompatible xs

/-- **Theorem 90 (`bernstein_parallel_wave_disjointness`)**:
    Starting from any pairwise-compatible accumulator (in particular `[]`), every
    task wave emitted by `admitBernsteinWave` is strictly pairwise Bernstein-disjoint
    (zero write-write, write-read, or read-write conflicts). -/
theorem bernstein_parallel_wave_disjointness
    (tasks acc : List TaskFootprint)
    (hAcc : pairwiseCompatible acc) :
    pairwiseCompatible (admitBernsteinWave tasks acc) := by
  induction tasks generalizing acc with
  | nil => exact hAcc
  | cons t rest ih =>
      unfold admitBernsteinWave
      cases hCompat : compatibleWithAll t acc with
      | false =>
          simp only [Bool.false_eq_true, ↓reduceIte]
          exact ih acc hAcc
      | true =>
          simp only [↓reduceIte]
          apply ih (t :: acc)
          refine ⟨?_, hAcc⟩
          intro y hy
          have hAll := List.all_eq_true.mp hCompat y hy
          exact hAll

inductive SccHaltReason where
  | converged
  | cedarGrantRevoked
  | ungovernedCycleForbidden
  | cycleOscillationDetected
  | cycleBudgetExhausted
  deriving DecidableEq, Repr

structure SccSpec where
  sccId       : Nat
  isCyclic    : Bool
  hasContract : Bool
  oscillates  : Bool
  withinBudget : Bool
  deriving DecidableEq, Repr

def evaluateSccChain (cedarLive : Bool) : List SccSpec → Bool × SccHaltReason
  | [] => if cedarLive then (true, .converged) else (false, .cedarGrantRevoked)
  | s :: rest =>
      if !cedarLive then (false, .cedarGrantRevoked)
      else if !s.isCyclic then evaluateSccChain cedarLive rest
      else if !s.hasContract then (false, .ungovernedCycleForbidden)
      else if s.oscillates then (false, .cycleOscillationDetected)
      else if !s.withinBudget then (false, .cycleBudgetExhausted)
      else evaluateSccChain cedarLive rest

/-- **Theorem 91 (`ungoverned_scc_cycle_fail_closed`)**:
    If the head SCC in topological condensation order is cyclic (`isCyclic = true`)
    and lacks an explicit `CycleTerminationContract` (`hasContract = false`),
    execution halts fail-closed with `.ungovernedCycleForbidden` regardless of
    any downstream SCCs. -/
theorem ungoverned_scc_cycle_fail_closed
    (s : SccSpec) (rest : List SccSpec)
    (hCyclic : s.isCyclic = true)
    (hNoContract : s.hasContract = false) :
    evaluateSccChain true (s :: rest) = (false, .ungovernedCycleForbidden) := by
  simp [evaluateSccChain, hCyclic, hNoContract]

abbrev HoleAttempt := Nat × Nat -- (holeId, premiseDigest)

def holeEligible (holeId premiseDigest : Nat) (attempted : List HoleAttempt) : Bool :=
  !(attempted.contains (holeId, premiseDigest))

def recordHoleAttempt (holeId premiseDigest : Nat) (attempted : List HoleAttempt) : List HoleAttempt :=
  (holeId, premiseDigest) :: attempted

/-- **Theorem 92 (`hole_premise_idempotence`)**:
    Recording `(holeId, premiseDigest)` immediately disables re-selection on
    unchanged premises, while a distinct `premiseDigest'` on a previously
    unattempted digest remains eligible. -/
theorem hole_premise_idempotence
    (holeId d d' : Nat) (attempted : List HoleAttempt) :
    holeEligible holeId d (recordHoleAttempt holeId d attempted) = false ∧
    (d' ≠ d → holeEligible holeId d' attempted = true →
      holeEligible holeId d' (recordHoleAttempt holeId d attempted) = true) := by
  constructor
  · simp [holeEligible, recordHoleAttempt]
  · intro hNe hPrev
    simp [holeEligible, recordHoleAttempt] at hPrev ⊢
    exact ⟨hNe, hPrev⟩

/-- **Theorem 93 (`retracted_evidence_blocks_obligation_discharge`)**:
    When a required evidence ID is retracted (`live = false`), the direct
    obligation is unsatisfied, and any dependent obligation (`obDependsOn`) is
    transitively blocked from discharge. -/
def obligationUnsatisfied
    (evLive : Nat → Bool)
    (reqEv : Nat)
    (depUnsat : Bool) : Bool :=
  !(evLive reqEv) || depUnsat

theorem retracted_evidence_blocks_obligation_discharge
    (evLive : Nat → Bool) (reqEv parentReqEv : Nat)
    (hRetracted : evLive reqEv = false) :
    let childUnsat := obligationUnsatisfied evLive reqEv false
    let parentUnsat := obligationUnsatisfied evLive parentReqEv childUnsat
    childUnsat = true ∧ parentUnsat = true := by
  simp [obligationUnsatisfied, hRetracted]

end Kontinuum.PostReactGraphControlPlane
