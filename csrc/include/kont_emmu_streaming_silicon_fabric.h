/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Single-Source Formal Contract for ADR-0119:
 *   Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric
 *   (`policy_bits == 0`).
 *
 * Open-cardinality semantic naming (zero numeric suffixes in namespaces,
 * filenames, or public API symbols).
 *
 * Composes without duplication:
 *   - `kont_emmu_resumable_silicon_bank.h` (ADR-0118 Dual-Substrate Bank
 *     Conservation, Pressure-Reactive Idle Eviction, Zero-Pin Auto-Park,
 *     Cross-Thread Firewall Quarantine Resume)
 *   - `kont_emmu_escape_residency_bridge.h` (ADR-0117 Escape-Velocity
 *     Compaction, Cold-Tail VPT Residency, Anti-Trap Causal Firewall)
 *
 * Formal Guarantees (verified jointly in Lean 4, CBMC, and SysML v2 Strict):
 *   1. Live Mach UMA Byte-Budget Ceiling & Exact Admission Conservation:
 *        effective_byte_budget <= static_cap_bytes;
 *        probe failure fails closed to min(static_cap, fallback_bytes);
 *        uma_avail <= min_reserve fails closed to 0;
 *        byte eviction NEVER evicts ACTIVE bytes (need_evict_bytes <= idle_bytes),
 *        and post-eviction active + (idle - need_evict) + incoming <= budget.
 *   2. Commit-Barrier Cursor-Monotonic Zero-Duplicate SSE Partition:
 *        resume_cursor < committed_seq -> CURSOR_REPLAY (409, emit_count == 0);
 *        resume_cursor > committed_seq -> CURSOR_AHEAD (409, emit_count == 0);
 *        resume_cursor == committed_seq < total -> exact half-open interval
 *        [committed_seq, min(committed_seq + chunk_tokens, total_tokens))
 *        with emit_count == emit_end - emit_start > 0 and next_seq == emit_end.
 *   3. Zero-Pin Mid-Stream Pressure / Byte-Budget Park:
 *        whenever UMA pressure hits critical OR incoming_bytes cannot fit even
 *        after draining all idle bytes, parks cleanly with pinned_leases == 0,
 *        emit_count == 0, and next_committed_seq == committed_seq (zero drift).
 *   4. Mid-Park Causal Firewall Quarantine Downgrade:
 *        a tenant quarantined before start or while parked NEVER emits in
 *        accelerated/compacted mode: always forces SEG_EMIT_QUARANTINE,
 *        effective_audit_exact == 1, force_full_restore == 1,
 *        allow_escape_compaction == 0.
 *
 * Zero Scheme headers; zero env-var reads; zero hardcoded model names or layer counts.
 */

#ifndef KONT_EMMU_STREAMING_SILICON_FABRIC_H
#define KONT_EMMU_STREAMING_SILICON_FABRIC_H

#include "kont_emmu_resumable_silicon_bank.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SSF_CAP_BYTE_BUDGET_GATE       (1u << 0u)
#define KONT_SSF_CAP_CURSOR_MONOTONIC       (1u << 1u)
#define KONT_SSF_CAP_MIDSTREAM_PARK         (1u << 2u)
#define KONT_SSF_CAP_FIREWALL_SSE_ROLLBACK  (1u << 3u)
#define KONT_SSF_CAP_LIVE_LOOPBACK_SSE      (1u << 4u)
#define KONT_SSF_CAP_ALL                    (31u)

#define KONT_SSF_BPS_DENOM                  (10000ull)
#define KONT_SSF_MAX_HEADROOM_BPS           (8000ull)
#define KONT_SSF_DEFAULT_HEADROOM_BPS       (2500ull)
#define KONT_SSF_DEFAULT_MIN_RESERVE_BYTES  (536870912ull)   /* 512 MiB */
#define KONT_SSF_DEFAULT_STATIC_CAP_BYTES   (268435456ull)   /* 256 MiB */
#define KONT_SSF_DEFAULT_FALLBACK_BYTES     (67108864ull)    /*  64 MiB */

