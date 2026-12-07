/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking + 12-Mutant Red-Team Harness for ADR-0141:
 *   EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
 *   Epoch Fencing, Bounded Hop-Loop Prevention & Deterministic Failover
 *   Target Selection (`Runtime.emmu +distributed-handoff-mesh`).
 *
 * CBMC_MUTANTS: MUTANT_DHM_SKIP_EXPORT_TENANT_CHECK MUTANT_DHM_ALLOW_SELF_HANDOFF MUTANT_DHM_SKIP_OWNERSHIP_CHECK MUTANT_DHM_SKIP_EPOCH_OVERFLOW MUTANT_DHM_SKIP_EXPORT_HOP_LIMIT MUTANT_DHM_BLOCK_EXPORT_WHILE_DRAINING MUTANT_DHM_SKIP_ACCEPT_TENANT_CHECK MUTANT_DHM_ALLOW_DRAINING_TARGET MUTANT_DHM_SKIP_ACCEPT_HOP_LIMIT MUTANT_DHM_SKIP_ENVELOPE_SEAL MUTANT_DHM_SKIP_EPOCH_FENCE MUTANT_DHM_SELECT_ALLOW_SOURCE
 */

#include <assert.h>
#include <stdint.h>
#include "../../../../csrc/include/kont_emmu_distributed_handoff_mesh.h"

unsigned int nondet_uint(void);

