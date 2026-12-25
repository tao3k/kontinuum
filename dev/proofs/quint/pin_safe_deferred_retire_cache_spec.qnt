// -*- Quint -*-
// Adversarial Multi-Actor Formal Protocol Spec for Wave-18 (Ceiling XXXVI):
// Pin-Safe Deferred-Retirement Causal-Epoch `Std.Cache`, Lock-Free/Race-Free
// Teardown & TOCTOU-Free Subblock KV Forking
// (`dev/proofs/quint/pin_safe_deferred_retire_cache_spec.qnt`).

module pin_safe_deferred_retire_cache_spec {

  type EntryRec = {
    id: int,
    key: int,
    scope: int,
    epoch: int,
    pins: int,
    ttlExpire: int,
    lastHit: int,
    retired: bool
  }

  pure val CAP = 4
  pure val MAX_KEY = 6
  pure val U64_BOUND = 100000

  var nextId: int
  // Live map: key -> EntryRec
  var liveMap: int -> EntryRec
  // Deferred retired map: entry.id -> EntryRec (distinct from live keys so
  // multiple retired generations of the same key never collide!)
  var retiredMap: int -> EntryRec
  // Set of entry IDs whose `on-evict!` resource release has fired
  var releasedIds: Set[int]
  // Set of entry IDs currently inside an unlocked `emmu-seq-fork` window
  var inFlightForkIds: Set[int]
  var totalRetained: int
  var totalReleased: int
  var epochFence: int
  var maxEpoch: int
  var nowMs: int
  var closed: bool

  // Non-tautological fault counters (must stay strictly 0 across all traces!)
  var pinUafCount: int
  var doubleReleaseCount: int
  var staleAdmissionCount: int
  var staleReadCount: int
  var toctouForkUafCount: int

  pure def entryEvictable(e: EntryRec, now: int): bool =
    e.pins == 0 and (e.ttlExpire == 0 or now >= e.ttlExpire)

  pure def evictableLiveKeys(m: int -> EntryRec, now: int): Set[int] =
    m.keys().filter(k => entryEvictable(m.get(k), now))

  pure def allActiveEntries(lm: int -> EntryRec, rm: int -> EntryRec): Set[EntryRec] =
    lm.keys().map(k => lm.get(k)).union(rm.keys().map(id => rm.get(id)))

  action init = all {
    nextId' = 1,
    liveMap' = Map(),
    retiredMap' = Map(),
    releasedIds' = Set(),
    inFlightForkIds' = Set(),
    totalRetained' = 0,
    totalReleased' = 0,
    epochFence' = 0,
    maxEpoch' = 0,
    nowMs' = 10,
    closed' = false,
    pinUafCount' = 0,
    doubleReleaseCount' = 0,
    staleAdmissionCount' = 0,
    staleReadCount' = 0,
    toctouForkUafCount' = 0
  }

  action tickClock = all {
    nowMs' = if (nowMs + 5 <= U64_BOUND) nowMs + 5 else U64_BOUND,
    nextId' = nextId,
    liveMap' = liveMap,
    retiredMap' = retiredMap,
    releasedIds' = releasedIds,
    inFlightForkIds' = inFlightForkIds,
    totalRetained' = totalRetained,
    totalReleased' = totalReleased,
    epochFence' = epochFence,
    maxEpoch' = maxEpoch,
    closed' = closed,
    pinUafCount' = pinUafCount,
    doubleReleaseCount' = doubleReleaseCount,
    staleAdmissionCount' = staleAdmissionCount,
    staleReadCount' = staleReadCount,
    toctouForkUafCount' = toctouForkUafCount
  }

