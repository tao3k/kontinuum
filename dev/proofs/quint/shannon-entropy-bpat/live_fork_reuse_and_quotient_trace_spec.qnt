// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/LiveForkReuseQuotientTraceSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module live_fork_reuse_and_quotient_trace_base {
  var gpu_pos: int
  var live_root_kv_digest: int
  var live_root_gdn_digest: int
  var pending_r1_dirty: bool
  var has_recurrent: bool
  var gdn_banked: bool
  var min_kv_cap: int
  var reused_live_root: bool
  var re_prefill_tokens: int
  var active_lanes: int
  var lane_stride: int
  var mcone_waves_done: int
  var stale_reuse_rejected: int
  var bridge_canonical_mode: bool
  var strict_active_count: int
  var quotient_active_count: int
  var raw_hits: int
  var quotient_hits: int
  var quotient_drafts_all_idem: bool
  var gossip_admitted: int
  var gossip_rejected: int
  var cross_mode_leaks: int
  var non_idem_leaks: int

  pure def reuse_admissible(gpos: int, exp_pos: int, dirty: bool, has_rec: bool, banked: bool, k: int, max_need: int, cap: int): bool =
    { val max_k = (if (has_rec) 8 else 64); and {
    not(dirty),
    (exp_pos > 0),
    (gpos == exp_pos),
    (k >= 1),
    (k <= max_k),
    (max_need >= 1),
    (not(has_rec) or banked),
    ((exp_pos + (k * max_need)) <= cap)
  } }

  pure def canon(t: int): int =
    (if (((t >= 100) and (t <= 103))) 10 else (if (((t >= 200) and (t <= 203))) 20 else t))

  pure def is_idem(t: int): bool =
    (canon(t) == t)

  pure def gossip_admissible(b_canon: bool, f_canon: bool, seal_ok: bool, fp_ok: bool, k_anon: int, f_bytes: int, all_idem: bool): bool =
    and {
    seal_ok,
    fp_ok,
    (k_anon >= 8),
    (f_bytes <= 256),
    (f_canon == b_canon),
    (not(f_canon) or all_idem)
  }

  action init = all {
    gpu_pos' = 0,
    live_root_kv_digest' = 1001,
    live_root_gdn_digest' = 2002,
    pending_r1_dirty' = false,
    has_recurrent' = true,
    gdn_banked' = true,
    min_kv_cap' = 1024,
    reused_live_root' = false,
    re_prefill_tokens' = 0,
    active_lanes' = 0,
    lane_stride' = 0,
    mcone_waves_done' = 0,
    stale_reuse_rejected' = 0,
    bridge_canonical_mode' = false,
    strict_active_count' = 0,
    quotient_active_count' = 0,
    raw_hits' = 0,
    quotient_hits' = 0,
    quotient_drafts_all_idem' = true,
    gossip_admitted' = 0,
    gossip_rejected' = 0,
    cross_mode_leaks' = 0,
    non_idem_leaks' = 0,
  }

  action probe_b1_outline(prompt_toks: int, outline_toks: int): bool = all {
    (prompt_toks >= 8),
    (prompt_toks <= 128),
    (outline_toks >= 8),
    (outline_toks <= 96),
    gpu_pos' = (prompt_toks + outline_toks),
    live_root_kv_digest' = ((1001 + prompt_toks) + outline_toks),
    live_root_gdn_digest' = ((2002 + prompt_toks) + outline_toks),
    pending_r1_dirty' = false,
    reused_live_root' = false,
    re_prefill_tokens' = 0,
    active_lanes' = 0,
    lane_stride' = 0,
    has_recurrent' = has_recurrent, gdn_banked' = gdn_banked, min_kv_cap' = min_kv_cap, mcone_waves_done' = mcone_waves_done, stale_reuse_rejected' = stale_reuse_rejected, bridge_canonical_mode' = bridge_canonical_mode,
    strict_active_count' = strict_active_count, quotient_active_count' = quotient_active_count, raw_hits' = raw_hits, quotient_hits' = quotient_hits, quotient_drafts_all_idem' = quotient_drafts_all_idem, gossip_admitted' = gossip_admitted,
    gossip_rejected' = gossip_rejected, cross_mode_leaks' = cross_mode_leaks, non_idem_leaks' = non_idem_leaks,
  }

  action attempt_live_root_mcone_fork(expected_pos: int, k: int, max_need: int): bool = all {
    (k >= 1),
    (k <= 8),
    (max_need >= 8),
    (max_need <= 128),
    val ok = reuse_admissible(gpu_pos, expected_pos, pending_r1_dirty, has_recurrent, gdn_banked, k, max_need, min_kv_cap)
    all {
      reused_live_root' = ok,
      re_prefill_tokens' = (if (ok) 0 else re_prefill_tokens),
      active_lanes' = (if (ok) k else 0),
      lane_stride' = (if (ok) ((min_kv_cap - expected_pos) / k) else 0),
      mcone_waves_done' = (if (ok) (mcone_waves_done + 1) else mcone_waves_done),
      stale_reuse_rejected' = (if (ok) stale_reuse_rejected else (stale_reuse_rejected + 1)),
      gpu_pos' = gpu_pos, live_root_kv_digest' = live_root_kv_digest, live_root_gdn_digest' = live_root_gdn_digest, pending_r1_dirty' = pending_r1_dirty, has_recurrent' = has_recurrent, gdn_banked' = gdn_banked,
      min_kv_cap' = min_kv_cap, bridge_canonical_mode' = bridge_canonical_mode, strict_active_count' = strict_active_count, quotient_active_count' = quotient_active_count, raw_hits' = raw_hits, quotient_hits' = quotient_hits,
      quotient_drafts_all_idem' = quotient_drafts_all_idem, gossip_admitted' = gossip_admitted, gossip_rejected' = gossip_rejected, cross_mode_leaks' = cross_mode_leaks, non_idem_leaks' = non_idem_leaks,
    },
  }

  action mark_pending_r1_dirty: bool = all {
    pending_r1_dirty' = true,
    reused_live_root' = false,
    active_lanes' = 0,
    lane_stride' = 0,
    gpu_pos' = gpu_pos, live_root_kv_digest' = live_root_kv_digest, live_root_gdn_digest' = live_root_gdn_digest, has_recurrent' = has_recurrent, gdn_banked' = gdn_banked, min_kv_cap' = min_kv_cap,
    re_prefill_tokens' = re_prefill_tokens, mcone_waves_done' = mcone_waves_done, stale_reuse_rejected' = stale_reuse_rejected, bridge_canonical_mode' = bridge_canonical_mode, strict_active_count' = strict_active_count, quotient_active_count' = quotient_active_count,
    raw_hits' = raw_hits, quotient_hits' = quotient_hits, quotient_drafts_all_idem' = quotient_drafts_all_idem, gossip_admitted' = gossip_admitted, gossip_rejected' = gossip_rejected, cross_mode_leaks' = cross_mode_leaks,
    non_idem_leaks' = non_idem_leaks,
  }

  action set_verify_mode(canonical_on: bool): bool = all {
    bridge_canonical_mode' = canonical_on,
    gpu_pos' = gpu_pos, live_root_kv_digest' = live_root_kv_digest, live_root_gdn_digest' = live_root_gdn_digest, pending_r1_dirty' = pending_r1_dirty, has_recurrent' = has_recurrent, gdn_banked' = gdn_banked,
    min_kv_cap' = min_kv_cap, reused_live_root' = reused_live_root, re_prefill_tokens' = re_prefill_tokens, active_lanes' = active_lanes, lane_stride' = lane_stride, mcone_waves_done' = mcone_waves_done,
    stale_reuse_rejected' = stale_reuse_rejected, strict_active_count' = strict_active_count, quotient_active_count' = quotient_active_count, raw_hits' = raw_hits, quotient_hits' = quotient_hits, quotient_drafts_all_idem' = quotient_drafts_all_idem,
    gossip_admitted' = gossip_admitted, gossip_rejected' = gossip_rejected, cross_mode_leaks' = cross_mode_leaks, non_idem_leaks' = non_idem_leaks,
  }

  action harvest_and_query_trace_pair(stored_tok: int, query_tok: int, span_tok: int): bool = {
    val raw_hit = (stored_tok == query_tok)
    val quot_hit = (canon(stored_tok) == canon(query_tok))
    val emitted_draft = (if (bridge_canonical_mode) canon(span_tok) else span_tok)
    all {
      raw_hits' = (raw_hits + (if (raw_hit) 1 else 0)),
      quotient_hits' = (quotient_hits + (if (quot_hit) 1 else 0)),
      strict_active_count' = (strict_active_count + (if (not(bridge_canonical_mode)) 1 else 0)),
      quotient_active_count' = (quotient_active_count + (if (bridge_canonical_mode) 1 else 0)),
      quotient_drafts_all_idem' = (quotient_drafts_all_idem and (not(bridge_canonical_mode) or is_idem(emitted_draft))),
      gpu_pos' = gpu_pos, live_root_kv_digest' = live_root_kv_digest, live_root_gdn_digest' = live_root_gdn_digest, pending_r1_dirty' = pending_r1_dirty, has_recurrent' = has_recurrent, gdn_banked' = gdn_banked,
      min_kv_cap' = min_kv_cap, reused_live_root' = reused_live_root, re_prefill_tokens' = re_prefill_tokens, active_lanes' = active_lanes, lane_stride' = lane_stride, mcone_waves_done' = mcone_waves_done,
      stale_reuse_rejected' = stale_reuse_rejected, bridge_canonical_mode' = bridge_canonical_mode, gossip_admitted' = gossip_admitted, gossip_rejected' = gossip_rejected, cross_mode_leaks' = cross_mode_leaks, non_idem_leaks' = non_idem_leaks,
    }
  }

  action admit_gossip_frame(f_canon: bool, seal_ok: bool, fp_ok: bool, k_anon: int, f_bytes: int, all_idem: bool): bool = {
    val ok = gossip_admissible(bridge_canonical_mode, f_canon, seal_ok, fp_ok, k_anon, f_bytes, all_idem)
    all {
      gossip_admitted' = (if (ok) (gossip_admitted + 1) else gossip_admitted),
      gossip_rejected' = (if (ok) gossip_rejected else (gossip_rejected + 1)),
      cross_mode_leaks' = (if (ok) (cross_mode_leaks + (if ((f_canon != bridge_canonical_mode)) 1 else 0)) else cross_mode_leaks),
      non_idem_leaks' = (if (ok) (non_idem_leaks + (if ((f_canon and not(all_idem))) 1 else 0)) else non_idem_leaks),
      gpu_pos' = gpu_pos, live_root_kv_digest' = live_root_kv_digest, live_root_gdn_digest' = live_root_gdn_digest, pending_r1_dirty' = pending_r1_dirty, has_recurrent' = has_recurrent, gdn_banked' = gdn_banked,
      min_kv_cap' = min_kv_cap, reused_live_root' = reused_live_root, re_prefill_tokens' = re_prefill_tokens, active_lanes' = active_lanes, lane_stride' = lane_stride, mcone_waves_done' = mcone_waves_done,
      stale_reuse_rejected' = stale_reuse_rejected, bridge_canonical_mode' = bridge_canonical_mode, strict_active_count' = strict_active_count, quotient_active_count' = quotient_active_count, raw_hits' = raw_hits, quotient_hits' = quotient_hits,
      quotient_drafts_all_idem' = quotient_drafts_all_idem,
    }
  }

  action baseStep = any {
    {
      nondet prompt_toks = oneOf(Set(16, 48, 96))
      nondet outline_toks = oneOf(Set(16, 40, 80))
      probe_b1_outline(prompt_toks, outline_toks)
    },
    {
      nondet expected_pos = oneOf(Set(0, 32, 88, 176, 999))
      nondet k = oneOf(Set(1, 4, 8))
      nondet max_need = oneOf(Set(32, 64, 128))
      attempt_live_root_mcone_fork(expected_pos, k, max_need)
    },
    mark_pending_r1_dirty,
    {
      nondet canonical_on = oneOf(Set(false, true))
      set_verify_mode(canonical_on)
    },
    {
      nondet stored_tok = oneOf(Set(10, 100, 101, 200, 77))
      nondet query_tok = oneOf(Set(10, 100, 102, 201, 77))
      nondet span_tok = oneOf(Set(100, 202, 42))
      harvest_and_query_trace_pair(stored_tok, query_tok, span_tok)
    },
    {
      nondet f_canon = oneOf(Set(false, true))
      nondet seal_ok = oneOf(Set(false, true))
      nondet fp_ok = oneOf(Set(false, true))
      nondet k_anon = oneOf(Set(4, 8, 12))
      nondet f_bytes = oneOf(Set(84, 228, 300))
      nondet all_idem = oneOf(Set(false, true))
      admit_gossip_frame(f_canon, seal_ok, fp_ok, k_anon, f_bytes, all_idem)
    },
  }

  val live_reuse_safety_inv = (not(reused_live_root) or and {
    (re_prefill_tokens == 0),
    (gpu_pos > 0),
    not(pending_r1_dirty),
    (active_lanes >= 1),
    (lane_stride >= 1),
    ((gpu_pos + (active_lanes * lane_stride)) <= min_kv_cap)
  })
  val cross_turn_root_inv = ((gpu_pos == 0) or and {
    (live_root_kv_digest == (1001 + gpu_pos)),
    (live_root_gdn_digest == (2002 + gpu_pos))
  })
  val quotient_trace_safety_inv = and {
    (quotient_hits >= raw_hits),
    quotient_drafts_all_idem,
    (cross_mode_leaks == 0),
    (non_idem_leaks == 0)
  }

  val invAll = all {
    live_reuse_safety_inv,
    cross_turn_root_inv,
    quotient_trace_safety_inv,
  }
}

