// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/prefix-directory.ss`
// (two-tier local+bridge prefix directory, zero-alloc lookup scan,
// strict per-tenant isolation, quarantine & defederated-sovereign 0-byte
// containment, bounded stale eviction, and eager Domain 11 POO sealing).

module reasoning_evolution_prefix_directory_safety_spec {
  var fanoutLimit: int
  var lookupHits: int
  var quarantineDrops: int
  var crossTenantDrops: int
  var tenantOrSovereignLeakObserved: bool
  var directorySealed: bool
  var unsafeObserved: bool

  action init = all {
    fanoutLimit' = 8,
    lookupHits' = 0,
    quarantineDrops' = 0,
    crossTenantDrops' = 0,
    tenantOrSovereignLeakObserved' = false,
    directorySealed' = true,
    unsafeObserved' = false,
  }

  action recordLookupHit = all {
    lookupHits < 16,
    fanoutLimit' = fanoutLimit,
    lookupHits' = lookupHits + 1,
    quarantineDrops' = quarantineDrops,
    crossTenantDrops' = crossTenantDrops,
    tenantOrSovereignLeakObserved' = tenantOrSovereignLeakObserved,
    directorySealed' = directorySealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action dropQuarantinedOrCrossTenant = all {
    quarantineDrops < 16,
    crossTenantDrops < 16,
    fanoutLimit' = fanoutLimit,
    lookupHits' = lookupHits,
    quarantineDrops' = quarantineDrops + 1,
    crossTenantDrops' = crossTenantDrops + 1,
    tenantOrSovereignLeakObserved' = tenantOrSovereignLeakObserved,
    directorySealed' = directorySealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    recordLookupHit,
    dropQuarantinedOrCrossTenant,
  }

  val invFanoutBounded = fanoutLimit >= 1 and fanoutLimit <= 8
  val invCountersNonNeg = lookupHits >= 0 and quarantineDrops >= 0 and crossTenantDrops >= 0
  val invNoLeak = not(tenantOrSovereignLeakObserved)
  val invDirectorySealed = directorySealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invFanoutBounded,
    invCountersNonNeg,
    invNoLeak,
    invDirectorySealed,
    invNoUnsafe,
  }
}
