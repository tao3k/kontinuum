/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Weak-Memory PSO Concurrency Harness:
 *   O(1) Persistent Prefix-Segment COW Refcount & Async GPU Slot Pin Retirement
 *   (`csrc/core/arena.c` + Metal/CUDA async slot exec, ADR-0037).
 *
 * Verifies under Partial Store Order (--mm pso) weak memory interleavings:
 *   1. In-flight GPU slot retains its own `kont_pt_seg_t` refcount BEFORE command submission
 *      and releases ONLY AFTER the GPU fence completes -> zero GPU UAF / ABA slab recycle.
 *   2. Concurrent host sequence discard / tail COW isolation drops only its own refcount,
 *      never prematurely freeing shared prefix slabs while the GPU slot is in-flight.
 *   3. Exact last-owner reclamation (`prev == 1`) frees prefix slabs exactly once (zero
 *      double-free, zero memory leak).
 *
 * CBMC_FLAGS: --mm pso --bounds-check --pointer-check --signed-overflow-check --unwind 6
 * CBMC_MUTANTS: MUTANT_DROP_PIN_BEFORE_GPU_READ MUTANT_SKIP_SEG_RETAIN MUTANT_DOUBLE_FREE_SEG MUTANT_LEAK_LAST_OWNER
 */

#include <assert.h>

static void full_fence(void) {
    __CPROVER_fence("WWfence", "RRfence", "RWfence", "WRfence", "WWcumul", "RWcumul");
}

static int fetch_add_seq(int *addr, int delta) {
    int prev;
    full_fence();
    __CPROVER_atomic_begin();
    prev = *addr;
    *addr = prev + delta;
    __CPROVER_atomic_end();
    full_fence();
    return prev;
}

static int fetch_sub_seq(int *addr, int delta) {
    int prev;
    full_fence();
    __CPROVER_atomic_begin();
    prev = *addr;
    *addr = prev - delta;
    __CPROVER_atomic_end();
    full_fence();
    return prev;
}

static int g_seg_refs = 1;       /* Owned initially by host sequence */
static int g_slab_state = 1;     /* 1 = valid prefix slabs, 2 = freed/recycled */
static int g_slab_free_cnt = 0;
static int g_gpu_uaf = 0;
static int g_tail_live = 1;      /* Sequence-private tail slab */
static int g_done_gpu = 0;
static int g_done_host = 0;

static void release_prefix_seg(void) {
    int prev = fetch_sub_seq(&g_seg_refs, 1);
#ifdef MUTANT_LEAK_LAST_OWNER
    (void)prev;
    return;
#endif
    if (prev == 1) {
        __CPROVER_atomic_begin();
        g_slab_state = 2; /* Slabs recycled back to arena freelist */
        g_slab_free_cnt++;
        __CPROVER_atomic_end();
        full_fence();
#ifdef MUTANT_DOUBLE_FREE_SEG
        __CPROVER_atomic_begin();
        g_slab_free_cnt++;
        __CPROVER_atomic_end();
#endif
    }
}

int main(void) {
    /* Submit path: retain COW pin for GPU slot BEFORE launching async GPU execution */
#ifndef MUTANT_SKIP_SEG_RETAIN
    (void)fetch_add_seq(&g_seg_refs, 1);
#endif

    __CPROVER_ASYNC_1: {
        /* GPU command buffer reads prefix slabs, then completion fence releases slot pin */
#ifdef MUTANT_DROP_PIN_BEFORE_GPU_READ
        release_prefix_seg();
        if (g_slab_state != 1) g_gpu_uaf = 1;
#else
        if (g_slab_state != 1) g_gpu_uaf = 1;
        full_fence();
        release_prefix_seg();
#endif
        full_fence();
        g_done_gpu = 1;
    }

    __CPROVER_ASYNC_2: {
        /* Concurrent host cancel / sibling discard frees private tail & drops host seg ref */
        __CPROVER_atomic_begin();
        g_tail_live = 0;
        __CPROVER_atomic_end();
        release_prefix_seg();
        full_fence();
        g_done_host = 1;
    }

    __CPROVER_assume(g_done_gpu == 1 && g_done_host == 1);

    assert(g_gpu_uaf == 0);
    assert(g_seg_refs == 0);
    assert(g_slab_free_cnt == 1);
    assert(g_slab_state == 2);
    assert(g_tail_live == 0);
    return 0;
}
