/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Gate-1 CBMC Bounded Model Checking + 10 Red-Team Mutant Harness for ADR-0132:
 *   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
 *   Checkpoints (`csrc/include/kont_emmu_durable_streaming_checkpoint.h`).
 *
 * CBMC_MUTANTS: MUTANT_SKIP_ZERO_TENANT_GUARD MUTANT_ALLOW_TAMPERED_SEAL MUTANT_SKIP_TENANT_MATCH MUTANT_SKIP_GEOMETRY_MATCH MUTANT_SKIP_TTL_EXPIRY MUTANT_PICK_STALER_EPOCH MUTANT_SKIP_PRIMARY_SELF_HEAL MUTANT_CLEAR_QUARANTINE_ON_RESTART MUTANT_ROTATE_POISONED_PRIMARY MUTANT_ALLOW_EPOCH_REGRESSION
 */

#include <assert.h>
#include <stdint.h>

#include "kont_emmu_durable_streaming_checkpoint.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

static kont_dsc_record_t make_valid_record(
    uint32_t tenant, uint64_t skh, uint64_t epoch,
    uint64_t total, uint64_t committed, uint64_t chunk,
    uint64_t created, uint64_t ttl, uint32_t qlatch, uint32_t audit,
    uint64_t geom)
{
    kont_dsc_record_t r;
    r.magic              = KONT_DSC_MAGIC;
    r.schema_version     = KONT_DSC_SCHEMA_VERSION;
    r.tenant_domain      = tenant;
    r.quarantine_latched = qlatch;
    r.audit_exact        = audit;
    r.session_key_hash   = skh;
    r.epoch_gen          = epoch;
    r.total_tokens       = total;
    r.committed_seq      = committed;
    r.chunk_tokens       = chunk;
    r.slot_bytes         = 1048576ull;
    r.created_ms         = created;
    r.ttl_ms             = ttl;
    r.geometry_digest    = geom;
    return r;
}

