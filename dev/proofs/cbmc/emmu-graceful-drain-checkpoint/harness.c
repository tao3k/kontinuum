/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Gate-1 CBMC Bounded Model Checking + 10 Red-Team Mutant Harness for ADR-0133:
 *   Single-Writer Kernel-Locked Graceful Drain & Live Checkpoint Handoff Engine
 *   (`csrc/include/kont_emmu_graceful_drain_checkpoint.h`).
 *
 * CBMC_MUTANTS: MUTANT_ALLOW_NEW_START_WHILE_DRAINING MUTANT_REJECT_RESUME_WHILE_DRAINING MUTANT_ALLOW_UNLOCKED_ADMISSION MUTANT_SKIP_STALE_EPOCH_CHECK MUTANT_ALLOW_BACKWARD_RESURRECTION MUTANT_SEAL_WITH_LEAKED_HANDLES MUTANT_STOP_WHILE_LOCK_HELD MUTANT_ALLOW_ZOMBIE_FENCED_WRITE MUTANT_ACCEPT_TAMPERED_HANDOFF_SEAL MUTANT_ACCEPT_STALE_HANDOFF_EPOCH
 */

#include <assert.h>
#include <stdint.h>

#include "kont_emmu_graceful_drain_checkpoint.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

static kont_gdc_handoff_ticket_t make_valid_ticket(
    uint64_t src_ep,
    uint32_t sealed_n,
    uint32_t quar_n,
    uint64_t dir_dig,
    uint8_t seal_byte
) {
    kont_gdc_handoff_ticket_t t;
    t.magic                      = KONT_GDC_TICKET_MAGIC;
    t.format_version             = KONT_GDC_TICKET_VERSION;
    t.source_pid                 = 4242U;
    t.source_drain_state         = KONT_GDC_STATE_SEALED;
    t.source_fence_epoch         = src_ep;
    t.target_min_epoch           = src_ep + 1ULL;
    t.sealed_sessions_count      = sealed_n;
    t.quarantined_sessions_count = quar_n;
    t.remaining_active_slots     = 0U;
    t.remaining_open_handles     = 0U;
    t.remaining_inflight_waves   = 0U;
    t._reserved                  = 0U;
    t.directory_digest           = dir_dig;
    t.sessions_merkle_root       = 0x1122334455667788ULL;
    for (uint32_t i = 0U; i < KONT_GDC_SEAL_BYTES; ++i) {
        t.seal_sha256[i] = (uint8_t)(seal_byte ^ (uint8_t)i);
    }
    return t;
}

