// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine for REQ-EMMU-54..55:
//   WS256 Weight-Pinned Multi-Tile Reuse + AMX GDN Gram +
//   ATTN-1 FWHT 1-Bit Zero-False-Negative Short-Circuit + EXEC-5 Sparse LM-Head.

module epistemic_mmu_ws256_fwht_lmhead {
  pure val HALF_CORE_LIMIT = 16384
  pure val WS256_SRAM = 15360
  pure val GRAM_AMX_SRAM = 12288
  pure val MAX_VALID_VOCAB = 2048
  pure val VOCAB_TOTAL = 152064
  pure val THETA_ULP_MILLI = 18000

  var ws_subtiles_done: int
  var ws_weight_loads: int
  var fwht_false_negatives: int
  var fwht_skipped_blocks: int
  var m_running_milli: int
  var sparse_valid_count: int
  var sparse_argmax_exact: bool

  action init = all {
    ws_subtiles_done' = 0,
    ws_weight_loads' = 0,
    fwht_false_negatives' = 0,
    fwht_skipped_blocks' = 0,
    m_running_milli' = 25000,
    sparse_valid_count' = 512,
    sparse_argmax_exact' = true,
  }

  // WS256 streams 2 x 128 sub-tiles against ONE pinned weight load!
  action run_ws256_tile = all {
    ws_subtiles_done' = ws_subtiles_done + 2,
    ws_weight_loads' = ws_weight_loads + 1,
    fwht_false_negatives' = fwht_false_negatives,
    fwht_skipped_blocks' = fwht_skipped_blocks,
    m_running_milli' = m_running_milli,
    sparse_valid_count' = sparse_valid_count,
    sparse_argmax_exact' = sparse_argmax_exact,
  }

  // ATTN-1 Anchor-First raises m_running monotonically
  action anchor_raise_max = {
    nondet new_m = Set(25000, 30000, 36000, 42000).oneOf()
    all {
      m_running_milli' = if (new_m > m_running_milli) new_m else m_running_milli,
      ws_subtiles_done' = ws_subtiles_done,
      ws_weight_loads' = ws_weight_loads,
      fwht_false_negatives' = fwht_false_negatives,
      fwht_skipped_blocks' = fwht_skipped_blocks,
      sparse_valid_count' = sparse_valid_count,
      sparse_argmax_exact' = sparse_argmax_exact,
    }
  }

  // ATTN-1 Conservative FWHT 1-Bit Short-Circuit check
  action fwht_eval_block = {
    nondet s_true = Set(-5000, 2000, 12000, 28000).oneOf()
    nondet margin = Set(1000, 3000, 5000).oneOf()
    val s_upper = s_true + margin
    val do_skip = (s_upper + THETA_ULP_MILLI) < m_running_milli
    val fn_hit = do_skip and ((s_true + THETA_ULP_MILLI) >= m_running_milli)
    all {
      fwht_skipped_blocks' = if (do_skip) fwht_skipped_blocks + 1 else fwht_skipped_blocks,
      fwht_false_negatives' = if (fn_hit) fwht_false_negatives + 1 else fwht_false_negatives,
      ws_subtiles_done' = ws_subtiles_done,
      ws_weight_loads' = ws_weight_loads,
      m_running_milli' = m_running_milli,
      sparse_valid_count' = sparse_valid_count,
      sparse_argmax_exact' = sparse_argmax_exact,
    }
  }

  // EXEC-5 Grammar-Pruned Sparse LM-Head
  action run_sparse_lm_head = {
    nondet nv = Set(16, 128, 512, 1024, 2048).oneOf()
    all {
      sparse_valid_count' = nv,
      sparse_argmax_exact' = ((nv >= 1) and (nv <= MAX_VALID_VOCAB) and (nv <= VOCAB_TOTAL)),
      ws_subtiles_done' = ws_subtiles_done,
      ws_weight_loads' = ws_weight_loads,
      fwht_false_negatives' = fwht_false_negatives,
      fwht_skipped_blocks' = fwht_skipped_blocks,
      m_running_milli' = m_running_milli,
    }
  }

  action step = any {
    run_ws256_tile,
    anchor_raise_max,
    fwht_eval_block,
    run_sparse_lm_head,
  }

  val inv_ws256_reuse =
    (WS256_SRAM <= HALF_CORE_LIMIT) and
    (GRAM_AMX_SRAM <= HALF_CORE_LIMIT) and
    (ws_subtiles_done == ws_weight_loads * 2)

  val inv_fwht_zero_fn = (fwht_false_negatives == 0)

  val inv_sparse_lm_head =
    sparse_argmax_exact and
    (sparse_valid_count >= 1) and
    (sparse_valid_count <= MAX_VALID_VOCAB)

  val inv_all = inv_ws256_reuse and inv_fwht_zero_fn and inv_sparse_lm_head
}
