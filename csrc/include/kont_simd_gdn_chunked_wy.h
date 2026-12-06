/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0094 C Mechanism Framework:
 *   Stateless Chunked-WY Gated DeltaNet (GDN) Microkernels with Zero-Rollback
 *   Read-Only Speculative Prefix Commit (targeting Qwen4-35B-A3B 30/40 GDN layers).
 *
 * Extreme Separation Invariants (policy_bits == 0):
 *   - ZERO dynamic heap allocation, ZERO thread spawning, ZERO policy logic.
 *   - Reduces state-matrix sweeps from `4 * T` (serial 2R+2W per token) to
 *     `2` sweeps total (1 read-only eval + 1 write commit) -> 2*T x sweep reduction
 *     (32x at T=16, 64x at T=32).
 *   - Read-only `kont_gdn_wy_eval_head` never mutates `S_0`, allowing exact
 *     speculative prefix commit `commit_len in [0, T]` with ZERO 60 MiB COW copies
 *     and ZERO rollback on rejected draft tokens.
 *   - Backward relative decay `G[t][s] = G[t][s+1] * alpha[s+1]` uses ZERO
 *     divisions and remains exact even under `alpha == 0.0f` hard resets.
 */

#ifndef KONT_SIMD_GDN_CHUNKED_WY_H
#define KONT_SIMD_GDN_CHUNKED_WY_H

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#if !defined(KONT_CPU_FORCE_SCALAR) && (defined(__aarch64__) || defined(_M_ARM64)) && defined(__ARM_NEON)
#include <arm_neon.h>
#define KONT_GDN_WY_USE_NEON 1
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_GDN_WY_MAX_CHUNK 32u
#define KONT_GDN_WY_MAX_DIM   256u

/* =========================================================================
 * 1. Pure-C11 CBMC Contract Guards (Zero-Policy, Formally Verified)
 * ========================================================================= */

static inline int kont_gdn_wy_dims_valid(uint32_t T, uint32_t d_k, uint32_t d_v) {
    return (T >= 1u) && (T <= KONT_GDN_WY_MAX_CHUNK) &&
           (d_k >= 16u) && (d_k <= KONT_GDN_WY_MAX_DIM) && ((d_k & 15u) == 0u) &&
           (d_v >= 16u) && (d_v <= KONT_GDN_WY_MAX_DIM) && ((d_v & 15u) == 0u);
}

static inline int kont_gdn_wy_commit_valid(uint32_t commit_len, uint32_t T) {
    return (T >= 1u) && (T <= KONT_GDN_WY_MAX_CHUNK) && (commit_len <= T);
}

static inline int kont_gdn_wy_head_slice_valid(uint32_t h_lo, uint32_t h_hi, uint32_t n_heads) {
    return (n_heads > 0u) && (h_lo <= h_hi) && (h_hi <= n_heads);
}

static inline uint32_t kont_gdn_wy_sweeps_saved(uint32_t T) {
    return (T >= 1u) ? (4u * T - 2u) : 0u;
}

static inline uint64_t kont_gdn_wy_cow_saved_bytes(uint32_t n_heads, uint32_t d_k, uint32_t d_v) {
    return (uint64_t)n_heads * (uint64_t)d_k * (uint64_t)d_v * 4ULL;
}

static inline uint32_t kont_gdn_wy_gram_bytes(uint32_t T) {
    return 2u * T * T * 4u;
}

/* =========================================================================
 * 2. Internal Vector Dot & Backward Relative Decay Helpers
 * ========================================================================= */

