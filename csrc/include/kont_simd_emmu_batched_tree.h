/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Single-Source C11 EMMU-Native 8-Query SMMLA Shared-KV Speculative Tree GQA &
 * Multi-Request Batched Q8_0 I8MM 8x2 GDN Kernel (ADR-0108).
 *
 * Strictly Mechanism-Only (`policy_bits == 0`, zero heap allocation, bounded loops):
 *   1. 8-Query SMMLA Shared-KV Mixed-Precision GQA (`Q8_0` Hot + Split-8 `Q4_0` Warm):
 *      - Loads each K token-pair (Q8 or Q4) ONCE and fires 4x/8x `vmmlaq_s32` across
 *        8 simultaneous queries (128 / 256 INT8 MACs per 16B K load -> 4x less KV traffic!).
 *      - Loads each V token ONCE and fires 8x `vfmaq_f32` across 8 query accumulators!
 *      - Hoists Plane-A Super32 AABB pruning & Seqlock/Tenant validation ONCE per KV-head!
 *      - Exact integer dot bound `|dot_i32| <= 4,129,024 < 2^24` -> 0-ULP SMMLA == SDOT == Scalar!
 *   2. Multi-Request Batched Q8_0 I8MM 8x2 GDN (`item = req * n_heads + h`):
 *      - Linearizes `B_req * n_heads` independent `(req, head)` work items into one C FFI call,
 *        eliminating per-request Scheme FFI loops while preserving RT-1/2/3/4 fail-closed guards.
 */
#ifndef KONT_SIMD_EMMU_BATCHED_TREE_H
#define KONT_SIMD_EMMU_BATCHED_TREE_H

#include <stdint.h>
#include <stddef.h>
#include <math.h>
#include "kont_simd_emmu_spec_tree_gdn.h"

#if defined(__aarch64__) && !defined(KONT_CPU_FORCE_SCALAR)
#include <arm_neon.h>
#endif

#define KONT_EMMU_EXT_CAP_8Q_SMMLA_TREE_GQA (1u << 0)
#define KONT_EMMU_EXT_CAP_BATCHED_Q8_GDN    (1u << 1)
#define KONT_EMMU_BT8_MAX_BATCH             64u
#ifdef __CPROVER__
/* Keep CBMC SSA array state compact (< 60 MiB RSS, < 1s) while verifying exact bounds */
#define KONT_EMMU_BT8_MAX_HD                16u
#define KONT_EMMU_BT8_MAX_BLOCKS            4u
#else
#define KONT_EMMU_BT8_MAX_HD                256u
#define KONT_EMMU_BT8_MAX_BLOCKS            1024u
#endif
#define KONT_EMMU_BT8_TIER_Q8_HOT           0u
#define KONT_EMMU_BT8_TIER_Q4_WARM          1u

static inline uint32_t kont_emmu_batched_tree_ext_caps(void) {
    return KONT_EMMU_EXT_CAP_8Q_SMMLA_TREE_GQA | KONT_EMMU_EXT_CAP_BATCHED_Q8_GDN;
}

static inline float kont_bt8_fp16_to_f32(uint16_t h) {
    uint32_t sign = (uint32_t)(h & 0x8000u) << 16;
    uint32_t exp  = (uint32_t)(h & 0x7C00u) >> 10;
    uint32_t mant = (uint32_t)(h & 0x03FFu);
    uint32_t bits;
    if (exp == 0u) {
        if (mant == 0u) {
            bits = sign;
        } else {
            exp = 1u;
            while ((mant & 0x0400u) == 0u) { mant <<= 1; --exp; }
            mant &= 0x03FFu;
            bits = sign | ((exp + 112u) << 23) | (mant << 13);
        }
    } else if (exp == 31u) {
        bits = sign | 0x7F800000u | (mant << 13);
    } else {
        bits = sign | ((exp + 112u) << 23) | (mant << 13);
    }
    union { uint32_t u; float f; } cvt;
    cvt.u = bits;
    return cvt.f;
}

/* =========================================================================
 * 1. Exact 0-ULP 8-Query x 2-Token SMMLA / SDOT / Scalar Dot Tiles
 * ========================================================================= */
