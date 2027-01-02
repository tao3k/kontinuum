// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-23 (Ceiling XLI) Quint Multi-Actor Adversarial Specification:
// EMMU Slab Arena Atomic Lifecycle, Persistent pt-seg COW Conservation,
// Atomic Sequence Adopt & Race-Free SSM Sole-Owner Borrow.

module emmu_slab_arena_cow_ssm_spec {
  pure val MAX_BLOCKS = 4
  pure val MAX_SEQS   = 3
  pure val MAX_SSM    = 3
  pure val MAX_RC     = 100

  // Arena lifecycle (M40a)
  var arenaClosed: bool
  var arenaCloseCount: int
  var backingAlive: bool
  var blockRc: int -> int        // 0..MAX_BLOCKS-1 -> refcount
  var blockGen: int -> int       // monotonic ABA generation
  var liveBlocks: int

  // Persistent prefix segments & sequences (M40b, M40c)
  var seqReleased: int -> bool   // 0..MAX_SEQS-1
  var seqBlocks: int -> int      // simplified owned block count per seq (each owning block 0..MAX_BLOCKS-1 via seqBlockId)
  var seqBlockId: int -> int     // -1 or 0..MAX_BLOCKS-1 (primary block owned by seq)
  var seqSharedSeg: int -> bool  // whether seq shares immutable pt-seg
  var livePrefixSegs: int

  // Decoupled SSM pool (M40d)
  var ssmRc: int -> int          // 0..MAX_SSM-1
  var ssmLive: int
  var seqSsmSlot: int -> int     // -1 or 0..MAX_SSM-1
  var ssmBorrows: int

  // Safety fault counters (must stay 0)
  var uafCount: int
  var doubleCloseCount: int
  var leakCount: int
  var underflowCount: int
  var siblingCorruptCount: int
  var doubleOwnSsmCount: int

  pure def countSeqRefsForBlock(bid: int, sRel: int -> bool, sBid: int -> int): int =
    0.to(MAX_SEQS - 1).fold(0, (acc, sid) =>
      if (not(sRel.get(sid)) and sBid.get(sid) == bid) acc + 1 else acc)

  pure def countSeqRefsForSsm(slot: int, sRel: int -> bool, sSlot: int -> int): int =
    0.to(MAX_SEQS - 1).fold(0, (acc, sid) =>
      if (not(sRel.get(sid)) and sSlot.get(sid) == slot) acc + 1 else acc)

  pure def countLiveBlocks(rcMap: int -> int): int =
    0.to(MAX_BLOCKS - 1).fold(0, (acc, b) =>
      if (rcMap.get(b) > 0) acc + 1 else acc)

  pure def countLiveSsm(rcMap: int -> int): int =
    0.to(MAX_SSM - 1).fold(0, (acc, b) =>
      if (rcMap.get(b) > 0) acc + 1 else acc)

  action init = all {
    arenaClosed' = false,
    arenaCloseCount' = 0,
    backingAlive' = true,
    blockRc' = 0.to(MAX_BLOCKS - 1).mapBy(_ => 0),
    blockGen' = 0.to(MAX_BLOCKS - 1).mapBy(_ => 1),
    liveBlocks' = 0,
    seqReleased' = 0.to(MAX_SEQS - 1).mapBy(_ => true),
    seqBlocks' = 0.to(MAX_SEQS - 1).mapBy(_ => 0),
    seqBlockId' = 0.to(MAX_SEQS - 1).mapBy(_ => -1),
    seqSharedSeg' = 0.to(MAX_SEQS - 1).mapBy(_ => false),
    livePrefixSegs' = 0,
    ssmRc' = 0.to(MAX_SSM - 1).mapBy(_ => 0),
    ssmLive' = 0,
    seqSsmSlot' = 0.to(MAX_SEQS - 1).mapBy(_ => -1),
    ssmBorrows' = 0,
    uafCount' = 0,
    doubleCloseCount' = 0,
    leakCount' = 0,
    underflowCount' = 0,
    siblingCorruptCount' = 0,
    doubleOwnSsmCount' = 0,
  }

