/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ARM64 NEON 4-Head x 16-Wide Register-Tiled Qwen4 QSA Compressed-Key Indexer
 * & Hyper-Connection Vector Primitives (`csrc/include/kont_qwen4_qsa_neon.h`, ADR-0084).
 *
 * Loads each 16-float chunk of compressed key block `kg` ONCE into 4 NEON
 * registers and reuses it across 4 query heads simultaneously (`4x` memory
 * traffic reduction + `4x` SIMD width), strictly covering `n_q_heads % 4`
 * remainder heads and clamping negative dot products to zero (`ReLU`).
 */

#ifndef KONT_QWEN4_QSA_NEON_H
#define KONT_QWEN4_QSA_NEON_H

#include <stddef.h>
#include <stdint.h>

#if !defined(KONT_FORCE_SCALAR_SIMD) && (defined(__aarch64__) || defined(_M_ARM64))
#define KONT_QSA_HAS_NEON 1
#include <arm_neon.h>
#endif

static inline float kont_qwen4_dot_f32_fast(const float *a, const float *b, size_t n) {
    size_t i = 0u;
    float s = 0.0f;
#if defined(KONT_QSA_HAS_NEON)
    if (n >= 16u) {
        float32x4_t acc0 = vdupq_n_f32(0.0f), acc1 = vdupq_n_f32(0.0f);
        float32x4_t acc2 = vdupq_n_f32(0.0f), acc3 = vdupq_n_f32(0.0f);
        for (; i + 16u <= n; i += 16u) {
            acc0 = vfmaq_f32(acc0, vld1q_f32(a + i +  0u), vld1q_f32(b + i +  0u));
            acc1 = vfmaq_f32(acc1, vld1q_f32(a + i +  4u), vld1q_f32(b + i +  4u));
            acc2 = vfmaq_f32(acc2, vld1q_f32(a + i +  8u), vld1q_f32(b + i +  8u));
            acc3 = vfmaq_f32(acc3, vld1q_f32(a + i + 12u), vld1q_f32(b + i + 12u));
        }
        float32x4_t sum = vaddq_f32(vaddq_f32(acc0, acc1), vaddq_f32(acc2, acc3));
        s = vaddvq_f32(sum);
    } else if (n >= 4u) {
        float32x4_t acc = vdupq_n_f32(0.0f);
        for (; i + 4u <= n; i += 4u) {
            acc = vfmaq_f32(acc, vld1q_f32(a + i), vld1q_f32(b + i));
        }
        s = vaddvq_f32(acc);
    }
#endif
    for (; i < n; ++i) s += a[i] * b[i];
    return s;
}

static inline float kont_qwen4_qsa_score_block_fast(const float *q_idx_HxD,
                                                    const float *kg,
                                                    uint32_t n_q_heads,
                                                    uint32_t D) {
    float sc = 0.0f;
    uint32_t h = 0u;
#if defined(KONT_QSA_HAS_NEON)
    const size_t Ds = (size_t)D;
    for (; h + 4u <= n_q_heads; h += 4u) {
        const float *q0 = q_idx_HxD + (size_t)(h + 0u) * Ds;
        const float *q1 = q_idx_HxD + (size_t)(h + 1u) * Ds;
        const float *q2 = q_idx_HxD + (size_t)(h + 2u) * Ds;
        const float *q3 = q_idx_HxD + (size_t)(h + 3u) * Ds;
        float32x4_t a0 = vdupq_n_f32(0.0f), a1 = vdupq_n_f32(0.0f);
        float32x4_t a2 = vdupq_n_f32(0.0f), a3 = vdupq_n_f32(0.0f);
        float32x4_t b0 = vdupq_n_f32(0.0f), b1 = vdupq_n_f32(0.0f);
        float32x4_t b2 = vdupq_n_f32(0.0f), b3 = vdupq_n_f32(0.0f);
        uint32_t d = 0u;
        for (; d + 8u <= D; d += 8u) {
            float32x4_t k0 = vld1q_f32(kg + d + 0u);
            float32x4_t k1 = vld1q_f32(kg + d + 4u);
            a0 = vfmaq_f32(a0, vld1q_f32(q0 + d + 0u), k0);
            b0 = vfmaq_f32(b0, vld1q_f32(q0 + d + 4u), k1);
            a1 = vfmaq_f32(a1, vld1q_f32(q1 + d + 0u), k0);
            b1 = vfmaq_f32(b1, vld1q_f32(q1 + d + 4u), k1);
            a2 = vfmaq_f32(a2, vld1q_f32(q2 + d + 0u), k0);
            b2 = vfmaq_f32(b2, vld1q_f32(q2 + d + 4u), k1);
            a3 = vfmaq_f32(a3, vld1q_f32(q3 + d + 0u), k0);
            b3 = vfmaq_f32(b3, vld1q_f32(q3 + d + 4u), k1);
        }
        float d0 = vaddvq_f32(vaddq_f32(a0, b0));
        float d1 = vaddvq_f32(vaddq_f32(a1, b1));
        float d2 = vaddvq_f32(vaddq_f32(a2, b2));
        float d3 = vaddvq_f32(vaddq_f32(a3, b3));
        for (; d < D; ++d) {
            float kd = kg[d];
            d0 += q0[d] * kd;
            d1 += q1[d] * kd;
            d2 += q2[d] * kd;
            d3 += q3[d] * kd;
        }
        if (d0 > 0.0f) sc += d0;
        if (d1 > 0.0f) sc += d1;
        if (d2 > 0.0f) sc += d2;
        if (d3 > 0.0f) sc += d3;
    }
#endif
    for (; h < n_q_heads; ++h) {
        const float dot = kont_qwen4_dot_f32_fast(q_idx_HxD + (size_t)h * (size_t)D, kg, D);
        if (dot > 0.0f) sc += dot;
    }
    return sc;
}

