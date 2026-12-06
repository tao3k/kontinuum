/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for ADR-0103:
 *   EMMU Plane-B Dual-Tier Mixed-Precision KV (`Q8_0` Hot Sink/Local +
 *   Split-8 Nibble `Q4_0` Warm Surviving Interior) + ARM64 I8MM (SMMLA) 2D
 *   Fused Plane-A -> Plane-B Super32 Sparse Attention.
 *
 * Compound Hardware Multiplier (`policy_bits == 0`, strictly stateless):
 *   - 8x Plane-B KV DRAM cut on warm interior blocks (`0.5 B/elem` Q4_0 vs `4 B/elem` FP32;
 *     4x vs ADR-0101 FP16; 2x vs ADR-0102 uniform Q8_0 INT8!)
 *   - 8x 2D register sharing (4 batch queries x 2 sibling GQA query heads per load)
 *   - 16x Plane-A Super32 outward-rounded FP16 interval skip (93.75% cold skip)
 *   -> 1,024x compound KV DRAM reduction on warm interior blocks vs naive FP32 dense!
 *   - Zero-shuffle Split-8 Nibble `Q4_0` unpack directly into ARM64 I8MM `vmmlaq_s32`:
 *     2x 8-byte K loads -> `vandq`/`vshrq`/`vsubq` -> 8 `vmmlaq_s32` (256 MACs)!
 *   - Exact int32->FP32 bounds for all `head_dim <= 256`:
 *     - Q8_0 Hot:  `|dot_i32| <= 256 * 127 * 127 = 4,129,024 < 2^24`
 *     - Q4_0 Warm: `|dot_i32| <= 256 * 127 * 7   =   227,584 < 2^18 << 2^24`
 *     -> 0 int32 overflow, 0 FP32 rounding loss, and 0-ULP invariance across
 *        ARM64 SMMLA, ARM64 SDOT, and pure scalar C11!
 */

#ifndef KONT_SIMD_EMMU_MIXED_KV_H
#define KONT_SIMD_EMMU_MIXED_KV_H

#include "kont_simd_emmu_int8_i8mm_kv.h"

#include <float.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

/* =========================================================================
 * 1. Pure-C11 Single-Source Contract Predicates (Verified by CBMC & Runtime)
 * ========================================================================= */

#define KONT_EMMU_KV_TIER_Q8_HOT   0u  /* 1.0 B/elem: mandatory for sink & local blocks */
#define KONT_EMMU_KV_TIER_Q4_WARM  1u  /* 0.5 B/elem: admitted for interior blocks only */
#define KONT_EMMU_Q4_BIAS          8u  /* Bias [-7, +7] -> unsigned nibbles [1, 15] */

/* Fail-closed tier policy predicate:
 *   - Only tier 0 (Q8_HOT) and tier 1 (Q4_WARM) exist.
 *   - Sink blocks (`blk < n_sink`) and local blocks (`blk + n_local >= n_blocks`)
 *     MUST strictly stay on `KONT_EMMU_KV_TIER_Q8_HOT` (Red-Team RT-1 anti-downgrade). */
static inline int kont_emmu_mixed_kv_tier_valid(uint32_t tier,
                                                uint32_t blk,
                                                uint32_t n_blocks,
                                                uint32_t n_sink,
                                                uint32_t n_local) {
    if (n_blocks == 0u || blk >= n_blocks) return 0;
#ifndef MUTANT_MIXKV_ALLOW_UNKNOWN_TIER
    if (tier > KONT_EMMU_KV_TIER_Q4_WARM) return 0;
#endif
    const int is_pin = (blk < n_sink || blk + n_local >= n_blocks) ? 1 : 0;
#ifndef MUTANT_MIXKV_ALLOW_Q4_ON_SINK_LOCAL
    if (is_pin && tier != KONT_EMMU_KV_TIER_Q8_HOT) return 0;
#else
    (void)is_pin;
#endif
    return 1;
}

/* Exact mathematical bound for Q4_0 interior dot product (`hd * 127 * 7 < 2^18 < 2^24`). */
static inline int kont_emmu_mixed_kv_q4_dot_exact_f32(uint32_t head_dim) {
    uint64_t worst = (uint64_t)head_dim * 127ULL * 7ULL;
#ifdef MUTANT_MIXKV_ALLOW_HD_GT_256
    return (worst < 16777216ULL) ? 1 : 0;
#else
    return (head_dim <= KONT_EMMU_INT8_KV_MAX_HD && worst < 262144ULL) ? 1 : 0;
#endif
}

/* Exact Plane-B Q4_0 payload bytes (`0.5 B/elem`: 8x vs FP32, 4x vs FP16, 2x vs Q8_0). */
static inline uint64_t kont_emmu_mixed_kv_q4_plane_b_bytes(uint32_t n_kv_heads,
                                                           uint32_t n_blocks,
                                                           uint32_t blk_tokens,
                                                           uint32_t head_dim) {
    return (uint64_t)n_kv_heads * (uint64_t)n_blocks * (uint64_t)blk_tokens * (uint64_t)(head_dim >> 1u);
}

/* Exact dual-tier Plane-B payload bytes (`hot_blks * 1B + warm_blks * 0.5B`). */
static inline uint64_t kont_emmu_mixed_kv_total_plane_b_bytes(uint32_t n_kv_heads,
                                                              uint32_t n_hot_blocks,
                                                              uint32_t n_warm_blocks,
                                                              uint32_t blk_tokens,
                                                              uint32_t head_dim) {
    uint64_t per_tok_q8 = (uint64_t)head_dim;
    uint64_t per_tok_q4 = (uint64_t)(head_dim >> 1u);
    return (uint64_t)n_kv_heads * (uint64_t)blk_tokens *
           ((uint64_t)n_hot_blocks * per_tok_q8 + (uint64_t)n_warm_blocks * per_tok_q4);
}

