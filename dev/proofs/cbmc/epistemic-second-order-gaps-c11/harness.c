/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_K_ONLY_MERGE_IGNORES_V MUTANT_SINGLETON_BREAKS_INDUCTION_SPAN MUTANT_RAW_OVERCONFIDENT_OOD_RISK MUTANT_CLOSED_WORLD_ZERO_RISK_NEGATION MUTANT_GAMBIT_60BIT_BIGNUM_OVERFLOW MUTANT_REWIND_BELOW_IRREV_FLOOR MUTANT_UNCERTIFIED_L0_PROMOTION
 *
 * Bit-Precise C11 Symbolic Model-Checking Harness for Second-Order & Cross-Plane
 * Closure (RFC-0004 — Axioms I+, II, III+ & `<think> <-> ASCENT <-> EMMU <-> L0`):
 *   1. Joint (K, V)-Bisimulation Gate: bounds weighted numerator drift by `(w1+w2)*eps_v`.
 *   2. Piecewise Span-Contiguous Re-indexing: preserves exact `Delta_pl == +1` bigrams.
 *   3. Conformal LCB + OOD Fail-Closed Risk Gate: blocks overconfident OOD halts.
 *   4. Open-World Completeness-Witness Negation: blocks zero-risk `!vuln(X)` omission halts.
 *   5. Gambit 60-Bit Unboxed Provenance Word (`[epoch:12 | cut_id:16 | risk:32] < 2^60`):
 *      proves zero Bignum boxing overflow across saturating tropical addition `+_{sat}`.
 *   6. Unified Irreversible Rewind Floor (`cut_pos >= max(sse_pos, tool_pos)`): blocks
 *      uncompensated `<think>` subgoal rollback below external tool / SSE commits.
 *   7. `L2 -> L0 Morphism TLB` Upward Compilation Firewall: gates promotion on
 *      `risk_lcb <= TAU_CERT && clean_hits >= 3 && spec_complete && fwht_dist <= 16 && epoch_eq`.
 */

#include <assert.h>
#include <stdint.h>

extern int32_t  nondet_i32(void);
extern uint32_t nondet_u32(void);

#define TAU_CERT_X1000         105u
#define MAHAL_OOD_X100         300u
#define GAMBIT_UNBOXED_CEILING (1ULL << 60)
#define L0_MIN_CLEAN_HITS      3u
#define L0_MAX_FWHT_DIST       16u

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
    (void)raw_anchor_p;
    (void)raw_next_saved_p;
    return pl_anchor + 1u;
#else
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
    (void)eps_cal1; (void)eps_cal2; (void)mahal_x100;
    return ((risk_hat1 + risk_hat2) <= TAU_CERT_X1000) ? 1u : 0u;
#else
    if (mahal_x100 > MAHAL_OOD_X100) {
        return 0u;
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
    (void)has_tier0_completeness;
    (void)calibrated_omit_risk;
    return (pos_body_risk <= TAU_CERT_X1000) ? 1u : 0u;
#else
    uint32_t neg_risk = (has_tier0_completeness != 0u) ? 0u : calibrated_omit_risk;
    return ((pos_body_risk + neg_risk) <= TAU_CERT_X1000) ? 1u : 0u;
#endif
}

static uint32_t sat_add_u32(uint32_t a, uint32_t b) {
    uint64_t s = (uint64_t)a + (uint64_t)b;
    return (s > 0xFFFFFFFFULL) ? 0xFFFFFFFFu : (uint32_t)s;
}

static uint64_t pack_gambit_60bit_provenance(
    uint32_t epoch12, uint32_t cut16, uint32_t risk32)
{
#ifdef MUTANT_GAMBIT_60BIT_BIGNUM_OVERFLOW
    /* Red-Team Bug: packs epoch at bit 52 (64-bit word >= 2^60), triggering Gambit Bignum boxing! */
    return (((uint64_t)(epoch12 & 0xFFFu)) << 52) |
           (((uint64_t)(cut16 & 0xFFFFu)) << 32) |
           ((uint64_t)risk32);
#else
    /* Blue-Team 60-bit unboxed layout: [epoch:12 (48..59) | cut:16 (32..47) | risk:32 (0..31)] < 2^60 */
    return (((uint64_t)(epoch12 & 0xFFFu)) << 48) |
           (((uint64_t)(cut16 & 0xFFFFu)) << 32) |
           ((uint64_t)risk32);
#endif
}

