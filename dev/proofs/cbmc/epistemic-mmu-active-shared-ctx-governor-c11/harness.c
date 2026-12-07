/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking & 14-Mutant Red-Team Harness for:
 *   - REQ-EMMU-80: Active-Token Shared Expert Compaction, Spine-Pure Disjoint
 *                  Group Partitioning, and Spine-Immune Joint Convergence-Mass Routing
 *   - REQ-EMMU-81: Zero-Penalty Context Ceiling Governor
 */

#include <assert.h>
#include <stdint.h>
#include "csrc/include/kont_emmu_active_shared_ctx_governor.h"

#ifndef REDTEAM_MUTANT
#define REDTEAM_MUTANT 0
#endif

extern uint32_t nondet_u32(void);
extern void __CPROVER_assume(_Bool);

int main(void) {
    /* ---- 1. REQ-EMMU-80 Joint Router Mass & Active-Shared Immunity ---- */
    uint32_t cfg_mass   = nondet_u32();
    uint32_t layer_idx  = nondet_u32();
    uint32_t min_warm   = nondet_u32();
    uint32_t is_spine   = nondet_u32();
    uint32_t is_audit   = nondet_u32();
    uint32_t enable_sh  = nondet_u32();
    uint32_t tok_bypass = nondet_u32();
    __CPROVER_assume(cfg_mass <= 10000u);
    __CPROVER_assume(layer_idx <= 64u);
    __CPROVER_assume(min_warm >= 1u && min_warm <= 4u);
    __CPROVER_assume(is_spine <= 1u && is_audit <= 1u && enable_sh <= 1u && tok_bypass <= 1u);

    uint32_t eff_mass = kont_joint_router_mass_effective_bps(cfg_mass, layer_idx, min_warm, is_spine, is_audit);
#if REDTEAM_MUTANT == 1
    if (is_spine) eff_mass = cfg_mass; /* Mutant 1: breaks Spine router-mass immunity */
#elif REDTEAM_MUTANT == 2
    if (layer_idx < min_warm) eff_mass = cfg_mass; /* Mutant 2: breaks Warmup router-mass immunity */
#elif REDTEAM_MUTANT == 3
    if (is_audit) eff_mass = cfg_mass; /* Mutant 3: breaks Audit router-mass immunity */
#endif
    assert(eff_mass >= KONT_ACTIVE_SH_MIN_ROUTER_MASS && eff_mass <= KONT_ACTIVE_SH_FULL_MASS_BPS);
    if (is_spine != 0u) assert(eff_mass == KONT_ACTIVE_SH_FULL_MASS_BPS);
    if (layer_idx < min_warm) assert(eff_mass == KONT_ACTIVE_SH_FULL_MASS_BPS);
    if (is_audit != 0u) assert(eff_mass == KONT_ACTIVE_SH_FULL_MASS_BPS);

    uint32_t sh_exec = kont_active_shared_token_exec(enable_sh, is_audit, layer_idx, min_warm, is_spine, tok_bypass);
#if REDTEAM_MUTANT == 4
    if (is_spine && tok_bypass) sh_exec = 0u; /* Mutant 4: skips Shared Expert on Spine token */
#elif REDTEAM_MUTANT == 5
    if (is_audit && tok_bypass) sh_exec = 0u; /* Mutant 5: skips Shared Expert in Audit mode */
#elif REDTEAM_MUTANT == 6
    if (layer_idx < min_warm && tok_bypass) sh_exec = 0u; /* Mutant 6: skips Shared Expert on Layer 0 */
#endif
    if (is_spine != 0u || is_audit != 0u || layer_idx < min_warm || enable_sh == 0u || tok_bypass == 0u) {
        assert(sh_exec == 1u);
    }

    uint32_t batch_toks = nondet_u32();
    uint32_t raw_act    = nondet_u32();
    uint32_t sp_toks    = nondet_u32();
    __CPROVER_assume(batch_toks >= 1u && batch_toks <= 4096u);
    __CPROVER_assume(sp_toks <= batch_toks);
    __CPROVER_assume(raw_act <= 8192u);
    uint32_t eff_act = kont_active_shared_effective_count(batch_toks, raw_act, sp_toks, enable_sh, is_audit, layer_idx, min_warm);
#if REDTEAM_MUTANT == 7
    if (enable_sh && !is_audit && layer_idx >= min_warm) eff_act = (raw_act <= batch_toks) ? raw_act : batch_toks; /* Mutant 7: drops below spine_tokens */
#endif
    assert(eff_act >= sp_toks && eff_act <= batch_toks);
    if (is_audit != 0u || enable_sh == 0u || layer_idx < min_warm) assert(eff_act == batch_toks);
    uint32_t gy = kont_active_shared_grid_y(eff_act);
    if (eff_act > 0u) assert(gy * KONT_ACTIVE_SH_TILE_TOKENS >= eff_act);

    /* ---- 2. REQ-EMMU-80 Spine-Pure Disjoint Group Partitioning ---- */
    uint32_t e_tot = nondet_u32();
    uint32_t e_sp  = nondet_u32();
    uint32_t gcap  = nondet_u32();
    __CPROVER_assume(e_tot <= 512u && e_sp <= e_tot);
    __CPROVER_assume(gcap >= 1u && gcap <= 64u);
    kont_spine_pure_partition_t part = kont_spine_pure_partition_expert(e_tot, e_sp, gcap);
#if REDTEAM_MUTANT == 8
    if (e_sp > 0u && e_tot > e_sp) part.tainted_non_spine_groups = 1u; /* Mutant 8: leaks Spine taint into non-Spine group */
#elif REDTEAM_MUTANT == 9
    if (e_tot > 0u) part.non_spine_tokens = (part.non_spine_tokens > 0u) ? (part.non_spine_tokens - 1u) : 0u; /* Mutant 9: breaks token conservation */
#endif
    assert(part.spine_tokens + part.non_spine_tokens == e_tot);
    assert(part.tainted_non_spine_groups == 0u);
    assert(part.spine_groups * gcap >= part.spine_tokens);
    assert(part.non_spine_groups * gcap >= part.non_spine_tokens);

    /* ---- 3. REQ-EMMU-81 Zero-Penalty Context Ceiling Governor ---- */
    kont_ctx_ceiling_cfg_t gcfg;
    gcfg.zero_penalty_ctx_tokens = nondet_u32();
    gcfg.hard_ceiling_ctx_tokens = nondet_u32();
    gcfg.min_retention_bps       = nondet_u32();
    gcfg.surprisal_full_bps      = nondet_u32();
    gcfg.min_live_avail_mib      = nondet_u32();
    gcfg.eff_core_ctx_limit      = nondet_u32();
    gcfg.min_router_mass_bps     = nondet_u32();
    gcfg.min_dn_energy_mass_bps  = nondet_u32();

    __CPROVER_assume(gcfg.zero_penalty_ctx_tokens == 1024u);
    __CPROVER_assume(gcfg.hard_ceiling_ctx_tokens == 3072u);
    __CPROVER_assume(gcfg.min_retention_bps >= 2500u && gcfg.min_retention_bps <= 10000u);
    __CPROVER_assume(gcfg.surprisal_full_bps == 8000u);
    __CPROVER_assume(gcfg.min_live_avail_mib >= 2048u && gcfg.min_live_avail_mib <= 16384u);
    __CPROVER_assume(gcfg.eff_core_ctx_limit <= gcfg.zero_penalty_ctx_tokens);
    __CPROVER_assume(gcfg.min_router_mass_bps >= 5000u && gcfg.min_router_mass_bps <= 10000u);
    __CPROVER_assume(gcfg.min_dn_energy_mass_bps >= 5000u && gcfg.min_dn_energy_mass_bps <= 10000u);

    kont_ctx_ceiling_obs_t obs;
    obs.context_tokens     = nondet_u32();
    obs.wave_surprisal_bps = nondet_u32();
    obs.live_avail_mib     = nondet_u32();
    obs.total_ram_mib      = 32768u;
    obs.os_pressure_level  = nondet_u32();
    obs.is_audit_mode      = nondet_u32();
    __CPROVER_assume(obs.context_tokens <= 6000u);
    __CPROVER_assume(obs.wave_surprisal_bps <= 10000u);
    __CPROVER_assume(obs.live_avail_mib <= 32768u);
    __CPROVER_assume(obs.os_pressure_level <= 3u);
    __CPROVER_assume(obs.is_audit_mode <= 1u);

    kont_ctx_ceiling_decision_t dec;
    int rc = kont_ctx_ceiling_governor_eval(&gcfg, &obs, &dec);
    assert(rc == 0);
#if REDTEAM_MUTANT == 10
    if (obs.os_pressure_level > 0u) dec.admit_accel_wave = 1u; /* Mutant 10: ignores OS memory pressure */
#elif REDTEAM_MUTANT == 11
    if (obs.live_avail_mib < gcfg.min_live_avail_mib) dec.admit_accel_wave = 1u; /* Mutant 11: ignores low RAM headroom */
#elif REDTEAM_MUTANT == 12
    if (obs.is_audit_mode) dec.retention_bps = gcfg.min_retention_bps; /* Mutant 12: violates Audit-Exact retention lock */
#elif REDTEAM_MUTANT == 13
    if (obs.context_tokens <= gcfg.zero_penalty_ctx_tokens) dec.retention_bps = gcfg.min_retention_bps; /* Mutant 13: penalizes inside zero-penalty window */
#elif REDTEAM_MUTANT == 14
    if (!obs.is_audit_mode && obs.wave_surprisal_bps >= gcfg.surprisal_full_bps) dec.retention_bps = gcfg.min_retention_bps; /* Mutant 14: suppresses high-surprisal lift */
#endif
    if (obs.os_pressure_level > 0u || obs.live_avail_mib < gcfg.min_live_avail_mib) {
        assert(dec.admit_accel_wave == 0u);
        assert(dec.exec_regime == (uint32_t)KONT_CTX_GOV_REGIME_EFFICIENCY_HOST);
    }
    if (obs.is_audit_mode != 0u) {
        assert(dec.retention_bps == KONT_CTX_GOV_BPS_SCALE);
        assert(dec.active_shared_enabled == 0u);
        assert(dec.router_mass_bps == KONT_CTX_GOV_BPS_SCALE);
        assert(dec.dn_energy_mass_bps == KONT_CTX_GOV_BPS_SCALE);
    }
    if (obs.context_tokens <= gcfg.zero_penalty_ctx_tokens) {
        assert(dec.retention_bps == KONT_CTX_GOV_BPS_SCALE);
    }
    if (obs.wave_surprisal_bps >= gcfg.surprisal_full_bps) {
        assert(dec.retention_bps == KONT_CTX_GOV_BPS_SCALE);
    }
    assert(dec.retention_bps >= gcfg.min_retention_bps && dec.retention_bps <= KONT_CTX_GOV_BPS_SCALE);
    assert(dec.router_mass_bps >= gcfg.min_router_mass_bps && dec.router_mass_bps <= KONT_CTX_GOV_BPS_SCALE);
    assert(dec.dn_energy_mass_bps >= gcfg.min_dn_energy_mass_bps && dec.dn_energy_mass_bps <= KONT_CTX_GOV_BPS_SCALE);

    /* Fail-closed negative validation check */
    kont_ctx_ceiling_cfg_t bad_cfg = gcfg;
    bad_cfg.min_live_avail_mib = 512u;
    assert(kont_ctx_ceiling_governor_eval(&bad_cfg, &obs, &dec) == -1);
    return 0;
}
