// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerTiledAttentionAndSmpDecodeSpec.lean`.
// POO-unified 2D Block-Tiled Online-Softmax Attention, Split-KV Parallel Decode,
// Zero-Alloc Multi-Core SMP M=1 Decode & Hoisted Parallel-Head SSM + 6 mutants.

module beyond_transformer_tiled_attention_and_smp_decode_base {
  var decodeStage: int
  var m1SmpExileCount: int
  var steadyPerLayerAllocs: int
  var ssmHeadShardCollisions: int
  var attnStage: int
  var kvReadMultiplier: int
  var tileScratchOvershoot: int
  var splitKvGapOrOverlap: int
  var lseUnrescaledErrors: int

  action init = all {
    decodeStage' = 0,
    m1SmpExileCount' = 0,
    steadyPerLayerAllocs' = 0,
    ssmHeadShardCollisions' = 0,
    attnStage' = 0,
    kvReadMultiplier' = 1,
    tileScratchOvershoot' = 0,
    splitKvGapOrOverlap' = 0,
    lseUnrescaledErrors' = 0,
  }

  action stepUnifiedSmpM1Decode: bool = all {
    (decodeStage == 0),
    decodeStage' = 1,
    m1SmpExileCount' = 0,
    steadyPerLayerAllocs' = 0,
    ssmHeadShardCollisions' = ssmHeadShardCollisions, attnStage' = attnStage, kvReadMultiplier' = kvReadMultiplier, tileScratchOvershoot' = tileScratchOvershoot, splitKvGapOrOverlap' = splitKvGapOrOverlap, lseUnrescaledErrors' = lseUnrescaledErrors,
  }

  action stepHoistedParallelHeadSsmScan: bool = all {
    (decodeStage == 1),
    decodeStage' = 2,
    steadyPerLayerAllocs' = 0,
    ssmHeadShardCollisions' = 0,
    m1SmpExileCount' = m1SmpExileCount, attnStage' = attnStage, kvReadMultiplier' = kvReadMultiplier, tileScratchOvershoot' = tileScratchOvershoot, splitKvGapOrOverlap' = splitKvGapOrOverlap, lseUnrescaledErrors' = lseUnrescaledErrors,
  }

  action stepTiledOnlineCausalPrefill: bool = all {
    (attnStage == 0),
    attnStage' = 1,
    kvReadMultiplier' = 1,
    tileScratchOvershoot' = 0,
    decodeStage' = decodeStage, m1SmpExileCount' = m1SmpExileCount, steadyPerLayerAllocs' = steadyPerLayerAllocs, ssmHeadShardCollisions' = ssmHeadShardCollisions, splitKvGapOrOverlap' = splitKvGapOrOverlap, lseUnrescaledErrors' = lseUnrescaledErrors,
  }

  action stepSplitKvDecodeAndLseMerge: bool = all {
    (attnStage == 1),
    attnStage' = 2,
    splitKvGapOrOverlap' = 0,
    lseUnrescaledErrors' = 0,
    decodeStage' = decodeStage, m1SmpExileCount' = m1SmpExileCount, steadyPerLayerAllocs' = steadyPerLayerAllocs, ssmHeadShardCollisions' = ssmHeadShardCollisions, kvReadMultiplier' = kvReadMultiplier, tileScratchOvershoot' = tileScratchOvershoot,
  }

  action baseStep = any {
    stepUnifiedSmpM1Decode,
    stepHoistedParallelHeadSsmScan,
    stepTiledOnlineCausalPrefill,
    stepSplitKvDecodeAndLseMerge,
  }

  val invNoSmpExileOnM1Decode = (m1SmpExileCount == 0)
  val invZeroSteadyPerLayerAllocs = (steadyPerLayerAllocs == 0)
  val invDisjointSsmHeadShards = (ssmHeadShardCollisions == 0)
  val invSinglePassKvBlockDecodePerChunk = (kvReadMultiplier <= 1)
  val invTileScratchBoundedByTpb = (tileScratchOvershoot == 0)
  val invSplitKvPartitionExactCover = (splitKvGapOrOverlap == 0)
  val invSplitKvLseMergeExact = (lseUnrescaledErrors == 0)

