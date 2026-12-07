/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Native Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate
 * Silicon Fabric Actuator (`ADR-0119`, `policy_bits == 0`):
 *
 *   - Fuses live Mach VM UMA headroom sensing (`kont_substrate_probe_uma_headroom`)
 *     with `kont_ssf_plan_stream_start` and `kont_ssf_plan_stream_resume` so
 *     Plane-2 and Plane-3 execute against a single pure-C11 formal contract.
 *   - Zero ObjC, zero Metal shader edits, zero Scheme runtime symbols,
 *     zero environment-variable reads, zero hardcoded model names.
 */

#include "kont_emmu_streaming_silicon_fabric.h"

#include <stddef.h>
#include <stdint.h>

uint32_t kont_substrate_ssf_caps(void)
{
    uint32_t c = KONT_SSF_CAP_BYTE_BUDGET_GATE |
                 KONT_SSF_CAP_CURSOR_MONOTONIC |
                 KONT_SSF_CAP_MIDSTREAM_PARK |
                 KONT_SSF_CAP_FIREWALL_SSE_ROLLBACK;
#if defined(__APPLE__)
    c |= KONT_SSF_CAP_LIVE_LOOPBACK_SSE;
#endif
    return c;
}

/* geom_u32_8:
 *   [0] n_layers   [1] n_experts  [2] hidden_dim [3] sffn
 *   [4] shffn      [5] vocab_size [6] max_reqs   [7] max_cands
 */
uint64_t kont_substrate_ssf_estimate_slot_bytes(const uint32_t *geom_u32_8)
{
    if (geom_u32_8 == NULL) return 0ull;
    return kont_ssf_estimate_dual_slot_bytes(
        geom_u32_8[0], geom_u32_8[1], geom_u32_8[2], geom_u32_8[3],
        geom_u32_8[4], geom_u32_8[5], geom_u32_8[6], geom_u32_8[7]);
}

/* in_u64_8:
 *   [0] tenant_domain
 *   [1] active_bytes
 *   [2] idle_bytes
 *   [3] incoming_bytes
 *   [4] static_cap_bytes
 *   [5] headroom_bps
 *   [6] min_reserve_bytes
 *   [7] fallback_bytes
 *
 * in_u32_20:
 *   [0]  req_audit_exact
 *   [1]  firewall_quarantined
 *   [2]  override_uma_flag (0 = live Mach VM probe, 1 = use [3],[4],[5])
 *   [3]  override_avail_mib
 *   [4]  override_pressure_level
 *   [5]  override_probe_ok (used when override_uma_flag == 1)
 *   [6]  min_avail_floor_mib
 *   [7]  tier_trigger_avail_mib
 *   [8]  cold_tier_active
 *   [9]  auto_tier_requested
 *   [10] n_experts
 *   [11] n_hot_pinned
 *   [12] min_hot_floor
 *   [13] vpt_bank_count
 *   [14] idle_slots
 *   [15] parked_count
 *   [16] max_parked
 *   [17] total_tokens
 *   [18] chunk_tokens
 *   [19] reserved (0)
 *
 * out_u32_16:
 *   [0]  segment_action
 *   [1]  cursor_status
 *   [2]  residency_action
 *   [3]  effective_audit_exact
 *   [4]  force_full_restore
 *   [5]  allow_escape_compaction
 *   [6]  pinned_leases_required
 *   [7]  emit_start
 *   [8]  emit_end
 *   [9]  emit_count
 *   [10] next_committed_seq
 *   [11] evict_idle_slots_target
 *   [12] byte_admit_ok
 *   [13] live_avail_mib
 *   [14] live_pressure_level
 *   [15] live_probe_ok
 *
 * out_u64_4:
 *   [0] effective_byte_budget
 *   [1] need_evict_bytes
 *   [2] reserved (0)
 *   [3] reserved (0)
 */
int32_t kont_substrate_ssf_plan_start(
    const uint64_t *in_u64_8,
    const uint32_t *in_u32_20,
    uint32_t *out_u32_16,
    uint64_t *out_u64_4)
{
    if (in_u64_8 == NULL || in_u32_20 == NULL ||
        out_u32_16 == NULL || out_u64_4 == NULL) {
        return -1;
    }

    uint32_t avail_mib = 0u;
    uint32_t pressure_lvl = 2u;
    uint32_t probe_ok = 0u;

    if (in_u32_20[2] != 0u) {
        avail_mib = in_u32_20[3];
        pressure_lvl = in_u32_20[4];
        probe_ok = (in_u32_20[5] != 0u) ? 1u : 0u;
    } else {
        uint32_t probe_out[4] = { 0u, 0u, 0u, 0u };
        int32_t prc = kont_substrate_probe_uma_headroom(probe_out);
        if (prc == 0) {
            avail_mib = probe_out[0];
            pressure_lvl = probe_out[2];
            probe_ok = 1u;
        } else {
            avail_mib = 0u;
            pressure_lvl = 2u;
            probe_ok = 0u;
        }
    }

    kont_ssf_segment_plan_t sp = kont_ssf_plan_stream_start(
        in_u64_8[0],
        in_u32_20[0], in_u32_20[1],
        avail_mib, in_u32_20[6], in_u32_20[7], pressure_lvl, probe_ok,
        in_u32_20[8], in_u32_20[9],
        in_u32_20[10], in_u32_20[11], in_u32_20[12], in_u32_20[13],
        in_u32_20[14], in_u32_20[15], in_u32_20[16],
        in_u32_20[17], in_u32_20[18],
        in_u64_8[1], in_u64_8[2], in_u64_8[3],
        in_u64_8[4], in_u64_8[5], in_u64_8[6], in_u64_8[7]);

    out_u32_16[0]  = sp.segment_action;
    out_u32_16[1]  = sp.cursor_status;
    out_u32_16[2]  = sp.residency_action;
    out_u32_16[3]  = sp.effective_audit_exact;
    out_u32_16[4]  = sp.force_full_restore;
    out_u32_16[5]  = sp.allow_escape_compaction;
    out_u32_16[6]  = sp.pinned_leases_required;
    out_u32_16[7]  = sp.emit_start;
    out_u32_16[8]  = sp.emit_end;
    out_u32_16[9]  = sp.emit_count;
    out_u32_16[10] = sp.next_committed_seq;
    out_u32_16[11] = sp.evict_idle_slots_target;
    out_u32_16[12] = sp.byte_admit_ok;
    out_u32_16[13] = avail_mib;
    out_u32_16[14] = pressure_lvl;
    out_u32_16[15] = probe_ok;

    out_u64_4[0] = sp.effective_byte_budget;
    out_u64_4[1] = sp.need_evict_bytes;
    out_u64_4[2] = 0ull;
    out_u64_4[3] = 0ull;
    return 0;
}

