// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsCrossTurnPrefixAsyncReloadTieringSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_cross_turn_prefix_async_reload_tiering_base {
  var protHostA: int
  var probHostA: int
  var hostBUnits: int
  var maxHostUnitsPerTen: int
  var diskCommittedProtA: int
  var diskCommittedProbA: int
  var inflightSpillsA: int
  var inflightReloadsA: int
  var reloadGpuHandles: int
  var bgReloadHitsA: int
  var crossTurnHitsA: int
  var fgDiskMissA: int
  var suboptimalPrefixErr: int
  var reloadGpuHandleErr: int
  var defeatedReloadErr: int
  var staleEpochReloadErr: int
  var protectedThrashErr: int
  var uncommittedDropErr: int
  var crossTenantBleedErr: int

  action init = all {
    protHostA' = 0,
    probHostA' = 0,
    hostBUnits' = 0,
    maxHostUnitsPerTen' = 2,
    diskCommittedProtA' = 0,
    diskCommittedProbA' = 0,
    inflightSpillsA' = 0,
    inflightReloadsA' = 0,
    reloadGpuHandles' = 0,
    bgReloadHitsA' = 0,
    crossTurnHitsA' = 0,
    fgDiskMissA' = 0,
    suboptimalPrefixErr' = 0,
    reloadGpuHandleErr' = 0,
    defeatedReloadErr' = 0,
    staleEpochReloadErr' = 0,
    protectedThrashErr' = 0,
    uncommittedDropErr' = 0,
    crossTenantBleedErr' = 0,
  }

  action admitProbationaryLeafA: bool = all {
    (((protHostA + probHostA) + 1) <= maxHostUnitsPerTen),
    probHostA' = (probHostA + 1),
    inflightSpillsA' = (inflightSpillsA + 1),
    protHostA' = protHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA, inflightReloadsA' = inflightReloadsA,
    reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr,
    defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action completeAsyncSpillProbA: bool = all {
    (inflightSpillsA >= 1),
    inflightSpillsA' = (inflightSpillsA - 1),
    diskCommittedProbA' = (diskCommittedProbA + 1),
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, inflightReloadsA' = inflightReloadsA,
    reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr,
    defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action promoteParentViaCrossTurnHitA: bool = all {
    (probHostA >= 1),
    (diskCommittedProbA >= 1),
    probHostA' = (probHostA - 1),
    protHostA' = (protHostA + 1),
    diskCommittedProbA' = (diskCommittedProbA - 1),
    diskCommittedProtA' = (diskCommittedProtA + 1),
    crossTurnHitsA' = (crossTurnHitsA + 1),
    hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, inflightSpillsA' = inflightSpillsA, inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA,
    fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr,
    uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action evictProbationaryScanResistantA: bool = all {
    (probHostA >= 1),
    (diskCommittedProbA >= 1),
    (inflightSpillsA == 0),
    probHostA' = (probHostA - 1),
    protHostA' = protHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA, inflightSpillsA' = inflightSpillsA,
    inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr,
    reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action enqueueGpuZeroAsyncReloadA: bool = all {
    ((diskCommittedProtA + diskCommittedProbA) >= 1),
    (reloadGpuHandles == 0),
    inflightReloadsA' = (inflightReloadsA + 1),
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA,
    inflightSpillsA' = inflightSpillsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr,
    reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action commitVerifiedAsyncReloadA: bool = all {
    (inflightReloadsA >= 1),
    (((protHostA + probHostA) + 1) <= maxHostUnitsPerTen),
    inflightReloadsA' = (inflightReloadsA - 1),
    probHostA' = (probHostA + 1),
    bgReloadHitsA' = (bgReloadHitsA + 1),
    protHostA' = protHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA, inflightSpillsA' = inflightSpillsA,
    reloadGpuHandles' = reloadGpuHandles, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr,
    staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action cancelAsyncReloadOnFenceChangeA: bool = all {
    (inflightReloadsA >= 1),
    inflightReloadsA' = (inflightReloadsA - 1),
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA,
    inflightSpillsA' = inflightSpillsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr,
    reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action admitTenantB: bool = all {
    ((hostBUnits + 1) <= maxHostUnitsPerTen),
    hostBUnits' = (hostBUnits + 1),
    protHostA' = protHostA, probHostA' = probHostA, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA, inflightSpillsA' = inflightSpillsA,
    inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr,
    reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action drainAndReleaseZeroLeak: bool = all {
    (inflightSpillsA == 0),
    (inflightReloadsA == 0),
    protHostA' = 0,
    probHostA' = 0,
    hostBUnits' = 0,
    maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA, inflightSpillsA' = inflightSpillsA, inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles,
    bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr,
    staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action baseStep = any {
    admitProbationaryLeafA,
    completeAsyncSpillProbA,
    promoteParentViaCrossTurnHitA,
    evictProbationaryScanResistantA,
    enqueueGpuZeroAsyncReloadA,
    commitVerifiedAsyncReloadA,
    cancelAsyncReloadOnFenceChangeA,
    admitTenantB,
    drainAndReleaseZeroLeak,
  }

  val scanResistantHostTierBoundedInv = and {
    (protHostA >= 0),
    (probHostA >= 0),
    (hostBUnits >= 0),
    ((protHostA + probHostA) <= maxHostUnitsPerTen),
    (hostBUnits <= maxHostUnitsPerTen)
  }
  val gpuZeroAsyncReloadWorkerInv = and {
    (inflightSpillsA >= 0),
    (inflightReloadsA >= 0),
    (diskCommittedProtA >= 0),
    (diskCommittedProbA >= 0),
    (reloadGpuHandles == 0)
  }
  val zeroCrossTurnReloadAndTierFaultsInv = and {
    (suboptimalPrefixErr == 0),
    (reloadGpuHandleErr == 0),
    (defeatedReloadErr == 0),
    (staleEpochReloadErr == 0),
    (protectedThrashErr == 0),
    (uncommittedDropErr == 0),
    (crossTenantBleedErr == 0)
  }

  val invAll = all {
    scanResistantHostTierBoundedInv,
    gpuZeroAsyncReloadWorkerInv,
    zeroCrossTurnReloadAndTierFaultsInv,
  }
}

module ics_cross_turn_prefix_async_reload_tiering_spec {
  import ics_cross_turn_prefix_async_reload_tiering_base.*
  export ics_cross_turn_prefix_async_reload_tiering_base.*

  action step = baseStep

  run crossTurnPrefixAsyncReloadScanResistantTest =
    init
      .then(admitTenantB)
      .then(admitProbationaryLeafA)
      .then(completeAsyncSpillProbA)
      .then(promoteParentViaCrossTurnHitA)
      .then(admitProbationaryLeafA)
      .then(completeAsyncSpillProbA)
      .then(evictProbationaryScanResistantA)
      .then(enqueueGpuZeroAsyncReloadA)
      .then(commitVerifiedAsyncReloadA)
      .then(drainAndReleaseZeroLeak)
      .expect(and {
    (crossTurnHitsA == 1),
    (bgReloadHitsA == 1),
    (reloadGpuHandles == 0),
    (protHostA == 0),
    (probHostA == 0),
    (hostBUnits == 0),
    (suboptimalPrefixErr == 0),
    (reloadGpuHandleErr == 0),
    (defeatedReloadErr == 0),
    (staleEpochReloadErr == 0),
    (protectedThrashErr == 0),
    (uncommittedDropErr == 0),
    (crossTenantBleedErr == 0)
  })
}

module neg1_shorter_intra_batch_overrides_cross_turn_prefix {
  import ics_cross_turn_prefix_async_reload_tiering_base.*

  action bugPickShorterIntraBatchOverHotCrossTurnPrefix: bool = all {
    (suboptimalPrefixErr == 0),
    suboptimalPrefixErr' = 1,
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA,
    inflightSpillsA' = inflightSpillsA, inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA,
    reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action step = any {
    baseStep,
    bugPickShorterIntraBatchOverHotCrossTurnPrefix,
  }
}

module neg2_async_cold_reload_worker_holds_gpu_handle {
  import ics_cross_turn_prefix_async_reload_tiering_base.*

  action bugAsyncColdReloadWorkerAcquiresGpuHandle: bool = all {
    (reloadGpuHandleErr == 0),
    reloadGpuHandles' = 1,
    reloadGpuHandleErr' = 1,
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA,
    inflightSpillsA' = inflightSpillsA, inflightReloadsA' = inflightReloadsA, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA, suboptimalPrefixErr' = suboptimalPrefixErr,
    defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action step = any {
    baseStep,
    bugAsyncColdReloadWorkerAcquiresGpuHandle,
  }
}

module neg3_defeated_slab_async_cold_reload_commit {
  import ics_cross_turn_prefix_async_reload_tiering_base.*

  action bugCommitDefeatedSlabFromAsyncReload: bool = all {
    (defeatedReloadErr == 0),
    defeatedReloadErr' = 1,
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA,
    inflightSpillsA' = inflightSpillsA, inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA,
    suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action step = any {
    baseStep,
    bugCommitDefeatedSlabFromAsyncReload,
  }
}

module neg4_stale_epoch_async_cold_reload_commit {
  import ics_cross_turn_prefix_async_reload_tiering_base.*

  action bugCommitStaleEpochSlabFromAsyncReload: bool = all {
    (staleEpochReloadErr == 0),
    staleEpochReloadErr' = 1,
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA,
    inflightSpillsA' = inflightSpillsA, inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA,
    suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action step = any {
    baseStep,
    bugCommitStaleEpochSlabFromAsyncReload,
  }
}

module neg5_evict_protected_parent_over_probationary_leaf {
  import ics_cross_turn_prefix_async_reload_tiering_base.*

  action bugEvictProtectedParentWhileProbationaryLeafExists: bool = all {
    (protectedThrashErr == 0),
    protectedThrashErr' = 1,
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA,
    inflightSpillsA' = inflightSpillsA, inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA,
    suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, uncommittedDropErr' = uncommittedDropErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action step = any {
    baseStep,
    bugEvictProtectedParentWhileProbationaryLeafExists,
  }
}

module neg6_evict_uncommitted_probationary_before_spill {
  import ics_cross_turn_prefix_async_reload_tiering_base.*

  action bugEvictUncommittedProbationaryBeforeNvmeSpill: bool = all {
    (uncommittedDropErr == 0),
    uncommittedDropErr' = 1,
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA,
    inflightSpillsA' = inflightSpillsA, inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA,
    suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action step = any {
    baseStep,
    bugEvictUncommittedProbationaryBeforeNvmeSpill,
  }
}

module neg7_cross_tenant_reload_or_eviction_bleed {
  import ics_cross_turn_prefix_async_reload_tiering_base.*

  action bugCrossTenantReloadOrEvictionBleed: bool = all {
    (crossTenantBleedErr == 0),
    crossTenantBleedErr' = 1,
    protHostA' = protHostA, probHostA' = probHostA, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedProtA' = diskCommittedProtA, diskCommittedProbA' = diskCommittedProbA,
    inflightSpillsA' = inflightSpillsA, inflightReloadsA' = inflightReloadsA, reloadGpuHandles' = reloadGpuHandles, bgReloadHitsA' = bgReloadHitsA, crossTurnHitsA' = crossTurnHitsA, fgDiskMissA' = fgDiskMissA,
    suboptimalPrefixErr' = suboptimalPrefixErr, reloadGpuHandleErr' = reloadGpuHandleErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr, protectedThrashErr' = protectedThrashErr, uncommittedDropErr' = uncommittedDropErr,
  }

  action step = any {
    baseStep,
    bugCrossTenantReloadOrEvictionBleed,
  }
}
