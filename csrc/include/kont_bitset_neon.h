/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ARM64 NEON 16-Wide Exact Bitset Argmax & 512-Bit Bitset Primitives
 * (`csrc/include/kont_bitset_neon.h`, ADR-0083).
 *
 * Guarantees bit-exact 0-ULP equivalence with scalar `arena_bitset.c`:
 *   - Non-finite (`NaN`, `+Inf`, `-Inf`) logits are strictly excluded via
 *     `vcltq_f32(vabsq_f32(v), v_inf)` (2 NEON instructions per 4 lanes).
 *   - Equal finite logits strictly break ties in favor of the LOWEST token index.
 *   - Full-word (`mask == ~0ULL`) masked argmax executes 64 tokens via 4 x 16-wide
 *     NEON chunks instead of 64 dependent `ctzll` bit-peel iterations.
 *   - Early-exit `has_any` and single-pass fused `intersect_nonempty` eliminate
 *     redundant 32 KiB scans on Gemma-4 (`V=262,144`) & Qwen4 (`V=151,665`).
 */

#ifndef KONT_BITSET_NEON_H
#define KONT_BITSET_NEON_H

#include <math.h>
#include <stdint.h>

#if !defined(KONT_FORCE_SCALAR_SIMD) && (defined(__aarch64__) || defined(_M_ARM64))
#define KONT_BITSET_HAS_NEON 1
#include <arm_neon.h>
#endif

static inline void kont_bitset_intersect_words(uint64_t *dst, const uint64_t *a,
                                               const uint64_t *b, uint32_t n_words) {
    uint32_t i = 0u;
#if defined(KONT_BITSET_HAS_NEON)
    for (; i + 8u <= n_words; i += 8u) {
        uint64x2_t r0 = vandq_u64(vld1q_u64(a + i + 0u), vld1q_u64(b + i + 0u));
        uint64x2_t r1 = vandq_u64(vld1q_u64(a + i + 2u), vld1q_u64(b + i + 2u));
        uint64x2_t r2 = vandq_u64(vld1q_u64(a + i + 4u), vld1q_u64(b + i + 4u));
        uint64x2_t r3 = vandq_u64(vld1q_u64(a + i + 6u), vld1q_u64(b + i + 6u));
        vst1q_u64(dst + i + 0u, r0);
        vst1q_u64(dst + i + 2u, r1);
        vst1q_u64(dst + i + 4u, r2);
        vst1q_u64(dst + i + 6u, r3);
    }
#endif
    for (; i < n_words; ++i) {
        dst[i] = a[i] & b[i];
    }
}

static inline int32_t kont_bitset_intersect_nonempty_words(uint64_t *dst, const uint64_t *a,
                                                           const uint64_t *b, uint32_t n_words) {
    uint32_t i = 0u;
    uint64_t acc = 0ULL;
#if defined(KONT_BITSET_HAS_NEON)
    uint64x2_t vacc0 = vdupq_n_u64(0ULL);
    uint64x2_t vacc1 = vdupq_n_u64(0ULL);
    for (; i + 8u <= n_words; i += 8u) {
        uint64x2_t r0 = vandq_u64(vld1q_u64(a + i + 0u), vld1q_u64(b + i + 0u));
        uint64x2_t r1 = vandq_u64(vld1q_u64(a + i + 2u), vld1q_u64(b + i + 2u));
        uint64x2_t r2 = vandq_u64(vld1q_u64(a + i + 4u), vld1q_u64(b + i + 4u));
        uint64x2_t r3 = vandq_u64(vld1q_u64(a + i + 6u), vld1q_u64(b + i + 6u));
        vst1q_u64(dst + i + 0u, r0);
        vst1q_u64(dst + i + 2u, r1);
        vst1q_u64(dst + i + 4u, r2);
        vst1q_u64(dst + i + 6u, r3);
        vacc0 = vorrq_u64(vacc0, vorrq_u64(r0, r1));
        vacc1 = vorrq_u64(vacc1, vorrq_u64(r2, r3));
    }
    uint64x2_t vor = vorrq_u64(vacc0, vacc1);
    acc |= vgetq_lane_u64(vor, 0) | vgetq_lane_u64(vor, 1);
#endif
    for (; i < n_words; ++i) {
        uint64_t v = a[i] & b[i];
        dst[i] = v;
        acc |= v;
    }
    return (acc != 0ULL) ? 1 : 0;
}

