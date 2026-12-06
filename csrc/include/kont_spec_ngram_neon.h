/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Single-Pass 16-Wide ARM64 NEON Exact Rightmost-First N-Gram Suffix Proposing
 * (`csrc/include/kont_spec_ngram_neon.h`).
 *
 * Replaces `max_n - min_n + 1` separate scalar backward passes over `history`
 * with ONE right-to-left 16-wide SIMD scan comparing `history[end_pos] == last_tok`,
 * recording the FIRST (rightmost) hit for every match length `k in [min_n .. max_n]`
 * and early-exiting immediately when `match_len == max_n`.
 *
 * 100% bit-exact with nested `(n = max_n .. min_n)` right-to-left search.
 * Grounded in `SingleHostSpecCascadeNeonNgramAndStopTailSafety.lean` (10/10)
 * and CBMC `spec-cascade-neon-ngram-stop-c11/harness.c` (8/8 mutants).
 */

#ifndef KONT_SPEC_NGRAM_NEON_H
#define KONT_SPEC_NGRAM_NEON_H

#include "kont_hotpath_kernels.h"

#include <stdint.h>
#include <string.h>

#if defined(__aarch64__) && !defined(KONT_FORCE_SCALAR_SIMD)
#include <arm_neon.h>
#define KONT_SPEC_NGRAM_HAS_NEON 1
#else
#define KONT_SPEC_NGRAM_HAS_NEON 0
#endif

#define KONT_SPEC_NGRAM_STACK_MAX_N 64u

static inline int32_t kont_spec_propose_ngram_single_pass(const int32_t *history,
                                                          uint32_t hist_len,
                                                          uint32_t max_w,
                                                          uint32_t min_n,
                                                          uint32_t max_n,
                                                          int32_t *out_drafts) {
    if (!history || !out_drafts || max_w == 0u) return 0;
    if (!kont_spec_ngram_window_valid(hist_len, min_n, max_n)) return 0;
    if (max_n > KONT_SPEC_NGRAM_STACK_MAX_N) {
        for (uint32_t n = max_n; n >= min_n; --n) {
            const int32_t *pat = history + (hist_len - n);
            uint32_t limit = hist_len - n;
            for (int64_t pos = (int64_t)limit - 1; pos >= 0; --pos) {
                if (history[pos] != pat[0] || history[pos + (int64_t)(n - 1u)] != pat[n - 1u]) continue;
                if (memcmp(history + pos, pat, (size_t)n * sizeof(int32_t)) == 0) {
                    uint32_t start = (uint32_t)pos + n;
                    uint32_t avail = hist_len - start;
                    if (avail == 0u) continue;
                    uint32_t take = (avail < max_w) ? avail : max_w;
                    memcpy(out_drafts, history + start, (size_t)take * sizeof(int32_t));
                    return (int32_t)take;
                }
            }
        }
        return 0;
    }

    int32_t best_end[KONT_SPEC_NGRAM_STACK_MAX_N + 1u];
    for (uint32_t k = min_n; k <= max_n; ++k) best_end[k] = -1;

    const int32_t last_tok = history[hist_len - 1u];
    const int64_t min_end = (int64_t)(min_n - 1u);
    int64_t end_pos = (int64_t)hist_len - 2;

#if KONT_SPEC_NGRAM_HAS_NEON
    const int32x4_t v_last = vdupq_n_s32(last_tok);
    while (end_pos >= min_end + 15) {
        int64_t base = end_pos - 15;
        uint32x4_t c0 = vceqq_s32(vld1q_s32(history + base + 0),  v_last);
        uint32x4_t c1 = vceqq_s32(vld1q_s32(history + base + 4),  v_last);
        uint32x4_t c2 = vceqq_s32(vld1q_s32(history + base + 8),  v_last);
        uint32x4_t c3 = vceqq_s32(vld1q_s32(history + base + 12), v_last);
        uint32x4_t any = vorrq_u32(vorrq_u32(c0, c1), vorrq_u32(c2, c3));
        if (vmaxvq_u32(any) == 0u) {
            end_pos -= 16;
            continue;
        }
        for (int64_t p = end_pos; p >= base; --p) {
            if (history[p] != last_tok) continue;
            uint32_t cap = (p + 1 < (int64_t)max_n) ? (uint32_t)(p + 1) : max_n;
            uint32_t ml = 1u;
            while (ml < cap && history[p - (int64_t)ml] == history[hist_len - 1u - ml]) {
                ++ml;
            }
            if (ml >= min_n) {
                for (uint32_t k = min_n; k <= ml; ++k) {
                    if (kont_spec_ngram_first_hit_wins(best_end[k], (int32_t)p)) {
                        best_end[k] = (int32_t)p;
                    }
                }
                if (kont_spec_ngram_early_exit(ml, max_n)) goto done_scan;
            }
        }
        end_pos -= 16;
    }
#endif

    for (int64_t p = end_pos; p >= min_end; --p) {
        if (history[p] != last_tok) continue;
        uint32_t cap = (p + 1 < (int64_t)max_n) ? (uint32_t)(p + 1) : max_n;
        uint32_t ml = 1u;
        while (ml < cap && history[p - (int64_t)ml] == history[hist_len - 1u - ml]) {
            ++ml;
        }
        if (ml >= min_n) {
            for (uint32_t k = min_n; k <= ml; ++k) {
                if (kont_spec_ngram_first_hit_wins(best_end[k], (int32_t)p)) {
                    best_end[k] = (int32_t)p;
                }
            }
            if (kont_spec_ngram_early_exit(ml, max_n)) goto done_scan;
        }
    }

done_scan:
    for (uint32_t n = max_n; n >= min_n; --n) {
        if (best_end[n] >= 0) {
            uint32_t start = (uint32_t)best_end[n] + 1u;
            uint32_t avail = hist_len - start;
            if (avail == 0u) continue;
            uint32_t take = (avail < max_w) ? avail : max_w;
            memcpy(out_drafts, history + start, (size_t)take * sizeof(int32_t));
            return (int32_t)take;
        }
    }
    return 0;
}

#endif /* KONT_SPEC_NGRAM_NEON_H */
