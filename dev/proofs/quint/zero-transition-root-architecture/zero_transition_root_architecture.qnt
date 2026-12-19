// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0071 (Stage XXI-0): Zero-Transition Root Architecture Protocol Model.
// Models unified SpecFrontier forest construction, compact `active_passes` SSM
// slot allocation, Stride-S sparse SSM checkpointing & rollback replay,
// unconditional post-commit ring advise, fail-closed -1/-2 custody,
// single-source AST shader codegen, and the anti-silo live-caller gate.

module zero_transition_root_architecture {
  pure val MAX_NODES = 4
  pure val REQ_COUNT = 2
  pure val MAX_PASSES = 4
  pure val PRELUDE_CODA_SSM = 36
  pure val CORE_SSM = 12
  pure val STRIDE = 4

  // Phase: 0 = IDLE, 1 = EXEC, 2 = FATAL
  var phase : int
  var n_nodes : int
  var parent : int -> int
  var req_id : int -> int

  var active_passes : int
  var alloc_ssm_slots : int
  var chain_len : int
  var ckpt_count : int
  var replay_steps : int
  var ring_idle_advised : bool

  var mutated : bool
  var last_rc : int

  var ast_digest : int
  var active_shader_digest : int
  var shadow_headers : int

  var claimed_live : bool
  var hot_path_callers : int

  action init = all {
    phase' = 0,
    n_nodes' = 0,
    parent' = Map(0 -> -1, 1 -> -1, 2 -> -1, 3 -> -1),
    req_id' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    active_passes' = 3,
    alloc_ssm_slots' = PRELUDE_CODA_SSM + 3 * CORE_SSM,
    chain_len' = 8,
    ckpt_count' = 2,
    replay_steps' = 0,
    ring_idle_advised' = true,
    mutated' = false,
    last_rc' = 0,
    ast_digest' = 101,
    active_shader_digest' = 101,
    shadow_headers' = 0,
    claimed_live' = false,
    hot_path_callers' = 0,
  }

  action addFrontierNode(p: int, r: int): bool = all {
    phase == 0,
    n_nodes < MAX_NODES,
    r >= 0, r < REQ_COUNT,
    p == -1 or (p >= 0 and p < n_nodes and req_id.get(p) == r),
    n_nodes' = n_nodes + 1,
    parent' = parent.set(n_nodes, p),
    req_id' = req_id.set(n_nodes, r),
    phase' = phase,
    active_passes' = active_passes,
    alloc_ssm_slots' = alloc_ssm_slots,
    chain_len' = chain_len,
    ckpt_count' = ckpt_count,
    replay_steps' = replay_steps,
    ring_idle_advised' = ring_idle_advised,
    mutated' = mutated,
    last_rc' = last_rc,
    ast_digest' = ast_digest,
    active_shader_digest' = active_shader_digest,
    shadow_headers' = shadow_headers,
    claimed_live' = claimed_live,
    hot_path_callers' = hot_path_callers,
  }

  action configureSsmState(ap: int, w: int): bool = all {
    phase == 0,
    ap >= 1, ap <= MAX_PASSES,
    w >= 1, w <= 16,
    active_passes' = ap,
    alloc_ssm_slots' = PRELUDE_CODA_SSM + ap * CORE_SSM,
    chain_len' = w,
    ckpt_count' = (w + STRIDE - 1) / STRIDE,
    replay_steps' = 0,
    phase' = phase,
    n_nodes' = n_nodes,
    parent' = parent,
    req_id' = req_id,
    ring_idle_advised' = ring_idle_advised,
    mutated' = mutated,
    last_rc' = last_rc,
    ast_digest' = ast_digest,
    active_shader_digest' = active_shader_digest,
    shadow_headers' = shadow_headers,
    claimed_live' = claimed_live,
    hot_path_callers' = hot_path_callers,
  }

  action rejectPreMutation = all {
    phase == 0,
    not(mutated),
    last_rc' = -1,
    phase' = 0,
    n_nodes' = 0,
    parent' = parent,
    req_id' = req_id,
    active_passes' = active_passes,
    alloc_ssm_slots' = alloc_ssm_slots,
    chain_len' = chain_len,
    ckpt_count' = ckpt_count,
    replay_steps' = replay_steps,
    ring_idle_advised' = true,
    mutated' = false,
    ast_digest' = ast_digest,
    active_shader_digest' = active_shader_digest,
    shadow_headers' = shadow_headers,
    claimed_live' = claimed_live,
    hot_path_callers' = hot_path_callers,
  }

  action startWave = all {
    phase == 0,
    n_nodes >= 1,
    phase' = 1,
    mutated' = true,
    ring_idle_advised' = false,
    last_rc' = 0,
    n_nodes' = n_nodes,
    parent' = parent,
    req_id' = req_id,
    active_passes' = active_passes,
    alloc_ssm_slots' = alloc_ssm_slots,
    chain_len' = chain_len,
    ckpt_count' = ckpt_count,
    replay_steps' = replay_steps,
    ast_digest' = ast_digest,
    active_shader_digest' = active_shader_digest,
    shadow_headers' = shadow_headers,
    claimed_live' = claimed_live,
    hot_path_callers' = hot_path_callers,
  }

