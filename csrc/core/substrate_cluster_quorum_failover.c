/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Substrate Implementation for ADR-0143:
 * EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
 * Per-Node Circuit Breaker & Idempotent Two-Phase Handoff Orchestration.
 *
 * Uses internal pure-C11 FIPS 180-4 SHA-256 (csrc/core/kont_sha256.h),
 * ZERO OpenSSL/libcrypto linkage, policy_bits == 0.
 */

#include "kont_emmu_cluster_quorum_failover.h"
#include "kont_sha256.h"

#include <string.h>

static void kont_cqf_put_be64(uint8_t *dst, uint64_t v) {
    dst[0] = (uint8_t)((v >> 56) & 0xffu);
    dst[1] = (uint8_t)((v >> 48) & 0xffu);
    dst[2] = (uint8_t)((v >> 40) & 0xffu);
    dst[3] = (uint8_t)((v >> 32) & 0xffu);
    dst[4] = (uint8_t)((v >> 24) & 0xffu);
    dst[5] = (uint8_t)((v >> 16) & 0xffu);
    dst[6] = (uint8_t)((v >> 8) & 0xffu);
    dst[7] = (uint8_t)(v & 0xffu);
}

static void kont_cqf_put_be32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)((v >> 24) & 0xffu);
    dst[1] = (uint8_t)((v >> 16) & 0xffu);
    dst[2] = (uint8_t)((v >> 8) & 0xffu);
    dst[3] = (uint8_t)(v & 0xffu);
}

static void kont_cqf_bytes_to_hex(const uint8_t digest[32], char out_hex[KONT_CQF_SEAL_BUF_LEN]) {
    static const char hex_chars[] = "0123456789abcdef";
    for (size_t i = 0u; i < 32u; ++i) {
        out_hex[i * 2u]       = hex_chars[(digest[i] >> 4) & 0x0fu];
        out_hex[i * 2u + 1u]  = hex_chars[digest[i] & 0x0fu];
    }
    out_hex[KONT_CQF_HEX_LEN] = '\0';
}

uint32_t kont_cqf_capabilities_mask(void) {
    return KONT_CQF_CAPS_ALL;
}

int32_t kont_cqf_compute_tx_seal(
    uint64_t tenant_domain,
    uint64_t session_hash,
    uint64_t source_node_hash,
    uint64_t target_node_hash,
    uint64_t quorum_term,
    uint64_t tx_digest_hi,
    uint64_t tx_digest_lo,
    uint32_t action,
    char *out_hex,
    size_t out_hex_cap) {

    static const uint8_t domain[] = "kontinuum.emmu.cqf.tx.seal.v1";
    uint8_t payload[60];
    uint8_t digest[32];
    kont_sha256_ctx_t ctx;

    if (out_hex == NULL || out_hex_cap < KONT_CQF_SEAL_BUF_LEN) {
        return -1;
    }

    kont_cqf_put_be64(payload + 0,  tenant_domain);
    kont_cqf_put_be64(payload + 8,  session_hash);
    kont_cqf_put_be64(payload + 16, source_node_hash);
    kont_cqf_put_be64(payload + 24, target_node_hash);
    kont_cqf_put_be64(payload + 32, quorum_term);
    kont_cqf_put_be64(payload + 40, tx_digest_hi);
    kont_cqf_put_be64(payload + 48, tx_digest_lo);
    kont_cqf_put_be32(payload + 56, action);

    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, domain, sizeof(domain));
    kont_sha256_update(&ctx, payload, sizeof(payload));
    kont_sha256_final(&ctx, digest);

    kont_cqf_bytes_to_hex(digest, out_hex);
    return 0;
}

int32_t kont_cqf_verify_tx_seal(
    uint64_t tenant_domain,
    uint64_t session_hash,
    uint64_t source_node_hash,
    uint64_t target_node_hash,
    uint64_t quorum_term,
    uint64_t tx_digest_hi,
    uint64_t tx_digest_lo,
    uint32_t action,
    const char *candidate_hex) {

    char expected[KONT_CQF_SEAL_BUF_LEN];
    uint8_t diff = 0u;

    if (candidate_hex == NULL) {
        return 0;
    }
    if (strlen(candidate_hex) != KONT_CQF_HEX_LEN) {
        return 0;
    }
    if (kont_cqf_compute_tx_seal(
            tenant_domain, session_hash, source_node_hash, target_node_hash,
            quorum_term, tx_digest_hi, tx_digest_lo, action,
            expected, sizeof(expected)) != 0) {
        return 0;
    }
    for (size_t i = 0u; i < KONT_CQF_HEX_LEN; ++i) {
        diff |= (uint8_t)((uint8_t)expected[i] ^ (uint8_t)candidate_hex[i]);
    }
    return (diff == 0u) ? 1 : 0;
}

