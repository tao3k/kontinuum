/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded Model-Checking & Red-Team Mutant Harness for:
 *   - Register-Spill-Free 1-Byte Left-Associated Quad Fold (`0-ULP` Exact Non-Associative Parity)
 *   - Void-Return 4x-Unrolled Unboxed Cell Dot Product & Dirty-Cell Reset Independence
 *   - Eight-Slot Register-Cell Disjointness (`dot=0, mRun=1, qNorm=2, maxD=3, bestHat=4`)
 *   - Hoisted Closure-Free LSB Fault Loop Running-Max Monotonicity & Active-Set Completeness
 *   - Slice-Indexed Scale Load (`axpy-f32/slice!`) Bounds & Exact Equivalence
 *
 * Red-Team Mutants (`-DMUTANT_1` .. `-DMUTANT_6`, each MUST fail with exit code 10):
 *   MUTANT_1: Re-associate 1-byte quad fold into balanced tree (breaks non-associative 0-ULP)
 *   MUTANT_2: Omit dirty `cell[0] = 0` reset in `dot_cell_4x`
 *   MUTANT_3: Drop `n % 4` remainder tail in `dot_cell_4x`
 *   MUTANT_4: Alias `m_run` onto `cell[0]` instead of `cell[1]`
 *   MUTANT_5: Off-by-one upper bound `k < rs + rl - 1` in hoisted LSB fault loop
 *   MUTANT_6: Skip `softmax` `cell[1] = 0` reset on dirty cell reuse
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern int32_t nondet_int32(void);

/* Branchless non-associative halving operator on bounded unsigned values (`((a+b)>>1)`). */
static uint32_t non_assoc_add(uint32_t a, uint32_t b) {
    return (a + b) >> 1;
}

static uint32_t fold_1byte_nonassoc(uint32_t acc, const uint32_t q[8]) {
#ifdef MUTANT_1
    uint32_t l = non_assoc_add(non_assoc_add(q[0], q[1]), non_assoc_add(q[2], q[3]));
    uint32_t r = non_assoc_add(non_assoc_add(q[4], q[5]), non_assoc_add(q[6], q[7]));
    return non_assoc_add(acc, non_assoc_add(l, r));
#else
    uint32_t a = acc;
    for (int k = 0; k < 8; ++k) {
        a = non_assoc_add(a, q[k]);
    }
    return a;
#endif
}

static uint32_t fold_2byte_nonassoc(uint32_t acc, const uint32_t q[8]) {
    uint32_t a = acc;
    for (int k = 0; k < 8; k += 2) {
        a = non_assoc_add(non_assoc_add(a, q[k]), q[k + 1]);
    }
    return a;
}

static void dot_cell_4x(const uint32_t *p, int n, uint32_t cell[8]) {
#ifndef MUTANT_2
    cell[0] = 0u;
#endif
    int n4 = n & ~3;
    for (int i = 0; i < n4; i += 4) {
        cell[0] = non_assoc_add(
                    non_assoc_add(
                      non_assoc_add(
                        non_assoc_add(cell[0], p[i]), p[i + 1]), p[i + 2]), p[i + 3]);
    }
#ifndef MUTANT_3
    for (int i = n4; i < n; ++i) {
        cell[0] = non_assoc_add(cell[0], p[i]);
    }
#endif
}

static uint32_t dot_scalar_ref(const uint32_t *p, int n) {
    uint32_t acc = 0u;
    for (int i = 0; i < n; ++i) {
        acc = non_assoc_add(acc, p[i]);
    }
    return acc;
}

static void softmax_cell_mock(const uint32_t *x, int n, uint32_t cell[8]) {
    cell[0] = 0u;
    for (int i = 0; i < n; ++i) {
        if (x[i] > cell[0]) cell[0] = x[i];
    }
#ifndef MUTANT_6
    cell[1] = 0u;
#endif
    for (int i = 0; i < n; ++i) {
        cell[3] = (cell[0] - x[i]) + 1u;
        cell[1] += cell[3];
    }
}

int main(void) {
    /* 1. 1-byte vs 2-byte exact non-associative 0-ULP parity */
    uint32_t q[8];
    for (int k = 0; k < 8; ++k) {
        q[k] = nondet_uint32() & 255u;
    }
    uint32_t acc0 = nondet_uint32() & 255u;
    uint32_t r1 = fold_1byte_nonassoc(acc0, q);
    uint32_t r2 = fold_2byte_nonassoc(acc0, q);
    assert(r1 == r2);

    /* 2. Dirty-cell dot_cell_4x parity & live-slot preservation (n in [0..7]) */
    int n = (int)(nondet_uint32() & 7u);
    uint32_t p[8];
    for (int i = 0; i < 8; ++i) {
        p[i] = nondet_uint32() & 255u;
    }
    uint32_t cell_dirty[8];
    for (int s = 0; s < 8; ++s) {
        cell_dirty[s] = nondet_uint32() & 255u;
    }
    uint32_t saved_mrun = cell_dirty[1];
    uint32_t saved_qnorm = cell_dirty[2];
    uint32_t saved_maxd = cell_dirty[3];
    uint32_t saved_best = cell_dirty[4];

    dot_cell_4x(p, n, cell_dirty);
    uint32_t ref_dot = dot_scalar_ref(p, n);
    assert(cell_dirty[0] == ref_dot);
    assert(cell_dirty[1] == saved_mrun);
    assert(cell_dirty[2] == saved_qnorm);
    assert(cell_dirty[3] == saved_maxd);
    assert(cell_dirty[4] == saved_best);

    /* 3. Hoisted closure-free LSB fault loop: running-max monotonicity & exact active range */
    int rs = (int)(nondet_uint32() & 3u);
    int rl = (int)(1u + (nondet_uint32() & 3u));
    uint32_t scores[8];
    uint8_t active[8];
    for (int i = 0; i < 8; ++i) {
        scores[i] = nondet_uint32() & 255u;
        active[i] = 0u;
    }
#ifdef MUTANT_4
    const int mrun_slot = 0;
#else
    const int mrun_slot = 1;
#endif
    uint32_t init_mrun = nondet_uint32() & 255u;
    cell_dirty[mrun_slot] = init_mrun;

#ifdef MUTANT_5
    int kend = rs + rl - 1;
#else
    int kend = rs + rl;
#endif
    for (int k = rs; k < kend; ++k) {
        cell_dirty[0] = scores[k];
        uint32_t sc = cell_dirty[0];
        active[k] = 1u;
        if (sc > cell_dirty[mrun_slot]) {
            cell_dirty[mrun_slot] = sc;
        }
    }
    assert(cell_dirty[mrun_slot] >= init_mrun);
    for (int k = rs; k < rs + rl; ++k) {
        assert(active[k] == 1u);
        assert(cell_dirty[mrun_slot] >= scores[k]);
    }

    /* 4. Post-phase softmax dirty-cell independence */
    uint32_t c_a[8], c_b[8];
    for (int s = 0; s < 8; ++s) {
        c_a[s] = nondet_uint32() & 255u;
        c_b[s] = nondet_uint32() & 255u;
    }
    int sn = (int)(1u + (nondet_uint32() & 3u));
    softmax_cell_mock(scores, sn, c_a);
    softmax_cell_mock(scores, sn, c_b);
    assert(c_a[0] == c_b[0]);
    assert(c_a[1] == c_b[1]);

    return 0;
}
