// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Single-Authority Lineage Pool & Speculative Trajectory Session Coherency Spec
//
// Models concurrent interactions between:
//   - Lock-free dual-fenced SRFI-230 Seqlock trajectory readers
//   - Writers with unwind-safe Seqlock even-parity brackets & bounded LRU eviction
//   - Full-graph cycle-checked parent linking & transitive quarantine propagation
//   - Exact-once atomic close fence rejecting all post-close mutations & drafts
//   - Serialized per-request streaming publication cursor with 1-token bigram seam overlap

module lineage_pool_coherency_spec {
  pure val KEYS = Set(1, 2, 3, 4)
  pure val REQS = Set(1, 2)
  pure val MAX_SLOTS = 3
  pure val STREAM_STRIDE = 4

  var closed : bool
  var closeWins : int
  var policyEpoch : int
  var quarantined : Set[int]
  var parentOf : int -> int
  var activeKeys : Set[int]
  var slotSeq : int -> int
  var slotLen : int -> int
  var readerActive : bool
  var readerKey : int
  var readerSnapEpoch : int
  var readerSnapQcnt : int
  var readerSnapPcnt : int
  var readerSnapSeq : int
  var readerSnapClosed : bool
  var leakedQuarantinedDrafts : int
  var totalHits : int
  var totalAppends : int
  var pubCursor : int -> int
  var reqHistLive : Set[int]
  var streamChunks : int

  pure def hasAncestor(pMap: int -> int, start: int, target: int): bool = {
    val p1 = pMap.get(start)
    val p2 = if (p1 == 0) 0 else pMap.get(p1)
    val p3 = if (p2 == 0) 0 else pMap.get(p2)
    val p4 = if (p3 == 0) 0 else pMap.get(p3)
    (p1 == target) or (p2 == target) or (p3 == target) or (p4 == target)
  }

  pure def chainQuarantined(pMap: int -> int, qSet: Set[int], k: int): bool = {
    val p1 = pMap.get(k)
    val p2 = if (p1 == 0) 0 else pMap.get(p1)
    val p3 = if (p2 == 0) 0 else pMap.get(p2)
    val p4 = if (p3 == 0) 0 else pMap.get(p3)
    qSet.contains(k) or
    (p1 != 0 and qSet.contains(p1)) or
    (p2 != 0 and qSet.contains(p2)) or
    (p3 != 0 and qSet.contains(p3)) or
    (p4 != 0 and qSet.contains(p4))
  }

  pure def parentEdgeCount(pMap: int -> int): int = {
    KEYS.filter(k => pMap.get(k) != 0).size()
  }

  action init = all {
    closed' = false,
    closeWins' = 0,
    policyEpoch' = 0,
    quarantined' = Set(),
    parentOf' = KEYS.mapBy(_ => 0),
    activeKeys' = Set(),
    slotSeq' = KEYS.mapBy(_ => 0),
    slotLen' = KEYS.mapBy(_ => 0),
    readerActive' = false,
    readerKey' = 0,
    readerSnapEpoch' = 0,
    readerSnapQcnt' = 0,
    readerSnapPcnt' = 0,
    readerSnapSeq' = 0,
    readerSnapClosed' = false,
    leakedQuarantinedDrafts' = 0,
    totalHits' = 0,
    totalAppends' = 0,
    pubCursor' = REQS.mapBy(_ => 0),
    reqHistLive' = Set(),
    streamChunks' = 0
  }

