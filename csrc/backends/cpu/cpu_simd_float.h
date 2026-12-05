/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable Multi-Arch CPU SIMD Float & Sub-Byte Dot Microkernels
 * (F32, F16, BF16, FP8_E4M3) with 4-Row L1 Activation Reuse & 0-ULP Parity.
 */

#ifndef KONT_CPU_SIMD_FLOAT_H
#define KONT_CPU_SIMD_FLOAT_H

#include "cpu_simd_q4.h"

/* =========================================================================
 * 1. 256-Entry L1-Resident FP8 E4M3 -> FP32 Lookup Table
 * ========================================================================= */

static float          g_kont_fp8_e4m3_lut[256];
static pthread_once_t g_kont_fp8_e4m3_lut_once = PTHREAD_ONCE_INIT;

static void kont_cpu_fp8_lut_init_once(void) {
    for (uint32_t i = 0u; i < 256u; ++i) {
        g_kont_fp8_e4m3_lut[i] = kont_fp8_e4m3_to_f32((uint8_t)i);
    }
}

static inline void kont_cpu_fp8_lut_ensure(void) {
    pthread_once(&g_kont_fp8_e4m3_lut_once, kont_cpu_fp8_lut_init_once);
}

static inline float kont_cpu_fp8_lut_read(uint8_t b) {
    return g_kont_fp8_e4m3_lut[b];
}

/* =========================================================================
 * 2. Shared SIMD Helpers (NEON / AVX2 / Scalar)
 * ========================================================================= */

#if defined(KONT_CPU_SIMD_NEON)

static inline float32x4_t kont_neon_load_f16x4(const uint16_t *p) {
#if defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    return vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(p)));
#else
    float tmp[4] = {
        kont_cpu_f16_lut_read(p[0]), kont_cpu_f16_lut_read(p[1]),
        kont_cpu_f16_lut_read(p[2]), kont_cpu_f16_lut_read(p[3])
    };
    return vld1q_f32(tmp);
#endif
}

static inline float32x4_t kont_neon_load_bf16x4(const uint16_t *p) {
    return vreinterpretq_f32_u32(vshlq_n_u32(vmovl_u16(vld1_u16(p)), 16));
}

/* Branchless in-register OCP FP8 E4M3FN -> IEEE-754 FP32 unpack (ADR-0034):
 * zero LUT memory gather, zero stack spill, bit-exact across all 256 codes. */
static inline float32x4_t kont_neon_load_fp8x4(const uint8_t *p) {
    uint32_t raw4 = 0u;
    memcpy(&raw4, p, sizeof(uint32_t));
    uint8x8_t  b8       = vreinterpret_u8_u32(vdup_n_u32(raw4));
    uint32x4_t u        = vmovl_u16(vget_low_u16(vmovl_u8(b8)));
    uint32x4_t sign_bit = vshlq_n_u32(vandq_u32(u, vdupq_n_u32(0x80u)), 24);
    uint32x4_t abs_b    = vandq_u32(u, vdupq_n_u32(0x7Fu));
    uint32x4_t norm_u   = vorrq_u32(sign_bit, vaddq_u32(vshlq_n_u32(abs_b, 20), vdupq_n_u32(120u << 23)));
    uint32x4_t sub_mask = vcltq_u32(abs_b, vdupq_n_u32(8u));
    float32x4_t sub_f   = vmulq_f32(vcvtq_f32_u32(abs_b), vdupq_n_f32(1.0f / 512.0f));
    uint32x4_t sub_u    = vorrq_u32(sign_bit, vreinterpretq_u32_f32(sub_f));
    uint32x4_t nan_mask = vceqq_u32(abs_b, vdupq_n_u32(0x7Fu));
    uint32x4_t res_u    = vbslq_u32(sub_mask, sub_u, norm_u);
    res_u               = vbslq_u32(nan_mask, vdupq_n_u32(0x7FC00000u), res_u);
    return vreinterpretq_f32_u32(res_u);
}

