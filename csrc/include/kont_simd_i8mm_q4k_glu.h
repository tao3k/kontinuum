/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stateless ARM64 I8MM (`SMMLA`) / `SDOT` `Q4_K_M` Super-Block GEMM &
 * Fused Single-Pass `Gate + Up + SwiGLU / GeGLU` Microkernels (`ADR-0091`).
 *
 * Architectural Boundary (Gerbil-Scheme and C Frameworks):
 *   - Pure C Mechanism Framework (`policy_bits == 0`): zero dispatch heuristics,
 *     zero `getenv()`, zero thread-pool creation. The caller (Gerbil-Scheme
 *     Dynamic Concurrency Framework) supplies `mode`, `act_kind`, `[row_lo, row_hi)`,
 *     and heterogeneous CPU-GPU split boundaries.
 *   - Exact Algebraic Identity for 144B `Q4_K_M` Super-Blocks (8 x 32 weights):
 *       sum_{k=0..31} (d*sc*q_k - dmin*mn) * (d_a*a_k)
 *         = (d*d_a)*sc * sum(q_k*a_k) - (dmin*d_a)*mn * sum(a_k)
 *     where `q_k in [0..15]`, `|sum(q_k*a_k)| <= 60,960 < 2^24`, and
 *     `|mn * sum(a_k)| <= 63 * 4,064 = 256,032 < 2^24` -> exact in int32 & f32!
 *   - Zero-Intermediate Fused GLU: computes `Gate` and `Up` over shared L1D
 *     packed activations and applies `kont_neon_swiglu_f32x4` (`Qwen4-35B-A3B`)
 *     or `kont_neon_geglu_f32x4` (`Gemma-4-26B/31B`) directly in NEON registers.
 */

#ifndef KONT_SIMD_I8MM_Q4K_GLU_H
#define KONT_SIMD_I8MM_Q4K_GLU_H

#include "kont_simd_i8mm.h"

#if !defined(__CPROVER__)
#include "kont_activation_neon.h"
#endif

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_Q4K_SUPERBLOCK_ELEMS   256u
#define KONT_Q4K_SUPERBLOCK_BYTES   144u
#define KONT_Q4K_SUBBLOCKS          8u
#define KONT_Q4K_DOT_SUBBLOCK_MAX   60960   /* 32 * 15 * 127 */
#define KONT_Q4K_SUMQ_SUBBLOCK_MAX  4064    /* 32 * 127 */
#define KONT_Q4K_MN_SUMQ_MAX        256032  /* 63 * 4064 */

#define KONT_GLU_ACT_SWIGLU         1u      /* Qwen4-35B-A3B: SiLU(gate) * up */
#define KONT_GLU_ACT_GEGLU          2u      /* Gemma-4-26B/31B: GELU_tanh(gate) * up */

/* Pre-quantized 32-element Q8_0 activation block with precomputed `sum_q` (40B). */
typedef struct {
    float   d;
    int32_t sum_q;
    int8_t  qs[32];
} kont_q8k_act_block_t;

/* Pre-packed 2-batch SMMLA tile with precomputed `sum0, sum1` (80B per 32-elem sub-block). */
typedef struct {
    float   d0;
    float   d1;
    int32_t sum0;
    int32_t sum1;
    int8_t  b01[64];
} kont_q8k_act_pair_t;

/* =========================================================================
 * 1. Pure-C11 Formal Contract Guards (Verified Directly by CBMC 6.11.0)
 * ========================================================================= */

static inline void kont_q4k_decode_sc_mn(const uint8_t sb[12], uint8_t sc[8], uint8_t mn[8]) {
    for (uint32_t j = 0u; j < 4u; ++j) {
        sc[j] = (uint8_t)(sb[j] & 63u);
        mn[j] = (uint8_t)(sb[j + 4u] & 63u);
    }
    for (uint32_t j = 4u; j < 8u; ++j) {
        sc[j] = (uint8_t)((sb[j + 4u] & 0x0Fu) | ((sb[j - 4u] >> 6u) << 4u));
        mn[j] = (uint8_t)((sb[j + 4u] >> 4u)   | ((sb[j] >> 6u) << 4u));
    }
}

static inline size_t kont_q4k_superblock_offset(uint32_t row, uint32_t nsb, uint32_t sb_idx) {
    return ((size_t)row * (size_t)nsb + (size_t)sb_idx) * (size_t)KONT_Q4K_SUPERBLOCK_BYTES;
}

static inline int32_t kont_glu_act_kind_valid(uint32_t act_kind) {
    return (act_kind == KONT_GLU_ACT_SWIGLU || act_kind == KONT_GLU_ACT_GEGLU) ? 1 : 0;
}

/* Heterogeneous CPU-GPU aligned row partitioner (`0 <= split <= M`):
 *   - GPU executes `[0, split)`
 *   - True-SMP CPU executes `[split, M)`
 *   - `align` (e.g. 8 for SMMLA) keeps CPU/GPU boundaries tile-aligned whenever `split < M`. */
static inline uint32_t kont_het_compute_split_row(uint32_t M, uint32_t gpu_w,
                                                  uint32_t cpu_w, uint32_t align) {
    if (M == 0u || gpu_w == 0u) return 0u;
    if (cpu_w == 0u) return M;
    uint64_t denom = (uint64_t)gpu_w + (uint64_t)cpu_w;
    uint32_t raw   = (uint32_t)(((uint64_t)M * (uint64_t)gpu_w) / denom);
    if (align > 1u && raw < M) {
        raw = (raw / align) * align;
    }
    if (raw > M) raw = M;
    return raw;
}

static inline int32_t kont_q4k_subblock_dot_scalar_ref(const uint8_t u4[32], const int8_t a[32]) {
    int32_t s = 0;
    for (uint32_t i = 0u; i < 32u; ++i) {
        s += (int32_t)u4[i] * (int32_t)a[i];
    }
    return s;
}

static inline int32_t kont_q4k_subblock_dot_chunk4_ref(const uint8_t u4[32], const int8_t a[32]) {
    int32_t s = 0;
    for (uint32_t c = 0u; c < 4u; ++c) {
        const uint32_t base = c << 3u;
        int32_t sub = 0;
        for (uint32_t k = 0u; k < 8u; ++k) {
            sub += (int32_t)u4[base + k] * (int32_t)a[base + k];
        }
        s += sub;
    }
    return s;
}

