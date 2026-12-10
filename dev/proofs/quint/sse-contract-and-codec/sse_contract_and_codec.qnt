// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State-Machine Specification for Full-Repo Native Record Contract
// Closure, Zero-Alloc Live OpenAI SSE Wire Ring & Framing, and 128-Byte
// Still-Slab Telemetry Migration.

module wave_a_live_sse_and_telemetry_spec {
  val RING_SLOTS: int = 32
  val RING_SLOT_CAP: int = 8192
  val CACHELINE_BYTES: int = 128
  val MAX_FFI_FLOOR: int = 13

  var ringCursor: int
  var fastDispatches: int
  var overflowFallbacks: int
  var totalWrites: int

  var streamClosed: bool
  var deltaFrames: int
  var toolFrames: int
  var metaFrames: int
  var keepaliveFrames: int
  var doneFrames: int

  var laneAWaves: int
  var laneBEvents: int
  var laneCEvents: int
  var profileSwaps: int
  var tunerTicks: int

  var anyCount: int
  var objectContractCount: int
  var weakScopeCount: int
  var csrcDotC: int
  var explicitFfi: int
  var slabCachelineBytes: int

  action init = all {
    ringCursor' = 0,
    fastDispatches' = 0,
    overflowFallbacks' = 0,
    totalWrites' = 0,
    streamClosed' = false,
    deltaFrames' = 0,
    toolFrames' = 0,
    metaFrames' = 0,
    keepaliveFrames' = 0,
    doneFrames' = 0,
    laneAWaves' = 0,
    laneBEvents' = 0,
    laneCEvents' = 0,
    profileSwaps' = 0,
    tunerTicks' = 0,
    anyCount' = 0,
    objectContractCount' = 0,
    weakScopeCount' = 0,
    csrcDotC' = 0,
    explicitFfi' = MAX_FFI_FLOOR,
    slabCachelineBytes' = CACHELINE_BYTES,
  }

  action emitDeltaFast = all {
    not(streamClosed),
    ringCursor' = (ringCursor + 1) % RING_SLOTS,
    fastDispatches' = fastDispatches + 1,
    overflowFallbacks' = overflowFallbacks,
    totalWrites' = totalWrites + 1,
    streamClosed' = streamClosed,
    deltaFrames' = deltaFrames + 1,
    toolFrames' = toolFrames,
    metaFrames' = metaFrames,
    keepaliveFrames' = keepaliveFrames,
    doneFrames' = doneFrames,
    laneAWaves' = laneAWaves + 1,
    laneBEvents' = laneBEvents,
    laneCEvents' = laneCEvents,
    profileSwaps' = profileSwaps,
    tunerTicks' = tunerTicks,
    anyCount' = anyCount,
    objectContractCount' = objectContractCount,
    weakScopeCount' = weakScopeCount,
    csrcDotC' = csrcDotC,
    explicitFfi' = explicitFfi,
    slabCachelineBytes' = slabCachelineBytes,
  }

  action emitDeltaOverflowFallback = all {
    not(streamClosed),
    ringCursor' = (ringCursor + 1) % RING_SLOTS,
    fastDispatches' = fastDispatches,
    overflowFallbacks' = overflowFallbacks + 1,
    totalWrites' = totalWrites + 1,
    streamClosed' = streamClosed,
    deltaFrames' = deltaFrames + 1,
    toolFrames' = toolFrames,
    metaFrames' = metaFrames,
    keepaliveFrames' = keepaliveFrames,
    doneFrames' = doneFrames,
    laneAWaves' = laneAWaves,
    laneBEvents' = laneBEvents + 1,
    laneCEvents' = laneCEvents,
    profileSwaps' = profileSwaps,
    tunerTicks' = tunerTicks,
    anyCount' = anyCount,
    objectContractCount' = objectContractCount,
    weakScopeCount' = weakScopeCount,
    csrcDotC' = csrcDotC,
    explicitFfi' = explicitFfi,
    slabCachelineBytes' = slabCachelineBytes,
  }

  action emitToolCallDelta = all {
    not(streamClosed),
    ringCursor' = (ringCursor + 1) % RING_SLOTS,
    fastDispatches' = fastDispatches + 1,
    overflowFallbacks' = overflowFallbacks,
    totalWrites' = totalWrites + 1,
    streamClosed' = streamClosed,
    deltaFrames' = deltaFrames,
    toolFrames' = toolFrames + 1,
    metaFrames' = metaFrames,
    keepaliveFrames' = keepaliveFrames,
    doneFrames' = doneFrames,
    laneAWaves' = laneAWaves,
    laneBEvents' = laneBEvents,
    laneCEvents' = laneCEvents + 1,
    profileSwaps' = profileSwaps,
    tunerTicks' = tunerTicks,
    anyCount' = anyCount,
    objectContractCount' = objectContractCount,
    weakScopeCount' = weakScopeCount,
    csrcDotC' = csrcDotC,
    explicitFfi' = explicitFfi,
    slabCachelineBytes' = slabCachelineBytes,
  }

