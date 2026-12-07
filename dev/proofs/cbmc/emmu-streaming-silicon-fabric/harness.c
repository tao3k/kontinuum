/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC Bounded Model Checking Harness for ADR-0119:
 *   Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric
 *   (`csrc/include/kont_emmu_streaming_silicon_fabric.h`).
 *
 * CBMC_MUTANTS: MUTANT_PROBE_FAIL_NOT_CLAMPED MUTANT_BELOW_RESERVE_NONZERO MUTANT_BYTE_EVICT_EXCEEDS_IDLE MUTANT_BYTE_ADMIT_OVER_BUDGET MUTANT_CURSOR_REPLAY_EMITS MUTANT_CURSOR_AHEAD_EMITS MUTANT_CROSS_TENANT_RESUME MUTANT_EXPIRED_STREAM_RESUME MUTANT_FIREWALL_RESUME_COMPACTS MUTANT_PRESSURE_PARK_PINS_OR_DRIFTS
 */

#include <assert.h>
#include <stdint.h>
#include <stddef.h>

#include "kont_emmu_streaming_silicon_fabric.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void)
{
    /* 1. Live Mach UMA byte-budget ceiling & fail-closed checks */
    uint64_t static_cap  = (uint64_t)nondet_u32() * 1024ull;
    uint64_t uma_avail   = (uint64_t)nondet_u32() * 1024ull;
    uint64_t headroom    = (uint64_t)(nondet_u32() % 12000u);
    uint64_t min_reserve = (uint64_t)nondet_u32() * 1024ull;
    uint64_t fallback    = (uint64_t)nondet_u32() * 1024ull;
    uint32_t probe_ok    = nondet_u32() & 1u;

    uint64_t eff_budget = kont_ssf_effective_byte_budget(
        static_cap, uma_avail, headroom, min_reserve, probe_ok, fallback);
#ifdef MUTANT_PROBE_FAIL_NOT_CLAMPED
    if (probe_ok == 0u) eff_budget = static_cap + 1ull;
#endif
#ifdef MUTANT_BELOW_RESERVE_NONZERO
    if (probe_ok != 0u && uma_avail <= min_reserve) eff_budget = 1ull;
#endif
    assert(eff_budget <= static_cap);
    if (probe_ok == 0u) {
        assert(eff_budget == kont_ssf_min_u64(static_cap, fallback));
    } else if (uma_avail <= min_reserve) {
        assert(eff_budget == 0ull);
    }

    /* 2. Byte-budget idle-only eviction & admission conservation */
    uint64_t act_b = (uint64_t)(nondet_u32() % 1000000u);
    uint64_t idl_b = (uint64_t)(nondet_u32() % 1000000u);
    uint64_t inc_b = (uint64_t)(nondet_u32() % 1000000u);
    uint64_t bdg_b = (uint64_t)(nondet_u32() % 1500000u);

    kont_ssf_byte_plan_t bp = kont_ssf_plan_byte_eviction(act_b, idl_b, inc_b, bdg_b);
#ifdef MUTANT_BYTE_EVICT_EXCEEDS_IDLE
    bp.need_evict_bytes = idl_b + 1ull;
#endif
#ifdef MUTANT_BYTE_ADMIT_OVER_BUDGET
    if (act_b + inc_b > bdg_b) bp.byte_admit_ok = 1u;
#endif
    assert(bp.need_evict_bytes <= idl_b);
    if (bp.byte_admit_ok != 0u) {
        uint64_t post_idle = idl_b - bp.need_evict_bytes;
        assert(act_b <= bdg_b);
        assert(inc_b <= bdg_b - act_b);
        assert(post_idle <= bdg_b - act_b - inc_b);
    }

    /* 3. Commit-barrier cursor validation (zero duplicate, zero gap, contiguous partition) */
    uint32_t total_tok = 1u + (nondet_u32() % 1024u);
    uint32_t chunk_tok = 1u + (nondet_u32() % 64u);
    uint32_t cseq      = nondet_u32() % (total_tok + 1u);
    uint32_t rcur      = nondet_u32() % (total_tok + 4u);

    uint32_t es = 0u, ee = 0u, ec = 0u;
    uint32_t cstat = kont_ssf_validate_cursor(cseq, rcur, total_tok, chunk_tok, &es, &ee, &ec);
#ifdef MUTANT_CURSOR_REPLAY_EMITS
    if (rcur < cseq) ec = 1u;
#endif
#ifdef MUTANT_CURSOR_AHEAD_EMITS
    if (rcur > cseq) ec = 1u;
#endif
    if (rcur < cseq) {
        assert(cstat == KONT_SSF_CURSOR_REPLAY);
        assert(ec == 0u);
    } else if (rcur > cseq) {
        assert(cstat == KONT_SSF_CURSOR_AHEAD);
        assert(ec == 0u);
    } else if (cseq == total_tok) {
        assert(cstat == KONT_SSF_CURSOR_DONE);
        assert(ec == 0u);
        assert(ee == total_tok);
    } else {
        assert(cstat == KONT_SSF_CURSOR_OK);
        assert(es == cseq);
        assert(ec > 0u && ec <= chunk_tok);
        assert(ee == cseq + ec);
        assert(ee <= total_tok);
        /* Next segment starts exactly where this segment ended (disjoint contiguous partition). */
        uint32_t es2 = 0u, ee2 = 0u, ec2 = 0u;
        uint32_t cstat2 = kont_ssf_validate_cursor(ee, ee, total_tok, chunk_tok, &es2, &ee2, &ec2);
        assert(es2 == ee);
        assert(ec + ec2 <= total_tok - cseq);
        assert(cstat2 == KONT_SSF_CURSOR_OK || cstat2 == KONT_SSF_CURSOR_DONE);
    }

    /* 4. Cross-thread resume: tenant seal, TTL, mid-park Firewall quarantine, and pressure zero-pin */
    uint64_t owner_t = (uint64_t)(nondet_u32() % 5u);
    uint64_t req_t   = (uint64_t)(nondet_u32() % 5u);
    uint32_t parked  = nondet_u32() & 1u;
    uint64_t created = (uint64_t)(nondet_u32() % 10000u);
    uint64_t ttl     = (uint64_t)(100u + (nondet_u32() % 5000u));
    uint64_t now     = (uint64_t)(nondet_u32() % 20000u);
    uint32_t req_aud = nondet_u32() & 1u;
    uint32_t live_fw = nondet_u32() & 1u;
    uint32_t avail_m = nondet_u32() % 24576u;
    uint32_t press_l = nondet_u32() % 3u;
    uint32_t pok     = nondet_u32() & 1u;
    uint32_t idle_sl = nondet_u32() % 8u;

    kont_ssf_segment_plan_t sp = kont_ssf_plan_stream_resume(
        owner_t, req_t, parked, created, ttl, now,
        cseq, rcur, total_tok, chunk_tok,
        req_aud, live_fw,
        avail_m, 4096u, 10240u, press_l, pok,
        1u, 1u, 64u, 16u, 8u, 4u, idle_sl,
        act_b, idl_b, inc_b,
        KONT_SSF_DEFAULT_STATIC_CAP_BYTES,
        KONT_SSF_DEFAULT_HEADROOM_BPS,
        KONT_SSF_DEFAULT_MIN_RESERVE_BYTES,
        KONT_SSF_DEFAULT_FALLBACK_BYTES);

#ifdef MUTANT_CROSS_TENANT_RESUME
    if (owner_t != req_t) sp.segment_action = KONT_SSF_SEG_EMIT_ACCEL;
#endif
#ifdef MUTANT_EXPIRED_STREAM_RESUME
    if (now < created || (now - created) > ttl) sp.segment_action = KONT_SSF_SEG_EMIT_ACCEL;
#endif
#ifdef MUTANT_FIREWALL_RESUME_COMPACTS
    if (live_fw != 0u && sp.segment_action == KONT_SSF_SEG_EMIT_QUARANTINE) {
        sp.allow_escape_compaction = 1u;
    }
#endif
#ifdef MUTANT_PRESSURE_PARK_PINS_OR_DRIFTS
    if (sp.segment_action == KONT_SSF_SEG_PARK_PRESSURE) {
        sp.pinned_leases_required = 1u;
    }
#endif

    if (owner_t == 0ull || req_t == 0ull || owner_t != req_t) {
        assert(sp.segment_action == KONT_SSF_SEG_REJECT_TENANT);
        assert(sp.pinned_leases_required == 0u);
        assert(sp.emit_count == 0u);
    } else if (parked == 0u) {
        assert(sp.segment_action == KONT_SSF_SEG_REJECT_STATE);
        assert(sp.pinned_leases_required == 0u);
    } else if (now < created || (now - created) > ttl) {
        assert(sp.segment_action == KONT_SSF_SEG_REJECT_EXPIRED);
        assert(sp.pinned_leases_required == 0u);
    } else if (rcur != cseq) {
        assert(sp.segment_action == KONT_SSF_SEG_REJECT_CURSOR);
        assert(sp.pinned_leases_required == 0u);
        assert(sp.emit_count == 0u);
    } else if (cseq == total_tok) {
        assert(sp.segment_action == KONT_SSF_SEG_COMPLETE);
        assert(sp.pinned_leases_required == 0u);
        assert(sp.emit_count == 0u);
    } else {
        if (live_fw != 0u) {
            assert(sp.segment_action == KONT_SSF_SEG_EMIT_QUARANTINE);
            assert(sp.effective_audit_exact == 1u);
            assert(sp.force_full_restore == 1u);
            assert(sp.allow_escape_compaction == 0u);
        }
        if (sp.segment_action == KONT_SSF_SEG_PARK_PRESSURE) {
            assert(sp.pinned_leases_required == 0u);
            assert(sp.emit_count == 0u);
            assert(sp.next_committed_seq == cseq);
        }
        assert(sp.evict_idle_slots_target <= idle_sl);
    }

    return 0;
}
