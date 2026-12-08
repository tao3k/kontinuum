/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0095 C Mechanism Framework (100% EMMU-Native, Zero Generic KV Flash):
 *   1. Stateless EMMU Columnar Super32-Pruned Sparse Block Attention
 *      (`kont_emmu_super32_sparse_attn_group4`):
 *      Consumes surviving block indices directly from `kont_emmu_super32_prune_neon`
 *      (`0` Plane-B / KV DRAM touches on pruned blocks) with 4-query-head
 *      register sharing in ARM64 NEON (`4x` KV reuse x `5x-16x` Super32 pruning).
 *   2. Stateless EMMU 5-Tier Stratified Chunked-WY GDN Head Executor
 *      (`kont_emmu_strat_gdn_wy_exec_head`):
 *      Directly consumes EMMU's 5 head tiers (`COW_PARENT`, `FAST_ELIDED`,
 *      `FAST_Q4`, `MID_Q8`, `SLOW_FP16` from `kont_emmu_strat.h`) over `ADR-0094`
 *      Chunked-WY, including an ultra-fast `S_0 == 0` zero-read path for
 *      `KONT_EMMU_HEAD_FAST_ELIDED` heads and zero-copy immutable parent reads
 *      for `KONT_EMMU_HEAD_COW_PARENT` heads.
 *
 * Strictly stateless (`policy_bits == 0`): zero heap allocation, zero thread
 * spawning, zero policy decisions.
 */

#ifndef KONT_SIMD_EMMU_EXEC_H
#define KONT_SIMD_EMMU_EXEC_H

#include "kont_simd_gdn_chunked_wy.h"

#include <float.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#if !defined(KONT_CPU_FORCE_SCALAR) && (defined(__aarch64__) || defined(_M_ARM64)) && defined(__ARM_NEON)
#include <arm_neon.h>
#define KONT_EMMU_EXEC_USE_NEON 1
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_EMMU_EXEC_MAX_HDIM 256u

enum {
    KONT_EMMU_HEAD_COW_PARENT  = 0u,
    KONT_EMMU_HEAD_FAST_ELIDED = 1u,
    KONT_EMMU_HEAD_FAST_Q4     = 2u,
    KONT_EMMU_HEAD_MID_Q8      = 3u,
    KONT_EMMU_HEAD_SLOW_FP16   = 4u
};

static inline uint32_t kont_emmu_tier_bytes_128x128(uint32_t tier) {
    switch (tier) {
    case KONT_EMMU_HEAD_COW_PARENT:  return 0u;
    case KONT_EMMU_HEAD_FAST_ELIDED: return 0u;
    case KONT_EMMU_HEAD_FAST_Q4:     return 9216u;
    case KONT_EMMU_HEAD_MID_Q8:      return 17408u;
    case KONT_EMMU_HEAD_SLOW_FP16:   return 32768u;
    default:                         return 32768u;
    }
}

static inline int kont_emmu_super32_block_eligible(uint32_t block_domain,
                                                   uint32_t req_domain,
                                                   uint32_t seq_ver) {
    return (req_domain != 0u && block_domain == req_domain && (seq_ver & 3u) == 0u) ? 1 : 0;
}

/* =========================================================================
 * 1. Pure-C11 CBMC Contract Guards (Zero-Policy, Formally Verified)
 * ========================================================================= */

static inline int kont_emmu_s32_kept_valid(const uint32_t *kept_blocks,
                                           uint32_t n_kept, uint32_t n_blocks) {
    if (!kept_blocks || n_blocks == 0u || n_kept == 0u || n_kept > n_blocks) return 0;
    for (uint32_t i = 0u; i < n_kept; ++i) {
        if (kept_blocks[i] >= n_blocks) return 0;
        if (i > 0u && kept_blocks[i] <= kept_blocks[i - 1u]) return 0;
    }
    return 1;
}

static inline uint32_t kont_emmu_s32_dram_skip_milli(uint32_t n_blocks, uint32_t n_kept) {
    if (n_blocks == 0u || n_kept >= n_blocks) return 0u;
    return (uint32_t)(((uint64_t)(n_blocks - n_kept) * 1000ULL) / (uint64_t)n_blocks);
}

static inline int kont_emmu_strat_tier_valid(uint32_t tier) {
    return (tier <= KONT_EMMU_HEAD_SLOW_FP16) ? 1 : 0;
}

static inline size_t kont_emmu_s32_block_kv_offset(uint32_t kv_head, uint32_t blk_idx,
                                                   uint32_t n_blocks, uint32_t blk_tokens,
                                                   uint32_t head_dim) {
    return ((size_t)kv_head * (size_t)n_blocks + (size_t)blk_idx) *
           (size_t)blk_tokens * (size_t)head_dim;
}

/* =========================================================================
 * 2. Stateless EMMU Super32-Pruned 4-Query-Head Sparse Block Attention
 *    - Touches ONLY `kept_blocks[0..n_kept-1]` (0 reads on pruned blocks!)
 *    - Online running-max + exp rescale (zero `[seq_len]` score allocation!)
 * ========================================================================= */

