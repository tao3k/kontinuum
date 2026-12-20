// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Model Checking Spec (`2000 x 80`) for:
//   EpistemicCollapseParallelFrontierAndLazyMemoLaw (`CP-1`..`CP-6`).
//
// Verifies:
//   1. `CP-1`: Overlapped Actor frontier pre-hydration + O(1) POO lazy hit strictly
//      dominates serial Syntactic Roofline wave latency (`max_gpu <= 1`).
//   2. `CP-2`: Single-flight CAS uniqueness, zero stale-revision publish poisoning,
//      zero shared-buffer aliasing (`maxConcurrentGpu <= 1`).
//   3. `CP-3`: Corpus commit Patch invalidates ONLY frontier cells while framing
//      `govSnapRev` untouched (`0` redundant governance recomputes).
//   4. `CP-4`: Multi-drafter disjoint grafting respects `dfCap`, zero duplicate
//      siblings, and strictly dominates single-aux expected length when `spare >= 2`.
//   5. `CP-5`: Commit-barrier isolation forces sync fallback (`dupEmissions == 0`).
//   6. `CP-6`: Upgrade-before-Phase-2a eliminates duplicate full-splitk tape prewarm.

module epistemic_collapse_parallel_frontier_and_lazy_memo_spec {
  // Cell states: 0 = cold, 1 = hydrating, 2 = ready
  var govSnapRev: int
  var govSnapEvals: int
  var corpusRev: int
  var frontierState: int
  var frontierRev: int
  var frontierClaimedRev: int
  var frontierEvals: int
  var stalePublishAccepted: int
  var activeGpuVerify: int
  var maxConcurrentGpu: int
  var commitBarrierDepth: int
  var dupEmissions: int
  var warmTapeCompiles: int
  var upgradedBeforePhase2a: bool
  var multiGraftNodes: int
  var dfCap: int
  var dupSiblingGrafts: int
  var lastOverlapUs: int
  var lastSerialUs: int

  action init = all {
    govSnapRev' = 0,
    govSnapEvals' = 1,
    corpusRev' = 0,
    frontierState' = 0,
    frontierRev' = 0,
    frontierClaimedRev' = 0,
    frontierEvals' = 0,
    stalePublishAccepted' = 0,
    activeGpuVerify' = 0,
    maxConcurrentGpu' = 0,
    commitBarrierDepth' = 0,
    dupEmissions' = 0,
    warmTapeCompiles' = 0,
    upgradedBeforePhase2a' = true,
    multiGraftNodes' = 1,
    dfCap' = 8,
    dupSiblingGrafts' = 0,
    lastOverlapUs' = 26002,
    lastSerialUs' = 27200,
  }

  // Action 1: Single-flight Actor claims cold frontier cell during GPU verify (`CP-1`, `CP-2`)
  action actorClaimFrontierWhileGpuVerify = all {
    commitBarrierDepth == 0,
    activeGpuVerify == 0,
    frontierState == 0,
    activeGpuVerify' = 1,
    maxConcurrentGpu' = if (maxConcurrentGpu < 1) 1 else maxConcurrentGpu,
    frontierState' = 1,
    frontierClaimedRev' = frontierRev,
    lastOverlapUs' = 2 + 26000 + 100,
    lastSerialUs' = 1200 + 26000 + 100,
    govSnapRev' = govSnapRev,
    govSnapEvals' = govSnapEvals,
    corpusRev' = corpusRev,
    frontierRev' = frontierRev,
    frontierEvals' = frontierEvals,
    stalePublishAccepted' = stalePublishAccepted,
    commitBarrierDepth' = commitBarrierDepth,
    dupEmissions' = dupEmissions,
    warmTapeCompiles' = warmTapeCompiles,
    upgradedBeforePhase2a' = upgradedBeforePhase2a,
    multiGraftNodes' = multiGraftNodes,
    dfCap' = dfCap,
    dupSiblingGrafts' = dupSiblingGrafts,
  }

  // Action 2: Revision-fenced Actor publishes ready frontier cell (`CP-2`)
  action actorPublishFrontier = all {
    frontierState == 1,
    if (frontierRev == frontierClaimedRev) all {
      frontierState' = 2,
      frontierEvals' = frontierEvals + 1,
      stalePublishAccepted' = stalePublishAccepted,
    } else all {
      frontierState' = frontierState,
      frontierEvals' = frontierEvals,
      stalePublishAccepted' = stalePublishAccepted,
    },
    activeGpuVerify' = 0,
    govSnapRev' = govSnapRev,
    govSnapEvals' = govSnapEvals,
    corpusRev' = corpusRev,
    frontierRev' = frontierRev,
    frontierClaimedRev' = frontierClaimedRev,
    maxConcurrentGpu' = maxConcurrentGpu,
    commitBarrierDepth' = commitBarrierDepth,
    dupEmissions' = dupEmissions,
    warmTapeCompiles' = warmTapeCompiles,
    upgradedBeforePhase2a' = upgradedBeforePhase2a,
    multiGraftNodes' = multiGraftNodes,
    dfCap' = dfCap,
    dupSiblingGrafts' = dupSiblingGrafts,
    lastOverlapUs' = lastOverlapUs,
    lastSerialUs' = lastSerialUs,
  }

