/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * K-Tiled 4-Batch x 4-Row Register-Shared Quantized GEMM Microkernels
 * (`Q4_0`, `Q8_0`), Hardware IEEE FP16 Scale Decode, and 16-Column
 * Cache-Line-Tiled (64B) 4-Pipe NEON Gated DeltaNet Recurrence (`ADR-0088`).
 *
 * Formal Guarantees (Lean 4 + CBMC 6.11.0 + Strict Executable SysML v2):
 *   1. Exact K-tile partition (`KONT_GEMM_4B4R_K_TILE_BLKS = 16` blocks =
 *      512 floats x 4 batch = 8 KiB L1D-resident activation working set)
 *      preserving strict monotone block order `0 .. nb-1` -> literal
 *      `memcmp == 0` 0-ULP parity vs 1-row / 4-row / B=1 kernels.
 *   2. Exact 4-batch x 4-row weight-register sharing: each 32-weight `Q4_0`
 *      or `Q8_0` block is loaded and unpacked ONCE across 4 batch activations,
 *      with strictly disjoint output writes `(b + bi) * N + (r + ri)`.
 *   3. Zero-LUT 1-cycle ARM64 IEEE `__fp16` scale decode (0 B LUT memory vs
 *      262,144 B `g_kont_f16_lut`).
 *   4. 16-column (64B cache-line) 4-pipe NEON Gated DeltaNet recurrence
 *      preserving exact sequential `i = 0 .. d_k-1` IEEE-754 FMA order per
 *      column -> literal `memcmp == 0` across 16-col NEON, 4-col NEON, and
 *      C11 scalar `fmaf`.
 */

#ifndef KONT_GEMM_4B4R_NEON_H
#define KONT_GEMM_4B4R_NEON_H

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Pure-C11 Formal Contract Guards (Verified Directly by CBMC 6.11.0)
 * ========================================================================= */

#define KONT_GEMM_4B4R_K_TILE_BLKS 16u
#define KONT_GEMM_4B4R_R_PANEL     32u

static inline uint32_t kont_gemm_4b4r_k_tile_end(uint32_t blk0, uint32_t nb, uint32_t tile_blks) {
    if (tile_blks == 0u || blk0 >= nb) return nb;
    uint32_t rem = nb - blk0;
    return (rem < tile_blks) ? nb : (blk0 + tile_blks);
}

static inline uint32_t kont_gemm_4b4r_batch_tiles(uint32_t B) {
    return B >> 2u;
}

static inline size_t kont_gemm_4b4r_q4_qs_offset(uint32_t row, uint32_t nb, uint32_t blk) {
    return ((size_t)row * (size_t)nb + (size_t)blk) * 16u;
}

static inline size_t kont_gemm_4b4r_q8_blk_offset(uint32_t row, uint32_t nb, uint32_t blk) {
    return ((size_t)row * (size_t)nb + (size_t)blk) * 34u;
}

static inline size_t kont_gemm_4b4r_out_index(uint32_t b, uint32_t bi,
                                              uint32_t r, uint32_t ri,
                                              uint32_t N) {
    return (size_t)(b + bi) * (size_t)N + (size_t)(r + ri);
}

static inline uint32_t kont_deltanet_col16_tiles(uint32_t d_v) {
    return d_v >> 4u;
}

static inline uint32_t kont_deltanet_col16_rem4_start(uint32_t d_v) {
    return d_v & ~15u;
}

static inline size_t kont_deltanet_state_offset(uint32_t i, uint32_t j,
                                                uint32_t lane, uint32_t d_v) {
    return (size_t)i * (size_t)d_v + (size_t)j + (size_t)lane;
}

/* =========================================================================
 * 2. SIMD & Scalar Kernels (Excluded Under CBMC Model Checking)
 * ========================================================================= */

#if !defined(__CPROVER__)

#if !defined(KONT_CPU_FORCE_SCALAR) && !defined(KONT_FORCE_SCALAR_SIMD) && (defined(__aarch64__) || defined(_M_ARM64))
#define KONT_GEMM4B4R_USE_NEON 1
#include <arm_neon.h>
#elif !defined(KONT_CPU_FORCE_SCALAR) && !defined(KONT_FORCE_SCALAR_SIMD) && defined(__AVX2__) && defined(__FMA__)
#define KONT_GEMM4B4R_USE_AVX2 1
#include <immintrin.h>
#endif

static inline float kont_gemm4b4r_f16_scale(uint16_t h, const float *f16_lut) {
#if !defined(KONT_CPU_FORCE_SCALAR) && !defined(KONT_FORCE_SCALAR_SIMD) && \
    (defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_SCALAR_ARITHMETIC))
    (void)f16_lut;
    __fp16 f16;
    memcpy(&f16, &h, sizeof(f16));
    return (float)f16;
#else
    return f16_lut[h];
#endif
}