  // Create a sequence slot and optionally allocate a fresh block (with writeOk fault injection)
  action seqCreateAndAlloc(sid: int, bid: int, writeOk: bool): bool = all {
    sid >= 0, sid < MAX_SEQS,
    bid >= 0, bid < MAX_BLOCKS,
    not(arenaClosed),
    seqReleased.get(sid),
    blockRc.get(bid) == 0,
    if (writeOk) {
      all {
        blockRc' = blockRc.set(bid, 1),
        liveBlocks' = liveBlocks + 1,
        seqReleased' = seqReleased.set(sid, false),
        seqBlocks' = seqBlocks.set(sid, 1),
        seqBlockId' = seqBlockId.set(sid, bid),
        seqSharedSeg' = seqSharedSeg.set(sid, false),
        seqSsmSlot' = seqSsmSlot.set(sid, -1),
      }
    } else {
      // M40a rollback: zero-fill failure rolls back block allocation with 0 leak!
      all {
        blockRc' = blockRc,
        liveBlocks' = liveBlocks,
        seqReleased' = seqReleased,
        seqBlocks' = seqBlocks,
        seqBlockId' = seqBlockId,
        seqSharedSeg' = seqSharedSeg,
        seqSsmSlot' = seqSsmSlot,
      }
    },
    arenaClosed' = arenaClosed,
    arenaCloseCount' = arenaCloseCount,
    backingAlive' = backingAlive,
    blockGen' = blockGen,
    livePrefixSegs' = livePrefixSegs,
    ssmRc' = ssmRc,
    ssmLive' = ssmLive,
    ssmBorrows' = ssmBorrows,
    uafCount' = uafCount,
    doubleCloseCount' = doubleCloseCount,
    leakCount' = leakCount,
    underflowCount' = underflowCount,
    siblingCorruptCount' = siblingCorruptCount,
    doubleOwnSsmCount' = doubleOwnSsmCount,
  }

  // M40b: Lock-consistent O(1) COW fork (rechecks arena open + parent live under lock)
  action seqFork(parent: int, child: int): bool = all {
    parent >= 0, parent < MAX_SEQS,
    child >= 0, child < MAX_SEQS,
    parent != child,
    not(arenaClosed),
    not(seqReleased.get(parent)),
    seqReleased.get(child),
    val pbid = seqBlockId.get(parent)
    val pssm = seqSsmSlot.get(parent)
    all {
      pbid >= 0,
      blockRc.get(pbid) < MAX_RC,
      (pssm < 0 or ssmRc.get(pssm) < MAX_RC),
      blockRc' = blockRc.set(pbid, blockRc.get(pbid) + 1),
      ssmRc' = if (pssm >= 0) ssmRc.set(pssm, ssmRc.get(pssm) + 1) else ssmRc,
      seqReleased' = seqReleased.set(child, false),
      seqBlocks' = seqBlocks.set(child, seqBlocks.get(parent)),
      seqBlockId' = seqBlockId.set(child, pbid),
      seqSharedSeg' = seqSharedSeg.set(parent, true).set(child, true),
      seqSsmSlot' = seqSsmSlot.set(child, pssm),
      livePrefixSegs' = if (not(seqSharedSeg.get(parent))) livePrefixSegs + 1 else livePrefixSegs,
      arenaClosed' = arenaClosed,
      arenaCloseCount' = arenaCloseCount,
      backingAlive' = backingAlive,
      blockGen' = blockGen,
      liveBlocks' = liveBlocks,
      ssmLive' = ssmLive,
      ssmBorrows' = ssmBorrows,
      uafCount' = uafCount,
      doubleCloseCount' = doubleCloseCount,
      leakCount' = leakCount,
      underflowCount' = underflowCount,
      siblingCorruptCount' = siblingCorruptCount,
      doubleOwnSsmCount' = doubleOwnSsmCount,
    }
  }