static inline float kont_gdn_wy_dot_f32(const float *a, const float *b, uint32_t n) {
#if defined(KONT_GDN_WY_USE_NEON)
    float32x4_t acc0 = vdupq_n_f32(0.0f);
    float32x4_t acc1 = vdupq_n_f32(0.0f);
    float32x4_t acc2 = vdupq_n_f32(0.0f);
    float32x4_t acc3 = vdupq_n_f32(0.0f);
    uint32_t i = 0u;
    for (; i + 16u <= n; i += 16u) {
        acc0 = vfmaq_f32(acc0, vld1q_f32(a + i +  0u), vld1q_f32(b + i +  0u));
        acc1 = vfmaq_f32(acc1, vld1q_f32(a + i +  4u), vld1q_f32(b + i +  4u));
        acc2 = vfmaq_f32(acc2, vld1q_f32(a + i +  8u), vld1q_f32(b + i +  8u));
        acc3 = vfmaq_f32(acc3, vld1q_f32(a + i + 12u), vld1q_f32(b + i + 12u));
    }
    float32x4_t sum = vaddq_f32(vaddq_f32(acc0, acc1), vaddq_f32(acc2, acc3));
    float res = vaddvq_f32(sum);
    for (; i < n; ++i) res = fmaf(a[i], b[i], res);
    return res;
#else
    float res = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) res = fmaf(a[i], b[i], res);
    return res;
#endif
}

/* Compute cumulative decay `cum_a[t] = prod_{j=0..t} alpha[j]` and
 * division-free backward relative decay `G[t][s] = prod_{j=s+1..t} alpha[j]` (s <= t). */
static inline void kont_gdn_wy_build_decays(const float *alpha, uint32_t T,
                                            float cum_a[KONT_GDN_WY_MAX_CHUNK],
                                            float G[KONT_GDN_WY_MAX_CHUNK][KONT_GDN_WY_MAX_CHUNK]) {
    float acc = 1.0f;
    for (uint32_t t = 0u; t < T; ++t) {
        acc *= alpha[t];
        cum_a[t] = acc;
        G[t][t] = 1.0f;
        for (uint32_t s = t; s > 0u; --s) {
            G[t][s - 1u] = G[t][s] * alpha[s];
        }
    }
}

/* =========================================================================
 * 3. Stateless Read-Only Chunked-WY GDN Head Evaluation (`S_0` Immutable!)
 * ========================================================================= */

