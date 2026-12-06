/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Single-Source C11 EMMU-Native Speculative Multi-Token Tree Verification &
 * Q8_0 ARM64 I8MM (SMMLA) GDN Recurrent State Kernel (ADR-0106).
 *
 * Strictly Mechanism-Only (`policy_bits == 0`): zero heap allocation, bounded
 * loops, zero heuristics. 100% Model-Agnostic & Parameterized (tree size K in
 * [1, 16], dk/dv in [8, 256] multiple of 8).
 *
 * Key Invariants (Proved in Lean 4 + CBMC 6.11.0 + SysML v2):
 *   1. RT-1 Causal Tree DAG: parent[0]=0, parent[i] < i, ancestor_mask[i] ==
 *      ancestor_mask[parent[i]] | (1u << i) -> zero future leakage, zero cycles.
 *   2. RT-2 Zero-Rollback Prefix Commit: only verified accepted path nodes
 *      mutate Q8_0 GDN recurrent state; rejected branches never touch state.
 *   3. RT-3 Cross-Tenant Fail-Closed: weaver_domain == 0 or mismatch rejected.
 *   4. RT-4 Exact I8MM Q8_0 Readout: |dot_i32| <= 256*127*127 = 4,129,024 < 2^24
 *      -> lossless FP32 conversion & 0-ULP SMMLA == SDOT == Scalar bit-identity!
 */
#ifndef KONT_SIMD_EMMU_SPEC_TREE_GDN_H
#define KONT_SIMD_EMMU_SPEC_TREE_GDN_H

#include <stdint.h>
#include <stddef.h>
#include <math.h>

#if defined(__aarch64__) && !defined(KONT_CPU_FORCE_SCALAR)
#include <arm_neon.h>
#endif

#define KONT_EMMU_SPEC_MAX_TREE_K 16u
#define KONT_EMMU_GDN_Q8_MAX_DIM  256u

/* =========================================================================
 * 1. Fail-Closed Speculative Tree Topology & Tenant Validator (RT-1 & RT-3)
 * ========================================================================= */
static inline int32_t kont_emmu_spec_tree_validate_mask(
    const uint32_t *parent,
    const uint16_t *ancestor_mask,
    uint32_t K,
    uint32_t weaver_domain,
    uint32_t expected_domain)
{
    if (!parent || !ancestor_mask) return 0;
    if (K == 0u || K > KONT_EMMU_SPEC_MAX_TREE_K) return 0;
    /* RT-3: zero domain or cross-tenant domain mismatch fails closed */
    if (weaver_domain == 0u || weaver_domain != expected_domain) return 0;

    if (parent[0] != 0u || ancestor_mask[0] != 1u) return 0;

    for (uint32_t i = 1u; i < K; ++i) {
        uint32_t p = parent[i];
        /* RT-1: strict topological DAG order -> no cycles, no forward parent */
        if (p >= i) return 0;
        uint16_t expected_m = (uint16_t)(ancestor_mask[p] | (uint16_t)(1u << i));
        /* RT-1: exact causal closure -> zero future-token leakage (bits > i are 0) */
        if (ancestor_mask[i] != expected_m) return 0;
    }
    return 1;
}

/* =========================================================================
 * 2. Deterministic Zero-Rollback Speculative Tree Prefix Verifier (RT-2)
 *    Finds the deepest verified root-to-node path where for every edge
 *    p -> i, target_tok[p] == draft_tok[i]. Always accepts root node 0
 *    (out_path[0] = 0), returning accept_len in [1, K] and bonus token
 *    target_tok[out_path[accept_len - 1]].
 * ========================================================================= */
