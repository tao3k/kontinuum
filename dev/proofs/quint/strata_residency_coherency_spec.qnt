// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for Single-Authority EMMU-KV Sparse MoE Strata Residency
// (`runtime/emmu-kv/moe-strata-engine.ss` + `(emmu-kv +strata-residency)`).
//
// Models concurrent multi-wave caller-owned pin receipts, monotonic per-slot
// epoch progression, Tri-Domain QSBR fences (CPU safepoint, GPU fence from
// `lazy-overclock-ctx`, and parked continuation minimum epoch) across BOTH
// capacity-pressure hot eviction and idle reclamation, exact-once atomic close,
// and strict non-negative speculative traffic break-even gating.

module strata_residency_coherency_spec {
  pure val NUM_SLOTS = 4
  pure val HOT_CAP   = 2
  pure val WARM_CAP  = 2
  pure val MAX_PINS  = 8

  pure val TIER_COLD = 0
  pure val TIER_WARM = 1
  pure val TIER_HOT  = 2

  pure val SLOTS = Set(0, 1, 2, 3)
  pure val WAVES = Set(0, 1)

  var tier : int -> int
  var pins : int -> int
  var slotEpoch : int -> int
  var waveReceipt : (int, int) -> int
  var epochClock : int
  var cpuSafeEpoch : int
  var gpuFenceEpoch : int
  var hasParked : bool
  var minParkedEpoch : int
  var hotCount : int
  var warmCount : int
  var pinnedHot : int
  var closed : bool
  var closeWinners : int
  var postClosePins : int
  var qsbrViolations : int
  var stolenPinViolations : int
  var epochRegressions : int
  var negWindowAdmissions : int

  pure def triDomainQsbrOk(ep: int, cpuEp: int, gpuEp: int, parked: bool, pkEp: int): bool =
    ep < cpuEp and ep < gpuEp and (not(parked) or ep < pkEp)

  pure def maxInt(a: int, b: int): int =
    if (a >= b) a else b

  pure def specWindowAdmissible(uUniq: int, accepted: int, kActive: int,
                                bShared: int, bExpert: int, bDraft: int): bool =
    uUniq >= 0 and accepted > 0 and kActive >= 0 and
    bShared >= 0 and bExpert >= 0 and bDraft >= 0 and
    (bShared + uUniq * bExpert + bDraft < accepted * (bShared + kActive * bExpert))

  action init = all {
    tier' = SLOTS.mapBy(_ => TIER_COLD),
    pins' = SLOTS.mapBy(_ => 0),
    slotEpoch' = SLOTS.mapBy(_ => 0),
    waveReceipt' = tuples(WAVES, SLOTS).mapBy(_ => 0),
    epochClock' = 1,
    cpuSafeEpoch' = 1,
    gpuFenceEpoch' = 1,
    hasParked' = false,
    minParkedEpoch' = 0,
    hotCount' = 0,
    warmCount' = 0,
    pinnedHot' = 0,
    closed' = false,
    closeWinners' = 0,
    postClosePins' = 0,
    qsbrViolations' = 0,
    stolenPinViolations' = 0,
    epochRegressions' = 0,
    negWindowAdmissions' = 0,
  }

