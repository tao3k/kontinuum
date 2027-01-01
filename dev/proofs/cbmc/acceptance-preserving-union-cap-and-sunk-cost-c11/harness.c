/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Verification Harness for Acceptance-Preserving Speculative
 * Union Cap, Resident Speculative Row Mass Floor, Transient-Morph-Invariant
 * Tau Residency & Sunk-Cost Post-Diffusion B=2 Dominance (`ACP-1..ACP-4`).
 *
 * Includes 8 adversarial mutants (`-DMUTANT=1..8`) proving 100% assertion sensitivity.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint64_t nondet_u64(void);
extern uint32_t nondet_u32(void);
extern uint8_t  nondet_u8(void);
extern bool     nondet_bool(void);

#ifndef MUTANT
#define MUTANT 0
#endif

static uint64_t u64_min(uint64_t a, uint64_t b) { return a < b ? a : b; }
static uint64_t u64_max(uint64_t a, uint64_t b) { return a > b ? a : b; }

static uint64_t acp_spec_union_cap_pct(
    uint64_t B, uint64_t cert_rank, bool live_h_valid, uint64_t live_h_mbits, uint64_t base_pct) {
#if MUTANT == 1
    /* Mutant 1: fail to leave ZeroUlpExact unbounded */
    if (base_pct == 0u || B <= 1u || B > 16u) return 0u;
#else
    if (cert_rank >= 2u || base_pct == 0u || B <= 1u || B > 16u) return 0u;
#endif
    uint64_t tier = (live_h_valid && live_h_mbits <= 1500u) ? 0u
                  : (live_h_valid && live_h_mbits <= 2500u) ? 1u : 2u;
    uint64_t b_floor = 0u;
    if (B == 2u) {
        b_floor = 150u;
    } else if (B <= 4u) {
        b_floor = 225u;
    } else if (B <= 8u) {
        b_floor = 275u + 25u * tier;
    } else {
#if MUTANT == 2
        /* Mutant 2: reintroduce legacy B=16 150% starvation cliff */
        b_floor = 150u;
#else
        b_floor = 350u + 25u * tier;
#endif
    }
    uint64_t rank_boost = (cert_rank == 1u) ? 25u : 0u;
    uint64_t val = u64_max(base_pct, b_floor + rank_boost);
#if MUTANT == 3
    /* Mutant 3: drop upper 450% ceiling */
    return val;
#else
    return u64_min(450u, val);
#endif
}

static uint64_t acp_resident_spec_floor_q16(
    bool resident_full_cov, uint64_t cert_rank, uint64_t batch, uint64_t base_floor_q16) {
#if MUTANT == 4
    /* Mutant 4: weaken ZeroUlpExact below 65536 */
    if (base_floor_q16 >= 65536u) return 65536u;
#else
    if (cert_rank >= 2u || base_floor_q16 >= 65536u) return 65536u;
#endif
#if MUTANT == 5
    /* Mutant 5: elevate partial-surge Over-RAM (causes 35B misses!) */
    if (batch < 2u) return base_floor_q16;
#else
    if (!resident_full_cov || batch < 2u) return base_floor_q16;
#endif
    return u64_min(65536u, u64_max(base_floor_q16, 52431u));
}

static bool acp_resident_tau_regime_stable(
    bool inram_strided, bool full_pyramid_live, bool coal_ready,
    uint64_t caller_floor_rank, uint64_t pressure_level, uint64_t swapout_pps) {
    if (inram_strided) return true;
#if MUTANT == 6
    /* Mutant 6: ignore permanent caller_floor_rank >= 2 */
    return full_pyramid_live && coal_ready && (pressure_level == 0u) && (swapout_pps == 0u);
#elif MUTANT == 7
    /* Mutant 7: ignore OS swapout pressure */
    return full_pyramid_live && coal_ready && (caller_floor_rank < 2u) && (pressure_level == 0u);
#else
    return full_pyramid_live && coal_ready &&
           (caller_floor_rank < 2u) && (pressure_level == 0u) && (swapout_pps == 0u);
#endif
}

static bool acp_sunk_cost_b2_admissible(
    bool resident_zero_miss, bool sunk_cost_post_diff,
    uint32_t added, uint32_t p1_milli, uint32_t tau2_milli, uint32_t c_obs_milli) {
    uint32_t p1 = p1_milli < 1000u ? p1_milli : 1000u;
    uint32_t t2 = tau2_milli > 1000u ? tau2_milli : 1000u;
    if (!resident_zero_miss || !sunk_cost_post_diff || added < 2u) return false;
#if MUTANT == 8
    /* Mutant 8: drop 30% minimum probability safety floor */
    return (1000u + p1) * (1000u + c_obs_milli) >= 1020u * (t2 + c_obs_milli);
#else
    if (p1 < 300u) return false;
    return (1000u + p1) * (1000u + c_obs_milli) >= 1020u * (t2 + c_obs_milli);
#endif
}

