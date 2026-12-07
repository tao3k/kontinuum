/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Substrate Implementation for ADR-0145:
 * EMMU Distributed json-proto Multi-Session Batch Quorum Evacuation,
 * Post-Partition Split-Brain Reconciliation & Live SSE Stream Transparent Re-Attach.
 *
 * Pure C11, zero OpenSSL linkage (reuses csrc/core/kont_sha256.h),
 * zero heap allocation, zero runtime environment-variable reads.
 */

#include "kont_emmu_federated_quorum_reconciler.h"
#include "kont_sha256.h"

#include <stddef.h>
#include <stdint.h>

static void
fqr_put_be32(uint8_t out[4], uint32_t v)
{
    out[0] = (uint8_t)((v >> 24) & 0xFFu);
    out[1] = (uint8_t)((v >> 16) & 0xFFu);
    out[2] = (uint8_t)((v >> 8) & 0xFFu);
    out[3] = (uint8_t)(v & 0xFFu);
}

static void
fqr_digest_to_hex(const uint8_t digest[32], char out_hex_65[65])
{
    static const char hex_digits[17] = "0123456789abcdef";
    size_t i;
    for (i = 0u; i < 32u; ++i) {
        out_hex_65[i * 2u] = hex_digits[(digest[i] >> 4) & 0x0Fu];
        out_hex_65[i * 2u + 1u] = hex_digits[digest[i] & 0x0Fu];
    }
    out_hex_65[64] = '\0';
}

uint32_t
kont_fqr_capabilities_mask(void)
{
    return KONT_FQR_CAPS_ALL;
}

int
kont_fqr_compute_reattach_seal(
    uint32_t tenant_domain,
    const char *session_id,
    size_t session_id_len,
    const char *target_node_id,
    size_t target_node_id_len,
    uint32_t quorum_term,
    uint32_t fencing_epoch,
    uint32_t last_acked_seq,
    char *out_hex_65)
{
    static const char domain_tag[] = "KONTINUUM:FQR:REATTACH:V1:";
    kont_sha256_ctx_t ctx;
    uint8_t be[4];
    uint8_t digest[32];

    if (out_hex_65 == NULL ||
        session_id == NULL || session_id_len == 0u ||
        target_node_id == NULL || target_node_id_len == 0u ||
        tenant_domain == 0u || quorum_term == 0u) {
        return 0;
    }

    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, (const uint8_t *)domain_tag, sizeof(domain_tag) - 1u);

    fqr_put_be32(be, tenant_domain);
    kont_sha256_update(&ctx, be, 4u);

    fqr_put_be32(be, (uint32_t)session_id_len);
    kont_sha256_update(&ctx, be, 4u);
    kont_sha256_update(&ctx, (const uint8_t *)session_id, session_id_len);

    fqr_put_be32(be, (uint32_t)target_node_id_len);
    kont_sha256_update(&ctx, be, 4u);
    kont_sha256_update(&ctx, (const uint8_t *)target_node_id, target_node_id_len);

    fqr_put_be32(be, quorum_term);
    kont_sha256_update(&ctx, be, 4u);

    fqr_put_be32(be, fencing_epoch);
    kont_sha256_update(&ctx, be, 4u);

    fqr_put_be32(be, last_acked_seq);
    kont_sha256_update(&ctx, be, 4u);

    kont_sha256_final(&ctx, digest);
    fqr_digest_to_hex(digest, out_hex_65);
    return 1;
}

int
kont_fqr_verify_reattach_seal(
    uint32_t tenant_domain,
    const char *session_id,
    size_t session_id_len,
    const char *target_node_id,
    size_t target_node_id_len,
    uint32_t quorum_term,
    uint32_t fencing_epoch,
    uint32_t last_acked_seq,
    const char *presented_hex,
    size_t presented_hex_len)
{
    char expected_hex[65];
    uint8_t diff = 0u;
    size_t i;

    if (presented_hex == NULL || presented_hex_len != 64u) {
        return 0;
    }
    if (!kont_fqr_compute_reattach_seal(
            tenant_domain,
            session_id, session_id_len,
            target_node_id, target_node_id_len,
            quorum_term, fencing_epoch, last_acked_seq,
            expected_hex)) {
        return 0;
    }
    for (i = 0u; i < 64u; ++i) {
        diff |= (uint8_t)((uint8_t)expected_hex[i] ^ (uint8_t)presented_hex[i]);
    }
    return (diff == 0u) ? 1 : 0;
}

/*
 * Packed 52-bit Gambit fixnum-safe FFI encodings:
 *
 * 1) kont_fqr_plan_batch_evac_packed:
 *    bits [0..0]   : admitted (1b)
 *    bits [1..10]  : http_status (10b)
 *    bits [11..13] : evac_status (3b)
 *    bits [14..21] : assigned_sessions (8b, 0..64)
 *    bits [22..29] : deferred_sessions (8b, 0..64)
 *    bits [30..37] : per_peer_ceiling (8b, 0..64)
 */
