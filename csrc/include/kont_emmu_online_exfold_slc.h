/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Online Adaptive GPU ExFold Router-Centroid
 * Self-Learning, Cross-Wave Hot-Expert SLC Residency Affinity Pinning, and
 * Zero-Penalty Context Ceiling Governor Contract (`REQ-EMMU-64..65`,
 * `ADR-0097`, `csrc/include/kont_emmu_online_exfold_slc.h`).
 *
 * Strict Hexagonal & Semantic Parameterized Design:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions,
 *     zero hardcoded tuning constants in symbol names).
 */

#ifndef KONT_EMMU_ONLINE_EXFOLD_SLC_H
#define KONT_EMMU_ONLINE_EXFOLD_SLC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_ONLINE_EXFOLD_BPS_SCALE      10000u
#define KONT_ONLINE_EXFOLD_MAX_EXPERTS    512u
#define KONT_ONLINE_EXFOLD_MAX_FANIN_CAP  8u

/* REQ-EMMU-64: Online Router-Centroid Cosine Loss Conversion (`0..10000` bps). */
static inline uint32_t kont_online_exfold_loss_bps(uint32_t cos_sim_bps) {
    if (cos_sim_bps >= KONT_ONLINE_EXFOLD_BPS_SCALE) return 0u;
    return KONT_ONLINE_EXFOLD_BPS_SCALE - cos_sim_bps;
}

/* REQ-EMMU-64: Online Adaptive GPU ExFold Router-Centroid Admission Predicate:
 *   - Dynamically built directly on GPU from in-layer `W_router` row cosine
 *     similarity with ZERO offline precomputed tables.
 *   - Admits folding cold expert `src_expert` -> SLC-pinned hot expert
 *     `dst_hot_expert` ONLY IF:
 *       1. Both indices are in-bounds and distinct (`src != dst`, no cycles),
 *       2. Target `dst_hot_expert` is actively SLC-pinned (`dst_is_slc_hot != 0`),
 *       3. Cosine similarity satisfies `min_cos_bps <= cos_sim_bps <= 10000`
 *          with `min_cos_bps > 0` (`min_cos_bps == 10000` enforces exact Audit-0ULP),
 *       4. Fan-in strictly respects `fanin_used < max_fanin <= 8`. */
static inline int kont_online_exfold_cosine_admit_ok(uint32_t src_expert,
                                                     uint32_t dst_hot_expert,
                                                     uint32_t n_experts,
                                                     uint32_t cos_sim_bps,
                                                     uint32_t min_cos_bps,
                                                     uint32_t dst_is_slc_hot,
                                                     uint32_t fanin_used,
                                                     uint32_t max_fanin) {
    if (n_experts == 0u || n_experts > KONT_ONLINE_EXFOLD_MAX_EXPERTS) return 0;
    if (src_expert >= n_experts || dst_hot_expert >= n_experts) return 0;
    if (src_expert == dst_hot_expert) return 0;
    if (dst_is_slc_hot == 0u) return 0;
    if (min_cos_bps == 0u || min_cos_bps > KONT_ONLINE_EXFOLD_BPS_SCALE) return 0;
    if (cos_sim_bps > KONT_ONLINE_EXFOLD_BPS_SCALE || cos_sim_bps < min_cos_bps) return 0;
    if (max_fanin == 0u || max_fanin > KONT_ONLINE_EXFOLD_MAX_FANIN_CAP) return 0;
    if (fanin_used >= max_fanin) return 0;
    return 1;
}

/* REQ-EMMU-65: Cross-Wave Hot-Expert SLC Residency Working-Set Budget Predicate:
 *   - Ensures `n_pinned_experts * expert_bytes <= slc_budget_bytes <= slc_total_bytes`
 *     with strict overflow protection and mandatory SLC headroom (`slc_budget_bytes < slc_total_bytes`
 *     when `require_headroom != 0`) so activations & GDN states never thrash SLC. */
static inline int kont_slc_hot_set_budget_ok(uint32_t n_pinned_experts,
                                             uint64_t expert_bytes,
                                             uint64_t slc_budget_bytes,
                                             uint64_t slc_total_bytes,
                                             uint32_t require_headroom) {
    if (n_pinned_experts == 0u || expert_bytes == 0ULL ||
        slc_budget_bytes == 0ULL || slc_total_bytes == 0ULL) return 0;
    if (slc_budget_bytes > slc_total_bytes) return 0;
    if (require_headroom != 0u && slc_budget_bytes == slc_total_bytes) return 0;
    /* Overflow-free 32-bit KiB-rounded check: n_pinned <= 512 (9b) * exp_kib <= 1,048,576 (20b) < 2^29 */
    if (n_pinned_experts > KONT_ONLINE_EXFOLD_MAX_EXPERTS) return 0;
    if (expert_bytes > (1ULL << 30)) return 0;
    uint32_t exp_kib = (uint32_t)((expert_bytes + 1023ULL) >> 10);
    uint64_t budget_kib = slc_budget_bytes >> 10;
    uint32_t ws_kib = n_pinned_experts * exp_kib;
    return ((uint64_t)ws_kib <= budget_kib) ? 1 : 0;
}

/* REQ-EMMU-65: Cross-Wave EMA Hot-Expert SLC Pinning Promotion Gate. */
static inline int kont_slc_pin_promote_ok(uint32_t ema_hits_q8,
                                          uint32_t promote_thresh_q8,
                                          uint32_t cur_pinned,
                                          uint32_t max_pinned) {
    if (max_pinned == 0u || max_pinned > KONT_ONLINE_EXFOLD_MAX_EXPERTS) return 0;
    if (cur_pinned >= max_pinned) return 0;
    if (promote_thresh_q8 == 0u) return 0;
    return (ema_hits_q8 >= promote_thresh_q8) ? 1 : 0;
}

/* REQ-EMMU-65: Zero-Penalty Context Ceiling Governor Predicate:
 *   - Models Stage-0 latency `T_stage0(L_ctx) = gdn_base_us + attn_slope_us_per_k * ctx_k_tokens`
 *     (O(1) GDN + O(L) Super32/ATTN-2/OOPP) and verifies whether Stage-0 remains 100% hidden
 *     behind `gpu_ffn_us` without overflow (`ctx_k_tokens <= 2048` = up to 2M context). */
static inline int kont_zero_penalty_ctx_hidden_ok(uint64_t gdn_base_us,
                                                  uint64_t attn_slope_us_per_k,
                                                  uint32_t ctx_k_tokens,
                                                  uint64_t gpu_ffn_us) {
    if (gpu_ffn_us == 0ULL || ctx_k_tokens == 0u || ctx_k_tokens > 2048u) return 0;
    if (attn_slope_us_per_k > 1000000ULL || gdn_base_us > gpu_ffn_us) return 0;
    /* 1,000,000 (20b) * 2048 (11b) <= 2,048,000,000 < UINT32_MAX (overflow-free 32-bit product!) */
    uint32_t attn_us = (uint32_t)attn_slope_us_per_k * ctx_k_tokens;
    return ((uint64_t)attn_us <= (gpu_ffn_us - gdn_base_us)) ? 1 : 0;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_ONLINE_EXFOLD_SLC_H */
