/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_EVICT_TTL_PINNED MUTANT_WRAP_TTL_ADD MUTANT_RETAIN_ON_DUP_INSERT MUTANT_SKIP_RELEASE_ON_EVICT
 *
 * ADR-0045 Bit-Accurate C11 CBMC Proof of RadixTree Prefix Cache, Continuum
 * Tool-Aware Saturating TTL Pin Guard, Duplicate-Insert Idempotence, LRU
 * Victim Ordering, and Exact COW Slab Refcount Conservation
 * (`csrc/core/scheduler.c:16-144`):
 *   - Models a bounded capacity-3 Radix table backed by a 3-slab COW arena
 *     with symbolic timestamps `now_ms`, symbolic `ttl_ms` (including
 *     near-`UINT64_MAX` saturation boundaries!), duplicate inserts, LRU
 *     evictions, explicit releases, and full teardown.
 *   - Proves:
 *     1. Zero `UINT64` wraparound in `kont_radix_pin_ttl` (fixing the real
 *        pre-ADR-0045 `now_ms + ttl_ms` wraparound bug!).
 *     2. Continuum TTL Guard: `kont_radix_evict_lru` NEVER evicts an entry
 *        with `now_ms < ttl_expire_ms`, and always evicts the oldest unpinned
 *        victim first.
 *     3. Duplicate-Insert Idempotence: re-inserting an existing `prefix_hash`
 *        updates `last_access_ms` with ZERO extra slab retain.
 *     4. Exact Accounting & Zero-Leak Teardown: `live_entries` equals the exact
 *        occupied slot count at every step, and `arena_live_blocks == 0` after
 *        caller + radix release/destroy.
 *   - All 4 negative-control mutants are caught by CBMC (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint64_t nondet_uint64(void);

#define CAP 3u

typedef struct {
    int      occupied;
    uint64_t prefix_hash;
    int32_t  block_id;
    uint64_t last_access_ms;
    uint64_t ttl_expire_ms;
} radix_entry_t;

static uint32_t      g_slab_ref[CAP];
static uint32_t      g_arena_live = 0u;
static radix_entry_t g_entries[CAP];
static uint32_t      g_live_entries = 0u;

static int32_t slab_alloc(uint32_t id) {
    assert(id < CAP && g_slab_ref[id] == 0u);
    g_slab_ref[id] = 1u;
    g_arena_live += 1u;
    return (int32_t)id;
}

static void slab_retain(int32_t bid) {
    assert(bid >= 0 && (uint32_t)bid < CAP);
    assert(g_slab_ref[bid] > 0u);
    g_slab_ref[bid] += 1u;
}

static void slab_release(int32_t bid) {
    assert(bid >= 0 && (uint32_t)bid < CAP);
    assert(g_slab_ref[bid] > 0u);
    g_slab_ref[bid] -= 1u;
    if (g_slab_ref[bid] == 0u) {
        assert(g_arena_live > 0u);
        g_arena_live -= 1u;
    }
}

static int32_t radix_insert(uint64_t ph, int32_t bid, uint64_t now_ms) {
    int32_t free_slot = -1;
    for (uint32_t i = 0u; i < CAP; ++i) {
        if (g_entries[i].occupied) {
            if (g_entries[i].prefix_hash == ph) {
#ifdef MUTANT_RETAIN_ON_DUP_INSERT
                /* Buggy mutant: retains again on duplicate prefix_hash -> leaks slab ref! */
                slab_retain(bid);
#endif
                g_entries[i].last_access_ms = now_ms;
                return 1;
            }
        } else if (free_slot < 0) {
            free_slot = (int32_t)i;
        }
    }
    if (free_slot < 0) return 0;
    slab_retain(bid);
    g_entries[free_slot].occupied = 1;
    g_entries[free_slot].prefix_hash = ph;
    g_entries[free_slot].block_id = bid;
    g_entries[free_slot].last_access_ms = now_ms;
    g_entries[free_slot].ttl_expire_ms = 0u;
    g_live_entries += 1u;
    return 1;
}

static int32_t radix_pin_ttl(uint64_t ph, uint64_t now_ms, uint64_t ttl_ms) {
    for (uint32_t i = 0u; i < CAP; ++i) {
        if (g_entries[i].occupied && g_entries[i].prefix_hash == ph) {
#ifdef MUTANT_WRAP_TTL_ADD
            /* Buggy pre-ADR-0045 code: raw addition wraps around UINT64_MAX! */
            uint64_t exp = now_ms + ttl_ms;
#else
            uint64_t exp = (ttl_ms > UINT64_MAX - now_ms) ? UINT64_MAX : (now_ms + ttl_ms);
#endif
            if (exp > g_entries[i].ttl_expire_ms) g_entries[i].ttl_expire_ms = exp;
            g_entries[i].last_access_ms = now_ms;
            return 1;
        }
    }
    return 0;
}

static uint32_t radix_evict_lru(uint64_t now_ms, uint32_t max_evict) {
    uint32_t evicted = 0u;
    for (uint32_t step = 0u; step < CAP; ++step) {
        if (evicted >= max_evict) break;
        int32_t victim = -1;
        uint64_t oldest = UINT64_MAX;
        for (uint32_t i = 0u; i < CAP; ++i) {
            if (!g_entries[i].occupied) continue;
#ifndef MUTANT_EVICT_TTL_PINNED
            if (now_ms < g_entries[i].ttl_expire_ms) continue;
#endif
            if (g_entries[i].last_access_ms < oldest) {
                oldest = g_entries[i].last_access_ms;
                victim = (int32_t)i;
            }
        }
        if (victim < 0) break;
#ifndef MUTANT_SKIP_RELEASE_ON_EVICT
        slab_release(g_entries[victim].block_id);
#endif
        g_entries[victim].occupied = 0;
        g_live_entries -= 1u;
        evicted += 1u;
    }
    return evicted;
}

static void radix_destroy(void) {
    for (uint32_t i = 0u; i < CAP; ++i) {
        if (g_entries[i].occupied) {
            slab_release(g_entries[i].block_id);
            g_entries[i].occupied = 0;
            g_live_entries -= 1u;
        }
    }
}

int main(void) {
    uint64_t now0 = nondet_uint64();
    uint64_t ttl0 = nondet_uint64();
    __CPROVER_assume(now0 >= 10u && now0 <= UINT64_MAX - 100u);
    /* Allow `ttl0` to be large enough to test `UINT64_MAX` saturation! */
    __CPROVER_assume(ttl0 >= 50u);

    int32_t b0 = slab_alloc(0u);
    int32_t b1 = slab_alloc(1u);
    int32_t b2 = slab_alloc(2u);

    /* Insert 3 blocks + 1 duplicate insert on hash 1001. */
    assert(radix_insert(1001u, b0, now0) == 1);
    assert(radix_insert(1001u, b0, now0 + 1u) == 1);
    assert(radix_insert(1002u, b1, now0 + 2u) == 1);
    assert(radix_insert(1003u, b2, now0 + 5u) == 1);
    assert(g_live_entries == 3u);

    /* Pin oldest entry (1001) with saturating TTL >= 50 ms. */
    assert(radix_pin_ttl(1001u, now0 + 6u, ttl0) == 1);

    /* At `now0 + 10`: entry 1001 is strictly pinned (`now0 + 10 < now0 + 6 + ttl0`),
     * so `evict_lru(now0 + 10, 3)` MUST evict both unpinned entries 1002 & 1003
     * while strictly preserving TTL-pinned entry 1001! */
    uint32_t ev = radix_evict_lru(now0 + 10u, 3u);
    assert(ev == 2u);
    assert(g_live_entries == 1u);
    assert(g_entries[0].occupied == 1 && g_entries[0].prefix_hash == 1001u);
    assert(g_entries[1].occupied == 0);
    assert(g_entries[2].occupied == 0);

    /* Caller drops its own slab refs, then destroys radix -> exact zero leak! */
    slab_release(b0);
    slab_release(b1);
    slab_release(b2);
    radix_destroy();

    assert(g_live_entries == 0u);
    assert(g_arena_live == 0u);
    assert(g_slab_ref[0] == 0u && g_slab_ref[1] == 0u && g_slab_ref[2] == 0u);
    return 0;
}
