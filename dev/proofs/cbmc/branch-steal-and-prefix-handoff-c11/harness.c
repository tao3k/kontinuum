/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bit-accurate CBMC 6.11.0 `--z3` + exact SAT harness for Round 10
 * (`csrc/include/kont_branch_steal.h`):
 *   1. 64-bit lease word pack/unpack roundtrip & zero bit-field overlap.
 *   2. Single-winner CAS mutual exclusion (remote steal vs steal vs local resume).
 *   3. Strict monotonic 16-bit generation increment & 0xFFFF wrap fail-closed.
 *   4. Monotonic `race_epoch` fence & dirty retraction rejection.
 *   5. `STOLEN_REMOTE` detaches local 4-domain QSBR pin (`holds == 0`).
 *   6. Disconnect-mid-steal reclaim & race cancel permanently reject late result.
 *   7. `H14b` suffix transfer plan exact sum `start + missing == total` & 0 full hit.
 *   8. `H14b` multi-peer prefix-affinity selector (`argmax` eligible, never dead/retracted).
 *
 * Negative mutants (8/8 MUST fail with rc=10):
 *   -DMUTANT_ALLOW_DOUBLE_STEAL
 *   -DMUTANT_SKIP_GEN_INC
 *   -DMUTANT_ALLOW_STALE_EPOCH
 *   -DMUTANT_STEAL_DIRTY_BRANCH
 *   -DMUTANT_ACCEPT_LATE_AFTER_RECLAIM
 *   -DMUTANT_KEEP_QSBR_PIN_ON_STOLEN
 *   -DMUTANT_SUFFIX_DROP_ONE_BLOCK
 *   -DMUTANT_PICK_DEAD_PEER
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_branch_steal.h"

extern uint8_t  nondet_u8(void);
extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

static void check_pack_and_steal_fsm(void) {
    uint32_t st = nondet_u32();
    uint32_t dirty = nondet_u32();
    uint32_t gen = nondet_u32();
    uint64_t ep = nondet_u64();
    uint64_t cur_ep = nondet_u64();
    __CPROVER_assume(st <= KONT_BS_ABORTED);
    __CPROVER_assume(dirty <= 1u);
    __CPROVER_assume(gen <= KONT_BS_MAX_GEN);
    __CPROVER_assume(ep <= KONT_BS_EPOCH_MASK);
    __CPROVER_assume(cur_ep <= KONT_BS_EPOCH_MASK);

    uint64_t w = kont_bs_pack_word(st, dirty, gen, ep);
    assert(kont_bs_word_state(w) == st);
    assert(kont_bs_word_dirty(w) == dirty);
    assert(kont_bs_word_gen(w) == gen);
    assert(kont_bs_word_epoch(w) == ep);

    uint64_t w_stolen = 0ULL;
    int32_t rc_s = kont_bs_next_steal(w, cur_ep, &w_stolen);
    if (rc_s == KONT_BS_ST_OK) {
        assert(st == KONT_BS_PARKED);
        assert(dirty == 0u);
        assert(ep >= cur_ep);
        assert(gen < KONT_BS_MAX_GEN);
        assert(kont_bs_word_state(w_stolen) == KONT_BS_STOLEN_REMOTE);
        assert(kont_bs_word_gen(w_stolen) == gen + 1u);
        assert(kont_bs_holds_local_qsbr_pin(w) == 1);
        assert(kont_bs_holds_local_qsbr_pin(w_stolen) == 0);

        /* Single-winner mutual exclusion after steal! */
        uint64_t dummy = 0ULL;
        assert(kont_bs_next_steal(w_stolen, 0ULL, &dummy) != KONT_BS_ST_OK);
        assert(kont_bs_next_local_resume(w_stolen, 0ULL, &dummy) != KONT_BS_ST_OK);

        /* Disconnect-mid-steal reclaim permanently blocks late thief result! */
        uint64_t now_ns = nondet_u64();
        uint64_t dl_ns = nondet_u64();
        uint64_t w_rec = 0ULL;
        if (kont_bs_next_reclaim(w_stolen, now_ns, dl_ns, &w_rec) == KONT_BS_ST_OK) {
            assert(now_ns >= dl_ns);
            assert(kont_bs_word_state(w_rec) == KONT_BS_ABORTED);
            assert(kont_bs_next_accept_result(w_rec, gen + 1u, ep, 0ULL, &dummy) != KONT_BS_ST_OK);
        }

        /* Race-epoch fence cancel permanently blocks late thief result! */
        uint64_t fence_ep = nondet_u64();
        __CPROVER_assume(fence_ep <= KONT_BS_EPOCH_MASK);
        uint64_t w_can = 0ULL;
        if (kont_bs_next_cancel(w_stolen, fence_ep, &w_can) == KONT_BS_ST_OK) {
            assert(ep < fence_ep);
            assert(kont_bs_word_state(w_can) == KONT_BS_ABORTED);
            assert(kont_bs_next_accept_result(w_can, gen + 1u, ep, 0ULL, &dummy) != KONT_BS_ST_OK);
        }

        /* Double-commit prevention: accepting result once blocks a duplicate! */
        uint64_t w_done = 0ULL;
        if (kont_bs_next_accept_result(w_stolen, gen + 1u, ep, cur_ep, &w_done) == KONT_BS_ST_OK) {
            assert(kont_bs_word_state(w_done) == KONT_BS_COMPLETED);
            assert(kont_bs_next_accept_result(w_done, gen + 1u, ep, 0ULL, &dummy) != KONT_BS_ST_OK);
        }
    }

    /* Local resume blocks subsequent remote steal! */
    uint64_t w_loc = 0ULL;
    if (kont_bs_next_local_resume(w, cur_ep, &w_loc) == KONT_BS_ST_OK) {
        uint64_t dummy = 0ULL;
        assert(kont_bs_holds_local_qsbr_pin(w_loc) == 0);
        assert(kont_bs_next_steal(w_loc, 0ULL, &dummy) != KONT_BS_ST_OK);
    }
}

static void check_prefix_handoff_and_peer_select(void) {
    uint32_t total = nondet_u32();
    uint32_t mlen = nondet_u32();
    __CPROVER_assume(total <= 65536u);
    uint32_t start = 0u, miss = 0u;
    kont_bs_plan_suffix_transfer(total, mlen, &start, &miss);
    assert(start <= total);
    assert(start + miss == total);
    if (mlen >= total) {
        assert(miss == 0u);
    }

    uint8_t live[6];
    uint8_t ret[6];
    uint32_t mls[6];
    uint32_t n = nondet_u32();
    __CPROVER_assume(n <= 6u);
    for (uint32_t i = 0u; i < n; ++i) {
        live[i] = nondet_u8();
        ret[i] = nondet_u8();
        mls[i] = nondet_u32();
    }
    int32_t best = kont_bs_select_best_peer(n, live, ret, mls);
    if (best >= 0) {
        uint32_t b = (uint32_t)best;
        assert(b < n);
        assert(live[b] != 0u && ret[b] == 0u);
        for (uint32_t j = 0u; j < n; ++j) {
            if (live[j] != 0u && ret[j] == 0u) {
                assert(mls[j] <= mls[b]);
            }
        }
    } else {
        for (uint32_t j = 0u; j < n; ++j) {
            assert(live[j] == 0u || ret[j] != 0u);
        }
    }
}

int main(void) {
    check_pack_and_steal_fsm();
    check_prefix_handoff_and_peer_select();
    return 0;
}
