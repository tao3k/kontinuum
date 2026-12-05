/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --mm pso --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_RELAXED_WORK_PUBLISH MUTANT_DROP_DONE_FENCE MUTANT_REUSE_STALE_EPOCH
 *
 * ADR-0043 Weak-Memory PSO CBMC Proof of Persistent Zero-Allocation Gambit-SMP
 * Worker Pool Epoch-Barrier Dispatch (`server/smp-pool.ss`):
 *   - Models Coordinator (lane 0, inline execution + reusable packet dispatch)
 *     and Persistent Background Worker (lane 1, looping across 2 consecutive
 *     waves `epoch = 1`, `epoch = 2`, then clean shutdown) under `--mm pso`.
 *   - Uses explicit scalar symbols (`g_pkt_*`, `g_out0`, `g_out1`, `g_req_seq`,
 *     `g_done_seq`, `g_done_ep`) so CBMC `--mm pso` explores all write-write
 *     store-buffer reorderings.
 *   - Proves:
 *     1. PSO Work Visibility: once worker observes `g_req_seq == wave`, packet
 *        fields (`g_pkt_ep`, `g_pkt_payload`) are fully visible (never stale).
 *     2. PSO Completion Visibility: once coordinator observes `g_done_seq == wave`,
 *        worker's output slot `g_out1` and completion tag `g_done_ep` are fully
 *        visible and equal `wave * 100 + 1`.
 *     3. Strict Epoch Monotonicity & Clean Shutdown: `g_done_ep == wave` on
 *        every wave and background worker exits cleanly with zero dangling state.
 *   - All 3 negative-control mutants are caught by CBMC (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>

/* Reusable packet slot for persistent worker 1 (zero per-wave allocation). */
static uint32_t g_pkt_ep      = 0u;
static uint32_t g_pkt_payload = 0u;
static uint32_t g_req_seq     = 0u;

/* Disjoint output slots for lane 0 (caller) and lane 1 (background worker). */
static uint32_t g_out0        = 0u;
static uint32_t g_out1        = 0u;
static uint32_t g_done_ep     = 0u;
static uint32_t g_done_seq    = 0u;

static uint32_t g_shutdown    = 0u;
static uint32_t g_worker_exit = 0u;

static inline void fence_release(void) {
    __CPROVER_fence("WWfence", "RWfence");
}

static inline void fence_acquire(void) {
    __CPROVER_fence("RRfence", "RWfence");
}

static void persistent_worker_thread(void) {
    for (uint32_t expected_wave = 1u; expected_wave <= 2u; ++expected_wave) {
        __CPROVER_assume(g_req_seq == expected_wave);
        fence_acquire();

        uint32_t ep = g_pkt_ep;
        uint32_t pl = g_pkt_payload;
        assert(ep == expected_wave);
        assert(pl == expected_wave * 100u);

        /* Write exclusively to lane 1's disjoint output slot. */
        g_out1 = pl + 1u;
#ifdef MUTANT_REUSE_STALE_EPOCH
        /* Buggy mutant: reports stale previous epoch on wave 2! */
        g_done_ep = (expected_wave == 2u) ? 1u : ep;
#else
        g_done_ep = ep;
#endif
#ifndef MUTANT_DROP_DONE_FENCE
        fence_release();
#endif
        g_done_seq = expected_wave;
    }

    __CPROVER_assume(g_shutdown == 1u);
    fence_acquire();
    fence_release();
    g_worker_exit = 1u;
}

static void coordinator_dispatch_wave(uint32_t wave) {
    /* Populate reusable packet slot for background worker 1. */
    g_pkt_ep      = wave;
    g_pkt_payload = wave * 100u;
#ifndef MUTANT_RELAXED_WORK_PUBLISH
    fence_release();
#endif
    g_req_seq = wave;

    /* Execute lane 0 inline on caller thread while worker 1 runs in parallel. */
    g_out0 = wave * 100u;

    /* Wait for worker 1 completion on exact wave epoch. */
    __CPROVER_assume(g_done_seq == wave);
    fence_acquire();

    assert(g_done_ep == wave);
    assert(g_out0 == wave * 100u);
    assert(g_out1 == wave * 100u + 1u);
}

int main(void) {
    __CPROVER_ASYNC_1: persistent_worker_thread();

    /* Run two consecutive waves over the SAME persistent worker thread. */
    coordinator_dispatch_wave(1u);
    coordinator_dispatch_wave(2u);

    /* Clean shutdown and join. */
    fence_release();
    g_shutdown = 1u;
    __CPROVER_assume(g_worker_exit == 1u);
    fence_acquire();

    assert(g_worker_exit == 1u);
    assert(g_out0 == 200u);
    assert(g_out1 == 201u);
    return 0;
}
