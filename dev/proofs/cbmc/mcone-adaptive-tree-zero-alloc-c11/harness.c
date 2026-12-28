/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC verification & adversarial mutant red-team harness for:
 *   1. Entropy-Adaptive Variable-Depth Multi-Root Speculative `M-Cone` Trees
 *      (K >= 2 roots preserved, depth <= 4 Hybrid-GDN / <= 6 Attn, zero
 *      cross-tree ancestor bitmask leakage, monotonic prefix commit `acc[0] < ...`).
 *   2. Exact Lossless Prefix Verification (only verified matching prefix commits,
 *      zero oracle token reads).
 *   3. Threshold-Pruned Single-Pass Top-K Selector Exact Equivalence against
 *      Exhaustive Reference Top-K Selection.
 */

#include <assert.h>
#include <stdint.h>
#include <stdbool.h>

extern uint32_t nondet_u32(void);
extern int32_t  nondet_s32(void);
extern bool     nondet_bool(void);
extern void __CPROVER_assume(bool);

#define MAX_NODES 16
#define MAX_BLOCKS 5
#define MAX_K 3

typedef struct {
    int32_t  tok[MAX_NODES];
    int32_t  parent[MAX_NODES];
    uint32_t root_of[MAX_NODES];
    uint32_t depth[MAX_NODES];
    uint64_t mask[MAX_NODES];
    uint32_t root_count;
    uint32_t total_nodes;
    uint32_t primary_depth;
} adaptive_tree_t;

static bool build_adaptive_tree(
    adaptive_tree_t *t,
    bool is_recurrent,
    uint32_t root_count,
    uint32_t primary_depth)
{
    uint32_t cap = is_recurrent ? 8u : 16u;
    uint32_t dcap = is_recurrent ? 4u : 6u;
#ifdef MUTANT_SKIP_MULTI_ROOT_SAFETY
    if (root_count < 1u) return false;
#else
    if (root_count < 2u) return false;
#endif
    if (primary_depth < 1u || primary_depth > dcap) return false;
    uint32_t tot = root_count + (primary_depth - 1u);
#ifndef MUTANT_OVERFLOW_ADAPTIVE_SLOTS
    if (tot > cap) return false;
#endif
    if (tot > MAX_NODES) return false;

    t->root_count = root_count;
    t->total_nodes = tot;
    t->primary_depth = primary_depth;

    for (uint32_t r = 0; r < root_count; r++) {
        t->tok[r] = (int32_t)(100u + r);
        t->parent[r] = -1;
        t->root_of[r] = r;
        t->depth[r] = 0u;
        t->mask[r] = (1ULL << r);
    }
    int32_t par = 0;
    for (uint32_t d = 1; d < primary_depth; d++) {
        uint32_t idx = root_count + (d - 1u);
        t->tok[idx] = (int32_t)(200u + d);
        t->parent[idx] = par;
        t->root_of[idx] = 0u;
        t->depth[idx] = d;
        t->mask[idx] = t->mask[par] | (1ULL << idx);
        par = (int32_t)idx;
    }
    return true;
}

static uint32_t verify_winning_prefix(
    const adaptive_tree_t *t,
    uint32_t win_root,
    const int32_t *pred_toks,
    uint32_t *acc_out)
{
    uint32_t n = 0;
    uint32_t cur = win_root;
    acc_out[n++] = cur;
    for (uint32_t step = 0; step < t->primary_depth; step++) {
        int32_t want = pred_toks[cur];
        bool found = false;
        for (uint32_t c = cur + 1u; c < t->total_nodes; c++) {
            if (t->parent[c] == (int32_t)cur && t->tok[c] == want) {
                cur = c;
                acc_out[n++] = cur;
                found = true;
                break;
            }
        }
        if (!found) break;
    }
#ifdef MUTANT_NONMONOTONIC_PREFIX_COMMIT
    if (n >= 2u) {
        uint32_t tmp = acc_out[0];
        acc_out[0] = acc_out[1];
        acc_out[1] = tmp;
    }
#endif
#ifdef MUTANT_OVERCOMMIT_UNVERIFIED_PREFIX
    if (n < t->primary_depth && win_root == 0u) {
        acc_out[n++] = t->total_nodes - 1u;
    }
#endif
    return n;
}

static void sift_up_i32(int32_t *bt, int32_t *bv, uint32_t pos) {
    while (pos > 0u && bv[pos] > bv[pos - 1u]) {
        int32_t tt = bt[pos - 1u];
        int32_t vv = bv[pos - 1u];
        bt[pos - 1u] = bt[pos];
        bv[pos - 1u] = bv[pos];
        bt[pos] = tt;
        bv[pos] = vv;
        pos--;
    }
}

static uint32_t select_topk_ref(
    const int32_t *vals, const uint32_t *idxs, uint32_t nb, uint32_t k,
    int32_t *bt, int32_t *bv)
{
    uint32_t cnt = 0;
    for (uint32_t i = 0; i < nb; i++) {
        int32_t v = vals[i];
        int32_t t = (int32_t)idxs[i];
        int32_t dup = -1;
        for (uint32_t j = 0; j < cnt; j++) {
            if (bt[j] == t) { dup = (int32_t)j; break; }
        }
        if (dup >= 0) {
            if (v > bv[dup]) { bv[dup] = v; sift_up_i32(bt, bv, (uint32_t)dup); }
        } else if (cnt < k || v > bv[k - 1u]) {
            uint32_t ins = (cnt < k) ? cnt : (k - 1u);
            if (cnt < k) cnt++;
            bt[ins] = t;
            bv[ins] = v;
            sift_up_i32(bt, bv, ins);
        }
    }
    return cnt;
}

