/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0035: Portable C11 Frontier Metal Fusion & High-Occupancy AMX Tile
 * Planner + Mathematical Invariant Verifier (Lean 4 Theorems 156--159;
 * Quint Spec #43).
 */

#include "kont_frontier_fusion.h"
#include "kont_internal.h"

#include <string.h>

int kont_frontier_ext_dtype_slot(kont_dtype_t w_dt) {
    switch (w_dt) {
        case KONT_DTYPE_BF16:     return 0;
        case KONT_DTYPE_FP8_E4M3: return 1;
        case KONT_DTYPE_Q8_0:     return 2;
        case KONT_DTYPE_Q4_K_M:   return 3;
        case KONT_DTYPE_Q6_K:     return 4;
        case KONT_DTYPE_MXFP4:    return 5;
        case KONT_DTYPE_PTQ1_0:   return 6;
        default:                  return -1;
    }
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

static int any_9dt_k_aligned(kont_dtype_t w_dt, uint32_t K) {
    if (K == 0u) return 0;
    switch (w_dt) {
        case KONT_DTYPE_F32:
        case KONT_DTYPE_F16:
        case KONT_DTYPE_Q4_0:
        case KONT_DTYPE_BF16:
        case KONT_DTYPE_FP8_E4M3:
        case KONT_DTYPE_Q8_0:
        case KONT_DTYPE_Q4_K_M:
        case KONT_DTYPE_Q6_K:
        case KONT_DTYPE_MXFP4:
        case KONT_DTYPE_PTQ1_0:
            break;
        default:
            return 0;
    }
    const kont_dtype_traits_t *tr = kont_dtype_traits(w_dt);
    return (tr && tr->block_elems > 0u && (K % tr->block_elems) == 0u) ? 1 : 0;
}

int kont_frontier_plan_multi_proj_9dt(uint32_t n_projs, const kont_dtype_t *dts,
                                      const uint32_t *Ns, uint32_t B, uint32_t K,
                                      uint32_t bm, uint32_t bn,
                                      kont_multi_proj_plan_t *out) {
    if (!dts || !Ns || !out || n_projs < 2u || n_projs > 4u ||
        B == 0u || K == 0u || bm == 0u || bn == 0u) return 0;
    for (uint32_t i = 0u; i < n_projs; ++i) {
        if (Ns[i] == 0u || !any_9dt_k_aligned(dts[i], K)) return 0;
    }
    memset(out, 0, sizeof(*out));
    out->tile_id = 0u;
    out->bm      = bm;
    out->bn      = bn;
    out->tgx     = bm * bn;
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

int32_t kont_verify_frontier_fusion_plan_c11(void) {
    static const kont_dtype_t ext_dts[7] = {
        KONT_DTYPE_BF16, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0,
        KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K, KONT_DTYPE_MXFP4,
        KONT_DTYPE_PTQ1_0
    };
    kont_ext_tile_plan_t tp;
    kont_multi_proj_plan_t mp;

    /* 1. Verify high-occupancy BK=64 8x32 vs tiny 1sg_8x16 boundary & full coverage */
    for (int d = 0; d < 7; ++d) {
        if (!kont_frontier_select_ext_tile(ext_dts[d], 1u, 16u, 256u, &tp) ||
            tp.tile_id != (uint32_t)KONT_EXT_TILE_1SG_8X16 || tp.grid_x * tp.bn < 16u) return 0;
        if (!kont_frontier_select_ext_tile(ext_dts[d], 8u, 256u, 256u, &tp) ||
            tp.tile_id != (uint32_t)KONT_EXT_TILE_8X32 || tp.grid_x != 8u || tp.grid_y != 1u) return 0;
        if (!kont_frontier_select_ext_tile(ext_dts[d], 16u, 273u, 256u, &tp) ||
            tp.tile_id != (uint32_t)KONT_EXT_TILE_16X64 || tp.grid_x * tp.bn < 273u) return 0;
        if (!kont_frontier_select_ext_tile(ext_dts[d], 32u, 273u, 256u, &tp) ||
            tp.tile_id != (uint32_t)KONT_EXT_TILE_32X64 || tp.grid_y != 1u) return 0;
        if (!kont_frontier_select_ext_tile(ext_dts[d], 65u, 273u, 256u, &tp) ||
            tp.tile_id != (uint32_t)KONT_EXT_TILE_64X64 || tp.grid_y != 2u) return 0;

        /* Zero-regression Fused SwiGLU bounds & coverage */
        if (!kont_frontier_select_fused_swiglu_tile(ext_dts[d], ext_dts[d], 1u, 11008u, 2048u, &tp) ||
            tp.tile_id != (uint32_t)KONT_FUSED_TILE_8X32 || tp.tgx != 128u || tp.grid_x * tp.bn < 11008u) return 0;
        if (!kont_frontier_select_fused_swiglu_tile(ext_dts[d], ext_dts[d], 16u, 273u, 256u, &tp) ||
            tp.tile_id != (uint32_t)KONT_FUSED_TILE_16X64 || tp.tgx != 128u) return 0;
        if (kont_frontier_select_fused_swiglu_tile(ext_dts[d], ext_dts[d], 17u, 256u, 256u, &tp)) return 0;
    }

    /* 2. Fail-closed heterogeneous dtype mismatch and unaligned K checks */
    if (kont_frontier_select_fused_swiglu_tile(KONT_DTYPE_BF16, KONT_DTYPE_MXFP4, 8u, 256u, 256u, &tp)) return 0;
    if (kont_frontier_select_ext_tile(KONT_DTYPE_MXFP4, 8u, 256u, 272u, &tp)) return 0;
    if (kont_frontier_select_ext_tile(KONT_DTYPE_Q4_K_M, 8u, 256u, 128u, &tp)) return 0;
    if (kont_frontier_select_ext_tile(KONT_DTYPE_F32, 8u, 256u, 256u, &tp)) return 0;

    /* 3. Multi-projection tile-boundary partition exactness (2, 3, and 4 unaligned outputs) */
    {
        kont_dtype_t dts4[4] = { KONT_DTYPE_FP8_E4M3, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_FP8_E4M3 };
        uint32_t Ns4[4] = { 1025u, 513u, 8u, 17u };
        if (!kont_frontier_plan_multi_proj(4u, dts4, Ns4, 8u, 512u, &mp)) return 0;
        /* bn=32 for B<=8: ceil(1025/32)=33, ceil(513/32)=17, ceil(8/32)=1, ceil(17/32)=1 -> total=52 */
        if (mp.tile_end[0] != 33u || mp.tile_end[1] != 50u || mp.tile_end[2] != 51u ||
            mp.tile_end[3] != 52u || mp.total_grid_x != 52u) return 0;
        uint32_t covered[4] = {0u, 0u, 0u, 0u};
        for (uint32_t tx = 0u; tx < mp.total_grid_x; ++tx) {
            uint32_t pi = (tx < mp.tile_end[0]) ? 0u
                        : ((tx < mp.tile_end[1]) ? 1u
                        : ((tx < mp.tile_end[2]) ? 2u : 3u));
            covered[pi] += mp.bn;
        }
        for (uint32_t i = 0u; i < 4u; ++i) {
            if (covered[i] < Ns4[i]) return 0;
        }
        dts4[2] = KONT_DTYPE_BF16;
        if (kont_frontier_plan_multi_proj(4u, dts4, Ns4, 8u, 512u, &mp)) return 0;
        if (kont_frontier_plan_multi_proj(1u, dts4, Ns4, 8u, 512u, &mp)) return 0;
        if (kont_frontier_plan_multi_proj(5u, dts4, Ns4, 8u, 512u, &mp)) return 0;
    }

    /* 4. Cross-backend 9-dtype heterogeneous Multi-Proj planner (ADR-0036) */
    {
        kont_dtype_t het4[4] = {
            KONT_DTYPE_MXFP4, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_BF16
        };
        uint32_t Ns_het[4] = { 273u, 137u, 19u, 65u };
        if (!kont_frontier_plan_multi_proj_9dt(4u, het4, Ns_het, 13u, 256u, 8u, 16u, &mp)) return 0;
        /* bn=16: ceil(273/16)=18, ceil(137/16)=9, ceil(19/16)=2, ceil(65/16)=5 -> total=34, grid_y=2 */
        if (mp.tile_end[0] != 18u || mp.tile_end[1] != 27u || mp.tile_end[2] != 29u ||
            mp.tile_end[3] != 34u || mp.total_grid_x != 34u || mp.grid_y != 2u) return 0;
        /* Fail-closed: K=272 violates MXFP4 block alignment (32) */
        if (kont_frontier_plan_multi_proj_9dt(4u, het4, Ns_het, 13u, 272u, 8u, 16u, &mp)) return 0;
        /* Fail-closed: K=128 violates Q4_K_M super-block alignment (256) */
        het4[1] = KONT_DTYPE_Q4_K_M;
        if (kont_frontier_plan_multi_proj_9dt(4u, het4, Ns_het, 13u, 128u, 8u, 16u, &mp)) return 0;
        if (kont_frontier_plan_multi_proj_9dt(4u, het4, Ns_het, 13u, 256u, 0u, 16u, &mp)) return 0;
    }

    return 1;
}

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
extern int32_t kont_metal_verify_frontier_fusion_0ulp(void);
extern int32_t kont_metal_verify_moe_grouped_fused_0ulp(void);
extern int32_t kont_metal_verify_mla_batched_amx_0ulp(void);
#endif

int32_t kont_verify_frontier_metal_fusion_0ulp(void) {
    if (!kont_verify_frontier_fusion_plan_c11()) return 0;
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    if (!kont_metal_verify_frontier_fusion_0ulp()) return 0;
    if (!kont_metal_verify_moe_grouped_fused_0ulp()) return 0;
    if (!kont_metal_verify_mla_batched_amx_0ulp()) return 0;
#endif
    return 1;
}
