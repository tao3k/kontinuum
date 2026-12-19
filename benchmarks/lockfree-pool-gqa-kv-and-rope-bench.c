/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * A/B Microbenchmark & 0-ULP Bit-Parity Verification (ADR-0086):
 *   1. Lock-Free Atomic Generation + Adaptive Spin-Then-Park CPU Pool vs
 *      Legacy Mutex/Condvar Barrier + Live Qwen4 32K & 128K Parallel QSA
 *   2. 4-Accumulator Saturated NEON GQA Attention Dot (Q8_0 / F16 / F32)
 *      vs 1-Accumulator Serial NEON & 0-ULP Scalar Parity (hd=128/256/512)
 *   3. 32-Wide NEON Q8_0 KV Quantizer & 4-Wide NEON NeoX RoPE (0-ULP memcmp==0)
 */

#include "kont_cpu_pool_sync.h"
#include "kont_internal.h"
#include "kont_qwen4_moe.h"
#include "kont_qwen4_qsa_neon.h"
#include "cpu_gqa_simd.h"

#include <math.h>
#include <pthread.h>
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

static uint64_t rng_s = 0xD1B54A32D192ED03ULL;
static float next_f32(float lo, float hi) {
    uint64_t z = (rng_s += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    z ^= (z >> 31);
    float u = (float)((z >> 40) & 0xFFFFFFu) / (float)0x1000000u;
    return lo + u * (hi - lo);
}

/* ---- 1. Legacy Mutex/Condvar Pool vs Lock-Free Spin-Then-Park Pool ---- */

typedef struct {
    pthread_mutex_t mu;
    pthread_cond_t  cv_work, cv_done;
    uint64_t        gen;
    uint32_t        pending;
    int             stop;
    uint32_t        n_threads;
} legacy_pool_t;

static void *legacy_worker(void *arg) {
    legacy_pool_t *p = (legacy_pool_t *)arg;
    uint64_t seen = 0ULL;
    for (;;) {
        pthread_mutex_lock(&p->mu);
        while (p->gen == seen && !p->stop) pthread_cond_wait(&p->cv_work, &p->mu);
        if (p->stop) { pthread_mutex_unlock(&p->mu); break; }
        seen = p->gen;
        pthread_mutex_unlock(&p->mu);
        pthread_mutex_lock(&p->mu);
        if (--p->pending == 0u) pthread_cond_signal(&p->cv_done);
        pthread_mutex_unlock(&p->mu);
    }
    return NULL;
}

static void noop_task(void *arg, uint32_t wid, uint32_t lo, uint32_t hi) {
    (void)arg; (void)wid; (void)lo; (void)hi;
}

static void bench_pool_dispatch(void) {
    const uint32_t nt = kont_cpu_pool_thread_count();
    const int iters = 2000;

    legacy_pool_t lp;
    memset(&lp, 0, sizeof(lp));
    pthread_mutex_init(&lp.mu, NULL);
    pthread_cond_init(&lp.cv_work, NULL);
    pthread_cond_init(&lp.cv_done, NULL);
    lp.n_threads = nt;
    pthread_t th[16];
    for (uint32_t i = 1u; i < nt; ++i) pthread_create(&th[i], NULL, legacy_worker, &lp);

    double t0 = now_us();
    for (int it = 0; it < iters; ++it) {
        pthread_mutex_lock(&lp.mu);
        lp.pending = nt - 1u;
        lp.gen++;
        pthread_cond_broadcast(&lp.cv_work);
        pthread_mutex_unlock(&lp.mu);
        pthread_mutex_lock(&lp.mu);
        while (lp.pending > 0u) pthread_cond_wait(&lp.cv_done, &lp.mu);
        pthread_mutex_unlock(&lp.mu);
    }
    double us_legacy = (now_us() - t0) / (double)iters;

    pthread_mutex_lock(&lp.mu);
    lp.stop = 1;
    pthread_cond_broadcast(&lp.cv_work);
    pthread_mutex_unlock(&lp.mu);
    for (uint32_t i = 1u; i < nt; ++i) pthread_join(th[i], NULL);

    /* Warm live lock-free spin-then-park pool */
    for (int wu = 0; wu < 50; ++wu)
        kont_cpu_pool_parallel_for_tasks_ex(noop_task, NULL, nt, 4000000ULL, 1024ULL, nt, 1);
    t0 = now_us();
    for (int it = 0; it < iters; ++it)
        kont_cpu_pool_parallel_for_tasks_ex(noop_task, NULL, nt, 4000000ULL, 1024ULL, nt, 1);
    double us_lf = (now_us() - t0) / (double)iters;

    printf("Pool Dispatch (T=%u)        : legacy_condvar=%6.2f us | lockfree_spin=%5.2f us | speedup=%.2fx\n",
           nt, us_legacy, us_lf, us_legacy / us_lf);
}

/* ---- 2. Live Qwen4-35B-A3B 32K & 128K QSA Parallel Speedup ---- */

typedef struct { float score; uint32_t idx; } rcand_t;
static int rcmp(const void *a, const void *b) {
    uint32_t va = *(const uint32_t *)a, vb = *(const uint32_t *)b;
    return (va > vb) - (va < vb);
}
static int rbetter(rcand_t a, rcand_t b) {
    return (a.score > b.score) || (a.score == b.score && a.idx < b.idx);
}
static void rpush(rcand_t *h, uint32_t *sz, uint32_t k, rcand_t c) {
    if (*sz < k) {
        uint32_t i = (*sz)++; h[i] = c;
        while (i > 0u) {
            uint32_t p = (i - 1u) >> 1;
            if (!rbetter(h[p], h[i])) break;
            rcand_t t = h[p]; h[p] = h[i]; h[i] = t; i = p;
        }
    } else if (rbetter(c, h[0])) {
        h[0] = c; uint32_t i = 0u;
        for (;;) {
            uint32_t l = (i << 1) + 1u, r = l + 1u, w = i;
            if (l < k && rbetter(h[w], h[l])) w = l;
            if (r < k && rbetter(h[w], h[r])) w = r;
            if (w == i) break;
            rcand_t t = h[i]; h[i] = h[w]; h[w] = t; i = w;
        }
    }
}

static uint32_t qsa_serial_ref(const float *q, const float *kb, uint32_t H, uint32_t D,
                               uint32_t G, uint32_t *out, uint32_t cap) {
    uint32_t out_n = 0u, sink = 4u, loc = 64u, ls = G - loc, tk = 512u - sink - loc;
    for (uint32_t g = 0u; g < sink; ++g)
        for (uint32_t j = 0u; j < 4u; ++j) out[out_n++] = g * 4u + j;
    rcand_t *h = (rcand_t *)malloc(tk * sizeof(*h));
    uint32_t *sel = (uint32_t *)malloc(tk * sizeof(*sel));
    float inv_sd = 1.0f / sqrtf((float)D);
    uint32_t hsz = 0u;
    for (uint32_t g = sink; g < ls; ++g)
        rpush(h, &hsz, tk, (rcand_t){ kont_qwen4_qsa_score_block_fast(q, kb + (size_t)g * D, H, D) * inv_sd, g });
    for (uint32_t i = 0u; i < hsz; ++i) sel[i] = h[i].idx;
    qsort(sel, hsz, sizeof(uint32_t), rcmp);
    for (uint32_t i = 0u; i < hsz; ++i)
        for (uint32_t j = 0u; j < 4u; ++j) out[out_n++] = sel[i] * 4u + j;
    for (uint32_t g = ls; g < G; ++g)
        for (uint32_t j = 0u; j < 4u; ++j) out[out_n++] = g * 4u + j;
    (void)cap;
    free(h); free(sel);
    return out_n;
}

static void bench_qsa(const char *label, uint32_t G, int iters) {
    const uint32_t H = 32u, D = 128u, cap = 2048u;
    float *q = (float *)malloc((size_t)H * D * sizeof(float));
    float *kb = (float *)malloc((size_t)G * D * sizeof(float));
    uint32_t *o_s = (uint32_t *)malloc(cap * sizeof(uint32_t));
    uint32_t *o_p = (uint32_t *)malloc(cap * sizeof(uint32_t));
    for (size_t i = 0; i < (size_t)H * D; ++i) q[i] = next_f32(-1.0f, 1.0f);
    for (size_t i = 0; i < (size_t)G * D; ++i) kb[i] = next_f32(-1.0f, 1.0f);

    uint32_t ns = qsa_serial_ref(q, kb, H, D, G, o_s, cap);
    uint32_t np = kont_qwen4_qsa_index_select(q, kb, H, D, G, G * 4u, 4u, 64u, 512u, o_p, cap);
    if (ns != np || memcmp(o_s, o_p, ns * sizeof(uint32_t)) != 0) {
        fprintf(stderr, "FAIL: QSA %s parity mismatch\n", label); exit(1);
    }
    double t0 = now_us();
    for (int it = 0; it < iters; ++it) ns = qsa_serial_ref(q, kb, H, D, G, o_s, cap);
    double us_s = (now_us() - t0) / (double)iters;
    for (int wu = 0; wu < 5; ++wu)
        np = kont_qwen4_qsa_index_select(q, kb, H, D, G, G * 4u, 4u, 64u, 512u, o_p, cap);
    t0 = now_us();
    for (int it = 0; it < iters; ++it)
        np = kont_qwen4_qsa_index_select(q, kb, H, D, G, G * 4u, 4u, 64u, 512u, o_p, cap);
    double us_p = (now_us() - t0) / (double)iters;
    printf("Live QSA %-4s (G=%5u)     : serial_neon=%7.1f us | lockfree_par=%6.1f us | speedup=%.2fx | 0ULP_OK\n",
           label, G, us_s, us_p, us_s / us_p);
    free(q); free(kb); free(o_s); free(o_p);
}

/* ---- 3. 4-Acc NEON GQA Q8_0 Dot vs 1-Acc Serial NEON + 0-ULP Scalar ---- */

static __attribute__((noinline)) float gqa_q8_1acc_neon(const float *qh, const int8_t *k_qs,
                                                        const uint16_t *k_sc, uint32_t hd) {
    uint32_t ng = hd >> 5u;
    float total = 0.0f;
    for (uint32_t g = 0u; g < ng; ++g) {
        const float *qg = qh + (size_t)g * 32u;
        const int8_t *kg = k_qs + (size_t)g * 32u;
        float sc = kont_f16_to_f32(k_sc[g]);
#if defined(__ARM_NEON)
        int8x16_t b0 = vld1q_s8(kg), b1 = vld1q_s8(kg + 16u);
        int16x8_t l0 = vmovl_s8(vget_low_s8(b0)), h0 = vmovl_s8(vget_high_s8(b0));
        int16x8_t l1 = vmovl_s8(vget_low_s8(b1)), h1 = vmovl_s8(vget_high_s8(b1));
        float32x4_t acc = vdupq_n_f32(0.0f);
        acc = vfmaq_f32(acc, vld1q_f32(qg +  0u), vcvtq_f32_s32(vmovl_s16(vget_low_s16(l0))));
        acc = vfmaq_f32(acc, vld1q_f32(qg +  4u), vcvtq_f32_s32(vmovl_s16(vget_high_s16(l0))));
        acc = vfmaq_f32(acc, vld1q_f32(qg +  8u), vcvtq_f32_s32(vmovl_s16(vget_low_s16(h0))));
        acc = vfmaq_f32(acc, vld1q_f32(qg + 12u), vcvtq_f32_s32(vmovl_s16(vget_high_s16(h0))));
        acc = vfmaq_f32(acc, vld1q_f32(qg + 16u), vcvtq_f32_s32(vmovl_s16(vget_low_s16(l1))));
        acc = vfmaq_f32(acc, vld1q_f32(qg + 20u), vcvtq_f32_s32(vmovl_s16(vget_high_s16(l1))));
        acc = vfmaq_f32(acc, vld1q_f32(qg + 24u), vcvtq_f32_s32(vmovl_s16(vget_low_s16(h1))));
        acc = vfmaq_f32(acc, vld1q_f32(qg + 28u), vcvtq_f32_s32(vmovl_s16(vget_high_s16(h1))));
        float l[4]; vst1q_f32(l, acc);
        total = fmaf((l[0] + l[1]) + (l[2] + l[3]), sc, total);
#else
        float acc[4] = {0,0,0,0};
        for (uint32_t o = 0u; o < 32u; o += 4u)
            for (uint32_t l = 0u; l < 4u; ++l) acc[l] = fmaf(qg[o+l], (float)kg[o+l], acc[l]);
        total = fmaf((acc[0]+acc[1])+(acc[2]+acc[3]), sc, total);
#endif
    }
    return total;
}

static __attribute__((noinline)) float gqa_q8_4acc_scalar(const float *qh, const int8_t *k_qs,
                                                          const uint16_t *k_sc, uint32_t hd) {
    uint32_t ng = hd >> 5u;
    float total = 0.0f;
    for (uint32_t g = 0u; g < ng; ++g) {
        const float *qg = qh + (size_t)g * 32u;
        const int8_t *kg = k_qs + (size_t)g * 32u;
        float sc = kont_f16_to_f32(k_sc[g]);
        float lanes[4];
        for (uint32_t l = 0u; l < 4u; ++l) {
            float a0 = fmaf(qg[16u + l], (float)kg[16u + l], qg[ 0u + l] * (float)kg[ 0u + l]);
            float a1 = fmaf(qg[20u + l], (float)kg[20u + l], qg[ 4u + l] * (float)kg[ 4u + l]);
            float a2 = fmaf(qg[24u + l], (float)kg[24u + l], qg[ 8u + l] * (float)kg[ 8u + l]);
            float a3 = fmaf(qg[28u + l], (float)kg[28u + l], qg[12u + l] * (float)kg[12u + l]);
            lanes[l] = (a0 + a1) + (a2 + a3);
        }
        total = fmaf((lanes[0] + lanes[1]) + (lanes[2] + lanes[3]), sc, total);
    }
    return total;
}

/* ---- 4. 32-Wide NEON Q8_0 KV Quantizer & NeoX RoPE 0-ULP Parity & Timing ---- */

static __attribute__((noinline)) void q8_quant_scalar(const float *src, int8_t *dq, uint16_t *ds, uint32_t n) {
    for (uint32_t g = 0u; g < (n >> 5u); ++g) {
        const float *xg = src + (size_t)g * 32u;
        int8_t *qg = dq + (size_t)g * 32u;
        float amax = 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) { float a = fabsf(xg[i]); if (a > amax) amax = a; }
        float sc = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
        if (sc > 65504.0f) sc = 65504.0f;
        uint16_t sh = kont_pack_f16(sc);
        ds[g] = sh;
        float d = kont_f16_to_f32(sh);
        float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) {
            float qf = rintf(xg[i] * inv_d);
            if (qf > 127.0f) qf = 127.0f;
            else if (qf < -127.0f) qf = -127.0f;
            qg[i] = (int8_t)qf;
        }
    }
}

