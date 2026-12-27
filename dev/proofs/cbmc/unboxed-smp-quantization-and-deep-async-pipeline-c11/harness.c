/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & Adversarial Red-Team Harness for:
 *   - Strictly left-associated 4x-unrolled unboxed accumulation parity,
 *   - 2-bit symmetric quad packing & full-block fast-path equivalence,
 *   - Disjoint-slab parallel SMP prepack / refinement job partitioning,
 *   - Configurable bounded deep async lookahead stage capacity [1, 4].
 *
 * Baseline:
 *   cbmc harness.c --bounds-check --pointer-check --signed-overflow-check --unwind 20
 * Mutants (6/6 must fail with rc = 10):
 *   -DMUTANT_PAIRWISE_REASSOC
 *   -DMUTANT_PACK_SHIFT_OVERLAP
 *   -DMUTANT_UNCLAMPED_STAGE_CAP
 *   -DMUTANT_SHARED_STAGE_INDEX
 *   -DMUTANT_DISJOINT_SLAB_RACE
 *   -DMUTANT_STALE_REFINE_INSTALL
 */

#include <assert.h>
#include <stdint.h>
#include <stdbool.h>

extern int nondet_int(void);
extern unsigned int nondet_uint(void);

static int32_t non_assoc_op(int32_t acc, int32_t x) {
    return (acc * 2) + x;
}

static int32_t fold_scalar(const int32_t *xs, int n) {
    int32_t acc = 0;
    for (int i = 0; i < n; ++i) {
        acc = non_assoc_op(acc, xs[i]);
    }
    return acc;
}

static int32_t fold_unrolled4(const int32_t *xs, int n) {
    int32_t acc = 0;
    int n4 = n & ~3;
    int i = 0;
    for (; i < n4; i += 4) {
#ifdef MUTANT_PAIRWISE_REASSOC
        int32_t p0 = non_assoc_op(xs[i], xs[i + 1]);
        int32_t p1 = non_assoc_op(xs[i + 2], xs[i + 3]);
        acc = non_assoc_op(acc, non_assoc_op(p0, p1));
#else
        acc = non_assoc_op(
                non_assoc_op(
                  non_assoc_op(
                    non_assoc_op(acc, xs[i]),
                    xs[i + 1]),
                  xs[i + 2]),
                xs[i + 3]);
#endif
    }
    for (; i < n; ++i) {
        acc = non_assoc_op(acc, xs[i]);
    }
    return acc;
}

static uint8_t pack_quad(uint8_t c0, uint8_t c1, uint8_t c2, uint8_t c3) {
#ifdef MUTANT_PACK_SHIFT_OVERLAP
    return (uint8_t)(c0 | (c1 << 1) | (c2 << 4) | (c3 << 6));
#else
    return (uint8_t)(c0 | (c1 << 2) | (c2 << 4) | (c3 << 6));
#endif
}

static int clamp_stage_cap(int req) {
#ifdef MUTANT_UNCLAMPED_STAGE_CAP
    return req;
#else
    if (req < 1) return 1;
    if (req > 4) return 4;
    return req;
#endif
}

static bool refine_admissible(int slab_gen, int target_gen, int tier, bool cold_ok) {
#ifdef MUTANT_STALE_REFINE_INSTALL
    (void)slab_gen;
    (void)target_gen;
    return (tier == 1) && cold_ok;
#else
    return (slab_gen == target_gen) && (tier == 1) && cold_ok;
#endif
}

int main(void) {
    /* 1. Left-associated 4x-unrolled fold parity on non-associative operator */
    int n = nondet_int();
    __CPROVER_assume(n >= 0 && n <= 11);
    int32_t xs[11];
    for (int i = 0; i < 11; ++i) {
        xs[i] = nondet_int();
        __CPROVER_assume(xs[i] >= -8 && xs[i] <= 8);
    }
    assert(fold_unrolled4(xs, n) == fold_scalar(xs, n));

    /* 2. 2-bit symmetric quad pack/unpack exactness */
    uint8_t c0 = (uint8_t)(nondet_uint() & 3u);
    uint8_t c1 = (uint8_t)(nondet_uint() & 3u);
    uint8_t c2 = (uint8_t)(nondet_uint() & 3u);
    uint8_t c3 = (uint8_t)(nondet_uint() & 3u);
    uint8_t pk = pack_quad(c0, c1, c2, c3);
    assert((pk & 3u) == c0);
    assert(((pk >> 2) & 3u) == c1);
    assert(((pk >> 4) & 3u) == c2);
    assert(((pk >> 6) & 3u) == c3);

    /* 3. Configurable bounded async stage capacity [1, 4] & memory ceiling */
    int req_cap = nondet_int();
    __CPROVER_assume(req_cap >= -4 && req_cap <= 12);
    int stage_cap = clamp_stage_cap(req_cap);
    assert(stage_cap >= 1 && stage_cap <= 4);
    int expert_kb = 3072;
    assert(stage_cap * expert_kb <= 4 * expert_kb);

    /* 4. Disjoint stage buffer slot assignment for admitted async jobs */
    int max_admit = nondet_int();
    __CPROVER_assume(max_admit >= 0 && max_admit <= 8);
    int admitted = (max_admit < stage_cap) ? max_admit : stage_cap;
    bool used_stage[4] = {false, false, false, false};
    for (int j = 0; j < admitted; ++j) {
#ifdef MUTANT_SHARED_STAGE_INDEX
        int si = 0;
#else
        int si = j;
#endif
        assert(si >= 0 && si < stage_cap);
        assert(!used_stage[si]);
        used_stage[si] = true;
    }

    /* 5. Disjoint-slab parallel SMP prepack/refinement partitioning */
    int njobs = nondet_int();
    __CPROVER_assume(njobs >= 1 && njobs <= 12);
    int workers = 4;
    int slab_writes[12] = {0};
    for (int w = 0; w < workers; ++w) {
        for (int idx = w; idx < njobs; idx += workers) {
#ifdef MUTANT_DISJOINT_SLAB_RACE
            int target = (idx == 1) ? 0 : idx;
#else
            int target = idx;
#endif
            assert(slab_writes[target] == 0);
            slab_writes[target] += 1;
        }
    }
    for (int idx = 0; idx < njobs; ++idx) {
        assert(slab_writes[idx] == 1);
    }

    /* 6. Stale-generation refinement guard */
    int slab_gen = nondet_int();
    int target_gen = nondet_int();
    int tier = nondet_int();
    __CPROVER_assume(slab_gen >= 0 && slab_gen <= 16);
    __CPROVER_assume(target_gen >= 0 && target_gen <= 16);
    __CPROVER_assume(tier >= 0 && tier <= 3);
    bool cold_ok = (nondet_int() != 0);
    bool adm = refine_admissible(slab_gen, target_gen, tier, cold_ok);
    if (slab_gen != target_gen || tier != 1 || !cold_ok) {
        assert(!adm);
    }

    return 0;
}
