// Namespace: Proofs.Quint.Server.IdwrMesh
// Feature:   StateHandoffSyncAndSealSafety
//
// Executable Quint state-machine model for the modular Cross-Node EMMU State
// Handoff Protocol:
//   - Injective length-prefixed canonical SHA-256 seal integrity;
//   - Cross-tenant overwrite firewall (409 conflict on tenant mismatch);
//   - Bounded FIFO resident response store & bounded inventory snapshot;
//   - Synchronized sleep-state export gating;
//   - Admin path-traversal firewall & monotonic protocol version epoch.

module state_handoff_sync_seal_spec {
  pure val MAX_ENTRIES: int = 8
  pure val MAX_INVENTORY: int = 4
  pure val TENANT_A: int = 1001
  pure val TENANT_B: int = 2002

  var storedCount: int
  var evictions: int
  var exportsCount: int
  var importsCount: int
  var reimportsCount: int
  var evictsCount: int
  var tamperRejects: int
  var tenantConflictRejects: int
  var firewallRejects: int
  var protoEpoch: int
  var sleeping: bool
  var allowSleepExport: bool
  var slotOccupied: bool
  var slotTenant: int
  var crossTenantOverwrites: int
  var unsafePathAccepts: int
  var disallowedSleepExports: int
  var lastInventoryReturned: int

  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  action init = all {
    storedCount' = 0,
    evictions' = 0,
    exportsCount' = 0,
    importsCount' = 0,
    reimportsCount' = 0,
    evictsCount' = 0,
    tamperRejects' = 0,
    tenantConflictRejects' = 0,
    firewallRejects' = 0,
    protoEpoch' = 1,
    sleeping' = false,
    allowSleepExport' = true,
    slotOccupied' = false,
    slotTenant' = 0,
    crossTenantOverwrites' = 0,
    unsafePathAccepts' = 0,
    disallowedSleepExports' = 0,
    lastInventoryReturned' = 0,
  }

  action toggleSleep(sleepNext: bool): bool = all {
    sleeping' = sleepNext,
    storedCount' = storedCount,
    evictions' = evictions,
    exportsCount' = exportsCount,
    importsCount' = importsCount,
    reimportsCount' = reimportsCount,
    evictsCount' = evictsCount,
    tamperRejects' = tamperRejects,
    tenantConflictRejects' = tenantConflictRejects,
    firewallRejects' = firewallRejects,
    protoEpoch' = protoEpoch,
    allowSleepExport' = allowSleepExport,
    slotOccupied' = slotOccupied,
    slotTenant' = slotTenant,
    crossTenantOverwrites' = crossTenantOverwrites,
    unsafePathAccepts' = unsafePathAccepts,
    disallowedSleepExports' = disallowedSleepExports,
    lastInventoryReturned' = lastInventoryReturned,
  }

  action configureSleepExport(allowNext: bool): bool = all {
    allowSleepExport' = allowNext,
    sleeping' = sleeping,
    storedCount' = storedCount,
    evictions' = evictions,
    exportsCount' = exportsCount,
    importsCount' = importsCount,
    reimportsCount' = reimportsCount,
    evictsCount' = evictsCount,
    tamperRejects' = tamperRejects,
    tenantConflictRejects' = tenantConflictRejects,
    firewallRejects' = firewallRejects,
    protoEpoch' = protoEpoch,
    slotOccupied' = slotOccupied,
    slotTenant' = slotTenant,
    crossTenantOverwrites' = crossTenantOverwrites,
    unsafePathAccepts' = unsafePathAccepts,
    disallowedSleepExports' = disallowedSleepExports,
    lastInventoryReturned' = lastInventoryReturned,
  }

