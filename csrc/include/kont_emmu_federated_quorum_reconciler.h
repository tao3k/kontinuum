/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Single-Source Pure-C11 Contract for ADR-0145:
 * EMMU Distributed json-proto Multi-Session Batch Quorum Evacuation,
 * Post-Partition Split-Brain Reconciliation & Live SSE Stream Transparent Re-Attach
 * (Runtime.emmu +federated-quorum-reconciler).
 *
 * Strict separation of Gerbil-Scheme and C frameworks:
 *   - policy_bits == 0 (pure deterministic validation & math, zero policy flags)
 *   - zero runtime environment-variable queries
 *   - zero external crypto library linkage (reuses csrc/core/kont_sha256.h)
 *   - zero heap allocation; strictly bounded O(1) loops and integer arithmetic
 */

#ifndef KONT_EMMU_FEDERATED_QUORUM_RECONCILER_H
#define KONT_EMMU_FEDERATED_QUORUM_RECONCILER_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * Capability Bitmask & Bounds Constants
 * ========================================================================= */

#define KONT_FQR_CAP_BATCH_EVACUATE        (1u << 0)
#define KONT_FQR_CAP_SPLIT_BRAIN_RECONCILE (1u << 1)
#define KONT_FQR_CAP_STREAM_REATTACH       (1u << 2)
#define KONT_FQR_CAP_FIPS_REATTACH_SEAL    (1u << 3)
#define KONT_FQR_CAP_QUARANTINE_FENCE      (1u << 4)
#define KONT_FQR_CAPS_ALL                  0x1Fu

#define KONT_FQR_MAX_BATCH_SESSIONS        64u
#define KONT_FQR_MAX_PEERS                 16u
#define KONT_FQR_MAX_PER_PEER              64u
#define KONT_FQR_MAX_CHUNK_SEQ             0x3FFFFFFFu

/* Two-phase handoff phase mirror (matches ADR-0143 KONT_CQF_TX_*) */
#define KONT_FQR_TX_IDLE                   0u
#define KONT_FQR_TX_PREPARED               1u
#define KONT_FQR_TX_COMMITTED              2u
#define KONT_FQR_TX_ABORTED                3u

/* Batch evacuation statuses */
#define KONT_FQR_EVAC_PLANNED              0u
#define KONT_FQR_EVAC_PARTIAL              1u
#define KONT_FQR_EVAC_DEFERRED_NONE        2u
#define KONT_FQR_EVAC_REJECTED             3u

/* Split-brain reconciliation outcomes */
#define KONT_FQR_REC_SELECT_A              0u
#define KONT_FQR_REC_SELECT_B              1u
#define KONT_FQR_REC_CONVERGED             2u
#define KONT_FQR_REC_QUARANTINE            3u
#define KONT_FQR_REC_REJECTED              4u

/* Live SSE stream re-attach statuses */
#define KONT_FQR_REATTACH_GRANTED          0u
#define KONT_FQR_REATTACH_STALE_FENCE      1u
#define KONT_FQR_REATTACH_SEQ_CONFLICT     2u
#define KONT_FQR_REATTACH_BAD_SEAL         3u
#define KONT_FQR_REATTACH_QUARANTINED      4u
#define KONT_FQR_REATTACH_REJECTED         5u

/* HTTP status mirrors */
#define KONT_FQR_HTTP_OK                   200u
#define KONT_FQR_HTTP_BAD_REQUEST          400u
#define KONT_FQR_HTTP_FORBIDDEN            403u
#define KONT_FQR_HTTP_CONFLICT             409u
#define KONT_FQR_HTTP_UNPROCESSABLE        422u
#define KONT_FQR_HTTP_UNAVAILABLE          503u

/* =========================================================================
 * Request & Verdict Structs (policy_bits == 0)
 * ========================================================================= */

typedef struct {
    uint32_t tenant_domain;
    uint32_t requested_sessions;
    uint32_t total_peers;
    uint32_t healthy_peers;
    uint32_t draining_peers;
    uint32_t open_circuit_peers;
    uint32_t max_sessions_per_peer;
    uint32_t source_draining;
} kont_fqr_batch_evac_request_t;

typedef struct {
    uint32_t admitted;
    uint32_t http_status;
    uint32_t evac_status;
    uint32_t assigned_sessions;
    uint32_t deferred_sessions;
    uint32_t per_peer_ceiling;
    uint32_t policy_bits;
} kont_fqr_batch_evac_verdict_t;

