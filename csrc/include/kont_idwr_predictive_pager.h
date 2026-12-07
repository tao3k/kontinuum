/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 7D Epistemic Predictive User-Space Pager (`F_RDADVISE` /
 * `MADV_WILLNEED` Lookahead + `MADV_FREE`/`MADV_DONTNEED` Eviction + XNU `mincore()`
 * Residency Telemetry) & 5D Bit-Plane Progressive Top-K Candidate Refinement
 * (`csrc/include/kont_idwr_predictive_pager.h`, `REQ-IDWR-69`). */

#ifndef KONT_IDWR_PREDICTIVE_PAGER_H
#define KONT_IDWR_PREDICTIVE_PAGER_H

#include "kont_idwr_head.h"
#include "kont_idwr_bitplane.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* 7D Epistemic Predictive User-Space Pager Benchmark on a real GGUF sparse pager:
 *   Compares OS blind demand paging vs proactive `lookahead_layers`-ahead
 *   `F_RDADVISE + MADV_WILLNEED` asynchronous prefetch + post-use `MADV_FREE /
 *   MADV_DONTNEED` cold-page eviction, verified via real XNU/POSIX `mincore()`!
 * `out_f64_6 = {blind_fault_ms, predictive_fault_ms, fault_speedup_x,
 *               mincore_hit_before_pct, mincore_hit_after_prefetch_pct, evicted_mb}`.
 * `out_u64_10 = {layers_tested, experts_prefetched, total_16k_pages,
 *                incore_before_pages, incore_after_prefetch_pages,
 *                evicted_cold_pages, lookahead_layers, anon_slab_bytes(0),
 *                os_page_size, nan_inf(0)}`. */
int32_t kont_idwr_predictive_pager_benchmark(kont_idwr_sparse_pager_t *pager,
                                             const uint32_t *eids_l_b_k,
                                             uint32_t total_layers,
                                             uint32_t wave_tokens,
                                             uint32_t k_max,
                                             uint32_t lookahead_layers,
                                             uint32_t max_cold_per_layer,
                                             double out_f64_6[6],
                                             uint64_t out_u64_10[10]);

/* 5D Bit-Plane Progressive Top-K Candidate Refinement:
 *   Phase 1: Screens ALL `row_count` rows for `wave_tokens` using ONLY `Plane-0`
 *            (`Plane-1` strictly UNMAPPED = 0 bytes!), selecting ONLY the Top-`topk_cand`
 *            candidate rows per token (`topk_cand << row_count`).
 *   Phase 2: Maps `Plane-1` zero-copy (`PROT_READ|MAP_SHARED`) and computes ONLY
 *            `dW1 * x` for those `topk_cand` candidate rows (`> 95%` Plane-1 I/O eliminated!),
 *            accumulating `y0 + dW1*x` with `0` Plane-0 recomputation, returning exact
 *            per-token `out_best_row_u32[b]` and `out_best_val_f32[b]`, then immediately
 *            evicting `Plane-1` via `MADV_DONTNEED + munmap`!
 * `out_f64_4 = {plane0_ms, refine_ms, total_ms, plane1_io_saving_pct}`.
 * `out_u64_8 = {row_count, topk_cand, unique_cand_rows, plane1_bytes_touched,
 *               plane1_bytes_total, plane0_recompute_ops(0), anon_slab_bytes(0), nan_inf}`. */
int32_t kont_idwr_bitplane_topk_refine(kont_idwr_bitplane_pager_t *bp,
                                       const float *x_f32,
                                       uint32_t wave_tokens,
                                       uint32_t row_start,
                                       uint32_t row_count,
                                       uint32_t topk_cand,
                                       uint32_t n_threads,
                                       uint32_t *out_best_row_u32,
                                       float *out_best_val_f32,
                                       double out_f64_4[4],
                                       uint64_t out_u64_8[8]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_IDWR_PREDICTIVE_PAGER_H */
