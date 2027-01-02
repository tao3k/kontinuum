// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerUnifiedSpecTreeCascadeSpec.lean`.
// POO-unified Full-Wave Batched Speculative Tree (GQA+MoE+LM-Head),
// Persistent SMP Pool & Open-Cardinality Epistemic Cascade + 6 delta mutants.

module beyond_transformer_unified_spec_tree_cascade_base {
  var openCascadeRegimeCount: int
  var truncatedValidRegimes: int
  var zeroGpuRescueWakes: int
  var dredEpoch: int
  var staleEpochRoutes: int
  var recertPendingMask: int
  var cascadeTurnsServed: int
  var unifiedHoistedBytes: int
  var ffnOnlyHoistedBytes: int
  var persistentPoolSpawns: int
  var perProjectionSpawns: int
  var activeZombieHelpers: int
  var zeroUlpViolations: int
  var leakedCowSeqs: int
  var completedUnifiedWaves: int

  action init = all {
    openCascadeRegimeCount' = 6,
    truncatedValidRegimes' = 0,
    zeroGpuRescueWakes' = 0,
    dredEpoch' = 1,
    staleEpochRoutes' = 0,
    recertPendingMask' = 4,
    cascadeTurnsServed' = 0,
    unifiedHoistedBytes' = 114688,
    ffnOnlyHoistedBytes' = 524288,
    persistentPoolSpawns' = 3,
    perProjectionSpawns' = 87,
    activeZombieHelpers' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    completedUnifiedWaves' = 0,
  }

  action stepOpenCascadeExtendAndServe(zeroGpuPressure: bool): bool = all {
    (cascadeTurnsServed < 128),
    openCascadeRegimeCount' = (if ((openCascadeRegimeCount < 12)) (openCascadeRegimeCount + 1) else openCascadeRegimeCount),
    truncatedValidRegimes' = 0,
    zeroGpuRescueWakes' = 0,
    staleEpochRoutes' = 0,
    cascadeTurnsServed' = (cascadeTurnsServed + 1),
    dredEpoch' = dredEpoch, recertPendingMask' = recertPendingMask, unifiedHoistedBytes' = unifiedHoistedBytes, ffnOnlyHoistedBytes' = ffnOnlyHoistedBytes, persistentPoolSpawns' = persistentPoolSpawns, perProjectionSpawns' = perProjectionSpawns,
    activeZombieHelpers' = activeZombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs, completedUnifiedWaves' = completedUnifiedWaves,
  }

  action stepOpenCascadeDredRetractAndRecert: bool = all {
    (dredEpoch < 64),
    dredEpoch' = (dredEpoch + 1),
    staleEpochRoutes' = 0,
    recertPendingMask' = 4,
    openCascadeRegimeCount' = openCascadeRegimeCount, truncatedValidRegimes' = truncatedValidRegimes, zeroGpuRescueWakes' = zeroGpuRescueWakes, cascadeTurnsServed' = cascadeTurnsServed, unifiedHoistedBytes' = unifiedHoistedBytes, ffnOnlyHoistedBytes' = ffnOnlyHoistedBytes,
    persistentPoolSpawns' = persistentPoolSpawns, perProjectionSpawns' = perProjectionSpawns, activeZombieHelpers' = activeZombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs, completedUnifiedWaves' = completedUnifiedWaves,
  }

  action stepUnifiedBatchedSpecTreeWave(wideTree: bool): bool = all {
    (completedUnifiedWaves < 128),
    unifiedHoistedBytes' = (if (wideTree) 229376 else 114688),
    ffnOnlyHoistedBytes' = (if (wideTree) 983040 else 524288),
    persistentPoolSpawns' = 3,
    perProjectionSpawns' = (if (wideTree) 147 else 87),
    activeZombieHelpers' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    completedUnifiedWaves' = (completedUnifiedWaves + 1),
    openCascadeRegimeCount' = openCascadeRegimeCount, truncatedValidRegimes' = truncatedValidRegimes, zeroGpuRescueWakes' = zeroGpuRescueWakes, dredEpoch' = dredEpoch, staleEpochRoutes' = staleEpochRoutes, recertPendingMask' = recertPendingMask,
    cascadeTurnsServed' = cascadeTurnsServed,
  }

