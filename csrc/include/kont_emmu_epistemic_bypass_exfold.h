/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Epistemic Shared-Only Bypass (`K_eff = 0`),
 * Dynamic Wave-Local Hot-Set Cold-Tail Consolidation (`ExFold-2`), and
 * Semantic Entropy-Adaptive OOPP Survival Contract (`REQ-EMMU-62..63`,
 * `ADR-0097`, `csrc/include/kont_emmu_epistemic_bypass_exfold.h`).
 *
 * Strict Hexagonal & Semantic Parameterized Design:
 *   - Pure C11 contract predicates (zero Scheme/Gambit symbols, zero env-var
 *     reads, zero model-family names, zero vendor-specific assumptions,
 *     zero hardcoded tuning constants in symbol names).
 */

#ifndef KONT_EMMU_EPISTEMIC_BYPASS_EXFOLD_H
#define KONT_EMMU_EPISTEMIC_BYPASS_EXFOLD_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_BPS_SCALE              10000u
#define KONT_EXFOLD_MAX_FANIN_CAP   8u

/* REQ-EMMU-62: Epistemic Shared-Only Bypass Selector (`OOPP-4`):
 *   - Protected Spine / Sink / Local-Tail tokens (`is_protected_spine != 0`)
 *     are STRICTLY IMMUNE and MUST retain `k_eff >= k_min_protected >= 1`.
 *   - Audit-0ULP exact mode (`bypass_tau_bps == 0`) disables bypass globally.
 *   - Non-protected low-surprisal tokens (`surprisal_bps < bypass_tau_bps`)
 *     return `0` (Shared-Expert + Residual only, 0 sparse DRAM fetches). */
static inline uint32_t kont_epistemic_bypass_select_k(uint32_t is_protected_spine,
                                                      uint32_t surprisal_bps,
                                                      uint32_t bypass_tau_bps,
                                                      uint32_t k_min_protected,
                                                      uint32_t k_min_normal,
                                                      uint32_t k_max) {
    if (k_max == 0u) return 0u;
    uint32_t eff_prot = (k_min_protected == 0u) ? 1u : k_min_protected;
    if (eff_prot > k_max) eff_prot = k_max;
    uint32_t eff_norm = (k_min_normal == 0u) ? 1u : k_min_normal;
    if (eff_norm > k_max) eff_norm = k_max;

    if (is_protected_spine != 0u) {
        return eff_prot;
    }
    if (bypass_tau_bps > 0u && bypass_tau_bps <= KONT_BPS_SCALE &&
        surprisal_bps < bypass_tau_bps) {
        return 0u;
    }
    return eff_norm;
}

/* REQ-EMMU-62: Dynamic Wave-Local Hot-Set Cold-Tail Consolidation (`ExFold-2`):
 *   - A cold tail expert `src_expert` may fold into `dst_hot_expert` ONLY IF:
 *       1. Audit-0ULP is not active (`tau_fold_bps > 0 && loss_bps < tau_fold_bps`),
 *       2. Zero protected-spine tokens routed to `src_expert` (`src_prot_count == 0`),
 *       3. `src_expert` is genuinely cold (`0 < src_count <= cold_tail_max`),
 *       4. `dst_hot_expert` is distinct, in-bounds, and ALREADY HOT in this wave
 *          (`dst_hot_count >= min_hot_tokens`), guaranteeing ZERO new DRAM fetches,
 *       5. Bounded fan-in (`fanin_used < max_fanin <= KONT_EXFOLD_MAX_FANIN_CAP`). */
