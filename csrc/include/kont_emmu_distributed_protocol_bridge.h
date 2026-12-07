/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Single-Source Pure-C11 Contract for ADR-0139:
 * EMMU Unified Distributed json-proto Protocol Bridge, Cluster Cache-Affinity
 * Probe & Cloud Control-Plane Convergence (Runtime.emmu +distributed-protocol-bridge).
 *
 * Design invariants (Extreme Separation of Gerbil-Scheme and C Frameworks):
 *   - policy_bits == 0: zero embedded model/tenant/deployment policy, zero
 *     env-var reads, zero OpenSSL/libcrypto dependencies (reuses repo-local
 *     FIPS 180-4 SHA-256 in csrc/core/kont_sha256.h).
 *   - 100% deterministic fixed-point integer arithmetic (milli-units, 1000 == 1.0)
 *     so C11, CBMC, Lean 4, and SysML v2 verify the exact same mathematical model.
 *   - Strict fail-closed priority ordering and zero cross-tenant residency leakage.
 */

#ifndef KONT_EMMU_DISTRIBUTED_PROTOCOL_BRIDGE_H
#define KONT_EMMU_DISTRIBUTED_PROTOCOL_BRIDGE_H

#include <stddef.h>
#include <stdint.h>
#include "../core/kont_sha256.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Capability bitmask exposed via distributed protocol bridge discovery & negotiation */
#define KONT_DPB_CAP_PROTOCOL_DISCOVERY      (1u << 0)
#define KONT_DPB_CAP_CACHE_AFFINITY_PROBE    (1u << 1)
#define KONT_DPB_CAP_CAPABILITY_NEGOTIATION  (1u << 2)
#define KONT_DPB_CAP_CLUSTER_FINGERPRINT_SHA (1u << 3)
#define KONT_DPB_CAP_DRAIN_FAILOVER_BRIDGE   (1u << 4)
#define KONT_DPB_CAPS_ALL                    (31u)

/* Fixed-point milli-unit scale (1000 == 1.000) */
#define KONT_DPB_MILLI_SCALE                 (1000u)
#define KONT_DPB_MAX_MILLI_WEIGHT            (10000u)
#define KONT_DPB_MAX_SESSION_ID_LEN          (256u)

/* Cache-affinity locality classification codes */
#define KONT_DPB_LOC_COLD_MISS               (0u)
#define KONT_DPB_LOC_HOT_EMMU_RESIDENT       (1u)
#define KONT_DPB_LOC_SPECTRAL_BRIDGE         (2u)
#define KONT_DPB_LOC_DRAINING_UNAVAILABLE    (3u)
#define KONT_DPB_LOC_QUOTA_SATURATED         (4u)

/* Recommended cluster router action codes */
#define KONT_DPB_ACT_ROUTE_ANY               (0u)
#define KONT_DPB_ACT_ROUTE_LOCAL             (1u)
#define KONT_DPB_ACT_ROUTE_LOCAL_SPECTRAL    (2u)
#define KONT_DPB_ACT_ROUTE_OTHER_DRAINING    (3u)
#define KONT_DPB_ACT_ROUTE_OTHER_QUOTA       (4u)

/* Unified cloud control-plane operation codes */
#define KONT_DPB_OP_CHECKPOINT_TELEMETRY     (1u)
#define KONT_DPB_OP_DRAIN_HANDOFF            (2u)
#define KONT_DPB_OP_QUOTA_ADMIT              (3u)
#define KONT_DPB_OP_AUDIT_VERIFY             (4u)
#define KONT_DPB_OP_POLICY_TELEMETRY         (5u)
#define KONT_DPB_OP_POLICY_RELOAD            (6u)
#define KONT_DPB_OP_SESSION_REGISTER         (7u)
#define KONT_DPB_OP_MIN                      (1u)
#define KONT_DPB_OP_MAX                      (7u)