module live_fork_reuse_and_quotient_trace_spec {
  import live_fork_reuse_and_quotient_trace_base.*
  export live_fork_reuse_and_quotient_trace_base.*

  action step = baseStep

  run liveRootReuseZeroReprefillTest =
    init
      .then(probe_b1_outline(48, 40))
      .then(attempt_live_root_mcone_fork(88, 4, 64))
      .expect(and {
    reused_live_root,
    (re_prefill_tokens == 0),
    (active_lanes == 4),
    (lane_stride == ((1024 - 88) / 4)),
    invAll
  })

  run redNeg45StalePosRejectedTest =
    init
      .then(probe_b1_outline(48, 40))
      .then(attempt_live_root_mcone_fork(87, 4, 64))
      .expect(and {
    not(reused_live_root),
    (stale_reuse_rejected == 1),
    invAll
  })

  run redNeg45DirtyPendingR1RejectedTest =
    init
      .then(probe_b1_outline(48, 40))
      .then(mark_pending_r1_dirty)
      .then(attempt_live_root_mcone_fork(88, 4, 64))
      .expect(and {
    not(reused_live_root),
    (stale_reuse_rejected == 1),
    invAll
  })

  run redNeg45SwaOverflowRejectedTest =
    init
      .then(probe_b1_outline(128, 96))
      .then(attempt_live_root_mcone_fork(224, 8, 128))
      .expect(and {
    not(reused_live_root),
    (stale_reuse_rejected == 1),
    invAll
  })

