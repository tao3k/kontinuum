/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Substrate Implementation for ADR-0148:
 *   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
 *   Evacuation (`Runtime.emmu +manifest-converged-topology`).
 *
 * Zero OpenSSL/libcrypto linkage (reuses internal `csrc/core/kont_sha256.h`).
 * Zero environment-variable reads, zero policy bits (`policy_bits == 0`).
 */

#include "../include/kont_emmu_topology_governor.h"
#include "kont_sha256.h"

#include <string.h>

static void kont_etg_put_be32(uint8_t out[4], uint32_t v)
{
    out[0] = (uint8_t)((v >> 24) & 0xFFu);
    out[1] = (uint8_t)((v >> 16) & 0xFFu);
    out[2] = (uint8_t)((v >> 8) & 0xFFu);
    out[3] = (uint8_t)(v & 0xFFu);
}

static void kont_etg_bytes_to_hex(const uint8_t digest[32], char out_hex[65])
{
    static const char hex_digits[17] = "0123456789abcdef";
    size_t i;
    for (i = 0u; i < 32u; ++i) {
        out_hex[i * 2u]      = hex_digits[(digest[i] >> 4) & 0x0Fu];
        out_hex[i * 2u + 1u] = hex_digits[digest[i] & 0x0Fu];
    }
    out_hex[64] = '\0';
}

static uint8_t kont_etg_lower_ascii(uint8_t c)
{
    if (c >= (uint8_t)'A' && c <= (uint8_t)'F') {
        return (uint8_t)(c + ((uint8_t)'a' - (uint8_t)'A'));
    }
    return c;
}

int kont_etg_compute_topology_seal(
    uint32_t tenant_domain,
    uint32_t topology_epoch,
    uint32_t max_peer_load_bps,
    uint32_t min_peer_load_bps,
    uint32_t eligible_sessions,
    const char *cluster_id,
    char *out_hex,
    size_t out_hex_cap)
{
    static const char domain_sep[26] = "KONT-ETG-TOPOLOGY-SEAL-V1";
    kont_sha256_ctx_t ctx;
    uint8_t u32buf[4];
    uint8_t digest[32];
    const char *cid = (cluster_id != NULL) ? cluster_id : "";
    size_t cid_len = strlen(cid);

    if (out_hex == NULL || out_hex_cap < 65u) {
        return -1;
    }

    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, (const uint8_t *)domain_sep, 25u);
    kont_etg_put_be32(u32buf, tenant_domain);
    kont_sha256_update(&ctx, u32buf, 4u);
    kont_etg_put_be32(u32buf, topology_epoch);
    kont_sha256_update(&ctx, u32buf, 4u);
    kont_etg_put_be32(u32buf, max_peer_load_bps);
    kont_sha256_update(&ctx, u32buf, 4u);
    kont_etg_put_be32(u32buf, min_peer_load_bps);
    kont_sha256_update(&ctx, u32buf, 4u);
    kont_etg_put_be32(u32buf, eligible_sessions);
    kont_sha256_update(&ctx, u32buf, 4u);
    kont_etg_put_be32(u32buf, (uint32_t)cid_len);
    kont_sha256_update(&ctx, u32buf, 4u);
    if (cid_len > 0u) {
        kont_sha256_update(&ctx, (const uint8_t *)cid, cid_len);
    }
    kont_sha256_final(&ctx, digest);
    kont_etg_bytes_to_hex(digest, out_hex);
    return 0;
}

int kont_etg_verify_topology_seal(
    uint32_t tenant_domain,
    uint32_t topology_epoch,
    uint32_t max_peer_load_bps,
    uint32_t min_peer_load_bps,
    uint32_t eligible_sessions,
    const char *cluster_id,
    const char *claimed_hex)
{
    char expected[65];
    size_t i;
    uint8_t diff = 0u;

    if (claimed_hex == NULL) {
        return 0;
    }
    if (strlen(claimed_hex) != 64u) {
        return 0;
    }
    if (kont_etg_compute_topology_seal(
            tenant_domain,
            topology_epoch,
            max_peer_load_bps,
            min_peer_load_bps,
            eligible_sessions,
            cluster_id,
            expected,
            sizeof(expected)) != 0) {
        return 0;
    }

    for (i = 0u; i < 64u; ++i) {
        uint8_t a = (uint8_t)expected[i];
        uint8_t b = kont_etg_lower_ascii((uint8_t)claimed_hex[i]);
        diff |= (uint8_t)(a ^ b);
    }
    return (diff == 0u) ? 1 : 0;
}

/*
 * Packed 52-bit layout for prefix-affinity score:
 *   bits  0.. 0 ( 1b): admitted
 *   bits  1..10 (10b): http_status
 *   bits 11..12 ( 2b): decision (0..2)
 *   bits 13..26 (14b): score_bps (0..10000)
 *   bits 27..40 (14b): prefix_bps (0..10000)
 *   bits 41..44 ( 4b): reason_code (0..15)
 * Total = 45 bits (strictly fixnum-safe on 64-bit Gambit).
 */
