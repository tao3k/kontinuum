/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Shared Bit-Exact Portable SIMD GQA KV Attention Helpers
 * (`Kontinuum.Compute.ParallelAttentionAndFusion`):
 *   - Shared by both `csrc/backends/cpu/cpu_kernels.c` (GQA models) and
 *     `csrc/core/hybrid_ssm_cpu.c` (Hybrid Gated DeltaNet SSM GQA layers).
 *   - Bit-exact ARM64 NEON (`vfmaq_f32`), x86-64 AVX2+FMA (`_mm256_fmadd_ps`),
 *     and C11 Scalar (`fmaf`) kernels for Split-SoA `Q8_0`, `F16`, and `F32`
 *     KV dot products and weighted value accumulation.
 *   - Identical 4-lane strided reduction tree across NEON and Scalar ensures
 *     literal `memcmp == 0` parity under `-DKONT_CPU_FORCE_SCALAR` and across
 *     1..N POSIX worker threads.
 */

#ifndef KONT_CPU_GQA_SIMD_H
#define KONT_CPU_GQA_SIMD_H

#include "kont_internal.h"

#include <math.h>
#include <stdint.h>
#include <string.h>

#if !defined(KONT_CPU_FORCE_SCALAR) && defined(__ARM_NEON)
#include <arm_neon.h>
#define KONT_GQA_SIMD_NEON 1
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
#include <immintrin.h>
#define KONT_GQA_SIMD_AVX2 1
#endif

static inline float kont_gqa_f16_to_f32_scalar(uint16_t h) {
#if defined(KONT_GQA_SIMD_NEON) && (defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC))
    __fp16 hv;
    memcpy(&hv, &h, sizeof(hv));
    return (float)hv;
#else
    return kont_f16_to_f32(h);
#endif
}

static inline float kont_gqa_dot_f32_head_simd(const float *q, const float *k, uint32_t head_dim) {
    uint32_t d = 0u;
#if defined(KONT_GQA_SIMD_NEON)
    float32x4_t a0 = vdupq_n_f32(0.0f), a1 = a0, a2 = a0, a3 = a0;
    for (; d + 16u <= head_dim; d += 16u) {
        a0 = vfmaq_f32(a0, vld1q_f32(q + d +  0u), vld1q_f32(k + d +  0u));
        a1 = vfmaq_f32(a1, vld1q_f32(q + d +  4u), vld1q_f32(k + d +  4u));
        a2 = vfmaq_f32(a2, vld1q_f32(q + d +  8u), vld1q_f32(k + d +  8u));
        a3 = vfmaq_f32(a3, vld1q_f32(q + d + 12u), vld1q_f32(k + d + 12u));
    }
    for (; d + 4u <= head_dim; d += 4u) {
        a0 = vfmaq_f32(a0, vld1q_f32(q + d), vld1q_f32(k + d));
    }
    float32x4_t acc = vaddq_f32(vaddq_f32(a0, a1), vaddq_f32(a2, a3));
    float lanes[4];
    vst1q_f32(lanes, acc);
    float total = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
    for (; d < head_dim; ++d) total = fmaf(q[d], k[d], total);
    return total;
#elif defined(KONT_GQA_SIMD_AVX2)
    __m256 acc = _mm256_setzero_ps();
    for (; d + 8u <= head_dim; d += 8u) {
        acc = _mm256_fmadd_ps(_mm256_loadu_ps(q + d), _mm256_loadu_ps(k + d), acc);
    }
    __m128 lo = _mm256_castps256_ps128(acc);
    __m128 hi = _mm256_extractf128_ps(acc, 1);
    __m128 s4 = _mm_add_ps(lo, hi);
    float lanes[4];
    _mm_storeu_ps(lanes, s4);
    float total = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
    for (; d < head_dim; ++d) total = fmaf(q[d], k[d], total);
    return total;
#else
    float a0[4] = { 0.0f, 0.0f, 0.0f, 0.0f }, a1[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float a2[4] = { 0.0f, 0.0f, 0.0f, 0.0f }, a3[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (; d + 16u <= head_dim; d += 16u) {
        for (uint32_t l = 0u; l < 4u; ++l) {
            a0[l] = fmaf(q[d +  0u + l], k[d +  0u + l], a0[l]);
            a1[l] = fmaf(q[d +  4u + l], k[d +  4u + l], a1[l]);
            a2[l] = fmaf(q[d +  8u + l], k[d +  8u + l], a2[l]);
            a3[l] = fmaf(q[d + 12u + l], k[d + 12u + l], a3[l]);
        }
    }
    for (; d + 4u <= head_dim; d += 4u) {
        for (uint32_t l = 0u; l < 4u; ++l) a0[l] = fmaf(q[d + l], k[d + l], a0[l]);
    }
    float lanes[4];
    for (uint32_t l = 0u; l < 4u; ++l) lanes[l] = (a0[l] + a1[l]) + (a2[l] + a3[l]);
    float total = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
    for (; d < head_dim; ++d) total = fmaf(q[d], k[d], total);
    return total;
#endif
}

static inline float kont_gqa_dot_f16_head_simd(const float *q, const uint16_t *k, uint32_t head_dim) {
    uint32_t d = 0u;
#if defined(KONT_GQA_SIMD_NEON)
    float32x4_t a0 = vdupq_n_f32(0.0f), a1 = a0, a2 = a0, a3 = a0;
    for (; d + 16u <= head_dim; d += 16u) {
#if defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
        float32x4_t kv0 = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d +  0u)));
        float32x4_t kv1 = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d +  4u)));
        float32x4_t kv2 = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d +  8u)));
        float32x4_t kv3 = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d + 12u)));
