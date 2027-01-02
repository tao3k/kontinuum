// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXII (Wave-15 / Defect M29a-M29c):
// Decision-Head Metal UMA Exclusive Lease, Watermark/Epoch-Bound Prefix-Anchor
// Cache Safety, and Live Dynamic-Config <-> Probationary-Distiller Coherency.

module decision_head_uma_lease_and_config_coherency_spec {

  pure val PHYS_SLOT_CAP: int = 8

  var liveConfigGen: int
  var bridgeSyncedGen: int
  var activeThinking: bool
  var activeProjMode: int
  var policyEpoch: int
  var distillerEpoch: int
  var distillerPendingCount: int
  var staleDistillerPromotions: int

  var mountLocked: bool
  var mountOwnerActor: int
  var mountLeaseGen: int
  var umaClobbers: int
  var staleResidentAborts: int
  var concurrentContentions: int

  var softSlotLimit: int
  var worldEpoch: int
  var anchorPresent: bool
  var anchorSlotId: int
  var anchorBoundSlotEpoch: int
  var anchorBoundWorldEpoch: int
  var anchorBoundPolicyEpoch: int
  var poolSlotAllocated: bool
  var poolSlotEpoch: int
  var staleAnchorRestores: int
  var drainingAnchorPins: int
  var abaSlotViolations: int
  var anchorEvictions: int

  action init = all {
    liveConfigGen' = 1,
    bridgeSyncedGen' = 1,
    activeThinking' = true,
    activeProjMode' = 1,
    policyEpoch' = 1,
    distillerEpoch' = 1,
    distillerPendingCount' = 0,
    staleDistillerPromotions' = 0,
    mountLocked' = false,
    mountOwnerActor' = 0,
    mountLeaseGen' = 1,
    umaClobbers' = 0,
    staleResidentAborts' = 0,
    concurrentContentions' = 0,
    softSlotLimit' = PHYS_SLOT_CAP,
    worldEpoch' = 1,
    anchorPresent' = false,
    anchorSlotId' = 0,
    anchorBoundSlotEpoch' = 0,
    anchorBoundWorldEpoch' = 0,
    anchorBoundPolicyEpoch' = 0,
    poolSlotAllocated' = false,
    poolSlotEpoch' = 0,
    staleAnchorRestores' = 0,
    drainingAnchorPins' = 0,
    abaSlotViolations' = 0,
    anchorEvictions' = 0,
  }

  action syncDynamicConfig(newThinking: bool, newProjMode: int, gdnTarget: int): bool =
    val semanticFlip = (newThinking != activeThinking) or (newProjMode != activeProjMode)
    val nextPolicy = if (semanticFlip) policyEpoch + 1 else policyEpoch
    val clamped = if (gdnTarget < 1) 1 else if (gdnTarget > PHYS_SLOT_CAP) PHYS_SLOT_CAP else gdnTarget
    all {
      liveConfigGen' = liveConfigGen + 1,
      bridgeSyncedGen' = liveConfigGen + 1,
      activeThinking' = newThinking,
      activeProjMode' = newProjMode,
      policyEpoch' = nextPolicy,
      distillerEpoch' = if (semanticFlip) nextPolicy else distillerEpoch,
      distillerPendingCount' = if (semanticFlip) 0 else distillerPendingCount,
      staleDistillerPromotions' = staleDistillerPromotions,
      mountLocked' = mountLocked,
      mountOwnerActor' = mountOwnerActor,
      mountLeaseGen' = mountLeaseGen,
      umaClobbers' = umaClobbers,
      staleResidentAborts' = staleResidentAborts,
      concurrentContentions' = concurrentContentions,
      softSlotLimit' = clamped,
      worldEpoch' = worldEpoch,
      anchorPresent' = anchorPresent,
      anchorSlotId' = anchorSlotId,
      anchorBoundSlotEpoch' = anchorBoundSlotEpoch,
      anchorBoundWorldEpoch' = anchorBoundWorldEpoch,
      anchorBoundPolicyEpoch' = anchorBoundPolicyEpoch,
      poolSlotAllocated' = poolSlotAllocated,
      poolSlotEpoch' = poolSlotEpoch,
      staleAnchorRestores' = staleAnchorRestores,
      drainingAnchorPins' = drainingAnchorPins,
      abaSlotViolations' = abaSlotViolations,
      anchorEvictions' = anchorEvictions,
    }