#if defined(KONT_GEMM4B4R_USE_NEON)
static inline float kont_gemm4b4r_hsum_f32x4(float32x4_t v) {
    float32x2_t p = vpadd_f32(vget_low_f32(v), vget_high_f32(v));
    return vget_lane_f32(p, 0) + vget_lane_f32(p, 1);
}
#elif defined(KONT_GEMM4B4R_USE_AVX2)
static inline float kont_gemm4b4r_hsum_f32x8(__m256 v) {
    __m128 lo = _mm256_castps256_ps128(v);
    __m128 hi = _mm256_extractf128_ps(v, 1);
    __m128 s4 = _mm_add_ps(lo, hi);
    __m128 s2 = _mm_add_ps(s4, _mm_movehl_ps(s4, s4));
    __m128 s1 = _mm_add_ss(s2, _mm_shuffle_ps(s2, s2, 1));
    return _mm_cvtss_f32(s1);
}
#endif

/* -------------------------------------------------------------------------
 * 2A. K-Tiled 4-Batch x 4-Row Q4_0 Microkernel (0-ULP Exact vs 1-Row/4-Row)
 * ------------------------------------------------------------------------- */

static inline void kont_dot_q4_4b4r_simd(const float *a0, const float *a1,
                                         const float *a2, const float *a3,
                                         const uint8_t *w_q4, size_t qs_off,
                                         uint32_t row0, uint32_t K,
                                         float out[4][4], const float *f16_lut) {
    const float *ap[4] = { a0, a1, a2, a3 };
    const uint32_t nb = K >> 5u;
    const size_t row_q_stride = (size_t)nb * 16u;
    const uint8_t  *qs_base = w_q4 + (size_t)row0 * row_q_stride;
    const uint16_t *sc_base = (const uint16_t *)(w_q4 + qs_off) + (size_t)row0 * nb;

#if defined(KONT_GEMM4B4R_USE_NEON)
    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    const int8x16_t  v8     = vdupq_n_s8(8);
    float32x4_t acc[4][4];
    for (uint32_t ri = 0u; ri < 4u; ++ri) {
        acc[0][ri] = vdupq_n_f32(0.0f);
        acc[1][ri] = vdupq_n_f32(0.0f);
        acc[2][ri] = vdupq_n_f32(0.0f);
        acc[3][ri] = vdupq_n_f32(0.0f);
    }

    for (uint32_t blk0 = 0u; blk0 < nb; blk0 += KONT_GEMM_4B4R_K_TILE_BLKS) {
        const uint32_t blk_end = kont_gemm_4b4r_k_tile_end(blk0, nb, KONT_GEMM_4B4R_K_TILE_BLKS);
        const uint32_t tlen = blk_end - blk0;
        /* De-interleave the 8 KiB L1D activation tile ONCE across all 4 weight rows,
         * turning 16 vld2q_f32/block in the inner loop into contiguous vld1q_f32 loads. */
        float tile_eo[4][KONT_GEMM_4B4R_K_TILE_BLKS][32];
        for (uint32_t bi = 0u; bi < 4u; ++bi) {
            const float *abi = ap[bi] + (size_t)blk0 * 32u;
            for (uint32_t t = 0u; t < tlen; ++t) {
                const float *src = abi + (size_t)t * 32u;
                float *dst = tile_eo[bi][t];
                float32x4x2_t x0 = vld2q_f32(src + 0u),  x1 = vld2q_f32(src + 8u);
                float32x4x2_t x2 = vld2q_f32(src + 16u), x3 = vld2q_f32(src + 24u);
                vst1q_f32(dst + 0u,  x0.val[0]); vst1q_f32(dst + 4u,  x0.val[1]);
                vst1q_f32(dst + 8u,  x1.val[0]); vst1q_f32(dst + 12u, x1.val[1]);
                vst1q_f32(dst + 16u, x2.val[0]); vst1q_f32(dst + 20u, x2.val[1]);
                vst1q_f32(dst + 24u, x3.val[0]); vst1q_f32(dst + 28u, x3.val[1]);
            }
        }
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t  *qsr = qs_base + (size_t)ri * row_q_stride;
            const uint16_t *scr = sc_base + (size_t)ri * nb;
            float32x4_t c0 = acc[0][ri];
            float32x4_t c1 = acc[1][ri];
            float32x4_t c2 = acc[2][ri];
            float32x4_t c3 = acc[3][ri];

            for (uint32_t t = 0u; t < tlen; ++t) {
                const uint32_t blk = blk0 + t;
                uint8x16_t raw = vld1q_u8(qsr + (size_t)blk * 16u);
                int8x16_t  lo  = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(raw, mask0f)), v8);
                int8x16_t  hi  = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(raw, 4)), v8);
                int16x8_t  lo0 = vmovl_s8(vget_low_s8(lo));
                int16x8_t  lo1 = vmovl_high_s8(lo);
                int16x8_t  hi0 = vmovl_s8(vget_low_s8(hi));
                int16x8_t  hi1 = vmovl_high_s8(hi);
                float32x4_t wlo0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo0)));
                float32x4_t whi0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi0)));
                float32x4_t wlo1 = vcvtq_f32_s32(vmovl_high_s16(lo0));
                float32x4_t whi1 = vcvtq_f32_s32(vmovl_high_s16(hi0));
                float32x4_t wlo2 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo1)));
                float32x4_t whi2 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi1)));
                float32x4_t wlo3 = vcvtq_f32_s32(vmovl_high_s16(lo1));
                float32x4_t whi3 = vcvtq_f32_s32(vmovl_high_s16(hi1));
                float32x4_t dsv  = vdupq_n_f32(kont_gemm4b4r_f16_scale(scr[blk], f16_lut));

                {
                    const float *ab = tile_eo[0][t];
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 0u),  wlo0), vld1q_f32(ab + 4u),  whi0);
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 8u),  wlo1), vld1q_f32(ab + 12u), whi1);
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 16u), wlo2), vld1q_f32(ab + 20u), whi2);
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 24u), wlo3), vld1q_f32(ab + 28u), whi3);
                    c0 = vfmaq_f32(c0, vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), dsv);
                }
                {
                    const float *ab = tile_eo[1][t];
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 0u),  wlo0), vld1q_f32(ab + 4u),  whi0);
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 8u),  wlo1), vld1q_f32(ab + 12u), whi1);
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 16u), wlo2), vld1q_f32(ab + 20u), whi2);
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 24u), wlo3), vld1q_f32(ab + 28u), whi3);
                    c1 = vfmaq_f32(c1, vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), dsv);
                }
                {
                    const float *ab = tile_eo[2][t];
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 0u),  wlo0), vld1q_f32(ab + 4u),  whi0);
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 8u),  wlo1), vld1q_f32(ab + 12u), whi1);
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 16u), wlo2), vld1q_f32(ab + 20u), whi2);
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 24u), wlo3), vld1q_f32(ab + 28u), whi3);
                    c2 = vfmaq_f32(c2, vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), dsv);
                }
                {
                    const float *ab = tile_eo[3][t];
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 0u),  wlo0), vld1q_f32(ab + 4u),  whi0);
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 8u),  wlo1), vld1q_f32(ab + 12u), whi1);
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 16u), wlo2), vld1q_f32(ab + 20u), whi2);
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 24u), wlo3), vld1q_f32(ab + 28u), whi3);
                    c3 = vfmaq_f32(c3, vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), dsv);
                }
            }
            acc[0][ri] = c0; acc[1][ri] = c1; acc[2][ri] = c2; acc[3][ri] = c3;
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = kont_gemm4b4r_hsum_f32x4(acc[bi][ri]);