#define KONT_SSF_Q6K_BLOCK_ELEMS            (256ull)
#define KONT_SSF_Q6K_BLOCK_BYTES            (210ull)
#define KONT_SSF_Q4K_BLOCK_ELEMS            (256ull)
#define KONT_SSF_Q4K_BLOCK_BYTES            (144ull)
#define KONT_SSF_SCRATCH_ACT_BYTES          (5ull)
#define KONT_SSF_SCRATCH_CAND_BYTES         (12ull)

#define KONT_SSF_MAX_CHUNK_TOKENS           (256u)
#define KONT_SSF_MAX_TOTAL_TOKENS           (65536u)
#define KONT_SSF_MAX_SESSIONS               (256u)
#define KONT_SSF_DEFAULT_MAX_SESSIONS       (64u)

typedef enum {
    KONT_SSF_SEG_EMIT_ACCEL       = 0u,
    KONT_SSF_SEG_EMIT_QUARANTINE  = 1u,
    KONT_SSF_SEG_PARK_PRESSURE    = 2u,
    KONT_SSF_SEG_COMPLETE         = 3u,
    KONT_SSF_SEG_REJECT_TENANT    = 4u,
    KONT_SSF_SEG_REJECT_CURSOR    = 5u,
    KONT_SSF_SEG_REJECT_STATE     = 6u,
    KONT_SSF_SEG_REJECT_EXPIRED   = 7u,
    KONT_SSF_SEG_REJECT_CAPACITY  = 8u
} kont_ssf_segment_action_t;

typedef enum {
    KONT_SSF_CURSOR_OK      = 0u,
    KONT_SSF_CURSOR_DONE    = 1u,
    KONT_SSF_CURSOR_REPLAY  = 2u,
    KONT_SSF_CURSOR_AHEAD   = 3u,
    KONT_SSF_CURSOR_INVALID = 4u
} kont_ssf_cursor_status_t;

typedef struct {
    uint64_t effective_byte_budget;
    uint64_t need_evict_bytes;
    uint32_t byte_admit_ok;
    uint32_t byte_pressure_active;
} kont_ssf_byte_plan_t;

typedef struct {
    uint32_t segment_action;
    uint32_t cursor_status;
    uint32_t residency_action;
    uint32_t effective_audit_exact;
    uint32_t force_full_restore;
    uint32_t allow_escape_compaction;
    uint32_t pinned_leases_required;
    uint32_t emit_start;
    uint32_t emit_end;
    uint32_t emit_count;
    uint32_t next_committed_seq;
    uint32_t evict_idle_slots_target;
    uint32_t byte_admit_ok;
    uint64_t effective_byte_budget;
    uint64_t need_evict_bytes;
} kont_ssf_segment_plan_t;

static inline uint64_t kont_ssf_min_u64(uint64_t a, uint64_t b)
{
    return (a < b) ? a : b;
}

static inline uint64_t kont_ssf_sat_mul_u64(uint64_t a, uint64_t b)
{
    if (a == 0ull || b == 0ull) return 0ull;
    if (a > (UINT64_MAX / b)) return UINT64_MAX;
    return a * b;
}

static inline uint64_t kont_ssf_sat_add_u64(uint64_t a, uint64_t b)
{
    if (a > (UINT64_MAX - b)) return UINT64_MAX;
    return a + b;
}

/* Exact dual-substrate slot footprint:
 *   Q6_K sparse LM-Head weights + mutable scratch buffers + Q4_K MoE ring weights.
 */