static inline void kont_bt8_q8_dot_8x2(
    const int8_t *q0, const int8_t *q1, const int8_t *q2, const int8_t *q3,
    const int8_t *q4, const int8_t *q5, const int8_t *q6, const int8_t *q7,
    const int8_t *k0, const int8_t *k1,
    uint32_t hd,
    int32_t d0[8], int32_t d1[8])
{
#if defined(__aarch64__) && defined(__ARM_FEATURE_MATMUL_INT8) && !defined(KONT_CPU_FORCE_SCALAR)
    int32x4_t a0 = vdupq_n_s32(0), a1 = vdupq_n_s32(0);
    int32x4_t a2 = vdupq_n_s32(0), a3 = vdupq_n_s32(0);
    for (uint32_t d = 0u; d < hd; d += 8u) {
        int8x16_t kb = vcombine_s8(vld1_s8(k0 + d), vld1_s8(k1 + d));
        a0 = vmmlaq_s32(a0, vcombine_s8(vld1_s8(q0 + d), vld1_s8(q1 + d)), kb);
        a1 = vmmlaq_s32(a1, vcombine_s8(vld1_s8(q2 + d), vld1_s8(q3 + d)), kb);
        a2 = vmmlaq_s32(a2, vcombine_s8(vld1_s8(q4 + d), vld1_s8(q5 + d)), kb);
        a3 = vmmlaq_s32(a3, vcombine_s8(vld1_s8(q6 + d), vld1_s8(q7 + d)), kb);
    }
    d0[0] = vgetq_lane_s32(a0, 0); d1[0] = vgetq_lane_s32(a0, 1);
    d0[1] = vgetq_lane_s32(a0, 2); d1[1] = vgetq_lane_s32(a0, 3);
    d0[2] = vgetq_lane_s32(a1, 0); d1[2] = vgetq_lane_s32(a1, 1);
    d0[3] = vgetq_lane_s32(a1, 2); d1[3] = vgetq_lane_s32(a1, 3);
    d0[4] = vgetq_lane_s32(a2, 0); d1[4] = vgetq_lane_s32(a2, 1);
    d0[5] = vgetq_lane_s32(a2, 2); d1[5] = vgetq_lane_s32(a2, 3);
    d0[6] = vgetq_lane_s32(a3, 0); d1[6] = vgetq_lane_s32(a3, 1);
    d0[7] = vgetq_lane_s32(a3, 2); d1[7] = vgetq_lane_s32(a3, 3);
#else
    const int8_t *qs[8] = {q0, q1, q2, q3, q4, q5, q6, q7};
    for (uint32_t u = 0u; u < 8u; ++u) {
        d0[u] = kont_emmu_q8_dot_scalar(qs[u], k0, hd);
        d1[u] = kont_emmu_q8_dot_scalar(qs[u], k1, hd);
    }
#endif
}

