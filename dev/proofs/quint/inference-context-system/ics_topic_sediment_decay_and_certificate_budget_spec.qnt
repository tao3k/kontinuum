// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTopicSedimentDecayAndCertificateBudgetSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_topic_sediment_decay_and_certificate_budget_base {
  var liveEpoch: int
  var turnClock: int
  var maxTopicEntries: int
  var topicEntryCount: int
  var capPerLayer: int
  var baseCoreCap: int
  var baseWiredSlots: int
  var dynamicLiveSlots: int
  var callerFloorRank: int
  var effCertRank: int
  var cs32Rank: int
  var holoRank: int
  var slabRank: int
  var sedimentHydrates: int
  var sedimentSaves: int
  var staleEvictions: int
  var markovPrefetches: int
  var crossTenantSedErr: int
  var badDigestSedErr: int
  var expiredRecallErr: int
  var registryOverflowErr: int
  var floorWeakenErr: int
  var triAccelDesyncErr: int
  var crossTenantMarkovErr: int
  var markovOverflowErr: int

  action init = all {
    liveEpoch' = 1,
    turnClock' = 0,
    maxTopicEntries' = 64,
    topicEntryCount' = 0,
    capPerLayer' = 29,
    baseCoreCap' = 11,
    baseWiredSlots' = 11,
    dynamicLiveSlots' = 0,
    callerFloorRank' = 0,
    effCertRank' = 2,
    cs32Rank' = 2,
    holoRank' = 2,
    slabRank' = 2,
    sedimentHydrates' = 0,
    sedimentSaves' = 0,
    staleEvictions' = 0,
    markovPrefetches' = 0,
    crossTenantSedErr' = 0,
    badDigestSedErr' = 0,
    expiredRecallErr' = 0,
    registryOverflowErr' = 0,
    floorWeakenErr' = 0,
    triAccelDesyncErr' = 0,
    crossTenantMarkovErr' = 0,
    markovOverflowErr' = 0,
  }

  action hydrateSignedTopicSediment: bool = all {
    (topicEntryCount < maxTopicEntries),
    topicEntryCount' = (topicEntryCount + 1),
    sedimentHydrates' = (sedimentHydrates + 1),
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots,
    dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
    sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr,
    registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action commitTopicTurnAndSave: bool = all {
    (topicEntryCount < maxTopicEntries),
    turnClock' = (turnClock + 1),
    topicEntryCount' = (topicEntryCount + 1),
    sedimentSaves' = (sedimentSaves + 1),
    liveEpoch' = liveEpoch, maxTopicEntries' = maxTopicEntries, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots,
    callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank, sedimentHydrates' = sedimentHydrates,
    staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr,
    floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action commitTopicTurnEvictOldest: bool = all {
    (topicEntryCount == maxTopicEntries),
    turnClock' = (turnClock + 1),
    staleEvictions' = (staleEvictions + 1),
    sedimentSaves' = (sedimentSaves + 1),
    liveEpoch' = liveEpoch, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots,
    dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
    sedimentHydrates' = sedimentHydrates, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr,
    floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action pruneExpiredTopicEntry: bool = all {
    (0 < topicEntryCount),
    topicEntryCount' = (topicEntryCount - 1),
    staleEvictions' = (staleEvictions + 1),
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots,
    dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
    sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr,
    registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action morphCertTriAccelRelax: bool = all {
    (callerFloorRank < effCertRank),
    effCertRank' = (effCertRank - 1),
    cs32Rank' = (effCertRank - 1),
    holoRank' = (effCertRank - 1),
    slabRank' = (effCertRank - 1),
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions,
    markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr,
    triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action morphCertTriAccelTighten: bool = all {
    effCertRank' = 2,
    cs32Rank' = 2,
    holoRank' = 2,
    slabRank' = 2,
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions,
    markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr,
    triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action issueMarkovAdvisory: bool = all {
    (0 < topicEntryCount),
    markovPrefetches' = (markovPrefetches + 1),
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr,
    expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action bumpCorpusEpochFlush: bool = all {
    liveEpoch' = (liveEpoch + 1),
    topicEntryCount' = 0,
    dynamicLiveSlots' = 0,
    turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots, callerFloorRank' = callerFloorRank,
    effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank, sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves,
    staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr,
    floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action baseStep = any {
    hydrateSignedTopicSediment,
    commitTopicTurnAndSave,
    commitTopicTurnEvictOldest,
    pruneExpiredTopicEntry,
    morphCertTriAccelRelax,
    morphCertTriAccelTighten,
    issueMarkovAdvisory,
    bumpCorpusEpochFlush,
  }

  val nd13SedimentAndTriAccelInv = and {
    (topicEntryCount <= maxTopicEntries),
    (baseCoreCap <= capPerLayer),
    (baseWiredSlots <= baseCoreCap),
    ((baseWiredSlots + dynamicLiveSlots) <= capPerLayer),
    (callerFloorRank <= effCertRank),
    (effCertRank <= 2),
    (cs32Rank == effCertRank),
    (holoRank == effCertRank),
    (slabRank == effCertRank)
  }
  val zeroNd13FaultsInv = and {
    (crossTenantSedErr == 0),
    (badDigestSedErr == 0),
    (expiredRecallErr == 0),
    (registryOverflowErr == 0),
    (floorWeakenErr == 0),
    (triAccelDesyncErr == 0),
    (crossTenantMarkovErr == 0),
    (markovOverflowErr == 0)
  }

  val invAll = all {
    nd13SedimentAndTriAccelInv,
    zeroNd13FaultsInv,
  }
}

module ics_topic_sediment_decay_and_certificate_budget_spec {
  import ics_topic_sediment_decay_and_certificate_budget_base.*
  export ics_topic_sediment_decay_and_certificate_budget_base.*

  action step = baseStep

  run nd13TopicSedimentAndCertBudgetRun =
    init
      .then(hydrateSignedTopicSediment)
      .then(commitTopicTurnAndSave)
      .then(morphCertTriAccelRelax)
      .then(issueMarkovAdvisory)
      .then(commitTopicTurnAndSave)
      .then(pruneExpiredTopicEntry)
      .then(morphCertTriAccelTighten)
      .then(bumpCorpusEpochFlush)
      .expect(and {
    (topicEntryCount <= maxTopicEntries),
    (baseCoreCap <= capPerLayer),
    (baseWiredSlots <= baseCoreCap),
    ((baseWiredSlots + dynamicLiveSlots) <= capPerLayer),
    (callerFloorRank <= effCertRank),
    (effCertRank <= 2),
    (cs32Rank == effCertRank),
    (holoRank == effCertRank),
    (slabRank == effCertRank),
    (crossTenantSedErr == 0),
    (badDigestSedErr == 0),
    (expiredRecallErr == 0),
    (registryOverflowErr == 0),
    (floorWeakenErr == 0),
    (triAccelDesyncErr == 0),
    (crossTenantMarkovErr == 0),
    (markovOverflowErr == 0)
  })
}

module neg1_nd13_cross_tenant_sediment {
  import ics_topic_sediment_decay_and_certificate_budget_base.*

  action attackCrossTenantTopicSediment: bool = all {
    crossTenantSedErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, badDigestSedErr' = badDigestSedErr,
    expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action step = any {
    baseStep,
    attackCrossTenantTopicSediment,
  }
}

module neg2_nd13_bad_digest_sediment {
  import ics_topic_sediment_decay_and_certificate_budget_base.*

  action attackBadDigestTopicSediment: bool = all {
    badDigestSedErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr,
    expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action step = any {
    baseStep,
    attackBadDigestTopicSediment,
  }
}

module neg3_nd13_expired_topic_recall {
  import ics_topic_sediment_decay_and_certificate_budget_base.*

  action attackExpiredTopicRecall: bool = all {
    expiredRecallErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr,
    badDigestSedErr' = badDigestSedErr, registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action step = any {
    baseStep,
    attackExpiredTopicRecall,
  }
}

module neg4_nd13_registry_overflow {
  import ics_topic_sediment_decay_and_certificate_budget_base.*

  action attackTopicRegistryOverflow: bool = all {
    registryOverflowErr' = 1,
    topicEntryCount' = (maxTopicEntries + 2),
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, baseWiredSlots' = baseWiredSlots,
    dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank,
    sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr,
    expiredRecallErr' = expiredRecallErr, floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action step = any {
    baseStep,
    attackTopicRegistryOverflow,
  }
}

module neg5_nd13_caller_floor_weaken {
  import ics_topic_sediment_decay_and_certificate_budget_base.*

  action attackWeakenCallerCertFloor: bool = all {
    floorWeakenErr' = 1,
    callerFloorRank' = 2,
    effCertRank' = 0,
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, cs32Rank' = cs32Rank, holoRank' = holoRank, slabRank' = slabRank, sedimentHydrates' = sedimentHydrates,
    sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr,
    registryOverflowErr' = registryOverflowErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action step = any {
    baseStep,
    attackWeakenCallerCertFloor,
  }
}

module neg6_nd13_tri_accel_desync {
  import ics_topic_sediment_decay_and_certificate_budget_base.*

  action attackTriAccelSlabDesync: bool = all {
    triAccelDesyncErr' = 1,
    effCertRank' = 0,
    slabRank' = 2,
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, cs32Rank' = cs32Rank, holoRank' = holoRank, sedimentHydrates' = sedimentHydrates,
    sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr, badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr,
    registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr, crossTenantMarkovErr' = crossTenantMarkovErr, markovOverflowErr' = markovOverflowErr,
  }

  action step = any {
    baseStep,
    attackTriAccelSlabDesync,
  }
}

module neg7_nd13_cross_tenant_markov {
  import ics_topic_sediment_decay_and_certificate_budget_base.*

  action attackCrossTenantMarkovPrefetch: bool = all {
    crossTenantMarkovErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr,
    badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, markovOverflowErr' = markovOverflowErr,
  }

  action step = any {
    baseStep,
    attackCrossTenantMarkovPrefetch,
  }
}

module neg8_nd13_markov_overflow {
  import ics_topic_sediment_decay_and_certificate_budget_base.*

  action attackMarkovAdvisoryOverflow: bool = all {
    markovOverflowErr' = 1,
    liveEpoch' = liveEpoch, turnClock' = turnClock, maxTopicEntries' = maxTopicEntries, topicEntryCount' = topicEntryCount, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    baseWiredSlots' = baseWiredSlots, dynamicLiveSlots' = dynamicLiveSlots, callerFloorRank' = callerFloorRank, effCertRank' = effCertRank, cs32Rank' = cs32Rank, holoRank' = holoRank,
    slabRank' = slabRank, sedimentHydrates' = sedimentHydrates, sedimentSaves' = sedimentSaves, staleEvictions' = staleEvictions, markovPrefetches' = markovPrefetches, crossTenantSedErr' = crossTenantSedErr,
    badDigestSedErr' = badDigestSedErr, expiredRecallErr' = expiredRecallErr, registryOverflowErr' = registryOverflowErr, floorWeakenErr' = floorWeakenErr, triAccelDesyncErr' = triAccelDesyncErr, crossTenantMarkovErr' = crossTenantMarkovErr,
  }

  action step = any {
    baseStep,
    attackMarkovAdvisoryOverflow,
  }
}
