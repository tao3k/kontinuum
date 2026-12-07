/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC 6.11.0 Bit-Accurate Bounded Model Checking Harness for ADR-0116:
 *   Context-Governed Active-Shared & Spine-Pure Mega-Wave Contract
 *   (`csrc/include/kont_emmu_ctx_governed_wave_bridge.h`).
 *
 * Directly `#include`s production header `kont_emmu_ctx_governed_wave_bridge.h`.
 * Verified via FunFlow Native C11 proc_pidinfo OOM Guard (BASE + 8/8 mutants).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --div-by-zero-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_ALLOW_ZERO_OR_OVERFLOW_TENANT MUTANT_ALLOW_PRESSURE_ACCEL_ADMIT MUTANT_ALLOW_ACTIVE_SHARED_UNDER_AUDIT MUTANT_SKIP_COMPACT_ACT_GATE MUTANT_ALLOW_KMIN_BELOW_TOPK_AT_FULL_MASS MUTANT_ALLOW_KMIN_ZERO MUTANT_SKIP_SURPRISAL_LIFT_DN_CLOSURE MUTANT_ALLOW_ASYNC_HEAD_UNDER_PRESSURE
 */

#include <assert.h>
#include <stdint.h>

#include "kont_emmu_ctx_governed_wave_bridge.h"

extern uint32_t nondet_uint32(void);
extern uint64_t nondet_uint64(void);

static kont_ctx_ceiling_cfg_t make_std_cfg(void)
{
    kont_ctx_ceiling_cfg_t c;
    c.zero_penalty_ctx_tokens = 32768u;
    c.hard_ceiling_ctx_tokens = 131072u;
    c.min_retention_bps       = 2500u;
    c.surprisal_full_bps      = 8000u;
    c.min_live_avail_mib      = 4096u;
    c.eff_core_ctx_limit      = 8192u;
    c.min_router_mass_bps     = 7500u;
    c.min_dn_energy_mass_bps  = 7500u;
    return c;
}

