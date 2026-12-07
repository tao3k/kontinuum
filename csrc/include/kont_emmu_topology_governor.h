/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Single-Source Pure-C11 Contract for ADR-0148:
 *   Table-Driven Distributed EMMU Control-Plane Route Manifest Convergence,
 *   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
 *   Evacuation (`Runtime.emmu +manifest-converged-topology`).
 *
 * Extreme Separation of Gerbil-Scheme and C Frameworks:
 *   - Pure deterministic C11 arithmetic & constant-time verification;
 *   - Zero Scheme/Gerbil runtime headers, zero OpenSSL/libcrypto linkage,
 *     zero environment-variable reads, zero hidden policy (`policy_bits == 0`);
 *   - Domain-separated FIPS 180-4 SHA-256 seal reuses `csrc/core/kont_sha256.h`;
 *   - Every safety branch carries an `#ifdef MUTANT_ETG_*` hook for CBMC
 *     red-team mutation killing.
 */

#ifndef KONT_EMMU_TOPOLOGY_GOVERNOR_H
#define KONT_EMMU_TOPOLOGY_GOVERNOR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Capability bitmask: 5 bits => KONT_ETG_CAPS_ALL = 31 */
#define KONT_ETG_CAP_PREFIX_AFFINITY      (1u << 0)
#define KONT_ETG_CAP_SLA_EVACUATION       (1u << 1)
#define KONT_ETG_CAP_REBALANCE_HYSTERESIS (1u << 2)
#define KONT_ETG_CAP_TOPOLOGY_SEAL        (1u << 3)
#define KONT_ETG_CAP_MANIFEST_CONVERGED   (1u << 4)
#define KONT_ETG_CAPS_ALL                 (31u)

/* Fixed bounds */
#define KONT_ETG_MAX_SCORE_BPS            (10000u)
#define KONT_ETG_MAX_PEERS                (16u)
#define KONT_ETG_MAX_BATCH                (64u)
#define KONT_ETG_MAX_CAP_PER_PEER         (16u)
#define KONT_ETG_MAX_MIGRATIONS           (32u)

/* SLA priority tiers */
#define KONT_ETG_SLA_BATCH                (0u)
#define KONT_ETG_SLA_INTERACTIVE          (1u)
#define KONT_ETG_SLA_CRITICAL             (2u)

/* Affinity decision codes */
#define KONT_ETG_AFFINITY_ELIGIBLE        (0u)
#define KONT_ETG_AFFINITY_UNAVAILABLE     (1u)
#define KONT_ETG_AFFINITY_REJECTED        (2u)

/* Rebalance action codes */
#define KONT_ETG_ACTION_NOOP              (0u)
#define KONT_ETG_ACTION_REBALANCE         (1u)
#define KONT_ETG_ACTION_COOLDOWN          (2u)
#define KONT_ETG_ACTION_REJECT            (3u)

/* Reason codes */
#define KONT_ETG_REASON_OK                (0u)
#define KONT_ETG_REASON_ZERO_TENANT       (1u)
#define KONT_ETG_REASON_INVALID_BOUNDS    (2u)
#define KONT_ETG_REASON_PEER_UNAVAILABLE  (3u)
#define KONT_ETG_REASON_ZERO_HEALTHY      (4u)
#define KONT_ETG_REASON_TAMPERED_SEAL     (5u)
#define KONT_ETG_REASON_STALE_EPOCH       (6u)
#define KONT_ETG_REASON_BELOW_SKEW        (7u)
#define KONT_ETG_REASON_IN_COOLDOWN       (8u)

/* -------------------------------------------------------------------------
 * 1. Merkle Prefix-Affinity Target Peer Scoring
 * ------------------------------------------------------------------------- */
typedef struct {
    uint32_t tenant_domain;
    uint32_t shared_prefix_blocks;
    uint32_t total_prefix_blocks;
    uint32_t free_kv_blocks;
    uint32_t min_required_kv_blocks;
    uint32_t active_sessions;
    uint32_t max_sessions;
    uint32_t peer_healthy;
    uint32_t peer_draining;
    uint32_t circuit_open;
    uint32_t affinity_weight_bps;
    uint32_t headroom_weight_bps;
} kont_etg_affinity_req_t;

