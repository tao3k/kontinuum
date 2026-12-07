/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking + 18-Mutant Red-Team Harness for ADR-0148:
 *   Table-Driven Distributed EMMU Control-Plane Route Manifest Convergence,
 *   Merkle Prefix-Affinity Topology Rebalance & SLA-Prioritized Multi-Tenant
 *   Evacuation (`Runtime.emmu +manifest-converged-topology`).
 *
 * CBMC_MUTANTS: MUTANT_ETG_ALLOW_ZERO_TENANT_AFFINITY MUTANT_ETG_SKIP_WEIGHT_SUM_CHECK MUTANT_ETG_SKIP_PREFIX_BOUNDS MUTANT_ETG_ALLOW_DRAINING_PEER MUTANT_ETG_ALLOW_OPEN_CIRCUIT_PEER MUTANT_ETG_ALLOW_KV_UNDERFLOW_PEER MUTANT_ETG_ALLOW_FULL_SESSION_PEER MUTANT_ETG_INVERT_AFFINITY_SCORE MUTANT_ETG_ALLOW_ZERO_TENANT_SLA MUTANT_ETG_SKIP_SLA_BATCH_BOUNDS MUTANT_ETG_ALLOW_ZERO_HEALTHY_SLA MUTANT_ETG_BATCH_STARVES_CRITICAL MUTANT_ETG_IGNORE_CRITICAL_RESERVATION MUTANT_ETG_BATCH_BEFORE_INTERACTIVE MUTANT_ETG_DROP_DEFERRED_COUNT MUTANT_ETG_ALLOW_ZERO_TENANT_REBAL MUTANT_ETG_ACCEPT_TAMPERED_SEAL MUTANT_ETG_ACCEPT_STALE_EPOCH MUTANT_ETG_SKIP_HYSTERESIS_THRESHOLD MUTANT_ETG_SKIP_COOLDOWN_GUARD MUTANT_ETG_UNBOUNDED_MIGRATION_WAVE
 */

#include "../../../../csrc/include/kont_emmu_topology_governor.h"

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern uint64_t nondet_uint64(void);

static void verify_prefix_affinity_scoring(void)
{
    kont_etg_affinity_req_t req;
    kont_etg_affinity_res_t res;

    req.tenant_domain          = nondet_uint32() % 5u;
    req.shared_prefix_blocks   = nondet_uint32() % 18u;
    req.total_prefix_blocks    = nondet_uint32() % 17u;
    req.free_kv_blocks         = nondet_uint32() % 16u;
    req.min_required_kv_blocks = nondet_uint32() % 8u;
    req.active_sessions        = nondet_uint32() % 10u;
    req.max_sessions           = nondet_uint32() % 9u;
    req.peer_healthy           = nondet_uint32() % 2u;
    req.peer_draining          = nondet_uint32() % 2u;
    req.circuit_open           = nondet_uint32() % 2u;
    req.affinity_weight_bps    = (nondet_uint32() % 11u) * 1000u;
    req.headroom_weight_bps    = (nondet_uint32() % 11u) * 1000u;

    res = kont_etg_score_prefix_affinity_peer(&req);

    assert(res.policy_bits == 0u);
    assert(res.score_bps <= KONT_ETG_MAX_SCORE_BPS);
    assert(res.prefix_bps <= KONT_ETG_MAX_SCORE_BPS);
    assert(res.headroom_bps <= KONT_ETG_MAX_SCORE_BPS);

    if (req.tenant_domain == 0u) {
        assert(res.admitted == 0u);
        assert(res.http_status == 403u);
    } else if (req.total_prefix_blocks == 0u ||
               req.shared_prefix_blocks > req.total_prefix_blocks ||
               req.max_sessions == 0u ||
               req.active_sessions > req.max_sessions ||
               req.min_required_kv_blocks == 0u ||
               req.affinity_weight_bps > KONT_ETG_MAX_SCORE_BPS ||
               req.headroom_weight_bps > KONT_ETG_MAX_SCORE_BPS ||
               (req.affinity_weight_bps + req.headroom_weight_bps) != KONT_ETG_MAX_SCORE_BPS) {
        assert(res.admitted == 0u);
        assert(res.http_status == 400u);
    } else if (req.peer_healthy == 0u ||
               req.peer_draining != 0u ||
               req.circuit_open != 0u ||
               req.free_kv_blocks < req.min_required_kv_blocks ||
               req.active_sessions >= req.max_sessions) {
        assert(res.admitted == 0u);
        assert(res.http_status == 503u);
        assert(res.decision == KONT_ETG_AFFINITY_UNAVAILABLE);
    } else {
        assert(res.admitted == 1u);
        assert(res.http_status == 200u);
        assert(res.decision == KONT_ETG_AFFINITY_ELIGIBLE);
    }

    /* Monotonicity witness: higher shared prefix => strictly higher score under 60/40 weights */
    {
        kont_etg_affinity_req_t lo, hi;
        kont_etg_affinity_res_t rlo, rhi;
        lo.tenant_domain          = 7u;
        lo.shared_prefix_blocks   = 2u;
        lo.total_prefix_blocks    = 10u;
        lo.free_kv_blocks         = 8u;
        lo.min_required_kv_blocks = 2u;
        lo.active_sessions        = 1u;
        lo.max_sessions           = 4u;
        lo.peer_healthy           = 1u;
        lo.peer_draining          = 0u;
        lo.circuit_open           = 0u;
        lo.affinity_weight_bps    = 6000u;
        lo.headroom_weight_bps    = 4000u;

        hi = lo;
        hi.shared_prefix_blocks = 9u;

        rlo = kont_etg_score_prefix_affinity_peer(&lo);
        rhi = kont_etg_score_prefix_affinity_peer(&hi);
        assert(rlo.admitted == 1u && rhi.admitted == 1u);
        assert(rhi.score_bps > rlo.score_bps);
    }
}