  val invAll = all {
    invNoSmpExileOnM1Decode,
    invZeroSteadyPerLayerAllocs,
    invDisjointSsmHeadShards,
    invSinglePassKvBlockDecodePerChunk,
    invTileScratchBoundedByTpb,
    invSplitKvPartitionExactCover,
    invSplitKvLseMergeExact,
  }
}

module beyond_transformer_tiled_attention_and_smp_decode_positive {
  import beyond_transformer_tiled_attention_and_smp_decode_base.*
  export beyond_transformer_tiled_attention_and_smp_decode_base.*

  action step = baseStep

  run runTiledAttentionAndSmpM1Lifecycle =
    init
      .then(init)
      .then(stepTiledOnlineCausalPrefill)
      .then(stepSplitKvDecodeAndLseMerge)
      .then(stepUnifiedSmpM1Decode)
      .then(stepHoistedParallelHeadSsmScan)
}

module neg_materialized_per_query_kv_reads {
  import beyond_transformer_tiled_attention_and_smp_decode_base.*

  action stepTiledOnlineCausalPrefill__mut: bool = all {
    (attnStage == 0),
    attnStage' = 1,
    kvReadMultiplier' = 32,
    tileScratchOvershoot' = 0,
    decodeStage' = decodeStage, m1SmpExileCount' = m1SmpExileCount, steadyPerLayerAllocs' = steadyPerLayerAllocs, ssmHeadShardCollisions' = ssmHeadShardCollisions, splitKvGapOrOverlap' = splitKvGapOrOverlap, lseUnrescaledErrors' = lseUnrescaledErrors,
  }

  action step = any {
    stepUnifiedSmpM1Decode,
    stepHoistedParallelHeadSsmScan,
    stepTiledOnlineCausalPrefill__mut,
    stepSplitKvDecodeAndLseMerge,
  }

  run runTiledAttentionAndSmpM1Lifecycle =
    init
      .then(init)
      .then(stepTiledOnlineCausalPrefill)
      .then(stepSplitKvDecodeAndLseMerge)
      .then(stepUnifiedSmpM1Decode)
      .then(stepHoistedParallelHeadSsmScan)
}

module neg_oversized_full_slab_scratch {
  import beyond_transformer_tiled_attention_and_smp_decode_base.*

  action stepTiledOnlineCausalPrefill__mut: bool = all {
    (attnStage == 0),
    attnStage' = 1,
    kvReadMultiplier' = 1,
    tileScratchOvershoot' = 4096,
    decodeStage' = decodeStage, m1SmpExileCount' = m1SmpExileCount, steadyPerLayerAllocs' = steadyPerLayerAllocs, ssmHeadShardCollisions' = ssmHeadShardCollisions, splitKvGapOrOverlap' = splitKvGapOrOverlap, lseUnrescaledErrors' = lseUnrescaledErrors,
  }

  action step = any {
    stepUnifiedSmpM1Decode,
    stepHoistedParallelHeadSsmScan,
    stepTiledOnlineCausalPrefill__mut,
    stepSplitKvDecodeAndLseMerge,
  }

  run runTiledAttentionAndSmpM1Lifecycle =
    init
      .then(init)
      .then(stepTiledOnlineCausalPrefill)
      .then(stepSplitKvDecodeAndLseMerge)
      .then(stepUnifiedSmpM1Decode)
      .then(stepHoistedParallelHeadSsmScan)
}

module neg_split_kv_shard_gap {
  import beyond_transformer_tiled_attention_and_smp_decode_base.*

  action stepSplitKvDecodeAndLseMerge__mut: bool = all {
    (attnStage == 1),
    attnStage' = 2,
    splitKvGapOrOverlap' = 1,
    lseUnrescaledErrors' = 0,
    decodeStage' = decodeStage, m1SmpExileCount' = m1SmpExileCount, steadyPerLayerAllocs' = steadyPerLayerAllocs, ssmHeadShardCollisions' = ssmHeadShardCollisions, kvReadMultiplier' = kvReadMultiplier, tileScratchOvershoot' = tileScratchOvershoot,
  }

