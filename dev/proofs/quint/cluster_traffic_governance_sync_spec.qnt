// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: tao3k/kontinuum/proofs/quint/cluster-traffic-governance-sync-spec
// Feature: Quint state-machine model for native std/sync cluster traffic
//   governance, lossless bounded FIFO token-bucket fairness with shared
//   overflow fallback, zero token burn on priority load-shedding, epoch-fenced
//   Bresenham canary scheduling, and fail-closed admin reload guards.

module cluster_traffic_governance_sync_spec {

  pure val MAX_BUCKETS: int = 3
  pure val TOKEN_UNIT: int = 1000
  pure val MAX_WEIGHT: int = 100

  // Priorities: "critical", "standard", "sheddable"
  pure val TENANTS: Set[int] = Set(1, 2, 3, 4, 5)
  pure val PRIORITIES: Set[str] = Set("critical", "standard", "sheddable")

  var burstMilli: int
  var shedLimit: int
  var inflight: int
  var bucketOrder: List[int]
  var buckets: int -> int
  var overflowMilli: int
  var protoEpoch: int
  var canaryEpoch: int
  var canaryTargetActive: bool
  var canaryWeight: int
  var canaryAcc: int
  var staleAborts: int
  var overflowHits: int
  var shedCount: int
  var rateLimitCount: int
  var firewallRejects: int
  var lastStatus: int
  var throttledVictimLost: bool

  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def findFirstFullIdx(order: List[int], bmap: int -> int, burst: int): int =
    order.indices().fold(-1, (acc, i) =>
      if (acc != -1) acc
      else if (bmap.get(order[i]) >= burst) i
      else -1
    )

  pure def removeAtIdx(order: List[int], idx: int): List[int] =
    order.indices().fold(List(), (acc, i) =>
      if (i == idx) acc else acc.append(order[i])
    )

  pure def removeMapKey(bmap: int -> int, key: int): int -> int =
    bmap.keys().exclude(Set(key)).mapBy(k => bmap.get(k))

  pure def clampAllBuckets(bmap: int -> int, newBurst: int): int -> int =
    bmap.keys().mapBy(k => minInt(bmap.get(k), newBurst))

  action init = all {
    burstMilli' = 2000,
    shedLimit' = 1,
    inflight' = 0,
    bucketOrder' = List(),
    buckets' = Map(),
    overflowMilli' = 2000,
    protoEpoch' = 1,
    canaryEpoch' = 1,
    canaryTargetActive' = false,
    canaryWeight' = 0,
    canaryAcc' = 0,
    staleAborts' = 0,
    overflowHits' = 0,
    shedCount' = 0,
    rateLimitCount' = 0,
    firewallRejects' = 0,
    lastStatus' = 200,
    throttledVictimLost' = false,
  }

  action enterInflight = all {
    inflight' = inflight + 1,
    burstMilli' = burstMilli,
    shedLimit' = shedLimit,
    bucketOrder' = bucketOrder,
    buckets' = buckets,
    overflowMilli' = overflowMilli,
    protoEpoch' = protoEpoch,
    canaryEpoch' = canaryEpoch,
    canaryTargetActive' = canaryTargetActive,
    canaryWeight' = canaryWeight,
    canaryAcc' = canaryAcc,
    staleAborts' = staleAborts,
    overflowHits' = overflowHits,
    shedCount' = shedCount,
    rateLimitCount' = rateLimitCount,
    firewallRejects' = firewallRejects,
    lastStatus' = 200,
    throttledVictimLost' = throttledVictimLost,
  }

  action leaveInflight = all {
    inflight' = if (inflight > 0) inflight - 1 else 0,
    burstMilli' = burstMilli,
    shedLimit' = shedLimit,
    bucketOrder' = bucketOrder,
    buckets' = buckets,
    overflowMilli' = overflowMilli,
    protoEpoch' = protoEpoch,
    canaryEpoch' = canaryEpoch,
    canaryTargetActive' = canaryTargetActive,
    canaryWeight' = canaryWeight,
    canaryAcc' = canaryAcc,
    staleAborts' = staleAborts,
    overflowHits' = overflowHits,
    shedCount' = shedCount,
    rateLimitCount' = rateLimitCount,
    firewallRejects' = firewallRejects,
    lastStatus' = 200,
    throttledVictimLost' = throttledVictimLost,
  }