uint64_t
kont_fqr_plan_batch_evac_packed(
    uint32_t tenant_domain,
    uint32_t requested_sessions,
    uint32_t total_peers,
    uint32_t healthy_peers,
    uint32_t draining_peers,
    uint32_t open_circuit_peers,
    uint32_t max_sessions_per_peer,
    uint32_t source_draining)
{
    kont_fqr_batch_evac_request_t req;
    kont_fqr_batch_evac_verdict_t v;

    req.tenant_domain = tenant_domain;
    req.requested_sessions = requested_sessions;
    req.total_peers = total_peers;
    req.healthy_peers = healthy_peers;
    req.draining_peers = draining_peers;
    req.open_circuit_peers = open_circuit_peers;
    req.max_sessions_per_peer = max_sessions_per_peer;
    req.source_draining = source_draining;

    v = kont_fqr_plan_batch_evacuation(&req);
    return ((uint64_t)(v.admitted & 1u)) |
           (((uint64_t)(v.http_status & 0x3FFu)) << 1) |
           (((uint64_t)(v.evac_status & 0x7u)) << 11) |
           (((uint64_t)(v.assigned_sessions & 0xFFu)) << 14) |
           (((uint64_t)(v.deferred_sessions & 0xFFu)) << 22) |
           (((uint64_t)(v.per_peer_ceiling & 0xFFu)) << 30);
}

/*
 * 2) kont_fqr_reconcile_split_brain_packed:
 *    bits [0..0]   : admitted (1b)
 *    bits [1..10]  : http_status (10b)
 *    bits [11..13] : outcome (3b)
 *    bits [14..14] : quarantine_required (1b)
 *    bits [15..30] : winner_term (low 16b)
 *    bits [31..46] : winner_epoch (low 16b)
 */
uint64_t
kont_fqr_reconcile_split_brain_packed(
    uint32_t tenant_domain,
    uint32_t term_a,
    uint32_t epoch_a,
    uint32_t tx_phase_a,
    uint32_t term_b,
    uint32_t epoch_b,
    uint32_t tx_phase_b,
    uint32_t digests_equal)
{
    kont_fqr_split_brain_request_t req;
    kont_fqr_split_brain_verdict_t v;

    req.tenant_domain = tenant_domain;
    req.term_a = term_a;
    req.epoch_a = epoch_a;
    req.tx_phase_a = tx_phase_a;
    req.term_b = term_b;
    req.epoch_b = epoch_b;
    req.tx_phase_b = tx_phase_b;
    req.digests_equal = digests_equal;

    v = kont_fqr_reconcile_split_brain(&req);
    return ((uint64_t)(v.admitted & 1u)) |
           (((uint64_t)(v.http_status & 0x3FFu)) << 1) |
           (((uint64_t)(v.outcome & 0x7u)) << 11) |
           (((uint64_t)(v.quarantine_required & 1u)) << 14) |
           (((uint64_t)(v.winner_term & 0xFFFFu)) << 15) |
           (((uint64_t)(v.winner_epoch & 0xFFFFu)) << 31);
}

/*
 * 3) kont_fqr_validate_stream_reattach_packed:
 *    bits [0..0]   : admitted (1b)
 *    bits [1..10]  : http_status (10b)
 *    bits [11..13] : reattach_status (3b)
 *    bits [14..33] : next_chunk_seq (20b, up to 1,048,575)
 *    bits [34..53] : replay_count (20b, up to 1,048,575)
 */
uint64_t
kont_fqr_validate_stream_reattach_packed(
    uint32_t tenant_domain,
    uint32_t expected_tenant_domain,
    uint32_t seal_verified,
    uint32_t quarantined,
    uint32_t token_term,
    uint32_t current_term,
    uint32_t token_epoch,
    uint32_t current_epoch,
    uint32_t client_last_acked_seq,
    uint32_t server_min_retained_seq,
    uint32_t server_head_seq)
{
    kont_fqr_stream_reattach_request_t req;
    kont_fqr_stream_reattach_verdict_t v;

    req.tenant_domain = tenant_domain;
    req.expected_tenant_domain = expected_tenant_domain;
    req.seal_verified = seal_verified;
    req.quarantined = quarantined;
    req.token_term = token_term;
    req.current_term = current_term;
    req.token_epoch = token_epoch;
    req.current_epoch = current_epoch;
    req.client_last_acked_seq = client_last_acked_seq;
    req.server_min_retained_seq = server_min_retained_seq;
    req.server_head_seq = server_head_seq;

    v = kont_fqr_validate_stream_reattach(&req);
    return ((uint64_t)(v.admitted & 1u)) |
           (((uint64_t)(v.http_status & 0x3FFu)) << 1) |
           (((uint64_t)(v.reattach_status & 0x7u)) << 11) |
           (((uint64_t)(v.next_chunk_seq & 0xFFFFFu)) << 14) |
           (((uint64_t)(v.replay_count & 0xFFFFFu)) << 34);
}
