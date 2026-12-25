// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrency Interleaving Specs for LockFreeArenaAndTierPool (`REQ-DELC-69`).
// Decoupled into two orthogonal modules (`lockfree_arena_spec` and `tier_block_pool_spec`)
// to avoid artificial Cartesian product blowup across disjoint state variables.
//
// Strict Division of Labor:
//   - Lean 4 (`LockFreeArenaAndTierPoolSafety.lean`): UNBOUNDED close fence,
//     tier conservation, ID-guarded ABA immunity, and zero-mutex invariants.
//   - Quint + Apalache BMC (this file): BOUNDED concurrent interleavings of
//     multi-reader arena borrow/close/drain (zero UAF) and concurrent KV pool
//     alloc/reuse/release/set-tier with same-hash reuse.

module lockfree_arena_spec {
  var arenaPresent: bool
  var arenaClosed: bool
  var arenaReaders: int
  var arenaBufAlive: bool
  var uafViolations: int
  var globalMutexAcqs: int

  action init = all {
    arenaPresent' = true,
    arenaClosed' = false,
    arenaReaders' = 0,
    arenaBufAlive' = true,
    uafViolations' = 0,
    globalMutexAcqs' = 0,
  }

  action arenaBorrowEnter: bool = all {
    arenaPresent, not(arenaClosed), arenaReaders < 4,
    arenaReaders' = arenaReaders + 1,
    uafViolations' = if (arenaBufAlive) uafViolations else uafViolations + 1,
    arenaPresent' = arenaPresent, arenaClosed' = arenaClosed,
    arenaBufAlive' = arenaBufAlive, globalMutexAcqs' = globalMutexAcqs,
  }

  action arenaBorrowExit: bool = all {
    arenaReaders > 0,
    uafViolations' = if (arenaBufAlive) uafViolations else uafViolations + 1,
    arenaReaders' = arenaReaders - 1,
    arenaPresent' = arenaPresent, arenaClosed' = arenaClosed,
    arenaBufAlive' = arenaBufAlive, globalMutexAcqs' = globalMutexAcqs,
  }

  action arenaMarkClose: bool = all {
    not(arenaClosed),
    arenaClosed' = true, arenaPresent' = false,
    arenaReaders' = arenaReaders, arenaBufAlive' = arenaBufAlive,
    uafViolations' = uafViolations, globalMutexAcqs' = globalMutexAcqs,
  }

  action arenaDrainRelease: bool = all {
    arenaClosed, arenaBufAlive, arenaReaders == 0,
    arenaBufAlive' = false,
    arenaPresent' = arenaPresent, arenaClosed' = arenaClosed,
    arenaReaders' = arenaReaders, uafViolations' = uafViolations,
    globalMutexAcqs' = globalMutexAcqs,
  }

  action step = any {
    arenaBorrowEnter,
    arenaBorrowExit,
    arenaMarkClose,
    arenaDrainRelease,
  }

  val invAll: bool =
    uafViolations == 0 and
    globalMutexAcqs == 0 and
    arenaReaders >= 0 and
    (not(arenaBufAlive) implies (arenaClosed and arenaReaders == 0)) and
    (arenaClosed implies not(arenaPresent))

  run arenaDrainTest =
    init
      .then(arenaBorrowEnter)
      .then(arenaMarkClose)
      .then(arenaBorrowExit)
      .then(arenaDrainRelease)
      .expect(invAll)
}

module tier_block_pool_spec {
  pure val HBM_CAP: int = 1

  // 2 block slots, 2 hash keys (10 & 20); tier: 0=free, 1=hbm, 2=dram, 3=rdma
  // Finite-domain ABA generation IDs: slot1 toggles 1 <-> 3, slot2 toggles 2 <-> 4
  // (strictly disjoint across slots, flips ID on every reallocation for exact ABA modeling).
  var b1Id: int
  var b1LastId: int
  var b1Ref: int
  var b1Tier: int
  var b1Hash: int
  var b2Id: int
  var b2LastId: int
  var b2Ref: int
  var b2Tier: int
  var b2Hash: int
  var h10Id: int
  var h20Id: int
  var cntLive: int
  var cntHbm: int
  var cntDram: int
  var cntRdma: int
  var poolMutexAcqs: int

