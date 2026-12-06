/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking + 8 Red-Team Adversarial Mutants for ADR-0101:
 *   Verifies production `csrc/include/kont_simd_emmu_fp16_kv.h` directly!
 */

#include <assert.h>
#include <stdint.h>
#include "kont_simd_emmu_fp16_kv.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. 2-QHead pair slice validity (even GQA >= 2, bounded & non-inverted) */
    uint32_t p_lo = nondet_u32(), p_hi = nondet_u32();
    uint32_t n_q  = nondet_u32(), n_kv = nondet_u32();
    __CPROVER_assume(n_q <= 32u && n_kv <= 16u);
    int pv = kont_emmu_fp16_kv_pair_slice_valid(p_lo, p_hi, n_q, n_kv);
    if (n_kv == 0u || n_q == 0u) assert(pv == 0);
    if (n_kv > 0u && (n_q % n_kv) != 0u) assert(pv == 0);
    if (n_kv > 0u && (n_q % n_kv) == 0u) {
        uint32_t gqa = n_q / n_kv;
        if (gqa < 2u || (gqa & 1u) != 0u) assert(pv == 0);
        if (p_lo > p_hi || p_hi > (n_q >> 1u)) assert(pv == 0);
        if (gqa >= 2u && (gqa & 1u) == 0u && p_lo <= p_hi && p_hi <= (n_q >> 1u)) {
            assert(pv == 1);
            /* Every valid pair [2*p, 2*p+1] maps to identical kv_head! */
            if (p_lo < p_hi) {
                assert(((2u * p_lo) / gqa) == ((2u * p_lo + 1u) / gqa));
            }
        }
    }

    /* 2. Wave admissibility (fail-closed Weaver tenant + strict FP32 accum) */
    uint32_t wdom = nondet_u32();
    uint32_t rdoms[4];
    rdoms[0] = nondet_u32(); rdoms[1] = nondet_u32();
    rdoms[2] = nondet_u32(); rdoms[3] = nondet_u32();
    uint32_t accum_fp32 = nondet_u32();
    int adm = kont_emmu_fp16_kv_wave_admissible(wdom, rdoms, 4u, 0u, 8u, 16u, 2u, accum_fp32);
    if (wdom == 0u || rdoms[0] != wdom || rdoms[1] != wdom || rdoms[2] != wdom || rdoms[3] != wdom) {
        assert(adm == 0);
    }
    if (accum_fp32 != 1u) assert(adm == 0);
    if (wdom > 0u && rdoms[0] == wdom && rdoms[1] == wdom && rdoms[2] == wdom && rdoms[3] == wdom && accum_fp32 == 1u) {
        assert(adm == 1);
    }

    /* 3. Plane-B FP16 read guard (zero reads on hidden, dirty, or cross-tenant blocks) */
    uint32_t bdom = nondet_u32(), bseq = nondet_u32(), vis = nondet_u32();
    int safe = kont_emmu_fp16_kv_block_safe_to_read(bdom, wdom, bseq, vis);
    if (vis == 0u || wdom == 0u || bdom != wdom || (bseq & 3u) != 0u) assert(safe == 0);
    if (vis != 0u && wdom > 0u && bdom == wdom && (bseq & 3u) == 0u) assert(safe == 1);

    /* 4. Exact 2x FP16 DRAM halving & 256x compound reduction on Qwen4 8K (B=16, 16/256) */
    assert(kont_emmu_fp16_kv_plane_b_bytes(2u, 256u, 32u, 128u) * 2ULL ==
           2ULL * 256ULL * 32ULL * 128ULL * 4ULL);
    assert(256ULL * (kont_emmu_fp16_kv_2d_loads(16u, 16u, 16u) * 2ULL) ==
           (16ULL * 16ULL * 256ULL * 4ULL));

    return 0;
}