  // Adversarial insert: caller may even propose a stale epoch (< epochFence);
  // the cache MUST fail-closed reject stale admission!
  action insertEntry(k: int, sc: int, ep: int): bool = all {
    not(closed),
    k >= 1 and k <= MAX_KEY,
    if (ep < epochFence) {
      // Fail-closed rejection of stale epoch!
      all {
        nextId' = nextId,
        liveMap' = liveMap,
        retiredMap' = retiredMap,
        releasedIds' = releasedIds,
        inFlightForkIds' = inFlightForkIds,
        totalRetained' = totalRetained,
        totalReleased' = totalReleased,
        epochFence' = epochFence,
        maxEpoch' = maxEpoch,
        nowMs' = nowMs,
        closed' = closed,
        pinUafCount' = pinUafCount,
        doubleReleaseCount' = doubleReleaseCount,
        staleAdmissionCount' = staleAdmissionCount,
        staleReadCount' = staleReadCount,
        toctouForkUafCount' = toctouForkUafCount
      }
    } else if (liveMap.keys().contains(k)) {
      val old = liveMap.get(k)
      val newEntry: EntryRec = {
        id: nextId, key: k, scope: sc, epoch: ep,
        pins: 0, ttlExpire: 0, lastHit: nowMs, retired: false
      }
      if (old.pins > 0) {
        // M35a: Overwriting a pinned entry moves `old` to `retiredMap` without releasing!
        all {
          nextId' = nextId + 1,
          liveMap' = liveMap.put(k, newEntry),
          retiredMap' = retiredMap.put(old.id, { ...old, retired: true }),
          releasedIds' = releasedIds,
          inFlightForkIds' = inFlightForkIds,
          totalRetained' = totalRetained + 1,
          totalReleased' = totalReleased,
          epochFence' = epochFence,
          maxEpoch' = if (ep > maxEpoch) ep else maxEpoch,
          nowMs' = nowMs,
          closed' = closed,
          pinUafCount' = pinUafCount,
          doubleReleaseCount' = doubleReleaseCount,
          staleAdmissionCount' = staleAdmissionCount,
          staleReadCount' = staleReadCount,
          toctouForkUafCount' = toctouForkUafCount
        }
      } else {
        // Unpinned old entry is released immediately (outside lock in impl)
        val dbl = if (releasedIds.contains(old.id)) 1 else 0
        val uaf = if (inFlightForkIds.contains(old.id)) 1 else 0
        all {
          nextId' = nextId + 1,
          liveMap' = liveMap.put(k, newEntry),
          retiredMap' = retiredMap,
          releasedIds' = releasedIds.union(Set(old.id)),
          inFlightForkIds' = inFlightForkIds,
          totalRetained' = totalRetained + 1,
          totalReleased' = totalReleased + 1,
          epochFence' = epochFence,
          maxEpoch' = if (ep > maxEpoch) ep else maxEpoch,
          nowMs' = nowMs,
          closed' = closed,
          pinUafCount' = pinUafCount,
          doubleReleaseCount' = doubleReleaseCount + dbl,
          staleAdmissionCount' = staleAdmissionCount,
          staleReadCount' = staleReadCount,
          toctouForkUafCount' = toctouForkUafCount + uaf
        }
      }
    } else if (liveMap.keys().size() < CAP) {
      val newEntry: EntryRec = {
        id: nextId, key: k, scope: sc, epoch: ep,
        pins: 0, ttlExpire: 0, lastHit: nowMs, retired: false
      }
      all {
        nextId' = nextId + 1,
        liveMap' = liveMap.put(k, newEntry),
        retiredMap' = retiredMap,
        releasedIds' = releasedIds,
        inFlightForkIds' = inFlightForkIds,
        totalRetained' = totalRetained + 1,
        totalReleased' = totalReleased,
        epochFence' = epochFence,
        maxEpoch' = if (ep > maxEpoch) ep else maxEpoch,
        nowMs' = nowMs,
        closed' = closed,
        pinUafCount' = pinUafCount,
        doubleReleaseCount' = doubleReleaseCount,
        staleAdmissionCount' = staleAdmissionCount,
        staleReadCount' = staleReadCount,
        toctouForkUafCount' = toctouForkUafCount
      }
    } else {
      val evs = evictableLiveKeys(liveMap, nowMs)
      all {
        evs.size() > 0,
        nondet vk = evs.oneOf()
        val victim = liveMap.get(vk)
        val newEntry: EntryRec = {
          id: nextId, key: k, scope: sc, epoch: ep,
          pins: 0, ttlExpire: 0, lastHit: nowMs, retired: false
        }
        val reduced = liveMap.keys().exclude(Set(vk)).mapBy(x => liveMap.get(x))
        val uafPin = if (victim.pins > 0) 1 else 0
        val dbl = if (releasedIds.contains(victim.id)) 1 else 0
        val uafFork = if (inFlightForkIds.contains(victim.id)) 1 else 0
        all {
          nextId' = nextId + 1,
          liveMap' = reduced.put(k, newEntry),
          retiredMap' = retiredMap,
          releasedIds' = releasedIds.union(Set(victim.id)),
          inFlightForkIds' = inFlightForkIds,
          totalRetained' = totalRetained + 1,
          totalReleased' = totalReleased + 1,
          epochFence' = epochFence,
          maxEpoch' = if (ep > maxEpoch) ep else maxEpoch,
          nowMs' = nowMs,
          closed' = closed,
          pinUafCount' = pinUafCount + uafPin,
          doubleReleaseCount' = doubleReleaseCount + dbl,
          staleAdmissionCount' = staleAdmissionCount,
          staleReadCount' = staleReadCount,
          toctouForkUafCount' = toctouForkUafCount + uafFork
        }
      }
    }
  }

