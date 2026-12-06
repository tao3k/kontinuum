/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 + ARM64 NEON Implementation of Dual-Tier Cold-Expert Codec
 * (`Q4_0 <-> Q2_0_EMMU`, `REQ-EMMU-22`).
 *
 * Exact GGML `Q4_0` block layout (`18 bytes / 32 weights`):
 *   - bytes [0..1]   : IEEE-754 binary16 scale `d`
 *   - bytes [2..17]  : 16 bytes where byte `j` (`0..15`) packs:
 *                        low  nibble -> weight `j`      (`w = (int)(lo) - 8`)
 *                        high nibble -> weight `j + 16` (`w = (int)(hi) - 8`)
 *
 * Exact `Q2_0_EMMU` block layout (`10 bytes / 32 weights`, `1.80x` smaller):
 *   - bytes [0..1]   : IEEE-754 binary16 scale `d_q2 = d_q4 * (abs_max / 3.0f)`
 *   - bytes [2..5]   : 4 bytes packing weights `0..15`  (4 x 2-bit symbols/byte)
 *   - bytes [6..9]   : 4 bytes packing weights `16..31` (4 x 2-bit symbols/byte)
 */

#include "kont_emmu_q2_codec.h"

#include <math.h>
#include <string.h>

#if defined(__aarch64__)
#include <arm_neon.h>
#endif

static inline float emmu_fp16_to_f32(uint16_t h) {
#if defined(__aarch64__) && defined(__ARM_FP16_FORMAT_IEEE)
    __fp16 f16;
    memcpy(&f16, &h, sizeof(f16));
    return (float)f16;
#else
    uint32_t sign = ((uint32_t)(h & 0x8000u)) << 16u;
    uint32_t exp  = (h >> 10u) & 0x1Fu;
    uint32_t mant = h & 0x03FFu;
    uint32_t bits;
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
    float out;
    memcpy(&out, &bits, sizeof(out));
    return out;
#endif
}

static inline uint16_t emmu_f32_to_fp16(float f) {
#if defined(__aarch64__) && defined(__ARM_FP16_FORMAT_IEEE)
    __fp16 f16 = (__fp16)f;
    uint16_t h;
    memcpy(&h, &f16, sizeof(h));
    return h;
#else
    uint32_t bits;
    memcpy(&bits, &f, sizeof(bits));
    uint32_t sign = (bits >> 16u) & 0x8000u;
    int32_t  exp  = (int32_t)((bits >> 23u) & 0xFFu) - 127 + 15;
    uint32_t mant = bits & 0x007FFFFFu;
    if (exp <= 0) return (uint16_t)sign;
    if (exp >= 31) return (uint16_t)(sign | 0x7C00u);
    return (uint16_t)(sign | ((uint32_t)exp << 10u) | (mant >> 13u));
#endif
}

