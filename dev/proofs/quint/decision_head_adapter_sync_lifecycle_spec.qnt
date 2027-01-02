// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Kontinuum.Server.HttpPlane.DecisionHeadAdapter
// Feature: Modular Decision-Head HTTP Adapter Atomic Counter Conservation, Exact-Once Policy CAS, Closed-Guarded Fault-Isolated Lifecycle, Fail-Closed Threshold/Bounds Firewall & VSync Chat Pacing

module decision_head_adapter_sync_lifecycle_spec {

  pure val VSYNC_MIN_SLICE_US: int = 800
  pure val VSYNC_MAX_SLICE_US: int = 1500
  pure val MAX_SESSIONS_CAP: int = 4
  pure val SCALE_BP_MAX: int = 10000

  pure def clampVsyncChatSliceUs(rawUs: int): int =
    if (rawUs < VSYNC_MIN_SLICE_US) VSYNC_MIN_SLICE_US
    else if (rawUs > VSYNC_MAX_SLICE_US) VSYNC_MAX_SLICE_US
    else rawUs

  pure def requestContractValid(
    hasState: bool,
    hasQuestion: bool,
    optionCount: int,
    minConfFinite: bool,
    minConfBp: int,
    sealThrFinite: bool,
    sealThrBp: int
  ): bool =
    and {
      hasState,
      hasQuestion,
      optionCount > 0,
      minConfFinite,
      minConfBp >= 0,
      minConfBp <= SCALE_BP_MAX,
      sealThrFinite,
      sealThrBp >= 0,
      sealThrBp <= SCALE_BP_MAX,
    }

  pure def scoreBoundsValid(bestIdx: int, optionCount: int, probCount: int): bool =
    and {
      optionCount > 0,
      bestIdx >= 0,
      bestIdx < optionCount,
      bestIdx < probCount,
    }

  var closed: bool
  var sessionAlive: bool
  var observerAttached: bool
  var mutexHeld: bool
  var sessionOrder: List[int]
  var sessionTable: Set[int]
  var evictedSessions: int
  var reqCount: int
  var fastHits: int
  var slowEvals: int
  var rejectedCount: int
  var invalidRejects: int
  var policyStateCode: int
  var policyEpoch: int
  var policyTransitions: int
  var postCloseOps: int
  var oobFaults: int
  var invalidThresholdSeals: int
  var lastChatSliceUs: int
  var chatSliceYields: int
  var persistedGen: int
  var hydratedEntries: int
  var crossPlaneRetracts: int

  action init = all {
    closed' = false,
    sessionAlive' = true,
    observerAttached' = true,
    mutexHeld' = false,
    sessionOrder' = [],
    sessionTable' = Set(),
    evictedSessions' = 0,
    reqCount' = 0,
    fastHits' = 0,
    slowEvals' = 0,
    rejectedCount' = 0,
    invalidRejects' = 0,
    policyStateCode' = 0,
    policyEpoch' = 1,
    policyTransitions' = 0,
    postCloseOps' = 0,
    oobFaults' = 0,
    invalidThresholdSeals' = 0,
    lastChatSliceUs' = 0,
    chatSliceYields' = 0,
    persistedGen' = 0,
    hydratedEntries' = 0,
    crossPlaneRetracts' = 0,
  }

  // Lock-free atomic Tier-Zero fast hit (never takes mutex, conserves exact count)
  action atomicFastHitStep = all {
    not(closed),
    reqCount' = reqCount + 1,
    fastHits' = fastHits + 1,
    closed' = closed,
    sessionAlive' = sessionAlive,
    observerAttached' = observerAttached,
    mutexHeld' = false,
    sessionOrder' = sessionOrder,
    sessionTable' = sessionTable,
    evictedSessions' = evictedSessions,
    slowEvals' = slowEvals,
    rejectedCount' = rejectedCount,
    invalidRejects' = invalidRejects,
    policyStateCode' = policyStateCode,
    policyEpoch' = policyEpoch,
    policyTransitions' = policyTransitions,
    postCloseOps' = postCloseOps,
    oobFaults' = oobFaults,
    invalidThresholdSeals' = invalidThresholdSeals,
    lastChatSliceUs' = lastChatSliceUs,
    chatSliceYields' = chatSliceYields,
    persistedGen' = persistedGen,
    hydratedEntries' = hydratedEntries,
    crossPlaneRetracts' = crossPlaneRetracts,
  }