  action appendTrajectory(k: int, nToks: int): bool = {
    val canAdmit = (not(closed)) and (not(chainQuarantined(parentOf, quarantined, k))) and (nToks > 0)
    all {
      KEYS.contains(k),
      nToks >= 1,
      nToks <= 8,
      if (not(canAdmit)) all {
        activeKeys' = activeKeys,
        slotSeq' = slotSeq,
        slotLen' = slotLen,
        totalAppends' = totalAppends
      } else if (activeKeys.contains(k)) all {
        activeKeys' = activeKeys,
        slotSeq' = slotSeq.set(k, slotSeq.get(k) + 2),
        slotLen' = slotLen.set(k, slotLen.get(k) + nToks),
        totalAppends' = totalAppends + nToks
      } else if (activeKeys.size() < MAX_SLOTS) all {
        activeKeys' = activeKeys.union(Set(k)),
        slotSeq' = slotSeq.set(k, slotSeq.get(k) + 2),
        slotLen' = slotLen.set(k, nToks),
        totalAppends' = totalAppends + nToks
      } else {
        nondet victim = activeKeys.oneOf()
        all {
          activeKeys' = activeKeys.exclude(Set(victim)).union(Set(k)),
          slotSeq' = slotSeq.set(victim, slotSeq.get(victim) + 2).set(k, slotSeq.get(k) + 2),
          slotLen' = slotLen.set(victim, 0).set(k, nToks),
          totalAppends' = totalAppends + nToks
        }
      },
      closed' = closed,
      closeWins' = closeWins,
      policyEpoch' = policyEpoch,
      quarantined' = quarantined,
      parentOf' = parentOf,
      readerActive' = readerActive,
      readerKey' = readerKey,
      readerSnapEpoch' = readerSnapEpoch,
      readerSnapQcnt' = readerSnapQcnt,
      readerSnapPcnt' = readerSnapPcnt,
      readerSnapSeq' = readerSnapSeq,
      readerSnapClosed' = readerSnapClosed,
      leakedQuarantinedDrafts' = leakedQuarantinedDrafts,
      totalHits' = totalHits,
      pubCursor' = pubCursor,
      reqHistLive' = reqHistLive,
      streamChunks' = streamChunks
    }
  }

  action linkParent(child: int, parent: int): bool = {
    val wouldCycle = (child == parent) or hasAncestor(parentOf, parent, child)
    val allowed = (not(closed)) and (not(wouldCycle))
    all {
      KEYS.contains(child),
      KEYS.contains(parent),
      if (allowed) all {
        parentOf' = parentOf.set(child, parent),
        policyEpoch' = policyEpoch + 1
      } else all {
        parentOf' = parentOf,
        policyEpoch' = policyEpoch
      },
      closed' = closed,
      closeWins' = closeWins,
      quarantined' = quarantined,
      activeKeys' = activeKeys,
      slotSeq' = slotSeq,
      slotLen' = slotLen,
      readerActive' = readerActive,
      readerKey' = readerKey,
      readerSnapEpoch' = readerSnapEpoch,
      readerSnapQcnt' = readerSnapQcnt,
      readerSnapPcnt' = readerSnapPcnt,
      readerSnapSeq' = readerSnapSeq,
      readerSnapClosed' = readerSnapClosed,
      leakedQuarantinedDrafts' = leakedQuarantinedDrafts,
      totalHits' = totalHits,
      totalAppends' = totalAppends,
      pubCursor' = pubCursor,
      reqHistLive' = reqHistLive,
      streamChunks' = streamChunks
    }
  }

  action quarantineKey(k: int): bool = {
    val activeQ = (not(closed)) and (not(quarantined.contains(k)))
    all {
      KEYS.contains(k),
      if (activeQ) all {
        quarantined' = quarantined.union(Set(k)),
        policyEpoch' = policyEpoch + 1,
        activeKeys' = activeKeys.exclude(Set(k)),
        slotSeq' = slotSeq.set(k, slotSeq.get(k) + 2),
        slotLen' = slotLen.set(k, 0)
      } else all {
        quarantined' = quarantined,
        policyEpoch' = policyEpoch,
        activeKeys' = activeKeys,
        slotSeq' = slotSeq,
        slotLen' = slotLen
      },
      closed' = closed,
      closeWins' = closeWins,
      parentOf' = parentOf,
      readerActive' = readerActive,
      readerKey' = readerKey,
      readerSnapEpoch' = readerSnapEpoch,
      readerSnapQcnt' = readerSnapQcnt,
      readerSnapPcnt' = readerSnapPcnt,
      readerSnapSeq' = readerSnapSeq,
      readerSnapClosed' = readerSnapClosed,
      leakedQuarantinedDrafts' = leakedQuarantinedDrafts,
      totalHits' = totalHits,
      totalAppends' = totalAppends,
      pubCursor' = pubCursor,
      reqHistLive' = reqHistLive,
      streamChunks' = streamChunks
    }
  }

  action beginSeqlockRead(k: int): bool = all {
    not(readerActive),
    KEYS.contains(k),
    readerActive' = true,
    readerKey' = k,
    readerSnapEpoch' = policyEpoch,
    readerSnapQcnt' = quarantined.size(),
    readerSnapPcnt' = parentEdgeCount(parentOf),
    readerSnapSeq' = slotSeq.get(k),
    readerSnapClosed' = closed,
    closed' = closed,
    closeWins' = closeWins,
    policyEpoch' = policyEpoch,
    quarantined' = quarantined,
    parentOf' = parentOf,
    activeKeys' = activeKeys,
    slotSeq' = slotSeq,
    slotLen' = slotLen,
    leakedQuarantinedDrafts' = leakedQuarantinedDrafts,
    totalHits' = totalHits,
    totalAppends' = totalAppends,
    pubCursor' = pubCursor,
    reqHistLive' = reqHistLive,
    streamChunks' = streamChunks
  }

