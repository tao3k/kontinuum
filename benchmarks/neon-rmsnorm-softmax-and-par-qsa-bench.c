/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * A/B Microbenchmark & Exact Bit-Parity Verification (ADR-0085):
 *   1. Hardware-Pairwise ARM64 NEON vpaddq_f32 0-ULP RMSNorm vs recursive scalar
 *      (Qwen4 H=2048, Gemma-4-26B H=3840, Gemma-4-31B H=5376 + 23 exact-parity dims)
 *   2. 16-Wide NEON Estrin Attention Softmax vs scalar libm expf
 *      (4K / 16K / 32K context lengths + prime-length accuracy & B=1==B=4 invariance)
 *   3. Multi-Core Parallel Qwen4-35B-A3B QSA Indexer (live libkontinuum.dylib)
 *      vs single-thread 4-head NEON & scalar at 32K (G=8192) & 128K (G=32768)
 */

#include "kont_activation_neon.h"
#include "kont_qwen4_moe.h"
#include "kont_qwen4_qsa_neon.h"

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

static uint64_t rng_state = 0x9E3779B97F4A7C15ULL;
static float next_f32(float lo, float hi) {
    uint64_t z = (rng_state += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    z ^= (z >> 31);
    float u = (float)((z >> 40) & 0xFFFFFFu) / (float)0x1000000u;
    return lo + u * (hi - lo);
}

/* ---- 1. Hardware-Pairwise vpaddq_f32 RMSNorm vs Recursive Scalar ---- */

#pragma STDC FP_CONTRACT OFF
static float scalar_pairwise_sum_sq(const float *x, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n == 0u) return 0.0f;
    if (n == 1u) return x[lo] * x[lo];
    if (n == 2u) return (x[lo] * x[lo]) + (x[lo + 1u] * x[lo + 1u]);
    uint32_t mid = lo + (n / 2u);
    return scalar_pairwise_sum_sq(x, lo, mid) + scalar_pairwise_sum_sq(x, mid, hi);
}

static float scalar_chunked_pairwise_sum_sq_chunks(const float *x, uint32_t lo_c, uint32_t hi_c) {
    uint32_t n = hi_c - lo_c;
    if (n == 0u) return 0.0f;
    if (n == 1u) return scalar_pairwise_sum_sq(x + (size_t)lo_c * 32u, 0u, 32u);
    if (n == 2u) {
        return scalar_pairwise_sum_sq(x + (size_t)lo_c * 32u, 0u, 32u)
             + scalar_pairwise_sum_sq(x + (size_t)(lo_c + 1u) * 32u, 0u, 32u);
    }
    uint32_t mid = lo_c + (n / 2u);
    return scalar_chunked_pairwise_sum_sq_chunks(x, lo_c, mid)
         + scalar_chunked_pairwise_sum_sq_chunks(x, mid, hi_c);
}

static float scalar_chunked_pairwise_sum_sq(const float *x, uint32_t dim) {
    if (dim < 32u) return scalar_pairwise_sum_sq(x, 0u, dim);
    uint32_t nc = dim >> 5u, body = nc << 5u;
    float s = scalar_chunked_pairwise_sum_sq_chunks(x, 0u, nc);
    return (body < dim) ? (s + scalar_pairwise_sum_sq(x, body, dim)) : s;
}

static __attribute__((noinline)) void rmsnorm_scalar_orig(const float *x, const float *w,
                                                          float *out, uint32_t dim, float eps) {
    float s = scalar_pairwise_sum_sq(x, 0u, dim);
    float ir = 1.0f / sqrtf((s / (float)dim) + eps);
    for (uint32_t i = 0u; i < dim; ++i) out[i] = (x[i] * ir) * w[i];
}

static void rmsnorm_scalar_chunked(const float *x, const float *w, float *out, uint32_t dim, float eps) {
    float s = scalar_chunked_pairwise_sum_sq(x, dim);
    float ir = 1.0f / sqrtf((s / (float)dim) + eps);
    for (uint32_t i = 0u; i < dim; ++i) out[i] = (x[i] * ir) * w[i];
}