/* =========================================================================
 * 2. Runtime Microkernels (Excluded Under CBMC Model Checking)
 * ========================================================================= */

#if !defined(__CPROVER__)

/* Exact lane-0 activation evaluation guaranteeing 0-ULP scalar == SDOT == SMMLA == unfused. */
static inline float kont_glu_eval_scalar_exact(float g, float u, uint32_t act_kind) {
#if defined(KONT_ACT_HAS_NEON)
    float32x4_t vg = vdupq_n_f32(g);
    float32x4_t vu = vdupq_n_f32(u);
    float32x4_t vr = (act_kind == KONT_GLU_ACT_SWIGLU)
                       ? kont_neon_swiglu_f32x4(vg, vu)
                       : kont_neon_geglu_f32x4(vg, vu);
    return vgetq_lane_f32(vr, 0);
#else
    if (act_kind == KONT_GLU_ACT_SWIGLU) {
        float ag = fabsf(g);
        float e  = (ag >= 87.3f) ? 0.0f : expf(-ag);
        float s  = (g < 0.0f) ? ((g * e) / (1.0f + e)) : (g / (1.0f + e));
        return s * u;
    } else {
        float z = 0.7978845608028654f * fmaf(0.044715f, g * g * g, g);
        return (0.5f * g * (1.0f + tanhf(z))) * u;
    }
#endif
}

static inline void kont_q8k_quantize_acts(const float *x, uint32_t B, uint32_t K,
                                          kont_q8k_act_block_t *out_blocks) {
    const uint32_t nb = K >> 5u;
    for (uint32_t b = 0u; b < B; ++b) {
        const float *xb = x + (size_t)b * (size_t)K;
        kont_q8k_act_block_t *ob = out_blocks + (size_t)b * (size_t)nb;
        for (uint32_t blk = 0u; blk < nb; ++blk) {
            const float *src = xb + (size_t)blk * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float av = fabsf(src[i]);
                if (av > amax) amax = av;
            }
            const float d  = amax * (1.0f / 127.0f);
            const float id = (amax > 0.0f) ? (127.0f / amax) : 0.0f;
            ob[blk].d = d;
            int32_t sq = 0;
            for (uint32_t i = 0u; i < 32u; ++i) {
                int8_t q = kont_i8mm_round_clip_i8(src[i] * id);
                ob[blk].qs[i] = q;
                sq += (int32_t)q;
            }
            ob[blk].sum_q = sq;
        }
    }
}

static inline void kont_q8k_pack_act_pairs(const kont_q8k_act_block_t *acts,
                                           uint32_t B, uint32_t nb,
                                           kont_q8k_act_pair_t *pairs) {
    const uint32_t np = B >> 1u;
    for (uint32_t p = 0u; p < np; ++p) {
        const kont_q8k_act_block_t *a0 = acts + (size_t)(2u * p) * (size_t)nb;
        const kont_q8k_act_block_t *a1 = acts + (size_t)(2u * p + 1u) * (size_t)nb;
        kont_q8k_act_pair_t *dst = pairs + (size_t)p * (size_t)nb;
        for (uint32_t blk = 0u; blk < nb; ++blk) {
            dst[blk].d0   = a0[blk].d;
            dst[blk].d1   = a1[blk].d;
            dst[blk].sum0 = a0[blk].sum_q;
            dst[blk].sum1 = a1[blk].sum_q;
            for (uint32_t c = 0u; c < 4u; ++c) {
                memcpy(dst[blk].b01 + (c << 4u) + 0u, a0[blk].qs + (c << 3u), 8u);
                memcpy(dst[blk].b01 + (c << 4u) + 8u, a1[blk].qs + (c << 3u), 8u);
            }
        }
    }
}

/* -------------------------------------------------------------------------
 * 2A. Scalar Reference Microkernels (`Q4_K_M` & Fused GLU — 0-ULP Oracle)
 * ------------------------------------------------------------------------- */

static inline float kont_q4k_row_batch_scalar(const kont_q8k_act_block_t *ab,
                                              const uint8_t *wr, uint32_t nsb) {
    float acc = 0.0f;
    for (uint32_t sb_i = 0u; sb_i < nsb; ++sb_i) {
        const uint8_t *blk = wr + (size_t)sb_i * KONT_Q4K_SUPERBLOCK_BYTES;
        uint16_t dh = 0u, dminh = 0u;
        memcpy(&dh, blk, 2u);
        memcpy(&dminh, blk + 2u, 2u);
        const float d    = kont_i8mm_f16_to_f32(dh);
        const float dmin = kont_i8mm_f16_to_f32(dminh);
        uint8_t sc[8], mn[8];
        kont_q4k_decode_sc_mn(blk + 4u, sc, mn);
        const uint8_t *qs = blk + 16u;
        for (uint32_t g = 0u; g < 4u; ++g) {
            const uint8_t *qg = qs + (size_t)g * 32u;
            const kont_q8k_act_block_t *alo = ab + (size_t)sb_i * 8u + 2u * g;
            const kont_q8k_act_block_t *ahi = ab + (size_t)sb_i * 8u + 2u * g + 1u;
            int32_t dot_lo = 0, dot_hi = 0;
            for (uint32_t l = 0u; l < 32u; ++l) {
                dot_lo += (int32_t)(qg[l] & 0x0Fu) * (int32_t)alo->qs[l];
                dot_hi += (int32_t)(qg[l] >> 4u)   * (int32_t)ahi->qs[l];
            }
            const float s_lo = (d * (float)sc[2u * g]) * alo->d;
            const float m_lo = -(dmin * (float)mn[2u * g]) * alo->d;
            acc = fmaf((float)dot_lo, s_lo, acc);
            acc = fmaf((float)alo->sum_q, m_lo, acc);

            const float s_hi = (d * (float)sc[2u * g + 1u]) * ahi->d;
            const float m_hi = -(dmin * (float)mn[2u * g + 1u]) * ahi->d;
            acc = fmaf((float)dot_hi, s_hi, acc);
            acc = fmaf((float)ahi->sum_q, m_hi, acc);
        }
    }
    return acc;
}

