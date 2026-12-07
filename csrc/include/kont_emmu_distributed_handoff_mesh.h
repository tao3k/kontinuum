/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Plane-1 Single-Source Pure-C11 Contract for ADR-0141:
 * EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
 * Epoch Fencing, Bounded Hop-Loop Prevention & Deterministic Failover Target
 * Selection (`Runtime.emmu +distributed-handoff-mesh`).
 *
 * Extreme Separation of Gerbil-Scheme and C Frameworks invariants:
 *   - policy_bits == 0: C owns ONLY pure deterministic arithmetic, fixed-point
 *     failover scoring, FIPS 180-4 SHA-256 domain-separated envelope sealing
 *     (reusing csrc/core/kont_sha256.h, zero OpenSSL/libcrypto), constant-time
 *     digest verification, and strict fail-closed fencing gates.
 *   - Zero environment-variable reads, zero heap allocation, zero global
 *     mutable state, zero hardcoded model names or layer counts.
 */

#ifndef KONT_EMMU_DISTRIBUTED_HANDOFF_MESH_H
#define KONT_EMMU_DISTRIBUTED_HANDOFF_MESH_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Hardware capability bitmask for Distributed Handoff Mesh (`KONT_DHM_CAPS_ALL = 31`). */
#define KONT_DHM_CAP_EXPORT_PLAN       (1u << 0)
#define KONT_DHM_CAP_FENCED_ACCEPT     (1u << 1)
#define KONT_DHM_CAP_SHA256_ENVELOPE   (1u << 2)
#define KONT_DHM_CAP_FAILOVER_SELECT   (1u << 3)
#define KONT_DHM_CAP_HOP_LOOP_GUARD    (1u << 4)
#define KONT_DHM_CAPS_ALL \
    (KONT_DHM_CAP_EXPORT_PLAN | KONT_DHM_CAP_FENCED_ACCEPT | \
     KONT_DHM_CAP_SHA256_ENVELOPE | KONT_DHM_CAP_FAILOVER_SELECT | \
     KONT_DHM_CAP_HOP_LOOP_GUARD)

#define KONT_DHM_POLICY_BITS_ZERO      0u
#define KONT_DHM_SEAL_HEX_LEN          64u
#define KONT_DHM_SEAL_BUF_LEN          65u
#define KONT_DHM_DEFAULT_MAX_HOPS      4u
#define KONT_DHM_ABSOLUTE_MAX_HOPS     16u
#define KONT_DHM_MILLI_UNIT            1000u

/* Handoff phase codes. */
#define KONT_DHM_PHASE_REJECTED        0u
#define KONT_DHM_PHASE_EXPORTED        1u
#define KONT_DHM_PHASE_ACCEPTED        2u
#define KONT_DHM_PHASE_PEER_SELECTED   3u

/* Deterministic fail-closed rejection reason codes. */
#define KONT_DHM_REASON_OK                 0u
#define KONT_DHM_REASON_INVALID_TENANT     1u
#define KONT_DHM_REASON_INVALID_NODE       2u
#define KONT_DHM_REASON_SELF_HANDOFF       3u
#define KONT_DHM_REASON_NOT_OWNED          4u
#define KONT_DHM_REASON_INVALID_EPOCH      5u
#define KONT_DHM_REASON_STALE_EPOCH        6u
#define KONT_DHM_REASON_EPOCH_OVERFLOW     7u
#define KONT_DHM_REASON_HOP_LOOP           8u
#define KONT_DHM_REASON_SEAL_TAMPERED      9u
#define KONT_DHM_REASON_TICKET_INVALID     10u
#define KONT_DHM_REASON_TARGET_UNAVAILABLE 11u
#define KONT_DHM_REASON_QUOTA_EXCEEDED     12u
#define KONT_DHM_REASON_NO_HEALTHY_PEER    13u