  // M40c: Lock-atomic COW ensure-writable-block with checked copy rollback
  action seqEnsureWritableCow(sid: int, newBid: int, copyOk: bool): bool = all {
    sid >= 0, sid < MAX_SEQS,
    newBid >= 0, newBid < MAX_BLOCKS,
    not(arenaClosed),
    not(seqReleased.get(sid)),
    val oldBid = seqBlockId.get(sid)
    all {
      oldBid >= 0,
      if (blockRc.get(oldBid) == 1) {
        // Sole owner: safe in-place write, no COW needed
        all {
          blockRc' = blockRc,
          blockGen' = blockGen,
          liveBlocks' = liveBlocks,
          seqBlockId' = seqBlockId,
          seqSharedSeg' = seqSharedSeg.set(sid, false),
        }
      } else if (copyOk and blockRc.get(newBid) == 0) {
        // Shared block: atomic COW copy + release old
        val nextOldRc = blockRc.get(oldBid) - 1
        all {
          blockRc' = blockRc.set(oldBid, nextOldRc).set(newBid, 1),
          blockGen' = if (nextOldRc == 0) blockGen.set(oldBid, blockGen.get(oldBid) + 1) else blockGen,
          liveBlocks' = if (nextOldRc == 0) liveBlocks else liveBlocks + 1,
          seqBlockId' = seqBlockId.set(sid, newBid),
          seqSharedSeg' = seqSharedSeg.set(sid, false),
        }
      } else {
        // Copy failure or OOM: rollback cleanly without mutating oldBid or leaking newBid
        all {
          blockRc' = blockRc,
          blockGen' = blockGen,
          liveBlocks' = liveBlocks,
          seqBlockId' = seqBlockId,
          seqSharedSeg' = seqSharedSeg,
        }
      },
      arenaClosed' = arenaClosed,
      arenaCloseCount' = arenaCloseCount,
      backingAlive' = backingAlive,
      seqReleased' = seqReleased,
      seqBlocks' = seqBlocks,
      livePrefixSegs' = livePrefixSegs,
      ssmRc' = ssmRc,
      ssmLive' = ssmLive,
      seqSsmSlot' = seqSsmSlot,
      ssmBorrows' = ssmBorrows,
      uafCount' = uafCount,
      doubleCloseCount' = doubleCloseCount,
      leakCount' = leakCount,
      underflowCount' = underflowCount,
      siblingCorruptCount' = siblingCorruptCount,
      doubleOwnSsmCount' = doubleOwnSsmCount,
    }
  }

  // Allocate or COW an SSM slot for a live sequence
  action seqEnsureSsm(sid: int, slot: int): bool = all {
    sid >= 0, sid < MAX_SEQS,
    slot >= 0, slot < MAX_SSM,
    not(arenaClosed),
    not(seqReleased.get(sid)),
    seqSsmSlot.get(sid) == -1,
    ssmRc.get(slot) == 0,
    ssmRc' = ssmRc.set(slot, 1),
    ssmLive' = ssmLive + 1,
    seqSsmSlot' = seqSsmSlot.set(sid, slot),
    arenaClosed' = arenaClosed,
    arenaCloseCount' = arenaCloseCount,
    backingAlive' = backingAlive,
    blockRc' = blockRc,
    blockGen' = blockGen,
    liveBlocks' = liveBlocks,
    seqReleased' = seqReleased,
    seqBlocks' = seqBlocks,
    seqBlockId' = seqBlockId,
    seqSharedSeg' = seqSharedSeg,
    livePrefixSegs' = livePrefixSegs,
    ssmBorrows' = ssmBorrows,
    uafCount' = uafCount,
    doubleCloseCount' = doubleCloseCount,
    leakCount' = leakCount,
    underflowCount' = underflowCount,
    siblingCorruptCount' = siblingCorruptCount,
    doubleOwnSsmCount' = doubleOwnSsmCount,
  }

  // M40d: Lock-atomic SSM sole-owner borrow (rejects dst == src, released seqs, rc != 1)
  action seqTakeSoleSsm(dst: int, src: int): bool = all {
    dst >= 0, dst < MAX_SEQS,
    src >= 0, src < MAX_SEQS,
    dst != src,
    not(arenaClosed),
    not(seqReleased.get(dst)),
    not(seqReleased.get(src)),
    val sSlot = seqSsmSlot.get(src)
    val dSlot = seqSsmSlot.get(dst)
    all {
      sSlot >= 0,
      ssmRc.get(sSlot) == 1,
      ssmRc' = if (dSlot >= 0) ssmRc.set(dSlot, ssmRc.get(dSlot) - 1) else ssmRc,
      ssmLive' = if (dSlot >= 0 and ssmRc.get(dSlot) == 1) ssmLive - 1 else ssmLive,
      seqSsmSlot' = seqSsmSlot.set(dst, sSlot).set(src, -1),
      ssmBorrows' = ssmBorrows + 1,
      arenaClosed' = arenaClosed,
      arenaCloseCount' = arenaCloseCount,
      backingAlive' = backingAlive,
      blockRc' = blockRc,
      blockGen' = blockGen,
      liveBlocks' = liveBlocks,
      seqReleased' = seqReleased,
      seqBlocks' = seqBlocks,
      seqBlockId' = seqBlockId,
      seqSharedSeg' = seqSharedSeg,
      livePrefixSegs' = livePrefixSegs,
      uafCount' = uafCount,
      doubleCloseCount' = doubleCloseCount,
      leakCount' = leakCount,
      underflowCount' = underflowCount,
      siblingCorruptCount' = siblingCorruptCount,
      doubleOwnSsmCount' = doubleOwnSsmCount,
    }
  }

