/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral WS256 Weight-Pinned Multi-Tile Reuse, Tiled GDN Gram,
 * ATTN-1 FWHT 1-Bit Sign-Sketch Short-Circuit & EXEC-5 Grammar-Pruned Sparse
 * LM-Head Contract (`REQ-EMMU-54..55`, `ADR-0097`,
 * `csrc/include/kont_emmu_ws256_fwht_lmhead.h`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions).
 */

#ifndef KONT_EMMU_WS256_FWHT_LMHEAD_H
#define KONT_EMMU_WS256_FWHT_LMHEAD_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_WS_MULTITILE_SUBTILE_M      128u
#define KONT_WS_MULTITILE_MAX_GROUP_CAP  256u
#define KONT_FWHT_1BIT_DIM_D256          256u
#define KONT_FWHT_1BIT_SKETCH_BYTES      32u
#define KONT_SPARSE_LMHEAD_MAX_VALID     2048u
#define KONT_SPARSE_LMHEAD_MAX_VOCAB     524288u
#define KONT_SPARSE_LMHEAD_MAX_BATCH     512u

/* REQ-EMMU-54: Weight-Pinned Multi-Tile Reuse Plan (`group_cap = 256 = 2 x 128`):
 * streams 2 contiguous 128-token sub-tiles against ONE pinned weight tile in
 * SRAM -> 2x fewer weight DRAM reads & dequantizations with 0 extra SRAM! */
static inline int kont_gpu_ws_multitile_plan_ok(uint32_t group_cap,
                                                uint32_t subtile_m,
                                                uint32_t hidden_dim,
                                                uint32_t ffn_dim) {
    if (subtile_m != KONT_WS_MULTITILE_SUBTILE_M) return 0;
    if (group_cap != 128u && group_cap != KONT_WS_MULTITILE_MAX_GROUP_CAP) return 0;
    if ((group_cap % subtile_m) != 0u) return 0;
    if (hidden_dim == 0u || (hidden_dim & 31u) != 0u) return 0;
    if (ffn_dim == 0u || (ffn_dim & 31u) != 0u) return 0;
    return 1;
}

/* REQ-EMMU-54: Tiled Matrix-Engine GDN Stage-A Gram Contract (`K*K^T` & `Q*K^T`):
 * loads Q and K ONCE per head instead of 528 scalar re-reads! */
static inline int kont_gpu_gdn_gram_tiled_plan_ok(uint32_t n_heads,
                                                  uint32_t chunk_tokens,
                                                  uint32_t d_k) {
    if (n_heads == 0u || n_heads > 64u) return 0;
    if (chunk_tokens < 2u || chunk_tokens > 32u) return 0;
    if (d_k != 64u && d_k != 128u && d_k != 256u) return 0;
    return 1;
}

/* REQ-EMMU-55 (`ATTN-1`): Conservative FWHT 1-Bit Sign-Sketch Short-Circuit:
 *   - Requires `head_dim == 256` and `sketch_bytes == 32` (256-bit sketch).
 *   - Zero-false-negative skip allowed strictly iff `margin_nonneg != 0`
 *     (`s_true <= s_upper`) AND `s_upper + theta_ulp < m_running` (in milli-units). */
static inline int kont_fwht_1bit_plan_ok(uint32_t head_dim,
                                         uint32_t sketch_bytes,
                                         uint32_t n_blocks) {
    if (head_dim != KONT_FWHT_1BIT_DIM_D256) return 0;
    if (sketch_bytes != KONT_FWHT_1BIT_SKETCH_BYTES) return 0;
    if (n_blocks == 0u || n_blocks > 2048u) return 0;
    return 1;
}

static inline int kont_fwht_1bit_can_skip(int64_t s_upper_milli,
                                          int64_t theta_ulp_milli,
                                          int64_t m_running_milli,
                                          uint32_t margin_nonneg) {
    if (margin_nonneg == 0u) return 0;
    if (theta_ulp_milli <= 0) return 0;
    return ((s_upper_milli + theta_ulp_milli) < m_running_milli) ? 1 : 0;
}

/* REQ-EMMU-55 (`EXEC-5`): Grammar-Pruned Sparse LM-Head Projection Contract:
 *   - Projects strictly `valid_ids[0 .. n_valid - 1]` (`1 <= n_valid <= 2,048`)
 *     out of `vocab_size` (152K..262K+), preserving exact constrained argmax
 *     while eliminating up to 99% of vocabulary projection bandwidth. */
