// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Runtime.Config
// Feature:   DynamicConfigModelCatalogSpec
//
// Quint state-machine specification for Kontinuum's unified POO Dynamic
// Configuration interface (`Profiles.Config` + `Runtime.config` + `Server.IdwrMesh`
// model catalog projection) converged onto native `:std/sync/atomic` &
// `:std/sync/mutex-guard`.

module dynamic_config_model_catalog_spec {
  pure val CATALOG_SIZE = 14
  pure val MAX_HISTORY = 8
  pure val INIT_COLD_DTYPE = 3
  pure val INIT_COLD_ARENA = 1
  pure val INIT_COLD_KV = 1

  var activeGen: int
  var activeDefaultId: int
  var activeProfileCnt: int
  var maxActiveModels: int
  var coldDtype: int
  var coldArena: int
  var coldKv: int
  var historyLen: int
  var lockHeld: bool
  var pinnedActors: int
  var shadowBaseGen: int
  var shadowValid: bool
  var gatewaySyncedGen: int
  var gatewayModelCnt: int
  var weightReloads: int
  var tornReads: int
  var brokenActivations: int
  var acceptedReloads: int
  var rejectedReloads: int
  var rollbacks: int

  pure def validProposal(defId: int, cnt: int, cap: int): bool =
    and {
      defId >= 0,
      defId < CATALOG_SIZE,
      cnt >= 1,
      cnt <= cap,
      cap <= CATALOG_SIZE,
    }

  action init = all {
    activeGen' = 1,
    activeDefaultId' = 0,
    activeProfileCnt' = 1,
    maxActiveModels' = 4,
    coldDtype' = INIT_COLD_DTYPE,
    coldArena' = INIT_COLD_ARENA,
    coldKv' = INIT_COLD_KV,
    historyLen' = 1,
    lockHeld' = false,
    pinnedActors' = 0,
    shadowBaseGen' = 0,
    shadowValid' = false,
    gatewaySyncedGen' = 1,
    gatewayModelCnt' = 1,
    weightReloads' = 0,
    tornReads' = 0,
    brokenActivations' = 0,
    acceptedReloads' = 0,
    rejectedReloads' = 0,
    rollbacks' = 0,
  }

  action unchangedCore = all {
    activeGen' = activeGen,
    activeDefaultId' = activeDefaultId,
    activeProfileCnt' = activeProfileCnt,
    maxActiveModels' = maxActiveModels,
    coldDtype' = coldDtype,
    coldArena' = coldArena,
    coldKv' = coldKv,
    historyLen' = historyLen,
    lockHeld' = false,
    pinnedActors' = pinnedActors,
    shadowBaseGen' = shadowBaseGen,
    shadowValid' = shadowValid,
    gatewaySyncedGen' = gatewaySyncedGen,
    gatewayModelCnt' = gatewayModelCnt,
    weightReloads' = weightReloads,
    tornReads' = tornReads,
    brokenActivations' = brokenActivations,
    acceptedReloads' = acceptedReloads,
    rejectedReloads' = rejectedReloads,
    rollbacks' = rollbacks,
  }

  action beginPinnedRead = all {
    pinnedActors < 16,
    pinnedActors' = pinnedActors + 1,
    activeGen' = activeGen,
    activeDefaultId' = activeDefaultId,
    activeProfileCnt' = activeProfileCnt,
    maxActiveModels' = maxActiveModels,
    coldDtype' = coldDtype,
    coldArena' = coldArena,
    coldKv' = coldKv,
    historyLen' = historyLen,
    lockHeld' = lockHeld,
    shadowBaseGen' = shadowBaseGen,
    shadowValid' = shadowValid,
    gatewaySyncedGen' = gatewaySyncedGen,
    gatewayModelCnt' = gatewayModelCnt,
    weightReloads' = weightReloads,
    tornReads' = tornReads,
    brokenActivations' = brokenActivations,
    acceptedReloads' = acceptedReloads,
    rejectedReloads' = rejectedReloads,
    rollbacks' = rollbacks,
  }

  action endPinnedRead = all {
    pinnedActors > 0,
    pinnedActors' = pinnedActors - 1,
    activeGen' = activeGen,
    activeDefaultId' = activeDefaultId,
    activeProfileCnt' = activeProfileCnt,
    maxActiveModels' = maxActiveModels,
    coldDtype' = coldDtype,
    coldArena' = coldArena,
    coldKv' = coldKv,
    historyLen' = historyLen,
    lockHeld' = lockHeld,
    shadowBaseGen' = shadowBaseGen,
    shadowValid' = shadowValid,
    gatewaySyncedGen' = gatewaySyncedGen,
    gatewayModelCnt' = gatewayModelCnt,
    weightReloads' = weightReloads,
    tornReads' = tornReads,
    brokenActivations' = brokenActivations,
    acceptedReloads' = acceptedReloads,
    rejectedReloads' = rejectedReloads,
    rollbacks' = rollbacks,
  }

