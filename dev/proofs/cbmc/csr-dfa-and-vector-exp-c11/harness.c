/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC `--z3` Bounded Model Checking Harness for Round 19 (`M15a` + `M15b` + `M15c`):
 *   - M15a: First-Byte CSR + 16B Inline-Suffix Byte-DFA Vocab Index contracts
 *   - M15b: Exact `< 0.5 ULP` Vectorized FP64 NEON `exp()` & `-52.0` Tail Block-Skip
 *   - M15c: Wait-Free 16 KiB SPSC Multi-State Cold Byte-DFA Compilation bounds
 *
 * Negative Mutants (all 8 MUST fail verification with rc=10):
 *   1. MUTANT_M15_SCAN_DEAD_BUCKET
 *   2. MUTANT_M15_INLINE_OVERFLOW_8B
 *   3. MUTANT_M15_ALLOW_OOB_TOK_ID
 *   4. MUTANT_M15_ACCEPT_STALE_CSR
 *   5. MUTANT_M15_PASS2_SKIP_NONFINITE
 *   6. MUTANT_M15_PASS2_SKIP_ACTIVE_BLOCK
 *   7. MUTANT_M15_EXP_ALLOW_SUBNORMAL_K
 *   8. MUTANT_M15_ALLOW_OOB_DFA_STATE
 */

#include <assert.h>
#include <stdint.h>

#include "kont_hotpath_kernels.h"

extern int32_t  nondet_s32(void);
extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. M15a: First-byte bucket admission, inline 7B suffix bound, vocab clip & freshness. */
    int32_t next_s = nondet_s32();
    __CPROVER_assume(next_s >= -1 && next_s <= 65536);
    int32_t active = kont_m15_dfa_bucket_active(next_s);
    assert(active == ((next_s >= 0) ? 1 : 0));

    uint32_t suf_len = nondet_u32();
    __CPROVER_assume(suf_len <= 64u);
    int32_t inl = kont_m15_dfa_use_inline_suffix(suf_len);
    if (suf_len > KONT_M15_INLINE_SUFFIX_BYTES) {
        assert(inl == 0); /* NEVER overflow inline_b[7]! */
    } else {
        assert(inl == 1);
    }

    uint32_t lim = nondet_u32();
    uint32_t tid = nondet_u32();
    __CPROVER_assume(lim >= 1u && lim <= 262144u);
    __CPROVER_assume(tid <= lim + 4u);
    int32_t in_v = kont_m15_dfa_entry_in_vocab(tid, lim);
    assert(in_v == ((tid < lim) ? 1 : 0));

    uint32_t ntok1 = nondet_u32(), ntok2 = nondet_u32();
    int32_t  eos1  = nondet_s32(), eos2  = nondet_s32();
    uint32_t nsp1  = nondet_u32(), nsp2  = nondet_u32();
    __CPROVER_assume(ntok1 <= 262144u && ntok2 <= 262144u);
    __CPROVER_assume(eos1 >= -1 && eos1 <= 262144 && eos2 >= -1 && eos2 <= 262144);
    __CPROVER_assume(nsp1 <= 256u && nsp2 <= 256u);
    int32_t fresh = kont_m15_dfa_csr_matches_tok(ntok1, ntok2, eos1, eos2, nsp1, nsp2);
    if (ntok1 != ntok2 || eos1 != eos2 || nsp1 != nsp2) {
        assert(fresh == 0);
    } else {
        assert(fresh == 1);
    }

    /* 2. M15b: Pass-2 tail block-skip & Cody-Waite normal FP64 exponent range. */
    int32_t all_fin = nondet_s32() ? 1 : 0;
    int32_t lt_cut  = nondet_s32() ? 1 : 0;
    int32_t skip_p2 = kont_m15_pass2_can_skip_tail_block(all_fin, lt_cut);
    if (!all_fin || !lt_cut) {
        assert(skip_p2 == 0);
    } else {
        assert(skip_p2 == 1);
    }

    int32_t k = nondet_s32();
    __CPROVER_assume(k >= -1100 && k <= 10);
    int32_t k_safe = kont_m15_exp_range_k_safe(k);
    if (k < KONT_M15_EXP_MIN_K || k > 0) {
        assert(k_safe == 0);
    } else {
        assert(k_safe == 1);
        int32_t biased = 1023 + k;
        assert(biased > 0 && biased < 2047); /* strictly normal IEEE-754 double! */
    }

    /* 3. M15c: SPSC DFA multi-state compilation bounds. */
    uint32_t ns = nondet_u32();
    int32_t  st = nondet_s32();
    __CPROVER_assume(ns >= 1u && ns <= 65536u);
    __CPROVER_assume(st >= -2 && st <= (int32_t)ns + 2);
    int32_t st_ok = kont_m15_dfa_state_valid(st, ns);
    assert(st_ok == ((st >= 0 && (uint32_t)st < ns) ? 1 : 0));

    return 0;
}
