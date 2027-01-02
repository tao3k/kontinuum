// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ARM64-Fenced Tombstone-Free EMMU Directory (Knuth Algorithm R Backward-Shift),
// Single-Pass Atomic Hydration, Exact-Once Probationary Graduation &
// Exact Active-Bytes Accounting Specification.

module emmu_seqlock_directory_atomic_hydrate_spec {

  pure val SLAB_CAP: int = 4
  pure val DIR_CAP: int = 8
  pure val PROBATION_REQ: int = 3

  pure val SLOTS: Set[int] = Set(0, 1, 2, 3)
  pure val DIR_IDXS: Set[int] = Set(0, 1, 2, 3, 4, 5, 6, 7)
  // Encoded non-zero keys (odd keys 1..31, colliding mod DIR_CAP to stress linear probing!)
  pure val KEYS: Set[int] = Set(1, 3, 5, 7, 9, 11, 13, 15, 17, 25)

  type CellRec = {
    live: bool,
    ekey: int,
    seq: int,
    cleanHits: int,
    graduated: bool,
    gradCountInCycle: int,
    warmResidual: bool,
    nvmeEvicted: bool
  }

  pure val emptyCell: CellRec = {
    live: false,
    ekey: 0,
    seq: 0,
    cleanHits: 0,
    graduated: false,
    gradCountInCycle: 0,
    warmResidual: false,
    nvmeEvicted: false
  }

  var cells: int -> CellRec
  var dirKeys: int -> int     // 0 = empty, >0 = encoded key
  var dirSlots: int -> int    // -1 = empty, 0..SLAB_CAP-1 = slot
  var dirSeq: int             // even when quiescent, odd while writer holds seqlock
  var dirWriterActive: bool
  var dirCount: int
  var activeBytes: int
  var slabGen: int
  var dirGen: int
  var tornReads: int
  var doubleGraduations: int
  var ghostL2Bypasses: int

  pure def homeIdx(ekey: int): int = ekey % DIR_CAP

  pure def cycDist(home: int, idx: int): int =
    if (idx >= home) idx - home else DIR_CAP + idx - home

  // Linear-probing lookup in flat open-addressed table.
  pure def dirLookupIdx(dk: int -> int, ekey: int): int =
    range(0, DIR_CAP).foldl(-1, (found, step) =>
      if (found != -1) found
      else {
        val idx = (homeIdx(ekey) + step) % DIR_CAP
        val k = dk.get(idx)
        if (k == ekey) idx
        else if (k == 0) -2
        else -1
      }
    )

  pure def dirLookupSlot(dk: int -> int, ds: int -> int, ekey: int): int = {
    val idx = dirLookupIdx(dk, ekey)
    if (idx >= 0) ds.get(idx) else -1
  }

  // Insert or update `(ekey -> slot)` in open-addressed linear-probing table.
  pure def dirInsert(dk: int -> int, ds: int -> int, ekey: int, slot: int): { dk: int -> int, ds: int -> int, added: bool } = {
    val res = range(0, DIR_CAP).foldl({ dk: dk, ds: ds, done: false, added: false }, (acc, step) =>
      if (acc.done) acc
      else {
        val idx = (homeIdx(ekey) + step) % DIR_CAP
        val k = acc.dk.get(idx)
        if (k == 0)
          { dk: acc.dk.set(idx, ekey), ds: acc.ds.set(idx, slot), done: true, added: true }
        else if (k == ekey)
          { dk: acc.dk, ds: acc.ds.set(idx, slot), done: true, added: false }
        else
          acc
      }
    )
    { dk: res.dk, ds: res.ds, added: res.added }
  }