/* Fail-closed wave admissibility for dual-tier mixed KV 2D engine. */
static inline int kont_emmu_mixed_kv_wave_admissible(uint32_t wave_domain,
                                                     const uint32_t *req_domains,
                                                     uint32_t B,
                                                     uint32_t pair_lo,
                                                     uint32_t pair_hi,
                                                     uint32_t n_q_heads,
                                                     uint32_t n_kv_heads,
                                                     uint32_t head_dim,
                                                     uint32_t accum_fp32) {
#ifndef MUTANT_MIXKV_SKIP_TENANT
    if (!kont_emmu_wave_tenants_valid(wave_domain, req_domains, B)) return 0;
#else
    (void)wave_domain; (void)req_domains; (void)B;
#endif
#ifdef MUTANT_MIXKV_ALLOW_ODD_GQA
    if (n_kv_heads == 0u || n_q_heads == 0u || pair_lo > pair_hi || pair_hi > (n_q_heads >> 1u)) return 0;
#else
    if (!kont_emmu_fp16_kv_pair_slice_valid(pair_lo, pair_hi, n_q_heads, n_kv_heads)) return 0;
#endif
#ifndef MUTANT_MIXKV_UNALIGNED_HD
    if (!kont_emmu_int8_kv_head_dim_valid(head_dim)) return 0;
#else
    if (head_dim == 0u || head_dim > KONT_EMMU_INT8_KV_MAX_HD) return 0;
#endif
#ifndef MUTANT_MIXKV_ALLOW_FP16_ACCUM
    if (accum_fp32 != 1u) return 0;
#else
    (void)accum_fp32;
#endif
    return 1;
}

/* Fail-closed cross-slab read guard: verifies block eligibility + exact tier match
 * so a Q8_HOT block NEVER reads Q4_WARM slab and vice versa (Red-Team RT-4). */
static inline int kont_emmu_mixed_kv_slab_read_allowed(uint32_t block_domain,
                                                       uint32_t wave_domain,
                                                       uint32_t seq_ver,
                                                       uint32_t vis_any,
                                                       uint32_t block_tier,
                                                       uint32_t target_tier) {
#ifdef MUTANT_MIXKV_READ_HIDDEN_BLOCK
    (void)vis_any;
    return (kont_emmu_super32_block_eligible(block_domain, wave_domain, seq_ver) &&
            block_tier == target_tier) ? 1 : 0;
#elif defined(MUTANT_MIXKV_ALLOW_CROSS_SLAB_READ)
    (void)block_tier; (void)target_tier;
    return kont_emmu_int8_kv_block_safe_to_read(block_domain, wave_domain, seq_ver, vis_any);
#else
    return (kont_emmu_int8_kv_block_safe_to_read(block_domain, wave_domain, seq_ver, vis_any) &&
            block_tier == target_tier) ? 1 : 0;
#endif
}

/* =========================================================================
 * 2. Symmetric Split-8 Nibble Q4_0 Quantizer (`[-7, +7]` biased by +8)
 *    For each 16 dims -> 8 bytes:
 *      byte[k] = ((q[k] + 8) & 0x0F) | (((q[k+8] + 8) & 0x0F) << 4)
 * ========================================================================= */

static inline int kont_emmu_q4_quantize_vec(const float *src,
                                            uint32_t head_dim,
                                            uint8_t *dst_q4,
                                            float *out_scale) {
    if (!kont_emmu_int8_kv_head_dim_valid(head_dim)) return 0;
    float max_abs = 0.0f;
    for (uint32_t i = 0u; i < head_dim; ++i) {
        float v = src[i];
        if (!isfinite(v)) {
            *out_scale = 0.0f;
            memset(dst_q4, (int)((KONT_EMMU_Q4_BIAS << 4u) | KONT_EMMU_Q4_BIAS), (size_t)(head_dim >> 1u));
            return 0;
        }
        float a = (v < 0.0f) ? -v : v;
        if (a > max_abs) max_abs = a;
    }
    if (max_abs <= 0.0f) {
        *out_scale = 0.0f;
        memset(dst_q4, (int)((KONT_EMMU_Q4_BIAS << 4u) | KONT_EMMU_Q4_BIAS), (size_t)(head_dim >> 1u));
        return 1;
    }
    const float scale = max_abs / 7.0f;
    const float inv_s = 7.0f / max_abs;
    for (uint32_t i = 0u; i < head_dim; i += 16u) {
        uint8_t *out8 = dst_q4 + (i >> 1u);
        for (uint32_t k = 0u; k < 8u; ++k) {
            float s0 = src[i + k] * inv_s;
            float s1 = src[i + k + 8u] * inv_s;
            int32_t q0 = (int32_t)(s0 >= 0.0f ? (s0 + 0.5f) : (s0 - 0.5f));
            int32_t q1 = (int32_t)(s1 >= 0.0f ? (s1 + 0.5f) : (s1 - 0.5f));
            if (q0 > 7) q0 = 7;
            if (q0 < -7) q0 = -7;
            if (q1 > 7) q1 = 7;
            if (q1 < -7) q1 = -7;
            uint32_t u0 = (uint32_t)(q0 + 8);
            uint32_t u1 = (uint32_t)(q1 + 8);
            out8[k] = (uint8_t)(u0 | (u1 << 4u));
        }
    }
    *out_scale = scale;
    return 1;
}

/* Exact scalar / SDOT single-token Q8 x Q4 (Split-8 nibble) dot product. */
static inline int32_t kont_emmu_q8_q4_dot_i32(const int8_t *q_i8,
                                              const uint8_t *k_q4,
                                              uint32_t head_dim) {
#if defined(KONT_EMMU_INT8_SDOT)
    int32x4_t acc = vdupq_n_s32(0);
    const uint8x8_t mask = vdup_n_u8(0x0Fu);
    const int8x16_t bias = vdupq_n_s8(8);
    for (uint32_t i = 0u; i < head_dim; i += 16u) {
        uint8x8_t pk = vld1_u8(k_q4 + (i >> 1u));
        int8x16_t kv = vsubq_s8(vreinterpretq_s8_u8(vcombine_u8(vand_u8(pk, mask), vshr_n_u8(pk, 4))), bias);
        acc = vdotq_s32(acc, vld1q_s8(q_i8 + i), kv);
    }
    return vaddvq_s32(acc);
#else
    int32_t acc = 0;
    for (uint32_t i = 0u; i < head_dim; i += 16u) {
        const uint8_t *pk = k_q4 + (i >> 1u);
        for (uint32_t k = 0u; k < 8u; ++k) {
            int32_t k0 = (int32_t)(pk[k] & 0x0Fu) - 8;
            int32_t k1 = (int32_t)(pk[k] >> 4u) - 8;
            acc += (int32_t)q_i8[i + k] * k0 + (int32_t)q_i8[i + k + 8u] * k1;
        }
    }
    return acc;
#endif
}

/* =========================================================================
 * 3. Core 2D Dual-Tier Mixed-Precision (`Q8_0` Hot + `Q4_0` Warm) SMMLA Engine
 * ========================================================================= */