  action commitWave(acc_k: int): bool = all {
    phase == 1,
    acc_k >= 0, acc_k < chain_len,
    replay_steps' = acc_k - (acc_k / STRIDE) * STRIDE,
    ring_idle_advised' = true,
    phase' = 0,
    n_nodes' = 0,
    mutated' = false,
    last_rc' = 0,
    parent' = parent,
    req_id' = req_id,
    active_passes' = active_passes,
    alloc_ssm_slots' = alloc_ssm_slots,
    chain_len' = chain_len,
    ckpt_count' = ckpt_count,
    ast_digest' = ast_digest,
    active_shader_digest' = active_shader_digest,
    shadow_headers' = shadow_headers,
    claimed_live' = claimed_live,
    hot_path_callers' = hot_path_callers,
  }

  action faultAfterMutation = all {
    phase == 1,
    mutated,
    phase' = 2,
    last_rc' = -2,
    ring_idle_advised' = true,
    n_nodes' = 0,
    parent' = parent,
    req_id' = req_id,
    active_passes' = active_passes,
    alloc_ssm_slots' = alloc_ssm_slots,
    chain_len' = chain_len,
    ckpt_count' = ckpt_count,
    replay_steps' = replay_steps,
    mutated' = true,
    ast_digest' = ast_digest,
    active_shader_digest' = active_shader_digest,
    shadow_headers' = shadow_headers,
    claimed_live' = claimed_live,
    hot_path_callers' = hot_path_callers,
  }

  action regenSingleSourceShader(d: int): bool = all {
    d >= 100, d <= 200,
    ast_digest' = d,
    active_shader_digest' = d,
    shadow_headers' = 0,
    phase' = phase,
    n_nodes' = n_nodes,
    parent' = parent,
    req_id' = req_id,
    active_passes' = active_passes,
    alloc_ssm_slots' = alloc_ssm_slots,
    chain_len' = chain_len,
    ckpt_count' = ckpt_count,
    replay_steps' = replay_steps,
    ring_idle_advised' = ring_idle_advised,
    mutated' = mutated,
    last_rc' = last_rc,
    claimed_live' = claimed_live,
    hot_path_callers' = hot_path_callers,
  }

  action updateHotPathWiring(callers: int): bool = all {
    callers >= 0, callers <= 4,
    hot_path_callers' = callers,
    claimed_live' = (callers >= 1),
    phase' = phase,
    n_nodes' = n_nodes,
    parent' = parent,
    req_id' = req_id,
    active_passes' = active_passes,
    alloc_ssm_slots' = alloc_ssm_slots,
    chain_len' = chain_len,
    ckpt_count' = ckpt_count,
    replay_steps' = replay_steps,
    ring_idle_advised' = ring_idle_advised,
    mutated' = mutated,
    last_rc' = last_rc,
    ast_digest' = ast_digest,
    active_shader_digest' = active_shader_digest,
    shadow_headers' = shadow_headers,
  }

  action step = any {
    {
      nondet p = (-1).to(MAX_NODES - 1).oneOf()
      nondet r = 0.to(REQ_COUNT - 1).oneOf()
      addFrontierNode(p, r)
    },
    {
      nondet ap = 1.to(MAX_PASSES).oneOf()
      nondet w = Set(1, 4, 7, 8, 12, 16).oneOf()
      configureSsmState(ap, w)
    },
    rejectPreMutation,
    startWave,
    {
      nondet acc_k = Set(0, 1, 2, 3, 5, 7, 11, 15).oneOf()
      commitWave(acc_k)
    },
    faultAfterMutation,
    {
      nondet d = Set(101, 107, 143, 199).oneOf()
      regenSingleSourceShader(d)
    },
    {
      nondet c = 0.to(3).oneOf()
      updateHotPathWiring(c)
    },
  }

  val invForestCausalAndIsolated =
    n_nodes >= 0 and n_nodes <= MAX_NODES and
    0.to(MAX_NODES - 1).forall(i =>
      i >= n_nodes or
      parent.get(i) == -1 or
      (parent.get(i) >= 0 and parent.get(i) < i and req_id.get(parent.get(i)) == req_id.get(i))
    )

  val invCompactSsmSlots =
    active_passes >= 1 and active_passes <= MAX_PASSES and
    alloc_ssm_slots == PRELUDE_CODA_SSM + active_passes * CORE_SSM

  val invSparseCheckpointAndReplay =
    chain_len >= 1 and
    ckpt_count >= 1 and
    ckpt_count * STRIDE >= chain_len and
    (ckpt_count - 1) * STRIDE < chain_len and
    replay_steps >= 0 and replay_steps < STRIDE

  val invFailClosedAndPostCommitAdvise =
    (not(mutated) or last_rc != -1) and
    (phase != 2 or last_rc == -2) and
    (phase == 1 or ring_idle_advised)

  val invSingleSourceNoShadow =
    shadow_headers == 0 and active_shader_digest == ast_digest

  val invNoUnwiredSiloClaim =
    not(claimed_live) or hot_path_callers >= 1

  val invAll =
    invForestCausalAndIsolated and
    invCompactSsmSlots and
    invSparseCheckpointAndReplay and
    invFailClosedAndPostCommitAdvise and
    invSingleSourceNoShadow and
    invNoUnwiredSiloClaim
}
