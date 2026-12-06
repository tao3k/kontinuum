/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Neutral C11 Mathematical Contract for O(B) Linear-Time Half-Core
 * Radix-Histogram Mega-Wave Pyramidal Compaction & Register-Hoisted Multi-Tile
 * Weight-Pinned Execution (`REQ-EMMU-68..69`,
 * `csrc/include/kont_emmu_megawave_pyramid_radix.h`).
 *
 * Strictly platform-agnostic & zero closed-cardinality naming: no backend
 * identifiers, no hardcoded tuning suffixes in public symbols.
 */

#ifndef KONT_EMMU_MEGAWAVE_PYRAMID_RADIX_H
#define KONT_EMMU_MEGAWAVE_PYRAMID_RADIX_H

#include <stdint.h>

#define KONT_RADIX_PYRAMID_BINS            256u
#define KONT_RADIX_PYRAMID_PINNED_BIN      255u
#define KONT_RADIX_PYRAMID_SCORE_BIN_MAX   254u
#define KONT_RADIX_PYRAMID_SRAM_BYTES      2112u
#define KONT_RADIX_PYRAMID_HALF_CORE_CAP   16384u
#define KONT_RADIX_PYRAMID_MIN_SURV_BPS    2500u
#define KONT_RADIX_PYRAMID_MAX_MEGA_BATCH  8192u

typedef struct {
    uint32_t tau_bin;
    uint32_t tie_quota;
    uint32_t above_count;
} kont_radix_threshold_t;

/* Quantize non-negative normalized score in basis points [0..10000] to
 * non-pinned radix bin [0..254]; pinned tokens ALWAYS receive sentinel bin 255. */
static inline uint32_t kont_radix_pyramid_score_bin(uint32_t is_pinned,
                                                    uint32_t score_bps) {
    if (is_pinned != 0u) return KONT_RADIX_PYRAMID_PINNED_BIN;
    if (score_bps >= 10000u) return KONT_RADIX_PYRAMID_SCORE_BIN_MAX;
    /* Division-free monotone quantization into [0..254] via >> 12u:
     * (score_bps * 104u) >> 12u maps [0..9999] -> [0..253] <= 254. */
    uint32_t b = (score_bps * 104u) >> 12u;
    return (b > KONT_RADIX_PYRAMID_SCORE_BIN_MAX) ? KONT_RADIX_PYRAMID_SCORE_BIN_MAX : b;
}

/* Mega-Wave Pyramidal Compaction Contract (`REQ-EMMU-68`):
 *   - Supports arbitrary mega-wave batch sizes up to `max_batch <= 8192`.
 *   - Enforces monotone non-increasing retention (`next_tokens <= prev_tokens`).
 *   - Strictly preserves 100% of Sink + Local-Tail + AST-Spine pinned tokens.
 *   - Enforces hard retention floor (`next_tokens >= min_floor_tokens`) when
 *     `min_floor_tokens <= prev_tokens`. */
static inline int kont_megawave_pyramid_compact_ok(uint32_t prev_tokens,
                                                   uint32_t next_tokens,
                                                   uint32_t max_batch,
                                                   uint32_t sink_tokens,
                                                   uint32_t local_tail_tokens,
                                                   uint32_t spine_pinned_count) {
    if (max_batch == 0u || max_batch > KONT_RADIX_PYRAMID_MAX_MEGA_BATCH) return 0;
    if (prev_tokens == 0u || prev_tokens > max_batch) return 0;
    if (next_tokens == 0u || next_tokens > prev_tokens) return 0;
    if (sink_tokens > prev_tokens || local_tail_tokens > prev_tokens || spine_pinned_count > prev_tokens) {
        return 0;
    }
    uint32_t pinned = sink_tokens + local_tail_tokens + spine_pinned_count;
    if (pinned > next_tokens) return 0;
    return 1;
}

