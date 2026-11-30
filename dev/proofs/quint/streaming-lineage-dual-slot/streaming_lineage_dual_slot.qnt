// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint Spec #15 (Phase K / ADR-0008):
//   K1. ProducerDigest-Salted Incremental Streaming Lineage Trajectory Pool
//       (cursor-tracked verified-only streaming across M0..M3 with 1-token bigram seam).
//   K2. Dual-Slot Independent Compact `buf_logits[2]` Async Prefill/Decode Overlap
//       (eliminating final-prefill Slot-0 vs Decode Slot-1 serialization with 0-ULP safety).
module streaming_lineage_dual_slot {
  pure val REQS: Set[int] = Set(1, 2, 3, 4)
  pure val SLOTS: Set[int] = Set(0, 1)
  pure val SLABS: Set[int] = Set(1, 2, 3, 4, 5, 6)
  pure val RING_CAP: int = 32
  pure val MAX_LOGITS_K: int = 64
  pure val STREAM_STRIDE: int = 4

  // Request static attributes:
  //   1: Leader (Lineage 1, Producer 1, non-contract)
  //   2: Follower (Lineage 1, Producer 1, non-contract)
  //   3: Contract request (Lineage 1, Producer 1, tentative until clause commit)
  //   4: Distinct ProducerDigest (Lineage 1, Producer 2, non-contract)
  pure def reqLineage(r: int): int = 1
  pure def reqProducer(r: int): int = if (r == 4) 2 else 1
  pure def reqIsContract(r: int): bool = (r == 3)
  pure def saltedKey(r: int): int = reqLineage(r) * 10 + reqProducer(r)
  pure val POOL_KEYS: Set[int] = Set(11, 12)

  var reqActive: int -> bool
  var reqDisableShare: int -> bool
  var reqCommittedLen: int -> int
  var reqTentativeLen: int -> int
  var reqPubCursor: int -> int
  var reqSlabs: int -> Set[int]
  var reqLastReadKey: int -> int

  var slotInFlight: int -> bool
  var slotReqs: int -> Set[int]
  var slotEpoch: int -> int
  var slotLogitsMode: int -> int    // 0=none, 1=full, 2=selective
  var slotLogitsK: int -> int
  var slotLogitsOwner: int -> int   // epoch occupying slots[s].buf_logits
  var slotSlabs: int -> Set[int]
  var submittedEpoch: int
  var retiredEpoch: int
  var lastRetiredSlot: int
  var cpuReadingSlot: int           // -1 if idle, else 0 or 1 being hashed

  var poolLen: int -> int
  var poolPoisoned: int -> bool
  var slabRefcount: int -> int

  pure def countSlabOwners(
    s: int,
    rAct: int -> bool,
    rSlabs: int -> Set[int],
    sFlight: int -> bool,
    sSlabs: int -> Set[int]
  ): int = {
    val fromReqs = REQS.fold(0, (acc, r) =>
      if (rAct.get(r) and rSlabs.get(r).contains(s)) acc + 1 else acc)
    val fromSlots = SLOTS.fold(0, (acc, sl) =>
      if (sFlight.get(sl) and sSlabs.get(sl).contains(s)) acc + 1 else acc)
    fromReqs + fromSlots
  }

  action init = all {
    reqActive' = Map(1 -> false, 2 -> false, 3 -> false, 4 -> false),
    reqDisableShare' = Map(1 -> false, 2 -> false, 3 -> false, 4 -> false),
    reqCommittedLen' = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0),
    reqTentativeLen' = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0),
    reqPubCursor' = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0),
    reqSlabs' = Map(1 -> Set(), 2 -> Set(), 3 -> Set(), 4 -> Set()),
    reqLastReadKey' = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0),
    slotInFlight' = Map(0 -> false, 1 -> false),
    slotReqs' = Map(0 -> Set(), 1 -> Set()),
    slotEpoch' = Map(0 -> 0, 1 -> 0),
    slotLogitsMode' = Map(0 -> 0, 1 -> 0),
    slotLogitsK' = Map(0 -> 0, 1 -> 0),
    slotLogitsOwner' = Map(0 -> 0, 1 -> 0),
    slotSlabs' = Map(0 -> Set(), 1 -> Set()),
    submittedEpoch' = 0,
    retiredEpoch' = 0,
    lastRetiredSlot' = -1,
    cpuReadingSlot' = -1,
    poolLen' = Map(11 -> 0, 12 -> 0),
    poolPoisoned' = Map(11 -> false, 12 -> false),
    slabRefcount' = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0, 5 -> 0, 6 -> 0),
  }

