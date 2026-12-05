/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable Multi-Quant CPU SIMD Block Microkernels (Q8_0, Q4_K_M, Q6_K),
 * Unified Pthread Row-Tiled GEMM Dispatcher, and 4-Way 0-ULP Parity Verifier.
 */

#ifndef KONT_CPU_SIMD_QUANT_H
#define KONT_CPU_SIMD_QUANT_H

#include "cpu_simd_float.h"

/* =========================================================================
 * 4. Q8_0 Fused Block-Quantized Microkernel (34B / 32 weights)
 * ========================================================================= */

static inline float kont_q8_read_scale(const uint8_t *blk) {
    uint16_t d_bits = 0u;
    memcpy(&d_bits, blk, sizeof(uint16_t));
    return kont_cpu_f16_lut_read(d_bits);
}

#if defined(KONT_CPU_SIMD_NEON)

#define KONT_NEON_Q8_BLOCK_ACC(vacc, blk_ptr, a0, a1, a2, a3, a4, a5, a6, a7)            \
    do {                                                                                  \
        float d_ = kont_q8_read_scale(blk_ptr);                                           \
        const int8_t *qp_ = (const int8_t *)((blk_ptr) + 2u);                             \
        int8x16_t q0_ = vld1q_s8(qp_);                                                    \
        int8x16_t q1_ = vld1q_s8(qp_ + 16u);                                              \
        int16x8_t q0l_ = vmovl_s8(vget_low_s8(q0_));                                      \
        int16x8_t q0h_ = vmovl_high_s8(q0_);                                              \
        int16x8_t q1l_ = vmovl_s8(vget_low_s8(q1_));                                      \
        int16x8_t q1h_ = vmovl_high_s8(q1_);                                              \
        float32x4_t s0_ = vmulq_f32((a0), vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0l_))));  \
        s0_ = vfmaq_f32(s0_, (a1), vcvtq_f32_s32(vmovl_high_s16(q0l_)));                  \
        float32x4_t s1_ = vmulq_f32((a2), vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0h_))));  \
        s1_ = vfmaq_f32(s1_, (a3), vcvtq_f32_s32(vmovl_high_s16(q0h_)));                  \
        float32x4_t s2_ = vmulq_f32((a4), vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1l_))));  \
        s2_ = vfmaq_f32(s2_, (a5), vcvtq_f32_s32(vmovl_high_s16(q1l_)));                  \
        float32x4_t s3_ = vmulq_f32((a6), vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1h_))));  \
        s3_ = vfmaq_f32(s3_, (a7), vcvtq_f32_s32(vmovl_high_s16(q1h_)));                  \
        float32x4_t bs_ = vaddq_f32(vaddq_f32(s0_, s1_), vaddq_f32(s2_, s3_));            \
        (vacc) = vfmaq_f32((vacc), bs_, vdupq_n_f32(d_));                                 \
    } while (0)

static float kont_dot_q8_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 5u;
    float32x4_t vacc = vdupq_n_f32(0.0f);
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        float32x4_t a0 = vld1q_f32(ap + 0u),  a1 = vld1q_f32(ap + 4u);
        float32x4_t a2 = vld1q_f32(ap + 8u),  a3 = vld1q_f32(ap + 12u);
        float32x4_t a4 = vld1q_f32(ap + 16u), a5 = vld1q_f32(ap + 20u);
        float32x4_t a6 = vld1q_f32(ap + 24u), a7 = vld1q_f32(ap + 28u);
        KONT_NEON_Q8_BLOCK_ACC(vacc, w + (size_t)b * 34u, a0, a1, a2, a3, a4, a5, a6, a7);
    }
    return kont_neon_hsum_f32x4(vacc);
}

static void kont_dot_q8_4rows(const float *a, const uint8_t *w0, uint32_t K,
                              float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 34u;
    const uint8_t *w1 = w0 + stride, *w2 = w1 + stride, *w3 = w2 + stride;
    float32x4_t c0 = vdupq_n_f32(0.0f), c1 = vdupq_n_f32(0.0f), c2 = vdupq_n_f32(0.0f), c3 = vdupq_n_f32(0.0f);
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        float32x4_t a0 = vld1q_f32(ap + 0u),  a1 = vld1q_f32(ap + 4u);
        float32x4_t a2 = vld1q_f32(ap + 8u),  a3 = vld1q_f32(ap + 12u);
        float32x4_t a4 = vld1q_f32(ap + 16u), a5 = vld1q_f32(ap + 20u);
        float32x4_t a6 = vld1q_f32(ap + 24u), a7 = vld1q_f32(ap + 28u);
        const size_t off = (size_t)b * 34u;
        KONT_NEON_Q8_BLOCK_ACC(c0, w0 + off, a0, a1, a2, a3, a4, a5, a6, a7);
        KONT_NEON_Q8_BLOCK_ACC(c1, w1 + off, a0, a1, a2, a3, a4, a5, a6, a7);
        KONT_NEON_Q8_BLOCK_ACC(c2, w2 + off, a0, a1, a2, a3, a4, a5, a6, a7);
        KONT_NEON_Q8_BLOCK_ACC(c3, w3 + off, a0, a1, a2, a3, a4, a5, a6, a7);
    }
    *o0 = kont_neon_hsum_f32x4(c0); *o1 = kont_neon_hsum_f32x4(c1);
    *o2 = kont_neon_hsum_f32x4(c2); *o3 = kont_neon_hsum_f32x4(c3);
}

#elif defined(KONT_CPU_SIMD_AVX2)

#define KONT_AVX2_Q8_BLOCK_ACC(vacc, blk_ptr, a0, a1, a2, a3)                            \
    do {                                                                                  \
        float d_ = kont_q8_read_scale(blk_ptr);                                           \
        const uint8_t *qp_ = (blk_ptr) + 2u;                                              \
        __m128i q0_ = _mm_loadu_si128((const __m128i *)qp_);                              \
        __m128i q1_ = _mm_loadu_si128((const __m128i *)(qp_ + 16u));                      \
        __m256 w0_ = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q0_));                       \
        __m256 w1_ = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q0_, 8)));    \
        __m256 w2_ = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q1_));                       \
        __m256 w3_ = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q1_, 8)));    \
        __m256 s01_ = _mm256_add_ps(_mm256_mul_ps((a0), w0_), _mm256_mul_ps((a1), w1_));  \
        __m256 s23_ = _mm256_add_ps(_mm256_mul_ps((a2), w2_), _mm256_mul_ps((a3), w3_));  \
        (vacc) = _mm256_fmadd_ps(_mm256_add_ps(s01_, s23_), _mm256_set1_ps(d_), (vacc));  \
    } while (0)

