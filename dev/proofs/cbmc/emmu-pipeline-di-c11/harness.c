/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking + 8 Red-Team Adversarial Mutants for ADR-0097:
 *   Verifies production `csrc/include/kont_simd_emmu_pipeline.h` directly!
 */

#include <assert.h>
#include <stdint.h>
#include "kont_simd_emmu_pipeline.h"

extern uint32_t nondet_u32(void);
extern int32_t  nondet_i32(void);

int main(void) {
    /* 1. Fused Plane-A -> Plane-B admission invariants */
    uint32_t blk_dom  = nondet_u32();
    uint32_t wave_dom = nondet_u32();
    uint32_t seq_ver  = nondet_u32();
    uint32_t blk_idx  = nondet_u32();
    uint32_t n_blocks = nondet_u32();
    uint32_t n_sink   = nondet_u32();
    uint32_t n_local  = nondet_u32();
    int32_t  u_milli  = nondet_i32();
    int32_t  t_milli  = nondet_i32();

    __CPROVER_assume(n_blocks >= 4u && n_blocks <= 64u);
    __CPROVER_assume(blk_idx < n_blocks);
    __CPROVER_assume(n_sink <= 4u && n_local <= 4u);

    int adm = kont_emmu_pipe_block_admitted(blk_dom, wave_dom, seq_ver,
                                            blk_idx, n_blocks, n_sink, n_local,
                                            u_milli, t_milli);

    /* Red-Team #1: Cross-tenant or zero-domain MUST NEVER be admitted, even in sink! */
    if (wave_dom == 0u || blk_dom != wave_dom) {
        assert(adm == 0);
    }
    /* Red-Team #2: Dirty Seqlock/DRed (`(seq_ver & 3) != 0`) MUST NEVER be admitted! */
    if ((seq_ver & 3u) != 0u) {
        assert(adm == 0);
    }
    /* Blue-Team #1: Eligible sink/local/hot blocks MUST be retained (zero false negatives)! */
    if (wave_dom > 0u && blk_dom == wave_dom && (seq_ver & 3u) == 0u) {
        if (blk_idx < n_sink) assert(adm == 1);
        if (blk_idx + n_local >= n_blocks) assert(adm == 1);
        if (u_milli >= t_milli) assert(adm == 1);
    }

    /* 2. Dual-Engine CPU-EMMU / GPU-VPT Overlap Causality */
    uint32_t cd = nondet_u32(), gd = nondet_u32();
    uint32_t we = nondet_u32(), fe = nondet_u32();
    uint32_t cr = nondet_u32(), gr = nondet_u32();
    int ov = kont_emmu_dual_engine_overlap_admissible(wave_dom, cd, gd, we, fe, cr, gr);
    if (wave_dom == 0u || cd != wave_dom || gd != wave_dom) assert(ov == 0);
    if (fe != we) assert(ov == 0);
    if (cr == 0u || gr == 0u || cr == gr) assert(ov == 0);
    if (wave_dom > 0u && cd == wave_dom && gd == wave_dom && fe == we && cr > 0u && gr > 0u && cr != gr) {
        assert(ov == 1);
    }

    /* 3. Explicit Yuanxu Runtime DI Admission (zero `mode: auto`) */
    uint32_t explicit_mode = nondet_u32();
    uint32_t decl_mask     = nondet_u32();
    uint32_t sel_mask      = nondet_u32();
    int di = kont_emmu_runtime_di_admissible(explicit_mode, decl_mask, sel_mask);
    if (explicit_mode != 1u) assert(di == 0);
    if ((sel_mask & ~decl_mask) != 0u) assert(di == 0);
    if (explicit_mode == 1u && (sel_mask & ~decl_mask) == 0u) assert(di == 1);

    return 0;
}