int kont_emmu_q4_0_to_q2_0_neon(const uint8_t *src_q4,
                                uint8_t *dst_q2,
                                uint64_t n_blocks) {
    if ((!src_q4 || !dst_q2) && n_blocks > 0u) return -1;

#if defined(__aarch64__)
    const uint8x16_t vmask_lo = vdupq_n_u8(0x0Fu);
    const int8x16_t  v8       = vdupq_n_s8(8);
    const int8x16_t  vzero    = vdupq_n_s8(0);
    const uint8x16_t vthree   = vdupq_n_u8(3u);
    const uint8x16_t vtwo     = vdupq_n_u8(2u);
    const uint8x16_t vone     = vdupq_n_u8(1u);
    const uint8x16_t vuzero   = vdupq_n_u8(0u);
#endif

    for (uint64_t b = 0u; b < n_blocks; b++) {
        const uint8_t *sb = src_q4 + b * KONT_EMMU_Q4_0_BLOCK_BYTES;
        uint8_t *db       = dst_q2 + b * KONT_EMMU_Q2_0_BLOCK_BYTES;

        uint16_t d_q4_h;
        memcpy(&d_q4_h, sb, 2u);
        float d_q4 = emmu_fp16_to_f32(d_q4_h);

#if defined(__aarch64__)
        uint8x16_t raw = vld1q_u8(sb + 2u);
        int8x16_t w_lo = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(raw, vmask_lo)), v8);
        int8x16_t w_hi = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(raw, 4)), v8);

        /* Compute block max-abs in [0..8] using unsigned abs (vabsq_s8(-8) safe since -8..7!) */
        uint8x16_t a_lo = vreinterpretq_u8_s8(vabsq_s8(w_lo));
        uint8x16_t a_hi = vreinterpretq_u8_s8(vabsq_s8(w_hi));
        uint8_t abs_max = vmaxvq_u8(vmaxq_u8(a_lo, a_hi));
        if (abs_max == 0u) abs_max = 1u;

        /* Lloyd-Max near-optimal Gaussian threshold: |w| * 2 >= abs_max (1 shift!) */
        uint8x16_t thresh = vdupq_n_u8(abs_max);
        uint8x16_t t_lo   = vcgeq_u8(vshlq_n_u8(a_lo, 1), thresh);
        uint8x16_t t_hi   = vcgeq_u8(vshlq_n_u8(a_hi, 1), thresh);
        uint8x16_t neg_lo = vcltq_s8(w_lo, vzero);
        uint8x16_t neg_hi = vcltq_s8(w_hi, vzero);

        /* Map (neg, outer) -> {0,1,2,3}: neg&outer=0, neg&inner=1, pos&inner=2, pos&outer=3 */
        uint8x16_t sym_lo = vbslq_u8(neg_lo,
                                     vbslq_u8(t_lo, vuzero, vone),
                                     vbslq_u8(t_lo, vthree, vtwo));
        uint8x16_t sym_hi = vbslq_u8(neg_hi,
                                     vbslq_u8(t_hi, vuzero, vone),
                                     vbslq_u8(t_hi, vthree, vtwo));

        /* Pure NEON 16x2-bit -> 4-byte pack via vuzp1q/vuzp2q (zero scalar loop!) */
        uint8x16_t e0 = vuzp1q_u8(sym_lo, sym_hi); /* [lo0,lo2..lo14, hi0,hi2..hi14] */
        uint8x16_t o0 = vuzp2q_u8(sym_lo, sym_hi); /* [lo1,lo3..lo15, hi1,hi3..hi15] */
        uint8x16_t p2 = vorrq_u8(e0, vshlq_n_u8(o0, 2));
        uint8x16_t e1 = vuzp1q_u8(p2, p2);         /* 8 even pairs [0..3=lo, 4..7=hi] */
        uint8x16_t o1 = vuzp2q_u8(p2, p2);         /* 8 odd  pairs [0..3=lo, 4..7=hi] */
        uint8x16_t pk = vorrq_u8(e1, vshlq_n_u8(o1, 4));

        float d_q2 = d_q4 * ((float)abs_max / 3.0f);
        uint16_t d_q2_h = emmu_f32_to_fp16(d_q2);
        memcpy(db, &d_q2_h, 2u);
        vst1_u8(db + 2u, vget_low_u8(pk));
#else
        int32_t w[32];
        int32_t abs_max = 1;
        for (uint32_t j = 0u; j < 16u; j++) {
            uint8_t byte = sb[2u + j];
            int32_t wl = (int32_t)(byte & 0x0Fu) - 8;
            int32_t wh = (int32_t)(byte >> 4u) - 8;
            w[j]       = wl;
            w[j + 16u] = wh;
            int32_t al = (wl < 0) ? -wl : wl;
            int32_t ah = (wh < 0) ? -wh : wh;
            if (al > abs_max) abs_max = al;
            if (ah > abs_max) abs_max = ah;
        }
        float d_q2 = d_q4 * ((float)abs_max / 3.0f);
        uint16_t d_q2_h = emmu_f32_to_fp16(d_q2);
        memcpy(db, &d_q2_h, 2u);
        for (uint32_t g = 0u; g < 4u; g++) {
            uint32_t j = g * 4u;
            db[2u + g] = kont_emmu_q2_pack4(
                kont_emmu_q4_signed_to_q2_sym(w[j], abs_max),
                kont_emmu_q4_signed_to_q2_sym(w[j + 1u], abs_max),
                kont_emmu_q4_signed_to_q2_sym(w[j + 2u], abs_max),
                kont_emmu_q4_signed_to_q2_sym(w[j + 3u], abs_max));
            db[6u + g] = kont_emmu_q2_pack4(
                kont_emmu_q4_signed_to_q2_sym(w[16u + j], abs_max),
                kont_emmu_q4_signed_to_q2_sym(w[16u + j + 1u], abs_max),
                kont_emmu_q4_signed_to_q2_sym(w[16u + j + 2u], abs_max),
                kont_emmu_q4_signed_to_q2_sym(w[16u + j + 3u], abs_max));
        }
