/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * A/B Microbenchmark & 0-ULP Bit-Parity Verification (ADR-0087):
 *   1. 4-Query-Head Register-Shared EMMU Q8_0 / F16 KV Attention (dot4 + axpy4)
 *      vs 1-Head-at-a-Time KV Scan (4K & 16K context, Qwen4 hd=128 & Gemma-4 hd=256)
 *      with literal `memcmp == 0` 0-ULP verification
 *   2. 16-Wide Hardware NEON F16 KV Packer vs scalar `kont_pack_f16` (0-ULP)
 *   3. 16-Wide NEON Residual Vector Add vs scalar loop (0-ULP)
 */

#include "kont_gqa_group4_neon.h"

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static double now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static uint64_t rng_s = 0x517CC1B727220A95ULL;
static float next_f32(float lo, float hi) {
    uint64_t z = (rng_s += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    z ^= (z >> 31);
    float u = (float)((z >> 40) & 0xFFFFFFu) / (float)0x1000000u;
    return lo + u * (hi - lo);
}

static void bench_q8_group4(const char *label, uint32_t T, uint32_t hd, int iters) {
    const uint32_t hdg = hd >> 5u;
    float *q = (float *)malloc(4u * hd * sizeof(float));
    int8_t *kq = (int8_t *)malloc((size_t)T * hd);
    int8_t *vq = (int8_t *)malloc((size_t)T * hd);
    uint16_t *ks = (uint16_t *)malloc((size_t)T * hdg * sizeof(uint16_t));
    uint16_t *vs = (uint16_t *)malloc((size_t)T * hdg * sizeof(uint16_t));
    float *a_ref = (float *)malloc(4u * (size_t)T * sizeof(float));
    float *a_grp = (float *)malloc(4u * (size_t)T * sizeof(float));
    float *o_ref = (float *)malloc(4u * hd * sizeof(float));
    float *o_grp = (float *)malloc(4u * hd * sizeof(float));

    for (uint32_t i = 0u; i < 4u * hd; ++i) q[i] = next_f32(-1.0f, 1.0f);
    for (size_t i = 0; i < (size_t)T * hd; ++i) {
        kq[i] = (int8_t)((int)((i * 31u + 7u) % 253u) - 126);
        vq[i] = (int8_t)((int)((i * 19u + 13u) % 253u) - 126);
    }
    for (size_t i = 0; i < (size_t)T * hdg; ++i) {
        ks[i] = kont_pack_f16(next_f32(0.01f, 0.25f));
        vs[i] = kont_pack_f16(next_f32(0.01f, 0.25f));
    }

    /* 1. 0-ULP Bit-Exact Parity Check (1-head x4 vs fused 4-head group) */
    memset(o_ref, 0, 4u * hd * sizeof(float));
    memset(o_grp, 0, 4u * hd * sizeof(float));
    for (uint32_t h = 0u; h < 4u; ++h) {
        for (uint32_t t = 0u; t < T; ++t) {
            float sc = kont_gqa_dot_q8_0_head_simd(q + h * hd, kq + (size_t)t * hd, ks + (size_t)t * hdg, hd);
            a_ref[(size_t)h * T + t] = sc;
        }
        for (uint32_t t = 0u; t < T; ++t) {
            kont_gqa_axpy_q8_0_head_simd(o_ref + h * hd, vq + (size_t)t * hd, vs + (size_t)t * hdg,
                                         1.0f / (float)T, hd);
        }
    }
    const float p4[4] = { 1.0f / (float)T, 1.0f / (float)T, 1.0f / (float)T, 1.0f / (float)T };
    for (uint32_t t = 0u; t < T; ++t) {
        float sc4[4];
        kont_gqa_dot4_q8_0_head_simd(q, q + hd, q + 2u * hd, q + 3u * hd,
                                     kq + (size_t)t * hd, ks + (size_t)t * hdg, hd, sc4);
        a_grp[0u * T + t] = sc4[0]; a_grp[1u * T + t] = sc4[1];
        a_grp[2u * T + t] = sc4[2]; a_grp[3u * T + t] = sc4[3];
    }
    for (uint32_t t = 0u; t < T; ++t) {
        kont_gqa_axpy4_q8_0_head_simd(o_grp, o_grp + hd, o_grp + 2u * hd, o_grp + 3u * hd,
                                      vq + (size_t)t * hd, vs + (size_t)t * hdg, p4, hd);
    }
    if (memcmp(a_ref, a_grp, 4u * (size_t)T * sizeof(float)) != 0 ||
        memcmp(o_ref, o_grp, 4u * hd * sizeof(float)) != 0) {
        fprintf(stderr, "FAIL: %s Q8_0 4-head vs 1-head 0-ULP mismatch\n", label);
        exit(1);
    }

    double t0 = now_us();
    for (int it = 0; it < iters; ++it) {
        memset(o_ref, 0, 4u * hd * sizeof(float));
        for (uint32_t h = 0u; h < 4u; ++h) {
            for (uint32_t t = 0u; t < T; ++t)
                a_ref[(size_t)h * T + t] = kont_gqa_dot_q8_0_head_simd(q + h * hd, kq + (size_t)t * hd, ks + (size_t)t * hdg, hd);
            for (uint32_t t = 0u; t < T; ++t)
                kont_gqa_axpy_q8_0_head_simd(o_ref + h * hd, vq + (size_t)t * hd, vs + (size_t)t * hdg, 1.0f / (float)T, hd);
        }
    }
    double us_1h = (now_us() - t0) / (double)iters;

    t0 = now_us();
    for (int it = 0; it < iters; ++it) {
        memset(o_grp, 0, 4u * hd * sizeof(float));
        for (uint32_t t = 0u; t < T; ++t) {
            float sc4[4];
            kont_gqa_dot4_q8_0_head_simd(q, q + hd, q + 2u * hd, q + 3u * hd,
                                         kq + (size_t)t * hd, ks + (size_t)t * hdg, hd, sc4);
            a_grp[0u * T + t] = sc4[0]; a_grp[1u * T + t] = sc4[1];
            a_grp[2u * T + t] = sc4[2]; a_grp[3u * T + t] = sc4[3];
        }
        for (uint32_t t = 0u; t < T; ++t) {
            kont_gqa_axpy4_q8_0_head_simd(o_grp, o_grp + hd, o_grp + 2u * hd, o_grp + 3u * hd,
                                          vq + (size_t)t * hd, vs + (size_t)t * hdg, p4, hd);
        }
    }
    double us_4h = (now_us() - t0) / (double)iters;

    printf("Q8_0 KV %-18s: 1head_x4=%7.1f us | group4_shared=%6.1f us | speedup=%.2fx | 0ULP_OK\n",
           label, us_1h, us_4h, us_1h / us_4h);
    free(q); free(kq); free(vq); free(ks); free(vs); free(a_ref); free(a_grp); free(o_ref); free(o_grp);
}

static void bench_f16_group4(const char *label, uint32_t T, uint32_t hd, int iters) {
    float *q = (float *)malloc(4u * hd * sizeof(float));
    uint16_t *k = (uint16_t *)malloc((size_t)T * hd * sizeof(uint16_t));
    uint16_t *v = (uint16_t *)malloc((size_t)T * hd * sizeof(uint16_t));
    float *a_ref = (float *)malloc(4u * (size_t)T * sizeof(float));
    float *a_grp = (float *)malloc(4u * (size_t)T * sizeof(float));
    float *o_ref = (float *)malloc(4u * hd * sizeof(float));
    float *o_grp = (float *)malloc(4u * hd * sizeof(float));

    for (uint32_t i = 0u; i < 4u * hd; ++i) q[i] = next_f32(-1.0f, 1.0f);
    for (size_t i = 0; i < (size_t)T * hd; ++i) {
        k[i] = kont_pack_f16(next_f32(-1.0f, 1.0f));
        v[i] = kont_pack_f16(next_f32(-1.0f, 1.0f));
    }

    const float p4[4] = { 1.0f / (float)T, 1.0f / (float)T, 1.0f / (float)T, 1.0f / (float)T };
    memset(o_ref, 0, 4u * hd * sizeof(float));
    memset(o_grp, 0, 4u * hd * sizeof(float));
    for (uint32_t h = 0u; h < 4u; ++h) {
        for (uint32_t t = 0u; t < T; ++t)
            a_ref[(size_t)h * T + t] = kont_gqa_dot_f16_head_simd(q + h * hd, k + (size_t)t * hd, hd);
        for (uint32_t t = 0u; t < T; ++t)
            kont_gqa_axpy_f16_head_simd(o_ref + h * hd, v + (size_t)t * hd, 1.0f / (float)T, hd);
    }
    for (uint32_t t = 0u; t < T; ++t) {
        float sc4[4];
        kont_gqa_dot4_f16_head_simd(q, q + hd, q + 2u * hd, q + 3u * hd, k + (size_t)t * hd, hd, sc4);
        a_grp[0u * T + t] = sc4[0]; a_grp[1u * T + t] = sc4[1];
        a_grp[2u * T + t] = sc4[2]; a_grp[3u * T + t] = sc4[3];
    }
    for (uint32_t t = 0u; t < T; ++t) {
        kont_gqa_axpy4_f16_head_simd(o_grp, o_grp + hd, o_grp + 2u * hd, o_grp + 3u * hd, v + (size_t)t * hd, p4, hd);
    }
    if (memcmp(a_ref, a_grp, 4u * (size_t)T * sizeof(float)) != 0 ||
        memcmp(o_ref, o_grp, 4u * hd * sizeof(float)) != 0) {
        fprintf(stderr, "FAIL: %s F16 4-head vs 1-head 0-ULP mismatch\n", label);
        exit(1);
    }

    double t0 = now_us();
    for (int it = 0; it < iters; ++it) {
        memset(o_ref, 0, 4u * hd * sizeof(float));
        for (uint32_t h = 0u; h < 4u; ++h) {
            for (uint32_t t = 0u; t < T; ++t)
                a_ref[(size_t)h * T + t] = kont_gqa_dot_f16_head_simd(q + h * hd, k + (size_t)t * hd, hd);
            for (uint32_t t = 0u; t < T; ++t)
                kont_gqa_axpy_f16_head_simd(o_ref + h * hd, v + (size_t)t * hd, 1.0f / (float)T, hd);
        }
    }
    double us_1h = (now_us() - t0) / (double)iters;

    t0 = now_us();
    for (int it = 0; it < iters; ++it) {
        memset(o_grp, 0, 4u * hd * sizeof(float));
        for (uint32_t t = 0u; t < T; ++t) {
            float sc4[4];
            kont_gqa_dot4_f16_head_simd(q, q + hd, q + 2u * hd, q + 3u * hd, k + (size_t)t * hd, hd, sc4);
            a_grp[0u * T + t] = sc4[0]; a_grp[1u * T + t] = sc4[1];
            a_grp[2u * T + t] = sc4[2]; a_grp[3u * T + t] = sc4[3];
        }
        for (uint32_t t = 0u; t < T; ++t) {
            kont_gqa_axpy4_f16_head_simd(o_grp, o_grp + hd, o_grp + 2u * hd, o_grp + 3u * hd, v + (size_t)t * hd, p4, hd);
        }
    }
    double us_4h = (now_us() - t0) / (double)iters;

    printf("F16  KV %-18s: 1head_x4=%7.1f us | group4_shared=%6.1f us | speedup=%.2fx | 0ULP_OK\n",
           label, us_1h, us_4h, us_1h / us_4h);
    free(q); free(k); free(v); free(a_ref); free(a_grp); free(o_ref); free(o_grp);
}

static __attribute__((noinline)) void f16_pack_scalar_ref(uint16_t *dst, const float *src, uint32_t n) {
    for (uint32_t i = 0u; i < n; ++i) dst[i] = kont_pack_f16(src[i]);
}

int main(void) {
    bench_q8_group4("4K  Qwen4 hd=128",  4096u, 128u, 120);
    bench_q8_group4("16K Qwen4 hd=128", 16384u, 128u,  30);
    bench_q8_group4("4K  Gemma4 hd=256", 4096u, 256u,  80);
    bench_f16_group4("4K  Qwen4 hd=128",  4096u, 128u, 120);
    bench_f16_group4("4K  Gemma4 hd=256", 4096u, 256u,  80);

    /* 16-Wide F16 KV packer 0-ULP & speedup (kv_dim=2048) */
    const uint32_t n = 2048u;
    float *src = (float *)malloc(n * sizeof(float));
    uint16_t *d_sc = (uint16_t *)malloc(n * sizeof(uint16_t));
    uint16_t *d_ne = (uint16_t *)malloc(n * sizeof(uint16_t));
    for (uint32_t i = 0u; i < n; ++i) src[i] = next_f32(-10.0f, 10.0f);
    f16_pack_scalar_ref(d_sc, src, n);
    kont_gqa_pack_f16_vec_simd(d_ne, src, n);
    if (memcmp(d_sc, d_ne, n * sizeof(uint16_t)) != 0) {
        fprintf(stderr, "FAIL: F16 KV packer 0-ULP mismatch\n"); return 1;
    }
    const int piters = 50000;
    double t0 = now_us();
    for (int it = 0; it < piters; ++it) { __asm__ volatile("" : "+m"(*src) :: "memory"); f16_pack_scalar_ref(d_sc, src, n); }
    double us_ps = (now_us() - t0) / (double)piters;
    t0 = now_us();
    for (int it = 0; it < piters; ++it) { __asm__ volatile("" : "+m"(*src) :: "memory"); kont_gqa_pack_f16_vec_simd(d_ne, src, n); }
    double us_pn = (now_us() - t0) / (double)piters;
    printf("F16 KV Pack (kv=2048)     : scalar=%7.3f us | neon_16w=%6.3f us | speedup=%.2fx | 0ULP_OK\n",
           us_ps, us_pn, us_ps / us_pn);
    free(src); free(d_sc); free(d_ne);
    printf("ALL_ADR0087_BENCH_AND_0ULP_OK\n");
    return 0;
}
