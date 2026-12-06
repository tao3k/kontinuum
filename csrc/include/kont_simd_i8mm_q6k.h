/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stateless ARM64 I8MM (`SMMLA`) / `SDOT` `Q6_K` Super-Block GEMM &
 * Fused `Q6_K` Down-Projection + Residual Add Microkernels (`ADR-0092`).
 *
 * Architectural Boundary (Gerbil-Scheme and C Frameworks):
 *   - Pure C Mechanism Framework (`policy_bits == 0`): reuses `kont_q8_act_block_t`
 *     and `kont_q8_act_pair_t` from `kont_simd_i8mm.h` (zero duplicate activation
 *     packers). Caller (Gerbil-Scheme Dynamic Concurrency Framework) supplies
 *     `mode`, `[row_lo, row_hi)`, and optional `residual` pointer.
 *   - Exact Integer Core for 210B `Q6_K` Super-Blocks (16 x 16 weights):
 *       Each 16-element sub-block dot `|dot16| <= 16 * 32 * 127 = 65,024`.
 *       Two adjacent sub-blocks share one 32-element `Q8_0` activation scale `d_a`:
 *         `S32 = sc_even * dot16_lo + sc_odd * dot16_hi`
 *       satisfies `|S32| <= 2 * 128 * 65,024 = 16,646,144 < 2^24 = 16,777,216`,
 *       fitting EXACTLY in int32 AND IEEE-754 binary32 mantissa with ZERO rounding
 *       loss -> literal `0-ULP` `memcmp == 0` across `SCALAR == SDOT == SMMLA`
 *       and `1W == 8W`!
 */

#ifndef KONT_SIMD_I8MM_Q6K_H
#define KONT_SIMD_I8MM_Q6K_H

#include "kont_simd_i8mm.h"

#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_Q6K_SUPERBLOCK_ELEMS   256u
#define KONT_Q6K_SUPERBLOCK_BYTES   210u
#define KONT_Q6K_SUBBLOCKS          16u
#define KONT_Q6K_DOT16_MAX          65024     /* 16 * 32 * 127 */
#define KONT_Q6K_SCALED_PAIR_MAX    16646144  /* 2 * 128 * 65024 < 2^24 */

/* =========================================================================
 * 1. Pure-C11 Formal Contract Guards (Verified Directly by CBMC 6.11.0)
 * ========================================================================= */

static inline int8_t kont_q6k_unpack_weight_s8(uint8_t low4, uint8_t hi2) {
    /* Exact signed 6-bit value in [-32, +31]. */
    return (int8_t)((int32_t)((low4 & 0x0Fu) | ((hi2 & 0x03u) << 4u)) - 32);
}

static inline size_t kont_q6k_superblock_offset(uint32_t row, uint32_t nsb, uint32_t sb_idx) {
    return ((size_t)row * (size_t)nsb + (size_t)sb_idx) * (size_t)KONT_Q6K_SUPERBLOCK_BYTES;
}

static inline int32_t kont_q6k_dot16_scalar_ref(const int8_t w[16], const int8_t a[16]) {
    int32_t s = 0;
    for (uint32_t i = 0u; i < 16u; ++i) {
        s += (int32_t)w[i] * (int32_t)a[i];
    }
    return s;
}

static inline int32_t kont_q6k_dot16_chunk2_ref(const int8_t w[16], const int8_t a[16]) {
    /* Exact 2 x 8-element chunk decomposition mirroring 2 x ARM64 SMMLA instructions. */
    int32_t s0 = 0, s1 = 0;
    for (uint32_t k = 0u; k < 8u; ++k) {
        s0 += (int32_t)w[k] * (int32_t)a[k];
        s1 += (int32_t)w[8u + k] * (int32_t)a[8u + k];
    }
    return s0 + s1;
}

static inline int32_t kont_q6k_scaled_pair_sum(int8_t sc_even, int32_t dot_lo,
                                               int8_t sc_odd,  int32_t dot_hi) {
    return (int32_t)sc_even * dot_lo + (int32_t)sc_odd * dot_hi;
}

/* =========================================================================
 * 2. Runtime Microkernels (Excluded Under CBMC Model Checking)
 * ========================================================================= */

#if !defined(__CPROVER__)

/* -------------------------------------------------------------------------
 * 2A. Scalar Reference Microkernel (`Q6_K`, Exact 0-ULP Oracle)
 * ------------------------------------------------------------------------- */

