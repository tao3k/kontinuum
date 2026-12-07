/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Plane-1 Substrate Implementation for ADR-0141:
 * EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
 * Epoch Fencing, Bounded Hop-Loop Prevention & Deterministic Failover Target
 * Selection (`Runtime.emmu +distributed-handoff-mesh`).
 *
 * Pure C11, zero OpenSSL/libcrypto (reuses csrc/core/kont_sha256.h),
 * zero environment-variable reads, zero heap allocations, policy_bits == 0.
 */

#include "kont_emmu_distributed_handoff_mesh.h"
#include "kont_sha256.h"

#include <string.h>

static void kont_dhm_put_be32(uint8_t dst[4], uint32_t v) {
    dst[0] = (uint8_t)((v >> 24) & 0xFFu);
    dst[1] = (uint8_t)((v >> 16) & 0xFFu);
    dst[2] = (uint8_t)((v >> 8) & 0xFFu);
    dst[3] = (uint8_t)(v & 0xFFu);
}

static void kont_dhm_bytes_to_hex(const uint8_t digest[32], char out_hex[65]) {
    static const char hex_chars[] = "0123456789abcdef";
    for (size_t i = 0u; i < 32u; ++i) {
        out_hex[i * 2u] = hex_chars[(digest[i] >> 4) & 0x0Fu];
        out_hex[i * 2u + 1u] = hex_chars[digest[i] & 0x0Fu];
    }
    out_hex[64] = '\0';
}

uint32_t kont_dhm_hardware_caps(void) {
    return KONT_DHM_CAPS_ALL;
}

uint32_t kont_dhm_ffi_node_hash(const char *node_id) {
    if (!node_id || node_id[0] == '\0') return 0u;
    static const uint8_t domain[] = "kontinuum-emmu-dhm-node-id-v1:";
    kont_sha256_ctx_t ctx;
    uint8_t digest[32];
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, domain, sizeof(domain) - 1u);
    kont_sha256_update(&ctx, (const uint8_t *)node_id, strlen(node_id));
    kont_sha256_final(&ctx, digest);
    uint32_t h = ((uint32_t)digest[0] << 24) |
                 ((uint32_t)digest[1] << 16) |
                 ((uint32_t)digest[2] << 8) |
                 (uint32_t)digest[3];
    /* Guarantee non-zero u32 for any non-empty node identifier. */
    return (h == 0u) ? 1u : h;
}

int32_t kont_dhm_compute_envelope_seal(
    uint32_t tenant_domain,
    uint32_t source_node_hash,
    uint32_t target_node_hash,
    uint32_t source_epoch,
    uint32_t target_epoch,
    uint32_t hop_count,
    uint32_t checkpoint_count,
    const char *session_id,
    const char *ticket_digest_hex,
    char *out_hex_buf,
    size_t out_hex_buf_len) {
    if (!out_hex_buf || out_hex_buf_len < KONT_DHM_SEAL_BUF_LEN) return 0;
    out_hex_buf[0] = '\0';
    if (tenant_domain == 0u || source_node_hash == 0u || target_node_hash == 0u) return 0;
    if (!session_id || session_id[0] == '\0') return 0;
    if (!ticket_digest_hex || ticket_digest_hex[0] == '\0') return 0;

    static const uint8_t domain[] = "kontinuum-emmu-dhm-envelope-v1:";
    static const uint8_t sep[1] = { '|' };
    uint8_t be[4];
    kont_sha256_ctx_t ctx;
    uint8_t digest[32];

    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, domain, sizeof(domain) - 1u);

    kont_dhm_put_be32(be, tenant_domain);    kont_sha256_update(&ctx, be, 4u);
    kont_dhm_put_be32(be, source_node_hash); kont_sha256_update(&ctx, be, 4u);
    kont_dhm_put_be32(be, target_node_hash); kont_sha256_update(&ctx, be, 4u);
    kont_dhm_put_be32(be, source_epoch);     kont_sha256_update(&ctx, be, 4u);
    kont_dhm_put_be32(be, target_epoch);     kont_sha256_update(&ctx, be, 4u);
    kont_dhm_put_be32(be, hop_count);        kont_sha256_update(&ctx, be, 4u);
    kont_dhm_put_be32(be, checkpoint_count); kont_sha256_update(&ctx, be, 4u);

    size_t sid_len = strlen(session_id);
    kont_dhm_put_be32(be, (uint32_t)sid_len);
    kont_sha256_update(&ctx, be, 4u);
    kont_sha256_update(&ctx, (const uint8_t *)session_id, sid_len);
    kont_sha256_update(&ctx, sep, 1u);

    size_t tkt_len = strlen(ticket_digest_hex);
    kont_dhm_put_be32(be, (uint32_t)tkt_len);
    kont_sha256_update(&ctx, be, 4u);
    kont_sha256_update(&ctx, (const uint8_t *)ticket_digest_hex, tkt_len);

    kont_sha256_final(&ctx, digest);
    kont_dhm_bytes_to_hex(digest, out_hex_buf);
    return 1;
}