  // Lock-free HTTP 400 rejection (never stalls behind GPU mutex)
  action atomicRejectStep = all {
    rejectedCount' = rejectedCount + 1,
    invalidRejects' = invalidRejects + 1,
    closed' = closed,
    sessionAlive' = sessionAlive,
    observerAttached' = observerAttached,
    mutexHeld' = false,
    sessionOrder' = sessionOrder,
    sessionTable' = sessionTable,
    evictedSessions' = evictedSessions,
    reqCount' = reqCount,
    fastHits' = fastHits,
    slowEvals' = slowEvals,
    policyStateCode' = policyStateCode,
    policyEpoch' = policyEpoch,
    policyTransitions' = policyTransitions,
    postCloseOps' = postCloseOps,
    oobFaults' = oobFaults,
    invalidThresholdSeals' = invalidThresholdSeals,
    lastChatSliceUs' = lastChatSliceUs,
    chatSliceYields' = chatSliceYields,
    persistedGen' = persistedGen,
    hydratedEntries' = hydratedEntries,
    crossPlaneRetracts' = crossPlaneRetracts,
  }

  // Exact-once CAS policy-state sync: racing actors on same target state bump epoch once
  action casPolicySyncStep(newCode: int): bool = all {
    not(closed),
    if (newCode == policyStateCode) {
      all {
        policyStateCode' = policyStateCode,
        policyEpoch' = policyEpoch,
        policyTransitions' = policyTransitions,
      }
    } else {
      all {
        policyStateCode' = newCode,
        policyEpoch' = policyEpoch + 1,
        policyTransitions' = policyTransitions + 1,
      }
    },
    closed' = closed,
    sessionAlive' = sessionAlive,
    observerAttached' = observerAttached,
    mutexHeld' = false,
    sessionOrder' = sessionOrder,
    sessionTable' = sessionTable,
    evictedSessions' = evictedSessions,
    reqCount' = reqCount,
    fastHits' = fastHits,
    slowEvals' = slowEvals,
    rejectedCount' = rejectedCount,
    invalidRejects' = invalidRejects,
    postCloseOps' = postCloseOps,
    oobFaults' = oobFaults,
    invalidThresholdSeals' = invalidThresholdSeals,
    lastChatSliceUs' = lastChatSliceUs,
    chatSliceYields' = chatSliceYields,
    persistedGen' = persistedGen,
    hydratedEntries' = hydratedEntries,
    crossPlaneRetracts' = crossPlaneRetracts,
  }

  // Bounded LRU per-session prefix cache acquire/evict inside owned mutex
  action lruSessionAcquireStep(sid: int): bool = all {
    not(closed),
    if (sessionTable.contains(sid)) {
      all {
        sessionOrder' = [sid].concat(sessionOrder.select(x => x != sid)),
        sessionTable' = sessionTable,
        evictedSessions' = evictedSessions,
      }
    } else if (sessionOrder.length() >= MAX_SESSIONS_CAP) {
      val victim = sessionOrder[sessionOrder.length() - 1]
      val kept = sessionOrder.slice(0, sessionOrder.length() - 1)
      all {
        sessionOrder' = [sid].concat(kept),
        sessionTable' = sessionTable.exclude(Set(victim)).union(Set(sid)),
        evictedSessions' = evictedSessions + 1,
      }
    } else {
      all {
        sessionOrder' = [sid].concat(sessionOrder),
        sessionTable' = sessionTable.union(Set(sid)),
        evictedSessions' = evictedSessions,
      }
    },
    closed' = closed,
    sessionAlive' = sessionAlive,
    observerAttached' = observerAttached,
    mutexHeld' = false,
    reqCount' = reqCount,
    fastHits' = fastHits,
    slowEvals' = slowEvals,
    rejectedCount' = rejectedCount,
    invalidRejects' = invalidRejects,
    policyStateCode' = policyStateCode,
    policyEpoch' = policyEpoch,
    policyTransitions' = policyTransitions,
    postCloseOps' = postCloseOps,
    oobFaults' = oobFaults,
    invalidThresholdSeals' = invalidThresholdSeals,
    lastChatSliceUs' = lastChatSliceUs,
    chatSliceYields' = chatSliceYields,
    persistedGen' = persistedGen,
    hydratedEntries' = hydratedEntries,
    crossPlaneRetracts' = crossPlaneRetracts,
  }

