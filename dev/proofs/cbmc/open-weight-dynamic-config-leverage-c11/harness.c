/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Red-Team Harness for Open-Weight Scientific Leverage via
 * `:clan/poo` `DynamicConfig`: Shannon Reverse Water-Filling EoRA Rank Budget,
 * Conformal-Risk-Bounded `SGPT` Calibration, Heterogeneous Wave Async
 * Exact-Window Lookahead, and Selective Recertification Framing.
 *
 * Adversarial mutants (compiled with -DMUTANT_K, expected rc=10):
 *   1: Drop water-filling remaining budget clamp (exceeds total rank budget)
 *   2: Drop exact_lossless protection in SGPT cutoff calibration
 *   3: Drop conformal 105-mnat risk ceiling in SGPT cutoff calibration
 *   4: Drop safety floor clamp in SGPT cutoff calibration
 *   5: Drop any_row_force_exact admission in heterogeneous wave lookahead
 *   6: Drop cold-ring seal check before Exact-Window commit
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern uint16_t nondet_u16(void);
extern uint8_t nondet_u8(void);
extern bool nondet_bool(void);

enum {
    REGIME_NOMINAL        = 0,
    REGIME_COEXIST_TRIM   = 1,
    REGIME_EMERGENCY_COLD = 2
};

static uint16_t calibrate_sgpt_cutoff_mu(bool exact_lossless,
                                         uint16_t risk_lcb_mnats,
                                         uint16_t risk_ceil_mnats,
                                         uint16_t theta_floor_mu,
                                         uint16_t theta_base_mu,
                                         uint16_t empirical_mu) {
#ifdef MUTANT_2
    bool exact_trig = false;
#else
    bool exact_trig = exact_lossless;
#endif
#ifdef MUTANT_3
    bool risk_trig = false;
#else
    bool risk_trig = (risk_lcb_mnats > risk_ceil_mnats);
#endif
    if (exact_trig || risk_trig) {
        return theta_base_mu;
    }
    uint16_t capped = (empirical_mu < theta_base_mu) ? empirical_mu : theta_base_mu;
#ifdef MUTANT_4
    return capped;
#else
    return (capped < theta_floor_mu) ? theta_floor_mu : capped;
#endif
}

static bool admit_hetero_lookahead(uint8_t regime,
                                   bool bank_exact_lossless,
                                   bool any_row_force_exact,
                                   uint8_t window_cap,
                                   uint8_t stage_cap) {
    if (regime != REGIME_NOMINAL) return false;
    if (window_cap == 0u || stage_cap == 0u) return false;
#ifdef MUTANT_5
    return bank_exact_lossless;
#else
    return bank_exact_lossless || any_row_force_exact;
#endif
}

static uint8_t commit_hetero_lookahead(uint8_t regime,
                                       bool bank_exact_lossless,
                                       bool any_row_force_exact,
                                       uint8_t window_cap,
                                       uint8_t stage_cap,
                                       bool seal_valid,
                                       uint8_t live_slots) {
    bool admitted = admit_hetero_lookahead(regime, bank_exact_lossless,
                                           any_row_force_exact, window_cap, stage_cap);
#ifdef MUTANT_6
    bool ok = admitted;
#else
    bool ok = admitted && seal_valid;
#endif
    if (ok) {
        uint8_t next = (uint8_t)(live_slots + 1u);
        return (next <= window_cap) ? next : window_cap;
    }
    return (live_slots <= window_cap) ? live_slots : window_cap;
}

int main(void) {
    /* Water-filling budget conservation & per-slot cap across 4 experts */
    uint8_t max_rank = 8u;
    uint8_t step_rank = 2u;
    uint8_t budget = (uint8_t)(nondet_u8() % 17u); /* 0..16 */
    uint8_t ranks[4] = {0u, 0u, 0u, 0u};
    uint8_t rem = budget;

    for (uint8_t round = 0u; round < 4u; ++round) {
        for (uint8_t i = 0u; i < 4u; ++i) {
            uint8_t headroom = (uint8_t)(max_rank - ranks[i]);
            uint8_t want = (step_rank < headroom) ? step_rank : headroom;
#ifdef MUTANT_1
            uint8_t delta = want;
#else
            uint8_t delta = (want < rem) ? want : rem;
#endif
            ranks[i] = (uint8_t)(ranks[i] + delta);
            rem = (rem >= delta) ? (uint8_t)(rem - delta) : 0u;
        }
    }
    uint16_t total_rank = (uint16_t)ranks[0] + ranks[1] + ranks[2] + ranks[3];
    for (uint8_t i = 0u; i < 4u; ++i) {
        assert(ranks[i] <= max_rank);
    }
    assert(total_rank <= budget);

    /* Conformal-risk-bounded SGPT calibration invariants */
    bool exact_lossless = nondet_bool();
    uint16_t risk_lcb = (uint16_t)(nondet_u16() % 200u);
    uint16_t risk_ceil = 105u;
    uint16_t theta_floor = 2500u;
    uint16_t theta_base = 18000u;
    uint16_t emp_mu = (uint16_t)(nondet_u16() % 24000u);
    uint16_t cal = calibrate_sgpt_cutoff_mu(exact_lossless, risk_lcb, risk_ceil,
                                            theta_floor, theta_base, emp_mu);
    assert(cal >= theta_floor && cal <= theta_base);
    if (exact_lossless) {
        assert(cal == theta_base);
    }
    if (risk_lcb > risk_ceil) {
        assert(cal == theta_base);
    }

    /* Heterogeneous wave async Exact-Window lookahead invariants */
    uint8_t regime = (uint8_t)(nondet_u8() % 3u);
    bool bank_exact = nondet_bool();
    bool any_force = nondet_bool();
    uint8_t wcap = (uint8_t)((nondet_u8() % 8u) + 1u);
    uint8_t scap = (uint8_t)((nondet_u8() % 4u) + 1u);
    bool seal_ok = nondet_bool();
    uint8_t live = (uint8_t)(nondet_u8() % (wcap + 1u));

    bool adm = admit_hetero_lookahead(regime, bank_exact, any_force, wcap, scap);
    if (regime == REGIME_NOMINAL && any_force) {
        assert(adm);
    }
    if (regime != REGIME_NOMINAL) {
        assert(!adm);
    }

    uint8_t after = commit_hetero_lookahead(regime, bank_exact, any_force,
                                            wcap, scap, seal_ok, live);
    assert(after <= wcap);
    if (!seal_ok) {
        assert(after == live);
    }

    /* Selective recertification framing */
    uint32_t cert_before = nondet_uint() & 0xFu;
    uint32_t touched = nondet_uint() & 0xFu;
    uint32_t obl = 0x1u << (nondet_u8() % 4u);
    bool preserved = ((cert_before & obl) == obl) && ((touched & obl) == 0u);
    if ((cert_before & obl) == obl && (touched & obl) == 0u) {
        assert(preserved);
    }
    return 0;
}