static inline void kont_bt8_q4_dot_8x2(
    const int8_t *q0, const int8_t *q1, const int8_t *q2, const int8_t *q3,
    const int8_t *q4, const int8_t *q5, const int8_t *q6, const int8_t *q7,
    const uint8_t *k4_0, const uint8_t *k4_1,
    uint32_t hd,
    int32_t d0[8], int32_t d1[8])
{
#if defined(__aarch64__) && defined(__ARM_FEATURE_MATMUL_INT8) && !defined(KONT_CPU_FORCE_SCALAR)
    /* Split-8 Nibble Q4_0: 8 bytes pack lo=[0..7] & hi=[8..15], bias +8 -> zero-shuffle SMMLA! */
    const uint8x8_t mask0f = vdup_n_u8(0x0Fu);
    const int8x8_t  bias8  = vdup_n_s8(8);
    int32x4_t a0 = vdupq_n_s32(0), a1 = vdupq_n_s32(0);
    int32x4_t a2 = vdupq_n_s32(0), a3 = vdupq_n_s32(0);
    for (uint32_t d = 0u; d < hd; d += 16u) {
        uint8x8_t p0 = vld1_u8(k4_0 + (d >> 1u));
        uint8x8_t p1 = vld1_u8(k4_1 + (d >> 1u));
        int8x8_t k0_lo = vsub_s8(vreinterpret_s8_u8(vand_u8(p0, mask0f)), bias8);
        int8x8_t k1_lo = vsub_s8(vreinterpret_s8_u8(vand_u8(p1, mask0f)), bias8);
        int8x8_t k0_hi = vsub_s8(vreinterpret_s8_u8(vshr_n_u8(p0, 4)), bias8);
        int8x8_t k1_hi = vsub_s8(vreinterpret_s8_u8(vshr_n_u8(p1, 4)), bias8);
        int8x16_t kb_lo = vcombine_s8(k0_lo, k1_lo);
        int8x16_t kb_hi = vcombine_s8(k0_hi, k1_hi);
        a0 = vmmlaq_s32(a0, vcombine_s8(vld1_s8(q0 + d), vld1_s8(q1 + d)), kb_lo);
        a1 = vmmlaq_s32(a1, vcombine_s8(vld1_s8(q2 + d), vld1_s8(q3 + d)), kb_lo);
        a2 = vmmlaq_s32(a2, vcombine_s8(vld1_s8(q4 + d), vld1_s8(q5 + d)), kb_lo);
        a3 = vmmlaq_s32(a3, vcombine_s8(vld1_s8(q6 + d), vld1_s8(q7 + d)), kb_lo);
        uint32_t dh = d + 8u;
        a0 = vmmlaq_s32(a0, vcombine_s8(vld1_s8(q0 + dh), vld1_s8(q1 + dh)), kb_hi);
        a1 = vmmlaq_s32(a1, vcombine_s8(vld1_s8(q2 + dh), vld1_s8(q3 + dh)), kb_hi);
        a2 = vmmlaq_s32(a2, vcombine_s8(vld1_s8(q4 + dh), vld1_s8(q5 + dh)), kb_hi);
        a3 = vmmlaq_s32(a3, vcombine_s8(vld1_s8(q6 + dh), vld1_s8(q7 + dh)), kb_hi);
    }
    d0[0] = vgetq_lane_s32(a0, 0); d1[0] = vgetq_lane_s32(a0, 1);
    d0[1] = vgetq_lane_s32(a0, 2); d1[1] = vgetq_lane_s32(a0, 3);
    d0[2] = vgetq_lane_s32(a1, 0); d1[2] = vgetq_lane_s32(a1, 1);
    d0[3] = vgetq_lane_s32(a1, 2); d1[3] = vgetq_lane_s32(a1, 3);
    d0[4] = vgetq_lane_s32(a2, 0); d1[4] = vgetq_lane_s32(a2, 1);
    d0[5] = vgetq_lane_s32(a2, 2); d1[5] = vgetq_lane_s32(a2, 3);
    d0[6] = vgetq_lane_s32(a3, 0); d1[6] = vgetq_lane_s32(a3, 1);
    d0[7] = vgetq_lane_s32(a3, 2); d1[7] = vgetq_lane_s32(a3, 3);
#else
    const int8_t *qs[8] = {q0, q1, q2, q3, q4, q5, q6, q7};
    for (uint32_t u = 0u; u < 8u; ++u) {
        int32_t s0 = 0, s1 = 0;
        for (uint32_t d = 0u; d < hd; d += 16u) {
            for (uint32_t j = 0u; j < 8u; ++j) {
                uint8_t b0 = k4_0[(d >> 1u) + j];
                uint8_t b1 = k4_1[(d >> 1u) + j];
                s0 += (int32_t)qs[u][d + j]      * ((int32_t)(b0 & 0x0Fu) - 8);
                s0 += (int32_t)qs[u][d + 8u + j] * ((int32_t)(b0 >> 4u)   - 8);
                s1 += (int32_t)qs[u][d + j]      * ((int32_t)(b1 & 0x0Fu) - 8);
                s1 += (int32_t)qs[u][d + 8u + j] * ((int32_t)(b1 >> 4u)   - 8);
            }
        }
        d0[u] = s0; d1[u] = s1;
    }
#endif
}

