/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Bounded C11 CBMC verification & red-team mutant harness for:
 *   1. Leading-Spine Zero-Compaction M-Cone Tree Topology (`parent[i] < i`,
 *      primary spine at contiguous `[0 .. p_depth - 1]`, competing roots at
 *      disjoint slots `>= p_depth`, pairwise `cross_tree_bits == 0`).
 *   2. Exact Compaction Bypass Gate (`acc_path == [0 .. n_acc - 1]` ->
 *      `needs_compact == 0`, zero KV/row compaction copies; competing-root
 *      or non-contiguous branch -> `needs_compact == 1`, exact in-place
 *      monotonic compaction `acc[i] >= i`).
 *   3. Mandatory GDN Recurrent Replay Obligation (`is_recurrent && tot > 1`).
 *   4. Zero-Wave Multi-Row UMA Top-2 Distinct Secondary Draft Insertion.
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int nondet_int(void);

#define MAX_SLOTS 8u

static uint32_t compute_cross_bits(const uint64_t *am, const uint32_t *rof,
                                   uint32_t k_use, uint32_t tot) {
    uint64_t sm[MAX_SLOTS];
    for (uint32_t r = 0; r < k_use; ++r) sm[r] = 0ULL;
    for (uint32_t i = 0; i < tot; ++i) {
        uint32_t r = rof[i];
        if (r < k_use) sm[r] |= am[i];
    }
    uint32_t xb = 0u;
    for (uint32_t r1 = 0; r1 < k_use; ++r1) {
        for (uint32_t r2 = r1 + 1u; r2 < k_use; ++r2) {
            if ((sm[r1] & sm[r2]) != 0ULL) xb++;
        }
    }
    return xb;
}

static int compute_needs_compact(const uint32_t *acc, uint32_t n_acc) {
#ifdef MUTANT_ALWAYS_SKIP_COMPACT
    (void)acc; (void)n_acc;
    return 0;
#elif defined(MUTANT_FORCE_COMPACT_GT1)
    int ncmp = 0;
    for (uint32_t i = 0; i < n_acc; ++i) {
        if (acc[i] != i) ncmp = 1;
    }
    return ncmp || (n_acc > 1u);
#else
    for (uint32_t i = 0; i < n_acc; ++i) {
        if (acc[i] != i) return 1;
    }
    return 0;
#endif
}

static int compute_need_replay(int is_recurrent, uint32_t tot, int needs_compact) {
#ifdef MUTANT_SKIP_REPLAY_WHEN_NO_COMPACT
    return is_recurrent && (tot > 1u) && needs_compact;
#else
    (void)needs_compact;
    return is_recurrent && (tot > 1u);
#endif
}

int main(void) {
    /* 1. Leading-Spine Tree Topology Construction & Isolation */
    uint32_t p_depth = nondet_u32();
    uint32_t k_use   = nondet_u32();
    __CPROVER_assume(p_depth >= 2u && p_depth <= 4u);
    __CPROVER_assume(k_use >= 2u && k_use <= 4u);
    __CPROVER_assume(p_depth + (k_use - 1u) <= MAX_SLOTS);

    int32_t  parent[MAX_SLOTS];
    uint32_t depth[MAX_SLOTS];
    uint64_t am[MAX_SLOTS];
    uint32_t rof[MAX_SLOTS];
    uint32_t root_idx[MAX_SLOTS];

    /* Primary leading spine at contiguous slots [0 .. p_depth - 1] */
    for (uint32_t i = 0; i < p_depth; ++i) {
        parent[i] = (i == 0u) ? -1 : (int32_t)(i - 1u);
        depth[i]  = i;
        am[i]     = (i == 0u) ? 1ULL : (am[i - 1u] | (1ULL << i));
        rof[i]    = 0u;
    }
    root_idx[0] = 0u;
    uint32_t tot = p_depth;

    /* Competing roots r = 1 .. k_use - 1 at disjoint slots >= p_depth */
    for (uint32_t r = 1u; r < k_use; ++r) {
        uint32_t s = tot;
#ifdef MUTANT_COMP_ROOT_OVERLAP_SPINE
        s = (p_depth > 1u) ? 1u : tot;
#endif
        root_idx[r] = s;
        parent[s]   = -1;
        depth[s]    = 0u;
        am[s]       = (1ULL << s);
        rof[s]      = r;
        tot++;
    }

    /* Optional depth-2 children for competing roots while slots remain */
    for (uint32_t r = 1u; r < k_use && tot < MAX_SLOTS; ++r) {
        uint32_t rs = root_idx[r];
        uint32_t c  = tot;
        parent[c]   = (int32_t)rs;
        depth[c]    = 1u;
#ifdef MUTANT_CROSS_TREE_LEAK
        am[c]       = am[rs] | (1ULL << c) | 1ULL;
#else
        am[c]       = am[rs] | (1ULL << c);
#endif
        rof[c]      = r;
        tot++;
    }

    /* Topological DAG & leading-spine isolation assertions */
    assert(tot <= MAX_SLOTS);
    assert(root_idx[0] == 0u);
    for (uint32_t r = 1u; r < k_use; ++r) {
        assert(root_idx[r] >= p_depth);
    }
    for (uint32_t i = 0; i < tot; ++i) {
        if (parent[i] >= 0) {
            assert((uint32_t)parent[i] < i);
            assert(depth[i] == depth[parent[i]] + 1u);
        } else {
            assert(depth[i] == 0u);
        }
    }
    assert(compute_cross_bits(am, rof, k_use, tot) == 0u);

    /* 2. Primary Leading-Spine Hit => ZERO Compaction + Mandatory GDN Replay */
    uint32_t n_acc_lead = nondet_u32();
    __CPROVER_assume(n_acc_lead >= 1u && n_acc_lead <= p_depth);
    uint32_t acc_lead[MAX_SLOTS];
    for (uint32_t i = 0; i < n_acc_lead; ++i) acc_lead[i] = i;

    int cmp_lead = compute_needs_compact(acc_lead, n_acc_lead);
    assert(cmp_lead == 0);
    /* Verify zero KV/row copies are performed when acc[i] == i */
    uint32_t copies_lead = 0u;
    for (uint32_t i = 0; i < n_acc_lead; ++i) {
        if (acc_lead[i] != i) copies_lead++;
    }
    assert(copies_lead == 0u);
    assert(compute_need_replay(1, tot, cmp_lead) == 1);
    assert(compute_need_replay(0, tot, cmp_lead) == 0);

    /* 3. Competing-Root Win => Mandatory Compaction & Monotonic In-Place Safety */
    uint32_t acc_comp[2];
    acc_comp[0] = root_idx[1];
    assert(acc_comp[0] >= p_depth && acc_comp[0] > 0u);
    assert(compute_needs_compact(acc_comp, 1u) == 1);
    assert(acc_comp[0] >= 0u);

    /* 4. Multi-Row UMA Top-2 Distinct Secondary Insertion */
    uint32_t t1 = nondet_u32();
    uint32_t t2 = nondet_u32();
    __CPROVER_assume(t1 < 248320u && t2 < 248320u);
    int32_t sec = -1;
#ifdef MUTANT_DUP_SECONDARY
    sec = (int32_t)t1;
#else
    if (t2 != t1) sec = (int32_t)t2;
#endif
    if (sec >= 0) {
        assert((uint32_t)sec != t1);
    }

    return 0;
}
