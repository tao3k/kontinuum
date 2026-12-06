/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking Harness for `ADR-0088`:
 *   - K-Tiled 4-Batch x 4-Row Q4_0 & Q8_0 GEMM contract guards
 *   - 16-Column Cache-Line-Tiled Gated DeltaNet state/partition guards
 *   - Base proof (`rc=0`) + 8 red-team negative mutants (`MUT_1..MUT_8`, `rc=10`).
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#include "kont_gemm_4b4r_neon.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. K-tile monotone upper bound & coverage */
    uint32_t nb   = nondet_u32();
    uint32_t blk0 = nondet_u32();
    __CPROVER_assume(nb >= 1u && nb <= 64u);
    __CPROVER_assume(blk0 < nb);

    uint32_t kend = kont_gemm_4b4r_k_tile_end(blk0, nb, KONT_GEMM_4B4R_K_TILE_BLKS);
#ifdef MUT_1
    kend = blk0 + KONT_GEMM_4B4R_K_TILE_BLKS; /* Red-team: un-clamped K-tile overrun */
#endif
    assert(kend > blk0);
    assert(kend <= nb);
    assert(kend - blk0 <= KONT_GEMM_4B4R_K_TILE_BLKS);

    /* 2. 4-batch tile partition & Q4_0 qs/scale bounds */
    uint32_t B = nondet_u32();
    uint32_t total_rows = nondet_u32();
    uint32_t row_off = nondet_u32();
    uint32_t r = nondet_u32();
    uint32_t ri = nondet_u32();
    uint32_t blk = nondet_u32();
    __CPROVER_assume(B >= 1u && B <= 16u);
    __CPROVER_assume(total_rows >= 4u && total_rows <= 64u);
    __CPROVER_assume(row_off <= total_rows - 4u);
    __CPROVER_assume(r <= total_rows - 4u - row_off);
    __CPROVER_assume(ri < 4u);
    __CPROVER_assume(blk < nb);

    uint32_t btiles = kont_gemm_4b4r_batch_tiles(B);
#ifdef MUT_2
    btiles = (B + 3u) >> 2u; /* Red-team: rounds up batch tiles -> OOB batch read */
#endif
    assert(btiles * 4u <= B);
    assert(B - btiles * 4u < 4u);

    size_t q4_off = kont_gemm_4b4r_q4_qs_offset(row_off + r + ri, nb, blk);
#ifdef MUT_3
    q4_off = kont_gemm_4b4r_q4_qs_offset(row_off + r + ri + 1u, nb, blk); /* Red-team: row+1 OOB */
#endif
    size_t q4_total = (size_t)total_rows * (size_t)nb * 16u;
    assert(q4_off + 15u < q4_total);

    /* 3. Q8_0 34-byte block offset bounds */
    size_t q8_off = kont_gemm_4b4r_q8_blk_offset(r + ri, nb, blk);
#ifdef MUT_4
    q8_off = kont_gemm_4b4r_q8_blk_offset(r + ri, nb, blk) + 34u; /* Red-team: +1 block OOB */
#endif
    size_t q8_total = (size_t)total_rows * (size_t)nb * 34u;
    assert(q8_off + 33u < q8_total);

    /* 4. Disjoint 4b x 4r output writes */
    uint32_t N = nondet_u32();
    uint32_t b = nondet_u32();
    uint32_t bi1 = nondet_u32(), bi2 = nondet_u32();
    uint32_t ri1 = nondet_u32(), ri2 = nondet_u32();
    __CPROVER_assume(N >= 4u && N <= 64u);
    __CPROVER_assume(r <= N - 4u);
    __CPROVER_assume(B >= 4u && b <= B - 4u);
    __CPROVER_assume(bi1 < 4u && bi2 < 4u && ri1 < 4u && ri2 < 4u);
    __CPROVER_assume(bi1 != bi2 || ri1 != ri2);

    size_t out1 = kont_gemm_4b4r_out_index(b, bi1, r, ri1, N);
    size_t out2 = kont_gemm_4b4r_out_index(b, bi2, r, ri2, N);
#ifdef MUT_5
    out2 = kont_gemm_4b4r_out_index(b, bi1, r, ri1, N); /* Red-team: aliased output write */
#endif
    assert(out1 != out2);
    assert(out1 < (size_t)B * (size_t)N);
    assert(out2 < (size_t)B * (size_t)N);

    /* 5. 16-column DeltaNet partition & state bounds */
    uint32_t d_k = nondet_u32();
    uint32_t d_v = nondet_u32();
    uint32_t i   = nondet_u32();
    uint32_t j   = nondet_u32();
    uint32_t lane = nondet_u32();
    __CPROVER_assume(d_k >= 1u && d_k <= 32u);
    __CPROVER_assume(d_v >= 16u && d_v <= 64u);
    __CPROVER_assume(i < d_k);
    __CPROVER_assume(j <= d_v - 16u);
    __CPROVER_assume(lane < 16u);

    uint32_t tiles16 = kont_deltanet_col16_tiles(d_v);
    uint32_t rem4_start = kont_deltanet_col16_rem4_start(d_v);
#ifdef MUT_6
    tiles16 = (d_v + 15u) >> 4u; /* Red-team: over-tiles non-multiple-of-16 d_v */
#endif
#ifdef MUT_7
    rem4_start = (d_v & ~15u) + 4u; /* Red-team: skips 4 columns in remainder */
#endif
    assert(tiles16 * 16u == rem4_start);
    assert(rem4_start <= d_v);
    assert(d_v - rem4_start < 16u);

    size_t s_off = kont_deltanet_state_offset(i, j, lane, d_v);
#ifdef MUT_8
    s_off = kont_deltanet_state_offset(i + 1u, j, lane, d_v); /* Red-team: row i+1 OOB */
#endif
    assert(s_off < (size_t)d_k * (size_t)d_v);

    return 0;
}