static void verify_sla_evacuation(void)
{
    kont_etg_sla_evac_req_t req;
    kont_etg_sla_evac_res_t res;
    uint32_t total_req;

    req.tenant_domain           = nondet_uint32() % 5u;
    req.critical_req            = nondet_uint32() % 28u;
    req.interactive_req         = nondet_uint32() % 28u;
    req.batch_req               = nondet_uint32() % 28u;
    req.total_peers             = nondet_uint32() % 18u;
    req.healthy_peers           = nondet_uint32() % 18u;
    req.capacity_per_peer       = nondet_uint32() % 18u;
    req.reserved_critical_slots = nondet_uint32() % 10u;

    total_req = req.critical_req + req.interactive_req + req.batch_req;
    res = kont_etg_admit_sla_evacuation(&req);

    assert(res.policy_bits == 0u);

    if (req.tenant_domain == 0u) {
        assert(res.admitted == 0u);
        assert(res.http_status == 403u);
    } else if (total_req == 0u ||
               total_req > KONT_ETG_MAX_BATCH ||
               req.total_peers == 0u ||
               req.total_peers > KONT_ETG_MAX_PEERS ||
               req.healthy_peers > req.total_peers ||
               req.capacity_per_peer == 0u ||
               req.capacity_per_peer > KONT_ETG_MAX_CAP_PER_PEER) {
        assert(res.admitted == 0u);
        assert(res.http_status == 400u);
    } else if (req.healthy_peers == 0u) {
        assert(res.admitted == 0u);
        assert(res.http_status == 503u);
        assert(res.critical_admitted == 0u);
        assert(res.interactive_admitted == 0u);
        assert(res.batch_admitted == 0u);
        assert(res.total_deferred == total_req);
    } else {
        uint32_t total_cap = req.healthy_peers * req.capacity_per_peer;
        uint32_t eff_res = (req.reserved_critical_slots < total_cap)
                             ? req.reserved_critical_slots
                             : total_cap;
        assert(res.admitted == 1u);
        assert(res.http_status == 200u);
        /* Exact zero-drop conservation */
        assert(res.critical_admitted + res.interactive_admitted +
               res.batch_admitted + res.total_deferred == total_req);
        /* Non-overcommit */
        assert(res.critical_admitted + res.interactive_admitted +
               res.batch_admitted <= total_cap);
        /* Critical reservation shield */
        assert(res.interactive_admitted + res.batch_admitted <= total_cap - eff_res);
        /* Strict tier precedence */
        if (res.interactive_admitted > 0u) {
            assert(res.critical_admitted == req.critical_req);
        }
        if (res.batch_admitted > 0u) {
            assert(res.critical_admitted == req.critical_req);
            assert(res.interactive_admitted == req.interactive_req);
        }
        if (req.critical_req <= total_cap) {
            assert(res.critical_admitted == req.critical_req);
        }
    }
}