static inline float kont_q6k_row_batch_scalar(const kont_q8_act_block_t *ab,
                                              const uint8_t *wr, uint32_t nsb) {
    float acc = 0.0f;
    for (uint32_t sb_i = 0u; sb_i < nsb; ++sb_i) {
        const uint8_t *blk = wr + (size_t)sb_i * KONT_Q6K_SUPERBLOCK_BYTES;
        const uint8_t *ql  = blk;
        const uint8_t *qh  = blk + 128u;
        const int8_t  *sc  = (const int8_t *)(blk + 192u);
        uint16_t dh = 0u;
        memcpy(&dh, blk + 208u, 2u);
        const float d = kont_i8mm_f16_to_f32(dh);

        for (uint32_t half = 0u; half < 2u; ++half) {
            const uint8_t *qlh = ql + (size_t)half * 64u;
            const uint8_t *qhh = qh + (size_t)half * 32u;
            const int8_t  *sch = sc + (size_t)half * 8u;
            const kont_q8_act_block_t *ah = ab + (size_t)sb_i * 8u + (size_t)half * 4u;

            int32_t d1_lo = 0, d1_hi = 0;
            int32_t d2_lo = 0, d2_hi = 0;
            int32_t d3_lo = 0, d3_hi = 0;
            int32_t d4_lo = 0, d4_hi = 0;

            for (uint32_t l = 0u; l < 16u; ++l) {
                int32_t q1a = (int32_t)kont_q6k_unpack_weight_s8(qlh[l],              qhh[l]);
                int32_t q2a = (int32_t)kont_q6k_unpack_weight_s8(qlh[l + 32u],        qhh[l] >> 2u);
                int32_t q3a = (int32_t)kont_q6k_unpack_weight_s8(qlh[l] >> 4u,        qhh[l] >> 4u);
                int32_t q4a = (int32_t)kont_q6k_unpack_weight_s8(qlh[l + 32u] >> 4u,  qhh[l] >> 6u);
                d1_lo += q1a * (int32_t)ah[0].qs[l];
                d2_lo += q2a * (int32_t)ah[1].qs[l];
                d3_lo += q3a * (int32_t)ah[2].qs[l];
                d4_lo += q4a * (int32_t)ah[3].qs[l];

                uint32_t l2 = l + 16u;
                int32_t q1b = (int32_t)kont_q6k_unpack_weight_s8(qlh[l2],             qhh[l2]);
                int32_t q2b = (int32_t)kont_q6k_unpack_weight_s8(qlh[l2 + 32u],       qhh[l2] >> 2u);
                int32_t q3b = (int32_t)kont_q6k_unpack_weight_s8(qlh[l2] >> 4u,       qhh[l2] >> 4u);
                int32_t q4b = (int32_t)kont_q6k_unpack_weight_s8(qlh[l2 + 32u] >> 4u, qhh[l2] >> 6u);
                d1_hi += q1b * (int32_t)ah[0].qs[l2];
                d2_hi += q2b * (int32_t)ah[1].qs[l2];
                d3_hi += q3b * (int32_t)ah[2].qs[l2];
                d4_hi += q4b * (int32_t)ah[3].qs[l2];
            }
            /* Exact int32 scaled pair sums (< 2^24) accumulated in canonical block order */
            acc = fmaf((float)kont_q6k_scaled_pair_sum(sch[0], d1_lo, sch[1], d1_hi), d * ah[0].d, acc);
            acc = fmaf((float)kont_q6k_scaled_pair_sum(sch[2], d2_lo, sch[3], d2_hi), d * ah[1].d, acc);
            acc = fmaf((float)kont_q6k_scaled_pair_sum(sch[4], d3_lo, sch[5], d3_hi), d * ah[2].d, acc);
            acc = fmaf((float)kont_q6k_scaled_pair_sum(sch[6], d4_lo, sch[7], d4_hi), d * ah[3].d, acc);
        }
    }
    return acc;
}

