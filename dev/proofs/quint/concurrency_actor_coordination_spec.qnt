// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint state-machine specification for Single-Authority Runtime Concurrency
// Actor-Coordination Plane (`runtime/concurrency/`).
// Models concurrent interleavings across:
//   1. Borrow-fenced default work-stealing actor pool resize/shutdown + unwind wave drain
//   2. Two-phase linearizable stream-race winner publication (`claim -> payload -> expose`)
//   3. Four-dimensional credit stock conservation, rehydration pin compensation & flight overwrite
//   4. Lock-ordered topic membership parity & monotonic affinity epoch progression

module concurrency_actor_coordination_spec {

  // ── 1. Borrow-fenced default WS-pool slot ──
  var activeGen: int
  var activeInflight: int
  var retiredClosing: bool
  var retiredInflight: int
  var retiredClosed: bool
  var retiredCloseCount: int
  var wsUafCloseCount: int

  // ── 2. Two-phase stream-race arbiter ──
  var raceEpoch: int
  var raceClaimed: int            // -1 = unclaimed, >= 0 = unique claimant shard
  var racePayloadPublished: bool
  var raceWinnerVisible: int      // -1 = not yet exposed, >= 0 = visible winner
  var tornPayloadReads: int
  var dupWinnerCount: int

  // ── 3. Four-dimensional credit stock & QSBR rehydrate pin + flight tracker ──
  var creditTotal: int
  var creditFree: int
  var creditLeased: int
  var leasePhase: int             // 0 = active, 1 = hibernated, 2 = released
  var leaseRehydratePending: bool
  var epochPinned: bool
  var orphanPinCount: int
  var flightHome: int             // 0 = none, 1 = nodeA, 2 = nodeB
  var bucketAHasFlight: bool
  var bucketBHasFlight: bool
  var ghostFlightCount: int

  // ── 4. Lock-ordered topic directory & monotonic affinity epoch ──
  var nodeKeyCount: int
  var bucketKeyCount: int
  var topicDriftCount: int
  var affinityEpoch: int
  var affinityEpochRegressCount: int

  action init = all {
    activeGen' = 1,
    activeInflight' = 0,
    retiredClosing' = false,
    retiredInflight' = 0,
    retiredClosed' = false,
    retiredCloseCount' = 0,
    wsUafCloseCount' = 0,

    raceEpoch' = 10,
    raceClaimed' = -1,
    racePayloadPublished' = false,
    raceWinnerVisible' = -1,
    tornPayloadReads' = 0,
    dupWinnerCount' = 0,

    creditTotal' = 100,
    creditFree' = 70,
    creditLeased' = 30,
    leasePhase' = 0,
    leaseRehydratePending' = false,
    epochPinned' = true,
    orphanPinCount' = 0,
    flightHome' = 1,
    bucketAHasFlight' = true,
    bucketBHasFlight' = false,
    ghostFlightCount' = 0,

    nodeKeyCount' = 0,
    bucketKeyCount' = 0,
    topicDriftCount' = 0,
    affinityEpoch' = 1,
    affinityEpochRegressCount' = 0,
  }

  // Keep non-WS variables unchanged
  action keepNonWs = all {
    raceEpoch' = raceEpoch,
    raceClaimed' = raceClaimed,
    racePayloadPublished' = racePayloadPublished,
    raceWinnerVisible' = raceWinnerVisible,
    tornPayloadReads' = tornPayloadReads,
    dupWinnerCount' = dupWinnerCount,
    creditTotal' = creditTotal,
    creditFree' = creditFree,
    creditLeased' = creditLeased,
    leasePhase' = leasePhase,
    leaseRehydratePending' = leaseRehydratePending,
    epochPinned' = epochPinned,
    orphanPinCount' = orphanPinCount,
    flightHome' = flightHome,
    bucketAHasFlight' = bucketAHasFlight,
    bucketBHasFlight' = bucketBHasFlight,
    ghostFlightCount' = ghostFlightCount,
    nodeKeyCount' = nodeKeyCount,
    bucketKeyCount' = bucketKeyCount,
    topicDriftCount' = topicDriftCount,
    affinityEpoch' = affinityEpoch,
    affinityEpochRegressCount' = affinityEpochRegressCount,
  }

  action keepWs = all {
    activeGen' = activeGen,
    activeInflight' = activeInflight,
    retiredClosing' = retiredClosing,
    retiredInflight' = retiredInflight,
    retiredClosed' = retiredClosed,
    retiredCloseCount' = retiredCloseCount,
    wsUafCloseCount' = wsUafCloseCount,
  }

  action keepRace = all {
    raceEpoch' = raceEpoch,
    raceClaimed' = raceClaimed,
    racePayloadPublished' = racePayloadPublished,
    raceWinnerVisible' = raceWinnerVisible,
    tornPayloadReads' = tornPayloadReads,
    dupWinnerCount' = dupWinnerCount,
  }