static inline int kont_exfold_hot_tail_consolidate_ok(uint32_t src_expert,
                                                      uint32_t dst_hot_expert,
                                                      uint32_t n_experts,
                                                      uint32_t src_count,
                                                      uint32_t src_prot_count,
                                                      uint32_t cold_tail_max,
                                                      uint32_t dst_hot_count,
                                                      uint32_t min_hot_tokens,
                                                      uint32_t loss_bps,
                                                      uint32_t tau_fold_bps,
                                                      uint32_t fanin_used,
                                                      uint32_t max_fanin) {
    if (n_experts == 0u || src_expert >= n_experts || dst_hot_expert >= n_experts) return 0;
    if (src_expert == dst_hot_expert) return 0;
    if (tau_fold_bps == 0u || tau_fold_bps > KONT_BPS_SCALE) return 0;
    if (loss_bps >= tau_fold_bps) return 0;
    if (src_prot_count != 0u) return 0;
    if (cold_tail_max == 0u || src_count == 0u || src_count > cold_tail_max) return 0;
    if (min_hot_tokens <= cold_tail_max || dst_hot_count < min_hot_tokens) return 0;
    if (max_fanin == 0u || max_fanin > KONT_EXFOLD_MAX_FANIN_CAP) return 0;
    if (fanin_used >= max_fanin) return 0;
    return 1;
}

/* REQ-EMMU-62: Monotonic DRAM Expert-Fetch Reduction & Cap Safety Predicate. */
static inline int kont_dram_fetch_reduction_ok(uint32_t folded_unique_experts,
                                               uint32_t raw_unique_experts,
                                               uint32_t n_experts) {
    if (n_experts == 0u) return 0;
    if (raw_unique_experts > n_experts) return 0;
    if (folded_unique_experts > raw_unique_experts) return 0;
    return 1;
}

/* REQ-EMMU-63: Semantic Entropy-Adaptive OOPP-2 Survival Floor Selector:
 *   - High-surprisal reasoning waves automatically expand token retention toward
 *     `max_survival_bps` (up to 10,000 bps = 100% lossless); low-surprisal bulk
 *     waves compact cleanly down to `min_survival_bps` (>= 1,500 bps hard floor).
 *   - Division-free 8-octant exact monotonic interpolation (`>> 3u`, 0 hardware div). */
static inline uint32_t kont_oopp_surprisal_octant(uint32_t surp_bps) {
    if (surp_bps >= 10000u) return 8u;
    if (surp_bps >=  8750u) return 7u;
    if (surp_bps >=  7500u) return 6u;
    if (surp_bps >=  6250u) return 5u;
    if (surp_bps >=  5000u) return 4u;
    if (surp_bps >=  3750u) return 3u;
    if (surp_bps >=  2500u) return 2u;
    if (surp_bps >=  1250u) return 1u;
    return 0u;
}

static inline uint32_t kont_oopp_adaptive_survival_bps(uint32_t wave_surprisal_bps,
                                                       uint32_t min_survival_bps,
                                                       uint32_t max_survival_bps) {
    uint32_t lo = (min_survival_bps < 1500u) ? 1500u : min_survival_bps;
    if (lo > KONT_BPS_SCALE) lo = KONT_BPS_SCALE;
    uint32_t hi = (max_survival_bps > KONT_BPS_SCALE) ? KONT_BPS_SCALE : max_survival_bps;
    if (hi < lo) hi = lo;
    uint32_t oct = kont_oopp_surprisal_octant(wave_surprisal_bps);
    uint32_t span = hi - lo;
    uint32_t delta = (span * oct) >> 3u;
    return lo + delta;
}

/* REQ-EMMU-63: Parallel Prefix-Sum Coalescer Bounds & Spine Immunity Predicate. */
static inline int kont_epistemic_coalesce_plan_ok(uint32_t batch_tokens,
                                                  uint32_t max_batch,
                                                  uint32_t n_experts,
                                                  uint32_t top_k,
                                                  uint32_t bypass_tau_bps,
                                                  uint32_t tau_fold_bps) {
    if (batch_tokens == 0u || max_batch == 0u || batch_tokens > max_batch || max_batch > 4096u) return 0;
    if (n_experts == 0u || n_experts > 512u) return 0;
    if (top_k == 0u || top_k > 16u || top_k > n_experts) return 0;
    if (bypass_tau_bps > KONT_BPS_SCALE || tau_fold_bps > KONT_BPS_SCALE) return 0;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_EPISTEMIC_BYPASS_EXFOLD_H */
