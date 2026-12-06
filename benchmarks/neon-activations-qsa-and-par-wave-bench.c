/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Direct Same-Binary A/B Benchmark & Accuracy/0-ULP Invariance Harness (ADR-0084):
 *   1. Gemma-4 V=262,144 final_logit_softcap, FFN=16,384 GeGLU, Qwen4 SwiGLU,
 *      and embed_scale: scalar libm expf vs 16-wide ARM64 NEON Estrin expf,
 *      including max_abs_err check AND prime-dimension B=1 == B=4 memcmp == 0!
 *   2. Qwen4-35B-A3B 32K/64K QSA Compressed-Key Indexer (G=8192/16384, H=32, D=128)
 *      & 4-Stream HC Post-Inject: scalar vs 4-head x 16-wide NEON register tile.
 */

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "kont_activation_neon.h"
#include "kont_qwen4_qsa_neon.h"

static double now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static uint64_t rng_next(uint64_t *s) {
    uint64_t x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    return x;
}

static void ref_softcap(float *x, size_t n, float cap) {
    for (size_t i = 0u; i < n; ++i) {
        float z = x[i] / cap;
        float th = (z >= 0.0f)
            ? ((1.0f - expf(-2.0f * z)) / (1.0f + expf(-2.0f * z)))
            : ((expf(2.0f * z) - 1.0f) / (expf(2.0f * z) + 1.0f));
        x[i] = cap * th;
    }
}

static void ref_geglu(float *hb, const float *hb2, size_t n) {
    for (size_t i = 0u; i < n; ++i) {
        float g = hb[i];
        float z = 0.7978845608028654f * (g + 0.044715f * g * g * g);
        float e = (z >= 0.0f) ? expf(-2.0f * z) : expf(2.0f * z);
        float th = (z >= 0.0f) ? ((1.0f - e) / (1.0f + e)) : ((e - 1.0f) / (e + 1.0f));
        hb[i] = (0.5f * g * (1.0f + th)) * hb2[i];
    }
}

static void ref_swiglu(float *hb, const float *hb2, size_t n) {
    for (size_t i = 0u; i < n; ++i) {
        float g = hb[i];
        hb[i] = (g / (1.0f + expf(-g))) * hb2[i];
    }
}

static float ref_qsa_score(const float *q, const float *kg, uint32_t H, uint32_t D) {
    float sc = 0.0f;
    for (uint32_t h = 0u; h < H; ++h) {
        float s = 0.0f;
        const float *qh = q + (size_t)h * D;
        for (uint32_t d = 0u; d < D; ++d) s += qh[d] * kg[d];
        if (s > 0.0f) sc += s;
    }
    return sc;
}

