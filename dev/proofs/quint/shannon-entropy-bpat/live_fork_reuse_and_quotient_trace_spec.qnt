// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking & Red-Blue Adversarial Specification for:
//   1. Trigger B Zero-Re-Prefill Live Root KV/GDN Snapshot Reuse (Theorem 47 & [RED-NEG 45])
//   2. Opt-In `Canonical-Quotient-0-ULP` x Non-Prefix `Trace-JIT Cascade` Live Fusion
//      & Mode-Isolated `< 256 B` Byzantine Gossip (Theorem 48 & [RED-NEG 46..47])
//   3. Cross-Turn `B = 1 -> M-Cone -> B = 1` Root Prefix Conservation (Theorem 49)

module live_fork_reuse_and_quotient_trace_spec {

  // ── State Variables ──────────────────────────────────────────────────────

  // 1. Live Root Reuse & Cross-Turn Prefix Conservation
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

  // 2. Opt-In Canonical-Quotient x Trace-JIT Cascade & Mode-Isolated Gossip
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

  // ── Pure Quotient Projection Helper (Idempotent N(N(x)) = N(x)) ──────────
  // Models BPE lexical/whitespace collapsing: tokens 100..103 collapse to 10,
  // tokens 200..203 collapse to 20; canonical representatives satisfy N(t) == t.
  pure def canon(t: int): int =
    if (t >= 100 and t <= 103) 10
    else if (t >= 200 and t <= 203) 20
    else t

  pure def is_idem(t: int): bool = canon(t) == t

  pure def reuse_admissible(
    gpos: int, exp_pos: int, dirty: bool, has_rec: bool, banked: bool,
    k: int, max_need: int, cap: int
  ): bool = {
    val max_k = if (has_rec) 8 else 64
    (not(dirty)) and
    exp_pos > 0 and
    gpos == exp_pos and
    k >= 1 and k <= max_k and
    max_need >= 1 and
    (not(has_rec) or banked) and
    exp_pos + k * max_need <= cap
  }

  pure def gossip_admissible(
    b_canon: bool, f_canon: bool, seal_ok: bool, fp_ok: bool,
    k_anon: int, f_bytes: int, all_idem: bool
  ): bool =
    seal_ok and
    fp_ok and
    k_anon >= 8 and
    f_bytes <= 256 and
    f_canon == b_canon and
    (not(f_canon) or all_idem)

  // ── Initialization ───────────────────────────────────────────────────────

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

  // ── Subsystem 1: Trigger B B=1 Probe -> Frontier Commit -> Live Reuse ───

  action probe_b1_outline(prompt_toks: int, outline_toks: int): bool = all {
    prompt_toks >= 8,
    prompt_toks <= 128,
    outline_toks >= 8,
    outline_toks <= 96,
    gpu_pos' = prompt_toks + outline_toks,
    live_root_kv_digest' = 1001 + prompt_toks + outline_toks,
    live_root_gdn_digest' = 2002 + prompt_toks + outline_toks,
    pending_r1_dirty' = false,
    reused_live_root' = false,
    re_prefill_tokens' = 0,
    active_lanes' = 0,
    lane_stride' = 0,
    has_recurrent' = has_recurrent,
    gdn_banked' = gdn_banked,
    min_kv_cap' = min_kv_cap,
    mcone_waves_done' = mcone_waves_done,
    stale_reuse_rejected' = stale_reuse_rejected,
    bridge_canonical_mode' = bridge_canonical_mode,
    strict_active_count' = strict_active_count,
    quotient_active_count' = quotient_active_count,
    raw_hits' = raw_hits,
    quotient_hits' = quotient_hits,
    quotient_drafts_all_idem' = quotient_drafts_all_idem,
    gossip_admitted' = gossip_admitted,
    gossip_rejected' = gossip_rejected,
    cross_mode_leaks' = cross_mode_leaks,
    non_idem_leaks' = non_idem_leaks,
  }

