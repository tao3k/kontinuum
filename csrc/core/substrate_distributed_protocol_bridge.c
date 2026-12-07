/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Substrate Implementation for ADR-0139:
 * EMMU Unified Distributed json-proto Protocol Bridge, Cluster Cache-Affinity
 * Probe & Cloud Control-Plane Convergence.
 *
 * Pure C11 (-std=c11 -Wall -Wextra -Werror -pedantic), policy_bits == 0,
 * zero OpenSSL, zero env-var reads.
 */

#include "../include/kont_emmu_distributed_protocol_bridge.h"

static uint32_t kont_dpb_u64_to_u32_sat(uint64_t v) {
    return (v > (uint64_t)UINT32_MAX) ? UINT32_MAX : (uint32_t)v;
}

int kont_dpb_ffi_cap_mask(void) {
    return (int)kont_dpb_cap_mask();
}

int kont_dpb_ffi_evaluate_affinity_probe(const uint64_t *in12, uint64_t *out6) {
    kont_dpb_affinity_input_t in;
    kont_dpb_affinity_decision_t dec;
    int rc;

    if (!in12 || !out6) {
        return -1;
    }

    in.node_ready                   = kont_dpb_u64_to_u32_sat(in12[0]);
    in.draining                     = kont_dpb_u64_to_u32_sat(in12[1]);
    in.checkpoint_resident          = kont_dpb_u64_to_u32_sat(in12[2]);
    in.same_model_family            = kont_dpb_u64_to_u32_sat(in12[3]);
    in.cross_model_bridge           = kont_dpb_u64_to_u32_sat(in12[4]);
    in.tenant_match                 = kont_dpb_u64_to_u32_sat(in12[5]);
    in.active_inflight              = kont_dpb_u64_to_u32_sat(in12[6]);
    in.tenant_active_sessions       = kont_dpb_u64_to_u32_sat(in12[7]);
    in.tenant_max_sessions          = kont_dpb_u64_to_u32_sat(in12[8]);
    in.same_model_weight_milli      = kont_dpb_u64_to_u32_sat(in12[9]);
    in.spectral_bridge_weight_milli = kont_dpb_u64_to_u32_sat(in12[10]);
    in.inflight_penalty_milli       = kont_dpb_u64_to_u32_sat(in12[11]);

    rc = kont_dpb_evaluate_affinity_probe(&in, &dec);
    if (rc != 0) {
        return rc;
    }

    out6[0] = (uint64_t)dec.http_status;
    out6[1] = (uint64_t)dec.locality_code;
    out6[2] = (uint64_t)dec.action_code;
    out6[3] = (uint64_t)dec.score_milli;
    out6[4] = (uint64_t)dec.resident_out;
    out6[5] = (uint64_t)dec.is_sleeping_out;
    return 0;
}

int kont_dpb_ffi_negotiate_protocol(const uint64_t *in8, uint64_t *out5) {
    kont_dpb_negotiate_input_t in;
    kont_dpb_negotiate_decision_t dec;
    int rc;

    if (!in8 || !out5) {
        return -1;
    }

    in.protocol_found        = kont_dpb_u64_to_u32_sat(in8[0]);
    in.node_ready            = kont_dpb_u64_to_u32_sat(in8[1]);
    in.draining              = kont_dpb_u64_to_u32_sat(in8[2]);
    in.tenant_quota_exceeded = kont_dpb_u64_to_u32_sat(in8[3]);
    in.required_caps         = kont_dpb_u64_to_u32_sat(in8[4]);
    in.node_caps             = kont_dpb_u64_to_u32_sat(in8[5]);
    in.operation_code        = kont_dpb_u64_to_u32_sat(in8[6]);
    in.tenant_domain         = kont_dpb_u64_to_u32_sat(in8[7]);

    rc = kont_dpb_negotiate_protocol(&in, &dec);
    if (rc != 0) {
        return rc;
    }

    out5[0] = (uint64_t)dec.http_status;
    out5[1] = (uint64_t)dec.verdict_code;
    out5[2] = (uint64_t)dec.granted_caps;
    out5[3] = (uint64_t)dec.missing_caps;
    out5[4] = (uint64_t)dec.admitted;
    return 0;
}

int kont_dpb_ffi_validate_extension_load(const uint64_t *in6, uint64_t *out3) {
    kont_dpb_extension_decision_t dec;
    int rc;

    if (!in6 || !out3) {
        return -1;
    }

    rc = kont_dpb_validate_extension_load(
        kont_dpb_u64_to_u32_sat(in6[0]),
        kont_dpb_u64_to_u32_sat(in6[1]),
        kont_dpb_u64_to_u32_sat(in6[2]),
        kont_dpb_u64_to_u32_sat(in6[3]),
        kont_dpb_u64_to_u32_sat(in6[4]),
        kont_dpb_u64_to_u32_sat(in6[5]),
        &dec);
    if (rc != 0) {
        return rc;
    }

    out3[0] = (uint64_t)dec.http_status;
    out3[1] = (uint64_t)dec.verdict_code;
    out3[2] = (uint64_t)dec.admitted;
    return 0;
}

int kont_dpb_ffi_cluster_fingerprint(
    uint32_t tenant_domain,
    uint64_t checkpoint_epoch,
    uint64_t policy_epoch,
    const uint8_t *session_id,
    size_t session_id_len,
    uint8_t *out_hex16_buf,
    size_t out_buf_len) {
    char hex16[17];
    size_t i;
    int rc;

    if (!out_hex16_buf || out_buf_len < 16u) {
        return -1;
    }

    rc = kont_dpb_compute_cluster_fingerprint(
        tenant_domain,
        checkpoint_epoch,
        policy_epoch,
        session_id,
        session_id_len,
        hex16);
    if (rc != 0) {
        return rc;
    }

    for (i = 0u; i < 16u; ++i) {
        out_hex16_buf[i] = (uint8_t)hex16[i];
    }
    return 0;
}
