/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Single-Source Formal Contract for ADR-0118:
 *   Pressure-Resumable Resident Dual-Substrate Silicon Bank
 *   (`policy_bits == 0`).
 *
 * Open-cardinality semantic naming (zero numeric suffixes in namespaces,
 * filenames, or public API symbols).
 *
 * Composes without duplication:
 *   - `kont_emmu_escape_residency_bridge.h` (Escape-Velocity Residual
 *     Compaction, Autonomous Cold-Tail VPT Residency, Anti-Trap Causal
 *     Firewall, TDP QoS Pacing, Live Mach VM UMA Headroom Ceiling)
 *
 * Formal Guarantees (verified jointly in Lean 4, CBMC, and SysML v2 Strict):
 *   1. Bounded Dual-Substrate Bank Conservation:
 *        active + opening + idle + empty == max_slots <= KONT_RSB_MAX_SLOTS,
 *        opened == active + idle + closed (zero leaked Metal / I8MM handles).
 *   2. Pressure-Reactive Idle Eviction Safety:
 *        evict_count <= idle_count (NEVER evicts ACTIVE or OPENING leases);
 *        critical pressure / headroom < floor evicts ALL idle slots;
 *        warn pressure / headroom < trigger evicts ceil(idle / 2) slots.
 *   3. Zero-Pin WATCH-ONLY Pressure Auto-Park:
 *        whenever residency action == SUSPEND_HOST (os_pressure >= 2 or
 *        live_avail_mib < floor, not quarantined/audit), admits auto-park
 *        iff parked_count < max_parked, guaranteeing pinned_leases == 0.
 *   4. Fail-Closed Cross-Thread Resume & Quarantine Re-Verification:
 *        enforces strict u32 tenant ownership, exact PARKED state, monotonic
 *        TTL expiry (`now_ms >= created_ms && now_ms - created_ms <= ttl_ms`),
 *        live UMA recovery check, and live Causal Firewall re-evaluation so a
 *        tenant quarantined while parked NEVER resumes into accelerated/tiered
 *        execution (always forces effective_audit_exact = 1 & 0-ULP rollback).
 *
 * Zero Scheme headers; zero env-var reads; zero hardcoded model names or layer counts.
 */

#ifndef KONT_EMMU_RESUMABLE_SILICON_BANK_H
#define KONT_EMMU_RESUMABLE_SILICON_BANK_H

#include "kont_emmu_escape_residency_bridge.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_RSB_CAP_DUAL_RESIDENT_BANK   (1u << 0u)
#define KONT_RSB_CAP_PRESSURE_EVICT       (1u << 1u)
#define KONT_RSB_CAP_PRESSURE_AUTOPARK    (1u << 2u)
#define KONT_RSB_CAP_FIREWALL_RESUME      (1u << 3u)
#define KONT_RSB_CAP_CLOSED_LOOP_EXEC     (1u << 4u)
#define KONT_RSB_CAP_ALL                  (31u)

#define KONT_RSB_MAX_SLOTS                (64u)
#define KONT_RSB_DEFAULT_MAX_SLOTS        (8u)
#define KONT_RSB_MAX_PARKED_WAVES         (256u)
#define KONT_RSB_DEFAULT_MAX_PARKED       (64u)
#define KONT_RSB_DEFAULT_TTL_MS           (60000u)
#define KONT_RSB_MAX_TTL_MS               (600000u)

typedef enum {
    KONT_RSB_SLOT_EMPTY   = 0u,
    KONT_RSB_SLOT_OPENING = 1u,
    KONT_RSB_SLOT_ACTIVE  = 2u,
    KONT_RSB_SLOT_IDLE    = 3u
} kont_rsb_slot_state_t;

typedef enum {
    KONT_RSB_WAVE_EXEC_ACCEL      = 0u,
    KONT_RSB_WAVE_EXEC_QUARANTINE = 1u,
    KONT_RSB_WAVE_PARK_PRESSURE   = 2u,
    KONT_RSB_WAVE_REJECT_TENANT   = 3u,
    KONT_RSB_WAVE_REJECT_CAPACITY = 4u
} kont_rsb_wave_action_t;