  action hotReloadModels(newDef: int, newCnt: int, newCap: int, coldMut: bool, retired: bool, fault: bool): bool =
    if (coldMut or retired or fault or not(validProposal(newDef, newCnt, newCap))) all {
      activeGen' = activeGen,
      activeDefaultId' = activeDefaultId,
      activeProfileCnt' = activeProfileCnt,
      maxActiveModels' = maxActiveModels,
      coldDtype' = coldDtype,
      coldArena' = coldArena,
      coldKv' = coldKv,
      historyLen' = historyLen,
      lockHeld' = false,
      pinnedActors' = pinnedActors,
      shadowBaseGen' = shadowBaseGen,
      shadowValid' = shadowValid,
      gatewaySyncedGen' = gatewaySyncedGen,
      gatewayModelCnt' = gatewayModelCnt,
      weightReloads' = weightReloads,
      tornReads' = tornReads,
      brokenActivations' = brokenActivations,
      acceptedReloads' = acceptedReloads,
      rejectedReloads' = rejectedReloads + 1,
      rollbacks' = rollbacks,
    } else all {
      activeGen' = activeGen + 1,
      activeDefaultId' = newDef,
      activeProfileCnt' = newCnt,
      maxActiveModels' = newCap,
      coldDtype' = coldDtype,
      coldArena' = coldArena,
      coldKv' = coldKv,
      historyLen' = if (historyLen < MAX_HISTORY) historyLen + 1 else MAX_HISTORY,
      lockHeld' = false,
      pinnedActors' = pinnedActors,
      shadowBaseGen' = shadowBaseGen,
      shadowValid' = shadowValid,
      gatewaySyncedGen' = gatewaySyncedGen,
      gatewayModelCnt' = gatewayModelCnt,
      weightReloads' = weightReloads,
      tornReads' = tornReads,
      brokenActivations' = brokenActivations,
      acceptedReloads' = acceptedReloads + 1,
      rejectedReloads' = rejectedReloads,
      rollbacks' = rollbacks,
    }

  action stageShadow = all {
    shadowBaseGen' = activeGen,
    shadowValid' = true,
    activeGen' = activeGen,
    activeDefaultId' = activeDefaultId,
    activeProfileCnt' = activeProfileCnt,
    maxActiveModels' = maxActiveModels,
    coldDtype' = coldDtype,
    coldArena' = coldArena,
    coldKv' = coldKv,
    historyLen' = historyLen,
    lockHeld' = lockHeld,
    pinnedActors' = pinnedActors,
    gatewaySyncedGen' = gatewaySyncedGen,
    gatewayModelCnt' = gatewayModelCnt,
    weightReloads' = weightReloads,
    tornReads' = tornReads,
    brokenActivations' = brokenActivations,
    acceptedReloads' = acceptedReloads,
    rejectedReloads' = rejectedReloads,
    rollbacks' = rollbacks,
  }

  action promoteShadow(newDef: int, newCnt: int, newCap: int, coldMut: bool): bool = all {
    shadowValid,
    if (activeGen != shadowBaseGen or coldMut or not(validProposal(newDef, newCnt, newCap))) all {
      activeGen' = activeGen,
      activeDefaultId' = activeDefaultId,
      activeProfileCnt' = activeProfileCnt,
      maxActiveModels' = maxActiveModels,
      coldDtype' = coldDtype,
      coldArena' = coldArena,
      coldKv' = coldKv,
      historyLen' = historyLen,
      lockHeld' = false,
      pinnedActors' = pinnedActors,
      shadowBaseGen' = shadowBaseGen,
      shadowValid' = false,
      gatewaySyncedGen' = gatewaySyncedGen,
      gatewayModelCnt' = gatewayModelCnt,
      weightReloads' = weightReloads,
      tornReads' = tornReads,
      brokenActivations' = brokenActivations,
      acceptedReloads' = acceptedReloads,
      rejectedReloads' = rejectedReloads + 1,
      rollbacks' = rollbacks,
    } else all {
      activeGen' = activeGen + 1,
      activeDefaultId' = newDef,
      activeProfileCnt' = newCnt,
      maxActiveModels' = newCap,
      coldDtype' = coldDtype,
      coldArena' = coldArena,
      coldKv' = coldKv,
      historyLen' = if (historyLen < MAX_HISTORY) historyLen + 1 else MAX_HISTORY,
      lockHeld' = false,
      pinnedActors' = pinnedActors,
      shadowBaseGen' = shadowBaseGen,
      shadowValid' = false,
      gatewaySyncedGen' = gatewaySyncedGen,
      gatewayModelCnt' = gatewayModelCnt,
      weightReloads' = weightReloads,
      tornReads' = tornReads,
      brokenActivations' = brokenActivations,
      acceptedReloads' = acceptedReloads + 1,
      rejectedReloads' = rejectedReloads,
      rollbacks' = rollbacks,
    }
  }

