/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure Neutral ISO C11 Contract for:
 *   - REQ-EMMU-80: Convergence-Compacted Active-Token Shared Expert,
 *                  Spine-Pure Disjoint Group Partitioning, and
 *                  Spine-Immune Joint Convergence-Mass Routing
 *   - REQ-EMMU-81: Zero-Penalty Context Ceiling Governor
 *                  (Continuous Regime & Retention Controller across
 *                   Context Length, Wave Surprisal, and Live Memory Headroom)
 *
 * Isolation Guarantees:
 *   - Pure ISO C11 (`<stdint.h>` only), zero backend/runtime/model-family terms.
 *   - Open-cardinality semantic naming across all public types and functions.
 */

#ifndef KONT_EMMU_ACTIVE_SHARED_CTX_GOVERNOR_H
#define KONT_EMMU_ACTIVE_SHARED_CTX_GOVERNOR_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_ACTIVE_SH_FULL_MASS_BPS     10000u
#define KONT_ACTIVE_SH_MIN_ROUTER_MASS   5000u
#define KONT_ACTIVE_SH_MAX_GROUP_CAP     256u
#define KONT_ACTIVE_SH_TILE_TOKENS       64u

#define KONT_CTX_GOV_BPS_SCALE           10000u
#define KONT_CTX_GOV_MIN_RETENTION_BPS   2500u
#define KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB 2048u
#define KONT_CTX_GOV_MAX_SPAN_TOKENS     262144u

/* Open-cardinality semantic execution regime identifiers */
typedef enum {
    KONT_CTX_GOV_REGIME_EFFICIENCY_HOST  = 0u,
    KONT_CTX_GOV_REGIME_PERFORMANCE_HOST = 1u,
    KONT_CTX_GOV_REGIME_PYRAMID_ACCEL    = 2u
} kont_ctx_gov_regime_t;

/* Configuration for REQ-EMMU-80 Active-Token Shared Expert & Spine-Pure Partitioning */
typedef struct {
    uint32_t batch_tokens;
    uint32_t top_k;
    uint32_t router_mass_bps;          /* [5000..10000] */
    uint32_t min_warmup_layers;        /* >= 1 */
    uint32_t group_cap;                /* [1..256] */
    uint32_t enable_active_shared;     /* 0 or 1 */
    uint32_t enable_spine_pure_split;  /* 0 or 1 */
    uint32_t is_audit_mode;            /* 0 or 1 */
} kont_active_shared_cfg_t;

/* Spine-pure disjoint group partition summary for a single expert */
typedef struct {
    uint32_t spine_groups;
    uint32_t non_spine_groups;
    uint32_t spine_tokens;
    uint32_t non_spine_tokens;
    uint32_t tainted_non_spine_groups; /* Always 0 when spine-pure split is active */
} kont_spine_pure_partition_t;

/* Configuration for REQ-EMMU-81 Zero-Penalty Context Ceiling Governor */
typedef struct {
    uint32_t zero_penalty_ctx_tokens;  /* Context tokens below which retention stays 100% */
    uint32_t hard_ceiling_ctx_tokens;  /* Upper context window ceiling (> zero_penalty_ctx_tokens) */
    uint32_t min_retention_bps;        /* Floor retention in [2500..10000] */
    uint32_t surprisal_full_bps;       /* Surprisal above which retention lifts to 100% (<= 10000) */
    uint32_t min_live_avail_mib;       /* Minimum free memory headroom for accelerator admission (>= 2048) */
    uint32_t eff_core_ctx_limit;       /* Context ceiling where efficiency-host regime suffices (<= zero_penalty) */
    uint32_t min_router_mass_bps;      /* Floor dynamic router mass in [5000..10000] */
    uint32_t min_dn_energy_mass_bps;   /* Floor block-sparse energy mass in [5000..10000] */
} kont_ctx_ceiling_cfg_t;

/* Live runtime telemetry observation for the Context Ceiling Governor */
typedef struct {
    uint32_t context_tokens;
    uint32_t wave_surprisal_bps;       /* [0..10000] */
    uint32_t live_avail_mib;
    uint32_t total_ram_mib;
    uint32_t os_pressure_level;        /* 0 = nominal, >0 = memory pressure */
    uint32_t is_audit_mode;            /* 0 or 1 */
} kont_ctx_ceiling_obs_t;

