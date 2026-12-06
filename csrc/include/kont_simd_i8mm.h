/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stateless ARM64 I8MM (`SMMLA`) & `SDOT` Quantized Matrix Microkernels
 * (`Q4_0 x Q8_0`, `Q8_0 x Q8_0`) and CSR MoE Bucket Executor (`ADR-0090`).
 *
 * Architectural Boundary (Gerbil-Scheme and C Frameworks):
 *   - Pure C Mechanism Framework (`policy_bits == 0`): zero dispatch heuristics,
 *     zero `getenv()`, zero thread-pool creation. The caller (Gerbil-Scheme
 *     Dynamic Concurrency Framework) explicitly supplies `mode`, `[row_lo, row_hi)`,
 *     and canonical CSR MoE bucket slices.
 *   - Strict 0-ULP Bit-Exact Integer Core: `int32` 32-element block dot product
 *     is exact (`|dot| <= 520,192 < 2^24`) and accumulated via IEEE-754 `fmaf`
 *     in monotone block order `0 .. nb-1` -> literal `memcmp == 0` parity across
 *     `SCALAR == SDOT == SMMLA (I8MM)` and `1W == NW`.
 */

#ifndef KONT_SIMD_I8MM_H
#define KONT_SIMD_I8MM_H

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Caller-selected stateless execution mode (zero C-side policy). */
#define KONT_I8MM_MODE_SCALAR 1u
#define KONT_I8MM_MODE_SDOT   2u
#define KONT_I8MM_MODE_SMMLA  3u

/* Exact integer dot bounds over one 32-element block (exact in int32 & f32). */
#define KONT_I8MM_Q4_BLOCK_DOT_MAX 32512
#define KONT_I8MM_Q8_BLOCK_DOT_MAX 520192

/* Pre-quantized 32-element Q8_0 activation block (36 bytes). */
typedef struct {
    float  d;
    int8_t qs[32];
} kont_q8_act_block_t;

/* Pre-packed 2-batch SMMLA activation tile for one 32-element K-block (72 bytes).
 * Layout: `b01[16*c + 0..7] = b0[8*c..8*c+7]`, `b01[16*c + 8..15] = b1[8*c..8*c+7]`. */
typedef struct {
    float  d0;
    float  d1;
    int8_t b01[64];
} kont_q8_act_pair_t;

/* =========================================================================
 * 1. Pure-C11 Formal Contract Guards (Verified Directly by CBMC 6.11.0)
 * ========================================================================= */

static inline int32_t kont_i8mm_mode_admissible(uint32_t mode, uint32_t isa_caps_mask,
                                                uint32_t cap_sdot_bit, uint32_t cap_i8mm_bit) {
    if (mode == KONT_I8MM_MODE_SCALAR) return 1;
    if (mode == KONT_I8MM_MODE_SDOT)   return (isa_caps_mask & cap_sdot_bit) != 0u ? 1 : 0;
    if (mode == KONT_I8MM_MODE_SMMLA)  return (isa_caps_mask & cap_i8mm_bit) != 0u ? 1 : 0;
    return 0;
}

static inline uint32_t kont_i8mm_q4_even_odd_slot(uint32_t elem_idx) {
    /* Bijection on [0..31]: even 2*j -> j in [0..15]; odd 2*j+1 -> 16+j in [16..31]. */
    return ((elem_idx & 1u) == 0u) ? (elem_idx >> 1u) : (16u + (elem_idx >> 1u));
}

static inline uint32_t kont_i8mm_smmla_pair_byte_offset(uint32_t batch_lane, uint32_t k_idx) {
    /* batch_lane in {0, 1}, k_idx in [0..31] -> chunk c = k_idx >> 3, off = k_idx & 7. */
    uint32_t chunk = k_idx >> 3u;
    uint32_t lane8 = k_idx & 7u;
    return (chunk << 4u) + (batch_lane << 3u) + lane8;
}

static inline size_t kont_i8mm_out_index(uint32_t b, uint32_t r, uint32_t M) {
    return (size_t)b * (size_t)M + (size_t)r;
}

static inline int32_t kont_i8mm_row_range_valid(uint32_t row_lo, uint32_t row_hi, uint32_t M) {
    return (row_lo <= row_hi && row_hi <= M) ? 1 : 0;
}

static inline int32_t kont_i8mm_csr_offsets_valid(const uint32_t *offsets,
                                                  uint32_t n_buckets,
                                                  uint32_t total_assignments) {
    if (!offsets) return 0;
    if (offsets[0] != 0u) return 0;
    for (uint32_t i = 0u; i < n_buckets; ++i) {
        if (offsets[i] > offsets[i + 1u]) return 0;
    }
    return (offsets[n_buckets] == total_assignments) ? 1 : 0;
}

static inline int32_t kont_i8mm_dot32_scalar_ref(const int8_t w[32], const int8_t a[32]) {
    int32_t s = 0;
    for (uint32_t i = 0u; i < 32u; ++i) {
        s += (int32_t)w[i] * (int32_t)a[i];
    }
    return s;
}

