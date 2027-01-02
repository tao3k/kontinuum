// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsTopologyCertifiedKvAndTieredHostEvictionSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_topology_certified_kv_and_tiered_host_eviction_base {
  var hostAUnits: int
  var hostBUnits: int
  var maxHostUnitsPerTen: int
  var diskCommittedA: int
  var diskCommittedB: int
  var inflightSpillsA: int
  var allocatedGpuUnits: int
  var activeUmaUnits: int
  var stageCapUnits: int
  var freedGpuUnits: int
  var coldReloadHits: int
  var topoMismatchErr: int
  var shannonDenseErr: int
  var uncommittedDropErr: int
  var hostCapOverflowErr: int
  var crossTenantEvictErr: int
  var defeatedReloadErr: int
  var staleEpochReloadErr: int

  action init = all {
    hostAUnits' = 0,
    hostBUnits' = 0,
    maxHostUnitsPerTen' = 2,
    diskCommittedA' = 0,
    diskCommittedB' = 0,
    inflightSpillsA' = 0,
    allocatedGpuUnits' = 0,
    activeUmaUnits' = 0,
    stageCapUnits' = 0,
    freedGpuUnits' = 0,
    coldReloadHits' = 0,
    topoMismatchErr' = 0,
    shannonDenseErr' = 0,
    uncommittedDropErr' = 0,
    hostCapOverflowErr' = 0,
    crossTenantEvictErr' = 0,
    defeatedReloadErr' = 0,
    staleEpochReloadErr' = 0,
  }

  action certifyTopologyAndAdmitA: bool = all {
    ((hostAUnits + 1) <= maxHostUnitsPerTen),
    hostAUnits' = (hostAUnits + 1),
    inflightSpillsA' = (inflightSpillsA + 1),
    stageCapUnits' = (stageCapUnits + 1),
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, activeUmaUnits' = activeUmaUnits, freedGpuUnits' = freedGpuUnits,
    coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr, shannonDenseErr' = shannonDenseErr, uncommittedDropErr' = uncommittedDropErr, hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr,
    defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action completeAsyncSpillA: bool = all {
    (inflightSpillsA >= 1),
    inflightSpillsA' = (inflightSpillsA - 1),
    diskCommittedA' = (diskCommittedA + 1),
    hostAUnits' = hostAUnits, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedB' = diskCommittedB, allocatedGpuUnits' = allocatedGpuUnits, activeUmaUnits' = activeUmaUnits,
    stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr, shannonDenseErr' = shannonDenseErr, uncommittedDropErr' = uncommittedDropErr,
    hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action evictLruAIntoDiskBackedTier: bool = all {
    (hostAUnits >= 1),
    (diskCommittedA >= 1),
    (inflightSpillsA == 0),
    hostAUnits' = (hostAUnits - 1),
    hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA, allocatedGpuUnits' = allocatedGpuUnits,
    activeUmaUnits' = activeUmaUnits, stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr, shannonDenseErr' = shannonDenseErr,
    uncommittedDropErr' = uncommittedDropErr, hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action coldReloadFromDiskA: bool = all {
    (diskCommittedA >= 1),
    ((hostAUnits + 1) <= maxHostUnitsPerTen),
    hostAUnits' = (hostAUnits + 1),
    coldReloadHits' = (coldReloadHits + 1),
    hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA, allocatedGpuUnits' = allocatedGpuUnits,
    activeUmaUnits' = activeUmaUnits, stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, topoMismatchErr' = topoMismatchErr, shannonDenseErr' = shannonDenseErr, uncommittedDropErr' = uncommittedDropErr,
    hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action admitTenantB: bool = all {
    ((hostBUnits + 1) <= maxHostUnitsPerTen),
    hostBUnits' = (hostBUnits + 1),
    diskCommittedB' = (diskCommittedB + 1),
    hostAUnits' = hostAUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, inflightSpillsA' = inflightSpillsA, allocatedGpuUnits' = allocatedGpuUnits, activeUmaUnits' = activeUmaUnits,
    stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr, shannonDenseErr' = shannonDenseErr, uncommittedDropErr' = uncommittedDropErr,
    hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action drainAndReleaseZeroLeak: bool = all {
    (inflightSpillsA == 0),
    hostAUnits' = 0,
    hostBUnits' = 0,
    activeUmaUnits' = 0,
    stageCapUnits' = 0,
    freedGpuUnits' = ((freedGpuUnits + activeUmaUnits) + stageCapUnits),
    maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA, allocatedGpuUnits' = allocatedGpuUnits, coldReloadHits' = coldReloadHits,
    topoMismatchErr' = topoMismatchErr, shannonDenseErr' = shannonDenseErr, uncommittedDropErr' = uncommittedDropErr, hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr,
    staleEpochReloadErr' = staleEpochReloadErr,
  }

  action baseStep = any {
    certifyTopologyAndAdmitA,
    completeAsyncSpillA,
    evictLruAIntoDiskBackedTier,
    coldReloadFromDiskA,
    admitTenantB,
    drainAndReleaseZeroLeak,
  }

  val hostRadixBoundedPerTenantInv = and {
    (hostAUnits >= 0),
    (hostBUnits >= 0),
    (hostAUnits <= maxHostUnitsPerTen),
    (hostBUnits <= maxHostUnitsPerTen)
  }
  val gpuAndSpillConservationInv = and {
    (inflightSpillsA >= 0),
    (diskCommittedA >= 0),
    (diskCommittedB >= 0),
    (activeUmaUnits >= 0),
    (stageCapUnits >= 0),
    (allocatedGpuUnits == ((activeUmaUnits + stageCapUnits) + freedGpuUnits))
  }
  val topologyCertifiedAndZeroTierFaultsInv = and {
    (topoMismatchErr == 0),
    (shannonDenseErr == 0),
    (uncommittedDropErr == 0),
    (hostCapOverflowErr == 0),
    (crossTenantEvictErr == 0),
    (defeatedReloadErr == 0),
    (staleEpochReloadErr == 0)
  }

  val invAll = all {
    hostRadixBoundedPerTenantInv,
    gpuAndSpillConservationInv,
    topologyCertifiedAndZeroTierFaultsInv,
  }
}

module ics_topology_certified_kv_and_tiered_host_eviction_spec {
  import ics_topology_certified_kv_and_tiered_host_eviction_base.*
  export ics_topology_certified_kv_and_tiered_host_eviction_base.*

  action step = baseStep

  run certifiedTieredHostEvictionColdReloadTest =
    init
      .then(certifyTopologyAndAdmitA)
      .then(completeAsyncSpillA)
      .then(admitTenantB)
      .then(certifyTopologyAndAdmitA)
      .then(completeAsyncSpillA)
      .then(evictLruAIntoDiskBackedTier)
      .then(coldReloadFromDiskA)
      .then(drainAndReleaseZeroLeak)
      .expect(and {
    (diskCommittedA == 2),
    (diskCommittedB == 1),
    (coldReloadHits == 1),
    (hostAUnits == 0),
    (hostBUnits == 0),
    (allocatedGpuUnits == freedGpuUnits),
    (topoMismatchErr == 0),
    (shannonDenseErr == 0),
    (uncommittedDropErr == 0),
    (hostCapOverflowErr == 0),
    (crossTenantEvictErr == 0),
    (defeatedReloadErr == 0),
    (staleEpochReloadErr == 0)
  })
}

module neg1_inflated_headcount_formula_bypass {
  import ics_topology_certified_kv_and_tiered_host_eviction_base.*

  action bugAcceptUnverifiedHeadCountKvBytes: bool = all {
    (topoMismatchErr == 0),
    topoMismatchErr' = 1,
    hostAUnits' = hostAUnits, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA,
    allocatedGpuUnits' = allocatedGpuUnits, activeUmaUnits' = activeUmaUnits, stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, shannonDenseErr' = shannonDenseErr,
    uncommittedDropErr' = uncommittedDropErr, hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action step = any {
    baseStep,
    bugAcceptUnverifiedHeadCountKvBytes,
  }
}

module neg2_shannon_dense_fake_collapse_claim {
  import ics_topology_certified_kv_and_tiered_host_eviction_base.*

  action bugClaimSublinearKvOnDenseIncompressibleCone: bool = all {
    (shannonDenseErr == 0),
    shannonDenseErr' = 1,
    hostAUnits' = hostAUnits, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA,
    allocatedGpuUnits' = allocatedGpuUnits, activeUmaUnits' = activeUmaUnits, stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr,
    uncommittedDropErr' = uncommittedDropErr, hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action step = any {
    baseStep,
    bugClaimSublinearKvOnDenseIncompressibleCone,
  }
}

module neg3_evict_host_entry_before_nvme_commit {
  import ics_topology_certified_kv_and_tiered_host_eviction_base.*

  action bugDropHostRamSlabWhileAsyncSpillStillInFlight: bool = all {
    (uncommittedDropErr == 0),
    uncommittedDropErr' = 1,
    hostAUnits' = hostAUnits, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA,
    allocatedGpuUnits' = allocatedGpuUnits, activeUmaUnits' = activeUmaUnits, stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr,
    shannonDenseErr' = shannonDenseErr, hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action step = any {
    baseStep,
    bugDropHostRamSlabWhileAsyncSpillStillInFlight,
  }
}

module neg4_host_radix_per_tenant_cap_overflow {
  import ics_topology_certified_kv_and_tiered_host_eviction_base.*

  action bugAdmitHostRamEntryBeyondTenantCap: bool = all {
    (hostCapOverflowErr == 0),
    hostAUnits' = (maxHostUnitsPerTen + 1),
    hostCapOverflowErr' = 1,
    hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA, allocatedGpuUnits' = allocatedGpuUnits,
    activeUmaUnits' = activeUmaUnits, stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr, shannonDenseErr' = shannonDenseErr,
    uncommittedDropErr' = uncommittedDropErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action step = any {
    baseStep,
    bugAdmitHostRamEntryBeyondTenantCap,
  }
}

module neg5_cross_tenant_host_ram_eviction_bleed {
  import ics_topology_certified_kv_and_tiered_host_eviction_base.*

  action bugEvictTenantBHostEntryUnderTenantAPressure: bool = all {
    (crossTenantEvictErr == 0),
    crossTenantEvictErr' = 1,
    hostAUnits' = hostAUnits, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA,
    allocatedGpuUnits' = allocatedGpuUnits, activeUmaUnits' = activeUmaUnits, stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr,
    shannonDenseErr' = shannonDenseErr, uncommittedDropErr' = uncommittedDropErr, hostCapOverflowErr' = hostCapOverflowErr, defeatedReloadErr' = defeatedReloadErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action step = any {
    baseStep,
    bugEvictTenantBHostEntryUnderTenantAPressure,
  }
}

module neg6_defeated_slab_cold_reload_from_nvme {
  import ics_topology_certified_kv_and_tiered_host_eviction_base.*

  action bugReloadDredDefeatedSlabFromKontslb1: bool = all {
    (defeatedReloadErr == 0),
    defeatedReloadErr' = 1,
    hostAUnits' = hostAUnits, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA,
    allocatedGpuUnits' = allocatedGpuUnits, activeUmaUnits' = activeUmaUnits, stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr,
    shannonDenseErr' = shannonDenseErr, uncommittedDropErr' = uncommittedDropErr, hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, staleEpochReloadErr' = staleEpochReloadErr,
  }

  action step = any {
    baseStep,
    bugReloadDredDefeatedSlabFromKontslb1,
  }
}

module neg7_stale_epoch_slab_cold_reload_from_nvme {
  import ics_topology_certified_kv_and_tiered_host_eviction_base.*

  action bugReloadStaleEpochSlabFromKontslb1: bool = all {
    (staleEpochReloadErr == 0),
    staleEpochReloadErr' = 1,
    hostAUnits' = hostAUnits, hostBUnits' = hostBUnits, maxHostUnitsPerTen' = maxHostUnitsPerTen, diskCommittedA' = diskCommittedA, diskCommittedB' = diskCommittedB, inflightSpillsA' = inflightSpillsA,
    allocatedGpuUnits' = allocatedGpuUnits, activeUmaUnits' = activeUmaUnits, stageCapUnits' = stageCapUnits, freedGpuUnits' = freedGpuUnits, coldReloadHits' = coldReloadHits, topoMismatchErr' = topoMismatchErr,
    shannonDenseErr' = shannonDenseErr, uncommittedDropErr' = uncommittedDropErr, hostCapOverflowErr' = hostCapOverflowErr, crossTenantEvictErr' = crossTenantEvictErr, defeatedReloadErr' = defeatedReloadErr,
  }

  action step = any {
    baseStep,
    bugReloadStaleEpochSlabFromKontslb1,
  }
}