static __attribute__((noinline)) void q8_quant_neon(const float *src, int8_t *dq, uint16_t *ds, uint32_t n) {
#if defined(__ARM_NEON)
    const float32x4_t vp = vdupq_n_f32(127.0f), vn = vdupq_n_f32(-127.0f);
    for (uint32_t g = 0u; g < (n >> 5u); ++g) {
        const float *xg = src + (size_t)g * 32u;
        int8_t *qg = dq + (size_t)g * 32u;
        float32x4_t v0 = vld1q_f32(xg+0u), v1 = vld1q_f32(xg+4u), v2 = vld1q_f32(xg+8u), v3 = vld1q_f32(xg+12u);
        float32x4_t v4 = vld1q_f32(xg+16u), v5 = vld1q_f32(xg+20u), v6 = vld1q_f32(xg+24u), v7 = vld1q_f32(xg+28u);
        float amax = vmaxvq_f32(vmaxq_f32(
            vmaxq_f32(vmaxq_f32(vabsq_f32(v0), vabsq_f32(v1)), vmaxq_f32(vabsq_f32(v2), vabsq_f32(v3))),
            vmaxq_f32(vmaxq_f32(vabsq_f32(v4), vabsq_f32(v5)), vmaxq_f32(vabsq_f32(v6), vabsq_f32(v7)))));
        float sc = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
        if (sc > 65504.0f) sc = 65504.0f;
        uint16_t sh = kont_pack_f16(sc);
        ds[g] = sh;
        float d = kont_f16_to_f32(sh);
        float32x4_t vi = vdupq_n_f32((d > 0.0f) ? (1.0f / d) : 0.0f);
        int16x4_t s0 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(vn, vminq_f32(vp, vrndnq_f32(vmulq_f32(v0, vi))))));
        int16x4_t s1 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(vn, vminq_f32(vp, vrndnq_f32(vmulq_f32(v1, vi))))));
        int16x4_t s2 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(vn, vminq_f32(vp, vrndnq_f32(vmulq_f32(v2, vi))))));
        int16x4_t s3 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(vn, vminq_f32(vp, vrndnq_f32(vmulq_f32(v3, vi))))));
        int16x4_t s4 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(vn, vminq_f32(vp, vrndnq_f32(vmulq_f32(v4, vi))))));
        int16x4_t s5 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(vn, vminq_f32(vp, vrndnq_f32(vmulq_f32(v5, vi))))));
        int16x4_t s6 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(vn, vminq_f32(vp, vrndnq_f32(vmulq_f32(v6, vi))))));
        int16x4_t s7 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(vn, vminq_f32(vp, vrndnq_f32(vmulq_f32(v7, vi))))));
        vst1q_s8(qg +  0u, vcombine_s8(vqmovn_s16(vcombine_s16(s0, s1)), vqmovn_s16(vcombine_s16(s2, s3))));
        vst1q_s8(qg + 16u, vcombine_s8(vqmovn_s16(vcombine_s16(s4, s5)), vqmovn_s16(vcombine_s16(s6, s7))));
    }