static inline int32_t kont_i8mm_dot32_chunk4_ref(const int8_t w[32], const int8_t a[32]) {
    /* Exact 4 x 8-element chunk decomposition mirroring ARM64 SMMLA (`vmmlaq_s32`). */
    int32_t s = 0;
    for (uint32_t c = 0u; c < 4u; ++c) {
        const uint32_t base = c << 3u;
        int32_t sub = 0;
        for (uint32_t k = 0u; k < 8u; ++k) {
            sub += (int32_t)w[base + k] * (int32_t)a[base + k];
        }
        s += sub;
    }
    return s;
}

/* =========================================================================
 * 2. Runtime Microkernels (Excluded Under CBMC Model Checking)
 * ========================================================================= */

#if !defined(__CPROVER__)

#if !defined(KONT_CPU_FORCE_SCALAR) && !defined(KONT_FORCE_SCALAR_SIMD) && \
    (defined(__aarch64__) || defined(_M_ARM64))
#define KONT_I8MM_ARCH_ARM64 1
#include <arm_neon.h>
#if defined(__clang__)
#define KONT_I8MM_TARGET_SDOT __attribute__((target("dotprod")))
#define KONT_I8MM_TARGET_I8MM __attribute__((target("dotprod,i8mm")))
#elif defined(__GNUC__)
#define KONT_I8MM_TARGET_SDOT __attribute__((target("+dotprod")))
#define KONT_I8MM_TARGET_I8MM __attribute__((target("+dotprod+i8mm")))
#else
#define KONT_I8MM_TARGET_SDOT
#define KONT_I8MM_TARGET_I8MM
#endif
#endif

static inline float kont_i8mm_f16_to_f32(uint16_t h) {
#if defined(KONT_I8MM_ARCH_ARM64) && \
    (defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_SCALAR_ARITHMETIC))
    __fp16 f16;
    memcpy(&f16, &h, sizeof(f16));
    return (float)f16;
#else
    uint32_t sign = ((uint32_t)h & 0x8000u) << 16u;
    uint32_t exp  = (h >> 10u) & 0x1Fu;
    uint32_t mant = h & 0x03FFu;
    uint32_t bits = 0u;
    if (exp == 0u) {
        if (mant == 0u) {
            bits = sign;
        } else {
            exp = 1u;
            while ((mant & 0x0400u) == 0u) { mant <<= 1u; exp--; }
            mant &= 0x03FFu;
            bits = sign | ((exp + 112u) << 23u) | (mant << 13u);
        }
    } else if (exp == 31u) {
        bits = sign | 0x7F800000u | (mant << 13u);
    } else {
        bits = sign | ((exp + 112u) << 23u) | (mant << 13u);
    }
    float out = 0.0f;
    memcpy(&out, &bits, sizeof(out));
    return out;
#endif
}

static inline int8_t kont_i8mm_round_clip_i8(float v) {
    int32_t q = (int32_t)lrintf(v);
    if (q > 127)  q = 127;
    if (q < -127) q = -127;
    return (int8_t)q;
}

/* Quantize `B` rows of float activations (`B x K`, K % 32 == 0) into Q8_0 blocks.
 * `even_odd_for_q4 != 0` packs [evens 0..15, odds 0..15] matching Kontinuum Q4_0 nibbles. */
static inline void kont_i8mm_quantize_acts(const float *x, uint32_t B, uint32_t K,
                                           int32_t even_odd_for_q4,
                                           kont_q8_act_block_t *out_blocks) {
    const uint32_t nb = K >> 5u;
    for (uint32_t b = 0u; b < B; ++b) {
        const float *xb = x + (size_t)b * (size_t)K;
        kont_q8_act_block_t *ob = out_blocks + (size_t)b * (size_t)nb;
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
            if (even_odd_for_q4) {
                for (uint32_t j = 0u; j < 16u; ++j) {
                    ob[blk].qs[j]       = kont_i8mm_round_clip_i8(src[2u * j] * id);
                    ob[blk].qs[16u + j] = kont_i8mm_round_clip_i8(src[2u * j + 1u] * id);
                }
            } else {
                for (uint32_t i = 0u; i < 32u; ++i) {
                    ob[blk].qs[i] = kont_i8mm_round_clip_i8(src[i] * id);
                }
            }
        }
    }
}