  action emitMetaSimple = all {
    not(streamClosed),
    ringCursor' = (ringCursor + 1) % RING_SLOTS,
    fastDispatches' = fastDispatches + 1,
    overflowFallbacks' = overflowFallbacks,
    totalWrites' = totalWrites + 1,
    streamClosed' = streamClosed,
    deltaFrames' = deltaFrames,
    toolFrames' = toolFrames,
    metaFrames' = metaFrames + 1,
    keepaliveFrames' = keepaliveFrames,
    doneFrames' = doneFrames,
    laneAWaves' = laneAWaves,
    laneBEvents' = laneBEvents,
    laneCEvents' = laneCEvents,
    profileSwaps' = profileSwaps,
    tunerTicks' = tunerTicks + 1,
    anyCount' = anyCount,
    objectContractCount' = objectContractCount,
    weakScopeCount' = weakScopeCount,
    csrcDotC' = csrcDotC,
    explicitFfi' = explicitFfi,
    slabCachelineBytes' = slabCachelineBytes,
  }

  action emitKeepalive = all {
    not(streamClosed),
    ringCursor' = ringCursor,
    fastDispatches' = fastDispatches,
    overflowFallbacks' = overflowFallbacks,
    totalWrites' = totalWrites,
    streamClosed' = streamClosed,
    deltaFrames' = deltaFrames,
    toolFrames' = toolFrames,
    metaFrames' = metaFrames,
    keepaliveFrames' = keepaliveFrames + 1,
    doneFrames' = doneFrames,
    laneAWaves' = laneAWaves,
    laneBEvents' = laneBEvents,
    laneCEvents' = laneCEvents,
    profileSwaps' = profileSwaps + 1,
    tunerTicks' = tunerTicks,
    anyCount' = anyCount,
    objectContractCount' = objectContractCount,
    weakScopeCount' = weakScopeCount,
    csrcDotC' = csrcDotC,
    explicitFfi' = explicitFfi,
    slabCachelineBytes' = slabCachelineBytes,
  }

  action closeStreamDone = all {
    if (streamClosed) {
      all {
        streamClosed' = true,
        doneFrames' = doneFrames,
      }
    } else {
      all {
        streamClosed' = true,
        doneFrames' = doneFrames + 1,
      }
    },
    ringCursor' = ringCursor,
    fastDispatches' = fastDispatches,
    overflowFallbacks' = overflowFallbacks,
    totalWrites' = totalWrites,
    deltaFrames' = deltaFrames,
    toolFrames' = toolFrames,
    metaFrames' = metaFrames,
    keepaliveFrames' = keepaliveFrames,
    laneAWaves' = laneAWaves,
    laneBEvents' = laneBEvents,
    laneCEvents' = laneCEvents,
    profileSwaps' = profileSwaps,
    tunerTicks' = tunerTicks,
    anyCount' = anyCount,
    objectContractCount' = objectContractCount,
    weakScopeCount' = weakScopeCount,
    csrcDotC' = csrcDotC,
    explicitFfi' = explicitFfi,
    slabCachelineBytes' = slabCachelineBytes,
  }

  action step = any {
    emitDeltaFast,
    emitDeltaOverflowFallback,
    emitToolCallDelta,
    emitMetaSimple,
    emitKeepalive,
    closeStreamDone,
  }

  val invRingConservation =
    ringCursor >= 0 and ringCursor < RING_SLOTS and
    fastDispatches >= 0 and overflowFallbacks >= 0 and
    fastDispatches + overflowFallbacks == totalWrites and
    totalWrites == deltaFrames + toolFrames + metaFrames

  val invSseFraming =
    (not(streamClosed) implies doneFrames == 0) and
    (streamClosed implies doneFrames == 1) and
    doneFrames >= 0 and doneFrames <= 1

  val invTelemetrySlab =
    slabCachelineBytes == CACHELINE_BYTES and
    laneAWaves >= 0 and laneBEvents >= 0 and laneCEvents >= 0 and
    profileSwaps >= 0 and tunerTicks >= 0

  val invContractClosure =
    anyCount == 0 and
    objectContractCount == 0 and
    weakScopeCount == 0 and
    csrcDotC == 0 and
    explicitFfi <= MAX_FFI_FLOOR

  val invAll =
    invRingConservation and
    invSseFraming and
    invTelemetrySlab and
    invContractClosure

  val invMaster = invAll

  run normalStreamLifecycleTest =
    init
      .then(emitDeltaFast)
      .then(emitToolCallDelta)
      .then(emitKeepalive)
      .then(emitMetaSimple)
      .then(all { assert(invMaster), assert(doneFrames == 0), closeStreamDone })
      .then(all { assert(invMaster), assert(doneFrames == 1), assert(totalWrites == 3), closeStreamDone })

  run overflowFallbackConservationTest =
    init
      .then(emitDeltaOverflowFallback)
      .then(emitDeltaFast)
      .then(emitDeltaOverflowFallback)
      .then(all {
        assert(invMaster),
        assert(fastDispatches == 1),
        assert(overflowFallbacks == 2),
        assert(totalWrites == 3),
        closeStreamDone
      })

  run postCloseIdempotencyTest =
    init
      .then(emitDeltaFast)
      .then(closeStreamDone)
      .then(closeStreamDone)
      .then(all { assert(invMaster), assert(doneFrames == 1), closeStreamDone })
}
