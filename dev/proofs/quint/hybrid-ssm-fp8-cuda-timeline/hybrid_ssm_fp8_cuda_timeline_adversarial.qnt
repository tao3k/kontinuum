// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #37 (ADR-0029):
// 1 positive control + 6 negative-control mutants proving every invariant catches its fault.

module hybrid_ssm_fp8_cuda_timeline_adversarial {
  import hybrid_ssm_fp8_cuda_timeline.* from "./hybrid_ssm_fp8_cuda_timeline"

  // Mutant A: non-multiple expert rows skip GCD refinement
  action mutantABadGcd: bool = all {
    ctxAlive,
    gcdDividesBoth' = false,
    ctxAlive' = ctxAlive,
    ssmOnSlotStream' = ssmOnSlotStream,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    firstS' = firstS,
    lastE' = lastE,
    rawSum' = rawSum,
    unionMs' = unionMs,
    gapMs' = gapMs,
    ovlMs' = ovlMs,
    hasWindow' = hasWindow,
    specDriftCount' = specDriftCount,
  }

  // Mutant B: SSM CUDA kernel falls back to legacy default stream
  action mutantBSsmDefaultStream: bool = all {
    ctxAlive,
    ssmOnSlotStream' = false,
    ctxAlive' = ctxAlive,
    gcdDividesBoth' = gcdDividesBoth,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    firstS' = firstS,
    lastE' = lastE,
    rawSum' = rawSum,
    unionMs' = unionMs,
    gapMs' = gapMs,
    ovlMs' = ovlMs,
    hasWindow' = hasWindow,
    specDriftCount' = specDriftCount,
  }

  // Mutant C: disjoint interval omits gap accumulation (union + gap != window)
  action mutantCMissingGap: bool = all {
    ctxAlive,
    hasWindow,
    rawSum' = rawSum + 250,
    unionMs' = unionMs + 250,
    gapMs' = gapMs, // BUG: omitted 200us gap
    lastE' = lastE + 450,
    firstS' = firstS,
    ovlMs' = ovlMs,
    hasWindow' = true,
    ctxAlive' = ctxAlive,
    gcdDividesBoth' = gcdDividesBoth,
    ssmOnSlotStream' = ssmOnSlotStream,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    specDriftCount' = specDriftCount,
  }

  // Mutant D: overlapping interval double-counts overlap into union (raw != union + ovl)
  action mutantDDoubleCountOverlap: bool = all {
    ctxAlive,
    hasWindow,
    rawSum' = rawSum + 250,
    unionMs' = unionMs + 250, // BUG: added overlapped 100us into union too
    ovlMs' = ovlMs + 100,
    lastE' = lastE + 150,
    firstS' = firstS,
    gapMs' = gapMs,
    hasWindow' = true,
    ctxAlive' = ctxAlive,
    gcdDividesBoth' = gcdDividesBoth,
    ssmOnSlotStream' = ssmOnSlotStream,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    specDriftCount' = specDriftCount,
  }

  // Mutant E: destroyCtx forgets to destroy timeline_origin event (leaks 1 event)
  action mutantELeakOriginEvent: bool = all {
    ctxAlive,
    ctxAlive' = false,
    liveStreams' = 0,
    liveEvents' = 1, // BUG: leaked origin event
    firstS' = 0,
    lastE' = 0,
    rawSum' = 0,
    unionMs' = 0,
    gapMs' = 0,
    ovlMs' = 0,
    hasWindow' = false,
    gcdDividesBoth' = gcdDividesBoth,
    ssmOnSlotStream' = ssmOnSlotStream,
    specDriftCount' = specDriftCount,
  }

  // Mutant F: block-scaled FP8 speculative ring rollback drifts from serial w=0
  action mutantFSpecRingDrift: bool = all {
    ctxAlive,
    specDriftCount' = 1,
    ctxAlive' = ctxAlive,
    gcdDividesBoth' = gcdDividesBoth,
    ssmOnSlotStream' = ssmOnSlotStream,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    firstS' = firstS,
    lastE' = lastE,
    rawSum' = rawSum,
    unionMs' = unionMs,
    gapMs' = gapMs,
    ovlMs' = ovlMs,
    hasWindow' = hasWindow,
  }

  run positiveControlHybridFp8TimelineTest =
    init
      .then(createCtx)
      .then(recordFirstInterval(100, 350))
      .then(recordOverlapInterval(100, 150))
      .then(recordDisjointInterval(200, 250))
      .then(resetTimeline)
      .then(destroyCtx)
      .expect(invAll)

  run mutantABadGcdCaughtTest =
    init.then(createCtx).then(mutantABadGcd).expect(not(invGcdRefinementExact))

  run mutantBSsmDefaultStreamCaughtTest =
    init.then(createCtx).then(mutantBSsmDefaultStream).expect(not(invSsmUsesSlotStream))

  run mutantCMissingGapCaughtTest =
    init.then(createCtx).then(recordFirstInterval(100, 350)).then(mutantCMissingGap)
      .expect(not(invTimelineWindowConservation))

  run mutantDDoubleCountOverlapCaughtTest =
    init.then(createCtx).then(recordFirstInterval(100, 350)).then(mutantDDoubleCountOverlap)
      .expect(not(invTimelineOverlapConservation))

  run mutantELeakOriginEventCaughtTest =
    init.then(createCtx).then(mutantELeakOriginEvent).expect(not(invEventsAndStreamsConserved))

  run mutantFSpecRingDriftCaughtTest =
    init.then(createCtx).then(mutantFSpecRingDrift).expect(not(invSpecRingZeroDrift))
}