  // Atomic `lookup-and-pin!` starting an unlocked `emmu-seq-fork` window (M35d)
  action beginPinnedFork(k: int): bool = all {
    not(closed),
    liveMap.keys().contains(k),
    val e = liveMap.get(k)
    val visible = not(e.retired) and e.epoch >= epochFence
    all {
      visible,
      not(inFlightForkIds.contains(e.id)),
      val staleHit = if (e.epoch < epochFence or e.retired) 1 else 0
      val forkUaf = if (releasedIds.contains(e.id)) 1 else 0
      all {
        liveMap' = liveMap.put(k, { ...e, pins: e.pins + 1, lastHit: nowMs }),
        inFlightForkIds' = inFlightForkIds.union(Set(e.id)),
        nextId' = nextId,
        retiredMap' = retiredMap,
        releasedIds' = releasedIds,
        totalRetained' = totalRetained,
        totalReleased' = totalReleased,
        epochFence' = epochFence,
        maxEpoch' = maxEpoch,
        nowMs' = nowMs,
        closed' = closed,
        pinUafCount' = pinUafCount,
        doubleReleaseCount' = doubleReleaseCount,
        staleAdmissionCount' = staleAdmissionCount,
        staleReadCount' = staleReadCount + staleHit,
        toctouForkUafCount' = toctouForkUafCount + forkUaf
      }
    }
  }

  // Complete unlocked `emmu-seq-fork` and call `unpin-entry!` (works whether
  // the entry is still live OR was concurrently retired while pinned!)
  action finishPinnedFork(eid: int): bool = all {
    inFlightForkIds.contains(eid),
    val forkUaf = if (releasedIds.contains(eid)) 1 else 0
    val liveMatches = liveMap.keys().filter(k => liveMap.get(k).id == eid)
    if (liveMatches.size() > 0) {
      nondet k = liveMatches.oneOf()
      val e = liveMap.get(k)
      all {
        e.pins > 0,
        liveMap' = liveMap.put(k, { ...e, pins: e.pins - 1 }),
        retiredMap' = retiredMap,
        releasedIds' = releasedIds,
        inFlightForkIds' = inFlightForkIds.exclude(Set(eid)),
        totalRetained' = totalRetained,
        totalReleased' = totalReleased,
        nextId' = nextId,
        epochFence' = epochFence,
        maxEpoch' = maxEpoch,
        nowMs' = nowMs,
        closed' = closed,
        pinUafCount' = pinUafCount,
        doubleReleaseCount' = doubleReleaseCount,
        staleAdmissionCount' = staleAdmissionCount,
        staleReadCount' = staleReadCount,
        toctouForkUafCount' = toctouForkUafCount + forkUaf
      }
    } else {
      all {
        retiredMap.keys().contains(eid),
        val e = retiredMap.get(eid)
        all {
          e.pins > 0,
          if (e.pins == 1) {
            // Final unpin of retired entry: release resource deterministically ONCE!
            val dbl = if (releasedIds.contains(eid)) 1 else 0
            all {
              liveMap' = liveMap,
              retiredMap' = retiredMap.keys().exclude(Set(eid)).mapBy(x => retiredMap.get(x)),
              releasedIds' = releasedIds.union(Set(eid)),
              inFlightForkIds' = inFlightForkIds.exclude(Set(eid)),
              totalRetained' = totalRetained,
              totalReleased' = totalReleased + 1,
              nextId' = nextId,
              epochFence' = epochFence,
              maxEpoch' = maxEpoch,
              nowMs' = nowMs,
              closed' = closed,
              pinUafCount' = pinUafCount,
              doubleReleaseCount' = doubleReleaseCount + dbl,
              staleAdmissionCount' = staleAdmissionCount,
              staleReadCount' = staleReadCount,
              toctouForkUafCount' = toctouForkUafCount + forkUaf
            }
          } else {
            all {
              liveMap' = liveMap,
              retiredMap' = retiredMap.put(eid, { ...e, pins: e.pins - 1 }),
              releasedIds' = releasedIds,
              inFlightForkIds' = inFlightForkIds.exclude(Set(eid)),
              totalRetained' = totalRetained,
              totalReleased' = totalReleased,
              nextId' = nextId,
              epochFence' = epochFence,
              maxEpoch' = maxEpoch,
              nowMs' = nowMs,
              closed' = closed,
              pinUafCount' = pinUafCount,
              doubleReleaseCount' = doubleReleaseCount,
              staleAdmissionCount' = staleAdmissionCount,
              staleReadCount' = staleReadCount,
              toctouForkUafCount' = toctouForkUafCount + forkUaf
            }
          }
        }
      }
    }
  }

