/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --mm pso --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_RELAXED_HEAD_STORE MUTANT_OFF_BY_ONE_FULL MUTANT_SKIP_EPOCH_INC
 *
 * ADR-0038 Weak-Memory PSO CBMC Proof of the Lock-Free SPSC Command Ring
 * (`kont_ring_t` in `csrc/core/arena.c`):
 *   - Models concurrent Producer (`enqueue` + `fence_epoch`) and Consumer
 *     (`dequeue`) under Partial Store Order (`--mm pso`) with explicit per-slot
 *     scalar symbols so CBMC's PSO store-buffer reordering models every
 *     write-write reordering between payload fields and `g_head` / `g_tail`!
 *   - Proves:
 *     1. Bounded occupancy `0 <= head - tail <= capacity` across wrap-around.
 *     2. Acquire/Release payload visibility: under PSO, consumer NEVER reads
 *        torn/stale slot fields after observing incremented `head`.
 *     3. Exact FIFO order and monotonic epoch fencing.
 *   - Negative-control mutants prove CBMC ACTUALLY catches relaxed store
 *     reordering (`MUTANT_RELAXED_HEAD_STORE`), off-by-one full-ring overwrite,
 *     and non-monotonic epoch fencing (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>

#define RING_CAP  2u
#define RING_MASK (RING_CAP - 1u)

static uint64_t g_s0_op = 0u, g_s0_ep = 0u, g_s0_cid = 0u, g_s0_bid = 0u;
static uint64_t g_s1_op = 0u, g_s1_ep = 0u, g_s1_cid = 0u, g_s1_bid = 0u;

static uint64_t g_head  = 0u;
static uint64_t g_tail  = 0u;
static uint64_t g_epoch = 1u;

static inline void fence_release(void) {
    __CPROVER_fence("WWfence", "RWfence");
}

static inline void fence_acquire(void) {
    __CPROVER_fence("RRfence", "RWfence");
}

static int ring_enqueue(uint64_t opcode, uint64_t cont_id, uint64_t block_id) {
    uint64_t head = g_head;
    uint64_t tail = g_tail;
    fence_acquire();
#ifdef MUTANT_OFF_BY_ONE_FULL
    if ((head - tail) > RING_CAP) return 0;
#else
    if ((head - tail) >= RING_CAP) return 0;
#endif
    uint64_t ep = g_epoch;
    if ((head & RING_MASK) == 0u) {
        g_s0_op  = opcode;
        g_s0_ep  = ep;
        g_s0_cid = cont_id;
        g_s0_bid = block_id;
    } else {
        g_s1_op  = opcode;
        g_s1_ep  = ep;
        g_s1_cid = cont_id;
        g_s1_bid = block_id;
    }
#ifndef MUTANT_RELAXED_HEAD_STORE
    fence_release();
#endif
    g_head = head + 1u;
    return 1;
}

static uint64_t ring_fence_epoch(void) {
    uint64_t old_ep = g_epoch;
#ifdef MUTANT_SKIP_EPOCH_INC
    uint64_t next_ep = old_ep;
#else
    uint64_t next_ep = old_ep + 1u;
#endif
    fence_release();
    g_epoch = next_ep;
    return next_ep;
}

static void producer_thread(void) {
    int ok0 = ring_enqueue(1u, 10u, 100u);
    assert(ok0 == 1);
    int ok1 = ring_enqueue(1u, 20u, 200u);
    assert(ok1 == 1);
    uint64_t e2 = ring_fence_epoch();
    assert(e2 > 1u);
    int ok2 = ring_enqueue(1u, 30u, 300u);
    if (ok2) {
        assert(g_head - g_tail <= RING_CAP);
    }
}

static void consumer_thread(void) {
    uint64_t last_cid = 0u;
    uint64_t last_ep  = 1u;
    for (unsigned step = 0u; step < 3u; ++step) {
        uint64_t tail = g_tail;
        uint64_t head = g_head;
        fence_acquire();
        if (head != tail) {
            uint64_t op, ep, cid, bid;
            if ((tail & RING_MASK) == 0u) {
                op = g_s0_op; ep = g_s0_ep; cid = g_s0_cid; bid = g_s0_bid;
            } else {
                op = g_s1_op; ep = g_s1_ep; cid = g_s1_cid; bid = g_s1_bid;
            }
            /* Under PSO, payload fields MUST be fully visible once head was observed! */
            assert(op == 1u);
            assert(cid > last_cid);
            assert(bid == cid * 10u);
            assert(ep >= last_ep);
            last_cid = cid;
            last_ep  = ep;
            fence_release();
            g_tail = tail + 1u;
        }
    }
}

int main(void) {
    __CPROVER_ASYNC_1: producer_thread();
    consumer_thread();
    return 0;
}
