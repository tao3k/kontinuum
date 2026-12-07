/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Compositional Contract for ADR-0116:
 *   Context-Governed Active-Shared & Spine-Pure Mega-Wave Engine
 *   x Live Native Mach UMA Pressure Sensor x Governed Online EMA Dispatch
 *   (`policy_bits == 0`).
 *
 * Open-cardinality semantic naming (zero numeric suffixes in namespaces,
 * filenames, or public API symbols).
 *
 * Composes without duplication:
 *   - `kont_emmu_graded_sparse_serving_bridge.h` (Graded-K + Block-Sparse-DN + EMA + CEGAR)
 *   - `kont_emmu_active_shared_ctx_governor.h`   (Active-Shared, Spine-Pure Disjoint
 *     Partitioning, Joint Router-Mass & Zero-Penalty Context Ceiling Governor)
 *
 * Zero Scheme headers; zero env-var reads; zero hardcoded model names or layer counts.
 */

#ifndef KONT_EMMU_CTX_GOVERNED_WAVE_BRIDGE_H
#define KONT_EMMU_CTX_GOVERNED_WAVE_BRIDGE_H

#include "kont_emmu_graded_sparse_serving_bridge.h"
#include "kont_emmu_active_shared_ctx_governor.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_CGW_CAP_ACTIVE_SHARED   (1u << 0u)
#define KONT_CGW_CAP_SPINE_PURE      (1u << 1u)
#define KONT_CGW_CAP_JOINT_MASS_KMIN (1u << 2u)
#define KONT_CGW_CAP_CTX_CEILING_GOV (1u << 3u)
#define KONT_CGW_CAP_LIVE_UMA_PROBE  (1u << 4u)
#define KONT_CGW_CAP_ALL             (31u)

#define KONT_CGW_MAX_TENANT_DOMAIN   (0xFFFFFFFFULL)

/* Fail-closed strict tenant-domain seal (`1 <= tenant <= 2^32 - 1`). */
static inline uint32_t kont_cgw_validate_tenant_domain(uint64_t tenant_domain)
{
    return (tenant_domain >= 1ULL && tenant_domain <= KONT_CGW_MAX_TENANT_DOMAIN) ? 1u : 0u;
}

/* Deterministic lossless-floor coupling for effective `k_min`:
 *   - `top_k == 0` -> 0
 *   - `audit_exact != 0` or `eff_router_mass_bps >= 10000` -> `top_k` (full lossless K)
 *   - Otherwise scales monotonically in `[clamped(req_k_min, 1, top_k) .. top_k]`
 *     as `eff_router_mass_bps` rises from 5000 to 10000 bps. */
static inline uint32_t kont_cgw_compose_effective_k_min(
    uint32_t top_k,
    uint32_t req_k_min,
    uint32_t eff_router_mass_bps,
    uint32_t audit_exact)
{
    if (top_k == 0u) return 0u;
    if (audit_exact != 0u || eff_router_mass_bps >= KONT_ACTIVE_SH_FULL_MASS_BPS) {
        return top_k;
    }
    uint32_t base_k = req_k_min;
    if (base_k < 1u) base_k = 1u;
    if (base_k > top_k) base_k = top_k;
    if (eff_router_mass_bps <= KONT_ACTIVE_SH_MIN_ROUTER_MASS) {
        return base_k;
    }
    uint32_t span_k = top_k - base_k;
    uint32_t mass_above = eff_router_mass_bps - KONT_ACTIVE_SH_MIN_ROUTER_MASS;
    uint32_t mass_span = KONT_ACTIVE_SH_FULL_MASS_BPS - KONT_ACTIVE_SH_MIN_ROUTER_MASS;
    uint32_t lift_k = (span_k * mass_above) / mass_span;
    uint32_t eff_k = base_k + lift_k;
    if (eff_k < base_k) eff_k = base_k;
    if (eff_k > top_k) eff_k = top_k;
    return eff_k;
}