/* Protocol negotiation verdict codes */
#define KONT_DPB_NEG_ADMIT                   (0u)
#define KONT_DPB_NEG_REJECT_TENANT           (1u)
#define KONT_DPB_NEG_REJECT_PROTOCOL         (2u)
#define KONT_DPB_NEG_REJECT_OPERATION        (3u)
#define KONT_DPB_NEG_REJECT_DRAINING         (4u)
#define KONT_DPB_NEG_REJECT_QUOTA            (5u)
#define KONT_DPB_NEG_REJECT_CAPS             (6u)

/* Extension load verdict codes */
#define KONT_DPB_EXT_ADMIT                   (0u)
#define KONT_DPB_EXT_REJECT_SCHEMA           (1u)
#define KONT_DPB_EXT_REJECT_ID               (2u)
#define KONT_DPB_EXT_REJECT_PARENT           (3u)
#define KONT_DPB_EXT_REJECT_CAPACITY         (4u)

typedef struct kont_dpb_affinity_input {
    uint32_t node_ready;
    uint32_t draining;
    uint32_t checkpoint_resident;
    uint32_t same_model_family;
    uint32_t cross_model_bridge;
    uint32_t tenant_match;
    uint32_t active_inflight;
    uint32_t tenant_active_sessions;
    uint32_t tenant_max_sessions;
    uint32_t same_model_weight_milli;
    uint32_t spectral_bridge_weight_milli;
    uint32_t inflight_penalty_milli;
} kont_dpb_affinity_input_t;

typedef struct kont_dpb_affinity_decision {
    uint32_t http_status;
    uint32_t locality_code;
    uint32_t action_code;
    uint32_t score_milli;
    uint32_t resident_out;
    uint32_t is_sleeping_out;
} kont_dpb_affinity_decision_t;

typedef struct kont_dpb_negotiate_input {
    uint32_t protocol_found;
    uint32_t node_ready;
    uint32_t draining;
    uint32_t tenant_quota_exceeded;
    uint32_t required_caps;
    uint32_t node_caps;
    uint32_t operation_code;
    uint32_t tenant_domain;
} kont_dpb_negotiate_input_t;

typedef struct kont_dpb_negotiate_decision {
    uint32_t http_status;
    uint32_t verdict_code;
    uint32_t granted_caps;
    uint32_t missing_caps;
    uint32_t admitted;
} kont_dpb_negotiate_decision_t;

typedef struct kont_dpb_extension_decision {
    uint32_t http_status;
    uint32_t verdict_code;
    uint32_t admitted;
} kont_dpb_extension_decision_t;

static inline uint32_t kont_dpb_cap_mask(void) {
    return KONT_DPB_CAPS_ALL;
}

static inline uint32_t kont_dpb_clamp_u32(uint32_t val, uint32_t hi) {
    return (val > hi) ? hi : val;
}

/* Overflow-safe saturating load-penalized affinity score in milli-units. */
static inline uint32_t kont_dpb_penalized_score_milli(
    uint32_t base_weight_milli,
    uint32_t active_inflight,
    uint32_t inflight_penalty_milli) {
    uint64_t base = (uint64_t)kont_dpb_clamp_u32(base_weight_milli, KONT_DPB_MAX_MILLI_WEIGHT);
    uint64_t pen  = (uint64_t)active_inflight * (uint64_t)kont_dpb_clamp_u32(inflight_penalty_milli, KONT_DPB_MAX_MILLI_WEIGHT);
    if (pen >= base) {
        return 0u;
    }
    return (uint32_t)(base - pen);
}

