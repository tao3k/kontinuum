// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Red-Blue Specification for:
//   1. Zero-Prompt-Injection Algebraic Product-Type Schema `M-Cone` Compiler (`Lean Theorem 39`)
//   2. Per-Row MoE Causal-Cone Zero-Drop Certification & KV Exactness (`Lean Theorem 40` + `[RED-NEG 41]`)
//   3. C4 Rewriter Stack Orthogonality & Single-CB Batched `Super32` Maxwell Gate (`Lean Theorem 41`)
//   4. Two-Tier Inter-Wave `x-depends-on` DAG Context Handoff & Boundary `O(blast_radius)` CEGAR (`Lean Theorem 42`)

module schema_mcone_and_moe_causal_spec {
  // ---- State Machine: Zero-Prompt Algebraic Schema M-Cone Compiler ----
  var has_recurrent: bool
  var schema_fields: int
  var eff_lanes: int
  var fallback_b1: bool
  var prompt_injected: bool
  var plan_tokens: int
  var plan_ms: int
  var extra_weight_bytes: int
  var mcone_ms: int
  var serial_1d_ms: int
  var mcone_toks: int
  var maxwell_net_gain: bool

  // ---- State Machine: Per-Row Causal-Cone Zero-Drop MoE Certification ----
  // Fixed 4-node tree: 0 (root), 1 (parent 0), 2 (parent 1), 3 (parent 0)
  var drops_row: int -> int
  var parent_of: int -> int
  var committed_rows: Set[int]
  var kv_exact_rows: Set[int]

  // ---- State Machine: C4 Rewriter Stack & Single-CB Super32 Gate ----
  var active_batch: int
  var super32_intercepted_mcone: bool
  var pvm_intercepted_mcone: bool
  var super32_sync_cbs_per_step: int
  var super32_tape_invalidated_on_swa_wrap: bool

  // ---- State Machine: Two-Tier Inter-Wave DAG Handoff & Boundary CEGAR (Thm 42) ----
  var wave0_solved: Set[int]
  var handoff_injected_deps: Set[int]
  var cegar_rewinds: int
  var cegar_max_rewinds: int
  var cegar_recomputed: Set[int]
  var cegar_preserved: Set[int]

  pure def hwCap(rec: bool): int =
    if (rec) 8 else 16

  pure def coneZeroDrop(d: int -> int, b: int): bool =
    if (b == 0) d.get(0) == 0
    else if (b == 1) d.get(0) == 0 and d.get(1) == 0
    else if (b == 2) d.get(0) == 0 and d.get(1) == 0 and d.get(2) == 0
    else d.get(0) == 0 and d.get(3) == 0

  action init = all {
    has_recurrent' = true,
    schema_fields' = 0,
    eff_lanes' = 1,
    fallback_b1' = true,
    prompt_injected' = false,
    plan_tokens' = 0,
    plan_ms' = 0,
    extra_weight_bytes' = 0,
    mcone_ms' = 0,
    serial_1d_ms' = 0,
    mcone_toks' = 0,
    maxwell_net_gain' = false,
    drops_row' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    parent_of' = Map(0 -> -1, 1 -> 0, 2 -> 1, 3 -> 0),
    committed_rows' = Set(0),
    kv_exact_rows' = Set(0),
    active_batch' = 1,
    super32_intercepted_mcone' = false,
    pvm_intercepted_mcone' = false,
    super32_sync_cbs_per_step' = 0,
    super32_tape_invalidated_on_swa_wrap' = false,
    wave0_solved' = Set(),
    handoff_injected_deps' = Set(),
    cegar_rewinds' = 0,
    cegar_max_rewinds' = 2,
    cegar_recomputed' = Set(),
    cegar_preserved' = Set(),
  }

