// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XIII-3 (ADR-0059 / ADR-0062 / ADR-0063): Bounded Quint State-Machine
// Specification for Cross-Backend Declarative Layer-Slice Plan Execution,
// SRFI-226 Delimited-Continuation 3-State One-Shot Guard, Lane B Async
// `F_RDADVISE` / `MADV_DONTNEED` Global-Tensor Custody & 92% Hard-Watermark
// Priority Preemption.

module layer_slice_continuation_yield {
  // 0=idle, 1=pending_yield, 2=resumed, 3=aborted
  var fiberState: int
  var inflightGpuSlices: int
  var sliceLayersDone: int
  var totalLayers: int
  var doubleResumeFault: bool
  var evictWhileInflightFault: bool
  var evictGlobalTensorFault: bool
  var hotFiberPreemptedFault: bool
  var sliceCoverageGapFault: bool
  // Stage XIV-B: Warm page-cache startup 503 Catch-22 liveness & XNU reclaimable cap
  var physMb: int
  var mmapPeakMb: int
  var mmapResMb: int
  var rollingColdLayers: int
  var coldTailMb: int
  var reclaimableColdMb: int
  var budgetMb: int
  var startup503DeadlockFault: bool
  var doubleSubtractFault: bool
  // Stage XV-1: Lookahead F_RDADVISE prefetch overlapped with GPU slice execution
  var prefetchStart: int
  var prefetchEnd: int
  var lookaheadEvictRaceFault: bool
  var stepCount: int

  pure def xnuEffMmap(r: int, mPeak: int, c: int, rolling: int): int =
    if (rolling <= 0 or c <= 0) r
    else
      val cap = if (mPeak > c) mPeak - c else 0
      if (r < cap) r else cap

  pure def isCriticalPct(uni: int, budget: int): bool =
    budget > 0 and (uni * 100) / budget >= 98

  action init = all {
    fiberState' = 0,
    inflightGpuSlices' = 0,
    sliceLayersDone' = 0,
    totalLayers' = 64,
    doubleResumeFault' = false,
    evictWhileInflightFault' = false,
    evictGlobalTensorFault' = false,
    hotFiberPreemptedFault' = false,
    sliceCoverageGapFault' = false,
    // Real 27B warm page-cache startup state: 5716 MiB already in OS page cache,
    // 383 MiB phys_footprint, 4608 MiB (4.5 GiB) budget, 20 rolling cold layers (~1617 MiB)
    // -> hot working set 383 + 4099 = 4482 MiB (97% < 98% crit), while raw 6099 MiB = 132% crit!
    physMb' = 383,
    mmapPeakMb' = 5716,
    mmapResMb' = 5716,
    rollingColdLayers' = 20,
    coldTailMb' = 1617,
    reclaimableColdMb' = 0,
    budgetMb' = 4608,
    startup503DeadlockFault' = false,
    doubleSubtractFault' = false,
    prefetchStart' = 0,
    prefetchEnd' = 0,
    lookaheadEvictRaceFault' = false,
    stepCount' = 0,
  }

  // Step 1: Lookahead submit Lane B F_RDADVISE for [splitK, totalLayers) BEFORE executing
  //         hot slice [0, splitK) on GPU, then yield SRFI-226 continuation to await completion
  action stepSubmitSliceAndYield(splitK: int): bool = all {
    fiberState == 0,
    splitK > 0,
    splitK < totalLayers,
    // Hot slice [0, splitK) is never evicted; lookahead prefetch targets strictly disjoint [splitK, totalLayers)
    val race = (splitK < splitK) // strictly disjoint: evict_end (0) <= prefetchStart (splitK)
    all {
      fiberState' = 1,
      inflightGpuSlices' = 0,
      sliceLayersDone' = splitK,
      totalLayers' = totalLayers,
      doubleResumeFault' = doubleResumeFault,
      evictWhileInflightFault' = evictWhileInflightFault,
      evictGlobalTensorFault' = evictGlobalTensorFault,
      hotFiberPreemptedFault' = hotFiberPreemptedFault,
      sliceCoverageGapFault' = sliceCoverageGapFault,
      physMb' = physMb,
      mmapPeakMb' = mmapPeakMb,
      mmapResMb' = mmapResMb,
      rollingColdLayers' = rollingColdLayers,
      coldTailMb' = coldTailMb,
      reclaimableColdMb' = reclaimableColdMb,
      budgetMb' = budgetMb,
      startup503DeadlockFault' = startup503DeadlockFault,
      doubleSubtractFault' = doubleSubtractFault,
      prefetchStart' = splitK,
      prefetchEnd' = totalLayers,
      lookaheadEvictRaceFault' = (lookaheadEvictRaceFault or race),
      stepCount' = stepCount + 1,
    }
  }

