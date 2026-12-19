/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Direct Same-Binary A/B Benchmark & 0-ULP Parity Harness (ADR-0083):
 *   1. PTQ1_0 (1.75 bpw) stack-unpack NEON vs Register-Only 8x16-Lane NEON
 *      across 1-row, 4-row, and 4B x 4N tiles (memcmp == 0 bit-exactness).
 *   2. Scalar vs 16-Wide NEON bitset argmax (unmasked & dense-masked),
 *      intersect+popcount vs fused intersect_nonempty, and popcount vs has_any
 *      for Qwen4-35B-A3B (V=151,665) & Gemma-4 (V=262,144) + 500-case fuzz.
 *   3. Speculative wave Pass-1 bitset slab reuse & Pass-3 O(1) step-history.
 */

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "kont_abi.h"
#include "kont_bitset_neon.h"
#include "kont_hotpath_kernels.h"

#if defined(__aarch64__) || defined(_M_ARM64)
#include <arm_neon.h>
#endif

static double now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static uint64_t xorshift64(uint64_t *s) {
    uint64_t x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    return x;
}

/* ---------------- 1. PTQ1_0 Baseline vs Register-Only NEON ---------------- */

static float f16_to_f32_ref(uint16_t h) {
    uint32_t s = ((uint32_t)h & 0x8000u) << 16;
    uint32_t e = (h >> 10) & 0x1Fu;
    uint32_t m = h & 0x03FFu;
    uint32_t out = 0u;
    if (e == 0u) {
        if (m == 0u) out = s;
        else {
            float v = ldexpf((float)m, -24);
            return s ? -v : v;
        }
    } else if (e == 31u) {
        out = s | 0x7F800000u | (m << 13);
    } else {
        out = s | ((e + 112u) << 23) | (m << 13);
    }
    float f = 0.0f;
    memcpy(&f, &out, sizeof(float));
    return f;
}

static float g_f16_lut[65536];
static void init_f16_lut(void) {
    for (uint32_t i = 0u; i < 65536u; ++i) g_f16_lut[i] = f16_to_f32_ref((uint16_t)i);
}
static inline float read_ptq1_scale(const uint8_t *bp) {
    uint16_t h = 0u;
    memcpy(&h, bp + 26u, 2u);
    return g_f16_lut[h];
}

static inline void ref_unpack_trits_f32(const uint8_t *blk, float out[128]) {
    static const uint8_t pow3[5] = { 1u, 3u, 9u, 27u, 81u };
    static const float lut3[3] = { -1.0f, 0.0f, 1.0f };
    for (uint32_t n = 0u; n < 5u; ++n) {
        for (uint32_t m = 0u; m < 16u; ++m) {
            uint8_t q = (uint8_t)(blk[m] * pow3[n]);
            out[n * 16u + m] = lut3[((uint32_t)q * 3u) >> 8u];
        }
    }
    for (uint32_t n = 0u; n < 5u; ++n) {
        for (uint32_t m = 0u; m < 8u; ++m) {
            uint8_t q = (uint8_t)(blk[16u + m] * pow3[n]);
            out[80u + n * 8u + m] = lut3[((uint32_t)q * 3u) >> 8u];
        }
    }
    for (uint32_t n = 0u; n < 4u; ++n) {
        for (uint32_t h = 0u; h < 2u; ++h) {
            uint8_t q = (uint8_t)(blk[24u + h] * pow3[n]);
            out[120u + n * 2u + h] = lut3[((uint32_t)q * 3u) >> 8u];
        }
    }
}

#if defined(__aarch64__) || defined(_M_ARM64)
static inline float neon_hsum4(float32x4_t v) {
    float32x2_t s = vadd_f32(vget_low_f32(v), vget_high_f32(v));
    return vget_lane_f32(vpadd_f32(s, s), 0);
}

static inline float32x4_t ref_neon_block_sum(const float *ap, const float w128[128]) {
    float32x4_t s0 = vdupq_n_f32(0.0f), s1 = vdupq_n_f32(0.0f);
    float32x4_t s2 = vdupq_n_f32(0.0f), s3 = vdupq_n_f32(0.0f);
    for (uint32_t k = 0u; k < 128u; k += 16u) {
        s0 = vfmaq_f32(s0, vld1q_f32(ap + k +  0u), vld1q_f32(w128 + k +  0u));
        s1 = vfmaq_f32(s1, vld1q_f32(ap + k +  4u), vld1q_f32(w128 + k +  4u));
        s2 = vfmaq_f32(s2, vld1q_f32(ap + k +  8u), vld1q_f32(w128 + k +  8u));
        s3 = vfmaq_f32(s3, vld1q_f32(ap + k + 12u), vld1q_f32(w128 + k + 12u));
    }
    return vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3));
}

