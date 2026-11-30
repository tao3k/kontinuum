// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial negative-control mutant suite for Quint Spec #14:
// 7 distinct protocol bugs MUST each be caught by `invAll`, plus 1 clean trace
// verifying full leader-cancel promotion, mid-prefill publish, coalesced suffix
// prefill, selective final-token logits, and zero-leak drain.
module single_flight_coalesced_prefill_adversarial {
  import single_flight_coalesced_prefill.* from "./single_flight_coalesced_prefill"

  // Mutant 1: Follower forks leader's prefix BEFORE leader crosses STRATUM_TLEN.
  action buggyFollowerForksIncompletePrefix(r: int): bool = all {
    reqState' = reqState.set(r, "prefilling"),
    reqHadInvalidFork' = true,
    reqStratum' = reqStratum,
    reqTokenHash' = reqTokenHash,
    reqPrefillPos' = reqPrefillPos,
    reqPrefixSlab' = reqPrefixSlab,
    reqSuffixSlab' = reqSuffixSlab,
    stratumLeader' = stratumLeader,
    spinePublished' = spinePublished,
    spineSlab' = spineSlab,
    spineTokenHash' = spineTokenHash,
    spineReadyPos' = spineReadyPos,
    waveRows' = waveRows,
    waveLogitsCount' = waveLogitsCount,
    waveLogitsExact' = waveLogitsExact,
    slabRef' = slabRef,
  }

  // Mutant 2: Leader cancels without releasing stratumLeader -> followers deadlock forever!
  action buggyLeaderCancelDeadlocksFollowers(r: int): bool = {
    val pSlab = reqPrefixSlab.get(r)
    all {
      reqState' = reqState.set(r, "done"),
      reqPrefixSlab' = reqPrefixSlab.set(r, 0),
      slabRef' = if (SLABS.contains(pSlab)) slabRef.set(pSlab, slabRef.get(pSlab) - 1) else slabRef,
      stratumLeader' = stratumLeader, // BUG: leaves cancelled leader pinned!
      reqStratum' = reqStratum,
      reqTokenHash' = reqTokenHash,
      reqPrefillPos' = reqPrefillPos.set(r, 0),
      reqSuffixSlab' = reqSuffixSlab,
      reqHadInvalidFork' = reqHadInvalidFork,
      spinePublished' = spinePublished,
      spineSlab' = spineSlab,
      spineTokenHash' = spineTokenHash,
      spineReadyPos' = spineReadyPos,
      waveRows' = waveRows,
      waveLogitsCount' = waveLogitsCount,
      waveLogitsExact' = waveLogitsExact,
    }
  }

  // Mutant 3: Tenant B leader hijacked into Tenant A stratum leadership table.
  action buggyCrossTenantCoalesce(r: int): bool = all {
    stratumLeader' = stratumLeader.set(1, r),
    reqState' = reqState,
    reqStratum' = reqStratum,
    reqTokenHash' = reqTokenHash,
    reqPrefillPos' = reqPrefillPos,
    reqPrefixSlab' = reqPrefixSlab,
    reqSuffixSlab' = reqSuffixSlab,
    reqHadInvalidFork' = reqHadInvalidFork,
    spinePublished' = spinePublished,
    spineSlab' = spineSlab,
    spineTokenHash' = spineTokenHash,
    spineReadyPos' = spineReadyPos,
    waveRows' = waveRows,
    waveLogitsCount' = waveLogitsCount,
    waveLogitsExact' = waveLogitsExact,
    slabRef' = slabRef,
  }

  // Mutant 4: disable_sharing=True request (st == 0) forced into waiting queue.
  action buggyDisableSharingJoinsSingleFlight(r: int): bool = all {
    reqState' = reqState.set(r, "waiting"),
    reqStratum' = reqStratum.set(r, 0),
    reqTokenHash' = reqTokenHash,
    reqPrefillPos' = reqPrefillPos,
    reqPrefixSlab' = reqPrefixSlab,
    reqSuffixSlab' = reqSuffixSlab,
    reqHadInvalidFork' = reqHadInvalidFork,
    stratumLeader' = stratumLeader,
    spinePublished' = spinePublished,
    spineSlab' = spineSlab,
    spineTokenHash' = spineTokenHash,
    spineReadyPos' = spineReadyPos,
    waveRows' = waveRows,
    waveLogitsCount' = waveLogitsCount,
    waveLogitsExact' = waveLogitsExact,
    slabRef' = slabRef,
  }

  // Mutant 5: Coalesced prefill wave overflows compact selective logits buffer LOGITS_CAP.
  action buggySelectiveLogitsOverflow: bool = all {
    waveLogitsCount' = LOGITS_CAP + 1,
    waveRows' = PREFILL_CHUNK,
    waveLogitsExact' = false,
    reqState' = reqState,
    reqStratum' = reqStratum,
    reqTokenHash' = reqTokenHash,
    reqPrefillPos' = reqPrefillPos,
    reqPrefixSlab' = reqPrefixSlab,
    reqSuffixSlab' = reqSuffixSlab,
    reqHadInvalidFork' = reqHadInvalidFork,
    stratumLeader' = stratumLeader,
    spinePublished' = spinePublished,
    spineSlab' = spineSlab,
    spineTokenHash' = spineTokenHash,
    spineReadyPos' = spineReadyPos,
    slabRef' = slabRef,
  }

