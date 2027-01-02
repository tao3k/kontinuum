/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Ceiling XIX Formal Verification:
Lineage Causal-Provenance DAG & Sub-Horizon Drift Collapse Safety.

Proves:
  1. Universal Red-Team No-Go: any unverified flat autoregressive chain with
     per-step drift `e >= 1` breaches every fixed drift tolerance `B` at
     horizon `H = B + 1`, and any linear transcript that retains failed
     backtracking branches breaches every fixed working-memory budget `M`.
  2. Arbitrary-Horizon Structural Induction: under Lineage bi-temporal
     milestone sealing (segment cap `Kmax`) and Dusa `bot` dead-branch
     excision before read, residual drift stays bounded by `Kmax * e`
     independent of total horizon `H`, dead-branch contamination stays `0`,
     and active working memory stays constant `<= Wmax`.
  3. Dominant Reliability & Memory Advantage: Lineage milestone sealing
     strictly dominates flat unverified chains in bounded drift and RAM
     footprint at long horizons.
-/

import LeanPoo.Verification.AlgorithmicRefutation
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.LongHorizonLineageCausalCollapseSafety

/-- Outcome of a single reasoning/execution step over a long horizon. -/
inductive HorizonStep where
  | advance (stepDrift : Nat)
  | backtrackDead (deadBytes : Nat)
  | sealMilestone (verified : Bool)
  deriving DecidableEq, Repr

/-- Flat autoregressive chain state: no milestone reset, no dead-branch excision. -/
structure FlatChainState where
  accumDrift : Nat
  liveBytes : Nat
  deadBytesRetained : Nat
  deriving DecidableEq, Repr

/-- Lineage causal DAG state: bounded sub-horizon drift + dead-branch excision. -/
structure LineageDagState where
  segmentSteps : Nat
  segmentDrift : Nat
  maxStepDrift : Nat
  kMax : Nat
  sealedMilestones : Nat
  lineageEpoch : Nat
  activeBytes : Nat
  maxActiveBytes : Nat
  deadBranchReads : Nat
  deriving DecidableEq, Repr

def flatStep (s : FlatChainState) (st : HorizonStep) : FlatChainState :=
  match st with
  | .advance d =>
      { s with accumDrift := s.accumDrift + d, liveBytes := s.liveBytes + 1 }
  | .backtrackDead b =>
      { s with deadBytesRetained := s.deadBytesRetained + b }
  | .sealMilestone _ => s

def runFlatChain (s : FlatChainState) (trace : List HorizonStep) : FlatChainState :=
  trace.foldl flatStep s

/-- Repeat `n` advances of fixed drift `e`. -/
def repeatAdvance (n e : Nat) : List HorizonStep :=
  match n with
  | 0 => []
  | k + 1 => .advance e :: repeatAdvance k e

/-- Repeat `n` failed branches of size `b`. -/
def repeatDead (n b : Nat) : List HorizonStep :=
  match n with
  | 0 => []
  | k + 1 => .backtrackDead b :: repeatDead k b

theorem flat_repeatAdvance_drift (s : FlatChainState) (n e : Nat) :
    (runFlatChain s (repeatAdvance n e)).accumDrift = s.accumDrift + n * e := by
  induction n generalizing s with
  | zero =>
      simp [repeatAdvance, runFlatChain]
  | succ k ih =>
      simp only [repeatAdvance, runFlatChain, List.foldl_cons, flatStep]
      change (runFlatChain _ (repeatAdvance k e)).accumDrift = _
      rw [ih]
      dsimp only
      have hMul : (k + 1) * e = e + k * e := by
        rw [Nat.add_mul, Nat.one_mul, Nat.add_comm]
      omega

theorem flat_repeatDead_bytes (s : FlatChainState) (n b : Nat) :
    (runFlatChain s (repeatDead n b)).deadBytesRetained =
      s.deadBytesRetained + n * b := by
  induction n generalizing s with
  | zero =>
      simp [repeatDead, runFlatChain]
  | succ k ih =>
      simp only [repeatDead, runFlatChain, List.foldl_cons, flatStep]
      change (runFlatChain _ (repeatDead k b)).deadBytesRetained = _
      rw [ih]
      dsimp only
      have hMul : (k + 1) * b = b + k * b := by
        rw [Nat.add_mul, Nat.one_mul, Nat.add_comm]
      omega

