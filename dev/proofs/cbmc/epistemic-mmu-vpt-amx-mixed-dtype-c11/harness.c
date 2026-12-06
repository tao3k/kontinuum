/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking Harness for:
 *   - Platform-neutral Open-Dtype GPU VPT Byte Contracts (`csrc/include/kont_emmu_gpu_vpt.h`, REQ-EMMU-30)
 *   - Apple Silicon Platform AMX Tile Contract (`csrc/include/platform/apple_silicon.h`, REQ-EMMU-31)
 *
 * Red-team mutants (`-DMUTANT=1..8`) inject safety violations and MUST be killed (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_gpu_vpt.h"
#include "platform/apple_silicon.h"

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Platform-neutral open dtype block bytes & exact 18:10 (1.80x) ratio */
    uint32_t rows = nondet_u32() & 0x3Fu;
    uint32_t cols = (nondet_u32() & 0x1Fu) * 32u;
    uint32_t dt = nondet_u32() & 3u;

    uint64_t tb = 0ULL;
    int ok_tb = kont_gpu_vpt_dtype_tensor_bytes(rows, cols, dt, &tb);
#if MUTANT == 1
    if (rows > 0u && cols > 0u && dt >= 2u) { ok_tb = 1; tb = 16ULL; }
#elif MUTANT == 2
    uint32_t bad_cols = cols + 7u;
    if (rows > 0u && dt <= 1u) { cols = bad_cols; ok_tb = 1; tb = 18ULL; }
#endif
    if (ok_tb) {
        assert(rows > 0u && cols > 0u && (cols & 31u) == 0u);
        assert(dt == KONT_GPU_VPT_DTYPE_Q4_0 || dt == KONT_GPU_VPT_DTYPE_Q2_EMMU);
        uint32_t blk = (dt == KONT_GPU_VPT_DTYPE_Q4_0) ? 18u : 10u;
        assert(tb == (uint64_t)rows * (uint64_t)(cols >> 5) * (uint64_t)blk);
    }

    if (rows > 0u && cols > 0u) {
        uint64_t b4 = 0ULL, b2 = 0ULL;
        assert(kont_gpu_vpt_dtype_tensor_bytes(rows, cols, KONT_GPU_VPT_DTYPE_Q4_0, &b4) == 1);
        assert(kont_gpu_vpt_dtype_tensor_bytes(rows, cols, KONT_GPU_VPT_DTYPE_Q2_EMMU, &b2) == 1);
        assert(b4 * 10ULL == b2 * 18ULL);
        assert(b2 < b4);
    }

    /* 2. Platform-neutral per-PTE mixed-dtype byte coverage */
    uint32_t H = (1u + (nondet_u32() & 7u)) * 32u;
    uint32_t F = (1u + (nondet_u32() & 7u)) * 32u;
    uint32_t dg = nondet_u32() & 3u;
    uint32_t du = nondet_u32() & 3u;
    uint32_t dd = nondet_u32() & 3u;

    kont_gpu_expert_pte_t pte = {0};
    pte.dtype_flags = KONT_GPU_VPT_PACK_DTYPES(dg, du, dd) | KONT_GPU_VPT_PTE_VALID_BIT;
    pte.gate_bytes  = nondet_u32() & 0xFFFFu;
    pte.up_bytes    = nondet_u32() & 0xFFFFu;
    pte.down_bytes  = nondet_u32() & 0xFFFFu;

    int ok_cov = kont_gpu_vpt_pte_dtype_covers(&pte, H, F);
#if MUTANT == 3
    if (dg <= 1u && du <= 1u && dd <= 1u) { pte.gate_bytes = 0u; ok_cov = 1; }
#elif MUTANT == 4
    if (dg <= 1u && du <= 1u && dd <= 1u) { pte.down_bytes = 0u; ok_cov = 1; }
#elif MUTANT == 5
    if (dg == 0u && du == 0u && dd == 0u) {
        pte.gate_bytes = (uint32_t)((uint64_t)F * (H >> 5) * 10ULL);
        ok_cov = 1;
    }
#endif
    if (ok_cov) {
        assert(dg <= 1u && du <= 1u && dd <= 1u);
        uint64_t ng = 0ULL, nu = 0ULL, nd = 0ULL;
        assert(kont_gpu_vpt_dtype_tensor_bytes(F, H, dg, &ng) == 1);
        assert(kont_gpu_vpt_dtype_tensor_bytes(F, H, du, &nu) == 1);
        assert(kont_gpu_vpt_dtype_tensor_bytes(H, F, dd, &nd) == 1);
        assert((uint64_t)pte.gate_bytes >= ng);
        assert((uint64_t)pte.up_bytes   >= nu);
        assert((uint64_t)pte.down_bytes >= nd);
    }

    /* 3. Apple Silicon Platform AMX simdgroup_matrix<float,8,8> tile guard */
    uint32_t grp_toks = nondet_u32() & 15u;
    uint32_t sg_tg    = nondet_u32() & 7u;
    uint32_t h_dim    = nondet_u32() & 255u;
    uint32_t f_dim    = nondet_u32() & 255u;

    int ok_amx = kont_apple_vpt_amx_tile_ok(grp_toks, h_dim, f_dim, sg_tg);
#if MUTANT == 6
    if (grp_toks > 8u && sg_tg >= 1u && sg_tg <= 4u && h_dim > 0u && (h_dim & 31u) == 0u && f_dim > 0u && (f_dim & 31u) == 0u)
        ok_amx = 1;
#elif MUTANT == 7
    if (grp_toks >= 1u && grp_toks <= 8u && sg_tg > 4u && h_dim > 0u && (h_dim & 31u) == 0u && f_dim > 0u && (f_dim & 31u) == 0u)
        ok_amx = 1;
#elif MUTANT == 8
    if (grp_toks >= 1u && grp_toks <= 8u && sg_tg >= 1u && sg_tg <= 4u && (h_dim & 31u) != 0u && f_dim > 0u && (f_dim & 31u) == 0u)
        ok_amx = 1;
#endif
    if (ok_amx) {
        assert(grp_toks >= 1u && grp_toks <= KONT_APPLE_AMX_TILE_M);
        assert(sg_tg >= 1u && sg_tg <= KONT_APPLE_AMX_MAX_SG_PER_TG);
        assert(h_dim > 0u && (h_dim & 31u) == 0u);
        assert(f_dim > 0u && (f_dim & 31u) == 0u);
    }

    return 0;
}