  action baseStep = any {
    {
      nondet zeroGpuPressure = oneOf(Set(false, true))
      stepOpenCascadeExtendAndServe(zeroGpuPressure)
    },
    stepOpenCascadeDredRetractAndRecert,
    {
      nondet wideTree = oneOf(Set(false, true))
      stepUnifiedBatchedSpecTreeWave(wideTree)
    },
  }

  val invOpenEpistemicCascadeSafety = and {
    (openCascadeRegimeCount >= 6),
    (truncatedValidRegimes == 0),
    (zeroGpuRescueWakes == 0),
    (staleEpochRoutes == 0),
    (recertPendingMask == 4)
  }
  val invFullWaveHoistedPoolSafety = and {
    (unifiedHoistedBytes < ffnOnlyHoistedBytes),
    (persistentPoolSpawns < perProjectionSpawns),
    (activeZombieHelpers == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0)
  }

  val invAll = all {
    invOpenEpistemicCascadeSafety,
    invFullWaveHoistedPoolSafety,
  }
}

module beyond_transformer_unified_spec_tree_cascade_positive {
  import beyond_transformer_unified_spec_tree_cascade_base.*
  export beyond_transformer_unified_spec_tree_cascade_base.*

  action step = baseStep

  run positiveUnifiedBatchedSpecTreeAndOpenCascadeTest =
    init
      .then(init)
      .then(stepUnifiedBatchedSpecTreeWave(false))
      .then(stepUnifiedBatchedSpecTreeWave(true))
      .then(stepOpenCascadeExtendAndServe(true))
      .then(stepOpenCascadeDredRetractAndRecert)
      .then(stepOpenCascadeExtendAndServe(false))
      .expect(and {
    invAll,
    (completedUnifiedWaves == 2),
    (activeZombieHelpers == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0),
    (openCascadeRegimeCount >= 8),
    (truncatedValidRegimes == 0),
    (zeroGpuRescueWakes == 0),
    (staleEpochRoutes == 0),
    (dredEpoch == 2),
    (recertPendingMask == 4)
  })
}

module neg_unbatched_attn_lmhead {
  import beyond_transformer_unified_spec_tree_cascade_base.*

  action stepUnifiedBatchedSpecTreeWave__mut(wideTree: bool): bool = all {
    (completedUnifiedWaves < 128),
    unifiedHoistedBytes' = 999999,
    ffnOnlyHoistedBytes' = (if (wideTree) 983040 else 524288),
    persistentPoolSpawns' = 3,
    perProjectionSpawns' = (if (wideTree) 147 else 87),
    activeZombieHelpers' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    completedUnifiedWaves' = (completedUnifiedWaves + 1),
    openCascadeRegimeCount' = openCascadeRegimeCount, truncatedValidRegimes' = truncatedValidRegimes, zeroGpuRescueWakes' = zeroGpuRescueWakes, dredEpoch' = dredEpoch, staleEpochRoutes' = staleEpochRoutes, recertPendingMask' = recertPendingMask,
    cascadeTurnsServed' = cascadeTurnsServed,
  }

  action step = any {
    {
      nondet zeroGpuPressure = oneOf(Set(false, true))
      stepOpenCascadeExtendAndServe(zeroGpuPressure)
    },
    stepOpenCascadeDredRetractAndRecert,
    {
      nondet wideTree = oneOf(Set(false, true))
      stepUnifiedBatchedSpecTreeWave__mut(wideTree)
    },
  }

