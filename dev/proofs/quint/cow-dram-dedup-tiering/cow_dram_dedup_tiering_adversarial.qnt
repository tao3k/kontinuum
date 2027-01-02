// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial Fault-Injection Suite for Quint Spec #21 (`cow_dram_dedup_tiering`):
//   - 1 clean end-to-end COW-dedup offload + COW-reconvergent restore + write-split + drain/trim trace
//   - 7 independent fault-injection mutants proving every safety & dedup invariant catches its bug.

module cow_dram_dedup_tiering_adversarial {
  import cow_dram_dedup_tiering.* from "./cow_dram_dedup_tiering"

  // Clean multi-sibling lifecycle:
  //   1. Admit root S1 (HBM slabs 1,2) & COW-fork sibling S2 sharing slab 1 (HBM slabs 1,3).
  //   2. Offload S1 -> allocates DRAM slots 1,2 (links HBM 1 <-> DRAM 1; HBM 1 still live via S2!).
  //   3. Offload S2 -> DEDUPLICATES HBM 1 onto DRAM 1 in O(1) (0 extra DRAM slot, 0 memcpy!);
  //      only allocates DRAM slot 3 for S2's private slab 3! Total DRAM = 3 (not 4!).
  //      All HBM slabs reach refcount 0!
  //   4. Restore S1 -> copies DRAM 1 -> HBM 4, DRAM 2 -> HBM 5; publishes DRAM 1 <-> HBM 4!
  //   5. Restore S2 -> RECONVERGES DRAM 1 onto live HBM 4 in O(1) (0 extra HBM slab, 0 memcpy!),
  //      only copies private DRAM 3 -> HBM 1! Both S1 & S2 share HBM 4 (`hbmRef[4] == 2`)!
  //   6. Mutate S1's shared block 0 -> COW write-split onto HBM 2 (S2's block 0 untouched!).
  //   7. Mutate S1's private block 1 -> in-place write bumps hbmGen[5] and breaks stale alias!
  //   8. Release S1 & S2 -> 0 HBM live, 0 DRAM live -> trimIdleDramPool -> 0 allocated DRAM!
  run cleanCowDedupReconvergeWriteSplitTrimTest =
    init
      .then(growDramPoolSlot(1))
      .then(growDramPoolSlot(2))
      .then(growDramPoolSlot(3))
      .then(admitRootInHbm(1, 1, 2))
      .then(cowForkSiblingInHbm(1, 2, 3))
      .then(offloadCowDedup(1, 1, 2))
      .then(all { assert(invAll), assert(hbmRef.get(1) == 1), assert(hbmToDram.get(1) == 1),
                  offloadCowDedup(2, 4, 3) })
      .then(all { assert(invAll), assert(dedupOffloadHits == 1),
                  assert(seqDramSlots.get(1).get(0) == seqDramSlots.get(2).get(0)),
                  assert(dramSlotRef.get(1) == 2), assert(hbmRef.get(1) == 0),
                  startCowReconvergentRestore(1, 4, 5) })
      .then(all { assert(invAll), completeCowReconvergentRestore(1) })
      .then(all { assert(invAll), assert(dramToHbm.get(1) == 4),
                  startCowReconvergentRestore(2, 2, 1) })
      .then(all { assert(invAll), assert(reconvergeRestoreHits == 1),
                  completeCowReconvergentRestore(2) })
      .then(all { assert(invAll),
                  assert(seqHbmBlocks.get(1).get(0) == 4),
                  assert(seqHbmBlocks.get(2).get(0) == 4),
                  assert(hbmRef.get(4) == 2),
                  mutateInHbmWithCowWriteSplit(1, 0, 2) })
      .then(all { assert(invAll),
                  assert(seqHbmBlocks.get(1).get(0) == 2),
                  assert(seqHbmBlocks.get(2).get(0) == 4),
                  assert(hbmVal.get(4) == seqExpectedVal.get(2).get(0)),
                  mutateInHbmWithCowWriteSplit(1, 1, 3) })
      .then(all { assert(invAll), releaseHbmSeq(1) })
      .then(all { assert(invAll), releaseHbmSeq(2) })
      .then(all { assert(invAll), trimIdleDramPool })
      .then(all { assert(invAll), assert(dramAllocated.size() == 0),
                  hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
                  hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
                  dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef,
                  dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
                  seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
                  seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
                  seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
                  nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
                  reconvergeRestoreHits' = reconvergeRestoreHits,
                  duplicateSharedDramViolations' = duplicateSharedDramViolations,
                  shatteredRestoreViolations' = shatteredRestoreViolations,
                  prematureReconvergeViolations' = prematureReconvergeViolations,
                  trimWhileLiveViolations' = trimWhileLiveViolations,
                  parityViolations' = parityViolations })

  // Mutant 1: Flat offload ignores `hbmToDram[b0]` and allocates a duplicate DRAM slot for shared prefix!
  action buggyDuplicateSharedDramOffload(s: int, d0: int, d1: int): bool = all {
    s.in(SEQS), seqTier.get(s) == "hbm",
    val b0 = seqHbmBlocks.get(s).get(0)
    all {
      hbmToDram.get(b0) != 0,
      duplicateSharedDramViolations' = duplicateSharedDramViolations + 1,
      dramSlotRef' = dramSlotRef.set(d0, dramSlotRef.get(d0) + 1).set(d1, dramSlotRef.get(d1) + 1),
      dramVal' = dramVal.set(d0, hbmVal.get(b0)).set(d1, hbmVal.get(seqHbmBlocks.get(s).get(1))),
      seqTier' = seqTier.set(s, "dram"),
      seqDramSlots' = seqDramSlots.set(s, Map(0 -> d0, 1 -> d1)),
      seqHbmBlocks' = seqHbmBlocks.set(s, emptyIdxMap),
      hbmRef' = hbmRef.set(b0, hbmRef.get(b0) - 1).set(seqHbmBlocks.get(s).get(1), 0),
      hbmGen' = hbmGen, hbmVal' = hbmVal, hbmCopyPending' = hbmCopyPending,
      hbmToDram' = hbmToDram, dramAllocated' = dramAllocated,
      dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
      seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
      seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
      nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
      reconvergeRestoreHits' = reconvergeRestoreHits,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = parityViolations,
    }
  }

  run mutant1DuplicateSharedDramOffloadTest =
    init
      .then(growDramPoolSlot(1)).then(growDramPoolSlot(2))
      .then(growDramPoolSlot(3)).then(growDramPoolSlot(4))
      .then(admitRootInHbm(1, 1, 2))
      .then(cowForkSiblingInHbm(1, 2, 3))
      .then(offloadCowDedup(1, 1, 2))
      .then(buggyDuplicateSharedDramOffload(2, 3, 4))
      .then(all { assert(not(invNoDuplicateSharedDramCopy)), assert(not(invAll)),
                  hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
                  hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
                  dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef,
                  dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
                  seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
                  seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
                  seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
                  nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
                  reconvergeRestoreHits' = reconvergeRestoreHits,
                  duplicateSharedDramViolations' = duplicateSharedDramViolations,
                  shatteredRestoreViolations' = shatteredRestoreViolations,
                  prematureReconvergeViolations' = prematureReconvergeViolations,
                  trimWhileLiveViolations' = trimWhileLiveViolations,
                  parityViolations' = parityViolations })

  // Mutant 2: Shattered restore ignores live `dramToHbm[s0]` and allocates duplicate unshared HBM slab!
  action buggyShatteredRestore(s: int): bool = all {
    s.in(SEQS), seqTier.get(s) == "dram",
    dramToHbm.get(seqDramSlots.get(s).get(0)) != 0,
    shatteredRestoreViolations' = shatteredRestoreViolations + 1,
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
    hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
    dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef,
    dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
    seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
    seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
    nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
    reconvergeRestoreHits' = reconvergeRestoreHits,
    duplicateSharedDramViolations' = duplicateSharedDramViolations,
    prematureReconvergeViolations' = prematureReconvergeViolations,
    trimWhileLiveViolations' = trimWhileLiveViolations,
    parityViolations' = parityViolations,
  }

  run mutant2ShatteredNonReconvergentRestoreTest =
    init
      .then(growDramPoolSlot(1)).then(growDramPoolSlot(2)).then(growDramPoolSlot(3))
      .then(admitRootInHbm(1, 1, 2))
      .then(cowForkSiblingInHbm(1, 2, 3))
      .then(offloadCowDedup(1, 1, 2))
      .then(offloadCowDedup(2, 4, 3))
      .then(startCowReconvergentRestore(1, 4, 5))
      .then(completeCowReconvergentRestore(1))
      .then(buggyShatteredRestore(2))
      .then(all { assert(not(invCowReconvergentRestorePreservesSharing)), assert(not(invAll)),
                  hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
                  hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
                  dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef,
                  dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
                  seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
                  seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
                  seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
                  nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
                  reconvergeRestoreHits' = reconvergeRestoreHits,
                  duplicateSharedDramViolations' = duplicateSharedDramViolations,
                  shatteredRestoreViolations' = shatteredRestoreViolations,
                  prematureReconvergeViolations' = prematureReconvergeViolations,
                  trimWhileLiveViolations' = trimWhileLiveViolations,
                  parityViolations' = parityViolations })

  // Mutant 3: In-place write to sole-owner HBM slab forgets to bump `hbmGen` / unlink `hbmToDram`!
  action buggyInPlaceWriteForgetsUnlink(s: int, idx: int): bool = all {
    s.in(SEQS), seqTier.get(s) == "hbm",
    val bid = seqHbmBlocks.get(s).get(idx)
    all {
      hbmRef.get(bid) == 1,
      hbmToDram.get(bid) != 0,
      hbmVal' = hbmVal.set(bid, nextVal), // Overwrites HBM bytes while DRAM still linked with old value!
      seqExpectedVal' = seqExpectedVal.set(s, seqExpectedVal.get(s).set(idx, nextVal)),
      nextVal' = nextVal + 1,
      hbmRef' = hbmRef, hbmGen' = hbmGen, hbmCopyPending' = hbmCopyPending,
      hbmToDram' = hbmToDram, dramAllocated' = dramAllocated,
      dramSlotRef' = dramSlotRef, dramVal' = dramVal,
      dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
      seqCopying' = seqCopying, seqReservedHbm' = seqReservedHbm,
      seqReconverged' = seqReconverged, dedupOffloadHits' = dedupOffloadHits,
      reconvergeRestoreHits' = reconvergeRestoreHits,
      duplicateSharedDramViolations' = duplicateSharedDramViolations,
      shatteredRestoreViolations' = shatteredRestoreViolations,
      prematureReconvergeViolations' = prematureReconvergeViolations,
      trimWhileLiveViolations' = trimWhileLiveViolations,
      parityViolations' = parityViolations,
    }
  }

  run mutant3InPlaceWriteStaleDramAliasTest =
    init
      .then(growDramPoolSlot(1)).then(growDramPoolSlot(2))
      .then(admitRootInHbm(1, 1, 2))
      .then(cowForkSiblingInHbm(1, 2, 3))
      .then(offloadCowDedup(1, 1, 2))
      .then(buggyInPlaceWriteForgetsUnlink(2, 0))
      .then(all { assert(not(invWriteSplitBreaksStaleDramAlias)), assert(not(invAll)),
                  hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
                  hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
                  dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef,
                  dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
                  seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
                  seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
                  seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
                  nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
                  reconvergeRestoreHits' = reconvergeRestoreHits,
                  duplicateSharedDramViolations' = duplicateSharedDramViolations,
                  shatteredRestoreViolations' = shatteredRestoreViolations,
                  prematureReconvergeViolations' = prematureReconvergeViolations,
                  trimWhileLiveViolations' = trimWhileLiveViolations,
                  parityViolations' = parityViolations })

  // Mutant 4: Premature Stage-1 link publication lets sibling B reconverge onto half-copied HBM slab!
  action buggyPrematureStage1Reconverge(s: int, unfinishedBid: int): bool = all {
    s.in(SEQS), hbmCopyPending.get(unfinishedBid),
    prematureReconvergeViolations' = prematureReconvergeViolations + 1,
    hbmRef' = hbmRef.set(unfinishedBid, hbmRef.get(unfinishedBid) + 1),
    hbmGen' = hbmGen, hbmVal' = hbmVal, hbmCopyPending' = hbmCopyPending,
    hbmToDram' = hbmToDram, dramAllocated' = dramAllocated,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal,
    dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
    seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
    seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
    nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
    reconvergeRestoreHits' = reconvergeRestoreHits,
    duplicateSharedDramViolations' = duplicateSharedDramViolations,
    shatteredRestoreViolations' = shatteredRestoreViolations,
    trimWhileLiveViolations' = trimWhileLiveViolations,
    parityViolations' = parityViolations,
  }

  run mutant4PrematureStage1UnfinishedReconvergeTest =
    init
      .then(growDramPoolSlot(1)).then(growDramPoolSlot(2)).then(growDramPoolSlot(3))
      .then(admitRootInHbm(1, 1, 2))
      .then(cowForkSiblingInHbm(1, 2, 3))
      .then(offloadCowDedup(1, 1, 2))
      .then(offloadCowDedup(2, 4, 3))
      .then(startCowReconvergentRestore(1, 4, 5))
      .then(buggyPrematureStage1Reconverge(2, 4))
      .then(all { assert(not(invNoPrematureUnfinishedReconverge)), assert(not(invAll)),
                  hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
                  hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
                  dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef,
                  dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
                  seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
                  seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
                  seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
                  nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
                  reconvergeRestoreHits' = reconvergeRestoreHits,
                  duplicateSharedDramViolations' = duplicateSharedDramViolations,
                  shatteredRestoreViolations' = shatteredRestoreViolations,
                  prematureReconvergeViolations' = prematureReconvergeViolations,
                  trimWhileLiveViolations' = trimWhileLiveViolations,
                  parityViolations' = parityViolations })

  // Mutant 5: Premature DRAM slot free drops refcount to 0 while sibling 2 still references slot 1!
  action buggyPrematureDramFree(sid: int): bool = all {
    dramSlotRef.get(sid) > 1,
    dramSlotRef' = dramSlotRef.set(sid, 0),
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
    hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
    dramAllocated' = dramAllocated, dramVal' = dramVal,
    dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
    seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
    seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
    nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
    reconvergeRestoreHits' = reconvergeRestoreHits,
    duplicateSharedDramViolations' = duplicateSharedDramViolations,
    shatteredRestoreViolations' = shatteredRestoreViolations,
    prematureReconvergeViolations' = prematureReconvergeViolations,
    trimWhileLiveViolations' = trimWhileLiveViolations,
    parityViolations' = parityViolations,
  }

  run mutant5PrematureSharedDramFreeTest =
    init
      .then(growDramPoolSlot(1)).then(growDramPoolSlot(2)).then(growDramPoolSlot(3))
      .then(admitRootInHbm(1, 1, 2))
      .then(cowForkSiblingInHbm(1, 2, 3))
      .then(offloadCowDedup(1, 1, 2))
      .then(offloadCowDedup(2, 4, 3))
      .then(buggyPrematureDramFree(1))
      .then(all { assert(not(invExactHbmAndDramRefcountConservation)), assert(not(invAll)),
                  hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
                  hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
                  dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef,
                  dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
                  seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
                  seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
                  seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
                  nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
                  reconvergeRestoreHits' = reconvergeRestoreHits,
                  duplicateSharedDramViolations' = duplicateSharedDramViolations,
                  shatteredRestoreViolations' = shatteredRestoreViolations,
                  prematureReconvergeViolations' = prematureReconvergeViolations,
                  trimWhileLiveViolations' = trimWhileLiveViolations,
                  parityViolations' = parityViolations })

  // Mutant 6: Unsafe trim frees DRAM chunks while `dramSlotRef > 0`!
  action buggyTrimWhileLive: bool = all {
    DRAM_SLOTS.exists(d => dramSlotRef.get(d) > 0),
    dramAllocated' = Set(),
    trimWhileLiveViolations' = trimWhileLiveViolations + 1,
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
    hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal,
    dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
    seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
    seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
    nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
    reconvergeRestoreHits' = reconvergeRestoreHits,
    duplicateSharedDramViolations' = duplicateSharedDramViolations,
    shatteredRestoreViolations' = shatteredRestoreViolations,
    prematureReconvergeViolations' = prematureReconvergeViolations,
    parityViolations' = parityViolations,
  }

  run mutant6TrimWhileDramLiveTest =
    init
      .then(growDramPoolSlot(1)).then(growDramPoolSlot(2))
      .then(admitRootInHbm(1, 1, 2))
      .then(offloadCowDedup(1, 1, 2))
      .then(buggyTrimWhileLive)
      .then(all { assert(not(invNoDramSlotUafOrDoubleAlloc)), assert(not(invAll)),
                  hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
                  hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
                  dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef,
                  dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
                  seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
                  seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
                  seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
                  nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
                  reconvergeRestoreHits' = reconvergeRestoreHits,
                  duplicateSharedDramViolations' = duplicateSharedDramViolations,
                  shatteredRestoreViolations' = shatteredRestoreViolations,
                  prematureReconvergeViolations' = prematureReconvergeViolations,
                  trimWhileLiveViolations' = trimWhileLiveViolations,
                  parityViolations' = parityViolations })

  // Mutant 7: ABA slab reuse without generation increment leaves stale `dramToHbm` pointing to overwritten HBM slab!
  action buggyAbaReuseStaleLink(bid: int, sid: int): bool = all {
    dramSlotRef.get(sid) > 0,
    hbmRef.get(bid) == 0,
    hbmRef' = hbmRef.set(bid, 1),
    hbmVal' = hbmVal.set(bid, nextVal), // Different tenant's payload without bumping hbmGen!
    dramToHbm' = dramToHbm.set(sid, bid),
    dramToHbmGen' = dramToHbmGen.set(sid, hbmGen.get(bid)),
    nextVal' = nextVal + 1,
    hbmGen' = hbmGen, hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
    dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef, dramVal' = dramVal,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
    seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
    seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
    dedupOffloadHits' = dedupOffloadHits, reconvergeRestoreHits' = reconvergeRestoreHits,
    duplicateSharedDramViolations' = duplicateSharedDramViolations,
    shatteredRestoreViolations' = shatteredRestoreViolations,
    prematureReconvergeViolations' = prematureReconvergeViolations,
    trimWhileLiveViolations' = trimWhileLiveViolations,
    parityViolations' = parityViolations,
  }

  run mutant7AbaSlabReuseStaleLinkTest =
    init
      .then(growDramPoolSlot(1)).then(growDramPoolSlot(2))
      .then(admitRootInHbm(1, 1, 2))
      .then(offloadCowDedup(1, 1, 2))
      .then(buggyAbaReuseStaleLink(1, 1))
      .then(all { assert(not(invWriteSplitBreaksStaleDramAlias)), assert(not(invAll)),
                  hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal,
                  hbmCopyPending' = hbmCopyPending, hbmToDram' = hbmToDram,
                  dramAllocated' = dramAllocated, dramSlotRef' = dramSlotRef,
                  dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
                  seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots,
                  seqExpectedVal' = seqExpectedVal, seqCopying' = seqCopying,
                  seqReservedHbm' = seqReservedHbm, seqReconverged' = seqReconverged,
                  nextVal' = nextVal, dedupOffloadHits' = dedupOffloadHits,
                  reconvergeRestoreHits' = reconvergeRestoreHits,
                  duplicateSharedDramViolations' = duplicateSharedDramViolations,
                  shatteredRestoreViolations' = shatteredRestoreViolations,
                  prematureReconvergeViolations' = prematureReconvergeViolations,
                  trimWhileLiveViolations' = trimWhileLiveViolations,
                  parityViolations' = parityViolations })
}