static uint32_t allow_subgoal_rewind_cut(
    uint32_t cut_pos, uint32_t sse_flushed_pos, uint32_t committed_tool_pos)
{
#ifdef MUTANT_REWIND_BELOW_IRREV_FLOOR
    /* Red-Team Bug: checks only sse_flushed_pos and ignores committed_tool_pos (M10 breach)! */
    (void)committed_tool_pos;
    return (cut_pos >= sse_flushed_pos) ? 1u : 0u;
#else
    uint32_t floor_pos = (sse_flushed_pos >= committed_tool_pos) ? sse_flushed_pos : committed_tool_pos;
    return (cut_pos >= floor_pos) ? 1u : 0u;
#endif
}

static uint32_t allow_l2_to_l0_graduation(
    uint32_t risk_lcb,
    uint32_t clean_hits,
    uint32_t spec_complete,
    uint32_t fwht_dist,
    uint32_t fact_epoch,
    uint32_t lineage_epoch)
{
#ifdef MUTANT_UNCERTIFIED_L0_PROMOTION
    /* Red-Team Bug: promotes solely on k >= 3 frequency without conformal risk or epoch firewall! */
    (void)risk_lcb; (void)spec_complete; (void)fwht_dist; (void)fact_epoch; (void)lineage_epoch;
    return (clean_hits >= L0_MIN_CLEAN_HITS) ? 1u : 0u;
#else
    return (risk_lcb <= TAU_CERT_X1000 &&
            clean_hits >= L0_MIN_CLEAN_HITS &&
            spec_complete != 0u &&
            fwht_dist <= L0_MAX_FWHT_DIST &&
            fact_epoch == lineage_epoch) ? 1u : 0u;
#endif
}

int main(void) {
    /* 1. Joint (K, V)-Bisimulation Numerator Error Bound */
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
        assert(((pl_next - pl_a) == 1u) == ((raw_next - raw_a) == 1u));
    }

    /* 3. Conformal LCB + OOD Fail-Closed Soundness */
    uint32_t rh1 = nondet_u32(), ec1 = nondet_u32(), err1 = nondet_u32();
    uint32_t rh2 = nondet_u32(), ec2 = nondet_u32(), err2 = nondet_u32();
    uint32_t mahal = nondet_u32();
    if (rh1 <= 200u && ec1 <= 100u && rh2 <= 200u && ec2 <= 100u &&
        err1 <= 600u && err2 <= 600u && mahal <= 600u) {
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

    /* 5. Gambit 60-Bit Unboxed Fixnum Ceiling (< 2^60) Under Saturating Tropical Addition */
    uint32_t ep12  = nondet_u32() & 0xFFFu;
    uint32_t cut16 = nondet_u32() & 0xFFFFu;
    uint32_t ra32  = nondet_u32();
    uint32_t rb32  = nondet_u32();
    uint32_t rsum  = sat_add_u32(ra32, rb32);
    uint64_t word  = pack_gambit_60bit_provenance(ep12, cut16, rsum);
    assert(rsum >= ra32 && rsum >= rb32);
    assert(word < GAMBIT_UNBOXED_CEILING);
    assert(((uint32_t)(word & 0xFFFFFFFFULL)) == rsum);

    /* 6. Unified Irreversible Rewind Floor (M10 Tool Outbox + M15 SSE Stream) */
    uint32_t cut_p = nondet_u32(), sse_p = nondet_u32(), tool_p = nondet_u32();
    if (cut_p <= 8192u && sse_p <= 8192u && tool_p <= 8192u) {
        if (allow_subgoal_rewind_cut(cut_p, sse_p, tool_p) != 0u) {
            assert(cut_p >= sse_p);
            assert(cut_p >= tool_p);
        }
    }

    /* 7. L2 -> L0 Morphism TLB Probationary Upward Compilation Firewall */
    uint32_t rlcb = nondet_u32(), chits = nondet_u32(), spec_ok = nondet_u32() & 1u;
    uint32_t fwht = nondet_u32(), f_ep = nondet_u32(), l_ep = nondet_u32();
    if (rlcb <= 500u && chits <= 10u && fwht <= 64u && f_ep <= 16u && l_ep <= 16u) {
        if (allow_l2_to_l0_graduation(rlcb, chits, spec_ok, fwht, f_ep, l_ep) != 0u) {
            assert(rlcb <= TAU_CERT_X1000);
            assert(chits >= L0_MIN_CLEAN_HITS);
            assert(spec_ok != 0u);
            assert(fwht <= L0_MAX_FWHT_DIST);
            assert(f_ep == l_ep);
        }
    }

    return 0;
}
