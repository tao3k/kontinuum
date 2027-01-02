// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerPersistentArenaClusterSpec.lean`.
// POO-unified Persistent Zero-Alloc Speculative Tree Arena & Stateful Lock-Free
// HTTP JEPA-WEAVE Cluster Session Registry + 6 oracle-preserving delta mutants.

module beyond_transformer_persistent_arena_cluster_base {
  var sessionDredEpoch: int
  var retractedEpochFloor: int
  var persistedLandmarks: int
  var forgottenRevocations: int
  var staleWorkerRoutes: int
  var zeroGpuPressureWakes: int
  var recertPendingMask: int
  var httpClusterTurns: int
  var sessionTurns: int
  var warmTurns: int
  var persistentPoolSpawns: int
  var ephemeralPoolSpawns: int
  var warmTurnSpawns: int
  var warmTurnScratchReallocs: int
  var zombieHelpers: int
  var zeroUlpViolations: int
  var leakedCowSeqs: int

  action init = all {
    sessionDredEpoch' = 1,
    retractedEpochFloor' = 1,
    persistedLandmarks' = 0,
    forgottenRevocations' = 0,
    staleWorkerRoutes' = 0,
    zeroGpuPressureWakes' = 0,
    recertPendingMask' = 1,
    httpClusterTurns' = 0,
    sessionTurns' = 0,
    warmTurns' = 0,
    persistentPoolSpawns' = 3,
    ephemeralPoolSpawns' = 3,
    warmTurnSpawns' = 0,
    warmTurnScratchReallocs' = 0,
    zombieHelpers' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
  }

  action stepStatefulHttpPromoteAndServe(zeroGpuHit: bool): bool = all {
    (httpClusterTurns < 128),
    persistedLandmarks' = (if ((persistedLandmarks < 32)) (persistedLandmarks + 1) else persistedLandmarks),
    forgottenRevocations' = 0,
    staleWorkerRoutes' = 0,
    zeroGpuPressureWakes' = 0,
    httpClusterTurns' = (httpClusterTurns + 1),
    sessionDredEpoch' = sessionDredEpoch, retractedEpochFloor' = retractedEpochFloor, recertPendingMask' = recertPendingMask, sessionTurns' = sessionTurns, warmTurns' = warmTurns, persistentPoolSpawns' = persistentPoolSpawns,
    ephemeralPoolSpawns' = ephemeralPoolSpawns, warmTurnSpawns' = warmTurnSpawns, warmTurnScratchReallocs' = warmTurnScratchReallocs, zombieHelpers' = zombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action stepStatefulHttpDredRetract: bool = all {
    (sessionDredEpoch < 64),
    sessionDredEpoch' = (sessionDredEpoch + 1),
    retractedEpochFloor' = (sessionDredEpoch + 1),
    persistedLandmarks' = 0,
    forgottenRevocations' = 0,
    staleWorkerRoutes' = 0,
    recertPendingMask' = 1,
    zeroGpuPressureWakes' = zeroGpuPressureWakes, httpClusterTurns' = httpClusterTurns, sessionTurns' = sessionTurns, warmTurns' = warmTurns, persistentPoolSpawns' = persistentPoolSpawns, ephemeralPoolSpawns' = ephemeralPoolSpawns,
    warmTurnSpawns' = warmTurnSpawns, warmTurnScratchReallocs' = warmTurnScratchReallocs, zombieHelpers' = zombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action stepPersistentArenaTurn(deepModel: bool): bool = all {
    (sessionTurns < 128),
    sessionTurns' = (sessionTurns + 1),
    warmTurns' = (if ((sessionTurns >= 1)) (warmTurns + 1) else warmTurns),
    persistentPoolSpawns' = 3,
    ephemeralPoolSpawns' = (ephemeralPoolSpawns + 3),
    warmTurnSpawns' = 0,
    warmTurnScratchReallocs' = 0,
    zombieHelpers' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    sessionDredEpoch' = sessionDredEpoch, retractedEpochFloor' = retractedEpochFloor, persistedLandmarks' = persistedLandmarks, forgottenRevocations' = forgottenRevocations, staleWorkerRoutes' = staleWorkerRoutes, zeroGpuPressureWakes' = zeroGpuPressureWakes,
    recertPendingMask' = recertPendingMask, httpClusterTurns' = httpClusterTurns,
  }

  action baseStep = any {
    {
      nondet zeroGpuHit = oneOf(Set(false, true))
      stepStatefulHttpPromoteAndServe(zeroGpuHit)
    },
    stepStatefulHttpDredRetract,
    {
      nondet deepModel = oneOf(Set(false, true))
      stepPersistentArenaTurn(deepModel)
    },
  }

  val invStatefulClusterSessionSafety = and {
    (sessionDredEpoch >= retractedEpochFloor),
    (forgottenRevocations == 0),
    (staleWorkerRoutes == 0),
    (zeroGpuPressureWakes == 0),
    (recertPendingMask == 1)
  }
  val invPersistentArenaZeroChurn = and {
    (persistentPoolSpawns <= ephemeralPoolSpawns),
    (warmTurnSpawns == 0),
    (warmTurnScratchReallocs == 0),
    (zombieHelpers == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0)
  }

  val invAll = all {
    invStatefulClusterSessionSafety,
    invPersistentArenaZeroChurn,
  }
}

module beyond_transformer_persistent_arena_cluster_positive {
  import beyond_transformer_persistent_arena_cluster_base.*
  export beyond_transformer_persistent_arena_cluster_base.*