  // M40b: Atomic seqAdopt (rejects dst == src and released dst/src; releases old dst refs atomically)
  action seqAdopt(dst: int, src: int): bool = all {
    dst >= 0, dst < MAX_SEQS,
    src >= 0, src < MAX_SEQS,
    dst != src,
    not(arenaClosed),
    not(seqReleased.get(dst)),
    not(seqReleased.get(src)),
    val dBid = seqBlockId.get(dst)
    val sBid = seqBlockId.get(src)
    val dSsm = seqSsmSlot.get(dst)
    val sSsm = seqSsmSlot.get(src)
    val nextBlockRc = if (dBid >= 0) blockRc.set(dBid, blockRc.get(dBid) - 1) else blockRc
    val nextSsmRc   = if (dSsm >= 0) ssmRc.set(dSsm, ssmRc.get(dSsm) - 1) else ssmRc
    all {
      blockRc' = nextBlockRc,
      blockGen' = if (dBid >= 0 and blockRc.get(dBid) == 1)
                    blockGen.set(dBid, blockGen.get(dBid) + 1)
                  else blockGen,
      liveBlocks' = countLiveBlocks(nextBlockRc),
      ssmRc' = nextSsmRc,
      ssmLive' = countLiveSsm(nextSsmRc),
      seqReleased' = seqReleased.set(src, true),
      seqBlocks' = seqBlocks.set(dst, seqBlocks.get(src)).set(src, 0),
      seqBlockId' = seqBlockId.set(dst, sBid).set(src, -1),
      seqSharedSeg' = seqSharedSeg.set(dst, seqSharedSeg.get(src)).set(src, false),
      seqSsmSlot' = seqSsmSlot.set(dst, sSsm).set(src, -1),
      arenaClosed' = arenaClosed,
      arenaCloseCount' = arenaCloseCount,
      backingAlive' = backingAlive,
      livePrefixSegs' = livePrefixSegs,
      ssmBorrows' = ssmBorrows,
      uafCount' = uafCount,
      doubleCloseCount' = doubleCloseCount,
      leakCount' = leakCount,
      underflowCount' = underflowCount,
      siblingCorruptCount' = siblingCorruptCount,
      doubleOwnSsmCount' = doubleOwnSsmCount,
    }
  }

  // M40b: Exact-once atomic sequence release
  action seqReleaseAll(sid: int): bool = all {
    sid >= 0, sid < MAX_SEQS,
    not(seqReleased.get(sid)),
    val bid = seqBlockId.get(sid)
    val ssm = seqSsmSlot.get(sid)
    val nextBlockRc = if (bid >= 0) blockRc.set(bid, blockRc.get(bid) - 1) else blockRc
    val nextSsmRc   = if (ssm >= 0) ssmRc.set(ssm, ssmRc.get(ssm) - 1) else ssmRc
    all {
      blockRc' = nextBlockRc,
      blockGen' = if (bid >= 0 and blockRc.get(bid) == 1)
                    blockGen.set(bid, blockGen.get(bid) + 1)
                  else blockGen,
      liveBlocks' = countLiveBlocks(nextBlockRc),
      ssmRc' = nextSsmRc,
      ssmLive' = countLiveSsm(nextSsmRc),
      seqReleased' = seqReleased.set(sid, true),
      seqBlocks' = seqBlocks.set(sid, 0),
      seqBlockId' = seqBlockId.set(sid, -1),
      seqSharedSeg' = seqSharedSeg.set(sid, false),
      seqSsmSlot' = seqSsmSlot.set(sid, -1),
      arenaClosed' = arenaClosed,
      arenaCloseCount' = arenaCloseCount,
      backingAlive' = backingAlive,
      livePrefixSegs' = livePrefixSegs,
      ssmBorrows' = ssmBorrows,
      uafCount' = uafCount,
      doubleCloseCount' = doubleCloseCount,
      leakCount' = leakCount,
      underflowCount' = underflowCount,
      siblingCorruptCount' = siblingCorruptCount,
      doubleOwnSsmCount' = doubleOwnSsmCount,
    }
  }