typedef struct {
    uint32_t admitted;
    uint32_t http_status;
    uint32_t decision;
    uint32_t score_bps;
    uint32_t prefix_bps;
    uint32_t headroom_bps;
    uint32_t reason_code;
    uint32_t policy_bits;
} kont_etg_affinity_res_t;

static inline kont_etg_affinity_res_t
kont_etg_score_prefix_affinity_peer(const kont_etg_affinity_req_t *req)
{
    kont_etg_affinity_res_t res;
    res.admitted     = 0u;
    res.http_status  = 400u;
    res.decision     = KONT_ETG_AFFINITY_REJECTED;
    res.score_bps    = 0u;
    res.prefix_bps   = 0u;
    res.headroom_bps = 0u;
    res.reason_code  = KONT_ETG_REASON_INVALID_BOUNDS;
    res.policy_bits  = 0u;

    if (req == NULL) {
        return res;
    }

#ifdef MUTANT_ETG_ALLOW_ZERO_TENANT_AFFINITY
    /* Mutant: skip zero-tenant guard */
#else
    if (req->tenant_domain == 0u) {
        res.http_status = 403u;
        res.reason_code = KONT_ETG_REASON_ZERO_TENANT;
        return res;
    }
#endif

#ifdef MUTANT_ETG_SKIP_WEIGHT_SUM_CHECK
    if (req->total_prefix_blocks == 0u ||
        req->shared_prefix_blocks > req->total_prefix_blocks ||
        req->max_sessions == 0u ||
        req->active_sessions > req->max_sessions ||
        req->min_required_kv_blocks == 0u) {
        res.http_status = 400u;
        res.reason_code = KONT_ETG_REASON_INVALID_BOUNDS;
        return res;
    }
#elif defined(MUTANT_ETG_SKIP_PREFIX_BOUNDS)
    if (req->total_prefix_blocks == 0u ||
        req->max_sessions == 0u ||
        req->active_sessions > req->max_sessions ||
        req->min_required_kv_blocks == 0u ||
        req->affinity_weight_bps > KONT_ETG_MAX_SCORE_BPS ||
        req->headroom_weight_bps > KONT_ETG_MAX_SCORE_BPS ||
        (req->affinity_weight_bps + req->headroom_weight_bps) != KONT_ETG_MAX_SCORE_BPS) {
        res.http_status = 400u;
        res.reason_code = KONT_ETG_REASON_INVALID_BOUNDS;
        return res;
    }
#else
    if (req->total_prefix_blocks == 0u ||
        req->shared_prefix_blocks > req->total_prefix_blocks ||
        req->max_sessions == 0u ||
        req->active_sessions > req->max_sessions ||
        req->min_required_kv_blocks == 0u ||
        req->affinity_weight_bps > KONT_ETG_MAX_SCORE_BPS ||
        req->headroom_weight_bps > KONT_ETG_MAX_SCORE_BPS ||
        (req->affinity_weight_bps + req->headroom_weight_bps) != KONT_ETG_MAX_SCORE_BPS) {
        res.http_status = 400u;
        res.reason_code = KONT_ETG_REASON_INVALID_BOUNDS;
        return res;
    }
#endif

#ifdef MUTANT_ETG_ALLOW_DRAINING_PEER
    if (req->peer_healthy == 0u ||
        req->circuit_open != 0u ||
        req->free_kv_blocks < req->min_required_kv_blocks ||
        req->active_sessions >= req->max_sessions) {
        res.http_status = 503u;
        res.decision    = KONT_ETG_AFFINITY_UNAVAILABLE;
        res.reason_code = KONT_ETG_REASON_PEER_UNAVAILABLE;
        return res;
    }
#elif defined(MUTANT_ETG_ALLOW_OPEN_CIRCUIT_PEER)
    if (req->peer_healthy == 0u ||
        req->peer_draining != 0u ||
        req->free_kv_blocks < req->min_required_kv_blocks ||
        req->active_sessions >= req->max_sessions) {
        res.http_status = 503u;
        res.decision    = KONT_ETG_AFFINITY_UNAVAILABLE;
        res.reason_code = KONT_ETG_REASON_PEER_UNAVAILABLE;
        return res;
    }
#elif defined(MUTANT_ETG_ALLOW_KV_UNDERFLOW_PEER)
    if (req->peer_healthy == 0u ||
        req->peer_draining != 0u ||
        req->circuit_open != 0u ||
        req->active_sessions >= req->max_sessions) {
        res.http_status = 503u;
        res.decision    = KONT_ETG_AFFINITY_UNAVAILABLE;
        res.reason_code = KONT_ETG_REASON_PEER_UNAVAILABLE;
        return res;
    }
#elif defined(MUTANT_ETG_ALLOW_FULL_SESSION_PEER)
    if (req->peer_healthy == 0u ||
        req->peer_draining != 0u ||
        req->circuit_open != 0u ||
        req->free_kv_blocks < req->min_required_kv_blocks) {
        res.http_status = 503u;
        res.decision    = KONT_ETG_AFFINITY_UNAVAILABLE;
        res.reason_code = KONT_ETG_REASON_PEER_UNAVAILABLE;
        return res;
    }
#else
    if (req->peer_healthy == 0u ||
        req->peer_draining != 0u ||
        req->circuit_open != 0u ||
        req->free_kv_blocks < req->min_required_kv_blocks ||
        req->active_sessions >= req->max_sessions) {
        res.http_status = 503u;
        res.decision    = KONT_ETG_AFFINITY_UNAVAILABLE;
        res.reason_code = KONT_ETG_REASON_PEER_UNAVAILABLE;
        return res;
    }
#endif

    {
        uint64_t p_bps = ((uint64_t)req->shared_prefix_blocks * (uint64_t)KONT_ETG_MAX_SCORE_BPS) /
                         (uint64_t)req->total_prefix_blocks;
        uint32_t free_slots = (req->max_sessions > req->active_sessions)
                                ? (req->max_sessions - req->active_sessions)
                                : 0u;
        uint64_t h_bps = ((uint64_t)free_slots * (uint64_t)KONT_ETG_MAX_SCORE_BPS) /
                         (uint64_t)req->max_sessions;
        uint64_t combined = (p_bps * (uint64_t)req->affinity_weight_bps +
                             h_bps * (uint64_t)req->headroom_weight_bps) /
                            (uint64_t)KONT_ETG_MAX_SCORE_BPS;
#ifdef MUTANT_ETG_INVERT_AFFINITY_SCORE
        combined = (combined <= (uint64_t)KONT_ETG_MAX_SCORE_BPS)
                     ? ((uint64_t)KONT_ETG_MAX_SCORE_BPS - combined)
                     : 0u;
#endif
        res.admitted     = 1u;
        res.http_status  = 200u;
        res.decision     = KONT_ETG_AFFINITY_ELIGIBLE;
        res.prefix_bps   = (uint32_t)p_bps;
        res.headroom_bps = (uint32_t)h_bps;
        res.score_bps    = (uint32_t)combined;
        res.reason_code  = KONT_ETG_REASON_OK;
        res.policy_bits  = 0u;
    }
    return res;
}