static float kont_dot_q8_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 5u;
    __m256 vacc = _mm256_setzero_ps();
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        __m256 a0 = _mm256_loadu_ps(ap + 0u),  a1 = _mm256_loadu_ps(ap + 8u);
        __m256 a2 = _mm256_loadu_ps(ap + 16u), a3 = _mm256_loadu_ps(ap + 24u);
        KONT_AVX2_Q8_BLOCK_ACC(vacc, w + (size_t)b * 34u, a0, a1, a2, a3);
    }
    return kont_avx2_hsum_f32x8(vacc);
}

static void kont_dot_q8_4rows(const float *a, const uint8_t *w0, uint32_t K,
                              float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 34u;
    const uint8_t *w1 = w0 + stride, *w2 = w1 + stride, *w3 = w2 + stride;
    __m256 c0 = _mm256_setzero_ps(), c1 = _mm256_setzero_ps(), c2 = _mm256_setzero_ps(), c3 = _mm256_setzero_ps();
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        __m256 a0 = _mm256_loadu_ps(ap + 0u),  a1 = _mm256_loadu_ps(ap + 8u);
        __m256 a2 = _mm256_loadu_ps(ap + 16u), a3 = _mm256_loadu_ps(ap + 24u);
        const size_t off = (size_t)b * 34u;
        KONT_AVX2_Q8_BLOCK_ACC(c0, w0 + off, a0, a1, a2, a3);
        KONT_AVX2_Q8_BLOCK_ACC(c1, w1 + off, a0, a1, a2, a3);
        KONT_AVX2_Q8_BLOCK_ACC(c2, w2 + off, a0, a1, a2, a3);
        KONT_AVX2_Q8_BLOCK_ACC(c3, w3 + off, a0, a1, a2, a3);
    }
    *o0 = kont_avx2_hsum_f32x8(c0); *o1 = kont_avx2_hsum_f32x8(c1);
    *o2 = kont_avx2_hsum_f32x8(c2); *o3 = kont_avx2_hsum_f32x8(c3);
}

#else

static inline void kont_scalar_q8_block_acc(float acc[4], const uint8_t *blk, const float *ap) {
    float d = kont_q8_read_scale(blk);
    const int8_t *qs = (const int8_t *)(blk + 2u);
    float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
    for (uint32_t i = 0u; i < 8u; ++i) {
        s0 += ap[i] * (float)qs[i];
        s1 += ap[8u + i] * (float)qs[8u + i];
        s2 += ap[16u + i] * (float)qs[16u + i];
        s3 += ap[24u + i] * (float)qs[24u + i];
    }
    acc[0] += s0 * d; acc[1] += s1 * d; acc[2] += s2 * d; acc[3] += s3 * d;
}

static float kont_dot_q8_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 5u;
    float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint32_t b = 0u; b < nb; ++b) {
        kont_scalar_q8_block_acc(acc, w + (size_t)b * 34u, a + (size_t)b * 32u);
    }
    return (acc[0] + acc[1]) + (acc[2] + acc[3]);
}

static void kont_dot_q8_4rows(const float *a, const uint8_t *w0, uint32_t K,
                              float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 34u;
    const uint8_t *w1 = w0 + stride, *w2 = w1 + stride, *w3 = w2 + stride;
    float c0[4] = {0,0,0,0}, c1[4] = {0,0,0,0}, c2[4] = {0,0,0,0}, c3[4] = {0,0,0,0};
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        const size_t off = (size_t)b * 34u;
        kont_scalar_q8_block_acc(c0, w0 + off, ap); kont_scalar_q8_block_acc(c1, w1 + off, ap);
        kont_scalar_q8_block_acc(c2, w2 + off, ap); kont_scalar_q8_block_acc(c3, w3 + off, ap);
    }
    *o0 = (c0[0] + c0[1]) + (c0[2] + c0[3]); *o1 = (c1[0] + c1[1]) + (c1[2] + c1[3]);
    *o2 = (c2[0] + c2[1]) + (c2[2] + c2[3]); *o3 = (c3[0] + c3[1]) + (c3[2] + c3[3]);
}

#endif

/* =========================================================================
 * 5. Q4_K_M Fused Super-Block Microkernel (144B / 256 weights)
 * ========================================================================= */

static inline void kont_q4k_xsums_256(const float *a256, float xsum[8]) {
    for (uint32_t s = 0u; s < 8u; ++s) {
        const float *p = a256 + (size_t)s * 32u;
#if defined(KONT_CPU_SIMD_NEON)
        float32x4_t v = vaddq_f32(vaddq_f32(vld1q_f32(p), vld1q_f32(p + 4u)),
                                  vaddq_f32(vld1q_f32(p + 8u), vld1q_f32(p + 12u)));
        v = vaddq_f32(v, vaddq_f32(vaddq_f32(vld1q_f32(p + 16u), vld1q_f32(p + 20u)),
                                   vaddq_f32(vld1q_f32(p + 24u), vld1q_f32(p + 28u))));
        xsum[s] = kont_neon_hsum_f32x4(v);
#elif defined(KONT_CPU_SIMD_AVX2)
        __m256 v = _mm256_add_ps(_mm256_add_ps(_mm256_loadu_ps(p), _mm256_loadu_ps(p + 8u)),
                                 _mm256_add_ps(_mm256_loadu_ps(p + 16u), _mm256_loadu_ps(p + 24u)));
        xsum[s] = kont_avx2_hsum_f32x8(v);
#else
        float acc = 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) acc += p[i];
        xsum[s] = acc;
#endif
    }
}