  // Knuth Algorithm R Tombstone-Free Backward-Shift Deletion!
  pure def dirDelete(dk: int -> int, ds: int -> int, ekey: int): { dk: int -> int, ds: int -> int, removed: bool } = {
    val startIdx = dirLookupIdx(dk, ekey)
    if (startIdx < 0) {
      { dk: dk, ds: ds, removed: false }
    } else {
      val initDk = dk.set(startIdx, 0)
      val initDs = ds.set(startIdx, -1)
      val finalState = range(1, DIR_CAP).foldl(
        { dk: initDk, ds: initDs, hole: startIdx, stopped: false },
        (acc, step) =>
          if (acc.stopped) acc
          else {
            val cur = (startIdx + step) % DIR_CAP
            val ck = acc.dk.get(cur)
            if (ck == 0)
              { dk: acc.dk, ds: acc.ds, hole: acc.hole, stopped: true }
            else {
              val h = homeIdx(ck)
              if (cycDist(h, acc.hole) < cycDist(h, cur)) {
                val cs = acc.ds.get(cur)
                { dk: acc.dk.set(acc.hole, ck).set(cur, 0),
                  ds: acc.ds.set(acc.hole, cs).set(cur, -1),
                  hole: cur,
                  stopped: false }
              } else {
                acc
              }
            }
          }
      )
      { dk: finalState.dk, ds: finalState.ds, removed: true }
    }
  }

  action init = all {
    cells' = SLOTS.mapBy(_ => emptyCell),
    dirKeys' = DIR_IDXS.mapBy(_ => 0),
    dirSlots' = DIR_IDXS.mapBy(_ => -1),
    dirSeq' = 0,
    dirWriterActive' = false,
    dirCount' = 0,
    activeBytes' = 0,
    slabGen' = 1,
    dirGen' = 1,
    tornReads' = 0,
    doubleGraduations' = 0,
    ghostL2Bypasses' = 0
  }

  // Atomic fused install-with-dir:
  // Evicts any previous key bound to `slot` AND any previous slot bound to `ekey`
  // via tombstone-free backward-shift deletion under a single locked seqlock transaction.
  action installWithDir(slot: int, ekey: int, hasWarm: bool): bool = all {
    not(dirWriterActive),
    {
      val oldCell = cells.get(slot)
      val prevSlotForKey = dirLookupSlot(dirKeys, dirSlots, ekey)
      // 1. If `slot` held a different live key, remove that old key from directory.
      val step1 = if (oldCell.live and oldCell.ekey != ekey)
                    dirDelete(dirKeys, dirSlots, oldCell.ekey)
                  else
                    { dk: dirKeys, ds: dirSlots, removed: false }
      val cAfterOldKey = if (step1.removed) dirCount - 1 else dirCount
      // 2. If `ekey` was previously bound to another slot, revoke that other slot cleanly.
      val cellsClearedPrev =
        if (prevSlotForKey >= 0 and prevSlotForKey != slot) {
          val pc = cells.get(prevSlotForKey)
          cells.set(prevSlotForKey, { ...emptyCell, seq: pc.seq + 2 })
        } else {
          cells
        }
      // 3. Insert `(ekey -> slot)` into directory.
      val step2 = dirInsert(step1.dk, step1.ds, ekey, slot)
      val nextCount = if (step2.added) cAfterOldKey + 1 else cAfterOldKey
      val newCell: CellRec = {
        live: true,
        ekey: ekey,
        seq: oldCell.seq + 2,
        cleanHits: 0,
        graduated: false,
        gradCountInCycle: 0,
        warmResidual: hasWarm,
        nvmeEvicted: false
      }
      all {
        cells' = cellsClearedPrev.set(slot, newCell),
        dirKeys' = step2.dk,
        dirSlots' = step2.ds,
        dirSeq' = dirSeq + 2,
        dirWriterActive' = false,
        dirCount' = nextCount,
        activeBytes' = nextCount * 128,
        slabGen' = slabGen,
        dirGen' = dirGen,
        tornReads' = tornReads,
        doubleGraduations' = doubleGraduations,
        ghostL2Bypasses' = ghostL2Bypasses
      }
    }
  }

  // Atomic fused revoke-with-dir (removes ghost key via backward-shift deletion).
  action revokeWithDir(slot: int): bool = all {
    not(dirWriterActive),
    {
      val c = cells.get(slot)
      val del = if (c.live and c.ekey > 0) dirDelete(dirKeys, dirSlots, c.ekey)
                else { dk: dirKeys, ds: dirSlots, removed: false }
      val nextCount = if (del.removed) dirCount - 1 else dirCount
      all {
        cells' = cells.set(slot, { ...emptyCell, seq: c.seq + 2 }),
        dirKeys' = del.dk,
        dirSlots' = del.ds,
        dirSeq' = dirSeq + 2,
        dirWriterActive' = false,
        dirCount' = nextCount,
        activeBytes' = nextCount * 128,
        slabGen' = slabGen,
        dirGen' = dirGen,
        tornReads' = tornReads,
        doubleGraduations' = doubleGraduations,
        ghostL2Bypasses' = ghostL2Bypasses
      }
    }
  }