typedef struct {
    kont_gss_13lever_plan_t     graded_plan;
    kont_ctx_ceiling_decision_t ctx_dec;
    uint32_t admit_accel_wave;       /* 0 = fail-closed host fallback, 1 = admit accelerator */
    uint32_t exec_regime;            /* kont_ctx_gov_regime_t */
    uint32_t retention_bps;          /* [min_retention_bps..10000] */
    uint32_t use_active_shared;      /* Active-token shared expert compaction */
    uint32_t use_spine_pure;         /* Spine-pure disjoint group partition */
    uint32_t eff_router_mass_bps;    /* Spine-immune joint convergence-mass threshold */
    uint32_t eff_k_min;              /* Coupled lossless-floor active expert minimum */
    uint32_t eff_dn_mass_bps;        /* Coupled block-sparse DN energy mass */
    uint32_t use_blk_sparse_dn;      /* Coupled medium/large bucket block-sparse gate */
    uint32_t active_lever_count;     /* Open-cardinality count of active levers */
} kont_cgw_wave_plan_t;

/* Compositional Context-Governed Wave Planner:
 * Fuses:
 *   1. Zero-Penalty Context Ceiling Governor (Desktop Smoothness #1)
 *   2. Graded-K & Block-Sparse-DN Mega-Wave Planner
 *   3. Convergence-Compacted Active-Token Shared Expert +
 *      Spine-Pure Disjoint Group Partitioning + Spine-Immune Joint Mass Routing */