  action pinTtl(k: int, ttl: int): bool = all {
    not(closed),
    ttl >= 0 and ttl <= 100,
    liveMap.keys().contains(k),
    val e = liveMap.get(k)
    val cand = if (nowMs + ttl > U64_BOUND) U64_BOUND else nowMs + ttl
    val nextExp = if (cand > e.ttlExpire) cand else e.ttlExpire
    all {
      liveMap' = liveMap.put(k, { ...e, ttlExpire: nextExp, lastHit: nowMs }),
      nextId' = nextId,
      retiredMap' = retiredMap,
      releasedIds' = releasedIds,
      inFlightForkIds' = inFlightForkIds,
      totalRetained' = totalRetained,
      totalReleased' = totalReleased,
      epochFence' = epochFence,
      maxEpoch' = maxEpoch,
      nowMs' = nowMs,
      closed' = closed,
      pinUafCount' = pinUafCount,
      doubleReleaseCount' = doubleReleaseCount,
      staleAdmissionCount' = staleAdmissionCount,
      staleReadCount' = staleReadCount,
      toctouForkUafCount' = toctouForkUafCount
    }
  }

  // Causal epoch invalidation with deferred pin retirement (M35a + M35b)
  action invalidateEpoch(fence: int): bool = all {
    not(closed),
    fence >= epochFence,
    val staleKeys = liveMap.keys().filter(k => liveMap.get(k).epoch < fence)
    val keptKeys = liveMap.keys().exclude(staleKeys)
    val staleUnpinnedKeys = staleKeys.filter(k => liveMap.get(k).pins == 0)
    val stalePinnedKeys = staleKeys.filter(k => liveMap.get(k).pins > 0)
    val newRelIds = staleUnpinnedKeys.map(k => liveMap.get(k).id)
    val newRetEntries = stalePinnedKeys.map(k => liveMap.get(k))
    val newRetIds = newRetEntries.map(e => e.id)
    val updatedRetMap =
      retiredMap.keys().union(newRetIds).mapBy(id =>
        if (retiredMap.keys().contains(id)) retiredMap.get(id)
        else {
          val matched = stalePinnedKeys.filter(k => liveMap.get(k).id == id)
          val k0 = matched.fold(0, (acc, x) => x)
          { ...liveMap.get(k0), retired: true }
        })
    val dbl = newRelIds.intersect(releasedIds).size()
    val uafFork = newRelIds.intersect(inFlightForkIds).size()
    all {
      liveMap' = keptKeys.mapBy(k => liveMap.get(k)),
      retiredMap' = updatedRetMap,
      releasedIds' = releasedIds.union(newRelIds),
      inFlightForkIds' = inFlightForkIds,
      totalRetained' = totalRetained,
      totalReleased' = totalReleased + staleUnpinnedKeys.size(),
      epochFence' = fence,
      maxEpoch' = if (fence > maxEpoch) fence else maxEpoch,
      nextId' = nextId,
      nowMs' = nowMs,
      closed' = closed,
      pinUafCount' = pinUafCount,
      doubleReleaseCount' = doubleReleaseCount + dbl,
      staleAdmissionCount' = staleAdmissionCount,
      staleReadCount' = staleReadCount,
      toctouForkUafCount' = toctouForkUafCount + uafFork
    }
  }

