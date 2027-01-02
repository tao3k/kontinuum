// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPrefixFloorDiskTierSlabSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_prefix_floor_disk_tier_slab_base {
  var bpatCompactZeroFullRebuilds: int
  var beyondSwaRewindHops: int
  var fullEnvRebuildsOnRollback: int
  var activeUmaUnits: int
  var maxUmaUnits: int
  var allocatedGpuUnits: int
  var freedGpuUnits: int
  var diskSpillCount: int
  var diskWarmReloadCount: int
  var coldBootWarmReloadCount: int
  var diskZeroTrustRejects: int
  var staleMidblockEnvErr: int
  var slabMountStaleEnvErr: int
  var umaOverflowErr: int
  var foreignOrTamperMountErr: int
  var zombieDefeatedMountErr: int
  var gdnMissingRecurErr: int

  action init = all {
    bpatCompactZeroFullRebuilds' = 0,
    beyondSwaRewindHops' = 0,
    fullEnvRebuildsOnRollback' = 0,
    activeUmaUnits' = 0,
    maxUmaUnits' = 2,
    allocatedGpuUnits' = 0,
    freedGpuUnits' = 0,
    diskSpillCount' = 0,
    diskWarmReloadCount' = 0,
    coldBootWarmReloadCount' = 0,
    diskZeroTrustRejects' = 0,
    staleMidblockEnvErr' = 0,
    slabMountStaleEnvErr' = 0,
    umaOverflowErr' = 0,
    foreignOrTamperMountErr' = 0,
    zombieDefeatedMountErr' = 0,
    gdnMissingRecurErr' = 0,
  }

  action bpatTreeCompactPreservePrefix: bool = all {
    (bpatCompactZeroFullRebuilds < 8),
    bpatCompactZeroFullRebuilds' = (bpatCompactZeroFullRebuilds + 1),
    beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr, slabMountStaleEnvErr' = slabMountStaleEnvErr,
    umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action beyondSwaRewindPreservePrefix: bool = all {
    (beyondSwaRewindHops < 8),
    beyondSwaRewindHops' = (beyondSwaRewindHops + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr, slabMountStaleEnvErr' = slabMountStaleEnvErr,
    umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action tier1UmaAdmitUnderCap: bool = all {
    (activeUmaUnits < maxUmaUnits),
    (allocatedGpuUnits < 20),
    activeUmaUnits' = (activeUmaUnits + 1),
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, maxUmaUnits' = maxUmaUnits, freedGpuUnits' = freedGpuUnits, diskSpillCount' = diskSpillCount,
    diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr, slabMountStaleEnvErr' = slabMountStaleEnvErr, umaOverflowErr' = umaOverflowErr,
    foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action tier1UmaEvictSpillToDiskAndAdmit: bool = all {
    (activeUmaUnits == maxUmaUnits),
    (diskSpillCount < 8),
    (allocatedGpuUnits < 20),
    freedGpuUnits' = (freedGpuUnits + 1),
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    diskSpillCount' = (diskSpillCount + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, diskWarmReloadCount' = diskWarmReloadCount,
    coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr, slabMountStaleEnvErr' = slabMountStaleEnvErr, umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr,
    zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action tier2EvictionWarmReloadZeroReprefill: bool = all {
    (diskSpillCount >= 1),
    (activeUmaUnits == maxUmaUnits),
    (diskWarmReloadCount < 8),
    (allocatedGpuUnits < 20),
    freedGpuUnits' = (freedGpuUnits + 1),
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    diskSpillCount' = (diskSpillCount + 1),
    diskWarmReloadCount' = (diskWarmReloadCount + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, coldBootWarmReloadCount' = coldBootWarmReloadCount,
    diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr, slabMountStaleEnvErr' = slabMountStaleEnvErr, umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr,
    gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action tier2ColdBootWarmReloadZeroReprefill: bool = all {
    (diskSpillCount >= 1),
    (coldBootWarmReloadCount < 6),
    (allocatedGpuUnits < 20),
    activeUmaUnits' = 1,
    freedGpuUnits' = (freedGpuUnits + activeUmaUnits),
    allocatedGpuUnits' = (allocatedGpuUnits + 1),
    coldBootWarmReloadCount' = (coldBootWarmReloadCount + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, maxUmaUnits' = maxUmaUnits, diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount,
    diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr, slabMountStaleEnvErr' = slabMountStaleEnvErr, umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr,
    gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action tier2ZeroTrustRejectFallback: bool = all {
    (diskZeroTrustRejects < 6),
    diskZeroTrustRejects' = (diskZeroTrustRejects + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits,
    freedGpuUnits' = freedGpuUnits, diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, staleMidblockEnvErr' = staleMidblockEnvErr, slabMountStaleEnvErr' = slabMountStaleEnvErr,
    umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action baseStep = any {
    bpatTreeCompactPreservePrefix,
    beyondSwaRewindPreservePrefix,
    tier1UmaAdmitUnderCap,
    tier1UmaEvictSpillToDiskAndAdmit,
    tier2EvictionWarmReloadZeroReprefill,
    tier2ColdBootWarmReloadZeroReprefill,
    tier2ZeroTrustRejectFallback,
  }

  val invZeroFullRebuildOnRollback = (fullEnvRebuildsOnRollback == 0)
  val invUmaCapBounded = (activeUmaUnits <= maxUmaUnits)
  val invGpuSlabConservation = (allocatedGpuUnits == (activeUmaUnits + freedGpuUnits))
  val invNoStaleMidblockEnv = (staleMidblockEnvErr == 0)
  val invNoSlabMountStaleEnv = (slabMountStaleEnvErr == 0)
  val invNoUmaOverflow = (umaOverflowErr == 0)
  val invNoForeignOrTamperMount = (foreignOrTamperMountErr == 0)
  val invNoZombieDefeatedMount = (zombieDefeatedMountErr == 0)
  val invNoGdnMissingRecur = (gdnMissingRecurErr == 0)

  val invAll = all {
    invZeroFullRebuildOnRollback,
    invUmaCapBounded,
    invGpuSlabConservation,
    invNoStaleMidblockEnv,
    invNoSlabMountStaleEnv,
    invNoUmaOverflow,
    invNoForeignOrTamperMount,
    invNoZombieDefeatedMount,
    invNoGdnMissingRecur,
  }
}

module ics_prefix_floor_disk_tier_slab_spec {
  import ics_prefix_floor_disk_tier_slab_base.*
  export ics_prefix_floor_disk_tier_slab_base.*

  action step = baseStep

  run endToEndPrefixFloorAndThreeTierDiskReloadTest =
    init
      .then(bpatTreeCompactPreservePrefix)
      .then(beyondSwaRewindPreservePrefix)
      .then(tier1UmaAdmitUnderCap)
      .then(tier1UmaAdmitUnderCap)
      .then(tier1UmaEvictSpillToDiskAndAdmit)
      .then(tier2EvictionWarmReloadZeroReprefill)
      .then(tier2ColdBootWarmReloadZeroReprefill)
      .then(tier2ZeroTrustRejectFallback)
      .expect(and {
    (fullEnvRebuildsOnRollback == 0),
    (diskSpillCount >= 1),
    (diskWarmReloadCount >= 1),
    (coldBootWarmReloadCount >= 1),
    (allocatedGpuUnits == (activeUmaUnits + freedGpuUnits)),
    invAll
  })
}

module neg1_midblock_rewind_ceil_leaves_stale_envelope {
  import ics_prefix_floor_disk_tier_slab_base.*

  action buggyMidblockCeilSkipsDirtyBlockRebuild: bool = all {
    (staleMidblockEnvErr == 0),
    staleMidblockEnvErr' = (staleMidblockEnvErr + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits,
    freedGpuUnits' = freedGpuUnits, diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, slabMountStaleEnvErr' = slabMountStaleEnvErr,
    umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action step = any {
    baseStep,
    buggyMidblockCeilSkipsDirtyBlockRebuild,
  }
}

module neg2_bpat_tree_compact_bumps_prefix_epoch_forces_full_rebuild {
  import ics_prefix_floor_disk_tier_slab_base.*

  action buggyTreeCompactBumpsPrefixEpoch: bool = all {
    (fullEnvRebuildsOnRollback == 0),
    fullEnvRebuildsOnRollback' = (fullEnvRebuildsOnRollback + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr, slabMountStaleEnvErr' = slabMountStaleEnvErr,
    umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action step = any {
    baseStep,
    buggyTreeCompactBumpsPrefixEpoch,
  }
}

module neg3_slab_mount_zero_skips_prefix_invalidation_stale_env {
  import ics_prefix_floor_disk_tier_slab_base.*

  action buggySlabMountZeroKeepsOldPrefixFloor: bool = all {
    (slabMountStaleEnvErr == 0),
    slabMountStaleEnvErr' = (slabMountStaleEnvErr + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits,
    freedGpuUnits' = freedGpuUnits, diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr,
    umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action step = any {
    baseStep,
    buggySlabMountZeroKeepsOldPrefixFloor,
  }
}

module neg4_tier2_reload_without_uma_eviction_overflows_cap {
  import ics_prefix_floor_disk_tier_slab_base.*

  action buggyTier2ReloadPastMaxUmaWithoutEvict: bool = all {
    (umaOverflowErr == 0),
    activeUmaUnits' = (maxUmaUnits + 1),
    umaOverflowErr' = (umaOverflowErr + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits, freedGpuUnits' = freedGpuUnits,
    diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr, slabMountStaleEnvErr' = slabMountStaleEnvErr,
    foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action step = any {
    baseStep,
    buggyTier2ReloadPastMaxUmaWithoutEvict,
  }
}

module neg5_tier2_foreign_model_or_tenant_or_tamper_mounts_poison {
  import ics_prefix_floor_disk_tier_slab_base.*

  action buggyMountForeignOrTamperedKontslb1: bool = all {
    (foreignOrTamperMountErr == 0),
    foreignOrTamperMountErr' = (foreignOrTamperMountErr + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits,
    freedGpuUnits' = freedGpuUnits, diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr,
    slabMountStaleEnvErr' = slabMountStaleEnvErr, umaOverflowErr' = umaOverflowErr, zombieDefeatedMountErr' = zombieDefeatedMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action step = any {
    baseStep,
    buggyMountForeignOrTamperedKontslb1,
  }
}

module neg6_tier2_defeated_entity_slab_resurrects_zombie {
  import ics_prefix_floor_disk_tier_slab_base.*

  action buggyMountDefeatedEntityDiskSlab: bool = all {
    (zombieDefeatedMountErr == 0),
    zombieDefeatedMountErr' = (zombieDefeatedMountErr + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits,
    freedGpuUnits' = freedGpuUnits, diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr,
    slabMountStaleEnvErr' = slabMountStaleEnvErr, umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, gdnMissingRecurErr' = gdnMissingRecurErr,
  }

  action step = any {
    baseStep,
    buggyMountDefeatedEntityDiskSlab,
  }
}

module neg7_gdn_model_tier2_without_recur_bufs_corrupts_state {
  import ics_prefix_floor_disk_tier_slab_base.*

  action buggyMountAttnOnlySlabOntoHybridGdnModel: bool = all {
    (gdnMissingRecurErr == 0),
    gdnMissingRecurErr' = (gdnMissingRecurErr + 1),
    bpatCompactZeroFullRebuilds' = bpatCompactZeroFullRebuilds, beyondSwaRewindHops' = beyondSwaRewindHops, fullEnvRebuildsOnRollback' = fullEnvRebuildsOnRollback, activeUmaUnits' = activeUmaUnits, maxUmaUnits' = maxUmaUnits, allocatedGpuUnits' = allocatedGpuUnits,
    freedGpuUnits' = freedGpuUnits, diskSpillCount' = diskSpillCount, diskWarmReloadCount' = diskWarmReloadCount, coldBootWarmReloadCount' = coldBootWarmReloadCount, diskZeroTrustRejects' = diskZeroTrustRejects, staleMidblockEnvErr' = staleMidblockEnvErr,
    slabMountStaleEnvErr' = slabMountStaleEnvErr, umaOverflowErr' = umaOverflowErr, foreignOrTamperMountErr' = foreignOrTamperMountErr, zombieDefeatedMountErr' = zombieDefeatedMountErr,
  }

  action step = any {
    baseStep,
    buggyMountAttnOnlySlabOntoHybridGdnModel,
  }
}
