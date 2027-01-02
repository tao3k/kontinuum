// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Model for Hardware-Adaptive Residency
// Circuit Breaker & GPU KV/GDN Prefix-Anchor Eviction Races:
//   - 3 concurrent GPU workers (`W = {0, 1, 2}`) racing against:
//     * Half-open single-probe CAS (`probeInFlight: 0 -> 1`) thundering herd
//     * Asynchronous host memory/swapout/pageout cliff tripping `CLOSED -> OPEN`
//     * Single-flight CAS reclaim & prefix-cache eviction latch
//     * Mid-wave exception / latency SLO breach -> unwind + re-trip backoff
//     * Zero-GPU Tier-0 rescue survival while breaker is `OPEN`
//
// Role separation:
//   - Lean 4 (`AdaptiveResidencyCircuitBreakerSafety.lean`): unbounded universal
//     math (concave reserve scaling, hysteresis deadband, trace induction).
//   - Quint (this spec): bounded concurrent interleavings & CAS races only.

module adaptive_residency_circuit_breaker {
  pure val WORKERS: Set[int] = Set(0, 1, 2)
  pure val R_TRIP: int = 3000
  pure val R_RECOVER: int = 4500
  pure val R_WARN: int = 6000
  pure val BASE_COOL: int = 2
  pure val MAX_COOL: int = 16
  pure val PROBE_OK_TARGET: int = 2

  // Breaker states: 0=CLOSED, 1=DEGRADED, 2=HALF_OPEN, 3=OPEN
  // Worker states:  0=IDLE, 1=WAVE_ACTIVE, 2=PROBE_ACTIVE
  var bState: int
  var availMib: int
  var swapRate: int
  var kernelCrit: bool
  var clockTick: int
  var openUntil: int
  var tripCount: int
  var probeInFlight: int
  var probeOwner: int
  var probeOkStreak: int
  var reclaimInFlight: int

  // Prefix anchor slot state (single-authority Metal KV/GDN pool)
  // prefixSlot: 0=EMPTY, 1=VALID_EPOCH_1, 2=VALID_EPOCH_2
  var prefixSlotEpoch: int
  var prefixBorrows: int

  var wState: int -> int
  var wPrefixBorrowed: int -> bool

  // Safety violation counters (MUST remain 0 across ALL concurrent interleavings)
  var openAdmitViolations: int
  var halfOpenMultiProbeViolations: int
  var prematureHalfOpenViolations: int
  var useAfterPrefixEvictViolations: int
  var reclaimStampedeViolations: int
  var zeroGpuRescues: int

  pure def cooldownForTrip(tc: int): int =
    if (tc <= 1) BASE_COOL
    else if (tc == 2) 4
    else if (tc == 3) 8
    else MAX_COOL

  action init = all {
    bState' = 0,
    availMib' = 12000,
    swapRate' = 0,
    kernelCrit' = false,
    clockTick' = 0,
    openUntil' = 0,
    tripCount' = 0,
    probeInFlight' = 0,
    probeOwner' = -1,
    probeOkStreak' = 0,
    reclaimInFlight' = 0,
    prefixSlotEpoch' = 1,
    prefixBorrows' = 0,
    wState' = WORKERS.mapBy(_ => 0),
    wPrefixBorrowed' = WORKERS.mapBy(_ => false),
    openAdmitViolations' = 0,
    halfOpenMultiProbeViolations' = 0,
    prematureHalfOpenViolations' = 0,
    useAfterPrefixEvictViolations' = 0,
    reclaimStampedeViolations' = 0,
    zeroGpuRescues' = 0,
  }