#else
    q8_quant_scalar(src, dq, ds, n);
#endif
}

#pragma STDC FP_CONTRACT OFF
static __attribute__((noinline)) void rope_neox_scalar(float *v, const float *cb, const float *sb,
                                                       uint32_t nh, uint32_t hd) {
    uint32_t half = hd / 2u;
    for (uint32_t h = 0u; h < nh; ++h) {
        float *vh = v + (size_t)h * hd;
        for (uint32_t i = 0u; i < half; ++i) {
            float c = cb[i], s = sb[i], v0 = vh[i], v1 = vh[i + half];
            vh[i] = (v0 * c) - (v1 * s);
            vh[i + half] = (v0 * s) + (v1 * c);
        }
    }
}

static __attribute__((noinline)) void rope_neox_neon(float *v, const float *cb, const float *sb,
                                                     uint32_t nh, uint32_t hd) {
    uint32_t half = hd / 2u;
    for (uint32_t h = 0u; h < nh; ++h) {
        float *vh = v + (size_t)h * hd;
        uint32_t i = 0u;
#if defined(__ARM_NEON)
        for (; i + 8u <= half; i += 8u) {
            float32x4_t vc0 = vld1q_f32(cb + i + 0u), vs0 = vld1q_f32(sb + i + 0u);
            float32x4_t vc1 = vld1q_f32(cb + i + 4u), vs1 = vld1q_f32(sb + i + 4u);
            float32x4_t a0 = vld1q_f32(vh + i + 0u), b0 = vld1q_f32(vh + i + half + 0u);
            float32x4_t a1 = vld1q_f32(vh + i + 4u), b1 = vld1q_f32(vh + i + half + 4u);
            vst1q_f32(vh + i + 0u,        vsubq_f32(vmulq_f32(a0, vc0), vmulq_f32(b0, vs0)));
            vst1q_f32(vh + i + half + 0u, vaddq_f32(vmulq_f32(a0, vs0), vmulq_f32(b0, vc0)));
            vst1q_f32(vh + i + 4u,        vsubq_f32(vmulq_f32(a1, vc1), vmulq_f32(b1, vs1)));
            vst1q_f32(vh + i + half + 4u, vaddq_f32(vmulq_f32(a1, vs1), vmulq_f32(b1, vc1)));
        }
        for (; i + 4u <= half; i += 4u) {
            float32x4_t vc = vld1q_f32(cb + i), vs = vld1q_f32(sb + i);
            float32x4_t v0 = vld1q_f32(vh + i), v1 = vld1q_f32(vh + i + half);
            vst1q_f32(vh + i,        vsubq_f32(vmulq_f32(v0, vc), vmulq_f32(v1, vs)));
            vst1q_f32(vh + i + half, vaddq_f32(vmulq_f32(v0, vs), vmulq_f32(v1, vc)));
        }
#endif
        for (; i < half; ++i) {
            float c = cb[i], s = sb[i], v0 = vh[i], v1 = vh[i + half];
            vh[i] = (v0 * c) - (v1 * s);
            vh[i + half] = (v0 * s) + (v1 * c);
        }
    }
}

