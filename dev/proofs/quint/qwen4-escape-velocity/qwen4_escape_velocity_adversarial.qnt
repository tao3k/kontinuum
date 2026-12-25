// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutation suite for `qwen4_escape_velocity.qnt` (7 mutants killed).

module qwen4_escape_velocity_adversarial {
  import qwen4_escape_velocity.* from "./qwen4_escape_velocity"

  // Mutant 1: Naive layer-major PLE layout (640 random pages instead of bucket-major <= 16)
  run mutantLayerMajorPleExplosionTest = {
    init.then(all {
      custody_audit' = custody_audit, quant_ptq1' = quant_ptq1,
      ple_bucket_major' = 0, ple_hot_mib' = 256,
      ple_pages_read' = 640, ple_zipf_hits' = 0,
      ple_prefetch_us' = 320, gpu_wave_us' = 8000, ple_critical_stall_us' = 0,
      seq_pos' = seq_pos, qsa_sink_blks' = qsa_sink_blks,
      qsa_local_blks' = qsa_local_blks, qsa_topk_blks' = qsa_topk_blks,
      qsa_max_attended_pos' = qsa_max_attended_pos,
      dfa_jump_len' = 0, dfa_out_degree' = 2,
      plane_b_active' = 0, plane_d_active' = 0,
      live_ssm_slots' = LIVE_SSM_CAP, leaked_slots' = 0,
      emitted_tokens' = 0, gpu_waves' = 0,
    }).expect(not(invPleColdStrataSafe))
  }

  // Mutant 2: Flat unstratified 20.5B PLE loaded into Hot RAM (`11800 MiB` -> OOMs 32 GiB M2 Pro!)
  run mutantFlatPleOomM2ProTest = {
    init.then(all {
      custody_audit' = custody_audit, quant_ptq1' = 0,
      ple_bucket_major' = 1, ple_hot_mib' = 11800,
      ple_pages_read' = 0, ple_zipf_hits' = 16,
      ple_prefetch_us' = 0, gpu_wave_us' = 8000, ple_critical_stall_us' = 0,
      seq_pos' = seq_pos, qsa_sink_blks' = qsa_sink_blks,
      qsa_local_blks' = qsa_local_blks, qsa_topk_blks' = qsa_topk_blks,
      qsa_max_attended_pos' = qsa_max_attended_pos,
      dfa_jump_len' = 0, dfa_out_degree' = 2,
      plane_b_active' = 0, plane_d_active' = 0,
      live_ssm_slots' = LIVE_SSM_CAP, leaked_slots' = 0,
      emitted_tokens' = 0, gpu_waves' = 0,
    }).expect(not(invM2ProRamSafe))
  }

  // Mutant 3: Synchronous PLE disk read misses GPU overlap window (`1600 us` critical stall)
  run mutantSyncPleStallTest = {
    init.then(all {
      custody_audit' = custody_audit, quant_ptq1' = quant_ptq1,
      ple_bucket_major' = 1, ple_hot_mib' = 256,
      ple_pages_read' = 16, ple_zipf_hits' = 0,
      ple_prefetch_us' = 9600, gpu_wave_us' = 8000, ple_critical_stall_us' = 1600,
      seq_pos' = seq_pos, qsa_sink_blks' = qsa_sink_blks,
      qsa_local_blks' = qsa_local_blks, qsa_topk_blks' = qsa_topk_blks,
      qsa_max_attended_pos' = qsa_max_attended_pos,
      dfa_jump_len' = 0, dfa_out_degree' = 2,
      plane_b_active' = 0, plane_d_active' = 0,
      live_ssm_slots' = LIVE_SSM_CAP, leaked_slots' = 0,
      emitted_tokens' = 0, gpu_waves' = 0,
    }).expect(not(invPleZeroCriticalStall))
  }