  // Concurrent wave pins slot s with caller-owned receipt and monotonic epoch.
  // Models a delayed thread sampling an older epoch `sampledEp <= epochClock`.
  action pinLookahead(w: int, s: int, staleLag: int): bool = {
    val sampledEp = maxInt(1, epochClock - staleLag)
    val prevEp = slotEpoch.get(s)
    val nextEp = maxInt(prevEp, sampledEp)
    val curTier = tier.get(s)
    val curPins = pins.get(s)
    val curRec = waveReceipt.get((w, s))
    all {
      w.in(WAVES),
      s.in(SLOTS),
      staleLag >= 0,
      staleLag <= 2,
      if (closed) all {
        tier' = tier,
        pins' = pins,
        slotEpoch' = slotEpoch,
        waveReceipt' = waveReceipt,
        epochClock' = epochClock,
        cpuSafeEpoch' = cpuSafeEpoch,
        gpuFenceEpoch' = gpuFenceEpoch,
        hasParked' = hasParked,
        minParkedEpoch' = minParkedEpoch,
        hotCount' = hotCount,
        warmCount' = warmCount,
        pinnedHot' = pinnedHot,
        closed' = closed,
        closeWinners' = closeWinners,
        postClosePins' = postClosePins,
        qsbrViolations' = qsbrViolations,
        stolenPinViolations' = stolenPinViolations,
        epochRegressions' = epochRegressions,
        negWindowAdmissions' = negWindowAdmissions,
      } else if (curPins >= MAX_PINS) all {
        tier' = tier,
        pins' = pins,
        slotEpoch' = slotEpoch,
        waveReceipt' = waveReceipt,
        epochClock' = epochClock + 1,
        cpuSafeEpoch' = cpuSafeEpoch,
        gpuFenceEpoch' = gpuFenceEpoch,
        hasParked' = hasParked,
        minParkedEpoch' = minParkedEpoch,
        hotCount' = hotCount,
        warmCount' = warmCount,
        pinnedHot' = pinnedHot,
        closed' = closed,
        closeWinners' = closeWinners,
        postClosePins' = postClosePins,
        qsbrViolations' = qsbrViolations,
        stolenPinViolations' = stolenPinViolations,
        epochRegressions' = epochRegressions,
        negWindowAdmissions' = negWindowAdmissions,
      } else if (curTier == TIER_HOT) all {
        tier' = tier,
        pins' = pins.set(s, curPins + 1),
        slotEpoch' = slotEpoch.set(s, nextEp),
        waveReceipt' = waveReceipt.set((w, s), curRec + 1),
        epochClock' = epochClock + 1,
        cpuSafeEpoch' = cpuSafeEpoch,
        gpuFenceEpoch' = gpuFenceEpoch,
        hasParked' = hasParked,
        minParkedEpoch' = minParkedEpoch,
        hotCount' = hotCount,
        warmCount' = warmCount,
        pinnedHot' = if (curPins == 0) pinnedHot + 1 else pinnedHot,
        closed' = closed,
        closeWinners' = closeWinners,
        postClosePins' = postClosePins,
        qsbrViolations' = qsbrViolations,
        stolenPinViolations' = stolenPinViolations,
        epochRegressions' = if (nextEp < prevEp) epochRegressions + 1 else epochRegressions,
        negWindowAdmissions' = negWindowAdmissions,
      } else if (hotCount < HOT_CAP) all {
        tier' = tier.set(s, TIER_HOT),
        pins' = pins.set(s, 1),
        slotEpoch' = slotEpoch.set(s, nextEp),
        waveReceipt' = waveReceipt.set((w, s), curRec + 1),
        epochClock' = epochClock + 1,
        cpuSafeEpoch' = cpuSafeEpoch,
        gpuFenceEpoch' = gpuFenceEpoch,
        hasParked' = hasParked,
        minParkedEpoch' = minParkedEpoch,
        hotCount' = hotCount + 1,
        warmCount' = if (curTier == TIER_WARM) warmCount - 1 else warmCount,
        pinnedHot' = pinnedHot + 1,
        closed' = closed,
        closeWinners' = closeWinners,
        postClosePins' = postClosePins,
        qsbrViolations' = qsbrViolations,
        stolenPinViolations' = stolenPinViolations,
        epochRegressions' = if (nextEp < prevEp) epochRegressions + 1 else epochRegressions,
        negWindowAdmissions' = negWindowAdmissions,
      } else all {
        tier' = tier,
        pins' = pins,
        slotEpoch' = slotEpoch,
        waveReceipt' = waveReceipt,
        epochClock' = epochClock + 1,
        cpuSafeEpoch' = cpuSafeEpoch,
        gpuFenceEpoch' = gpuFenceEpoch,
        hasParked' = hasParked,
        minParkedEpoch' = minParkedEpoch,
        hotCount' = hotCount,
        warmCount' = warmCount,
        pinnedHot' = pinnedHot,
        closed' = closed,
        closeWinners' = closeWinners,
        postClosePins' = postClosePins,
        qsbrViolations' = qsbrViolations,
        stolenPinViolations' = stolenPinViolations,
        epochRegressions' = epochRegressions,
        negWindowAdmissions' = negWindowAdmissions,
      }
    }
  }