#else
        float kt0[4] = { kont_gqa_f16_to_f32_scalar(k[d+0u]), kont_gqa_f16_to_f32_scalar(k[d+1u]),
                         kont_gqa_f16_to_f32_scalar(k[d+2u]), kont_gqa_f16_to_f32_scalar(k[d+3u]) };
        float kt1[4] = { kont_gqa_f16_to_f32_scalar(k[d+4u]), kont_gqa_f16_to_f32_scalar(k[d+5u]),
                         kont_gqa_f16_to_f32_scalar(k[d+6u]), kont_gqa_f16_to_f32_scalar(k[d+7u]) };
        float kt2[4] = { kont_gqa_f16_to_f32_scalar(k[d+8u]), kont_gqa_f16_to_f32_scalar(k[d+9u]),
                         kont_gqa_f16_to_f32_scalar(k[d+10u]), kont_gqa_f16_to_f32_scalar(k[d+11u]) };
        float kt3[4] = { kont_gqa_f16_to_f32_scalar(k[d+12u]), kont_gqa_f16_to_f32_scalar(k[d+13u]),
                         kont_gqa_f16_to_f32_scalar(k[d+14u]), kont_gqa_f16_to_f32_scalar(k[d+15u]) };
        float32x4_t kv0 = vld1q_f32(kt0), kv1 = vld1q_f32(kt1), kv2 = vld1q_f32(kt2), kv3 = vld1q_f32(kt3);
#endif
        a0 = vfmaq_f32(a0, vld1q_f32(q + d +  0u), kv0);
        a1 = vfmaq_f32(a1, vld1q_f32(q + d +  4u), kv1);
        a2 = vfmaq_f32(a2, vld1q_f32(q + d +  8u), kv2);
        a3 = vfmaq_f32(a3, vld1q_f32(q + d + 12u), kv3);
    }
    for (; d + 4u <= head_dim; d += 4u) {
#if defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
        float32x4_t kv = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d)));
#else
        float kt[4] = {
            kont_gqa_f16_to_f32_scalar(k[d + 0u]), kont_gqa_f16_to_f32_scalar(k[d + 1u]),
            kont_gqa_f16_to_f32_scalar(k[d + 2u]), kont_gqa_f16_to_f32_scalar(k[d + 3u])
        };
        float32x4_t kv = vld1q_f32(kt);
#endif
        a0 = vfmaq_f32(a0, vld1q_f32(q + d), kv);
    }
    float32x4_t acc = vaddq_f32(vaddq_f32(a0, a1), vaddq_f32(a2, a3));
    float lanes[4];
    vst1q_f32(lanes, acc);
    float total = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
    for (; d < head_dim; ++d) total = fmaf(q[d], kont_gqa_f16_to_f32_scalar(k[d]), total);
    return total;