  action observeL2Candidate(reqThinking: bool): bool =
    if (reqThinking == activeThinking) all {
      liveConfigGen' = liveConfigGen,
      bridgeSyncedGen' = bridgeSyncedGen,
      activeThinking' = activeThinking,
      activeProjMode' = activeProjMode,
      policyEpoch' = policyEpoch,
      distillerEpoch' = policyEpoch,
      distillerPendingCount' = distillerPendingCount + 1,
      staleDistillerPromotions' = staleDistillerPromotions,
      mountLocked' = mountLocked,
      mountOwnerActor' = mountOwnerActor,
      mountLeaseGen' = mountLeaseGen,
      umaClobbers' = umaClobbers,
      staleResidentAborts' = staleResidentAborts,
      concurrentContentions' = concurrentContentions,
      softSlotLimit' = softSlotLimit,
      worldEpoch' = worldEpoch,
      anchorPresent' = anchorPresent,
      anchorSlotId' = anchorSlotId,
      anchorBoundSlotEpoch' = anchorBoundSlotEpoch,
      anchorBoundWorldEpoch' = anchorBoundWorldEpoch,
      anchorBoundPolicyEpoch' = anchorBoundPolicyEpoch,
      poolSlotAllocated' = poolSlotAllocated,
      poolSlotEpoch' = poolSlotEpoch,
      staleAnchorRestores' = staleAnchorRestores,
      drainingAnchorPins' = drainingAnchorPins,
      abaSlotViolations' = abaSlotViolations,
      anchorEvictions' = anchorEvictions,
    } else all {
      liveConfigGen' = liveConfigGen,
      bridgeSyncedGen' = bridgeSyncedGen,
      activeThinking' = activeThinking,
      activeProjMode' = activeProjMode,
      policyEpoch' = policyEpoch,
      distillerEpoch' = distillerEpoch,
      distillerPendingCount' = distillerPendingCount,
      staleDistillerPromotions' = staleDistillerPromotions,
      mountLocked' = mountLocked,
      mountOwnerActor' = mountOwnerActor,
      mountLeaseGen' = mountLeaseGen,
      umaClobbers' = umaClobbers,
      staleResidentAborts' = staleResidentAborts,
      concurrentContentions' = concurrentContentions,
      softSlotLimit' = softSlotLimit,
      worldEpoch' = worldEpoch,
      anchorPresent' = anchorPresent,
      anchorSlotId' = anchorSlotId,
      anchorBoundSlotEpoch' = anchorBoundSlotEpoch,
      anchorBoundWorldEpoch' = anchorBoundWorldEpoch,
      anchorBoundPolicyEpoch' = anchorBoundPolicyEpoch,
      poolSlotAllocated' = poolSlotAllocated,
      poolSlotEpoch' = poolSlotEpoch,
      staleAnchorRestores' = staleAnchorRestores,
      drainingAnchorPins' = drainingAnchorPins,
      abaSlotViolations' = abaSlotViolations,
      anchorEvictions' = anchorEvictions,
    }

  action acquireUmaLease(actorId: int): bool = all {
    actorId > 0,
    liveConfigGen' = liveConfigGen,
    bridgeSyncedGen' = bridgeSyncedGen,
    activeThinking' = activeThinking,
    activeProjMode' = activeProjMode,
    policyEpoch' = policyEpoch,
    distillerEpoch' = distillerEpoch,
    distillerPendingCount' = distillerPendingCount,
    staleDistillerPromotions' = staleDistillerPromotions,
    mountLocked' = true,
    mountOwnerActor' = if (mountLocked) mountOwnerActor else actorId,
    mountLeaseGen' = if (mountLocked) mountLeaseGen else mountLeaseGen + 1,
    umaClobbers' = umaClobbers,
    staleResidentAborts' = staleResidentAborts,
    concurrentContentions' = if (mountLocked) concurrentContentions + 1 else concurrentContentions,
    softSlotLimit' = softSlotLimit,
    worldEpoch' = worldEpoch,
    anchorPresent' = anchorPresent,
    anchorSlotId' = anchorSlotId,
    anchorBoundSlotEpoch' = anchorBoundSlotEpoch,
    anchorBoundWorldEpoch' = anchorBoundWorldEpoch,
    anchorBoundPolicyEpoch' = anchorBoundPolicyEpoch,
    poolSlotAllocated' = poolSlotAllocated,
    poolSlotEpoch' = poolSlotEpoch,
    staleAnchorRestores' = staleAnchorRestores,
    drainingAnchorPins' = drainingAnchorPins,
    abaSlotViolations' = abaSlotViolations,
    anchorEvictions' = anchorEvictions,
  }

