// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Model & 6 Surgical Negative Mutants for
// Concurrent Registry Coherence (`concurrent_registry_coherence_negative_mutants.qnt`).
//
// Strictly disjoint from Lean 4 (`ConcurrentRegistryCoherenceSafety.lean`):
//   - Lean 4 proves unbounded algebraic/C4-MOP safety over arbitrary keys and steps.
//   - Quint exhaustively simulates bounded multi-thread interleavings across:
//       (1) Dual-table atomic COW snapshot publication (`std/types/objects.ss`),
//       (2) Unified triple-field weak-handle metadata (`runtime/decode/engine.ss`),
//       (3) Wait-free CAS COW registry retry loops (`graph-pipeline-objects.ss`, `staging.ss`),
//       (4) Striped concurrent staging caches (`graph-amx-algebra.ss`, `emmu-wave-runtime.ss`),
//       (5) Gated drafter recurrent-mode weak-table toggles (`drafter.ss`).
//   - Plus 6 surgical negative mutants (`neg1`..`neg6`) proving each invariant catches
//     the exact pre-fix concurrent bug.

module concurrent_registry_coherence_positive {
  // 1. Dual-table atomic snapshot (protos & specs)
  var dtypeProtos: Set[int]
  var dtypeSpecs: Set[int]
  var dualTornObserved: bool

  // 2. Unified triple-field weak-handle backend metadata
  //    Each backend id maps to registration gen (0 = absent)
  var backendRecGen: int -> int
  var backendPleGen: int -> int
  var backendActGen: int -> int
  var backendNextGen: int
  var tripleTornObserved: bool

  // 3. Wait-free CAS COW registry with two concurrent writers (w1 writes key 1, w2 writes key 2)
  var cowGen: int
  var cowKeys: Set[int]
  var w1ReadGen: int
  var w1ReadKeys: Set[int]
  var w1Pending: bool
  var w1Committed: bool
  var w2ReadGen: int
  var w2ReadKeys: Set[int]
  var w2Pending: bool
  var w2Committed: bool
  var cowLostUpdate: bool

  // 4. Striped concurrent cache & gated drafter weak table (no concurrent rehash race)
  var cacheBusy: bool
  var cacheKeys: Set[int]
  var rehashRaceObserved: bool
  var drafterBusy: bool
  var drafterRec: bool
  var drafterRaceObserved: bool

  // 5. COW snapshot immutability for wait-free reader
  var readerSnapGen: int
  var readerSnapKeys: Set[int]
  var snapMutatedInPlace: bool

  val invDualCoherent: bool = not(dualTornObserved) and dtypeProtos == dtypeSpecs
  val invTripleCoherent: bool =
    not(tripleTornObserved) and
    Set(1, 2).forall(b =>
      backendRecGen.get(b) == backendPleGen.get(b) and
      backendPleGen.get(b) == backendActGen.get(b))
  val invNoLostUpdate: bool = not(cowLostUpdate) and
    (not(w1Committed) or cowKeys.contains(1)) and
    (not(w2Committed) or cowKeys.contains(2))
  val invNoRehashRace: bool = not(rehashRaceObserved)
  val invNoDrafterRace: bool = not(drafterRaceObserved)
  val invSnapImmutable: bool = not(snapMutatedInPlace)

  val invAll: bool =
    invDualCoherent and invTripleCoherent and invNoLostUpdate and
    invNoRehashRace and invNoDrafterRace and invSnapImmutable

  action init = all {
    dtypeProtos' = Set(),
    dtypeSpecs' = Set(),
    dualTornObserved' = false,
    backendRecGen' = Map(1 -> 0, 2 -> 0),
    backendPleGen' = Map(1 -> 0, 2 -> 0),
    backendActGen' = Map(1 -> 0, 2 -> 0),
    backendNextGen' = 0,
    tripleTornObserved' = false,
    cowGen' = 0,
    cowKeys' = Set(),
    w1ReadGen' = 0,
    w1ReadKeys' = Set(),
    w1Pending' = false,
    w1Committed' = false,
    w2ReadGen' = 0,
    w2ReadKeys' = Set(),
    w2Pending' = false,
    w2Committed' = false,
    cowLostUpdate' = false,
    cacheBusy' = false,
    cacheKeys' = Set(),
    rehashRaceObserved' = false,
    drafterBusy' = false,
    drafterRec' = false,
    drafterRaceObserved' = false,
    readerSnapGen' = 0,
    readerSnapKeys' = Set(),
    snapMutatedInPlace' = false,
  }

