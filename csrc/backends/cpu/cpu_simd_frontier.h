/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0034: Multi-Core 0-ULP SIMD 2D Block-Scaled FP8 & Batch-Tiled 4B x 4N
 * Frontier CPU Microkernels (ARM64 NEON, x86-64 AVX2/FMA, C11 Scalar).
 *
 * Guarantees (bit-exact `memcmp == 0` within the active ISA):
 *   1. In-register branchless FP8 E4M3FN -> FP32 unpack matches
 *      `kont_fp8_e4m3_to_f32` bit-for-bit across all 256 byte codes.
 *   2. 4B x 4N batch-tiled L1 weight-reuse microkernels (MXFP4, 2D-FP8, BF16,
 *      F16, F32) execute the exact per-(b, r) FMA sequence as 1B x 1N:
 *        B=1 == B=3 == B=4 == B=16 (`memcmp == 0`).
 *   3. Parametric 2D block-scaled FP8_E4M3 (`[br, bc]` from config.json,
 *      arbitrary `row_off`, non-multiple `N` and `K`) runs on the persistent
 *      POSIX pthread pool with 1-row == 4-row == 4B x 4N == multi-thread
 *      (`memcmp == 0`).
 */

#ifndef KONT_CPU_SIMD_FRONTIER_H
#define KONT_CPU_SIMD_FRONTIER_H

/* Included by `cpu_simd_quant.h` after `cpu_simd_float.h` and MXFP4 kernels. */

/* =========================================================================
 * 1. Strided 1-Row / 4-Row / 4B x 4N FP8 Tile Helpers (Arbitrary Row Stride)
 *    Used both for unscaled FP8 and for 2D block-scaled FP8 `[br, bc]` tiles.
 * ========================================================================= */

static inline void kont_dot_fp8_strided_4rows(const float *a,
                                              const uint8_t *w0, const uint8_t *w1,
                                              const uint8_t *w2, const uint8_t *w3,
                                              uint32_t len,
                                              float *o0, float *o1, float *o2, float *o3) {
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t c0 = vdupq_n_f32(0.0f), c1 = vdupq_n_f32(0.0f);
    float32x4_t c2 = vdupq_n_f32(0.0f), c3 = vdupq_n_f32(0.0f);
    for (; k + 4u <= len; k += 4u) {
        float32x4_t av = vld1q_f32(a + k);
        c0 = vfmaq_f32(c0, av, kont_neon_load_fp8x4(w0 + k));
        c1 = vfmaq_f32(c1, av, kont_neon_load_fp8x4(w1 + k));
        c2 = vfmaq_f32(c2, av, kont_neon_load_fp8x4(w2 + k));
        c3 = vfmaq_f32(c3, av, kont_neon_load_fp8x4(w3 + k));
    }
    float s0 = kont_neon_hsum_f32x4(c0), s1 = kont_neon_hsum_f32x4(c1);
    float s2 = kont_neon_hsum_f32x4(c2), s3 = kont_neon_hsum_f32x4(c3);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 c0 = _mm256_setzero_ps(), c1 = _mm256_setzero_ps();
    __m256 c2 = _mm256_setzero_ps(), c3 = _mm256_setzero_ps();
    for (; k + 8u <= len; k += 8u) {
        __m256 av = _mm256_loadu_ps(a + k);
        c0 = _mm256_fmadd_ps(av, kont_avx2_load_fp8x8(w0 + k), c0);
        c1 = _mm256_fmadd_ps(av, kont_avx2_load_fp8x8(w1 + k), c1);
        c2 = _mm256_fmadd_ps(av, kont_avx2_load_fp8x8(w2 + k), c2);
        c3 = _mm256_fmadd_ps(av, kont_avx2_load_fp8x8(w3 + k), c3);
    }
    float s0 = kont_avx2_hsum_f32x8(c0), s1 = kont_avx2_hsum_f32x8(c1);
    float s2 = kont_avx2_hsum_f32x8(c2), s3 = kont_avx2_hsum_f32x8(c3);
#else
    float c0[4] = {0,0,0,0}, c1[4] = {0,0,0,0}, c2[4] = {0,0,0,0}, c3[4] = {0,0,0,0};
    for (; k + 4u <= len; k += 4u) {
        for (uint32_t j = 0u; j < 4u; ++j) {
            float av = a[k + j];
            c0[j] += av * g_kont_fp8_e4m3_lut[w0[k + j]];
            c1[j] += av * g_kont_fp8_e4m3_lut[w1[k + j]];
            c2[j] += av * g_kont_fp8_e4m3_lut[w2[k + j]];
            c3[j] += av * g_kont_fp8_e4m3_lut[w3[k + j]];
        }
    }
    float s0 = (c0[0] + c0[1]) + (c0[2] + c0[3]);
    float s1 = (c1[0] + c1[1]) + (c1[2] + c1[3]);
    float s2 = (c2[0] + c2[1]) + (c2[2] + c2[3]);
    float s3 = (c3[0] + c3[1]) + (c3[2] + c3[3]);
#endif
    for (; k < len; ++k) {
        float av = a[k];
        s0 += av * g_kont_fp8_e4m3_lut[w0[k]];
        s1 += av * g_kont_fp8_e4m3_lut[w1[k]];
        s2 += av * g_kont_fp8_e4m3_lut[w2[k]];
        s3 += av * g_kont_fp8_e4m3_lut[w3[k]];
    }
    *o0 = s0; *o1 = s1; *o2 = s2; *o3 = s3;
}

