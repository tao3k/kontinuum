/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Bounded C11 CBMC verification & red-team mutant harness for:
 *   1. Confidence-Adaptive Neural-Spine Horizon Allocation (`D in [2 .. 7]`
 *      inside 8-slot Hybrid-GDN, strictly reserving `K >= 2` competing roots).
 *   2. Deep Leading-Spine Zero-Compaction Topology (`[0 .. D - 1]` contiguous,
 *      competing roots `>= D`, `parent[i] < i`, `cross_bits == 0`,
 *      `needs_compact == 0` for all `n_acc in [1 .. D]`).
 *   3. Fused 1-CB Async Prefetch Coherence (`anchor`, `epoch`, `pending_stash`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int nondet_int(void);

#define MAX_SLOTS 8u
#define GDN_NEURAL_DCAP 7u

static uint32_t min_u32(uint32_t a, uint32_t b) { return a < b ? a : b; }
static uint32_t max_u32(uint32_t a, uint32_t b) { return a > b ? a : b; }

static uint32_t neural_horizon_depth(uint32_t p1_bps, uint32_t margin_bps,
                                     uint32_t ewma_bps, uint32_t proposed_len) {
    uint32_t raw = 1u + proposed_len;
#ifdef MUTANT_DEPTH_FILLS_ALL_SLOTS
    return min_u32(MAX_SLOTS, max_u32(2u, raw));
#elif defined(MUTANT_ALLOW_OVEREXPAND_LOW_CONF)
    (void)p1_bps; (void)margin_bps; (void)ewma_bps;
    return max_u32(2u, min_u32(GDN_NEURAL_DCAP, raw));
#else
    uint32_t tier_cap;
    if ((p1_bps >= 7500u || margin_bps >= 3000u) && ewma_bps >= 3500u) {
        tier_cap = GDN_NEURAL_DCAP;
    } else if (p1_bps >= 5000u || margin_bps >= 1500u) {
        tier_cap = 5u;
    } else {
        tier_cap = 4u;
    }
    return max_u32(2u, min_u32(tier_cap, raw));
#endif
}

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

static int needs_compact_path(const uint32_t *acc, uint32_t n_acc) {
#ifdef MUTANT_SKIP_COMPACT_COMP_WIN
    (void)acc; (void)n_acc;
    return 0;
#else
    for (uint32_t i = 0; i < n_acc; ++i) {
        if (acc[i] != i) return 1;
    }
    return 0;
#endif
}

static int prefetch_hit_admissible(int valid, uint32_t pf_anchor, uint32_t next_root,
                                   uint32_t pf_epoch, uint32_t ctx_epoch, uint32_t stash) {
#ifdef MUTANT_STALE_PREFETCH_ANCHOR
    (void)pf_anchor; (void)next_root;
    return valid && (pf_epoch == ctx_epoch) && (stash == 0u);
#elif defined(MUTANT_STALE_PREFETCH_EPOCH)
    (void)pf_epoch; (void)ctx_epoch;
    return valid && (pf_anchor == next_root) && (stash == 0u);
#else
    return valid && (pf_anchor == next_root) && (pf_epoch == ctx_epoch) && (stash == 0u);
#endif
}

int main(void) {
    /* 1. Confidence-Adaptive Neural Horizon Depth & Multi-Root Conservation */
    uint32_t p1_bps      = nondet_u32();
    uint32_t margin_bps  = nondet_u32();
    uint32_t ewma_bps    = nondet_u32();
    uint32_t prop_len    = nondet_u32();
    uint32_t desired_k   = nondet_u32();
    __CPROVER_assume(p1_bps <= 10000u);
    __CPROVER_assume(margin_bps <= 10000u);
    __CPROVER_assume(ewma_bps <= 10000u);
    __CPROVER_assume(prop_len >= 1u && prop_len <= 7u);
    __CPROVER_assume(desired_k >= 2u && desired_k <= 4u);

    uint32_t d = neural_horizon_depth(p1_bps, margin_bps, ewma_bps, prop_len);
    assert(d >= 2u && d <= GDN_NEURAL_DCAP);
    if (p1_bps < 5000u && margin_bps < 1500u) {
        assert(d <= 4u);
    }

    uint32_t rem = MAX_SLOTS - d;
    uint32_t k_use = min_u32(desired_k, 1u + rem);
    assert(k_use >= 2u);
    assert(d + (k_use - 1u) <= MAX_SLOTS);

    /* 2. Leading-Spine Topology up to D = 7 + Disjoint Competing Roots */
    int32_t  parent[MAX_SLOTS];
    uint32_t depth[MAX_SLOTS];
    uint64_t am[MAX_SLOTS];
    uint32_t rof[MAX_SLOTS];
    uint32_t root_idx[MAX_SLOTS];

    for (uint32_t i = 0; i < d; ++i) {
        parent[i] = (i == 0u) ? -1 : (int32_t)(i - 1u);
        depth[i]  = i;
        am[i]     = (i == 0u) ? 1ULL : (am[i - 1u] | (1ULL << i));
        rof[i]    = 0u;
    }
    root_idx[0] = 0u;
    uint32_t tot = d;

    for (uint32_t r = 1u; r < k_use; ++r) {
        uint32_t s = tot;
#ifdef MUTANT_COMP_ROOT_COLLIDES_SPINE
        s = d - 1u;
#endif
        root_idx[r] = s;
        parent[s]   = -1;
        depth[s]    = 0u;
        am[s]       = (1ULL << s);
        rof[s]      = r;
        tot++;
    }

    assert(tot <= MAX_SLOTS);
    for (uint32_t r = 1u; r < k_use; ++r) {
        assert(root_idx[r] >= d);
    }
    for (uint32_t i = 0; i < tot; ++i) {
        if (parent[i] >= 0) {
            assert((uint32_t)parent[i] < i);
            assert(depth[i] == depth[parent[i]] + 1u);
        }
    }
    assert(compute_cross_bits(am, rof, k_use, tot) == 0u);

    /* 3. Leading-Spine Hit (n_acc in [1 .. d]) => ZERO Compaction; Competing Win => Compaction */
    uint32_t n_acc = nondet_u32();
    __CPROVER_assume(n_acc >= 1u && n_acc <= d);
    uint32_t acc_lead[MAX_SLOTS];
    for (uint32_t i = 0; i < n_acc; ++i) acc_lead[i] = i;
    assert(needs_compact_path(acc_lead, n_acc) == 0);

    uint32_t acc_comp[1];
    acc_comp[0] = root_idx[1];
    assert(needs_compact_path(acc_comp, 1u) == 1);

    /* 4. Async 1-CB Prefetch Coherence Check */
    int pf_valid     = nondet_int() ? 1 : 0;
    uint32_t pf_anc  = nondet_u32();
    uint32_t nxt_rt  = nondet_u32();
    uint32_t pf_ep   = nondet_u32();
    uint32_t ctx_ep  = nondet_u32();
    uint32_t stash   = nondet_u32();
    __CPROVER_assume(stash <= 4u);

    int pf_ok = prefetch_hit_admissible(pf_valid, pf_anc, nxt_rt, pf_ep, ctx_ep, stash);
    if (pf_ok) {
        assert(pf_valid == 1);
        assert(pf_anc == nxt_rt);
        assert(pf_ep == ctx_ep);
        assert(stash == 0u);
    }

    return 0;
}