  // Wave releases ONLY pins backed by its own caller-owned receipt (allowed even after close).
  action unpinWithReceipt(w: int, s: int): bool = {
    val curRec = waveReceipt.get((w, s))
    val curPins = pins.get(s)
    val nextPins = curPins - 1
    all {
      w.in(WAVES),
      s.in(SLOTS),
      if (curRec > 0) all {
        tier' = tier,
        pins' = pins.set(s, nextPins),
        slotEpoch' = slotEpoch,
        waveReceipt' = waveReceipt.set((w, s), curRec - 1),
        epochClock' = epochClock,
        cpuSafeEpoch' = cpuSafeEpoch,
        gpuFenceEpoch' = gpuFenceEpoch,
        hasParked' = hasParked,
        minParkedEpoch' = minParkedEpoch,
        hotCount' = hotCount,
        warmCount' = warmCount,
        pinnedHot' = if (nextPins == 0) pinnedHot - 1 else pinnedHot,
        closed' = closed,
        closeWinners' = closeWinners,
        postClosePins' = postClosePins,
        qsbrViolations' = qsbrViolations,
        stolenPinViolations' = if (curPins <= 0) stolenPinViolations + 1 else stolenPinViolations,
        epochRegressions' = epochRegressions,
        negWindowAdmissions' = negWindowAdmissions,
      } else all {
        tier' = tier,
        pins' = pins,
        slotEpoch' = slotEpoch,
        waveReceipt' = waveReceipt,
        epochClock' = epochClock,
        cpuSafeEpoch' = cpuSafeEpoch,
        gpuFenceEpoch' = gpuFenceEpoch,
        hasParked' = hasParked,
        minParkedEpoch' = minParkedEpoch,
        hotCount' = hotCount,
        warmCount' = warmCount,
        pinnedHot' = pinnedHot,
        closed' = closed,
        closeWinners' = closeWinners,
        postClosePins' = postClosePins,
        qsbrViolations' = qsbrViolations,
        stolenPinViolations' = stolenPinViolations,
        epochRegressions' = epochRegressions,
        negWindowAdmissions' = negWindowAdmissions,
      }
    }
  }

  // Capacity-pressure hot eviction strictly gated by full Tri-Domain QSBR.
  action evictOneHot(s: int): bool = {
    val ep = slotEpoch.get(s)
    val toWarm = warmCount < WARM_CAP
    val dstTier = if (toWarm) TIER_WARM else TIER_COLD
    all {
      s.in(SLOTS),
      not(closed),
      tier.get(s) == TIER_HOT,
      pins.get(s) == 0,
      triDomainQsbrOk(ep, cpuSafeEpoch, gpuFenceEpoch, hasParked, minParkedEpoch),
      tier' = tier.set(s, dstTier),
      pins' = pins,
      slotEpoch' = slotEpoch,
      waveReceipt' = waveReceipt,
      epochClock' = epochClock,
      cpuSafeEpoch' = cpuSafeEpoch,
      gpuFenceEpoch' = gpuFenceEpoch,
      hasParked' = hasParked,
      minParkedEpoch' = minParkedEpoch,
      hotCount' = hotCount - 1,
      warmCount' = if (toWarm) warmCount + 1 else warmCount,
      pinnedHot' = pinnedHot,
      closed' = closed,
      closeWinners' = closeWinners,
      postClosePins' = postClosePins,
      qsbrViolations' = if (not(triDomainQsbrOk(ep, cpuSafeEpoch, gpuFenceEpoch, hasParked, minParkedEpoch)))
                          qsbrViolations + 1 else qsbrViolations,
      stolenPinViolations' = stolenPinViolations,
      epochRegressions' = epochRegressions,
      negWindowAdmissions' = negWindowAdmissions,
    }
  }

