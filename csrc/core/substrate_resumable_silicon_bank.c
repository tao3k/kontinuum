/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Native Pressure-Resumable Resident Dual-Substrate Silicon Bank
 * Actuator (`ADR-0118`, `policy_bits == 0`):
 *
 *   - Fuses live Mach VM UMA headroom sensing (`kont_substrate_probe_uma_headroom`)
 *     with `kont_rsb_plan_wave_lifecycle` and `kont_rsb_plan_resume_decision` so
 *     Plane-2 and Plane-3 execute against a single pure-C11 truth source.
 *   - Zero ObjC, zero Metal shader edits, zero Scheme runtime symbols,
 *     zero environment-variable reads, zero hardcoded model names.
 */

#include "kont_emmu_resumable_silicon_bank.h"

#include <stddef.h>
#include <stdint.h>

uint32_t kont_substrate_rsb_caps(void)
{
    uint32_t c = KONT_RSB_CAP_DUAL_RESIDENT_BANK |
                 KONT_RSB_CAP_PRESSURE_EVICT |
                 KONT_RSB_CAP_PRESSURE_AUTOPARK |
                 KONT_RSB_CAP_FIREWALL_RESUME;
#if defined(__APPLE__)
    c |= KONT_RSB_CAP_CLOSED_LOOP_EXEC;
#endif
    return c;
}

/* in_u64_4:
 *   [0] tenant_domain
 *   [1] reserved (0)
 *   [2] reserved (0)
 *   [3] reserved (0)
 *
 * in_u32_16:
 *   [0]  req_audit_exact
 *   [1]  firewall_quarantined
 *   [2]  override_uma_flag (0 = live Mach VM probe, 1 = use [3],[4])
 *   [3]  override_avail_mib
 *   [4]  override_pressure_level
 *   [5]  min_avail_floor_mib
 *   [6]  tier_trigger_avail_mib
 *   [7]  cold_tier_active
 *   [8]  auto_tier_requested
 *   [9]  n_experts
 *   [10] n_hot_pinned
 *   [11] min_hot_floor
 *   [12] vpt_bank_count
 *   [13] idle_slots
 *   [14] parked_count
 *   [15] max_parked
 *
 * out_u32_10:
 *   [0] wave_action
 *   [1] residency_action
 *   [2] effective_audit_exact
 *   [3] pinned_leases_required
 *   [4] evict_idle_target
 *   [5] admit_accel_wave
 *   [6] tdp_qos_tier
 *   [7] live_avail_mib
 *   [8] live_pressure_level
 *   [9] live_probe_ok
 */
int32_t kont_substrate_rsb_plan_wave(
    const uint64_t *in_u64_4,
    const uint32_t *in_u32_16,
    uint32_t *out_u32_10)
{
    if (!in_u64_4 || !in_u32_16 || !out_u32_10) {
        return -1;
    }

    uint32_t live_avail_mib = 0u;
    uint32_t live_pressure  = 0u;
    uint32_t probe_ok       = 0u;

    if (in_u32_16[2] != 0u) {
        live_avail_mib = in_u32_16[3];
        live_pressure  = in_u32_16[4];
        probe_ok       = 1u;
    } else {
        uint32_t uma_u32[4] = {0u, 0u, 0u, 0u};
        int32_t rc = kont_substrate_probe_uma_headroom(uma_u32);
        if (rc == 0) {
            live_avail_mib = uma_u32[0];
            live_pressure  = uma_u32[2];
            probe_ok       = 1u;
        } else {
            /* Fail-closed: treat unreadable host UMA probe as critical pressure. */
            live_avail_mib = 0u;
            live_pressure  = 2u;
            probe_ok       = 0u;
        }
    }

    kont_rsb_wave_plan_t plan = kont_rsb_plan_wave_lifecycle(
        in_u64_4[0],
        in_u32_16[0],
        in_u32_16[1],
        live_pressure,
        live_avail_mib,
        in_u32_16[5],
        in_u32_16[6],
        in_u32_16[7],
        in_u32_16[8],
        in_u32_16[9],
        in_u32_16[10],
        in_u32_16[11],
        in_u32_16[12],
        in_u32_16[13],
        in_u32_16[14],
        in_u32_16[15],
        (uint32_t)(in_u64_4[1] & 0xFFFFFFFFull),
        (uint32_t)(in_u64_4[2] & 0xFFFFFFFFull),
        (uint32_t)(in_u64_4[3] & 1ull));

    out_u32_10[0] = plan.wave_action;
    out_u32_10[1] = plan.residency_action;
    out_u32_10[2] = plan.effective_audit_exact;
    out_u32_10[3] = plan.pinned_leases_required;
    out_u32_10[4] = plan.evict_idle_target;
    out_u32_10[5] = plan.admit_accel_wave;
    out_u32_10[6] = plan.tdp_qos_tier;
    out_u32_10[7] = live_avail_mib;
    out_u32_10[8] = live_pressure;
    out_u32_10[9] = probe_ok;
    return 0;
}