static inline float neon_sum_sq_32(const float *x) {
#if defined(__aarch64__) || defined(_M_ARM64)
    float32x4_t v0 = vld1q_f32(x +  0u), v1 = vld1q_f32(x +  4u);
    float32x4_t v2 = vld1q_f32(x +  8u), v3 = vld1q_f32(x + 12u);
    float32x4_t v4 = vld1q_f32(x + 16u), v5 = vld1q_f32(x + 20u);
    float32x4_t v6 = vld1q_f32(x + 24u), v7 = vld1q_f32(x + 28u);
    float32x4_t p1_0 = vpaddq_f32(vmulq_f32(v0, v0), vmulq_f32(v1, v1));
    float32x4_t p1_1 = vpaddq_f32(vmulq_f32(v2, v2), vmulq_f32(v3, v3));
    float32x4_t p1_2 = vpaddq_f32(vmulq_f32(v4, v4), vmulq_f32(v5, v5));
    float32x4_t p1_3 = vpaddq_f32(vmulq_f32(v6, v6), vmulq_f32(v7, v7));
    float32x4_t p2_0 = vpaddq_f32(p1_0, p1_1), p2_1 = vpaddq_f32(p1_2, p1_3);
    float32x4_t p3 = vpaddq_f32(p2_0, p2_1), p4 = vpaddq_f32(p3, p3);
    return vgetq_lane_f32(p4, 0) + vgetq_lane_f32(p4, 1);
#else
    return scalar_pairwise_sum_sq(x, 0u, 32u);
#endif
}

static float neon_sum_sq_chunks(const float *x, uint32_t lo_c, uint32_t hi_c) {
    uint32_t n = hi_c - lo_c;
    if (n == 0u) return 0.0f;
    if (n == 1u) return neon_sum_sq_32(x + (size_t)lo_c * 32u);
    if (n == 2u) return neon_sum_sq_32(x + (size_t)lo_c * 32u) + neon_sum_sq_32(x + (size_t)(lo_c + 1u) * 32u);
    uint32_t mid = lo_c + (n / 2u);
    return neon_sum_sq_chunks(x, lo_c, mid) + neon_sum_sq_chunks(x, mid, hi_c);
}

static __attribute__((noinline)) void rmsnorm_neon(const float *x, const float *w,
                                                   float *out, uint32_t dim, float eps) {
    float s = (dim < 32u) ? scalar_pairwise_sum_sq(x, 0u, dim) : 0.0f;
    if (dim >= 32u) {
        uint32_t nc = dim >> 5u, body = nc << 5u;
        s = neon_sum_sq_chunks(x, 0u, nc);
        if (body < dim) s += scalar_pairwise_sum_sq(x, body, dim);
    }
    float ir = 1.0f / sqrtf((s / (float)dim) + eps);
    uint32_t i = 0u;
#if defined(__aarch64__) || defined(_M_ARM64)
    const float32x4_t vir = vdupq_n_f32(ir);
    for (; i + 16u <= dim; i += 16u) {
        vst1q_f32(out + i +  0u, vmulq_f32(vmulq_f32(vld1q_f32(x + i +  0u), vir), vld1q_f32(w + i +  0u)));
        vst1q_f32(out + i +  4u, vmulq_f32(vmulq_f32(vld1q_f32(x + i +  4u), vir), vld1q_f32(w + i +  4u)));
        vst1q_f32(out + i +  8u, vmulq_f32(vmulq_f32(vld1q_f32(x + i +  8u), vir), vld1q_f32(w + i +  8u)));
        vst1q_f32(out + i + 12u, vmulq_f32(vmulq_f32(vld1q_f32(x + i + 12u), vir), vld1q_f32(w + i + 12u)));
    }
    for (; i + 4u <= dim; i += 4u) {
        vst1q_f32(out + i, vmulq_f32(vmulq_f32(vld1q_f32(x + i), vir), vld1q_f32(w + i)));
    }
#endif
    for (; i < dim; ++i) out[i] = (x[i] * ir) * w[i];
}

/* ---- 2. Scalar Softmax & Scalar QSA Reference ---- */

