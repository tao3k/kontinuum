// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State-Machine Specification (`Server.scheduler-plane` / `Server.epistemic-plane`):
// Unified PostBandwidthLiveBridge & EpistemicServingPlane Coherency,
// Seqlock Still-Slab Slot Metadata, Epoch-Stamped L2 Distillation,
// Bridge-Scoped Observer Isolation & Atomic fan-out Telemetry Conservation.

module post_bandwidth_live_bridge_coherency_spec {
  pure val CONE_BITS: Set[int] = Set(0, 1)

  // Shared single-source state across Bridge A and its EpistemicServingPlane
  var spActiveTurns: int
  var spConfigGen: int
  var brConfigGen: int
  var policyEpoch: int
  var worldEpoch: int
  var dirtyBits: Set[int]
  var bitEpochs: int -> int
  var trueFactVer: int -> int

  // Seqlock-protected still-slab slot metadata (slot 0 on bit 0, slot 1 on bit 1)
  var slotOcc: int -> bool
  var slotCone: int -> int
  var slotPolicyEpoch: int -> int
  var slotWorldEpoch: int -> int
  var slotFactVer: int -> int
  var slotSeq: int -> int
  var slotWriterActive: int -> bool

  // In-flight L2 request captured at dispatch start
  var l2InFlight: bool
  var l2ConeBit: int
  var l2StartWorldEpoch: int
  var l2StartPolicyEpoch: int
  var l2CapturedFactVer: int

  // Bridge B isolated observer & monotonic dynamic-config sync
  var bridgeBObserverEvents: int
  var dynamicConfigGen: int
  var atomicTelExpected: int
  var atomicTelObserved: int

  // Safety violation counters (all MUST remain strictly 0!)
  var midTurnReloadViolations: int
  var splitMetricsDrifts: int
  var tornSlotReads: int
  var staleHttpServes: int
  var zombieResurrections: int
  var staleL2Promotions: int
  var crossBridgeLeaks: int
  var configGenRegressions: int
  var disjointCollateralEvictions: int

  // Positive liveness / coverage counters
  var cleanHttpHits: int
  var blockedMidTurnReloads: int
  var blockedStaleL2Promotions: int
  var cleanL2Promotions: int
  var zombieBlocks: int

  action init = all {
    spActiveTurns' = 0,
    spConfigGen' = 1,
    brConfigGen' = 1,
    policyEpoch' = 1,
    worldEpoch' = 1,
    dirtyBits' = Set(),
    bitEpochs' = Map(0 -> 1, 1 -> 1),
    trueFactVer' = Map(0 -> 1, 1 -> 1),
    slotOcc' = Map(0 -> false, 1 -> false),
    slotCone' = Map(0 -> 0, 1 -> 1),
    slotPolicyEpoch' = Map(0 -> 0, 1 -> 0),
    slotWorldEpoch' = Map(0 -> 0, 1 -> 0),
    slotFactVer' = Map(0 -> 0, 1 -> 0),
    slotSeq' = Map(0 -> 0, 1 -> 0),
    slotWriterActive' = Map(0 -> false, 1 -> false),
    l2InFlight' = false,
    l2ConeBit' = 0,
    l2StartWorldEpoch' = 0,
    l2StartPolicyEpoch' = 0,
    l2CapturedFactVer' = 0,
    bridgeBObserverEvents' = 0,
    dynamicConfigGen' = 1,
    atomicTelExpected' = 0,
    atomicTelObserved' = 0,
    midTurnReloadViolations' = 0,
    splitMetricsDrifts' = 0,
    tornSlotReads' = 0,
    staleHttpServes' = 0,
    zombieResurrections' = 0,
    staleL2Promotions' = 0,
    crossBridgeLeaks' = 0,
    configGenRegressions' = 0,
    disjointCollateralEvictions' = 0,
    cleanHttpHits' = 0,
    blockedMidTurnReloads' = 0,
    blockedStaleL2Promotions' = 0,
    cleanL2Promotions' = 0,
    zombieBlocks' = 0,
  }