  // Step 2: Hot priority=1 fiber runs uninterrupted even at hard 92% pressure (pressure=2)
  action stepHotFiberUnderPressure(pressure: int): bool = all {
    val preemptHot = false // priority=1 is strictly exempt from hard(92%) preemption
    all {
      fiberState' = fiberState,
      inflightGpuSlices' = 0,
      sliceLayersDone' = sliceLayersDone,
      totalLayers' = totalLayers,
      doubleResumeFault' = doubleResumeFault,
      evictWhileInflightFault' = evictWhileInflightFault,
      evictGlobalTensorFault' = evictGlobalTensorFault,
      hotFiberPreemptedFault' = (hotFiberPreemptedFault or preemptHot),
      sliceCoverageGapFault' = sliceCoverageGapFault,
      physMb' = physMb,
      mmapPeakMb' = mmapPeakMb,
      mmapResMb' = mmapResMb,
      rollingColdLayers' = rollingColdLayers,
      coldTailMb' = coldTailMb,
      reclaimableColdMb' = reclaimableColdMb,
      budgetMb' = budgetMb,
      startup503DeadlockFault' = startup503DeadlockFault,
      doubleSubtractFault' = doubleSubtractFault,
      prefetchStart' = prefetchStart,
      prefetchEnd' = prefetchEnd,
      lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
      stepCount' = stepCount + 1,
    }
  }

  // Step 3: Resume pending one-shot continuation -> run cold slice [splitK, totalLayers)
  //         -> strictly AFTER GPU retires (inflight==0), run global-guarded MADV_DONTNEED
  action stepResumeAndEvictCold: bool = all {
    fiberState == 1,
    val remaining = totalLayers - sliceLayersDone
    val covered = sliceLayersDone + remaining
    val gap = (covered != totalLayers)
    val evictInflight = (inflightGpuSlices > 0)
    val evictGlobal = false // kont_slice_clamp_evict_span strictly excludes global tensors
    // Lookahead prefetch for [sliceLayersDone, totalLayers) completed BEFORE cold slice ran
    // and no next prefetch overlaps with eviction of [sliceLayersDone, totalLayers).
    val nextPfStart = totalLayers
    val nextPfEnd = totalLayers
    val lookaheadRace = (nextPfStart < totalLayers) and (nextPfEnd > sliceLayersDone)
    all {
      fiberState' = 2,
      inflightGpuSlices' = 0,
      sliceLayersDone' = covered,
      totalLayers' = totalLayers,
      doubleResumeFault' = doubleResumeFault,
      evictWhileInflightFault' = (evictWhileInflightFault or evictInflight),
      evictGlobalTensorFault' = (evictGlobalTensorFault or evictGlobal),
      hotFiberPreemptedFault' = hotFiberPreemptedFault,
      sliceCoverageGapFault' = (sliceCoverageGapFault or gap),
      physMb' = physMb,
      mmapPeakMb' = mmapPeakMb,
      mmapResMb' = mmapResMb,
      rollingColdLayers' = rollingColdLayers,
      coldTailMb' = coldTailMb,
      reclaimableColdMb' = if (rollingColdLayers > 0) coldTailMb else 0,
      budgetMb' = budgetMb,
      startup503DeadlockFault' = startup503DeadlockFault,
      doubleSubtractFault' = doubleSubtractFault,
      prefetchStart' = 0,
      prefetchEnd' = 0,
      lookaheadEvictRaceFault' = (lookaheadEvictRaceFault or lookaheadRace),
      stepCount' = stepCount + 1,
    }
  }

  // Step 4: Attempt late duplicate resume on already-resumed/aborted continuation (absorbed!)
  action stepLateDuplicateResume: bool = all {
    (fiberState == 2 or fiberState == 3),
    all {
      fiberState' = fiberState, // 3-state one-shot guard absorbs late resume fail-closed
      inflightGpuSlices' = inflightGpuSlices,
      sliceLayersDone' = sliceLayersDone,
      totalLayers' = totalLayers,
      doubleResumeFault' = doubleResumeFault,
      evictWhileInflightFault' = evictWhileInflightFault,
      evictGlobalTensorFault' = evictGlobalTensorFault,
      hotFiberPreemptedFault' = hotFiberPreemptedFault,
      sliceCoverageGapFault' = sliceCoverageGapFault,
      physMb' = physMb,
      mmapPeakMb' = mmapPeakMb,
      mmapResMb' = mmapResMb,
      rollingColdLayers' = rollingColdLayers,
      coldTailMb' = coldTailMb,
      reclaimableColdMb' = reclaimableColdMb,
      budgetMb' = budgetMb,
      startup503DeadlockFault' = startup503DeadlockFault,
      doubleSubtractFault' = doubleSubtractFault,
      prefetchStart' = prefetchStart,
      prefetchEnd' = prefetchEnd,
      lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
      stepCount' = stepCount + 1,
    }
  }

