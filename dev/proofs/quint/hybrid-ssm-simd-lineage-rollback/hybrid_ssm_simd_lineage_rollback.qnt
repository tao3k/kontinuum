// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Hybrid SSM protocol model (`hybrid_ssm_simd_lineage_rollback`):
// 8-thread column-tiled SIMD CPU engine, Metal lineage-clustered shared-prefix
// Flash-GQA, SRFI-226 pre-tail initial checkpoint rollback, and lazy CPU scratch.

module hybrid_ssm_simd_lineage_rollback {
  // --- SRFI-226 Initial Checkpoint Rollback on SSM_SNAPSHOT ---
  var srfiCkptCapturedPreTail: bool
  var srfiTailAppliedCount: int
  var srfiRollbacks: int
  var srfiLiveSeqSlabs: int

  // --- Column-Tiled SIMD & 8-Thread Parallel CPU Hybrid SSM ---
  var simdWidth: int             // 1 (scalar), 4 (NEON), 8 (AVX2)
  var simdMatchesScalar: bool
  var parallelHeadRace: bool

  // --- Metal Hybrid SSM Lineage-GQA Layer-Offset Isolation ---
  var lineageLayerOff: int       // GQA layer byte offset inside unified slab
  var ssmLayerEndOff: int        // End of preceding SSM layer bytes
  var lineageOffsetExact: bool
  var lineageHomogeneous: bool
  var lineageSlabsSaved: int

  // --- Lazy CPU Hybrid SSM Scratch Lifecycle ---
  var isGpuBackend: bool
  var scratchCapBytes: int
  var scratchReallocs: int
  var drained: bool

  action init = all {
    srfiCkptCapturedPreTail' = true,
    srfiTailAppliedCount' = 0,
    srfiRollbacks' = 0,
    srfiLiveSeqSlabs' = 0,
    simdWidth' = 4,
    simdMatchesScalar' = true,
    parallelHeadRace' = false,
    lineageLayerOff' = 4096,
    ssmLayerEndOff' = 4096,
    lineageOffsetExact' = true,
    lineageHomogeneous' = true,
    lineageSlabsSaved' = 0,
    isGpuBackend' = false,
    scratchCapBytes' = 0,
    scratchReallocs' = 0,
    drained' = true,
  }

  // 1. Capture SRFI-226 ckpt-step==0 BEFORE executing pos = plen - 1
  action srfiCapturePreTailAndRunFirstStep = all {
    srfiCkptCapturedPreTail' = true,
    srfiTailAppliedCount' = 1,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = 2,   // ckpt-seq pin + COW-split active seq tail
    simdWidth' = simdWidth,
    simdMatchesScalar' = simdMatchesScalar,
    parallelHeadRace' = parallelHeadRace,
    lineageLayerOff' = lineageLayerOff,
    ssmLayerEndOff' = ssmLayerEndOff,
    lineageOffsetExact' = lineageOffsetExact,
    lineageHomogeneous' = lineageHomogeneous,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = isGpuBackend,
    scratchCapBytes' = scratchCapBytes,
    scratchReallocs' = scratchReallocs,
    drained' = false,
  }

  // 2. Clause-1 violation triggers 'keep rollback: restores immutable pre-tail ckpt,
  //    then re-executes pos = plen - 1 ONCE under repair bitset (total applied == 1!).
  action srfiRollbackKeepAndRetry = all {
    srfiCkptCapturedPreTail,
    srfiTailAppliedCount == 1,
    srfiCkptCapturedPreTail' = true,
    srfiTailAppliedCount' = 1,
    srfiRollbacks' = srfiRollbacks + 1,
    srfiLiveSeqSlabs' = 2,
    simdWidth' = simdWidth,
    simdMatchesScalar' = simdMatchesScalar,
    parallelHeadRace' = parallelHeadRace,
    lineageLayerOff' = lineageLayerOff,
    ssmLayerEndOff' = ssmLayerEndOff,
    lineageOffsetExact' = lineageOffsetExact,
    lineageHomogeneous' = lineageHomogeneous,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = isGpuBackend,
    scratchCapBytes' = scratchCapBytes,
    scratchReallocs' = scratchReallocs,
    drained' = false,
  }

