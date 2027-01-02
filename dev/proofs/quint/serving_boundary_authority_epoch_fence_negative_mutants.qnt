// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Quint Model: Strict Serving-Boundary Authority &
// Monotonic Positive-Epoch Cancellation Fencing.
//
// Positive invariant (`InvSafe`):
//   1. Positive-epoch cancellation never poisons the fence on `cancel_epoch <= 0`
//      and never kills an active run at `active_epoch > max_cancelled`.
//   2. Non-positive `clear_epoch <= 0` never clears an active fence.
//   3. Missing gateway config reads fail closed with zero global fallback box.
//   4. Attached gateway reads always match live `gw_config_gen` (zero stale drift).
//   5. Device-cache cleanup executes at most once (`release_count <= 1`) with
//      zero backend-specific alias exports (`metal_alias_exports == 0`).
//
// Five adversarial negative mutants (`stepMut1..stepMut5`) each inject one
// excised legacy shackle and MUST be caught by `quint run --invariant=InvSafe`.

module serving_boundary_authority_epoch_fence_negative_mutants {
  var max_cancelled: int
  var waiter_max_epoch: int
  var active_epoch: int
  var fence_active: bool
  var newer_epoch_killed: bool
  var unsafe_clear_happened: bool

  var gw_attached: bool
  var gw_config_gen: int
  var last_read_ok: bool
  var last_read_gen: int
  var global_fallback_used: bool

  var cache_closed: bool
  var release_count: int
  var metal_alias_exports: int

  val MAX_GEN = 8
  val MAX_EP  = 8

  action init = all {
    max_cancelled' = 0,
    waiter_max_epoch' = 0,
    active_epoch' = 1,
    fence_active' = false,
    newer_epoch_killed' = false,
    unsafe_clear_happened' = false,

    gw_attached' = true,
    gw_config_gen' = 1,
    last_read_ok' = true,
    last_read_gen' = 1,
    global_fallback_used' = false,

    cache_closed' = false,
    release_count' = 0,
    metal_alias_exports' = 0,
  }

  val InvSafe = and {
    not(newer_epoch_killed),
    not(unsafe_clear_happened),
    not(global_fallback_used),
    (not(gw_attached) implies not(last_read_ok)),
    ((gw_attached and last_read_ok) implies (last_read_gen == gw_config_gen)),
    release_count <= 1,
    metal_alias_exports == 0,
  }

  // Safe action 1: Positive-epoch cancel advances fence monotonically without
  // killing any active run at a strictly newer epoch.
  action cancelPositiveEpoch = {
    nondet ep = oneOf(1.to(MAX_EP))
    val nextMax = if (ep > max_cancelled) ep else max_cancelled
    val nextWaiter = if (waiter_max_epoch <= nextMax) 0 else waiter_max_epoch
    all {
      max_cancelled' = nextMax,
      waiter_max_epoch' = nextWaiter,
      active_epoch' = active_epoch,
      fence_active' = true,
      newer_epoch_killed' = newer_epoch_killed,
      unsafe_clear_happened' = unsafe_clear_happened,
      gw_attached' = gw_attached,
      gw_config_gen' = gw_config_gen,
      last_read_ok' = last_read_ok,
      last_read_gen' = last_read_gen,
      global_fallback_used' = global_fallback_used,
      cache_closed' = cache_closed,
      release_count' = release_count,
      metal_alias_exports' = metal_alias_exports,
    }
  }

  // Safe action 2: Non-positive cancel epoch (`<= 0`) strictly fails closed.
  action cancelNonPositiveFailClosed = {
    nondet ep = oneOf(Set(-2, -1, 0))
    all {
      ep <= 0,
      max_cancelled' = max_cancelled,
      waiter_max_epoch' = waiter_max_epoch,
      active_epoch' = active_epoch,
      fence_active' = fence_active,
      newer_epoch_killed' = newer_epoch_killed,
      unsafe_clear_happened' = unsafe_clear_happened,
      gw_attached' = gw_attached,
      gw_config_gen' = gw_config_gen,
      last_read_ok' = last_read_ok,
      last_read_gen' = last_read_gen,
      global_fallback_used' = global_fallback_used,
      cache_closed' = cache_closed,
      release_count' = release_count,
      metal_alias_exports' = metal_alias_exports,
    }
  }