/* 4B x 4N FP8 tile kernel: unpacks each FP8 vector ONCE and reuses across 4 batch rows. */
static inline void kont_dot_fp8_strided_4b4r(const float *a0, const float *a1,
                                             const float *a2, const float *a3,
                                             const uint8_t *w0, const uint8_t *w1,
                                             const uint8_t *w2, const uint8_t *w3,
                                             uint32_t len, float out[4][4]) {
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = vdupq_n_f32(0.0f);
    for (; k + 4u <= len; k += 4u) {
        float32x4_t av0 = vld1q_f32(a0 + k), av1 = vld1q_f32(a1 + k);
        float32x4_t av2 = vld1q_f32(a2 + k), av3 = vld1q_f32(a3 + k);
        float32x4_t wv0 = kont_neon_load_fp8x4(w0 + k);
        acc[0][0] = vfmaq_f32(acc[0][0], av0, wv0); acc[1][0] = vfmaq_f32(acc[1][0], av1, wv0);
        acc[2][0] = vfmaq_f32(acc[2][0], av2, wv0); acc[3][0] = vfmaq_f32(acc[3][0], av3, wv0);
        float32x4_t wv1 = kont_neon_load_fp8x4(w1 + k);
        acc[0][1] = vfmaq_f32(acc[0][1], av0, wv1); acc[1][1] = vfmaq_f32(acc[1][1], av1, wv1);
        acc[2][1] = vfmaq_f32(acc[2][1], av2, wv1); acc[3][1] = vfmaq_f32(acc[3][1], av3, wv1);
        float32x4_t wv2 = kont_neon_load_fp8x4(w2 + k);
        acc[0][2] = vfmaq_f32(acc[0][2], av0, wv2); acc[1][2] = vfmaq_f32(acc[1][2], av1, wv2);
        acc[2][2] = vfmaq_f32(acc[2][2], av2, wv2); acc[3][2] = vfmaq_f32(acc[3][2], av3, wv2);
        float32x4_t wv3 = kont_neon_load_fp8x4(w3 + k);
        acc[0][3] = vfmaq_f32(acc[0][3], av0, wv3); acc[1][3] = vfmaq_f32(acc[1][3], av1, wv3);
        acc[2][3] = vfmaq_f32(acc[2][3], av2, wv3); acc[3][3] = vfmaq_f32(acc[3][3], av3, wv3);
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) out[bi][ri] = kont_neon_hsum_f32x4(acc[bi][ri]);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = _mm256_setzero_ps();
    for (; k + 8u <= len; k += 8u) {
        __m256 av0 = _mm256_loadu_ps(a0 + k), av1 = _mm256_loadu_ps(a1 + k);
        __m256 av2 = _mm256_loadu_ps(a2 + k), av3 = _mm256_loadu_ps(a3 + k);
        __m256 wv0 = kont_avx2_load_fp8x8(w0 + k);
        acc[0][0] = _mm256_fmadd_ps(av0, wv0, acc[0][0]); acc[1][0] = _mm256_fmadd_ps(av1, wv0, acc[1][0]);
        acc[2][0] = _mm256_fmadd_ps(av2, wv0, acc[2][0]); acc[3][0] = _mm256_fmadd_ps(av3, wv0, acc[3][0]);
        __m256 wv1 = kont_avx2_load_fp8x8(w1 + k);
        acc[0][1] = _mm256_fmadd_ps(av0, wv1, acc[0][1]); acc[1][1] = _mm256_fmadd_ps(av1, wv1, acc[1][1]);
        acc[2][1] = _mm256_fmadd_ps(av2, wv1, acc[2][1]); acc[3][1] = _mm256_fmadd_ps(av3, wv1, acc[3][1]);
        __m256 wv2 = kont_avx2_load_fp8x8(w2 + k);
        acc[0][2] = _mm256_fmadd_ps(av0, wv2, acc[0][2]); acc[1][2] = _mm256_fmadd_ps(av1, wv2, acc[1][2]);
        acc[2][2] = _mm256_fmadd_ps(av2, wv2, acc[2][2]); acc[3][2] = _mm256_fmadd_ps(av3, wv2, acc[3][2]);
        __m256 wv3 = kont_avx2_load_fp8x8(w3 + k);
        acc[0][3] = _mm256_fmadd_ps(av0, wv3, acc[0][3]); acc[1][3] = _mm256_fmadd_ps(av1, wv3, acc[1][3]);
        acc[2][3] = _mm256_fmadd_ps(av2, wv3, acc[2][3]); acc[3][3] = _mm256_fmadd_ps(av3, wv3, acc[3][3]);
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) out[bi][ri] = kont_avx2_hsum_f32x8(acc[bi][ri]);
#else
    float acc[4][4][4];
    memset(acc, 0, sizeof(acc));
    const float *ap[4] = { a0, a1, a2, a3 };
    const uint8_t *wp[4] = { w0, w1, w2, w3 };
    for (; k + 4u <= len; k += 4u) {
        for (uint32_t j = 0u; j < 4u; ++j) {
            float wf[4] = {
                g_kont_fp8_e4m3_lut[wp[0][k + j]], g_kont_fp8_e4m3_lut[wp[1][k + j]],
                g_kont_fp8_e4m3_lut[wp[2][k + j]], g_kont_fp8_e4m3_lut[wp[3][k + j]]
            };
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                float av = ap[bi][k + j];
                acc[bi][0][j] += av * wf[0]; acc[bi][1][j] += av * wf[1];
                acc[bi][2][j] += av * wf[2]; acc[bi][3][j] += av * wf[3];
            }
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = (acc[bi][ri][0] + acc[bi][ri][1]) + (acc[bi][ri][2] + acc[bi][ri][3]);
#endif
    const float *ap_t[4] = { a0, a1, a2, a3 };
    const uint8_t *wp_t[4] = { w0, w1, w2, w3 };
    for (; k < len; ++k) {
        float wf0 = g_kont_fp8_e4m3_lut[wp_t[0][k]], wf1 = g_kont_fp8_e4m3_lut[wp_t[1][k]];
        float wf2 = g_kont_fp8_e4m3_lut[wp_t[2][k]], wf3 = g_kont_fp8_e4m3_lut[wp_t[3][k]];
        for (uint32_t bi = 0u; bi < 4u; ++bi) {
            float av = ap_t[bi][k];
            out[bi][0] += av * wf0; out[bi][1] += av * wf1;
            out[bi][2] += av * wf2; out[bi][3] += av * wf3;
        }
    }
}

/* =========================================================================
 * 2. Batch-Tiled 4B x 4N Microkernels for MXFP4, BF16, F16, F32
 *    Exact 0-ULP equivalence with 1B x 1N (same per-(b,r) FMA order).
 * ========================================================================= */

static void kont_dot_mxfp4_4b4r(const float *a0, const float *a1,
                                const float *a2, const float *a3,
                                const uint8_t *w0, uint32_t K, float out[4][4]) {
    const float   *ap[4] = { a0, a1, a2, a3 };
#if defined(KONT_CPU_SIMD_NEON)
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 17u;
    const uint8_t *wp[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    const int8x16_t  lut    = vld1q_s8(k_kont_mxfp4_2x_s8);
    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    float32x4_t acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = vdupq_n_f32(0.0f);
    for (uint32_t blk = 0u; blk < nb; ++blk) {
        const size_t aoff = (size_t)blk * 32u;
        const size_t woff = (size_t)blk * 17u;
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *bp = wp[ri] + woff;
            float32x4_t dsv = vdupq_n_f32(kont_e8m0_to_f32(bp[0]) * 0.5f);
            uint8x16_t qb   = vld1q_u8(bp + 1u);
            int8x16_t  q0   = vqtbl1q_s8(lut, vandq_u8(qb, mask0f));
            int8x16_t  q1   = vqtbl1q_s8(lut, vshrq_n_u8(qb, 4));
            int16x8_t  q0l  = vmovl_s8(vget_low_s8(q0));
            int16x8_t  q0h  = vmovl_high_s8(q0);
            int16x8_t  q1l  = vmovl_s8(vget_low_s8(q1));
            int16x8_t  q1h  = vmovl_high_s8(q1);
            float32x4_t wf0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0l)));
            float32x4_t wf1 = vcvtq_f32_s32(vmovl_high_s16(q0l));
            float32x4_t wf2 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0h)));
            float32x4_t wf3 = vcvtq_f32_s32(vmovl_high_s16(q0h));
            float32x4_t wf4 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1l)));
            float32x4_t wf5 = vcvtq_f32_s32(vmovl_high_s16(q1l));
            float32x4_t wf6 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1h)));
            float32x4_t wf7 = vcvtq_f32_s32(vmovl_high_s16(q1h));
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                const float *ab = ap[bi] + aoff;
                float32x4_t s0 = vmulq_f32(vld1q_f32(ab + 0u),  wf0);
                s0 = vfmaq_f32(s0,         vld1q_f32(ab + 4u),  wf1);
                float32x4_t s1 = vmulq_f32(vld1q_f32(ab + 8u),  wf2);
                s1 = vfmaq_f32(s1,         vld1q_f32(ab + 12u), wf3);
                float32x4_t s2 = vmulq_f32(vld1q_f32(ab + 16u), wf4);
                s2 = vfmaq_f32(s2,         vld1q_f32(ab + 20u), wf5);
                float32x4_t s3 = vmulq_f32(vld1q_f32(ab + 24u), wf6);
                s3 = vfmaq_f32(s3,         vld1q_f32(ab + 28u), wf7);
                float32x4_t bs = vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3));
                acc[bi][ri] = vfmaq_f32(acc[bi][ri], bs, dsv);
            }
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) out[bi][ri] = kont_neon_hsum_f32x4(acc[bi][ri]);
#elif defined(KONT_CPU_SIMD_AVX2)
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 17u;
    const uint8_t *wp[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    const __m128i lut    = _mm_loadu_si128((const __m128i *)k_kont_mxfp4_2x_s8);
    const __m128i mask0f = _mm_set1_epi8(0x0F);
    __m256 acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = _mm256_setzero_ps();
    for (uint32_t blk = 0u; blk < nb; ++blk) {
        const size_t aoff = (size_t)blk * 32u;
        const size_t woff = (size_t)blk * 17u;
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *bp = wp[ri] + woff;
            __m256  dsv = _mm256_set1_ps(kont_e8m0_to_f32(bp[0]) * 0.5f);
            __m128i qb  = _mm_loadu_si128((const __m128i *)(bp + 1u));
            __m128i q0  = _mm_shuffle_epi8(lut, _mm_and_si128(qb, mask0f));
            __m128i q1  = _mm_shuffle_epi8(lut, _mm_and_si128(_mm_srli_epi16(qb, 4), mask0f));
            __m256  wf0 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q0));
            __m256  wf1 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q0, 8)));
            __m256  wf2 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q1));
            __m256  wf3 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q1, 8)));
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                const float *ab = ap[bi] + aoff;
                __m256 s01 = _mm256_add_ps(_mm256_mul_ps(_mm256_loadu_ps(ab + 0u),  wf0),
                                           _mm256_mul_ps(_mm256_loadu_ps(ab + 8u),  wf1));
                __m256 s23 = _mm256_add_ps(_mm256_mul_ps(_mm256_loadu_ps(ab + 16u), wf2),
                                           _mm256_mul_ps(_mm256_loadu_ps(ab + 24u), wf3));
                acc[bi][ri] = _mm256_fmadd_ps(_mm256_add_ps(s01, s23), dsv, acc[bi][ri]);
            }
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) out[bi][ri] = kont_avx2_hsum_f32x8(acc[bi][ri]);
#else
    for (uint32_t bi = 0u; bi < 4u; ++bi) {
        kont_dot_mxfp4_4rows(ap[bi], w0, K, &out[bi][0], &out[bi][1], &out[bi][2], &out[bi][3]);
    }