/* Pack consecutive batch pairs `(2*p, 2*p+1)` into 72B SMMLA-ready tiles (O(B * K)). */
static inline void kont_i8mm_pack_act_pairs(const kont_q8_act_block_t *acts,
                                            uint32_t B, uint32_t nb,
                                            kont_q8_act_pair_t *pairs) {
    const uint32_t np = B >> 1u;
    for (uint32_t p = 0u; p < np; ++p) {
        const kont_q8_act_block_t *a0 = acts + (size_t)(2u * p) * (size_t)nb;
        const kont_q8_act_block_t *a1 = acts + (size_t)(2u * p + 1u) * (size_t)nb;
        kont_q8_act_pair_t *dst = pairs + (size_t)p * (size_t)nb;
        for (uint32_t blk = 0u; blk < nb; ++blk) {
            dst[blk].d0 = a0[blk].d;
            dst[blk].d1 = a1[blk].d;
            for (uint32_t c = 0u; c < 4u; ++c) {
                memcpy(dst[blk].b01 + (c << 4u) + 0u, a0[blk].qs + (c << 3u), 8u);
                memcpy(dst[blk].b01 + (c << 4u) + 8u, a1[blk].qs + (c << 3u), 8u);
            }
        }
    }
}

/* -------------------------------------------------------------------------
 * 2A. Scalar Reference Microkernels (Exact 0-ULP Oracle for SDOT & SMMLA)
 * ------------------------------------------------------------------------- */

static inline void kont_i8mm_q4_scalar_range(const kont_q8_act_block_t *acts, uint32_t B,
                                             const uint8_t *w_q4, size_t qs_off,
                                             uint32_t M, uint32_t K,
                                             uint32_t row_lo, uint32_t row_hi,
                                             float *out) {
    const uint32_t nb = K >> 5u;
    const size_t row_q_stride = (size_t)nb * 16u;
    const uint16_t *sc_all = (const uint16_t *)(w_q4 + qs_off);
    for (uint32_t r = row_lo; r < row_hi; ++r) {
        const uint8_t  *qsr = w_q4 + (size_t)r * row_q_stride;
        const uint16_t *scr = sc_all + (size_t)r * (size_t)nb;
        for (uint32_t b = 0u; b < B; ++b) {
            const kont_q8_act_block_t *ab = acts + (size_t)b * (size_t)nb;
            float acc = 0.0f;
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                const uint8_t *qp = qsr + (size_t)blk * 16u;
                int32_t dot = 0;
                for (uint32_t j = 0u; j < 16u; ++j) {
                    int32_t w_lo = (int32_t)(qp[j] & 0x0Fu) - 8;
                    int32_t w_hi = (int32_t)(qp[j] >> 4u) - 8;
                    dot += w_lo * (int32_t)ab[blk].qs[j];
                    dot += w_hi * (int32_t)ab[blk].qs[16u + j];
                }
                const float d = kont_i8mm_f16_to_f32(scr[blk]) * ab[blk].d;
                acc = fmaf((float)dot, d, acc);
            }
            out[kont_i8mm_out_index(b, r, M)] = acc;
        }
    }
}

static inline void kont_i8mm_q8_scalar_range(const kont_q8_act_block_t *acts, uint32_t B,
                                             const uint8_t *w_q8,
                                             uint32_t M, uint32_t K,
                                             uint32_t row_lo, uint32_t row_hi,
                                             float *out) {
    const uint32_t nb = K >> 5u;
    const size_t row_stride = (size_t)nb * 34u;
    for (uint32_t r = row_lo; r < row_hi; ++r) {
        const uint8_t *wr = w_q8 + (size_t)r * row_stride;
        for (uint32_t b = 0u; b < B; ++b) {
            const kont_q8_act_block_t *ab = acts + (size_t)b * (size_t)nb;
            float acc = 0.0f;
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                const uint8_t *bp = wr + (size_t)blk * 34u;
                uint16_t dh = 0u;
                memcpy(&dh, bp, sizeof(dh));
                const int8_t *wq = (const int8_t *)(bp + 2u);
                int32_t dot = kont_i8mm_dot32_scalar_ref(wq, ab[blk].qs);
                const float d = kont_i8mm_f16_to_f32(dh) * ab[blk].d;
                acc = fmaf((float)dot, d, acc);
            }
            out[kont_i8mm_out_index(b, r, M)] = acc;
        }
    }
}

/* -------------------------------------------------------------------------
 * 2B. ARM64 SDOT (`vdotq_s32`) Microkernels (0-ULP Bit-Exact vs Scalar)
 * ------------------------------------------------------------------------- */

#if defined(KONT_I8MM_ARCH_ARM64)

