// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint specification for Single-Authority Atomic Mesh Lifecycle &
// Router State (excising all 18 remaining dual-write legacy shadow boxes across
// cluster-router-epp-state, standard-serving-state, state-handoff-state, and
// packstore-daemon-lifecycle).

module mesh_lifecycle_single_authority_atomic_negative_mutants {
  // Plane 1: Cluster Router EPP single-authority atomic state
  var routerPolicyId: int
  var routerPolicyVer: int
  var routerShadowVer: int
  var routerHealthy: int
  var routerShadowHealthy: int
  var routerMigrations: int
  var routerExpectedMigrations: int

  // Plane 2: Standard Serving + Packstore Lifecycle shared atomic cells
  var sleepWord: int        // 0 = awake, 1 = L1, 2 = L2
  var sleepEpoch: int
  var shadowSleepingFlag: bool
  var sleep503: int
  var lifecycleSleep503View: int
  var respSeq: int
  var lifecycleRespSeqView: int
  var respHits: int
  var respMisses: int
  var lifecycleRespHitsView: int

  // Plane 3: State Handoff + Packstore Lifecycle shared atomic cells
  var handoffProtoId: int
  var handoffProtoEpoch: int
  var lifecycleProtoIdView: int
  var stateExports: int
  var lifecycleExportsView: int
  var stateImports: int
  var stateTamper409: int
  var lifecycleTamperView: int

  action init = all {
    routerPolicyId' = 1,
    routerPolicyVer' = 1,
    routerShadowVer' = 1,
    routerHealthy' = 3,
    routerShadowHealthy' = 3,
    routerMigrations' = 0,
    routerExpectedMigrations' = 0,
    sleepWord' = 0,
    sleepEpoch' = 0,
    shadowSleepingFlag' = false,
    sleep503' = 0,
    lifecycleSleep503View' = 0,
    respSeq' = 0,
    lifecycleRespSeqView' = 0,
    respHits' = 0,
    respMisses' = 0,
    lifecycleRespHitsView' = 0,
    handoffProtoId' = 1,
    handoffProtoEpoch' = 1,
    lifecycleProtoIdView' = 1,
    stateExports' = 0,
    lifecycleExportsView' = 0,
    stateImports' = 0,
    stateTamper409' = 0,
    lifecycleTamperView' = 0,
  }

  val InvSafe = and {
    routerPolicyVer >= 1,
    routerPolicyVer == routerShadowVer,
    routerHealthy >= 0,
    routerHealthy == routerShadowHealthy,
    routerMigrations == routerExpectedMigrations,
    sleepWord >= 0 and sleepWord <= 2,
    (sleepWord > 0) == shadowSleepingFlag,
    sleep503 == lifecycleSleep503View,
    respSeq == lifecycleRespSeqView,
    respHits == lifecycleRespHitsView,
    handoffProtoEpoch >= 1,
    handoffProtoId == lifecycleProtoIdView,
    stateExports == lifecycleExportsView,
    stateTamper409 == lifecycleTamperView,
  }

  action actReloadRouterPolicy = all {
    routerPolicyId' = routerPolicyId + 1,
    routerPolicyVer' = routerPolicyVer + 1,
    routerShadowVer' = routerPolicyVer + 1,
    routerHealthy' = routerHealthy,
    routerShadowHealthy' = routerShadowHealthy,
    routerMigrations' = routerMigrations,
    routerExpectedMigrations' = routerExpectedMigrations,
    sleepWord' = sleepWord,
    sleepEpoch' = sleepEpoch,
    shadowSleepingFlag' = shadowSleepingFlag,
    sleep503' = sleep503,
    lifecycleSleep503View' = lifecycleSleep503View,
    respSeq' = respSeq,
    lifecycleRespSeqView' = lifecycleRespSeqView,
    respHits' = respHits,
    respMisses' = respMisses,
    lifecycleRespHitsView' = lifecycleRespHitsView,
    handoffProtoId' = handoffProtoId,
    handoffProtoEpoch' = handoffProtoEpoch,
    lifecycleProtoIdView' = lifecycleProtoIdView,
    stateExports' = stateExports,
    lifecycleExportsView' = lifecycleExportsView,
    stateImports' = stateImports,
    stateTamper409' = stateTamper409,
    lifecycleTamperView' = lifecycleTamperView,
  }

