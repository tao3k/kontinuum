// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHierarchical1000mKvFoldingSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_hierarchical_1000m_kv_folding_base {
  var logicalCorpusTokens: int
  var rawActiveConeTokens: int
  var mountedPhysKvTokens: int
  var maxCutPhysTokens: int
  var activeStratum: int
  var mountedFoldMask: int
  var storedCutCertRank: int
  var liveDecodeCertRank: int
  var summaryLossBytes: int
  var liveHotExperts: int
  var capPerLayer: int
  var baseCoreCap: int
  var sedimentHydrated: int
  var sedimentModelMatch: int
  var sedimentTombstoned: int
  var defeatLeakErr: int
  var foldAliasErr: int
  var physOverflowErr: int
  var certUpgradeErr: int
  var zombieSedimentErr: int
  var capEvictErr: int

  action init = all {
    logicalCorpusTokens' = 1000000000,
    rawActiveConeTokens' = 96000,
    mountedPhysKvTokens' = 0,
    maxCutPhysTokens' = 1024,
    activeStratum' = 0,
    mountedFoldMask' = 0,
    storedCutCertRank' = 2,
    liveDecodeCertRank' = 1,
    summaryLossBytes' = 0,
    liveHotExperts' = 20,
    capPerLayer' = 48,
    baseCoreCap' = 16,
    sedimentHydrated' = 1,
    sedimentModelMatch' = 1,
    sedimentTombstoned' = 0,
    defeatLeakErr' = 0,
    foldAliasErr' = 0,
    physOverflowErr' = 0,
    certUpgradeErr' = 0,
    zombieSedimentErr' = 0,
    capEvictErr' = 0,
  }

  action mountHierarchicalFoldedCut: bool = all {
    (480 <= maxCutPhysTokens),
    activeStratum' = 1,
    mountedFoldMask' = 268435459,
    mountedPhysKvTokens' = 480,
    storedCutCertRank' = 2,
    liveDecodeCertRank' = 1,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, maxCutPhysTokens' = maxCutPhysTokens, summaryLossBytes' = summaryLossBytes, liveHotExperts' = liveHotExperts, capPerLayer' = capPerLayer,
    baseCoreCap' = baseCoreCap, sedimentHydrated' = sedimentHydrated, sedimentModelMatch' = sedimentModelMatch, sedimentTombstoned' = sedimentTombstoned, defeatLeakErr' = defeatLeakErr, foldAliasErr' = foldAliasErr,
    physOverflowErr' = physOverflowErr, certUpgradeErr' = certUpgradeErr, zombieSedimentErr' = zombieSedimentErr, capEvictErr' = capEvictErr,
  }

  action drillDownUnfoldL1ToL2: bool = all {
    (activeStratum == 1),
    (760 <= maxCutPhysTokens),
    activeStratum' = 2,
    mountedFoldMask' = 536870919,
    mountedPhysKvTokens' = 760,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, maxCutPhysTokens' = maxCutPhysTokens, storedCutCertRank' = storedCutCertRank, liveDecodeCertRank' = liveDecodeCertRank, summaryLossBytes' = summaryLossBytes,
    liveHotExperts' = liveHotExperts, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, sedimentHydrated' = sedimentHydrated, sedimentModelMatch' = sedimentModelMatch, sedimentTombstoned' = sedimentTombstoned,
    defeatLeakErr' = defeatLeakErr, foldAliasErr' = foldAliasErr, physOverflowErr' = physOverflowErr, certUpgradeErr' = certUpgradeErr, zombieSedimentErr' = zombieSedimentErr, capEvictErr' = capEvictErr,
  }

  action relaxDecodeCertMonotone: bool = all {
    (0 <= storedCutCertRank),
    liveDecodeCertRank' = 0,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, mountedPhysKvTokens' = mountedPhysKvTokens, maxCutPhysTokens' = maxCutPhysTokens, activeStratum' = activeStratum, mountedFoldMask' = mountedFoldMask,
    storedCutCertRank' = storedCutCertRank, summaryLossBytes' = summaryLossBytes, liveHotExperts' = liveHotExperts, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, sedimentHydrated' = sedimentHydrated,
    sedimentModelMatch' = sedimentModelMatch, sedimentTombstoned' = sedimentTombstoned, defeatLeakErr' = defeatLeakErr, foldAliasErr' = foldAliasErr, physOverflowErr' = physOverflowErr, certUpgradeErr' = certUpgradeErr,
    zombieSedimentErr' = zombieSedimentErr, capEvictErr' = capEvictErr,
  }

  action hydratePreMountSediment: bool = all {
    (sedimentHydrated == 1),
    (sedimentModelMatch == 1),
    (sedimentTombstoned == 0),
    ((liveHotExperts + 4) <= capPerLayer),
    liveHotExperts' = (liveHotExperts + 4),
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, mountedPhysKvTokens' = mountedPhysKvTokens, maxCutPhysTokens' = maxCutPhysTokens, activeStratum' = activeStratum, mountedFoldMask' = mountedFoldMask,
    storedCutCertRank' = storedCutCertRank, liveDecodeCertRank' = liveDecodeCertRank, summaryLossBytes' = summaryLossBytes, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, sedimentHydrated' = sedimentHydrated,
    sedimentModelMatch' = sedimentModelMatch, sedimentTombstoned' = sedimentTombstoned, defeatLeakErr' = defeatLeakErr, foldAliasErr' = foldAliasErr, physOverflowErr' = physOverflowErr, certUpgradeErr' = certUpgradeErr,
    zombieSedimentErr' = zombieSedimentErr, capEvictErr' = capEvictErr,
  }

  action defeatAndClearStratum: bool = all {
    activeStratum' = 0,
    mountedFoldMask' = 0,
    mountedPhysKvTokens' = 0,
    sedimentTombstoned' = 1,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, maxCutPhysTokens' = maxCutPhysTokens, storedCutCertRank' = storedCutCertRank, liveDecodeCertRank' = liveDecodeCertRank, summaryLossBytes' = summaryLossBytes,
    liveHotExperts' = liveHotExperts, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, sedimentHydrated' = sedimentHydrated, sedimentModelMatch' = sedimentModelMatch, defeatLeakErr' = defeatLeakErr,
    foldAliasErr' = foldAliasErr, physOverflowErr' = physOverflowErr, certUpgradeErr' = certUpgradeErr, zombieSedimentErr' = zombieSedimentErr, capEvictErr' = capEvictErr,
  }

  action baseStep = any {
    mountHierarchicalFoldedCut,
    drillDownUnfoldL1ToL2,
    relaxDecodeCertMonotone,
    hydratePreMountSediment,
    defeatAndClearStratum,
  }

  val hierarchical1000mFoldSafetyInv = and {
    (mountedPhysKvTokens <= maxCutPhysTokens),
    (mountedPhysKvTokens <= rawActiveConeTokens),
    (summaryLossBytes == 0),
    (liveDecodeCertRank <= storedCutCertRank),
    (liveHotExperts <= capPerLayer),
    (baseCoreCap <= capPerLayer)
  }
  val zeroHierarchical1000mFoldFaultsInv = and {
    (defeatLeakErr == 0),
    (foldAliasErr == 0),
    (physOverflowErr == 0),
    (certUpgradeErr == 0),
    (zombieSedimentErr == 0),
    (capEvictErr == 0)
  }

  val invAll = all {
    hierarchical1000mFoldSafetyInv,
    zeroHierarchical1000mFoldFaultsInv,
  }
}

