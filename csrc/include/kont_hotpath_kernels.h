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

/* --- M15: First-Byte CSR Byte-DFA Vocab Index & Vector FP64 NEON Exp Contracts --- */

#define KONT_M15_INLINE_SUFFIX_BYTES 7u   /* 16B CSR entry => 8 entries per 128B cacheline */
#define KONT_M15_EXP_TAIL_CUTOFF    (-52.0) /* 262144 * exp(-52) = 6.84e-18 < 2^-57 (<0.06 ULP) */
#define KONT_M15_EXP_MIN_K          (-76) /* 1023 + (-76) = 947 > 0: strictly normal FP64! */

/* M15a: First-byte CSR bucket admission: scan bucket `b` iff `row0[b] >= 0`. */
static inline int32_t kont_m15_dfa_bucket_active(int32_t next_state) {
#ifdef MUTANT_M15_SCAN_DEAD_BUCKET
    (void)next_state;
    return 1;
#else
    return (next_state >= 0) ? 1 : 0;
#endif
}

/* M15a: Inline 7-byte suffix buffer guard (prevents out-of-bounds read on `inline_b[7]`). */
static inline int32_t kont_m15_dfa_use_inline_suffix(uint32_t suf_len) {
#ifdef MUTANT_M15_INLINE_OVERFLOW_8B
    return (suf_len <= 8u) ? 1 : 0;
#else
    return (suf_len <= KONT_M15_INLINE_SUFFIX_BYTES) ? 1 : 0;
#endif
}

/* M15a: Strict vocabulary clip guard when `vocab_size < tok->num_tokens`. */
static inline int32_t kont_m15_dfa_entry_in_vocab(uint32_t tok_id, uint32_t lim) {
#ifdef MUTANT_M15_ALLOW_OOB_TOK_ID
    return (tok_id <= lim) ? 1 : 0;
#else
    return (tok_id < lim) ? 1 : 0;
#endif
}

/* M15a: Tokenizer-CSR identity freshness check (rejects stale CSR if metadata changed). */
static inline int32_t kont_m15_dfa_csr_matches_tok(uint32_t csr_ntok, uint32_t tok_ntok,
                                                   int32_t csr_eos, int32_t tok_eos,
                                                   uint32_t csr_nspec, uint32_t tok_nspec) {
#ifdef MUTANT_M15_ACCEPT_STALE_CSR
    (void)csr_ntok; (void)tok_ntok; (void)csr_eos; (void)tok_eos;
    (void)csr_nspec; (void)tok_nspec;
    return 1;
#else
    return (csr_ntok == tok_ntok && csr_eos == tok_eos && csr_nspec == tok_nspec) ? 1 : 0;
#endif
}

/* M15b: Exact 0-ULP Pass-2 tail block-skip predicate (`bmax < max_adj - 52.0`). */
static inline int32_t kont_m15_pass2_can_skip_tail_block(int32_t all_finite,
                                                         int32_t bmax_lt_cutoff) {
#ifdef MUTANT_M15_PASS2_SKIP_NONFINITE
    (void)all_finite;
    return bmax_lt_cutoff ? 1 : 0;
#elif defined(MUTANT_M15_PASS2_SKIP_ACTIVE_BLOCK)
    (void)bmax_lt_cutoff;
    return all_finite ? 1 : 0;
#else
    return (all_finite && bmax_lt_cutoff) ? 1 : 0;
#endif
}

/* M15b: Cody-Waite integer exponent safety check (zero FP64 subnormal/overflow). */
static inline int32_t kont_m15_exp_range_k_safe(int32_t k) {
#ifdef MUTANT_M15_EXP_ALLOW_SUBNORMAL_K
    return (k >= -1075 && k <= 0) ? 1 : 0;
#else
    return (k >= KONT_M15_EXP_MIN_K && k <= 0) ? 1 : 0;
#endif
}