/* -------------------------------------------------------------------------
 * 2. Strict 3-Tier SLA-Prioritized Multi-Tenant Evacuation Admission
 * ------------------------------------------------------------------------- */
typedef struct {
    uint32_t tenant_domain;
    uint32_t critical_req;
    uint32_t interactive_req;
    uint32_t batch_req;
    uint32_t healthy_peers;
    uint32_t total_peers;
    uint32_t capacity_per_peer;
    uint32_t reserved_critical_slots;
} kont_etg_sla_evac_req_t;

typedef struct {
    uint32_t admitted;
    uint32_t http_status;
    uint32_t critical_admitted;
    uint32_t interactive_admitted;
    uint32_t batch_admitted;
    uint32_t total_deferred;
    uint32_t reason_code;
    uint32_t policy_bits;
} kont_etg_sla_evac_res_t;

static inline kont_etg_sla_evac_res_t
kont_etg_admit_sla_evacuation(const kont_etg_sla_evac_req_t *req)
{
    kont_etg_sla_evac_res_t res;
    res.admitted             = 0u;
    res.http_status          = 400u;
    res.critical_admitted    = 0u;
    res.interactive_admitted = 0u;
    res.batch_admitted       = 0u;
    res.total_deferred       = 0u;
    res.reason_code          = KONT_ETG_REASON_INVALID_BOUNDS;
    res.policy_bits          = 0u;

    if (req == NULL) {
        return res;
    }

#ifdef MUTANT_ETG_ALLOW_ZERO_TENANT_SLA
    /* Mutant: skip zero-tenant guard */
#else
    if (req->tenant_domain == 0u) {
        res.http_status = 403u;
        res.reason_code = KONT_ETG_REASON_ZERO_TENANT;
        return res;
    }
#endif

    {
        uint64_t total_req64 = (uint64_t)req->critical_req +
                               (uint64_t)req->interactive_req +
                               (uint64_t)req->batch_req;

#ifdef MUTANT_ETG_SKIP_SLA_BATCH_BOUNDS
        if (total_req64 == 0u ||
            req->total_peers == 0u ||
            req->total_peers > KONT_ETG_MAX_PEERS ||
            req->healthy_peers > req->total_peers ||
            req->capacity_per_peer == 0u ||
            req->capacity_per_peer > KONT_ETG_MAX_CAP_PER_PEER) {
            res.http_status = 400u;
            res.reason_code = KONT_ETG_REASON_INVALID_BOUNDS;
            return res;
        }
#else
        if (total_req64 == 0u ||
            total_req64 > (uint64_t)KONT_ETG_MAX_BATCH ||
            req->total_peers == 0u ||
            req->total_peers > KONT_ETG_MAX_PEERS ||
            req->healthy_peers > req->total_peers ||
            req->capacity_per_peer == 0u ||
            req->capacity_per_peer > KONT_ETG_MAX_CAP_PER_PEER) {
            res.http_status = 400u;
            res.reason_code = KONT_ETG_REASON_INVALID_BOUNDS;
            return res;
        }
#endif

        {
            uint32_t total_req = (uint32_t)total_req64;
            if (req->healthy_peers == 0u) {
#ifdef MUTANT_ETG_ALLOW_ZERO_HEALTHY_SLA
                res.admitted          = 1u;
                res.http_status       = 200u;
                res.critical_admitted = req->critical_req;
                res.total_deferred    = total_req - req->critical_req;
                res.reason_code       = KONT_ETG_REASON_OK;
                return res;
#else
                res.admitted       = 0u;
                res.http_status    = 503u;
                res.total_deferred = total_req;
                res.reason_code    = KONT_ETG_REASON_ZERO_HEALTHY;
                return res;
#endif
            }

            {
                uint32_t total_cap = req->healthy_peers * req->capacity_per_peer;
                uint32_t eff_reserved = (req->reserved_critical_slots < total_cap)
                                          ? req->reserved_critical_slots
                                          : total_cap;
                uint32_t crit_adm = 0u;
                uint32_t inter_adm = 0u;
                uint32_t batch_adm = 0u;
                uint32_t non_crit_cap = 0u;

#ifdef MUTANT_ETG_BATCH_STARVES_CRITICAL
                /* Mutant: allocate batch before critical */
                batch_adm = (req->batch_req < total_cap) ? req->batch_req : total_cap;
                {
                    uint32_t rem = total_cap - batch_adm;
                    inter_adm = (req->interactive_req < rem) ? req->interactive_req : rem;
                    rem = rem - inter_adm;
                    crit_adm = (req->critical_req < rem) ? req->critical_req : rem;
                }
#else
                crit_adm = (req->critical_req < total_cap) ? req->critical_req : total_cap;
#ifdef MUTANT_ETG_IGNORE_CRITICAL_RESERVATION
                non_crit_cap = total_cap - crit_adm;
#else
                {
                    uint32_t crit_floor = (crit_adm > eff_reserved) ? crit_adm : eff_reserved;
                    non_crit_cap = (total_cap > crit_floor) ? (total_cap - crit_floor) : 0u;
                }
#endif
#ifdef MUTANT_ETG_BATCH_BEFORE_INTERACTIVE
                batch_adm = (req->batch_req < non_crit_cap) ? req->batch_req : non_crit_cap;
                inter_adm = (req->interactive_req < (non_crit_cap - batch_adm))
                              ? req->interactive_req
                              : (non_crit_cap - batch_adm);
#else
                inter_adm = (req->interactive_req < non_crit_cap) ? req->interactive_req : non_crit_cap;
                batch_adm = (req->batch_req < (non_crit_cap - inter_adm))
                              ? req->batch_req
                              : (non_crit_cap - inter_adm);
#endif
#endif

                {
                    uint32_t total_adm = crit_adm + inter_adm + batch_adm;
                    uint32_t deferred  = total_req - total_adm;
#ifdef MUTANT_ETG_DROP_DEFERRED_COUNT
                    if (deferred > 0u) {
                        deferred = deferred - 1u;
                    }
#endif
                    res.admitted             = 1u;
                    res.http_status          = 200u;
                    res.critical_admitted    = crit_adm;
                    res.interactive_admitted = inter_adm;
                    res.batch_admitted       = batch_adm;
                    res.total_deferred       = deferred;
                    res.reason_code          = KONT_ETG_REASON_OK;
                    res.policy_bits          = 0u;
                }
            }
        }
    }
    return res;
}

