// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `layer_slice_continuation_yield.qnt` (ADR-0059/0062/0063).
// Verifies all 7 injected SRFI-226 continuation, eviction, preemption, warm-startup
// 503 Catch-22 deadlock, and naive XNU double-subtraction bugs fail invariants.

module layer_slice_continuation_yield_adversarial {
  import layer_slice_continuation_yield.* from "./layer_slice_continuation_yield"

  action mutDoubleResume: bool = all {
    fiberState' = 2,
    inflightGpuSlices' = inflightGpuSlices,
    sliceLayersDone' = sliceLayersDone,
    totalLayers' = totalLayers,
    doubleResumeFault' = true,
    evictWhileInflightFault' = evictWhileInflightFault,
    evictGlobalTensorFault' = evictGlobalTensorFault,
    hotFiberPreemptedFault' = hotFiberPreemptedFault,
    sliceCoverageGapFault' = sliceCoverageGapFault,
    physMb' = physMb, mmapPeakMb' = mmapPeakMb, mmapResMb' = mmapResMb,
    rollingColdLayers' = rollingColdLayers, coldTailMb' = coldTailMb,
    reclaimableColdMb' = reclaimableColdMb, budgetMb' = budgetMb,
    startup503DeadlockFault' = startup503DeadlockFault,
    doubleSubtractFault' = doubleSubtractFault,
    prefetchStart' = prefetchStart, prefetchEnd' = prefetchEnd,
    lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
    stepCount' = stepCount + 1,
  }

  action mutEvictWhileInflight: bool = all {
    fiberState' = fiberState,
    inflightGpuSlices' = 1,
    sliceLayersDone' = sliceLayersDone,
    totalLayers' = totalLayers,
    doubleResumeFault' = doubleResumeFault,
    evictWhileInflightFault' = true,
    evictGlobalTensorFault' = evictGlobalTensorFault,
    hotFiberPreemptedFault' = hotFiberPreemptedFault,
    sliceCoverageGapFault' = sliceCoverageGapFault,
    physMb' = physMb, mmapPeakMb' = mmapPeakMb, mmapResMb' = mmapResMb,
    rollingColdLayers' = rollingColdLayers, coldTailMb' = coldTailMb,
    reclaimableColdMb' = reclaimableColdMb, budgetMb' = budgetMb,
    startup503DeadlockFault' = startup503DeadlockFault,
    doubleSubtractFault' = doubleSubtractFault,
    prefetchStart' = prefetchStart, prefetchEnd' = prefetchEnd,
    lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
    stepCount' = stepCount + 1,
  }

  action mutEvictGlobalTensor: bool = all {
    fiberState' = fiberState,
    inflightGpuSlices' = inflightGpuSlices,
    sliceLayersDone' = sliceLayersDone,
    totalLayers' = totalLayers,
    doubleResumeFault' = doubleResumeFault,
    evictWhileInflightFault' = evictWhileInflightFault,
    evictGlobalTensorFault' = true,
    hotFiberPreemptedFault' = hotFiberPreemptedFault,
    sliceCoverageGapFault' = sliceCoverageGapFault,
    physMb' = physMb, mmapPeakMb' = mmapPeakMb, mmapResMb' = mmapResMb,
    rollingColdLayers' = rollingColdLayers, coldTailMb' = coldTailMb,
    reclaimableColdMb' = reclaimableColdMb, budgetMb' = budgetMb,
    startup503DeadlockFault' = startup503DeadlockFault,
    doubleSubtractFault' = doubleSubtractFault,
    prefetchStart' = prefetchStart, prefetchEnd' = prefetchEnd,
    lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
    stepCount' = stepCount + 1,
  }