/-- Theorem 1 (Universal Red-Team No-Go: Long-Horizon Compounding Drift):
    For any tolerance `B` and any per-step drift `e >= 1`, a flat unverified
    chain strictly exceeds `B` within `B + 1` steps. -/
theorem flat_unverified_chain_breaches_any_drift_bound
    (B e : Nat) (he : e >= 1) :
    let init : FlatChainState := { accumDrift := 0, liveBytes := 0, deadBytesRetained := 0 }
    (runFlatChain init (repeatAdvance (B + 1) e)).accumDrift > B := by
  dsimp only
  rw [flat_repeatAdvance_drift]
  have h1 : (B + 1) * 1 <= (B + 1) * e := Nat.mul_le_mul_left (B + 1) he
  omega

/-- Theorem 2 (Universal Red-Team No-Go: Linear Transcript Dead-Branch Explosion):
    For any memory ceiling `M` and failed-branch footprint `b >= 1`, retaining
    dead backtracking branches in a linear transcript strictly exceeds `M`
    within `M + 1` failed trials. -/
theorem flat_transcript_breaches_any_memory_bound
    (M b : Nat) (hb : b >= 1) :
    let init : FlatChainState := { accumDrift := 0, liveBytes := 0, deadBytesRetained := 0 }
    (runFlatChain init (repeatDead (M + 1) b)).deadBytesRetained > M := by
  dsimp only
  rw [flat_repeatDead_bytes]
  have h1 : (M + 1) * 1 <= (M + 1) * b := Nat.mul_le_mul_left (M + 1) hb
  omega

/-- Theorem 3 (Scaled Exponential Survival Collapse):
    For any per-step survival rate `p < P` (scaled denominator `P >= 2`),
    unsealed survival strictly drops at every step: `(p * s) / P < s` for
    every positive `s >= 1`. -/
theorem unsealed_survival_strictly_decays
    (P p s : Nat) (hP : P >= 2) (hp : p < P) (hs : s >= 1) :
    (p * s) / P < s := by
  have hlt : p * s < P * s := Nat.mul_lt_mul_of_pos_right hp (by omega)
  have hPosP : 0 < P := by omega
  have hdiv : (p * s) / P < (P * s) / P := by
    have hMul : P * s = s * P := Nat.mul_comm P s
    rw [hMul, Nat.mul_div_cancel s hPosP]
    exact Nat.div_lt_of_lt_mul hlt
  have hMul : P * s = s * P := Nat.mul_comm P s
  rw [hMul, Nat.mul_div_cancel s hPosP] at hdiv
  exact hdiv

/-- Lineage transition:
    - `advance d`: admitted only while `segmentSteps < kMax` and `d <= maxStepDrift`;
      otherwise fail-closed (no unverified step past the milestone fence).
    - `backtrackDead _`: excised immediately via Dusa `bot` tombstone (`0` reads,
      resets failed sub-horizon segment drift to `0`, advances epoch).
    - `sealMilestone true`: verifier-confirmed milestone resets `segmentSteps` and
      `segmentDrift` to `0`, increments `sealedMilestones` and `lineageEpoch`, and
      folds state into constant `activeBytes <= maxActiveBytes`. -/
def lineageStep (s : LineageDagState) (st : HorizonStep) : LineageDagState :=
  match st with
  | .advance d =>
      if s.segmentSteps < s.kMax && d <= s.maxStepDrift then
        { s with
          segmentSteps := s.segmentSteps + 1,
          segmentDrift := s.segmentDrift + d }
      else
        s
  | .backtrackDead _ =>
      { s with
        segmentSteps := 0,
        segmentDrift := 0,
        lineageEpoch := s.lineageEpoch + 1 }
  | .sealMilestone verified =>
      if verified then
        { s with
          segmentSteps := 0,
          segmentDrift := 0,
          sealedMilestones := s.sealedMilestones + 1,
          lineageEpoch := s.lineageEpoch + 1,
          activeBytes := min s.activeBytes s.maxActiveBytes }
      else
        s