  action commitSeqlockRead = {
    val validFast =
      (not(readerSnapClosed)) and
      (not(closed)) and
      (readerSnapEpoch == policyEpoch) and
      (readerSnapQcnt == 0) and
      (quarantined.size() == 0) and
      (readerSnapPcnt == 0) and
      (parentEdgeCount(parentOf) == 0) and
      (readerSnapSeq % 2 == 0) and
      (readerSnapSeq == slotSeq.get(readerKey)) and
      activeKeys.contains(readerKey) and
      (slotLen.get(readerKey) >= 3)
    val leakNow = validFast and chainQuarantined(parentOf, quarantined, readerKey)
    all {
      readerActive,
      readerActive' = false,
      readerKey' = 0,
      readerSnapEpoch' = 0,
      readerSnapQcnt' = 0,
      readerSnapPcnt' = 0,
      readerSnapSeq' = 0,
      readerSnapClosed' = false,
      totalHits' = if (validFast) totalHits + 1 else totalHits,
      leakedQuarantinedDrafts' = if (leakNow) leakedQuarantinedDrafts + 1 else leakedQuarantinedDrafts,
      closed' = closed,
      closeWins' = closeWins,
      policyEpoch' = policyEpoch,
      quarantined' = quarantined,
      parentOf' = parentOf,
      activeKeys' = activeKeys,
      slotSeq' = slotSeq,
      slotLen' = slotLen,
      totalAppends' = totalAppends,
      pubCursor' = pubCursor,
      reqHistLive' = reqHistLive,
      streamChunks' = streamChunks
    }
  }

  action publishStreamStep(r: int, k: int, step: int): bool = {
    val prev = pubCursor.get(r)
    val start = if (prev > 0) prev - 1 else 0
    val span = step - start
    val eligible =
      (not(closed)) and
      (not(chainQuarantined(parentOf, quarantined, k))) and
      (step >= prev + STREAM_STRIDE) and
      (span >= 2)
    all {
      REQS.contains(r),
      KEYS.contains(k),
      step >= 0,
      step <= 24,
      if (eligible) all {
        pubCursor' = pubCursor.set(r, step),
        reqHistLive' = reqHistLive.union(Set(r)),
        streamChunks' = streamChunks + 1
      } else all {
        pubCursor' = pubCursor,
        reqHistLive' = reqHistLive,
        streamChunks' = streamChunks
      },
      closed' = closed,
      closeWins' = closeWins,
      policyEpoch' = policyEpoch,
      quarantined' = quarantined,
      parentOf' = parentOf,
      activeKeys' = activeKeys,
      slotSeq' = slotSeq,
      slotLen' = slotLen,
      readerActive' = readerActive,
      readerKey' = readerKey,
      readerSnapEpoch' = readerSnapEpoch,
      readerSnapQcnt' = readerSnapQcnt,
      readerSnapPcnt' = readerSnapPcnt,
      readerSnapSeq' = readerSnapSeq,
      readerSnapClosed' = readerSnapClosed,
      leakedQuarantinedDrafts' = leakedQuarantinedDrafts,
      totalHits' = totalHits,
      totalAppends' = totalAppends
    }
  }

  action cleanupRequest(r: int): bool = all {
    REQS.contains(r),
    pubCursor' = pubCursor.set(r, 0),
    reqHistLive' = reqHistLive.exclude(Set(r)),
    closed' = closed,
    closeWins' = closeWins,
    policyEpoch' = policyEpoch,
    quarantined' = quarantined,
    parentOf' = parentOf,
    activeKeys' = activeKeys,
    slotSeq' = slotSeq,
    slotLen' = slotLen,
    readerActive' = readerActive,
    readerKey' = readerKey,
    readerSnapEpoch' = readerSnapEpoch,
    readerSnapQcnt' = readerSnapQcnt,
    readerSnapPcnt' = readerSnapPcnt,
    readerSnapSeq' = readerSnapSeq,
    readerSnapClosed' = readerSnapClosed,
    leakedQuarantinedDrafts' = leakedQuarantinedDrafts,
    totalHits' = totalHits,
    totalAppends' = totalAppends,
    streamChunks' = streamChunks
  }