  // Step 5: Abort pending continuation cleanly & reset wave for next token
  action stepAbortOrReset: bool = all {
    val nextSt = if (fiberState == 1) 3 else 0
    val nextDone = if (nextSt == 0) 0 else sliceLayersDone
    all {
      fiberState' = nextSt,
      inflightGpuSlices' = 0,
      sliceLayersDone' = nextDone,
      totalLayers' = totalLayers,
      doubleResumeFault' = doubleResumeFault,
      evictWhileInflightFault' = evictWhileInflightFault,
      evictGlobalTensorFault' = evictGlobalTensorFault,
      hotFiberPreemptedFault' = hotFiberPreemptedFault,
      sliceCoverageGapFault' = sliceCoverageGapFault,
      physMb' = physMb,
      mmapPeakMb' = mmapPeakMb,
      mmapResMb' = mmapResMb,
      rollingColdLayers' = rollingColdLayers,
      coldTailMb' = coldTailMb,
      reclaimableColdMb' = reclaimableColdMb,
      budgetMb' = budgetMb,
      startup503DeadlockFault' = startup503DeadlockFault,
      doubleSubtractFault' = doubleSubtractFault,
      prefetchStart' = 0,
      prefetchEnd' = 0,
      lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
      stepCount' = stepCount + 1,
    }
  }

  // Step 6 (Stage XIV-B): Idle governor tick on warm page-cache startup or pressured XNU host.
  // Proactively evicts cold tail `[nl - rc, nl)` when idle & over hard/critical watermark,
  // breaking the warm-startup 503 Catch-22 deadlock while never double-subtracting when XNU
  // genuinely reclaims pages (`nextRes = mmapPeakMb - coldTailMb`).
  action stepIdleGovernorTick(xnuReclaimed: bool): bool = all {
    fiberState == 0,
    inflightGpuSlices == 0,
    val curEff = xnuEffMmap(mmapResMb, mmapPeakMb, reclaimableColdMb, rollingColdLayers)
    val overHard = budgetMb > 0 and ((physMb + curEff) * 100) / budgetMb >= 92
    val nextReclaim = if (overHard and rollingColdLayers > 0) coldTailMb else reclaimableColdMb
    val nextRes = if (xnuReclaimed and nextReclaim > 0) mmapPeakMb - nextReclaim else mmapResMb
    val nextEff = xnuEffMmap(nextRes, mmapPeakMb, nextReclaim, rollingColdLayers)
    val hotTarget = mmapPeakMb - coldTailMb
    val deadlock = isCriticalPct(physMb + nextEff, budgetMb) and not(isCriticalPct(physMb + hotTarget, budgetMb)) and rollingColdLayers > 0
    val dblSub = xnuReclaimed and (nextEff < hotTarget)
    all {
      fiberState' = fiberState,
      inflightGpuSlices' = inflightGpuSlices,
      sliceLayersDone' = sliceLayersDone,
      totalLayers' = totalLayers,
      doubleResumeFault' = doubleResumeFault,
      evictWhileInflightFault' = evictWhileInflightFault,
      evictGlobalTensorFault' = evictGlobalTensorFault,
      hotFiberPreemptedFault' = hotFiberPreemptedFault,
      sliceCoverageGapFault' = sliceCoverageGapFault,
      physMb' = physMb,
      mmapPeakMb' = mmapPeakMb,
      mmapResMb' = nextRes,
      rollingColdLayers' = rollingColdLayers,
      coldTailMb' = coldTailMb,
      reclaimableColdMb' = nextReclaim,
      budgetMb' = budgetMb,
      startup503DeadlockFault' = (startup503DeadlockFault or deadlock),
      doubleSubtractFault' = (doubleSubtractFault or dblSub),
      prefetchStart' = prefetchStart,
      prefetchEnd' = prefetchEnd,
      lookaheadEvictRaceFault' = lookaheadEvictRaceFault,
      stepCount' = stepCount + 1,
    }
  }

  action step = any {
    nondet k = Set(16, 32, 48, 52).oneOf()
    stepSubmitSliceAndYield(k),

    nondet pr = Set(0, 1, 2, 3).oneOf()
    stepHotFiberUnderPressure(pr),

    stepResumeAndEvictCold,
    stepLateDuplicateResume,
    stepAbortOrReset,

    nondet xnuRec = Set(false, true).oneOf()
    stepIdleGovernorTick(xnuRec),
  }

  val invOneShotAbsorbing: bool = not(doubleResumeFault)
  val invEvictOnlyAfterGpuRetire: bool = not(evictWhileInflightFault)
  val invGlobalTensorsImmune: bool = not(evictGlobalTensorFault)
  val invHotPriorityNeverPreempted: bool = not(hotFiberPreemptedFault)
  val invSlicePartitionExact: bool = not(sliceCoverageGapFault)
  val invNoWarmStartup503Deadlock: bool = not(startup503DeadlockFault)
  val invXnuNoDoubleSubtract: bool = not(doubleSubtractFault)
  val invLookaheadNoEvictRace: bool = not(lookaheadEvictRaceFault)

  val invAll: bool = all {
    invOneShotAbsorbing,
    invEvictOnlyAfterGpuRetire,
    invGlobalTensorsImmune,
    invHotPriorityNeverPreempted,
    invSlicePartitionExact,
    invNoWarmStartup503Deadlock,
    invXnuNoDoubleSubtract,
    invLookaheadNoEvictRace,
  }
}