#endif
}

static inline void kont_dot_bf16_4b4r(const float *a0, const float *a1,
                                      const float *a2, const float *a3,
                                      const uint16_t *w0, uint32_t K, float out[4][4]) {
    const uint16_t *w1 = w0 + K, *w2 = w1 + K, *w3 = w2 + K;
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) {
        float32x4_t av0 = vld1q_f32(a0 + k), av1 = vld1q_f32(a1 + k);
        float32x4_t av2 = vld1q_f32(a2 + k), av3 = vld1q_f32(a3 + k);
        float32x4_t wv0 = kont_neon_load_bf16x4(w0 + k);
        acc[0][0] = vfmaq_f32(acc[0][0], av0, wv0); acc[1][0] = vfmaq_f32(acc[1][0], av1, wv0);
        acc[2][0] = vfmaq_f32(acc[2][0], av2, wv0); acc[3][0] = vfmaq_f32(acc[3][0], av3, wv0);
        float32x4_t wv1 = kont_neon_load_bf16x4(w1 + k);
        acc[0][1] = vfmaq_f32(acc[0][1], av0, wv1); acc[1][1] = vfmaq_f32(acc[1][1], av1, wv1);
        acc[2][1] = vfmaq_f32(acc[2][1], av2, wv1); acc[3][1] = vfmaq_f32(acc[3][1], av3, wv1);
        float32x4_t wv2 = kont_neon_load_bf16x4(w2 + k);
        acc[0][2] = vfmaq_f32(acc[0][2], av0, wv2); acc[1][2] = vfmaq_f32(acc[1][2], av1, wv2);
        acc[2][2] = vfmaq_f32(acc[2][2], av2, wv2); acc[3][2] = vfmaq_f32(acc[3][2], av3, wv2);
        float32x4_t wv3 = kont_neon_load_bf16x4(w3 + k);
        acc[0][3] = vfmaq_f32(acc[0][3], av0, wv3); acc[1][3] = vfmaq_f32(acc[1][3], av1, wv3);
        acc[2][3] = vfmaq_f32(acc[2][3], av2, wv3); acc[3][3] = vfmaq_f32(acc[3][3], av3, wv3);
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) out[bi][ri] = kont_neon_hsum_f32x4(acc[bi][ri]);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) {
        __m256 av0 = _mm256_loadu_ps(a0 + k), av1 = _mm256_loadu_ps(a1 + k);
        __m256 av2 = _mm256_loadu_ps(a2 + k), av3 = _mm256_loadu_ps(a3 + k);
        __m256 wv0 = kont_avx2_load_bf16x8(w0 + k);
        acc[0][0] = _mm256_fmadd_ps(av0, wv0, acc[0][0]); acc[1][0] = _mm256_fmadd_ps(av1, wv0, acc[1][0]);
        acc[2][0] = _mm256_fmadd_ps(av2, wv0, acc[2][0]); acc[3][0] = _mm256_fmadd_ps(av3, wv0, acc[3][0]);
        __m256 wv1 = kont_avx2_load_bf16x8(w1 + k);
        acc[0][1] = _mm256_fmadd_ps(av0, wv1, acc[0][1]); acc[1][1] = _mm256_fmadd_ps(av1, wv1, acc[1][1]);
        acc[2][1] = _mm256_fmadd_ps(av2, wv1, acc[2][1]); acc[3][1] = _mm256_fmadd_ps(av3, wv1, acc[3][1]);
        __m256 wv2 = kont_avx2_load_bf16x8(w2 + k);
        acc[0][2] = _mm256_fmadd_ps(av0, wv2, acc[0][2]); acc[1][2] = _mm256_fmadd_ps(av1, wv2, acc[1][2]);
        acc[2][2] = _mm256_fmadd_ps(av2, wv2, acc[2][2]); acc[3][2] = _mm256_fmadd_ps(av3, wv2, acc[3][2]);
        __m256 wv3 = kont_avx2_load_bf16x8(w3 + k);
        acc[0][3] = _mm256_fmadd_ps(av0, wv3, acc[0][3]); acc[1][3] = _mm256_fmadd_ps(av1, wv3, acc[1][3]);
        acc[2][3] = _mm256_fmadd_ps(av2, wv3, acc[2][3]); acc[3][3] = _mm256_fmadd_ps(av3, wv3, acc[3][3]);
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) out[bi][ri] = kont_avx2_hsum_f32x8(acc[bi][ri]);
#else
    kont_dot_bf16_4rows(a0, w0, K, &out[0][0], &out[0][1], &out[0][2], &out[0][3]);
    kont_dot_bf16_4rows(a1, w0, K, &out[1][0], &out[1][1], &out[1][2], &out[1][3]);
    kont_dot_bf16_4rows(a2, w0, K, &out[2][0], &out[2][1], &out[2][2], &out[2][3]);
    kont_dot_bf16_4rows(a3, w0, K, &out[3][0], &out[3][1], &out[3][2], &out[3][3]);
    return;