static inline void kont_gdn_wy_eval_head(const float *S_ro,
                                         const float *Q,
                                         const float *K,
                                         const float *V,
                                         const float *alpha,
                                         const float *beta,
                                         uint32_t T,
                                         uint32_t d_k,
                                         uint32_t d_v,
                                         float *out_delta,
                                         float *out_o) {
    if (!kont_gdn_wy_dims_valid(T, d_k, d_v)) return;
    float cum_a[KONT_GDN_WY_MAX_CHUNK];
    float G[KONT_GDN_WY_MAX_CHUNK][KONT_GDN_WY_MAX_CHUNK];
    float A[KONT_GDN_WY_MAX_CHUNK][KONT_GDN_WY_MAX_CHUNK];
    float B[KONT_GDN_WY_MAX_CHUNK][KONT_GDN_WY_MAX_CHUNK];
    float P[KONT_GDN_WY_MAX_CHUNK * KONT_GDN_WY_MAX_DIM];
    float R[KONT_GDN_WY_MAX_CHUNK * KONT_GDN_WY_MAX_DIM];

    kont_gdn_wy_build_decays(alpha, T, cum_a, G);

    /* 1. Build L1-resident strictly lower-triangular A[t][s] and lower-triangular B[t][s] */
    for (uint32_t t = 0u; t < T; ++t) {
        const float *kt = K + (size_t)t * (size_t)d_k;
        const float *qt = Q + (size_t)t * (size_t)d_k;
        for (uint32_t s = 0u; s < t; ++s) {
            const float *ks = K + (size_t)s * (size_t)d_k;
            const float gts = G[t][s];
            A[t][s] = gts * kont_gdn_wy_dot_f32(kt, ks, d_k);
            B[t][s] = gts * kont_gdn_wy_dot_f32(qt, ks, d_k);
        }
        B[t][t] = kont_gdn_wy_dot_f32(qt, kt, d_k);
    }

    /* 2. ONE read-only sweep over S_ro: compute P = K * S_ro and R = Q * S_ro
     *    in 16-column L1-resident strips with 4-token register blocking. */
#if defined(KONT_GDN_WY_USE_NEON)
    for (uint32_t j = 0u; j < d_v; j += 16u) {
        uint32_t t = 0u;
        for (; t + 4u <= T; t += 4u) {
            const float *k0 = K + (size_t)(t + 0u) * (size_t)d_k;
            const float *k1 = K + (size_t)(t + 1u) * (size_t)d_k;
            const float *k2 = K + (size_t)(t + 2u) * (size_t)d_k;
            const float *k3 = K + (size_t)(t + 3u) * (size_t)d_k;
            float32x4_t p00 = vdupq_n_f32(0.0f), p01 = vdupq_n_f32(0.0f), p02 = vdupq_n_f32(0.0f), p03 = vdupq_n_f32(0.0f);
            float32x4_t p10 = vdupq_n_f32(0.0f), p11 = vdupq_n_f32(0.0f), p12 = vdupq_n_f32(0.0f), p13 = vdupq_n_f32(0.0f);
            float32x4_t p20 = vdupq_n_f32(0.0f), p21 = vdupq_n_f32(0.0f), p22 = vdupq_n_f32(0.0f), p23 = vdupq_n_f32(0.0f);
            float32x4_t p30 = vdupq_n_f32(0.0f), p31 = vdupq_n_f32(0.0f), p32 = vdupq_n_f32(0.0f), p33 = vdupq_n_f32(0.0f);
            for (uint32_t i = 0u; i < d_k; ++i) {
                const float *sr = S_ro + (size_t)i * (size_t)d_v + j;
                float32x4_t s0 = vld1q_f32(sr +  0u), s1 = vld1q_f32(sr +  4u);
                float32x4_t s2 = vld1q_f32(sr +  8u), s3 = vld1q_f32(sr + 12u);
                float32x4_t vk0 = vdupq_n_f32(k0[i]);
                p00 = vfmaq_f32(p00, s0, vk0); p01 = vfmaq_f32(p01, s1, vk0);
                p02 = vfmaq_f32(p02, s2, vk0); p03 = vfmaq_f32(p03, s3, vk0);
                float32x4_t vk1 = vdupq_n_f32(k1[i]);
                p10 = vfmaq_f32(p10, s0, vk1); p11 = vfmaq_f32(p11, s1, vk1);
                p12 = vfmaq_f32(p12, s2, vk1); p13 = vfmaq_f32(p13, s3, vk1);
                float32x4_t vk2 = vdupq_n_f32(k2[i]);
                p20 = vfmaq_f32(p20, s0, vk2); p21 = vfmaq_f32(p21, s1, vk2);
                p22 = vfmaq_f32(p22, s2, vk2); p23 = vfmaq_f32(p23, s3, vk2);
                float32x4_t vk3 = vdupq_n_f32(k3[i]);
                p30 = vfmaq_f32(p30, s0, vk3); p31 = vfmaq_f32(p31, s1, vk3);
                p32 = vfmaq_f32(p32, s2, vk3); p33 = vfmaq_f32(p33, s3, vk3);
            }
            float *dp0 = P + (size_t)(t + 0u) * (size_t)d_v + j;
            float *dp1 = P + (size_t)(t + 1u) * (size_t)d_v + j;
            float *dp2 = P + (size_t)(t + 2u) * (size_t)d_v + j;
            float *dp3 = P + (size_t)(t + 3u) * (size_t)d_v + j;
            vst1q_f32(dp0 + 0u, p00); vst1q_f32(dp0 + 4u, p01); vst1q_f32(dp0 + 8u, p02); vst1q_f32(dp0 + 12u, p03);
            vst1q_f32(dp1 + 0u, p10); vst1q_f32(dp1 + 4u, p11); vst1q_f32(dp1 + 8u, p12); vst1q_f32(dp1 + 12u, p13);
            vst1q_f32(dp2 + 0u, p20); vst1q_f32(dp2 + 4u, p21); vst1q_f32(dp2 + 8u, p22); vst1q_f32(dp2 + 12u, p23);
            vst1q_f32(dp3 + 0u, p30); vst1q_f32(dp3 + 4u, p31); vst1q_f32(dp3 + 8u, p32); vst1q_f32(dp3 + 12u, p33);

            const float *q0 = Q + (size_t)(t + 0u) * (size_t)d_k;
            const float *q1 = Q + (size_t)(t + 1u) * (size_t)d_k;
            const float *q2 = Q + (size_t)(t + 2u) * (size_t)d_k;
            const float *q3 = Q + (size_t)(t + 3u) * (size_t)d_k;
            p00 = vdupq_n_f32(0.0f); p01 = vdupq_n_f32(0.0f); p02 = vdupq_n_f32(0.0f); p03 = vdupq_n_f32(0.0f);
            p10 = vdupq_n_f32(0.0f); p11 = vdupq_n_f32(0.0f); p12 = vdupq_n_f32(0.0f); p13 = vdupq_n_f32(0.0f);
            p20 = vdupq_n_f32(0.0f); p21 = vdupq_n_f32(0.0f); p22 = vdupq_n_f32(0.0f); p23 = vdupq_n_f32(0.0f);
            p30 = vdupq_n_f32(0.0f); p31 = vdupq_n_f32(0.0f); p32 = vdupq_n_f32(0.0f); p33 = vdupq_n_f32(0.0f);
            for (uint32_t i = 0u; i < d_k; ++i) {
                const float *sr = S_ro + (size_t)i * (size_t)d_v + j;
                float32x4_t s0 = vld1q_f32(sr +  0u), s1 = vld1q_f32(sr +  4u);
                float32x4_t s2 = vld1q_f32(sr +  8u), s3 = vld1q_f32(sr + 12u);
                float32x4_t vq0 = vdupq_n_f32(q0[i]);
                p00 = vfmaq_f32(p00, s0, vq0); p01 = vfmaq_f32(p01, s1, vq0);
                p02 = vfmaq_f32(p02, s2, vq0); p03 = vfmaq_f32(p03, s3, vq0);
                float32x4_t vq1 = vdupq_n_f32(q1[i]);
                p10 = vfmaq_f32(p10, s0, vq1); p11 = vfmaq_f32(p11, s1, vq1);
                p12 = vfmaq_f32(p12, s2, vq1); p13 = vfmaq_f32(p13, s3, vq1);
                float32x4_t vq2 = vdupq_n_f32(q2[i]);
                p20 = vfmaq_f32(p20, s0, vq2); p21 = vfmaq_f32(p21, s1, vq2);
                p22 = vfmaq_f32(p22, s2, vq2); p23 = vfmaq_f32(p23, s3, vq2);
                float32x4_t vq3 = vdupq_n_f32(q3[i]);
                p30 = vfmaq_f32(p30, s0, vq3); p31 = vfmaq_f32(p31, s1, vq3);
                p32 = vfmaq_f32(p32, s2, vq3); p33 = vfmaq_f32(p33, s3, vq3);
            }
            float *dr0 = R + (size_t)(t + 0u) * (size_t)d_v + j;
            float *dr1 = R + (size_t)(t + 1u) * (size_t)d_v + j;
            float *dr2 = R + (size_t)(t + 2u) * (size_t)d_v + j;
            float *dr3 = R + (size_t)(t + 3u) * (size_t)d_v + j;
            vst1q_f32(dr0 + 0u, p00); vst1q_f32(dr0 + 4u, p01); vst1q_f32(dr0 + 8u, p02); vst1q_f32(dr0 + 12u, p03);
            vst1q_f32(dr1 + 0u, p10); vst1q_f32(dr1 + 4u, p11); vst1q_f32(dr1 + 8u, p12); vst1q_f32(dr1 + 12u, p13);
            vst1q_f32(dr2 + 0u, p20); vst1q_f32(dr2 + 4u, p21); vst1q_f32(dr2 + 8u, p22); vst1q_f32(dr2 + 12u, p23);
            vst1q_f32(dr3 + 0u, p30); vst1q_f32(dr3 + 4u, p31); vst1q_f32(dr3 + 8u, p32); vst1q_f32(dr3 + 12u, p33);
        }
        for (; t < T; ++t) {
            const float *kt = K + (size_t)t * (size_t)d_k;
            const float *qt = Q + (size_t)t * (size_t)d_k;
            float32x4_t p0 = vdupq_n_f32(0.0f), p1 = vdupq_n_f32(0.0f), p2 = vdupq_n_f32(0.0f), p3 = vdupq_n_f32(0.0f);
            float32x4_t r0 = vdupq_n_f32(0.0f), r1 = vdupq_n_f32(0.0f), r2 = vdupq_n_f32(0.0f), r3 = vdupq_n_f32(0.0f);
            for (uint32_t i = 0u; i < d_k; ++i) {
                const float *sr = S_ro + (size_t)i * (size_t)d_v + j;
                float32x4_t s0 = vld1q_f32(sr +  0u), s1 = vld1q_f32(sr +  4u);
                float32x4_t s2 = vld1q_f32(sr +  8u), s3 = vld1q_f32(sr + 12u);
                float32x4_t vk = vdupq_n_f32(kt[i]), vq = vdupq_n_f32(qt[i]);
                p0 = vfmaq_f32(p0, s0, vk); p1 = vfmaq_f32(p1, s1, vk);
                p2 = vfmaq_f32(p2, s2, vk); p3 = vfmaq_f32(p3, s3, vk);
                r0 = vfmaq_f32(r0, s0, vq); r1 = vfmaq_f32(r1, s1, vq);
                r2 = vfmaq_f32(r2, s2, vq); r3 = vfmaq_f32(r3, s3, vq);
            }
            float *dp = P + (size_t)t * (size_t)d_v + j;
            float *dr = R + (size_t)t * (size_t)d_v + j;
            vst1q_f32(dp + 0u, p0); vst1q_f32(dp + 4u, p1); vst1q_f32(dp + 8u, p2); vst1q_f32(dp + 12u, p3);
            vst1q_f32(dr + 0u, r0); vst1q_f32(dr + 4u, r1); vst1q_f32(dr + 8u, r2); vst1q_f32(dr + 12u, r3);
        }
    }
#else
    for (uint32_t t = 0u; t < T; ++t) {
        const float *kt = K + (size_t)t * (size_t)d_k;
        const float *qt = Q + (size_t)t * (size_t)d_k;
        float *dp = P + (size_t)t * (size_t)d_v;
        float *dr = R + (size_t)t * (size_t)d_v;
        for (uint32_t j = 0u; j < d_v; ++j) {
            float ps = 0.0f, rs = 0.0f;
            for (uint32_t i = 0u; i < d_k; ++i) {
                float sv = S_ro[(size_t)i * (size_t)d_v + j];
                ps = fmaf(sv, kt[i], ps);
                rs = fmaf(sv, qt[i], rs);
            }
            dp[j] = ps;
            dr[j] = rs;
        }
    }
#endif

    /* 3. L1-resident forward triangular solve for delta[0..T-1] and outputs out_o[0..T-1] */
    for (uint32_t t = 0u; t < T; ++t) {
        const float ct = cum_a[t];
        const float bt = beta[t];
        const float *vt = V + (size_t)t * (size_t)d_v;
        const float *pt = P + (size_t)t * (size_t)d_v;
        float *dt = out_delta + (size_t)t * (size_t)d_v;
#if defined(KONT_GDN_WY_USE_NEON)
        const float32x4_t vct = vdupq_n_f32(ct);
        const float32x4_t vbt = vdupq_n_f32(bt);
        for (uint32_t j = 0u; j < d_v; j += 16u) {
            float32x4_t pr0 = vmulq_f32(vct, vld1q_f32(pt + j +  0u));
            float32x4_t pr1 = vmulq_f32(vct, vld1q_f32(pt + j +  4u));
            float32x4_t pr2 = vmulq_f32(vct, vld1q_f32(pt + j +  8u));
            float32x4_t pr3 = vmulq_f32(vct, vld1q_f32(pt + j + 12u));
            for (uint32_t s = 0u; s < t; ++s) {
                const float *ds = out_delta + (size_t)s * (size_t)d_v + j;
                const float32x4_t va = vdupq_n_f32(A[t][s]);
                pr0 = vfmaq_f32(pr0, va, vld1q_f32(ds +  0u));
                pr1 = vfmaq_f32(pr1, va, vld1q_f32(ds +  4u));
                pr2 = vfmaq_f32(pr2, va, vld1q_f32(ds +  8u));
                pr3 = vfmaq_f32(pr3, va, vld1q_f32(ds + 12u));
            }
            vst1q_f32(dt + j +  0u, vmulq_f32(vbt, vsubq_f32(vld1q_f32(vt + j +  0u), pr0)));
            vst1q_f32(dt + j +  4u, vmulq_f32(vbt, vsubq_f32(vld1q_f32(vt + j +  4u), pr1)));
            vst1q_f32(dt + j +  8u, vmulq_f32(vbt, vsubq_f32(vld1q_f32(vt + j +  8u), pr2)));
            vst1q_f32(dt + j + 12u, vmulq_f32(vbt, vsubq_f32(vld1q_f32(vt + j + 12u), pr3)));
        }
#else
        for (uint32_t j = 0u; j < d_v; ++j) {
            float pred = ct * pt[j];
            for (uint32_t s = 0u; s < t; ++s) {
                pred = fmaf(A[t][s], out_delta[(size_t)s * (size_t)d_v + j], pred);
            }
            dt[j] = bt * (vt[j] - pred);
        }
#endif
    }

    for (uint32_t t = 0u; t < T; ++t) {
        const float ct = cum_a[t];
        const float *rt = R + (size_t)t * (size_t)d_v;
        float *ot = out_o + (size_t)t * (size_t)d_v;
#if defined(KONT_GDN_WY_USE_NEON)
        const float32x4_t vct = vdupq_n_f32(ct);
        for (uint32_t j = 0u; j < d_v; j += 16u) {
            float32x4_t o0 = vmulq_f32(vct, vld1q_f32(rt + j +  0u));
            float32x4_t o1 = vmulq_f32(vct, vld1q_f32(rt + j +  4u));
            float32x4_t o2 = vmulq_f32(vct, vld1q_f32(rt + j +  8u));
            float32x4_t o3 = vmulq_f32(vct, vld1q_f32(rt + j + 12u));
            for (uint32_t s = 0u; s <= t; ++s) {
                const float *ds = out_delta + (size_t)s * (size_t)d_v + j;
                const float32x4_t vb = vdupq_n_f32(B[t][s]);
                o0 = vfmaq_f32(o0, vb, vld1q_f32(ds +  0u));
                o1 = vfmaq_f32(o1, vb, vld1q_f32(ds +  4u));
                o2 = vfmaq_f32(o2, vb, vld1q_f32(ds +  8u));
                o3 = vfmaq_f32(o3, vb, vld1q_f32(ds + 12u));
            }
            vst1q_f32(ot + j +  0u, o0); vst1q_f32(ot + j +  4u, o1);
            vst1q_f32(ot + j +  8u, o2); vst1q_f32(ot + j + 12u, o3);
        }
#else
        for (uint32_t j = 0u; j < d_v; ++j) {
            float acc = ct * rt[j];
            for (uint32_t s = 0u; s <= t; ++s) {
                acc = fmaf(B[t][s], out_delta[(size_t)s * (size_t)d_v + j], acc);
            }
            ot[j] = acc;
        }
#endif
    }
}