/* Input for planning a draining/active session handoff export on Node-A. */
typedef struct {
    uint32_t tenant_domain;        /* Required > 0 (F12 u32 tenant seal). */
    uint32_t source_node_hash;     /* Required > 0. */
    uint32_t target_node_hash;     /* Required > 0 and != source_node_hash. */
    uint32_t source_epoch;         /* Required >= 1 and < UINT32_MAX. */
    uint32_t hop_count;            /* Prior hops already traversed. */
    uint32_t max_handoff_hops;     /* Clamped to [1, KONT_DHM_ABSOLUTE_MAX_HOPS]. */
    uint32_t session_owned;        /* 1 iff source node currently owns session. */
    uint32_t source_draining;      /* 1 if source is draining (ALLOWED — anti-deadlock!). */
    uint32_t checkpoint_count;     /* Number of durable checkpoints bound to session. */
} kont_dhm_export_input_t;

/* Output for handoff export planning. */
typedef struct {
    uint32_t admitted;             /* 1 iff export allowed; 0 otherwise. */
    uint32_t http_status;          /* 200 | 400 | 403 | 404 | 409 | 508. */
    uint32_t phase_code;           /* KONT_DHM_PHASE_EXPORTED | KONT_DHM_PHASE_REJECTED. */
    uint32_t reason_code;          /* KONT_DHM_REASON_*. */
    uint32_t target_epoch;         /* source_epoch + 1 when admitted; 0 otherwise. */
    uint32_t next_hop_count;       /* hop_count + 1 when admitted; 0 otherwise. */
    uint32_t export_during_drain;  /* 1 iff admitted while source_draining == 1. */
    uint32_t policy_bits;          /* Always 0. */
} kont_dhm_export_decision_t;

/* Input for anti-split-brain fenced handoff accept on Node-B. */
typedef struct {
    uint32_t tenant_domain;        /* Required > 0. */
    uint32_t source_node_hash;     /* Required > 0. */
    uint32_t target_node_hash;     /* Required > 0 and != source_node_hash. */
    uint32_t source_epoch;         /* Required >= 1. */
    uint32_t incoming_epoch;       /* Required == source_epoch + 1 and > local_epoch. */
    uint32_t local_epoch;          /* Last fenced epoch observed on target node (0 if new). */
    uint32_t hop_count;            /* Incoming hop count (must be in [1, max_handoff_hops]). */
    uint32_t max_handoff_hops;     /* Clamped to [1, KONT_DHM_ABSOLUTE_MAX_HOPS]. */
    uint32_t envelope_seal_valid;  /* 1 iff constant-time FIPS 180-4 SHA-256 seal matched. */
    uint32_t ticket_seal_valid;    /* 1 iff ADR-0133 72B SHA-256 handoff ticket matched. */
    uint32_t target_ready;         /* 1 iff target node is ready. */
    uint32_t target_draining;      /* 0 iff target node is NOT draining. */
    uint32_t tenant_quota_ok;      /* 1 iff target node ADR-0134 tenant quota admits session. */
} kont_dhm_accept_input_t;

/* Output for fenced handoff accept on Node-B. */
typedef struct {
    uint32_t admitted;             /* 1 iff accepted; 0 otherwise. */
    uint32_t http_status;          /* 200 | 400 | 403 | 409 | 422 | 429 | 503 | 508. */
    uint32_t phase_code;           /* KONT_DHM_PHASE_ACCEPTED | KONT_DHM_PHASE_REJECTED. */
    uint32_t reason_code;          /* KONT_DHM_REASON_*. */
    uint32_t new_local_epoch;      /* incoming_epoch when admitted; local_epoch otherwise. */
    uint32_t ownership_transferred;/* 1 iff admitted; 0 otherwise. */
    uint32_t policy_bits;          /* Always 0. */
} kont_dhm_accept_decision_t;