static inline float kont_q4k_superblock_dot(const float *a256, const float xsum[8], const uint8_t *blk) {
    uint16_t d_bits = 0u, dmin_bits = 0u;
    memcpy(&d_bits, blk, 2u);
    memcpy(&dmin_bits, blk + 2u, 2u);
    const float d    = kont_cpu_f16_lut_read(d_bits);
    const float dmin = kont_cpu_f16_lut_read(dmin_bits);
    const uint8_t *sb = blk + 4u;
    const uint8_t *qs = blk + 16u;
    uint8_t sc[8], mn[8];
    for (uint32_t j = 0u; j < 4u; ++j) {
        sc[j] = sb[j] & 63u;
        mn[j] = sb[j + 4u] & 63u;
    }
    for (uint32_t j = 4u; j < 8u; ++j) {
        sc[j] = (uint8_t)((sb[j + 4u] & 0xFu) | ((sb[j - 4u] >> 6u) << 4u));
        mn[j] = (uint8_t)((sb[j + 4u] >> 4u)  | ((sb[j] >> 6u) << 4u));
    }
    float total = 0.0f;
#if defined(KONT_CPU_SIMD_NEON)
    const uint8x16_t m0f = vdupq_n_u8(0x0Fu);
    for (uint32_t g = 0u; g < 4u; ++g) {
        const uint8_t *qg = qs + g * 32u;
        const float *ag = a256 + g * 64u;
        uint8x16_t r0 = vld1q_u8(qg), r1 = vld1q_u8(qg + 16u);
        float32x4_t lo_s = vaddq_f32(kont_neon_dot_u8x16_f32(ag,        vandq_u8(r0, m0f)),
                                     kont_neon_dot_u8x16_f32(ag + 16u,  vandq_u8(r1, m0f)));
        float32x4_t hi_s = vaddq_f32(kont_neon_dot_u8x16_f32(ag + 32u,  vshrq_n_u8(r0, 4)),
                                     kont_neon_dot_u8x16_f32(ag + 48u,  vshrq_n_u8(r1, 4)));
        total += (d * (float)sc[2u * g])      * kont_neon_hsum_f32x4(lo_s) - (dmin * (float)mn[2u * g])      * xsum[2u * g];
        total += (d * (float)sc[2u * g + 1u]) * kont_neon_hsum_f32x4(hi_s) - (dmin * (float)mn[2u * g + 1u]) * xsum[2u * g + 1u];
    }
#elif defined(KONT_CPU_SIMD_AVX2)
    const __m128i m0f = _mm_set1_epi8(0x0F);
    for (uint32_t g = 0u; g < 4u; ++g) {
        const uint8_t *qg = qs + g * 32u;
        const float *ag = a256 + g * 64u;
        __m128i r0 = _mm_loadu_si128((const __m128i *)qg);
        __m128i r1 = _mm_loadu_si128((const __m128i *)(qg + 16u));
        __m256 lo_s = _mm256_add_ps(kont_avx2_dot_u8x16_f32(ag,       _mm_and_si128(r0, m0f)),
                                    kont_avx2_dot_u8x16_f32(ag + 16u, _mm_and_si128(r1, m0f)));
        __m256 hi_s = _mm256_add_ps(kont_avx2_dot_u8x16_f32(ag + 32u, _mm_and_si128(_mm_srli_epi16(r0, 4), m0f)),
                                    kont_avx2_dot_u8x16_f32(ag + 48u, _mm_and_si128(_mm_srli_epi16(r1, 4), m0f)));
        total += (d * (float)sc[2u * g])      * kont_avx2_hsum_f32x8(lo_s) - (dmin * (float)mn[2u * g])      * xsum[2u * g];
        total += (d * (float)sc[2u * g + 1u]) * kont_avx2_hsum_f32x8(hi_s) - (dmin * (float)mn[2u * g + 1u]) * xsum[2u * g + 1u];
    }
#else
    for (uint32_t g = 0u; g < 4u; ++g) {
        const uint8_t *qg = qs + g * 32u;
        const float *ag = a256 + g * 64u;
        float lo_s = 0.0f, hi_s = 0.0f;
        for (uint32_t l = 0u; l < 32u; ++l) {
            lo_s += ag[l]       * (float)(qg[l] & 0xFu);
            hi_s += ag[l + 32u] * (float)(qg[l] >> 4u);
        }
        total += (d * (float)sc[2u * g])      * lo_s - (dmin * (float)mn[2u * g])      * xsum[2u * g];
        total += (d * (float)sc[2u * g + 1u]) * hi_s - (dmin * (float)mn[2u * g + 1u]) * xsum[2u * g + 1u];
    }
#endif
    return total;
}

static float kont_dot_q4k_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 8u;
    float acc = 0.0f;
    for (uint32_t b = 0u; b < nb; ++b) {
        float xsum[8];
        const float *ap = a + (size_t)b * 256u;
        kont_q4k_xsums_256(ap, xsum);
        acc += kont_q4k_superblock_dot(ap, xsum, w + (size_t)b * 144u);
    }
    return acc;
}

static void kont_dot_q4k_4rows(const float *a, const uint8_t *w0, uint32_t K,
                               float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 8u;
    const size_t stride = (size_t)nb * 144u;
    const uint8_t *w1 = w0 + stride, *w2 = w1 + stride, *w3 = w2 + stride;
    float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
    for (uint32_t b = 0u; b < nb; ++b) {
        float xsum[8];
        const float *ap = a + (size_t)b * 256u;
        kont_q4k_xsums_256(ap, xsum);
        const size_t off = (size_t)b * 144u;
        s0 += kont_q4k_superblock_dot(ap, xsum, w0 + off);
        s1 += kont_q4k_superblock_dot(ap, xsum, w1 + off);
        s2 += kont_q4k_superblock_dot(ap, xsum, w2 + off);
        s3 += kont_q4k_superblock_dot(ap, xsum, w3 + off);
    }
    *o0 = s0; *o1 = s1; *o2 = s2; *o3 = s3;
}

/* =========================================================================
 * 6. Q6_K Fused Super-Block Microkernel (210B / 256 weights)
 * ========================================================================= */

static inline float kont_q6k_superblock_dot(const float *a256, const uint8_t *blk) {
    const uint8_t *ql = blk;
    const uint8_t *qh = blk + 128u;
    const int8_t  *sc = (const int8_t *)(blk + 192u);
    uint16_t d_bits = 0u;
    memcpy(&d_bits, blk + 208u, 2u);
    const float d = kont_cpu_f16_lut_read(d_bits);
    float total = 0.0f;
#if defined(KONT_CPU_SIMD_NEON)
    const uint8x16_t m0f = vdupq_n_u8(0x0Fu);
    const uint8x16_t m03 = vdupq_n_u8(0x03u);
    const int8x16_t  v32 = vdupq_n_s8(32);
    for (uint32_t half = 0u; half < 2u; ++half) {
        const uint8_t *qlh = ql + half * 64u, *qhh = qh + half * 32u;
        const int8_t  *sch = sc + half * 8u;
        const float   *ah  = a256 + half * 128u;
        for (uint32_t is = 0u; is < 2u; ++is) {
            uint8x16_t l0 = vld1q_u8(qlh + is * 16u);
            uint8x16_t l1 = vld1q_u8(qlh + 32u + is * 16u);
            uint8x16_t h0 = vld1q_u8(qhh + is * 16u);
            int8x16_t q1 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l0, m0f), vshlq_n_u8(vandq_u8(h0, m03), 4))), v32);
            int8x16_t q2 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l1, m0f), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0, 2), m03), 4))), v32);
            int8x16_t q3 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l0, 4), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0, 4), m03), 4))), v32);
            int8x16_t q4 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l1, 4), vshlq_n_u8(vshrq_n_u8(h0, 6), 4))), v32);
            const uint32_t off = is * 16u;
            total += (d * (float)sch[is + 0u]) * kont_neon_hsum_f32x4(kont_neon_dot_s8x16_f32(ah + off +  0u, q1));
            total += (d * (float)sch[is + 2u]) * kont_neon_hsum_f32x4(kont_neon_dot_s8x16_f32(ah + off + 32u, q2));
            total += (d * (float)sch[is + 4u]) * kont_neon_hsum_f32x4(kont_neon_dot_s8x16_f32(ah + off + 64u, q3));
            total += (d * (float)sch[is + 6u]) * kont_neon_hsum_f32x4(kont_neon_dot_s8x16_f32(ah + off + 96u, q4));
        }
    }
