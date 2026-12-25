/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Domain models (sections 7-11) for `thought-graph-ast-super32-ascend-c11`:
 *   - Epistemic decode transducer, A/B PackStore hydration, coalesced batch verify
 *   - Two-tier WY/CoW slab, FWHT shared pool guard, 120Hz VSync frame bank
 *   - Super-Byzantine cross-silicon admission & epoch-fenced CRDT join
 *   - Unified four-tier orchestrator & L0 autonomy firewall
 *   - Zero-copy CXL 3.0 & RoCEv2 credit-gated capsule descriptor ring
 */
#ifndef EPISTEMIC_FABRIC_MODELS_H
#define EPISTEMIC_FABRIC_MODELS_H

#include <stdint.h>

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

#endif /* EPISTEMIC_FABRIC_MODELS_H */
