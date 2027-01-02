/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & Mutation-Kill Harness for Zero-Ping-Pong
 * Calibrated Pruner Surprisal, Full-Pyramid Zero-Miss Resident DFlash Regime,
 * Uncontaminated `tau(16)` Calibration, Unbiased `B = 16` Probe, and Coalesced
 * `tau(16)` Priors (`ZPR-1..ZPR-3`).
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

static uint64_t zpr_pruner_calibrated_entropy_mbits(bool valid, uint64_t margin_milli) {
#ifdef MUTANT_1
    /* Defect: returns 0 instead of 16000 on invalid input (fail-open!) */
    if (!valid) return 0;
#else
    if (!valid) return 16000;
#endif
#ifdef MUTANT_2
    /* Defect: drops zero-margin tie below 3500 exact-snap ceiling */
    if (margin_milli == 0) return 2000;
#endif
    if (margin_milli >= 6000) return 0;
#ifdef MUTANT_3
    /* Defect: legacy linear conservative envelope (causes false ping-pong at 1.2 nats) */
    uint64_t drop = (750 * margin_milli) / 1000;
    return (drop >= 4500) ? 0 : (4500 - drop);
#else
    uint64_t denom = 1000 + 3 * margin_milli + (margin_milli * margin_milli) / 250;
    return 4500000 / denom;
#endif
}

static bool zpr_zero_miss_resident_dflash_regime(
    bool inram_strided, bool full_pyramid_live, bool coal_ready,
    uint64_t cert_rank, uint64_t pressure_level, uint64_t swapout_pps) {
    if (inram_strided) return true;
#ifdef MUTANT_4
    /* Defect: unlocks resident regime even on partial Over-RAM surge (35B regression!) */
    if (coal_ready && cert_rank < 2 && pressure_level == 0 && swapout_pps == 0) return true;
#endif
#ifdef MUTANT_5
    /* Defect: ignores OS memory pressure / swapout */
    return (full_pyramid_live && coal_ready && cert_rank < 2);
#else
    return (full_pyramid_live && coal_ready && cert_rank < 2 &&
            pressure_level == 0 && swapout_pps == 0);
#endif
}

static bool zpr_tau16_obs_valid(
    bool cold_tape, bool transient_miss_burst, uint64_t active_blk, uint64_t obs_b) {
#ifdef MUTANT_6
    /* Defect: allows active_blk == 8 stray B=9 aux-graft to contaminate tau16 */
    return (!cold_tape && !transient_miss_burst && obs_b >= 9);
#else
    return (!cold_tape && !transient_miss_burst && active_blk >= 16 && obs_b >= 9);
#endif
}

static bool zpr_wide_horizon_probe_admissible(
    uint64_t cfg_blk, uint64_t cur_blk, bool tau16_calibrated, uint64_t obs_waves,
    bool resident_zero_miss, uint64_t emp_p_milli, uint64_t max_need_k, uint64_t max_verify_cap) {
#ifdef MUTANT_7
    /* Defect: probes repeatedly even after tau16 is already calibrated */
    (void)tau16_calibrated;
    return (cfg_blk >= 16 && cur_blk == 8 && obs_waves >= 2 && resident_zero_miss &&
            emp_p_milli >= 650 && max_need_k >= 4 &&
            (max_verify_cap == 0 || max_verify_cap >= 16));
#else
    return (cfg_blk >= 16 && cur_blk == 8 && !tau16_calibrated && obs_waves >= 2 &&
            resident_zero_miss && emp_p_milli >= 650 && max_need_k >= 4 &&
            (max_verify_cap == 0 || max_verify_cap >= 16));
#endif
}

static uint64_t zpr_resident_coal_init_tau16_milli(
    bool shortlist_active, uint64_t lane, uint64_t base_tau8_milli, uint64_t base_tau16_milli) {
    uint64_t target;
    if (lane == 0) {
        target = shortlist_active ? 2450 : 2350;
    } else if (lane == 1) {
        target = shortlist_active ? 2800 : 2700;
    } else {
#ifdef MUTANT_8
        /* Defect: weakens ZeroUlpExact tau16 prior */
        target = 2350;
#else
        target = base_tau16_milli;
#endif
    }
    return (base_tau8_milli >= target) ? base_tau8_milli : target;
}