#elif defined(KONT_CPU_SIMD_AVX2)
    const __m128i m0f = _mm_set1_epi8(0x0F);
    const __m128i m03 = _mm_set1_epi8(0x03);
    const __m128i v32 = _mm_set1_epi8(32);
    for (uint32_t half = 0u; half < 2u; ++half) {
        const uint8_t *qlh = ql + half * 64u, *qhh = qh + half * 32u;
        const int8_t  *sch = sc + half * 8u;
        const float   *ah  = a256 + half * 128u;
        for (uint32_t is = 0u; is < 2u; ++is) {
            __m128i l0 = _mm_loadu_si128((const __m128i *)(qlh + is * 16u));
            __m128i l1 = _mm_loadu_si128((const __m128i *)(qlh + 32u + is * 16u));
            __m128i h0 = _mm_loadu_si128((const __m128i *)(qhh + is * 16u));
            __m128i h_0 = _mm_slli_epi16(_mm_and_si128(h0, m03), 4);
            __m128i h_2 = _mm_slli_epi16(_mm_and_si128(_mm_srli_epi16(h0, 2), m03), 4);
            __m128i h_4 = _mm_slli_epi16(_mm_and_si128(_mm_srli_epi16(h0, 4), m03), 4);
            __m128i h_6 = _mm_slli_epi16(_mm_and_si128(_mm_srli_epi16(h0, 6), m03), 4);
            __m128i q1 = _mm_sub_epi8(_mm_or_si128(_mm_and_si128(l0, m0f), h_0), v32);
            __m128i q2 = _mm_sub_epi8(_mm_or_si128(_mm_and_si128(l1, m0f), h_2), v32);
            __m128i q3 = _mm_sub_epi8(_mm_or_si128(_mm_and_si128(_mm_srli_epi16(l0, 4), m0f), h_4), v32);
            __m128i q4 = _mm_sub_epi8(_mm_or_si128(_mm_and_si128(_mm_srli_epi16(l1, 4), m0f), h_6), v32);
            const uint32_t off = is * 16u;
            total += (d * (float)sch[is + 0u]) * kont_avx2_hsum_f32x8(kont_avx2_dot_s8x16_f32(ah + off +  0u, q1));
            total += (d * (float)sch[is + 2u]) * kont_avx2_hsum_f32x8(kont_avx2_dot_s8x16_f32(ah + off + 32u, q2));
            total += (d * (float)sch[is + 4u]) * kont_avx2_hsum_f32x8(kont_avx2_dot_s8x16_f32(ah + off + 64u, q3));
            total += (d * (float)sch[is + 6u]) * kont_avx2_hsum_f32x8(kont_avx2_dot_s8x16_f32(ah + off + 96u, q4));
        }
    }
#else
    for (uint32_t half = 0u; half < 2u; ++half) {
        const uint8_t *qlh = ql + half * 64u, *qhh = qh + half * 32u;
        const int8_t  *sch = sc + half * 8u;
        const float   *ah  = a256 + half * 128u;
        for (uint32_t is = 0u; is < 2u; ++is) {
            float s1 = 0.0f, s2 = 0.0f, s3 = 0.0f, s4 = 0.0f;
            for (uint32_t j = 0u; j < 16u; ++j) {
                uint32_t l = is * 16u + j;
                int q1 = (int)((qlh[l]       & 0xFu) | (((qhh[l] >> 0u) & 3u) << 4u)) - 32;
                int q2 = (int)((qlh[l + 32u] & 0xFu) | (((qhh[l] >> 2u) & 3u) << 4u)) - 32;
                int q3 = (int)((qlh[l]       >> 4u)  | (((qhh[l] >> 4u) & 3u) << 4u)) - 32;
                int q4 = (int)((qlh[l + 32u] >> 4u)  | (((qhh[l] >> 6u) & 3u) << 4u)) - 32;
                s1 += ah[l +  0u] * (float)q1; s2 += ah[l + 32u] * (float)q2;
                s3 += ah[l + 64u] * (float)q3; s4 += ah[l + 96u] * (float)q4;
            }
            total += (d * (float)sch[is + 0u]) * s1 + (d * (float)sch[is + 2u]) * s2
                   + (d * (float)sch[is + 4u]) * s3 + (d * (float)sch[is + 6u]) * s4;
        }
    }
#endif
    return total;
}

static float kont_dot_q6k_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 8u;
    float acc = 0.0f;
    for (uint32_t b = 0u; b < nb; ++b) {
        acc += kont_q6k_superblock_dot(a + (size_t)b * 256u, w + (size_t)b * 210u);
    }
    return acc;
}

static void kont_dot_q6k_4rows(const float *a, const uint8_t *w0, uint32_t K,
                               float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 8u;
    const size_t stride = (size_t)nb * 210u;
    const uint8_t *w1 = w0 + stride, *w2 = w1 + stride, *w3 = w2 + stride;
    float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 256u;
        const size_t off = (size_t)b * 210u;
        s0 += kont_q6k_superblock_dot(ap, w0 + off);
        s1 += kont_q6k_superblock_dot(ap, w1 + off);
        s2 += kont_q6k_superblock_dot(ap, w2 + off);
        s3 += kont_q6k_superblock_dot(ap, w3 + off);
    }
    *o0 = s0; *o1 = s1; *o2 = s2; *o3 = s3;
}

/* =========================================================================
 * 6B. OCP MXFP4 Fused Microkernel (17B / 32 weights = E8M0 + split-half E2M1)
 *     NEON `vqtbl1q_s8` / AVX2 `_mm_shuffle_epi8` hardware 16-entry LUT!
 * ========================================================================= */