  action admitTenant(tid: int, prio: str, refillMilli: int): bool = {
    val wouldShed = (prio == "sheddable") and (inflight >= shedLimit)
    val prevThrottled = buckets.keys().filter(k => k != tid and buckets.get(k) < burstMilli)
    if (tid.in(buckets.keys())) {
      val refilled = minInt(burstMilli, buckets.get(tid) + refillMilli)
      if (refilled < TOKEN_UNIT) all {
        buckets' = buckets.put(tid, refilled),
        bucketOrder' = bucketOrder,
        overflowMilli' = overflowMilli,
        overflowHits' = overflowHits,
        shedCount' = shedCount,
        rateLimitCount' = rateLimitCount + 1,
        lastStatus' = 429,
        throttledVictimLost' = throttledVictimLost,
        burstMilli' = burstMilli,
        shedLimit' = shedLimit,
        inflight' = inflight,
        protoEpoch' = protoEpoch,
        canaryEpoch' = canaryEpoch,
        canaryTargetActive' = canaryTargetActive,
        canaryWeight' = canaryWeight,
        canaryAcc' = canaryAcc,
        staleAborts' = staleAborts,
        firewallRejects' = firewallRejects,
      } else if (wouldShed) all {
        // Zero token burn on 503 priority load-shed
        buckets' = buckets.put(tid, refilled),
        bucketOrder' = bucketOrder,
        overflowMilli' = overflowMilli,
        overflowHits' = overflowHits,
        shedCount' = shedCount + 1,
        rateLimitCount' = rateLimitCount,
        lastStatus' = 503,
        throttledVictimLost' = throttledVictimLost,
        burstMilli' = burstMilli,
        shedLimit' = shedLimit,
        inflight' = inflight,
        protoEpoch' = protoEpoch,
        canaryEpoch' = canaryEpoch,
        canaryTargetActive' = canaryTargetActive,
        canaryWeight' = canaryWeight,
        canaryAcc' = canaryAcc,
        staleAborts' = staleAborts,
        firewallRejects' = firewallRejects,
      } else all {
        buckets' = buckets.put(tid, refilled - TOKEN_UNIT),
        bucketOrder' = bucketOrder,
        overflowMilli' = overflowMilli,
        overflowHits' = overflowHits,
        shedCount' = shedCount,
        rateLimitCount' = rateLimitCount,
        lastStatus' = 200,
        throttledVictimLost' = throttledVictimLost,
        burstMilli' = burstMilli,
        shedLimit' = shedLimit,
        inflight' = inflight,
        protoEpoch' = protoEpoch,
        canaryEpoch' = canaryEpoch,
        canaryTargetActive' = canaryTargetActive,
        canaryWeight' = canaryWeight,
        canaryAcc' = canaryAcc,
        staleAborts' = staleAborts,
        firewallRejects' = firewallRejects,
      }
    } else {
      val fullIdx =
        if (bucketOrder.length() >= MAX_BUCKETS)
          findFirstFullIdx(bucketOrder, buckets, burstMilli)
        else -1
      val cleanedOrder =
        if (fullIdx >= 0) removeAtIdx(bucketOrder, fullIdx)
        else bucketOrder
      val cleanedBuckets =
        if (fullIdx >= 0) removeMapKey(buckets, bucketOrder[fullIdx])
        else buckets
      val lostThrottled = not(prevThrottled.subseteq(cleanedBuckets.keys()))
      if (cleanedOrder.length() < MAX_BUCKETS) {
        if (wouldShed) all {
          bucketOrder' = cleanedOrder.append(tid),
          buckets' = cleanedBuckets.put(tid, burstMilli),
          overflowMilli' = overflowMilli,
          overflowHits' = overflowHits,
          shedCount' = shedCount + 1,
          rateLimitCount' = rateLimitCount,
          lastStatus' = 503,
          throttledVictimLost' = (throttledVictimLost or lostThrottled),
          burstMilli' = burstMilli,
          shedLimit' = shedLimit,
          inflight' = inflight,
          protoEpoch' = protoEpoch,
          canaryEpoch' = canaryEpoch,
          canaryTargetActive' = canaryTargetActive,
          canaryWeight' = canaryWeight,
          canaryAcc' = canaryAcc,
          staleAborts' = staleAborts,
          firewallRejects' = firewallRejects,
        } else all {
          bucketOrder' = cleanedOrder.append(tid),
          buckets' = cleanedBuckets.put(tid, burstMilli - TOKEN_UNIT),
          overflowMilli' = overflowMilli,
          overflowHits' = overflowHits,
          shedCount' = shedCount,
          rateLimitCount' = rateLimitCount,
          lastStatus' = 200,
          throttledVictimLost' = (throttledVictimLost or lostThrottled),
          burstMilli' = burstMilli,
          shedLimit' = shedLimit,
          inflight' = inflight,
          protoEpoch' = protoEpoch,
          canaryEpoch' = canaryEpoch,
          canaryTargetActive' = canaryTargetActive,
          canaryWeight' = canaryWeight,
          canaryAcc' = canaryAcc,
          staleAborts' = staleAborts,
          firewallRejects' = firewallRejects,
        }
      } else {
        // Saturated with actively throttled tenants: charge shared overflow bucket
        val ovRefilled = minInt(burstMilli, overflowMilli + refillMilli)
        if (ovRefilled < TOKEN_UNIT) all {
          bucketOrder' = cleanedOrder,
          buckets' = cleanedBuckets,
          overflowMilli' = ovRefilled,
          overflowHits' = overflowHits + 1,
          shedCount' = shedCount,
          rateLimitCount' = rateLimitCount + 1,
          lastStatus' = 429,
          throttledVictimLost' = (throttledVictimLost or lostThrottled),
          burstMilli' = burstMilli,
          shedLimit' = shedLimit,
          inflight' = inflight,
          protoEpoch' = protoEpoch,
          canaryEpoch' = canaryEpoch,
          canaryTargetActive' = canaryTargetActive,
          canaryWeight' = canaryWeight,
          canaryAcc' = canaryAcc,
          staleAborts' = staleAborts,
          firewallRejects' = firewallRejects,
        } else if (wouldShed) all {
          bucketOrder' = cleanedOrder,
          buckets' = cleanedBuckets,
          overflowMilli' = ovRefilled,
          overflowHits' = overflowHits + 1,
          shedCount' = shedCount + 1,
          rateLimitCount' = rateLimitCount,
          lastStatus' = 503,
          throttledVictimLost' = (throttledVictimLost or lostThrottled),
          burstMilli' = burstMilli,
          shedLimit' = shedLimit,
          inflight' = inflight,
          protoEpoch' = protoEpoch,
          canaryEpoch' = canaryEpoch,
          canaryTargetActive' = canaryTargetActive,
          canaryWeight' = canaryWeight,
          canaryAcc' = canaryAcc,
          staleAborts' = staleAborts,
          firewallRejects' = firewallRejects,
        } else all {
          bucketOrder' = cleanedOrder,
          buckets' = cleanedBuckets,
          overflowMilli' = ovRefilled - TOKEN_UNIT,
          overflowHits' = overflowHits + 1,
          shedCount' = shedCount,
          rateLimitCount' = rateLimitCount,
          lastStatus' = 200,
          throttledVictimLost' = (throttledVictimLost or lostThrottled),
          burstMilli' = burstMilli,
          shedLimit' = shedLimit,
          inflight' = inflight,
          protoEpoch' = protoEpoch,
          canaryEpoch' = canaryEpoch,
          canaryTargetActive' = canaryTargetActive,
          canaryWeight' = canaryWeight,
          canaryAcc' = canaryAcc,
          staleAborts' = staleAborts,
          firewallRejects' = firewallRejects,
        }
      }
    }
  }

