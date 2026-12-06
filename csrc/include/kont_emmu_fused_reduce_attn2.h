/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Zero-Barrier Fused Reduce+Next-RMSNorm, M64 FP16-Input
 * Router, ATTN-2 Intensional Zero-Mask Predicate & OS Live VM Pressure Contract
 * (`REQ-EMMU-56..57`, `ADR-0097`, `csrc/include/kont_emmu_fused_reduce_attn2.h`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions).
 */

#ifndef KONT_EMMU_FUSED_REDUCE_ATTN2_H
#define KONT_EMMU_FUSED_REDUCE_ATTN2_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_FUSED_REDUCE_MAX_BATCH      512u
#define KONT_FUSED_REDUCE_MIN_HIDDEN     256u
#define KONT_FUSED_REDUCE_MAX_HIDDEN     4096u
#define KONT_FUSED_REDUCE_MAX_TOPK       16u

#define KONT_ROUTER_M64_MIN_BATCH        17u
#define KONT_ROUTER_M64_MAX_BATCH        512u
#define KONT_ROUTER_M64_MAX_EXPERTS      512u
#define KONT_ROUTER_M64_TILE_K           64u

#define KONT_ATTN2_DUSA_MASK_VALID_BITS  3u

#define KONT_OS_PRESSURE_NOMINAL         0u
#define KONT_OS_PRESSURE_WARN            1u
#define KONT_OS_PRESSURE_CRITICAL        2u
#define KONT_OS_PRESSURE_NOMINAL_PCT     25u
#define KONT_OS_PRESSURE_WARN_PCT        15u

#define KONT_PRESSURE_ROLE_PRIMARY       1u
#define KONT_PRESSURE_ROLE_AUX_DECISION  2u

/* REQ-EMMU-56: Zero-Barrier Fused Stage-5 Reduce + Next-Layer Stage-1 RMSNorm:
 *   - Allowed strictly iff `cur_B == next_B` (no compaction step-down across the
 *     layer boundary) AND `next_mutates_in_place == 0` (next layer's Stage 0 does
 *     not overwrite the residual buffer in place) AND `hidden_dim in [256..4096]`
 *     aligned to 32 (so 256 threads hold all elements in registers with zero
 *     DRAM re-read of `cur_out`) AND `1 <= top_k <= 16`. */
static inline int kont_gpu_fused_reduce_rmsnorm_ok(uint32_t cur_B,
                                                   uint32_t next_B,
                                                   uint32_t hidden_dim,
                                                   uint32_t top_k,
                                                   uint32_t next_mutates_in_place) {
    if (cur_B == 0u || cur_B > KONT_FUSED_REDUCE_MAX_BATCH) return 0;
    if (cur_B != next_B) return 0;
    if (next_mutates_in_place != 0u) return 0;
    if (hidden_dim < KONT_FUSED_REDUCE_MIN_HIDDEN ||
        hidden_dim > KONT_FUSED_REDUCE_MAX_HIDDEN ||
        (hidden_dim & 31u) != 0u) return 0;
    if (top_k == 0u || top_k > KONT_FUSED_REDUCE_MAX_TOPK) return 0;
    return 1;
}

/* REQ-EMMU-56: Disjoint Stage-0 (GDN / Separate-IO Attention) || Stage-2A/2B Overlap:
 *   - Allowed strictly iff Layer-(l-1)'s Fused Stage-5 ALREADY materialized Layer-l's
 *     `x_norm`, `x_norm_h`, and `sh_gate_s` before the layer-boundary barrier
 *     (`stage1_fused_by_prev != 0`) AND Layer-l's Stage-0 touches 100% disjoint buffers
 *     from FFN Stage-2A/2B (`is_gdn != 0` XOR `(is_attn != 0 && attn_disjoint_io != 0)`). */
static inline int kont_gpu_stage0_overlap_ok(uint32_t stage1_fused_by_prev,
                                             uint32_t is_gdn,
                                             uint32_t is_attn,
                                             uint32_t attn_disjoint_io) {
    if (stage1_fused_by_prev == 0u) return 0;
    if (is_gdn != 0u && is_attn != 0u) return 0; /* strictly mutually exclusive */
    if (is_gdn != 0u) return 1;
    if (is_attn != 0u && attn_disjoint_io != 0u) return 1;
    return 0;
}

