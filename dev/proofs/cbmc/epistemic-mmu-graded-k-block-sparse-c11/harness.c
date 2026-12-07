/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking & Red-Team Mutation Harness for
 * `csrc/include/kont_emmu_graded_k_block_sparse.h` (`REQ-EMMU-78..79`).
 *
 * Baseline MUST pass with zero errors; every red-team mutant (`-DMUTANT_1` ..
 * `-DMUTANT_14`) MUST be killed (`rc = 10`).
 */

#include <assert.h>
#include <stdint.h>
#include "csrc/include/kont_emmu_graded_k_block_sparse.h"

extern uint32_t nondet_u32(void);

static uint32_t popcnt8(uint32_t m) {
    uint32_t c = 0u;
    for (uint32_t i = 0u; i < 8u; ++i) c += ((m >> i) & 1u);
    return c;
}

int main(void) {
    /* ---- REQ-EMMU-78: Continuous Convergence-Modulated Graded-K ---- */
    uint32_t top_k       = nondet_u32();
    uint32_t graded_flr  = nondet_u32();
    uint32_t warmup      = nondet_u32();
    uint32_t layer_idx   = nondet_u32();
    uint32_t rho1        = nondet_u32();
    uint32_t rho2        = nondet_u32();
    uint32_t streak      = nondet_u32();
    uint32_t max_streak  = nondet_u32();
    uint32_t conv_tau    = 2500u;
    uint32_t graded_ceil = 7500u;

    __CPROVER_assume(top_k >= 2u && top_k <= 8u);
    __CPROVER_assume(warmup >= 1u && warmup <= 2u);
    __CPROVER_assume(layer_idx <= 8u);
    __CPROVER_assume(graded_flr >= 1u && graded_flr < top_k);
    __CPROVER_assume(max_streak >= 1u && max_streak <= 3u);
    __CPROVER_assume(streak <= max_streak);
    __CPROVER_assume(rho1 <= 10000u && rho2 <= 10000u);

    assert(kont_graded_k_cfg_valid(top_k, conv_tau, graded_ceil, graded_flr, warmup) == 1);

    int bad_ceil = kont_graded_k_cfg_valid(top_k, conv_tau, 9800u, graded_flr, warmup);
#ifdef MUTANT_1
    bad_ceil = 1;
#endif
    assert(bad_ceil == 0);

    int bad_flr = kont_graded_k_cfg_valid(top_k, conv_tau, graded_ceil, top_k, warmup);
#ifdef MUTANT_2
    bad_flr = 1;
#endif
    assert(bad_flr == 0);

    uint32_t k_spine = kont_graded_k_select_budget(
        1u, 0u, layer_idx, warmup, rho1, streak, max_streak, conv_tau, graded_ceil, graded_flr, top_k);
#ifdef MUTANT_3
    k_spine = graded_flr;
#endif
    assert(k_spine == top_k);

    uint32_t k_audit = kont_graded_k_select_budget(
        0u, 1u, layer_idx, warmup, rho1, streak, max_streak, conv_tau, graded_ceil, graded_flr, top_k);
#ifdef MUTANT_4
    k_audit = 0u;
#endif
    assert(k_audit == top_k);

    uint32_t k_l0 = kont_graded_k_select_budget(
        0u, 0u, 0u, warmup, rho1, 0u, max_streak, conv_tau, graded_ceil, graded_flr, top_k);
#ifdef MUTANT_5
    k_l0 = graded_flr;
#endif
    assert(k_l0 == top_k);

    uint32_t k_hi = kont_graded_k_select_budget(
        0u, 0u, warmup, warmup, graded_ceil, 0u, max_streak, conv_tau, graded_ceil, graded_flr, top_k);
#ifdef MUTANT_6
    k_hi = top_k - 1u;
#endif
    assert(k_hi == top_k);

    uint32_t k_ref = kont_graded_k_select_budget(
        0u, 0u, warmup, warmup, conv_tau - 1u, max_streak, max_streak, conv_tau, graded_ceil, graded_flr, top_k);
#ifdef MUTANT_7
    k_ref = 0u;
#endif
    assert(k_ref == graded_flr);

    if (rho1 >= conv_tau && rho1 <= rho2 && rho2 <= graded_ceil) {
        uint32_t k1 = kont_graded_k_select_budget(
            0u, 0u, warmup, warmup, rho1, 0u, max_streak, conv_tau, graded_ceil, graded_flr, top_k);
        uint32_t k2 = kont_graded_k_select_budget(
            0u, 0u, warmup, warmup, rho2, 0u, max_streak, conv_tau, graded_ceil, graded_flr, top_k);
#ifdef MUTANT_8
        if (k2 > 0u) k2 = k1 - 1u;
#endif
        assert(k1 >= graded_flr && k1 <= k2 && k2 <= top_k);
    }

    /* ---- REQ-EMMU-79: Activation-Energy Block-Sparse Down-Projection ---- */
    uint32_t nb = 4u;
    uint32_t mass_bps = 9000u;
    uint32_t min_act = nondet_u32();
    __CPROVER_assume(min_act >= 1u && min_act <= nb);

    assert(kont_blk_sparse_dn_cfg_valid(nb, mass_bps, min_act) == 1);
    int bad_mass = kont_blk_sparse_dn_cfg_valid(nb, 3000u, min_act);
#ifdef MUTANT_9
    bad_mass = 1;
#endif
    assert(bad_mass == 0);

    uint32_t energies[4];
    uint64_t tot_e = 0ULL;
    for (uint32_t i = 0u; i < 4u; ++i) {
        energies[i] = nondet_u32();
        __CPROVER_assume(energies[i] <= 31u);
        tot_e += (uint64_t)energies[i];
    }

    uint32_t full_mask = (1u << nb) - 1u;
    uint32_t m_spine = kont_blk_sparse_select_mask(energies, nb, 1u, 0u, mass_bps, min_act);
#ifdef MUTANT_10
    m_spine = full_mask ^ 1u;
#endif
    assert(m_spine == full_mask);

    uint32_t m_audit = kont_blk_sparse_select_mask(energies, nb, 0u, 1u, mass_bps, min_act);
#ifdef MUTANT_11
    m_audit = 1u;
#endif
    assert(m_audit == full_mask);

    uint32_t m_sp = kont_blk_sparse_select_mask(energies, nb, 0u, 0u, mass_bps, min_act);
#ifdef MUTANT_12
    m_sp = 0u;
#endif
#ifdef MUTANT_13
    m_sp |= (1u << nb);
#endif
    assert((m_sp & ~full_mask) == 0u);
    assert(popcnt8(m_sp) >= min_act && popcnt8(m_sp) <= nb);

    uint64_t cov_e = 0ULL;
    for (uint32_t i = 0u; i < nb; ++i) {
        if (((m_sp >> i) & 1u) != 0u) cov_e += (uint64_t)energies[i];
    }
#ifdef MUTANT_14
    if (cov_e > 0ULL) cov_e = 0ULL;
#endif
    assert(cov_e * 10000ULL >= tot_e * (uint64_t)mass_bps);

    assert(kont_blk_sparse_telemetry_bytes(4096u) == 4096ULL * 17ULL * 4ULL);
    return 0;
}
