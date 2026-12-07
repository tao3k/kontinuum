/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Neutral ISO C11 Contract for Continuous Convergence-Modulated Graded-K
 * Expert Budgeting (`REQ-EMMU-78`) and Same-Layer Exact Activation-Energy
 * Block-Sparse Down-Projection (`REQ-EMMU-79`).
 *
 * Zero platform-, vendor-, runtime-, or model-family-specific symbols.
 */

#ifndef KONT_EMMU_GRADED_K_BLOCK_SPARSE_H
#define KONT_EMMU_GRADED_K_BLOCK_SPARSE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_GRADED_K_BPS_SCALE              10000u
#define KONT_GRADED_K_MAX_CEIL_BPS           9500u
#define KONT_BLK_SPARSE_MAX_BLOCKS           16u
#define KONT_BLK_SPARSE_MIN_MASS_BPS         5000u
#define KONT_BLK_SPARSE_FULL_MASS_BPS        10000u

/* REQ-EMMU-78: Validate Graded-K budget contract parameters.
 * Audit/disabled mode (`graded_ceil_bps == 0` or `graded_floor == 0`) is always
 * valid when `top_k >= 1`. When enabled, strictly enforces:
 *   - `1 <= graded_floor < top_k`
 *   - `conv_tau_bps < graded_ceil_bps <= KONT_GRADED_K_MAX_CEIL_BPS`
 *   - `min_warmup_layers >= 1`
 */
static inline int kont_graded_k_cfg_valid(uint32_t top_k,
                                          uint32_t conv_tau_bps,
                                          uint32_t graded_ceil_bps,
                                          uint32_t graded_floor,
                                          uint32_t min_warmup_layers) {
    if (top_k == 0u || min_warmup_layers == 0u) return 0;
    if (graded_ceil_bps == 0u || graded_floor == 0u) return 1;
    if (graded_floor >= top_k) return 0;
    if (graded_ceil_bps <= conv_tau_bps || graded_ceil_bps > KONT_GRADED_K_MAX_CEIL_BPS) return 0;
    return 1;
}

/* REQ-EMMU-78: Compute monotone non-decreasing effective expert count `K_eff`.
 *   - Protected Spine / Audit / Warmup layers ALWAYS receive full `top_k`.
 *   - Below `conv_tau_bps` with `streak < max_skip_streak`: returns `0` (depth-skip).
 *   - At or above `graded_ceil_bps`: returns full `top_k`.
 *   - In the transition band `[conv_tau_bps, graded_ceil_bps)` (or on mandatory
 *     streak-break refresh where `streak >= max_skip_streak`): linearly scales
 *     monotonically in `[graded_floor, top_k]`.
 */
static inline uint32_t kont_graded_k_select_budget(uint32_t is_spine_protected,
                                                   uint32_t is_audit_mode,
                                                   uint32_t layer_local_idx,
                                                   uint32_t min_warmup_layers,
                                                   uint32_t rho_bps,
                                                   uint32_t prev_streak,
                                                   uint32_t max_skip_streak,
                                                   uint32_t conv_tau_bps,
                                                   uint32_t graded_ceil_bps,
                                                   uint32_t graded_floor,
                                                   uint32_t top_k) {
    if (top_k == 0u) return 0u;
    if (is_audit_mode != 0u || is_spine_protected != 0u) return top_k;
    if (layer_local_idx < min_warmup_layers) return top_k;

    if (conv_tau_bps > 0u && rho_bps < conv_tau_bps && prev_streak < max_skip_streak) {
        return 0u;
    }
    if (graded_ceil_bps == 0u || graded_floor == 0u || graded_floor >= top_k ||
        graded_ceil_bps <= conv_tau_bps || graded_ceil_bps > KONT_GRADED_K_MAX_CEIL_BPS) {
        return top_k;
    }
    if (rho_bps >= graded_ceil_bps) return top_k;

    uint32_t num = (rho_bps > conv_tau_bps) ? (rho_bps - conv_tau_bps) : 0u;
    uint32_t den = graded_ceil_bps - conv_tau_bps;
    uint32_t span = top_k - graded_floor;
    uint32_t delta = (span <= KONT_GRADED_K_BPS_SCALE)
        ? ((num * span) / den)
        : (uint32_t)(((uint64_t)num * (uint64_t)span) / (uint64_t)den);
    uint32_t k_eff = graded_floor + delta;
    if (k_eff < graded_floor) k_eff = graded_floor;
    if (k_eff > top_k) k_eff = top_k;
    return k_eff;
}

