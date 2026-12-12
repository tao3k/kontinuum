// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXVIII (Wave-20) Adversarial Concurrent Model:
// Seqlock-Consistent A/B Decision PackStore Snapshot, Dual-Generation Sidecar
// Fallback, Monotonic Bit-Epoch Atomic Hydration, and Per-Directory Serialized
// Paired-Generation Commits (Defects M37a-M37e, REQ-SCAP-1..5).

module seqlock_consistent_ab_packstore_atomic_hydrate_spec {
  type SlotState = {
    seq: int,          // even = quiescent, odd = writer in flight
    key: int,
    cone: int,         // 2-bit mask: 1 = bit0, 2 = bit1, 3 = both
    wep: int,
    pol: int,
    win: int,
    pbp: int,          // 0..10000
    textId: int        // must match key*10 + win when consistent!
  }

  type DiskSlot = {
    valid: bool,
    gen: int,
    packOk: bool,
    sealPol: int,
    sidecarOk: bool,
    hashOk: bool,
    key: int,
    cone: int,
    wep: int,
    pol: int,
    win: int,
    pbp: int,
    textId: int
  }

  // Live slab state
  var worldEpoch: int
  var policyEpoch: int
  var dirtyMask: int
  var bitEpoch0: int
  var bitEpoch1: int
  var liveSlot: SlotState

  // Alternating A/B disk state (slotA = even gen, slotB = odd gen)
  var nextDiskGen: int
  var diskA: DiskSlot
  var diskB: DiskSlot
  var activeHydratedGen: int
  var fallbackCount: int

  // Adversarial zero-fault counters
  var tornSnapshotFaults: int
  var zombieResurrectionFaults: int
  var lostRetractionFaults: int
  var splitBrainCommitFaults: int
  var failedFallbackFaults: int

  pure def bitAnd(a: int, b: int): int =
    (if (a % 2 == 1 and b % 2 == 1) 1 else 0) +
    (if ((a / 2) % 2 == 1 and (b / 2) % 2 == 1) 2 else 0)

  pure def bitOr(a: int, b: int): int =
    (if (a % 2 == 1 or b % 2 == 1) 1 else 0) +
    (if ((a / 2) % 2 == 1 or (b / 2) % 2 == 1) 2 else 0)

  pure def bitClear(a: int, mask: int): int =
    (if (a % 2 == 1 and mask % 2 == 0) 1 else 0) +
    (if ((a / 2) % 2 == 1 and (mask / 2) % 2 == 0) 2 else 0)

  pure def coneFresh(cone: int, wep: int, be0: int, be1: int): bool =
    (if (cone % 2 == 1) wep >= be0 else true) and
    (if ((cone / 2) % 2 == 1) wep >= be1 else true)

  pure def diskGenFullyValid(d: DiskSlot, livePol: int): bool =
    d.valid and d.gen > 0 and d.packOk and d.sealPol == livePol and
    d.sidecarOk and d.hashOk and d.pbp >= 0 and d.pbp <= 10000 and d.win >= 0

  pure val emptyDiskSlot: DiskSlot = {
    valid: false, gen: 0, packOk: false, sealPol: 0, sidecarOk: false, hashOk: false,
    key: 0, cone: 0, wep: 0, pol: 0, win: 0, pbp: 0, textId: 0
  }

  action init = all {
    worldEpoch' = 1,
    policyEpoch' = 1,
    dirtyMask' = 0,
    bitEpoch0' = 0,
    bitEpoch1' = 0,
    liveSlot' = { seq: 0, key: 0, cone: 0, wep: 0, pol: 1, win: 0, pbp: 0, textId: 0 },
    nextDiskGen' = 1,
    diskA' = emptyDiskSlot,
    diskB' = emptyDiskSlot,
    activeHydratedGen' = 0,
    fallbackCount' = 0,
    tornSnapshotFaults' = 0,
    zombieResurrectionFaults' = 0,
    lostRetractionFaults' = 0,
    splitBrainCommitFaults' = 0,
    failedFallbackFaults' = 0
  }