#elif defined(KONT_GEMM4B4R_USE_AVX2)
    const __m128i mask0f = _mm_set1_epi8(0x0F);
    const __m128i v8     = _mm_set1_epi8(8);
    __m256 acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = _mm256_setzero_ps();

    for (uint32_t blk0 = 0u; blk0 < nb; blk0 += KONT_GEMM_4B4R_K_TILE_BLKS) {
        const uint32_t blk_end = kont_gemm_4b4r_k_tile_end(blk0, nb, KONT_GEMM_4B4R_K_TILE_BLKS);
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t  *qsr = qs_base + (size_t)ri * row_q_stride;
            const uint16_t *scr = sc_base + (size_t)ri * nb;
            __m256 c0 = acc[0][ri], c1 = acc[1][ri], c2 = acc[2][ri], c3 = acc[3][ri];
            for (uint32_t blk = blk0; blk < blk_end; ++blk) {
                __m128i raw = _mm_loadu_si128((const __m128i *)(qsr + (size_t)blk * 16u));
                __m128i lo  = _mm_and_si128(raw, mask0f);
                __m128i hi  = _mm_and_si128(_mm_srli_epi16(raw, 4), mask0f);
                __m128i q0  = _mm_sub_epi8(_mm_unpacklo_epi8(lo, hi), v8);
                __m128i q1  = _mm_sub_epi8(_mm_unpackhi_epi8(lo, hi), v8);
                __m256  w0  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q0));
                __m256  w1  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q0, 8)));
                __m256  w2  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q1));
                __m256  w3  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q1, 8)));
                __m256  dsv = _mm256_set1_ps(kont_gemm4b4r_f16_scale(scr[blk], f16_lut));
                const size_t aoff = (size_t)blk * 32u;
                __m256 *cp[4] = { &c0, &c1, &c2, &c3 };
                for (uint32_t bi = 0u; bi < 4u; ++bi) {
                    const float *ab = ap[bi] + aoff;
                    __m256 s01 = _mm256_add_ps(_mm256_mul_ps(_mm256_loadu_ps(ab + 0u),  w0),
                                               _mm256_mul_ps(_mm256_loadu_ps(ab + 8u),  w1));
                    __m256 s23 = _mm256_add_ps(_mm256_mul_ps(_mm256_loadu_ps(ab + 16u), w2),
                                               _mm256_mul_ps(_mm256_loadu_ps(ab + 24u), w3));
                    *cp[bi] = _mm256_fmadd_ps(_mm256_add_ps(s01, s23), dsv, *cp[bi]);
                }
            }
            acc[0][ri] = c0; acc[1][ri] = c1; acc[2][ri] = c2; acc[3][ri] = c3;
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = kont_gemm4b4r_hsum_f32x8(acc[bi][ri]);

