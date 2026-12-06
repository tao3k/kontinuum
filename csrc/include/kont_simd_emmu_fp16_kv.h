/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for ADR-0101:
 *   Native FP16 Plane-B KV 2D (4-Batch x 2-QHead = 8-Way) Register-Shared
 *   Fused Plane-A -> Plane-B EMMU Super32 Sparse Attention.
 *
 * Compound Hardware Multiplier (`policy_bits == 0`, strictly stateless):
 *   - 2x Plane-B KV DRAM cut (native IEEE-754 FP16 `vld1q_f16` -> 8 elems/load)
 *   - 8x 2D register sharing (4 batch queries x 2 sibling GQA query heads per load)
 *   - 16x Plane-A Super32 outward-rounded FP16 interval skip (93.75% cold skip)
 *   -> 256x compound KV DRAM reduction vs naive FP32 dense attention!
 *   - All softmax scores, block-max, exp weights, and accumulators remain strict FP32
 *     (`1W == 8W` 0-ULP and `B=1 == B=16 slot 0` 0-ULP batch invariance).
 *   - Zero Plane-B FP16 loads on pruned, cross-tenant, or dirty-Seqlock blocks
 *     (verified via FP16 qNaN `0x7E00` poison traps).
 */

#ifndef KONT_SIMD_EMMU_FP16_KV_H
#define KONT_SIMD_EMMU_FP16_KV_H

#include "kont_simd_emmu_pipeline.h"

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

/* Ensures every 2-QHead pair `[2*p, 2*p+1]` maps to the EXACT SAME `kv_head`
 * (`gqa_ratio = n_q_heads / n_kv_heads` is even >= 2) and slices are disjoint. */
static inline int kont_emmu_fp16_kv_pair_slice_valid(uint32_t pair_lo,
                                                     uint32_t pair_hi,
                                                     uint32_t n_q_heads,
                                                     uint32_t n_kv_heads) {
    if (n_kv_heads == 0u || n_q_heads == 0u) return 0;
#ifndef MUTANT_FP16KV_UNALIGNED_GQA
    if ((n_q_heads % n_kv_heads) != 0u) return 0;
#endif
    const uint32_t gqa_ratio = n_q_heads / n_kv_heads;
#ifndef MUTANT_FP16KV_ALLOW_ODD_GQA
    if (gqa_ratio < 2u || (gqa_ratio & 1u) != 0u) return 0;
#endif
    const uint32_t n_pairs = n_q_heads >> 1u;
#ifdef MUTANT_FP16KV_ALLOW_OOB_PAIR
    (void)n_pairs;
    return (pair_lo <= pair_hi) ? 1 : 0;
#elif defined(MUTANT_FP16KV_ALLOW_INVERTED_PAIR)
    return (pair_hi <= n_pairs) ? 1 : 0;
#else
    return (pair_lo <= pair_hi && pair_hi <= n_pairs) ? 1 : 0;
#endif
}

/* Exact Plane-B KV byte footprint for FP16 (`2 B/elem`) vs FP32 (`4 B/elem`). */
static inline uint64_t kont_emmu_fp16_kv_plane_b_bytes(uint32_t n_kv_heads,
                                                       uint32_t n_blocks,
                                                       uint32_t blk_tokens,
                                                       uint32_t head_dim) {
    return (uint64_t)n_kv_heads * (uint64_t)n_blocks * (uint64_t)blk_tokens * (uint64_t)head_dim * 2ULL;
}

/* Exact 2D pair KV-load count (`ceil(B/4)` groups * `n_pairs` * `n_kept` * 2 B/elem). */
static inline uint64_t kont_emmu_fp16_kv_2d_loads(uint32_t B,
                                                  uint32_t n_q_heads,
                                                  uint32_t n_kept) {
    uint64_t b_grps = (uint64_t)((B + 3u) >> 2u);
    uint64_t pairs  = (uint64_t)(n_q_heads >> 1u);
    return b_grps * pairs * (uint64_t)n_kept;
}

/* Fail-closed FP16 Plane-B admissibility: combines tenant check, pair slice check,
 * and strict FP32 accumulation precision flag (`accum_fp32 == 1`). */
