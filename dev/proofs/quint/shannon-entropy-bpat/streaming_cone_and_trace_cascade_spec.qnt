// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Red-Blue Specification for:
//   1. Live Streaming Zero-Prompt Natural-Prose `M-Cone` Fork (`Lean Theorem 43` + `[RED-NEG 42]`)
//   2. Tool-Call & ANTLR4 Product-Type M-Cone Acyclic Stratification (`Lean Theorem 44` + `[RED-NEG 43]`)
//   3. Hierarchical Non-Prefix Relocatable Trace-JIT Cascade (`W_hi=6 -> W_lo=4`, `Lean Theorem 45` + `[RED-NEG 44]`)
//   4. POO `slot-observation` Reactive `O(blast_radius)` CEGAR Cone Preservation (`Lean Theorem 46`)

module streaming_cone_and_trace_cascade_spec {
  // ---- State 1: Live Zero-Prompt Natural-Prose M-Cone Fork ----
  var prompt_digest_before: int
  var prompt_digest_after: int
  var prompt_injected: bool
  var plan_llm_tokens: int
  var natural_headings: int
  var fork_active: bool
  var fork_lanes: int
  var has_recurrent: bool
  var observer_ok: bool

  // ---- State 2: Tool-Call & ANTLR4 Product-Type M-Cone DAG ----
  var product_slots: int
  var product_has_cycle: bool
  var product_dispatched: bool
  var product_gpu_syntax_tokens: int
  var product_eff_lanes: int
  var product_has_recurrent: bool

  // ---- State 3: Hierarchical Trace-JIT Cascade (`W=6 -> W=4`) ----
  var tj_hi6_hit: bool
  var tj_lo4_hit: bool
  var tj_maxwell_allow_lo4: bool
  var tj_chosen_tier: str        // "miss" | "hi6" | "lo4"
  var tj_target_tok: int
  var tj_committed_tok: int
  var tj_gossip_admitted: int
  var tj_gossip_rejected: int
  var tj_model_fp: int

  // ---- State 4: POO `slot-observation` CEGAR Blast Radius ----
  var po_total_slots: int
  var po_blast_radius: int
  var po_preserved_slots: int

  action init = all {
    prompt_digest_before' = 9001,
    prompt_digest_after' = 9001,
    prompt_injected' = false,
    plan_llm_tokens' = 0,
    natural_headings' = 0,
    fork_active' = false,
    fork_lanes' = 1,
    has_recurrent' = true,
    observer_ok' = true,

    product_slots' = 0,
    product_has_cycle' = false,
    product_dispatched' = false,
    product_gpu_syntax_tokens' = 0,
    product_eff_lanes' = 1,
    product_has_recurrent' = true,

    tj_hi6_hit' = false,
    tj_lo4_hit' = false,
    tj_maxwell_allow_lo4' = true,
    tj_chosen_tier' = "miss",
    tj_target_tok' = 42,
    tj_committed_tok' = 42,
    tj_gossip_admitted' = 0,
    tj_gossip_rejected' = 0,
    tj_model_fp' = 777001,

    po_total_slots' = 8,
    po_blast_radius' = 1,
    po_preserved_slots' = 7,
  }

  // ---- Pure Helpers ----
  pure def hw_lane_cap(rec: bool): int = if (rec) 8 else 16

  pure def clamp_lanes(w: int, rec: bool): int =
    if (w <= hw_lane_cap(rec)) w else hw_lane_cap(rec)

  pure def valid_gossip_frame(bytes: int, mfp: int, ffp: int, k: int, seal: bool, wlen: int): bool =
    bytes <= 256 and mfp == ffp and k >= 8 and seal and (wlen == 4 or wlen == 6)

  // ---- Safe Transitions ----
  action step_natural_fork(headings: int, rec: bool, obs_ok: bool): bool = {
    val can_fork = headings >= 2 and obs_ok and (prompt_digest_before == prompt_digest_after)
    val eff = if (can_fork) clamp_lanes(headings, rec) else 1
    all {
      headings >= 0, headings <= 24,
      prompt_digest_before' = prompt_digest_before,
      prompt_digest_after' = prompt_digest_before,
      prompt_injected' = false,
      plan_llm_tokens' = 0,
      natural_headings' = headings,
      has_recurrent' = rec,
      observer_ok' = obs_ok,
      fork_active' = can_fork,
      fork_lanes' = eff,
      product_slots' = product_slots, product_has_cycle' = product_has_cycle,
      product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens,
      product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent,
      tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit,
      tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier,
      tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok,
      tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
      tj_model_fp' = tj_model_fp,
      po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
      po_preserved_slots' = po_preserved_slots,
    }
  }

