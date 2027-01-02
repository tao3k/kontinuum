import LeanPoo.Challenge.Strengthening
import LeanPoo.Challenge.Oracle
import BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw.Core

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Counterexample-Guided Monotonic Strengthening (`LeanPoo.Challenge.Strengthening`),
Backward-Search Oracle Synthesis (`Oracle.fromBackwardSearch_sound`), Zero-Trust
External Quint ITF Counterexample Replay (`Oracle.verifyItf_disproves_safety`),
and Multi-Step Conformal-Risk Split-Stage Bypass Refutation & Liveness
(`BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw.StrengtheningAndItf`).

Directly mirrors `DeterministicEngineering.Discipline.StrengtheningAudit` inside
the Lean 4 kernel (`0 sorryAx`, `0 native_decide`, zero SMT in the TCB).
-/

namespace BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw

open LeanPoo.Business
open LeanPoo.Verification
open LeanPoo.Challenge
open LeanPoo.Challenge.Strengthening
open LeanPoo.Challenge.Oracle
open LeanPoo.Quint.Itf

/-! ## 1. Compact Coupled Dual-Timescale Machine -/

structure CompactCoupledState where
  dredEpoch      : Nat
  crystalEpoch   : Nat
  orgIndexed     : Bool
  crystalSealed  : Bool
  coordDrift     : Bool
  staleHit       : Bool
  halfSedimented : Bool
  deriving DecidableEq, BEq, Repr

inductive CompactCoupledAction where
  | latentRoStep
  | commitOrgAndSealCrystal
  | dredReopenInvalidate
  | safeCrystalMissAfterDred
  | buggyMutateCoordsInLoop
  | buggyStaleCrystalHitAfterDred
  | buggyHalfSedimentedCrystal
  deriving DecidableEq, BEq, Repr

def compactCoupledInit : CompactCoupledState :=
  { dredEpoch := 1, crystalEpoch := 1, orgIndexed := false, crystalSealed := false
    coordDrift := false, staleHit := false, halfSedimented := false }

def isCompactCoupledInit (s : CompactCoupledState) : Bool :=
  s == compactCoupledInit

def safeCompactStepFn (s : CompactCoupledState) :
    List (CompactCoupledAction × CompactCoupledState) :=
  [ (.latentRoStep, s) ] ++
  (if !s.crystalSealed then
    [ (.commitOrgAndSealCrystal,
        { s with orgIndexed := true, crystalSealed := true, crystalEpoch := s.dredEpoch }) ]
  else []) ++
  (if s.dredEpoch < 2 then
    [ (.dredReopenInvalidate, { s with dredEpoch := 2, crystalSealed := false }) ]
  else []) ++
  (if s.dredEpoch == 2 && !s.crystalSealed then
    [ (.safeCrystalMissAfterDred, s) ]
  else [])

def buggyCoordDriftStepFn (s : CompactCoupledState) :
    List (CompactCoupledAction × CompactCoupledState) :=
  safeCompactStepFn s ++ [ (.buggyMutateCoordsInLoop, { s with coordDrift := true }) ]

def buggyStaleCrystalStepFn (s : CompactCoupledState) :
    List (CompactCoupledAction × CompactCoupledState) :=
  safeCompactStepFn s ++
  (if s.orgIndexed && s.crystalEpoch < s.dredEpoch then
    [ (.buggyStaleCrystalHitAfterDred, { s with staleHit := true }) ]
  else [])

def safeCompactSys : CheckedSystem CompactCoupledState CompactCoupledAction :=
  CheckedSystem.ofForwardStep "safe-dual-timescale-coupled" isCompactCoupledInit safeCompactStepFn

def buggyCoordDriftMutant : CheckedSystem CompactCoupledState CompactCoupledAction :=
  CheckedSystem.ofForwardStep "buggy-coord-drift-mutant" isCompactCoupledInit buggyCoordDriftStepFn

def buggyStaleCrystalMutant : CheckedSystem CompactCoupledState CompactCoupledAction :=
  CheckedSystem.ofForwardStep "buggy-stale-crystal-after-dred" isCompactCoupledInit buggyStaleCrystalStepFn

def compactCoupledStates : List CompactCoupledState :=
  [1, 2].flatMap fun dEp =>
    [false, true].flatMap fun org =>
      [false, true].flatMap fun cry =>
        [false, true].map fun stale =>
          { dredEpoch := dEp, crystalEpoch := 1, orgIndexed := org, crystalSealed := cry
            coordDrift := false, staleHit := stale, halfSedimented := false }

