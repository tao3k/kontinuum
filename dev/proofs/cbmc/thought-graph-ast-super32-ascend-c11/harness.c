/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC_FLAGS: --bounds-check --signed-overflow-check --unsigned-overflow-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_VSA_MEAN_POOL_DROPS_NEEDLE MUTANT_ASCEND_WAKE_CUBE_BELOW_KNEE MUTANT_ASCEND_SAME_UB_BANK_RACE MUTANT_BELOW_WAKEUP_KNEE_CUBE_JOULE_WASTE MUTANT_THOUGHT_AST_OVERLAPPING_CONE_SPLICE MUTANT_ONE_HOP_LINEAGE_LEAK MUTANT_CHAR_OFFSET_UTF8_SKEW MUTANT_STALE_EPOCH_CULPRIT_RESURRECTION MUTANT_GDN_ONLY_WY_FOLD_CONV_LEAK MUTANT_SINGLE_BARRIER_DOGMATIC_CLOSE MUTANT_CAPSULE_EXCEEDS_2KB_OR_IB_CEILING MUTANT_TIER_C_TIE_BAND_SILENT_BYPASS MUTANT_TRANSDUCER_MID_TOKEN_PARSE_OR_WARM_WAVE_LEAK MUTANT_AB_PACKSTORE_NO_CRC_FALLBACK MUTANT_SPEC_BATCH_UNCOALESCED_OR_TAINT_LEAK MUTANT_VSYNC_BG_STEALS_FG_OR_ARENA_OVERFLOW MUTANT_TIER1_RANK16_OVERFLOW_WITHOUT_COW MUTANT_FWHT_WIDEN_RADIUS_OR_INTENT_OPEN_BYPASS MUTANT_BYZANTINE_TRUST_SYBIL_MAJORITY_VOTES MUTANT_BYZANTINE_NAIVE_BITHASH_FALSE_SLASH_HONEST_FP16 MUTANT_BYZANTINE_UNCLAMPED_VERIFY_DDOS_OR_STALE_CRDT_JOIN MUTANT_E2E_SPECULATIVE_TRIM_MUTATES_SPAN_ORACLE MUTANT_E2E_BYPASS_AUTONOMY_FIREWALL_OR_EPOCH_CONE_FENCE MUTANT_E2E_SPIN_LEAK_OR_INTERMEDIATE_LMHEAD_SYNC MUTANT_CXL_RDMA_TORN_PHASE_OR_UNCREDITED_RNR_OVERRUN MUTANT_CXL_RDMA_REPLAY_OR_BURN_LEASE_BYPASS MUTANT_CXL_RDMA_POST_CLOSE_UAF_OR_ORPHAN_LEAK
 *
 * Bit-Precise C11 Symbolic Proof Harness (`thought-graph-ast-super32-ascend-c11`):
 *   1. Super32 Outward-Interval Exactness vs VSA Block Mean-Pool False Negatives.
 *   2. Ascend DaVinci `J/VCA` Wakeup-Amortized Vector-vs-Cube Router & 2-Bank Ping-Pong UB (`152 KiB <= 256 KiB`).
 *   3. `ThoughtGraphAST x gerbil-parser` Bi-Directional Incremental CST `R0` Culprit-Only Repair
 *      with Multi-Hop Transitive DAG Lineage (`graph-query-lineage?` vs 1-Hop `memq` Leak).
 *   4. Multi-Byte UTF-8 `[syntax-node-start, syntax-node-end)` `SpanEdit` Exactness vs
 *      Character-Offset Skew & `fold-graph <-> ASCENT` 60-Bit Epoch-Fenced CEGAR Non-Resurrection.
 *   5. Ternary `WY-Fold` `Short-Conv1D` Ring Restoration & Double-Barrier `think-trap` Gate.
 *   6. Cross-Model (`4B -> 26B`) `<= 2 KB` (`<= 2048 B`, `<= 1024` IB bits) Certified Lemma Capsule
 *      & Tier-C Cross-Silicon `2 * eps_hw` Margin-Witness Firewall (`bts6b`).
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);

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

static void step_epistemic_decode_transducer_c11(
    uint32_t warm_mount_mode,
    uint32_t clause_delta,
    uint32_t frame_closed,
    uint32_t *out_think_waves,
    uint32_t *out_parse_invocations)
{
#ifdef MUTANT_TRANSDUCER_MID_TOKEN_PARSE_OR_WARM_WAVE_LEAK
    (void)warm_mount_mode;
    (void)clause_delta;
    (void)frame_closed;
    *out_think_waves = 2u;
    *out_parse_invocations = 1u;
#else
    if (warm_mount_mode == 2u) {
        *out_think_waves = 0u;
        *out_parse_invocations = 0u;
        return;
    }
    *out_think_waves = 1u;
    *out_parse_invocations = (clause_delta > 0u || frame_closed != 0u) ? 1u : 0u;
#endif
}