/* =========================================================================
 * 4. Stateless Single-Sweep Prefix Commit (`commit_len in [0, T]`)
 * ========================================================================= */

static inline void kont_gdn_wy_commit_prefix_head(float *S_rw,
                                                  const float *K,
                                                  const float *delta,
                                                  const float *alpha,
                                                  uint32_t T,
                                                  uint32_t commit_len,
                                                  uint32_t d_k,
                                                  uint32_t d_v) {
    if (!kont_gdn_wy_dims_valid(T, d_k, d_v) || !kont_gdn_wy_commit_valid(commit_len, T)) return;
    if (commit_len == 0u) return; /* Zero-rollback speculative rejection! */

    /* Relative decay to final committed step `a - 1` (division-free) */
    const uint32_t last = commit_len - 1u;
    float w_decay[KONT_GDN_WY_MAX_CHUNK];
    w_decay[last] = 1.0f;
    for (uint32_t s = last; s > 0u; --s) {
        w_decay[s - 1u] = w_decay[s] * alpha[s];
    }
    const float g_final = w_decay[0] * alpha[0];

    /* Pre-scale K_tilde[s, i] = w_decay[s] * K[s, i] into L1 stack buffer */
    float K_tilde[KONT_GDN_WY_MAX_CHUNK * KONT_GDN_WY_MAX_DIM];
    for (uint32_t s = 0u; s < commit_len; ++s) {
        const float wd = w_decay[s];
        const float *ks = K + (size_t)s * (size_t)d_k;
        float *kt = K_tilde + (size_t)s * (size_t)d_k;
        for (uint32_t i = 0u; i < d_k; ++i) kt[i] = wd * ks[i];
    }

    /* ONE single read-modify-write sweep over S_rw (4-row i-blocked x 16-col L1 strips:
     * loads each `delta[s, j..j+15]` ONCE for 4 rows of S -> 4x fewer delta loads!) */
#if defined(KONT_GDN_WY_USE_NEON)
    const float32x4_t vgf = vdupq_n_f32(g_final);
    for (uint32_t j = 0u; j < d_v; j += 16u) {
        for (uint32_t i = 0u; i < d_k; i += 4u) {
            float *sr0 = S_rw + (size_t)(i + 0u) * (size_t)d_v + j;
            float *sr1 = S_rw + (size_t)(i + 1u) * (size_t)d_v + j;
            float *sr2 = S_rw + (size_t)(i + 2u) * (size_t)d_v + j;
            float *sr3 = S_rw + (size_t)(i + 3u) * (size_t)d_v + j;
            float32x4_t r00 = vmulq_f32(vgf, vld1q_f32(sr0 +  0u)), r01 = vmulq_f32(vgf, vld1q_f32(sr0 +  4u));
            float32x4_t r02 = vmulq_f32(vgf, vld1q_f32(sr0 +  8u)), r03 = vmulq_f32(vgf, vld1q_f32(sr0 + 12u));
            float32x4_t r10 = vmulq_f32(vgf, vld1q_f32(sr1 +  0u)), r11 = vmulq_f32(vgf, vld1q_f32(sr1 +  4u));
            float32x4_t r12 = vmulq_f32(vgf, vld1q_f32(sr1 +  8u)), r13 = vmulq_f32(vgf, vld1q_f32(sr1 + 12u));
            float32x4_t r20 = vmulq_f32(vgf, vld1q_f32(sr2 +  0u)), r21 = vmulq_f32(vgf, vld1q_f32(sr2 +  4u));
            float32x4_t r22 = vmulq_f32(vgf, vld1q_f32(sr2 +  8u)), r23 = vmulq_f32(vgf, vld1q_f32(sr2 + 12u));
            float32x4_t r30 = vmulq_f32(vgf, vld1q_f32(sr3 +  0u)), r31 = vmulq_f32(vgf, vld1q_f32(sr3 +  4u));
            float32x4_t r32 = vmulq_f32(vgf, vld1q_f32(sr3 +  8u)), r33 = vmulq_f32(vgf, vld1q_f32(sr3 + 12u));
            for (uint32_t s = 0u; s < commit_len; ++s) {
                const float *ds = delta + (size_t)s * (size_t)d_v + j;
                const float *kt = K_tilde + (size_t)s * (size_t)d_k + i;
                float32x4_t d0 = vld1q_f32(ds +  0u), d1 = vld1q_f32(ds +  4u);
                float32x4_t d2 = vld1q_f32(ds +  8u), d3 = vld1q_f32(ds + 12u);
                float32x4_t kv = vld1q_f32(kt);
                r00 = vfmaq_laneq_f32(r00, d0, kv, 0); r01 = vfmaq_laneq_f32(r01, d1, kv, 0);
                r02 = vfmaq_laneq_f32(r02, d2, kv, 0); r03 = vfmaq_laneq_f32(r03, d3, kv, 0);
                r10 = vfmaq_laneq_f32(r10, d0, kv, 1); r11 = vfmaq_laneq_f32(r11, d1, kv, 1);
                r12 = vfmaq_laneq_f32(r12, d2, kv, 1); r13 = vfmaq_laneq_f32(r13, d3, kv, 1);
                r20 = vfmaq_laneq_f32(r20, d0, kv, 2); r21 = vfmaq_laneq_f32(r21, d1, kv, 2);
                r22 = vfmaq_laneq_f32(r22, d2, kv, 2); r23 = vfmaq_laneq_f32(r23, d3, kv, 2);
                r30 = vfmaq_laneq_f32(r30, d0, kv, 3); r31 = vfmaq_laneq_f32(r31, d1, kv, 3);
                r32 = vfmaq_laneq_f32(r32, d2, kv, 3); r33 = vfmaq_laneq_f32(r33, d3, kv, 3);
            }
            vst1q_f32(sr0 +  0u, r00); vst1q_f32(sr0 +  4u, r01); vst1q_f32(sr0 +  8u, r02); vst1q_f32(sr0 + 12u, r03);
            vst1q_f32(sr1 +  0u, r10); vst1q_f32(sr1 +  4u, r11); vst1q_f32(sr1 +  8u, r12); vst1q_f32(sr1 + 12u, r13);
            vst1q_f32(sr2 +  0u, r20); vst1q_f32(sr2 +  4u, r21); vst1q_f32(sr2 +  8u, r22); vst1q_f32(sr2 + 12u, r23);
            vst1q_f32(sr3 +  0u, r30); vst1q_f32(sr3 +  4u, r31); vst1q_f32(sr3 +  8u, r32); vst1q_f32(sr3 + 12u, r33);
        }
    }
#else
    for (uint32_t i = 0u; i < d_k; ++i) {
        float *sr = S_rw + (size_t)i * (size_t)d_v;
        for (uint32_t j = 0u; j < d_v; ++j) {
            float v = g_final * sr[j];
            for (uint32_t s = 0u; s < commit_len; ++s) {
                v = fmaf(K_tilde[(size_t)s * (size_t)d_k + i],
                         delta[(size_t)s * (size_t)d_v + j], v);
            }
            sr[j] = v;
        }
    }
#endif
}

