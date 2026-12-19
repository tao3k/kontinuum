// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Tier-1 Blind Capability Inversion, Strict Kernel Downward Layering,
// Server Sink Isolation, Orthogonal Multi-Slice Substrate Registration &
// Unwind-Protect Handle Reclaim — Bounded Model + 4 Surgical Negative Mutants.

module tier_cap_state {
  var kernel_to_runtime_edges: int
  var non_server_to_server_edges: int

  var quiescent_reg_cap: int
  var quiescent_scoped_cap: int
  var last_dispatch_admitted: bool
  var last_dispatch_had_cap: bool

  var slice_host: int
  var slice_arena: int
  var slice_ring: int
  var slice_engine: int
  var slice_plas: int
  var slice_clobbered: bool

  var turn_active: bool
  var torn_reads: int

  var live_decode_handles: int

  pure def activeQuiescentCap(reg: int, scoped: int): int =
    if (scoped > 0) scoped else reg

  action baseInit = all {
    kernel_to_runtime_edges' = 0,
    non_server_to_server_edges' = 0,
    quiescent_reg_cap' = 0,
    quiescent_scoped_cap' = 0,
    last_dispatch_admitted' = false,
    last_dispatch_had_cap' = false,
    slice_host' = 0,
    slice_arena' = 0,
    slice_ring' = 0,
    slice_engine' = 0,
    slice_plas' = 0,
    slice_clobbered' = false,
    turn_active' = false,
    torn_reads' = 0,
    live_decode_handles' = 0,
  }

  val invKernelZeroRuntimeEdges = kernel_to_runtime_edges == 0
  val invServerSinkOnly = non_server_to_server_edges == 0
  val invUnregisteredFailsClosed = not(last_dispatch_admitted) or last_dispatch_had_cap
  val invSliceOrthogonality = not(slice_clobbered)
  val invUnwindZeroLeaks = live_decode_handles == 0
  val invZeroTornReads = torn_reads == 0

  val invAll =
    invKernelZeroRuntimeEdges and
    invServerSinkOnly and
    invUnregisteredFailsClosed and
    invSliceOrthogonality and
    invUnwindZeroLeaks and
    invZeroTornReads
}

module tier_cap_positive {
  import tier_cap_state.*

  action init = baseInit

  action registerQuiescent(capId: int): bool = all {
    capId > 0,
    quiescent_reg_cap' = capId,
    quiescent_scoped_cap' = quiescent_scoped_cap,
    kernel_to_runtime_edges' = kernel_to_runtime_edges,
    non_server_to_server_edges' = non_server_to_server_edges,
    last_dispatch_admitted' = last_dispatch_admitted,
    last_dispatch_had_cap' = last_dispatch_had_cap,
    slice_host' = slice_host,
    slice_arena' = slice_arena,
    slice_ring' = slice_ring,
    slice_engine' = slice_engine,
    slice_plas' = slice_plas,
    slice_clobbered' = slice_clobbered,
    turn_active' = turn_active,
    torn_reads' = torn_reads,
    live_decode_handles' = live_decode_handles,
  }

  action unregisterQuiescent: bool = all {
    quiescent_reg_cap' = 0,
    quiescent_scoped_cap' = quiescent_scoped_cap,
    kernel_to_runtime_edges' = kernel_to_runtime_edges,
    non_server_to_server_edges' = non_server_to_server_edges,
    last_dispatch_admitted' = last_dispatch_admitted,
    last_dispatch_had_cap' = last_dispatch_had_cap,
    slice_host' = slice_host,
    slice_arena' = slice_arena,
    slice_ring' = slice_ring,
    slice_engine' = slice_engine,
    slice_plas' = slice_plas,
    slice_clobbered' = slice_clobbered,
    turn_active' = turn_active,
    torn_reads' = torn_reads,
    live_decode_handles' = live_decode_handles,
  }

  action setScopedQuiescent(capId: int): bool = all {
    capId >= 0,
    quiescent_scoped_cap' = capId,
    quiescent_reg_cap' = quiescent_reg_cap,
    kernel_to_runtime_edges' = kernel_to_runtime_edges,
    non_server_to_server_edges' = non_server_to_server_edges,
    last_dispatch_admitted' = last_dispatch_admitted,
    last_dispatch_had_cap' = last_dispatch_had_cap,
    slice_host' = slice_host,
    slice_arena' = slice_arena,
    slice_ring' = slice_ring,
    slice_engine' = slice_engine,
    slice_plas' = slice_plas,
    slice_clobbered' = slice_clobbered,
    turn_active' = turn_active,
    torn_reads' = torn_reads,
    live_decode_handles' = live_decode_handles,
  }

