// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint Specification for:
//   1. Residency Circuit Breaker Birth Seeding (no false-trip on pre-birth
//      model-open allocation burn delta; fail-closed on real low RAM / swap / kcrit).
//   2. Open-Breaker Host Telemetry Refresh before turn admission denial.
//   3. Fail-Closed HTTP SSE Header Framing (no silent empty 200 OK on prefill error;
//      no raw HTTP 500 corruption after SSE headers are already on the wire).
//   4. Unified AOT Serving Binary Freshness Gate.
//
// Companion SSOT: `std/algorithms/breaker-birth-and-sse-framing-policy.ss`
// Companion Lean: `dev/proofs/lean/BreakerBirthAndSseFramingSafety.lean`

module breaker_birth_and_sse_framing_spec {
  pure val R_TRIP_MIB: int = 3046
  pure val SWAP_TRIP: int = 64
  pure val PAGE_TRIP: int = 64
  pure val BURN_TRIP: int = 1024

  // Pure mirrors of `std/algorithms/breaker-birth-and-sse-framing-policy.ss`
  pure def effectiveBurnRate(rawBurn: int, isBirthSeed: bool): int =
    if (isBirthSeed) 0
    else if (rawBurn < 0) 0
    else rawBurn

  pure def birthAdmitsHealthy(availMib: int, swapRate: int, pageRate: int, kernelCrit: bool): bool =
    availMib >= R_TRIP_MIB and swapRate < SWAP_TRIP and pageRate < PAGE_TRIP and not(kernelCrit)

  pure def shouldRefreshOpenBreaker(isOpen: bool): bool =
    isOpen

  // Event kinds: 0=pre-open, 1=token, 2=error, 3=done
  // Actions:
  //   0=defer-headers, 1=send-200-and-chunk, 2=send-chunk,
  //   3=send-http-500-json, 4=send-sse-error-and-done,
  //   5=send-200-empty-done, 6=send-final-and-done
  pure def sseHeaderAction(headersSent: bool, eventKind: int): int =
    if (eventKind == 0) 0
    else if (eventKind == 1) (if (headersSent) 2 else 1)
    else if (eventKind == 2) (if (headersSent) 4 else 3)
    else if (eventKind == 3) (if (headersSent) 6 else 5)
    else (if (headersSent) 4 else 3)

  pure def aotBinStale(binMtime: int, maxDepMtime: int): bool =
    maxDepMtime > binMtime

  // State variables
  var birthSeq: int
  var lastRawBurn: int
  var lastIsBirth: bool
  var lastEffBurn: int
  var lastAvailMib: int
  var lastSwapRate: int
  var lastPageRate: int
  var lastKernelCrit: bool
  var lastBirthAdmitted: bool

  var refreshSeq: int
  var lastBreakerOpen: bool
  var lastDidRefresh: bool

  var sseSeq: int
  var lastHeadersSent: bool
  var lastEventKind: int
  var lastSseAction: int

  var aotSeq: int
  var lastBinMtime: int
  var lastDepMtime: int
  var lastAotStale: bool

  // Reachability counters
  var healthyBirths: int
  var crisisBirthRejects: int
  var runtimeBurnTrips: int
  var openRefreshes: int
  var preHeaderErrors500: int
  var postHeaderSseErrors: int
  var cleanFirstTokens: int
  var staleAotDetections: int

  // Safety violation counters (must stay strictly 0)
  var birthFalseTrips: int
  var birthFailOpens: int
  var openWedgeCount: int
  var silentEmpty200Errors: int
  var corruptPostHeader500s: int
  var missedStaleAotCount: int

  action init = all {
    birthSeq' = 0,
    lastRawBurn' = 0,
    lastIsBirth' = true,
    lastEffBurn' = 0,
    lastAvailMib' = 11257,
    lastSwapRate' = 0,
    lastPageRate' = 0,
    lastKernelCrit' = false,
    lastBirthAdmitted' = true,

    refreshSeq' = 0,
    lastBreakerOpen' = false,
    lastDidRefresh' = false,

    sseSeq' = 0,
    lastHeadersSent' = false,
    lastEventKind' = 0,
    lastSseAction' = 0,

    aotSeq' = 0,
    lastBinMtime' = 1000,
    lastDepMtime' = 1000,
    lastAotStale' = false,

    healthyBirths' = 0,
    crisisBirthRejects' = 0,
    runtimeBurnTrips' = 0,
    openRefreshes' = 0,
    preHeaderErrors500' = 0,
    postHeaderSseErrors' = 0,
    cleanFirstTokens' = 0,
    staleAotDetections' = 0,

    birthFalseTrips' = 0,
    birthFailOpens' = 0,
    openWedgeCount' = 0,
    silentEmpty200Errors' = 0,
    corruptPostHeader500s' = 0,
    missedStaleAotCount' = 0,
  }