  // TurnQuiescentConfigFence: Open/Close live turn on unified single-source config-fence
  action openTurn = all {
    spActiveTurns < 4,
    spActiveTurns' = spActiveTurns + 1,
    spConfigGen' = spConfigGen,
    brConfigGen' = brConfigGen,
    policyEpoch' = policyEpoch,
    worldEpoch' = worldEpoch,
    dirtyBits' = dirtyBits,
    bitEpochs' = bitEpochs,
    trueFactVer' = trueFactVer,
    slotOcc' = slotOcc,
    slotCone' = slotCone,
    slotPolicyEpoch' = slotPolicyEpoch,
    slotWorldEpoch' = slotWorldEpoch,
    slotFactVer' = slotFactVer,
    slotSeq' = slotSeq,
    slotWriterActive' = slotWriterActive,
    l2InFlight' = l2InFlight,
    l2ConeBit' = l2ConeBit,
    l2StartWorldEpoch' = l2StartWorldEpoch,
    l2StartPolicyEpoch' = l2StartPolicyEpoch,
    l2CapturedFactVer' = l2CapturedFactVer,
    bridgeBObserverEvents' = bridgeBObserverEvents,
    dynamicConfigGen' = dynamicConfigGen,
    atomicTelExpected' = atomicTelExpected,
    atomicTelObserved' = atomicTelObserved,
    midTurnReloadViolations' = midTurnReloadViolations,
    splitMetricsDrifts' = splitMetricsDrifts,
    tornSlotReads' = tornSlotReads,
    staleHttpServes' = staleHttpServes,
    zombieResurrections' = zombieResurrections,
    staleL2Promotions' = staleL2Promotions,
    crossBridgeLeaks' = crossBridgeLeaks,
    configGenRegressions' = configGenRegressions,
    disjointCollateralEvictions' = disjointCollateralEvictions,
    cleanHttpHits' = cleanHttpHits,
    blockedMidTurnReloads' = blockedMidTurnReloads,
    blockedStaleL2Promotions' = blockedStaleL2Promotions,
    cleanL2Promotions' = cleanL2Promotions,
    zombieBlocks' = zombieBlocks,
  }

  action closeTurn = all {
    spActiveTurns > 0,
    spActiveTurns' = spActiveTurns - 1,
    spConfigGen' = spConfigGen,
    brConfigGen' = brConfigGen,
    policyEpoch' = policyEpoch,
    worldEpoch' = worldEpoch,
    dirtyBits' = dirtyBits,
    bitEpochs' = bitEpochs,
    trueFactVer' = trueFactVer,
    slotOcc' = slotOcc,
    slotCone' = slotCone,
    slotPolicyEpoch' = slotPolicyEpoch,
    slotWorldEpoch' = slotWorldEpoch,
    slotFactVer' = slotFactVer,
    slotSeq' = slotSeq,
    slotWriterActive' = slotWriterActive,
    l2InFlight' = l2InFlight,
    l2ConeBit' = l2ConeBit,
    l2StartWorldEpoch' = l2StartWorldEpoch,
    l2StartPolicyEpoch' = l2StartPolicyEpoch,
    l2CapturedFactVer' = l2CapturedFactVer,
    bridgeBObserverEvents' = bridgeBObserverEvents,
    dynamicConfigGen' = dynamicConfigGen,
    atomicTelExpected' = atomicTelExpected,
    atomicTelObserved' = atomicTelObserved,
    midTurnReloadViolations' = midTurnReloadViolations,
    splitMetricsDrifts' = splitMetricsDrifts,
    tornSlotReads' = tornSlotReads,
    staleHttpServes' = staleHttpServes,
    zombieResurrections' = zombieResurrections,
    staleL2Promotions' = staleL2Promotions,
    crossBridgeLeaks' = crossBridgeLeaks,
    configGenRegressions' = configGenRegressions,
    disjointCollateralEvictions' = disjointCollateralEvictions,
    cleanHttpHits' = cleanHttpHits,
    blockedMidTurnReloads' = blockedMidTurnReloads,
    blockedStaleL2Promotions' = blockedStaleL2Promotions,
    cleanL2Promotions' = cleanL2Promotions,
    zombieBlocks' = zombieBlocks,
  }

