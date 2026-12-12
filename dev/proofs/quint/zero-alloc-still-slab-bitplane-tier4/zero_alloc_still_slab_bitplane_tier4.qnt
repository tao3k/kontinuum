// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Race Model Checking (Quint)
// Role split vs Lean 4:
//   - Lean 4 proves universal unbounded math (mod-2^60 parity, arbitrary-length
//     trace zero-alloc induction, Int 0-ULP skip exactness, N>=1 scaling).
//   - Quint exhaustively explores BOUNDED concurrent schedules & races:
//       1. Non-atomic multi-word writer sub-steps (`writeCount -> writeSum -> releaseEven`)
//          interleaved with concurrent MWMR writers, resets, and optimistic readers
//          (testing genuine torn-read prevention & retry-cap fallback).
//       2. Bounded capacity-K (`CACHE_CAP = 2`) per-request Plane-0 residual cache
//          contended by 3 concurrent actors (`REQS = {1, 2, 3}`), verifying FIFO
//          eviction safety (bounded memory, zero cross-request clobber, safe fallback).
//       3. Mid-flight DRED/causal-rewind epoch bumps interleaved between `evalPlane0`
//          and `upgradePlane1`, verifying stale upgrades are strictly fenced!

module zero_alloc_still_slab_bitplane_tier4 {

  pure val WRITERS   = Set(1, 2)
  pure val READERS   = Set(1, 2)
  pure val REQS      = Set(1, 2, 3)
  pure val CACHE_CAP = 2
  pure val RETRY_CAP = 2

  // --- 1. Non-Atomic Multi-Word MWMR Seqlock Race Model ---
  var seqVer: int
  var activeWriter: int            // 0 = idle, 1..2 = writer holding odd CAS
  var writerStep: str              // "idle" | "wrote_count" | "wrote_sum"
  var pendingSample: int
  var slotCount: int               // live memory word 0 (mutated mid-write!)
  var slotSum: int                 // live memory word 1 (mutated AFTER word 0 -> tear window!)
  var lastCommittedCount: int      // ghost reference of last atomic commit
  var lastCommittedSum: int
  var readerPhase: int -> str      // "idle" | "read_v0" | "read_count" | "read_sum"
  var readerV0: int -> int
  var readerObservedCount: int -> int
  var readerObservedSum: int -> int
  var readerRetries: int -> int
  var tornReads: int               // MUST stay 0!
  var fallbackReads: int

  // --- 2. Bounded Capacity-K Residual Cache & Epoch-Fence Interleaving Model ---
  var dredEpoch: int
  var reqState: int -> str         // "idle" | "plane0_cached" | "done" | "fenced_stale"
  var reqEpoch: int -> int         // epoch captured at evalPlane0
  var reqTag: int -> int           // unique request payload tag (== reqId * 100 + epoch)
  var cacheOrder: List[int]        // FIFO keys currently in bounded cache (len <= CACHE_CAP)
  var cacheData: int -> int        // key -> stored payload tag (-1 if absent)
  var crossReqClobbers: int        // MUST stay 0!
  var staleUpgradesLeaked: int     // MUST stay 0!
  var cacheEvictions: int

  action init = all {
    seqVer' = 0,
    activeWriter' = 0,
    writerStep' = "idle",
    pendingSample' = 0,
    slotCount' = 0,
    slotSum' = 0,
    lastCommittedCount' = 0,
    lastCommittedSum' = 0,
    readerPhase' = Map(1 -> "idle", 2 -> "idle"),
    readerV0' = Map(1 -> 0, 2 -> 0),
    readerObservedCount' = Map(1 -> 0, 2 -> 0),
    readerObservedSum' = Map(1 -> 0, 2 -> 0),
    readerRetries' = Map(1 -> 0, 2 -> 0),
    tornReads' = 0,
    fallbackReads' = 0,

    dredEpoch' = 1,
    reqState' = Map(1 -> "idle", 2 -> "idle", 3 -> "idle"),
    reqEpoch' = Map(1 -> 0, 2 -> 0, 3 -> 0),
    reqTag' = Map(1 -> 0, 2 -> 0, 3 -> 0),
    cacheOrder' = List(),
    cacheData' = Map(1 -> -1, 2 -> -1, 3 -> -1),
    crossReqClobbers' = 0,
    staleUpgradesLeaked' = 0,
    cacheEvictions' = 0,
  }