#else
    float acc[4][4][4];
    memset(acc, 0, sizeof(acc));
    for (uint32_t blk0 = 0u; blk0 < nb; blk0 += KONT_GEMM_4B4R_K_TILE_BLKS) {
        const uint32_t blk_end = kont_gemm_4b4r_k_tile_end(blk0, nb, KONT_GEMM_4B4R_K_TILE_BLKS);
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t  *qsr = qs_base + (size_t)ri * row_q_stride;
            const uint16_t *scr = sc_base + (size_t)ri * nb;
            for (uint32_t blk = blk0; blk < blk_end; ++blk) {
                const uint8_t *qptr = qsr + (size_t)blk * 16u;
                const float d = kont_gemm4b4r_f16_scale(scr[blk], f16_lut);
                const size_t aoff = (size_t)blk * 32u;
                for (uint32_t bi = 0u; bi < 4u; ++bi) {
                    const float *ab = ap[bi] + aoff;
                    float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
                    for (uint32_t j = 0u; j < 4u; ++j) {
                        uint8_t b0 = qptr[j], b1 = qptr[j + 4u], b2 = qptr[j + 8u], b3 = qptr[j + 12u];
                        s0 += ab[2u * j]       * (float)((int)(b0 & 0x0Fu) - 8) + ab[2u * j + 1u]  * (float)((int)(b0 >> 4) - 8);
                        s1 += ab[8u + 2u * j]  * (float)((int)(b1 & 0x0Fu) - 8) + ab[9u + 2u * j]  * (float)((int)(b1 >> 4) - 8);
                        s2 += ab[16u + 2u * j] * (float)((int)(b2 & 0x0Fu) - 8) + ab[17u + 2u * j] * (float)((int)(b2 >> 4) - 8);
                        s3 += ab[24u + 2u * j] * (float)((int)(b3 & 0x0Fu) - 8) + ab[25u + 2u * j] * (float)((int)(b3 >> 4) - 8);
                    }
                    acc[bi][ri][0] += s0 * d; acc[bi][ri][1] += s1 * d;
                    acc[bi][ri][2] += s2 * d; acc[bi][ri][3] += s3 * d;
                }
            }
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = (acc[bi][ri][0] + acc[bi][ri][1]) + (acc[bi][ri][2] + acc[bi][ri][3]);
#endif
}

/* 32-row panel variant of Q4_0 4-batch microkernel: amortizes the 8 KiB
 * even/odd activation tile de-interleave across 32 weight rows (8x less
 * vld2q overhead) while preserving identical per-(b,r) 0-ULP FMA order. */