static inline void kont_i8mm_q6k_scalar_range(const kont_q8_act_block_t *acts, uint32_t B,
                                              const uint8_t *w_q6k, uint32_t M, uint32_t K,
                                              uint32_t row_lo, uint32_t row_hi,
                                              const float *residual, float *out) {
    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q6K_SUPERBLOCK_BYTES;
    for (uint32_t r = row_lo; r < row_hi; ++r) {
        const uint8_t *wr = w_q6k + (size_t)r * row_stride;
        for (uint32_t b = 0u; b < B; ++b) {
            const size_t oidx = kont_i8mm_out_index(b, r, M);
            float v = kont_q6k_row_batch_scalar(acts + (size_t)b * (size_t)nb, wr, nsb);
            out[oidx] = residual ? (residual[oidx] + v) : v;
        }
    }
}

/* -------------------------------------------------------------------------
 * 2B. ARM64 SDOT (`vdotq_s32`) `Q6_K` Microkernel (0-ULP Bit-Exact vs Scalar)
 * ------------------------------------------------------------------------- */

#if defined(KONT_I8MM_ARCH_ARM64)

KONT_I8MM_TARGET_SDOT
static inline void kont_i8mm_q6k_sdot_range(const kont_q8_act_block_t *acts, uint32_t B,
                                            const uint8_t *w_q6k, uint32_t M, uint32_t K,
                                            uint32_t row_lo, uint32_t row_hi,
                                            const float *residual, float *out) {
    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q6K_SUPERBLOCK_BYTES;
    const uint8x16_t m0f = vdupq_n_u8(0x0Fu);
    const uint8x16_t m03 = vdupq_n_u8(0x03u);
    const int8x16_t  v32 = vdupq_n_s8(32);

    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const kont_q8_act_block_t *ab0 = acts + (size_t)(b + 0u) * (size_t)nb;
        const kont_q8_act_block_t *ab1 = acts + (size_t)(b + 1u) * (size_t)nb;
        const kont_q8_act_block_t *ab2 = acts + (size_t)(b + 2u) * (size_t)nb;
        const kont_q8_act_block_t *ab3 = acts + (size_t)(b + 3u) * (size_t)nb;
        for (uint32_t r = row_lo; r < row_hi; ++r) {
            const uint8_t *wr = w_q6k + (size_t)r * row_stride;
            float acc0 = 0.0f, acc1 = 0.0f, acc2 = 0.0f, acc3 = 0.0f;
            for (uint32_t sb_i = 0u; sb_i < nsb; ++sb_i) {
                const uint8_t *blk = wr + (size_t)sb_i * KONT_Q6K_SUPERBLOCK_BYTES;
                const uint8_t *ql  = blk;
                const uint8_t *qh  = blk + 128u;
                const int8_t  *sc  = (const int8_t *)(blk + 192u);
                uint16_t dh = 0u;
                memcpy(&dh, blk + 208u, 2u);
                const float d = kont_i8mm_f16_to_f32(dh);

                for (uint32_t half = 0u; half < 2u; ++half) {
                    const uint8_t *qlh = ql + (size_t)half * 64u;
                    const uint8_t *qhh = qh + (size_t)half * 32u;
                    const int8_t  *sch = sc + (size_t)half * 8u;
                    const uint32_t blk_base = sb_i * 8u + half * 4u;

                    uint8x16_t l0a = vld1q_u8(qlh + 0u),  l0b = vld1q_u8(qlh + 16u);
                    uint8x16_t l1a = vld1q_u8(qlh + 32u), l1b = vld1q_u8(qlh + 48u);
                    uint8x16_t h0a = vld1q_u8(qhh + 0u),  h0b = vld1q_u8(qhh + 16u);

                    int8x16_t q1a = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l0a, m0f), vshlq_n_u8(vandq_u8(h0a, m03), 4))), v32);
                    int8x16_t q1b = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l0b, m0f), vshlq_n_u8(vandq_u8(h0b, m03), 4))), v32);
                    int8x16_t q2a = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l1a, m0f), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0a, 2), m03), 4))), v32);
                    int8x16_t q2b = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l1b, m0f), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0b, 2), m03), 4))), v32);
                    int8x16_t q3a = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l0a, 4), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0a, 4), m03), 4))), v32);
                    int8x16_t q3b = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l0b, 4), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0b, 4), m03), 4))), v32);
                    int8x16_t q4a = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l1a, 4), vshlq_n_u8(vshrq_n_u8(h0a, 6), 4))), v32);
                    int8x16_t q4b = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l1b, 4), vshlq_n_u8(vshrq_n_u8(h0b, 6), 4))), v32);