typedef struct {
    uint32_t tenant_domain;
    uint32_t term_a;
    uint32_t epoch_a;
    uint32_t tx_phase_a;
    uint32_t term_b;
    uint32_t epoch_b;
    uint32_t tx_phase_b;
    uint32_t digests_equal;
} kont_fqr_split_brain_request_t;

typedef struct {
    uint32_t admitted;
    uint32_t http_status;
    uint32_t outcome;
    uint32_t winner_term;
    uint32_t winner_epoch;
    uint32_t quarantine_required;
    uint32_t policy_bits;
} kont_fqr_split_brain_verdict_t;

typedef struct {
    uint32_t tenant_domain;
    uint32_t expected_tenant_domain;
    uint32_t seal_verified;
    uint32_t quarantined;
    uint32_t token_term;
    uint32_t current_term;
    uint32_t token_epoch;
    uint32_t current_epoch;
    uint32_t client_last_acked_seq;
    uint32_t server_min_retained_seq;
    uint32_t server_head_seq;
} kont_fqr_stream_reattach_request_t;

typedef struct {
    uint32_t admitted;
    uint32_t http_status;
    uint32_t reattach_status;
    uint32_t next_chunk_seq;
    uint32_t replay_count;
    uint32_t policy_bits;
} kont_fqr_stream_reattach_verdict_t;

/* =========================================================================
 * 1. Bounded Multi-Session Batch Quorum Evacuation Planner
 * ========================================================================= */

static inline kont_fqr_batch_evac_verdict_t
kont_fqr_plan_batch_evacuation(const kont_fqr_batch_evac_request_t *req)
{
    kont_fqr_batch_evac_verdict_t v;
    v.admitted = 0u;
    v.http_status = KONT_FQR_HTTP_BAD_REQUEST;
    v.evac_status = KONT_FQR_EVAC_REJECTED;
    v.assigned_sessions = 0u;
    v.deferred_sessions = 0u;
    v.per_peer_ceiling = 0u;
    v.policy_bits = 0u;

    if (req == NULL) {
        return v;
    }

#ifndef MUTANT_FQR_ALLOW_ZERO_TENANT_EVAC
    if (req->tenant_domain == 0u) {
        v.http_status = KONT_FQR_HTTP_FORBIDDEN;
        return v;
    }
#endif

#ifndef MUTANT_FQR_SKIP_BATCH_BOUNDS
    if (req->requested_sessions == 0u ||
        req->requested_sessions > KONT_FQR_MAX_BATCH_SESSIONS) {
        v.http_status = KONT_FQR_HTTP_BAD_REQUEST;
        return v;
    }
#endif

    if (req->total_peers == 0u ||
        req->total_peers > KONT_FQR_MAX_PEERS ||
        req->max_sessions_per_peer == 0u ||
        req->max_sessions_per_peer > KONT_FQR_MAX_PER_PEER) {
        v.http_status = KONT_FQR_HTTP_BAD_REQUEST;
        return v;
    }

#ifndef MUTANT_FQR_SKIP_PEER_ACCOUNTING
    if (req->healthy_peers > req->total_peers ||
        req->draining_peers > req->total_peers ||
        req->open_circuit_peers > req->total_peers ||
        (req->healthy_peers + req->draining_peers + req->open_circuit_peers) > req->total_peers) {
        v.http_status = KONT_FQR_HTTP_BAD_REQUEST;
        return v;
    }
#endif

#ifdef MUTANT_FQR_ALLOW_ZERO_HEALTHY_PEERS
    if (req->healthy_peers == 0u) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.evac_status = KONT_FQR_EVAC_PLANNED;
        v.assigned_sessions = req->requested_sessions;
        v.deferred_sessions = 0u;
        v.per_peer_ceiling = req->requested_sessions;
        return v;
    }
#else
    if (req->healthy_peers == 0u) {
        v.http_status = KONT_FQR_HTTP_UNAVAILABLE;
        v.evac_status = KONT_FQR_EVAC_DEFERRED_NONE;
        v.deferred_sessions = req->requested_sessions;
        return v;
    }