  action setCanary(targetActive: bool, weight: int, targetSafe: bool): bool =
    if (not(targetSafe) or weight < 0 or weight > MAX_WEIGHT or (weight > 0 and not(targetActive))) all {
      firewallRejects' = firewallRejects + 1,
      lastStatus' = 400,
      burstMilli' = burstMilli,
      shedLimit' = shedLimit,
      inflight' = inflight,
      bucketOrder' = bucketOrder,
      buckets' = buckets,
      overflowMilli' = overflowMilli,
      protoEpoch' = protoEpoch,
      canaryEpoch' = canaryEpoch,
      canaryTargetActive' = canaryTargetActive,
      canaryWeight' = canaryWeight,
      canaryAcc' = canaryAcc,
      staleAborts' = staleAborts,
      overflowHits' = overflowHits,
      shedCount' = shedCount,
      rateLimitCount' = rateLimitCount,
      throttledVictimLost' = throttledVictimLost,
    } else all {
      canaryEpoch' = canaryEpoch + 1,
      canaryTargetActive' = targetActive,
      canaryWeight' = if (targetActive) weight else 0,
      canaryAcc' = 0,
      lastStatus' = 200,
      burstMilli' = burstMilli,
      shedLimit' = shedLimit,
      inflight' = inflight,
      bucketOrder' = bucketOrder,
      buckets' = buckets,
      overflowMilli' = overflowMilli,
      protoEpoch' = protoEpoch,
      staleAborts' = staleAborts,
      overflowHits' = overflowHits,
      shedCount' = shedCount,
      rateLimitCount' = rateLimitCount,
      firewallRejects' = firewallRejects,
      throttledVictimLost' = throttledVictimLost,
    }

