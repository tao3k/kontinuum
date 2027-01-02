/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded Model Check (CBMC) for:
 *   1. Left-to-right 4x-unrolled unboxed cell matvec equivalence under
 *      non-associative accumulation (exact 0-ULP tree preservation);
 *   2. 2x-unrolled Quad-LUT block loop & complete disjoint batch tiling
 *      (`4, 3, 2, 1` with zero sub-vector allocation);
 *   3. Two-stage parallel worker fail-closed seal verification equivalence;
 *   4. Per-head cached zero-GC manifold lookup & cross-layer reset isolation.
 *
 * Red-team mutation targets (MUTANT_1..MUTANT_6) must all fail verification
 * with rc = 10.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern int32_t nondet_int(void);
extern bool nondet_bool(void);

#define MAX_COLS 8u
#define MAX_BSZ  7u
#define MAX_VIS  4u
#define MAX_HEADS 4u

/* Deliberately non-associative deterministic ring step modeling IEEE-754
 * floating-point addition sensitivity to parenthesization order. */
static inline int32_t nonassoc_add(int32_t acc, int32_t term) {
    /* (acc ^ term) + (acc >> 1) - term is strictly non-associative. */
    uint32_t ua = (uint32_t)acc;
    uint32_t ut = (uint32_t)term;
    uint32_t res = ((ua << 1) ^ ut) + ((ua >> 1) ^ (ut << 2)) + 0x9Eu;
    return (int32_t)(res & 0xFFFFu);
}

/* 1. Left-to-right 4x-unrolled cell fold vs scalar reference */
static void check_unrolled4_matvec_equivalence(void) {
    uint32_t cols = nondet_uint();
    __CPROVER_assume(cols <= MAX_COLS);

    int32_t terms[MAX_COLS];
    for (uint32_t i = 0; i < cols; i++) {
        terms[i] = nondet_int() & 0xFF;
    }

    int32_t scalar_acc = 0;
    for (uint32_t i = 0; i < cols; i++) {
        scalar_acc = nonassoc_add(scalar_acc, terms[i]);
    }

    int32_t cell[1] = { 0 };
    uint32_t c4 = cols & ~3u;
    for (uint32_t i = 0; i < c4; i += 4u) {
#ifdef MUTANT_1
        /* Bug: reassociating pairwise ((t0+t1)+(t2+t3)) violates 0-ULP! */
        int32_t p01 = nonassoc_add(terms[i], terms[i + 1u]);
        int32_t p23 = nonassoc_add(terms[i + 2u], terms[i + 3u]);
        cell[0] = nonassoc_add(cell[0], nonassoc_add(p01, p23));
#else
        cell[0] = nonassoc_add(
                    nonassoc_add(
                      nonassoc_add(
                        nonassoc_add(cell[0], terms[i]),
                        terms[i + 1u]),
                      terms[i + 2u]),
                    terms[i + 3u]);
#endif
    }
    for (uint32_t i = c4; i < cols; i++) {
        cell[0] = nonassoc_add(cell[0], terms[i]);
    }

    assert(cell[0] == scalar_acc);
}

/* 2. 2x-unrolled 8-byte Quad-LUT block accumulation vs scalar k=0..7 */
static void check_unrolled2_quad_block(void) {
    int32_t q[8];
    for (uint32_t k = 0; k < 8u; k++) {
        q[k] = nondet_int() & 0xFF;
    }

    int32_t ref = 0;
    for (uint32_t k = 0; k < 8u; k++) {
        ref = nonassoc_add(ref, q[k]);
    }

    int32_t cell[1] = { 0 };
    for (uint32_t k = 0; k < 8u; k += 2u) {
#ifdef MUTANT_2
        /* Bug: skipping odd k+1 byte silently drops half the weights! */
        cell[0] = nonassoc_add(cell[0], q[k]);
#else
        cell[0] = nonassoc_add(nonassoc_add(cell[0], q[k]), q[k + 1u]);
#endif
    }

    assert(cell[0] == ref);
}