/* Deterministic closed-form decision output of REQ-EMMU-81 */
typedef struct {
    uint32_t exec_regime;              /* kont_ctx_gov_regime_t */
    uint32_t retention_bps;            /* [min_retention_bps..10000] */
    uint32_t active_shared_enabled;    /* 0 or 1 */
    uint32_t spine_pure_enabled;       /* 0 or 1 */
    uint32_t router_mass_bps;          /* [min_router_mass_bps..10000] */
    uint32_t dn_energy_mass_bps;       /* [min_dn_energy_mass_bps..10000] */
    uint32_t admit_accel_wave;         /* 0 = fail-closed host fallback, 1 = admit accelerator */
} kont_ctx_ceiling_decision_t;

/* REQ-EMMU-80: Fail-closed validation of active-shared + spine-pure configuration */
static inline int kont_active_shared_cfg_valid(const kont_active_shared_cfg_t *cfg) {
    if (!cfg) return 0;
    if (cfg->batch_tokens == 0u || cfg->top_k == 0u) return 0;
    if (cfg->router_mass_bps < KONT_ACTIVE_SH_MIN_ROUTER_MASS ||
        cfg->router_mass_bps > KONT_ACTIVE_SH_FULL_MASS_BPS) return 0;
    if (cfg->min_warmup_layers == 0u) return 0;
    if (cfg->group_cap == 0u || cfg->group_cap > KONT_ACTIVE_SH_MAX_GROUP_CAP) return 0;
    if (cfg->enable_active_shared > 1u || cfg->enable_spine_pure_split > 1u || cfg->is_audit_mode > 1u) return 0;
    return 1;
}

/* REQ-EMMU-80: Effective dynamic router probability mass threshold.
 * Spine tokens, warmup layers (layer_idx < min_warmup_layers), and audit mode
 * ALWAYS receive 10000 bps (100% lossless full top-K routing immunity). */
static inline uint32_t kont_joint_router_mass_effective_bps(
    uint32_t configured_mass_bps,
    uint32_t layer_local_idx,
    uint32_t min_warmup_layers,
    uint32_t is_spine_token,
    uint32_t is_audit_mode)
{
    if (is_audit_mode != 0u || is_spine_token != 0u || layer_local_idx < min_warmup_layers) {
        return KONT_ACTIVE_SH_FULL_MASS_BPS;
    }
    if (configured_mass_bps < KONT_ACTIVE_SH_MIN_ROUTER_MASS ||
        configured_mass_bps >= KONT_ACTIVE_SH_FULL_MASS_BPS) {
        return KONT_ACTIVE_SH_FULL_MASS_BPS;
    }
    return configured_mass_bps;
}

/* REQ-EMMU-80: Determine whether a token must execute the Shared Expert.
 * Spine tokens, warmup layers, audit mode, non-bypassed tokens, and disabled
 * compaction mode ALWAYS execute Shared Expert (returns 1). */
static inline uint32_t kont_active_shared_token_exec(
    uint32_t enable_active_shared,
    uint32_t is_audit_mode,
    uint32_t layer_local_idx,
    uint32_t min_warmup_layers,
    uint32_t is_spine_token,
    uint32_t token_bypassed)
{
    if (enable_active_shared == 0u || is_audit_mode != 0u ||
        is_spine_token != 0u || layer_local_idx < min_warmup_layers) {
        return 1u;
    }
    return (token_bypassed != 0u) ? 0u : 1u;
}

/* REQ-EMMU-80: Effective compacted shared-expert token count and indirect grid Y */
static inline uint32_t kont_active_shared_effective_count(
    uint32_t batch_tokens,
    uint32_t raw_active_tokens,
    uint32_t spine_tokens,
    uint32_t enable_active_shared,
    uint32_t is_audit_mode,
    uint32_t layer_local_idx,
    uint32_t min_warmup_layers)
{
    uint32_t clamped_sp = (spine_tokens <= batch_tokens) ? spine_tokens : batch_tokens;
    if (enable_active_shared == 0u || is_audit_mode != 0u || layer_local_idx < min_warmup_layers) {
        return batch_tokens;
    }
    uint32_t act = (raw_active_tokens <= batch_tokens) ? raw_active_tokens : batch_tokens;
    if (act < clamped_sp) act = clamped_sp;
    return act;
}

static inline uint32_t kont_active_shared_grid_y(uint32_t active_tokens) {
    if (active_tokens == 0u) return 0u;
    return (active_tokens + (KONT_ACTIVE_SH_TILE_TOKENS - 1u)) / KONT_ACTIVE_SH_TILE_TOKENS;
}

/* REQ-EMMU-80: Spine-Pure Disjoint Group Partitioning for one expert.
 * Emits all protected Spine tokens into dedicated Spine-only groups first, and
 * all remaining non-Spine tokens into strictly Spine-free groups afterwards.
 * Guarantees:
 *   1. Exact token conservation: spine_tokens + non_spine_tokens == total_tokens.
 *   2. Zero Spine-tainted non-Spine groups when spine_pure_split == 1.
 *   3. Every Spine token resides in a group marked Spine-protected. */