def runLineageDag (s : LineageDagState) (trace : List HorizonStep) : LineageDagState :=
  trace.foldl lineageStep s

def LineageWellFormed (s : LineageDagState) : Prop :=
  s.segmentSteps <= s.kMax ∧
  s.segmentDrift <= s.segmentSteps * s.maxStepDrift ∧
  s.activeBytes <= s.maxActiveBytes ∧
  s.deadBranchReads = 0

/-- Theorem 4 (Single-Step Lineage Invariant Preservation). -/
theorem lineageStep_preserves_wellFormed
    (s : LineageDagState) (st : HorizonStep)
    (h : LineageWellFormed s) :
    LineageWellFormed (lineageStep s st) := by
  rcases h with ⟨hSteps, hDrift, hBytes, hDead⟩
  cases st with
  | advance d =>
      simp only [lineageStep]
      by_cases hCond : s.segmentSteps < s.kMax && d <= s.maxStepDrift
      · simp only [hCond, ↓reduceIte, LineageWellFormed]
        have hLt : s.segmentSteps < s.kMax := (Bool.and_eq_true _ _ ▸ hCond).1 |> of_decide_eq_true
        have hD : d <= s.maxStepDrift := (Bool.and_eq_true _ _ ▸ hCond).2 |> of_decide_eq_true
        refine ⟨by omega, ?_, hBytes, hDead⟩
        have hMul : (s.segmentSteps + 1) * s.maxStepDrift =
            s.segmentSteps * s.maxStepDrift + s.maxStepDrift := by
          rw [Nat.add_mul, Nat.one_mul]
        omega
      · simp only [hCond, Bool.false_eq_true, ↓reduceIte, LineageWellFormed]
        exact ⟨hSteps, hDrift, hBytes, hDead⟩
  | backtrackDead b =>
      simp only [lineageStep, LineageWellFormed]
      exact ⟨Nat.zero_le _, by simp, hBytes, hDead⟩
  | sealMilestone verified =>
      simp only [lineageStep]
      cases verified with
      | false =>
          simp only [Bool.false_eq_true, ↓reduceIte, LineageWellFormed]
          exact ⟨hSteps, hDrift, hBytes, hDead⟩
      | true =>
          simp only [↓reduceIte, LineageWellFormed]
          exact ⟨Nat.zero_le _, by simp, Nat.min_le_right _ _, hDead⟩

/-- Theorem 5 (Arbitrary-Horizon Induction: Horizon-Independent Bounded Drift & Zero Dead Reads):
    Across any finite horizon trace `trace : List HorizonStep` of arbitrary length `H`,
    Lineage keeps residual drift `<= kMax * maxStepDrift`, active working memory
    `<= maxActiveBytes`, and dead-branch contamination strictly `0`. -/
theorem lineage_arbitrary_horizon_bounded_drift_and_zero_dead_reads
    (s : LineageDagState) (trace : List HorizonStep)
    (hInit : LineageWellFormed s) :
    let out := runLineageDag s trace
    LineageWellFormed out ∧ out.segmentDrift <= out.kMax * out.maxStepDrift := by
  induction trace generalizing s with
  | nil =>
      refine ⟨hInit, ?_⟩
      rcases hInit with ⟨hSteps, hDrift, _, _⟩
      have hMul : s.segmentSteps * s.maxStepDrift <= s.kMax * s.maxStepDrift :=
        Nat.mul_le_mul_right s.maxStepDrift hSteps
      exact Nat.le_trans hDrift hMul
  | cons st rest ih =>
      simp only [runLineageDag, List.foldl_cons]
      exact ih (lineageStep s st) (lineageStep_preserves_wellFormed s st hInit)