  run quotientTraceDominanceAndIdemTest =
    init
      .then(set_verify_mode(true))
      .then(harvest_and_query_trace_pair(100, 102, 203))
      .expect(and {
    (raw_hits == 0),
    (quotient_hits == 1),
    quotient_drafts_all_idem,
    invAll
  })

  run redNeg46NonIdempotentCanonicalGossipRejectedTest =
    init
      .then(set_verify_mode(true))
      .then(admit_gossip_frame(true, true, true, 8, 84, false))
      .expect(and {
    (gossip_admitted == 0),
    (gossip_rejected == 1),
    (non_idem_leaks == 0),
    invAll
  })

  run redNeg47CrossModeGossipRejectedTest =
    init
      .then(set_verify_mode(false))
      .then(admit_gossip_frame(true, true, true, 8, 84, true))
      .then(set_verify_mode(true))
      .then(admit_gossip_frame(false, true, true, 8, 84, true))
      .expect(and {
    (gossip_admitted == 0),
    (gossip_rejected == 2),
    (cross_mode_leaks == 0),
    invAll
  })

  run validCanonicalGossipAdmittedTest =
    init
      .then(set_verify_mode(true))
      .then(admit_gossip_frame(true, true, true, 8, 84, true))
      .expect(and {
    (gossip_admitted == 1),
    (gossip_rejected == 0),
    invAll
  })
}

