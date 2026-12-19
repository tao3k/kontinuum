// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite (9 mutants) reproducing EVERY real defect found
// during the Stage XXI-1 formal audit (BUG A, B, C, D, Coda shift, live-arena
// OOB escalation, naive `b / S` cross-chain collision, replay overflow, req alias).

module step1_frontier_sparse_ssm_adversarial {
  import step1_frontier_sparse_ssm.* from "./step1_frontier_sparse_ssm"

  // Mutant 1 (BUG A): Read-only decoupled-SSM Spec-Tree skipping memcpy on max-depth leaf
  // silently freezes `committed_ssm_val` at stale pre-tree state (10 != 77)!
  run mutantBugATreeReadOnlySkipsTailCopyTest = {
    init.then(launchWave(true, 5, 5, false)).then(all {
      committed_ssm_val' = committed_ssm_val,  // bug: skipped memcpy!
      expected_ssm_val' = 77,
      win_replay_steps' = 0,
      ring_dirty' = false,
      seq_mutated_inplace' = false,
      kv_mutated' = false,
      wave_mode' = 0,
      last_rc' = 0,
      slot_st' = slot_st, slot_req_mask' = slot_req_mask,
      alloc_passes' = alloc_passes, active_passes' = active_passes,
      live_arenas' = live_arenas, coda_slot_start' = coda_slot_start,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
    }).expect(not(invCommittedSsmExact))
  }

  // Mutant 2 (BUG B): Returning to IDLE after commit without advising spec_ssm_ring
  run mutantBugBStrandedDirtyRingTest = {
    init.then(launchWave(false, 8, 8, true)).then(all {
      committed_ssm_val' = 42,
      expected_ssm_val' = 42,
      win_replay_steps' = 0,
      ring_dirty' = true,                      // bug: forgot advise_spec_ssm_ring_idle!
      seq_mutated_inplace' = false,
      kv_mutated' = false,
      wave_mode' = 0,
      last_rc' = 0,
      slot_st' = slot_st, slot_req_mask' = slot_req_mask,
      alloc_passes' = alloc_passes, active_passes' = active_passes,
      live_arenas' = live_arenas, coda_slot_start' = coda_slot_start,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
    }).expect(not(invQuiescentRingAdvised))
  }

  // Mutant 3 (BUG C): Returning retryable -1 after tree commit already mutated KV blocks
  run mutantBugCRetryAfterPartialKvCommitTest = {
    init.then(launchWave(true, 5, 5, false)).then(all {
      kv_mutated' = true,
      last_rc' = -1,                           // bug: must be -2!
      wave_mode' = 0,
      ring_dirty' = false,
      seq_mutated_inplace' = false,
      slot_st' = slot_st, slot_req_mask' = slot_req_mask,
      alloc_passes' = alloc_passes, active_passes' = active_passes,
      live_arenas' = live_arenas, coda_slot_start' = coda_slot_start,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
      committed_ssm_val' = committed_ssm_val, expected_ssm_val' = expected_ssm_val,
      win_replay_steps' = win_replay_steps,
    }).expect(not(invFailClosedCustody))
  }

  // Mutant 4 (BUG D1): Dual-slot double GPU_EXEC
  run mutantBugDDoubleGpuExecTest = {
    init.then(all {
      slot_st' = Map(0 -> 3, 1 -> 3),
      slot_req_mask' = Map(0 -> 1, 1 -> 2),
      alloc_passes' = alloc_passes, active_passes' = active_passes,
      live_arenas' = live_arenas, coda_slot_start' = coda_slot_start,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
      wave_mode' = wave_mode, seq_mutated_inplace' = seq_mutated_inplace,
      kv_mutated' = kv_mutated, ring_dirty' = ring_dirty, last_rc' = last_rc,
      committed_ssm_val' = committed_ssm_val, expected_ssm_val' = expected_ssm_val,
      win_replay_steps' = win_replay_steps,
    }).expect(not(invDualSlotSafety))
  }

  // Mutant 5 (BUG D2): Overlapping Lane-A and Lane-B mutating the SAME request
  run mutantBugDSameRequestAliasTest = {
    init.then(dsPrep(0, 1)).then(all {
      slot_st' = slot_st.set(1, 2),
      slot_req_mask' = slot_req_mask.set(1, 1), // bug: req 1 aliased across both slots!
      alloc_passes' = alloc_passes, active_passes' = active_passes,
      live_arenas' = live_arenas, coda_slot_start' = coda_slot_start,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
      wave_mode' = wave_mode, seq_mutated_inplace' = seq_mutated_inplace,
      kv_mutated' = kv_mutated, ring_dirty' = ring_dirty, last_rc' = last_rc,
      committed_ssm_val' = committed_ssm_val, expected_ssm_val' = expected_ssm_val,
      win_replay_steps' = win_replay_steps,
    }).expect(not(invDualSlotSafety))
  }

