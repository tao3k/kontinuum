// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerMlaTombstoneClusterSpec.lean`.
// POO-unified Batched MLA + Zero-Alloc Flat-KV Spec Tree & Bounded Lock-Free
// Causal-Tombstone Cluster Session Eviction + 6 oracle-preserving delta mutants.

module beyond_transformer_mla_tombstone_cluster_base {
  var maxSessions: int
  var liveSessions: int
  var evictedSessions: int
  var reclaimedArenas: int
  var tombstoneEpochFloor: int
  var reopenedSessionEpoch: int
  var amnesiaRevocationLeaks: int
  var recertPendingMask: int
  var mlaWaves: int
  var hoistedMlaPasses: int
  var serialMlaPasses: int
  var flatKvScratchReuses: int
  var warmSdpaReoutAllocs: int
  var zeroUlpViolations: int
  var leakedCowSeqs: int

  action init = all {
    maxSessions' = 2,
    liveSessions' = 0,
    evictedSessions' = 0,
    reclaimedArenas' = 0,
    tombstoneEpochFloor' = 1,
    reopenedSessionEpoch' = 1,
    amnesiaRevocationLeaks' = 0,
    recertPendingMask' = 1,
    mlaWaves' = 0,
    hoistedMlaPasses' = 0,
    serialMlaPasses' = 0,
    flatKvScratchReuses' = 0,
    warmSdpaReoutAllocs' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
  }

  action stepAdmitWithBoundedEviction(retractBeforeEvict: bool): bool = all {
    (evictedSessions < 128),
    liveSessions' = (if ((liveSessions < maxSessions)) (liveSessions + 1) else maxSessions),
    evictedSessions' = (if ((liveSessions >= maxSessions)) (evictedSessions + 1) else evictedSessions),
    reclaimedArenas' = (if ((liveSessions >= maxSessions)) (reclaimedArenas + 1) else reclaimedArenas),
    tombstoneEpochFloor' = (if (retractBeforeEvict) (tombstoneEpochFloor + 1) else tombstoneEpochFloor),
    reopenedSessionEpoch' = (if (retractBeforeEvict) (tombstoneEpochFloor + 1) else tombstoneEpochFloor),
    amnesiaRevocationLeaks' = 0,
    recertPendingMask' = 1,
    maxSessions' = maxSessions, mlaWaves' = mlaWaves, hoistedMlaPasses' = hoistedMlaPasses, serialMlaPasses' = serialMlaPasses, flatKvScratchReuses' = flatKvScratchReuses, warmSdpaReoutAllocs' = warmSdpaReoutAllocs,
    zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action stepReopenEvictedSessionFromTombstone: bool = all {
    (evictedSessions > 0),
    reopenedSessionEpoch' = tombstoneEpochFloor,
    amnesiaRevocationLeaks' = 0,
    recertPendingMask' = 1,
    maxSessions' = maxSessions, liveSessions' = liveSessions, evictedSessions' = evictedSessions, reclaimedArenas' = reclaimedArenas, tombstoneEpochFloor' = tombstoneEpochFloor, mlaWaves' = mlaWaves,
    hoistedMlaPasses' = hoistedMlaPasses, serialMlaPasses' = serialMlaPasses, flatKvScratchReuses' = flatKvScratchReuses, warmSdpaReoutAllocs' = warmSdpaReoutAllocs, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action stepBatchedMlaFlatKvWave(multiNodeTree: bool): bool = all {
    (mlaWaves < 128),
    mlaWaves' = (mlaWaves + 1),
    hoistedMlaPasses' = (hoistedMlaPasses + 2),
    serialMlaPasses' = (serialMlaPasses + 5),
    flatKvScratchReuses' = (flatKvScratchReuses + 5),
    warmSdpaReoutAllocs' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    maxSessions' = maxSessions, liveSessions' = liveSessions, evictedSessions' = evictedSessions, reclaimedArenas' = reclaimedArenas, tombstoneEpochFloor' = tombstoneEpochFloor, reopenedSessionEpoch' = reopenedSessionEpoch,
    amnesiaRevocationLeaks' = amnesiaRevocationLeaks, recertPendingMask' = recertPendingMask,
  }

  action baseStep = any {
    {
      nondet retractBeforeEvict = oneOf(Set(false, true))
      stepAdmitWithBoundedEviction(retractBeforeEvict)
    },
    stepReopenEvictedSessionFromTombstone,
    {
      nondet multiNodeTree = oneOf(Set(false, true))
      stepBatchedMlaFlatKvWave(multiNodeTree)
    },
  }

  val invBoundedTombstoneEvictionSafety = and {
    (liveSessions <= maxSessions),
    (reclaimedArenas == evictedSessions),
    (reopenedSessionEpoch >= tombstoneEpochFloor),
    (amnesiaRevocationLeaks == 0),
    (recertPendingMask == 1)
  }
  val invMlaFlatKvSpecTreeDominance = and {
    (hoistedMlaPasses <= serialMlaPasses),
    (warmSdpaReoutAllocs == 0),
    (zeroUlpViolations == 0),
    (leakedCowSeqs == 0)
  }

  val invAll = all {
    invBoundedTombstoneEvictionSafety,
    invMlaFlatKvSpecTreeDominance,
  }
}

module beyond_transformer_mla_tombstone_cluster_positive {
  import beyond_transformer_mla_tombstone_cluster_base.*
  export beyond_transformer_mla_tombstone_cluster_base.*

  action step = baseStep

  run positiveMlaFlatKvAndTombstoneEvictionTest =
    init
      .then(init)
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepAdmitWithBoundedEviction(false))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepReopenEvictedSessionFromTombstone)
      .expect(and {
    invAll,
    (mlaWaves == 2),
    (hoistedMlaPasses < serialMlaPasses),
    (warmSdpaReoutAllocs == 0),
    (liveSessions <= maxSessions),
    (evictedSessions == 1),
    (reclaimedArenas == 1),
    (reopenedSessionEpoch >= 3),
    (amnesiaRevocationLeaks == 0)
  })
}

