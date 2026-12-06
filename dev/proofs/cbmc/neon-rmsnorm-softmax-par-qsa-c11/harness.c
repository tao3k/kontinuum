/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking Harness for Hardware-Pairwise NEON RMSNorm,
 * 16-Wide Estrin Softmax, and Multi-Core Parallel QSA Block Scoring
 * (`csrc/include/kont_hotpath_kernels.h`, ADR-0085).
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_hotpath_kernels.h"

extern int32_t  nondet_i32(void);
extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. Exact pairwise 4-lane reduction tree structure (`(a,b) + (c,d)`). */
    int32_t a = nondet_i32(), b = nondet_i32(), c = nondet_i32(), d = nondet_i32();
    if (a >= -100 && a <= 100 && b >= -100 && b <= 100 &&
        c >= -100 && c <= 100 && d >= -100 && d <= 100) {
        int32_t ref_tag = (a * 7 + b) * 13 + (c * 7 + d);
        assert(kont_rms_pairwise4_tag(a, b, c, d) == ref_tag);
    }

    /* 2. RMSNorm positive epsilon guard (`eps > 0`). */
    int32_t eps = nondet_i32();
    if (eps >= -100 && eps <= 1000) {
        assert(kont_rms_eps_valid_milli(eps) == ((eps > 0) ? 1 : 0));
    }

    /* 3. Softmax non-empty length guard & max-shift `x - max_val <= 0`. */
    uint32_t len = nondet_u32();
    assert(kont_softmax_len_valid(len) == ((len > 0u) ? 1 : 0));
    int32_t x = nondet_i32(), mv = nondet_i32();
    if (x >= -10000 && x <= 10000 && mv >= -10000 && mv <= 10000 && x <= mv) {
        int32_t sh = kont_softmax_shifted_logit(x, mv);
        assert(sh <= 0);
        assert(sh == x - mv);
    }

    /* 4. Multi-core parallel QSA worker slice disjointness & full coverage. */
    uint32_t n_workers = nondet_u32();
    uint32_t n_mid = nondet_u32();
    uint32_t w = nondet_u32();
    if (n_workers >= 1u && n_workers <= 16u && n_mid >= 1u && n_mid <= 64u && w < n_workers) {
        uint32_t lo = 0u, hi = 0u;
        kont_par_qsa_worker_slice(w, n_workers, n_mid, &lo, &hi);
        assert(lo <= hi && hi <= n_mid);
        if (w == 0u) assert(lo == 0u);
        if (w + 1u == n_workers) assert(hi == n_mid);
        if (w + 1u < n_workers) {
            uint32_t lo_next = 0u, hi_next = 0u;
            kont_par_qsa_worker_slice(w + 1u, n_workers, n_mid, &lo_next, &hi_next);
            assert(hi == lo_next);
        }
    }

    /* 5. Parallel QSA inline gate (`n_mid < 2 -> 0`). */
    uint32_t nm = nondet_u32();
    uint64_t ops = nondet_u64();
    uint64_t thr = 1048576ULL;
    if (nm <= 64u) {
        int32_t par = kont_par_qsa_should_parallel(nm, ops, thr);
        if (nm < 2u || ops < thr) assert(par == 0);
        else assert(par == 1);
    }

    /* 6. Parallel QSA relative score slot `g - sink_end < n_mid`. */
    uint32_t sink_end = nondet_u32();
    uint32_t g = nondet_u32();
    uint32_t local_start = nondet_u32();
    if (sink_end <= 64u && local_start <= 128u && sink_end < local_start &&
        g >= sink_end && g < local_start) {
        uint32_t slot = kont_par_qsa_score_slot(g, sink_end);
        assert(slot == g - sink_end);
        assert(slot < local_start - sink_end);
    }

    return 0;
}