static uint32_t hydrate_ab_packstore_superblock_c11(
    uint32_t newest_gen,
    uint32_t newest_crc_ok,
    uint32_t prev_crc_ok,
    uint32_t firewall_9gate_ok,
    uint32_t *out_slot_parity)
{
    if (newest_gen < 2u || firewall_9gate_ok == 0u) {
        *out_slot_parity = 0u;
        return 0u;
    }
#ifdef MUTANT_AB_PACKSTORE_NO_CRC_FALLBACK
    (void)newest_crc_ok;
    (void)prev_crc_ok;
    *out_slot_parity = newest_gen & 1u;
    return newest_gen;
#else
    if (newest_crc_ok != 0u) {
        *out_slot_parity = newest_gen & 1u;
        return newest_gen;
    }
    if (prev_crc_ok != 0u) {
        uint32_t fallback_gen = newest_gen - 1u;
        *out_slot_parity = fallback_gen & 1u;
        return fallback_gen;
    }
    *out_slot_parity = 0u;
    return 0u;
#endif
}

static void schedule_coalesced_speculative_verify_batch_c11(
    uint32_t n_clear,
    uint32_t n_tie,
    uint32_t n_rejected,
    uint32_t *out_target_verify_waves,
    uint32_t *out_tainted_kv_touches,
    uint32_t *out_tie_eff_q_rows)
{
    (void)n_clear;
#ifdef MUTANT_SPEC_BATCH_UNCOALESCED_OR_TAINT_LEAK
    *out_target_verify_waves = n_tie;
    *out_tainted_kv_touches  = n_rejected;
    *out_tie_eff_q_rows      = 16u * n_tie;
#else
    (void)n_rejected;
    *out_target_verify_waves = (n_tie > 0u) ? 1u : 0u;
    *out_tainted_kv_touches  = 0u;
    *out_tie_eff_q_rows      = 16u * n_tie;
#endif
}

static void step_two_tier_wy_cow_slab_c11(
    uint32_t explore_depth,
    uint32_t *out_tier1_slc_kib,
    uint32_t *out_cow_scratch_kib)
{
#ifdef MUTANT_TIER1_RANK16_OVERFLOW_WITHOUT_COW
    *out_tier1_slc_kib   = 15360u + explore_depth * 512u;
    *out_cow_scratch_kib = 0u;
#else
    uint32_t eff_rank    = (explore_depth <= 16u) ? explore_depth : 16u;
    *out_tier1_slc_kib   = 15360u + eff_rank * 512u;
    *out_cow_scratch_kib = (explore_depth <= 16u) ? 0u : (explore_depth - 16u) * 64u;
#endif
}

static void step_fwht_shared_pool_guard_c11(
    uint32_t cur_radius,
    uint32_t counterexample_delta,
    uint32_t fwht_dist,
    uint32_t spec_complete,
    uint32_t *out_next_radius,
    uint32_t *out_silent_commit)
{
#ifdef MUTANT_FWHT_WIDEN_RADIUS_OR_INTENT_OPEN_BYPASS
    (void)counterexample_delta;
    (void)spec_complete;
    *out_next_radius   = cur_radius + 4u;
    *out_silent_commit = (fwht_dist <= *out_next_radius) ? 1u : 0u;
#else
    uint32_t clamped_r = (cur_radius <= 16u) ? cur_radius : 16u;
    uint32_t target_r  = (counterexample_delta > 0u) ? (counterexample_delta - 1u) : clamped_r;
    uint32_t next_r    = (target_r < clamped_r) ? target_r : clamped_r;
    *out_next_radius   = next_r;
    *out_silent_commit = (spec_complete != 0u && fwht_dist <= next_r) ? 1u : 0u;
#endif
}

static void schedule_vsync_120hz_frame_bank_c11(
    uint32_t fg_req_us,
    uint32_t bg_req_us,
    uint32_t fg_waiting,
    uint32_t host_pressure,
    uint32_t *out_fg_grant_us,
    uint32_t *out_bg_grant_us,
    uint32_t *out_ui_headroom_us)
{
    uint32_t fg_clamped = (fg_req_us == 0u) ? 0u :
                          ((fg_req_us < 800u) ? 800u : ((fg_req_us > 1500u) ? 1500u : fg_req_us));
    *out_fg_grant_us = fg_clamped;
#ifdef MUTANT_VSYNC_BG_STEALS_FG_OR_ARENA_OVERFLOW
    (void)fg_waiting;
    (void)host_pressure;
    *out_bg_grant_us    = bg_req_us;
    *out_ui_headroom_us = (8333u > (fg_clamped + bg_req_us)) ? (8333u - (fg_clamped + bg_req_us)) : 0u;
#else
    uint32_t rem_bank = (4000u > fg_clamped) ? (4000u - fg_clamped) : 0u;
    uint32_t bg_cap   = (rem_bank < 1500u) ? rem_bank : 1500u;
    uint32_t bg_grant = (fg_waiting != 0u || host_pressure != 0u) ? 0u :
                        ((bg_req_us < bg_cap) ? bg_req_us : bg_cap);
    *out_bg_grant_us    = bg_grant;
    *out_ui_headroom_us = 8333u - (fg_clamped + bg_grant);
#endif
}