  action attempt_live_root_mcone_fork(expected_pos: int, k: int, max_need: int): bool = all {
    k >= 1,
    k <= 8,
    max_need >= 8,
    max_need <= 128,
    if (reuse_admissible(gpu_pos, expected_pos, pending_r1_dirty, has_recurrent, gdn_banked, k, max_need, min_kv_cap)) all {
      reused_live_root' = true,
      re_prefill_tokens' = 0,
      active_lanes' = k,
      lane_stride' = (min_kv_cap - expected_pos) / k,
      mcone_waves_done' = mcone_waves_done + 1,
      stale_reuse_rejected' = stale_reuse_rejected,
      // Theorem 49: `is_tree = 2` (`advance_pos = 0`) + banked GDN preserves live root bit-for-bit!
      gpu_pos' = gpu_pos,
      live_root_kv_digest' = live_root_kv_digest,
      live_root_gdn_digest' = live_root_gdn_digest,
    } else all {
      // [RED-NEG 45]: Fail-closed rejection on stale pos / dirty pending / SWA overflow!
      reused_live_root' = false,
      re_prefill_tokens' = re_prefill_tokens,
      active_lanes' = 0,
      lane_stride' = 0,
      mcone_waves_done' = mcone_waves_done,
      stale_reuse_rejected' = stale_reuse_rejected + 1,
      gpu_pos' = gpu_pos,
      live_root_kv_digest' = live_root_kv_digest,
      live_root_gdn_digest' = live_root_gdn_digest,
    },
    pending_r1_dirty' = pending_r1_dirty,
    has_recurrent' = has_recurrent,
    gdn_banked' = gdn_banked,
    min_kv_cap' = min_kv_cap,
    bridge_canonical_mode' = bridge_canonical_mode,
    strict_active_count' = strict_active_count,
    quotient_active_count' = quotient_active_count,
    raw_hits' = raw_hits,
    quotient_hits' = quotient_hits,
    quotient_drafts_all_idem' = quotient_drafts_all_idem,
    gossip_admitted' = gossip_admitted,
    gossip_rejected' = gossip_rejected,
    cross_mode_leaks' = cross_mode_leaks,
    non_idem_leaks' = non_idem_leaks,
  }

  action mark_pending_r1_dirty = all {
    pending_r1_dirty' = true,
    // Entering a new pending R1 grammar step exits any prior M-Cone live-root reuse wave
    reused_live_root' = false,
    active_lanes' = 0,
    lane_stride' = 0,
    gpu_pos' = gpu_pos,
    live_root_kv_digest' = live_root_kv_digest,
    live_root_gdn_digest' = live_root_gdn_digest,
    has_recurrent' = has_recurrent,
    gdn_banked' = gdn_banked,
    min_kv_cap' = min_kv_cap,
    re_prefill_tokens' = re_prefill_tokens,
    mcone_waves_done' = mcone_waves_done,
    stale_reuse_rejected' = stale_reuse_rejected,
    bridge_canonical_mode' = bridge_canonical_mode,
    strict_active_count' = strict_active_count,
    quotient_active_count' = quotient_active_count,
    raw_hits' = raw_hits,
    quotient_hits' = quotient_hits,
    quotient_drafts_all_idem' = quotient_drafts_all_idem,
    gossip_admitted' = gossip_admitted,
    gossip_rejected' = gossip_rejected,
    cross_mode_leaks' = cross_mode_leaks,
    non_idem_leaks' = non_idem_leaks,
  }

  // ── Subsystem 2: Opt-In Quotient Mode & Trace-JIT Anchor Cascade ─────────

  action set_verify_mode(canonical_on: bool): bool = all {
    bridge_canonical_mode' = canonical_on,
    gpu_pos' = gpu_pos,
    live_root_kv_digest' = live_root_kv_digest,
    live_root_gdn_digest' = live_root_gdn_digest,
    pending_r1_dirty' = pending_r1_dirty,
    has_recurrent' = has_recurrent,
    gdn_banked' = gdn_banked,
    min_kv_cap' = min_kv_cap,
    reused_live_root' = reused_live_root,
    re_prefill_tokens' = re_prefill_tokens,
    active_lanes' = active_lanes,
    lane_stride' = lane_stride,
    mcone_waves_done' = mcone_waves_done,
    stale_reuse_rejected' = stale_reuse_rejected,
    strict_active_count' = strict_active_count,
    quotient_active_count' = quotient_active_count,
    raw_hits' = raw_hits,
    quotient_hits' = quotient_hits,
    quotient_drafts_all_idem' = quotient_drafts_all_idem,
    gossip_admitted' = gossip_admitted,
    gossip_rejected' = gossip_rejected,
    cross_mode_leaks' = cross_mode_leaks,
    non_idem_leaks' = non_idem_leaks,
  }