static inline int kont_cgw_plan_governed_wave(
    uint32_t b_unique,
    uint32_t n_layers,
    uint32_t hidden_dim,
    uint32_t sparse_ffn_dim,
    uint32_t top_k,
    uint64_t tenant_domain,
    uint32_t n_waves,
    uint32_t n_banks,
    uint32_t group_cap,
    uint32_t flags,
    uint32_t req_conv_tau_bps,
    uint32_t req_conv_streak,
    uint32_t q2_active,
    uint32_t req_graded_ceil_bps,
    uint32_t req_graded_floor,
    uint32_t req_dn_mass_bps,
    uint32_t req_dn_min_blocks,
    uint32_t req_active_shared,
    uint32_t req_spine_pure,
    uint32_t req_k_min,
    const kont_ctx_ceiling_cfg_t *ctx_cfg,
    const kont_ctx_ceiling_obs_t *ctx_obs,
    kont_cgw_wave_plan_t *out)
{
    if (!ctx_cfg || !ctx_obs || !out) return 0;
    if (!kont_cgw_validate_tenant_domain(tenant_domain)) return 0;
    if (b_unique == 0u || n_layers == 0u || hidden_dim == 0u || sparse_ffn_dim == 0u || top_k == 0u) {
        return 0;
    }
    if (group_cap == 0u || group_cap > KONT_ACTIVE_SH_MAX_GROUP_CAP) return 0;
    if (req_active_shared > 1u || req_spine_pure > 1u) return 0;

    kont_ctx_ceiling_decision_t cdec;
    if (kont_ctx_ceiling_governor_eval(ctx_cfg, ctx_obs, &cdec) != 0) return 0;

    uint32_t audit = (ctx_obs->is_audit_mode != 0u || (flags & KONT_CZW_FLAG_AUDIT_EXACT) != 0u) ? 1u : 0u;
    uint32_t eff_flags = audit ? (flags | KONT_CZW_FLAG_AUDIT_EXACT) : flags;

    /* Desktop Smoothness #1: Fail-Closed Host Fallback on OS Pressure or Low Headroom */
    if (cdec.admit_accel_wave == 0u) {
        kont_cgw_wave_plan_t z;
        z.graded_plan.base.pyramid_active = 0u;
        z.graded_plan.base.eff_conv_tau_bps = 0u;
        z.graded_plan.base.eff_conv_max_streak = 0u;
        z.graded_plan.base.use_par_zerospill = 0u;
        z.graded_plan.base.use_compact_act = 0u;
        z.graded_plan.base.use_decoupled_dag = 0u;
        z.graded_plan.base.use_q2_cold = 0u;
        z.graded_plan.base.eff_inflight_banks = 0u;
        z.graded_plan.base.stage0_tier = 0u;
        z.graded_plan.base.stage0_est_us = 0u;
        z.graded_plan.base.saved_act_write_bytes = 0ULL;
        z.graded_plan.eff_graded_ceil_bps = 0u;
        z.graded_plan.eff_graded_floor = top_k;
        z.graded_plan.eff_dn_mass_bps = KONT_ACTIVE_SH_FULL_MASS_BPS;
        z.graded_plan.eff_dn_min_blocks = 1u;
        z.graded_plan.use_graded_k = 0u;
        z.graded_plan.use_blk_sparse_dn = 0u;
        z.ctx_dec = cdec;
        z.admit_accel_wave = 0u;
        z.exec_regime = (uint32_t)KONT_CTX_GOV_REGIME_EFFICIENCY_HOST;
        z.retention_bps = audit ? KONT_CTX_GOV_BPS_SCALE : cdec.retention_bps;
        z.use_active_shared = 0u;
        z.use_spine_pure = 0u;
        z.eff_router_mass_bps = KONT_ACTIVE_SH_FULL_MASS_BPS;
        z.eff_k_min = top_k;
        z.eff_dn_mass_bps = KONT_ACTIVE_SH_FULL_MASS_BPS;
        z.use_blk_sparse_dn = 0u;
        z.active_lever_count = 0u;
        *out = z;
        return 1;
    }

    /* Couple block-sparse DN mass with Context Governor DN mass:
     *   - Audit-exact or Surprisal-Lift (`wave_surprisal_bps >= surprisal_full_bps`):
     *     strictly 10000 bps (100% lossless full-FFN protection).
     *   - Otherwise: if caller supplies an explicit sparse target in [5000..9999],
     *     take min(req, cdec) clamped >= cfg->min_dn_energy_mass_bps; else use cdec. */
    uint32_t coupled_dn_req = cdec.dn_energy_mass_bps;
    if (audit || ctx_obs->wave_surprisal_bps >= ctx_cfg->surprisal_full_bps) {
        coupled_dn_req = KONT_ACTIVE_SH_FULL_MASS_BPS;
    } else if (req_dn_mass_bps >= KONT_ACTIVE_SH_MIN_ROUTER_MASS &&
               req_dn_mass_bps < KONT_ACTIVE_SH_FULL_MASS_BPS) {
        if (req_dn_mass_bps < coupled_dn_req) coupled_dn_req = req_dn_mass_bps;
        if (coupled_dn_req < ctx_cfg->min_dn_energy_mass_bps) {
            coupled_dn_req = ctx_cfg->min_dn_energy_mass_bps;
        }
    }

    kont_gss_13lever_plan_t gp;
    if (!kont_gss_plan_13lever_wave(
            b_unique, n_layers, hidden_dim, sparse_ffn_dim, top_k,
            (uint32_t)tenant_domain, n_waves, n_banks, 64u,
            ctx_obs->live_avail_mib, KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB,
            ctx_obs->os_pressure_level, eff_flags,
            req_conv_tau_bps, req_conv_streak, q2_active,
            ctx_obs->context_tokens, 6000u,
            req_graded_ceil_bps, req_graded_floor,
            coupled_dn_req, req_dn_min_blocks, &gp)) {
        return 0;
    }

    uint32_t compact = gp.base.use_compact_act;
    uint32_t eff_rmass = audit ? KONT_ACTIVE_SH_FULL_MASS_BPS : cdec.router_mass_bps;
    uint32_t eff_kmin  = kont_cgw_compose_effective_k_min(top_k, req_k_min, eff_rmass, audit);
    uint32_t use_ash   = (!audit && compact && req_active_shared && cdec.active_shared_enabled) ? 1u : 0u;
    uint32_t use_spp   = (compact && req_spine_pure && cdec.spine_pure_enabled) ? 1u : 0u;

    if (use_ash || use_spp) {
        kont_active_shared_cfg_t ascfg;
        ascfg.batch_tokens = b_unique;
        ascfg.top_k = top_k;
        ascfg.router_mass_bps = eff_rmass;
        ascfg.min_warmup_layers = 1u;
        ascfg.group_cap = group_cap;
        ascfg.enable_active_shared = use_ash;
        ascfg.enable_spine_pure_split = use_spp;
        ascfg.is_audit_mode = audit;
        if (!kont_active_shared_cfg_valid(&ascfg)) return 0;
    }

    uint32_t eff_dn = audit ? KONT_ACTIVE_SH_FULL_MASS_BPS : gp.eff_dn_mass_bps;
    uint32_t use_dn = (!audit && compact && gp.use_blk_sparse_dn &&
                       eff_dn < KONT_ACTIVE_SH_FULL_MASS_BPS) ? 1u : 0u;

    uint32_t levers = 8u;
    if (gp.base.use_decoupled_dag) levers++;
    if (gp.base.use_par_zerospill) levers++;
    if (compact)                   levers++;
    if (gp.use_graded_k)           levers++;
    if (use_dn)                    levers++;
    if (use_ash)                   levers++;
    if (use_spp)                   levers++;
    if (eff_rmass < KONT_ACTIVE_SH_FULL_MASS_BPS || eff_kmin < top_k) levers++;

    out->graded_plan         = gp;
    out->ctx_dec             = cdec;
    out->admit_accel_wave    = 1u;
    out->exec_regime         = cdec.exec_regime;
    out->retention_bps       = audit ? KONT_CTX_GOV_BPS_SCALE : cdec.retention_bps;
    out->use_active_shared   = use_ash;
    out->use_spine_pure      = use_spp;
    out->eff_router_mass_bps = eff_rmass;
    out->eff_k_min           = eff_kmin;
    out->eff_dn_mass_bps     = eff_dn;
    out->use_blk_sparse_dn   = use_dn;
    out->active_lever_count  = levers;
    return 1;
}