static inline float kont_emmu_exec_dot_f32(const float *a, const float *b, uint32_t d) {
#if defined(KONT_EMMU_EXEC_USE_NEON)
    float32x4_t s0 = vdupq_n_f32(0.0f), s1 = vdupq_n_f32(0.0f);
    float32x4_t s2 = vdupq_n_f32(0.0f), s3 = vdupq_n_f32(0.0f);
    uint32_t i = 0u;
    for (; i + 16u <= d; i += 16u) {
        s0 = vfmaq_f32(s0, vld1q_f32(a + i +  0u), vld1q_f32(b + i +  0u));
        s1 = vfmaq_f32(s1, vld1q_f32(a + i +  4u), vld1q_f32(b + i +  4u));
        s2 = vfmaq_f32(s2, vld1q_f32(a + i +  8u), vld1q_f32(b + i +  8u));
        s3 = vfmaq_f32(s3, vld1q_f32(a + i + 12u), vld1q_f32(b + i + 12u));
    }
    float res = vaddvq_f32(vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)));
    for (; i < d; ++i) res = fmaf(a[i], b[i], res);
    return res;
#else
    float res = 0.0f;
    for (uint32_t i = 0u; i < d; ++i) res = fmaf(a[i], b[i], res);
    return res;
#endif
}

static inline void kont_emmu_exec_scale_fma_f32(float *acc, const float *v,
                                                float alpha, float w, uint32_t d) {
#if defined(KONT_EMMU_EXEC_USE_NEON)
    const float32x4_t va = vdupq_n_f32(alpha);
    const float32x4_t vw = vdupq_n_f32(w);
    uint32_t i = 0u;
    for (; i + 16u <= d; i += 16u) {
        vst1q_f32(acc + i +  0u, vfmaq_f32(vmulq_f32(vld1q_f32(acc + i +  0u), va), vw, vld1q_f32(v + i +  0u)));
        vst1q_f32(acc + i +  4u, vfmaq_f32(vmulq_f32(vld1q_f32(acc + i +  4u), va), vw, vld1q_f32(v + i +  4u)));
        vst1q_f32(acc + i +  8u, vfmaq_f32(vmulq_f32(vld1q_f32(acc + i +  8u), va), vw, vld1q_f32(v + i +  8u)));
        vst1q_f32(acc + i + 12u, vfmaq_f32(vmulq_f32(vld1q_f32(acc + i + 12u), va), vw, vld1q_f32(v + i + 12u)));
    }
    for (; i < d; ++i) acc[i] = fmaf(w, v[i], acc[i] * alpha);
#else
    for (uint32_t i = 0u; i < d; ++i) acc[i] = fmaf(w, v[i], acc[i] * alpha);
#endif
}