/* M15c: Fail-closed DFA state bounds check for SPSC parallel multi-state compilation. */
static inline int32_t kont_m15_dfa_state_valid(int32_t st, uint32_t num_states) {
#ifdef MUTANT_M15_ALLOW_OOB_DFA_STATE
    return (st >= 0 && (uint32_t)st <= num_states) ? 1 : 0;
#else
    return (st >= 0 && (uint32_t)st < num_states) ? 1 : 0;
#endif
}

/* --- Lever M16a & M16b: O(N log N) Lazy-Versioned Min-Heap BPE Encoder & SPSC Batch --- */

#define KONT_M16_SMALL_CHUNK_CAP  24u
#define KONT_M16_STACK_NODES_CAP 256u
#define KONT_M16_HEAP_PUSH_FACTOR  3u

/* M16a: Strict total-order comparator `(rank asc, pos asc)` for exact leftmost tie-breaking. */
static inline int32_t kont_m16_bpe_heap_entry_better(uint32_t rank_a, uint32_t pos_a,
                                                     uint32_t rank_b, uint32_t pos_b) {
#ifdef MUTANT_M16_BREAK_TIE_RIGHTMOST
    return (rank_a < rank_b || (rank_a == rank_b && pos_a > pos_b)) ? 1 : 0;
#elif defined(MUTANT_M16_COMPARE_POS_BEFORE_RANK)
    (void)rank_a; (void)rank_b;
    return (pos_a < pos_b) ? 1 : 0;
#else
    return (rank_a < rank_b || (rank_a == rank_b && pos_a < pos_b)) ? 1 : 0;
#endif
}

/* M16a: Lazy-version staleness guard for doubly-linked BPE min-heap entries.
 * Rejects any popped candidate whose left node, right link, or right node changed. */
static inline int32_t kont_m16_bpe_pair_live(uint32_t cur_ver_l, uint32_t snap_ver_l,
                                             int32_t cur_next_l, int32_t snap_right,
                                             uint32_t cur_ver_r, uint32_t snap_ver_r) {
    if (snap_right < 0) return 0;
#ifdef MUTANT_M16_IGNORE_LEFT_VER
    (void)cur_ver_l; (void)snap_ver_l;
    return (cur_next_l == snap_right && cur_ver_r == snap_ver_r) ? 1 : 0;
#elif defined(MUTANT_M16_IGNORE_RIGHT_VER)
    (void)cur_ver_r; (void)snap_ver_r;
    return (cur_ver_l == snap_ver_l && cur_next_l == snap_right) ? 1 : 0;
#elif defined(MUTANT_M16_IGNORE_LINK_NEXT)
    (void)cur_next_l;
    return (cur_ver_l == snap_ver_l && cur_ver_r == snap_ver_r) ? 1 : 0;
#else
    return (cur_ver_l == snap_ver_l && cur_next_l == snap_right && cur_ver_r == snap_ver_r) ? 1 : 0;
#endif
}

/* M16a: O(1) lock-free 256-byte token-ID table freshness check (tracks `tok->num_tokens`). */
static inline int32_t kont_m16_bpe_byte_cache_fresh(uint32_t ready_ntok, uint32_t tok_ntok) {
#ifdef MUTANT_M16_ACCEPT_STALE_BYTE_CACHE
    (void)ready_ntok; (void)tok_ntok;
    return 1;
#else
    return (ready_ntok != 0u && ready_ntok == tok_ntok) ? 1 : 0;
#endif
}

/* M16a: Tight worst-case heap push capacity guard (`<= (n-1) + 2*(n-1) = 3*(n-1)`). */
static inline int32_t kont_m16_bpe_heap_cap_sufficient(uint32_t n, uint32_t cap) {
    if (n <= 1u) return 1;
#ifdef MUTANT_M16_UNDERPROVISION_HEAP_CAP
    return (cap >= n) ? 1 : 0;
#else
    return ((uint64_t)cap >= (uint64_t)KONT_M16_HEAP_PUSH_FACTOR * (uint64_t)(n - 1u)) ? 1 : 0;
#endif
}