#elif defined(KONT_GQA_SIMD_AVX2)
    __m256 acc = _mm256_setzero_ps();
    for (; d + 8u <= head_dim; d += 8u) {
#if defined(__F16C__)
        __m256 kv = _mm256_cvtph_ps(_mm_loadu_si128((const __m128i *)(k + d)));
#else
        float kt[8] = {
            kont_gqa_f16_to_f32_scalar(k[d + 0u]), kont_gqa_f16_to_f32_scalar(k[d + 1u]),
            kont_gqa_f16_to_f32_scalar(k[d + 2u]), kont_gqa_f16_to_f32_scalar(k[d + 3u]),
            kont_gqa_f16_to_f32_scalar(k[d + 4u]), kont_gqa_f16_to_f32_scalar(k[d + 5u]),
            kont_gqa_f16_to_f32_scalar(k[d + 6u]), kont_gqa_f16_to_f32_scalar(k[d + 7u])
        };
        __m256 kv = _mm256_loadu_ps(kt);
#endif
        acc = _mm256_fmadd_ps(_mm256_loadu_ps(q + d), kv, acc);
    }
    __m128 lo = _mm256_castps256_ps128(acc);
    __m128 hi = _mm256_extractf128_ps(acc, 1);
    __m128 s4 = _mm_add_ps(lo, hi);
    float lanes[4];
    _mm_storeu_ps(lanes, s4);
    float total = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
    for (; d < head_dim; ++d) total = fmaf(q[d], kont_gqa_f16_to_f32_scalar(k[d]), total);
    return total;
