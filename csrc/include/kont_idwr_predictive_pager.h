/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 5D Bit-Plane Progressive Top-K Candidate Refinement SIMD Sidecar
 * (`csrc/include/kont_idwr_predictive_pager.h`, `REQ-IDWR-69` -> `REQ-IDWR-107`).
 *   The 7D predictive lookahead pager orchestration now runs natively on the Scheme
 *   foundation (`server/idwr-mesh/predictive-pager.ss`) over `kont_idwr_os_span_*`. */

#ifndef KONT_IDWR_PREDICTIVE_PAGER_H
#define KONT_IDWR_PREDICTIVE_PAGER_H

#include "kont_idwr_head.h"
#include "kont_idwr_bitplane.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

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
