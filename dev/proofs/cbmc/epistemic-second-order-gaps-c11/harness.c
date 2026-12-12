/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_K_ONLY_MERGE_IGNORES_V MUTANT_SINGLETON_BREAKS_INDUCTION_SPAN MUTANT_RAW_OVERCONFIDENT_OOD_RISK MUTANT_CLOSED_WORLD_ZERO_RISK_NEGATION
 *
 * Bit-Precise C11 Symbolic Model-Checking Harness for Second-Order Theory Closure
 * (RFC-0004 Section 6 — Axioms I+, II+, III+):
 *   1. Joint (K, V)-Bisimulation Gate: forbids merging slots with divergent V
 *      (`|v1 - v2| > 2 * eps_v`), bounding weighted numerator drift by `(w1+w2)*eps_v`.
 *   2. Piecewise Span-Contiguous Re-indexing: preserves exact `Delta_pl == +1`
 *      for every adjacent bigram `(p, p + 1)` inside dilated anchor spans.
 *   3. Conformal LCB + OOD Fail-Closed Risk Gate: prevents overconfident OOD
 *      neural projections (`risk_hat << err_true`) from triggering Short-Circuit Halt.
 *   4. Open-World Completeness-Witness Negation: prevents Stratified Datalog
 *      negation-as-failure (`!vuln(X)`) from assigning zero risk without a
 *      Tier-0 exhaustive completeness witness.
 */

#include <assert.h>
#include <stdint.h>

extern int32_t  nondet_i32(void);
extern uint32_t nondet_u32(void);

#define TAU_CERT_X1000   105u
#define MAHAL_OOD_X100   300u

static int32_t iabs32(int32_t x) {
    return (x < 0) ? -x : x;
}

static uint32_t allow_emuu_cluster_merge(
    int32_t k1, int32_t k2, int32_t eps_k,
    int32_t v1, int32_t v2, int32_t eps_v)
{
#ifdef MUTANT_K_ONLY_MERGE_IGNORES_V
    (void)v1; (void)v2; (void)eps_v;
    return (iabs32(k1 - k2) <= eps_k) ? 1u : 0u;
#else
    return (iabs32(k1 - k2) <= eps_k && iabs32(v1 - v2) <= 2 * eps_v) ? 1u : 0u;
#endif
}

static uint32_t map_anchor_follower_logical_pos(
    uint32_t pl_anchor, uint32_t raw_anchor_p, uint32_t raw_next_saved_p)
{
#ifdef MUTANT_SINGLETON_BREAKS_INDUCTION_SPAN
    /* Bug: packs arbitrary non-adjacent saved singleton `raw_next_saved_p > raw_anchor_p + 1`
     * directly at `pl_anchor + 1`, fabricating a fake `+1` bigram! */
    (void)raw_anchor_p;
    (void)raw_next_saved_p;
    return pl_anchor + 1u;
#else
    /* Span-contiguous dilation always retains true `raw_anchor_p + 1` at `pl_anchor + 1`;
     * if `raw_next_saved_p > raw_anchor_p + 1`, inserts an explicit span-break gap >= 2! */
    if (raw_next_saved_p == raw_anchor_p + 1u) {
        return pl_anchor + 1u;
    }
    return pl_anchor + 2u;
#endif
}

static uint32_t eval_conformal_halt_gate(
    uint32_t risk_hat1, uint32_t eps_cal1,
    uint32_t risk_hat2, uint32_t eps_cal2,
    uint32_t mahal_x100)
{
#ifdef MUTANT_RAW_OVERCONFIDENT_OOD_RISK
    /* First-order gap: trusts raw `risk_hat` and ignores OOD Mahalanobis distance! */
    (void)eps_cal1; (void)eps_cal2; (void)mahal_x100;
    return ((risk_hat1 + risk_hat2) <= TAU_CERT_X1000) ? 1u : 0u;
#else
    if (mahal_x100 > MAHAL_OOD_X100) {
        return 0u; /* Fail-closed on OOD! */
    }
    uint32_t r1 = risk_hat1 + eps_cal1;
    uint32_t r2 = risk_hat2 + eps_cal2;
    return ((r1 + r2) <= TAU_CERT_X1000) ? 1u : 0u;
#endif
}

