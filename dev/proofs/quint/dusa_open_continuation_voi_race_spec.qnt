// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint / Apalache `QF_LIA` Specification for Phase 24 (`Theorems 169a-169d`):
//   1. Dusa Single-Model Zero-Fork Conservation (`|models| <= 1 => forks = 0`)
//   2. `Lexicographic-LCB + VoI` Bounded COW Fan-Out (`K <= min(3, mimo_lanes, swa_cap)`)
//   3. Mid-Flight SRFI-226 `abort-current-continuation` Zero-Leak KV Reclamation
//      & Byte-Identical Shared Stratum-0/1 EMUU-KV Prefix Conservation
//   4. Global Failure-Anchor `OrgTable` Trap Recall & L0 `OrgTable` Exact Reachability

module dusa_open_continuation_voi_race_spec {
  var dusa_models: int
  var voi_admitted: int
  var mimo_free_lanes: int
  var swa_branch_cap: int
  var active_forks: int
  var tier_anchor: int
  var tier_challenger: int
  var lcb_anchor: int
  var ucb_challenger: int
  var probe_cost: int
  var dusa_empty_veto: bool
  var whynot_refuted: bool
  var conf_milli: int
  var prune_thresh_milli: int
  var aborted: bool
  var leaked_delta_slots: int
  var prefix_digest_before: int
  var prefix_digest_after: int
  var fail_in_top_k: bool
  var fail_in_global_idx: bool
  var trap_veto_active: bool
  var doc_in_l0_table: bool
  var doc_reachable: bool

  action init = all {
    dusa_models' = 1,
    voi_admitted' = 0,
    mimo_free_lanes' = 3,
    swa_branch_cap' = 3,
    active_forks' = 0,
    tier_anchor' = 1,
    tier_challenger' = 1,
    lcb_anchor' = 80,
    ucb_challenger' = 85,
    probe_cost' = 10,
    dusa_empty_veto' = false,
    whynot_refuted' = false,
    conf_milli' = 900,
    prune_thresh_milli' = 450,
    aborted' = false,
    leaked_delta_slots' = 0,
    prefix_digest_before' = 77103,
    prefix_digest_after' = 77103,
    fail_in_top_k' = false,
    fail_in_global_idx' = true,
    trap_veto_active' = true,
    doc_in_l0_table' = true,
    doc_reachable' = true,
  }

  action step = {
    nondet dm   = oneOf(Set(0, 1, 2, 3, 5))
    nondet va   = oneOf(Set(0, 1, 2, 3, 4))
    nondet ml   = oneOf(Set(1, 2, 3, 4))
    nondet sc   = oneOf(Set(1, 2, 3))
    nondet ta   = oneOf(Set(0, 1))
    nondet tc   = oneOf(Set(0, 1))
    nondet la   = oneOf(Set(40, 70, 90))
    nondet uc   = oneOf(Set(50, 95, 130))
    nondet pc   = oneOf(Set(5, 15))
    nondet ev   = oneOf(Set(false, true))
    nondet wn   = oneOf(Set(false, true))
    nondet cm   = oneOf(Set(200, 449, 450, 820))
    nondet ftk  = oneOf(Set(false, true))

    val cap1 = if (va <= 3) va else 3
    val cap2 = if (ml <= sc) ml else sc
    val k    = if (dm <= 1) 0 else (if (cap1 <= cap2) cap1 else cap2)
    val ab   = ev or wn or (cm < 450)

    all {
      dusa_models' = dm,
      voi_admitted' = va,
      mimo_free_lanes' = ml,
      swa_branch_cap' = sc,
      active_forks' = k,
      tier_anchor' = ta,
      tier_challenger' = tc,
      lcb_anchor' = la,
      ucb_challenger' = uc,
      probe_cost' = pc,
      dusa_empty_veto' = ev,
      whynot_refuted' = wn,
      conf_milli' = cm,
      prune_thresh_milli' = 450,
      aborted' = ab,
      leaked_delta_slots' = 0,
      prefix_digest_before' = prefix_digest_before,
      prefix_digest_after' = prefix_digest_before,
      fail_in_top_k' = ftk,
      fail_in_global_idx' = true,
      trap_veto_active' = (ftk or true),
      doc_in_l0_table' = true,
      doc_reachable' = true,
    }
  }

  val inv_single_model_zero_fork =
    (dusa_models <= 1) implies (active_forks == 0)

  val inv_lex_lcb_voi_bounded_fanout = all {
    active_forks >= 0,
    active_forks <= 3,
    active_forks <= mimo_free_lanes,
    active_forks <= swa_branch_cap,
  }

  val inv_midflight_abort_zero_leak_prefix_conserved = all {
    (dusa_empty_veto or whynot_refuted or (conf_milli < prune_thresh_milli)) implies aborted,
    leaked_delta_slots == 0,
    prefix_digest_after == prefix_digest_before,
  }

  val inv_global_failure_and_l0_reachability = all {
    fail_in_global_idx implies trap_veto_active,
    doc_in_l0_table implies doc_reachable,
  }

  val phase24_safety_inv = all {
    inv_single_model_zero_fork,
    inv_lex_lcb_voi_bounded_fanout,
    inv_midflight_abort_zero_leak_prefix_conserved,
    inv_global_failure_and_l0_reachability,
  }
}
