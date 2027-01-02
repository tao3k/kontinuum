// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorServingSupervisorSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Actor Serving Supervisor.

module actor_serving_supervisor_adversarial {
  import actor_serving_supervisor_spec.* from "./actor_serving_supervisor_spec"

  action faultUninitCoordinatorWake: bool = all {
    not(supPublished),
    coordAwake' = coordAwake.union(Set(1)),
    coordSawUninit' = true,
    supPublished' = supPublished, supClosed' = supClosed, poolInFlight' = poolInFlight, laneBQueued' = laneBQueued, laneBFlushed' = laneBFlushed, resourcesClosed' = resourcesClosed,
    useAfterCloseCount' = useAfterCloseCount, reqState' = reqState, replyCount' = replyCount, gossipQueue' = gossipQueue, gossipSentinelSent' = gossipSentinelSent, gossipStopped' = gossipStopped,
    gossipIngested' = gossipIngested, gossipPreStopProposals' = gossipPreStopProposals, gossipPollWakeups' = gossipPollWakeups, nextProposalId' = nextProposalId,
  }

  action faultPrematureResourceTeardown: bool = all {
    (poolInFlight > 0),
    resourcesClosed' = true,
    supPublished' = supPublished, coordAwake' = coordAwake, coordSawUninit' = coordSawUninit, supClosed' = supClosed, poolInFlight' = poolInFlight, laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed, useAfterCloseCount' = useAfterCloseCount, reqState' = reqState, replyCount' = replyCount, gossipQueue' = gossipQueue, gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped, gossipIngested' = gossipIngested, gossipPreStopProposals' = gossipPreStopProposals, gossipPollWakeups' = gossipPollWakeups, nextProposalId' = nextProposalId,
  }

  action faultUseAfterCloseTurn: bool = all {
    resourcesClosed,
    useAfterCloseCount' = (useAfterCloseCount + 1),
    supPublished' = supPublished, coordAwake' = coordAwake, coordSawUninit' = coordSawUninit, supClosed' = supClosed, poolInFlight' = poolInFlight, laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed, resourcesClosed' = resourcesClosed, reqState' = reqState, replyCount' = replyCount, gossipQueue' = gossipQueue, gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped, gossipIngested' = gossipIngested, gossipPreStopProposals' = gossipPreStopProposals, gossipPollWakeups' = gossipPollWakeups, nextProposalId' = nextProposalId,
  }

  action faultDoubleReplyAccounting: bool = all {
    replyCount' = replyCount.set(1, 2),
    supPublished' = supPublished, coordAwake' = coordAwake, coordSawUninit' = coordSawUninit, supClosed' = supClosed, poolInFlight' = poolInFlight, laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed, resourcesClosed' = resourcesClosed, useAfterCloseCount' = useAfterCloseCount, reqState' = reqState, gossipQueue' = gossipQueue, gossipSentinelSent' = gossipSentinelSent,
    gossipStopped' = gossipStopped, gossipIngested' = gossipIngested, gossipPreStopProposals' = gossipPreStopProposals, gossipPollWakeups' = gossipPollWakeups, nextProposalId' = nextProposalId,
  }

  action faultGossipPollWakeupLeak: bool = all {
    gossipPollWakeups' = (gossipPollWakeups + 1),
    supPublished' = supPublished, coordAwake' = coordAwake, coordSawUninit' = coordSawUninit, supClosed' = supClosed, poolInFlight' = poolInFlight, laneBQueued' = laneBQueued,
    laneBFlushed' = laneBFlushed, resourcesClosed' = resourcesClosed, useAfterCloseCount' = useAfterCloseCount, reqState' = reqState, replyCount' = replyCount, gossipQueue' = gossipQueue,
    gossipSentinelSent' = gossipSentinelSent, gossipStopped' = gossipStopped, gossipIngested' = gossipIngested, gossipPreStopProposals' = gossipPreStopProposals, nextProposalId' = nextProposalId,
  }

  run actorSupervisorFullDrainAndGossipTest =
    init
      .then(publishSupervisorHandle)
      .then(wakeCoordinatorShard(1))
      .then(sendGossipProposal)
      .then(submitTurn(1))
      .then(workerStartTurn(1))
      .then(workerFinishTurnNormal(1))
      .then(initiateSupervisorStop)
      .then(submitTurn(2))
      .then(sendGossipStopSentinel)
      .then(gossipActorTakeOne)
      .then(gossipActorTakeOne)
      .then(drainLaneBOne)
      .then(completeLaneBFlush)
      .then(closeSupervisorResources)
      .expect(and {
    invAllSafe,
    resourcesClosed,
    gossipStopped,
    (gossipPollWakeups == 0)
  })

  run faultUninitCoordinatorWakeRefutedTest =
    init
      .then(faultUninitCoordinatorWake)
      .expect(not(invAllSafe))

  run faultPrematureResourceTeardownRefutedTest =
    init
      .then(publishSupervisorHandle)
      .then(wakeCoordinatorShard(1))
      .then(submitTurn(1))
      .then(faultPrematureResourceTeardown)
      .expect(not(invAllSafe))

  run faultUseAfterCloseTurnRefutedTest =
    init
      .then(publishSupervisorHandle)
      .then(initiateSupervisorStop)
      .then(completeLaneBFlush)
      .then(closeSupervisorResources)
      .then(faultUseAfterCloseTurn)
      .expect(not(invAllSafe))

  run faultDoubleReplyAccountingRefutedTest =
    init
      .then(faultDoubleReplyAccounting)
      .expect(not(invAllSafe))

  run faultGossipPollWakeupLeakRefutedTest =
    init
      .then(faultGossipPollWakeupLeak)
      .expect(not(invAllSafe))
}