  action evalUmaResident(actorId: int, leaseGen: int): bool =
    val ok = mountLocked and mountOwnerActor == actorId and mountLeaseGen == leaseGen
    all {
      liveConfigGen' = liveConfigGen,
      bridgeSyncedGen' = bridgeSyncedGen,
      activeThinking' = activeThinking,
      activeProjMode' = activeProjMode,
      policyEpoch' = policyEpoch,
      distillerEpoch' = distillerEpoch,
      distillerPendingCount' = distillerPendingCount,
      staleDistillerPromotions' = staleDistillerPromotions,
      mountLocked' = mountLocked,
      mountOwnerActor' = mountOwnerActor,
      mountLeaseGen' = mountLeaseGen,
      umaClobbers' = umaClobbers,
      staleResidentAborts' = if (ok) staleResidentAborts else staleResidentAborts + 1,
      concurrentContentions' = concurrentContentions,
      softSlotLimit' = softSlotLimit,
      worldEpoch' = worldEpoch,
      anchorPresent' = anchorPresent,
      anchorSlotId' = anchorSlotId,
      anchorBoundSlotEpoch' = anchorBoundSlotEpoch,
      anchorBoundWorldEpoch' = anchorBoundWorldEpoch,
      anchorBoundPolicyEpoch' = anchorBoundPolicyEpoch,
      poolSlotAllocated' = poolSlotAllocated,
      poolSlotEpoch' = poolSlotEpoch,
      staleAnchorRestores' = staleAnchorRestores,
      drainingAnchorPins' = drainingAnchorPins,
      abaSlotViolations' = abaSlotViolations,
      anchorEvictions' = anchorEvictions,
    }

  action releaseUmaLease(actorId: int): bool =
    val isOwner = mountLocked and mountOwnerActor == actorId
    all {
      liveConfigGen' = liveConfigGen,
      bridgeSyncedGen' = bridgeSyncedGen,
      activeThinking' = activeThinking,
      activeProjMode' = activeProjMode,
      policyEpoch' = policyEpoch,
      distillerEpoch' = distillerEpoch,
      distillerPendingCount' = distillerPendingCount,
      staleDistillerPromotions' = staleDistillerPromotions,
      mountLocked' = if (isOwner) false else mountLocked,
      mountOwnerActor' = if (isOwner) 0 else mountOwnerActor,
      mountLeaseGen' = mountLeaseGen,
      umaClobbers' = umaClobbers,
      staleResidentAborts' = staleResidentAborts,
      concurrentContentions' = concurrentContentions,
      softSlotLimit' = softSlotLimit,
      worldEpoch' = worldEpoch,
      anchorPresent' = anchorPresent,
      anchorSlotId' = anchorSlotId,
      anchorBoundSlotEpoch' = anchorBoundSlotEpoch,
      anchorBoundWorldEpoch' = anchorBoundWorldEpoch,
      anchorBoundPolicyEpoch' = anchorBoundPolicyEpoch,
      poolSlotAllocated' = poolSlotAllocated,
      poolSlotEpoch' = poolSlotEpoch,
      staleAnchorRestores' = staleAnchorRestores,
      drainingAnchorPins' = drainingAnchorPins,
      abaSlotViolations' = abaSlotViolations,
      anchorEvictions' = anchorEvictions,
    }

  action externalWorldShift: bool = all {
    liveConfigGen' = liveConfigGen,
    bridgeSyncedGen' = bridgeSyncedGen,
    activeThinking' = activeThinking,
    activeProjMode' = activeProjMode,
    policyEpoch' = policyEpoch,
    distillerEpoch' = distillerEpoch,
    distillerPendingCount' = distillerPendingCount,
    staleDistillerPromotions' = staleDistillerPromotions,
    mountLocked' = mountLocked,
    mountOwnerActor' = mountOwnerActor,
    mountLeaseGen' = mountLeaseGen,
    umaClobbers' = umaClobbers,
    staleResidentAborts' = staleResidentAborts,
    concurrentContentions' = concurrentContentions,
    softSlotLimit' = softSlotLimit,
    worldEpoch' = worldEpoch + 1,
    anchorPresent' = anchorPresent,
    anchorSlotId' = anchorSlotId,
    anchorBoundSlotEpoch' = anchorBoundSlotEpoch,
    anchorBoundWorldEpoch' = anchorBoundWorldEpoch,
    anchorBoundPolicyEpoch' = anchorBoundPolicyEpoch,
    poolSlotAllocated' = poolSlotAllocated,
    poolSlotEpoch' = poolSlotEpoch,
    staleAnchorRestores' = staleAnchorRestores,
    drainingAnchorPins' = drainingAnchorPins,
    abaSlotViolations' = abaSlotViolations,
    anchorEvictions' = anchorEvictions,
  }

