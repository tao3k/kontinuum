/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0035: Portable C11 Frontier Metal Fusion & High-Occupancy AMX Tile
 * Planner + Mathematical Invariant Verifier (Lean 4 Theorems 156--159;
 * Quint Spec #43).
 */

#include "kont_frontier_fusion.h"
#include "kont_dtype_matrix_gen.h"
#include "kont_internal.h"

#include <string.h>

int kont_frontier_ext_dtype_slot(kont_dtype_t w_dt) {
    return kont_dtype_matrix_ext_slot(w_dt);
}

static int ext_k_aligned(kont_dtype_t w_dt, uint32_t K) {
    if (kont_frontier_ext_dtype_slot(w_dt) < 0 || K == 0u) return 0;
    const kont_dtype_traits_t *tr = kont_dtype_traits(w_dt);
    return (tr && tr->block_elems > 0u && (K % tr->block_elems) == 0u) ? 1 : 0;
}

int kont_frontier_select_ext_tile(kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K,
                                  kont_ext_tile_plan_t *out) {
    if (!out || B == 0u || N == 0u || !ext_k_aligned(w_dt, K)) return 0;
    uint32_t tid = (uint32_t)KONT_EXT_TILE_64X64;
    uint32_t bm = 64u, bn = 64u, tgx = 256u;
    if (B <= 8u) {
        if (N <= 32u) {
            tid = (uint32_t)KONT_EXT_TILE_1SG_8X16;
            bm = 8u; bn = 16u; tgx = 32u;
        } else {
            tid = (uint32_t)KONT_EXT_TILE_8X32;
            bm = 8u; bn = 32u; tgx = 128u;
        }
    } else if (B <= 16u) {
        tid = (uint32_t)KONT_EXT_TILE_16X64;
        bm = 16u; bn = 64u; tgx = 128u;
    } else if (B <= 32u) {
        tid = (uint32_t)KONT_EXT_TILE_32X64;
        bm = 32u; bn = 64u; tgx = 128u;
    }
    out->tile_id = tid;
    out->bm      = bm;
    out->bn      = bn;
    out->tgx     = tgx;
    out->grid_x  = (N + bn - 1u) / bn;
    out->grid_y  = (B + bm - 1u) / bm;
    return 1;
}

int kont_frontier_select_fused_swiglu_tile(kont_dtype_t gate_dt, kont_dtype_t up_dt,
                                           uint32_t B, uint32_t F, uint32_t H,
                                           kont_ext_tile_plan_t *out) {
    if (!out || gate_dt != up_dt || B == 0u || B > 16u || F == 0u || !ext_k_aligned(gate_dt, H)) {
        return 0;
    }
    /* Hardware-proven zero-regression fused Gate+Up+SwiGLU policy (ADR-0035):
     *   - B <= 8      -> 8x32 (BK=64, 128B BF16 cache lines, 2 accum/sg, 10.9 KB TG SRAM)
     *   - 9 <= B <= 16 -> 16x64 (BK=32, 64-col weight reuse, 11.5 KB TG SRAM)
     *   - B >= 17     -> routes to unfused 32x64/64x64 AMX prefill (zero register spill!) */
    uint32_t tid = (B <= 8u) ? (uint32_t)KONT_FUSED_TILE_8X32 : (uint32_t)KONT_FUSED_TILE_16X64;
    uint32_t bm  = (B <= 8u) ? 8u  : 16u;
    uint32_t bn  = (B <= 8u) ? 32u : 64u;
    uint32_t tgx = 128u;
    out->tile_id = tid;
    out->bm      = bm;
    out->bn      = bn;
    out->tgx     = tgx;
    out->grid_x  = (F + bn - 1u) / bn;
    out->grid_y  = (B + bm - 1u) / bm;
    return 1;
}

int kont_frontier_plan_multi_proj(uint32_t n_projs, const kont_dtype_t *dts,
                                  const uint32_t *Ns, uint32_t B, uint32_t K,
                                  kont_multi_proj_plan_t *out) {
    if (!dts || !Ns || !out || n_projs < 2u || n_projs > 4u || B == 0u || B > 48u) return 0;
    kont_dtype_t dt0 = dts[0];
    if (!ext_k_aligned(dt0, K)) return 0;
    for (uint32_t i = 0u; i < n_projs; ++i) {
        if (dts[i] != dt0 || Ns[i] == 0u) return 0;
    }

    uint32_t tid = (uint32_t)KONT_FUSED_TILE_32X64;
    uint32_t bm = 32u, bn = 64u, tgx = 128u;
    if (B <= 8u) {
        tid = (uint32_t)KONT_FUSED_TILE_8X32;
        bm = 8u; bn = 32u;
    } else if (B <= 16u) {
        tid = (uint32_t)KONT_FUSED_TILE_16X64;
        bm = 16u; bn = 64u;
    }

    memset(out, 0, sizeof(*out));
    out->tile_id = tid;
    out->bm      = bm;
    out->bn      = bn;
    out->tgx     = tgx;
    out->n_projs = n_projs;
    uint32_t cum = 0u;
    for (uint32_t i = 0u; i < n_projs; ++i) {
        uint32_t ti = (Ns[i] + bn - 1u) / bn;
        if (ti == 0u || cum > UINT32_MAX - ti) return 0;
        cum += ti;
        out->N[i]        = Ns[i];
        out->tile_end[i] = cum;
    }
    for (uint32_t i = n_projs; i < 4u; ++i) {
        out->N[i]        = 0u;
        out->tile_end[i] = cum;
    }
    out->total_grid_x = cum;
    out->grid_y       = (B + bm - 1u) / bm;
    return 1;
}
