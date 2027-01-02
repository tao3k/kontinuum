/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Same-Process A/B Benchmark & 0-ULP Bit-Exactness Verifier (`ADR-0088`):
 *   1. Exhaustive 65,536-pattern IEEE-754 FP16 hardware scale decode parity
 *   2. K-Tiled 4-Batch x 4-Row Q4_0 GEMM (Qwen4 H=2048, Gemma-4 H=3840/5376)
 *   3. K-Tiled 4-Batch x 4-Row Q8_0 GEMM (Qwen4 & Gemma-4 LM Head / MoE)
 *   4. 16-Column Cache-Line-Tiled (64B) 4-Pipe NEON Gated DeltaNet Recurrence
 *      (Qwen4-35B-A3B 128x128 head state, 32-head layer sweep)
 *   5. Live substrate `kont_verify_cpu_simd_q4_parity` (Qwen4 & Gemma-4 dims)
 */

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "kont_abi.h"
#include "kont_gemm_4b4r_neon.h"

#if defined(__aarch64__) || defined(_M_ARM64)
#include <arm_neon.h>
#endif

static double now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static int cmp_double(const void *a, const void *b) {
    double da = *(const double *)a, db = *(const double *)b;
    return (da < db) ? -1 : (da > db ? 1 : 0);
}

static double median_us(double *samples, int n) {
    qsort(samples, (size_t)n, sizeof(double), cmp_double);
    return samples[n / 2];
}

static float g_bench_f16_lut[65536];

static float bench_f16_to_f32_sw(uint16_t h) {
    uint32_t s = ((uint32_t)(h & 0x8000u)) << 16;
    uint32_t e = (h >> 10) & 0x1Fu;
    uint32_t m = h & 0x03FFu;
    uint32_t f = 0u;
    if (e == 0u) {
        if (m == 0u) {
            f = s;
        } else {
            e = 127u - 14u;
            while ((m & 0x0400u) == 0u) { m <<= 1; e--; }
            m &= 0x03FFu;
            f = s | (e << 23) | (m << 13);
        }
    } else if (e == 31u) {
        f = s | 0x7F800000u | (m << 13);
    } else {
        f = s | ((e + (127u - 15u)) << 23) | (m << 13);
    }
    float out = 0.0f;
    memcpy(&out, &f, sizeof(out));
    return out;
}

static uint16_t bench_f32_to_f16_sw(float x) {
    uint32_t u = 0u;
    memcpy(&u, &x, sizeof(u));
    uint16_t s = (uint16_t)((u >> 16) & 0x8000u);
    int32_t e = (int32_t)((u >> 23) & 0xFFu) - 127 + 15;
    uint32_t m = u & 0x007FFFFFu;
    if (e <= 0) return s;
    if (e >= 31) return (uint16_t)(s | 0x7C00u);
    return (uint16_t)(s | ((uint16_t)e << 10) | (uint16_t)(m >> 13));
}

