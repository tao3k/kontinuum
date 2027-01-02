// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/SchemaMconeMoeCausalSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module schema_mcone_and_moe_causal_base {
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
  var drops_row: int -> int
  var parent_of: int -> int
  var committed_rows: Set[int]
  var kv_exact_rows: Set[int]
  var active_batch: int
  var super32_intercepted_mcone: bool
  var pvm_intercepted_mcone: bool
  var super32_sync_cbs_per_step: int
  var super32_tape_invalidated_on_swa_wrap: bool
  var wave0_solved: Set[int]
  var handoff_injected_deps: Set[int]
  var cegar_rewinds: int
  var cegar_max_rewinds: int
  var cegar_recomputed: Set[int]
  var cegar_preserved: Set[int]

  pure def hwCap(rec: bool): int =
    (if (rec) 8 else 16)

  pure def coneZeroDrop(d: int -> int, b: int): bool =
    (if ((b == 0)) (d.get(0) == 0) else (if ((b == 1)) ((d.get(0) == 0) and (d.get(1) == 0)) else (if ((b == 2)) and {
    (d.get(0) == 0),
    (d.get(1) == 0),
    (d.get(2) == 0)
  } else ((d.get(0) == 0) and (d.get(3) == 0)))))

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

  action compileAndExecuteSchemaMcone(rec: bool, nFields: int, mcMs: int, ref1dMs: int, mcToks: int): bool = {
    val cap = hwCap(rec)
    val fb = (nFields <= 1)
    val lanes = (if (fb) 1 else (if ((nFields <= cap)) nFields else cap))
    all {
      (nFields >= 0),
      (nFields <= 24),
      (mcMs >= 0),
      (ref1dMs >= 1),
      (mcToks >= 0),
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
      maxwell_net_gain' = and {
    not(fb),
    (mcMs < ref1dMs),
    (mcToks > 0)
  },
      active_batch' = lanes,
      super32_intercepted_mcone' = false,
      pvm_intercepted_mcone' = false,
      super32_sync_cbs_per_step' = 0,
      super32_tape_invalidated_on_swa_wrap' = false,
      drops_row' = drops_row, parent_of' = parent_of, committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows, wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps,
      cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds, cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
    }
  }

  action redInjectPromptMetaPlan: bool = all {
    has_recurrent' = true,
    schema_fields' = 8,
    eff_lanes' = 8,
    fallback_b1' = false,
    prompt_injected' = true,
    plan_tokens' = 42,
    plan_ms' = 1450,
    mcone_ms' = 2690,
    serial_1d_ms' = 10240,
    mcone_toks' = 512,
    maxwell_net_gain' = true,
    active_batch' = 8,
    extra_weight_bytes' = extra_weight_bytes, drops_row' = drops_row, parent_of' = parent_of, committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows, super32_intercepted_mcone' = super32_intercepted_mcone,
    pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step, super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap, wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps, cegar_rewinds' = cegar_rewinds,
    cegar_max_rewinds' = cegar_max_rewinds, cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
  }

  action redExceedRecurrentHwCap: bool = all {
    has_recurrent' = true,
    schema_fields' = 16,
    eff_lanes' = 16,
    fallback_b1' = false,
    mcone_ms' = 2000,
    serial_1d_ms' = 10000,
    mcone_toks' = 512,
    maxwell_net_gain' = true,
    active_batch' = 16,
    prompt_injected' = prompt_injected, plan_tokens' = plan_tokens, plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, drops_row' = drops_row, parent_of' = parent_of,
    committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows, super32_intercepted_mcone' = super32_intercepted_mcone, pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step, super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
    wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps, cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds, cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
  }

  action redSkipSingletonFallback: bool = all {
    has_recurrent' = false,
    schema_fields' = 1,
    eff_lanes' = 2,
    fallback_b1' = false,
    mcone_ms' = 2000,
    serial_1d_ms' = 1000,
    mcone_toks' = 64,
    maxwell_net_gain' = false,
    active_batch' = 2,
    prompt_injected' = prompt_injected, plan_tokens' = plan_tokens, plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, drops_row' = drops_row, parent_of' = parent_of,
    committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows, super32_intercepted_mcone' = super32_intercepted_mcone, pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step, super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
    wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps, cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds, cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
  }

  action runSafeMoeConfinedWave(d1: int, d2: int, d3: int): bool = {
    val dMap = Map(0 -> 0, 1 -> d1, 2 -> d2, 3 -> d3)
    val exactSet = Set(0, 1, 2, 3).filter(b => coneZeroDrop(dMap, b))
    all {
      (d1 >= 0),
      (d2 >= 0),
      (d3 >= 0),
      drops_row' = dMap,
      kv_exact_rows' = exactSet,
      committed_rows' = exactSet,
      has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1, prompt_injected' = prompt_injected, plan_tokens' = plan_tokens,
      plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
      parent_of' = parent_of, active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone, pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step, super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
      wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps, cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds, cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
    }
  }

  action redCommitNonzeroDropRow: bool = all {
    drops_row' = Map(0 -> 0, 1 -> 1, 2 -> 0, 3 -> 0),
    kv_exact_rows' = Set(0, 3),
    committed_rows' = Set(0, 1),
    has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1, prompt_injected' = prompt_injected, plan_tokens' = plan_tokens,
    plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
    parent_of' = parent_of, active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone, pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step, super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
    wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps, cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds, cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
  }

  action redCommitChildWithAncestorDrop: bool = all {
    drops_row' = Map(0 -> 0, 1 -> 1, 2 -> 0, 3 -> 0),
    kv_exact_rows' = Set(0, 3),
    committed_rows' = Set(0, 2),
    has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1, prompt_injected' = prompt_injected, plan_tokens' = plan_tokens,
    plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
    parent_of' = parent_of, active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone, pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step, super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap,
    wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps, cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds, cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
  }

  action runSuper32BatchedSync(seqLen: int, minCtx: int, activeUnwrapped: int, dirtyLayers: int): bool = {
    val syncCbs = (if (or {
    (seqLen < minCtx),
    (dirtyLayers == 0),
    (activeUnwrapped == 0)
  }) 0 else 1)
    all {
      (seqLen >= 1),
      (minCtx >= 1),
      (activeUnwrapped >= 0),
      (dirtyLayers >= 0),
      active_batch' = 1,
      super32_intercepted_mcone' = false,
      pvm_intercepted_mcone' = false,
      super32_sync_cbs_per_step' = syncCbs,
      super32_tape_invalidated_on_swa_wrap' = false,
      has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1, prompt_injected' = prompt_injected, plan_tokens' = plan_tokens,
      plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
      drops_row' = drops_row, parent_of' = parent_of, committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows, wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps,
      cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds, cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
    }
  }

  action redSuper32PerLayerCbThrash: bool = all {
    active_batch' = 1,
    super32_sync_cbs_per_step' = 30,
    super32_tape_invalidated_on_swa_wrap' = true,
    has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1, prompt_injected' = prompt_injected, plan_tokens' = plan_tokens,
    plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
    drops_row' = drops_row, parent_of' = parent_of, committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows, super32_intercepted_mcone' = super32_intercepted_mcone, pvm_intercepted_mcone' = pvm_intercepted_mcone,
    wave0_solved' = wave0_solved, handoff_injected_deps' = handoff_injected_deps, cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds, cegar_recomputed' = cegar_recomputed, cegar_preserved' = cegar_preserved,
  }

  action runTwoTierWaveAndBoundaryCegar(culpritOpt: int): bool = {
    val allW0 = Set(1, 2, 3, 4)
    val hasCulprit = and {
    (culpritOpt >= 1),
    (culpritOpt <= 4),
    (cegar_rewinds < cegar_max_rewinds)
  }
    val recomputed = (if (hasCulprit) Set(culpritOpt) else Set())
    val preserved = allW0.exclude(recomputed)
    all {
      (culpritOpt >= 0),
      (culpritOpt <= 4),
      wave0_solved' = allW0,
      handoff_injected_deps' = allW0,
      cegar_rewinds' = (if (hasCulprit) (cegar_rewinds + 1) else cegar_rewinds),
      cegar_recomputed' = recomputed,
      cegar_preserved' = preserved,
      has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1, prompt_injected' = prompt_injected, plan_tokens' = plan_tokens,
      plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
      drops_row' = drops_row, parent_of' = parent_of, committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows, active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone,
      pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step, super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap, cegar_max_rewinds' = cegar_max_rewinds,
    }
  }

  action redInjectUnsolvedHandoffDep: bool = all {
    wave0_solved' = Set(1, 2),
    handoff_injected_deps' = Set(1, 2, 3),
    cegar_recomputed' = Set(),
    cegar_preserved' = Set(1, 2),
    has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1, prompt_injected' = prompt_injected, plan_tokens' = plan_tokens,
    plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
    drops_row' = drops_row, parent_of' = parent_of, committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows, active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone,
    pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step, super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap, cegar_rewinds' = cegar_rewinds, cegar_max_rewinds' = cegar_max_rewinds,
  }

  action redDiscardAllOrthogonalHoles: bool = all {
    wave0_solved' = Set(1, 2, 3, 4),
    handoff_injected_deps' = Set(1, 2, 3, 4),
    cegar_rewinds' = 1,
    cegar_recomputed' = Set(1, 2, 3, 4),
    cegar_preserved' = Set(),
    has_recurrent' = has_recurrent, schema_fields' = schema_fields, eff_lanes' = eff_lanes, fallback_b1' = fallback_b1, prompt_injected' = prompt_injected, plan_tokens' = plan_tokens,
    plan_ms' = plan_ms, extra_weight_bytes' = extra_weight_bytes, mcone_ms' = mcone_ms, serial_1d_ms' = serial_1d_ms, mcone_toks' = mcone_toks, maxwell_net_gain' = maxwell_net_gain,
    drops_row' = drops_row, parent_of' = parent_of, committed_rows' = committed_rows, kv_exact_rows' = kv_exact_rows, active_batch' = active_batch, super32_intercepted_mcone' = super32_intercepted_mcone,
    pvm_intercepted_mcone' = pvm_intercepted_mcone, super32_sync_cbs_per_step' = super32_sync_cbs_per_step, super32_tape_invalidated_on_swa_wrap' = super32_tape_invalidated_on_swa_wrap, cegar_max_rewinds' = cegar_max_rewinds,
  }

  action baseStep = any {
    {
      nondet rec = oneOf(Set(true, false))
      nondet nFields = oneOf(Set(0, 1, 2, 4, 8, 12, 16, 20))
      nondet mcMs = oneOf(Set(1200, 2690, 6600))
      nondet ref1dMs = oneOf(Set(10240, 22416))
      compileAndExecuteSchemaMcone(rec, nFields, mcMs, ref1dMs, 512)
    },
    {
      nondet d1 = oneOf(Set(0, 1, 200))
      nondet d2 = oneOf(Set(0, 1, 199))
      nondet d3 = oneOf(Set(0, 1, 209))
      runSafeMoeConfinedWave(d1, d2, d3)
    },
    {
      nondet seqLen = oneOf(Set(256, 512, 1024, 2048, 4096))
      nondet activeUnwrapped = oneOf(Set(0, 5, 30))
      nondet dirtyLayers = oneOf(Set(0, 5, 30))
      runSuper32BatchedSync(seqLen, 1024, activeUnwrapped, dirtyLayers)
    },
    {
      nondet culpritOpt = oneOf(Set(0, 1, 2, 3, 4))
      runTwoTierWaveAndBoundaryCegar(culpritOpt)
    },
  }

  val inv_zero_prompt_schema_mcone_bounds = and {
    not(prompt_injected),
    (plan_tokens == 0),
    (plan_ms == 0),
    (extra_weight_bytes == 0),
    (eff_lanes >= 1),
    (eff_lanes <= hwCap(has_recurrent)),
    ((schema_fields <= 1) implies (fallback_b1 and (eff_lanes == 1))),
    ((schema_fields >= 2) implies (not(fallback_b1) and (eff_lanes >= 2)))
  }
  val inv_maxwell_net_gain_honest = (maxwell_net_gain implies and {
    not(fallback_b1),
    not(prompt_injected),
    (plan_ms == 0),
    (mcone_ms < serial_1d_ms)
  })
  val inv_moe_causal_cone_kv_exact = and {
    (drops_row.get(0) == 0),
    committed_rows.forall(b => coneZeroDrop(drops_row, b)),
    committed_rows.subseteq(kv_exact_rows)
  }
  val inv_c4_stack_and_super32_single_cb_gate = and {
    ((active_batch >= 2) implies (not(super32_intercepted_mcone) and not(pvm_intercepted_mcone))),
    (super32_sync_cbs_per_step <= 1),
    not(super32_tape_invalidated_on_swa_wrap)
  }
  val inv_interwave_handoff_and_cegar_blast = and {
    handoff_injected_deps.subseteq(wave0_solved),
    (cegar_rewinds <= cegar_max_rewinds),
    (cegar_recomputed.intersect(cegar_preserved) == Set()),
    ((cegar_recomputed != Set()) implies ((cegar_preserved.size() >= 1) and (cegar_recomputed.size() < wave0_solved.size())))
  }

  val invAll = all {
    inv_zero_prompt_schema_mcone_bounds,
    inv_maxwell_net_gain_honest,
    inv_moe_causal_cone_kv_exact,
    inv_c4_stack_and_super32_single_cb_gate,
    inv_interwave_handoff_and_cegar_blast,
  }
}