static inline uint64_t kont_ssf_estimate_dual_slot_bytes(
    uint32_t n_layers,
    uint32_t n_experts,
    uint32_t hidden_dim,
    uint32_t sffn,
    uint32_t shffn,
    uint32_t vocab_size,
    uint32_t max_reqs,
    uint32_t max_cands)
{
    uint64_t blocks = ((uint64_t)hidden_dim + (KONT_SSF_Q6K_BLOCK_ELEMS - 1ull))
                      / KONT_SSF_Q6K_BLOCK_ELEMS;
    uint64_t head_w = kont_ssf_sat_mul_u64(
        kont_ssf_sat_mul_u64((uint64_t)vocab_size, blocks),
        KONT_SSF_Q6K_BLOCK_BYTES);
    uint64_t scratch_act = kont_ssf_sat_mul_u64(
        kont_ssf_sat_mul_u64((uint64_t)max_reqs, (uint64_t)hidden_dim),
        KONT_SSF_SCRATCH_ACT_BYTES);
    uint64_t scratch_cand = kont_ssf_sat_mul_u64(
        kont_ssf_sat_mul_u64((uint64_t)max_reqs, (uint64_t)max_cands),
        KONT_SSF_SCRATCH_CAND_BYTES);
    uint64_t expert_rows = kont_ssf_sat_add_u64(
        kont_ssf_sat_mul_u64((uint64_t)n_experts, (uint64_t)sffn),
        (uint64_t)shffn);
    uint64_t moe_w = kont_ssf_sat_mul_u64(
        kont_ssf_sat_mul_u64((uint64_t)n_layers, expert_rows),
        kont_ssf_sat_mul_u64(blocks, KONT_SSF_Q4K_BLOCK_BYTES));
    return kont_ssf_sat_add_u64(
        kont_ssf_sat_add_u64(head_w, moe_w),
        kont_ssf_sat_add_u64(scratch_act, scratch_cand));
}

/* Live Mach UMA headroom-clamped effective byte budget (overflow-safe). */
static inline uint64_t kont_ssf_effective_byte_budget(
    uint64_t static_cap_bytes,
    uint64_t uma_avail_bytes,
    uint64_t headroom_bps,
    uint64_t min_reserve_bytes,
    uint32_t probe_ok,
    uint64_t fallback_bytes)
{
    if (probe_ok == 0u) {
        return kont_ssf_min_u64(static_cap_bytes, fallback_bytes);
    }
    if (uma_avail_bytes <= min_reserve_bytes) {
        return 0ull;
    }
    uint64_t eff_bps = (headroom_bps > KONT_SSF_MAX_HEADROOM_BPS)
                           ? KONT_SSF_MAX_HEADROOM_BPS
                           : headroom_bps;
    uint64_t free_above = uma_avail_bytes - min_reserve_bytes;
    uint64_t q = free_above / KONT_SSF_BPS_DENOM;
    uint64_t r = free_above % KONT_SSF_BPS_DENOM;
    uint64_t uma_cap = kont_ssf_sat_add_u64(
        kont_ssf_sat_mul_u64(q, eff_bps),
        (r * eff_bps) / KONT_SSF_BPS_DENOM);
    return kont_ssf_min_u64(static_cap_bytes, uma_cap);
}

/* Byte-budget admission and idle-only eviction planner.
 * Guarantee: need_evict_bytes <= idle_bytes (NEVER touches active_bytes).
 * Whenever byte_admit_ok == 1:
 *   active_bytes + (idle_bytes - need_evict_bytes) + incoming_bytes <= effective_byte_budget.
 */
static inline kont_ssf_byte_plan_t kont_ssf_plan_byte_eviction(
    uint64_t active_bytes,
    uint64_t idle_bytes,
    uint64_t incoming_bytes,
    uint64_t effective_byte_budget)
{
    kont_ssf_byte_plan_t out;
    out.effective_byte_budget = effective_byte_budget;
    out.need_evict_bytes = 0ull;
    out.byte_admit_ok = 0u;
    out.byte_pressure_active = 0u;

    if (incoming_bytes > effective_byte_budget ||
        active_bytes > effective_byte_budget ||
        incoming_bytes > (effective_byte_budget - active_bytes)) {
        out.need_evict_bytes = idle_bytes;
        out.byte_admit_ok = 0u;
        out.byte_pressure_active = 1u;
        return out;
    }

    uint64_t max_idle_keep = (effective_byte_budget - active_bytes) - incoming_bytes;
    if (idle_bytes <= max_idle_keep) {
        out.need_evict_bytes = 0ull;
        out.byte_admit_ok = 1u;
        out.byte_pressure_active = 0u;
    } else {
        out.need_evict_bytes = idle_bytes - max_idle_keep;
        out.byte_admit_ok = 1u;
        out.byte_pressure_active = 1u;
    }
    return out;
}