module neg_serial_mla_regression {
  import beyond_transformer_mla_tombstone_cluster_base.*

  action stepBatchedMlaFlatKvWave__mut(multiNodeTree: bool): bool = all {
    (mlaWaves < 128),
    mlaWaves' = (mlaWaves + 1),
    hoistedMlaPasses' = (serialMlaPasses + 6),
    serialMlaPasses' = (serialMlaPasses + 5),
    flatKvScratchReuses' = (flatKvScratchReuses + 5),
    warmSdpaReoutAllocs' = 0,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    maxSessions' = maxSessions, liveSessions' = liveSessions, evictedSessions' = evictedSessions, reclaimedArenas' = reclaimedArenas, tombstoneEpochFloor' = tombstoneEpochFloor, reopenedSessionEpoch' = reopenedSessionEpoch,
    amnesiaRevocationLeaks' = amnesiaRevocationLeaks, recertPendingMask' = recertPendingMask,
  }

  action step = any {
    {
      nondet retractBeforeEvict = oneOf(Set(false, true))
      stepAdmitWithBoundedEviction(retractBeforeEvict)
    },
    stepReopenEvictedSessionFromTombstone,
    {
      nondet multiNodeTree = oneOf(Set(false, true))
      stepBatchedMlaFlatKvWave__mut(multiNodeTree)
    },
  }

  run positiveMlaFlatKvAndTombstoneEvictionTest =
    init
      .then(init)
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepAdmitWithBoundedEviction(false))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepReopenEvictedSessionFromTombstone)
      .expect(and {
    invAll,
    (mlaWaves == 2),
    (hoistedMlaPasses < serialMlaPasses),
    (warmSdpaReoutAllocs == 0),
    (liveSessions <= maxSessions),
    (evictedSessions == 1),
    (reclaimedArenas == 1),
    (reopenedSessionEpoch >= 3),
    (amnesiaRevocationLeaks == 0)
  })
}

module neg_warm_flatkv_reout_churn {
  import beyond_transformer_mla_tombstone_cluster_base.*

  action stepBatchedMlaFlatKvWave__mut(multiNodeTree: bool): bool = all {
    (mlaWaves < 128),
    mlaWaves' = (mlaWaves + 1),
    hoistedMlaPasses' = (hoistedMlaPasses + 2),
    serialMlaPasses' = (serialMlaPasses + 5),
    flatKvScratchReuses' = (flatKvScratchReuses + 5),
    warmSdpaReoutAllocs' = 16,
    zeroUlpViolations' = 0,
    leakedCowSeqs' = 0,
    maxSessions' = maxSessions, liveSessions' = liveSessions, evictedSessions' = evictedSessions, reclaimedArenas' = reclaimedArenas, tombstoneEpochFloor' = tombstoneEpochFloor, reopenedSessionEpoch' = reopenedSessionEpoch,
    amnesiaRevocationLeaks' = amnesiaRevocationLeaks, recertPendingMask' = recertPendingMask,
  }

