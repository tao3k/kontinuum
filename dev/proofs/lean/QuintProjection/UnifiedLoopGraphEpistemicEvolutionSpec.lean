import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for the Unified
Dual-Timescale Loop-Graph EDVM (`Beyond Transformer × Evolution × Reasoning ×
Context-Memory`), generating:
`dev/proofs/quint/beyond-transformer-edvm/unified_loop_graph_epistemic_evolution.qnt`

Models multi-step stateful dynamics with 7 kernel-checked oracle-preserving
red-team delta mutants:
1. Coordinate freeze under `gdnRoMode` (`kvPos == gdnSteps == ropePos`);
2. Bounded deterministic-first precedence + starvation-free synthesis yield;
3. Three-phase atomic dual sedimentation (`EpistemicOrgGraphIndex` + `L0` crystal);
4. Bitemporal `dredEpoch`-bound instant `L0` decrystallization on reopen;
5. Cumulative conformal risk ledger conservation (`admittedRisk <= 105`);
6. Strict-uncertainty bitemporal `ContextTrunk` delegation lease fencing;
7. Zero-ULP (`certRank >= 2`) exact full-depth firewall.
-/

namespace Kontinuum.QuintProjection.UnifiedLoopGraphEpistemicEvolution

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def baseVars : List QntVar :=
  [ { name := "kvPos", ty := .int, init := .int 0 },
    { name := "gdnSteps", ty := .int, init := .int 0 },
    { name := "ropePos", ty := .int, init := .int 0 },
    { name := "inLatentLoop", ty := .bool, init := .bool false },
    { name := "gdnRoMode", ty := .bool, init := .bool false },
    { name := "consecDet", ty := .int, init := .int 0 },
    { name := "maxDetConsec", ty := .int, init := .int 3 },
    { name := "dredEpoch", ty := .int, init := .int 1 },
    { name := "crystalEpoch", ty := .int, init := .int 1 },
    { name := "orgIndexed", ty := .bool, init := .bool false },
    { name := "crystalSealed", ty := .bool, init := .bool false },
    { name := "crystalHitFired", ty := .bool, init := .bool false },
    { name := "admittedRisk", ty := .int, init := .int 0 },
    { name := "tauCert", ty := .int, init := .int 105 },
    { name := "certRank", ty := .int, init := .int 0 },
    { name := "subdepthActive", ty := .bool, init := .bool false },
    { name := "parentGrantActive", ty := .bool, init := .bool true },
    { name := "activeSubBranches", ty := .int, init := .int 0 } ]

def actDispatchDetTask : QntAction where
  name := "dispatchDetTask"
  guards := [QntExpr.lt (v "consecDet") (v "maxDetConsec")]
  updates := [("consecDet", QntExpr.add (v "consecDet") (.int 1))]

def actEnterLatentRoLoop : QntAction where
  name := "enterLatentRoLoop"
  guards := [QntExpr.not (v "inLatentLoop"), QntExpr.lt (v "certRank") (.int 2)]
  updates :=
    [ ("inLatentLoop", .bool true),
      ("gdnRoMode", .bool true),
      ("consecDet", .int 0) ]

def actStepLatentRoIter : QntAction where
  name := "stepLatentRoIter"
  guards := [v "inLatentLoop", v "gdnRoMode"]
  updates := [("inLatentLoop", .bool true)]

def actCrystallizeAndAdvance : QntAction where
  name := "crystallizeAndAdvance"
  guards := [v "inLatentLoop"]
  updates :=
    [ ("kvPos", QntExpr.add (v "kvPos") (.int 1)),
      ("gdnSteps", QntExpr.add (v "gdnSteps") (.int 1)),
      ("ropePos", QntExpr.add (v "ropePos") (.int 1)),
      ("inLatentLoop", .bool false),
      ("gdnRoMode", .bool false) ]

def actPivotCommitOrgAndSealCrystal : QntAction where
  name := "pivotCommitOrgAndSealCrystal"
  guards := [QntExpr.not (v "inLatentLoop"), QntExpr.lt (v "certRank") (.int 2)]
  updates :=
    [ ("orgIndexed", .bool true),
      ("crystalSealed", .bool true),
      ("crystalEpoch", v "dredEpoch"),
      ("crystalHitFired", .bool true) ]