  action harvest_and_query_trace_pair(stored_tok: int, query_tok: int, span_tok: int): bool = {
    val raw_hit = (stored_tok == query_tok)
    val quot_hit = (canon(stored_tok) == canon(query_tok))
    val emitted_draft = if (bridge_canonical_mode) canon(span_tok) else span_tok
    all {
      raw_hits' = raw_hits + (if (raw_hit) 1 else 0),
      quotient_hits' = quotient_hits + (if (quot_hit) 1 else 0),
      strict_active_count' = strict_active_count + (if (not(bridge_canonical_mode)) 1 else 0),
      quotient_active_count' = quotient_active_count + (if (bridge_canonical_mode) 1 else 0),
      quotient_drafts_all_idem' = (quotient_drafts_all_idem and (not(bridge_canonical_mode) or is_idem(emitted_draft))),
      gpu_pos' = gpu_pos,
      live_root_kv_digest' = live_root_kv_digest,
      live_root_gdn_digest' = live_root_gdn_digest,
      pending_r1_dirty' = pending_r1_dirty,
      has_recurrent' = has_recurrent,
      gdn_banked' = gdn_banked,
      min_kv_cap' = min_kv_cap,
      reused_live_root' = reused_live_root,
      re_prefill_tokens' = re_prefill_tokens,
      active_lanes' = active_lanes,
      lane_stride' = lane_stride,
      mcone_waves_done' = mcone_waves_done,
      stale_reuse_rejected' = stale_reuse_rejected,
      bridge_canonical_mode' = bridge_canonical_mode,
      gossip_admitted' = gossip_admitted,
      gossip_rejected' = gossip_rejected,
      cross_mode_leaks' = cross_mode_leaks,
      non_idem_leaks' = non_idem_leaks,
    }
  }

  action admit_gossip_frame(
    f_canon: bool, seal_ok: bool, fp_ok: bool, k_anon: int, f_bytes: int, all_idem: bool
  ): bool = all {
    if (gossip_admissible(bridge_canonical_mode, f_canon, seal_ok, fp_ok, k_anon, f_bytes, all_idem)) all {
      gossip_admitted' = gossip_admitted + 1,
      gossip_rejected' = gossip_rejected,
      cross_mode_leaks' = cross_mode_leaks + (if (f_canon != bridge_canonical_mode) 1 else 0),
      non_idem_leaks' = non_idem_leaks + (if (f_canon and not(all_idem)) 1 else 0),
    } else all {
      gossip_admitted' = gossip_admitted,
      gossip_rejected' = gossip_rejected + 1,
      cross_mode_leaks' = cross_mode_leaks,
      non_idem_leaks' = non_idem_leaks,
    },
    gpu_pos' = gpu_pos,
    live_root_kv_digest' = live_root_kv_digest,
    live_root_gdn_digest' = live_root_gdn_digest,
    pending_r1_dirty' = pending_r1_dirty,
    has_recurrent' = has_recurrent,
    gdn_banked' = gdn_banked,
    min_kv_cap' = min_kv_cap,
    reused_live_root' = reused_live_root,
    re_prefill_tokens' = re_prefill_tokens,
    active_lanes' = active_lanes,
    lane_stride' = lane_stride,
    mcone_waves_done' = mcone_waves_done,
    stale_reuse_rejected' = stale_reuse_rejected,
    bridge_canonical_mode' = bridge_canonical_mode,
    strict_active_count' = strict_active_count,
    quotient_active_count' = quotient_active_count,
    raw_hits' = raw_hits,
    quotient_hits' = quotient_hits,
    quotient_drafts_all_idem' = quotient_drafts_all_idem,
  }