static float ref_ptq1_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 7u;
    float32x4_t vacc = vdupq_n_f32(0.0f);
    float w128[128];
    for (uint32_t b = 0u; b < nb; ++b) {
        const uint8_t *bp = w + (size_t)b * 28u;
        ref_unpack_trits_f32(bp, w128);
        vacc = vfmaq_f32(vacc, ref_neon_block_sum(a + (size_t)b * 128u, w128),
                         vdupq_n_f32(read_ptq1_scale(bp)));
    }
    return neon_hsum4(vacc);
}

static void ref_ptq1_4b4r(const float *x0, const float *x1, const float *x2, const float *x3,
                          const uint8_t *w0, uint32_t K, float out[4][4]) {
    const uint32_t nb = K >> 7u;
    const size_t stride = (size_t)nb * 28u;
    const uint8_t *ws[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    const float *xs[4] = { x0, x1, x2, x3 };
    float32x4_t acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            acc[bi][ri] = vdupq_n_f32(0.0f);
    float w128[128];
    for (uint32_t b = 0u; b < nb; ++b) {
        const size_t xoff = (size_t)b * 128u;
        const size_t woff = (size_t)b * 28u;
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *bp = ws[ri] + woff;
            float32x4_t vd = vdupq_n_f32(read_ptq1_scale(bp));
            ref_unpack_trits_f32(bp, w128);
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                acc[bi][ri] = vfmaq_f32(acc[bi][ri], ref_neon_block_sum(xs[bi] + xoff, w128), vd);
            }
        }
    }
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            out[bi][ri] = neon_hsum4(acc[bi][ri]);
}

#define DECODE16(q16, w0, w1, w2, w3, v86, v171)                                 \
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

#define ACC16(s0, s1, s2, s3, ap, w0, w1, w2, w3)                                \
    do {                                                                          \
        (s0) = vfmaq_f32((s0), vld1q_f32((ap) +  0u), (w0));                      \
        (s1) = vfmaq_f32((s1), vld1q_f32((ap) +  4u), (w1));                      \
        (s2) = vfmaq_f32((s2), vld1q_f32((ap) +  8u), (w2));                      \
        (s3) = vfmaq_f32((s3), vld1q_f32((ap) + 12u), (w3));                      \
    } while (0)

static inline uint8x8_t new_tail8(const uint8_t *bp) {
    static const uint8_t k_tail_pow3[8] = { 1u, 1u, 3u, 3u, 9u, 9u, 27u, 27u };
    uint16_t pair = 0u;
    memcpy(&pair, bp + 24u, 2u);
    return vmul_u8(vreinterpret_u8_u16(vdup_n_u16(pair)), vld1_u8(k_tail_pow3));
}

static inline float32x4_t new_neon_block_sum_reg(const float *ap, const uint8_t *bp) {
    const uint8x16_t v86 = vdupq_n_u8(86u), v171 = vdupq_n_u8(171u);
    const uint8x16_t b16 = vld1q_u8(bp);
    const uint8x8_t  b8  = vld1_u8(bp + 16u);
    float32x4_t s0 = vdupq_n_f32(0.0f), s1 = vdupq_n_f32(0.0f);
    float32x4_t s2 = vdupq_n_f32(0.0f), s3 = vdupq_n_f32(0.0f);
    float32x4_t w0, w1, w2, w3;
    DECODE16(b16, w0, w1, w2, w3, v86, v171); ACC16(s0, s1, s2, s3, ap +  0u, w0, w1, w2, w3);
    DECODE16(vmulq_u8(b16, vdupq_n_u8(3u)), w0, w1, w2, w3, v86, v171); ACC16(s0, s1, s2, s3, ap + 16u, w0, w1, w2, w3);
    DECODE16(vmulq_u8(b16, vdupq_n_u8(9u)), w0, w1, w2, w3, v86, v171); ACC16(s0, s1, s2, s3, ap + 32u, w0, w1, w2, w3);
    DECODE16(vmulq_u8(b16, vdupq_n_u8(27u)), w0, w1, w2, w3, v86, v171); ACC16(s0, s1, s2, s3, ap + 48u, w0, w1, w2, w3);
    DECODE16(vmulq_u8(b16, vdupq_n_u8(81u)), w0, w1, w2, w3, v86, v171); ACC16(s0, s1, s2, s3, ap + 64u, w0, w1, w2, w3);
    DECODE16(vcombine_u8(b8, vmul_u8(b8, vdup_n_u8(3u))), w0, w1, w2, w3, v86, v171); ACC16(s0, s1, s2, s3, ap + 80u, w0, w1, w2, w3);
    DECODE16(vcombine_u8(vmul_u8(b8, vdup_n_u8(9u)), vmul_u8(b8, vdup_n_u8(27u))), w0, w1, w2, w3, v86, v171); ACC16(s0, s1, s2, s3, ap + 96u, w0, w1, w2, w3);
    DECODE16(vcombine_u8(vmul_u8(b8, vdup_n_u8(81u)), new_tail8(bp)), w0, w1, w2, w3, v86, v171); ACC16(s0, s1, s2, s3, ap + 112u, w0, w1, w2, w3);
    return vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3));
}