def actDredReopenAndRevoke : QntAction where
  name := "dredReopenAndRevoke"
  guards := [QntExpr.lt (v "dredEpoch") (.int 4)]
  updates :=
    [ ("dredEpoch", QntExpr.add (v "dredEpoch") (.int 1)),
      ("crystalSealed", .bool false),
      ("crystalHitFired", .bool false),
      ("parentGrantActive", .bool false),
      ("activeSubBranches", .int 0) ]

def actAdmitConformalStage : QntAction where
  name := "admitConformalStage"
  params := [{ name := "delta", ty := .int, domain := .setLit [.int 15, .int 35, .int 55] }]
  guards := [QntExpr.le (QntExpr.add (v "admittedRisk") (v "delta")) (v "tauCert")]
  updates := [("admittedRisk", QntExpr.add (v "admittedRisk") (v "delta"))]

def actSpawnSubBranch : QntAction where
  name := "spawnSubBranch"
  guards := [v "parentGrantActive", QntExpr.lt (v "activeSubBranches") (.int 4)]
  updates := [("activeSubBranches", QntExpr.add (v "activeSubBranches") (.int 1))]

def actSwitchZeroUlpExact : QntAction where
  name := "switchZeroUlpExact"
  guards := [QntExpr.not (v "inLatentLoop")]
  updates :=
    [ ("certRank", .int 2),
      ("crystalSealed", .bool false),
      ("crystalHitFired", .bool false),
      ("subdepthActive", .bool false) ]

def actEnableSpineSubdepth : QntAction where
  name := "enableSpineSubdepth"
  guards := [QntExpr.lt (v "certRank") (.int 2)]
  updates := [("subdepthActive", .bool true)]

def baseInvariants : List QntInv :=
  [ { name := "invCoordLockedAndRoMode",
      expr := .conj
        [ QntExpr.eq (v "kvPos") (v "gdnSteps"),
          QntExpr.eq (v "gdnSteps") (v "ropePos"),
          QntExpr.implies (v "inLatentLoop") (v "gdnRoMode") ] },
    { name := "invBoundedDetProgress",
      expr := QntExpr.le (v "consecDet") (v "maxDetConsec") },
    { name := "invAtomicDualSedimentationAndFreshCrystal",
      expr := QntExpr.implies (v "crystalHitFired")
        (.conj
          [ v "orgIndexed",
            v "crystalSealed",
            QntExpr.eq (v "crystalEpoch") (v "dredEpoch"),
            QntExpr.lt (v "certRank") (.int 2) ]) },
    { name := "invConformalRiskConserved",
      expr := QntExpr.le (v "admittedRisk") (v "tauCert") },
    { name := "invZeroUlpExactFirewall",
      expr := QntExpr.implies (QntExpr.ge (v "certRank") (.int 2))
        (QntExpr.not (v "subdepthActive")) },
    { name := "invZeroZombieSubBranches",
      expr := QntExpr.implies (QntExpr.not (v "parentGrantActive"))
        (QntExpr.eq (v "activeSubBranches") (.int 0)) } ]

