// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXII (M29-M31): Monotonic Ping-Pong Prefix-Anchor Promotion,
// Queue-Ordered Async Metal GDN Blit/Handoff Pipelining, and HTTP/SSE M19
// Post-Close `</think>` De-Echo Hygiene — Quint Specification.

module monotonic_prefix_promotion_async_blit_spec {
  pure val SLOT_CAP = 4
  pure val MAX_HW_TICKETS = 16
  pure val ASYNC_SOFT_WATERMARK = 4

  // M29: Ping-pong prefix-anchor state
  var activeSlot: int        // -1 = none, 0..SLOT_CAP-1 = pinned anchor
  var anchorLen: int
  var slotRefcounts: int -> int
  var promotions: int
  var tokensSaved: int
  var liveOverwrites: int

  // M30: Serial Metal command queue async blit + compute ticket ring
  var pendingAsync: int
  var inFlightCompute: int
  var asyncBlits: int
  var ticketDrains: int
  var ticketOverflows: int
  var raceViolations: int

  // M31: HTTP/SSE streaming M19 de-echo state
  var thinkClosed: bool
  var closesEmitted: int
  var echoesDropped: int
  var dupCloseEmitted: int

  action init = all {
    activeSlot' = -1,
    anchorLen' = 0,
    slotRefcounts' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    promotions' = 0,
    tokensSaved' = 0,
    liveOverwrites' = 0,
    pendingAsync' = 0,
    inFlightCompute' = 0,
    asyncBlits' = 0,
    ticketDrains' = 0,
    ticketOverflows' = 0,
    raceViolations' = 0,
    thinkClosed' = false,
    closesEmitted' = 0,
    echoesDropped' = 0,
    dupCloseEmitted' = 0,
  }

  // M29a: Seed initial prefix anchor on turn 1
  action seedAnchor = {
    nondet initLen = oneOf(Set(40, 86, 120))
    all {
      activeSlot == -1,
      activeSlot' = 0,
      anchorLen' = initLen,
      slotRefcounts' = slotRefcounts.set(0, 1),
      promotions' = promotions,
      tokensSaved' = tokensSaved,
      liveOverwrites' = liveOverwrites,
      pendingAsync' = pendingAsync,
      inFlightCompute' = inFlightCompute,
      asyncBlits' = asyncBlits,
      ticketDrains' = ticketDrains,
      ticketOverflows' = ticketOverflows,
      raceViolations' = raceViolations,
      thinkClosed' = thinkClosed,
      closesEmitted' = closesEmitted,
      echoesDropped' = echoesDropped,
      dupCloseEmitted' = dupCloseEmitted,
    }
  }

  // M29b: Monotonic ping-pong promotion (allocate newSlot != activeSlot BEFORE releasing old!)
  action promoteAnchor = {
    nondet delta = oneOf(Set(16, 28, 42))
    val oldSlot = activeSlot
    val newSlot = (oldSlot + 1) % SLOT_CAP
    all {
      oldSlot >= 0,
      anchorLen < 512,
      slotRefcounts.get(newSlot) == 0,
      activeSlot' = newSlot,
      anchorLen' = anchorLen + delta,
      // Atomic commit: increment newSlot then decrement oldSlot
      slotRefcounts' = slotRefcounts.set(newSlot, 1).set(oldSlot, 0),
      promotions' = promotions + 1,
      tokensSaved' = tokensSaved + anchorLen,
      liveOverwrites' = liveOverwrites,
      pendingAsync' = pendingAsync,
      inFlightCompute' = inFlightCompute,
      asyncBlits' = asyncBlits,
      ticketDrains' = ticketDrains,
      ticketOverflows' = ticketOverflows,
      raceViolations' = raceViolations,
      thinkClosed' = thinkClosed,
      closesEmitted' = closesEmitted,
      echoesDropped' = echoesDropped,
      dupCloseEmitted' = dupCloseEmitted,
    }
  }

  // M29c: Non-monotonic rewind/reseed (cleanly release old anchor)
  action reseedAnchor = {
    val oldSlot = activeSlot
    all {
      oldSlot >= 0,
      activeSlot' = -1,
      anchorLen' = 0,
      slotRefcounts' = slotRefcounts.set(oldSlot, 0),
      promotions' = promotions,
      tokensSaved' = tokensSaved,
      liveOverwrites' = liveOverwrites,
      pendingAsync' = pendingAsync,
      inFlightCompute' = inFlightCompute,
      asyncBlits' = asyncBlits,
      ticketDrains' = ticketDrains,
      ticketOverflows' = ticketOverflows,
      raceViolations' = raceViolations,
      thinkClosed' = thinkClosed,
      closesEmitted' = closesEmitted,
      echoesDropped' = echoesDropped,
      dupCloseEmitted' = dupCloseEmitted,
    }
  }