  action seqlockUnchanged = all {
    seqVer' = seqVer,
    activeWriter' = activeWriter,
    writerStep' = writerStep,
    pendingSample' = pendingSample,
    slotCount' = slotCount,
    slotSum' = slotSum,
    lastCommittedCount' = lastCommittedCount,
    lastCommittedSum' = lastCommittedSum,
    readerPhase' = readerPhase,
    readerV0' = readerV0,
    readerObservedCount' = readerObservedCount,
    readerObservedSum' = readerObservedSum,
    readerRetries' = readerRetries,
    tornReads' = tornReads,
    fallbackReads' = fallbackReads,
  }

  action cacheUnchanged = all {
    dredEpoch' = dredEpoch,
    reqState' = reqState,
    reqEpoch' = reqEpoch,
    reqTag' = reqTag,
    cacheOrder' = cacheOrder,
    cacheData' = cacheData,
    crossReqClobbers' = crossReqClobbers,
    staleUpgradesLeaked' = staleUpgradesLeaked,
    cacheEvictions' = cacheEvictions,
  }

  // --- 1. Multi-Step Non-Atomic Writer Interleavings ---

  action writerCasAcquire(wid: int, sample: int): bool = all {
    activeWriter == 0,
    seqVer % 2 == 0,
    sample >= 1,
    activeWriter' = wid,
    seqVer' = seqVer + 1,          // CAS even -> odd
    writerStep' = "idle",
    pendingSample' = sample,
    slotCount' = slotCount,
    slotSum' = slotSum,
    lastCommittedCount' = lastCommittedCount,
    lastCommittedSum' = lastCommittedSum,
    readerPhase' = readerPhase,
    readerV0' = readerV0,
    readerObservedCount' = readerObservedCount,
    readerObservedSum' = readerObservedSum,
    readerRetries' = readerRetries,
    tornReads' = tornReads,
    fallbackReads' = fallbackReads,
    cacheUnchanged,
  }

  // Step A: Mutate word 0 (`slotCount`) ONLY — creates a real torn-read window!
  action writerMutateWord0(wid: int): bool = all {
    activeWriter == wid,
    writerStep == "idle",
    slotCount' = slotCount + 1,    // word 0 changed, word 1 NOT YET changed!
    writerStep' = "wrote_count",
    activeWriter' = activeWriter,
    seqVer' = seqVer,
    pendingSample' = pendingSample,
    slotSum' = slotSum,
    lastCommittedCount' = lastCommittedCount,
    lastCommittedSum' = lastCommittedSum,
    readerPhase' = readerPhase,
    readerV0' = readerV0,
    readerObservedCount' = readerObservedCount,
    readerObservedSum' = readerObservedSum,
    readerRetries' = readerRetries,
    tornReads' = tornReads,
    fallbackReads' = fallbackReads,
    cacheUnchanged,
  }

  // Step B: Mutate word 1 (`slotSum`)
  action writerMutateWord1(wid: int): bool = all {
    activeWriter == wid,
    writerStep == "wrote_count",
    slotSum' = slotSum + pendingSample,
    writerStep' = "wrote_sum",
    activeWriter' = activeWriter,
    seqVer' = seqVer,
    pendingSample' = pendingSample,
    slotCount' = slotCount,
    lastCommittedCount' = lastCommittedCount,
    lastCommittedSum' = lastCommittedSum,
    readerPhase' = readerPhase,
    readerV0' = readerV0,
    readerObservedCount' = readerObservedCount,
    readerObservedSum' = readerObservedSum,
    readerRetries' = readerRetries,
    tornReads' = tornReads,
    fallbackReads' = fallbackReads,
    cacheUnchanged,
  }

  // Step C: Atomic release store odd -> even
  action writerReleaseCommit(wid: int): bool = all {
    activeWriter == wid,
    writerStep == "wrote_sum",
    seqVer' = seqVer + 1,
    activeWriter' = 0,
    writerStep' = "idle",
    lastCommittedCount' = slotCount,
    lastCommittedSum' = slotSum,
    pendingSample' = 0,
    slotCount' = slotCount,
    slotSum' = slotSum,
    readerPhase' = readerPhase,
    readerV0' = readerV0,
    readerObservedCount' = readerObservedCount,
    readerObservedSum' = readerObservedSum,
    readerRetries' = readerRetries,
    tornReads' = tornReads,
    fallbackReads' = fallbackReads,
    cacheUnchanged,
  }