  action step_product_compile(slots: int, cyclic: bool, rec: bool): bool = {
    val dispatch = (not(cyclic)) and slots >= 2
    val eff = if (dispatch) clamp_lanes(slots, rec) else 1
    all {
      slots >= 0, slots <= 24,
      has_recurrent' = has_recurrent,
      product_slots' = slots,
      product_has_cycle' = cyclic,
      product_dispatched' = dispatch,
      product_gpu_syntax_tokens' = 0,
      product_eff_lanes' = eff,
      product_has_recurrent' = rec,
      prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after,
      prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens,
      natural_headings' = natural_headings, fork_active' = fork_active,
      fork_lanes' = fork_lanes, observer_ok' = observer_ok,
      tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit,
      tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier,
      tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok,
      tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
      tj_model_fp' = tj_model_fp,
      po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
      po_preserved_slots' = po_preserved_slots,
    }
  }

  action step_trace_cascade(hi6: bool, lo4: bool, allow_lo4: bool, target: int): bool = {
    val tier = if (hi6) "hi6" else if (allow_lo4 and lo4) "lo4" else "miss"
    all {
      target >= 0, target < 262144,
      tj_hi6_hit' = hi6,
      tj_lo4_hit' = lo4,
      tj_maxwell_allow_lo4' = allow_lo4,
      tj_chosen_tier' = tier,
      tj_target_tok' = target,
      // GPU frozen-target verification ALWAYS commits exact target (0-ULP!)
      tj_committed_tok' = target,
      tj_gossip_admitted' = tj_gossip_admitted,
      tj_gossip_rejected' = tj_gossip_rejected,
      tj_model_fp' = tj_model_fp,
      prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after,
      prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens,
      natural_headings' = natural_headings, fork_active' = fork_active,
      fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok,
      product_slots' = product_slots, product_has_cycle' = product_has_cycle,
      product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens,
      product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent,
      po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
      po_preserved_slots' = po_preserved_slots,
    }
  }

  action step_trace_gossip(bytes: int, ffp: int, k: int, seal: bool, wlen: int): bool = {
    val ok = valid_gossip_frame(bytes, tj_model_fp, ffp, k, seal, wlen)
    all {
      bytes >= 0, bytes <= 512, k >= 0, k <= 32,
      tj_gossip_admitted' = if (ok) tj_gossip_admitted + 1 else tj_gossip_admitted,
      tj_gossip_rejected' = if (ok) tj_gossip_rejected else tj_gossip_rejected + 1,
      tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit,
      tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier,
      tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok,
      tj_model_fp' = tj_model_fp,
      prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after,
      prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens,
      natural_headings' = natural_headings, fork_active' = fork_active,
      fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok,
      product_slots' = product_slots, product_has_cycle' = product_has_cycle,
      product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens,
      product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent,
      po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
      po_preserved_slots' = po_preserved_slots,
    }
  }

  action step_poo_cegar(tot: int, blast: int): bool = all {
    tot >= 2, tot <= 16, blast >= 1, blast <= tot,
    po_total_slots' = tot,
    po_blast_radius' = blast,
    po_preserved_slots' = tot - blast,
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after,
    prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens,
    natural_headings' = natural_headings, fork_active' = fork_active,
    fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok,
    product_slots' = product_slots, product_has_cycle' = product_has_cycle,
    product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens,
    product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent,
    tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit,
    tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier,
    tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok,
    tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
    tj_model_fp' = tj_model_fp,
  }