#endif
    const float *ap[4] = { a0, a1, a2, a3 };
    for (; k < K; ++k) {
        float wf0 = kont_bf16_to_f32(w0[k]), wf1 = kont_bf16_to_f32(w1[k]);
        float wf2 = kont_bf16_to_f32(w2[k]), wf3 = kont_bf16_to_f32(w3[k]);
        for (uint32_t bi = 0u; bi < 4u; ++bi) {
            float av = ap[bi][k];
            out[bi][0] += av * wf0; out[bi][1] += av * wf1;
            out[bi][2] += av * wf2; out[bi][3] += av * wf3;
        }
    }
}

static inline void kont_dot_f16_4b4r(const float *a0, const float *a1,
                                     const float *a2, const float *a3,
                                     const uint16_t *w0, uint32_t K, float out[4][4]) {
    const uint16_t *w1 = w0 + K, *w2 = w1 + K, *w3 = w2 + K;
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) {
        float32x4_t av0 = vld1q_f32(a0 + k), av1 = vld1q_f32(a1 + k);
        float32x4_t av2 = vld1q_f32(a2 + k), av3 = vld1q_f32(a3 + k);
        float32x4_t wv0 = kont_neon_load_f16x4(w0 + k);
        acc[0][0] = vfmaq_f32(acc[0][0], av0, wv0); acc[1][0] = vfmaq_f32(acc[1][0], av1, wv0);
        acc[2][0] = vfmaq_f32(acc[2][0], av2, wv0); acc[3][0] = vfmaq_f32(acc[3][0], av3, wv0);
        float32x4_t wv1 = kont_neon_load_f16x4(w1 + k);
        acc[0][1] = vfmaq_f32(acc[0][1], av0, wv1); acc[1][1] = vfmaq_f32(acc[1][1], av1, wv1);
        acc[2][1] = vfmaq_f32(acc[2][1], av2, wv1); acc[3][1] = vfmaq_f32(acc[3][1], av3, wv1);
        float32x4_t wv2 = kont_neon_load_f16x4(w2 + k);
        acc[0][2] = vfmaq_f32(acc[0][2], av0, wv2); acc[1][2] = vfmaq_f32(acc[1][2], av1, wv2);
        acc[2][2] = vfmaq_f32(acc[2][2], av2, wv2); acc[3][2] = vfmaq_f32(acc[3][2], av3, wv2);
        float32x4_t wv3 = kont_neon_load_f16x4(w3 + k);
        acc[0][3] = vfmaq_f32(acc[0][3], av0, wv3); acc[1][3] = vfmaq_f32(acc[1][3], av1, wv3);
        acc[2][3] = vfmaq_f32(acc[2][3], av2, wv3); acc[3][3] = vfmaq_f32(acc[3][3], av3, wv3);
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) out[bi][ri] = kont_neon_hsum_f32x4(acc[bi][ri]);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) {
        __m256 av0 = _mm256_loadu_ps(a0 + k), av1 = _mm256_loadu_ps(a1 + k);
        __m256 av2 = _mm256_loadu_ps(a2 + k), av3 = _mm256_loadu_ps(a3 + k);
        __m256 wv0 = kont_avx2_load_f16x8(w0 + k);
        acc[0][0] = _mm256_fmadd_ps(av0, wv0, acc[0][0]); acc[1][0] = _mm256_fmadd_ps(av1, wv0, acc[1][0]);
        acc[2][0] = _mm256_fmadd_ps(av2, wv0, acc[2][0]); acc[3][0] = _mm256_fmadd_ps(av3, wv0, acc[3][0]);
        __m256 wv1 = kont_avx2_load_f16x8(w1 + k);
        acc[0][1] = _mm256_fmadd_ps(av0, wv1, acc[0][1]); acc[1][1] = _mm256_fmadd_ps(av1, wv1, acc[1][1]);
        acc[2][1] = _mm256_fmadd_ps(av2, wv1, acc[2][1]); acc[3][1] = _mm256_fmadd_ps(av3, wv1, acc[3][1]);
        __m256 wv2 = kont_avx2_load_f16x8(w2 + k);
        acc[0][2] = _mm256_fmadd_ps(av0, wv2, acc[0][2]); acc[1][2] = _mm256_fmadd_ps(av1, wv2, acc[1][2]);
        acc[2][2] = _mm256_fmadd_ps(av2, wv2, acc[2][2]); acc[3][2] = _mm256_fmadd_ps(av3, wv2, acc[3][2]);
        __m256 wv3 = kont_avx2_load_f16x8(w3 + k);
        acc[0][3] = _mm256_fmadd_ps(av0, wv3, acc[0][3]); acc[1][3] = _mm256_fmadd_ps(av1, wv3, acc[1][3]);
        acc[2][3] = _mm256_fmadd_ps(av2, wv3, acc[2][3]); acc[3][3] = _mm256_fmadd_ps(av3, wv3, acc[3][3]);
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) out[bi][ri] = kont_avx2_hsum_f32x8(acc[bi][ri]);
#else
    kont_dot_f16_4rows(a0, w0, K, &out[0][0], &out[0][1], &out[0][2], &out[0][3]);
    kont_dot_f16_4rows(a1, w0, K, &out[1][0], &out[1][1], &out[1][2], &out[1][3]);
    kont_dot_f16_4rows(a2, w0, K, &out[2][0], &out[2][1], &out[2][2], &out[2][3]);
    kont_dot_f16_4rows(a3, w0, K, &out[3][0], &out[3][1], &out[3][2], &out[3][3]);
    return;
