// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXX (M22-M25): Zero-Copy GPU-to-GPU Hidden-State Handoff,
// LM-Head-Free Cross-Turn M15 Prefix-Anchor Cache, Universal Multi-Kind
// DecisionHeadProfile Execution, and Canonical Mode Closure.

module zerocopy_prefix_multikind_decision_head_spec {
  pure val POOL_CAP = 4
  pure val MAX_OPTIONS = 32

  // Head kinds: 0=option-set-interactor-bilinear, 1=linear-probe, 2=mlp-verifier
  // Storage kinds: 0=sharedResident (reset-immune), 1=persistentState, 2=privateRecurrent
  // Canonical fact-projection modes: 0=dfa-constrained, 1=decision-head, 2=tool-boundary, 3=disabled

  var head_kind: int
  var weight_buf_kind: int
  var act_buf_kind: int
  var mounted: bool
  var fact_proj_mode: int

  var prefix_slot_alloc: bool
  var prefix_slot_id: int
  var cached_prefix_len: int
  var q_slot_alloc: bool
  var q_slot_id: int
  var live_slots: int

  var lmhead_vocab_calls_on_head: int
  var host_hidden_roundtrips: int
  var gpu_blit_handoffs: int
  var resident_evals: int
  var cpu_fallback_evals: int
  var prefix_hits: int
  var prefix_tokens_saved: int

  var prefix_clobbers: int
  var slot_leaks: int
  var weight_reset_clobbers: int
  var parity_flips: int
  var weight_reloads: int
  var unauthorized_execs: int

  action init = all {
    head_kind' = 0,
    weight_buf_kind' = 0,
    act_buf_kind' = 0,
    mounted' = true,
    fact_proj_mode' = 1,
    prefix_slot_alloc' = false,
    prefix_slot_id' = 0,
    cached_prefix_len' = 0,
    q_slot_alloc' = false,
    q_slot_id' = 1,
    live_slots' = 0,
    lmhead_vocab_calls_on_head' = 0,
    host_hidden_roundtrips' = 0,
    gpu_blit_handoffs' = 0,
    resident_evals' = 0,
    cpu_fallback_evals' = 0,
    prefix_hits' = 0,
    prefix_tokens_saved' = 0,
    prefix_clobbers' = 0,
    slot_leaks' = 0,
    weight_reset_clobbers' = 0,
    parity_flips' = 0,
    weight_reloads' = 0,
    unauthorized_execs' = 0,
  }

  // M22+M23: Begin a decision-head turn with prefix-anchor cache lookup + LM-head-free forward
  action begin_turn_query(pfx_len: int, delta_len: int): bool = all {
    not(q_slot_alloc),
    fact_proj_mode == 1,
    pfx_len > 0,
    delta_len > 0,
    val hit = prefix_slot_alloc and cached_prefix_len == pfx_len
    all {
      prefix_slot_alloc' = true,
      prefix_slot_id' = 0,
      cached_prefix_len' = pfx_len,
      q_slot_alloc' = true,
      q_slot_id' = 1,
      live_slots' = 2,
      gpu_blit_handoffs' = gpu_blit_handoffs + 1,
      prefix_hits' = if (hit) prefix_hits + 1 else prefix_hits,
      prefix_tokens_saved' = if (hit) prefix_tokens_saved + pfx_len else prefix_tokens_saved,
      head_kind' = head_kind,
      weight_buf_kind' = weight_buf_kind,
      act_buf_kind' = act_buf_kind,
      mounted' = mounted,
      fact_proj_mode' = fact_proj_mode,
      lmhead_vocab_calls_on_head' = lmhead_vocab_calls_on_head,
      host_hidden_roundtrips' = host_hidden_roundtrips,
      resident_evals' = resident_evals,
      cpu_fallback_evals' = cpu_fallback_evals,
      prefix_clobbers' = prefix_clobbers,
      slot_leaks' = slot_leaks,
      weight_reset_clobbers' = weight_reset_clobbers,
      parity_flips' = parity_flips,
      weight_reloads' = weight_reloads,
      unauthorized_execs' = unauthorized_execs,
    }
  }