  // Mutant 6: Mid-prefill spine publish forgets to increment COW slab refcount.
  action buggyMidPrefillPublishLeaksSlab(r: int): bool = {
    val st = reqStratum.get(r)
    val pSlab = reqPrefixSlab.get(r)
    all {
      spinePublished' = spinePublished.set(st, true),
      spineSlab' = spineSlab.set(st, pSlab),
      spineTokenHash' = spineTokenHash.set(st, reqTokenHash.get(r)),
      spineReadyPos' = spineReadyPos.set(st, STRATUM_TLEN),
      stratumLeader' = stratumLeader.set(st, 0),
      slabRef' = slabRef, // BUG: missing refcount increment!
      reqState' = reqState,
      reqStratum' = reqStratum,
      reqTokenHash' = reqTokenHash,
      reqPrefillPos' = reqPrefillPos,
      reqPrefixSlab' = reqPrefixSlab,
      reqSuffixSlab' = reqSuffixSlab,
      reqHadInvalidFork' = reqHadInvalidFork,
      waveRows' = waveRows,
      waveLogitsCount' = waveLogitsCount,
      waveLogitsExact' = waveLogitsExact,
    }
  }

  // Mutant 7: Drain clears spines while leaving an orphan slab pin > 0.
  action buggyDrainOrphanFollowerPin: bool = all {
    slabRef' = slabRef.set(1, 1),
    reqState' = reqState,
    reqStratum' = reqStratum,
    reqTokenHash' = reqTokenHash,
    reqPrefillPos' = reqPrefillPos,
    reqPrefixSlab' = reqPrefixSlab,
    reqSuffixSlab' = reqSuffixSlab,
    reqHadInvalidFork' = reqHadInvalidFork,
    stratumLeader' = stratumLeader,
    spinePublished' = spinePublished,
    spineSlab' = spineSlab,
    spineTokenHash' = spineTokenHash,
    spineReadyPos' = spineReadyPos,
    waveRows' = waveRows,
    waveLogitsCount' = waveLogitsCount,
    waveLogitsExact' = waveLogitsExact,
  }

  // ==================== ADVERSARIAL NEGATIVE-CONTROL TESTS ====================

  run mutant1IncompleteForkCaughtTest =
    init
      .then(admitReq(1, 1, 1, 1))
      .then(admitReq(2, 1, 1, 2))
      .then(buggyFollowerForksIncompletePrefix(2))
      .expect(not(invNoIncompleteFollowerFork))

  run mutant2LeaderCancelDeadlockCaughtTest =
    init
      .then(admitReq(1, 1, 1, 1))
      .then(admitReq(2, 1, 1, 2))
      .then(buggyLeaderCancelDeadlocksFollowers(1))
      .expect(not(invNoLeaderCancelDeadlock))

  run mutant3CrossTenantCoalesceCaughtTest =
    init
      .then(admitReq(1, 2, 1, 1))
      .then(buggyCrossTenantCoalesce(1))
      .expect(not(invCrossTenantSingleFlightIsolated))

  run mutant4DisableSharingBypassCaughtTest =
    init
      .then(admitReq(1, 0, 1, 1))
      .then(buggyDisableSharingJoinsSingleFlight(1))
      .expect(not(invCrossTenantSingleFlightIsolated))

  run mutant5SelectiveLogitsOverflowCaughtTest =
    init
      .then(admitReq(1, 1, 1, 1))
      .then(buggySelectiveLogitsOverflow)
      .expect(not(invCoalescedPrefillBudgetSafe))

  run mutant6MidPrefillRefcountCaughtTest =
    init
      .then(admitReq(1, 1, 1, 1))
      .then(coalescedPrefillStep(1, 4, 2, 0))
      .then(buggyMidPrefillPublishLeaksSlab(1))
      .expect(not(invExactSlabConservation))

  run mutant7DrainOrphanPinCaughtTest =
    init
      .then(admitReq(1, 1, 1, 1))
      .then(finishOrCancelReq(1))
      .then(clearSpinesAndRecycle)
      .then(buggyDrainOrphanFollowerPin)
      .expect(not(invZeroLeakOnDrain))

  // Clean end-to-end trace: Leader 1 arrives + Follower 2 waits -> Leader 1 cancels
  // mid-prefill -> Follower 2 promotes to leader -> crosses STRATUM_TLEN & publishes
  // spine -> Follower 3 forks in O(1) -> coalesced 2-request suffix prefill emits
  // selective final-token logits -> full zero-leak drain!
  run cleanSingleFlightPromoteCoalesceDrainTest =
    init
      .then(admitReq(1, 1, 1, 1))
      .then(admitReq(2, 1, 1, 2))
      .expect(invAll)
      .then(finishOrCancelReq(1))
      .expect(invAll)
      .then(promoteWaitingFollower(2, 1))
      .then(admitReq(3, 1, 1, 2))
      .then(coalescedPrefillStep(2, 4, 3, 0))
      .then(midPrefillPublishSpine(2))
      .then(attachWaitingFollower(3, 2))
      .then(coalescedPrefillStep(2, 2, 3, 2))
      .expect(invAll and waveLogitsCount == 2)
      .then(finishOrCancelReq(2))
      .then(finishOrCancelReq(3))
      .then(clearSpinesAndRecycle)
      .expect(invAll)
}