module neg1_stale_pos_live_reuse {
  import live_fork_reuse_and_quotient_trace_base.*

  action attempt_live_root_mcone_fork__mut(expected_pos: int, k: int, max_need: int): bool = all {
    (k >= 1),
    (k <= 8),
    (max_need >= 8),
    (max_need <= 128),
    val ok = reuse_admissible(gpu_pos, expected_pos, pending_r1_dirty, has_recurrent, gdn_banked, k, max_need, min_kv_cap)
    all {
      reused_live_root' = true,
      re_prefill_tokens' = 0,
      active_lanes' = k,
      lane_stride' = ((min_kv_cap - expected_pos) / k),
      mcone_waves_done' = (mcone_waves_done + 1),
      gpu_pos' = gpu_pos, live_root_kv_digest' = live_root_kv_digest, live_root_gdn_digest' = live_root_gdn_digest, pending_r1_dirty' = pending_r1_dirty, has_recurrent' = has_recurrent, gdn_banked' = gdn_banked,
      min_kv_cap' = min_kv_cap, stale_reuse_rejected' = stale_reuse_rejected, bridge_canonical_mode' = bridge_canonical_mode, strict_active_count' = strict_active_count, quotient_active_count' = quotient_active_count, raw_hits' = raw_hits,
      quotient_hits' = quotient_hits, quotient_drafts_all_idem' = quotient_drafts_all_idem, gossip_admitted' = gossip_admitted, gossip_rejected' = gossip_rejected, cross_mode_leaks' = cross_mode_leaks, non_idem_leaks' = non_idem_leaks,
    },
  }

