/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC Formal Verification & 8-Mutant Red-Team Suite for ADR-0115:
 *   13-Lever Graded-K & Block-Sparse-DN Mega-Wave Engine x Online Fixed-Point
 *   Integer EMA Self-Calibrating Multi-Session Serving Plane.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --div-by-zero-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUT_AUDIT_LEAK_GRADED_K MUT_AUDIT_LEAK_BLK_SPARSE MUT_SKIP_COMPACT_GATE MUT_EMA_OUT_OF_BOUNDS MUT_EMA_BREAK_FIXED_POINT MUT_CEGAR_SKIP_AUDIT_LOCK MUT_CEGAR_UNDERFLOW_MIN MUT_DISPATCH_IGNORE_AUDIT
 */
#include <assert.h>
#include <stdint.h>
#include "kont_emmu_graded_sparse_serving_bridge.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. 13-Lever Plan & Total Audit-Exact Closure + Compact-Act Gate */
    uint32_t audit   = nondet_u32() & 1u;
    uint32_t compact = nondet_u32() & 1u;
    uint32_t flags   = KONT_CZW_FLAG_MERKLE | KONT_CZW_FLAG_PAR_ZEROSPILL |
                       (compact ? KONT_CZW_FLAG_COMPACT_ACT : 0u) |
                       (audit ? KONT_CZW_FLAG_AUDIT_EXACT : 0u);
    kont_gss_13lever_plan_t p13;
    int32_t ok13 = kont_gss_plan_13lever_wave(
        128u, 16u, 512u, 512u, 4u, 7u, 4u, 2u, 64u, 8192u, 2048u, 0u,
        flags, 2000u, 2u, 1u, 4096u, 6000u,
        6500u, 2u, 9000u, 2u, &p13);
    assert(ok13 == 1);

#ifdef MUT_AUDIT_LEAK_GRADED_K
    if (audit != 0u) p13.eff_graded_ceil_bps = 6500u;
#endif
#ifdef MUT_AUDIT_LEAK_BLK_SPARSE
    if (audit != 0u) p13.eff_dn_mass_bps = 9000u;
#endif
#ifdef MUT_SKIP_COMPACT_GATE
    if (compact == 0u) p13.use_graded_k = 1u;
#endif

    if (audit != 0u) {
        assert(p13.base.eff_conv_tau_bps == 0u);
        assert(p13.base.use_q2_cold == 0u);
        assert(p13.eff_graded_ceil_bps == 0u);
        assert(p13.eff_graded_floor == 0u);
        assert(p13.eff_dn_mass_bps == KONT_BLK_SPARSE_FULL_MASS_BPS);
        assert(p13.use_graded_k == 0u);
        assert(p13.use_blk_sparse_dn == 0u);
    }
    if (compact == 0u) {
        assert(p13.eff_graded_ceil_bps == 0u);
        assert(p13.eff_dn_mass_bps == KONT_BLK_SPARSE_FULL_MASS_BPS);
        assert(p13.use_graded_k == 0u);
        assert(p13.use_blk_sparse_dn == 0u);
    }

    /* 2. Deterministic Fixed-Point Integer EMA (`alpha = 1/4`) */
    uint64_t lo = 10ULL + (uint64_t)(nondet_u32() & 255u);
    uint64_t hi = lo + 100ULL + (uint64_t)(nondet_u32() & 4095u);
    uint64_t prev = (uint64_t)(nondet_u32() & 8191u);
    uint64_t obs  = (uint64_t)(nondet_u32() & 8191u);
    uint64_t next = 0ULL;
    assert(kont_gss_ema_update_us(prev, obs, lo, hi, &next) == 1);

#ifdef MUT_EMA_OUT_OF_BOUNDS
    next = hi + 1ULL;
#endif
    assert(next >= lo && next <= hi);

    uint64_t mid_val = lo + ((hi - lo) >> 1u);
    uint64_t fp = 0ULL;
    assert(kont_gss_ema_update_us(mid_val, mid_val, lo, hi, &fp) == 1);
#ifdef MUT_EMA_BREAK_FIXED_POINT
    fp = mid_val + 1ULL;
#endif
    assert(fp == mid_val);

    /* 3. Closed-Loop CEGAR Dirty-Rate Margin Auto-Tightening */
    uint32_t n_reqs = 1u + (nondet_u32() & 31u);
    uint32_t dirty  = nondet_u32() % (n_reqs + 1u);
    uint32_t cur_m  = 100u + (nondet_u32() & 1023u);
    uint32_t streak = nondet_u32() & 7u;
    kont_gss_margin_step_t ms;
    assert(kont_gss_cegar_adapt_margin(
        cur_m, 100u, 1200u, 150u, 50u, n_reqs, dirty, 500u, streak, 4u, audit, &ms) == 1);

#ifdef MUT_CEGAR_SKIP_AUDIT_LOCK
    if (audit != 0u) ms.next_margin_milli = 100u;
#endif
#ifdef MUT_CEGAR_UNDERFLOW_MIN
    if (audit == 0u) ms.next_margin_milli = 50u;
#endif

    assert(ms.next_margin_milli >= 100u && ms.next_margin_milli <= 1200u);
    if (audit != 0u) {
        assert(ms.next_margin_milli == 1200u);
        assert(ms.next_clean_streak == 0u);
    }

    /* 4. Self-Calibrating EMA UMA Dispatch */
    kont_gss_ema_state_t st = { 3500ULL, 2500ULL, 1500ULL, 1ULL };
    kont_asg_head_dispatch_plan_t dplan;
    assert(kont_gss_calibrate_and_select_dispatch(&st, 3200ULL, 3600ULL, 1500ULL, audit, &dplan) == 1);
#ifdef MUT_DISPATCH_IGNORE_AUDIT
    if (audit != 0u) dplan.dispatch_mode = KONT_ASG_MODE_ASYNC_OVERLAP;
#endif
    if (audit != 0u) {
        assert(dplan.dispatch_mode == KONT_ASG_MODE_INLINE);
    } else {
        assert(dplan.chosen_cost_us <= dplan.inline_cost_us);
        assert(dplan.chosen_cost_us <= dplan.async_cost_us);
    }
    return 0;
}