/* Pure deterministic K8s GIE EPP / SGLang cache-affinity & drain-failover evaluation. */
static inline int kont_dpb_evaluate_affinity_probe(
    const kont_dpb_affinity_input_t *in,
    kont_dpb_affinity_decision_t *out) {
    if (!in || !out) {
        return -1;
    }
    out->http_status     = 200u;
    out->locality_code   = KONT_DPB_LOC_COLD_MISS;
    out->action_code     = KONT_DPB_ACT_ROUTE_ANY;
    out->score_milli     = 0u;
    out->resident_out    = 0u;
    out->is_sleeping_out = 0u;

    /* 1. Draining or unready node ALWAYS signals sleeping/unavailable for router failover */
    if (in->node_ready == 0u || in->draining != 0u) {
        out->locality_code   = KONT_DPB_LOC_DRAINING_UNAVAILABLE;
        out->action_code     = KONT_DPB_ACT_ROUTE_OTHER_DRAINING;
        out->score_milli     = 0u;
        out->resident_out    = 0u;
        out->is_sleeping_out = 1u;
        return 0;
    }

    /* 2. Saturated tenant quota steers router to healthy peer without leaking residency */
    if (in->tenant_max_sessions > 0u && in->tenant_active_sessions >= in->tenant_max_sessions) {
        out->locality_code   = KONT_DPB_LOC_QUOTA_SATURATED;
        out->action_code     = KONT_DPB_ACT_ROUTE_OTHER_QUOTA;
        out->score_milli     = 0u;
        out->resident_out    = 0u;
        out->is_sleeping_out = 0u;
        return 0;
    }

    /* 3. Strict tenant boundary: never expose another tenant's checkpoint residency */
    if (in->checkpoint_resident == 0u || in->tenant_match == 0u) {
        out->locality_code   = KONT_DPB_LOC_COLD_MISS;
        out->action_code     = KONT_DPB_ACT_ROUTE_ANY;
        out->score_milli     = 0u;
        out->resident_out    = 0u;
        out->is_sleeping_out = 0u;
        return 0;
    }

    /* 4. Same-model hot EMMU resident hit */
    if (in->same_model_family != 0u) {
        out->locality_code   = KONT_DPB_LOC_HOT_EMMU_RESIDENT;
        out->action_code     = KONT_DPB_ACT_ROUTE_LOCAL;
        out->score_milli     = kont_dpb_penalized_score_milli(
            in->same_model_weight_milli,
            in->active_inflight,
            in->inflight_penalty_milli);
        out->resident_out    = 1u;
        out->is_sleeping_out = 0u;
        return 0;
    }

    /* 5. Cross-model Universal Spectral Basis bridge hit */
    if (in->cross_model_bridge != 0u) {
        out->locality_code   = KONT_DPB_LOC_SPECTRAL_BRIDGE;
        out->action_code     = KONT_DPB_ACT_ROUTE_LOCAL_SPECTRAL;
        out->score_milli     = kont_dpb_penalized_score_milli(
            in->spectral_bridge_weight_milli,
            in->active_inflight,
            in->inflight_penalty_milli);
        out->resident_out    = 1u;
        out->is_sleeping_out = 0u;
        return 0;
    }

    return 0;
}

/* Operations permitted during graceful drain so handoff & audit verification never deadlock. */
static inline int kont_dpb_op_allowed_during_drain(uint32_t op_code) {
    return (op_code == KONT_DPB_OP_CHECKPOINT_TELEMETRY ||
            op_code == KONT_DPB_OP_DRAIN_HANDOFF ||
            op_code == KONT_DPB_OP_AUDIT_VERIFY ||
            op_code == KONT_DPB_OP_POLICY_TELEMETRY) ? 1 : 0;
}

/* Operations subject to per-tenant session quota admission gate. */
static inline int kont_dpb_op_requires_quota(uint32_t op_code) {
    return (op_code == KONT_DPB_OP_QUOTA_ADMIT ||
            op_code == KONT_DPB_OP_SESSION_REGISTER) ? 1 : 0;
}