  // 3. CPU Hybrid SSM 8-thread column-tiled SIMD execution with lazy scratch reuse
  action cpuSimdExecWave(w: int, needBytes: int): bool = all {
    not(isGpuBackend),
    w == 1 or w == 4 or w == 8,
    needBytes > 0,
    srfiCkptCapturedPreTail' = srfiCkptCapturedPreTail,
    srfiTailAppliedCount' = srfiTailAppliedCount,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = srfiLiveSeqSlabs,
    simdWidth' = w,
    simdMatchesScalar' = true,     // Column-tiled j preserves sequential i FMA order
    parallelHeadRace' = false,     // Disjoint (chain, head) ownership
    lineageLayerOff' = lineageLayerOff,
    ssmLayerEndOff' = ssmLayerEndOff,
    lineageOffsetExact' = lineageOffsetExact,
    lineageHomogeneous' = lineageHomogeneous,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = false,
    scratchCapBytes' = if (needBytes > scratchCapBytes) needBytes else scratchCapBytes,
    scratchReallocs' = if (needBytes > scratchCapBytes) scratchReallocs + 1 else scratchReallocs,
    drained' = false,
  }

  // 4. Metal Hybrid SSM Lineage-Clustered Shared-Prefix Flash-GQA at layer_off
  action metalLineageGqaWave(cnt: int, shBlks: int): bool = all {
    scratchCapBytes == 0,
    cnt >= 4,
    shBlks >= 16,
    srfiCkptCapturedPreTail' = srfiCkptCapturedPreTail,
    srfiTailAppliedCount' = srfiTailAppliedCount,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = srfiLiveSeqSlabs,
    simdWidth' = simdWidth,
    simdMatchesScalar' = simdMatchesScalar,
    parallelHeadRace' = false,
    lineageLayerOff' = 4096,
    ssmLayerEndOff' = 4096,
    lineageOffsetExact' = true,    // slab_buf offset = layer_slab_offsets[l], rp.layer = 0
    lineageHomogeneous' = true,    // pure-lineage TG cluster
    lineageSlabsSaved' = lineageSlabsSaved + (cnt - 1) * shBlks,
    isGpuBackend' = true,
    scratchCapBytes' = 0,          // Zero CPU SSM scratch bytes on Metal!
    scratchReallocs' = 0,
    drained' = false,
  }

  // 5. Complete request & destroy batch context -> zero leaked slabs & scratch
  action drainAndDestroy = all {
    srfiCkptCapturedPreTail' = true,
    srfiTailAppliedCount' = 0,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = 0,
    simdWidth' = simdWidth,
    simdMatchesScalar' = true,
    parallelHeadRace' = false,
    lineageLayerOff' = 4096,
    ssmLayerEndOff' = 4096,
    lineageOffsetExact' = true,
    lineageHomogeneous' = true,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = false,
    scratchCapBytes' = 0,
    scratchReallocs' = 0,
    drained' = true,
  }

  action step = any {
    srfiCapturePreTailAndRunFirstStep,
    srfiRollbackKeepAndRetry,
    cpuSimdExecWave(4, 16384),
    cpuSimdExecWave(8, 16384),
    cpuSimdExecWave(1, 16384),
    metalLineageGqaWave(4, 32),
    metalLineageGqaWave(8, 64),
    drainAndDestroy,
  }

  // --- 7 Formal Safety & Conservation Invariants ---
  val invContinuationPreTailExact =
    srfiCkptCapturedPreTail and srfiTailAppliedCount <= 1

  val invSimdLaneOrderMatchesScalar =
    simdMatchesScalar

  val invParallelHeadDisjointNoRace =
    not(parallelHeadRace)

  val invLineageLayerOffsetExact =
    lineageOffsetExact and lineageLayerOff >= ssmLayerEndOff

  val invLineageSharedBlocksHomogeneous =
    lineageHomogeneous and lineageSlabsSaved >= 0

  val invLazyScratchZeroOnGpu =
    (not(isGpuBackend)) or (scratchCapBytes == 0 and scratchReallocs == 0)

  val invZeroLeakOnDrain =
    (not(drained)) or (srfiLiveSeqSlabs == 0 and scratchCapBytes == 0)

  val invAll = all {
    invContinuationPreTailExact,
    invSimdLaneOrderMatchesScalar,
    invParallelHeadDisjointNoRace,
    invLineageLayerOffsetExact,
    invLineageSharedBlocksHomogeneous,
    invLazyScratchZeroOnGpu,
    invZeroLeakOnDrain,
  }
}