static inline void kont_dot_q4_4b32r_simd(const float *a0, const float *a1,
                                          const float *a2, const float *a3,
                                          const uint8_t *w_q4, size_t qs_off,
                                          uint32_t row0, uint32_t K,
                                          float *y0, float *y1, float *y2, float *y3,
                                          const float *f16_lut) {
#if defined(KONT_GEMM4B4R_USE_NEON)
    const float *ap[4] = { a0, a1, a2, a3 };
    const uint32_t nb = K >> 5u;
    const size_t row_q_stride = (size_t)nb * 16u;
    const uint8_t  *qs_base = w_q4 + (size_t)row0 * row_q_stride;
    const uint16_t *sc_base = (const uint16_t *)(w_q4 + qs_off) + (size_t)row0 * nb;
    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    const int8x16_t  v8     = vdupq_n_s8(8);
    float32x4_t acc[4][KONT_GEMM_4B4R_R_PANEL];
    for (uint32_t ri = 0u; ri < KONT_GEMM_4B4R_R_PANEL; ++ri) {
        acc[0][ri] = vdupq_n_f32(0.0f);
        acc[1][ri] = vdupq_n_f32(0.0f);
        acc[2][ri] = vdupq_n_f32(0.0f);
        acc[3][ri] = vdupq_n_f32(0.0f);
    }

    for (uint32_t blk0 = 0u; blk0 < nb; blk0 += KONT_GEMM_4B4R_K_TILE_BLKS) {
        const uint32_t blk_end = kont_gemm_4b4r_k_tile_end(blk0, nb, KONT_GEMM_4B4R_K_TILE_BLKS);
        const uint32_t tlen = blk_end - blk0;
        float tile_eo[4][KONT_GEMM_4B4R_K_TILE_BLKS][32];
        for (uint32_t bi = 0u; bi < 4u; ++bi) {
            const float *abi = ap[bi] + (size_t)blk0 * 32u;
            for (uint32_t t = 0u; t < tlen; ++t) {
                const float *src = abi + (size_t)t * 32u;
                float *dst = tile_eo[bi][t];
                float32x4x2_t x0 = vld2q_f32(src + 0u),  x1 = vld2q_f32(src + 8u);
                float32x4x2_t x2 = vld2q_f32(src + 16u), x3 = vld2q_f32(src + 24u);
                vst1q_f32(dst + 0u,  x0.val[0]); vst1q_f32(dst + 4u,  x0.val[1]);
                vst1q_f32(dst + 8u,  x1.val[0]); vst1q_f32(dst + 12u, x1.val[1]);
                vst1q_f32(dst + 16u, x2.val[0]); vst1q_f32(dst + 20u, x2.val[1]);
                vst1q_f32(dst + 24u, x3.val[0]); vst1q_f32(dst + 28u, x3.val[1]);
            }
        }
        for (uint32_t ri = 0u; ri < KONT_GEMM_4B4R_R_PANEL; ++ri) {
            const uint8_t  *qsr = qs_base + (size_t)ri * row_q_stride;
            const uint16_t *scr = sc_base + (size_t)ri * nb;
            float32x4_t c0 = acc[0][ri], c1 = acc[1][ri];
            float32x4_t c2 = acc[2][ri], c3 = acc[3][ri];
            for (uint32_t t = 0u; t < tlen; ++t) {
                const uint32_t blk = blk0 + t;
                uint8x16_t raw = vld1q_u8(qsr + (size_t)blk * 16u);
                int8x16_t  lo  = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(raw, mask0f)), v8);
                int8x16_t  hi  = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(raw, 4)), v8);
                int16x8_t  lo0 = vmovl_s8(vget_low_s8(lo));
                int16x8_t  lo1 = vmovl_high_s8(lo);
                int16x8_t  hi0 = vmovl_s8(vget_low_s8(hi));
                int16x8_t  hi1 = vmovl_high_s8(hi);
                float32x4_t wlo0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo0)));
                float32x4_t whi0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi0)));
                float32x4_t wlo1 = vcvtq_f32_s32(vmovl_high_s16(lo0));
                float32x4_t whi1 = vcvtq_f32_s32(vmovl_high_s16(hi0));
                float32x4_t wlo2 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo1)));
                float32x4_t whi2 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi1)));
                float32x4_t wlo3 = vcvtq_f32_s32(vmovl_high_s16(lo1));
                float32x4_t whi3 = vcvtq_f32_s32(vmovl_high_s16(hi1));
                float32x4_t dsv  = vdupq_n_f32(kont_gemm4b4r_f16_scale(scr[blk], f16_lut));

                const float *ab0 = tile_eo[0][t];
                c0 = vfmaq_f32(c0, vaddq_f32(
                    vaddq_f32(vfmaq_f32(vmulq_f32(vld1q_f32(ab0 + 0u),  wlo0), vld1q_f32(ab0 + 4u),  whi0),
                              vfmaq_f32(vmulq_f32(vld1q_f32(ab0 + 8u),  wlo1), vld1q_f32(ab0 + 12u), whi1)),
                    vaddq_f32(vfmaq_f32(vmulq_f32(vld1q_f32(ab0 + 16u), wlo2), vld1q_f32(ab0 + 20u), whi2),
                              vfmaq_f32(vmulq_f32(vld1q_f32(ab0 + 24u), wlo3), vld1q_f32(ab0 + 28u), whi3))), dsv);
                const float *ab1 = tile_eo[1][t];
                c1 = vfmaq_f32(c1, vaddq_f32(
                    vaddq_f32(vfmaq_f32(vmulq_f32(vld1q_f32(ab1 + 0u),  wlo0), vld1q_f32(ab1 + 4u),  whi0),
                              vfmaq_f32(vmulq_f32(vld1q_f32(ab1 + 8u),  wlo1), vld1q_f32(ab1 + 12u), whi1)),
                    vaddq_f32(vfmaq_f32(vmulq_f32(vld1q_f32(ab1 + 16u), wlo2), vld1q_f32(ab1 + 20u), whi2),
                              vfmaq_f32(vmulq_f32(vld1q_f32(ab1 + 24u), wlo3), vld1q_f32(ab1 + 28u), whi3))), dsv);
                const float *ab2 = tile_eo[2][t];
                c2 = vfmaq_f32(c2, vaddq_f32(
                    vaddq_f32(vfmaq_f32(vmulq_f32(vld1q_f32(ab2 + 0u),  wlo0), vld1q_f32(ab2 + 4u),  whi0),
                              vfmaq_f32(vmulq_f32(vld1q_f32(ab2 + 8u),  wlo1), vld1q_f32(ab2 + 12u), whi1)),
                    vaddq_f32(vfmaq_f32(vmulq_f32(vld1q_f32(ab2 + 16u), wlo2), vld1q_f32(ab2 + 20u), whi2),
                              vfmaq_f32(vmulq_f32(vld1q_f32(ab2 + 24u), wlo3), vld1q_f32(ab2 + 28u), whi3))), dsv);
                const float *ab3 = tile_eo[3][t];
                c3 = vfmaq_f32(c3, vaddq_f32(
                    vaddq_f32(vfmaq_f32(vmulq_f32(vld1q_f32(ab3 + 0u),  wlo0), vld1q_f32(ab3 + 4u),  whi0),
                              vfmaq_f32(vmulq_f32(vld1q_f32(ab3 + 8u),  wlo1), vld1q_f32(ab3 + 12u), whi1)),
                    vaddq_f32(vfmaq_f32(vmulq_f32(vld1q_f32(ab3 + 16u), wlo2), vld1q_f32(ab3 + 20u), whi2),
                              vfmaq_f32(vmulq_f32(vld1q_f32(ab3 + 24u), wlo3), vld1q_f32(ab3 + 28u), whi3))), dsv);
            }
            acc[0][ri] = c0; acc[1][ri] = c1; acc[2][ri] = c2; acc[3][ri] = c3;
        }
    }
    for (uint32_t ri = 0u; ri < KONT_GEMM_4B4R_R_PANEL; ++ri) {
        y0[ri] = kont_gemm4b4r_hsum_f32x4(acc[0][ri]);
        y1[ri] = kont_gemm4b4r_hsum_f32x4(acc[1][ri]);
        y2[ri] = kont_gemm4b4r_hsum_f32x4(acc[2][ri]);
        y3[ri] = kont_gemm4b4r_hsum_f32x4(acc[3][ri]);
    }
