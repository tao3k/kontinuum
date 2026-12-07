/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Substrate Implementation for ADR-0136:
 *   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
 *   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload.
 *
 * Async-Signal-Safety Contract:
 *   The POSIX `sigaction(SIGHUP)` handler touches ONLY a single `volatile
 *   sig_atomic_t` counter. ZERO heap allocations, ZERO mutexes, ZERO I/O,
 *   ZERO OpenSSL, ZERO environment-variable reads inside C.
 */

#define _POSIX_C_SOURCE 200809L

#include "kont_emmu_audit_chain_policy_reload.h"

#include <signal.h>

static volatile sig_atomic_t g_acpr_sighup_count = 0;
static int g_acpr_sighup_installed = 0;
static struct sigaction g_acpr_prev_sighup;

static void kont_acpr_sighup_handler(int signo) {
    if (signo == SIGHUP) {
        if (g_acpr_sighup_count < (sig_atomic_t)0x7fffffff) {
            g_acpr_sighup_count = g_acpr_sighup_count + 1;
        }
    }
}

static inline void kont_acpr_put_u32_le(uint8_t *dst, size_t off, uint32_t v) {
    dst[off + 0u] = (uint8_t)(v & 0xffu);
    dst[off + 1u] = (uint8_t)((v >> 8) & 0xffu);
    dst[off + 2u] = (uint8_t)((v >> 16) & 0xffu);
    dst[off + 3u] = (uint8_t)((v >> 24) & 0xffu);
}

static inline void kont_acpr_put_u64_le(uint8_t *dst, size_t off, uint64_t v) {
    kont_acpr_put_u32_le(dst, off, (uint32_t)(v & 0xffffffffULL));
    kont_acpr_put_u32_le(dst, off + 4u, (uint32_t)((v >> 32) & 0xffffffffULL));
}

uint32_t kont_acpr_caps(void) {
    return KONT_ACPR_CAPS_ALL;
}

int kont_acpr_install_sighup_handler(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = kont_acpr_sighup_handler;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = 0;

    if (!g_acpr_sighup_installed) {
        if (sigaction(SIGHUP, &sa, &g_acpr_prev_sighup) != 0) {
            return 0;
        }
        g_acpr_sighup_installed = 1;
    } else {
        if (sigaction(SIGHUP, &sa, NULL) != 0) {
            return 0;
        }
    }
    return 1;
}

int kont_acpr_restore_sighup_handler(void) {
    if (!g_acpr_sighup_installed) {
        return 1;
    }
    int rc = sigaction(SIGHUP, &g_acpr_prev_sighup, NULL);
    g_acpr_sighup_installed = 0;
    return (rc == 0) ? 1 : 0;
}

uint64_t kont_acpr_poll_sighup_count(void) {
    sig_atomic_t c = g_acpr_sighup_count;
    return (c > 0) ? (uint64_t)c : 0ULL;
}

void kont_acpr_reset_sighup_count(void) {
    g_acpr_sighup_count = 0;
}

int kont_acpr_raise_sighup_self(void) {
    if (!g_acpr_sighup_installed) {
        if (!kont_acpr_install_sighup_handler()) {
            return 0;
        }
    }
    return (raise(SIGHUP) == 0) ? 1 : 0;
}

int kont_acpr_sha256_bytes_ffi(
    const uint8_t *data, size_t len, uint8_t *out32, size_t out_len)
{
    if (!out32 || out_len < 32u) {
        return 0;
    }
    static const uint8_t empty_byte = 0u;
    const uint8_t *src = (data && len > 0u) ? data : &empty_byte;
    kont_sha256_bytes(src, len, out32);
    return 1;
}

int kont_acpr_compute_entry_hash_ffi(
    const uint8_t *prev_hash32, size_t prev_len,
    uint64_t seq, uint64_t policy_epoch,
    uint32_t tenant_domain, uint32_t event_kind, uint32_t http_status,
    const uint8_t *payload_digest32, size_t digest_len,
    uint8_t *out32, size_t out_len)
{
    if (!prev_hash32 || prev_len < 32u ||
        !payload_digest32 || digest_len < 32u ||
        !out32 || out_len < 32u) {
        return 0;
    }
    return kont_acpr_compute_entry_hash(
        prev_hash32, seq, policy_epoch, tenant_domain,
        event_kind, http_status, payload_digest32, out32);
}

/* Packed 24-byte output:
 *   [0..3]   valid (u32)
 *   [4..7]   status_code (u32)
 *   [8..11]  http_status (u32)
 *   [12..15] policy_bits (u32)
 *   [16..23] next_expected_seq (u64)
 */
