/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Single-Source Formal Contract Header for ADR-0115:
 *   13-Lever Graded-K & Block-Sparse-DN Mega-Wave Engine x Online Fixed-Point
 *   Integer EMA Self-Calibrating Multi-Session Serving Plane
 *   (`csrc/include/kont_emmu_graded_sparse_serving_bridge.h`, `policy_bits == 0`).
 *
 * Composes `ADR-0112` (`kont_emmu_convergence_zerospill_bridge.h`),
 * `ADR-0114` (`kont_emmu_adaptive_serving_governor.h`), and upstream
 * `REQ-EMMU-78..79` (`kont_emmu_graded_k_block_sparse.h`) under formally
 * proven single-source contracts shared verbatim with CBMC 6.11.0 harnesses:
 *   1. 13-Lever Compositional Plan & Total Audit-Exact Closure:
 *      - `audit_exact != 0 => eff_conv_tau_bps == 0 && eff_graded_ceil_bps == 0
 *        && eff_graded_floor == 0 && eff_dn_mass_bps == 10000 && use_q2_cold == 0
 *        && pyramid_active == 0`.
 *      - `use_compact_act == 0 => eff_graded_ceil_bps == 0 && eff_graded_floor == 0
 *        && eff_dn_mass_bps == 10000`.
 *   2. Deterministic Fixed-Point Integer EMA (`alpha = 1/4`, zero float drift):
 *      - `ema_next = (3 * clamp(prev) + clamp(obs) + 2) / 4`.
 *      - Range-invariant (`min <= ema_next <= max`), convex-hull-bounded,
 *        monotone in `obs`, and exact fixed-point (`obs == prev => next == prev`).
 *   3. Closed-Loop CEGAR Dirty-Rate Margin Auto-Tightening Controller:
 *      - Audit-Exact locks `margin = max_margin`.
 *      - `dirty_rate_bps > target_dirty_bps` strictly tightens `margin` up to `max_margin`.
 *      - Sustained `dirty == 0` streak (`>= relax_streak_min`) relaxes `margin`
 *        bounded below by `min_margin` and resets streak for rate-limited decay.
 *
 * Strictly zero policy bits in C, zero hardcoded model names or layer counts,
 * and zero env-var reads.
 */
#ifndef KONT_EMMU_GRADED_SPARSE_SERVING_BRIDGE_H
#define KONT_EMMU_GRADED_SPARSE_SERVING_BRIDGE_H

#include <stdint.h>
#include <stddef.h>
#include "kont_emmu_graded_k_block_sparse.h"
#include "kont_emmu_convergence_zerospill_bridge.h"
#include "kont_emmu_adaptive_serving_governor.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_GSS_CAP_GRADED_K_ROUTING     (1u << 0)
#define KONT_GSS_CAP_BLK_SPARSE_DN        (1u << 1)
#define KONT_GSS_CAP_INT_EMA_GOVERNOR     (1u << 2)
#define KONT_GSS_CAP_CEGAR_MARGIN_ADAPT   (1u << 3)
#define KONT_GSS_CAP_AUDIT_CLOSURE_13L    (1u << 4)

#define KONT_GSS_EMA_MIN_US               1u
#define KONT_GSS_EMA_MAX_US               10000000ULL
#define KONT_GSS_MIN_MARGIN_MILLI         10u
#define KONT_GSS_MAX_MARGIN_MILLI         2000u

typedef struct {
    kont_czw_exec_plan_t base;
    uint32_t eff_graded_ceil_bps;
    uint32_t eff_graded_floor;
    uint32_t eff_dn_mass_bps;
    uint32_t eff_dn_min_blocks;
    uint32_t use_graded_k;
    uint32_t use_blk_sparse_dn;
} kont_gss_13lever_plan_t;

typedef struct {
    uint64_t ema_gpu_us;
    uint64_t ema_lmhead_us;
    uint64_t ema_spawn_us;
    uint64_t waves_observed;
} kont_gss_ema_state_t;

typedef struct {
    uint32_t next_margin_milli;
    uint32_t next_clean_streak;
    uint32_t dirty_rate_bps;
    uint32_t action; /* 0 = hold, 1 = tighten, 2 = relax, 3 = audit_lock */
} kont_gss_margin_step_t;