static inline void kont_i8mm_q4k_scalar_range(const kont_q8k_act_block_t *acts, uint32_t B,
                                              const uint8_t *w_q4k, uint32_t M, uint32_t K,
                                              uint32_t row_lo, uint32_t row_hi, float *out) {
    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q4K_SUPERBLOCK_BYTES;
    for (uint32_t r = row_lo; r < row_hi; ++r) {
        const uint8_t *wr = w_q4k + (size_t)r * row_stride;
        for (uint32_t b = 0u; b < B; ++b) {
            out[kont_i8mm_out_index(b, r, M)] =
                kont_q4k_row_batch_scalar(acts + (size_t)b * (size_t)nb, wr, nsb);
        }
    }
}

static inline void kont_i8mm_q4k_fused_glu_scalar_range(const kont_q8k_act_block_t *acts, uint32_t B,
                                                        const uint8_t *w_gate, const uint8_t *w_up,
                                                        uint32_t M, uint32_t K,
                                                        uint32_t row_lo, uint32_t row_hi,
                                                        uint32_t act_kind, float *out) {
    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q4K_SUPERBLOCK_BYTES;
    for (uint32_t r = row_lo; r < row_hi; ++r) {
        const uint8_t *wg = w_gate + (size_t)r * row_stride;
        const uint8_t *wu = w_up   + (size_t)r * row_stride;
        for (uint32_t b = 0u; b < B; ++b) {
            const kont_q8k_act_block_t *ab = acts + (size_t)b * (size_t)nb;
            float gv = kont_q4k_row_batch_scalar(ab, wg, nsb);
            float uv = kont_q4k_row_batch_scalar(ab, wu, nsb);
            out[kont_i8mm_out_index(b, r, M)] = kont_glu_eval_scalar_exact(gv, uv, act_kind);
        }
    }
}

/* -------------------------------------------------------------------------
 * 2B. ARM64 SDOT (`vdotq_s32`) `Q4_K_M` & Fused GLU Microkernels (0-ULP)
 * ------------------------------------------------------------------------- */

#if defined(KONT_I8MM_ARCH_ARM64)

KONT_I8MM_TARGET_SDOT
static inline void kont_q4k_sdot_4b1r(const kont_q8k_act_block_t *ab0,
                                      const kont_q8k_act_block_t *ab1,
                                      const kont_q8k_act_block_t *ab2,
                                      const kont_q8k_act_block_t *ab3,
                                      const uint8_t *wr, uint32_t nsb,
                                      float out4[4]) {
    const uint8x16_t m0f = vdupq_n_u8(0x0Fu);
    float a0 = 0.0f, a1 = 0.0f, a2 = 0.0f, a3 = 0.0f;
    for (uint32_t sb_i = 0u; sb_i < nsb; ++sb_i) {
        const uint8_t *blk = wr + (size_t)sb_i * KONT_Q4K_SUPERBLOCK_BYTES;
        uint16_t dh = 0u, dminh = 0u;
        memcpy(&dh, blk, 2u);
        memcpy(&dminh, blk + 2u, 2u);
        const float d    = kont_i8mm_f16_to_f32(dh);
        const float dmin = kont_i8mm_f16_to_f32(dminh);
        uint8_t sc[8], mn[8];
        kont_q4k_decode_sc_mn(blk + 4u, sc, mn);
        const uint8_t *qs = blk + 16u;
        for (uint32_t g = 0u; g < 4u; ++g) {
            const uint8_t *qg = qs + (size_t)g * 32u;
            uint8x16_t r0 = vld1q_u8(qg);
            uint8x16_t r1 = vld1q_u8(qg + 16u);
            int8x16_t lo0 = vreinterpretq_s8_u8(vandq_u8(r0, m0f));
            int8x16_t lo1 = vreinterpretq_s8_u8(vandq_u8(r1, m0f));
            int8x16_t hi0 = vreinterpretq_s8_u8(vshrq_n_u8(r0, 4));
            int8x16_t hi1 = vreinterpretq_s8_u8(vshrq_n_u8(r1, 4));
            const uint32_t ilo = sb_i * 8u + 2u * g;
            const uint32_t ihi = ilo + 1u;
            const float dsc_lo = d * (float)sc[2u * g];
            const float dmn_lo = -dmin * (float)mn[2u * g];
            const float dsc_hi = d * (float)sc[2u * g + 1u];
            const float dmn_hi = -dmin * (float)mn[2u * g + 1u];

#define KONT_Q4K_SDOT_B(ACC, AB)                                                                  \
            do {                                                                                  \
                const kont_q8k_act_block_t *bl_ = &(AB)[ilo];                                     \
                int32x4_t sl_ = vdotq_s32(vdotq_s32(vdupq_n_s32(0), lo0, vld1q_s8(bl_->qs)),      \
                                          lo1, vld1q_s8(bl_->qs + 16));                           \
                (ACC) = fmaf((float)vaddvq_s32(sl_), dsc_lo * bl_->d, (ACC));                     \
                (ACC) = fmaf((float)bl_->sum_q, dmn_lo * bl_->d, (ACC));                          \
                const kont_q8k_act_block_t *bh_ = &(AB)[ihi];                                     \
                int32x4_t sh_ = vdotq_s32(vdotq_s32(vdupq_n_s32(0), hi0, vld1q_s8(bh_->qs)),      \
                                          hi1, vld1q_s8(bh_->qs + 16));                           \
                (ACC) = fmaf((float)vaddvq_s32(sh_), dsc_hi * bh_->d, (ACC));                     \
                (ACC) = fmaf((float)bh_->sum_q, dmn_hi * bh_->d, (ACC));                          \
            } while (0)

            KONT_Q4K_SDOT_B(a0, ab0);
            KONT_Q4K_SDOT_B(a1, ab1);
            KONT_Q4K_SDOT_B(a2, ab2);
            KONT_Q4K_SDOT_B(a3, ab3);
#undef KONT_Q4K_SDOT_B
        }
    }
    out4[0] = a0; out4[1] = a1; out4[2] = a2; out4[3] = a3;
}