/* in_u64_12:
 *   [0]  owner_tenant
 *   [1]  req_tenant
 *   [2]  created_ms
 *   [3]  ttl_ms
 *   [4]  now_ms
 *   [5]  active_bytes
 *   [6]  idle_bytes
 *   [7]  incoming_bytes
 *   [8]  static_cap_bytes
 *   [9]  headroom_bps
 *   [10] min_reserve_bytes
 *   [11] fallback_bytes
 *
 * in_u32_20:
 *   [0]  is_parked_state
 *   [1]  committed_seq
 *   [2]  resume_cursor
 *   [3]  total_tokens
 *   [4]  chunk_tokens
 *   [5]  req_audit_exact
 *   [6]  live_firewall_quarantined
 *   [7]  override_uma_flag
 *   [8]  override_avail_mib
 *   [9]  override_pressure_level
 *   [10] override_probe_ok
 *   [11] min_avail_floor_mib
 *   [12] tier_trigger_avail_mib
 *   [13] cold_tier_active
 *   [14] auto_tier_requested
 *   [15] n_experts
 *   [16] n_hot_pinned
 *   [17] min_hot_floor
 *   [18] vpt_bank_count
 *   [19] idle_slots
 */
int32_t kont_substrate_ssf_plan_resume(
    const uint64_t *in_u64_12,
    const uint32_t *in_u32_20,
    uint32_t *out_u32_16,
    uint64_t *out_u64_4)
{
    if (in_u64_12 == NULL || in_u32_20 == NULL ||
        out_u32_16 == NULL || out_u64_4 == NULL) {
        return -1;
    }

    uint32_t avail_mib = 0u;
    uint32_t pressure_lvl = 2u;
    uint32_t probe_ok = 0u;

    if (in_u32_20[7] != 0u) {
        avail_mib = in_u32_20[8];
        pressure_lvl = in_u32_20[9];
        probe_ok = (in_u32_20[10] != 0u) ? 1u : 0u;
    } else {
        uint32_t probe_out[4] = { 0u, 0u, 0u, 0u };
        int32_t prc = kont_substrate_probe_uma_headroom(probe_out);
        if (prc == 0) {
            avail_mib = probe_out[0];
            pressure_lvl = probe_out[2];
            probe_ok = 1u;
        } else {
            avail_mib = 0u;
            pressure_lvl = 2u;
            probe_ok = 0u;
        }
    }

    kont_ssf_segment_plan_t sp = kont_ssf_plan_stream_resume(
        in_u64_12[0], in_u64_12[1],
        in_u32_20[0],
        in_u64_12[2], in_u64_12[3], in_u64_12[4],
        in_u32_20[1], in_u32_20[2], in_u32_20[3], in_u32_20[4],
        in_u32_20[5], in_u32_20[6],
        avail_mib, in_u32_20[11], in_u32_20[12], pressure_lvl, probe_ok,
        in_u32_20[13], in_u32_20[14],
        in_u32_20[15], in_u32_20[16], in_u32_20[17], in_u32_20[18],
        in_u32_20[19],
        in_u64_12[5], in_u64_12[6], in_u64_12[7],
        in_u64_12[8], in_u64_12[9], in_u64_12[10], in_u64_12[11]);

    out_u32_16[0]  = sp.segment_action;
    out_u32_16[1]  = sp.cursor_status;
    out_u32_16[2]  = sp.residency_action;
    out_u32_16[3]  = sp.effective_audit_exact;
    out_u32_16[4]  = sp.force_full_restore;
    out_u32_16[5]  = sp.allow_escape_compaction;
    out_u32_16[6]  = sp.pinned_leases_required;
    out_u32_16[7]  = sp.emit_start;
    out_u32_16[8]  = sp.emit_end;
    out_u32_16[9]  = sp.emit_count;
    out_u32_16[10] = sp.next_committed_seq;
    out_u32_16[11] = sp.evict_idle_slots_target;
    out_u32_16[12] = sp.byte_admit_ok;
    out_u32_16[13] = avail_mib;
    out_u32_16[14] = pressure_lvl;
    out_u32_16[15] = probe_ok;

    out_u64_4[0] = sp.effective_byte_budget;
    out_u64_4[1] = sp.need_evict_bytes;
    out_u64_4[2] = 0ull;
    out_u64_4[3] = 0ull;
    return 0;
}
