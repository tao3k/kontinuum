/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking Red-Team Harness for White-Box Open-Weight
 * Multiplicative Leverage Controls:
 *   1. Norm-preserving orthogonal dead-basin repulsion guard (zero-norm guard,
 *      zero extra-token rewind, exact projection annihilation at alpha=1.0)
 *   2. Overflow-free Router-Subspace Task-Circuit UMA memory conservation
 *   3. Compound 105-mnat conformal risk firewall with exact-answer fence &
 *      DFA-bound L0 short-circuit admission
 *   4. Orthogonal rank-8 micro-adapter footprint & non-interference guard
 */

#include <assert.h>
#include <stdint.h>
#include <stdbool.h>

extern uint16_t nondet_u16(void);
extern int16_t  nondet_i16(void);
extern uint8_t  nondet_u8(void);
extern bool     nondet_bool(void);

static int32_t repelled_proj_milli(int16_t dot_hv, uint16_t alpha_milli) {
#ifdef MUTANT_REPULSION_ZERO_ALPHA
    (void)alpha_milli;
    return (int32_t)dot_hv;
#else
    int32_t coeff = 1000 - (int32_t)alpha_milli;
    return coeff * (int32_t)dot_hv;
#endif
}

static bool repulsion_admissible(uint16_t alpha_milli, uint16_t v_norm_milli,
                                 uint16_t h_norm_milli, bool renorm,
                                 uint8_t extra_prompt_toks) {
#ifdef MUTANT_SKIP_RENORM_GUARD
    (void)renorm;
    return (alpha_milli >= 1000U) && (alpha_milli <= 3000U) &&
           (v_norm_milli > 0U) && (h_norm_milli > 0U) &&
           (extra_prompt_toks == 0U);
#else
    return (alpha_milli >= 1000U) && (alpha_milli <= 3000U) &&
           (v_norm_milli > 0U) && (h_norm_milli > 0U) &&
           renorm && (extra_prompt_toks == 0U);
#endif
}

static bool task_circuit_admissible(uint16_t spine_mb, uint16_t total_exp,
                                    uint16_t hot_exp, uint16_t cold_exp,
                                    uint8_t q4_mb, uint8_t q2_mb,
                                    uint16_t uma_budget_mb,
                                    uint8_t base_core_evicted,
                                    uint32_t *out_active_mb) {
    if ((uint32_t)hot_exp + (uint32_t)cold_exp > (uint32_t)total_exp) return false;
    if (q2_mb > q4_mb) return false;
    uint32_t active = (uint32_t)spine_mb
                    + (uint32_t)hot_exp * (uint32_t)q4_mb
                    + (uint32_t)cold_exp * (uint32_t)q2_mb;
    *out_active_mb = active;
#ifdef MUTANT_ALLOW_UMA_OVERFLOW
    (void)uma_budget_mb;
    return (base_core_evicted == 0U);
#else
    return (active <= (uint32_t)uma_budget_mb) && (base_core_evicted == 0U);
#endif
}

static bool compound_thinking_gate_admissible(bool in_think, bool quotient_on,
                                              bool l0_valid, bool dfa_bound,
                                              uint8_t q_risk, uint8_t c_risk,
                                              uint8_t ceil_mnats,
                                              uint16_t *out_risk) {
#ifdef MUTANT_ALLOW_QUOTIENT_IN_ANSWER
    bool fence_ok = true;
#else
    bool fence_ok = (!quotient_on) || in_think;
#endif
#ifdef MUTANT_ALLOW_UNBOUND_L0
    bool dfa_ok = true;
#else
    bool dfa_ok = (!l0_valid) || dfa_bound;
#endif
    uint16_t qr = (in_think && quotient_on) ? (uint16_t)q_risk : 0U;
    uint16_t lr = (l0_valid && dfa_bound) ? 0U : (uint16_t)c_risk;
    uint16_t tot = (uint16_t)(qr + lr);
    *out_risk = tot;
    return (ceil_mnats <= 105U) && fence_ok && dfa_ok && (tot <= (uint16_t)ceil_mnats);
}