  action stepCanary(observedEpoch: int): bool =
    if (observedEpoch != canaryEpoch) all {
      staleAborts' = staleAborts + 1,
      lastStatus' = 200,
      burstMilli' = burstMilli,
      shedLimit' = shedLimit,
      inflight' = inflight,
      bucketOrder' = bucketOrder,
      buckets' = buckets,
      overflowMilli' = overflowMilli,
      protoEpoch' = protoEpoch,
      canaryEpoch' = canaryEpoch,
      canaryTargetActive' = canaryTargetActive,
      canaryWeight' = canaryWeight,
      canaryAcc' = canaryAcc,
      overflowHits' = overflowHits,
      shedCount' = shedCount,
      rateLimitCount' = rateLimitCount,
      firewallRejects' = firewallRejects,
      throttledVictimLost' = throttledVictimLost,
    } else {
      val nxt = canaryAcc + canaryWeight
      all {
        canaryAcc' = if (nxt >= MAX_WEIGHT) nxt - MAX_WEIGHT else nxt,
        lastStatus' = 200,
        burstMilli' = burstMilli,
        shedLimit' = shedLimit,
        inflight' = inflight,
        bucketOrder' = bucketOrder,
        buckets' = buckets,
        overflowMilli' = overflowMilli,
        protoEpoch' = protoEpoch,
        canaryEpoch' = canaryEpoch,
        canaryTargetActive' = canaryTargetActive,
        canaryWeight' = canaryWeight,
        staleAborts' = staleAborts,
        overflowHits' = overflowHits,
        shedCount' = shedCount,
        rateLimitCount' = rateLimitCount,
        firewallRejects' = firewallRejects,
        throttledVictimLost' = throttledVictimLost,
      }
    }

  action reloadProto(newBurstMilli: int, newShedLimit: int, newWeight: int,
                     pathSafe: bool, headersSafe: bool, resetBuckets: bool): bool =
    if (not(pathSafe) or not(headersSafe) or newBurstMilli < TOKEN_UNIT or
        newShedLimit < 0 or newWeight < 0 or newWeight > MAX_WEIGHT) all {
      firewallRejects' = firewallRejects + 1,
      lastStatus' = 400,
      burstMilli' = burstMilli,
      shedLimit' = shedLimit,
      inflight' = inflight,
      bucketOrder' = bucketOrder,
      buckets' = buckets,
      overflowMilli' = overflowMilli,
      protoEpoch' = protoEpoch,
      canaryEpoch' = canaryEpoch,
      canaryTargetActive' = canaryTargetActive,
      canaryWeight' = canaryWeight,
      canaryAcc' = canaryAcc,
      staleAborts' = staleAborts,
      overflowHits' = overflowHits,
      shedCount' = shedCount,
      rateLimitCount' = rateLimitCount,
      throttledVictimLost' = throttledVictimLost,
    } else {
      val effWeight = if (canaryTargetActive) newWeight else 0
      val weightChanged = effWeight != canaryWeight
      all {
        burstMilli' = newBurstMilli,
        shedLimit' = newShedLimit,
        bucketOrder' = if (resetBuckets) List() else bucketOrder,
        buckets' = if (resetBuckets) Map() else clampAllBuckets(buckets, newBurstMilli),
        overflowMilli' = if (resetBuckets) newBurstMilli else minInt(overflowMilli, newBurstMilli),
        protoEpoch' = protoEpoch + 1,
        canaryEpoch' = if (weightChanged) canaryEpoch + 1 else canaryEpoch,
        canaryTargetActive' = canaryTargetActive,
        canaryWeight' = effWeight,
        canaryAcc' = if (weightChanged) 0 else canaryAcc,
        lastStatus' = 200,
        inflight' = inflight,
        staleAborts' = staleAborts,
        overflowHits' = overflowHits,
        shedCount' = shedCount,
        rateLimitCount' = rateLimitCount,
        firewallRejects' = firewallRejects,
        throttledVictimLost' = throttledVictimLost,
      }
    }