  // Atomic exact-once `record-clean-hit-ex!` + conditioned NVMe eviction.
  action confirmHitAtomic(slot: int): bool = all {
    not(dirWriterActive),
    {
      val c = cells.get(slot)
      if (not(c.live)) {
        all {
          cells' = cells, dirKeys' = dirKeys, dirSlots' = dirSlots,
          dirSeq' = dirSeq, dirWriterActive' = dirWriterActive, dirCount' = dirCount, activeBytes' = activeBytes,
          slabGen' = slabGen, dirGen' = dirGen, tornReads' = tornReads,
          doubleGraduations' = doubleGraduations, ghostL2Bypasses' = ghostL2Bypasses
        }
      } else if (c.graduated) {
        // Fast-exit: already graduated -> transitionedNow = false -> NEVER double-counts!
        all {
          cells' = cells, dirKeys' = dirKeys, dirSlots' = dirSlots,
          dirSeq' = dirSeq, dirWriterActive' = dirWriterActive, dirCount' = dirCount, activeBytes' = activeBytes,
          slabGen' = slabGen, dirGen' = dirGen, tornReads' = tornReads,
          doubleGraduations' = doubleGraduations, ghostL2Bypasses' = ghostL2Bypasses
        }
      } else {
        val hits = c.cleanHits + 1
        val transitionedNow = hits >= PROBATION_REQ
        val nextGradCount = if (transitionedNow) c.gradCountInCycle + 1 else c.gradCountInCycle
        val nextWarm = if (transitionedNow) false else c.warmResidual
        val nextEvicted = if (transitionedNow and c.warmResidual) true else c.nvmeEvicted
        val nextCell = {
          ...c,
          seq: c.seq + 2,
          cleanHits: hits,
          graduated: transitionedNow,
          gradCountInCycle: nextGradCount,
          warmResidual: nextWarm,
          nvmeEvicted: nextEvicted
        }
        all {
          cells' = cells.set(slot, nextCell),
          dirKeys' = dirKeys,
          dirSlots' = dirSlots,
          dirSeq' = dirSeq,
          dirWriterActive' = dirWriterActive,
          dirCount' = dirCount,
          activeBytes' = activeBytes,
          slabGen' = slabGen,
          dirGen' = dirGen,
          tornReads' = tornReads,
          doubleGraduations' = if (nextGradCount > 1) doubleGraduations + 1 else doubleGraduations,
          ghostL2Bypasses' = ghostL2Bypasses
        }
      }
    }
  }

  // Counterexample demotion resets probation cleanly.
  action recordCounterexample(slot: int): bool = all {
    not(dirWriterActive),
    {
      val c = cells.get(slot)
      all {
        cells' = if (c.live)
                   cells.set(slot, { ...c, seq: c.seq + 2, cleanHits: 0, graduated: false, gradCountInCycle: 0 })
                 else cells,
        dirKeys' = dirKeys, dirSlots' = dirSlots, dirSeq' = dirSeq,
        dirWriterActive' = dirWriterActive,
        dirCount' = dirCount, activeBytes' = activeBytes,
        slabGen' = slabGen, dirGen' = dirGen, tornReads' = tornReads,
        doubleGraduations' = doubleGraduations, ghostL2Bypasses' = ghostL2Bypasses
      }
    }
  }

  // Two-phase seqlock hydration begin: acquires odd directory sequence while slab is rewritten.
  action hydrateBegin: bool = all {
    not(dirWriterActive),
    cells' = cells,
    dirKeys' = dirKeys,
    dirSlots' = dirSlots,
    dirSeq' = dirSeq + 1,
    dirWriterActive' = true,
    dirCount' = dirCount,
    activeBytes' = activeBytes,
    slabGen' = slabGen + 1,
    dirGen' = dirGen,
    tornReads' = tornReads,
    doubleGraduations' = doubleGraduations,
    ghostL2Bypasses' = ghostL2Bypasses
  }