int64_t kont_etg_score_prefix_affinity_packed(
    uint32_t tenant_domain,
    uint32_t shared_prefix_blocks,
    uint32_t total_prefix_blocks,
    uint32_t free_kv_blocks,
    uint32_t min_required_kv_blocks,
    uint32_t active_sessions,
    uint32_t max_sessions,
    uint32_t peer_healthy,
    uint32_t peer_draining,
    uint32_t circuit_open,
    uint32_t affinity_weight_bps,
    uint32_t headroom_weight_bps)
{
    kont_etg_affinity_req_t req;
    kont_etg_affinity_res_t r;
    uint64_t packed;

    req.tenant_domain          = tenant_domain;
    req.shared_prefix_blocks   = shared_prefix_blocks;
    req.total_prefix_blocks    = total_prefix_blocks;
    req.free_kv_blocks         = free_kv_blocks;
    req.min_required_kv_blocks = min_required_kv_blocks;
    req.active_sessions        = active_sessions;
    req.max_sessions           = max_sessions;
    req.peer_healthy           = peer_healthy;
    req.peer_draining          = peer_draining;
    req.circuit_open           = circuit_open;
    req.affinity_weight_bps    = affinity_weight_bps;
    req.headroom_weight_bps    = headroom_weight_bps;

    r = kont_etg_score_prefix_affinity_peer(&req);
    packed = ((uint64_t)(r.admitted & 1u))
           | (((uint64_t)(r.http_status & 0x3FFu)) << 1)
           | (((uint64_t)(r.decision & 0x3u)) << 11)
           | (((uint64_t)(r.score_bps & 0x3FFFu)) << 13)
           | (((uint64_t)(r.prefix_bps & 0x3FFFu)) << 27)
           | (((uint64_t)(r.reason_code & 0xFu)) << 41);
    return (int64_t)packed;
}

/*
 * Packed 43-bit layout for SLA-prioritized evacuation:
 *   bits  0.. 0 ( 1b): admitted
 *   bits  1..10 (10b): http_status
 *   bits 11..17 ( 7b): critical_admitted (0..64)
 *   bits 18..24 ( 7b): interactive_admitted (0..64)
 *   bits 25..31 ( 7b): batch_admitted (0..64)
 *   bits 32..38 ( 7b): total_deferred (0..64)
 *   bits 39..42 ( 4b): reason_code (0..15)
 */
int64_t kont_etg_admit_sla_evac_packed(
    uint32_t tenant_domain,
    uint32_t critical_req,
    uint32_t interactive_req,
    uint32_t batch_req,
    uint32_t healthy_peers,
    uint32_t total_peers,
    uint32_t capacity_per_peer,
    uint32_t reserved_critical_slots)
{
    kont_etg_sla_evac_req_t req;
    kont_etg_sla_evac_res_t r;
    uint64_t packed;

    req.tenant_domain           = tenant_domain;
    req.critical_req            = critical_req;
    req.interactive_req         = interactive_req;
    req.batch_req               = batch_req;
    req.healthy_peers           = healthy_peers;
    req.total_peers             = total_peers;
    req.capacity_per_peer       = capacity_per_peer;
    req.reserved_critical_slots = reserved_critical_slots;

    r = kont_etg_admit_sla_evacuation(&req);
    packed = ((uint64_t)(r.admitted & 1u))
           | (((uint64_t)(r.http_status & 0x3FFu)) << 1)
           | (((uint64_t)(r.critical_admitted & 0x7Fu)) << 11)
           | (((uint64_t)(r.interactive_admitted & 0x7Fu)) << 18)
           | (((uint64_t)(r.batch_admitted & 0x7Fu)) << 25)
           | (((uint64_t)(r.total_deferred & 0x7Fu)) << 32)
           | (((uint64_t)(r.reason_code & 0xFu)) << 39);
    return (int64_t)packed;
}

/*
 * Packed 37-bit layout for topology rebalance evaluation:
 *   bits  0.. 0 ( 1b): admitted
 *   bits  1..10 (10b): http_status
 *   bits 11..12 ( 2b): action (0..3)
 *   bits 13..26 (14b): skew_bps (0..10000)
 *   bits 27..32 ( 6b): planned_migrations (0..32)
 *   bits 33..36 ( 4b): reason_code (0..15)
 */
int64_t kont_etg_eval_rebalance_packed(
    uint32_t tenant_domain,
    uint32_t topology_epoch,
    uint32_t last_applied_epoch,
    uint32_t max_peer_load_bps,
    uint32_t min_peer_load_bps,
    uint32_t skew_threshold_bps,
    uint64_t now_ms,
    uint64_t last_rebalance_ms,
    uint64_t cooldown_ms,
    uint32_t max_migrations_per_wave,
    uint32_t eligible_sessions,
    uint32_t seal_verified)
{
    kont_etg_rebalance_req_t req;
    kont_etg_rebalance_res_t r;
    uint64_t packed;

    req.tenant_domain           = tenant_domain;
    req.topology_epoch          = topology_epoch;
    req.last_applied_epoch      = last_applied_epoch;
    req.max_peer_load_bps       = max_peer_load_bps;
    req.min_peer_load_bps       = min_peer_load_bps;
    req.skew_threshold_bps      = skew_threshold_bps;
    req.now_ms                  = now_ms;
    req.last_rebalance_ms       = last_rebalance_ms;
    req.cooldown_ms             = cooldown_ms;
    req.max_migrations_per_wave = max_migrations_per_wave;
    req.eligible_sessions       = eligible_sessions;
    req.seal_verified           = seal_verified;

    r = kont_etg_evaluate_topology_rebalance(&req);
    packed = ((uint64_t)(r.admitted & 1u))
           | (((uint64_t)(r.http_status & 0x3FFu)) << 1)
           | (((uint64_t)(r.action & 0x3u)) << 11)
           | (((uint64_t)(r.skew_bps & 0x3FFFu)) << 13)
           | (((uint64_t)(r.planned_migrations & 0x3Fu)) << 27)
           | (((uint64_t)(r.reason_code & 0xFu)) << 33);
    return (int64_t)packed;
}

uint32_t kont_etg_capabilities_mask(void)
{
    return KONT_ETG_CAPS_ALL;
}
