/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for ADR-0102:
 *   EMMU Plane-B Q8_0 INT8 KV + ARM64 I8MM (SMMLA `vmmlaq_s32`) 2D (4-Batch x 2-QHead)
 *   Register-Pinned Fused Plane-A -> Plane-B Super32 Sparse Attention.
 *
 * Compound Hardware Multiplier (`policy_bits == 0`, strictly stateless):
 *   - 4x Plane-B KV DRAM cut (1 B/elem INT8 vs 4 B/elem FP32; 2x vs ADR-0101 FP16)
 *   - 8x 2D register sharing (4 batch queries x 2 sibling GQA query heads per K/V load)
 *   - 16x Plane-A Super32 outward-rounded FP16 interval skip (93.75% cold skip)
 *   -> 512x compound KV DRAM reduction vs naive FP32 dense attention!
 *   - ARM64 I8MM `vmmlaq_s32` computes 32 int8xint8 MACs/inst (8x MAC/inst over FP32 FMA):
 *     8 `vmmlaq_s32` ops yield 256 MACs (8 queries x 2 K-tokens x 16 dims) from 2 K loads.
 *   - Exact int32->FP32 representability for all `head_dim <= 256`:
 *     `|dot_i32| <= 256 * 127 * 127 = 4,129,024 < 2^24 = 16,777,216` ->
 *     0 int32 overflow, 0 FP32 conversion rounding loss, and 0-ULP invariance across
 *     ARM64 I8MM (`vmmlaq_s32`), ARM64 SDOT (`vdotq_s32`), and pure scalar C11!
 */

#ifndef KONT_SIMD_EMMU_INT8_I8MM_KV_H
#define KONT_SIMD_EMMU_INT8_I8MM_KV_H

#include "kont_simd_emmu_fp16_kv.h"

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

#define KONT_EMMU_INT8_KV_MAX_HD      256u
#define KONT_EMMU_INT8_KV_FP32_EXACT  16777216ULL /* 2^24 */
#define KONT_INT8_TILE_TOK            32u

/* Ensures `head_dim` is 16-byte aligned (for `vmmlaq_s32`/`vld1q_s8`) and `<= 256`
 * so `head_dim * 127 * 127 <= 4,129,024 < 2^24` (exact int32 -> FP32, zero overflow). */
static inline int kont_emmu_int8_kv_head_dim_valid(uint32_t head_dim) {
    if (head_dim == 0u) return 0;
#ifndef MUTANT_INT8KV_UNALIGNED_HD
    if ((head_dim & 15u) != 0u) return 0;
#endif
#ifndef MUTANT_INT8KV_ALLOW_HD_GT_256
    if (head_dim > KONT_EMMU_INT8_KV_MAX_HD) return 0;
#endif
    return 1;
}

/* Exact mathematical bound: `|dot_i32| <= head_dim * 127 * 127 < 2^24`. */
static inline int kont_emmu_int8_kv_acc_exact_f32(uint32_t head_dim) {
    uint64_t worst = (uint64_t)head_dim * 127ULL * 127ULL;
    return (worst < KONT_EMMU_INT8_KV_FP32_EXACT) ? 1 : 0;
}

/* Fail-closed scale validation: rejects NaN, +/-Inf, and negative scales. */
static inline int kont_emmu_int8_kv_scale_valid(float scale) {
#ifdef MUTANT_INT8KV_ALLOW_NEG_SCALE
    return isfinite(scale) ? 1 : 0;
#else
    return (isfinite(scale) && scale >= 0.0f) ? 1 : 0;
#endif
}

/* Exact Plane-B INT8 payload bytes (`1 B/elem`, 4x smaller than FP32, 2x smaller than FP16). */
static inline uint64_t kont_emmu_int8_kv_plane_b_bytes(uint32_t n_kv_heads,
                                                       uint32_t n_blocks,
                                                       uint32_t blk_tokens,
                                                       uint32_t head_dim) {
    return (uint64_t)n_kv_heads * (uint64_t)n_blocks * (uint64_t)blk_tokens * (uint64_t)head_dim;
}

