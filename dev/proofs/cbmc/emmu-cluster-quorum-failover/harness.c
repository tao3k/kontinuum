/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking + 15-Mutant Red-Team Harness for ADR-0143:
 *   EMMU Distributed json-proto Cluster Quorum Lease Arbitration,
 *   Per-Node Circuit Breaker & Idempotent Two-Phase Handoff Orchestration
 *   (`Runtime.emmu +cluster-quorum-failover`).
 *
 * CBMC_MUTANTS: MUTANT_CQF_WEAK_QUORUM_HALF MUTANT_CQF_ALLOW_ZERO_TENANT_LEASE MUTANT_CQF_SKIP_VOTE_SUM_CHECK MUTANT_CQF_IGNORE_HIGHER_TERM_CONFLICT MUTANT_CQF_ALLOW_STALE_OR_EQUAL_TERM MUTANT_CQF_CB_NEVER_TRIP_OPEN MUTANT_CQF_CB_BYPASS_COOLDOWN MUTANT_CQF_CB_ALLOW_MULTI_HALF_OPEN_PROBE MUTANT_CQF_TX_SKIP_SEAL_CHECK MUTANT_CQF_TX_ALLOW_STALE_TERM MUTANT_CQF_TX_ALLOW_DIGEST_CONFLICT MUTANT_CQF_TX_BREAK_LOST_ACK_IDEMPOTENCY MUTANT_CQF_TX_ALLOW_ABORT_AFTER_COMMIT MUTANT_CQF_TX_IGNORE_EXPIRED_LEASE MUTANT_CQF_TX_ALLOW_DIRECT_COMMIT_FROM_IDLE
 */

#include <assert.h>
#include <stdint.h>
#include "../../../../csrc/include/kont_emmu_cluster_quorum_failover.h"

unsigned int nondet_uint(void);
uint64_t nondet_u64(void);

