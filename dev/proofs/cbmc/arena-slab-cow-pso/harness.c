/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --mm pso --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_SKIP_GEN_BUMP_ON_FREE MUTANT_DROP_LAST_REF_LEAK_LIVE_COUNT MUTANT_WRITE_SHARED_SLAB_WITHOUT_COW
 *
 * ADR-0040 Weak-Memory PSO CBMC Proof of Off-Heap Atomic COW Slab Arena
 * (`kont_slab_alloc`, `kont_slab_retain_if_live_gen`, `kont_slab_release`,
 * and COW write isolation in `csrc/core/arena.c:75-148`):
 *   - Uses explicit scalar slot symbols `g_b0_*` and `g_b1_*` so CBMC `--mm pso`
 *     explores all write-write store-buffer reorderings.
 *   - Models two concurrent threads:
 *       T0 (Owner / Reallocator): holds slab 0 (`ref=1, gen=1, tag=0xAA`),
 *         releases slab 0 (bumping `gen` BEFORE `ref -> 0`), then reallocates
 *         slab 0 for a new sequence (`gen=3, tag=0xBB`), and performs a COW
 *         write when sharing a forked slab.
 *       T1 (Concurrent Cache Retainer): holds a stale `(block=0, expected_gen=1)`
 *         handle and calls `slab_retain_if_live_gen(0, 1)`. If it succeeds, it
 *         MUST observe ONLY the original payload `0xAA` (never `0xBB`!), then
 *         releases slab 0 cleanly.
 *   - Proves:
 *     1. ABA Generation Safety: `slab_retain_if_live_gen` NEVER binds to a
 *        reallocated slab carrying new payload `0xBB`.
 *     2. Exact Live-Block Conservation: after both threads complete,
 *        `g_live_blocks == (g_b0_ref > 0) + (g_b1_ref > 0)`.
 *     3. COW Snapshot Isolation: writing to a forked shared slab (`ref > 1`)
 *        materializes a private copy in `b1` without mutating `b0`'s data.
 *   - All 3 negative-control mutants are caught by CBMC (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);

/* Explicit scalar slab metadata & payload slots for CBMC --mm pso precision. */
static uint32_t g_b0_ref  = 1u;
static uint64_t g_b0_gen  = 1u;
static uint32_t g_b0_tag  = 0xAAu;

static uint32_t g_b1_ref  = 0u;
static uint64_t g_b1_gen  = 1u;
static uint32_t g_b1_tag  = 0u;

static uint32_t g_live_blocks = 1u;

static uint32_t g_t0_done = 0u;
static uint32_t g_t1_done = 0u;
static uint32_t g_t1_retained = 0u;
static uint32_t g_t1_observed_tag = 0u;

static inline void fence_seq_cst(void) {
    __CPROVER_fence("WWfence", "RRfence", "RWfence", "WRfence");
}

static void slab0_release(void) {
    uint32_t prev = 0u;
    __CPROVER_atomic_begin();
    assert(g_b0_ref > 0u);
    prev = g_b0_ref;
    if (prev == 1u) {
#ifndef MUTANT_SKIP_GEN_BUMP_ON_FREE
        /* Bump monotone generation BEFORE refcount hits 0 (`arena.c:135`). */
        g_b0_gen += 1u;
#endif
    }
    g_b0_ref = prev - 1u;
    if (prev == 1u) {
#ifndef MUTANT_DROP_LAST_REF_LEAK_LIVE_COUNT
        assert(g_live_blocks > 0u);
        g_live_blocks -= 1u;
#endif
    }
    __CPROVER_atomic_end();
    fence_seq_cst();
}

static int slab0_alloc_with_tag(uint32_t new_tag) {
    int ok = 0;
    __CPROVER_atomic_begin();
    if (g_b0_ref == 0u) {
        g_b0_ref = 1u;
#ifndef MUTANT_SKIP_GEN_BUMP_ON_FREE
        g_b0_gen += 1u;
#endif
        g_b0_tag = new_tag;
        g_live_blocks += 1u;
        ok = 1;
    }
    __CPROVER_atomic_end();
    fence_seq_cst();
    return ok;
}

