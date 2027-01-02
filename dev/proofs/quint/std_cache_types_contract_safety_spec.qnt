// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module std_cache_types_contract_safety_spec {
  var pins: int
  var epoch: int
  var ttlMs: int
  var evictable: bool
  var unsafeObserved: bool

  action init: bool = all {
    pins' = 0,
    epoch' = 1,
    ttlMs' = 1000,
    evictable' = true,
    unsafeObserved' = false,
  }

  action stepValid(p: int, ep: int, ttl: int, ev: bool): bool = all {
    p >= 0,
    p <= 8,
    ep >= 0,
    ep <= 64,
    ttl >= 0,
    ev == (p == 0),
    pins' = p,
    epoch' = ep,
    ttlMs' = ttl,
    evictable' = ev,
    unsafeObserved' = if (p < 0 or ep < 0 or ttl < 0 or (p > 0 and ev)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(0, 1, 0, true),
    stepValid(1, 2, 500, false),
    stepValid(3, 5, 1000, false),
    stepValid(0, 12, 2000, true),
  }

  val invAll: bool =
    pins >= 0 and
    epoch >= 0 and
    ttlMs >= 0 and
    (pins > 0 implies not(evictable)) and
    not(unsafeObserved)
}