/* Candidate peer descriptor for deterministic failover target selection. */
typedef struct {
    uint32_t peer_node_hash;       /* Non-zero peer identifier hash. */
    uint32_t peer_ready;           /* 1 iff ready. */
    uint32_t peer_draining;        /* 1 iff draining (excluded). */
    uint32_t peer_quota_ok;        /* 1 iff tenant quota has headroom (else excluded). */
    uint32_t headroom_milli;       /* Available UMA/session headroom in [0, 1000]. */
    uint32_t load_milli;           /* Active load pressure in [0, 1000]. */
} kont_dhm_peer_candidate_t;

/* Output for deterministic failover target selection. */
typedef struct {
    uint32_t selected;             /* 1 iff a healthy target peer was selected; 0 -> 503. */
    uint32_t http_status;          /* 200 | 403 | 503. */
    uint32_t phase_code;           /* KONT_DHM_PHASE_PEER_SELECTED | KONT_DHM_PHASE_REJECTED. */
    uint32_t reason_code;          /* KONT_DHM_REASON_*. */
    uint32_t selected_index;       /* Index into candidates array when selected == 1. */
    uint32_t selected_node_hash;   /* peer_node_hash when selected == 1; 0 otherwise. */
    uint32_t selected_score_milli; /* Score in [0, 1000] when selected == 1; 0 otherwise. */
    uint32_t eligible_count;       /* Count of healthy eligible peers considered. */
    uint32_t policy_bits;          /* Always 0. */
} kont_dhm_select_decision_t;

static inline uint32_t kont_dhm_clamp_max_hops(uint32_t max_hops) {
    if (max_hops == 0u) return KONT_DHM_DEFAULT_MAX_HOPS;
    if (max_hops > KONT_DHM_ABSOLUTE_MAX_HOPS) return KONT_DHM_ABSOLUTE_MAX_HOPS;
    return max_hops;
}

static inline uint32_t kont_dhm_clamp_milli(uint32_t v) {
    return (v > KONT_DHM_MILLI_UNIT) ? KONT_DHM_MILLI_UNIT : v;
}

/* Pure deterministic export gate:
 * Strict priority:
 *   1. tenant_domain == 0                          -> 403 (INVALID_TENANT)
 *   2. source/target hash == 0                     -> 400 (INVALID_NODE)
 *   3. source_node_hash == target_node_hash        -> 400 (SELF_HANDOFF)
 *   4. session_owned == 0                          -> 404 (NOT_OWNED)
 *   5. source_epoch == 0                           -> 400 (INVALID_EPOCH)
 *   6. source_epoch == UINT32_MAX                  -> 409 (EPOCH_OVERFLOW)
 *   7. hop_count >= clamp(max_handoff_hops)        -> 508 (HOP_LOOP)
 *   8. Otherwise (EVEN WHEN source_draining == 1!) -> 200 (EXPORTED)
 */