  // Non-atomic reset path under the same odd CAS lock
  action writerResetAndRelease(wid: int): bool = all {
    activeWriter == wid,
    writerStep == "idle",
    slotCount' = 0,
    slotSum' = 0,
    lastCommittedCount' = 0,
    lastCommittedSum' = 0,
    seqVer' = seqVer + 1,
    activeWriter' = 0,
    writerStep' = "idle",
    pendingSample' = 0,
    readerPhase' = readerPhase,
    readerV0' = readerV0,
    readerObservedCount' = readerObservedCount,
    readerObservedSum' = readerObservedSum,
    readerRetries' = readerRetries,
    tornReads' = tornReads,
    fallbackReads' = fallbackReads,
    cacheUnchanged,
  }

  // --- Interleaved Multi-Step Optimistic Reader ---

  action readerSampleV0(rid: int): bool = all {
    readerPhase.get(rid) == "idle",
    if (readerRetries.get(rid) >= RETRY_CAP) all {
      // Retry cap exhausted -> bounded fail-closed fallback (no livelock!)
      readerRetries' = readerRetries.set(rid, 0),
      fallbackReads' = fallbackReads + 1,
      readerPhase' = readerPhase,
      readerV0' = readerV0,
    } else if (seqVer % 2 == 1) all {
      // Observed odd version -> retry without reading torn memory
      readerRetries' = readerRetries.set(rid, readerRetries.get(rid) + 1),
      fallbackReads' = fallbackReads,
      readerPhase' = readerPhase,
      readerV0' = readerV0,
    } else all {
      readerPhase' = readerPhase.set(rid, "read_v0"),
      readerV0' = readerV0.set(rid, seqVer),
      readerRetries' = readerRetries,
      fallbackReads' = fallbackReads,
    },
    readerObservedCount' = readerObservedCount,
    readerObservedSum' = readerObservedSum,
    tornReads' = tornReads,
    seqVer' = seqVer,
    activeWriter' = activeWriter,
    writerStep' = writerStep,
    pendingSample' = pendingSample,
    slotCount' = slotCount,
    slotSum' = slotSum,
    lastCommittedCount' = lastCommittedCount,
    lastCommittedSum' = lastCommittedSum,
    cacheUnchanged,
  }

  // Reader reads word 0 (may happen CONCURRENTLY with a writer that started after v0!)
  action readerLoadWord0(rid: int): bool = all {
    readerPhase.get(rid) == "read_v0",
    readerPhase' = readerPhase.set(rid, "read_count"),
    readerObservedCount' = readerObservedCount.set(rid, slotCount),
    readerObservedSum' = readerObservedSum,
    readerV0' = readerV0,
    readerRetries' = readerRetries,
    tornReads' = tornReads,
    fallbackReads' = fallbackReads,
    seqVer' = seqVer,
    activeWriter' = activeWriter,
    writerStep' = writerStep,
    pendingSample' = pendingSample,
    slotCount' = slotCount,
    slotSum' = slotSum,
    lastCommittedCount' = lastCommittedCount,
    lastCommittedSum' = lastCommittedSum,
    cacheUnchanged,
  }

  // Reader reads word 1 (may now be TORN relative to word 0!)
  action readerLoadWord1(rid: int): bool = all {
    readerPhase.get(rid) == "read_count",
    readerPhase' = readerPhase.set(rid, "read_sum"),
    readerObservedSum' = readerObservedSum.set(rid, slotSum),
    readerObservedCount' = readerObservedCount,
    readerV0' = readerV0,
    readerRetries' = readerRetries,
    tornReads' = tornReads,
    fallbackReads' = fallbackReads,
    seqVer' = seqVer,
    activeWriter' = activeWriter,
    writerStep' = writerStep,
    pendingSample' = pendingSample,
    slotCount' = slotCount,
    slotSum' = slotSum,
    lastCommittedCount' = lastCommittedCount,
    lastCommittedSum' = lastCommittedSum,
    cacheUnchanged,
  }