static const int8_t k_kont_mxfp4_2x_s8[16] = {
    0, 1, 2, 3, 4, 6, 8, 12, 0, -1, -2, -3, -4, -6, -8, -12
};

#if defined(KONT_CPU_SIMD_NEON)

#define KONT_NEON_MXFP4_BLOCK_ACC(vacc, blk_ptr, lut, mask0f, a0, a1, a2, a3, a4, a5, a6, a7) \
    do {                                                                                       \
        float ds_ = kont_e8m0_to_f32((blk_ptr)[0]) * 0.5f;                                     \
        uint8x16_t qb_ = vld1q_u8((blk_ptr) + 1u);                                             \
        int8x16_t q0_ = vqtbl1q_s8((lut), vandq_u8(qb_, (mask0f)));                            \
        int8x16_t q1_ = vqtbl1q_s8((lut), vshrq_n_u8(qb_, 4));                                 \
        int16x8_t q0l_ = vmovl_s8(vget_low_s8(q0_));                                           \
        int16x8_t q0h_ = vmovl_high_s8(q0_);                                                   \
        int16x8_t q1l_ = vmovl_s8(vget_low_s8(q1_));                                           \
        int16x8_t q1h_ = vmovl_high_s8(q1_);                                                   \
        float32x4_t s0_ = vmulq_f32((a0), vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0l_))));       \
        s0_ = vfmaq_f32(s0_, (a1), vcvtq_f32_s32(vmovl_high_s16(q0l_)));                       \
        float32x4_t s1_ = vmulq_f32((a2), vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0h_))));       \
        s1_ = vfmaq_f32(s1_, (a3), vcvtq_f32_s32(vmovl_high_s16(q0h_)));                       \
        float32x4_t s2_ = vmulq_f32((a4), vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1l_))));       \
        s2_ = vfmaq_f32(s2_, (a5), vcvtq_f32_s32(vmovl_high_s16(q1l_)));                       \
        float32x4_t s3_ = vmulq_f32((a6), vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1h_))));       \
        s3_ = vfmaq_f32(s3_, (a7), vcvtq_f32_s32(vmovl_high_s16(q1h_)));                       \
        float32x4_t bs_ = vaddq_f32(vaddq_f32(s0_, s1_), vaddq_f32(s2_, s3_));                 \
        (vacc) = vfmaq_f32((vacc), bs_, vdupq_n_f32(ds_));                                     \
    } while (0)

static float kont_dot_mxfp4_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 5u;
    const int8x16_t lut = vld1q_s8(k_kont_mxfp4_2x_s8);
    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    float32x4_t vacc = vdupq_n_f32(0.0f);
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        float32x4_t a0 = vld1q_f32(ap + 0u),  a1 = vld1q_f32(ap + 4u);
        float32x4_t a2 = vld1q_f32(ap + 8u),  a3 = vld1q_f32(ap + 12u);
        float32x4_t a4 = vld1q_f32(ap + 16u), a5 = vld1q_f32(ap + 20u);
        float32x4_t a6 = vld1q_f32(ap + 24u), a7 = vld1q_f32(ap + 28u);
        KONT_NEON_MXFP4_BLOCK_ACC(vacc, w + (size_t)b * 17u, lut, mask0f, a0, a1, a2, a3, a4, a5, a6, a7);
    }
    return kont_neon_hsum_f32x4(vacc);
}

static void kont_dot_mxfp4_4rows(const float *a, const uint8_t *w0, uint32_t K,
                                 float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 17u;
    const uint8_t *w1 = w0 + stride, *w2 = w1 + stride, *w3 = w2 + stride;
    const int8x16_t lut = vld1q_s8(k_kont_mxfp4_2x_s8);
    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    float32x4_t c0 = vdupq_n_f32(0.0f), c1 = vdupq_n_f32(0.0f), c2 = vdupq_n_f32(0.0f), c3 = vdupq_n_f32(0.0f);
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        float32x4_t a0 = vld1q_f32(ap + 0u),  a1 = vld1q_f32(ap + 4u);
        float32x4_t a2 = vld1q_f32(ap + 8u),  a3 = vld1q_f32(ap + 12u);
        float32x4_t a4 = vld1q_f32(ap + 16u), a5 = vld1q_f32(ap + 20u);
        float32x4_t a6 = vld1q_f32(ap + 24u), a7 = vld1q_f32(ap + 28u);
        const size_t off = (size_t)b * 17u;
        KONT_NEON_MXFP4_BLOCK_ACC(c0, w0 + off, lut, mask0f, a0, a1, a2, a3, a4, a5, a6, a7);
        KONT_NEON_MXFP4_BLOCK_ACC(c1, w1 + off, lut, mask0f, a0, a1, a2, a3, a4, a5, a6, a7);
        KONT_NEON_MXFP4_BLOCK_ACC(c2, w2 + off, lut, mask0f, a0, a1, a2, a3, a4, a5, a6, a7);
        KONT_NEON_MXFP4_BLOCK_ACC(c3, w3 + off, lut, mask0f, a0, a1, a2, a3, a4, a5, a6, a7);
    }
    *o0 = kont_neon_hsum_f32x4(c0); *o1 = kont_neon_hsum_f32x4(c1);
    *o2 = kont_neon_hsum_f32x4(c2); *o3 = kont_neon_hsum_f32x4(c3);
}

#elif defined(KONT_CPU_SIMD_AVX2)

#define KONT_AVX2_MXFP4_BLOCK_ACC(vacc, blk_ptr, lut, mask0f, a0, a1, a2, a3)               \
    do {                                                                                     \
        float ds_ = kont_e8m0_to_f32((blk_ptr)[0]) * 0.5f;                                   \
        __m128i qb_ = _mm_loadu_si128((const __m128i *)((blk_ptr) + 1u));                    \
        __m128i q0_ = _mm_shuffle_epi8((lut), _mm_and_si128(qb_, (mask0f)));                 \
        __m128i q1_ = _mm_shuffle_epi8((lut), _mm_and_si128(_mm_srli_epi16(qb_, 4), (mask0f))); \
        __m256 w0_ = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q0_));                          \
        __m256 w1_ = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q0_, 8)));       \
        __m256 w2_ = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q1_));                          \
        __m256 w3_ = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q1_, 8)));       \
        __m256 s01_ = _mm256_add_ps(_mm256_mul_ps((a0), w0_), _mm256_mul_ps((a1), w1_));     \
        __m256 s23_ = _mm256_add_ps(_mm256_mul_ps((a2), w2_), _mm256_mul_ps((a3), w3_));     \
        (vacc) = _mm256_fmadd_ps(_mm256_add_ps(s01_, s23_), _mm256_set1_ps(ds_), (vacc));    \
    } while (0)