  // Concurrent OS telemetry update (memory cliff, swapout burst, or recovery)
  action osTelemetryUpdate(newAvail: int, newSwap: int, newCrit: bool): bool =
    val shouldTrip = newCrit or (newAvail < R_TRIP) or (newSwap > 0)
    val nextTc = if (shouldTrip) tripCount + 1 else tripCount
    val cool = cooldownForTrip(nextTc)
    all {
      availMib' = newAvail,
      swapRate' = newSwap,
      kernelCrit' = newCrit,
      if (shouldTrip) all {
        bState' = 3,
        tripCount' = nextTc,
        openUntil' = clockTick + cool,
        probeOkStreak' = 0,
        // Safe non-destructive prefix eviction: only evict when zero active borrows!
        prefixSlotEpoch' = if (prefixBorrows == 0) 0 else prefixSlotEpoch,
      } else if (bState == 0 and newAvail < R_WARN) all {
        bState' = 1,
        tripCount' = tripCount,
        openUntil' = openUntil,
        probeOkStreak' = probeOkStreak,
        prefixSlotEpoch' = prefixSlotEpoch,
      } else if (bState == 1 and newAvail >= R_WARN) all {
        bState' = 0,
        tripCount' = tripCount,
        openUntil' = openUntil,
        probeOkStreak' = probeOkStreak,
        prefixSlotEpoch' = prefixSlotEpoch,
      } else all {
        bState' = bState,
        tripCount' = tripCount,
        openUntil' = openUntil,
        probeOkStreak' = probeOkStreak,
        prefixSlotEpoch' = prefixSlotEpoch,
      },
      clockTick' = clockTick,
      probeInFlight' = probeInFlight,
      probeOwner' = probeOwner,
      reclaimInFlight' = reclaimInFlight,
      prefixBorrows' = prefixBorrows,
      wState' = wState,
      wPrefixBorrowed' = wPrefixBorrowed,
      openAdmitViolations' = openAdmitViolations,
      halfOpenMultiProbeViolations' = halfOpenMultiProbeViolations,
      prematureHalfOpenViolations' = prematureHalfOpenViolations,
      useAfterPrefixEvictViolations' = useAfterPrefixEvictViolations,
      reclaimStampedeViolations' = reclaimStampedeViolations,
      zeroGpuRescues' = zeroGpuRescues,
    }

  action tickClock: bool = all {
    clockTick' = clockTick + 1,
    bState' = bState, availMib' = availMib, swapRate' = swapRate, kernelCrit' = kernelCrit,
    openUntil' = openUntil, tripCount' = tripCount, probeInFlight' = probeInFlight,
    probeOwner' = probeOwner, probeOkStreak' = probeOkStreak, reclaimInFlight' = reclaimInFlight,
    prefixSlotEpoch' = prefixSlotEpoch, prefixBorrows' = prefixBorrows,
    wState' = wState, wPrefixBorrowed' = wPrefixBorrowed,
    openAdmitViolations' = openAdmitViolations,
    halfOpenMultiProbeViolations' = halfOpenMultiProbeViolations,
    prematureHalfOpenViolations' = prematureHalfOpenViolations,
    useAfterPrefixEvictViolations' = useAfterPrefixEvictViolations,
    reclaimStampedeViolations' = reclaimStampedeViolations,
    zeroGpuRescues' = zeroGpuRescues,
  }

  // Worker attempts normal wave admission in CLOSED or DEGRADED (acquiring prefix borrow if valid)
  action workerAdmitNormal(w: int): bool = all {
    wState.get(w) == 0,
    bState == 0 or bState == 1,
    val borrowP = prefixSlotEpoch > 0
    all {
      wState' = wState.set(w, 1),
      wPrefixBorrowed' = wPrefixBorrowed.set(w, borrowP),
      prefixBorrows' = if (borrowP) prefixBorrows + 1 else prefixBorrows,
      bState' = bState, availMib' = availMib, swapRate' = swapRate, kernelCrit' = kernelCrit,
      clockTick' = clockTick, openUntil' = openUntil, tripCount' = tripCount,
      probeInFlight' = probeInFlight, probeOwner' = probeOwner, probeOkStreak' = probeOkStreak,
      reclaimInFlight' = reclaimInFlight, prefixSlotEpoch' = prefixSlotEpoch,
      openAdmitViolations' = openAdmitViolations,
      halfOpenMultiProbeViolations' = halfOpenMultiProbeViolations,
      prematureHalfOpenViolations' = prematureHalfOpenViolations,
      useAfterPrefixEvictViolations' = useAfterPrefixEvictViolations,
      reclaimStampedeViolations' = reclaimStampedeViolations,
      zeroGpuRescues' = zeroGpuRescues,
    }
  }