int main(void)
{
    uint32_t tenant = nondet_u32();
    uint32_t other_tenant = nondet_u32();
    uint64_t skh = nondet_u64();
    uint64_t geom = nondet_u64();
    uint64_t other_geom = nondet_u64();
    uint64_t ep_a = nondet_u64();
    uint64_t ep_b = nondet_u64();
    uint64_t total = nondet_u64();
    uint64_t comm = nondet_u64();
    uint64_t chunk = nondet_u64();
    uint64_t created = nondet_u64();
    uint64_t ttl = nondet_u64();
    uint64_t now = nondet_u64();
    uint32_t ql = nondet_u32() & 1u;
    uint32_t aud = nondet_u32() & 1u;
    uint32_t live_fw = nondet_u32() & 1u;

    __CPROVER_assume(tenant > 0u);
    __CPROVER_assume(other_tenant > 0u && other_tenant != tenant);
    __CPROVER_assume(skh > 0ull);
    __CPROVER_assume(geom > 0ull);
    __CPROVER_assume(other_geom > 0ull && other_geom != geom);
    __CPROVER_assume(ep_a >= 1ull && ep_a < 1000000ull);
    __CPROVER_assume(ep_b >= 1ull && ep_b < 1000000ull);
    __CPROVER_assume(total >= 1ull && total <= (uint64_t)KONT_SSF_MAX_TOTAL_TOKENS);
    __CPROVER_assume(comm <= total);
    __CPROVER_assume(chunk >= 1ull && chunk <= (uint64_t)KONT_SSF_MAX_CHUNK_TOKENS);
    __CPROVER_assume(created <= 1000000000ull);
    __CPROVER_assume(ttl >= 1ull && ttl <= 1000000000ull);
    __CPROVER_assume(now >= created && (now - created) <= ttl);

    kont_dsc_record_t rec_a = make_valid_record(tenant, skh, ep_a, total, comm, chunk, created, ttl, ql, aud, geom);
    kont_dsc_record_t rec_b = make_valid_record(tenant, skh, ep_b, total, comm, chunk, created, ttl, ql, aud, geom);
    kont_dsc_recovery_plan_t plan;
    kont_dsc_rotation_plan_t rplan;

    /* 1. Zero tenant MUST fail closed 403 */
    kont_dsc_plan_ab_recovery(1u, 1u, 1u, &rec_a, 1u, 1u, 1u, &rec_b,
                              0u, skh, geom, now, comm, live_fw, &plan);
#ifdef MUTANT_SKIP_ZERO_TENANT_GUARD
    plan.admitted = 1u;
#endif
    assert(plan.admitted == 0u);
    assert(plan.http_status == 403u);
    assert(plan.policy_bits == 0u);

    /* 2. Both slots tampered -> fail closed 409 */
    kont_dsc_plan_ab_recovery(1u, 1u, 0u, &rec_a, 1u, 1u, 0u, &rec_b,
                              tenant, skh, geom, now, comm, live_fw, &plan);
#ifdef MUTANT_ALLOW_TAMPERED_SEAL
    plan.admitted = 1u;
#endif
    assert(plan.admitted == 0u);
    assert(plan.http_status == 409u);
    assert(plan.recovery_status == (uint32_t)KONT_DSC_REC_BOTH_REJECTED);

    /* 3. Cross-tenant hijack -> fail closed 403 */
    kont_dsc_plan_ab_recovery(1u, 1u, 1u, &rec_a, 1u, 1u, 1u, &rec_b,
                              other_tenant, skh, geom, now, comm, live_fw, &plan);
#ifdef MUTANT_SKIP_TENANT_MATCH
    plan.admitted = 1u;
#endif
    assert(plan.admitted == 0u);
    assert(plan.http_status == 403u);

    /* 4. Geometry mismatch across restart -> fail closed 409 */
    kont_dsc_plan_ab_recovery(1u, 1u, 1u, &rec_a, 1u, 1u, 1u, &rec_b,
                              tenant, skh, other_geom, now, comm, live_fw, &plan);
#ifdef MUTANT_SKIP_GEOMETRY_MATCH
    plan.admitted = 1u;
#endif
    assert(plan.admitted == 0u);
    assert(plan.http_status == 409u);
    assert(plan.recovery_status == (uint32_t)KONT_DSC_REC_GEOMETRY_MISMATCH);

    /* 5. Expired checkpoint -> fail closed 410 */
    kont_dsc_plan_ab_recovery(1u, 1u, 1u, &rec_a, 1u, 1u, 1u, &rec_b,
                              tenant, skh, geom, created + ttl + 1ull, comm, live_fw, &plan);
#ifdef MUTANT_SKIP_TTL_EXPIRY
    plan.admitted = 1u;
#endif
    assert(plan.admitted == 0u);
    assert(plan.http_status == 410u);
    assert(plan.recovery_status == (uint32_t)KONT_DSC_REC_EXPIRED);

    /* 6. Both valid with ep_b > ep_a -> selects strictly newer Slot B + self-heals primary */
    if (ep_b > ep_a) {
        kont_dsc_plan_ab_recovery(1u, 1u, 1u, &rec_a, 1u, 1u, 1u, &rec_b,
                                  tenant, skh, geom, now, comm, live_fw, &plan);
#ifdef MUTANT_PICK_STALER_EPOCH
        plan.recovered_epoch_gen = ep_a;
#endif
        assert(plan.admitted == 1u);
        assert(plan.chosen_origin == (uint32_t)KONT_DSC_ORIGIN_PREVIOUS);
        assert(plan.recovered_epoch_gen == ep_b);
        assert(plan.self_heal_primary == 1u);
    }

    /* 7. Primary tampered, Slot B valid -> fallback to Slot B + self-heal primary */
    kont_dsc_plan_ab_recovery(1u, 1u, 0u, &rec_a, 1u, 1u, 1u, &rec_b,
                              tenant, skh, geom, now, comm, live_fw, &plan);
#ifdef MUTANT_SKIP_PRIMARY_SELF_HEAL
    plan.self_heal_primary = 0u;
#endif
    assert(plan.admitted == 1u);
    assert(plan.chosen_origin == (uint32_t)KONT_DSC_ORIGIN_PREVIOUS);
    assert(plan.fallback_used == 1u);
    assert(plan.self_heal_primary == 1u);
    assert(plan.emit_start == comm);
    assert(plan.emit_end == plan.emit_start + plan.emit_count);
    assert(plan.emit_end <= total);

    /* 8. Monotonic quarantine latch survives restart even when live_fw == 0 */
    {
        kont_dsc_record_t qrec = make_valid_record(tenant, skh, ep_a, total, comm, chunk, created, ttl, 1u, 0u, geom);
        kont_dsc_plan_ab_recovery(1u, 1u, 1u, &qrec, 0u, 0u, 0u, &rec_b,
                                  tenant, skh, geom, now, comm, 0u, &plan);
#ifdef MUTANT_CLEAR_QUARANTINE_ON_RESTART
        plan.effective_quarantine = 0u;
#endif
        assert(plan.admitted == 1u);
        assert(plan.effective_quarantine == 1u);
        assert(plan.effective_audit_exact == 1u);
        assert(plan.force_full_restore == 1u);
        assert(plan.allow_escape_compaction == 0u);
    }

    /* 9. Poison-proof rotation guard: tampered primary NEVER rotates into Slot B */
    {
        kont_dsc_record_t next_r = make_valid_record(tenant, skh, ep_a + 1ull, total, comm, chunk, created, ttl, ql, aud, geom);
        kont_dsc_allow_rotate_primary_to_prev(1u, 1u, 0u, &rec_a, &next_r, &rplan);
#ifdef MUTANT_ROTATE_POISONED_PRIMARY
        rplan.rotate_primary_to_prev = 1u;
#endif
        assert(rplan.allow_write == 1u);
        assert(rplan.rotate_primary_to_prev == 0u);
        assert(rplan.rotation_action == (uint32_t)KONT_DSC_ROTATE_SKIP_POISONED);
        assert(rplan.policy_bits == 0u);
    }

    /* 10. Regression guard: epoch_gen <= primary fails closed 409 */
    {
        kont_dsc_record_t reg_r = make_valid_record(tenant, skh, ep_a, total, comm, chunk, created, ttl, ql, aud, geom);
        kont_dsc_allow_rotate_primary_to_prev(1u, 1u, 1u, &rec_a, &reg_r, &rplan);
#ifdef MUTANT_ALLOW_EPOCH_REGRESSION
        rplan.allow_write = 1u;
#endif
        assert(rplan.allow_write == 0u);
        assert(rplan.rotate_primary_to_prev == 0u);
        assert(rplan.http_status == 409u);
    }

    /* 11. Constant-time seal equality + canonical 88-byte serialization determinism */
    {
        uint8_t s1[KONT_DSC_SEAL_BYTES];
        uint8_t s2[KONT_DSC_SEAL_BYTES];
        uint8_t c1[KONT_DSC_CANONICAL_BYTES];
        uint8_t c2[KONT_DSC_CANONICAL_BYTES];
        for (uint32_t i = 0u; i < KONT_DSC_SEAL_BYTES; ++i) {
            s1[i] = (uint8_t)(i + 1u);
            s2[i] = (uint8_t)(i + 1u);
        }
        assert(kont_dsc_ct_eq_seal(s1, s2) == 1u);
        s2[17] ^= 0x01u;
        assert(kont_dsc_ct_eq_seal(s1, s2) == 0u);
        kont_dsc_canonical_serialize(&rec_a, c1);
        kont_dsc_canonical_serialize(&rec_a, c2);
        assert(c1[0] == (uint8_t)(KONT_DSC_MAGIC & 0xFFu));
        assert(c1[80] == c2[80]);
    }

    return 0;
}
