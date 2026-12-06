/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable 0-ULP CPU SIMD Microkernels for Ternary g128 `KONT_DTYPE_PTQ1_0`
 * (1.75 bpw = 28 B / 128 weights, GGML_TYPE_PTQ1_0 = 143):
 *   - 1-row, 4-row, and 4B x 4N L1 weight-reuse batch-tiled dot products
 *   - ARM64 NEON, x86_64 AVX2/FMA, and portable C11 scalar paths
 *   - Every `(b, r)` output slot executes the IDENTICAL 128-element block
 *     reduction tree and single per-block FP16 scale multiply, guaranteeing
 *     literal `memcmp == 0` across `1-row == 4-row == 4B x 4N == multi-thread`.
 */

#ifndef KONT_CPU_SIMD_PTQ1_H
#define KONT_CPU_SIMD_PTQ1_H

static inline float kont_ptq1_read_scale(const uint8_t *blk) {
    uint16_t d_bits = 0u;
    memcpy(&d_bits, blk + 26u, sizeof(uint16_t));
    return kont_cpu_f16_lut_read(d_bits);
}

/* Unpack 128 ternary trits {-1.0f, 0.0f, +1.0f} from a 28-byte `block_ptq1_0`
 * into an aligned 128-float register/L1 buffer (reused across 4 batch rows in 4B x 4N). */
static inline void kont_ptq1_unpack_trits_f32(const uint8_t *blk, float out[128]) {
    static const uint8_t pow3[5] = { 1u, 3u, 9u, 27u, 81u };
    static const float   lut3[3] = { -1.0f, 0.0f, 1.0f };
    for (uint32_t n = 0u; n < 5u; ++n) {
        const uint8_t p3 = pow3[n];
        float *dst = out + n * 16u;
        for (uint32_t m = 0u; m < 16u; ++m) {
            uint8_t q = (uint8_t)(blk[m] * p3);
            dst[m] = lut3[((uint32_t)q * 3u) >> 8u];
        }
    }
    for (uint32_t n = 0u; n < 5u; ++n) {
        const uint8_t p3 = pow3[n];
        float *dst = out + 80u + n * 8u;
        for (uint32_t m = 0u; m < 8u; ++m) {
            uint8_t q = (uint8_t)(blk[16u + m] * p3);
            dst[m] = lut3[((uint32_t)q * 3u) >> 8u];
        }
    }
    for (uint32_t n = 0u; n < 4u; ++n) {
        const uint8_t p3 = pow3[n];
        float *dst = out + 120u + n * 2u;
        for (uint32_t h = 0u; h < 2u; ++h) {
            uint8_t q = (uint8_t)(blk[24u + h] * p3);
            dst[h] = lut3[((uint32_t)q * 3u) >> 8u];
        }
    }
}

#if defined(KONT_CPU_SIMD_NEON)

/* Register-only branchless ARM64 NEON ternary trit decode (ADR-0083):
 * For every byte `q in [0..255]`, `(q >= 171) - (q < 86) == ((q * 3) >> 8) - 1`.
 * Decodes 16 ternary weights directly into 4 `float32x4_t` registers with ZERO
 * stack buffer `w128[128]` and ZERO LUT memory reads, preserving exact `(s0..s3)`
 * FMA reduction order (`memcmp == 0` 0-ULP vs reference). */
#define KONT_NEON_PTQ1_DECODE16(q16, w0, w1, w2, w3, v86, v171)                  \
    do {                                                                          \
        uint8x16_t neg_ = vcltq_u8((q16), (v86));                                 \
        uint8x16_t pos_ = vcgeq_u8((q16), (v171));                                \
        int8x16_t  tr_  = vsubq_s8(vreinterpretq_s8_u8(neg_),                     \
                                   vreinterpretq_s8_u8(pos_));                    \
        int16x8_t  lo_  = vmovl_s8(vget_low_s8(tr_));                             \
        int16x8_t  hi_  = vmovl_high_s8(tr_);                                     \
        (w0) = vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo_)));                       \
        (w1) = vcvtq_f32_s32(vmovl_high_s16(lo_));                                \
        (w2) = vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi_)));                       \
        (w3) = vcvtq_f32_s32(vmovl_high_s16(hi_));                                \
    } while (0)

