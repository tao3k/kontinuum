/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking + 10-Mutant Red-Team Harness for ADR-0136:
 *   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
 *   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload.
 *
 * CBMC_MUTANTS: MUTANT_SKIP_SEQ_CHECK MUTANT_SKIP_PREV_CHECK MUTANT_SKIP_HASH_CHECK MUTANT_ALLOW_ZERO_AUDIT_BYTES MUTANT_SKIP_ROTATE_INCREMENT MUTANT_ALLOW_STALE_EPOCH MUTANT_ALLOW_ZERO_LIMITS MUTANT_MUTATE_ON_REJECT MUTANT_SIGHUP_REGRESS MUTANT_NONZERO_POLICY_BITS
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>

#include "kont_emmu_audit_chain_policy_reload.h"

extern uint64_t nondet_u64(void);
extern uint32_t nondet_u32(void);
extern uint8_t  nondet_u8(void);

static kont_acpr_verify_decision_t eval_verify(
    uint64_t expected_seq,
    const uint8_t expected_prev[32],
    uint64_t entry_seq,
    const uint8_t entry_prev[32],
    uint64_t policy_epoch,
    uint32_t tenant_domain,
    uint32_t event_kind,
    uint32_t http_status,
    const uint8_t payload_digest[32],
    const uint8_t claimed_hash[32])
{
    kont_acpr_verify_decision_t d = kont_acpr_verify_chain_link(
        expected_seq, expected_prev, entry_seq, entry_prev,
        policy_epoch, tenant_domain, event_kind, http_status,
        payload_digest, claimed_hash);
#ifdef MUTANT_SKIP_SEQ_CHECK
    if (d.status_code == KONT_ACPR_VERIFY_SEQ_GAP) {
        d.valid = 1u;
        d.status_code = KONT_ACPR_VERIFY_OK;
        d.http_status = 200u;
    }
#endif
#ifdef MUTANT_SKIP_PREV_CHECK
    if (d.status_code == KONT_ACPR_VERIFY_PREV_MISMATCH) {
        d.valid = 1u;
        d.status_code = KONT_ACPR_VERIFY_OK;
        d.http_status = 200u;
    }
#endif
#ifdef MUTANT_SKIP_HASH_CHECK
    if (d.status_code == KONT_ACPR_VERIFY_HASH_TAMPER) {
        d.valid = 1u;
        d.status_code = KONT_ACPR_VERIFY_OK;
        d.http_status = 200u;
    }
#endif
#ifdef MUTANT_NONZERO_POLICY_BITS
    d.policy_bits = 1u;
#endif
    return d;
}

static kont_acpr_rotate_decision_t eval_rotate(
    uint64_t cur_bytes, uint64_t entry_bytes,
    uint64_t max_audit_bytes, uint64_t cur_rotations)
{
    kont_acpr_rotate_decision_t d = kont_acpr_plan_audit_rotation(
        cur_bytes, entry_bytes, max_audit_bytes, cur_rotations);
#ifdef MUTANT_ALLOW_ZERO_AUDIT_BYTES
    if (max_audit_bytes < KONT_ACPR_MIN_AUDIT_BYTES) {
        d.invalid = 0u;
    }
#endif
#ifdef MUTANT_SKIP_ROTATE_INCREMENT
    if (d.should_rotate) {
        d.next_rotations = cur_rotations;
    }
#endif
    return d;
}

static kont_acpr_reload_decision_t eval_reload(
    uint64_t cur_epoch, uint64_t new_epoch,
    uint64_t cur_ms, uint64_t cur_mb, uint64_t cur_mt, uint64_t cur_ma,
    uint64_t new_ms, uint64_t new_mb, uint64_t new_mt, uint64_t new_ma)
{
    kont_acpr_reload_decision_t d = kont_acpr_validate_policy_reload(
        cur_epoch, new_epoch,
        cur_ms, cur_mb, cur_mt, cur_ma,
        new_ms, new_mb, new_mt, new_ma);
#ifdef MUTANT_ALLOW_STALE_EPOCH
    if (d.status_code == KONT_ACPR_RELOAD_STALE_EPOCH) {
        d.applied = 1u;
        d.status_code = KONT_ACPR_RELOAD_APPLIED;
        d.http_status = 200u;
        d.effective_epoch = new_epoch;
    }
#endif
#ifdef MUTANT_ALLOW_ZERO_LIMITS
    if (new_ms == 0ULL) {
        d.applied = 1u;
        d.status_code = KONT_ACPR_RELOAD_APPLIED;
        d.http_status = 200u;
    }
#endif
#ifdef MUTANT_MUTATE_ON_REJECT
    if (!d.applied) {
        d.effective_max_sessions = new_ms;
    }
#endif
    return d;
}

