/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-3 Platform-Neutral Mass-Preserving Dynamic Top-K / Confidence-Gated
 * Router Pruning Contract (`csrc/include/kont_emmu_dynamic_topk.h`, `REQ-EMMU-45`).
 *
 * Strict Hexagonal Plane Separation:
 *   - Pure C11 integer-basis-point (`0..10000` bps) cumulative mass contract
 *     (zero Scheme/Gambit symbols, zero env-var reads, zero model-family names,
 *     zero vendor-specific assumptions).
 *   - Given descending router Top-K probabilities `w_bps[0..k_max-1]` summing to
 *     `10000` bps, selects the smallest `k_eff in [k_min, k_max]` whose prefix
 *     sum reaches `mass_threshold_bps`, and marks pruned slots `[k_eff..k_max-1]`
 *     with `KONT_VPT_PRUNED_EXPERT_ID` so downstream sparse coalescers skip them
 *     at zero FLOPs and zero memory traffic.
 *   - Setting `mass_threshold_bps == 10000u` (or `k_min == k_max`) guarantees
 *     100% exact full-K execution with zero pruning.
 */

#ifndef KONT_EMMU_DYNAMIC_TOPK_H
#define KONT_EMMU_DYNAMIC_TOPK_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_DYN_TOPK_MAX_K            16u
#define KONT_DYN_TOPK_BPS_SCALE        10000u
#define KONT_DYN_TOPK_MIN_THRESH_BPS   5000u
#define KONT_VPT_PRUNED_EXPERT_ID      0xFFFFFFFFu

typedef struct kont_dyn_topk_policy {
    uint32_t k_min;              /* Guaranteed minimum active experts per token (1..k_max). */
    uint32_t k_max;              /* Maximum routed experts per token (1..16). */
    uint32_t mass_threshold_bps; /* Cumulative probability mass floor in basis points (5000..10000). */
} kont_dyn_topk_policy_t;

typedef struct kont_dyn_topk_decision {
    uint32_t k_eff;              /* Selected active expert count in [k_min, k_max]. */
    uint32_t retained_mass_bps;  /* Exact retained cumulative mass in bps (>= threshold or full K). */
    uint32_t pruned_count;       /* Exact number of pruned tail slots (k_max - k_eff). */
} kont_dyn_topk_decision_t;

static inline int kont_dyn_topk_policy_ok(const kont_dyn_topk_policy_t *p) {
    if (!p) return 0;
    if (p->k_max == 0u || p->k_max > KONT_DYN_TOPK_MAX_K) return 0;
    if (p->k_min == 0u || p->k_min > p->k_max) return 0;
    if (p->mass_threshold_bps < KONT_DYN_TOPK_MIN_THRESH_BPS ||
        p->mass_threshold_bps > KONT_DYN_TOPK_BPS_SCALE) return 0;
    return 1;
}

/* Fail-closed mass-preserving prefix selection over descending router weights
 * `sorted_w_bps[0..k_max-1]` (`sum == 10000` bps, monotone non-increasing).
 * Returns 0 on success, -1 on invalid inputs or non-monotone/malformed distribution. */
static inline int kont_dyn_topk_select_bps(const kont_dyn_topk_policy_t *p,
                                           const uint32_t *sorted_w_bps,
                                           uint32_t *out_renorm_bps,
                                           kont_dyn_topk_decision_t *out_dec) {
    if (!kont_dyn_topk_policy_ok(p) || !sorted_w_bps || !out_dec) return -1;

    uint32_t total = 0u;
    for (uint32_t i = 0u; i < p->k_max; ++i) {
        uint32_t w = sorted_w_bps[i];
        if (w > KONT_DYN_TOPK_BPS_SCALE) return -1;
        if (i > 0u && w > sorted_w_bps[i - 1u]) return -1;
        if (total > KONT_DYN_TOPK_BPS_SCALE - w) return -1;
        total += w;
    }
    if (total != KONT_DYN_TOPK_BPS_SCALE) return -1;

    uint32_t cum = 0u;
    uint32_t keff = p->k_max;
    if (p->mass_threshold_bps == KONT_DYN_TOPK_BPS_SCALE || p->k_min == p->k_max) {
        cum = total;
        keff = p->k_max;
    } else {
        for (uint32_t i = 0u; i < p->k_max; ++i) {
            cum += sorted_w_bps[i];
            if (i + 1u >= p->k_min && cum >= p->mass_threshold_bps) {
                keff = i + 1u;
                break;
            }
        }
    }

    if (out_renorm_bps) {
        uint32_t acc_rn = 0u;
        for (uint32_t i = 0u; i < p->k_max; ++i) {
            if (i < keff) {
                uint32_t rn = (uint32_t)(((uint64_t)sorted_w_bps[i] * (uint64_t)KONT_DYN_TOPK_BPS_SCALE) / (uint64_t)cum);
                out_renorm_bps[i] = rn;
                acc_rn += rn;
            } else {
                out_renorm_bps[i] = 0u;
            }
        }
        /* Absorb exact integer division remainder into rank-0 expert so sum == 10000 bps. */
        if (keff > 0u && acc_rn < KONT_DYN_TOPK_BPS_SCALE) {
            out_renorm_bps[0] += (KONT_DYN_TOPK_BPS_SCALE - acc_rn);
        }
    }

    out_dec->k_eff = keff;
    out_dec->retained_mass_bps = cum;
    out_dec->pruned_count = p->k_max - keff;
    return 0;
}

/* Pruned-slot guard: returns 1 iff `expert_id` is an active routed expert (< n_experts)
 * and NOT the pruned sentinel `KONT_VPT_PRUNED_EXPERT_ID`. */
static inline int kont_dyn_topk_slot_active(uint32_t expert_id, uint32_t n_experts) {
    return (expert_id != KONT_VPT_PRUNED_EXPERT_ID && expert_id < n_experts) ? 1 : 0;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_DYNAMIC_TOPK_H */