/* M16a: Single-byte ASCII fast-path guard (`b < 0x80` -> `cp = b, adv = 1`). */
static inline int32_t kont_m16_bpe_ascii_fast(uint8_t b) {
    return (b < 0x80u) ? 1 : 0;
}

/* M16b: Overflow-safe packed UTF-8 slice bounds guard for SPSC batch BPE tokenization. */
static inline int32_t kont_m16_bpe_batch_span_valid(uint64_t off, uint64_t len, uint64_t buf_len) {
#ifdef MUTANT_M16_SPAN_WRAP_OVERFLOW
    return (off + len <= buf_len) ? 1 : 0;
#else
    return (off <= buf_len && len <= buf_len - off) ? 1 : 0;
#endif
}

/* --- Single-Host Live Decode Cascade: Wave Chaining, Single-Pass NEON N-Gram & O(1) Stop-Tail --- */

/* Valid history / n-gram window bounds (`hist_len >= 4`, `1 <= min_n <= max_n < hist_len`). */
static inline int32_t kont_spec_ngram_window_valid(uint32_t hist_len, uint32_t min_n, uint32_t max_n) {
#ifdef MUTANT_SPEC_NGRAM_ALLOW_MAX_N_GE_HIST
    return (hist_len >= 4u && min_n >= 1u && min_n <= max_n && max_n <= hist_len) ? 1 : 0;
#else
    return (hist_len >= 4u && min_n >= 1u && min_n <= max_n && max_n < hist_len) ? 1 : 0;
#endif
}

/* Rightmost-first single-pass rule: only the FIRST recorded end_pos wins (never overwrite). */
static inline int32_t kont_spec_ngram_first_hit_wins(int32_t cur_best_end, int32_t cand_end) {
#ifdef MUTANT_SPEC_NGRAM_OVERWRITE_RIGHTMOST
    (void)cur_best_end;
    return (cand_end >= 0) ? 1 : 0;
#else
    return (cur_best_end < 0 && cand_end >= 0) ? 1 : 0;
#endif
}

/* Exact early-exit predicate for single-pass NEON N-gram scanner (`match_len >= max_n`). */
static inline int32_t kont_spec_ngram_early_exit(uint32_t match_len, uint32_t max_n) {
#ifdef MUTANT_SPEC_NGRAM_EARLY_EXIT_BELOW_MAX_N
    return (match_len + 1u >= max_n) ? 1 : 0;
#else
    return (match_len >= max_n) ? 1 : 0;
#endif
}

/* Remaining wave budget after forced DFA span (`0` when `forced_len >= max_w`). */
static inline uint32_t kont_spec_chain_rem_w(uint32_t forced_len, uint32_t max_w) {
#ifdef MUTANT_SPEC_CHAIN_UNDERFLOW_REM
    return max_w - forced_len;
#else
    return (forced_len < max_w) ? (max_w - forced_len) : 0u;
#endif
}

/* Chained wave total capacity invariant (`forced_len + cont_len <= max_w`, zero wrap). */
static inline int32_t kont_spec_chain_total_valid(uint32_t forced_len, uint32_t cont_len,
                                                  uint32_t max_w) {
#ifdef MUTANT_SPEC_CHAIN_ALLOW_OVERFLOW
    return (forced_len <= max_w && cont_len <= max_w) ? 1 : 0;
#else
    return (forced_len <= max_w && cont_len <= max_w - forced_len) ? 1 : 0;
#endif
}

/* Minimal exact tail-window byte budget covering any newly-completed stop sequence
 * (`max_stop_bytes - 1 + newest_piece_bytes + 3` for multi-byte UTF-8 boundary slack). */