static inline float32x4_t kont_neon_dot_s8x16_f32(const float *ap, int8x16_t q) {
    int16x8_t qlo = vmovl_s8(vget_low_s8(q));
    int16x8_t qhi = vmovl_s8(vget_high_s8(q));
    float32x4_t s0 = vmulq_f32(vld1q_f32(ap + 0u),  vcvtq_f32_s32(vmovl_s16(vget_low_s16(qlo))));
    float32x4_t s1 = vmulq_f32(vld1q_f32(ap + 4u),  vcvtq_f32_s32(vmovl_high_s16(qlo)));
    float32x4_t s2 = vmulq_f32(vld1q_f32(ap + 8u),  vcvtq_f32_s32(vmovl_s16(vget_low_s16(qhi))));
    float32x4_t s3 = vmulq_f32(vld1q_f32(ap + 12u), vcvtq_f32_s32(vmovl_high_s16(qhi)));
    return vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3));
}

static inline float32x4_t kont_neon_dot_u8x16_f32(const float *ap, uint8x16_t q) {
    uint16x8_t qlo = vmovl_u8(vget_low_u8(q));
    uint16x8_t qhi = vmovl_u8(vget_high_u8(q));
    float32x4_t s0 = vmulq_f32(vld1q_f32(ap + 0u),  vcvtq_f32_u32(vmovl_u16(vget_low_u16(qlo))));
    float32x4_t s1 = vmulq_f32(vld1q_f32(ap + 4u),  vcvtq_f32_u32(vmovl_high_u16(qlo)));
    float32x4_t s2 = vmulq_f32(vld1q_f32(ap + 8u),  vcvtq_f32_u32(vmovl_u16(vget_low_u16(qhi))));
    float32x4_t s3 = vmulq_f32(vld1q_f32(ap + 12u), vcvtq_f32_u32(vmovl_high_u16(qhi)));
    return vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3));
}

#elif defined(KONT_CPU_SIMD_AVX2)

static inline __m256 kont_avx2_load_f16x8(const uint16_t *p) {
#if defined(__F16C__)
    return _mm256_cvtph_ps(_mm_loadu_si128((const __m128i *)p));
#else
    float tmp[8] = {
        kont_cpu_f16_lut_read(p[0]), kont_cpu_f16_lut_read(p[1]),
        kont_cpu_f16_lut_read(p[2]), kont_cpu_f16_lut_read(p[3]),
        kont_cpu_f16_lut_read(p[4]), kont_cpu_f16_lut_read(p[5]),
        kont_cpu_f16_lut_read(p[6]), kont_cpu_f16_lut_read(p[7])
    };
    return _mm256_loadu_ps(tmp);
#endif
}

static inline __m256 kont_avx2_load_bf16x8(const uint16_t *p) {
    __m128i raw = _mm_loadu_si128((const __m128i *)p);
    return _mm256_castsi256_ps(_mm256_slli_epi32(_mm256_cvtepu16_epi32(raw), 16));
}

/* Branchless in-register OCP FP8 E4M3FN -> IEEE-754 FP32 unpack (ADR-0034):
 * zero LUT memory gather, zero stack spill, bit-exact across all 256 codes. */
static inline __m256 kont_avx2_load_fp8x8(const uint8_t *p) {
    __m128i b8       = _mm_loadl_epi64((const __m128i *)p);
    __m256i u        = _mm256_cvtepu8_epi32(b8);
    __m256i sign_bit = _mm256_slli_epi32(_mm256_and_si256(u, _mm256_set1_epi32(0x80)), 24);
    __m256i abs_b    = _mm256_and_si256(u, _mm256_set1_epi32(0x7F));
    __m256i norm_u   = _mm256_or_si256(sign_bit, _mm256_add_epi32(_mm256_slli_epi32(abs_b, 20), _mm256_set1_epi32(120 << 23)));
    __m256i sub_mask = _mm256_cmpgt_epi32(_mm256_set1_epi32(8), abs_b);
    __m256  sub_f    = _mm256_mul_ps(_mm256_cvtepi32_ps(abs_b), _mm256_set1_ps(1.0f / 512.0f));
    __m256i sub_u    = _mm256_or_si256(sign_bit, _mm256_castps_si256(sub_f));
    __m256i nan_mask = _mm256_cmpeq_epi32(abs_b, _mm256_set1_epi32(0x7F));
    __m256  res      = _mm256_blendv_ps(_mm256_castsi256_ps(norm_u), _mm256_castsi256_ps(sub_u), _mm256_castsi256_ps(sub_mask));
    res              = _mm256_blendv_ps(res, _mm256_castsi256_ps(_mm256_set1_epi32(0x7FC00000)), _mm256_castsi256_ps(nan_mask));
    return res;
}

