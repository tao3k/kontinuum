/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking + 18-Mutant Red-Team Harness for ADR-0145:
 *   EMMU Distributed json-proto Multi-Session Batch Quorum Evacuation,
 *   Post-Partition Split-Brain Reconciliation & Live SSE Stream Transparent Re-Attach
 *   (`Runtime.emmu +federated-quorum-reconciler`).
 *
 * CBMC_MUTANTS: MUTANT_FQR_ALLOW_ZERO_TENANT_EVAC MUTANT_FQR_SKIP_BATCH_BOUNDS MUTANT_FQR_SKIP_PEER_ACCOUNTING MUTANT_FQR_ALLOW_ZERO_HEALTHY_PEERS MUTANT_FQR_OVERCOMMIT_CAPACITY MUTANT_FQR_DROP_DEFERRED_ACCOUNTING MUTANT_FQR_ALLOW_ZERO_TENANT_RECONCILE MUTANT_FQR_INVERT_TERM_PRECEDENCE MUTANT_FQR_IGNORE_EPOCH_TIEBREAK MUTANT_FQR_SKIP_DUAL_COMMIT_QUARANTINE MUTANT_FQR_ALLOW_COMMIT_ABORT_SPLIT MUTANT_FQR_SKIP_PREPARED_DIGEST_QUARANTINE MUTANT_FQR_ALLOW_TENANT_MISMATCH_REATTACH MUTANT_FQR_ALLOW_TAMPERED_REATTACH_SEAL MUTANT_FQR_BYPASS_QUARANTINE_REATTACH MUTANT_FQR_ALLOW_STALE_FENCE_REATTACH MUTANT_FQR_ALLOW_SEQ_GAP_OR_FUTURE MUTANT_FQR_DUPLICATE_LAST_CHUNK
 */

#include <assert.h>
#include <stdint.h>
#include "../../../../csrc/include/kont_emmu_federated_quorum_reconciler.h"

unsigned int nondet_uint(void);