/* Fail-closed capability negotiation & unified cloud operation envelope check. */
static inline int kont_dpb_negotiate_protocol(
    const kont_dpb_negotiate_input_t *in,
    kont_dpb_negotiate_decision_t *out) {
    uint32_t missing;
    if (!in || !out) {
        return -1;
    }
    out->http_status  = 500u;
    out->verdict_code = KONT_DPB_NEG_REJECT_TENANT;
    out->granted_caps = 0u;
    out->missing_caps = 0u;
    out->admitted     = 0u;

    /* Priority 1: strict F12 u32 tenant seal */
    if (in->tenant_domain == 0u) {
        out->http_status  = 403u;
        out->verdict_code = KONT_DPB_NEG_REJECT_TENANT;
        return 0;
    }

    /* Priority 2: target json-proto protocol must exist in registry */
    if (in->protocol_found == 0u) {
        out->http_status  = 404u;
        out->verdict_code = KONT_DPB_NEG_REJECT_PROTOCOL;
        return 0;
    }

    /* Priority 3: operation code must be in canonical range */
    if (in->operation_code < KONT_DPB_OP_MIN || in->operation_code > KONT_DPB_OP_MAX) {
        out->http_status  = 400u;
        out->verdict_code = KONT_DPB_NEG_REJECT_OPERATION;
        return 0;
    }

    /* Priority 4: draining / unready blocks mutating/new-session ops with 503 failover,
     * while preserving drain handoff, telemetry, and audit verification. */
    if ((in->node_ready == 0u || in->draining != 0u) &&
        !kont_dpb_op_allowed_during_drain(in->operation_code)) {
        out->http_status  = 503u;
        out->verdict_code = KONT_DPB_NEG_REJECT_DRAINING;
        return 0;
    }

    /* Priority 5: per-tenant quota backpressure (HTTP 429) */
    if (in->tenant_quota_exceeded != 0u &&
        kont_dpb_op_requires_quota(in->operation_code)) {
        out->http_status  = 429u;
        out->verdict_code = KONT_DPB_NEG_REJECT_QUOTA;
        return 0;
    }

    /* Priority 6: required capabilities must be a subset of node capabilities */
    missing = in->required_caps & (~in->node_caps);
    if (missing != 0u) {
        out->http_status  = 422u;
        out->verdict_code = KONT_DPB_NEG_REJECT_CAPS;
        out->granted_caps = in->required_caps & in->node_caps;
        out->missing_caps = missing;
        return 0;
    }

    out->http_status  = 200u;
    out->verdict_code = KONT_DPB_NEG_ADMIT;
    out->granted_caps = in->required_caps & in->node_caps;
    out->missing_caps = 0u;
    out->admitted     = 1u;
    return 0;
}

/* Bounded declarative json-proto extension load admission contract. */
static inline int kont_dpb_validate_extension_load(
    uint32_t schema_valid,
    uint32_t protocol_id_nonempty,
    uint32_t parent_found,
    uint32_t is_overwrite,
    uint32_t current_count,
    uint32_t max_protocols,
    kont_dpb_extension_decision_t *out) {
    if (!out) {
        return -1;
    }
    out->http_status  = 400u;
    out->verdict_code = KONT_DPB_EXT_REJECT_SCHEMA;
    out->admitted     = 0u;

    if (schema_valid == 0u) {
        out->http_status  = 400u;
        out->verdict_code = KONT_DPB_EXT_REJECT_SCHEMA;
        return 0;
    }
    if (protocol_id_nonempty == 0u) {
        out->http_status  = 400u;
        out->verdict_code = KONT_DPB_EXT_REJECT_ID;
        return 0;
    }
    if (parent_found == 0u) {
        out->http_status  = 400u;
        out->verdict_code = KONT_DPB_EXT_REJECT_PARENT;
        return 0;
    }
    if (is_overwrite == 0u && (max_protocols == 0u || current_count >= max_protocols)) {
        out->http_status  = 409u;
        out->verdict_code = KONT_DPB_EXT_REJECT_CAPACITY;
        return 0;
    }

    out->http_status  = 200u;
    out->verdict_code = KONT_DPB_EXT_ADMIT;
    out->admitted     = 1u;
    return 0;
}

