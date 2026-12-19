// Active Epistemic DRAM Fabric — Bounded Concurrent Protocol Interleavings
// (`dev/proofs/quint/active_dram_fabric_spec.qnt`, `REQ-DELC-38`, `RT-108..RT-110`).
//
// Strict Non-Overlapping Division of Labor:
//   - Lean 4 (`ActiveDramFabricSafety.lean`) owns ALL unbounded algebraic & inductive proofs.
//   - Quint + Apalache BMC (THIS FILE) models ONLY bounded concurrent interleavings:
//     (1) 2-bank Ping-Pong Direct-NVMe -> DRAM producer/consumer races + duplicate/unwind
//         lease release (`RT-108`);
//     (2) Concurrent DRAM CoW fork / release / deferred reclaim under active sparse readers
//         (`RT-110`);
//     (3) Concurrent in-place compaction (`codecEpoch` bump) racing with sparse landmark
//         verification (`RT-109`);
//     (4) Fail-closed close/drain lifecycle.
module active_dram_fabric_spec {
  // 2-bank Ping-Pong Streamer state: 0=empty, 1=staging, 2=ready, 3=error
  var bankState: int -> int
  var bankGen: int -> int
  var bankReaders: int -> int

  // Bounded 2 consumer leases (id 0, 1): leaseBank in {-1, 0, 1}, leaseReleased in {true, false}
  var leaseBank: int -> int
  var leaseActive: int -> bool

  // Shared DRAM CoW slab state (id 0):
  var slabLive: bool
  var slabGen: int
  var slabCodecEpoch: int
  var cowRefs: int
  var slabReaders: int
  var pendingReclaim: bool

  // Concurrent sparse lookup snapshot holding expected (gen, epoch)
  var cachedGen: int
  var cachedEpoch: int
  var staleRejects: int
  var closed: bool

  action init = all {
    bankState' = Map(0 -> 0, 1 -> 0),
    bankGen' = Map(0 -> 0, 1 -> 0),
    bankReaders' = Map(0 -> 0, 1 -> 0),
    leaseBank' = Map(0 -> -1, 1 -> -1),
    leaseActive' = Map(0 -> false, 1 -> false),
    slabLive' = true,
    slabGen' = 1,
    slabCodecEpoch' = 0,
    cowRefs' = 1,
    slabReaders' = 0,
    pendingReclaim' = false,
    cachedGen' = 1,
    cachedEpoch' = 0,
    staleRejects' = 0,
    closed' = false,
  }

  // Producer begins staging bank b (0 or 1): FORBIDDEN if closed, already staging, or readers > 0!
  action producerBeginStage(b: int): bool = all {
    not(closed),
    bankState.get(b) != 1,
    bankReaders.get(b) == 0,
    bankState' = bankState.set(b, 1),
    bankGen' = bankGen.set(b, bankGen.get(b) + 1),
    bankReaders' = bankReaders,
    leaseBank' = leaseBank, leaseActive' = leaseActive,
    slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
    cowRefs' = cowRefs, slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
    cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
    closed' = closed,
  }

  // Producer commits staging bank b -> ready (2)
  action producerCommitStage(b: int): bool = all {
    bankState.get(b) == 1,
    bankReaders.get(b) == 0,
    bankState' = bankState.set(b, 2),
    bankGen' = bankGen, bankReaders' = bankReaders,
    leaseBank' = leaseBank, leaseActive' = leaseActive,
    slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
    cowRefs' = cowRefs, slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
    cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
    closed' = closed,
  }

  // Producer aborts staging bank b -> error (3)
  action producerAbortStage(b: int): bool = all {
    bankState.get(b) == 1,
    bankState' = bankState.set(b, 3),
    bankGen' = bankGen, bankReaders' = bankReaders,
    leaseBank' = leaseBank, leaseActive' = leaseActive,
    slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
    cowRefs' = cowRefs, slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
    cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
    closed' = closed,
  }

  // Consumer lid borrows ready bank b
  action consumerBorrowBank(lid: int, b: int): bool = all {
    not(closed),
    not(leaseActive.get(lid)),
    bankState.get(b) == 2,
    leaseBank' = leaseBank.set(lid, b),
    leaseActive' = leaseActive.set(lid, true),
    bankReaders' = bankReaders.set(b, bankReaders.get(b) + 1),
    bankState' = bankState, bankGen' = bankGen,
    slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
    cowRefs' = cowRefs, slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
    cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
    closed' = closed,
  }