int32_t kont_dhm_verify_envelope_seal(
    uint32_t tenant_domain,
    uint32_t source_node_hash,
    uint32_t target_node_hash,
    uint32_t source_epoch,
    uint32_t target_epoch,
    uint32_t hop_count,
    uint32_t checkpoint_count,
    const char *session_id,
    const char *ticket_digest_hex,
    const char *expected_hex) {
    if (!expected_hex || strlen(expected_hex) != KONT_DHM_SEAL_HEX_LEN) return 0;
    char actual[KONT_DHM_SEAL_BUF_LEN];
    if (!kont_dhm_compute_envelope_seal(
            tenant_domain, source_node_hash, target_node_hash,
            source_epoch, target_epoch, hop_count, checkpoint_count,
            session_id, ticket_digest_hex, actual, sizeof(actual))) {
        return 0;
    }
    /* Constant-time bytewise comparison across all 64 hex bytes. */
    uint8_t diff = 0u;
    for (size_t i = 0u; i < KONT_DHM_SEAL_HEX_LEN; ++i) {
        diff |= (uint8_t)((uint8_t)actual[i] ^ (uint8_t)expected_hex[i]);
    }
    return (diff == 0u) ? 1 : 0;
}

/* Packed export layout (fits comfortably in u64 & Gerbil exact integer):
 *   bits [0..0]   : admitted (1b)
 *   bits [1..10]  : http_status (10b)
 *   bits [11..14] : reason_code (4b)
 *   bits [15..15] : export_during_drain (1b)
 *   bits [16..23] : next_hop_count (8b)
 *   bits [24..55] : target_epoch (32b)
 */
uint64_t kont_dhm_ffi_plan_export_packed(
    uint32_t tenant_domain,
    uint32_t source_node_hash,
    uint32_t target_node_hash,
    uint32_t source_epoch,
    uint32_t hop_count,
    uint32_t max_handoff_hops,
    uint32_t session_owned,
    uint32_t source_draining,
    uint32_t checkpoint_count) {
    kont_dhm_export_input_t in;
    kont_dhm_export_decision_t out;
    in.tenant_domain = tenant_domain;
    in.source_node_hash = source_node_hash;
    in.target_node_hash = target_node_hash;
    in.source_epoch = source_epoch;
    in.hop_count = hop_count;
    in.max_handoff_hops = max_handoff_hops;
    in.session_owned = session_owned;
    in.source_draining = source_draining;
    in.checkpoint_count = checkpoint_count;
    kont_dhm_plan_handoff_export(&in, &out);

    return ((uint64_t)(out.admitted & 0x1u)) |
           (((uint64_t)(out.http_status & 0x3FFu)) << 1) |
           (((uint64_t)(out.reason_code & 0xFu)) << 11) |
           (((uint64_t)(out.export_during_drain & 0x1u)) << 15) |
           (((uint64_t)(out.next_hop_count & 0xFFu)) << 16) |
           (((uint64_t)out.target_epoch) << 24);
}

/* Packed accept layout:
 *   bits [0..0]   : admitted (1b)
 *   bits [1..10]  : http_status (10b)
 *   bits [11..14] : reason_code (4b)
 *   bits [15..15] : ownership_transferred (1b)
 *   bits [24..55] : new_local_epoch (32b)
 */
uint64_t kont_dhm_ffi_validate_accept_packed(
    uint32_t tenant_domain,
    uint32_t source_node_hash,
    uint32_t target_node_hash,
    uint32_t source_epoch,
    uint32_t incoming_epoch,
    uint32_t local_epoch,
    uint32_t hop_count,
    uint32_t max_handoff_hops,
    uint32_t envelope_seal_valid,
    uint32_t ticket_seal_valid,
    uint32_t target_ready,
    uint32_t target_draining,
    uint32_t tenant_quota_ok) {
    kont_dhm_accept_input_t in;
    kont_dhm_accept_decision_t out;
    in.tenant_domain = tenant_domain;
    in.source_node_hash = source_node_hash;
    in.target_node_hash = target_node_hash;
    in.source_epoch = source_epoch;
    in.incoming_epoch = incoming_epoch;
    in.local_epoch = local_epoch;
    in.hop_count = hop_count;
    in.max_handoff_hops = max_handoff_hops;
    in.envelope_seal_valid = envelope_seal_valid;
    in.ticket_seal_valid = ticket_seal_valid;
    in.target_ready = target_ready;
    in.target_draining = target_draining;
    in.tenant_quota_ok = tenant_quota_ok;
    kont_dhm_validate_handoff_accept(&in, &out);

    return ((uint64_t)(out.admitted & 0x1u)) |
           (((uint64_t)(out.http_status & 0x3FFu)) << 1) |
           (((uint64_t)(out.reason_code & 0xFu)) << 11) |
           (((uint64_t)(out.ownership_transferred & 0x1u)) << 15) |
           (((uint64_t)out.new_local_epoch) << 24);
}

uint32_t kont_dhm_ffi_peer_score_milli(
    uint32_t headroom_milli,
    uint32_t load_milli) {
    return kont_dhm_peer_score_milli(headroom_milli, load_milli);
}
