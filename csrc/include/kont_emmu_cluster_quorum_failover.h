/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Single-Source Pure-C11 Contract for ADR-0143:
 * EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
 * Per-Node Circuit Breaker & Idempotent Two-Phase Handoff Orchestration
 * (`Runtime.emmu +cluster-quorum-failover`).
 *
 * Architectural Purity Invariants:
 *   - 100% Pure C11, policy_bits == 0, zero env reads, zero dynamic allocation,
 *     zero OpenSSL/libcrypto dependency (reuses csrc/core/kont_sha256.h).
 *   - Single mathematical source of truth across Plane-1 (C11), Plane-2 (FFI/DI),
 *     Plane-3 (json-proto serving), Lean 4, CBMC, and SysML v2 Strict.
 */

#ifndef KONT_EMMU_CLUSTER_QUORUM_FAILOVER_H
#define KONT_EMMU_CLUSTER_QUORUM_FAILOVER_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Capability bitmask (5 capability bits -> KONT_CQF_CAPS_ALL = 31) */
#define KONT_CQF_CAP_QUORUM_LEASE        (1u << 0)
#define KONT_CQF_CAP_CIRCUIT_BREAKER     (1u << 1)
#define KONT_CQF_CAP_TWO_PHASE_TX        (1u << 2)
#define KONT_CQF_CAP_LOST_ACK_IDEMPOTENT (1u << 3)
#define KONT_CQF_CAP_TX_SHA256_SEAL      (1u << 4)
#define KONT_CQF_CAPS_ALL                31u

#define KONT_CQF_MAX_CLUSTER_NODES       64u
#define KONT_CQF_HEX_LEN                 64u
#define KONT_CQF_SEAL_BUF_LEN            65u

/* Quorum lease status enum */
#define KONT_CQF_LEASE_GRANTED           1u
#define KONT_CQF_LEASE_FENCED            2u
#define KONT_CQF_LEASE_NO_QUORUM         3u
#define KONT_CQF_LEASE_FORBIDDEN         4u
#define KONT_CQF_LEASE_INVALID           5u

/* Per-node circuit breaker states */
#define KONT_CQF_CB_CLOSED               0u
#define KONT_CQF_CB_OPEN                 1u
#define KONT_CQF_CB_HALF_OPEN            2u

/* Per-node circuit breaker events */
#define KONT_CQF_CB_EV_SUCCESS           0u
#define KONT_CQF_CB_EV_FAILURE           1u
#define KONT_CQF_CB_EV_PROBE_TICK        2u

/* Two-phase handoff transaction phases */
#define KONT_CQF_TX_IDLE                 0u
#define KONT_CQF_TX_PREPARED             1u
#define KONT_CQF_TX_COMMITTED            2u
#define KONT_CQF_TX_ABORTED              3u

/* Two-phase handoff transaction actions */
#define KONT_CQF_TX_ACT_PREPARE          1u
#define KONT_CQF_TX_ACT_COMMIT           2u
#define KONT_CQF_TX_ACT_ABORT            3u

/* Fail-closed reason codes */
#define KONT_CQF_OK                         0u
#define KONT_CQF_ERR_TENANT_ZERO            1u
#define KONT_CQF_ERR_INVALID_ARG            2u
#define KONT_CQF_ERR_QUORUM_LOST            3u
#define KONT_CQF_ERR_TERM_STALE             4u
#define KONT_CQF_ERR_SPLIT_BRAIN_CONFLICT   5u
#define KONT_CQF_ERR_CIRCUIT_OPEN           6u
#define KONT_CQF_ERR_HALF_OPEN_BUSY         7u
#define KONT_CQF_ERR_INVALID_TX_TRANSITION  8u
#define KONT_CQF_ERR_DIGEST_CONFLICT        9u
#define KONT_CQF_ERR_TERMINAL_ABORTED      10u
#define KONT_CQF_ERR_SEAL_MISMATCH         11u
#define KONT_CQF_ERR_LEASE_EXPIRED         12u

typedef struct kont_cqf_quorum_result {
    uint32_t admitted;
    uint32_t http_status;
    uint32_t lease_status;
    uint32_t reason_code;
    uint32_t quorum_needed;
    uint32_t policy_bits;
    uint64_t granted_term;
    uint64_t lease_expires_at_ms;
} kont_cqf_quorum_result_t;

typedef struct kont_cqf_cb_result {
    uint32_t allow_traffic;
    uint32_t http_status;
    uint32_t next_state;
    uint32_t next_failures;
    uint32_t next_probe_inflight;
    uint32_t reason_code;
    uint32_t policy_bits;
    uint64_t next_opened_at_ms;
} kont_cqf_cb_result_t;