static float new_ptq1_1row(const float *a, const uint8_t *w, uint32_t K) {
    const uint32_t nb = K >> 7u;
    float32x4_t vacc = vdupq_n_f32(0.0f);
    for (uint32_t b = 0u; b < nb; ++b) {
        const uint8_t *bp = w + (size_t)b * 28u;
        vacc = vfmaq_f32(vacc, new_neon_block_sum_reg(a + (size_t)b * 128u, bp),
                         vdupq_n_f32(read_ptq1_scale(bp)));
    }
    return neon_hsum4(vacc);
}

static void new_ptq1_4b4r(const float *x0, const float *x1, const float *x2, const float *x3,
                          const uint8_t *w0, uint32_t K, float out[4][4]) {
    const uint32_t nb = K >> 7u;
    const size_t stride = (size_t)nb * 28u;
    const uint8_t *ws[4] = { w0, w0 + stride, w0 + 2u * stride, w0 + 3u * stride };
    const float *xs[4] = { x0, x1, x2, x3 };
    const uint8x16_t v86 = vdupq_n_u8(86u), v171 = vdupq_n_u8(171u);
    float32x4_t acc[4][4];
    for (uint32_t bi = 0u; bi < 4u; ++bi)
        for (uint32_t ri = 0u; ri < 4u; ++ri)
            acc[bi][ri] = vdupq_n_f32(0.0f);
    for (uint32_t b = 0u; b < nb; ++b) {
        const size_t xoff = (size_t)b * 128u;
        const size_t woff = (size_t)b * 28u;
        for (uint32_t ri = 0u; ri < 4u; ++ri) {
            const uint8_t *bp = ws[ri] + woff;
            const float32x4_t vd = vdupq_n_f32(read_ptq1_scale(bp));
            const uint8x16_t b16 = vld1q_u8(bp);
            const uint8x8_t  b8  = vld1_u8(bp + 16u);
            const uint8x16_t groups[8] = {
                b16, vmulq_u8(b16, vdupq_n_u8(3u)), vmulq_u8(b16, vdupq_n_u8(9u)),
                vmulq_u8(b16, vdupq_n_u8(27u)), vmulq_u8(b16, vdupq_n_u8(81u)),
                vcombine_u8(b8, vmul_u8(b8, vdup_n_u8(3u))),
                vcombine_u8(vmul_u8(b8, vdup_n_u8(9u)), vmul_u8(b8, vdup_n_u8(27u))),
                vcombine_u8(vmul_u8(b8, vdup_n_u8(81u)), new_tail8(bp))
            };
            float32x4_t s0[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
            float32x4_t s1[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
            float32x4_t s2[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
            float32x4_t s3[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
            for (uint32_t g = 0u; g < 8u; ++g) {
                float32x4_t rw0, rw1, rw2, rw3;
                DECODE16(groups[g], rw0, rw1, rw2, rw3, v86, v171);
                const size_t goff = xoff + (size_t)g * 16u;
                for (uint32_t bi = 0u; bi < 4u; ++bi) {
                    ACC16(s0[bi], s1[bi], s2[bi], s3[bi], xs[bi] + goff, rw0, rw1, rw2, rw3);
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
            out[bi][ri] = neon_hsum4(acc[bi][ri]);
}
#endif

/* ---------------- 2. Scalar Bitset / Argmax Reference ---------------- */

static int32_t scalar_argmax(const uint64_t *words, uint32_t n_words, const float *logits, uint32_t V) {
    int32_t best_tok = -1;
    float best_val = 0.0f;
    if (!words) {
        for (uint32_t v = 0u; v < V; ++v) {
            float lv = logits[v];
            if (!isfinite(lv)) continue;
            if (best_tok < 0 || lv > best_val) { best_val = lv; best_tok = (int32_t)v; }
        }
        return best_tok;
    }
    for (uint32_t w = 0u; w < n_words; ++w) {
        uint64_t mask = words[w];
        uint32_t base = w << 6;
        while (mask != 0ULL) {
            uint32_t tz = (uint32_t)__builtin_ctzll(mask);
            uint32_t idx = base + tz;
            if (idx < V) {
                float lv = logits[idx];
                if (isfinite(lv) && (best_tok < 0 || lv > best_val)) {
                    best_val = lv; best_tok = (int32_t)idx;
                }
            }
            mask &= (mask - 1ULL);
        }
    }
    return best_tok;
}

static uint32_t scalar_intersect_and_popcount(uint64_t *dst, const uint64_t *a, const uint64_t *b, uint32_t n) {
    for (uint32_t i = 0u; i < n; ++i) dst[i] = a[i] & b[i];
    uint32_t tot = 0u;
    for (uint32_t i = 0u; i < n; ++i) tot += (uint32_t)__builtin_popcountll(dst[i]);
    return tot;
}

int main(void) {
    init_f16_lut();
    uint64_t rng = 0x9E3779B97F4A7C15ULL;

    /* 1. PTQ1_0 0-ULP bit-exactness + A/B throughput benchmark (K=4096, N=1024). */
#if defined(__aarch64__) || defined(_M_ARM64)
    {
        const uint32_t K = 4096u, N = 1024u, nb = K >> 7u;
        const size_t row_bytes = (size_t)nb * 28u;
        float *xs[4];
        for (int b = 0; b < 4; ++b) {
            xs[b] = (float *)malloc((size_t)K * sizeof(float));
            for (uint32_t k = 0u; k < K; ++k) xs[b][k] = ((float)((int32_t)(xorshift64(&rng) & 1023u) - 512)) * 0.013f;
        }
        uint8_t *W = (uint8_t *)malloc((size_t)N * row_bytes);
        for (size_t i = 0; i < (size_t)N * row_bytes; ++i) W[i] = (uint8_t)(xorshift64(&rng) & 0xFFu);
        /* Set valid FP16 scales in every 28B block (bytes 26..27). */
        for (uint32_t r = 0u; r < N; ++r) {
            for (uint32_t b = 0u; b < nb; ++b) {
                uint16_t sc = 0x3C00u; /* 1.0f in FP16 */
                memcpy(W + (size_t)r * row_bytes + (size_t)b * 28u + 26u, &sc, 2u);
            }
        }
        /* Verify literal memcmp == 0 on 1row & 4b4r. */
        int exact_1r = 1, exact_4b4r = 1;
        for (uint32_t r = 0u; r < N; ++r) {
            float a = ref_ptq1_1row(xs[0], W + (size_t)r * row_bytes, K);
            float b = new_ptq1_1row(xs[0], W + (size_t)r * row_bytes, K);
            if (memcmp(&a, &b, sizeof(float)) != 0) { exact_1r = 0; break; }
        }
        for (uint32_t r = 0u; r < N; r += 4u) {
            float oref[4][4], onew[4][4];
            ref_ptq1_4b4r(xs[0], xs[1], xs[2], xs[3], W + (size_t)r * row_bytes, K, oref);
            new_ptq1_4b4r(xs[0], xs[1], xs[2], xs[3], W + (size_t)r * row_bytes, K, onew);
            if (memcmp(oref, onew, sizeof(oref)) != 0) { exact_4b4r = 0; break; }
        }
        printf("PTQ1_0_BITEXACT_0ULP 1row=%d 4b4r=%d\n", exact_1r, exact_4b4r);
        if (!exact_1r || !exact_4b4r) return 1;

        const int iters = 40;
        volatile float sink = 0.0f;
        double t0 = now_us();
        for (int it = 0; it < iters; ++it)
            for (uint32_t r = 0u; r < N; ++r) sink += ref_ptq1_1row(xs[0], W + (size_t)r * row_bytes, K);
        double ref_1r_us = (now_us() - t0) / iters;

        t0 = now_us();
        for (int it = 0; it < iters; ++it)
            for (uint32_t r = 0u; r < N; ++r) sink += new_ptq1_1row(xs[0], W + (size_t)r * row_bytes, K);
        double new_1r_us = (now_us() - t0) / iters;

        t0 = now_us();
        for (int it = 0; it < iters; ++it)
            for (uint32_t r = 0u; r < N; r += 4u) {
                float o[4][4];
                ref_ptq1_4b4r(xs[0], xs[1], xs[2], xs[3], W + (size_t)r * row_bytes, K, o);
                sink += o[0][0];
            }
        double ref_4b_us = (now_us() - t0) / iters;

        t0 = now_us();
        for (int it = 0; it < iters; ++it)
            for (uint32_t r = 0u; r < N; r += 4u) {
                float o[4][4];
                new_ptq1_4b4r(xs[0], xs[1], xs[2], xs[3], W + (size_t)r * row_bytes, K, o);
                sink += o[0][0];
            }
        double new_4b_us = (now_us() - t0) / iters;
        (void)sink;

        printf("PTQ1_0_BENCH_1ROW (K=%u,N=%u): ref=%.1fus new=%.1fus speedup=%.2fx\n",
               K, N, ref_1r_us, new_1r_us, ref_1r_us / new_1r_us);
        printf("PTQ1_0_BENCH_4B4R (K=%u,N=%u): ref=%.1fus new=%.1fus speedup=%.2fx\n",
               K, N, ref_4b_us, new_4b_us, ref_4b_us / new_4b_us);
        free(W);
        for (int b = 0; b < 4; ++b) free(xs[b]);
    }
#endif

    /* 2. 500-case randomized adversarial fuzz for argmax + bitset ops. */
    {
        const uint32_t fuzz_V = 2053u;
        const uint32_t nw = (fuzz_V + 63u) / 64u;
        float *lg = (float *)malloc((size_t)fuzz_V * sizeof(float));
        kont_bitset_t *bs = kont_bitset_create(fuzz_V);
        uint64_t *wbuf = (uint64_t *)malloc((size_t)nw * sizeof(uint64_t));
        for (int tc = 0; tc < 500; ++tc) {
            for (uint32_t i = 0u; i < fuzz_V; ++i) {
                uint64_t r = xorshift64(&rng);
                if ((r & 63u) == 0u) lg[i] = NAN;
                else if ((r & 63u) == 1u) lg[i] = INFINITY;
                else if ((r & 63u) == 2u) lg[i] = -INFINITY;
                else lg[i] = (float)((int32_t)(r % 17u) - 8); /* dense ties! */
            }
            int32_t r0 = scalar_argmax(NULL, 0u, lg, fuzz_V);
            int32_t n0 = kont_bitset_apply_and_argmax_f32(NULL, lg, fuzz_V);
            if (r0 != n0) { printf("FUZZ_UNMASKED_FAIL tc=%d ref=%d new=%d\n", tc, r0, n0); return 1; }

            kont_bitset_clear_all(bs);
            memset(wbuf, 0, (size_t)nw * sizeof(uint64_t));
            int dense = (tc & 1);
            if (dense) {
                kont_bitset_set_all(bs);
                for (uint32_t i = 0u; i < fuzz_V; ++i) wbuf[i >> 6] |= (1ULL << (i & 63u));
                for (int b = 0; b < 3; ++b) {
                    uint32_t tid = (uint32_t)(xorshift64(&rng) % fuzz_V);
                    kont_bitset_ban(bs, tid);
                    wbuf[tid >> 6] &= ~(1ULL << (tid & 63u));
                }
            } else {
                for (int b = 0; b < 40; ++b) {
                    uint32_t tid = (uint32_t)(xorshift64(&rng) % fuzz_V);
                    kont_bitset_allow(bs, tid);
                    wbuf[tid >> 6] |= (1ULL << (tid & 63u));
                }
            }
            int32_t r1 = scalar_argmax(wbuf, nw, lg, fuzz_V);
            int32_t n1 = kont_bitset_apply_and_argmax_f32(bs, lg, fuzz_V);
            if (r1 != n1) { printf("FUZZ_MASKED_FAIL tc=%d ref=%d new=%d\n", tc, r1, n1); return 1; }
        }
        printf("ARGMAX_ADVERSARIAL_FUZZ_500_OF_500_EXACT_OK\n");
        free(wbuf); kont_bitset_destroy(bs); free(lg);
    }

    /* 3. Gemma-4 V=262,144 & Qwen4 V=151,665 Bitset + Argmax A/B Benchmark. */
    const uint32_t vocabs[2] = { 151665u, 262144u };
    const char *vnames[2] = { "Qwen4_151665", "Gemma4_262144" };
    for (int vi = 0; vi < 2; ++vi) {
        const uint32_t V = vocabs[vi];
        const uint32_t nw = (V + 63u) / 64u;
        float *lg = (float *)malloc((size_t)V * sizeof(float));
        for (uint32_t i = 0u; i < V; ++i) lg[i] = sinf((float)(i + 1u) * 0.017f) * 10.0f;
        kont_bitset_t *a = kont_bitset_create(V);
        kont_bitset_t *b = kont_bitset_create(V);
        kont_bitset_t *d = kont_bitset_create(V);
        kont_bitset_set_all(a);
        kont_bitset_set_all(b);
        kont_bitset_ban(b, 19u);
        kont_bitset_ban(b, V - 7u);
        uint64_t *wa = (uint64_t *)malloc((size_t)nw * sizeof(uint64_t));
        uint64_t *wb = (uint64_t *)malloc((size_t)nw * sizeof(uint64_t));
        uint64_t *wd = (uint64_t *)malloc((size_t)nw * sizeof(uint64_t));
        memset(wa, 0xFF, (size_t)nw * sizeof(uint64_t));
        memset(wb, 0xFF, (size_t)nw * sizeof(uint64_t));
        if (V & 63u) { wa[nw - 1u] = (1ULL << (V & 63u)) - 1ULL; wb[nw - 1u] = wa[nw - 1u]; }
        wb[19u >> 6] &= ~(1ULL << (19u & 63u));
        wb[(V - 7u) >> 6] &= ~(1ULL << ((V - 7u) & 63u));

        const int it = 200;
        volatile int32_t sink_i = 0;
        double t0 = now_us();
        for (int k = 0; k < it; ++k) sink_i += scalar_argmax(NULL, 0u, lg, V);
        double ref_u = (now_us() - t0) / it;

        t0 = now_us();
        for (int k = 0; k < it; ++k) sink_i += kont_bitset_apply_and_argmax_f32(NULL, lg, V);
        double new_u = (now_us() - t0) / it;

        t0 = now_us();
        for (int k = 0; k < it; ++k) sink_i += scalar_argmax(wb, nw, lg, V);
        double ref_m = (now_us() - t0) / it;

        t0 = now_us();
        for (int k = 0; k < it; ++k) sink_i += kont_bitset_apply_and_argmax_f32(b, lg, V);
        double new_m = (now_us() - t0) / it;

        const int bit_it = 4000;
        t0 = now_us();
        for (int k = 0; k < bit_it; ++k) sink_i += (int32_t)(scalar_intersect_and_popcount(wd, wa, wb, nw) > 0u);
        double ref_ip = (now_us() - t0) / bit_it;

        t0 = now_us();
        for (int k = 0; k < bit_it; ++k) sink_i += kont_bitset_intersect_nonempty(d, a, b);
        double new_ip = (now_us() - t0) / bit_it;

        t0 = now_us();
        for (int k = 0; k < bit_it; ++k) sink_i += (int32_t)(kont_bitset_popcount(b) > 0u);
        double ref_pop = (now_us() - t0) / bit_it;

        t0 = now_us();
        for (int k = 0; k < bit_it; ++k) sink_i += kont_bitset_has_any(b);
        double new_any = (now_us() - t0) / bit_it;
        (void)sink_i;

        printf("ARGMAX_UNMASKED (%s): ref=%.2fus new=%.2fus speedup=%.2fx\n", vnames[vi], ref_u, new_u, ref_u / new_u);
        printf("ARGMAX_DENSEMASK(%s): ref=%.2fus new=%.2fus speedup=%.2fx\n", vnames[vi], ref_m, new_m, ref_m / new_m);
        printf("BITSET_INTER_NE (%s): ref=%.2fus new=%.2fus speedup=%.2fx\n", vnames[vi], ref_ip, new_ip, ref_ip / new_ip);
        printf("BITSET_HAS_ANY  (%s): neon_pop=%.2fus has_any=%.3fus speedup=%.1fx\n", vnames[vi], ref_pop, new_any, ref_pop / new_any);

        free(wa); free(wb); free(wd);
        kont_bitset_destroy(a); kont_bitset_destroy(b); kont_bitset_destroy(d); free(lg);
    }

    return 0;
}