int kont_acpr_verify_chain_link_ffi(
    uint64_t expected_seq,
    const uint8_t *expected_prev32, size_t expected_prev_len,
    uint64_t entry_seq,
    const uint8_t *entry_prev32, size_t entry_prev_len,
    uint64_t policy_epoch, uint32_t tenant_domain,
    uint32_t event_kind, uint32_t http_status,
    const uint8_t *payload_digest32, size_t digest_len,
    const uint8_t *claimed_hash32, size_t claimed_len,
    uint8_t *out_buf, size_t out_len)
{
    if (!out_buf || out_len < 24u) {
        return 0;
    }
    const uint8_t *ep = (expected_prev32 && expected_prev_len >= 32u) ? expected_prev32 : NULL;
    const uint8_t *ap = (entry_prev32 && entry_prev_len >= 32u) ? entry_prev32 : NULL;
    const uint8_t *pd = (payload_digest32 && digest_len >= 32u) ? payload_digest32 : NULL;
    const uint8_t *ch = (claimed_hash32 && claimed_len >= 32u) ? claimed_hash32 : NULL;

    kont_acpr_verify_decision_t d = kont_acpr_verify_chain_link(
        expected_seq, ep, entry_seq, ap, policy_epoch, tenant_domain,
        event_kind, http_status, pd, ch);
    kont_acpr_put_u32_le(out_buf, 0u, d.valid);
    kont_acpr_put_u32_le(out_buf, 4u, d.status_code);
    kont_acpr_put_u32_le(out_buf, 8u, d.http_status);
    kont_acpr_put_u32_le(out_buf, 12u, d.policy_bits);
    kont_acpr_put_u64_le(out_buf, 16u, d.next_expected_seq);
    return 1;
}

/* Packed 32-byte output:
 *   [0..3]   should_rotate (u32)
 *   [4..7]   invalid (u32)
 *   [8..11]  policy_bits (u32)
 *   [12..15] reserved (u32)
 *   [16..23] next_file_bytes (u64)
 *   [24..31] next_rotations (u64)
 */
int kont_acpr_plan_audit_rotation_ffi(
    uint64_t cur_bytes, uint64_t entry_bytes,
    uint64_t max_audit_bytes, uint64_t cur_rotations,
    uint8_t *out_buf, size_t out_len)
{
    if (!out_buf || out_len < 32u) {
        return 0;
    }
    kont_acpr_rotate_decision_t d = kont_acpr_plan_audit_rotation(
        cur_bytes, entry_bytes, max_audit_bytes, cur_rotations);
    kont_acpr_put_u32_le(out_buf, 0u, d.should_rotate);
    kont_acpr_put_u32_le(out_buf, 4u, d.invalid);
    kont_acpr_put_u32_le(out_buf, 8u, d.policy_bits);
    kont_acpr_put_u32_le(out_buf, 12u, d.reserved);
    kont_acpr_put_u64_le(out_buf, 16u, d.next_file_bytes);
    kont_acpr_put_u64_le(out_buf, 24u, d.next_rotations);
    return 1;
}

/* Packed 56-byte output:
 *   [0..3]   applied (u32)
 *   [4..7]   status_code (u32)
 *   [8..11]  http_status (u32)
 *   [12..15] policy_bits (u32)
 *   [16..23] effective_epoch (u64)
 *   [24..31] effective_max_sessions (u64)
 *   [32..39] effective_max_bytes (u64)
 *   [40..47] effective_max_tokens (u64)
 *   [48..55] effective_max_audit_bytes (u64)
 */
int kont_acpr_validate_policy_reload_ffi(
    uint64_t cur_epoch, uint64_t new_epoch,
    uint64_t cur_max_sessions, uint64_t cur_max_bytes,
    uint64_t cur_max_tokens, uint64_t cur_max_audit_bytes,
    uint64_t new_max_sessions, uint64_t new_max_bytes,
    uint64_t new_max_tokens, uint64_t new_max_audit_bytes,
    uint8_t *out_buf, size_t out_len)
{
    if (!out_buf || out_len < 56u) {
        return 0;
    }
    kont_acpr_reload_decision_t d = kont_acpr_validate_policy_reload(
        cur_epoch, new_epoch,
        cur_max_sessions, cur_max_bytes, cur_max_tokens, cur_max_audit_bytes,
        new_max_sessions, new_max_bytes, new_max_tokens, new_max_audit_bytes);
    kont_acpr_put_u32_le(out_buf, 0u, d.applied);
    kont_acpr_put_u32_le(out_buf, 4u, d.status_code);
    kont_acpr_put_u32_le(out_buf, 8u, d.http_status);
    kont_acpr_put_u32_le(out_buf, 12u, d.policy_bits);
    kont_acpr_put_u64_le(out_buf, 16u, d.effective_epoch);
    kont_acpr_put_u64_le(out_buf, 24u, d.effective_max_sessions);
    kont_acpr_put_u64_le(out_buf, 32u, d.effective_max_bytes);
    kont_acpr_put_u64_le(out_buf, 40u, d.effective_max_tokens);
    kont_acpr_put_u64_le(out_buf, 48u, d.effective_max_audit_bytes);
    return 1;
}

/* Packed 24-byte output:
 *   [0..3]   pending_reload (u32)
 *   [4..7]   policy_bits (u32)
 *   [8..15]  next_seen_count (u64)
 *   [16..23] delta_signals (u64)
 */
int kont_acpr_classify_sighup_latch_ffi(
    uint64_t prev_seen_count, uint64_t cur_sighup_count,
    uint8_t *out_buf, size_t out_len)
{
    if (!out_buf || out_len < 24u) {
        return 0;
    }
    kont_acpr_sighup_decision_t d = kont_acpr_classify_sighup_latch(
        prev_seen_count, cur_sighup_count);
    kont_acpr_put_u32_le(out_buf, 0u, d.pending_reload);
    kont_acpr_put_u32_le(out_buf, 4u, d.policy_bits);
    kont_acpr_put_u64_le(out_buf, 8u, d.next_seen_count);
    kont_acpr_put_u64_le(out_buf, 16u, d.delta_signals);
    return 1;
}