/-- Theorem 6 (Epoch Monotonicity Under Arbitrary Horizon Traces):
    Lineage provenance epoch never regresses across advances, excisions, or seals. -/
theorem lineage_epoch_monotonic
    (s : LineageDagState) (trace : List HorizonStep) :
    s.lineageEpoch <= (runLineageDag s trace).lineageEpoch := by
  induction trace generalizing s with
  | nil => exact Nat.le_refl _
  | cons st rest ih =>
      simp only [runLineageDag, List.foldl_cons]
      have hStep : s.lineageEpoch <= (lineageStep s st).lineageEpoch := by
        cases st with
        | advance d =>
            simp only [lineageStep]
            by_cases hC : s.segmentSteps < s.kMax && d <= s.maxStepDrift
            · simp [hC]
            · simp [hC]
        | backtrackDead b => simp [lineageStep]
        | sealMilestone v =>
            cases v <;> simp [lineageStep]
      exact Nat.le_trans hStep (ih (lineageStep s st))

/-- Theorem 7 (Milestone Seal Exact Drift Reset):
    Every verifier-confirmed milestone seal resets accumulated sub-horizon
    drift strictly to `0` and advances the sealed milestone counter by `1`. -/
theorem verified_milestone_resets_drift_to_zero (s : LineageDagState) :
    let out := lineageStep s (.sealMilestone true)
    out.segmentDrift = 0 ∧
    out.segmentSteps = 0 ∧
    out.sealedMilestones = s.sealedMilestones + 1 := by
  simp [lineageStep]

/-- Theorem 8 (Dead-Branch Excision Zero-Contamination Dominance):
    Any sequence of `F` failed backtracking trials adds `F * b` bytes to a
    flat transcript while adding strictly `0` dead-branch reads and `0`
    active bytes to the Lineage DAG. -/
theorem lineage_excision_dominates_flat_backtracking
    (sL : LineageDagState) (hL : LineageWellFormed sL)
    (F b : Nat) (hF : F >= 1) (hb : b >= 1) :
    let flatInit : FlatChainState := { accumDrift := 0, liveBytes := 0, deadBytesRetained := 0 }
    let flatOut := runFlatChain flatInit (repeatDead F b)
    let linOut := runLineageDag sL (repeatDead F b)
    linOut.deadBranchReads = 0 ∧ linOut.deadBranchReads < flatOut.deadBytesRetained := by
  have hLin := (lineage_arbitrary_horizon_bounded_drift_and_zero_dead_reads sL (repeatDead F b) hL).1
  have hZeroDead : (runLineageDag sL (repeatDead F b)).deadBranchReads = 0 := hLin.2.2.2
  have hFlat : (runFlatChain { accumDrift := 0, liveBytes := 0, deadBytesRetained := 0 }
      (repeatDead F b)).deadBytesRetained = 0 + F * b := flat_repeatDead_bytes _ F b
  have hPos : F * b >= 1 := Nat.mul_pos (by omega) (by omega)
  refine ⟨hZeroDead, ?_⟩
  omega

theorem lineage_params_invariant
    (sL : LineageDagState) (trace : List HorizonStep) :
    (runLineageDag sL trace).kMax = sL.kMax ∧
    (runLineageDag sL trace).maxStepDrift = sL.maxStepDrift := by
  induction trace generalizing sL with
  | nil => exact ⟨rfl, rfl⟩
  | cons st rest ih =>
      simp only [runLineageDag, List.foldl_cons]
      have hInv : (lineageStep sL st).kMax = sL.kMax ∧
          (lineageStep sL st).maxStepDrift = sL.maxStepDrift := by
        cases st with
        | advance d =>
            simp only [lineageStep]
            by_cases hC : sL.segmentSteps < sL.kMax && d <= sL.maxStepDrift <;> simp [hC]
        | backtrackDead _ => simp [lineageStep]
        | sealMilestone v => cases v <;> simp [lineageStep]
      have hRest := ih (lineageStep sL st)
      exact ⟨hRest.1.trans hInv.1, hRest.2.trans hInv.2⟩