/-! ## 2. Under-Constrained Base Spec → CEGIS Strengthening → Backward Oracle -/

def weakCoupledSpec : BusinessSpec CompactCoupledState CompactCoupledAction where
  name := "weak-dual-timescale-spec"
  protocol :=
    { inv := fun s => !s.coordDrift && !s.staleHit && !s.halfSedimented
      authorized := fun _ a =>
        match a with
        | .buggyMutateCoordsInLoop | .buggyStaleCrystalHitAfterDred | .buggyHalfSedimentedCrystal => False
        | _ => True
      transition := fun s a s' => (a, s') ∈ safeCompactStepFn s
      step_sound := by
        intro s a s' hInv _ hStep
        simp only [safeCompactStepFn, List.mem_append, List.mem_cons, List.not_mem_nil, or_false] at hStep
        rcases hStep with ((h1 | h2) | h3) | h4
        · cases h1; exact hInv
        · split at h2
          · simp only [List.mem_cons, List.not_mem_nil, or_false, Prod.mk.injEq] at h2
            rcases h2 with ⟨_, rfl⟩; exact hInv
          · cases h2
        · split at h3
          · simp only [List.mem_cons, List.not_mem_nil, or_false, Prod.mk.injEq] at h3
            rcases h3 with ⟨_, rfl⟩; exact hInv
          · cases h3
        · split at h4
          · simp only [List.mem_cons, List.not_mem_nil, or_false, Prod.mk.injEq] at h4
            rcases h4 with ⟨_, rfl⟩; exact hInv
          · cases h4 }
  threats :=
    [ { name := "coord-drift-in-latent-loop", isAttack := fun s => s.coordDrift } ]

def staleCrystalSplitBrainThreat : ThreatGoal CompactCoupledState :=
  { name := "stale-crystal-hit-after-dred-reopen", isAttack := fun s => s.staleHit }

def strengthenedCoupledSpec : BusinessSpec CompactCoupledState CompactCoupledAction :=
  Strengthening.applyThreat weakCoupledSpec staleCrystalSplitBrainThreat

def validCoupledPosTrace : AttackTrace CompactCoupledState CompactCoupledAction :=
  { initial := compactCoupledInit
    steps :=
      [ (.latentRoStep, compactCoupledInit),
        (.commitOrgAndSealCrystal, { compactCoupledInit with orgIndexed := true, crystalSealed := true }),
        (.dredReopenInvalidate, { compactCoupledInit with dredEpoch := 2, orgIndexed := true, crystalSealed := false }),
        (.safeCrystalMissAfterDred, { compactCoupledInit with dredEpoch := 2, orgIndexed := true, crystalSealed := false }) ] }

def coordDriftAttackTrace : AttackTrace CompactCoupledState CompactCoupledAction :=
  { initial := compactCoupledInit
    steps := [(.buggyMutateCoordsInLoop, { compactCoupledInit with coordDrift := true })] }

def concreteStaleCrystalTrace : AttackTrace CompactCoupledState CompactCoupledAction :=
  { initial := compactCoupledInit
    steps :=
      [ (.commitOrgAndSealCrystal, { compactCoupledInit with orgIndexed := true, crystalSealed := true }),
        (.dredReopenInvalidate, { compactCoupledInit with dredEpoch := 2, orgIndexed := true, crystalSealed := false }),
        (.buggyStaleCrystalHitAfterDred,
          { compactCoupledInit with dredEpoch := 2, orgIndexed := true, crystalSealed := false, staleHit := true }) ] }

def backwardSynthesizedStaleCrystal? :
    Option (AttackTrace CompactCoupledState CompactCoupledAction) :=
  Oracle.fromBackwardSearch strengthenedCoupledSpec isCompactCoupledInit
    compactCoupledStates buggyStaleCrystalStepFn 6 256

def backwardStaleCrystalTrace : AttackTrace CompactCoupledState CompactCoupledAction :=
  backwardSynthesizedStaleCrystal?.getD { initial := compactCoupledInit, steps := [] }

theorem unified_backward_oracle_synthesized :
    backwardSynthesizedStaleCrystal?.isSome = true := by
  decide

theorem unified_backward_oracle_sound :
    verifyAttackTrace strengthenedCoupledSpec buggyStaleCrystalMutant
      backwardStaleCrystalTrace = true := by
  have hSome : backwardSynthesizedStaleCrystal? = some backwardStaleCrystalTrace := by
    cases h : backwardSynthesizedStaleCrystal? with
    | none =>
        have hS := unified_backward_oracle_synthesized
        simp [h] at hS
    | some tr => simp [backwardStaleCrystalTrace, h]
  exact Oracle.fromBackwardSearch_sound strengthenedCoupledSpec
    "buggy-stale-crystal-after-dred" isCompactCoupledInit compactCoupledStates
    buggyStaleCrystalStepFn 6 256 backwardStaleCrystalTrace hSome