typedef struct {
    kont_asg_head_dispatch_plan_t dispatch_plan;
    uint32_t forced_inline_by_pressure;
} kont_cgw_governed_dispatch_t;

/* Couples Desktop Smoothness #1 (`admit_accel_wave`) with online integer EMA
 * head-dispatch calibration. Under OS memory pressure (`admit_accel_wave == 0`),
 * forces synchronous INLINE head dispatch (zero extra async scratch buffers). */
static inline int kont_cgw_governed_dispatch_step(
    uint32_t admit_accel_wave,
    uint32_t obs_gpu_us,
    uint32_t obs_lmhead_us,
    uint32_t obs_spawn_us,
    uint32_t audit_exact,
    kont_gss_ema_state_t *ema_state,
    kont_cgw_governed_dispatch_t *out)
{
    if (!ema_state || !out) return 0;
    kont_asg_head_dispatch_plan_t dp;
    if (!kont_gss_calibrate_and_select_dispatch(
            ema_state, obs_gpu_us, obs_lmhead_us, obs_spawn_us, audit_exact, &dp)) {
        return 0;
    }
    if (admit_accel_wave == 0u) {
        dp.dispatch_mode = KONT_ASG_MODE_INLINE;
        dp.chosen_cost_us = dp.inline_cost_us;
        out->dispatch_plan = dp;
        out->forced_inline_by_pressure = 1u;
        return 1;
    }
    out->dispatch_plan = dp;
    out->forced_inline_by_pressure = 0u;
    return 1;
}

/* Exported C11 ABI (`csrc/core/substrate_uma_headroom_probe.c` &
 *                   `csrc/core/substrate_convergence_zerospill_wave.c`) */
uint32_t kont_substrate_cgw_caps(void);

int32_t kont_substrate_probe_uma_headroom(uint32_t *out_u32_3);

int32_t kont_substrate_czw_execute_ring_governed(
    void *handle,
    const float *x_logical,
    const uint32_t *tokens,
    const uint32_t *req_domains,
    const uint64_t *req_policy_seals,
    const uint32_t *logical_spine_bits,
    uint32_t logical_spine_words,
    const float *logical_surprisal,
    const uint32_t *cfg_u32_34,
    uint64_t base_epoch,
    float *y_final_out,
    double *out_f64_4,
    uint32_t *out_u32_15);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_CTX_GOVERNED_WAVE_BRIDGE_H */