#define KONT_NEON_PTQ1_ACC16(s0, s1, s2, s3, ap, w0, w1, w2, w3)                 \
    do {                                                                          \
        (s0) = vfmaq_f32((s0), vld1q_f32((ap) +  0u), (w0));                      \
        (s1) = vfmaq_f32((s1), vld1q_f32((ap) +  4u), (w1));                      \
        (s2) = vfmaq_f32((s2), vld1q_f32((ap) +  8u), (w2));                      \
        (s3) = vfmaq_f32((s3), vld1q_f32((ap) + 12u), (w3));                      \
    } while (0)

static inline uint8x8_t kont_neon_ptq1_tail8(const uint8_t *bp) {
    static const uint8_t k_tail_pow3[8] = { 1u, 1u, 3u, 3u, 9u, 9u, 27u, 27u };
    uint16_t pair = 0u;
    memcpy(&pair, bp + 24u, sizeof(uint16_t));
    return vmul_u8(vreinterpret_u8_u16(vdup_n_u16(pair)), vld1_u8(k_tail_pow3));
}

static inline float32x4_t kont_neon_ptq1_block_sum_reg(const float *ap, const uint8_t *bp) {
    const uint8x16_t v86  = vdupq_n_u8(86u);
    const uint8x16_t v171 = vdupq_n_u8(171u);
    const uint8x16_t b16  = vld1q_u8(bp);
    const uint8x8_t  b8   = vld1_u8(bp + 16u);
    float32x4_t s0 = vdupq_n_f32(0.0f), s1 = vdupq_n_f32(0.0f);
    float32x4_t s2 = vdupq_n_f32(0.0f), s3 = vdupq_n_f32(0.0f);
    float32x4_t w0, w1, w2, w3;

    /* Groups 0..4: `bp[0..15]` x `{1, 3, 9, 27, 81}` -> elements `0..79`. */
    KONT_NEON_PTQ1_DECODE16(b16, w0, w1, w2, w3, v86, v171);
    KONT_NEON_PTQ1_ACC16(s0, s1, s2, s3, ap +  0u, w0, w1, w2, w3);
    KONT_NEON_PTQ1_DECODE16(vmulq_u8(b16, vdupq_n_u8(3u)), w0, w1, w2, w3, v86, v171);
    KONT_NEON_PTQ1_ACC16(s0, s1, s2, s3, ap + 16u, w0, w1, w2, w3);
    KONT_NEON_PTQ1_DECODE16(vmulq_u8(b16, vdupq_n_u8(9u)), w0, w1, w2, w3, v86, v171);
    KONT_NEON_PTQ1_ACC16(s0, s1, s2, s3, ap + 32u, w0, w1, w2, w3);
    KONT_NEON_PTQ1_DECODE16(vmulq_u8(b16, vdupq_n_u8(27u)), w0, w1, w2, w3, v86, v171);
    KONT_NEON_PTQ1_ACC16(s0, s1, s2, s3, ap + 48u, w0, w1, w2, w3);
    KONT_NEON_PTQ1_DECODE16(vmulq_u8(b16, vdupq_n_u8(81u)), w0, w1, w2, w3, v86, v171);
    KONT_NEON_PTQ1_ACC16(s0, s1, s2, s3, ap + 64u, w0, w1, w2, w3);

    /* Groups 5..7: `bp[16..23]` x `{1, 3, 9, 27, 81}` + `bp[24..25]` -> elements `80..127`. */
    KONT_NEON_PTQ1_DECODE16(vcombine_u8(b8, vmul_u8(b8, vdup_n_u8(3u))), w0, w1, w2, w3, v86, v171);
    KONT_NEON_PTQ1_ACC16(s0, s1, s2, s3, ap + 80u, w0, w1, w2, w3);
    KONT_NEON_PTQ1_DECODE16(vcombine_u8(vmul_u8(b8, vdup_n_u8(9u)), vmul_u8(b8, vdup_n_u8(27u))),
                            w0, w1, w2, w3, v86, v171);
    KONT_NEON_PTQ1_ACC16(s0, s1, s2, s3, ap + 96u, w0, w1, w2, w3);
    KONT_NEON_PTQ1_DECODE16(vcombine_u8(vmul_u8(b8, vdup_n_u8(81u)), kont_neon_ptq1_tail8(bp)),
                            w0, w1, w2, w3, v86, v171);
    KONT_NEON_PTQ1_ACC16(s0, s1, s2, s3, ap + 112u, w0, w1, w2, w3);

    return vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3));
}

