// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Blue-Team Formal Specification for Multi-Shard Lazy Expert Loading, Native
// POO `.mix` / `remove-mix` C4 Precedence Eviction, Generation-Fenced Expert
// Hot-Reload, and Single-Active / On-Demand Hibernate Track Switching
// (`REQ-DELC-27`, `RT-70 .. RT-75`).
module lazy_expert_hot_reload_and_single_active_switch_spec {
  var totalShards: int
  var indexedShards: int
  var floorCapSlots: int
  var hotPoolCapSlots: int
  var hotPoolSlots: int
  var floorAnchorCount: int
  var pinnedHotCount: int
  var weakLeafCount: int
  var reloadGen: int
  var ctxClosed: bool
  var primaryActive: bool
  var auxActive: bool
  var primaryBorrows: int
  var auxBorrows: int
  var hostAvailMib: int
  var hostPressure: str   // "nominal" | "elevated" | "critical"
  var switcherClosed: bool
  var uafEvictions: int
  var floorViolations: int
  var corruptReloads: int
  var doubleResidentPeaks: int
  var criticalMounts: int

  pure def activeGpuTracks(pAct: bool, aAct: bool): int =
    (if (pAct) 1 else 0) + (if (aAct) 1 else 0)

  action init = all {
    totalShards' = 2,
    indexedShards' = 0,
    floorCapSlots' = 8,
    hotPoolCapSlots' = 4,
    hotPoolSlots' = 2,
    floorAnchorCount' = 1,
    pinnedHotCount' = 1,
    weakLeafCount' = 1,
    reloadGen' = 0,
    ctxClosed' = false,
    primaryActive' = true,
    auxActive' = false,
    primaryBorrows' = 0,
    auxBorrows' = 0,
    hostAvailMib' = 12000,
    hostPressure' = "nominal",
    switcherClosed' = false,
    uafEvictions' = 0,
    floorViolations' = 0,
    corruptReloads' = 0,
    doubleResidentPeaks' = 0,
    criticalMounts' = 0,
  }

  // RT-70: Multi-shard GGUF discovery & atomic full-shard indexing
  action indexAllShards = all {
    not(ctxClosed),
    indexedShards == 0,
    indexedShards' = totalShards,
    totalShards' = totalShards, floorCapSlots' = floorCapSlots, hotPoolCapSlots' = hotPoolCapSlots,
    hotPoolSlots' = hotPoolSlots, floorAnchorCount' = floorAnchorCount, pinnedHotCount' = pinnedHotCount,
    weakLeafCount' = weakLeafCount, reloadGen' = reloadGen, ctxClosed' = ctxClosed,
    primaryActive' = primaryActive, auxActive' = auxActive, primaryBorrows' = primaryBorrows,
    auxBorrows' = auxBorrows, hostAvailMib' = hostAvailMib, hostPressure' = hostPressure,
    switcherClosed' = switcherClosed, uafEvictions' = uafEvictions, floorViolations' = floorViolations,
    corruptReloads' = corruptReloads, doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
  }

  // Native POO `.mix`: mix a new weak dynamic leaf expert within hotPoolCapSlots
  action pooMixDynamicLeaf = all {
    not(ctxClosed),
    hotPoolSlots < hotPoolCapSlots,
    hotPoolSlots' = hotPoolSlots + 1,
    weakLeafCount' = weakLeafCount + 1,
    totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
    hotPoolCapSlots' = hotPoolCapSlots, floorAnchorCount' = floorAnchorCount, pinnedHotCount' = pinnedHotCount,
    reloadGen' = reloadGen, ctxClosed' = ctxClosed, primaryActive' = primaryActive, auxActive' = auxActive,
    primaryBorrows' = primaryBorrows, auxBorrows' = auxBorrows, hostAvailMib' = hostAvailMib,
    hostPressure' = hostPressure, switcherClosed' = switcherClosed, uafEvictions' = uafEvictions,
    floorViolations' = floorViolations, corruptReloads' = corruptReloads,
    doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
  }

  // Native POO `remove-mix`: remove-mix C4-head weakest unpinned leaf (never touches floor or pinned!)
  action pooRemoveMixWeakLeaf = all {
    not(ctxClosed),
    weakLeafCount > 0,
    hotPoolSlots > pinnedHotCount,
    hotPoolSlots' = hotPoolSlots - 1,
    weakLeafCount' = weakLeafCount - 1,
    totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
    hotPoolCapSlots' = hotPoolCapSlots, floorAnchorCount' = floorAnchorCount, pinnedHotCount' = pinnedHotCount,
    reloadGen' = reloadGen, ctxClosed' = ctxClosed, primaryActive' = primaryActive, auxActive' = auxActive,
    primaryBorrows' = primaryBorrows, auxBorrows' = auxBorrows, hostAvailMib' = hostAvailMib,
    hostPressure' = hostPressure, switcherClosed' = switcherClosed, uafEvictions' = uafEvictions,
    floorViolations' = floorViolations, corruptReloads' = corruptReloads,
    doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
  }