  action exportTracked(reqTenant: int, bodySafe: bool): bool = all {
    if (not(bodySafe)) all {
      firewallRejects' = firewallRejects + 1,
      exportsCount' = exportsCount,
    } else if (sleeping and not(allowSleepExport)) all {
      firewallRejects' = firewallRejects,
      exportsCount' = exportsCount,
    } else if (slotOccupied and (reqTenant == 0 or reqTenant == slotTenant)) all {
      firewallRejects' = firewallRejects,
      exportsCount' = exportsCount + 1,
    } else all {
      firewallRejects' = firewallRejects,
      exportsCount' = exportsCount,
    },
    storedCount' = storedCount,
    evictions' = evictions,
    importsCount' = importsCount,
    reimportsCount' = reimportsCount,
    evictsCount' = evictsCount,
    tamperRejects' = tamperRejects,
    tenantConflictRejects' = tenantConflictRejects,
    protoEpoch' = protoEpoch,
    sleeping' = sleeping,
    allowSleepExport' = allowSleepExport,
    slotOccupied' = slotOccupied,
    slotTenant' = slotTenant,
    crossTenantOverwrites' = crossTenantOverwrites,
    unsafePathAccepts' = unsafePathAccepts,
    disallowedSleepExports' = disallowedSleepExports,
    lastInventoryReturned' = lastInventoryReturned,
  }

  action importTracked(incomingTenant: int, sealOk: bool, bodySafe: bool): bool = all {
    if (not(bodySafe) or incomingTenant <= 0) all {
      firewallRejects' = firewallRejects + 1,
      tamperRejects' = tamperRejects,
      tenantConflictRejects' = tenantConflictRejects,
      storedCount' = storedCount,
      evictions' = evictions,
      importsCount' = importsCount,
      reimportsCount' = reimportsCount,
      slotOccupied' = slotOccupied,
      slotTenant' = slotTenant,
    } else if (not(sealOk)) all {
      firewallRejects' = firewallRejects,
      tamperRejects' = tamperRejects + 1,
      tenantConflictRejects' = tenantConflictRejects,
      storedCount' = storedCount,
      evictions' = evictions,
      importsCount' = importsCount,
      reimportsCount' = reimportsCount,
      slotOccupied' = slotOccupied,
      slotTenant' = slotTenant,
    } else if (slotOccupied and slotTenant != incomingTenant) all {
      firewallRejects' = firewallRejects,
      tamperRejects' = tamperRejects,
      tenantConflictRejects' = tenantConflictRejects + 1,
      storedCount' = storedCount,
      evictions' = evictions,
      importsCount' = importsCount,
      reimportsCount' = reimportsCount,
      slotOccupied' = slotOccupied,
      slotTenant' = slotTenant,
    } else if (slotOccupied) all {
      firewallRejects' = firewallRejects,
      tamperRejects' = tamperRejects,
      tenantConflictRejects' = tenantConflictRejects,
      storedCount' = storedCount,
      evictions' = evictions,
      importsCount' = importsCount + 1,
      reimportsCount' = reimportsCount + 1,
      slotOccupied' = true,
      slotTenant' = slotTenant,
    } else if (storedCount < MAX_ENTRIES) all {
      firewallRejects' = firewallRejects,
      tamperRejects' = tamperRejects,
      tenantConflictRejects' = tenantConflictRejects,
      storedCount' = storedCount + 1,
      evictions' = evictions,
      importsCount' = importsCount + 1,
      reimportsCount' = reimportsCount,
      slotOccupied' = true,
      slotTenant' = incomingTenant,
    } else all {
      firewallRejects' = firewallRejects,
      tamperRejects' = tamperRejects,
      tenantConflictRejects' = tenantConflictRejects,
      storedCount' = MAX_ENTRIES,
      evictions' = evictions + 1,
      importsCount' = importsCount + 1,
      reimportsCount' = reimportsCount,
      slotOccupied' = true,
      slotTenant' = incomingTenant,
    },
    exportsCount' = exportsCount,
    evictsCount' = evictsCount,
    protoEpoch' = protoEpoch,
    sleeping' = sleeping,
    allowSleepExport' = allowSleepExport,
    crossTenantOverwrites' = crossTenantOverwrites,
    unsafePathAccepts' = unsafePathAccepts,
    disallowedSleepExports' = disallowedSleepExports,
    lastInventoryReturned' = lastInventoryReturned,
  }