static inline int32_t kont_emmu_spec_tree_verify_prefix(
    const uint32_t *parent,
    const uint16_t *ancestor_mask,
    const uint32_t *draft_tok,
    const uint32_t *target_tok,
    uint32_t K,
    uint32_t weaver_domain,
    uint32_t expected_domain,
    uint32_t *out_accept_path,
    uint32_t *out_accept_len,
    uint32_t *out_bonus_tok)
{
    if (!draft_tok || !target_tok || !out_accept_path || !out_accept_len || !out_bonus_tok)
        return 0;
    if (!kont_emmu_spec_tree_validate_mask(parent, ancestor_mask, K, weaver_domain, expected_domain))
        return 0;

    uint8_t  valid[KONT_EMMU_SPEC_MAX_TREE_K];
    uint32_t depth[KONT_EMMU_SPEC_MAX_TREE_K];
    valid[0] = 1u;
    depth[0] = 1u;
    uint32_t best_node  = 0u;
    uint32_t best_depth = 1u;

    for (uint32_t i = 1u; i < K; ++i) {
        uint32_t p = parent[i];
        if (valid[p] && target_tok[p] == draft_tok[i]) {
            valid[i] = 1u;
            depth[i] = depth[p] + 1u;
            if (depth[i] > best_depth) {
                best_depth = depth[i];
                best_node  = i;
            }
        } else {
            valid[i] = 0u;
            depth[i] = 0u;
        }
    }

    /* Reconstruct root-to-best_node path in ascending depth order */
    uint32_t cur = best_node;
    for (uint32_t d = best_depth; d > 0u; --d) {
        out_accept_path[d - 1u] = cur;
        if (cur == 0u) break;
        cur = parent[cur];
    }
    *out_accept_len = best_depth;
    *out_bonus_tok  = target_tok[best_node];
    return 1;
}

/* =========================================================================
 * 3. Symmetric Per-Row Q8_0 Quantizer (4x GDN Recurrent State DRAM Cut)
 * ========================================================================= */
static inline void kont_emmu_q8_quantize_vec(
    const float *src,
    uint32_t dim,
    int8_t *dst_i8,
    float *dst_scale)
{
    float amax = 0.0f;
    for (uint32_t d = 0u; d < dim; ++d) {
        float v = src[d];
        float a = v < 0.0f ? -v : v;
        if (a > amax) amax = a;
    }
    if (amax == 0.0f) {
        *dst_scale = 0.0f;
        for (uint32_t d = 0u; d < dim; ++d) dst_i8[d] = 0;
        return;
    }
    float scale     = amax / 127.0f;
    float inv_scale = 127.0f / amax;
    *dst_scale = scale;
    for (uint32_t d = 0u; d < dim; ++d) {
        float qf = src[d] * inv_scale;
        int32_t qi = (int32_t)(qf >= 0.0f ? (qf + 0.5f) : (qf - 0.5f));
        if (qi > 127)  qi = 127;
        if (qi < -127) qi = -127;
        dst_i8[d] = (int8_t)qi;
    }
}

static inline int32_t kont_emmu_gdn_q8_quantize_state(
    const float *state_f32,
    uint32_t n_heads,
    uint32_t dv,
    uint32_t dk,
    int8_t *state_i8,
    float *state_scales)
{
    if (!state_f32 || !state_i8 || !state_scales) return 0;
    if (n_heads == 0u || dv == 0u || dk == 0u || dk > KONT_EMMU_GDN_Q8_MAX_DIM || (dk & 7u) != 0u)
        return 0;
    size_t n_rows = (size_t)n_heads * (size_t)dv;
    for (size_t r = 0u; r < n_rows; ++r) {
        kont_emmu_q8_quantize_vec(state_f32 + r * dk, dk,
                                  state_i8 + r * dk, state_scales + r);
    }
    return 1;
}

/* =========================================================================
 * 4. Exact 0-ULP INT8 Dot Product (SMMLA 2x2 Tile / SDOT / Portable Scalar)
 *    Guarantee: for dk <= 256, |dot_i32| <= 256*127*127 = 4,129,024 < 2^24.
 * ========================================================================= */
static inline int32_t kont_emmu_q8_dot_scalar(const int8_t *a, const int8_t *b, uint32_t dk) {
    int32_t acc = 0;
    for (uint32_t d = 0u; d < dk; ++d) {
        acc += (int32_t)a[d] * (int32_t)b[d];
    }
    return acc;
}