static inline uint64_t kont_stop_tail_window_bytes(uint32_t max_stop_bytes,
                                                   uint32_t newest_piece_bytes) {
    if (max_stop_bytes == 0u) return 0ULL;
#ifdef MUTANT_STOP_TAIL_DROP_NEWEST_PIECE
    (void)newest_piece_bytes;
    return (uint64_t)max_stop_bytes;
#elif defined(MUTANT_STOP_TAIL_UNDERCOUNT_PREFIX)
    return (uint64_t)newest_piece_bytes;
#else
    return (uint64_t)(max_stop_bytes - 1u) + (uint64_t)newest_piece_bytes + 3ULL;
#endif
}

static inline int32_t kont_stop_tail_covers(uint64_t decoded_bytes,
                                            uint32_t max_stop_bytes,
                                            uint32_t newest_piece_bytes) {
#ifdef MUTANT_STOP_TAIL_SKIP_CHECK
    (void)decoded_bytes; (void)max_stop_bytes; (void)newest_piece_bytes;
    return 1;
#else
    return (decoded_bytes >= kont_stop_tail_window_bytes(max_stop_bytes, newest_piece_bytes)) ? 1 : 0;
#endif
}

/* =========================================================================
 * Single-Host NEON PTQ1_0 Trit Unpack, Exact Bitset Argmax, and Zero-Alloc
 * Speculative Wave Scratch/History Invariants (`ADR-0083`).
 * ========================================================================= */

/* Branchless ternary trit decode for `q in [0..255]`, algebraically identical
 * to `((uint32_t)q * 3u >> 8u) - 1` (`-1` if `q < 86`, `0` if `86..170`, `+1` if `q >= 171`). */
static inline int8_t kont_ptq1_trit_from_u8(uint8_t q) {
#ifdef MUTANT_PTQ1_LOW_THRESH_OFF
    int8_t neg = (q < 85u) ? 1 : 0;
    int8_t pos = (q >= 171u) ? 1 : 0;
    return (int8_t)(pos - neg);
#elif defined(MUTANT_PTQ1_HIGH_THRESH_OFF)
    int8_t neg = (q < 86u) ? 1 : 0;
    int8_t pos = (q >= 170u) ? 1 : 0;
    return (int8_t)(pos - neg);
#else
    int8_t neg = (q < 86u) ? 1 : 0;
    int8_t pos = (q >= 171u) ? 1 : 0;
    return (int8_t)(pos - neg);
#endif
}

/* Exact lowest-index finite-guarded argmax candidate comparator used by 16-wide
 * NEON horizontal reduction (`kont_bitset_apply_and_argmax_f32`). */
static inline int32_t kont_argmax_cand_beats(int32_t cur_valid, int32_t cur_score, uint32_t cur_idx,
                                             int32_t cand_valid, int32_t cand_score, uint32_t cand_idx) {
#ifdef MUTANT_ARGMAX_ACCEPT_NONFINITE
    (void)cand_valid;
    if (!cur_valid) return 1;
    if (cand_score > cur_score) return 1;
    if (cand_score == cur_score && cand_idx < cur_idx) return 1;
    return 0;
#elif defined(MUTANT_ARGMAX_TIE_HIGHER_WINS)
    if (!cand_valid) return 0;
    if (!cur_valid) return 1;
    if (cand_score > cur_score) return 1;
    if (cand_score == cur_score && cand_idx >= cur_idx) return 1;
    return 0;
#else
    if (!cand_valid) return 0;
    if (!cur_valid) return 1;
    if (cand_score > cur_score) return 1;
    if (cand_score == cur_score && cand_idx < cur_idx) return 1;
    return 0;
#endif
}

/* Fused single-pass bitwise intersection non-empty check over `n_words` u64 words. */
static inline int32_t kont_bitset_words_intersect_has_any(uint64_t *dst,
                                                          const uint64_t *a,
                                                          const uint64_t *b,
                                                          uint32_t n_words) {
    uint64_t acc = 0ULL;
#ifdef MUTANT_BITSET_NONEMPTY_STALE_WORD
    uint32_t lim = (n_words > 0u) ? (n_words - 1u) : 0u;
#else
    uint32_t lim = n_words;
#endif
    for (uint32_t i = 0u; i < lim; ++i) {
        uint64_t v = a[i] & b[i];
        dst[i] = v;
        acc |= v;
    }
    return (acc != 0ULL) ? 1 : 0;
}

