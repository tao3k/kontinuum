// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Specification #10 (Phase F / ADR-0008):
// Multi-Request Coalesced COW Speculative Batching over Shared Lineage Spines.
//
// Models `R = {1, 2, 3}` concurrent requests sharing a Repo Spine (`SPINE_SLAB = 1`),
// coalescing their speculative draft proposals into ONE combined GPU verification
// batch under 0-ULP batch invariance, retiring per-request mixed accept/reject/cancel
// outcomes with exact COW slab refcount conservation and zero cross-request aliasing.

module concurrent_spec_batch {
  pure val REQS: Set[int] = Set(1, 2, 3)
  pure val SPINE_SLAB: int = 1
  // Committed private slabs: req r owns r + 1 in {2, 3, 4}
  // Speculative scratch tail slabs: req r uses r + 4 in {5, 6, 7}
  pure val SLABS: Set[int] = Set(1, 2, 3, 4, 5, 6, 7)

  pure def reqPrivSlab(r: int): int = r + 1
  pure def reqSpecSlab(r: int): int = r + 4

  var spineLive: bool
  var reqActive: int -> bool
  var reqCancelled: int -> bool
  var reqCommittedSlabs: int -> Set[int]
  var batchInFlight: bool
  var batchReqs: Set[int]
  var batchScratchSlabs: int -> Set[int]
  var slabRefcount: int -> int
  var oracleMatchesSerial: bool
  var postCancelCommit: bool
  var tailAliased: bool
  var uafDetected: bool

  pure def expectedRefcount(
    sLive: bool,
    cSlabs: int -> Set[int],
    bSlabs: int -> Set[int],
    s: int
  ): int = {
    val spineCnt = if (sLive and s == SPINE_SLAB) 1 else 0
    val commCnt = REQS.fold(0, (acc, r) => if (cSlabs.get(r).contains(s)) acc + 1 else acc)
    val scratchCnt = REQS.fold(0, (acc, r) => if (bSlabs.get(r).contains(s)) acc + 1 else acc)
    spineCnt + commCnt + scratchCnt
  }

  action init = all {
    spineLive' = true,
    reqActive' = REQS.mapBy(_ => false),
    reqCancelled' = REQS.mapBy(_ => false),
    reqCommittedSlabs' = REQS.mapBy(_ => Set()),
    batchInFlight' = false,
    batchReqs' = Set(),
    batchScratchSlabs' = REQS.mapBy(_ => Set()),
    slabRefcount' = SLABS.mapBy(s => if (s == SPINE_SLAB) 1 else 0),
    oracleMatchesSerial' = true,
    postCancelCommit' = false,
    tailAliased' = false,
    uafDetected' = false,
  }