int main(void) {
    /* 1. Capability bitmask invariant */
    assert(KONT_CQF_CAPS_ALL == 31u);

    /* 2. Majority quorum strictly exceeds N/2 so disjoint partitions cannot both win */
    {
        uint32_t n = (nondet_uint() % 64u) + 1u;
        uint32_t q = kont_cqf_majority_quorum(n);
        assert(2u * q > n);
        assert(q <= n);
        uint32_t va = nondet_uint() % (n + 1u);
        uint32_t vb = n - va;
        assert(!(va >= q && vb >= q));
    }

    /* 3. Quorum lease arbitration symbolic safety & fail-closed ordering */
    {
        uint64_t td = nondet_uint() % 4u;
        uint32_t cs = nondet_uint() % 10u;
        uint32_t vg = nondet_uint() % 12u;
        uint32_t cv = nondet_uint() % 12u;
        uint32_t cht = nondet_uint() & 1u;
        uint64_t cur_t = nondet_uint() % 8u;
        uint64_t prop_t = nondet_uint() % 8u;
        uint64_t cand = nondet_uint() % 4u;
        uint64_t now_ms = nondet_uint() % 1000u;
        uint64_t ttl = nondet_uint() % 4u;

        kont_cqf_quorum_result_t r = kont_cqf_evaluate_quorum_lease(
            td, cs, vg, cv, cht, cur_t, prop_t, cand, now_ms, ttl);

        assert(r.policy_bits == 0u);
        if (td == 0u) {
            assert(r.admitted == 0u && r.http_status == 403u);
        } else if (cs == 0u || cs > KONT_CQF_MAX_CLUSTER_NODES || cand == 0u || ttl == 0u) {
            assert(r.admitted == 0u && r.http_status == 400u);
        } else if (vg > cs || cv > cs || vg + cv > cs) {
            assert(r.admitted == 0u && r.http_status == 400u);
        } else if (cht != 0u) {
            assert(r.admitted == 0u && r.http_status == 409u);
        } else if (prop_t <= cur_t) {
            assert(r.admitted == 0u && r.http_status == 409u);
        } else if (vg < kont_cqf_majority_quorum(cs)) {
            assert(r.admitted == 0u && r.http_status == 503u);
        } else {
            assert(r.admitted == 1u && r.http_status == 200u);
            assert(r.granted_term == prop_t);
            assert(r.lease_expires_at_ms >= now_ms);
        }
    }

    /* 4. Per-node circuit breaker FSM symbolic safety */
    {
        uint32_t st = nondet_uint() % 4u;
        uint32_t fails = nondet_uint() % 5u;
        uint32_t thresh = nondet_uint() % 4u;
        uint64_t opened = nondet_uint() % 100u;
        uint64_t cd = nondet_uint() % 50u;
        uint64_t now_ms = nondet_uint() % 200u;
        uint32_t pinf = nondet_uint() & 1u;
        uint32_t ev = nondet_uint() % 4u;

        kont_cqf_cb_result_t cb = kont_cqf_step_circuit_breaker(
            st, fails, thresh, opened, cd, now_ms, pinf, ev);

        assert(cb.policy_bits == 0u);
        if (st > KONT_CQF_CB_HALF_OPEN || ev > KONT_CQF_CB_EV_PROBE_TICK ||
            thresh == 0u || cd == 0u) {
            assert(cb.allow_traffic == 0u && cb.http_status == 400u);
        } else if (st == KONT_CQF_CB_CLOSED && ev == KONT_CQF_CB_EV_FAILURE) {
            if (fails + 1u >= thresh) {
                assert(cb.next_state == KONT_CQF_CB_OPEN && cb.allow_traffic == 0u && cb.http_status == 503u);
            } else {
                assert(cb.next_state == KONT_CQF_CB_CLOSED && cb.allow_traffic == 1u && cb.http_status == 200u);
            }
        } else if (st == KONT_CQF_CB_OPEN) {
            uint32_t cooled = (now_ms >= opened && (now_ms - opened) >= cd) ? 1u : 0u;
            if (cooled != 0u && ev == KONT_CQF_CB_EV_PROBE_TICK) {
                assert(cb.next_state == KONT_CQF_CB_HALF_OPEN && cb.allow_traffic == 1u && cb.next_probe_inflight == 1u);
            } else {
                assert(cb.next_state == KONT_CQF_CB_OPEN && cb.allow_traffic == 0u && cb.http_status == 503u);
            }
        } else if (st == KONT_CQF_CB_HALF_OPEN && ev == KONT_CQF_CB_EV_PROBE_TICK) {
            if (pinf != 0u) {
                assert(cb.allow_traffic == 0u && cb.http_status == 503u && cb.reason_code == KONT_CQF_ERR_HALF_OPEN_BUSY);
            } else {
                assert(cb.allow_traffic == 1u && cb.http_status == 200u && cb.next_probe_inflight == 1u);
            }
        }
    }

    /* 5. Idempotent two-phase handoff transaction FSM symbolic safety */
    {
        uint64_t td = nondet_uint() % 3u;
        uint32_t phase = nondet_uint() % 5u;
        uint32_t act = nondet_uint() % 5u;
        uint32_t lv = nondet_uint() & 1u;
        uint32_t sv = nondet_uint() & 1u;
        uint64_t shi = nondet_uint() % 3u;
        uint64_t slo = nondet_uint() % 3u;
        uint64_t rhi = nondet_uint() % 3u;
        uint64_t rlo = nondet_uint() % 3u;
        uint64_t qt = nondet_uint() % 4u;
        uint64_t rt = nondet_uint() % 4u;

        kont_cqf_tx_result_t tx = kont_cqf_step_tx_phase(
            td, phase, act, lv, sv, shi, slo, rhi, rlo, qt, rt);

        assert(tx.policy_bits == 0u);
        if (td == 0u) {
            assert(tx.admitted == 0u && tx.http_status == 403u);
        } else if (phase > KONT_CQF_TX_ABORTED ||
                   act < KONT_CQF_TX_ACT_PREPARE || act > KONT_CQF_TX_ACT_ABORT ||
                   (rhi == 0u && rlo == 0u)) {
            assert(tx.admitted == 0u && tx.http_status == 400u);
        } else if (sv != 1u) {
            assert(tx.admitted == 0u && tx.http_status == 422u);
        } else if (rt == 0u || rt < qt) {
            assert(tx.admitted == 0u && tx.http_status == 409u);
        } else if (phase == KONT_CQF_TX_COMMITTED) {
            if (act == KONT_CQF_TX_ACT_COMMIT && shi == rhi && slo == rlo) {
                assert(tx.admitted == 1u && tx.http_status == 200u && tx.idempotent_replay == 1u && tx.next_phase == KONT_CQF_TX_COMMITTED);
            } else {
                assert(tx.admitted == 0u && tx.http_status == 409u);
            }
        } else if (phase == KONT_CQF_TX_ABORTED) {
            if (act == KONT_CQF_TX_ACT_ABORT && shi == rhi && slo == rlo) {
                assert(tx.admitted == 1u && tx.http_status == 200u && tx.idempotent_replay == 1u);
            } else {
                assert(tx.admitted == 0u && tx.http_status == 409u);
            }
        } else if (lv != 1u) {
            assert(tx.admitted == 0u && tx.http_status == 503u);
        } else if (phase == KONT_CQF_TX_IDLE) {
            if (act == KONT_CQF_TX_ACT_COMMIT) {
                assert(tx.admitted == 0u && tx.http_status == 409u);
            } else if (act == KONT_CQF_TX_ACT_PREPARE) {
                assert(tx.admitted == 1u && tx.http_status == 200u && tx.next_phase == KONT_CQF_TX_PREPARED);
            } else {
                assert(tx.admitted == 1u && tx.http_status == 200u && tx.next_phase == KONT_CQF_TX_ABORTED);
            }
        } else {
            /* PREPARED */
            if (shi != rhi || slo != rlo) {
                assert(tx.admitted == 0u && tx.http_status == 409u);
            } else if (act == KONT_CQF_TX_ACT_COMMIT) {
                assert(tx.admitted == 1u && tx.http_status == 200u && tx.next_phase == KONT_CQF_TX_COMMITTED);
            } else if (act == KONT_CQF_TX_ACT_PREPARE) {
                assert(tx.admitted == 1u && tx.http_status == 200u && tx.idempotent_replay == 1u);
            } else {
                assert(tx.admitted == 1u && tx.http_status == 200u && tx.next_phase == KONT_CQF_TX_ABORTED);
            }
        }
    }

    return 0;
}