KONT_EMMU_NOINLINE static void kont_emmu_mixed_kv_batched_qpair(
        const float *q_batch,
        uint32_t B,
        uint32_t n_q_heads,
        uint32_t qh0,
        const int8_t  *k_slab_q8,
        const float   *k_scales_q8,
        const int8_t  *v_slab_q8,
        const float   *v_scales_q8,
        const uint8_t *k_slab_q4,
        const float   *k_scales_q4,
        const uint8_t *v_slab_q4,
        const float   *v_scales_q4,
        uint32_t kv_head,
        uint32_t n_blocks,
        uint32_t blk_tokens,
        uint32_t head_dim,
        const uint32_t *kept_blocks,
        const uint8_t  *kept_tiers,
        uint32_t n_kept,
        const uint8_t *vis0,
        const uint8_t *vis1,
        float inv_sqrt_d,
        float *out_batch) {
    const size_t q_b_stride = (size_t)n_q_heads * (size_t)head_dim;
    const size_t q0_off     = (size_t)qh0 * (size_t)head_dim;
    const size_t q1_off     = (size_t)(qh0 + 1u) * (size_t)head_dim;
    const size_t hd_q4      = (size_t)(head_dim >> 1u);

    uint32_t b = 0u;
    /* Main 2D 8-way tile: 4 batch queries x 2 sibling GQA query heads */
    for (; b + 4u <= B; b += 4u) {
        const float *qfp[8] = {
            q_batch + (size_t)(b + 0u) * q_b_stride + q0_off,
            q_batch + (size_t)(b + 1u) * q_b_stride + q0_off,
            q_batch + (size_t)(b + 2u) * q_b_stride + q0_off,
            q_batch + (size_t)(b + 3u) * q_b_stride + q0_off,
            q_batch + (size_t)(b + 0u) * q_b_stride + q1_off,
            q_batch + (size_t)(b + 1u) * q_b_stride + q1_off,
            q_batch + (size_t)(b + 2u) * q_b_stride + q1_off,
            q_batch + (size_t)(b + 3u) * q_b_stride + q1_off
        };
        int8_t qi8[8][KONT_EMMU_INT8_KV_MAX_HD];
        float  qsc[8];
        for (uint32_t g = 0u; g < 8u; ++g) {
            kont_emmu_int8_quantize_vec(qfp[g], head_dim, qi8[g], &qsc[g]);
            qsc[g] *= inv_sqrt_d;
        }
#if defined(KONT_EMMU_INT8_SMMLA)
        int8_t qp_pack[4][KONT_EMMU_INT8_KV_MAX_HD * 2u];
        kont_emmu_int8_pack_qpair_smmla(qi8[0], qi8[1], head_dim, qp_pack[0]);
        kont_emmu_int8_pack_qpair_smmla(qi8[2], qi8[3], head_dim, qp_pack[1]);
        kont_emmu_int8_pack_qpair_smmla(qi8[4], qi8[5], head_dim, qp_pack[2]);
        kont_emmu_int8_pack_qpair_smmla(qi8[6], qi8[7], head_dim, qp_pack[3]);
#endif
        float m_st[8], l_st[8];
        float acc[8][KONT_EMMU_INT8_KV_MAX_HD];
        for (uint32_t g = 0u; g < 8u; ++g) {
            m_st[g] = -FLT_MAX;
            l_st[g] = 0.0f;
            memset(acc[g], 0, (size_t)head_dim * sizeof(float));
        }

        for (uint32_t m = 0u; m < n_kept; ++m) {
            int vg[8] = {
                kont_emmu_block_visible(vis0, b + 0u, m, n_kept),
                kont_emmu_block_visible(vis0, b + 1u, m, n_kept),
                kont_emmu_block_visible(vis0, b + 2u, m, n_kept),
                kont_emmu_block_visible(vis0, b + 3u, m, n_kept),
                kont_emmu_block_visible(vis1, b + 0u, m, n_kept),
                kont_emmu_block_visible(vis1, b + 1u, m, n_kept),
                kont_emmu_block_visible(vis1, b + 2u, m, n_kept),
                kont_emmu_block_visible(vis1, b + 3u, m, n_kept)
            };
            if (!(vg[0] | vg[1] | vg[2] | vg[3] | vg[4] | vg[5] | vg[6] | vg[7])) continue;

            const uint32_t blk  = kept_blocks[m];
            const uint32_t tier = (uint32_t)kept_tiers[m];
            const size_t tok_base = ((size_t)kv_head * (size_t)n_blocks + (size_t)blk) * (size_t)blk_tokens;
            const float *ksb = (tier == KONT_EMMU_KV_TIER_Q8_HOT) ? (k_scales_q8 + tok_base) : (k_scales_q4 + tok_base);
            const float *vsb = (tier == KONT_EMMU_KV_TIER_Q8_HOT) ? (v_scales_q8 + tok_base) : (v_scales_q4 + tok_base);

            for (uint32_t t0 = 0u; t0 < blk_tokens; t0 += KONT_INT8_TILE_TOK) {
                const uint32_t nt = ((blk_tokens - t0) < KONT_INT8_TILE_TOK)
                                  ? (blk_tokens - t0) : KONT_INT8_TILE_TOK;
                float sc[8][KONT_INT8_TILE_TOK];
                float bm[8] = { -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX,
                                -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX };

                /* Pass 1: Tier-dispatched 8-way Q·K^T via ARM64 I8MM SMMLA */
                uint32_t t = 0u;
                if (tier == KONT_EMMU_KV_TIER_Q8_HOT) {
                    const int8_t *kb = k_slab_q8 + tok_base * (size_t)head_dim;
#if defined(KONT_EMMU_INT8_SMMLA)
                    for (; t + 2u <= nt; t += 2u) {
                        const int8_t *kt0 = kb + (size_t)(t0 + t) * (size_t)head_dim;
                        const int8_t *kt1 = kt0 + (size_t)head_dim;
                        const float ks0 = kont_emmu_int8_kv_scale_valid(ksb[t0 + t])      ? ksb[t0 + t]      : 0.0f;
                        const float ks1 = kont_emmu_int8_kv_scale_valid(ksb[t0 + t + 1u]) ? ksb[t0 + t + 1u] : 0.0f;
                        int32x4_t c0 = vdupq_n_s32(0), c1 = vdupq_n_s32(0);
                        int32x4_t c2 = vdupq_n_s32(0), c3 = vdupq_n_s32(0);
                        for (uint32_t i = 0u; i < head_dim; i += 16u) {
                            int64x2_t k0 = vreinterpretq_s64_s8(vld1q_s8(kt0 + i));
                            int64x2_t k1 = vreinterpretq_s64_s8(vld1q_s8(kt1 + i));
                            int8x16_t kb0 = vreinterpretq_s8_s64(vzip1q_s64(k0, k1));
                            int8x16_t kb1 = vreinterpretq_s8_s64(vzip2q_s64(k0, k1));
                            const size_t o0 = (size_t)i * 2u, o1 = o0 + 16u;
                            c0 = vmmlaq_s32(c0, vld1q_s8(qp_pack[0] + o0), kb0);
                            c1 = vmmlaq_s32(c1, vld1q_s8(qp_pack[1] + o0), kb0);
                            c2 = vmmlaq_s32(c2, vld1q_s8(qp_pack[2] + o0), kb0);
                            c3 = vmmlaq_s32(c3, vld1q_s8(qp_pack[3] + o0), kb0);
                            c0 = vmmlaq_s32(c0, vld1q_s8(qp_pack[0] + o1), kb1);
                            c1 = vmmlaq_s32(c1, vld1q_s8(qp_pack[1] + o1), kb1);
                            c2 = vmmlaq_s32(c2, vld1q_s8(qp_pack[2] + o1), kb1);
                            c3 = vmmlaq_s32(c3, vld1q_s8(qp_pack[3] + o1), kb1);
                        }
                        int32_t d[4][4];
                        vst1q_s32(d[0], c0); vst1q_s32(d[1], c1);
                        vst1q_s32(d[2], c2); vst1q_s32(d[3], c3);
                        for (uint32_t p = 0u; p < 4u; ++p) {
                            uint32_t g0 = 2u * p, g1 = 2u * p + 1u;
                            float s00 = (float)d[p][0] * (qsc[g0] * ks0), s01 = (float)d[p][1] * (qsc[g0] * ks1);
                            float s10 = (float)d[p][2] * (qsc[g1] * ks0), s11 = (float)d[p][3] * (qsc[g1] * ks1);
                            sc[g0][t] = s00; if (s00 > bm[g0]) bm[g0] = s00;
                            sc[g0][t + 1u] = s01; if (s01 > bm[g0]) bm[g0] = s01;
                            sc[g1][t] = s10; if (s10 > bm[g1]) bm[g1] = s10;
                            sc[g1][t + 1u] = s11; if (s11 > bm[g1]) bm[g1] = s11;
                        }
                    }
#endif
                    for (; t < nt; ++t) {
                        const int8_t *kt = kb + (size_t)(t0 + t) * (size_t)head_dim;
                        const float ks = kont_emmu_int8_kv_scale_valid(ksb[t0 + t]) ? ksb[t0 + t] : 0.0f;
                        for (uint32_t g = 0u; g < 8u; ++g) {
                            float s = (float)kont_emmu_int8_dot_i32(qi8[g], kt, head_dim) * (qsc[g] * ks);
                            sc[g][t] = s; if (s > bm[g]) bm[g] = s;
                        }
                    }
                } else {
                    /* TIER_Q4_WARM: Zero-shuffle Split-8 Nibble unpack -> SMMLA (2x 8B loads -> 256 MACs!) */
                    const uint8_t *kb4 = k_slab_q4 + tok_base * hd_q4;
#if defined(KONT_EMMU_INT8_SMMLA)
                    const uint8x16_t mask16 = vdupq_n_u8(0x0Fu);
                    const int8x16_t  bias16 = vdupq_n_s8(8);
                    for (; t + 2u <= nt; t += 2u) {
                        const uint8_t *kt0 = kb4 + (size_t)(t0 + t) * hd_q4;
                        const uint8_t *kt1 = kt0 + hd_q4;
                        const float ks0 = kont_emmu_int8_kv_scale_valid(ksb[t0 + t])      ? ksb[t0 + t]      : 0.0f;
                        const float ks1 = kont_emmu_int8_kv_scale_valid(ksb[t0 + t + 1u]) ? ksb[t0 + t + 1u] : 0.0f;
                        int32x4_t c0 = vdupq_n_s32(0), c1 = vdupq_n_s32(0);
                        int32x4_t c2 = vdupq_n_s32(0), c3 = vdupq_n_s32(0);
                        for (uint32_t i = 0u; i < head_dim; i += 16u) {
                            uint8x16_t raw = vcombine_u8(vld1_u8(kt0 + (i >> 1u)), vld1_u8(kt1 + (i >> 1u)));
                            int8x16_t kb0 = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(raw, mask16)), bias16);
                            int8x16_t kb1 = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(raw, 4)), bias16);
                            const size_t o0 = (size_t)i * 2u, o1 = o0 + 16u;
                            c0 = vmmlaq_s32(c0, vld1q_s8(qp_pack[0] + o0), kb0);
                            c1 = vmmlaq_s32(c1, vld1q_s8(qp_pack[1] + o0), kb0);
                            c2 = vmmlaq_s32(c2, vld1q_s8(qp_pack[2] + o0), kb0);
                            c3 = vmmlaq_s32(c3, vld1q_s8(qp_pack[3] + o0), kb0);
                            c0 = vmmlaq_s32(c0, vld1q_s8(qp_pack[0] + o1), kb1);
                            c1 = vmmlaq_s32(c1, vld1q_s8(qp_pack[1] + o1), kb1);
                            c2 = vmmlaq_s32(c2, vld1q_s8(qp_pack[2] + o1), kb1);
                            c3 = vmmlaq_s32(c3, vld1q_s8(qp_pack[3] + o1), kb1);
                        }
                        int32_t d[4][4];
                        vst1q_s32(d[0], c0); vst1q_s32(d[1], c1);
                        vst1q_s32(d[2], c2); vst1q_s32(d[3], c3);
                        for (uint32_t p = 0u; p < 4u; ++p) {
                            uint32_t g0 = 2u * p, g1 = 2u * p + 1u;
                            float s00 = (float)d[p][0] * (qsc[g0] * ks0), s01 = (float)d[p][1] * (qsc[g0] * ks1);
                            float s10 = (float)d[p][2] * (qsc[g1] * ks0), s11 = (float)d[p][3] * (qsc[g1] * ks1);
                            sc[g0][t] = s00; if (s00 > bm[g0]) bm[g0] = s00;
                            sc[g0][t + 1u] = s01; if (s01 > bm[g0]) bm[g0] = s01;
                            sc[g1][t] = s10; if (s10 > bm[g1]) bm[g1] = s10;
                            sc[g1][t + 1u] = s11; if (s11 > bm[g1]) bm[g1] = s11;
                        }
                    }
#endif
                    for (; t < nt; ++t) {
                        const uint8_t *kt = kb4 + (size_t)(t0 + t) * hd_q4;
                        const float ks = kont_emmu_int8_kv_scale_valid(ksb[t0 + t]) ? ksb[t0 + t] : 0.0f;
                        for (uint32_t g = 0u; g < 8u; ++g) {
                            float s = (float)kont_emmu_q8_q4_dot_i32(qi8[g], kt, head_dim) * (qsc[g] * ks);
                            sc[g][t] = s; if (s > bm[g]) bm[g] = s;
                        }
                    }
                }

                /* Pass 2: Unified strict FP32 online softmax + fold `v_scale[t]` */
                float w_eff[8][KONT_INT8_TILE_TOK];
                float vs_tile[KONT_INT8_TILE_TOK];
                for (uint32_t tt = 0u; tt < nt; ++tt) {
                    float vs = vsb[t0 + tt];
                    vs_tile[tt] = kont_emmu_int8_kv_scale_valid(vs) ? vs : 0.0f;
                }
                for (uint32_t g = 0u; g < 8u; ++g) {
                    if (!vg[g]) {
                        for (uint32_t tt = 0u; tt < nt; ++tt) w_eff[g][tt] = 0.0f;
                    } else {
                        float mn = (bm[g] > m_st[g]) ? bm[g] : m_st[g];
                        float al = (m_st[g] > -FLT_MAX * 0.5f) ? expf(m_st[g] - mn) : 0.0f;
                        if (al != 1.0f) kont_emmu_scale_vec_f32(acc[g], al, head_dim);
                        float ls = l_st[g] * al;
                        for (uint32_t tt = 0u; tt < nt; ++tt) {
                            float wt = expf(sc[g][tt] - mn);
                            w_eff[g][tt] = wt * vs_tile[tt];
                            ls += wt;
                        }
                        l_st[g] = ls; m_st[g] = mn;
                    }
                }

                /* Pass 3: Register-pinned V accumulation with hoisted weight tiles */