#endif
    const float *ap[4] = { a0, a1, a2, a3 };
    for (; k < K; ++k) {
        float wf0 = kont_cpu_f16_lut_read(w0[k]), wf1 = kont_cpu_f16_lut_read(w1[k]);
        float wf2 = kont_cpu_f16_lut_read(w2[k]), wf3 = kont_cpu_f16_lut_read(w3[k]);
        for (uint32_t bi = 0u; bi < 4u; ++bi) {
            float av = ap[bi][k];
            out[bi][0] += av * wf0; out[bi][1] += av * wf1;
            out[bi][2] += av * wf2; out[bi][3] += av * wf3;
        }
    }
}

/* =========================================================================
 * 3. Multi-Core 0-ULP 2D Block-Scaled FP8_E4M3 GEMM/GEMV Dispatcher
 * ========================================================================= */

typedef struct {
    float         *y;
    const float   *x;
    const uint8_t *w;          /* Base weight pointer (row 0 of full tensor) */
    const float   *scale_inv;  /* 2D scale_inv [scale_rows, scale_cols] */
    uint32_t       row_off;
    uint32_t       B;
    uint32_t       N;
    uint32_t       K;
    uint32_t       br;
    uint32_t       bc;
    uint32_t       scale_cols;
} kont_fp8_block_gemm_task_t;