#else
    float a0[4] = { 0.0f, 0.0f, 0.0f, 0.0f }, a1[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float a2[4] = { 0.0f, 0.0f, 0.0f, 0.0f }, a3[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (; d + 16u <= head_dim; d += 16u) {
        for (uint32_t l = 0u; l < 4u; ++l) {
            a0[l] = fmaf(q[d +  0u + l], kont_gqa_f16_to_f32_scalar(k[d +  0u + l]), a0[l]);
            a1[l] = fmaf(q[d +  4u + l], kont_gqa_f16_to_f32_scalar(k[d +  4u + l]), a1[l]);
            a2[l] = fmaf(q[d +  8u + l], kont_gqa_f16_to_f32_scalar(k[d +  8u + l]), a2[l]);
            a3[l] = fmaf(q[d + 12u + l], kont_gqa_f16_to_f32_scalar(k[d + 12u + l]), a3[l]);
        }
    }
    for (; d + 4u <= head_dim; d += 4u) {
        for (uint32_t l = 0u; l < 4u; ++l) {
            a0[l] = fmaf(q[d + l], kont_gqa_f16_to_f32_scalar(k[d + l]), a0[l]);
        }
    }
    float lanes[4];
    for (uint32_t l = 0u; l < 4u; ++l) lanes[l] = (a0[l] + a1[l]) + (a2[l] + a3[l]);
    float total = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
    for (; d < head_dim; ++d) total = fmaf(q[d], kont_gqa_f16_to_f32_scalar(k[d]), total);
    return total;
#endif
}

static inline float kont_gqa_dot_q8_0_head_simd(const float *qh, const int8_t *k_qs,
                                                const uint16_t *k_scales, uint32_t head_dim) {
    const uint32_t n_groups = head_dim >> 5u;
    float total = 0.0f;
    for (uint32_t g = 0u; g < n_groups; ++g) {
        const float *qg = qh + (size_t)g * 32u;
        const int8_t *kg = k_qs + (size_t)g * 32u;
        const float sc = kont_gqa_f16_to_f32_scalar(k_scales[g]);
#if defined(KONT_GQA_SIMD_NEON)
        int8x16_t b0 = vld1q_s8(kg +  0u);
        int8x16_t b1 = vld1q_s8(kg + 16u);
        int16x8_t l0 = vmovl_s8(vget_low_s8(b0));
        int16x8_t h0 = vmovl_s8(vget_high_s8(b0));
        int16x8_t l1 = vmovl_s8(vget_low_s8(b1));
        int16x8_t h1 = vmovl_s8(vget_high_s8(b1));
        float32x4_t a0 = vmulq_f32(vld1q_f32(qg +  0u), vcvtq_f32_s32(vmovl_s16(vget_low_s16(l0))));
        float32x4_t a1 = vmulq_f32(vld1q_f32(qg +  4u), vcvtq_f32_s32(vmovl_s16(vget_high_s16(l0))));
        float32x4_t a2 = vmulq_f32(vld1q_f32(qg +  8u), vcvtq_f32_s32(vmovl_s16(vget_low_s16(h0))));
        float32x4_t a3 = vmulq_f32(vld1q_f32(qg + 12u), vcvtq_f32_s32(vmovl_s16(vget_high_s16(h0))));
        a0 = vfmaq_f32(a0, vld1q_f32(qg + 16u), vcvtq_f32_s32(vmovl_s16(vget_low_s16(l1))));
        a1 = vfmaq_f32(a1, vld1q_f32(qg + 20u), vcvtq_f32_s32(vmovl_s16(vget_high_s16(l1))));
        a2 = vfmaq_f32(a2, vld1q_f32(qg + 24u), vcvtq_f32_s32(vmovl_s16(vget_low_s16(h1))));
        a3 = vfmaq_f32(a3, vld1q_f32(qg + 28u), vcvtq_f32_s32(vmovl_s16(vget_high_s16(h1))));
        float32x4_t acc = vaddq_f32(vaddq_f32(a0, a1), vaddq_f32(a2, a3));
        float lanes[4];
        vst1q_f32(lanes, acc);
        float gsum = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
        total = fmaf(gsum, sc, total);
#elif defined(KONT_GQA_SIMD_AVX2)
        __m256 acc = _mm256_setzero_ps();
        for (uint32_t off = 0u; off < 32u; off += 8u) {
            __m128i b8 = _mm_loadl_epi64((const __m128i *)(kg + off));
            __m256 kv  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(b8));
            acc = _mm256_fmadd_ps(_mm256_loadu_ps(qg + off), kv, acc);
        }
        __m128 lo = _mm256_castps256_ps128(acc);
        __m128 hi = _mm256_extractf128_ps(acc, 1);
        __m128 s4 = _mm_add_ps(lo, hi);
        float lanes[4];
        _mm_storeu_ps(lanes, s4);
        float gsum = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
        total = fmaf(gsum, sc, total);
#else
        float lanes[4];
        for (uint32_t l = 0u; l < 4u; ++l) {
            float a0 = fmaf(qg[16u + l], (float)kg[16u + l], qg[ 0u + l] * (float)kg[ 0u + l]);
            float a1 = fmaf(qg[20u + l], (float)kg[20u + l], qg[ 4u + l] * (float)kg[ 4u + l]);
            float a2 = fmaf(qg[24u + l], (float)kg[24u + l], qg[ 8u + l] * (float)kg[ 8u + l]);
            float a3 = fmaf(qg[28u + l], (float)kg[28u + l], qg[12u + l] * (float)kg[12u + l]);
            lanes[l] = (a0 + a1) + (a2 + a3);
        }
        float gsum = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
        total = fmaf(gsum, sc, total);
#endif
    }
    return total;
}

static inline void kont_gqa_axpy_f32_head_simd(float *out_h, const float *vt,
                                               float p, uint32_t head_dim) {
    uint32_t d = 0u;
#if defined(KONT_GQA_SIMD_NEON)
    float32x4_t pv = vdupq_n_f32(p);
    for (; d + 4u <= head_dim; d += 4u) {
        vst1q_f32(out_h + d, vfmaq_f32(vld1q_f32(out_h + d), pv, vld1q_f32(vt + d)));
    }
#elif defined(KONT_GQA_SIMD_AVX2)
    __m256 pv = _mm256_set1_ps(p);
    for (; d + 8u <= head_dim; d += 8u) {
        _mm256_storeu_ps(out_h + d, _mm256_fmadd_ps(pv, _mm256_loadu_ps(vt + d), _mm256_loadu_ps(out_h + d)));
    }
#endif
    for (; d < head_dim; ++d) out_h[d] = fmaf(p, vt[d], out_h[d]);
}

static inline void kont_gqa_axpy_f16_head_simd(float *out_h, const uint16_t *vt,
                                               float p, uint32_t head_dim) {
    uint32_t d = 0u;
#if defined(KONT_GQA_SIMD_NEON)
    float32x4_t pv = vdupq_n_f32(p);
    for (; d + 4u <= head_dim; d += 4u) {
#if defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
        float32x4_t vv = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(vt + d)));