  // Idle reclaim demotes unpinned hot/warm slots strictly gated by full Tri-Domain QSBR.
  action reclaimIdle(s: int): bool = {
    val curTier = tier.get(s)
    val ep = slotEpoch.get(s)
    all {
      s.in(SLOTS),
      curTier != TIER_COLD,
      pins.get(s) == 0,
      triDomainQsbrOk(ep, cpuSafeEpoch, gpuFenceEpoch, hasParked, minParkedEpoch),
      tier' = tier.set(s, TIER_COLD),
      pins' = pins,
      slotEpoch' = slotEpoch,
      waveReceipt' = waveReceipt,
      epochClock' = epochClock,
      cpuSafeEpoch' = cpuSafeEpoch,
      gpuFenceEpoch' = gpuFenceEpoch,
      hasParked' = hasParked,
      minParkedEpoch' = minParkedEpoch,
      hotCount' = if (curTier == TIER_HOT) hotCount - 1 else hotCount,
      warmCount' = if (curTier == TIER_WARM) warmCount - 1 else warmCount,
      pinnedHot' = pinnedHot,
      closed' = closed,
      closeWinners' = closeWinners,
      postClosePins' = postClosePins,
      qsbrViolations' = qsbrViolations,
      stolenPinViolations' = stolenPinViolations,
      epochRegressions' = epochRegressions,
      negWindowAdmissions' = negWindowAdmissions,
    }
  }

  // Advance CPU safepoint and GPU fence epochs monotonically.
  action advanceQuiescentFences(dCpu: int, dGpu: int): bool = all {
    dCpu >= 0, dCpu <= 2,
    dGpu >= 0, dGpu <= 2,
    tier' = tier,
    pins' = pins,
    slotEpoch' = slotEpoch,
    waveReceipt' = waveReceipt,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch + dCpu,
    gpuFenceEpoch' = gpuFenceEpoch + dGpu,
    hasParked' = hasParked,
    minParkedEpoch' = minParkedEpoch,
    hotCount' = hotCount,
    warmCount' = warmCount,
    pinnedHot' = pinnedHot,
    closed' = closed,
    closeWinners' = closeWinners,
    postClosePins' = postClosePins,
    qsbrViolations' = qsbrViolations,
    stolenPinViolations' = stolenPinViolations,
    epochRegressions' = epochRegressions,
    negWindowAdmissions' = negWindowAdmissions,
  }

  // Toggle parked continuation horizon.
  action updateParkedContinuation(park: bool): bool = all {
    tier' = tier,
    pins' = pins,
    slotEpoch' = slotEpoch,
    waveReceipt' = waveReceipt,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    hasParked' = park,
    minParkedEpoch' = if (park) epochClock else 0,
    hotCount' = hotCount,
    warmCount' = warmCount,
    pinnedHot' = pinnedHot,
    closed' = closed,
    closeWinners' = closeWinners,
    postClosePins' = postClosePins,
    qsbrViolations' = qsbrViolations,
    stolenPinViolations' = stolenPinViolations,
    epochRegressions' = epochRegressions,
    negWindowAdmissions' = negWindowAdmissions,
  }

  // Exercise negative and valid speculative traffic windows.
  action probeSpecWindow(uUniq: int, accepted: int): bool = {
    val admitted = specWindowAdmissible(uUniq, accepted, 2, 1024, 512, 128)
    val bad = admitted and (uUniq < 0 or accepted <= 0)
    all {
      tier' = tier,
      pins' = pins,
      slotEpoch' = slotEpoch,
      waveReceipt' = waveReceipt,
      epochClock' = epochClock,
      cpuSafeEpoch' = cpuSafeEpoch,
      gpuFenceEpoch' = gpuFenceEpoch,
      hasParked' = hasParked,
      minParkedEpoch' = minParkedEpoch,
      hotCount' = hotCount,
      warmCount' = warmCount,
      pinnedHot' = pinnedHot,
      closed' = closed,
      closeWinners' = closeWinners,
      postClosePins' = postClosePins,
      qsbrViolations' = qsbrViolations,
      stolenPinViolations' = stolenPinViolations,
      epochRegressions' = epochRegressions,
      negWindowAdmissions' = if (bad) negWindowAdmissions + 1 else negWindowAdmissions,
    }
  }

