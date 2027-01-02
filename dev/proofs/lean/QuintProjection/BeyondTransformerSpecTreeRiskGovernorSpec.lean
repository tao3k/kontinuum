import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Kontinuum's Multi-Branch
Speculative Tree Persistent `256B` Wavefront Lowering
(`Kernel.bitplane-dma +spec-tree-wave-lowering`, `REQ-EDVM-53`) and Multi-Tenant
Conformal Risk-Ledger Speculative Forest Governor
(`Router.spec-forest-risk-governor`, `REQ-EDVM-54`):
  1. `specTreeWaveLoweringMixin` (`REQ-EDVM-53`):
     - `topoOrderViolations == 0`,
     - `refutedBranchWavesEmitted == 0`,
     - `interstageHbmSpillBytes == 0`,
     - `sharedWaveDramBytes < unsharedBranchDramBytes`.
  2. `conformalRiskSpecForestGovernorMixin` (`REQ-EDVM-54`):
     - `admittedRiskMnats + remainingRiskMnats == tauCertMnats`,
     - `admittedRiskMnats <= tauCertMnats`,
     - `crossTenantBranchLeaks == 0`,
     - `tb5ActiveUcQps <= 10`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerSpecTreeRiskGovernor

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Persistent `256B` Multi-Branch Speculative Tree Wave Lowering -/

def specTreeWaveLoweringMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "topoOrderViolations", ty := .int, init := .int 0 },
          { name := "refutedBranchWavesEmitted", ty := .int, init := .int 0 },
          { name := "interstageHbmSpillBytes", ty := .int, init := .int 0 },
          { name := "sharedWaveDramBytes", ty := .int, init := .int 86016 },
          { name := "unsharedBranchDramBytes", ty := .int, init := .int 581632 },
          { name := "completedSpecTreeWaves", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepSpecTreeWaveLowering",
            params := [{ name := "prunedRefutedSubtree", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedSpecTreeWaves") (.int 128)],
            updates :=
              [ ("topoOrderViolations", .int 0),
                ("refutedBranchWavesEmitted", .int 0),
                ("interstageHbmSpillBytes", .int 0),
                ("sharedWaveDramBytes", .int 86016),
                ("unsharedBranchDramBytes", .int 581632),
                ("completedSpecTreeWaves",
                  QntExpr.add (v "completedSpecTreeWaves") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invSpecTreeWaveLoweringSafety",
            expr := .conj
              [ QntExpr.eq (v "topoOrderViolations") (.int 0),
                QntExpr.eq (v "refutedBranchWavesEmitted") (.int 0),
                QntExpr.eq (v "interstageHbmSpillBytes") (.int 0),
                QntExpr.lt (v "sharedWaveDramBytes") (v "unsharedBranchDramBytes"),
                QntExpr.ge (v "completedSpecTreeWaves") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Multi-Tenant Conformal Risk-Ledger Speculative Forest Governor -/

def conformalRiskSpecForestGovernorMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "tauCertMnats", ty := .int, init := .int 105 },
          { name := "admittedRiskMnats", ty := .int, init := .int 95 },
          { name := "remainingRiskMnats", ty := .int, init := .int 10 },
          { name := "exactFallbackBranches", ty := .int, init := .int 1 },
          { name := "crossTenantBranchLeaks", ty := .int, init := .int 0 },
          { name := "tb5ActiveUcQps", ty := .int, init := .int 10 },
          { name := "completedForestGovernances", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepConformalRiskSpecForestGovernance",
            params := [{ name := "exactFallbackTriggered", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedForestGovernances") (.int 128)],
            updates :=
              [ ("tauCertMnats", .int 105),
                ("admittedRiskMnats", .int 95),
                ("remainingRiskMnats", .int 10),
                ("exactFallbackBranches", .int 1),
                ("crossTenantBranchLeaks", .int 0),
                ("tb5ActiveUcQps", .int 10),
                ("completedForestGovernances",
                  QntExpr.add (v "completedForestGovernances") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invConformalRiskSpecForestSafety",
            expr := .conj
              [ QntExpr.eq (QntExpr.add (v "admittedRiskMnats") (v "remainingRiskMnats")) (v "tauCertMnats"),
                QntExpr.le (v "admittedRiskMnats") (v "tauCertMnats"),
                QntExpr.ge (v "remainingRiskMnats") (.int 0),
                QntExpr.eq (v "crossTenantBranchLeaks") (.int 0),
                QntExpr.le (v "tb5ActiveUcQps") (.int 10),
                QntExpr.ge (v "completedForestGovernances") (.int 0) ] } ] ]

/-! ## 3. Composed Positive Specification + 6 Oracle-Preserving Red-Team Delta Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerSpecTreeRiskGovernorLifecycleTest",
      steps :=
        [ .call "stepSpecTreeWaveLowering" [.bool false],
          .call "stepSpecTreeWaveLowering" [.bool true],
          .call "stepConformalRiskSpecForestGovernance" [.bool false],
          .call "stepConformalRiskSpecForestGovernance" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedSpecTreeWaves") (.int 2),
              QntExpr.eq (v "topoOrderViolations") (.int 0),
              QntExpr.eq (v "refutedBranchWavesEmitted") (.int 0),
              QntExpr.eq (v "completedForestGovernances") (.int 2),
              QntExpr.eq (QntExpr.add (v "admittedRiskMnats") (v "remainingRiskMnats")) (v "tauCertMnats"),
              QntExpr.eq (v "crossTenantBranchLeaks") (.int 0),
              QntExpr.le (v "tb5ActiveUcQps") (.int 10) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ specTreeWaveLoweringMixin,
      conformalRiskSpecForestGovernorMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_spec_tree_risk_governor_positive")

def mutantTopoOrderViolation : QntSpec :=
  mkOracleMutant positiveSpec "neg_topo_order_violation_admitted_in_spec_tree_wave"
    (QntSpec.replaceActionUpdate "stepSpecTreeWaveLowering"
      "topoOrderViolations" (.int 1))

def mutantRefutedBranchWaveEmitted : QntSpec :=
  mkOracleMutant positiveSpec "neg_dred_refuted_branch_wave_emitted"
    (QntSpec.replaceActionUpdate "stepSpecTreeWaveLowering"
      "refutedBranchWavesEmitted" (.int 1))

def mutantInterstageHbmSpill : QntSpec :=
  mkOracleMutant positiveSpec "neg_interstage_hbm_spill_admitted_in_spec_tree_wave"
    (QntSpec.replaceActionUpdate "stepSpecTreeWaveLowering"
      "interstageHbmSpillBytes" (.int 2048))

def mutantRiskBudgetOverdraft : QntSpec :=
  mkOracleMutant positiveSpec "neg_conformal_risk_budget_overdraft_admitted"
    (QntSpec.replaceActionUpdate "stepConformalRiskSpecForestGovernance"
      "admittedRiskMnats" (.int 125))

def mutantCrossTenantBranchLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_cross_tenant_spec_forest_branch_leak_admitted"
    (QntSpec.replaceActionUpdate "stepConformalRiskSpecForestGovernance"
      "crossTenantBranchLeaks" (.int 1))

def mutantTb5QpBurstExceeded : QntSpec :=
  mkOracleMutant positiveSpec "neg_tb5_qp_cap_exceeded_in_spec_forest_governor"
    (QntSpec.replaceActionUpdate "stepConformalRiskSpecForestGovernance"
      "tb5ActiveUcQps" (.int 14))

theorem mutantTopoOrderViolation_preserves_oracle :
    mutantTopoOrderViolation.vars = positiveSpec.vars ∧
    mutantTopoOrderViolation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantRefutedBranchWaveEmitted_preserves_oracle :
    mutantRefutedBranchWaveEmitted.vars = positiveSpec.vars ∧
    mutantRefutedBranchWaveEmitted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantInterstageHbmSpill_preserves_oracle :
    mutantInterstageHbmSpill.vars = positiveSpec.vars ∧
    mutantInterstageHbmSpill.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantRiskBudgetOverdraft_preserves_oracle :
    mutantRiskBudgetOverdraft.vars = positiveSpec.vars ∧
    mutantRiskBudgetOverdraft.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCrossTenantBranchLeak_preserves_oracle :
    mutantCrossTenantBranchLeak.vars = positiveSpec.vars ∧
    mutantCrossTenantBranchLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTb5QpBurstExceeded_preserves_oracle :
    mutantTb5QpBurstExceeded.vars = positiveSpec.vars ∧
    mutantTb5QpBurstExceeded.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_spec_tree_risk_governor_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerSpecTreeRiskGovernorSpec.lean`.\n" ++
    "// POO-unified Speculative Tree Persistent Wave Lowering +\n" ++
    "// Multi-Tenant Conformal Risk-Ledger Forest Governor + 6 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantTopoOrderViolation,
      mutantRefutedBranchWaveEmitted,
      mutantInterstageHbmSpill,
      mutantRiskBudgetOverdraft,
      mutantCrossTenantBranchLeak,
      mutantTb5QpBurstExceeded ]
  deltaBase := some "beyond_transformer_spec_tree_risk_governor_base"

end Kontinuum.QuintProjection.BeyondTransformerSpecTreeRiskGovernor