  action step = any {
    {
      nondet prompt_toks = oneOf(Set(16, 48, 96))
      nondet outline_toks = oneOf(Set(16, 40, 80))
      probe_b1_outline(prompt_toks, outline_toks)
    },
    {
      nondet expected_pos = oneOf(Set(0, 32, 88, 176, 999))
      nondet k = oneOf(Set(1, 4, 8))
      nondet max_need = oneOf(Set(32, 64, 128))
      attempt_live_root_mcone_fork__mut(expected_pos, k, max_need)
    },
    mark_pending_r1_dirty,
    {
      nondet canonical_on = oneOf(Set(false, true))
      set_verify_mode(canonical_on)
    },
    {
      nondet stored_tok = oneOf(Set(10, 100, 101, 200, 77))
      nondet query_tok = oneOf(Set(10, 100, 102, 201, 77))
      nondet span_tok = oneOf(Set(100, 202, 42))
      harvest_and_query_trace_pair(stored_tok, query_tok, span_tok)
    },
    {
      nondet f_canon = oneOf(Set(false, true))
      nondet seal_ok = oneOf(Set(false, true))
      nondet fp_ok = oneOf(Set(false, true))
      nondet k_anon = oneOf(Set(4, 8, 12))
      nondet f_bytes = oneOf(Set(84, 228, 300))
      nondet all_idem = oneOf(Set(false, true))
      admit_gossip_frame(f_canon, seal_ok, fp_ok, k_anon, f_bytes, all_idem)
    },
  }
}

module neg2_non_idem_gossip_admit {
  import live_fork_reuse_and_quotient_trace_base.*

  action admit_gossip_frame__mut(f_canon: bool, seal_ok: bool, fp_ok: bool, k_anon: int, f_bytes: int, all_idem: bool): bool = {
    val ok = gossip_admissible(bridge_canonical_mode, f_canon, seal_ok, fp_ok, k_anon, f_bytes, all_idem)
    all {
      gossip_admitted' = (gossip_admitted + 1),
      non_idem_leaks' = (non_idem_leaks + (if ((f_canon and not(all_idem))) 1 else 0)),
      gpu_pos' = gpu_pos, live_root_kv_digest' = live_root_kv_digest, live_root_gdn_digest' = live_root_gdn_digest, pending_r1_dirty' = pending_r1_dirty, has_recurrent' = has_recurrent, gdn_banked' = gdn_banked,
      min_kv_cap' = min_kv_cap, reused_live_root' = reused_live_root, re_prefill_tokens' = re_prefill_tokens, active_lanes' = active_lanes, lane_stride' = lane_stride, mcone_waves_done' = mcone_waves_done,
      stale_reuse_rejected' = stale_reuse_rejected, bridge_canonical_mode' = bridge_canonical_mode, strict_active_count' = strict_active_count, quotient_active_count' = quotient_active_count, raw_hits' = raw_hits, quotient_hits' = quotient_hits,
      quotient_drafts_all_idem' = quotient_drafts_all_idem, gossip_rejected' = gossip_rejected, cross_mode_leaks' = cross_mode_leaks,
    }
  }