typedef struct kont_cqf_tx_result {
    uint32_t admitted;
    uint32_t http_status;
    uint32_t next_phase;
    uint32_t idempotent_replay;
    uint32_t reason_code;
    uint32_t policy_bits;
} kont_cqf_tx_result_t;

/* Pure integer majority threshold: floor(N / 2) + 1 (0 if N == 0). */
static inline uint32_t kont_cqf_majority_quorum(uint32_t cluster_size) {
    if (cluster_size == 0u) {
        return 0u;
    }
#ifdef MUTANT_CQF_WEAK_QUORUM_HALF
    return cluster_size / 2u;
#else
    return (cluster_size / 2u) + 1u;
#endif
}

/* Overflow-safe saturating addition for millisecond timestamps. */
static inline uint64_t kont_cqf_sat_add_u64(uint64_t a, uint64_t b) {
    if (UINT64_MAX - a < b) {
        return UINT64_MAX;
    }
    return a + b;
}

/* Majority Quorum Lease Arbitration:
 * Enforces zero-tenant 403, bounded cluster/vote integrity 400, higher-term
 * split-brain conflict 409, monotone term > current_term 409, and strict
 * majority votes_granted >= floor(N/2) + 1 (503 if quorum lost).
 */
static inline kont_cqf_quorum_result_t kont_cqf_evaluate_quorum_lease(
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

    kont_cqf_quorum_result_t out;
    out.admitted = 0u;
    out.http_status = 500u;
    out.lease_status = KONT_CQF_LEASE_INVALID;
    out.reason_code = KONT_CQF_ERR_INVALID_ARG;
    out.quorum_needed = 0u;
    out.policy_bits = 0u;
    out.granted_term = current_term;
    out.lease_expires_at_ms = 0u;

#ifndef MUTANT_CQF_ALLOW_ZERO_TENANT_LEASE
    if (tenant_domain == 0u) {
        out.http_status = 403u;
        out.lease_status = KONT_CQF_LEASE_FORBIDDEN;
        out.reason_code = KONT_CQF_ERR_TENANT_ZERO;
        return out;
    }
#endif

    if (cluster_size == 0u || cluster_size > KONT_CQF_MAX_CLUSTER_NODES ||
        candidate_node_hash == 0u || lease_ttl_ms == 0u) {
        out.http_status = 400u;
        out.lease_status = KONT_CQF_LEASE_INVALID;
        out.reason_code = KONT_CQF_ERR_INVALID_ARG;
        return out;
    }

#ifndef MUTANT_CQF_SKIP_VOTE_SUM_CHECK
    if (votes_granted > cluster_size || conflicting_votes > cluster_size ||
        votes_granted + conflicting_votes > cluster_size) {
        out.http_status = 400u;
        out.lease_status = KONT_CQF_LEASE_INVALID;
        out.reason_code = KONT_CQF_ERR_INVALID_ARG;
        return out;
    }
#endif

    out.quorum_needed = kont_cqf_majority_quorum(cluster_size);

#ifndef MUTANT_CQF_IGNORE_HIGHER_TERM_CONFLICT
    if (conflicting_higher_term != 0u) {
        out.http_status = 409u;
        out.lease_status = KONT_CQF_LEASE_FENCED;
        out.reason_code = KONT_CQF_ERR_SPLIT_BRAIN_CONFLICT;
        return out;
    }
#endif

#ifndef MUTANT_CQF_ALLOW_STALE_OR_EQUAL_TERM
    if (proposed_term <= current_term) {
        out.http_status = 409u;
        out.lease_status = KONT_CQF_LEASE_FENCED;
        out.reason_code = KONT_CQF_ERR_TERM_STALE;
        return out;
    }
#endif

    if (votes_granted < out.quorum_needed) {
        out.http_status = 503u;
        out.lease_status = KONT_CQF_LEASE_NO_QUORUM;
        out.reason_code = KONT_CQF_ERR_QUORUM_LOST;
        return out;
    }

    out.admitted = 1u;
    out.http_status = 200u;
    out.lease_status = KONT_CQF_LEASE_GRANTED;
    out.reason_code = KONT_CQF_OK;
    out.granted_term = proposed_term;
    out.lease_expires_at_ms = kont_cqf_sat_add_u64(now_ms, lease_ttl_ms);
    return out;
}

