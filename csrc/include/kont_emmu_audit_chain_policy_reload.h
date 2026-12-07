/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Single-Source Pure-C11 Contract for ADR-0136:
 *   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
 *   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload
 *   (`Runtime.emmu +audit-chain-policy-reload`).
 *
 * Separation of Gerbil-Scheme and C Frameworks:
 *   - Pure C11 mathematical/cryptographic state machine + POSIX `sigaction`
 *     signal-safe SIGHUP counter (`volatile sig_atomic_t`).
 *   - ZERO OpenSSL/libcrypto dependencies (reuses `csrc/core/kont_sha256.h`).
 *   - ZERO environment-variable reads, ZERO hardcoded model names, ZERO
 *     background threads, `policy_bits == 0` unconditionally.
 */

#ifndef KONT_EMMU_AUDIT_CHAIN_POLICY_RELOAD_H
#define KONT_EMMU_AUDIT_CHAIN_POLICY_RELOAD_H

#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include "../core/kont_sha256.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Capability bitmask (5 bits = 31) */
#define KONT_ACPR_CAP_SHA256_CHAIN         (1u << 0)
#define KONT_ACPR_CAP_CHAIN_VERIFY         (1u << 1)
#define KONT_ACPR_CAP_ATOMIC_ROTATE        (1u << 2)
#define KONT_ACPR_CAP_SIGHUP_LATCH         (1u << 3)
#define KONT_ACPR_CAP_POLICY_RELOAD_GUARD  (1u << 4)
#define KONT_ACPR_CAPS_ALL                 31u

/* Hard fail-closed policy sanity bounds */
#define KONT_ACPR_MIN_AUDIT_BYTES          256ULL
#define KONT_ACPR_MAX_SESSIONS_CAP         1048576ULL
#define KONT_ACPR_MAX_BYTES_CAP            (1ULL << 50)
#define KONT_ACPR_MAX_TOKENS_CAP           (1ULL << 40)
#define KONT_ACPR_MAX_AUDIT_BYTES_CAP      (1ULL << 40)

/* Chain verification status codes */
#define KONT_ACPR_VERIFY_OK                0u
#define KONT_ACPR_VERIFY_SEQ_GAP           1u
#define KONT_ACPR_VERIFY_PREV_MISMATCH     2u
#define KONT_ACPR_VERIFY_HASH_TAMPER       3u
#define KONT_ACPR_VERIFY_INVALID           4u

/* Policy reload decision status codes */
#define KONT_ACPR_RELOAD_APPLIED           0u
#define KONT_ACPR_RELOAD_STALE_EPOCH       1u
#define KONT_ACPR_RELOAD_INVALID_LIMITS    2u

/* Audit event kinds */
#define KONT_ACPR_EVENT_QUOTA_ADMIT        1u
#define KONT_ACPR_EVENT_QUOTA_REJECT       2u
#define KONT_ACPR_EVENT_POLICY_RELOAD      3u
#define KONT_ACPR_EVENT_SIGHUP_RELOAD      4u
#define KONT_ACPR_EVENT_DRAIN_SEAL         5u
#define KONT_ACPR_EVENT_OPERATOR_NOTE      6u

/* Domain separation tag for FIPS 180-4 SHA-256 audit hash chaining */
#define KONT_ACPR_DOMAIN_TAG               "KONT-EMMU-AUDIT-CHAIN-V1"
#define KONT_ACPR_DOMAIN_TAG_LEN           24u

typedef struct {
    uint32_t valid;
    uint32_t status_code;
    uint32_t http_status;
    uint32_t policy_bits;
    uint64_t next_expected_seq;
} kont_acpr_verify_decision_t;

typedef struct {
    uint32_t should_rotate;
    uint32_t invalid;
    uint32_t policy_bits;
    uint32_t reserved;
    uint64_t next_file_bytes;
    uint64_t next_rotations;
} kont_acpr_rotate_decision_t;