  action step = any {
    {
      nondet retractBeforeEvict = oneOf(Set(false, true))
      stepAdmitWithBoundedEviction(retractBeforeEvict)
    },
    stepReopenEvictedSessionFromTombstone,
    {
      nondet multiNodeTree = oneOf(Set(false, true))
      stepBatchedMlaFlatKvWave__mut(multiNodeTree)
    },
  }

  run positiveMlaFlatKvAndTombstoneEvictionTest =
    init
      .then(init)
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepAdmitWithBoundedEviction(false))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepReopenEvictedSessionFromTombstone)
      .expect(and {
    invAll,
    (mlaWaves == 2),
    (hoistedMlaPasses < serialMlaPasses),
    (warmSdpaReoutAllocs == 0),
    (liveSessions <= maxSessions),
    (evictedSessions == 1),
    (reclaimedArenas == 1),
    (reopenedSessionEpoch >= 3),
    (amnesiaRevocationLeaks == 0)
  })
}

module neg_mla_batched_0ulp_drift {
  import beyond_transformer_mla_tombstone_cluster_base.*

  action stepBatchedMlaFlatKvWave__mut(multiNodeTree: bool): bool = all {
    (mlaWaves < 128),
    mlaWaves' = (mlaWaves + 1),
    hoistedMlaPasses' = (hoistedMlaPasses + 2),
    serialMlaPasses' = (serialMlaPasses + 5),
    flatKvScratchReuses' = (flatKvScratchReuses + 5),
    warmSdpaReoutAllocs' = 0,
    zeroUlpViolations' = 1,
    leakedCowSeqs' = 0,
    maxSessions' = maxSessions, liveSessions' = liveSessions, evictedSessions' = evictedSessions, reclaimedArenas' = reclaimedArenas, tombstoneEpochFloor' = tombstoneEpochFloor, reopenedSessionEpoch' = reopenedSessionEpoch,
    amnesiaRevocationLeaks' = amnesiaRevocationLeaks, recertPendingMask' = recertPendingMask,
  }

  action step = any {
    {
      nondet retractBeforeEvict = oneOf(Set(false, true))
      stepAdmitWithBoundedEviction(retractBeforeEvict)
    },
    stepReopenEvictedSessionFromTombstone,
    {
      nondet multiNodeTree = oneOf(Set(false, true))
      stepBatchedMlaFlatKvWave__mut(multiNodeTree)
    },
  }

  run positiveMlaFlatKvAndTombstoneEvictionTest =
    init
      .then(init)
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepAdmitWithBoundedEviction(false))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepReopenEvictedSessionFromTombstone)
      .expect(and {
    invAll,
    (mlaWaves == 2),
    (hoistedMlaPasses < serialMlaPasses),
    (warmSdpaReoutAllocs == 0),
    (liveSessions <= maxSessions),
    (evictedSessions == 1),
    (reclaimedArenas == 1),
    (reopenedSessionEpoch >= 3),
    (amnesiaRevocationLeaks == 0)
  })
}

module neg_unbounded_session_leak {
  import beyond_transformer_mla_tombstone_cluster_base.*

  action stepAdmitWithBoundedEviction__mut(retractBeforeEvict: bool): bool = all {
    (evictedSessions < 128),
    liveSessions' = (maxSessions + 1),
    evictedSessions' = (if ((liveSessions >= maxSessions)) (evictedSessions + 1) else evictedSessions),
    reclaimedArenas' = (if ((liveSessions >= maxSessions)) (reclaimedArenas + 1) else reclaimedArenas),
    tombstoneEpochFloor' = (if (retractBeforeEvict) (tombstoneEpochFloor + 1) else tombstoneEpochFloor),
    reopenedSessionEpoch' = (if (retractBeforeEvict) (tombstoneEpochFloor + 1) else tombstoneEpochFloor),
    amnesiaRevocationLeaks' = 0,
    recertPendingMask' = 1,
    maxSessions' = maxSessions, mlaWaves' = mlaWaves, hoistedMlaPasses' = hoistedMlaPasses, serialMlaPasses' = serialMlaPasses, flatKvScratchReuses' = flatKvScratchReuses, warmSdpaReoutAllocs' = warmSdpaReoutAllocs,
    zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action step = any {
    {
      nondet retractBeforeEvict = oneOf(Set(false, true))
      stepAdmitWithBoundedEviction__mut(retractBeforeEvict)
    },
    stepReopenEvictedSessionFromTombstone,
    {
      nondet multiNodeTree = oneOf(Set(false, true))
      stepBatchedMlaFlatKvWave(multiNodeTree)
    },
  }

  run positiveMlaFlatKvAndTombstoneEvictionTest =
    init
      .then(init)
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepAdmitWithBoundedEviction(false))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepReopenEvictedSessionFromTombstone)
      .expect(and {
    invAll,
    (mlaWaves == 2),
    (hoistedMlaPasses < serialMlaPasses),
    (warmSdpaReoutAllocs == 0),
    (liveSessions <= maxSessions),
    (evictedSessions == 1),
    (reclaimedArenas == 1),
    (reopenedSessionEpoch >= 3),
    (amnesiaRevocationLeaks == 0)
  })
}