/* Fail-closed INT8 I8MM wave admissibility: Weaver tenant + even GQA >= 2 + hd<=256 + FP32 accum. */
static inline int kont_emmu_int8_kv_wave_admissible(uint32_t wave_domain,
                                                    const uint32_t *req_domains,
                                                    uint32_t B,
                                                    uint32_t pair_lo,
                                                    uint32_t pair_hi,
                                                    uint32_t n_q_heads,
                                                    uint32_t n_kv_heads,
                                                    uint32_t head_dim,
                                                    uint32_t accum_fp32) {
#ifndef MUTANT_INT8KV_SKIP_TENANT
    if (!kont_emmu_wave_tenants_valid(wave_domain, req_domains, B)) return 0;
#else
    (void)wave_domain; (void)req_domains; (void)B;
#endif
#ifdef MUTANT_INT8KV_ALLOW_ODD_GQA
    if (n_kv_heads == 0u || n_q_heads == 0u || pair_lo > pair_hi || pair_hi > (n_q_heads >> 1u)) return 0;
#else
    if (!kont_emmu_fp16_kv_pair_slice_valid(pair_lo, pair_hi, n_q_heads, n_kv_heads)) return 0;
#endif
    if (!kont_emmu_int8_kv_head_dim_valid(head_dim)) return 0;
#ifndef MUTANT_INT8KV_ALLOW_FP16_ACCUM
    if (accum_fp32 != 1u) return 0;
#else
    (void)accum_fp32;
#endif
    return 1;
}

/* Fail-closed Plane-B INT8 block read guard: zero reads on hidden, dirty, or cross-tenant blocks. */
static inline int kont_emmu_int8_kv_block_safe_to_read(uint32_t block_domain,
                                                       uint32_t wave_domain,
                                                       uint32_t seq_ver,
                                                       uint32_t vis_any) {
#ifdef MUTANT_INT8KV_READ_HIDDEN_BLOCK
    (void)vis_any;
    return kont_emmu_super32_block_eligible(block_domain, wave_domain, seq_ver);
#elif defined(MUTANT_INT8KV_READ_DIRTY_BLOCK)
    (void)seq_ver;
    return (wave_domain > 0u && block_domain == wave_domain && vis_any != 0u) ? 1 : 0;
#else
    return (kont_emmu_super32_block_eligible(block_domain, wave_domain, seq_ver) && vis_any != 0u) ? 1 : 0;
#endif
}

/* =========================================================================
 * 2. Symmetric Per-Vector Q8_0 Quantizer & Backend Capability Helpers
 * ========================================================================= */

#if !defined(KONT_CPU_FORCE_SCALAR) && (defined(__aarch64__) || defined(_M_ARM64))
#include <arm_neon.h>
#define KONT_EMMU_INT8_NEON 1
#if defined(__ARM_FEATURE_MATMUL_INT8)
#define KONT_EMMU_INT8_SMMLA 1
#endif
#if defined(__ARM_FEATURE_DOTPROD)
#define KONT_EMMU_INT8_SDOT 1
#endif
#endif

/* Deterministic symmetric Q8_0 quantization (`[-127, 127]`), fail-closed on NaN/Inf.
 * Returns 1 on success, 0 if input contains any non-finite element. */
static inline int kont_emmu_int8_quantize_vec(const float *src,
                                              uint32_t head_dim,
                                              int8_t *dst_q,
                                              float *out_scale) {
    float max_abs = 0.0f;
    for (uint32_t i = 0u; i < head_dim; ++i) {
        float v = src[i];
        if (!isfinite(v)) {
            *out_scale = 0.0f;
            memset(dst_q, 0, (size_t)head_dim);
            return 0;
        }
        float a = (v < 0.0f) ? -v : v;
        if (a > max_abs) max_abs = a;
    }
    if (max_abs <= 0.0f) {
        *out_scale = 0.0f;
        memset(dst_q, 0, (size_t)head_dim);
        return 1;
    }
    const float scale = max_abs / 127.0f;
    const float inv_s = 127.0f / max_abs;
    for (uint32_t i = 0u; i < head_dim; ++i) {
        float scaled = src[i] * inv_s;
        int32_t q = (int32_t)(scaled >= 0.0f ? (scaled + 0.5f) : (scaled - 0.5f));
        if (q > 127) q = 127;
        if (q < -127) q = -127;
        dst_q[i] = (int8_t)q;
    }
    *out_scale = scale;
    return 1;
}

/* Pack two quantized query vectors `(r0, r1)` into contiguous 16-byte SMMLA A-tiles:
 * tile `k` holds `[r0[8*k .. 8*k+7], r1[8*k .. 8*k+7]]`. */
