// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Negative-Mutant Verification for the
// Final Zero-Bare-Global Atomic Registry, Nonce, and Singleton Convergence Wave.
//
// Responsibilities strictly disjoint from Lean 4 unbounded proofs:
//   Lean 4 proves unbounded algebraic/C4-MOP/inductive invariants.
//   Quint simulates 2-thread interleaved concurrency schedules & catches 6
//   surgical negative mutants reproducing the exact bare-`set!` races eliminated:
//     [NEG 1] Non-atomic read-then-`set!` nonce allocation -> duplicate nonce collision.
//     [NEG 2] Non-atomic check-then-`set!` singleton init -> dual-handle leak/divergence.
//     [NEG 3] Two-step `set!` paired reset (table + counter/order) -> torn observer state.
//     [NEG 4] Two-step `set!` catalog descriptor register -> stale index visible with new desc.
//     [NEG 5] Close/release BEFORE `set! #f` unpublish -> concurrent reader UAF on closed handle.
//     [NEG 6] Two-step `set!` dual serving tables (EMA + firewall) -> cross-epoch torn telemetry.

module kernel_singleton_atomic_registry_base {
  // ---- 1. Atomic fetch-add nonce allocation (2 competing workers) ----
  var nonceCounter: int
  var nonceT1Read: int
  var nonceT2Read: int
  var nonceT1Result: int
  var nonceT2Result: int
  var nonceCollision: bool

  // ---- 2. CAS-once singleton publication (2 competing workers) ----
  var singletonCell: int       // 0 = none, 1 = worker1 handle, 2 = worker2 handle
  var singletonT1Saw: int
  var singletonT2Saw: int
  var singletonDiverged: bool

  // ---- 3. Atomic paired snapshot reset (table epoch vs counter epoch) ----
  var pairTableEpoch: int
  var pairCounterEpoch: int
  var pairTornObserved: bool

  // ---- 4. Tile catalog descriptor + index atomic publish ----
  var catDescCount: int
  var catIndexBuilt: bool
  var catIndexCount: int
  var catStaleIndexObserved: bool

  // ---- 5. Unpublish-before-release handle lifecycle ----
  var pubHandle: int           // 0 = none, >0 = handle id
  var closedHandle: int        // 0 = none, >0 = closed handle id
  var uafObserved: bool

  // ---- 6. Dual serving table atomic reset (EMA + firewall) ----
  var emaEpoch: int
  var fwEpoch: int
  var dualTableTorn: bool

  action baseInit = all {
    nonceCounter' = 0,
    nonceT1Read' = 0,
    nonceT2Read' = 0,
    nonceT1Result' = 0,
    nonceT2Result' = 0,
    nonceCollision' = false,
    singletonCell' = 0,
    singletonT1Saw' = 0,
    singletonT2Saw' = 0,
    singletonDiverged' = false,
    pairTableEpoch' = 1,
    pairCounterEpoch' = 1,
    pairTornObserved' = false,
    catDescCount' = 1,
    catIndexBuilt' = true,
    catIndexCount' = 1,
    catStaleIndexObserved' = false,
    pubHandle' = 1,
    closedHandle' = 0,
    uafObserved' = false,
    emaEpoch' = 1,
    fwEpoch' = 1,
    dualTableTorn' = false
  }

  // ---- Positive atomic actions ----

  action atomicNonceT1 = all {
    nonceT1Result == 0,
    val nxt = nonceCounter + 1
    all {
      nonceCounter' = nxt,
      nonceT1Result' = nxt,
      nonceCollision' = (nonceCollision or (nonceT2Result > 0 and nonceT2Result == nxt)),
      nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT2Result' = nonceT2Result,
      singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
      pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
      catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
      pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
      emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
    }
  }

  action atomicNonceT2 = all {
    nonceT2Result == 0,
    val nxt = nonceCounter + 1
    all {
      nonceCounter' = nxt,
      nonceT2Result' = nxt,
      nonceCollision' = (nonceCollision or (nonceT1Result > 0 and nonceT1Result == nxt)),
      nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result,
      singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
      pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
      catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
      pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
      emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
    }
  }

  action casOnceT1 = all {
    singletonT1Saw == 0,
    val winner = if (singletonCell == 0) 1 else singletonCell
    all {
      singletonCell' = winner,
      singletonT1Saw' = winner,
      singletonDiverged' = (singletonDiverged or (singletonT2Saw > 0 and singletonT2Saw != winner)),
      singletonT2Saw' = singletonT2Saw,
      nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
      pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
      catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
      pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
      emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
    }
  }