KONT_I8MM_TARGET_SDOT
static inline void kont_i8mm_q4k_sdot_range(const kont_q8k_act_block_t *acts, uint32_t B,
                                            const uint8_t *w_q4k, uint32_t M, uint32_t K,
                                            uint32_t row_lo, uint32_t row_hi, float *out) {
    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q4K_SUPERBLOCK_BYTES;
    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const kont_q8k_act_block_t *ab0 = acts + (size_t)(b + 0u) * (size_t)nb;
        const kont_q8k_act_block_t *ab1 = acts + (size_t)(b + 1u) * (size_t)nb;
        const kont_q8k_act_block_t *ab2 = acts + (size_t)(b + 2u) * (size_t)nb;
        const kont_q8k_act_block_t *ab3 = acts + (size_t)(b + 3u) * (size_t)nb;
        for (uint32_t r = row_lo; r < row_hi; ++r) {
            float o4[4];
            kont_q4k_sdot_4b1r(ab0, ab1, ab2, ab3, w_q4k + (size_t)r * row_stride, nsb, o4);
            out[kont_i8mm_out_index(b + 0u, r, M)] = o4[0];
            out[kont_i8mm_out_index(b + 1u, r, M)] = o4[1];
            out[kont_i8mm_out_index(b + 2u, r, M)] = o4[2];
            out[kont_i8mm_out_index(b + 3u, r, M)] = o4[3];
        }
    }
    if (b < B) {
        kont_i8mm_q4k_scalar_range(acts + (size_t)b * (size_t)nb, B - b, w_q4k, M, K, row_lo, row_hi,
                                   out + (size_t)b * (size_t)M);
    }
}

KONT_I8MM_TARGET_SDOT
static inline void kont_i8mm_q4k_fused_glu_sdot_range(const kont_q8k_act_block_t *acts, uint32_t B,
                                                      const uint8_t *w_gate, const uint8_t *w_up,
                                                      uint32_t M, uint32_t K,
                                                      uint32_t row_lo, uint32_t row_hi,
                                                      uint32_t act_kind, float *out) {
    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q4K_SUPERBLOCK_BYTES;
    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const kont_q8k_act_block_t *ab0 = acts + (size_t)(b + 0u) * (size_t)nb;
        const kont_q8k_act_block_t *ab1 = acts + (size_t)(b + 1u) * (size_t)nb;
        const kont_q8k_act_block_t *ab2 = acts + (size_t)(b + 2u) * (size_t)nb;
        const kont_q8k_act_block_t *ab3 = acts + (size_t)(b + 3u) * (size_t)nb;
        for (uint32_t r = row_lo; r < row_hi; ++r) {
            float g4[4], u4[4], y4[4];
            kont_q4k_sdot_4b1r(ab0, ab1, ab2, ab3, w_gate + (size_t)r * row_stride, nsb, g4);
            kont_q4k_sdot_4b1r(ab0, ab1, ab2, ab3, w_up   + (size_t)r * row_stride, nsb, u4);
            float32x4_t vg = vld1q_f32(g4);
            float32x4_t vu = vld1q_f32(u4);
            float32x4_t vy = (act_kind == KONT_GLU_ACT_SWIGLU)
                               ? kont_neon_swiglu_f32x4(vg, vu)
                               : kont_neon_geglu_f32x4(vg, vu);
            vst1q_f32(y4, vy);
            out[kont_i8mm_out_index(b + 0u, r, M)] = y4[0];
            out[kont_i8mm_out_index(b + 1u, r, M)] = y4[1];
            out[kont_i8mm_out_index(b + 2u, r, M)] = y4[2];
            out[kont_i8mm_out_index(b + 3u, r, M)] = y4[3];
        }
    }
    if (b < B) {
        kont_i8mm_q4k_fused_glu_scalar_range(acts + (size_t)b * (size_t)nb, B - b, w_gate, w_up,
                                             M, K, row_lo, row_hi, act_kind,
                                             out + (size_t)b * (size_t)M);
    }
}

/* -------------------------------------------------------------------------
 * 2C. ARMv8.6-A I8MM (`vmmlaq_s32` / SMMLA) 4-Batch x 8-Row `Q4_K_M` &
 *     Zero-Intermediate Fused `Gate + Up + SwiGLU / GeGLU` Microkernels
 * ------------------------------------------------------------------------- */