  // ---- Adversarial Mutants (Red-Team [NEG-CAUGHT]) ----
  action mutant_inject_prompt_for_fork = all {
    prompt_digest_before' = prompt_digest_before,
    prompt_digest_after' = prompt_digest_before + 1,
    prompt_injected' = true,
    plan_llm_tokens' = 24,
    natural_headings' = 4,
    fork_active' = true,
    fork_lanes' = 4,
    has_recurrent' = has_recurrent, observer_ok' = observer_ok,
    product_slots' = product_slots, product_has_cycle' = product_has_cycle,
    product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens,
    product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent,
    tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit,
    tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier,
    tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok,
    tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
    tj_model_fp' = tj_model_fp,
    po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
    po_preserved_slots' = po_preserved_slots,
  }

  action mutant_fork_singleton_paragraph = all {
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after,
    prompt_injected' = false, plan_llm_tokens' = 0,
    natural_headings' = 1,
    fork_active' = true,
    fork_lanes' = 2,
    has_recurrent' = has_recurrent, observer_ok' = observer_ok,
    product_slots' = product_slots, product_has_cycle' = product_has_cycle,
    product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens,
    product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent,
    tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit,
    tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier,
    tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok,
    tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
    tj_model_fp' = tj_model_fp,
    po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
    po_preserved_slots' = po_preserved_slots,
  }

  action mutant_dispatch_cyclic_tool_dag = all {
    product_slots' = 4,
    product_has_cycle' = true,
    product_dispatched' = true,
    product_gpu_syntax_tokens' = 0,
    product_eff_lanes' = 4,
    product_has_recurrent' = product_has_recurrent,
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after,
    prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens,
    natural_headings' = natural_headings, fork_active' = fork_active,
    fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok,
    tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit,
    tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier,
    tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok,
    tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
    tj_model_fp' = tj_model_fp,
    po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
    po_preserved_slots' = po_preserved_slots,
  }

  action mutant_lo4_shadows_hi6 = all {
    tj_hi6_hit' = true,
    tj_lo4_hit' = true,
    tj_maxwell_allow_lo4' = true,
    tj_chosen_tier' = "lo4",
    tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok,
    tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
    tj_model_fp' = tj_model_fp,
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after,
    prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens,
    natural_headings' = natural_headings, fork_active' = fork_active,
    fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok,
    product_slots' = product_slots, product_has_cycle' = product_has_cycle,
    product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens,
    product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent,
    po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
    po_preserved_slots' = po_preserved_slots,
  }

  action mutant_unverified_trace_splice = all {
    tj_hi6_hit' = false,
    tj_lo4_hit' = true,
    tj_maxwell_allow_lo4' = true,
    tj_chosen_tier' = "lo4",
    tj_target_tok' = 100,
    tj_committed_tok' = 101,
    tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
    tj_model_fp' = tj_model_fp,
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after,
    prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens,
    natural_headings' = natural_headings, fork_active' = fork_active,
    fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok,
    product_slots' = product_slots, product_has_cycle' = product_has_cycle,
    product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens,
    product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent,
    po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
    po_preserved_slots' = po_preserved_slots,
  }

  action step = any {
    nondet h = 0.to(20).oneOf()
    nondet r = Set(true, false).oneOf()
    nondet o = Set(true, false).oneOf()
    step_natural_fork(h, r, o),

    nondet s = 0.to(20).oneOf()
    nondet c = Set(true, false).oneOf()
    nondet r = Set(true, false).oneOf()
    step_product_compile(s, c, r),

    nondet h6 = Set(true, false).oneOf()
    nondet l4 = Set(true, false).oneOf()
    nondet al = Set(true, false).oneOf()
    nondet tg = Set(0, 42, 1024, 99999).oneOf()
    step_trace_cascade(h6, l4, al, tg),

    nondet nb = Set(120, 220, 300).oneOf()
    nondet fp = Set(777001, 999999).oneOf()
    nondet kk = Set(3, 8, 16).oneOf()
    nondet sl = Set(true, false).oneOf()
    nondet wl = Set(2, 4, 6).oneOf()
    step_trace_gossip(nb, fp, kk, sl, wl),

    nondet tt = 2.to(16).oneOf()
    nondet bl = 1.to(tt).oneOf()
    step_poo_cegar(tt, bl),
  }