  // Action 1: Zero-Prompt Algebraic Schema -> Temporal Causality -> M-Cone Execution
  action compileAndExecuteSchemaMcone(rec: bool, nFields: int, mcMs: int, ref1dMs: int, mcToks: int): bool = {
    val cap = hwCap(rec)
    val fb = nFields <= 1
    val lanes = if (fb) 1 else (if (nFields <= cap) nFields else cap)
    all {
      nFields >= 0, nFields <= 24,
      mcMs >= 0, ref1dMs >= 1, mcToks >= 0,
      has_recurrent' = rec,
      schema_fields' = nFields,
      fallback_b1' = fb,
      eff_lanes' = lanes,
      prompt_injected' = false,
      plan_tokens' = 0,
      plan_ms' = 0,
      extra_weight_bytes' = 0,
      mcone_ms' = mcMs,
      serial_1d_ms' = ref1dMs,
      mcone_toks' = mcToks,
      maxwell_net_gain' = (not(fb) and (mcMs < ref1dMs) and (mcToks > 0)),
      active_batch' = lanes,
      super32_intercepted_mcone' = false,
      pvm_intercepted_mcone' = false,
      super32_sync_cbs_per_step' = 0,
      super32_tape_invalidated_on_swa_wrap' = false,
      drops_row' = drops_row,
      parent_of' = parent_of,
      committed_rows' = committed_rows,
      kv_exact_rows' = kv_exact_rows,
      wave0_solved' = wave0_solved,
      handoff_injected_deps' = handoff_injected_deps,
      cegar_rewinds' = cegar_rewinds,
      cegar_max_rewinds' = cegar_max_rewinds,
      cegar_recomputed' = cegar_recomputed,
      cegar_preserved' = cegar_preserved,
    }
  }

  // Action 2: Safe Causal-Cone Zero-Drop MoE Wave Commit (Lean Theorem 40)
  action runSafeMoeConfinedWave(d1: int, d2: int, d3: int): bool = {
    val dMap = Map(0 -> 0, 1 -> d1, 2 -> d2, 3 -> d3)
    val exactSet = Set(0, 1, 2, 3).filter(b => coneZeroDrop(dMap, b))
    all {
      d1 >= 0, d2 >= 0, d3 >= 0,
      drops_row' = dMap,
      kv_exact_rows' = exactSet,
      committed_rows' = exactSet,
      parent_of' = parent_of,
      has_recurrent' = has_recurrent,
      schema_fields' = schema_fields,
      eff_lanes' = eff_lanes,
      fallback_b1' = fallback_b1,
      prompt_injected' = prompt_injected,
      plan_tokens' = plan_tokens,
      plan_ms' = plan_ms,
      extra_weight_bytes' = extra_weight_bytes,
      mcone_ms' = mcone_ms,
      serial_1d_ms' = serial_1d_ms,
      mcone_toks' = mcone_toks,
      maxwell_net_gain' = maxwell_net_gain,
      active_batch' = active_batch,
      super32_intercepted_mcone' = super32_intercepted_mcone,
      pvm_intercepted_mcone' = pvm_intercepted_mcone,
      super32_sync_cbs_per_step' = super32_sync_cbs_per_step,
      super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
      wave0_solved' = wave0_solved,
      handoff_injected_deps' = handoff_injected_deps,
      cegar_rewinds' = cegar_rewinds,
      cegar_max_rewinds' = cegar_max_rewinds,
      cegar_recomputed' = cegar_recomputed,
      cegar_preserved' = cegar_preserved,
    }
  }

  // Action 3: Safe Single-CB Batched Super32 Decode Step (Lean Theorem 41)
  action runSuper32BatchedSync(seqLen: int, minCtx: int, activeUnwrapped: int, dirtyLayers: int): bool = {
    val syncCbs = if (seqLen < minCtx or dirtyLayers == 0 or activeUnwrapped == 0) 0 else 1
    all {
      seqLen >= 1, minCtx >= 1, activeUnwrapped >= 0, dirtyLayers >= 0,
      active_batch' = 1,
      super32_intercepted_mcone' = false,
      pvm_intercepted_mcone' = false,
      super32_sync_cbs_per_step' = syncCbs,
      super32_tape_invalidated_on_swa_wrap' = false,
      has_recurrent' = has_recurrent,
      schema_fields' = schema_fields,
      eff_lanes' = eff_lanes,
      fallback_b1' = fallback_b1,
      prompt_injected' = prompt_injected,
      plan_tokens' = plan_tokens,
      plan_ms' = plan_ms,
      extra_weight_bytes' = extra_weight_bytes,
      mcone_ms' = mcone_ms,
      serial_1d_ms' = serial_1d_ms,
      mcone_toks' = mcone_toks,
      maxwell_net_gain' = maxwell_net_gain,
      drops_row' = drops_row,
      parent_of' = parent_of,
      committed_rows' = committed_rows,
      kv_exact_rows' = kv_exact_rows,
      wave0_solved' = wave0_solved,
      handoff_injected_deps' = handoff_injected_deps,
      cegar_rewinds' = cegar_rewinds,
      cegar_max_rewinds' = cegar_max_rewinds,
      cegar_recomputed' = cegar_recomputed,
      cegar_preserved' = cegar_preserved,
    }
  }