static inline int32_t kont_bitset_has_any_words(const uint64_t *words, uint32_t n_words) {
    uint32_t i = 0u;
#if defined(KONT_BITSET_HAS_NEON)
    for (; i + 8u <= n_words; i += 8u) {
        uint64x2_t v01 = vorrq_u64(vld1q_u64(words + i + 0u), vld1q_u64(words + i + 2u));
        uint64x2_t v23 = vorrq_u64(vld1q_u64(words + i + 4u), vld1q_u64(words + i + 6u));
        uint32x4_t v = vreinterpretq_u32_u64(vorrq_u64(v01, v23));
        if (vmaxvq_u32(v) != 0u) return 1;
    }
#endif
    for (; i < n_words; ++i) {
        if (words[i] != 0ULL) return 1;
    }
    return 0;
}

static inline uint32_t kont_bitset_popcount_words(const uint64_t *words, uint32_t n_words) {
    uint32_t i = 0u;
    uint32_t total = 0u;
#if defined(KONT_BITSET_HAS_NEON)
    uint64x2_t sum64 = vdupq_n_u64(0ULL);
    for (; i + 8u <= n_words; i += 8u) {
        uint8x16_t c0 = vcntq_u8(vreinterpretq_u8_u64(vld1q_u64(words + i + 0u)));
        uint8x16_t c1 = vcntq_u8(vreinterpretq_u8_u64(vld1q_u64(words + i + 2u)));
        uint8x16_t c2 = vcntq_u8(vreinterpretq_u8_u64(vld1q_u64(words + i + 4u)));
        uint8x16_t c3 = vcntq_u8(vreinterpretq_u8_u64(vld1q_u64(words + i + 6u)));
        uint16x8_t p01 = vaddq_u16(vpaddlq_u8(c0), vpaddlq_u8(c1));
        uint16x8_t p23 = vaddq_u16(vpaddlq_u8(c2), vpaddlq_u8(c3));
        sum64 = vpadalq_u32(sum64, vpaddlq_u16(vaddq_u16(p01, p23)));
    }
    total = (uint32_t)(vgetq_lane_u64(sum64, 0) + vgetq_lane_u64(sum64, 1));
#endif
    for (; i < n_words; ++i) {
        total += (uint32_t)__builtin_popcountll(words[i]);
    }
    return total;
}

#if defined(KONT_BITSET_HAS_NEON)

#define KONT_NEON_ARGMAX_UPDATE4(bv, bi, idx_v, ptr, vinf)                     \
    do {                                                                       \
        float32x4_t lv_  = vld1q_f32((ptr));                                   \
        uint32x4_t  fin_ = vcltq_f32(vabsq_f32(lv_), (vinf));                  \
        uint32x4_t  gt_  = vcgtq_f32(lv_, (bv));                               \
        uint32x4_t  sel_ = vandq_u32(fin_, gt_);                               \
        (bv) = vbslq_f32(sel_, lv_, (bv));                                     \
        (bi) = vbslq_u32(sel_, (idx_v), (bi));                                 \
    } while (0)

static inline void kont_neon_argmax_reduce16(float32x4_t bv0, uint32x4_t bi0,
                                             float32x4_t bv1, uint32x4_t bi1,
                                             float32x4_t bv2, uint32x4_t bi2,
                                             float32x4_t bv3, uint32x4_t bi3,
                                             int32_t *best_tok, float *best_val) {
    float    vals[16];
    uint32_t idxs[16];
    vst1q_f32(vals +  0u, bv0); vst1q_u32(idxs +  0u, bi0);
    vst1q_f32(vals +  4u, bv1); vst1q_u32(idxs +  4u, bi1);
    vst1q_f32(vals +  8u, bv2); vst1q_u32(idxs +  8u, bi2);
    vst1q_f32(vals + 12u, bv3); vst1q_u32(idxs + 12u, bi3);
    int32_t bt = *best_tok;
    float   bv = *best_val;
    for (uint32_t k = 0u; k < 16u; ++k) {
        uint32_t idx = idxs[k];
        if (idx == UINT32_MAX) continue;
        float lv = vals[k];
        if (bt < 0 || lv > bv || (lv == bv && (int32_t)idx < bt)) {
            bv = lv;
            bt = (int32_t)idx;
        }
    }
    *best_tok = bt;
    *best_val = bv;
}

