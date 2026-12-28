/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking Harness + 6 Adversarial Red-Team Mutants:
 *   1. Lock-free cached RoPE `(pos -> cos/sin)` table indexing & geometric growth;
 *   2. Flat `s32vector` anchor + interior-block partition conservation & bounds;
 *   3. Reusable worker `seal-u32` buffer total-overwrite independence;
 *   4. Reusable `acc-cell` reset independence for `dot-f32/cell`.
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);

#define MAX_CAP 32u
#define MAX_HALF 8u
#define MAX_VIS 16u
#define MAX_WORDS 16u

static uint32_t rope_grow_cap(uint32_t cap, uint32_t pos) {
    uint32_t base = (cap < 4u) ? 4u : cap;
    uint32_t doubled = base * 2u;
#ifdef MUTANT_ROPE_GROW_OFF_BY_ONE
    uint32_t req = pos;
#else
    uint32_t req = pos + 1u;
#endif
    return (req > doubled) ? req : doubled;
}

static uint32_t rope_slot(uint32_t pos, uint32_t half, uint32_t i) {
#ifdef MUTANT_ROPE_SLOT_BAD_STRIDE
    return pos * (half - 1u) + i;
#else
    return pos * half + i;
#endif
}

static uint32_t seal_fold(const uint32_t *words, uint32_t n, uint32_t seed) {
    uint32_t h = seed;
    for (uint32_t i = 0u; i < n; i++) {
        h = ((h << 5) + h) ^ words[i];
    }
    return h;
}

int main(void) {
    /* 1. Cached RoPE table growth, slot bounds, and injectivity */
    uint32_t cap = nondet_u32();
    uint32_t pos = nondet_u32();
    uint32_t half = nondet_u32();
    uint32_t i1 = nondet_u32();
    uint32_t i2 = nondet_u32();
    __CPROVER_assume(cap <= 12u);
    __CPROVER_assume(pos < 16u);
    __CPROVER_assume(half >= 2u && half <= MAX_HALF);
    __CPROVER_assume(i1 < half && i2 < half);

    uint32_t new_cap = rope_grow_cap(cap, pos);
    assert(pos < new_cap);
    assert(new_cap >= cap);

    uint32_t s1 = rope_slot(pos, half, i1);
    assert(s1 < new_cap * half);

    if (pos > 0u) {
        uint32_t lpv = nondet_u32();
        __CPROVER_assume(lpv < pos);
        uint32_t s2 = rope_slot(lpv, half, i2);
        assert(s2 < new_cap * half);
        assert(s1 != s2);
    }

    /* 2. Flat s32vector anchor + interior-block partition */
    uint32_t n_vis = nondet_u32();
    uint32_t tpb = nondet_u32();
    uint32_t sink_b = nondet_u32();
    uint32_t local_b = nondet_u32();
    __CPROVER_assume(n_vis >= 1u && n_vis <= 8u);
    __CPROVER_assume(tpb == 2u || tpb == 4u);
    __CPROVER_assume(sink_b <= 2u && local_b <= 2u);

    uint32_t vis_ts[8];
    for (uint32_t k = 0u; k < n_vis; k++) {
        vis_ts[k] = nondet_u32();
        __CPROVER_assume(vis_ts[k] < 16u);
        if (k > 0u) {
            __CPROVER_assume(vis_ts[k] > vis_ts[k - 1u]);
        }
    }
    uint32_t cur_b = vis_ts[n_vis - 1u] / tpb;

    uint32_t anc_idxs[8];
    uint32_t int_bi[8], int_starts[8], int_lens[8], int_toks[8];
    uint32_t n_anc = 0u, n_iblk = 0u, n_itok = 0u;

    for (uint32_t idx = 0u; idx < n_vis; idx++) {
        uint32_t bi = vis_ts[idx] / tpb;
        int is_anc = (bi < sink_b) || (bi + local_b > cur_b);
#ifdef MUTANT_PARTITION_DOUBLE_COUNT
        if (is_anc) {
            anc_idxs[n_anc++] = idx;
            int_toks[n_itok++] = idx;
            continue;
        }
#endif
        if (is_anc) {
            assert(n_anc < n_vis);
            anc_idxs[n_anc++] = idx;
        } else {
            assert(n_itok < n_vis);
            if (n_iblk > 0u && int_bi[n_iblk - 1u] == bi) {
                int_lens[n_iblk - 1u] += 1u;
            } else {
                assert(n_iblk < n_vis);
                int_bi[n_iblk] = bi;
#ifdef MUTANT_PARTITION_BAD_START
                int_starts[n_iblk] = n_itok + 1u;
#else
                int_starts[n_iblk] = n_itok;
#endif
                int_lens[n_iblk] = 1u;
                n_iblk++;
            }
            int_toks[n_itok++] = idx;
        }
    }

    assert(n_anc + n_itok == n_vis);
    uint32_t sum_len = 0u;
    for (uint32_t b = 0u; b < n_iblk; b++) {
        assert(int_starts[b] == sum_len);
        assert(int_lens[b] >= 1u);
        assert(int_starts[b] + int_lens[b] <= n_itok);
        sum_len += int_lens[b];
    }
    assert(sum_len == n_itok);

    /* 3. Reusable worker seal-u32 scratch independence */
    uint32_t n_words = nondet_u32();
    __CPROVER_assume(n_words >= 1u && n_words <= 8u);
    uint32_t src[8], scratch1[8], scratch2[8];
    for (uint32_t i = 0u; i < 8u; i++) {
        src[i] = nondet_u32();
        scratch1[i] = nondet_u32();
        scratch2[i] = nondet_u32();
    }
#ifdef MUTANT_SEAL_SKIP_LAST_WORD
    uint32_t copy_n = n_words - 1u;
#else
    uint32_t copy_n = n_words;
#endif
    for (uint32_t i = 0u; i < copy_n; i++) {
        scratch1[i] = src[i];
        scratch2[i] = src[i];
    }
    uint32_t h1 = seal_fold(scratch1, n_words, 2166136261u);
    uint32_t h2 = seal_fold(scratch2, n_words, 2166136261u);
    assert(h1 == h2);

    /* 4. Reusable acc-cell reset independence */
    uint32_t prev1 = nondet_u32();
    uint32_t prev2 = nondet_u32();
    uint32_t val = nondet_u32();
    uint32_t cell1 = prev1;
    uint32_t cell2 = prev2;
#ifndef MUTANT_ACC_CELL_NO_RESET
    cell1 = 0u;
    cell2 = 0u;
#endif
    cell1 += val;
    cell2 += val;
    assert(cell1 == cell2);

    return 0;
}
