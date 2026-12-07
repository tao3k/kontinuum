/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded Model Checking Harness (`cbmc --z3`) for Grand 8D × Pure Native EMMU
 * Cache Production Contracts (`REQ-IDWR-77+`, continuing beyond 215/215 mutants
 * in `harness-phase1..5.c` while keeping every harness strictly < 800L!).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_idwr_wavefront_contracts.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 77. REQ-IDWR-77: 7D Epistemic Predictive Pager × Full-Stack 8D 4-Worker Stress (`218/218` Mutants!) */
    {
        uint32_t p_nc = nondet_u32(), p_pd = nondet_u32(), p_pc = nondet_u32(), p_pe = nondet_u32();
        uint32_t p_mc = nondet_u32(), p_ev = nondet_u32(), p_an = nondet_u32(), p_pg = nondet_u32();
        uint32_t p_cw = nondet_u32(), p_em = nondet_u32(), p_bp = nondet_u32(), p_s3 = nondet_u32();
        uint32_t p_wc = nondet_u32(), p_tr = nondet_u32(), p_dm = nondet_u32(), p_rl = nondet_u32();
        uint32_t p_ar = nondet_u32(), p_pp = nondet_u32(), p_pm = nondet_u32(), p_hr = nondet_u32();
        uint32_t p_nf = nondet_u32();
        if (kont_idwr_predictive_pager_concurrent_8d_admitted(p_nc, p_pd, p_pc, p_pe, p_mc, p_ev, p_an, p_pg,
                                                              p_cw, p_em, p_bp, p_s3, p_wc, p_tr, p_dm, p_rl,
                                                              p_ar, p_pp, p_pm, p_hr, p_nf)) {
            assert(p_nc == 1u && p_pd == 1u && p_pc >= 2u && p_pe >= 10u &&
                   p_mc >= 50u && p_ev >= 1u && p_an == 0u && p_pg == 16384u);
            assert(p_cw >= 4u && p_em == 1u && p_bp == 0u && p_s3 == 1u && p_wc == 0u && p_tr >= 1u);
            assert(p_dm >= 2u && p_rl == 0u && p_ar == 0u && p_pp >= 1u && p_pp <= 512u &&
                   p_pm >= 1u && p_pm <= 512u && p_hr >= 4096u && p_nf == 0u);
        }
        assert(kont_idwr_predictive_pager_concurrent_8d_admitted(1u, 1u, 2u, 60u, 90u, 100u, 0u, 16384u, 4u, 1u, 0u, 1u, 0u, 1u, 2u, 0u, 0u, 280u, 353u, 32768u, 0u) == 1);
        assert(kont_idwr_predictive_pager_concurrent_8d_admitted(0u, 0u, 0u, 0u, 0u, 0u, 4096u, 4096u, 4u, 1u, 0u, 1u, 0u, 1u, 2u, 0u, 0u, 280u, 353u, 32768u, 0u) == 0);
        assert(kont_idwr_predictive_pager_concurrent_8d_admitted(1u, 1u, 2u, 60u, 90u, 100u, 0u, 16384u, 1u, 0u, 500u, 0u, 4u, 0u, 2u, 0u, 0u, 280u, 353u, 32768u, 0u) == 0);
        assert(kont_idwr_predictive_pager_concurrent_8d_admitted(1u, 1u, 2u, 60u, 90u, 100u, 0u, 16384u, 4u, 1u, 0u, 1u, 0u, 1u, 1u, 2u, 2500u, 2048u, 2048u, 512u, 1u) == 0);
    }
    return 0;
}