  // ---- Safety Invariants ----
  val inv_zero_prompt_natural_fork =
    not(prompt_injected) and
    prompt_digest_before == prompt_digest_after and
    plan_llm_tokens == 0 and
    (natural_headings <= 1 implies (not(fork_active) and fork_lanes == 1)) and
    (fork_active implies (fork_lanes >= 2 and fork_lanes <= hw_lane_cap(has_recurrent) and observer_ok))

  val inv_product_dag_acyclic_and_zero_syntax =
    product_gpu_syntax_tokens == 0 and
    (product_has_cycle implies not(product_dispatched)) and
    (product_dispatched implies (product_eff_lanes >= 2 and product_eff_lanes <= hw_lane_cap(product_has_recurrent)))

  val inv_trace_cascade_specificity_and_zero_ulp =
    (tj_hi6_hit implies tj_chosen_tier == "hi6") and
    ((not(tj_hi6_hit) and not(tj_maxwell_allow_lo4)) implies tj_chosen_tier == "miss") and
    (tj_committed_tok == tj_target_tok)

  val inv_poo_cegar_blast_conservation =
    po_blast_radius >= 1 and
    po_blast_radius <= po_total_slots and
    po_blast_radius + po_preserved_slots == po_total_slots

  val safety_inv =
    inv_zero_prompt_natural_fork and
    inv_product_dag_acyclic_and_zero_syntax and
    inv_trace_cascade_specificity_and_zero_ulp and
    inv_poo_cegar_blast_conservation

  // ---- Positive & Red-Team [NEG-CAUGHT] Tests ----
  run posNaturalFork4AndSingletonFallbackTest =
    init.then(step_natural_fork(6, true, true))
        .then(all { assert(fork_active and fork_lanes == 6 and safety_inv), init })
        .then(step_natural_fork(1, true, true))
        .then(all { assert(not(fork_active) and fork_lanes == 1 and safety_inv), init })

  run posToolAndAntlr4ProductDagTest =
    init.then(step_product_compile(12, false, false))
        .then(all { assert(product_dispatched and product_eff_lanes == 12 and safety_inv), init })
        .then(step_product_compile(4, true, true))
        .then(all { assert(not(product_dispatched) and safety_inv), init })

  run posTraceCascadeAndGossipTest =
    init.then(step_trace_cascade(true, true, true, 512))
        .then(all { assert(tj_chosen_tier == "hi6" and tj_committed_tok == 512 and safety_inv), init })
        .then(step_trace_cascade(false, true, true, 777))
        .then(all { assert(tj_chosen_tier == "lo4" and tj_committed_tok == 777 and safety_inv), init })
        .then(step_trace_cascade(false, true, false, 888))
        .then(all { assert(tj_chosen_tier == "miss" and safety_inv), init })
        .then(step_trace_gossip(180, 777001, 8, true, 4))
        .then(all { assert(tj_gossip_admitted == 1 and safety_inv), init })

  run neg42aPromptInjectionCaughtTest =
    init.then(mutant_inject_prompt_for_fork)
        .then(all { assert(not(inv_zero_prompt_natural_fork)), init })

  run neg42bSingletonParagraphForkCaughtTest =
    init.then(mutant_fork_singleton_paragraph)
        .then(all { assert(not(inv_zero_prompt_natural_fork)), init })

  run neg43CyclicToolDagCaughtTest =
    init.then(mutant_dispatch_cyclic_tool_dag)
        .then(all { assert(not(inv_product_dag_acyclic_and_zero_syntax)), init })

  run neg44aLo4ShadowsHi6CaughtTest =
    init.then(mutant_lo4_shadows_hi6)
        .then(all { assert(not(inv_trace_cascade_specificity_and_zero_ulp)), init })

  run neg44bUnverifiedSpliceCaughtTest =
    init.then(mutant_unverified_trace_splice)
        .then(all { assert(not(inv_trace_cascade_specificity_and_zero_ulp)), init })

  run neg44cAlienGossipRejectedTest =
    init.then(step_trace_gossip(180, 999999, 16, true, 4))
        .then(step_trace_gossip(180, 777001, 4, true, 4))
        .then(step_trace_gossip(300, 777001, 16, true, 4))
        .then(step_trace_gossip(180, 777001, 16, true, 2))
        .then(all { assert(tj_gossip_admitted == 0 and tj_gossip_rejected == 4 and safety_inv), init })
}