  action actRouterMigrateAndHealth = all {
    routerPolicyId' = routerPolicyId,
    routerPolicyVer' = routerPolicyVer,
    routerShadowVer' = routerShadowVer,
    routerHealthy' = routerHealthy + 1,
    routerShadowHealthy' = routerHealthy + 1,
    routerMigrations' = routerMigrations + 1,
    routerExpectedMigrations' = routerExpectedMigrations + 1,
    sleepWord' = sleepWord,
    sleepEpoch' = sleepEpoch,
    shadowSleepingFlag' = shadowSleepingFlag,
    sleep503' = sleep503,
    lifecycleSleep503View' = lifecycleSleep503View,
    respSeq' = respSeq,
    lifecycleRespSeqView' = lifecycleRespSeqView,
    respHits' = respHits,
    respMisses' = respMisses,
    lifecycleRespHitsView' = lifecycleRespHitsView,
    handoffProtoId' = handoffProtoId,
    handoffProtoEpoch' = handoffProtoEpoch,
    lifecycleProtoIdView' = lifecycleProtoIdView,
    stateExports' = stateExports,
    lifecycleExportsView' = lifecycleExportsView,
    stateImports' = stateImports,
    stateTamper409' = stateTamper409,
    lifecycleTamperView' = lifecycleTamperView,
  }

  action actEnterSleep = all {
    nondet lvl = oneOf(Set(1, 2))
    all {
      routerPolicyId' = routerPolicyId,
      routerPolicyVer' = routerPolicyVer,
      routerShadowVer' = routerShadowVer,
      routerHealthy' = routerHealthy,
      routerShadowHealthy' = routerShadowHealthy,
      routerMigrations' = routerMigrations,
      routerExpectedMigrations' = routerExpectedMigrations,
      sleepWord' = lvl,
      sleepEpoch' = sleepEpoch + 1,
      shadowSleepingFlag' = true,
      sleep503' = sleep503,
      lifecycleSleep503View' = lifecycleSleep503View,
      respSeq' = respSeq,
      lifecycleRespSeqView' = lifecycleRespSeqView,
      respHits' = respHits,
      respMisses' = respMisses,
      lifecycleRespHitsView' = lifecycleRespHitsView,
      handoffProtoId' = handoffProtoId,
      handoffProtoEpoch' = handoffProtoEpoch,
      lifecycleProtoIdView' = lifecycleProtoIdView,
      stateExports' = stateExports,
      lifecycleExportsView' = lifecycleExportsView,
      stateImports' = stateImports,
      stateTamper409' = stateTamper409,
      lifecycleTamperView' = lifecycleTamperView,
    }
  }

  action actWakeUp = all {
    routerPolicyId' = routerPolicyId,
    routerPolicyVer' = routerPolicyVer,
    routerShadowVer' = routerShadowVer,
    routerHealthy' = routerHealthy,
    routerShadowHealthy' = routerShadowHealthy,
    routerMigrations' = routerMigrations,
    routerExpectedMigrations' = routerExpectedMigrations,
    sleepWord' = 0,
    sleepEpoch' = sleepEpoch + 1,
    shadowSleepingFlag' = false,
    sleep503' = sleep503,
    lifecycleSleep503View' = lifecycleSleep503View,
    respSeq' = respSeq,
    lifecycleRespSeqView' = lifecycleRespSeqView,
    respHits' = respHits,
    respMisses' = respMisses,
    lifecycleRespHitsView' = lifecycleRespHitsView,
    handoffProtoId' = handoffProtoId,
    handoffProtoEpoch' = handoffProtoEpoch,
    lifecycleProtoIdView' = lifecycleProtoIdView,
    stateExports' = stateExports,
    lifecycleExportsView' = lifecycleExportsView,
    stateImports' = stateImports,
    stateTamper409' = stateTamper409,
    lifecycleTamperView' = lifecycleTamperView,
  }

  action actServingTraffic = all {
    routerPolicyId' = routerPolicyId,
    routerPolicyVer' = routerPolicyVer,
    routerShadowVer' = routerShadowVer,
    routerHealthy' = routerHealthy,
    routerShadowHealthy' = routerShadowHealthy,
    routerMigrations' = routerMigrations,
    routerExpectedMigrations' = routerExpectedMigrations,
    sleepWord' = sleepWord,
    sleepEpoch' = sleepEpoch,
    shadowSleepingFlag' = shadowSleepingFlag,
    sleep503' = if (sleepWord > 0) sleep503 + 1 else sleep503,
    lifecycleSleep503View' = if (sleepWord > 0) sleep503 + 1 else sleep503,
    respSeq' = respSeq + 1,
    lifecycleRespSeqView' = respSeq + 1,
    respHits' = respHits + 1,
    respMisses' = respMisses,
    lifecycleRespHitsView' = respHits + 1,
    handoffProtoId' = handoffProtoId,
    handoffProtoEpoch' = handoffProtoEpoch,
    lifecycleProtoIdView' = lifecycleProtoIdView,
    stateExports' = stateExports,
    lifecycleExportsView' = lifecycleExportsView,
    stateImports' = stateImports,
    stateTamper409' = stateTamper409,
    lifecycleTamperView' = lifecycleTamperView,
  }