  // Action 4: Safe Two-Tier Inter-Wave DAG Context Handoff + Boundary CEGAR (Theorem 42)
  action runTwoTierWaveAndBoundaryCegar(culpritOpt: int): bool = {
    val allW0 = Set(1, 2, 3, 4)
    val hasCulprit = culpritOpt >= 1 and culpritOpt <= 4 and cegar_rewinds < cegar_max_rewinds
    val recomputed = if (hasCulprit) Set(culpritOpt) else Set()
    val preserved = allW0.exclude(recomputed)
    all {
      culpritOpt >= 0, culpritOpt <= 4,
      wave0_solved' = allW0,
      handoff_injected_deps' = allW0,
      cegar_rewinds' = if (hasCulprit) cegar_rewinds + 1 else cegar_rewinds,
      cegar_max_rewinds' = cegar_max_rewinds,
      cegar_recomputed' = recomputed,
      cegar_preserved' = preserved,
      has_recurrent' = has_recurrent,
      schema_fields' = schema_fields,
      eff_lanes' = eff_lanes,
      fallback_b1' = fallback_b1,
      prompt_injected' = prompt_injected,
      plan_tokens' = plan_tokens,
      plan_ms' = plan_ms,
      extra_weight_bytes' = extra_weight_bytes,
      mcone_ms' = mcone_ms,
      serial_1d_ms' = serial_1d_ms,
      mcone_toks' = mcone_toks,
      maxwell_net_gain' = maxwell_net_gain,
      drops_row' = drops_row,
      parent_of' = parent_of,
      committed_rows' = committed_rows,
      kv_exact_rows' = kv_exact_rows,
      active_batch' = active_batch,
      super32_intercepted_mcone' = super32_intercepted_mcone,
      pvm_intercepted_mcone' = pvm_intercepted_mcone,
      super32_sync_cbs_per_step' = super32_sync_cbs_per_step,
      super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
    }
  }

  action step = any {
    nondet rec = oneOf(Set(true, false))
    nondet w = oneOf(Set(0, 1, 2, 4, 8, 12, 16, 20))
    nondet mc = oneOf(Set(1200, 2690, 6600))
    nondet rf = oneOf(Set(10240, 22416))
    compileAndExecuteSchemaMcone(rec, w, mc, rf, 512),

    nondet d1 = oneOf(Set(0, 1, 200))
    nondet d2 = oneOf(Set(0, 1, 199))
    nondet d3 = oneOf(Set(0, 1, 209))
    runSafeMoeConfinedWave(d1, d2, d3),

    nondet sl = oneOf(Set(256, 512, 1024, 2048, 4096))
    nondet au = oneOf(Set(0, 5, 30))
    nondet dl = oneOf(Set(0, 5, 30))
    runSuper32BatchedSync(sl, 1024, au, dl),

    nondet culp = oneOf(Set(0, 1, 2, 3, 4))
    runTwoTierWaveAndBoundaryCegar(culp),
  }

  // ---- Safety Invariants (Invariants 28-32) ----

