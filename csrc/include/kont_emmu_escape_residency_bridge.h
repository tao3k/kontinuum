/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Compositional Contract for ADR-0117:
 *   Escape-Velocity Residual Compaction x Autonomous Cold-Tail VPT Residency
 *   x Anti-Trap Causal Firewall Closed-Loop Mega-Wave Engine
 *   (`policy_bits == 0`).
 *
 * Open-cardinality semantic naming (zero numeric suffixes in namespaces,
 * filenames, or public API symbols).
 *
 * Composes without duplication:
 *   - `kont_emmu_ctx_governed_wave_bridge.h` (Context-Governed Active-Shared,
 *     Spine-Pure, Graded-K, Block-Sparse-DN, Online EMA & CEGAR)
 *   - `kont_emmu_vpt_migration_dag.h`        (Autonomous Single-CB Cold-Tail
 *     VPT Migration & Shadow-Bank Hot-Swap)
 *   - `kont_emmu_tdp_paced_pipeline.h`       (Power-Proportional TDP QoS Tier)
 *
 * Zero Scheme headers; zero env-var reads; zero hardcoded model names or layer counts.
 */

#ifndef KONT_EMMU_ESCAPE_RESIDENCY_BRIDGE_H
#define KONT_EMMU_ESCAPE_RESIDENCY_BRIDGE_H

#include "kont_emmu_ctx_governed_wave_bridge.h"
#include "kont_emmu_vpt_migration_dag.h"
#include "kont_emmu_tdp_paced_pipeline.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_ERW_CAP_ESCAPE_COMPACT      (1u << 0u)
#define KONT_ERW_CAP_AUTO_TIER_RESIDENCY (1u << 1u)
#define KONT_ERW_CAP_CAUSAL_FIREWALL     (1u << 2u)
#define KONT_ERW_CAP_TDP_QOS_PACING      (1u << 3u)
#define KONT_ERW_CAP_CLOSED_LOOP_WAVE    (1u << 4u)
#define KONT_ERW_CAP_ALL                 (31u)

#define KONT_ERW_MAX_DRAFT_WINDOW        (63u)
#define KONT_ERW_BPS_SCALE               (10000u)
#define KONT_ERW_MAX_GAIN_BPS            (10000000u)

typedef enum {
    KONT_ERW_RES_STEADY_FULL     = 0u,
    KONT_ERW_RES_MIGRATE_COLD    = 1u,
    KONT_ERW_RES_STEADY_TIERED   = 2u,
    KONT_ERW_RES_RESTORE_FULL    = 3u,
    KONT_ERW_RES_SUSPEND_HOST    = 4u
} kont_erw_residency_action_t;

typedef enum {
    KONT_ERW_FW_CLEAR       = 0u,
    KONT_ERW_FW_QUARANTINED = 1u
} kont_erw_firewall_state_t;

typedef enum {
    KONT_ERW_FW_ACT_KEEP  = 0u,
    KONT_ERW_FW_ACT_TRIP  = 1u,
    KONT_ERW_FW_ACT_RESET = 2u
} kont_erw_firewall_action_t;

typedef struct {
    uint32_t state;
    uint32_t trip_count;
    uint32_t reset_count;
    uint32_t last_transition_ok;
} kont_erw_firewall_status_t;

typedef struct {
    uint32_t plane_b_admitted;
    uint32_t plane_a_admitted;
    uint32_t think_elided_tokens;
    uint32_t jump_fwd_tokens;
    uint32_t residual_tokens;
    uint32_t escape_gain_bps;
} kont_erw_escape_plan_t;

typedef struct {
    kont_cgw_wave_plan_t   cgw_plan;
    kont_erw_escape_plan_t escape_plan;
    uint32_t residency_action;
    uint32_t effective_audit_exact;
    uint32_t firewall_quarantined;
    uint32_t admit_accel_wave;
    uint32_t tdp_qos_tier;
    uint32_t active_lever_count;
} kont_erw_closed_loop_plan_t;

/* Deterministic Anti-Trap Causal Firewall Transition:
 *   - Trip always forces QUARANTINED and increments trip_count.
 *   - Reset clears quarantine STRICTLY iff tenant_domain is valid u32 [1..2^32-1],
 *     verified_recovery_token != 0, and dred_clean != 0. */
