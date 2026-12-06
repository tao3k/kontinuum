/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` Verification Harness for Round 17 Levers (`M12` + `M13`):
 *   - M12: Boehm C11 seqlock consistency, lazy-epoch LRU write suppression,
 *     strict tenant isolation (`lineage_key != 0`)
 *   - M13: Exact IEEE-754 finite bits check, 0-ULP 16-wide SIMD argmax &
 *     stochastic threshold block-skip soundness, and smallest-ID tie-breaking
 *
 * 8 Negative Mutants (all must fail with CBMC exit code `rc=10`):
 *   1. MUTANT_M12_ACCEPT_ODD_SEQ
 *   2. MUTANT_M12_ACCEPT_TORN_SEQ
 *   3. MUTANT_M12_ALWAYS_WRITE_LRU
 *   4. MUTANT_M12_ALLOW_KEY_ZERO
 *   5. MUTANT_M13_TREAT_INF_FINITE
 *   6. MUTANT_M13_SKIP_NONFINITE_BLOCK
 *   7. MUTANT_M13_SKIP_WHEN_BLOCK_EXCEEDS_BEST
 *   8. MUTANT_M13_SKIP_ABOVE_THRESH
 */

#include <assert.h>
#include <stdint.h>
#include "kont_hotpath_kernels.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. M12 seqlock snapshot consistency */
    uint64_t s0 = nondet_u64();
    uint64_t s1 = nondet_u64();
    int32_t ok = kont_m12_seqlock_consistent(s0, s1);
    if ((s0 & 1ULL) != 0ULL) assert(ok == 0);
    if (s0 != s1) assert(ok == 0);
    if ((s0 & 1ULL) == 0ULL && s0 == s1) assert(ok == 1);

    /* 2. M12 lazy-epoch LRU suppression (0 writes during steady epoch!) */
    uint64_t clk = nondet_u64();
    assert(kont_m12_should_touch_lru(clk, clk) == 0);
    if (clk > 0ULL) assert(kont_m12_should_touch_lru(clk - 1ULL, clk) == 1);

    /* 3. M12 strict tenant isolation (`key == 0` always denied!) */
    uint64_t sk = nondet_u64();
    uint64_t qk = nondet_u64();
    assert(kont_m12_lineage_key_matches(sk, 0ULL) == 0);
    if (qk != 0ULL && sk == qk) assert(kont_m12_lineage_key_matches(sk, qk) == 1);
    if (sk != qk) assert(kont_m12_lineage_key_matches(sk, qk) == 0);

    /* 4. M13 exact IEEE-754 finiteness bits check */
    assert(kont_m13_f32_bits_is_finite(0x00000000u) == 1); /* +0.0 */
    assert(kont_m13_f32_bits_is_finite(0x80000000u) == 1); /* -0.0 */
    assert(kont_m13_f32_bits_is_finite(0x7F7FFFFFu) == 1); /* +FLT_MAX */
    assert(kont_m13_f32_bits_is_finite(0x7F800000u) == 0); /* +Inf */
    assert(kont_m13_f32_bits_is_finite(0xFF800000u) == 0); /* -Inf */
    assert(kont_m13_f32_bits_is_finite(0x7FC00000u) == 0); /* qNaN */

    /* 5. M13 exact 0-ULP argmax & threshold block-skip contracts */
    assert(kont_m13_can_skip_argmax_block(0, 1, 0) == 0); /* non-finite MUST scan */
    assert(kont_m13_can_skip_argmax_block(1, 0, 0) == 0); /* no best yet MUST scan */
    assert(kont_m13_can_skip_argmax_block(1, 1, 1) == 0); /* block_max > best MUST scan */
    assert(kont_m13_can_skip_argmax_block(1, 1, 0) == 1); /* finite & <= best safe skip */

    assert(kont_m13_can_skip_thresh_block(0, 1) == 0);    /* non-finite MUST scan */
    assert(kont_m13_can_skip_thresh_block(1, 0) == 0);    /* >= thresh MUST scan */
    assert(kont_m13_can_skip_thresh_block(1, 1) == 1);    /* finite & < thresh safe skip */

    /* 6. M13 strict smallest-index tie-breaking */
    assert(kont_m13_should_replace_best(1, 0) == 0);      /* tie keeps smaller index */
    assert(kont_m13_should_replace_best(1, 1) == 1);      /* strictly greater replaces */
    assert(kont_m13_should_replace_best(0, 0) == 1);      /* first finite initializes */

    return 0;
}
