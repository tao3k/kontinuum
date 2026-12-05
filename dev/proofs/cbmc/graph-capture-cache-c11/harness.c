/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Shape-Bucketed Piecewise Graph Capture & Replay Cache (`graph_capture_cache.c`, ADR-0037).
 *
 * CBMC_FLAGS: -DKONT_GRAPH_CACHE_CAP=4 --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --div-by-zero-check --unwind 10 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_ALIAS_AUDIT_FAST MUTANT_SKIP_LRU_DESTROY MUTANT_STALE_PLAN_HIT
 */

#include <assert.h>
#include <stdint.h>

#include "kont_graph_capture.h"
#include "graph_capture_cache.c"

extern uint32_t nondet_uint32(void);
extern uint64_t nondet_uint64(void);

static uint8_t  g_pool_used[10] = {0};
static uint32_t g_pool_live = 0u;
static uint32_t g_double_free = 0u;

static void *cbmc_alloc_handle(uint32_t id) {
    assert(id < 10u);
    assert(g_pool_used[id] == 0u);
    g_pool_used[id] = 1u;
    g_pool_live++;
    return (void *)&g_pool_used[id];
}

static void cbmc_destroy_handle(void *h) {
    if (!h) return;
#ifdef MUTANT_SKIP_LRU_DESTROY
    return;
#endif
    uint8_t *p = (uint8_t *)h;
    if (*p == 0u) {
        g_double_free = 1u;
    } else {
        *p = 0u;
        assert(g_pool_live > 0u);
        g_pool_live--;
    }
}

int main(void) {
    /* 1. Symbolic proof of canonical bucket monotonicity & eager bypass for ALL uint32_t B. */
    uint32_t B = nondet_uint32();
    uint32_t bk = kont_graph_capture_bucket(B);
    if (B == 0u || B > KONT_GRAPH_CAPTURE_MAX_B) {
        assert(bk == 0u);
    } else {
        assert(bk >= B && bk <= KONT_GRAPH_CAPTURE_MAX_B);
        assert((bk & (bk - 1u)) == 0u);              /* exact power of two */
        assert(kont_graph_capture_bucket(bk) == bk); /* idempotent */
    }

    /* 2. Symbolic proof of 7-tuple Audit0ULP vs FastCommodity non-aliasing & exact conservation. */
    g_pool_live = 0u;
    g_double_free = 0u;

    kont_graph_cache_t cache;
    kont_graph_cache_init(&cache, cbmc_destroy_handle);

    uint64_t plan1   = nondet_uint64();
    uint64_t plan2   = nondet_uint64();
    uint64_t digest1 = nondet_uint64();
    __CPROVER_assume(plan1 != plan2);

    uint32_t b_sym = nondet_uint32();
    __CPROVER_assume(b_sym >= 1u && b_sym <= KONT_GRAPH_CAPTURE_MAX_B);
    uint32_t bkt = kont_graph_capture_bucket(b_sym);

    kont_graph_capture_key_t k_fast  = { plan1, digest1, bkt, 1u, 0u, 1u, 0u };
    kont_graph_capture_key_t k_audit = { plan1, digest1, bkt, 1u, 1u, 1u, 0u };

    void *h0 = cbmc_alloc_handle(0u);
    assert(kont_graph_cache_insert(&cache, &k_fast, h0) == 1);

#ifdef MUTANT_ALIAS_AUDIT_FAST
    void *hit_audit = kont_graph_cache_lookup(&cache, &k_fast);
#else
    void *hit_audit = kont_graph_cache_lookup(&cache, &k_audit);
#endif
    /* Audit0ULP MUST NEVER alias FastCommodity! */
    assert(hit_audit == NULL);

    void *h1 = cbmc_alloc_handle(1u);
    assert(kont_graph_cache_insert(&cache, &k_audit, h1) == 1);
    assert(kont_graph_cache_lookup(&cache, &k_audit) == h1);
    assert(kont_graph_cache_lookup(&cache, &k_fast) == h0);
    assert(cache.live_count == g_pool_live);

    /* 3. Fill beyond KONT_GRAPH_CACHE_CAP (16) -> verify bounded LRU eviction with zero leaks. */
    for (uint32_t i = 0u; i < KONT_GRAPH_CACHE_CAP + 2u; ++i) {
        kont_graph_capture_key_t ki = { plan1, digest1, bkt, i + 2u, 1u, 1u, 0u };
        void *hi = cbmc_alloc_handle(2u + i);
        assert(kont_graph_cache_insert(&cache, &ki, hi) == 1);
        assert(cache.live_count <= KONT_GRAPH_CACHE_CAP);
        assert(cache.live_count == g_pool_live);
        assert(g_double_free == 0u);
    }

    /* 4. Plan hot-swap invalidation MUST purge stale plan1 entries fail-closed. */
    kont_graph_capture_key_t k_new = { plan2, digest1, bkt, 1u, 1u, 1u, 0u };
    void *hn = cbmc_alloc_handle(8u);
    assert(kont_graph_cache_insert(&cache, &k_new, hn) == 1);
#ifndef MUTANT_STALE_PLAN_HIT
    (void)kont_graph_cache_invalidate_stale(&cache, plan2, digest1);
#endif
    assert(kont_graph_cache_lookup(&cache, &k_audit) == NULL);
    assert(kont_graph_cache_lookup(&cache, &k_new) == hn);
    assert(cache.live_count == 1u);
    assert(g_pool_live == 1u);

    /* 5. Clear drains to exact zero live handles with zero double-free. */
    kont_graph_cache_clear(&cache);
    assert(cache.live_count == 0u);
    assert(g_pool_live == 0u);
    assert(g_double_free == 0u);
    return 0;
}
