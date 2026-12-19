// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHardwareExcludeMconeOrgEnrichSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_hardware_exclude_mcone_org_enrich_base {
  var mountedUncompKv: int
  var hasGdnLayers: int
  var aligned32Mount: int
  var retractedOutsideSwa: int
  var hasRetractedResident: int
  var hwExcludeMaskActive: int
  var kvCompressionLoss: int
  var baseRePrefillCount: int
  var mconeHolesCompleted: int
  var persistedOrgEdges: int
  var coldReloadEdgeHits: int
  var excludeLeakErr: int
  var gdnOrSwaUnsafeExclErr: int
  var whatIfPersistErr: int
  var unalignedCollateralErr: int
  var causalEchoLeakErr: int

  action init = all {
    mountedUncompKv' = 0,
    hasGdnLayers' = 0,
    aligned32Mount' = 0,
    retractedOutsideSwa' = 1,
    hasRetractedResident' = 0,
    hwExcludeMaskActive' = 0,
    kvCompressionLoss' = 0,
    baseRePrefillCount' = 0,
    mconeHolesCompleted' = 0,
    persistedOrgEdges' = 0,
    coldReloadEdgeHits' = 0,
    excludeLeakErr' = 0,
    gdnOrSwaUnsafeExclErr' = 0,
    whatIfPersistErr' = 0,
    unalignedCollateralErr' = 0,
    causalEchoLeakErr' = 0,
  }

  action actMountGlobalSwaAligned32: bool = all {
    (mountedUncompKv == 0),
    mountedUncompKv' = 1,
    hasGdnLayers' = 0,
    aligned32Mount' = 1,
    retractedOutsideSwa' = 1,
    hasRetractedResident' = 0,
    hwExcludeMaskActive' = 0,
    kvCompressionLoss' = kvCompressionLoss, baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr,
    gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr, whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action actMountHybridGdn: bool = all {
    (mountedUncompKv == 1),
    hasGdnLayers' = 1,
    aligned32Mount' = 1,
    hasRetractedResident' = 0,
    hwExcludeMaskActive' = 0,
    mountedUncompKv' = mountedUncompKv, retractedOutsideSwa' = retractedOutsideSwa, kvCompressionLoss' = kvCompressionLoss, baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, persistedOrgEdges' = persistedOrgEdges,
    coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr, whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action actRetractOutsideSwa: bool = all {
    (mountedUncompKv == 1),
    (hasRetractedResident == 0),
    hasRetractedResident' = 1,
    retractedOutsideSwa' = 1,
    hwExcludeMaskActive' = 0,
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, kvCompressionLoss' = kvCompressionLoss, baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted,
    persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr, whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr,
    causalEchoLeakErr' = causalEchoLeakErr,
  }

  action actRetractInsideSwa: bool = all {
    (mountedUncompKv == 1),
    (hasRetractedResident == 0),
    hasRetractedResident' = 1,
    retractedOutsideSwa' = 0,
    hwExcludeMaskActive' = 0,
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, kvCompressionLoss' = kvCompressionLoss, baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted,
    persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr, whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr,
    causalEchoLeakErr' = causalEchoLeakErr,
  }

  action actHardwareExcludeRetarget: bool = all {
    (mountedUncompKv == 1),
    (hasRetractedResident == 1),
    (hasGdnLayers == 0),
    (aligned32Mount == 1),
    (retractedOutsideSwa == 1),
    (hwExcludeMaskActive == 0),
    hwExcludeMaskActive' = 1,
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, hasRetractedResident' = hasRetractedResident, kvCompressionLoss' = kvCompressionLoss,
    baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr,
    whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action actFailClosedDredReassembly: bool = all {
    (mountedUncompKv == 1),
    (hasRetractedResident == 1),
    (baseRePrefillCount < 8),
    hasRetractedResident' = 0,
    hwExcludeMaskActive' = 0,
    baseRePrefillCount' = (baseRePrefillCount + 1),
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, kvCompressionLoss' = kvCompressionLoss, mconeHolesCompleted' = mconeHolesCompleted,
    persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr, whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr,
    causalEchoLeakErr' = causalEchoLeakErr,
  }

  action actExecuteUncompressedMconeWave: bool = all {
    (mountedUncompKv == 1),
    ((hasRetractedResident == 0) or (hwExcludeMaskActive == 1)),
    (mconeHolesCompleted < 16),
    mconeHolesCompleted' = (mconeHolesCompleted + 4),
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, hasRetractedResident' = hasRetractedResident, hwExcludeMaskActive' = hwExcludeMaskActive,
    kvCompressionLoss' = kvCompressionLoss, baseRePrefillCount' = baseRePrefillCount, persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr,
    whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action actPersistCalibratedCommittedEdge: bool = all {
    (mountedUncompKv == 1),
    (persistedOrgEdges < 8),
    persistedOrgEdges' = (persistedOrgEdges + 1),
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, hasRetractedResident' = hasRetractedResident, hwExcludeMaskActive' = hwExcludeMaskActive,
    kvCompressionLoss' = kvCompressionLoss, baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr,
    whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action actRejectWhatIfPersist: bool = all {
    (mountedUncompKv == 1),
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, hasRetractedResident' = hasRetractedResident, hwExcludeMaskActive' = hwExcludeMaskActive,
    kvCompressionLoss' = kvCompressionLoss, baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr,
    gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr, whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action actColdRestartAndRecallPersistedEdge: bool = all {
    (persistedOrgEdges > 0),
    (coldReloadEdgeHits < 8),
    mountedUncompKv' = 1,
    hasRetractedResident' = 0,
    hwExcludeMaskActive' = 0,
    coldReloadEdgeHits' = (coldReloadEdgeHits + 1),
    hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, kvCompressionLoss' = kvCompressionLoss, baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted,
    persistedOrgEdges' = persistedOrgEdges, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr, whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action baseStep = any {
    actMountGlobalSwaAligned32,
    actMountHybridGdn,
    actRetractOutsideSwa,
    actRetractInsideSwa,
    actHardwareExcludeRetarget,
    actFailClosedDredReassembly,
    actExecuteUncompressedMconeWave,
    actPersistCalibratedCommittedEdge,
    actRejectWhatIfPersist,
    actColdRestartAndRecallPersistedEdge,
  }

  val invZeroKvCompressionLoss = (kvCompressionLoss == 0)
  val invZeroExcludeLeak = (excludeLeakErr == 0)
  val invZeroGdnOrSwaUnsafeExclude = (gdnOrSwaUnsafeExclErr == 0)
  val invZeroWhatIfPersistPollution = (whatIfPersistErr == 0)
  val invZeroUnalignedCollateralMask = (unalignedCollateralErr == 0)
  val invZeroSerialCausalEchoLeak = (causalEchoLeakErr == 0)

  val invAll = all {
    invZeroKvCompressionLoss,
    invZeroExcludeLeak,
    invZeroGdnOrSwaUnsafeExclude,
    invZeroWhatIfPersistPollution,
    invZeroUnalignedCollateralMask,
    invZeroSerialCausalEchoLeak,
  }
}

module ics_hardware_exclude_mcone_org_enrich_spec {
  import ics_hardware_exclude_mcone_org_enrich_base.*
  export ics_hardware_exclude_mcone_org_enrich_base.*

  action step = baseStep

  run hardwareExcludeMconeAndColdOrgPersistRun =
    init
      .then(actMountGlobalSwaAligned32)
      .expect(and {
    (mountedUncompKv == 1),
    (aligned32Mount == 1),
    (kvCompressionLoss == 0),
    invAll
  })
      .then(actRetractOutsideSwa)
      .expect(and {
    (hasRetractedResident == 1),
    (retractedOutsideSwa == 1),
    invAll
  })
      .then(actHardwareExcludeRetarget)
      .expect(and {
    (hwExcludeMaskActive == 1),
    (baseRePrefillCount == 0),
    invAll
  })
      .then(actExecuteUncompressedMconeWave)
      .expect(and {
    (mconeHolesCompleted == 4),
    (baseRePrefillCount == 0),
    invAll
  })
      .then(actPersistCalibratedCommittedEdge)
      .expect(and {
    (persistedOrgEdges == 1),
    invAll
  })
      .then(actRejectWhatIfPersist)
      .expect(and {
    (persistedOrgEdges == 1),
    (whatIfPersistErr == 0),
    invAll
  })
      .then(actColdRestartAndRecallPersistedEdge)
      .expect(and {
    (coldReloadEdgeHits == 1),
    invAll
  })
      .then(actMountHybridGdn)
      .then(actRetractOutsideSwa)
      .then(actFailClosedDredReassembly)
      .expect(and {
    (hasRetractedResident == 0),
    (baseRePrefillCount == 1),
    invAll
  })
}

module neg1_anchor_overrides_exclude_leak {
  import ics_hardware_exclude_mcone_org_enrich_base.*

  action buggyAnchorOverridesExclude: bool = all {
    (excludeLeakErr == 0),
    hwExcludeMaskActive' = 1,
    excludeLeakErr' = (excludeLeakErr + 1),
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, hasRetractedResident' = hasRetractedResident, kvCompressionLoss' = kvCompressionLoss,
    baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr, whatIfPersistErr' = whatIfPersistErr,
    unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action step = any {
    baseStep,
    buggyAnchorOverridesExclude,
  }
}

module neg2_hybrid_gdn_or_swa_unsafe_exclude {
  import ics_hardware_exclude_mcone_org_enrich_base.*

  action buggyExcludeOnHybridGdnOrSwaTail: bool = all {
    (gdnOrSwaUnsafeExclErr == 0),
    hwExcludeMaskActive' = 1,
    gdnOrSwaUnsafeExclErr' = (gdnOrSwaUnsafeExclErr + 1),
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, hasRetractedResident' = hasRetractedResident, kvCompressionLoss' = kvCompressionLoss,
    baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, whatIfPersistErr' = whatIfPersistErr,
    unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action step = any {
    baseStep,
    buggyExcludeOnHybridGdnOrSwaTail,
  }
}

module neg3_whatif_enrich_persisted {
  import ics_hardware_exclude_mcone_org_enrich_base.*

  action buggyPersistWhatIfToOrg: bool = all {
    (whatIfPersistErr == 0),
    persistedOrgEdges' = (persistedOrgEdges + 1),
    whatIfPersistErr' = (whatIfPersistErr + 1),
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, hasRetractedResident' = hasRetractedResident, hwExcludeMaskActive' = hwExcludeMaskActive,
    kvCompressionLoss' = kvCompressionLoss, baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr,
    unalignedCollateralErr' = unalignedCollateralErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action step = any {
    baseStep,
    buggyPersistWhatIfToOrg,
  }
}

module neg4_unaligned_block_collateral_mask {
  import ics_hardware_exclude_mcone_org_enrich_base.*

  action buggyExcludeUnalignedSharedBlock: bool = all {
    (unalignedCollateralErr == 0),
    hwExcludeMaskActive' = 1,
    unalignedCollateralErr' = (unalignedCollateralErr + 1),
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, hasRetractedResident' = hasRetractedResident, kvCompressionLoss' = kvCompressionLoss,
    baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr,
    whatIfPersistErr' = whatIfPersistErr, causalEchoLeakErr' = causalEchoLeakErr,
  }

  action step = any {
    baseStep,
    buggyExcludeUnalignedSharedBlock,
  }
}

module neg5_serial_causal_echo_leak {
  import ics_hardware_exclude_mcone_org_enrich_base.*

  action buggyExcludeNonIsolatedSerialMiddleSection: bool = all {
    (causalEchoLeakErr == 0),
    hwExcludeMaskActive' = 1,
    causalEchoLeakErr' = (causalEchoLeakErr + 1),
    mountedUncompKv' = mountedUncompKv, hasGdnLayers' = hasGdnLayers, aligned32Mount' = aligned32Mount, retractedOutsideSwa' = retractedOutsideSwa, hasRetractedResident' = hasRetractedResident, kvCompressionLoss' = kvCompressionLoss,
    baseRePrefillCount' = baseRePrefillCount, mconeHolesCompleted' = mconeHolesCompleted, persistedOrgEdges' = persistedOrgEdges, coldReloadEdgeHits' = coldReloadEdgeHits, excludeLeakErr' = excludeLeakErr, gdnOrSwaUnsafeExclErr' = gdnOrSwaUnsafeExclErr,
    whatIfPersistErr' = whatIfPersistErr, unalignedCollateralErr' = unalignedCollateralErr,
  }

  action step = any {
    baseStep,
    buggyExcludeNonIsolatedSerialMiddleSection,
  }
}
