/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & Adversarial Red-Team Harness for:
 *   1. Reusable Wave-Scoped SMP Worker Pool (epoch monotonicity, exact-once
 *      atomic cursor dispatch, disjoint row output writes, zero stale replies);
 *   2. Overlapped Async Cross-Layer Cold-Ring Lookahead Staging (disjoint ring
 *      & staging buffers, ABA generation guard, 64-bit word-seal verification,
 *      strict zero I/O under non-nominal pressure or Elastic mode).
 *
 * Adversarial Mutants (must ALL fail with rc=10):
 *   MUTANT_1: Missing dispatch-epoch check accepts stale reply from prior epoch.
 *   MUTANT_2: Missing cursor bound check causes out-of-bounds/double item write.
 *   MUTANT_3: Foreground ring aliases async staging ring (concurrent race).
 *   MUTANT_4: Missing ABA generation guard commits stale pre-transition slab.
 *   MUTANT_5: Missing nominal/exact regime gate leaks lookahead I/O.
 *   MUTANT_6: Missing word-seal verification commits corrupted cold bytes.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern unsigned int nondet_uint(void);
extern int nondet_int(void);
extern bool nondet_bool(void);

#define MAX_WORKERS 4u
#define MAX_ITEMS   6u
#define MAX_SLOTS   4u

enum CoexistRegime {
    REGIME_NOMINAL = 0,
    REGIME_COEXIST_TRIM = 1,
    REGIME_PRESSURE_CONTRACT = 2,
    REGIME_CRITICAL_SURVIVAL = 3
};

struct SmpPoolModel {
    unsigned int workers;
    unsigned int spawned_helpers;
    unsigned int dispatch_epoch;
};

struct WindowSlotModel {
    bool         valid;
    unsigned int layer;
    unsigned int eid;
    unsigned int generation;
    uint32_t     seal;
    unsigned int payload_tag;
};

struct SlabModel {
    unsigned int layer;
    unsigned int eid;
    unsigned int generation;
    uint32_t     seal;
    bool         seal_valid;
    bool         hot_present;
};

struct AsyncStageReceipt {
    unsigned int layer;
    unsigned int eid;
    unsigned int snap_gen;
    uint32_t     snap_seal;
    bool         seal_ok;
    unsigned int payload_tag;
};

static bool pool_reply_valid(unsigned int cur_epoch, unsigned int rep_epoch, bool rep_err) {
#ifdef MUTANT_1
    return !rep_err;
#else
    return (rep_epoch == cur_epoch) && !rep_err;
#endif
}

static bool async_lookahead_allowed(int regime, bool exact_mode, bool force_exact,
                                    unsigned int wcap, unsigned int max_admit, bool backing_open) {
#ifdef MUTANT_5
    (void)regime;
    (void)exact_mode;
    (void)force_exact;
    return (wcap > 0u) && (max_admit > 0u) && backing_open;
#else
    return (regime == REGIME_NOMINAL) &&
           (exact_mode || force_exact) &&
           (wcap > 0u) &&
           (max_admit > 0u) &&
           backing_open;
#endif
}

static bool async_stage_can_commit(int regime, bool exact_mode, bool force_exact,
                                   const struct SlabModel *sl,
                                   const struct AsyncStageReceipt *rcpt,
                                   bool already_cached, bool victim_ok) {
    bool seal_guard =
#ifdef MUTANT_6
        true;
#else
        rcpt->seal_ok && sl->seal_valid && (sl->seal == rcpt->snap_seal);
#endif
    bool aba_guard =
#ifdef MUTANT_4
        true;
#else
        (sl->generation == rcpt->snap_gen);
#endif
    return seal_guard &&
           aba_guard &&
           (regime == REGIME_NOMINAL) &&
           (exact_mode || force_exact) &&
           !sl->hot_present &&
           !already_cached &&
           victim_ok;
}