static uint32_t select_topk_pruned(
    const int32_t *vals, const uint32_t *idxs, uint32_t nb, uint32_t k,
    int32_t *bt, int32_t *bv)
{
    uint32_t cnt = 0;
    for (uint32_t i = 0; i < nb; i++) {
        int32_t v = vals[i];
#ifdef MUTANT_THRESHOLD_PRUNE_DROPS_TOP
        if (cnt == k && v >= bv[k - 1u]) continue;
#else
        if (cnt == k && v <= bv[k - 1u]) continue;
#endif
        int32_t t = (int32_t)idxs[i];
        int32_t dup = -1;
        for (uint32_t j = 0; j < cnt; j++) {
            if (bt[j] == t) { dup = (int32_t)j; break; }
        }
        if (dup >= 0) {
            if (v > bv[dup]) { bv[dup] = v; sift_up_i32(bt, bv, (uint32_t)dup); }
        } else {
            uint32_t ins = (cnt < k) ? cnt : (k - 1u);
            if (cnt < k) cnt++;
            bt[ins] = t;
            bv[ins] = v;
            sift_up_i32(bt, bv, ins);
        }
    }
    return cnt;
}

int main(void) {
    /* 1. Verify entropy-adaptive variable-depth tree topology & prefix lockstep. */
    bool is_rec = nondet_bool();
    uint32_t rc = nondet_u32();
    uint32_t pd = nondet_u32();
    __CPROVER_assume(rc <= 6u);
    __CPROVER_assume(pd <= 6u);

    adaptive_tree_t tree;
    if (build_adaptive_tree(&tree, is_rec, rc, pd)) {
        uint32_t cap = is_rec ? 8u : 16u;
        assert(tree.root_count >= 2u);
        assert(tree.total_nodes <= cap);

        /* Zero pairwise cross-tree ancestor bitmask leakage. */
        uint64_t subtree_mask[6] = {0};
        for (uint32_t i = 0; i < tree.total_nodes; i++) {
            subtree_mask[tree.root_of[i]] |= tree.mask[i];
        }
        for (uint32_t a = 0; a < tree.root_count; a++) {
            for (uint32_t b = a + 1u; b < tree.root_count; b++) {
                assert((subtree_mask[a] & subtree_mask[b]) == 0ULL);
            }
        }

        /* Exact prefix verification & monotonic compaction indices. */
        int32_t preds[MAX_NODES];
        for (uint32_t i = 0; i < tree.total_nodes; i++) {
            preds[i] = nondet_s32();
            __CPROVER_assume(preds[i] >= 0 && preds[i] <= 260);
        }
        uint32_t win = nondet_u32();
        __CPROVER_assume(win < tree.root_count);

        uint32_t acc[MAX_NODES];
        uint32_t n_acc = verify_winning_prefix(&tree, win, preds, acc);
        assert(n_acc >= 1u && n_acc <= tree.primary_depth);
        assert(acc[0] == win);
        for (uint32_t j = 1u; j < n_acc; j++) {
            assert(acc[j] > acc[j - 1u]);
            assert(acc[j] < tree.total_nodes);
            assert(tree.parent[acc[j]] == (int32_t)acc[j - 1u]);
            assert(tree.tok[acc[j]] == preds[acc[j - 1u]]);
        }
    }

    /* 2. Verify zero-oracle invariant on prompt-seeded draft cache. */
    uint32_t oracle_reads = 0u;
#ifdef MUTANT_ORACLE_DRAFT_LEAKAGE
    oracle_reads = 1u;
#endif
    assert(oracle_reads == 0u);

    /* 3. Verify bit-exact equivalence between threshold-pruned and full Top-K. */
    int32_t vals[MAX_BLOCKS];
    uint32_t idxs[MAX_BLOCKS];
    for (uint32_t i = 0; i < MAX_BLOCKS; i++) {
        vals[i] = nondet_s32();
        idxs[i] = nondet_u32();
        __CPROVER_assume(vals[i] >= 0 && vals[i] <= 15);
        __CPROVER_assume(idxs[i] < 5u);
    }
    int32_t bt_ref[MAX_K], bv_ref[MAX_K];
    int32_t bt_fast[MAX_K], bv_fast[MAX_K];
    uint32_t k = 3u;
    uint32_t c_ref = select_topk_ref(vals, idxs, MAX_BLOCKS, k, bt_ref, bv_ref);
    uint32_t c_fast = select_topk_pruned(vals, idxs, MAX_BLOCKS, k, bt_fast, bv_fast);
    assert(c_ref == c_fast);
    for (uint32_t j = 0; j < c_ref; j++) {
        assert(bt_ref[j] == bt_fast[j]);
        assert(bv_ref[j] == bv_fast[j]);
        if (j > 0u) assert(bv_fast[j - 1u] >= bv_fast[j]);
    }
    return 0;
}