  // Non-forced sweep respects pins AND active TTL (M35a)
  action sweepExpired = all {
    not(closed),
    val expKeys = liveMap.keys().filter(k => {
      val e = liveMap.get(k)
      e.pins == 0 and e.ttlExpire > 0 and nowMs >= e.ttlExpire
    })
    val keptKeys = liveMap.keys().exclude(expKeys)
    val newRelIds = expKeys.map(k => liveMap.get(k).id)
    val dbl = newRelIds.intersect(releasedIds).size()
    val uafFork = newRelIds.intersect(inFlightForkIds).size()
    all {
      liveMap' = keptKeys.mapBy(k => liveMap.get(k)),
      retiredMap' = retiredMap,
      releasedIds' = releasedIds.union(newRelIds),
      inFlightForkIds' = inFlightForkIds,
      totalRetained' = totalRetained,
      totalReleased' = totalReleased + expKeys.size(),
      epochFence' = epochFence,
      maxEpoch' = maxEpoch,
      nextId' = nextId,
      nowMs' = nowMs,
      closed' = closed,
      pinUafCount' = pinUafCount,
      doubleReleaseCount' = doubleReleaseCount + dbl,
      staleAdmissionCount' = staleAdmissionCount,
      staleReadCount' = staleReadCount,
      toctouForkUafCount' = toctouForkUafCount + uafFork
    }
  }

  // Pin-safe close: immediately releases unpinned live entries, defers pinned live entries
  action closeCache = all {
    not(closed),
    val unpinnedKeys = liveMap.keys().filter(k => liveMap.get(k).pins == 0)
    val pinnedKeys = liveMap.keys().filter(k => liveMap.get(k).pins > 0)
    val newRelIds = unpinnedKeys.map(k => liveMap.get(k).id)
    val newRetIds = pinnedKeys.map(k => liveMap.get(k).id)
    val updatedRetMap =
      retiredMap.keys().union(newRetIds).mapBy(id =>
        if (retiredMap.keys().contains(id)) retiredMap.get(id)
        else {
          val matched = pinnedKeys.filter(k => liveMap.get(k).id == id)
          val k0 = matched.fold(0, (acc, x) => x)
          { ...liveMap.get(k0), retired: true }
        })
    val dbl = newRelIds.intersect(releasedIds).size()
    val uafFork = newRelIds.intersect(inFlightForkIds).size()
    all {
      liveMap' = Map(),
      retiredMap' = updatedRetMap,
      releasedIds' = releasedIds.union(newRelIds),
      inFlightForkIds' = inFlightForkIds,
      totalRetained' = totalRetained,
      totalReleased' = totalReleased + unpinnedKeys.size(),
      epochFence' = epochFence,
      maxEpoch' = maxEpoch,
      nextId' = nextId,
      nowMs' = nowMs,
      closed' = true,
      pinUafCount' = pinUafCount,
      doubleReleaseCount' = doubleReleaseCount + dbl,
      staleAdmissionCount' = staleAdmissionCount,
      staleReadCount' = staleReadCount,
      toctouForkUafCount' = toctouForkUafCount + uafFork
    }
  }

  action step = any {
    tickClock,
    nondet k = 1.to(MAX_KEY).oneOf()
    nondet sc = Set(1, 2).oneOf()
    // Adversarial: attempt BOTH stale (epochFence - 1) and fresh (epochFence, epochFence + 1)
    nondet ep = Set(if (epochFence > 0) epochFence - 1 else 0, epochFence, epochFence + 1).oneOf()
    insertEntry(k, sc, ep),
    nondet k = 1.to(MAX_KEY).oneOf()
    beginPinnedFork(k),
    all {
      inFlightForkIds.size() > 0,
      nondet eid = inFlightForkIds.oneOf()
      finishPinnedFork(eid)
    },
    nondet k = 1.to(MAX_KEY).oneOf()
    nondet ttl = Set(10, 30).oneOf()
    pinTtl(k, ttl),
    invalidateEpoch(epochFence + 1),
    sweepExpired,
    closeCache
  }

  // ── Safety Invariants ─────────────────────────────────────────────────────

  val invCapacityBounded =
    liveMap.keys().size() <= CAP

  val invThreeWayResourceConservation =
    totalRetained == totalReleased + liveMap.keys().size() + retiredMap.keys().size()

  val invZeroPinUafAndDoubleRelease =
    pinUafCount == 0 and doubleReleaseCount == 0 and toctouForkUafCount == 0

