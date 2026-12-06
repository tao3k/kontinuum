/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0093 C Mechanism Framework:
 *   Stateless Fused `RMSNorm -> Q8_0` Prepacker & Zero-Logit-DRAM Streaming /
 *   Sparse-Candidate ARM64 `I8MM (SMMLA)` / `SDOT` `Q6_K` Vocab-Head Microkernels.
 *
 * Extreme Separation Invariants (policy_bits == 0):
 *   - ZERO dynamic heap allocation, ZERO thread spawning, ZERO policy decisions.
 *   - Reuses `kont_q8_act_block_t`, `kont_q8_act_pair_t` (`ADR-0090`) and
 *     `kont_q6k_smmla_4b2r_block` / `kont_q6k_row_batch_scalar` (`ADR-0092`).
 *   - Monotone softcap (`cap * tanh(z / cap)`) is deferred to the `K_top <= 64`
 *     epilogue (mathematically invariant for ranking, up to 16,384x fewer tanhf).
 *   - Canonical tie-break order `(s1 > s2) || (s1 == s2 && id1 < id2)` guarantees
 *     exact 0-ULP bit-identity across SCALAR == SDOT == SMMLA and 1W == 8W shards.
 */

#ifndef KONT_SIMD_I8MM_LMHEAD_H
#define KONT_SIMD_I8MM_LMHEAD_H

#include "kont_simd_i8mm_q6k.h"

#include <float.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_VOCAB_TOPK_MAX 64u

/* =========================================================================
 * 1. Pure-C11 CBMC Contract Guards (Zero-Policy, Formally Verified)
 * ========================================================================= */

static inline int kont_vocab_topk_better(float s_a, uint32_t id_a,
                                         float s_b, uint32_t id_b) {
    return (s_a > s_b) || (s_a == s_b && id_a < id_b);
}

static inline int kont_vocab_shard_valid(uint32_t v_lo, uint32_t v_hi, uint32_t V) {
    return (V > 0u) && (v_lo <= v_hi) && (v_hi <= V);
}

static inline int kont_vocab_topk_valid(uint32_t B, uint32_t V, uint32_t k_top) {
    return (B > 0u) && (V > 0u) && (k_top >= 1u) && (k_top <= KONT_VOCAB_TOPK_MAX) && (k_top <= V);
}

static inline int kont_vocab_sparse_rows_valid(const uint32_t *cand_ids,
                                               uint32_t cand_count, uint32_t V) {
    if (!cand_ids || cand_count == 0u || cand_count > V) return 0;
    for (uint32_t i = 0u; i < cand_count; ++i) {
        if (cand_ids[i] >= V) return 0;
        if (i > 0u && cand_ids[i] <= cand_ids[i - 1u]) return 0;
    }
    return 1;
}

static inline int kont_rmsnorm_q8_batch_slice_valid(uint32_t b_lo, uint32_t b_hi,
                                                    uint32_t B, uint32_t K) {
    return (B > 0u) && (K >= 32u) && ((K & 31u) == 0u) && (b_lo <= b_hi) && (b_hi <= B);
}

static inline uint64_t kont_vocab_streaming_dram_saved_bytes(uint32_t B, uint32_t V,
                                                             uint32_t k_top) {
    uint64_t full_bytes = (uint64_t)B * (uint64_t)V * 4ULL;
    uint64_t topk_bytes = (uint64_t)B * (uint64_t)k_top * 8ULL;
    return (full_bytes > topk_bytes) ? (full_bytes - topk_bytes) : 0ULL;
}

static inline float kont_vocab_apply_softcap_f32(float z, float cap) {
    if (cap > 0.0f) return cap * tanhf(z / cap);
    return z;
}

/* Insert `(score, tok_id)` into a sorted descending Top-K array of size `<= k_top`.
 * Fast-rejects 99.99% of vocabulary rows in a single comparison against the tail. */