static inline float kont_dot_fp8_block_1row(const float *a, const uint8_t *w_row,
                                            const float *srow, uint32_t K, uint32_t bc) {
    const uint32_t n_cblks = (K + bc - 1u) / bc;
    float total = 0.0f;
    for (uint32_t cb = 0u; cb < n_cblks; ++cb) {
        uint32_t k0  = cb * bc;
        uint32_t len = (k0 + bc <= K) ? bc : (K - k0);
        total += kont_dot_fp8_1row(a + k0, w_row + k0, len) * srow[cb];
    }
    return total;
}

static void kont_fp8_block_gemm_row_slice(void *raw, uint32_t r_lo, uint32_t r_hi) {
    const kont_fp8_block_gemm_task_t *t = (const kont_fp8_block_gemm_task_t *)raw;
    const uint32_t B = t->B, N = t->N, K = t->K;
    const uint32_t br = t->br, bc = t->bc, scols = t->scale_cols;
    const uint32_t n_cblks = (K + bc - 1u) / bc;
    uint32_t r = r_lo;

    for (; r + 4u <= r_hi; r += 4u) {
        const uint32_t gr0 = t->row_off + r;
        const uint8_t *w0  = t->w + (size_t)(gr0 + 0u) * K;
        const uint8_t *w1  = w0 + K;
        const uint8_t *w2  = w1 + K;
        const uint8_t *w3  = w2 + K;
        const float   *sr0 = t->scale_inv + (size_t)((gr0 + 0u) / br) * scols;
        const float   *sr1 = t->scale_inv + (size_t)((gr0 + 1u) / br) * scols;
        const float   *sr2 = t->scale_inv + (size_t)((gr0 + 2u) / br) * scols;
        const float   *sr3 = t->scale_inv + (size_t)((gr0 + 3u) / br) * scols;

        uint32_t b = 0u;
        for (; b + 4u <= B; b += 4u) {
            const float *a0 = t->x + (size_t)(b + 0u) * K;
            const float *a1 = t->x + (size_t)(b + 1u) * K;
            const float *a2 = t->x + (size_t)(b + 2u) * K;
            const float *a3 = t->x + (size_t)(b + 3u) * K;
            float sum[4][4];
            memset(sum, 0, sizeof(sum));
            for (uint32_t cb = 0u; cb < n_cblks; ++cb) {
                uint32_t k0  = cb * bc;
                uint32_t len = (k0 + bc <= K) ? bc : (K - k0);
                float td[4][4];
                kont_dot_fp8_strided_4b4r(a0 + k0, a1 + k0, a2 + k0, a3 + k0,
                                          w0 + k0, w1 + k0, w2 + k0, w3 + k0, len, td);
                const float s0 = sr0[cb], s1 = sr1[cb], s2 = sr2[cb], s3 = sr3[cb];
                for (uint32_t bi = 0u; bi < 4u; ++bi) {
                    sum[bi][0] += td[bi][0] * s0;
                    sum[bi][1] += td[bi][1] * s1;
                    sum[bi][2] += td[bi][2] * s2;
                    sum[bi][3] += td[bi][3] * s3;
                }
            }
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                float *yb = t->y + (size_t)(b + bi) * N + r;
                yb[0] = sum[bi][0]; yb[1] = sum[bi][1];
                yb[2] = sum[bi][2]; yb[3] = sum[bi][3];
            }
        }
        for (; b < B; ++b) {
            const float *xb = t->x + (size_t)b * K;
            float o0 = 0.0f, o1 = 0.0f, o2 = 0.0f, o3 = 0.0f;
            for (uint32_t cb = 0u; cb < n_cblks; ++cb) {
                uint32_t k0  = cb * bc;
                uint32_t len = (k0 + bc <= K) ? bc : (K - k0);
                float t0 = 0.0f, t1 = 0.0f, t2 = 0.0f, t3 = 0.0f;
                kont_dot_fp8_strided_4rows(xb + k0, w0 + k0, w1 + k0, w2 + k0, w3 + k0,
                                           len, &t0, &t1, &t2, &t3);
                o0 += t0 * sr0[cb];
                o1 += t1 * sr1[cb];
                o2 += t2 * sr2[cb];
                o3 += t3 * sr3[cb];
            }
            float *yb = t->y + (size_t)b * N + r;
            yb[0] = o0; yb[1] = o1; yb[2] = o2; yb[3] = o3;
        }
    }
    for (; r < r_hi; ++r) {
        const uint32_t gr  = t->row_off + r;
        const uint8_t *wr  = t->w + (size_t)gr * K;
        const float   *sr  = t->scale_inv + (size_t)(gr / br) * scols;
        for (uint32_t b = 0u; b < B; ++b) {
            t->y[(size_t)b * N + r] = kont_dot_fp8_block_1row(t->x + (size_t)b * K, wr, sr, K, bc);
        }
    }
}