/* in_u64_5:
 *   [0] caller_tenant
 *   [1] owner_tenant
 *   [2] created_ms
 *   [3] now_ms
 *   [4] reserved (0)
 *
 * in_u32_16:
 *   [0]  is_parked
 *   [1]  ttl_ms
 *   [2]  req_audit_exact
 *   [3]  live_firewall_quarantined
 *   [4]  override_uma_flag (0 = live Mach VM probe, 1 = use [5],[6])
 *   [5]  override_avail_mib
 *   [6]  override_pressure_level
 *   [7]  min_avail_floor_mib
 *   [8]  tier_trigger_avail_mib
 *   [9]  cold_tier_active
 *   [10] auto_tier_requested
 *   [11] n_experts
 *   [12] n_hot_pinned
 *   [13] min_hot_floor
 *   [14] vpt_bank_count
 *   [15] idle_slots
 *
 * out_u32_10:
 *   [0] resume_decision
 *   [1] residency_action
 *   [2] effective_audit_exact
 *   [3] force_full_restore
 *   [4] allow_escape_compaction
 *   [5] pinned_leases_required
 *   [6] evict_idle_target
 *   [7] live_avail_mib
 *   [8] live_pressure_level
 *   [9] live_probe_ok
 */
int32_t kont_substrate_rsb_plan_resume(
    const uint64_t *in_u64_5,
    const uint32_t *in_u32_16,
    uint32_t *out_u32_10)
{
    if (!in_u64_5 || !in_u32_16 || !out_u32_10) {
        return -1;
    }

    uint32_t live_avail_mib = 0u;
    uint32_t live_pressure  = 0u;
    uint32_t probe_ok       = 0u;

    if (in_u32_16[4] != 0u) {
        live_avail_mib = in_u32_16[5];
        live_pressure  = in_u32_16[6];
        probe_ok       = 1u;
    } else {
        uint32_t uma_u32[4] = {0u, 0u, 0u, 0u};
        int32_t rc = kont_substrate_probe_uma_headroom(uma_u32);
        if (rc == 0) {
            live_avail_mib = uma_u32[0];
            live_pressure  = uma_u32[2];
            probe_ok       = 1u;
        } else {
            live_avail_mib = 0u;
            live_pressure  = 2u;
            probe_ok       = 0u;
        }
    }

    kont_rsb_resume_plan_t plan = kont_rsb_plan_resume_decision(
        in_u64_5[0],
        in_u64_5[1],
        in_u32_16[0],
        in_u64_5[2],
        in_u64_5[3],
        in_u32_16[1],
        in_u32_16[2],
        in_u32_16[3],
        live_pressure,
        live_avail_mib,
        in_u32_16[7],
        in_u32_16[8],
        in_u32_16[9],
        in_u32_16[10],
        in_u32_16[11],
        in_u32_16[12],
        in_u32_16[13],
        in_u32_16[14],
        in_u32_16[15]);

    out_u32_10[0] = plan.resume_decision;
    out_u32_10[1] = plan.residency_action;
    out_u32_10[2] = plan.effective_audit_exact;
    out_u32_10[3] = plan.force_full_restore;
    out_u32_10[4] = plan.allow_escape_compaction;
    out_u32_10[5] = plan.pinned_leases_required;
    out_u32_10[6] = plan.evict_idle_target;
    out_u32_10[7] = live_avail_mib;
    out_u32_10[8] = live_pressure;
    out_u32_10[9] = probe_ok;
    return 0;
}