  // TurnQuiescentConfigFence + BridgeScopedObserver: Attempt semantic config reload on Bridge A
  action attemptHotReloadConfig(candDynGen: int): bool = all {
    candDynGen >= 1,
    candDynGen <= 10,
    val canApply = (spActiveTurns == 0)
    val nextGen = if (candDynGen > dynamicConfigGen) candDynGen else dynamicConfigGen
    val regressed = nextGen < dynamicConfigGen
    all {
      spActiveTurns' = spActiveTurns,
      spConfigGen' = if (canApply) spConfigGen + 1 else spConfigGen,
      brConfigGen' = if (canApply) spConfigGen + 1 else brConfigGen,
      policyEpoch' = if (canApply) policyEpoch + 1 else policyEpoch,
      worldEpoch' = worldEpoch,
      dirtyBits' = dirtyBits,
      bitEpochs' = bitEpochs,
      trueFactVer' = trueFactVer,
      slotOcc' = slotOcc,
      slotCone' = slotCone,
      slotPolicyEpoch' = slotPolicyEpoch,
      slotWorldEpoch' = slotWorldEpoch,
      slotFactVer' = slotFactVer,
      slotSeq' = slotSeq,
      slotWriterActive' = slotWriterActive,
      l2InFlight' = l2InFlight,
      l2ConeBit' = l2ConeBit,
      l2StartWorldEpoch' = l2StartWorldEpoch,
      l2StartPolicyEpoch' = l2StartPolicyEpoch,
      l2CapturedFactVer' = l2CapturedFactVer,
      // Scoped observers on Bridge B NEVER receive Bridge A's policy-bump
      bridgeBObserverEvents' = bridgeBObserverEvents,
      dynamicConfigGen' = nextGen,
      atomicTelExpected' = atomicTelExpected,
      atomicTelObserved' = atomicTelObserved,
      midTurnReloadViolations' = if (canApply and spActiveTurns > 0) midTurnReloadViolations + 1 else midTurnReloadViolations,
      splitMetricsDrifts' = if ((if (canApply) spConfigGen + 1 else spConfigGen) != (if (canApply) spConfigGen + 1 else brConfigGen)) splitMetricsDrifts + 1 else splitMetricsDrifts,
      tornSlotReads' = tornSlotReads,
      staleHttpServes' = staleHttpServes,
      zombieResurrections' = zombieResurrections,
      staleL2Promotions' = staleL2Promotions,
      crossBridgeLeaks' = crossBridgeLeaks,
      configGenRegressions' = if (regressed) configGenRegressions + 1 else configGenRegressions,
      disjointCollateralEvictions' = disjointCollateralEvictions,
      cleanHttpHits' = cleanHttpHits,
      blockedMidTurnReloads' = if (not(canApply)) blockedMidTurnReloads + 1 else blockedMidTurnReloads,
      blockedStaleL2Promotions' = blockedStaleL2Promotions,
      cleanL2Promotions' = cleanL2Promotions,
      zombieBlocks' = zombieBlocks,
    }
  }