/* Pre-ADR-0088 baseline: 4-row Q4_0 repeated B times using 256 KB LUT */
static __attribute__((noinline)) void bench_q4_baseline_gemm(
    float *y, const float *x, const uint8_t *w_q4, size_t qs_off,
    uint32_t B, uint32_t N, uint32_t K) {
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 16u;
#if defined(__aarch64__) || defined(_M_ARM64)
    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    const int8x16_t  v8     = vdupq_n_s8(8);
    for (uint32_t r = 0u; r + 4u <= N; r += 4u) {
        const uint8_t  *qs0 = w_q4 + (size_t)r * stride;
        const uint8_t  *qs1 = qs0 + stride, *qs2 = qs1 + stride, *qs3 = qs2 + stride;
        const uint16_t *sc0 = (const uint16_t *)(w_q4 + qs_off) + (size_t)r * nb;
        const uint16_t *sc1 = sc0 + nb, *sc2 = sc1 + nb, *sc3 = sc2 + nb;
        for (uint32_t b = 0u; b < B; ++b) {
            const float *a = x + (size_t)b * K;
            float32x4_t acc0 = vdupq_n_f32(0.0f), acc1 = vdupq_n_f32(0.0f);
            float32x4_t acc2 = vdupq_n_f32(0.0f), acc3 = vdupq_n_f32(0.0f);
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                const float *ap = a + (size_t)blk * 32u;
                float32x4x2_t a0 = vld2q_f32(ap + 0u),  a1 = vld2q_f32(ap + 8u);
                float32x4x2_t a2 = vld2q_f32(ap + 16u), a3 = vld2q_f32(ap + 24u);
                const uint8_t *qptrs[4] = { qs0 + (size_t)blk * 16u, qs1 + (size_t)blk * 16u,
                                            qs2 + (size_t)blk * 16u, qs3 + (size_t)blk * 16u };
                const float ds[4] = { g_bench_f16_lut[sc0[blk]], g_bench_f16_lut[sc1[blk]],
                                      g_bench_f16_lut[sc2[blk]], g_bench_f16_lut[sc3[blk]] };
                float32x4_t *accs[4] = { &acc0, &acc1, &acc2, &acc3 };
                for (uint32_t ri = 0u; ri < 4u; ++ri) {
                    uint8x16_t raw = vld1q_u8(qptrs[ri]);
                    int8x16_t lo = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(raw, mask0f)), v8);
                    int8x16_t hi = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(raw, 4)), v8);
                    int16x8_t lo0 = vmovl_s8(vget_low_s8(lo)), lo1 = vmovl_high_s8(lo);
                    int16x8_t hi0 = vmovl_s8(vget_low_s8(hi)), hi1 = vmovl_high_s8(hi);
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(a0.val[0], vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo0)))),
                                               a0.val[1], vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi0))));
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(a1.val[0], vcvtq_f32_s32(vmovl_high_s16(lo0))),
                                               a1.val[1], vcvtq_f32_s32(vmovl_high_s16(hi0)));
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(a2.val[0], vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo1)))),
                                               a2.val[1], vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi1))));
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(a3.val[0], vcvtq_f32_s32(vmovl_high_s16(lo1))),
                                               a3.val[1], vcvtq_f32_s32(vmovl_high_s16(hi1)));
                    *accs[ri] = vfmaq_f32(*accs[ri], vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), vdupq_n_f32(ds[ri]));
                }
            }
            float *yb = y + (size_t)b * N + r;
            yb[0] = kont_gemm4b4r_hsum_f32x4(acc0); yb[1] = kont_gemm4b4r_hsum_f32x4(acc1);
            yb[2] = kont_gemm4b4r_hsum_f32x4(acc2); yb[3] = kont_gemm4b4r_hsum_f32x4(acc3);
        }
    }
#else
    (void)y; (void)x; (void)w_q4; (void)qs_off; (void)B; (void)N; (void)K; (void)nb; (void)stride;
#endif
}

static __attribute__((noinline)) void bench_q4_adr0088_gemm(
    float *y, const float *x, const uint8_t *w_q4, size_t qs_off,
    uint32_t B, uint32_t N, uint32_t K) {
    uint32_t r = 0u;
    for (; r + KONT_GEMM_4B4R_R_PANEL <= N; r += KONT_GEMM_4B4R_R_PANEL) {
        for (uint32_t b = 0u; b + 4u <= B; b += 4u) {
            kont_dot_q4_4b32r_simd(x + (size_t)(b + 0u) * K, x + (size_t)(b + 1u) * K,
                                   x + (size_t)(b + 2u) * K, x + (size_t)(b + 3u) * K,
                                   w_q4, qs_off, r, K,
                                   y + (size_t)(b + 0u) * N + r, y + (size_t)(b + 1u) * N + r,
                                   y + (size_t)(b + 2u) * N + r, y + (size_t)(b + 3u) * N + r,
                                   g_bench_f16_lut);
        }
    }
    for (; r + 4u <= N; r += 4u) {
        for (uint32_t b = 0u; b + 4u <= B; b += 4u) {
            float out4[4][4];
            kont_dot_q4_4b4r_simd(x + (size_t)(b + 0u) * K, x + (size_t)(b + 1u) * K,
                                  x + (size_t)(b + 2u) * K, x + (size_t)(b + 3u) * K,
                                  w_q4, qs_off, r, K, out4, g_bench_f16_lut);
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                float *yb = y + (size_t)(b + bi) * N + r;
                yb[0] = out4[bi][0]; yb[1] = out4[bi][1];
                yb[2] = out4[bi][2]; yb[3] = out4[bi][3];
            }
        }
    }
}