#define KONT_Q6K_SDOT_QG(QG_IDX, QA, QB, SC_E, SC_O)                                                    \
                    do {                                                                                \
                        const uint32_t bi_ = blk_base + (QG_IDX);                                       \
                        int32_t s0e_ = vaddvq_s32(vdotq_s32(vdupq_n_s32(0), (QA), vld1q_s8(ab0[bi_].qs)));      \
                        int32_t s0o_ = vaddvq_s32(vdotq_s32(vdupq_n_s32(0), (QB), vld1q_s8(ab0[bi_].qs + 16))); \
                        int32_t s1e_ = vaddvq_s32(vdotq_s32(vdupq_n_s32(0), (QA), vld1q_s8(ab1[bi_].qs)));      \
                        int32_t s1o_ = vaddvq_s32(vdotq_s32(vdupq_n_s32(0), (QB), vld1q_s8(ab1[bi_].qs + 16))); \
                        int32_t s2e_ = vaddvq_s32(vdotq_s32(vdupq_n_s32(0), (QA), vld1q_s8(ab2[bi_].qs)));      \
                        int32_t s2o_ = vaddvq_s32(vdotq_s32(vdupq_n_s32(0), (QB), vld1q_s8(ab2[bi_].qs + 16))); \
                        int32_t s3e_ = vaddvq_s32(vdotq_s32(vdupq_n_s32(0), (QA), vld1q_s8(ab3[bi_].qs)));      \
                        int32_t s3o_ = vaddvq_s32(vdotq_s32(vdupq_n_s32(0), (QB), vld1q_s8(ab3[bi_].qs + 16))); \
                        acc0 = fmaf((float)kont_q6k_scaled_pair_sum((SC_E), s0e_, (SC_O), s0o_), d * ab0[bi_].d, acc0); \
                        acc1 = fmaf((float)kont_q6k_scaled_pair_sum((SC_E), s1e_, (SC_O), s1o_), d * ab1[bi_].d, acc1); \
                        acc2 = fmaf((float)kont_q6k_scaled_pair_sum((SC_E), s2e_, (SC_O), s2o_), d * ab2[bi_].d, acc2); \
                        acc3 = fmaf((float)kont_q6k_scaled_pair_sum((SC_E), s3e_, (SC_O), s3o_), d * ab3[bi_].d, acc3); \
                    } while (0)

                    KONT_Q6K_SDOT_QG(0u, q1a, q1b, sch[0], sch[1]);
                    KONT_Q6K_SDOT_QG(1u, q2a, q2b, sch[2], sch[3]);
                    KONT_Q6K_SDOT_QG(2u, q3a, q3b, sch[4], sch[5]);
                    KONT_Q6K_SDOT_QG(3u, q4a, q4b, sch[6], sch[7]);
#undef KONT_Q6K_SDOT_QG
                }
            }
            const size_t i0 = kont_i8mm_out_index(b + 0u, r, M);
            const size_t i1 = kont_i8mm_out_index(b + 1u, r, M);
            const size_t i2 = kont_i8mm_out_index(b + 2u, r, M);
            const size_t i3 = kont_i8mm_out_index(b + 3u, r, M);
            out[i0] = residual ? (residual[i0] + acc0) : acc0;
            out[i1] = residual ? (residual[i1] + acc1) : acc1;
            out[i2] = residual ? (residual[i2] + acc2) : acc2;
            out[i3] = residual ? (residual[i3] + acc3) : acc3;
        }
    }
    if (b < B) {
        kont_i8mm_q6k_scalar_range(acts + (size_t)b * (size_t)nb, B - b, w_q6k, M, K, row_lo, row_hi,
                                   residual ? (residual + (size_t)b * (size_t)M) : NULL,
                                   out + (size_t)b * (size_t)M);
    }
}

/* -------------------------------------------------------------------------
 * 2C. ARMv8.6-A I8MM (`vmmlaq_s32` / SMMLA) 4-Batch x 4-Row `Q6_K` Microkernel
 *     + Optional Zero-Overhead Fused Residual Add (`0-ULP` Exact vs Scalar)
 * ------------------------------------------------------------------------- */

