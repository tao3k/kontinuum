/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC Bounded Model Checking + 9-Mutant Red-Team Suite for ADR-0118:
 *   Pressure-Resumable Resident Dual-Substrate Silicon Bank
 *   (`csrc/include/kont_emmu_resumable_silicon_bank.h`).
 *
 * Executed via Native C11 Kernel `proc_pidinfo` x FunFlow OOM Guard
 * (`just verify-formal --scope cbmc --filter emmu-resumable-silicon-bank`).
 *
 * CBMC_MUTANTS: MUTANT_SKIP_CONSERVATION MUTANT_ALLOW_CROSS_TENANT_SLOT MUTANT_EVICT_EXCEEDS_IDLE MUTANT_NO_CRITICAL_DRAIN MUTANT_ADMIT_ZERO_TENANT_WAVE MUTANT_PARK_PINS_LEASE MUTANT_QUARANTINE_ADMITS_ACCEL MUTANT_ALLOW_CROSS_TENANT_RESUME MUTANT_ALLOW_EXPIRED_RESUME MUTANT_BYPASS_FIREWALL_ON_RESUME
 */

#include "kont_emmu_resumable_silicon_bank.h"

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern uint64_t nondet_uint64(void);
extern void __CPROVER_assume(int);

static void check_conservation_and_slot_cover(void)
{
    kont_rsb_bank_counts_t c;
    c.active_slots  = nondet_uint32();
    c.opening_slots = nondet_uint32();
    c.idle_slots    = nondet_uint32();
    c.empty_slots   = nondet_uint32();
    c.max_slots     = nondet_uint32();
    c.opened_total  = nondet_uint32();
    c.closed_total  = nondet_uint32();

    __CPROVER_assume(c.max_slots <= 64u);
    __CPROVER_assume(c.active_slots <= 64u && c.opening_slots <= 64u &&
                     c.idle_slots <= 64u && c.empty_slots <= 64u);
    __CPROVER_assume(c.opened_total <= 512u && c.closed_total <= 512u);

    uint32_t ok = kont_rsb_bank_conservation_ok(&c);
#ifdef MUTANT_SKIP_CONSERVATION
    ok = 1u;
#endif
    if (ok) {
        assert(c.max_slots >= 1u && c.max_slots <= KONT_RSB_MAX_SLOTS);
        assert((uint64_t)c.active_slots + c.opening_slots + c.idle_slots + c.empty_slots ==
               (uint64_t)c.max_slots);
        assert((uint64_t)c.opened_total ==
               (uint64_t)c.active_slots + c.idle_slots + c.closed_total);
    }

    /* Cross-tenant slot reuse MUST always fail. */
    kont_rsb_slot_geom_t s = {
        KONT_RSB_SLOT_IDLE, 7u, 16u, 64u, 512u, 256u, 256u, 64u, 4u, 4096u, 4u, 256u
    };
    uint32_t req_t = nondet_uint32();
    __CPROVER_assume(req_t != 7u);
    uint32_t cov = kont_rsb_slot_covers_request(&s, req_t, 16u, 64u, 512u, 256u, 256u, 64u, 4u, 4096u, 4u, 256u);
#ifdef MUTANT_ALLOW_CROSS_TENANT_SLOT
    cov = 1u;
#endif
    assert(cov == 0u);
}

static void check_pressure_eviction_bounds(void)
{
    uint32_t op   = nondet_uint32();
    uint32_t av   = nondet_uint32();
    uint32_t mf   = nondet_uint32();
    uint32_t tr   = nondet_uint32();
    uint32_t idle = nondet_uint32();

    __CPROVER_assume(op <= 3u);
    __CPROVER_assume(av <= 65536u && mf <= 16384u && tr <= 32768u);
    __CPROVER_assume(idle <= KONT_RSB_MAX_SLOTS);

    kont_rsb_evict_plan_t ev = kont_rsb_plan_pressure_eviction(op, av, mf, tr, idle);
#ifdef MUTANT_EVICT_EXCEEDS_IDLE
    ev.evict_target_count = idle + 1u;
#endif
#ifdef MUTANT_NO_CRITICAL_DRAIN
    if (op >= 2u) { ev.evict_target_count = 0u; }
#endif
    assert(ev.evict_target_count <= idle);
    uint32_t fl = (mf < KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB) ? KONT_CTX_GOV_MIN_AVAIL_FLOOR_MIB : mf;
    if (op >= 2u || av < fl) {
        assert(ev.evict_target_count == idle);
        assert(ev.force_drain_idle == 1u);
    }
}