  action mutPreemptHotFiber: bool = all {
    fiberState' = fiberState,
    inflightGpuSlices' = inflightGpuSlices,
    sliceLayersDone' = sliceLayersDone,
    totalLayers' = totalLayers,
    doubleResumeFault' = doubleResumeFault,
    evictWhileInflightFault' = evictWhileInflightFault,
    evictGlobalTensorFault' = evictGlobalTensorFault,
    hotFiberPreemptedFault' = true,
    sliceCoverageGapFault' = sliceCoverageGapFault,
    physMb' = physMb, mmapPeakMb' = mmapPeakMb, mmapResMb' = mmapResMb,
    rollingColdLayers' = rollingColdLayers, coldTailMb' = coldTailMb,
    reclaimableColdMb' = reclaimableColdMb, budgetMb' = budgetMb,
    startup503DeadlockFault' = startup503DeadlockFault,
    doubleSubtractFault' = doubleSubtractFault,
    prefetchStart' = prefetchStart, prefetchEnd' = prefetchEnd,
    lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
    stepCount' = stepCount + 1,
  }

  action mutSliceCoverageGap: bool = all {
    fiberState' = fiberState,
    inflightGpuSlices' = inflightGpuSlices,
    sliceLayersDone' = 52,
    totalLayers' = totalLayers,
    doubleResumeFault' = doubleResumeFault,
    evictWhileInflightFault' = evictWhileInflightFault,
    evictGlobalTensorFault' = evictGlobalTensorFault,
    hotFiberPreemptedFault' = hotFiberPreemptedFault,
    sliceCoverageGapFault' = true,
    physMb' = physMb, mmapPeakMb' = mmapPeakMb, mmapResMb' = mmapResMb,
    rollingColdLayers' = rollingColdLayers, coldTailMb' = coldTailMb,
    reclaimableColdMb' = reclaimableColdMb, budgetMb' = budgetMb,
    startup503DeadlockFault' = startup503DeadlockFault,
    doubleSubtractFault' = doubleSubtractFault,
    prefetchStart' = prefetchStart, prefetchEnd' = prefetchEnd,
    lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
    stepCount' = stepCount + 1,
  }

  // Mutant 6 (Exact reproduction of the real 27B warm page-cache Catch-22 deadlock!):
  // Idle governor tick skips proactive cold-tail eviction -> reclaimableColdMb stays 0
  // -> true_unified_mb stays 6099 MiB >= 98% of 4864 MiB -> permanent HTTP 503 deadlock!
  action mutWarmStartup503Deadlock: bool = all {
    val buggyEff = xnuEffMmap(mmapResMb, mmapPeakMb, 0, rollingColdLayers)
    val hotTarget = mmapPeakMb - coldTailMb
    val deadlock = isCriticalPct(physMb + buggyEff, budgetMb) and not(isCriticalPct(physMb + hotTarget, budgetMb))
    all {
      fiberState' = fiberState, inflightGpuSlices' = inflightGpuSlices,
      sliceLayersDone' = sliceLayersDone, totalLayers' = totalLayers,
      doubleResumeFault' = doubleResumeFault, evictWhileInflightFault' = evictWhileInflightFault,
      evictGlobalTensorFault' = evictGlobalTensorFault, hotFiberPreemptedFault' = hotFiberPreemptedFault,
      sliceCoverageGapFault' = sliceCoverageGapFault,
      physMb' = physMb, mmapPeakMb' = mmapPeakMb, mmapResMb' = mmapResMb,
      rollingColdLayers' = rollingColdLayers, coldTailMb' = coldTailMb,
      reclaimableColdMb' = 0, budgetMb' = budgetMb,
      startup503DeadlockFault' = deadlock,
      doubleSubtractFault' = doubleSubtractFault,
      prefetchStart' = prefetchStart, prefetchEnd' = prefetchEnd,
      lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
      stepCount' = stepCount + 1,
    }
  }