KONT_I8MM_TARGET_I8MM
static inline void kont_q6k_smmla_4b2r_block(const kont_q8_act_pair_t *p0,
                                             const kont_q8_act_pair_t *p1,
                                             int8x16_t qa0, int8x16_t qb0,
                                             int8x16_t qa1, int8x16_t qb1,
                                             int8_t sc0_e, int8_t sc0_o,
                                             int8_t sc1_e, int8_t sc1_o,
                                             float32x4_t vd,
                                             float32x4_t *f0, float32x4_t *f1) {
    const int32x4_t z32 = vdupq_n_s32(0);
    int8x16_t w0 = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(qa0), vreinterpretq_s64_s8(qa1)));
    int8x16_t w1 = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(qa0), vreinterpretq_s64_s8(qa1)));
    int8x16_t w2 = vreinterpretq_s8_s64(vzip1q_s64(vreinterpretq_s64_s8(qb0), vreinterpretq_s64_s8(qb1)));
    int8x16_t w3 = vreinterpretq_s8_s64(vzip2q_s64(vreinterpretq_s64_s8(qb0), vreinterpretq_s64_s8(qb1)));

    const int8x16_t a00 = vld1q_s8(p0->b01 + 0u),  a01 = vld1q_s8(p0->b01 + 16u);
    const int8x16_t a02 = vld1q_s8(p0->b01 + 32u), a03 = vld1q_s8(p0->b01 + 48u);
    const int8x16_t a10 = vld1q_s8(p1->b01 + 0u),  a11 = vld1q_s8(p1->b01 + 16u);
    const int8x16_t a12 = vld1q_s8(p1->b01 + 32u), a13 = vld1q_s8(p1->b01 + 48u);

    int32x4_t s0_lo = vmmlaq_s32(vmmlaq_s32(z32, w0, a00), w1, a01);
    int32x4_t s0_hi = vmmlaq_s32(vmmlaq_s32(z32, w2, a02), w3, a03);
    int32x4_t s1_lo = vmmlaq_s32(vmmlaq_s32(z32, w0, a10), w1, a11);
    int32x4_t s1_hi = vmmlaq_s32(vmmlaq_s32(z32, w2, a12), w3, a13);

    const int32_t sce_arr[4] = { (int32_t)sc0_e, (int32_t)sc0_e, (int32_t)sc1_e, (int32_t)sc1_e };
    const int32_t sco_arr[4] = { (int32_t)sc0_o, (int32_t)sc0_o, (int32_t)sc1_o, (int32_t)sc1_o };
    int32x4_t vsce = vld1q_s32(sce_arr), vsco = vld1q_s32(sco_arr);
    int32x4_t sum0 = vmlaq_s32(vmulq_s32(vsce, s0_lo), vsco, s0_hi);
    int32x4_t sum1 = vmlaq_s32(vmulq_s32(vsce, s1_lo), vsco, s1_hi);

    const float da0_arr[4] = { p0->d0, p0->d1, p0->d0, p0->d1 };
    const float da1_arr[4] = { p1->d0, p1->d1, p1->d0, p1->d1 };
    *f0 = vfmaq_f32(*f0, vcvtq_f32_s32(sum0), vmulq_f32(vd, vld1q_f32(da0_arr)));
    *f1 = vfmaq_f32(*f1, vcvtq_f32_s32(sum1), vmulq_f32(vd, vld1q_f32(da1_arr)));
}