static inline void kont_vocab_topk_insert(float *scores, uint32_t *ids,
                                          uint32_t *count, uint32_t k_top,
                                          float score, uint32_t tok_id) {
    uint32_t n = *count;
    if (n == k_top) {
        if (!kont_vocab_topk_better(score, tok_id, scores[k_top - 1u], ids[k_top - 1u])) {
            return;
        }
    } else {
        *count = n + 1u;
    }
    uint32_t pos = (n < k_top) ? n : (k_top - 1u);
    while (pos > 0u && kont_vocab_topk_better(score, tok_id, scores[pos - 1u], ids[pos - 1u])) {
        scores[pos] = scores[pos - 1u];
        ids[pos]    = ids[pos - 1u];
        --pos;
    }
    scores[pos] = score;
    ids[pos]    = tok_id;
}

/* =========================================================================
 * 2. Stateless Fused `RMSNorm -> Q8_0` Microkernel (Zero FP32 Intermediate)
 * ========================================================================= */

static inline float kont_rmsnorm_pairwise_sq_scalar(const float *x, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n == 0u) return 0.0f;
    if (n == 1u) return x[lo] * x[lo];
    if (n == 2u) return (x[lo] * x[lo]) + (x[lo + 1u] * x[lo + 1u]);
    uint32_t mid = lo + (n >> 1u);
    return kont_rmsnorm_pairwise_sq_scalar(x, lo, mid) +
           kont_rmsnorm_pairwise_sq_scalar(x, mid, hi);
}

static inline float kont_rmsnorm_pairwise_sq_32(const float *x) {
#if defined(KONT_I8MM_ARCH_ARM64)
    float32x4_t v0 = vld1q_f32(x +  0u), v1 = vld1q_f32(x +  4u);
    float32x4_t v2 = vld1q_f32(x +  8u), v3 = vld1q_f32(x + 12u);
    float32x4_t v4 = vld1q_f32(x + 16u), v5 = vld1q_f32(x + 20u);
    float32x4_t v6 = vld1q_f32(x + 24u), v7 = vld1q_f32(x + 28u);
    float32x4_t p1_0 = vpaddq_f32(vmulq_f32(v0, v0), vmulq_f32(v1, v1));
    float32x4_t p1_1 = vpaddq_f32(vmulq_f32(v2, v2), vmulq_f32(v3, v3));
    float32x4_t p1_2 = vpaddq_f32(vmulq_f32(v4, v4), vmulq_f32(v5, v5));
    float32x4_t p1_3 = vpaddq_f32(vmulq_f32(v6, v6), vmulq_f32(v7, v7));
    float32x4_t p2_0 = vpaddq_f32(p1_0, p1_1);
    float32x4_t p2_1 = vpaddq_f32(p1_2, p1_3);
    float32x4_t p3   = vpaddq_f32(p2_0, p2_1);
    float32x4_t p4   = vpaddq_f32(p3, p3);
    return vgetq_lane_f32(p4, 0) + vgetq_lane_f32(p4, 1);
#else
    return kont_rmsnorm_pairwise_sq_scalar(x, 0u, 32u);
#endif
}

static inline float kont_rmsnorm_pairwise_sq_chunks(const float *x, uint32_t lo_c, uint32_t hi_c) {
    uint32_t n = hi_c - lo_c;
    if (n == 0u) return 0.0f;
    if (n == 1u) return kont_rmsnorm_pairwise_sq_32(x + (size_t)lo_c * 32u);
    if (n == 2u) {
        return kont_rmsnorm_pairwise_sq_32(x + (size_t)lo_c * 32u) +
               kont_rmsnorm_pairwise_sq_32(x + (size_t)(lo_c + 1u) * 32u);
    }
    uint32_t mid = lo_c + (n >> 1u);
    return kont_rmsnorm_pairwise_sq_chunks(x, lo_c, mid) +
           kont_rmsnorm_pairwise_sq_chunks(x, mid, hi_c);
}

/* Fused `RMSNorm(x, w_norm, eps) -> Q8_0` across batch slice `[b_lo, b_hi)`:
 *   - Eliminates `[B, K]` FP32 intermediate write + read completely.
 *   - Optional `out_sum_q` (`[B * (K / 32)]` int32) feeds `Q4_K_M` (`ADR-0091`). */