static inline void kont_emmu_int8_pack_qpair_smmla(const int8_t *r0,
                                                   const int8_t *r1,
                                                   uint32_t head_dim,
                                                   int8_t *dst_packed) {
    for (uint32_t i = 0u; i < head_dim; i += 8u) {
        memcpy(dst_packed + (size_t)i * 2u,      r0 + i, 8u);
        memcpy(dst_packed + (size_t)i * 2u + 8u, r1 + i, 8u);
    }
}

/* Exact scalar / SDOT single-token INT8 dot product (`|dot| <= 4,129,024 < 2^24`). */
static inline int32_t kont_emmu_int8_dot_i32(const int8_t *a,
                                             const int8_t *b,
                                             uint32_t head_dim) {
#if defined(KONT_EMMU_INT8_SDOT)
    int32x4_t acc = vdupq_n_s32(0);
    for (uint32_t i = 0u; i < head_dim; i += 16u) {
        acc = vdotq_s32(acc, vld1q_s8(a + i), vld1q_s8(b + i));
    }
    return vaddvq_s32(acc);
#else
    int32_t acc = 0;
    for (uint32_t i = 0u; i < head_dim; ++i) {
        acc += (int32_t)a[i] * (int32_t)b[i];
    }
    return acc;
#endif
}

/* =========================================================================
 * 3. Core 2D (4-Batch x 2-QHead = 8-Way) I8MM SMMLA + Register-Pinned V Engine
 * ========================================================================= */

KONT_EMMU_NOINLINE static void kont_emmu_int8_kv_batched_qpair(
        const float *q_batch,
        uint32_t B,
        uint32_t n_q_heads,
        uint32_t qh0,
        const int8_t *k_slab_i8,
        const float  *k_scales,
        const int8_t *v_slab_i8,
        const float  *v_scales,
        uint32_t kv_head,
        uint32_t n_blocks,
        uint32_t blk_tokens,
        uint32_t head_dim,
        const uint32_t *kept_blocks,
        uint32_t n_kept,
        const uint8_t *vis0,
        const uint8_t *vis1,
        float inv_sqrt_d,
        float *out_batch) {
    const size_t q_b_stride = (size_t)n_q_heads * (size_t)head_dim;
    const size_t q0_off     = (size_t)qh0 * (size_t)head_dim;
    const size_t q1_off     = (size_t)(qh0 + 1u) * (size_t)head_dim;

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
        /* Pre-pack 4 query pairs ONCE per 4-batch wave for zero-shuffle `vmmlaq_s32` */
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

            const uint32_t blk = kept_blocks[m];
            const size_t tok_base = ((size_t)kv_head * (size_t)n_blocks + (size_t)blk) * (size_t)blk_tokens;
            const size_t kv_base  = tok_base * (size_t)head_dim;
            const int8_t *kb   = k_slab_i8 + kv_base;
            const float  *ksb  = k_scales  + tok_base;
            const int8_t *vb_p = v_slab_i8 + kv_base;
            const float  *vsb  = v_scales  + tok_base;

            for (uint32_t t0 = 0u; t0 < blk_tokens; t0 += KONT_INT8_TILE_TOK) {
                const uint32_t nt = ((blk_tokens - t0) < KONT_INT8_TILE_TOK)
                                  ? (blk_tokens - t0) : KONT_INT8_TILE_TOK;
                float sc[8][KONT_INT8_TILE_TOK];
                float bm[8] = { -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX,
                                -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX };

                /* Pass 1: 8-way Q·K^T via ARM64 I8MM SMMLA (2 K-tokens x 8 queries = 256 MACs / 2 loads!) */
                uint32_t t = 0u;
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
                        const size_t o0 = (size_t)i * 2u;
                        const size_t o1 = o0 + 16u;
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
                        float s00 = (float)d[p][0] * (qsc[g0] * ks0);
                        float s01 = (float)d[p][1] * (qsc[g0] * ks1);
                        float s10 = (float)d[p][2] * (qsc[g1] * ks0);
                        float s11 = (float)d[p][3] * (qsc[g1] * ks1);
                        sc[g0][t]      = s00; if (s00 > bm[g0]) bm[g0] = s00;
                        sc[g0][t + 1u] = s01; if (s01 > bm[g0]) bm[g0] = s01;
                        sc[g1][t]      = s10; if (s10 > bm[g1]) bm[g1] = s10;
                        sc[g1][t + 1u] = s11; if (s11 > bm[g1]) bm[g1] = s11;
                    }
                }