/* Per-Node Circuit Breaker FSM:
 * CLOSED(0) -> OPEN(1) on failure_threshold;
 * OPEN(1) -> HALF_OPEN(2) strictly when elapsed >= cooldown_ms on PROBE_TICK;
 * HALF_OPEN(2) enforces single in-flight probe (503 HALF_OPEN_BUSY for extras),
 * recovers to CLOSED on SUCCESS, trips back to OPEN on FAILURE.
 */
static inline kont_cqf_cb_result_t kont_cqf_step_circuit_breaker(
    uint32_t cur_state,
    uint32_t consecutive_failures,
    uint32_t failure_threshold,
    uint64_t opened_at_ms,
    uint64_t cooldown_ms,
    uint64_t now_ms,
    uint32_t half_open_probe_inflight,
    uint32_t event) {

    kont_cqf_cb_result_t out;
    out.allow_traffic = 0u;
    out.http_status = 400u;
    out.next_state = cur_state;
    out.next_failures = consecutive_failures;
    out.next_probe_inflight = half_open_probe_inflight;
    out.reason_code = KONT_CQF_ERR_INVALID_ARG;
    out.policy_bits = 0u;
    out.next_opened_at_ms = opened_at_ms;

    if (cur_state > KONT_CQF_CB_HALF_OPEN || event > KONT_CQF_CB_EV_PROBE_TICK ||
        failure_threshold == 0u || cooldown_ms == 0u) {
        return out;
    }

    if (cur_state == KONT_CQF_CB_CLOSED) {
        if (event == KONT_CQF_CB_EV_SUCCESS) {
            out.allow_traffic = 1u;
            out.http_status = 200u;
            out.next_state = KONT_CQF_CB_CLOSED;
            out.next_failures = 0u;
            out.next_probe_inflight = 0u;
            out.reason_code = KONT_CQF_OK;
            return out;
        }
        if (event == KONT_CQF_CB_EV_FAILURE) {
            uint32_t nf = (consecutive_failures < UINT32_MAX)
                              ? (consecutive_failures + 1u)
                              : UINT32_MAX;
#ifndef MUTANT_CQF_CB_NEVER_TRIP_OPEN
            if (nf >= failure_threshold) {
                out.allow_traffic = 0u;
                out.http_status = 503u;
                out.next_state = KONT_CQF_CB_OPEN;
                out.next_failures = failure_threshold;
                out.next_probe_inflight = 0u;
                out.next_opened_at_ms = now_ms;
                out.reason_code = KONT_CQF_ERR_CIRCUIT_OPEN;
                return out;
            }
#endif
            out.allow_traffic = 1u;
            out.http_status = 200u;
            out.next_state = KONT_CQF_CB_CLOSED;
            out.next_failures = nf;
            out.next_probe_inflight = 0u;
            out.reason_code = KONT_CQF_OK;
            return out;
        }
        /* EV_PROBE_TICK while CLOSED is a healthy no-op */
        out.allow_traffic = 1u;
        out.http_status = 200u;
        out.next_state = KONT_CQF_CB_CLOSED;
        out.next_probe_inflight = 0u;
        out.reason_code = KONT_CQF_OK;
        return out;
    }

    if (cur_state == KONT_CQF_CB_OPEN) {
        uint32_t cooldown_elapsed = 0u;
        if (now_ms >= opened_at_ms && (now_ms - opened_at_ms) >= cooldown_ms) {
            cooldown_elapsed = 1u;
        }
#ifdef MUTANT_CQF_CB_BYPASS_COOLDOWN
        cooldown_elapsed = 1u;
#endif
        if (cooldown_elapsed != 0u && event == KONT_CQF_CB_EV_PROBE_TICK) {
            out.allow_traffic = 1u;
            out.http_status = 200u;
            out.next_state = KONT_CQF_CB_HALF_OPEN;
            out.next_failures = consecutive_failures;
            out.next_probe_inflight = 1u;
            out.next_opened_at_ms = opened_at_ms;
            out.reason_code = KONT_CQF_OK;
            return out;
        }
        out.allow_traffic = 0u;
        out.http_status = 503u;
        out.next_state = KONT_CQF_CB_OPEN;
        out.next_probe_inflight = 0u;
        out.reason_code = KONT_CQF_ERR_CIRCUIT_OPEN;
        return out;
    }

    /* cur_state == KONT_CQF_CB_HALF_OPEN */
    if (event == KONT_CQF_CB_EV_SUCCESS) {
        out.allow_traffic = 1u;
        out.http_status = 200u;
        out.next_state = KONT_CQF_CB_CLOSED;
        out.next_failures = 0u;
        out.next_probe_inflight = 0u;
        out.reason_code = KONT_CQF_OK;
        return out;
    }
    if (event == KONT_CQF_CB_EV_FAILURE) {
        out.allow_traffic = 0u;
        out.http_status = 503u;
        out.next_state = KONT_CQF_CB_OPEN;
        out.next_failures = failure_threshold;
        out.next_probe_inflight = 0u;
        out.next_opened_at_ms = now_ms;
        out.reason_code = KONT_CQF_ERR_CIRCUIT_OPEN;
        return out;
    }
    /* EV_PROBE_TICK while HALF_OPEN */
#ifndef MUTANT_CQF_CB_ALLOW_MULTI_HALF_OPEN_PROBE
    if (half_open_probe_inflight != 0u) {
        out.allow_traffic = 0u;
        out.http_status = 503u;
        out.next_state = KONT_CQF_CB_HALF_OPEN;
        out.next_probe_inflight = 1u;
        out.reason_code = KONT_CQF_ERR_HALF_OPEN_BUSY;
        return out;
    }
#endif
    out.allow_traffic = 1u;
    out.http_status = 200u;
    out.next_state = KONT_CQF_CB_HALF_OPEN;
    out.next_probe_inflight = 1u;
    out.reason_code = KONT_CQF_OK;
    return out;
}