  // Exact-once consumer release (normal or unwind) — duplicate release on inactive lease is a safe no-op!
  action consumerReleaseBank(lid: int): bool =
    if (leaseActive.get(lid)) {
      val b = leaseBank.get(lid)
      all {
        leaseActive' = leaseActive.set(lid, false),
        leaseBank' = leaseBank.set(lid, -1),
        bankReaders' = bankReaders.set(b, bankReaders.get(b) - 1),
        bankState' = bankState, bankGen' = bankGen,
        slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
        cowRefs' = cowRefs, slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
        cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
        closed' = closed,
      }
    } else {
      // Idempotent duplicate release: zero underflow!
      all {
        leaseActive' = leaseActive, leaseBank' = leaseBank, bankReaders' = bankReaders,
        bankState' = bankState, bankGen' = bankGen,
        slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
        cowRefs' = cowRefs, slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
        cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
        closed' = closed,
      }
    }

  // Concurrent CoW fork on live non-pending slab (bounded to 3)
  action cowForkSlab = all {
    not(closed),
    slabLive,
    not(pendingReclaim),
    cowRefs > 0,
    cowRefs < 3,
    cowRefs' = cowRefs + 1,
    bankState' = bankState, bankGen' = bankGen, bankReaders' = bankReaders,
    leaseBank' = leaseBank, leaseActive' = leaseActive,
    slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
    slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
    cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
    closed' = closed,
  }

  // Concurrent sparse reader begins borrow on live CoW slab (verifies landmark (gen, epoch)!)
  action sparseReaderBegin = all {
    not(closed),
    slabLive,
    not(pendingReclaim),
    cowRefs > 0,
    slabReaders < 2,
    if (cachedGen == slabGen and cachedEpoch == slabCodecEpoch) all {
      slabReaders' = slabReaders + 1,
      staleRejects' = staleRejects,
    } else all {
      // RT-109: Fail-closed stale landmark rejection!
      slabReaders' = slabReaders,
      staleRejects' = staleRejects + 1,
    },
    bankState' = bankState, bankGen' = bankGen, bankReaders' = bankReaders,
    leaseBank' = leaseBank, leaseActive' = leaseActive,
    slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
    cowRefs' = cowRefs, pendingReclaim' = pendingReclaim,
    cachedGen' = cachedGen, cachedEpoch' = cachedEpoch,
    closed' = closed,
  }

  // Concurrent sparse reader finishes borrow (executes deferred CoW reclaim if cowRefs == 0 and last reader!)
  action sparseReaderEnd = all {
    slabReaders > 0,
    val nxtReaders = slabReaders - 1
    all {
      slabReaders' = nxtReaders,
      slabLive' = if (pendingReclaim and cowRefs == 0 and nxtReaders == 0) false else slabLive,
      pendingReclaim' = if (pendingReclaim and cowRefs == 0 and nxtReaders == 0) false else pendingReclaim,
      bankState' = bankState, bankGen' = bankGen, bankReaders' = bankReaders,
      leaseBank' = leaseBank, leaseActive' = leaseActive,
      slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch, cowRefs' = cowRefs,
      cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
      closed' = closed,
    }
  }

  // Concurrent CoW release: NEVER frees slab while slabReaders > 0 (defers reclaim!)
  action cowReleaseSlab = all {
    slabLive,
    cowRefs > 0,
    val nxtRefs = cowRefs - 1
    all {
      cowRefs' = nxtRefs,
      if (nxtRefs > 0) all {
        slabLive' = slabLive,
        pendingReclaim' = pendingReclaim,
      } else if (slabReaders > 0) all {
        slabLive' = true,
        pendingReclaim' = true,
      } else all {
        slabLive' = false,
        pendingReclaim' = false,
      },
      bankState' = bankState, bankGen' = bankGen, bankReaders' = bankReaders,
      leaseBank' = leaseBank, leaseActive' = leaseActive,
      slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch, slabReaders' = slabReaders,
      cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
      closed' = closed,
    }
  }

  // Concurrent in-place sub-bit DRAM compaction bumps codecEpoch (invalidating stale landmarks)
  action compactSlabInPlace = all {
    not(closed),
    slabLive,
    not(pendingReclaim),
    slabCodecEpoch < 2,
    slabCodecEpoch' = slabCodecEpoch + 1,
    bankState' = bankState, bankGen' = bankGen, bankReaders' = bankReaders,
    leaseBank' = leaseBank, leaseActive' = leaseActive,
    slabLive' = slabLive, slabGen' = slabGen, cowRefs' = cowRefs,
    slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
    cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
    closed' = closed,
  }

  // Re-register reclaimed slab with incremented monotonic slabGen (ABA-immune!)
  action reregisterSlab = all {
    not(closed),
    not(slabLive),
    slabReaders == 0,
    slabGen < 4,
    slabLive' = true,
    slabGen' = slabGen + 1,
    slabCodecEpoch' = 0,
    cowRefs' = 1,
    pendingReclaim' = false,
    bankState' = bankState, bankGen' = bankGen, bankReaders' = bankReaders,
    leaseBank' = leaseBank, leaseActive' = leaseActive,
    slabReaders' = slabReaders, cachedGen' = cachedGen, cachedEpoch' = cachedEpoch,
    staleRejects' = staleRejects, closed' = closed,
  }