def positiveRuns : List QntRun :=
  [ { name := "positiveDualTimescaleLifecycleTest",
      steps :=
        [ .call "dispatchDetTask" [],
          .call "enterLatentRoLoop" [],
          .call "stepLatentRoIter" [],
          .call "crystallizeAndAdvance" [],
          .call "pivotCommitOrgAndSealCrystal" [],
          .call "admitConformalStage" [.int 35],
          .call "spawnSubBranch" [],
          .call "dredReopenAndRevoke" [],
          .call "switchZeroUlpExact" [],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "kvPos") (.int 1),
              QntExpr.eq (v "dredEpoch") (.int 2),
              QntExpr.eq (v "activeSubBranches") (.int 0),
              QntExpr.not (v "crystalHitFired") ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addVars baseVars,
      QntSpec.addActions
        [ actDispatchDetTask, actEnterLatentRoLoop, actStepLatentRoIter,
          actCrystallizeAndAdvance, actPivotCommitOrgAndSealCrystal,
          actDredReopenAndRevoke, actAdmitConformalStage, actSpawnSubBranch,
          actSwitchZeroUlpExact, actEnableSpineSubdepth ],
      QntSpec.addInvariants baseInvariants,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "unified_loop_graph_epistemic_evolution_positive")

/-! ## 7 Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def mutantCoordDriftInLoop : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_coord_drift_in_latent_loop"
    [ QntSpec.replaceActionUpdate "stepLatentRoIter" "kvPos" (QntExpr.add (v "kvPos") (.int 1)) ]

def mutantDetExceedsCap : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_unbounded_det_starvation"
    [ QntSpec.overrideAction "dispatchDetTask" fun a => { a with guards := [] } ]

def mutantStaleCrystalAfterDred : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_stale_crystal_hit_after_dred_reopen"
    [ QntSpec.dropActionUpdate "dredReopenAndRevoke" "crystalHitFired" ]

def mutantHalfSedimentedL0 : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_half_sedimented_l0_without_org_index"
    [ QntSpec.dropActionUpdate "pivotCommitOrgAndSealCrystal" "orgIndexed" ]

def mutantSplitStageRiskOverflow : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_split_stage_conformal_risk_overflow"
    [ QntSpec.overrideAction "admitConformalStage" fun a =>
        { a with guards := [QntExpr.le (v "delta") (v "tauCert")] } ]

def mutantZeroUlpSubdepthLeak : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_zero_ulp_subdepth_shortcut_leak"
    [ QntSpec.overrideAction "enableSpineSubdepth" fun a => { a with guards := [] } ]

def mutantZombieBranchAfterRevoke : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_zombie_subbranch_after_parent_revoke"
    [ QntSpec.dropActionUpdate "dredReopenAndRevoke" "activeSubBranches" ]

theorem mutantCoordDriftInLoop_preserves_oracle :
    mutantCoordDriftInLoop.vars = positiveSpec.vars ∧
    mutantCoordDriftInLoop.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantDetExceedsCap_preserves_oracle :
    mutantDetExceedsCap.vars = positiveSpec.vars ∧
    mutantDetExceedsCap.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantStaleCrystalAfterDred_preserves_oracle :
    mutantStaleCrystalAfterDred.vars = positiveSpec.vars ∧
    mutantStaleCrystalAfterDred.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.dropActionUpdate_oraclePreserving _ _

theorem mutantHalfSedimentedL0_preserves_oracle :
    mutantHalfSedimentedL0.vars = positiveSpec.vars ∧
    mutantHalfSedimentedL0.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.dropActionUpdate_oraclePreserving _ _

theorem mutantSplitStageRiskOverflow_preserves_oracle :
    mutantSplitStageRiskOverflow.vars = positiveSpec.vars ∧
    mutantSplitStageRiskOverflow.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantZeroUlpSubdepthLeak_preserves_oracle :
    mutantZeroUlpSubdepthLeak.vars = positiveSpec.vars ∧
    mutantZeroUlpSubdepthLeak.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

theorem mutantZombieBranchAfterRevoke_preserves_oracle :
    mutantZombieBranchAfterRevoke.vars = positiveSpec.vars ∧
    mutantZombieBranchAfterRevoke.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.dropActionUpdate_oraclePreserving _ _

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond-transformer-edvm/unified_loop_graph_epistemic_evolution.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/UnifiedLoopGraphEpistemicEvolutionSpec.lean`.\n" ++
    "// Positive state machine + 7 kernel-checked oracle-preserving red-team delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantCoordDriftInLoop,
      mutantDetExceedsCap,
      mutantStaleCrystalAfterDred,
      mutantHalfSedimentedL0,
      mutantSplitStageRiskOverflow,
      mutantZeroUlpSubdepthLeak,
      mutantZombieBranchAfterRevoke ]
  deltaBase := some "unified_loop_graph_epistemic_evolution_base"

end Kontinuum.QuintProjection.UnifiedLoopGraphEpistemicEvolution