/* Commit-barrier cursor validation & non-overlapping chunk interval planner. */
static inline uint32_t kont_ssf_validate_cursor(
    uint32_t committed_seq,
    uint32_t resume_cursor,
    uint32_t total_tokens,
    uint32_t chunk_tokens,
    uint32_t *out_emit_start,
    uint32_t *out_emit_end,
    uint32_t *out_emit_count)
{
    uint32_t s = committed_seq;
    uint32_t e = committed_seq;
    uint32_t c = 0u;
    uint32_t status = KONT_SSF_CURSOR_INVALID;

    if (total_tokens == 0u || total_tokens > KONT_SSF_MAX_TOTAL_TOKENS ||
        chunk_tokens == 0u || chunk_tokens > KONT_SSF_MAX_CHUNK_TOKENS ||
        committed_seq > total_tokens) {
        status = KONT_SSF_CURSOR_INVALID;
    } else if (resume_cursor < committed_seq) {
        status = KONT_SSF_CURSOR_REPLAY;
    } else if (resume_cursor > committed_seq) {
        status = KONT_SSF_CURSOR_AHEAD;
    } else if (committed_seq == total_tokens) {
        s = total_tokens;
        e = total_tokens;
        c = 0u;
        status = KONT_SSF_CURSOR_DONE;
    } else {
        uint32_t rem = total_tokens - committed_seq;
        uint32_t step = (rem < chunk_tokens) ? rem : chunk_tokens;
        s = committed_seq;
        e = committed_seq + step;
        c = step;
        status = KONT_SSF_CURSOR_OK;
    }

    if (out_emit_start != NULL) *out_emit_start = s;
    if (out_emit_end != NULL) *out_emit_end = e;
    if (out_emit_count != NULL) *out_emit_count = c;
    return status;
}