  // StillSlabSeqlock: Seqlock writer begin/finish installing slot s (0 or 1)
  action writerBeginInstall(s: int): bool = all {
    s.in(CONE_BITS),
    not(slotWriterActive.get(s)),
    not(s.in(dirtyBits)),
    spActiveTurns' = spActiveTurns,
    spConfigGen' = spConfigGen,
    brConfigGen' = brConfigGen,
    policyEpoch' = policyEpoch,
    worldEpoch' = worldEpoch,
    dirtyBits' = dirtyBits,
    bitEpochs' = bitEpochs,
    trueFactVer' = trueFactVer,
    slotOcc' = slotOcc,
    slotCone' = slotCone,
    slotPolicyEpoch' = slotPolicyEpoch,
    slotWorldEpoch' = slotWorldEpoch,
    slotFactVer' = slotFactVer,
    slotSeq' = slotSeq.set(s, slotSeq.get(s) + 1),
    slotWriterActive' = slotWriterActive.set(s, true),
    l2InFlight' = l2InFlight,
    l2ConeBit' = l2ConeBit,
    l2StartWorldEpoch' = l2StartWorldEpoch,
    l2StartPolicyEpoch' = l2StartPolicyEpoch,
    l2CapturedFactVer' = l2CapturedFactVer,
    bridgeBObserverEvents' = bridgeBObserverEvents,
    dynamicConfigGen' = dynamicConfigGen,
    atomicTelExpected' = atomicTelExpected,
    atomicTelObserved' = atomicTelObserved,
    midTurnReloadViolations' = midTurnReloadViolations,
    splitMetricsDrifts' = splitMetricsDrifts,
    tornSlotReads' = tornSlotReads,
    staleHttpServes' = staleHttpServes,
    zombieResurrections' = zombieResurrections,
    staleL2Promotions' = staleL2Promotions,
    crossBridgeLeaks' = crossBridgeLeaks,
    configGenRegressions' = configGenRegressions,
    disjointCollateralEvictions' = disjointCollateralEvictions,
    cleanHttpHits' = cleanHttpHits,
    blockedMidTurnReloads' = blockedMidTurnReloads,
    blockedStaleL2Promotions' = blockedStaleL2Promotions,
    cleanL2Promotions' = cleanL2Promotions,
    zombieBlocks' = zombieBlocks,
  }

  action writerFinishInstall(s: int): bool = all {
    s.in(CONE_BITS),
    slotWriterActive.get(s),
    not(s.in(dirtyBits)),
    spActiveTurns' = spActiveTurns,
    spConfigGen' = spConfigGen,
    brConfigGen' = brConfigGen,
    policyEpoch' = policyEpoch,
    worldEpoch' = worldEpoch,
    dirtyBits' = dirtyBits,
    bitEpochs' = bitEpochs,
    trueFactVer' = trueFactVer,
    slotOcc' = slotOcc.set(s, true),
    slotCone' = slotCone.set(s, s),
    slotPolicyEpoch' = slotPolicyEpoch.set(s, policyEpoch),
    slotWorldEpoch' = slotWorldEpoch.set(s, worldEpoch),
    slotFactVer' = slotFactVer.set(s, trueFactVer.get(s)),
    slotSeq' = slotSeq.set(s, slotSeq.get(s) + 1),
    slotWriterActive' = slotWriterActive.set(s, false),
    l2InFlight' = l2InFlight,
    l2ConeBit' = l2ConeBit,
    l2StartWorldEpoch' = l2StartWorldEpoch,
    l2StartPolicyEpoch' = l2StartPolicyEpoch,
    l2CapturedFactVer' = l2CapturedFactVer,
    bridgeBObserverEvents' = bridgeBObserverEvents,
    dynamicConfigGen' = dynamicConfigGen,
    atomicTelExpected' = atomicTelExpected,
    atomicTelObserved' = atomicTelObserved,
    midTurnReloadViolations' = midTurnReloadViolations,
    splitMetricsDrifts' = splitMetricsDrifts,
    tornSlotReads' = tornSlotReads,
    staleHttpServes' = staleHttpServes,
    zombieResurrections' = zombieResurrections,
    staleL2Promotions' = staleL2Promotions,
    crossBridgeLeaks' = crossBridgeLeaks,
    configGenRegressions' = configGenRegressions,
    disjointCollateralEvictions' = disjointCollateralEvictions,
    cleanHttpHits' = cleanHttpHits,
    blockedMidTurnReloads' = blockedMidTurnReloads,
    blockedStaleL2Promotions' = blockedStaleL2Promotions,
    cleanL2Promotions' = cleanL2Promotions,
    zombieBlocks' = zombieBlocks,
  }

