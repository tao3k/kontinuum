/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC 6.11.0 Bit-Accurate Bounded Model Checking Harness for ADR-0117:
 *   Escape-Velocity Residual Compaction x Autonomous Cold-Tail VPT Residency
 *   x Anti-Trap Causal Firewall Closed-Loop Mega-Wave Contract
 *   (`csrc/include/kont_emmu_escape_residency_bridge.h`).
 *
 * Directly `#include`s production header `kont_emmu_escape_residency_bridge.h`.
 * Verified via FunFlow Native C11 proc_pidinfo OOM Guard (BASE + 9/9 mutants).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --div-by-zero-check --unwind 8 --unwinding-assertions
 * CBMC_MUTANTS: MUTANT_ERW_UNVERIFIED_FW_RESET MUTANT_ERW_SKIP_AUDIT_RESTORE MUTANT_ERW_IGNORE_PRESSURE_SUSPEND MUTANT_ERW_MIGRATE_BELOW_HOT_FLOOR MUTANT_ERW_QUARANTINE_ESCAPE MUTANT_ERW_AUDIT_ESCAPE MUTANT_ERW_UNVERIFIED_PLANE_B MUTANT_ERW_DRAFT_WINDOW_OVERFLOW MUTANT_ERW_ZERO_RESIDUAL
 */

#include <assert.h>
#include <stdint.h>