  action poolSlotRecycle: bool = all {
    liveConfigGen' = liveConfigGen,
    bridgeSyncedGen' = bridgeSyncedGen,
    activeThinking' = activeThinking,
    activeProjMode' = activeProjMode,
    policyEpoch' = policyEpoch,
    distillerEpoch' = distillerEpoch,
    distillerPendingCount' = distillerPendingCount,
    staleDistillerPromotions' = staleDistillerPromotions,
    mountLocked' = mountLocked,
    mountOwnerActor' = mountOwnerActor,
    mountLeaseGen' = mountLeaseGen,
    umaClobbers' = umaClobbers,
    staleResidentAborts' = staleResidentAborts,
    concurrentContentions' = concurrentContentions,
    softSlotLimit' = softSlotLimit,
    worldEpoch' = worldEpoch,
    anchorPresent' = anchorPresent,
    anchorSlotId' = anchorSlotId,
    anchorBoundSlotEpoch' = anchorBoundSlotEpoch,
    anchorBoundWorldEpoch' = anchorBoundWorldEpoch,
    anchorBoundPolicyEpoch' = anchorBoundPolicyEpoch,
    poolSlotAllocated' = true,
    poolSlotEpoch' = poolSlotEpoch + 1,
    staleAnchorRestores' = staleAnchorRestores,
    drainingAnchorPins' = drainingAnchorPins,
    abaSlotViolations' = abaSlotViolations,
    anchorEvictions' = anchorEvictions,
  }

  action seedPrefixAnchor(slotId: int): bool = all {
    slotId >= 0,
    slotId < softSlotLimit,
    liveConfigGen' = liveConfigGen,
    bridgeSyncedGen' = bridgeSyncedGen,
    activeThinking' = activeThinking,
    activeProjMode' = activeProjMode,
    policyEpoch' = policyEpoch,
    distillerEpoch' = distillerEpoch,
    distillerPendingCount' = distillerPendingCount,
    staleDistillerPromotions' = staleDistillerPromotions,
    mountLocked' = mountLocked,
    mountOwnerActor' = mountOwnerActor,
    mountLeaseGen' = mountLeaseGen,
    umaClobbers' = umaClobbers,
    staleResidentAborts' = staleResidentAborts,
    concurrentContentions' = concurrentContentions,
    softSlotLimit' = softSlotLimit,
    worldEpoch' = worldEpoch,
    anchorPresent' = true,
    anchorSlotId' = slotId,
    anchorBoundSlotEpoch' = poolSlotEpoch + 1,
    anchorBoundWorldEpoch' = worldEpoch,
    anchorBoundPolicyEpoch' = policyEpoch,
    poolSlotAllocated' = true,
    poolSlotEpoch' = poolSlotEpoch + 1,
    staleAnchorRestores' = staleAnchorRestores,
    drainingAnchorPins' = drainingAnchorPins,
    abaSlotViolations' = abaSlotViolations,
    anchorEvictions' = anchorEvictions,
  }

  action usePrefixAnchor: bool =
    val cleanHit =
      anchorPresent and
      poolSlotAllocated and
      poolSlotEpoch == anchorBoundSlotEpoch and
      anchorSlotId < softSlotLimit and
      worldEpoch == anchorBoundWorldEpoch and
      policyEpoch == anchorBoundPolicyEpoch
    all {
      liveConfigGen' = liveConfigGen,
      bridgeSyncedGen' = bridgeSyncedGen,
      activeThinking' = activeThinking,
      activeProjMode' = activeProjMode,
      policyEpoch' = policyEpoch,
      distillerEpoch' = distillerEpoch,
      distillerPendingCount' = distillerPendingCount,
      staleDistillerPromotions' = staleDistillerPromotions,
      mountLocked' = mountLocked,
      mountOwnerActor' = mountOwnerActor,
      mountLeaseGen' = mountLeaseGen,
      umaClobbers' = umaClobbers,
      staleResidentAborts' = staleResidentAborts,
      concurrentContentions' = concurrentContentions,
      softSlotLimit' = softSlotLimit,
      worldEpoch' = worldEpoch,
      anchorPresent' = if (cleanHit) true else false,
      anchorSlotId' = anchorSlotId,
      anchorBoundSlotEpoch' = anchorBoundSlotEpoch,
      anchorBoundWorldEpoch' = anchorBoundWorldEpoch,
      anchorBoundPolicyEpoch' = anchorBoundPolicyEpoch,
      poolSlotAllocated' = poolSlotAllocated,
      poolSlotEpoch' = poolSlotEpoch,
      staleAnchorRestores' = staleAnchorRestores,
      drainingAnchorPins' = drainingAnchorPins,
      abaSlotViolations' = abaSlotViolations,
      anchorEvictions' = if (cleanHit) anchorEvictions else anchorEvictions + 1,
    }