  // Refresh landmark snapshot to current live slab (gen, epoch)
  action refreshLandmark = all {
    slabLive,
    not(pendingReclaim),
    cachedGen' = slabGen,
    cachedEpoch' = slabCodecEpoch,
    bankState' = bankState, bankGen' = bankGen, bankReaders' = bankReaders,
    leaseBank' = leaseBank, leaseActive' = leaseActive,
    slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
    cowRefs' = cowRefs, slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
    staleRejects' = staleRejects, closed' = closed,
  }

  action closeFabric = all {
    closed' = true,
    bankState' = bankState, bankGen' = bankGen, bankReaders' = bankReaders,
    leaseBank' = leaseBank, leaseActive' = leaseActive,
    slabLive' = slabLive, slabGen' = slabGen, slabCodecEpoch' = slabCodecEpoch,
    cowRefs' = cowRefs, slabReaders' = slabReaders, pendingReclaim' = pendingReclaim,
    cachedGen' = cachedGen, cachedEpoch' = cachedEpoch, staleRejects' = staleRejects,
  }

  action step = any {
    nondet b = oneOf(Set(0, 1))
    any {
      producerBeginStage(b),
      producerCommitStage(b),
      producerAbortStage(b),
      nondet lid = oneOf(Set(0, 1))
      consumerBorrowBank(lid, b),
    },
    nondet lid = oneOf(Set(0, 1))
    consumerReleaseBank(lid),
    cowForkSlab,
    sparseReaderBegin,
    sparseReaderEnd,
    cowReleaseSlab,
    compactSlabInPlace,
    reregisterSlab,
    refreshLandmark,
    closeFabric,
  }

  // === Concurrent Protocol Safety Invariants ===

  // RT-108a: Producer NEVER stages a bank while any reader holds a borrow on it!
  val invPingPongPhaseDisjoint =
    (bankState.get(0) == 1 implies bankReaders.get(0) == 0) and
    (bankState.get(1) == 1 implies bankReaders.get(1) == 0)

  // RT-108b: Readers ONLY exist on ready banks, and reader count matches exact active leases!
  val invExactLeaseConservation =
    bankReaders.get(0) == (if (leaseActive.get(0) and leaseBank.get(0) == 0) 1 else 0) +
                          (if (leaseActive.get(1) and leaseBank.get(1) == 0) 1 else 0) and
    bankReaders.get(1) == (if (leaseActive.get(0) and leaseBank.get(0) == 1) 1 else 0) +
                          (if (leaseActive.get(1) and leaseBank.get(1) == 1) 1 else 0) and
    (bankReaders.get(0) > 0 implies bankState.get(0) == 2) and
    (bankReaders.get(1) > 0 implies bankState.get(1) == 2)

  // RT-110: Active sparse readers NEVER observe a freed DRAM CoW slab (zero UAF)!
  val invNoCowUseAfterFree =
    (slabReaders > 0 implies slabLive) and
    slabReaders >= 0 and cowRefs >= 0

  // RT-109: Pending reclaim only exists when cowRefs == 0 and readers > 0 while slab stays live
  val invDeferredReclaimSound =
    pendingReclaim implies (slabLive and cowRefs == 0 and slabReaders > 0)

  val invAll =
    invPingPongPhaseDisjoint and
    invExactLeaseConservation and
    invNoCowUseAfterFree and
    invDeferredReclaimSound

  // Deterministic smoke runs
  run pingPongAndDuplicateReleaseTest =
    init
      .then(producerBeginStage(0))
      .then(producerCommitStage(0))
      .then(consumerBorrowBank(0, 0))
      .expect(bankReaders.get(0) == 1 and invAll)
      .then(consumerReleaseBank(0))
      .then(consumerReleaseBank(0)) // duplicate release no-op!
      .expect(bankReaders.get(0) == 0 and invAll)
      .then(producerBeginStage(0))
      .expect(bankState.get(0) == 1 and bankGen.get(0) == 2 and invAll)

  run deferredCowReclaimAndAbaTest =
    init
      .then(sparseReaderBegin)
      .expect(slabReaders == 1 and invAll)
      .then(cowReleaseSlab)
      .expect(slabLive and pendingReclaim and cowRefs == 0 and invAll)
      .then(sparseReaderEnd)
      .expect(not(slabLive) and not(pendingReclaim) and invAll)
      .then(reregisterSlab)
      .expect(slabLive and slabGen == 2 and invAll)
      .then(sparseReaderBegin) // cachedGen=1 != slabGen=2 -> stale reject!
      .expect(staleRejects == 1 and slabReaders == 0 and invAll)
}