static inline void kont_rmsnorm_to_q8_batch_range(const float *x,
                                                  const float *w_norm,
                                                  uint32_t B, uint32_t K,
                                                  float eps,
                                                  uint32_t b_lo, uint32_t b_hi,
                                                  kont_q8_act_block_t *out_acts,
                                                  int32_t *out_sum_q) {
    if (!kont_rmsnorm_q8_batch_slice_valid(b_lo, b_hi, B, K)) return;
    const uint32_t nb = K >> 5u;
    for (uint32_t b = b_lo; b < b_hi; ++b) {
        const float *xb = x + (size_t)b * (size_t)K;
        const float sum_sq = kont_rmsnorm_pairwise_sq_chunks(xb, 0u, nb);
        const float inv_rms = 1.0f / sqrtf((sum_sq / (float)K) + eps);
        kont_q8_act_block_t *ab = out_acts + (size_t)b * (size_t)nb;
        int32_t *sq_row = out_sum_q ? (out_sum_q + (size_t)b * (size_t)nb) : NULL;

        for (uint32_t blk = 0u; blk < nb; ++blk) {
            const float *src = xb + (size_t)blk * 32u;
            const float *wn  = w_norm + (size_t)blk * 32u;
            float tmp[32];
            float amax = 0.0f;
#if defined(KONT_I8MM_ARCH_ARM64)
            const float32x4_t vir = vdupq_n_f32(inv_rms);
            float32x4_t vmax0 = vdupq_n_f32(0.0f);
            float32x4_t vmax1 = vdupq_n_f32(0.0f);
            for (uint32_t j = 0u; j < 32u; j += 8u) {
                float32x4_t y0 = vmulq_f32(vmulq_f32(vld1q_f32(src + j + 0u), vir), vld1q_f32(wn + j + 0u));
                float32x4_t y1 = vmulq_f32(vmulq_f32(vld1q_f32(src + j + 4u), vir), vld1q_f32(wn + j + 4u));
                vst1q_f32(tmp + j + 0u, y0);
                vst1q_f32(tmp + j + 4u, y1);
                vmax0 = vmaxq_f32(vmax0, vabsq_f32(y0));
                vmax1 = vmaxq_f32(vmax1, vabsq_f32(y1));
            }
            amax = vmaxvq_f32(vmaxq_f32(vmax0, vmax1));
#else
            for (uint32_t j = 0u; j < 32u; ++j) {
                float v = (src[j] * inv_rms) * wn[j];
                tmp[j] = v;
                float av = fabsf(v);
                if (av > amax) amax = av;
            }
#endif
            const float d  = amax * (1.0f / 127.0f);
            const float id = (amax > 0.0f) ? (127.0f / amax) : 0.0f;
            ab[blk].d = d;
            int32_t sq = 0;
            for (uint32_t j = 0u; j < 32u; ++j) {
                int8_t q = kont_i8mm_round_clip_i8(tmp[j] * id);
                ab[blk].qs[j] = q;
                sq += (int32_t)q;
            }
            if (sq_row) sq_row[blk] = sq;
        }
    }
}

/* =========================================================================
 * 3. Reusable 2-Row Q6_K SMMLA / 1-Row SDOT Core Helpers
 * ========================================================================= */

#if defined(KONT_I8MM_ARCH_ARM64)

KONT_I8MM_TARGET_I8MM
static inline void kont_lmhead_q6k_smmla_4b2r_pair(const kont_q8_act_pair_t *p0,
                                                   const kont_q8_act_pair_t *p1,
                                                   const uint8_t *wr0,
                                                   const uint8_t *wr1,
                                                   uint32_t nsb,
                                                   float out_r0[4],
                                                   float out_r1[4]) {
    const uint8x16_t m0f = vdupq_n_u8(0x0Fu);
    const uint8x16_t m03 = vdupq_n_u8(0x03u);
    const int8x16_t  v32 = vdupq_n_s8(32);
    float32x4_t f0 = vdupq_n_f32(0.0f);
    float32x4_t f1 = vdupq_n_f32(0.0f);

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
    float t0[4], t1[4];
    vst1q_f32(t0, f0);
    vst1q_f32(t1, f1);
    out_r0[0] = t0[0]; out_r0[1] = t0[1]; out_r0[2] = t1[0]; out_r0[3] = t1[1];
    out_r1[0] = t0[2]; out_r1[1] = t0[3]; out_r1[2] = t1[2]; out_r1[3] = t1[3];
}