#else
    for (uint32_t g = 0u; g < KONT_GEMM_4B4R_R_PANEL; g += 4u) {
        float out4[4][4];
        kont_dot_q4_4b4r_simd(a0, a1, a2, a3, w_q4, qs_off, row0 + g, K, out4, f16_lut);
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            y0[g + ri] = out4[0][ri]; y1[g + ri] = out4[1][ri];
            y2[g + ri] = out4[2][ri]; y3[g + ri] = out4[3][ri];
        }
    }
#endif
}

/* -------------------------------------------------------------------------
 * 2B. K-Tiled 4-Batch x 4-Row Q8_0 Microkernel (0-ULP Exact vs 1-Row/4-Row)
 * ------------------------------------------------------------------------- */

static inline void kont_dot_q8_4b4r_simd(const float *a0, const float *a1,
                                         const float *a2, const float *a3,
                                         const uint8_t *w0, uint32_t K,
                                         float out[4][4], const float *f16_lut) {
    const float *ap[4] = { a0, a1, a2, a3 };
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 34u;

#if defined(KONT_GEMM4B4R_USE_NEON)
    float32x4_t acc[4][4];
    for (uint32_t ri = 0u; ri < 4u; ++ri) {
        acc[0][ri] = vdupq_n_f32(0.0f);
        acc[1][ri] = vdupq_n_f32(0.0f);
        acc[2][ri] = vdupq_n_f32(0.0f);
        acc[3][ri] = vdupq_n_f32(0.0f);
    }

    for (uint32_t blk0 = 0u; blk0 < nb; blk0 += KONT_GEMM_4B4R_K_TILE_BLKS) {
        const uint32_t blk_end = kont_gemm_4b4r_k_tile_end(blk0, nb, KONT_GEMM_4B4R_K_TILE_BLKS);
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *wr = w0 + (size_t)ri * stride;
            float32x4_t c0 = acc[0][ri];
            float32x4_t c1 = acc[1][ri];
            float32x4_t c2 = acc[2][ri];
            float32x4_t c3 = acc[3][ri];

            for (uint32_t blk = blk0; blk < blk_end; ++blk) {
                const uint8_t *bp = wr + (size_t)blk * 34u;
                uint16_t d_bits = 0u;
                memcpy(&d_bits, bp, sizeof(uint16_t));
                float32x4_t dsv = vdupq_n_f32(kont_gemm4b4r_f16_scale(d_bits, f16_lut));
                const int8_t *qp = (const int8_t *)(bp + 2u);
                int8x16_t q0 = vld1q_s8(qp);
                int8x16_t q1 = vld1q_s8(qp + 16u);
                int16x8_t q0l = vmovl_s8(vget_low_s8(q0));
                int16x8_t q0h = vmovl_high_s8(q0);
                int16x8_t q1l = vmovl_s8(vget_low_s8(q1));
                int16x8_t q1h = vmovl_high_s8(q1);
                float32x4_t wf0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0l)));
                float32x4_t wf1 = vcvtq_f32_s32(vmovl_high_s16(q0l));
                float32x4_t wf2 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0h)));
                float32x4_t wf3 = vcvtq_f32_s32(vmovl_high_s16(q0h));
                float32x4_t wf4 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1l)));
                float32x4_t wf5 = vcvtq_f32_s32(vmovl_high_s16(q1l));
                float32x4_t wf6 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1h)));
                float32x4_t wf7 = vcvtq_f32_s32(vmovl_high_s16(q1h));
                const size_t aoff = (size_t)blk * 32u;

                {
                    const float *ab = a0 + aoff;
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 0u),  wf0), vld1q_f32(ab + 4u),  wf1);
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 8u),  wf2), vld1q_f32(ab + 12u), wf3);
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 16u), wf4), vld1q_f32(ab + 20u), wf5);
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 24u), wf6), vld1q_f32(ab + 28u), wf7);
                    c0 = vfmaq_f32(c0, vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), dsv);
                }
                {
                    const float *ab = a1 + aoff;
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 0u),  wf0), vld1q_f32(ab + 4u),  wf1);
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 8u),  wf2), vld1q_f32(ab + 12u), wf3);
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 16u), wf4), vld1q_f32(ab + 20u), wf5);
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 24u), wf6), vld1q_f32(ab + 28u), wf7);
                    c1 = vfmaq_f32(c1, vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), dsv);
                }
                {
                    const float *ab = a2 + aoff;
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 0u),  wf0), vld1q_f32(ab + 4u),  wf1);
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 8u),  wf2), vld1q_f32(ab + 12u), wf3);
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 16u), wf4), vld1q_f32(ab + 20u), wf5);
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 24u), wf6), vld1q_f32(ab + 28u), wf7);
                    c2 = vfmaq_f32(c2, vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), dsv);
                }
                {
                    const float *ab = a3 + aoff;
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 0u),  wf0), vld1q_f32(ab + 4u),  wf1);
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 8u),  wf2), vld1q_f32(ab + 12u), wf3);
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 16u), wf4), vld1q_f32(ab + 20u), wf5);
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(vld1q_f32(ab + 24u), wf6), vld1q_f32(ab + 28u), wf7);
                    c3 = vfmaq_f32(c3, vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), dsv);
                }
            }
            acc[0][ri] = c0; acc[1][ri] = c1; acc[2][ri] = c2; acc[3][ri] = c3;
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = kont_gemm4b4r_hsum_f32x4(acc[bi][ri]);
    (void)ap;