  // Two-phase seqlock hydration commit: publishes rebuilt directory and even sequence together.
  action hydrateCommit(k0: int, k1: int): bool = all {
    dirWriterActive,
    k0 != k1,
    {
      val emptyDk = DIR_IDXS.mapBy(_ => 0)
      val emptyDs = DIR_IDXS.mapBy(_ => -1)
      val r0 = dirInsert(emptyDk, emptyDs, k0, 0)
      val r1 = dirInsert(r0.dk, r0.ds, k1, 1)
      val c0: CellRec = { live: true, ekey: k0, seq: cells.get(0).seq + 2, cleanHits: 0, graduated: false, gradCountInCycle: 0, warmResidual: false, nvmeEvicted: false }
      val c1: CellRec = { live: true, ekey: k1, seq: cells.get(1).seq + 2, cleanHits: 0, graduated: false, gradCountInCycle: 0, warmResidual: false, nvmeEvicted: false }
      val c2: CellRec = { ...emptyCell, seq: cells.get(2).seq + 2 }
      val c3: CellRec = { ...emptyCell, seq: cells.get(3).seq + 2 }
      all {
        cells' = Map(0 -> c0, 1 -> c1, 2 -> c2, 3 -> c3),
        dirKeys' = r1.dk,
        dirSlots' = r1.ds,
        dirSeq' = dirSeq + 1,
        dirWriterActive' = false,
        dirCount' = 2,
        activeBytes' = 256,
        slabGen' = slabGen,
        dirGen' = slabGen,
        tornReads' = tornReads,
        doubleGraduations' = doubleGraduations,
        ghostL2Bypasses' = ghostL2Bypasses
      }
    }
  }

  // Single-pass atomic slab+dir hydration (clears stale warm residuals + rebuilds dir under one seqlock).
  action atomicSinglePassHydrate(k0: int, k1: int): bool = all {
    not(dirWriterActive),
    k0 != k1,
    {
      val emptyDk = DIR_IDXS.mapBy(_ => 0)
      val emptyDs = DIR_IDXS.mapBy(_ => -1)
      val r0 = dirInsert(emptyDk, emptyDs, k0, 0)
      val r1 = dirInsert(r0.dk, r0.ds, k1, 1)
      val c0: CellRec = { live: true, ekey: k0, seq: cells.get(0).seq + 2, cleanHits: 0, graduated: false, gradCountInCycle: 0, warmResidual: false, nvmeEvicted: false }
      val c1: CellRec = { live: true, ekey: k1, seq: cells.get(1).seq + 2, cleanHits: 0, graduated: false, gradCountInCycle: 0, warmResidual: false, nvmeEvicted: false }
      val c2: CellRec = { ...emptyCell, seq: cells.get(2).seq + 2 }
      val c3: CellRec = { ...emptyCell, seq: cells.get(3).seq + 2 }
      val nextGen = slabGen + 1
      all {
        cells' = Map(0 -> c0, 1 -> c1, 2 -> c2, 3 -> c3),
        dirKeys' = r1.dk,
        dirSlots' = r1.ds,
        dirSeq' = dirSeq + 2,
        dirWriterActive' = false,
        dirCount' = 2,
        activeBytes' = 256,
        slabGen' = nextGen,
        dirGen' = nextGen,
        tornReads' = tornReads,
        doubleGraduations' = doubleGraduations,
        ghostL2Bypasses' = ghostL2Bypasses
      }
    }
  }