static inline void kont_qwen4_hc_post_inject_fast(float *h_4H, const float *y_H,
                                                  const float *alpha_4, uint32_t H) {
#if defined(KONT_QSA_HAS_NEON)
    const size_t Hs = (size_t)H;
    float *hc0 = h_4H + 0u * Hs, *hc1 = h_4H + 1u * Hs;
    float *hc2 = h_4H + 2u * Hs, *hc3 = h_4H + 3u * Hs;
    const float32x4_t va0 = vdupq_n_f32(alpha_4[0]), va1 = vdupq_n_f32(alpha_4[1]);
    const float32x4_t va2 = vdupq_n_f32(alpha_4[2]), va3 = vdupq_n_f32(alpha_4[3]);
    uint32_t i = 0u;
    for (; i + 4u <= H; i += 4u) {
        float32x4_t yv = vld1q_f32(y_H + i);
        vst1q_f32(hc0 + i, vfmaq_f32(vld1q_f32(hc0 + i), va0, yv));
        vst1q_f32(hc1 + i, vfmaq_f32(vld1q_f32(hc1 + i), va1, yv));
        vst1q_f32(hc2 + i, vfmaq_f32(vld1q_f32(hc2 + i), va2, yv));
        vst1q_f32(hc3 + i, vfmaq_f32(vld1q_f32(hc3 + i), va3, yv));
    }
    for (; i < H; ++i) {
        float yv = y_H[i];
        hc0[i] += alpha_4[0] * yv;
        hc1[i] += alpha_4[1] * yv;
        hc2[i] += alpha_4[2] * yv;
        hc3[i] += alpha_4[3] * yv;
    }
#else
    for (uint32_t c = 0u; c < 4u; ++c) {
        float *hc = h_4H + (size_t)c * (size_t)H;
        const float ac = alpha_4[c];
        for (uint32_t i = 0u; i < H; ++i) hc[i] += ac * y_H[i];
    }
#endif
}

typedef struct {
    const float *q_idx_HxD;
    const float *k_bars_GxD;
    float       *scores_mid;
    uint32_t     sink_end;
    uint32_t     n_q_heads;
    uint32_t     D;
    float        inv_sd;
} kont_qwen4_qsa_par_ctx_t;

static inline void kont_qwen4_qsa_score_range(const kont_qwen4_qsa_par_ctx_t *ctx,
                                              uint32_t task_lo, uint32_t task_hi) {
    const size_t Ds = (size_t)ctx->D;
    for (uint32_t idx = task_lo; idx < task_hi; ++idx) {
        const uint32_t g = ctx->sink_end + idx;
        const float *kg = ctx->k_bars_GxD + (size_t)g * Ds;
        ctx->scores_mid[idx] =
            kont_qwen4_qsa_score_block_fast(ctx->q_idx_HxD, kg, ctx->n_q_heads, ctx->D) * ctx->inv_sd;
    }
}

#endif /* KONT_QWEN4_QSA_NEON_H */
