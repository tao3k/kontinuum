/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure C11 Hot-Path Kernel Contracts for Round 17 (`M12` + `M13`):
 *   - M12: Wait-Free Boehm C11 Seqlock + Lazy-Epoch LRU + 16x128B Sharded
 *     Lineage Pool (`csrc/core/lineage_pool.c`)
 *   - M13: Exact 0-ULP 16-Wide SIMD Finite Block-Skip Argmax & Threshold Filter
 *     (`csrc/core/sampler.c`) + Wait-Free M7 SPSC Batch Logits Sampling
 *
 * Built atop `csrc/include/platform/platform.h`.
 * Grounded in `SingleHostSeqlockLineageAndSimdSamplerSafety.lean` (10/10 -> 130/130)
 * and CBMC `seqlock-lineage-and-simd-sampler-c11/harness.c` (8/8 -> 91/91).
 */

#ifndef KONT_HOTPATH_KERNELS_H
#define KONT_HOTPATH_KERNELS_H

#include "platform/platform.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_LP_MAX_SEQ_RETRIES 64u
#define KONT_SIMD_BLOCK_LANES   16u

/* --- M12: Wait-Free Seqlock Lineage Pool Pure Contracts --- */

/* Reader snapshot is valid iff `s0` is even and unchanged at `s1`. */
static inline int32_t kont_m12_seqlock_consistent(uint64_t s0, uint64_t s1) {
#ifdef MUTANT_M12_ACCEPT_ODD_SEQ
    return (s0 == s1) ? 1 : 0;
#elif defined(MUTANT_M12_ACCEPT_TORN_SEQ)
    return ((s0 & 1ULL) == 0ULL) ? 1 : 0;
#else
    return (((s0 & 1ULL) == 0ULL) && (s0 == s1)) ? 1 : 0;
#endif
}

/* Lazy-epoch LRU write suppression: reader updates `slot->lru_clock` ONLY when
 * strictly behind `pool_clock` (0 shared writes during steady-state read bursts!). */
static inline int32_t kont_m12_should_touch_lru(uint64_t slot_lru, uint64_t pool_clock) {
#ifdef MUTANT_M12_ALWAYS_WRITE_LRU
    (void)slot_lru; (void)pool_clock;
    return 1;
#else
    return (slot_lru < pool_clock) ? 1 : 0;
#endif
}

/* Strict tenant isolation guard (`lineage_key == 0` never reads/writes; mismatch denied). */
static inline int32_t kont_m12_lineage_key_matches(uint64_t slot_key, uint64_t query_key) {
#ifdef MUTANT_M12_ALLOW_KEY_ZERO
    return (slot_key == query_key) ? 1 : 0;
#else
    return (query_key != 0ULL && slot_key == query_key) ? 1 : 0;
#endif
}

/* --- M13: Exact 0-ULP 16-Wide SIMD Logits Block-Skip Pure Contracts --- */

/* Exact IEEE-754 single-precision finiteness test via exponent bits (`0x7F800000`). */
static inline int32_t kont_m13_f32_bits_is_finite(uint32_t bits) {
#ifdef MUTANT_M13_TREAT_INF_FINITE
    return ((bits & 0x7FFFFFFFu) != 0x7FC00000u) ? 1 : 0;
#else
    return ((bits & 0x7F800000u) < 0x7F800000u) ? 1 : 0;
#endif
}

/* Exact 0-ULP Pass-1 argmax block-skip predicate:
 * Skipping a 16-lane block is 0-ULP sound iff ALL 16 lanes are finite, a finite
 * `best_tok >= 0` already exists, and `block_max <= cur_best` (preserving strict
 * `>` and smallest-index tie-breaking!). */
static inline int32_t kont_m13_can_skip_argmax_block(int32_t all_finite,
                                                     int32_t has_best,
                                                     int32_t block_max_gt_best) {
#ifdef MUTANT_M13_SKIP_NONFINITE_BLOCK
    (void)all_finite;
    return (has_best && !block_max_gt_best) ? 1 : 0;
#elif defined(MUTANT_M13_SKIP_WHEN_BLOCK_EXCEEDS_BEST)
    (void)block_max_gt_best;
    return (all_finite && has_best) ? 1 : 0;
#else
    return (all_finite && has_best && !block_max_gt_best) ? 1 : 0;
#endif
}

/* Exact 0-ULP Pass-3 stochastic threshold block-skip predicate:
 * Skipping a 16-lane block is sound iff ALL 16 lanes are finite and
 * `block_max < safe_f32_thresh` (strictly `<` conservative FP32 lower bound). */
static inline int32_t kont_m13_can_skip_thresh_block(int32_t all_finite,
                                                     int32_t block_max_lt_thresh) {
#ifdef MUTANT_M13_SKIP_ABOVE_THRESH
    (void)block_max_lt_thresh;
    return all_finite ? 1 : 0;
#else
    return (all_finite && block_max_lt_thresh) ? 1 : 0;
#endif
}

/* Exact tie-breaking winner update (ascending index order: strictly `>` wins). */
static inline int32_t kont_m13_should_replace_best(int32_t has_best,
                                                   int32_t val_gt_best) {
#ifdef MUTANT_M13_BREAK_TIE_TO_LARGEST
    (void)has_best; (void)val_gt_best;
    return 1;
#else
    return (!has_best || val_gt_best) ? 1 : 0;
#endif
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_HOTPATH_KERNELS_H */