/* Pre-ADR-0088 baseline: 4-row Q8_0 repeated B times using 256 KB LUT */
static __attribute__((noinline)) void bench_q8_baseline_gemm(
    float *y, const float *x, const uint8_t *w_q8,
    uint32_t B, uint32_t N, uint32_t K) {
    const uint32_t nb = K >> 5u;
    const size_t stride = (size_t)nb * 34u;
#if defined(__aarch64__) || defined(_M_ARM64)
    for (uint32_t r = 0u; r + 4u <= N; r += 4u) {
        const uint8_t *w0 = w_q8 + (size_t)r * stride;
        const uint8_t *w1 = w0 + stride, *w2 = w1 + stride, *w3 = w2 + stride;
        for (uint32_t b = 0u; b < B; ++b) {
            const float *a = x + (size_t)b * K;
            float32x4_t c0 = vdupq_n_f32(0.0f), c1 = vdupq_n_f32(0.0f);
            float32x4_t c2 = vdupq_n_f32(0.0f), c3 = vdupq_n_f32(0.0f);
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                const float *ap = a + (size_t)blk * 32u;
                float32x4_t a0 = vld1q_f32(ap + 0u),  a1 = vld1q_f32(ap + 4u);
                float32x4_t a2 = vld1q_f32(ap + 8u),  a3 = vld1q_f32(ap + 12u);
                float32x4_t a4 = vld1q_f32(ap + 16u), a5 = vld1q_f32(ap + 20u);
                float32x4_t a6 = vld1q_f32(ap + 24u), a7 = vld1q_f32(ap + 28u);
                const uint8_t *ws[4] = { w0 + (size_t)blk * 34u, w1 + (size_t)blk * 34u,
                                         w2 + (size_t)blk * 34u, w3 + (size_t)blk * 34u };
                float32x4_t *cs[4] = { &c0, &c1, &c2, &c3 };
                for (uint32_t ri = 0u; ri < 4u; ++ri) {
                    uint16_t db = 0u; memcpy(&db, ws[ri], 2u);
                    float d = g_bench_f16_lut[db];
                    const int8_t *qp = (const int8_t *)(ws[ri] + 2u);
                    int8x16_t q0 = vld1q_s8(qp), q1 = vld1q_s8(qp + 16u);
                    int16x8_t q0l = vmovl_s8(vget_low_s8(q0)), q0h = vmovl_high_s8(q0);
                    int16x8_t q1l = vmovl_s8(vget_low_s8(q1)), q1h = vmovl_high_s8(q1);
                    float32x4_t s0 = vfmaq_f32(vmulq_f32(a0, vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0l)))),
                                               a1, vcvtq_f32_s32(vmovl_high_s16(q0l)));
                    float32x4_t s1 = vfmaq_f32(vmulq_f32(a2, vcvtq_f32_s32(vmovl_s16(vget_low_s16(q0h)))),
                                               a3, vcvtq_f32_s32(vmovl_high_s16(q0h)));
                    float32x4_t s2 = vfmaq_f32(vmulq_f32(a4, vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1l)))),
                                               a5, vcvtq_f32_s32(vmovl_high_s16(q1l)));
                    float32x4_t s3 = vfmaq_f32(vmulq_f32(a6, vcvtq_f32_s32(vmovl_s16(vget_low_s16(q1h)))),
                                               a7, vcvtq_f32_s32(vmovl_high_s16(q1h)));
                    *cs[ri] = vfmaq_f32(*cs[ri], vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)), vdupq_n_f32(d));
                }
            }
            float *yb = y + (size_t)b * N + r;
            yb[0] = kont_gemm4b4r_hsum_f32x4(c0); yb[1] = kont_gemm4b4r_hsum_f32x4(c1);
            yb[2] = kont_gemm4b4r_hsum_f32x4(c2); yb[3] = kont_gemm4b4r_hsum_f32x4(c3);
        }
    }
