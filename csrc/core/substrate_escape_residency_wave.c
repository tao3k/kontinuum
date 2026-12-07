/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Native Closed-Loop Escape-Velocity x Autonomous Cold-Tail VPT
 * Residency x Anti-Trap Causal Firewall Actuator (`ADR-0117`, `policy_bits == 0`):
 *
 *   - Composes live Mach VM UMA headroom probe (`kont_substrate_probe_uma_headroom`),
 *     autonomous single-CB on-GPU cold-tail `Q4_K -> Q2_EMMU` migration
 *     (`kont_substrate_czw_migrate_cold_tail`), `0-ULP` Full `Q4_K` rollback
 *     (`kont_substrate_czw_restore_full_q4k`), and Context-Governed Metal 3
 *     Mega-Wave Ring (`kont_substrate_czw_execute_ring_governed`).
 *   - Zero Scheme/Gambit runtime symbols, zero environment-variable reads, zero hardcoded model names.
 */

#include "kont_emmu_escape_residency_bridge.h"

#include <stddef.h>
#include <stdint.h>
#include <string.h>

extern int32_t kont_substrate_czw_migrate_cold_tail_online(void *handle,
                                                           uint32_t n_hot_experts,
                                                           uint32_t min_hot_floor,
                                                           uint32_t audit_exact,
                                                           double *out_f64_2,
                                                           uint64_t *out_u64_3);

extern int32_t kont_substrate_czw_restore_full_q4k(void *handle);

uint32_t kont_substrate_erw_caps(void)
{
    uint32_t c = KONT_ERW_CAP_ESCAPE_COMPACT |
                 KONT_ERW_CAP_CAUSAL_FIREWALL |
                 KONT_ERW_CAP_TDP_QOS_PACING;
#if defined(__APPLE__)
    c |= KONT_ERW_CAP_AUTO_TIER_RESIDENCY | KONT_ERW_CAP_CLOSED_LOOP_WAVE;
#endif
    return c;
}

/* erw_u32_16 layout:
 *   [0]  total_task_tokens
 *   [1]  candidate_think_elide
 *   [2]  candidate_jump_fwd
 *   [3]  allow_plane_b
 *   [4]  allow_plane_a
 *   [5]  verified_milestone
 *   [6]  dred_clean
 *   [7]  draft_window
 *   [8]  firewall_quarantined
 *   [9]  auto_tier_requested
 *   [10] tier_trigger_avail_mib
 *   [11] min_hot_floor
 *   [12] override_uma_flag (0 = live Mach VM probe, 1 = use [13],[14])
 *   [13] override_avail_mib
 *   [14] override_pressure_level
 *   [15] reserve_p_cores_for_os
 *
 * out_f64_8 layout:
 *   [0] total_gpu_ms
 *   [1] wall_ms
 *   [2] raw_neural_tok_s
 *   [3] saved_act_mib
 *   [4] effective_task_tok_s
 *   [5] migration_gpu_ms
 *   [6] ram_savings_pct
 *   [7] escape_multiplier_x
 *
 * out_u32_20 layout:
 *   [0..14] forwarded from kont_substrate_czw_execute_ring_governed
 *   [15] residency_action
 *   [16] effective_audit_exact
 *   [17] think_elided_tokens
 *   [18] jump_fwd_tokens
 *   [19] residual_tokens
 */
