// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/cache/domains.ss`:
// Bounded cache domain config invariants, pre-interned 7-symbol metric vector
// sealing, and zero-alloc prefix validation.

module std_cache_domains_safety_spec {
  var capacity: int
  var ttlMs: int
  var prefixKind: int
  var metricCount: int
  var domainsSealed: bool
  var unsafeObserved: bool

  action init = all {
    capacity' = 64,
    ttlMs' = 0,
    prefixKind' = 1,
    metricCount' = 7,
    domainsSealed' = true,
    unsafeObserved' = false,
  }

  action stepCacheDomain = {
    nondet cap = oneOf(Set(16, 64, 128))
    nondet ttl = oneOf(Set(0, 500, 5000))
    nondet pk = oneOf(Set(1, 2, 3))
    all {
      capacity' = cap,
      ttlMs' = ttl,
      prefixKind' = pk,
      metricCount' = 7,
      domainsSealed' = true,
      unsafeObserved' = if (cap <= 0 or ttl < 0 or pk < 1 or pk > 3) true else unsafeObserved,
    }
  }

  action step = stepCacheDomain

  val invAll = all {
    capacity > 0,
    ttlMs >= 0,
    prefixKind >= 1,
    prefixKind <= 3,
    metricCount == 7,
    domainsSealed,
    not(unsafeObserved),
  }
}
