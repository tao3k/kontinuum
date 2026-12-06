/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking Harness for `kont_simd_i8mm.h` (`ADR-0090`).
 *
 * Base verification:
 *   cbmc dev/proofs/cbmc/arm64-i8mm-wave-c11/harness.c -Icsrc/include \
 *     --bounds-check --pointer-check --signed-overflow-check
 *
 * Red-team negative mutants (8 mutants, all MUST fail with exit code 10):
 *   -DMUT_1 (accept SMMLA without I8MM cap bit)
 *   -DMUT_2 (accept SDOT without SDOT cap bit)
 *   -DMUT_3 (corrupt Q4 even/odd bijection slot)
 *   -DMUT_4 (corrupt SMMLA pair byte offset causing collision/OOB)
 *   -DMUT_5 (row range out of bounds row_hi > M)
 *   -DMUT_6 (non-monotone CSR bucket offsets)
 *   -DMUT_7 (corrupt 4x8 chunk dot vs scalar dot)
 *   -DMUT_8 (output index collision across distinct batch/row)
 */

#include <assert.h>
#include <stdint.h>
#include "kont_simd_i8mm.h"

extern uint32_t nondet_u32(void);
extern int8_t   nondet_s8(void);

#define CAP_SDOT (1u << 10)
#define CAP_I8MM (1u << 11)