#else
    (void)y; (void)x; (void)w_q8; (void)B; (void)N; (void)K; (void)nb; (void)stride;
#endif
}

static __attribute__((noinline)) void bench_q8_adr0088_gemm(
    float *y, const float *x, const uint8_t *w_q8,
    uint32_t B, uint32_t N, uint32_t K) {
    const size_t stride = (size_t)(K >> 5u) * 34u;
    for (uint32_t r = 0u; r + 4u <= N; r += 4u) {
        const uint8_t *wr = w_q8 + (size_t)r * stride;
        for (uint32_t b = 0u; b + 4u <= B; b += 4u) {
            float out4[4][4];
            kont_dot_q8_4b4r_simd(x + (size_t)(b + 0u) * K, x + (size_t)(b + 1u) * K,
                                  x + (size_t)(b + 2u) * K, x + (size_t)(b + 3u) * K,
                                  wr, K, out4, g_bench_f16_lut);
            for (uint32_t bi = 0u; bi < 4u; ++bi) {
                float *yb = y + (size_t)(b + bi) * N + r;
                yb[0] = out4[bi][0]; yb[1] = out4[bi][1];
                yb[2] = out4[bi][2]; yb[3] = out4[bi][3];
            }
        }
    }
}

/* Pre-ADR-0088 baseline: 4-col NEON DeltaNet step */
static __attribute__((noinline)) void bench_deltanet_col4_neon(
    float *Sh, const float *qh, const float *kh, const float *v, float *ro,
    uint32_t d_k, uint32_t d_v, float alpha, float beta) {
#if defined(__aarch64__) || defined(_M_ARM64)
    const float32x4_t v_alpha = vdupq_n_f32(alpha);
    const float32x4_t v_beta  = vdupq_n_f32(beta);
    for (uint32_t j = 0u; j + 4u <= d_v; j += 4u) {
        float32x4_t v_pred = vdupq_n_f32(0.0f);
        for (uint32_t i = 0u; i < d_k; ++i) {
            float *srow = Sh + (size_t)i * d_v + j;
            float32x4_t s_dec = vmulq_f32(v_alpha, vld1q_f32(srow));
            vst1q_f32(srow, s_dec);
            v_pred = vfmaq_f32(v_pred, s_dec, vdupq_n_f32(kh[i]));
        }
        float32x4_t v_delta = vmulq_f32(v_beta, vsubq_f32(vld1q_f32(v + j), v_pred));
        float32x4_t v_ro = vdupq_n_f32(0.0f);
        for (uint32_t i = 0u; i < d_k; ++i) {
            float *srow = Sh + (size_t)i * d_v + j;
            float32x4_t s_new = vfmaq_f32(vld1q_f32(srow), vdupq_n_f32(kh[i]), v_delta);
            vst1q_f32(srow, s_new);
            v_ro = vfmaq_f32(v_ro, s_new, vdupq_n_f32(qh[i]));
        }
        vst1q_f32(ro + j, v_ro);
    }
#else
    (void)Sh; (void)qh; (void)kh; (void)v; (void)ro; (void)d_k; (void)d_v; (void)alpha; (void)beta;
#endif
}

static __attribute__((noinline)) void bench_deltanet_scalar(
    float *Sh, const float *qh, const float *kh, const float *v, float *ro,
    uint32_t d_k, uint32_t d_v, float alpha, float beta) {
    for (uint32_t j = 0u; j < d_v; ++j) {
        float pred = 0.0f;
        for (uint32_t i = 0u; i < d_k; ++i) {
            float s_dec = alpha * Sh[(size_t)i * d_v + j];
            Sh[(size_t)i * d_v + j] = s_dec;
            pred = fmaf(s_dec, kh[i], pred);
        }
        float delta = beta * (v[j] - pred);
        float o = 0.0f;
        for (uint32_t i = 0u; i < d_k; ++i) {
            float s_new = fmaf(kh[i], delta, Sh[(size_t)i * d_v + j]);
            Sh[(size_t)i * d_v + j] = s_new;
            o = fmaf(s_new, qh[i], o);
        }
        ro[j] = o;
    }
}