static inline int kont_erw_firewall_step(
    uint64_t tenant_domain,
    uint32_t cur_state,
    uint32_t cur_trips,
    uint32_t cur_resets,
    uint32_t action,
    uint32_t verified_recovery_token,
    uint32_t dred_clean,
    kont_erw_firewall_status_t *out)
{
    if (!out) return 0;
    if (!kont_cgw_validate_tenant_domain(tenant_domain)) return 0;
    uint32_t st = (cur_state != 0u) ? (uint32_t)KONT_ERW_FW_QUARANTINED : (uint32_t)KONT_ERW_FW_CLEAR;

    out->state = st;
    out->trip_count = cur_trips;
    out->reset_count = cur_resets;
    out->last_transition_ok = 1u;

    if (action == (uint32_t)KONT_ERW_FW_ACT_TRIP) {
        out->state = (uint32_t)KONT_ERW_FW_QUARANTINED;
        out->trip_count = (cur_trips < 0xFFFFFFFFu) ? (cur_trips + 1u) : cur_trips;
        return 1;
    }
    if (action == (uint32_t)KONT_ERW_FW_ACT_RESET) {
#ifdef MUTANT_ERW_UNVERIFIED_FW_RESET
        (void)verified_recovery_token;
        (void)dred_clean;
        out->state = (uint32_t)KONT_ERW_FW_CLEAR;
        out->reset_count = (cur_resets < 0xFFFFFFFFu) ? (cur_resets + 1u) : cur_resets;
        return 1;
#else
        if (verified_recovery_token != 0u && dred_clean != 0u) {
            out->state = (uint32_t)KONT_ERW_FW_CLEAR;
            out->reset_count = (cur_resets < 0xFFFFFFFFu) ? (cur_resets + 1u) : cur_resets;
            out->last_transition_ok = 1u;
        } else {
            out->state = (uint32_t)KONT_ERW_FW_QUARANTINED;
            out->last_transition_ok = 0u;
        }
        return 1;
#endif
    }
    if (action == (uint32_t)KONT_ERW_FW_ACT_KEEP) {
        return 1;
    }
    out->last_transition_ok = 0u;
    return 0;
}

/* Autonomous Live-UMA Tiered VPT Residency Selector:
 *   1. Audit-Exact OR Firewall-Quarantined:
 *        if cold_tier_active -> RESTORE_FULL (0-ULP rollback); else STEADY_FULL.
 *   2. Critical OS Pressure (`os_pressure_level >= 2`) OR Headroom Below Floor:
 *        SUSPEND_HOST (Desktop Smoothness #1 fail-closed suspension).
 *   3. Otherwise (healthy host, non-audit, non-quarantined):
 *        if cold_tier_active -> STEADY_TIERED.
 *        else if (pressure >= 1 || live_avail < trigger || auto_tier_req)
 *             AND n_hot_pinned >= min_hot_floor AND n_hot_pinned < n_experts
 *             AND bank_count >= 2 -> MIGRATE_COLD (single-CB shadow hot-swap!).
 *        else -> STEADY_FULL. */