  action step = any {
    nondet p = Set(16, 48, 96).oneOf()
    nondet o = Set(16, 40, 80).oneOf()
    probe_b1_outline(p, o),

    nondet ep = Set(0, 32, 88, 176, 999).oneOf()
    nondet k = Set(1, 4, 8).oneOf()
    nondet mn = Set(32, 64, 128).oneOf()
    attempt_live_root_mcone_fork(ep, k, mn),

    mark_pending_r1_dirty,

    nondet cm = Set(false, true).oneOf()
    set_verify_mode(cm),

    nondet st = Set(10, 100, 101, 200, 77).oneOf()
    nondet qt = Set(10, 100, 102, 201, 77).oneOf()
    nondet sp = Set(100, 202, 42).oneOf()
    harvest_and_query_trace_pair(st, qt, sp),

    nondet fc = Set(false, true).oneOf()
    nondet so = Set(false, true).oneOf()
    nondet fp = Set(false, true).oneOf()
    nondet ka = Set(4, 8, 12).oneOf()
    nondet fb = Set(84, 228, 300).oneOf()
    nondet ai = Set(false, true).oneOf()
    admit_gossip_frame(fc, so, fp, ka, fb, ai),
  }

  // ── Safety Invariants (Theorems 47, 48 & 49) ─────────────────────────────

  val live_reuse_safety_inv: bool =
    (not(reused_live_root) or (
      re_prefill_tokens == 0 and
      gpu_pos > 0 and
      not(pending_r1_dirty) and
      active_lanes >= 1 and
      lane_stride >= 1 and
      gpu_pos + active_lanes * lane_stride <= min_kv_cap
    ))

  val quotient_trace_safety_inv: bool =
    quotient_hits >= raw_hits and
    quotient_drafts_all_idem and
    cross_mode_leaks == 0 and
    non_idem_leaks == 0

  val cross_turn_root_inv: bool =
    (gpu_pos == 0 or (
      live_root_kv_digest == 1001 + gpu_pos and
      live_root_gdn_digest == 2002 + gpu_pos
    ))

  val safety_inv: bool =
    live_reuse_safety_inv and quotient_trace_safety_inv and cross_turn_root_inv

  // ── Deterministic Positive & Red-Team [NEG-CAUGHT] Tests ─────────────────

  run liveRootReuseZeroReprefillTest =
    init
      .then(probe_b1_outline(48, 40))
      .then(attempt_live_root_mcone_fork(88, 4, 64))
      .expect(reused_live_root and re_prefill_tokens == 0 and active_lanes == 4 and
              lane_stride == (1024 - 88) / 4 and safety_inv)

  run redNeg45StalePosRejectedTest =
    init
      .then(probe_b1_outline(48, 40))
      .then(attempt_live_root_mcone_fork(87, 4, 64))
      .expect(not(reused_live_root) and stale_reuse_rejected == 1 and safety_inv)

  run redNeg45DirtyPendingR1RejectedTest =
    init
      .then(probe_b1_outline(48, 40))
      .then(mark_pending_r1_dirty)
      .then(attempt_live_root_mcone_fork(88, 4, 64))
      .expect(not(reused_live_root) and stale_reuse_rejected == 1 and safety_inv)

  run redNeg45SwaOverflowRejectedTest =
    init
      .then(probe_b1_outline(128, 96))
      .then(attempt_live_root_mcone_fork(224, 8, 128))
      .expect(not(reused_live_root) and stale_reuse_rejected == 1 and safety_inv)

  run quotientTraceDominanceAndIdemTest =
    init
      .then(set_verify_mode(true))
      .then(harvest_and_query_trace_pair(100, 102, 203))
      .expect(raw_hits == 0 and quotient_hits == 1 and quotient_drafts_all_idem and safety_inv)

  run redNeg46NonIdempotentCanonicalGossipRejectedTest =
    init
      .then(set_verify_mode(true))
      .then(admit_gossip_frame(true, true, true, 8, 84, false))
      .expect(gossip_admitted == 0 and gossip_rejected == 1 and non_idem_leaks == 0 and safety_inv)

  run redNeg47CrossModeGossipRejectedTest =
    init
      .then(set_verify_mode(false))
      .then(admit_gossip_frame(true, true, true, 8, 84, true))
      .then(set_verify_mode(true))
      .then(admit_gossip_frame(false, true, true, 8, 84, true))
      .expect(gossip_admitted == 0 and gossip_rejected == 2 and cross_mode_leaks == 0 and safety_inv)

  run validCanonicalGossipAdmittedTest =
    init
      .then(set_verify_mode(true))
      .then(admit_gossip_frame(true, true, true, 8, 84, true))
      .expect(gossip_admitted == 1 and gossip_rejected == 0 and safety_inv)
}