int main(void) {
    /* 1. Hardware capability bitmask invariant. */
    assert(KONT_DHM_CAPS_ALL == 31u);

    /* 2. Symbolic export planning invariants. */
    {
        kont_dhm_export_input_t in;
        kont_dhm_export_decision_t out;
        in.tenant_domain    = nondet_uint() % 4u;
        in.source_node_hash = nondet_uint() % 4u;
        in.target_node_hash = nondet_uint() % 4u;
        in.source_epoch     = nondet_uint();
        in.hop_count        = nondet_uint() % 20u;
        in.max_handoff_hops = nondet_uint() % 20u;
        in.session_owned    = nondet_uint() & 1u;
        in.source_draining  = nondet_uint() & 1u;
        in.checkpoint_count = nondet_uint() % 8u;

        kont_dhm_plan_handoff_export(&in, &out);

        /* Extreme Separation: policy_bits always 0. */
        assert(out.policy_bits == 0u);

        uint32_t clamped_hops = kont_dhm_clamp_max_hops(in.max_handoff_hops);
        assert(clamped_hops >= 1u && clamped_hops <= KONT_DHM_ABSOLUTE_MAX_HOPS);

        /* Zero tenant MUST fail closed with 403. */
        if (in.tenant_domain == 0u) {
            assert(out.admitted == 0u);
            assert(out.http_status == 403u);
        }
        /* Self-handoff MUST fail closed with 400. */
        if (in.tenant_domain > 0u && in.source_node_hash > 0u &&
            in.source_node_hash == in.target_node_hash) {
            assert(out.admitted == 0u);
            assert(out.http_status == 400u);
        }
        /* Unowned session MUST fail closed with 404. */
        if (in.tenant_domain > 0u && in.source_node_hash > 0u &&
            in.target_node_hash > 0u && in.source_node_hash != in.target_node_hash &&
            in.session_owned == 0u) {
            assert(out.admitted == 0u);
            assert(out.http_status == 404u);
        }
        /* Epoch overflow MUST fail closed with 409. */
        if (in.tenant_domain > 0u && in.source_node_hash > 0u &&
            in.target_node_hash > 0u && in.source_node_hash != in.target_node_hash &&
            in.session_owned == 1u && in.source_epoch == UINT32_MAX) {
            assert(out.admitted == 0u);
            assert(out.http_status == 409u);
        }
        /* Hop loop MUST fail closed with 508. */
        if (in.tenant_domain > 0u && in.source_node_hash > 0u &&
            in.target_node_hash > 0u && in.source_node_hash != in.target_node_hash &&
            in.session_owned == 1u && in.source_epoch > 0u &&
            in.source_epoch < UINT32_MAX && in.hop_count >= clamped_hops) {
            assert(out.admitted == 0u);
            assert(out.http_status == 508u);
        }
        /* Anti-deadlock: draining source MUST still be allowed to export! */
        if (in.tenant_domain > 0u && in.source_node_hash > 0u &&
            in.target_node_hash > 0u && in.source_node_hash != in.target_node_hash &&
            in.session_owned == 1u && in.source_epoch > 0u &&
            in.source_epoch < UINT32_MAX && in.hop_count < clamped_hops &&
            in.source_draining == 1u) {
            assert(out.admitted == 1u);
            assert(out.http_status == 200u);
            assert(out.export_during_drain == 1u);
            assert(out.target_epoch == in.source_epoch + 1u);
            assert(out.next_hop_count == in.hop_count + 1u);
        }
        /* On admission, epoch strictly advances and hop count stays <= clamped_hops. */
        if (out.admitted == 1u) {
            assert(out.http_status == 200u);
            assert(out.target_epoch == in.source_epoch + 1u);
            assert(out.target_epoch > in.source_epoch);
            assert(out.next_hop_count >= 1u && out.next_hop_count <= clamped_hops);
        }
    }

    /* 3. Symbolic anti-split-brain fenced accept invariants. */
    {
        kont_dhm_accept_input_t in;
        kont_dhm_accept_decision_t out;
        in.tenant_domain       = nondet_uint() % 4u;
        in.source_node_hash    = nondet_uint() % 4u;
        in.target_node_hash    = nondet_uint() % 4u;
        in.source_epoch        = nondet_uint() % 8u;
        in.incoming_epoch      = nondet_uint() % 9u;
        in.local_epoch         = nondet_uint() % 9u;
        in.hop_count           = nondet_uint() % 20u;
        in.max_handoff_hops    = nondet_uint() % 20u;
        in.envelope_seal_valid = nondet_uint() & 1u;
        in.ticket_seal_valid   = nondet_uint() & 1u;
        in.target_ready        = nondet_uint() & 1u;
        in.target_draining     = nondet_uint() & 1u;
        in.tenant_quota_ok     = nondet_uint() & 1u;

        kont_dhm_validate_handoff_accept(&in, &out);

        assert(out.policy_bits == 0u);
        uint32_t clamped_hops = kont_dhm_clamp_max_hops(in.max_handoff_hops);

        /* Zero tenant -> 403. */
        if (in.tenant_domain == 0u) {
            assert(out.admitted == 0u && out.http_status == 403u);
        }
        /* Draining or unready target -> 503. */
        if (in.tenant_domain > 0u && in.source_node_hash > 0u &&
            in.target_node_hash > 0u && in.source_node_hash != in.target_node_hash &&
            (in.target_ready == 0u || in.target_draining != 0u)) {
            assert(out.admitted == 0u && out.http_status == 503u);
        }
        /* Hop count above ceiling -> 508. */
        if (in.tenant_domain > 0u && in.source_node_hash > 0u &&
            in.target_node_hash > 0u && in.source_node_hash != in.target_node_hash &&
            in.target_ready == 1u && in.target_draining == 0u &&
            in.hop_count > clamped_hops) {
            assert(out.admitted == 0u && out.http_status == 508u);
        }
        /* Tampered seal -> 422. */
        if (in.tenant_domain > 0u && in.source_node_hash > 0u &&
            in.target_node_hash > 0u && in.source_node_hash != in.target_node_hash &&
            in.target_ready == 1u && in.target_draining == 0u &&
            in.hop_count >= 1u && in.hop_count <= clamped_hops &&
            in.envelope_seal_valid == 0u) {
            assert(out.admitted == 0u && out.http_status == 422u);
        }
        /* Stale epoch -> 409 anti-split-brain fence. */
        if (in.tenant_domain > 0u && in.source_node_hash > 0u &&
            in.target_node_hash > 0u && in.source_node_hash != in.target_node_hash &&
            in.target_ready == 1u && in.target_draining == 0u &&
            in.hop_count >= 1u && in.hop_count <= clamped_hops &&
            in.envelope_seal_valid == 1u && in.ticket_seal_valid == 1u &&
            in.source_epoch > 0u && in.incoming_epoch == in.source_epoch + 1u &&
            in.incoming_epoch <= in.local_epoch) {
            assert(out.admitted == 0u && out.http_status == 409u);
            assert(out.new_local_epoch == in.local_epoch);
        }
        /* Strict monotonicity on admission; preservation on rejection. */
        if (out.admitted == 1u) {
            assert(out.http_status == 200u);
            assert(out.ownership_transferred == 1u);
            assert(out.new_local_epoch == in.incoming_epoch);
            assert(out.new_local_epoch > in.local_epoch);
            assert(in.tenant_domain > 0u);
            assert(in.source_node_hash != in.target_node_hash);
            assert(in.envelope_seal_valid == 1u && in.ticket_seal_valid == 1u);
            assert(in.target_ready == 1u && in.target_draining == 0u);
            assert(in.tenant_quota_ok == 1u);
        } else {
            assert(out.ownership_transferred == 0u);
            assert(out.new_local_epoch == in.local_epoch);
        }
    }

    /* 4. Deterministic failover target selection invariants (3 symbolic peers). */
    {
        kont_dhm_peer_candidate_t peers[3];
        for (uint32_t i = 0u; i < 3u; ++i) {
            peers[i].peer_node_hash = nondet_uint() % 5u;
            peers[i].peer_ready     = nondet_uint() & 1u;
            peers[i].peer_draining  = nondet_uint() & 1u;
            peers[i].peer_quota_ok  = nondet_uint() & 1u;
            peers[i].headroom_milli = nondet_uint() % 1200u;
            peers[i].load_milli     = nondet_uint() % 1200u;
        }
        uint32_t td    = 1u + (nondet_uint() % 3u);
        uint32_t src_h = 1u + (nondet_uint() % 4u);
        kont_dhm_select_decision_t sel;
        kont_dhm_select_failover_target(td, src_h, peers, 3u, &sel);

        assert(sel.policy_bits == 0u);
        if (sel.selected == 1u) {
            assert(sel.http_status == 200u);
            assert(sel.selected_index < 3u);
            assert(sel.selected_node_hash != 0u);
            assert(sel.selected_node_hash != src_h);
            assert(sel.selected_score_milli <= KONT_DHM_MILLI_UNIT);
            assert(peers[sel.selected_index].peer_ready == 1u);
            assert(peers[sel.selected_index].peer_draining == 0u);
            assert(peers[sel.selected_index].peer_quota_ok == 1u);
        } else {
            assert(sel.http_status == 503u);
            assert(sel.eligible_count == 0u);
        }
    }

    return 0;
}