  // Closed-guarded, fail-closed slow Tier-1/2 evaluation
  action guardedSlowEvalStep(
    hasState: bool,
    hasQuestion: bool,
    optionCount: int,
    probCount: int,
    bestIdx: int,
    minConfFinite: bool,
    minConfBp: int,
    sealThrFinite: bool,
    sealThrBp: int
  ): bool = all {
    if (closed) {
      all {
        reqCount' = reqCount,
        slowEvals' = slowEvals,
        rejectedCount' = rejectedCount,
        invalidRejects' = invalidRejects,
      }
    } else if (and {
      requestContractValid(hasState, hasQuestion, optionCount, minConfFinite, minConfBp, sealThrFinite, sealThrBp),
      scoreBoundsValid(bestIdx, optionCount, probCount),
    }) {
      all {
        reqCount' = reqCount + 1,
        slowEvals' = slowEvals + 1,
        rejectedCount' = rejectedCount,
        invalidRejects' = invalidRejects,
      }
    } else {
      all {
        reqCount' = reqCount,
        slowEvals' = slowEvals,
        rejectedCount' = rejectedCount + 1,
        invalidRejects' = invalidRejects + 1,
      }
    },
    closed' = closed,
    sessionAlive' = sessionAlive,
    observerAttached' = observerAttached,
    mutexHeld' = false,
    sessionOrder' = sessionOrder,
    sessionTable' = sessionTable,
    evictedSessions' = evictedSessions,
    fastHits' = fastHits,
    policyStateCode' = policyStateCode,
    policyEpoch' = policyEpoch,
    policyTransitions' = policyTransitions,
    postCloseOps' = postCloseOps,
    oobFaults' = oobFaults,
    invalidThresholdSeals' = invalidThresholdSeals,
    lastChatSliceUs' = lastChatSliceUs,
    chatSliceYields' = chatSliceYields,
    persistedGen' = persistedGen,
    hydratedEntries' = hydratedEntries,
    crossPlaneRetracts' = crossPlaneRetracts,
  }

  // Closed-guarded 120Hz VSync-paced chat decode micro-quantum
  action guardedChatSliceStep(rawSliceUs: int, jitterHigh: bool): bool = all {
    if (closed) {
      all {
        lastChatSliceUs' = lastChatSliceUs,
        chatSliceYields' = chatSliceYields,
      }
    } else {
      all {
        lastChatSliceUs' = clampVsyncChatSliceUs(rawSliceUs),
        chatSliceYields' = if (jitterHigh) chatSliceYields + 1 else chatSliceYields,
      }
    },
    closed' = closed,
    sessionAlive' = sessionAlive,
    observerAttached' = observerAttached,
    mutexHeld' = false,
    sessionOrder' = sessionOrder,
    sessionTable' = sessionTable,
    evictedSessions' = evictedSessions,
    reqCount' = reqCount,
    fastHits' = fastHits,
    slowEvals' = slowEvals,
    rejectedCount' = rejectedCount,
    invalidRejects' = invalidRejects,
    policyStateCode' = policyStateCode,
    policyEpoch' = policyEpoch,
    policyTransitions' = policyTransitions,
    postCloseOps' = postCloseOps,
    oobFaults' = oobFaults,
    invalidThresholdSeals' = invalidThresholdSeals,
    persistedGen' = persistedGen,
    hydratedEntries' = hydratedEntries,
    crossPlaneRetracts' = crossPlaneRetracts,
  }