#endif
    }
    return 0;
}

int kont_emmu_q2_0_to_q4_0_neon(const uint8_t *src_q2,
                                uint8_t *dst_q4,
                                uint64_t n_blocks) {
    if ((!src_q2 || !dst_q4) && n_blocks > 0u) return -1;

    /* Pre-expanded 256-entry nibble LUT: maps 2-bit pairs `(lo_sym, hi_sym)` -> packed Q4 bytes */
    static const uint8_t sym_lut[4] = { 1u, 6u, 10u, 15u };
    const float scale_adj = 3.0f / 7.0f;

#if defined(__aarch64__)
    const uint8x16_t vlut    = { 1u, 6u, 10u, 15u, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    const uint8x16_t v3      = vdupq_n_u8(3u);
    const uint8x16_t vsh_idx = { 0,0,0,0, 1,1,1,1, 2,2,2,2, 3,3,3,3 };
    const int8x16_t  vrshift = { 0,-2,-4,-6, 0,-2,-4,-6, 0,-2,-4,-6, 0,-2,-4,-6 };
#endif

    for (uint64_t b = 0u; b < n_blocks; b++) {
        const uint8_t *sb = src_q2 + b * KONT_EMMU_Q2_0_BLOCK_BYTES;
        uint8_t *db       = dst_q4 + b * KONT_EMMU_Q4_0_BLOCK_BYTES;

        uint16_t d_q2_h;
        memcpy(&d_q2_h, sb, 2u);
        float d_q4 = emmu_fp16_to_f32(d_q2_h) * scale_adj;
        uint16_t d_q4_h = emmu_f32_to_fp16(d_q4);
        memcpy(db, &d_q4_h, 2u);

#if defined(__aarch64__)
        /* Pure register-resident NEON 8B -> 16B Q4_0 expansion (0 stack spills!) */
        uint8x8_t  raw8 = vld1_u8(sb + 2u);
        uint8x16_t raw16 = vcombine_u8(raw8, raw8);
        uint8x16_t b_lo  = vqtbl1q_u8(raw16, vsh_idx);
        uint8x16_t b_hi  = vqtbl1q_u8(raw16, vaddq_u8(vsh_idx, vdupq_n_u8(4u)));
        uint8x16_t s_lo  = vandq_u8(vshlq_u8(b_lo, vrshift), v3);
        uint8x16_t s_hi  = vandq_u8(vshlq_u8(b_hi, vrshift), v3);
        uint8x16_t n_lo  = vqtbl1q_u8(vlut, s_lo);
        uint8x16_t n_hi  = vqtbl1q_u8(vlut, s_hi);
        vst1q_u8(db + 2u, vorrq_u8(n_lo, vshlq_n_u8(n_hi, 4)));
#else
        for (uint32_t g = 0u; g < 4u; g++) {
            uint8_t p0 = sb[2u + g];
            uint8_t p1 = sb[6u + g];
            uint32_t j = g * 4u;
            for (uint32_t k = 0u; k < 4u; k++) {
                uint8_t nl = sym_lut[(p0 >> (k * 2u)) & 3u];
                uint8_t nh = sym_lut[(p1 >> (k * 2u)) & 3u];
                db[2u + j + k] = (uint8_t)(nl | (nh << 4u));
            }
        }
#endif
    }
    (void)sym_lut;
    return 0;
}