static float kont_dot_ptq1_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 7u;
    float32x4_t vacc = vdupq_n_f32(0.0f);
    for (uint32_t b = 0u; b < nb; ++b) {
        const uint8_t *bp = w + (size_t)b * 28u;
        float32x4_t bs = kont_neon_ptq1_block_sum_reg(a + (size_t)b * 128u, bp);
        vacc = vfmaq_f32(vacc, bs, vdupq_n_f32(kont_ptq1_read_scale(bp)));
    }
    return kont_neon_hsum_f32x4(vacc);
}

static void kont_dot_ptq1_4rows(const float *a, const uint8_t *w0, uint32_t K,
                                float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 7u;
    const size_t stride = (size_t)nb * 28u;
    const uint8_t *ws[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    float32x4_t c0 = vdupq_n_f32(0.0f), c1 = vdupq_n_f32(0.0f);
    float32x4_t c2 = vdupq_n_f32(0.0f), c3 = vdupq_n_f32(0.0f);
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 128u;
        const size_t off = (size_t)b * 28u;
        c0 = vfmaq_f32(c0, kont_neon_ptq1_block_sum_reg(ap, ws[0] + off), vdupq_n_f32(kont_ptq1_read_scale(ws[0] + off)));
        c1 = vfmaq_f32(c1, kont_neon_ptq1_block_sum_reg(ap, ws[1] + off), vdupq_n_f32(kont_ptq1_read_scale(ws[1] + off)));
        c2 = vfmaq_f32(c2, kont_neon_ptq1_block_sum_reg(ap, ws[2] + off), vdupq_n_f32(kont_ptq1_read_scale(ws[2] + off)));
        c3 = vfmaq_f32(c3, kont_neon_ptq1_block_sum_reg(ap, ws[3] + off), vdupq_n_f32(kont_ptq1_read_scale(ws[3] + off)));
    }
    *o0 = kont_neon_hsum_f32x4(c0); *o1 = kont_neon_hsum_f32x4(c1);
    *o2 = kont_neon_hsum_f32x4(c2); *o3 = kont_neon_hsum_f32x4(c3);
}

/* 4B x 4N coalesced batch tile: each 16-weight NEON register group is decoded
 * ONCE and reused directly across all 4 batch activation rows in registers! */