  action closePool = all {
    if (not(closed)) all {
      closed' = true,
      closeWins' = closeWins + 1,
      policyEpoch' = policyEpoch + 1,
      activeKeys' = Set(),
      slotSeq' = KEYS.mapBy(k => slotSeq.get(k) + 2),
      slotLen' = KEYS.mapBy(_ => 0),
      pubCursor' = REQS.mapBy(_ => 0),
      reqHistLive' = Set()
    } else all {
      closed' = closed,
      closeWins' = closeWins,
      policyEpoch' = policyEpoch,
      activeKeys' = activeKeys,
      slotSeq' = slotSeq,
      slotLen' = slotLen,
      pubCursor' = pubCursor,
      reqHistLive' = reqHistLive
    },
    quarantined' = quarantined,
    parentOf' = parentOf,
    readerActive' = readerActive,
    readerKey' = readerKey,
    readerSnapEpoch' = readerSnapEpoch,
    readerSnapQcnt' = readerSnapQcnt,
    readerSnapPcnt' = readerSnapPcnt,
    readerSnapSeq' = readerSnapSeq,
    readerSnapClosed' = readerSnapClosed,
    leakedQuarantinedDrafts' = leakedQuarantinedDrafts,
    totalHits' = totalHits,
    totalAppends' = totalAppends,
    streamChunks' = streamChunks
  }

  action step = any {
    { nondet k = KEYS.oneOf(); nondet n = oneOf(Set(2, 4, 6)); appendTrajectory(k, n) },
    { nondet c = KEYS.oneOf(); nondet p = KEYS.oneOf(); linkParent(c, p) },
    { nondet k = KEYS.oneOf(); quarantineKey(k) },
    { nondet k = KEYS.oneOf(); beginSeqlockRead(k) },
    commitSeqlockRead,
    { nondet r = REQS.oneOf(); nondet k = KEYS.oneOf(); nondet st = oneOf(Set(4, 8, 12, 16)); publishStreamStep(r, k, st) },
    { nondet r = REQS.oneOf(); cleanupRequest(r) },
    closePool
  }

  // =========================================================================
  // Formal Safety Invariants
  // =========================================================================

  val invZeroQuarantinedDraftLeak = (leakedQuarantinedDrafts == 0)

  val invSlotParityAlwaysEven =
    KEYS.forall(k => (slotSeq.get(k) >= 0) and (slotSeq.get(k) % 2 == 0))

  val invActiveSlotsBoundedAndNonQuarantined =
    (activeKeys.size() <= MAX_SLOTS) and
    activeKeys.forall(k => not(quarantined.contains(k)))

  val invParentGraphAcyclic =
    KEYS.forall(k => not(hasAncestor(parentOf, k, k)))

  val invCloseExactOnceAndCleared =
    (closeWins <= 1) and
    ((not(closed)) or (closeWins == 1 and activeKeys.size() == 0 and reqHistLive.size() == 0))

  val invCountersConserved =
    (policyEpoch >= 0) and (totalHits >= 0) and (totalAppends >= 0) and (streamChunks >= 0)

  val invAll =
    invZeroQuarantinedDraftLeak and
    invSlotParityAlwaysEven and
    invActiveSlotsBoundedAndNonQuarantined and
    invParentGraphAcyclic and
    invCloseExactOnceAndCleared and
    invCountersConserved

  // =========================================================================
  // Deterministic Adversarial & Lifecycle Unit Runs
  // =========================================================================

  run seqlockQuarantineRaceBlockedTest =
    init
      .then(appendTrajectory(1, 6))
      .then(beginSeqlockRead(1))
      .then(quarantineKey(1))
      .then(commitSeqlockRead)
      .expect(leakedQuarantinedDrafts == 0 and totalHits == 0 and invAll)

  run deepChainCycleRejectionAndTransitiveQuarantineTest =
    init
      .then(linkParent(2, 1))
      .then(linkParent(3, 2))
      .then(linkParent(4, 3))
      .then(linkParent(1, 4))
      .then(quarantineKey(1))
      .then(appendTrajectory(4, 4))
      .expect(parentOf.get(1) == 0 and not(activeKeys.contains(4)) and invAll)

  run streamCursorSeamAndExactOnceCloseTest =
    init
      .then(appendTrajectory(2, 6))
      .then(publishStreamStep(1, 2, 4))
      .then(publishStreamStep(1, 2, 8))
      .then(cleanupRequest(1))
      .then(closePool)
      .then(closePool)
      .then(appendTrajectory(2, 4))
      .expect(streamChunks == 2 and closeWins == 1 and activeKeys.size() == 0 and invAll)
}