static kont_acpr_sighup_decision_t eval_sighup(
    uint64_t prev_seen, uint64_t cur_count)
{
    kont_acpr_sighup_decision_t d = kont_acpr_classify_sighup_latch(prev_seen, cur_count);
#ifdef MUTANT_SIGHUP_REGRESS
    if (cur_count < prev_seen) {
        d.next_seen_count = cur_count;
    }
#endif
    return d;
}

int main(void) {
    /* 1. Real FIPS 180-4 SHA-256 chain computation + 1-bit tamper verification */
    uint8_t genesis[32];
    uint8_t payload_dig[32];
    uint8_t hash1[32];
    uint8_t bad_prev[32];
    uint8_t bad_hash[32];
    memset(genesis, 0, sizeof(genesis));
    const uint8_t msg[8] = {'k', 'o', 'n', 't', '-', 'a', 'u', 'd'};
    kont_sha256_bytes(msg, sizeof(msg), payload_dig);

    int ok_comp = kont_acpr_compute_entry_hash(
        genesis, 1ULL, 1ULL, 42u, KONT_ACPR_EVENT_POLICY_RELOAD, 200u,
        payload_dig, hash1);
    assert(ok_comp == 1);

    /* Valid genesis link passes HTTP 200 and advances seq -> 2 */
    kont_acpr_verify_decision_t v_ok = eval_verify(
        1ULL, genesis, 1ULL, genesis, 1ULL, 42u,
        KONT_ACPR_EVENT_POLICY_RELOAD, 200u, payload_dig, hash1);
    assert(v_ok.valid == 1u);
    assert(v_ok.status_code == KONT_ACPR_VERIFY_OK);
    assert(v_ok.http_status == 200u);
    assert(v_ok.policy_bits == 0u);
    assert(v_ok.next_expected_seq == 2ULL);

    /* Sequence gap fails closed HTTP 422 */
    kont_acpr_verify_decision_t v_gap = eval_verify(
        1ULL, genesis, 2ULL, genesis, 1ULL, 42u,
        KONT_ACPR_EVENT_POLICY_RELOAD, 200u, payload_dig, hash1);
    assert(v_gap.valid == 0u);
    assert(v_gap.status_code == KONT_ACPR_VERIFY_SEQ_GAP);
    assert(v_gap.http_status == 422u);
    assert(v_gap.policy_bits == 0u);

    /* 1-bit prev_hash mismatch fails closed HTTP 422 */
    memcpy(bad_prev, genesis, 32u);
    bad_prev[31] ^= 0x01u;
    kont_acpr_verify_decision_t v_prev = eval_verify(
        1ULL, genesis, 1ULL, bad_prev, 1ULL, 42u,
        KONT_ACPR_EVENT_POLICY_RELOAD, 200u, payload_dig, hash1);
    assert(v_prev.valid == 0u);
    assert(v_prev.status_code == KONT_ACPR_VERIFY_PREV_MISMATCH);
    assert(v_prev.http_status == 422u);
    assert(v_prev.policy_bits == 0u);

    /* 1-bit entry_hash tamper fails closed HTTP 422 */
    memcpy(bad_hash, hash1, 32u);
    bad_hash[0] ^= 0x01u;
    kont_acpr_verify_decision_t v_tamp = eval_verify(
        1ULL, genesis, 1ULL, genesis, 1ULL, 42u,
        KONT_ACPR_EVENT_POLICY_RELOAD, 200u, payload_dig, bad_hash);
    assert(v_tamp.valid == 0u);
    assert(v_tamp.status_code == KONT_ACPR_VERIFY_HASH_TAMPER);
    assert(v_tamp.http_status == 422u);
    assert(v_tamp.policy_bits == 0u);

    /* 2. Symbolic overflow-safe atomic `.1` audit rotation planner */
    uint64_t cb  = nondet_u64();
    uint64_t eb  = nondet_u64();
    uint64_t mb  = nondet_u64();
    uint64_t rot = nondet_u64();
    kont_acpr_rotate_decision_t rd = eval_rotate(cb, eb, mb, rot);
    assert(rd.policy_bits == 0u);
    if (eb == 0ULL || mb < KONT_ACPR_MIN_AUDIT_BYTES) {
        assert(rd.invalid == 1u);
        assert(rd.should_rotate == 0u);
        assert(rd.next_rotations == rot);
    } else if (cb > 0ULL && (cb > mb || eb > (mb - cb))) {
        assert(rd.invalid == 0u);
        assert(rd.should_rotate == 1u);
        assert(rd.next_file_bytes == eb);
        if (rot < UINT64_MAX) {
            assert(rd.next_rotations == rot + 1ULL);
        }
    } else {
        assert(rd.invalid == 0u);
        assert(rd.should_rotate == 0u);
        assert(rd.next_rotations == rot);
    }

    /* 3. Symbolic fail-closed zero-downtime policy reload validator */
    uint64_t ce = nondet_u64();
    uint64_t ne = nondet_u64();
    uint64_t cms = nondet_u64();
    uint64_t cmb = nondet_u64();
    uint64_t cmt = nondet_u64();
    uint64_t cma = nondet_u64();
    uint64_t nms = nondet_u64();
    uint64_t nmb = nondet_u64();
    uint64_t nmt = nondet_u64();
    uint64_t nma = nondet_u64();
    kont_acpr_reload_decision_t pd = eval_reload(
        ce, ne, cms, cmb, cmt, cma, nms, nmb, nmt, nma);
    assert(pd.policy_bits == 0u);
    int limits_ok =
        (nms > 0ULL && nms <= KONT_ACPR_MAX_SESSIONS_CAP &&
         nmb > 0ULL && nmb <= KONT_ACPR_MAX_BYTES_CAP &&
         nmt > 0ULL && nmt <= KONT_ACPR_MAX_TOKENS_CAP &&
         nma >= KONT_ACPR_MIN_AUDIT_BYTES && nma <= KONT_ACPR_MAX_AUDIT_BYTES_CAP);
    if (!limits_ok) {
        assert(pd.applied == 0u);
        assert(pd.status_code == KONT_ACPR_RELOAD_INVALID_LIMITS);
        assert(pd.http_status == 400u);
        assert(pd.effective_epoch == ce);
        assert(pd.effective_max_sessions == cms);
        assert(pd.effective_max_bytes == cmb);
        assert(pd.effective_max_tokens == cmt);
        assert(pd.effective_max_audit_bytes == cma);
    } else if (ne <= ce) {
        assert(pd.applied == 0u);
        assert(pd.status_code == KONT_ACPR_RELOAD_STALE_EPOCH);
        assert(pd.http_status == 409u);
        assert(pd.effective_epoch == ce);
        assert(pd.effective_max_sessions == cms);
        assert(pd.effective_max_bytes == cmb);
        assert(pd.effective_max_tokens == cmt);
        assert(pd.effective_max_audit_bytes == cma);
    } else {
        assert(pd.applied == 1u);
        assert(pd.status_code == KONT_ACPR_RELOAD_APPLIED);
        assert(pd.http_status == 200u);
        assert(pd.effective_epoch == ne);
        assert(pd.effective_max_sessions == nms);
        assert(pd.effective_max_bytes == nmb);
        assert(pd.effective_max_tokens == nmt);
        assert(pd.effective_max_audit_bytes == nma);
    }

    /* 4. Symbolic monotone SIGHUP latch classifier */
    uint64_t ps = nondet_u64();
    uint64_t cs = nondet_u64();
    kont_acpr_sighup_decision_t sd = eval_sighup(ps, cs);
    assert(sd.policy_bits == 0u);
    assert(sd.next_seen_count >= ps);
    if (cs > ps) {
        assert(sd.pending_reload == 1u);
        assert(sd.next_seen_count == cs);
        assert(sd.delta_signals == cs - ps);
    } else {
        assert(sd.pending_reload == 0u);
        assert(sd.next_seen_count == ps);
        assert(sd.delta_signals == 0ULL);
    }

    return 0;
}
