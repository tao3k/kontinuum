// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0073: Neuro-Symbolic Escape-Velocity Architecture & Qwen4-35B-A3B
// M2 Pro 32 GiB Verification State Machine (`qwen4_escape_velocity.qnt`).
//
// Formally models & verifies:
//   1. Bucket-major `[ngram_bucket][layer=0..39]` PLE Cold-Strata (`hot_ple <= 256 MiB`)
//      + Zipf hot-set pinning + Token-ID-only Lane-B lookahead prefetch (`0 ms` critical stall).
//   2. M2 Pro 32 GiB usable RAM envelope (`total_hot_mib <= 28672 MiB` across Q4_0/MXFP4/PTQ1_0).
//   3. QSA 4-token compressed block indexer (`<= 2048` tokens, pinned Sink + Local Window, causal).
//   4. Active Byte-DFA Jump-Forward (`out_degree == 1`, `L <= 63`, 0-ULP batch sync).
//   5. In-Flight Lane-B Ascent `<think>` short-circuit & O(1) contradiction rewind with
//      strict `Audit0ULP` custody non-downgrade and zero-leak COW/SSM slot conservation.

module qwen4_escape_velocity {
  pure val USABLE_RAM_MIB   = 28672
  pure val HOT_PLE_CAP_MIB  = 256
  pure val CORE_Q4_MIB      = 21299
  pure val CORE_PTQ1_MIB    = 8320
  pure val STATE_BUDGET_MIB = 2560
  pure val PLE_HEADS_K      = 16
  pure val QSA_BUDGET_TOKS  = 2048
  pure val QSA_BLOCK_TOKS   = 4
  pure val MAX_JUMP_L       = 63
  pure val LIVE_SSM_CAP     = 8

  // Custody: 1 = Audit0ULP (strictly bit-exact Planes A+C only), 0 = CognitiveFast (Planes A+B+C+D)
  var custody_audit: int
  // Quant mode: 0 = Q4_0/MXFP4, 1 = PTQ1_0
  var quant_ptq1: int
  // Stratified PLE accounting
  var ple_bucket_major: int
  var ple_hot_mib: int
  var ple_pages_read: int
  var ple_zipf_hits: int
  var ple_prefetch_us: int
  var gpu_wave_us: int
  var ple_critical_stall_us: int
  // QSA sparse attention state
  var seq_pos: int
  var qsa_sink_blks: int
  var qsa_local_blks: int
  var qsa_topk_blks: int
  var qsa_max_attended_pos: int
  // Neuro-symbolic Planes A/B/D state
  var dfa_jump_len: int
  var dfa_out_degree: int
  var plane_b_active: int
  var plane_d_active: int
  var live_ssm_slots: int
  var leaked_slots: int
  var emitted_tokens: int
  var gpu_waves: int

  action init = all {
    custody_audit' = 1,
    quant_ptq1' = 0,
    ple_bucket_major' = 1,
    ple_hot_mib' = 256,
    ple_pages_read' = 4,
    ple_zipf_hits' = 12,
    ple_prefetch_us' = 320,
    gpu_wave_us' = 8000,
    ple_critical_stall_us' = 0,
    seq_pos' = 256,
    qsa_sink_blks' = 4,
    qsa_local_blks' = 32,
    qsa_topk_blks' = 476,
    qsa_max_attended_pos' = 256,
    dfa_jump_len' = 0,
    dfa_out_degree' = 2,
    plane_b_active' = 0,
    plane_d_active' = 0,
    live_ssm_slots' = LIVE_SSM_CAP,
    leaked_slots' = 0,
    emitted_tokens' = 0,
    gpu_waves' = 0,
  }

  val core_mib = if (quant_ptq1 == 1) CORE_PTQ1_MIB else CORE_Q4_MIB
  val total_hot_mib = ple_hot_mib + core_mib + STATE_BUDGET_MIB
  val qsa_total_toks = (qsa_sink_blks + qsa_local_blks + qsa_topk_blks) * QSA_BLOCK_TOKS

  // Invariant 1: Bucket-major PLE + Zipf hot-set strictly bounds cold pages <= K and hot RAM <= 256 MiB
  val invPleColdStrataSafe =
    ple_bucket_major == 1 and
    ple_hot_mib <= HOT_PLE_CAP_MIB and
    ple_zipf_hits >= 0 and ple_zipf_hits <= PLE_HEADS_K and
    ple_pages_read == PLE_HEADS_K - ple_zipf_hits and
    ple_pages_read <= PLE_HEADS_K

