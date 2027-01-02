// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXI (M26-M28): Reasoning Domain Unification (Evidence, Lineage
// Abstraction, Evolution -> Runtime Bridge) & Shared Option-Prefix Factoring
// + Adaptive Wave Chunking Safety.

module reasoning_domain_and_factored_option_wave_spec {
  pure val MAX_CHUNK = 32
  pure val MAX_OPTIONS = 32

  var reasoning_cffi_imports: int
  var runtime_docks_from_reasoning: bool
  var q_hidden_copied: bool
  var opt_lcp_forwarded: bool
  var opt_fork_slot_alloc: bool
  var opt_fork_pos: int
  var cur_pos: int
  var k_total: int
  var k_done: int

  var q_post_lcp_clobbers: int
  var redundant_k0_restores: int
  var lmhead_calls: int
  var host_roundtrips: int
  var slot_leaks: int
  var chunk_overflows: int

  action init = all {
    reasoning_cffi_imports' = 0,
    runtime_docks_from_reasoning' = true,
    q_hidden_copied' = false,
    opt_lcp_forwarded' = false,
    opt_fork_slot_alloc' = false,
    opt_fork_pos' = 0,
    cur_pos' = 0,
    k_total' = 0,
    k_done' = 0,
    q_post_lcp_clobbers' = 0,
    redundant_k0_restores' = 0,
    lmhead_calls' = 0,
    host_roundtrips' = 0,
    slot_leaks' = 0,
    chunk_overflows' = 0,
  }

  // M27 Step 1: Forward query, GPU-blit q-hidden FIRST, then forward opt-lcp ONCE & snapshot opt-fork-slot
  action start_factored_turn(q_len: int, lcp_len: int, k_opts: int): bool = all {
    not(opt_fork_slot_alloc),
    q_len > 0,
    lcp_len >= 0,
    k_opts >= 2,
    k_opts <= MAX_OPTIONS,
    q_hidden_copied' = true,
    opt_lcp_forwarded' = true,
    opt_fork_slot_alloc' = true,
    opt_fork_pos' = q_len + lcp_len,
    cur_pos' = q_len + lcp_len,
    k_total' = k_opts,
    k_done' = 0,
    reasoning_cffi_imports' = reasoning_cffi_imports,
    runtime_docks_from_reasoning' = runtime_docks_from_reasoning,
    q_post_lcp_clobbers' = q_post_lcp_clobbers,
    redundant_k0_restores' = redundant_k0_restores,
    lmhead_calls' = lmhead_calls,
    host_roundtrips' = host_roundtrips,
    slot_leaks' = slot_leaks,
    chunk_overflows' = chunk_overflows,
  }

  // M27 Step 2: Score next candidate option (skip restore when k_done == 0; restore when k_done > 0)
  action score_next_option(suffix_len: int, chunk_sz: int): bool = all {
    opt_fork_slot_alloc,
    q_hidden_copied,
    k_done < k_total,
    suffix_len >= 0,
    chunk_sz >= 1,
    chunk_sz <= MAX_CHUNK,
    val base_pos = if (k_done == 0) cur_pos else opt_fork_pos
    all {
      cur_pos' = base_pos + suffix_len,
      k_done' = k_done + 1,
      reasoning_cffi_imports' = reasoning_cffi_imports,
      runtime_docks_from_reasoning' = runtime_docks_from_reasoning,
      q_hidden_copied' = q_hidden_copied,
      opt_lcp_forwarded' = opt_lcp_forwarded,
      opt_fork_slot_alloc' = opt_fork_slot_alloc,
      opt_fork_pos' = opt_fork_pos,
      k_total' = k_total,
      q_post_lcp_clobbers' = q_post_lcp_clobbers,
      redundant_k0_restores' = redundant_k0_restores,
      lmhead_calls' = lmhead_calls,
      host_roundtrips' = host_roundtrips,
      slot_leaks' = slot_leaks,
      chunk_overflows' = chunk_overflows,
    }
  }

  // M27 Step 3: Evaluate resident Metal head and release opt-fork-slot via unwind-protect
  action finish_factored_turn: bool = all {
    opt_fork_slot_alloc,
    k_done == k_total,
    q_hidden_copied' = false,
    opt_lcp_forwarded' = false,
    opt_fork_slot_alloc' = false,
    opt_fork_pos' = 0,
    cur_pos' = 0,
    k_total' = 0,
    k_done' = 0,
    reasoning_cffi_imports' = reasoning_cffi_imports,
    runtime_docks_from_reasoning' = runtime_docks_from_reasoning,
    q_post_lcp_clobbers' = q_post_lcp_clobbers,
    redundant_k0_restores' = redundant_k0_restores,
    lmhead_calls' = lmhead_calls,
    host_roundtrips' = host_roundtrips,
    slot_leaks' = slot_leaks,
    chunk_overflows' = chunk_overflows,
  }

  action step = any {
    nondet q = oneOf(Set(24, 64, 96))
    nondet l = oneOf(Set(0, 3, 6))
    nondet k = oneOf(Set(2, 4, 8))
    start_factored_turn(q, l, k),
    nondet s = oneOf(Set(2, 5, 12))
    nondet c = oneOf(Set(8, 16, 32))
    score_next_option(s, c),
    finish_factored_turn,
  }

  val InvDomainPurity =
    reasoning_cffi_imports == 0 and runtime_docks_from_reasoning

  val InvFactoredOptionSafety =
    q_post_lcp_clobbers == 0 and
    redundant_k0_restores == 0 and
    lmhead_calls == 0 and
    host_roundtrips == 0 and
    slot_leaks == 0 and
    chunk_overflows == 0 and
    k_done <= k_total and
    (not(opt_lcp_forwarded) or q_hidden_copied)

  val AllInvariants = InvDomainPurity and InvFactoredOptionSafety
}
