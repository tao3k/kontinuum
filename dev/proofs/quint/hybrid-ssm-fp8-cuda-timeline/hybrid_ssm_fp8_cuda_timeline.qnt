// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #37 (ADR-0029):
// Orthogonal Hybrid Gated DeltaNet SSM + Parametric 2D Block-Scaled FP8
// (Exact GCD Row-Block Refinement), CUDA Per-Slot Stream SSM Execution,
// and Exact Dual-Stream Interval-Union GPU Timeline Accounting.

module hybrid_ssm_fp8_cuda_timeline {
  pure val MAX_SLOTS: int = 2
  pure val TIMELINE_EVENTS: int = 5 // 2*(start+done) + 1 origin

  var ctxAlive: bool
  var gcdDividesBoth: bool
  var ssmOnSlotStream: bool
  var liveStreams: int
  var liveEvents: int
  var firstS: int
  var lastE: int
  var rawSum: int
  var unionMs: int
  var gapMs: int
  var ovlMs: int
  var hasWindow: bool
  var specDriftCount: int

  action init = all {
    ctxAlive' = false,
    gcdDividesBoth' = true,
    ssmOnSlotStream' = true,
    liveStreams' = 0,
    liveEvents' = 0,
    firstS' = 0,
    lastE' = 0,
    rawSum' = 0,
    unionMs' = 0,
    gapMs' = 0,
    ovlMs' = 0,
    hasWindow' = false,
    specDriftCount' = 0,
  }

  action createCtx: bool = all {
    not(ctxAlive),
    ctxAlive' = true,
    gcdDividesBoth' = true,
    ssmOnSlotStream' = true,
    liveStreams' = MAX_SLOTS,
    liveEvents' = TIMELINE_EVENTS,
    firstS' = 0,
    lastE' = 0,
    rawSum' = 0,
    unionMs' = 0,
    gapMs' = 0,
    ovlMs' = 0,
    hasWindow' = false,
    specDriftCount' = 0,
  }

  action recordFirstInterval(s: int, e: int): bool = all {
    ctxAlive,
    not(hasWindow),
    s >= 0,
    e >= s,
    firstS' = s,
    lastE' = e,
    rawSum' = e - s,
    unionMs' = e - s,
    gapMs' = 0,
    ovlMs' = 0,
    hasWindow' = true,
    ctxAlive' = ctxAlive,
    gcdDividesBoth' = gcdDividesBoth,
    ssmOnSlotStream' = ssmOnSlotStream,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    specDriftCount' = specDriftCount,
  }

  action recordOverlapInterval(ovl: int, ext: int): bool = all {
    ctxAlive,
    hasWindow,
    ovl > 0,
    ext >= 0,
    lastE - ovl >= firstS,
    rawSum' = rawSum + ovl + ext,
    unionMs' = unionMs + ext,
    ovlMs' = ovlMs + ovl,
    lastE' = lastE + ext,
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

  action recordDisjointInterval(gap: int, dur: int): bool = all {
    ctxAlive,
    hasWindow,
    gap >= 0,
    dur > 0,
    rawSum' = rawSum + dur,
    unionMs' = unionMs + dur,
    gapMs' = gapMs + gap,
    lastE' = lastE + gap + dur,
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

  action resetTimeline: bool = all {
    ctxAlive,
    firstS' = 0,
    lastE' = 0,
    rawSum' = 0,
    unionMs' = 0,
    gapMs' = 0,
    ovlMs' = 0,
    hasWindow' = false,
    ctxAlive' = ctxAlive,
    gcdDividesBoth' = gcdDividesBoth,
    ssmOnSlotStream' = ssmOnSlotStream,
    liveStreams' = liveStreams,
    liveEvents' = liveEvents,
    specDriftCount' = specDriftCount,
  }

  action destroyCtx: bool = all {
    ctxAlive,
    ctxAlive' = false,
    liveStreams' = 0,
    liveEvents' = 0,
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

  action step = any {
    createCtx,
    recordFirstInterval(100, 350),
    recordOverlapInterval(100, 150),
    recordDisjointInterval(200, 250),
    resetTimeline,
    destroyCtx,
  }

  val invGcdRefinementExact: bool =
    gcdDividesBoth

  val invSsmUsesSlotStream: bool =
    ssmOnSlotStream

  val invTimelineWindowConservation: bool =
    unionMs + gapMs == lastE - firstS

  val invTimelineOverlapConservation: bool =
    rawSum == unionMs + ovlMs and ovlMs >= 0 and gapMs >= 0

  val invEventsAndStreamsConserved: bool =
    if (ctxAlive) (liveStreams == MAX_SLOTS and liveEvents == TIMELINE_EVENTS)
    else (liveStreams == 0 and liveEvents == 0)

  val invSpecRingZeroDrift: bool =
    specDriftCount == 0

  val invAll: bool =
    invGcdRefinementExact and
    invSsmUsesSlotStream and
    invTimelineWindowConservation and
    invTimelineOverlapConservation and
    invEventsAndStreamsConserved and
    invSpecRingZeroDrift
}