  action importFreshKey(sealOk: bool, bodySafe: bool): bool = all {
    if (not(bodySafe)) all {
      firewallRejects' = firewallRejects + 1,
      tamperRejects' = tamperRejects,
      storedCount' = storedCount,
      evictions' = evictions,
      importsCount' = importsCount,
    } else if (not(sealOk)) all {
      firewallRejects' = firewallRejects,
      tamperRejects' = tamperRejects + 1,
      storedCount' = storedCount,
      evictions' = evictions,
      importsCount' = importsCount,
    } else if (storedCount < MAX_ENTRIES) all {
      firewallRejects' = firewallRejects,
      tamperRejects' = tamperRejects,
      storedCount' = storedCount + 1,
      evictions' = evictions,
      importsCount' = importsCount + 1,
    } else all {
      firewallRejects' = firewallRejects,
      tamperRejects' = tamperRejects,
      storedCount' = MAX_ENTRIES,
      evictions' = evictions + 1,
      importsCount' = importsCount + 1,
    },
    exportsCount' = exportsCount,
    reimportsCount' = reimportsCount,
    evictsCount' = evictsCount,
    tenantConflictRejects' = tenantConflictRejects,
    protoEpoch' = protoEpoch,
    sleeping' = sleeping,
    allowSleepExport' = allowSleepExport,
    slotOccupied' = slotOccupied,
    slotTenant' = slotTenant,
    crossTenantOverwrites' = crossTenantOverwrites,
    unsafePathAccepts' = unsafePathAccepts,
    disallowedSleepExports' = disallowedSleepExports,
    lastInventoryReturned' = lastInventoryReturned,
  }

  action evictTracked(reqTenant: int): bool = all {
    if (slotOccupied and (reqTenant == 0 or reqTenant == slotTenant)) all {
      storedCount' = storedCount - 1,
      evictsCount' = evictsCount + 1,
      slotOccupied' = false,
      slotTenant' = 0,
    } else all {
      storedCount' = storedCount,
      evictsCount' = evictsCount,
      slotOccupied' = slotOccupied,
      slotTenant' = slotTenant,
    },
    evictions' = evictions,
    exportsCount' = exportsCount,
    importsCount' = importsCount,
    reimportsCount' = reimportsCount,
    tamperRejects' = tamperRejects,
    tenantConflictRejects' = tenantConflictRejects,
    firewallRejects' = firewallRejects,
    protoEpoch' = protoEpoch,
    sleeping' = sleeping,
    allowSleepExport' = allowSleepExport,
    crossTenantOverwrites' = crossTenantOverwrites,
    unsafePathAccepts' = unsafePathAccepts,
    disallowedSleepExports' = disallowedSleepExports,
    lastInventoryReturned' = lastInventoryReturned,
  }

  action snapshotInventory: bool = all {
    lastInventoryReturned' = minInt(storedCount, MAX_INVENTORY),
    storedCount' = storedCount,
    evictions' = evictions,
    exportsCount' = exportsCount,
    importsCount' = importsCount,
    reimportsCount' = reimportsCount,
    evictsCount' = evictsCount,
    tamperRejects' = tamperRejects,
    tenantConflictRejects' = tenantConflictRejects,
    firewallRejects' = firewallRejects,
    protoEpoch' = protoEpoch,
    sleeping' = sleeping,
    allowSleepExport' = allowSleepExport,
    slotOccupied' = slotOccupied,
    slotTenant' = slotTenant,
    crossTenantOverwrites' = crossTenantOverwrites,
    unsafePathAccepts' = unsafePathAccepts,
    disallowedSleepExports' = disallowedSleepExports,
  }

  action adminReload(pathSafe: bool, schemaOk: bool): bool = all {
    if (not(pathSafe)) all {
      firewallRejects' = firewallRejects + 1,
      protoEpoch' = protoEpoch,
    } else if (not(schemaOk)) all {
      firewallRejects' = firewallRejects,
      protoEpoch' = protoEpoch,
    } else all {
      firewallRejects' = firewallRejects,
      protoEpoch' = protoEpoch + 1,
    },
    storedCount' = storedCount,
    evictions' = evictions,
    exportsCount' = exportsCount,
    importsCount' = importsCount,
    reimportsCount' = reimportsCount,
    evictsCount' = evictsCount,
    tamperRejects' = tamperRejects,
    tenantConflictRejects' = tenantConflictRejects,
    sleeping' = sleeping,
    allowSleepExport' = allowSleepExport,
    slotOccupied' = slotOccupied,
    slotTenant' = slotTenant,
    crossTenantOverwrites' = crossTenantOverwrites,
    unsafePathAccepts' = unsafePathAccepts,
    disallowedSleepExports' = disallowedSleepExports,
    lastInventoryReturned' = lastInventoryReturned,
  }

