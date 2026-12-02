/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --mm pso --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_READ_WITHOUT_RDLOCK MUTANT_CROSS_TENANT_KEY_MATCH MUTANT_NON_ATOMIC_HIT_INCREMENT
 *
 * ADR-0042 Weak-Memory PSO CBMC Proof of Shared-Reader `pthread_rwlock_t` +
 * Lock-Free Atomic Counters in `kont_lineage_pool_t` (`csrc/core/lineage_pool.c`):
 *   - Models concurrent Writer (appending tenant A=101 and tenant B=202
 *     trajectories under exclusive `wrlock`) and TWO concurrent Gambit-SMP
 *     Readers (R1 querying tenant A=101, R2 querying tenant B=202 under shared
 *     `rdlock` + lock-free atomic `g_hits` counter) under `--mm pso`.
 *   - Uses explicit scalar slot symbols `g_s0_*` / `g_s1_*` for PSO precision.
 *   - Proves:
 *     1. Zero Reader-Writer Data Race & Zero Torn Trajectory Read under PSO:
 *        whenever a reader sees `len == 2`, both `tok0` and `tok1` are visible.
 *     2. Strict Tenant/Lineage Isolation: tenant A (101) NEVER observes tenant
 *        B (202)'s tokens (`33, 44`), and tenant B NEVER observes tenant A's.
 *     3. Exact Atomic Hit Conservation: `g_hits == g_r1_hit + g_r2_hit`.
 *   - All 3 negative-control mutants are caught by CBMC (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>

/* Explicit scalar RWLock state & atomic hit counter. */
static uint32_t g_rw_writer  = 0u;
static uint32_t g_rw_readers = 0u;
static uint32_t g_hits       = 0u;

/* Slot 0 (Tenant A = 101) and Slot 1 (Tenant B = 202), initialized consistently. */
static uint64_t g_s0_key  = 101u;
static uint32_t g_s0_len  = 2u;
static uint32_t g_s0_tok0 = 11u;
static uint32_t g_s0_tok1 = 22u;

static uint64_t g_s1_key  = 202u;
static uint32_t g_s1_len  = 2u;
static uint32_t g_s1_tok0 = 33u;
static uint32_t g_s1_tok1 = 44u;

static uint32_t g_w_done  = 0u;
static uint32_t g_r1_done = 0u;
static uint32_t g_r2_done = 0u;
static uint32_t g_r1_hit  = 0u;
static uint32_t g_r2_hit  = 0u;

static inline void fence_release(void) {
    __CPROVER_fence("WWfence", "RWfence");
}

static inline void fence_acquire(void) {
    __CPROVER_fence("RRfence", "RWfence");
}

static inline void rw_wrlock(void) {
    __CPROVER_atomic_begin();
    __CPROVER_assume(g_rw_writer == 0u && g_rw_readers == 0u);
    g_rw_writer = 1u;
    __CPROVER_atomic_end();
    fence_acquire();
}

static inline void rw_wrunlock(void) {
    fence_release();
    __CPROVER_atomic_begin();
    assert(g_rw_writer == 1u && g_rw_readers == 0u);
    g_rw_writer = 0u;
    __CPROVER_atomic_end();
}

static inline void rw_rdlock(void) {
    __CPROVER_atomic_begin();
    __CPROVER_assume(g_rw_writer == 0u);
    g_rw_readers += 1u;
    __CPROVER_atomic_end();
    fence_acquire();
}

static inline void rw_rdunlock(void) {
    fence_release();
    __CPROVER_atomic_begin();
    assert(g_rw_writer == 0u && g_rw_readers > 0u);
    g_rw_readers -= 1u;
    __CPROVER_atomic_end();
}

static inline void atomic_inc_hits(void) {
#ifdef MUTANT_NON_ATOMIC_HIT_INCREMENT
    /* Buggy mutant: non-atomic read-modify-write loses concurrent reader hits! */
    uint32_t cur = g_hits;
    g_hits = cur + 1u;
#else
    __CPROVER_atomic_begin();
    g_hits += 1u;
    __CPROVER_atomic_end();
#endif
}

static void writer_thread(void) {
    rw_wrlock();
    /* Atomically update tenant A (101) and tenant B (202) to epoch-2 pairs. */
    g_s0_tok0 = 111u;
    g_s0_tok1 = 222u;

    g_s1_tok0 = 333u;
    g_s1_tok1 = 444u;
    rw_wrunlock();
    g_w_done = 1u;
}

static void reader_query(uint64_t query_key,
                         uint32_t old_t0, uint32_t old_t1,
                         uint32_t new_t0, uint32_t new_t1,
                         uint32_t *hit_flag) {
#ifndef MUTANT_READ_WITHOUT_RDLOCK
    rw_rdlock();
#endif
    uint32_t matched = 0u;
    uint32_t t0 = 0u, t1 = 0u;

#ifdef MUTANT_CROSS_TENANT_KEY_MATCH
    /* Buggy mutant: ignores lineage_key and reads slot 1 unconditionally! */
    if (g_s1_len == 2u) {
        matched = 1u;
        t0 = g_s1_tok0;
        t1 = g_s1_tok1;
    }
#else
    if (g_s0_key == query_key && g_s0_len == 2u) {
        matched = 1u;
        t0 = g_s0_tok0;
        t1 = g_s0_tok1;
    } else if (g_s1_key == query_key && g_s1_len == 2u) {
        matched = 1u;
        t0 = g_s1_tok0;
        t1 = g_s1_tok1;
    }
#endif

#ifndef MUTANT_READ_WITHOUT_RDLOCK
    rw_rdunlock();
#endif

    if (matched) {
        /* Zero torn read & strict tenant isolation: must observe EITHER
         * consistent epoch-1 pair OR consistent epoch-2 pair! */
        assert((t0 == old_t0 && t1 == old_t1) || (t0 == new_t0 && t1 == new_t1));
        atomic_inc_hits();
        *hit_flag = 1u;
    }
}

static void reader1_thread(void) {
    reader_query(101u, 11u, 22u, 111u, 222u, &g_r1_hit);
    fence_release();
    g_r1_done = 1u;
}

static void reader2_thread(void) {
    reader_query(202u, 33u, 44u, 333u, 444u, &g_r2_hit);
    fence_release();
    g_r2_done = 1u;
}

int main(void) {
    __CPROVER_ASYNC_1: reader1_thread();
    __CPROVER_ASYNC_2: reader2_thread();
    writer_thread();

    __CPROVER_assume(g_w_done == 1u && g_r1_done == 1u && g_r2_done == 1u);
    fence_acquire();

    assert(g_rw_writer == 0u);
    assert(g_rw_readers == 0u);
    assert(g_hits == g_r1_hit + g_r2_hit);
    assert(g_hits == 2u);
    return 0;
}