static inline __m256 kont_avx2_dot_s8x16_f32(const float *ap, __m128i q) {
    __m256 w0 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q));
    __m256 w1 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q, 8)));
    return _mm256_fmadd_ps(_mm256_loadu_ps(ap + 8u), w1, _mm256_mul_ps(_mm256_loadu_ps(ap), w0));
}

static inline __m256 kont_avx2_dot_u8x16_f32(const float *ap, __m128i q) {
    __m256 w0 = _mm256_cvtepi32_ps(_mm256_cvtepu8_epi32(q));
    __m256 w1 = _mm256_cvtepi32_ps(_mm256_cvtepu8_epi32(_mm_srli_si128(q, 8)));
    return _mm256_fmadd_ps(_mm256_loadu_ps(ap + 8u), w1, _mm256_mul_ps(_mm256_loadu_ps(ap), w0));
}

#endif

/* =========================================================================
 * 3. F32, F16, BF16, FP8_E4M3 Vectorized Dot Microkernels (1-Row & 4-Row)
 *    Strict 0-ULP invariant: 4-row tile executes identical lane ops per row.
 * ========================================================================= */

static inline float kont_dot_f32_1row(const float *a, const float *w, uint32_t K) {
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t acc = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) acc = vfmaq_f32(acc, vld1q_f32(a + k), vld1q_f32(w + k));
    float s = kont_neon_hsum_f32x4(acc);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 acc = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) acc = _mm256_fmadd_ps(_mm256_loadu_ps(a + k), _mm256_loadu_ps(w + k), acc);
    float s = kont_avx2_hsum_f32x8(acc);
#else
    float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (; k + 4u <= K; k += 4u) {
        acc[0] += a[k + 0u] * w[k + 0u]; acc[1] += a[k + 1u] * w[k + 1u];
        acc[2] += a[k + 2u] * w[k + 2u]; acc[3] += a[k + 3u] * w[k + 3u];
    }
    float s = (acc[0] + acc[1]) + (acc[2] + acc[3]);
#endif
    for (; k < K; ++k) s += a[k] * w[k];
    return s;
}

static inline void kont_dot_f32_4rows(const float *a, const float *w0, uint32_t K,
                                      float *o0, float *o1, float *o2, float *o3) {
    const float *w1 = w0 + K, *w2 = w1 + K, *w3 = w2 + K;
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t c0 = vdupq_n_f32(0.0f), c1 = vdupq_n_f32(0.0f), c2 = vdupq_n_f32(0.0f), c3 = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) {
        float32x4_t av = vld1q_f32(a + k);
        c0 = vfmaq_f32(c0, av, vld1q_f32(w0 + k)); c1 = vfmaq_f32(c1, av, vld1q_f32(w1 + k));
        c2 = vfmaq_f32(c2, av, vld1q_f32(w2 + k)); c3 = vfmaq_f32(c3, av, vld1q_f32(w3 + k));
    }
    float s0 = kont_neon_hsum_f32x4(c0), s1 = kont_neon_hsum_f32x4(c1);
    float s2 = kont_neon_hsum_f32x4(c2), s3 = kont_neon_hsum_f32x4(c3);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 c0 = _mm256_setzero_ps(), c1 = _mm256_setzero_ps(), c2 = _mm256_setzero_ps(), c3 = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) {
        __m256 av = _mm256_loadu_ps(a + k);
        c0 = _mm256_fmadd_ps(av, _mm256_loadu_ps(w0 + k), c0); c1 = _mm256_fmadd_ps(av, _mm256_loadu_ps(w1 + k), c1);
        c2 = _mm256_fmadd_ps(av, _mm256_loadu_ps(w2 + k), c2); c3 = _mm256_fmadd_ps(av, _mm256_loadu_ps(w3 + k), c3);
    }
    float s0 = kont_avx2_hsum_f32x8(c0), s1 = kont_avx2_hsum_f32x8(c1);
    float s2 = kont_avx2_hsum_f32x8(c2), s3 = kont_avx2_hsum_f32x8(c3);