  run positiveUnifiedBatchedSpecTreeAndOpenCascadeTest =
    init
      .then(init)
      .then(stepUnifiedBatchedSpecTreeWave(false))
      .then(stepUnifiedBatchedSpecTreeWave(true))
      .then(stepOpenCascadeExtendAndServe(true))
      .then(stepOpenCascadeDredRetractAndRecert)
      .then(stepOpenCascadeExtendAndServe(false))
      .expect(and {
    invAll,
    (completedUnifiedWaves == 2),
    (activeZombieHelpers == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0),
    (openCascadeRegimeCount >= 8),
    (truncatedValidRegimes == 0),
    (zeroGpuRescueWakes == 0),
    (staleEpochRoutes == 0),
    (dredEpoch == 2),
    (recertPendingMask == 4)
  })
}

module neg_per_projection_spawn_thrash {
  import beyond_transformer_unified_spec_tree_cascade_base.*

  action stepUnifiedBatchedSpecTreeWave__mut(wideTree: bool): bool = all {
    (completedUnifiedWaves < 128),
    unifiedHoistedBytes' = (if (wideTree) 229376 else 114688),
    ffnOnlyHoistedBytes' = (if (wideTree) 983040 else 524288),
    persistentPoolSpawns' = 150,
    perProjectionSpawns' = (if (wideTree) 147 else 87),
    activeZombieHelpers' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    completedUnifiedWaves' = (completedUnifiedWaves + 1),
    openCascadeRegimeCount' = openCascadeRegimeCount, truncatedValidRegimes' = truncatedValidRegimes, zeroGpuRescueWakes' = zeroGpuRescueWakes, dredEpoch' = dredEpoch, staleEpochRoutes' = staleEpochRoutes, recertPendingMask' = recertPendingMask,
    cascadeTurnsServed' = cascadeTurnsServed,
  }

  action step = any {
    {
      nondet zeroGpuPressure = oneOf(Set(false, true))
      stepOpenCascadeExtendAndServe(zeroGpuPressure)
    },
    stepOpenCascadeDredRetractAndRecert,
    {
      nondet wideTree = oneOf(Set(false, true))
      stepUnifiedBatchedSpecTreeWave__mut(wideTree)
    },
  }

  run positiveUnifiedBatchedSpecTreeAndOpenCascadeTest =
    init
      .then(init)
      .then(stepUnifiedBatchedSpecTreeWave(false))
      .then(stepUnifiedBatchedSpecTreeWave(true))
      .then(stepOpenCascadeExtendAndServe(true))
      .then(stepOpenCascadeDredRetractAndRecert)
      .then(stepOpenCascadeExtendAndServe(false))
      .expect(and {
    invAll,
    (completedUnifiedWaves == 2),
    (activeZombieHelpers == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0),
    (openCascadeRegimeCount >= 8),
    (truncatedValidRegimes == 0),
    (zeroGpuRescueWakes == 0),
    (staleEpochRoutes == 0),
    (dredEpoch == 2),
    (recertPendingMask == 4)
  })
}

module neg_zombie_smp_helper_leak {
  import beyond_transformer_unified_spec_tree_cascade_base.*

  action stepUnifiedBatchedSpecTreeWave__mut(wideTree: bool): bool = all {
    (completedUnifiedWaves < 128),
    unifiedHoistedBytes' = (if (wideTree) 229376 else 114688),
    ffnOnlyHoistedBytes' = (if (wideTree) 983040 else 524288),
    persistentPoolSpawns' = 3,
    perProjectionSpawns' = (if (wideTree) 147 else 87),
    activeZombieHelpers' = 1,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    completedUnifiedWaves' = (completedUnifiedWaves + 1),
    openCascadeRegimeCount' = openCascadeRegimeCount, truncatedValidRegimes' = truncatedValidRegimes, zeroGpuRescueWakes' = zeroGpuRescueWakes, dredEpoch' = dredEpoch, staleEpochRoutes' = staleEpochRoutes, recertPendingMask' = recertPendingMask,
    cascadeTurnsServed' = cascadeTurnsServed,
  }