KONT_I8MM_TARGET_SDOT
static inline void kont_i8mm_q4_sdot_range(const kont_q8_act_block_t *acts, uint32_t B,
                                           const uint8_t *w_q4, size_t qs_off,
                                           uint32_t M, uint32_t K,
                                           uint32_t row_lo, uint32_t row_hi,
                                           float *out) {
    const uint32_t nb = K >> 5u;
    const size_t row_q_stride = (size_t)nb * 16u;
    const uint16_t *sc_all = (const uint16_t *)(w_q4 + qs_off);
    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    const int8x16_t  v8     = vdupq_n_s8(8);

    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const kont_q8_act_block_t *ab0 = acts + (size_t)(b + 0u) * (size_t)nb;
        const kont_q8_act_block_t *ab1 = acts + (size_t)(b + 1u) * (size_t)nb;
        const kont_q8_act_block_t *ab2 = acts + (size_t)(b + 2u) * (size_t)nb;
        const kont_q8_act_block_t *ab3 = acts + (size_t)(b + 3u) * (size_t)nb;
        for (uint32_t r = row_lo; r < row_hi; ++r) {
            const uint8_t  *qsr = w_q4 + (size_t)r * row_q_stride;
            const uint16_t *scr = sc_all + (size_t)r * (size_t)nb;
            float acc0 = 0.0f, acc1 = 0.0f, acc2 = 0.0f, acc3 = 0.0f;
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                uint8x16_t raw = vld1q_u8(qsr + (size_t)blk * 16u);
                int8x16_t  wlo = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(raw, mask0f)), v8);
                int8x16_t  whi = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(raw, 4)), v8);
                const float dw = kont_i8mm_f16_to_f32(scr[blk]);

                int32x4_t s0 = vdotq_s32(vdotq_s32(vdupq_n_s32(0), wlo, vld1q_s8(ab0[blk].qs)), whi, vld1q_s8(ab0[blk].qs + 16));
                int32x4_t s1 = vdotq_s32(vdotq_s32(vdupq_n_s32(0), wlo, vld1q_s8(ab1[blk].qs)), whi, vld1q_s8(ab1[blk].qs + 16));
                int32x4_t s2 = vdotq_s32(vdotq_s32(vdupq_n_s32(0), wlo, vld1q_s8(ab2[blk].qs)), whi, vld1q_s8(ab2[blk].qs + 16));
                int32x4_t s3 = vdotq_s32(vdotq_s32(vdupq_n_s32(0), wlo, vld1q_s8(ab3[blk].qs)), whi, vld1q_s8(ab3[blk].qs + 16));

                acc0 = fmaf((float)vaddvq_s32(s0), dw * ab0[blk].d, acc0);
                acc1 = fmaf((float)vaddvq_s32(s1), dw * ab1[blk].d, acc1);
                acc2 = fmaf((float)vaddvq_s32(s2), dw * ab2[blk].d, acc2);
                acc3 = fmaf((float)vaddvq_s32(s3), dw * ab3[blk].d, acc3);
            }
            out[kont_i8mm_out_index(b + 0u, r, M)] = acc0;
            out[kont_i8mm_out_index(b + 1u, r, M)] = acc1;
            out[kont_i8mm_out_index(b + 2u, r, M)] = acc2;
            out[kont_i8mm_out_index(b + 3u, r, M)] = acc3;
        }
    }
    for (; b < B; ++b) {
        const kont_q8_act_block_t *ab = acts + (size_t)b * (size_t)nb;
        for (uint32_t r = row_lo; r < row_hi; ++r) {
            const uint8_t  *qsr = w_q4 + (size_t)r * row_q_stride;
            const uint16_t *scr = sc_all + (size_t)r * (size_t)nb;
            float acc = 0.0f;
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                uint8x16_t raw = vld1q_u8(qsr + (size_t)blk * 16u);
                int8x16_t  wlo = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(raw, mask0f)), v8);
                int8x16_t  whi = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(raw, 4)), v8);
                int32x4_t  s   = vdotq_s32(vdotq_s32(vdupq_n_s32(0), wlo, vld1q_s8(ab[blk].qs)), whi, vld1q_s8(ab[blk].qs + 16));
                acc = fmaf((float)vaddvq_s32(s), kont_i8mm_f16_to_f32(scr[blk]) * ab[blk].d, acc);
            }
            out[kont_i8mm_out_index(b, r, M)] = acc;
        }
    }
}