static void run_q4_case(const char *label, uint32_t B, uint32_t N, uint32_t K, int trials) {
    const uint32_t nb = K >> 5u;
    const size_t qs_off = (size_t)N * nb * 16u;
    const size_t w_bytes = qs_off + (size_t)N * nb * sizeof(uint16_t);
    uint8_t *w = (uint8_t *)calloc(1u, w_bytes);
    float *x = (float *)calloc((size_t)B * K, sizeof(float));
    float *y_base = (float *)calloc((size_t)B * N, sizeof(float));
    float *y_opt  = (float *)calloc((size_t)B * N, sizeof(float));
    uint16_t *sc = (uint16_t *)(w + qs_off);
    for (size_t i = 0u; i < qs_off; ++i) w[i] = (uint8_t)((i * 37u + 13u) & 0xFFu);
    for (size_t i = 0u; i < (size_t)N * nb; ++i) sc[i] = bench_f32_to_f16_sw(0.01f + 0.03f * sinf((float)i * 0.17f));
    for (size_t i = 0u; i < (size_t)B * K; ++i) x[i] = sinf((float)(i + 1u) * 0.11f) * 1.3f;

    bench_q4_baseline_gemm(y_base, x, w, qs_off, B, N, K);
    bench_q4_adr0088_gemm(y_opt, x, w, qs_off, B, N, K);
    if (memcmp(y_base, y_opt, (size_t)B * N * sizeof(float)) != 0) {
        fprintf(stderr, "FAIL Q4_0 0-ULP mismatch on %s\n", label);
        exit(1);
    }

    double t_base[32], t_opt[32];
    for (int t = 0; t < trials; ++t) {
        double t0 = now_us();
        bench_q4_baseline_gemm(y_base, x, w, qs_off, B, N, K);
        __asm__ volatile("" : "+m"(*y_base) :: "memory");
        t_base[t] = now_us() - t0;

        t0 = now_us();
        bench_q4_adr0088_gemm(y_opt, x, w, qs_off, B, N, K);
        __asm__ volatile("" : "+m"(*y_opt) :: "memory");
        t_opt[t] = now_us() - t0;
    }
    double mb = median_us(t_base, trials);
    double mo = median_us(t_opt, trials);
    printf("Q4_0 %-30s base=%8.1f us  opt=%8.1f us  speedup=%5.2fx  0ULP_MEMCMP_OK\n",
           label, mb, mo, mb / mo);
    free(w); free(x); free(y_base); free(y_opt);
}

