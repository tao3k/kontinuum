/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral GPU Chunked-WY GDN Linear-Recurrence, Open Hybrid
 * Prefill/Attention Schedule & Shared-Sparse Concurrent Overlap Contract
 * (`REQ-EMMU-48..49`, `csrc/include/kont_emmu_gpu_gdn_ws64.h`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions).
 *   - Semantically aligned with `ADR-0094` Chunked-WY GDN (immutable read-only
 *     eval `commit_len == 0` -> zero COW snapshots; `commit_len <= T` exact
 *     speculative prefix commit; division-free backward relative decay).
 */

#ifndef KONT_EMMU_GPU_GDN_WS64_H
#define KONT_EMMU_GPU_GDN_WS64_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_GPU_GDN_MAX_HEADS     64u
#define KONT_GPU_GDN_MAX_CHUNK     32u
#define KONT_GPU_GDN_MAX_DIM       256u
#define KONT_GPU_HYBRID_MAX_LAYERS 64u

/* Validate GPU Chunked-WY GDN plan (`REQ-EMMU-48`):
 *   - `read_only_eval != 0` MUST force `commit_len == 0` (immutable parent state!).
 *   - `commit_len` MUST satisfy `commit_len <= chunk_tokens` (`0` = zero-rollback reject). */
static inline int kont_gpu_gdn_wy_plan_ok(uint32_t n_heads,
                                          uint32_t chunk_tokens,
                                          uint32_t commit_len,
                                          uint32_t d_k,
                                          uint32_t d_v,
                                          uint32_t read_only_eval) {
    if (n_heads == 0u || n_heads > KONT_GPU_GDN_MAX_HEADS) return 0;
    if (chunk_tokens == 0u || chunk_tokens > KONT_GPU_GDN_MAX_CHUNK) return 0;
    if (commit_len > chunk_tokens) return 0;
    if (read_only_eval != 0u && commit_len != 0u) return 0;
    if (d_k != 64u && d_k != 128u && d_k != 256u) return 0;
    if (d_v != 64u && d_v != 128u && d_v != 256u) return 0;
    return 1;
}

/* Validate open-world hybrid layer-kind masks inside one Unified CB (`REQ-EMMU-48`):
 *   - Disjointness: no layer bit may appear in both `attn_mask` and `gdn_mask`.
 *   - Bounds: no mask bit may address `layer >= layer_count`. */
static inline int kont_gpu_hybrid_schedule_ok(uint32_t layer_count,
                                              uint64_t attn_mask,
                                              uint64_t gdn_mask) {
    if (layer_count == 0u || layer_count > KONT_GPU_HYBRID_MAX_LAYERS) return 0;
    if ((attn_mask & gdn_mask) != 0ULL) return 0;
    uint64_t valid_mask = (layer_count == 64u) ? ~0ULL : ((1ULL << layer_count) - 1ULL);
    if (((attn_mask | gdn_mask) & ~valid_mask) != 0ULL) return 0;
    return 1;
}

/* Validate concurrent Shared-Expert || Sparse-MoE overlap safety (`REQ-EMMU-49`):
 *   - Shared intermediate/output buffers MUST be strictly disjoint from Sparse
 *     buffers, and FP16-direct `x_norm_h` MUST be materialized before launch. */
static inline int kont_gpu_shared_sparse_overlap_ok(uint32_t sh_mid_disjoint,
                                                    uint32_t sh_out_disjoint,
                                                    uint32_t fp16_xnorm_ready,
                                                    uint32_t parallel_coalesce_threads) {
    if (sh_mid_disjoint == 0u || sh_out_disjoint == 0u) return 0;
    if (fp16_xnorm_ready == 0u) return 0;
    if (parallel_coalesce_threads == 0u || (parallel_coalesce_threads & 31u) != 0u ||
        parallel_coalesce_threads > 256u) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_GPU_GDN_WS64_H */
