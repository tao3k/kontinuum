/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Domain models (sections 1-6) for `thought-graph-ast-super32-ascend-c11`:
 *   - Super32 outward-interval upper bound
 *   - Ascend DaVinci wakeup-amortized vector-vs-cube router & 2-bank UB
 *   - ThoughtGraphAST incremental R0 multi-hop DAG lineage & UTF-8 SpanEdit
 *   - ASCENT 60-bit provenance epoch fence, WY-Fold Short-Conv1D, double-barrier think-close
 *   - Cross-model (`4B -> 26B`) 9-gate certified lemma capsule firewall
 */
#ifndef THOUGHT_GRAPH_ASCEND_MODELS_H
#define THOUGHT_GRAPH_ASCEND_MODELS_H

#include <stdint.h>

#define ASCEND_CUBE_KNEE_ROWS 16u
#define ASCEND_UB_MAX_KIB     256u
#define ASCEND_CUBE_POWER_MW  31000u
#define ASCEND_VEC_POWER_MW   9500u
#define CAPSULE_MAX_BYTES     2048u
#define CAPSULE_MAX_IB_BITS   1024u

static int32_t imin2(int32_t a, int32_t b) { return (a < b) ? a : b; }
static int32_t imax2(int32_t a, int32_t b) { return (a > b) ? a : b; }

static int32_t score_block_upper_bound_2d(
    int32_t q0, int32_t q1,
    int32_t k_a0, int32_t k_a1,
    int32_t k_b0, int32_t k_b1)
{
#ifdef MUTANT_VSA_MEAN_POOL_DROPS_NEEDLE
    int32_t km0 = (k_a0 + k_b0) / 2;
    int32_t km1 = (k_a1 + k_b1) / 2;
    return q0 * km0 + q1 * km1;
#else
    int32_t lo0 = imin2(k_a0, k_b0) - 1, hi0 = imax2(k_a0, k_b0) + 1;
    int32_t lo1 = imin2(k_a1, k_b1) - 1, hi1 = imax2(k_a1, k_b1) + 1;
    int32_t u0  = imax2(q0 * lo0, q0 * hi0);
    int32_t u1  = imax2(q1 * lo1, q1 * hi1);
    return u0 + u1;
#endif
}

static uint32_t route_ascend_davinci_attn_wave(
    uint32_t eff_q_rows,
    uint32_t n_surviving_blocks,
    uint32_t stage_idx,
    uint32_t thermal_cap_mw,
    uint32_t e_cube_uj,
    uint32_t e_vec_uj,
    uint32_t t_cube_us,
    uint32_t t_vec_us,
    uint32_t *out_cube_bank,
    uint32_t *out_vec_bank,
    uint32_t *out_packed_tiles_16,
    uint32_t *out_ub_kib)
{
    uint32_t c_bank = stage_idx & 1u;
#ifdef MUTANT_ASCEND_SAME_UB_BANK_RACE
    uint32_t v_bank = c_bank;
#else
    uint32_t v_bank = c_bank ^ 1u;
#endif
    *out_cube_bank = c_bank;
    *out_vec_bank  = v_bank;
    *out_packed_tiles_16 = ((n_surviving_blocks * 32u) + 15u) / 16u;
    /* Exact 2-bank Ping-Pong UB at head_dim=128, chunk=4 Super32 blocks:
     * per-bank = 16*128*2 (4 KiB Q) + 128*128*4 (64 KiB K+V) + 16*128*4 (8 KiB FP32 O) = 76 KiB
     * 2 banks  = 152 KiB <= 256 KiB. */
    *out_ub_kib = (2u * (16u * 128u * 2u + 128u * 128u * 4u + 16u * 128u * 4u)) / 1024u;

    if (thermal_cap_mw < ASCEND_VEC_POWER_MW || *out_ub_kib > ASCEND_UB_MAX_KIB) {
        return 0u;
    }
#ifdef MUTANT_ASCEND_WAKE_CUBE_BELOW_KNEE
    if (thermal_cap_mw >= ASCEND_CUBE_POWER_MW && e_cube_uj < e_vec_uj && t_cube_us < t_vec_us) {
        return 2u;
    }
#elif defined(MUTANT_BELOW_WAKEUP_KNEE_CUBE_JOULE_WASTE)
    (void)e_cube_uj;
    (void)e_vec_uj;
    (void)t_cube_us;
    (void)t_vec_us;
    if (eff_q_rows >= ASCEND_CUBE_KNEE_ROWS && thermal_cap_mw >= ASCEND_CUBE_POWER_MW) {
        return 2u;
    }
#else
    if (eff_q_rows >= ASCEND_CUBE_KNEE_ROWS &&
        thermal_cap_mw >= ASCEND_CUBE_POWER_MW &&
        e_cube_uj < e_vec_uj &&
        t_cube_us < t_vec_us) {
        return 2u;
    }
#endif
    return 1u;
}

static uint32_t compute_dag_transitive_cone_4(const uint32_t adj[4], uint32_t anchor)
{
    uint32_t reach = adj[anchor & 3u] & 0xFu;
    for (uint32_t step = 0u; step < 3u; ++step) {
        uint32_t next = reach;
        for (uint32_t u = 0u; u < 4u; ++u) {
            if ((reach & (1u << u)) != 0u) {
                next |= (adj[u] & 0xFu);
            }
        }
        reach = next;
    }
    return reach;
}