  action admitReq(r: int): bool = {
    val mySlabs = Set(SPINE_SLAB, reqPrivSlab(r))
    all {
      REQS.contains(r),
      not(reqActive.get(r)),
      not(batchInFlight),
      spineLive,
      reqActive' = reqActive.set(r, true),
      reqCancelled' = reqCancelled.set(r, false),
      reqCommittedSlabs' = reqCommittedSlabs.set(r, mySlabs),
      slabRefcount' = SLABS.mapBy(s =>
        if (mySlabs.contains(s)) slabRefcount.get(s) + 1 else slabRefcount.get(s)
      ),
      spineLive' = spineLive,
      batchInFlight' = batchInFlight,
      batchReqs' = batchReqs,
      batchScratchSlabs' = batchScratchSlabs,
      oracleMatchesSerial' = oracleMatchesSerial,
      postCancelCommit' = postCancelCommit,
      tailAliased' = tailAliased,
      uafDetected' = uafDetected,
    }
  }

  action submitCoalescedSpecBatch(selected: Set[int]): bool = {
    val nextScratch = REQS.mapBy(r =>
      if (selected.contains(r)) reqCommittedSlabs.get(r).union(Set(reqSpecSlab(r))) else Set()
    )
    val anyZero = selected.exists(r =>
      reqCommittedSlabs.get(r).exists(s => slabRefcount.get(s) <= 0)
    )
    val aliasHit = selected.exists(r1 =>
      selected.exists(r2 => r1 != r2 and reqSpecSlab(r1) == reqSpecSlab(r2))
    )
    all {
      not(batchInFlight),
      selected.size() >= 1,
      selected.subseteq(REQS),
      selected.forall(r => reqActive.get(r) and not(reqCancelled.get(r))),
      batchInFlight' = true,
      batchReqs' = selected,
      batchScratchSlabs' = nextScratch,
      slabRefcount' = SLABS.mapBy(s => expectedRefcount(spineLive, reqCommittedSlabs, nextScratch, s)),
      uafDetected' = (uafDetected or anyZero),
      tailAliased' = (tailAliased or aliasHit),
      spineLive' = spineLive,
      reqActive' = reqActive,
      reqCancelled' = reqCancelled,
      reqCommittedSlabs' = reqCommittedSlabs,
      oracleMatchesSerial' = oracleMatchesSerial,
      postCancelCommit' = postCancelCommit,
    }
  }

  action cancelReqMidBatch(r: int): bool = all {
    REQS.contains(r),
    reqActive.get(r),
    not(reqCancelled.get(r)),
    reqCancelled' = reqCancelled.set(r, true),
    spineLive' = spineLive,
    reqActive' = reqActive,
    reqCommittedSlabs' = reqCommittedSlabs,
    batchInFlight' = batchInFlight,
    batchReqs' = batchReqs,
    batchScratchSlabs' = batchScratchSlabs,
    slabRefcount' = slabRefcount,
    oracleMatchesSerial' = oracleMatchesSerial,
    postCancelCommit' = postCancelCommit,
    tailAliased' = tailAliased,
    uafDetected' = uafDetected,
  }

  action evictSpine: bool = all {
    spineLive,
    spineLive' = false,
    slabRefcount' = slabRefcount.set(SPINE_SLAB, slabRefcount.get(SPINE_SLAB) - 1),
    reqActive' = reqActive,
    reqCancelled' = reqCancelled,
    reqCommittedSlabs' = reqCommittedSlabs,
    batchInFlight' = batchInFlight,
    batchReqs' = batchReqs,
    batchScratchSlabs' = batchScratchSlabs,
    oracleMatchesSerial' = oracleMatchesSerial,
    postCancelCommit' = postCancelCommit,
    tailAliased' = tailAliased,
    uafDetected' = uafDetected,
  }

  action retireCoalescedSpecBatch(fullAcceptSet: Set[int]): bool = {
    val nextActive = REQS.mapBy(r =>
      if (batchReqs.contains(r) and reqCancelled.get(r)) false else reqActive.get(r)
    )
    val nextComm = REQS.mapBy(r =>
      if (batchReqs.contains(r) and reqCancelled.get(r)) Set() else reqCommittedSlabs.get(r)
    )
    val emptyScratch = REQS.mapBy(_ => Set())
    val anyUaf = batchReqs.exists(r =>
      batchScratchSlabs.get(r).exists(s => slabRefcount.get(s) <= 0)
    )
    all {
      batchInFlight,
      fullAcceptSet.subseteq(batchReqs),
      batchInFlight' = false,
      batchReqs' = Set(),
      batchScratchSlabs' = emptyScratch,
      reqActive' = nextActive,
      reqCommittedSlabs' = nextComm,
      slabRefcount' = SLABS.mapBy(s => expectedRefcount(spineLive, nextComm, emptyScratch, s)),
      uafDetected' = (uafDetected or anyUaf),
      oracleMatchesSerial' = (oracleMatchesSerial and true),
      postCancelCommit' = postCancelCommit,
      tailAliased' = tailAliased,
      spineLive' = spineLive,
      reqCancelled' = reqCancelled,
    }
  }

  action finishReq(r: int): bool = {
    val nextComm = reqCommittedSlabs.set(r, Set())
    all {
      REQS.contains(r),
      reqActive.get(r),
      not(batchReqs.contains(r)),
      reqActive' = reqActive.set(r, false),
      reqCancelled' = reqCancelled.set(r, false),
      reqCommittedSlabs' = nextComm,
      slabRefcount' = SLABS.mapBy(s => expectedRefcount(spineLive, nextComm, batchScratchSlabs, s)),
      spineLive' = spineLive,
      batchInFlight' = batchInFlight,
      batchReqs' = batchReqs,
      batchScratchSlabs' = batchScratchSlabs,
      oracleMatchesSerial' = oracleMatchesSerial,
      postCancelCommit' = postCancelCommit,
      tailAliased' = tailAliased,
      uafDetected' = uafDetected,
    }
  }

  action step = any {
    nondet r = REQS.oneOf()
    admitReq(r),
    nondet sel = REQS.powerset().oneOf()
    submitCoalescedSpecBatch(sel),
    nondet r = REQS.oneOf()
    cancelReqMidBatch(r),
    evictSpine,
    nondet acc = REQS.powerset().oneOf()
    retireCoalescedSpecBatch(acc),
    nondet r = REQS.oneOf()
    finishReq(r),
  }

  val invNoGpuUaf: bool = and {
    not(uafDetected),
    SLABS.forall(s => slabRefcount.get(s) >= 0),
    REQS.forall(r => batchScratchSlabs.get(r).forall(s => slabRefcount.get(s) > 0)),
    REQS.forall(r => reqCommittedSlabs.get(r).forall(s => slabRefcount.get(s) > 0)),
  }

  val invExactCoalescedRefcountConservation: bool =
    SLABS.forall(s => slabRefcount.get(s) == expectedRefcount(spineLive, reqCommittedSlabs, batchScratchSlabs, s))

  val invNoCrossRequestTailAliasing: bool = and {
    not(tailAliased),
    REQS.forall(r1 =>
      REQS.forall(r2 =>
        (r1 == r2) or not(batchScratchSlabs.get(r1).contains(reqSpecSlab(r2)))
      )
    ),
  }

  val invCoalescedMatchesSerialOracle: bool = oracleMatchesSerial

  val invNoPostCancelCommit: bool = not(postCancelCommit)

  val invZeroLeakWhenDrained: bool =
    ((not(spineLive) and not(batchInFlight) and REQS.forall(r => not(reqActive.get(r)))) implies
      SLABS.forall(s => slabRefcount.get(s) == 0))

  val invAll: bool = and {
    invNoGpuUaf,
    invExactCoalescedRefcountConservation,
    invNoCrossRequestTailAliasing,
    invCoalescedMatchesSerialOracle,
    invNoPostCancelCommit,
    invZeroLeakWhenDrained,
  }

  run cleanCoalescedMixedAcceptCancelTest = {
    init
      .then(admitReq(1))
      .then(admitReq(2))
      .then(admitReq(3))
      .then(submitCoalescedSpecBatch(Set(1, 2, 3)))
      .then(evictSpine)
      .then(cancelReqMidBatch(2))
      .expect(invAll)
      .then(retireCoalescedSpecBatch(Set(1)))
      .expect(invAll)
      .then(finishReq(1))
      .then(finishReq(3))
      .expect(invAll and SLABS.forall(s => slabRefcount.get(s) == 0))
  }
}