int main(void) {
    /* 1. Capability bitmask invariant */
    assert(KONT_FQR_CAPS_ALL == 31u);

    /* 2. Bounded Multi-Session Batch Evacuation symbolic safety & conservation law */
    {
        kont_fqr_batch_evac_request_t req;
        req.tenant_domain = nondet_uint() % 4u;
        req.requested_sessions = nondet_uint() % 72u;
        req.total_peers = nondet_uint() % 20u;
        req.healthy_peers = nondet_uint() % 18u;
        req.draining_peers = nondet_uint() % 6u;
        req.open_circuit_peers = nondet_uint() % 6u;
        req.max_sessions_per_peer = nondet_uint() % 70u;
        req.source_draining = nondet_uint() & 1u;

        kont_fqr_batch_evac_verdict_t v = kont_fqr_plan_batch_evacuation(&req);
        assert(v.policy_bits == 0u);

        if (req.tenant_domain == 0u) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_FORBIDDEN);
        } else if (req.requested_sessions == 0u ||
                   req.requested_sessions > KONT_FQR_MAX_BATCH_SESSIONS ||
                   req.total_peers == 0u ||
                   req.total_peers > KONT_FQR_MAX_PEERS ||
                   req.max_sessions_per_peer == 0u ||
                   req.max_sessions_per_peer > KONT_FQR_MAX_PER_PEER ||
                   req.healthy_peers > req.total_peers ||
                   req.draining_peers > req.total_peers ||
                   req.open_circuit_peers > req.total_peers ||
                   (req.healthy_peers + req.draining_peers + req.open_circuit_peers) > req.total_peers) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_BAD_REQUEST);
        } else if (req.healthy_peers == 0u) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_UNAVAILABLE);
            assert(v.evac_status == KONT_FQR_EVAC_DEFERRED_NONE);
            assert(v.assigned_sessions == 0u);
            assert(v.deferred_sessions == req.requested_sessions);
        } else {
            uint32_t cap = req.healthy_peers * req.max_sessions_per_peer;
            assert(v.admitted == 1u);
            assert(v.http_status == KONT_FQR_HTTP_OK);
            assert(v.assigned_sessions + v.deferred_sessions == req.requested_sessions);
            assert(v.assigned_sessions <= cap);
            assert(v.assigned_sessions > 0u);
            if (req.requested_sessions <= cap) {
                assert(v.evac_status == KONT_FQR_EVAC_PLANNED);
                assert(v.deferred_sessions == 0u);
            } else {
                assert(v.evac_status == KONT_FQR_EVAC_PARTIAL);
                assert(v.assigned_sessions == cap);
                assert(v.deferred_sessions == req.requested_sessions - cap);
            }
        }
    }

    /* 3. Post-Partition Split-Brain Reconciliation symbolic safety & antisymmetry */
    {
        kont_fqr_split_brain_request_t req;
        req.tenant_domain = nondet_uint() % 4u;
        req.term_a = nondet_uint() % 6u;
        req.epoch_a = nondet_uint() % 6u;
        req.tx_phase_a = nondet_uint() % 5u;
        req.term_b = nondet_uint() % 6u;
        req.epoch_b = nondet_uint() % 6u;
        req.tx_phase_b = nondet_uint() % 5u;
        req.digests_equal = nondet_uint() & 1u;

        kont_fqr_split_brain_verdict_t v = kont_fqr_reconcile_split_brain(&req);
        assert(v.policy_bits == 0u);

        if (req.tenant_domain == 0u) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_FORBIDDEN);
        } else if (req.tx_phase_a > KONT_FQR_TX_ABORTED ||
                   req.tx_phase_b > KONT_FQR_TX_ABORTED ||
                   (req.term_a == 0u && req.term_b == 0u)) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_BAD_REQUEST);
        } else if (req.term_a > req.term_b) {
            assert(v.admitted == 1u);
            assert(v.http_status == KONT_FQR_HTTP_OK);
            assert(v.outcome == KONT_FQR_REC_SELECT_A);
            assert(v.winner_term == req.term_a);
            assert(v.quarantine_required == 0u);
        } else if (req.term_b > req.term_a) {
            assert(v.admitted == 1u);
            assert(v.http_status == KONT_FQR_HTTP_OK);
            assert(v.outcome == KONT_FQR_REC_SELECT_B);
            assert(v.winner_term == req.term_b);
            assert(v.quarantine_required == 0u);
        } else if (req.epoch_a > req.epoch_b) {
            assert(v.admitted == 1u);
            assert(v.outcome == KONT_FQR_REC_SELECT_A);
            assert(v.winner_epoch == req.epoch_a);
        } else if (req.epoch_b > req.epoch_a) {
            assert(v.admitted == 1u);
            assert(v.outcome == KONT_FQR_REC_SELECT_B);
            assert(v.winner_epoch == req.epoch_b);
        } else {
            /* Equal (term, epoch) fatal split-brain invariants */
            if (req.tx_phase_a == KONT_FQR_TX_COMMITTED &&
                req.tx_phase_b == KONT_FQR_TX_COMMITTED &&
                req.digests_equal == 0u) {
                assert(v.admitted == 0u);
                assert(v.http_status == KONT_FQR_HTTP_CONFLICT);
                assert(v.outcome == KONT_FQR_REC_QUARANTINE);
                assert(v.quarantine_required == 1u);
            }
            if ((req.tx_phase_a == KONT_FQR_TX_COMMITTED && req.tx_phase_b == KONT_FQR_TX_ABORTED) ||
                (req.tx_phase_a == KONT_FQR_TX_ABORTED && req.tx_phase_b == KONT_FQR_TX_COMMITTED)) {
                assert(v.admitted == 0u);
                assert(v.http_status == KONT_FQR_HTTP_CONFLICT);
                assert(v.outcome == KONT_FQR_REC_QUARANTINE);
                assert(v.quarantine_required == 1u);
            }
            if (req.tx_phase_a == KONT_FQR_TX_PREPARED &&
                req.tx_phase_b == KONT_FQR_TX_PREPARED &&
                req.digests_equal == 0u) {
                assert(v.admitted == 0u);
                assert(v.http_status == KONT_FQR_HTTP_CONFLICT);
                assert(v.outcome == KONT_FQR_REC_QUARANTINE);
                assert(v.quarantine_required == 1u);
            }
        }
    }

    /* 4. Live SSE Stream Transparent Re-Attach symbolic safety & zero-dup/zero-drop */
    {
        kont_fqr_stream_reattach_request_t req;
        req.tenant_domain = nondet_uint() % 4u;
        req.expected_tenant_domain = nondet_uint() % 4u;
        req.seal_verified = nondet_uint() & 1u;
        req.quarantined = nondet_uint() & 1u;
        req.token_term = nondet_uint() % 5u;
        req.current_term = nondet_uint() % 5u;
        req.token_epoch = nondet_uint() % 5u;
        req.current_epoch = nondet_uint() % 5u;
        req.client_last_acked_seq = nondet_uint() % 20u;
        req.server_min_retained_seq = nondet_uint() % 12u;
        req.server_head_seq = nondet_uint() % 20u;

        kont_fqr_stream_reattach_verdict_t v = kont_fqr_validate_stream_reattach(&req);
        assert(v.policy_bits == 0u);

        if (req.tenant_domain == 0u ||
            req.expected_tenant_domain == 0u ||
            req.tenant_domain != req.expected_tenant_domain) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_FORBIDDEN);
        } else if (req.seal_verified == 0u) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_UNPROCESSABLE);
            assert(v.reattach_status == KONT_FQR_REATTACH_BAD_SEAL);
        } else if (req.quarantined != 0u) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_CONFLICT);
            assert(v.reattach_status == KONT_FQR_REATTACH_QUARANTINED);
        } else if (req.token_term == 0u ||
                   req.current_term == 0u ||
                   req.server_min_retained_seq > req.server_head_seq) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_BAD_REQUEST);
        } else if (req.token_term != req.current_term ||
                   req.token_epoch != req.current_epoch) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_CONFLICT);
            assert(v.reattach_status == KONT_FQR_REATTACH_STALE_FENCE);
        } else if (req.client_last_acked_seq > req.server_head_seq ||
                   req.client_last_acked_seq < req.server_min_retained_seq) {
            assert(v.admitted == 0u);
            assert(v.http_status == KONT_FQR_HTTP_CONFLICT);
            assert(v.reattach_status == KONT_FQR_REATTACH_SEQ_CONFLICT);
        } else {
            assert(v.admitted == 1u);
            assert(v.http_status == KONT_FQR_HTTP_OK);
            assert(v.reattach_status == KONT_FQR_REATTACH_GRANTED);
            assert(v.next_chunk_seq == req.client_last_acked_seq + 1u);
            assert(v.next_chunk_seq > req.client_last_acked_seq);
            assert(req.client_last_acked_seq + v.replay_count == req.server_head_seq);
        }
    }

    return 0;
}