  action rollbackDomain =
    if (historyLen >= 2) all {
      activeGen' = activeGen + 1,
      activeDefaultId' = activeDefaultId,
      activeProfileCnt' = activeProfileCnt,
      maxActiveModels' = maxActiveModels,
      coldDtype' = coldDtype,
      coldArena' = coldArena,
      coldKv' = coldKv,
      historyLen' = if (historyLen < MAX_HISTORY) historyLen + 1 else MAX_HISTORY,
      lockHeld' = false,
      pinnedActors' = pinnedActors,
      shadowBaseGen' = shadowBaseGen,
      shadowValid' = shadowValid,
      gatewaySyncedGen' = gatewaySyncedGen,
      gatewayModelCnt' = gatewayModelCnt,
      weightReloads' = weightReloads,
      tornReads' = tornReads,
      brokenActivations' = brokenActivations,
      acceptedReloads' = acceptedReloads,
      rejectedReloads' = rejectedReloads,
      rollbacks' = rollbacks + 1,
    } else unchangedCore

  action syncGatewayCatalog = all {
    gatewaySyncedGen' = activeGen,
    gatewayModelCnt' = activeProfileCnt,
    activeGen' = activeGen,
    activeDefaultId' = activeDefaultId,
    activeProfileCnt' = activeProfileCnt,
    maxActiveModels' = maxActiveModels,
    coldDtype' = coldDtype,
    coldArena' = coldArena,
    coldKv' = coldKv,
    historyLen' = historyLen,
    lockHeld' = lockHeld,
    pinnedActors' = pinnedActors,
    shadowBaseGen' = shadowBaseGen,
    shadowValid' = shadowValid,
    weightReloads' = weightReloads,
    tornReads' = tornReads,
    brokenActivations' = brokenActivations,
    acceptedReloads' = acceptedReloads,
    rejectedReloads' = rejectedReloads,
    rollbacks' = rollbacks,
  }

  action step = any {
    beginPinnedRead,
    endPinnedRead,
    nondet defId = oneOf(Set(0, 1, 5, 13, 14, 99))
    nondet cnt = oneOf(Set(0, 1, 2, 4, 8))
    nondet cap = oneOf(Set(1, 4, 8, 16))
    nondet coldMut = oneOf(Set(false, true))
    nondet retired = oneOf(Set(false, true))
    nondet fault = oneOf(Set(false, true))
    hotReloadModels(defId, cnt, cap, coldMut, retired, fault),
    stageShadow,
    nondet sDef = oneOf(Set(0, 2, 13, 20))
    nondet sCnt = oneOf(Set(1, 3, 6))
    nondet sCap = oneOf(Set(2, 6, 14))
    nondet sCold = oneOf(Set(false, true))
    promoteShadow(sDef, sCnt, sCap, sCold),
    rollbackDomain,
    syncGatewayCatalog,
  }

  val invColdSlotsImmutable =
    coldDtype == INIT_COLD_DTYPE and coldArena == INIT_COLD_ARENA and coldKv == INIT_COLD_KV

  val invCatalogValid =
    activeGen >= 1 and validProposal(activeDefaultId, activeProfileCnt, maxActiveModels)

  val invZeroHazards =
    weightReloads == 0 and tornReads == 0 and brokenActivations == 0 and not(lockHeld)

  val invBoundedHistory =
    historyLen >= 1 and historyLen <= MAX_HISTORY

  val invGatewayMonotonic =
    gatewaySyncedGen >= 1 and gatewaySyncedGen <= activeGen and gatewayModelCnt >= 1

  val invPinnedNonNegative =
    pinnedActors >= 0

  val invAll =
    invColdSlotsImmutable and invCatalogValid and invZeroHazards and
    invBoundedHistory and invGatewayMonotonic and invPinnedNonNegative

  run coldSlotMutationFailsClosedTest = {
    init
      .then(hotReloadModels(1, 2, 4, true, false, false))
      .expect(activeGen == 1 and rejectedReloads == 1 and weightReloads == 0 and invAll)
  }

  run unknownProfileFailsClosedTest = {
    init
      .then(hotReloadModels(99, 1, 4, false, false, false))
      .expect(activeGen == 1 and rejectedReloads == 1 and brokenActivations == 0 and invAll)
  }

  run retiredSlotTombstoneFailsClosedTest = {
    init
      .then(hotReloadModels(2, 2, 4, false, true, false))
      .expect(activeGen == 1 and rejectedReloads == 1 and invAll)
  }

  run exceptionDuringWriteReleasesLockTest = {
    init
      .then(hotReloadModels(2, 2, 4, false, false, true))
      .expect(not(lockHeld) and activeGen == 1 and rejectedReloads == 1 and invAll)
  }

  run staleShadowCasConflictTest = {
    init
      .then(stageShadow)
      .then(hotReloadModels(3, 2, 4, false, false, false))
      .then(promoteShadow(4, 3, 4, false))
      .expect(activeGen == 2 and activeDefaultId == 3 and rejectedReloads == 1 and invAll)
  }

  run liveReloadSyncRollbackRoundtripTest = {
    init
      .then(beginPinnedRead)
      .then(hotReloadModels(5, 3, 6, false, false, false))
      .then(syncGatewayCatalog)
      .then(endPinnedRead)
      .then(rollbackDomain)
      .then(syncGatewayCatalog)
      .expect(activeGen == 3 and gatewaySyncedGen == 3 and rollbacks == 1 and pinnedActors == 0 and invAll)
  }
}