static inline void kont_emmu_q8_dot_2x2_tile(
    const int8_t *q0, const int8_t *q1,
    const int8_t *s0, const int8_t *s1,
    uint32_t dk,
    int32_t *d00, int32_t *d01, int32_t *d10, int32_t *d11)
{
#if defined(__aarch64__) && defined(__ARM_FEATURE_MATMUL_INT8) && !defined(KONT_CPU_FORCE_SCALAR)
    /* ARM64 I8MM SMMLA: 2 query rows x 2 state rows x 8 K-dims = 32 INT8 MACs/op! */
    int32x4_t acc = vdupq_n_s32(0);
    for (uint32_t d = 0u; d < dk; d += 8u) {
        int8x8_t q0v = vld1_s8(q0 + d);
        int8x8_t q1v = vld1_s8(q1 + d);
        int8x8_t s0v = vld1_s8(s0 + d);
        int8x8_t s1v = vld1_s8(s1 + d);
        int8x16_t qa = vcombine_s8(q0v, q1v);
        int8x16_t sb = vcombine_s8(s0v, s1v);
        acc = vmmlaq_s32(acc, qa, sb);
    }
    *d00 = vgetq_lane_s32(acc, 0);
    *d01 = vgetq_lane_s32(acc, 1);
    *d10 = vgetq_lane_s32(acc, 2);
    *d11 = vgetq_lane_s32(acc, 3);
#elif defined(__aarch64__) && defined(__ARM_FEATURE_DOTPROD) && !defined(KONT_CPU_FORCE_SCALAR)
    int32x4_t a00 = vdupq_n_s32(0), a01 = vdupq_n_s32(0);
    int32x4_t a10 = vdupq_n_s32(0), a11 = vdupq_n_s32(0);
    for (uint32_t d = 0u; d < dk; d += 16u) {
        if (d + 16u <= dk) {
            int8x16_t q0v = vld1q_s8(q0 + d), q1v = vld1q_s8(q1 + d);
            int8x16_t s0v = vld1q_s8(s0 + d), s1v = vld1q_s8(s1 + d);
            a00 = vdotq_s32(a00, q0v, s0v);
            a01 = vdotq_s32(a01, q0v, s1v);
            a10 = vdotq_s32(a10, q1v, s0v);
            a11 = vdotq_s32(a11, q1v, s1v);
        } else {
            int32_t t00 = 0, t01 = 0, t10 = 0, t11 = 0;
            for (uint32_t r = d; r < dk; ++r) {
                t00 += (int32_t)q0[r] * (int32_t)s0[r];
                t01 += (int32_t)q0[r] * (int32_t)s1[r];
                t10 += (int32_t)q1[r] * (int32_t)s0[r];
                t11 += (int32_t)q1[r] * (int32_t)s1[r];
            }
            *d00 = vaddvq_s32(a00) + t00;
            *d01 = vaddvq_s32(a01) + t01;
            *d10 = vaddvq_s32(a10) + t10;
            *d11 = vaddvq_s32(a11) + t11;
            return;
        }
    }
    *d00 = vaddvq_s32(a00);
    *d01 = vaddvq_s32(a01);
    *d10 = vaddvq_s32(a10);
    *d11 = vaddvq_s32(a11);
#else
    *d00 = kont_emmu_q8_dot_scalar(q0, s0, dk);
    *d01 = kont_emmu_q8_dot_scalar(q0, s1, dk);
    *d10 = kont_emmu_q8_dot_scalar(q1, s0, dk);
    *d11 = kont_emmu_q8_dot_scalar(q1, s1, dk);
#endif
}

/* =========================================================================
 * 5. Multi-Token Speculative Tree Q8_0 I8MM GDN Readout & Zero-Rollback Commit
 *    - Sweeps S_i8[h, dv, dk] ONCE across all K speculative tokens (2x2 SMMLA)!
 *    - Adds causal in-tree DeltaNet contribution over ancestor_mask[k] (strictly
 *      masked to causal ancestors j < k, zero future leakage!).
 *    - When commit_len > 0, commits ONLY accept_path[0..commit_len-1] into
 *      S_i8 / state_scales in-place (zero rollback, rejected branches untouched).
 * ========================================================================= */