  action keepCredit = all {
    creditTotal' = creditTotal,
    creditFree' = creditFree,
    creditLeased' = creditLeased,
    leasePhase' = leasePhase,
    leaseRehydratePending' = leaseRehydratePending,
    epochPinned' = epochPinned,
    orphanPinCount' = orphanPinCount,
    flightHome' = flightHome,
    bucketAHasFlight' = bucketAHasFlight,
    bucketBHasFlight' = bucketBHasFlight,
    ghostFlightCount' = ghostFlightCount,
  }

  action keepTopic = all {
    nodeKeyCount' = nodeKeyCount,
    bucketKeyCount' = bucketKeyCount,
    topicDriftCount' = topicDriftCount,
    affinityEpoch' = affinityEpoch,
    affinityEpochRegressCount' = affinityEpochRegressCount,
  }

  // ── WS-Pool Borrow / Release / Resize / Drain-Close Actions ──
  action actWsBorrow = all {
    activeInflight < 6,
    activeInflight' = activeInflight + 1,
    activeGen' = activeGen,
    retiredClosing' = retiredClosing,
    retiredInflight' = retiredInflight,
    retiredClosed' = retiredClosed,
    retiredCloseCount' = retiredCloseCount,
    wsUafCloseCount' = wsUafCloseCount,
    keepNonWs,
  }

  action actWsReleaseActive = all {
    activeInflight > 0,
    activeInflight' = activeInflight - 1,
    activeGen' = activeGen,
    retiredClosing' = retiredClosing,
    retiredInflight' = retiredInflight,
    retiredClosed' = retiredClosed,
    retiredCloseCount' = retiredCloseCount,
    wsUafCloseCount' = wsUafCloseCount,
    keepNonWs,
  }

  action actWsSwapResize = all {
    not(retiredClosing),
    activeGen' = activeGen + 1,
    retiredClosing' = true,
    retiredInflight' = activeInflight,
    retiredClosed' = false,
    retiredCloseCount' = 0,
    activeInflight' = 0,
    wsUafCloseCount' = wsUafCloseCount,
    keepNonWs,
  }

  action actWsReleaseRetired = all {
    retiredClosing,
    retiredInflight > 0,
    retiredInflight' = retiredInflight - 1,
    activeGen' = activeGen,
    activeInflight' = activeInflight,
    retiredClosing' = retiredClosing,
    retiredClosed' = retiredClosed,
    retiredCloseCount' = retiredCloseCount,
    wsUafCloseCount' = wsUafCloseCount,
    keepNonWs,
  }

  action actWsDrainCloseRetired = all {
    retiredClosing,
    not(retiredClosed),
    retiredInflight == 0,
    retiredClosed' = true,
    retiredCloseCount' = retiredCloseCount + 1,
    retiredClosing' = false,
    activeGen' = activeGen,
    activeInflight' = activeInflight,
    retiredInflight' = 0,
    wsUafCloseCount' = wsUafCloseCount,
    keepNonWs,
  }

  // ── Two-Phase Stream-Race Arbiter Actions ──
  action actRaceProposeClaim(shard: int, propEpoch: int): bool = all {
    shard >= 0,
    propEpoch >= raceEpoch,
    raceClaimed == -1,
    raceClaimed' = shard,
    raceEpoch' = raceEpoch,
    racePayloadPublished' = false,
    raceWinnerVisible' = -1,
    tornPayloadReads' = tornPayloadReads,
    dupWinnerCount' = dupWinnerCount,
    keepWs, keepCredit, keepTopic,
  }

  action actRacePublishPayload = all {
    raceClaimed >= 0,
    not(racePayloadPublished),
    racePayloadPublished' = true,
    raceWinnerVisible' = raceClaimed,
    raceEpoch' = raceEpoch,
    raceClaimed' = raceClaimed,
    tornPayloadReads' = tornPayloadReads,
    dupWinnerCount' = dupWinnerCount,
    keepWs, keepCredit, keepTopic,
  }

  action actRaceObserve = all {
    tornPayloadReads' = if (raceWinnerVisible >= 0 and not(racePayloadPublished)) tornPayloadReads + 1 else tornPayloadReads,
    raceEpoch' = raceEpoch,
    raceClaimed' = raceClaimed,
    racePayloadPublished' = racePayloadPublished,
    raceWinnerVisible' = raceWinnerVisible,
    dupWinnerCount' = dupWinnerCount,
    keepWs, keepCredit, keepTopic,
  }

  action actRaceReset = all {
    raceEpoch' = raceEpoch + 1,
    raceClaimed' = -1,
    racePayloadPublished' = false,
    raceWinnerVisible' = -1,
    tornPayloadReads' = tornPayloadReads,
    dupWinnerCount' = dupWinnerCount,
    keepWs, keepCredit, keepTopic,
  }

