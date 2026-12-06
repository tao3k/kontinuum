/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking Harness for `kont_simd_i8mm_q6k.h` (`ADR-0092`).
 *
 * Base verification:
 *   cbmc dev/proofs/cbmc/q6k-mixed-layer-c11/harness.c -Icsrc/include \
 *     --bounds-check --pointer-check --signed-overflow-check
 *
 * Red-team negative mutants (8 mutants, all MUST fail with exit code 10):
 *   -DMUT_1 (corrupt 6-bit unpack range outside [-32, +31])
 *   -DMUT_2 (Q6_K super-block offset stride bug -> collision)
 *   -DMUT_3 (corrupt 2x8 SMMLA Q6_K chunk dot vs scalar 16-element dot)
 *   -DMUT_4 (dot16 bound violation check)
 *   -DMUT_5 (scaled pair sum exceeds binary32 exact mantissa 2^24)
 *   -DMUT_6 (invalid ISA mode accepted without I8MM cap bit)
 *   -DMUT_7 (row range OOB row_hi > M accepted)
 *   -DMUT_8 (output index collision across distinct batch/row)
 */

#include <assert.h>
#include <stdint.h>
#include "kont_simd_i8mm_q6k.h"

extern uint32_t nondet_u32(void);
extern uint8_t  nondet_u8(void);
extern int8_t   nondet_s8(void);

#define CAP_SDOT (1u << 10)
#define CAP_I8MM (1u << 11)

int main(void) {
    /* 1. Signed 6-bit Q6_K weight unpacking bounds [-32, +31] */
    uint8_t lo4 = nondet_u8();
    uint8_t hi2 = nondet_u8();
    int8_t w6 = kont_q6k_unpack_weight_s8(lo4, hi2);
#ifdef MUT_1
    w6 = (int8_t)32; /* Out of [-32, 31] -> MUST FAIL */
#endif
    assert(w6 >= -32 && w6 <= 31);

    /* 2. Q6_K 210-byte super-block offset disjointness */
    uint32_t nsb = nondet_u32(), r1 = nondet_u32(), r2 = nondet_u32();
    uint32_t s1  = nondet_u32(), s2 = nondet_u32();
    __CPROVER_assume(nsb >= 1u && nsb <= 32u);
    __CPROVER_assume(r1 < 256u && r2 < 256u && s1 < nsb && s2 < nsb);
    size_t off1 = kont_q6k_superblock_offset(r1, nsb, s1);
    size_t off2 = kont_q6k_superblock_offset(r2, nsb, s2);
#ifdef MUT_2
    off1 = (size_t)(r1 + s1) * KONT_Q6K_SUPERBLOCK_BYTES; /* Stride bug -> collides! */
#endif
    if (r1 != r2 || s1 != s2) assert(off1 != off2);

    /* 3. Exact 2x8 SMMLA Q6_K dot16 == scalar dot16 & exact binary32 scaled pair sum */
    int8_t w[16], a[16];
    for (uint32_t i = 0u; i < 16u; ++i) {
        if ((i & 7u) == 0u) {
            w[i] = kont_q6k_unpack_weight_s8(nondet_u8(), nondet_u8());
            a[i] = nondet_s8();
            __CPROVER_assume(a[i] >= -127 && a[i] <= 127);
        } else {
            w[i] = (i & 1u) ? (int8_t)-32 : (int8_t)31;
            a[i] = (i & 2u) ? (int8_t)-127 : (int8_t)127;
        }
    }
    int32_t d_sc = kont_q6k_dot16_scalar_ref(w, a);
    int32_t d_c2 = kont_q6k_dot16_chunk2_ref(w, a);
#ifdef MUT_3
    d_c2 += 1;
#endif
    assert(d_sc == d_c2);
#ifdef MUT_4
    d_sc = KONT_Q6K_DOT16_MAX + 1;
#endif
    assert(d_sc >= -KONT_Q6K_DOT16_MAX && d_sc <= KONT_Q6K_DOT16_MAX);

    int8_t sce = (nondet_u8() & 1u) ? (int8_t)-128 : (int8_t)127;
    int8_t sco = (nondet_u8() & 1u) ? (int8_t)-128 : (int8_t)127;
    int32_t pair_sum = kont_q6k_scaled_pair_sum(sce, d_sc, sco, -d_sc);
#ifdef MUT_5
    pair_sum = 16777216; /* Hits 2^24 boundary -> MUST FAIL */
#endif
    assert(pair_sum > -16777216 && pair_sum < 16777216);
    assert(pair_sum >= -KONT_Q6K_SCALED_PAIR_MAX && pair_sum <= KONT_Q6K_SCALED_PAIR_MAX);

    /* 4. Capability gate & row bounds & output index disjointness */
    uint32_t mask = nondet_u32();
#ifdef MUT_6
    assert(kont_i8mm_mode_admissible(KONT_I8MM_MODE_SMMLA, mask & ~CAP_I8MM, CAP_SDOT, CAP_I8MM) == 1);
#else
    assert(kont_i8mm_mode_admissible(KONT_I8MM_MODE_SMMLA, mask & ~CAP_I8MM, CAP_SDOT, CAP_I8MM) == 0);
    assert(kont_i8mm_mode_admissible(KONT_I8MM_MODE_SMMLA, mask | CAP_I8MM,  CAP_SDOT, CAP_I8MM) == 1);
#endif

    uint32_t M = nondet_u32(), rlo = nondet_u32(), rhi = nondet_u32();
    __CPROVER_assume(M >= 1u && M <= 128u);
#ifdef MUT_7
    __CPROVER_assume(rlo <= rhi && rhi == M + 1u);
    assert(kont_i8mm_row_range_valid(rlo, rhi, M) == 1);
#else
    if (kont_i8mm_row_range_valid(rlo, rhi, M)) assert(rlo <= rhi && rhi <= M);
#endif

    uint32_t b1 = nondet_u32(), b2 = nondet_u32();
    uint32_t rr1 = nondet_u32(), rr2 = nondet_u32();
    __CPROVER_assume(b1 < 16u && b2 < 16u && rr1 < M && rr2 < M);
    size_t idx1 = kont_i8mm_out_index(b1, rr1, M);
    size_t idx2 = kont_i8mm_out_index(b2, rr2, M);
#ifdef MUT_8
    idx1 = (size_t)b1 + (size_t)rr1;
#endif
    if (b1 != b2 || rr1 != rr2) assert(idx1 != idx2);

    return 0;
}
