/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Neutral C11 Mathematical Contract for Layer-Stationary Weight-Amortized
 * Mega-Wave Execution, Adaptive Multi-Tile Bucket Promotion & Serpentine
 * Cross-Wave SLC Hot-Boundary Scheduling (`REQ-EMMU-66..67`,
 * `csrc/include/kont_emmu_megawave_slc_schedule.h`).
 *
 * Strictly platform-agnostic & zero closed-cardinality naming: no backend
 * identifiers, no hardcoded tuning suffixes in public symbols.
 */

#ifndef KONT_EMMU_MEGAWAVE_SLC_SCHEDULE_H
#define KONT_EMMU_MEGAWAVE_SLC_SCHEDULE_H

#include <stdint.h>

#define KONT_MEGAWAVE_BUCKET_CAP_STANDARD  128u
#define KONT_MEGAWAVE_BUCKET_CAP_MULTITILE 256u
#define KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX  7u
#define KONT_MEGAWAVE_COALESCE_SRAM_BYTES  12380u
#define KONT_MEGAWAVE_HALF_CORE_SRAM_CAP   16384u

typedef struct {
    uint32_t waves_fused;
    uint32_t base_wave_tokens;
    uint32_t batch_tokens;
    uint32_t top_k;
    uint32_t n_experts;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t group_cap;
    uint32_t max_groups_cap;
    uint32_t max_workspace_mib;
} kont_megawave_amortize_plan_t;

typedef struct {
    uint32_t enable_serpentine;
    uint32_t wave_parity;
    uint32_t enable_multitile_pin;
    uint32_t slc_pinned_experts;
} kont_slc_serpentine_schedule_t;

/* Exact upper bound on emitted expert groups across all adaptive buckets:
 * every full chunk consumes `group_cap` pairs, and each expert has at most one
 * partial remainder chunk -> `groups <= n_experts + (total_pairs / group_cap)`. */
static inline uint32_t kont_megawave_group_bound(uint32_t n_experts,
                                                 uint32_t total_pairs,
                                                 uint32_t group_cap) {
    if (group_cap == 0u) return 0xFFFFFFFFu;
    return n_experts + (total_pairs / group_cap);
}

/* Overflow-safe KiB estimate of per-wave transient GPU activation workspace:
 *   x_ping/pong (FP32) + xnorm/xnorm_h + sh_mid/sh_out + bmid/out_bk (FP16).
 * Uses bounded 32-bit KiB shifts so verification stays fast and exact. */
static inline uint32_t kont_megawave_workspace_kib(uint32_t batch_tokens,
                                                   uint32_t top_k,
                                                   uint32_t hidden_dim,
                                                   uint32_t ffn_dim) {
    if (batch_tokens == 0u || top_k == 0u || hidden_dim == 0u || ffn_dim == 0u) return 0u;
    if (batch_tokens > 8192u || top_k > 16u || hidden_dim > 16384u || ffn_dim > 16384u) {
        return 0xFFFFFFFFu;
    }
    uint32_t pairs = batch_tokens * top_k;
    /* Per-token bytes: x_ping(4H) + y_pong(4H) + xnorm(4H) + xnorm_h(2H) + sh_out(2H) + sh_mid(2F) = 16H + 2F */
    uint32_t tok_kib  = ((batch_tokens * ((hidden_dim >> 6u) + ((ffn_dim + 511u) >> 9u))) + 1u);
    /* Per-pair bytes: bmid(2F) + out_bk(2H) = 2*(H + F) -> divide by 1024 via >> 9u */
    uint32_t pair_kib = ((pairs * ((hidden_dim + ffn_dim + 511u) >> 9u)) + 1u);
    return tok_kib + pair_kib;
}

/* Live-RAM & OS-pressure safe admission check for Layer-Stationary Mega-Wave:
 * refuses multi-wave fusion (`waves_fused > 1`) whenever desktop memory pressure
 * is elevated (`os_pressure_level >= 2`) or transient workspace exceeds live headroom. */