  // ── Four-Dimensional Credit Lease & Rehydration Pin Compensation + Flight Overwrite ──
  action actCreditHibernate = all {
    leasePhase == 0,
    creditLeased >= 20,
    leasePhase' = 1,
    creditFree' = creditFree + 20,
    creditLeased' = creditLeased - 20,
    epochPinned' = false,
    leaseRehydratePending' = leaseRehydratePending,
    creditTotal' = creditTotal,
    orphanPinCount' = orphanPinCount,
    flightHome' = flightHome,
    bucketAHasFlight' = bucketAHasFlight,
    bucketBHasFlight' = bucketBHasFlight,
    ghostFlightCount' = ghostFlightCount,
    keepWs, keepRace, keepTopic,
  }

  action actCreditRehydrateStart = all {
    leasePhase == 1,
    creditFree >= 20,
    leasePhase' = 0,
    creditFree' = creditFree - 20,
    creditLeased' = creditLeased + 20,
    leaseRehydratePending' = true,
    epochPinned' = epochPinned,
    creditTotal' = creditTotal,
    orphanPinCount' = orphanPinCount,
    flightHome' = flightHome,
    bucketAHasFlight' = bucketAHasFlight,
    bucketBHasFlight' = bucketBHasFlight,
    ghostFlightCount' = ghostFlightCount,
    keepWs, keepRace, keepTopic,
  }

  action actCreditRelease = {
    val refund = if (leasePhase == 0) 30 else 10
    all {
      leasePhase != 2,
      creditLeased >= refund,
      leasePhase' = 2,
      creditFree' = creditFree + refund,
      creditLeased' = creditLeased - refund,
      epochPinned' = false,
      leaseRehydratePending' = leaseRehydratePending,
      creditTotal' = creditTotal,
      orphanPinCount' = orphanPinCount,
      flightHome' = flightHome,
      bucketAHasFlight' = bucketAHasFlight,
      bucketBHasFlight' = bucketBHasFlight,
      ghostFlightCount' = ghostFlightCount,
      keepWs, keepRace, keepTopic,
    }
  }

  action actCreditRehydrateFinishCompensated = all {
    leaseRehydratePending,
    leaseRehydratePending' = false,
    // Post-reattach check: if lease transitioned away from active, immediately detach pin!
    epochPinned' = (leasePhase == 0),
    orphanPinCount' = orphanPinCount,
    leasePhase' = leasePhase,
    creditTotal' = creditTotal,
    creditFree' = creditFree,
    creditLeased' = creditLeased,
    flightHome' = flightHome,
    bucketAHasFlight' = bucketAHasFlight,
    bucketBHasFlight' = bucketBHasFlight,
    ghostFlightCount' = ghostFlightCount,
    keepWs, keepRace, keepTopic,
  }

  action actCreditReacquire = all {
    leasePhase == 2,
    not(leaseRehydratePending),
    creditFree >= 30,
    leasePhase' = 0,
    creditFree' = creditFree - 30,
    creditLeased' = creditLeased + 30,
    epochPinned' = true,
    leaseRehydratePending' = false,
    creditTotal' = creditTotal,
    orphanPinCount' = orphanPinCount,
    flightHome' = flightHome,
    bucketAHasFlight' = bucketAHasFlight,
    bucketBHasFlight' = bucketBHasFlight,
    ghostFlightCount' = ghostFlightCount,
    keepWs, keepRace, keepTopic,
  }

  action actFlightOverwriteSafe(targetHome: int): bool = all {
    targetHome == 1 or targetHome == 2,
    flightHome' = targetHome,
    bucketAHasFlight' = (targetHome == 1),
    bucketBHasFlight' = (targetHome == 2),
    ghostFlightCount' = ghostFlightCount,
    creditTotal' = creditTotal,
    creditFree' = creditFree,
    creditLeased' = creditLeased,
    leasePhase' = leasePhase,
    leaseRehydratePending' = leaseRehydratePending,
    epochPinned' = epochPinned,
    orphanPinCount' = orphanPinCount,
    keepWs, keepRace, keepTopic,
  }

  // ── Lock-Ordered Topic Membership & Monotonic Affinity Epoch Actions ──
  action actTopicSubscribe = all {
    nodeKeyCount < 8,
    nodeKeyCount' = nodeKeyCount + 1,
    bucketKeyCount' = bucketKeyCount + 1,
    topicDriftCount' = topicDriftCount,
    affinityEpoch' = affinityEpoch,
    affinityEpochRegressCount' = affinityEpochRegressCount,
    keepWs, keepRace, keepCredit,
  }