#endif

    {
        uint32_t total_capacity = req->healthy_peers * req->max_sessions_per_peer;
        uint32_t assigned = req->requested_sessions;
        uint32_t deferred = 0u;
        uint32_t per_peer_ceil = 0u;

#ifdef MUTANT_FQR_OVERCOMMIT_CAPACITY
        assigned = req->requested_sessions;
        deferred = 0u;
#else
        if (assigned > total_capacity) {
            assigned = total_capacity;
        }
        deferred = req->requested_sessions - assigned;
#endif

#ifdef MUTANT_FQR_DROP_DEFERRED_ACCOUNTING
        deferred = 0u;
#endif

        if (assigned == 0u) {
            v.http_status = KONT_FQR_HTTP_UNAVAILABLE;
            v.evac_status = KONT_FQR_EVAC_DEFERRED_NONE;
            v.assigned_sessions = 0u;
            v.deferred_sessions = req->requested_sessions;
            return v;
        }

        per_peer_ceil = (assigned + req->healthy_peers - 1u) / req->healthy_peers;
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.evac_status = (deferred == 0u) ? KONT_FQR_EVAC_PLANNED : KONT_FQR_EVAC_PARTIAL;
        v.assigned_sessions = assigned;
        v.deferred_sessions = deferred;
        v.per_peer_ceiling = per_peer_ceil;
        return v;
    }
}

/* =========================================================================
 * 2. Post-Partition Split-Brain Reconciliation
 * ========================================================================= */

static inline kont_fqr_split_brain_verdict_t
kont_fqr_reconcile_split_brain(const kont_fqr_split_brain_request_t *req)
{
    kont_fqr_split_brain_verdict_t v;
    v.admitted = 0u;
    v.http_status = KONT_FQR_HTTP_BAD_REQUEST;
    v.outcome = KONT_FQR_REC_REJECTED;
    v.winner_term = 0u;
    v.winner_epoch = 0u;
    v.quarantine_required = 0u;
    v.policy_bits = 0u;

    if (req == NULL) {
        return v;
    }

#ifndef MUTANT_FQR_ALLOW_ZERO_TENANT_RECONCILE
    if (req->tenant_domain == 0u) {
        v.http_status = KONT_FQR_HTTP_FORBIDDEN;
        return v;
    }
#endif

    if (req->tx_phase_a > KONT_FQR_TX_ABORTED ||
        req->tx_phase_b > KONT_FQR_TX_ABORTED ||
        (req->term_a == 0u && req->term_b == 0u)) {
        v.http_status = KONT_FQR_HTTP_BAD_REQUEST;
        return v;
    }

    /* Rule 1: Strictly higher quorum term dominates. */
#ifdef MUTANT_FQR_INVERT_TERM_PRECEDENCE
    if (req->term_a < req->term_b) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_A;
        v.winner_term = req->term_a;
        v.winner_epoch = req->epoch_a;
        return v;
    }
    if (req->term_b < req->term_a) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_B;
        v.winner_term = req->term_b;
        v.winner_epoch = req->epoch_b;
        return v;
    }
#else
    if (req->term_a > req->term_b) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_A;
        v.winner_term = req->term_a;
        v.winner_epoch = req->epoch_a;
        return v;
    }
    if (req->term_b > req->term_a) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_B;
        v.winner_term = req->term_b;
        v.winner_epoch = req->epoch_b;
        return v;
    }
#endif

    /* Rule 2: Equal term -> strictly higher fencing epoch dominates. */
#ifndef MUTANT_FQR_IGNORE_EPOCH_TIEBREAK
    if (req->epoch_a > req->epoch_b) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_A;
        v.winner_term = req->term_a;
        v.winner_epoch = req->epoch_a;
        return v;
    }
    if (req->epoch_b > req->epoch_a) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_B;
        v.winner_term = req->term_b;
        v.winner_epoch = req->epoch_b;
        return v;
    }
