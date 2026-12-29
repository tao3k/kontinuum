// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint / Apalache `QF_LIA` Specification for Phase 21 (`Theorems 165a-165e`):
//   1. 3-Plane Facet Aggregation Excludes Tombstones & Uncertain Slots
//   2. Determined-Cascade vs. Transitive-Uncertainty 2-Hop DReD Dichotomy
//   3. Word-Boundary AGM Secret Redaction (Zero Superstring Corruption)
//   4. Dual-Stratum `EMUU-KV` Prefix Invariance & SWA Proof-AST Window Safety
//   5. Adaptive Epistemic Thinking Budget Ceiling (`0` vs `<= 320` tokens)

module write_time_three_plane_dred_proof_spec {
  var root_changed: bool
  var mid_tomb: bool
  var leaf_tomb: bool
  var has_mid_rule: bool
  var has_leaf_rule: bool
  var leaf_cascaded: bool
  var leaf_uncertain: bool
  var leaf_in_facet_agg: bool

  var left_alnum: bool
  var right_alnum: bool
  var redacted_at_span: bool

  var stratum01_bpe: int
  var proof_cert_bpe: int
  var l1_bpe: int
  var l2_bpe: int
  var query_bpe: int
  var swa_window: int
  var ctx_budget: int
  var thinking_tokens: int

  action init = all {
    root_changed' = false,
    mid_tomb' = false,
    leaf_tomb' = false,
    has_mid_rule' = true,
    has_leaf_rule' = true,
    leaf_cascaded' = false,
    leaf_uncertain' = false,
    leaf_in_facet_agg' = true,
    left_alnum' = false,
    right_alnum' = false,
    redacted_at_span' = true,
    stratum01_bpe' = 920,
    proof_cert_bpe' = 140,
    l1_bpe' = 120,
    l2_bpe' = 620,
    query_bpe' = 80,
    swa_window' = 1024,
    ctx_budget' = 3600,
    thinking_tokens' = 0,
  }

  action step = {
    nondet rc = oneOf(Set(false, true))
    nondet mt = oneOf(Set(false, true))
    nondet lt = oneOf(Set(false, true))
    nondet mr = oneOf(Set(false, true))
    nondet lr = oneOf(Set(false, true))
    nondet la = oneOf(Set(false, true))
    nondet ra = oneOf(Set(false, true))
    nondet me = oneOf(Set(false, true))
    nondet s01 = oneOf(Set(800, 960, 1200))
    nondet pc  = oneOf(Set(80, 140, 180))
    nondet l1  = oneOf(Set(80, 120))
    nondet l2  = oneOf(Set(420, 620))
    nondet qb  = oneOf(Set(60, 100))

    val mid_det = rc and not(mt) and mr
    val l_cas   = mid_det and not(lt) and lr
    val l_unc   = rc and not(lt) and not(l_cas)
    val l_agg   = not(lt) and not(l_unc)
    val thk     = if (l_unc or me) 256 else 0

    all {
      root_changed' = rc,
      mid_tomb' = mt,
      leaf_tomb' = lt,
      has_mid_rule' = mr,
      has_leaf_rule' = lr,
      leaf_cascaded' = l_cas,
      leaf_uncertain' = l_unc,
      leaf_in_facet_agg' = l_agg,
      left_alnum' = la,
      right_alnum' = ra,
      redacted_at_span' = (not(la) and not(ra)),
      stratum01_bpe' = s01,
      proof_cert_bpe' = pc,
      l1_bpe' = l1,
      l2_bpe' = l2,
      query_bpe' = qb,
      swa_window' = 1024,
      ctx_budget' = 3600,
      thinking_tokens' = thk,
    }
  }

  val inv_no_spurious_cascade_from_uncertain_mid =
    (root_changed and not(has_mid_rule)) implies not(leaf_cascaded)

  val inv_tombstone_dominance_and_dichotomy = all {
    leaf_tomb implies (not(leaf_cascaded) and not(leaf_uncertain) and not(leaf_in_facet_agg)),
    not(leaf_cascaded and leaf_uncertain),
    leaf_uncertain implies not(leaf_in_facet_agg),
  }

  val inv_word_boundary_no_superstring_corrupt =
    (left_alnum or right_alnum) implies not(redacted_at_span)

  val inv_dual_stratum_swa_and_thinking_bounds = all {
    (proof_cert_bpe + l1_bpe + l2_bpe + query_bpe) <= swa_window,
    (stratum01_bpe + proof_cert_bpe + l1_bpe + l2_bpe + query_bpe) <= ctx_budget,
    thinking_tokens >= 0,
    thinking_tokens <= 320,
  }

  val phase21_safety_inv = all {
    inv_no_spurious_cascade_from_uncertain_mid,
    inv_tombstone_dominance_and_dichotomy,
    inv_word_boundary_no_superstring_corrupt,
    inv_dual_stratum_swa_and_thinking_bounds,
  }
}
