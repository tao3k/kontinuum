// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorDataPlaneLifecycleSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Actor Data-Plane Lifecycle.

module actor_data_plane_lifecycle_adversarial {
  import actor_data_plane_lifecycle_spec.* from "./actor_data_plane_lifecycle_spec"

  action faultPrematureUnmapWithActiveOps: bool = all {
    (dpActiveOps > 0),
    dpUnmappedOrPurged' = true,
    dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps, dpDrainPosted' = dpDrainPosted, dpCloseClaimed' = dpCloseClaimed, dpUseAfterUnmap' = dpUseAfterUnmap, dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState, stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed, stEntrySlabs' = stEntrySlabs, stLiveCounter' = stLiveCounter, stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts, stLatePutInFlight' = stLatePutInFlight, supClock' = supClock, supWindowLen' = supWindowLen, supEscalated' = supEscalated, supRestartCount' = supRestartCount,
    drpSent' = drpSent, drpPostedCount' = drpPostedCount, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action faultDoubleCloseClaim: bool = all {
    (dpCloseClaimed == 1),
    dpCloseClaimed' = 2,
    dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps, dpDrainPosted' = dpDrainPosted, dpUnmappedOrPurged' = dpUnmappedOrPurged, dpUseAfterUnmap' = dpUseAfterUnmap, dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState, stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed, stEntrySlabs' = stEntrySlabs, stLiveCounter' = stLiveCounter, stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts, stLatePutInFlight' = stLatePutInFlight, supClock' = supClock, supWindowLen' = supWindowLen, supEscalated' = supEscalated, supRestartCount' = supRestartCount,
    drpSent' = drpSent, drpPostedCount' = drpPostedCount, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action faultDrainPostedBeforeZeroOps: bool = all {
    (dpActiveOps > 0),
    dpDrainPosted' = true,
    dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps, dpCloseClaimed' = dpCloseClaimed, dpUnmappedOrPurged' = dpUnmappedOrPurged, dpUseAfterUnmap' = dpUseAfterUnmap, dpPostCloseOrphan' = dpPostCloseOrphan,
    dpSenderState' = dpSenderState, stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed, stEntrySlabs' = stEntrySlabs, stLiveCounter' = stLiveCounter, stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts, stLatePutInFlight' = stLatePutInFlight, supClock' = supClock, supWindowLen' = supWindowLen, supEscalated' = supEscalated, supRestartCount' = supRestartCount,
    drpSent' = drpSent, drpPostedCount' = drpPostedCount, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action faultStageLiveCounterLeak: bool = all {
    stLiveCounter' = (stLiveCounter + 1),
    dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps, dpDrainPosted' = dpDrainPosted, dpCloseClaimed' = dpCloseClaimed, dpUnmappedOrPurged' = dpUnmappedOrPurged, dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan, dpSenderState' = dpSenderState, stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed, stEntrySlabs' = stEntrySlabs, stReleasedCounter' = stReleasedCounter,
    stTotalPuts' = stTotalPuts, stLatePutInFlight' = stLatePutInFlight, supClock' = supClock, supWindowLen' = supWindowLen, supEscalated' = supEscalated, supRestartCount' = supRestartCount,
    drpSent' = drpSent, drpPostedCount' = drpPostedCount, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action faultRestartWindowOverflow: bool = all {
    supWindowLen' = (MAX_RESTARTS + 1),
    dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps, dpDrainPosted' = dpDrainPosted, dpCloseClaimed' = dpCloseClaimed, dpUnmappedOrPurged' = dpUnmappedOrPurged, dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan, dpSenderState' = dpSenderState, stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed, stEntrySlabs' = stEntrySlabs, stLiveCounter' = stLiveCounter,
    stReleasedCounter' = stReleasedCounter, stTotalPuts' = stTotalPuts, stLatePutInFlight' = stLatePutInFlight, supClock' = supClock, supEscalated' = supEscalated, supRestartCount' = supRestartCount,
    drpSent' = drpSent, drpPostedCount' = drpPostedCount, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  action faultDuplicateDirectReplyPost: bool = all {
    (drpPostedCount == 1),
    drpPostedCount' = 2,
    dpClosedBit' = dpClosedBit, dpActiveOps' = dpActiveOps, dpDrainPosted' = dpDrainPosted, dpCloseClaimed' = dpCloseClaimed, dpUnmappedOrPurged' = dpUnmappedOrPurged, dpUseAfterUnmap' = dpUseAfterUnmap,
    dpPostCloseOrphan' = dpPostCloseOrphan, dpSenderState' = dpSenderState, stEntryPresent' = stEntryPresent, stEntryClosed' = stEntryClosed, stEntrySlabs' = stEntrySlabs, stLiveCounter' = stLiveCounter,
    stReleasedCounter' = stReleasedCounter, stTotalPuts' = stTotalPuts, stLatePutInFlight' = stLatePutInFlight, supClock' = supClock, supWindowLen' = supWindowLen, supEscalated' = supEscalated,
    supRestartCount' = supRestartCount, drpSent' = drpSent, drpCallerMailboxCorrupted' = drpCallerMailboxCorrupted,
  }

  run actorDataPlaneFullConvergenceTest =
    init
      .then(dpEnter(1))
      .then(dpBeginClose)
      .then(dpEnter(2))
      .then(dpExit(1))
      .then(dpCompleteUnmapOrPurge)
      .then(stGetOrCreateAndBeginPut)
      .then(stFinishPutCas)
      .then(stGetOrCreateAndBeginPut)
      .then(stStealOrPurgeEntry)
      .then(stFinishPutCas)
      .then(supCasFault)
      .then(supCasFault)
      .then(supCasFault)
      .then(drpSendAndReply)
      .then(drpSendAndReply)
      .expect(and {
    invAll,
    dpUnmappedOrPurged,
    (stLiveCounter == 0),
    (stReleasedCounter == 2),
    supEscalated,
    (drpPostedCount == 1)
  })

  run faultPrematureUnmapWithActiveOpsRefutedTest =
    init
      .then(dpEnter(1))
      .then(faultPrematureUnmapWithActiveOps)
      .expect(not(invAll))

  run faultDoubleCloseClaimRefutedTest =
    init
      .then(dpBeginClose)
      .then(faultDoubleCloseClaim)
      .expect(not(invAll))

  run faultDrainPostedBeforeZeroOpsRefutedTest =
    init
      .then(dpEnter(1))
      .then(dpBeginClose)
      .then(faultDrainPostedBeforeZeroOps)
      .expect(not(invAll))

  run faultStageLiveCounterLeakRefutedTest =
    init
      .then(stGetOrCreateAndBeginPut)
      .then(stFinishPutCas)
      .then(faultStageLiveCounterLeak)
      .expect(not(invAll))

  run faultRestartWindowOverflowRefutedTest =
    init
      .then(faultRestartWindowOverflow)
      .expect(not(invAll))

  run faultDuplicateDirectReplyPostRefutedTest =
    init
      .then(drpSendAndReply)
      .then(drpSendAndReply)
      .then(faultDuplicateDirectReplyPost)
      .expect(not(invAll))
}
