/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Red-Team Harness for Activation-Covariance Hessian EoRA
 * Projection, Dual-Bound (`Box ∩ Centroid-Ball`) `SGPT` Attention Envelopes,
 * Inductive Ritter Enclosing-Ball Radius Updates, and Softcap-Bounded
 * Open-Weight Attention Spread Calibration.
 *
 * Adversarial mutants (compiled with -DMUTANT_K, expected rc=10):
 *   1: Use max instead of min in dual SGPT envelope (loses tightening)
 *   2: Drop Cauchy-Schwarz radius term from ball upper bound (unsound skip)
 *   3: Skip Ritter enclosing-ball expansion when d > r (breaks containment)
 *   4: Drop Q4 byte-budget enforcement on Hessian EoRA factor installation
 *   5: Drop seal verification gate on Hessian EoRA factor installation
 *   6: Drop active logit softcap clamping in attention spread calibration
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern int32_t nondet_i32(void);
extern uint32_t nondet_u32(void);
extern uint16_t nondet_u16(void);
extern bool nondet_bool(void);

static int32_t dual_upper_bound(int32_t u_box, int32_t u_ball) {
#ifdef MUTANT_1
    return (u_box > u_ball) ? u_box : u_ball;
#else
    return (u_box < u_ball) ? u_box : u_ball;
#endif
}

static int32_t ball_upper_bound(int32_t q_dot_center, uint16_t q_norm, uint16_t radius) {
#ifdef MUTANT_2
    (void)q_norm;
    (void)radius;
    return q_dot_center;
#else
    return q_dot_center + (int32_t)((uint32_t)q_norm * (uint32_t)radius);
#endif
}

static void ritter_update(uint32_t r, uint32_t d, uint32_t pad,
                          uint32_t *out_r, uint32_t *out_shift) {
#ifdef MUTANT_3
    (void)d;
    (void)pad;
    *out_r = r;
    *out_shift = 0u;
#else
    if (d <= r) {
        *out_r = r;
        *out_shift = 0u;
    } else {
        *out_r = ((r + d + 1u) / 2u) + pad;
        *out_shift = (d - r) / 2u;
    }
#endif
}

static bool admit_hessian_eora_install(uint32_t q2_bytes,
                                       uint32_t factor_bytes,
                                       uint32_t q4_limit_bytes,
                                       bool enforce_q4_cap,
                                       bool seal_valid) {
#ifdef MUTANT_5
    bool s_ok = true;
#else
    bool s_ok = seal_valid;
#endif
#ifdef MUTANT_4
    bool c_ok = true;
#else
    bool c_ok = (!enforce_q4_cap) || ((q2_bytes + factor_bytes) < q4_limit_bytes);
#endif
    return s_ok && c_ok;
}

static int32_t softcap_logit(int32_t raw, int32_t cap) {
#ifdef MUTANT_6
    (void)cap;
    return raw;
#else
    if (cap <= 0) return raw;
    if (raw > cap) return cap;
    if (raw < -cap) return -cap;
    return raw;
#endif
}

int main(void) {
    /* 1. Dual-bound SGPT envelope soundness & tightening */
    int32_t dot_qk = nondet_i32();
    int32_t u_box = nondet_i32();
    int32_t u_ball_in = nondet_i32();
    __CPROVER_assume(dot_qk >= -100000 && dot_qk <= 100000);
    __CPROVER_assume(u_box >= dot_qk && u_box <= 200000);
    __CPROVER_assume(u_ball_in >= dot_qk && u_ball_in <= 200000);

    int32_t u_dual = dual_upper_bound(u_box, u_ball_in);
    assert(dot_qk <= u_dual);
    assert(u_dual <= u_box);
    assert(u_dual <= u_ball_in);

    /* 2. Cauchy-Schwarz centroid-ball upper bound soundness */
    int32_t q_dot_c = nondet_i32();
    uint16_t q_norm = nondet_u16();
    uint16_t radius = nondet_u16();
    int32_t delta_dot = nondet_i32();
    __CPROVER_assume(q_dot_c >= -50000 && q_dot_c <= 50000);
    __CPROVER_assume(q_norm <= 200u && radius <= 200u);
    int32_t max_dev = (int32_t)((uint32_t)q_norm * (uint32_t)radius);
    __CPROVER_assume(delta_dot >= -max_dev && delta_dot <= max_dev);

    int32_t ub = ball_upper_bound(q_dot_c, q_norm, radius);
    assert((q_dot_c + delta_dot) <= ub);

    /* 3. Inductive Ritter minimal-enclosing-ball update containment */
    uint32_t r = nondet_u32();
    uint32_t d = nondet_u32();
    uint32_t pad = nondet_u32();
    uint32_t dist_prev = nondet_u32();
    __CPROVER_assume(r <= 10000u && d <= 20000u && pad <= 100u);
    __CPROVER_assume(dist_prev <= r);

    uint32_t new_r = 0u, shift = 0u;
    ritter_update(r, d, pad, &new_r, &shift);
    assert(new_r >= r);
    assert(dist_prev + shift <= new_r);
    assert(d <= new_r + shift);

    /* 4. Hessian EoRA Pythagorean OOD non-expansion & Q4/seal admission */
    uint32_t total_err = nondet_u32();
    uint32_t captured_err = nondet_u32();
    __CPROVER_assume(total_err <= 1000000u && captured_err <= total_err);
    uint32_t after_err = total_err - captured_err;
    assert(after_err <= total_err);

    uint32_t q2_b = nondet_u32();
    uint32_t fac_b = nondet_u32();
    uint32_t q4_lim = nondet_u32();
    bool enf_q4 = nondet_bool();
    bool seal_ok = nondet_bool();
    __CPROVER_assume(q2_b <= 1000000u && fac_b <= 1000000u && q4_lim <= 2000000u);

    bool adm = admit_hessian_eora_install(q2_b, fac_b, q4_lim, enf_q4, seal_ok);
    if (adm) {
        assert(seal_ok);
        if (enf_q4) {
            assert(q2_b + fac_b < q4_lim);
        }
    }

    /* 5. Softcap-bounded attention spread prevents raw-logit overshoot */
    int32_t raw_hi = nondet_i32();
    int32_t raw_lo = nondet_i32();
    int32_t cap = nondet_i32();
    __CPROVER_assume(raw_hi >= -500000 && raw_hi <= 500000);
    __CPROVER_assume(raw_lo >= -500000 && raw_lo <= 500000);
    __CPROVER_assume(cap > 0 && cap <= 50000);

    int32_t s_hi = softcap_logit(raw_hi, cap);
    int32_t s_lo = softcap_logit(raw_lo, cap);
    assert(s_hi - s_lo <= 2 * cap);

    return 0;
}
