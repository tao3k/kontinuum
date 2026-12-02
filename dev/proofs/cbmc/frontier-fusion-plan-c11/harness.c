/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Cross-Backend 9-Dtype Heterogeneous Frontier Fusion Planner (`frontier_fusion_plan.c`,
 *   ADR-0035 & ADR-0036).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check --div-by-zero-check --unwind 8
 * CBMC_MUTANTS: MUTANT_SKIP_K_ALIGN MUTANT_OFF_BY_ONE_GRID MUTANT_DROP_LAST_PROJ
 */

#include <assert.h>
#include <stdint.h>

#include "kont_frontier_fusion.h"
#include "dtype_traits.c"
#include "frontier_fusion_plan.c"

extern uint32_t nondet_uint32(void);

static kont_dtype_t pick_9dt(uint32_t idx) {
    switch (idx) {
        case 0u: return KONT_DTYPE_F32;
        case 1u: return KONT_DTYPE_F16;
        case 2u: return KONT_DTYPE_Q4_0;
        case 3u: return KONT_DTYPE_BF16;
        case 4u: return KONT_DTYPE_FP8_E4M3;
        case 5u: return KONT_DTYPE_Q8_0;
        case 6u: return KONT_DTYPE_Q4_K_M;
        case 7u: return KONT_DTYPE_Q6_K;
        default: return KONT_DTYPE_MXFP4;
    }
}

int main(void) {
    /* 1. Symbolic heterogeneous 9-dtype Multi-Proj planner verification */
    uint32_t n_projs = nondet_uint32();
    __CPROVER_assume(n_projs >= 2u && n_projs <= 4u);

    kont_dtype_t dts[4];
    uint32_t Ns[4];
    for (uint32_t i = 0u; i < 4u; ++i) {
        uint32_t di = nondet_uint32();
        __CPROVER_assume(di < 9u);
        dts[i] = pick_9dt(di);
        Ns[i]  = nondet_uint32();
        /* Realistic positive widths up to 262,144 (avoids trivial huge-N wrap noise) */
        __CPROVER_assume(Ns[i] >= 1u && Ns[i] <= 262144u);
    }

    uint32_t B = nondet_uint32();
    uint32_t K = nondet_uint32();
    __CPROVER_assume(B >= 1u && B <= 1024u);
    __CPROVER_assume(K >= 1u && K <= 65536u);

    kont_multi_proj_plan_t mp;
    int ok = kont_frontier_plan_multi_proj_9dt(n_projs, dts, Ns, B, K, 8u, 16u, &mp);

    /* Compute independent oracle for per-projection K alignment */
    int all_aligned = 1;
    for (uint32_t i = 0u; i < n_projs; ++i) {
        const kont_dtype_traits_t *tr = kont_dtype_traits(dts[i]);
        if (!tr || tr->block_elems == 0u || (K % tr->block_elems) != 0u) {
            all_aligned = 0;
        }
    }
#ifdef MUTANT_SKIP_K_ALIGN
    ok = 1;
#endif
    assert(ok == all_aligned);

    if (ok) {
        /* Verify strictly increasing cumulative tile boundaries and full bijection */
        assert(mp.bm == 8u && mp.bn == 16u);
        assert(mp.grid_y * mp.bm >= B);
        uint32_t total = mp.total_grid_x;
#ifdef MUTANT_OFF_BY_ONE_GRID
        if (total > 0u) total -= 1u;
#endif
#ifdef MUTANT_DROP_LAST_PROJ
        total = mp.tile_end[n_projs - 2u];
#endif
        uint32_t prev = 0u;
        for (uint32_t i = 0u; i < n_projs; ++i) {
            assert(mp.tile_end[i] > prev);
            uint32_t tiles_i = mp.tile_end[i] - prev;
            assert(tiles_i * 16u >= Ns[i]);
            assert((tiles_i - 1u) * 16u < Ns[i]);
            prev = mp.tile_end[i];
        }
        assert(total == prev);

        /* Symbolic column lookup: any (pi, col < Ns[pi]) maps inside [prev_end, tile_end[pi]) < total */
        uint32_t pi = nondet_uint32();
        __CPROVER_assume(pi < n_projs);
        uint32_t col = nondet_uint32();
        __CPROVER_assume(col < Ns[pi]);
        uint32_t base = (pi == 0u) ? 0u : mp.tile_end[pi - 1u];
        uint32_t gx   = base + (col / 16u);
        assert(gx >= base && gx < mp.tile_end[pi] && gx < total);
    }

    /* 2. Symbolic 5-tile extended Metal selector completeness */
    uint32_t e_idx = nondet_uint32();
    __CPROVER_assume(e_idx >= 3u && e_idx <= 8u);
    kont_dtype_t edt = pick_9dt(e_idx);
    uint32_t Ne = nondet_uint32();
    __CPROVER_assume(Ne >= 1u && Ne <= 262144u);
    kont_ext_tile_plan_t tp;
    int eok = kont_frontier_select_ext_tile(edt, B, Ne, K, &tp);
    const kont_dtype_traits_t *etr = kont_dtype_traits(edt);
    int e_aligned = (etr && etr->block_elems > 0u && (K % etr->block_elems) == 0u) ? 1 : 0;
    assert(eok == e_aligned);
    if (eok) {
        assert(tp.bm > 0u && tp.bn > 0u);
        assert(tp.grid_x * tp.bn >= Ne);
        assert(tp.grid_y * tp.bm >= B);
    }
    return 0;
}