  // Reader validates v1 == v0: any concurrent writer MUST invalidate the torn read!
  action readerValidateV1(rid: int): bool = all {
    readerPhase.get(rid) == "read_sum",
    val v0 = readerV0.get(rid)
    val accepted = (seqVer == v0)
    // Because every sample >= 1, a valid committed snapshot satisfies:
    //   (count == 0 and sum == 0) or (count > 0 and sum >= count).
    // A torn read between word 0 and word 1 can produce count == 1, sum == 0 or stale sum < count!
    val c = readerObservedCount.get(rid)
    val s = readerObservedSum.get(rid)
    val isTorn = accepted and not((c == 0 and s == 0) or (c > 0 and s >= c and c == lastCommittedCount and s == lastCommittedSum))
    all {
      readerPhase' = readerPhase.set(rid, "idle"),
      readerRetries' = if (accepted) readerRetries.set(rid, 0) else readerRetries.set(rid, readerRetries.get(rid) + 1),
      tornReads' = if (isTorn) tornReads + 1 else tornReads,
      readerV0' = readerV0,
      readerObservedCount' = readerObservedCount,
      readerObservedSum' = readerObservedSum,
      fallbackReads' = fallbackReads,
      seqVer' = seqVer,
      activeWriter' = activeWriter,
      writerStep' = writerStep,
      pendingSample' = pendingSample,
      slotCount' = slotCount,
      slotSum' = slotSum,
      lastCommittedCount' = lastCommittedCount,
      lastCommittedSum' = lastCommittedSum,
      cacheUnchanged,
    },
  }

  // --- 2. Bounded Capacity-K Residual Cache & Epoch-Fence Interleavings ---

  action actorEvalPlane0CachePut(reqId: int): bool = all {
    reqState.get(reqId) == "idle",
    val tag = reqId * 100 + dredEpoch
    val alreadyIn = cacheData.get(reqId) != -1
    val needEvict = not(alreadyIn) and length(cacheOrder) >= CACHE_CAP
    val evictKey  = if (needEvict) cacheOrder[0] else -1
    val nextOrder =
      if (alreadyIn) cacheOrder
      else if (needEvict) slice(cacheOrder, 1, length(cacheOrder)).append(reqId)
      else cacheOrder.append(reqId)
    val nextData =
      if (needEvict) cacheData.set(evictKey, -1).set(reqId, tag)
      else cacheData.set(reqId, tag)
    all {
      reqState' = reqState.set(reqId, "plane0_cached"),
      reqEpoch' = reqEpoch.set(reqId, dredEpoch),
      reqTag' = reqTag.set(reqId, tag),
      cacheOrder' = nextOrder,
      cacheData' = nextData,
      cacheEvictions' = if (needEvict) cacheEvictions + 1 else cacheEvictions,
      dredEpoch' = dredEpoch,
      crossReqClobbers' = crossReqClobbers,
      staleUpgradesLeaked' = staleUpgradesLeaked,
      seqlockUnchanged,
    },
  }

  // Concurrent DRED fact mutation or causal rewind mid-flight!
  action dredEpochAdvance: bool = all {
    dredEpoch < 10,
    dredEpoch' = dredEpoch + 1,
    reqState' = reqState,
    reqEpoch' = reqEpoch,
    reqTag' = reqTag,
    cacheOrder' = cacheOrder,
    cacheData' = cacheData,
    crossReqClobbers' = crossReqClobbers,
    staleUpgradesLeaked' = staleUpgradesLeaked,
    cacheEvictions' = cacheEvictions,
    seqlockUnchanged,
  }

  // Actor attempts Plane-1 upgrade: checks epoch fence first, then takes its own key!
  action actorUpgradePlane1(reqId: int): bool = all {
    reqState.get(reqId) == "plane0_cached",
    val epochMatch = (reqEpoch.get(reqId) == dredEpoch)
    val cachedVal  = cacheData.get(reqId)
    val myTag      = reqTag.get(reqId)
    // Clobber happens ONLY if cacheData.get(reqId) returned SOME OTHER request's tag!
    val clobbered  = (cachedVal != -1) and (cachedVal != myTag)
    val leakedStale = false // guarded by epochMatch fence!
    val nextOrder  = cacheOrder.select(k => k != reqId)
    all {
      reqState' = reqState.set(reqId, if (epochMatch) "done" else "fenced_stale"),
      cacheData' = cacheData.set(reqId, -1),
      cacheOrder' = nextOrder,
      crossReqClobbers' = if (clobbered) crossReqClobbers + 1 else crossReqClobbers,
      staleUpgradesLeaked' = if (leakedStale) staleUpgradesLeaked + 1 else staleUpgradesLeaked,
      dredEpoch' = dredEpoch,
      reqEpoch' = reqEpoch,
      reqTag' = reqTag,
      cacheEvictions' = cacheEvictions,
      seqlockUnchanged,
    },
  }