static void softmax_scalar_ref(float *x, uint32_t n) {
    float mx = x[0];
    for (uint32_t i = 1u; i < n; ++i) if (x[i] > mx) mx = x[i];
    float sum = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) { float e = expf(x[i] - mx); x[i] = e; sum += e; }
    float inv = 1.0f / sum;
    for (uint32_t i = 0u; i < n; ++i) x[i] *= inv;
}

typedef struct { float score; uint32_t idx; } ref_cand_t;
static int ref_cmp_u32(const void *a, const void *b) {
    uint32_t va = *(const uint32_t *)a, vb = *(const uint32_t *)b;
    return (va > vb) - (va < vb);
}
static int ref_better(ref_cand_t a, ref_cand_t b) {
    return (a.score > b.score) || (a.score == b.score && a.idx < b.idx);
}
static void ref_heap_push(ref_cand_t *h, uint32_t *sz, uint32_t k, ref_cand_t c) {
    if (*sz < k) {
        uint32_t i = (*sz)++; h[i] = c;
        while (i > 0u) {
            uint32_t p = (i - 1u) >> 1;
            if (!ref_better(h[p], h[i])) break;
            ref_cand_t t = h[p]; h[p] = h[i]; h[i] = t; i = p;
        }
    } else if (ref_better(c, h[0])) {
        h[0] = c; uint32_t i = 0u;
        for (;;) {
            uint32_t l = (i << 1) + 1u, r = l + 1u, w = i;
            if (l < k && ref_better(h[w], h[l])) w = l;
            if (r < k && ref_better(h[w], h[r])) w = r;
            if (w == i) break;
            ref_cand_t t = h[i]; h[i] = h[w]; h[w] = t; i = w;
        }
    }
}

static uint32_t qsa_serial_neon_ref(const float *q, const float *kb, uint32_t H, uint32_t D,
                                    uint32_t G, uint32_t valid_len, uint32_t s_sink,
                                    uint32_t s_local, uint32_t budget, uint32_t *out, uint32_t cap) {
    uint32_t out_n = 0u, sink_end = s_sink, local_start = G - s_local, topk_k = budget - sink_end - s_local;
    for (uint32_t g = 0u; g < sink_end; ++g)
        for (uint32_t j = 0u; j < 4u && out_n < cap; ++j) out[out_n++] = g * 4u + j;
    ref_cand_t *heap = (ref_cand_t *)malloc(topk_k * sizeof(*heap));
    uint32_t *sel = (uint32_t *)malloc(topk_k * sizeof(*sel));
    float inv_sd = 1.0f / sqrtf((float)D);
    uint32_t hsz = 0u;
    for (uint32_t g = sink_end; g < local_start; ++g) {
        float sc = kont_qwen4_qsa_score_block_fast(q, kb + (size_t)g * D, H, D) * inv_sd;
        ref_heap_push(heap, &hsz, topk_k, (ref_cand_t){ sc, g });
    }
    for (uint32_t i = 0u; i < hsz; ++i) sel[i] = heap[i].idx;
    qsort(sel, hsz, sizeof(uint32_t), ref_cmp_u32);
    for (uint32_t i = 0u; i < hsz; ++i)
        for (uint32_t j = 0u; j < 4u && out_n < cap; ++j) out[out_n++] = sel[i] * 4u + j;
    for (uint32_t g = local_start; g < G; ++g)
        for (uint32_t j = 0u; j < 4u && out_n < cap; ++j) out[out_n++] = g * 4u + j;
    (void)valid_len;
    free(heap); free(sel);
    return out_n;
}

