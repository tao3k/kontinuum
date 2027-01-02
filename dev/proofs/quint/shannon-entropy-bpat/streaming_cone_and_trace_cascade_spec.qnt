// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/StreamingConeTraceCascadeSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module streaming_cone_and_trace_cascade_base {
  var prompt_digest_before: int
  var prompt_digest_after: int
  var prompt_injected: bool
  var plan_llm_tokens: int
  var natural_headings: int
  var fork_active: bool
  var fork_lanes: int
  var has_recurrent: bool
  var observer_ok: bool
  var product_slots: int
  var product_has_cycle: bool
  var product_dispatched: bool
  var product_gpu_syntax_tokens: int
  var product_eff_lanes: int
  var product_has_recurrent: bool
  var tj_hi6_hit: bool
  var tj_lo4_hit: bool
  var tj_maxwell_allow_lo4: bool
  var tj_chosen_tier: str
  var tj_target_tok: int
  var tj_committed_tok: int
  var tj_gossip_admitted: int
  var tj_gossip_rejected: int
  var tj_model_fp: int
  var po_total_slots: int
  var po_blast_radius: int
  var po_preserved_slots: int

  pure def hw_lane_cap(rec: bool): int =
    (if (rec) 8 else 16)

  pure def clamp_lanes(w: int, rec: bool): int =
    (if ((w <= hw_lane_cap(rec))) w else hw_lane_cap(rec))

  pure def valid_gossip_frame(bytes: int, mfp: int, ffp: int, k: int, seal: bool, wlen: int): bool =
    and {
    (bytes <= 256),
    (mfp == ffp),
    (k >= 8),
    seal,
    ((wlen == 4) or (wlen == 6))
  }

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

  action step_natural_fork(headings: int, rec: bool, obs_ok: bool): bool = {
    val can_fork = and {
    (headings >= 2),
    obs_ok,
    (prompt_digest_before == prompt_digest_after)
  }
    val eff = (if (can_fork) clamp_lanes(headings, rec) else 1)
    all {
      (headings >= 0),
      (headings <= 24),
      prompt_digest_after' = prompt_digest_before,
      prompt_injected' = false,
      plan_llm_tokens' = 0,
      natural_headings' = headings,
      has_recurrent' = rec,
      observer_ok' = obs_ok,
      fork_active' = can_fork,
      fork_lanes' = eff,
      prompt_digest_before' = prompt_digest_before, product_slots' = product_slots, product_has_cycle' = product_has_cycle, product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens, product_eff_lanes' = product_eff_lanes,
      product_has_recurrent' = product_has_recurrent, tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit, tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier, tj_target_tok' = tj_target_tok,
      tj_committed_tok' = tj_committed_tok, tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected, tj_model_fp' = tj_model_fp, po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
      po_preserved_slots' = po_preserved_slots,
    }
  }

  action mutant_inject_prompt_for_fork: bool = all {
    prompt_digest_after' = (prompt_digest_before + 1),
    prompt_injected' = true,
    plan_llm_tokens' = 24,
    natural_headings' = 4,
    fork_active' = true,
    fork_lanes' = 4,
    prompt_digest_before' = prompt_digest_before, has_recurrent' = has_recurrent, observer_ok' = observer_ok, product_slots' = product_slots, product_has_cycle' = product_has_cycle, product_dispatched' = product_dispatched,
    product_gpu_syntax_tokens' = product_gpu_syntax_tokens, product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent, tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit, tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4,
    tj_chosen_tier' = tj_chosen_tier, tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok, tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected, tj_model_fp' = tj_model_fp,
    po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius, po_preserved_slots' = po_preserved_slots,
  }

  action mutant_fork_singleton_paragraph: bool = all {
    prompt_injected' = false,
    plan_llm_tokens' = 0,
    natural_headings' = 1,
    fork_active' = true,
    fork_lanes' = 2,
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after, has_recurrent' = has_recurrent, observer_ok' = observer_ok, product_slots' = product_slots, product_has_cycle' = product_has_cycle,
    product_dispatched' = product_dispatched, product_gpu_syntax_tokens' = product_gpu_syntax_tokens, product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent, tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit,
    tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier, tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok, tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
    tj_model_fp' = tj_model_fp, po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius, po_preserved_slots' = po_preserved_slots,
  }

  action step_product_compile(slots: int, cyclic: bool, rec: bool): bool = {
    val dispatch = (not(cyclic) and (slots >= 2))
    val eff = (if (dispatch) clamp_lanes(slots, rec) else 1)
    all {
      (slots >= 0),
      (slots <= 24),
      product_slots' = slots,
      product_has_cycle' = cyclic,
      product_dispatched' = dispatch,
      product_gpu_syntax_tokens' = 0,
      product_eff_lanes' = eff,
      product_has_recurrent' = rec,
      prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after, prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens, natural_headings' = natural_headings, fork_active' = fork_active,
      fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok, tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit, tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4,
      tj_chosen_tier' = tj_chosen_tier, tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok, tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected, tj_model_fp' = tj_model_fp,
      po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius, po_preserved_slots' = po_preserved_slots,
    }
  }

  action mutant_dispatch_cyclic_tool_dag: bool = all {
    product_slots' = 4,
    product_has_cycle' = true,
    product_dispatched' = true,
    product_gpu_syntax_tokens' = 0,
    product_eff_lanes' = 4,
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after, prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens, natural_headings' = natural_headings, fork_active' = fork_active,
    fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok, product_has_recurrent' = product_has_recurrent, tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit,
    tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4, tj_chosen_tier' = tj_chosen_tier, tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok, tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected,
    tj_model_fp' = tj_model_fp, po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius, po_preserved_slots' = po_preserved_slots,
  }

  action step_trace_cascade(hi6: bool, lo4: bool, allow_lo4: bool, target: int): bool = {
    val tier = (if (hi6) "hi6" else (if ((allow_lo4 and lo4)) "lo4" else "miss"))
    all {
      (target >= 0),
      (target < 262144),
      tj_hi6_hit' = hi6,
      tj_lo4_hit' = lo4,
      tj_maxwell_allow_lo4' = allow_lo4,
      tj_chosen_tier' = tier,
      tj_target_tok' = target,
      tj_committed_tok' = target,
      prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after, prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens, natural_headings' = natural_headings, fork_active' = fork_active,
      fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok, product_slots' = product_slots, product_has_cycle' = product_has_cycle, product_dispatched' = product_dispatched,
      product_gpu_syntax_tokens' = product_gpu_syntax_tokens, product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent, tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected, tj_model_fp' = tj_model_fp,
      po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius, po_preserved_slots' = po_preserved_slots,
    }
  }

  action step_trace_gossip(bytes: int, ffp: int, k: int, seal: bool, wlen: int): bool = {
    val ok = valid_gossip_frame(bytes, tj_model_fp, ffp, k, seal, wlen)
    all {
      (bytes >= 0),
      (bytes <= 512),
      (k >= 0),
      (k <= 32),
      tj_gossip_admitted' = (if (ok) (tj_gossip_admitted + 1) else tj_gossip_admitted),
      tj_gossip_rejected' = (if (ok) tj_gossip_rejected else (tj_gossip_rejected + 1)),
      prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after, prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens, natural_headings' = natural_headings, fork_active' = fork_active,
      fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok, product_slots' = product_slots, product_has_cycle' = product_has_cycle, product_dispatched' = product_dispatched,
      product_gpu_syntax_tokens' = product_gpu_syntax_tokens, product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent, tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit, tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4,
      tj_chosen_tier' = tj_chosen_tier, tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok, tj_model_fp' = tj_model_fp, po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius,
      po_preserved_slots' = po_preserved_slots,
    }
  }

  action mutant_lo4_shadows_hi6: bool = all {
    tj_hi6_hit' = true,
    tj_lo4_hit' = true,
    tj_maxwell_allow_lo4' = true,
    tj_chosen_tier' = "lo4",
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after, prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens, natural_headings' = natural_headings, fork_active' = fork_active,
    fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok, product_slots' = product_slots, product_has_cycle' = product_has_cycle, product_dispatched' = product_dispatched,
    product_gpu_syntax_tokens' = product_gpu_syntax_tokens, product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent, tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok, tj_gossip_admitted' = tj_gossip_admitted,
    tj_gossip_rejected' = tj_gossip_rejected, tj_model_fp' = tj_model_fp, po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius, po_preserved_slots' = po_preserved_slots,
  }

  action mutant_unverified_trace_splice: bool = all {
    tj_hi6_hit' = false,
    tj_lo4_hit' = true,
    tj_maxwell_allow_lo4' = true,
    tj_chosen_tier' = "lo4",
    tj_target_tok' = 100,
    tj_committed_tok' = 101,
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after, prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens, natural_headings' = natural_headings, fork_active' = fork_active,
    fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok, product_slots' = product_slots, product_has_cycle' = product_has_cycle, product_dispatched' = product_dispatched,
    product_gpu_syntax_tokens' = product_gpu_syntax_tokens, product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent, tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected, tj_model_fp' = tj_model_fp,
    po_total_slots' = po_total_slots, po_blast_radius' = po_blast_radius, po_preserved_slots' = po_preserved_slots,
  }

  action step_poo_cegar(tot: int, blast: int): bool = all {
    (tot >= 2),
    (tot <= 16),
    (blast >= 1),
    (blast <= tot),
    po_total_slots' = tot,
    po_blast_radius' = blast,
    po_preserved_slots' = (tot - blast),
    prompt_digest_before' = prompt_digest_before, prompt_digest_after' = prompt_digest_after, prompt_injected' = prompt_injected, plan_llm_tokens' = plan_llm_tokens, natural_headings' = natural_headings, fork_active' = fork_active,
    fork_lanes' = fork_lanes, has_recurrent' = has_recurrent, observer_ok' = observer_ok, product_slots' = product_slots, product_has_cycle' = product_has_cycle, product_dispatched' = product_dispatched,
    product_gpu_syntax_tokens' = product_gpu_syntax_tokens, product_eff_lanes' = product_eff_lanes, product_has_recurrent' = product_has_recurrent, tj_hi6_hit' = tj_hi6_hit, tj_lo4_hit' = tj_lo4_hit, tj_maxwell_allow_lo4' = tj_maxwell_allow_lo4,
    tj_chosen_tier' = tj_chosen_tier, tj_target_tok' = tj_target_tok, tj_committed_tok' = tj_committed_tok, tj_gossip_admitted' = tj_gossip_admitted, tj_gossip_rejected' = tj_gossip_rejected, tj_model_fp' = tj_model_fp,
  }

  action baseStep = any {
    {
      nondet headings = oneOf(0.to(20))
      nondet rec = oneOf(Set(true, false))
      nondet obs_ok = oneOf(Set(true, false))
      step_natural_fork(headings, rec, obs_ok)
    },
    {
      nondet slots = oneOf(0.to(20))
      nondet cyclic = oneOf(Set(true, false))
      nondet rec = oneOf(Set(true, false))
      step_product_compile(slots, cyclic, rec)
    },
    {
      nondet hi6 = oneOf(Set(true, false))
      nondet lo4 = oneOf(Set(true, false))
      nondet allow_lo4 = oneOf(Set(true, false))
      nondet target = oneOf(Set(0, 42, 1024, 99999))
      step_trace_cascade(hi6, lo4, allow_lo4, target)
    },
    {
      nondet bytes = oneOf(Set(120, 220, 300))
      nondet ffp = oneOf(Set(777001, 999999))
      nondet k = oneOf(Set(3, 8, 16))
      nondet seal = oneOf(Set(true, false))
      nondet wlen = oneOf(Set(2, 4, 6))
      step_trace_gossip(bytes, ffp, k, seal, wlen)
    },
    {
      nondet tot = oneOf(2.to(16))
      nondet blast = oneOf(1.to(tot))
      step_poo_cegar(tot, blast)
    },
  }

  val inv_zero_prompt_natural_fork = and {
    not(prompt_injected),
    (prompt_digest_before == prompt_digest_after),
    (plan_llm_tokens == 0),
    ((natural_headings <= 1) implies (not(fork_active) and (fork_lanes == 1))),
    (fork_active implies and {
    (fork_lanes >= 2),
    (fork_lanes <= hw_lane_cap(has_recurrent)),
    observer_ok
  })
  }
  val inv_product_dag_acyclic_and_zero_syntax = and {
    (product_gpu_syntax_tokens == 0),
    (product_has_cycle implies not(product_dispatched)),
    (product_dispatched implies ((product_eff_lanes >= 2) and (product_eff_lanes <= hw_lane_cap(product_has_recurrent))))
  }
  val inv_trace_cascade_specificity_and_zero_ulp = and {
    (tj_hi6_hit implies (tj_chosen_tier == "hi6")),
    ((not(tj_hi6_hit) and not(tj_maxwell_allow_lo4)) implies (tj_chosen_tier == "miss")),
    (tj_committed_tok == tj_target_tok)
  }
  val inv_poo_cegar_blast_conservation = and {
    (po_blast_radius >= 1),
    (po_blast_radius <= po_total_slots),
    ((po_blast_radius + po_preserved_slots) == po_total_slots)
  }

  val invAll = all {
    inv_zero_prompt_natural_fork,
    inv_product_dag_acyclic_and_zero_syntax,
    inv_trace_cascade_specificity_and_zero_ulp,
    inv_poo_cegar_blast_conservation,
  }
}