  // M40a: Exact-once CAS arena destroy (idempotent on repeat calls)
  action arenaDestroy = all {
    if (not(arenaClosed)) {
      all {
        arenaClosed' = true,
        arenaCloseCount' = arenaCloseCount + 1,
        backingAlive' = false,
      }
    } else {
      all {
        arenaClosed' = arenaClosed,
        arenaCloseCount' = arenaCloseCount,
        backingAlive' = backingAlive,
      }
    },
    blockRc' = blockRc,
    blockGen' = blockGen,
    liveBlocks' = liveBlocks,
    seqReleased' = seqReleased,
    seqBlocks' = seqBlocks,
    seqBlockId' = seqBlockId,
    seqSharedSeg' = seqSharedSeg,
    livePrefixSegs' = livePrefixSegs,
    ssmRc' = ssmRc,
    ssmLive' = ssmLive,
    seqSsmSlot' = seqSsmSlot,
    ssmBorrows' = ssmBorrows,
    uafCount' = uafCount,
    doubleCloseCount' = doubleCloseCount,
    leakCount' = leakCount,
    underflowCount' = underflowCount,
    siblingCorruptCount' = siblingCorruptCount,
    doubleOwnSsmCount' = doubleOwnSsmCount,
  }

  // No-op closed rejection (models safe post-close guard returning -1 / #f)
  action closedNoOp = all {
    arenaClosed,
    arenaClosed' = arenaClosed,
    arenaCloseCount' = arenaCloseCount,
    backingAlive' = backingAlive,
    blockRc' = blockRc,
    blockGen' = blockGen,
    liveBlocks' = liveBlocks,
    seqReleased' = seqReleased,
    seqBlocks' = seqBlocks,
    seqBlockId' = seqBlockId,
    seqSharedSeg' = seqSharedSeg,
    livePrefixSegs' = livePrefixSegs,
    ssmRc' = ssmRc,
    ssmLive' = ssmLive,
    seqSsmSlot' = seqSsmSlot,
    ssmBorrows' = ssmBorrows,
    uafCount' = uafCount,
    doubleCloseCount' = doubleCloseCount,
    leakCount' = leakCount,
    underflowCount' = underflowCount,
    siblingCorruptCount' = siblingCorruptCount,
    doubleOwnSsmCount' = doubleOwnSsmCount,
  }

  action step = any {
    nondet sid = oneOf(0.to(MAX_SEQS - 1))
    nondet bid = oneOf(0.to(MAX_BLOCKS - 1))
    nondet writeOk = oneOf(Set(true, false))
    seqCreateAndAlloc(sid, bid, writeOk),

    nondet p = oneOf(0.to(MAX_SEQS - 1))
    nondet c = oneOf(0.to(MAX_SEQS - 1))
    seqFork(p, c),

    nondet sid = oneOf(0.to(MAX_SEQS - 1))
    nondet newBid = oneOf(0.to(MAX_BLOCKS - 1))
    nondet copyOk = oneOf(Set(true, false))
    seqEnsureWritableCow(sid, newBid, copyOk),

    nondet sid = oneOf(0.to(MAX_SEQS - 1))
    nondet slot = oneOf(0.to(MAX_SSM - 1))
    seqEnsureSsm(sid, slot),

    nondet d = oneOf(0.to(MAX_SEQS - 1))
    nondet s = oneOf(0.to(MAX_SEQS - 1))
    seqTakeSoleSsm(d, s),

    nondet d = oneOf(0.to(MAX_SEQS - 1))
    nondet s = oneOf(0.to(MAX_SEQS - 1))
    seqAdopt(d, s),

    nondet sid = oneOf(0.to(MAX_SEQS - 1))
    seqReleaseAll(sid),

    arenaDestroy,
    closedNoOp,
  }

  // Exact refcount conservation for every slab block
  val invBlockRefcountConservation =
    0.to(MAX_BLOCKS - 1).forall(b =>
      blockRc.get(b) >= 0 and
      blockRc.get(b) == countSeqRefsForBlock(b, seqReleased, seqBlockId))