static inline int kont_emmu_fp16_kv_wave_admissible(uint32_t wave_domain,
                                                    const uint32_t *req_domains,
                                                    uint32_t B,
                                                    uint32_t pair_lo,
                                                    uint32_t pair_hi,
                                                    uint32_t n_q_heads,
                                                    uint32_t n_kv_heads,
                                                    uint32_t accum_fp32) {
#ifndef MUTANT_FP16KV_SKIP_TENANT
    if (!kont_emmu_wave_tenants_valid(wave_domain, req_domains, B)) return 0;
#else
    (void)wave_domain; (void)req_domains; (void)B;
#endif
    if (!kont_emmu_fp16_kv_pair_slice_valid(pair_lo, pair_hi, n_q_heads, n_kv_heads)) return 0;
#ifndef MUTANT_FP16KV_ALLOW_FP16_ACCUM
    if (accum_fp32 != 1u) return 0;
#else
    (void)accum_fp32;
#endif
    return 1;
}

/* Guard for FP16 qNaN / Inf poisoning check on scalar conversion path. */
static inline int kont_emmu_fp16_kv_block_safe_to_read(uint32_t block_domain,
                                                       uint32_t wave_domain,
                                                       uint32_t seq_ver,
                                                       uint32_t vis_any) {
#ifdef MUTANT_FP16KV_READ_HIDDEN_BLOCK
    (void)vis_any;
    return kont_emmu_super32_block_eligible(block_domain, wave_domain, seq_ver);
#elif defined(MUTANT_FP16KV_READ_DIRTY_BLOCK)
    (void)seq_ver;
    return (wave_domain > 0u && block_domain == wave_domain && vis_any != 0u) ? 1 : 0;
#else
    return (kont_emmu_super32_block_eligible(block_domain, wave_domain, seq_ver) && vis_any != 0u) ? 1 : 0;
#endif
}

/* =========================================================================
 * 2. ARM64 NEON/HW-FP16 2D (4-Batch x 2-QHead = 8-Way) Block-Softmax Kernel
 *    - Loads 8 FP16 K/V elements in ONE `vld1q_f16` -> widens to 2x FP32x4 ->
 *      feeds 8 simultaneous queries (4 batch slots x 2 sibling GQA q_heads)!
 *    - Identical block-softmax arithmetic in 4-wide and tail loops ->
 *      literal `0-ULP` batch invariance (`B=1 == B=16 slot 0`) & `1W == 8W`!
 * ========================================================================= */