/-- Theorem 9 (Long-Horizon Drift Dominance Over Flat Chains):
    For any Lineage sub-horizon cap `kMax` and drift rate `e >= 1`, at any
    horizon `H > kMax`, Lineage's bounded residual drift is strictly smaller
    than an unverified flat chain's accumulated drift. -/
theorem lineage_dominates_flat_drift_at_long_horizon
    (sL : LineageDagState) (hL : LineageWellFormed sL)
    (trace : List HorizonStep) (H : Nat)
    (he : sL.maxStepDrift >= 1) (hLong : H > sL.kMax) :
    let linOut := runLineageDag sL trace
    let flatInit : FlatChainState := { accumDrift := 0, liveBytes := 0, deadBytesRetained := 0 }
    let flatOut := runFlatChain flatInit (repeatAdvance H sL.maxStepDrift)
    linOut.segmentDrift < flatOut.accumDrift := by
  have hLinBound := (lineage_arbitrary_horizon_bounded_drift_and_zero_dead_reads sL trace hL).2
  have hKeq := lineage_params_invariant sL trace
  have hFlat := flat_repeatAdvance_drift { accumDrift := 0, liveBytes := 0, deadBytesRetained := 0 }
    H sL.maxStepDrift
  have hStrict : sL.kMax * sL.maxStepDrift < H * sL.maxStepDrift :=
    Nat.mul_lt_mul_of_pos_right hLong (by omega)
  rw [hKeq.1, hKeq.2] at hLinBound
  omega

/-- Valid long-horizon workload witness `(kMax, stepDrift, horizonSteps)`. -/
def longHorizonWitnessValid (w : Nat × Nat × Nat) : Bool :=
  let (kMax, stepDrift, horizonSteps) := w
  decide (kMax ≥ 1 ∧ stepDrift ≥ 1 ∧ horizonSteps > kMax)

/-- Milestone-sealed Lineage DAG peak sub-horizon drift `kMax * stepDrift`. -/
def sealedSubHorizonPeakDrift (w : Nat × Nat × Nat) : Nat :=
  let (kMax, stepDrift, _horizonSteps) := w
  kMax * stepDrift

/-- Naive flat unsealed autoregressive chain accumulated drift `horizonSteps * stepDrift`. -/
def naiveFlatAccumDrift (w : Nat × Nat × Nat) : Nat :=
  let (_kMax, stepDrift, horizonSteps) := w
  horizonSteps * stepDrift

/-- Constructive `AlgorithmicRefutation`: naive flat unsealed chain accumulates `300` drift
    over `H = 100` steps versus bounded milestone-sealed peak drift `24` (`kMax = 8, e = 3`). -/
theorem long_horizon_naive_flat_unsealed_drift_refuted :
    ¬ (∀ w, longHorizonWitnessValid w = true → naiveFlatAccumDrift w ≤ sealedSubHorizonPeakDrift w) :=
  LeanPoo.Verification.refuteCostDomination_disproves
    [(8, 3, 100)]
    longHorizonWitnessValid
    naiveFlatAccumDrift
    sealedSubHorizonPeakDrift
    (8, 3, 100)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract longHorizonLineageCoordinatorContract
  entry: longHorizonLineageCoordinatorEntry
  require_probes: [conformanceProbe "long-horizon-lineage-coordinator:quint-loader-check",
                   goalAttackProbe "long-horizon-lineage-coordinator:goal:long-horizon-lineage-seal-and-excise-corner",
                   goalAttackProbe "long-horizon-lineage-coordinator:goal:long-horizon-lineage-master-safety",
                   theoreticalBoundRefuteProbe "long-horizon-lineage-coordinator:attack:long-horizon-flat-unsealed-drift-and-dead-branch-counterexample"]
  proves: [verified_milestone_resets_drift_to_zero,
           lineage_excision_dominates_flat_backtracking,
           lineage_dominates_flat_drift_at_long_horizon,
           long_horizon_naive_flat_unsealed_drift_refuted]

end RealCodeBinding

end Kontinuum.LongHorizonLineageCausalCollapseSafety
