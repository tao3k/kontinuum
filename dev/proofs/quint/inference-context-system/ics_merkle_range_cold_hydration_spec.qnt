// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsMerkleRangeColdHydrationSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_merkle_range_cold_hydration_base {
  var archiveColdBytes: int
  var rangeBytesRead: int
  var fullColdReads: int
  var anchorEpoch: int
  var activeHeadEpoch: int
  var activeTenantId: int
  var hotCacheTenantId: int
  var hotCacheHits: int
  var openDeviceHandles: int
  var verifiedSlices: int
  var eagerOrgReparses: int
  var deferredOrgParityOk: int
  var merkleTamperErr: int
  var offsetSpliceErr: int
  var fullColdReadErr: int
  var staleAnchorErr: int
  var zombieRangeReadErr: int
  var crossTenantBleedErr: int
  var handleLeakErr: int

  action init = all {
    archiveColdBytes' = 25719361,
    rangeBytesRead' = 0,
    fullColdReads' = 0,
    anchorEpoch' = 1,
    activeHeadEpoch' = 1,
    activeTenantId' = 1,
    hotCacheTenantId' = 1,
    hotCacheHits' = 0,
    openDeviceHandles' = 0,
    verifiedSlices' = 0,
    eagerOrgReparses' = 0,
    deferredOrgParityOk' = 1,
    merkleTamperErr' = 0,
    offsetSpliceErr' = 0,
    fullColdReadErr' = 0,
    staleAnchorErr' = 0,
    zombieRangeReadErr' = 0,
    crossTenantBleedErr' = 0,
    handleLeakErr' = 0,
  }

  action sealMerkleAnchor: bool = all {
    (openDeviceHandles == 0),
    anchorEpoch' = activeHeadEpoch,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId, hotCacheTenantId' = hotCacheTenantId,
    hotCacheHits' = hotCacheHits, openDeviceHandles' = openDeviceHandles, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk, merkleTamperErr' = merkleTamperErr,
    offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action hydrateColdRangeDirect: bool = all {
    (anchorEpoch == activeHeadEpoch),
    (openDeviceHandles == 0),
    (fullColdReads == 0),
    (verifiedSlices < 64),
    rangeBytesRead' = (rangeBytesRead + 8976),
    verifiedSlices' = (verifiedSlices + 4),
    openDeviceHandles' = 0,
    archiveColdBytes' = archiveColdBytes, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId, hotCacheTenantId' = hotCacheTenantId,
    hotCacheHits' = hotCacheHits, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk, merkleTamperErr' = merkleTamperErr, offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr,
    staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action hydrateWarmHotCacheRangeDirect: bool = all {
    (anchorEpoch == activeHeadEpoch),
    (hotCacheTenantId == activeTenantId),
    (openDeviceHandles == 0),
    (hotCacheHits < 32),
    rangeBytesRead' = (rangeBytesRead + 8976),
    hotCacheHits' = (hotCacheHits + 1),
    verifiedSlices' = (verifiedSlices + 4),
    openDeviceHandles' = 0,
    archiveColdBytes' = archiveColdBytes, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId, hotCacheTenantId' = hotCacheTenantId,
    eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk, merkleTamperErr' = merkleTamperErr, offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr,
    zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action demandMaterializeOrgSsot: bool = all {
    (verifiedSlices >= 1),
    (deferredOrgParityOk == 1),
    deferredOrgParityOk' = 1,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId,
    hotCacheTenantId' = hotCacheTenantId, hotCacheHits' = hotCacheHits, openDeviceHandles' = openDeviceHandles, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, merkleTamperErr' = merkleTamperErr,
    offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action appendDeltaAndReseal: bool = all {
    (openDeviceHandles == 0),
    (activeHeadEpoch < 16),
    activeHeadEpoch' = (activeHeadEpoch + 1),
    anchorEpoch' = (activeHeadEpoch + 1),
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, activeTenantId' = activeTenantId, hotCacheTenantId' = hotCacheTenantId, hotCacheHits' = hotCacheHits,
    openDeviceHandles' = openDeviceHandles, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk, merkleTamperErr' = merkleTamperErr, offsetSpliceErr' = offsetSpliceErr,
    fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action rejectTamperedSliceCleanly: bool = all {
    (openDeviceHandles == 0),
    openDeviceHandles' = 0,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId,
    hotCacheTenantId' = hotCacheTenantId, hotCacheHits' = hotCacheHits, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk, merkleTamperErr' = merkleTamperErr,
    offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action baseStep = any {
    sealMerkleAnchor,
    hydrateColdRangeDirect,
    hydrateWarmHotCacheRangeDirect,
    demandMaterializeOrgSsot,
    appendDeltaAndReseal,
    rejectTamperedSliceCleanly,
  }

  val merkleRangeDirectAndHandleInv = and {
    (fullColdReads == 0),
    (eagerOrgReparses == 0),
    (openDeviceHandles == 0),
    (deferredOrgParityOk == 1),
    (hotCacheTenantId == activeTenantId)
  }
  val zeroMerkleRangeHydrationFaultsInv = and {
    (merkleTamperErr == 0),
    (offsetSpliceErr == 0),
    (fullColdReadErr == 0),
    (staleAnchorErr == 0),
    (zombieRangeReadErr == 0),
    (crossTenantBleedErr == 0),
    (handleLeakErr == 0)
  }

  val invAll = all {
    merkleRangeDirectAndHandleInv,
    zeroMerkleRangeHydrationFaultsInv,
  }
}

module ics_merkle_range_cold_hydration_spec {
  import ics_merkle_range_cold_hydration_base.*
  export ics_merkle_range_cold_hydration_base.*

  action step = baseStep

  run happyPathMerkleRangeDirectAndDeferredOrgRun =
    init
      .then(sealMerkleAnchor)
      .then(hydrateColdRangeDirect)
      .then(hydrateWarmHotCacheRangeDirect)
      .then(demandMaterializeOrgSsot)
      .then(appendDeltaAndReseal)
      .then(hydrateColdRangeDirect)
      .then(rejectTamperedSliceCleanly)
      .expect(and {
    (fullColdReads == 0),
    (eagerOrgReparses == 0),
    (openDeviceHandles == 0),
    (deferredOrgParityOk == 1),
    (hotCacheTenantId == activeTenantId),
    (merkleTamperErr == 0),
    (offsetSpliceErr == 0),
    (fullColdReadErr == 0),
    (staleAnchorErr == 0),
    (zombieRangeReadErr == 0),
    (crossTenantBleedErr == 0),
    (handleLeakErr == 0)
  })
}

module neg1_tampered_cold_slice_without_merkle_reject {
  import ics_merkle_range_cold_hydration_base.*

  action bugAdmitTamperedColdSliceBypassingMerkleRoot: bool = all {
    (merkleTamperErr == 0),
    merkleTamperErr' = 1,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId,
    hotCacheTenantId' = hotCacheTenantId, hotCacheHits' = hotCacheHits, openDeviceHandles' = openDeviceHandles, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk,
    offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action step = any {
    baseStep,
    bugAdmitTamperedColdSliceBypassingMerkleRoot,
  }
}

module neg2_offset_splice_without_index_binding {
  import ics_merkle_range_cold_hydration_base.*

  action bugAcceptSplicedColdOffsetFromForeignVertex: bool = all {
    (offsetSpliceErr == 0),
    offsetSpliceErr' = 1,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId,
    hotCacheTenantId' = hotCacheTenantId, hotCacheHits' = hotCacheHits, openDeviceHandles' = openDeviceHandles, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk,
    merkleTamperErr' = merkleTamperErr, fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action step = any {
    baseStep,
    bugAcceptSplicedColdOffsetFromForeignVertex,
  }
}

module neg3_full_cold_file_read_on_merkle_path {
  import ics_merkle_range_cold_hydration_base.*

  action bugReadEntire25MbColdFileDuringMerkleHydrate: bool = all {
    (fullColdReadErr == 0),
    fullColdReadErr' = 1,
    fullColdReads' = 1,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId, hotCacheTenantId' = hotCacheTenantId,
    hotCacheHits' = hotCacheHits, openDeviceHandles' = openDeviceHandles, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk, merkleTamperErr' = merkleTamperErr,
    offsetSpliceErr' = offsetSpliceErr, staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action step = any {
    baseStep,
    bugReadEntire25MbColdFileDuringMerkleHydrate,
  }
}

module neg4_stale_merkle_anchor_across_delta_epoch {
  import ics_merkle_range_cold_hydration_base.*

  action bugHydrateWithStaleMerkleAnchorAfterDeltaCommit: bool = all {
    (staleAnchorErr == 0),
    staleAnchorErr' = 1,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId,
    hotCacheTenantId' = hotCacheTenantId, hotCacheHits' = hotCacheHits, openDeviceHandles' = openDeviceHandles, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk,
    merkleTamperErr' = merkleTamperErr, offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action step = any {
    baseStep,
    bugHydrateWithStaleMerkleAnchorAfterDeltaCommit,
  }
}

module neg5_defeated_zombie_range_read_or_admitted {
  import ics_merkle_range_cold_hydration_base.*

  action bugRangeReadDefeatedZombieIntoDirectCut: bool = all {
    (zombieRangeReadErr == 0),
    zombieRangeReadErr' = 1,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId,
    hotCacheTenantId' = hotCacheTenantId, hotCacheHits' = hotCacheHits, openDeviceHandles' = openDeviceHandles, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk,
    merkleTamperErr' = merkleTamperErr, offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr, crossTenantBleedErr' = crossTenantBleedErr, handleLeakErr' = handleLeakErr,
  }

  action step = any {
    baseStep,
    bugRangeReadDefeatedZombieIntoDirectCut,
  }
}

module neg6_cross_tenant_hot_cache_or_anchor_bleed {
  import ics_merkle_range_cold_hydration_base.*

  action bugServeForeignTenantHotProjectionCache: bool = all {
    (crossTenantBleedErr == 0),
    crossTenantBleedErr' = 1,
    hotCacheTenantId' = 2,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId,
    hotCacheHits' = hotCacheHits, openDeviceHandles' = openDeviceHandles, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk, merkleTamperErr' = merkleTamperErr,
    offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, handleLeakErr' = handleLeakErr,
  }

  action step = any {
    baseStep,
    bugServeForeignTenantHotProjectionCache,
  }
}

module neg7_block_device_handle_leak_on_merkle_reject {
  import ics_merkle_range_cold_hydration_base.*

  action bugLeakBlockDeviceHandleWhenMerkleRejects: bool = all {
    (handleLeakErr == 0),
    handleLeakErr' = 1,
    openDeviceHandles' = 1,
    archiveColdBytes' = archiveColdBytes, rangeBytesRead' = rangeBytesRead, fullColdReads' = fullColdReads, anchorEpoch' = anchorEpoch, activeHeadEpoch' = activeHeadEpoch, activeTenantId' = activeTenantId,
    hotCacheTenantId' = hotCacheTenantId, hotCacheHits' = hotCacheHits, verifiedSlices' = verifiedSlices, eagerOrgReparses' = eagerOrgReparses, deferredOrgParityOk' = deferredOrgParityOk, merkleTamperErr' = merkleTamperErr,
    offsetSpliceErr' = offsetSpliceErr, fullColdReadErr' = fullColdReadErr, staleAnchorErr' = staleAnchorErr, zombieRangeReadErr' = zombieRangeReadErr, crossTenantBleedErr' = crossTenantBleedErr,
  }

  action step = any {
    baseStep,
    bugLeakBlockDeviceHandleWhenMerkleRejects,
  }
}