KONT_I8MM_TARGET_SDOT
static inline void kont_i8mm_q8_sdot_range(const kont_q8_act_block_t *acts, uint32_t B,
                                           const uint8_t *w_q8,
                                           uint32_t M, uint32_t K,
                                           uint32_t row_lo, uint32_t row_hi,
                                           float *out) {
    const uint32_t nb = K >> 5u;
    const size_t row_stride = (size_t)nb * 34u;
    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const kont_q8_act_block_t *ab0 = acts + (size_t)(b + 0u) * (size_t)nb;
        const kont_q8_act_block_t *ab1 = acts + (size_t)(b + 1u) * (size_t)nb;
        const kont_q8_act_block_t *ab2 = acts + (size_t)(b + 2u) * (size_t)nb;
        const kont_q8_act_block_t *ab3 = acts + (size_t)(b + 3u) * (size_t)nb;
        for (uint32_t r = row_lo; r < row_hi; ++r) {
            const uint8_t *wr = w_q8 + (size_t)r * row_stride;
            float acc0 = 0.0f, acc1 = 0.0f, acc2 = 0.0f, acc3 = 0.0f;
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                const uint8_t *bp = wr + (size_t)blk * 34u;
                uint16_t dh = 0u;
                memcpy(&dh, bp, sizeof(dh));
                const float dw = kont_i8mm_f16_to_f32(dh);
                int8x16_t w0 = vld1q_s8((const int8_t *)(bp + 2u));
                int8x16_t w1 = vld1q_s8((const int8_t *)(bp + 18u));

                int32x4_t s0 = vdotq_s32(vdotq_s32(vdupq_n_s32(0), w0, vld1q_s8(ab0[blk].qs)), w1, vld1q_s8(ab0[blk].qs + 16));
                int32x4_t s1 = vdotq_s32(vdotq_s32(vdupq_n_s32(0), w0, vld1q_s8(ab1[blk].qs)), w1, vld1q_s8(ab1[blk].qs + 16));
                int32x4_t s2 = vdotq_s32(vdotq_s32(vdupq_n_s32(0), w0, vld1q_s8(ab2[blk].qs)), w1, vld1q_s8(ab2[blk].qs + 16));
                int32x4_t s3 = vdotq_s32(vdotq_s32(vdupq_n_s32(0), w0, vld1q_s8(ab3[blk].qs)), w1, vld1q_s8(ab3[blk].qs + 16));

                acc0 = fmaf((float)vaddvq_s32(s0), dw * ab0[blk].d, acc0);
                acc1 = fmaf((float)vaddvq_s32(s1), dw * ab1[blk].d, acc1);
                acc2 = fmaf((float)vaddvq_s32(s2), dw * ab2[blk].d, acc2);
                acc3 = fmaf((float)vaddvq_s32(s3), dw * ab3[blk].d, acc3);
            }
            out[kont_i8mm_out_index(b + 0u, r, M)] = acc0;
            out[kont_i8mm_out_index(b + 1u, r, M)] = acc1;
            out[kont_i8mm_out_index(b + 2u, r, M)] = acc2;
            out[kont_i8mm_out_index(b + 3u, r, M)] = acc3;
        }
    }
    for (; b < B; ++b) {
        const kont_q8_act_block_t *ab = acts + (size_t)b * (size_t)nb;
        for (uint32_t r = row_lo; r < row_hi; ++r) {
            const uint8_t *wr = w_q8 + (size_t)r * row_stride;
            float acc = 0.0f;
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                const uint8_t *bp = wr + (size_t)blk * 34u;
                uint16_t dh = 0u;
                memcpy(&dh, bp, sizeof(dh));
                int8x16_t w0 = vld1q_s8((const int8_t *)(bp + 2u));
                int8x16_t w1 = vld1q_s8((const int8_t *)(bp + 18u));
                int32x4_t s  = vdotq_s32(vdotq_s32(vdupq_n_s32(0), w0, vld1q_s8(ab[blk].qs)), w1, vld1q_s8(ab[blk].qs + 16));
                acc = fmaf((float)vaddvq_s32(s), kont_i8mm_f16_to_f32(dh) * ab[blk].d, acc);
            }
            out[kont_i8mm_out_index(b, r, M)] = acc;
        }
    }
}

/* -------------------------------------------------------------------------
 * 2C. ARMv8.6-A I8MM (`vmmlaq_s32` / SMMLA) 4-Batch x 8-Row Microkernels
 *     32 int8xint8 MACs/instruction, 1,024 MACs per K-block tile, 0-ULP Exact
 * ------------------------------------------------------------------------- */

