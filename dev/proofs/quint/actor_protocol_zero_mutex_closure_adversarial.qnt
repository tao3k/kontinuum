// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorZeroMutexClosureSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Zero-Mutex Actor Closure.

module actor_protocol_zero_mutex_closure_adversarial {
  import actor_protocol_zero_mutex_closure_spec.* from "./actor_protocol_zero_mutex_closure_spec"

  action faultDualSingleFlightLeader: bool = all {
    (sfActiveLeaders == 1),
    sfActiveLeaders' = 2,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned, sfLeaderCount' = sfLeaderCount, sfMemoValid' = sfMemoValid, sfMemoZoneMask' = sfMemoZoneMask,
    sfDirtyMask' = sfDirtyMask, mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled, mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch, ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose, peerPresent' = peerPresent, peerHookFires' = peerHookFires, clusterEpoch' = clusterEpoch,
    workerEpoch' = workerEpoch, bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action faultStaleMemoOnDirtyZone: bool = all {
    (sfDirtyMask != 0),
    sfMemoValid' = true,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned, sfActiveLeaders' = sfActiveLeaders, sfLeaderCount' = sfLeaderCount, sfMemoZoneMask' = sfMemoZoneMask,
    sfDirtyMask' = sfDirtyMask, mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled, mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase, mkvRegSnapMask' = mkvRegSnapMask,
    ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch, ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch,
    ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose, peerPresent' = peerPresent, peerHookFires' = peerHookFires, clusterEpoch' = clusterEpoch,
    workerEpoch' = workerEpoch, bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action faultMerkleUnretractedSettled: bool = all {
    mkvRegPhase' = 3,
    mkvWaterMask' = 1,
    mkvChainValidLen' = 4,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned, sfActiveLeaders' = sfActiveLeaders, sfLeaderCount' = sfLeaderCount, sfMemoValid' = sfMemoValid,
    sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask, mkvChainInstalled' = mkvChainInstalled, mkvRegSnapMask' = mkvRegSnapMask, ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen,
    ohSnapEpoch' = ohSnapEpoch, ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch, ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed,
    ohDoubleClose' = ohDoubleClose, peerPresent' = peerPresent, peerHookFires' = peerHookFires, clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch, bumpPhaseA' = bumpPhaseA,
    bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  action faultOffheapClientLeakOnClose: bool = all {
    ohClosed' = true,
    ohSnapOpen' = false,
    ohRekeyPhase' = 2,
    ohClientsOpened' = 2,
    ohClientsClosed' = 1,
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned, sfActiveLeaders' = sfActiveLeaders, sfLeaderCount' = sfLeaderCount, sfMemoValid' = sfMemoValid,
    sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask, mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled, mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase,
    mkvRegSnapMask' = mkvRegSnapMask, ohSnapEpoch' = ohSnapEpoch, ohRekeyBaseEpoch' = ohRekeyBaseEpoch, ohRekeyTargetEpoch' = ohRekeyTargetEpoch, ohDoubleClose' = ohDoubleClose, peerPresent' = peerPresent,
    peerHookFires' = peerHookFires, clusterEpoch' = clusterEpoch, workerEpoch' = workerEpoch, bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB,
    bumpEpB' = bumpEpB,
  }

  action faultClusterEpochRegression: bool = all {
    workerEpoch' = (clusterEpoch + 1),
    sfActorState' = sfActorState, sfLiveOwner' = sfLiveOwner, sfLivePoisoned' = sfLivePoisoned, sfActiveLeaders' = sfActiveLeaders, sfLeaderCount' = sfLeaderCount, sfMemoValid' = sfMemoValid,
    sfMemoZoneMask' = sfMemoZoneMask, sfDirtyMask' = sfDirtyMask, mkvWaterMask' = mkvWaterMask, mkvChainInstalled' = mkvChainInstalled, mkvChainValidLen' = mkvChainValidLen, mkvRegPhase' = mkvRegPhase,
    mkvRegSnapMask' = mkvRegSnapMask, ohClosed' = ohClosed, ohSnapOpen' = ohSnapOpen, ohSnapEpoch' = ohSnapEpoch, ohRekeyPhase' = ohRekeyPhase, ohRekeyBaseEpoch' = ohRekeyBaseEpoch,
    ohRekeyTargetEpoch' = ohRekeyTargetEpoch, ohClientsOpened' = ohClientsOpened, ohClientsClosed' = ohClientsClosed, ohDoubleClose' = ohDoubleClose, peerPresent' = peerPresent, peerHookFires' = peerHookFires,
    clusterEpoch' = clusterEpoch, bumpPhaseA' = bumpPhaseA, bumpEpA' = bumpEpA, bumpPhaseB' = bumpPhaseB, bumpEpB' = bumpEpB,
  }

  run actorZeroMutexFourPlaneClosureTest =
    init
      .then(sfTryElectOrFollow(1))
      .then(sfTryElectOrFollow(2))
      .then(sfRetractZone)
      .then(sfLeaderComplete(1))
      .then(mkvRegReadWatermark)
      .then(mkvRetractZone)
      .then(mkvRegInstall)
      .then(mkvRegRecheck)
      .then(ohRekeyDial)
      .then(ohCloseSwap)
      .then(ohRekeyCommitCas)
      .then(peerTryRemove)
      .then(peerTryRemove)
      .then(clusterBumpFetchA)
      .then(clusterBumpFetchB)
      .then(clusterSyncWorkerB)
      .then(clusterSyncWorkerA)
      .expect(and {
    invAllZeroMutexInterleavings,
    (sfLeaderCount == 1),
    (mkvChainValidLen == 2),
    ohClosed,
    (peerHookFires == 1),
    (workerEpoch == 3)
  })

  run faultDualSingleFlightLeaderRefutedTest =
    init
      .then(sfTryElectOrFollow(1))
      .then(faultDualSingleFlightLeader)
      .expect(not(invAllZeroMutexInterleavings))

  run faultStaleMemoOnDirtyZoneRefutedTest =
    init
      .then(sfRetractZone)
      .then(faultStaleMemoOnDirtyZone)
      .expect(not(invAllZeroMutexInterleavings))

  run faultMerkleUnretractedSettledRefutedTest =
    init
      .then(faultMerkleUnretractedSettled)
      .expect(not(invAllZeroMutexInterleavings))

  run faultOffheapClientLeakOnCloseRefutedTest =
    init
      .then(faultOffheapClientLeakOnClose)
      .expect(not(invAllZeroMutexInterleavings))

  run faultClusterEpochRegressionRefutedTest =
    init
      .then(faultClusterEpochRegression)
      .expect(not(invAllZeroMutexInterleavings))
}