#else
        float tmp[4] = {
            kont_gqa_f16_to_f32_scalar(vt[d + 0u]), kont_gqa_f16_to_f32_scalar(vt[d + 1u]),
            kont_gqa_f16_to_f32_scalar(vt[d + 2u]), kont_gqa_f16_to_f32_scalar(vt[d + 3u])
        };
        float32x4_t vv = vld1q_f32(tmp);
#endif
        vst1q_f32(out_h + d, vfmaq_f32(vld1q_f32(out_h + d), pv, vv));
    }
#elif defined(KONT_GQA_SIMD_AVX2)
    __m256 pv = _mm256_set1_ps(p);
    for (; d + 8u <= head_dim; d += 8u) {
#if defined(__F16C__)
        __m256 vv = _mm256_cvtph_ps(_mm_loadu_si128((const __m128i *)(vt + d)));
#else
        float tmp[8] = {
            kont_gqa_f16_to_f32_scalar(vt[d + 0u]), kont_gqa_f16_to_f32_scalar(vt[d + 1u]),
            kont_gqa_f16_to_f32_scalar(vt[d + 2u]), kont_gqa_f16_to_f32_scalar(vt[d + 3u]),
            kont_gqa_f16_to_f32_scalar(vt[d + 4u]), kont_gqa_f16_to_f32_scalar(vt[d + 5u]),
            kont_gqa_f16_to_f32_scalar(vt[d + 6u]), kont_gqa_f16_to_f32_scalar(vt[d + 7u])
        };
        __m256 vv = _mm256_loadu_ps(tmp);
#endif
        _mm256_storeu_ps(out_h + d, _mm256_fmadd_ps(pv, vv, _mm256_loadu_ps(out_h + d)));
    }
#endif
    for (; d < head_dim; ++d) out_h[d] = fmaf(p, kont_gqa_f16_to_f32_scalar(vt[d]), out_h[d]);
}

static inline void kont_gqa_axpy_q8_0_head_simd(float *out_h, const int8_t *v_qs,
                                                const uint16_t *v_scales,
                                                float p, uint32_t head_dim) {
    const uint32_t hd_groups = head_dim >> 5u;
    for (uint32_t g = 0u; g < hd_groups; ++g) {
        const float ps = p * kont_gqa_f16_to_f32_scalar(v_scales[g]);
        const int8_t *vg = v_qs + (size_t)g * 32u;
        float *og = out_h + (size_t)g * 32u;
#if defined(KONT_GQA_SIMD_NEON)
        float32x4_t vps = vdupq_n_f32(ps);
        for (uint32_t off = 0u; off < 32u; off += 16u) {
            int8x16_t b = vld1q_s8(vg + off);
            int16x8_t lo16 = vmovl_s8(vget_low_s8(b));
            int16x8_t hi16 = vmovl_s8(vget_high_s8(b));
            vst1q_f32(og + off +  0u, vfmaq_f32(vld1q_f32(og + off +  0u), vps, vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo16)))));
            vst1q_f32(og + off +  4u, vfmaq_f32(vld1q_f32(og + off +  4u), vps, vcvtq_f32_s32(vmovl_s16(vget_high_s16(lo16)))));
            vst1q_f32(og + off +  8u, vfmaq_f32(vld1q_f32(og + off +  8u), vps, vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi16)))));
            vst1q_f32(og + off + 12u, vfmaq_f32(vld1q_f32(og + off + 12u), vps, vcvtq_f32_s32(vmovl_s16(vget_high_s16(hi16)))));
        }
#elif defined(KONT_GQA_SIMD_AVX2)
        __m256 vps = _mm256_set1_ps(ps);
        for (uint32_t off = 0u; off < 32u; off += 8u) {
            __m128i b8 = _mm_loadl_epi64((const __m128i *)(vg + off));
            __m256 vv  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(b8));
            _mm256_storeu_ps(og + off, _mm256_fmadd_ps(vps, vv, _mm256_loadu_ps(og + off)));
        }
#else
        for (uint32_t i = 0u; i < 32u; ++i) {
            og[i] = fmaf(ps, (float)vg[i], og[i]);
        }
#endif
    }
}

#endif /* KONT_CPU_GQA_SIMD_H */