#include "kont_emmu_escape_residency_bridge.h"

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
    /* 1. Anti-Trap Causal Firewall Trip & Unverified Reset Fail-Closed Guard */
    uint64_t ten = nondet_uint64();
    __CPROVER_assume(ten >= 1ULL && ten <= KONT_CGW_MAX_TENANT_DOMAIN);
    kont_erw_firewall_status_t fw_st;
    int ok_trip = kont_erw_firewall_step(ten, 0u, 0u, 0u, (uint32_t)KONT_ERW_FW_ACT_TRIP, 0u, 1u, &fw_st);
    assert(ok_trip == 1);
    assert(fw_st.state == (uint32_t)KONT_ERW_FW_QUARANTINED);
    assert(fw_st.trip_count == 1u);

    uint32_t ver_rec = nondet_uint32();
    uint32_t dred_c  = nondet_uint32();
    __CPROVER_assume(ver_rec <= 1u && dred_c <= 1u);
    __CPROVER_assume(ver_rec == 0u || dred_c == 0u);
    kont_erw_firewall_status_t fw_bad_rst;
    int ok_br = kont_erw_firewall_step(ten, fw_st.state, fw_st.trip_count, fw_st.reset_count,
                                       (uint32_t)KONT_ERW_FW_ACT_RESET, ver_rec, dred_c, &fw_bad_rst);
    assert(ok_br == 1);
    assert(fw_bad_rst.state == (uint32_t)KONT_ERW_FW_QUARANTINED);
    assert(fw_bad_rst.last_transition_ok == 0u);

    kont_erw_firewall_status_t fw_ok_rst;
    int ok_gr = kont_erw_firewall_step(ten, fw_st.state, fw_st.trip_count, fw_st.reset_count,
                                       (uint32_t)KONT_ERW_FW_ACT_RESET, 1u, 1u, &fw_ok_rst);
    assert(ok_gr == 1);
    assert(fw_ok_rst.state == (uint32_t)KONT_ERW_FW_CLEAR);
    assert(fw_ok_rst.reset_count == 1u);

    /* 2. Autonomous Residency: Audit-Exact & Quarantine MUST Restore Full Q4_K When Tiered */
    uint32_t act_aud = kont_erw_plan_residency_action(
        1u, 0u, 0u, 16384u, 4096u, 10240u, 1u, 1u, 64u, 12u, 4u, 2u);
    assert(act_aud == (uint32_t)KONT_ERW_RES_RESTORE_FULL);

    uint32_t act_fwq = kont_erw_plan_residency_action(
        0u, 1u, 0u, 16384u, 4096u, 10240u, 1u, 1u, 64u, 12u, 4u, 2u);
    assert(act_fwq == (uint32_t)KONT_ERW_RES_RESTORE_FULL);

    /* 3. Desktop Smoothness #1: Critical Pressure OR Headroom < Floor MUST Suspend */
    uint32_t bad_p = nondet_uint32();
    uint32_t bad_a = nondet_uint32();
    __CPROVER_assume(bad_p <= 4u && bad_a <= 32768u);
    __CPROVER_assume(bad_p >= 2u || bad_a < 4096u);
    uint32_t act_susp = kont_erw_plan_residency_action(
        0u, 0u, bad_p, bad_a, 4096u, 10240u, 0u, 1u, 64u, 12u, 4u, 2u);
    assert(act_susp == (uint32_t)KONT_ERW_RES_SUSPEND_HOST);

    /* 4. Hot-Expert Floor Guard: NEVER Migrate Cold Tail When n_hot < min_hot_floor */
    uint32_t low_hot = nondet_uint32();
    __CPROVER_assume(low_hot < 4u);
    uint32_t act_no_mig = kont_erw_plan_residency_action(
        0u, 0u, 1u, 8192u, 4096u, 10240u, 0u, 1u, 64u, low_hot, 4u, 2u);
    assert(act_no_mig != (uint32_t)KONT_ERW_RES_MIGRATE_COLD);

    uint32_t act_mig = kont_erw_plan_residency_action(
        0u, 0u, 1u, 8192u, 4096u, 10240u, 0u, 0u, 64u, 12u, 4u, 2u);
    assert(act_mig == (uint32_t)KONT_ERW_RES_MIGRATE_COLD);

    /* 5. Escape Compaction Safety: Quarantine, Audit, Unverified Plane-B, Draft > 63 */
    uint32_t tot = nondet_uint32();
    uint32_t el  = nondet_uint32();
    uint32_t jf  = nondet_uint32();
    __CPROVER_assume(tot >= 1u && tot <= 256u);
    __CPROVER_assume(el <= 256u && jf <= 256u);

    kont_erw_escape_plan_t ep_fwq;
    assert(kont_erw_plan_escape_compaction(ten, tot, el, jf, 1u, 1u, 1u, 1u, 16u, 0u, 1u, &ep_fwq) == 1);
    assert(ep_fwq.plane_b_admitted == 0u && ep_fwq.plane_a_admitted == 0u);
    assert(ep_fwq.think_elided_tokens == 0u && ep_fwq.jump_fwd_tokens == 0u);
    assert(ep_fwq.residual_tokens == tot && ep_fwq.escape_gain_bps == KONT_ERW_BPS_SCALE);

    kont_erw_escape_plan_t ep_aud;
    assert(kont_erw_plan_escape_compaction(ten, tot, el, jf, 1u, 1u, 1u, 1u, 16u, 1u, 0u, &ep_aud) == 1);
    assert(ep_aud.plane_b_admitted == 0u && ep_aud.plane_a_admitted == 0u);
    assert(ep_aud.residual_tokens == tot && ep_aud.escape_gain_bps == KONT_ERW_BPS_SCALE);

    kont_erw_escape_plan_t ep_unver;
    assert(kont_erw_plan_escape_compaction(ten, tot, el, jf, 1u, 0u, 0u, 1u, 16u, 0u, 0u, &ep_unver) == 1);
    assert(ep_unver.plane_b_admitted == 0u && ep_unver.think_elided_tokens == 0u);

    uint32_t over_dw = nondet_uint32();
    __CPROVER_assume(over_dw > KONT_ERW_MAX_DRAFT_WINDOW && over_dw <= 256u);
    kont_erw_escape_plan_t ep_dw;
    assert(kont_erw_plan_escape_compaction(ten, tot, 0u, jf, 0u, 1u, 1u, 1u, over_dw, 0u, 0u, &ep_dw) == 1);
    assert(ep_dw.plane_a_admitted == 0u && ep_dw.jump_fwd_tokens == 0u);

    /* 6. Strict Residual >= 1 Floor (even when candidate elide + jump >= total) */
    kont_erw_escape_plan_t ep_nom;
    assert(kont_erw_plan_escape_compaction(ten, tot, el, jf, 1u, 1u, 1u, 1u, 16u, 0u, 0u, &ep_nom) == 1);
    assert(ep_nom.residual_tokens >= 1u && ep_nom.residual_tokens <= tot);
    assert(ep_nom.think_elided_tokens + ep_nom.jump_fwd_tokens + ep_nom.residual_tokens == tot);
    assert(ep_nom.escape_gain_bps >= KONT_ERW_BPS_SCALE);

    /* 7. Full Closed-Loop Composition Under Quarantine vs Nominal */
    kont_ctx_ceiling_cfg_t cfg = make_std_cfg();
    kont_ctx_ceiling_obs_t obs = { 65536u, 1500u, 12288u, 32768u, 0u, 0u };
    kont_erw_closed_loop_plan_t clp_q;
    assert(kont_erw_compose_closed_loop_plan(
        256u, 16u, 512u, 256u, 4u, 64u, 12u, 4u, ten, 2u, 2u, 256u, 503u,
        200u, 2u, 1u, 1u, 10240u, 8500u, 2u, 8500u, 1u, 1u, 1u, 2u,
        256u, 144u, 64u, 1u, 1u, 1u, 1u, 16u, 1u, 200ULL, 3000ULL, 1u,
        &cfg, &obs, &clp_q) == 1);
    assert(clp_q.effective_audit_exact == 1u);
    assert(clp_q.residency_action == (uint32_t)KONT_ERW_RES_RESTORE_FULL);
    assert(clp_q.escape_plan.residual_tokens == 256u);
    assert(clp_q.cgw_plan.use_active_shared == 0u);
    assert(clp_q.cgw_plan.eff_k_min == 4u);

    uint64_t eff_same = kont_erw_effective_task_tok_s(880000ULL, 256u, clp_q.escape_plan.residual_tokens);
    assert(eff_same == 880000ULL);

    return 0;
}