int main(void) {
    /* ZPR-1: fail-closed invalid & tie, zero false-spike for m >= 1000, strict antitone */
    uint64_t m1 = nondet_uint32();
    uint64_t m2 = nondet_uint32();
    __CPROVER_assume(m1 <= 10000 && m2 <= 10000 && m1 <= m2);

    assert(zpr_pruner_calibrated_entropy_mbits(false, m1) == 16000);
    assert(zpr_pruner_calibrated_entropy_mbits(true, 0) == 4500);
    assert(zpr_pruner_calibrated_entropy_mbits(true, 0) > 3500);
    assert(zpr_pruner_calibrated_entropy_mbits(true, m2) <=
           zpr_pruner_calibrated_entropy_mbits(true, m1));
    if (m1 >= 1000) {
        uint64_t h1 = zpr_pruner_calibrated_entropy_mbits(true, m1);
        assert(h1 <= 562);
        assert(h1 < 1950);
        assert(h1 < 3500);
    }

    /* ZPR-2: resident DFlash regime safety */
    bool ir  = nondet_bool();
    bool fp  = nondet_bool();
    bool cr  = nondet_bool();
    uint64_t rk  = nondet_uint32();
    uint64_t prs = nondet_uint32();
    uint64_t swp = nondet_uint32();
    __CPROVER_assume(rk <= 4 && prs <= 4 && swp <= 100);

    assert(zpr_zero_miss_resident_dflash_regime(true, fp, cr, rk, prs, swp) == true);
    assert(zpr_zero_miss_resident_dflash_regime(false, false, cr, rk, prs, swp) == false);
    if (rk >= 2 || prs > 0 || swp > 0) {
        assert(zpr_zero_miss_resident_dflash_regime(false, fp, cr, rk, prs, swp) == false);
    }
    if (rk < 2) {
        assert(zpr_zero_miss_resident_dflash_regime(false, true, true, rk, 0, 0) == true);
    }
    (void)ir;

    /* ZPR-3a: uncontaminated tau16 observation */
    bool ct  = nondet_bool();
    bool tmb = nondet_bool();
    uint64_t ablk = nondet_uint32();
    uint64_t obsb = nondet_uint32();
    __CPROVER_assume(ablk <= 32 && obsb <= 32);

    if (ablk <= 8) {
        assert(zpr_tau16_obs_valid(ct, tmb, ablk, obsb) == false);
    }
    if (ct || tmb || obsb < 9) {
        assert(zpr_tau16_obs_valid(ct, tmb, ablk, obsb) == false);
    }

    /* ZPR-3b: unbiased B=16 calibration probe */
    uint64_t cfg = nondet_uint32();
    uint64_t cur = nondet_uint32();
    bool cal     = nondet_bool();
    uint64_t ow  = nondet_uint32();
    bool rzm     = nondet_bool();
    uint64_t ep  = nondet_uint32();
    uint64_t nk  = nondet_uint32();
    uint64_t mvc = nondet_uint32();
    __CPROVER_assume(cfg <= 32 && cur <= 32 && ow <= 64 && ep <= 1000 && nk <= 32 && mvc <= 32);

    assert(zpr_wide_horizon_probe_admissible(cfg, cur, true, ow, rzm, ep, nk, mvc) == false);
    assert(zpr_wide_horizon_probe_admissible(cfg, cur, cal, ow, false, ep, nk, mvc) == false);
    if (mvc > 0 && mvc < 16) {
        assert(zpr_wide_horizon_probe_admissible(cfg, cur, cal, ow, rzm, ep, nk, mvc) == false);
    }
    assert(zpr_wide_horizon_probe_admissible(16, 8, false, 2, true, 700, 4, 0) == true);

    /* ZPR-3c: coalesced tau16 prior monotonicity & ZeroUlp preservation */
    bool sl = nondet_bool();
    uint64_t t8  = nondet_uint32();
    uint64_t t16 = nondet_uint32();
    __CPROVER_assume(t8 >= 1000 && t8 <= 2800 && t16 >= 2800 && t16 <= 5000);

    uint64_t p0 = zpr_resident_coal_init_tau16_milli(sl, 0, t8, t16);
    uint64_t p1 = zpr_resident_coal_init_tau16_milli(sl, 1, t8, t16);
    uint64_t p2 = zpr_resident_coal_init_tau16_milli(sl, 2, t8, t16);
    assert(t8 <= p0 && p0 <= p1 && p1 <= p2);
    assert(p2 == t16);
    return 0;
}