/* =========================================================================
 * 5. Exact Serial Reference (For Verification & Baseline Roofline)
 * ========================================================================= */

static inline void kont_gdn_serial_ref_head(float *S_rw,
                                            const float *Q,
                                            const float *K,
                                            const float *V,
                                            const float *alpha,
                                            const float *beta,
                                            uint32_t T,
                                            uint32_t d_k,
                                            uint32_t d_v,
                                            float *out_o) {
    for (uint32_t t = 0u; t < T; ++t) {
        const float at = alpha[t], bt = beta[t];
        const float *qt = Q + (size_t)t * (size_t)d_k;
        const float *kt = K + (size_t)t * (size_t)d_k;
        const float *vt = V + (size_t)t * (size_t)d_v;
        float *ot = out_o + (size_t)t * (size_t)d_v;
        for (uint32_t j = 0u; j < d_v; ++j) {
            float pred = 0.0f;
            for (uint32_t i = 0u; i < d_k; ++i) {
                float sd = at * S_rw[(size_t)i * (size_t)d_v + j];
                S_rw[(size_t)i * (size_t)d_v + j] = sd;
                pred = fmaf(sd, kt[i], pred);
            }
            float delta = bt * (vt[j] - pred);
            float ro = 0.0f;
            for (uint32_t i = 0u; i < d_k; ++i) {
                float sn = fmaf(kt[i], delta, S_rw[(size_t)i * (size_t)d_v + j]);
                S_rw[(size_t)i * (size_t)d_v + j] = sn;
                ro = fmaf(sn, qt[i], ro);
            }
            ot[j] = ro;
        }
    }
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_GDN_CHUNKED_WY_H */