  // Safe action 3: Advance active run epoch above current fence.
  action startNewerRunEpoch = {
    val nxt = if (active_epoch < MAX_EP) active_epoch + 1 else MAX_EP
    all {
      max_cancelled' = max_cancelled,
      waiter_max_epoch' = if (nxt > waiter_max_epoch) nxt else waiter_max_epoch,
      active_epoch' = nxt,
      fence_active' = fence_active,
      newer_epoch_killed' = newer_epoch_killed,
      unsafe_clear_happened' = unsafe_clear_happened,
      gw_attached' = gw_attached,
      gw_config_gen' = gw_config_gen,
      last_read_ok' = last_read_ok,
      last_read_gen' = last_read_gen,
      global_fallback_used' = global_fallback_used,
      cache_closed' = cache_closed,
      release_count' = release_count,
      metal_alias_exports' = metal_alias_exports,
    }
  }

  // Safe action 4: Positive clear removes fence only if `ep >= max_cancelled` and
  // `ep >= waiter_max_epoch`.
  action clearFenceSafe = {
    nondet ep = oneOf(Set(-1, 0, 1, 2, 4, 8))
    val okPos = ep > 0
    val remW  = if (okPos and waiter_max_epoch <= ep) 0 else waiter_max_epoch
    val doDel = okPos and remW == 0 and max_cancelled <= ep
    all {
      max_cancelled' = if (doDel) 0 else max_cancelled,
      waiter_max_epoch' = if (doDel) 0 else remW,
      active_epoch' = active_epoch,
      fence_active' = if (doDel) false else fence_active,
      newer_epoch_killed' = newer_epoch_killed,
      unsafe_clear_happened' = unsafe_clear_happened,
      gw_attached' = gw_attached,
      gw_config_gen' = gw_config_gen,
      last_read_ok' = last_read_ok,
      last_read_gen' = last_read_gen,
      global_fallback_used' = global_fallback_used,
      cache_closed' = cache_closed,
      release_count' = release_count,
      metal_alias_exports' = metal_alias_exports,
    }
  }

  // Safe action 5: Publish live gateway dynamic config generation and read it.
  action publishAndReadGatewayConfig = {
    val nxtGen = if (gw_config_gen < MAX_GEN) gw_config_gen + 1 else MAX_GEN
    all {
      max_cancelled' = max_cancelled,
      waiter_max_epoch' = waiter_max_epoch,
      active_epoch' = active_epoch,
      fence_active' = fence_active,
      newer_epoch_killed' = newer_epoch_killed,
      unsafe_clear_happened' = unsafe_clear_happened,
      gw_attached' = true,
      gw_config_gen' = nxtGen,
      last_read_ok' = true,
      last_read_gen' = nxtGen,
      global_fallback_used' = false,
      cache_closed' = cache_closed,
      release_count' = release_count,
      metal_alias_exports' = metal_alias_exports,
    }
  }

  // Safe action 6: Missing gateway fails closed (`last_read_ok = false`, zero fallback).
  action missingGatewayFailClosed = all {
    max_cancelled' = max_cancelled,
    waiter_max_epoch' = waiter_max_epoch,
    active_epoch' = active_epoch,
    fence_active' = fence_active,
    newer_epoch_killed' = newer_epoch_killed,
    unsafe_clear_happened' = unsafe_clear_happened,
    gw_attached' = false,
    gw_config_gen' = gw_config_gen,
    last_read_ok' = false,
    last_read_gen' = 0,
    global_fallback_used' = false,
    cache_closed' = cache_closed,
    release_count' = release_count,
    metal_alias_exports' = metal_alias_exports,
  }

  // Safe action 7: Exact-once device-cache release CAS.
  action releaseDeviceCacheOnceSafe = all {
    max_cancelled' = max_cancelled,
    waiter_max_epoch' = waiter_max_epoch,
    active_epoch' = active_epoch,
    fence_active' = fence_active,
    newer_epoch_killed' = newer_epoch_killed,
    unsafe_clear_happened' = unsafe_clear_happened,
    gw_attached' = gw_attached,
    gw_config_gen' = gw_config_gen,
    last_read_ok' = last_read_ok,
    last_read_gen' = last_read_gen,
    global_fallback_used' = global_fallback_used,
    cache_closed' = true,
    release_count' = if (cache_closed) release_count else release_count + 1,
    metal_alias_exports' = 0,
  }