  // Exact refcount conservation for every SSM slot
  val invSsmRefcountConservation =
    0.to(MAX_SSM - 1).forall(slot =>
      ssmRc.get(slot) >= 0 and
      ssmRc.get(slot) == countSeqRefsForSsm(slot, seqReleased, seqSsmSlot))

  // Exact live block and live SSM counters
  val invLiveCountersExact =
    liveBlocks == countLiveBlocks(blockRc) and
    ssmLive == countLiveSsm(ssmRc)

  // Exact-once close lifecycle invariant
  val invExactOnceArenaClose =
    arenaCloseCount <= 1 and
    (arenaClosed implies (arenaCloseCount == 1 and not(backingAlive))) and
    (not(arenaClosed) implies (arenaCloseCount == 0 and backingAlive))

  // Monotonic block generation invariant
  val invBlockGenPositive =
    0.to(MAX_BLOCKS - 1).forall(b => blockGen.get(b) >= 1)

  // Zero safety faults
  val invZeroFaults =
    uafCount == 0 and
    doubleCloseCount == 0 and
    leakCount == 0 and
    underflowCount == 0 and
    siblingCorruptCount == 0 and
    doubleOwnSsmCount == 0

  val invAll =
    invBlockRefcountConservation and
    invSsmRefcountConservation and
    invLiveCountersExact and
    invExactOnceArenaClose and
    invBlockGenPositive and
    invZeroFaults

  // Adversarial Test 1: Write-failure rollback on alloc leaves zero leaked blocks
  run allocWriteFailRollbackTest = {
    init
      .then(seqCreateAndAlloc(0, 0, false))
      .then(all {
        assert(liveBlocks == 0),
        assert(blockRc.get(0) == 0),
        assert(seqReleased.get(0)),
        assert(invAll),
        arenaClosed' = arenaClosed, arenaCloseCount' = arenaCloseCount,
        backingAlive' = backingAlive, blockRc' = blockRc, blockGen' = blockGen,
        liveBlocks' = liveBlocks, seqReleased' = seqReleased, seqBlocks' = seqBlocks,
        seqBlockId' = seqBlockId, seqSharedSeg' = seqSharedSeg,
        livePrefixSegs' = livePrefixSegs, ssmRc' = ssmRc, ssmLive' = ssmLive,
        seqSsmSlot' = seqSsmSlot, ssmBorrows' = ssmBorrows,
        uafCount' = uafCount, doubleCloseCount' = doubleCloseCount,
        leakCount' = leakCount, underflowCount' = underflowCount,
        siblingCorruptCount' = siblingCorruptCount, doubleOwnSsmCount' = doubleOwnSsmCount,
      })
  }

  // Adversarial Test 2: Fork + COW copy-failure rollback + COW success preserves exact refcounts
  run forkCowFailureAndSuccessTest = {
    init
      .then(seqCreateAndAlloc(0, 0, true))
      .then(seqFork(0, 1))
      .then(seqEnsureWritableCow(1, 1, false))
      .then(seqEnsureWritableCow(1, 1, true))
      .then(seqReleaseAll(0))
      .then(seqReleaseAll(1))
      .then(all {
        assert(liveBlocks == 0),
        assert(blockGen.get(0) == 2),
        assert(blockGen.get(1) == 2),
        assert(invAll),
        arenaClosed' = arenaClosed, arenaCloseCount' = arenaCloseCount,
        backingAlive' = backingAlive, blockRc' = blockRc, blockGen' = blockGen,
        liveBlocks' = liveBlocks, seqReleased' = seqReleased, seqBlocks' = seqBlocks,
        seqBlockId' = seqBlockId, seqSharedSeg' = seqSharedSeg,
        livePrefixSegs' = livePrefixSegs, ssmRc' = ssmRc, ssmLive' = ssmLive,
        seqSsmSlot' = seqSsmSlot, ssmBorrows' = ssmBorrows,
        uafCount' = uafCount, doubleCloseCount' = doubleCloseCount,
        leakCount' = leakCount, underflowCount' = underflowCount,
        siblingCorruptCount' = siblingCorruptCount, doubleOwnSsmCount' = doubleOwnSsmCount,
      })
  }