int main(void) {
    /* 1. ISA capability gate admissibility */
    uint32_t mask = nondet_u32();
#ifdef MUT_1
    uint32_t mask_no_i8mm = mask & ~CAP_I8MM;
    int32_t adm1 = kont_i8mm_mode_admissible(KONT_I8MM_MODE_SMMLA, mask_no_i8mm, CAP_SDOT, CAP_I8MM);
    assert(adm1 == 1); /* Red-team: MUST FAIL */
#else
    assert(kont_i8mm_mode_admissible(KONT_I8MM_MODE_SCALAR, 0u, CAP_SDOT, CAP_I8MM) == 1);
    assert(kont_i8mm_mode_admissible(KONT_I8MM_MODE_SMMLA, mask & ~CAP_I8MM, CAP_SDOT, CAP_I8MM) == 0);
    assert(kont_i8mm_mode_admissible(KONT_I8MM_MODE_SMMLA, mask | CAP_I8MM, CAP_SDOT, CAP_I8MM) == 1);
#endif

#ifdef MUT_2
    uint32_t mask_no_sdot = mask & ~CAP_SDOT;
    assert(kont_i8mm_mode_admissible(KONT_I8MM_MODE_SDOT, mask_no_sdot, CAP_SDOT, CAP_I8MM) == 1);
#else
    assert(kont_i8mm_mode_admissible(KONT_I8MM_MODE_SDOT, mask & ~CAP_SDOT, CAP_SDOT, CAP_I8MM) == 0);
    assert(kont_i8mm_mode_admissible(KONT_I8MM_MODE_SDOT, mask | CAP_SDOT, CAP_SDOT, CAP_I8MM) == 1);
    assert(kont_i8mm_mode_admissible(0u, 0xFFFFFFFFu, CAP_SDOT, CAP_I8MM) == 0);
    assert(kont_i8mm_mode_admissible(4u, 0xFFFFFFFFu, CAP_SDOT, CAP_I8MM) == 0);
#endif

    /* 2. Q4_0 even/odd nibble bijection */
    uint32_t e1 = nondet_u32();
    uint32_t e2 = nondet_u32();
    __CPROVER_assume(e1 < 32u && e2 < 32u);
    uint32_t s1 = kont_i8mm_q4_even_odd_slot(e1);
    uint32_t s2 = kont_i8mm_q4_even_odd_slot(e2);
#ifdef MUT_3
    s1 = e1 >> 1u; /* Drops odd +16 offset -> collides! */
#endif
    assert(s1 < 32u && s2 < 32u);
    if (e1 != e2) assert(s1 != s2);

    /* 3. SMMLA 2-batch pair byte offset bounds & injectivity */
    uint32_t bl1 = nondet_u32(), bl2 = nondet_u32();
    uint32_t k1  = nondet_u32(), k2  = nondet_u32();
    __CPROVER_assume(bl1 < 2u && bl2 < 2u && k1 < 32u && k2 < 32u);
    uint32_t off1 = kont_i8mm_smmla_pair_byte_offset(bl1, k1);
    uint32_t off2 = kont_i8mm_smmla_pair_byte_offset(bl2, k2);
#ifdef MUT_4
    off1 = (k1 >> 3u) * 8u + bl1 * 8u + (k1 & 7u); /* Stride bug -> collision! */
#endif
    assert(off1 < 64u && off2 < 64u);
    if (bl1 != bl2 || k1 != k2) assert(off1 != off2);

    /* 4. Row range validity */
    uint32_t M = nondet_u32(), rlo = nondet_u32(), rhi = nondet_u32();
    __CPROVER_assume(M >= 1u && M <= 262144u);
#ifdef MUT_5
    __CPROVER_assume(rlo <= rhi && rhi == M + 1u);
    assert(kont_i8mm_row_range_valid(rlo, rhi, M) == 1);
#else
    if (kont_i8mm_row_range_valid(rlo, rhi, M)) {
        assert(rlo <= rhi && rhi <= M);
    }
#endif

    /* 5. CSR MoE bucket offsets monotonicity & total count */
    uint32_t offs[5] = { 0u, 3u, 5u, 8u, 12u };
#ifdef MUT_6
    offs[2] = 2u; /* Non-monotone -> MUST FAIL */
    assert(kont_i8mm_csr_offsets_valid(offs, 4u, 12u) == 1);
#else
    assert(kont_i8mm_csr_offsets_valid(offs, 4u, 12u) == 1);
    offs[2] = 2u;
    assert(kont_i8mm_csr_offsets_valid(offs, 4u, 12u) == 0);
#endif

    /* 6. Exact 4x8 SMMLA chunk decomposition == scalar 32-element dot & bounds
     *    (4 symbolic lanes across all 4 chunks + extreme worst-case lanes [-128, 127]) */
    int8_t w[32], a[32];
    for (uint32_t i = 0u; i < 32u; ++i) {
        if ((i & 7u) == 0u) {
            w[i] = nondet_s8();
            a[i] = nondet_s8();
            __CPROVER_assume(a[i] >= -127 && a[i] <= 127);
        } else {
            w[i] = (i & 1u) ? (int8_t)-128 : (int8_t)127;
            a[i] = (i & 2u) ? (int8_t)-127 : (int8_t)127;
        }
    }
    int32_t d_scalar = kont_i8mm_dot32_scalar_ref(w, a);
    int32_t d_chunk4 = kont_i8mm_dot32_chunk4_ref(w, a);
#ifdef MUT_7
    d_chunk4 += 1;
#endif
    assert(d_scalar == d_chunk4);
    assert(d_scalar >= -KONT_I8MM_Q8_BLOCK_DOT_MAX && d_scalar <= KONT_I8MM_Q8_BLOCK_DOT_MAX);

    /* 7. Output index disjointness (symbolic M <= 1024 + concrete Gemma-4 V=262144) */
    uint32_t M_small = nondet_u32();
    uint32_t b1 = nondet_u32(), b2 = nondet_u32();
    uint32_t rr1 = nondet_u32(), rr2 = nondet_u32();
    __CPROVER_assume(M_small >= 1u && M_small <= 1024u);
    __CPROVER_assume(b1 < 64u && b2 < 64u && rr1 < M_small && rr2 < M_small);
    size_t idx1 = kont_i8mm_out_index(b1, rr1, M_small);
    size_t idx2 = kont_i8mm_out_index(b2, rr2, M_small);
#ifdef MUT_8
    idx1 = (size_t)b1 + (size_t)rr1; /* Missing stride M -> collision! */
#endif
    if (b1 != b2 || rr1 != rr2) assert(idx1 != idx2);
    /* Concrete Gemma-4 V=262144 & Qwen4 V=151665 stride disjointness */
    assert(kont_i8mm_out_index(63u, 262143u, 262144u) == (size_t)63u * 262144u + 262143u);
    assert(kont_i8mm_out_index(63u, 151664u, 151665u) == (size_t)63u * 151665u + 151664u);

    return 0;
}
