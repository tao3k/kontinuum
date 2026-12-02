/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --mm pso --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 4 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_SKIP_GEN_BUMP_BEFORE_RELEASE MUTANT_NO_GEN_RECHECK_AFTER_CAS MUTANT_HOLD_MU_ACROSS_RETAIN MUTANT_DROP_DRAM_LIVE_DEC
 *
 * ADR-0044 Weak-Memory PSO CBMC Proof of Two-Tier HBM<->DRAM COW Re-Convergent
 * Restore, Generation-Checked ABA Exclusion, Lock-Order Self-Deadlock Freedom,
 * and Exact HBM+DRAM Slab Conservation (`csrc/core/arena.c` & `arena_dram.c`):
 *   - Models two concurrent POSIX threads under Weak Memory (`--mm pso`):
 *     * Thread 1: releases the last HBM reference on shared slab 0 (`gen` bump
 *       BEFORE atomic `ref: 1 -> 0` decrement so the exact `gen++` vs `CAS`
 *       interleaving window is exposed!), clears the HBM<->DRAM mirror link,
 *       then immediately reallocates slab 0 with `PAYLOAD_NEW` (ABA reuse) and
 *       releases it cleanly.
 *     * Thread 2: snapshots `(cand, expected_gen)` under `dram_pool_mu`, unlocks
 *       `dram_pool_mu` BEFORE lock-free `kont_slab_retain_if_live_gen` (fixing
 *       the latent non-recursive mutex self-deadlock uncovered during ADR-0044
 *       formal modeling!), verifies zero ABA contamination (`PAYLOAD_OLD`),
 *       falls back to DRAM copy into slab 1 when reconvergence declines, and
 *       destroys the DRAM offload handle.
 *   - All 4 negative-control mutants are caught by CBMC (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>

#define PAYLOAD_OLD 0xCAFE1111u
#define PAYLOAD_NEW 0xBEEF2222u

/* HBM slab 0 (initially live, refcount=1, gen=1, mirrored at DRAM slot 0). */
static uint32_t g_hbm0_ref       = 1u;
static uint32_t g_hbm0_gen       = 1u;
static uint32_t g_hbm0_payload   = PAYLOAD_OLD;
static int32_t  g_hbm0_dram_slot = 0;

/* HBM slab 1 (fallback free HBM slab for DRAM restore). */
static uint32_t g_hbm1_ref       = 0u;
static uint32_t g_hbm1_payload   = 0u;

/* DRAM mirror slot 0 (already copied & committed prior to race). */
static uint32_t g_dram0_ref      = 1u;
static int32_t  g_dram0_hbm_bid  = 0;
static uint32_t g_dram0_hbm_gen  = 1u;
static uint32_t g_dram0_payload  = PAYLOAD_OLD;

/* Exact live accounting counters across both tiers. */
static uint32_t g_hbm_live       = 1u;
static uint32_t g_dram_live      = 1u;

/* Non-recursive POSIX mutex model (`dram_pool_mu`) with owner self-deadlock check. */
static uint32_t g_mu_owner       = 0u;
static uint32_t g_t1_done        = 0u;

static inline void fence_seq_cst(void) {
    __CPROVER_fence("WWfence", "WRfence", "RWfence", "RRfence");
}

static inline void fence_release(void) {
    __CPROVER_fence("WWfence", "RWfence");
}

static inline void fence_acquire(void) {
    __CPROVER_fence("RRfence", "RWfence");
}

static inline void mu_lock(uint32_t tid) {
    /* Non-recursive pthread_mutex_t: re-locking by current owner is instant self-deadlock! */
    assert(g_mu_owner != tid);
    __CPROVER_atomic_begin();
    __CPROVER_assume(g_mu_owner == 0u);
    g_mu_owner = tid;
    __CPROVER_atomic_end();
    fence_acquire();
}

static inline void mu_unlock(uint32_t tid) {
    assert(g_mu_owner == tid);
    fence_release();
    __CPROVER_atomic_begin();
    g_mu_owner = 0u;
    __CPROVER_atomic_end();
}

static void clear_hbm0_dram_link(uint32_t tid) {
    if (g_hbm0_dram_slot < 0) return;
    fence_acquire();
    mu_lock(tid);
    if (g_hbm0_dram_slot == 0) {
        if (g_dram0_hbm_bid == 0) {
            g_dram0_hbm_bid = -1;
            g_dram0_hbm_gen = 0u;
        }
        fence_release();
        g_hbm0_dram_slot = -1;
    }
    mu_unlock(tid);
}

/* Exact loop-free atomic model of `kont_slab_release` (`csrc/core/arena.c:129-148`):
 * separates the pre-CAS `rc == 1` generation bump from the atomic decrement so
 * CBMC explores the exact interleaving window between `gen++` and `retain_if_live_gen`! */
static int32_t slab0_release(uint32_t tid) {
    if (g_hbm0_ref == 1u) {
#ifndef MUTANT_SKIP_GEN_BUMP_BEFORE_RELEASE
        __CPROVER_atomic_begin();
        g_hbm0_gen = g_hbm0_gen + 1u;
        __CPROVER_atomic_end();
        fence_seq_cst();
#endif
    }
    uint32_t prev = 0u;
    __CPROVER_atomic_begin();
    assert(g_hbm0_ref > 0u);
    prev = g_hbm0_ref;
    g_hbm0_ref = prev - 1u;
    if (prev == 1u) {
        assert(g_hbm_live > 0u);
        g_hbm_live = g_hbm_live - 1u;
    }
    __CPROVER_atomic_end();
    fence_seq_cst();
    if (prev == 1u) {
        clear_hbm0_dram_link(tid);
    }
    return (int32_t)(prev - 1u);
}

/* Exact loop-free atomic model of `kont_slab_retain_if_live_gen` (`csrc/core/arena.c:109-127`). */
static int32_t slab0_retain_if_live_gen(uint32_t tid, uint32_t expected_gen) {
    fence_seq_cst();
    if (g_hbm0_gen != expected_gen) return 0;
    uint32_t cas_ok = 0u;
    __CPROVER_atomic_begin();
    if (g_hbm0_ref > 0u) {
        g_hbm0_ref = g_hbm0_ref + 1u;
        cas_ok = 1u;
    }
    __CPROVER_atomic_end();
    if (!cas_ok) return 0;
    fence_seq_cst();
#ifdef MUTANT_NO_GEN_RECHECK_AFTER_CAS
    return 1;
#else
    if (g_hbm0_gen == expected_gen) {
        return 1;
    }
    (void)slab0_release(tid);
    return 0;
#endif
}

static void thread1_hbm_release_and_aba_reuse(void) {
    int32_t rem = slab0_release(1u);
    if (rem == 0) {
        /* Immediately reallocate freed slab 0 with a NEW sequence payload (ABA test). */
        uint32_t reused = 0u;
        __CPROVER_atomic_begin();
        if (g_hbm0_ref == 0u) {
            g_hbm0_ref = 1u;
            g_hbm_live = g_hbm_live + 1u;
            g_hbm0_payload = PAYLOAD_NEW;
            reused = 1u;
        }
        __CPROVER_atomic_end();
        fence_seq_cst();
        if (reused) {
            (void)slab0_release(1u);
        }
    }
    fence_release();
    g_t1_done = 1u;
}

int main(void) {
    __CPROVER_ASYNC_1: thread1_hbm_release_and_aba_reuse();

    /* Thread 2: `kont_seq_reserve_for_restore` -> snapshot under `dram_pool_mu`. */
    mu_lock(2u);
    int32_t  cand         = g_dram0_hbm_bid;
    uint32_t expected_gen = g_dram0_hbm_gen;
#ifndef MUTANT_HOLD_MU_ACROSS_RETAIN
    /* ADR-0044 fix: release `dram_pool_mu` BEFORE lock-free `retain_if_live_gen`! */
    mu_unlock(2u);
#endif

    int32_t reconv = 0;
    if (cand == 0 && slab0_retain_if_live_gen(2u, expected_gen)) {
        reconv = 1;
    }
#ifdef MUTANT_HOLD_MU_ACROSS_RETAIN
    mu_unlock(2u);
#endif

    if (reconv) {
        /* O(1) COW reconvergence MUST observe exact `PAYLOAD_OLD` (zero ABA)! */
        fence_acquire();
        assert(g_hbm0_payload == PAYLOAD_OLD);
        assert(g_hbm_live >= 1u);
        (void)slab0_release(2u);
    } else {
        /* Fallback restore from DRAM slot 0 into fresh HBM slab 1. */
        __CPROVER_atomic_begin();
        g_hbm1_ref = 1u;
        g_hbm_live = g_hbm_live + 1u;
        __CPROVER_atomic_end();
        g_hbm1_payload = g_dram0_payload;
        assert(g_hbm1_payload == PAYLOAD_OLD);
        __CPROVER_atomic_begin();
        g_hbm1_ref = 0u;
        assert(g_hbm_live > 0u);
        g_hbm_live = g_hbm_live - 1u;
        __CPROVER_atomic_end();
    }

    /* Thread 2: `kont_offload_seq_destroy` releases DRAM slot 0. */
    mu_lock(2u);
    assert(g_dram0_ref == 1u);
    g_dram0_ref = 0u;
    if (g_dram0_hbm_bid == 0 && g_hbm0_dram_slot == 0) {
        fence_release();
        g_hbm0_dram_slot = -1;
    }
    g_dram0_hbm_bid = -1;
    g_dram0_hbm_gen = 0u;
#ifndef MUTANT_DROP_DRAM_LIVE_DEC
    assert(g_dram_live > 0u);
    g_dram_live = g_dram_live - 1u;
#endif
    mu_unlock(2u);

    /* Wait for Thread 1 and assert exact two-tier conservation & link cleanliness. */
    __CPROVER_assume(g_t1_done == 1u);
    fence_acquire();
    assert(g_hbm_live == 0u);
    assert(g_dram_live == 0u);
    assert(g_hbm0_ref == 0u);
    assert(g_hbm1_ref == 0u);
    assert(g_dram0_ref == 0u);
    assert(g_dram0_hbm_bid == -1);
    assert(g_hbm0_dram_slot == -1);
    return 0;
}