static inline void kont_dpb_put_be32(uint8_t out[4], uint32_t v) {
    out[0] = (uint8_t)((v >> 24) & 0xffu);
    out[1] = (uint8_t)((v >> 16) & 0xffu);
    out[2] = (uint8_t)((v >>  8) & 0xffu);
    out[3] = (uint8_t)(v & 0xffu);
}

static inline void kont_dpb_put_be64(uint8_t out[8], uint64_t v) {
    out[0] = (uint8_t)((v >> 56) & 0xffu);
    out[1] = (uint8_t)((v >> 48) & 0xffu);
    out[2] = (uint8_t)((v >> 40) & 0xffu);
    out[3] = (uint8_t)((v >> 32) & 0xffu);
    out[4] = (uint8_t)((v >> 24) & 0xffu);
    out[5] = (uint8_t)((v >> 16) & 0xffu);
    out[6] = (uint8_t)((v >>  8) & 0xffu);
    out[7] = (uint8_t)(v & 0xffu);
}

/* Domain-separated FIPS 180-4 SHA-256 16-hex tenant-scoped EMMU cluster fingerprint. */
static inline int kont_dpb_compute_cluster_fingerprint(
    uint32_t tenant_domain,
    uint64_t checkpoint_epoch,
    uint64_t policy_epoch,
    const uint8_t *session_id,
    size_t session_id_len,
    char out_hex16[17]) {
    static const uint8_t domain_sep[20] = {
        'K','O','N','T','-','E','M','M','U','-','D','P','B','-','F','P','-','V','1', 0u
    };
    static const char hex_digits[16] = {
        '0','1','2','3','4','5','6','7','8','9','a','b','c','d','e','f'
    };
    kont_sha256_ctx_t ctx;
    uint8_t hdr[24];
    uint8_t digest[32];
    size_t i;

    if (!out_hex16 || tenant_domain == 0u) {
        return -1;
    }
    if (session_id_len > KONT_DPB_MAX_SESSION_ID_LEN) {
        return -1;
    }
    if (session_id_len > 0u && !session_id) {
        return -1;
    }

    kont_dpb_put_be32(hdr + 0,  tenant_domain);
    kont_dpb_put_be64(hdr + 4,  checkpoint_epoch);
    kont_dpb_put_be64(hdr + 12, policy_epoch);
    kont_dpb_put_be32(hdr + 20, (uint32_t)session_id_len);

    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, domain_sep, sizeof(domain_sep));
    kont_sha256_update(&ctx, hdr, sizeof(hdr));
    if (session_id_len > 0u) {
        kont_sha256_update(&ctx, session_id, session_id_len);
    }
    kont_sha256_final(&ctx, digest);

    for (i = 0u; i < 8u; ++i) {
        out_hex16[2u * i]      = hex_digits[(digest[i] >> 4) & 0x0fu];
        out_hex16[2u * i + 1u] = hex_digits[digest[i] & 0x0fu];
    }
    out_hex16[16] = '\0';
    return 0;
}

/* Packed C ABI shims for Lever-E FFI */
int kont_dpb_ffi_cap_mask(void);
int kont_dpb_ffi_evaluate_affinity_probe(const uint64_t *in12, uint64_t *out6);
int kont_dpb_ffi_negotiate_protocol(const uint64_t *in8, uint64_t *out5);
int kont_dpb_ffi_validate_extension_load(const uint64_t *in6, uint64_t *out3);
int kont_dpb_ffi_cluster_fingerprint(
    uint32_t tenant_domain,
    uint64_t checkpoint_epoch,
    uint64_t policy_epoch,
    const uint8_t *session_id,
    size_t session_id_len,
    uint8_t *out_hex16_buf,
    size_t out_buf_len);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_DISTRIBUTED_PROTOCOL_BRIDGE_H */