  action step = any {
    {
      nondet zeroGpuPressure = oneOf(Set(false, true))
      stepOpenCascadeExtendAndServe(zeroGpuPressure)
    },
    stepOpenCascadeDredRetractAndRecert,
    {
      nondet wideTree = oneOf(Set(false, true))
      stepUnifiedBatchedSpecTreeWave__mut(wideTree)
    },
  }

  run positiveUnifiedBatchedSpecTreeAndOpenCascadeTest =
    init
      .then(init)
      .then(stepUnifiedBatchedSpecTreeWave(false))
      .then(stepUnifiedBatchedSpecTreeWave(true))
      .then(stepOpenCascadeExtendAndServe(true))
      .then(stepOpenCascadeDredRetractAndRecert)
      .then(stepOpenCascadeExtendAndServe(false))
      .expect(and {
    invAll,
    (completedUnifiedWaves == 2),
    (activeZombieHelpers == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0),
    (openCascadeRegimeCount >= 8),
    (truncatedValidRegimes == 0),
    (zeroGpuRescueWakes == 0),
    (staleEpochRoutes == 0),
    (dredEpoch == 2),
    (recertPendingMask == 4)
  })
}

module neg_rigid_cardinal_truncation {
  import beyond_transformer_unified_spec_tree_cascade_base.*

  action stepOpenCascadeExtendAndServe__mut(zeroGpuPressure: bool): bool = all {
    (cascadeTurnsServed < 128),
    openCascadeRegimeCount' = (if ((openCascadeRegimeCount < 12)) (openCascadeRegimeCount + 1) else openCascadeRegimeCount),
    truncatedValidRegimes' = 1,
    zeroGpuRescueWakes' = 0,
    staleEpochRoutes' = 0,
    cascadeTurnsServed' = (cascadeTurnsServed + 1),
    dredEpoch' = dredEpoch, recertPendingMask' = recertPendingMask, unifiedHoistedBytes' = unifiedHoistedBytes, ffnOnlyHoistedBytes' = ffnOnlyHoistedBytes, persistentPoolSpawns' = persistentPoolSpawns, perProjectionSpawns' = perProjectionSpawns,
    activeZombieHelpers' = activeZombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs, completedUnifiedWaves' = completedUnifiedWaves,
  }

  action step = any {
    {
      nondet zeroGpuPressure = oneOf(Set(false, true))
      stepOpenCascadeExtendAndServe__mut(zeroGpuPressure)
    },
    stepOpenCascadeDredRetractAndRecert,
    {
      nondet wideTree = oneOf(Set(false, true))
      stepUnifiedBatchedSpecTreeWave(wideTree)
    },
  }

  run positiveUnifiedBatchedSpecTreeAndOpenCascadeTest =
    init
      .then(init)
      .then(stepUnifiedBatchedSpecTreeWave(false))
      .then(stepUnifiedBatchedSpecTreeWave(true))
      .then(stepOpenCascadeExtendAndServe(true))
      .then(stepOpenCascadeDredRetractAndRecert)
      .then(stepOpenCascadeExtendAndServe(false))
      .expect(and {
    invAll,
    (completedUnifiedWaves == 2),
    (activeZombieHelpers == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0),
    (openCascadeRegimeCount >= 8),
    (truncatedValidRegimes == 0),
    (zeroGpuRescueWakes == 0),
    (staleEpochRoutes == 0),
    (dredEpoch == 2),
    (recertPendingMask == 4)
  })
}

module neg_zero_gpu_rescue_woke_gpu {
  import beyond_transformer_unified_spec_tree_cascade_base.*