static void run_q8_case(const char *label, uint32_t B, uint32_t N, uint32_t K, int trials) {
    const uint32_t nb = K >> 5u;
    const size_t w_bytes = (size_t)N * nb * 34u;
    uint8_t *w = (uint8_t *)calloc(1u, w_bytes);
    float *x = (float *)calloc((size_t)B * K, sizeof(float));
    float *y_base = (float *)calloc((size_t)B * N, sizeof(float));
    float *y_opt  = (float *)calloc((size_t)B * N, sizeof(float));
    for (size_t r = 0u; r < N; ++r) {
        for (size_t blk = 0u; blk < nb; ++blk) {
            uint8_t *bp = w + (r * nb + blk) * 34u;
            uint16_t d = bench_f32_to_f16_sw(0.01f + 0.02f * cosf((float)(r * 13u + blk * 7u) * 0.19f));
            memcpy(bp, &d, 2u);
            for (uint32_t j = 0u; j < 32u; ++j) bp[2u + j] = (uint8_t)((int8_t)((int)((r * 7u + blk * 5u + j * 11u) % 251u) - 125));
        }
    }
    for (size_t i = 0u; i < (size_t)B * K; ++i) x[i] = cosf((float)(i + 1u) * 0.13f) * 1.1f;

    bench_q8_baseline_gemm(y_base, x, w, B, N, K);
    bench_q8_adr0088_gemm(y_opt, x, w, B, N, K);
    if (memcmp(y_base, y_opt, (size_t)B * N * sizeof(float)) != 0) {
        fprintf(stderr, "FAIL Q8_0 0-ULP mismatch on %s\n", label);
        exit(1);
    }

    double t_base[32], t_opt[32];
    for (int t = 0; t < trials; ++t) {
        double t0 = now_us();
        bench_q8_baseline_gemm(y_base, x, w, B, N, K);
        __asm__ volatile("" : "+m"(*y_base) :: "memory");
        t_base[t] = now_us() - t0;

        t0 = now_us();
        bench_q8_adr0088_gemm(y_opt, x, w, B, N, K);
        __asm__ volatile("" : "+m"(*y_opt) :: "memory");
        t_opt[t] = now_us() - t0;
    }
    double mb = median_us(t_base, trials);
    double mo = median_us(t_opt, trials);
    printf("Q8_0 %-30s base=%8.1f us  opt=%8.1f us  speedup=%5.2fx  0ULP_MEMCMP_OK\n",
           label, mb, mo, mb / mo);
    free(w); free(x); free(y_base); free(y_opt);
}

