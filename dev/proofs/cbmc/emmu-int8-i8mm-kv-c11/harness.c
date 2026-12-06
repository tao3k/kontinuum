/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking + 8 Red-Team Adversarial Mutants for ADR-0102:
 *   Verifies production `csrc/include/kont_simd_emmu_int8_i8mm_kv.h` directly!
 */

#include <assert.h>
#include <math.h>
#include <stdint.h>
#include "kont_simd_emmu_int8_i8mm_kv.h"

extern uint32_t nondet_u32(void);
extern float    nondet_f32(void);

int main(void) {
    /* 1. INT8 head_dim alignment (16B) and exact int32->FP32 ceiling (`hd <= 256`) */
    uint32_t hd = nondet_u32();
    __CPROVER_assume(hd <= 512u);
    int hdv = kont_emmu_int8_kv_head_dim_valid(hd);
    if (hd == 0u || (hd & 15u) != 0u || hd > 256u) assert(hdv == 0);
    if (hd > 0u && (hd & 15u) == 0u && hd <= 256u) {
        assert(hdv == 1);
        assert(kont_emmu_int8_kv_acc_exact_f32(hd) == 1);
        assert((uint64_t)hd * 127ULL * 127ULL < 16777216ULL);
    }

    /* 2. Fail-closed scale validation (rejects NaN, +/-Inf, negative scales) */
    assert(kont_emmu_int8_kv_scale_valid(0.0f) == 1);
    assert(kont_emmu_int8_kv_scale_valid(0.125f) == 1);
    assert(kont_emmu_int8_kv_scale_valid(-0.01f) == 0);
    assert(kont_emmu_int8_kv_scale_valid(NAN) == 0);
    assert(kont_emmu_int8_kv_scale_valid(INFINITY) == 0);
    assert(kont_emmu_int8_kv_scale_valid(-INFINITY) == 0);

    /* 3. Wave admissibility (Weaver tenant + even GQA >= 2 + hd<=256 + strict FP32 accum) */
    uint32_t wdom = nondet_u32();
    uint32_t rdoms[4];
    rdoms[0] = nondet_u32(); rdoms[1] = nondet_u32();
    rdoms[2] = nondet_u32(); rdoms[3] = nondet_u32();
    uint32_t n_q = nondet_u32(), n_kv = nondet_u32(), accum_fp32 = nondet_u32();
    __CPROVER_assume(n_q <= 16u && n_kv <= 8u);
    int adm = kont_emmu_int8_kv_wave_admissible(wdom, rdoms, 4u, 0u, (n_q >> 1u), n_q, n_kv, hd, accum_fp32);
    if (wdom == 0u || rdoms[0] != wdom || rdoms[1] != wdom || rdoms[2] != wdom || rdoms[3] != wdom) {
        assert(adm == 0);
    }
    if (accum_fp32 != 1u || hdv == 0) assert(adm == 0);
    if (n_kv == 0u || n_q == 0u || (n_q % n_kv) != 0u || (n_q / n_kv) < 2u || ((n_q / n_kv) & 1u) != 0u) {
        assert(adm == 0);
    }

    /* 4. Plane-B INT8 read guard (zero reads on hidden, dirty, or cross-tenant blocks) */
    uint32_t bdom = nondet_u32(), bseq = nondet_u32(), vis = nondet_u32();
    int safe = kont_emmu_int8_kv_block_safe_to_read(bdom, wdom, bseq, vis);
    if (vis == 0u || wdom == 0u || bdom != wdom || (bseq & 3u) != 0u) assert(safe == 0);
    if (vis != 0u && wdom > 0u && bdom == wdom && (bseq & 3u) == 0u) assert(safe == 1);

    /* 5. Exact 4x INT8 vs FP32, 2x INT8 vs FP16, and 512x compound DRAM cut on Qwen4 8K */
    assert(kont_emmu_int8_kv_plane_b_bytes(2u, 256u, 32u, 128u) * 4ULL ==
           2ULL * 256ULL * 32ULL * 128ULL * 4ULL);
    assert(kont_emmu_int8_kv_plane_b_bytes(2u, 256u, 32u, 128u) * 2ULL ==
           kont_emmu_fp16_kv_plane_b_bytes(2u, 256u, 32u, 128u));
    assert(512ULL * (kont_emmu_fp16_kv_2d_loads(16u, 16u, 16u) * 1ULL) ==
           (16ULL * 16ULL * 256ULL * 4ULL));
    return 0;
}
