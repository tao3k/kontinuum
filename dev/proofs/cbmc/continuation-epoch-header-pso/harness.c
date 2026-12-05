/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --mm pso --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_SKIP_PARKED_EPOCH_PIN MUTANT_SPLIT_DIRTY_CHECK_TOCTOU MUTANT_RELAXED_CLONE_RELEASE MUTANT_CLONE_NO_RC_INC MUTANT_NO_GEN_ABA MUTANT_RELAXED_PUBLISH
 *
 * Unified Continuation & Atomic Epoch Header Weak-Memory Harness (`--mm pso`):
 *   Verifies the exact 60-bit inline atomic continuation header
 *     `state:2 | mode:1 | dirty:1 | gen:12 | epoch:44`
 *   coupled with affine COW resource refcounts (`clone` BEFORE `promote`) and
 *   tri-domain QSBR reclamation (`cpu_safe_ep > retire_ep && gpu_fence_ep > retire_ep
 *   && min_parked_ep > retire_ep`) across 4 concurrent SMP threads under PSO:
 *     - T0 (Capturer / Publisher): initializes slab payload, demand descriptor,
 *       affine refcount `rc=1`, pins parked epoch `1`, publishes `ek` with release.
 *     - T1 (Cloner): atomically locks `PENDING -> CLONING`, checks `dirty==0`,
 *       increments `rc`, promotes `mode=MULTI_SHOT`, bumps `gen`, releases
 *       `CLONING -> PENDING`, then drops cloned ref and unpins clone's epoch.
 *     - T2 (Migrated Resumer on sibling SMP core): atomically claims resume on
 *       the 60-bit packed header (`state==PENDING && dirty==0`), asserts descriptor
 *       & slab payload are NOT corrupted/reclaimed, asserts `dirty==0` at claim,
 *       drops ref `rc--` (asserts no underflow/double-free), unpins parked epoch.
 *     - T3 (Async Fact Retractor & Tri-Domain QSBR Reclaimer): optionally marks
 *       `dirty=1` atomically on the 60-bit word; simulates CPU safepoint = 2 and
 *       GPU fence = 2; reclaims slab ONLY after parked epoch pin also clears!
 */

#include <assert.h>
#include <stdint.h>

#define STATE_PENDING 0ULL
#define STATE_RESUMED 1ULL
#define STATE_ABORTED 2ULL
#define STATE_CLONING 3ULL

#define MODE_ONE_SHOT   0ULL
#define MODE_MULTI_SHOT 1ULL

#define GEN_MASK   0xFFFULL
#define EPOCH_MASK 0x00000FFFFFFFFFFFULL

static inline uint64_t pack_cont_word(uint64_t state, uint64_t mode, uint64_t dirty,
                                      uint64_t gen, uint64_t epoch) {
    return (state & 3ULL) |
           ((mode & 1ULL) << 2ULL) |
           ((dirty & 1ULL) << 3ULL) |
           ((gen & GEN_MASK) << 4ULL) |
           ((epoch & EPOCH_MASK) << 16ULL);
}

static inline uint64_t unpack_state(uint64_t w) { return w & 3ULL; }
static inline uint64_t unpack_mode(uint64_t w)  { return (w >> 2ULL) & 1ULL; }
static inline uint64_t unpack_dirty(uint64_t w) { return (w >> 3ULL) & 1ULL; }
static inline uint64_t unpack_gen(uint64_t w)   { return (w >> 4ULL) & GEN_MASK; }
static inline uint64_t unpack_epoch(uint64_t w) { return (w >> 16ULL) & EPOCH_MASK; }

static inline void fence_release(void) {
    __CPROVER_fence("WWfence", "RWfence");
}

static inline void fence_acquire(void) {
    __CPROVER_fence("RRfence", "RWfence");
}

static inline void fence_acq_rel(void) {
    __CPROVER_fence("WWfence", "RWfence", "RRfence");
}

/* Shared scalar globals so CBMC `--mm pso` explores store-buffer reorderings. */
static uint32_t g_slab_payload   = 0u;
static uint32_t g_desc_digest    = 0u;
static uint32_t g_published      = 0u;
static uint64_t g_header         = 0ULL;
static uint32_t g_split_dirty    = 0u;  /* used only by MUTANT_SPLIT_DIRTY_CHECK_TOCTOU */
static uint32_t g_promoted_flag  = 0u;
static int32_t  g_res_rc         = 0;   /* affine COW slab refcount */
static uint32_t g_parked_pin_orig  = 0u; /* 1 while original k holds epoch 1 */
static uint32_t g_parked_pin_clone = 0u; /* 1 while cloned k holds epoch 1 */

