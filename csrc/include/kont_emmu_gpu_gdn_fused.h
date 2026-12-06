/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Split-Stage Half-Core GPU Chunked-WY GDN &
 * Single-TG Fused DynK-Softmax + Parallel 6-Bucket Coalescer Contract
 * (`REQ-EMMU-50..51`, `csrc/include/kont_emmu_gpu_gdn_fused.h`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions).
 */

#ifndef KONT_EMMU_GPU_GDN_FUSED_H
#define KONT_EMMU_GPU_GDN_FUSED_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Per-head L2-resident Gram workspace: A[32*32] + B[32*32] + cum_a[32] + w_dec[32] + meta[4] */
#define KONT_GPU_GDN_GRAM_FLOATS_PER_HEAD  2116u
#define KONT_GPU_GDN_GRAM_BYTES_PER_HEAD   (KONT_GPU_GDN_GRAM_FLOATS_PER_HEAD * 4u)
#define KONT_GPU_FUSED_COALESCE_MAX_BATCH  256u
#define KONT_GPU_FUSED_COALESCE_MAX_EXPS   512u
#define KONT_GPU_FUSED_COALESCE_THREADS    256u

static inline uint64_t kont_gpu_gdn_gram_scratch_bytes(uint32_t n_heads) {
    return (uint64_t)n_heads * (uint64_t)KONT_GPU_GDN_GRAM_BYTES_PER_HEAD;
}

static inline int kont_gpu_gdn_use_t1_fast(uint32_t chunk_tokens,
                                           uint32_t commit_len,
                                           uint32_t read_only_eval) {
    if (chunk_tokens != 1u) return 0;
    if (commit_len > 1u) return 0;
    if (read_only_eval != 0u && commit_len != 0u) return 0;
    return 1;
}

/* Split-Stage Half-Core GPU Chunked-WY GDN Plan (`REQ-EMMU-50`):
 *   - Enforces immutable parent state when `read_only_eval != 0` (`commit_len == 0`).
 *   - Enforces sufficient L2-resident Gram workspace bytes (`scratch_bytes >= n_heads * 8464 B`). */
static inline int kont_gpu_gdn_split_plan_ok(uint32_t n_heads,
                                             uint32_t chunk_tokens,
                                             uint32_t commit_len,
                                             uint32_t d_k,
                                             uint32_t d_v,
                                             uint32_t read_only_eval,
                                             uint64_t scratch_bytes) {
    if (n_heads == 0u || n_heads > 64u) return 0;
    if (chunk_tokens == 0u || chunk_tokens > 32u) return 0;
    if (commit_len > chunk_tokens) return 0;
    if (read_only_eval != 0u && commit_len != 0u) return 0;
    if (d_k != 64u && d_k != 128u && d_k != 256u) return 0;
    if (d_v != 64u && d_v != 128u && d_v != 256u) return 0;
    if (chunk_tokens > 1u && scratch_bytes < kont_gpu_gdn_gram_scratch_bytes(n_heads)) return 0;
    return 1;
}

/* Single-TG Fused DynK-Softmax + Parallel 6-Bucket Coalescer Contract (`REQ-EMMU-51`):
 *   - Eliminates 1 full GPU pipeline barrier + intermediate `ids` DRAM read/write per layer!
 *   - Every active token `b < batch_tokens <= 256` maps 1:1 to a thread in the 256-thr TG. */
static inline int kont_gpu_fused_dynk_coalesce_ok(uint32_t batch_tokens,
                                                  uint32_t n_experts,
                                                  uint32_t top_k,
                                                  uint32_t k_min,
                                                  uint32_t thresh_bps,
                                                  uint32_t tg_threads) {
    if (batch_tokens == 0u || batch_tokens > KONT_GPU_FUSED_COALESCE_MAX_BATCH) return 0;
    if (n_experts == 0u || n_experts > KONT_GPU_FUSED_COALESCE_MAX_EXPS) return 0;
    if (top_k == 0u || top_k > 16u) return 0;
    if (k_min == 0u || k_min > top_k) return 0;
    if (thresh_bps < 5000u || thresh_bps > 10000u) return 0;
    if (tg_threads != KONT_GPU_FUSED_COALESCE_THREADS) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_GPU_GDN_FUSED_H */
