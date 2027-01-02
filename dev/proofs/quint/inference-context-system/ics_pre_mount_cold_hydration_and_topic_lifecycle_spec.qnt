// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPreMountColdHydrationAndTopicLifecycleSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_pre_mount_cold_hydration_and_topic_lifecycle_base {
  var liveEpoch: int
  var capPerLayer: int
  var baseCoreCap: int
  var floorAnchorCount: int
  var baseWiredSlots: int
  var dynamicLiveSlots: int
  var completedEpoch: int
  var maxMutatedGpuEpoch: int
  var preMountFills: int
  var departedCutReclaims: int
  var topicShiftRemoves: int
  var topicRecallExpands: int
  var stableCorePromotions: int
  var preadvanceCoalesces: int
  var stalePreMountErr: int
  var preMountOverflowErr: int
  var baseReclaimErr: int
  var incomingReclaimErr: int
  var crossTenantTopicErr: int
  var sameTopicRemoveErr: int
  var floorPromoteErr: int
  var maskOverflowErr: int

  action init = all {
    liveEpoch' = 1,
    capPerLayer' = 29,
    baseCoreCap' = 11,
    floorAnchorCount' = 4,
    baseWiredSlots' = 0,
    dynamicLiveSlots' = 0,
    completedEpoch' = 1,
    maxMutatedGpuEpoch' = 0,
    preMountFills' = 0,
    departedCutReclaims' = 0,
    topicShiftRemoves' = 0,
    topicRecallExpands' = 0,
    stableCorePromotions' = 0,
    preadvanceCoalesces' = 0,
    stalePreMountErr' = 0,
    preMountOverflowErr' = 0,
    baseReclaimErr' = 0,
    incomingReclaimErr' = 0,
    crossTenantTopicErr' = 0,
    sameTopicRemoveErr' = 0,
    floorPromoteErr' = 0,
    maskOverflowErr' = 0,
  }

  action warmBaseCoreCalibrate: bool = all {
    (baseWiredSlots < baseCoreCap),
    ((baseWiredSlots + dynamicLiveSlots) < capPerLayer),
    baseWiredSlots' = (baseWiredSlots + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, dynamicLiveSlots' = dynamicLiveSlots, completedEpoch' = completedEpoch,
    maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands, stableCorePromotions' = stableCorePromotions,
    preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr,
    sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action preMountReclaimDepartedCut: bool = all {
    (0 < dynamicLiveSlots),
    dynamicLiveSlots' = (dynamicLiveSlots - 1),
    maxMutatedGpuEpoch' = completedEpoch,
    departedCutReclaims' = (departedCutReclaims + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, completedEpoch' = completedEpoch,
    preMountFills' = preMountFills, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands, stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr,
    preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr, sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr,
    maskOverflowErr' = maskOverflowErr,
  }

  action preMountZeroEvictFill: bool = all {
    ((baseWiredSlots + dynamicLiveSlots) < capPerLayer),
    dynamicLiveSlots' = (dynamicLiveSlots + 1),
    preMountFills' = (preMountFills + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, completedEpoch' = completedEpoch,
    maxMutatedGpuEpoch' = maxMutatedGpuEpoch, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands, stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces,
    stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr, sameTopicRemoveErr' = sameTopicRemoveErr,
    floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action freeTopicShiftRemove: bool = all {
    (0 < dynamicLiveSlots),
    dynamicLiveSlots' = (dynamicLiveSlots - 1),
    maxMutatedGpuEpoch' = completedEpoch,
    topicShiftRemoves' = (topicShiftRemoves + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, completedEpoch' = completedEpoch,
    preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicRecallExpands' = topicRecallExpands, stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr,
    preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr, sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr,
    maskOverflowErr' = maskOverflowErr,
  }

  action freeTopicRecallExpand: bool = all {
    ((baseWiredSlots + dynamicLiveSlots) < capPerLayer),
    dynamicLiveSlots' = (dynamicLiveSlots + 1),
    topicRecallExpands' = (topicRecallExpands + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, completedEpoch' = completedEpoch,
    maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces,
    stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr, sameTopicRemoveErr' = sameTopicRemoveErr,
    floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action promoteCrossTopicBaseCore: bool = all {
    (floorAnchorCount < baseWiredSlots),
    maxMutatedGpuEpoch' = completedEpoch,
    stableCorePromotions' = (stableCorePromotions + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    completedEpoch' = completedEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands, preadvanceCoalesces' = preadvanceCoalesces,
    stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr, sameTopicRemoveErr' = sameTopicRemoveErr,
    floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action prefixPreadvanceCoalesce: bool = all {
    preadvanceCoalesces' = (preadvanceCoalesces + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands,
    stableCorePromotions' = stableCorePromotions, stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr,
    sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action completeGpuEpoch: bool = all {
    completedEpoch' = (completedEpoch + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands, stableCorePromotions' = stableCorePromotions,
    preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr,
    sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action bumpCorpusEpochFlush: bool = all {
    liveEpoch' = (liveEpoch + 1),
    dynamicLiveSlots' = 0,
    maxMutatedGpuEpoch' = completedEpoch,
    capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, completedEpoch' = completedEpoch, preMountFills' = preMountFills,
    departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands, stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr,
    preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr, sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr,
    maskOverflowErr' = maskOverflowErr,
  }

  action baseStep = any {
    warmBaseCoreCalibrate,
    preMountReclaimDepartedCut,
    preMountZeroEvictFill,
    freeTopicShiftRemove,
    freeTopicRecallExpand,
    promoteCrossTopicBaseCore,
    prefixPreadvanceCoalesce,
    completeGpuEpoch,
    bumpCorpusEpochFlush,
  }

  val nd12PreMountUmaAndQuiescenceInv = and {
    (floorAnchorCount <= baseCoreCap),
    (baseCoreCap <= capPerLayer),
    (baseWiredSlots <= baseCoreCap),
    ((baseWiredSlots + dynamicLiveSlots) <= capPerLayer),
    (maxMutatedGpuEpoch <= completedEpoch)
  }
  val zeroNd12FaultsInv = and {
    (stalePreMountErr == 0),
    (preMountOverflowErr == 0),
    (baseReclaimErr == 0),
    (incomingReclaimErr == 0),
    (crossTenantTopicErr == 0),
    (sameTopicRemoveErr == 0),
    (floorPromoteErr == 0),
    (maskOverflowErr == 0)
  }

  val invAll = all {
    nd12PreMountUmaAndQuiescenceInv,
    zeroNd12FaultsInv,
  }
}

module ics_pre_mount_cold_hydration_and_topic_lifecycle_spec {
  import ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*
  export ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*

  action step = baseStep

  run nd12PreMountAndTopicLifecycleRun =
    init
      .then(warmBaseCoreCalibrate)
      .then(warmBaseCoreCalibrate)
      .then(warmBaseCoreCalibrate)
      .then(warmBaseCoreCalibrate)
      .then(warmBaseCoreCalibrate)
      .then(preMountZeroEvictFill)
      .then(preMountZeroEvictFill)
      .then(completeGpuEpoch)
      .then(preMountReclaimDepartedCut)
      .then(preMountZeroEvictFill)
      .then(freeTopicRecallExpand)
      .then(completeGpuEpoch)
      .then(freeTopicShiftRemove)
      .then(promoteCrossTopicBaseCore)
      .then(prefixPreadvanceCoalesce)
      .then(bumpCorpusEpochFlush)
      .expect(and {
    (floorAnchorCount <= baseCoreCap),
    (baseCoreCap <= capPerLayer),
    (baseWiredSlots <= baseCoreCap),
    ((baseWiredSlots + dynamicLiveSlots) <= capPerLayer),
    (maxMutatedGpuEpoch <= completedEpoch),
    (stalePreMountErr == 0),
    (preMountOverflowErr == 0),
    (baseReclaimErr == 0),
    (incomingReclaimErr == 0),
    (crossTenantTopicErr == 0),
    (sameTopicRemoveErr == 0),
    (floorPromoteErr == 0),
    (maskOverflowErr == 0)
  })
}

module neg1_nd12_stale_pre_mount {
  import ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*

  action attackStalePreMountHydrate: bool = all {
    stalePreMountErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands,
    stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr,
    sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action step = any {
    baseStep,
    attackStalePreMountHydrate,
  }
}

module neg2_nd12_pre_mount_overflow {
  import ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*

  action attackPreMountUmaOverflow: bool = all {
    preMountOverflowErr' = 1,
    dynamicLiveSlots' = (capPerLayer + 2),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, completedEpoch' = completedEpoch,
    maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands, stableCorePromotions' = stableCorePromotions,
    preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr, sameTopicRemoveErr' = sameTopicRemoveErr,
    floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action step = any {
    baseStep,
    attackPreMountUmaOverflow,
  }
}

module neg3_nd12_base_core_reclaim {
  import ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*

  action attackReclaimBaseCoreSlot: bool = all {
    baseReclaimErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands,
    stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr,
    sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action step = any {
    baseStep,
    attackReclaimBaseCoreSlot,
  }
}

module neg4_nd12_incoming_cut_reclaim {
  import ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*

  action attackReclaimIncomingExpert: bool = all {
    incomingReclaimErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands,
    stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, crossTenantTopicErr' = crossTenantTopicErr,
    sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action step = any {
    baseStep,
    attackReclaimIncomingExpert,
  }
}

module neg5_nd12_cross_tenant_topic {
  import ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*

  action attackCrossTenantTopicRecall: bool = all {
    crossTenantTopicErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands,
    stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr,
    sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action step = any {
    baseStep,
    attackCrossTenantTopicRecall,
  }
}

module neg6_nd12_same_topic_remove {
  import ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*

  action attackRemoveSameTopic: bool = all {
    sameTopicRemoveErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands,
    stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr,
    crossTenantTopicErr' = crossTenantTopicErr, floorPromoteErr' = floorPromoteErr, maskOverflowErr' = maskOverflowErr,
  }

  action step = any {
    baseStep,
    attackRemoveSameTopic,
  }
}

module neg7_nd12_floor_promote {
  import ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*

  action attackPromoteIntoFloorAnchor: bool = all {
    floorPromoteErr' = 1,
    maxMutatedGpuEpoch' = (completedEpoch + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    completedEpoch' = completedEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands, stableCorePromotions' = stableCorePromotions,
    preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr, crossTenantTopicErr' = crossTenantTopicErr,
    sameTopicRemoveErr' = sameTopicRemoveErr, maskOverflowErr' = maskOverflowErr,
  }

  action step = any {
    baseStep,
    attackPromoteIntoFloorAnchor,
  }
}

module neg8_nd12_mask_overflow {
  import ics_pre_mount_cold_hydration_and_topic_lifecycle_base.*

  action attackPrefixPreadvanceMaskOverflow: bool = all {
    maskOverflowErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, floorAnchorCount' = floorAnchorCount, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    completedEpoch' = completedEpoch, maxMutatedGpuEpoch' = maxMutatedGpuEpoch, preMountFills' = preMountFills, departedCutReclaims' = departedCutReclaims, topicShiftRemoves' = topicShiftRemoves, topicRecallExpands' = topicRecallExpands,
    stableCorePromotions' = stableCorePromotions, preadvanceCoalesces' = preadvanceCoalesces, stalePreMountErr' = stalePreMountErr, preMountOverflowErr' = preMountOverflowErr, baseReclaimErr' = baseReclaimErr, incomingReclaimErr' = incomingReclaimErr,
    crossTenantTopicErr' = crossTenantTopicErr, sameTopicRemoveErr' = sameTopicRemoveErr, floorPromoteErr' = floorPromoteErr,
  }

  action step = any {
    baseStep,
    attackPrefixPreadvanceMaskOverflow,
  }
}
