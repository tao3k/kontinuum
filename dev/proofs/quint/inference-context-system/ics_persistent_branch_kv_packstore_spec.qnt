// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsPersistentBranchKvPackstoreSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_persistent_branch_kv_packstore_base {
  var liveModelFp: int
  var diskModelFp: int
  var liveEpoch: int
  var diskEpoch: int
  var liveCertRank: int
  var diskCertRank: int
  var hasGdn: int
  var diskRecurCount: int
  var tier1LiveBytes: int
  var tier1MaxBytes: int
  var stageAllocBytes: int
  var stageFreedBytes: int
  var stageLiveBytes: int
  var diskLiveEntries: int
  var lastPrefillCalls: int
  var crossModelErr: int
  var gdnStripErr: int
  var certDowngradeErr: int
  var tier1OverflowErr: int
  var zombieDiskErr: int
  var uncoalescedRecErr: int
  var coldFpvTaxErr: int
  var sedimentPoisonErr: int

  action init = all {
    liveModelFp' = 101,
    diskModelFp' = 101,
    liveEpoch' = 1,
    diskEpoch' = 1,
    liveCertRank' = 1,
    diskCertRank' = 1,
    hasGdn' = 1,
    diskRecurCount' = 48,
    tier1LiveBytes' = 0,
    tier1MaxBytes' = 256,
    stageAllocBytes' = 0,
    stageFreedBytes' = 0,
    stageLiveBytes' = 0,
    diskLiveEntries' = 0,
    lastPrefillCalls' = 0,
    crossModelErr' = 0,
    gdnStripErr' = 0,
    certDowngradeErr' = 0,
    tier1OverflowErr' = 0,
    zombieDiskErr' = 0,
    uncoalescedRecErr' = 0,
    coldFpvTaxErr' = 0,
    sedimentPoisonErr' = 0,
  }

  action persistBranchToDisk: bool = all {
    diskModelFp' = liveModelFp,
    diskEpoch' = liveEpoch,
    diskCertRank' = liveCertRank,
    diskRecurCount' = 48,
    diskLiveEntries' = (diskLiveEntries + 1),
    liveModelFp' = liveModelFp, liveEpoch' = liveEpoch, liveCertRank' = liveCertRank, hasGdn' = hasGdn, tier1LiveBytes' = tier1LiveBytes, tier1MaxBytes' = tier1MaxBytes,
    stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes, stageLiveBytes' = stageLiveBytes, lastPrefillCalls' = lastPrefillCalls, crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr,
    certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr, zombieDiskErr' = zombieDiskErr, uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action hydrateDualTargetWithinBudget: bool = all {
    (0 < diskLiveEntries),
    ((tier1LiveBytes + 64) <= tier1MaxBytes),
    (stageLiveBytes == 0),
    tier1LiveBytes' = (tier1LiveBytes + 64),
    stageAllocBytes' = (stageAllocBytes + 64),
    stageLiveBytes' = 64,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank,
    hasGdn' = hasGdn, diskRecurCount' = diskRecurCount, tier1MaxBytes' = tier1MaxBytes, stageFreedBytes' = stageFreedBytes, diskLiveEntries' = diskLiveEntries, lastPrefillCalls' = lastPrefillCalls,
    crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr, zombieDiskErr' = zombieDiskErr, uncoalescedRecErr' = uncoalescedRecErr,
    coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action hydrateDualTargetReuseStage: bool = all {
    (0 < diskLiveEntries),
    ((tier1LiveBytes + 64) <= tier1MaxBytes),
    (0 < stageLiveBytes),
    tier1LiveBytes' = (tier1LiveBytes + 64),
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank,
    hasGdn' = hasGdn, diskRecurCount' = diskRecurCount, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes, stageLiveBytes' = stageLiveBytes,
    diskLiveEntries' = diskLiveEntries, lastPrefillCalls' = lastPrefillCalls, crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr,
    zombieDiskErr' = zombieDiskErr, uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action hydrateDirectLiveOversized: bool = all {
    (0 < diskLiveEntries),
    (tier1MaxBytes < (tier1LiveBytes + 64)),
    (stageLiveBytes == 0),
    stageAllocBytes' = (stageAllocBytes + 64),
    stageLiveBytes' = 64,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank,
    hasGdn' = hasGdn, diskRecurCount' = diskRecurCount, tier1LiveBytes' = tier1LiveBytes, tier1MaxBytes' = tier1MaxBytes, stageFreedBytes' = stageFreedBytes, diskLiveEntries' = diskLiveEntries,
    lastPrefillCalls' = lastPrefillCalls, crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr, zombieDiskErr' = zombieDiskErr,
    uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action dredDualTierEvict: bool = all {
    liveEpoch' = (liveEpoch + 1),
    diskEpoch' = (liveEpoch + 1),
    tier1LiveBytes' = 0,
    diskLiveEntries' = 0,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank, hasGdn' = hasGdn, diskRecurCount' = diskRecurCount,
    tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes, stageLiveBytes' = stageLiveBytes, lastPrefillCalls' = lastPrefillCalls, crossModelErr' = crossModelErr,
    gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr, zombieDiskErr' = zombieDiskErr, uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr,
    sedimentPoisonErr' = sedimentPoisonErr,
  }

  action recurrentAnchorTailCoalesce: bool = all {
    lastPrefillCalls' = 2,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank,
    hasGdn' = hasGdn, diskRecurCount' = diskRecurCount, tier1LiveBytes' = tier1LiveBytes, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes,
    stageLiveBytes' = stageLiveBytes, diskLiveEntries' = diskLiveEntries, crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr,
    zombieDiskErr' = zombieDiskErr, uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action releaseSessionStagePool: bool = all {
    stageFreedBytes' = (stageFreedBytes + stageLiveBytes),
    stageLiveBytes' = 0,
    tier1LiveBytes' = 0,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank,
    hasGdn' = hasGdn, diskRecurCount' = diskRecurCount, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, diskLiveEntries' = diskLiveEntries, lastPrefillCalls' = lastPrefillCalls,
    crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr, zombieDiskErr' = zombieDiskErr, uncoalescedRecErr' = uncoalescedRecErr,
    coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action baseStep = any {
    persistBranchToDisk,
    hydrateDualTargetWithinBudget,
    hydrateDualTargetReuseStage,
    hydrateDirectLiveOversized,
    dredDualTierEvict,
    recurrentAnchorTailCoalesce,
    releaseSessionStagePool,
  }

  val persistentPackstoreSafetyInv = and {
    (diskModelFp == liveModelFp),
    (diskEpoch == liveEpoch),
    (liveCertRank <= diskCertRank),
    (tier1LiveBytes <= tier1MaxBytes),
    ((stageLiveBytes + stageFreedBytes) == stageAllocBytes),
    (lastPrefillCalls <= 2)
  }
  val zeroPersistentPackstoreFaultsInv = and {
    (crossModelErr == 0),
    (gdnStripErr == 0),
    (certDowngradeErr == 0),
    (tier1OverflowErr == 0),
    (zombieDiskErr == 0),
    (uncoalescedRecErr == 0),
    (coldFpvTaxErr == 0),
    (sedimentPoisonErr == 0)
  }

  val invAll = all {
    persistentPackstoreSafetyInv,
    zeroPersistentPackstoreFaultsInv,
  }
}

module ics_persistent_branch_kv_packstore_spec {
  import ics_persistent_branch_kv_packstore_base.*
  export ics_persistent_branch_kv_packstore_base.*

  action step = baseStep

  run persistentPackstoreLifecycleRun =
    init
      .then(persistBranchToDisk)
      .then(hydrateDualTargetWithinBudget)
      .then(recurrentAnchorTailCoalesce)
      .then(dredDualTierEvict)
      .then(releaseSessionStagePool)
      .expect(and {
    (diskModelFp == liveModelFp),
    (diskEpoch == liveEpoch),
    (liveCertRank <= diskCertRank),
    (tier1LiveBytes <= tier1MaxBytes),
    ((stageLiveBytes + stageFreedBytes) == stageAllocBytes),
    (lastPrefillCalls <= 2),
    (crossModelErr == 0),
    (gdnStripErr == 0),
    (certDowngradeErr == 0),
    (tier1OverflowErr == 0),
    (zombieDiskErr == 0),
    (uncoalescedRecErr == 0),
    (coldFpvTaxErr == 0),
    (sedimentPoisonErr == 0)
  })
}

module neg1_cross_model_disk_hit {
  import ics_persistent_branch_kv_packstore_base.*

  action attackCrossModelDiskHit: bool = all {
    crossModelErr' = 1,
    diskModelFp' = 202,
    liveModelFp' = liveModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank, hasGdn' = hasGdn,
    diskRecurCount' = diskRecurCount, tier1LiveBytes' = tier1LiveBytes, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes, stageLiveBytes' = stageLiveBytes,
    diskLiveEntries' = diskLiveEntries, lastPrefillCalls' = lastPrefillCalls, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr, zombieDiskErr' = zombieDiskErr,
    uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action step = any {
    baseStep,
    attackCrossModelDiskHit,
  }
}

module neg2_gdn_stripped_disk_mount {
  import ics_persistent_branch_kv_packstore_base.*

  action attackGdnStrippedDiskMount: bool = all {
    gdnStripErr' = 1,
    diskRecurCount' = 0,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank,
    hasGdn' = hasGdn, tier1LiveBytes' = tier1LiveBytes, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes, stageLiveBytes' = stageLiveBytes,
    diskLiveEntries' = diskLiveEntries, lastPrefillCalls' = lastPrefillCalls, crossModelErr' = crossModelErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr, zombieDiskErr' = zombieDiskErr,
    uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action step = any {
    baseStep,
    attackGdnStrippedDiskMount,
  }
}

module neg3_cert_downgrade_disk_hit {
  import ics_persistent_branch_kv_packstore_base.*

  action attackCertDowngradeDiskHit: bool = all {
    certDowngradeErr' = 1,
    diskCertRank' = 0,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, hasGdn' = hasGdn,
    diskRecurCount' = diskRecurCount, tier1LiveBytes' = tier1LiveBytes, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes, stageLiveBytes' = stageLiveBytes,
    diskLiveEntries' = diskLiveEntries, lastPrefillCalls' = lastPrefillCalls, crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, tier1OverflowErr' = tier1OverflowErr, zombieDiskErr' = zombieDiskErr,
    uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action step = any {
    baseStep,
    attackCertDowngradeDiskHit,
  }
}

module neg4_oversized_dual_target_overflow {
  import ics_persistent_branch_kv_packstore_base.*

  action attackOversizedDualTarget: bool = all {
    tier1OverflowErr' = 1,
    tier1LiveBytes' = 320,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank,
    hasGdn' = hasGdn, diskRecurCount' = diskRecurCount, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes, stageLiveBytes' = stageLiveBytes,
    diskLiveEntries' = diskLiveEntries, lastPrefillCalls' = lastPrefillCalls, crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, zombieDiskErr' = zombieDiskErr,
    uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action step = any {
    baseStep,
    attackOversizedDualTarget,
  }
}

module neg5_dred_zombie_disk_slab_retained {
  import ics_persistent_branch_kv_packstore_base.*

  action attackDredZombieDiskSlab: bool = all {
    zombieDiskErr' = 1,
    liveEpoch' = (liveEpoch + 1),
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank, hasGdn' = hasGdn,
    diskRecurCount' = diskRecurCount, tier1LiveBytes' = tier1LiveBytes, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes, stageLiveBytes' = stageLiveBytes,
    diskLiveEntries' = diskLiveEntries, lastPrefillCalls' = lastPrefillCalls, crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr,
    uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action step = any {
    baseStep,
    attackDredZombieDiskSlab,
  }
}

module neg6_uncoalesced_rec_and_cold_fpv_tax {
  import ics_persistent_branch_kv_packstore_base.*

  action attackUncoalescedRecColdFpv: bool = all {
    uncoalescedRecErr' = 1,
    lastPrefillCalls' = 5,
    coldFpvTaxErr' = 1,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank,
    hasGdn' = hasGdn, diskRecurCount' = diskRecurCount, tier1LiveBytes' = tier1LiveBytes, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes,
    stageLiveBytes' = stageLiveBytes, diskLiveEntries' = diskLiveEntries, crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr, tier1OverflowErr' = tier1OverflowErr,
    zombieDiskErr' = zombieDiskErr, sedimentPoisonErr' = sedimentPoisonErr,
  }

  action step = any {
    baseStep,
    attackUncoalescedRecColdFpv,
  }
}

module neg7_cross_model_sediment_poison {
  import ics_persistent_branch_kv_packstore_base.*

  action attackCrossModelSedimentPoison: bool = all {
    sedimentPoisonErr' = 1,
    liveModelFp' = liveModelFp, diskModelFp' = diskModelFp, liveEpoch' = liveEpoch, diskEpoch' = diskEpoch, liveCertRank' = liveCertRank, diskCertRank' = diskCertRank,
    hasGdn' = hasGdn, diskRecurCount' = diskRecurCount, tier1LiveBytes' = tier1LiveBytes, tier1MaxBytes' = tier1MaxBytes, stageAllocBytes' = stageAllocBytes, stageFreedBytes' = stageFreedBytes,
    stageLiveBytes' = stageLiveBytes, diskLiveEntries' = diskLiveEntries, lastPrefillCalls' = lastPrefillCalls, crossModelErr' = crossModelErr, gdnStripErr' = gdnStripErr, certDowngradeErr' = certDowngradeErr,
    tier1OverflowErr' = tier1OverflowErr, zombieDiskErr' = zombieDiskErr, uncoalescedRecErr' = uncoalescedRecErr, coldFpvTaxErr' = coldFpvTaxErr,
  }

  action step = any {
    baseStep,
    attackCrossModelSedimentPoison,
  }
}