  // Invariant 28: Zero prompt injection + zero Stage-1 LLM tax + zero external weights + UMA lane cap
  val inv_28_zero_prompt_schema_mcone_bounds: bool = all {
    not(prompt_injected),
    plan_tokens == 0,
    plan_ms == 0,
    extra_weight_bytes == 0,
    eff_lanes >= 1,
    eff_lanes <= hwCap(has_recurrent),
    (schema_fields <= 1) implies (fallback_b1 and eff_lanes == 1),
    (schema_fields >= 2) implies (not(fallback_b1) and eff_lanes >= 2),
  }

  // Invariant 29: Maxwell's Demon Net-Gain honesty (never claims gain unless zero-prompt & < 1D serial)
  val inv_29_maxwell_net_gain_honest: bool =
    maxwell_net_gain implies (not(fallback_b1) and not(prompt_injected) and plan_ms == 0 and mcone_ms < serial_1d_ms)

  // Invariant 30: Causal-Cone Zero-Drop MoE KV Exactness (no committed row has dropped ancestor/self!)
  val inv_30_moe_causal_cone_kv_exact: bool = all {
    drops_row.get(0) == 0,
    committed_rows.forall(b => coneZeroDrop(drops_row, b)),
    committed_rows.subseteq(kv_exact_rows),
  }

  // Invariant 31: C4 Rewriter Stack orthogonality & Single-CB Super32 Maxwell Gate
  val inv_31_c4_stack_and_super32_single_cb_gate: bool = all {
    (active_batch >= 2) implies (not(super32_intercepted_mcone) and not(pvm_intercepted_mcone)),
    super32_sync_cbs_per_step <= 1,
    not(super32_tape_invalidated_on_swa_wrap),
  }

  // Invariant 32: Inter-Wave DAG Context Handoff causality & Boundary CEGAR O(blast_radius) preservation
  val inv_32_interwave_handoff_and_cegar_blast: bool = all {
    handoff_injected_deps.subseteq(wave0_solved),
    cegar_rewinds <= cegar_max_rewinds,
    cegar_recomputed.intersect(cegar_preserved) == Set(),
    (cegar_recomputed != Set()) implies (cegar_preserved.size() >= 1 and cegar_recomputed.size() < wave0_solved.size()),
  }

  val all_invariants: bool = all {
    inv_28_zero_prompt_schema_mcone_bounds,
    inv_29_maxwell_net_gain_honest,
    inv_30_moe_causal_cone_kv_exact,
    inv_31_c4_stack_and_super32_single_cb_gate,
    inv_32_interwave_handoff_and_cegar_blast,
  }

  // ---- Positive Witness Runs ----
  run pos_openjev_w8_schema_mcone_test = {
    init
      .then(compileAndExecuteSchemaMcone(true, 8, 2690, 10240, 512))
      .then(all {
        assert(all_invariants),
        assert(not(prompt_injected)),
        assert(plan_tokens == 0 and plan_ms == 0),
        assert(eff_lanes == 8 and maxwell_net_gain),
        init,
      })
  }

  run pos_gemma4_w16_and_singleton_fallback_test = {
    init
      .then(compileAndExecuteSchemaMcone(false, 16, 6600, 22416, 1024))
      .then(all {
        assert(all_invariants),
        assert(eff_lanes == 16 and maxwell_net_gain),
        compileAndExecuteSchemaMcone(false, 1, 1000, 1000, 50),
      })
      .then(all {
        assert(all_invariants),
        assert(fallback_b1 and eff_lanes == 1),
        init,
      })
  }

  run pos_moe_causal_cone_and_super32_single_cb_test = {
    init
      .then(runSafeMoeConfinedWave(0, 200, 0))
      .then(all {
        assert(all_invariants),
        assert(committed_rows == Set(0, 1, 3)),
        runSafeMoeConfinedWave(1, 0, 0),
      })
      .then(all {
        assert(all_invariants),
        assert(committed_rows == Set(0, 3)),
        runSuper32BatchedSync(512, 1024, 30, 30),
      })
      .then(all {
        assert(all_invariants),
        assert(super32_sync_cbs_per_step == 0),
        runSuper32BatchedSync(2048, 1024, 5, 5),
      })
      .then(all {
        assert(all_invariants),
        assert(super32_sync_cbs_per_step == 1),
        init,
      })
  }