#elif defined(KONT_GEMM4B4R_USE_AVX2)
    __m256 acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri) acc[bi][ri] = _mm256_setzero_ps();

    for (uint32_t blk0 = 0u; blk0 < nb; blk0 += KONT_GEMM_4B4R_K_TILE_BLKS) {
        const uint32_t blk_end = kont_gemm_4b4r_k_tile_end(blk0, nb, KONT_GEMM_4B4R_K_TILE_BLKS);
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *wr = w0 + (size_t)ri * stride;
            __m256 c0 = acc[0][ri], c1 = acc[1][ri], c2 = acc[2][ri], c3 = acc[3][ri];
            for (uint32_t blk = blk0; blk < blk_end; ++blk) {
                const uint8_t *bp = wr + (size_t)blk * 34u;
                uint16_t d_bits = 0u;
                memcpy(&d_bits, bp, sizeof(uint16_t));
                __m256  dsv = _mm256_set1_ps(kont_gemm4b4r_f16_scale(d_bits, f16_lut));
                __m128i q0  = _mm_loadu_si128((const __m128i *)(bp + 2u));
                __m128i q1  = _mm_loadu_si128((const __m128i *)(bp + 18u));
                __m256  wf0 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q0));
                __m256  wf1 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q0, 8)));
                __m256  wf2 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(q1));
                __m256  wf3 = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(_mm_srli_si128(q1, 8)));
                const size_t aoff = (size_t)blk * 32u;
                __m256 *cp[4] = { &c0, &c1, &c2, &c3 };
                for (uint32_t bi = 0u; bi < 4u; ++bi) {
                    const float *ab = ap[bi] + aoff;
                    __m256 s01 = _mm256_add_ps(_mm256_mul_ps(_mm256_loadu_ps(ab + 0u),  wf0),
                                               _mm256_mul_ps(_mm256_loadu_ps(ab + 8u),  wf1));
                    __m256 s23 = _mm256_add_ps(_mm256_mul_ps(_mm256_loadu_ps(ab + 16u), wf2),
                                               _mm256_mul_ps(_mm256_loadu_ps(ab + 24u), wf3));
                    *cp[bi] = _mm256_fmadd_ps(_mm256_add_ps(s01, s23), dsv, *cp[bi]);
                }
            }
            acc[0][ri] = c0; acc[1][ri] = c1; acc[2][ri] = c2; acc[3][ri] = c3;
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = kont_gemm4b4r_hsum_f32x8(acc[bi][ri]);

#else
    float acc[4][4][4];
    memset(acc, 0, sizeof(acc));
    for (uint32_t blk0 = 0u; blk0 < nb; blk0 += KONT_GEMM_4B4R_K_TILE_BLKS) {
        const uint32_t blk_end = kont_gemm_4b4r_k_tile_end(blk0, nb, KONT_GEMM_4B4R_K_TILE_BLKS);
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *wr = w0 + (size_t)ri * stride;
            for (uint32_t blk = blk0; blk < blk_end; ++blk) {
                const uint8_t *bp = wr + (size_t)blk * 34u;
                uint16_t d_bits = 0u;
                memcpy(&d_bits, bp, sizeof(uint16_t));
                const float d = kont_gemm4b4r_f16_scale(d_bits, f16_lut);
                const int8_t *qs = (const int8_t *)(bp + 2u);
                const size_t aoff = (size_t)blk * 32u;
                for (uint32_t bi = 0u; bi < 4u; ++bi) {
                    const float *ab = ap[bi] + aoff;
                    float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
                    for (uint32_t i = 0u; i < 8u; ++i) {
                        s0 += ab[i]       * (float)qs[i];
                        s1 += ab[8u + i]  * (float)qs[8u + i];
                        s2 += ab[16u + i] * (float)qs[16u + i];
                        s3 += ab[24u + i] * (float)qs[24u + i];
                    }
                    acc[bi][ri][0] += s0 * d; acc[bi][ri][1] += s1 * d;
                    acc[bi][ri][2] += s2 * d; acc[bi][ri][3] += s3 * d;
                }
            }
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = (acc[bi][ri][0] + acc[bi][ri][1]) + (acc[bi][ri][2] + acc[bi][ri][3]);
#endif
}