static inline void kont_dhm_plan_handoff_export(
    const kont_dhm_export_input_t *in,
    kont_dhm_export_decision_t *out) {
    if (!out) return;
    out->admitted = 0u;
    out->http_status = 400u;
    out->phase_code = KONT_DHM_PHASE_REJECTED;
    out->reason_code = KONT_DHM_REASON_INVALID_NODE;
    out->target_epoch = 0u;
    out->next_hop_count = 0u;
    out->export_during_drain = 0u;
    out->policy_bits = KONT_DHM_POLICY_BITS_ZERO;

    if (!in) return;

    uint32_t max_hops = kont_dhm_clamp_max_hops(in->max_handoff_hops);

#ifndef MUTANT_DHM_SKIP_EXPORT_TENANT_CHECK
    if (in->tenant_domain == 0u) {
        out->http_status = 403u;
        out->reason_code = KONT_DHM_REASON_INVALID_TENANT;
        return;
    }
#endif

    if (in->source_node_hash == 0u || in->target_node_hash == 0u) {
        out->http_status = 400u;
        out->reason_code = KONT_DHM_REASON_INVALID_NODE;
        return;
    }

#ifndef MUTANT_DHM_ALLOW_SELF_HANDOFF
    if (in->source_node_hash == in->target_node_hash) {
        out->http_status = 400u;
        out->reason_code = KONT_DHM_REASON_SELF_HANDOFF;
        return;
    }
#endif

#ifndef MUTANT_DHM_SKIP_OWNERSHIP_CHECK
    if (in->session_owned == 0u) {
        out->http_status = 404u;
        out->reason_code = KONT_DHM_REASON_NOT_OWNED;
        return;
    }
#endif

    if (in->source_epoch == 0u) {
        out->http_status = 400u;
        out->reason_code = KONT_DHM_REASON_INVALID_EPOCH;
        return;
    }

#ifndef MUTANT_DHM_SKIP_EPOCH_OVERFLOW
    if (in->source_epoch == UINT32_MAX) {
        out->http_status = 409u;
        out->reason_code = KONT_DHM_REASON_EPOCH_OVERFLOW;
        return;
    }
#endif

#ifndef MUTANT_DHM_SKIP_EXPORT_HOP_LIMIT
    if (in->hop_count >= max_hops) {
        out->http_status = 508u;
        out->reason_code = KONT_DHM_REASON_HOP_LOOP;
        return;
    }
#endif

#ifdef MUTANT_DHM_BLOCK_EXPORT_WHILE_DRAINING
    if (in->source_draining != 0u) {
        out->http_status = 503u;
        out->reason_code = KONT_DHM_REASON_TARGET_UNAVAILABLE;
        return;
    }
#endif

    out->admitted = 1u;
    out->http_status = 200u;
    out->phase_code = KONT_DHM_PHASE_EXPORTED;
    out->reason_code = KONT_DHM_REASON_OK;
    out->target_epoch = in->source_epoch + 1u;
    out->next_hop_count = in->hop_count + 1u;
    out->export_during_drain = (in->source_draining != 0u) ? 1u : 0u;
    out->policy_bits = KONT_DHM_POLICY_BITS_ZERO;
}

/* Pure deterministic anti-split-brain fenced handoff accept gate on Node-B:
 * Strict fail-closed priority:
 *   1. tenant_domain == 0                                          -> 403
 *   2. source/target hash == 0 or source == target                 -> 400
 *   3. target_ready == 0 or target_draining != 0                   -> 503
 *   4. hop_count == 0 or hop_count > clamp(max_handoff_hops)       -> 508 (or 400 if 0)
 *   5. envelope_seal_valid == 0                                    -> 422 (SEAL_TAMPERED)
 *   6. ticket_seal_valid == 0                                      -> 422 (TICKET_INVALID)
 *   7. source_epoch == 0 or incoming_epoch != source_epoch + 1     -> 400 (INVALID_EPOCH)
 *   8. incoming_epoch <= local_epoch                               -> 409 (STALE_EPOCH)
 *   9. tenant_quota_ok == 0                                        -> 429 (QUOTA_EXCEEDED)
 *  10. Otherwise                                                   -> 200 (ACCEPTED)
 */