static inline int32_t kont_neon_argmax_unmasked_f32(const float *logits, uint32_t vocab_size) {
    const float32x4_t vinf = vdupq_n_f32((float)INFINITY);
    const float32x4_t vninf = vdupq_n_f32(-(float)INFINITY);
    const uint32x4_t  vstep = vdupq_n_u32(16u);
    const uint32_t    init0[4] = { 0u,  1u,  2u,  3u };
    const uint32_t    init1[4] = { 4u,  5u,  6u,  7u };
    const uint32_t    init2[4] = { 8u,  9u, 10u, 11u };
    const uint32_t    init3[4] = { 12u, 13u, 14u, 15u };

    float32x4_t bv0 = vninf, bv1 = vninf, bv2 = vninf, bv3 = vninf;
    uint32x4_t  bi0 = vdupq_n_u32(UINT32_MAX), bi1 = vdupq_n_u32(UINT32_MAX);
    uint32x4_t  bi2 = vdupq_n_u32(UINT32_MAX), bi3 = vdupq_n_u32(UINT32_MAX);
    uint32x4_t  i0 = vld1q_u32(init0), i1 = vld1q_u32(init1);
    uint32x4_t  i2 = vld1q_u32(init2), i3 = vld1q_u32(init3);

    uint32_t v = 0u;
    for (; v + 16u <= vocab_size; v += 16u) {
        KONT_NEON_ARGMAX_UPDATE4(bv0, bi0, i0, logits + v +  0u, vinf);
        KONT_NEON_ARGMAX_UPDATE4(bv1, bi1, i1, logits + v +  4u, vinf);
        KONT_NEON_ARGMAX_UPDATE4(bv2, bi2, i2, logits + v +  8u, vinf);
        KONT_NEON_ARGMAX_UPDATE4(bv3, bi3, i3, logits + v + 12u, vinf);
        i0 = vaddq_u32(i0, vstep);
        i1 = vaddq_u32(i1, vstep);
        i2 = vaddq_u32(i2, vstep);
        i3 = vaddq_u32(i3, vstep);
    }

    int32_t best_tok = -1;
    float   best_val = 0.0f;
    kont_neon_argmax_reduce16(bv0, bi0, bv1, bi1, bv2, bi2, bv3, bi3, &best_tok, &best_val);
    for (; v < vocab_size; ++v) {
        float lv = logits[v];
        if (!isfinite(lv)) continue;
        if (best_tok < 0 || lv > best_val) {
            best_val = lv;
            best_tok = (int32_t)v;
        }
    }
    return best_tok;
}

static inline void kont_neon_argmax_full_word64_acc(const float *logits, uint32_t base,
                                                    float32x4_t *bv0, uint32x4_t *bi0,
                                                    float32x4_t *bv1, uint32x4_t *bi1,
                                                    float32x4_t *bv2, uint32x4_t *bi2,
                                                    float32x4_t *bv3, uint32x4_t *bi3) {
    const float32x4_t vinf = vdupq_n_f32((float)INFINITY);
    const uint32x4_t  vbase = vdupq_n_u32(base);
    const uint32x4_t  vstep = vdupq_n_u32(16u);
    const uint32_t    init0[4] = { 0u,  1u,  2u,  3u };
    const uint32_t    init1[4] = { 4u,  5u,  6u,  7u };
    const uint32_t    init2[4] = { 8u,  9u, 10u, 11u };
    const uint32_t    init3[4] = { 12u, 13u, 14u, 15u };

    uint32x4_t i0 = vaddq_u32(vbase, vld1q_u32(init0));
    uint32x4_t i1 = vaddq_u32(vbase, vld1q_u32(init1));
    uint32x4_t i2 = vaddq_u32(vbase, vld1q_u32(init2));
    uint32x4_t i3 = vaddq_u32(vbase, vld1q_u32(init3));

    for (uint32_t off = 0u; off < 64u; off += 16u) {
        KONT_NEON_ARGMAX_UPDATE4(*bv0, *bi0, i0, logits + base + off +  0u, vinf);
        KONT_NEON_ARGMAX_UPDATE4(*bv1, *bi1, i1, logits + base + off +  4u, vinf);
        KONT_NEON_ARGMAX_UPDATE4(*bv2, *bi2, i2, logits + base + off +  8u, vinf);
        KONT_NEON_ARGMAX_UPDATE4(*bv3, *bi3, i3, logits + base + off + 12u, vinf);
        i0 = vaddq_u32(i0, vstep);
        i1 = vaddq_u32(i1, vstep);
        i2 = vaddq_u32(i2, vstep);
        i3 = vaddq_u32(i3, vstep);
    }
}

#endif /* KONT_BITSET_HAS_NEON */

#endif /* KONT_BITSET_NEON_H */