def unifiedCegisAgent (fb : Strengthening.Feedback) :
    Strengthening.Proposal CompactCoupledState CompactCoupledAction :=
  if fb.round == 0 then
    { newThreat := { name := "vacuous-catch-all", isAttack := fun _ => true }
      killingTrace := concreteStaleCrystalTrace }
  else
    { newThreat := staleCrystalSplitBrainThreat
      killingTrace := concreteStaleCrystalTrace }

def cegisCoupledMutants : List (CheckedSystem CompactCoupledState CompactCoupledAction) :=
  [buggyCoordDriftMutant, buggyStaleCrystalMutant]

def unifiedCegisOutcome :
    Strengthening.Outcome CompactCoupledState CompactCoupledAction :=
  Strengthening.runLoop weakCoupledSpec safeCompactSys validCoupledPosTrace
    cegisCoupledMutants [("buggy-coord-drift-mutant", coordDriftAttackTrace)]
    unifiedCegisAgent 4

theorem unified_cegis_strengthening_sound :
    ∃ cert,
      unifiedCegisOutcome = .strengthened cert ∧
      cegisCoupledMutants ≠ [] ∧
      (∀ m tr, verifyAttackTrace weakCoupledSpec m tr = true →
        verifyAttackTrace cert.finalSpec m tr = true) ∧
      (∃ s, Reachable safeCompactSys.isInit safeCompactSys.stepRel s ∧
        cert.finalSpec.anyThreatActive s = false) ∧
      (∀ m ∈ cegisCoupledMutants,
        ¬ (∀ s, Reachable m.isInit m.stepRel s →
          cert.finalSpec.anyThreatActive s = false)) := by
  have hConv : ∃ cert, unifiedCegisOutcome = .strengthened cert := ⟨_, rfl⟩
  rcases hConv with ⟨cert, hOut⟩
  exact ⟨cert, hOut,
    Strengthening.runLoop_sound weakCoupledSpec safeCompactSys validCoupledPosTrace
      cegisCoupledMutants [("buggy-coord-drift-mutant", coordDriftAttackTrace)]
      unifiedCegisAgent 4 cert hOut⟩

/-! ## 3. Zero-Trust External Quint ITF Counterexample Replay -/

private def coupledItfNat (st : ItfState) (k : String) : Option Nat :=
  match st.slots.find? fun kv => kv.1 == k with
  | some (_, .int n) => if n ≥ 0 then some n.toNat else none
  | _ => none

private def coupledItfBool (st : ItfState) (k : String) : Option Bool :=
  match st.slots.find? fun kv => kv.1 == k with
  | some (_, .bool b) => some b
  | _ => none

def decodeCompactCoupledState (st : ItfState) : Option CompactCoupledState := do
  let dEp ← coupledItfNat st "dredEpoch"
  let cEp ← coupledItfNat st "crystalEpoch"
  let org ← coupledItfBool st "orgIndexed"
  let cry ← coupledItfBool st "crystalSealed"
  let cd  ← coupledItfBool st "coordDrift"
  let sh  ← coupledItfBool st "staleHit"
  let hs  ← coupledItfBool st "halfSedimented"
  pure { dredEpoch := dEp, crystalEpoch := cEp, orgIndexed := org,
         crystalSealed := cry, coordDrift := cd, staleHit := sh, halfSedimented := hs }

def decodeCompactCoupledAction : Option String → Option CompactCoupledAction
  | some "commitOrgAndSealCrystal" => some .commitOrgAndSealCrystal
  | some "dredReopenInvalidate" => some .dredReopenInvalidate
  | some "buggyStaleCrystalHitAfterDred" => some .buggyStaleCrystalHitAfterDred
  | _ => none

private def mkCoupledItfState (idx : Nat) (act? : Option String)
    (dEp cEp : Int) (org cry stale : Bool) : ItfState :=
  { index := idx
    actionTaken? := act?
    slots :=
      [ ("dredEpoch", .int dEp), ("crystalEpoch", .int cEp),
        ("orgIndexed", .bool org), ("crystalSealed", .bool cry),
        ("coordDrift", .bool false), ("staleHit", .bool stale),
        ("halfSedimented", .bool false) ] }