static inline void kont_dhm_validate_handoff_accept(
    const kont_dhm_accept_input_t *in,
    kont_dhm_accept_decision_t *out) {
    if (!out) return;
    out->admitted = 0u;
    out->http_status = 400u;
    out->phase_code = KONT_DHM_PHASE_REJECTED;
    out->reason_code = KONT_DHM_REASON_INVALID_NODE;
    out->new_local_epoch = in ? in->local_epoch : 0u;
    out->ownership_transferred = 0u;
    out->policy_bits = KONT_DHM_POLICY_BITS_ZERO;

    if (!in) return;

    uint32_t max_hops = kont_dhm_clamp_max_hops(in->max_handoff_hops);

#ifndef MUTANT_DHM_SKIP_ACCEPT_TENANT_CHECK
    if (in->tenant_domain == 0u) {
        out->http_status = 403u;
        out->reason_code = KONT_DHM_REASON_INVALID_TENANT;
        return;
    }
#endif

    if (in->source_node_hash == 0u || in->target_node_hash == 0u) {
        out->http_status = 400u;
        out->reason_code = KONT_DHM_REASON_INVALID_NODE;
        return;
    }

#ifndef MUTANT_DHM_ALLOW_SELF_HANDOFF
    if (in->source_node_hash == in->target_node_hash) {
        out->http_status = 400u;
        out->reason_code = KONT_DHM_REASON_SELF_HANDOFF;
        return;
    }
#endif

#ifndef MUTANT_DHM_ALLOW_DRAINING_TARGET
    if (in->target_ready == 0u || in->target_draining != 0u) {
        out->http_status = 503u;
        out->reason_code = KONT_DHM_REASON_TARGET_UNAVAILABLE;
        return;
    }
#endif

    if (in->hop_count == 0u) {
        out->http_status = 400u;
        out->reason_code = KONT_DHM_REASON_HOP_LOOP;
        return;
    }

#ifndef MUTANT_DHM_SKIP_ACCEPT_HOP_LIMIT
    if (in->hop_count > max_hops) {
        out->http_status = 508u;
        out->reason_code = KONT_DHM_REASON_HOP_LOOP;
        return;
    }
#endif

#ifndef MUTANT_DHM_SKIP_ENVELOPE_SEAL
    if (in->envelope_seal_valid == 0u) {
        out->http_status = 422u;
        out->reason_code = KONT_DHM_REASON_SEAL_TAMPERED;
        return;
    }
#endif

#ifndef MUTANT_DHM_SKIP_TICKET_SEAL
    if (in->ticket_seal_valid == 0u) {
        out->http_status = 422u;
        out->reason_code = KONT_DHM_REASON_TICKET_INVALID;
        return;
    }
#endif

    if (in->source_epoch == 0u || in->source_epoch == UINT32_MAX ||
        in->incoming_epoch != (in->source_epoch + 1u)) {
        out->http_status = 400u;
        out->reason_code = KONT_DHM_REASON_INVALID_EPOCH;
        return;
    }

#ifndef MUTANT_DHM_SKIP_EPOCH_FENCE
    if (in->incoming_epoch <= in->local_epoch) {
        out->http_status = 409u;
        out->reason_code = KONT_DHM_REASON_STALE_EPOCH;
        return;
    }
#endif

#ifndef MUTANT_DHM_SKIP_TARGET_QUOTA
    if (in->tenant_quota_ok == 0u) {
        out->http_status = 429u;
        out->reason_code = KONT_DHM_REASON_QUOTA_EXCEEDED;
        return;
    }
#endif

    out->admitted = 1u;
    out->http_status = 200u;
    out->phase_code = KONT_DHM_PHASE_ACCEPTED;
    out->reason_code = KONT_DHM_REASON_OK;
    out->new_local_epoch = in->incoming_epoch;
    out->ownership_transferred = 1u;
    out->policy_bits = KONT_DHM_POLICY_BITS_ZERO;
}

/* Deterministic fixed-point peer score in [0, 1000]:
 *   score = (headroom_milli * 700 + (1000 - load_milli) * 300) / 1000
 */
static inline uint32_t kont_dhm_peer_score_milli(
    uint32_t headroom_milli,
    uint32_t load_milli) {
    uint32_t h = kont_dhm_clamp_milli(headroom_milli);
    uint32_t l = kont_dhm_clamp_milli(load_milli);
    uint32_t avail = KONT_DHM_MILLI_UNIT - l;
    return (h * 700u + avail * 300u) / KONT_DHM_MILLI_UNIT;
}

/* Pure deterministic failover target peer selector:
 *   - Rejects tenant_domain == 0 -> 403.
 *   - Excludes peers with hash == 0, hash == source_node_hash, ready == 0,
 *     draining != 0, or quota_ok == 0.
 *   - Selects highest kont_dhm_peer_score_milli; deterministic tie-break on
 *     smaller peer_node_hash.
 *   - Returns 503 if zero eligible peers remain.
 */