  action init = all {
    b1Id' = 0, b1LastId' = 3, b1Ref' = 0, b1Tier' = 0, b1Hash' = 0,
    b2Id' = 0, b2LastId' = 4, b2Ref' = 0, b2Tier' = 0, b2Hash' = 0,
    h10Id' = 0, h20Id' = 0,
    cntLive' = 0, cntHbm' = 0, cntDram' = 0, cntRdma' = 0,
    poolMutexAcqs' = 0,
  }

  action kvAllocSlot1(hk: int): bool = all {
    hk.in(Set(10, 20)),
    b1Ref == 0,
    (if (hk == 10) h10Id == 0 else h20Id == 0),
    val nid = if (b1LastId == 1) 3 else 1
    val tier = if (cntHbm < HBM_CAP) 1 else 2
    all {
      b1Id' = nid, b1LastId' = nid, b1Ref' = 1, b1Tier' = tier, b1Hash' = hk,
      b2Id' = b2Id, b2LastId' = b2LastId, b2Ref' = b2Ref, b2Tier' = b2Tier, b2Hash' = b2Hash,
      h10Id' = if (hk == 10) nid else h10Id,
      h20Id' = if (hk == 20) nid else h20Id,
      cntLive' = cntLive + 1,
      cntHbm' = if (tier == 1) cntHbm + 1 else cntHbm,
      cntDram' = if (tier == 2) cntDram + 1 else cntDram,
      cntRdma' = cntRdma, poolMutexAcqs' = poolMutexAcqs,
    }
  }

  action kvAllocSlot2(hk: int): bool = all {
    hk.in(Set(10, 20)),
    b2Ref == 0,
    (if (hk == 10) h10Id == 0 else h20Id == 0),
    val nid = if (b2LastId == 2) 4 else 2
    val tier = if (cntHbm < HBM_CAP) 1 else 2
    all {
      b1Id' = b1Id, b1LastId' = b1LastId, b1Ref' = b1Ref, b1Tier' = b1Tier, b1Hash' = b1Hash,
      b2Id' = nid, b2LastId' = nid, b2Ref' = 1, b2Tier' = tier, b2Hash' = hk,
      h10Id' = if (hk == 10) nid else h10Id,
      h20Id' = if (hk == 20) nid else h20Id,
      cntLive' = cntLive + 1,
      cntHbm' = if (tier == 1) cntHbm + 1 else cntHbm,
      cntDram' = if (tier == 2) cntDram + 1 else cntDram,
      cntRdma' = cntRdma, poolMutexAcqs' = poolMutexAcqs,
    }
  }

  action kvReuseSlot1: bool = all {
    b1Ref > 0, b1Ref < 3,
    b1Ref' = b1Ref + 1,
    b1Id' = b1Id, b1LastId' = b1LastId, b1Tier' = b1Tier, b1Hash' = b1Hash,
    b2Id' = b2Id, b2LastId' = b2LastId, b2Ref' = b2Ref, b2Tier' = b2Tier, b2Hash' = b2Hash,
    h10Id' = h10Id, h20Id' = h20Id, cntLive' = cntLive, cntHbm' = cntHbm,
    cntDram' = cntDram, cntRdma' = cntRdma, poolMutexAcqs' = poolMutexAcqs,
  }

  action kvReleaseSlot1: bool = all {
    b1Ref > 0,
    val nr = b1Ref - 1
    all {
      b1Ref' = nr,
      b1Id' = if (nr == 0) 0 else b1Id,
      b1LastId' = b1LastId,
      b1Tier' = if (nr == 0) 0 else b1Tier,
      b1Hash' = if (nr == 0) 0 else b1Hash,
      h10Id' = if (nr == 0 and b1Hash == 10 and h10Id == b1Id) 0 else h10Id,
      h20Id' = if (nr == 0 and b1Hash == 20 and h20Id == b1Id) 0 else h20Id,
      cntLive' = if (nr == 0) cntLive - 1 else cntLive,
      cntHbm' = if (nr == 0 and b1Tier == 1) cntHbm - 1 else cntHbm,
      cntDram' = if (nr == 0 and b1Tier == 2) cntDram - 1 else cntDram,
      cntRdma' = if (nr == 0 and b1Tier == 3) cntRdma - 1 else cntRdma,
      b2Id' = b2Id, b2LastId' = b2LastId, b2Ref' = b2Ref, b2Tier' = b2Tier, b2Hash' = b2Hash,
      poolMutexAcqs' = poolMutexAcqs,
    }
  }