  // Admit a request with its own private/shared slab.
  action admitReq(r: int, disableSh: bool, slabId: int): bool = all {
    REQS.contains(r),
    SLABS.contains(slabId),
    not(reqActive.get(r)),
    reqActive' = reqActive.set(r, true),
    reqDisableShare' = reqDisableShare.set(r, disableSh),
    reqCommittedLen' = reqCommittedLen.set(r, 0),
    reqTentativeLen' = reqTentativeLen.set(r, 0),
    reqPubCursor' = reqPubCursor.set(r, 0),
    reqSlabs' = reqSlabs.set(r, Set(slabId)),
    reqLastReadKey' = reqLastReadKey.set(r, 0),
    slabRefcount' = slabRefcount.set(slabId, slabRefcount.get(slabId) + 1),
    slotInFlight' = slotInFlight,
    slotReqs' = slotReqs,
    slotEpoch' = slotEpoch,
    slotLogitsMode' = slotLogitsMode,
    slotLogitsK' = slotLogitsK,
    slotLogitsOwner' = slotLogitsOwner,
    slotSlabs' = slotSlabs,
    submittedEpoch' = submittedEpoch,
    retiredEpoch' = retiredEpoch,
    lastRetiredSlot' = lastRetiredSlot,
    cpuReadingSlot' = cpuReadingSlot,
    poolLen' = poolLen,
    poolPoisoned' = poolPoisoned,
  }