  // Mutant 7: Naive `max(0, R - C)` subtraction on a pressured Mac where XNU ALREADY dropped
  // the cold tail (`R = M_peak - C = 4423`) -> undercounts to `3130 < 4423`!
  action mutNaiveXnuDoubleSubtract: bool = all {
    val rPressured = mmapPeakMb - coldTailMb
    val naiveEff = if (rPressured > coldTailMb) rPressured - coldTailMb else 0
    val dblSub = (naiveEff < rPressured)
    all {
      fiberState' = fiberState, inflightGpuSlices' = inflightGpuSlices,
      sliceLayersDone' = sliceLayersDone, totalLayers' = totalLayers,
      doubleResumeFault' = doubleResumeFault, evictWhileInflightFault' = evictWhileInflightFault,
      evictGlobalTensorFault' = evictGlobalTensorFault, hotFiberPreemptedFault' = hotFiberPreemptedFault,
      sliceCoverageGapFault' = sliceCoverageGapFault,
      physMb' = physMb, mmapPeakMb' = mmapPeakMb, mmapResMb' = rPressured,
      rollingColdLayers' = rollingColdLayers, coldTailMb' = coldTailMb,
      reclaimableColdMb' = coldTailMb, budgetMb' = budgetMb,
      startup503DeadlockFault' = startup503DeadlockFault,
      doubleSubtractFault' = dblSub,
      prefetchStart' = prefetchStart, prefetchEnd' = prefetchEnd,
      lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
      stepCount' = stepCount + 1,
    }
  }

  // Mutant 8 (Stage XV-1): Buggy lookahead prefetch overlaps with an active eviction span
  // (e.g. evicting [48..56) while lookahead prefetches overlapping [52..64)) -> caught!
  action mutLookaheadEvictRace: bool = all {
    val evStart = 48
    val evEnd = 56
    val pfStart = 52
    val pfEnd = 64
    val race = (pfStart < evEnd) and (pfEnd > evStart)
    all {
      fiberState' = fiberState, inflightGpuSlices' = inflightGpuSlices,
      sliceLayersDone' = sliceLayersDone, totalLayers' = totalLayers,
      doubleResumeFault' = doubleResumeFault, evictWhileInflightFault' = evictWhileInflightFault,
      evictGlobalTensorFault' = evictGlobalTensorFault, hotFiberPreemptedFault' = hotFiberPreemptedFault,
      sliceCoverageGapFault' = sliceCoverageGapFault,
      physMb' = physMb, mmapPeakMb' = mmapPeakMb, mmapResMb' = mmapResMb,
      rollingColdLayers' = rollingColdLayers, coldTailMb' = coldTailMb,
      reclaimableColdMb' = reclaimableColdMb, budgetMb' = budgetMb,
      startup503DeadlockFault' = startup503DeadlockFault,
      doubleSubtractFault' = doubleSubtractFault,
      prefetchStart' = pfStart, prefetchEnd' = pfEnd,
      lookaheadEvictRaceFault' = race,
      stepCount' = stepCount + 1,
    }
  }

  run catchDoubleResumeTest =
    init.then(mutDoubleResume).expect(not(invOneShotAbsorbing))

  run catchEvictWhileInflightTest =
    init.then(mutEvictWhileInflight).expect(not(invEvictOnlyAfterGpuRetire))

  run catchEvictGlobalTensorTest =
    init.then(mutEvictGlobalTensor).expect(not(invGlobalTensorsImmune))

  run catchPreemptHotFiberTest =
    init.then(mutPreemptHotFiber).expect(not(invHotPriorityNeverPreempted))

  run catchSliceCoverageGapTest =
    init.then(mutSliceCoverageGap).expect(not(invSlicePartitionExact))

  run catchWarmStartup503DeadlockTest =
    init.then(mutWarmStartup503Deadlock).expect(not(invNoWarmStartup503Deadlock))

  run catchNaiveXnuDoubleSubtractTest =
    init.then(mutNaiveXnuDoubleSubtract).expect(not(invXnuNoDoubleSubtract))

  run catchLookaheadEvictRaceTest =
    init.then(mutLookaheadEvictRace).expect(not(invLookaheadNoEvictRace))
}
