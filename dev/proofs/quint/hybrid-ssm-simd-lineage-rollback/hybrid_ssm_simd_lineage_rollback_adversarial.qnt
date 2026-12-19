// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutation suite for `hybrid_ssm_simd_lineage_rollback`:
// 7 negative-control mutants reproducing falsified designs and defects,
// proving invAll rejects every single one.

module hybrid_ssm_simd_lineage_rollback_adversarial {
  import hybrid_ssm_simd_lineage_rollback.* from "./hybrid_ssm_simd_lineage_rollback"

  // Mutant 1: Capturing SRFI-226 ckpt-step==0 AFTER pos=plen-1 causes Clause-1
  //           'keep rollback to double-apply pvec[plen-1] (count == 2).
  action mutant1PostTailDoubleApply = all {
    srfiCkptCapturedPreTail' = false,
    srfiTailAppliedCount' = 2,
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

  // Mutant 2: Naive horizontal SIMD reduction along d_k breaks 0-ULP scalar equivalence.
  action mutant2HorizontalSimdDrift = all {
    srfiCkptCapturedPreTail' = srfiCkptCapturedPreTail,
    srfiTailAppliedCount' = srfiTailAppliedCount,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = srfiLiveSeqSlabs,
    simdWidth' = 8,
    simdMatchesScalar' = false,
    parallelHeadRace' = false,
    lineageLayerOff' = lineageLayerOff,
    ssmLayerEndOff' = ssmLayerEndOff,
    lineageOffsetExact' = lineageOffsetExact,
    lineageHomogeneous' = lineageHomogeneous,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = false,
    scratchCapBytes' = scratchCapBytes,
    scratchReallocs' = scratchReallocs,
    drained' = false,
  }

  // Mutant 3: Parallelizing across dependent rows of the same causal chain causes data race.
  action mutant3ParallelCausalChainRace = all {
    srfiCkptCapturedPreTail' = srfiCkptCapturedPreTail,
    srfiTailAppliedCount' = srfiTailAppliedCount,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = srfiLiveSeqSlabs,
    simdWidth' = 4,
    simdMatchesScalar' = true,
    parallelHeadRace' = true,
    lineageLayerOff' = lineageLayerOff,
    ssmLayerEndOff' = ssmLayerEndOff,
    lineageOffsetExact' = lineageOffsetExact,
    lineageHomogeneous' = lineageHomogeneous,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = false,
    scratchCapBytes' = scratchCapBytes,
    scratchReallocs' = scratchReallocs,
    drained' = false,
  }

  // Mutant 4: Dispatching Lineage-GQA on Hybrid SSM with hardcoded slab offset 0
  //           reads Layer 0's SSM state bytes (< ssmLayerEndOff) as GQA KV!
  action mutant4LineageZeroOffsetReadsSsm = all {
    srfiCkptCapturedPreTail' = srfiCkptCapturedPreTail,
    srfiTailAppliedCount' = srfiTailAppliedCount,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = srfiLiveSeqSlabs,
    simdWidth' = simdWidth,
    simdMatchesScalar' = simdMatchesScalar,
    parallelHeadRace' = false,
    lineageLayerOff' = 0,
    ssmLayerEndOff' = 4096,
    lineageOffsetExact' = false,
    lineageHomogeneous' = true,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = true,
    scratchCapBytes' = 0,
    scratchReallocs' = 0,
    drained' = false,
  }

  // Mutant 5: Mixing distinct lineages in one Lineage-GQA threadgroup aliases private KV.
  action mutant5MixedLineageAliasing = all {
    srfiCkptCapturedPreTail' = srfiCkptCapturedPreTail,
    srfiTailAppliedCount' = srfiTailAppliedCount,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = srfiLiveSeqSlabs,
    simdWidth' = simdWidth,
    simdMatchesScalar' = simdMatchesScalar,
    parallelHeadRace' = false,
    lineageLayerOff' = 4096,
    ssmLayerEndOff' = 4096,
    lineageOffsetExact' = true,
    lineageHomogeneous' = false,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = true,
    scratchCapBytes' = 0,
    scratchReallocs' = 0,
    drained' = false,
  }

  // Mutant 6: Eager CPU Hybrid SSM scratch allocation leaks host RAM on Metal/CUDA.
  action mutant6EagerCpuScratchOnGpu = all {
    srfiCkptCapturedPreTail' = srfiCkptCapturedPreTail,
    srfiTailAppliedCount' = srfiTailAppliedCount,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = srfiLiveSeqSlabs,
    simdWidth' = simdWidth,
    simdMatchesScalar' = simdMatchesScalar,
    parallelHeadRace' = false,
    lineageLayerOff' = 4096,
    ssmLayerEndOff' = 4096,
    lineageOffsetExact' = true,
    lineageHomogeneous' = true,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = true,
    scratchCapBytes' = 65536,
    scratchReallocs' = 1,
    drained' = false,
  }

  // Mutant 7: Forgetting to free ckpt-seq slabs or lazy CPU scratch on drain.
  action mutant7DrainLeak = all {
    srfiCkptCapturedPreTail' = true,
    srfiTailAppliedCount' = 0,
    srfiRollbacks' = srfiRollbacks,
    srfiLiveSeqSlabs' = 1,
    simdWidth' = simdWidth,
    simdMatchesScalar' = true,
    parallelHeadRace' = false,
    lineageLayerOff' = 4096,
    ssmLayerEndOff' = 4096,
    lineageOffsetExact' = true,
    lineageHomogeneous' = true,
    lineageSlabsSaved' = lineageSlabsSaved,
    isGpuBackend' = false,
    scratchCapBytes' = 16384,
    scratchReallocs' = 1,
    drained' = true,
  }

  run positiveFullLifecycleTest =
    init
      .then(srfiCapturePreTailAndRunFirstStep)
      .then(srfiRollbackKeepAndRetry)
      .then(srfiRollbackKeepAndRetry)
      .then(cpuSimdExecWave(4, 16384))
      .then(cpuSimdExecWave(8, 16384))
      .then(drainAndDestroy)
      .then(metalLineageGqaWave(4, 32))
      .then(metalLineageGqaWave(8, 64))
      .then(drainAndDestroy)
      .expect(invAll and srfiRollbacks == 2 and lineageSlabsSaved == 544 and scratchCapBytes == 0)

  run positiveZeroChurnScratchReuseTest =
    init
      .then(cpuSimdExecWave(4, 16384))
      .then(cpuSimdExecWave(4, 16384))
      .then(cpuSimdExecWave(4, 8192))
      .expect(invAll and scratchReallocs == 1 and scratchCapBytes == 16384)

  run mutant1PostTailDoubleApplyCaughtTest =
    init
      .then(srfiCapturePreTailAndRunFirstStep)
      .then(mutant1PostTailDoubleApply)
      .expect(not(invContinuationPreTailExact) and not(invAll))

  run mutant2HorizontalSimdDriftCaughtTest =
    init
      .then(mutant2HorizontalSimdDrift)
      .expect(not(invSimdLaneOrderMatchesScalar) and not(invAll))

  run mutant3ParallelCausalChainRaceCaughtTest =
    init
      .then(mutant3ParallelCausalChainRace)
      .expect(not(invParallelHeadDisjointNoRace) and not(invAll))

  run mutant4LineageZeroOffsetCaughtTest =
    init
      .then(mutant4LineageZeroOffsetReadsSsm)
      .expect(not(invLineageLayerOffsetExact) and not(invAll))

  run mutant5MixedLineageAliasingCaughtTest =
    init
      .then(mutant5MixedLineageAliasing)
      .expect(not(invLineageSharedBlocksHomogeneous) and not(invAll))

  run mutant6EagerCpuScratchOnGpuCaughtTest =
    init
      .then(mutant6EagerCpuScratchOnGpu)
      .expect(not(invLazyScratchZeroOnGpu) and not(invAll))

  run mutant7DrainLeakCaughtTest =
    init
      .then(mutant7DrainLeak)
      .expect(not(invZeroLeakOnDrain) and not(invAll))
}