int32_t kont_substrate_erw_execute_closed_loop(
    void *handle,
    const float *x_logical,
    const uint32_t *tokens,
    const uint32_t *req_domains,
    const uint64_t *req_policy_seals,
    const uint32_t *logical_spine_bits,
    uint32_t logical_spine_words,
    const float *logical_surprisal,
    const uint32_t *cfg_u32_34,
    const uint32_t *erw_u32_16,
    uint64_t base_epoch,
    float *y_final_out,
    double *out_f64_8,
    uint32_t *out_u32_20)
{
    if (!handle || !x_logical || !cfg_u32_34 || !erw_u32_16 ||
        !y_final_out || !out_f64_8 || !out_u32_20) {
        return -1;
    }

    memset(out_f64_8, 0, 8u * sizeof(double));
    memset(out_u32_20, 0, 20u * sizeof(uint32_t));

    uint32_t uma3[3] = {0u, 0u, 0u};
    (void)kont_substrate_probe_uma_headroom(uma3);

    const uint32_t total_task_tokens   = erw_u32_16[0];
    const uint32_t cand_think_elide    = erw_u32_16[1];
    const uint32_t cand_jump_fwd       = erw_u32_16[2];
    const uint32_t allow_plane_b       = erw_u32_16[3];
    const uint32_t allow_plane_a       = erw_u32_16[4];
    const uint32_t verified_milestone  = erw_u32_16[5];
    const uint32_t dred_clean          = erw_u32_16[6];
    const uint32_t draft_window        = erw_u32_16[7];
    const uint32_t fw_quarantined      = erw_u32_16[8];
    const uint32_t auto_tier_req       = erw_u32_16[9];
    const uint32_t tier_trigger_mib    = erw_u32_16[10];
    const uint32_t min_hot_floor       = (erw_u32_16[11] > 0u) ? erw_u32_16[11] : 4u;
    const uint32_t override_uma        = erw_u32_16[12];
    const uint32_t avail_mib           = override_uma ? erw_u32_16[13] : uma3[0];
    const uint32_t total_mib           = (uma3[1] > 0u) ? uma3[1] : 32768u;
    const uint32_t pressure_lvl        = override_uma ? erw_u32_16[14] : uma3[2];
    const uint32_t reserve_p_cores     = erw_u32_16[15];

    const uint32_t n_waves             = cfg_u32_34[0];
    const uint32_t n_banks             = cfg_u32_34[1];
    const uint32_t n_reqs              = cfg_u32_34[2];
    const uint32_t seq_len             = cfg_u32_34[3];
    const uint32_t layer_count         = cfg_u32_34[5];
    const uint32_t group_cap           = (cfg_u32_34[12] == 256u) ? 256u : 128u;
    const uint32_t flags               = cfg_u32_34[15];
    const uint32_t tenant_domain       = cfg_u32_34[16];
    const uint32_t n_hot_experts       = (cfg_u32_34[17] > 0u) ? cfg_u32_34[17] : min_hot_floor;
    const uint32_t req_conv_tau_bps    = cfg_u32_34[19];
    const uint32_t req_conv_streak     = cfg_u32_34[20];
    const uint32_t l_ctx_tokens        = cfg_u32_34[21];
    const uint32_t req_graded_ceil     = cfg_u32_34[22];
    const uint32_t req_graded_floor    = cfg_u32_34[23];
    const uint32_t req_dn_mass_bps     = cfg_u32_34[24];
    const uint32_t req_dn_min_blocks   = cfg_u32_34[25];
    const uint32_t req_active_sh       = cfg_u32_34[26];
    const uint32_t req_spine_pure      = cfg_u32_34[27];
    const uint32_t req_k_min           = (cfg_u32_34[28] > 0u) ? cfg_u32_34[28] : 2u;
    const uint32_t wave_surprisal_bps  = cfg_u32_34[29];
    const uint32_t zp_ctx_tokens       = (cfg_u32_34[30] > 0u) ? cfg_u32_34[30] : 32768u;
    const uint32_t hc_ctx_tokens       = (cfg_u32_34[31] > zp_ctx_tokens)
                                       ? cfg_u32_34[31] : (zp_ctx_tokens + 98304u);
    const uint32_t min_rmass_bps       = (cfg_u32_34[32] >= 5000u && cfg_u32_34[32] <= 10000u)
                                       ? cfg_u32_34[32] : 10000u;
    const uint32_t min_dmass_bps       = (cfg_u32_34[33] >= 5000u && cfg_u32_34[33] <= 10000u)
                                       ? cfg_u32_34[33] : 5000u;

    const uint32_t b_logical = n_reqs * seq_len;
    const uint32_t n_experts = kont_substrate_czw_expert_count(handle);
    const uint32_t cur_q2    = kont_substrate_czw_is_q2_active(handle);

    kont_ctx_ceiling_cfg_t ccfg = {
        zp_ctx_tokens, hc_ctx_tokens, 2500u, 8000u,
        KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB,
        (zp_ctx_tokens > 8192u) ? 8192u : zp_ctx_tokens,
        min_rmass_bps, min_dmass_bps
    };
    kont_ctx_ceiling_obs_t cobs = {
        l_ctx_tokens, wave_surprisal_bps,
        avail_mib, total_mib, pressure_lvl,
        (flags & KONT_CZW_FLAG_AUDIT_EXACT) ? 1u : 0u
    };

    kont_erw_closed_loop_plan_t plan;
    memset(&plan, 0, sizeof(plan));
    if (!kont_erw_compose_closed_loop_plan(
            (b_logical > 0u) ? b_logical : 1u,
            layer_count, 512u, 256u, 4u,
            (n_experts > 0u) ? n_experts : 32u,
            n_hot_experts, min_hot_floor,
            (uint64_t)tenant_domain,
            n_waves, n_banks, group_cap, flags,
            req_conv_tau_bps, req_conv_streak,
            cur_q2, auto_tier_req, tier_trigger_mib,
            req_graded_ceil, req_graded_floor, req_dn_mass_bps, req_dn_min_blocks,
            req_active_sh, req_spine_pure, req_k_min,
            total_task_tokens, cand_think_elide, cand_jump_fwd,
            allow_plane_b, allow_plane_a, verified_milestone, dred_clean,
            draft_window, fw_quarantined,
            200ULL, 3000ULL, reserve_p_cores,
            &ccfg, &cobs, &plan)) {
        return -4;
    }

    out_u32_20[15] = plan.residency_action;
    out_u32_20[16] = plan.effective_audit_exact;
    out_u32_20[17] = plan.escape_plan.think_elided_tokens;
    out_u32_20[18] = plan.escape_plan.jump_fwd_tokens;
    out_u32_20[19] = plan.escape_plan.residual_tokens;

    /* Fail-closed Desktop Smoothness #1 suspension before touching GPU */
    if (plan.admit_accel_wave == 0u ||
        plan.residency_action == (uint32_t)KONT_ERW_RES_SUSPEND_HOST) {
        return -12;
    }

    double mig_gpu_ms = 0.0;
    double ram_sav_pct = 0.0;
    if (plan.residency_action == (uint32_t)KONT_ERW_RES_RESTORE_FULL) {
        int32_t rrc = kont_substrate_czw_restore_full_q4k(handle);
        if (rrc != 0) return -13;
    } else if (plan.residency_action == (uint32_t)KONT_ERW_RES_MIGRATE_COLD) {
        double mf2[2] = {0.0, 0.0};
        uint64_t mu3[3] = {0ULL, 0ULL, 0ULL};
        int32_t mrc = kont_substrate_czw_migrate_cold_tail_online(
            handle, n_hot_experts, min_hot_floor, plan.effective_audit_exact, mf2, mu3);
        if (mrc != 0) return -14;
        mig_gpu_ms  = mf2[0];
        ram_sav_pct = mf2[1];
    }

    /* Enforce effective audit flag (including Causal Firewall quarantine rollback!) */
    uint32_t eff_cfg[34];
    memcpy(eff_cfg, cfg_u32_34, 34u * sizeof(uint32_t));
    if (plan.effective_audit_exact != 0u) {
        eff_cfg[15] |= KONT_CZW_FLAG_AUDIT_EXACT;
    }

    double ring_f64[4] = {0.0, 0.0, 0.0, 0.0};
    uint32_t ring_u32[15];
    memset(ring_u32, 0, sizeof(ring_u32));
    int32_t rc = kont_substrate_czw_execute_ring_governed(
        handle, x_logical, tokens, req_domains, req_policy_seals,
        logical_spine_bits, logical_spine_words, logical_surprisal,
        eff_cfg, base_epoch, y_final_out, ring_f64, ring_u32);
    if (rc != 0) return rc;

    memcpy(out_u32_20, ring_u32, 15u * sizeof(uint32_t));

    double raw_tps = ring_f64[2];
    double esc_mult = (plan.escape_plan.residual_tokens > 0u)
                    ? ((double)total_task_tokens / (double)plan.escape_plan.residual_tokens)
                    : 1.0;
    double eff_tps = raw_tps * esc_mult;

    out_f64_8[0] = ring_f64[0];
    out_f64_8[1] = ring_f64[1];
    out_f64_8[2] = raw_tps;
    out_f64_8[3] = ring_f64[3];
    out_f64_8[4] = eff_tps;
    out_f64_8[5] = mig_gpu_ms;
    out_f64_8[6] = ram_sav_pct;
    out_f64_8[7] = esc_mult;
    return 0;
}