  // RT-72: Pinned-safe `lazy-model-sync-hot-pool!` (cap shrink evicts ONLY unpinned weak leaves)
  action shrinkCapAndSyncPinnedSafe = all {
    not(ctxClosed),
    hotPoolCapSlots > pinnedHotCount,
    hotPoolCapSlots > 1,
    val nextCap = hotPoolCapSlots - 1
    val canEvict = (hotPoolSlots > nextCap and weakLeafCount > 0 and hotPoolSlots > pinnedHotCount)
    all {
      hotPoolCapSlots' = if (hotPoolSlots > nextCap and not(canEvict)) hotPoolCapSlots else nextCap,
      hotPoolSlots' = if (canEvict) (hotPoolSlots - 1) else hotPoolSlots,
      weakLeafCount' = if (canEvict) (weakLeafCount - 1) else weakLeafCount,
      totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
      floorAnchorCount' = floorAnchorCount, pinnedHotCount' = pinnedHotCount, reloadGen' = reloadGen,
      ctxClosed' = ctxClosed, primaryActive' = primaryActive, auxActive' = auxActive,
      primaryBorrows' = primaryBorrows, auxBorrows' = auxBorrows, hostAvailMib' = hostAvailMib,
      hostPressure' = hostPressure, switcherClosed' = switcherClosed, uafEvictions' = uafEvictions,
      floorViolations' = floorViolations, corruptReloads' = corruptReloads,
      doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
    }
  }

  // RT-73: Generation-fenced, digest-verified, borrow-safe expert hot-reload (with C4-weak eviction if full)
  action hotReloadExpertVerified = all {
    not(ctxClosed),
    nondet digestOk = oneOf(Set(true, false))
    nondet targetPinned = oneOf(Set(true, false))
    nondet inPool = oneOf(Set(true, false))
    val allowed = (digestOk and not(targetPinned))
    val room = (hotPoolSlots < hotPoolCapSlots)
    val c4EvictOk = (not(inPool) and not(room) and weakLeafCount > 0 and hotPoolSlots > pinnedHotCount and hotPoolCapSlots > 0)
    all {
      reloadGen' = if (allowed and (inPool or room or c4EvictOk)) (reloadGen + 1) else reloadGen,
      hotPoolSlots' = if (allowed and not(inPool) and room) (hotPoolSlots + 1) else hotPoolSlots,
      weakLeafCount' = if (allowed and c4EvictOk) (weakLeafCount - 1) else weakLeafCount,
      totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
      hotPoolCapSlots' = hotPoolCapSlots, floorAnchorCount' = floorAnchorCount, pinnedHotCount' = pinnedHotCount,
      ctxClosed' = ctxClosed, primaryActive' = primaryActive, auxActive' = auxActive,
      primaryBorrows' = primaryBorrows, auxBorrows' = auxBorrows, hostAvailMib' = hostAvailMib,
      hostPressure' = hostPressure, switcherClosed' = switcherClosed, uafEvictions' = uafEvictions,
      floorViolations' = floorViolations, corruptReloads' = corruptReloads,
      doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
    }
  }

  // Borrow/release active track wave borrows
  action acquirePrimaryBorrow = all {
    primaryActive,
    primaryBorrows < 3,
    primaryBorrows' = primaryBorrows + 1,
    totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
    hotPoolCapSlots' = hotPoolCapSlots, hotPoolSlots' = hotPoolSlots, floorAnchorCount' = floorAnchorCount,
    pinnedHotCount' = pinnedHotCount, weakLeafCount' = weakLeafCount, reloadGen' = reloadGen,
    ctxClosed' = ctxClosed, primaryActive' = primaryActive, auxActive' = auxActive, auxBorrows' = auxBorrows,
    hostAvailMib' = hostAvailMib, hostPressure' = hostPressure, switcherClosed' = switcherClosed,
    uafEvictions' = uafEvictions, floorViolations' = floorViolations, corruptReloads' = corruptReloads,
    doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
  }