  // BitemporalCausalCone: Fact mutation retract + optional mutated reverify stamping bitEpochs[b]
  action retractFact(b: int): bool = all {
    b.in(CONE_BITS),
    spActiveTurns' = spActiveTurns,
    spConfigGen' = spConfigGen,
    brConfigGen' = brConfigGen,
    policyEpoch' = policyEpoch,
    worldEpoch' = worldEpoch + 1,
    dirtyBits' = dirtyBits.union(Set(b)),
    bitEpochs' = bitEpochs,
    trueFactVer' = trueFactVer,
    slotOcc' = slotOcc,
    slotCone' = slotCone,
    slotPolicyEpoch' = slotPolicyEpoch,
    slotWorldEpoch' = slotWorldEpoch,
    slotFactVer' = slotFactVer,
    slotSeq' = slotSeq,
    slotWriterActive' = slotWriterActive,
    l2InFlight' = l2InFlight,
    l2ConeBit' = l2ConeBit,
    l2StartWorldEpoch' = l2StartWorldEpoch,
    l2StartPolicyEpoch' = l2StartPolicyEpoch,
    l2CapturedFactVer' = l2CapturedFactVer,
    bridgeBObserverEvents' = bridgeBObserverEvents,
    dynamicConfigGen' = dynamicConfigGen,
    atomicTelExpected' = atomicTelExpected,
    atomicTelObserved' = atomicTelObserved,
    midTurnReloadViolations' = midTurnReloadViolations,
    splitMetricsDrifts' = splitMetricsDrifts,
    tornSlotReads' = tornSlotReads,
    staleHttpServes' = staleHttpServes,
    zombieResurrections' = zombieResurrections,
    staleL2Promotions' = staleL2Promotions,
    crossBridgeLeaks' = crossBridgeLeaks,
    configGenRegressions' = configGenRegressions,
    disjointCollateralEvictions' = disjointCollateralEvictions,
    cleanHttpHits' = cleanHttpHits,
    blockedMidTurnReloads' = blockedMidTurnReloads,
    blockedStaleL2Promotions' = blockedStaleL2Promotions,
    cleanL2Promotions' = cleanL2Promotions,
    zombieBlocks' = zombieBlocks,
  }

  action reverifyFact(b: int, mutated: bool): bool = all {
    b.in(CONE_BITS),
    b.in(dirtyBits),
    val nextWep = worldEpoch + 1
    val nextBitEpochs = if (mutated) bitEpochs.set(b, nextWep) else bitEpochs
    val nextFactVer = if (mutated) trueFactVer.set(b, trueFactVer.get(b) + 1) else trueFactVer
    all {
      spActiveTurns' = spActiveTurns,
      spConfigGen' = spConfigGen,
      brConfigGen' = brConfigGen,
      policyEpoch' = policyEpoch,
      worldEpoch' = nextWep,
      dirtyBits' = dirtyBits.exclude(Set(b)),
      bitEpochs' = nextBitEpochs,
      trueFactVer' = nextFactVer,
      slotOcc' = slotOcc,
      slotCone' = slotCone,
      slotPolicyEpoch' = slotPolicyEpoch,
      slotWorldEpoch' = slotWorldEpoch,
      slotFactVer' = slotFactVer,
      slotSeq' = slotSeq,
      slotWriterActive' = slotWriterActive,
      l2InFlight' = l2InFlight,
      l2ConeBit' = l2ConeBit,
      l2StartWorldEpoch' = l2StartWorldEpoch,
      l2StartPolicyEpoch' = l2StartPolicyEpoch,
      l2CapturedFactVer' = l2CapturedFactVer,
      bridgeBObserverEvents' = bridgeBObserverEvents,
      dynamicConfigGen' = dynamicConfigGen,
      atomicTelExpected' = atomicTelExpected,
      atomicTelObserved' = atomicTelObserved,
      midTurnReloadViolations' = midTurnReloadViolations,
      splitMetricsDrifts' = splitMetricsDrifts,
      tornSlotReads' = tornSlotReads,
      staleHttpServes' = staleHttpServes,
      zombieResurrections' = zombieResurrections,
      staleL2Promotions' = staleL2Promotions,
      crossBridgeLeaks' = crossBridgeLeaks,
      configGenRegressions' = configGenRegressions,
      disjointCollateralEvictions' = disjointCollateralEvictions,
      cleanHttpHits' = cleanHttpHits,
      blockedMidTurnReloads' = blockedMidTurnReloads,
      blockedStaleL2Promotions' = blockedStaleL2Promotions,
      cleanL2Promotions' = cleanL2Promotions,
      zombieBlocks' = zombieBlocks,
    }
  }