/* Bounded scratch bitset slab admission (`used < cap`). */
static inline int32_t kont_wave_bitset_slab_can_alloc(uint32_t used, uint32_t cap) {
#ifdef MUTANT_WAVE_SLAB_OVERFLOW_ALLOW
    return (used <= cap) ? 1 : 0;
#else
    return (used < cap) ? 1 : 0;
#endif
}

/* O(1) prepend step-history window geometry (`start_off = max_w - step_i`,
 * `eff_len = min(hist_cap, step_i + base_hist_len)`). */
static inline uint32_t kont_wave_step_hist_start(uint32_t max_w, uint32_t step_i) {
#ifdef MUTANT_STEP_HIST_WRONG_ORDER
    return max_w + step_i;
#else
    return (step_i <= max_w) ? (max_w - step_i) : 0u;
#endif
}

static inline uint32_t kont_wave_step_hist_len(uint32_t step_i, uint32_t base_hist_len,
                                               uint32_t hist_cap) {
#ifdef MUTANT_STEP_HIST_TRUNC_LEN_BUG
    (void)hist_cap;
    return step_i + base_hist_len;
#else
    uint64_t tot = (uint64_t)step_i + (uint64_t)base_hist_len;
    return (tot < (uint64_t)hist_cap) ? (uint32_t)tot : hist_cap;
#endif
}

/* =========================================================================
 * Single-Host NEON Activations (Softcap / GeGLU / SwiGLU), 4-Head QSA Tile,
 * and Parallel Pass-3 Speculative Wave Dispatch Invariants (`ADR-0084`).
 * ========================================================================= */

/* Exact binary32 tanh saturation threshold: for `|z| >= 9.01f`,
 * `exp(-2*|z|) < 2^-26` so `tanh(z) == copysignf(1.0f, z)` bit-exactly.
 * Modeled in fixed-point milli-units (`9010` = `9.010`) for exact CBMC Z3 checks. */
static inline int32_t kont_act_tanh_saturates_milli(int32_t abs_z_milli) {
#ifdef MUTANT_ACT_TANH_SAT_TOO_LOW
    return (abs_z_milli >= 4000) ? 1 : 0;
#else
    return (abs_z_milli >= 9010) ? 1 : 0;
#endif
}

/* Softcap active guard (`cap > 0`, fail-closed bypass on `cap <= 0`). */
static inline int32_t kont_act_softcap_enabled_milli(int32_t cap_milli) {
#ifdef MUTANT_ACT_SOFTCAP_NONPOS_ALLOW
    return (cap_milli >= 0) ? 1 : 0;
#else
    return (cap_milli > 0) ? 1 : 0;
#endif
}

/* Overflow-free symmetric SiLU denominator (`1000 + e_milli >= 1000` for `e_milli >= 0`). */
static inline uint32_t kont_act_silu_denom_milli(uint32_t exp_neg_abs_milli) {
#ifdef MUTANT_ACT_SILU_DENOM_ZERO
    return exp_neg_abs_milli;
#else
    return 1000u + exp_neg_abs_milli;
#endif
}

/* 4-head register-tiled QSA head coverage (`4 * full_tiles + rem == n_heads`). */
static inline uint32_t kont_qsa_tiled_heads_covered(uint32_t n_heads) {
    uint32_t full = (n_heads >> 2u) << 2u;
#ifdef MUTANT_QSA_HEAD_TILE_DROP_REM
    return full;
#else
    return full + (n_heads & 3u);
#endif
}

/* ReLU score clamp for QSA compressed-key head dot product (`max(0, dot)`). */
static inline int32_t kont_qsa_relu_i32(int32_t dot) {
#ifdef MUTANT_QSA_RELU_ALLOW_NEG
    return dot;
#else
    return (dot > 0) ? dot : 0;
#endif
}