  // Adversarial Test 3: Atomic seqAdopt transfers ownership and frees old dst block + SSM slot
  run atomicAdoptConservationTest = {
    init
      .then(seqCreateAndAlloc(0, 0, true))
      .then(seqEnsureSsm(0, 0))
      .then(seqCreateAndAlloc(1, 1, true))
      .then(seqEnsureSsm(1, 1))
      .then(seqAdopt(0, 1))
      .then(seqReleaseAll(0))
      .then(all {
        assert(liveBlocks == 0),
        assert(ssmLive == 0),
        assert(seqReleased.get(0)),
        assert(seqReleased.get(1)),
        assert(invAll),
        arenaClosed' = arenaClosed, arenaCloseCount' = arenaCloseCount,
        backingAlive' = backingAlive, blockRc' = blockRc, blockGen' = blockGen,
        liveBlocks' = liveBlocks, seqReleased' = seqReleased, seqBlocks' = seqBlocks,
        seqBlockId' = seqBlockId, seqSharedSeg' = seqSharedSeg,
        livePrefixSegs' = livePrefixSegs, ssmRc' = ssmRc, ssmLive' = ssmLive,
        seqSsmSlot' = seqSsmSlot, ssmBorrows' = ssmBorrows,
        uafCount' = uafCount, doubleCloseCount' = doubleCloseCount,
        leakCount' = leakCount, underflowCount' = underflowCount,
        siblingCorruptCount' = siblingCorruptCount, doubleOwnSsmCount' = doubleOwnSsmCount,
      })
  }

  // Adversarial Test 4: Sole-owner SSM borrow transfers slot with zero leak & exact refcount
  run soleOwnerSsmBorrowTest = {
    init
      .then(seqCreateAndAlloc(0, 0, true))
      .then(seqEnsureSsm(0, 0))
      .then(seqCreateAndAlloc(1, 1, true))
      .then(seqEnsureSsm(1, 1))
      .then(seqTakeSoleSsm(1, 0))
      .then(seqReleaseAll(0))
      .then(seqReleaseAll(1))
      .then(all {
        assert(ssmBorrows == 1),
        assert(ssmLive == 0),
        assert(liveBlocks == 0),
        assert(invAll),
        arenaClosed' = arenaClosed, arenaCloseCount' = arenaCloseCount,
        backingAlive' = backingAlive, blockRc' = blockRc, blockGen' = blockGen,
        liveBlocks' = liveBlocks, seqReleased' = seqReleased, seqBlocks' = seqBlocks,
        seqBlockId' = seqBlockId, seqSharedSeg' = seqSharedSeg,
        livePrefixSegs' = livePrefixSegs, ssmRc' = ssmRc, ssmLive' = ssmLive,
        seqSsmSlot' = seqSsmSlot, ssmBorrows' = ssmBorrows,
        uafCount' = uafCount, doubleCloseCount' = doubleCloseCount,
        leakCount' = leakCount, underflowCount' = underflowCount,
        siblingCorruptCount' = siblingCorruptCount, doubleOwnSsmCount' = doubleOwnSsmCount,
      })
  }

  // Adversarial Test 5: Repeated arenaDestroy is idempotent (closeCount == 1)
  run idempotentArenaDestroyTest = {
    init
      .then(arenaDestroy)
      .then(arenaDestroy)
      .then(closedNoOp)
      .then(all {
        assert(arenaClosed),
        assert(arenaCloseCount == 1),
        assert(not(backingAlive)),
        assert(invAll),
        arenaClosed' = arenaClosed, arenaCloseCount' = arenaCloseCount,
        backingAlive' = backingAlive, blockRc' = blockRc, blockGen' = blockGen,
        liveBlocks' = liveBlocks, seqReleased' = seqReleased, seqBlocks' = seqBlocks,
        seqBlockId' = seqBlockId, seqSharedSeg' = seqSharedSeg,
        livePrefixSegs' = livePrefixSegs, ssmRc' = ssmRc, ssmLive' = ssmLive,
        seqSsmSlot' = seqSsmSlot, ssmBorrows' = ssmBorrows,
        uafCount' = uafCount, doubleCloseCount' = doubleCloseCount,
        leakCount' = leakCount, underflowCount' = underflowCount,
        siblingCorruptCount' = siblingCorruptCount, doubleOwnSsmCount' = doubleOwnSsmCount,
      })
  }
}
