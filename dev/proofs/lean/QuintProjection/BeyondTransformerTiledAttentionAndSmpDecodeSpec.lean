import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for 2D Block-Tiled
Online-Softmax Attention, Split-KV Parallel Decode, Zero-Alloc Multi-Core
SMP `M=1` Decode, and Hoisted Parallel-Head Hybrid-SSM
(`BeyondTransformerTiledAttentionAndSmpDecodeSpec.lean`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerTiledAttentionAndSmpDecode

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: 2D Block-Tiled Online Attention & Split-KV Parallel Decode -/

def tiledOnlineAndSplitKvMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "attnStage", ty := .int, init := .int 0 },
          { name := "kvReadMultiplier", ty := .int, init := .int 1 },
          { name := "tileScratchOvershoot", ty := .int, init := .int 0 },
          { name := "splitKvGapOrOverlap", ty := .int, init := .int 0 },
          { name := "lseUnrescaledErrors", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepTiledOnlineCausalPrefill",
            params := [],
            guards := [ QntExpr.eq (v "attnStage") (.int 0) ],
            updates :=
              [ ("attnStage", .int 1),
                ("kvReadMultiplier", .int 1),
                ("tileScratchOvershoot", .int 0) ] },
          { name := "stepSplitKvDecodeAndLseMerge",
            params := [],
            guards := [ QntExpr.eq (v "attnStage") (.int 1) ],
            updates :=
              [ ("attnStage", .int 2),
                ("splitKvGapOrOverlap", .int 0),
                ("lseUnrescaledErrors", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invSinglePassKvBlockDecodePerChunk",
            expr := QntExpr.le (v "kvReadMultiplier") (.int 1) },
          { name := "invTileScratchBoundedByTpb",
            expr := QntExpr.eq (v "tileScratchOvershoot") (.int 0) },
          { name := "invSplitKvPartitionExactCover",
            expr := QntExpr.eq (v "splitKvGapOrOverlap") (.int 0) },
          { name := "invSplitKvLseMergeExact",
            expr := QntExpr.eq (v "lseUnrescaledErrors") (.int 0) } ] ]

/-! ## 2. Mixin B: Unified `M=1` SMP Decode & Hoisted Parallel-Head SSM -/

def smpM1DecodeAndHoistedSsmMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "decodeStage", ty := .int, init := .int 0 },
          { name := "m1SmpExileCount", ty := .int, init := .int 0 },
          { name := "steadyPerLayerAllocs", ty := .int, init := .int 0 },
          { name := "ssmHeadShardCollisions", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepUnifiedSmpM1Decode",
            params := [],
            guards := [ QntExpr.eq (v "decodeStage") (.int 0) ],
            updates :=
              [ ("decodeStage", .int 1),
                ("m1SmpExileCount", .int 0),
                ("steadyPerLayerAllocs", .int 0) ] },
          { name := "stepHoistedParallelHeadSsmScan",
            params := [],
            guards := [ QntExpr.eq (v "decodeStage") (.int 1) ],
            updates :=
              [ ("decodeStage", .int 2),
                ("steadyPerLayerAllocs", .int 0),
                ("ssmHeadShardCollisions", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invNoSmpExileOnM1Decode",
            expr := QntExpr.eq (v "m1SmpExileCount") (.int 0) },
          { name := "invZeroSteadyPerLayerAllocs",
            expr := QntExpr.eq (v "steadyPerLayerAllocs") (.int 0) },
          { name := "invDisjointSsmHeadShards",
            expr := QntExpr.eq (v "ssmHeadShardCollisions") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runTiledAttentionAndSmpM1Lifecycle",
      steps :=
        [ .call "init" [],
          .call "stepTiledOnlineCausalPrefill" [],
          .call "stepSplitKvDecodeAndLseMerge" [],
          .call "stepUnifiedSmpM1Decode" [],
          .call "stepHoistedParallelHeadSsmScan" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ tiledOnlineAndSplitKvMixin,
      smpM1DecodeAndHoistedSsmMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_tiled_attention_and_smp_decode_positive")

def mut1MaterializedPerQueryKvReads : QntSpec :=
  mkOracleMutant positiveSpec "neg_materialized_per_query_kv_reads"
    (QntSpec.replaceActionUpdate "stepTiledOnlineCausalPrefill"
      "kvReadMultiplier" (.int 32))

def mut2OversizedFullSlabScratch : QntSpec :=
  mkOracleMutant positiveSpec "neg_oversized_full_slab_scratch"
    (QntSpec.replaceActionUpdate "stepTiledOnlineCausalPrefill"
      "tileScratchOvershoot" (.int 4096))

def mut3SplitKvShardGap : QntSpec :=
  mkOracleMutant positiveSpec "neg_split_kv_shard_gap"
    (QntSpec.replaceActionUpdate "stepSplitKvDecodeAndLseMerge"
      "splitKvGapOrOverlap" (.int 1))

def mut4UnrescaledSplitKvMerge : QntSpec :=
  mkOracleMutant positiveSpec "neg_unrescaled_split_kv_merge"
    (QntSpec.replaceActionUpdate "stepSplitKvDecodeAndLseMerge"
      "lseUnrescaledErrors" (.int 1))

def mut5ExileM1DecodeToSingleCore : QntSpec :=
  mkOracleMutant positiveSpec "neg_exile_m1_decode_to_single_core"
    (QntSpec.replaceActionUpdate "stepUnifiedSmpM1Decode"
      "m1SmpExileCount" (.int 1))

def mut6PerLayerSsmHeapChurn : QntSpec :=
  mkOracleMutant positiveSpec "neg_per_layer_ssm_heap_churn"
    (QntSpec.replaceActionUpdate "stepHoistedParallelHeadSsmScan"
      "steadyPerLayerAllocs" (.int 160))

theorem mut1MaterializedPerQueryKvReads_preserves_oracle :
    mut1MaterializedPerQueryKvReads.vars = positiveSpec.vars ∧
    mut1MaterializedPerQueryKvReads.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2OversizedFullSlabScratch_preserves_oracle :
    mut2OversizedFullSlabScratch.vars = positiveSpec.vars ∧
    mut2OversizedFullSlabScratch.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3SplitKvShardGap_preserves_oracle :
    mut3SplitKvShardGap.vars = positiveSpec.vars ∧
    mut3SplitKvShardGap.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4UnrescaledSplitKvMerge_preserves_oracle :
    mut4UnrescaledSplitKvMerge.vars = positiveSpec.vars ∧
    mut4UnrescaledSplitKvMerge.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5ExileM1DecodeToSingleCore_preserves_oracle :
    mut5ExileM1DecodeToSingleCore.vars = positiveSpec.vars ∧
    mut5ExileM1DecodeToSingleCore.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6PerLayerSsmHeapChurn_preserves_oracle :
    mut6PerLayerSsmHeapChurn.vars = positiveSpec.vars ∧
    mut6PerLayerSsmHeapChurn.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_tiled_attention_and_smp_decode_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerTiledAttentionAndSmpDecodeSpec.lean`.\n" ++
    "// POO-unified 2D Block-Tiled Online-Softmax Attention, Split-KV Parallel Decode,\n" ++
    "// Zero-Alloc Multi-Core SMP M=1 Decode & Hoisted Parallel-Head SSM + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1MaterializedPerQueryKvReads,
      mut2OversizedFullSlabScratch,
      mut3SplitKvShardGap,
      mut4UnrescaledSplitKvMerge,
      mut5ExileM1DecodeToSingleCore,
      mut6PerLayerSsmHeapChurn ]
  deltaBase := some "beyond_transformer_tiled_attention_and_smp_decode_base"

end Kontinuum.QuintProjection.BeyondTransformerTiledAttentionAndSmpDecode