static int slab0_retain_if_live_gen(uint64_t expected_gen) {
    fence_seq_cst();
    if (g_b0_gen != expected_gen) {
        return 0;
    }
    int cas_ok = 0;
    __CPROVER_atomic_begin();
    if (g_b0_ref > 0u) {
        g_b0_ref += 1u;
        cas_ok = 1;
    }
    __CPROVER_atomic_end();
    if (!cas_ok) {
        return 0;
    }
    fence_seq_cst();
    if (g_b0_gen == expected_gen) {
        return 1;
    }
    slab0_release();
    return 0;
}

/* COW write helper: when `b0` is shared (`ref > 1`), allocate private `b1`
 * so the original snapshot (`b0`) remains immutable (`0xAA` or `0xBB`). */
static void cow_write_forked_slab(uint32_t parent_tag, uint32_t child_new_tag) {
    /* Fork: child retains b0 (`ref: 1 -> 2`). */
    __CPROVER_atomic_begin();
    assert(g_b0_ref >= 1u);
    g_b0_ref += 1u;
    __CPROVER_atomic_end();

#ifdef MUTANT_WRITE_SHARED_SLAB_WITHOUT_COW
    /* Buggy mutant: overwrites shared slab b0 directly while ref > 1! */
    g_b0_tag = child_new_tag;
#else
    /* Correct COW: allocate private slab b1, copy & mutate b1, release b0 ref. */
    __CPROVER_atomic_begin();
    assert(g_b1_ref == 0u);
    g_b1_ref = 1u;
    g_b1_gen += 1u;
    g_b1_tag = child_new_tag;
    g_live_blocks += 1u;
    __CPROVER_atomic_end();
    slab0_release();
#endif

    /* Parent's snapshot in b0 MUST remain untouched (`parent_tag`). */
    assert(g_b0_tag == parent_tag);

    /* Cleanly release private b1 if allocated. */
    __CPROVER_atomic_begin();
    if (g_b1_ref > 0u) {
        g_b1_gen += 1u;
        g_b1_ref -= 1u;
        if (g_b1_ref == 0u) {
            assert(g_live_blocks > 0u);
            g_live_blocks -= 1u;
        }
    }
    __CPROVER_atomic_end();
}

static void owner_thread(void) {
    /* Release original slab 0 (tag=0xAA, gen=1) and attempt reuse with tag=0xBB. */
    slab0_release();
    int reused = slab0_alloc_with_tag(0xBBu);
    if (reused) {
        cow_write_forked_slab(0xBBu, 0xCCu);
        slab0_release();
    }
    fence_seq_cst();
    g_t0_done = 1u;
}

static void retainer_thread(void) {
    /* Concurrent prefix-cache lookup holding stale expected_gen = 1. */
    if (slab0_retain_if_live_gen(1u)) {
        g_t1_retained = 1u;
        uint32_t observed = g_b0_tag;
        g_t1_observed_tag = observed;
        /* ABA safety: if retained under gen=1, payload MUST be 0xAA (never 0xBB)! */
        assert(observed == 0xAAu);
        assert(g_b0_ref >= 1u);
        slab0_release();
    }
    fence_seq_cst();
    g_t1_done = 1u;
}

int main(void) {
    __CPROVER_ASYNC_1: retainer_thread();
    owner_thread();

    __CPROVER_assume(g_t0_done == 1u && g_t1_done == 1u);
    fence_seq_cst();

    /* Exact conservation: live_blocks equals exact count of slabs with ref > 0. */
    uint32_t expected_live = (g_b0_ref > 0u ? 1u : 0u) + (g_b1_ref > 0u ? 1u : 0u);
    assert(g_live_blocks == expected_live);
    assert(g_b0_ref == 0u);
    assert(g_b1_ref == 0u);
    assert(g_live_blocks == 0u);
    if (g_t1_retained) {
        assert(g_t1_observed_tag == 0xAAu);
    }
    return 0;
}