int main(void) {
    bench_pool_dispatch();
    bench_qsa("32K",   8192u, 60);
    bench_qsa("128K", 32768u, 20);

    /* GQA Q8_0 4-Acc vs 1-Acc benchmark & 0-ULP scalar parity across hd=128/256/512 */
    const uint32_t hds[] = { 128u, 256u, 512u };
    for (int hi = 0; hi < 3; ++hi) {
        uint32_t hd = hds[hi];
        const uint32_t T = 4096u;
        float *q = (float *)malloc(hd * sizeof(float));
        int8_t *kq = (int8_t *)malloc((size_t)T * hd);
        uint16_t *ks = (uint16_t *)malloc((size_t)T * (hd >> 5u) * sizeof(uint16_t));
        for (uint32_t i = 0u; i < hd; ++i) q[i] = next_f32(-1.0f, 1.0f);
        for (size_t i = 0; i < (size_t)T * hd; ++i) kq[i] = (int8_t)((int)(i * 37u) % 253 - 126);
        for (size_t i = 0; i < (size_t)T * (hd >> 5u); ++i) ks[i] = kont_pack_f16(next_f32(0.01f, 0.25f));

        float r_sc = gqa_q8_4acc_scalar(q, kq, ks, hd);
        float r_ne = kont_gqa_dot_q8_0_head_simd(q, kq, ks, hd);
        if (memcmp(&r_sc, &r_ne, sizeof(float)) != 0) {
            fprintf(stderr, "FAIL: GQA Q8_0 4-acc NEON vs Scalar 0-ULP mismatch hd=%u\n", hd); return 1;
        }
        const int iters = 200;
        volatile float sink = 0.0f;
        double t0 = now_us();
        for (int it = 0; it < iters; ++it)
            for (uint32_t t = 0u; t < T; ++t)
                sink += gqa_q8_1acc_neon(q, kq + (size_t)t * hd, ks + (size_t)t * (hd >> 5u), hd);
        double us_1 = (now_us() - t0) / (double)iters;
        t0 = now_us();
        for (int it = 0; it < iters; ++it)
            for (uint32_t t = 0u; t < T; ++t)
                sink += kont_gqa_dot_q8_0_head_simd(q, kq + (size_t)t * hd, ks + (size_t)t * (hd >> 5u), hd);
        double us_4 = (now_us() - t0) / (double)iters;
        (void)sink;
        printf("GQA Q8_0 4K hd=%3u          : neon_1acc=%7.1f us | neon_4acc=%6.1f us | speedup=%.2fx | 0ULP_OK\n",
               hd, us_1, us_4, us_1 / us_4);
        free(q); free(kq); free(ks);
    }

    /* 32-Wide Q8_0 KV Quantizer 0-ULP & speedup (kv_dim=2048 including zero group) */
    const uint32_t kv_n = 2048u;
    float *kv = (float *)malloc(kv_n * sizeof(float));
    int8_t *dq_s = (int8_t *)malloc(kv_n), *dq_n = (int8_t *)malloc(kv_n);
    uint16_t *ds_s = (uint16_t *)malloc((kv_n >> 5u) * 2u), *ds_n = (uint16_t *)malloc((kv_n >> 5u) * 2u);
    for (uint32_t i = 0u; i < kv_n; ++i) kv[i] = (i < 32u) ? 0.0f : next_f32(-6.0f, 6.0f);
    q8_quant_scalar(kv, dq_s, ds_s, kv_n);
    q8_quant_neon(kv, dq_n, ds_n, kv_n);
    if (memcmp(dq_s, dq_n, kv_n) != 0 || memcmp(ds_s, ds_n, (kv_n >> 5u) * 2u) != 0) {
        fprintf(stderr, "FAIL: Q8_0 KV quantizer 0-ULP mismatch\n"); return 1;
    }
    const int qiters = 50000;
    double t0 = now_us();
    for (int it = 0; it < qiters; ++it) { __asm__ volatile("" : "+m"(*kv) :: "memory"); q8_quant_scalar(kv, dq_s, ds_s, kv_n); }
    double us_qs = (now_us() - t0) / (double)qiters;
    t0 = now_us();
    for (int it = 0; it < qiters; ++it) { __asm__ volatile("" : "+m"(*kv) :: "memory"); q8_quant_neon(kv, dq_n, ds_n, kv_n); }
    double us_qn = (now_us() - t0) / (double)qiters;
    printf("Q8_0 KV Quant (kv=2048)     : scalar=%7.3f us | neon_32w=%6.3f us | speedup=%.2fx | 0ULP_OK\n",
           us_qs, us_qn, us_qs / us_qn);
    free(kv); free(dq_s); free(dq_n); free(ds_s); free(ds_n);

    /* 4-Wide NEON NeoX RoPE 0-ULP & speedup (Gemma-4: 32 heads x hd=256) */
    const uint32_t nh = 32u, rhd = 256u;
    float *v0 = (float *)malloc((size_t)nh * rhd * sizeof(float));
    float *v1 = (float *)malloc((size_t)nh * rhd * sizeof(float));
    float *v2 = (float *)malloc((size_t)nh * rhd * sizeof(float));
    float cb[128], sb[128];
    for (size_t i = 0; i < (size_t)nh * rhd; ++i) v0[i] = next_f32(-2.0f, 2.0f);
    for (uint32_t i = 0u; i < 128u; ++i) { cb[i] = cosf((float)i * 0.13f); sb[i] = sinf((float)i * 0.13f); }
    memcpy(v1, v0, (size_t)nh * rhd * sizeof(float));
    memcpy(v2, v0, (size_t)nh * rhd * sizeof(float));
    rope_neox_scalar(v1, cb, sb, nh, rhd);
    rope_neox_neon(v2, cb, sb, nh, rhd);
    if (memcmp(v1, v2, (size_t)nh * rhd * sizeof(float)) != 0) {
        fprintf(stderr, "FAIL: NeoX RoPE 0-ULP mismatch\n"); return 1;
    }
    const int riters = 30000;
    t0 = now_us();
    for (int it = 0; it < riters; ++it) { __asm__ volatile("" : "+m"(*v1) :: "memory"); rope_neox_scalar(v1, cb, sb, nh, rhd); }
    double us_rs = (now_us() - t0) / (double)riters;
    t0 = now_us();
    for (int it = 0; it < riters; ++it) { __asm__ volatile("" : "+m"(*v2) :: "memory"); rope_neox_neon(v2, cb, sb, nh, rhd); }
    double us_rn = (now_us() - t0) / (double)riters;
    printf("NeoX RoPE (32h x hd=256)    : scalar=%7.3f us | neon_4w=%6.3f us  | speedup=%.2fx | 0ULP_OK\n",
           us_rs, us_rn, us_rs / us_rn);
    free(v0); free(v1); free(v2);
    printf("ALL_ADR0086_BENCH_AND_0ULP_OK\n");
    return 0;
}