KONT_I8MM_TARGET_I8MM
static inline void kont_i8mm_q4_smmla_range(const kont_q8_act_block_t *acts,
                                            const kont_q8_act_pair_t *pairs,
                                            uint32_t B,
                                            const uint8_t *w_q4, size_t qs_off,
                                            uint32_t M, uint32_t K,
                                            uint32_t row_lo, uint32_t row_hi,
                                            float *out) {
    const uint32_t nb = K >> 5u;
    const size_t row_q_stride = (size_t)nb * 16u;
    const uint16_t *sc_all = (const uint16_t *)(w_q4 + qs_off);
    const uint8x16_t mask0f = vdupq_n_u8(0x0Fu);
    const int8x16_t  v8     = vdupq_n_s8(8);
    const int32x4_t  z32    = vdupq_n_s32(0);

    uint32_t b = 0u;
    /* Hot path: 4-batch (2 pairs) x 8-row (4 row-pairs) register-blocked SMMLA */
    for (; b + 4u <= B; b += 4u) {
        const kont_q8_act_pair_t *p0 = pairs + (size_t)(b >> 1u) * (size_t)nb;
        const kont_q8_act_pair_t *p1 = pairs + (size_t)((b >> 1u) + 1u) * (size_t)nb;
        uint32_t r = row_lo;
        for (; r + 8u <= row_hi; r += 8u) {
            float32x4_t f00 = vdupq_n_f32(0.0f), f01 = vdupq_n_f32(0.0f);
            float32x4_t f10 = vdupq_n_f32(0.0f), f11 = vdupq_n_f32(0.0f);
            float32x4_t f20 = vdupq_n_f32(0.0f), f21 = vdupq_n_f32(0.0f);
            float32x4_t f30 = vdupq_n_f32(0.0f), f31 = vdupq_n_f32(0.0f);
            const uint8_t  *q_base[8];
            const uint16_t *s_base[8];
            for (uint32_t i = 0u; i < 8u; ++i) {
                q_base[i] = w_q4 + (size_t)(r + i) * row_q_stride;
                s_base[i] = sc_all + (size_t)(r + i) * (size_t)nb;
            }
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                const size_t qoff = (size_t)blk * 16u;
                const int8x16_t a00 = vld1q_s8(p0[blk].b01 + 0u);
                const int8x16_t a01 = vld1q_s8(p0[blk].b01 + 16u);
                const int8x16_t a02 = vld1q_s8(p0[blk].b01 + 32u);
                const int8x16_t a03 = vld1q_s8(p0[blk].b01 + 48u);
                const int8x16_t a10 = vld1q_s8(p1[blk].b01 + 0u);
                const int8x16_t a11 = vld1q_s8(p1[blk].b01 + 16u);
                const int8x16_t a12 = vld1q_s8(p1[blk].b01 + 32u);
                const int8x16_t a13 = vld1q_s8(p1[blk].b01 + 48u);
                const float da0_arr[4] = { p0[blk].d0, p0[blk].d1, p0[blk].d0, p0[blk].d1 };
                const float da1_arr[4] = { p1[blk].d0, p1[blk].d1, p1[blk].d0, p1[blk].d1 };
                const float32x4_t da0 = vld1q_f32(da0_arr);
                const float32x4_t da1 = vld1q_f32(da1_arr);

#define KONT_SMMLA_Q4_ROWPAIR(RI0, RI1, FACC0, FACC1)                                          \
                do {                                                                           \
                    uint8x16_t r0_ = vld1q_u8(q_base[(RI0)] + qoff);                           \
                    uint8x16_t r1_ = vld1q_u8(q_base[(RI1)] + qoff);                           \
                    int8x16_t lo0_ = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(r0_, mask0f)), v8); \
                    int8x16_t hi0_ = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(r0_, 4)), v8);    \
                    int8x16_t lo1_ = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(r1_, mask0f)), v8); \
                    int8x16_t hi1_ = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(r1_, 4)), v8);    \
                    int8x16_t w0_  = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(lo0_), vreinterpretq_s64_s8(lo1_))); \
                    int8x16_t w1_  = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(lo0_), vreinterpretq_s64_s8(lo1_))); \
                    int8x16_t w2_  = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(hi0_), vreinterpretq_s64_s8(hi1_))); \
                    int8x16_t w3_  = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(hi0_), vreinterpretq_s64_s8(hi1_))); \
                    int32x4_t s0_  = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0_, a00), w1_, a01), w2_, a02), w3_, a03); \
                    int32x4_t s1_  = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0_, a10), w1_, a11), w2_, a12), w3_, a13); \
                    float d0_ = kont_i8mm_f16_to_f32(s_base[(RI0)][blk]);                      \
                    float d1_ = kont_i8mm_f16_to_f32(s_base[(RI1)][blk]);                      \
                    const float dw_arr_[4] = { d0_, d0_, d1_, d1_ };                           \
                    float32x4_t dw_ = vld1q_f32(dw_arr_);                                      \
                    (FACC0) = vfmaq_f32((FACC0), vcvtq_f32_s32(s0_), vmulq_f32(dw_, da0));     \
                    (FACC1) = vfmaq_f32((FACC1), vcvtq_f32_s32(s1_), vmulq_f32(dw_, da1));     \
                } while (0)

                KONT_SMMLA_Q4_ROWPAIR(0, 1, f00, f01);
                KONT_SMMLA_Q4_ROWPAIR(2, 3, f10, f11);
                KONT_SMMLA_Q4_ROWPAIR(4, 5, f20, f21);
                KONT_SMMLA_Q4_ROWPAIR(6, 7, f30, f31);
#undef KONT_SMMLA_Q4_ROWPAIR
            }
            float tmp[4];
#define KONT_STORE_PAIR4(R0, R1, F0, F1)                                 \
            do {                                                         \
                vst1q_f32(tmp, (F0));                                    \
                out[kont_i8mm_out_index(b + 0u, (R0), M)] = tmp[0];      \
                out[kont_i8mm_out_index(b + 1u, (R0), M)] = tmp[1];      \
                out[kont_i8mm_out_index(b + 0u, (R1), M)] = tmp[2];      \
                out[kont_i8mm_out_index(b + 1u, (R1), M)] = tmp[3];      \
                vst1q_f32(tmp, (F1));                                    \
                out[kont_i8mm_out_index(b + 2u, (R0), M)] = tmp[0];      \
                out[kont_i8mm_out_index(b + 3u, (R0), M)] = tmp[1];      \
                out[kont_i8mm_out_index(b + 2u, (R1), M)] = tmp[2];      \
                out[kont_i8mm_out_index(b + 3u, (R1), M)] = tmp[3];      \
            } while (0)
            KONT_STORE_PAIR4(r + 0u, r + 1u, f00, f01);
            KONT_STORE_PAIR4(r + 2u, r + 3u, f10, f11);
            KONT_STORE_PAIR4(r + 4u, r + 5u, f20, f21);
            KONT_STORE_PAIR4(r + 6u, r + 7u, f30, f31);