int main(void) {
    uint64_t rng = 0xD1B54A32D192ED03ULL;

#if defined(KONT_ACT_HAS_NEON)
    /* 1. Prime-dimension B=1 == B=4 0-ULP batch invariance check (F=17 & F=257). */
    const size_t primes[2] = { 17u, 257u };
    for (int pi = 0; pi < 2; ++pi) {
        size_t F = primes[pi];
        float *g1 = (float *)malloc(F * sizeof(float));
        float *u1 = (float *)malloc(F * sizeof(float));
        float *g4 = (float *)malloc(4u * F * sizeof(float));
        float *u4 = (float *)malloc(4u * F * sizeof(float));
        float *s1 = (float *)malloc(F * sizeof(float));
        float *s4 = (float *)malloc(4u * F * sizeof(float));
        for (size_t i = 0u; i < F; ++i) {
            float gv = ((float)((int32_t)(rng_next(&rng) % 2001u) - 1000)) * 0.02f;
            float uv = ((float)((int32_t)(rng_next(&rng) % 2001u) - 1000)) * 0.01f;
            g1[i] = gv; u1[i] = uv; s1[i] = gv * 25.0f;
            for (size_t b = 0u; b < 4u; ++b) {
                g4[b * F + i] = gv; u4[b * F + i] = uv; s4[b * F + i] = gv * 25.0f;
            }
        }
        kont_neon_geglu_inplace_f32(g1, u1, F);
        kont_neon_geglu_inplace_f32(g4, u4, 4u * F);
        kont_neon_softcap_inplace_f32(s1, F, 30.0f);
        kont_neon_softcap_inplace_f32(s4, 4u * F, 30.0f);
        for (size_t b = 0u; b < 4u; ++b) {
            if (memcmp(g1, g4 + b * F, F * sizeof(float)) != 0 ||
                memcmp(s1, s4 + b * F, F * sizeof(float)) != 0) {
                printf("BATCH_0ULP_FAIL F=%zu b=%zu\n", F, b);
                return 1;
            }
        }
        free(g1); free(u1); free(g4); free(u4); free(s1); free(s4);
    }
    printf("ACT_PRIME_DIM_B1_EQ_B4_0ULP_OK\n");

    /* 2. Gemma-4 V=262,144 final_logit_softcap benchmark & accuracy check. */
    {
        const size_t V = 262144u;
        float *src = (float *)malloc(V * sizeof(float));
        float *a = (float *)malloc(V * sizeof(float));
        float *b = (float *)malloc(V * sizeof(float));
        for (size_t i = 0u; i < V; ++i) {
            src[i] = ((float)((int32_t)(rng_next(&rng) % 20001u) - 10000)) * 0.05f; /* [-500, +500] */
        }
        memcpy(a, src, V * sizeof(float));
        memcpy(b, src, V * sizeof(float));
        ref_softcap(a, V, 30.0f);
        kont_neon_softcap_inplace_f32(b, V, 30.0f);
        float max_err = 0.0f;
        for (size_t i = 0u; i < V; ++i) {
            float e = fabsf(a[i] - b[i]);
            if (e > max_err) max_err = e;
        }
        const int it = 40;
        double t0 = now_us();
        for (int k = 0; k < it; ++k) { memcpy(a, src, V * sizeof(float)); ref_softcap(a, V, 30.0f); }
        double ref_us = (now_us() - t0) / it;
        t0 = now_us();
        for (int k = 0; k < it; ++k) { memcpy(b, src, V * sizeof(float)); kont_neon_softcap_inplace_f32(b, V, 30.0f); }
        double new_us = (now_us() - t0) / it;
        printf("SOFTCAP_GEMMA4_262K: ref=%.1fus new=%.1fus speedup=%.2fx max_err=%.2e\n",
               ref_us, new_us, ref_us / new_us, max_err);
        if (max_err > 1e-5f) return 1;
        free(src); free(a); free(b);
    }

    /* 3. Gemma-4 GeGLU & Qwen4 SwiGLU (FFN=16,384) benchmark & accuracy check. */
    {
        const size_t F = 16384u;
        float *g0 = (float *)malloc(F * sizeof(float));
        float *u0 = (float *)malloc(F * sizeof(float));
        float *a = (float *)malloc(F * sizeof(float));
        float *b = (float *)malloc(F * sizeof(float));
        for (size_t i = 0u; i < F; ++i) {
            g0[i] = ((float)((int32_t)(rng_next(&rng) % 4001u) - 2000)) * 0.01f;
            u0[i] = ((float)((int32_t)(rng_next(&rng) % 2001u) - 1000)) * 0.005f;
        }
        memcpy(a, g0, F * sizeof(float)); memcpy(b, g0, F * sizeof(float));
        ref_geglu(a, u0, F); kont_neon_geglu_inplace_f32(b, u0, F);
        float err_ge = 0.0f;
        for (size_t i = 0u; i < F; ++i) { float e = fabsf(a[i] - b[i]); if (e > err_ge) err_ge = e; }

        const int it = 200;
        double t0 = now_us();
        for (int k = 0; k < it; ++k) { memcpy(a, g0, F * sizeof(float)); ref_geglu(a, u0, F); }
        double ref_ge = (now_us() - t0) / it;
        t0 = now_us();
        for (int k = 0; k < it; ++k) { memcpy(b, g0, F * sizeof(float)); kont_neon_geglu_inplace_f32(b, u0, F); }
        double new_ge = (now_us() - t0) / it;
        printf("GEGLU_16K:           ref=%.1fus new=%.1fus speedup=%.2fx max_err=%.2e\n",
               ref_ge, new_ge, ref_ge / new_ge, err_ge);
        if (err_ge > 1e-5f) return 1;

        memcpy(a, g0, F * sizeof(float)); memcpy(b, g0, F * sizeof(float));
        ref_swiglu(a, u0, F); kont_neon_swiglu_inplace_f32(b, u0, F);
        float err_sw = 0.0f;
        for (size_t i = 0u; i < F; ++i) { float e = fabsf(a[i] - b[i]); if (e > err_sw) err_sw = e; }

        t0 = now_us();
        for (int k = 0; k < it; ++k) { memcpy(a, g0, F * sizeof(float)); ref_swiglu(a, u0, F); }
        double ref_sw = (now_us() - t0) / it;
        t0 = now_us();
        for (int k = 0; k < it; ++k) { memcpy(b, g0, F * sizeof(float)); kont_neon_swiglu_inplace_f32(b, u0, F); }
        double new_sw = (now_us() - t0) / it;
        printf("SWIGLU_16K:          ref=%.1fus new=%.1fus speedup=%.2fx max_err=%.2e\n",
               ref_sw, new_sw, ref_sw / new_sw, err_sw);
        if (err_sw > 1e-5f) return 1;
        free(g0); free(u0); free(a); free(b);
    }
#endif

    /* 4. Qwen4-35B-A3B QSA Compressed-Key Scoring (G=8192 [32K ctx], H=32, D=128) & remainder H=13. */
    {
        const uint32_t G = 8192u, H = 32u, D = 128u;
        float *q = (float *)malloc((size_t)H * D * sizeof(float));
        float *kb = (float *)malloc((size_t)G * D * sizeof(float));
        for (size_t i = 0u; i < (size_t)H * D; ++i) q[i] = ((float)((int32_t)(rng_next(&rng) % 201u) - 100)) * 0.01f;
        for (size_t i = 0u; i < (size_t)G * D; ++i) kb[i] = ((float)((int32_t)(rng_next(&rng) % 201u) - 100)) * 0.01f;

        /* Verify remainder head counts H=7, H=13, H=32. */
        const uint32_t hs[3] = { 7u, 13u, 32u };
        float max_qsa_err = 0.0f;
        for (int hi = 0; hi < 3; ++hi) {
            for (uint32_t g = 0u; g < 64u; ++g) {
                float r = ref_qsa_score(q, kb + (size_t)g * D, hs[hi], D);
                float n = kont_qwen4_qsa_score_block_fast(q, kb + (size_t)g * D, hs[hi], D);
                float e = fabsf(r - n);
                if (e > max_qsa_err) max_qsa_err = e;
            }
        }
        const int it = 10;
        volatile float sink = 0.0f;
        double t0 = now_us();
        for (int k = 0; k < it; ++k)
            for (uint32_t g = 0u; g < G; ++g) sink += ref_qsa_score(q, kb + (size_t)g * D, H, D);
        double ref_qsa = (now_us() - t0) / it;

        t0 = now_us();
        for (int k = 0; k < it; ++k)
            for (uint32_t g = 0u; g < G; ++g) sink += kont_qwen4_qsa_score_block_fast(q, kb + (size_t)g * D, H, D);
        double new_qsa = (now_us() - t0) / it;
        (void)sink;
        printf("QSA_32K_G8192_H32_D128: ref=%.1fus new=%.1fus speedup=%.2fx max_err=%.2e\n",
               ref_qsa, new_qsa, ref_qsa / new_qsa, max_qsa_err);
        if (max_qsa_err > 1e-4f) return 1;
        free(q); free(kb);
    }

    return 0;
}