  action step = any {
    {
      nondet prompt_toks = oneOf(Set(16, 48, 96))
      nondet outline_toks = oneOf(Set(16, 40, 80))
      probe_b1_outline(prompt_toks, outline_toks)
    },
    {
      nondet expected_pos = oneOf(Set(0, 32, 88, 176, 999))
      nondet k = oneOf(Set(1, 4, 8))
      nondet max_need = oneOf(Set(32, 64, 128))
      attempt_live_root_mcone_fork(expected_pos, k, max_need)
    },
    mark_pending_r1_dirty,
    {
      nondet canonical_on = oneOf(Set(false, true))
      set_verify_mode(canonical_on)
    },
    {
      nondet stored_tok = oneOf(Set(10, 100, 101, 200, 77))
      nondet query_tok = oneOf(Set(10, 100, 102, 201, 77))
      nondet span_tok = oneOf(Set(100, 202, 42))
      harvest_and_query_trace_pair(stored_tok, query_tok, span_tok)
    },
    {
      nondet f_canon = oneOf(Set(false, true))
      nondet seal_ok = oneOf(Set(false, true))
      nondet fp_ok = oneOf(Set(false, true))
      nondet k_anon = oneOf(Set(4, 8, 12))
      nondet f_bytes = oneOf(Set(84, 228, 300))
      nondet all_idem = oneOf(Set(false, true))
      admit_gossip_frame__mut(f_canon, seal_ok, fp_ok, k_anon, f_bytes, all_idem)
    },
  }
}

module neg3_cross_mode_gossip_leak {
  import live_fork_reuse_and_quotient_trace_base.*

  action admit_gossip_frame__mut(f_canon: bool, seal_ok: bool, fp_ok: bool, k_anon: int, f_bytes: int, all_idem: bool): bool = {
    val ok = gossip_admissible(bridge_canonical_mode, f_canon, seal_ok, fp_ok, k_anon, f_bytes, all_idem)
    all {
      gossip_admitted' = (gossip_admitted + 1),
      cross_mode_leaks' = (cross_mode_leaks + (if ((f_canon != bridge_canonical_mode)) 1 else 0)),
      gpu_pos' = gpu_pos, live_root_kv_digest' = live_root_kv_digest, live_root_gdn_digest' = live_root_gdn_digest, pending_r1_dirty' = pending_r1_dirty, has_recurrent' = has_recurrent, gdn_banked' = gdn_banked,
      min_kv_cap' = min_kv_cap, reused_live_root' = reused_live_root, re_prefill_tokens' = re_prefill_tokens, active_lanes' = active_lanes, lane_stride' = lane_stride, mcone_waves_done' = mcone_waves_done,
      stale_reuse_rejected' = stale_reuse_rejected, bridge_canonical_mode' = bridge_canonical_mode, strict_active_count' = strict_active_count, quotient_active_count' = quotient_active_count, raw_hits' = raw_hits, quotient_hits' = quotient_hits,
      quotient_drafts_all_idem' = quotient_drafts_all_idem, gossip_rejected' = gossip_rejected, non_idem_leaks' = non_idem_leaks,
    }
  }

  action step = any {
    {
      nondet prompt_toks = oneOf(Set(16, 48, 96))
      nondet outline_toks = oneOf(Set(16, 40, 80))
      probe_b1_outline(prompt_toks, outline_toks)
    },
    {
      nondet expected_pos = oneOf(Set(0, 32, 88, 176, 999))
      nondet k = oneOf(Set(1, 4, 8))
      nondet max_need = oneOf(Set(32, 64, 128))
      attempt_live_root_mcone_fork(expected_pos, k, max_need)
    },
    mark_pending_r1_dirty,
    {
      nondet canonical_on = oneOf(Set(false, true))
      set_verify_mode(canonical_on)
    },
    {
      nondet stored_tok = oneOf(Set(10, 100, 101, 200, 77))
      nondet query_tok = oneOf(Set(10, 100, 102, 201, 77))
      nondet span_tok = oneOf(Set(100, 202, 42))
      harvest_and_query_trace_pair(stored_tok, query_tok, span_tok)
    },
    {
      nondet f_canon = oneOf(Set(false, true))
      nondet seal_ok = oneOf(Set(false, true))
      nondet fp_ok = oneOf(Set(false, true))
      nondet k_anon = oneOf(Set(4, 8, 12))
      nondet f_bytes = oneOf(Set(84, 228, 300))
      nondet all_idem = oneOf(Set(false, true))
      admit_gossip_frame__mut(f_canon, seal_ok, fp_ok, k_anon, f_bytes, all_idem)
    },
  }
}