#undef KONT_STORE_PAIR4
        }
        if (r < row_hi) {
            kont_i8mm_q4_sdot_range(acts + (size_t)b * (size_t)nb, 4u, w_q4, qs_off, M, K, r, row_hi,
                                    out + (size_t)b * (size_t)M);
        }
    }
    if (b < B) {
        kont_i8mm_q4_sdot_range(acts + (size_t)b * (size_t)nb, B - b, w_q4, qs_off, M, K, row_lo, row_hi,
                                out + (size_t)b * (size_t)M);
    }
}

KONT_I8MM_TARGET_I8MM
static inline void kont_i8mm_q8_smmla_range(const kont_q8_act_block_t *acts,
                                            const kont_q8_act_pair_t *pairs,
                                            uint32_t B,
                                            const uint8_t *w_q8,
                                            uint32_t M, uint32_t K,
                                            uint32_t row_lo, uint32_t row_hi,
                                            float *out) {
    const uint32_t nb = K >> 5u;
    const size_t row_stride = (size_t)nb * 34u;
    const int32x4_t z32 = vdupq_n_s32(0);

    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const kont_q8_act_pair_t *p0 = pairs + (size_t)(b >> 1u) * (size_t)nb;
        const kont_q8_act_pair_t *p1 = pairs + (size_t)((b >> 1u) + 1u) * (size_t)nb;
        uint32_t r = row_lo;
        for (; r + 8u <= row_hi; r += 8u) {
            float32x4_t f00 = vdupq_n_f32(0.0f), f01 = vdupq_n_f32(0.0f);
            float32x4_t f10 = vdupq_n_f32(0.0f), f11 = vdupq_n_f32(0.0f);
            float32x4_t f20 = vdupq_n_f32(0.0f), f21 = vdupq_n_f32(0.0f);
            float32x4_t f30 = vdupq_n_f32(0.0f), f31 = vdupq_n_f32(0.0f);
            const uint8_t *w_base[8];
            for (uint32_t i = 0u; i < 8u; ++i) {
                w_base[i] = w_q8 + (size_t)(r + i) * row_stride;
            }
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                const size_t boff = (size_t)blk * 34u;
                const int8x16_t a00 = vld1q_s8(p0[blk].b01 + 0u);
                const int8x16_t a01 = vld1q_s8(p0[blk].b01 + 16u);
                const int8x16_t a02 = vld1q_s8(p0[blk].b01 + 32u);
                const int8x16_t a03 = vld1q_s8(p0[blk].b01 + 48u);
                const int8x16_t a10 = vld1q_s8(p1[blk].b01 + 0u);
                const int8x16_t a11 = vld1q_s8(p1[blk].b01 + 16u);
                const int8x16_t a12 = vld1q_s8(p1[blk].b01 + 32u);
                const int8x16_t a13 = vld1q_s8(p1[blk].b01 + 48u);
                const float da0_arr[4] = { p0[blk].d0, p0[blk].d1, p0[blk].d0, p0[blk].d1 };
                const float da1_arr[4] = { p1[blk].d0, p1[blk].d1, p1[blk].d0, p1[blk].d1 };
                const float32x4_t da0 = vld1q_f32(da0_arr);
                const float32x4_t da1 = vld1q_f32(da1_arr);

#define KONT_SMMLA_Q8_ROWPAIR(RI0, RI1, FACC0, FACC1)                                      \
                do {                                                                       \
                    const uint8_t *bp0_ = w_base[(RI0)] + boff;                            \
                    const uint8_t *bp1_ = w_base[(RI1)] + boff;                            \
                    uint16_t dh0_ = 0u, dh1_ = 0u;                                         \
                    memcpy(&dh0_, bp0_, sizeof(dh0_));                                     \
                    memcpy(&dh1_, bp1_, sizeof(dh1_));                                     \
                    int8x16_t lo0_ = vld1q_s8((const int8_t *)(bp0_ + 2u));                \
                    int8x16_t hi0_ = vld1q_s8((const int8_t *)(bp0_ + 18u));               \
                    int8x16_t lo1_ = vld1q_s8((const int8_t *)(bp1_ + 2u));                \
                    int8x16_t hi1_ = vld1q_s8((const int8_t *)(bp1_ + 18u));               \
                    int8x16_t w0_  = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(lo0_), vreinterpretq_s64_s8(lo1_))); \
                    int8x16_t w1_  = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(lo0_), vreinterpretq_s64_s8(lo1_))); \
                    int8x16_t w2_  = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(hi0_), vreinterpretq_s64_s8(hi1_))); \
                    int8x16_t w3_  = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(hi0_), vreinterpretq_s64_s8(hi1_))); \
                    int32x4_t s0_  = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0_, a00), w1_, a01), w2_, a02), w3_, a03); \
                    int32x4_t s1_  = vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(vmmlaq_s32(z32, w0_, a10), w1_, a11), w2_, a12), w3_, a13); \
                    float d0_ = kont_i8mm_f16_to_f32(dh0_);                                \
                    float d1_ = kont_i8mm_f16_to_f32(dh1_);                                \
                    const float dw_arr_[4] = { d0_, d0_, d1_, d1_ };                       \
                    float32x4_t dw_ = vld1q_f32(dw_arr_);                                  \
                    (FACC0) = vfmaq_f32((FACC0), vcvtq_f32_s32(s0_), vmulq_f32(dw_, da0)); \
                    (FACC1) = vfmaq_f32((FACC1), vcvtq_f32_s32(s1_), vmulq_f32(dw_, da1)); \
                } while (0)

                KONT_SMMLA_Q8_ROWPAIR(0, 1, f00, f01);
                KONT_SMMLA_Q8_ROWPAIR(2, 3, f10, f11);
                KONT_SMMLA_Q8_ROWPAIR(4, 5, f20, f21);
                KONT_SMMLA_Q8_ROWPAIR(6, 7, f30, f31);
