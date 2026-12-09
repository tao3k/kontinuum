// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State-Machine Model for DELC-GraphKV Pillar 2 (Right-Affine Semigroup,
// Householder Stability, AST <8% Bridge, Equidistant RoPE) + Std.Testing
// Decoupled Multi-Protocol Paired-Swap (`S_2`) Semantic Judge (`REQ-DELC-2`, `REQ-DLTS-7`).

module delc_pillar2_and_decoupled_judge_spec {
  // Pillar 2 state
  var gdn_step_admitted: bool
  var gdn_beta_norm_sq_milli: int
  var affine_homomorphism_exact: bool
  var bridge_bps: int
  var bridge_mode_micro: bool
  var par_sib_a_rope: int
  var par_sib_b_rope: int

  // Decoupled S_2 Semantic Judge state
  var judge_protocol: str       // "kontinuum-decision-head" | "openai-chat-json" | "deterministic-oracle"
  var judge_same_url_as_sut: bool
  var judge_independent: bool
  var win_fwd: int
  var win_rev: int
  var debiased_prob_bp: int
  var judge_passed: bool

  pure def affineComposeM(m1: int, m2: int): int = m1 * m2
  pure def affineComposeDs(ds1: int, m2: int, ds2: int): int = ds1 * m2 + ds2

  action init = all {
    gdn_step_admitted' = true,
    gdn_beta_norm_sq_milli' = 1000,
    affine_homomorphism_exact' = true,
    bridge_bps' = 390,
    bridge_mode_micro' = true,
    par_sib_a_rope' = 512,
    par_sib_b_rope' = 512,
    judge_protocol' = "openai-chat-json",
    judge_same_url_as_sut' = false,
    judge_independent' = true,
    win_fwd' = 0,
    win_rev' = 1,
    debiased_prob_bp' = 8400,
    judge_passed' = true,
  }

  // Action 1: Test GDN Householder stability & exact right-affine homomorphism
  action actGdnStepAndCompose(bns: int, s0: int, m1: int, ds1: int, m2: int, ds2: int): bool = {
    val stable = bns >= 0 and bns <= 2000
    val seq_out = (s0 * m1 + ds1) * m2 + ds2
    val comp_out = s0 * affineComposeM(m1, m2) + affineComposeDs(ds1, m2, ds2)
    all {
      gdn_step_admitted' = stable,
      gdn_beta_norm_sq_milli' = bns,
      affine_homomorphism_exact' = (seq_out == comp_out),
      bridge_bps' = bridge_bps,
      bridge_mode_micro' = bridge_mode_micro,
      par_sib_a_rope' = par_sib_a_rope,
      par_sib_b_rope' = par_sib_b_rope,
      judge_protocol' = judge_protocol,
      judge_same_url_as_sut' = judge_same_url_as_sut,
      judge_independent' = judge_independent,
      win_fwd' = win_fwd,
      win_rev' = win_rev,
      debiased_prob_bp' = debiased_prob_bp,
      judge_passed' = judge_passed,
    }
  }

  // Action 2: Plan AST Def-Use micro-bridge & assign equidistant PAR sibling RoPE
  action actPlanBridgeAndRope(bps: int, spine_len: int, scope_len: int): bool = {
    val par_start = spine_len + scope_len
    all {
      gdn_step_admitted' = gdn_step_admitted,
      gdn_beta_norm_sq_milli' = gdn_beta_norm_sq_milli,
      affine_homomorphism_exact' = affine_homomorphism_exact,
      bridge_bps' = bps,
      bridge_mode_micro' = (bps < 800),
      par_sib_a_rope' = par_start,
      par_sib_b_rope' = par_start,
      judge_protocol' = judge_protocol,
      judge_same_url_as_sut' = judge_same_url_as_sut,
      judge_independent' = judge_independent,
      win_fwd' = win_fwd,
      win_rev' = win_rev,
      debiased_prob_bp' = debiased_prob_bp,
      judge_passed' = judge_passed,
    }
  }