static int kont_gemm_nt_fp8_block_simd_ex(const kont_weight_tensor_t *wt, uint32_t row_off,
                                          float *y, const float *x,
                                          uint32_t B, uint32_t N, uint32_t K,
                                          uint32_t max_threads, int force_parallel) {
    if (!wt || !wt->data || !wt->scale_inv || wt->dtype != KONT_DTYPE_FP8_E4M3 ||
        wt->scale_block_r == 0u || wt->scale_block_c == 0u || wt->scale_cols == 0u ||
        !y || !x || B == 0u || N == 0u || K == 0u) {
        return 0;
    }
    kont_cpu_fp8_lut_ensure();
    kont_fp8_block_gemm_task_t task = {
        y, x, (const uint8_t *)wt->data, wt->scale_inv,
        row_off, B, N, K, wt->scale_block_r, wt->scale_block_c, wt->scale_cols
    };
    /* FP8 unpack + tile scaling carries ~4x compute weight vs F32 */
    uint64_t work_ops = (uint64_t)B * (uint64_t)N * (uint64_t)K * 4ULL;
    kont_cpu_pool_parallel_for_ex(kont_fp8_block_gemm_row_slice, &task, N, work_ops,
                                  max_threads, force_parallel);
    return 1;
}

/* =========================================================================
 * 4. Exhaustive ADR-0034 0-ULP Parity & Bit-Exact Unpack Self-Verifier
 * ========================================================================= */