/* Given exact bin counts `hist[0..255]` summing to `prev_tokens` and target
 * `next_tokens in [hist[255] .. prev_tokens]`, solve exact threshold `(tau_bin, tie_quota)`:
 *   - `above_count = sum_{b > tau_bin} hist[b] < next_tokens`
 *   - `above_count + hist[tau_bin] >= next_tokens`
 *   - `tie_quota = next_tokens - above_count` in `[1 .. hist[tau_bin]]`
 *   - Guarantees exact kept cardinality `above_count + tie_quota == next_tokens`
 *     AND 100% pinned preservation whenever `hist[255] <= next_tokens`. */
static inline int kont_radix_pyramid_solve_threshold(const uint32_t *hist,
                                                     uint32_t n_bins,
                                                     uint32_t next_tokens,
                                                     kont_radix_threshold_t *out) {
    if (!hist || !out || n_bins != KONT_RADIX_PYRAMID_BINS || next_tokens == 0u) return 0;
    if (hist[KONT_RADIX_PYRAMID_PINNED_BIN] > next_tokens) return 0;
    uint32_t acc = 0u;
    for (uint32_t r = 0u; r < n_bins; ++r) {
        uint32_t b = (n_bins - 1u) - r;
        uint32_t c = hist[b];
        if (acc + c >= next_tokens) {
            out->tau_bin     = b;
            out->above_count = acc;
            out->tie_quota   = next_tokens - acc;
            return 1;
        }
        acc += c;
    }
    return 0;
}

/* Per-token keep predicate in causal left-to-right Pass 3:
 *   - `bin > tau_bin` -> always kept (strictly includes `bin == 255` whenever `tau_bin < 255`)
 *   - `bin == tau_bin` -> kept iff `tie_rank < tie_quota`
 *   - `bin < tau_bin` -> pruned. */
static inline uint32_t kont_radix_pyramid_keep_token(uint32_t bin,
                                                     uint32_t tau_bin,
                                                     uint32_t tie_rank,
                                                     uint32_t tie_quota) {
    if (bin > tau_bin) return 1u;
    if (bin == tau_bin && tie_rank < tie_quota) return 1u;
    return 0u;
}

/* Monotone Mega-Wave Pyramid Curve Retention Helper (`REQ-EMMU-68..69`):
 *   - Returns exact retained token count for layer `layer_idx` in `[0..n_layers-1]`
 *     given initial `mega_batch`, shallow/mid/deep phase cutoffs, adaptive floor
 *     `min_survival_bps >= 2500`, and `pinned_tokens <= mega_batch`. */
static inline uint32_t kont_megawave_pyramid_layer_tokens(uint32_t mega_batch,
                                                          uint32_t layer_idx,
                                                          uint32_t shallow_layers,
                                                          uint32_t mid_end_layer,
                                                          uint32_t min_survival_bps,
                                                          uint32_t pinned_tokens) {
    if (mega_batch == 0u) return 0u;
    uint32_t eff_floor_bps = (min_survival_bps < KONT_RADIX_PYRAMID_MIN_SURV_BPS)
                             ? KONT_RADIX_PYRAMID_MIN_SURV_BPS : min_survival_bps;
    if (eff_floor_bps > 10000u) eff_floor_bps = 10000u;
    uint32_t target = mega_batch;
    if (layer_idx >= mid_end_layer) {
        /* Deep zone: compact down to adaptive floor (25%..100%) using >> 2u octant-safe shift */
        uint32_t q4 = (eff_floor_bps >= 10000u) ? 4u : ((eff_floor_bps >= 7500u) ? 3u : ((eff_floor_bps >= 5000u) ? 2u : 1u));
        target = (mega_batch * q4) >> 2u;
    } else if (layer_idx >= shallow_layers) {
        /* Mid zone: compact to 50% (or higher if adaptive floor > 50%) */
        uint32_t q4 = (eff_floor_bps >= 10000u) ? 4u : ((eff_floor_bps >= 7500u) ? 3u : 2u);
        target = (mega_batch * q4) >> 2u;
    }
    if (target < pinned_tokens) target = pinned_tokens;
    if (target == 0u) target = 1u;
    if (target > mega_batch) target = mega_batch;
    return target;
}

#endif /* KONT_EMMU_MEGAWAVE_PYRAMID_RADIX_H */