typedef enum {
    KONT_RSB_RESUME_EXEC_ACCEL      = 0u,
    KONT_RSB_RESUME_EXEC_QUARANTINE = 1u,
    KONT_RSB_RESUME_STAY_PARKED     = 2u,
    KONT_RSB_RESUME_REJECT_TENANT   = 3u,
    KONT_RSB_RESUME_REJECT_STATE    = 4u,
    KONT_RSB_RESUME_REJECT_EXPIRED  = 5u
} kont_rsb_resume_decision_t;

typedef struct {
    uint32_t state;
    uint32_t tenant_domain;
    uint32_t n_layers;
    uint32_t n_experts;
    uint32_t hidden_dim;
    uint32_t sffn;
    uint32_t shffn;
    uint32_t max_logical;
    uint32_t top_k;
    uint32_t vocab_size;
    uint32_t max_reqs;
    uint32_t max_cands;
} kont_rsb_slot_geom_t;

typedef struct {
    uint32_t active_slots;
    uint32_t opening_slots;
    uint32_t idle_slots;
    uint32_t empty_slots;
    uint32_t max_slots;
    uint32_t opened_total;
    uint32_t closed_total;
} kont_rsb_bank_counts_t;

typedef struct {
    uint32_t evict_target_count;
    uint32_t force_drain_idle;
    uint32_t pressure_regime;
} kont_rsb_evict_plan_t;

typedef struct {
    uint32_t wave_action;
    uint32_t residency_action;
    uint32_t effective_audit_exact;
    uint32_t pinned_leases_required;
    uint32_t evict_idle_target;
    uint32_t admit_accel_wave;
    uint32_t tdp_qos_tier;
} kont_rsb_wave_plan_t;

typedef struct {
    uint32_t resume_decision;
    uint32_t residency_action;
    uint32_t effective_audit_exact;
    uint32_t force_full_restore;
    uint32_t allow_escape_compaction;
    uint32_t pinned_leases_required;
    uint32_t evict_idle_target;
} kont_rsb_resume_plan_t;

/* Strict u32 tenant seal: non-zero u32 domain [1 .. 2^32 - 1]. */
static inline uint32_t kont_rsb_valid_tenant(uint64_t tenant_domain)
{
    return (tenant_domain >= 1ull && tenant_domain <= 0xFFFFFFFFull) ? 1u : 0u;
}

/* Conservation check for bounded dual-substrate resident bank:
 *   1. 1 <= max_slots <= KONT_RSB_MAX_SLOTS
 *   2. active + opening + idle + empty == max_slots
 *   3. opened_total == active + idle + closed_total (zero handle leaks)
 */
static inline uint32_t kont_rsb_bank_conservation_ok(const kont_rsb_bank_counts_t *c)
{
    if (!c) {
        return 0u;
    }
    if (c->max_slots < 1u || c->max_slots > KONT_RSB_MAX_SLOTS) {
        return 0u;
    }
    uint64_t slot_sum = (uint64_t)c->active_slots + (uint64_t)c->opening_slots +
                        (uint64_t)c->idle_slots + (uint64_t)c->empty_slots;
    if (slot_sum != (uint64_t)c->max_slots) {
        return 0u;
    }
    uint64_t live_plus_closed = (uint64_t)c->active_slots + (uint64_t)c->idle_slots +
                                (uint64_t)c->closed_total;
    if ((uint64_t)c->opened_total != live_plus_closed) {
        return 0u;
    }
    return 1u;
}

/* Strict same-tenant capacity-covering check for a resident Dual-Substrate slot
 * (Metal 3 MoE Ring + ARM64 I8MM Q6_K Sparse LM-Head).
 * Exact match on model geometry (n_layers, n_experts, hidden_dim, sffn, shffn,
 * top_k, vocab_size) and capacity cover on dynamic batch caps (max_logical,
 * max_reqs, max_cands).
 */