KONT_I8MM_TARGET_I8MM
static inline void kont_i8mm_q6k_smmla_range(const kont_q8_act_block_t *acts,
                                             const kont_q8_act_pair_t *pairs,
                                             uint32_t B,
                                             const uint8_t *w_q6k, uint32_t M, uint32_t K,
                                             uint32_t row_lo, uint32_t row_hi,
                                             const float *residual, float *out) {
    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q6K_SUPERBLOCK_BYTES;
    const uint8x16_t m0f = vdupq_n_u8(0x0Fu);
    const uint8x16_t m03 = vdupq_n_u8(0x03u);
    const int8x16_t  v32 = vdupq_n_s8(32);

    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const kont_q8_act_pair_t *p0 = pairs + (size_t)(b >> 1u) * (size_t)nb;
        const kont_q8_act_pair_t *p1 = pairs + (size_t)((b >> 1u) + 1u) * (size_t)nb;
        uint32_t r = row_lo;
        for (; r + 2u <= row_hi; r += 2u) {
            const uint8_t *wr0 = w_q6k + (size_t)(r + 0u) * row_stride;
            const uint8_t *wr1 = w_q6k + (size_t)(r + 1u) * row_stride;
            float32x4_t f0 = vdupq_n_f32(0.0f), f1 = vdupq_n_f32(0.0f);

            for (uint32_t sb_i = 0u; sb_i < nsb; ++sb_i) {
                const uint8_t *b0 = wr0 + (size_t)sb_i * KONT_Q6K_SUPERBLOCK_BYTES;
                const uint8_t *b1 = wr1 + (size_t)sb_i * KONT_Q6K_SUPERBLOCK_BYTES;
                uint16_t dh0 = 0u, dh1 = 0u;
                memcpy(&dh0, b0 + 208u, 2u);
                memcpy(&dh1, b1 + 208u, 2u);
                const float d0 = kont_i8mm_f16_to_f32(dh0);
                const float d1 = kont_i8mm_f16_to_f32(dh1);
                const float vd_arr[4] = { d0, d0, d1, d1 };
                const float32x4_t vd  = vld1q_f32(vd_arr);
                const int8_t *sc0 = (const int8_t *)(b0 + 192u);
                const int8_t *sc1 = (const int8_t *)(b1 + 192u);

                for (uint32_t half = 0u; half < 2u; ++half) {
                    const uint8_t *ql0 = b0 + (size_t)half * 64u, *qh0 = b0 + 128u + (size_t)half * 32u;
                    const uint8_t *ql1 = b1 + (size_t)half * 64u, *qh1 = b1 + 128u + (size_t)half * 32u;
                    const int8_t  *sh0 = sc0 + (size_t)half * 8u, *sh1 = sc1 + (size_t)half * 8u;
                    const uint32_t bb  = sb_i * 8u + half * 4u;

                    uint8x16_t l0a_0 = vld1q_u8(ql0 + 0u),  l0b_0 = vld1q_u8(ql0 + 16u);
                    uint8x16_t l1a_0 = vld1q_u8(ql0 + 32u), l1b_0 = vld1q_u8(ql0 + 48u);
                    uint8x16_t h0a_0 = vld1q_u8(qh0 + 0u),  h0b_0 = vld1q_u8(qh0 + 16u);

                    uint8x16_t l0a_1 = vld1q_u8(ql1 + 0u),  l0b_1 = vld1q_u8(ql1 + 16u);
                    uint8x16_t l1a_1 = vld1q_u8(ql1 + 32u), l1b_1 = vld1q_u8(ql1 + 48u);
                    uint8x16_t h0a_1 = vld1q_u8(qh1 + 0u),  h0b_1 = vld1q_u8(qh1 + 16u);

                    int8x16_t q1a0 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l0a_0, m0f), vshlq_n_u8(vandq_u8(h0a_0, m03), 4))), v32);
                    int8x16_t q1b0 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l0b_0, m0f), vshlq_n_u8(vandq_u8(h0b_0, m03), 4))), v32);
                    int8x16_t q1a1 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l0a_1, m0f), vshlq_n_u8(vandq_u8(h0a_1, m03), 4))), v32);
                    int8x16_t q1b1 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l0b_1, m0f), vshlq_n_u8(vandq_u8(h0b_1, m03), 4))), v32);
                    kont_q6k_smmla_4b2r_block(&p0[bb + 0u], &p1[bb + 0u], q1a0, q1b0, q1a1, q1b1,
                                              sh0[0], sh0[1], sh1[0], sh1[1], vd, &f0, &f1);

                    int8x16_t q2a0 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l1a_0, m0f), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0a_0, 2), m03), 4))), v32);
                    int8x16_t q2b0 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l1b_0, m0f), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0b_0, 2), m03), 4))), v32);
                    int8x16_t q2a1 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l1a_1, m0f), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0a_1, 2), m03), 4))), v32);
                    int8x16_t q2b1 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vandq_u8(l1b_1, m0f), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0b_1, 2), m03), 4))), v32);
                    kont_q6k_smmla_4b2r_block(&p0[bb + 1u], &p1[bb + 1u], q2a0, q2b0, q2a1, q2b1,
                                              sh0[2], sh0[3], sh1[2], sh1[3], vd, &f0, &f1);

                    int8x16_t q3a0 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l0a_0, 4), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0a_0, 4), m03), 4))), v32);
                    int8x16_t q3b0 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l0b_0, 4), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0b_0, 4), m03), 4))), v32);
                    int8x16_t q3a1 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l0a_1, 4), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0a_1, 4), m03), 4))), v32);
                    int8x16_t q3b1 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l0b_1, 4), vshlq_n_u8(vandq_u8(vshrq_n_u8(h0b_1, 4), m03), 4))), v32);
                    kont_q6k_smmla_4b2r_block(&p0[bb + 2u], &p1[bb + 2u], q3a0, q3b0, q3a1, q3b1,
                                              sh0[4], sh0[5], sh1[4], sh1[5], vd, &f0, &f1);

                    int8x16_t q4a0 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l1a_0, 4), vshlq_n_u8(vshrq_n_u8(h0a_0, 6), 4))), v32);
                    int8x16_t q4b0 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l1b_0, 4), vshlq_n_u8(vshrq_n_u8(h0b_0, 6), 4))), v32);
                    int8x16_t q4a1 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l1a_1, 4), vshlq_n_u8(vshrq_n_u8(h0a_1, 6), 4))), v32);
                    int8x16_t q4b1 = vsubq_s8(vreinterpretq_s8_u8(vorrq_u8(vshrq_n_u8(l1b_1, 4), vshlq_n_u8(vshrq_n_u8(h0b_1, 6), 4))), v32);
                    kont_q6k_smmla_4b2r_block(&p0[bb + 3u], &p1[bb + 3u], q4a0, q4b0, q4a1, q4b1,
                                              sh0[6], sh0[7], sh1[6], sh1[7], vd, &f0, &f1);
                }
            }
            float tmp[4];
            const size_t i00 = kont_i8mm_out_index(b + 0u, r + 0u, M);
            const size_t i10 = kont_i8mm_out_index(b + 1u, r + 0u, M);
            const size_t i01 = kont_i8mm_out_index(b + 0u, r + 1u, M);
            const size_t i11 = kont_i8mm_out_index(b + 1u, r + 1u, M);
            vst1q_f32(tmp, f0);
            out[i00] = residual ? (residual[i00] + tmp[0]) : tmp[0];
            out[i10] = residual ? (residual[i10] + tmp[1]) : tmp[1];
            out[i01] = residual ? (residual[i01] + tmp[2]) : tmp[2];
            out[i11] = residual ? (residual[i11] + tmp[3]) : tmp[3];

            const size_t i20 = kont_i8mm_out_index(b + 2u, r + 0u, M);
            const size_t i30 = kont_i8mm_out_index(b + 3u, r + 0u, M);
            const size_t i21 = kont_i8mm_out_index(b + 2u, r + 1u, M);
            const size_t i31 = kont_i8mm_out_index(b + 3u, r + 1u, M);
            vst1q_f32(tmp, f1);
            out[i20] = residual ? (residual[i20] + tmp[0]) : tmp[0];
            out[i30] = residual ? (residual[i30] + tmp[1]) : tmp[1];
            out[i21] = residual ? (residual[i21] + tmp[2]) : tmp[2];
            out[i31] = residual ? (residual[i31] + tmp[3]) : tmp[3];
        }
        if (r < row_hi) {
            kont_i8mm_q6k_sdot_range(acts + (size_t)b * (size_t)nb, 4u, w_q6k, M, K, r, row_hi,
                                     residual ? (residual + (size_t)b * (size_t)M) : NULL,
                                     out + (size_t)b * (size_t)M);
        }
    }
    if (b < B) {
        kont_i8mm_q6k_sdot_range(acts + (size_t)b * (size_t)nb, B - b, w_q6k, M, K, row_lo, row_hi,
                                 residual ? (residual + (size_t)b * (size_t)M) : NULL,
                                 out + (size_t)b * (size_t)M);
    }
}

#endif /* KONT_I8MM_ARCH_ARM64 */

/* Exported stateless C Mechanism entrypoint (`csrc/core/substrate_q6k_ops.c`). */
int32_t kont_substrate_gemm_q6k_i8mm_prepacked_range(const kont_q8_act_block_t *acts,
                                                     const kont_q8_act_pair_t *pairs,
                                                     uint32_t B,
                                                     const uint8_t *w_q6k,
                                                     uint32_t M, uint32_t K,
                                                     uint32_t row_lo, uint32_t row_hi,
                                                     uint32_t mode,
                                                     const float *residual,
                                                     float *out);

#endif /* !__CPROVER__ */

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_I8MM_Q6K_H */
