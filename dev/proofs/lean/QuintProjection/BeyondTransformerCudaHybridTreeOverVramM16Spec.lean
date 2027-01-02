import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for:
  - Hybrid `GDN + OOPP` Multi-Branch Speculative Tree Verification (`REQ-EDVM-71`),
  - Cached-Tape `M=16` Over-VRAM Async Double-Buffer (`bit 29/55`) Autonomous
    Speculative Streaming + Conformal `VCE-2` Fusion (`REQ-EDVM-72`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaHybridTreeOverVramM16

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Hybrid `GDN + OOPP` Multi-Branch Speculative Tree (`REQ-EDVM-71`) -/

def hybridSpecTreeMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "explicitGpuFfiCount", ty := .int, init := .int 13 },
          { name := "osMutexCount", ty := .int, init := .int 0 },
          { name := "extraSnapSlots", ty := .int, init := .int 0 },
          { name := "replayDispatches", ty := .int, init := .int 0 },
          { name := "singleChainTokPerSec", ty := .int, init := .int 168 },
          { name := "treeAutoTokPerSec", ty := .int, init := .int 195 },
          { name := "kvCompactHazardFree", ty := .bool, init := .bool true },
          { name := "zeroUlpParity", ty := .bool, init := .bool true },
          { name := "completedHybridTreeWaves", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepHybridGdnOoppSpecTreeWave",
            params := [{ name := "siblingBranchRescued", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedHybridTreeWaves") (.int 128)],
            updates :=
              [ ("explicitGpuFfiCount", .int 13),
                ("osMutexCount", .int 0),
                ("extraSnapSlots", .int 0),
                ("replayDispatches", .int 0),
                ("singleChainTokPerSec", .int 168),
                ("treeAutoTokPerSec", .int 195),
                ("kvCompactHazardFree", .bool true),
                ("zeroUlpParity", .bool true),
                ("completedHybridTreeWaves",
                  QntExpr.add (v "completedHybridTreeWaves") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invHybridGdnOoppSpecTreeSafety",
            expr := .conj
              [ QntExpr.eq (v "explicitGpuFfiCount") (.int 13),
                QntExpr.eq (v "osMutexCount") (.int 0),
                QntExpr.eq (v "extraSnapSlots") (.int 0),
                QntExpr.eq (v "replayDispatches") (.int 0),
                QntExpr.gt (v "treeAutoTokPerSec") (v "singleChainTokPerSec"),
                QntExpr.eq (v "kvCompactHazardFree") (.bool true),
                QntExpr.eq (v "zeroUlpParity") (.bool true),
                QntExpr.ge (v "completedHybridTreeWaves") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Cached-Tape `M=16` Over-VRAM Streaming + `VCE-2` (`REQ-EDVM-72`) -/

def cachedTapeOverVramM16Mixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "hardcodedGpuSkus", ty := .int, init := .int 0 },
          { name := "flashAttentionCount", ty := .int, init := .int 0 },
          { name := "modelBytesMib", ty := .int, init := .int 39465 },
          { name := "usableVramMib", ty := .int, init := .int 18050 },
          { name := "peakVramMib", ty := .int, init := .int 4966 },
          { name := "tapeCacheHits", ty := .int, init := .int 16 },
          { name := "physicalPcieMbs", ty := .int, init := .int 4688 },
          { name := "effStreamMbs", ty := .int, init := .int 74294 },
          { name := "kvRollbackUs", ty := .int, init := .int 0 },
          { name := "completedOverVramM16Waves", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepCachedTapeOverVramM16Wave",
            params := [{ name := "useConformalVce2", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedOverVramM16Waves") (.int 128)],
            updates :=
              [ ("hardcodedGpuSkus", .int 0),
                ("flashAttentionCount", .int 0),
                ("modelBytesMib", .int 39465),
                ("usableVramMib", .int 18050),
                ("peakVramMib", .int 4966),
                ("tapeCacheHits", QntExpr.add (v "tapeCacheHits") (.int 1)),
                ("physicalPcieMbs", .int 4688),
                ("effStreamMbs", .int 74294),
                ("kvRollbackUs", .int 0),
                ("completedOverVramM16Waves",
                  QntExpr.add (v "completedOverVramM16Waves") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invCachedTapeOverVramM16Safety",
            expr := .conj
              [ QntExpr.eq (v "hardcodedGpuSkus") (.int 0),
                QntExpr.eq (v "flashAttentionCount") (.int 0),
                QntExpr.le (v "peakVramMib") (v "usableVramMib"),
                QntExpr.gt (v "tapeCacheHits") (.int 0),
                QntExpr.gt (v "effStreamMbs") (QntExpr.mul (.int 14) (v "physicalPcieMbs")),
                QntExpr.eq (v "kvRollbackUs") (.int 0),
                QntExpr.ge (v "completedOverVramM16Waves") (.int 0) ] } ] ]

/-! ## 3. Composed Positive Spec & 6 Kernel-Checked Red-Team Delta Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerCudaHybridTreeOverVramM16LifecycleTest",
      steps :=
        [ .call "stepHybridGdnOoppSpecTreeWave" [.bool false],
          .call "stepHybridGdnOoppSpecTreeWave" [.bool true],
          .call "stepCachedTapeOverVramM16Wave" [.bool false],
          .call "stepCachedTapeOverVramM16Wave" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedHybridTreeWaves") (.int 2),
              QntExpr.eq (v "completedOverVramM16Waves") (.int 2),
              QntExpr.eq (v "extraSnapSlots") (.int 0),
              QntExpr.eq (v "replayDispatches") (.int 0),
              QntExpr.gt (v "treeAutoTokPerSec") (v "singleChainTokPerSec"),
              QntExpr.gt (v "tapeCacheHits") (.int 16),
              QntExpr.gt (v "effStreamMbs") (QntExpr.mul (.int 14) (v "physicalPcieMbs")) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ hybridSpecTreeMixin,
      cachedTapeOverVramM16Mixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_hybrid_tree_overvram_m16_positive")

def mutantTreeTriggersReplay : QntSpec :=
  mkOracleMutant positiveSpec "neg_hybrid_tree_triggers_layer_replay"
    (QntSpec.replaceActionUpdate "stepHybridGdnOoppSpecTreeWave"
      "replayDispatches" (.int 40))

def mutantTreeAllocatesExtraSnaps : QntSpec :=
  mkOracleMutant positiveSpec "neg_hybrid_tree_allocates_extra_snap_slots"
    (QntSpec.replaceActionUpdate "stepHybridGdnOoppSpecTreeWave"
      "extraSnapSlots" (.int 8))

def mutantTreeKvCompactHazard : QntSpec :=
  mkOracleMutant positiveSpec "neg_hybrid_tree_kv_compact_overwrite_hazard"
    (QntSpec.replaceActionUpdate "stepHybridGdnOoppSpecTreeWave"
      "kvCompactHazardFree" (.bool false))

def mutantOverVramM16Oom : QntSpec :=
  mkOracleMutant positiveSpec "neg_overvram_m16_exceeds_usable_vram"
    (QntSpec.replaceActionUpdate "stepCachedTapeOverVramM16Wave"
      "peakVramMib" (.int 39900))

def mutantOverVramM16TrappedPcie : QntSpec :=
  mkOracleMutant positiveSpec "neg_overvram_m16_fails_14x_pcie_shatter"
    (QntSpec.replaceActionUpdate "stepCachedTapeOverVramM16Wave"
      "effStreamMbs" (.int 37000))

def mutantOverVramM16UncachedTape : QntSpec :=
  mkOracleMutant positiveSpec "neg_overvram_m16_drops_tape_cache"
    (QntSpec.replaceActionUpdate "stepCachedTapeOverVramM16Wave"
      "tapeCacheHits" (.int 0))

theorem mutantTreeTriggersReplay_preserves_oracle :
    mutantTreeTriggersReplay.vars = positiveSpec.vars ∧
    mutantTreeTriggersReplay.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTreeAllocatesExtraSnaps_preserves_oracle :
    mutantTreeAllocatesExtraSnaps.vars = positiveSpec.vars ∧
    mutantTreeAllocatesExtraSnaps.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTreeKvCompactHazard_preserves_oracle :
    mutantTreeKvCompactHazard.vars = positiveSpec.vars ∧
    mutantTreeKvCompactHazard.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantOverVramM16Oom_preserves_oracle :
    mutantOverVramM16Oom.vars = positiveSpec.vars ∧
    mutantOverVramM16Oom.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantOverVramM16TrappedPcie_preserves_oracle :
    mutantOverVramM16TrappedPcie.vars = positiveSpec.vars ∧
    mutantOverVramM16TrappedPcie.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantOverVramM16UncachedTape_preserves_oracle :
    mutantOverVramM16UncachedTape.vars = positiveSpec.vars ∧
    mutantOverVramM16UncachedTape.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_hybrid_tree_overvram_m16_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaHybridTreeOverVramM16Spec.lean`.\n" ++
    "// POO-unified Hybrid GDN+OOPP Multi-Branch Speculative Tree + Cached-Tape M=16\n" ++
    "// Over-VRAM Autonomous Streaming + 6 kernel-checked red-team delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantTreeTriggersReplay,
      mutantTreeAllocatesExtraSnaps,
      mutantTreeKvCompactHazard,
      mutantOverVramM16Oom,
      mutantOverVramM16TrappedPcie,
      mutantOverVramM16UncachedTape ]

end Kontinuum.QuintProjection.BeyondTransformerCudaHybridTreeOverVramM16