int main(void) {
    /* 1. Exhaustive 65,536-pattern IEEE-754 FP16 hardware scale parity */
    for (uint32_t i = 0u; i < 65536u; ++i) {
        g_bench_f16_lut[i] = bench_f16_to_f32_sw((uint16_t)i);
        float hw = kont_gemm4b4r_f16_scale((uint16_t)i, g_bench_f16_lut);
        if (isnan(g_bench_f16_lut[i])) {
            if (!isnan(hw)) { fprintf(stderr, "FAIL FP16 NaN at 0x%04x\n", i); return 1; }
        } else if (memcmp(&hw, &g_bench_f16_lut[i], sizeof(float)) != 0) {
            fprintf(stderr, "FAIL FP16 0-ULP mismatch at 0x%04x\n", i);
            return 1;
        }
    }
    printf("FP16_ALL_65536_0ULP_OK\n");

    /* 2. Q4_0 4b4r K-tiled A/B (Qwen4-35B-A3B & Gemma-4-26B/31B) */
    run_q4_case("Qwen4_H2048_B4_N2048",  4u, 2048u, 2048u, 15);
    run_q4_case("Qwen4_H2048_B16_N2048", 16u, 2048u, 2048u, 11);
    run_q4_case("Gemma4_26B_H3840_B4",   4u, 2048u, 3840u, 11);
    run_q4_case("Gemma4_31B_H5376_B4",   4u, 2048u, 5376u, 11);

    /* 3. Q8_0 4b4r K-tiled A/B (Qwen4 & Gemma-4 LM Head / MoE) */
    run_q8_case("Qwen4_LMH_K2048_B4",    4u, 2048u, 2048u, 15);
    run_q8_case("Qwen4_LMH_K2048_B16",   16u, 2048u, 2048u, 11);
    run_q8_case("Gemma4_LMH_K3840_B4",   4u, 2048u, 3840u, 11);

    /* 4. Qwen4-35B-A3B Gated DeltaNet 16-col vs 4-col vs scalar (128x128 x 32 heads) */
    const uint32_t n_heads = 32u, dk = 128u, dv = 128u;
    const size_t head_elems = (size_t)dk * dv;
    float *S_init = (float *)calloc(n_heads * head_elems, sizeof(float));
    float *S_sc   = (float *)calloc(n_heads * head_elems, sizeof(float));
    float *S_c4   = (float *)calloc(n_heads * head_elems, sizeof(float));
    float *S_c16  = (float *)calloc(n_heads * head_elems, sizeof(float));
    float *qh = (float *)calloc(dk, sizeof(float));
    float *kh = (float *)calloc(dk, sizeof(float));
    float *v  = (float *)calloc(dv, sizeof(float));
    float *o_sc = (float *)calloc(dv, sizeof(float));
    float *o_c4 = (float *)calloc(dv, sizeof(float));
    float *o_c16 = (float *)calloc(dv, sizeof(float));
    for (size_t i = 0u; i < n_heads * head_elems; ++i) S_init[i] = sinf((float)(i + 1u) * 0.031f) * 0.25f;
    for (uint32_t i = 0u; i < dk; ++i) { qh[i] = sinf((float)(i + 1u) * 0.17f); kh[i] = cosf((float)(i + 1u) * 0.19f); }
    for (uint32_t j = 0u; j < dv; ++j) v[j] = sinf((float)(j + 1u) * 0.23f);

    memcpy(S_sc, S_init, head_elems * sizeof(float));
    memcpy(S_c4, S_init, head_elems * sizeof(float));
    memcpy(S_c16, S_init, head_elems * sizeof(float));
    bench_deltanet_scalar(S_sc, qh, kh, v, o_sc, dk, dv, 0.91f, 0.37f);
    bench_deltanet_col4_neon(S_c4, qh, kh, v, o_c4, dk, dv, 0.91f, 0.37f);
    kont_deltanet_head_step_col16_neon(S_c16, qh, kh, v, o_c16, dk, dv, 0.91f, 0.37f);
    if (memcmp(S_sc, S_c16, head_elems * sizeof(float)) != 0 ||
        memcmp(S_c4, S_c16, head_elems * sizeof(float)) != 0 ||
        memcmp(o_sc, o_c16, dv * sizeof(float)) != 0 ||
        memcmp(o_c4, o_c16, dv * sizeof(float)) != 0) {
        fprintf(stderr, "FAIL DeltaNet 16-col 0-ULP mismatch!\n");
        return 1;
    }

    double td4[21], td16[21];
    for (int t = 0; t < 21; ++t) {
        memcpy(S_c4, S_init, n_heads * head_elems * sizeof(float));
        double t0 = now_us();
        for (uint32_t h = 0u; h < n_heads; ++h)
            bench_deltanet_col4_neon(S_c4 + h * head_elems, qh, kh, v, o_c4, dk, dv, 0.91f, 0.37f);
        __asm__ volatile("" : "+m"(*o_c4) :: "memory");
        td4[t] = now_us() - t0;

        memcpy(S_c16, S_init, n_heads * head_elems * sizeof(float));
        t0 = now_us();
        for (uint32_t h = 0u; h < n_heads; ++h)
            kont_deltanet_head_step_col16_neon(S_c16 + h * head_elems, qh, kh, v, o_c16, dk, dv, 0.91f, 0.37f);
        __asm__ volatile("" : "+m"(*o_c16) :: "memory");
        td16[t] = now_us() - t0;
    }
    double m4 = median_us(td4, 21), m16 = median_us(td16, 21);
    printf("GDN  Qwen4_32H_128x128_1Layer       base4=%7.1f us  opt16=%7.1f us  speedup=%5.2fx  0ULP_MEMCMP_OK\n",
           m4, m16, m4 / m16);

    /* 5. Live substrate end-to-end 0-ULP parity on Qwen4 & Gemma-4 dims */
    if (kont_verify_cpu_simd_q4_parity(2048u, 8u) != 1) { fprintf(stderr, "FAIL live Q4 parity 2048\n"); return 1; }
    if (kont_verify_cpu_simd_q4_parity(3840u, 8u) != 1) { fprintf(stderr, "FAIL live Q4 parity 3840\n"); return 1; }
    printf("LIVE_SUBSTRATE_Q4_PARITY_QWEN4_GEMMA4_OK\n");
    printf("ALL_ADR0088_BENCH_AND_0ULP_OK\n");

    free(S_init); free(S_sc); free(S_c4); free(S_c16);
    free(qh); free(kh); free(v); free(o_sc); free(o_c4); free(o_c16);
    return 0;
}