  action step = any {
    stepUnifiedSmpM1Decode,
    stepHoistedParallelHeadSsmScan,
    stepTiledOnlineCausalPrefill,
    stepSplitKvDecodeAndLseMerge__mut,
  }

  run runTiledAttentionAndSmpM1Lifecycle =
    init
      .then(init)
      .then(stepTiledOnlineCausalPrefill)
      .then(stepSplitKvDecodeAndLseMerge)
      .then(stepUnifiedSmpM1Decode)
      .then(stepHoistedParallelHeadSsmScan)
}

module neg_unrescaled_split_kv_merge {
  import beyond_transformer_tiled_attention_and_smp_decode_base.*

  action stepSplitKvDecodeAndLseMerge__mut: bool = all {
    (attnStage == 1),
    attnStage' = 2,
    splitKvGapOrOverlap' = 0,
    lseUnrescaledErrors' = 1,
    decodeStage' = decodeStage, m1SmpExileCount' = m1SmpExileCount, steadyPerLayerAllocs' = steadyPerLayerAllocs, ssmHeadShardCollisions' = ssmHeadShardCollisions, kvReadMultiplier' = kvReadMultiplier, tileScratchOvershoot' = tileScratchOvershoot,
  }

  action step = any {
    stepUnifiedSmpM1Decode,
    stepHoistedParallelHeadSsmScan,
    stepTiledOnlineCausalPrefill,
    stepSplitKvDecodeAndLseMerge__mut,
  }

  run runTiledAttentionAndSmpM1Lifecycle =
    init
      .then(init)
      .then(stepTiledOnlineCausalPrefill)
      .then(stepSplitKvDecodeAndLseMerge)
      .then(stepUnifiedSmpM1Decode)
      .then(stepHoistedParallelHeadSsmScan)
}

module neg_exile_m1_decode_to_single_core {
  import beyond_transformer_tiled_attention_and_smp_decode_base.*

  action stepUnifiedSmpM1Decode__mut: bool = all {
    (decodeStage == 0),
    decodeStage' = 1,
    m1SmpExileCount' = 1,
    steadyPerLayerAllocs' = 0,
    ssmHeadShardCollisions' = ssmHeadShardCollisions, attnStage' = attnStage, kvReadMultiplier' = kvReadMultiplier, tileScratchOvershoot' = tileScratchOvershoot, splitKvGapOrOverlap' = splitKvGapOrOverlap, lseUnrescaledErrors' = lseUnrescaledErrors,
  }

  action step = any {
    stepUnifiedSmpM1Decode__mut,
    stepHoistedParallelHeadSsmScan,
    stepTiledOnlineCausalPrefill,
    stepSplitKvDecodeAndLseMerge,
  }

  run runTiledAttentionAndSmpM1Lifecycle =
    init
      .then(init)
      .then(stepTiledOnlineCausalPrefill)
      .then(stepSplitKvDecodeAndLseMerge)
      .then(stepUnifiedSmpM1Decode)
      .then(stepHoistedParallelHeadSsmScan)
}

module neg_per_layer_ssm_heap_churn {
  import beyond_transformer_tiled_attention_and_smp_decode_base.*

  action stepHoistedParallelHeadSsmScan__mut: bool = all {
    (decodeStage == 1),
    decodeStage' = 2,
    steadyPerLayerAllocs' = 160,
    ssmHeadShardCollisions' = 0,
    m1SmpExileCount' = m1SmpExileCount, attnStage' = attnStage, kvReadMultiplier' = kvReadMultiplier, tileScratchOvershoot' = tileScratchOvershoot, splitKvGapOrOverlap' = splitKvGapOrOverlap, lseUnrescaledErrors' = lseUnrescaledErrors,
  }

  action step = any {
    stepUnifiedSmpM1Decode,
    stepHoistedParallelHeadSsmScan__mut,
    stepTiledOnlineCausalPrefill,
    stepSplitKvDecodeAndLseMerge,
  }

  run runTiledAttentionAndSmpM1Lifecycle =
    init
      .then(init)
      .then(stepTiledOnlineCausalPrefill)
      .then(stepSplitKvDecodeAndLseMerge)
      .then(stepUnifiedSmpM1Decode)
      .then(stepHoistedParallelHeadSsmScan)
}