module ics_hierarchical_1000m_kv_folding_spec {
  import ics_hierarchical_1000m_kv_folding_base.*
  export ics_hierarchical_1000m_kv_folding_base.*

  action step = baseStep

  run hierarchical1000mFoldAndMonotoneCertRun =
    init
      .then(hydratePreMountSediment)
      .then(mountHierarchicalFoldedCut)
      .then(relaxDecodeCertMonotone)
      .then(drillDownUnfoldL1ToL2)
      .then(defeatAndClearStratum)
      .expect(and {
    (mountedPhysKvTokens <= maxCutPhysTokens),
    (mountedPhysKvTokens <= rawActiveConeTokens),
    (summaryLossBytes == 0),
    (liveDecodeCertRank <= storedCutCertRank),
    (liveHotExperts <= capPerLayer),
    (baseCoreCap <= capPerLayer),
    (defeatLeakErr == 0),
    (foldAliasErr == 0),
    (physOverflowErr == 0),
    (certUpgradeErr == 0),
    (zombieSedimentErr == 0),
    (capEvictErr == 0)
  })
}

module neg1_defeated_force_unfold {
  import ics_hierarchical_1000m_kv_folding_base.*

  action attackDefeatedForceUnfold: bool = all {
    defeatLeakErr' = 1,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, mountedPhysKvTokens' = mountedPhysKvTokens, maxCutPhysTokens' = maxCutPhysTokens, activeStratum' = activeStratum, mountedFoldMask' = mountedFoldMask,
    storedCutCertRank' = storedCutCertRank, liveDecodeCertRank' = liveDecodeCertRank, summaryLossBytes' = summaryLossBytes, liveHotExperts' = liveHotExperts, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    sedimentHydrated' = sedimentHydrated, sedimentModelMatch' = sedimentModelMatch, sedimentTombstoned' = sedimentTombstoned, foldAliasErr' = foldAliasErr, physOverflowErr' = physOverflowErr, certUpgradeErr' = certUpgradeErr,
    zombieSedimentErr' = zombieSedimentErr, capEvictErr' = capEvictErr,
  }

  action step = any {
    baseStep,
    attackDefeatedForceUnfold,
  }
}

module neg2_fold_stratum_alias {
  import ics_hierarchical_1000m_kv_folding_base.*