/* Shared-V 8-Query NEON FMA Accumulation (loads V[t] ONCE for all 8 queries!) */
static inline void kont_bt8_accum_v_q8_8q(
    float acc[8][KONT_EMMU_BT8_MAX_HD], const float w[8],
    const int8_t *v_i8, float v_sc, uint32_t hd)
{
#if defined(__aarch64__) && !defined(KONT_CPU_FORCE_SCALAR)
    float32x4_t wv[8];
    for (uint32_t u = 0u; u < 8u; ++u) wv[u] = vdupq_n_f32(w[u] * v_sc);
    for (uint32_t d = 0u; d < hd; d += 8u) {
        int16x8_t vi16 = vmovl_s8(vld1_s8(v_i8 + d));
        float32x4_t v0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(vi16)));
        float32x4_t v1 = vcvtq_f32_s32(vmovl_s16(vget_high_s16(vi16)));
        for (uint32_t u = 0u; u < 8u; ++u) {
            vst1q_f32(&acc[u][d],      vfmaq_f32(vld1q_f32(&acc[u][d]),      wv[u], v0));
            vst1q_f32(&acc[u][d + 4u], vfmaq_f32(vld1q_f32(&acc[u][d + 4u]), wv[u], v1));
        }
    }
#else
    for (uint32_t d = 0u; d < hd; ++d) {
        float vf = (float)v_i8[d] * v_sc;
        for (uint32_t u = 0u; u < 8u; ++u) acc[u][d] += w[u] * vf;
    }
#endif
}

static inline void kont_bt8_accum_v_q4_8q(
    float acc[8][KONT_EMMU_BT8_MAX_HD], const float w[8],
    const uint8_t *v_q4, float v_sc, uint32_t hd)
{
#if defined(__aarch64__) && !defined(KONT_CPU_FORCE_SCALAR)
    const uint8x8_t mask0f = vdup_n_u8(0x0Fu);
    const int8x8_t  bias8  = vdup_n_s8(8);
    float32x4_t wv[8];
    for (uint32_t u = 0u; u < 8u; ++u) wv[u] = vdupq_n_f32(w[u] * v_sc);
    for (uint32_t d = 0u; d < hd; d += 16u) {
        uint8x8_t pk = vld1_u8(v_q4 + (d >> 1u));
        int16x8_t lo16 = vmovl_s8(vsub_s8(vreinterpret_s8_u8(vand_u8(pk, mask0f)), bias8));
        int16x8_t hi16 = vmovl_s8(vsub_s8(vreinterpret_s8_u8(vshr_n_u8(pk, 4)), bias8));
        float32x4_t v0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo16)));
        float32x4_t v1 = vcvtq_f32_s32(vmovl_s16(vget_high_s16(lo16)));
        float32x4_t v2 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi16)));
        float32x4_t v3 = vcvtq_f32_s32(vmovl_s16(vget_high_s16(hi16)));
        for (uint32_t u = 0u; u < 8u; ++u) {
            vst1q_f32(&acc[u][d],       vfmaq_f32(vld1q_f32(&acc[u][d]),       wv[u], v0));
            vst1q_f32(&acc[u][d + 4u],  vfmaq_f32(vld1q_f32(&acc[u][d + 4u]),  wv[u], v1));
            vst1q_f32(&acc[u][d + 8u],  vfmaq_f32(vld1q_f32(&acc[u][d + 8u]),  wv[u], v2));
            vst1q_f32(&acc[u][d + 12u], vfmaq_f32(vld1q_f32(&acc[u][d + 12u]), wv[u], v3));
        }
    }
#else
    for (uint32_t d = 0u; d < hd; d += 16u) {
        for (uint32_t j = 0u; j < 8u; ++j) {
            uint8_t pk = v_q4[(d >> 1u) + j];
            float vlo = (float)((int32_t)(pk & 0x0Fu) - 8) * v_sc;
            float vhi = (float)((int32_t)(pk >> 4u)   - 8) * v_sc;
            for (uint32_t u = 0u; u < 8u; ++u) {
                acc[u][d + j]      += w[u] * vlo;
                acc[u][d + 8u + j] += w[u] * vhi;
            }
        }
    }