#else
    float c0[4] = {0,0,0,0}, c1[4] = {0,0,0,0}, c2[4] = {0,0,0,0}, c3[4] = {0,0,0,0};
    for (; k + 4u <= K; k += 4u) {
        for (uint32_t j = 0u; j < 4u; ++j) {
            float av = a[k + j];
            c0[j] += av * w0[k + j]; c1[j] += av * w1[k + j];
            c2[j] += av * w2[k + j]; c3[j] += av * w3[k + j];
        }
    }
    float s0 = (c0[0] + c0[1]) + (c0[2] + c0[3]), s1 = (c1[0] + c1[1]) + (c1[2] + c1[3]);
    float s2 = (c2[0] + c2[1]) + (c2[2] + c2[3]), s3 = (c3[0] + c3[1]) + (c3[2] + c3[3]);
#endif
    for (; k < K; ++k) {
        float av = a[k];
        s0 += av * w0[k]; s1 += av * w1[k]; s2 += av * w2[k]; s3 += av * w3[k];
    }
    *o0 = s0; *o1 = s1; *o2 = s2; *o3 = s3;
}

static inline float kont_dot_f16_1row(const float *a, const uint16_t *w, uint32_t K) {
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t acc = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) acc = vfmaq_f32(acc, vld1q_f32(a + k), kont_neon_load_f16x4(w + k));
    float s = kont_neon_hsum_f32x4(acc);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 acc = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) acc = _mm256_fmadd_ps(_mm256_loadu_ps(a + k), kont_avx2_load_f16x8(w + k), acc);
    float s = kont_avx2_hsum_f32x8(acc);
#else
    float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (; k + 4u <= K; k += 4u) {
        acc[0] += a[k + 0u] * kont_cpu_f16_lut_read(w[k + 0u]);
        acc[1] += a[k + 1u] * kont_cpu_f16_lut_read(w[k + 1u]);
        acc[2] += a[k + 2u] * kont_cpu_f16_lut_read(w[k + 2u]);
        acc[3] += a[k + 3u] * kont_cpu_f16_lut_read(w[k + 3u]);
    }
    float s = (acc[0] + acc[1]) + (acc[2] + acc[3]);
#endif
    for (; k < K; ++k) s += a[k] * kont_cpu_f16_lut_read(w[k]);
    return s;
}

static inline void kont_dot_f16_4rows(const float *a, const uint16_t *w0, uint32_t K,
                                      float *o0, float *o1, float *o2, float *o3) {
    const uint16_t *w1 = w0 + K, *w2 = w1 + K, *w3 = w2 + K;
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t c0 = vdupq_n_f32(0.0f), c1 = vdupq_n_f32(0.0f), c2 = vdupq_n_f32(0.0f), c3 = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) {
        float32x4_t av = vld1q_f32(a + k);
        c0 = vfmaq_f32(c0, av, kont_neon_load_f16x4(w0 + k)); c1 = vfmaq_f32(c1, av, kont_neon_load_f16x4(w1 + k));
        c2 = vfmaq_f32(c2, av, kont_neon_load_f16x4(w2 + k)); c3 = vfmaq_f32(c3, av, kont_neon_load_f16x4(w3 + k));
    }
    float s0 = kont_neon_hsum_f32x4(c0), s1 = kont_neon_hsum_f32x4(c1);
    float s2 = kont_neon_hsum_f32x4(c2), s3 = kont_neon_hsum_f32x4(c3);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 c0 = _mm256_setzero_ps(), c1 = _mm256_setzero_ps(), c2 = _mm256_setzero_ps(), c3 = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) {
        __m256 av = _mm256_loadu_ps(a + k);
        c0 = _mm256_fmadd_ps(av, kont_avx2_load_f16x8(w0 + k), c0); c1 = _mm256_fmadd_ps(av, kont_avx2_load_f16x8(w1 + k), c1);
        c2 = _mm256_fmadd_ps(av, kont_avx2_load_f16x8(w2 + k), c2); c3 = _mm256_fmadd_ps(av, kont_avx2_load_f16x8(w3 + k), c3);
    }
    float s0 = kont_avx2_hsum_f32x8(c0), s1 = kont_avx2_hsum_f32x8(c1);
    float s2 = kont_avx2_hsum_f32x8(c2), s3 = kont_avx2_hsum_f32x8(c3);
