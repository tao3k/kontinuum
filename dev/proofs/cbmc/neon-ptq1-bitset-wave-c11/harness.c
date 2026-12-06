/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking Harness for Single-Host NEON PTQ1_0 Ternary Unpack,
 * Exact Lowest-Index Bitset Argmax, and Zero-Alloc Speculative Wave Scratch/History
 * Protocols (`csrc/include/kont_hotpath_kernels.h`, ADR-0083).
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_hotpath_kernels.h"

extern uint8_t  nondet_u8(void);
extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);
extern int32_t  nondet_i32(void);

int main(void) {
    /* 1. Exact PTQ1_0 branchless ternary trit decode across all 256 byte values. */
    uint8_t q = nondet_u8();
    int8_t got_trit = kont_ptq1_trit_from_u8(q);
    int8_t ref_trit = (int8_t)((int32_t)(((uint32_t)q * 3u) >> 8u) - 1);
    assert(got_trit == ref_trit);
    assert(got_trit == -1 || got_trit == 0 || got_trit == 1);

    /* 2. Exact lowest-index tie-breaking & non-finite exclusion for SIMD argmax. */
    int32_t s1 = nondet_i32();
    uint32_t i1 = nondet_u32();
    uint32_t i2 = nondet_u32();
    if (i1 < i2) {
        /* Equal finite scores: higher index MUST NOT beat lower index. */
        assert(kont_argmax_cand_beats(1, s1, i1, 1, s1, i2) == 0);
        /* Equal finite scores: lower index MUST beat higher index. */
        assert(kont_argmax_cand_beats(1, s1, i2, 1, s1, i1) == 1);
    }
    /* Non-finite candidate MUST NEVER beat valid or invalid accumulator. */
    assert(kont_argmax_cand_beats(0, 0, 0u, 0, s1, i1) == 0);
    assert(kont_argmax_cand_beats(1, s1, i1, 0, s1, 0u) == 0);

    /* 3. Fused single-pass bitwise intersection non-empty equivalence over 4 words. */
    uint64_t a[4], b[4], dst[4];
    uint64_t ref_or = 0ULL;
    for (uint32_t w = 0u; w < 4u; ++w) {
        a[w] = nondet_u64();
        b[w] = nondet_u64();
        dst[w] = 0ULL;
        ref_or |= (a[w] & b[w]);
    }
    int32_t has_any = kont_bitset_words_intersect_has_any(dst, a, b, 4u);
    assert(has_any == ((ref_or != 0ULL) ? 1 : 0));
    for (uint32_t w = 0u; w < 4u; ++w) {
        assert(dst[w] == (a[w] & b[w]));
    }

    /* 4. Reusable speculative-wave scratch bitset slab strict bound `used < cap`. */
    uint32_t used = nondet_u32();
    uint32_t cap = nondet_u32();
    if (cap <= 1024u && used <= 1024u) {
        int32_t ok = kont_wave_bitset_slab_can_alloc(used, cap);
        if (ok) {
            assert(used < cap);
            assert(used + 1u <= cap);
        } else {
            assert(used >= cap);
        }
    }

    /* 5. O(1) prepend step-history start offset & capped length safety. */
    uint32_t max_w = nondet_u32();
    uint32_t step_i = nondet_u32();
    uint32_t base_hlen = nondet_u32();
    uint32_t hcap = 512u;
    if (max_w <= 64u && step_i <= max_w && base_hlen <= hcap) {
        uint32_t soff = kont_wave_step_hist_start(max_w, step_i);
        uint32_t elen = kont_wave_step_hist_len(step_i, base_hlen, hcap);
        assert(soff == max_w - step_i);
        assert(soff <= max_w);
        assert(elen <= hcap);
        assert((uint64_t)soff + (uint64_t)elen <= (uint64_t)max_w + (uint64_t)hcap);
        if (step_i > 0u) {
            uint32_t prev_soff = kont_wave_step_hist_start(max_w, step_i - 1u);
            assert(soff + 1u == prev_soff);
        }
    }

    return 0;
}