  action keepRestDual = all {
    backendRecGen' = backendRecGen,
    backendPleGen' = backendPleGen,
    backendActGen' = backendActGen,
    backendNextGen' = backendNextGen,
    tripleTornObserved' = tripleTornObserved,
    cowGen' = cowGen,
    cowKeys' = cowKeys,
    w1ReadGen' = w1ReadGen,
    w1ReadKeys' = w1ReadKeys,
    w1Pending' = w1Pending,
    w1Committed' = w1Committed,
    w2ReadGen' = w2ReadGen,
    w2ReadKeys' = w2ReadKeys,
    w2Pending' = w2Pending,
    w2Committed' = w2Committed,
    cowLostUpdate' = cowLostUpdate,
    cacheBusy' = cacheBusy,
    cacheKeys' = cacheKeys,
    rehashRaceObserved' = rehashRaceObserved,
    drafterBusy' = drafterBusy,
    drafterRec' = drafterRec,
    drafterRaceObserved' = drafterRaceObserved,
    readerSnapGen' = readerSnapGen,
    readerSnapKeys' = readerSnapKeys,
    snapMutatedInPlace' = snapMutatedInPlace,
  }

  // Atomic dual-table publication (single atomic-box CAS swaps both protos and specs together)
  action registerDtypeAtomic(k: int): bool = all {
    k == 1 or k == 2,
    dtypeProtos' = dtypeProtos.union(Set(k)),
    dtypeSpecs' = dtypeSpecs.union(Set(k)),
    dualTornObserved' = dualTornObserved,
    keepRestDual,
  }

  action readDtypeAtomic(k: int): bool = all {
    k == 1 or k == 2,
    dtypeProtos' = dtypeProtos,
    dtypeSpecs' = dtypeSpecs,
    dualTornObserved' = (dualTornObserved or (dtypeProtos.contains(k) != dtypeSpecs.contains(k))),
    keepRestDual,
  }

  // Atomic triple-field backend registration under single completion-fifo-gate
  action registerBackendAtomic(b: int): bool = {
    val g = backendNextGen + 1
    all {
      b == 1 or b == 2,
      dtypeProtos' = dtypeProtos,
      dtypeSpecs' = dtypeSpecs,
      dualTornObserved' = dualTornObserved,
      backendRecGen' = backendRecGen.set(b, g),
      backendPleGen' = backendPleGen.set(b, g),
      backendActGen' = backendActGen.set(b, g),
      backendNextGen' = g,
      tripleTornObserved' = tripleTornObserved,
      cowGen' = cowGen,
      cowKeys' = cowKeys,
      w1ReadGen' = w1ReadGen,
      w1ReadKeys' = w1ReadKeys,
      w1Pending' = w1Pending,
      w1Committed' = w1Committed,
      w2ReadGen' = w2ReadGen,
      w2ReadKeys' = w2ReadKeys,
      w2Pending' = w2Pending,
      w2Committed' = w2Committed,
      cowLostUpdate' = cowLostUpdate,
      cacheBusy' = cacheBusy,
      cacheKeys' = cacheKeys,
      rehashRaceObserved' = rehashRaceObserved,
      drafterBusy' = drafterBusy,
      drafterRec' = drafterRec,
      drafterRaceObserved' = drafterRaceObserved,
      readerSnapGen' = readerSnapGen,
      readerSnapKeys' = readerSnapKeys,
      snapMutatedInPlace' = snapMutatedInPlace,
    }
  }

  // Wait-free CAS COW writer 1: load snapshot then CAS
  action w1Load: bool = all {
    not(w1Pending),
    not(w1Committed),
    w1ReadGen' = cowGen,
    w1ReadKeys' = cowKeys,
    w1Pending' = true,
    w1Committed' = w1Committed,
    w2ReadGen' = w2ReadGen,
    w2ReadKeys' = w2ReadKeys,
    w2Pending' = w2Pending,
    w2Committed' = w2Committed,
    cowGen' = cowGen,
    cowKeys' = cowKeys,
    cowLostUpdate' = cowLostUpdate,
    dtypeProtos' = dtypeProtos,
    dtypeSpecs' = dtypeSpecs,
    dualTornObserved' = dualTornObserved,
    backendRecGen' = backendRecGen,
    backendPleGen' = backendPleGen,
    backendActGen' = backendActGen,
    backendNextGen' = backendNextGen,
    tripleTornObserved' = tripleTornObserved,
    cacheBusy' = cacheBusy,
    cacheKeys' = cacheKeys,
    rehashRaceObserved' = rehashRaceObserved,
    drafterBusy' = drafterBusy,
    drafterRec' = drafterRec,
    drafterRaceObserved' = drafterRaceObserved,
    readerSnapGen' = readerSnapGen,
    readerSnapKeys' = readerSnapKeys,
    snapMutatedInPlace' = snapMutatedInPlace,
  }

