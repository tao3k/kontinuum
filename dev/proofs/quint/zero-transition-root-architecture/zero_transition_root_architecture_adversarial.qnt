// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutation suite for `zero_transition_root_architecture.qnt` (7 mutants).

module zero_transition_root_architecture_adversarial {
  import zero_transition_root_architecture.* from "./zero_transition_root_architecture"

  // Mutant 1: Cross-request parent edge violates request isolation
  run mutantCrossRequestParentEdgeTest = {
    init.then(addFrontierNode(-1, 0)).then(all {
      n_nodes' = 2,
      parent' = parent.set(1, 0),
      req_id' = req_id.set(1, 1),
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
    }).expect(not(invForestCausalAndIsolated))
  }

  // Mutant 2: Forward/self parent edge (`parent[0] = 0`) violates strict topological causality
  run mutantForwardOrSelfParentTest = {
    init.then(all {
      n_nodes' = 1,
      parent' = parent.set(0, 0),
      req_id' = req_id.set(0, 0),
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
    }).expect(not(invForestCausalAndIsolated))
  }

  // Mutant 3: Legacy max_passes=4 allocation (84 slots) while active_passes=3 (72 slots)
  run mutantOverAllocatedMaxPassesSsmTest = {
    init.then(all {
      alloc_ssm_slots' = 84,
      active_passes' = 3,
      phase' = phase,
      n_nodes' = n_nodes,
      parent' = parent,
      req_id' = req_id,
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
    }).expect(not(invCompactSsmSlots))
  }

  // Mutant 4: Replay distance reaching STRIDE violates sparse checkpoint replay bound
  run mutantReplayExceedsStrideTest = {
    init.then(all {
      replay_steps' = STRIDE,
      phase' = phase,
      n_nodes' = n_nodes,
      parent' = parent,
      req_id' = req_id,
      active_passes' = active_passes,
      alloc_ssm_slots' = alloc_ssm_slots,
      chain_len' = chain_len,
      ckpt_count' = ckpt_count,
      ring_idle_advised' = ring_idle_advised,
      mutated' = mutated,
      last_rc' = last_rc,
      ast_digest' = ast_digest,
      active_shader_digest' = active_shader_digest,
      shadow_headers' = shadow_headers,
      claimed_live' = claimed_live,
      hot_path_callers' = hot_path_callers,
    }).expect(not(invSparseCheckpointAndReplay))
  }

  // Mutant 5: Returning retryable -1 after in-place SSM move-borrow mutation
  run mutantRetryAfterInPlaceMutationTest = {
    init.then(addFrontierNode(-1, 0)).then(startWave).then(all {
      phase' = 0,
      mutated' = true,
      last_rc' = -1,
      ring_idle_advised' = true,
      n_nodes' = 0,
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
    }).expect(not(invFailClosedAndPostCommitAdvise))
  }

  // Mutant 6: Retaining a hand-written shadow shader header with drifted digest
  run mutantShadowShaderDriftTest = {
    init.then(all {
      ast_digest' = 199,
      active_shader_digest' = 101,
      shadow_headers' = 1,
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
    }).expect(not(invSingleSourceNoShadow))
  }

  // Mutant 7: Claiming a telemetry-only module (0 hot-path callers) as live in docs
  run mutantTelemetryOnlySiloClaimTest = {
    init.then(all {
      claimed_live' = true,
      hot_path_callers' = 0,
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
    }).expect(not(invNoUnwiredSiloClaim))
  }
}
