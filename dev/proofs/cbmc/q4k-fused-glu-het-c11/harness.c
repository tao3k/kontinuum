/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking Harness for `kont_simd_i8mm_q4k_glu.h` (`ADR-0091`).
 *
 * Base verification:
 *   cbmc dev/proofs/cbmc/q4k-fused-glu-het-c11/harness.c -Icsrc/include \
 *     --bounds-check --pointer-check --signed-overflow-check
 *
 * Red-team negative mutants (8 mutants, all MUST fail with exit code 10):
 *   -DMUT_1 (accept invalid GLU activation kind 0 or 3)
 *   -DMUT_2 (corrupt 6-bit scale unpacking allowing >= 64)
 *   -DMUT_3 (Q4_K_M super-block offset stride bug -> collision)
 *   -DMUT_4 (heterogeneous split exceeds M)
 *   -DMUT_5 (heterogeneous split breaks alignment when raw < M)
 *   -DMUT_6 (CPU-only gpu_w=0 fails to return split=0)
 *   -DMUT_7 (corrupt 4x8 SMMLA Q4_K_M chunk dot vs scalar dot)
 *   -DMUT_8 (min-offset bound violation check)
 */

#include <assert.h>
#include <stdint.h>
#include "kont_simd_i8mm_q4k_glu.h"

extern uint32_t nondet_u32(void);
extern uint8_t  nondet_u8(void);
extern int8_t   nondet_s8(void);

int main(void) {
    /* 1. GLU activation kind admissibility */
    uint32_t ak = nondet_u32();
#ifdef MUT_1
    __CPROVER_assume(ak == 0u || ak == 3u);
    assert(kont_glu_act_kind_valid(ak) == 1); /* MUST FAIL */
#else
    assert(kont_glu_act_kind_valid(KONT_GLU_ACT_SWIGLU) == 1);
    assert(kont_glu_act_kind_valid(KONT_GLU_ACT_GEGLU)  == 1);
    if (ak != KONT_GLU_ACT_SWIGLU && ak != KONT_GLU_ACT_GEGLU) {
        assert(kont_glu_act_kind_valid(ak) == 0);
    }
#endif

    /* 2. Q4_K_M 6-bit scale & min unpacking bounds (< 64) */
    uint8_t sb[12], sc[8], mn[8];
    for (uint32_t i = 0u; i < 12u; ++i) sb[i] = nondet_u8();
    kont_q4k_decode_sc_mn(sb, sc, mn);
#ifdef MUT_2
    sc[4] = (uint8_t)(sc[4] | 64u); /* Injects >= 64 -> MUST FAIL */
#endif
    for (uint32_t j = 0u; j < 8u; ++j) {
        assert(sc[j] < 64u);
        assert(mn[j] < 64u);
    }

    /* 3. Q4_K_M super-block byte offset disjointness */
    uint32_t nsb = nondet_u32(), r1 = nondet_u32(), r2 = nondet_u32();
    uint32_t s1  = nondet_u32(), s2 = nondet_u32();
    __CPROVER_assume(nsb >= 1u && nsb <= 32u);
    __CPROVER_assume(r1 < 256u && r2 < 256u && s1 < nsb && s2 < nsb);
    size_t off1 = kont_q4k_superblock_offset(r1, nsb, s1);
    size_t off2 = kont_q4k_superblock_offset(r2, nsb, s2);
#ifdef MUT_3
    off1 = (size_t)(r1 + s1) * KONT_Q4K_SUPERBLOCK_BYTES; /* Missing nsb stride -> collides! */
#endif
    if (r1 != r2 || s1 != s2) assert(off1 != off2);

    /* 4. Heterogeneous CPU-GPU aligned row split */
    uint32_t M = nondet_u32(), gw = nondet_u32(), cw = nondet_u32();
    __CPROVER_assume(M <= 4096u && gw <= 1024u && cw <= 1024u);
    uint32_t sp = kont_het_compute_split_row(M, gw, cw, 8u);
#ifdef MUT_4
    sp = M + 1u; /* Out of bounds -> MUST FAIL */
#endif
    assert(sp <= M);
#ifdef MUT_5
    if (sp < M) sp = sp | 1u; /* Breaks 8-row alignment -> MUST FAIL */
#endif
    if (sp < M) assert((sp % 8u) == 0u);
#ifdef MUT_6
    assert(kont_het_compute_split_row(2048u, 0u, 500u, 8u) == 8u); /* MUST FAIL */
#else
    assert(kont_het_compute_split_row(M, 0u, cw, 8u) == 0u);
    if (gw > 0u) assert(kont_het_compute_split_row(M, gw, 0u, 8u) == M);
#endif
    /* Concrete Qwen4 V=151665 & Gemma-4 V=262144 split bounds */
    uint32_t sp_q4 = kont_het_compute_split_row(151665u, 700u, 300u, 8u);
    uint32_t sp_g4 = kont_het_compute_split_row(262144u, 700u, 300u, 8u);
    assert(sp_q4 <= 151665u && (sp_q4 % 8u) == 0u);
    assert(sp_g4 <= 262144u && (sp_g4 % 8u) == 0u);

    /* 5. Exact 4x8 SMMLA Q4_K_M chunk dot == scalar dot & exact f32 bounds */
    uint8_t u4[32];
    int8_t  a[32];
    int32_t sum_q = 0;
    for (uint32_t i = 0u; i < 32u; ++i) {
        if ((i & 7u) == 0u) {
            u4[i] = (uint8_t)(nondet_u8() & 0x0Fu);
            a[i]  = nondet_s8();
            __CPROVER_assume(a[i] >= -127 && a[i] <= 127);
        } else {
            u4[i] = (i & 1u) ? 15u : 0u;
            a[i]  = (i & 2u) ? (int8_t)-127 : (int8_t)127;
        }
        sum_q += (int32_t)a[i];
    }
    int32_t d_sc = kont_q4k_subblock_dot_scalar_ref(u4, a);
    int32_t d_c4 = kont_q4k_subblock_dot_chunk4_ref(u4, a);
#ifdef MUT_7
    d_c4 += 1;
#endif
    assert(d_sc == d_c4);
    assert(d_sc >= -KONT_Q4K_DOT_SUBBLOCK_MAX && d_sc <= KONT_Q4K_DOT_SUBBLOCK_MAX);
    assert(sum_q >= -KONT_Q4K_SUMQ_SUBBLOCK_MAX && sum_q <= KONT_Q4K_SUMQ_SUBBLOCK_MAX);
    int32_t mn_term = (int32_t)mn[0] * sum_q;
#ifdef MUT_8
    mn_term = KONT_Q4K_MN_SUMQ_MAX + 1;
#endif
    assert(mn_term >= -KONT_Q4K_MN_SUMQ_MAX && mn_term <= KONT_Q4K_MN_SUMQ_MAX);

    return 0;
}