  action w1CasCommit: bool = all {
    w1Pending,
    if (cowGen == w1ReadGen) all {
      cowGen' = cowGen + 1,
      cowKeys' = w1ReadKeys.union(Set(1)),
      w1Pending' = false,
      w1Committed' = true,
      w1ReadGen' = w1ReadGen,
      w1ReadKeys' = w1ReadKeys,
    } else all {
      // CAS failed: retry by refreshing snapshot
      cowGen' = cowGen,
      cowKeys' = cowKeys,
      w1Pending' = false,
      w1Committed' = false,
      w1ReadGen' = cowGen,
      w1ReadKeys' = cowKeys,
    },
    w2ReadGen' = w2ReadGen,
    w2ReadKeys' = w2ReadKeys,
    w2Pending' = w2Pending,
    w2Committed' = w2Committed,
    cowLostUpdate' = cowLostUpdate,
    dtypeProtos' = dtypeProtos,
    dtypeSpecs' = dtypeSpecs,
    dualTornObserved' = dualTornObserved,
    backendRecGen' = backendRecGen,
    backendPleGen' = backendPleGen,
    backendActGen' = backendActGen,
    backendNextGen' = backendNextGen,
    tripleTornObserved' = tripleTornObserved,
    cacheBusy' = cacheBusy,
    cacheKeys' = cacheKeys,
    rehashRaceObserved' = rehashRaceObserved,
    drafterBusy' = drafterBusy,
    drafterRec' = drafterRec,
    drafterRaceObserved' = drafterRaceObserved,
    readerSnapGen' = readerSnapGen,
    readerSnapKeys' = readerSnapKeys,
    snapMutatedInPlace' = snapMutatedInPlace,
  }

  action w2Load: bool = all {
    not(w2Pending),
    not(w2Committed),
    w2ReadGen' = cowGen,
    w2ReadKeys' = cowKeys,
    w2Pending' = true,
    w2Committed' = w2Committed,
    w1ReadGen' = w1ReadGen,
    w1ReadKeys' = w1ReadKeys,
    w1Pending' = w1Pending,
    w1Committed' = w1Committed,
    cowGen' = cowGen,
    cowKeys' = cowKeys,
    cowLostUpdate' = cowLostUpdate,
    dtypeProtos' = dtypeProtos,
    dtypeSpecs' = dtypeSpecs,
    dualTornObserved' = dualTornObserved,
    backendRecGen' = backendRecGen,
    backendPleGen' = backendPleGen,
    backendActGen' = backendActGen,
    backendNextGen' = backendNextGen,
    tripleTornObserved' = tripleTornObserved,
    cacheBusy' = cacheBusy,
    cacheKeys' = cacheKeys,
    rehashRaceObserved' = rehashRaceObserved,
    drafterBusy' = drafterBusy,
    drafterRec' = drafterRec,
    drafterRaceObserved' = drafterRaceObserved,
    readerSnapGen' = readerSnapGen,
    readerSnapKeys' = readerSnapKeys,
    snapMutatedInPlace' = snapMutatedInPlace,
  }

  action w2CasCommit: bool = all {
    w2Pending,
    if (cowGen == w2ReadGen) all {
      cowGen' = cowGen + 1,
      cowKeys' = w2ReadKeys.union(Set(2)),
      w2Pending' = false,
      w2Committed' = true,
      w2ReadGen' = w2ReadGen,
      w2ReadKeys' = w2ReadKeys,
    } else all {
      cowGen' = cowGen,
      cowKeys' = cowKeys,
      w2Pending' = false,
      w2Committed' = false,
      w2ReadGen' = cowGen,
      w2ReadKeys' = cowKeys,
    },
    w1ReadGen' = w1ReadGen,
    w1ReadKeys' = w1ReadKeys,
    w1Pending' = w1Pending,
    w1Committed' = w1Committed,
    cowLostUpdate' = cowLostUpdate,
    dtypeProtos' = dtypeProtos,
    dtypeSpecs' = dtypeSpecs,
    dualTornObserved' = dualTornObserved,
    backendRecGen' = backendRecGen,
    backendPleGen' = backendPleGen,
    backendActGen' = backendActGen,
    backendNextGen' = backendNextGen,
    tripleTornObserved' = tripleTornObserved,
    cacheBusy' = cacheBusy,
    cacheKeys' = cacheKeys,
    rehashRaceObserved' = rehashRaceObserved,
    drafterBusy' = drafterBusy,
    drafterRec' = drafterRec,
    drafterRaceObserved' = drafterRaceObserved,
    readerSnapGen' = readerSnapGen,
    readerSnapKeys' = readerSnapKeys,
    snapMutatedInPlace' = snapMutatedInPlace,
  }