static void verify_topology_rebalance(void)
{
    kont_etg_rebalance_req_t req;
    kont_etg_rebalance_res_t res;

    req.tenant_domain           = nondet_uint32() % 5u;
    req.topology_epoch          = nondet_uint32() % 8u;
    req.last_applied_epoch      = nondet_uint32() % 8u;
    req.max_peer_load_bps       = (nondet_uint32() % 12u) * 1000u;
    req.min_peer_load_bps       = (nondet_uint32() % 12u) * 1000u;
    req.skew_threshold_bps      = (nondet_uint32() % 12u) * 1000u;
    req.last_rebalance_ms       = nondet_uint64() % 10000u;
    req.now_ms                  = nondet_uint64() % 20000u;
    req.cooldown_ms             = nondet_uint64() % 8000u;
    req.max_migrations_per_wave = nondet_uint32() % 35u;
    req.eligible_sessions       = nondet_uint32() % 40u;
    req.seal_verified           = nondet_uint32() % 2u;

    res = kont_etg_evaluate_topology_rebalance(&req);

    assert(res.policy_bits == 0u);

    if (req.tenant_domain == 0u) {
        assert(res.admitted == 0u);
        assert(res.http_status == 403u);
        assert(res.action == KONT_ETG_ACTION_REJECT);
    } else if (req.seal_verified == 0u) {
        assert(res.admitted == 0u);
        assert(res.http_status == 422u);
        assert(res.action == KONT_ETG_ACTION_REJECT);
    } else if (req.topology_epoch <= req.last_applied_epoch) {
        assert(res.admitted == 0u);
        assert(res.http_status == 409u);
        assert(res.action == KONT_ETG_ACTION_REJECT);
    } else if (req.max_peer_load_bps > KONT_ETG_MAX_SCORE_BPS ||
               req.min_peer_load_bps > KONT_ETG_MAX_SCORE_BPS ||
               req.min_peer_load_bps > req.max_peer_load_bps ||
               req.skew_threshold_bps == 0u ||
               req.skew_threshold_bps > KONT_ETG_MAX_SCORE_BPS ||
               req.max_migrations_per_wave == 0u ||
               req.max_migrations_per_wave > KONT_ETG_MAX_MIGRATIONS ||
               req.now_ms < req.last_rebalance_ms) {
        assert(res.admitted == 0u);
        assert(res.http_status == 400u);
        assert(res.action == KONT_ETG_ACTION_REJECT);
    } else {
        uint32_t skew = req.max_peer_load_bps - req.min_peer_load_bps;
        uint64_t elapsed = req.now_ms - req.last_rebalance_ms;
        assert(res.admitted == 1u);
        assert(res.http_status == 200u);
        assert(res.skew_bps == skew);
        if (skew < req.skew_threshold_bps) {
            assert(res.action == KONT_ETG_ACTION_NOOP);
            assert(res.planned_migrations == 0u);
        } else if (elapsed < req.cooldown_ms) {
            assert(res.action == KONT_ETG_ACTION_COOLDOWN);
            assert(res.planned_migrations == 0u);
        } else {
            assert(res.action == KONT_ETG_ACTION_REBALANCE);
            assert(res.planned_migrations <= req.max_migrations_per_wave);
            assert(res.planned_migrations <= req.eligible_sessions);
            assert(res.planned_migrations <= KONT_ETG_MAX_MIGRATIONS);
        }
    }
}

int main(void)
{
    verify_prefix_affinity_scoring();
    verify_sla_evacuation();
    verify_topology_rebalance();
    return 0;
}