module schema_mcone_and_moe_causal_spec {
  import schema_mcone_and_moe_causal_base.*
  export schema_mcone_and_moe_causal_base.*

  action step = baseStep

  run pos_openjev_w8_schema_mcone_test =
    init
      .then(compileAndExecuteSchemaMcone(true, 8, 2690, 10240, 512))
      .expect(and {
    invAll,
    not(prompt_injected),
    (plan_tokens == 0),
    (plan_ms == 0),
    (eff_lanes == 8),
    maxwell_net_gain
  })

  run pos_gemma4_w16_and_singleton_fallback_test =
    init
      .then(compileAndExecuteSchemaMcone(false, 16, 6600, 22416, 1024))
      .expect(and {
    invAll,
    (eff_lanes == 16),
    maxwell_net_gain
  })
      .then(compileAndExecuteSchemaMcone(false, 1, 1000, 1000, 50))
      .expect(and {
    invAll,
    fallback_b1,
    (eff_lanes == 1)
  })

  run pos_moe_causal_cone_and_super32_single_cb_test =
    init
      .then(runSafeMoeConfinedWave(0, 200, 0))
      .expect(and {
    invAll,
    (committed_rows == Set(0, 1, 3))
  })
      .then(runSafeMoeConfinedWave(1, 0, 0))
      .expect(and {
    invAll,
    (committed_rows == Set(0, 3))
  })
      .then(runSuper32BatchedSync(512, 1024, 30, 30))
      .expect(and {
    invAll,
    (super32_sync_cbs_per_step == 0)
  })
      .then(runSuper32BatchedSync(2048, 1024, 5, 5))
      .expect(and {
    invAll,
    (super32_sync_cbs_per_step == 1)
  })

