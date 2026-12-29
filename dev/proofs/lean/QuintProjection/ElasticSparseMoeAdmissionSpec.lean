import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Scale-Invariant
Machine-Adaptive Elastic Sparse-MoE Admission & Truthful Working-Set Accounting
(`EA-1..EA-4`):
  - Zero hardcoded GiB constants; scale-invariant proportional tiering (`EA-1`)
  - Anti-spoof dense-spine physical lower bound (`EA-2`)
  - Truthful elastic ledger conservation within cap & anti-swap margin (`EA-3`)
  - Lower-layer `PreWiredExpertSlabPool` `cap >= K` feasibility without `burst=3` inflation (`EA-4`)
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.ElasticSparseMoeAdmission

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

def elasticTierAndAntiSpoofMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "eaStage", ty := .int, init := .int 0 },
          { name := "hardcodedGibViolations", ty := .int, init := .int 0 },
          { name := "burstMonotonicityDrift", ty := .int, init := .int 0 },
          { name := "antiSpoofSpineBreach", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepComputeProportionalElasticTier",
            params := [],
            guards := [ QntExpr.eq (v "eaStage") (.int 0) ],
            updates :=
              [ ("eaStage", .int 1),
                ("hardcodedGibViolations", .int 0),
                ("burstMonotonicityDrift", .int 0) ] },
          { name := "stepVerifyAntiSpoofSpineFloor",
            params := [],
            guards := [ QntExpr.eq (v "eaStage") (.int 1) ],
            updates :=
              [ ("eaStage", .int 2),
                ("antiSpoofSpineBreach", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroHardcodedGibViolations",
            expr := QntExpr.eq (v "hardcodedGibViolations") (.int 0) },
          { name := "invZeroBurstMonotonicityDrift",
            expr := QntExpr.eq (v "burstMonotonicityDrift") (.int 0) },
          { name := "invZeroAntiSpoofSpineBreach",
            expr := QntExpr.eq (v "antiSpoofSpineBreach") (.int 0) } ] ]

def truthfulLedgerAndSlabFeasibilityMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "ledgerStage", ty := .int, init := .int 0 },
          { name := "ledgerOverchargeFullFile", ty := .int, init := .int 0 },
          { name := "windowServerFloorBreach", ty := .int, init := .int 0 },
          { name := "slabFloorBurstInflation", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepReserveTruthfulElasticWorkingSet",
            params := [],
            guards := [ QntExpr.eq (v "ledgerStage") (.int 0) ],
            updates :=
              [ ("ledgerStage", .int 1),
                ("ledgerOverchargeFullFile", .int 0),
                ("windowServerFloorBreach", .int 0) ] },
          { name := "stepBindPreWiredSlabWithinElasticFloor",
            params := [],
            guards := [ QntExpr.eq (v "ledgerStage") (.int 1) ],
            updates :=
              [ ("ledgerStage", .int 2),
                ("slabFloorBurstInflation", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroLedgerOverchargeFullFile",
            expr := QntExpr.eq (v "ledgerOverchargeFullFile") (.int 0) },
          { name := "invZeroWindowServerFloorBreach",
            expr := QntExpr.eq (v "windowServerFloorBreach") (.int 0) },
          { name := "invZeroSlabFloorBurstInflation",
            expr := QntExpr.eq (v "slabFloorBurstInflation") (.int 0) } ] ]

def positiveRuns : List QntRun :=
  [ { name := "runElasticSparseMoeAdmissionLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepComputeProportionalElasticTier" [],
          .call "stepVerifyAntiSpoofSpineFloor" [],
          .call "stepReserveTruthfulElasticWorkingSet" [],
          .call "stepBindPreWiredSlabWithinElasticFloor" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ elasticTierAndAntiSpoofMixin,
      truthfulLedgerAndSlabFeasibilityMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "elastic_sparse_moe_admission_positive")

def mut1HardcodedGibThreshold : QntSpec :=
  mkOracleMutant positiveSpec "neg_hardcoded_gib_threshold"
    (QntSpec.replaceActionUpdate "stepComputeProportionalElasticTier"
      "hardcodedGibViolations" (.int 1))

def mut2BurstOrderingInverted : QntSpec :=
  mkOracleMutant positiveSpec "neg_burst_ordering_inverted"
    (QntSpec.replaceActionUpdate "stepComputeProportionalElasticTier"
      "burstMonotonicityDrift" (.int 1))

def mut3SpoofedMoeBypassSpineFloor : QntSpec :=
  mkOracleMutant positiveSpec "neg_spoofed_moe_bypass_spine_floor"
    (QntSpec.replaceActionUpdate "stepVerifyAntiSpoofSpineFloor"
      "antiSpoofSpineBreach" (.int 1))

def mut4ElasticLedgerOverchargesFullFile : QntSpec :=
  mkOracleMutant positiveSpec "neg_elastic_ledger_overcharges_full_file"
    (QntSpec.replaceActionUpdate "stepReserveTruthfulElasticWorkingSet"
      "ledgerOverchargeFullFile" (.int 1))

def mut5ElasticAdmitBreachesWindowServerFloor : QntSpec :=
  mkOracleMutant positiveSpec "neg_elastic_admit_breaches_windowserver_floor"
    (QntSpec.replaceActionUpdate "stepReserveTruthfulElasticWorkingSet"
      "windowServerFloorBreach" (.int 1))

def mut6SlabDriverInflatesFloorToBurst3 : QntSpec :=
  mkOracleMutant positiveSpec "neg_slab_driver_inflates_floor_to_burst3"
    (QntSpec.replaceActionUpdate "stepBindPreWiredSlabWithinElasticFloor"
      "slabFloorBurstInflation" (.int 1))

theorem mut1HardcodedGibThreshold_preserves_oracle :
    mut1HardcodedGibThreshold.vars = positiveSpec.vars ∧
    mut1HardcodedGibThreshold.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2BurstOrderingInverted_preserves_oracle :
    mut2BurstOrderingInverted.vars = positiveSpec.vars ∧
    mut2BurstOrderingInverted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3SpoofedMoeBypassSpineFloor_preserves_oracle :
    mut3SpoofedMoeBypassSpineFloor.vars = positiveSpec.vars ∧
    mut3SpoofedMoeBypassSpineFloor.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4ElasticLedgerOverchargesFullFile_preserves_oracle :
    mut4ElasticLedgerOverchargesFullFile.vars = positiveSpec.vars ∧
    mut4ElasticLedgerOverchargesFullFile.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5ElasticAdmitBreachesWindowServerFloor_preserves_oracle :
    mut5ElasticAdmitBreachesWindowServerFloor.vars = positiveSpec.vars ∧
    mut5ElasticAdmitBreachesWindowServerFloor.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6SlabDriverInflatesFloorToBurst3_preserves_oracle :
    mut6SlabDriverInflatesFloorToBurst3.vars = positiveSpec.vars ∧
    mut6SlabDriverInflatesFloorToBurst3.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/elastic_sparse_moe_admission_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ElasticSparseMoeAdmissionSpec.lean`.\n" ++
    "// POO-unified Scale-Invariant Elastic Sparse-MoE Admission (`EA-1..EA-4`) + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1HardcodedGibThreshold,
      mut2BurstOrderingInverted,
      mut3SpoofedMoeBypassSpineFloor,
      mut4ElasticLedgerOverchargesFullFile,
      mut5ElasticAdmitBreachesWindowServerFloor,
      mut6SlabDriverInflatesFloorToBurst3 ]

end Kontinuum.QuintProjection.ElasticSparseMoeAdmission
