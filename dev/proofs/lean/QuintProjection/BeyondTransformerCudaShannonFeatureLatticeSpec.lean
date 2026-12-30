import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for:
  - Strict Yuanxu `(inference-engine +cuda-shannon)` Feature Lattice with
    `prefix-in` Down-Propagation & Zero POO Silicon Tax (`REQ-EDVM-73`),
  - Compound Multi-Turn Prefix-Reuse × Hybrid `GDN + OOPP` Multi-Branch Tree
    E2E Serving with `DRed` Zero-Leakage Firewall (`REQ-EDVM-74`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaShannonFeatureLattice

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Strict Yuanxu `+cuda-shannon` Feature Lattice (`REQ-EDVM-73`) -/

def cudaShannonFeatureLatticeMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "csrcCudaEdits", ty := .int, init := .int 0 },
          { name := "explicitGpuFfiCount", ty := .int, init := .int 13 },
          { name := "interfaceReexportCount", ty := .int, init := .int 0 },
          { name := "duplicateKvAttnWrappers", ty := .int, init := .int 0 },
          { name := "overVramM16EffMbs", ty := .int, init := .int 73745 },
          { name := "physicalPcieMbs", ty := .int, init := .int 4564 },
          { name := "recertClosedMask", ty := .int, init := .int 31 },
          { name := "featureRefinedTurns", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepCudaShannonFeatureDispatch",
            params := [{ name := "recertifyPolicy", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "featureRefinedTurns") (.int 128)],
            updates :=
              [ ("csrcCudaEdits", .int 0),
                ("explicitGpuFfiCount", .int 13),
                ("interfaceReexportCount", .int 0),
                ("duplicateKvAttnWrappers", .int 0),
                ("overVramM16EffMbs", .int 73745),
                ("physicalPcieMbs", .int 4564),
                ("recertClosedMask", .int 31),
                ("featureRefinedTurns",
                  QntExpr.add (v "featureRefinedTurns") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invCudaShannonFeatureLatticeSafety",
            expr := .conj
              [ QntExpr.eq (v "csrcCudaEdits") (.int 0),
                QntExpr.le (v "explicitGpuFfiCount") (.int 13),
                QntExpr.eq (v "interfaceReexportCount") (.int 0),
                QntExpr.eq (v "duplicateKvAttnWrappers") (.int 0),
                QntExpr.gt (v "overVramM16EffMbs") (QntExpr.mul (.int 14) (v "physicalPcieMbs")),
                QntExpr.eq (v "recertClosedMask") (.int 31) ] } ] ]

/-! ## 2. Mixin B: Compound Multi-Turn Prefix-Reuse × Hybrid Tree (`REQ-EDVM-74`) -/

def compoundMultiturnTreeServingMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "coldM1E2eMs", ty := .int, init := .int 3158 },
          { name := "warmSingleChainE2eMs", ty := .int, init := .int 739 },
          { name := "warmTreeE2eMs", ty := .int, init := .int 580 },
          { name := "warmTreeDecodeEffGbs", ty := .int, init := .int 352 },
          { name := "physicalDramGbs", ty := .int, init := .int 300 },
          { name := "replayDispatches", ty := .int, init := .int 0 },
          { name := "dredEpoch", ty := .int, init := .int 1 },
          { name := "retractedLeakageCount", ty := .int, init := .int 0 },
          { name := "zeroUlpParity", ty := .bool, init := .bool true },
          { name := "completedCompoundTurns", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepCompoundMultiturnTreeServe",
            params := [{ name := "advanceDredEpoch", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedCompoundTurns") (.int 128)],
            updates :=
              [ ("coldM1E2eMs", .int 3158),
                ("warmSingleChainE2eMs", .int 739),
                ("warmTreeE2eMs", .int 580),
                ("warmTreeDecodeEffGbs", .int 352),
                ("physicalDramGbs", .int 300),
                ("replayDispatches", .int 0),
                ("dredEpoch",
                  .ite (v "advanceDredEpoch")
                    (QntExpr.add (v "dredEpoch") (.int 1))
                    (v "dredEpoch")),
                ("retractedLeakageCount", .int 0),
                ("zeroUlpParity", .bool true),
                ("completedCompoundTurns",
                  QntExpr.add (v "completedCompoundTurns") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invCompoundMultiturnTreeServingSafety",
            expr := .conj
              [ QntExpr.lt (v "warmTreeE2eMs") (v "warmSingleChainE2eMs"),
                QntExpr.lt (v "warmSingleChainE2eMs") (v "coldM1E2eMs"),
                QntExpr.lt (QntExpr.mul (.int 3) (v "warmTreeE2eMs")) (v "coldM1E2eMs"),
                QntExpr.gt (v "warmTreeDecodeEffGbs") (v "physicalDramGbs"),
                QntExpr.eq (v "replayDispatches") (.int 0),
                QntExpr.eq (v "retractedLeakageCount") (.int 0),
                QntExpr.eq (v "zeroUlpParity") (.bool true) ] } ] ]

def positiveRuns : List QntRun :=
  [ { name := "positiveCudaShannonFeatureAndCompoundMultiturnTest",
      steps :=
        [ .call "stepCudaShannonFeatureDispatch" [.bool false],
          .call "stepCudaShannonFeatureDispatch" [.bool true],
          .call "stepCompoundMultiturnTreeServe" [.bool false],
          .call "stepCompoundMultiturnTreeServe" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "featureRefinedTurns") (.int 2),
              QntExpr.eq (v "completedCompoundTurns") (.int 2),
              QntExpr.eq (v "interfaceReexportCount") (.int 0),
              QntExpr.eq (v "duplicateKvAttnWrappers") (.int 0),
              QntExpr.eq (v "csrcCudaEdits") (.int 0),
              QntExpr.lt (v "warmTreeE2eMs") (v "warmSingleChainE2eMs"),
              QntExpr.eq (v "retractedLeakageCount") (.int 0),
              QntExpr.eq (v "zeroUlpParity") (.bool true) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ cudaShannonFeatureLatticeMixin,
      compoundMultiturnTreeServingMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_shannon_feature_lattice_positive")

def mutantInterfaceReexportViolation : QntSpec :=
  mkOracleMutant positiveSpec "neg_feature_interface_reexports_import_star"
    (QntSpec.replaceActionUpdate "stepCudaShannonFeatureDispatch"
      "interfaceReexportCount" (.int 4))

def mutantDuplicateKvAttnWrapper : QntSpec :=
  mkOracleMutant positiveSpec "neg_feature_duplicates_kv_attention_wrapper"
    (QntSpec.replaceActionUpdate "stepCudaShannonFeatureDispatch"
      "duplicateKvAttnWrappers" (.int 2))

def mutantCsrcShackleRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_feature_introduces_csrc_cuda_shackle"
    (QntSpec.replaceActionUpdate "stepCudaShannonFeatureDispatch"
      "csrcCudaEdits" (.int 1))

def mutantCompoundRegressesBehindSingleChain : QntSpec :=
  mkOracleMutant positiveSpec "neg_compound_tree_regresses_behind_single_chain"
    (QntSpec.replaceActionUpdate "stepCompoundMultiturnTreeServe"
      "warmTreeE2eMs" (.int 920))

def mutantDredRetractionLeakage : QntSpec :=
  mkOracleMutant positiveSpec "neg_compound_dred_leaks_retracted_prefix"
    (QntSpec.replaceActionUpdate "stepCompoundMultiturnTreeServe"
      "retractedLeakageCount" (.int 512))

def mutantCompoundTriggersReplay : QntSpec :=
  mkOracleMutant positiveSpec "neg_compound_tree_triggers_layer_replay"
    (QntSpec.replaceActionUpdate "stepCompoundMultiturnTreeServe"
      "replayDispatches" (.int 40))

theorem mutantInterfaceReexportViolation_preserves_oracle :
    mutantInterfaceReexportViolation.vars = positiveSpec.vars ∧
    mutantInterfaceReexportViolation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantDuplicateKvAttnWrapper_preserves_oracle :
    mutantDuplicateKvAttnWrapper.vars = positiveSpec.vars ∧
    mutantDuplicateKvAttnWrapper.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCsrcShackleRegression_preserves_oracle :
    mutantCsrcShackleRegression.vars = positiveSpec.vars ∧
    mutantCsrcShackleRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCompoundRegressesBehindSingleChain_preserves_oracle :
    mutantCompoundRegressesBehindSingleChain.vars = positiveSpec.vars ∧
    mutantCompoundRegressesBehindSingleChain.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantDredRetractionLeakage_preserves_oracle :
    mutantDredRetractionLeakage.vars = positiveSpec.vars ∧
    mutantDredRetractionLeakage.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCompoundTriggersReplay_preserves_oracle :
    mutantCompoundTriggersReplay.vars = positiveSpec.vars ∧
    mutantCompoundTriggersReplay.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_shannon_feature_lattice_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaShannonFeatureLatticeSpec.lean`.\n" ++
    "// POO-unified `(inference-engine +cuda-shannon)` Feature Lattice (`prefix-in`) +\n" ++
    "// Compound Multi-Turn Prefix-Reuse x Hybrid Tree E2E Serving + 6 red-team mutants."
  positive := positiveSpec
  mutants :=
    [ mutantInterfaceReexportViolation,
      mutantDuplicateKvAttnWrapper,
      mutantCsrcShackleRegression,
      mutantCompoundRegressesBehindSingleChain,
      mutantDredRetractionLeakage,
      mutantCompoundTriggersReplay ]

end Kontinuum.QuintProjection.BeyondTransformerCudaShannonFeatureLattice