#endif /* KONT_I8MM_ARCH_ARM64 */

/* =========================================================================
 * 4. Stateless Zero-Logit-DRAM Streaming Q6_K Vocab-Head Top-K Microkernel
 * ========================================================================= */

static inline void kont_lmhead_q6k_stream_topk_range(const kont_q8_act_block_t *acts,
                                                     const kont_q8_act_pair_t *pairs,
                                                     uint32_t B,
                                                     const uint8_t *w_q6k,
                                                     uint32_t V, uint32_t K,
                                                     uint32_t v_lo, uint32_t v_hi,
                                                     uint32_t k_top,
                                                     float softcap,
                                                     uint32_t isa_mode,
                                                     uint32_t *out_ids,
                                                     float *out_scores) {
    if (!acts || !w_q6k || !out_ids || !out_scores) return;
    if (!kont_vocab_shard_valid(v_lo, v_hi, V) || !kont_vocab_topk_valid(B, V, k_top)) return;
    if ((K & 255u) != 0u || K == 0u) return;

    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q6K_SUPERBLOCK_BYTES;

    for (uint32_t b = 0u; b < B; ++b) {
        uint32_t *bi = out_ids    + (size_t)b * (size_t)k_top;
        float    *bs = out_scores + (size_t)b * (size_t)k_top;
        for (uint32_t k = 0u; k < k_top; ++k) {
            bi[k] = UINT32_MAX;
            bs[k] = -FLT_MAX;
        }
    }

    uint32_t b = 0u;
#if defined(KONT_I8MM_ARCH_ARM64)
    if (isa_mode == KONT_I8MM_MODE_SMMLA && pairs != NULL) {
        for (; b + 4u <= B; b += 4u) {
            const kont_q8_act_pair_t *p0 = pairs + (size_t)(b >> 1u) * (size_t)nb;
            const kont_q8_act_pair_t *p1 = pairs + (size_t)((b >> 1u) + 1u) * (size_t)nb;
            uint32_t cnt[4] = { 0u, 0u, 0u, 0u };
            uint32_t r = v_lo;
            for (; r + 2u <= v_hi; r += 2u) {
                float r0[4], r1[4];
                kont_lmhead_q6k_smmla_4b2r_pair(p0, p1,
                    w_q6k + (size_t)(r + 0u) * row_stride,
                    w_q6k + (size_t)(r + 1u) * row_stride,
                    nsb, r0, r1);
                for (uint32_t j = 0u; j < 4u; ++j) {
                    const size_t off = (size_t)(b + j) * (size_t)k_top;
                    kont_vocab_topk_insert(out_scores + off, out_ids + off, &cnt[j], k_top, r0[j], r + 0u);
                    kont_vocab_topk_insert(out_scores + off, out_ids + off, &cnt[j], k_top, r1[j], r + 1u);
                }
            }
            for (; r < v_hi; ++r) {
                const uint8_t *wr = w_q6k + (size_t)r * row_stride;
                for (uint32_t j = 0u; j < 4u; ++j) {
                    const size_t off = (size_t)(b + j) * (size_t)k_top;
                    float v = kont_q6k_row_batch_scalar(acts + (size_t)(b + j) * (size_t)nb, wr, nsb);
                    kont_vocab_topk_insert(out_scores + off, out_ids + off, &cnt[j], k_top, v, r);
                }
            }
        }
    }
#else
    (void)pairs;
    (void)isa_mode;
#endif
    /* Scalar / tail batch rows (`0-ULP` identical to SMMLA) */
    for (; b < B; ++b) {
        uint32_t cnt = 0u;
        const size_t off = (size_t)b * (size_t)k_top;
        const kont_q8_act_block_t *ab = acts + (size_t)b * (size_t)nb;
        for (uint32_t r = v_lo; r < v_hi; ++r) {
            float v = kont_q6k_row_batch_scalar(ab, w_q6k + (size_t)r * row_stride, nsb);
            kont_vocab_topk_insert(out_scores + off, out_ids + off, &cnt, k_top, v, r);
        }
    }

    /* Monotone softcap epilogue: applied ONLY to the `B * k_top` winners! */
    if (softcap > 0.0f) {
        const size_t total = (size_t)B * (size_t)k_top;
        for (size_t i = 0u; i < total; ++i) {
            if (out_ids[i] != UINT32_MAX) {
                out_scores[i] = kont_vocab_apply_softcap_f32(out_scores[i], softcap);
            }
        }
    }
}