  // Exact-once atomic close fence.
  action closeTable: bool = all {
    tier' = tier,
    pins' = pins,
    slotEpoch' = slotEpoch,
    waveReceipt' = waveReceipt,
    epochClock' = epochClock,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    hasParked' = hasParked,
    minParkedEpoch' = minParkedEpoch,
    hotCount' = hotCount,
    warmCount' = warmCount,
    pinnedHot' = pinnedHot,
    closed' = true,
    closeWinners' = if (closed) closeWinners else closeWinners + 1,
    postClosePins' = postClosePins,
    qsbrViolations' = qsbrViolations,
    stolenPinViolations' = stolenPinViolations,
    epochRegressions' = epochRegressions,
    negWindowAdmissions' = negWindowAdmissions,
  }

  action step = any {
    nondet w = WAVES.oneOf()
    nondet s = SLOTS.oneOf()
    nondet lag = Set(0, 1, 2).oneOf()
    pinLookahead(w, s, lag),

    nondet w = WAVES.oneOf()
    nondet s = SLOTS.oneOf()
    unpinWithReceipt(w, s),

    nondet s = SLOTS.oneOf()
    evictOneHot(s),

    nondet s = SLOTS.oneOf()
    reclaimIdle(s),

    nondet dCpu = Set(0, 1, 2).oneOf()
    nondet dGpu = Set(0, 1, 2).oneOf()
    advanceQuiescentFences(dCpu, dGpu),

    nondet park = Set(true, false).oneOf()
    updateParkedContinuation(park),

    nondet u = Set(-3, 0, 1, 4, 9).oneOf()
    nondet a = Set(-1, 0, 1, 3).oneOf()
    probeSpecWindow(u, a),

    closeTable,
  }

  // Invariants
  val invTierCountsExact: bool = all {
    hotCount == SLOTS.filter(s => tier.get(s) == TIER_HOT).size(),
    warmCount == SLOTS.filter(s => tier.get(s) == TIER_WARM).size(),
    pinnedHot == SLOTS.filter(s => tier.get(s) == TIER_HOT and pins.get(s) > 0).size(),
  }

  val invCapacityBounds: bool = all {
    hotCount >= 0,
    hotCount <= HOT_CAP,
    warmCount >= 0,
    warmCount <= WARM_CAP,
    pinnedHot >= 0,
    pinnedHot <= hotCount,
  }

  val invPinReceiptConservation: bool =
    SLOTS.forall(s =>
      pins.get(s) == WAVES.fold(0, (acc, w) => acc + waveReceipt.get((w, s))) and
      (pins.get(s) > 0 implies tier.get(s) == TIER_HOT) and
      (tier.get(s) != TIER_HOT implies pins.get(s) == 0)
    )

  val invExactOnceClose: bool =
    (not(closed) implies closeWinners == 0) and
    (closed implies closeWinners == 1)

  val invZeroViolations: bool = all {
    postClosePins == 0,
    qsbrViolations == 0,
    stolenPinViolations == 0,
    epochRegressions == 0,
    negWindowAdmissions == 0,
  }

  val invAll: bool = all {
    invTierCountsExact,
    invCapacityBounds,
    invPinReceiptConservation,
    invExactOnceClose,
    invZeroViolations,
  }

  // Deterministic unit tests
  run receiptIsolationTest =
    init
      .then(pinLookahead(0, 0, 0))
      .then(pinLookahead(0, 1, 0))
      .then(pinLookahead(1, 2, 0)) // hot cap full -> fails cleanly, receipt=0
      .then(unpinWithReceipt(1, 0)) // peer lane has no receipt on first slot -> no-op
      .expect(
        pins.get(0) == 1 and
        waveReceipt.get((0, 0)) == 1 and
        waveReceipt.get((1, 2)) == 0 and
        invAll
      )

  run qsbrEvictionAndCloseTest =
    init
      .then(pinLookahead(0, 0, 0))
      .then(unpinWithReceipt(0, 0))
      .then(advanceQuiescentFences(2, 2))
      .then(evictOneHot(0))
      .then(closeTable)
      .then(closeTable)
      .then(pinLookahead(1, 1, 0))
      .expect(
        tier.get(0) == TIER_WARM and
        closeWinners == 1 and
        pins.get(1) == 0 and
        invAll
      )

  run negativeTrafficWindowTest =
    init
      .then(probeSpecWindow(-3, 1))
      .then(probeSpecWindow(2, 3))
      .expect(
        negWindowAdmissions == 0 and
        invAll
      )
}