static uint32_t admit_super_byzantine_cross_silicon_c11(
    uint32_t peer_votes,
    uint32_t local_proof_ok,
    uint32_t cap_confined,
    uint32_t pkt_epoch,
    uint32_t min_rev_epoch,
    uint32_t drift_milli,
    uint32_t two_eps_hw,
    int32_t  margin_milli,
    uint32_t cur_verify_us,
    uint32_t cost_us,
    uint32_t *out_next_verify_us,
    uint32_t *out_slashed)
{
#ifdef MUTANT_BYZANTINE_UNCLAMPED_VERIFY_DDOS_OR_STALE_CRDT_JOIN
    *out_next_verify_us = cur_verify_us + cost_us;
#else
    if ((cur_verify_us + cost_us) > 500u) {
        *out_next_verify_us = 500u;
        *out_slashed = 0u;
        return 0u;
    }
    *out_next_verify_us = cur_verify_us + cost_us;
#endif

#ifdef MUTANT_BYZANTINE_TRUST_SYBIL_MAJORITY_VOTES
    if (peer_votes >= 100u) {
        *out_slashed = 0u;
        return 2u;
    }
#else
    (void)peer_votes;
#endif

    if (cap_confined == 0u || pkt_epoch < min_rev_epoch) {
        *out_slashed = 0u;
        return 0u;
    }

#ifdef MUTANT_BYZANTINE_NAIVE_BITHASH_FALSE_SLASH_HONEST_FP16
    if (local_proof_ok == 0u || drift_milli > 0u || margin_milli < 0) {
        *out_slashed = 1u;
        return 0u;
    }
#else
    if (local_proof_ok == 0u || drift_milli > two_eps_hw || margin_milli < 0) {
        *out_slashed = 1u;
        return 0u;
    }
#endif
    *out_slashed = 0u;
    return (margin_milli > (int32_t)two_eps_hw) ? 2u : 1u;
}

static uint32_t crdt_join_epoch_fenced_u32(
    uint32_t dst_bits,
    uint32_t src_bits,
    uint32_t dst_epoch,
    uint32_t src_epoch,
    uint32_t *out_joined)
{
#ifdef MUTANT_BYZANTINE_UNCLAMPED_VERIFY_DDOS_OR_STALE_CRDT_JOIN
    (void)dst_epoch;
    (void)src_epoch;
    *out_joined = dst_bits | src_bits;
    return 1u;
#else
    if (src_epoch < dst_epoch) {
        *out_joined = dst_bits;
        return 0u;
    }
    *out_joined = dst_bits | src_bits;
    return 1u;
#endif
}

static void step_unified_four_tier_orchestrator_c11(
    uint32_t committed_emitted,
    uint32_t query_emitted,
    uint32_t is_last_sync_chunk,
    uint32_t r1_short_circuited,
    uint32_t bifurcation_waves,
    uint32_t spin_tail_waves,
    uint32_t *out_oracle_pos,
    uint32_t *out_run_lmhead,
    uint32_t *out_l3_waves)
{
#ifdef MUTANT_E2E_SPECULATIVE_TRIM_MUTATES_SPAN_ORACLE
    *out_oracle_pos = (query_emitted > committed_emitted) ? (committed_emitted + 1u) : committed_emitted;
#else
    (void)query_emitted;
    *out_oracle_pos = committed_emitted;
#endif

#ifdef MUTANT_E2E_SPIN_LEAK_OR_INTERMEDIATE_LMHEAD_SYNC
    (void)is_last_sync_chunk;
    (void)r1_short_circuited;
    *out_run_lmhead = 1u;
    *out_l3_waves   = bifurcation_waves + spin_tail_waves;
#else
    *out_run_lmhead = (is_last_sync_chunk != 0u) ? 1u : 0u;
    *out_l3_waves   = (r1_short_circuited != 0u) ? bifurcation_waves : (bifurcation_waves + spin_tail_waves);
#endif
}