module neg_zombie_arena_on_evict {
  import beyond_transformer_mla_tombstone_cluster_base.*

  action stepAdmitWithBoundedEviction__mut(retractBeforeEvict: bool): bool = all {
    (evictedSessions < 128),
    liveSessions' = (if ((liveSessions < maxSessions)) (liveSessions + 1) else maxSessions),
    evictedSessions' = (if ((liveSessions >= maxSessions)) (evictedSessions + 1) else evictedSessions),
    reclaimedArenas' = 0,
    tombstoneEpochFloor' = (if (retractBeforeEvict) (tombstoneEpochFloor + 1) else tombstoneEpochFloor),
    reopenedSessionEpoch' = (if (retractBeforeEvict) (tombstoneEpochFloor + 1) else tombstoneEpochFloor),
    amnesiaRevocationLeaks' = 0,
    recertPendingMask' = 1,
    maxSessions' = maxSessions, mlaWaves' = mlaWaves, hoistedMlaPasses' = hoistedMlaPasses, serialMlaPasses' = serialMlaPasses, flatKvScratchReuses' = flatKvScratchReuses, warmSdpaReoutAllocs' = warmSdpaReoutAllocs,
    zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action step = any {
    {
      nondet retractBeforeEvict = oneOf(Set(false, true))
      stepAdmitWithBoundedEviction__mut(retractBeforeEvict)
    },
    stepReopenEvictedSessionFromTombstone,
    {
      nondet multiNodeTree = oneOf(Set(false, true))
      stepBatchedMlaFlatKvWave(multiNodeTree)
    },
  }

  run positiveMlaFlatKvAndTombstoneEvictionTest =
    init
      .then(init)
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepAdmitWithBoundedEviction(false))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepReopenEvictedSessionFromTombstone)
      .expect(and {
    invAll,
    (mlaWaves == 2),
    (hoistedMlaPasses < serialMlaPasses),
    (warmSdpaReoutAllocs == 0),
    (liveSessions <= maxSessions),
    (evictedSessions == 1),
    (reclaimedArenas == 1),
    (reopenedSessionEpoch >= 3),
    (amnesiaRevocationLeaks == 0)
  })
}

module neg_amnesia_eviction_epoch_reset {
  import beyond_transformer_mla_tombstone_cluster_base.*

  action stepReopenEvictedSessionFromTombstone__mut: bool = all {
    (evictedSessions > 0),
    reopenedSessionEpoch' = 0,
    amnesiaRevocationLeaks' = 0,
    recertPendingMask' = 1,
    maxSessions' = maxSessions, liveSessions' = liveSessions, evictedSessions' = evictedSessions, reclaimedArenas' = reclaimedArenas, tombstoneEpochFloor' = tombstoneEpochFloor, mlaWaves' = mlaWaves,
    hoistedMlaPasses' = hoistedMlaPasses, serialMlaPasses' = serialMlaPasses, flatKvScratchReuses' = flatKvScratchReuses, warmSdpaReoutAllocs' = warmSdpaReoutAllocs, zeroUlpViolations' = zeroUlpViolations, leakedCowSeqs' = leakedCowSeqs,
  }

  action step = any {
    {
      nondet retractBeforeEvict = oneOf(Set(false, true))
      stepAdmitWithBoundedEviction(retractBeforeEvict)
    },
    stepReopenEvictedSessionFromTombstone__mut,
    {
      nondet multiNodeTree = oneOf(Set(false, true))
      stepBatchedMlaFlatKvWave(multiNodeTree)
    },
  }

  run positiveMlaFlatKvAndTombstoneEvictionTest =
    init
      .then(init)
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepBatchedMlaFlatKvWave(true))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepAdmitWithBoundedEviction(false))
      .then(stepAdmitWithBoundedEviction(true))
      .then(stepReopenEvictedSessionFromTombstone)
      .expect(and {
    invAll,
    (mlaWaves == 2),
    (hoistedMlaPasses < serialMlaPasses),
    (warmSdpaReoutAllocs == 0),
    (liveSessions <= maxSessions),
    (evictedSessions == 1),
    (reclaimedArenas == 1),
    (reopenedSessionEpoch >= 3),
    (amnesiaRevocationLeaks == 0)
  })
}
