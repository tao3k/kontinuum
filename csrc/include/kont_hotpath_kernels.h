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

/* --- M14: Sparse-Delta NEON Partition & Zero-Waste Logprobs Gate Contracts --- */

#define KONT_M14_MAX_TOP_LOGPROBS 20
#define KONT_M14_STACK_TOUCHED    576u /* 64 max logit_bias + 512 max history */

/* M14b: Explicit logprobs gate: `top_n < 0` skips Pass-2 full-vocab `exp()`,
 * while `top_n >= 0` preserves exact legacy chosen-logprob semantics (`0` =
 * chosen only, `1..20` = chosen + top_n). */
static inline int32_t kont_m14_need_logprobs(int32_t top_n_arg) {
#ifdef MUTANT_M14_FORCE_LOGPROBS_ON_NEG_TOPN
    (void)top_n_arg;
    return 1;
#elif defined(MUTANT_M14_DROP_LOGPROBS_ON_ZERO_TOPN)
    return (top_n_arg > 0) ? 1 : 0;
#else
    return (top_n_arg >= 0) ? 1 : 0;
#endif
}

/* M14b: Effective clamped `top_n` in `[0, KONT_M14_MAX_TOP_LOGPROBS]`. */
static inline int32_t kont_m14_effective_top_n(int32_t top_n_arg) {
#ifdef MUTANT_M14_TOPN_UNCLAMPED
    return top_n_arg;
#else
    if (top_n_arg <= 0) return 0;
    return (top_n_arg > KONT_M14_MAX_TOP_LOGPROBS) ? KONT_M14_MAX_TOP_LOGPROBS : top_n_arg;
#endif
}

/* M14a: Next untouched contiguous interval `[cur, out_hi)` strictly before
 * `next_touched` (when `has_next != 0`) or through `vocab_size` (when `!has_next`). */
static inline uint32_t kont_m14_next_untouched_hi(uint32_t cur,
                                                  uint32_t vocab_size,
                                                  uint32_t next_touched,
                                                  int32_t has_next) {
    if (cur >= vocab_size) return vocab_size;
    if (has_next) {
#ifdef MUTANT_M14_INTERVAL_INCLUDE_TOUCHED
        uint32_t hi = (next_touched < vocab_size) ? (next_touched + 1u) : vocab_size;
        return (hi < cur) ? cur : hi;
#else
        uint32_t hi = (next_touched < vocab_size) ? next_touched : vocab_size;
        return (hi < cur) ? cur : hi;
#endif
    }
#ifdef MUTANT_M14_INTERVAL_DROP_TAIL
    return cur;
#else
    return vocab_size;
#endif
}

/* M14a: Two-pointer sorted merge step choosing which stream(s) advance.
 * Returns bitmask: bit 0 = consume bias[bi], bit 1 = consume hist[hi]. */
static inline uint32_t kont_m14_merge_step_mask(int32_t has_bias, uint32_t bias_id,
                                                int32_t has_hist, uint32_t hist_id) {
    if (!has_bias && !has_hist) return 0u;
    if (has_bias && !has_hist) return 1u;
    if (!has_bias && has_hist) return 2u;
    if (bias_id == hist_id) {
#ifdef MUTANT_M14_MERGE_DROP_BIAS_ON_TIE
        return 1u;
#else
        return 3u;
#endif
    }
#ifdef MUTANT_M14_MERGE_WRONG_ORDER
    return (bias_id < hist_id) ? 2u : 1u;
#else
    return (bias_id < hist_id) ? 1u : 2u;
#endif
}

/* M14a: Exact 0-ULP FP64->FP32 floor-threshold skip soundness predicate.
 * Skipping an untouched 16-lane FP32 block when `block_max <= skip_f32` is
 * sound ONLY when `(double)skip_f32 <= max_adj` (`skip_le_max != 0`). */
static inline int32_t kont_m14_can_skip_sparse_argmax(int32_t all_finite,
                                                      int32_t has_best,
                                                      int32_t skip_le_max,
                                                      int32_t block_max_gt_skip) {
#ifdef MUTANT_M14_SKIP_UNSAFE_ROUNDUP
    (void)skip_le_max;
    return (all_finite && has_best && !block_max_gt_skip) ? 1 : 0;
#else
    return (all_finite && has_best && skip_le_max && !block_max_gt_skip) ? 1 : 0;
#endif
}

/* M14d: Bounded stack min-heap capacity for zero-malloc `top_k` Pass-3 selection
 * with live monotonic NEON threshold raising (`O(V/16)` block-skip!). */
#define KONT_M14_TOPK_HEAP_CAP 256u

/* M14d: Exact ascending-scan top-K heap admission predicate.
 * Once `heap_full != 0`, every existing heap element has `id < cur_v`, so a new
 * token enters the top-K set iff `sv > heap[0].val` (`sv_gt_root != 0`). */
static inline int32_t kont_m14_topk_should_admit(int32_t heap_full,
                                                 int32_t sv_gt_root) {
#ifdef MUTANT_M14_TOPK_ADMIT_TIE_OR_LESS
    (void)heap_full; (void)sv_gt_root;
    return 1;
#else
    return (!heap_full || sv_gt_root) ? 1 : 0;
#endif
}

/* M14d: Dynamic Pass-3 NEON threshold raising guard.
 * Raising `cur_thresh` to `heap_min` is sound ONLY when `heap_full != 0` and
 * `heap_min > cur_thresh` (`heap_min_gt_thresh != 0`). */
static inline int32_t kont_m14_can_raise_topk_thresh(int32_t heap_full,
                                                     int32_t heap_min_gt_thresh) {
#ifdef MUTANT_M14_RAISE_THRESH_BEFORE_FULL
    (void)heap_full;
    return heap_min_gt_thresh ? 1 : 0;
#else
    return (heap_full && heap_min_gt_thresh) ? 1 : 0;
#endif
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_HOTPATH_KERNELS_H */