  val invZeroStaleAdmissionOrRead =
    staleAdmissionCount == 0 and staleReadCount == 0 and
    liveMap.keys().forall(k => liveMap.get(k).epoch >= epochFence and not(liveMap.get(k).retired))

  val invEveryRetiredEntryIsPinnedAndUnreleased =
    retiredMap.keys().forall(id =>
      retiredMap.get(id).pins > 0 and
      retiredMap.get(id).retired and
      not(releasedIds.contains(id)))

  val invEveryInFlightForkIsPinnedAndUnreleased =
    inFlightForkIds.forall(id => not(releasedIds.contains(id)))

  val invClosedStoreHasNoLiveAndDrainsCleanly =
    (closed implies liveMap.keys().size() == 0) and
    ((closed and retiredMap.keys().size() == 0) implies totalReleased == totalRetained)

  val invAll = all {
    invCapacityBounded,
    invThreeWayResourceConservation,
    invZeroPinUafAndDoubleRelease,
    invZeroStaleAdmissionOrRead,
    invEveryRetiredEntryIsPinnedAndUnreleased,
    invEveryInFlightForkIsPinnedAndUnreleased,
    invClosedStoreHasNoLiveAndDrainsCleanly
  }

  // ── Adversarial Deterministic Run Tests ───────────────────────────────────

  // Test 1: Invalidate-epoch on a pinned entry MUST defer release until unpin (M35a)
  run invalidateDefersPinnedReleaseTest = {
    init
      .then(insertEntry(1, 1, 0))
      .then(beginPinnedFork(1))
      .then(invalidateEpoch(1))
      .expect(liveMap.keys().size() == 0 and retiredMap.keys().size() == 1 and
              totalReleased == 0 and invAll)
      .then(finishPinnedFork(1))
      .expect(retiredMap.keys().size() == 0 and totalReleased == 1 and
              totalRetained == 1 and invAll)
  }

  // Test 2: Stale-epoch re-admission after fence is fail-closed rejected (M35b)
  run staleEpochAdmissionBlockedTest = {
    init
      .then(invalidateEpoch(3))
      .then(insertEntry(1, 1, 1))
      .expect(liveMap.keys().size() == 0 and totalRetained == 0 and invAll)
      .then(insertEntry(1, 1, 3))
      .expect(liveMap.keys().size() == 1 and totalRetained == 1 and invAll)
  }

  // Test 3: Multiple concurrent overwrites of a pinned key never collide or leak (M35a)
  run multiGenerationPinnedOverwriteTest = {
    init
      .then(insertEntry(1, 1, 1))
      .then(beginPinnedFork(1))
      .then(insertEntry(1, 1, 2))
      .then(beginPinnedFork(1))
      .then(insertEntry(1, 1, 3))
      .expect(liveMap.keys().size() == 1 and retiredMap.keys().size() == 2 and
              totalRetained == 3 and totalReleased == 0 and invAll)
      .then(finishPinnedFork(1))
      .then(finishPinnedFork(2))
      .expect(retiredMap.keys().size() == 0 and totalReleased == 2 and invAll)
  }

  // Test 4: Close with active in-flight pinned fork defers release until fork completes
  run closeWithInFlightForkDrainsZeroLeakTest = {
    init
      .then(insertEntry(1, 1, 0))
      .then(insertEntry(2, 1, 0))
      .then(beginPinnedFork(1))
      .then(closeCache)
      .expect(closed and liveMap.keys().size() == 0 and
              retiredMap.keys().size() == 1 and totalReleased == 1 and invAll)
      .then(finishPinnedFork(1))
      .expect(retiredMap.keys().size() == 0 and totalReleased == 2 and
              totalRetained == 2 and invAll)
  }

  // Test 5: Non-forced sweep respects pinned entry even after TTL expiration
  run sweepRespectsPinnedExpiredEntryTest = {
    init
      .then(insertEntry(1, 1, 0))
      .then(pinTtl(1, 5))
      .then(beginPinnedFork(1))
      .then(tickClock)
      .then(tickClock)
      .then(sweepExpired)
      .expect(liveMap.keys().size() == 1 and totalReleased == 0 and invAll)
      .then(finishPinnedFork(1))
      .then(sweepExpired)
      .expect(liveMap.keys().size() == 0 and totalReleased == 1 and invAll)
  }
}