  // Submit async GPU wave on `sl` (0 = selective final-token prefill, 1 = decode).
  // Guards: slot free, CPU not currently reading `sl`'s buf_logits, requests disjoint from other slot.
  action submitDualSlot(sl: int, rset: Set[int], lmode: int, lk: int): bool = {
    val other = 1 - sl
    val nextEp = submittedEpoch + 1
    val pinned = rset.fold(Set(), (acc, r) => acc.union(reqSlabs.get(r)))
    all {
      SLOTS.contains(sl),
      rset.size() >= 1,
      rset.forall(r => reqActive.get(r)),
      not(slotInFlight.get(sl)),
      cpuReadingSlot != sl,
      not(slotInFlight.get(other)) or rset.intersect(slotReqs.get(other)) == Set(),
      lmode >= 0 and lmode <= 2,
      lk >= 0 and lk <= MAX_LOGITS_K,
      (lmode == 0) implies (lk == 0),
      (lmode > 0) implies (lk >= 1 and lk <= rset.size()),
      slotInFlight' = slotInFlight.set(sl, true),
      slotReqs' = slotReqs.set(sl, rset),
      slotEpoch' = slotEpoch.set(sl, nextEp),
      slotLogitsMode' = slotLogitsMode.set(sl, lmode),
      slotLogitsK' = slotLogitsK.set(sl, lk),
      slotLogitsOwner' = if (lmode > 0) slotLogitsOwner.set(sl, nextEp) else slotLogitsOwner,
      slotSlabs' = slotSlabs.set(sl, pinned),
      submittedEpoch' = nextEp,
      slabRefcount' = SLABS.mapBy(s =>
        if (pinned.contains(s)) slabRefcount.get(s) + 1 else slabRefcount.get(s)),
      reqActive' = reqActive,
      reqDisableShare' = reqDisableShare,
      reqCommittedLen' = reqCommittedLen,
      reqTentativeLen' = reqTentativeLen,
      reqPubCursor' = reqPubCursor,
      reqSlabs' = reqSlabs,
      reqLastReadKey' = reqLastReadKey,
      retiredEpoch' = retiredEpoch,
      lastRetiredSlot' = lastRetiredSlot,
      cpuReadingSlot' = cpuReadingSlot,
      poolLen' = poolLen,
      poolPoisoned' = poolPoisoned,
    }
  }

  // Retire in-flight slot `sl` strictly in FIFO epoch order, releasing deferred GPU slab pins
  // and latching `cpuReadingSlot = sl` (if logits were produced) so CPU can hash `slots[sl].buf_logits`
  // concurrently while `1 - sl` executes on the Metal GPU!
  action retireDualSlot(sl: int): bool = {
    val pinned = slotSlabs.get(sl)
    val hasLogits = slotLogitsMode.get(sl) > 0
    val rset = slotReqs.get(sl)
    all {
      SLOTS.contains(sl),
      slotInFlight.get(sl),
      cpuReadingSlot == -1,
      slotEpoch.get(sl) == retiredEpoch + 1,
      slotInFlight' = slotInFlight.set(sl, false),
      slotReqs' = slotReqs.set(sl, Set()),
      slotSlabs' = slotSlabs.set(sl, Set()),
      retiredEpoch' = retiredEpoch + 1,
      lastRetiredSlot' = sl,
      cpuReadingSlot' = if (hasLogits) sl else -1,
      slabRefcount' = SLABS.mapBy(s =>
        if (pinned.contains(s)) slabRefcount.get(s) - 1 else slabRefcount.get(s)),
      reqCommittedLen' = REQS.mapBy(r =>
        if (rset.contains(r) and hasLogits and not(reqIsContract(r)))
          reqCommittedLen.get(r) + 4
        else reqCommittedLen.get(r)),
      reqTentativeLen' = REQS.mapBy(r =>
        if (rset.contains(r) and hasLogits and reqIsContract(r))
          reqTentativeLen.get(r) + 4
        else reqTentativeLen.get(r)),
      reqActive' = reqActive,
      reqDisableShare' = reqDisableShare,
      reqPubCursor' = reqPubCursor,
      reqSlabs' = reqSlabs,
      reqLastReadKey' = reqLastReadKey,
      slotEpoch' = slotEpoch,
      slotLogitsMode' = slotLogitsMode,
      slotLogitsK' = slotLogitsK,
      slotLogitsOwner' = slotLogitsOwner,
      submittedEpoch' = submittedEpoch,
      poolLen' = poolLen,
      poolPoisoned' = poolPoisoned,
    }
  }

  // CPU finishes hashing `slots[cpuReadingSlot].buf_logits`, freeing that slot for reuse.
  action finishCpuLogitsRead: bool = all {
    cpuReadingSlot != -1,
    cpuReadingSlot' = -1,
    slotLogitsOwner' = slotLogitsOwner.set(cpuReadingSlot, 0),
    reqActive' = reqActive,
    reqDisableShare' = reqDisableShare,
    reqCommittedLen' = reqCommittedLen,
    reqTentativeLen' = reqTentativeLen,
    reqPubCursor' = reqPubCursor,
    reqSlabs' = reqSlabs,
    reqLastReadKey' = reqLastReadKey,
    slotInFlight' = slotInFlight,
    slotReqs' = slotReqs,
    slotEpoch' = slotEpoch,
    slotLogitsMode' = slotLogitsMode,
    slotLogitsK' = slotLogitsK,
    slotSlabs' = slotSlabs,
    submittedEpoch' = submittedEpoch,
    retiredEpoch' = retiredEpoch,
    lastRetiredSlot' = lastRetiredSlot,
    poolLen' = poolLen,
    poolPoisoned' = poolPoisoned,
    slabRefcount' = slabRefcount,
  }

  // K1: Streaming cursor-tracked verified chunk publish into ProducerDigest-salted lineage pool.
  // Strictly requires: active, non-contract, not disable_sharing, >= STREAM_STRIDE newly committed tokens.
  action streamPublishChunk(r: int): bool = {
    val k = saltedKey(r)
    val delta = reqCommittedLen.get(r) - reqPubCursor.get(r)
    val nextLen = if (poolLen.get(k) + delta > RING_CAP) RING_CAP else poolLen.get(k) + delta
    all {
      REQS.contains(r),
      reqActive.get(r),
      not(reqIsContract(r)),
      not(reqDisableShare.get(r)),
      delta >= STREAM_STRIDE,
      reqPubCursor' = reqPubCursor.set(r, reqCommittedLen.get(r)),
      poolLen' = poolLen.set(k, nextLen),
      reqActive' = reqActive,
      reqDisableShare' = reqDisableShare,
      reqCommittedLen' = reqCommittedLen,
      reqTentativeLen' = reqTentativeLen,
      reqSlabs' = reqSlabs,
      reqLastReadKey' = reqLastReadKey,
      slotInFlight' = slotInFlight,
      slotReqs' = slotReqs,
      slotEpoch' = slotEpoch,
      slotLogitsMode' = slotLogitsMode,
      slotLogitsK' = slotLogitsK,
      slotLogitsOwner' = slotLogitsOwner,
      slotSlabs' = slotSlabs,
      submittedEpoch' = submittedEpoch,
      retiredEpoch' = retiredEpoch,
      lastRetiredSlot' = lastRetiredSlot,
      cpuReadingSlot' = cpuReadingSlot,
      poolPoisoned' = poolPoisoned,
      slabRefcount' = slabRefcount,
    }
  }

  // K1: Follower reads speculative drafts strictly from its own ProducerDigest-salted pool key.
  action proposeFromSaltedPool(r: int): bool = {
    val k = saltedKey(r)
    all {
      REQS.contains(r),
      reqActive.get(r),
      not(reqDisableShare.get(r)),
      poolLen.get(k) > 0,
      reqLastReadKey' = reqLastReadKey.set(r, k),
      reqActive' = reqActive,
      reqDisableShare' = reqDisableShare,
      reqCommittedLen' = reqCommittedLen,
      reqTentativeLen' = reqTentativeLen,
      reqPubCursor' = reqPubCursor,
      reqSlabs' = reqSlabs,
      slotInFlight' = slotInFlight,
      slotReqs' = slotReqs,
      slotEpoch' = slotEpoch,
      slotLogitsMode' = slotLogitsMode,
      slotLogitsK' = slotLogitsK,
      slotLogitsOwner' = slotLogitsOwner,
      slotSlabs' = slotSlabs,
      submittedEpoch' = submittedEpoch,
      retiredEpoch' = retiredEpoch,
      lastRetiredSlot' = lastRetiredSlot,
      cpuReadingSlot' = cpuReadingSlot,
      poolLen' = poolLen,
      poolPoisoned' = poolPoisoned,
      slabRefcount' = slabRefcount,
    }
  }

  // Finish request: flush remaining verified tail (< STREAM_STRIDE) if non-contract & shareable,
  // and release host slabs (in-flight GPU slot pins remain safely refcounted until slot retire!).
  action finishReq(r: int): bool = {
    val k = saltedKey(r)
    val rem = reqCommittedLen.get(r) - reqPubCursor.get(r)
    val canPub = not(reqIsContract(r)) and not(reqDisableShare.get(r)) and rem > 0
    val nextLen = if (canPub)
      (if (poolLen.get(k) + rem > RING_CAP) RING_CAP else poolLen.get(k) + rem)
      else poolLen.get(k)
    val owned = reqSlabs.get(r)
    all {
      REQS.contains(r),
      reqActive.get(r),
      reqActive' = reqActive.set(r, false),
      reqSlabs' = reqSlabs.set(r, Set()),
      reqPubCursor' = if (canPub) reqPubCursor.set(r, reqCommittedLen.get(r)) else reqPubCursor,
      reqLastReadKey' = reqLastReadKey.set(r, 0),
      poolLen' = poolLen.set(k, nextLen),
      slabRefcount' = SLABS.mapBy(s =>
        if (owned.contains(s)) slabRefcount.get(s) - 1 else slabRefcount.get(s)),
      reqDisableShare' = reqDisableShare,
      reqCommittedLen' = reqCommittedLen,
      reqTentativeLen' = reqTentativeLen,
      slotInFlight' = slotInFlight,
      slotReqs' = slotReqs,
      slotEpoch' = slotEpoch,
      slotLogitsMode' = slotLogitsMode,
      slotLogitsK' = slotLogitsK,
      slotLogitsOwner' = slotLogitsOwner,
      slotSlabs' = slotSlabs,
      submittedEpoch' = submittedEpoch,
      retiredEpoch' = retiredEpoch,
      lastRetiredSlot' = lastRetiredSlot,
      cpuReadingSlot' = cpuReadingSlot,
      poolPoisoned' = poolPoisoned,
    }
  }

  action step = any {
    nondet r = oneOf(REQS)
    nondet dis = oneOf(Set(false, true))
    nondet sb = oneOf(SLABS)
    admitReq(r, dis, sb),

    nondet sl = oneOf(SLOTS)
    nondet r1 = oneOf(REQS)
    nondet lm = oneOf(Set(0, 1, 2))
    submitDualSlot(sl, Set(r1), lm, if (lm == 0) 0 else 1),

    nondet sl = oneOf(SLOTS)
    retireDualSlot(sl),

    finishCpuLogitsRead,

    nondet r = oneOf(REQS)
    streamPublishChunk(r),

    nondet r = oneOf(REQS)
    proposeFromSaltedPool(r),

    nondet r = oneOf(REQS)
    finishReq(r),
  }

  // ── Safety Invariants (Phase K / ADR-0008) ──

  // 1. Per-slot buf_logits isolation: CPU-read slot is never in-flight and never shares
  //    logits epoch ownership with the concurrent GPU slot.
  val invDualSlotLogitsIsolated: bool = and {
    (cpuReadingSlot != -1) implies (
      SLOTS.contains(cpuReadingSlot) and not(slotInFlight.get(cpuReadingSlot))
    ),
    (slotLogitsOwner.get(0) > 0 and slotLogitsOwner.get(1) > 0) implies
      (slotLogitsOwner.get(0) != slotLogitsOwner.get(1)),
    SLOTS.forall(sl => slotLogitsK.get(sl) >= 0 and slotLogitsK.get(sl) <= MAX_LOGITS_K),
  }

  // 2. Disjoint requests across concurrently in-flight slots.
  val invDisjointActiveSlotRequests: bool =
    (slotInFlight.get(0) and slotInFlight.get(1)) implies
      (slotReqs.get(0).intersect(slotReqs.get(1)) == Set())

  // 3. Monotone FIFO epoch retirement across dual slots.
  val invStrictFifoDualSlotRetire: bool = and {
    retiredEpoch <= submittedEpoch,
    SLOTS.forall(sl => slotInFlight.get(sl) implies slotEpoch.get(sl) > retiredEpoch),
  }

  // 4. Verified-only streaming publication: zero unverified/tentative poison and monotone cursor.
  val invNoUnverifiedOrTentativeStreamPublish: bool = and {
    POOL_KEYS.forall(k => not(poolPoisoned.get(k))),
    REQS.forall(r => reqPubCursor.get(r) <= reqCommittedLen.get(r)),
    REQS.forall(r => reqIsContract(r) implies reqPubCursor.get(r) == 0),
  }

  // 5. ProducerDigest-salted & disable_sharing stream pool isolation + bounded ring cap.
  val invProducerSaltedStreamPoolIsolation: bool = and {
    POOL_KEYS.forall(k => poolLen.get(k) >= 0 and poolLen.get(k) <= RING_CAP),
    REQS.forall(r =>
      (reqLastReadKey.get(r) != 0) implies (
        not(reqDisableShare.get(r)) and reqLastReadKey.get(r) == saltedKey(r)
      )),
    REQS.forall(r => reqDisableShare.get(r) implies reqPubCursor.get(r) == 0),
  }

  // 6. Exact COW slab refcount conservation + zero leak when drained.
  val invExactSlabConservation: bool =
    SLABS.forall(s =>
      slabRefcount.get(s) == countSlabOwners(s, reqActive, reqSlabs, slotInFlight, slotSlabs)
      and slabRefcount.get(s) >= 0)

  val invZeroLeakOnDrain: bool =
    (REQS.forall(r => not(reqActive.get(r))) and SLOTS.forall(sl => not(slotInFlight.get(sl))))
      implies SLABS.forall(s => slabRefcount.get(s) == 0)

  val invAll: bool = and {
    invDualSlotLogitsIsolated,
    invDisjointActiveSlotRequests,
    invStrictFifoDualSlotRetire,
    invNoUnverifiedOrTentativeStreamPublish,
    invProducerSaltedStreamPoolIsolation,
    invExactSlabConservation,
    invZeroLeakOnDrain,
  }
}