int main(void) {
    /* 1. ACP-1 properties */
    uint64_t B1 = nondet_u64();
    uint64_t B2 = nondet_u64();
    uint64_t rk = nondet_u64();
    bool     lhv = nondet_bool();
    uint64_t h1 = nondet_u64();
    uint64_t h2 = nondet_u64();
    uint64_t bp = nondet_u64();
    __CPROVER_assume(B1 >= 2u && B1 <= 16u && B2 >= B1 && B2 <= 16u);
    __CPROVER_assume(rk <= 3u && h1 <= 8000u && h2 >= h1 && h2 <= 8000u && bp >= 1u && bp <= 600u);

    uint64_t u_ex = acp_spec_union_cap_pct(B1, 2u, lhv, h1, bp);
    assert(u_ex == 0u);
    uint64_t u1 = acp_spec_union_cap_pct(B1, rk, lhv, h1, bp);
    uint64_t u2 = acp_spec_union_cap_pct(B2, rk, lhv, h1, bp);
    assert(u1 <= 450u && u2 <= 450u);
    if (rk < 2u) {
        assert(u1 <= u2);
        assert(acp_spec_union_cap_pct(B1, rk, true, h1, bp) <=
               acp_spec_union_cap_pct(B1, rk, true, h2, bp));
        assert(acp_spec_union_cap_pct(B1, rk, true, h1, bp) <=
               acp_spec_union_cap_pct(B1, rk, false, 0u, bp));
        assert(acp_spec_union_cap_pct(B1, 0u, lhv, h1, bp) <=
               acp_spec_union_cap_pct(B1, 1u, lhv, h1, bp));
        assert(acp_spec_union_cap_pct(16u, 0u, lhv, h1, bp) >= 350u);
    }

    /* 2. ACP-2 properties */
    uint64_t bf = nondet_u64();
    bool     res = nondet_bool();
    __CPROVER_assume(bf <= 65536u);
    assert(acp_resident_spec_floor_q16(res, 2u, B1, bf) == 65536u);
    if (rk < 2u && bf < 65536u) {
        assert(acp_resident_spec_floor_q16(false, rk, B1, bf) == bf);
    }
    uint64_t rf = acp_resident_spec_floor_q16(true, rk, B1, bf);
    assert(rf >= 52431u && rf <= 65536u && rf >= bf);

    /* 3. ACP-3 properties */
    bool     fp  = nondet_bool();
    bool     cr  = nondet_bool();
    uint64_t cfr = nondet_u64();
    uint64_t prs = nondet_u64();
    uint64_t swp = nondet_u64();
    __CPROVER_assume(cfr <= 3u && prs <= 3u && swp <= 10u);
    assert(acp_resident_tau_regime_stable(true, fp, cr, cfr, prs, swp) == true);
    if (cfr >= 2u) {
        assert(acp_resident_tau_regime_stable(false, fp, cr, cfr, prs, swp) == false);
    }
    if (prs > 0u || swp > 0u) {
        assert(acp_resident_tau_regime_stable(false, fp, cr, cfr, prs, swp) == false);
    }
    assert(acp_resident_tau_regime_stable(false, false, cr, cfr, prs, swp) == false);

    /* 4. ACP-4 properties (universal Nat proof in Lean 4; multi-point symbolic cobs keeps C11 BV linear) */
    bool     rzm  = nondet_bool();
    bool     sc   = nondet_bool();
    uint32_t add  = nondet_u32();
    uint32_t p1   = nondet_u32();
    uint32_t t2   = nondet_u32();
    uint32_t cidx = nondet_u32();
    __CPROVER_assume(add <= 16u && p1 <= 1200u && t2 <= 6000u && cidx <= 6u);
    static const uint32_t cobs_pts[7] = {0u, 100u, 220u, 350u, 500u, 1000u, 2000u};
    uint32_t cobs = cobs_pts[cidx];
    bool b2ok = acp_sunk_cost_b2_admissible(rzm, sc, add, p1, t2, cobs);
    if (b2ok) {
        uint32_t cp1 = p1 < 1000u ? p1 : 1000u;
        uint32_t ct2 = t2 > 1000u ? t2 : 1000u;
        assert(rzm && sc && add >= 2u && cp1 >= 300u);
        assert((1000u + cp1) * (1000u + cobs) >= 1020u * (ct2 + cobs));
    }
    if (p1 < 300u) {
        assert(b2ok == false);
    }
    assert(acp_sunk_cost_b2_admissible(false, sc, add, p1, t2, cobs) == false);
    return 0;
}
