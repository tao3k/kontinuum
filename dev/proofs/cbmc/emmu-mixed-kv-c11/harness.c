/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking + 8 Red-Team Adversarial Mutants for ADR-0103:
 *   Verifies production `csrc/include/kont_simd_emmu_mixed_kv.h` directly!
 */

#include <assert.h>
#include <stdint.h>
#include "kont_simd_emmu_mixed_kv.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Red-Team RT-1/RT-2: Tier policy (sink/local MUST stay Q8_HOT; tier <= 1) */
    uint32_t tier = nondet_u32(), blk = nondet_u32(), nb = nondet_u32();
    uint32_t nsink = nondet_u32(), nloc = nondet_u32();
    __CPROVER_assume(nb <= 512u && nsink <= 16u && nloc <= 16u && blk <= 520u && tier <= 8u);
    int tv = kont_emmu_mixed_kv_tier_valid(tier, blk, nb, nsink, nloc);
    if (nb == 0u || blk >= nb || tier > 1u) assert(tv == 0);
    if (nb > 0u && blk < nb && (blk < nsink || blk + nloc >= nb) && tier != 0u) assert(tv == 0);
    if (nb > 0u && blk < nb && tier == 0u) assert(tv == 1);
    if (nb > 0u && blk < nb && blk >= nsink && blk + nloc < nb && tier == 1u) assert(tv == 1);

    /* 2. Exact Q8 x Q4 dot bound (`hd <= 256 -> hd * 127 * 7 < 2^18 << 2^24`) */
    uint32_t hd = nondet_u32();
    __CPROVER_assume(hd <= 512u);
    int q4ex = kont_emmu_mixed_kv_q4_dot_exact_f32(hd);
    if (hd > 256u) assert(q4ex == 0);
    if (hd <= 256u) {
        assert(q4ex == 1);
        assert((uint64_t)hd * 127ULL * 7ULL < 262144ULL);
    }

    /* 3. Wave admissibility (Weaver tenant + even GQA >= 2 + 16B aligned hd<=256 + FP32 accum) */
    uint32_t wdom = nondet_u32(), n_q = nondet_u32(), n_kv = nondet_u32(), accum_fp32 = nondet_u32();
    uint32_t rdoms[4];
    rdoms[0] = nondet_u32(); rdoms[1] = nondet_u32();
    rdoms[2] = nondet_u32(); rdoms[3] = nondet_u32();
    __CPROVER_assume(n_q <= 16u && n_kv <= 8u);
    int adm = kont_emmu_mixed_kv_wave_admissible(wdom, rdoms, 4u, 0u, (n_q >> 1u), n_q, n_kv, hd, accum_fp32);
    if (wdom == 0u || rdoms[0] != wdom || rdoms[1] != wdom || rdoms[2] != wdom || rdoms[3] != wdom) assert(adm == 0);
    if (accum_fp32 != 1u || hd == 0u || (hd & 15u) != 0u || hd > 256u) assert(adm == 0);
    if (n_kv == 0u || n_q == 0u || (n_q % n_kv) != 0u || (n_q / n_kv) < 2u || ((n_q / n_kv) & 1u) != 0u) assert(adm == 0);

    /* 4. Red-Team RT-4: Cross-slab isolation & hidden/dirty block guard */
    uint32_t bdom = nondet_u32(), bseq = nondet_u32(), vis = nondet_u32();
    uint32_t bt = nondet_u32(), tt = nondet_u32();
    __CPROVER_assume(bt <= 1u && tt <= 1u);
    int ok_rd = kont_emmu_mixed_kv_slab_read_allowed(bdom, wdom, bseq, vis, bt, tt);
    if (vis == 0u || wdom == 0u || bdom != wdom || (bseq & 3u) != 0u || bt != tt) assert(ok_rd == 0);
    if (vis != 0u && wdom > 0u && bdom == wdom && (bseq & 3u) == 0u && bt == tt) assert(ok_rd == 1);

    /* 5. Exact 8x vs FP32, 2x vs Q8_0, and 1,024x compound DRAM cut on Qwen4 8K */
    assert(kont_emmu_mixed_kv_q4_plane_b_bytes(2u, 256u, 32u, 128u) * 8ULL ==
           2ULL * 256ULL * 32ULL * 128ULL * 4ULL);
    assert(kont_emmu_mixed_kv_q4_plane_b_bytes(2u, 256u, 32u, 128u) * 2ULL ==
           kont_emmu_int8_kv_plane_b_bytes(2u, 256u, 32u, 128u));
    assert(1024ULL * kont_emmu_fp16_kv_2d_loads(16u, 16u, 16u) ==
           16ULL * 16ULL * 256ULL * 8ULL);
    /* Dual-tier Qwen4 8K (4 hot sink/local + 252 warm interior): 130/256 = 50.8% of Q8_0! */
    assert(kont_emmu_mixed_kv_total_plane_b_bytes(2u, 4u, 252u, 32u, 128u) <
           kont_emmu_int8_kv_plane_b_bytes(2u, 256u, 32u, 128u));
    return 0;
}
