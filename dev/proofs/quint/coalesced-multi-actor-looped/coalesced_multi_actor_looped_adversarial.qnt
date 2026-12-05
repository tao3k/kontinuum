// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Regression Suite for `coalesced_multi_actor_looped.qnt` (Stage XVII-1):
// Verifies every safety invariant catches its targeted protocol violation.

module coalesced_multi_actor_looped_adversarial {
  import coalesced_multi_actor_looped.* from "./coalesced_multi_actor_looped"

  // Mutant 1: Prelude spillover evicts into hot Looped Core [24..40)
  action mutantEvictIntoLoopedCore = all {
    evictedCoreObserved' = true,
    activePasses' = activePasses,
    liveDraftForks' = liveDraftForks,
    activeSsmSlots' = activeSsmSlots,
    coalescedReqs' = coalescedReqs,
    coalescedRows' = coalescedRows,
    rowOverlapObserved' = rowOverlapObserved,
    unverifiedSeamPublished' = unverifiedSeamPublished,
    wavePhase' = wavePhase,
  }

  // Mutant 2: T=1 batch draft exits without restoring activePasses = TARGET_PASSES
  action mutantSkipT1PassRestore = all {
    wavePhase == 1,
    activePasses' = 1,
    activeSsmSlots' = activeSsmSlots - liveDraftForks,
    liveDraftForks' = 0,
    coalescedReqs' = coalescedReqs,
    coalescedRows' = coalescedRows,
    rowOverlapObserved' = rowOverlapObserved,
    evictedCoreObserved' = evictedCoreObserved,
    unverifiedSeamPublished' = unverifiedSeamPublished,
    wavePhase' = 0,
  }

  // Mutant 3: Coalesced wave forks exceed Decoupled-SSM pool capacity
  action mutantOverflowSsmSlots = all {
    wavePhase == 0,
    activeSsmSlots' = SSM_CAP + 1,
    liveDraftForks' = 6,
    coalescedReqs' = 6,
    coalescedRows' = 12,
    activePasses' = activePasses,
    rowOverlapObserved' = rowOverlapObserved,
    evictedCoreObserved' = evictedCoreObserved,
    unverifiedSeamPublished' = unverifiedSeamPublished,
    wavePhase' = 2,
  }

  // Mutant 4: Two coalesced requests pack into overlapping batch rows
  action mutantOverlapCoalescedRows = all {
    wavePhase == 2,
    rowOverlapObserved' = true,
    activePasses' = activePasses,
    liveDraftForks' = liveDraftForks,
    activeSsmSlots' = activeSsmSlots,
    coalescedReqs' = coalescedReqs,
    coalescedRows' = coalescedRows,
    evictedCoreObserved' = evictedCoreObserved,
    unverifiedSeamPublished' = unverifiedSeamPublished,
    wavePhase' = 2,
  }

  // Mutant 5: Unverified draft tokens published into prompt-gen Lineage seam
  action mutantPublishUnverifiedSeam = all {
    unverifiedSeamPublished' = true,
    activePasses' = activePasses,
    liveDraftForks' = liveDraftForks,
    activeSsmSlots' = activeSsmSlots,
    coalescedReqs' = coalescedReqs,
    coalescedRows' = coalescedRows,
    rowOverlapObserved' = rowOverlapObserved,
    evictedCoreObserved' = evictedCoreObserved,
    wavePhase' = wavePhase,
  }

  run mutantEvictIntoLoopedCoreTest =
    init.then(mutantEvictIntoLoopedCore).expect(not(invSafety))

  run mutantSkipT1PassRestoreTest =
    init.then(startCoalescedT1Draft(2)).then(mutantSkipT1PassRestore).expect(not(invSafety))

  run mutantOverflowSsmSlotsTest =
    init.then(mutantOverflowSsmSlots).expect(not(invSafety))

  run mutantOverlapCoalescedRowsTest =
    init.then(startCoalescedT3Verify(2, 4)).then(mutantOverlapCoalescedRows).expect(not(invSafety))

  run mutantPublishUnverifiedSeamTest =
    init.then(mutantPublishUnverifiedSeam).expect(not(invSafety))
}
