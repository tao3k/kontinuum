// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorLockfreeCoordinationSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Lock-Free Actor Coordination.

module actor_lockfree_coordination_adversarial {
  import actor_lockfree_coordination_spec.* from "./actor_lockfree_coordination_spec"

  action faultDoubleArenaClose: bool = all {
    (arenaCloseCount.get(1) == 1),
    arenaCloseCount' = arenaCloseCount.set(1, 2),
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget, freeSnapVer' = freeSnapVer, freePopped' = freePopped, arenaAllocGen' = arenaAllocGen,
    onceProg' = onceProg, onceObserved' = onceObserved, cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer, cdclPendingTag' = cdclPendingTag,
    cdclCommitted' = cdclCommitted, raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap, activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason, directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  action faultOnceWinnerOverwrite: bool = all {
    (onceProg != 0),
    onceProg' = (onceProg + 1),
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget, freeSnapVer' = freeSnapVer, freePopped' = freePopped, arenaCloseCount' = arenaCloseCount,
    arenaAllocGen' = arenaAllocGen, onceObserved' = onceObserved, cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer, cdclPendingTag' = cdclPendingTag,
    cdclCommitted' = cdclCommitted, raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap, activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason, directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  action faultCdclLostCommittedClause: bool = all {
    10.in(cdclCommitted),
    cdclStore' = cdclStore.exclude(Set(10)),
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget, freeSnapVer' = freeSnapVer, freePopped' = freePopped, arenaCloseCount' = arenaCloseCount,
    arenaAllocGen' = arenaAllocGen, onceProg' = onceProg, onceObserved' = onceObserved, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer, cdclPendingTag' = cdclPendingTag,
    cdclCommitted' = cdclCommitted, raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap, activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason, directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  action faultRaceEpochRegression: bool = all {
    (epochMaxObserved > 0),
    raceEpoch' = (epochMaxObserved - 1),
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget, freeSnapVer' = freeSnapVer, freePopped' = freePopped, arenaCloseCount' = arenaCloseCount,
    arenaAllocGen' = arenaAllocGen, onceProg' = onceProg, onceObserved' = onceObserved, cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
    cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap, activeCoalescers' = activeCoalescers, abortedCoalescers' = abortedCoalescers,
    turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason, directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  action faultTurnAbortReasonOverwrite: bool = all {
    (firstLatchedReason != 0),
    turnAbortReason' = (firstLatchedReason + 1),
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget, freeSnapVer' = freeSnapVer, freePopped' = freePopped, arenaCloseCount' = arenaCloseCount,
    arenaAllocGen' = arenaAllocGen, onceProg' = onceProg, onceObserved' = onceObserved, cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
    cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted, raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap, activeCoalescers' = activeCoalescers,
    abortedCoalescers' = abortedCoalescers, firstLatchedReason' = firstLatchedReason, directReplyState' = directReplyState, directReplyPosts' = directReplyPosts,
  }

  action faultDoubleDirectReplyPost: bool = all {
    (directReplyPosts == 1),
    directReplyPosts' = 2,
    pageDir' = pageDir, pageVersion' = pageVersion, freeTarget' = freeTarget, freeSnapVer' = freeSnapVer, freePopped' = freePopped, arenaCloseCount' = arenaCloseCount,
    arenaAllocGen' = arenaAllocGen, onceProg' = onceProg, onceObserved' = onceObserved, cdclStore' = cdclStore, cdclVer' = cdclVer, cdclSnapVer' = cdclSnapVer,
    cdclPendingTag' = cdclPendingTag, cdclCommitted' = cdclCommitted, raceEpoch' = raceEpoch, epochMaxObserved' = epochMaxObserved, epochSnap' = epochSnap, activeCoalescers' = activeCoalescers,
    abortedCoalescers' = abortedCoalescers, turnAbortReason' = turnAbortReason, firstLatchedReason' = firstLatchedReason, directReplyState' = directReplyState,
  }

  run actorLockfreeFullConvergenceTest =
    init
      .then(allocPage(1))
      .then(beginFreeRead(0, 1))
      .then(beginFreeRead(1, 1))
      .then(attemptFreeCasPop(0))
      .then(attemptFreeCasPop(1))
      .then(completeArenaClose(0))
      .then(raceOnceInstall(2))
      .then(raceOnceInstall(0))
      .then(beginCdclLearn(0, 10))
      .then(commitCdclLearn(0))
      .then(beginEpochCas(0))
      .then(commitEpochCas(0, 4))
      .then(raceTurnAbortReason(2))
      .then(raceTurnAbortReason(1))
      .then(raceDirectReply(false))
      .then(raceDirectReply(true))
      .expect(and {
    inv_all,
    (arenaCloseCount.get(1) == 1),
    (onceProg == 3),
    (raceEpoch == 4),
    (turnAbortReason == 2),
    (directReplyPosts == 1)
  })

  run faultDoubleArenaCloseRefutedTest =
    init
      .then(allocPage(1))
      .then(beginFreeRead(0, 1))
      .then(attemptFreeCasPop(0))
      .then(completeArenaClose(0))
      .then(faultDoubleArenaClose)
      .expect(not(inv_all))

  run faultOnceWinnerOverwriteRefutedTest =
    init
      .then(raceOnceInstall(1))
      .then(faultOnceWinnerOverwrite)
      .expect(not(inv_all))

  run faultCdclLostCommittedClauseRefutedTest =
    init
      .then(beginCdclLearn(0, 10))
      .then(commitCdclLearn(0))
      .then(faultCdclLostCommittedClause)
      .expect(not(inv_all))

  run faultRaceEpochRegressionRefutedTest =
    init
      .then(beginEpochCas(0))
      .then(commitEpochCas(0, 3))
      .then(faultRaceEpochRegression)
      .expect(not(inv_all))

  run faultTurnAbortReasonOverwriteRefutedTest =
    init
      .then(raceTurnAbortReason(2))
      .then(faultTurnAbortReasonOverwrite)
      .expect(not(inv_all))

  run faultDoubleDirectReplyPostRefutedTest =
    init
      .then(raceDirectReply(false))
      .then(faultDoubleDirectReplyPost)
      .expect(not(inv_all))
}
