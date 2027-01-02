// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial Negative-Control Mutants for Quint Spec #23 (ADR-0013 Stage 3A):
// Verifies that all 8 invariants catch concrete sliced-tiering & victim-ITL defects.

module sliced_pipelined_kv_tiering_adversarial {
  import sliced_pipelined_kv_tiering.* from "./sliced_pipelined_kv_tiering"

  // Mutant 1: Premature restore commit before final slice (`cursor < N_BLOCKS`).
  action mutantPrematureCommitRestore(s: int): bool = all {
    s.in(SEQS),
    seqTier.get(s) == "dram",
    seqRstState.get(s) == 1,
    seqRstCursor.get(s) < N_BLOCKS,
    seqTier' = seqTier.set(s, "hbm"),
    seqHbmBlocks' = seqHbmBlocks.set(s, seqRstStagingHbm.get(s)),
    seqDramSlots' = seqDramSlots.set(s, emptyIdxMap),
    seqRstState' = seqRstState.set(s, 0),
    seqRstCursor' = seqRstCursor.set(s, 0),
    seqRstStagingHbm' = seqRstStagingHbm.set(s, emptyIdxMap),
    seqRstReconverged' = seqRstReconverged.set(s, emptyBoolMap),
    prematureCommitViolations' = prematureCommitViolations + 1,
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqExpectedVal' = seqExpectedVal,
    seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
    seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
    victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
    lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
    lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
    slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
    slicedAborts' = slicedAborts, prematureMirrorViolations' = prematureMirrorViolations,
    itlViolationCount' = itlViolationCount,
  }

  // Mutant 2: Premature `dramToHbm` mirror publish before slice copy completes.
  action mutantPrematureMirrorOffload(s: int): bool = all {
    s.in(SEQS),
    seqOffState.get(s) == 1,
    seqOffCursor.get(s) == 0,
    val d0 = seqOffStagingDram.get(s).get(0)
    val b0 = seqHbmBlocks.get(s).get(0)
    all {
      seqOffNeedCopy.get(s).get(0),
      dramToHbm' = dramToHbm.set(d0, b0),
      prematureMirrorViolations' = prematureMirrorViolations + 1,
      hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
      dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbmGen' = dramToHbmGen,
      seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
      seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
      seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
      seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
      seqRstReconverged' = seqRstReconverged,
      victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
      lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
      lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
      slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
      slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
      itlViolationCount' = itlViolationCount,
    }
  }

  // Mutant 3: Leaky mid-slice offload abort (forgets to decrement `dramSlotRef`).
  action mutantLeakyAbortOffload(s: int): bool = all {
    s.in(SEQS),
    seqOffState.get(s) == 1,
    seqOffState' = seqOffState.set(s, 0),
    seqOffCursor' = seqOffCursor.set(s, 0),
    seqOffStagingDram' = seqOffStagingDram.set(s, emptyIdxMap),
    seqOffNeedCopy' = seqOffNeedCopy.set(s, emptyBoolMap),
    seqOffSavedGen' = seqOffSavedGen.set(s, emptyIdxMap),
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
    seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
    seqRstReconverged' = seqRstReconverged,
    victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
    lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
    lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
    slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
    slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
    prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
  }

  // Mutant 4: Leaky mid-slice restore abort (forgets to decrement `hbmRef`).
  action mutantLeakyAbortRestore(s: int): bool = all {
    s.in(SEQS),
    seqRstState.get(s) == 1,
    seqRstState' = seqRstState.set(s, 0),
    seqRstCursor' = seqRstCursor.set(s, 0),
    seqRstStagingHbm' = seqRstStagingHbm.set(s, emptyIdxMap),
    seqRstReconverged' = seqRstReconverged.set(s, emptyBoolMap),
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
    seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
    seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
    victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
    lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
    lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
    slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
    slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
    prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
  }