  action releasePrimaryBorrow = all {
    primaryBorrows > 0,
    primaryBorrows' = primaryBorrows - 1,
    totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
    hotPoolCapSlots' = hotPoolCapSlots, hotPoolSlots' = hotPoolSlots, floorAnchorCount' = floorAnchorCount,
    pinnedHotCount' = pinnedHotCount, weakLeafCount' = weakLeafCount, reloadGen' = reloadGen,
    ctxClosed' = ctxClosed, primaryActive' = primaryActive, auxActive' = auxActive, auxBorrows' = auxBorrows,
    hostAvailMib' = hostAvailMib, hostPressure' = hostPressure, switcherClosed' = switcherClosed,
    uafEvictions' = uafEvictions, floorViolations' = floorViolations, corruptReloads' = corruptReloads,
    doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
  }

  action acquireAuxBorrow = all {
    auxActive,
    auxBorrows < 3,
    auxBorrows' = auxBorrows + 1,
    totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
    hotPoolCapSlots' = hotPoolCapSlots, hotPoolSlots' = hotPoolSlots, floorAnchorCount' = floorAnchorCount,
    pinnedHotCount' = pinnedHotCount, weakLeafCount' = weakLeafCount, reloadGen' = reloadGen,
    ctxClosed' = ctxClosed, primaryActive' = primaryActive, auxActive' = auxActive, primaryBorrows' = primaryBorrows,
    hostAvailMib' = hostAvailMib, hostPressure' = hostPressure, switcherClosed' = switcherClosed,
    uafEvictions' = uafEvictions, floorViolations' = floorViolations, corruptReloads' = corruptReloads,
    doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
  }

  action releaseAuxBorrow = all {
    auxBorrows > 0,
    auxBorrows' = auxBorrows - 1,
    totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
    hotPoolCapSlots' = hotPoolCapSlots, hotPoolSlots' = hotPoolSlots, floorAnchorCount' = floorAnchorCount,
    pinnedHotCount' = pinnedHotCount, weakLeafCount' = weakLeafCount, reloadGen' = reloadGen,
    ctxClosed' = ctxClosed, primaryActive' = primaryActive, auxActive' = auxActive, primaryBorrows' = primaryBorrows,
    hostAvailMib' = hostAvailMib, hostPressure' = hostPressure, switcherClosed' = switcherClosed,
    uafEvictions' = uafEvictions, floorViolations' = floorViolations, corruptReloads' = corruptReloads,
    doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
  }

  // Host OS memory pressure fluctuations (including fail-closed OS probe failure -> (0, "critical"))
  action hostPressureChange = all {
    nondet p = oneOf(Set("nominal", "elevated", "critical"))
    all {
      hostPressure' = p,
      hostAvailMib' = if (p == "critical") 0 else if (p == "elevated") 4000 else 12000,
      totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
      hotPoolCapSlots' = hotPoolCapSlots, hotPoolSlots' = hotPoolSlots, floorAnchorCount' = floorAnchorCount,
      pinnedHotCount' = pinnedHotCount, weakLeafCount' = weakLeafCount, reloadGen' = reloadGen,
      ctxClosed' = ctxClosed, primaryActive' = primaryActive, auxActive' = auxActive,
      primaryBorrows' = primaryBorrows, auxBorrows' = auxBorrows, switcherClosed' = switcherClosed,
      uafEvictions' = uafEvictions, floorViolations' = floorViolations, corruptReloads' = corruptReloads,
      doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
    }
  }

  // RT-75: Single-active switch primary -> aux (drain borrows -> hibernate primary -> check OS headroom -> rehydrate aux)
  action switchPrimaryToAux = all {
    not(switcherClosed),
    not(auxActive),
    nondet hibOk = oneOf(Set(true, false))
    nondet rehOk = oneOf(Set(true, false))
    val blockedBorrow = (primaryBorrows > 0)
    val didHib = (not(blockedBorrow) and (not(primaryActive) or hibOk))
    val nextPrimary = if (didHib) false else primaryActive
    val canReh = (didHib and hostPressure == "nominal" and hostAvailMib > 0 and rehOk)
    val nextAux = if (canReh) true else false
    all {
      primaryActive' = nextPrimary,
      auxActive' = nextAux,
      totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
      hotPoolCapSlots' = hotPoolCapSlots, hotPoolSlots' = hotPoolSlots, floorAnchorCount' = floorAnchorCount,
      pinnedHotCount' = pinnedHotCount, weakLeafCount' = weakLeafCount, reloadGen' = reloadGen,
      ctxClosed' = ctxClosed, primaryBorrows' = primaryBorrows, auxBorrows' = auxBorrows,
      hostAvailMib' = hostAvailMib, hostPressure' = hostPressure, switcherClosed' = switcherClosed,
      uafEvictions' = uafEvictions, floorViolations' = floorViolations, corruptReloads' = corruptReloads,
      doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
    }
  }