  // Concurrent lock-free fenced translate probe (retries/aborts on odd seqlock).
  action translateProbe(ekey: int): bool = {
    val canAccept = (dirSeq % 2 == 0)
    val sl = dirLookupSlot(dirKeys, dirSlots, ekey)
    val ghostHit = canAccept and (sl >= 0) and (not(cells.get(sl).live) or cells.get(sl).ekey != ekey)
    val torn = canAccept and (dirWriterActive or (slabGen != dirGen) or (sl >= 0 and cells.get(sl).seq % 2 != 0))
    all {
      cells' = cells, dirKeys' = dirKeys, dirSlots' = dirSlots,
      dirSeq' = dirSeq, dirWriterActive' = dirWriterActive, dirCount' = dirCount, activeBytes' = activeBytes,
      slabGen' = slabGen, dirGen' = dirGen,
      tornReads' = if (torn) tornReads + 1 else tornReads,
      doubleGraduations' = doubleGraduations,
      ghostL2Bypasses' = if (ghostHit) ghostL2Bypasses + 1 else ghostL2Bypasses
    }
  }

  action step = any {
    nondet s = SLOTS.oneOf()
    nondet k = KEYS.oneOf()
    nondet w = Set(true, false).oneOf()
    installWithDir(s, k, w),

    nondet s = SLOTS.oneOf()
    revokeWithDir(s),

    nondet s = SLOTS.oneOf()
    confirmHitAtomic(s),

    nondet s = SLOTS.oneOf()
    recordCounterexample(s),

    hydrateBegin,

    nondet k0 = KEYS.oneOf()
    nondet k1 = KEYS.oneOf()
    hydrateCommit(k0, k1),

    nondet k0 = KEYS.oneOf()
    nondet k1 = KEYS.oneOf()
    atomicSinglePassHydrate(k0, k1),

    nondet k = KEYS.oneOf()
    translateProbe(k)
  }

  // ============================================================================
  // Master Invariants
  // ============================================================================

  // Zero torn reads & strict seqlock parity (odd while writer active, even when quiescent).
  val invSeqlockFenced: bool =
    tornReads == 0 and
    (dirWriterActive implies (dirSeq % 2 == 1)) and
    (not(dirWriterActive) implies (dirSeq % 2 == 0)) and
    SLOTS.forall(s => cells.get(s).seq % 2 == 0)

  // Exact bijection between live slab slots and tombstone-free flat directory.
  // Every live slot is reachable via linear probing AND every occupied dir slot points to its live cell.
  val invDirBijectionAndNoGhosts: bool = {
    val occupiedCount = DIR_IDXS.filter(i => dirKeys.get(i) != 0).size()
    val liveCount = SLOTS.filter(s => cells.get(s).live).size()
    ghostL2Bypasses == 0 and
    occupiedCount == dirCount and
    liveCount == dirCount and
    dirCount <= SLAB_CAP and
    SLOTS.forall(s =>
      val c = cells.get(s)
      if (c.live) dirLookupSlot(dirKeys, dirSlots, c.ekey) == s else true
    ) and
    DIR_IDXS.forall(i =>
      val k = dirKeys.get(i)
      val s = dirSlots.get(i)
      if (k != 0) (SLOTS.contains(s) and cells.get(s).live and cells.get(s).ekey == k)
      else s == -1
    )
  }

  // Atomic single-pass hydration generation lockstep when seqlock is quiescent.
  val invAtomicHydrateLockstep: bool =
    not(dirWriterActive) implies (slabGen == dirGen)

  // Exact-once graduation per probation cycle.
  val invExactOnceGraduation: bool =
    doubleGraduations == 0 and
    SLOTS.forall(s =>
      val c = cells.get(s)
      c.gradCountInCycle == (if (c.graduated) 1 else 0)
    )

  // Zero active-bytes drift.
  val invActiveBytesExact: bool =
    activeBytes == dirCount * 128 and activeBytes >= 0 and activeBytes <= SLAB_CAP * 128

  val invAll: bool =
    invSeqlockFenced and
    invDirBijectionAndNoGhosts and
    invAtomicHydrateLockstep and
    invExactOnceGraduation and
    invActiveBytesExact

  // ============================================================================
  // Adversarial Deterministic Tests
  // ============================================================================

