// -*- Quint -*-
// Formal Stateful Protocol Model for `Std.Cache` Common Domain, Zero-Leak
// Resource Conservation, Pin/TTL Protection, Causal Epoch Fences &
// `ExecutionEngineProto.` CLOS-MOP (`dev/proofs/quint/std_cache_domain_and_inference_mop_spec.qnt`).

module std_cache_domain_and_inference_mop_spec {

  type EntryRec = {
    scope: int,
    lastHit: int,
    ttlExpire: int,
    epoch: int,
    pins: int
  }

  pure val CAP = 4
  pure val U64_BOUND = 100000
  pure val MAX_KEY = 6

  var entries: int -> EntryRec
  var totalRetained: int
  var totalReleased: int
  var currentEpoch: int
  var nowMs: int
  var cacheClosed: bool
  var engineActivePlan: bool
  var enginePlanRefcount: int
  var engineBatchExecs: int

  pure def entryEvictable(e: EntryRec, now: int): bool =
    e.pins == 0 and (e.ttlExpire == 0 or now >= e.ttlExpire)

  pure def evictableKeys(m: int -> EntryRec, now: int): Set[int] =
    m.keys().filter(k => entryEvictable(m.get(k), now))

  action init = all {
    entries' = Map(),
    totalRetained' = 0,
    totalReleased' = 0,
    currentEpoch' = 0,
    nowMs' = 10,
    cacheClosed' = false,
    engineActivePlan' = true,
    enginePlanRefcount' = 1,
    engineBatchExecs' = 0
  }

  action tickClock = all {
    nowMs' = if (nowMs + 5 <= U64_BOUND) nowMs + 5 else U64_BOUND,
    entries' = entries,
    totalRetained' = totalRetained,
    totalReleased' = totalReleased,
    currentEpoch' = currentEpoch,
    cacheClosed' = cacheClosed,
    engineActivePlan' = engineActivePlan,
    enginePlanRefcount' = enginePlanRefcount,
    engineBatchExecs' = engineBatchExecs
  }

