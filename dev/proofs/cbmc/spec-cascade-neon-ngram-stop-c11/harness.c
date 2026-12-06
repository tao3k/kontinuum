/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC `--z3` bounded model-checking harness for Single-Host Decode Cascade:
 *   - Live DFA-forced + seqlock memo-tree + CopySpec wave chaining bounds
 *   - Single-pass 16-wide NEON rightmost-first exact N-gram scanner guards
 *   - O(1) tail-window zero-allocation stop-sequence coverage guards
 *
 * Negative mutants (`8/8`, all must FAIL with rc=10):
 *   1. MUTANT_SPEC_NGRAM_ALLOW_MAX_N_GE_HIST
 *   2. MUTANT_SPEC_NGRAM_OVERWRITE_RIGHTMOST
 *   3. MUTANT_SPEC_NGRAM_EARLY_EXIT_BELOW_MAX_N
 *   4. MUTANT_SPEC_CHAIN_UNDERFLOW_REM
 *   5. MUTANT_SPEC_CHAIN_ALLOW_OVERFLOW
 *   6. MUTANT_STOP_TAIL_DROP_NEWEST_PIECE
 *   7. MUTANT_STOP_TAIL_UNDERCOUNT_PREFIX
 *   8. MUTANT_STOP_TAIL_SKIP_CHECK
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_hotpath_kernels.h"

extern uint32_t nondet_u32(void);
extern int32_t  nondet_s32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. N-gram window bounds (`max_n < hist_len`). */
    uint32_t hist_len = nondet_u32();
    uint32_t min_n    = nondet_u32();
    uint32_t max_n    = nondet_u32();
    if (kont_spec_ngram_window_valid(hist_len, min_n, max_n)) {
        assert(hist_len >= 4u);
        assert(min_n >= 1u && min_n <= max_n);
        assert(max_n < hist_len);
    }
    assert(kont_spec_ngram_window_valid(8u, 2u, 8u) == 0);

    /* 2. Rightmost-first invariant: never overwrite an already-recorded hit. */
    int32_t cur_best = nondet_s32();
    int32_t cand_end = nondet_s32();
    if (cur_best >= 0 && cand_end >= 0) {
        assert(kont_spec_ngram_first_hit_wins(cur_best, cand_end) == 0);
    }
    if (cur_best < 0 && cand_end >= 0) {
        assert(kont_spec_ngram_first_hit_wins(cur_best, cand_end) == 1);
    }

    /* 3. Early-exit strictly requires `match_len >= max_n`. */
    uint32_t ml = nondet_u32();
    uint32_t mn = nondet_u32();
    if (mn >= 2u && ml < mn) {
        assert(kont_spec_ngram_early_exit(ml, mn) == 0);
    }
    if (mn >= 1u && ml >= mn) {
        assert(kont_spec_ngram_early_exit(ml, mn) == 1);
    }

    /* 4. Wave-chaining remaining budget & overflow-free total validation. */
    uint32_t flen  = nondet_u32();
    uint32_t clen  = nondet_u32();
    uint32_t max_w = nondet_u32();
    if (max_w <= 64u && flen <= 128u) {
        uint32_t rem = kont_spec_chain_rem_w(flen, max_w);
        assert(rem <= max_w);
        if (flen >= max_w) assert(rem == 0u);
        else assert(flen + rem == max_w);
    }
    if (max_w <= 64u && flen <= 64u && clen <= 64u) {
        if (kont_spec_chain_total_valid(flen, clen, max_w)) {
            assert((uint64_t)flen + (uint64_t)clen <= (uint64_t)max_w);
        }
    }
    assert(kont_spec_chain_total_valid(40u, 30u, 63u) == 0);

    /* 5. Stop-sequence tail-window exact byte budget & coverage guard. */
    uint32_t max_stop = nondet_u32();
    uint32_t piece_b  = nondet_u32();
    if (max_stop >= 1u && max_stop <= 4096u && piece_b <= 4096u) {
        uint64_t need = kont_stop_tail_window_bytes(max_stop, piece_b);
        uint64_t exact_min = (uint64_t)(max_stop - 1u) + (uint64_t)piece_b;
        assert(need >= exact_min);
        assert(kont_stop_tail_covers(need, max_stop, piece_b) == 1);
        if (need > 0ULL) {
            assert(kont_stop_tail_covers(need - 1ULL, max_stop, piece_b) == 0);
        }
    }
    assert(kont_stop_tail_window_bytes(16u, 8u) >= 23ULL);

    return 0;
}