/* -------------------------------------------------------------------------
 * 3. Hysteresis-Guarded Topology Rebalance with SHA-256 Seal & Epoch Fencing
 * ------------------------------------------------------------------------- */
typedef struct {
    uint32_t tenant_domain;
    uint32_t topology_epoch;
    uint32_t last_applied_epoch;
    uint32_t max_peer_load_bps;
    uint32_t min_peer_load_bps;
    uint32_t skew_threshold_bps;
    uint64_t now_ms;
    uint64_t last_rebalance_ms;
    uint64_t cooldown_ms;
    uint32_t max_migrations_per_wave;
    uint32_t eligible_sessions;
    uint32_t seal_verified;
} kont_etg_rebalance_req_t;

typedef struct {
    uint32_t admitted;
    uint32_t http_status;
    uint32_t action;
    uint32_t skew_bps;
    uint32_t planned_migrations;
    uint32_t reason_code;
    uint32_t policy_bits;
} kont_etg_rebalance_res_t;

static inline kont_etg_rebalance_res_t
kont_etg_evaluate_topology_rebalance(const kont_etg_rebalance_req_t *req)
{
    kont_etg_rebalance_res_t res;
    res.admitted           = 0u;
    res.http_status        = 400u;
    res.action             = KONT_ETG_ACTION_REJECT;
    res.skew_bps           = 0u;
    res.planned_migrations = 0u;
    res.reason_code        = KONT_ETG_REASON_INVALID_BOUNDS;
    res.policy_bits        = 0u;

    if (req == NULL) {
        return res;
    }

#ifdef MUTANT_ETG_ALLOW_ZERO_TENANT_REBAL
    /* Mutant: skip zero-tenant guard */
#else
    if (req->tenant_domain == 0u) {
        res.http_status = 403u;
        res.reason_code = KONT_ETG_REASON_ZERO_TENANT;
        return res;
    }
#endif

#ifdef MUTANT_ETG_ACCEPT_TAMPERED_SEAL
    /* Mutant: skip topology seal check */
#else
    if (req->seal_verified == 0u) {
        res.http_status = 422u;
        res.reason_code = KONT_ETG_REASON_TAMPERED_SEAL;
        return res;
    }
#endif

#ifdef MUTANT_ETG_ACCEPT_STALE_EPOCH
    /* Mutant: allow stale or replayed topology epoch */
#else
    if (req->topology_epoch <= req->last_applied_epoch) {
        res.http_status = 409u;
        res.reason_code = KONT_ETG_REASON_STALE_EPOCH;
        return res;
    }
#endif

    if (req->max_peer_load_bps > KONT_ETG_MAX_SCORE_BPS ||
        req->min_peer_load_bps > KONT_ETG_MAX_SCORE_BPS ||
        req->min_peer_load_bps > req->max_peer_load_bps ||
        req->skew_threshold_bps == 0u ||
        req->skew_threshold_bps > KONT_ETG_MAX_SCORE_BPS ||
        req->max_migrations_per_wave == 0u ||
        req->max_migrations_per_wave > KONT_ETG_MAX_MIGRATIONS ||
        req->now_ms < req->last_rebalance_ms) {
        res.http_status = 400u;
        res.reason_code = KONT_ETG_REASON_INVALID_BOUNDS;
        return res;
    }

    {
        uint32_t skew = req->max_peer_load_bps - req->min_peer_load_bps;
        uint64_t elapsed = req->now_ms - req->last_rebalance_ms;
        res.admitted    = 1u;
        res.http_status = 200u;
        res.skew_bps    = skew;

#ifdef MUTANT_ETG_SKIP_HYSTERESIS_THRESHOLD
        /* Mutant: trigger rebalance even below skew threshold */
#else
        if (skew < req->skew_threshold_bps) {
            res.action             = KONT_ETG_ACTION_NOOP;
            res.planned_migrations = 0u;
            res.reason_code        = KONT_ETG_REASON_BELOW_SKEW;
            return res;
        }
#endif

#ifdef MUTANT_ETG_SKIP_COOLDOWN_GUARD
        /* Mutant: trigger rebalance even inside cooldown window */
#else
        if (elapsed < req->cooldown_ms) {
            res.action             = KONT_ETG_ACTION_COOLDOWN;
            res.planned_migrations = 0u;
            res.reason_code        = KONT_ETG_REASON_IN_COOLDOWN;
            return res;
        }
#endif

        res.action = KONT_ETG_ACTION_REBALANCE;
#ifdef MUTANT_ETG_UNBOUNDED_MIGRATION_WAVE
        res.planned_migrations = req->eligible_sessions;
#else
        res.planned_migrations = (req->eligible_sessions < req->max_migrations_per_wave)
                                   ? req->eligible_sessions
                                   : req->max_migrations_per_wave;
#endif
        res.reason_code = KONT_ETG_REASON_OK;
    }
    return res;
}