#endif

    /* Rule 3: Equal (term, epoch) -> examine 2PC phase & digest agreement. */
    v.winner_term = req->term_a;
    v.winner_epoch = req->epoch_a;

    if (req->tx_phase_a == KONT_FQR_TX_COMMITTED &&
        req->tx_phase_b == KONT_FQR_TX_COMMITTED) {
        if (req->digests_equal != 0u) {
            v.admitted = 1u;
            v.http_status = KONT_FQR_HTTP_OK;
            v.outcome = KONT_FQR_REC_CONVERGED;
            return v;
        }
#ifdef MUTANT_FQR_SKIP_DUAL_COMMIT_QUARANTINE
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_A;
        return v;
#else
        v.admitted = 0u;
        v.http_status = KONT_FQR_HTTP_CONFLICT;
        v.outcome = KONT_FQR_REC_QUARANTINE;
        v.quarantine_required = 1u;
        return v;
#endif
    }

    /* Commit vs Abort at identical (term, epoch) is always fatal split-brain. */
    if ((req->tx_phase_a == KONT_FQR_TX_COMMITTED &&
         req->tx_phase_b == KONT_FQR_TX_ABORTED) ||
        (req->tx_phase_a == KONT_FQR_TX_ABORTED &&
         req->tx_phase_b == KONT_FQR_TX_COMMITTED)) {
#ifdef MUTANT_FQR_ALLOW_COMMIT_ABORT_SPLIT
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = (req->tx_phase_a == KONT_FQR_TX_COMMITTED)
            ? KONT_FQR_REC_SELECT_A
            : KONT_FQR_REC_SELECT_B;
        return v;
#else
        v.admitted = 0u;
        v.http_status = KONT_FQR_HTTP_CONFLICT;
        v.outcome = KONT_FQR_REC_QUARANTINE;
        v.quarantine_required = 1u;
        return v;
#endif
    }

    /* Commit vs Prepared/Idle at identical (term, epoch). */
    if (req->tx_phase_a == KONT_FQR_TX_COMMITTED) {
        if (req->tx_phase_b == KONT_FQR_TX_IDLE || req->digests_equal != 0u) {
            v.admitted = 1u;
            v.http_status = KONT_FQR_HTTP_OK;
            v.outcome = KONT_FQR_REC_SELECT_A;
            return v;
        }
        v.admitted = 0u;
        v.http_status = KONT_FQR_HTTP_CONFLICT;
        v.outcome = KONT_FQR_REC_QUARANTINE;
        v.quarantine_required = 1u;
        return v;
    }
    if (req->tx_phase_b == KONT_FQR_TX_COMMITTED) {
        if (req->tx_phase_a == KONT_FQR_TX_IDLE || req->digests_equal != 0u) {
            v.admitted = 1u;
            v.http_status = KONT_FQR_HTTP_OK;
            v.outcome = KONT_FQR_REC_SELECT_B;
            return v;
        }
        v.admitted = 0u;
        v.http_status = KONT_FQR_HTTP_CONFLICT;
        v.outcome = KONT_FQR_REC_QUARANTINE;
        v.quarantine_required = 1u;
        return v;
    }

    /* Both Prepared at identical (term, epoch). */
    if (req->tx_phase_a == KONT_FQR_TX_PREPARED &&
        req->tx_phase_b == KONT_FQR_TX_PREPARED) {
        if (req->digests_equal != 0u) {
            v.admitted = 1u;
            v.http_status = KONT_FQR_HTTP_OK;
            v.outcome = KONT_FQR_REC_CONVERGED;
            return v;
        }
#ifdef MUTANT_FQR_SKIP_PREPARED_DIGEST_QUARANTINE
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_A;
        return v;
#else
        v.admitted = 0u;
        v.http_status = KONT_FQR_HTTP_CONFLICT;
        v.outcome = KONT_FQR_REC_QUARANTINE;
        v.quarantine_required = 1u;
        return v;
#endif
    }

    /* Abort vs Prepared/Idle at identical (term, epoch) -> Abort fences safely. */
    if (req->tx_phase_a == KONT_FQR_TX_ABORTED &&
        req->tx_phase_b == KONT_FQR_TX_ABORTED) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_CONVERGED;
        return v;
    }
    if (req->tx_phase_a == KONT_FQR_TX_ABORTED) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_A;
        return v;
    }
    if (req->tx_phase_b == KONT_FQR_TX_ABORTED) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_B;
        return v;
    }

    /* Prepared vs Idle -> Prepared dominates; Idle vs Idle -> Converged. */
    if (req->tx_phase_a == KONT_FQR_TX_PREPARED) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_A;
        return v;
    }
    if (req->tx_phase_b == KONT_FQR_TX_PREPARED) {
        v.admitted = 1u;
        v.http_status = KONT_FQR_HTTP_OK;
        v.outcome = KONT_FQR_REC_SELECT_B;
        return v;
    }

    v.admitted = 1u;
    v.http_status = KONT_FQR_HTTP_OK;
    v.outcome = KONT_FQR_REC_CONVERGED;
    return v;
}

/* =========================================================================
 * 3. Live SSE Stream Transparent Re-Attach Resume Token Validation
 * ========================================================================= */