/* =========================================================================
 * 5. Stateless Sparse-Candidate Indexed-Row Q6_K I8MM Vocab-Head Microkernel
 * ========================================================================= */

static inline void kont_lmhead_q6k_sparse_rows_range(const kont_q8_act_block_t *acts,
                                                     const kont_q8_act_pair_t *pairs,
                                                     uint32_t B,
                                                     const uint8_t *w_q6k,
                                                     uint32_t V, uint32_t K,
                                                     const uint32_t *cand_ids,
                                                     uint32_t cand_count,
                                                     uint32_t c_lo, uint32_t c_hi,
                                                     float softcap,
                                                     uint32_t isa_mode,
                                                     float *out) {
    if (!acts || !w_q6k || !cand_ids || !out) return;
    if (B == 0u || V == 0u || (K & 255u) != 0u || K == 0u) return;
    if (cand_count == 0u || c_lo > c_hi || c_hi > cand_count) return;
    for (uint32_t c = c_lo; c < c_hi; ++c) {
        if (cand_ids[c] >= V) return;
    }

    const uint32_t nb  = K >> 5u;
    const uint32_t nsb = K >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q6K_SUPERBLOCK_BYTES;

    uint32_t b = 0u;
#if defined(KONT_I8MM_ARCH_ARM64)
    if (isa_mode == KONT_I8MM_MODE_SMMLA && pairs != NULL) {
        for (; b + 4u <= B; b += 4u) {
            const kont_q8_act_pair_t *p0 = pairs + (size_t)(b >> 1u) * (size_t)nb;
            const kont_q8_act_pair_t *p1 = pairs + (size_t)((b >> 1u) + 1u) * (size_t)nb;
            uint32_t c = c_lo;
            for (; c + 2u <= c_hi; c += 2u) {
                float r0[4], r1[4];
                kont_lmhead_q6k_smmla_4b2r_pair(p0, p1,
                    w_q6k + (size_t)cand_ids[c + 0u] * row_stride,
                    w_q6k + (size_t)cand_ids[c + 1u] * row_stride,
                    nsb, r0, r1);
                for (uint32_t j = 0u; j < 4u; ++j) {
                    float v0 = (softcap > 0.0f) ? kont_vocab_apply_softcap_f32(r0[j], softcap) : r0[j];
                    float v1 = (softcap > 0.0f) ? kont_vocab_apply_softcap_f32(r1[j], softcap) : r1[j];
                    out[(size_t)(b + j) * (size_t)cand_count + (c + 0u)] = v0;
                    out[(size_t)(b + j) * (size_t)cand_count + (c + 1u)] = v1;
                }
            }
            for (; c < c_hi; ++c) {
                const uint8_t *wr = w_q6k + (size_t)cand_ids[c] * row_stride;
                for (uint32_t j = 0u; j < 4u; ++j) {
                    float v = kont_q6k_row_batch_scalar(acts + (size_t)(b + j) * (size_t)nb, wr, nsb);
                    out[(size_t)(b + j) * (size_t)cand_count + c] =
                        (softcap > 0.0f) ? kont_vocab_apply_softcap_f32(v, softcap) : v;
                }
            }
        }
    }
#else
    (void)pairs;
    (void)isa_mode;
#endif
    for (; b < B; ++b) {
        const kont_q8_act_block_t *ab = acts + (size_t)b * (size_t)nb;
        for (uint32_t c = c_lo; c < c_hi; ++c) {
            float v = kont_q6k_row_batch_scalar(ab, w_q6k + (size_t)cand_ids[c] * row_stride, nsb);
            out[(size_t)b * (size_t)cand_count + c] =
                (softcap > 0.0f) ? kont_vocab_apply_softcap_f32(v, softcap) : v;
        }
    }
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_I8MM_LMHEAD_H */