static inline uint64_t kont_gss_clamp_u64(uint64_t v, uint64_t lo, uint64_t hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

/* 1. Compositional 13-Lever Plan & Total Audit-Exact Closure Gate:
 *    Composes ADR-0112 (11 levers) + REQ-EMMU-78 (Graded-K) + REQ-EMMU-79
 *    (K64 Block-Sparse DN). Guarantees exact parity with Metal 3 host validator
 *    `kont_vpt_validate_graded_blk_sparse_cfg` (`use_compact_act != 0` required). */
static inline int32_t kont_gss_plan_13lever_wave(
    uint32_t b_unique,
    uint32_t layer_count,
    uint32_t hidden_dim,
    uint32_t sparse_ffn_dim,
    uint32_t top_k,
    uint32_t tenant_domain,
    uint32_t n_waves,
    uint32_t n_banks,
    uint32_t per_bank_ws_mib,
    uint32_t live_avail_mib,
    uint32_t min_headroom_mib,
    uint32_t os_pressure_level,
    uint32_t flags,
    uint32_t req_conv_tau_bps,
    uint32_t req_conv_streak,
    uint32_t req_use_q2_cold,
    uint32_t l_ctx_tokens,
    uint32_t gpu_wall_us,
    uint32_t req_graded_ceil_bps,
    uint32_t req_graded_floor,
    uint32_t req_dn_mass_bps,
    uint32_t req_dn_min_blocks,
    kont_gss_13lever_plan_t *out_plan)
{
    if (!out_plan || top_k == 0u) return 0;
    uint32_t nk64 = sparse_ffn_dim >> 6u;
    if (nk64 == 0u || nk64 > KONT_BLK_SPARSE_MAX_BLOCKS) return 0;

    if (!kont_czw_plan_execution(
            b_unique, layer_count, hidden_dim, sparse_ffn_dim,
            tenant_domain, n_waves, n_banks, per_bank_ws_mib,
            live_avail_mib, min_headroom_mib, os_pressure_level,
            flags, req_conv_tau_bps, req_conv_streak, req_use_q2_cold,
            l_ctx_tokens, gpu_wall_us, &out_plan->base)) {
        return 0;
    }

    uint32_t audit_exact = (flags & KONT_CZW_FLAG_AUDIT_EXACT) ? 1u : 0u;
    uint32_t use_compact = out_plan->base.use_compact_act;

    if (audit_exact != 0u || use_compact == 0u) {
        out_plan->eff_graded_ceil_bps = 0u;
        out_plan->eff_graded_floor    = 0u;
        out_plan->eff_dn_mass_bps     = KONT_BLK_SPARSE_FULL_MASS_BPS;
        out_plan->eff_dn_min_blocks   = nk64;
        out_plan->use_graded_k        = 0u;
        out_plan->use_blk_sparse_dn   = 0u;
        return 1;
    }

    /* Validate REQ-EMMU-78 Continuous Graded-K Budgeting */
    uint32_t eff_gc = 0u, eff_gf = 0u, use_gk = 0u;
    if (req_graded_ceil_bps != 0u || req_graded_floor != 0u) {
        if (!kont_graded_k_cfg_valid(top_k, out_plan->base.eff_conv_tau_bps,
                                     req_graded_ceil_bps, req_graded_floor, 1u)) {
            return 0;
        }
        eff_gc = req_graded_ceil_bps;
        eff_gf = req_graded_floor;
        use_gk = (eff_gc != 0u && eff_gf != 0u) ? 1u : 0u;
    }

    /* Validate REQ-EMMU-79 Same-Layer Activation-Energy K64 Block-Sparse DN */
    uint32_t eff_dm = KONT_BLK_SPARSE_FULL_MASS_BPS;
    uint32_t eff_dmin = (req_dn_min_blocks > 0u) ? req_dn_min_blocks : 1u;
    uint32_t use_dn = 0u;
    if (req_dn_mass_bps != 0u) {
        if (!kont_blk_sparse_dn_cfg_valid(nk64, req_dn_mass_bps, eff_dmin)) {
            return 0;
        }
        eff_dm = req_dn_mass_bps;
        if (eff_dm < KONT_BLK_SPARSE_FULL_MASS_BPS) {
            use_dn = 1u;
        } else {
            eff_dmin = nk64;
        }
    } else {
        eff_dmin = nk64;
    }

    out_plan->eff_graded_ceil_bps = eff_gc;
    out_plan->eff_graded_floor    = eff_gf;
    out_plan->eff_dn_mass_bps     = eff_dm;
    out_plan->eff_dn_min_blocks   = eff_dmin;
    out_plan->use_graded_k        = use_gk;
    out_plan->use_blk_sparse_dn   = use_dn;
    return 1;
}

/* 2. Deterministic Fixed-Point Integer EMA (`alpha = 1/4`, zero float drift):
 *    `ema_next = (3 * prev_c + obs_c + 2) / 4`.
 *    Guarantees:
 *      - `min_us <= ema_next <= max_us`
 *      - `min(prev_c, obs_c) <= ema_next <= max(prev_c, obs_c)`
 *      - `obs_c == prev_c => ema_next == prev_c`
 *      - Monotone non-decreasing in `obs_us`. */
static inline int32_t kont_gss_ema_update_us(
    uint64_t prev_us,
    uint64_t obs_us,
    uint64_t min_us,
    uint64_t max_us,
    uint64_t *out_next_us)
{
    if (!out_next_us || min_us > max_us || max_us > KONT_GSS_EMA_MAX_US) return 0;
    uint64_t p = kont_gss_clamp_u64(prev_us, min_us, max_us);
    uint64_t o = kont_gss_clamp_u64(obs_us, min_us, max_us);
    uint64_t next = (3ULL * p + o + 2ULL) >> 2u;
    *out_next_us = kont_gss_clamp_u64(next, min_us, max_us);
    return 1;
}

/* 3. Self-Calibrating UMA Head Dispatch using Online Integer EMA State:
 *    Updates `state` with live observed `(obs_gpu_us, obs_lmhead_us, obs_spawn_us)`
 *    and delegates to `kont_asg_select_head_dispatch_mode` for dominant latency. */
static inline int32_t kont_gss_calibrate_and_select_dispatch(
    kont_gss_ema_state_t *state,
    uint64_t obs_gpu_us,
    uint64_t obs_lmhead_us,
    uint64_t obs_spawn_us,
    uint32_t audit_exact,
    kont_asg_head_dispatch_plan_t *out_plan)
{
    if (!state || !out_plan || obs_gpu_us == 0ULL) return 0;
    uint64_t ng = 0ULL, nh = 0ULL, ns = 0ULL;
    if (state->waves_observed == 0ULL) {
        ng = kont_gss_clamp_u64(obs_gpu_us, KONT_GSS_EMA_MIN_US, KONT_GSS_EMA_MAX_US);
        nh = kont_gss_clamp_u64(obs_lmhead_us, 0ULL, KONT_GSS_EMA_MAX_US);
        ns = kont_gss_clamp_u64(obs_spawn_us, 0ULL, KONT_GSS_EMA_MAX_US);
    } else {
        if (!kont_gss_ema_update_us(state->ema_gpu_us, obs_gpu_us,
                                    KONT_GSS_EMA_MIN_US, KONT_GSS_EMA_MAX_US, &ng) ||
            !kont_gss_ema_update_us(state->ema_lmhead_us, obs_lmhead_us,
                                    0ULL, KONT_GSS_EMA_MAX_US, &nh) ||
            !kont_gss_ema_update_us(state->ema_spawn_us, obs_spawn_us,
                                    0ULL, KONT_GSS_EMA_MAX_US, &ns)) {
            return 0;
        }
    }
    state->ema_gpu_us     = ng;
    state->ema_lmhead_us  = nh;
    state->ema_spawn_us   = ns;
    state->waves_observed = state->waves_observed + 1ULL;
    return kont_asg_select_head_dispatch_mode(ng, nh, ns, audit_exact, out_plan);
}

/* 4. Closed-Loop CEGAR Dirty-Rate Margin Auto-Tightening Controller:
 *    Strictly preserves `min_margin_milli <= next_margin_milli <= max_margin_milli`,
 *    locks `max_margin_milli` under Audit-Exact, tightens monotonically whenever
 *    `dirty_rate_bps > target_dirty_bps`, and rate-limits relaxation via `relax_streak_min`. */
static inline int32_t kont_gss_cegar_adapt_margin(
    uint32_t cur_margin_milli,
    uint32_t min_margin_milli,
    uint32_t max_margin_milli,
    uint32_t step_up_milli,
    uint32_t step_down_milli,
    uint32_t n_reqs,
    uint32_t dirty_count,
    uint32_t target_dirty_bps,
    uint32_t cur_clean_streak,
    uint32_t relax_streak_min,
    uint32_t audit_exact,
    kont_gss_margin_step_t *out_step)
{
    if (!out_step) return 0;
    if (n_reqs == 0u || n_reqs > KONT_E2E_MAX_REQS || dirty_count > n_reqs) return 0;
    if (min_margin_milli < KONT_GSS_MIN_MARGIN_MILLI ||
        min_margin_milli > max_margin_milli ||
        max_margin_milli > KONT_GSS_MAX_MARGIN_MILLI) {
        return 0;
    }
    if (target_dirty_bps > 10000u || relax_streak_min == 0u || relax_streak_min > 64u) return 0;
    if (step_up_milli > max_margin_milli || step_down_milli > max_margin_milli) return 0;

    uint32_t cur = cur_margin_milli;
    if (cur < min_margin_milli) cur = min_margin_milli;
    if (cur > max_margin_milli) cur = max_margin_milli;

    uint32_t dirty_bps = (uint32_t)(((uint64_t)dirty_count * 10000ULL) / (uint64_t)n_reqs);
    out_step->dirty_rate_bps = dirty_bps;

    if (audit_exact != 0u) {
        out_step->next_margin_milli = max_margin_milli;
        out_step->next_clean_streak = 0u;
        out_step->action            = 3u;
        return 1;
    }

    if (dirty_bps > target_dirty_bps) {
        uint32_t grown = (cur + step_up_milli > max_margin_milli)
                         ? max_margin_milli : (cur + step_up_milli);
        out_step->next_margin_milli = grown;
        out_step->next_clean_streak = 0u;
        out_step->action            = 1u;
        return 1;
    }

    if (dirty_count == 0u) {
        uint32_t streak = (cur_clean_streak < 64u) ? (cur_clean_streak + 1u) : 64u;
        if (streak >= relax_streak_min) {
            uint32_t shrunk = (cur > min_margin_milli + step_down_milli)
                              ? (cur - step_down_milli) : min_margin_milli;
            out_step->next_margin_milli = shrunk;
            out_step->next_clean_streak = 0u;
            out_step->action            = 2u;
            return 1;
        }
        out_step->next_margin_milli = cur;
        out_step->next_clean_streak = streak;
        out_step->action            = 0u;
        return 1;
    }

    out_step->next_margin_milli = cur;
    out_step->next_clean_streak = 0u;
    out_step->action            = 0u;
    return 1;
}

/* Exported C11 ABI (`csrc/core/substrate_convergence_zerospill_wave.c`) */
uint32_t kont_substrate_gss_caps(void);

/* Execute 13-Lever Graded-K + K64 Block-Sparse-DN Mega-Wave Ring:
 * cfg_u32_26:
 *   [0..21] identical to `kont_substrate_czw_execute_ring` (`cfg_u32_22`), plus:
 *   [22] graded_k_ceil_bps (REQ-EMMU-78, 0 = disabled)
 *   [23] graded_k_floor    (REQ-EMMU-78, 0 = disabled)
 *   [24] dn_block_energy_mass_bps (REQ-EMMU-79, 0 or 10000 = dense)
 *   [25] dn_min_active_blocks     (REQ-EMMU-79, 1..sparse_ffn_dim/64)
 * out_f64_4: [0]=total_gpu_ms, [1]=wall_ms, [2]=eff_tok_per_sec, [3]=saved_act_mib
 * out_u32_11:
 *   [0..8] identical to `kont_substrate_czw_execute_ring` (`out_u32_9`), plus:
 *   [9]  eff_graded_ceil_bps (0 in Audit-Exact or disabled)
 *   [10] eff_dn_mass_bps     (10000 in Audit-Exact or dense) */
int32_t kont_substrate_czw_execute_ring_v13(void *handle,
                                            const float *x_logical,
                                            const uint32_t *tokens,
                                            const uint32_t *req_domains,
                                            const uint64_t *req_policy_seals,
                                            const uint32_t *logical_spine_bits,
                                            uint32_t logical_spine_words,
                                            const float *logical_surprisal,
                                            const uint32_t *cfg_u32_26,
                                            uint64_t base_epoch,
                                            float *y_final_out,
                                            double *out_f64_4,
                                            uint32_t *out_u32_11);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_GRADED_SPARSE_SERVING_BRIDGE_H */