  // Mutant 5: Unbounded monolithic 4-slab transfer while streaming victim is active.
  action mutantMonolithicBurstUnderVictim: bool = all {
    victimActive,
    lastWaveSliceBlks' = N_BLOCKS,
    lastWavePrefillRows' = 0,
    lastWaveSpecDrafts' = 0,
    lastWaveItlCost' = DECODE_BASE + SLICE_COST_PER_BLK * N_BLOCKS,
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
    seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
    seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
    seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
    seqRstReconverged' = seqRstReconverged,
    victimActive' = victimActive, nextVal' = nextVal,
    slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
    slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
    prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
  }

  // Mutant 6: Launching speculative drafts on top of overlapped prefill while victim is active.
  action mutantOverlappedSpecBurstUnderVictim: bool = all {
    victimActive,
    lastWaveSliceBlks' = 0,
    lastWavePrefillRows' = PF_SLICE_MAX,
    lastWaveSpecDrafts' = 3,
    lastWaveItlCost' = DECODE_BASE + PF_COST_PER_ROW * PF_SLICE_MAX + SPEC_COST_PER_DRAFT * 3,
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
    seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
    seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
    seqRstState' = seqRstState, seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm,
    seqRstReconverged' = seqRstReconverged,
    victimActive' = victimActive, nextVal' = nextVal,
    slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
    slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
    prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
  }

  // Mutant 7: Advancing slice cursor without copying non-reconverged slab payload.
  action mutantSkipCopyOnSlice(s: int): bool = all {
    s.in(SEQS),
    seqRstState.get(s) == 1,
    seqRstCursor.get(s) == 0,
    not(seqRstReconverged.get(s).get(0)),
    seqRstCursor' = seqRstCursor.set(s, 2),
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
    seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
    seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
    seqRstState' = seqRstState, seqRstStagingHbm' = seqRstStagingHbm, seqRstReconverged' = seqRstReconverged,
    victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
    lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
    lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
    slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
    slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
    prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
  }

  // Mutant 8: Concurrent offload + restore active simultaneously on one sequence.
  action mutantConcurrentOffloadAndRestore(s: int): bool = all {
    s.in(SEQS),
    seqOffState.get(s) == 1,
    seqRstState' = seqRstState.set(s, 1),
    hbmRef' = hbmRef, hbmGen' = hbmGen, hbmVal' = hbmVal, hbmToDram' = hbmToDram,
    dramSlotRef' = dramSlotRef, dramVal' = dramVal, dramToHbm' = dramToHbm, dramToHbmGen' = dramToHbmGen,
    seqTier' = seqTier, seqHbmBlocks' = seqHbmBlocks, seqDramSlots' = seqDramSlots, seqExpectedVal' = seqExpectedVal,
    seqOffState' = seqOffState, seqOffCursor' = seqOffCursor, seqOffStagingDram' = seqOffStagingDram,
    seqOffNeedCopy' = seqOffNeedCopy, seqOffSavedGen' = seqOffSavedGen,
    seqRstCursor' = seqRstCursor, seqRstStagingHbm' = seqRstStagingHbm, seqRstReconverged' = seqRstReconverged,
    victimActive' = victimActive, lastWaveSliceBlks' = lastWaveSliceBlks,
    lastWavePrefillRows' = lastWavePrefillRows, lastWaveSpecDrafts' = lastWaveSpecDrafts,
    lastWaveItlCost' = lastWaveItlCost, nextVal' = nextVal,
    slicedOffCommits' = slicedOffCommits, slicedRstCommits' = slicedRstCommits,
    slicedAborts' = slicedAborts, prematureCommitViolations' = prematureCommitViolations,
    prematureMirrorViolations' = prematureMirrorViolations, itlViolationCount' = itlViolationCount,
  }

  // ==================== 8 ADVERSARIAL TESTS ====================

  run testMutant1PrematureCommitCaught =
    init
      .then(admitRootInHbm(1, 1, 2, 3, 4))
      .then(beginSlicedOffload(1, 1, 2, 3, 4))
      .then(stepSlicedOffload(1))
      .then(stepSlicedOffload(1))
      .then(commitSlicedOffload(1))
      .then(beginSlicedRestore(1, 5, 6, 7, 8))
      .then(stepSlicedRestore(1))
      .then(mutantPrematureCommitRestore(1))
      .expect(not(invCopiedPrefixBitExact) and not(invNoViolations))