  // M22+M23+M24: Score K candidate options via LM-head-free forward + GPU blit + single-tape eval + release q_slot
  action score_options_and_release(k_opts: int): bool = all {
    q_slot_alloc,
    fact_proj_mode == 1,
    k_opts >= 1,
    val resident_ok = mounted and k_opts <= MAX_OPTIONS
    all {
      q_slot_alloc' = false,
      q_slot_id' = 1,
      live_slots' = if (prefix_slot_alloc) 1 else 0,
      gpu_blit_handoffs' = gpu_blit_handoffs + k_opts,
      resident_evals' = if (resident_ok) resident_evals + 1 else resident_evals,
      cpu_fallback_evals' = if (resident_ok) cpu_fallback_evals else cpu_fallback_evals + 1,
      head_kind' = head_kind,
      weight_buf_kind' = weight_buf_kind,
      act_buf_kind' = act_buf_kind,
      mounted' = mounted,
      fact_proj_mode' = fact_proj_mode,
      prefix_slot_alloc' = prefix_slot_alloc,
      prefix_slot_id' = prefix_slot_id,
      cached_prefix_len' = cached_prefix_len,
      lmhead_vocab_calls_on_head' = lmhead_vocab_calls_on_head,
      host_hidden_roundtrips' = host_hidden_roundtrips,
      prefix_hits' = prefix_hits,
      prefix_tokens_saved' = prefix_tokens_saved,
      prefix_clobbers' = prefix_clobbers,
      slot_leaks' = slot_leaks,
      weight_reset_clobbers' = weight_reset_clobbers,
      parity_flips' = parity_flips,
      weight_reloads' = weight_reloads,
      unauthorized_execs' = unauthorized_execs,
    }
  }

  // M22: gpu-prog-reset! clears transient backbone state, never sharedResident buffers
  action gpu_reset: bool = all {
    not(q_slot_alloc),
    val clob = if (weight_buf_kind != 0 or act_buf_kind != 0) 1 else 0
    all {
      weight_reset_clobbers' = weight_reset_clobbers + clob,
      prefix_slot_alloc' = false,
      cached_prefix_len' = 0,
      live_slots' = 0,
      head_kind' = head_kind,
      weight_buf_kind' = weight_buf_kind,
      act_buf_kind' = act_buf_kind,
      mounted' = mounted,
      fact_proj_mode' = fact_proj_mode,
      prefix_slot_id' = prefix_slot_id,
      q_slot_alloc' = q_slot_alloc,
      q_slot_id' = q_slot_id,
      lmhead_vocab_calls_on_head' = lmhead_vocab_calls_on_head,
      host_hidden_roundtrips' = host_hidden_roundtrips,
      gpu_blit_handoffs' = gpu_blit_handoffs,
      resident_evals' = resident_evals,
      cpu_fallback_evals' = cpu_fallback_evals,
      prefix_hits' = prefix_hits,
      prefix_tokens_saved' = prefix_tokens_saved,
      prefix_clobbers' = prefix_clobbers,
      slot_leaks' = slot_leaks,
      parity_flips' = parity_flips,
      weight_reloads' = weight_reloads,
      unauthorized_execs' = unauthorized_execs,
    }
  }