/* -------------------------------------------------------------------------
 * 4. Domain-Separated FIPS 180-4 SHA-256 Topology Seal & Packed FFI API
 * ------------------------------------------------------------------------- */
int kont_etg_compute_topology_seal(
    uint32_t tenant_domain,
    uint32_t topology_epoch,
    uint32_t max_peer_load_bps,
    uint32_t min_peer_load_bps,
    uint32_t eligible_sessions,
    const char *cluster_id,
    char *out_hex,
    size_t out_hex_cap);

int kont_etg_verify_topology_seal(
    uint32_t tenant_domain,
    uint32_t topology_epoch,
    uint32_t max_peer_load_bps,
    uint32_t min_peer_load_bps,
    uint32_t eligible_sessions,
    const char *cluster_id,
    const char *claimed_hex);

/* Packed fixnum-safe FFI helpers (<= 52 bits) */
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
    uint32_t headroom_weight_bps);

int64_t kont_etg_admit_sla_evac_packed(
    uint32_t tenant_domain,
    uint32_t critical_req,
    uint32_t interactive_req,
    uint32_t batch_req,
    uint32_t healthy_peers,
    uint32_t total_peers,
    uint32_t capacity_per_peer,
    uint32_t reserved_critical_slots);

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
    uint32_t seal_verified);

uint32_t kont_etg_capabilities_mask(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_TOPOLOGY_GOVERNOR_H */