  // Closed-guarded PackStore persist/hydrate & cross-plane surgical retraction
  action guardedPackstoreAndFenceStep(isHydrate: bool, isRetract: bool, entryCount: int): bool = all {
    if (closed) {
      all {
        persistedGen' = persistedGen,
        hydratedEntries' = hydratedEntries,
        crossPlaneRetracts' = crossPlaneRetracts,
      }
    } else {
      all {
        persistedGen' = if (isRetract) persistedGen else persistedGen + 1,
        hydratedEntries' = if (isHydrate and not(isRetract)) entryCount else hydratedEntries,
        crossPlaneRetracts' = if (isRetract) crossPlaneRetracts + 1 else crossPlaneRetracts,
      }
    },
    closed' = closed,
    sessionAlive' = sessionAlive,
    observerAttached' = observerAttached,
    mutexHeld' = false,
    sessionOrder' = sessionOrder,
    sessionTable' = sessionTable,
    evictedSessions' = evictedSessions,
    reqCount' = reqCount,
    fastHits' = fastHits,
    slowEvals' = slowEvals,
    rejectedCount' = rejectedCount,
    invalidRejects' = invalidRejects,
    policyStateCode' = policyStateCode,
    policyEpoch' = policyEpoch,
    policyTransitions' = policyTransitions,
    postCloseOps' = postCloseOps,
    oobFaults' = oobFaults,
    invalidThresholdSeals' = invalidThresholdSeals,
    lastChatSliceUs' = lastChatSliceUs,
    chatSliceYields' = chatSliceYields,
  }

  // Exact-once fault-isolated teardown (even if an intermediate cleanup step faults)
  action faultIsolatedShutdownStep(cleanupFaulted: bool): bool = all {
    closed' = true,
    sessionAlive' = false,
    observerAttached' = false,
    mutexHeld' = false,
    sessionOrder' = [],
    sessionTable' = Set(),
    evictedSessions' = evictedSessions,
    reqCount' = reqCount,
    fastHits' = fastHits,
    slowEvals' = slowEvals,
    rejectedCount' = rejectedCount,
    invalidRejects' = invalidRejects,
    policyStateCode' = policyStateCode,
    policyEpoch' = policyEpoch,
    policyTransitions' = policyTransitions,
    postCloseOps' = postCloseOps,
    oobFaults' = oobFaults,
    invalidThresholdSeals' = invalidThresholdSeals,
    lastChatSliceUs' = lastChatSliceUs,
    chatSliceYields' = chatSliceYields,
    persistedGen' = persistedGen,
    hydratedEntries' = hydratedEntries,
    crossPlaneRetracts' = crossPlaneRetracts,
  }

  action step = {
    nondet newPol = oneOf(Set(0, 1, 2, 3))
    nondet sid = oneOf(Set(1, 2, 3, 4, 5, 6))
    nondet hasState = oneOf(Set(true, false))
    nondet hasQuestion = oneOf(Set(true, false))
    nondet optCnt = oneOf(Set(0, 2, 4))
    nondet probCnt = oneOf(Set(0, 2, 4))
    nondet bestIdx = oneOf(Set(-1, 0, 1, 2, 4))
    nondet minFin = oneOf(Set(true, false))
    nondet minBp = oneOf(Set(-100, 0, 7500, 12000))
    nondet sealFin = oneOf(Set(true, false))
    nondet sealBp = oneOf(Set(0, 8500, 15000))
    nondet rawUs = oneOf(Set(200, 800, 1200, 1500, 4000))
    nondet jitter = oneOf(Set(true, false))
    nondet isHyd = oneOf(Set(true, false))
    nondet isRet = oneOf(Set(true, false))
    nondet faulted = oneOf(Set(true, false))
    any {
      atomicFastHitStep,
      atomicRejectStep,
      casPolicySyncStep(newPol),
      lruSessionAcquireStep(sid),
      guardedSlowEvalStep(hasState, hasQuestion, optCnt, probCnt, bestIdx, minFin, minBp, sealFin, sealBp),
      guardedChatSliceStep(rawUs, jitter),
      guardedPackstoreAndFenceStep(isHyd, isRet, 12),
      faultIsolatedShutdownStep(faulted),
    }
  }