static inline int kont_sparse_lm_head_plan_ok(uint32_t vocab_size,
                                              uint32_t n_valid,
                                              uint32_t hidden_dim,
                                              uint32_t batch_tokens) {
    if (vocab_size == 0u || vocab_size > KONT_SPARSE_LMHEAD_MAX_VOCAB) return 0;
    if (n_valid == 0u || n_valid > KONT_SPARSE_LMHEAD_MAX_VALID || n_valid > vocab_size) return 0;
    if (hidden_dim == 0u || (hidden_dim & 31u) != 0u) return 0;
    if (batch_tokens == 0u || batch_tokens > KONT_SPARSE_LMHEAD_MAX_BATCH) return 0;
    return 1;
}

static inline uint32_t kont_sparse_lm_head_bw_saved_bps(uint32_t vocab_size, uint32_t n_valid) {
    if (vocab_size == 0u || n_valid >= vocab_size) return 0u;
    return (uint32_t)(((uint64_t)(vocab_size - n_valid) * 10000ULL) / (uint64_t)vocab_size);
}

/* REQ-EMMU-55 (OS-Headroom & Single-Primary Mutual-Exclusion Guardrail):
 *   - Enforces AT MOST ONE primary generator model wired at any instant (`active_primaries <= 1`).
 *   - Allows an auxiliary decision/scout model ONLY within `aux_cap_bytes` (e.g. <= 4 GiB).
 *   - Enforces mandatory desktop OS headroom (`os_reserve_bytes >= total_ram_bytes / 4`,
 *     e.g. >= 8..10 GiB reserved on 32 GiB systems) so interactive OS fluidity never stalls. */
#define KONT_MODEL_ROLE_PRIMARY       1u
#define KONT_MODEL_ROLE_AUX_DECISION  2u

typedef struct {
    uint64_t total_ram_bytes;
    uint64_t os_reserve_bytes;
    uint64_t aux_cap_bytes;
    uint64_t wired_bytes;
    uint32_t active_primaries;
    uint32_t active_aux;
} kont_residency_admission_guard_t;

static inline int kont_residency_guard_init(kont_residency_admission_guard_t *g,
                                            uint64_t total_ram_bytes,
                                            uint64_t os_reserve_bytes,
                                            uint64_t aux_cap_bytes) {
    if (!g || total_ram_bytes == 0ULL) return 0;
    /* Mandatory >= 25% physical RAM reserved strictly for OS & desktop workloads */
    if (os_reserve_bytes < (total_ram_bytes / 4ULL) || os_reserve_bytes >= total_ram_bytes) return 0;
    if (aux_cap_bytes > (total_ram_bytes - os_reserve_bytes)) return 0;
    g->total_ram_bytes  = total_ram_bytes;
    g->os_reserve_bytes = os_reserve_bytes;
    g->aux_cap_bytes    = aux_cap_bytes;
    g->wired_bytes      = 0ULL;
    g->active_primaries = 0u;
    g->active_aux       = 0u;
    return 1;
}

static inline int kont_residency_guard_admit(kont_residency_admission_guard_t *g,
                                             uint32_t role,
                                             uint64_t model_bytes) {
    if (!g || model_bytes == 0ULL) return 0;
    if (g->os_reserve_bytes < (g->total_ram_bytes / 4ULL) ||
        g->os_reserve_bytes >= g->total_ram_bytes) return 0;
    uint64_t budget = g->total_ram_bytes - g->os_reserve_bytes;
    if (model_bytes > budget || g->wired_bytes > budget - model_bytes) return 0;
    if (role == KONT_MODEL_ROLE_PRIMARY) {
        if (g->active_primaries >= 1u) return 0; /* HARD FAIL-CLOSED: NEVER 2 primary models! */
        g->active_primaries += 1u;
        g->wired_bytes += model_bytes;
        return 1;
    }
    if (role == KONT_MODEL_ROLE_AUX_DECISION) {
        if (g->active_aux >= 1u || model_bytes > g->aux_cap_bytes) return 0;
        g->active_aux += 1u;
        g->wired_bytes += model_bytes;
        return 1;
    }
    return 0;
}

static inline int kont_residency_guard_release(kont_residency_admission_guard_t *g,
                                               uint32_t role,
                                               uint64_t model_bytes) {
    if (!g || model_bytes > g->wired_bytes) return 0;
    if (role == KONT_MODEL_ROLE_PRIMARY && g->active_primaries >= 1u) {
        g->active_primaries -= 1u;
        g->wired_bytes -= model_bytes;
        return 1;
    }
    if (role == KONT_MODEL_ROLE_AUX_DECISION && g->active_aux >= 1u) {
        g->active_aux -= 1u;
        g->wired_bytes -= model_bytes;
        return 1;
    }
    return 0;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_WS256_FWHT_LMHEAD_H */