static inline int kont_megawave_amortize_plan_ok(const kont_megawave_amortize_plan_t *p,
                                                 uint32_t live_avail_mib,
                                                 uint32_t min_headroom_mib,
                                                 uint32_t os_pressure_level) {
    if (!p) return 0;
    if (p->waves_fused == 0u || p->waves_fused > 8u) return 0;
    if (p->base_wave_tokens == 0u || p->base_wave_tokens > 4096u) return 0;
    if (p->batch_tokens != p->waves_fused * p->base_wave_tokens) return 0;
    if (p->batch_tokens > 8192u) return 0;
    if (p->top_k == 0u || p->top_k > 16u) return 0;
    if (p->n_experts == 0u || p->n_experts > 512u) return 0;
    if (p->group_cap != KONT_MEGAWAVE_BUCKET_CAP_STANDARD &&
        p->group_cap != KONT_MEGAWAVE_BUCKET_CAP_MULTITILE) return 0;
    if (p->max_groups_cap == 0u) return 0;
    uint32_t total_pairs = p->batch_tokens * p->top_k;
    if (kont_megawave_group_bound(p->n_experts, total_pairs, p->group_cap) > p->max_groups_cap) {
        return 0;
    }
    if (os_pressure_level >= 2u && p->waves_fused > 1u) return 0;
    uint32_t ws_kib = kont_megawave_workspace_kib(p->batch_tokens, p->top_k, p->hidden_dim, p->ffn_dim);
    if (ws_kib == 0xFFFFFFFFu) return 0;
    uint32_t ws_mib = (ws_kib + 1023u) >> 10u;
    if (ws_mib > p->max_workspace_mib) return 0;
    if (live_avail_mib < min_headroom_mib) return 0;
    if (ws_mib > (live_avail_mib - min_headroom_mib)) return 0;
    return 1;
}

/* Adaptive semantic bucket selector (0..6): monotone in `group_tokens`,
 * promotes groups > 128 to multi-tile weight-pinned bucket 6 only when
 * `max_group_cap >= KONT_MEGAWAVE_BUCKET_CAP_MULTITILE`. */
static inline uint32_t kont_megawave_adaptive_bucket_index(uint32_t group_tokens,
                                                           uint32_t max_group_cap) {
    if (group_tokens <= 4u)   return 0u;
    if (group_tokens <= 8u)   return 1u;
    if (group_tokens <= 16u)  return 2u;
    if (group_tokens <= 32u)  return 3u;
    if (group_tokens <= 64u)  return 4u;
    if (group_tokens <= 128u || max_group_cap < KONT_MEGAWAVE_BUCKET_CAP_MULTITILE) return 5u;
    return 6u;
}

/* Serpentine Cross-Wave SLC Hot-Boundary phase selector (`0` = first pass, `1` = second pass):
 *   - Even wave (`parity == 0`): Cold (`0`) -> pass 0 (first), SLC-Hot (`1`) -> pass 1 (last, warms SLC!)
 *   - Odd  wave (`parity == 1`): SLC-Hot (`1`) -> pass 0 (first, hits warm SLC!), Cold (`0`) -> pass 1 (last).
 * Exact 2-pass bijection: every expert is assigned to exactly one pass in `{0, 1}`. */
static inline uint32_t kont_slc_serpentine_phase_for_expert(uint32_t is_slc_hot,
                                                            uint32_t wave_parity) {
    uint32_t hot_bit = (is_slc_hot != 0u) ? 1u : 0u;
    uint32_t par_bit = wave_parity & 1u;
    return hot_bit ^ par_bit;
}

/* Bounds-checked AST spine protection bit lookup (safe for arbitrary mega-wave batch sizes). */
static inline uint32_t kont_megawave_spine_bit_is_set(const uint32_t *spine_bits,
                                                      uint32_t spine_bit_count,
                                                      uint32_t orig_tok) {
    if (!spine_bits || orig_tok >= spine_bit_count) return 0u;
    return (spine_bits[orig_tok >> 5u] >> (orig_tok & 31u)) & 1u;
}

/* Theoretical DRAM weight-read amortization factor in basis points (10000 = 1.00x). */
static inline uint32_t kont_megawave_weight_reuse_gain_bps(uint32_t waves_fused) {
    if (waves_fused == 0u) return 10000u;
    if (waves_fused > 8u)  return 80000u;
    return waves_fused * 10000u;
}

#endif /* KONT_EMMU_MEGAWAVE_SLC_SCHEDULE_H */