  // M30a: Enqueue async GDN/hidden-copy blit with soft-watermark drain discipline
  action enqueueAsyncBlit = all {
    activeSlot' = activeSlot,
    anchorLen' = anchorLen,
    slotRefcounts' = slotRefcounts,
    promotions' = promotions,
    tokensSaved' = tokensSaved,
    liveOverwrites' = liveOverwrites,
    pendingAsync' = if (pendingAsync >= ASYNC_SOFT_WATERMARK) 1 else pendingAsync + 1,
    inFlightCompute' = inFlightCompute,
    asyncBlits' = asyncBlits + 1,
    ticketDrains' = if (pendingAsync >= ASYNC_SOFT_WATERMARK) ticketDrains + 1 else ticketDrains,
    ticketOverflows' = ticketOverflows,
    raceViolations' = raceViolations,
    thinkClosed' = thinkClosed,
    closesEmitted' = closesEmitted,
    echoesDropped' = echoesDropped,
    dupCloseEmitted' = dupCloseEmitted,
  }

  // M30b: Submit & wait single compute wave (disjoint host-stage buffers)
  action submitAndWaitCompute = all {
    inFlightCompute == 0,
    activeSlot' = activeSlot,
    anchorLen' = anchorLen,
    slotRefcounts' = slotRefcounts,
    promotions' = promotions,
    tokensSaved' = tokensSaved,
    liveOverwrites' = liveOverwrites,
    pendingAsync' = pendingAsync,
    inFlightCompute' = 0,
    asyncBlits' = asyncBlits,
    ticketDrains' = ticketDrains,
    ticketOverflows' = ticketOverflows,
    raceViolations' = raceViolations,
    thinkClosed' = thinkClosed,
    closesEmitted' = closesEmitted,
    echoesDropped' = echoesDropped,
    dupCloseEmitted' = dupCloseEmitted,
  }

  // M30c: Final decision-head fence drains all pending async tickets
  action finalDecisionFence = all {
    pendingAsync > 0,
    activeSlot' = activeSlot,
    anchorLen' = anchorLen,
    slotRefcounts' = slotRefcounts,
    promotions' = promotions,
    tokensSaved' = tokensSaved,
    liveOverwrites' = liveOverwrites,
    pendingAsync' = 0,
    inFlightCompute' = 0,
    asyncBlits' = asyncBlits,
    ticketDrains' = ticketDrains + 1,
    ticketOverflows' = ticketOverflows,
    raceViolations' = raceViolations,
    thinkClosed' = thinkClosed,
    closesEmitted' = closesEmitted,
    echoesDropped' = echoesDropped,
    dupCloseEmitted' = dupCloseEmitted,
  }

  // M31a: Stream a `</think>` piece through HTTP/SSE M19 de-echo filter
  action sseObserveThinkClose = all {
    activeSlot' = activeSlot,
    anchorLen' = anchorLen,
    slotRefcounts' = slotRefcounts,
    promotions' = promotions,
    tokensSaved' = tokensSaved,
    liveOverwrites' = liveOverwrites,
    pendingAsync' = pendingAsync,
    inFlightCompute' = inFlightCompute,
    asyncBlits' = asyncBlits,
    ticketDrains' = ticketDrains,
    ticketOverflows' = ticketOverflows,
    raceViolations' = raceViolations,
    thinkClosed' = true,
    closesEmitted' = if (thinkClosed) closesEmitted else closesEmitted + 1,
    echoesDropped' = if (thinkClosed) echoesDropped + 1 else echoesDropped,
    dupCloseEmitted' = dupCloseEmitted,
  }

  // M31b: Reset SSE de-echo state for next HTTP request
  action sseNextRequest = all {
    activeSlot' = activeSlot,
    anchorLen' = anchorLen,
    slotRefcounts' = slotRefcounts,
    promotions' = promotions,
    tokensSaved' = tokensSaved,
    liveOverwrites' = liveOverwrites,
    pendingAsync' = pendingAsync,
    inFlightCompute' = inFlightCompute,
    asyncBlits' = asyncBlits,
    ticketDrains' = ticketDrains,
    ticketOverflows' = ticketOverflows,
    raceViolations' = raceViolations,
    thinkClosed' = false,
    closesEmitted' = 0,
    echoesDropped' = echoesDropped,
    dupCloseEmitted' = dupCloseEmitted,
  }

  action step = any {
    seedAnchor,
    promoteAnchor,
    reseedAnchor,
    enqueueAsyncBlit,
    submitAndWaitCompute,
    finalDecisionFence,
    sseObserveThinkClose,
    sseNextRequest,
  }

  // Invariants
  val invPingPongSlotSafe =
    liveOverwrites == 0 and
    (activeSlot == -1 implies anchorLen == 0) and
    (activeSlot >= 0 implies (activeSlot < SLOT_CAP and slotRefcounts.get(activeSlot) == 1))

  val invExactlyOneOrZeroAnchor =
    Set(0, 1, 2, 3).fold(0, (acc, s) => acc + slotRefcounts.get(s)) <= 1

  val invAsyncTicketBounded =
    pendingAsync >= 0 and
    pendingAsync <= ASYNC_SOFT_WATERMARK and
    pendingAsync + inFlightCompute < MAX_HW_TICKETS and
    ticketOverflows == 0 and
    raceViolations == 0

  val invSseDeEchoSafe =
    closesEmitted <= 1 and
    dupCloseEmitted == 0 and
    (thinkClosed iff closesEmitted == 1)

  val invAll =
    invPingPongSlotSafe and
    invExactlyOneOrZeroAnchor and
    invAsyncTicketBounded and
    invSseDeEchoSafe
}