static inline kont_spine_pure_partition_t kont_spine_pure_partition_expert(
    uint32_t total_tokens,
    uint32_t spine_tokens,
    uint32_t group_cap)
{
    kont_spine_pure_partition_t out;
    out.spine_groups = 0u;
    out.non_spine_groups = 0u;
    out.spine_tokens = 0u;
    out.non_spine_tokens = 0u;
    out.tainted_non_spine_groups = 0u;
    if (group_cap == 0u || total_tokens == 0u) return out;

    uint32_t sp = (spine_tokens <= total_tokens) ? spine_tokens : total_tokens;
    uint32_t ns = total_tokens - sp;
    out.spine_tokens = sp;
    out.non_spine_tokens = ns;
    out.spine_groups = (sp == 0u) ? 0u : ((sp + group_cap - 1u) / group_cap);
    out.non_spine_groups = (ns == 0u) ? 0u : ((ns + group_cap - 1u) / group_cap);
    out.tainted_non_spine_groups = 0u;
    return out;
}

/* REQ-EMMU-81: Fail-closed validation of Zero-Penalty Context Ceiling Governor config */
static inline int kont_ctx_ceiling_cfg_valid(const kont_ctx_ceiling_cfg_t *cfg) {
    if (!cfg) return 0;
    if (cfg->zero_penalty_ctx_tokens == 0u) return 0;
    if (cfg->hard_ceiling_ctx_tokens <= cfg->zero_penalty_ctx_tokens) return 0;
    if ((cfg->hard_ceiling_ctx_tokens - cfg->zero_penalty_ctx_tokens) > KONT_CTX_GOV_MAX_SPAN_TOKENS) return 0;
    if (cfg->min_retention_bps < KONT_CTX_GOV_MIN_RETENTION_BPS ||
        cfg->min_retention_bps > KONT_CTX_GOV_BPS_SCALE) return 0;
    if (cfg->surprisal_full_bps == 0u || cfg->surprisal_full_bps > KONT_CTX_GOV_BPS_SCALE) return 0;
    if (cfg->min_live_avail_mib < KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB) return 0;
    if (cfg->eff_core_ctx_limit > cfg->zero_penalty_ctx_tokens) return 0;
    if (cfg->min_router_mass_bps < KONT_ACTIVE_SH_MIN_ROUTER_MASS ||
        cfg->min_router_mass_bps > KONT_CTX_GOV_BPS_SCALE) return 0;
    if (cfg->min_dn_energy_mass_bps < KONT_ACTIVE_SH_MIN_ROUTER_MASS ||
        cfg->min_dn_energy_mass_bps > KONT_CTX_GOV_BPS_SCALE) return 0;
    return 1;
}

/* REQ-EMMU-81: Continuous Zero-Penalty Context Ceiling Governor Evaluation.
 * Properties verified across SysML v2, Lean 4, Quint, and CBMC:
 *   1. Desktop Smoothness #1: os_pressure_level > 0 or live_avail_mib < min_live_avail_mib
 *      ALWAYS forces admit_accel_wave = 0 (fail-closed host efficiency fallback).
 *   2. Audit-Exact Immunity: is_audit_mode != 0 ALWAYS locks retention_bps = 10000,
 *      active_shared_enabled = 0, router_mass_bps = 10000, dn_energy_mass_bps = 10000.
 *   3. Zero-Penalty Regime: context_tokens <= zero_penalty_ctx_tokens with nominal
 *      pressure ALWAYS yields retention_bps = 10000 (zero context truncation penalty).
 *   4. Smooth Monotone Retention & Surprisal Lift: for context_tokens above
 *      zero_penalty_ctx_tokens, retention_bps interpolates continuously in
 *      [min_retention_bps .. 10000], monotonically non-increasing in context_tokens
 *      and monotonically non-decreasing in wave_surprisal_bps. */