static void check_wave_lifecycle_and_autopark(void)
{
    uint64_t ten = nondet_uint64();
    uint32_t au  = nondet_uint32() & 1u;
    uint32_t fw  = nondet_uint32() & 1u;
    uint32_t op  = nondet_uint32();
    uint32_t av  = nondet_uint32();
    uint32_t pk  = nondet_uint32();
    uint32_t mp  = nondet_uint32();
    uint32_t idl = nondet_uint32();

    __CPROVER_assume(op <= 3u && av <= 65536u);
    __CPROVER_assume(pk <= 300u && mp <= 300u && idl <= 64u);

    kont_rsb_wave_plan_t wp = kont_rsb_plan_wave_lifecycle(
        ten, au, fw, op, av, 4096u, 10240u, 0u, 1u, 64u, 16u, 4u, 2u,
        idl, pk, mp, 200u, 3000u, 1u);

#ifdef MUTANT_ADMIT_ZERO_TENANT_WAVE
    if (ten == 0ull) { wp.wave_action = KONT_RSB_WAVE_EXEC_ACCEL; }
#endif
#ifdef MUTANT_PARK_PINS_LEASE
    if (wp.wave_action == KONT_RSB_WAVE_PARK_PRESSURE) { wp.pinned_leases_required = 1u; }
#endif
#ifdef MUTANT_QUARANTINE_ADMITS_ACCEL
    if (fw == 1u && kont_rsb_valid_tenant(ten)) { wp.admit_accel_wave = 1u; }
#endif

    if (!kont_rsb_valid_tenant(ten)) {
        assert(wp.wave_action == KONT_RSB_WAVE_REJECT_TENANT);
        assert(wp.pinned_leases_required == 0u);
    } else {
        if (wp.wave_action == KONT_RSB_WAVE_PARK_PRESSURE ||
            wp.wave_action == KONT_RSB_WAVE_REJECT_CAPACITY) {
            assert(wp.pinned_leases_required == 0u);
            assert(wp.admit_accel_wave == 0u);
        }
        if (au || fw) {
            assert(wp.effective_audit_exact == 1u);
            assert(wp.admit_accel_wave == 0u);
            assert(wp.wave_action == KONT_RSB_WAVE_EXEC_QUARANTINE);
        }
        assert(wp.evict_idle_target <= idl);
    }
}

static void check_resume_security_and_firewall(void)
{
    uint64_t caller = nondet_uint64();
    uint64_t owner  = nondet_uint64();
    uint32_t is_pk  = nondet_uint32() & 1u;
    uint64_t cr_ms  = nondet_uint32();
    uint64_t nw_ms  = nondet_uint32();
    uint32_t ttl    = nondet_uint32();
    uint32_t au     = nondet_uint32() & 1u;
    uint32_t live_fw = nondet_uint32() & 1u;
    uint32_t op     = nondet_uint32();
    uint32_t av     = nondet_uint32();
    uint32_t cold   = nondet_uint32() & 1u;

    __CPROVER_assume(op <= 3u && av <= 65536u && ttl <= 700000u);

    kont_rsb_resume_plan_t rp = kont_rsb_plan_resume_decision(
        caller, owner, is_pk, cr_ms, nw_ms, ttl, au, live_fw,
        op, av, 4096u, 10240u, cold, 1u, 64u, 16u, 4u, 2u, 4u);

#ifdef MUTANT_ALLOW_CROSS_TENANT_RESUME
    if (caller != owner) { rp.resume_decision = KONT_RSB_RESUME_EXEC_ACCEL; }
#endif
#ifdef MUTANT_ALLOW_EXPIRED_RESUME
    if (nw_ms > cr_ms + KONT_RSB_MAX_TTL_MS) { rp.resume_decision = KONT_RSB_RESUME_EXEC_ACCEL; }
#endif
#ifdef MUTANT_BYPASS_FIREWALL_ON_RESUME
    if (live_fw == 1u && caller == owner && is_pk == 1u) { rp.allow_escape_compaction = 1u; }
#endif

    if (!kont_rsb_valid_tenant(caller) || !kont_rsb_valid_tenant(owner) || caller != owner) {
        assert(rp.resume_decision == KONT_RSB_RESUME_REJECT_TENANT);
        assert(rp.pinned_leases_required == 0u);
    } else if (!is_pk) {
        assert(rp.resume_decision == KONT_RSB_RESUME_REJECT_STATE);
        assert(rp.pinned_leases_required == 0u);
    } else {
        uint32_t cttl = (ttl > KONT_RSB_MAX_TTL_MS) ? KONT_RSB_MAX_TTL_MS : ttl;
        if (nw_ms < cr_ms || (nw_ms - cr_ms) > (uint64_t)cttl) {
            assert(rp.resume_decision == KONT_RSB_RESUME_REJECT_EXPIRED);
            assert(rp.pinned_leases_required == 0u);
        } else if (live_fw || au) {
            assert(rp.resume_decision == KONT_RSB_RESUME_EXEC_QUARANTINE);
            assert(rp.effective_audit_exact == 1u);
            assert(rp.allow_escape_compaction == 0u);
            if (cold) {
                assert(rp.force_full_restore == 1u);
            }
        } else if (op >= 2u || av < 4096u) {
            assert(rp.resume_decision == KONT_RSB_RESUME_STAY_PARKED);
            assert(rp.pinned_leases_required == 0u);
        }
    }
}

int main(void)
{
    check_conservation_and_slot_cover();
    check_pressure_eviction_bounds();
    check_wave_lifecycle_and_autopark();
    check_resume_security_and_firewall();
    return 0;
}