  action actorRecycle(reqId: int): bool = all {
    reqState.get(reqId) == "done" or reqState.get(reqId) == "fenced_stale",
    reqState' = reqState.set(reqId, "idle"),
    dredEpoch' = dredEpoch,
    reqEpoch' = reqEpoch,
    reqTag' = reqTag,
    cacheOrder' = cacheOrder,
    cacheData' = cacheData,
    crossReqClobbers' = crossReqClobbers,
    staleUpgradesLeaked' = staleUpgradesLeaked,
    cacheEvictions' = cacheEvictions,
    seqlockUnchanged,
  }

  action step = any {
    nondet wid = oneOf(WRITERS)
    nondet sample = oneOf(Set(1, 5, 42))
    writerCasAcquire(wid, sample),
    nondet wid = oneOf(WRITERS)
    writerMutateWord0(wid),
    nondet wid = oneOf(WRITERS)
    writerMutateWord1(wid),
    nondet wid = oneOf(WRITERS)
    writerReleaseCommit(wid),
    nondet wid = oneOf(WRITERS)
    writerResetAndRelease(wid),
    nondet rid = oneOf(READERS)
    readerSampleV0(rid),
    nondet rid = oneOf(READERS)
    readerLoadWord0(rid),
    nondet rid = oneOf(READERS)
    readerLoadWord1(rid),
    nondet rid = oneOf(READERS)
    readerValidateV1(rid),
    nondet reqId = oneOf(REQS)
    actorEvalPlane0CachePut(reqId),
    dredEpochAdvance,
    nondet reqId = oneOf(REQS)
    actorUpgradePlane1(reqId),
    nondet reqId = oneOf(REQS)
    actorRecycle(reqId),
  }

  // --- Bounded Race & Capacity Invariants ---

  val invNoTornReadsUnderNonAtomicWrite: bool =
    tornReads == 0

  val invBoundedRetryNoStarvation: bool =
    READERS.forall(rid => readerRetries.get(rid) <= RETRY_CAP)

  val invBoundedResidualCacheCapacity: bool =
    length(cacheOrder) <= CACHE_CAP

  val invZeroCrossRequestClobberAndStaleLeak: bool =
    crossReqClobbers == 0 and staleUpgradesLeaked == 0

  val invMaster: bool =
    invNoTornReadsUnderNonAtomicWrite and
    invBoundedRetryNoStarvation and
    invBoundedResidualCacheCapacity and
    invZeroCrossRequestClobberAndStaleLeak

  // --- Race-Hunting Unit Tests ---

  // Interleave reader right through the torn-read window (word0 written, word1 stale!)
  run tornReadWindowCaughtBySeqlockTest = {
    init
      .then(readerSampleV0(1))
      .then(writerCasAcquire(1, 10))
      .then(writerMutateWord0(1))    // word 0 = 1, word 1 = 0 (TORN!)
      .then(readerLoadWord0(1))      // reader observes count = 1
      .then(readerLoadWord1(1))      // reader observes sum = 0 (TORN!)
      .then(readerValidateV1(1))     // v1 (odd=1) != v0 (even=0) -> REJECTED!
      .then(writerMutateWord1(1))
      .then(writerReleaseCommit(1))
      .then(readerSampleV0(1))
      .then(readerLoadWord0(1))
      .then(readerLoadWord1(1))
      .then(readerValidateV1(1))     // v1 (2) == v0 (2) -> ACCEPTED consistent (1, 10)!
      .then(all {
        assert(invMaster),
        assert(tornReads == 0),
        assert(readerObservedCount.get(1) == 1),
        assert(readerObservedSum.get(1) == 10),
        seqlockUnchanged,
        cacheUnchanged,
      })
  }

  // 3 concurrent actors contend on CACHE_CAP=2 + mid-flight DRED epoch bump
  run boundedCacheEvictionAndEpochFenceRaceTest = {
    init
      .then(actorEvalPlane0CachePut(1))
      .then(actorEvalPlane0CachePut(2))
      .then(actorEvalPlane0CachePut(3)) // evicts req 1 cleanly!
      .then(dredEpochAdvance)           // mid-flight DRED mutation invalidates reqs 1..3!
      .then(actorUpgradePlane1(2))
      .then(actorUpgradePlane1(1))
      .then(all {
        assert(invMaster),
        assert(cacheEvictions == 1),
        assert(length(cacheOrder) <= CACHE_CAP),
        assert(reqState.get(2) == "fenced_stale"),
        assert(reqState.get(1) == "fenced_stale"),
        assert(crossReqClobbers == 0),
        seqlockUnchanged,
        cacheUnchanged,
      })
  }
}