static inline int kont_ctx_ceiling_governor_eval(
    const kont_ctx_ceiling_cfg_t *cfg,
    const kont_ctx_ceiling_obs_t *obs,
    kont_ctx_ceiling_decision_t *out)
{
    if (!kont_ctx_ceiling_cfg_valid(cfg) || !obs || !out) return -1;
    if (obs->wave_surprisal_bps > KONT_CTX_GOV_BPS_SCALE || obs->is_audit_mode > 1u) return -1;

    /* 1. Desktop Smoothness #1: Fail-Closed Memory-Pressure Admission Gate */
    uint32_t admit = (obs->os_pressure_level == 0u && obs->live_avail_mib >= cfg->min_live_avail_mib) ? 1u : 0u;
    out->admit_accel_wave = admit;

    /* 2. Semantic Execution Regime Selection */
    if (admit == 0u) {
        out->exec_regime = (uint32_t)KONT_CTX_GOV_REGIME_EFFICIENCY_HOST;
    } else if (obs->context_tokens <= cfg->eff_core_ctx_limit && obs->wave_surprisal_bps < cfg->surprisal_full_bps) {
        out->exec_regime = (uint32_t)KONT_CTX_GOV_REGIME_EFFICIENCY_HOST;
    } else if (obs->context_tokens <= cfg->zero_penalty_ctx_tokens) {
        out->exec_regime = (uint32_t)KONT_CTX_GOV_REGIME_PERFORMANCE_HOST;
    } else {
        out->exec_regime = (uint32_t)KONT_CTX_GOV_REGIME_PYRAMID_ACCEL;
    }

    /* 3. Audit-Exact Mode: 100% Lossless Lock */
    if (obs->is_audit_mode != 0u) {
        out->retention_bps = KONT_CTX_GOV_BPS_SCALE;
        out->active_shared_enabled = 0u;
        out->spine_pure_enabled = 1u;
        out->router_mass_bps = KONT_CTX_GOV_BPS_SCALE;
        out->dn_energy_mass_bps = KONT_CTX_GOV_BPS_SCALE;
        return 0;
    }

    /* 4. Continuous Context-Pressure & Surprisal-Lifted Retention [min_retention_bps .. 10000] */
    uint32_t ret_bps = KONT_CTX_GOV_BPS_SCALE;
    if (obs->context_tokens > cfg->zero_penalty_ctx_tokens) {
        uint32_t span_ctx = cfg->hard_ceiling_ctx_tokens - cfg->zero_penalty_ctx_tokens;
        uint32_t over = obs->context_tokens - cfg->zero_penalty_ctx_tokens;
        if (over > span_ctx) over = span_ctx;
        uint32_t drop_span = KONT_CTX_GOV_BPS_SCALE - cfg->min_retention_bps;
        /* Overflow-safe 32-bit division: over <= 262144 and drop_span <= 7500 => product <= 1.966e9 < 2^32 */
        uint32_t ctx_drop = (over * drop_span) / span_ctx;
        uint32_t base_ret = KONT_CTX_GOV_BPS_SCALE - ctx_drop;

        /* Surprisal lift: deficit <= 7500, eff_surp <= 10000 => product <= 7.5e7 < 2^32 */
        uint32_t eff_surp = (obs->wave_surprisal_bps >= cfg->surprisal_full_bps)
                                ? cfg->surprisal_full_bps
                                : obs->wave_surprisal_bps;
        uint32_t deficit = KONT_CTX_GOV_BPS_SCALE - base_ret;
        uint32_t lift = (deficit * eff_surp) / cfg->surprisal_full_bps;
        ret_bps = base_ret + lift;
        if (ret_bps < cfg->min_retention_bps) ret_bps = cfg->min_retention_bps;
        if (ret_bps > KONT_CTX_GOV_BPS_SCALE) ret_bps = KONT_CTX_GOV_BPS_SCALE;
    }

    out->retention_bps = ret_bps;
    out->active_shared_enabled = 1u;
    out->spine_pure_enabled = 1u;

    /* 5. Continuous Router-Mass & Block-Sparse Energy Budget coupled to Retention */
    uint32_t r_span = KONT_CTX_GOV_BPS_SCALE - cfg->min_router_mass_bps;
    uint32_t d_span = KONT_CTX_GOV_BPS_SCALE - cfg->min_dn_energy_mass_bps;
    uint32_t r_drop = KONT_CTX_GOV_BPS_SCALE - ret_bps;
    out->router_mass_bps = KONT_CTX_GOV_BPS_SCALE - ((r_drop * r_span) / KONT_CTX_GOV_BPS_SCALE);
    out->dn_energy_mass_bps = KONT_CTX_GOV_BPS_SCALE - ((r_drop * d_span) / KONT_CTX_GOV_BPS_SCALE);
    if (out->router_mass_bps < cfg->min_router_mass_bps) out->router_mass_bps = cfg->min_router_mass_bps;
    if (out->dn_energy_mass_bps < cfg->min_dn_energy_mass_bps) out->dn_energy_mass_bps = cfg->min_dn_energy_mass_bps;
    return 0;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_ACTIVE_SHARED_CTX_GOVERNOR_H */