  action step = baseStep

  run positivePersistentArenaAndStatefulClusterTest =
    init
      .then(init)
      .then(stepPersistentArenaTurn(false))
      .then(stepPersistentArenaTurn(true))
      .then(stepStatefulHttpPromoteAndServe(false))
      .then(stepStatefulHttpPromoteAndServe(true))
      .then(stepStatefulHttpDredRetract)
      .then(stepStatefulHttpPromoteAndServe(true))
      .expect(and {
    invAll,
    (sessionTurns == 2),
    (warmTurns == 1),
    (persistentPoolSpawns < ephemeralPoolSpawns),
    (warmTurnSpawns == 0),
    (warmTurnScratchReallocs == 0),
    (zombieHelpers == 0),
    (zeroUlpViolations == 0),
    (sessionDredEpoch == 2),
    (forgottenRevocations == 0),
    (staleWorkerRoutes == 0),
    (persistedLandmarks == 1)
  })
}

module neg_warm_spawn_regression {
  import beyond_transformer_persistent_arena_cluster_base.*

  action stepPersistentArenaTurn__mut(deepModel: bool): bool = all {
    (sessionTurns < 128),
    sessionTurns' = (sessionTurns + 1),
    warmTurns' = (if ((sessionTurns >= 1)) (warmTurns + 1) else warmTurns),
    persistentPoolSpawns' = 3,
    ephemeralPoolSpawns' = (ephemeralPoolSpawns + 3),
    warmTurnSpawns' = 3,
    warmTurnScratchReallocs' = 0,
    zombieHelpers' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    sessionDredEpoch' = sessionDredEpoch, retractedEpochFloor' = retractedEpochFloor, persistedLandmarks' = persistedLandmarks, forgottenRevocations' = forgottenRevocations, staleWorkerRoutes' = staleWorkerRoutes, zeroGpuPressureWakes' = zeroGpuPressureWakes,
    recertPendingMask' = recertPendingMask, httpClusterTurns' = httpClusterTurns,
  }

  action step = any {
    {
      nondet zeroGpuHit = oneOf(Set(false, true))
      stepStatefulHttpPromoteAndServe(zeroGpuHit)
    },
    stepStatefulHttpDredRetract,
    {
      nondet deepModel = oneOf(Set(false, true))
      stepPersistentArenaTurn__mut(deepModel)
    },
  }