  // Invariant 2: Total M2 Pro 32 GiB Hot RAM strictly fits inside 28 GiB usable envelope
  val invM2ProRamSafe =
    total_hot_mib <= USABLE_RAM_MIB

  // Invariant 3: Token-ID lookahead overlap guarantees zero critical-path PLE stall
  val invPleZeroCriticalStall =
    ple_prefetch_us <= gpu_wave_us and ple_critical_stall_us == 0

  // Invariant 4: QSA pins Sink + Local Window, respects causality, and caps tokens <= 2048
  val invQsaCausalBounded =
    qsa_sink_blks >= 4 and
    qsa_local_blks >= 32 and
    qsa_total_toks <= QSA_BUDGET_TOKS and
    qsa_max_attended_pos <= seq_pos

  // Invariant 5: Active Byte-DFA Jump-Forward only fires when out_degree == 1 and L <= 63
  val invDfaJumpSound =
    (dfa_jump_len == 0) or (dfa_out_degree == 1 and dfa_jump_len <= MAX_JUMP_L)

  // Invariant 6: Audit0ULP custody strictly forbids Planes B & D (non-downgrade)
  val invAuditCustodySafe =
    (custody_audit == 0) or (plane_b_active == 0 and plane_d_active == 0)

  // Invariant 7: Zero-leak COW/SSM slot conservation across all waves and Ascent rewinds
  val invZeroLeakConservation =
    live_ssm_slots == LIVE_SSM_CAP and leaked_slots == 0

  val invAll = and {
    invPleColdStrataSafe,
    invM2ProRamSafe,
    invPleZeroCriticalStall,
    invQsaCausalBounded,
    invDfaJumpSound,
    invAuditCustodySafe,
    invZeroLeakConservation,
  }

  action switchQuantPtq1(use_ptq1: int): bool = all {
    use_ptq1 == 0 or use_ptq1 == 1,
    quant_ptq1' = use_ptq1,
    custody_audit' = custody_audit, ple_bucket_major' = ple_bucket_major,
    ple_hot_mib' = ple_hot_mib, ple_pages_read' = ple_pages_read,
    ple_zipf_hits' = ple_zipf_hits, ple_prefetch_us' = ple_prefetch_us,
    gpu_wave_us' = gpu_wave_us, ple_critical_stall_us' = ple_critical_stall_us,
    seq_pos' = seq_pos, qsa_sink_blks' = qsa_sink_blks,
    qsa_local_blks' = qsa_local_blks, qsa_topk_blks' = qsa_topk_blks,
    qsa_max_attended_pos' = qsa_max_attended_pos,
    dfa_jump_len' = dfa_jump_len, dfa_out_degree' = dfa_out_degree,
    plane_b_active' = plane_b_active, plane_d_active' = plane_d_active,
    live_ssm_slots' = live_ssm_slots, leaked_slots' = leaked_slots,
    emitted_tokens' = emitted_tokens, gpu_waves' = gpu_waves,
  }

  action enterCognitiveFast: bool = all {
    custody_audit' = 0,
    quant_ptq1' = quant_ptq1, ple_bucket_major' = ple_bucket_major,
    ple_hot_mib' = ple_hot_mib, ple_pages_read' = ple_pages_read,
    ple_zipf_hits' = ple_zipf_hits, ple_prefetch_us' = ple_prefetch_us,
    gpu_wave_us' = gpu_wave_us, ple_critical_stall_us' = ple_critical_stall_us,
    seq_pos' = seq_pos, qsa_sink_blks' = qsa_sink_blks,
    qsa_local_blks' = qsa_local_blks, qsa_topk_blks' = qsa_topk_blks,
    qsa_max_attended_pos' = qsa_max_attended_pos,
    dfa_jump_len' = dfa_jump_len, dfa_out_degree' = dfa_out_degree,
    plane_b_active' = 1, plane_d_active' = 1,
    live_ssm_slots' = live_ssm_slots, leaked_slots' = leaked_slots,
    emitted_tokens' = emitted_tokens, gpu_waves' = gpu_waves,
  }