  // Mutant 6: Naive compact layout shifts Coda offset from 40 to 24 + 3*16 = 72
  run mutantCodaOffsetShiftTest = {
    init.then(all {
      coda_slot_start' = CORE_START + 3 * N_CORE, // bug: legacy layout shifts Coda!
      slot_st' = slot_st, slot_req_mask' = slot_req_mask,
      alloc_passes' = alloc_passes, active_passes' = active_passes,
      live_arenas' = live_arenas,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
      wave_mode' = wave_mode, seq_mutated_inplace' = seq_mutated_inplace,
      kv_mutated' = kv_mutated, ring_dirty' = ring_dirty, last_rc' = last_rc,
      committed_ssm_val' = committed_ssm_val, expected_ssm_val' = expected_ssm_val,
      win_replay_steps' = win_replay_steps,
    }).expect(not(invIdentityPrefixAndPassBounds))
  }

  // Mutant 7: Escalating active_passes above alloc_passes while arena is live (OOB!)
  run mutantLiveArenaPassOobTest = {
    init.then(all {
      active_passes' = 4,                      // bug: > alloc_passes=3 with live_arenas=1!
      alloc_passes' = 3,
      live_arenas' = 1,
      coda_slot_start' = coda_slot_start,
      slot_st' = slot_st, slot_req_mask' = slot_req_mask,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
      wave_mode' = wave_mode, seq_mutated_inplace' = seq_mutated_inplace,
      kv_mutated' = kv_mutated, ring_dirty' = ring_dirty, last_rc' = last_rc,
      committed_ssm_val' = committed_ssm_val, expected_ssm_val' = expected_ssm_val,
      win_replay_steps' = win_replay_steps,
    }).expect(not(invIdentityPrefixAndPassBounds))
  }

  // Mutant 8: Naive `b / S` cross-chain collision (`L=5, 5`, no tail skip: c0=2, naive base1=5/4=1!)
  run mutantNaiveDivCrossChainCollisionTest = {
    init.then(all {
      len0' = 5, len1' = 5, tail_skip' = false,
      ckpt_base0' = 0,
      ckpt_base1' = 1,                         // bug: 5/4 = 1 collides with chain 0's 4/4 = 1!
      total_ckpts' = 3,
      slot_st' = slot_st, slot_req_mask' = slot_req_mask,
      alloc_passes' = alloc_passes, active_passes' = active_passes,
      live_arenas' = live_arenas, coda_slot_start' = coda_slot_start,
      wave_mode' = wave_mode, seq_mutated_inplace' = seq_mutated_inplace,
      kv_mutated' = kv_mutated, ring_dirty' = ring_dirty, last_rc' = last_rc,
      committed_ssm_val' = committed_ssm_val, expected_ssm_val' = expected_ssm_val,
      win_replay_steps' = win_replay_steps,
    }).expect(not(invSparseCkptDisjointAndExact))
  }

  // Mutant 9: Leaked request mask after retiring slot to IDLE
  run mutantStaleReqMaskAfterRetireTest = {
    init.then(dsPrep(0, 1)).then(dsGpuExec(0, false)).then(all {
      slot_st' = slot_st.set(0, 0),
      slot_req_mask' = slot_req_mask,          // bug: forgot clearing slot payload/mask!
      alloc_passes' = alloc_passes, active_passes' = active_passes,
      live_arenas' = live_arenas, coda_slot_start' = coda_slot_start,
      len0' = len0, len1' = len1, tail_skip' = tail_skip,
      ckpt_base0' = ckpt_base0, ckpt_base1' = ckpt_base1, total_ckpts' = total_ckpts,
      wave_mode' = wave_mode, seq_mutated_inplace' = seq_mutated_inplace,
      kv_mutated' = kv_mutated, ring_dirty' = ring_dirty, last_rc' = last_rc,
      committed_ssm_val' = committed_ssm_val, expected_ssm_val' = expected_ssm_val,
      win_replay_steps' = win_replay_steps,
    }).expect(not(invDualSlotSafety))
  }
}