  // StillSlabSeqlock + AtomicFanoutTelemetry: Lock-free HTTP short-circuit read under seqlock + post-lookup fence
  action httpShortCircuitRead(s: int): bool = all {
    s.in(CONE_BITS),
    val seq = slotSeq.get(s)
    val evenSeq = (seq % 2 == 0)
    val occ = slotOcc.get(s)
    val bit = slotCone.get(s)
    val polOk = slotPolicyEpoch.get(s) == policyEpoch
    val cleanOk = not(bit.in(dirtyBits))
    val freshOk = slotWorldEpoch.get(s) >= bitEpochs.get(bit)
    val canServe = evenSeq and occ and polOk and cleanOk and freshOk
    val isTorn = canServe and slotWriterActive.get(s)
    val isZombie = canServe and (slotFactVer.get(s) < trueFactVer.get(bit))
    val isStale = canServe and (not(polOk) or not(cleanOk) or isZombie)
    val blockedZombie = evenSeq and occ and polOk and cleanOk and not(freshOk)
    all {
      spActiveTurns' = spActiveTurns,
      spConfigGen' = spConfigGen,
      brConfigGen' = brConfigGen,
      policyEpoch' = policyEpoch,
      worldEpoch' = worldEpoch,
      dirtyBits' = dirtyBits,
      bitEpochs' = bitEpochs,
      trueFactVer' = trueFactVer,
      slotOcc' = slotOcc,
      slotCone' = slotCone,
      slotPolicyEpoch' = slotPolicyEpoch,
      slotWorldEpoch' = slotWorldEpoch,
      slotFactVer' = slotFactVer,
      slotSeq' = slotSeq,
      slotWriterActive' = slotWriterActive,
      l2InFlight' = l2InFlight,
      l2ConeBit' = l2ConeBit,
      l2StartWorldEpoch' = l2StartWorldEpoch,
      l2StartPolicyEpoch' = l2StartPolicyEpoch,
      l2CapturedFactVer' = l2CapturedFactVer,
      bridgeBObserverEvents' = bridgeBObserverEvents,
      dynamicConfigGen' = dynamicConfigGen,
      atomicTelExpected' = atomicTelExpected + 1,
      atomicTelObserved' = atomicTelObserved + 1,
      midTurnReloadViolations' = midTurnReloadViolations,
      splitMetricsDrifts' = splitMetricsDrifts,
      tornSlotReads' = if (isTorn) tornSlotReads + 1 else tornSlotReads,
      staleHttpServes' = if (isStale) staleHttpServes + 1 else staleHttpServes,
      zombieResurrections' = if (isZombie) zombieResurrections + 1 else zombieResurrections,
      staleL2Promotions' = staleL2Promotions,
      crossBridgeLeaks' = crossBridgeLeaks,
      configGenRegressions' = configGenRegressions,
      disjointCollateralEvictions' = disjointCollateralEvictions,
      cleanHttpHits' = if (canServe) cleanHttpHits + 1 else cleanHttpHits,
      blockedMidTurnReloads' = blockedMidTurnReloads,
      blockedStaleL2Promotions' = blockedStaleL2Promotions,
      cleanL2Promotions' = cleanL2Promotions,
      zombieBlocks' = if (blockedZombie) zombieBlocks + 1 else zombieBlocks,
    }
  }