#else
    float c0[4] = {0,0,0,0}, c1[4] = {0,0,0,0}, c2[4] = {0,0,0,0}, c3[4] = {0,0,0,0};
    for (; k + 4u <= K; k += 4u) {
        for (uint32_t j = 0u; j < 4u; ++j) {
            float av = a[k + j];
            c0[j] += av * kont_cpu_f16_lut_read(w0[k + j]); c1[j] += av * kont_cpu_f16_lut_read(w1[k + j]);
            c2[j] += av * kont_cpu_f16_lut_read(w2[k + j]); c3[j] += av * kont_cpu_f16_lut_read(w3[k + j]);
        }
    }
    float s0 = (c0[0] + c0[1]) + (c0[2] + c0[3]), s1 = (c1[0] + c1[1]) + (c1[2] + c1[3]);
    float s2 = (c2[0] + c2[1]) + (c2[2] + c2[3]), s3 = (c3[0] + c3[1]) + (c3[2] + c3[3]);
#endif
    for (; k < K; ++k) {
        float av = a[k];
        s0 += av * kont_cpu_f16_lut_read(w0[k]); s1 += av * kont_cpu_f16_lut_read(w1[k]);
        s2 += av * kont_cpu_f16_lut_read(w2[k]); s3 += av * kont_cpu_f16_lut_read(w3[k]);
    }
    *o0 = s0; *o1 = s1; *o2 = s2; *o3 = s3;
}

static inline float kont_dot_bf16_1row(const float *a, const uint16_t *w, uint32_t K) {
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t acc = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) acc = vfmaq_f32(acc, vld1q_f32(a + k), kont_neon_load_bf16x4(w + k));
    float s = kont_neon_hsum_f32x4(acc);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 acc = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) acc = _mm256_fmadd_ps(_mm256_loadu_ps(a + k), kont_avx2_load_bf16x8(w + k), acc);
    float s = kont_avx2_hsum_f32x8(acc);
#else
    float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (; k + 4u <= K; k += 4u) {
        acc[0] += a[k + 0u] * kont_bf16_to_f32(w[k + 0u]); acc[1] += a[k + 1u] * kont_bf16_to_f32(w[k + 1u]);
        acc[2] += a[k + 2u] * kont_bf16_to_f32(w[k + 2u]); acc[3] += a[k + 3u] * kont_bf16_to_f32(w[k + 3u]);
    }
    float s = (acc[0] + acc[1]) + (acc[2] + acc[3]);
#endif
    for (; k < K; ++k) s += a[k] * kont_bf16_to_f32(w[k]);
    return s;
}

