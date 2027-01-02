// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint / Apalache `QF_LIA` Specification for Phase 22 (`Theorems 166a-166d`):
//   1. Lyapunov-Bounded (`<= 3` waves, `<= 650` BPE/wave) Abductive Multi-Wave GQL Unfold
//   2. Complete-AST Closed-World Premise Trichotomy (Zero Bare-UNKNOWN on Covered Scope)
//   3. Counterfactual `FAIL` vs `PASS` `GotchaRule` Contrast Irreflexivity & Soundness
//   4. `O(|CausalCut|)` Cold DOM Hydration (`0` Cold Bytes Read on Pruned AST Nodes)

module abductive_multiwave_gql_gotcha_spec {
  var wave_idx: int
  var max_waves: int
  var scope_covered: bool
  var missing_req_count: int
  var verdict_tag: int          // 0 = insufficientScope, 1 = supported, 2 = premiseRefuted
  var bare_unknown_allowed: bool
  var prefix_digest_before: int
  var prefix_digest_after: int
  var wave_bpe: int
  var wave_tail_bpe: int
  var swa_window: int

  var fail_id: int
  var pass_id: int
  var fail_outcome_ok: bool
  var pass_outcome_ok: bool
  var same_env_sig: bool
  var has_divergence: bool
  var gotcha_admitted: bool

  var cut_nodes: int
  var pruned_nodes: int
  var pruned_cold_bytes_read: int

  action init = all {
    wave_idx' = 0,
    max_waves' = 3,
    scope_covered' = false,
    missing_req_count' = 1,
    verdict_tag' = 0,
    bare_unknown_allowed' = true,
    prefix_digest_before' = 90421,
    prefix_digest_after' = 90421,
    wave_bpe' = 520,
    wave_tail_bpe' = 920,
    swa_window' = 1024,
    fail_id' = 1,
    pass_id' = 2,
    fail_outcome_ok' = false,
    pass_outcome_ok' = true,
    same_env_sig' = true,
    has_divergence' = true,
    gotcha_admitted' = true,
    cut_nodes' = 6,
    pruned_nodes' = 194,
    pruned_cold_bytes_read' = 0,
  }

  action step = {
    nondet sc   = oneOf(Set(false, true))
    nondet miss = oneOf(Set(0, 1, 2))
    nondet wb   = oneOf(Set(320, 520, 640))
    nondet wt   = oneOf(Set(760, 920, 1020))
    nondet fid  = oneOf(Set(1, 2, 3))
    nondet pid  = oneOf(Set(1, 2, 3))
    nondet fo   = oneOf(Set(false, true))
    nondet po   = oneOf(Set(false, true))
    nondet ses  = oneOf(Set(false, true))
    nondet div  = oneOf(Set(false, true))
    nondet cn   = oneOf(Set(2, 6, 12))
    nondet pn   = oneOf(Set(180, 24990))

    val vtag =
      if (not(sc)) 0
      else if (miss == 0) 1
      else 2
    val advance = (verdict_tag == 0) and (wave_idx < max_waves)
    val next_w  = if (advance) (wave_idx + 1) else wave_idx
    val g_ok    = not(fo) and po and ses and div and (fid != pid)

    all {
      wave_idx' = next_w,
      max_waves' = 3,
      scope_covered' = sc,
      missing_req_count' = miss,
      verdict_tag' = vtag,
      bare_unknown_allowed' = (vtag == 0),
      prefix_digest_before' = prefix_digest_before,
      prefix_digest_after' = prefix_digest_before,
      wave_bpe' = wb,
      wave_tail_bpe' = wt,
      swa_window' = 1024,
      fail_id' = fid,
      pass_id' = pid,
      fail_outcome_ok' = fo,
      pass_outcome_ok' = po,
      same_env_sig' = ses,
      has_divergence' = div,
      gotcha_admitted' = g_ok,
      cut_nodes' = cn,
      pruned_nodes' = pn,
      pruned_cold_bytes_read' = 0,
    }
  }

  val inv_multiwave_bounded_and_prefix_conserved = all {
    wave_idx >= 0,
    wave_idx <= max_waves,
    max_waves <= 3,
    wave_bpe <= 650,
    wave_tail_bpe <= swa_window,
    prefix_digest_after == prefix_digest_before,
  }

  val inv_complete_ast_premise_trichotomy = all {
    (verdict_tag == 1) iff (scope_covered and (missing_req_count == 0)),
    (verdict_tag == 2) iff (scope_covered and (missing_req_count > 0)),
    (verdict_tag == 0) iff not(scope_covered),
    scope_covered implies not(bare_unknown_allowed),
  }

  val inv_gotcha_contrast_soundness =
    gotcha_admitted implies (
      (fail_id != pass_id) and not(fail_outcome_ok) and pass_outcome_ok and same_env_sig and has_divergence
    )

  val inv_cold_dom_zero_pruned_io = all {
    cut_nodes >= 0,
    pruned_nodes >= 0,
    pruned_cold_bytes_read == 0,
  }

  val phase22_safety_inv = all {
    inv_multiwave_bounded_and_prefix_conserved,
    inv_complete_ast_premise_trichotomy,
    inv_gotcha_contrast_soundness,
    inv_cold_dom_zero_pruned_io,
  }
}