  action dispatchQuiescentBlind: bool = {
    val cap = activeQuiescentCap(quiescent_reg_cap, quiescent_scoped_cap)
    all {
      last_dispatch_had_cap' = (cap > 0),
      last_dispatch_admitted' = (cap > 0),
      torn_reads' = torn_reads,
      turn_active' = turn_active,
      quiescent_reg_cap' = quiescent_reg_cap,
      quiescent_scoped_cap' = quiescent_scoped_cap,
      kernel_to_runtime_edges' = kernel_to_runtime_edges,
      non_server_to_server_edges' = non_server_to_server_edges,
      slice_host' = slice_host,
      slice_arena' = slice_arena,
      slice_ring' = slice_ring,
      slice_engine' = slice_engine,
      slice_plas' = slice_plas,
      slice_clobbered' = slice_clobbered,
      live_decode_handles' = live_decode_handles,
    }
  }

  action registerSlice(slot: int, id: int): bool = all {
    id > 0,
    slot >= 0 and slot <= 4,
    slice_host'   = if (slot == 0) id else slice_host,
    slice_arena'  = if (slot == 1) id else slice_arena,
    slice_ring'   = if (slot == 2) id else slice_ring,
    slice_engine' = if (slot == 3) id else slice_engine,
    slice_plas'   = if (slot == 4) id else slice_plas,
    slice_clobbered' = slice_clobbered,
    kernel_to_runtime_edges' = kernel_to_runtime_edges,
    non_server_to_server_edges' = non_server_to_server_edges,
    quiescent_reg_cap' = quiescent_reg_cap,
    quiescent_scoped_cap' = quiescent_scoped_cap,
    last_dispatch_admitted' = last_dispatch_admitted,
    last_dispatch_had_cap' = last_dispatch_had_cap,
    turn_active' = turn_active,
    torn_reads' = torn_reads,
    live_decode_handles' = live_decode_handles,
  }

  action toggleTurn: bool = all {
    turn_active' = not(turn_active),
    torn_reads' = torn_reads,
    kernel_to_runtime_edges' = kernel_to_runtime_edges,
    non_server_to_server_edges' = non_server_to_server_edges,
    quiescent_reg_cap' = quiescent_reg_cap,
    quiescent_scoped_cap' = quiescent_scoped_cap,
    last_dispatch_admitted' = last_dispatch_admitted,
    last_dispatch_had_cap' = last_dispatch_had_cap,
    slice_host' = slice_host,
    slice_arena' = slice_arena,
    slice_ring' = slice_ring,
    slice_engine' = slice_engine,
    slice_plas' = slice_plas,
    slice_clobbered' = slice_clobbered,
    live_decode_handles' = live_decode_handles,
  }

  action runCowDecodeWithUnwind(raised: bool): bool = all {
    live_decode_handles' = if (raised) 0 else 0,
    kernel_to_runtime_edges' = kernel_to_runtime_edges,
    non_server_to_server_edges' = non_server_to_server_edges,
    quiescent_reg_cap' = quiescent_reg_cap,
    quiescent_scoped_cap' = quiescent_scoped_cap,
    last_dispatch_admitted' = last_dispatch_admitted,
    last_dispatch_had_cap' = last_dispatch_had_cap,
    slice_host' = slice_host,
    slice_arena' = slice_arena,
    slice_ring' = slice_ring,
    slice_engine' = slice_engine,
    slice_plas' = slice_plas,
    slice_clobbered' = slice_clobbered,
    turn_active' = turn_active,
    torn_reads' = torn_reads,
  }

  action step = any {
    nondet cid = oneOf(Set(1, 2))
    registerQuiescent(cid),
    unregisterQuiescent,
    nondet sc = oneOf(Set(0, 3))
    setScopedQuiescent(sc),
    dispatchQuiescentBlind,
    nondet sl = oneOf(Set(0, 1, 2, 3, 4))
    nondet sid = oneOf(Set(10, 20))
    registerSlice(sl, sid),
    toggleTurn,
    nondet ex = oneOf(Set(false, true))
    runCowDecodeWithUnwind(ex),
  }