static inline void kont_dot_bf16_4rows(const float *a, const uint16_t *w0, uint32_t K,
                                       float *o0, float *o1, float *o2, float *o3) {
    const uint16_t *w1 = w0 + K, *w2 = w1 + K, *w3 = w2 + K;
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t c0 = vdupq_n_f32(0.0f), c1 = vdupq_n_f32(0.0f), c2 = vdupq_n_f32(0.0f), c3 = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) {
        float32x4_t av = vld1q_f32(a + k);
        c0 = vfmaq_f32(c0, av, kont_neon_load_bf16x4(w0 + k)); c1 = vfmaq_f32(c1, av, kont_neon_load_bf16x4(w1 + k));
        c2 = vfmaq_f32(c2, av, kont_neon_load_bf16x4(w2 + k)); c3 = vfmaq_f32(c3, av, kont_neon_load_bf16x4(w3 + k));
    }
    float s0 = kont_neon_hsum_f32x4(c0), s1 = kont_neon_hsum_f32x4(c1);
    float s2 = kont_neon_hsum_f32x4(c2), s3 = kont_neon_hsum_f32x4(c3);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 c0 = _mm256_setzero_ps(), c1 = _mm256_setzero_ps(), c2 = _mm256_setzero_ps(), c3 = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) {
        __m256 av = _mm256_loadu_ps(a + k);
        c0 = _mm256_fmadd_ps(av, kont_avx2_load_bf16x8(w0 + k), c0); c1 = _mm256_fmadd_ps(av, kont_avx2_load_bf16x8(w1 + k), c1);
        c2 = _mm256_fmadd_ps(av, kont_avx2_load_bf16x8(w2 + k), c2); c3 = _mm256_fmadd_ps(av, kont_avx2_load_bf16x8(w3 + k), c3);
    }
    float s0 = kont_avx2_hsum_f32x8(c0), s1 = kont_avx2_hsum_f32x8(c1);
    float s2 = kont_avx2_hsum_f32x8(c2), s3 = kont_avx2_hsum_f32x8(c3);
#else
    float c0[4] = {0,0,0,0}, c1[4] = {0,0,0,0}, c2[4] = {0,0,0,0}, c3[4] = {0,0,0,0};
    for (; k + 4u <= K; k += 4u) {
        for (uint32_t j = 0u; j < 4u; ++j) {
            float av = a[k + j];
            c0[j] += av * kont_bf16_to_f32(w0[k + j]); c1[j] += av * kont_bf16_to_f32(w1[k + j]);
            c2[j] += av * kont_bf16_to_f32(w2[k + j]); c3[j] += av * kont_bf16_to_f32(w3[k + j]);
        }
    }
    float s0 = (c0[0] + c0[1]) + (c0[2] + c0[3]), s1 = (c1[0] + c1[1]) + (c1[2] + c1[3]);
    float s2 = (c2[0] + c2[1]) + (c2[2] + c2[3]), s3 = (c3[0] + c3[1]) + (c3[2] + c3[3]);
#endif
    for (; k < K; ++k) {
        float av = a[k];
        s0 += av * kont_bf16_to_f32(w0[k]); s1 += av * kont_bf16_to_f32(w1[k]);
        s2 += av * kont_bf16_to_f32(w2[k]); s3 += av * kont_bf16_to_f32(w3[k]);
    }
    *o0 = s0; *o1 = s1; *o2 = s2; *o3 = s3;
}

static inline float kont_dot_fp8_1row(const float *a, const uint8_t *w, uint32_t K) {
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t acc = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) acc = vfmaq_f32(acc, vld1q_f32(a + k), kont_neon_load_fp8x4(w + k));
    float s = kont_neon_hsum_f32x4(acc);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 acc = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) acc = _mm256_fmadd_ps(_mm256_loadu_ps(a + k), kont_avx2_load_fp8x8(w + k), acc);
    float s = kont_avx2_hsum_f32x8(acc);
#else
    float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (; k + 4u <= K; k += 4u) {
        acc[0] += a[k + 0u] * g_kont_fp8_e4m3_lut[w[k + 0u]]; acc[1] += a[k + 1u] * g_kont_fp8_e4m3_lut[w[k + 1u]];
        acc[2] += a[k + 2u] * g_kont_fp8_e4m3_lut[w[k + 2u]]; acc[3] += a[k + 3u] * g_kont_fp8_e4m3_lut[w[k + 3u]];
    }
    float s = (acc[0] + acc[1]) + (acc[2] + acc[3]);