module streaming_cone_and_trace_cascade_spec {
  import streaming_cone_and_trace_cascade_base.*
  export streaming_cone_and_trace_cascade_base.*

  action step = baseStep

  run posNaturalFork4AndSingletonFallbackTest =
    init
      .then(step_natural_fork(6, true, true))
      .expect(and {
    fork_active,
    (fork_lanes == 6),
    invAll
  })
      .then(step_natural_fork(1, true, true))
      .expect(and {
    not(fork_active),
    (fork_lanes == 1),
    invAll
  })

  run posToolAndAntlr4ProductDagTest =
    init
      .then(step_product_compile(12, false, false))
      .expect(and {
    product_dispatched,
    (product_eff_lanes == 12),
    invAll
  })
      .then(step_product_compile(4, true, true))
      .expect(and {
    not(product_dispatched),
    invAll
  })

  run posTraceCascadeAndGossipTest =
    init
      .then(step_trace_cascade(true, true, true, 512))
      .expect(and {
    (tj_chosen_tier == "hi6"),
    (tj_committed_tok == 512),
    invAll
  })
      .then(step_trace_cascade(false, true, true, 777))
      .expect(and {
    (tj_chosen_tier == "lo4"),
    (tj_committed_tok == 777),
    invAll
  })
      .then(step_trace_cascade(false, true, false, 888))
      .expect(and {
    (tj_chosen_tier == "miss"),
    invAll
  })
      .then(step_trace_gossip(180, 777001, 8, true, 4))
      .expect(and {
    (tj_gossip_admitted == 1),
    invAll
  })