  action step = any {
    nondet th = oneOf(Set(true, false))
    nondet pm = oneOf(Set(0, 1, 2, 3))
    nondet gdn = oneOf(Set(2, 4, 6, 8))
    syncDynamicConfig(th, pm, gdn),
    nondet rth = oneOf(Set(true, false))
    observeL2Candidate(rth),
    nondet aid = oneOf(Set(1, 2, 3))
    acquireUmaLease(aid),
    nondet aid = oneOf(Set(1, 2, 3))
    nondet lg = oneOf(Set(1, 2, 3, 4))
    evalUmaResident(aid, lg),
    nondet aid = oneOf(Set(1, 2, 3))
    releaseUmaLease(aid),
    externalWorldShift,
    poolSlotRecycle,
    nondet sid = oneOf(Set(0, 1, 2, 3, 4, 5, 6, 7))
    seedPrefixAnchor(sid),
    usePrefixAnchor,
  }

  val invAll =
    policyEpoch >= 1 and
    worldEpoch >= 1 and
    softSlotLimit >= 1 and
    softSlotLimit <= PHYS_SLOT_CAP and
    staleDistillerPromotions == 0 and
    umaClobbers == 0 and
    staleAnchorRestores == 0 and
    drainingAnchorPins == 0 and
    abaSlotViolations == 0 and
    (distillerPendingCount == 0 or distillerEpoch == policyEpoch) and
    (if (mountLocked) mountOwnerActor > 0 else mountOwnerActor == 0)

  run m29aSemanticFlipPurgesDistillerTest =
    init
      .then(observeL2Candidate(true))
      .then(observeL2Candidate(true))
      .then(observeL2Candidate(false))
      .expect(distillerPendingCount == 2)
      .then(syncDynamicConfig(false, 2, 4))
      .expect(policyEpoch == 2 and distillerPendingCount == 0 and invAll)

  run m29aResourceOnlyPreservesWarmDistillerTest =
    init
      .then(observeL2Candidate(true))
      .then(syncDynamicConfig(true, 1, 4))
      .expect(policyEpoch == 1 and distillerPendingCount == 1 and softSlotLimit == 4 and invAll)

  run m29bUmaLeaseExcludesContendingActorTest =
    init
      .then(acquireUmaLease(1))
      .then(acquireUmaLease(2))
      .then(evalUmaResident(2, mountLeaseGen))
      .then(evalUmaResident(1, mountLeaseGen - 1))
      .expect(mountOwnerActor == 1 and concurrentContentions == 1 and staleResidentAborts == 2 and umaClobbers == 0)
      .then(releaseUmaLease(2))
      .expect(mountLocked == true and mountOwnerActor == 1)
      .then(releaseUmaLease(1))
      .expect(mountLocked == false and mountOwnerActor == 0 and invAll)

  run m29cDrainingWatermarkEvictsPrefixAnchorTest =
    init
      .then(seedPrefixAnchor(5))
      .then(syncDynamicConfig(true, 1, 4))
      .then(usePrefixAnchor)
      .expect(anchorPresent == false and anchorEvictions == 1 and drainingAnchorPins == 0 and invAll)

  run m29cWorldAndAbaDriftEvictPrefixAnchorTest =
    init
      .then(seedPrefixAnchor(1))
      .then(externalWorldShift)
      .then(usePrefixAnchor)
      .expect(anchorPresent == false and anchorEvictions == 1)
      .then(seedPrefixAnchor(1))
      .then(poolSlotRecycle)
      .then(usePrefixAnchor)
      .expect(anchorPresent == false and anchorEvictions == 2 and abaSlotViolations == 0 and invAll)
}