static inline uint32_t kont_rsb_slot_covers_request(
    const kont_rsb_slot_geom_t *slot,
    uint32_t req_tenant,
    uint32_t req_layers,
    uint32_t req_experts,
    uint32_t req_hidden,
    uint32_t req_sffn,
    uint32_t req_shffn,
    uint32_t req_logical,
    uint32_t req_top_k,
    uint32_t req_vocab,
    uint32_t req_n_reqs,
    uint32_t req_cands)
{
    if (!slot) {
        return 0u;
    }
    if (slot->state != KONT_RSB_SLOT_IDLE) {
        return 0u;
    }
    if (req_tenant == 0u || slot->tenant_domain != req_tenant) {
        return 0u;
    }
    if (slot->n_layers != req_layers ||
        slot->n_experts != req_experts ||
        slot->hidden_dim != req_hidden ||
        slot->sffn != req_sffn ||
        slot->shffn != req_shffn ||
        slot->top_k != req_top_k ||
        slot->vocab_size != req_vocab) {
        return 0u;
    }
    if (req_logical == 0u || req_n_reqs == 0u || req_cands == 0u) {
        return 0u;
    }
    if (slot->max_logical < req_logical ||
        slot->max_reqs < req_n_reqs ||
        slot->max_cands < req_cands) {
        return 0u;
    }
    return 1u;
}

/* Live Mach VM UMA Pressure-Reactive Idle Eviction Planner:
 *   - Critical pressure (os_pressure >= 2 or live_avail_mib < floor_mib):
 *       evict ALL idle slots (`evict_target_count = idle_slots`, `force_drain_idle = 1`).
 *   - Warning pressure (os_pressure == 1 or live_avail_mib < trigger_mib):
 *       evict half of idle slots rounded up (`(idle_slots + 1) / 2`), never exceeding `idle_slots`.
 *   - Nominal headroom:
 *       evict 0 slots.
 *   Guarantees: `evict_target_count <= idle_slots` (NEVER evicts ACTIVE/OPENING leases).
 */
static inline kont_rsb_evict_plan_t kont_rsb_plan_pressure_eviction(
    uint32_t os_pressure_level,
    uint32_t live_avail_mib,
    uint32_t min_avail_floor_mib,
    uint32_t tier_trigger_avail_mib,
    uint32_t idle_slots)
{
    kont_rsb_evict_plan_t out;
    out.evict_target_count = 0u;
    out.force_drain_idle   = 0u;
    out.pressure_regime    = 0u;

    uint32_t floor_mib = (min_avail_floor_mib < KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB)
                             ? KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB
                             : min_avail_floor_mib;

    if (os_pressure_level >= 2u || live_avail_mib < floor_mib) {
        out.pressure_regime    = 2u;
        out.force_drain_idle   = 1u;
        out.evict_target_count = idle_slots;
        return out;
    }

    if (os_pressure_level == 1u || live_avail_mib < tier_trigger_avail_mib) {
        out.pressure_regime    = 1u;
        out.force_drain_idle   = 0u;
        out.evict_target_count = (idle_slots == 0u) ? 0u : ((idle_slots >> 1u) + (idle_slots & 1u));
        return out;
    }

    return out;
}

/* Wave Entry Lifecycle Planner:
 *   Composes `kont_erw_plan_residency_action` + `kont_rsb_plan_pressure_eviction`
 *   to decide whether an incoming wave:
 *     - Rejects invalid tenant (`REJECT_TENANT`),
 *     - Executes immediately in quarantine / 0-ULP Full Q4_K (`EXEC_QUARANTINE`),
 *     - Auto-parks zero-pin WATCH-ONLY under UMA pressure (`PARK_PRESSURE`, iff
 *       `parked_count < max_parked`, else `REJECT_CAPACITY`),
 *     - Executes immediately on a resident Dual-Substrate lease (`EXEC_ACCEL`).
 */