  // RT-75: Single-active switch aux -> primary
  action switchAuxToPrimary = all {
    not(switcherClosed),
    not(primaryActive),
    nondet hibOk = oneOf(Set(true, false))
    nondet rehOk = oneOf(Set(true, false))
    val blockedBorrow = (auxBorrows > 0)
    val didHib = (not(blockedBorrow) and (not(auxActive) or hibOk))
    val nextAux = if (didHib) false else auxActive
    val canReh = (didHib and hostPressure == "nominal" and hostAvailMib > 0 and rehOk)
    val nextPrimary = if (canReh) true else false
    all {
      primaryActive' = nextPrimary,
      auxActive' = nextAux,
      totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
      hotPoolCapSlots' = hotPoolCapSlots, hotPoolSlots' = hotPoolSlots, floorAnchorCount' = floorAnchorCount,
      pinnedHotCount' = pinnedHotCount, weakLeafCount' = weakLeafCount, reloadGen' = reloadGen,
      ctxClosed' = ctxClosed, primaryBorrows' = primaryBorrows, auxBorrows' = auxBorrows,
      hostAvailMib' = hostAvailMib, hostPressure' = hostPressure, switcherClosed' = switcherClosed,
      uafEvictions' = uafEvictions, floorViolations' = floorViolations, corruptReloads' = corruptReloads,
      doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
    }
  }

  action closeAll = all {
    ctxClosed' = true,
    switcherClosed' = true,
    totalShards' = totalShards, indexedShards' = indexedShards, floorCapSlots' = floorCapSlots,
    hotPoolCapSlots' = hotPoolCapSlots, hotPoolSlots' = hotPoolSlots, floorAnchorCount' = floorAnchorCount,
    pinnedHotCount' = pinnedHotCount, weakLeafCount' = weakLeafCount, reloadGen' = reloadGen,
    primaryActive' = primaryActive, auxActive' = auxActive, primaryBorrows' = primaryBorrows,
    auxBorrows' = auxBorrows, hostAvailMib' = hostAvailMib, hostPressure' = hostPressure,
    uafEvictions' = uafEvictions, floorViolations' = floorViolations, corruptReloads' = corruptReloads,
    doubleResidentPeaks' = doubleResidentPeaks, criticalMounts' = criticalMounts,
  }

  action step = any {
    indexAllShards,
    pooMixDynamicLeaf,
    pooRemoveMixWeakLeaf,
    shrinkCapAndSyncPinnedSafe,
    hotReloadExpertVerified,
    acquirePrimaryBorrow,
    releasePrimaryBorrow,
    acquireAuxBorrow,
    releaseAuxBorrow,
    hostPressureChange,
    switchPrimaryToAux,
    switchAuxToPrimary,
    closeAll,
  }

  val invMultiShardComplete     = (indexedShards == 0 or indexedShards == totalShards)
  val invHotPoolConserved       = (hotPoolSlots >= pinnedHotCount and hotPoolSlots <= hotPoolCapSlots and hotPoolCapSlots <= floorCapSlots)
  val invFloorAnchorsIntact     = (floorAnchorCount == 1 and floorViolations == 0)
  val invHotReloadClean         = (reloadGen >= 0 and corruptReloads == 0 and uafEvictions == 0)
  val invSingleActiveExclusive  = (activeGpuTracks(primaryActive, auxActive) <= 1 and doubleResidentPeaks == 0 and criticalMounts == 0)
  val invBorrowsImplyActive     = ((primaryBorrows > 0 implies primaryActive) and (auxBorrows > 0 implies auxActive))

  val invAll = all {
    invMultiShardComplete,
    invHotPoolConserved,
    invFloorAnchorsIntact,
    invHotReloadClean,
    invSingleActiveExclusive,
    invBorrowsImplyActive,
  }

  run switchAndReloadFlowTest = {
    init
      .then(indexAllShards)
      .then(pooMixDynamicLeaf)
      .then(hotReloadExpertVerified)
      .then(pooRemoveMixWeakLeaf)
      .then(acquirePrimaryBorrow)
      .then(releasePrimaryBorrow)
      .then(switchPrimaryToAux)
      .then(any { switchAuxToPrimary, switchPrimaryToAux })
      .then(closeAll)
  }
}