static bool orthogonal_adapter_admissible(uint16_t base_mb, uint16_t adapter_mb,
                                          uint8_t cross_proj, bool base_dup) {
#ifdef MUTANT_ALLOW_NON_ORTHO_ADAPTER
    (void)cross_proj;
    return (base_mb > 0U) && ((uint32_t)adapter_mb * 100U <= (uint32_t)base_mb) && (!base_dup);
#else
    return (base_mb > 0U) && ((uint32_t)adapter_mb * 100U <= (uint32_t)base_mb) &&
           (cross_proj == 0U) && (!base_dup);
#endif
}

int main(void) {
    /* 1. Orthogonal dead-basin repulsion invariants */
    int16_t dot_hv = nondet_i16();
    __CPROVER_assume(dot_hv >= -32 && dot_hv <= 32);
    assert(repelled_proj_milli(dot_hv, 1000U) == 0);
    if (dot_hv > 0) {
        uint16_t a_hi = nondet_u16();
        __CPROVER_assume(a_hi > 1000U && a_hi <= 1200U);
        assert(repelled_proj_milli(dot_hv, a_hi) < 0);
    }

    uint16_t alpha_m = nondet_u16();
    uint16_t vn = nondet_u16();
    uint16_t hn = nondet_u16();
    bool renorm = nondet_bool();
    uint8_t extra_t = nondet_u8();
    if (repulsion_admissible(alpha_m, vn, hn, renorm, extra_t)) {
        assert(alpha_m >= 1000U && alpha_m <= 3000U);
        assert(vn > 0U && hn > 0U);
        assert(renorm);
        assert(extra_t == 0U);
    }

    /* 2. Router-subspace task-circuit UMA conservation */
    uint16_t spine = nondet_u16();
    uint16_t total_e = nondet_u16();
    uint16_t hot_e = nondet_u16();
    uint16_t cold_e = nondet_u16();
    uint8_t q4_mb = nondet_u8();
    uint8_t q2_mb = nondet_u8();
    uint16_t uma_b = nondet_u16();
    uint8_t evict = nondet_u8();
    __CPROVER_assume(spine <= 512U && total_e <= 32U && hot_e <= 32U && cold_e <= 32U);
    __CPROVER_assume(q4_mb >= 1U && q4_mb <= 16U && q2_mb <= 16U && uma_b <= 2048U);
    uint32_t active_mb = 0U;
    if (task_circuit_admissible(spine, total_e, hot_e, cold_e, q4_mb, q2_mb, uma_b, evict, &active_mb)) {
        assert(active_mb <= (uint32_t)uma_b);
        assert(evict == 0U);
        if ((uint32_t)hot_e + (uint32_t)cold_e < (uint32_t)total_e) {
            uint32_t full_mb = (uint32_t)spine + (uint32_t)total_e * (uint32_t)q4_mb;
            assert(active_mb < full_mb);
        }
    }

    /* 3. Compound 105-mnat thinking firewall + exact-answer fence + DFA-bound L0 */
    bool in_think = nondet_bool();
    bool q_on = nondet_bool();
    bool l0_ok = nondet_bool();
    bool dfa_ok = nondet_bool();
    uint8_t qr = nondet_u8();
    uint8_t cr = nondet_u8();
    uint8_t ceil_m = nondet_u8();
    __CPROVER_assume(qr <= 150U && cr <= 150U && ceil_m <= 150U);
    uint16_t eff_r = 0U;
    if (compound_thinking_gate_admissible(in_think, q_on, l0_ok, dfa_ok, qr, cr, ceil_m, &eff_r)) {
        assert(eff_r <= 105U);
        if (!in_think) assert(!q_on);
        if (l0_ok) assert(dfa_ok);
    }

    /* 4. Orthogonal micro-adapter composition guard */
    uint16_t base_mb = nondet_u16();
    uint16_t adap_mb = nondet_u16();
    uint8_t cross = nondet_u8();
    bool bdup = nondet_bool();
    __CPROVER_assume(base_mb <= 32768U && adap_mb <= 256U);
    if (orthogonal_adapter_admissible(base_mb, adap_mb, cross, bdup)) {
        assert(cross == 0U);
        assert(!bdup);
        assert((uint32_t)adap_mb * 100U <= (uint32_t)base_mb);
    }

    return 0;
}