static inline kont_fqr_stream_reattach_verdict_t
kont_fqr_validate_stream_reattach(const kont_fqr_stream_reattach_request_t *req)
{
    kont_fqr_stream_reattach_verdict_t v;
    v.admitted = 0u;
    v.http_status = KONT_FQR_HTTP_BAD_REQUEST;
    v.reattach_status = KONT_FQR_REATTACH_REJECTED;
    v.next_chunk_seq = 0u;
    v.replay_count = 0u;
    v.policy_bits = 0u;

    if (req == NULL) {
        return v;
    }

#ifndef MUTANT_FQR_ALLOW_TENANT_MISMATCH_REATTACH
    if (req->tenant_domain == 0u ||
        req->expected_tenant_domain == 0u ||
        req->tenant_domain != req->expected_tenant_domain) {
        v.http_status = KONT_FQR_HTTP_FORBIDDEN;
        return v;
    }
#endif

#ifndef MUTANT_FQR_ALLOW_TAMPERED_REATTACH_SEAL
    if (req->seal_verified == 0u) {
        v.http_status = KONT_FQR_HTTP_UNPROCESSABLE;
        v.reattach_status = KONT_FQR_REATTACH_BAD_SEAL;
        return v;
    }
#endif

#ifndef MUTANT_FQR_BYPASS_QUARANTINE_REATTACH
    if (req->quarantined != 0u) {
        v.http_status = KONT_FQR_HTTP_CONFLICT;
        v.reattach_status = KONT_FQR_REATTACH_QUARANTINED;
        return v;
    }
#endif

    if (req->token_term == 0u ||
        req->current_term == 0u ||
        req->server_head_seq > KONT_FQR_MAX_CHUNK_SEQ ||
        req->server_min_retained_seq > req->server_head_seq) {
        v.http_status = KONT_FQR_HTTP_BAD_REQUEST;
        return v;
    }

#ifndef MUTANT_FQR_ALLOW_STALE_FENCE_REATTACH
    if (req->token_term != req->current_term ||
        req->token_epoch != req->current_epoch) {
        v.http_status = KONT_FQR_HTTP_CONFLICT;
        v.reattach_status = KONT_FQR_REATTACH_STALE_FENCE;
        return v;
    }
#endif

#ifndef MUTANT_FQR_ALLOW_SEQ_GAP_OR_FUTURE
    if (req->client_last_acked_seq > req->server_head_seq ||
        req->client_last_acked_seq < req->server_min_retained_seq) {
        v.http_status = KONT_FQR_HTTP_CONFLICT;
        v.reattach_status = KONT_FQR_REATTACH_SEQ_CONFLICT;
        return v;
    }
#endif

    v.admitted = 1u;
    v.http_status = KONT_FQR_HTTP_OK;
    v.reattach_status = KONT_FQR_REATTACH_GRANTED;
#ifdef MUTANT_FQR_DUPLICATE_LAST_CHUNK
    v.next_chunk_seq = req->client_last_acked_seq;
#else
    v.next_chunk_seq = req->client_last_acked_seq + 1u;
#endif
    v.replay_count = req->server_head_seq - req->client_last_acked_seq;
    return v;
}

/* =========================================================================
 * External Substrate API (implemented in substrate_federated_quorum_reconciler.c)
 * ========================================================================= */

uint32_t kont_fqr_capabilities_mask(void);

int kont_fqr_compute_reattach_seal(
    uint32_t tenant_domain,
    const char *session_id,
    size_t session_id_len,
    const char *target_node_id,
    size_t target_node_id_len,
    uint32_t quorum_term,
    uint32_t fencing_epoch,
    uint32_t last_acked_seq,
    char *out_hex_65);

int kont_fqr_verify_reattach_seal(
    uint32_t tenant_domain,
    const char *session_id,
    size_t session_id_len,
    const char *target_node_id,
    size_t target_node_id_len,
    uint32_t quorum_term,
    uint32_t fencing_epoch,
    uint32_t last_acked_seq,
    const char *presented_hex,
    size_t presented_hex_len);

uint64_t kont_fqr_plan_batch_evac_packed(
    uint32_t tenant_domain,
    uint32_t requested_sessions,
    uint32_t total_peers,
    uint32_t healthy_peers,
    uint32_t draining_peers,
    uint32_t open_circuit_peers,
    uint32_t max_sessions_per_peer,
    uint32_t source_draining);

uint64_t kont_fqr_reconcile_split_brain_packed(
    uint32_t tenant_domain,
    uint32_t term_a,
    uint32_t epoch_a,
    uint32_t tx_phase_a,
    uint32_t term_b,
    uint32_t epoch_b,
    uint32_t tx_phase_b,
    uint32_t digests_equal);

uint64_t kont_fqr_validate_stream_reattach_packed(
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
    uint32_t server_head_seq);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_FEDERATED_QUORUM_RECONCILER_H */