static inline uint32_t kont_erw_plan_residency_action(
    uint32_t audit_exact,
    uint32_t firewall_quarantined,
    uint32_t os_pressure_level,
    uint32_t live_avail_mib,
    uint32_t min_avail_floor_mib,
    uint32_t tier_trigger_avail_mib,
    uint32_t cold_tier_active,
    uint32_t auto_tier_requested,
    uint32_t n_experts,
    uint32_t n_hot_pinned,
    uint32_t min_hot_floor,
    uint32_t bank_count)
{
    uint32_t eff_floor = (min_avail_floor_mib < KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB)
                       ? KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB
                       : min_avail_floor_mib;

    if (audit_exact != 0u || firewall_quarantined != 0u) {
#ifdef MUTANT_ERW_SKIP_AUDIT_RESTORE
        (void)cold_tier_active;
        return (uint32_t)KONT_ERW_RES_STEADY_TIERED;
#else
        return (cold_tier_active != 0u)
             ? (uint32_t)KONT_ERW_RES_RESTORE_FULL
             : (uint32_t)KONT_ERW_RES_STEADY_FULL;
#endif
    }

#ifdef MUTANT_ERW_IGNORE_PRESSURE_SUSPEND
    (void)eff_floor;
#else
    if (os_pressure_level >= 2u || live_avail_mib < eff_floor) {
        return (uint32_t)KONT_ERW_RES_SUSPEND_HOST;
    }
#endif

    if (cold_tier_active != 0u) {
        return (uint32_t)KONT_ERW_RES_STEADY_TIERED;
    }

    uint32_t want_migrate = (os_pressure_level >= 1u ||
                             live_avail_mib < tier_trigger_avail_mib ||
                             auto_tier_requested != 0u) ? 1u : 0u;

#ifdef MUTANT_ERW_MIGRATE_BELOW_HOT_FLOOR
    if (want_migrate != 0u && n_experts > 1u && bank_count >= 2u) {
        return (uint32_t)KONT_ERW_RES_MIGRATE_COLD;
    }
#else
    if (want_migrate != 0u &&
        n_experts > 1u &&
        min_hot_floor >= 1u &&
        n_hot_pinned >= min_hot_floor &&
        n_hot_pinned < n_experts &&
        bank_count >= 2u) {
        return (uint32_t)KONT_ERW_RES_MIGRATE_COLD;
    }
#endif

    return (uint32_t)KONT_ERW_RES_STEADY_FULL;
}

/* Escape-Velocity Verified Residual Token Compaction:
 *   - Strictly fail-closed (0 elision, 0 jump-forward, gain = 10000 bps) under
 *     invalid tenant, audit_exact, firewall quarantine, or dirty DRed state.
 *   - Plane B requires verified_milestone != 0.
 *   - Plane A requires 1 <= draft_window <= KONT_ERW_MAX_DRAFT_WINDOW (63).
 *   - Always preserves strict residual >= 1 for any total_task_tokens >= 1. */
static inline int kont_erw_plan_escape_compaction(
    uint64_t tenant_domain,
    uint32_t total_task_tokens,
    uint32_t candidate_think_elide,
    uint32_t candidate_jump_fwd,
    uint32_t allow_plane_b,
    uint32_t allow_plane_a,
    uint32_t verified_milestone,
    uint32_t dred_clean,
    uint32_t draft_window,
    uint32_t audit_exact,
    uint32_t firewall_quarantined,
    kont_erw_escape_plan_t *out)
{
    if (!out) return 0;
    if (!kont_cgw_validate_tenant_domain(tenant_domain)) return 0;
    if (total_task_tokens == 0u) return 0;

    uint32_t eff_safe = (audit_exact == 0u &&
                         firewall_quarantined == 0u &&
                         dred_clean != 0u) ? 1u : 0u;

#ifdef MUTANT_ERW_QUARANTINE_ESCAPE
    eff_safe = (audit_exact == 0u && dred_clean != 0u) ? 1u : 0u;
#endif
#ifdef MUTANT_ERW_AUDIT_ESCAPE
    eff_safe = (firewall_quarantined == 0u && dred_clean != 0u) ? 1u : 0u;
#endif

    uint32_t can_b = 0u;
    if (allow_plane_b != 0u && eff_safe != 0u) {
#ifdef MUTANT_ERW_UNVERIFIED_PLANE_B
        (void)verified_milestone;
        can_b = 1u;
#else
        can_b = (verified_milestone != 0u) ? 1u : 0u;
#endif
    }

    uint32_t can_a = 0u;
    if (allow_plane_a != 0u && eff_safe != 0u) {
#ifdef MUTANT_ERW_DRAFT_WINDOW_OVERFLOW
        can_a = (draft_window >= 1u) ? 1u : 0u;
#else
        can_a = (draft_window >= 1u && draft_window <= KONT_ERW_MAX_DRAFT_WINDOW) ? 1u : 0u;
#endif
    }

    uint32_t elided = can_b ? candidate_think_elide : 0u;
    uint32_t jumped = can_a ? candidate_jump_fwd : 0u;
    uint64_t saved  = (uint64_t)elided + (uint64_t)jumped;

    uint32_t residual = 1u;
#ifdef MUTANT_ERW_ZERO_RESIDUAL
    residual = (saved >= (uint64_t)total_task_tokens)
             ? 0u
             : (total_task_tokens - (uint32_t)saved);
#else
    if (saved >= (uint64_t)total_task_tokens) {
        residual = 1u;
    } else {
        residual = total_task_tokens - (uint32_t)saved;
    }
#endif

    uint32_t eff_elided = elided;
    uint32_t eff_jumped = jumped;
    if (saved >= (uint64_t)total_task_tokens) {
        uint32_t max_save = total_task_tokens - 1u;
        if (eff_elided >= max_save) {
            eff_elided = max_save;
            eff_jumped = 0u;
        } else {
            eff_jumped = max_save - eff_elided;
        }
    }

    uint32_t gain32 = 0u;
    if (residual > 0u) {
        if (residual >= total_task_tokens) {
            gain32 = KONT_ERW_BPS_SCALE;
        } else if (total_task_tokens <= 400000u) {
            uint32_t num32 = total_task_tokens * KONT_ERW_BPS_SCALE;
            gain32 = num32 / residual;
        } else {
            uint64_t g64 = ((uint64_t)total_task_tokens * (uint64_t)KONT_ERW_BPS_SCALE) / (uint64_t)residual;
            gain32 = (g64 > (uint64_t)KONT_ERW_MAX_GAIN_BPS) ? KONT_ERW_MAX_GAIN_BPS : (uint32_t)g64;
        }
    }
    if (gain32 > KONT_ERW_MAX_GAIN_BPS) gain32 = KONT_ERW_MAX_GAIN_BPS;

    out->plane_b_admitted    = can_b;
    out->plane_a_admitted    = can_a;
    out->think_elided_tokens = eff_elided;
    out->jump_fwd_tokens     = eff_jumped;
    out->residual_tokens     = residual;
    out->escape_gain_bps     = gain32;
    return 1;
}

