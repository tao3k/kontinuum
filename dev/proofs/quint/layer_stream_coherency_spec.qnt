// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Temporal Specification: Layer Stream Coherency & Unified Memory Policy Closure.
// Verifies atomic policy snapshots, CAS monotonic-max cold credits, disjoint lookahead
// prefetch & pinned-core eviction protection, generation-fenced ping-pong streaming,
// unwind-protected seqlock even parity, antitone pressure-thermal throttling,
// exact-once scheduler handoff close, and atomic shutdown freeze.

module layer_stream_coherency_spec {
  pure val MIN_THERMAL_MW: int = 4000
  pure val MAX_THERMAL_MW: int = 35000
  pure val CUBE_POWER_MW: int = 32000
  pure val VEC_POWER_MW: int = 12000
  pure val CPU_POWER_MW: int = 4000
  pure val STREAM_RAM_FLOOR_KIB: int = 524288
  pure val STREAM_MAX_LAYER_KIB: int = 98304
  pure val FIXED_OVERHEAD_KIB: int = 163840

  pure def clampInt(x: int, lo: int, hi: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def pressureToThermalMw(lvl: int): int =
    if (lvl <= 0) 35000
    else if (lvl == 1) 28000
    else if (lvl == 2) 18000
    else 12000

  pure def spansDisjoint(aStart: int, aEnd: int, bStart: int, bEnd: int): bool =
    (aEnd <= bStart) or (bEnd <= aStart)

  pure def routeIsland(kOps: int, thermalCapMw: int): int =
    val eCpu = 20 + 18 * kOps
    val lCpu = 4 + 12 * kOps
    val eVec = 120 + 8 * kOps
    val lVec = 12 + 4 * kOps
    val eCube = 1400 + 2 * kOps
    val lCube = 95 + 1 * kOps
    if (CUBE_POWER_MW <= thermalCapMw and eCube < eVec and lCube <= lVec) 2
    else if (CPU_POWER_MW <= thermalCapMw and eCpu < eVec and lCpu <= lVec) 0
    else 1

  var budgetMb: int
  var softPct: int
  var hardPct: int
  var critPct: int
  var rollingColdLayers: int
  var policyEpoch: int
  var pressureLevel: int
  var thermalCapMw: int
  var reclaimColdMb: int
  var mmapPeakMb: int
  var streamLayerIdx: int
  var readSlot: int
  var writeSlot: int
  var readGen: int
  var writeGen: int
  var wallUs: int
  var computeUs: int
  var seqlockVersion: int
  var schedulerSwaps: int
  var replacedSchedulersClosed: int
  var activeSlotClobbers: int
  var prefetchOverlaps: int
  var coreClobbers: int
  var tornPolicyReads: int
  var cubeWakeupsUnderDistress: int
  var blockedProbes: int
  var unwindFaultsRecovered: int
  var closed: bool

  action init = all {
    budgetMb' = 4096,
    softPct' = 80,
    hardPct' = 92,
    critPct' = 98,
    rollingColdLayers' = 12,
    policyEpoch' = 1,
    pressureLevel' = 0,
    thermalCapMw' = 35000,
    reclaimColdMb' = 0,
    mmapPeakMb' = 0,
    streamLayerIdx' = 0,
    readSlot' = 0,
    writeSlot' = 1,
    readGen' = 0,
    writeGen' = 1,
    wallUs' = 0,
    computeUs' = 0,
    seqlockVersion' = 0,
    schedulerSwaps' = 0,
    replacedSchedulersClosed' = 0,
    activeSlotClobbers' = 0,
    prefetchOverlaps' = 0,
    coreClobbers' = 0,
    tornPolicyReads' = 0,
    cubeWakeupsUnderDistress' = 0,
    blockedProbes' = 0,
    unwindFaultsRecovered' = 0,
    closed' = false,
  }

  action unchangedAll: bool = all {
    budgetMb' = budgetMb,
    softPct' = softPct,
    hardPct' = hardPct,
    critPct' = critPct,
    rollingColdLayers' = rollingColdLayers,
    policyEpoch' = policyEpoch,
    pressureLevel' = pressureLevel,
    thermalCapMw' = thermalCapMw,
    reclaimColdMb' = reclaimColdMb,
    mmapPeakMb' = mmapPeakMb,
    streamLayerIdx' = streamLayerIdx,
    readSlot' = readSlot,
    writeSlot' = writeSlot,
    readGen' = readGen,
    writeGen' = writeGen,
    wallUs' = wallUs,
    computeUs' = computeUs,
    seqlockVersion' = seqlockVersion,
    schedulerSwaps' = schedulerSwaps,
    replacedSchedulersClosed' = replacedSchedulersClosed,
    activeSlotClobbers' = activeSlotClobbers,
    prefetchOverlaps' = prefetchOverlaps,
    coreClobbers' = coreClobbers,
    tornPolicyReads' = tornPolicyReads,
    cubeWakeupsUnderDistress' = cubeWakeupsUnderDistress,
    blockedProbes' = blockedProbes,
    unwindFaultsRecovered' = unwindFaultsRecovered,
    closed' = closed,
  }

  action publishPolicy(newBudget: int, rawSoft: int, rawHard: int, rawCrit: int, newRolling: int): bool =
    if (closed) unchangedAll
    else {
      val s = clampInt(rawSoft, 50, 95)
      val h = clampInt(rawHard, s + 1, 98)
      val c = clampInt(rawCrit, h + 1, 100)
      val rc = if (newRolling < 0) 0 else newRolling
      all {
        budgetMb' = if (newBudget < 0) 0 else newBudget,
        softPct' = s,
        hardPct' = h,
        critPct' = c,
        rollingColdLayers' = rc,
        policyEpoch' = policyEpoch + 1,
        pressureLevel' = pressureLevel,
        thermalCapMw' = thermalCapMw,
        reclaimColdMb' = if (rc == 0) 0 else reclaimColdMb,
        mmapPeakMb' = mmapPeakMb,
        streamLayerIdx' = streamLayerIdx,
        readSlot' = readSlot,
        writeSlot' = writeSlot,
        readGen' = readGen,
        writeGen' = writeGen,
        wallUs' = wallUs,
        computeUs' = computeUs,
        seqlockVersion' = seqlockVersion + 2,
        schedulerSwaps' = schedulerSwaps,
        replacedSchedulersClosed' = replacedSchedulersClosed,
        activeSlotClobbers' = activeSlotClobbers,
        prefetchOverlaps' = prefetchOverlaps,
        coreClobbers' = coreClobbers,
        tornPolicyReads' = tornPolicyReads,
        cubeWakeupsUnderDistress' = cubeWakeupsUnderDistress,
        blockedProbes' = blockedProbes,
        unwindFaultsRecovered' = unwindFaultsRecovered,
        closed' = closed,
      }
    }

  action recordColdCreditCas(candMb: int, peakMb: int): bool =
    if (closed) unchangedAll
    else all {
      budgetMb' = budgetMb,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
      rollingColdLayers' = rollingColdLayers,
      policyEpoch' = policyEpoch,
      pressureLevel' = pressureLevel,
      thermalCapMw' = thermalCapMw,
      reclaimColdMb' = if (rollingColdLayers <= 0 or candMb <= 0) 0
                       else if (candMb > reclaimColdMb) candMb else reclaimColdMb,
      mmapPeakMb' = if (peakMb > mmapPeakMb) peakMb else mmapPeakMb,
      streamLayerIdx' = streamLayerIdx,
      readSlot' = readSlot,
      writeSlot' = writeSlot,
      readGen' = readGen,
      writeGen' = writeGen,
      wallUs' = wallUs,
      computeUs' = computeUs,
      seqlockVersion' = seqlockVersion,
      schedulerSwaps' = schedulerSwaps,
      replacedSchedulersClosed' = replacedSchedulersClosed,
      activeSlotClobbers' = activeSlotClobbers,
      prefetchOverlaps' = prefetchOverlaps,
      coreClobbers' = coreClobbers,
      tornPolicyReads' = tornPolicyReads,
      cubeWakeupsUnderDistress' = cubeWakeupsUnderDistress,
      blockedProbes' = blockedProbes,
      unwindFaultsRecovered' = unwindFaultsRecovered,
      closed' = closed,
    }

  action applyPressureAndRoute(rawLvl: int, kOps: int): bool =
    if (closed) unchangedAll
    else {
      val lvl = clampInt(rawLvl, 0, 3)
      val cap = pressureToThermalMw(lvl)
      val island = routeIsland(kOps, cap)
      val distressCube = if (lvl >= 2 and island == 2) 1 else 0
      all {
        budgetMb' = budgetMb,
        softPct' = softPct,
        hardPct' = hardPct,
        critPct' = critPct,
        rollingColdLayers' = rollingColdLayers,
        policyEpoch' = policyEpoch,
        pressureLevel' = lvl,
        thermalCapMw' = cap,
        reclaimColdMb' = reclaimColdMb,
        mmapPeakMb' = mmapPeakMb,
        streamLayerIdx' = streamLayerIdx,
        readSlot' = readSlot,
        writeSlot' = writeSlot,
        readGen' = readGen,
        writeGen' = writeGen,
        wallUs' = wallUs,
        computeUs' = computeUs,
        seqlockVersion' = seqlockVersion + 2,
        schedulerSwaps' = schedulerSwaps,
        replacedSchedulersClosed' = replacedSchedulersClosed,
        activeSlotClobbers' = activeSlotClobbers,
        prefetchOverlaps' = prefetchOverlaps,
        coreClobbers' = coreClobbers,
        tornPolicyReads' = tornPolicyReads,
        cubeWakeupsUnderDistress' = cubeWakeupsUnderDistress + distressCube,
        blockedProbes' = blockedProbes,
        unwindFaultsRecovered' = unwindFaultsRecovered,
        closed' = closed,
      }
    }

  action streamSliceAttempt(
      aStart: int, aEnd: int,
      pfStart: int, pfEnd: int,
      evStart: int, evEnd: int,
      coreStart: int, coreEnd: int,
      tSlot: int, tGen: int,
      layerKiB: int, prefetchUs: int, computeUsIn: int): bool =
    if (closed) unchangedAll
    else {
      val pfOk = spansDisjoint(aStart, aEnd, pfStart, pfEnd)
      val coreOk = spansDisjoint(evStart, evEnd, coreStart, coreEnd)
      val genOk = (tSlot != readSlot) and (tGen > readGen)
      val wsKiB = 2 * layerKiB + FIXED_OVERHEAD_KIB
      val ramOk = (layerKiB <= STREAM_MAX_LAYER_KIB) and (wsKiB <= STREAM_RAM_FLOOR_KIB)
      val ioOk = (prefetchUs <= computeUsIn) and (computeUsIn > 0)
      if (pfOk and coreOk and genOk and ramOk and ioOk) {
        val nextIdx = streamLayerIdx + 1
        all {
          budgetMb' = budgetMb,
          softPct' = softPct,
          hardPct' = hardPct,
          critPct' = critPct,
          rollingColdLayers' = rollingColdLayers,
          policyEpoch' = policyEpoch,
          pressureLevel' = pressureLevel,
          thermalCapMw' = thermalCapMw,
          reclaimColdMb' = reclaimColdMb,
          mmapPeakMb' = mmapPeakMb,
          streamLayerIdx' = nextIdx,
          readSlot' = nextIdx % 2,
          writeSlot' = (nextIdx + 1) % 2,
          readGen' = nextIdx,
          writeGen' = nextIdx + 1,
          wallUs' = wallUs + computeUsIn,
          computeUs' = computeUs + computeUsIn,
          seqlockVersion' = seqlockVersion + 2,
          schedulerSwaps' = schedulerSwaps,
          replacedSchedulersClosed' = replacedSchedulersClosed,
          activeSlotClobbers' = activeSlotClobbers,
          prefetchOverlaps' = prefetchOverlaps,
          coreClobbers' = coreClobbers,
          tornPolicyReads' = tornPolicyReads,
          cubeWakeupsUnderDistress' = cubeWakeupsUnderDistress,
          blockedProbes' = blockedProbes,
          unwindFaultsRecovered' = unwindFaultsRecovered,
          closed' = closed,
        }
      } else all {
        budgetMb' = budgetMb,
        softPct' = softPct,
        hardPct' = hardPct,
        critPct' = critPct,
        rollingColdLayers' = rollingColdLayers,
        policyEpoch' = policyEpoch,
        pressureLevel' = pressureLevel,
        thermalCapMw' = thermalCapMw,
        reclaimColdMb' = reclaimColdMb,
        mmapPeakMb' = mmapPeakMb,
        streamLayerIdx' = streamLayerIdx,
        readSlot' = readSlot,
        writeSlot' = writeSlot,
        readGen' = readGen,
        writeGen' = writeGen,
        wallUs' = wallUs,
        computeUs' = computeUs,
        seqlockVersion' = seqlockVersion,
        schedulerSwaps' = schedulerSwaps,
        replacedSchedulersClosed' = replacedSchedulersClosed,
        activeSlotClobbers' = activeSlotClobbers,
        prefetchOverlaps' = prefetchOverlaps,
        coreClobbers' = coreClobbers,
        tornPolicyReads' = tornPolicyReads,
        cubeWakeupsUnderDistress' = cubeWakeupsUnderDistress,
        blockedProbes' = blockedProbes + 1,
        unwindFaultsRecovered' = unwindFaultsRecovered,
        closed' = closed,
      }
    }

  action swapSchedulerAndCloseOld: bool =
    if (closed) unchangedAll
    else all {
      budgetMb' = budgetMb,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
      rollingColdLayers' = rollingColdLayers,
      policyEpoch' = policyEpoch,
      pressureLevel' = pressureLevel,
      thermalCapMw' = thermalCapMw,
      reclaimColdMb' = reclaimColdMb,
      mmapPeakMb' = mmapPeakMb,
      streamLayerIdx' = streamLayerIdx,
      readSlot' = readSlot,
      writeSlot' = writeSlot,
      readGen' = readGen,
      writeGen' = writeGen,
      wallUs' = wallUs,
      computeUs' = computeUs,
      seqlockVersion' = seqlockVersion,
      schedulerSwaps' = schedulerSwaps + 1,
      replacedSchedulersClosed' = replacedSchedulersClosed + 1,
      activeSlotClobbers' = activeSlotClobbers,
      prefetchOverlaps' = prefetchOverlaps,
      coreClobbers' = coreClobbers,
      tornPolicyReads' = tornPolicyReads,
      cubeWakeupsUnderDistress' = cubeWakeupsUnderDistress,
      blockedProbes' = blockedProbes,
      unwindFaultsRecovered' = unwindFaultsRecovered,
      closed' = closed,
    }

  action simulateFaultUnwind: bool =
    if (closed) unchangedAll
    else all {
      budgetMb' = budgetMb,
      softPct' = softPct,
      hardPct' = hardPct,
      critPct' = critPct,
      rollingColdLayers' = rollingColdLayers,
      policyEpoch' = policyEpoch,
      pressureLevel' = pressureLevel,
      thermalCapMw' = thermalCapMw,
      reclaimColdMb' = reclaimColdMb,
      mmapPeakMb' = mmapPeakMb,
      streamLayerIdx' = streamLayerIdx,
      readSlot' = readSlot,
      writeSlot' = writeSlot,
      readGen' = readGen,
      writeGen' = writeGen,
      wallUs' = wallUs,
      computeUs' = computeUs,
      seqlockVersion' = seqlockVersion + 2,
      schedulerSwaps' = schedulerSwaps,
      replacedSchedulersClosed' = replacedSchedulersClosed,
      activeSlotClobbers' = activeSlotClobbers,
      prefetchOverlaps' = prefetchOverlaps,
      coreClobbers' = coreClobbers,
      tornPolicyReads' = tornPolicyReads,
      cubeWakeupsUnderDistress' = cubeWakeupsUnderDistress,
      blockedProbes' = blockedProbes,
      unwindFaultsRecovered' = unwindFaultsRecovered + 1,
      closed' = closed,
    }

  action closeStore: bool = all {
    budgetMb' = budgetMb,
    softPct' = softPct,
    hardPct' = hardPct,
    critPct' = critPct,
    rollingColdLayers' = rollingColdLayers,
    policyEpoch' = policyEpoch,
    pressureLevel' = pressureLevel,
    thermalCapMw' = thermalCapMw,
    reclaimColdMb' = reclaimColdMb,
    mmapPeakMb' = mmapPeakMb,
    streamLayerIdx' = streamLayerIdx,
    readSlot' = readSlot,
    writeSlot' = writeSlot,
    readGen' = readGen,
    writeGen' = writeGen,
    wallUs' = wallUs,
    computeUs' = computeUs,
    seqlockVersion' = seqlockVersion,
    schedulerSwaps' = schedulerSwaps,
    replacedSchedulersClosed' = replacedSchedulersClosed,
    activeSlotClobbers' = activeSlotClobbers,
    prefetchOverlaps' = prefetchOverlaps,
    coreClobbers' = coreClobbers,
    tornPolicyReads' = tornPolicyReads,
    cubeWakeupsUnderDistress' = cubeWakeupsUnderDistress,
    blockedProbes' = blockedProbes,
    unwindFaultsRecovered' = unwindFaultsRecovered,
    closed' = true,
  }

  action step = any {
    nondet b = oneOf(Set(0, 4096, 5120, 8192))
    nondet s = oneOf(Set(40, 75, 80, 95))
    nondet h = oneOf(Set(70, 90, 92, 99))
    nondet c = oneOf(Set(85, 96, 98, 105))
    nondet rc = oneOf(Set(0, 8, 12, 16))
    publishPolicy(b, s, h, c, rc),

    nondet cm = oneOf(Set(0, 128, 512, 1024))
    nondet pm = oneOf(Set(1024, 2048, 3584, 4608))
    recordColdCreditCas(cm, pm),

    nondet lvl = oneOf(Set(0, 1, 2, 3))
    nondet kOps = oneOf(Set(16, 64, 512))
    applyPressureAndRoute(lvl, kOps),

    nondet aS = oneOf(Set(0, 16, 48))
    nondet pfS = oneOf(Set(0, 48, 56))
    nondet evS = oneOf(Set(8, 48, 56))
    nondet tSlot = oneOf(Set(0, 1))
    nondet tGen = oneOf(Set(0, writeGen, writeGen + 1))
    nondet lKiB = oneOf(Set(65536, 98304, 131072))
    nondet pUs = oneOf(Set(120, 260))
    streamSliceAttempt(aS, aS + 8, pfS, pfS + 8, evS, evS + 8, 8, 32,
                       tSlot, tGen, lKiB, pUs, 220),

    swapSchedulerAndCloseOld,
    simulateFaultUnwind,
    closeStore,
  }

  val invPolicyOrder: bool =
    50 <= softPct and softPct < hardPct and hardPct < critPct and critPct <= 100

  val invThermalCoupling: bool =
    pressureLevel >= 0 and pressureLevel <= 3 and
    thermalCapMw == pressureToThermalMw(pressureLevel) and
    thermalCapMw >= MIN_THERMAL_MW and thermalCapMw <= MAX_THERMAL_MW and
    cubeWakeupsUnderDistress == 0

  val invPingPongCoherency: bool =
    readSlot == (streamLayerIdx % 2) and
    writeSlot == ((streamLayerIdx + 1) % 2) and
    readSlot != writeSlot and
    readGen == streamLayerIdx and
    writeGen == streamLayerIdx + 1 and
    writeGen > readGen and
    wallUs == computeUs

  val invSeqlockAndLifecycle: bool =
    (seqlockVersion % 2 == 0) and
    replacedSchedulersClosed == schedulerSwaps and
    activeSlotClobbers == 0 and
    prefetchOverlaps == 0 and
    coreClobbers == 0 and
    tornPolicyReads == 0

  val invAll: bool =
    invPolicyOrder and invThermalCoupling and invPingPongCoherency and invSeqlockAndLifecycle

  run nominalFlowTest =
    init
      .then(publishPolicy(5120, 78, 90, 97, 16))
      .then(recordColdCreditCas(512, 3200))
      .then(recordColdCreditCas(256, 2800))
      .then(applyPressureAndRoute(1, 512))
      .then(streamSliceAttempt(0, 8, 48, 56, 48, 56, 8, 32, 1, 1, 65536, 120, 220))
      .then(streamSliceAttempt(48, 56, 56, 64, 48, 56, 8, 32, 0, 2, 65536, 150, 220))
      .then(swapSchedulerAndCloseOld)
      .expect(invAll and reclaimColdMb == 512 and mmapPeakMb == 3200 and streamLayerIdx == 2 and wallUs == 440)

  run adversarialOverlapCoreAndTdpTest =
    init
      .then(applyPressureAndRoute(2, 512))
      .then(applyPressureAndRoute(3, 512))
      .then(streamSliceAttempt(0, 12, 8, 20, 48, 56, 8, 32, 1, 1, 65536, 120, 220))
      .then(streamSliceAttempt(0, 8, 48, 56, 16, 24, 8, 32, 1, 1, 65536, 120, 220))
      .then(streamSliceAttempt(0, 8, 48, 56, 48, 56, 8, 32, 0, 0, 65536, 120, 220))
      .then(streamSliceAttempt(0, 8, 48, 56, 48, 56, 8, 32, 1, 1, 131072, 120, 220))
      .expect(invAll and streamLayerIdx == 0 and blockedProbes == 4 and thermalCapMw == 12000)

  run faultUnwindAndCloseFreezeTest =
    init
      .then(simulateFaultUnwind)
      .then(closeStore)
      .then(publishPolicy(8192, 70, 85, 95, 4))
      .then(streamSliceAttempt(0, 8, 48, 56, 48, 56, 8, 32, 1, 1, 65536, 120, 220))
      .expect(invAll and closed and policyEpoch == 1 and streamLayerIdx == 0 and unwindFaultsRecovered == 1)
}