  // ---- Red-Team Negative Mutants [NEG-CAUGHT 1..8] ----

  // [NEG-CAUGHT 1]: Injecting a Stage-1 English meta-prompt violates zero-prompt invariant!
  run neg_schema_mcone_prompt_injection_caught = {
    init
      .then(all {
        has_recurrent' = true,
        schema_fields' = 8,
        eff_lanes' = 8,
        fallback_b1' = false,
        prompt_injected' = true,
        plan_tokens' = 42,
        plan_ms' = 1450,
        extra_weight_bytes' = 0,
        mcone_ms' = 2690,
        serial_1d_ms' = 10240,
        mcone_toks' = 512,
        maxwell_net_gain' = true,
        drops_row' = drops_row, parent_of' = parent_of,
        committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows,
        active_batch' = 8, super32_intercepted_mcone' = false, pvm_intercepted_mcone' = false,
        super32_sync_cbs_per_step' = 0, super32_tape_invalidated_on_swa_wrap' = false,
        wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps,
        cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds,
        cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
      })
      .then(all {
        assert(not(inv_28_zero_prompt_schema_mcone_bounds)),
        assert(not(inv_29_maxwell_net_gain_honest)),
        init,
      })
  }

  // [NEG-CAUGHT 2]: Recurrent GDN exceeds 8-lane UMA bank cap (`eff_lanes = 16`!)
  run neg_schema_mcone_exceeds_hw_cap_caught = {
    init
      .then(all {
        has_recurrent' = true,
        schema_fields' = 16,
        eff_lanes' = 16,
        fallback_b1' = false,
        prompt_injected' = false,
        plan_tokens' = 0,
        plan_ms' = 0,
        extra_weight_bytes' = 0,
        mcone_ms' = 2000,
        serial_1d_ms' = 10000,
        mcone_toks' = 512,
        maxwell_net_gain' = true,
        drops_row' = drops_row, parent_of' = parent_of,
        committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows,
        active_batch' = 16, super32_intercepted_mcone' = false, pvm_intercepted_mcone' = false,
        super32_sync_cbs_per_step' = 0, super32_tape_invalidated_on_swa_wrap' = false,
        wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps,
        cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds,
        cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
      })
      .then(all {
        assert(not(inv_28_zero_prompt_schema_mcone_bounds)),
        init,
      })
  }

  // [NEG-CAUGHT 3]: Failing to fall back to B=1 when schema has singleton `W = 1`
  run neg_schema_mcone_skips_b1_fallback_on_singleton_caught = {
    init
      .then(all {
        has_recurrent' = false,
        schema_fields' = 1,
        eff_lanes' = 2,
        fallback_b1' = false,
        prompt_injected' = false,
        plan_tokens' = 0,
        plan_ms' = 0,
        extra_weight_bytes' = 0,
        mcone_ms' = 2000,
        serial_1d_ms' = 1000,
        mcone_toks' = 64,
        maxwell_net_gain' = false,
        drops_row' = drops_row, parent_of' = parent_of,
        committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows,
        active_batch' = 2, super32_intercepted_mcone' = false, pvm_intercepted_mcone' = false,
        super32_sync_cbs_per_step' = 0, super32_tape_invalidated_on_swa_wrap' = false,
        wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps,
        cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds,
        cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
      })
      .then(all {
        assert(not(inv_28_zero_prompt_schema_mcone_bounds)),
        init,
      })
  }

  // [NEG-CAUGHT 4]: Committing row 1 with `drops_row[1] = 1 > 0` (corrupts KV!)
  run neg_moe_commits_nonzero_drop_kv_row_caught = {
    init
      .then(all {
        drops_row' = Map(0 -> 0, 1 -> 1, 2 -> 0, 3 -> 0),
        kv_exact_rows' = Set(0, 3),
        committed_rows' = Set(0, 1),
        parent_of' = parent_of, has_recurrent' = has_recurrent,
        schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1,
        prompt_injected' = prompt_injected, plan_tokens' = plan_tokens, plan_ms' = plan_ms,
        extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms,
        serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
        active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone,
        pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step,
        super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
        wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps,
        cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds,
        cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
      })
      .then(all {
        assert(not(inv_30_moe_causal_cone_kv_exact)),
        init,
      })
  }

