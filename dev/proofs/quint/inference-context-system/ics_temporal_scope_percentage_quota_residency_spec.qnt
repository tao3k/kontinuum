// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTemporalScopePercentageQuotaResidencySpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_temporal_scope_percentage_quota_residency_base {
  var capPerLayer: int
  var defaultCap: int
  var defaultIntact: int
  var quotaScopeA: int
  var quotaScopeB: int
  var quotaScopeC: int
  var scheduledAdvises: int
  var queryVt: int
  var scopeCStartVt: int
  var scopeBDeadlineVt: int
  var scopeBClosed: int
  var scopeCDefeated: int
  var compEpoch: int
  var nextWaveEpoch: int
  var bloatErr: int
  var defaultEvictErr: int
  var expiredRetainErr: int
  var closedRetainErr: int
  var defeatedRetainErr: int
  var scheduledEvictErr: int
  var crossTenantErr: int
  var inflightGpuErr: int

  action init = all {
    capPerLayer' = 27,
    defaultCap' = 10,
    defaultIntact' = 10,
    quotaScopeA' = 0,
    quotaScopeB' = 0,
    quotaScopeC' = 0,
    scheduledAdvises' = 0,
    queryVt' = 100,
    scopeCStartVt' = 120,
    scopeBDeadlineVt' = 150,
    scopeBClosed' = 0,
    scopeCDefeated' = 0,
    compEpoch' = 1,
    nextWaveEpoch' = 2,
    bloatErr' = 0,
    defaultEvictErr' = 0,
    expiredRetainErr' = 0,
    closedRetainErr' = 0,
    defeatedRetainErr' = 0,
    scheduledEvictErr' = 0,
    crossTenantErr' = 0,
    inflightGpuErr' = 0,
  }

  action mountHighPriorityScopeA: bool = all {
    (quotaScopeA == 0),
    quotaScopeA' = (capPerLayer - defaultCap),
    quotaScopeB' = 0,
    quotaScopeC' = 0,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, scheduledAdvises' = scheduledAdvises, queryVt' = queryVt, scopeCStartVt' = scopeCStartVt,
    scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, bloatErr' = bloatErr,
    defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action rebalanceConcurrentScopeAB: bool = all {
    (queryVt < scopeBDeadlineVt),
    (scopeBClosed == 0),
    quotaScopeA' = 13,
    quotaScopeB' = 4,
    quotaScopeC' = 0,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, scheduledAdvises' = scheduledAdvises, queryVt' = queryVt, scopeCStartVt' = scopeCStartVt,
    scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, bloatErr' = bloatErr,
    defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action scheduleUpcomingPrewarmC: bool = all {
    (queryVt < scopeCStartVt),
    (scopeCDefeated == 0),
    quotaScopeC' = 0,
    scheduledAdvises' = (scheduledAdvises + 1),
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeA' = quotaScopeA, quotaScopeB' = quotaScopeB, queryVt' = queryVt,
    scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch,
    bloatErr' = bloatErr, defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr,
    crossTenantErr' = crossTenantErr, inflightGpuErr' = inflightGpuErr,
  }

  action activateScheduledScopeC: bool = all {
    (scopeCDefeated == 0),
    (queryVt < scopeBDeadlineVt),
    (scopeBClosed == 0),
    queryVt' = scopeCStartVt,
    quotaScopeA' = 6,
    quotaScopeB' = 3,
    quotaScopeC' = 8,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, scheduledAdvises' = scheduledAdvises, scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt,
    scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, bloatErr' = bloatErr, defaultEvictErr' = defaultEvictErr,
    expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr, inflightGpuErr' = inflightGpuErr,
  }

  action expireScopeBDeadline: bool = all {
    (queryVt < scopeBDeadlineVt),
    queryVt' = scopeBDeadlineVt,
    quotaScopeA' = (quotaScopeA + quotaScopeB),
    quotaScopeB' = 0,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeC' = quotaScopeC, scheduledAdvises' = scheduledAdvises, scopeCStartVt' = scopeCStartVt,
    scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, bloatErr' = bloatErr,
    defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action closeScopeB: bool = all {
    (scopeBClosed == 0),
    scopeBClosed' = 1,
    quotaScopeA' = (quotaScopeA + quotaScopeB),
    quotaScopeB' = 0,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeC' = quotaScopeC, scheduledAdvises' = scheduledAdvises, queryVt' = queryVt,
    scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, bloatErr' = bloatErr,
    defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action defeatScopeCDred: bool = all {
    (scopeCDefeated == 0),
    scopeCDefeated' = 1,
    quotaScopeA' = (quotaScopeA + quotaScopeC),
    quotaScopeC' = 0,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeB' = quotaScopeB, scheduledAdvises' = scheduledAdvises, queryVt' = queryVt,
    scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, bloatErr' = bloatErr,
    defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action advanceGpuEpoch: bool = all {
    (compEpoch < nextWaveEpoch),
    compEpoch' = (compEpoch + 1),
    nextWaveEpoch' = (nextWaveEpoch + 1),
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeA' = quotaScopeA, quotaScopeB' = quotaScopeB, quotaScopeC' = quotaScopeC,
    scheduledAdvises' = scheduledAdvises, queryVt' = queryVt, scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated,
    bloatErr' = bloatErr, defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr,
    crossTenantErr' = crossTenantErr, inflightGpuErr' = inflightGpuErr,
  }

  action baseStep = any {
    mountHighPriorityScopeA,
    rebalanceConcurrentScopeAB,
    scheduleUpcomingPrewarmC,
    activateScheduledScopeC,
    expireScopeBDeadline,
    closeScopeB,
    defeatScopeCDred,
    advanceGpuEpoch,
  }

  val temporalScopeQuotaConservationInv = and {
    (defaultCap <= capPerLayer),
    (defaultIntact == defaultCap),
    ((((defaultCap + quotaScopeA) + quotaScopeB) + quotaScopeC) <= capPerLayer),
    ((queryVt >= scopeBDeadlineVt) implies (quotaScopeB == 0)),
    ((scopeBClosed == 1) implies (quotaScopeB == 0)),
    ((scopeCDefeated == 1) implies (quotaScopeC == 0)),
    ((queryVt < scopeCStartVt) implies (quotaScopeC == 0)),
    (compEpoch < nextWaveEpoch)
  }
  val zeroTemporalScopeQuotaFaultsInv = and {
    (bloatErr == 0),
    (defaultEvictErr == 0),
    (expiredRetainErr == 0),
    (closedRetainErr == 0),
    (defeatedRetainErr == 0),
    (scheduledEvictErr == 0),
    (crossTenantErr == 0),
    (inflightGpuErr == 0)
  }

  val invAll = all {
    temporalScopeQuotaConservationInv,
    zeroTemporalScopeQuotaFaultsInv,
  }
}

module ics_temporal_scope_percentage_quota_residency_spec {
  import ics_temporal_scope_percentage_quota_residency_base.*
  export ics_temporal_scope_percentage_quota_residency_base.*

  action step = baseStep

  run temporalScopeQuotaLifecycleRun =
    init
      .then(mountHighPriorityScopeA)
      .then(rebalanceConcurrentScopeAB)
      .then(scheduleUpcomingPrewarmC)
      .then(activateScheduledScopeC)
      .then(expireScopeBDeadline)
      .then(defeatScopeCDred)
      .then(advanceGpuEpoch)
      .expect(and {
    (defaultCap <= capPerLayer),
    (defaultIntact == defaultCap),
    ((((defaultCap + quotaScopeA) + quotaScopeB) + quotaScopeC) <= capPerLayer),
    (quotaScopeB == 0),
    (quotaScopeC == 0),
    (compEpoch < nextWaveEpoch),
    (bloatErr == 0),
    (defaultEvictErr == 0),
    (expiredRetainErr == 0),
    (closedRetainErr == 0),
    (defeatedRetainErr == 0),
    (scheduledEvictErr == 0),
    (crossTenantErr == 0),
    (inflightGpuErr == 0)
  })
}

module neg1_quota_envelope_bloat {
  import ics_temporal_scope_percentage_quota_residency_base.*

  action attackQuotaEnvelopeBloat: bool = all {
    bloatErr' = 1,
    quotaScopeA' = 12,
    quotaScopeB' = 10,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeC' = quotaScopeC, scheduledAdvises' = scheduledAdvises, queryVt' = queryVt,
    scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch,
    defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action step = any {
    baseStep,
    attackQuotaEnvelopeBloat,
  }
}

module neg2_default_scope_evict {
  import ics_temporal_scope_percentage_quota_residency_base.*

  action attackDefaultScopeEvict: bool = all {
    defaultEvictErr' = 1,
    defaultIntact' = 9,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, quotaScopeA' = quotaScopeA, quotaScopeB' = quotaScopeB, quotaScopeC' = quotaScopeC, scheduledAdvises' = scheduledAdvises,
    queryVt' = queryVt, scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch,
    nextWaveEpoch' = nextWaveEpoch, bloatErr' = bloatErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr,
    crossTenantErr' = crossTenantErr, inflightGpuErr' = inflightGpuErr,
  }

  action step = any {
    baseStep,
    attackDefaultScopeEvict,
  }
}

module neg3_expired_deadline_retain {
  import ics_temporal_scope_percentage_quota_residency_base.*

  action attackExpiredDeadlineRetain: bool = all {
    expiredRetainErr' = 1,
    queryVt' = scopeBDeadlineVt,
    quotaScopeB' = 4,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeA' = quotaScopeA, quotaScopeC' = quotaScopeC, scheduledAdvises' = scheduledAdvises,
    scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch,
    bloatErr' = bloatErr, defaultEvictErr' = defaultEvictErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action step = any {
    baseStep,
    attackExpiredDeadlineRetain,
  }
}

module neg4_closed_scope_retain {
  import ics_temporal_scope_percentage_quota_residency_base.*

  action attackClosedScopeRetain: bool = all {
    closedRetainErr' = 1,
    scopeBClosed' = 1,
    quotaScopeB' = 3,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeA' = quotaScopeA, quotaScopeC' = quotaScopeC, scheduledAdvises' = scheduledAdvises,
    queryVt' = queryVt, scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch,
    bloatErr' = bloatErr, defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action step = any {
    baseStep,
    attackClosedScopeRetain,
  }
}

module neg5_defeated_dred_retain {
  import ics_temporal_scope_percentage_quota_residency_base.*

  action attackDefeatedDredRetain: bool = all {
    defeatedRetainErr' = 1,
    scopeCDefeated' = 1,
    quotaScopeC' = 5,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeA' = quotaScopeA, quotaScopeB' = quotaScopeB, scheduledAdvises' = scheduledAdvises,
    queryVt' = queryVt, scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch,
    bloatErr' = bloatErr, defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action step = any {
    baseStep,
    attackDefeatedDredRetain,
  }
}

module neg6_scheduled_tier1_claim {
  import ics_temporal_scope_percentage_quota_residency_base.*

  action attackScheduledTier1Claim: bool = all {
    scheduledEvictErr' = 1,
    queryVt' = 105,
    quotaScopeC' = 4,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeA' = quotaScopeA, quotaScopeB' = quotaScopeB, scheduledAdvises' = scheduledAdvises,
    scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated, compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch,
    bloatErr' = bloatErr, defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr, defeatedRetainErr' = defeatedRetainErr, crossTenantErr' = crossTenantErr,
    inflightGpuErr' = inflightGpuErr,
  }

  action step = any {
    baseStep,
    attackScheduledTier1Claim,
  }
}

module neg7_cross_tenant_scope_leak {
  import ics_temporal_scope_percentage_quota_residency_base.*

  action attackCrossTenantScopeLeak: bool = all {
    crossTenantErr' = 1,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeA' = quotaScopeA, quotaScopeB' = quotaScopeB, quotaScopeC' = quotaScopeC,
    scheduledAdvises' = scheduledAdvises, queryVt' = queryVt, scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated,
    compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, bloatErr' = bloatErr, defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr,
    defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, inflightGpuErr' = inflightGpuErr,
  }

  action step = any {
    baseStep,
    attackCrossTenantScopeLeak,
  }
}

module neg8_inflight_gpu_slot_evict {
  import ics_temporal_scope_percentage_quota_residency_base.*

  action attackInflightGpuSlotEvict: bool = all {
    inflightGpuErr' = 1,
    capPerLayer' = capPerLayer, defaultCap' = defaultCap, defaultIntact' = defaultIntact, quotaScopeA' = quotaScopeA, quotaScopeB' = quotaScopeB, quotaScopeC' = quotaScopeC,
    scheduledAdvises' = scheduledAdvises, queryVt' = queryVt, scopeCStartVt' = scopeCStartVt, scopeBDeadlineVt' = scopeBDeadlineVt, scopeBClosed' = scopeBClosed, scopeCDefeated' = scopeCDefeated,
    compEpoch' = compEpoch, nextWaveEpoch' = nextWaveEpoch, bloatErr' = bloatErr, defaultEvictErr' = defaultEvictErr, expiredRetainErr' = expiredRetainErr, closedRetainErr' = closedRetainErr,
    defeatedRetainErr' = defeatedRetainErr, scheduledEvictErr' = scheduledEvictErr, crossTenantErr' = crossTenantErr,
  }

  action step = any {
    baseStep,
    attackInflightGpuSlotEvict,
  }
}