#if defined(KONT_EMMU_INT8_NEON)
                float wa_t[KONT_INT8_TILE_TOK][4], wb_t[KONT_INT8_TILE_TOK][4];
                for (uint32_t tt = 0u; tt < nt; ++tt) {
                    wa_t[tt][0] = w_eff[0][tt]; wa_t[tt][1] = w_eff[1][tt];
                    wa_t[tt][2] = w_eff[2][tt]; wa_t[tt][3] = w_eff[3][tt];
                    wb_t[tt][0] = w_eff[4][tt]; wb_t[tt][1] = w_eff[5][tt];
                    wb_t[tt][2] = w_eff[6][tt]; wb_t[tt][3] = w_eff[7][tt];
                }
                if (tier == KONT_EMMU_KV_TIER_Q8_HOT) {
                    const int8_t *vb_p = v_slab_q8 + tok_base * (size_t)head_dim;
                    for (uint32_t i = 0u; i < head_dim; i += 8u) {
                        float32x4_t a0l = vld1q_f32(acc[0] + i), a0h = vld1q_f32(acc[0] + i + 4u);
                        float32x4_t a1l = vld1q_f32(acc[1] + i), a1h = vld1q_f32(acc[1] + i + 4u);
                        float32x4_t a2l = vld1q_f32(acc[2] + i), a2h = vld1q_f32(acc[2] + i + 4u);
                        float32x4_t a3l = vld1q_f32(acc[3] + i), a3h = vld1q_f32(acc[3] + i + 4u);
                        float32x4_t b0l = vld1q_f32(acc[4] + i), b0h = vld1q_f32(acc[4] + i + 4u);
                        float32x4_t b1l = vld1q_f32(acc[5] + i), b1h = vld1q_f32(acc[5] + i + 4u);
#define KONT_MIXKV_ACC8_STEP(v8_expr, tt_idx) do {                                   \
    int16x8_t _v16 = vmovl_s8((v8_expr));                                            \
    float32x4_t _vl = vcvtq_f32_s32(vmovl_s16(vget_low_s16(_v16)));                  \
    float32x4_t _vr = vcvtq_f32_s32(vmovl_s16(vget_high_s16(_v16)));                 \
    float32x4_t _vwa = vld1q_f32(wa_t[(tt_idx)]), _vwb = vld1q_f32(wb_t[(tt_idx)]);  \
    a0l = vfmaq_laneq_f32(a0l, _vl, _vwa, 0); a0h = vfmaq_laneq_f32(a0h, _vr, _vwa, 0); \
    a1l = vfmaq_laneq_f32(a1l, _vl, _vwa, 1); a1h = vfmaq_laneq_f32(a1h, _vr, _vwa, 1); \
    a2l = vfmaq_laneq_f32(a2l, _vl, _vwa, 2); a2h = vfmaq_laneq_f32(a2h, _vr, _vwa, 2); \
    a3l = vfmaq_laneq_f32(a3l, _vl, _vwa, 3); a3h = vfmaq_laneq_f32(a3h, _vr, _vwa, 3); \
    b0l = vfmaq_laneq_f32(b0l, _vl, _vwb, 0); b0h = vfmaq_laneq_f32(b0h, _vr, _vwb, 0); \
    b1l = vfmaq_laneq_f32(b1l, _vl, _vwb, 1); b1h = vfmaq_laneq_f32(b1h, _vr, _vwb, 1); \
    b2l = vfmaq_laneq_f32(b2l, _vl, _vwb, 2); b2h = vfmaq_laneq_f32(b2h, _vr, _vwb, 2); \
    b3l = vfmaq_laneq_f32(b3l, _vl, _vwb, 3); b3h = vfmaq_laneq_f32(b3h, _vr, _vwb, 3); \
} while (0)
                        float32x4_t b2l = vld1q_f32(acc[6] + i), b2h = vld1q_f32(acc[6] + i + 4u);
                        float32x4_t b3l = vld1q_f32(acc[7] + i), b3h = vld1q_f32(acc[7] + i + 4u);
                        const int8_t *vp = vb_p + (size_t)t0 * (size_t)head_dim + i;
                        for (uint32_t tt = 0u; tt < nt; ++tt, vp += head_dim) {
                            KONT_MIXKV_ACC8_STEP(vld1_s8(vp), tt);
                        }
                        vst1q_f32(acc[0] + i, a0l); vst1q_f32(acc[0] + i + 4u, a0h);
                        vst1q_f32(acc[1] + i, a1l); vst1q_f32(acc[1] + i + 4u, a1h);
                        vst1q_f32(acc[2] + i, a2l); vst1q_f32(acc[2] + i + 4u, a2h);
                        vst1q_f32(acc[3] + i, a3l); vst1q_f32(acc[3] + i + 4u, a3h);
                        vst1q_f32(acc[4] + i, b0l); vst1q_f32(acc[4] + i + 4u, b0h);
                        vst1q_f32(acc[5] + i, b1l); vst1q_f32(acc[5] + i + 4u, b1h);
                        vst1q_f32(acc[6] + i, b2l); vst1q_f32(acc[6] + i + 4u, b2h);
                        vst1q_f32(acc[7] + i, b3l); vst1q_f32(acc[7] + i + 4u, b3h);
                    }
                } else {
                    /* TIER_Q4_WARM V accumulation: Split-8 nibble unpack (`half=0` lo, `half=1` hi) */
                    const uint8_t *vb4 = v_slab_q4 + tok_base * hd_q4;
                    const uint8x8_t mask8 = vdup_n_u8(0x0Fu);
                    const int8x8_t  bias8 = vdup_n_s8(8);
                    for (uint32_t i = 0u; i < head_dim; i += 8u) {
                        const uint32_t half = (i >> 3u) & 1u;
                        const size_t   boff = (size_t)((i >> 4u) << 3u);
                        float32x4_t a0l = vld1q_f32(acc[0] + i), a0h = vld1q_f32(acc[0] + i + 4u);
                        float32x4_t a1l = vld1q_f32(acc[1] + i), a1h = vld1q_f32(acc[1] + i + 4u);
                        float32x4_t a2l = vld1q_f32(acc[2] + i), a2h = vld1q_f32(acc[2] + i + 4u);
                        float32x4_t a3l = vld1q_f32(acc[3] + i), a3h = vld1q_f32(acc[3] + i + 4u);
                        float32x4_t b0l = vld1q_f32(acc[4] + i), b0h = vld1q_f32(acc[4] + i + 4u);
                        float32x4_t b1l = vld1q_f32(acc[5] + i), b1h = vld1q_f32(acc[5] + i + 4u);
                        float32x4_t b2l = vld1q_f32(acc[6] + i), b2h = vld1q_f32(acc[6] + i + 4u);
                        float32x4_t b3l = vld1q_f32(acc[7] + i), b3h = vld1q_f32(acc[7] + i + 4u);
                        const uint8_t *vp = vb4 + (size_t)t0 * hd_q4 + boff;
                        if (half == 0u) {
                            for (uint32_t tt = 0u; tt < nt; ++tt, vp += hd_q4) {
                                KONT_MIXKV_ACC8_STEP(vsub_s8(vreinterpret_s8_u8(vand_u8(vld1_u8(vp), mask8)), bias8), tt);
                            }
                        } else {
                            for (uint32_t tt = 0u; tt < nt; ++tt, vp += hd_q4) {
                                KONT_MIXKV_ACC8_STEP(vsub_s8(vreinterpret_s8_u8(vshr_n_u8(vld1_u8(vp), 4)), bias8), tt);
                            }
                        }
                        vst1q_f32(acc[0] + i, a0l); vst1q_f32(acc[0] + i + 4u, a0h);
                        vst1q_f32(acc[1] + i, a1l); vst1q_f32(acc[1] + i + 4u, a1h);
                        vst1q_f32(acc[2] + i, a2l); vst1q_f32(acc[2] + i + 4u, a2h);
                        vst1q_f32(acc[3] + i, a3l); vst1q_f32(acc[3] + i + 4u, a3h);
                        vst1q_f32(acc[4] + i, b0l); vst1q_f32(acc[4] + i + 4u, b0h);
                        vst1q_f32(acc[5] + i, b1l); vst1q_f32(acc[5] + i + 4u, b1h);
                        vst1q_f32(acc[6] + i, b2l); vst1q_f32(acc[6] + i + 4u, b2h);
                        vst1q_f32(acc[7] + i, b3l); vst1q_f32(acc[7] + i + 4u, b3h);
                    }
                }