  // [NEG-CAUGHT 5]: Committing child row 2 (`drops_row[2] == 0`) whose ancestor row 1 had `drops_row[1] > 0`!
  run neg_moe_ignores_ancestor_drop_in_causal_cone_caught = {
    init
      .then(all {
        drops_row' = Map(0 -> 0, 1 -> 1, 2 -> 0, 3 -> 0),
        kv_exact_rows' = Set(0, 3),
        committed_rows' = Set(0, 2),
        parent_of' = parent_of, has_recurrent' = has_recurrent,
        schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1,
        prompt_injected' = prompt_injected, plan_tokens' = plan_tokens, plan_ms' = plan_ms,
        extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms,
        serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
        active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone,
        pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step,
        super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
        wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps,
        cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds,
        cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
      })
      .then(all {
        assert(not(inv_30_moe_causal_cone_kv_exact)),
        init,
      })
  }

  // [NEG-CAUGHT 6]: Per-layer Super32 CB thrashing (`30` CB waits/step) or SWA-wrap tape invalidation!
  run neg_super32_per_layer_cb_thrash_caught = {
    init
      .then(all {
        active_batch' = 1,
        super32_intercepted_mcone' = false,
        pvm_intercepted_mcone' = false,
        super32_sync_cbs_per_step' = 30,
        super32_tape_invalidated_on_swa_wrap' = true,
        drops_row' = drops_row, parent_of' = parent_of,
        committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows,
        has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes,
        fallback_b1' = fallback_b1, prompt_injected' = prompt_injected,
        plan_tokens' = plan_tokens, plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes,
        mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks,
        maxwell_net_gain' = maxwell_net_gain,
        wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps,
        cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds,
        cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
      })
      .then(all {
        assert(not(inv_31_c4_stack_and_super32_single_cb_gate)),
        init,
      })
  }

  // [NEG-CAUGHT 7]: Injecting an unsolved `x-depends-on` dependency into Wave 1 handoff prefix!
  run neg_interwave_handoff_injects_unsolved_dep_caught = {
    init
      .then(all {
        wave0_solved' = Set(1, 2),
        handoff_injected_deps' = Set(1, 2, 3),
        cegar_rewinds' = 0, cegar_max_rewinds' = 2,
        cegar_recomputed' = Set(), cegar_preserved' = Set(1, 2),
        has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes,
        fallback_b1' = fallback_b1, prompt_injected' = prompt_injected,
        plan_tokens' = plan_tokens, plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes,
        mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks,
        maxwell_net_gain' = maxwell_net_gain,
        drops_row' = drops_row, parent_of' = parent_of,
        committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows,
        active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone,
        pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step,
        super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
      })
      .then(all {
        assert(not(inv_32_interwave_handoff_and_cegar_blast)),
        init,
      })
  }

  // [NEG-CAUGHT 8]: Boundary CEGAR discards all orthogonal holes instead of O(blast_radius)!
  run neg_boundary_cegar_discards_orthogonal_holes_caught = {
    init
      .then(all {
        wave0_solved' = Set(1, 2, 3, 4),
        handoff_injected_deps' = Set(1, 2, 3, 4),
        cegar_rewinds' = 1, cegar_max_rewinds' = 2,
        cegar_recomputed' = Set(1, 2, 3, 4), cegar_preserved' = Set(),
        has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes,
        fallback_b1' = fallback_b1, prompt_injected' = prompt_injected,
        plan_tokens' = plan_tokens, plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes,
        mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks,
        maxwell_net_gain' = maxwell_net_gain,
        drops_row' = drops_row, parent_of' = parent_of,
        committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows,
        active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone,
        pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step,
        super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
      })
      .then(all {
        assert(not(inv_32_interwave_handoff_and_cegar_blast)),
        init,
      })
  }
}