/* REQ-EMMU-79: Validate Same-Layer Activation-Energy Block-Sparse DN contract.
 * `energy_mass_bps == 0` or `>= 10000` means exact dense fallback.
 * When active (`KONT_BLK_SPARSE_MIN_MASS_BPS <= energy_mass_bps < 10000`),
 * enforces `1 <= min_active_blocks <= n_blocks <= KONT_BLK_SPARSE_MAX_BLOCKS`.
 */
static inline int kont_blk_sparse_dn_cfg_valid(uint32_t n_blocks,
                                               uint32_t energy_mass_bps,
                                               uint32_t min_active_blocks) {
    if (n_blocks == 0u || n_blocks > KONT_BLK_SPARSE_MAX_BLOCKS) return 0;
    if (energy_mass_bps == 0u || energy_mass_bps == KONT_BLK_SPARSE_FULL_MASS_BPS) return 1;
    if (energy_mass_bps < KONT_BLK_SPARSE_MIN_MASS_BPS ||
        energy_mass_bps > KONT_BLK_SPARSE_FULL_MASS_BPS) {
        return 0;
    }
    if (min_active_blocks == 0u || min_active_blocks > n_blocks) return 0;
    return 1;
}

/* REQ-EMMU-79: Deterministic greedy top-energy K-block bitmask selection.
 *   - Spine-protected groups (`grp_has_spine != 0`) or Audit/Full mode ALWAYS
 *     receive the full dense mask `(1u << n_blocks) - 1u`.
 *   - Otherwise selects highest-energy blocks (tie-break: lowest index) until
 *     BOTH `selected >= min_active_blocks` AND
 *     `cum_energy * 10000 >= tot_energy * energy_mass_bps` (or all blocks selected).
 */
static inline uint32_t kont_blk_sparse_select_mask(const uint32_t *block_energies,
                                                   uint32_t n_blocks,
                                                   uint32_t grp_has_spine,
                                                   uint32_t is_audit_mode,
                                                   uint32_t energy_mass_bps,
                                                   uint32_t min_active_blocks) {
    if (n_blocks == 0u || n_blocks > KONT_BLK_SPARSE_MAX_BLOCKS) return 0u;
    uint32_t full_mask = (n_blocks == 32u) ? 0xFFFFFFFFu : ((1u << n_blocks) - 1u);
    if (is_audit_mode != 0u || grp_has_spine != 0u || block_energies == 0 ||
        energy_mass_bps == 0u || energy_mass_bps >= KONT_BLK_SPARSE_FULL_MASS_BPS) {
        return full_mask;
    }
    uint32_t min_req = (min_active_blocks == 0u) ? 1u : min_active_blocks;
    if (min_req > n_blocks) min_req = n_blocks;

    uint64_t tot = 0ULL;
    for (uint32_t i = 0u; i < n_blocks; ++i) tot += (uint64_t)block_energies[i];
    if (tot == 0ULL) {
        return (1u << min_req) - 1u;
    }

    uint64_t rhs_scaled = tot * (uint64_t)energy_mass_bps;
    uint32_t mask = 0u;
    uint64_t cum = 0ULL;
    uint32_t chosen = 0u;
    for (uint32_t step = 0u; step < n_blocks; ++step) {
        if (chosen >= min_req && (cum * (uint64_t)KONT_BLK_SPARSE_FULL_MASS_BPS) >= rhs_scaled) break;
        uint32_t best_idx = n_blocks;
        uint32_t best_val = 0u;
        for (uint32_t i = 0u; i < n_blocks; ++i) {
            if (((mask >> i) & 1u) != 0u) continue;
            if (best_idx == n_blocks || block_energies[i] > best_val) {
                best_idx = i;
                best_val = block_energies[i];
            }
        }
        if (best_idx >= n_blocks) break;
        mask |= (1u << best_idx);
        cum += (uint64_t)best_val;
        chosen++;
    }
    return mask;
}

/* REQ-EMMU-79: Required per-bank telemetry buffer size in bytes for `n_groups` groups. */
static inline uint64_t kont_blk_sparse_telemetry_bytes(uint32_t max_groups) {
    /* `max_groups * KONT_BLK_SPARSE_MAX_BLOCKS` uint32 energies + `max_groups` uint32 prot flags */
    return (uint64_t)max_groups * (uint64_t)(KONT_BLK_SPARSE_MAX_BLOCKS + 1u) * (uint64_t)sizeof(uint32_t);
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_GRADED_K_BLOCK_SPARSE_H */