static uint32_t can_r0_preserve_suffix_thought_hole(
    const uint32_t dag_adj[4],
    uint32_t culprit_idx,
    uint32_t suffix_idx,
    uint32_t culprit_cone_mask,
    uint32_t suffix_cone_mask,
    uint32_t cst_suffix_converged,
    uint32_t six_guard_clean)
{
#ifdef MUTANT_ONE_HOP_LINEAGE_LEAK
    uint32_t dep_mask = dag_adj[culprit_idx & 3u] & 0xFu;
#else
    uint32_t dep_mask = compute_dag_transitive_cone_4(dag_adj, culprit_idx);
#endif

    if (culprit_idx == suffix_idx || (dep_mask & (1u << (suffix_idx & 3u))) != 0u) {
        return 0u;
    }

#ifdef MUTANT_THOUGHT_AST_OVERLAPPING_CONE_SPLICE
    (void)culprit_cone_mask;
    (void)suffix_cone_mask;
    return (cst_suffix_converged != 0u && six_guard_clean != 0u) ? 1u : 0u;
#else
    return ((culprit_cone_mask & suffix_cone_mask) == 0u &&
            cst_suffix_converged != 0u &&
            six_guard_clean != 0u) ? 1u : 0u;
#endif
}

static uint32_t compute_culprit_span_edit_start(
    uint32_t prefix_char_len,
    uint32_t utf8_extra_bytes)
{
#ifdef MUTANT_CHAR_OFFSET_UTF8_SKEW
    (void)utf8_extra_bytes;
    return prefix_char_len;
#else
    return prefix_char_len + utf8_extra_bytes;
#endif
}

static uint64_t pack_provenance_60(uint32_t epoch12, uint32_t cut16, uint32_t risk32)
{
    return (((uint64_t)(epoch12 & 0xFFFu)) << 48u) |
           (((uint64_t)(cut16 & 0xFFFFu)) << 32u) |
           ((uint64_t)risk32);
}

static uint32_t ascent_admit_conformal_fact_in_epoch(
    uint64_t prov60,
    uint32_t active_lineage_epoch)
{
#ifdef MUTANT_STALE_EPOCH_CULPRIT_RESURRECTION
    (void)prov60;
    (void)active_lineage_epoch;
    return 1u;
#else
    uint32_t fact_ep = (uint32_t)((prov60 >> 48u) & 0xFFFu);
    return (fact_ep == (active_lineage_epoch & 0xFFFu)) ? 1u : 0u;
#endif
}

static int32_t wy_fold_first_lemma_conv_out(
    int32_t saved_tap0,
    int32_t dirty_tap0,
    int32_t lemma_x0)
{
#ifdef MUTANT_GDN_ONLY_WY_FOLD_CONV_LEAK
    (void)saved_tap0;
    return 2 * lemma_x0 + dirty_tap0;
#else
    (void)dirty_tap0;
    return 2 * lemma_x0 + saved_tap0;
#endif
}

static uint32_t govern_double_barrier_think_close(
    uint32_t risk_lcb_milli,
    uint32_t tau_cert_milli,
    uint32_t triple_barrier_ok)
{
#ifdef MUTANT_SINGLE_BARRIER_DOGMATIC_CLOSE
    (void)risk_lcb_milli;
    (void)tau_cert_milli;
    return (triple_barrier_ok != 0u) ? 1u : 0u;
#else
    return (risk_lcb_milli <= tau_cert_milli && triple_barrier_ok != 0u) ? 1u : 0u;
#endif
}

/* 9-Gate Cross-Model (`4B -> 26B`) Certified Lemma Capsule Firewall:
 *   0u = RejectedFailClosed
 *   1u = TieReanchorAuditRequired (`0 <= margin_milli <= 2 * eps_hw_milli`)
 *   2u = ZeroReReasoningAdmitted (`margin_milli > 2 * eps_hw_milli`)
 */
static uint32_t verify_cross_model_lemma_capsule_c11(
    uint32_t byte_size,
    uint32_t ib_bits,
    uint32_t mac_and_spec_ok,
    uint32_t epoch_match,
    uint32_t witness_and_no_ood,
    uint32_t target_risk_milli,
    uint32_t tau_cert_milli,
    int32_t  margin_milli,
    int32_t  eps_hw_milli)
{
#ifdef MUTANT_CAPSULE_EXCEEDS_2KB_OR_IB_CEILING
    (void)byte_size;
    (void)ib_bits;
    if (mac_and_spec_ok == 0u || epoch_match == 0u || witness_and_no_ood == 0u ||
        target_risk_milli > tau_cert_milli || margin_milli < 0) {
        return 0u;
    }
#else
    if (byte_size == 0u || byte_size > CAPSULE_MAX_BYTES ||
        ib_bits > CAPSULE_MAX_IB_BITS ||
        mac_and_spec_ok == 0u || epoch_match == 0u || witness_and_no_ood == 0u ||
        target_risk_milli > tau_cert_milli || margin_milli < 0) {
        return 0u;
    }
#endif

#ifdef MUTANT_TIER_C_TIE_BAND_SILENT_BYPASS
    (void)eps_hw_milli;
    return 2u;
#else
    if (margin_milli <= (2 * eps_hw_milli)) {
        return 1u;
    }
    return 2u;
#endif
}

#endif /* THOUGHT_GRAPH_ASCEND_MODELS_H */