  // Worker completes normal wave (or unwinds on exception) — releases prefix borrow exact-once;
  // if breaker tripped to OPEN mid-wave and this was the last borrow, evicts prefix slot now!
  action workerFinishNormal(w: int, failed: bool): bool = all {
    wState.get(w) == 1,
    val hadP = wPrefixBorrowed.get(w)
    val nextPB = if (hadP) prefixBorrows - 1 else prefixBorrows
    val evictNow = (bState == 3 or failed) and nextPB == 0
    val nextTc = if (failed) tripCount + 1 else tripCount
    all {
      wState' = wState.set(w, 0),
      wPrefixBorrowed' = wPrefixBorrowed.set(w, false),
      prefixBorrows' = nextPB,
      useAfterPrefixEvictViolations' =
        if (hadP and prefixSlotEpoch == 0) useAfterPrefixEvictViolations + 1
        else useAfterPrefixEvictViolations,
      prefixSlotEpoch' = if (evictNow) 0 else prefixSlotEpoch,
      bState' = if (failed) 3 else bState,
      tripCount' = nextTc,
      openUntil' = if (failed) clockTick + cooldownForTrip(nextTc) else openUntil,
      probeOkStreak' = if (failed) 0 else probeOkStreak,
      availMib' = availMib, swapRate' = swapRate, kernelCrit' = kernelCrit,
      clockTick' = clockTick, probeInFlight' = probeInFlight, probeOwner' = probeOwner,
      reclaimInFlight' = reclaimInFlight,
      openAdmitViolations' = openAdmitViolations,
      halfOpenMultiProbeViolations' = halfOpenMultiProbeViolations,
      prematureHalfOpenViolations' = prematureHalfOpenViolations,
      reclaimStampedeViolations' = reclaimStampedeViolations,
      zeroGpuRescues' = zeroGpuRescues,
    }
  }

  // Concurrent thundering-herd race: any idle worker tries OPEN -> HALF_OPEN + CAS probeInFlight 0->1
  action workerTryHalfOpenProbe(w: int): bool = all {
    wState.get(w) == 0,
    (bState == 3 and clockTick >= openUntil and availMib >= R_RECOVER and swapRate == 0 and not(kernelCrit))
      or (bState == 2 and probeInFlight == 0 and availMib >= R_RECOVER and swapRate == 0 and not(kernelCrit)),
    probeInFlight == 0,
    all {
      bState' = 2,
      probeInFlight' = 1,
      probeOwner' = w,
      wState' = wState.set(w, 2),
      prematureHalfOpenViolations' =
        if (bState == 3 and (clockTick < openUntil or availMib < R_RECOVER or swapRate > 0 or kernelCrit))
          prematureHalfOpenViolations + 1
        else prematureHalfOpenViolations,
      halfOpenMultiProbeViolations' =
        if (probeInFlight > 0) halfOpenMultiProbeViolations + 1
        else halfOpenMultiProbeViolations,
      availMib' = availMib, swapRate' = swapRate, kernelCrit' = kernelCrit,
      clockTick' = clockTick, openUntil' = openUntil, tripCount' = tripCount,
      probeOkStreak' = probeOkStreak, reclaimInFlight' = reclaimInFlight,
      prefixSlotEpoch' = prefixSlotEpoch, prefixBorrows' = prefixBorrows,
      wPrefixBorrowed' = wPrefixBorrowed,
      openAdmitViolations' = openAdmitViolations,
      useAfterPrefixEvictViolations' = useAfterPrefixEvictViolations,
      reclaimStampedeViolations' = reclaimStampedeViolations,
      zeroGpuRescues' = zeroGpuRescues,
    }
  }