/* Parallel Pass-3 worker request slice `[lo, hi)` for worker `w in [0, n_workers)`. */
static inline void kont_pass3_worker_slice(uint32_t w, uint32_t n_workers, uint32_t num_reqs,
                                           uint32_t *out_lo, uint32_t *out_hi) {
    if (n_workers == 0u || w >= n_workers) { *out_lo = 0u; *out_hi = 0u; return; }
    uint32_t lo = (uint32_t)(((uint64_t)w * (uint64_t)num_reqs) / (uint64_t)n_workers);
    uint32_t hi = (uint32_t)(((uint64_t)(w + 1u) * (uint64_t)num_reqs) / (uint64_t)n_workers);
#ifdef MUTANT_PASS3_SLICE_OVERLAP
    if (hi < num_reqs) hi += 1u;
#elif defined(MUTANT_PASS3_SLICE_GAP)
    if (w + 1u == n_workers && hi > lo) hi -= 1u;
#endif
    *out_lo = lo;
    *out_hi = hi;
}

/* Parallel Pass-3 fan-out gate (`n_host_samp >= 2 && work_ops >= min_work_ops`). */
static inline int32_t kont_pass3_should_parallel(uint32_t n_host_samp, uint64_t work_ops,
                                                 uint64_t min_work_ops) {
#ifdef MUTANT_PASS3_PAR_SINGLE_REQ
    return (n_host_samp >= 1u && work_ops >= min_work_ops) ? 1 : 0;
#else
    return (n_host_samp >= 2u && work_ops >= min_work_ops) ? 1 : 0;
#endif
}

/* =========================================================================
 * Single-Host Hardware-Pairwise NEON RMSNorm, 16-Wide Estrin Softmax, and
 * Multi-Core Parallel QSA Block Scoring Invariants (`ADR-0085`).
 * ========================================================================= */

/* Pairwise tree structural tag: returns 1 iff 4-lane reduction uses exact
 * `(a+b)+(c+d)` pairwise parenthesization matching `vpaddq_f32` (0-ULP). */
static inline int32_t kont_rms_pairwise4_tag(int32_t a, int32_t b, int32_t c, int32_t d) {
    /* Non-associative mixing witness: `(a - b) + (c - d)` vs `((a - b) + c) - d`
     * modeled via exact balanced pair grouping `(a + 3*b) ^ (c + 3*d)`! */
#ifdef MUTANT_RMS_VPADD_WRONG_ASSOC
    return ((a * 7 + b) * 7 + c) * 7 + d;
#else
    int32_t p0 = a * 7 + b;
    int32_t p1 = c * 7 + d;
    return p0 * 13 + p1;
#endif
}

/* RMSNorm positive epsilon guard (`eps_milli > 0`). */
static inline int32_t kont_rms_eps_valid_milli(int32_t eps_milli) {
#ifdef MUTANT_RMS_EPS_ZERO_ALLOW
    return (eps_milli >= 0) ? 1 : 0;
#else
    return (eps_milli > 0) ? 1 : 0;
#endif
}

/* Softmax non-empty length guard & max-shift `x - max_val <= 0` domain safety. */
static inline int32_t kont_softmax_len_valid(uint32_t len) {
#ifdef MUTANT_SOFTMAX_ZERO_LEN_ALLOW
    (void)len;
    return 1;
#else
    return (len > 0u) ? 1 : 0;
#endif
}

static inline int32_t kont_softmax_shifted_logit(int32_t x, int32_t max_val) {
#ifdef MUTANT_SOFTMAX_SKIP_MAX_SHIFT
    (void)max_val;
    return x;
#else
    return x - max_val;
#endif
}