  run positivePersistentArenaAndStatefulClusterTest =
    init
      .then(init)
      .then(stepPersistentArenaTurn(false))
      .then(stepPersistentArenaTurn(true))
      .then(stepStatefulHttpPromoteAndServe(false))
      .then(stepStatefulHttpPromoteAndServe(true))
      .then(stepStatefulHttpDredRetract)
      .then(stepStatefulHttpPromoteAndServe(true))
      .expect(and {
    invAll,
    (sessionTurns == 2),
    (warmTurns == 1),
    (persistentPoolSpawns < ephemeralPoolSpawns),
    (warmTurnSpawns == 0),
    (warmTurnScratchReallocs == 0),
    (zombieHelpers == 0),
    (zeroUlpViolations == 0),
    (sessionDredEpoch == 2),
    (forgottenRevocations == 0),
    (staleWorkerRoutes == 0),
    (persistedLandmarks == 1)
  })
}

module neg_warm_scratch_realloc_churn {
  import beyond_transformer_persistent_arena_cluster_base.*

  action stepPersistentArenaTurn__mut(deepModel: bool): bool = all {
    (sessionTurns < 128),
    sessionTurns' = (sessionTurns + 1),
    warmTurns' = (if ((sessionTurns >= 1)) (warmTurns + 1) else warmTurns),
    persistentPoolSpawns' = 3,
    ephemeralPoolSpawns' = (ephemeralPoolSpawns + 3),
    warmTurnSpawns' = 0,
    warmTurnScratchReallocs' = 48,
    zombieHelpers' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    sessionDredEpoch' = sessionDredEpoch, retractedEpochFloor' = retractedEpochFloor, persistedLandmarks' = persistedLandmarks, forgottenRevocations' = forgottenRevocations, staleWorkerRoutes' = staleWorkerRoutes, zeroGpuPressureWakes' = zeroGpuPressureWakes,
    recertPendingMask' = recertPendingMask, httpClusterTurns' = httpClusterTurns,
  }

  action step = any {
    {
      nondet zeroGpuHit = oneOf(Set(false, true))
      stepStatefulHttpPromoteAndServe(zeroGpuHit)
    },
    stepStatefulHttpDredRetract,
    {
      nondet deepModel = oneOf(Set(false, true))
      stepPersistentArenaTurn__mut(deepModel)
    },
  }

  run positivePersistentArenaAndStatefulClusterTest =
    init
      .then(init)
      .then(stepPersistentArenaTurn(false))
      .then(stepPersistentArenaTurn(true))
      .then(stepStatefulHttpPromoteAndServe(false))
      .then(stepStatefulHttpPromoteAndServe(true))
      .then(stepStatefulHttpDredRetract)
      .then(stepStatefulHttpPromoteAndServe(true))
      .expect(and {
    invAll,
    (sessionTurns == 2),
    (warmTurns == 1),
    (persistentPoolSpawns < ephemeralPoolSpawns),
    (warmTurnSpawns == 0),
    (warmTurnScratchReallocs == 0),
    (zombieHelpers == 0),
    (zeroUlpViolations == 0),
    (sessionDredEpoch == 2),
    (forgottenRevocations == 0),
    (staleWorkerRoutes == 0),
    (persistedLandmarks == 1)
  })
}

module neg_arena_scratch_aliasing_0ulp {
  import beyond_transformer_persistent_arena_cluster_base.*

  action stepPersistentArenaTurn__mut(deepModel: bool): bool = all {
    (sessionTurns < 128),
    sessionTurns' = (sessionTurns + 1),
    warmTurns' = (if ((sessionTurns >= 1)) (warmTurns + 1) else warmTurns),
    persistentPoolSpawns' = 3,
    ephemeralPoolSpawns' = (ephemeralPoolSpawns + 3),
    warmTurnSpawns' = 0,
    warmTurnScratchReallocs' = 0,
    zombieHelpers' = 0,
    zeroUlpViolations' = 1,
    leakedCowSeqs' = 0,
    sessionDredEpoch' = sessionDredEpoch, retractedEpochFloor' = retractedEpochFloor, persistedLandmarks' = persistedLandmarks, forgottenRevocations' = forgottenRevocations, staleWorkerRoutes' = staleWorkerRoutes, zeroGpuPressureWakes' = zeroGpuPressureWakes,
    recertPendingMask' = recertPendingMask, httpClusterTurns' = httpClusterTurns,
  }