KONT_I8MM_TARGET_I8MM
static inline void kont_q4k_smmla_4b2r(const kont_q8k_act_pair_t *p0,
                                       const kont_q8k_act_pair_t *p1,
                                       const uint8_t *wr0, const uint8_t *wr1,
                                       uint32_t nsb,
                                       float32x4_t *out_f0, float32x4_t *out_f1) {
    const uint8x16_t m0f = vdupq_n_u8(0x0Fu);
    const int32x4_t  z32 = vdupq_n_s32(0);
    float32x4_t f0 = vdupq_n_f32(0.0f);
    float32x4_t f1 = vdupq_n_f32(0.0f);

    for (uint32_t sb_i = 0u; sb_i < nsb; ++sb_i) {
        const uint8_t *b0 = wr0 + (size_t)sb_i * KONT_Q4K_SUPERBLOCK_BYTES;
        const uint8_t *b1 = wr1 + (size_t)sb_i * KONT_Q4K_SUPERBLOCK_BYTES;
        uint16_t dh0 = 0u, dminh0 = 0u, dh1 = 0u, dminh1 = 0u;
        memcpy(&dh0, b0, 2u); memcpy(&dminh0, b0 + 2u, 2u);
        memcpy(&dh1, b1, 2u); memcpy(&dminh1, b1 + 2u, 2u);
        const float d0 = kont_i8mm_f16_to_f32(dh0), dm0 = kont_i8mm_f16_to_f32(dminh0);
        const float d1 = kont_i8mm_f16_to_f32(dh1), dm1 = kont_i8mm_f16_to_f32(dminh1);
        uint8_t sc0[8], mn0[8], sc1[8], mn1[8];
        kont_q4k_decode_sc_mn(b0 + 4u, sc0, mn0);
        kont_q4k_decode_sc_mn(b1 + 4u, sc1, mn1);
        const uint8_t *qs0 = b0 + 16u;
        const uint8_t *qs1 = b1 + 16u;

        for (uint32_t g = 0u; g < 4u; ++g) {
            const uint8_t *qg0 = qs0 + (size_t)g * 32u;
            const uint8_t *qg1 = qs1 + (size_t)g * 32u;
            uint8x16_t r0a = vld1q_u8(qg0),       r0b = vld1q_u8(qg0 + 16u);
            uint8x16_t r1a = vld1q_u8(qg1),       r1b = vld1q_u8(qg1 + 16u);

            /* Low nibbles -> sub-block 2*g (contiguous 0..31) */
            int8x16_t l0a = vreinterpretq_s8_u8(vandq_u8(r0a, m0f));
            int8x16_t l0b = vreinterpretq_s8_u8(vandq_u8(r0b, m0f));
            int8x16_t l1a = vreinterpretq_s8_u8(vandq_u8(r1a, m0f));
            int8x16_t l1b = vreinterpretq_s8_u8(vandq_u8(r1b, m0f));

            int8x16_t w0 = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(l0a), vreinterpretq_s64_s8(l1a)));
            int8x16_t w1 = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(l0a), vreinterpretq_s64_s8(l1a)));
            int8x16_t w2 = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(l0b), vreinterpretq_s64_s8(l1b)));
            int8x16_t w3 = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(l0b), vreinterpretq_s64_s8(l1b)));

            const uint32_t ilo = sb_i * 8u + 2u * g;
            const kont_q8k_act_pair_t *pl0 = &p0[ilo];
            const kont_q8k_act_pair_t *pl1 = &p1[ilo];
            int32x4_t s0 = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0, vld1q_s8(pl0->b01 + 0)),
                                                            w1, vld1q_s8(pl0->b01 + 16)),
                                                 w2, vld1q_s8(pl0->b01 + 32)),
                                      w3, vld1q_s8(pl0->b01 + 48));
            int32x4_t s1 = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0, vld1q_s8(pl1->b01 + 0)),
                                                            w1, vld1q_s8(pl1->b01 + 16)),
                                                 w2, vld1q_s8(pl1->b01 + 32)),
                                      w3, vld1q_s8(pl1->b01 + 48));
            const float dsc0_l = d0 * (float)sc0[2u * g], dsc1_l = d1 * (float)sc1[2u * g];
            const float dmn0_l = -dm0 * (float)mn0[2u * g], dmn1_l = -dm1 * (float)mn1[2u * g];
            const float sc_l_arr[4]  = { dsc0_l, dsc0_l, dsc1_l, dsc1_l };
            const float mn_l_arr[4]  = { dmn0_l, dmn0_l, dmn1_l, dmn1_l };
            const float da0_l_arr[4] = { pl0->d0, pl0->d1, pl0->d0, pl0->d1 };
            const float da1_l_arr[4] = { pl1->d0, pl1->d1, pl1->d0, pl1->d1 };
            const float sq0_l_arr[4] = { (float)pl0->sum0, (float)pl0->sum1, (float)pl0->sum0, (float)pl0->sum1 };
            const float sq1_l_arr[4] = { (float)pl1->sum0, (float)pl1->sum1, (float)pl1->sum0, (float)pl1->sum1 };
            float32x4_t vsc_l = vld1q_f32(sc_l_arr), vmn_l = vld1q_f32(mn_l_arr);
            float32x4_t vda0_l = vld1q_f32(da0_l_arr), vda1_l = vld1q_f32(da1_l_arr);
            f0 = vfmaq_f32(f0, vcvtq_f32_s32(s0), vmulq_f32(vsc_l, vda0_l));
            f0 = vfmaq_f32(f0, vld1q_f32(sq0_l_arr), vmulq_f32(vmn_l, vda0_l));
            f1 = vfmaq_f32(f1, vcvtq_f32_s32(s1), vmulq_f32(vsc_l, vda1_l));
            f1 = vfmaq_f32(f1, vld1q_f32(sq1_l_arr), vmulq_f32(vmn_l, vda1_l));

            /* High nibbles -> sub-block 2*g + 1 (contiguous 32..63) */
            int8x16_t h0a = vreinterpretq_s8_u8(vshrq_n_u8(r0a, 4));
            int8x16_t h0b = vreinterpretq_s8_u8(vshrq_n_u8(r0b, 4));
            int8x16_t h1a = vreinterpretq_s8_u8(vshrq_n_u8(r1a, 4));
            int8x16_t h1b = vreinterpretq_s8_u8(vshrq_n_u8(r1b, 4));

            w0 = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(h0a), vreinterpretq_s64_s8(h1a)));
            w1 = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(h0a), vreinterpretq_s64_s8(h1a)));
            w2 = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(h0b), vreinterpretq_s64_s8(h1b)));
            w3 = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(h0b), vreinterpretq_s64_s8(h1b)));

            const uint32_t ihi = ilo + 1u;
            const kont_q8k_act_pair_t *ph0 = &p0[ihi];
            const kont_q8k_act_pair_t *ph1 = &p1[ihi];
            s0 = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0, vld1q_s8(ph0->b01 + 0)),
                                                  w1, vld1q_s8(ph0->b01 + 16)),
                                       w2, vld1q_s8(ph0->b01 + 32)),
                            w3, vld1q_s8(ph0->b01 + 48));
            s1 = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0, vld1q_s8(ph1->b01 + 0)),
                                                  w1, vld1q_s8(ph1->b01 + 16)),
                                       w2, vld1q_s8(ph1->b01 + 32)),
                            w3, vld1q_s8(ph1->b01 + 48));
            const float dsc0_h = d0 * (float)sc0[2u * g + 1u], dsc1_h = d1 * (float)sc1[2u * g + 1u];
            const float dmn0_h = -dm0 * (float)mn0[2u * g + 1u], dmn1_h = -dm1 * (float)mn1[2u * g + 1u];
            const float sc_h_arr[4]  = { dsc0_h, dsc0_h, dsc1_h, dsc1_h };
            const float mn_h_arr[4]  = { dmn0_h, dmn0_h, dmn1_h, dmn1_h };
            const float da0_h_arr[4] = { ph0->d0, ph0->d1, ph0->d0, ph0->d1 };
            const float da1_h_arr[4] = { ph1->d0, ph1->d1, ph1->d0, ph1->d1 };
            const float sq0_h_arr[4] = { (float)ph0->sum0, (float)ph0->sum1, (float)ph0->sum0, (float)ph0->sum1 };
            const float sq1_h_arr[4] = { (float)ph1->sum0, (float)ph1->sum1, (float)ph1->sum0, (float)ph1->sum1 };
            float32x4_t vsc_h = vld1q_f32(sc_h_arr), vmn_h = vld1q_f32(mn_h_arr);
            float32x4_t vda0_h = vld1q_f32(da0_h_arr), vda1_h = vld1q_f32(da1_h_arr);
            f0 = vfmaq_f32(f0, vcvtq_f32_s32(s0), vmulq_f32(vsc_h, vda0_h));
            f0 = vfmaq_f32(f0, vld1q_f32(sq0_h_arr), vmulq_f32(vmn_h, vda0_h));
            f1 = vfmaq_f32(f1, vcvtq_f32_s32(s1), vmulq_f32(vsc_h, vda1_h));
            f1 = vfmaq_f32(f1, vld1q_f32(sq1_h_arr), vmulq_f32(vmn_h, vda1_h));
        }
    }
    *out_f0 = f0;
    *out_f1 = f1;
}