/* Exact Honest Dual-Metric Effective Task-Token Throughput Scaling:
 *   `effective_tok_s = raw_neural_tok_s * total_task_tokens / residual_tokens`
 *   with strict zero-division guard and exact identity when `residual == total`. */
static inline uint64_t kont_erw_effective_task_tok_s(
    uint64_t raw_neural_tok_s,
    uint32_t total_task_tokens,
    uint32_t residual_tokens)
{
    if (residual_tokens == 0u || total_task_tokens == 0u || raw_neural_tok_s == 0ULL) return 0ULL;
    if (residual_tokens >= total_task_tokens) return raw_neural_tok_s;
    /* Cap raw_neural_tok_s to prevent uint64 overflow on multiplication */
    uint64_t cap_raw = (raw_neural_tok_s > 10000000000ULL) ? 10000000000ULL : raw_neural_tok_s;
    return (cap_raw * (uint64_t)total_task_tokens) / (uint64_t)residual_tokens;
}

/* Full Closed-Loop Composition:
 *   Fuses Anti-Trap Causal Firewall + Autonomous Live-UMA VPT Residency +
 *   Escape-Velocity Compaction + Context-Governed Mega-Wave + TDP QoS Pacing. */
static inline int kont_erw_compose_closed_loop_plan(
    uint32_t b_unique,
    uint32_t n_layers,
    uint32_t hidden_dim,
    uint32_t sparse_ffn_dim,
    uint32_t top_k,
    uint32_t n_experts,
    uint32_t n_hot_pinned,
    uint32_t min_hot_floor,
    uint64_t tenant_domain,
    uint32_t n_waves,
    uint32_t n_banks,
    uint32_t group_cap,
    uint32_t flags,
    uint32_t req_conv_tau_bps,
    uint32_t req_conv_streak,
    uint32_t cold_tier_active,
    uint32_t auto_tier_requested,
    uint32_t tier_trigger_avail_mib,
    uint32_t req_graded_ceil_bps,
    uint32_t req_graded_floor,
    uint32_t req_dn_mass_bps,
    uint32_t req_dn_min_blocks,
    uint32_t req_active_shared,
    uint32_t req_spine_pure,
    uint32_t req_k_min,
    uint32_t total_task_tokens,
    uint32_t candidate_think_elide,
    uint32_t candidate_jump_fwd,
    uint32_t allow_plane_b,
    uint32_t allow_plane_a,
    uint32_t verified_milestone,
    uint32_t dred_clean,
    uint32_t draft_window,
    uint32_t firewall_quarantined,
    uint64_t cpu_stage_us,
    uint64_t ema_gpu_us,
    uint32_t reserve_p_cores_for_os,
    const kont_ctx_ceiling_cfg_t *ctx_cfg,
    const kont_ctx_ceiling_obs_t *ctx_obs,
    kont_erw_closed_loop_plan_t *out)
{
    if (!ctx_cfg || !ctx_obs || !out) return 0;
    if (!kont_cgw_validate_tenant_domain(tenant_domain)) return 0;

    uint32_t req_audit = (ctx_obs->is_audit_mode != 0u ||
                          (flags & KONT_CZW_FLAG_AUDIT_EXACT) != 0u) ? 1u : 0u;
    uint32_t eff_audit = (req_audit != 0u || firewall_quarantined != 0u) ? 1u : 0u;

    uint32_t res_act = kont_erw_plan_residency_action(
        req_audit, firewall_quarantined,
        ctx_obs->os_pressure_level, ctx_obs->live_avail_mib,
        ctx_cfg->min_live_avail_mib, tier_trigger_avail_mib,
        cold_tier_active, auto_tier_requested,
        n_experts, n_hot_pinned, min_hot_floor, n_banks);

    uint32_t post_q2 = cold_tier_active;
    if (res_act == (uint32_t)KONT_ERW_RES_MIGRATE_COLD) post_q2 = 1u;
    else if (res_act == (uint32_t)KONT_ERW_RES_RESTORE_FULL) post_q2 = 0u;
    if (eff_audit != 0u) post_q2 = 0u;

    kont_ctx_ceiling_obs_t eff_obs = *ctx_obs;
    eff_obs.is_audit_mode = eff_audit;
    uint32_t eff_flags = eff_audit ? (flags | KONT_CZW_FLAG_AUDIT_EXACT) : flags;

    kont_cgw_wave_plan_t cgw;
    if (!kont_cgw_plan_governed_wave(
            b_unique, n_layers, hidden_dim, sparse_ffn_dim, top_k,
            tenant_domain, n_waves, n_banks, group_cap, eff_flags,
            req_conv_tau_bps, req_conv_streak, post_q2,
            req_graded_ceil_bps, req_graded_floor, req_dn_mass_bps, req_dn_min_blocks,
            req_active_shared, req_spine_pure, req_k_min,
            ctx_cfg, &eff_obs, &cgw)) {
        return 0;
    }

    kont_erw_escape_plan_t eplan;
    if (!kont_erw_plan_escape_compaction(
            tenant_domain, total_task_tokens,
            candidate_think_elide, candidate_jump_fwd,
            allow_plane_b, allow_plane_a,
            verified_milestone, dred_clean, draft_window,
            req_audit, firewall_quarantined, &eplan)) {
        return 0;
    }

    uint32_t admit = (res_act != (uint32_t)KONT_ERW_RES_SUSPEND_HOST &&
                      cgw.admit_accel_wave != 0u) ? 1u : 0u;

    uint32_t qos = kont_hetero_select_tdp_qos_tier(
        cpu_stage_us, ema_gpu_us, reserve_p_cores_for_os);

    uint32_t levers = cgw.active_lever_count;
    if (admit != 0u && eff_audit == 0u) {
        if (eplan.plane_b_admitted != 0u) levers++;
        if (eplan.plane_a_admitted != 0u) levers++;
        if (res_act == (uint32_t)KONT_ERW_RES_MIGRATE_COLD ||
            res_act == (uint32_t)KONT_ERW_RES_STEADY_TIERED) {
            levers++;
        }
    }

    out->cgw_plan              = cgw;
    out->escape_plan           = eplan;
    out->residency_action      = res_act;
    out->effective_audit_exact = eff_audit;
    out->firewall_quarantined  = (firewall_quarantined != 0u) ? 1u : 0u;
    out->admit_accel_wave      = admit;
    out->tdp_qos_tier          = qos;
    out->active_lever_count    = levers;
    return 1;
}

/* Native C11 Runtime Actuator & Capability Probe (`substrate_escape_residency_wave.c`) */
uint32_t kont_substrate_erw_caps(void);
uint32_t kont_substrate_czw_is_q2_active(const void *handle);
uint32_t kont_substrate_czw_expert_count(const void *handle);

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
    uint32_t *out_u32_20);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_ESCAPE_RESIDENCY_BRIDGE_H */