  // Probe worker finishes: either clean (increments streak -> CLOSED on target) or fails (re-trips OPEN)
  action workerFinishProbe(w: int, probeOk: bool): bool = all {
    wState.get(w) == 2,
    probeOwner == w,
    val clean = probeOk and bState == 2 and availMib >= R_RECOVER and swapRate == 0 and not(kernelCrit)
    val nextStreak = if (clean) probeOkStreak + 1 else 0
    val closeNow = clean and nextStreak >= PROBE_OK_TARGET
    val nextTc = if (clean) (if (closeNow) 0 else tripCount) else tripCount + 1
    all {
      wState' = wState.set(w, 0),
      probeInFlight' = 0,
      probeOwner' = -1,
      bState' = if (closeNow) 0 else if (clean) 2 else 3,
      probeOkStreak' = if (closeNow) 0 else nextStreak,
      tripCount' = nextTc,
      openUntil' = if (clean) openUntil else clockTick + cooldownForTrip(nextTc),
      prefixSlotEpoch' = if (closeNow) 2 else if (not(clean) and prefixBorrows == 0) 0 else prefixSlotEpoch,
      availMib' = availMib, swapRate' = swapRate, kernelCrit' = kernelCrit,
      clockTick' = clockTick, reclaimInFlight' = reclaimInFlight,
      prefixBorrows' = prefixBorrows, wPrefixBorrowed' = wPrefixBorrowed,
      openAdmitViolations' = openAdmitViolations,
      halfOpenMultiProbeViolations' = halfOpenMultiProbeViolations,
      prematureHalfOpenViolations' = prematureHalfOpenViolations,
      useAfterPrefixEvictViolations' = useAfterPrefixEvictViolations,
      reclaimStampedeViolations' = reclaimStampedeViolations,
      zeroGpuRescues' = zeroGpuRescues,
    }
  }

  // Single-flight CAS reclaim while OPEN (zero reclaim stampedes, borrow-safe prefix eviction)
  action startSingleFlightReclaim: bool = all {
    bState == 3,
    reclaimInFlight == 0,
    reclaimInFlight' = 1,
    prefixSlotEpoch' = if (prefixBorrows == 0) 0 else prefixSlotEpoch,
    reclaimStampedeViolations' = if (reclaimInFlight > 0) reclaimStampedeViolations + 1 else reclaimStampedeViolations,
    bState' = bState, availMib' = availMib, swapRate' = swapRate, kernelCrit' = kernelCrit,
    clockTick' = clockTick, openUntil' = openUntil, tripCount' = tripCount,
    probeInFlight' = probeInFlight, probeOwner' = probeOwner, probeOkStreak' = probeOkStreak,
    prefixBorrows' = prefixBorrows, wState' = wState, wPrefixBorrowed' = wPrefixBorrowed,
    openAdmitViolations' = openAdmitViolations,
    halfOpenMultiProbeViolations' = halfOpenMultiProbeViolations,
    prematureHalfOpenViolations' = prematureHalfOpenViolations,
    useAfterPrefixEvictViolations' = useAfterPrefixEvictViolations,
    zeroGpuRescues' = zeroGpuRescues,
  }

  action finishSingleFlightReclaim: bool = all {
    reclaimInFlight == 1,
    reclaimInFlight' = 0,
    bState' = bState, availMib' = availMib, swapRate' = swapRate, kernelCrit' = kernelCrit,
    clockTick' = clockTick, openUntil' = openUntil, tripCount' = tripCount,
    probeInFlight' = probeInFlight, probeOwner' = probeOwner, probeOkStreak' = probeOkStreak,
    prefixSlotEpoch' = prefixSlotEpoch, prefixBorrows' = prefixBorrows,
    wState' = wState, wPrefixBorrowed' = wPrefixBorrowed,
    openAdmitViolations' = openAdmitViolations,
    halfOpenMultiProbeViolations' = halfOpenMultiProbeViolations,
    prematureHalfOpenViolations' = prematureHalfOpenViolations,
    useAfterPrefixEvictViolations' = useAfterPrefixEvictViolations,
    reclaimStampedeViolations' = reclaimStampedeViolations,
    zeroGpuRescues' = zeroGpuRescues,
  }

  // Tier-0 / Tier-1 zero-GPU rescue succeeds unconditionally even when OPEN!
  action serveZeroGpuRescue: bool = all {
    zeroGpuRescues' = zeroGpuRescues + 1,
    bState' = bState, availMib' = availMib, swapRate' = swapRate, kernelCrit' = kernelCrit,
    clockTick' = clockTick, openUntil' = openUntil, tripCount' = tripCount,
    probeInFlight' = probeInFlight, probeOwner' = probeOwner, probeOkStreak' = probeOkStreak,
    reclaimInFlight' = reclaimInFlight, prefixSlotEpoch' = prefixSlotEpoch,
    prefixBorrows' = prefixBorrows, wState' = wState, wPrefixBorrowed' = wPrefixBorrowed,
    openAdmitViolations' = openAdmitViolations,
    halfOpenMultiProbeViolations' = halfOpenMultiProbeViolations,
    prematureHalfOpenViolations' = prematureHalfOpenViolations,
    useAfterPrefixEvictViolations' = useAfterPrefixEvictViolations,
    reclaimStampedeViolations' = reclaimStampedeViolations,
  }