  action actHandoffOp = all {
    routerPolicyId' = routerPolicyId,
    routerPolicyVer' = routerPolicyVer,
    routerShadowVer' = routerShadowVer,
    routerHealthy' = routerHealthy,
    routerShadowHealthy' = routerShadowHealthy,
    routerMigrations' = routerMigrations,
    routerExpectedMigrations' = routerExpectedMigrations,
    sleepWord' = sleepWord,
    sleepEpoch' = sleepEpoch,
    shadowSleepingFlag' = shadowSleepingFlag,
    sleep503' = sleep503,
    lifecycleSleep503View' = lifecycleSleep503View,
    respSeq' = respSeq,
    lifecycleRespSeqView' = lifecycleRespSeqView,
    respHits' = respHits,
    respMisses' = respMisses,
    lifecycleRespHitsView' = lifecycleRespHitsView,
    handoffProtoId' = handoffProtoId + 1,
    handoffProtoEpoch' = handoffProtoEpoch + 1,
    lifecycleProtoIdView' = handoffProtoId + 1,
    stateExports' = stateExports + 1,
    lifecycleExportsView' = stateExports + 1,
    stateImports' = stateImports + 1,
    stateTamper409' = stateTamper409 + 1,
    lifecycleTamperView' = stateTamper409 + 1,
  }

  action step = any {
    actReloadRouterPolicy,
    actRouterMigrateAndHealth,
    actEnterSleep,
    actWakeUp,
    actServingTraffic,
    actHandoffOp,
  }

  // Mutant 1: Router policy dual-write shadow version diverges from atomic policy snapshot.
  action stepMut1 = any {
    step,
    all {
      routerPolicyId' = routerPolicyId + 1,
      routerPolicyVer' = routerPolicyVer + 1,
      routerShadowVer' = routerShadowVer, // BUG: stale legacy policy-version-box
      routerHealthy' = routerHealthy,
      routerShadowHealthy' = routerShadowHealthy,
      routerMigrations' = routerMigrations,
      routerExpectedMigrations' = routerExpectedMigrations,
      sleepWord' = sleepWord,
      sleepEpoch' = sleepEpoch,
      shadowSleepingFlag' = shadowSleepingFlag,
      sleep503' = sleep503,
      lifecycleSleep503View' = lifecycleSleep503View,
      respSeq' = respSeq,
      lifecycleRespSeqView' = lifecycleRespSeqView,
      respHits' = respHits,
      respMisses' = respMisses,
      lifecycleRespHitsView' = lifecycleRespHitsView,
      handoffProtoId' = handoffProtoId,
      handoffProtoEpoch' = handoffProtoEpoch,
      lifecycleProtoIdView' = lifecycleProtoIdView,
      stateExports' = stateExports,
      lifecycleExportsView' = lifecycleExportsView,
      stateImports' = stateImports,
      stateTamper409' = stateTamper409,
      lifecycleTamperView' = lifecycleTamperView,
    }
  }

  // Mutant 2: Drain/rebalance writes to dead legacy state-migrations-box instead of atomic slot.
  action stepMut2 = any {
    step,
    all {
      routerPolicyId' = routerPolicyId,
      routerPolicyVer' = routerPolicyVer,
      routerShadowVer' = routerShadowVer,
      routerHealthy' = routerHealthy,
      routerShadowHealthy' = routerShadowHealthy,
      routerMigrations' = routerMigrations, // BUG: missed update to state-migrations-atomic
      routerExpectedMigrations' = routerExpectedMigrations + 1,
      sleepWord' = sleepWord,
      sleepEpoch' = sleepEpoch,
      shadowSleepingFlag' = shadowSleepingFlag,
      sleep503' = sleep503,
      lifecycleSleep503View' = lifecycleSleep503View,
      respSeq' = respSeq,
      lifecycleRespSeqView' = lifecycleRespSeqView,
      respHits' = respHits,
      respMisses' = respMisses,
      lifecycleRespHitsView' = lifecycleRespHitsView,
      handoffProtoId' = handoffProtoId,
      handoffProtoEpoch' = handoffProtoEpoch,
      lifecycleProtoIdView' = lifecycleProtoIdView,
      stateExports' = stateExports,
      lifecycleExportsView' = lifecycleExportsView,
      stateImports' = stateImports,
      stateTamper409' = stateTamper409,
      lifecycleTamperView' = lifecycleTamperView,
    }
  }