static float kont_dot_mxfp4_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 5u;
    const __m128i lut = _mm_loadu_si128((const __m128i *)k_kont_mxfp4_2x_s8);
    const __m128i mask0f = _mm_set1_epi8(0x0F);
    __m256 vacc = _mm256_setzero_ps();
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        __m256 a0 = _mm256_loadu_ps(ap + 0u),  a1 = _mm256_loadu_ps(ap + 8u);
        __m256 a2 = _mm256_loadu_ps(ap + 16u), a3 = _mm256_loadu_ps(ap + 24u);
        KONT_AVX2_MXFP4_BLOCK_ACC(vacc, w + (size_t)b * 17u, lut, mask0f, a0, a1, a2, a3);
    }
    return kont_avx2_hsum_f32x8(vacc);
}

static void kont_dot_mxfp4_4rows(const float *a, const uint8_t *w0, uint32_t K,
                                 float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 17u;
    const uint8_t *w1 = w0 + stride, *w2 = w1 + stride, *w3 = w2 + stride;
    const __m128i lut = _mm_loadu_si128((const __m128i *)k_kont_mxfp4_2x_s8);
    const __m128i mask0f = _mm_set1_epi8(0x0F);
    __m256 c0 = _mm256_setzero_ps(), c1 = _mm256_setzero_ps(), c2 = _mm256_setzero_ps(), c3 = _mm256_setzero_ps();
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        __m256 a0 = _mm256_loadu_ps(ap + 0u),  a1 = _mm256_loadu_ps(ap + 8u);
        __m256 a2 = _mm256_loadu_ps(ap + 16u), a3 = _mm256_loadu_ps(ap + 24u);
        const size_t off = (size_t)b * 17u;
        KONT_AVX2_MXFP4_BLOCK_ACC(c0, w0 + off, lut, mask0f, a0, a1, a2, a3);
        KONT_AVX2_MXFP4_BLOCK_ACC(c1, w1 + off, lut, mask0f, a0, a1, a2, a3);
        KONT_AVX2_MXFP4_BLOCK_ACC(c2, w2 + off, lut, mask0f, a0, a1, a2, a3);
        KONT_AVX2_MXFP4_BLOCK_ACC(c3, w3 + off, lut, mask0f, a0, a1, a2, a3);
    }
    *o0 = kont_avx2_hsum_f32x8(c0); *o1 = kont_avx2_hsum_f32x8(c1);
    *o2 = kont_avx2_hsum_f32x8(c2); *o3 = kont_avx2_hsum_f32x8(c3);
}

#else

static float kont_dot_mxfp4_block_scalar(const float *ap, const uint8_t *bp) {
    float ds = kont_e8m0_to_f32(bp[0]) * 0.5f;
    const uint8_t *qs = bp + 1u;
    float bs = 0.0f;
    for (uint32_t j = 0u; j < 16u; ++j) {
        uint8_t qb = qs[j];
        bs += ap[j]       * (float)k_kont_mxfp4_2x_s8[qb & 0xFu];
        bs += ap[j + 16u] * (float)k_kont_mxfp4_2x_s8[qb >> 4u];
    }
    return bs * ds;
}

static float kont_dot_mxfp4_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 5u;
    float acc = 0.0f;
    for (uint32_t b = 0u; b < nb; ++b) {
        acc += kont_dot_mxfp4_block_scalar(a + (size_t)b * 32u, w + (size_t)b * 17u);
    }
    return acc;
}

static void kont_dot_mxfp4_4rows(const float *a, const uint8_t *w0, uint32_t K,
                                 float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 17u;
    const uint8_t *w1 = w0 + stride, *w2 = w1 + stride, *w3 = w2 + stride;
    float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 32u;
        const size_t off = (size_t)b * 17u;
        s0 += kont_dot_mxfp4_block_scalar(ap, w0 + off);
        s1 += kont_dot_mxfp4_block_scalar(ap, w1 + off);
        s2 += kont_dot_mxfp4_block_scalar(ap, w2 + off);
        s3 += kont_dot_mxfp4_block_scalar(ap, w3 + off);
    }
    *o0 = s0; *o1 = s1; *o2 = s2; *o3 = s3;
}

#endif

/* =========================================================================
 * 7. Unified Pthread Row-Tiled Multi-Quant GEMM Dispatcher & 0-ULP Verifier
 *    Includes ADR-0034 4B x 4N L1 weight-reuse & 2D block-scaled FP8 kernels.
 * ========================================================================= */

#include "cpu_simd_frontier.h"
#include "cpu_simd_ptq1.h"

typedef struct {
    float         *y;
    const float   *x;
    const uint8_t *w;
    size_t         row_bytes;
    uint32_t       B;
    uint32_t       N;
    uint32_t       K;
    kont_dtype_t   dtype;
} kont_quant_gemm_task_t;