#endif
}

#if defined(__aarch64__) && !defined(KONT_CPU_FORCE_SCALAR)
static inline float32x4_t kont_bt8_neon_expf4(float32x4_t x) {
    x = vmaxq_f32(vdupq_n_f32(-80.0f), vminq_f32(vdupq_n_f32(80.0f), x));
    float32x4_t z = vrndaq_f32(vmulq_f32(x, vdupq_n_f32(1.44269504089f)));
    float32x4_t f = vfmsq_f32(x, z, vdupq_n_f32(0.69314718056f));
    float32x4_t p = vfmaq_f32(vdupq_n_f32(0.16666667f), f, vdupq_n_f32(0.04166667f));
    p = vfmaq_f32(vdupq_n_f32(0.5f), f, p);
    p = vfmaq_f32(vdupq_n_f32(1.0f), f, p);
    p = vfmaq_f32(vdupq_n_f32(1.0f), f, p);
    int32x4_t e = vshlq_n_s32(vaddq_s32(vcvtq_s32_f32(z), vdupq_n_s32(127)), 23);
    return vmulq_f32(p, vreinterpretq_f32_s32(e));
}
#endif

static inline void kont_bt8_scale_acc_row(float *row, float al, uint32_t hd) {
    uint32_t d = 0u;
#if defined(__aarch64__) && !defined(KONT_CPU_FORCE_SCALAR)
    float32x4_t av = vdupq_n_f32(al);
    for (; d + 4u <= hd; d += 4u) vst1q_f32(row + d, vmulq_f32(vld1q_f32(row + d), av));
#endif
    for (; d < hd; ++d) row[d] *= al;
}

/* =========================================================================
 * 2. 8-Query SMMLA Shared-Prefix Mixed-KV Speculative Tree GQA (4x KV Cut!)
 * ========================================================================= */