  // Action 3: Evaluate Paired-Swap (`S_2`) semantic judge across protocols & position-bias adversary
  action actEvalPairedSwapJudge(proto: str, same_url: bool, wf: int, wr: int, pf: int, pr: int): bool = {
    val deb = (pf + pr) / 2
    val pass = (wf == 0) and (wr == 1) and (deb >= 5500)
    all {
      gdn_step_admitted' = gdn_step_admitted,
      gdn_beta_norm_sq_milli' = gdn_beta_norm_sq_milli,
      affine_homomorphism_exact' = affine_homomorphism_exact,
      bridge_bps' = bridge_bps,
      bridge_mode_micro' = bridge_mode_micro,
      par_sib_a_rope' = par_sib_a_rope,
      par_sib_b_rope' = par_sib_b_rope,
      judge_protocol' = proto,
      judge_same_url_as_sut' = same_url,
      judge_independent' = (proto == "deterministic-oracle" or not(same_url)),
      win_fwd' = wf,
      win_rev' = wr,
      debiased_prob_bp' = deb,
      judge_passed' = pass,
    }
  }

  action step = any {
    nondet bns = oneOf(Set(500, 1800, 2400))
    nondet s0 = oneOf(Set(-3, 0, 5))
    nondet m1 = oneOf(Set(1, 2))
    nondet ds1 = oneOf(Set(-2, 4))
    nondet m2 = oneOf(Set(1, 3))
    nondet ds2 = oneOf(Set(1, 5))
    actGdnStepAndCompose(bns, s0, m1, ds1, m2, ds2),

    nondet bps = oneOf(Set(250, 799, 800, 1200))
    nondet sp = oneOf(Set(128, 256))
    nondet sc = oneOf(Set(64, 128))
    actPlanBridgeAndRope(bps, sp, sc),

    nondet proto = oneOf(Set("kontinuum-decision-head", "openai-chat-json", "deterministic-oracle"))
    nondet same = oneOf(Set(false, true))
    nondet wf = oneOf(Set(0, 1))
    nondet wr = oneOf(Set(0, 1))
    nondet pf = oneOf(Set(4000, 8500))
    nondet pr = oneOf(Set(4000, 8300))
    actEvalPairedSwapJudge(proto, same, wf, wr, pf, pr),
  }

  val invGdnStableAndExact =
    (gdn_step_admitted implies (gdn_beta_norm_sq_milli >= 0 and gdn_beta_norm_sq_milli <= 2000))
    and affine_homomorphism_exact

  val invBridgeAndRope =
    (bridge_mode_micro implies bridge_bps < 800)
    and (par_sib_a_rope == par_sib_b_rope)

  val invPairedSwapBlocksBias =
    judge_passed implies (win_fwd == 0 and win_rev == 1 and debiased_prob_bp >= 5500)

  val invDecoupledIndependence =
    judge_independent == (judge_protocol == "deterministic-oracle" or not(judge_same_url_as_sut))

  val invAllPillar2AndJudgeSafe =
    invGdnStableAndExact and invBridgeAndRope and invPairedSwapBlocksBias and invDecoupledIndependence

  run pillar2AndBiasBlockTest =
    init
      .then(actGdnStepAndCompose(2400, 5, 2, 4, 3, 1))       // unstable step rejected!
      .then(actPlanBridgeAndRope(950, 128, 64))              // >= 8% falls back!
      .then(actEvalPairedSwapJudge("openai-chat-json", false, 0, 0, 9000, 9000)) // position bias blocked!
      .then(all {
        assert(invAllPillar2AndJudgeSafe),
        assert(not(gdn_step_admitted)),
        assert(not(bridge_mode_micro)),
        assert(not(judge_passed)),
        gdn_step_admitted' = gdn_step_admitted,
        gdn_beta_norm_sq_milli' = gdn_beta_norm_sq_milli,
        affine_homomorphism_exact' = affine_homomorphism_exact,
        bridge_bps' = bridge_bps,
        bridge_mode_micro' = bridge_mode_micro,
        par_sib_a_rope' = par_sib_a_rope,
        par_sib_b_rope' = par_sib_b_rope,
        judge_protocol' = judge_protocol,
        judge_same_url_as_sut' = judge_same_url_as_sut,
        judge_independent' = judge_independent,
        win_fwd' = win_fwd,
        win_rev' = win_rev,
        debiased_prob_bp' = debiased_prob_bp,
        judge_passed' = judge_passed,
      })
}
