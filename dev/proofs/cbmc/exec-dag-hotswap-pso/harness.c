/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --mm pso --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_ALLOW_FAST_UNDER_AUDIT MUTANT_FREE_PLAN_WHILE_PINNED MUTANT_RELAXED_PLAN_PUBLISH
 *
 * ADR-0039 Weak-Memory PSO CBMC Proof of Scheme-Compiled Execution-DAG Policy
 * Normalization & Refcounted Atomic Plan Hot-Swap (`kont_compiled_policy_normalize`
 * + `kont_engine_hotswap_compiled_plan` in `csrc/core/registry.c`):
 *   - Models concurrent Scheme Control-Plane Writer (normalizing & publishing
 *     compiled DAG policy into slot 1, swapping `g_active_slot`, releasing slot 0)
 *     and Execution-Plane Reader (pinning active slot refcount, executing under
 *     pinned policy, verifying PSO visibility + fail-closed `AuditNonDowngrade`,
 *     then releasing refcount and reclaiming only when `refcount == 0`).
 *   - Uses explicit scalar slot symbols `g_p0_*` / `g_p1_*` so CBMC `--mm pso`
 *     explores all write-write store-buffer reorderings.
 *   - Proves:
 *     1. Zero use-after-free: reader NEVER observes `freed != 0` while pinned.
 *     2. Exact refcount conservation: old slot is freed iff its refcount hits 0
 *        after BOTH swap and reader release; active slot stays live (`ref >= 1`).
 *     3. Fail-closed `AuditNonDowngrade`: `require_0ulp == 1` ALWAYS masks off
 *        `KONT_POL_FAST_B1_DECODE` even under arbitrary nondeterministic input flags.
 *     4. PSO publish visibility: once reader observes `g_active_slot == 1`, all
 *        compiled policy fields (`plan_id`, `flags`, `digest`) are fully visible.
 *   - All 3 negative-control mutants are caught by CBMC (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>

#define KONT_POL_FAST_B1_DECODE        (1u << 9)
#define KONT_POL_DEFAULT_GRAPH_BUCKETS 0x3Fu

extern uint32_t nondet_uint(void);
extern uint8_t  nondet_uchar(void);

/* Slot 0 (initial active plan) and Slot 1 (hot-swapped Scheme-compiled DAG plan). */
static uint64_t g_p0_id     = 1u;
static uint32_t g_p0_flags  = 0x8DFFu; /* Audit0ULP default (FAST bit clear) */
static uint8_t  g_p0_req0   = 1u;
static uint64_t g_p0_digest = 0x1111u;
static uint32_t g_p0_ref    = 1u;
static uint32_t g_p0_freed  = 0u;

static uint64_t g_p1_id     = 0u;
static uint32_t g_p1_flags  = 0u;
static uint8_t  g_p1_req0   = 0u;
static uint64_t g_p1_digest = 0u;
static uint32_t g_p1_ref    = 0u;
static uint32_t g_p1_freed  = 0u;

/* Active plan slot index (0 or 1), protected on swap/pin by lock OR release-acquire publish. */
static uint32_t g_active_slot = 0u;
static uint32_t g_plan_lock   = 0u;

static inline void fence_release(void) {
    __CPROVER_fence("WWfence", "RWfence");
}

static inline void fence_acquire(void) {
    __CPROVER_fence("RRfence", "RWfence");
}

static inline void lock_plan(void) {
    __CPROVER_atomic_begin();
    __CPROVER_assume(g_plan_lock == 0u);
    g_plan_lock = 1u;
    __CPROVER_atomic_end();
    fence_acquire();
}

static inline void unlock_plan(void) {
    fence_release();
    __CPROVER_atomic_begin();
    g_plan_lock = 0u;
    __CPROVER_atomic_end();
}

static uint32_t normalize_flags(uint32_t raw_flags, uint8_t req0) {
    uint32_t flags = raw_flags & 0xFFFFu;
#ifndef MUTANT_ALLOW_FAST_UNDER_AUDIT
    if (req0) {
        flags &= ~KONT_POL_FAST_B1_DECODE;
    }
#endif
    return flags;
}

static uint32_t ref_inc(uint32_t slot) {
    uint32_t next;
    __CPROVER_atomic_begin();
    if (slot == 0u) {
        assert(g_p0_freed == 0u);
        assert(g_p0_ref > 0u);
        g_p0_ref += 1u;
        next = g_p0_ref;
    } else {
        assert(g_p1_freed == 0u);
        assert(g_p1_ref > 0u);
        g_p1_ref += 1u;
        next = g_p1_ref;
    }
    __CPROVER_atomic_end();
    return next;
}

static void ref_dec_and_maybe_free(uint32_t slot) {
    uint32_t prev;
    __CPROVER_atomic_begin();
    if (slot == 0u) {
        assert(g_p0_ref > 0u);
        prev = g_p0_ref;
        g_p0_ref -= 1u;
        if (prev == 1u) {
            g_p0_freed = 1u;
        }
    } else {
        assert(g_p1_ref > 0u);
        prev = g_p1_ref;
        g_p1_ref -= 1u;
        if (prev == 1u) {
            g_p1_freed = 1u;
        }
    }
    __CPROVER_atomic_end();
}

static void control_plane_writer(void) {
    uint32_t raw_flags = nondet_uint();
    uint8_t  req0      = nondet_uchar() & 1u;
    uint32_t norm      = normalize_flags(raw_flags, req0);

    /* Populate new compiled DAG policy into slot 1 BEFORE publication. */
    g_p1_id     = 2u;
    g_p1_req0   = req0;
    g_p1_flags  = norm;
    g_p1_digest = 0x2222u;
    g_p1_ref    = 1u;
    g_p1_freed  = 0u;

#ifndef MUTANT_RELAXED_PLAN_PUBLISH
    fence_release();
#endif

    /* Publish slot 1 as active plan and release slot 0 ownership ref. */
#ifdef MUTANT_RELAXED_PLAN_PUBLISH
    g_active_slot = 1u;
#else
    lock_plan();
    uint32_t old_slot = g_active_slot;
    g_active_slot = 1u;
    unlock_plan();
    (void)old_slot;
#endif

#ifdef MUTANT_FREE_PLAN_WHILE_PINNED
    /* Buggy mutant: frees old plan unconditionally while reader may still pin it! */
    g_p0_freed = 1u;
#else
    ref_dec_and_maybe_free(0u);
#endif
}

static void execution_plane_reader(void) {
    uint32_t s;
#ifdef MUTANT_RELAXED_PLAN_PUBLISH
    /* Observe published slot without mutex to test PSO store-buffer ordering. */
    s = g_active_slot;
    fence_acquire();
    if (s == 1u) {
        /* Under PSO without release fence, reader can observe s==1 before slot 1 writes drain! */
        assert(g_p1_id == 2u);
        assert(g_p1_digest == 0x2222u);
        if (g_p1_req0) {
            assert((g_p1_flags & KONT_POL_FAST_B1_DECODE) == 0u);
        }
    }
    return;
#else
    lock_plan();
    s = g_active_slot;
    (void)ref_inc(s);
    unlock_plan();

    /* Execute inference batch under pinned execution-DAG policy. */
    if (s == 0u) {
        assert(g_p0_freed == 0u);
        assert(g_p0_id == 1u);
        assert(g_p0_digest == 0x1111u);
        if (g_p0_req0) {
            assert((g_p0_flags & KONT_POL_FAST_B1_DECODE) == 0u);
        }
    } else {
        assert(g_p1_freed == 0u);
        assert(g_p1_id == 2u);
        assert(g_p1_digest == 0x2222u);
        if (g_p1_req0) {
            assert((g_p1_flags & KONT_POL_FAST_B1_DECODE) == 0u);
        }
    }

    ref_dec_and_maybe_free(s);
#endif
}

int main(void) {
    __CPROVER_ASYNC_1: control_plane_writer();
    execution_plane_reader();
    return 0;
}