static uint32_t step_e2e_lifecycle_tier_l0_admit_c11(
    uint32_t spec_complete,
    uint32_t pkt_epoch,
    uint32_t active_mesh_epoch,
    uint32_t cone_mask,
    uint32_t revoked_cone_mask)
{
#ifdef MUTANT_E2E_BYPASS_AUTONOMY_FIREWALL_OR_EPOCH_CONE_FENCE
    (void)spec_complete;
    (void)pkt_epoch;
    (void)active_mesh_epoch;
    (void)cone_mask;
    (void)revoked_cone_mask;
    return 1u;
#else
    if (spec_complete == 0u || pkt_epoch != active_mesh_epoch ||
        (cone_mask & revoked_cone_mask) != 0u) {
        return 0u;
    }
    return 1u;
#endif
}

static uint32_t cxl_rdma_expected_phase_u32(uint32_t seq_cursor, uint32_t log2_cap)
{
    return (((seq_cursor >> log2_cap) & 1u) ^ 1u);
}

static uint32_t step_cxl_rdma_tx_credit_gate_c11(
    uint32_t ring_closed,
    uint32_t rq_credits_left,
    uint32_t *out_next_credits,
    uint32_t *out_rnr_overrun)
{
#ifdef MUTANT_CXL_RDMA_POST_CLOSE_UAF_OR_ORPHAN_LEAK
    (void)ring_closed;
#else
    if (ring_closed != 0u) {
        *out_next_credits = rq_credits_left;
        *out_rnr_overrun  = 0u;
        return 0u;
    }
#endif

#ifdef MUTANT_CXL_RDMA_TORN_PHASE_OR_UNCREDITED_RNR_OVERRUN
    *out_next_credits = (rq_credits_left > 0u) ? (rq_credits_left - 1u) : 0u;
    *out_rnr_overrun  = (rq_credits_left == 0u) ? 1u : 0u;
    return 1u;
#else
    if (rq_credits_left == 0u) {
        *out_next_credits = 0u;
        *out_rnr_overrun  = 0u;
        return 0u;
    }
    *out_next_credits = rq_credits_left - 1u;
    *out_rnr_overrun  = 0u;
    return 1u;
#endif
}

static uint32_t admit_cxl_rdma_rx_zero_copy_c11(
    uint32_t ring_closed,
    uint32_t actual_phase,
    uint32_t expected_phase,
    uint32_t crc32c_ok,
    uint32_t hkdf_mac_ok,
    uint32_t replay_seen,
    uint32_t burn_spent,
    uint32_t step_cost,
    uint32_t burn_limit)
{
#ifndef MUTANT_CXL_RDMA_POST_CLOSE_UAF_OR_ORPHAN_LEAK
    if (ring_closed != 0u) {
        return 0u;
    }
#else
    (void)ring_closed;
#endif

#ifdef MUTANT_CXL_RDMA_TORN_PHASE_OR_UNCREDITED_RNR_OVERRUN
    (void)actual_phase;
    (void)expected_phase;
#else
    if (actual_phase != expected_phase) {
        return 0u;
    }
#endif

    if (crc32c_ok == 0u || hkdf_mac_ok == 0u) {
        return 0u;
    }

#ifdef MUTANT_CXL_RDMA_REPLAY_OR_BURN_LEASE_BYPASS
    (void)replay_seen;
    (void)burn_spent;
    (void)step_cost;
    (void)burn_limit;
    return 1u;
#else
    if (replay_seen != 0u || (burn_spent + step_cost) > burn_limit) {
        return 0u;
    }
    return 1u;
#endif
}

static uint32_t quiesce_cxl_rdma_ring_close_c11(uint32_t in_flight_slots)
{
#ifdef MUTANT_CXL_RDMA_POST_CLOSE_UAF_OR_ORPHAN_LEAK
    return in_flight_slots;
#else
    (void)in_flight_slots;
    return 0u;
#endif
}