static inline int32_t kont_emmu_gdn_q8_i8mm_spec_tree_range(
    int8_t *state_i8,           /* [n_heads, dv, dk] (4x smaller than FP32!) */
    float *state_scales,        /* [n_heads, dv] */
    const float *q_tree,        /* [n_heads, K, dk] */
    const float *k_tree,        /* [n_heads, K, dk] */
    const float *v_tree,        /* [n_heads, K, dv] */
    const float *alpha_tree,    /* [n_heads, K] */
    const float *beta_tree,     /* [n_heads, K] */
    const uint32_t *parent,     /* [K] */
    const uint16_t *anc_mask,   /* [K] */
    const uint32_t *accept_path,/* [commit_len] or NULL if commit_len == 0 */
    uint32_t n_heads,
    uint32_t h_lo,
    uint32_t h_hi,
    uint32_t K,
    uint32_t commit_len,
    uint32_t dk,
    uint32_t dv,
    uint32_t weaver_domain,
    uint32_t expected_domain,
    float *out_tree)            /* [n_heads, K, dv] */
{
    if (!state_i8 || !state_scales || !q_tree || !k_tree || !v_tree ||
        !alpha_tree || !beta_tree || !out_tree)
        return 0;
    if (n_heads == 0u || h_lo > h_hi || h_hi > n_heads) return 0;
    if (dk == 0u || dv == 0u || dk > KONT_EMMU_GDN_Q8_MAX_DIM || dv > KONT_EMMU_GDN_Q8_MAX_DIM)
        return 0;
    if ((dk & 7u) != 0u || (dv & 1u) != 0u) return 0;
    if (commit_len > K) return 0;
    if (commit_len > 0u && !accept_path) return 0;
    if (!kont_emmu_spec_tree_validate_mask(parent, anc_mask, K, weaver_domain, expected_domain))
        return 0;
    for (uint32_t c = 0u; c < commit_len; ++c) {
        if (accept_path[c] >= K) return 0;
    }

    /* Stack-local quantized Q buffer for all K tokens (max 16 * 256 = 4 KiB) */
    int8_t q_i8[KONT_EMMU_SPEC_MAX_TREE_K * KONT_EMMU_GDN_Q8_MAX_DIM];
    float  q_sc[KONT_EMMU_SPEC_MAX_TREE_K];
    float  decay[KONT_EMMU_SPEC_MAX_TREE_K];
    float  row_tmp[KONT_EMMU_GDN_Q8_MAX_DIM];

    for (uint32_t h = h_lo; h < h_hi; ++h) {
        int8_t *Sh   = state_i8     + (size_t)h * dv * dk;
        float  *Ssc  = state_scales + (size_t)h * dv;
        const float *Qh  = q_tree     + (size_t)h * K * dk;
        const float *Kh  = k_tree     + (size_t)h * K * dk;
        const float *Vh  = v_tree     + (size_t)h * K * dv;
        const float *Alh = alpha_tree + (size_t)h * K;
        const float *Beh = beta_tree  + (size_t)h * K;
        float *Oh        = out_tree   + (size_t)h * K * dv;

        /* 1. Quantize all K speculative queries & compute cumulative root-to-node decay */
        for (uint32_t k = 0u; k < K; ++k) {
            kont_emmu_q8_quantize_vec(Qh + (size_t)k * dk, dk,
                                      q_i8 + (size_t)k * dk, &q_sc[k]);
            decay[k] = (k == 0u) ? Alh[0] : (decay[parent[k]] * Alh[k]);
        }

        /* 2. Single sweep over Q8_0 S_i8 using 8x2 / 2x2 ARM64 I8MM SMMLA tiles!
         *    Hoisting `r` outside `k` loads each S_i8 row-pair ONCE across up to 8 tokens
         *    (128 INT8 MACs per 16B S_i8 load -> 4x less L1/SLC traffic, 0-ULP exact!). */
        uint32_t k_blk = 0u;
        for (; k_blk + 7u < K; k_blk += 8u) {
            const int8_t *q0 = q_i8 + (size_t)(k_blk + 0u) * dk;
            const int8_t *q1 = q_i8 + (size_t)(k_blk + 1u) * dk;
            const int8_t *q2 = q_i8 + (size_t)(k_blk + 2u) * dk;
            const int8_t *q3 = q_i8 + (size_t)(k_blk + 3u) * dk;
            const int8_t *q4 = q_i8 + (size_t)(k_blk + 4u) * dk;
            const int8_t *q5 = q_i8 + (size_t)(k_blk + 5u) * dk;
            const int8_t *q6 = q_i8 + (size_t)(k_blk + 6u) * dk;
            const int8_t *q7 = q_i8 + (size_t)(k_blk + 7u) * dk;
            float qsc[8];
            float *op[8];
            for (uint32_t u = 0u; u < 8u; ++u) {
                qsc[u] = q_sc[k_blk + u] * decay[k_blk + u];
                op[u]  = Oh + (size_t)(k_blk + u) * dv;
            }
            for (uint32_t r = 0u; r < dv; r += 2u) {
                const int8_t *s0 = Sh + (size_t)r * dk;
                const int8_t *s1 = Sh + (size_t)(r + 1u) * dk;
                int32_t d00, d01, d10, d11, d20, d21, d30, d31;
                int32_t d40, d41, d50, d51, d60, d61, d70, d71;
#if defined(__aarch64__) && defined(__ARM_FEATURE_MATMUL_INT8) && !defined(KONT_CPU_FORCE_SCALAR)
                int32x4_t a0 = vdupq_n_s32(0), a1 = vdupq_n_s32(0);
                int32x4_t a2 = vdupq_n_s32(0), a3 = vdupq_n_s32(0);
                for (uint32_t d = 0u; d < dk; d += 8u) {
                    int8x16_t sb = vcombine_s8(vld1_s8(s0 + d), vld1_s8(s1 + d));
                    a0 = vmmlaq_s32(a0, vcombine_s8(vld1_s8(q0 + d), vld1_s8(q1 + d)), sb);
                    a1 = vmmlaq_s32(a1, vcombine_s8(vld1_s8(q2 + d), vld1_s8(q3 + d)), sb);
                    a2 = vmmlaq_s32(a2, vcombine_s8(vld1_s8(q4 + d), vld1_s8(q5 + d)), sb);
                    a3 = vmmlaq_s32(a3, vcombine_s8(vld1_s8(q6 + d), vld1_s8(q7 + d)), sb);
                }
                d00 = vgetq_lane_s32(a0, 0); d01 = vgetq_lane_s32(a0, 1);
                d10 = vgetq_lane_s32(a0, 2); d11 = vgetq_lane_s32(a0, 3);
                d20 = vgetq_lane_s32(a1, 0); d21 = vgetq_lane_s32(a1, 1);
                d30 = vgetq_lane_s32(a1, 2); d31 = vgetq_lane_s32(a1, 3);
                d40 = vgetq_lane_s32(a2, 0); d41 = vgetq_lane_s32(a2, 1);
                d50 = vgetq_lane_s32(a2, 2); d51 = vgetq_lane_s32(a2, 3);
                d60 = vgetq_lane_s32(a3, 0); d61 = vgetq_lane_s32(a3, 1);
                d70 = vgetq_lane_s32(a3, 2); d71 = vgetq_lane_s32(a3, 3);
#else
                kont_emmu_q8_dot_2x2_tile(q0, q1, s0, s1, dk, &d00, &d01, &d10, &d11);
                kont_emmu_q8_dot_2x2_tile(q2, q3, s0, s1, dk, &d20, &d21, &d30, &d31);
                kont_emmu_q8_dot_2x2_tile(q4, q5, s0, s1, dk, &d40, &d41, &d50, &d51);
                kont_emmu_q8_dot_2x2_tile(q6, q7, s0, s1, dk, &d60, &d61, &d70, &d71);
#endif
                float sr0 = Ssc[r], sr1 = Ssc[r + 1u];
                op[0][r] = (float)d00 * (qsc[0] * sr0); op[0][r + 1u] = (float)d01 * (qsc[0] * sr1);
                op[1][r] = (float)d10 * (qsc[1] * sr0); op[1][r + 1u] = (float)d11 * (qsc[1] * sr1);
                op[2][r] = (float)d20 * (qsc[2] * sr0); op[2][r + 1u] = (float)d21 * (qsc[2] * sr1);
                op[3][r] = (float)d30 * (qsc[3] * sr0); op[3][r + 1u] = (float)d31 * (qsc[3] * sr1);
                op[4][r] = (float)d40 * (qsc[4] * sr0); op[4][r + 1u] = (float)d41 * (qsc[4] * sr1);
                op[5][r] = (float)d50 * (qsc[5] * sr0); op[5][r + 1u] = (float)d51 * (qsc[5] * sr1);
                op[6][r] = (float)d60 * (qsc[6] * sr0); op[6][r + 1u] = (float)d61 * (qsc[6] * sr1);
                op[7][r] = (float)d70 * (qsc[7] * sr0); op[7][r + 1u] = (float)d71 * (qsc[7] * sr1);
            }
        }
        uint32_t k = k_blk;
        for (; k + 1u < K; k += 2u) {
            const int8_t *q0 = q_i8 + (size_t)k * dk;
            const int8_t *q1 = q_i8 + (size_t)(k + 1u) * dk;
            float qsc0 = q_sc[k] * decay[k];
            float qsc1 = q_sc[k + 1u] * decay[k + 1u];
            float *o0 = Oh + (size_t)k * dv;
            float *o1 = Oh + (size_t)(k + 1u) * dv;
            for (uint32_t r = 0u; r < dv; r += 2u) {
                int32_t d00 = 0, d01 = 0, d10 = 0, d11 = 0;
                kont_emmu_q8_dot_2x2_tile(
                    q0, q1, Sh + (size_t)r * dk, Sh + (size_t)(r + 1u) * dk,
                    dk, &d00, &d01, &d10, &d11);
                o0[r]      = (float)d00 * (qsc0 * Ssc[r]);
                o0[r + 1u] = (float)d01 * (qsc0 * Ssc[r + 1u]);
                o1[r]      = (float)d10 * (qsc1 * Ssc[r]);
                o1[r + 1u] = (float)d11 * (qsc1 * Ssc[r + 1u]);
            }
        }
        if (k < K) {
            const int8_t *q0 = q_i8 + (size_t)k * dk;
            float qsc0 = q_sc[k] * decay[k];
            float *o0  = Oh + (size_t)k * dv;
            for (uint32_t r = 0u; r < dv; r += 2u) {
                int32_t d00 = 0, d01 = 0, d10 = 0, d11 = 0;
                kont_emmu_q8_dot_2x2_tile(
                    q0, q0, Sh + (size_t)r * dk, Sh + (size_t)(r + 1u) * dk,
                    dk, &d00, &d01, &d10, &d11);
                o0[r]      = (float)d00 * (qsc0 * Ssc[r]);
                o0[r + 1u] = (float)d01 * (qsc0 * Ssc[r + 1u]);
            }
        }

        /* 3. Strict Causal Tree-Masked Intra-Tree Contribution (RT-1: j <= i & anc_mask bit) */
        for (uint32_t i = 0u; i < K; ++i) {
            uint16_t m = anc_mask[i];
            const float *qi = Qh + (size_t)i * dk;
            float *oi = Oh + (size_t)i * dv;
            for (uint32_t j = 0u; j <= i; ++j) {
                if ((m & (uint16_t)(1u << j)) == 0u) continue;
                const float *kj = Kh + (size_t)j * dk;
                const float *vj = Vh + (size_t)j * dv;
                float qk = 0.0f;
                for (uint32_t d = 0u; d < dk; ++d) qk += qi[d] * kj[d];
                float w = Beh[j] * qk;
                for (uint32_t r = 0u; r < dv; ++r) oi[r] += w * vj[r];
            }
        }

        /* 4. Zero-Rollback Accepted-Prefix State Commit (RT-2: rejected branches untouched) */
        if (commit_len > 0u) {
            for (uint32_t r = 0u; r < dv; ++r) {
                float sc = Ssc[r];
                int8_t *sr = Sh + (size_t)r * dk;
                for (uint32_t d = 0u; d < dk; ++d) row_tmp[d] = (float)sr[d] * sc;
                for (uint32_t c = 0u; c < commit_len; ++c) {
                    uint32_t idx = accept_path[c];
                    float al = Alh[idx];
                    float be = Beh[idx];
                    const float *kc = Kh + (size_t)idx * dk;
                    float pred = 0.0f;
                    for (uint32_t d = 0u; d < dk; ++d) {
                        row_tmp[d] *= al;
                        pred += row_tmp[d] * kc[d];
                    }
                    float err = be * (Vh[(size_t)idx * dv + r] - pred);
                    for (uint32_t d = 0u; d < dk; ++d) row_tmp[d] += err * kc[d];
                }
                kont_emmu_q8_quantize_vec(row_tmp, dk, sr, &Ssc[r]);
            }
        }
    }
    return 1;
}

#endif /* KONT_SIMD_EMMU_SPEC_TREE_GDN_H */