static inline kont_rsb_wave_plan_t kont_rsb_plan_wave_lifecycle(
    uint64_t tenant_domain,
    uint32_t req_audit_exact,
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
    uint32_t vpt_bank_count,
    uint32_t idle_slots,
    uint32_t parked_count,
    uint32_t max_parked,
    uint32_t cpu_prep_us,
    uint32_t gpu_wave_us,
    uint32_t reserve_p_cores_for_os)
{
    kont_rsb_wave_plan_t out;
    out.wave_action            = KONT_RSB_WAVE_REJECT_TENANT;
    out.residency_action       = KONT_ERW_RES_SUSPEND_HOST;
    out.effective_audit_exact  = 1u;
    out.pinned_leases_required = 0u;
    out.evict_idle_target      = 0u;
    out.admit_accel_wave       = 0u;
    out.tdp_qos_tier           = (uint32_t)KONT_TDP_QOS_INTERACTIVE_P;

    if (!kont_rsb_valid_tenant(tenant_domain)) {
        return out;
    }

    kont_rsb_evict_plan_t ev = kont_rsb_plan_pressure_eviction(
        os_pressure_level, live_avail_mib, min_avail_floor_mib,
        tier_trigger_avail_mib, idle_slots);

    uint32_t res_act = kont_erw_plan_residency_action(
        req_audit_exact, firewall_quarantined, os_pressure_level,
        live_avail_mib, min_avail_floor_mib, tier_trigger_avail_mib,
        cold_tier_active, auto_tier_requested, n_experts,
        n_hot_pinned, min_hot_floor, vpt_bank_count);

    uint32_t eff_audit = (req_audit_exact || firewall_quarantined) ? 1u : 0u;
    uint32_t qos_tier = kont_hetero_select_tdp_qos_tier(
        (uint64_t)cpu_prep_us, (uint64_t)gpu_wave_us, reserve_p_cores_for_os ? 1u : 0u);

    out.residency_action      = res_act;
    out.effective_audit_exact = eff_audit;
    out.evict_idle_target     = ev.evict_target_count;
    out.tdp_qos_tier          = qos_tier;

    if (res_act == KONT_ERW_RES_SUSPEND_HOST) {
        uint32_t cap = (max_parked > KONT_RSB_MAX_PARKED_WAVES)
                           ? KONT_RSB_MAX_PARKED_WAVES
                           : max_parked;
        out.pinned_leases_required = 0u;
        out.admit_accel_wave       = 0u;
        if (cap > 0u && parked_count < cap) {
            out.wave_action = KONT_RSB_WAVE_PARK_PRESSURE;
        } else {
            out.wave_action = KONT_RSB_WAVE_REJECT_CAPACITY;
        }
        return out;
    }

    out.pinned_leases_required = 1u;
    if (eff_audit) {
        out.wave_action      = KONT_RSB_WAVE_EXEC_QUARANTINE;
        out.admit_accel_wave = 0u;
    } else {
        out.wave_action      = KONT_RSB_WAVE_EXEC_ACCEL;
        out.admit_accel_wave = 1u;
    }
    return out;
}

/* Fail-Closed Cross-Thread Resume Planner:
 *   Evaluates a parked checkpoint against:
 *     1. Strict u32 caller tenant ownership (`caller_tenant == owner_tenant`),
 *     2. Exact parked state (`is_parked == 1`),
 *     3. Monotonic bounded TTL (`now_ms >= created_ms && (now_ms - created_ms) <= ttl_ms`),
 *     4. Live Causal Firewall re-evaluation & live Mach VM UMA headroom recovery.
 *   Crucial Safety Property:
 *     If the tenant's Causal Firewall tripped while the wave was parked, resume
 *     MUST enter `KONT_RSB_RESUME_EXEC_QUARANTINE` with `effective_audit_exact = 1`,
 *     `force_full_restore = 1` (if cold tier active), and `allow_escape_compaction = 0`.
 */