static inline void kont_dhm_select_failover_target(
    uint32_t tenant_domain,
    uint32_t source_node_hash,
    const kont_dhm_peer_candidate_t *candidates,
    uint32_t candidate_count,
    kont_dhm_select_decision_t *out) {
    if (!out) return;
    out->selected = 0u;
    out->http_status = 503u;
    out->phase_code = KONT_DHM_PHASE_REJECTED;
    out->reason_code = KONT_DHM_REASON_NO_HEALTHY_PEER;
    out->selected_index = 0u;
    out->selected_node_hash = 0u;
    out->selected_score_milli = 0u;
    out->eligible_count = 0u;
    out->policy_bits = KONT_DHM_POLICY_BITS_ZERO;

    if (tenant_domain == 0u) {
        out->http_status = 403u;
        out->reason_code = KONT_DHM_REASON_INVALID_TENANT;
        return;
    }
    if (!candidates || candidate_count == 0u) {
        return;
    }

    uint32_t best_found = 0u;
    uint32_t best_idx = 0u;
    uint32_t best_hash = 0u;
    uint32_t best_score = 0u;
    uint32_t eligible = 0u;

    for (uint32_t i = 0u; i < candidate_count; ++i) {
        const kont_dhm_peer_candidate_t *c = &candidates[i];
        if (c->peer_node_hash == 0u) continue;
#ifndef MUTANT_DHM_SELECT_ALLOW_SOURCE
        if (source_node_hash != 0u && c->peer_node_hash == source_node_hash) continue;
#endif
        if (c->peer_ready == 0u || c->peer_draining != 0u || c->peer_quota_ok == 0u) continue;

        uint32_t sc = kont_dhm_peer_score_milli(c->headroom_milli, c->load_milli);
        eligible += 1u;
        if (!best_found || sc > best_score ||
            (sc == best_score && c->peer_node_hash < best_hash)) {
            best_found = 1u;
            best_idx = i;
            best_hash = c->peer_node_hash;
            best_score = sc;
        }
    }

    out->eligible_count = eligible;
    if (!best_found) {
        out->http_status = 503u;
        out->reason_code = KONT_DHM_REASON_NO_HEALTHY_PEER;
        return;
    }

    out->selected = 1u;
    out->http_status = 200u;
    out->phase_code = KONT_DHM_PHASE_PEER_SELECTED;
    out->reason_code = KONT_DHM_REASON_OK;
    out->selected_index = best_idx;
    out->selected_node_hash = best_hash;
    out->selected_score_milli = best_score;
    out->policy_bits = KONT_DHM_POLICY_BITS_ZERO;
}

/* Runtime substrate C11 FFI entrypoints (compiled into libkontinuum_runtime.dylib). */
uint32_t kont_dhm_hardware_caps(void);

/* Compute domain-separated FIPS 180-4 SHA-256 64-hex handoff envelope seal.
 * Returns 1 on success, 0 on invalid arguments. */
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
    size_t out_hex_buf_len);

/* Constant-time verification of 64-hex FIPS 180-4 SHA-256 handoff envelope seal.
 * Returns 1 iff exact 64-hex match, 0 otherwise (catches any 1-bit tamper). */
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
    const char *expected_hex);

/* Packed FFI helpers returning bit-packed u64 / scalar results for zero-copy Gerbil FFI. */
uint64_t kont_dhm_ffi_plan_export_packed(
    uint32_t tenant_domain,
    uint32_t source_node_hash,
    uint32_t target_node_hash,
    uint32_t source_epoch,
    uint32_t hop_count,
    uint32_t max_handoff_hops,
    uint32_t session_owned,
    uint32_t source_draining,
    uint32_t checkpoint_count);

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
    uint32_t tenant_quota_ok);

uint32_t kont_dhm_ffi_peer_score_milli(
    uint32_t headroom_milli,
    uint32_t load_milli);

uint32_t kont_dhm_ffi_node_hash(const char *node_id);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_DISTRIBUTED_HANDOFF_MESH_H */