static int32_t kont_verify_cpu_simd_frontier_0ulp_impl(void) {
    kont_cpu_f16_lut_ensure();
    kont_cpu_fp8_lut_ensure();

    /* 1. Exhaustive 256/256 bit-exact check: in-register SIMD FP8 unpack == kont_fp8_e4m3_to_f32 */
    uint8_t all_codes[256];
    for (uint32_t i = 0u; i < 256u; ++i) all_codes[i] = (uint8_t)i;
#if defined(KONT_CPU_SIMD_NEON)
    for (uint32_t i = 0u; i < 256u; i += 4u) {
        float got[4];
        vst1q_f32(got, kont_neon_load_fp8x4(all_codes + i));
        for (uint32_t j = 0u; j < 4u; ++j) {
            uint8_t code = all_codes[i + j];
            float ref = kont_fp8_e4m3_to_f32(code);
            if ((code & 0x7Fu) == 0x7Fu) {
                if (!isnan(got[j]) || !isnan(ref)) return 0;
            } else {
                uint32_t ub = 0u, ur = 0u;
                memcpy(&ub, &got[j], 4u);
                memcpy(&ur, &ref, 4u);
                if (ub != ur) return 0;
            }
        }
    }
#elif defined(KONT_CPU_SIMD_AVX2)
    for (uint32_t i = 0u; i < 256u; i += 8u) {
        float got[8];
        _mm256_storeu_ps(got, kont_avx2_load_fp8x8(all_codes + i));
        for (uint32_t j = 0u; j < 8u; ++j) {
            uint8_t code = all_codes[i + j];
            float ref = kont_fp8_e4m3_to_f32(code);
            if ((code & 0x7Fu) == 0x7Fu) {
                if (!isnan(got[j]) || !isnan(ref)) return 0;
            } else {
                uint32_t ub = 0u, ur = 0u;
                memcpy(&ub, &got[j], 4u);
                memcpy(&ur, &ref, 4u);
                if (ub != ur) return 0;
            }
        }
    }
#endif

    /* 2. Parametric 2D Block-Scaled FP8 across [64,64], [128,128], and non-aligned [48,32]
     *    with non-multiple N=67, non-zero row_off=19, K=256, B in {1,3,4,16}. */
    const uint32_t tot_rows = 128u, row_off = 19u, N = 67u, K = 256u, B = 16u;
    const uint32_t brs[3] = { 64u, 128u, 48u };
    const uint32_t bcs[3] = { 64u, 128u, 32u };

    float   *x1  = kont_alloc_aligned_f32(K);
    float   *xb  = kont_alloc_aligned_f32((size_t)B * K);
    uint8_t *w8  = kont_alloc_aligned_u8((size_t)tot_rows * K);
    float   *y1  = kont_alloc_aligned_f32(N);
    float   *y3  = kont_alloc_aligned_f32((size_t)3u * N);
    float   *y4  = kont_alloc_aligned_f32((size_t)4u * N);
    float   *yb1 = kont_alloc_aligned_f32((size_t)B * N);
    float   *ybN = kont_alloc_aligned_f32((size_t)B * N);
    if (!x1 || !xb || !w8 || !y1 || !y3 || !y4 || !yb1 || !ybN) {
        free(x1); free(xb); free(w8); free(y1); free(y3); free(y4); free(yb1); free(ybN);
        return 0;
    }

    uint64_t rng = 0x34A5C719E2B04D81ULL;
    for (uint32_t k = 0u; k < K; ++k) {
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        x1[k] = ((float)((int32_t)(rng >> 33) - 1073741824) / 1073741824.0f) * 1.1f;
    }
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t k = 0u; k < K; ++k) {
            xb[(size_t)b * K + k] = (b == 0u || b == 2u || b == 3u || b == B - 1u)
                ? x1[k] : (x1[k] * (float)(b + 1u) * 0.13f);
        }
    }
    for (size_t i = 0u; i < (size_t)tot_rows * K; ++i) {
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        uint8_t c = (uint8_t)(rng >> 56);
        if ((c & 0x7Fu) == 0x7Fu) c = 0x7Eu;
        w8[i] = c;
    }

    int32_t ok = 1;
    for (uint32_t cfg = 0u; cfg < 3u && ok; ++cfg) {
        uint32_t br = brs[cfg], bc = bcs[cfg];
        uint32_t srows = (tot_rows + br - 1u) / br;
        uint32_t scols = (K + bc - 1u) / bc;
        float *sc = kont_alloc_aligned_f32((size_t)srows * scols);
        if (!sc) { ok = 0; break; }
        for (size_t i = 0u; i < (size_t)srows * scols; ++i) {
            rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
            sc[i] = 0.05f + 0.45f * ((float)((rng >> 40) & 0xFFFFu) / 65535.0f);
        }
        kont_weight_tensor_t wt;
        memset(&wt, 0, sizeof(wt));
        wt.data = w8;
        wt.dtype = KONT_DTYPE_FP8_E4M3;
        wt.rows = tot_rows;
        wt.cols = K;
        wt.scale_inv = sc;
        wt.scale_block_r = br;
        wt.scale_block_c = bc;
        wt.scale_cols = scols;

        /* Reference double-precision oracle + 1-row scalar check */
        if (!kont_gemm_nt_fp8_block_simd_ex(&wt, row_off, y1,  x1, 1u, N, K, 1u, 0)) ok = 0;
        if (ok && !kont_gemm_nt_fp8_block_simd_ex(&wt, row_off, y3,  xb, 3u, N, K, 1u, 0)) ok = 0;
        if (ok && !kont_gemm_nt_fp8_block_simd_ex(&wt, row_off, y4,  xb, 4u, N, K, 1u, 0)) ok = 0;
        if (ok && !kont_gemm_nt_fp8_block_simd_ex(&wt, row_off, yb1, xb, B,  N, K, 1u, 0)) ok = 0;
        if (ok && !kont_gemm_nt_fp8_block_simd_ex(&wt, row_off, ybN, xb, B,  N, K, kont_cpu_pool_threads(), 1)) ok = 0;

        for (uint32_t r = 0u; r < N && ok; ++r) {
            uint32_t gr = row_off + r;
            const uint8_t *wr = w8 + (size_t)gr * K;
            const float *sr = sc + (size_t)(gr / br) * scols;
            double ref = 0.0;
            for (uint32_t k = 0u; k < K; ++k) {
                ref += (double)x1[k] * ((double)kont_fp8_e4m3_to_f32(wr[k]) * (double)sr[k / bc]);
            }
            float single_r = kont_dot_fp8_block_1row(x1, wr, sr, K, bc);
            if (memcmp(&y1[r], &single_r, sizeof(float)) != 0) ok = 0;
            if (isnan(y1[r]) || fabsf((float)ref - y1[r]) > 1e-3f) ok = 0;
        }
        /* Strict 0-ULP invariance: B=1 == B=3 (slot 0,2) == B=4 (slot 0,3) == B=16 (slot 0,15) & T=1 == T=pool */
        if (ok && (memcmp(y1, y3, (size_t)N * sizeof(float)) != 0 ||
                   memcmp(y1, y3 + (size_t)2u * N, (size_t)N * sizeof(float)) != 0 ||
                   memcmp(y1, y4, (size_t)N * sizeof(float)) != 0 ||
                   memcmp(y1, y4 + (size_t)3u * N, (size_t)N * sizeof(float)) != 0 ||
                   memcmp(y1, yb1, (size_t)N * sizeof(float)) != 0 ||
                   memcmp(y1, yb1 + (size_t)(B - 1u) * N, (size_t)N * sizeof(float)) != 0 ||
                   memcmp(yb1, ybN, (size_t)B * N * sizeof(float)) != 0)) {
            ok = 0;
        }
        free(sc);
    }

    free(x1); free(xb); free(w8); free(y1); free(y3); free(y4); free(yb1); free(ybN);
    return ok ? 1 : 0;
}

#endif /* KONT_CPU_SIMD_FRONTIER_H */