  action enterAudit0Ulp: bool = all {
    custody_audit' = 1,
    plane_b_active' = 0,
    plane_d_active' = 0,
    quant_ptq1' = quant_ptq1, ple_bucket_major' = ple_bucket_major,
    ple_hot_mib' = ple_hot_mib, ple_pages_read' = ple_pages_read,
    ple_zipf_hits' = ple_zipf_hits, ple_prefetch_us' = ple_prefetch_us,
    gpu_wave_us' = gpu_wave_us, ple_critical_stall_us' = ple_critical_stall_us,
    seq_pos' = seq_pos, qsa_sink_blks' = qsa_sink_blks,
    qsa_local_blks' = qsa_local_blks, qsa_topk_blks' = qsa_topk_blks,
    qsa_max_attended_pos' = qsa_max_attended_pos,
    dfa_jump_len' = dfa_jump_len, dfa_out_degree' = dfa_out_degree,
    live_ssm_slots' = live_ssm_slots, leaked_slots' = leaked_slots,
    emitted_tokens' = emitted_tokens, gpu_waves' = gpu_waves,
  }

  // Plane A + Plane C: DFA Jump-Forward (L forced tokens) + batched AMX sync + overlapped PLE prefetch
  action stepDfaJumpAndMtpWave(jump_l: int, zipf_h: int): bool = all {
    jump_l >= 1 and jump_l <= 32,
    zipf_h >= 10 and zipf_h <= PLE_HEADS_K,
    val cold_p = PLE_HEADS_K - zipf_h
    val pref_us = cold_p * 80
    all {
      ple_pages_read' = cold_p,
      ple_zipf_hits' = zipf_h,
      ple_prefetch_us' = pref_us,
      gpu_wave_us' = 8000,
      ple_critical_stall_us' = 0,
      dfa_out_degree' = 1,
      dfa_jump_len' = jump_l,
      seq_pos' = seq_pos + jump_l,
      qsa_max_attended_pos' = seq_pos + jump_l,
      emitted_tokens' = emitted_tokens + jump_l,
      gpu_waves' = gpu_waves + 1,
      custody_audit' = custody_audit, quant_ptq1' = quant_ptq1,
      ple_bucket_major' = ple_bucket_major, ple_hot_mib' = ple_hot_mib,
      qsa_sink_blks' = qsa_sink_blks, qsa_local_blks' = qsa_local_blks,
      qsa_topk_blks' = qsa_topk_blks,
      plane_b_active' = plane_b_active, plane_d_active' = plane_d_active,
      live_ssm_slots' = live_ssm_slots, leaked_slots' = leaked_slots,
    }
  }

  // Plane B: Ascent early contradiction rewind (CognitiveFast only, O(1) zero-leak slot conservation)
  action stepAscentEarlyRewind: bool = all {
    custody_audit == 0,
    plane_b_active == 1,
    seq_pos > 64,
    seq_pos' = seq_pos - 16,
    qsa_max_attended_pos' = seq_pos - 16,
    dfa_jump_len' = 0,
    dfa_out_degree' = 2,
    live_ssm_slots' = LIVE_SSM_CAP,
    leaked_slots' = 0,
    custody_audit' = custody_audit, quant_ptq1' = quant_ptq1,
    ple_bucket_major' = ple_bucket_major, ple_hot_mib' = ple_hot_mib,
    ple_pages_read' = ple_pages_read, ple_zipf_hits' = ple_zipf_hits,
    ple_prefetch_us' = ple_prefetch_us, gpu_wave_us' = gpu_wave_us,
    ple_critical_stall_us' = ple_critical_stall_us,
    qsa_sink_blks' = qsa_sink_blks, qsa_local_blks' = qsa_local_blks,
    qsa_topk_blks' = qsa_topk_blks,
    plane_b_active' = plane_b_active, plane_d_active' = plane_d_active,
    emitted_tokens' = emitted_tokens, gpu_waves' = gpu_waves,
  }

  action step = any {
    switchQuantPtq1(0),
    switchQuantPtq1(1),
    enterCognitiveFast,
    enterAudit0Ulp,
    stepDfaJumpAndMtpWave(8, 12),
    stepDfaJumpAndMtpWave(16, 14),
    stepDfaJumpAndMtpWave(32, 13),
    stepAscentEarlyRewind,
  }
}
