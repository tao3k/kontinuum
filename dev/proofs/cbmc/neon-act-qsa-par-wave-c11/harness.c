/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model-Checking Harness for Single-Host NEON Activations,
 * 4-Head Register-Tiled QSA Scoring, and Parallel Pass-3 Wave Dispatch
 * (`csrc/include/kont_hotpath_kernels.h`, ADR-0084).
 */

#include <assert.h>
#include <stdint.h>

#include "../../../../csrc/include/kont_hotpath_kernels.h"

extern int32_t  nondet_i32(void);
extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. Tanh binary32 saturation threshold strictly >= 9.010 (9010 milli). */
    int32_t az = nondet_i32();
    if (az >= 0 && az <= 20000) {
        int32_t sat = kont_act_tanh_saturates_milli(az);
        if (az < 9010) assert(sat == 0);
        else assert(sat == 1);
    }

    /* 2. Softcap fail-closed bypass on cap <= 0 (zero div-by-zero). */
    int32_t cap = nondet_i32();
    if (cap >= -1000 && cap <= 100000) {
        int32_t en = kont_act_softcap_enabled_milli(cap);
        assert(en == ((cap > 0) ? 1 : 0));
    }

    /* 3. Overflow-free symmetric SiLU denominator strictly >= 1000. */
    uint32_t em = nondet_u32();
    if (em <= 1000u) {
        uint32_t den = kont_act_silu_denom_milli(em);
        assert(den >= 1000u);
        assert(den == 1000u + em);
    }

    /* 4. 4-head register-tiled QSA exact head coverage (no dropped remainder!). */
    uint32_t nh = nondet_u32();
    if (nh <= 128u) {
        assert(kont_qsa_tiled_heads_covered(nh) == nh);
    }

    /* 5. QSA ReLU clamp strictly non-negative. */
    int32_t d = nondet_i32();
    if (d >= -100000 && d <= 100000) {
        int32_t r = kont_qsa_relu_i32(d);
        assert(r >= 0);
        if (d > 0) assert(r == d);
        else assert(r == 0);
    }

    /* 6. Parallel Pass-3 worker slice disjointness & full coverage over [0, num_reqs). */
    uint32_t n_workers = nondet_u32();
    uint32_t num_reqs = nondet_u32();
    uint32_t w = nondet_u32();
    if (n_workers >= 1u && n_workers <= 16u && num_reqs >= 1u && num_reqs <= 64u && w < n_workers) {
        uint32_t lo = 0u, hi = 0u;
        kont_pass3_worker_slice(w, n_workers, num_reqs, &lo, &hi);
        assert(lo <= hi && hi <= num_reqs);
        if (w == 0u) assert(lo == 0u);
        if (w + 1u == n_workers) assert(hi == num_reqs);
        if (w + 1u < n_workers) {
            uint32_t lo_next = 0u, hi_next = 0u;
            kont_pass3_worker_slice(w + 1u, n_workers, num_reqs, &lo_next, &hi_next);
            assert(hi == lo_next);
        }
    }

    /* 7. Parallel Pass-3 single-request inline gate (`n_host_samp < 2 -> 0`). */
    uint32_t n_hs = nondet_u32();
    uint64_t ops = nondet_u64();
    uint64_t thr = 65536ULL;
    if (n_hs <= 64u) {
        int32_t par = kont_pass3_should_parallel(n_hs, ops, thr);
        if (n_hs < 2u || ops < thr) assert(par == 0);
        else assert(par == 1);
    }

    return 0;
}