  // Invariants
  val invAtomicCounterConservation: bool =
    reqCount == fastHits + slowEvals and rejectedCount == invalidRejects

  val invPolicyEpochExactOnce: bool =
    policyEpoch == 1 + policyTransitions

  val invBoundedLruBijection: bool =
    and {
      sessionOrder.length() <= MAX_SESSIONS_CAP,
      sessionTable.size() == sessionOrder.length(),
    }

  val invClosedDrainComplete: bool =
    closed implies (not(sessionAlive) and not(observerAttached) and sessionOrder.length() == 0 and sessionTable.size() == 0)

  val invZeroPostCloseAndFirewallClean: bool =
    postCloseOps == 0 and oobFaults == 0 and invalidThresholdSeals == 0 and not(mutexHeld)

  val invVsyncChatEnvelope: bool =
    lastChatSliceUs == 0 or (lastChatSliceUs >= VSYNC_MIN_SLICE_US and lastChatSliceUs <= VSYNC_MAX_SLICE_US)

  val invAll: bool = and {
    invAtomicCounterConservation,
    invPolicyEpochExactOnce,
    invBoundedLruBijection,
    invClosedDrainComplete,
    invZeroPostCloseAndFirewallClean,
    invVsyncChatEnvelope,
  }

  // Deterministic unit runs
  run testAtomicFastHitAndRejectConservation =
    init
      .then(atomicFastHitStep)
      .then(atomicFastHitStep)
      .then(atomicRejectStep)
      .expect(reqCount == 2 and fastHits == 2 and rejectedCount == 1 and invAll)

  run testCasPolicySyncExactOnce =
    init
      .then(casPolicySyncStep(1))
      .then(casPolicySyncStep(1))
      .then(casPolicySyncStep(2))
      .expect(policyEpoch == 3 and policyTransitions == 2 and invAll)

  run testLruSessionEvictionBounded =
    init
      .then(lruSessionAcquireStep(1))
      .then(lruSessionAcquireStep(2))
      .then(lruSessionAcquireStep(3))
      .then(lruSessionAcquireStep(4))
      .then(lruSessionAcquireStep(5))
      .expect(sessionOrder.length() == 4 and sessionTable.size() == 4 and evictedSessions == 1 and not(sessionTable.contains(1)) and invAll)

  run testFailClosedInvalidAndOobRejected =
    init
      .then(guardedSlowEvalStep(true, true, 0, 0, 0, true, 5000, true, 9000))
      .then(guardedSlowEvalStep(true, true, 2, 2, 0, false, 5000, true, 9000))
      .then(guardedSlowEvalStep(true, true, 2, 2, 2, true, 5000, true, 9000))
      .then(guardedSlowEvalStep(true, true, 2, 2, 1, true, 5000, true, 9000))
      .expect(rejectedCount == 3 and slowEvals == 1 and reqCount == 1 and invAll)

  run testVsyncChatSliceClamped =
    init
      .then(guardedChatSliceStep(150, false))
      .expect(lastChatSliceUs == 800 and invAll)
      .then(guardedChatSliceStep(5000, true))
      .expect(lastChatSliceUs == 1500 and chatSliceYields == 1 and invAll)

  run testFaultIsolatedShutdownBlocksPostCloseOps =
    init
      .then(lruSessionAcquireStep(1))
      .then(lruSessionAcquireStep(2))
      .then(faultIsolatedShutdownStep(true))
      .then(guardedSlowEvalStep(true, true, 2, 2, 0, true, 5000, true, 9000))
      .then(guardedChatSliceStep(1200, false))
      .then(guardedPackstoreAndFenceStep(true, false, 99))
      .expect(closed and not(sessionAlive) and not(observerAttached) and sessionOrder.length() == 0 and persistedGen == 0 and hydratedEntries == 0 and invAll)

  run testClosedIdempotentShutdown =
    init
      .then(faultIsolatedShutdownStep(false))
      .then(faultIsolatedShutdownStep(true))
      .expect(closed and not(sessionAlive) and invAll)
}