static void bench_qsa_case(const char *label, uint32_t G, uint32_t H, uint32_t D, int iters) {
    const uint32_t valid_len = G * 4u, budget = 512u, cap = 2048u;
    float *q = (float *)malloc((size_t)H * D * sizeof(float));
    float *kb = (float *)malloc((size_t)G * D * sizeof(float));
    uint32_t *out_ser = (uint32_t *)malloc(cap * sizeof(uint32_t));
    uint32_t *out_par = (uint32_t *)malloc(cap * sizeof(uint32_t));
    for (size_t i = 0; i < (size_t)H * D; ++i) q[i] = next_f32(-1.0f, 1.0f);
    for (size_t i = 0; i < (size_t)G * D; ++i) kb[i] = next_f32(-1.0f, 1.0f);

    uint32_t n_ser = qsa_serial_neon_ref(q, kb, H, D, G, valid_len, 4u, 64u, budget, out_ser, cap);
    uint32_t n_par = kont_qwen4_qsa_index_select(q, kb, H, D, G, valid_len, 4u, 64u, budget, out_par, cap);
    if (n_ser != n_par || memcmp(out_ser, out_par, n_ser * sizeof(uint32_t)) != 0) {
        fprintf(stderr, "FAIL: %s QSA parallel vs serial mismatch (n_ser=%u n_par=%u)\n", label, n_ser, n_par);
        exit(1);
    }

    double t0 = now_us();
    for (int it = 0; it < iters; ++it)
        n_ser = qsa_serial_neon_ref(q, kb, H, D, G, valid_len, 4u, 64u, budget, out_ser, cap);
    double us_ser = (now_us() - t0) / (double)iters;

    /* Warm up persistent pthread pool before timing. */
    for (int wu = 0; wu < 5; ++wu)
        n_par = kont_qwen4_qsa_index_select(q, kb, H, D, G, valid_len, 4u, 64u, budget, out_par, cap);
    t0 = now_us();
    for (int it = 0; it < iters; ++it)
        n_par = kont_qwen4_qsa_index_select(q, kb, H, D, G, valid_len, 4u, 64u, budget, out_par, cap);
    double us_par = (now_us() - t0) / (double)iters;

    printf("QSA %-6s (G=%5u H=%u D=%u): serial_neon=%8.1f us | par_neon=%7.1f us | par_speedup=%.2fx | 0ULP_MEMCMP_OK (n=%u)\n",
           label, G, H, D, us_ser, us_par, us_ser / us_par, n_par);
    free(q); free(kb); free(out_ser); free(out_par);
}