/* Multi-core parallel QSA block-scoring partition & slot index safety. */
static inline void kont_par_qsa_worker_slice(uint32_t w, uint32_t n_workers, uint32_t n_mid,
                                             uint32_t *out_lo, uint32_t *out_hi) {
    if (n_workers == 0u || w >= n_workers) { *out_lo = 0u; *out_hi = 0u; return; }
    uint32_t lo = (uint32_t)(((uint64_t)w * (uint64_t)n_mid) / (uint64_t)n_workers);
    uint32_t hi = (uint32_t)(((uint64_t)(w + 1u) * (uint64_t)n_mid) / (uint64_t)n_workers);
#ifdef MUTANT_PAR_QSA_SLICE_OVERLAP
    if (hi < n_mid) hi += 1u;
#elif defined(MUTANT_PAR_QSA_SLICE_GAP)
    if (w + 1u == n_workers && hi > lo) hi -= 1u;
#endif
    *out_lo = lo;
    *out_hi = hi;
}

static inline int32_t kont_par_qsa_should_parallel(uint32_t n_mid, uint64_t work_ops,
                                                   uint64_t min_work_ops) {
#ifdef MUTANT_PAR_QSA_INLINE_GATE_BYPASS
    return (n_mid >= 1u && work_ops >= min_work_ops) ? 1 : 0;
#else
    return (n_mid >= 2u && work_ops >= min_work_ops) ? 1 : 0;
#endif
}

static inline uint32_t kont_par_qsa_score_slot(uint32_t g, uint32_t sink_end) {
#ifdef MUTANT_PAR_QSA_SCORE_IDX_UNDERFLOW
    (void)sink_end;
    return g;
#else
    return (g >= sink_end) ? (g - sink_end) : 0u;
#endif
}

/* =========================================================================
 * Lock-Free Adaptive-Spin CPU Pool, 4-Accumulator GQA KV & NeoX RoPE
 * Contract Guards (`ADR-0086`).
 * ========================================================================= */

static inline int32_t kont_pool_needs_wakeup(uint32_t sleeping_workers) {
#ifdef MUTANT_POOL_SKIP_WAKEUP_BROADCAST
    (void)sleeping_workers;
    return 0;
#else
    return (sleeping_workers > 0u) ? 1 : 0;
#endif
}

static inline int32_t kont_pool_spin_should_park(uint32_t iter, uint32_t max_spin) {
#ifdef MUTANT_POOL_INFINITE_SPIN
    (void)iter; (void)max_spin;
    return 0;
#else
    return (iter >= max_spin) ? 1 : 0;
#endif
}

static inline uint32_t kont_pool_pending_count(uint32_t num_threads) {
#ifdef MUTANT_POOL_PENDING_OFF_BY_ONE
    return num_threads;
#else
    return (num_threads > 1u) ? (num_threads - 1u) : 0u;
#endif
}

static inline uint32_t kont_gqa_4acc_body_end(uint32_t head_dim) {
#ifdef MUTANT_GQA_4ACC_TAIL_OVERREAD
    return ((head_dim + 15u) / 16u) * 16u;
#else
    return (head_dim / 16u) * 16u;
#endif
}

static inline int32_t kont_q8_kv_clamp_i8(int32_t q) {
#ifdef MUTANT_Q8_KV_ALLOW_NEG128
    if (q > 127) return 127;
    if (q < -128) return -128;
    return q;
#elif defined(MUTANT_Q8_KV_SKIP_POS_CLAMP)
    if (q < -127) return -127;
    return q;
#else
    if (q > 127) return 127;
    if (q < -127) return -127;
    return q;
#endif
}

static inline int32_t kont_rope_neox_pair_valid(uint32_t i, uint32_t half, uint32_t head_dim) {
#ifdef MUTANT_ROPE_NEOX_HALF_OVERLAP
    return (i <= half && i + half < head_dim) ? 1 : 0;
#elif defined(MUTANT_ROPE_NEOX_OOB_HI)
    return (i < half && i + half <= head_dim) ? 1 : 0;
#else
    return (half > 0u && i < half && (i + half) < head_dim) ? 1 : 0;
#endif
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_HOTPATH_KERNELS_H */