  action step = any {
    enterInflight,
    leaveInflight,
    nondet tid = oneOf(TENANTS)
    nondet prio = oneOf(PRIORITIES)
    nondet refill = oneOf(Set(0, 500, 1000, 2000))
    admitTenant(tid, prio, refill),
    nondet active = oneOf(Set(true, false))
    nondet w = oneOf(Set(0, 25, 50, 100, 150))
    nondet safe = oneOf(Set(true, false))
    setCanary(active, w, safe),
    nondet obs = oneOf(Set(canaryEpoch, if (canaryEpoch > 1) canaryEpoch - 1 else 0))
    stepCanary(obs),
    nondet nb = oneOf(Set(1000, 2000, 3000))
    nondet ns = oneOf(Set(0, 1, 2))
    nondet nw = oneOf(Set(0, 40, 100, 120))
    nondet ps = oneOf(Set(true, false))
    nondet hs = oneOf(Set(true, false))
    nondet rb = oneOf(Set(true, false))
    reloadProto(nb, ns, nw, ps, hs, rb),
  }

  val invInflightNonNeg = inflight >= 0
  val invBucketsBounded =
    bucketOrder.length() <= MAX_BUCKETS and
    buckets.keys().size() == bucketOrder.length() and
    buckets.keys().forall(k => buckets.get(k) >= 0 and buckets.get(k) <= burstMilli)
  val invOverflowBounded = overflowMilli >= 0 and overflowMilli <= burstMilli
  val invCanaryBounds =
    canaryWeight >= 0 and canaryWeight <= MAX_WEIGHT and
    canaryAcc >= 0 and canaryAcc < MAX_WEIGHT and
    (not(canaryTargetActive) implies canaryWeight == 0)
  val invNoThrottledEviction = not(throttledVictimLost)
  val invEpochsPositive = protoEpoch >= 1 and canaryEpoch >= 1

  val invAll = all {
    invInflightNonNeg,
    invBucketsBounded,
    invOverflowBounded,
    invCanaryBounds,
    invNoThrottledEviction,
    invEpochsPositive,
  }

  // Deterministic verification runs
  run testSaturatedOverflowPreservesThrottled =
    init
      .then(admitTenant(1, "standard", 0))
      .then(admitTenant(1, "standard", 0))
      .then(admitTenant(2, "standard", 0))
      .then(admitTenant(3, "standard", 0))
      // All 3 slots actively throttled (< 2000); tenant 4 MUST use overflow, NOT evict tenant 1!
      .then(admitTenant(4, "standard", 0))
      .expect(
        buckets.keys().contains(1) and
        buckets.get(1) == 0 and
        overflowHits == 1 and
        bucketOrder.length() == MAX_BUCKETS and
        invAll
      )

  run testLosslessReclaimFullBucket =
    init
      .then(admitTenant(1, "standard", 0))
      .then(admitTenant(2, "standard", 0))
      .then(admitTenant(3, "standard", 0))
      // Refill tenant 1 back to full burst (2000) via sheddable 503 with refill=2000
      .then(enterInflight)
      .then(admitTenant(1, "sheddable", 2000))
      // Now tenant 4 can losslessly reclaim tenant 1 without overflow
      .then(admitTenant(4, "standard", 0))
      .expect(
        buckets.keys().contains(4) and
        overflowHits == 0 and
        bucketOrder.length() == MAX_BUCKETS and
        invAll
      )

  run testZeroTokenBurnOnPriorityShedProtectsCritical =
    init
      .then(admitTenant(1, "standard", 0))
      // Tenant 1 has 1000 milli-tokens remaining; trigger overload
      .then(enterInflight)
      .then(admitTenant(1, "sheddable", 0))
      .expect(lastStatus == 503 and buckets.get(1) == 1000)
      .then(admitTenant(1, "critical", 0))
      .expect(lastStatus == 200 and buckets.get(1) == 0 and invAll)

  run testStaleCanaryEpochAbortsWithoutPollution =
    init
      .then(setCanary(true, 60, true))
      .then(setCanary(false, 0, true))
      // Stale step from epoch 2 after epoch moved to 3 MUST NOT mutate canaryAcc!
      .then(stepCanary(2))
      .expect(canaryAcc == 0 and staleAborts == 1 and invAll)

  run testUnsafeReloadAndCanaryFirewall =
    init
      .then(reloadProto(2000, 1, 50, false, true, false))
      .then(reloadProto(2000, 1, 50, true, false, false))
      .then(setCanary(false, 50, true))
      .then(setCanary(true, 50, false))
      .expect(protoEpoch == 1 and canaryEpoch == 1 and firewallRejects == 4 and invAll)

  run testLeaveInflightSaturatesAtZero =
    init
      .then(leaveInflight)
      .then(leaveInflight)
      .then(enterInflight)
      .then(leaveInflight)
      .then(leaveInflight)
      .expect(inflight == 0 and invAll)
}