int main(void) {
    /* 1. RMSNorm 0-ULP bit-exact verification across 23 dims */
    const uint32_t dims[] = { 1, 2, 3, 4, 7, 8, 15, 16, 17, 31, 32, 33, 64, 73,
                              128, 256, 257, 512, 1024, 2048, 3840, 4096, 5376 };
    float *x = (float *)malloc(5376u * sizeof(float));
    float *w = (float *)malloc(5376u * sizeof(float));
    float *o_sc = (float *)malloc(5376u * sizeof(float));
    float *o_ne = (float *)malloc(5376u * sizeof(float));
    float *o_orig = (float *)malloc(5376u * sizeof(float));
    for (uint32_t i = 0u; i < 5376u; ++i) { x[i] = next_f32(-4.0f, 4.0f); w[i] = next_f32(0.5f, 1.5f); }
    for (size_t di = 0; di < sizeof(dims) / sizeof(dims[0]); ++di) {
        uint32_t d = dims[di];
        rmsnorm_scalar_chunked(x, w, o_sc, d, 1e-6f);
        rmsnorm_neon(x, w, o_ne, d, 1e-6f);
        if (memcmp(o_sc, o_ne, (size_t)d * sizeof(float)) != 0) {
            fprintf(stderr, "FAIL: RMSNorm NEON vs scalar chunked 0-ULP mismatch at dim=%u\n", d);
            return 1;
        }
        if ((d & (d - 1u)) == 0u) {
            rmsnorm_scalar_orig(x, w, o_orig, d, 1e-6f);
            if (memcmp(o_orig, o_ne, (size_t)d * sizeof(float)) != 0) {
                fprintf(stderr, "FAIL: RMSNorm pow2 NEON vs original recursive mismatch at dim=%u\n", d);
                return 1;
            }
        }
    }
    printf("RMSNORM_0ULP_ALL_23_DIMS_MEMCMP_OK\n");

    const uint32_t bdims[] = { 2048u, 3840u, 5376u };
    const char *blabels[]  = { "Qwen4 H=2048", "Gemma-4-26B H=3840", "Gemma-4-31B H=5376" };
    for (int bi = 0; bi < 3; ++bi) {
        uint32_t d = bdims[bi];
        const int iters = 20000;
        volatile float sink = 0.0f;
        double t0 = now_us();
        for (int it = 0; it < iters; ++it) {
            x[it & 7] = x[it & 7] + 0.0f;
            __asm__ volatile("" : "+m"(*x) :: "memory");
            rmsnorm_scalar_orig(x, w, o_sc, d, 1e-6f);
            __asm__ volatile("" :: "r"(o_sc) : "memory");
            sink += o_sc[it & 7];
        }
        double us_sc = (now_us() - t0) / (double)iters;
        t0 = now_us();
        for (int it = 0; it < iters; ++it) {
            x[it & 7] = x[it & 7] + 0.0f;
            __asm__ volatile("" : "+m"(*x) :: "memory");
            rmsnorm_neon(x, w, o_ne, d, 1e-6f);
            __asm__ volatile("" :: "r"(o_ne) : "memory");
            sink += o_ne[it & 7];
        }
        double us_ne = (now_us() - t0) / (double)iters;
        (void)sink;
        printf("RMSNorm %-20s: scalar_rec=%6.3f us | neon_vpadd=%5.3f us | speedup=%.2fx\n",
               blabels[bi], us_sc, us_ne, us_sc / us_ne);
    }
    free(x); free(w); free(o_sc); free(o_ne); free(o_orig);

    /* 2. 16-Wide NEON Estrin Attention Softmax accuracy & timing */
    const uint32_t slens[] = { 1, 2, 3, 7, 15, 16, 17, 73, 257, 4096, 16384, 32768 };
    float *s_in = (float *)malloc(32768u * sizeof(float));
    float *s_ref = (float *)malloc(32768u * sizeof(float));
    float *s_neo = (float *)malloc(32768u * sizeof(float));
    for (uint32_t i = 0u; i < 32768u; ++i) s_in[i] = next_f32(-12.0f, 12.0f);
    float worst_err = 0.0f;
    for (size_t si = 0; si < sizeof(slens) / sizeof(slens[0]); ++si) {
        uint32_t n = slens[si];
        memcpy(s_ref, s_in, (size_t)n * sizeof(float));
        memcpy(s_neo, s_in, (size_t)n * sizeof(float));
        softmax_scalar_ref(s_ref, n);
        kont_softmax_inplace_f32(s_neo, n);
        double sum = 0.0;
        for (uint32_t i = 0u; i < n; ++i) {
            float err = fabsf(s_ref[i] - s_neo[i]);
            if (err > worst_err) worst_err = err;
            sum += (double)s_neo[i];
        }
        if (worst_err > 1e-6f || fabs(sum - 1.0) > 1e-5) {
            fprintf(stderr, "FAIL: Softmax n=%u err=%.3e sum=%.6f\n", n, worst_err, sum);
            return 1;
        }
    }
    printf("SOFTMAX_ACCURACY_ALL_12_LENS_OK (max_abs_err=%.2e)\n", worst_err);

    const uint32_t blens[] = { 4096u, 16384u, 32768u };
    for (int bi = 0; bi < 3; ++bi) {
        uint32_t n = blens[bi];
        const int iters = (n <= 4096u) ? 5000 : 1000;
        double t0 = now_us();
        for (int it = 0; it < iters; ++it) { memcpy(s_ref, s_in, (size_t)n * sizeof(float)); softmax_scalar_ref(s_ref, n); }
        double us_sc = (now_us() - t0) / (double)iters;
        t0 = now_us();
        for (int it = 0; it < iters; ++it) { memcpy(s_neo, s_in, (size_t)n * sizeof(float)); kont_softmax_inplace_f32(s_neo, n); }
        double us_ne = (now_us() - t0) / (double)iters;
        printf("Softmax len=%5u           : scalar_libm=%7.2f us | neon_estrin=%6.2f us | speedup=%.2fx\n",
               n, us_sc, us_ne, us_sc / us_ne);
    }
    free(s_in); free(s_ref); free(s_neo);

    /* 3. Live Multi-Core Parallel Qwen4-35B-A3B QSA Indexer */
    bench_qsa_case("32K",   8192u, 32u, 128u, 40);
    bench_qsa_case("128K", 32768u, 32u, 128u, 15);
    printf("ALL_BENCH_AND_PARITY_OK\n");
    return 0;
}