static void kont_quant_gemm_row_slice(void *raw, uint32_t r_lo, uint32_t r_hi) {
    const kont_quant_gemm_task_t *t = (const kont_quant_gemm_task_t *)raw;
    const uint32_t B = t->B, N = t->N, K = t->K;
    const size_t rb = t->row_bytes;
    const int use_4b4r = (t->dtype == KONT_DTYPE_MXFP4 ||
                          t->dtype == KONT_DTYPE_PTQ1_0 ||
                          t->dtype == KONT_DTYPE_FP8_E4M3 ||
                          t->dtype == KONT_DTYPE_BF16 ||
                          t->dtype == KONT_DTYPE_F16);
    uint32_t r = r_lo;

    for (; r + 4u <= r_hi; r += 4u) {
        const uint8_t *wr = t->w + (size_t)r * rb;
        uint32_t b = 0u;
        if (use_4b4r) {
            for (; b + 4u <= B; b += 4u) {
                const float *x0 = t->x + (size_t)(b + 0u) * K;
                const float *x1 = t->x + (size_t)(b + 1u) * K;
                const float *x2 = t->x + (size_t)(b + 2u) * K;
                const float *x3 = t->x + (size_t)(b + 3u) * K;
                float out4[4][4];
                switch (t->dtype) {
                    case KONT_DTYPE_MXFP4:
                        kont_dot_mxfp4_4b4r(x0, x1, x2, x3, wr, K, out4);
                        break;
                    case KONT_DTYPE_PTQ1_0:
                        kont_dot_ptq1_4b4r(x0, x1, x2, x3, wr, K, out4);
                        break;
                    case KONT_DTYPE_FP8_E4M3:
                        kont_dot_fp8_strided_4b4r(x0, x1, x2, x3,
                                                  wr, wr + rb, wr + 2u * rb, wr + 3u * rb, K, out4);
                        break;
                    case KONT_DTYPE_BF16:
                        kont_dot_bf16_4b4r(x0, x1, x2, x3, (const uint16_t *)wr, K, out4);
                        break;
                    case KONT_DTYPE_F16:
                        kont_dot_f16_4b4r(x0, x1, x2, x3, (const uint16_t *)wr, K, out4);
                        break;
                    default:
                        memset(out4, 0, sizeof(out4));
                        break;
                }
                for (uint32_t bi = 0u; bi < 4u; ++bi) {
                    float *yb = t->y + (size_t)(b + bi) * N + r;
                    yb[0] = out4[bi][0]; yb[1] = out4[bi][1];
                    yb[2] = out4[bi][2]; yb[3] = out4[bi][3];
                }
            }
        }
        for (; b < B; ++b) {
            const float *xb = t->x + (size_t)b * K;
            float o0 = 0.0f, o1 = 0.0f, o2 = 0.0f, o3 = 0.0f;
            switch (t->dtype) {
                case KONT_DTYPE_F32:      kont_dot_f32_4rows(xb, (const float *)wr, K, &o0, &o1, &o2, &o3); break;
                case KONT_DTYPE_F16:      kont_dot_f16_4rows(xb, (const uint16_t *)wr, K, &o0, &o1, &o2, &o3); break;
                case KONT_DTYPE_BF16:     kont_dot_bf16_4rows(xb, (const uint16_t *)wr, K, &o0, &o1, &o2, &o3); break;
                case KONT_DTYPE_FP8_E4M3: kont_dot_fp8_4rows(xb, wr, K, &o0, &o1, &o2, &o3); break;
                case KONT_DTYPE_Q8_0:     kont_dot_q8_4rows(xb, wr, K, &o0, &o1, &o2, &o3); break;
                case KONT_DTYPE_Q4_K_M:   kont_dot_q4k_4rows(xb, wr, K, &o0, &o1, &o2, &o3); break;
                case KONT_DTYPE_Q6_K:     kont_dot_q6k_4rows(xb, wr, K, &o0, &o1, &o2, &o3); break;
                case KONT_DTYPE_MXFP4:    kont_dot_mxfp4_4rows(xb, wr, K, &o0, &o1, &o2, &o3); break;
                case KONT_DTYPE_PTQ1_0:   kont_dot_ptq1_4rows(xb, wr, K, &o0, &o1, &o2, &o3); break;
                default: break;
            }
            float *yb = t->y + (size_t)b * N + r;
            yb[0] = o0; yb[1] = o1; yb[2] = o2; yb[3] = o3;
        }
    }
    for (; r < r_hi; ++r) {
        const uint8_t *wr = t->w + (size_t)r * rb;
        for (uint32_t b = 0u; b < B; ++b) {
            const float *xb = t->x + (size_t)b * K;
            float v = 0.0f;
            switch (t->dtype) {
                case KONT_DTYPE_F32:      v = kont_dot_f32_1row(xb, (const float *)wr, K); break;
                case KONT_DTYPE_F16:      v = kont_dot_f16_1row(xb, (const uint16_t *)wr, K); break;
                case KONT_DTYPE_BF16:     v = kont_dot_bf16_1row(xb, (const uint16_t *)wr, K); break;
                case KONT_DTYPE_FP8_E4M3: v = kont_dot_fp8_1row(xb, wr, K); break;
                case KONT_DTYPE_Q8_0:     v = kont_dot_q8_1row(xb, wr, K); break;
                case KONT_DTYPE_Q4_K_M:   v = kont_dot_q4k_1row(xb, wr, K); break;
                case KONT_DTYPE_Q6_K:     v = kont_dot_q6k_1row(xb, wr, K); break;
                case KONT_DTYPE_MXFP4:    v = kont_dot_mxfp4_1row(xb, wr, K); break;
                case KONT_DTYPE_PTQ1_0:   v = kont_dot_ptq1_1row(xb, wr, K); break;
                default: break;
            }
            t->y[(size_t)b * N + r] = v;
        }
    }
}

static int kont_gemm_nt_quant_simd_ex(kont_dtype_t dtype, float *y, const float *x, const void *w,
                                      uint32_t B, uint32_t N, uint32_t K,
                                      uint32_t max_threads, int force_parallel) {
    if (!y || !x || !w || B == 0u || N == 0u || K == 0u) return 0;
    size_t row_bytes = 0u;
    uint64_t cost_mult = 1ULL;
    switch (dtype) {
        case KONT_DTYPE_F32:      row_bytes = (size_t)K * sizeof(float); cost_mult = 1ULL; break;
        case KONT_DTYPE_F16:      kont_cpu_f16_lut_ensure(); row_bytes = (size_t)K * sizeof(uint16_t); cost_mult = 2ULL; break;
        case KONT_DTYPE_BF16:     row_bytes = (size_t)K * sizeof(uint16_t); cost_mult = 2ULL; break;
        case KONT_DTYPE_FP8_E4M3: kont_cpu_fp8_lut_ensure(); row_bytes = (size_t)K; cost_mult = 4ULL; break;
        case KONT_DTYPE_Q8_0:     if ((K & 31u) != 0u) return 0; kont_cpu_f16_lut_ensure(); row_bytes = (size_t)(K >> 5u) * 34u; cost_mult = 4ULL; break;
        case KONT_DTYPE_Q4_K_M:   if ((K & 255u) != 0u) return 0; kont_cpu_f16_lut_ensure(); row_bytes = (size_t)(K >> 8u) * 144u; cost_mult = 4ULL; break;
        case KONT_DTYPE_Q6_K:     if ((K & 255u) != 0u) return 0; kont_cpu_f16_lut_ensure(); row_bytes = (size_t)(K >> 8u) * 210u; cost_mult = 4ULL; break;
        case KONT_DTYPE_MXFP4:    if ((K & 31u) != 0u) return 0; row_bytes = (size_t)(K >> 5u) * 17u; cost_mult = 4ULL; break;
        case KONT_DTYPE_PTQ1_0:   if ((K & 127u) != 0u) return 0; kont_cpu_f16_lut_ensure(); row_bytes = (size_t)(K >> 7u) * 28u; cost_mult = 4ULL; break;
        default: return 0;
    }
    kont_quant_gemm_task_t task = { y, x, (const uint8_t *)w, row_bytes, B, N, K, dtype };
    uint64_t work_ops = (uint64_t)B * (uint64_t)N * (uint64_t)K * cost_mult;
    kont_cpu_pool_parallel_for_ex(kont_quant_gemm_row_slice, &task, N, work_ops, max_threads, force_parallel);
    return 1;
}