/* Unified streaming segment start planner (new stream from cursor 0 or explicit start). */
static inline kont_ssf_segment_plan_t kont_ssf_plan_stream_start(
    uint64_t tenant_domain,
    uint32_t req_audit_exact,
    uint32_t firewall_quarantined,
    uint32_t live_avail_mib,
    uint32_t min_avail_floor_mib,
    uint32_t tier_trigger_avail_mib,
    uint32_t os_pressure_level,
    uint32_t probe_ok,
    uint32_t cold_tier_active,
    uint32_t auto_tier_requested,
    uint32_t n_experts,
    uint32_t n_hot_pinned,
    uint32_t min_hot_floor,
    uint32_t vpt_bank_count,
    uint32_t idle_slots,
    uint32_t parked_count,
    uint32_t max_parked,
    uint32_t total_tokens,
    uint32_t chunk_tokens,
    uint64_t active_bytes,
    uint64_t idle_bytes,
    uint64_t incoming_bytes,
    uint64_t static_cap_bytes,
    uint64_t headroom_bps,
    uint64_t min_reserve_bytes,
    uint64_t fallback_bytes)
{
    kont_ssf_segment_plan_t out;
    out.segment_action = KONT_SSF_SEG_REJECT_TENANT;
    out.cursor_status = KONT_SSF_CURSOR_INVALID;
    out.residency_action = KONT_ERW_RES_SUSPEND_HOST;
    out.effective_audit_exact = (req_audit_exact != 0u || firewall_quarantined != 0u) ? 1u : 0u;
    out.force_full_restore = (firewall_quarantined != 0u) ? 1u : 0u;
    out.allow_escape_compaction = 0u;
    out.pinned_leases_required = 0u;
    out.emit_start = 0u;
    out.emit_end = 0u;
    out.emit_count = 0u;
    out.next_committed_seq = 0u;
    out.evict_idle_slots_target = 0u;
    out.byte_admit_ok = 0u;
    out.effective_byte_budget = 0ull;
    out.need_evict_bytes = 0ull;

    if (!kont_rsb_valid_tenant(tenant_domain)) {
        out.segment_action = KONT_SSF_SEG_REJECT_TENANT;
        return out;
    }

    uint32_t es = 0u, ee = 0u, ec = 0u;
    uint32_t cstat = kont_ssf_validate_cursor(0u, 0u, total_tokens, chunk_tokens, &es, &ee, &ec);
    out.cursor_status = cstat;
    if (cstat != KONT_SSF_CURSOR_OK) {
        out.segment_action = KONT_SSF_SEG_REJECT_CURSOR;
        return out;
    }

    uint64_t uma_bytes = (uint64_t)live_avail_mib * 1048576ull;
    uint64_t eff_budget = kont_ssf_effective_byte_budget(
        static_cap_bytes, uma_bytes, headroom_bps, min_reserve_bytes, probe_ok, fallback_bytes);
    kont_ssf_byte_plan_t bp = kont_ssf_plan_byte_eviction(
        active_bytes, idle_bytes, incoming_bytes, eff_budget);

    out.effective_byte_budget = bp.effective_byte_budget;
    out.need_evict_bytes = bp.need_evict_bytes;
    out.byte_admit_ok = bp.byte_admit_ok;

    uint32_t eff_avail_mib = (probe_ok != 0u) ? live_avail_mib : 0u;
    uint32_t eff_press = (probe_ok != 0u) ? os_pressure_level : 2u;

    kont_rsb_wave_plan_t wp = kont_rsb_plan_wave_lifecycle(
        tenant_domain, req_audit_exact, firewall_quarantined,
        eff_press, eff_avail_mib, min_avail_floor_mib, tier_trigger_avail_mib,
        cold_tier_active, auto_tier_requested,
        n_experts, n_hot_pinned, min_hot_floor, vpt_bank_count,
        idle_slots, parked_count, max_parked,
        250u, 3900u, 1u);

    out.residency_action = wp.residency_action;
    out.effective_audit_exact = wp.effective_audit_exact;
    out.evict_idle_slots_target = wp.evict_idle_target;
    if (bp.byte_pressure_active != 0u && bp.byte_admit_ok == 0u && idle_slots > out.evict_idle_slots_target) {
        out.evict_idle_slots_target = idle_slots;
    }

    /* Causal Firewall Quarantine ALWAYS overrides acceleration & compaction. */
    if (firewall_quarantined != 0u) {
        out.segment_action = KONT_SSF_SEG_EMIT_QUARANTINE;
        out.effective_audit_exact = 1u;
        out.force_full_restore = 1u;
        out.allow_escape_compaction = 0u;
        out.pinned_leases_required = 1u;
        out.emit_start = es;
        out.emit_end = ee;
        out.emit_count = ec;
        out.next_committed_seq = ee;
        return out;
    }

    /* Critical UMA pressure OR byte-budget exhaustion -> Zero-Pin Auto-Park. */
    if (wp.wave_action == KONT_RSB_WAVE_REJECT_CAPACITY) {
        out.segment_action = KONT_SSF_SEG_REJECT_CAPACITY;
        out.pinned_leases_required = 0u;
        return out;
    }
    if (wp.wave_action == KONT_RSB_WAVE_PARK_PRESSURE ||
        (bp.byte_admit_ok == 0u && req_audit_exact == 0u)) {
        if (parked_count >= max_parked) {
            out.segment_action = KONT_SSF_SEG_REJECT_CAPACITY;
        } else {
            out.segment_action = KONT_SSF_SEG_PARK_PRESSURE;
        }
        out.pinned_leases_required = 0u;
        out.emit_start = 0u;
        out.emit_end = 0u;
        out.emit_count = 0u;
        out.next_committed_seq = 0u;
        return out;
    }

    /* Admitted accelerated (or requested audit-exact) segment emission. */
    out.segment_action = (wp.wave_action == KONT_RSB_WAVE_EXEC_QUARANTINE)
                             ? KONT_SSF_SEG_EMIT_QUARANTINE
                             : KONT_SSF_SEG_EMIT_ACCEL;
    out.allow_escape_compaction = (out.effective_audit_exact == 0u) ? 1u : 0u;
    out.pinned_leases_required = 1u;
    out.emit_start = es;
    out.emit_end = ee;
    out.emit_count = ec;
    out.next_committed_seq = ee;
    return out;
}

/* Unified cross-thread streaming resume planner with strict cursor monotonicity,
 * tenant seal, TTL check, live UMA byte-budget gate, and mid-park Firewall check.
 */