  run neg42aPromptInjectionCaughtTest =
    init
      .then(mutant_inject_prompt_for_fork)
      .expect(not(inv_zero_prompt_natural_fork))

  run neg42bSingletonParagraphForkCaughtTest =
    init
      .then(mutant_fork_singleton_paragraph)
      .expect(not(inv_zero_prompt_natural_fork))

  run neg43CyclicToolDagCaughtTest =
    init
      .then(mutant_dispatch_cyclic_tool_dag)
      .expect(not(inv_product_dag_acyclic_and_zero_syntax))

  run neg44aLo4ShadowsHi6CaughtTest =
    init
      .then(mutant_lo4_shadows_hi6)
      .expect(not(inv_trace_cascade_specificity_and_zero_ulp))

  run neg44bUnverifiedSpliceCaughtTest =
    init
      .then(mutant_unverified_trace_splice)
      .expect(not(inv_trace_cascade_specificity_and_zero_ulp))

  run neg44cAlienGossipRejectedTest =
    init
      .then(step_trace_gossip(180, 999999, 16, true, 4))
      .then(step_trace_gossip(180, 777001, 4, true, 4))
      .then(step_trace_gossip(300, 777001, 16, true, 4))
      .then(step_trace_gossip(180, 777001, 16, true, 2))
      .expect(and {
    (tj_gossip_admitted == 0),
    (tj_gossip_rejected == 4),
    invAll
  })
}

module neg1_inject_prompt_for_fork {
  import streaming_cone_and_trace_cascade_base.*

  action step = any {
    baseStep,
    mutant_inject_prompt_for_fork,
  }
}

module neg2_fork_singleton_paragraph {
  import streaming_cone_and_trace_cascade_base.*

  action step = any {
    baseStep,
    mutant_fork_singleton_paragraph,
  }
}

module neg3_dispatch_cyclic_tool_dag {
  import streaming_cone_and_trace_cascade_base.*

  action step = any {
    baseStep,
    mutant_dispatch_cyclic_tool_dag,
  }
}

module neg4_lo4_shadows_hi6 {
  import streaming_cone_and_trace_cascade_base.*

  action step = any {
    baseStep,
    mutant_lo4_shadows_hi6,
  }
}

module neg5_unverified_trace_splice {
  import streaming_cone_and_trace_cascade_base.*

  action step = any {
    baseStep,
    mutant_unverified_trace_splice,
  }
}