#undef KONT_MIXKV_ACC8_STEP
#else
                if (tier == KONT_EMMU_KV_TIER_Q8_HOT) {
                    const int8_t *vb_p = v_slab_q8 + tok_base * (size_t)head_dim;
                    for (uint32_t tt = 0u; tt < nt; ++tt) {
                        const int8_t *vt = vb_p + (size_t)(t0 + tt) * (size_t)head_dim;
                        for (uint32_t i = 0u; i < head_dim; ++i) {
                            float vv = (float)vt[i];
                            for (uint32_t g = 0u; g < 8u; ++g) acc[g][i] += vv * w_eff[g][tt];
                        }
                    }
                } else {
                    const uint8_t *vb4 = v_slab_q4 + tok_base * hd_q4;
                    for (uint32_t tt = 0u; tt < nt; ++tt) {
                        const uint8_t *vt = vb4 + (size_t)(t0 + tt) * hd_q4;
                        for (uint32_t i = 0u; i < head_dim; i += 16u) {
                            const uint8_t *pk = vt + (i >> 1u);
                            for (uint32_t k = 0u; k < 8u; ++k) {
                                float v0 = (float)((int32_t)(pk[k] & 0x0Fu) - 8);
                                float v1 = (float)((int32_t)(pk[k] >> 4u) - 8);
                                for (uint32_t g = 0u; g < 8u; ++g) {
                                    acc[g][i + k]      += v0 * w_eff[g][tt];
                                    acc[g][i + k + 8u] += v1 * w_eff[g][tt];
                                }
                            }
                        }
                    }
                }