  // Mutant 3: Legacy sleeping-box torn against packed atomic sleepWord.
  action stepMut3 = any {
    step,
    all {
      routerPolicyId' = routerPolicyId,
      routerPolicyVer' = routerPolicyVer,
      routerShadowVer' = routerShadowVer,
      routerHealthy' = routerHealthy,
      routerShadowHealthy' = routerShadowHealthy,
      routerMigrations' = routerMigrations,
      routerExpectedMigrations' = routerExpectedMigrations,
      sleepWord' = 2,
      sleepEpoch' = sleepEpoch + 1,
      shadowSleepingFlag' = false, // BUG: torn legacy sleeping-box
      sleep503' = sleep503,
      lifecycleSleep503View' = lifecycleSleep503View,
      respSeq' = respSeq,
      lifecycleRespSeqView' = lifecycleRespSeqView,
      respHits' = respHits,
      respMisses' = respMisses,
      lifecycleRespHitsView' = lifecycleRespHitsView,
      handoffProtoId' = handoffProtoId,
      handoffProtoEpoch' = handoffProtoEpoch,
      lifecycleProtoIdView' = lifecycleProtoIdView,
      stateExports' = stateExports,
      lifecycleExportsView' = lifecycleExportsView,
      stateImports' = stateImports,
      stateTamper409' = stateTamper409,
      lifecycleTamperView' = lifecycleTamperView,
    }
  }

  // Mutant 4: Standard serving response counter shadow box lags behind atomic counter.
  action stepMut4 = any {
    step,
    all {
      routerPolicyId' = routerPolicyId,
      routerPolicyVer' = routerPolicyVer,
      routerShadowVer' = routerShadowVer,
      routerHealthy' = routerHealthy,
      routerShadowHealthy' = routerShadowHealthy,
      routerMigrations' = routerMigrations,
      routerExpectedMigrations' = routerExpectedMigrations,
      sleepWord' = sleepWord,
      sleepEpoch' = sleepEpoch,
      shadowSleepingFlag' = shadowSleepingFlag,
      sleep503' = sleep503,
      lifecycleSleep503View' = lifecycleSleep503View,
      respSeq' = respSeq + 1,
      lifecycleRespSeqView' = lifecycleRespSeqView, // BUG: stale legacy responses-seq-box
      respHits' = respHits,
      respMisses' = respMisses,
      lifecycleRespHitsView' = lifecycleRespHitsView,
      handoffProtoId' = handoffProtoId,
      handoffProtoEpoch' = handoffProtoEpoch,
      lifecycleProtoIdView' = lifecycleProtoIdView,
      stateExports' = stateExports,
      lifecycleExportsView' = lifecycleExportsView,
      stateImports' = stateImports,
      stateTamper409' = stateTamper409,
      lifecycleTamperView' = lifecycleTamperView,
    }
  }

  // Mutant 5: State handoff protocol/export shadow box diverges from atomic cell.
  action stepMut5 = any {
    step,
    all {
      routerPolicyId' = routerPolicyId,
      routerPolicyVer' = routerPolicyVer,
      routerShadowVer' = routerShadowVer,
      routerHealthy' = routerHealthy,
      routerShadowHealthy' = routerShadowHealthy,
      routerMigrations' = routerMigrations,
      routerExpectedMigrations' = routerExpectedMigrations,
      sleepWord' = sleepWord,
      sleepEpoch' = sleepEpoch,
      shadowSleepingFlag' = shadowSleepingFlag,
      sleep503' = sleep503,
      lifecycleSleep503View' = lifecycleSleep503View,
      respSeq' = respSeq,
      lifecycleRespSeqView' = lifecycleRespSeqView,
      respHits' = respHits,
      respMisses' = respMisses,
      lifecycleRespHitsView' = lifecycleRespHitsView,
      handoffProtoId' = handoffProtoId + 1,
      handoffProtoEpoch' = handoffProtoEpoch + 1,
      lifecycleProtoIdView' = lifecycleProtoIdView, // BUG: stale state-handoff-proto-box
      stateExports' = stateExports + 1,
      lifecycleExportsView' = lifecycleExportsView, // BUG: stale state-exports-box
      stateImports' = stateImports,
      stateTamper409' = stateTamper409,
      lifecycleTamperView' = lifecycleTamperView,
    }
  }
}