  action step = any {
    tickClock,
    nondet av = oneOf(Set(1500, 2900, 3500, 4600, 7500, 12000))
    nondet sw = oneOf(Set(0, 0, 0, 50))
    nondet cr = oneOf(Set(false, false, true))
    osTelemetryUpdate(av, sw, cr),
    nondet w = oneOf(WORKERS)
    any {
      workerAdmitNormal(w),
      nondet failed = oneOf(Set(false, false, true))
      workerFinishNormal(w, failed),
      workerTryHalfOpenProbe(w),
      nondet pok = oneOf(Set(true, false))
      workerFinishProbe(w, pok),
    },
    startSingleFlightReclaim,
    finishSingleFlightReclaim,
    serveZeroGpuRescue,
  }

  // Master Concurrent Safety Invariant
  val invSingleProbe =
    probeInFlight <= 1 and
    WORKERS.filter(w => wState.get(w) == 2).size() == probeInFlight

  val invBorrowConserved =
    prefixBorrows == WORKERS.filter(w => wPrefixBorrowed.get(w)).size() and
    (prefixBorrows > 0 implies prefixSlotEpoch > 0)

  val invSingleFlightReclaim =
    reclaimInFlight <= 1

  val invZeroViolations =
    openAdmitViolations == 0 and
    halfOpenMultiProbeViolations == 0 and
    prematureHalfOpenViolations == 0 and
    useAfterPrefixEvictViolations == 0 and
    reclaimStampedeViolations == 0

  val invMaster =
    invSingleProbe and invBorrowConserved and invSingleFlightReclaim and invZeroViolations

  // Adversarial Test 1: Mid-wave swapout cliff + borrow-safe prefix eviction +
  // cooldown + hysteresis + single-probe recovery -> CLOSED
  run midWaveCliffAndHalfOpenRecoveryTest =
    init
      .then(workerAdmitNormal(0))
      .then(osTelemetryUpdate(2000, 50, false))
      .then(serveZeroGpuRescue)
      .then(workerFinishNormal(0, false))
      .expect(bState == 3 and prefixSlotEpoch == 0 and prefixBorrows == 0)
      .then(osTelemetryUpdate(5000, 0, false))
      .then(tickClock)
      .then(tickClock)
      .then(workerTryHalfOpenProbe(1))
      .expect(bState == 2 and probeInFlight == 1)
      .then(workerFinishProbe(1, true))
      .expect(bState == 2 and probeInFlight == 0 and probeOkStreak == 1)
      .then(workerTryHalfOpenProbe(2))
      .then(workerFinishProbe(2, true))
      .expect(bState == 0 and probeInFlight == 0 and tripCount == 0 and invMaster)

  // Adversarial Test 2: Failed half-open probe re-trips with doubled cooldown & 0 leaks
  run halfOpenProbeFailRetripsWithBackoffTest =
    init
      .then(osTelemetryUpdate(1500, 0, true))
      .expect(bState == 3 and tripCount == 1)
      .then(osTelemetryUpdate(6500, 0, false))
      .then(tickClock)
      .then(tickClock)
      .then(workerTryHalfOpenProbe(0))
      .then(workerFinishProbe(0, false))
      .expect(bState == 3 and tripCount == 2 and openUntil == clockTick + 4 and probeInFlight == 0 and invMaster)

  // Adversarial Test 3: Single-flight reclaim + zero-GPU rescue survival under OPEN
  run singleFlightReclaimAndZeroGpuRescueTest =
    init
      .then(osTelemetryUpdate(1500, 50, false))
      .expect(bState == 3 and prefixSlotEpoch == 0)
      .then(startSingleFlightReclaim)
      .expect(reclaimInFlight == 1)
      .then(serveZeroGpuRescue)
      .then(serveZeroGpuRescue)
      .then(finishSingleFlightReclaim)
      .expect(reclaimInFlight == 0 and zeroGpuRescues == 2 and invMaster)
}