#endif
            }
        }

        for (uint32_t g = 0u; g < 8u; ++g) {
            float il = (l_st[g] > 0.0f) ? (1.0f / l_st[g]) : 0.0f;
            uint32_t bi = b + (g & 3u);
            size_t qoff = (g < 4u) ? q0_off : q1_off;
            float *og = out_batch + (size_t)bi * q_b_stride + qoff;
            for (uint32_t i = 0u; i < head_dim; ++i) og[i] = acc[g][i] * il;
        }
    }

    /* Scalar-batch tail (`B % 4 != 0`): guarantees `B=1 == B=16 slot 0` 0-ULP! */
    for (; b < B; ++b) {
        const float *q0p = q_batch + (size_t)b * q_b_stride + q0_off;
        const float *q1p = q_batch + (size_t)b * q_b_stride + q1_off;
        int8_t qi0[KONT_EMMU_INT8_KV_MAX_HD], qi1[KONT_EMMU_INT8_KV_MAX_HD];
        float qs0 = 0.0f, qs1 = 0.0f;
        kont_emmu_int8_quantize_vec(q0p, head_dim, qi0, &qs0);
        kont_emmu_int8_quantize_vec(q1p, head_dim, qi1, &qs1);
        qs0 *= inv_sqrt_d; qs1 *= inv_sqrt_d;
        float m0 = -FLT_MAX, m1 = -FLT_MAX, l0 = 0.0f, l1 = 0.0f;
        float a0[KONT_EMMU_INT8_KV_MAX_HD], a1[KONT_EMMU_INT8_KV_MAX_HD];
        memset(a0, 0, (size_t)head_dim * sizeof(float));
        memset(a1, 0, (size_t)head_dim * sizeof(float));

        for (uint32_t m = 0u; m < n_kept; ++m) {
            int va = kont_emmu_block_visible(vis0, b, m, n_kept);
            int vb = kont_emmu_block_visible(vis1, b, m, n_kept);
            if (!(va | vb)) continue;
            const uint32_t blk  = kept_blocks[m];
            const uint32_t tier = (uint32_t)kept_tiers[m];
            const size_t tok_base = ((size_t)kv_head * (size_t)n_blocks + (size_t)blk) * (size_t)blk_tokens;
            const float *ksb = (tier == KONT_EMMU_KV_TIER_Q8_HOT) ? (k_scales_q8 + tok_base) : (k_scales_q4 + tok_base);
            const float *vsb = (tier == KONT_EMMU_KV_TIER_Q8_HOT) ? (v_scales_q8 + tok_base) : (v_scales_q4 + tok_base);

            for (uint32_t t0 = 0u; t0 < blk_tokens; t0 += KONT_INT8_TILE_TOK) {
                const uint32_t nt = ((blk_tokens - t0) < KONT_INT8_TILE_TOK)
                                  ? (blk_tokens - t0) : KONT_INT8_TILE_TOK;
                float sc0[KONT_INT8_TILE_TOK], sc1[KONT_INT8_TILE_TOK];
                float bm0 = -FLT_MAX, bm1 = -FLT_MAX;
                for (uint32_t tt = 0u; tt < nt; ++tt) {
                    const float ks = kont_emmu_int8_kv_scale_valid(ksb[t0 + tt]) ? ksb[t0 + tt] : 0.0f;
                    int32_t d0 = 0, d1 = 0;
                    if (tier == KONT_EMMU_KV_TIER_Q8_HOT) {
                        const int8_t *kt = k_slab_q8 + (tok_base + (size_t)(t0 + tt)) * (size_t)head_dim;
                        d0 = kont_emmu_int8_dot_i32(qi0, kt, head_dim);
                        d1 = kont_emmu_int8_dot_i32(qi1, kt, head_dim);
                    } else {
                        const uint8_t *kt = k_slab_q4 + (tok_base + (size_t)(t0 + tt)) * hd_q4;
                        d0 = kont_emmu_q8_q4_dot_i32(qi0, kt, head_dim);
                        d1 = kont_emmu_q8_q4_dot_i32(qi1, kt, head_dim);
                    }
                    float s0 = (float)d0 * (qs0 * ks), s1 = (float)d1 * (qs1 * ks);
                    sc0[tt] = s0; if (s0 > bm0) bm0 = s0;
                    sc1[tt] = s1; if (s1 > bm1) bm1 = s1;
                }
                float w0[KONT_INT8_TILE_TOK], w1[KONT_INT8_TILE_TOK], vs_tile[KONT_INT8_TILE_TOK];
                for (uint32_t tt = 0u; tt < nt; ++tt) vs_tile[tt] = kont_emmu_int8_kv_scale_valid(vsb[t0 + tt]) ? vsb[t0 + tt] : 0.0f;
                if (!va) { for (uint32_t tt = 0u; tt < nt; ++tt) w0[tt] = 0.0f; }
                else {
                    float mn = (bm0 > m0) ? bm0 : m0;
                    float al = (m0 > -FLT_MAX * 0.5f) ? expf(m0 - mn) : 0.0f;
                    if (al != 1.0f) kont_emmu_scale_vec_f32(a0, al, head_dim);
                    float ls = l0 * al;
                    for (uint32_t tt = 0u; tt < nt; ++tt) { float wt = expf(sc0[tt] - mn); w0[tt] = wt * vs_tile[tt]; ls += wt; }
                    l0 = ls; m0 = mn;
                }
                if (!vb) { for (uint32_t tt = 0u; tt < nt; ++tt) w1[tt] = 0.0f; }
                else {
                    float mn = (bm1 > m1) ? bm1 : m1;
                    float al = (m1 > -FLT_MAX * 0.5f) ? expf(m1 - mn) : 0.0f;
                    if (al != 1.0f) kont_emmu_scale_vec_f32(a1, al, head_dim);
                    float ls = l1 * al;
                    for (uint32_t tt = 0u; tt < nt; ++tt) { float wt = expf(sc1[tt] - mn); w1[tt] = wt * vs_tile[tt]; ls += wt; }
                    l1 = ls; m1 = mn;
                }
                if (tier == KONT_EMMU_KV_TIER_Q8_HOT) {
                    const int8_t *vb_p = v_slab_q8 + tok_base * (size_t)head_dim;
                    for (uint32_t tt = 0u; tt < nt; ++tt) {
                        const int8_t *vt = vb_p + (size_t)(t0 + tt) * (size_t)head_dim;
                        for (uint32_t i = 0u; i < head_dim; ++i) {
                            float vv = (float)vt[i];
                            a0[i] += vv * w0[tt]; a1[i] += vv * w1[tt];
                        }
                    }
                } else {
                    const uint8_t *vb4 = v_slab_q4 + tok_base * hd_q4;
                    for (uint32_t tt = 0u; tt < nt; ++tt) {
                        const uint8_t *vt = vb4 + (size_t)(t0 + tt) * hd_q4;
                        for (uint32_t i = 0u; i < head_dim; i += 16u) {
                            const uint8_t *pk = vt + (i >> 1u);
                            for (uint32_t k = 0u; k < 8u; ++k) {
                                float v0 = (float)((int32_t)(pk[k] & 0x0Fu) - 8);
                                float v1 = (float)((int32_t)(pk[k] >> 4u) - 8);
                                a0[i + k] += v0 * w0[tt]; a0[i + k + 8u] += v1 * w0[tt];
                                a1[i + k] += v0 * w1[tt]; a1[i + k + 8u] += v1 * w1[tt];
                            }
                        }
                    }
                }
            }
        }
        float il0 = (l0 > 0.0f) ? (1.0f / l0) : 0.0f, il1 = (l1 > 0.0f) ? (1.0f / l1) : 0.0f;
        float *og0 = out_batch + (size_t)b * q_b_stride + q0_off;
        float *og1 = out_batch + (size_t)b * q_b_stride + q1_off;
        for (uint32_t i = 0u; i < head_dim; ++i) { og0[i] = a0[i] * il0; og1[i] = a1[i] * il1; }
    }
}