/* -------------------------------------------------------------------------
 * 2C. 16-Column Cache-Line-Tiled (64B) 4-Pipe NEON Gated DeltaNet Step
 *     Preserves exact sequential i=0..d_k-1 FMA order -> 0-ULP memcmp == 0!
 * ------------------------------------------------------------------------- */

static inline uint32_t kont_deltanet_head_step_col16_neon(float *Sh,
                                                          const float *qh_norm,
                                                          const float *kh_norm,
                                                          const float *v_src,
                                                          float *raw_o,
                                                          uint32_t d_k,
                                                          uint32_t d_v,
                                                          float alpha,
                                                          float beta) {
    uint32_t j = 0u;
#if defined(KONT_GEMM4B4R_USE_NEON)
    const float32x4_t v_alpha = vdupq_n_f32(alpha);
    const float32x4_t v_beta  = vdupq_n_f32(beta);
    for (; j + 16u <= d_v; j += 16u) {
        float32x4_t vp0 = vdupq_n_f32(0.0f);
        float32x4_t vp1 = vdupq_n_f32(0.0f);
        float32x4_t vp2 = vdupq_n_f32(0.0f);
        float32x4_t vp3 = vdupq_n_f32(0.0f);
        for (uint32_t i = 0u; i < d_k; ++i) {
            float *srow = Sh + (size_t)i * d_v + j;
            const float32x4_t vk = vdupq_n_f32(kh_norm[i]);
            float32x4_t d0 = vmulq_f32(v_alpha, vld1q_f32(srow + 0u));
            float32x4_t d1 = vmulq_f32(v_alpha, vld1q_f32(srow + 4u));
            float32x4_t d2 = vmulq_f32(v_alpha, vld1q_f32(srow + 8u));
            float32x4_t d3 = vmulq_f32(v_alpha, vld1q_f32(srow + 12u));
            vst1q_f32(srow + 0u,  d0);
            vst1q_f32(srow + 4u,  d1);
            vst1q_f32(srow + 8u,  d2);
            vst1q_f32(srow + 12u, d3);
            vp0 = vfmaq_f32(vp0, d0, vk);
            vp1 = vfmaq_f32(vp1, d1, vk);
            vp2 = vfmaq_f32(vp2, d2, vk);
            vp3 = vfmaq_f32(vp3, d3, vk);
        }
        float32x4_t vd0 = vmulq_f32(v_beta, vsubq_f32(vld1q_f32(v_src + j + 0u),  vp0));
        float32x4_t vd1 = vmulq_f32(v_beta, vsubq_f32(vld1q_f32(v_src + j + 4u),  vp1));
        float32x4_t vd2 = vmulq_f32(v_beta, vsubq_f32(vld1q_f32(v_src + j + 8u),  vp2));
        float32x4_t vd3 = vmulq_f32(v_beta, vsubq_f32(vld1q_f32(v_src + j + 12u), vp3));

        float32x4_t ro0 = vdupq_n_f32(0.0f);
        float32x4_t ro1 = vdupq_n_f32(0.0f);
        float32x4_t ro2 = vdupq_n_f32(0.0f);
        float32x4_t ro3 = vdupq_n_f32(0.0f);
        for (uint32_t i = 0u; i < d_k; ++i) {
            float *srow = Sh + (size_t)i * d_v + j;
            const float32x4_t vk = vdupq_n_f32(kh_norm[i]);
            const float32x4_t vq = vdupq_n_f32(qh_norm[i]);
            float32x4_t n0 = vfmaq_f32(vld1q_f32(srow + 0u),  vk, vd0);
            float32x4_t n1 = vfmaq_f32(vld1q_f32(srow + 4u),  vk, vd1);
            float32x4_t n2 = vfmaq_f32(vld1q_f32(srow + 8u),  vk, vd2);
            float32x4_t n3 = vfmaq_f32(vld1q_f32(srow + 12u), vk, vd3);
            vst1q_f32(srow + 0u,  n0);
            vst1q_f32(srow + 4u,  n1);
            vst1q_f32(srow + 8u,  n2);
            vst1q_f32(srow + 12u, n3);
            ro0 = vfmaq_f32(ro0, n0, vq);
            ro1 = vfmaq_f32(ro1, n1, vq);
            ro2 = vfmaq_f32(ro2, n2, vq);
            ro3 = vfmaq_f32(ro3, n3, vq);
        }
        vst1q_f32(raw_o + j + 0u,  ro0);
        vst1q_f32(raw_o + j + 4u,  ro1);
        vst1q_f32(raw_o + j + 8u,  ro2);
        vst1q_f32(raw_o + j + 12u, ro3);
    }
#else
    (void)Sh; (void)qh_norm; (void)kh_norm; (void)v_src; (void)raw_o;
    (void)d_k; (void)d_v; (void)alpha; (void)beta;
#endif
    return j;
}

#endif /* !defined(__CPROVER__) */

#ifdef __cplusplus
}
#endif

#endif /* KONT_GEMM_4B4R_NEON_H */