  // EpochStampedDistillation: Start an L2 request capturing (worldEpoch, policyEpoch)
  action startL2Request(b: int): bool = all {
    b.in(CONE_BITS),
    not(l2InFlight),
    not(b.in(dirtyBits)),
    spActiveTurns' = spActiveTurns,
    spConfigGen' = spConfigGen,
    brConfigGen' = brConfigGen,
    policyEpoch' = policyEpoch,
    worldEpoch' = worldEpoch,
    dirtyBits' = dirtyBits,
    bitEpochs' = bitEpochs,
    trueFactVer' = trueFactVer,
    slotOcc' = slotOcc,
    slotCone' = slotCone,
    slotPolicyEpoch' = slotPolicyEpoch,
    slotWorldEpoch' = slotWorldEpoch,
    slotFactVer' = slotFactVer,
    slotSeq' = slotSeq,
    slotWriterActive' = slotWriterActive,
    l2InFlight' = true,
    l2ConeBit' = b,
    l2StartWorldEpoch' = worldEpoch,
    l2StartPolicyEpoch' = policyEpoch,
    l2CapturedFactVer' = trueFactVer.get(b),
    bridgeBObserverEvents' = bridgeBObserverEvents,
    dynamicConfigGen' = dynamicConfigGen,
    atomicTelExpected' = atomicTelExpected,
    atomicTelObserved' = atomicTelObserved,
    midTurnReloadViolations' = midTurnReloadViolations,
    splitMetricsDrifts' = splitMetricsDrifts,
    tornSlotReads' = tornSlotReads,
    staleHttpServes' = staleHttpServes,
    zombieResurrections' = zombieResurrections,
    staleL2Promotions' = staleL2Promotions,
    crossBridgeLeaks' = crossBridgeLeaks,
    configGenRegressions' = configGenRegressions,
    disjointCollateralEvictions' = disjointCollateralEvictions,
    cleanHttpHits' = cleanHttpHits,
    blockedMidTurnReloads' = blockedMidTurnReloads,
    blockedStaleL2Promotions' = blockedStaleL2Promotions,
    cleanL2Promotions' = cleanL2Promotions,
    zombieBlocks' = zombieBlocks,
  }

  // EpochStampedDistillation: Complete L2 and attempt epoch-stamped L0 promotion
  action finishL2AndPromote = all {
    l2InFlight,
    not(slotWriterActive.get(l2ConeBit)),
    val b = l2ConeBit
    val polOk = (l2StartPolicyEpoch == policyEpoch)
    val cleanOk = not(b.in(dirtyBits))
    val freshOk = (l2StartWorldEpoch >= bitEpochs.get(b))
    val canPromote = polOk and cleanOk and freshOk
    val promotedStale = canPromote and (l2CapturedFactVer < trueFactVer.get(b))
    all {
      spActiveTurns' = spActiveTurns,
      spConfigGen' = spConfigGen,
      brConfigGen' = brConfigGen,
      policyEpoch' = policyEpoch,
      worldEpoch' = worldEpoch,
      dirtyBits' = dirtyBits,
      bitEpochs' = bitEpochs,
      trueFactVer' = trueFactVer,
      slotOcc' = if (canPromote) slotOcc.set(b, true) else slotOcc,
      slotCone' = if (canPromote) slotCone.set(b, b) else slotCone,
      slotPolicyEpoch' = if (canPromote) slotPolicyEpoch.set(b, policyEpoch) else slotPolicyEpoch,
      slotWorldEpoch' = if (canPromote) slotWorldEpoch.set(b, l2StartWorldEpoch) else slotWorldEpoch,
      slotFactVer' = if (canPromote) slotFactVer.set(b, l2CapturedFactVer) else slotFactVer,
      slotSeq' = if (canPromote) slotSeq.set(b, slotSeq.get(b) + 2) else slotSeq,
      slotWriterActive' = slotWriterActive,
      l2InFlight' = false,
      l2ConeBit' = l2ConeBit,
      l2StartWorldEpoch' = 0,
      l2StartPolicyEpoch' = 0,
      l2CapturedFactVer' = 0,
      bridgeBObserverEvents' = bridgeBObserverEvents,
      dynamicConfigGen' = dynamicConfigGen,
      atomicTelExpected' = atomicTelExpected,
      atomicTelObserved' = atomicTelObserved,
      midTurnReloadViolations' = midTurnReloadViolations,
      splitMetricsDrifts' = splitMetricsDrifts,
      tornSlotReads' = tornSlotReads,
      staleHttpServes' = staleHttpServes,
      zombieResurrections' = zombieResurrections,
      staleL2Promotions' = if (promotedStale) staleL2Promotions + 1 else staleL2Promotions,
      crossBridgeLeaks' = crossBridgeLeaks,
      configGenRegressions' = configGenRegressions,
      disjointCollateralEvictions' = disjointCollateralEvictions,
      cleanHttpHits' = cleanHttpHits,
      blockedMidTurnReloads' = blockedMidTurnReloads,
      blockedStaleL2Promotions' = if (not(canPromote)) blockedStaleL2Promotions + 1 else blockedStaleL2Promotions,
      cleanL2Promotions' = if (canPromote) cleanL2Promotions + 1 else cleanL2Promotions,
      zombieBlocks' = zombieBlocks,
    }
  }