static inline int32_t kont_emmu_s32_8q_smmla_mixed_kv_range(
    const float *q_batch,         /* [B, n_q_heads, head_dim] */
    const uint16_t *k_min_fp16,   /* [n_kv_heads, n_blocks, head_dim] */
    const uint16_t *k_max_fp16,   /* [n_kv_heads, n_blocks, head_dim] */
    const uint32_t *block_domain, /* [n_kv_heads, n_blocks] */
    const uint32_t *block_seq_ver,/* [n_kv_heads, n_blocks] */
    const uint8_t  *block_tier,   /* [n_kv_heads, n_blocks] */
    const int8_t   *k_slab_q8,    const float *k_scales_q8,
    const int8_t   *v_slab_q8,    const float *v_scales_q8,
    const uint8_t  *k_slab_q4,    const float *k_scales_q4,
    const uint8_t  *v_slab_q4,    const float *v_scales_q4,
    uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads,
    uint32_t qh_lo, uint32_t qh_hi,
    uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim,
    uint32_t wave_domain, const uint32_t *req_domains,
    uint32_t n_sink, uint32_t n_local,
    float threshold, float inv_sqrt_d,
    float *out_batch,
    uint32_t *out_kept_per_qh)
{
    if (!q_batch || !k_min_fp16 || !k_max_fp16 || !block_domain || !block_seq_ver || !block_tier ||
        !k_slab_q8 || !k_scales_q8 || !v_slab_q8 || !v_scales_q8 ||
        !k_slab_q4 || !k_scales_q4 || !v_slab_q4 || !v_scales_q4 || !out_batch)
        return 0;
    if (B == 0u || B > KONT_EMMU_BT8_MAX_BATCH || n_q_heads == 0u || n_kv_heads == 0u) return 0;
    if (qh_lo > qh_hi || qh_hi > n_q_heads || (n_q_heads % n_kv_heads) != 0u) return 0;
    if (n_blocks == 0u || n_blocks > KONT_EMMU_BT8_MAX_BLOCKS || blk_tokens == 0u || (blk_tokens & 1u) != 0u)
        return 0;
    if (head_dim == 0u || head_dim > KONT_EMMU_BT8_MAX_HD || (head_dim & 15u) != 0u) return 0;
    if (wave_domain == 0u) return 0;
    if (req_domains) {
        for (uint32_t b = 0u; b < B; ++b) {
            if (req_domains[b] != wave_domain) return 0;
        }
    }

    uint32_t group = n_q_heads / n_kv_heads;
    uint32_t kept_blks[KONT_EMMU_BT8_MAX_BLOCKS];
    int8_t   q8_buf[8][KONT_EMMU_BT8_MAX_HD];
    float    q8_sc[8];
    float    acc[8][KONT_EMMU_BT8_MAX_HD];

    for (uint32_t qh = qh_lo; qh < qh_hi; ++qh) {
        uint32_t kvh = qh / group;
        const uint32_t *bdom = block_domain  + (size_t)kvh * n_blocks;
        const uint32_t *bseq = block_seq_ver + (size_t)kvh * n_blocks;
        const uint8_t  *btir = block_tier    + (size_t)kvh * n_blocks;

        /* 1. Hoisted Plane-A Super32 AABB + Tenant/Seqlock/RT-1 Filter ONCE for all B queries! */
        const float *q_rep = q_batch + (size_t)qh * head_dim;
        uint32_t n_kept = 0u;
        uint32_t loc_lo = (n_blocks > n_local) ? (n_blocks - n_local) : 0u;
        for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
            if (bdom[blk] != wave_domain || (bseq[blk] & 1u) != 0u) continue;
            int is_pinned = (blk < n_sink) || (blk >= loc_lo);
            if (is_pinned) {
                /* RT-1: Sink/Local blocks MUST remain Q8_0 Hot (fail-closed if downgraded) */
                if (btir[blk] != KONT_EMMU_BT8_TIER_Q8_HOT) return 0;
                kept_blks[n_kept++] = blk;
                continue;
            }
            const uint16_t *kmin = k_min_fp16 + ((size_t)kvh * n_blocks + blk) * head_dim;
            const uint16_t *kmax = k_max_fp16 + ((size_t)kvh * n_blocks + blk) * head_dim;
            float ub = 0.0f;
            for (uint32_t d = 0u; d < head_dim; ++d) {
                float qv = q_rep[d];
                float kv = (qv >= 0.0f) ? kont_bt8_fp16_to_f32(kmax[d]) : kont_bt8_fp16_to_f32(kmin[d]);
                ub += qv * kv;
            }
            if (ub * inv_sqrt_d >= threshold) kept_blks[n_kept++] = blk;
        }
        if (out_kept_per_qh) out_kept_per_qh[qh] = n_kept;

        /* 2. 8-Query Single-Sweep SMMLA over kept blocks (4x less KV slab traffic!) */
        for (uint32_t b0 = 0u; b0 < B; b0 += 8u) {
            uint32_t cnt = (b0 + 8u <= B) ? 8u : (B - b0);
            float m_val[8], l_val[8];
            for (uint32_t u = 0u; u < 8u; ++u) {
                uint32_t bi = b0 + ((u < cnt) ? u : (cnt - 1u));
                const float *qp = q_batch + ((size_t)bi * n_q_heads + qh) * head_dim;
                kont_emmu_q8_quantize_vec(qp, head_dim, q8_buf[u], &q8_sc[u]);
                m_val[u] = -1e30f;
                l_val[u] = 0.0f;
                for (uint32_t d = 0u; d < head_dim; ++d) acc[u][d] = 0.0f;
            }

            for (uint32_t ki = 0u; ki < n_kept; ++ki) {
                uint32_t blk  = kept_blks[ki];
                uint8_t  tier = btir[blk];
                size_t tok_base = ((size_t)kvh * n_blocks + blk) * blk_tokens;

                /* Block-level Flash Online Softmax (32-token chunk):
                 * 1. Pure SMMLA K-sweep (0 expf, 0 acc rescales inside K-loop!)
                 * 2. Single NEON acc rescale per 32-token block (16x fewer rescales!)
                 * 3. 4-wide NEON expf4 + single V-sweep across all 8 queries! */
                uint32_t t_blk = 0u;
                while (t_blk < blk_tokens) {
                    uint32_t chunk = blk_tokens - t_blk;
                    if (chunk > 32u) chunk = 32u;
                    float sc_buf[8][32];
                    float m_blk[8];
                    for (uint32_t u = 0u; u < 8u; ++u) m_blk[u] = -1e30f;

                    for (uint32_t t = 0u; t < chunk; t += 2u) {
                        size_t t0 = tok_base + t_blk + t;
                        size_t t1 = t0 + 1u;
                        int32_t d0[8], d1[8];
                        float ks0, ks1;
                        if (tier == KONT_EMMU_BT8_TIER_Q8_HOT) {
                            kont_bt8_q8_dot_8x2(
                                q8_buf[0], q8_buf[1], q8_buf[2], q8_buf[3],
                                q8_buf[4], q8_buf[5], q8_buf[6], q8_buf[7],
                                k_slab_q8 + t0 * head_dim, k_slab_q8 + t1 * head_dim,
                                head_dim, d0, d1);
                            ks0 = k_scales_q8[t0]; ks1 = k_scales_q8[t1];
                        } else {
                            size_t hd2 = head_dim >> 1u;
                            kont_bt8_q4_dot_8x2(
                                q8_buf[0], q8_buf[1], q8_buf[2], q8_buf[3],
                                q8_buf[4], q8_buf[5], q8_buf[6], q8_buf[7],
                                k_slab_q4 + t0 * hd2, k_slab_q4 + t1 * hd2,
                                head_dim, d0, d1);
                            ks0 = k_scales_q4[t0]; ks1 = k_scales_q4[t1];
                        }
                        for (uint32_t u = 0u; u < 8u; ++u) {
                            float sb = q8_sc[u] * inv_sqrt_d;
                            float s0 = (float)d0[u] * (sb * ks0);
                            float s1 = (float)d1[u] * (sb * ks1);
                            sc_buf[u][t]      = s0;
                            sc_buf[u][t + 1u] = s1;
                            float sm = (s0 > s1) ? s0 : s1;
                            if (sm > m_blk[u]) m_blk[u] = sm;
                        }
                    }

                    /* Single rescale per 32-token chunk + 4-wide NEON expf4 */
                    for (uint32_t u = 0u; u < 8u; ++u) {
                        float mn = (m_blk[u] > m_val[u]) ? m_blk[u] : m_val[u];
                        float al = expf(m_val[u] - mn);
                        if (al != 1.0f && l_val[u] > 0.0f) {
                            kont_bt8_scale_acc_row(acc[u], al, head_dim);
                        }
                        float l_add = 0.0f;
                        uint32_t t = 0u;
#if defined(__aarch64__) && !defined(KONT_CPU_FORCE_SCALAR)
                        float32x4_t mnv = vdupq_n_f32(mn);
                        float32x4_t lv  = vdupq_n_f32(0.0f);
                        for (; t + 4u <= chunk; t += 4u) {
                            float32x4_t ev = kont_bt8_neon_expf4(vsubq_f32(vld1q_f32(&sc_buf[u][t]), mnv));
                            vst1q_f32(&sc_buf[u][t], ev);
                            lv = vaddq_f32(lv, ev);
                        }
                        l_add = vaddvq_f32(lv);
#endif
                        for (; t < chunk; ++t) {
                            float e = expf(sc_buf[u][t] - mn);
                            sc_buf[u][t] = e;
                            l_add += e;
                        }
                        l_val[u] = l_val[u] * al + l_add;
                        m_val[u] = mn;
                    }

                    /* Single V-sweep across all 8 queries */
                    for (uint32_t t = 0u; t < chunk; ++t) {
                        size_t ti = tok_base + t_blk + t;
                        float wt[8];
                        for (uint32_t u = 0u; u < 8u; ++u) wt[u] = sc_buf[u][t];
                        if (tier == KONT_EMMU_BT8_TIER_Q8_HOT) {
                            kont_bt8_accum_v_q8_8q(acc, wt, v_slab_q8 + ti * head_dim, v_scales_q8[ti], head_dim);
                        } else {
                            kont_bt8_accum_v_q4_8q(acc, wt, v_slab_q4 + ti * (head_dim >> 1u), v_scales_q4[ti], head_dim);
                        }
                    }
                    t_blk += chunk;
                }
            }

            for (uint32_t u = 0u; u < cnt; ++u) {
                float inv_l = (l_val[u] > 0.0f) ? (1.0f / l_val[u]) : 0.0f;
                float *dst  = out_batch + ((size_t)(b0 + u) * n_q_heads + qh) * head_dim;
                for (uint32_t d = 0u; d < head_dim; ++d) dst[d] = acc[u][d] * inv_l;
            }
        }
    }
    return 1;
}