int main(void) {
    /* 1. Drain admission: reject new starts fail-closed 503 while admitting resumes 200 */
    {
        kont_gdc_lifecycle_state_t st;
        st.drain_state          = KONT_GDC_STATE_DRAINING;
        st.lock_held            = 1U;
        st.owner_pid            = 1001U;
        st._pad0                = 0U;
        st.writer_fence_epoch   = 7ULL;
        st.inflight_waves       = 2U;
        st.active_bank_slots    = 1U;
        st.open_silicon_handles = 2U;
        st.sealed_sessions_count = 0U;

        kont_gdc_transition_result_t r_start = kont_gdc_admit_request(&st, 1U, 7ULL);
#ifdef MUTANT_ALLOW_NEW_START_WHILE_DRAINING
        r_start.admitted = 1U;
#endif
        assert(r_start.admitted == 0U);
        assert(r_start.http_status == 503U);
        assert(r_start.policy_bits == 0U);

        kont_gdc_transition_result_t r_resume = kont_gdc_admit_request(&st, 0U, 7ULL);
#ifdef MUTANT_REJECT_RESUME_WHILE_DRAINING
        r_resume.admitted = 0U;
#endif
        assert(r_resume.admitted == 1U);
        assert(r_resume.http_status == 200U);
        assert(r_resume.policy_bits == 0U);
    }

    /* 2. Unlocked writer and stale request fence epoch must fail closed 409 */
    {
        kont_gdc_lifecycle_state_t st;
        st.drain_state          = KONT_GDC_STATE_ACTIVE;
        st.lock_held            = 0U;
        st.owner_pid            = 1001U;
        st._pad0                = 0U;
        st.writer_fence_epoch   = 5ULL;
        st.inflight_waves       = 0U;
        st.active_bank_slots    = 0U;
        st.open_silicon_handles = 0U;
        st.sealed_sessions_count = 0U;

        kont_gdc_transition_result_t r_unlk = kont_gdc_admit_request(&st, 1U, 5ULL);
#ifdef MUTANT_ALLOW_UNLOCKED_ADMISSION
        r_unlk.admitted = 1U;
#endif
        assert(r_unlk.admitted == 0U);
        assert(r_unlk.http_status == 409U);

        st.lock_held = 1U;
        kont_gdc_transition_result_t r_stale = kont_gdc_admit_request(&st, 0U, 4ULL);
#ifdef MUTANT_SKIP_STALE_EPOCH_CHECK
        r_stale.admitted = 1U;
#endif
        assert(r_stale.admitted == 0U);
        assert(r_stale.http_status == 409U);
    }

    /* 3. Strictly monotone Drain FSM: forbid backward resurrection, leaked-handle seal, locked stop */
    {
        kont_gdc_lifecycle_state_t st;
        st.drain_state          = KONT_GDC_STATE_DRAINING;
        st.lock_held            = 1U;
        st.owner_pid            = 1001U;
        st._pad0                = 0U;
        st.writer_fence_epoch   = 3ULL;
        st.inflight_waves       = 0U;
        st.active_bank_slots    = 0U;
        st.open_silicon_handles = 1U; /* leaked handle! */
        st.sealed_sessions_count = 2U;

        kont_gdc_transition_result_t r_back = kont_gdc_step_drain_fsm(&st, KONT_GDC_STATE_ACTIVE);
#ifdef MUTANT_ALLOW_BACKWARD_RESURRECTION
        r_back.admitted = 1U;
#endif
        assert(r_back.admitted == 0U);

        kont_gdc_transition_result_t r_leak = kont_gdc_step_drain_fsm(&st, KONT_GDC_STATE_SEALED);
#ifdef MUTANT_SEAL_WITH_LEAKED_HANDLES
        r_leak.admitted = 1U;
#endif
        assert(r_leak.admitted == 0U);
        assert(r_leak.http_status == 409U);

        /* Once handles & slots reach 0, DRAINING -> SEALED succeeds */
        st.open_silicon_handles = 0U;
        kont_gdc_transition_result_t r_seal = kont_gdc_step_drain_fsm(&st, KONT_GDC_STATE_SEALED);
        assert(r_seal.admitted == 1U);
        assert(r_seal.next_state == KONT_GDC_STATE_SEALED);

        /* SEALED -> STOPPED MUST fail while kernel flock is still held */
        st.drain_state = KONT_GDC_STATE_SEALED;
        kont_gdc_transition_result_t r_stop_lk = kont_gdc_step_drain_fsm(&st, KONT_GDC_STATE_STOPPED);
#ifdef MUTANT_STOP_WHILE_LOCK_HELD
        r_stop_lk.admitted = 1U;
#endif
        assert(r_stop_lk.admitted == 0U);

        /* After flock release, SEALED -> STOPPED succeeds */
        st.lock_held = 0U;
        kont_gdc_transition_result_t r_stop_ok = kont_gdc_step_drain_fsm(&st, KONT_GDC_STATE_STOPPED);
        assert(r_stop_ok.admitted == 1U);
        assert(r_stop_ok.next_state == KONT_GDC_STATE_STOPPED);
    }

    /* 4. Zombie old-writer fence guard */
    {
        uint64_t old_ep = nondet_u64();
        uint64_t new_ep = nondet_u64();
        if (old_ep >= 1ULL && new_ep > old_ep) {
            uint32_t allow = kont_gdc_allow_fenced_write(1U, old_ep, new_ep);
#ifdef MUTANT_ALLOW_ZOMBIE_FENCED_WRITE
            allow = 1U;
#endif
            assert(allow == 0U);
            assert(kont_gdc_allow_fenced_write(1U, new_ep, new_ep) == 1U);
            assert(kont_gdc_allow_fenced_write(0U, new_ep, new_ep) == 0U);
        }
    }

    /* 5. Cryptographic Handoff Ticket Verification (tamper + stale epoch + valid handoff) */
    {
        uint64_t src_ep  = 11ULL;
        uint64_t dir_dig = 0xCAFEBABE01020304ULL;
        kont_gdc_handoff_ticket_t t = make_valid_ticket(src_ep, 4U, 1U, dir_dig, 0xA5U);

        uint8_t good_seal[KONT_GDC_SEAL_BYTES];
        uint8_t bad_seal[KONT_GDC_SEAL_BYTES];
        for (uint32_t i = 0U; i < KONT_GDC_SEAL_BYTES; ++i) {
            good_seal[i] = t.seal_sha256[i];
            bad_seal[i]  = t.seal_sha256[i];
        }
        bad_seal[7] ^= 0x01U; /* 1-bit tamper */

        /* Valid handoff succeeds */
        kont_gdc_handoff_verify_result_t ok =
            kont_gdc_verify_handoff_ticket(&t, good_seal, 1U, src_ep + 1ULL, dir_dig, 4U);
        assert(ok.admitted == 1U);
        assert(ok.status == KONT_GDC_HANDOFF_OK);
        assert(ok.http_status == 200U);
        assert(ok.policy_bits == 0U);

        /* 1-bit tampered seal MUST fail closed 422 */
        kont_gdc_handoff_verify_result_t tamp =
            kont_gdc_verify_handoff_ticket(&t, bad_seal, 1U, src_ep + 1ULL, dir_dig, 4U);
#ifdef MUTANT_ACCEPT_TAMPERED_HANDOFF_SEAL
        tamp.admitted = 1U;
#endif
        assert(tamp.admitted == 0U);
        assert(tamp.status == KONT_GDC_HANDOFF_SEAL_MISMATCH);
        assert(tamp.http_status == 422U);

        /* Stale target epoch (<= source_fence_epoch) MUST fail closed 409 */
        kont_gdc_handoff_verify_result_t stale =
            kont_gdc_verify_handoff_ticket(&t, good_seal, 1U, src_ep, dir_dig, 4U);
#ifdef MUTANT_ACCEPT_STALE_HANDOFF_EPOCH
        stale.admitted = 1U;
#endif
        assert(stale.admitted == 0U);
        assert(stale.status == KONT_GDC_HANDOFF_STALE_EPOCH);
        assert(stale.http_status == 409U);

        /* Canonical serialization determinism check */
        uint8_t b1[KONT_GDC_TICKET_PAYLOAD_BYTES];
        uint8_t b2[KONT_GDC_TICKET_PAYLOAD_BYTES];
        kont_gdc_canonical_ticket_serialize(&t, b1);
        kont_gdc_canonical_ticket_serialize(&t, b2);
        assert(b1[0] == b2[0] && b1[71] == b2[71]);
    }

    return 0;
}