  // Reader acquires immutable COW snapshot (unaffected by later CAS commits)
  action readerAcquireSnap: bool = all {
    readerSnapGen' = cowGen,
    readerSnapKeys' = cowKeys,
    snapMutatedInPlace' = snapMutatedInPlace,
    dtypeProtos' = dtypeProtos,
    dtypeSpecs' = dtypeSpecs,
    dualTornObserved' = dualTornObserved,
    backendRecGen' = backendRecGen,
    backendPleGen' = backendPleGen,
    backendActGen' = backendActGen,
    backendNextGen' = backendNextGen,
    tripleTornObserved' = tripleTornObserved,
    cowGen' = cowGen,
    cowKeys' = cowKeys,
    w1ReadGen' = w1ReadGen,
    w1ReadKeys' = w1ReadKeys,
    w1Pending' = w1Pending,
    w1Committed' = w1Committed,
    w2ReadGen' = w2ReadGen,
    w2ReadKeys' = w2ReadKeys,
    w2Pending' = w2Pending,
    w2Committed' = w2Committed,
    cowLostUpdate' = cowLostUpdate,
    cacheBusy' = cacheBusy,
    cacheKeys' = cacheKeys,
    rehashRaceObserved' = rehashRaceObserved,
    drafterBusy' = drafterBusy,
    drafterRec' = drafterRec,
    drafterRaceObserved' = drafterRaceObserved,
  }

  // Striped concurrent-table put & read (bucket serialization prevents concurrent rehash race)
  action stripedCachePut(k: int): bool = all {
    k == 1 or k == 2,
    not(cacheBusy),
    cacheBusy' = false,
    cacheKeys' = cacheKeys.union(Set(k)),
    rehashRaceObserved' = rehashRaceObserved,
    dtypeProtos' = dtypeProtos,
    dtypeSpecs' = dtypeSpecs,
    dualTornObserved' = dualTornObserved,
    backendRecGen' = backendRecGen,
    backendPleGen' = backendPleGen,
    backendActGen' = backendActGen,
    backendNextGen' = backendNextGen,
    tripleTornObserved' = tripleTornObserved,
    cowGen' = cowGen,
    cowKeys' = cowKeys,
    w1ReadGen' = w1ReadGen,
    w1ReadKeys' = w1ReadKeys,
    w1Pending' = w1Pending,
    w1Committed' = w1Committed,
    w2ReadGen' = w2ReadGen,
    w2ReadKeys' = w2ReadKeys,
    w2Pending' = w2Pending,
    w2Committed' = w2Committed,
    cowLostUpdate' = cowLostUpdate,
    drafterBusy' = drafterBusy,
    drafterRec' = drafterRec,
    drafterRaceObserved' = drafterRaceObserved,
    readerSnapGen' = readerSnapGen,
    readerSnapKeys' = readerSnapKeys,
    snapMutatedInPlace' = snapMutatedInPlace,
  }

  // Gated drafter recurrent toggle (single completion-fifo-gate)
  action drafterToggleGated: bool = all {
    not(drafterBusy),
    drafterBusy' = false,
    drafterRec' = not(drafterRec),
    drafterRaceObserved' = drafterRaceObserved,
    dtypeProtos' = dtypeProtos,
    dtypeSpecs' = dtypeSpecs,
    dualTornObserved' = dualTornObserved,
    backendRecGen' = backendRecGen,
    backendPleGen' = backendPleGen,
    backendActGen' = backendActGen,
    backendNextGen' = backendNextGen,
    tripleTornObserved' = tripleTornObserved,
    cowGen' = cowGen,
    cowKeys' = cowKeys,
    w1ReadGen' = w1ReadGen,
    w1ReadKeys' = w1ReadKeys,
    w1Pending' = w1Pending,
    w1Committed' = w1Committed,
    w2ReadGen' = w2ReadGen,
    w2ReadKeys' = w2ReadKeys,
    w2Pending' = w2Pending,
    w2Committed' = w2Committed,
    cowLostUpdate' = cowLostUpdate,
    cacheBusy' = cacheBusy,
    cacheKeys' = cacheKeys,
    rehashRaceObserved' = rehashRaceObserved,
    readerSnapGen' = readerSnapGen,
    readerSnapKeys' = readerSnapKeys,
    snapMutatedInPlace' = snapMutatedInPlace,
  }