static void kont_dot_ptq1_4b4r(const float *x0, const float *x1, const float *x2, const float *x3,
                               const uint8_t *w0, uint32_t K, float out[4][4]) {
    const uint32_t nb = K >> 7u;
    const size_t stride = (size_t)nb * 28u;
    const uint8_t *ws[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    const float   *xs[4] = { x0, x1, x2, x3 };
    const uint8x16_t v86  = vdupq_n_u8(86u);
    const uint8x16_t v171 = vdupq_n_u8(171u);
    float32x4_t acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            acc[bi][ri] = vdupq_n_f32(0.0f);

    for (uint32_t b = 0u; b < nb; ++b) {
        const size_t xoff = (size_t)b * 128u;
        const size_t woff = (size_t)b * 28u;
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *bp = ws[ri] + woff;
            const float32x4_t vd = vdupq_n_f32(kont_ptq1_read_scale(bp));
            const uint8x16_t b16 = vld1q_u8(bp);
            const uint8x8_t  b8  = vld1_u8(bp + 16u);
            const uint8x16_t groups[8] = {
                b16,
                vmulq_u8(b16, vdupq_n_u8(3u)),
                vmulq_u8(b16, vdupq_n_u8(9u)),
                vmulq_u8(b16, vdupq_n_u8(27u)),
                vmulq_u8(b16, vdupq_n_u8(81u)),
                vcombine_u8(b8, vmul_u8(b8, vdup_n_u8(3u))),
                vcombine_u8(vmul_u8(b8, vdup_n_u8(9u)), vmul_u8(b8, vdup_n_u8(27u))),
                vcombine_u8(vmul_u8(b8, vdup_n_u8(81u)), kont_neon_ptq1_tail8(bp))
            };
            float32x4_t s0[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
            float32x4_t s1[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
            float32x4_t s2[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
            float32x4_t s3[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
            for (uint32_t g = 0u; g < 8u; ++g) {
                float32x4_t rw0, rw1, rw2, rw3;
                KONT_NEON_PTQ1_DECODE16(groups[g], rw0, rw1, rw2, rw3, v86, v171);
                const size_t goff = xoff + (size_t)g * 16u;
                for (uint32_t bi = 0u; bi < 4u; ++bi) {
                    KONT_NEON_PTQ1_ACC16(s0[bi], s1[bi], s2[bi], s3[bi],
                                         xs[bi] + goff, rw0, rw1, rw2, rw3);
                }
            }
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                float32x4_t bs = vaddq_f32(vaddq_f32(s0[bi], s1[bi]), vaddq_f32(s2[bi], s3[bi]));
                acc[bi][ri] = vfmaq_f32(acc[bi][ri], bs, vd);
            }
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = kont_neon_hsum_f32x4(acc[bi][ri]);
}

#elif defined(KONT_CPU_SIMD_AVX2)

static inline __m256 kont_avx2_ptq1_block_sum(const float *ap, const float w128[128]) {
    __m256 s0 = _mm256_setzero_ps(), s1 = _mm256_setzero_ps();
    for (uint32_t k = 0u; k < 128u; k += 16u) {
        s0 = _mm256_fmadd_ps(_mm256_loadu_ps(ap + k + 0u), _mm256_loadu_ps(w128 + k + 0u), s0);
        s1 = _mm256_fmadd_ps(_mm256_loadu_ps(ap + k + 8u), _mm256_loadu_ps(w128 + k + 8u), s1);
    }
    return _mm256_add_ps(s0, s1);
}

static float kont_dot_ptq1_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 7u;
    __m256 vacc = _mm256_setzero_ps();
    float w128[128];
    for (uint32_t b = 0u; b < nb; ++b) {
        const uint8_t *bp = w + (size_t)b * 28u;
        __m256 vd = _mm256_set1_ps(kont_ptq1_read_scale(bp));
        kont_ptq1_unpack_trits_f32(bp, w128);
        vacc = _mm256_fmadd_ps(kont_avx2_ptq1_block_sum(a + (size_t)b * 128u, w128), vd, vacc);
    }
    return kont_avx2_hsum_f32x8(vacc);
}

static void kont_dot_ptq1_4rows(const float *a, const uint8_t *w0, uint32_t K,
                                float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 7u;
    const size_t stride = (size_t)nb * 28u;
    const uint8_t *ws[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    __m256 c[4] = { _mm256_setzero_ps(), _mm256_setzero_ps(), _mm256_setzero_ps(), _mm256_setzero_ps() };
    float w128[128];
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 128u;
        const size_t off = (size_t)b * 28u;
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            kont_ptq1_unpack_trits_f32(ws[ri] + off, w128);
            c[ri] = _mm256_fmadd_ps(kont_avx2_ptq1_block_sum(ap, w128),
                                    _mm256_set1_ps(kont_ptq1_read_scale(ws[ri] + off)), c[ri]);
        }
    }
    *o0 = kont_avx2_hsum_f32x8(c[0]); *o1 = kont_avx2_hsum_f32x8(c[1]);
    *o2 = kont_avx2_hsum_f32x8(c[2]); *o3 = kont_avx2_hsum_f32x8(c[3]);
}

static void kont_dot_ptq1_4b4r(const float *x0, const float *x1, const float *x2, const float *x3,
                               const uint8_t *w0, uint32_t K, float out[4][4]) {
    const uint32_t nb = K >> 7u;
    const size_t stride = (size_t)nb * 28u;
    const uint8_t *ws[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    const float   *xs[4] = { x0, x1, x2, x3 };
    __m256 acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            acc[bi][ri] = _mm256_setzero_ps();
    float w128[128];
    for (uint32_t b = 0u; b < nb; ++b) {
        const size_t xoff = (size_t)b * 128u;
        const size_t woff = (size_t)b * 28u;
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *bp = ws[ri] + woff;
            __m256 vd = _mm256_set1_ps(kont_ptq1_read_scale(bp));
            kont_ptq1_unpack_trits_f32(bp, w128);
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                acc[bi][ri] = _mm256_fmadd_ps(kont_avx2_ptq1_block_sum(xs[bi] + xoff, w128), vd, acc[bi][ri]);
            }
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = kont_avx2_hsum_f32x8(acc[bi][ri]);
}

#else /* Portable Scalar C11 Fallback */

static inline float kont_scalar_ptq1_block_dot(const float *ap, const float w128[128], float d) {
    float bs = 0.0f;
    for (uint32_t k = 0u; k < 128u; ++k) bs += ap[k] * w128[k];
    return bs * d;
}

static float kont_dot_ptq1_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 7u;
    float acc = 0.0f;
    float w128[128];
    for (uint32_t b = 0u; b < nb; ++b) {
        const uint8_t *bp = w + (size_t)b * 28u;
        kont_ptq1_unpack_trits_f32(bp, w128);
        acc += kont_scalar_ptq1_block_dot(a + (size_t)b * 128u, w128, kont_ptq1_read_scale(bp));
    }
    return acc;
}

static void kont_dot_ptq1_4rows(const float *a, const uint8_t *w0, uint32_t K,
                                float *o0, float *o1, float *o2, float *o3) {
    const uint32_t nb = K >> 7u;
    const size_t stride = (size_t)nb * 28u;
    const uint8_t *ws[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    float s[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float w128[128];
    for (uint32_t b = 0u; b < nb; ++b) {
        const float *ap = a + (size_t)b * 128u;
        const size_t off = (size_t)b * 28u;
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            kont_ptq1_unpack_trits_f32(ws[ri] + off, w128);
            s[ri] += kont_scalar_ptq1_block_dot(ap, w128, kont_ptq1_read_scale(ws[ri] + off));
        }
    }
    *o0 = s[0]; *o1 = s[1]; *o2 = s[2]; *o3 = s[3];
}

static void kont_dot_ptq1_4b4r(const float *x0, const float *x1, const float *x2, const float *x3,
                               const uint8_t *w0, uint32_t K, float out[4][4]) {
    const uint32_t nb = K >> 7u;
    const size_t stride = (size_t)nb * 28u;
    const uint8_t *ws[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    const float   *xs[4] = { x0, x1, x2, x3 };
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = 0.0f;
    float w128[128];
    for (uint32_t b = 0u; b < nb; ++b) {
        const size_t xoff = (size_t)b * 128u;
        const size_t woff = (size_t)b * 28u;
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *bp = ws[ri] + woff;
            float d = kont_ptq1_read_scale(bp);
            kont_ptq1_unpack_trits_f32(bp, w128);
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                out[bi][ri] += kont_scalar_ptq1_block_dot(xs[bi] + xoff, w128, d);
            }
        }
    }
}

#endif

#endif /* KONT_CPU_SIMD_PTQ1_H */