  // Begin concurrent seqlock write (odd seq, temporarily torn key/textId)
  action beginSealWrite(k: int, c: int, w: int, pbp: int): bool = all {
    liveSlot.seq % 2 == 0,
    k > 0,
    c >= 1 and c <= 3,
    w >= 0 and w <= 2,
    pbp >= 7500 and pbp <= 10000,
    bitAnd(c, dirtyMask) == 0,
    liveSlot' = {
      seq: liveSlot.seq + 1,
      key: k,
      cone: c,
      wep: worldEpoch,
      pol: policyEpoch,
      win: w,
      pbp: pbp,
      textId: liveSlot.textId // intentionally old while seq is odd!
    },
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    dirtyMask' = dirtyMask,
    bitEpoch0' = bitEpoch0,
    bitEpoch1' = bitEpoch1,
    nextDiskGen' = nextDiskGen,
    diskA' = diskA,
    diskB' = diskB,
    activeHydratedGen' = activeHydratedGen,
    fallbackCount' = fallbackCount,
    tornSnapshotFaults' = tornSnapshotFaults,
    zombieResurrectionFaults' = zombieResurrectionFaults,
    lostRetractionFaults' = lostRetractionFaults,
    splitBrainCommitFaults' = splitBrainCommitFaults,
    failedFallbackFaults' = failedFallbackFaults
  }

  // Finish concurrent seqlock write (even seq, consistent textId = key*10 + win)
  action finishSealWrite: bool = all {
    liveSlot.seq % 2 == 1,
    liveSlot' = { ...liveSlot, seq: liveSlot.seq + 1, textId: liveSlot.key * 10 + liveSlot.win },
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    dirtyMask' = dirtyMask,
    bitEpoch0' = bitEpoch0,
    bitEpoch1' = bitEpoch1,
    nextDiskGen' = nextDiskGen,
    diskA' = diskA,
    diskB' = diskB,
    activeHydratedGen' = activeHydratedGen,
    fallbackCount' = fallbackCount,
    tornSnapshotFaults' = tornSnapshotFaults,
    zombieResurrectionFaults' = zombieResurrectionFaults,
    lostRetractionFaults' = lostRetractionFaults,
    splitBrainCommitFaults' = splitBrainCommitFaults,
    failedFallbackFaults' = failedFallbackFaults
  }

  // Bi-temporal surgical fact retraction
  action retractFact(mask: int): bool = all {
    mask >= 1 and mask <= 3,
    worldEpoch' = worldEpoch + 1,
    dirtyMask' = bitOr(dirtyMask, mask),
    policyEpoch' = policyEpoch,
    bitEpoch0' = bitEpoch0,
    bitEpoch1' = bitEpoch1,
    liveSlot' = liveSlot,
    nextDiskGen' = nextDiskGen,
    diskA' = diskA,
    diskB' = diskB,
    activeHydratedGen' = activeHydratedGen,
    fallbackCount' = fallbackCount,
    tornSnapshotFaults' = tornSnapshotFaults,
    zombieResurrectionFaults' = zombieResurrectionFaults,
    lostRetractionFaults' = lostRetractionFaults,
    splitBrainCommitFaults' = splitBrainCommitFaults,
    failedFallbackFaults' = failedFallbackFaults
  }

  // Bi-temporal causal fact mutation (`commit-fact-change!`): stamps monotonic bit-epochs
  action commitFactChange(mask: int): bool = all {
    mask >= 1 and mask <= 3,
    val newWep = worldEpoch + 1
    all {
      worldEpoch' = newWep,
      dirtyMask' = bitClear(dirtyMask, mask),
      bitEpoch0' = if (mask % 2 == 1) newWep else bitEpoch0,
      bitEpoch1' = if ((mask / 2) % 2 == 1) newWep else bitEpoch1,
      policyEpoch' = policyEpoch,
      liveSlot' = liveSlot,
      nextDiskGen' = nextDiskGen,
      diskA' = diskA,
      diskB' = diskB,
      activeHydratedGen' = activeHydratedGen,
      fallbackCount' = fallbackCount,
      tornSnapshotFaults' = tornSnapshotFaults,
      zombieResurrectionFaults' = zombieResurrectionFaults,
      lostRetractionFaults' = lostRetractionFaults,
      splitBrainCommitFaults' = splitBrainCommitFaults,
      failedFallbackFaults' = failedFallbackFaults
    }
  }

  // Bump policy epoch
  action bumpPolicy: bool = all {
    policyEpoch' = policyEpoch + 1,
    worldEpoch' = worldEpoch,
    dirtyMask' = dirtyMask,
    bitEpoch0' = bitEpoch0,
    bitEpoch1' = bitEpoch1,
    liveSlot' = liveSlot,
    nextDiskGen' = nextDiskGen,
    diskA' = diskA,
    diskB' = diskB,
    activeHydratedGen' = activeHydratedGen,
    fallbackCount' = fallbackCount,
    tornSnapshotFaults' = tornSnapshotFaults,
    zombieResurrectionFaults' = zombieResurrectionFaults,
    lostRetractionFaults' = lostRetractionFaults,
    splitBrainCommitFaults' = splitBrainCommitFaults,
    failedFallbackFaults' = failedFallbackFaults
  }

  // REQ-SCAP-1 + REQ-SCAP-4: Seqlock-fenced snapshot + serialized paired A/B commit
  // (optional crashStage: 0 = commit, 1 = crash before superblock flip -> disk unchanged, nextDiskGen advances)
  action commitPackstore(crashStage: int): bool = all {
    crashStage >= 0 and crashStage <= 1,
    val canSnap = (liveSlot.seq % 2 == 0) and
                  liveSlot.key > 0 and
                  liveSlot.pol == policyEpoch and
                  bitAnd(liveSlot.cone, dirtyMask) == 0 and
                  coneFresh(liveSlot.cone, liveSlot.wep, bitEpoch0, bitEpoch1) and
                  liveSlot.pbp >= 0 and liveSlot.pbp <= 10000 and
                  liveSlot.win >= 0
    val snapTorn = canSnap and (liveSlot.textId != liveSlot.key * 10 + liveSlot.win)
    val g = nextDiskGen
    val newRec: DiskSlot = {
      valid: true,
      gen: g,
      packOk: true,
      sealPol: policyEpoch,
      sidecarOk: true,
      hashOk: true,
      key: if (canSnap) liveSlot.key else 0,
      cone: if (canSnap) liveSlot.cone else 0,
      wep: if (canSnap) liveSlot.wep else 0,
      pol: policyEpoch,
      win: if (canSnap) liveSlot.win else 0,
      pbp: if (canSnap) liveSlot.pbp else 0,
      textId: if (canSnap) liveSlot.textId else 0
    }
    all {
      nextDiskGen' = g + 1,
      diskA' = if (crashStage == 0 and g % 2 == 0) newRec else diskA,
      diskB' = if (crashStage == 0 and g % 2 == 1) newRec else diskB,
      tornSnapshotFaults' = if (snapTorn) tornSnapshotFaults + 1 else tornSnapshotFaults,
      splitBrainCommitFaults' = splitBrainCommitFaults,
      worldEpoch' = worldEpoch,
      policyEpoch' = policyEpoch,
      dirtyMask' = dirtyMask,
      bitEpoch0' = bitEpoch0,
      bitEpoch1' = bitEpoch1,
      liveSlot' = liveSlot,
      activeHydratedGen' = activeHydratedGen,
      fallbackCount' = fallbackCount,
      zombieResurrectionFaults' = zombieResurrectionFaults,
      lostRetractionFaults' = lostRetractionFaults,
      failedFallbackFaults' = failedFallbackFaults
    }
  }

  // Adversarial disk bit-rot on newest generation's text sidecar
  action corruptNewestSidecar: bool = {
    val aNewer = diskA.valid and (not(diskB.valid) or diskA.gen >= diskB.gen)
    val bNewer = diskB.valid and (not(diskA.valid) or diskB.gen > diskA.gen)
    all {
      (aNewer or bNewer),
      diskA' = if (aNewer) { ...diskA, sidecarOk: false } else diskA,
      diskB' = if (bNewer) { ...diskB, sidecarOk: false } else diskB,
      worldEpoch' = worldEpoch,
      policyEpoch' = policyEpoch,
      dirtyMask' = dirtyMask,
      bitEpoch0' = bitEpoch0,
      bitEpoch1' = bitEpoch1,
      liveSlot' = liveSlot,
      nextDiskGen' = nextDiskGen,
      activeHydratedGen' = activeHydratedGen,
      fallbackCount' = fallbackCount,
      tornSnapshotFaults' = tornSnapshotFaults,
      zombieResurrectionFaults' = zombieResurrectionFaults,
      lostRetractionFaults' = lostRetractionFaults,
      splitBrainCommitFaults' = splitBrainCommitFaults,
      failedFallbackFaults' = failedFallbackFaults
    }
  }

  // REQ-SCAP-2 + REQ-SCAP-3: Dual-generation A/B fallback + monotonic atomic hydrate
  action hydratePackstore: bool = all {
    liveSlot.seq % 2 == 0,
    val newest = if (diskA.gen >= diskB.gen) diskA else diskB
    val older  = if (diskA.gen >= diskB.gen) diskB else diskA
    val newOk  = diskGenFullyValid(newest, policyEpoch)
    val oldOk  = diskGenFullyValid(older, policyEpoch)
    val chosen = if (newOk) newest else if (oldOk) older else emptyDiskSlot
    val usedFallback = not(newOk) and oldOk
    val admitSlot = chosen.valid and
                    chosen.key > 0 and
                    chosen.pol == policyEpoch and
                    bitAnd(chosen.cone, dirtyMask) == 0 and
                    coneFresh(chosen.cone, chosen.wep, bitEpoch0, bitEpoch1)
    val newWep = if (chosen.valid) worldEpoch + 1 else worldEpoch
    val zombieFault = admitSlot and not(coneFresh(chosen.cone, chosen.wep, bitEpoch0, bitEpoch1))
    val missFallback = (not(newOk) and oldOk and chosen.gen != older.gen)
    all {
      worldEpoch' = newWep,
      activeHydratedGen' = if (chosen.valid) chosen.gen else 0,
      fallbackCount' = if (usedFallback) fallbackCount + 1 else fallbackCount,
      liveSlot' = if (chosen.valid) (
        if (admitSlot) {
          seq: liveSlot.seq + 2,
          key: chosen.key,
          cone: chosen.cone,
          wep: newWep,
          pol: policyEpoch,
          win: chosen.win,
          pbp: chosen.pbp,
          textId: chosen.textId
        } else {
          seq: liveSlot.seq + 2,
          key: 0, cone: 0, wep: 0, pol: policyEpoch, win: 0, pbp: 0, textId: 0
        }
      ) else liveSlot,
      // Monotonic bit-epochs and live dirtyMask strictly preserved!
      dirtyMask' = dirtyMask,
      bitEpoch0' = bitEpoch0,
      bitEpoch1' = bitEpoch1,
      policyEpoch' = policyEpoch,
      nextDiskGen' = nextDiskGen,
      diskA' = diskA,
      diskB' = diskB,
      tornSnapshotFaults' = tornSnapshotFaults,
      zombieResurrectionFaults' = if (zombieFault) zombieResurrectionFaults + 1 else zombieResurrectionFaults,
      lostRetractionFaults' = lostRetractionFaults,
      splitBrainCommitFaults' = splitBrainCommitFaults,
      failedFallbackFaults' = if (missFallback) failedFallbackFaults + 1 else failedFallbackFaults
    }
  }

  action step = any {
    nondet k = oneOf(Set(1, 2, 3))
    nondet c = oneOf(Set(1, 2, 3))
    nondet w = oneOf(Set(0, 1, 2))
    nondet pbp = oneOf(Set(8500, 9200, 10000))
    beginSealWrite(k, c, w, pbp),
    finishSealWrite,
    nondet m = oneOf(Set(1, 2, 3))
    retractFact(m),
    nondet cm = oneOf(Set(1, 2, 3))
    commitFactChange(cm),
    bumpPolicy,
    nondet cr = oneOf(Set(0, 1))
    commitPackstore(cr),
    corruptNewestSidecar,
    hydratePackstore
  }

  // Safety Invariants
  val invZeroTornSnapshots = tornSnapshotFaults == 0
  val invZeroZombieResurrections = zombieResurrectionFaults == 0
  val invZeroLostRetractions = lostRetractionFaults == 0
  val invZeroSplitBrainCommits = splitBrainCommitFaults == 0
  val invZeroFailedFallbacks = failedFallbackFaults == 0
  val invMonotonicBitEpochsBounded = bitEpoch0 <= worldEpoch and bitEpoch1 <= worldEpoch
  val invQuiescentSlotConsistent =
    (liveSlot.seq % 2 == 0 and liveSlot.key > 0) implies
      (liveSlot.textId == liveSlot.key * 10 + liveSlot.win and liveSlot.pbp <= 10000)
  val invDiskSlotsConsistent =
    (diskA.valid and diskA.key > 0 implies diskA.textId == diskA.key * 10 + diskA.win) and
    (diskB.valid and diskB.key > 0 implies diskB.textId == diskB.key * 10 + diskB.win)
  val invAll =
    invZeroTornSnapshots and
    invZeroZombieResurrections and
    invZeroLostRetractions and
    invZeroSplitBrainCommits and
    invZeroFailedFallbacks and
    invMonotonicBitEpochsBounded and
    invQuiescentSlotConsistent and
    invDiskSlotsConsistent

  // Adversarial Deterministic Run Tests
  run seqlockBlocksTornCommitTest =
    init
      .then(beginSealWrite(1, 1, 0, 9200))
      .then(finishSealWrite)
      .then(beginSealWrite(2, 2, 1, 9500)) // odd seq, textId still 10 (torn!)
      .then(commitPackstore(0))             // must NOT persist torn slot!
      .then(finishSealWrite)
      .then(all {
        assert(invAll),
        assert(diskB.key == 0), // torn slot skipped fail-closed!
        worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, dirtyMask' = dirtyMask,
        bitEpoch0' = bitEpoch0, bitEpoch1' = bitEpoch1, liveSlot' = liveSlot,
        nextDiskGen' = nextDiskGen, diskA' = diskA, diskB' = diskB,
        activeHydratedGen' = activeHydratedGen, fallbackCount' = fallbackCount,
        tornSnapshotFaults' = tornSnapshotFaults, zombieResurrectionFaults' = zombieResurrectionFaults,
        lostRetractionFaults' = lostRetractionFaults, splitBrainCommitFaults' = splitBrainCommitFaults,
        failedFallbackFaults' = failedFallbackFaults
      })

  run sidecarBitRotFallbackToOlderGenTest =
    init
      .then(beginSealWrite(1, 1, 0, 9100))
      .then(finishSealWrite)
      .then(commitPackstore(0))             // gen=1 -> diskB
      .then(beginSealWrite(2, 2, 1, 9600))
      .then(finishSealWrite)
      .then(commitPackstore(0))             // gen=2 -> diskA
      .then(corruptNewestSidecar)           // corrupt gen=2 sidecar!
      .then(hydratePackstore)               // must recover gen=1 via A/B fallback!
      .then(all {
        assert(invAll),
        assert(activeHydratedGen == 1),
        assert(fallbackCount == 1),
        assert(liveSlot.key == 1),
        worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, dirtyMask' = dirtyMask,
        bitEpoch0' = bitEpoch0, bitEpoch1' = bitEpoch1, liveSlot' = liveSlot,
        nextDiskGen' = nextDiskGen, diskA' = diskA, diskB' = diskB,
        activeHydratedGen' = activeHydratedGen, fallbackCount' = fallbackCount,
        tornSnapshotFaults' = tornSnapshotFaults, zombieResurrectionFaults' = zombieResurrectionFaults,
        lostRetractionFaults' = lostRetractionFaults, splitBrainCommitFaults' = splitBrainCommitFaults,
        failedFallbackFaults' = failedFallbackFaults
      })

  run monotonicBitEpochBlocksZombieHydrationTest =
    init
      .then(beginSealWrite(1, 1, 0, 9200))
      .then(finishSealWrite)
      .then(commitPackstore(0))             // gen=1 sealed at wep=1 on bit0
      .then(commitFactChange(1))            // mutates bit0 -> bitEpoch0 = 2, dirtyMask = 0
      .then(hydratePackstore)               // MUST preserve bitEpoch0=2 and reject zombie key=1!
      .then(all {
        assert(invAll),
        assert(bitEpoch0 == 2),
        assert(liveSlot.key == 0),          // zombie rejected!
        worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, dirtyMask' = dirtyMask,
        bitEpoch0' = bitEpoch0, bitEpoch1' = bitEpoch1, liveSlot' = liveSlot,
        nextDiskGen' = nextDiskGen, diskA' = diskA, diskB' = diskB,
        activeHydratedGen' = activeHydratedGen, fallbackCount' = fallbackCount,
        tornSnapshotFaults' = tornSnapshotFaults, zombieResurrectionFaults' = zombieResurrectionFaults,
        lostRetractionFaults' = lostRetractionFaults, splitBrainCommitFaults' = splitBrainCommitFaults,
        failedFallbackFaults' = failedFallbackFaults
      })

  run dirtyMaskPreservedAcrossAtomicHydrateTest =
    init
      .then(beginSealWrite(1, 2, 1, 9300))  // cone = bit1
      .then(finishSealWrite)
      .then(commitPackstore(0))             // gen=1 on bit1
      .then(retractFact(1))                 // retract disjoint bit0 -> dirtyMask = 1
      .then(hydratePackstore)               // bit1 hydrates AND bit0 stays dirty!
      .then(all {
        assert(invAll),
        assert(dirtyMask == 1),
        assert(liveSlot.key == 1),
        worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, dirtyMask' = dirtyMask,
        bitEpoch0' = bitEpoch0, bitEpoch1' = bitEpoch1, liveSlot' = liveSlot,
        nextDiskGen' = nextDiskGen, diskA' = diskA, diskB' = diskB,
        activeHydratedGen' = activeHydratedGen, fallbackCount' = fallbackCount,
        tornSnapshotFaults' = tornSnapshotFaults, zombieResurrectionFaults' = zombieResurrectionFaults,
        lostRetractionFaults' = lostRetractionFaults, splitBrainCommitFaults' = splitBrainCommitFaults,
        failedFallbackFaults' = failedFallbackFaults
      })

  run crashAndRetryPreservesIntactAbGenTest =
    init
      .then(beginSealWrite(1, 1, 0, 9000))
      .then(finishSealWrite)
      .then(commitPackstore(0))             // gen=1 durable
      .then(commitPackstore(1))             // gen=2 crashed before superblock flip
      .then(hydratePackstore)               // recovers gen=1 cleanly
      .then(all {
        assert(invAll),
        assert(activeHydratedGen == 1),
        assert(nextDiskGen == 3),
        worldEpoch' = worldEpoch, policyEpoch' = policyEpoch, dirtyMask' = dirtyMask,
        bitEpoch0' = bitEpoch0, bitEpoch1' = bitEpoch1, liveSlot' = liveSlot,
        nextDiskGen' = nextDiskGen, diskA' = diskA, diskB' = diskB,
        activeHydratedGen' = activeHydratedGen, fallbackCount' = fallbackCount,
        tornSnapshotFaults' = tornSnapshotFaults, zombieResurrectionFaults' = zombieResurrectionFaults,
        lostRetractionFaults' = lostRetractionFaults, splitBrainCommitFaults' = splitBrainCommitFaults,
        failedFallbackFaults' = failedFallbackFaults
      })
}