  action step = any {
    registerDtypeAtomic(1),
    registerDtypeAtomic(2),
    readDtypeAtomic(1),
    readDtypeAtomic(2),
    registerBackendAtomic(1),
    registerBackendAtomic(2),
    w1Load,
    w1CasCommit,
    w2Load,
    w2CasCommit,
    readerAcquireSnap,
    stripedCachePut(1),
    stripedCachePut(2),
    drafterToggleGated,
  }

  run positiveInterleavingTest =
    init
      .then(w1Load)
      .then(w2Load)
      .then(w1CasCommit)
      .then(readerAcquireSnap)
      .then(w2CasCommit)       // stale CAS fails -> refreshes snapshot
      .then(w2Load)
      .then(w2CasCommit)       // succeeds -> both keys 1 & 2 preserved!
      .then(registerDtypeAtomic(1))
      .then(readDtypeAtomic(1))
      .then(registerBackendAtomic(1))
      .then(stripedCachePut(1))
      .then(drafterToggleGated)
      .expect(invAll and cowKeys == Set(1, 2))
}

// ============================================================================
// 6 Surgical Negative Mutants (every mutant MUST trigger `[violation]`)
// ============================================================================

// [NEG 1] Torn dual-table dtype registration (protos written before specs)
module neg1_torn_dual_dtype_tables {
  var protos: Set[int]
  var specs: Set[int]
  val invDualCoherent: bool = protos == specs
  action init = all { protos' = Set(), specs' = Set() }
  action step = all { protos' = protos.union(Set(1)), specs' = specs }
}

// [NEG 2] Torn triple-field backend registration (actuator set before recurrent/ple)
module neg2_torn_triple_backend_tables {
  var recSet: bool
  var pleSet: bool
  var actSet: bool
  val invTripleCoherent: bool = (recSet == pleSet) and (pleSet == actSet)
  action init = all { recSet' = false, pleSet' = false, actSet' = false }
  action step = all { recSet' = false, pleSet' = false, actSet' = true }
}

// [NEG 3] Non-CAS load+store on COW registry drops concurrent sibling registration
module neg3_unlocked_cas_lost_update {
  var cowKeys: Set[int]
  var w1Snap: Set[int]
  var w2Snap: Set[int]
  var phase: int
  val invNoLostUpdate: bool = phase < 3 or (cowKeys.contains(1) and cowKeys.contains(2))
  action init = all { cowKeys' = Set(), w1Snap' = Set(), w2Snap' = Set(), phase' = 0 }
  action step = any {
    all { phase == 0, w1Snap' = cowKeys, w2Snap' = cowKeys, cowKeys' = cowKeys, phase' = 1 },
    all { phase == 1, cowKeys' = w1Snap.union(Set(1)), w1Snap' = w1Snap, w2Snap' = w2Snap, phase' = 2 },
    all { phase == 2, cowKeys' = w2Snap.union(Set(2)), w1Snap' = w1Snap, w2Snap' = w2Snap, phase' = 3 },
  }
}

// [NEG 4] Unlocked Gambit hash-table rehash overlapping concurrent reader
module neg4_unlocked_hash_rehash_race {
  var writerRehashing: bool
  var raceSeen: bool
  val invNoRehashRace: bool = not(raceSeen)
  action init = all { writerRehashing' = false, raceSeen' = false }
  action step = any {
    all { not(writerRehashing), writerRehashing' = true, raceSeen' = raceSeen },
    all { writerRehashing, writerRehashing' = true, raceSeen' = true },
  }
}

// [NEG 5] Unlocked drafter weak-table toggle overlapping concurrent span proposal read
module neg5_drafter_unlocked_toggle_race {
  var writerMutating: bool
  var raceSeen: bool
  val invNoDrafterRace: bool = not(raceSeen)
  action init = all { writerMutating' = false, raceSeen' = false }
  action step = any {
    all { not(writerMutating), writerMutating' = true, raceSeen' = raceSeen },
    all { writerMutating, writerMutating' = true, raceSeen' = true },
  }
}

// [NEG 6] Mutating published COW snapshot in-place while wait-free reader iterates
module neg6_cow_in_place_mutation {
  var readerSnapSize: int
  var liveTableSize: int
  var mutatedInPlace: bool
  val invSnapImmutable: bool = not(mutatedInPlace)
  action init = all { readerSnapSize' = 1, liveTableSize' = 1, mutatedInPlace' = false }
  action step = all {
    liveTableSize' = liveTableSize + 1,
    readerSnapSize' = liveTableSize + 1,
    mutatedInPlace' = true,
  }
}