  action attackFoldStratumAlias: bool = all {
    foldAliasErr' = 1,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, mountedPhysKvTokens' = mountedPhysKvTokens, maxCutPhysTokens' = maxCutPhysTokens, activeStratum' = activeStratum, mountedFoldMask' = mountedFoldMask,
    storedCutCertRank' = storedCutCertRank, liveDecodeCertRank' = liveDecodeCertRank, summaryLossBytes' = summaryLossBytes, liveHotExperts' = liveHotExperts, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    sedimentHydrated' = sedimentHydrated, sedimentModelMatch' = sedimentModelMatch, sedimentTombstoned' = sedimentTombstoned, defeatLeakErr' = defeatLeakErr, physOverflowErr' = physOverflowErr, certUpgradeErr' = certUpgradeErr,
    zombieSedimentErr' = zombieSedimentErr, capEvictErr' = capEvictErr,
  }

  action step = any {
    baseStep,
    attackFoldStratumAlias,
  }
}

module neg3_phys_ceiling_overflow {
  import ics_hierarchical_1000m_kv_folding_base.*

  action attackPhysCeilingOverflow: bool = all {
    physOverflowErr' = 1,
    mountedPhysKvTokens' = 96000,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, maxCutPhysTokens' = maxCutPhysTokens, activeStratum' = activeStratum, mountedFoldMask' = mountedFoldMask, storedCutCertRank' = storedCutCertRank,
    liveDecodeCertRank' = liveDecodeCertRank, summaryLossBytes' = summaryLossBytes, liveHotExperts' = liveHotExperts, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, sedimentHydrated' = sedimentHydrated,
    sedimentModelMatch' = sedimentModelMatch, sedimentTombstoned' = sedimentTombstoned, defeatLeakErr' = defeatLeakErr, foldAliasErr' = foldAliasErr, certUpgradeErr' = certUpgradeErr, zombieSedimentErr' = zombieSedimentErr,
    capEvictErr' = capEvictErr,
  }

  action step = any {
    baseStep,
    attackPhysCeilingOverflow,
  }
}

module neg4_cert_upgrade_accepted {
  import ics_hierarchical_1000m_kv_folding_base.*

  action attackCertUpgradeAccepted: bool = all {
    certUpgradeErr' = 1,
    storedCutCertRank' = 0,
    liveDecodeCertRank' = 2,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, mountedPhysKvTokens' = mountedPhysKvTokens, maxCutPhysTokens' = maxCutPhysTokens, activeStratum' = activeStratum, mountedFoldMask' = mountedFoldMask,
    summaryLossBytes' = summaryLossBytes, liveHotExperts' = liveHotExperts, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, sedimentHydrated' = sedimentHydrated, sedimentModelMatch' = sedimentModelMatch,
    sedimentTombstoned' = sedimentTombstoned, defeatLeakErr' = defeatLeakErr, foldAliasErr' = foldAliasErr, physOverflowErr' = physOverflowErr, zombieSedimentErr' = zombieSedimentErr, capEvictErr' = capEvictErr,
  }

  action step = any {
    baseStep,
    attackCertUpgradeAccepted,
  }
}

module neg5_zombie_sediment_pre_mount {
  import ics_hierarchical_1000m_kv_folding_base.*

  action attackZombieSedimentPreMount: bool = all {
    zombieSedimentErr' = 1,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, mountedPhysKvTokens' = mountedPhysKvTokens, maxCutPhysTokens' = maxCutPhysTokens, activeStratum' = activeStratum, mountedFoldMask' = mountedFoldMask,
    storedCutCertRank' = storedCutCertRank, liveDecodeCertRank' = liveDecodeCertRank, summaryLossBytes' = summaryLossBytes, liveHotExperts' = liveHotExperts, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap,
    sedimentHydrated' = sedimentHydrated, sedimentModelMatch' = sedimentModelMatch, sedimentTombstoned' = sedimentTombstoned, defeatLeakErr' = defeatLeakErr, foldAliasErr' = foldAliasErr, physOverflowErr' = physOverflowErr,
    certUpgradeErr' = certUpgradeErr, capEvictErr' = capEvictErr,
  }

  action step = any {
    baseStep,
    attackZombieSedimentPreMount,
  }
}

module neg6_pre_mount_exceeds_cap {
  import ics_hierarchical_1000m_kv_folding_base.*

  action attackPreMountExceedsCap: bool = all {
    capEvictErr' = 1,
    liveHotExperts' = 52,
    logicalCorpusTokens' = logicalCorpusTokens, rawActiveConeTokens' = rawActiveConeTokens, mountedPhysKvTokens' = mountedPhysKvTokens, maxCutPhysTokens' = maxCutPhysTokens, activeStratum' = activeStratum, mountedFoldMask' = mountedFoldMask,
    storedCutCertRank' = storedCutCertRank, liveDecodeCertRank' = liveDecodeCertRank, summaryLossBytes' = summaryLossBytes, capPerLayer' = capPerLayer, baseCoreCap' = baseCoreCap, sedimentHydrated' = sedimentHydrated,
    sedimentModelMatch' = sedimentModelMatch, sedimentTombstoned' = sedimentTombstoned, defeatLeakErr' = defeatLeakErr, foldAliasErr' = foldAliasErr, physOverflowErr' = physOverflowErr, certUpgradeErr' = certUpgradeErr,
    zombieSedimentErr' = zombieSedimentErr,
  }

  action step = any {
    baseStep,
    attackPreMountExceedsCap,
  }
}