/* Pack quorum lease result into 56-bit positive fixnum-safe int64:
 *   bits  0.. 0: admitted (1 bit)
 *   bits  1..10: http_status (10 bits)
 *   bits 11..14: lease_status (4 bits)
 *   bits 15..20: reason_code (6 bits)
 *   bits 21..27: quorum_needed (7 bits)
 *   bits 28..35: policy_bits (8 bits, always 0)
 */
int64_t kont_cqf_quorum_lease_packed(
    uint64_t tenant_domain,
    uint32_t cluster_size,
    uint32_t votes_granted,
    uint32_t conflicting_votes,
    uint32_t conflicting_higher_term,
    uint64_t current_term,
    uint64_t proposed_term,
    uint64_t candidate_node_hash,
    uint64_t now_ms,
    uint64_t lease_ttl_ms) {

    kont_cqf_quorum_result_t r = kont_cqf_evaluate_quorum_lease(
        tenant_domain, cluster_size, votes_granted, conflicting_votes,
        conflicting_higher_term, current_term, proposed_term,
        candidate_node_hash, now_ms, lease_ttl_ms);

    uint64_t packed =
        ((uint64_t)(r.admitted & 1u)) |
        (((uint64_t)(r.http_status & 0x3ffu)) << 1) |
        (((uint64_t)(r.lease_status & 0x0fu)) << 11) |
        (((uint64_t)(r.reason_code & 0x3fu)) << 15) |
        (((uint64_t)(r.quorum_needed & 0x7fu)) << 21) |
        (((uint64_t)(r.policy_bits & 0xffu)) << 28);
    return (int64_t)packed;
}

/* Pack circuit breaker result into 56-bit positive fixnum-safe int64:
 *   bits  0.. 0: allow_traffic (1 bit)
 *   bits  1..10: http_status (10 bits)
 *   bits 11..13: next_state (3 bits)
 *   bits 14..19: reason_code (6 bits)
 *   bits 20..27: next_failures (8 bits, clamped to 255)
 *   bits 28..28: next_probe_inflight (1 bit)
 *   bits 29..36: policy_bits (8 bits, always 0)
 */
int64_t kont_cqf_circuit_breaker_packed(
    uint32_t cur_state,
    uint32_t consecutive_failures,
    uint32_t failure_threshold,
    uint64_t opened_at_ms,
    uint64_t cooldown_ms,
    uint64_t now_ms,
    uint32_t half_open_probe_inflight,
    uint32_t event) {

    kont_cqf_cb_result_t r = kont_cqf_step_circuit_breaker(
        cur_state, consecutive_failures, failure_threshold,
        opened_at_ms, cooldown_ms, now_ms, half_open_probe_inflight, event);

    uint32_t clamped_f = (r.next_failures > 255u) ? 255u : r.next_failures;
    uint64_t packed =
        ((uint64_t)(r.allow_traffic & 1u)) |
        (((uint64_t)(r.http_status & 0x3ffu)) << 1) |
        (((uint64_t)(r.next_state & 0x07u)) << 11) |
        (((uint64_t)(r.reason_code & 0x3fu)) << 14) |
        (((uint64_t)(clamped_f & 0xffu)) << 20) |
        (((uint64_t)(r.next_probe_inflight & 1u)) << 28) |
        (((uint64_t)(r.policy_bits & 0xffu)) << 29);
    return (int64_t)packed;
}

/* Pack 2PC transaction result into 56-bit positive fixnum-safe int64:
 *   bits  0.. 0: admitted (1 bit)
 *   bits  1..10: http_status (10 bits)
 *   bits 11..13: next_phase (3 bits)
 *   bits 14..14: idempotent_replay (1 bit)
 *   bits 15..20: reason_code (6 bits)
 *   bits 21..28: policy_bits (8 bits, always 0)
 */
int64_t kont_cqf_tx_phase_packed(
    uint64_t tenant_domain,
    uint32_t cur_phase,
    uint32_t action,
    uint32_t lease_valid,
    uint32_t seal_valid,
    uint64_t stored_digest_hi,
    uint64_t stored_digest_lo,
    uint64_t req_digest_hi,
    uint64_t req_digest_lo,
    uint64_t quorum_term,
    uint64_t req_term) {

    kont_cqf_tx_result_t r = kont_cqf_step_tx_phase(
        tenant_domain, cur_phase, action, lease_valid, seal_valid,
        stored_digest_hi, stored_digest_lo, req_digest_hi, req_digest_lo,
        quorum_term, req_term);

    uint64_t packed =
        ((uint64_t)(r.admitted & 1u)) |
        (((uint64_t)(r.http_status & 0x3ffu)) << 1) |
        (((uint64_t)(r.next_phase & 0x07u)) << 11) |
        (((uint64_t)(r.idempotent_replay & 1u)) << 14) |
        (((uint64_t)(r.reason_code & 0x3fu)) << 15) |
        (((uint64_t)(r.policy_bits & 0xffu)) << 21);
    return (int64_t)packed;
}