/* CPU safepoint and GPU fence BOTH advance to 2 while k is STILL parked at epoch 1! */
static uint32_t g_cpu_safe_ep    = 0u;
static uint32_t g_gpu_fence_ep   = 0u;
static uint32_t g_retracted      = 0u;
static uint32_t g_resumed_ok     = 0u;
static uint32_t g_resumed_while_retracted = 0u;

static uint64_t atomic_cas_header_acq_rel(uint64_t exp, uint64_t des) {
    uint64_t prev;
    fence_release();
    __CPROVER_atomic_begin();
    prev = g_header;
    if (prev == exp) {
        g_header = des;
    }
    __CPROVER_atomic_end();
    fence_acquire();
    return prev;
}

static int32_t atomic_fetch_add_rc(int32_t delta) {
    int32_t prev;
    __CPROVER_atomic_begin();
    prev = g_res_rc;
    g_res_rc = prev + delta;
    __CPROVER_atomic_end();
    return prev;
}

/* T1: COW Cloner (`PENDING -> CLONING -> PENDING`, clone resource BEFORE promote). */
static void thread_cloner(void) {
    __CPROVER_assume(g_published == 1u);
    fence_acquire();

    uint64_t cur = g_header;
    if (unpack_state(cur) == STATE_PENDING && unpack_dirty(cur) == 0ULL) {
        uint64_t lock_w = pack_cont_word(STATE_CLONING, unpack_mode(cur), 0ULL,
                                         unpack_gen(cur), unpack_epoch(cur));
        if (atomic_cas_header_acq_rel(cur, lock_w) == cur) {
            /* Pin clone's parked epoch & increment resource RC BEFORE promote. */
            g_parked_pin_clone = 1u;
#ifndef MUTANT_CLONE_NO_RC_INC
            atomic_fetch_add_rc(1);
#endif
            g_promoted_flag = 1u;
#ifdef MUTANT_NO_GEN_ABA
            uint64_t next_gen = unpack_gen(cur);
#else
            uint64_t next_gen = (unpack_gen(cur) + 1ULL) & GEN_MASK;
#endif
            uint64_t unlock_w = pack_cont_word(STATE_PENDING, MODE_MULTI_SHOT, 0ULL,
                                               next_gen, unpack_epoch(cur));
#ifndef MUTANT_RELAXED_CLONE_RELEASE
            fence_release();
#endif
            g_header = unlock_w;

            /* ABA check: pre-clone PENDING word MUST differ from post-clone word
             * even if a second clone occurs when mode is already MULTI_SHOT. */
            uint64_t second_gen_check = pack_cont_word(STATE_PENDING, MODE_MULTI_SHOT, 0ULL,
                                                       unpack_gen(cur), unpack_epoch(cur));
            assert(unlock_w != second_gen_check);

            /* Clone uses slab payload, then aborts/drops its own affine ref & unpins. */
            assert(g_slab_payload == 0x5AFE1234u);
            int32_t old_rc = atomic_fetch_add_rc(-1);
            assert(old_rc >= 1);
            fence_release();
            g_parked_pin_clone = 0u;
        }
    }
}

/* T2: Migrated Resumer on another SMP core. */
static void thread_resumer(void) {
    __CPROVER_assume(g_published == 1u);
    fence_acquire();

    /* Descriptor published by T0 MUST be visible under PSO! */
    assert(g_desc_digest == 0xA1B2u);

#ifdef MUTANT_SPLIT_DIRTY_CHECK_TOCTOU
    /* Buggy split check: reads separate dirty flag BEFORE CAS on header! */
    if (g_split_dirty != 0u) return;
    uint64_t cur = g_header;
    if (unpack_state(cur) == STATE_PENDING) {
        uint64_t des = pack_cont_word(STATE_RESUMED, unpack_mode(cur), unpack_dirty(cur),
                                      unpack_gen(cur), unpack_epoch(cur));
        if (atomic_cas_header_acq_rel(cur, des) == cur) {
            if (g_split_dirty != 0u) {
                g_resumed_while_retracted = 1u;
            }
            assert(g_resumed_while_retracted == 0u);
            assert(g_slab_payload == 0x5AFE1234u);
            int32_t old_rc = atomic_fetch_add_rc(-1);
            assert(old_rc >= 1);
            fence_release();
            g_parked_pin_orig = 0u;
        }
    }
#else
    uint64_t cur = g_header;
    fence_acquire();
    if (unpack_state(cur) == STATE_PENDING && unpack_dirty(cur) == 0ULL) {
        uint64_t des = pack_cont_word(STATE_RESUMED, unpack_mode(cur), 0ULL,
                                      unpack_gen(cur), unpack_epoch(cur));
        if (atomic_cas_header_acq_rel(cur, des) == cur) {
            /* If T1 promoted `cur` to MULTI_SHOT, release->acquire MUST expose g_promoted_flag. */
            if (unpack_mode(cur) == MODE_MULTI_SHOT) {
                assert(g_promoted_flag == 1u);
            }
            /* Parked epoch pin guarantees slab at epoch 1 is NOT reclaimed yet! */
            assert(g_slab_payload == 0x5AFE1234u);
            g_resumed_ok = 1u;
            int32_t old_rc = atomic_fetch_add_rc(-1);
            assert(old_rc >= 1);
            fence_release();
            g_parked_pin_orig = 0u;
        }
    }
#endif
}