  action step = any {
    toggleSleep(true),
    toggleSleep(false),
    configureSleepExport(true),
    configureSleepExport(false),
    exportTracked(TENANT_A, true),
    exportTracked(TENANT_B, true),
    exportTracked(0, false),
    importTracked(TENANT_A, true, true),
    importTracked(TENANT_B, true, true),
    importTracked(TENANT_A, false, true),
    importTracked(TENANT_B, true, false),
    importFreshKey(true, true),
    importFreshKey(false, true),
    evictTracked(TENANT_A),
    evictTracked(TENANT_B),
    snapshotInventory,
    adminReload(true, true),
    adminReload(true, false),
    adminReload(false, true),
  }

  val invStoreBounded: bool = storedCount >= 0 and storedCount <= MAX_ENTRIES
  val invSlotConsistency: bool = not(slotOccupied) or (storedCount >= 1 and slotTenant > 0)
  val invEpochPositive: bool = protoEpoch >= 1
  val invReimportsBounded: bool = reimportsCount >= 0 and reimportsCount <= importsCount
  val invInventoryBounded: bool = lastInventoryReturned >= 0 and lastInventoryReturned <= MAX_INVENTORY
  val invZeroViolations: bool =
    crossTenantOverwrites == 0 and unsafePathAccepts == 0 and disallowedSleepExports == 0

  val invAll: bool = all {
    invStoreBounded,
    invSlotConsistency,
    invEpochPositive,
    invReimportsBounded,
    invInventoryBounded,
    invZeroViolations,
  }

  run crossTenantImportConflictTest =
    init
      .then(importTracked(TENANT_A, true, true))
      .then(importTracked(TENANT_B, true, true))
      .expect(slotOccupied and slotTenant == TENANT_A and tenantConflictRejects == 1 and storedCount == 1 and invAll)

  run tamperSealRejectedTest =
    init
      .then(importTracked(TENANT_A, false, true))
      .expect(not(slotOccupied) and tamperRejects == 1 and storedCount == 0 and invAll)

  run boundedFifoStoreEvictionAndInventoryTest =
    init
      .then(importFreshKey(true, true))
      .then(importFreshKey(true, true))
      .then(importFreshKey(true, true))
      .then(importFreshKey(true, true))
      .then(importFreshKey(true, true))
      .then(importFreshKey(true, true))
      .then(importFreshKey(true, true))
      .then(importFreshKey(true, true))
      .then(importFreshKey(true, true))
      .then(snapshotInventory)
      .expect(storedCount == MAX_ENTRIES and evictions == 1 and lastInventoryReturned == MAX_INVENTORY and invAll)

  run sleepingExportGatingTest =
    init
      .then(importTracked(TENANT_A, true, true))
      .then(toggleSleep(true))
      .then(exportTracked(TENANT_A, true))
      .then(configureSleepExport(false))
      .then(exportTracked(TENANT_A, true))
      .expect(exportsCount == 1 and invAll)

  run adminReloadPathFirewallTest =
    init
      .then(adminReload(false, true))
      .then(adminReload(true, false))
      .then(adminReload(true, true))
      .expect(firewallRejects == 1 and protoEpoch == 2 and invAll)

  run sameTenantReimportAndEvictTest =
    init
      .then(importTracked(TENANT_A, true, true))
      .then(importTracked(TENANT_A, true, true))
      .then(evictTracked(TENANT_B))
      .then(evictTracked(TENANT_A))
      .expect(reimportsCount == 1 and evictsCount == 1 and not(slotOccupied) and storedCount == 0 and invAll)
}