/* Idempotent Two-Phase Handoff Transaction FSM:
 *   IDLE(0) -> PREPARED(1) -> COMMITTED(2) | ABORTED(3).
 * Handles lost-ACK retries idempotently (idempotent_replay=1, HTTP 200) when
 * digest matches, fences digest conflicts / illegal transitions / stale terms
 * with HTTP 409, tampered seals with HTTP 422, expired leases with HTTP 503,
 * and zero tenant with HTTP 403.
 */
static inline kont_cqf_tx_result_t kont_cqf_step_tx_phase(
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

    kont_cqf_tx_result_t out;
    out.admitted = 0u;
    out.http_status = 500u;
    out.next_phase = cur_phase;
    out.idempotent_replay = 0u;
    out.reason_code = KONT_CQF_ERR_INVALID_ARG;
    out.policy_bits = 0u;

    if (tenant_domain == 0u) {
        out.http_status = 403u;
        out.reason_code = KONT_CQF_ERR_TENANT_ZERO;
        return out;
    }
    if (cur_phase > KONT_CQF_TX_ABORTED ||
        action < KONT_CQF_TX_ACT_PREPARE || action > KONT_CQF_TX_ACT_ABORT ||
        (req_digest_hi == 0u && req_digest_lo == 0u)) {
        out.http_status = 400u;
        out.reason_code = KONT_CQF_ERR_INVALID_ARG;
        return out;
    }
#ifndef MUTANT_CQF_TX_SKIP_SEAL_CHECK
    if (seal_valid != 1u) {
        out.http_status = 422u;
        out.reason_code = KONT_CQF_ERR_SEAL_MISMATCH;
        return out;
    }
#endif
#ifndef MUTANT_CQF_TX_ALLOW_STALE_TERM
    if (req_term == 0u || req_term < quorum_term) {
        out.http_status = 409u;
        out.reason_code = KONT_CQF_ERR_TERM_STALE;
        return out;
    }
#endif

    uint32_t digest_matches =
        (stored_digest_hi == req_digest_hi && stored_digest_lo == req_digest_lo) ? 1u : 0u;

    if (cur_phase == KONT_CQF_TX_COMMITTED) {
        if (action == KONT_CQF_TX_ACT_COMMIT) {
#ifndef MUTANT_CQF_TX_ALLOW_DIGEST_CONFLICT
            if (digest_matches == 0u) {
                out.http_status = 409u;
                out.reason_code = KONT_CQF_ERR_DIGEST_CONFLICT;
                return out;
            }
#endif
#ifdef MUTANT_CQF_TX_BREAK_LOST_ACK_IDEMPOTENCY
            out.http_status = 409u;
            out.reason_code = KONT_CQF_ERR_INVALID_TX_TRANSITION;
            return out;
#else
            out.admitted = 1u;
            out.http_status = 200u;
            out.next_phase = KONT_CQF_TX_COMMITTED;
            out.idempotent_replay = 1u;
            out.reason_code = KONT_CQF_OK;
            return out;
#endif
        }
#ifdef MUTANT_CQF_TX_ALLOW_ABORT_AFTER_COMMIT
        if (action == KONT_CQF_TX_ACT_ABORT) {
            out.admitted = 1u;
            out.http_status = 200u;
            out.next_phase = KONT_CQF_TX_ABORTED;
            out.reason_code = KONT_CQF_OK;
            return out;
        }
#endif
        out.http_status = 409u;
        out.reason_code = (digest_matches == 0u)
                              ? KONT_CQF_ERR_DIGEST_CONFLICT
                              : KONT_CQF_ERR_INVALID_TX_TRANSITION;
        return out;
    }

    if (cur_phase == KONT_CQF_TX_ABORTED) {
        if (action == KONT_CQF_TX_ACT_ABORT && digest_matches != 0u) {
            out.admitted = 1u;
            out.http_status = 200u;
            out.next_phase = KONT_CQF_TX_ABORTED;
            out.idempotent_replay = 1u;
            out.reason_code = KONT_CQF_OK;
            return out;
        }
        out.http_status = 409u;
        out.reason_code = KONT_CQF_ERR_TERMINAL_ABORTED;
        return out;
    }

#ifndef MUTANT_CQF_TX_IGNORE_EXPIRED_LEASE
    if (lease_valid != 1u) {
        out.http_status = 503u;
        out.reason_code = KONT_CQF_ERR_LEASE_EXPIRED;
        return out;
    }
#endif

    if (cur_phase == KONT_CQF_TX_IDLE) {
        if (action == KONT_CQF_TX_ACT_PREPARE) {
            out.admitted = 1u;
            out.http_status = 200u;
            out.next_phase = KONT_CQF_TX_PREPARED;
            out.reason_code = KONT_CQF_OK;
            return out;
        }
        if (action == KONT_CQF_TX_ACT_ABORT) {
            out.admitted = 1u;
            out.http_status = 200u;
            out.next_phase = KONT_CQF_TX_ABORTED;
            out.reason_code = KONT_CQF_OK;
            return out;
        }
#ifdef MUTANT_CQF_TX_ALLOW_DIRECT_COMMIT_FROM_IDLE
        out.admitted = 1u;
        out.http_status = 200u;
        out.next_phase = KONT_CQF_TX_COMMITTED;
        out.reason_code = KONT_CQF_OK;
        return out;
#else
        out.http_status = 409u;
        out.reason_code = KONT_CQF_ERR_INVALID_TX_TRANSITION;
        return out;
#endif
    }

    /* cur_phase == KONT_CQF_TX_PREPARED */
#ifndef MUTANT_CQF_TX_ALLOW_DIGEST_CONFLICT
    if (digest_matches == 0u) {
        out.http_status = 409u;
        out.reason_code = KONT_CQF_ERR_DIGEST_CONFLICT;
        return out;
    }
#endif
    if (action == KONT_CQF_TX_ACT_PREPARE) {
        out.admitted = 1u;
        out.http_status = 200u;
        out.next_phase = KONT_CQF_TX_PREPARED;
        out.idempotent_replay = 1u;
        out.reason_code = KONT_CQF_OK;
        return out;
    }
    if (action == KONT_CQF_TX_ACT_COMMIT) {
        out.admitted = 1u;
        out.http_status = 200u;
        out.next_phase = KONT_CQF_TX_COMMITTED;
        out.reason_code = KONT_CQF_OK;
        return out;
    }
    /* action == KONT_CQF_TX_ACT_ABORT */
    out.admitted = 1u;
    out.http_status = 200u;
    out.next_phase = KONT_CQF_TX_ABORTED;
    out.reason_code = KONT_CQF_OK;
    return out;
}

/* Substrate functions implemented in csrc/core/substrate_cluster_quorum_failover.c */
uint32_t kont_cqf_capabilities_mask(void);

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
    size_t out_hex_cap);

int32_t kont_cqf_verify_tx_seal(
    uint64_t tenant_domain,
    uint64_t session_hash,
    uint64_t source_node_hash,
    uint64_t target_node_hash,
    uint64_t quorum_term,
    uint64_t tx_digest_hi,
    uint64_t tx_digest_lo,
    uint32_t action,
    const char *candidate_hex);

/* Packed FFI helpers (bit-exact across 64-bit platforms) */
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
    uint64_t lease_ttl_ms);

int64_t kont_cqf_circuit_breaker_packed(
    uint32_t cur_state,
    uint32_t consecutive_failures,
    uint32_t failure_threshold,
    uint64_t opened_at_ms,
    uint64_t cooldown_ms,
    uint64_t now_ms,
    uint32_t half_open_probe_inflight,
    uint32_t event);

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
    uint64_t req_term);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_CLUSTER_QUORUM_FAILOVER_H */