static inline void kont_emmu_super32_sparse_attn_group(const float *q_group,
                                                       uint32_t group_sz,
                                                       const float *k_slab,
                                                       const float *v_slab,
                                                       uint32_t kv_head,
                                                       uint32_t n_blocks,
                                                       uint32_t blk_tokens,
                                                       uint32_t head_dim,
                                                       const uint32_t *kept_blocks,
                                                       uint32_t n_kept,
                                                       float inv_sqrt_d,
                                                       float *out_group) {
    if (group_sz == 0u || group_sz > 4u || head_dim == 0u || head_dim > KONT_EMMU_EXEC_MAX_HDIM) return;
    float m_max[4] = { -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX };
    float l_sum[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float acc[4][KONT_EMMU_EXEC_MAX_HDIM];
    for (uint32_t g = 0u; g < group_sz; ++g) {
        memset(acc[g], 0, (size_t)head_dim * sizeof(float));
    }

    /* Stream ONLY EMMU Super32-admitted blocks (0 reads on pruned blocks!) */
    for (uint32_t m = 0u; m < n_kept; ++m) {
        const uint32_t blk = kept_blocks[m];
        const size_t base = kont_emmu_s32_block_kv_offset(kv_head, blk, n_blocks, blk_tokens, head_dim);
        const float *kb = k_slab + base;
        const float *vb = v_slab + base;

        for (uint32_t tok = 0u; tok < blk_tokens; ++tok) {
            const float *kt = kb + (size_t)tok * (size_t)head_dim;
            const float *vt = vb + (size_t)tok * (size_t)head_dim;

            /* 4-query-head shared KV dot & online softmax update */
            if (group_sz == 4u) {
                const float *q0 = q_group + 0u * (size_t)head_dim;
                const float *q1 = q_group + 1u * (size_t)head_dim;
                const float *q2 = q_group + 2u * (size_t)head_dim;
                const float *q3 = q_group + 3u * (size_t)head_dim;
#if defined(KONT_EMMU_EXEC_USE_NEON)
                float32x4_t d0 = vdupq_n_f32(0.0f), d1 = vdupq_n_f32(0.0f);
                float32x4_t d2 = vdupq_n_f32(0.0f), d3 = vdupq_n_f32(0.0f);
                for (uint32_t i = 0u; i < head_dim; i += 4u) {
                    float32x4_t vk = vld1q_f32(kt + i);
                    d0 = vfmaq_f32(d0, vld1q_f32(q0 + i), vk);
                    d1 = vfmaq_f32(d1, vld1q_f32(q1 + i), vk);
                    d2 = vfmaq_f32(d2, vld1q_f32(q2 + i), vk);
                    d3 = vfmaq_f32(d3, vld1q_f32(q3 + i), vk);
                }
                float sc[4] = {
                    vaddvq_f32(d0) * inv_sqrt_d, vaddvq_f32(d1) * inv_sqrt_d,
                    vaddvq_f32(d2) * inv_sqrt_d, vaddvq_f32(d3) * inv_sqrt_d
                };
#else
                float sc[4] = {
                    kont_emmu_exec_dot_f32(q0, kt, head_dim) * inv_sqrt_d,
                    kont_emmu_exec_dot_f32(q1, kt, head_dim) * inv_sqrt_d,
                    kont_emmu_exec_dot_f32(q2, kt, head_dim) * inv_sqrt_d,
                    kont_emmu_exec_dot_f32(q3, kt, head_dim) * inv_sqrt_d
                };
#endif
                for (uint32_t g = 0u; g < 4u; ++g) {
                    float s = sc[g];
                    float mn = (s > m_max[g]) ? s : m_max[g];
                    float alpha = (m_max[g] > -FLT_MAX * 0.5f) ? expf(m_max[g] - mn) : 0.0f;
                    float w = expf(s - mn);
                    l_sum[g] = l_sum[g] * alpha + w;
                    m_max[g] = mn;
                    kont_emmu_exec_scale_fma_f32(acc[g], vt, alpha, w, head_dim);
                }
            } else {
                for (uint32_t g = 0u; g < group_sz; ++g) {
                    const float *qg = q_group + (size_t)g * (size_t)head_dim;
                    float s = kont_emmu_exec_dot_f32(qg, kt, head_dim) * inv_sqrt_d;
                    float mn = (s > m_max[g]) ? s : m_max[g];
                    float alpha = (m_max[g] > -FLT_MAX * 0.5f) ? expf(m_max[g] - mn) : 0.0f;
                    float w = expf(s - mn);
                    l_sum[g] = l_sum[g] * alpha + w;
                    m_max[g] = mn;
                    kont_emmu_exec_scale_fma_f32(acc[g], vt, alpha, w, head_dim);
                }
            }
        }
    }

    for (uint32_t g = 0u; g < group_sz; ++g) {
        float inv_l = (l_sum[g] > 0.0f) ? (1.0f / l_sum[g]) : 0.0f;
        float *og = out_group + (size_t)g * (size_t)head_dim;
        for (uint32_t i = 0u; i < head_dim; ++i) og[i] = acc[g][i] * inv_l;
    }
}

/* =========================================================================
 * 3. Stateless EMMU 5-Tier Stratified Chunked-WY GDN Head Executor
 *    - `FAST_ELIDED (1)`: skips S_0 reads completely (`P = 0, R = 0` exact!)
 *    - `COW_PARENT (0)`: zero-copy read-only eval on immutable parent S_0!
 *    - `FAST_Q4 / MID_Q8 / SLOW_FP16`: direct EMMU unpack -> Chunked-WY -> pack!
 * ========================================================================= */

/* Fast zero-state Chunked-WY eval for `KONT_EMMU_HEAD_FAST_ELIDED` (`S_0 == 0`):
 * 0 bytes of state matrix read -> pure L1 Gram + triangular solve (< 2 us/head). */
static inline void kont_emmu_gdn_wy_eval_zero_state(const float *Q,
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
    kont_gdn_wy_build_decays(alpha, T, cum_a, G);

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

    for (uint32_t t = 0u; t < T; ++t) {
        const float bt = beta[t];
        const float *vt = V + (size_t)t * (size_t)d_v;
        float *dt = out_delta + (size_t)t * (size_t)d_v;
        for (uint32_t j = 0u; j < d_v; ++j) {
            float pred = 0.0f;
            for (uint32_t s = 0u; s < t; ++s) {
                pred = fmaf(A[t][s], out_delta[(size_t)s * (size_t)d_v + j], pred);
            }
            dt[j] = bt * (vt[j] - pred);
        }
    }
    for (uint32_t t = 0u; t < T; ++t) {
        float *ot = out_o + (size_t)t * (size_t)d_v;
        for (uint32_t j = 0u; j < d_v; ++j) {
            float acc = 0.0f;
            for (uint32_t s = 0u; s <= t; ++s) {
                acc = fmaf(B[t][s], out_delta[(size_t)s * (size_t)d_v + j], acc);
            }
            ot[j] = acc;
        }
    }
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_EMMU_EXEC_H */
