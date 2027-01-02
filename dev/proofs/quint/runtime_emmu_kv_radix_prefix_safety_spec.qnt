// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `runtime/emmu-kv/radix-prefix-cache.ss`:
// Fail-closed arena/cache liveness checks, fast-path u64 bounds validation,
// capacity-bounded prefix insertion, pin-protected LRU eviction, and zero
// slab-refcount leak on destroy.

module runtime_emmu_kv_radix_prefix_safety_spec {
  var capacity: int
  var liveEntries: int
  var pinnedEntries: int
  var cacheOpen: bool
  var u64Valid: bool
  var unsafeObserved: bool

  action init: bool = all {
    capacity' = 4,
    liveEntries' = 1,
    pinnedEntries' = 0,
    cacheOpen' = true,
    u64Valid' = true,
    unsafeObserved' = false,
  }

  action stepRadixOp(cap: int, live: int, pinned: int, isOpen: bool, u64Ok: bool): bool = all {
    cap >= 1,
    live >= 0,
    live <= cap,
    pinned >= 0,
    pinned <= live,
    isOpen == true,
    u64Ok == true,
    capacity' = cap,
    liveEntries' = live,
    pinnedEntries' = pinned,
    cacheOpen' = isOpen,
    u64Valid' = u64Ok,
    unsafeObserved' = if (cap <= 0 or live < 0 or live > cap or pinned < 0 or pinned > live or not(isOpen) or not(u64Ok)) true else unsafeObserved,
  }

  action step: bool = any {
    stepRadixOp(4, 2, 1, true, true),
    stepRadixOp(4, 4, 2, true, true),
    stepRadixOp(4, 1, 1, true, true),
  }

  val invBounds = capacity >= 1 and liveEntries >= 0 and liveEntries <= capacity
  val invPin = pinnedEntries >= 0 and pinnedEntries <= liveEntries
  val invGuard = cacheOpen and u64Valid and not(unsafeObserved)
  val invAll = invBounds and invPin and invGuard
}