  run neg_schema_mcone_prompt_injection_caught =
    init
      .then(redInjectPromptMetaPlan)
      .expect(and {
    not(inv_zero_prompt_schema_mcone_bounds),
    not(inv_maxwell_net_gain_honest)
  })

  run neg_schema_mcone_exceeds_hw_cap_caught =
    init
      .then(redExceedRecurrentHwCap)
      .expect(not(inv_zero_prompt_schema_mcone_bounds))

  run neg_schema_mcone_skips_b1_fallback_on_singleton_caught =
    init
      .then(redSkipSingletonFallback)
      .expect(not(inv_zero_prompt_schema_mcone_bounds))

  run neg_moe_commits_nonzero_drop_kv_row_caught =
    init
      .then(redCommitNonzeroDropRow)
      .expect(not(inv_moe_causal_cone_kv_exact))

  run neg_moe_ignores_ancestor_drop_in_causal_cone_caught =
    init
      .then(redCommitChildWithAncestorDrop)
      .expect(not(inv_moe_causal_cone_kv_exact))

  run neg_super32_per_layer_cb_thrash_caught =
    init
      .then(redSuper32PerLayerCbThrash)
      .expect(not(inv_c4_stack_and_super32_single_cb_gate))

  run neg_interwave_handoff_injects_unsolved_dep_caught =
    init
      .then(redInjectUnsolvedHandoffDep)
      .expect(not(inv_interwave_handoff_and_cegar_blast))

  run neg_boundary_cegar_discards_orthogonal_holes_caught =
    init
      .then(redDiscardAllOrthogonalHoles)
      .expect(not(inv_interwave_handoff_and_cegar_blast))
}

module neg1_prompt_injection_mcone {
  import schema_mcone_and_moe_causal_base.*

  action step = any {
    baseStep,
    redInjectPromptMetaPlan,
  }
}

module neg2_moe_ancestor_drop_commit {
  import schema_mcone_and_moe_causal_base.*

  action step = any {
    baseStep,
    redCommitChildWithAncestorDrop,
  }
}

module neg3_super32_per_layer_cb_thrash {
  import schema_mcone_and_moe_causal_base.*

  action step = any {
    baseStep,
    redSuper32PerLayerCbThrash,
  }
}

module neg4_cegar_unsolved_dep_handoff {
  import schema_mcone_and_moe_causal_base.*

  action step = any {
    baseStep,
    redInjectUnsolvedHandoffDep,
  }
}