/* =========================================================================
 * 3. Multi-Request Batched Q8_0 I8MM 8x2 GDN Speculative Tree Executor
 *    Linearizes `B_req * n_heads` independent `(req, head)` work items into
 *    ONE single C call (`[item_lo, item_hi)`), eliminating Scheme FFI loops!
 * ========================================================================= */
static inline int32_t kont_emmu_gdn_q8_i8mm_batched_req_range(
    int8_t *state_i8_all,         /* [B_req, n_heads, dv, dk] */
    float  *state_scales_all,     /* [B_req, n_heads, dv] */
    const float *q_all,           /* [B_req, n_heads, K, dk] */
    const float *k_all,           /* [B_req, n_heads, K, dk] */
    const float *v_all,           /* [B_req, n_heads, K, dv] */
    const float *alpha_all,       /* [B_req, n_heads, K] */
    const float *beta_all,        /* [B_req, n_heads, K] */
    const uint32_t *parent,       /* [K] */
    const uint16_t *anc_mask,     /* [K] */
    uint32_t B_req,
    uint32_t n_heads,
    uint32_t item_lo,
    uint32_t item_hi,
    uint32_t K,
    uint32_t dk,
    uint32_t dv,
    uint32_t wave_domain,
    const uint32_t *req_domains,  /* [B_req] */
    float *out_all)               /* [B_req, n_heads, K, dv] */
{
    if (!state_i8_all || !state_scales_all || !q_all || !k_all || !v_all ||
        !alpha_all || !beta_all || !req_domains || !out_all)
        return 0;
    if (B_req == 0u || B_req > KONT_EMMU_BT8_MAX_BATCH || n_heads == 0u) return 0;
    uint32_t total_items = B_req * n_heads;
    if (item_lo > item_hi || item_hi > total_items) return 0;
    if (wave_domain == 0u) return 0;
    for (uint32_t r = 0u; r < B_req; ++r) {
        if (req_domains[r] != wave_domain) return 0;
    }

    size_t s_req_stride  = (size_t)n_heads * dv * dk;
    size_t sc_req_stride = (size_t)n_heads * dv;
    size_t q_req_stride  = (size_t)n_heads * K * dk;
    size_t v_req_stride  = (size_t)n_heads * K * dv;
    size_t ab_req_stride = (size_t)n_heads * K;

    uint32_t cur = item_lo;
    while (cur < item_hi) {
        uint32_t r    = cur / n_heads;
        uint32_t h_lo = cur % n_heads;
        uint32_t rem  = item_hi - cur;
        uint32_t h_hi = h_lo + ((rem < (n_heads - h_lo)) ? rem : (n_heads - h_lo));
        int32_t ok = kont_emmu_gdn_q8_i8mm_spec_tree_range(
            state_i8_all     + (size_t)r * s_req_stride,
            state_scales_all + (size_t)r * sc_req_stride,
            q_all            + (size_t)r * q_req_stride,
            k_all            + (size_t)r * q_req_stride,
            v_all            + (size_t)r * v_req_stride,
            alpha_all        + (size_t)r * ab_req_stride,
            beta_all         + (size_t)r * ab_req_stride,
            parent, anc_mask, NULL,
            n_heads, h_lo, h_hi, K, 0u, dk, dv,
            req_domains[r], wave_domain,
            out_all          + (size_t)r * v_req_stride);
        if (!ok) return 0;
        cur += (h_hi - h_lo);
    }
    return 1;
}

#endif /* KONT_SIMD_EMMU_BATCHED_TREE_H */