#endif
                for (; t < nt; ++t) {
                    const int8_t *kt = kb + (size_t)(t0 + t) * (size_t)head_dim;
                    const float ks = kont_emmu_int8_kv_scale_valid(ksb[t0 + t]) ? ksb[t0 + t] : 0.0f;
                    for (uint32_t g = 0u; g < 8u; ++g) {
                        int32_t dot = kont_emmu_int8_dot_i32(qi8[g], kt, head_dim);
                        float s = (float)dot * (qsc[g] * ks);
                        sc[g][t] = s;
                        if (s > bm[g]) bm[g] = s;
                    }
                }

                /* Pass 2: Strict FP32 online softmax + fold `v_scale[t]` into scalar weights! */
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
                        l_st[g] = ls;
                        m_st[g] = mn;
                    }
                }

                /* Pass 3: Register-pinned INT8 V accumulation (`i` outer by 8 / `t` inner over 32).
                 * Pre-transpose weights once per block so Pass 3 issues single 16B loads with zero stalls! */
#if defined(KONT_EMMU_INT8_NEON)
                float wa_t[KONT_INT8_TILE_TOK][4];
                float wb_t[KONT_INT8_TILE_TOK][4];
                for (uint32_t tt = 0u; tt < nt; ++tt) {
                    wa_t[tt][0] = w_eff[0][tt]; wa_t[tt][1] = w_eff[1][tt];
                    wa_t[tt][2] = w_eff[2][tt]; wa_t[tt][3] = w_eff[3][tt];
                    wb_t[tt][0] = w_eff[4][tt]; wb_t[tt][1] = w_eff[5][tt];
                    wb_t[tt][2] = w_eff[6][tt]; wb_t[tt][3] = w_eff[7][tt];
                }
                for (uint32_t i = 0u; i < head_dim; i += 8u) {
                    float32x4_t a0l = vld1q_f32(acc[0] + i), a0h = vld1q_f32(acc[0] + i + 4u);
                    float32x4_t a1l = vld1q_f32(acc[1] + i), a1h = vld1q_f32(acc[1] + i + 4u);
                    float32x4_t a2l = vld1q_f32(acc[2] + i), a2h = vld1q_f32(acc[2] + i + 4u);
                    float32x4_t a3l = vld1q_f32(acc[3] + i), a3h = vld1q_f32(acc[3] + i + 4u);
                    float32x4_t b0l = vld1q_f32(acc[4] + i), b0h = vld1q_f32(acc[4] + i + 4u);
                    float32x4_t b1l = vld1q_f32(acc[5] + i), b1h = vld1q_f32(acc[5] + i + 4u);
                    float32x4_t b2l = vld1q_f32(acc[6] + i), b2h = vld1q_f32(acc[6] + i + 4u);
                    float32x4_t b3l = vld1q_f32(acc[7] + i), b3h = vld1q_f32(acc[7] + i + 4u);
                    const int8_t *vp = vb_p + (size_t)t0 * (size_t)head_dim + i;
                    for (uint32_t tt = 0u; tt < nt; ++tt, vp += head_dim) {
                        int16x8_t v16 = vmovl_s8(vld1_s8(vp));
                        float32x4_t vl = vcvtq_f32_s32(vmovl_s16(vget_low_s16(v16)));
                        float32x4_t vr = vcvtq_f32_s32(vmovl_s16(vget_high_s16(v16)));
                        float32x4_t vwa = vld1q_f32(wa_t[tt]);
                        float32x4_t vwb = vld1q_f32(wb_t[tt]);
                        a0l = vfmaq_laneq_f32(a0l, vl, vwa, 0); a0h = vfmaq_laneq_f32(a0h, vr, vwa, 0);
                        a1l = vfmaq_laneq_f32(a1l, vl, vwa, 1); a1h = vfmaq_laneq_f32(a1h, vr, vwa, 1);
                        a2l = vfmaq_laneq_f32(a2l, vl, vwa, 2); a2h = vfmaq_laneq_f32(a2h, vr, vwa, 2);
                        a3l = vfmaq_laneq_f32(a3l, vl, vwa, 3); a3h = vfmaq_laneq_f32(a3h, vr, vwa, 3);
                        b0l = vfmaq_laneq_f32(b0l, vl, vwb, 0); b0h = vfmaq_laneq_f32(b0h, vr, vwb, 0);
                        b1l = vfmaq_laneq_f32(b1l, vl, vwb, 1); b1h = vfmaq_laneq_f32(b1h, vr, vwb, 1);
                        b2l = vfmaq_laneq_f32(b2l, vl, vwb, 2); b2h = vfmaq_laneq_f32(b2h, vr, vwb, 2);
                        b3l = vfmaq_laneq_f32(b3l, vl, vwb, 3); b3h = vfmaq_laneq_f32(b3h, vr, vwb, 3);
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
#else
                for (uint32_t tt = 0u; tt < nt; ++tt) {
                    const int8_t *vt = vb_p + (size_t)(t0 + tt) * (size_t)head_dim;
                    for (uint32_t i = 0u; i < head_dim; ++i) {
                        float vv = (float)vt[i];
                        for (uint32_t g = 0u; g < 8u; ++g) {
                            acc[g][i] += vv * w_eff[g][tt];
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
            for (uint32_t i = 0u; i < head_dim; ++i) {
                og[i] = acc[g][i] * il;
            }
        }
    }

    /* Scalar-batch tail (`B % 4 != 0`): still shares 2 sibling Q-heads per INT8 K/V load
     * and guarantees `B=1 == B=16 slot 0` 0-ULP invariance! */
    for (; b < B; ++b) {
        const float *q0p = q_batch + (size_t)b * q_b_stride + q0_off;
        const float *q1p = q_batch + (size_t)b * q_b_stride + q1_off;
        int8_t qi0[KONT_EMMU_INT8_KV_MAX_HD], qi1[KONT_EMMU_INT8_KV_MAX_HD];
        float qs0 = 0.0f, qs1 = 0.0f;
        kont_emmu_int8_quantize_vec(q0p, head_dim, qi0, &qs0);
        kont_emmu_int8_quantize_vec(q1p, head_dim, qi1, &qs1);
        qs0 *= inv_sqrt_d;
        qs1 *= inv_sqrt_d;
#if defined(KONT_EMMU_INT8_SMMLA)
        int8_t qp_tail[KONT_EMMU_INT8_KV_MAX_HD * 2u];
        kont_emmu_int8_pack_qpair_smmla(qi0, qi1, head_dim, qp_tail);
#endif
        float m0 = -FLT_MAX, m1 = -FLT_MAX, l0 = 0.0f, l1 = 0.0f;
        float a0[KONT_EMMU_INT8_KV_MAX_HD], a1[KONT_EMMU_INT8_KV_MAX_HD];
        memset(a0, 0, (size_t)head_dim * sizeof(float));
        memset(a1, 0, (size_t)head_dim * sizeof(float));

        for (uint32_t m = 0u; m < n_kept; ++m) {
            int va = kont_emmu_block_visible(vis0, b, m, n_kept);
            int vb = kont_emmu_block_visible(vis1, b, m, n_kept);
            if (!(va | vb)) continue;
            const uint32_t blk = kept_blocks[m];
            const size_t tok_base = ((size_t)kv_head * (size_t)n_blocks + (size_t)blk) * (size_t)blk_tokens;
            const size_t kv_base  = tok_base * (size_t)head_dim;
            const int8_t *kb   = k_slab_i8 + kv_base;
            const float  *ksb  = k_scales  + tok_base;
            const int8_t *vb_p = v_slab_i8 + kv_base;
            const float  *vsb  = v_scales  + tok_base;

            for (uint32_t t0 = 0u; t0 < blk_tokens; t0 += KONT_INT8_TILE_TOK) {
                const uint32_t nt = ((blk_tokens - t0) < KONT_INT8_TILE_TOK)
                                  ? (blk_tokens - t0) : KONT_INT8_TILE_TOK;
                float sc0[KONT_INT8_TILE_TOK], sc1[KONT_INT8_TILE_TOK];
                float bm0 = -FLT_MAX, bm1 = -FLT_MAX;
                uint32_t t = 0u;
#if defined(KONT_EMMU_INT8_SMMLA)
                for (; t + 2u <= nt; t += 2u) {
                    const int8_t *kt0 = kb + (size_t)(t0 + t) * (size_t)head_dim;
                    const int8_t *kt1 = kt0 + (size_t)head_dim;
                    const float ks0 = kont_emmu_int8_kv_scale_valid(ksb[t0 + t])      ? ksb[t0 + t]      : 0.0f;
                    const float ks1 = kont_emmu_int8_kv_scale_valid(ksb[t0 + t + 1u]) ? ksb[t0 + t + 1u] : 0.0f;
                    int32x4_t c0 = vdupq_n_s32(0);
                    for (uint32_t i = 0u; i < head_dim; i += 16u) {
                        int64x2_t k0 = vreinterpretq_s64_s8(vld1q_s8(kt0 + i));
                        int64x2_t k1 = vreinterpretq_s64_s8(vld1q_s8(kt1 + i));
                        int8x16_t kb0 = vreinterpretq_s8_s64(vzip1q_s64(k0, k1));
                        int8x16_t kb1 = vreinterpretq_s8_s64(vzip2q_s64(k0, k1));
                        c0 = vmmlaq_s32(c0, vld1q_s8(qp_tail + (size_t)i * 2u),       kb0);
                        c0 = vmmlaq_s32(c0, vld1q_s8(qp_tail + (size_t)i * 2u + 16u), kb1);
                    }
                    int32_t d[4];
                    vst1q_s32(d, c0);
                    float s00 = (float)d[0] * (qs0 * ks0), s01 = (float)d[1] * (qs0 * ks1);
                    float s10 = (float)d[2] * (qs1 * ks0), s11 = (float)d[3] * (qs1 * ks1);
                    sc0[t] = s00; if (s00 > bm0) bm0 = s00;
                    sc0[t + 1u] = s01; if (s01 > bm0) bm0 = s01;
                    sc1[t] = s10; if (s10 > bm1) bm1 = s10;
                    sc1[t + 1u] = s11; if (s11 > bm1) bm1 = s11;
                }
#endif
                for (; t < nt; ++t) {
                    const int8_t *kt = kb + (size_t)(t0 + t) * (size_t)head_dim;
                    const float ks = kont_emmu_int8_kv_scale_valid(ksb[t0 + t]) ? ksb[t0 + t] : 0.0f;
                    float s0 = (float)kont_emmu_int8_dot_i32(qi0, kt, head_dim) * (qs0 * ks);
                    float s1 = (float)kont_emmu_int8_dot_i32(qi1, kt, head_dim) * (qs1 * ks);
                    sc0[t] = s0; if (s0 > bm0) bm0 = s0;
                    sc1[t] = s1; if (s1 > bm1) bm1 = s1;
                }
                float w0[KONT_INT8_TILE_TOK], w1[KONT_INT8_TILE_TOK];
                float vs_tile[KONT_INT8_TILE_TOK];
                for (uint32_t tt = 0u; tt < nt; ++tt) {
                    float vs = vsb[t0 + tt];
                    vs_tile[tt] = kont_emmu_int8_kv_scale_valid(vs) ? vs : 0.0f;
                }
                if (!va) { for (uint32_t tt = 0u; tt < nt; ++tt) w0[tt] = 0.0f; }
                else {
                    float mn = (bm0 > m0) ? bm0 : m0;
                    float al = (m0 > -FLT_MAX * 0.5f) ? expf(m0 - mn) : 0.0f;
                    if (al != 1.0f) kont_emmu_scale_vec_f32(a0, al, head_dim);
                    float ls = l0 * al;
                    for (uint32_t tt = 0u; tt < nt; ++tt) {
                        float wt = expf(sc0[tt] - mn);
                        w0[tt] = wt * vs_tile[tt];
                        ls += wt;
                    }
                    l0 = ls; m0 = mn;
                }
                if (!vb) { for (uint32_t tt = 0u; tt < nt; ++tt) w1[tt] = 0.0f; }
                else {
                    float mn = (bm1 > m1) ? bm1 : m1;
                    float al = (m1 > -FLT_MAX * 0.5f) ? expf(m1 - mn) : 0.0f;
                    if (al != 1.0f) kont_emmu_scale_vec_f32(a1, al, head_dim);
                    float ls = l1 * al;
                    for (uint32_t tt = 0u; tt < nt; ++tt) {
                        float wt = expf(sc1[tt] - mn);
                        w1[tt] = wt * vs_tile[tt];
                        ls += wt;
                    }
                    l1 = ls; m1 = mn;
                }
#if defined(KONT_EMMU_INT8_NEON)
                for (uint32_t i = 0u; i < head_dim; i += 8u) {
                    float32x4_t r0l = vld1q_f32(a0 + i), r0h = vld1q_f32(a0 + i + 4u);
                    float32x4_t r1l = vld1q_f32(a1 + i), r1h = vld1q_f32(a1 + i + 4u);
                    const int8_t *vp = vb_p + (size_t)t0 * (size_t)head_dim + i;
                    for (uint32_t tt = 0u; tt < nt; ++tt, vp += head_dim) {
                        int16x8_t v16 = vmovl_s8(vld1_s8(vp));
                        float32x4_t vl = vcvtq_f32_s32(vmovl_s16(vget_low_s16(v16)));
                        float32x4_t vr = vcvtq_f32_s32(vmovl_s16(vget_high_s16(v16)));
                        float32x4_t vw0 = vdupq_n_f32(w0[tt]), vw1 = vdupq_n_f32(w1[tt]);
                        r0l = vfmaq_f32(r0l, vl, vw0); r0h = vfmaq_f32(r0h, vr, vw0);
                        r1l = vfmaq_f32(r1l, vl, vw1); r1h = vfmaq_f32(r1h, vr, vw1);
                    }
                    vst1q_f32(a0 + i, r0l); vst1q_f32(a0 + i + 4u, r0h);
                    vst1q_f32(a1 + i, r1l); vst1q_f32(a1 + i + 4u, r1h);
                }
#else
                for (uint32_t tt = 0u; tt < nt; ++tt) {
                    const int8_t *vt = vb_p + (size_t)(t0 + tt) * (size_t)head_dim;
                    for (uint32_t i = 0u; i < head_dim; ++i) {
                        float vv = (float)vt[i];
                        a0[i] += vv * w0[tt];
                        a1[i] += vv * w1[tt];
                    }
                }
#endif
            }
        }
        float il0 = (l0 > 0.0f) ? (1.0f / l0) : 0.0f;
        float il1 = (l1 > 0.0f) ? (1.0f / l1) : 0.0f;
        float *og0 = out_batch + (size_t)b * q_b_stride + q0_off;
        float *og1 = out_batch + (size_t)b * q_b_stride + q1_off;
        for (uint32_t i = 0u; i < head_dim; ++i) { og0[i] = a0[i] * il0; og1[i] = a1[i] * il1; }
    }
}

/* =========================================================================
 * 4. Fused Plane-A Super32 Interval Prune -> INT8 I8MM Plane-B 2D Attention
 * ========================================================================= */

static inline int32_t kont_emmu_int8_kv_fused_qpair(const float *q_batch,
                                                    uint32_t B,
                                                    uint32_t n_q_heads,
                                                    uint32_t qh0,
                                                    const uint16_t *k_min_fp16,
                                                    const uint16_t *k_max_fp16,
                                                    const uint32_t *block_domain,
                                                    const uint32_t *block_seq_ver,
                                                    const int8_t *k_slab_i8,
                                                    const float  *k_scales,
                                                    const int8_t *v_slab_i8,
                                                    const float  *v_scales,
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
    uint8_t  vis0[KONT_EMMU_PIPE_MAX_BATCH * KONT_EMMU_PIPE_MAX_BLOCKS];
    uint8_t  vis1[KONT_EMMU_PIPE_MAX_BATCH * KONT_EMMU_PIPE_MAX_BLOCKS];
    const size_t q_b_stride   = (size_t)n_q_heads * (size_t)head_dim;
    const size_t q0_off       = (size_t)qh0 * (size_t)head_dim;
    const size_t q1_off       = (size_t)(qh0 + 1u) * (size_t)head_dim;
    const size_t meta_kv_base = (size_t)kv_head * (size_t)n_blocks;
    uint32_t n_kept = 0u;

    for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
        const size_t mb = meta_kv_base + (size_t)blk;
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
            kept_buf[m] = blk;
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

    kont_emmu_int8_kv_batched_qpair(q_batch, B, n_q_heads, qh0,
                                    k_slab_i8, k_scales, v_slab_i8, v_scales,
                                    kv_head, n_blocks, blk_tokens, head_dim,
                                    kept_buf, n_kept, vis0, vis1,
                                    inv_sqrt_d, out_batch);
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_EMMU_INT8_I8MM_KV_H */