  // Mutant 4: QSA drops Attention-Sink blocks or attends past causal `seq_pos`
  run mutantQsaDropSinkOrLeakFutureTest = {
    init.then(all {
      custody_audit' = custody_audit, quant_ptq1' = quant_ptq1,
      ple_bucket_major' = 1, ple_hot_mib' = 256,
      ple_pages_read' = 4, ple_zipf_hits' = 12,
      ple_prefetch_us' = 320, gpu_wave_us' = 8000, ple_critical_stall_us' = 0,
      seq_pos' = 256, qsa_sink_blks' = 0,
      qsa_local_blks' = 32, qsa_topk_blks' = 480,
      qsa_max_attended_pos' = 260,
      dfa_jump_len' = 0, dfa_out_degree' = 2,
      plane_b_active' = 0, plane_d_active' = 0,
      live_ssm_slots' = LIVE_SSM_CAP, leaked_slots' = 0,
      emitted_tokens' = 0, gpu_waves' = 0,
    }).expect(not(invQsaCausalBounded))
  }

  // Mutant 5: Byte-DFA Jump-Forward fires on ambiguous state (`out_degree = 3 > 1` -> breaks 0-ULP!)
  run mutantDfaJumpAmbiguousBranchTest = {
    init.then(all {
      custody_audit' = 1, quant_ptq1' = quant_ptq1,
      ple_bucket_major' = 1, ple_hot_mib' = 256,
      ple_pages_read' = 4, ple_zipf_hits' = 12,
      ple_prefetch_us' = 320, gpu_wave_us' = 8000, ple_critical_stall_us' = 0,
      seq_pos' = seq_pos, qsa_sink_blks' = qsa_sink_blks,
      qsa_local_blks' = qsa_local_blks, qsa_topk_blks' = qsa_topk_blks,
      qsa_max_attended_pos' = qsa_max_attended_pos,
      dfa_jump_len' = 12, dfa_out_degree' = 3,
      plane_b_active' = 0, plane_d_active' = 0,
      live_ssm_slots' = LIVE_SSM_CAP, leaked_slots' = 0,
      emitted_tokens' = 12, gpu_waves' = 1,
    }).expect(not(invDfaJumpSound))
  }

  // Mutant 6: Audit0ULP custody silently downgraded by enabling Plane B Ascent short-circuit
  run mutantAudit0UlpPlaneBDowngradeTest = {
    init.then(enterAudit0Ulp).then(all {
      custody_audit' = 1, quant_ptq1' = quant_ptq1,
      ple_bucket_major' = 1, ple_hot_mib' = 256,
      ple_pages_read' = 4, ple_zipf_hits' = 12,
      ple_prefetch_us' = 320, gpu_wave_us' = 8000, ple_critical_stall_us' = 0,
      seq_pos' = seq_pos, qsa_sink_blks' = qsa_sink_blks,
      qsa_local_blks' = qsa_local_blks, qsa_topk_blks' = qsa_topk_blks,
      qsa_max_attended_pos' = qsa_max_attended_pos,
      dfa_jump_len' = 0, dfa_out_degree' = 2,
      plane_b_active' = 1, plane_d_active' = 0,
      live_ssm_slots' = LIVE_SSM_CAP, leaked_slots' = 0,
      emitted_tokens' = 0, gpu_waves' = 0,
    }).expect(not(invAuditCustodySafe))
  }

  // Mutant 7: Ascent SRFI-226 early rewind leaks an SSM slot
  run mutantAscentRewindSlotLeakTest = {
    init.then(enterCognitiveFast).then(all {
      custody_audit' = 0, quant_ptq1' = quant_ptq1,
      ple_bucket_major' = 1, ple_hot_mib' = 256,
      ple_pages_read' = 4, ple_zipf_hits' = 12,
      ple_prefetch_us' = 320, gpu_wave_us' = 8000, ple_critical_stall_us' = 0,
      seq_pos' = 240, qsa_sink_blks' = qsa_sink_blks,
      qsa_local_blks' = qsa_local_blks, qsa_topk_blks' = qsa_topk_blks,
      qsa_max_attended_pos' = 240,
      dfa_jump_len' = 0, dfa_out_degree' = 2,
      plane_b_active' = 1, plane_d_active' = 1,
      live_ssm_slots' = 9, leaked_slots' = 1,
      emitted_tokens' = 0, gpu_waves' = 0,
    }).expect(not(invZeroLeakConservation))
  }
}