int main(void) {
    /* 1. Super32 Zero-False-Negative Interval Bound (4-bit masked for <0.5s SAT) */
    int32_t q0  = (int32_t)(nondet_u32() & 7u) - 3;
    int32_t q1  = (int32_t)(nondet_u32() & 7u) - 3;
    int32_t ka0 = (int32_t)(nondet_u32() & 15u) - 7;
    int32_t ka1 = (int32_t)(nondet_u32() & 15u) - 7;
    int32_t kb0 = (int32_t)(nondet_u32() & 15u) - 7;
    int32_t kb1 = (int32_t)(nondet_u32() & 15u) - 7;
    int32_t dot_a = q0 * ka0 + q1 * ka1;
    int32_t dot_b = q0 * kb0 + q1 * kb1;
    int32_t ub    = score_block_upper_bound_2d(q0, q1, ka0, ka1, kb0, kb1);
    assert(ub >= dot_a);
    assert(ub >= dot_b);

    /* 2. Ascend DaVinci Asymmetric `J/VCA` Wakeup-Amortized Knee & Ping-Pong UB (`152 <= 256 KiB`) */
    uint32_t eff_q   = nondet_u32();
    uint32_t n_surv  = nondet_u32();
    uint32_t stg     = nondet_u32();
    uint32_t tcap_mw = nondet_u32();
    uint32_t e_cub   = (nondet_u32() & 511u) + 1u;
    uint32_t e_vec   = (nondet_u32() & 511u) + 1u;
    uint32_t t_cub   = (nondet_u32() & 127u) + 1u;
    uint32_t t_vec   = (nondet_u32() & 127u) + 1u;
    if (eff_q >= 1u && eff_q <= 128u && n_surv >= 1u && n_surv <= 256u && tcap_mw <= 35000u) {
        uint32_t cb = 0u, vb = 0u, pt16 = 0u, ub_kib = 0u;
        uint32_t route = route_ascend_davinci_attn_wave(
            eff_q, n_surv, stg, tcap_mw, e_cub, e_vec, t_cub, t_vec,
            &cb, &vb, &pt16, &ub_kib);
        if (route != 0u) {
            assert(cb != vb);
            assert(ub_kib == 152u);
            assert(ub_kib <= ASCEND_UB_MAX_KIB);
            assert(pt16 * 16u >= n_surv * 32u);
            if (route == 2u) {
                assert(eff_q >= ASCEND_CUBE_KNEE_ROWS);
                assert(tcap_mw >= ASCEND_CUBE_POWER_MW);
                assert(e_cub < e_vec);
                assert(t_cub < t_vec);
            } else {
                assert(tcap_mw >= ASCEND_VEC_POWER_MW);
            }
        }
    }

    /* 3. ThoughtGraphAST Bi-Directional `R0` + Multi-Hop Transitive DAG Lineage Isolation */
    uint32_t dag_adj[4];
    dag_adj[0] = (nondet_u32() & 0xEu);
    dag_adj[1] = (nondet_u32() & 0xCu);
    dag_adj[2] = (nondet_u32() & 0x8u);
    dag_adj[3] = 0u;
    uint32_t c_idx  = nondet_u32() & 3u;
    uint32_t s_idx  = nondet_u32() & 3u;
    uint32_t c_mask = nondet_u32() & 0xFFu;
    uint32_t s_mask = nondet_u32() & 0xFFu;
    uint32_t conv   = nondet_u32() & 1u;
    uint32_t g6     = nondet_u32() & 1u;
    uint32_t true_cone = compute_dag_transitive_cone_4(dag_adj, c_idx);
    if (can_r0_preserve_suffix_thought_hole(
            dag_adj, c_idx, s_idx, c_mask, s_mask, conv, g6) != 0u) {
        assert((true_cone & (1u << s_idx)) == 0u);
        assert((c_mask & s_mask) == 0u);
        assert(conv != 0u);
        assert(g6 != 0u);
    }

    /* 4A. UTF-8 Multi-Byte `SpanEdit` Exactness vs Character-Offset Skew */
    uint32_t pfx_chars  = (nondet_u32() & 63u) + 8u;
    uint32_t utf8_extra = (nondet_u32() & 31u) + 1u;
    uint32_t pfx_bytes  = pfx_chars + utf8_extra;
    uint32_t edit_start = compute_culprit_span_edit_start(pfx_chars, utf8_extra);
    assert(edit_start == pfx_bytes);

    /* 4B. `fold-graph <-> ASCENT` 60-Bit Unboxed Provenance & Epoch-Fenced CEGAR */
    uint32_t ep_old   = (nondet_u32() & 0xFFEu) + 1u;
    uint32_t ep_new   = ep_old + 1u;
    uint32_t cut_byte = nondet_u32() & 0xFFFFu;
    uint32_t risk_m   = (nondet_u32() & 0xFFFFu) + 120u;
    uint64_t stale_p  = pack_provenance_60(ep_old, cut_byte, risk_m);
    uint64_t fresh_p  = pack_provenance_60(ep_new, cut_byte, 15u);
    assert(stale_p < (1ULL << 60u));
    assert(fresh_p < (1ULL << 60u));
    assert(ascent_admit_conformal_fact_in_epoch(stale_p, ep_new) == 0u);
    assert(ascent_admit_conformal_fact_in_epoch(fresh_p, ep_new) == 1u);

    /* 5A. Ternary `WY-Fold` `Short-Conv1D` Ring Restoration (`0` Seam Leak vs `rb2b`) */
    int32_t saved_tap = (int32_t)(nondet_u32() & 15u);
    int32_t dirty_tap = saved_tap + (int32_t)((nondet_u32() & 15u) + 1u);
    int32_t lemma_x0  = (int32_t)(nondet_u32() & 15u);
    int32_t clean_ref = 2 * lemma_x0 + saved_tap;
    assert(wy_fold_first_lemma_conv_out(saved_tap, dirty_tap, lemma_x0) == clean_ref);

    /* 5B. Double-Barrier `think-trap` + `ASCENT` Conformal Short-Circuit Gate */
    uint32_t r_lcb = nondet_u32() & 255u;
    uint32_t tb_ok = nondet_u32() & 1u;
    if (govern_double_barrier_think_close(r_lcb, 105u, tb_ok) != 0u) {
        assert(r_lcb <= 105u);
        assert(tb_ok != 0u);
    }

    /* 6. Cross-Model (`4B -> 26B`) `<= 2 KB` Certified Lemma Capsule & Tier-C `2 * eps_hw` Gate */
    uint32_t cap_bytes = nondet_u32() & 4095u;
    uint32_t cap_ib    = nondet_u32() & 2047u;
    uint32_t mac_ok    = nondet_u32() & 1u;
    uint32_t ep_ok     = nondet_u32() & 1u;
    uint32_t wit_ok    = nondet_u32() & 1u;
    uint32_t cap_risk  = nondet_u32() & 255u;
    int32_t  cap_mrg   = (int32_t)(nondet_u32() & 127u) - 16;
    int32_t  eps_hw    = (int32_t)(nondet_u32() & 31u);
    uint32_t cap_mode  = verify_cross_model_lemma_capsule_c11(
        cap_bytes, cap_ib, mac_ok, ep_ok, wit_ok, cap_risk, 105u, cap_mrg, eps_hw);
    if (cap_mode != 0u) {
        assert(cap_bytes >= 1u && cap_bytes <= CAPSULE_MAX_BYTES);
        assert(cap_ib <= CAPSULE_MAX_IB_BITS);
        assert(mac_ok != 0u && ep_ok != 0u && wit_ok != 0u);
        assert(cap_risk <= 105u);
        assert(cap_mrg >= 0);
        if (cap_mode == 2u) {
            assert(cap_mrg > (2 * eps_hw));
        } else {
            assert(cap_mrg <= (2 * eps_hw));
        }
    }

    /* 7A. Per-Step Non-Blocking Epistemic Decode Transducer (bts7a) */
    uint32_t w_mode = nondet_u32() & 3u;
    uint32_t c_dlt  = nondet_u32() & 1u;
    uint32_t f_cls  = nondet_u32() & 1u;
    uint32_t tw = 0u, pi = 0u;
    step_epistemic_decode_transducer_c11(w_mode, c_dlt, f_cls, &tw, &pi);
    if (w_mode == 2u) {
        assert(tw == 0u);
        assert(pi == 0u);
    } else if (c_dlt == 0u && f_cls == 0u) {
        assert(pi == 0u);
    }

    /* 7B. Crash-Atomic Alternating A/B Superblock PackStore CRC32C Fallback (bts7b) */
    uint32_t n_gen  = (nondet_u32() & 63u) + 2u;
    uint32_t n_crc  = nondet_u32() & 1u;
    uint32_t p_crc  = nondet_u32() & 1u;
    uint32_t fw9_ok = nondet_u32() & 1u;
    uint32_t parity = 0u;
    uint32_t h_gen  = hydrate_ab_packstore_superblock_c11(n_gen, n_crc, p_crc, fw9_ok, &parity);
    if (h_gen != 0u) {
        assert(fw9_ok != 0u);
        assert((n_gen & 1u) != ((n_gen - 1u) & 1u));
        if (n_crc != 0u) {
            assert(h_gen == n_gen);
            assert(parity == (n_gen & 1u));
        } else {
            assert(p_crc != 0u);
            assert(h_gen == (n_gen - 1u));
            assert(parity == ((n_gen - 1u) & 1u));
        }
    }

    /* 7C. Coalesced 4B -> 26B Epistemic Speculative Draft-Verify Batch Scheduler (bts7c) */
    uint32_t b_clr = (nondet_u32() & 7u) + 1u;
    uint32_t b_tie = nondet_u32() & 7u;
    uint32_t b_rej = nondet_u32() & 7u;
    uint32_t vw = 0u, tkv = 0u, teff = 0u;
    schedule_coalesced_speculative_verify_batch_c11(b_clr, b_tie, b_rej, &vw, &tkv, &teff);
    assert(tkv == 0u);
    assert(vw <= 1u);
    if (b_tie == 0u) {
        assert(vw == 0u);
    } else {
        assert(vw == 1u);
        assert(teff >= ASCEND_CUBE_KNEE_ROWS);
    }

    /* 8A. Two-Tier `WY-Delta` (`d <= 16`) -> `CoW Scratch Slab` (`d > 16`) (`bts8a`) */
    uint32_t exp_d = nondet_u32() & 63u;
    uint32_t slc_kib = 0u, cow_kib = 0u;
    step_two_tier_wy_cow_slab_c11(exp_d, &slc_kib, &cow_kib);
    assert(slc_kib <= 24576u);
    if (exp_d > 16u) {
        assert(cow_kib >= 64u);
    } else {
        assert(cow_kib == 0u);
    }

    /* 8B. 5-Lane FWHT Shared Capsule Dual-Anchor Shrink & Autonomy Firewall (`bts8b`) */
    uint32_t cur_r  = nondet_u32() & 15u;
    uint32_t cx_dlt = nondet_u32() & 15u;
    uint32_t f_dist = nondet_u32() & 31u;
    uint32_t sp_cmp = nondet_u32() & 1u;
    uint32_t nxt_r = 0u, s_cmt = 0u;
    step_fwht_shared_pool_guard_c11(cur_r, cx_dlt, f_dist, sp_cmp, &nxt_r, &s_cmt);
    assert(nxt_r <= cur_r);
    assert(nxt_r <= 16u);
    if (cx_dlt > 0u) {
        assert(nxt_r < cx_dlt);
    }
    if (sp_cmp == 0u) {
        assert(s_cmt == 0u);
    }

    /* 8C. 120Hz `FrameQuantumBank` Preemptive Foreground/Background Isolation (`bts8c`) */
    uint32_t fg_req = nondet_u32() & 2047u;
    uint32_t bg_req = (nondet_u32() & 2047u) + 500u;
    uint32_t fg_wt  = nondet_u32() & 1u;
    uint32_t h_prs  = nondet_u32() & 1u;
    uint32_t fg_g = 0u, bg_g = 0u, ui_hr = 0u;
    schedule_vsync_120hz_frame_bank_c11(fg_req, bg_req, fg_wt, h_prs, &fg_g, &bg_g, &ui_hr);
    assert(fg_g + bg_g <= 4000u);
    assert(ui_hr >= 4333u);
    if (fg_wt != 0u || h_prs != 0u) {
        assert(bg_g == 0u);
    }

    /* 9A & 9B. Super-Byzantine Zero-Vote Gossip, 500us Anti-DoS & Cross-Silicon Tier-C Non-Slashing */
    uint32_t p_votes = (nondet_u32() & 1023u);
    uint32_t prf_ok  = nondet_u32() & 1u;
    uint32_t cap_ok  = nondet_u32() & 1u;
    uint32_t pkt_ep  = (nondet_u32() & 7u) + 1u;
    uint32_t min_ep  = (nondet_u32() & 7u) + 1u;
    uint32_t drf_m   = nondet_u32() & 63u;
    uint32_t two_ep  = 24u;
    int32_t  mrg_m   = (int32_t)(nondet_u32() & 63u) - 8;
    uint32_t cur_vf  = nondet_u32() & 511u;
    uint32_t cst_vf  = (nondet_u32() & 63u) + 1u;
    if (cur_vf <= 500u) {
        uint32_t nxt_vf = 0u, slashed = 0u;
        uint32_t adm = admit_super_byzantine_cross_silicon_c11(
            p_votes, prf_ok, cap_ok, pkt_ep, min_ep, drf_m, two_ep, mrg_m,
            cur_vf, cst_vf, &nxt_vf, &slashed);
        assert(nxt_vf <= 500u);
        assert((8333u - (1200u + nxt_vf)) >= 4333u);
        if (adm != 0u) {
            assert(prf_ok != 0u && cap_ok != 0u && pkt_ep >= min_ep);
            assert(drf_m <= two_ep && mrg_m >= 0);
        }
        /* Honest cross-silicon FP16 reduction drift (1..24) MUST NEVER be falsely slashed! */
        if ((cur_vf + cst_vf) <= 500u && prf_ok != 0u && cap_ok != 0u &&
            pkt_ep >= min_ep && drf_m <= two_ep && mrg_m >= 0) {
            assert(slashed == 0u);
            assert(adm == 1u || adm == 2u);
        }
    }

    /* 9C. Zero-Consensus CRDT Bitset Join Semilattice & 44-Bit Revocation Epoch Fence */
    uint32_t b_a = nondet_u32();
    uint32_t b_b = nondet_u32();
    uint32_t b_c = nondet_u32();
    assert((b_a | b_b) == (b_b | b_a));
    assert(((b_a | b_b) | b_c) == (b_a | (b_b | b_c)));
    assert((b_a | b_a) == b_a);
    uint32_t j_out = 0u;
    uint32_t j_ok  = crdt_join_epoch_fenced_u32(b_a, b_b, 3u, 2u, &j_out);
    assert(j_ok == 0u);
    assert(j_out == b_a);

    /* 10A & 10C. Unified Four-Tier `EpistemicDecodeOrchestrator.` Lookahead Purity, Lazy Sync & Spin Excision */
    uint32_t c_em   = (nondet_u32() & 127u) + 1u;
    uint32_t q_em   = c_em + (nondet_u32() & 7u);
    uint32_t last_c = nondet_u32() & 1u;
    uint32_t r1_sc  = nondet_u32() & 1u;
    uint32_t bif_w  = (nondet_u32() & 63u) + 8u;
    uint32_t spn_w  = (nondet_u32() & 255u) + 16u;
    uint32_t o_pos = 0u, run_lm = 0u, l3_w = 0u;
    step_unified_four_tier_orchestrator_c11(
        c_em, q_em, last_c, r1_sc, bif_w, spn_w, &o_pos, &run_lm, &l3_w);
    assert(o_pos == c_em);
    if (last_c == 0u) {
        assert(run_lm == 0u);
    } else {
        assert(run_lm == 1u);
    }
    if (r1_sc != 0u) {
        assert(l3_w == bif_w);
        assert(l3_w < (bif_w + spn_w));
    }

    /* 10B. End-to-End Tier-L0 Autonomy Firewall & Coupled 44-Bit Epoch + FWHT Cone Revocation Fence */
    uint32_t e2e_sc  = nondet_u32() & 1u;
    uint32_t p_ep2   = (nondet_u32() & 7u) + 1u;
    uint32_t act_ep2 = (nondet_u32() & 7u) + 1u;
    uint32_t c_msk2  = (nondet_u32() & 15u) + 1u;
    uint32_t r_msk2  = nondet_u32() & 15u;
    uint32_t l0_ok2  = step_e2e_lifecycle_tier_l0_admit_c11(e2e_sc, p_ep2, act_ep2, c_msk2, r_msk2);
    if (l0_ok2 != 0u) {
        assert(e2e_sc != 0u);
        assert(p_ep2 == act_ep2);
        assert((c_msk2 & r_msk2) == 0u);
    }

    /* 11A..C. Zero-Copy CXL 3.0 & RoCEv2 Credit-Gated `376 B` Capsule Descriptor Ring (`bts11a..c`) */
    assert((64u + 276u + 32u + 4u) == 376u);
    assert((8u + 376u) <= (4u * 128u));
    uint32_t lg2_cap  = (nondet_u32() & 3u) + 2u;
    uint32_t r_cap    = 1u << lg2_cap;
    uint32_t seq_cur  = nondet_u32() & 1023u;
    uint32_t ph_cur   = cxl_rdma_expected_phase_u32(seq_cur, lg2_cap);
    uint32_t ph_wrap  = cxl_rdma_expected_phase_u32(seq_cur + r_cap, lg2_cap);
    assert(ph_cur != ph_wrap);
    if (seq_cur < r_cap) {
        assert(ph_cur == 1u);
    }

    uint32_t r_cls   = nondet_u32() & 1u;
    uint32_t rq_crd  = nondet_u32() & 15u;
    uint32_t nxt_crd = 0u, rnr_ovr = 0u;
    uint32_t tx_ok   = step_cxl_rdma_tx_credit_gate_c11(r_cls, rq_crd, &nxt_crd, &rnr_ovr);
    assert(rnr_ovr == 0u);
    if (tx_ok != 0u) {
        assert(r_cls == 0u);
        assert(rq_crd >= 1u);
        assert(nxt_crd == (rq_crd - 1u));
    }

    uint32_t act_ph  = nondet_u32() & 1u;
    uint32_t crc_ok2 = nondet_u32() & 1u;
    uint32_t mac_ok2 = nondet_u32() & 1u;
    uint32_t rpl_sn  = nondet_u32() & 1u;
    uint32_t b_spnt  = nondet_u32() & 31u;
    uint32_t s_cost  = (nondet_u32() & 3u) + 1u;
    uint32_t b_lim   = (nondet_u32() & 31u) + 1u;
    uint32_t rx_ok2  = admit_cxl_rdma_rx_zero_copy_c11(
        r_cls, act_ph, ph_cur, crc_ok2, mac_ok2, rpl_sn, b_spnt, s_cost, b_lim);
    if (rx_ok2 != 0u) {
        assert(r_cls == 0u);
        assert(act_ph == ph_cur);
        assert(crc_ok2 != 0u && mac_ok2 != 0u);
        assert(rpl_sn == 0u);
        assert((b_spnt + s_cost) <= b_lim);
    }

    uint32_t infl_rem = (nondet_u32() & 15u) + 1u;
    uint32_t orphans  = quiesce_cxl_rdma_ring_close_c11(infl_rem);
    assert(orphans == 0u);

    return 0;
}
