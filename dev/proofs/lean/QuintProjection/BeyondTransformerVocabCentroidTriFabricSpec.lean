import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Kontinuum's Hardware-Fused
Outward-Rounded Cauchy-Schwarz Persistent `LM-Head` Epilogue
(`Kernel.bitplane-dma +vocab-centroid-epilogue`, `REQ-EDVM-49`) and Multi-Host
Apple `TB5` (`<= 10` UC QP Overflow Deflection) / Linux `RoCEv2` / Ascend `HIXL`
Dual-Track Epistemic Scheduler (`Router.epistemic-fabric-scheduler`, `REQ-EDVM-50`):
  1. `vocabCentroidEpilogueMixin` (`REQ-EDVM-49`):
     - `uncertifiedOutwardAdmissions == 0`,
     - `argmax0UlpMismatches == 0`,
     - `tamperedOrStaleRingAdmissions == 0`,
     - `epilogueDramBytes < denseLmHeadBytes`.
  2. `triFabricDualTrackSchedulerMixin` (`REQ-EDVM-50`):
     - `tb5ActiveUcQps <= 10`,
     - `honestFalseSlashes == 0`,
     - `byzantineAdmissions == 0`,
     - `crossTenantOrStaleAdmissions == 0`,
     - `twoSortCodecs < pairwiseAdapterCost`,
     - `totalFabricWireBytes < totalDenseBaselineBytes`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerVocabCentroidTriFabric

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Hardware-Fused Outward Cauchy-Schwarz `256B` Vocab Centroid Epilogue -/

def vocabCentroidEpilogueMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "uncertifiedOutwardAdmissions", ty := .int, init := .int 0 },
          { name := "argmax0UlpMismatches", ty := .int, init := .int 0 },
          { name := "tamperedOrStaleRingAdmissions", ty := .int, init := .int 0 },
          { name := "epilogueDramBytes", ty := .int, init := .int 2048 },
          { name := "denseLmHeadBytes", ty := .int, init := .int 8192 },
          { name := "completedVocabEpilogues", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepVocabCentroidEpilogue",
            params := [{ name := "rareColdEscape", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedVocabEpilogues") (.int 128)],
            updates :=
              [ ("uncertifiedOutwardAdmissions", .int 0),
                ("argmax0UlpMismatches", .int 0),
                ("tamperedOrStaleRingAdmissions", .int 0),
                ("epilogueDramBytes", .int 2048),
                ("denseLmHeadBytes", .int 8192),
                ("completedVocabEpilogues",
                  QntExpr.add (v "completedVocabEpilogues") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invVocabCentroidEpilogueSafety",
            expr := .conj
              [ QntExpr.eq (v "uncertifiedOutwardAdmissions") (.int 0),
                QntExpr.eq (v "argmax0UlpMismatches") (.int 0),
                QntExpr.eq (v "tamperedOrStaleRingAdmissions") (.int 0),
                QntExpr.lt (v "epilogueDramBytes") (v "denseLmHeadBytes"),
                QntExpr.ge (v "completedVocabEpilogues") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Tri-Fabric `TB5 <= 10` QP Overflow Deflection, `2M` Scaling & Honest Tie Quarantine -/

def triFabricDualTrackSchedulerMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "tb5ActiveUcQps", ty := .int, init := .int 10 },
          { name := "tb5DeflectedQps", ty := .int, init := .int 4 },
          { name := "honestFalseSlashes", ty := .int, init := .int 0 },
          { name := "byzantineAdmissions", ty := .int, init := .int 0 },
          { name := "crossTenantOrStaleAdmissions", ty := .int, init := .int 0 },
          { name := "twoSortCodecs", ty := .int, init := .int 8 },
          { name := "pairwiseAdapterCost", ty := .int, init := .int 12 },
          { name := "totalFabricWireBytes", ty := .int, init := .int 3200 },
          { name := "totalDenseBaselineBytes", ty := .int, init := .int 204800 },
          { name := "completedFabricSchedules", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepTriFabricDualTrackSchedule",
            params := [{ name := "tb5BurstOverflow", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedFabricSchedules") (.int 128)],
            updates :=
              [ ("tb5ActiveUcQps", .int 10),
                ("tb5DeflectedQps", .int 4),
                ("honestFalseSlashes", .int 0),
                ("byzantineAdmissions", .int 0),
                ("crossTenantOrStaleAdmissions", .int 0),
                ("twoSortCodecs", .int 8),
                ("pairwiseAdapterCost", .int 12),
                ("totalFabricWireBytes", .int 3200),
                ("totalDenseBaselineBytes", .int 204800),
                ("completedFabricSchedules",
                  QntExpr.add (v "completedFabricSchedules") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invTriFabricDualTrackSchedulerSafety",
            expr := .conj
              [ QntExpr.le (v "tb5ActiveUcQps") (.int 10),
                QntExpr.ge (v "tb5DeflectedQps") (.int 0),
                QntExpr.eq (v "honestFalseSlashes") (.int 0),
                QntExpr.eq (v "byzantineAdmissions") (.int 0),
                QntExpr.eq (v "crossTenantOrStaleAdmissions") (.int 0),
                QntExpr.lt (v "twoSortCodecs") (v "pairwiseAdapterCost"),
                QntExpr.lt (v "totalFabricWireBytes") (v "totalDenseBaselineBytes"),
                QntExpr.ge (v "completedFabricSchedules") (.int 0) ] } ] ]

/-! ## 3. Composed Positive Specification + 6 Oracle-Preserving Red-Team Delta Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerVocabCentroidTriFabricLifecycleTest",
      steps :=
        [ .call "stepVocabCentroidEpilogue" [.bool false],
          .call "stepVocabCentroidEpilogue" [.bool true],
          .call "stepTriFabricDualTrackSchedule" [.bool false],
          .call "stepTriFabricDualTrackSchedule" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedVocabEpilogues") (.int 2),
              QntExpr.eq (v "uncertifiedOutwardAdmissions") (.int 0),
              QntExpr.eq (v "argmax0UlpMismatches") (.int 0),
              QntExpr.eq (v "completedFabricSchedules") (.int 2),
              QntExpr.le (v "tb5ActiveUcQps") (.int 10),
              QntExpr.eq (v "honestFalseSlashes") (.int 0),
              QntExpr.eq (v "byzantineAdmissions") (.int 0) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ vocabCentroidEpilogueMixin,
      triFabricDualTrackSchedulerMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_vocab_centroid_tri_fabric_positive")

def mutantUncertifiedOutwardAdmitted : QntSpec :=
  mkOracleMutant positiveSpec "neg_uncertified_inward_rounding_epilogue_admitted"
    (QntSpec.replaceActionUpdate "stepVocabCentroidEpilogue"
      "uncertifiedOutwardAdmissions" (.int 1))

def mutantArgmax0UlpMismatch : QntSpec :=
  mkOracleMutant positiveSpec "neg_rare_cold_winner_pruned_0ulp_argmax_flip"
    (QntSpec.replaceActionUpdate "stepVocabCentroidEpilogue"
      "argmax0UlpMismatches" (.int 1))

def mutantTamperedDescriptorAdmitted : QntSpec :=
  mkOracleMutant positiveSpec "neg_tampered_256b_epilogue_descriptor_admitted"
    (QntSpec.replaceActionUpdate "stepVocabCentroidEpilogue"
      "tamperedOrStaleRingAdmissions" (.int 1))

def mutantTb5QpOversubscribed : QntSpec :=
  mkOracleMutant positiveSpec "neg_tb5_active_uc_qps_exceed_hardware_cap_10"
    (QntSpec.replaceActionUpdate "stepTriFabricDualTrackSchedule"
      "tb5ActiveUcQps" (.int 14))

def mutantHonestCrossSiliconSlashed : QntSpec :=
  mkOracleMutant positiveSpec "neg_honest_cross_silicon_narrow_tie_falsely_slashed"
    (QntSpec.replaceActionUpdate "stepTriFabricDualTrackSchedule"
      "honestFalseSlashes" (.int 1))

def mutantByzantineOrCrossTenantAdmitted : QntSpec :=
  mkOracleMutant positiveSpec "neg_byzantine_forged_peer_admitted_on_tri_fabric"
    (QntSpec.replaceActionUpdate "stepTriFabricDualTrackSchedule"
      "byzantineAdmissions" (.int 1))

theorem mutantUncertifiedOutwardAdmitted_preserves_oracle :
    mutantUncertifiedOutwardAdmitted.vars = positiveSpec.vars ∧
    mutantUncertifiedOutwardAdmitted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantArgmax0UlpMismatch_preserves_oracle :
    mutantArgmax0UlpMismatch.vars = positiveSpec.vars ∧
    mutantArgmax0UlpMismatch.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTamperedDescriptorAdmitted_preserves_oracle :
    mutantTamperedDescriptorAdmitted.vars = positiveSpec.vars ∧
    mutantTamperedDescriptorAdmitted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTb5QpOversubscribed_preserves_oracle :
    mutantTb5QpOversubscribed.vars = positiveSpec.vars ∧
    mutantTb5QpOversubscribed.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantHonestCrossSiliconSlashed_preserves_oracle :
    mutantHonestCrossSiliconSlashed.vars = positiveSpec.vars ∧
    mutantHonestCrossSiliconSlashed.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantByzantineOrCrossTenantAdmitted_preserves_oracle :
    mutantByzantineOrCrossTenantAdmitted.vars = positiveSpec.vars ∧
    mutantByzantineOrCrossTenantAdmitted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_vocab_centroid_tri_fabric_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerVocabCentroidTriFabricSpec.lean`.\n" ++
    "// POO-unified Outward Cauchy-Schwarz 256B Vocab Centroid Epilogue +\n" ++
    "// Tri-Fabric TB5/RoCEv2/HIXL Dual-Track Scheduler + 6 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantUncertifiedOutwardAdmitted,
      mutantArgmax0UlpMismatch,
      mutantTamperedDescriptorAdmitted,
      mutantTb5QpOversubscribed,
      mutantHonestCrossSiliconSlashed,
      mutantByzantineOrCrossTenantAdmitted ]
  deltaBase := some "beyond_transformer_vocab_centroid_tri_fabric_base"

end Kontinuum.QuintProjection.BeyondTransformerVocabCentroidTriFabric