  action casOnceT2 = all {
    singletonT2Saw == 0,
    val winner = if (singletonCell == 0) 2 else singletonCell
    all {
      singletonCell' = winner,
      singletonT2Saw' = winner,
      singletonDiverged' = (singletonDiverged or (singletonT1Saw > 0 and singletonT1Saw != winner)),
      singletonT1Saw' = singletonT1Saw,
      nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
      pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
      catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
      pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
      emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
    }
  }

  action atomicPairedReset = all {
    pairTableEpoch < 5,
    pairTableEpoch' = pairTableEpoch + 1,
    pairCounterEpoch' = pairTableEpoch + 1,
    pairTornObserved' = pairTornObserved,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }

  action observePairedSnapshot = all {
    pairTornObserved' = (pairTornObserved or (pairTableEpoch != pairCounterEpoch)),
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }

  action atomicCatalogRegister = all {
    catDescCount < 5,
    catDescCount' = catDescCount + 1,
    catIndexBuilt' = false,
    catIndexCount' = 0,
    catStaleIndexObserved' = catStaleIndexObserved,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }

  action observeCatalog = all {
    catStaleIndexObserved' = (catStaleIndexObserved or (catIndexBuilt and catIndexCount != catDescCount)),
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }

  action unpublishBeforeClose = all {
    pubHandle > 0,
    closedHandle' = pubHandle,
    pubHandle' = 0,
    uafObserved' = uafObserved,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }

  action waitFreeReadHandle = all {
    uafObserved' = (uafObserved or (pubHandle > 0 and pubHandle == closedHandle)),
    pubHandle' = pubHandle, closedHandle' = closedHandle,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }

  action atomicDualTableReset = all {
    emaEpoch < 5,
    emaEpoch' = emaEpoch + 1,
    fwEpoch' = emaEpoch + 1,
    dualTableTorn' = dualTableTorn,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved
  }

  action observeDualTables = all {
    dualTableTorn' = (dualTableTorn or (emaEpoch != fwEpoch)),
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved
  }

  action stutter = all {
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }

  val invAll = and {
    not(nonceCollision),
    not(singletonDiverged),
    not(pairTornObserved),
    not(catStaleIndexObserved),
    not(uafObserved),
    not(dualTableTorn)
  }
}

module kernel_singleton_atomic_registry_positive {
  import kernel_singleton_atomic_registry_base.*

  action init = baseInit

  action step = any {
    atomicNonceT1,
    atomicNonceT2,
    casOnceT1,
    casOnceT2,
    atomicPairedReset,
    observePairedSnapshot,
    atomicCatalogRegister,
    observeCatalog,
    unpublishBeforeClose,
    waitFreeReadHandle,
    atomicDualTableReset,
    observeDualTables,
    stutter
  }

  run positiveTraceTest = {
    init
      .then(atomicNonceT1)
      .then(atomicNonceT2)
      .then(casOnceT1)
      .then(casOnceT2)
      .then(atomicPairedReset)
      .then(observePairedSnapshot)
      .then(atomicCatalogRegister)
      .then(observeCatalog)
      .then(unpublishBeforeClose)
      .then(waitFreeReadHandle)
      .then(atomicDualTableReset)
      .then(observeDualTables)
      .expect(invAll)
  }
}

// [NEG 1] Non-atomic bare `set!` nonce read-modify-write -> duplicate nonce collision
module neg1_bare_set_nonce_race {
  import kernel_singleton_atomic_registry_base.*
  action init = baseInit
  action racyReadT1 = all {
    nonceT1Read == 0, nonceT1Result == 0,
    nonceT1Read' = nonceCounter + 1,
    nonceCounter' = nonceCounter, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }
  action racyWriteT1 = all {
    nonceT1Read > 0, nonceT1Result == 0,
    nonceCounter' = nonceT1Read,
    nonceT1Result' = nonceT1Read,
    nonceCollision' = (nonceCollision or (nonceT2Result > 0 and nonceT2Result == nonceT1Read)),
    nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT2Result' = nonceT2Result,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }
  action racyReadT2 = all {
    nonceT2Read == 0, nonceT2Result == 0,
    nonceT2Read' = nonceCounter + 1,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }
  action racyWriteT2 = all {
    nonceT2Read > 0, nonceT2Result == 0,
    nonceCounter' = nonceT2Read,
    nonceT2Result' = nonceT2Read,
    nonceCollision' = (nonceCollision or (nonceT1Result > 0 and nonceT1Result == nonceT2Read)),
    nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }
  action step = any { racyReadT1, racyWriteT1, racyReadT2, racyWriteT2, stutter }
}

// [NEG 2] Non-atomic check-then-`set!` singleton init -> dual-handle divergence
module neg2_bare_set_singleton_race {
  import kernel_singleton_atomic_registry_base.*
  action init = baseInit
  action racyPublishT1 = all {
    singletonT1Saw == 0,
    singletonCell' = 1,
    singletonT1Saw' = 1,
    singletonDiverged' = (singletonDiverged or (singletonT2Saw > 0 and singletonT2Saw != 1)),
    singletonT2Saw' = singletonT2Saw,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }
  action racyPublishT2 = all {
    singletonT2Saw == 0,
    singletonCell' = 2,
    singletonT2Saw' = 2,
    singletonDiverged' = (singletonDiverged or (singletonT1Saw > 0 and singletonT1Saw != 2)),
    singletonT1Saw' = singletonT1Saw,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }
  action step = any { racyPublishT1, racyPublishT2, stutter }
}

// [NEG 3] Two-step `set!` paired reset (table first, counter later) -> torn reader
module neg3_torn_paired_reset {
  import kernel_singleton_atomic_registry_base.*
  action init = baseInit
  action halfResetTableOnly = all {
    pairTableEpoch < 5,
    pairTableEpoch' = pairTableEpoch + 1,
    pairCounterEpoch' = pairCounterEpoch,
    pairTornObserved' = pairTornObserved,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }
  action step = any { halfResetTableOnly, observePairedSnapshot, stutter }
}

// [NEG 4] Two-step `set!` catalog register (append desc without clearing index) -> stale index
module neg4_stale_catalog_index {
  import kernel_singleton_atomic_registry_base.*
  action init = baseInit
  action racyRegisterDescOnly = all {
    catDescCount < 5,
    catDescCount' = catDescCount + 1,
    catIndexBuilt' = catIndexBuilt,
    catIndexCount' = catIndexCount,
    catStaleIndexObserved' = catStaleIndexObserved,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }
  action step = any { racyRegisterDescOnly, observeCatalog, stutter }
}

// [NEG 5] Close handle BEFORE `set! #f` unpublish -> concurrent reader UAF
module neg5_close_before_unpublish_uaf {
  import kernel_singleton_atomic_registry_base.*
  action init = baseInit
  action racyCloseWhilePublished = all {
    pubHandle > 0, closedHandle == 0,
    closedHandle' = pubHandle,
    pubHandle' = pubHandle,
    uafObserved' = uafObserved,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    emaEpoch' = emaEpoch, fwEpoch' = fwEpoch, dualTableTorn' = dualTableTorn
  }
  action step = any { racyCloseWhilePublished, waitFreeReadHandle, stutter }
}

// [NEG 6] Two-step `set!` dual serving tables (EMA reset before firewall reset) -> torn view
module neg6_torn_dual_serving_tables {
  import kernel_singleton_atomic_registry_base.*
  action init = baseInit
  action racyResetEmaOnly = all {
    emaEpoch < 5,
    emaEpoch' = emaEpoch + 1,
    fwEpoch' = fwEpoch,
    dualTableTorn' = dualTableTorn,
    nonceCounter' = nonceCounter, nonceT1Read' = nonceT1Read, nonceT2Read' = nonceT2Read, nonceT1Result' = nonceT1Result, nonceT2Result' = nonceT2Result, nonceCollision' = nonceCollision,
    singletonCell' = singletonCell, singletonT1Saw' = singletonT1Saw, singletonT2Saw' = singletonT2Saw, singletonDiverged' = singletonDiverged,
    pairTableEpoch' = pairTableEpoch, pairCounterEpoch' = pairCounterEpoch, pairTornObserved' = pairTornObserved,
    catDescCount' = catDescCount, catIndexBuilt' = catIndexBuilt, catIndexCount' = catIndexCount, catStaleIndexObserved' = catStaleIndexObserved,
    pubHandle' = pubHandle, closedHandle' = closedHandle, uafObserved' = uafObserved
  }
  action step = any { racyResetEmaOnly, observeDualTables, stutter }
}