static uint32_t eval_negated_literal_halt_gate(
    uint32_t pos_body_risk,
    uint32_t has_tier0_completeness,
    uint32_t calibrated_omit_risk)
{
#ifdef MUTANT_CLOSED_WORLD_ZERO_RISK_NEGATION
    /* First-order Closed-World bug: absent fact `!P(x)` adds 0 risk! */
    (void)has_tier0_completeness;
    (void)calibrated_omit_risk;
    return (pos_body_risk <= TAU_CERT_X1000) ? 1u : 0u;
#else
    uint32_t neg_risk = (has_tier0_completeness != 0u) ? 0u : calibrated_omit_risk;
    return ((pos_body_risk + neg_risk) <= TAU_CERT_X1000) ? 1u : 0u;
#endif
}

int main(void) {
    /* 1. Joint (K, V)-Bisimulation Numerator Error Bound (compact 4-bit weights for fast SAT) */
    int32_t k1 = nondet_i32(), k2 = nondet_i32();
    int32_t v1 = nondet_i32(), v2 = nondet_i32();
    int32_t w1 = (int32_t)(nondet_u32() & 7u) + 1;
    int32_t w2 = (int32_t)(nondet_u32() & 7u) + 1;
    int32_t eps_k = 10, eps_v = 8;
    if (k1 >= -64 && k1 <= 64 && k2 >= -64 && k2 <= 64 &&
        v1 >= -64 && v1 <= 64 && v2 >= -64 && v2 <= 64 &&
        ((v1 + v2) & 1) == 0) {
        if (allow_emuu_cluster_merge(k1, k2, eps_k, v1, v2, eps_v) != 0u) {
            int32_t v_bar = (v1 + v2) >> 1;
            int32_t true_num = w1 * v1 + w2 * v2;
            int32_t comp_num = (w1 + w2) * v_bar;
            assert(iabs32(true_num - comp_num) <= (w1 + w2) * eps_v);
        }
    }

    /* 2. Piecewise Span-Contiguous Induction Bigram Non-Fabrication */
    uint32_t pl_a = nondet_u32(), raw_a = nondet_u32(), raw_next = nondet_u32();
    if (pl_a <= 800u && raw_a <= 8000u && raw_next > raw_a && raw_next <= 8192u) {
        uint32_t pl_next = map_anchor_follower_logical_pos(pl_a, raw_a, raw_next);
        /* Logical offset +1 MAY occur IFF true raw tokens were genuinely adjacent (`+1`)! */
        assert(((pl_next - pl_a) == 1u) == ((raw_next - raw_a) == 1u));
    }

    /* 3. Conformal LCB + OOD Fail-Closed Soundness */
    uint32_t rh1 = nondet_u32(), ec1 = nondet_u32(), err1 = nondet_u32();
    uint32_t rh2 = nondet_u32(), ec2 = nondet_u32(), err2 = nondet_u32();
    uint32_t mahal = nondet_u32();
    if (rh1 <= 200u && ec1 <= 100u && rh2 <= 200u && ec2 <= 100u &&
        err1 <= 600u && err2 <= 600u && mahal <= 600u) {
        /* When in-distribution (`mahal <= 300`), conformal envelope bounds true error;
         * when OOD (`mahal > 300`), `err` can be arbitrarily higher than `rh`! */
        if (mahal > MAHAL_OOD_X100 || (err1 <= rh1 + ec1 && err2 <= rh2 + ec2)) {
            uint32_t halt = eval_conformal_halt_gate(rh1, ec1, rh2, ec2, mahal);
            if (halt != 0u) {
                assert(mahal <= MAHAL_OOD_X100);
                assert((err1 + err2) <= TAU_CERT_X1000);
            }
        }
    }

    /* 4. Open-World Completeness-Witness Stratified Negation Soundness */
    uint32_t pos_r = nondet_u32(), has_t0 = nondet_u32() & 1u;
    uint32_t r_omit = nondet_u32(), err_pos = nondet_u32(), err_omit = nondet_u32();
    if (pos_r <= 200u && r_omit <= 400u && err_pos <= pos_r &&
        ((has_t0 != 0u && err_omit == 0u) || (has_t0 == 0u && err_omit <= r_omit))) {
        uint32_t halt = eval_negated_literal_halt_gate(pos_r, has_t0, r_omit);
        if (halt != 0u) {
            assert((err_pos + err_omit) <= TAU_CERT_X1000);
        }
    }

    return 0;
}