KONT_I8MM_TARGET_I8MM
static inline void kont_i8mm_q4k_smmla_range(const kont_q8k_act_block_t *acts,
                                             const kont_q8k_act_pair_t *pairs,
                                             uint32_t B,
                                             const uint8_t *w_q4k, uint32_t M, uint32_t K,
                                             uint32_t row_lo, uint32_t row_hi, float *out) {
    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q4K_SUPERBLOCK_BYTES;
    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const kont_q8k_act_pair_t *p0 = pairs + (size_t)(b >> 1u) * (size_t)nb;
        const kont_q8k_act_pair_t *p1 = pairs + (size_t)((b >> 1u) + 1u) * (size_t)nb;
        uint32_t r = row_lo;
        for (; r + 2u <= row_hi; r += 2u) {
            float32x4_t f0, f1;
            kont_q4k_smmla_4b2r(p0, p1,
                                w_q4k + (size_t)(r + 0u) * row_stride,
                                w_q4k + (size_t)(r + 1u) * row_stride,
                                nsb, &f0, &f1);
            float tmp[4];
            vst1q_f32(tmp, f0);
            out[kont_i8mm_out_index(b + 0u, r + 0u, M)] = tmp[0];
            out[kont_i8mm_out_index(b + 1u, r + 0u, M)] = tmp[1];
            out[kont_i8mm_out_index(b + 0u, r + 1u, M)] = tmp[2];
            out[kont_i8mm_out_index(b + 1u, r + 1u, M)] = tmp[3];
            vst1q_f32(tmp, f1);
            out[kont_i8mm_out_index(b + 2u, r + 0u, M)] = tmp[0];
            out[kont_i8mm_out_index(b + 3u, r + 0u, M)] = tmp[1];
            out[kont_i8mm_out_index(b + 2u, r + 1u, M)] = tmp[2];
            out[kont_i8mm_out_index(b + 3u, r + 1u, M)] = tmp[3];
        }
        if (r < row_hi) {
            kont_i8mm_q4k_sdot_range(acts + (size_t)b * (size_t)nb, 4u, w_q4k, M, K, r, row_hi,
                                     out + (size_t)b * (size_t)M);
        }
    }
    if (b < B) {
        kont_i8mm_q4k_sdot_range(acts + (size_t)b * (size_t)nb, B - b, w_q4k, M, K, row_lo, row_hi,
                                 out + (size_t)b * (size_t)M);
    }
}

/* True lockstep Gate + Up 4-Batch x 2-Row SMMLA: loads each 80B activation pair ONCE
 * across BOTH Gate and Up projections (2x fewer activation memory loads), preserving
 * literal 0-ULP bit-exact identity against two separate passes. */
KONT_I8MM_TARGET_I8MM
static inline void kont_q4k_smmla_4b2r_gate_up(const kont_q8k_act_pair_t *p0,
                                               const kont_q8k_act_pair_t *p1,
                                               const uint8_t *wg0, const uint8_t *wg1,
                                               const uint8_t *wu0, const uint8_t *wu1,
                                               uint32_t nsb,
                                               float32x4_t *out_fg0, float32x4_t *out_fg1,
                                               float32x4_t *out_fu0, float32x4_t *out_fu1) {
    const uint8x16_t m0f = vdupq_n_u8(0x0Fu);
    const int32x4_t  z32 = vdupq_n_s32(0);
    float32x4_t fg0 = vdupq_n_f32(0.0f), fg1 = vdupq_n_f32(0.0f);
    float32x4_t fu0 = vdupq_n_f32(0.0f), fu1 = vdupq_n_f32(0.0f);

    for (uint32_t sb_i = 0u; sb_i < nsb; ++sb_i) {
        const size_t sbo = (size_t)sb_i * KONT_Q4K_SUPERBLOCK_BYTES;
        const uint8_t *bg0 = wg0 + sbo, *bg1 = wg1 + sbo;
        const uint8_t *bu0 = wu0 + sbo, *bu1 = wu1 + sbo;
        uint16_t dhg0 = 0u, dmg0 = 0u, dhg1 = 0u, dmg1 = 0u;
        uint16_t dhu0 = 0u, dmu0 = 0u, dhu1 = 0u, dmu1 = 0u;
        memcpy(&dhg0, bg0, 2u); memcpy(&dmg0, bg0 + 2u, 2u);
        memcpy(&dhg1, bg1, 2u); memcpy(&dmg1, bg1 + 2u, 2u);
        memcpy(&dhu0, bu0, 2u); memcpy(&dmu0, bu0 + 2u, 2u);
        memcpy(&dhu1, bu1, 2u); memcpy(&dmu1, bu1 + 2u, 2u);
        const float dg0 = kont_i8mm_f16_to_f32(dhg0), mg0 = kont_i8mm_f16_to_f32(dmg0);
        const float dg1 = kont_i8mm_f16_to_f32(dhg1), mg1 = kont_i8mm_f16_to_f32(dmg1);
        const float du0 = kont_i8mm_f16_to_f32(dhu0), mu0 = kont_i8mm_f16_to_f32(dmu0);
        const float du1 = kont_i8mm_f16_to_f32(dhu1), mu1 = kont_i8mm_f16_to_f32(dmu1);
        uint8_t scg0[8], mng0[8], scg1[8], mng1[8];
        uint8_t scu0[8], mnu0[8], scu1[8], mnu1[8];
        kont_q4k_decode_sc_mn(bg0 + 4u, scg0, mng0); kont_q4k_decode_sc_mn(bg1 + 4u, scg1, mng1);
        kont_q4k_decode_sc_mn(bu0 + 4u, scu0, mnu0); kont_q4k_decode_sc_mn(bu1 + 4u, scu1, mnu1);

        for (uint32_t g = 0u; g < 4u; ++g) {
            const size_t goff = 16u + (size_t)g * 32u;
            uint8x16_t rg0a = vld1q_u8(bg0 + goff), rg0b = vld1q_u8(bg0 + goff + 16u);
            uint8x16_t rg1a = vld1q_u8(bg1 + goff), rg1b = vld1q_u8(bg1 + goff + 16u);
            uint8x16_t ru0a = vld1q_u8(bu0 + goff), ru0b = vld1q_u8(bu0 + goff + 16u);
            uint8x16_t ru1a = vld1q_u8(bu1 + goff), ru1b = vld1q_u8(bu1 + goff + 16u);

#define KONT_Q4K_LOCKSTEP_SUBBLK(IDX_SB, SUB_J, EXTRACT_OP, A0, A1, B0, B1, F0, F1, D0, D1, M0, M1, SC0, SC1, MN0, MN1) \
            do {                                                                                                         \
                int8x16_t q0a_ = vreinterpretq_s8_u8(EXTRACT_OP((A0)));                                                  \
                int8x16_t q0b_ = vreinterpretq_s8_u8(EXTRACT_OP((A1)));                                                  \
                int8x16_t q1a_ = vreinterpretq_s8_u8(EXTRACT_OP((B0)));                                                  \
                int8x16_t q1b_ = vreinterpretq_s8_u8(EXTRACT_OP((B1)));                                                  \
                int8x16_t w0_ = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(q0a_), vreinterpretq_s64_s8(q1a_)));\
                int8x16_t w1_ = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(q0a_), vreinterpretq_s64_s8(q1a_)));\
                int8x16_t w2_ = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(q0b_), vreinterpretq_s64_s8(q1b_)));\
                int8x16_t w3_ = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(q0b_), vreinterpretq_s64_s8(q1b_)));\
                int32x4_t s0_ = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0_, a00_), w1_, a01_), w2_, a02_), w3_, a03_);\
                int32x4_t s1_ = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0_, a10_), w1_, a11_), w2_, a12_), w3_, a13_);\
                const float sc_a_[4] = { (D0)*(float)(SC0)[(SUB_J)], (D0)*(float)(SC0)[(SUB_J)],                         \
                                         (D1)*(float)(SC1)[(SUB_J)], (D1)*(float)(SC1)[(SUB_J)] };                       \
                const float mn_a_[4] = { -(M0)*(float)(MN0)[(SUB_J)], -(M0)*(float)(MN0)[(SUB_J)],                       \
                                         -(M1)*(float)(MN1)[(SUB_J)], -(M1)*(float)(MN1)[(SUB_J)] };                     \
                float32x4_t vsc_ = vld1q_f32(sc_a_), vmn_ = vld1q_f32(mn_a_);                                            \
                (F0) = vfmaq_f32((F0), vcvtq_f32_s32(s0_), vmulq_f32(vsc_, vda0_));                                      \
                (F0) = vfmaq_f32((F0), vsq0_, vmulq_f32(vmn_, vda0_));                                                   \
                (F1) = vfmaq_f32((F1), vcvtq_f32_s32(s1_), vmulq_f32(vsc_, vda1_));                                      \
                (F1) = vfmaq_f32((F1), vsq1_, vmulq_f32(vmn_, vda1_));                                                   \
            } while (0)