static void verify_reusable_smp_pool(void) {
    unsigned int workers = nondet_uint();
    unsigned int n_items = nondet_uint();
    if (workers < 1u || workers > MAX_WORKERS) return;
    if (n_items < 1u || n_items > MAX_ITEMS) return;

    struct SmpPoolModel pool;
    pool.workers = workers;
    pool.spawned_helpers = (workers > 1u) ? (workers - 1u) : 0u;
    pool.dispatch_epoch = 0u;

    /* Execute 3 consecutive dispatches (e.g., attention, MoE, epilogue) with zero respawn. */
    for (unsigned int step = 0u; step < 3u; ++step) {
        unsigned int prev_epoch = pool.dispatch_epoch;
        pool.dispatch_epoch = prev_epoch + 1u;
        assert(pool.dispatch_epoch > prev_epoch);
        assert(pool.spawned_helpers == ((workers > 1u) ? (workers - 1u) : 0u));

        unsigned int active_helpers = 0u;
        if (workers > 1u && n_items > 1u) {
            unsigned int a = workers - 1u;
            unsigned int b = n_items - 1u;
            active_helpers = (a < b) ? a : b;
        }
        assert(active_helpers <= pool.spawned_helpers);
        assert(active_helpers < n_items);

        /* Simulate exact-once atomic cursor dispatch across main + helpers. */
        unsigned int write_count[MAX_ITEMS];
        for (unsigned int i = 0u; i < MAX_ITEMS; ++i) write_count[i] = 0u;

        unsigned int cursor = 0u;
        for (unsigned int claim = 0u; claim < MAX_ITEMS + 1u; ++claim) {
            unsigned int idx = cursor;
            cursor = cursor + 1u;
#ifdef MUTANT_2
            if (idx <= n_items && idx < MAX_ITEMS) {
                write_count[idx] += 1u;
            }
#else
            if (idx < n_items) {
                write_count[idx] += 1u;
            }
#endif
        }

        for (unsigned int i = 0u; i < n_items; ++i) {
            assert(write_count[i] == 1u);
        }
        for (unsigned int i = n_items; i < MAX_ITEMS; ++i) {
            assert(write_count[i] == 0u);
        }

        /* Stale reply from prior epoch must be rejected. */
        assert(!pool_reply_valid(pool.dispatch_epoch, prev_epoch, false));
        /* Current epoch healthy reply must be accepted. */
        assert(pool_reply_valid(pool.dispatch_epoch, pool.dispatch_epoch, false));
        /* Current epoch error reply must be rejected. */
        assert(!pool_reply_valid(pool.dispatch_epoch, pool.dispatch_epoch, true));
    }
}

static void verify_async_lookahead_isolation_and_aba(void) {
    int launch_regime = nondet_int();
    int join_regime = nondet_int();
    if (launch_regime < REGIME_NOMINAL || launch_regime > REGIME_CRITICAL_SURVIVAL) return;
    if (join_regime < REGIME_NOMINAL || join_regime > REGIME_CRITICAL_SURVIVAL) return;

    bool exact_mode = nondet_bool();
    bool force_exact = nondet_bool();
    bool backing_open = nondet_bool();
    unsigned int wcap = nondet_uint();
    if (wcap > MAX_SLOTS) return;

    /* Buffer domain separation between foreground cold ring and async staging ring. */
    unsigned int fg_ring_id = 1u;
#ifdef MUTANT_3
    unsigned int async_ring_id = 1u;
#else
    unsigned int async_ring_id = 2u;
#endif
    assert(fg_ring_id != async_ring_id);

    bool launched = async_lookahead_allowed(launch_regime, exact_mode, force_exact, wcap, 2u, backing_open);
    if (launch_regime != REGIME_NOMINAL) {
        assert(!launched);
    }
    if (!exact_mode && !force_exact) {
        assert(!launched);
    }
    if (!launched) return;

    /* Build slab snapshot at launch time. */
    struct SlabModel sl;
    sl.layer = 1u;
    sl.eid = 2u;
    sl.generation = 4u;
    sl.seal = 0xA5A55A5Au;
    sl.seal_valid = true;
    sl.hot_present = false;

    struct AsyncStageReceipt rcpt;
    rcpt.layer = sl.layer;
    rcpt.eid = sl.eid;
    rcpt.snap_gen = sl.generation;
    rcpt.snap_seal = sl.seal;
    rcpt.seal_ok = nondet_bool();
    rcpt.payload_tag = 77u;

    /* Adversarial concurrent transition on main thread during Layer l compute. */
    bool transitioned_midflight = nondet_bool();
    if (transitioned_midflight) {
        sl.generation += 1u;
    }

    struct WindowSlotModel slots[MAX_SLOTS];
    for (unsigned int i = 0u; i < MAX_SLOTS; ++i) {
        slots[i].valid = false;
        slots[i].layer = 0u;
        slots[i].eid = 0u;
        slots[i].generation = 0u;
        slots[i].seal = 0u;
        slots[i].payload_tag = 0u;
    }

    bool committed = async_stage_can_commit(join_regime, exact_mode, force_exact,
                                            &sl, &rcpt, false, (wcap > 0u));

    /* Adversarial invariants: */
    if (transitioned_midflight) {
        assert(!committed);
    }
    if (!rcpt.seal_ok) {
        assert(!committed);
    }
    if (join_regime != REGIME_NOMINAL) {
        assert(!committed);
    }

    if (committed) {
        assert(wcap > 0u);
        slots[0].valid = true;
        slots[0].layer = sl.layer;
        slots[0].eid = sl.eid;
        slots[0].generation = sl.generation;
        slots[0].seal = sl.seal;
        slots[0].payload_tag = rcpt.payload_tag;
        assert(slots[0].generation == rcpt.snap_gen);
        assert(slots[0].seal == rcpt.snap_seal);
    }

    unsigned int valid_cnt = 0u;
    for (unsigned int i = 0u; i < MAX_SLOTS; ++i) {
        if (slots[i].valid) valid_cnt += 1u;
    }
    assert(valid_cnt <= wcap);
}

int main(void) {
    verify_reusable_smp_pool();
    verify_async_lookahead_isolation_and_aba();
    return 0;
}
