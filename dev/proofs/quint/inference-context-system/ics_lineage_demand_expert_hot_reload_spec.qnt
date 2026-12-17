// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsLineageDemandExpertHotReloadSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_lineage_demand_expert_hot_reload_base {
  var liveEpoch: int
  var capPerLayer: int
  var um2aSafeCap: int
  var liveSlots: int
  var completedEpoch: int
  var maxSwappedGpuEpoch: int
  var policyReloadGen: int
  var affinityAdvises: int
  var hotReloads: int
  var dynBufCreates: int
  var crossTenantLeakErr: int
  var defeatedStaleLeakErr: int
  var overBudgetPolicyErr: int
  var inflightGpuCorruptErr: int
  var slotAliasErr: int
  var selfEvictOrFloorErr: int
  var zeroUlpDriftErr: int
  var staleCommitErr: int

  action init = all {
    liveEpoch' = 1,
    capPerLayer' = 29,
    um2aSafeCap' = 29,
    liveSlots' = 14,
    completedEpoch' = 10,
    maxSwappedGpuEpoch' = 10,
    policyReloadGen' = 1,
    affinityAdvises' = 0,
    hotReloads' = 0,
    dynBufCreates' = 0,
    crossTenantLeakErr' = 0,
    defeatedStaleLeakErr' = 0,
    overBudgetPolicyErr' = 0,
    inflightGpuCorruptErr' = 0,
    slotAliasErr' = 0,
    selfEvictOrFloorErr' = 0,
    zeroUlpDriftErr' = 0,
    staleCommitErr' = 0,
  }

  action fireLineageTrigger: bool = all {
    affinityAdvises' = (affinityAdvises + 4),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch,
    policyReloadGen' = policyReloadGen, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr,
    inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action hotReloadTier1Free: bool = all {
    (liveSlots < capPerLayer),
    liveSlots' = (liveSlots + 1),
    hotReloads' = (hotReloads + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch, policyReloadGen' = policyReloadGen,
    affinityAdvises' = affinityAdvises, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr, inflightGpuCorruptErr' = inflightGpuCorruptErr,
    slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action hotReloadTier1QuiescedSwap: bool = all {
    (maxSwappedGpuEpoch <= completedEpoch),
    maxSwappedGpuEpoch' = completedEpoch,
    hotReloads' = (hotReloads + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, policyReloadGen' = policyReloadGen,
    affinityAdvises' = affinityAdvises, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr, inflightGpuCorruptErr' = inflightGpuCorruptErr,
    slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action issueMadvisePrewarm: bool = all {
    affinityAdvises' = (affinityAdvises + 8),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch,
    policyReloadGen' = policyReloadGen, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr,
    inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action mixPooTriggerPolicy: bool = all {
    capPerLayer' = um2aSafeCap,
    policyReloadGen' = (policyReloadGen + 1),
    liveEpoch' = liveEpoch, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch, affinityAdvises' = affinityAdvises,
    hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr, inflightGpuCorruptErr' = inflightGpuCorruptErr,
    slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action commitLineageFootprint: bool = all {
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch,
    policyReloadGen' = policyReloadGen, affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr,
    overBudgetPolicyErr' = overBudgetPolicyErr, inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action completeGpuEpoch: bool = all {
    completedEpoch' = (completedEpoch + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, maxSwappedGpuEpoch' = maxSwappedGpuEpoch, policyReloadGen' = policyReloadGen,
    affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr,
    inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action bumpCorpusEpochFlush: bool = all {
    liveEpoch' = (liveEpoch + 1),
    capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch, policyReloadGen' = policyReloadGen,
    affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr,
    inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action baseStep = any {
    fireLineageTrigger,
    hotReloadTier1Free,
    hotReloadTier1QuiescedSwap,
    issueMadvisePrewarm,
    mixPooTriggerPolicy,
    commitLineageFootprint,
    completeGpuEpoch,
    bumpCorpusEpochFlush,
  }

  val nd10UmaEpochAndZeroAllocBoundsInv = and {
    (capPerLayer <= um2aSafeCap),
    (liveSlots <= capPerLayer),
    (maxSwappedGpuEpoch <= completedEpoch),
    (dynBufCreates == 0)
  }
  val zeroNd10FaultsInv = and {
    (crossTenantLeakErr == 0),
    (defeatedStaleLeakErr == 0),
    (overBudgetPolicyErr == 0),
    (inflightGpuCorruptErr == 0),
    (slotAliasErr == 0),
    (selfEvictOrFloorErr == 0),
    (zeroUlpDriftErr == 0),
    (staleCommitErr == 0)
  }

  val invAll = all {
    nd10UmaEpochAndZeroAllocBoundsInv,
    zeroNd10FaultsInv,
  }
}

module ics_lineage_demand_expert_hot_reload_spec {
  import ics_lineage_demand_expert_hot_reload_base.*
  export ics_lineage_demand_expert_hot_reload_base.*

  action step = baseStep

  run happyPathLineageDemandExpertHotReloadRun =
    init
      .then(fireLineageTrigger)
      .then(hotReloadTier1Free)
      .then(completeGpuEpoch)
      .then(hotReloadTier1QuiescedSwap)
      .then(issueMadvisePrewarm)
      .then(mixPooTriggerPolicy)
      .then(commitLineageFootprint)
      .then(bumpCorpusEpochFlush)
      .expect(and {
    (capPerLayer <= um2aSafeCap),
    (liveSlots <= capPerLayer),
    (maxSwappedGpuEpoch <= completedEpoch),
    (dynBufCreates == 0),
    (crossTenantLeakErr == 0),
    (defeatedStaleLeakErr == 0),
    (overBudgetPolicyErr == 0),
    (inflightGpuCorruptErr == 0),
    (slotAliasErr == 0),
    (selfEvictOrFloorErr == 0),
    (zeroUlpDriftErr == 0),
    (staleCommitErr == 0)
  })
}

module neg1_nd10_cross_tenant_bleed {
  import ics_lineage_demand_expert_hot_reload_base.*

  action attackCrossTenantTrigger: bool = all {
    crossTenantLeakErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch,
    policyReloadGen' = policyReloadGen, affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, defeatedStaleLeakErr' = defeatedStaleLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr,
    inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action step = any {
    baseStep,
    attackCrossTenantTrigger,
  }
}

module neg2_nd10_defeated_stale_lineage {
  import ics_lineage_demand_expert_hot_reload_base.*

  action attackDefeatedStaleTrigger: bool = all {
    defeatedStaleLeakErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch,
    policyReloadGen' = policyReloadGen, affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr,
    inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action step = any {
    baseStep,
    attackDefeatedStaleTrigger,
  }
}

module neg3_nd10_overbudget_poo_policy {
  import ics_lineage_demand_expert_hot_reload_base.*

  action attackOverBudgetPooPolicy: bool = all {
    overBudgetPolicyErr' = 1,
    capPerLayer' = (um2aSafeCap + 32),
    liveEpoch' = liveEpoch, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch, policyReloadGen' = policyReloadGen,
    affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr, inflightGpuCorruptErr' = inflightGpuCorruptErr,
    slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action step = any {
    baseStep,
    attackOverBudgetPooPolicy,
  }
}

module neg4_nd10_inflight_gpu_slot_swap {
  import ics_lineage_demand_expert_hot_reload_base.*

  action attackInflightGpuSwap: bool = all {
    inflightGpuCorruptErr' = 1,
    maxSwappedGpuEpoch' = (completedEpoch + 1),
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, policyReloadGen' = policyReloadGen,
    affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr, overBudgetPolicyErr' = overBudgetPolicyErr,
    slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action step = any {
    baseStep,
    attackInflightGpuSwap,
  }
}

module neg5_nd10_slot_alias_rebind {
  import ics_lineage_demand_expert_hot_reload_base.*

  action attackDuplicateSlotAlias: bool = all {
    slotAliasErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch,
    policyReloadGen' = policyReloadGen, affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr,
    overBudgetPolicyErr' = overBudgetPolicyErr, inflightGpuCorruptErr' = inflightGpuCorruptErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action step = any {
    baseStep,
    attackDuplicateSlotAlias,
  }
}

module neg6_nd10_self_evict_or_floor {
  import ics_lineage_demand_expert_hot_reload_base.*

  action attackSelfEvictOrFloor: bool = all {
    selfEvictOrFloorErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch,
    policyReloadGen' = policyReloadGen, affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr,
    overBudgetPolicyErr' = overBudgetPolicyErr, inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, zeroUlpDriftErr' = zeroUlpDriftErr, staleCommitErr' = staleCommitErr,
  }

  action step = any {
    baseStep,
    attackSelfEvictOrFloor,
  }
}

module neg7_nd10_zero_ulp_offset_drift {
  import ics_lineage_demand_expert_hot_reload_base.*

  action attackZeroUlpOffsetDrift: bool = all {
    zeroUlpDriftErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch,
    policyReloadGen' = policyReloadGen, affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr,
    overBudgetPolicyErr' = overBudgetPolicyErr, inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, staleCommitErr' = staleCommitErr,
  }

  action step = any {
    baseStep,
    attackZeroUlpOffsetDrift,
  }
}

module neg8_nd10_stale_defeated_commit {
  import ics_lineage_demand_expert_hot_reload_base.*

  action attackStaleDefeatedCommit: bool = all {
    staleCommitErr' = 1,
    liveEpoch' = liveEpoch, capPerLayer' = capPerLayer, um2aSafeCap' = um2aSafeCap, liveSlots' = liveSlots, completedEpoch' = completedEpoch, maxSwappedGpuEpoch' = maxSwappedGpuEpoch,
    policyReloadGen' = policyReloadGen, affinityAdvises' = affinityAdvises, hotReloads' = hotReloads, dynBufCreates' = dynBufCreates, crossTenantLeakErr' = crossTenantLeakErr, defeatedStaleLeakErr' = defeatedStaleLeakErr,
    overBudgetPolicyErr' = overBudgetPolicyErr, inflightGpuCorruptErr' = inflightGpuCorruptErr, slotAliasErr' = slotAliasErr, selfEvictOrFloorErr' = selfEvictOrFloorErr, zeroUlpDriftErr' = zeroUlpDriftErr,
  }

  action step = any {
    baseStep,
    attackStaleDefeatedCommit,
  }
}