  action kvReleaseSlot2: bool = all {
    b2Ref > 0,
    val nr = b2Ref - 1
    all {
      b2Ref' = nr,
      b2Id' = if (nr == 0) 0 else b2Id,
      b2LastId' = b2LastId,
      b2Tier' = if (nr == 0) 0 else b2Tier,
      b2Hash' = if (nr == 0) 0 else b2Hash,
      h10Id' = if (nr == 0 and b2Hash == 10 and h10Id == b2Id) 0 else h10Id,
      h20Id' = if (nr == 0 and b2Hash == 20 and h20Id == b2Id) 0 else h20Id,
      cntLive' = if (nr == 0) cntLive - 1 else cntLive,
      cntHbm' = if (nr == 0 and b2Tier == 1) cntHbm - 1 else cntHbm,
      cntDram' = if (nr == 0 and b2Tier == 2) cntDram - 1 else cntDram,
      cntRdma' = if (nr == 0 and b2Tier == 3) cntRdma - 1 else cntRdma,
      b1Id' = b1Id, b1LastId' = b1LastId, b1Ref' = b1Ref, b1Tier' = b1Tier, b1Hash' = b1Hash,
      poolMutexAcqs' = poolMutexAcqs,
    }
  }

  action kvSetTierSlot1(nt: int): bool = all {
    nt.in(Set(1, 2, 3)),
    b1Ref > 0,
    b1Tier != nt,
    (nt != 1 or cntHbm < HBM_CAP),
    b1Tier' = nt,
    cntHbm' = cntHbm + (if (nt == 1) 1 else 0) - (if (b1Tier == 1) 1 else 0),
    cntDram' = cntDram + (if (nt == 2) 1 else 0) - (if (b1Tier == 2) 1 else 0),
    cntRdma' = cntRdma + (if (nt == 3) 1 else 0) - (if (b1Tier == 3) 1 else 0),
    b1Id' = b1Id, b1LastId' = b1LastId, b1Ref' = b1Ref, b1Hash' = b1Hash,
    b2Id' = b2Id, b2LastId' = b2LastId, b2Ref' = b2Ref, b2Tier' = b2Tier, b2Hash' = b2Hash,
    h10Id' = h10Id, h20Id' = h20Id, cntLive' = cntLive, poolMutexAcqs' = poolMutexAcqs,
  }

  action step = any {
    nondet hk = Set(10, 20).oneOf()
    any { kvAllocSlot1(hk), kvAllocSlot2(hk) },
    kvReuseSlot1,
    kvReleaseSlot1,
    kvReleaseSlot2,
    nondet nt = Set(1, 2, 3).oneOf()
    kvSetTierSlot1(nt),
  }

  val invAll: bool =
    cntLive == cntHbm + cntDram + cntRdma and
    cntHbm >= 0 and cntDram >= 0 and cntRdma >= 0 and
    cntHbm <= HBM_CAP and
    poolMutexAcqs == 0 and
    (h10Id == 0 or (b1Ref > 0 and b1Id == h10Id and b1Hash == 10) or (b2Ref > 0 and b2Id == h10Id and b2Hash == 10)) and
    (h20Id == 0 or (b1Ref > 0 and b1Id == h20Id and b1Hash == 20) or (b2Ref > 0 and b2Id == h20Id and b2Hash == 20))

  run tierPoolTest =
    init
      .then(kvAllocSlot1(10))
      .then(kvReuseSlot1)
      .then(kvAllocSlot2(20))
      .then(kvSetTierSlot1(2))
      .then(kvReleaseSlot1)
      .then(kvReleaseSlot1)
      .expect(invAll)
}