/* T3: Async Bi-Temporal Fact Retractor + Tri-Domain QSBR Reclaimer. */
static void thread_retractor_and_reclaimer(void) {
    __CPROVER_assume(g_published == 1u);
    fence_acquire();

    /* Step A: Async fact retraction marks header `dirty = 1` atomically. */
    uint64_t cur = g_header;
    if (unpack_state(cur) == STATE_PENDING) {
#ifdef MUTANT_SPLIT_DIRTY_CHECK_TOCTOU
        g_split_dirty = 1u;
        g_retracted = 1u;
#else
        uint64_t dirty_w = pack_cont_word(STATE_PENDING, unpack_mode(cur), 1ULL,
                                          (unpack_gen(cur) + 1ULL) & GEN_MASK,
                                          unpack_epoch(cur));
        if (atomic_cas_header_acq_rel(cur, dirty_w) == cur) {
            g_retracted = 1u;
            /* Abort invalidated continuation to release its affine ref & QSBR pin. */
            uint64_t ab_w = pack_cont_word(STATE_ABORTED, unpack_mode(dirty_w), 1ULL,
                                           unpack_gen(dirty_w), unpack_epoch(dirty_w));
            if (atomic_cas_header_acq_rel(dirty_w, ab_w) == dirty_w) {
                int32_t old_rc = atomic_fetch_add_rc(-1);
                assert(old_rc >= 1);
                fence_release();
                g_parked_pin_orig = 0u;
            }
        }
#endif
    }

    /* Step B: Wait for CPU safepoint > 1 AND GPU fence > 1. */
    __CPROVER_assume(g_cpu_safe_ep > 1u);
    __CPROVER_assume(g_gpu_fence_ep > 1u);

    /* Step C: Tri-domain QSBR MUST ALSO wait for ALL live parked continuation pins! */
#ifndef MUTANT_SKIP_PARKED_EPOCH_PIN
    __CPROVER_assume(g_parked_pin_orig == 0u);
    __CPROVER_assume(g_parked_pin_clone == 0u);
#endif
    fence_acquire();

    /* Reclaim & overwrite slab retired at epoch 1! */
    g_slab_payload = 0xDEADBEEFu;
}

int main(void) {
    /* 60-bit packed word boundary self-check (matches Gambit tagged non-negative fixnum). */
    uint64_t w_hi = pack_cont_word(STATE_CLONING, MODE_MULTI_SHOT, 1ULL, 4095ULL, EPOCH_MASK);
    assert(w_hi == 0x0FFFFFFFFFFFFFFFULL);
    assert(unpack_state(w_hi) == STATE_CLONING);
    assert(unpack_mode(w_hi) == MODE_MULTI_SHOT);
    assert(unpack_dirty(w_hi) == 1ULL);
    assert(unpack_gen(w_hi) == 4095ULL);
    assert(unpack_epoch(w_hi) == EPOCH_MASK);

    __CPROVER_ASYNC_1: thread_cloner();
    __CPROVER_ASYNC_2: thread_resumer();
    __CPROVER_ASYNC_3: thread_retractor_and_reclaimer();

    /* T0: Populate slab & continuation descriptor, pin epoch 1, publish with release. */
    g_slab_payload    = 0x5AFE1234u;
    g_desc_digest     = 0xA1B2u;
    g_res_rc          = 1;
    g_parked_pin_orig = 1u;
    g_header          = pack_cont_word(STATE_PENDING, MODE_ONE_SHOT, 0ULL, 0ULL, 1ULL);
#ifndef MUTANT_RELAXED_PUBLISH
    fence_release();
#endif
    g_published = 1u;

    /* T0 returns to scheduler loop and crosses CPU safepoint at epoch 2,
     * and GPU completes wave fence at epoch 2 — WHILE `k` IS STILL PARKED AT EPOCH 1! */
    fence_release();
    g_cpu_safe_ep  = 2u;
    g_gpu_fence_ep = 2u;

    return 0;
}