int main(void)
{
    /* 1. Strict u32 Tenant Seal (F12 aligned) */
    uint64_t bad_t = nondet_uint64();
    __CPROVER_assume(bad_t == 0ULL || bad_t > KONT_CGW_MAX_TENANT_DOMAIN);
    uint32_t v_bad = kont_cgw_validate_tenant_domain(bad_t);
#ifdef MUTANT_ALLOW_ZERO_OR_OVERFLOW_TENANT
    v_bad = 1u;
#endif
    assert(v_bad == 0u);

    uint64_t good_t = nondet_uint64();
    __CPROVER_assume(good_t >= 1ULL && good_t <= KONT_CGW_MAX_TENANT_DOMAIN);
    assert(kont_cgw_validate_tenant_domain(good_t) == 1u);

    /* 2. Desktop Smoothness #1: OS Pressure or Low Headroom Forces Fail-Closed Fallback */
    kont_ctx_ceiling_cfg_t cfg = make_std_cfg();
    kont_ctx_ceiling_obs_t p_obs;
    p_obs.context_tokens     = 65536u;
    p_obs.wave_surprisal_bps = 1000u;
    p_obs.live_avail_mib     = nondet_uint32();
    p_obs.total_ram_mib      = 32768u;
    p_obs.os_pressure_level  = nondet_uint32();
    p_obs.is_audit_mode      = 0u;
    __CPROVER_assume(p_obs.os_pressure_level <= 2u && p_obs.live_avail_mib <= 32768u);
    __CPROVER_assume(p_obs.os_pressure_level > 0u || p_obs.live_avail_mib < cfg.min_live_avail_mib);

    kont_cgw_wave_plan_t p_plan;
    uint32_t flags_all = KONT_CZW_FLAG_MERKLE | KONT_CZW_FLAG_DECOUPLED_DAG |
                         KONT_CZW_FLAG_PAR_ZEROSPILL | KONT_CZW_FLAG_COMPACT_ACT;
    int ok_p = kont_cgw_plan_governed_wave(
        512u, 16u, 512u, 512u, 8u, good_t, 4u, 2u, 128u, flags_all,
        150u, 3u, 1u, 8500u, 2u, 8500u, 1u, 1u, 1u, 2u, &cfg, &p_obs, &p_plan);
    assert(ok_p == 1);
#ifdef MUTANT_ALLOW_PRESSURE_ACCEL_ADMIT
    p_plan.admit_accel_wave = 1u;
#endif
    assert(p_plan.admit_accel_wave == 0u);
    assert(p_plan.exec_regime == (uint32_t)KONT_CTX_GOV_REGIME_EFFICIENCY_HOST);
    assert(p_plan.use_active_shared == 0u);
    assert(p_plan.use_spine_pure == 0u);
    assert(p_plan.eff_router_mass_bps == KONT_ACTIVE_SH_FULL_MASS_BPS);
    assert(p_plan.eff_k_min == 8u);
    assert(p_plan.use_blk_sparse_dn == 0u);

    /* 3. Audit-Exact Total Closure */
    kont_ctx_ceiling_obs_t a_obs;
    a_obs.context_tokens     = 98304u;
    a_obs.wave_surprisal_bps = 500u;
    a_obs.live_avail_mib     = 16384u;
    a_obs.total_ram_mib      = 32768u;
    a_obs.os_pressure_level  = 0u;
    a_obs.is_audit_mode      = 1u;

    kont_cgw_wave_plan_t a_plan;
    int ok_a = kont_cgw_plan_governed_wave(
        512u, 16u, 512u, 512u, 8u, good_t, 4u, 2u, 128u, flags_all,
        150u, 3u, 1u, 8500u, 2u, 8500u, 1u, 1u, 1u, 2u, &cfg, &a_obs, &a_plan);
    assert(ok_a == 1);
#ifdef MUTANT_ALLOW_ACTIVE_SHARED_UNDER_AUDIT
    a_plan.use_active_shared = 1u;
#endif
    assert(a_plan.admit_accel_wave == 1u);
    assert(a_plan.retention_bps == KONT_CTX_GOV_BPS_SCALE);
    assert(a_plan.use_active_shared == 0u);
    assert(a_plan.eff_router_mass_bps == KONT_ACTIVE_SH_FULL_MASS_BPS);
    assert(a_plan.eff_k_min == 8u);
    assert(a_plan.eff_dn_mass_bps == KONT_ACTIVE_SH_FULL_MASS_BPS);
    assert(a_plan.use_blk_sparse_dn == 0u);
    assert(a_plan.graded_plan.base.eff_conv_tau_bps == 0u);
    assert(a_plan.graded_plan.eff_graded_ceil_bps == 0u);

    /* 4. Compact-Act Hardware Prerequisite */
    kont_ctx_ceiling_obs_t n_obs;
    n_obs.context_tokens     = 98304u;
    n_obs.wave_surprisal_bps = 1000u;
    n_obs.live_avail_mib     = 16384u;
    n_obs.total_ram_mib      = 32768u;
    n_obs.os_pressure_level  = 0u;
    n_obs.is_audit_mode      = 0u;

    uint32_t flags_no_compact = KONT_CZW_FLAG_MERKLE | KONT_CZW_FLAG_DECOUPLED_DAG |
                                KONT_CZW_FLAG_PAR_ZEROSPILL;
    kont_cgw_wave_plan_t nc_plan;
    int ok_nc = kont_cgw_plan_governed_wave(
        512u, 16u, 512u, 512u, 8u, good_t, 4u, 2u, 128u, flags_no_compact,
        150u, 3u, 1u, 8500u, 2u, 8500u, 1u, 1u, 1u, 2u, &cfg, &n_obs, &nc_plan);
    assert(ok_nc == 1);
#ifdef MUTANT_SKIP_COMPACT_ACT_GATE
    nc_plan.use_active_shared = 1u;
#endif
    assert(nc_plan.use_active_shared == 0u);
    assert(nc_plan.use_spine_pure == 0u);
    assert(nc_plan.use_blk_sparse_dn == 0u);

    /* 5. Effective k_min Bounds, Full-Mass Closure & Monotonicity */
    uint32_t tk = nondet_uint32();
    uint32_t rk = nondet_uint32();
    uint32_t r1 = nondet_uint32();
    uint32_t r2 = nondet_uint32();
    __CPROVER_assume(tk >= 1u && tk <= 16u);
    __CPROVER_assume(rk <= 16u);
    __CPROVER_assume(r1 >= 5000u && r1 <= 10000u);
    __CPROVER_assume(r2 >= r1 && r2 <= 10000u);

    uint32_t k_full = kont_cgw_compose_effective_k_min(tk, rk, 10000u, 0u);
#ifdef MUTANT_ALLOW_KMIN_BELOW_TOPK_AT_FULL_MASS
    if (tk > 1u) k_full = tk - 1u;
#endif
    assert(k_full == tk);

    uint32_t k1 = kont_cgw_compose_effective_k_min(tk, rk, r1, 0u);
    uint32_t k2 = kont_cgw_compose_effective_k_min(tk, rk, r2, 0u);
#ifdef MUTANT_ALLOW_KMIN_ZERO
    k1 = 0u;
#endif
    assert(k1 >= 1u && k1 <= tk);
    assert(k2 >= 1u && k2 <= tk);
    assert(k1 <= k2);

    /* 6. Surprisal Lift Immunity Restores Lossless Retention, Router Mass & DN Mass */
    kont_ctx_ceiling_obs_t s_obs = n_obs;
    s_obs.wave_surprisal_bps = 9000u;
    kont_cgw_wave_plan_t s_plan;
    int ok_s = kont_cgw_plan_governed_wave(
        512u, 16u, 512u, 512u, 8u, good_t, 4u, 2u, 128u, flags_all,
        150u, 3u, 1u, 8500u, 2u, 8500u, 1u, 1u, 1u, 2u, &cfg, &s_obs, &s_plan);
    assert(ok_s == 1);
#ifdef MUTANT_SKIP_SURPRISAL_LIFT_DN_CLOSURE
    s_plan.eff_dn_mass_bps = 8500u;
#endif
    assert(s_plan.retention_bps == KONT_CTX_GOV_BPS_SCALE);
    assert(s_plan.eff_router_mass_bps == KONT_ACTIVE_SH_FULL_MASS_BPS);
    assert(s_plan.eff_k_min == 8u);
    assert(s_plan.eff_dn_mass_bps == KONT_ACTIVE_SH_FULL_MASS_BPS);
    assert(s_plan.use_blk_sparse_dn == 0u);

    /* 7. Pressure-Coupled Governed Online EMA Head Dispatch */
    kont_gss_ema_state_t ema;
    ema.ema_gpu_us = 3500u;
    ema.ema_lmhead_us = 3200u;
    ema.ema_spawn_us = 1200u;
    ema.waves_observed = 4u;

    kont_cgw_governed_dispatch_t gd;
    int ok_d = kont_cgw_governed_dispatch_step(0u, 3500u, 3200u, 1200u, 0u, &ema, &gd);
    assert(ok_d == 1);
#ifdef MUTANT_ALLOW_ASYNC_HEAD_UNDER_PRESSURE
    gd.dispatch_plan.dispatch_mode = KONT_ASG_MODE_ASYNC_OVERLAP;
#endif
    assert(gd.dispatch_plan.dispatch_mode == KONT_ASG_MODE_INLINE);
    assert(gd.forced_inline_by_pressure == 1u);

    return 0;
}