typedef struct {
    uint32_t applied;
    uint32_t status_code;
    uint32_t http_status;
    uint32_t policy_bits;
    uint64_t effective_epoch;
    uint64_t effective_max_sessions;
    uint64_t effective_max_bytes;
    uint64_t effective_max_tokens;
    uint64_t effective_max_audit_bytes;
} kont_acpr_reload_decision_t;

typedef struct {
    uint32_t pending_reload;
    uint32_t policy_bits;
    uint64_t next_seen_count;
    uint64_t delta_signals;
} kont_acpr_sighup_decision_t;

static inline void kont_acpr_sha256_update_le64(kont_sha256_ctx_t *ctx, uint64_t v) {
    kont_sha256_update_le32(ctx, (uint32_t)(v & 0xffffffffULL));
    kont_sha256_update_le32(ctx, (uint32_t)((v >> 32) & 0xffffffffULL));
}

/* Pure C11 FIPS 180-4 SHA-256 hash-chain link computation:
 *   H_i = SHA256(DOMAIN_TAG || prev_hash[32] || le64(seq) || le64(policy_epoch)
 *                || le32(tenant_domain) || le32(event_kind) || le32(http_status)
 *                || payload_digest[32])
 */
static inline int kont_acpr_compute_entry_hash(
    const uint8_t prev_hash[32],
    uint64_t seq,
    uint64_t policy_epoch,
    uint32_t tenant_domain,
    uint32_t event_kind,
    uint32_t http_status,
    const uint8_t payload_digest[32],
    uint8_t out_hash[32])
{
    if (!prev_hash || !payload_digest || !out_hash || seq == 0ULL) {
        return 0;
    }
    kont_sha256_ctx_t ctx;
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, (const uint8_t *)KONT_ACPR_DOMAIN_TAG, KONT_ACPR_DOMAIN_TAG_LEN);
    kont_sha256_update(&ctx, prev_hash, 32u);
    kont_acpr_sha256_update_le64(&ctx, seq);
    kont_acpr_sha256_update_le64(&ctx, policy_epoch);
    kont_sha256_update_le32(&ctx, tenant_domain);
    kont_sha256_update_le32(&ctx, event_kind);
    kont_sha256_update_le32(&ctx, http_status);
    kont_sha256_update(&ctx, payload_digest, 32u);
    kont_sha256_final(&ctx, out_hash);
    return 1;
}

/* Pure C11 fail-closed single-link chain verifier.
 * Any sequence gap, previous-hash mismatch, or 1-bit digest tamper fails closed
 * with HTTP 422 (`valid == 0`).
 */
static inline kont_acpr_verify_decision_t kont_acpr_verify_chain_link(
    uint64_t expected_seq,
    const uint8_t expected_prev_hash[32],
    uint64_t entry_seq,
    const uint8_t entry_prev_hash[32],
    uint64_t policy_epoch,
    uint32_t tenant_domain,
    uint32_t event_kind,
    uint32_t http_status,
    const uint8_t payload_digest[32],
    const uint8_t claimed_hash[32])
{
    kont_acpr_verify_decision_t d;
    d.valid = 0u;
    d.status_code = KONT_ACPR_VERIFY_INVALID;
    d.http_status = 422u;
    d.policy_bits = 0u;
    d.next_expected_seq = expected_seq;

    if (!expected_prev_hash || !entry_prev_hash || !payload_digest || !claimed_hash ||
        expected_seq == 0ULL || event_kind < KONT_ACPR_EVENT_QUOTA_ADMIT ||
        event_kind > KONT_ACPR_EVENT_OPERATOR_NOTE) {
        return d;
    }

    if (entry_seq != expected_seq) {
        d.status_code = KONT_ACPR_VERIFY_SEQ_GAP;
        return d;
    }

    if (!kont_consttime_eq32(entry_prev_hash, expected_prev_hash)) {
        d.status_code = KONT_ACPR_VERIFY_PREV_MISMATCH;
        return d;
    }

    uint8_t recomputed[32];
    if (!kont_acpr_compute_entry_hash(
            entry_prev_hash, entry_seq, policy_epoch, tenant_domain,
            event_kind, http_status, payload_digest, recomputed)) {
        d.status_code = KONT_ACPR_VERIFY_INVALID;
        return d;
    }

    if (!kont_consttime_eq32(recomputed, claimed_hash)) {
        d.status_code = KONT_ACPR_VERIFY_HASH_TAMPER;
        return d;
    }

    d.valid = 1u;
    d.status_code = KONT_ACPR_VERIFY_OK;
    d.http_status = 200u;
    d.policy_bits = 0u;
    d.next_expected_seq = (expected_seq == UINT64_MAX) ? UINT64_MAX : (expected_seq + 1ULL);
    return d;
}