  // Test 1: Hash-collision cluster backward-shift delete preserves probe chain for all surviving keys
  run collisionClusterBackwardShiftTest =
    init
      .then(installWithDir(0, 1, true))   // home = 1
      .then(installWithDir(1, 9, false))  // home = 1 -> probe 2
      .then(installWithDir(2, 17, false)) // home = 1 -> probe 3
      .then(installWithDir(3, 25, false)) // home = 1 -> probe 4
      .then(revokeWithDir(0))             // delete head of collision chain (key=1)!
      .then(translateProbe(1))            // must NOT ghost-hit!
      .then(translateProbe(9))            // must STILL find slot 1!
      .then(translateProbe(17))           // must STILL find slot 2!
      .then(translateProbe(25))           // must STILL find slot 3!
      .expect(invAll and dirCount == 3 and dirLookupSlot(dirKeys, dirSlots, 25) == 3)

  // Test 2: Repeated install/revoke cycles NEVER saturate directory (zero tombstones)
  run zeroSaturationChurnTest =
    init
      .then(installWithDir(0, 1, false)).then(revokeWithDir(0))
      .then(installWithDir(0, 3, false)).then(revokeWithDir(0))
      .then(installWithDir(0, 5, false)).then(revokeWithDir(0))
      .then(installWithDir(0, 7, false)).then(revokeWithDir(0))
      .then(installWithDir(0, 9, false)).then(revokeWithDir(0))
      .then(installWithDir(0, 11, false)).then(revokeWithDir(0))
      .then(installWithDir(0, 13, false)).then(revokeWithDir(0))
      .then(installWithDir(0, 15, false)).then(revokeWithDir(0))
      .then(installWithDir(0, 17, false))
      .expect(invAll and dirCount == 1 and activeBytes == 128 and dirLookupSlot(dirKeys, dirSlots, 17) == 0)

  // Test 3: Slot overwrite with a new key cleanly evicts the old key (zero ghost entry)
  run slotOverwriteEvictsOldKeyTest =
    init
      .then(installWithDir(1, 5, true))
      .then(installWithDir(1, 13, false))
      .then(translateProbe(5))
      .then(translateProbe(13))
      .expect(invAll and dirCount == 1 and dirLookupSlot(dirKeys, dirSlots, 5) == -1 and dirLookupSlot(dirKeys, dirSlots, 13) == 1)

  // Test 4: Exact-once graduation under repeated confirmHit + counterexample demotion & re-graduation
  run exactOnceGraduationAndDemotionTest =
    init
      .then(installWithDir(2, 7, true))
      .then(confirmHitAtomic(2))
      .then(confirmHitAtomic(2))
      .then(confirmHitAtomic(2)) // 3rd hit -> graduates once & evicts warm residual
      .then(confirmHitAtomic(2)) // 4th hit -> fast-exit, NO double graduation
      .then(confirmHitAtomic(2))
      .expect(invAll and cells.get(2).graduated and cells.get(2).gradCountInCycle == 1 and cells.get(2).nvmeEvicted)
      .then(recordCounterexample(2))
      .expect(invAll and not(cells.get(2).graduated) and cells.get(2).gradCountInCycle == 0)

  // Test 5: Atomic single-pass hydrate replaces old slots, clears stale warm residuals, syncs dir+slab
  run atomicSinglePassHydrateTest =
    init
      .then(installWithDir(0, 1, true))
      .then(installWithDir(2, 5, true))
      .then(atomicSinglePassHydrate(9, 17))
      .then(translateProbe(1))
      .then(translateProbe(5))
      .then(translateProbe(9))
      .then(translateProbe(17))
      .expect(invAll and dirCount == 2 and activeBytes == 256 and not(cells.get(0).warmResidual) and dirLookupSlot(dirKeys, dirSlots, 1) == -1 and dirLookupSlot(dirKeys, dirSlots, 17) == 1)

  // Test 6: Concurrent reader probing during in-flight seqlock hydration retries cleanly (0 torn reads)
  run seqlockInFlightHydrateRetryTest =
    init
      .then(installWithDir(0, 1, true))
      .then(hydrateBegin)
      .then(translateProbe(1))
      .expect(invAll and dirWriterActive and dirSeq % 2 == 1 and tornReads == 0)
      .then(hydrateCommit(9, 17))
      .then(translateProbe(9))
      .expect(invAll and not(dirWriterActive) and dirSeq % 2 == 0 and slabGen == dirGen and tornReads == 0)
}