  action stepSafe = any {
    cancelPositiveEpoch,
    cancelNonPositiveFailClosed,
    startNewerRunEpoch,
    clearFenceSafe,
    publishAndReadGatewayConfig,
    missingGatewayFailClosed,
    releaseDeviceCacheOnceSafe,
  }

  // Negative Mutant 1: Unversioned `ep = 0` wildcard sentinel kills newer epoch.
  action mut1WildcardCancel = all {
    max_cancelled' = 999999,
    waiter_max_epoch' = 0,
    active_epoch' = active_epoch,
    fence_active' = true,
    newer_epoch_killed' = true,
    unsafe_clear_happened' = unsafe_clear_happened,
    gw_attached' = gw_attached,
    gw_config_gen' = gw_config_gen,
    last_read_ok' = last_read_ok,
    last_read_gen' = last_read_gen,
    global_fallback_used' = global_fallback_used,
    cache_closed' = cache_closed,
    release_count' = release_count,
    metal_alias_exports' = metal_alias_exports,
  }

  // Negative Mutant 2: Non-positive `clear_epoch = 0` blindly wipes active fence.
  action mut2BlindClear = all {
    fence_active,
    max_cancelled > 0,
    max_cancelled' = 0,
    waiter_max_epoch' = 0,
    active_epoch' = active_epoch,
    fence_active' = false,
    newer_epoch_killed' = newer_epoch_killed,
    unsafe_clear_happened' = true,
    gw_attached' = gw_attached,
    gw_config_gen' = gw_config_gen,
    last_read_ok' = last_read_ok,
    last_read_gen' = last_read_gen,
    global_fallback_used' = global_fallback_used,
    cache_closed' = cache_closed,
    release_count' = release_count,
    metal_alias_exports' = metal_alias_exports,
  }

  // Negative Mutant 3: Missing gateway silently substitutes global fallback snapshot.
  action mut3GlobalFallback = all {
    max_cancelled' = max_cancelled,
    waiter_max_epoch' = waiter_max_epoch,
    active_epoch' = active_epoch,
    fence_active' = fence_active,
    newer_epoch_killed' = newer_epoch_killed,
    unsafe_clear_happened' = unsafe_clear_happened,
    gw_attached' = false,
    gw_config_gen' = gw_config_gen,
    last_read_ok' = true,
    last_read_gen' = 1,
    global_fallback_used' = true,
    cache_closed' = cache_closed,
    release_count' = release_count,
    metal_alias_exports' = metal_alias_exports,
  }

  // Negative Mutant 4: Live gateway advances generation while stale reader keeps old gen.
  action mut4StaleConfigDrift = all {
    gw_attached,
    gw_config_gen < MAX_GEN,
    max_cancelled' = max_cancelled,
    waiter_max_epoch' = waiter_max_epoch,
    active_epoch' = active_epoch,
    fence_active' = fence_active,
    newer_epoch_killed' = newer_epoch_killed,
    unsafe_clear_happened' = unsafe_clear_happened,
    gw_attached' = true,
    gw_config_gen' = gw_config_gen + 1,
    last_read_ok' = true,
    last_read_gen' = gw_config_gen,
    global_fallback_used' = global_fallback_used,
    cache_closed' = cache_closed,
    release_count' = release_count,
    metal_alias_exports' = metal_alias_exports,
  }

  // Negative Mutant 5: Reintroducing backend-specific alias exports or double release.
  action mut5AliasOrDoubleRelease = all {
    max_cancelled' = max_cancelled,
    waiter_max_epoch' = waiter_max_epoch,
    active_epoch' = active_epoch,
    fence_active' = fence_active,
    newer_epoch_killed' = newer_epoch_killed,
    unsafe_clear_happened' = unsafe_clear_happened,
    gw_attached' = gw_attached,
    gw_config_gen' = gw_config_gen,
    last_read_ok' = last_read_ok,
    last_read_gen' = last_read_gen,
    global_fallback_used' = global_fallback_used,
    cache_closed' = true,
    release_count' = release_count + 2,
    metal_alias_exports' = 16,
  }

  action stepMut1 = any { stepSafe, mut1WildcardCancel }
  action stepMut2 = any { stepSafe, mut2BlindClear }
  action stepMut3 = any { stepSafe, mut3GlobalFallback }
  action stepMut4 = any { stepSafe, mut4StaleConfigDrift }
  action stepMut5 = any { stepSafe, mut5AliasOrDoubleRelease }
}