/* Pure C11 overflow-safe atomic `.1` audit log rotation threshold planner.
 * Rotates when `cur_bytes > 0` and appending `entry_bytes` would exceed
 * `max_audit_bytes`, preserving exact chain continuity across the `.1` boundary.
 */
static inline kont_acpr_rotate_decision_t kont_acpr_plan_audit_rotation(
    uint64_t cur_bytes,
    uint64_t entry_bytes,
    uint64_t max_audit_bytes,
    uint64_t cur_rotations)
{
    kont_acpr_rotate_decision_t d;
    d.should_rotate = 0u;
    d.invalid = 0u;
    d.policy_bits = 0u;
    d.reserved = 0u;
    d.next_file_bytes = cur_bytes;
    d.next_rotations = cur_rotations;

    if (entry_bytes == 0ULL || max_audit_bytes < KONT_ACPR_MIN_AUDIT_BYTES) {
        d.invalid = 1u;
        return d;
    }

    if (cur_bytes > 0ULL &&
        (cur_bytes > max_audit_bytes || entry_bytes > (max_audit_bytes - cur_bytes))) {
        d.should_rotate = 1u;
        d.next_file_bytes = entry_bytes;
        d.next_rotations = (cur_rotations == UINT64_MAX) ? UINT64_MAX : (cur_rotations + 1ULL);
        return d;
    }

    d.should_rotate = 0u;
    d.next_file_bytes = (entry_bytes > (UINT64_MAX - cur_bytes))
                            ? UINT64_MAX
                            : (cur_bytes + entry_bytes);
    d.next_rotations = cur_rotations;
    return d;
}

/* Pure C11 fail-closed zero-downtime policy hot-reload validator.
 * Enforces:
 *   1. Non-zero bounded positive limits (else HTTP 400, active policy preserved).
 *   2. Strictly monotone `new_epoch > cur_epoch` (else HTTP 409, active policy preserved).
 *   3. `policy_bits == 0` unconditionally.
 */
static inline kont_acpr_reload_decision_t kont_acpr_validate_policy_reload(
    uint64_t cur_epoch,
    uint64_t new_epoch,
    uint64_t cur_max_sessions,
    uint64_t cur_max_bytes,
    uint64_t cur_max_tokens,
    uint64_t cur_max_audit_bytes,
    uint64_t new_max_sessions,
    uint64_t new_max_bytes,
    uint64_t new_max_tokens,
    uint64_t new_max_audit_bytes)
{
    kont_acpr_reload_decision_t d;
    d.applied = 0u;
    d.status_code = KONT_ACPR_RELOAD_INVALID_LIMITS;
    d.http_status = 400u;
    d.policy_bits = 0u;
    d.effective_epoch = cur_epoch;
    d.effective_max_sessions = cur_max_sessions;
    d.effective_max_bytes = cur_max_bytes;
    d.effective_max_tokens = cur_max_tokens;
    d.effective_max_audit_bytes = cur_max_audit_bytes;

    if (new_max_sessions == 0ULL || new_max_sessions > KONT_ACPR_MAX_SESSIONS_CAP ||
        new_max_bytes == 0ULL || new_max_bytes > KONT_ACPR_MAX_BYTES_CAP ||
        new_max_tokens == 0ULL || new_max_tokens > KONT_ACPR_MAX_TOKENS_CAP ||
        new_max_audit_bytes < KONT_ACPR_MIN_AUDIT_BYTES ||
        new_max_audit_bytes > KONT_ACPR_MAX_AUDIT_BYTES_CAP) {
        return d;
    }

    if (new_epoch <= cur_epoch) {
        d.status_code = KONT_ACPR_RELOAD_STALE_EPOCH;
        d.http_status = 409u;
        return d;
    }

    d.applied = 1u;
    d.status_code = KONT_ACPR_RELOAD_APPLIED;
    d.http_status = 200u;
    d.policy_bits = 0u;
    d.effective_epoch = new_epoch;
    d.effective_max_sessions = new_max_sessions;
    d.effective_max_bytes = new_max_bytes;
    d.effective_max_tokens = new_max_tokens;
    d.effective_max_audit_bytes = new_max_audit_bytes;
    return d;
}