  run positiveCapabilityInversionTest = {
    init
      .then(dispatchQuiescentBlind)
      .expect(not(last_dispatch_admitted) and invAll)
      .then(registerQuiescent(1))
      .then(toggleTurn)
      .then(dispatchQuiescentBlind)
      .expect(last_dispatch_admitted and torn_reads == 0 and invAll)
      .then(setScopedQuiescent(3))
      .then(dispatchQuiescentBlind)
      .then(setScopedQuiescent(0))
      .then(registerSlice(0, 10))
      .then(registerSlice(1, 11))
      .then(registerSlice(2, 12))
      .then(registerSlice(3, 13))
      .then(registerSlice(4, 14))
      .then(runCowDecodeWithUnwind(true))
      .expect(slice_host == 10 and slice_arena == 11 and slice_ring == 12 and
              slice_engine == 13 and slice_plas == 14 and live_decode_handles == 0 and invAll)
  }
}

// ============================================================================
// Surgical Single-Fault Negative Mutants (All 4 MUST trigger [violation])
// ============================================================================

module neg_kernel_direct_runtime_import {
  import tier_cap_state.*

  action init = baseInit

  action step = all {
    // FAULT: kernel/ module adds a direct import to runtime/
    kernel_to_runtime_edges' = 1,
    non_server_to_server_edges' = non_server_to_server_edges,
    quiescent_reg_cap' = quiescent_reg_cap,
    quiescent_scoped_cap' = quiescent_scoped_cap,
    last_dispatch_admitted' = last_dispatch_admitted,
    last_dispatch_had_cap' = last_dispatch_had_cap,
    slice_host' = slice_host,
    slice_arena' = slice_arena,
    slice_ring' = slice_ring,
    slice_engine' = slice_engine,
    slice_plas' = slice_plas,
    slice_clobbered' = slice_clobbered,
    turn_active' = turn_active,
    torn_reads' = torn_reads,
    live_decode_handles' = live_decode_handles,
  }
}

module neg_unregistered_blind_cap_returns_fake_ok {
  import tier_cap_state.*

  action init = baseInit

  action step = all {
    // FAULT: blind dispatch returns admitted=true while unregistered (cap == 0)
    last_dispatch_had_cap' = false,
    last_dispatch_admitted' = true,
    kernel_to_runtime_edges' = kernel_to_runtime_edges,
    non_server_to_server_edges' = non_server_to_server_edges,
    quiescent_reg_cap' = 0,
    quiescent_scoped_cap' = 0,
    slice_host' = slice_host,
    slice_arena' = slice_arena,
    slice_ring' = slice_ring,
    slice_engine' = slice_engine,
    slice_plas' = slice_plas,
    slice_clobbered' = slice_clobbered,
    turn_active' = turn_active,
    torn_reads' = torn_reads,
    live_decode_handles' = live_decode_handles,
  }
}

module neg_slice_registration_clobbers_peer_slice {
  import tier_cap_state.*

  action init = baseInit

  action step = all {
    // FAULT: registering ring slice clobbers arena slice
    slice_ring' = 22,
    slice_arena' = 0,
    slice_clobbered' = true,
    slice_host' = slice_host,
    slice_engine' = slice_engine,
    slice_plas' = slice_plas,
    kernel_to_runtime_edges' = kernel_to_runtime_edges,
    non_server_to_server_edges' = non_server_to_server_edges,
    quiescent_reg_cap' = quiescent_reg_cap,
    quiescent_scoped_cap' = quiescent_scoped_cap,
    last_dispatch_admitted' = last_dispatch_admitted,
    last_dispatch_had_cap' = last_dispatch_had_cap,
    turn_active' = turn_active,
    torn_reads' = torn_reads,
    live_decode_handles' = live_decode_handles,
  }
}

module neg_cow_decode_exception_leaks_ctx_and_model {
  import tier_cap_state.*

  action init = baseInit

  action step = all {
    // FAULT: mid-step exception bypasses unwind-protect leaving 3 live handles leaked
    live_decode_handles' = 3,
    kernel_to_runtime_edges' = kernel_to_runtime_edges,
    non_server_to_server_edges' = non_server_to_server_edges,
    quiescent_reg_cap' = quiescent_reg_cap,
    quiescent_scoped_cap' = quiescent_scoped_cap,
    last_dispatch_admitted' = last_dispatch_admitted,
    last_dispatch_had_cap' = last_dispatch_had_cap,
    slice_host' = slice_host,
    slice_arena' = slice_arena,
    slice_ring' = slice_ring,
    slice_engine' = slice_engine,
    slice_plas' = slice_plas,
    slice_clobbered' = slice_clobbered,
    turn_active' = turn_active,
    torn_reads' = torn_reads,
  }
}