def quintStaleCrystalItfTrace : ItfTrace :=
  { format := "ITF"
    status := "violation"
    source := "dev/proofs/quint/beyond-transformer-edvm/unified_loop_graph_epistemic_evolution.qnt"
    vars := ["dredEpoch", "crystalEpoch", "orgIndexed", "crystalSealed", "coordDrift", "staleHit", "halfSedimented"]
    states :=
      [ mkCoupledItfState 0 none 1 1 false false false,
        mkCoupledItfState 1 (some "commitOrgAndSealCrystal") 1 1 true true false,
        mkCoupledItfState 2 (some "dredReopenInvalidate") 2 1 true false false,
        mkCoupledItfState 3 (some "buggyStaleCrystalHitAfterDred") 2 1 true false true ] }

theorem unified_itf_replay_disproves_stale_crystal_mutant :
    ¬ (∀ s, Reachable buggyStaleCrystalMutant.isInit buggyStaleCrystalMutant.stepRel s →
        strengthenedCoupledSpec.anyThreatActive s = false) :=
  Oracle.verifyItf_disproves_safety strengthenedCoupledSpec buggyStaleCrystalMutant
    decodeCompactCoupledState decodeCompactCoupledAction quintStaleCrystalItfTrace (by decide)

/-! ## 4. Conformal-Risk Split-Stage Bypass Refutation & Unbounded Multi-Step Safety -/

structure RiskLedgerState where
  tauCert      : Nat
  admittedRisk : Nat
  stageCount   : Nat
  deriving DecidableEq, BEq, Repr

def buggyPerStageRiskStep (s : RiskLedgerState) (stageRisk : Nat) : Option RiskLedgerState :=
  if stageRisk ≤ s.tauCert then
    some { s with admittedRisk := s.admittedRisk + stageRisk, stageCount := s.stageCount + 1 }
  else none

def hardenedCumulativeRiskStep (s : RiskLedgerState) (stageRisk : Nat) : Option RiskLedgerState :=
  if s.admittedRisk + stageRisk ≤ s.tauCert then
    some { s with admittedRisk := s.admittedRisk + stageRisk, stageCount := s.stageCount + 1 }
  else none

def runRiskStageSeq (step : RiskLedgerState → Nat → Option RiskLedgerState) :
    RiskLedgerState → List Nat → Option RiskLedgerState
  | s, [] => some s
  | s, r :: rest =>
      match step s r with
      | some s' => runRiskStageSeq step s' rest
      | none => none

theorem conformal_split_stage_refutes_per_stage_mutant :
    let init : RiskLedgerState := { tauCert := 105, admittedRisk := 0, stageCount := 0 }
    buggyPerStageRiskStep init 120 = none ∧
    ∃ sFinal,
      runRiskStageSeq buggyPerStageRiskStep init [65, 55] = some sFinal ∧
      sFinal.admittedRisk > sFinal.tauCert :=
  ⟨rfl, { tauCert := 105, admittedRisk := 120, stageCount := 2 }, rfl, by decide⟩

theorem conformal_hardened_blocks_any_split_sequence :
    ∀ (reqs : List Nat) (s sFinal : RiskLedgerState),
      s.admittedRisk ≤ s.tauCert →
      runRiskStageSeq hardenedCumulativeRiskStep s reqs = some sFinal →
      sFinal.admittedRisk ≤ sFinal.tauCert
  | [], s, sFinal, hInv, hRun => by
      simp only [runRiskStageSeq, Option.some.injEq] at hRun
      subst hRun; exact hInv
  | req :: rest, s, sFinal, _, hRun => by
      unfold runRiskStageSeq at hRun
      cases hStep : hardenedCumulativeRiskStep s req with
      | none => rw [hStep] at hRun; cases hRun
      | some sMid =>
          rw [hStep] at hRun
          unfold hardenedCumulativeRiskStep at hStep
          split at hStep
          · rename_i hLe
            injection hStep with hEq; subst hEq
            exact conformal_hardened_blocks_any_split_sequence rest _ sFinal hLe hRun
          · cases hStep

theorem conformal_hardened_preserves_legitimate_liveness :
    let init : RiskLedgerState := { tauCert := 105, admittedRisk := 0, stageCount := 0 }
    ∃ sFinal,
      runRiskStageSeq hardenedCumulativeRiskStep init [45, 35, 20] = some sFinal ∧
      sFinal.admittedRisk = 100 ∧ sFinal.admittedRisk ≤ sFinal.tauCert :=
  ⟨{ tauCert := 105, admittedRisk := 100, stageCount := 3 }, rfl, rfl, by decide⟩

end BeyondTransformerEdvm.UnifiedLoopGraphEpistemicEvolutionLaw