#undef KONT_SMMLA_Q8_ROWPAIR
            }
            float tmp[4];
#define KONT_STORE_Q8_PAIR4(R0, R1, F0, F1)                              \
            do {                                                         \
                vst1q_f32(tmp, (F0));                                    \
                out[kont_i8mm_out_index(b + 0u, (R0), M)] = tmp[0];      \
                out[kont_i8mm_out_index(b + 1u, (R0), M)] = tmp[1];      \
                out[kont_i8mm_out_index(b + 0u, (R1), M)] = tmp[2];      \
                out[kont_i8mm_out_index(b + 1u, (R1), M)] = tmp[3];      \
                vst1q_f32(tmp, (F1));                                    \
                out[kont_i8mm_out_index(b + 2u, (R0), M)] = tmp[0];      \
                out[kont_i8mm_out_index(b + 3u, (R0), M)] = tmp[1];      \
                out[kont_i8mm_out_index(b + 2u, (R1), M)] = tmp[2];      \
                out[kont_i8mm_out_index(b + 3u, (R1), M)] = tmp[3];      \
            } while (0)
            KONT_STORE_Q8_PAIR4(r + 0u, r + 1u, f00, f01);
            KONT_STORE_Q8_PAIR4(r + 2u, r + 3u, f10, f11);
            KONT_STORE_Q8_PAIR4(r + 4u, r + 5u, f20, f21);
            KONT_STORE_Q8_PAIR4(r + 6u, r + 7u, f30, f31);
#undef KONT_STORE_Q8_PAIR4
        }
        if (r < row_hi) {
            kont_i8mm_q8_sdot_range(acts + (size_t)b * (size_t)nb, 4u, w_q8, M, K, r, row_hi,
                                    out + (size_t)b * (size_t)M);
        }
    }
    if (b < B) {
        kont_i8mm_q8_sdot_range(acts + (size_t)b * (size_t)nb, B - b, w_q8, M, K, row_lo, row_hi,
                                out + (size_t)b * (size_t)M);
    }
}

#endif /* KONT_I8MM_ARCH_ARM64 */

/* Exported stateless C Mechanism entrypoints (`csrc/core/substrate_i8mm_ops.c`). */
int32_t kont_substrate_gemm_q4_i8mm_range(const float *x, uint32_t B,
                                          const uint8_t *w_q4, size_t qs_off,
                                          uint32_t M, uint32_t K,
                                          uint32_t row_lo, uint32_t row_hi,
                                          uint32_t mode, float *out);

int32_t kont_substrate_gemm_q8_i8mm_range(const float *x, uint32_t B,
                                          const uint8_t *w_q8,
                                          uint32_t M, uint32_t K,
                                          uint32_t row_lo, uint32_t row_hi,
                                          uint32_t mode, float *out);

int32_t kont_substrate_gemm_q4_i8mm_prepacked_range(const kont_q8_act_block_t *acts,
                                                    const kont_q8_act_pair_t *pairs,
                                                    uint32_t B,
                                                    const uint8_t *w_q4, size_t qs_off,
                                                    uint32_t M, uint32_t K,
                                                    uint32_t row_lo, uint32_t row_hi,
                                                    uint32_t mode, float *out);

int32_t kont_substrate_gemm_q8_i8mm_prepacked_range(const kont_q8_act_block_t *acts,
                                                    const kont_q8_act_pair_t *pairs,
                                                    uint32_t B,
                                                    const uint8_t *w_q8,
                                                    uint32_t M, uint32_t K,
                                                    uint32_t row_lo, uint32_t row_hi,
                                                    uint32_t mode, float *out);

#endif /* !__CPROVER__ */

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_I8MM_H */