/* Comprehensive per-dtype 0-ULP verifier:
 * (1) Reference dequant oracle accuracy, (2) 1-row == 4-row tile (N = dim+3),
 * (3) B=1 == B=batch_size slot 0 & slot last, (4) threads=1 == threads=pool. */
static int32_t kont_verify_cpu_simd_quant_parity(kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    const kont_dtype_traits_t *tr = kont_dtype_traits(w_dtype);
    if (!tr || !tr->dequant_row_f32 || tr->block_elems == 0u || tr->block_bytes == 0u) return 0;
    uint32_t blk = tr->block_elems;
    uint32_t K = ((dim > 0u ? dim : blk) + blk - 1u) / blk * blk;
    uint32_t N = ((dim >= 16u) ? ((dim > 64u) ? 64u : dim) : 16u) + 3u; /* Non-multiple of 4 */
    uint32_t B = (batch_size >= 2u) ? ((batch_size > 16u) ? 16u : batch_size) : 2u;
    size_t row_bytes = ((size_t)K / (size_t)blk) * (size_t)tr->block_bytes;
    size_t w_bytes = (size_t)N * row_bytes;

    float   *x1    = kont_alloc_aligned_f32(K);
    float   *xb    = kont_alloc_aligned_f32((size_t)B * K);
    float   *w_f32 = kont_alloc_aligned_f32((size_t)N * K);
    float   *d_row = kont_alloc_aligned_f32(K);
    uint8_t *w_q   = kont_alloc_aligned_u8(w_bytes);
    float   *y_1r  = kont_alloc_aligned_f32(N);
    float   *y_b1  = kont_alloc_aligned_f32(N);
    float   *y_t1  = kont_alloc_aligned_f32((size_t)B * N);
    float   *y_tN  = kont_alloc_aligned_f32((size_t)B * N);
    if (!x1 || !xb || !w_f32 || !d_row || !w_q || !y_1r || !y_b1 || !y_t1 || !y_tN) {
        free(x1); free(xb); free(w_f32); free(d_row); free(w_q);
        free(y_1r); free(y_b1); free(y_t1); free(y_tN);
        return 0;
    }

    uint64_t rng = 0x9e3779b97f4a7c15ULL ^ ((uint64_t)w_dtype * 0x100000001b3ULL);
    for (uint32_t k = 0u; k < K; ++k) {
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        x1[k] = ((float)((int32_t)(rng >> 33) - 1073741824) / 1073741824.0f) * 1.25f;
    }
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t k = 0u; k < K; ++k) {
            xb[(size_t)b * K + k] = (b == 0u || b == B - 1u) ? x1[k] : (x1[k] * (float)(b + 2u) * 0.21f);
        }
    }
    for (size_t i = 0u; i < (size_t)N * K; ++i) {
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        w_f32[i] = ((float)((int32_t)(rng >> 33) - 1073741824) / 1073741824.0f) * 0.5f;
    }

    int32_t ok = kont_quantize_f32_to_dtype(w_f32, N, K, w_dtype, w_q);
    if (ok) {
        kont_cpu_f16_lut_ensure();
        kont_cpu_fp8_lut_ensure();
        float max_err = 0.0f;
        for (uint32_t r = 0u; r < N; ++r) {
            const uint8_t *wr = w_q + (size_t)r * row_bytes;
            tr->dequant_row_f32(wr, d_row, K);
            double ref = 0.0;
            for (uint32_t k = 0u; k < K; ++k) ref += (double)x1[k] * (double)d_row[k];
            float got = 0.0f;
            switch (w_dtype) {
                case KONT_DTYPE_F32:      got = kont_dot_f32_1row(x1, (const float *)wr, K); break;
                case KONT_DTYPE_F16:      got = kont_dot_f16_1row(x1, (const uint16_t *)wr, K); break;
                case KONT_DTYPE_BF16:     got = kont_dot_bf16_1row(x1, (const uint16_t *)wr, K); break;
                case KONT_DTYPE_FP8_E4M3: got = kont_dot_fp8_1row(x1, wr, K); break;
                case KONT_DTYPE_Q8_0:     got = kont_dot_q8_1row(x1, wr, K); break;
                case KONT_DTYPE_Q4_K_M:   got = kont_dot_q4k_1row(x1, wr, K); break;
                case KONT_DTYPE_Q6_K:     got = kont_dot_q6k_1row(x1, wr, K); break;
                case KONT_DTYPE_MXFP4:    got = kont_dot_mxfp4_1row(x1, wr, K); break;
                case KONT_DTYPE_PTQ1_0:   got = kont_dot_ptq1_1row(x1, wr, K); break;
                default: ok = 0; break;
            }
            y_1r[r] = got;
            float err = fabsf((float)ref - got);
            if (isnan(got) || err > max_err) max_err = isnan(got) ? 1e9f : err;
        }
        const float tol = 1e-4f * sqrtf((float)K);
        if (max_err > tol) ok = 0;

        /* 2. 4-row unroll vs 1-row 0-ULP bit identity */
        if (ok && (!kont_gemm_nt_quant_simd_ex(w_dtype, y_b1, x1, w_q, 1u, N, K, 1u, 0) ||
                   memcmp(y_b1, y_1r, (size_t)N * sizeof(float)) != 0)) ok = 0;
        /* 3. Batch-size & slot invariance (B=1 == B slot 0 & slot B-1) */
        if (ok && (!kont_gemm_nt_quant_simd_ex(w_dtype, y_t1, xb, w_q, B, N, K, 1u, 0) ||
                   memcmp(y_b1, y_t1, (size_t)N * sizeof(float)) != 0 ||
                   memcmp(y_b1, y_t1 + (size_t)(B - 1u) * N, (size_t)N * sizeof(float)) != 0)) ok = 0;
        /* 4. Multi-thread pool invariance (threads=1 == threads=pool, forced parallel) */
        if (ok && (!kont_gemm_nt_quant_simd_ex(w_dtype, y_tN, xb, w_q, B, N, K, kont_cpu_pool_threads(), 1) ||
                   memcmp(y_t1, y_tN, (size_t)B * N * sizeof(float)) != 0)) ok = 0;
    }

    free(x1); free(xb); free(w_f32); free(d_row); free(w_q);
    free(y_1r); free(y_b1); free(y_t1); free(y_tN);
    return ok ? 1 : 0;
}

#endif /* KONT_CPU_SIMD_QUANT_H */
