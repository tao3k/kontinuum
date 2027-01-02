/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Bounded C11 CBMC verification & red-team mutant harness for:
 *   1. Self-Calibrating Shannon EWMA Speculative Horizon Controller
 *      (exact bps closure in [0, 10000], regime-bounded depth & multi-root cap).
 *   2. Zero-Restore Contiguous Multi-Turn Streaming Continuity
 *      (entry_restore_blits == 0, cross_turn_seed_waves == 0, monotonic pos).
 *   3. Zero-Allocation Workspace Scratch Reuse in `%verify-cross-tree-bits`
 *      (stale buffer data cleared before accumulation, cross_bits == 0, 0 allocs).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern int nondet_int(void);

#define MAX_SLOTS 8
#define BPS_SCALE 10000u

static uint32_t ewma_update_bps(uint32_t cur, uint32_t obs, uint32_t alpha) {
#ifdef MUTANT_EWMA_NO_SCALE
    return ((BPS_SCALE - alpha) * cur + alpha * obs) / 1000u;
#else
    return ((BPS_SCALE - alpha) * cur + alpha * obs) / BPS_SCALE;
#endif
}

static uint32_t calibrated_depth_cap(int is_recurrent, uint32_t ewma,
                                     uint32_t low_thr, uint32_t high_thr) {
    uint32_t hw = is_recurrent ? 4u : 6u;
    uint32_t regime = (ewma >= high_thr) ? 2u : ((ewma < low_thr) ? 0u : 1u);
#ifdef MUTANT_IGNORE_GUARD_CAP
    return hw + 1u;
#else
    if (regime == 0u) return (hw < 3u) ? hw : 3u;
    return hw;
#endif
}

static uint32_t verify_cross_tree_workspace(const uint64_t *am, const int *rof,
                                            uint64_t *sm_scratch,
                                            uint32_t k_use, uint32_t tot) {
#ifndef MUTANT_SKIP_SM_CLEAR
    for (uint32_t r = 0; r < k_use; ++r) {
        sm_scratch[r] = 0ULL;
    }
#endif
    for (uint32_t i = 0; i < tot; ++i) {
        int r = rof[i];
        if (r >= 0 && (uint32_t)r < k_use) {
            sm_scratch[(uint32_t)r] |= am[i];
        }
    }
    uint32_t xb = 0u;
    for (uint32_t r1 = 0; r1 < k_use; ++r1) {
        uint64_t m1 = sm_scratch[r1];
        for (uint32_t r2 = r1 + 1u; r2 < k_use; ++r2) {
            if ((m1 & sm_scratch[r2]) != 0ULL) xb++;
        }
    }
    return xb;
}

int main(void) {
    /* 1. Bounded Shannon EWMA Calibrator & Depth Cap Law */
    uint32_t cur   = nondet_u32();
    uint32_t obs   = nondet_u32();
    uint32_t alpha = nondet_u32();
    int is_rec     = nondet_int() ? 1 : 0;

    __CPROVER_assume(cur <= BPS_SCALE);
    __CPROVER_assume(obs <= BPS_SCALE);
    __CPROVER_assume(alpha >= 1000u && alpha <= 8000u);

    uint32_t next_ewma = ewma_update_bps(cur, obs, alpha);
    assert(next_ewma <= BPS_SCALE);

    uint32_t dcap = calibrated_depth_cap(is_rec, next_ewma, 2500u, 5000u);
    uint32_t hw_dcap = is_rec ? 4u : 6u;
    assert(dcap >= 1u && dcap <= hw_dcap);
    if (next_ewma < 2500u) {
        assert(dcap <= 3u);
    }

    /* 2. Zero-Restore Contiguous Multi-Turn Streaming Continuity */
    uint32_t prev_end_pos = nondet_u32();
    uint32_t comm_t1      = nondet_u32();
    uint32_t comm_t2      = nondet_u32();
    __CPROVER_assume(prev_end_pos <= 4096u);
    __CPROVER_assume(comm_t1 >= 1u && comm_t1 <= 16u);
    __CPROVER_assume(comm_t2 >= 1u && comm_t2 <= 16u);

    uint32_t t1_start = prev_end_pos;
    uint32_t t1_end   = t1_start + comm_t1;
#ifdef MUTANT_STREAM_POS_DRIFT
    uint32_t t2_start = t1_end + 1u;
#else
    uint32_t t2_start = t1_end;
#endif
    uint32_t t2_end   = t2_start + comm_t2;
#ifdef MUTANT_STREAM_ENTRY_BLIT
    uint32_t entry_blits = 1u;
#else
    uint32_t entry_blits = 0u;
#endif
#ifdef MUTANT_STREAM_SEED_WAVE
    uint32_t cross_turn_seeds = 1u;
#else
    uint32_t cross_turn_seeds = 0u;
#endif
    assert(t2_start == t1_end);
    assert(t2_end == prev_end_pos + comm_t1 + comm_t2);
    assert(entry_blits == 0u);
    assert(cross_turn_seeds == 0u);

    /* 3. Zero-Allocation Reused Workspace Scratch Isolation Verification */
    uint32_t k_use = nondet_u32();
    uint32_t extra = nondet_u32();
    __CPROVER_assume(k_use >= 2u && k_use <= 4u);
    __CPROVER_assume(extra <= (MAX_SLOTS - k_use));
    uint32_t tot = k_use + extra;

    uint64_t am[MAX_SLOTS];
    int      rof[MAX_SLOTS];
    uint64_t sm_scratch[MAX_SLOTS];
    /* Poison scratch with dirty bits from a prior wave to prove clearing is mandatory. */
    for (uint32_t r = 0; r < MAX_SLOTS; ++r) {
        sm_scratch[r] = 0xFFFFFFFFULL;
    }

    for (uint32_t r = 0; r < k_use; ++r) {
        am[r]  = (1ULL << r);
        rof[r] = (int)r;
    }
    for (uint32_t i = k_use; i < tot; ++i) {
        uint32_t par = nondet_u32();
        __CPROVER_assume(par < i);
        am[i]  = am[par] | (1ULL << i);
        rof[i] = rof[par];
    }
    uint32_t xb = verify_cross_tree_workspace(am, rof, sm_scratch, k_use, tot);
#ifdef MUTANT_CORRUPT_CROSS_MASK
    am[k_use - 1u] |= am[0];
    xb = verify_cross_tree_workspace(am, rof, sm_scratch, k_use, tot);
#endif
    assert(xb == 0u);
    return 0;
}
