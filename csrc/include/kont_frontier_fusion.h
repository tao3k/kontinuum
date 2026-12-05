/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0035: Portable C11 Frontier Metal Fusion & High-Occupancy AMX Tile
 * Planning Contracts (Lean 4 Theorems 156--159; Quint Spec #43).
 *
 * Pure geometry-driven `(B, N, K)` tile selection and multi-projection
 * tile-boundary partitioning (zero model-name hardcoding, zero alignment
 * assumptions on `N_i`, fail-closed block-alignment and dtype-match checks).
 */

#ifndef KONT_FRONTIER_FUSION_H
#define KONT_FRONTIER_FUSION_H

#include "kont_tensor.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    KONT_EXT_TILE_1SG_8X16 = 0,
    KONT_EXT_TILE_8X32     = 1,
    KONT_EXT_TILE_16X64    = 2,
    KONT_EXT_TILE_32X64    = 3,
    KONT_EXT_TILE_64X64    = 4,
    KONT_EXT_TILE_COUNT    = 5
} kont_ext_tile_id_t;

typedef enum {
    KONT_FUSED_TILE_8X32  = 0,
    KONT_FUSED_TILE_16X64 = 1,
    KONT_FUSED_TILE_32X64 = 2,
    KONT_FUSED_TILE_COUNT = 3
} kont_fused_tile_id_t;

typedef struct {
    uint32_t tile_id;
    uint32_t bm;
    uint32_t bn;
    uint32_t tgx;
    uint32_t grid_x;
    uint32_t grid_y;
} kont_ext_tile_plan_t;

typedef struct {
    uint32_t tile_id;
    uint32_t bm;
    uint32_t bn;
    uint32_t tgx;
    uint32_t n_projs;
    uint32_t N[4];
    uint32_t tile_end[4];
    uint32_t total_grid_x;
    uint32_t grid_y;
} kont_multi_proj_plan_t;

/* Canonical slot index [0..5] for the 6 extended frontier weight dtypes
 * (`BF16`, `FP8_E4M3`, `Q8_0`, `Q4_K_M`, `Q6_K`, `MXFP4`), or -1 otherwise. */
int kont_frontier_ext_dtype_slot(kont_dtype_t w_dt);

/* Pure geometry-driven 5-tile AMX selector for extended frontier GEMM.
 * Returns 1 on valid `(w_dt, B, N, K)` (with `K % block_elems == 0`), 0 fail-closed. */
int kont_frontier_select_ext_tile(kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K,
                                  kont_ext_tile_plan_t *out);

/* Pure geometry-driven 3-tile selector for fused `Gate + Up + SwiGLU` (`B <= 48`).
 * Requires matching extended `gate_dt == up_dt` and `K % block_elems == 0`. */
int kont_frontier_select_fused_swiglu_tile(kont_dtype_t gate_dt, kont_dtype_t up_dt,
                                           uint32_t B, uint32_t F, uint32_t H,
                                           kont_ext_tile_plan_t *out);

/* Tile-boundary-safe multi-output projection planner (`n_projs in [2, 4]`, `B <= 48`).
 * Requires all `n_projs` dtypes to be identical extended frontier dtypes and
 * `K % block_elems == 0`. Supports arbitrary unaligned `N[i] > 0`. */
int kont_frontier_plan_multi_proj(uint32_t n_projs, const kont_dtype_t *dts,
                                  const uint32_t *Ns, uint32_t B, uint32_t K,
                                  kont_multi_proj_plan_t *out);

/* Cross-backend 9-dtype heterogeneous multi-projection planner (ADR-0036):
 * Supports ALL 9 weight dtypes (`F32`, `F16`, `Q4_0`, `BF16`, `FP8_E4M3`,
 * `Q8_0`, `Q4_K_M`, `Q6_K`, `MXFP4`), arbitrary unaligned `Ns[i] > 0`, and
 * heterogeneous per-projection dtypes (`dts[i]` may differ across projections)
 * under any fixed CTA tile `(bm, bn)` (e.g. CUDA `BM=8, BN=16`). Fail-closed
 * whenever any projection violates `K % block_elems(dts[i]) == 0`. */
int kont_frontier_plan_multi_proj_9dt(uint32_t n_projs, const kont_dtype_t *dts,
                                      const uint32_t *Ns, uint32_t B, uint32_t K,
                                      uint32_t bm, uint32_t bn,
                                      kont_multi_proj_plan_t *out);

/* Portable C11 plan-invariant self-verifier (runs on all POSIX/Linux/macOS CI). */
int32_t kont_verify_frontier_fusion_plan_c11(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_FRONTIER_FUSION_H */