/* REQ-EMMU-56: Half-Core M64 x N32 x K64 FP16-Input / FP32-Acc Router Contract:
 *   - Activated strictly for `batch_tokens in [17..512]`, `n_experts in [1..512]`,
 *     and `hidden_dim` a positive multiple of `K = 64`. */
static inline int kont_gpu_router_m64_fp16_ok(uint32_t batch_tokens,
                                              uint32_t n_experts,
                                              uint32_t hidden_dim) {
    if (batch_tokens < KONT_ROUTER_M64_MIN_BATCH ||
        batch_tokens > KONT_ROUTER_M64_MAX_BATCH) return 0;
    if (n_experts == 0u || n_experts > KONT_ROUTER_M64_MAX_EXPERTS) return 0;
    if (hidden_dim == 0u || (hidden_dim & (KONT_ROUTER_M64_TILE_K - 1u)) != 0u) return 0;
    return 1;
}

/* REQ-EMMU-57 (`ATTN-2`, ADR-0097 §3.2): Intensional Zero-Mask Predicate Attention:
 *   - Replaces O(N^2) materialized attention masks with a 3-instruction O(1)
 *     predicate over DFS tree intervals `[dfs_in, dfs_out]` and 2-bit Dusa
 *     mutual-exclusion polarity bitmasks (`0 = shared/base, 1 = branch-A, 2 = branch-B`).
 *   - Fail-closed on malformed intervals (`in > out`) or out-of-range masks (`> 3`).
 *   - Key `k` is visible to Query `q` strictly iff `k` is an ancestor of (or equal to)
 *     `q` in the DFS interval tree AND their Dusa branch polarities do not conflict. */
static inline int kont_attn2_intensional_visible(uint32_t q_dfs_in,
                                                 uint32_t q_dfs_out,
                                                 uint32_t q_dusa_mask,
                                                 uint32_t k_dfs_in,
                                                 uint32_t k_dfs_out,
                                                 uint32_t k_dusa_mask) {
    if (q_dfs_in > q_dfs_out || k_dfs_in > k_dfs_out) return 0;
    if ((q_dusa_mask & ~KONT_ATTN2_DUSA_MASK_VALID_BITS) != 0u) return 0;
    if ((k_dusa_mask & ~KONT_ATTN2_DUSA_MASK_VALID_BITS) != 0u) return 0;
    return (k_dfs_in <= q_dfs_in &&
            q_dfs_out <= k_dfs_out &&
            (q_dusa_mask & k_dusa_mask) == 0u) ? 1 : 0;
}

/* REQ-EMMU-57: Deterministic OS Live Memory Pressure Classification & Admission Gate:
 *   - `avail_pct >= 25` -> `NOMINAL (0)`
 *   - `15 <= avail_pct < 25` -> `WARN (1)` (blocks aux-decision models)
 *   - `avail_pct < 15` -> `CRITICAL (2)` (circuit-breaker open: blocks ALL new wirings) */
static inline uint32_t kont_os_pressure_level_from_avail_pct(uint32_t avail_pct) {
    if (avail_pct >= KONT_OS_PRESSURE_NOMINAL_PCT) return KONT_OS_PRESSURE_NOMINAL;
    if (avail_pct >= KONT_OS_PRESSURE_WARN_PCT)    return KONT_OS_PRESSURE_WARN;
    return KONT_OS_PRESSURE_CRITICAL;
}

static inline int kont_os_pressure_allows_role(uint32_t pressure_level,
                                               uint32_t model_role) {
    if (pressure_level >= KONT_OS_PRESSURE_CRITICAL) return 0;
    if (model_role == KONT_PRESSURE_ROLE_PRIMARY) return 1;
    if (model_role == KONT_PRESSURE_ROLE_AUX_DECISION) {
        return (pressure_level == KONT_OS_PRESSURE_NOMINAL) ? 1 : 0;
    }
    return 0;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_FUSED_REDUCE_ATTN2_H */