  run testMutant2PrematureMirrorCaught =
    init
      .then(admitRootInHbm(1, 1, 2, 3, 4))
      .then(beginSlicedOffload(1, 1, 2, 3, 4))
      .then(mutantPrematureMirrorOffload(1))
      .expect(not(invNoPrematureMirrorPublish) and not(invNoViolations))

  run testMutant3LeakyAbortOffloadCaught =
    init
      .then(admitRootInHbm(1, 1, 2, 3, 4))
      .then(beginSlicedOffload(1, 1, 2, 3, 4))
      .then(stepSlicedOffload(1))
      .then(mutantLeakyAbortOffload(1))
      .expect(not(invExactDramRefConservation))

  run testMutant4LeakyAbortRestoreCaught =
    init
      .then(admitRootInHbm(1, 1, 2, 3, 4))
      .then(beginSlicedOffload(1, 1, 2, 3, 4))
      .then(stepSlicedOffload(1))
      .then(stepSlicedOffload(1))
      .then(commitSlicedOffload(1))
      .then(beginSlicedRestore(1, 5, 6, 7, 8))
      .then(stepSlicedRestore(1))
      .then(mutantLeakyAbortRestore(1))
      .expect(not(invExactHbmRefConservation))

  run testMutant5MonolithicBurstCaught =
    init
      .then(mutantMonolithicBurstUnderVictim)
      .expect(not(invVictimWaveItlBounded))

  run testMutant6OverlappedSpecBurstCaught =
    init
      .then(mutantOverlappedSpecBurstUnderVictim)
      .expect(not(invVictimWaveItlBounded))

  run testMutant7SkipCopyCaught =
    init
      .then(admitRootInHbm(1, 1, 2, 3, 4))
      .then(beginSlicedOffload(1, 1, 2, 3, 4))
      .then(stepSlicedOffload(1))
      .then(stepSlicedOffload(1))
      .then(commitSlicedOffload(1))
      .then(beginSlicedRestore(1, 5, 6, 7, 8))
      .then(mutantSkipCopyOnSlice(1))
      .expect(not(invCopiedPrefixBitExact))

  run testMutant8ConcurrentOffloadRestoreCaught =
    init
      .then(admitRootInHbm(1, 1, 2, 3, 4))
      .then(beginSlicedOffload(1, 1, 2, 3, 4))
      .then(mutantConcurrentOffloadAndRestore(1))
      .expect(not(invMutualExclusionOffloadRestore))

  // Positive end-to-end trace: COW-dedup sliced offload + mid-slice abort rescue + sliced reconvergent restore + drain!
  run testPositiveSlicedDedupAbortAndReconverge =
    init
      .then(admitRootInHbm(1, 1, 2, 3, 4))
      .then(cowForkSiblingInHbm(1, 2, 5, 6))
      .then(beginSlicedOffload(1, 1, 2, 3, 4))
      .then(stepSlicedOffload(1))
      .then(abortSlicedOffload(1))
      .expect(invAll and slicedAborts == 1)
      .then(beginSlicedOffload(1, 1, 2, 3, 4))
      .then(stepSlicedOffload(1))
      .then(stepSlicedOffload(1))
      .then(commitSlicedOffload(1))
      .then(beginSlicedOffload(2, 5, 6, 7, 8))
      .then(stepSlicedOffload(2))
      .then(stepSlicedOffload(2))
      .then(commitSlicedOffload(2))
      .then(beginSlicedRestore(1, 7, 8, 9, 10))
      .then(stepSlicedRestore(1))
      .then(stepSlicedRestore(1))
      .then(commitSlicedRestore(1))
      .then(beginSlicedRestore(2, 11, 12, 5, 6))
      .then(stepSlicedRestore(2))
      .then(stepSlicedRestore(2))
      .then(commitSlicedRestore(2))
      .then(runVictimBoundedWave(2))
      .then(releaseIdleSeq(1))
      .then(releaseIdleSeq(2))
      .expect(invAll and HBM_SLABS.forall(b => hbmRef.get(b) == 0) and DRAM_SLOTS.forall(d => dramSlotRef.get(d) == 0))
}