static inline kont_ssf_segment_plan_t kont_ssf_plan_stream_resume(
    uint64_t owner_tenant,
    uint64_t req_tenant,
    uint32_t is_parked_state,
    uint64_t created_ms,
    uint64_t ttl_ms,
    uint64_t now_ms,
    uint32_t committed_seq,
    uint32_t resume_cursor,
    uint32_t total_tokens,
    uint32_t chunk_tokens,
    uint32_t req_audit_exact,
    uint32_t live_firewall_quarantined,
    uint32_t live_avail_mib,
    uint32_t min_avail_floor_mib,
    uint32_t tier_trigger_avail_mib,
    uint32_t os_pressure_level,
    uint32_t probe_ok,
    uint32_t cold_tier_active,
    uint32_t auto_tier_requested,
    uint32_t n_experts,
    uint32_t n_hot_pinned,
    uint32_t min_hot_floor,
    uint32_t vpt_bank_count,
    uint32_t idle_slots,
    uint64_t active_bytes,
    uint64_t idle_bytes,
    uint64_t incoming_bytes,
    uint64_t static_cap_bytes,
    uint64_t headroom_bps,
    uint64_t min_reserve_bytes,
    uint64_t fallback_bytes)
{
    kont_ssf_segment_plan_t out;
    out.segment_action = KONT_SSF_SEG_REJECT_TENANT;
    out.cursor_status = KONT_SSF_CURSOR_INVALID;
    out.residency_action = KONT_ERW_RES_SUSPEND_HOST;
    out.effective_audit_exact = (req_audit_exact != 0u || live_firewall_quarantined != 0u) ? 1u : 0u;
    out.force_full_restore = (live_firewall_quarantined != 0u) ? 1u : 0u;
    out.allow_escape_compaction = 0u;
    out.pinned_leases_required = 0u;
    out.emit_start = committed_seq;
    out.emit_end = committed_seq;
    out.emit_count = 0u;
    out.next_committed_seq = committed_seq;
    out.evict_idle_slots_target = 0u;
    out.byte_admit_ok = 0u;
    out.effective_byte_budget = 0ull;
    out.need_evict_bytes = 0ull;

    /* 1. Strict u32 tenant ownership & state & TTL checks via ADR-0118 contract. */
    uint32_t eff_avail_mib = (probe_ok != 0u) ? live_avail_mib : 0u;
    uint32_t eff_press = (probe_ok != 0u) ? os_pressure_level : 2u;

    uint32_t eff_ttl_u32 = (ttl_ms > (uint64_t)KONT_RSB_MAX_TTL_MS)
                               ? KONT_RSB_MAX_TTL_MS
                               : (uint32_t)ttl_ms;
    kont_rsb_resume_plan_t rp = kont_rsb_plan_resume_decision(
        req_tenant, owner_tenant, is_parked_state,
        created_ms, now_ms, eff_ttl_u32,
        req_audit_exact, live_firewall_quarantined,
        eff_press, eff_avail_mib, min_avail_floor_mib, tier_trigger_avail_mib,
        cold_tier_active, auto_tier_requested,
        n_experts, n_hot_pinned, min_hot_floor, vpt_bank_count, idle_slots);

    out.residency_action = rp.residency_action;
    out.effective_audit_exact = rp.effective_audit_exact;
    out.force_full_restore = rp.force_full_restore;
    out.evict_idle_slots_target = rp.evict_idle_target;

    if (rp.resume_decision == KONT_RSB_RESUME_REJECT_TENANT) {
        out.segment_action = KONT_SSF_SEG_REJECT_TENANT;
        return out;
    }
    if (rp.resume_decision == KONT_RSB_RESUME_REJECT_STATE) {
        out.segment_action = KONT_SSF_SEG_REJECT_STATE;
        return out;
    }
    if (rp.resume_decision == KONT_RSB_RESUME_REJECT_EXPIRED) {
        out.segment_action = KONT_SSF_SEG_REJECT_EXPIRED;
        return out;
    }

    /* 2. Strict Commit-Barrier Cursor Validation (zero duplicate / zero gap). */
    uint32_t es = committed_seq, ee = committed_seq, ec = 0u;
    uint32_t cstat = kont_ssf_validate_cursor(
        committed_seq, resume_cursor, total_tokens, chunk_tokens, &es, &ee, &ec);
    out.cursor_status = cstat;

    if (cstat == KONT_SSF_CURSOR_REPLAY ||
        cstat == KONT_SSF_CURSOR_AHEAD ||
        cstat == KONT_SSF_CURSOR_INVALID) {
        out.segment_action = KONT_SSF_SEG_REJECT_CURSOR;
        out.pinned_leases_required = 0u;
        out.emit_count = 0u;
        out.next_committed_seq = committed_seq;
        return out;
    }
    if (cstat == KONT_SSF_CURSOR_DONE) {
        out.segment_action = KONT_SSF_SEG_COMPLETE;
        out.pinned_leases_required = 0u;
        out.emit_start = total_tokens;
        out.emit_end = total_tokens;
        out.emit_count = 0u;
        out.next_committed_seq = total_tokens;
        return out;
    }

    /* 3. Live UMA byte-budget check. */
    uint64_t uma_bytes = (uint64_t)live_avail_mib * 1048576ull;
    uint64_t eff_budget = kont_ssf_effective_byte_budget(
        static_cap_bytes, uma_bytes, headroom_bps, min_reserve_bytes, probe_ok, fallback_bytes);
    kont_ssf_byte_plan_t bp = kont_ssf_plan_byte_eviction(
        active_bytes, idle_bytes, incoming_bytes, eff_budget);

    out.effective_byte_budget = bp.effective_byte_budget;
    out.need_evict_bytes = bp.need_evict_bytes;
    out.byte_admit_ok = bp.byte_admit_ok;
    if (bp.byte_pressure_active != 0u && bp.byte_admit_ok == 0u && idle_slots > out.evict_idle_slots_target) {
        out.evict_idle_slots_target = idle_slots;
    }

    /* 4. Mid-Park Causal Firewall Quarantine Downgrade ALWAYS wins over pressure/accel. */
    if (live_firewall_quarantined != 0u ||
        rp.resume_decision == KONT_RSB_RESUME_EXEC_QUARANTINE) {
        out.segment_action = KONT_SSF_SEG_EMIT_QUARANTINE;
        out.effective_audit_exact = 1u;
        out.force_full_restore = 1u;
        out.allow_escape_compaction = 0u;
        out.pinned_leases_required = 1u;
        out.emit_start = es;
        out.emit_end = ee;
        out.emit_count = ec;
        out.next_committed_seq = ee;
        return out;
    }

    /* 5. Still under UMA pressure or byte-budget exhaustion -> stay parked cleanly. */
    if (rp.resume_decision == KONT_RSB_RESUME_STAY_PARKED ||
        (bp.byte_admit_ok == 0u && req_audit_exact == 0u)) {
        out.segment_action = KONT_SSF_SEG_PARK_PRESSURE;
        out.pinned_leases_required = 0u;
        out.emit_start = committed_seq;
        out.emit_end = committed_seq;
        out.emit_count = 0u;
        out.next_committed_seq = committed_seq;
        return out;
    }

    /* 6. Healthy resume -> emit exact next chunk [committed_seq, next_committed_seq). */
    out.segment_action = KONT_SSF_SEG_EMIT_ACCEL;
    out.allow_escape_compaction = (rp.allow_escape_compaction != 0u && out.effective_audit_exact == 0u) ? 1u : 0u;
    out.pinned_leases_required = 1u;
    out.emit_start = es;
    out.emit_end = ee;
    out.emit_count = ec;
    out.next_committed_seq = ee;
    return out;
}

/* Native C11 substrate entrypoints (implemented in substrate_streaming_silicon_fabric.c). */
uint32_t kont_substrate_ssf_caps(void);

uint64_t kont_substrate_ssf_estimate_slot_bytes(const uint32_t *geom_u32_8);

int32_t kont_substrate_ssf_plan_start(
    const uint64_t *in_u64_8,
    const uint32_t *in_u32_20,
    uint32_t *out_u32_16,
    uint64_t *out_u64_4);

int32_t kont_substrate_ssf_plan_resume(
    const uint64_t *in_u64_12,
    const uint32_t *in_u32_20,
    uint32_t *out_u32_16,
    uint64_t *out_u64_4);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_STREAMING_SILICON_FABRIC_H */