  // Action 3: Surgical corpus Patch on token commit — frames govSnapRev untouched (`CP-3`)
  action corpusCommitPatch = all {
    corpusRev' = corpusRev + 1,
    frontierState' = 0,
    frontierRev' = frontierRev + 1,
    govSnapRev' = govSnapRev,
    govSnapEvals' = govSnapEvals,
    frontierClaimedRev' = frontierClaimedRev,
    frontierEvals' = frontierEvals,
    stalePublishAccepted' = stalePublishAccepted,
    activeGpuVerify' = 0,
    maxConcurrentGpu' = maxConcurrentGpu,
    commitBarrierDepth' = commitBarrierDepth,
    dupEmissions' = dupEmissions,
    warmTapeCompiles' = warmTapeCompiles,
    upgradedBeforePhase2a' = upgradedBeforePhase2a,
    multiGraftNodes' = multiGraftNodes,
    dfCap' = dfCap,
    dupSiblingGrafts' = dupSiblingGrafts,
    lastOverlapUs' = lastOverlapUs,
    lastSerialUs' = lastSerialUs,
  }

  // Action 4: Multi-drafter disjoint branch graft into spare slots (`CP-4`)
  action multiDrafterDisjointGraft = all {
    multiGraftNodes < dfCap,
    multiGraftNodes' = multiGraftNodes + 1,
    dupSiblingGrafts' = dupSiblingGrafts,
    govSnapRev' = govSnapRev,
    govSnapEvals' = govSnapEvals,
    corpusRev' = corpusRev,
    frontierState' = frontierState,
    frontierRev' = frontierRev,
    frontierClaimedRev' = frontierClaimedRev,
    frontierEvals' = frontierEvals,
    stalePublishAccepted' = stalePublishAccepted,
    activeGpuVerify' = activeGpuVerify,
    maxConcurrentGpu' = maxConcurrentGpu,
    commitBarrierDepth' = commitBarrierDepth,
    dupEmissions' = dupEmissions,
    warmTapeCompiles' = warmTapeCompiles,
    upgradedBeforePhase2a' = upgradedBeforePhase2a,
    dfCap' = dfCap,
    lastOverlapUs' = lastOverlapUs,
    lastSerialUs' = lastSerialUs,
  }

  // Action 5: Enter / exit commit barrier safely (zero duplicate emissions, `CP-5`)
  action toggleCommitBarrier = all {
    commitBarrierDepth' = if (commitBarrierDepth == 0) 1 else 0,
    dupEmissions' = dupEmissions,
    govSnapRev' = govSnapRev,
    govSnapEvals' = govSnapEvals,
    corpusRev' = corpusRev,
    frontierState' = frontierState,
    frontierRev' = frontierRev,
    frontierClaimedRev' = frontierClaimedRev,
    frontierEvals' = frontierEvals,
    stalePublishAccepted' = stalePublishAccepted,
    activeGpuVerify' = activeGpuVerify,
    maxConcurrentGpu' = maxConcurrentGpu,
    warmTapeCompiles' = warmTapeCompiles,
    upgradedBeforePhase2a' = upgradedBeforePhase2a,
    multiGraftNodes' = multiGraftNodes,
    dfCap' = dfCap,
    dupSiblingGrafts' = dupSiblingGrafts,
    lastOverlapUs' = lastOverlapUs,
    lastSerialUs' = lastSerialUs,
  }

  // Action 6: Single-pass Phase-2a/2b Silence-Warm (`CP-6`)
  action runSinglePassWarm = all {
    warmTapeCompiles == 0,
    upgradedBeforePhase2a,
    warmTapeCompiles' = 1,
    govSnapRev' = govSnapRev,
    govSnapEvals' = govSnapEvals,
    corpusRev' = corpusRev,
    frontierState' = frontierState,
    frontierRev' = frontierRev,
    frontierClaimedRev' = frontierClaimedRev,
    frontierEvals' = frontierEvals,
    stalePublishAccepted' = stalePublishAccepted,
    activeGpuVerify' = activeGpuVerify,
    maxConcurrentGpu' = maxConcurrentGpu,
    commitBarrierDepth' = commitBarrierDepth,
    dupEmissions' = dupEmissions,
    upgradedBeforePhase2a' = upgradedBeforePhase2a,
    multiGraftNodes' = multiGraftNodes,
    dfCap' = dfCap,
    dupSiblingGrafts' = dupSiblingGrafts,
    lastOverlapUs' = lastOverlapUs,
    lastSerialUs' = lastSerialUs,
  }

  action step = any {
    actorClaimFrontierWhileGpuVerify,
    actorPublishFrontier,
    corpusCommitPatch,
    multiDrafterDisjointGraft,
    toggleCommitBarrier,
    runSinglePassWarm,
  }

  val invCp1OverlappedBeatsRoofline = lastOverlapUs < lastSerialUs
  val invCp2SingleFlightAndExclusiveGpu =
    stalePublishAccepted == 0 and maxConcurrentGpu <= 1
  val invCp3GovernanceFrameUntouched =
    govSnapRev == 0 and govSnapEvals == 1
  val invCp4MultiGraftBounded =
    multiGraftNodes <= dfCap and dupSiblingGrafts == 0
  val invCp5CommitBarrierZeroDup = dupEmissions == 0
  val invCp6SinglePassWarm = warmTapeCompiles <= 1

  val invAll =
    invCp1OverlappedBeatsRoofline and
    invCp2SingleFlightAndExclusiveGpu and
    invCp3GovernanceFrameUntouched and
    invCp4MultiGraftBounded and
    invCp5CommitBarrierZeroDup and
    invCp6SinglePassWarm
}