  action stepBirthOrRuntime(rawBurn: int, isBirth: bool, availMib: int, swapRate: int, pageRate: int, kcrit: bool): bool = {
    val effB = effectiveBurnRate(rawBurn, isBirth)
    val healthyHost = birthAdmitsHealthy(availMib, swapRate, pageRate, kcrit)
    val tripped = (not(healthyHost)) or (effB >= BURN_TRIP)
    val falseTrip = isBirth and healthyHost and tripped
    val failOpen = (not(healthyHost)) and (not(tripped))
    all {
      birthSeq' = birthSeq + 1,
      lastRawBurn' = rawBurn,
      lastIsBirth' = isBirth,
      lastEffBurn' = effB,
      lastAvailMib' = availMib,
      lastSwapRate' = swapRate,
      lastPageRate' = pageRate,
      lastKernelCrit' = kcrit,
      lastBirthAdmitted' = healthyHost,
      healthyBirths' = healthyBirths + (if (isBirth and healthyHost and not(tripped)) 1 else 0),
      crisisBirthRejects' = crisisBirthRejects + (if (isBirth and not(healthyHost) and tripped) 1 else 0),
      runtimeBurnTrips' = runtimeBurnTrips + (if ((not(isBirth)) and rawBurn >= BURN_TRIP and tripped) 1 else 0),
      birthFalseTrips' = birthFalseTrips + (if (falseTrip) 1 else 0),
      birthFailOpens' = birthFailOpens + (if (failOpen) 1 else 0),
      refreshSeq' = refreshSeq, lastBreakerOpen' = lastBreakerOpen, lastDidRefresh' = lastDidRefresh,
      sseSeq' = sseSeq, lastHeadersSent' = lastHeadersSent, lastEventKind' = lastEventKind, lastSseAction' = lastSseAction,
      aotSeq' = aotSeq, lastBinMtime' = lastBinMtime, lastDepMtime' = lastDepMtime, lastAotStale' = lastAotStale,
      openRefreshes' = openRefreshes, preHeaderErrors500' = preHeaderErrors500,
      postHeaderSseErrors' = postHeaderSseErrors, cleanFirstTokens' = cleanFirstTokens,
      staleAotDetections' = staleAotDetections, openWedgeCount' = openWedgeCount,
      silentEmpty200Errors' = silentEmpty200Errors, corruptPostHeader500s' = corruptPostHeader500s,
      missedStaleAotCount' = missedStaleAotCount,
    }
  }

  action stepCheckOpenRefresh(isOpen: bool): bool = {
    val didRef = shouldRefreshOpenBreaker(isOpen)
    val wedged = isOpen and not(didRef)
    all {
      refreshSeq' = refreshSeq + 1,
      lastBreakerOpen' = isOpen,
      lastDidRefresh' = didRef,
      openRefreshes' = openRefreshes + (if (didRef) 1 else 0),
      openWedgeCount' = openWedgeCount + (if (wedged) 1 else 0),
      birthSeq' = birthSeq, lastRawBurn' = lastRawBurn, lastIsBirth' = lastIsBirth,
      lastEffBurn' = lastEffBurn, lastAvailMib' = lastAvailMib, lastSwapRate' = lastSwapRate,
      lastPageRate' = lastPageRate, lastKernelCrit' = lastKernelCrit, lastBirthAdmitted' = lastBirthAdmitted,
      sseSeq' = sseSeq, lastHeadersSent' = lastHeadersSent, lastEventKind' = lastEventKind, lastSseAction' = lastSseAction,
      aotSeq' = aotSeq, lastBinMtime' = lastBinMtime, lastDepMtime' = lastDepMtime, lastAotStale' = lastAotStale,
      healthyBirths' = healthyBirths, crisisBirthRejects' = crisisBirthRejects, runtimeBurnTrips' = runtimeBurnTrips,
      preHeaderErrors500' = preHeaderErrors500, postHeaderSseErrors' = postHeaderSseErrors,
      cleanFirstTokens' = cleanFirstTokens, staleAotDetections' = staleAotDetections,
      birthFalseTrips' = birthFalseTrips, birthFailOpens' = birthFailOpens,
      silentEmpty200Errors' = silentEmpty200Errors, corruptPostHeader500s' = corruptPostHeader500s,
      missedStaleAotCount' = missedStaleAotCount,
    }
  }