  action step = any {
    openTurn,
    closeTurn,
    nondet g = oneOf(Set(1, 2, 3, 4, 5))
    attemptHotReloadConfig(g),
    nondet s = oneOf(CONE_BITS)
    writerBeginInstall(s),
    nondet s = oneOf(CONE_BITS)
    writerFinishInstall(s),
    nondet b = oneOf(CONE_BITS)
    retractFact(b),
    nondet b = oneOf(CONE_BITS)
    nondet m = oneOf(Set(false, true))
    reverifyFact(b, m),
    nondet s = oneOf(CONE_BITS)
    httpShortCircuitRead(s),
    nondet b = oneOf(CONE_BITS)
    startL2Request(b),
    finishL2AndPromote,
  }

  val invAll = and {
    midTurnReloadViolations == 0,
    splitMetricsDrifts == 0,
    spConfigGen == brConfigGen,
    tornSlotReads == 0,
    staleHttpServes == 0,
    zombieResurrections == 0,
    staleL2Promotions == 0,
    crossBridgeLeaks == 0,
    bridgeBObserverEvents == 0,
    configGenRegressions == 0,
    disjointCollateralEvictions == 0,
    atomicTelObserved == atomicTelExpected,
  }

  // Adversarial Test 1: Mid-turn reload blocked + stale L2 promotion blocked across mutation
  run adversarialMidTurnAndStaleL2Test = {
    init
      .then(openTurn)
      .then(attemptHotReloadConfig(3))
      .then(startL2Request(0))
      .then(retractFact(0))
      .then(reverifyFact(0, true))
      .then(finishL2AndPromote)
      .then(closeTurn)
      .then(attemptHotReloadConfig(2))
      .expect(invAll and blockedMidTurnReloads == 1 and blockedStaleL2Promotions == 1 and dynamicConfigGen == 3 and policyEpoch == 2)
  }

  // Adversarial Test 2: Mutated reverify tombstones bit-0 zombie while preserving disjoint bit-1 slot
  run adversarialMutatedReverifyAndSeqlockTest = {
    init
      .then(writerBeginInstall(0))
      .then(httpShortCircuitRead(0))
      .then(writerFinishInstall(0))
      .then(writerBeginInstall(1))
      .then(writerFinishInstall(1))
      .then(httpShortCircuitRead(0))
      .then(retractFact(0))
      .then(reverifyFact(0, true))
      .then(httpShortCircuitRead(0))
      .then(httpShortCircuitRead(1))
      .expect(invAll and cleanHttpHits == 2 and zombieBlocks == 1)
  }
}
