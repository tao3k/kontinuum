import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Kontinuum's Unified Full-Duplex
Epistemic Director and Vectorized Generation-Guarded Elastic MoE Slab
(`BeyondTransformerDuplexDirectorSlabSpec.lean`):
  1. `fullDuplexEpistemicDirectorMixin` (`FDED-1..4`):
     - `ringMovableHeapBytes == 0` & `ingestedDifferentialTileBytes < denseFrameTileBytes`,
     - `unauthorizedTaintedActuations == 0` & `taintedCrossArchGraduations == 0`,
     - `bargeInZombieMoeSlots == 0`, `staleHeterogeneousL0Hits == 0`, `baseCoreMoeEvictions == 0`.
  2. `vectorizedElasticSlabRefinementMixin`:
     - `staleGenerationRefinementInstalls == 0` (ABA-safe generation-guarded deferred EoRA),
     - `unsealedGpuDispatchPacks == 0` (tri-backend `256B` indirect dispatch seal gate),
     - `elasticSlabLiveBytes < denseFp32MoeBytes`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerDuplexDirectorSlab

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Unified Full-Duplex Epistemic Director & Multi-Hop Taint Firewall -/

def fullDuplexEpistemicDirectorMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "ringMovableHeapBytes", ty := .int, init := .int 0 },
          { name := "ingestedDifferentialTileBytes", ty := .int, init := .int 16384 },
          { name := "denseFrameTileBytes", ty := .int, init := .int 1048576 },
          { name := "unauthorizedTaintedActuations", ty := .int, init := .int 0 },
          { name := "taintedCrossArchGraduations", ty := .int, init := .int 0 },
          { name := "bargeInZombieMoeSlots", ty := .int, init := .int 0 },
          { name := "staleHeterogeneousL0Hits", ty := .int, init := .int 0 },
          { name := "baseCoreMoeEvictions", ty := .int, init := .int 0 },
          { name := "completedDirectorTurns", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepFullDuplexEpistemicDirectorTurn",
            params := [{ name := "bargeInOrTaintProbe", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedDirectorTurns") (.int 128)],
            updates :=
              [ ("ringMovableHeapBytes", .int 0),
                ("ingestedDifferentialTileBytes",
                  QntExpr.ite (v "bargeInOrTaintProbe") (.int 24576) (.int 16384)),
                ("denseFrameTileBytes", .int 1048576),
                ("unauthorizedTaintedActuations", .int 0),
                ("taintedCrossArchGraduations", .int 0),
                ("bargeInZombieMoeSlots", .int 0),
                ("staleHeterogeneousL0Hits", .int 0),
                ("baseCoreMoeEvictions", .int 0),
                ("completedDirectorTurns",
                  QntExpr.add (v "completedDirectorTurns") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invFullDuplexEpistemicDirectorSafety",
            expr := .conj
              [ QntExpr.eq (v "ringMovableHeapBytes") (.int 0),
                QntExpr.lt (v "ingestedDifferentialTileBytes") (v "denseFrameTileBytes"),
                QntExpr.eq (v "unauthorizedTaintedActuations") (.int 0),
                QntExpr.eq (v "taintedCrossArchGraduations") (.int 0),
                QntExpr.eq (v "bargeInZombieMoeSlots") (.int 0),
                QntExpr.eq (v "staleHeterogeneousL0Hits") (.int 0),
                QntExpr.eq (v "baseCoreMoeEvictions") (.int 0),
                QntExpr.ge (v "completedDirectorTurns") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Vectorized Quad-LUT Elastic MoE Slab & ABA-Safe Async Refinement -/

def vectorizedElasticSlabRefinementMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "staleGenerationRefinementInstalls", ty := .int, init := .int 0 },
          { name := "unsealedGpuDispatchPacks", ty := .int, init := .int 0 },
          { name := "elasticSlabLiveBytes", ty := .int, init := .int 43200 },
          { name := "denseFp32MoeBytes", ty := .int, init := .int 147456 },
          { name := "completedSlabRefinementSteps", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepVectorizedElasticSlabRefinement",
            params := [{ name := "concurrentTierTransition", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedSlabRefinementSteps") (.int 128)],
            updates :=
              [ ("staleGenerationRefinementInstalls", .int 0),
                ("unsealedGpuDispatchPacks", .int 0),
                ("elasticSlabLiveBytes",
                  QntExpr.ite (v "concurrentTierTransition") (.int 36864) (.int 43200)),
                ("denseFp32MoeBytes", .int 147456),
                ("completedSlabRefinementSteps",
                  QntExpr.add (v "completedSlabRefinementSteps") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invVectorizedElasticSlabRefinementSafety",
            expr := .conj
              [ QntExpr.eq (v "staleGenerationRefinementInstalls") (.int 0),
                QntExpr.eq (v "unsealedGpuDispatchPacks") (.int 0),
                QntExpr.lt (v "elasticSlabLiveBytes") (v "denseFp32MoeBytes"),
                QntExpr.ge (v "completedSlabRefinementSteps") (.int 0) ] } ] ]

/-! ## 3. Positive Lifecycle Trace & Composed Specification -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerDuplexDirectorSlabLifecycleTest",
      steps :=
        [ .call "stepFullDuplexEpistemicDirectorTurn" [.bool false],
          .call "stepFullDuplexEpistemicDirectorTurn" [.bool true],
          .call "stepVectorizedElasticSlabRefinement" [.bool false],
          .call "stepVectorizedElasticSlabRefinement" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedDirectorTurns") (.int 2),
              QntExpr.eq (v "ringMovableHeapBytes") (.int 0),
              QntExpr.eq (v "unauthorizedTaintedActuations") (.int 0),
              QntExpr.eq (v "taintedCrossArchGraduations") (.int 0),
              QntExpr.eq (v "bargeInZombieMoeSlots") (.int 0),
              QntExpr.eq (v "staleHeterogeneousL0Hits") (.int 0),
              QntExpr.eq (v "staleGenerationRefinementInstalls") (.int 0),
              QntExpr.eq (v "unsealedGpuDispatchPacks") (.int 0),
              QntExpr.eq (v "completedSlabRefinementSteps") (.int 2) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ fullDuplexEpistemicDirectorMixin,
      vectorizedElasticSlabRefinementMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_duplex_director_slab_positive")

/-! ## 4. Six Kernel-Checked Oracle-Preserving Red-Team Mutants -/

def mutantLaunderedMultiHopTaintedActuation : QntSpec :=
  mkOracleMutant positiveSpec "neg_laundered_multi_hop_tainted_actuation"
    (QntSpec.replaceActionUpdate "stepFullDuplexEpistemicDirectorTurn"
      "unauthorizedTaintedActuations" (.int 1))

def mutantTaintedCrossArchCartridgeGraduation : QntSpec :=
  mkOracleMutant positiveSpec "neg_tainted_cross_arch_cartridge_graduation"
    (QntSpec.replaceActionUpdate "stepFullDuplexEpistemicDirectorTurn"
      "taintedCrossArchGraduations" (.int 1))

def mutantBargeInZombieMoeLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_barge_in_zombie_moe_leak"
    (QntSpec.replaceActionUpdate "stepFullDuplexEpistemicDirectorTurn"
      "bargeInZombieMoeSlots" (.int 2))

def mutantUnfencedPeerStaleL0AfterBargeIn : QntSpec :=
  mkOracleMutant positiveSpec "neg_unfenced_peer_stale_l0_after_barge_in"
    (QntSpec.replaceActionUpdate "stepFullDuplexEpistemicDirectorTurn"
      "staleHeterogeneousL0Hits" (.int 1))

def mutantAbaStaleGenerationEoRARefinement : QntSpec :=
  mkOracleMutant positiveSpec "neg_aba_stale_generation_eora_refinement"
    (QntSpec.replaceActionUpdate "stepVectorizedElasticSlabRefinement"
      "staleGenerationRefinementInstalls" (.int 1))

def mutantUnsealedIndirectGpuDispatchPack : QntSpec :=
  mkOracleMutant positiveSpec "neg_unsealed_indirect_gpu_dispatch_pack"
    (QntSpec.replaceActionUpdate "stepVectorizedElasticSlabRefinement"
      "unsealedGpuDispatchPacks" (.int 1))

theorem mutantLaunderedMultiHopTaintedActuation_preserves_oracle :
    mutantLaunderedMultiHopTaintedActuation.vars = positiveSpec.vars ∧
    mutantLaunderedMultiHopTaintedActuation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTaintedCrossArchCartridgeGraduation_preserves_oracle :
    mutantTaintedCrossArchCartridgeGraduation.vars = positiveSpec.vars ∧
    mutantTaintedCrossArchCartridgeGraduation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantBargeInZombieMoeLeak_preserves_oracle :
    mutantBargeInZombieMoeLeak.vars = positiveSpec.vars ∧
    mutantBargeInZombieMoeLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantUnfencedPeerStaleL0AfterBargeIn_preserves_oracle :
    mutantUnfencedPeerStaleL0AfterBargeIn.vars = positiveSpec.vars ∧
    mutantUnfencedPeerStaleL0AfterBargeIn.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantAbaStaleGenerationEoRARefinement_preserves_oracle :
    mutantAbaStaleGenerationEoRARefinement.vars = positiveSpec.vars ∧
    mutantAbaStaleGenerationEoRARefinement.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantUnsealedIndirectGpuDispatchPack_preserves_oracle :
    mutantUnsealedIndirectGpuDispatchPack.vars = positiveSpec.vars ∧
    mutantUnsealedIndirectGpuDispatchPack.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_duplex_director_slab_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerDuplexDirectorSlabSpec.lean`.\n" ++
    "// POO-unified Full-Duplex Epistemic Director & Vectorized Generation-Guarded Elastic MoE Slab\n" ++
    "// Specification + 6 kernel-checked delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantLaunderedMultiHopTaintedActuation,
      mutantTaintedCrossArchCartridgeGraduation,
      mutantBargeInZombieMoeLeak,
      mutantUnfencedPeerStaleL0AfterBargeIn,
      mutantAbaStaleGenerationEoRARefinement,
      mutantUnsealedIndirectGpuDispatchPack ]
  deltaBase := some "beyond_transformer_duplex_director_slab_base"

end Kontinuum.QuintProjection.BeyondTransformerDuplexDirectorSlab