  action insertOrUpdate(k: int, sc: int, ep: int): bool = all {
    not(cacheClosed),
    k >= 1 and k <= MAX_KEY,
    ep >= currentEpoch,
    if (entries.keys().contains(k)) {
      val old = entries.get(k)
      all {
        entries' = entries.put(k, {
          scope: old.scope,
          lastHit: nowMs,
          ttlExpire: old.ttlExpire,
          epoch: if (ep > old.epoch) ep else old.epoch,
          pins: old.pins
        }),
        totalRetained' = totalRetained,
        totalReleased' = totalReleased,
        currentEpoch' = if (ep > currentEpoch) ep else currentEpoch
      }
    } else if (entries.keys().size() < CAP) {
      all {
        entries' = entries.put(k, { scope: sc, lastHit: nowMs, ttlExpire: 0, epoch: ep, pins: 0 }),
        totalRetained' = totalRetained + 1,
        totalReleased' = totalReleased,
        currentEpoch' = if (ep > currentEpoch) ep else currentEpoch
      }
    } else {
      val evs = evictableKeys(entries, nowMs)
      all {
        evs.size() > 0,
        nondet victim = evs.oneOf()
        val reduced = entries.keys().exclude(Set(victim)).mapBy(x => entries.get(x))
        all {
          entries' = reduced.put(k, { scope: sc, lastHit: nowMs, ttlExpire: 0, epoch: ep, pins: 0 }),
          totalRetained' = totalRetained + 1,
          totalReleased' = totalReleased + 1,
          currentEpoch' = if (ep > currentEpoch) ep else currentEpoch
        }
      }
    },
    nowMs' = nowMs,
    cacheClosed' = cacheClosed,
    engineActivePlan' = engineActivePlan,
    enginePlanRefcount' = enginePlanRefcount,
    engineBatchExecs' = engineBatchExecs
  }

  action pinEntry(k: int): bool = all {
    not(cacheClosed),
    entries.keys().contains(k),
    val e = entries.get(k)
    entries' = entries.put(k, { ...e, pins: e.pins + 1 }),
    totalRetained' = totalRetained,
    totalReleased' = totalReleased,
    currentEpoch' = currentEpoch,
    nowMs' = nowMs,
    cacheClosed' = cacheClosed,
    engineActivePlan' = engineActivePlan,
    enginePlanRefcount' = enginePlanRefcount,
    engineBatchExecs' = engineBatchExecs
  }

  action unpinEntry(k: int): bool = all {
    not(cacheClosed),
    entries.keys().contains(k),
    val e = entries.get(k)
    all {
      e.pins > 0,
      entries' = entries.put(k, { ...e, pins: e.pins - 1 })
    },
    totalRetained' = totalRetained,
    totalReleased' = totalReleased,
    currentEpoch' = currentEpoch,
    nowMs' = nowMs,
    cacheClosed' = cacheClosed,
    engineActivePlan' = engineActivePlan,
    enginePlanRefcount' = enginePlanRefcount,
    engineBatchExecs' = engineBatchExecs
  }

  action pinTtlEntry(k: int, ttl: int): bool = all {
    not(cacheClosed),
    ttl >= 0 and ttl <= 100,
    entries.keys().contains(k),
    val e = entries.get(k)
    val cand = if (nowMs + ttl > U64_BOUND) U64_BOUND else nowMs + ttl
    val nextExp = if (cand > e.ttlExpire) cand else e.ttlExpire
    entries' = entries.put(k, { ...e, ttlExpire: nextExp, lastHit: nowMs }),
    totalRetained' = totalRetained,
    totalReleased' = totalReleased,
    currentEpoch' = currentEpoch,
    nowMs' = nowMs,
    cacheClosed' = cacheClosed,
    engineActivePlan' = engineActivePlan,
    enginePlanRefcount' = enginePlanRefcount,
    engineBatchExecs' = engineBatchExecs
  }

  action evictOne = all {
    not(cacheClosed),
    val evs = evictableKeys(entries, nowMs)
    all {
      evs.size() > 0,
      nondet victim = evs.oneOf()
      all {
        entries' = entries.keys().exclude(Set(victim)).mapBy(x => entries.get(x)),
        totalRetained' = totalRetained,
        totalReleased' = totalReleased + 1,
        currentEpoch' = currentEpoch,
        nowMs' = nowMs,
        cacheClosed' = cacheClosed,
        engineActivePlan' = engineActivePlan,
        enginePlanRefcount' = enginePlanRefcount,
        engineBatchExecs' = engineBatchExecs
      }
    }
  }

  action invalidateEpoch(fence: int): bool = all {
    not(cacheClosed),
    fence >= currentEpoch,
    val keptKeys = entries.keys().filter(k => entries.get(k).epoch >= fence)
    val removedCnt = entries.keys().size() - keptKeys.size()
    all {
      entries' = keptKeys.mapBy(k => entries.get(k)),
      totalRetained' = totalRetained,
      totalReleased' = totalReleased + removedCnt,
      currentEpoch' = fence,
      nowMs' = nowMs,
      cacheClosed' = cacheClosed,
      engineActivePlan' = engineActivePlan,
      enginePlanRefcount' = enginePlanRefcount,
      engineBatchExecs' = engineBatchExecs
    }
  }

  action closeCache = all {
    not(cacheClosed),
    val liveCnt = entries.keys().size()
    all {
      entries' = Map(),
      totalRetained' = totalRetained,
      totalReleased' = totalReleased + liveCnt,
      currentEpoch' = currentEpoch,
      nowMs' = nowMs,
      cacheClosed' = true,
      engineActivePlan' = engineActivePlan,
      enginePlanRefcount' = enginePlanRefcount,
      engineBatchExecs' = engineBatchExecs
    }
  }

  action engineHotswapPlan = all {
    engineActivePlan,
    enginePlanRefcount >= 1,
    entries' = entries,
    totalRetained' = totalRetained,
    totalReleased' = totalReleased,
    currentEpoch' = currentEpoch,
    nowMs' = nowMs,
    cacheClosed' = cacheClosed,
    engineActivePlan' = true,
    enginePlanRefcount' = 1,
    engineBatchExecs' = engineBatchExecs + 1
  }

  action engineDestroy = all {
    engineActivePlan,
    entries' = entries,
    totalRetained' = totalRetained,
    totalReleased' = totalReleased,
    currentEpoch' = currentEpoch,
    nowMs' = nowMs,
    cacheClosed' = cacheClosed,
    engineActivePlan' = false,
    enginePlanRefcount' = 0,
    engineBatchExecs' = engineBatchExecs
  }

  action step = any {
    tickClock,
    nondet k = 1.to(MAX_KEY).oneOf()
    nondet sc = Set(1, 2).oneOf()
    insertOrUpdate(k, sc, currentEpoch),
    nondet k = 1.to(MAX_KEY).oneOf()
    pinEntry(k),
    nondet k = 1.to(MAX_KEY).oneOf()
    unpinEntry(k),
    nondet k = 1.to(MAX_KEY).oneOf()
    nondet ttl = Set(10, 30).oneOf()
    pinTtlEntry(k, ttl),
    evictOne,
    invalidateEpoch(currentEpoch + 1),
    closeCache,
    engineHotswapPlan,
    engineDestroy
  }

  // ── Safety Invariants ─────────────────────────────────────────────────────

  val invCapacityBounded =
    entries.keys().size() <= CAP

  val invZeroLeakConservation =
    totalRetained == totalReleased + entries.keys().size()

  val invClosedCacheEmptyAndZeroLeak =
    cacheClosed implies (entries.keys().size() == 0 and totalReleased == totalRetained)

  val invTtlBoundedAndNonNeg =
    entries.keys().forall(k =>
      entries.get(k).pins >= 0 and
      entries.get(k).ttlExpire >= 0 and
      entries.get(k).ttlExpire <= U64_BOUND)

  val invEngineAdmissibilityCoherent =
    (not(engineActivePlan) implies enginePlanRefcount == 0) and
    (engineActivePlan implies enginePlanRefcount >= 1)

  val invMaster = all {
    invCapacityBounded,
    invZeroLeakConservation,
    invClosedCacheEmptyAndZeroLeak,
    invTtlBoundedAndNonNeg,
    invEngineAdmissibilityCoherent
  }

  // ── Deterministic Run Tests ───────────────────────────────────────────────

  run pinAndEpochZeroLeakTest = {
    init
      .then(insertOrUpdate(1, 1, 0))
      .then(insertOrUpdate(2, 1, 0))
      .then(pinTtlEntry(1, 20))
      .then(pinEntry(2))
      .then(invalidateEpoch(1))
      .expect(entries.keys().size() == 0 and totalRetained == 2 and totalReleased == 2)
      .then(insertOrUpdate(3, 2, 1))
      .then(closeCache)
      .expect(invMaster)
  }

  run engineLifecycleSafetyTest = {
    init
      .then(engineHotswapPlan)
      .then(engineHotswapPlan)
      .expect(engineActivePlan and enginePlanRefcount == 1 and engineBatchExecs == 2)
      .then(engineDestroy)
      .expect(not(engineActivePlan) and enginePlanRefcount == 0 and invMaster)
  }
}