  action step = any {
    {
      nondet zeroGpuHit = oneOf(Set(false, true))
      stepStatefulHttpPromoteAndServe(zeroGpuHit)
    },
    stepStatefulHttpDredRetract,
    {
      nondet deepModel = oneOf(Set(false, true))
      stepPersistentArenaTurn__mut(deepModel)
    },
  }

  run positivePersistentArenaAndStatefulClusterTest =
    init
      .then(init)
      .then(stepPersistentArenaTurn(false))
      .then(stepPersistentArenaTurn(true))
      .then(stepStatefulHttpPromoteAndServe(false))
      .then(stepStatefulHttpPromoteAndServe(true))
      .then(stepStatefulHttpDredRetract)
      .then(stepStatefulHttpPromoteAndServe(true))
      .expect(and {
    invAll,
    (sessionTurns == 2),
    (warmTurns == 1),
    (persistentPoolSpawns < ephemeralPoolSpawns),
    (warmTurnSpawns == 0),
    (warmTurnScratchReallocs == 0),
    (zombieHelpers == 0),
    (zeroUlpViolations == 0),
    (sessionDredEpoch == 2),
    (forgottenRevocations == 0),
    (staleWorkerRoutes == 0),
    (persistedLandmarks == 1)
  })
}

module neg_stateless_fence_forgot_revocation {
  import beyond_transformer_persistent_arena_cluster_base.*

  action stepStatefulHttpPromoteAndServe__mut(zeroGpuHit: bool): bool = all {
    (httpClusterTurns < 128),
    persistedLandmarks' = (if ((persistedLandmarks < 32)) (persistedLandmarks + 1) else persistedLandmarks),
    forgottenRevocations' = 1,
    staleWorkerRoutes' = 0,
    zeroGpuPressureWakes' = 0,
    httpClusterTurns' = (httpClusterTurns + 1),
    sessionDredEpoch' = sessionDredEpoch, retractedEpochFloor' = retractedEpochFloor, recertPendingMask' = recertPendingMask, sessionTurns' = sessionTurns, warmTurns' = warmTurns, persistentPoolSpawns' = persistentPoolSpawns,
    ephemeralPoolSpawns' = ephemeralPoolSpawns, warmTurnSpawns' = warmTurnSpawns, warmTurnScratchReallocs' = warmTurnScratchReallocs, zombieHelpers' = zombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action step = any {
    {
      nondet zeroGpuHit = oneOf(Set(false, true))
      stepStatefulHttpPromoteAndServe__mut(zeroGpuHit)
    },
    stepStatefulHttpDredRetract,
    {
      nondet deepModel = oneOf(Set(false, true))
      stepPersistentArenaTurn(deepModel)
    },
  }

  run positivePersistentArenaAndStatefulClusterTest =
    init
      .then(init)
      .then(stepPersistentArenaTurn(false))
      .then(stepPersistentArenaTurn(true))
      .then(stepStatefulHttpPromoteAndServe(false))
      .then(stepStatefulHttpPromoteAndServe(true))
      .then(stepStatefulHttpDredRetract)
      .then(stepStatefulHttpPromoteAndServe(true))
      .expect(and {
    invAll,
    (sessionTurns == 2),
    (warmTurns == 1),
    (persistentPoolSpawns < ephemeralPoolSpawns),
    (warmTurnSpawns == 0),
    (warmTurnScratchReallocs == 0),
    (zombieHelpers == 0),
    (zeroUlpViolations == 0),
    (sessionDredEpoch == 2),
    (forgottenRevocations == 0),
    (staleWorkerRoutes == 0),
    (persistedLandmarks == 1)
  })
}

module neg_stale_epoch_worker_admitted {
  import beyond_transformer_persistent_arena_cluster_base.*