#define KONT_Q4K_LO(X) vandq_u8((X), m0f)
#define KONT_Q4K_HI(X) vshrq_n_u8((X), 4)

            /* Sub-block 2*g: load activations ONCE, feed both Gate & Up */
            {
                const uint32_t ilo = sb_i * 8u + 2u * g;
                const kont_q8k_act_pair_t *pl0 = &p0[ilo], *pl1 = &p1[ilo];
                const int8x16_t a00_ = vld1q_s8(pl0->b01 + 0),  a01_ = vld1q_s8(pl0->b01 + 16);
                const int8x16_t a02_ = vld1q_s8(pl0->b01 + 32), a03_ = vld1q_s8(pl0->b01 + 48);
                const int8x16_t a10_ = vld1q_s8(pl1->b01 + 0),  a11_ = vld1q_s8(pl1->b01 + 16);
                const int8x16_t a12_ = vld1q_s8(pl1->b01 + 32), a13_ = vld1q_s8(pl1->b01 + 48);
                const float da0_[4] = { pl0->d0, pl0->d1, pl0->d0, pl0->d1 };
                const float da1_[4] = { pl1->d0, pl1->d1, pl1->d0, pl1->d1 };
                const float sq0_[4] = { (float)pl0->sum0, (float)pl0->sum1, (float)pl0->sum0, (float)pl0->sum1 };
                const float sq1_[4] = { (float)pl1->sum0, (float)pl1->sum1, (float)pl1->sum0, (float)pl1->sum1 };
                const float32x4_t vda0_ = vld1q_f32(da0_), vda1_ = vld1q_f32(da1_);
                const float32x4_t vsq0_ = vld1q_f32(sq0_), vsq1_ = vld1q_f32(sq1_);
                KONT_Q4K_LOCKSTEP_SUBBLK(ilo, 2u * g, KONT_Q4K_LO, rg0a, rg0b, rg1a, rg1b, fg0, fg1, dg0, dg1, mg0, mg1, scg0, scg1, mng0, mng1);
                KONT_Q4K_LOCKSTEP_SUBBLK(ilo, 2u * g, KONT_Q4K_LO, ru0a, ru0b, ru1a, ru1b, fu0, fu1, du0, du1, mu0, mu1, scu0, scu1, mnu0, mnu1);
            }
            /* Sub-block 2*g + 1: load activations ONCE, feed both Gate & Up */
            {
                const uint32_t ihi = sb_i * 8u + 2u * g + 1u;
                const kont_q8k_act_pair_t *ph0 = &p0[ihi], *ph1 = &p1[ihi];
                const int8x16_t a00_ = vld1q_s8(ph0->b01 + 0),  a01_ = vld1q_s8(ph0->b01 + 16);
                const int8x16_t a02_ = vld1q_s8(ph0->b01 + 32), a03_ = vld1q_s8(ph0->b01 + 48);
                const int8x16_t a10_ = vld1q_s8(ph1->b01 + 0),  a11_ = vld1q_s8(ph1->b01 + 16);
                const int8x16_t a12_ = vld1q_s8(ph1->b01 + 32), a13_ = vld1q_s8(ph1->b01 + 48);
                const float da0_[4] = { ph0->d0, ph0->d1, ph0->d0, ph0->d1 };
                const float da1_[4] = { ph1->d0, ph1->d1, ph1->d0, ph1->d1 };
                const float sq0_[4] = { (float)ph0->sum0, (float)ph0->sum1, (float)ph0->sum0, (float)ph0->sum1 };
                const float sq1_[4] = { (float)ph1->sum0, (float)ph1->sum1, (float)ph1->sum0, (float)ph1->sum1 };
                const float32x4_t vda0_ = vld1q_f32(da0_), vda1_ = vld1q_f32(da1_);
                const float32x4_t vsq0_ = vld1q_f32(sq0_), vsq1_ = vld1q_f32(sq1_);
                KONT_Q4K_LOCKSTEP_SUBBLK(ihi, 2u * g + 1u, KONT_Q4K_HI, rg0a, rg0b, rg1a, rg1b, fg0, fg1, dg0, dg1, mg0, mg1, scg0, scg1, mng0, mng1);
                KONT_Q4K_LOCKSTEP_SUBBLK(ihi, 2u * g + 1u, KONT_Q4K_HI, ru0a, ru0b, ru1a, ru1b, fu0, fu1, du0, du1, mu0, mu1, scu0, scu1, mnu0, mnu1);
            }