/* 3. Disjoint batch tiling (4, 3, 2, 1) visits every row exactly once */
static void check_batch_tiling_cover(void) {
    uint32_t bsz = nondet_uint();
    __CPROVER_assume(bsz >= 1u && bsz <= MAX_BSZ);

    uint8_t seen[MAX_BSZ] = { 0 };
    uint32_t off = 0u;

    while (off < bsz) {
        uint32_t rem = bsz - off;
        uint32_t step = 0u;
        if (rem >= 4u) {
            step = 4u;
        } else if (rem == 3u) {
#ifdef MUTANT_3
            /* Bug: mishandling rem==3 as step=2 drops row off+2! */
            step = 2u;
#else
            step = 3u;
#endif
        } else if (rem == 2u) {
            step = 2u;
        } else {
            step = 1u;
        }
        assert(step >= 1u && step <= 4u);
        assert(off + step <= bsz);
        for (uint32_t j = 0; j < step; j++) {
            seen[off + j] += 1u;
        }
#ifdef MUTANT_3
        if (rem == 3u) {
            off += 3u; /* advance past dropped row */
            continue;
        }
#endif
        off += step;
    }

    assert(off == bsz);
    for (uint32_t j = 0; j < bsz; j++) {
        assert(seen[j] == 1u);
    }
}

/* 4. Two-stage parallel worker fail-closed seal verification equivalence */
static int serial_classify(bool lowbit, bool exact_only, bool slab_ok,
                           bool g_ok, bool u_ok, bool d_ok) {
    if (!slab_ok) return 0; /* fail-closed */
    if (exact_only) return 1; /* exact-fp32 */
    if (lowbit) return (g_ok && u_ok && d_ok) ? 2 : 0;
    return 1;
}

static void check_parallel_worker_seal(void) {
    bool lowbit = nondet_bool();
    bool exact_only = nondet_bool();
    bool slab_ok = nondet_bool();
    bool g_ok = nondet_bool();
    bool u_ok = nondet_bool();
    bool d_ok = nondet_bool();

    int ref_mode = serial_classify(lowbit, exact_only, slab_ok, g_ok, u_ok, d_ok);

    /* Fast main-thread structural classify */
    int fast_mode = !slab_ok ? 0 : (exact_only ? 1 : (lowbit ? 2 : 1));

    /* Parallel worker pre-execution seal verification */
    int worker_mode = fast_mode;
    if (fast_mode == 2) {
#ifdef MUTANT_4
        /* Bug: forgetting down-projection seal check allows tampered down matrix! */
        if (!(g_ok && u_ok)) worker_mode = 0;
#else
        if (!(g_ok && u_ok && d_ok)) worker_mode = 0;
#endif
    }

    assert(worker_mode == ref_mode);
    if (lowbit && !exact_only && !(g_ok && u_ok && d_ok)) {
        assert(worker_mode == 0);
    }
}

/* 5. Per-head cached zero-GC manifold lookup & cross-layer reset isolation */
static void check_per_head_kv_cache_and_flat_vis(void) {
    uint32_t n_vis = nondet_uint();
    uint32_t nh = nondet_uint();
    __CPROVER_assume(n_vis >= 1u && n_vis <= MAX_VIS);
    __CPROVER_assume(nh >= 1u && nh <= MAX_HEADS);

    /* Previous layer left stale cache entries in reusable scratch */
    bool cache_present[MAX_VIS];
    int32_t cache_val[MAX_VIS];
    int32_t cur_layer_kv[MAX_VIS];
    for (uint32_t i = 0; i < MAX_VIS; i++) {
        cache_present[i] = true;
        cache_val[i] = nondet_int() & 0xFF;
        cur_layer_kv[i] = nondet_int() & 0xFF;
    }

    /* Layer-entry reset clears [0 .. n_vis) */
#ifndef MUTANT_5
    for (uint32_t i = 0; i < n_vis; i++) {
        cache_present[i] = false;
    }
#endif

    uint32_t decode_calls = 0u;
    for (uint32_t h = 0; h < nh; h++) {
        for (uint32_t idx = 0; idx < n_vis; idx++) {
            int32_t got = 0;
            if (cache_present[idx]) {
                got = cache_val[idx];
            } else {
                got = cur_layer_kv[idx];
                decode_calls += 1u;
#ifndef MUTANT_6
                cache_val[idx] = got;
                cache_present[idx] = true;
#endif
            }
            assert(got == cur_layer_kv[idx]);
        }
    }

    /* Strictly at most one decode per visible token across all nh heads */
    assert(decode_calls == n_vis);
}

int main(void) {
    check_unrolled4_matvec_equivalence();
    check_unrolled2_quad_block();
    check_batch_tiling_cover();
    check_parallel_worker_seal();
    check_per_head_kv_cache_and_flat_vis();
    return 0;
}
