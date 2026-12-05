/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 `--z3` bounded model-checking harness for Round 15:
 *   - M7: `16 KiB`-page `128 B`-padded SPSC worker ring fit, strict alternating
 *         SPSC ownership, and exact gap-free/overlap-free slice partitioning
 *   - M5b: Native `16 KiB` VM-page unified buffer allocation alignment
 *   - M8: Triple-overlap saved latency conservation
 *
 * 8 Negative Mutants (every single one must exit rc=10):
 *   1. MUTANT_M7_ALLOW_64B_SLOT_ON_128B
 *   2. MUTANT_M7_IGNORE_PAGE_OVERFLOW
 *   3. MUTANT_M7_DISPATCH_BEFORE_ACK
 *   4. MUTANT_M7_WORKER_RUN_STALE_CMD
 *   5. MUTANT_M7_SLICE_OVERLAP
 *   6. MUTANT_M7_SLICE_DROP_TAIL
 *   7. MUTANT_M5B_ALLOW_ZERO_ALLOC
 *   8. MUTANT_M8_WRONG_SAVED_SUM
 */

#include "../../../../csrc/include/kont_spsc_worker_ring.h"
#include <assert.h>

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. M7: Single-page fit & 128B slot size check on Apple Silicon */
    assert(kont_spsc_slots_fit_single_page(12u, 128u, 16384u) == 1);
    assert(kont_spsc_slots_fit_single_page(8u, 128u, 16384u) == 1);
    assert(kont_spsc_slots_fit_single_page(8u, 64u, 16384u) == 0);
    assert(kont_spsc_slots_fit_single_page(12u, 2048u, 16384u) == 0); /* 24576 > 16384 */

    /* 2. M7: Strict alternating SPSC ownership (0 simultaneous owner!) */
    uint64_t cmd = nondet_u64();
    uint64_t ack = nondet_u64();
    __CPROVER_assume(ack < UINT64_MAX);
    int32_t d_own = kont_spsc_dispatcher_owns(cmd, ack);
    int32_t w_own = kont_spsc_worker_has_cmd(cmd, ack);
    assert(!(d_own && w_own));
    if (cmd == ack) {
        assert(d_own == 1 && w_own == 0);
    }
    if (cmd == ack + 1ULL) {
        assert(d_own == 0 && w_own == 1);
    }

    /* 3. M7: Exact gap-free & overlap-free slice partitioning (concrete workers 1..8) */
    uint32_t cnt = nondet_u32();
    __CPROVER_assume(cnt <= 512u);
    for (uint32_t w = 1u; w <= 8u; ++w) {
        uint32_t prev_hi = 0u;
        uint32_t sum_len = 0u;
        for (uint32_t wid = 0u; wid < w; ++wid) {
            uint32_t lo = 0u, hi = 0u;
            kont_spsc_slice_bounds(cnt, w, wid, &lo, &hi);
            assert(lo == prev_hi);
            assert(lo <= hi && hi <= cnt);
            sum_len += (hi - lo);
            prev_hi = hi;
        }
        assert(prev_hi == cnt);
        assert(sum_len == cnt);
    }

    /* 4. M5b: Native 16 KiB VM-page buffer alignment (never 0 bytes!) */
    assert(kont_m5b_aligned_page_bytes(0ULL, 16384ULL) == 16384ULL);
    uint64_t want = nondet_u64();
    __CPROVER_assume(want <= 67108864ULL);
    uint64_t got = kont_m5b_aligned_page_bytes(want, 16384ULL);
    assert(got >= 16384ULL && got >= want && (got % 16384ULL) == 0ULL);

    /* 5. M8: Triple-overlap saved latency conservation */
    uint64_t tg = nondet_u64();
    uint64_t tp = nondet_u64();
    uint64_t te = nondet_u64();
    __CPROVER_assume(tg <= 1000000000ULL && tp <= 1000000000ULL && te <= 1000000000ULL);
    uint64_t saved = kont_m8_overlap_saved_ns(tg, tp, te);
    uint64_t mx = (tg >= tp) ? tg : tp;
    if (te > mx) mx = te;
    assert(saved + mx == tg + tp + te);
    if (tp <= tg && te <= tg) {
        assert(saved == tp + te);
    }
    return 0;
}
