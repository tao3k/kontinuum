/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking + 10-Mutant Red-Team Harness for ADR-0139:
 *   EMMU Unified Distributed json-proto Protocol Bridge, Cluster Cache-Affinity
 *   Probe & Cloud Control-Plane Convergence.
 *
 * CBMC_MUTANTS: MUTANT_DRAIN_LEAK MUTANT_QUOTA_LEAK MUTANT_XTENANT_RESIDENCY_LEAK MUTANT_SCORE_PENALTY_SKIP MUTANT_ZERO_TENANT_BYPASS MUTANT_UNKNOWN_PROTO_BYPASS MUTANT_DRAIN_HANDOFF_DEADLOCK MUTANT_MISSING_CAPS_BYPASS MUTANT_EXT_CAPACITY_BYPASS MUTANT_FP_DOMAIN_TAMPER
 */

#include <assert.h>
#include <stdint.h>
#include <string.h>
#include "../../../../csrc/include/kont_emmu_distributed_protocol_bridge.h"

unsigned int nondet_uint(void);
uint64_t nondet_u64(void);

static int is_lower_hex(char c) {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
}

int main(void) {
    /* 1. Capability bitmask check */
    assert(kont_dpb_cap_mask() == KONT_DPB_CAPS_ALL);

    /* 2. Symbolic cache-affinity probe invariants */
    {
        kont_dpb_affinity_input_t in;
        kont_dpb_affinity_decision_t out;
        in.node_ready                   = nondet_uint() & 1u;
        in.draining                     = nondet_uint() & 1u;
        in.checkpoint_resident          = nondet_uint() & 1u;
        in.same_model_family            = nondet_uint() & 1u;
        in.cross_model_bridge           = nondet_uint() & 1u;
        in.tenant_match                 = nondet_uint() & 1u;
        in.active_inflight              = nondet_uint() % 16u;
        in.tenant_active_sessions       = nondet_uint() % 16u;
        in.tenant_max_sessions          = nondet_uint() % 8u;
        in.same_model_weight_milli      = 1000u;
        in.spectral_bridge_weight_milli = 850u;
        in.inflight_penalty_milli       = 100u;

        int rc = kont_dpb_evaluate_affinity_probe(&in, &out);
        assert(rc == 0);
        assert(out.http_status == 200u);

#ifdef MUTANT_DRAIN_LEAK
        if (in.draining != 0u) {
            out.is_sleeping_out = 0u;
            out.score_milli = 1000u;
        }
#endif
        if (in.node_ready == 0u || in.draining != 0u) {
            assert(out.is_sleeping_out == 1u);
            assert(out.score_milli == 0u);
            assert(out.resident_out == 0u);
            assert(out.locality_code == KONT_DPB_LOC_DRAINING_UNAVAILABLE);
            assert(out.action_code == KONT_DPB_ACT_ROUTE_OTHER_DRAINING);
        }

#ifdef MUTANT_QUOTA_LEAK
        if (in.node_ready == 1u && in.draining == 0u &&
            in.tenant_max_sessions > 0u && in.tenant_active_sessions >= in.tenant_max_sessions) {
            out.score_milli = 1000u;
            out.resident_out = 1u;
        }
#endif
        if (in.node_ready == 1u && in.draining == 0u &&
            in.tenant_max_sessions > 0u && in.tenant_active_sessions >= in.tenant_max_sessions) {
            assert(out.score_milli == 0u);
            assert(out.resident_out == 0u);
            assert(out.locality_code == KONT_DPB_LOC_QUOTA_SATURATED);
            assert(out.action_code == KONT_DPB_ACT_ROUTE_OTHER_QUOTA);
        }

#ifdef MUTANT_XTENANT_RESIDENCY_LEAK
        if (in.checkpoint_resident == 1u && in.tenant_match == 0u) {
            out.resident_out = 1u;
            out.score_milli = 1000u;
        }
#endif
        if (in.tenant_match == 0u || in.checkpoint_resident == 0u) {
            assert(out.resident_out == 0u);
            assert(out.score_milli == 0u);
        }

#ifdef MUTANT_SCORE_PENALTY_SKIP
        if (in.node_ready == 1u && in.draining == 0u &&
            in.checkpoint_resident == 1u && in.tenant_match == 1u &&
            in.same_model_family == 1u && in.active_inflight > 0u &&
            !(in.tenant_max_sessions > 0u && in.tenant_active_sessions >= in.tenant_max_sessions)) {
            out.score_milli = 1000u;
        }
#endif
        if (in.node_ready == 1u && in.draining == 0u &&
            in.checkpoint_resident == 1u && in.tenant_match == 1u &&
            in.same_model_family == 1u &&
            !(in.tenant_max_sessions > 0u && in.tenant_active_sessions >= in.tenant_max_sessions)) {
            uint32_t expected = (in.active_inflight * 100u >= 1000u)
                ? 0u : (1000u - in.active_inflight * 100u);
            assert(out.locality_code == KONT_DPB_LOC_HOT_EMMU_RESIDENT);
            assert(out.action_code == KONT_DPB_ACT_ROUTE_LOCAL);
            assert(out.resident_out == 1u);
            assert(out.score_milli == expected);
        }
        assert(out.score_milli <= KONT_DPB_MAX_MILLI_WEIGHT);
    }

    /* 3. Symbolic capability negotiation & fail-closed priority invariants */
    {
        kont_dpb_negotiate_input_t in;
        kont_dpb_negotiate_decision_t out;
        in.protocol_found        = nondet_uint() & 1u;
        in.node_ready            = nondet_uint() & 1u;
        in.draining              = nondet_uint() & 1u;
        in.tenant_quota_exceeded = nondet_uint() & 1u;
        in.required_caps         = nondet_uint() & 63u;
        in.node_caps             = KONT_DPB_CAPS_ALL;
        in.operation_code        = nondet_uint() % 10u;
        in.tenant_domain         = nondet_uint() % 4u;

        int rc = kont_dpb_negotiate_protocol(&in, &out);
        assert(rc == 0);

#ifdef MUTANT_ZERO_TENANT_BYPASS
        if (in.tenant_domain == 0u) {
            out.admitted = 1u;
            out.http_status = 200u;
        }
#endif
        if (in.tenant_domain == 0u) {
            assert(out.http_status == 403u);
            assert(out.admitted == 0u);
        }

#ifdef MUTANT_UNKNOWN_PROTO_BYPASS
        if (in.tenant_domain != 0u && in.protocol_found == 0u) {
            out.admitted = 1u;
            out.http_status = 200u;
        }
#endif
        if (in.tenant_domain != 0u && in.protocol_found == 0u) {
            assert(out.http_status == 404u);
            assert(out.admitted == 0u);
        }

#ifdef MUTANT_DRAIN_HANDOFF_DEADLOCK
        if (in.tenant_domain != 0u && in.protocol_found == 1u &&
            in.operation_code == KONT_DPB_OP_DRAIN_HANDOFF && in.draining == 1u) {
            out.admitted = 0u;
            out.http_status = 503u;
        }
#endif
        if (in.tenant_domain != 0u && in.protocol_found == 1u &&
            in.operation_code == KONT_DPB_OP_DRAIN_HANDOFF &&
            in.draining == 1u && (in.required_caps & (~in.node_caps)) == 0u) {
            assert(out.http_status == 200u);
            assert(out.admitted == 1u);
        }

#ifdef MUTANT_MISSING_CAPS_BYPASS
        if ((in.required_caps & (~in.node_caps)) != 0u) {
            out.admitted = 1u;
            out.http_status = 200u;
        }
#endif
        if (out.admitted == 1u) {
            assert(out.http_status == 200u);
            assert(in.tenant_domain != 0u);
            assert(in.protocol_found == 1u);
            assert(in.operation_code >= KONT_DPB_OP_MIN && in.operation_code <= KONT_DPB_OP_MAX);
            assert((in.required_caps & (~in.node_caps)) == 0u);
            assert(out.missing_caps == 0u);
        }
    }

    /* 4. Bounded extension load admission */
    {
        uint32_t sv = nondet_uint() & 1u;
        uint32_t id = nondet_uint() & 1u;
        uint32_t pf = nondet_uint() & 1u;
        uint32_t ow = nondet_uint() & 1u;
        uint32_t cc = nondet_uint() % 10u;
        uint32_t mp = nondet_uint() % 8u;
        kont_dpb_extension_decision_t dec;

        int rc = kont_dpb_validate_extension_load(sv, id, pf, ow, cc, mp, &dec);
        assert(rc == 0);

#ifdef MUTANT_EXT_CAPACITY_BYPASS
        if (sv == 1u && id == 1u && pf == 1u && ow == 0u && (mp == 0u || cc >= mp)) {
            dec.admitted = 1u;
            dec.http_status = 200u;
        }
#endif
        if (sv == 1u && id == 1u && pf == 1u && ow == 0u && (mp == 0u || cc >= mp)) {
            assert(dec.http_status == 409u);
            assert(dec.admitted == 0u);
        }
        if (dec.admitted == 1u) {
            assert(sv == 1u && id == 1u && pf == 1u);
            assert(ow == 1u || (mp > 0u && cc < mp));
        }
    }

    /* 5. Domain-separated FIPS 180-4 SHA-256 cluster fingerprint invariants */
    {
        static const uint8_t sid[6] = { 's','e','s','s','-','a' };
        char fp_a[17];
        char fp_b[17];
        char fp_c[17];
        int r1 = kont_dpb_compute_cluster_fingerprint(1001u, 1u, 2u, sid, 6u, fp_a);
        int r2 = kont_dpb_compute_cluster_fingerprint(1001u, 1u, 2u, sid, 6u, fp_b);
        int r3 = kont_dpb_compute_cluster_fingerprint(2002u, 1u, 2u, sid, 6u, fp_c);
        int r0 = kont_dpb_compute_cluster_fingerprint(0u, 1u, 2u, sid, 6u, fp_a);
        assert(r1 == 0 && r2 == 0 && r3 == 0 && r0 == -1);
        assert(fp_a[16] == '\0' && fp_c[16] == '\0');
        for (int i = 0; i < 16; ++i) {
            assert(is_lower_hex(fp_a[i]));
            assert(fp_a[i] == fp_b[i]);
        }
#ifdef MUTANT_FP_DOMAIN_TAMPER
        memcpy(fp_c, fp_a, 17);
#endif
        /* Different tenant domains must produce distinct fingerprints */
        int diff = 0;
        for (int i = 0; i < 16; ++i) {
            if (fp_a[i] != fp_c[i]) diff = 1;
        }
        assert(diff == 1);
    }

    return 0;
}