#endif
    for (; k < K; ++k) s += a[k] * g_kont_fp8_e4m3_lut[w[k]];
    return s;
}

static inline void kont_dot_fp8_4rows(const float *a, const uint8_t *w0, uint32_t K,
                                      float *o0, float *o1, float *o2, float *o3) {
    const uint8_t *w1 = w0 + K, *w2 = w1 + K, *w3 = w2 + K;
    uint32_t k = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t c0 = vdupq_n_f32(0.0f), c1 = vdupq_n_f32(0.0f), c2 = vdupq_n_f32(0.0f), c3 = vdupq_n_f32(0.0f);
    for (; k + 4u <= K; k += 4u) {
        float32x4_t av = vld1q_f32(a + k);
        c0 = vfmaq_f32(c0, av, kont_neon_load_fp8x4(w0 + k)); c1 = vfmaq_f32(c1, av, kont_neon_load_fp8x4(w1 + k));
        c2 = vfmaq_f32(c2, av, kont_neon_load_fp8x4(w2 + k)); c3 = vfmaq_f32(c3, av, kont_neon_load_fp8x4(w3 + k));
    }
    float s0 = kont_neon_hsum_f32x4(c0), s1 = kont_neon_hsum_f32x4(c1);
    float s2 = kont_neon_hsum_f32x4(c2), s3 = kont_neon_hsum_f32x4(c3);
#elif defined(KONT_CPU_SIMD_AVX2)
    __m256 c0 = _mm256_setzero_ps(), c1 = _mm256_setzero_ps(), c2 = _mm256_setzero_ps(), c3 = _mm256_setzero_ps();
    for (; k + 8u <= K; k += 8u) {
        __m256 av = _mm256_loadu_ps(a + k);
        c0 = _mm256_fmadd_ps(av, kont_avx2_load_fp8x8(w0 + k), c0); c1 = _mm256_fmadd_ps(av, kont_avx2_load_fp8x8(w1 + k), c1);
        c2 = _mm256_fmadd_ps(av, kont_avx2_load_fp8x8(w2 + k), c2); c3 = _mm256_fmadd_ps(av, kont_avx2_load_fp8x8(w3 + k), c3);
    }
    float s0 = kont_avx2_hsum_f32x8(c0), s1 = kont_avx2_hsum_f32x8(c1);
    float s2 = kont_avx2_hsum_f32x8(c2), s3 = kont_avx2_hsum_f32x8(c3);
#else
    float c0[4] = {0,0,0,0}, c1[4] = {0,0,0,0}, c2[4] = {0,0,0,0}, c3[4] = {0,0,0,0};
    for (; k + 4u <= K; k += 4u) {
        for (uint32_t j = 0u; j < 4u; ++j) {
            float av = a[k + j];
            c0[j] += av * g_kont_fp8_e4m3_lut[w0[k + j]]; c1[j] += av * g_kont_fp8_e4m3_lut[w1[k + j]];
            c2[j] += av * g_kont_fp8_e4m3_lut[w2[k + j]]; c3[j] += av * g_kont_fp8_e4m3_lut[w3[k + j]];
        }
    }
    float s0 = (c0[0] + c0[1]) + (c0[2] + c0[3]), s1 = (c1[0] + c1[1]) + (c1[2] + c1[3]);
    float s2 = (c2[0] + c2[1]) + (c2[2] + c2[3]), s3 = (c3[0] + c3[1]) + (c3[2] + c3[3]);
#endif
    for (; k < K; ++k) {
        float av = a[k];
        s0 += av * g_kont_fp8_e4m3_lut[w0[k]]; s1 += av * g_kont_fp8_e4m3_lut[w1[k]];
        s2 += av * g_kont_fp8_e4m3_lut[w2[k]]; s3 += av * g_kont_fp8_e4m3_lut[w3[k]];
    }
    *o0 = s0; *o1 = s1; *o2 = s2; *o3 = s3;
}


#endif /* KONT_CPU_SIMD_FLOAT_H */