  action stepOpenCascadeExtendAndServe__mut(zeroGpuPressure: bool): bool = all {
    (cascadeTurnsServed < 128),
    openCascadeRegimeCount' = (if ((openCascadeRegimeCount < 12)) (openCascadeRegimeCount + 1) else openCascadeRegimeCount),
    truncatedValidRegimes' = 0,
    zeroGpuRescueWakes' = 1,
    staleEpochRoutes' = 0,
    cascadeTurnsServed' = (cascadeTurnsServed + 1),
    dredEpoch' = dredEpoch, recertPendingMask' = recertPendingMask, unifiedHoistedBytes' = unifiedHoistedBytes, ffnOnlyHoistedBytes' = ffnOnlyHoistedBytes, persistentPoolSpawns' = persistentPoolSpawns, perProjectionSpawns' = perProjectionSpawns,
    activeZombieHelpers' = activeZombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs, completedUnifiedWaves' = completedUnifiedWaves,
  }

  action step = any {
    {
      nondet zeroGpuPressure = oneOf(Set(false, true))
      stepOpenCascadeExtendAndServe__mut(zeroGpuPressure)
    },
    stepOpenCascadeDredRetractAndRecert,
    {
      nondet wideTree = oneOf(Set(false, true))
      stepUnifiedBatchedSpecTreeWave(wideTree)
    },
  }

  run positiveUnifiedBatchedSpecTreeAndOpenCascadeTest =
    init
      .then(init)
      .then(stepUnifiedBatchedSpecTreeWave(false))
      .then(stepUnifiedBatchedSpecTreeWave(true))
      .then(stepOpenCascadeExtendAndServe(true))
      .then(stepOpenCascadeDredRetractAndRecert)
      .then(stepOpenCascadeExtendAndServe(false))
      .expect(and {
    invAll,
    (completedUnifiedWaves == 2),
    (activeZombieHelpers == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0),
    (openCascadeRegimeCount >= 8),
    (truncatedValidRegimes == 0),
    (zeroGpuRescueWakes == 0),
    (staleEpochRoutes == 0),
    (dredEpoch == 2),
    (recertPendingMask == 4)
  })
}

module neg_stale_epoch_route_leak {
  import beyond_transformer_unified_spec_tree_cascade_base.*

  action stepOpenCascadeDredRetractAndRecert__mut: bool = all {
    (dredEpoch < 64),
    dredEpoch' = (dredEpoch + 1),
    staleEpochRoutes' = 1,
    recertPendingMask' = 4,
    openCascadeRegimeCount' = openCascadeRegimeCount, truncatedValidRegimes' = truncatedValidRegimes, zeroGpuRescueWakes' = zeroGpuRescueWakes, cascadeTurnsServed' = cascadeTurnsServed, unifiedHoistedBytes' = unifiedHoistedBytes, ffnOnlyHoistedBytes' = ffnOnlyHoistedBytes,
    persistentPoolSpawns' = persistentPoolSpawns, perProjectionSpawns' = perProjectionSpawns, activeZombieHelpers' = activeZombieHelpers, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs, completedUnifiedWaves' = completedUnifiedWaves,
  }

  action step = any {
    {
      nondet zeroGpuPressure = oneOf(Set(false, true))
      stepOpenCascadeExtendAndServe(zeroGpuPressure)
    },
    stepOpenCascadeDredRetractAndRecert__mut,
    {
      nondet wideTree = oneOf(Set(false, true))
      stepUnifiedBatchedSpecTreeWave(wideTree)
    },
  }

  run positiveUnifiedBatchedSpecTreeAndOpenCascadeTest =
    init
      .then(init)
      .then(stepUnifiedBatchedSpecTreeWave(false))
      .then(stepUnifiedBatchedSpecTreeWave(true))
      .then(stepOpenCascadeExtendAndServe(true))
      .then(stepOpenCascadeDredRetractAndRecert)
      .then(stepOpenCascadeExtendAndServe(false))
      .expect(and {
    invAll,
    (completedUnifiedWaves == 2),
    (activeZombieHelpers == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0),
    (openCascadeRegimeCount >= 8),
    (truncatedValidRegimes == 0),
    (zeroGpuRescueWakes == 0),
    (staleEpochRoutes == 0),
    (dredEpoch == 2),
    (recertPendingMask == 4)
  })
}