static inline kont_rsb_resume_plan_t kont_rsb_plan_resume_decision(
    uint64_t caller_tenant,
    uint64_t owner_tenant,
    uint32_t is_parked,
    uint64_t created_ms,
    uint64_t now_ms,
    uint32_t ttl_ms,
    uint32_t req_audit_exact,
    uint32_t live_firewall_quarantined,
    uint32_t os_pressure_level,
    uint32_t live_avail_mib,
    uint32_t min_avail_floor_mib,
    uint32_t tier_trigger_avail_mib,
    uint32_t cold_tier_active,
    uint32_t auto_tier_requested,
    uint32_t n_experts,
    uint32_t n_hot_pinned,
    uint32_t min_hot_floor,
    uint32_t vpt_bank_count,
    uint32_t idle_slots)
{
    kont_rsb_resume_plan_t out;
    out.resume_decision         = KONT_RSB_RESUME_REJECT_TENANT;
    out.residency_action        = KONT_ERW_RES_SUSPEND_HOST;
    out.effective_audit_exact   = 1u;
    out.force_full_restore      = 0u;
    out.allow_escape_compaction = 0u;
    out.pinned_leases_required  = 0u;
    out.evict_idle_target       = 0u;

    if (!kont_rsb_valid_tenant(caller_tenant) ||
        !kont_rsb_valid_tenant(owner_tenant) ||
        caller_tenant != owner_tenant) {
        out.resume_decision = KONT_RSB_RESUME_REJECT_TENANT;
        return out;
    }

    if (!is_parked) {
        out.resume_decision = KONT_RSB_RESUME_REJECT_STATE;
        return out;
    }

    uint32_t clamped_ttl = (ttl_ms > KONT_RSB_MAX_TTL_MS) ? KONT_RSB_MAX_TTL_MS : ttl_ms;
    if (now_ms < created_ms || (now_ms - created_ms) > (uint64_t)clamped_ttl) {
        out.resume_decision = KONT_RSB_RESUME_REJECT_EXPIRED;
        return out;
    }

    kont_rsb_evict_plan_t ev = kont_rsb_plan_pressure_eviction(
        os_pressure_level, live_avail_mib, min_avail_floor_mib,
        tier_trigger_avail_mib, idle_slots);

    uint32_t res_act = kont_erw_plan_residency_action(
        req_audit_exact, live_firewall_quarantined, os_pressure_level,
        live_avail_mib, min_avail_floor_mib, tier_trigger_avail_mib,
        cold_tier_active, auto_tier_requested, n_experts,
        n_hot_pinned, min_hot_floor, vpt_bank_count);

    uint32_t eff_audit = (req_audit_exact || live_firewall_quarantined) ? 1u : 0u;

    out.residency_action      = res_act;
    out.effective_audit_exact = eff_audit;
    out.evict_idle_target     = ev.evict_target_count;

    if (res_act == KONT_ERW_RES_SUSPEND_HOST) {
        out.resume_decision         = KONT_RSB_RESUME_STAY_PARKED;
        out.pinned_leases_required  = 0u;
        out.allow_escape_compaction = 0u;
        return out;
    }

    out.pinned_leases_required = 1u;
    if (eff_audit) {
        out.resume_decision         = KONT_RSB_RESUME_EXEC_QUARANTINE;
        out.force_full_restore      = cold_tier_active ? 1u : 0u;
        out.allow_escape_compaction = 0u;
    } else {
        out.resume_decision         = KONT_RSB_RESUME_EXEC_ACCEL;
        out.force_full_restore      = 0u;
        out.allow_escape_compaction = 1u;
    }
    return out;
}

uint32_t kont_substrate_rsb_caps(void);

int32_t kont_substrate_rsb_plan_wave(
    const uint64_t *in_u64_4,
    const uint32_t *in_u32_16,
    uint32_t *out_u32_10);

int32_t kont_substrate_rsb_plan_resume(
    const uint64_t *in_u64_5,
    const uint32_t *in_u32_16,
    uint32_t *out_u32_10);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_RESUMABLE_SILICON_BANK_H */