#undef KONT_Q4K_LO
#undef KONT_Q4K_HI
#undef KONT_Q4K_LOCKSTEP_SUBBLK
        }
    }
    *out_fg0 = fg0; *out_fg1 = fg1;
    *out_fu0 = fu0; *out_fu1 = fu1;
}

KONT_I8MM_TARGET_I8MM
static inline void kont_i8mm_q4k_fused_glu_smmla_range(const kont_q8k_act_block_t *acts,
                                                       const kont_q8k_act_pair_t *pairs,
                                                       uint32_t B,
                                                       const uint8_t *w_gate, const uint8_t *w_up,
                                                       uint32_t M, uint32_t K,
                                                       uint32_t row_lo, uint32_t row_hi,
                                                       uint32_t act_kind, float *out) {
    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q4K_SUPERBLOCK_BYTES;
    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const kont_q8k_act_pair_t *p0 = pairs + (size_t)(b >> 1u) * (size_t)nb;
        const kont_q8k_act_pair_t *p1 = pairs + (size_t)((b >> 1u) + 1u) * (size_t)nb;
        uint32_t r = row_lo;
        for (; r + 2u <= row_hi; r += 2u) {
            float32x4_t fg0, fg1, fu0, fu1;
            kont_q4k_smmla_4b2r_gate_up(p0, p1,
                                        w_gate + (size_t)(r + 0u) * row_stride,
                                        w_gate + (size_t)(r + 1u) * row_stride,
                                        w_up   + (size_t)(r + 0u) * row_stride,
                                        w_up   + (size_t)(r + 1u) * row_stride,
                                        nsb, &fg0, &fg1, &fu0, &fu1);
            /* Zero-intermediate in-register NEON Estrin SwiGLU (Qwen4) or GeGLU (Gemma-4) */
            float32x4_t fy0 = (act_kind == KONT_GLU_ACT_SWIGLU)
                                ? kont_neon_swiglu_f32x4(fg0, fu0)
                                : kont_neon_geglu_f32x4(fg0, fu0);
            float32x4_t fy1 = (act_kind == KONT_GLU_ACT_SWIGLU)
                                ? kont_neon_swiglu_f32x4(fg1, fu1)
                                : kont_neon_geglu_f32x4(fg1, fu1);
            float tmp[4];
            vst1q_f32(tmp, fy0);
            out[kont_i8mm_out_index(b + 0u, r + 0u, M)] = tmp[0];
            out[kont_i8mm_out_index(b + 1u, r + 0u, M)] = tmp[1];
            out[kont_i8mm_out_index(b + 0u, r + 1u, M)] = tmp[2];
            out[kont_i8mm_out_index(b + 1u, r + 1u, M)] = tmp[3];
            vst1q_f32(tmp, fy1);
            out[kont_i8mm_out_index(b + 2u, r + 0u, M)] = tmp[0];
            out[kont_i8mm_out_index(b + 3u, r + 0u, M)] = tmp[1];
            out[kont_i8mm_out_index(b + 2u, r + 1u, M)] = tmp[2];
            out[kont_i8mm_out_index(b + 3u, r + 1u, M)] = tmp[3];
        }
        if (r < row_hi) {
            kont_i8mm_q4k_fused_glu_sdot_range(acts + (size_t)b * (size_t)nb, 4u, w_gate, w_up,
                                               M, K, r, row_hi, act_kind,
                                               out + (size_t)b * (size_t)M);
        }
    }
    if (b < B) {
        kont_i8mm_q4k_fused_glu_sdot_range(acts + (size_t)b * (size_t)nb, B - b, w_gate, w_up,
                                           M, K, row_lo, row_hi, act_kind,
                                           out + (size_t)b * (size_t)M);
    }
}

#endif /* KONT_I8MM_ARCH_ARM64 */

/* Exported stateless C Mechanism entrypoints (`csrc/core/substrate_q4k_glu_ops.c`). */
size_t kont_substrate_q8k_prepack_bytes(uint32_t B, uint32_t K);
int32_t kont_substrate_q8k_prepack_acts(const float *x, uint32_t B, uint32_t K,
                                        uint8_t *buf, size_t buf_bytes);
int32_t kont_substrate_gemm_q4k_i8mm_prepacked_range(const kont_q8k_act_block_t *acts,
                                                     const kont_q8k_act_pair_t *pairs,
                                                     uint32_t B,
                                                     const uint8_t *w_q4k,
                                                     uint32_t M, uint32_t K,
                                                     uint32_t row_lo, uint32_t row_hi,
                                                     uint32_t mode, float *out);
int32_t kont_substrate_fused_glu_q4k_i8mm_prepacked_range(const kont_q8k_act_block_t *acts,
                                                          const kont_q8k_act_pair_t *pairs,
                                                          uint32_t B,
                                                          const uint8_t *w_gate,
                                                          const uint8_t *w_up,
                                                          uint32_t M, uint32_t K,
                                                          uint32_t row_lo, uint32_t row_hi,
                                                          uint32_t act_kind, uint32_t mode,
                                                          float *out);

#endif /* !__CPROVER__ */

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_I8MM_Q4K_GLU_H */