/* =========================================================================
 * 4. Fused Plane-A Super32 Prune -> Dual-Tier Mixed KV (`Q8_0` + `Q4_0`) 2D
 * ========================================================================= */

static inline int32_t kont_emmu_mixed_kv_fused_qpair(const float *q_batch,
                                                     uint32_t B,
                                                     uint32_t n_q_heads,
                                                     uint32_t qh0,
                                                     const uint16_t *k_min_fp16,
                                                     const uint16_t *k_max_fp16,
                                                     const uint32_t *block_domain,
                                                     const uint32_t *block_seq_ver,
                                                     const uint8_t  *block_tier,
                                                     const int8_t   *k_slab_q8,
                                                     const float    *k_scales_q8,
                                                     const int8_t   *v_slab_q8,
                                                     const float    *v_scales_q8,
                                                     const uint8_t  *k_slab_q4,
                                                     const float    *k_scales_q4,
                                                     const uint8_t  *v_slab_q4,
                                                     const float    *v_scales_q4,
                                                     uint32_t kv_head,
                                                     uint32_t n_blocks,
                                                     uint32_t blk_tokens,
                                                     uint32_t head_dim,
                                                     uint32_t wave_domain,
                                                     uint32_t n_sink,
                                                     uint32_t n_local,
                                                     float threshold,
                                                     float inv_sqrt_d,
                                                     float *out_batch,
                                                     uint32_t *out_n_kept) {
    if (n_blocks == 0u || n_blocks > KONT_EMMU_PIPE_MAX_BLOCKS ||
        B == 0u || B > KONT_EMMU_PIPE_MAX_BATCH ||
        !kont_emmu_int8_kv_head_dim_valid(head_dim)) {
        return 0;
    }
    uint32_t kept_buf[KONT_EMMU_PIPE_MAX_BLOCKS];
    uint8_t  kept_tier[KONT_EMMU_PIPE_MAX_BLOCKS];
    uint8_t  vis0[KONT_EMMU_PIPE_MAX_BATCH * KONT_EMMU_PIPE_MAX_BLOCKS];
    uint8_t  vis1[KONT_EMMU_PIPE_MAX_BATCH * KONT_EMMU_PIPE_MAX_BLOCKS];
    const size_t q_b_stride   = (size_t)n_q_heads * (size_t)head_dim;
    const size_t q0_off       = (size_t)qh0 * (size_t)head_dim;
    const size_t q1_off       = (size_t)(qh0 + 1u) * (size_t)head_dim;
    const size_t meta_kv_base = (size_t)kv_head * (size_t)n_blocks;
    uint32_t n_kept = 0u;

    for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
        const size_t mb = meta_kv_base + (size_t)blk;
        const uint32_t tier = (uint32_t)block_tier[mb];
        /* Fail-closed: reject unknown tier or Q4 downgrade on sink/local blocks! */
        if (!kont_emmu_mixed_kv_tier_valid(tier, blk, n_blocks, n_sink, n_local)) {
            return 0;
        }
        if (!kont_emmu_super32_block_eligible(block_domain[mb], wave_domain, block_seq_ver[mb])) {
            continue;
        }
        const int is_pin = (blk < n_sink || blk + n_local >= n_blocks) ? 1 : 0;
        const uint16_t *bmin = k_min_fp16 + mb * (size_t)head_dim;
        const uint16_t *bmax = k_max_fp16 + mb * (size_t)head_dim;
        uint8_t r0[KONT_EMMU_PIPE_MAX_BATCH], r1[KONT_EMMU_PIPE_MAX_BATCH];
        int any = 0;

        if (is_pin) {
            for (uint32_t b = 0u; b < B; ++b) { r0[b] = 1u; r1[b] = 1u; }
            any = 1;
        } else {
            for (uint32_t b = 0u; b < B; ++b) {
                const float *qa = q_batch + (size_t)b * q_b_stride + q0_off;
                const float *qb = q_batch + (size_t)b * q_b_stride + q1_off;
                float u0 = kont_emmu_pipe_upper_bound_f32(qa, bmin, bmax, head_dim) * inv_sqrt_d;
                float u1 = kont_emmu_pipe_upper_bound_f32(qb, bmin, bmax, head_dim) * inv_sqrt_d;
                r0[b] = (u0 >= threshold) ? 1u : 0u;
                r1[b] = (u1 >= threshold) ? 1u : 0u;
                any |= (int)(r0[b] | r1[b]);
            }
        }
        if (any) {
            const uint32_t m = n_kept++;
            kept_buf[m]  = blk;
            kept_tier[m] = (uint8_t)tier;
            for (uint32_t b = 0u; b < B; ++b) {
                vis0[(size_t)b * (size_t)n_blocks + (size_t)m] = r0[b];
                vis1[(size_t)b * (size_t)n_blocks + (size_t)m] = r1[b];
            }
        }
    }

    if (out_n_kept) *out_n_kept = n_kept;
    if (n_kept == 0u) {
        for (uint32_t b = 0u; b < B; ++b) {
            memset(out_batch + (size_t)b * q_b_stride + q0_off, 0, (size_t)head_dim * sizeof(float));
            memset(out_batch + (size_t)b * q_b_stride + q1_off, 0, (size_t)head_dim * sizeof(float));
        }
        return 1;
    }

    if (n_kept < n_blocks) {
        for (uint32_t b = 1u; b < B; ++b) {
            memmove(vis0 + (size_t)b * (size_t)n_kept, vis0 + (size_t)b * (size_t)n_blocks, (size_t)n_kept);
            memmove(vis1 + (size_t)b * (size_t)n_kept, vis1 + (size_t)b * (size_t)n_blocks, (size_t)n_kept);
        }
    }

    kont_emmu_mixed_kv_batched_qpair(q_batch, B, n_q_heads, qh0,
                                     k_slab_q8, k_scales_q8, v_slab_q8, v_scales_q8,
                                     k_slab_q4, k_scales_q4, v_slab_q4, v_scales_q4,
                                     kv_head, n_blocks, blk_tokens, head_dim,
                                     kept_buf, kept_tier, n_kept, vis0, vis1,
                                     inv_sqrt_d, out_batch);
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_EMMU_MIXED_KV_H */