  action stepStatefulHttpDredRetract__mut: bool = all {
    (sessionDredEpoch < 64),
    sessionDredEpoch' = (sessionDredEpoch + 1),
    retractedEpochFloor' = (sessionDredEpoch + 1),
    persistedLandmarks' = 0,
    forgottenRevocations' = 0,
    staleWorkerRoutes' = 1,
    recertPendingMask' = 1,
    zeroGpuPressureWakes' = zeroGpuPressureWakes, httpClusterTurns' = httpClusterTurns, sessionTurns' = sessionTurns, warmTurns' = warmTurns, persistentPoolSpawns' = persistentPoolSpawns, ephemeralPoolSpawns' = ephemeralPoolSpawns,
    warmTurnSpawns' = warmTurnSpawns, warmTurnScratchReallocs' = warmTurnScratchReallocs, zombieHelpers' = zombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action step = any {
    {
      nondet zeroGpuHit = oneOf(Set(false, true))
      stepStatefulHttpPromoteAndServe(zeroGpuHit)
    },
    stepStatefulHttpDredRetract__mut,
    {
      nondet deepModel = oneOf(Set(false, true))
      stepPersistentArenaTurn(deepModel)
    },
  }

  run positivePersistentArenaAndStatefulClusterTest =
    init
      .then(init)
      .then(stepPersistentArenaTurn(false))
      .then(stepPersistentArenaTurn(true))
      .then(stepStatefulHttpPromoteAndServe(false))
      .then(stepStatefulHttpPromoteAndServe(true))
      .then(stepStatefulHttpDredRetract)
      .then(stepStatefulHttpPromoteAndServe(true))
      .expect(and {
    invAll,
    (sessionTurns == 2),
    (warmTurns == 1),
    (persistentPoolSpawns < ephemeralPoolSpawns),
    (warmTurnSpawns == 0),
    (warmTurnScratchReallocs == 0),
    (zombieHelpers == 0),
    (zeroUlpViolations == 0),
    (sessionDredEpoch == 2),
    (forgottenRevocations == 0),
    (staleWorkerRoutes == 0),
    (persistedLandmarks == 1)
  })
}

module neg_zero_gpu_pressure_woke_gpu {
  import beyond_transformer_persistent_arena_cluster_base.*

  action stepStatefulHttpPromoteAndServe__mut(zeroGpuHit: bool): bool = all {
    (httpClusterTurns < 128),
    persistedLandmarks' = (if ((persistedLandmarks < 32)) (persistedLandmarks + 1) else persistedLandmarks),
    forgottenRevocations' = 0,
    staleWorkerRoutes' = 0,
    zeroGpuPressureWakes' = 1,
    httpClusterTurns' = (httpClusterTurns + 1),
    sessionDredEpoch' = sessionDredEpoch, retractedEpochFloor' = retractedEpochFloor, recertPendingMask' = recertPendingMask, sessionTurns' = sessionTurns, warmTurns' = warmTurns, persistentPoolSpawns' = persistentPoolSpawns,
    ephemeralPoolSpawns' = ephemeralPoolSpawns, warmTurnSpawns' = warmTurnSpawns, warmTurnScratchReallocs' = warmTurnScratchReallocs, zombieHelpers' = zombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action step = any {
    {
      nondet zeroGpuHit = oneOf(Set(false, true))
      stepStatefulHttpPromoteAndServe__mut(zeroGpuHit)
    },
    stepStatefulHttpDredRetract,
    {
      nondet deepModel = oneOf(Set(false, true))
      stepPersistentArenaTurn(deepModel)
    },
  }

  run positivePersistentArenaAndStatefulClusterTest =
    init
      .then(init)
      .then(stepPersistentArenaTurn(false))
      .then(stepPersistentArenaTurn(true))
      .then(stepStatefulHttpPromoteAndServe(false))
      .then(stepStatefulHttpPromoteAndServe(true))
      .then(stepStatefulHttpDredRetract)
      .then(stepStatefulHttpPromoteAndServe(true))
      .expect(and {
    invAll,
    (sessionTurns == 2),
    (warmTurns == 1),
    (persistentPoolSpawns < ephemeralPoolSpawns),
    (warmTurnSpawns == 0),
    (warmTurnScratchReallocs == 0),
    (zombieHelpers == 0),
    (zeroUlpViolations == 0),
    (sessionDredEpoch == 2),
    (forgottenRevocations == 0),
    (staleWorkerRoutes == 0),
    (persistedLandmarks == 1)
  })
}