/* Pure C11 monotone SIGHUP epoch counter classifier.
 * Never loses a SIGHUP increment and never regresses `seen_count`.
 */
static inline kont_acpr_sighup_decision_t kont_acpr_classify_sighup_latch(
    uint64_t prev_seen_count,
    uint64_t cur_sighup_count)
{
    kont_acpr_sighup_decision_t d;
    d.policy_bits = 0u;
    if (cur_sighup_count > prev_seen_count) {
        d.pending_reload = 1u;
        d.next_seen_count = cur_sighup_count;
        d.delta_signals = cur_sighup_count - prev_seen_count;
    } else {
        d.pending_reload = 0u;
        d.next_seen_count = prev_seen_count;
        d.delta_signals = 0ULL;
    }
    return d;
}

/* Plane-1 Substrate ABI (implemented in `csrc/core/substrate_audit_chain_policy_reload.c`) */
uint32_t kont_acpr_caps(void);
int      kont_acpr_install_sighup_handler(void);
int      kont_acpr_restore_sighup_handler(void);
uint64_t kont_acpr_poll_sighup_count(void);
void     kont_acpr_reset_sighup_count(void);
int      kont_acpr_raise_sighup_self(void);

int kont_acpr_sha256_bytes_ffi(
    const uint8_t *data, size_t len, uint8_t *out32, size_t out_len);

int kont_acpr_compute_entry_hash_ffi(
    const uint8_t *prev_hash32, size_t prev_len,
    uint64_t seq, uint64_t policy_epoch,
    uint32_t tenant_domain, uint32_t event_kind, uint32_t http_status,
    const uint8_t *payload_digest32, size_t digest_len,
    uint8_t *out32, size_t out_len);

int kont_acpr_verify_chain_link_ffi(
    uint64_t expected_seq,
    const uint8_t *expected_prev32, size_t expected_prev_len,
    uint64_t entry_seq,
    const uint8_t *entry_prev32, size_t entry_prev_len,
    uint64_t policy_epoch, uint32_t tenant_domain,
    uint32_t event_kind, uint32_t http_status,
    const uint8_t *payload_digest32, size_t digest_len,
    const uint8_t *claimed_hash32, size_t claimed_len,
    uint8_t *out_buf, size_t out_len);

int kont_acpr_plan_audit_rotation_ffi(
    uint64_t cur_bytes, uint64_t entry_bytes,
    uint64_t max_audit_bytes, uint64_t cur_rotations,
    uint8_t *out_buf, size_t out_len);

int kont_acpr_validate_policy_reload_ffi(
    uint64_t cur_epoch, uint64_t new_epoch,
    uint64_t cur_max_sessions, uint64_t cur_max_bytes,
    uint64_t cur_max_tokens, uint64_t cur_max_audit_bytes,
    uint64_t new_max_sessions, uint64_t new_max_bytes,
    uint64_t new_max_tokens, uint64_t new_max_audit_bytes,
    uint8_t *out_buf, size_t out_len);

int kont_acpr_classify_sighup_latch_ffi(
    uint64_t prev_seen_count, uint64_t cur_sighup_count,
    uint8_t *out_buf, size_t out_len);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_AUDIT_CHAIN_POLICY_RELOAD_H */