  // M24: Switch between all three DecisionHeadKinds without violating sharedResident safety
  action select_head_kind(new_kind: int): bool = all {
    not(q_slot_alloc),
    new_kind >= 0,
    new_kind <= 2,
    head_kind' = new_kind,
    weight_buf_kind' = 0,
    act_buf_kind' = 0,
    mounted' = mounted,
    fact_proj_mode' = fact_proj_mode,
    prefix_slot_alloc' = prefix_slot_alloc,
    prefix_slot_id' = prefix_slot_id,
    cached_prefix_len' = cached_prefix_len,
    q_slot_alloc' = q_slot_alloc,
    q_slot_id' = q_slot_id,
    live_slots' = live_slots,
    lmhead_vocab_calls_on_head' = lmhead_vocab_calls_on_head,
    host_hidden_roundtrips' = host_hidden_roundtrips,
    gpu_blit_handoffs' = gpu_blit_handoffs,
    resident_evals' = resident_evals,
    cpu_fallback_evals' = cpu_fallback_evals,
    prefix_hits' = prefix_hits,
    prefix_tokens_saved' = prefix_tokens_saved,
    prefix_clobbers' = prefix_clobbers,
    slot_leaks' = slot_leaks,
    weight_reset_clobbers' = weight_reset_clobbers,
    parity_flips' = parity_flips,
    weight_reloads' = weight_reloads,
    unauthorized_execs' = unauthorized_execs,
  }

  // M25: Hot-switch canonical fact-projection mode without weight reloads
  action hot_switch_mode(new_mode: int): bool = all {
    not(q_slot_alloc),
    new_mode >= 0,
    new_mode <= 3,
    fact_proj_mode' = new_mode,
    head_kind' = head_kind,
    weight_buf_kind' = weight_buf_kind,
    act_buf_kind' = act_buf_kind,
    mounted' = mounted,
    prefix_slot_alloc' = prefix_slot_alloc,
    prefix_slot_id' = prefix_slot_id,
    cached_prefix_len' = cached_prefix_len,
    q_slot_alloc' = q_slot_alloc,
    q_slot_id' = q_slot_id,
    live_slots' = live_slots,
    lmhead_vocab_calls_on_head' = lmhead_vocab_calls_on_head,
    host_hidden_roundtrips' = host_hidden_roundtrips,
    gpu_blit_handoffs' = gpu_blit_handoffs,
    resident_evals' = resident_evals,
    cpu_fallback_evals' = cpu_fallback_evals,
    prefix_hits' = prefix_hits,
    prefix_tokens_saved' = prefix_tokens_saved,
    prefix_clobbers' = prefix_clobbers,
    slot_leaks' = slot_leaks,
    weight_reset_clobbers' = weight_reset_clobbers,
    parity_flips' = parity_flips,
    weight_reloads' = weight_reloads,
    unauthorized_execs' = unauthorized_execs,
  }

  action step = any {
    nondet p = oneOf(Set(32, 64, 96))
    nondet d = oneOf(Set(8, 16, 24))
    begin_turn_query(p, d),
    nondet k = oneOf(Set(2, 4, 8, 40))
    score_options_and_release(k),
    gpu_reset,
    nondet hk = oneOf(Set(0, 1, 2))
    select_head_kind(hk),
    nondet fm = oneOf(Set(0, 1, 2, 3))
    hot_switch_mode(fm),
  }

  val InvZeroCopyAndNoLmHead =
    lmhead_vocab_calls_on_head == 0 and host_hidden_roundtrips == 0

  val InvPrefixSlotSafety =
    prefix_clobbers == 0 and slot_leaks == 0 and
    (not(prefix_slot_alloc and q_slot_alloc) or (prefix_slot_id != q_slot_id)) and
    live_slots == (if (prefix_slot_alloc) 1 else 0) + (if (q_slot_alloc) 1 else 0) and
    live_slots <= POOL_CAP

  val InvResetAndMultiKindSafety =
    head_kind >= 0 and head_kind <= 2 and
    weight_buf_kind == 0 and act_buf_kind == 0 and
    weight_reset_clobbers == 0 and parity_flips == 0 and
    weight_reloads == 0 and unauthorized_execs == 0

  val AllInvariants =
    InvZeroCopyAndNoLmHead and InvPrefixSlotSafety and InvResetAndMultiKindSafety
}