  action stepSseFrame(headersSent: bool, eventKind: int): bool = {
    val act = sseHeaderAction(headersSent, eventKind)
    val silent200 = (eventKind == 2 and not(headersSent) and act != 3) or (eventKind == 0 and act != 0)
    val corrupt500 = eventKind == 2 and headersSent and act != 4
    all {
      sseSeq' = sseSeq + 1,
      lastHeadersSent' = headersSent,
      lastEventKind' = eventKind,
      lastSseAction' = act,
      preHeaderErrors500' = preHeaderErrors500 + (if (eventKind == 2 and not(headersSent) and act == 3) 1 else 0),
      postHeaderSseErrors' = postHeaderSseErrors + (if (eventKind == 2 and headersSent and act == 4) 1 else 0),
      cleanFirstTokens' = cleanFirstTokens + (if (eventKind == 1 and not(headersSent) and act == 1) 1 else 0),
      silentEmpty200Errors' = silentEmpty200Errors + (if (silent200) 1 else 0),
      corruptPostHeader500s' = corruptPostHeader500s + (if (corrupt500) 1 else 0),
      birthSeq' = birthSeq, lastRawBurn' = lastRawBurn, lastIsBirth' = lastIsBirth,
      lastEffBurn' = lastEffBurn, lastAvailMib' = lastAvailMib, lastSwapRate' = lastSwapRate,
      lastPageRate' = lastPageRate, lastKernelCrit' = lastKernelCrit, lastBirthAdmitted' = lastBirthAdmitted,
      refreshSeq' = refreshSeq, lastBreakerOpen' = lastBreakerOpen, lastDidRefresh' = lastDidRefresh,
      aotSeq' = aotSeq, lastBinMtime' = lastBinMtime, lastDepMtime' = lastDepMtime, lastAotStale' = lastAotStale,
      healthyBirths' = healthyBirths, crisisBirthRejects' = crisisBirthRejects,
      runtimeBurnTrips' = runtimeBurnTrips, openRefreshes' = openRefreshes,
      staleAotDetections' = staleAotDetections, birthFalseTrips' = birthFalseTrips,
      birthFailOpens' = birthFailOpens, openWedgeCount' = openWedgeCount,
      missedStaleAotCount' = missedStaleAotCount,
    }
  }

  action stepAotFreshness(binMtime: int, depMtime: int): bool = {
    val stale = aotBinStale(binMtime, depMtime)
    val missed = (depMtime > binMtime) and not(stale)
    all {
      aotSeq' = aotSeq + 1,
      lastBinMtime' = binMtime,
      lastDepMtime' = depMtime,
      lastAotStale' = stale,
      staleAotDetections' = staleAotDetections + (if (stale) 1 else 0),
      missedStaleAotCount' = missedStaleAotCount + (if (missed) 1 else 0),
      birthSeq' = birthSeq, lastRawBurn' = lastRawBurn, lastIsBirth' = lastIsBirth,
      lastEffBurn' = lastEffBurn, lastAvailMib' = lastAvailMib, lastSwapRate' = lastSwapRate,
      lastPageRate' = lastPageRate, lastKernelCrit' = lastKernelCrit, lastBirthAdmitted' = lastBirthAdmitted,
      refreshSeq' = refreshSeq, lastBreakerOpen' = lastBreakerOpen, lastDidRefresh' = lastDidRefresh,
      sseSeq' = sseSeq, lastHeadersSent' = lastHeadersSent, lastEventKind' = lastEventKind, lastSseAction' = lastSseAction,
      healthyBirths' = healthyBirths, crisisBirthRejects' = crisisBirthRejects,
      runtimeBurnTrips' = runtimeBurnTrips, openRefreshes' = openRefreshes,
      preHeaderErrors500' = preHeaderErrors500, postHeaderSseErrors' = postHeaderSseErrors,
      cleanFirstTokens' = cleanFirstTokens, birthFalseTrips' = birthFalseTrips,
      birthFailOpens' = birthFailOpens, openWedgeCount' = openWedgeCount,
      silentEmpty200Errors' = silentEmpty200Errors, corruptPostHeader500s' = corruptPostHeader500s,
    }
  }

  action stepSafe = any {
    nondet rawBurn = oneOf(Set(0, 906, 1400, 2048))
    nondet isBirth = oneOf(Set(true, false))
    nondet availMib = oneOf(Set(2000, 3046, 11257, 22000))
    nondet swapRate = oneOf(Set(0, 128))
    nondet pageRate = oneOf(Set(0, 128))
    nondet kcrit = oneOf(Set(false, true))
    stepBirthOrRuntime(rawBurn, isBirth, availMib, swapRate, pageRate, kcrit),

    nondet isOpen = oneOf(Set(true, false))
    stepCheckOpenRefresh(isOpen),

    nondet headersSent = oneOf(Set(false, true))
    nondet eventKind = oneOf(Set(0, 1, 2, 3))
    stepSseFrame(headersSent, eventKind),

    nondet binMtime = oneOf(Set(1000, 2000))
    nondet depMtime = oneOf(Set(1000, 2500))
    stepAotFreshness(binMtime, depMtime),
  }

  action step = stepSafe

  val invNoBirthFalseTrip = birthFalseTrips == 0
  val invNoBirthFailOpen = birthFailOpens == 0
  val invNoOpenWedge = openWedgeCount == 0
  val invNoSilentEmpty200 = silentEmpty200Errors == 0
  val invNoCorruptPostHeader500 = corruptPostHeader500s == 0
  val invNoMissedStaleAot = missedStaleAotCount == 0

  val invAll = and {
    invNoBirthFalseTrip,
    invNoBirthFailOpen,
    invNoOpenWedge,
    invNoSilentEmpty200,
    invNoCorruptPostHeader500,
    invNoMissedStaleAot,
  }
}