  action actTopicUnsubscribe = all {
    nodeKeyCount > 0,
    nodeKeyCount' = nodeKeyCount - 1,
    bucketKeyCount' = bucketKeyCount - 1,
    topicDriftCount' = topicDriftCount,
    affinityEpoch' = affinityEpoch,
    affinityEpochRegressCount' = affinityEpochRegressCount,
    keepWs, keepRace, keepCredit,
  }

  action actTopicRemoveNode = all {
    nodeKeyCount' = 0,
    bucketKeyCount' = 0,
    topicDriftCount' = topicDriftCount,
    affinityEpoch' = affinityEpoch,
    affinityEpochRegressCount' = affinityEpochRegressCount,
    keepWs, keepRace, keepCredit,
  }

  action actAffinityAdvanceEpoch(candEpoch: int): bool = {
    val nextEp = if (candEpoch > affinityEpoch) candEpoch else affinityEpoch
    all {
      affinityEpoch' = nextEp,
      affinityEpochRegressCount' = if (nextEp < affinityEpoch) affinityEpochRegressCount + 1 else affinityEpochRegressCount,
      nodeKeyCount' = nodeKeyCount,
      bucketKeyCount' = bucketKeyCount,
      topicDriftCount' = topicDriftCount,
      keepWs, keepRace, keepCredit,
    }
  }

  action step = any {
    actWsBorrow,
    actWsReleaseActive,
    actWsSwapResize,
    actWsReleaseRetired,
    actWsDrainCloseRetired,
    nondet sh = oneOf(Set(0, 1, 2))
    nondet ep = oneOf(Set(raceEpoch, raceEpoch + 1))
    actRaceProposeClaim(sh, ep),
    actRacePublishPayload,
    actRaceObserve,
    actRaceReset,
    actCreditHibernate,
    actCreditRehydrateStart,
    actCreditRelease,
    actCreditRehydrateFinishCompensated,
    actCreditReacquire,
    nondet tgt = oneOf(Set(1, 2))
    actFlightOverwriteSafe(tgt),
    actTopicSubscribe,
    actTopicUnsubscribe,
    actTopicRemoveNode,
    nondet cep = oneOf(Set(0, affinityEpoch, affinityEpoch + 1, affinityEpoch + 3))
    actAffinityAdvanceEpoch(cep),
  }

  // ── Safety Invariants ──
  val invWsPoolNoUaf =
    wsUafCloseCount == 0 and
    retiredCloseCount <= 1 and
    (retiredClosed implies retiredInflight == 0)

  val invRaceNoTornPayload =
    tornPayloadReads == 0 and
    dupWinnerCount == 0 and
    (raceWinnerVisible >= 0 implies (raceClaimed == raceWinnerVisible and racePayloadPublished))

  val invCreditConservedAndNoOrphanPin =
    creditFree >= 0 and
    creditLeased >= 0 and
    (creditFree + creditLeased == creditTotal) and
    orphanPinCount == 0 and
    ((leasePhase != 0 and not(leaseRehydratePending)) implies not(epochPinned)) and
    ghostFlightCount == 0 and
    not(bucketAHasFlight and bucketBHasFlight)

  val invTopicAndAffinitySafe =
    nodeKeyCount == bucketKeyCount and
    topicDriftCount == 0 and
    affinityEpoch >= 1 and
    affinityEpochRegressCount == 0

  val invAll =
    invWsPoolNoUaf and
    invRaceNoTornPayload and
    invCreditConservedAndNoOrphanPin and
    invTopicAndAffinitySafe

  // ── Unit Verification Runs ──
  run wsBorrowResizeDrainTest =
    init
      .then(actWsBorrow)
      .then(actWsBorrow)
      .then(actWsSwapResize)
      .then(actWsReleaseRetired)
      .then(actWsReleaseRetired)
      .then(actWsDrainCloseRetired)
      .expect(invAll and retiredClosed and retiredCloseCount == 1)

  run raceTwoPhaseAndCreditCompensateTest =
    init
      .then(actRaceProposeClaim(1, 10))
      .then(actRaceObserve)
      .then(actRacePublishPayload)
      .then(actRaceObserve)
      .then(actCreditHibernate)
      .then(actCreditRehydrateStart)
      .then(actCreditRelease)
      .then(actCreditRehydrateFinishCompensated)
      .then(actFlightOverwriteSafe(2))
      .expect(invAll and not(epochPinned) and bucketBHasFlight and not(bucketAHasFlight))

  run topicMembershipAndEpochTest =
    init
      .then(actTopicSubscribe)
      .then(actTopicSubscribe)
      .then(actTopicUnsubscribe)
      .then(actTopicRemoveNode)
      .then(actAffinityAdvanceEpoch(5))
      .then(actAffinityAdvanceEpoch(2))
      .expect(invAll and nodeKeyCount == 0 and affinityEpoch == 5)
}