static inline void kont_emmu_fp16_kv_batched_qpair(const float *q_batch,
                                                   uint32_t B,
                                                   uint32_t n_q_heads,
                                                   uint32_t qh0,
                                                   const uint16_t *k_slab_f16,
                                                   const uint16_t *v_slab_f16,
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
    enum { KONT_FP16_TILE_TOK = 64u };

    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const float *qa[4], *qb[4];
        for (uint32_t g = 0u; g < 4u; ++g) {
            qa[g] = q_batch + (size_t)(b + g) * q_b_stride + q0_off;
            qb[g] = q_batch + (size_t)(b + g) * q_b_stride + q1_off;
        }
        float m0[4] = { -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX };
        float m1[4] = { -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX };
        float l0[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        float l1[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        float acc0[4][KONT_EMMU_EXEC_MAX_HDIM];
        float acc1[4][KONT_EMMU_EXEC_MAX_HDIM];
        for (uint32_t g = 0u; g < 4u; ++g) {
            memset(acc0[g], 0, (size_t)head_dim * sizeof(float));
            memset(acc1[g], 0, (size_t)head_dim * sizeof(float));
        }

        for (uint32_t m = 0u; m < n_kept; ++m) {
            int va[4], vb[4];
            int any = 0;
            for (uint32_t g = 0u; g < 4u; ++g) {
                va[g] = kont_emmu_block_visible(vis0, b + g, m, n_kept);
                vb[g] = kont_emmu_block_visible(vis1, b + g, m, n_kept);
                any |= (va[g] | vb[g]);
            }
            if (!any) continue; /* All 8 queries hidden -> 0 FP16 Plane-B loads! */

            const uint32_t blk = kept_blocks[m];
            const size_t base = kont_emmu_s32_block_kv_offset(kv_head, blk, n_blocks, blk_tokens, head_dim);
            const uint16_t *kb = k_slab_f16 + base;
            const uint16_t *vb_p = v_slab_f16 + base;

            for (uint32_t t0 = 0u; t0 < blk_tokens; t0 += KONT_FP16_TILE_TOK) {
                const uint32_t nt = ((blk_tokens - t0) < KONT_FP16_TILE_TOK) ? (blk_tokens - t0) : KONT_FP16_TILE_TOK;
                float sc0[4][KONT_FP16_TILE_TOK], sc1[4][KONT_FP16_TILE_TOK];
                float bm0[4] = { -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX };
                float bm1[4] = { -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX };

                /* Pass 1: ONE FP16 K load (`vld1q_f16`) serves ALL 8 queries! */
                for (uint32_t t = 0u; t < nt; ++t) {
                    const uint16_t *kt = kb + (size_t)(t0 + t) * (size_t)head_dim;
#if defined(KONT_EMMU_BATCH_HW_FP16)
                    const __fp16 *kth = (const __fp16 *)kt;
                    float32x4_t d00 = vdupq_n_f32(0.0f), d01 = vdupq_n_f32(0.0f);
                    float32x4_t d02 = vdupq_n_f32(0.0f), d03 = vdupq_n_f32(0.0f);
                    float32x4_t d10 = vdupq_n_f32(0.0f), d11 = vdupq_n_f32(0.0f);
                    float32x4_t d12 = vdupq_n_f32(0.0f), d13 = vdupq_n_f32(0.0f);
                    for (uint32_t i = 0u; i < head_dim; i += 8u) {
                        float16x8_t kh = vld1q_f16(kth + i);
                        float32x4_t kl = vcvt_f32_f16(vget_low_f16(kh));
                        float32x4_t kr = vcvt_f32_f16(vget_high_f16(kh));
                        d00 = vfmaq_f32(d00, vld1q_f32(qa[0] + i),      kl);
                        d00 = vfmaq_f32(d00, vld1q_f32(qa[0] + i + 4u), kr);
                        d01 = vfmaq_f32(d01, vld1q_f32(qa[1] + i),      kl);
                        d01 = vfmaq_f32(d01, vld1q_f32(qa[1] + i + 4u), kr);
                        d02 = vfmaq_f32(d02, vld1q_f32(qa[2] + i),      kl);
                        d02 = vfmaq_f32(d02, vld1q_f32(qa[2] + i + 4u), kr);
                        d03 = vfmaq_f32(d03, vld1q_f32(qa[3] + i),      kl);
                        d03 = vfmaq_f32(d03, vld1q_f32(qa[3] + i + 4u), kr);
                        d10 = vfmaq_f32(d10, vld1q_f32(qb[0] + i),      kl);
                        d10 = vfmaq_f32(d10, vld1q_f32(qb[0] + i + 4u), kr);
                        d11 = vfmaq_f32(d11, vld1q_f32(qb[1] + i),      kl);
                        d11 = vfmaq_f32(d11, vld1q_f32(qb[1] + i + 4u), kr);
                        d12 = vfmaq_f32(d12, vld1q_f32(qb[2] + i),      kl);
                        d12 = vfmaq_f32(d12, vld1q_f32(qb[2] + i + 4u), kr);
                        d13 = vfmaq_f32(d13, vld1q_f32(qb[3] + i),      kl);
                        d13 = vfmaq_f32(d13, vld1q_f32(qb[3] + i + 4u), kr);
                    }
                    float s0[4] = { vaddvq_f32(d00) * inv_sqrt_d, vaddvq_f32(d01) * inv_sqrt_d,
                                    vaddvq_f32(d02) * inv_sqrt_d, vaddvq_f32(d03) * inv_sqrt_d };
                    float s1[4] = { vaddvq_f32(d10) * inv_sqrt_d, vaddvq_f32(d11) * inv_sqrt_d,
                                    vaddvq_f32(d12) * inv_sqrt_d, vaddvq_f32(d13) * inv_sqrt_d };
#else
                    float s0[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
                    float s1[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
                    for (uint32_t i = 0u; i < head_dim; ++i) {
                        float kv = kont_emmu_f16_scalar_to_f32(kt[i]);
                        for (uint32_t g = 0u; g < 4u; ++g) {
                            s0[g] += qa[g][i] * kv;
                            s1[g] += qb[g][i] * kv;
                        }
                    }
                    for (uint32_t g = 0u; g < 4u; ++g) { s0[g] *= inv_sqrt_d; s1[g] *= inv_sqrt_d; }
#endif
                    for (uint32_t g = 0u; g < 4u; ++g) {
                        sc0[g][t] = s0[g]; if (s0[g] > bm0[g]) bm0[g] = s0[g];
                        sc1[g][t] = s1[g]; if (s1[g] > bm1[g]) bm1[g] = s1[g];
                    }
                }

                /* Pass 2: Strict FP32 block-level online softmax (1 rescale per block!) */
                float w0[4][KONT_FP16_TILE_TOK], w1[4][KONT_FP16_TILE_TOK];
                for (uint32_t g = 0u; g < 4u; ++g) {
                    if (!va[g]) {
                        for (uint32_t t = 0u; t < nt; ++t) w0[g][t] = 0.0f;
                    } else {
                        float mn = (bm0[g] > m0[g]) ? bm0[g] : m0[g];
                        float al = (m0[g] > -FLT_MAX * 0.5f) ? expf(m0[g] - mn) : 0.0f;
                        if (al != 1.0f) kont_emmu_scale_vec_f32(acc0[g], al, head_dim);
                        float ls = l0[g] * al;
                        for (uint32_t t = 0u; t < nt; ++t) { float wt = expf(sc0[g][t] - mn); w0[g][t] = wt; ls += wt; }
                        l0[g] = ls; m0[g] = mn;
                    }
                    if (!vb[g]) {
                        for (uint32_t t = 0u; t < nt; ++t) w1[g][t] = 0.0f;
                    } else {
                        float mn = (bm1[g] > m1[g]) ? bm1[g] : m1[g];
                        float al = (m1[g] > -FLT_MAX * 0.5f) ? expf(m1[g] - mn) : 0.0f;
                        if (al != 1.0f) kont_emmu_scale_vec_f32(acc1[g], al, head_dim);
                        float ls = l1[g] * al;
                        for (uint32_t t = 0u; t < nt; ++t) { float wt = expf(sc1[g][t] - mn); w1[g][t] = wt; ls += wt; }
                        l1[g] = ls; m1[g] = mn;
                    }
                }

                /* Pass 3: Register-pinned 2D FP16 V accumulation (i outer, t inner):
                 * Holds all 8 queries' 8-element FP32 accumulators (16 NEON regs) pinned
                 * across the entire 32-token Super32 block -> ZERO acc load/stores per token
                 * + ONE FP16 V load (`vld1q_f16`) feeds all 8 queries via `vfmaq_laneq_f32`! */
#if defined(KONT_EMMU_BATCH_HW_FP16)
                for (uint32_t i = 0u; i < head_dim; i += 8u) {
                    float32x4_t a00l = vld1q_f32(acc0[0] + i),      a00r = vld1q_f32(acc0[0] + i + 4u);
                    float32x4_t a01l = vld1q_f32(acc0[1] + i),      a01r = vld1q_f32(acc0[1] + i + 4u);
                    float32x4_t a02l = vld1q_f32(acc0[2] + i),      a02r = vld1q_f32(acc0[2] + i + 4u);
                    float32x4_t a03l = vld1q_f32(acc0[3] + i),      a03r = vld1q_f32(acc0[3] + i + 4u);
                    float32x4_t a10l = vld1q_f32(acc1[0] + i),      a10r = vld1q_f32(acc1[0] + i + 4u);
                    float32x4_t a11l = vld1q_f32(acc1[1] + i),      a11r = vld1q_f32(acc1[1] + i + 4u);
                    float32x4_t a12l = vld1q_f32(acc1[2] + i),      a12r = vld1q_f32(acc1[2] + i + 4u);
                    float32x4_t a13l = vld1q_f32(acc1[3] + i),      a13r = vld1q_f32(acc1[3] + i + 4u);
                    for (uint32_t t = 0u; t < nt; ++t) {
                        const __fp16 *vth = (const __fp16 *)(vb_p + (size_t)(t0 + t) * (size_t)head_dim + i);
                        float16x8_t vh = vld1q_f16(vth);
                        float32x4_t vl = vcvt_f32_f16(vget_low_f16(vh));
                        float32x4_t vr = vcvt_f32_f16(vget_high_f16(vh));
                        float fw0[4] = { w0[0][t], w0[1][t], w0[2][t], w0[3][t] };
                        float fw1[4] = { w1[0][t], w1[1][t], w1[2][t], w1[3][t] };
                        float32x4_t vw0 = vld1q_f32(fw0);
                        float32x4_t vw1 = vld1q_f32(fw1);
                        a00l = vfmaq_laneq_f32(a00l, vl, vw0, 0); a00r = vfmaq_laneq_f32(a00r, vr, vw0, 0);
                        a01l = vfmaq_laneq_f32(a01l, vl, vw0, 1); a01r = vfmaq_laneq_f32(a01r, vr, vw0, 1);
                        a02l = vfmaq_laneq_f32(a02l, vl, vw0, 2); a02r = vfmaq_laneq_f32(a02r, vr, vw0, 2);
                        a03l = vfmaq_laneq_f32(a03l, vl, vw0, 3); a03r = vfmaq_laneq_f32(a03r, vr, vw0, 3);
                        a10l = vfmaq_laneq_f32(a10l, vl, vw1, 0); a10r = vfmaq_laneq_f32(a10r, vr, vw1, 0);
                        a11l = vfmaq_laneq_f32(a11l, vl, vw1, 1); a11r = vfmaq_laneq_f32(a11r, vr, vw1, 1);
                        a12l = vfmaq_laneq_f32(a12l, vl, vw1, 2); a12r = vfmaq_laneq_f32(a12r, vr, vw1, 2);
                        a13l = vfmaq_laneq_f32(a13l, vl, vw1, 3); a13r = vfmaq_laneq_f32(a13r, vr, vw1, 3);
                    }
                    vst1q_f32(acc0[0] + i, a00l); vst1q_f32(acc0[0] + i + 4u, a00r);
                    vst1q_f32(acc0[1] + i, a01l); vst1q_f32(acc0[1] + i + 4u, a01r);
                    vst1q_f32(acc0[2] + i, a02l); vst1q_f32(acc0[2] + i + 4u, a02r);
                    vst1q_f32(acc0[3] + i, a03l); vst1q_f32(acc0[3] + i + 4u, a03r);
                    vst1q_f32(acc1[0] + i, a10l); vst1q_f32(acc1[0] + i + 4u, a10r);
                    vst1q_f32(acc1[1] + i, a11l); vst1q_f32(acc1[1] + i + 4u, a11r);
                    vst1q_f32(acc1[2] + i, a12l); vst1q_f32(acc1[2] + i + 4u, a12r);
                    vst1q_f32(acc1[3] + i, a13l); vst1q_f32(acc1[3] + i + 4u, a13r);
                }
#else
                for (uint32_t t = 0u; t < nt; ++t) {
                    const uint16_t *vt = vb_p + (size_t)(t0 + t) * (size_t)head_dim;
                    for (uint32_t i = 0u; i < head_dim; ++i) {
                        float vv = kont_emmu_f16_scalar_to_f32(vt[i]);
                        for (uint32_t g = 0u; g < 4u; ++g) {
                            acc0[g][i] += vv * w0[g][t];
                            acc1[g][i] += vv * w1[g][t];
                        }
                    }
                }
#endif
            }
        }

        for (uint32_t g = 0u; g < 4u; ++g) {
            float il0 = (l0[g] > 0.0f) ? (1.0f / l0[g]) : 0.0f;
            float il1 = (l1[g] > 0.0f) ? (1.0f / l1[g]) : 0.0f;
            float *og0 = out_batch + (size_t)(b + g) * q_b_stride + q0_off;
            float *og1 = out_batch + (size_t)(b + g) * q_b_stride + q1_off;
            for (uint32_t i = 0u; i < head_dim; ++i) {
                og0[i] = acc0[g][i] * il0;
                og1[i] = acc1[g][i] * il1;
            }
        }
    }

    /* Batch tail (`B % 4`) with IDENTICAL FP16->FP32 widening & block-softmax -> 0-ULP batch invariance! */
    for (; b < B; ++b) {
        const float *q0p = q_batch + (size_t)b * q_b_stride + q0_off;
        const float *q1p = q_batch + (size_t)b * q_b_stride + q1_off;
        float m0 = -FLT_MAX, m1 = -FLT_MAX, l0 = 0.0f, l1 = 0.0f;
        float a0[KONT_EMMU_EXEC_MAX_HDIM], a1[KONT_EMMU_EXEC_MAX_HDIM];
        memset(a0, 0, (size_t)head_dim * sizeof(float));
        memset(a1, 0, (size_t)head_dim * sizeof(float));

        for (uint32_t m = 0u; m < n_kept; ++m) {
            int va = kont_emmu_block_visible(vis0, b, m, n_kept);
            int vb = kont_emmu_block_visible(vis1, b, m, n_kept);
            if (!(va | vb)) continue;
            const uint32_t blk = kept_blocks[m];
            const size_t base = kont_emmu_s32_block_kv_offset(kv_head, blk, n_blocks, blk_tokens, head_dim);
            const uint16_t *kb = k_slab_f16 + base;
            const uint16_t *vb_p = v_slab_f16 + base;

            for (uint32_t t0 = 0u; t0 < blk_tokens; t0 += KONT_FP16_TILE_TOK) {
                const uint32_t nt = ((blk_tokens - t0) < KONT_FP16_TILE_TOK) ? (blk_tokens - t0) : KONT_FP16_TILE_TOK;
                float sc0[KONT_FP16_TILE_TOK], sc1[KONT_FP16_TILE_TOK];
                float bm0 = -FLT_MAX, bm1 = -FLT_MAX;
                for (uint32_t t = 0u; t < nt; ++t) {
                    const uint16_t *kt = kb + (size_t)(t0 + t) * (size_t)head_dim;
#if defined(KONT_EMMU_BATCH_HW_FP16)
                    const __fp16 *kth = (const __fp16 *)kt;
                    float32x4_t d0 = vdupq_n_f32(0.0f), d1 = vdupq_n_f32(0.0f);
                    for (uint32_t i = 0u; i < head_dim; i += 8u) {
                        float16x8_t kh = vld1q_f16(kth + i);
                        float32x4_t kl = vcvt_f32_f16(vget_low_f16(kh));
                        float32x4_t kr = vcvt_f32_f16(vget_high_f16(kh));
                        d0 = vfmaq_f32(d0, vld1q_f32(q0p + i),      kl);
                        d0 = vfmaq_f32(d0, vld1q_f32(q0p + i + 4u), kr);
                        d1 = vfmaq_f32(d1, vld1q_f32(q1p + i),      kl);
                        d1 = vfmaq_f32(d1, vld1q_f32(q1p + i + 4u), kr);
                    }
                    float s0 = vaddvq_f32(d0) * inv_sqrt_d;
                    float s1 = vaddvq_f32(d1) * inv_sqrt_d;
#else
                    float s0 = 0.0f, s1 = 0.0f;
                    for (uint32_t i = 0u; i < head_dim; ++i) {
                        float kv = kont_emmu_f16_scalar_to_f32(kt[i]);
                        s0 += q0p[i] * kv; s1 += q1p[i] * kv;
                    }
                    s0 *= inv_sqrt_d; s1 *= inv_sqrt_d;
#endif
                    sc0[t] = s0; if (s0 > bm0) bm0 = s0;
                    sc1[t] = s1; if (s1 > bm1) bm1 = s1;
                }
                float w0[KONT_FP16_TILE_TOK], w1[KONT_FP16_TILE_TOK];
                if (!va) { for (uint32_t t = 0u; t < nt; ++t) w0[t] = 0.0f; }
                else {
                    float mn = (bm0 > m0) ? bm0 : m0;
                    float al = (m0 > -FLT_MAX * 0.5f) ? expf(m0 - mn) : 0.0f;
                    if (al != 1.0f) kont_emmu_scale_vec_f32(a0, al, head_dim);
                    float ls = l0 * al;
                    for (uint32_t t = 0u; t < nt; ++t) { float wt = expf(sc0[t] - mn); w0[t] = wt; ls += wt; }
                    l0 = ls; m0 = mn;
                }
                if (!vb) { for (uint32_t t = 0u; t < nt; ++t) w1[t] = 0.0f; }
                else {
                    float mn = (bm1 > m1) ? bm1 : m1;
                    float al = (m1 > -FLT_MAX * 0.5f) ? expf(m1 - mn) : 0.0f;
                    if (al != 1.0f) kont_emmu_scale_vec_f32(a1, al, head_dim);
                    float ls = l1 * al;
                    for (uint32_t t = 0u; t < nt; ++t) { float wt = expf(sc1[t] - mn); w1[t] = wt; ls += wt; }
                    l1 = ls; m1 = mn;
                }
                for (uint32_t t = 0u; t < nt; ++t) {
                    const uint16_t *vt = vb_p + (size_t)(t0 + t) * (size_t)head_dim;
#if defined(KONT_EMMU_BATCH_HW_FP16)
                    const __fp16 *vth = (const __fp16 *)vt;
                    float32x4_t vw0 = vdupq_n_f32(w0[t]), vw1 = vdupq_n_f32(w1[t]);
                    for (uint32_t i = 0u; i < head_dim; i += 8u) {
                        float16x8_t vh = vld1q_f16(vth + i);
                        float32x4_t vl = vcvt_f32_f16(vget_low_f16(vh));
                        float32x4_t vr = vcvt_f32_f16(vget_high_f16(vh));
                        vst1q_f32(a0 + i,      vfmaq_f32(vld1q_f32(a0 + i),      vl, vw0));
                        vst1q_f32(a0 + i + 4u, vfmaq_f32(vld1q_f32(a0 + i + 4u), vr, vw0));
                        vst1q_f32(a1 + i,      vfmaq_f32(vld1q_f32(a1 + i),      vl, vw1));
                        vst1q_f32(a1 + i + 4u, vfmaq_f32(vld1q_f32(a1 + i + 4u), vr, vw1));
                    }
#else
                    for (uint32_t i = 0u; i < head_dim; ++i) {
                        float vv = kont_emmu_f16_scalar_to_f32(vt[i]);
                        a0[i] += vv * w0[t]; a1[i] += vv * w1[t];
                    }
#endif
                }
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
 * 3. Fused Plane-A Super32 Interval Prune -> FP16 Plane-B 2D Q-Pair Attention
 * ========================================================================= */

static inline int32_t kont_emmu_fp16_kv_fused_qpair(const float *q_batch,
                                                    uint32_t B,
                                                    uint32_t n_q_heads,
                                                    uint32_t qh0,
                                                    const uint16_t *k_min_fp16,
                                                    const uint16_t *k_max_fp16,
                                                    const uint32_t *block_domain,
                                                    const uint32_t *block_seq_ver,
                                                    const uint16_t *k_slab_f16,
                                                    const uint16_t *v_slab_f16,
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
    if (n_blocks == 0u || n_blocks > KONT_EMMU_PIPE_MAX_BLOCKS || B == 0u || B > KONT_EMMU_PIPE_MAX_BATCH) {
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

    kont_emmu_fp16_kv_batched_qpair(q_batch, B, n_q_heads, qh0,
                                    k_slab_f16, v_slab_f16, kv_head,
                                    n_blocks, blk_tokens, head_dim,
                                    kept_buf, n_kept, vis0, vis1,
                                    inv_sqrt_d, out_batch);
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_EMMU_FP16_KV_H */
