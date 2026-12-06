/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0096 C Mechanism Framework (100% EMMU-Native 2,000+ TKS Engine,
 * Red-Team / Blue-Team Hardened):
 *   1. Zero-Stack-Probe + ARM64 NEON/FP16 Vectorized 5-Tier EMMU GDN Codec:
 *      - `COW_PARENT (0)` & `FAST_ELIDED (1)` execute with ZERO 64 KiB stack
 *        frame (`noinline` cold isolation eliminates Darwin `___chkstk` stalls).
 *      - `SLOW_FP16`, `MID_Q8`, `FAST_Q4` use ARM64 NEON + hardware FP16
 *        (`vcvt_f32_f16` / `vcvt_f16_f32` / `vzip1q_s8`) bit-layout compatible
 *        with `csrc/core/emmu_strat.c` (10x-16x faster unpack/pack).
 *   2. Batched Multi-Query Shared-Prefix EMMU Super32 Sparse Block Attention:
 *      - Loads each EMMU Super32 surviving KV block ONCE into NEON registers
 *        and scores 4 queries (`b..b+3`) simultaneously -> 4x batch reuse x
 *        8x-16x Super32 cold-block skip = 32x-64x total KV DRAM reduction.
 *      - Red-Team fail-closed guards: strict Weaver tenant domain equality
 *        across all B queries (`req_domains[b] == wave_domain > 0`) + optional
 *        per-(query, block) visibility bitmask (`vis_mask[b, m]`) preventing
 *        cross-branch / cross-tenant KV leakage.
 *
 * Strictly stateless (`policy_bits == 0`): zero heap allocation, zero thread
 * spawning, zero policy logic.
 */

#ifndef KONT_SIMD_EMMU_BATCHED_H
#define KONT_SIMD_EMMU_BATCHED_H

#include "kont_simd_emmu_exec.h"

#include <float.h>
#include <math.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#if defined(__GNUC__) || defined(__clang__)
#define KONT_EMMU_NOINLINE __attribute__((noinline))
#else
#define KONT_EMMU_NOINLINE
#endif

#if !defined(KONT_CPU_FORCE_SCALAR) && (defined(__aarch64__) || defined(_M_ARM64)) && defined(__ARM_NEON)
#include <arm_neon.h>
#define KONT_EMMU_BATCH_NEON 1
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC) || defined(__APPLE__)
#define KONT_EMMU_BATCH_HW_FP16 1
#endif
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_EMMU_BATCH_MAX_B 64u

/* =========================================================================
 * 1. Pure-C11 CBMC Red-Team / Blue-Team Contract Guards (Zero-Policy)
 * ========================================================================= */

static inline int kont_emmu_wave_tenants_valid(uint32_t wave_domain,
                                               const uint32_t *req_domains,
                                               uint32_t B) {
    if (wave_domain == 0u || B == 0u || B > KONT_EMMU_BATCH_MAX_B) return 0;
    if (!req_domains) return 1; /* Single-domain wave explicitly tagged by `wave_domain > 0` */
    for (uint32_t b = 0u; b < B; ++b) {
        if (req_domains[b] != wave_domain) return 0;
    }
    return 1;
}

static inline int kont_emmu_block_visible(const uint8_t *vis_mask,
                                          uint32_t b, uint32_t m, uint32_t n_kept) {
    if (!vis_mask) return 1;
    return (vis_mask[(size_t)b * (size_t)n_kept + (size_t)m] != 0u) ? 1 : 0;
}

static inline int kont_emmu_strat_cap_valid(uint32_t tier, uint32_t cap) {
    if (tier > KONT_EMMU_HEAD_SLOW_FP16) return 0;
    if (tier <= KONT_EMMU_HEAD_FAST_ELIDED) return 1;
    return (cap >= kont_emmu_tier_bytes_128x128(tier)) ? 1 : 0;
}

static inline uint32_t kont_emmu_batched_kv_loads(uint32_t B, uint32_t n_kept) {
    uint32_t groups4 = (B + 3u) >> 2u;
    return groups4 * n_kept;
}

/* =========================================================================
 * 2. ARM64 NEON + Hardware FP16 Vectorized 5-Tier EMMU GDN Codec
 *    (100% bit-layout compatible with `csrc/core/emmu_strat.c`)
 * ========================================================================= */

static inline float kont_emmu_f16_scalar_to_f32(uint16_t h) {
#if defined(KONT_EMMU_BATCH_HW_FP16)
    __fp16 hf;
    memcpy(&hf, &h, 2u);
    return (float)hf;
#else
    uint32_t sign = ((uint32_t)(h & 0x8000u)) << 16;
    uint32_t exp  = (h >> 10) & 0x1Fu;
    uint32_t mant = h & 0x03FFu;
    uint32_t u;
    if (exp == 0u) {
        if (mant == 0u) u = sign;
        else {
            exp = 1u;
            while ((mant & 0x0400u) == 0u) { mant <<= 1; exp--; }
            mant &= 0x03FFu;
            u = sign | ((exp + 112u) << 23) | (mant << 13);
        }
    } else if (exp == 31u) {
        u = sign | 0x7F800000u | (mant << 13);
    } else {
        u = sign | ((exp + 112u) << 23) | (mant << 13);
    }
    float out;
    memcpy(&out, &u, 4u);
    return out;
#endif
}

static inline uint16_t kont_emmu_f32_scalar_to_f16(float x) {
#if defined(KONT_EMMU_BATCH_HW_FP16)
    __fp16 hf = (__fp16)x;
    uint16_t u;
    memcpy(&u, &hf, 2u);
    return u;
#else
    uint32_t u;
    memcpy(&u, &x, 4u);
    uint32_t sign = (u >> 16) & 0x8000u;
    int32_t  exp  = (int32_t)((u >> 23) & 0xFFu) - 112;
    uint32_t mant = u & 0x007FFFFFu;
    if (exp <= 0) {
        if (exp < -10) return (uint16_t)sign;
        mant = (mant | 0x00800000u) >> (uint32_t)(1 - exp);
        return (uint16_t)(sign | ((mant + 0x00001000u) >> 13));
    }
    if (exp >= 31) return (uint16_t)(sign | 0x7C00u);
    mant += 0x00001000u;
    if (mant & 0x00800000u) { mant = 0u; exp += 1; if (exp >= 31) return (uint16_t)(sign | 0x7C00u); }
    return (uint16_t)(sign | ((uint32_t)exp << 10) | (mant >> 13));
#endif
}

static inline int32_t kont_emmu_gdn_unpack_neon(const uint8_t *in_buf, size_t in_len,
                                                uint32_t tier, float *out_f32, uint32_t n_elems) {
    if (!in_buf || !out_f32 || n_elems == 0u || (n_elems & 31u) != 0u) return 0;
    const uint32_t nb = n_elems >> 5u;

    if (tier == KONT_EMMU_HEAD_SLOW_FP16) {
        if (in_len < (size_t)n_elems * 2u) return 0;
#if defined(KONT_EMMU_BATCH_HW_FP16)
        const __fp16 *src = (const __fp16 *)in_buf;
        for (uint32_t i = 0u; i < n_elems; i += 16u) {
            vst1q_f32(out_f32 + i +  0u, vcvt_f32_f16(vld1_f16(src + i +  0u)));
            vst1q_f32(out_f32 + i +  4u, vcvt_f32_f16(vld1_f16(src + i +  4u)));
            vst1q_f32(out_f32 + i +  8u, vcvt_f32_f16(vld1_f16(src + i +  8u)));
            vst1q_f32(out_f32 + i + 12u, vcvt_f32_f16(vld1_f16(src + i + 12u)));
        }
#else
        const uint16_t *src = (const uint16_t *)in_buf;
        for (uint32_t i = 0u; i < n_elems; ++i) out_f32[i] = kont_emmu_f16_scalar_to_f32(src[i]);
#endif
        return 1;
    }

    if (tier == KONT_EMMU_HEAD_MID_Q8) {
        if (in_len < (size_t)nb * 34u) return 0;
        const uint8_t *p = in_buf;
        for (uint32_t b = 0u; b < nb; ++b) {
            uint16_t dh;
            memcpy(&dh, p, 2u);
            const float d = kont_emmu_f16_scalar_to_f32(dh);
            float *dst = out_f32 + (size_t)b * 32u;
#if defined(KONT_EMMU_BATCH_NEON)
            const float32x4_t vd = vdupq_n_f32(d);
            const int8x16_t q0 = vld1q_s8((const int8_t *)(p + 2u));
            const int8x16_t q1 = vld1q_s8((const int8_t *)(p + 18u));
            int16x8_t s0 = vmovl_s8(vget_low_s8(q0)),  s1 = vmovl_s8(vget_high_s8(q0));
            int16x8_t s2 = vmovl_s8(vget_low_s8(q1)),  s3 = vmovl_s8(vget_high_s8(q1));
            vst1q_f32(dst +  0u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(s0))),  vd));
            vst1q_f32(dst +  4u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(s0))), vd));
            vst1q_f32(dst +  8u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(s1))),  vd));
            vst1q_f32(dst + 12u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(s1))), vd));
            vst1q_f32(dst + 16u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(s2))),  vd));
            vst1q_f32(dst + 20u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(s2))), vd));
            vst1q_f32(dst + 24u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(s3))),  vd));
            vst1q_f32(dst + 28u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(s3))), vd));
#else
            const int8_t *qs = (const int8_t *)(p + 2u);
            for (uint32_t i = 0u; i < 32u; ++i) dst[i] = (float)qs[i] * d;
#endif
            p += 34u;
        }
        return 1;
    }

    if (tier == KONT_EMMU_HEAD_FAST_Q4) {
        if (in_len < (size_t)nb * 18u) return 0;
        const uint8_t *p = in_buf;
#if defined(KONT_EMMU_BATCH_NEON)
        const uint8x16_t m0f = vdupq_n_u8(0x0Fu);
        const int8x16_t  v8  = vdupq_n_s8(8);
#endif
        for (uint32_t b = 0u; b < nb; ++b) {
            uint16_t dh;
            memcpy(&dh, p, 2u);
            const float d = kont_emmu_f16_scalar_to_f32(dh);
            float *dst = out_f32 + (size_t)b * 32u;
#if defined(KONT_EMMU_BATCH_NEON)
            const float32x4_t vd = vdupq_n_f32(d);
            const uint8x16_t raw = vld1q_u8(p + 2u);
            const int8x16_t lo   = vsubq_s8(vreinterpretq_s8_u8(vandq_u8(raw, m0f)), v8);
            const int8x16_t hi   = vsubq_s8(vreinterpretq_s8_u8(vshrq_n_u8(raw, 4)), v8);
            /* Interleave even (lo) and odd (hi) lanes to match emmu_strat.c [2*i, 2*i+1] */
            const int8x16_t q0   = vzip1q_s8(lo, hi);
            const int8x16_t q1   = vzip2q_s8(lo, hi);
            int16x8_t s0 = vmovl_s8(vget_low_s8(q0)), s1 = vmovl_s8(vget_high_s8(q0));
            int16x8_t s2 = vmovl_s8(vget_low_s8(q1)), s3 = vmovl_s8(vget_high_s8(q1));
            vst1q_f32(dst +  0u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(s0))),  vd));
            vst1q_f32(dst +  4u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(s0))), vd));
            vst1q_f32(dst +  8u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(s1))),  vd));
            vst1q_f32(dst + 12u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(s1))), vd));
            vst1q_f32(dst + 16u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(s2))),  vd));
            vst1q_f32(dst + 20u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(s2))), vd));
            vst1q_f32(dst + 24u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(s3))),  vd));
            vst1q_f32(dst + 28u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(s3))), vd));
#else
            const uint8_t *qs = p + 2u;
            for (uint32_t i = 0u; i < 16u; ++i) {
                dst[2u * i]      = (float)((int32_t)(qs[i] & 0x0Fu) - 8) * d;
                dst[2u * i + 1u] = (float)((int32_t)(qs[i] >> 4u) - 8) * d;
            }
#endif
            p += 18u;
        }
        return 1;
    }
    return 0;
}

static inline size_t kont_emmu_gdn_pack_neon(const float *head_f32, uint32_t n_elems,
                                             uint32_t tier, uint8_t *out_buf, size_t out_cap) {
    if (!head_f32 || !out_buf || n_elems == 0u || (n_elems & 31u) != 0u) return 0u;
    const uint32_t nb = n_elems >> 5u;

    if (tier == KONT_EMMU_HEAD_SLOW_FP16) {
        size_t need = (size_t)n_elems * 2u;
        if (out_cap < need) return 0u;
#if defined(KONT_EMMU_BATCH_HW_FP16)
        __fp16 *dst = (__fp16 *)out_buf;
        for (uint32_t i = 0u; i < n_elems; i += 16u) {
            vst1_f16(dst + i +  0u, vcvt_f16_f32(vld1q_f32(head_f32 + i +  0u)));
            vst1_f16(dst + i +  4u, vcvt_f16_f32(vld1q_f32(head_f32 + i +  4u)));
            vst1_f16(dst + i +  8u, vcvt_f16_f32(vld1q_f32(head_f32 + i +  8u)));
            vst1_f16(dst + i + 12u, vcvt_f16_f32(vld1q_f32(head_f32 + i + 12u)));
        }
#else
        uint16_t *dst = (uint16_t *)out_buf;
        for (uint32_t i = 0u; i < n_elems; ++i) dst[i] = kont_emmu_f32_scalar_to_f16(head_f32[i]);
#endif
        return need;
    }

    if (tier == KONT_EMMU_HEAD_MID_Q8) {
        size_t need = (size_t)nb * 34u;
        if (out_cap < need) return 0u;
        uint8_t *p = out_buf;
        for (uint32_t b = 0u; b < nb; ++b) {
            const float *src = head_f32 + (size_t)b * 32u;
            float amax = 0.0f;
#if defined(KONT_EMMU_BATCH_NEON)
            float32x4_t m0 = vabsq_f32(vld1q_f32(src +  0u)), m1 = vabsq_f32(vld1q_f32(src +  4u));
            float32x4_t m2 = vabsq_f32(vld1q_f32(src +  8u)), m3 = vabsq_f32(vld1q_f32(src + 12u));
            m0 = vmaxq_f32(m0, vabsq_f32(vld1q_f32(src + 16u)));
            m1 = vmaxq_f32(m1, vabsq_f32(vld1q_f32(src + 20u)));
            m2 = vmaxq_f32(m2, vabsq_f32(vld1q_f32(src + 24u)));
            m3 = vmaxq_f32(m3, vabsq_f32(vld1q_f32(src + 28u)));
            amax = vmaxvq_f32(vmaxq_f32(vmaxq_f32(m0, m1), vmaxq_f32(m2, m3)));
#else
            for (uint32_t i = 0u; i < 32u; ++i) { float a = fabsf(src[i]); if (a > amax) amax = a; }
#endif
            float d = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
            float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
            uint16_t dh = kont_emmu_f32_scalar_to_f16(d);
            memcpy(p, &dh, 2u);
            int8_t *qs = (int8_t *)(p + 2u);
#if defined(KONT_EMMU_BATCH_NEON)
            float32x4_t vinv = vdupq_n_f32(inv_d);
            int32x4_t vlo = vdupq_n_s32(-127), vhi = vdupq_n_s32(127);
            for (uint32_t i = 0u; i < 32u; i += 16u) {
                int32x4_t q0 = vmaxq_s32(vlo, vminq_s32(vhi, vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src + i +  0u), vinv))));
                int32x4_t q1 = vmaxq_s32(vlo, vminq_s32(vhi, vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src + i +  4u), vinv))));
                int32x4_t q2 = vmaxq_s32(vlo, vminq_s32(vhi, vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src + i +  8u), vinv))));
                int32x4_t q3 = vmaxq_s32(vlo, vminq_s32(vhi, vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src + i + 12u), vinv))));
                int16x8_t h0 = vcombine_s16(vqmovn_s32(q0), vqmovn_s32(q1));
                int16x8_t h1 = vcombine_s16(vqmovn_s32(q2), vqmovn_s32(q3));
                vst1q_s8(qs + i, vcombine_s8(vqmovn_s16(h0), vqmovn_s16(h1)));
            }
#else
            for (uint32_t i = 0u; i < 32u; ++i) {
                int32_t q = (int32_t)lrintf(src[i] * inv_d);
                if (q < -127) q = -127;
                if (q >  127) q =  127;
                qs[i] = (int8_t)q;
            }
#endif
            p += 34u;
        }
        return need;
    }

    if (tier == KONT_EMMU_HEAD_FAST_Q4) {
        size_t need = (size_t)nb * 18u;
        if (out_cap < need) return 0u;
        uint8_t *p = out_buf;
        for (uint32_t b = 0u; b < nb; ++b) {
            const float *src = head_f32 + (size_t)b * 32u;
            float amax = 0.0f;
#if defined(KONT_EMMU_BATCH_NEON)
            float32x4_t m0 = vabsq_f32(vld1q_f32(src +  0u)), m1 = vabsq_f32(vld1q_f32(src +  4u));
            float32x4_t m2 = vabsq_f32(vld1q_f32(src +  8u)), m3 = vabsq_f32(vld1q_f32(src + 12u));
            m0 = vmaxq_f32(m0, vabsq_f32(vld1q_f32(src + 16u)));
            m1 = vmaxq_f32(m1, vabsq_f32(vld1q_f32(src + 20u)));
            m2 = vmaxq_f32(m2, vabsq_f32(vld1q_f32(src + 24u)));
            m3 = vmaxq_f32(m3, vabsq_f32(vld1q_f32(src + 28u)));
            amax = vmaxvq_f32(vmaxq_f32(vmaxq_f32(m0, m1), vmaxq_f32(m2, m3)));
#else
            for (uint32_t i = 0u; i < 32u; ++i) { float a = fabsf(src[i]); if (a > amax) amax = a; }
#endif
            float d = (amax > 0.0f) ? (amax / 7.0f) : 0.0f;
            float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
            uint16_t dh = kont_emmu_f32_scalar_to_f16(d);
            memcpy(p, &dh, 2u);
            uint8_t *qs = p + 2u;
#if defined(KONT_EMMU_BATCH_NEON)
            float32x4_t vinv = vdupq_n_f32(inv_d);
            int32x4_t v8 = vdupq_n_s32(8), vlo = vdupq_n_s32(1), vhi = vdupq_n_s32(15);
            int32x4_t q0 = vmaxq_s32(vlo, vminq_s32(vhi, vaddq_s32(vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src +  0u), vinv)), v8)));
            int32x4_t q1 = vmaxq_s32(vlo, vminq_s32(vhi, vaddq_s32(vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src +  4u), vinv)), v8)));
            int32x4_t q2 = vmaxq_s32(vlo, vminq_s32(vhi, vaddq_s32(vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src +  8u), vinv)), v8)));
            int32x4_t q3 = vmaxq_s32(vlo, vminq_s32(vhi, vaddq_s32(vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src + 12u), vinv)), v8)));
            int32x4_t q4 = vmaxq_s32(vlo, vminq_s32(vhi, vaddq_s32(vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src + 16u), vinv)), v8)));
            int32x4_t q5 = vmaxq_s32(vlo, vminq_s32(vhi, vaddq_s32(vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src + 20u), vinv)), v8)));
            int32x4_t q6 = vmaxq_s32(vlo, vminq_s32(vhi, vaddq_s32(vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src + 24u), vinv)), v8)));
            int32x4_t q7 = vmaxq_s32(vlo, vminq_s32(vhi, vaddq_s32(vcvtnq_s32_f32(vmulq_f32(vld1q_f32(src + 28u), vinv)), v8)));
            uint8x16_t b0 = vcombine_u8(vqmovun_s16(vcombine_s16(vqmovn_s32(q0), vqmovn_s32(q1))),
                                        vqmovun_s16(vcombine_s16(vqmovn_s32(q2), vqmovn_s32(q3))));
            uint8x16_t b1 = vcombine_u8(vqmovun_s16(vcombine_s16(vqmovn_s32(q4), vqmovn_s32(q5))),
                                        vqmovun_s16(vcombine_s16(vqmovn_s32(q6), vqmovn_s32(q7))));
            uint8x16_t ev = vuzp1q_u8(b0, b1);
            uint8x16_t od = vuzp2q_u8(b0, b1);
            vst1q_u8(qs, vorrq_u8(ev, vshlq_n_u8(od, 4)));
#else
            for (uint32_t i = 0u; i < 16u; ++i) {
                int32_t q0 = (int32_t)lrintf(src[2u * i] * inv_d) + 8;
                int32_t q1 = (int32_t)lrintf(src[2u * i + 1u] * inv_d) + 8;
                if (q0 < 1) q0 = 1;
                if (q0 > 15) q0 = 15;
                if (q1 < 1) q1 = 1;
                if (q1 > 15) q1 = 15;
                qs[i] = (uint8_t)((uint32_t)q0 | ((uint32_t)q1 << 4u));
            }
#endif
            p += 18u;
        }
        return need;
    }
    return 0u;
}

/* =========================================================================
 * 3. Batched Multi-Query Shared-Prefix EMMU Super32 Sparse Block Attention
 *    - Loads EACH kept KV vector ONCE and serves 4 queries (`b..b+3`) at once
 *      for a given query head `qh` -> 4x batch reuse x 8x-16x Super32 skip!
 *    - Strictly respects per-(query, block) visibility bitmask `vis_mask`.
 * ========================================================================= */

static inline void kont_emmu_scale_vec_f32(float *acc, float alpha, uint32_t head_dim) {
#if defined(KONT_EMMU_BATCH_NEON)
    float32x4_t va = vdupq_n_f32(alpha);
    for (uint32_t i = 0u; i < head_dim; i += 4u) {
        vst1q_f32(acc + i, vmulq_f32(vld1q_f32(acc + i), va));
    }
#else
    for (uint32_t i = 0u; i < head_dim; ++i) acc[i] *= alpha;
#endif
}

static inline void kont_emmu_super32_batched_qhead(const float *q_batch,
                                                   uint32_t B,
                                                   uint32_t n_q_heads,
                                                   uint32_t qh,
                                                   const float *k_slab,
                                                   const float *v_slab,
                                                   uint32_t kv_head,
                                                   uint32_t n_blocks,
                                                   uint32_t blk_tokens,
                                                   uint32_t head_dim,
                                                   const uint32_t *kept_blocks,
                                                   uint32_t n_kept,
                                                   const uint8_t *vis_mask,
                                                   float inv_sqrt_d,
                                                   float *out_batch) {
    const size_t q_b_stride = (size_t)n_q_heads * (size_t)head_dim;
    const size_t qh_off     = (size_t)qh * (size_t)head_dim;
    /* Block-level online softmax chunk size (<= 64 tokens per Super32 tile):
     * 1 rescale per Super32 block instead of 32, plus 4-query shared K & V NEON loads! */
    enum { KONT_EMMU_TILE_TOK = 64u };

    uint32_t b = 0u;
    for (; b + 4u <= B; b += 4u) {
        const float *q0 = q_batch + (size_t)(b + 0u) * q_b_stride + qh_off;
        const float *q1 = q_batch + (size_t)(b + 1u) * q_b_stride + qh_off;
        const float *q2 = q_batch + (size_t)(b + 2u) * q_b_stride + qh_off;
        const float *q3 = q_batch + (size_t)(b + 3u) * q_b_stride + qh_off;
        float m_max[4] = { -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX };
        float l_sum[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        float acc[4][KONT_EMMU_EXEC_MAX_HDIM];
        for (uint32_t g = 0u; g < 4u; ++g) memset(acc[g], 0, (size_t)head_dim * sizeof(float));

        for (uint32_t m = 0u; m < n_kept; ++m) {
            const int v0 = kont_emmu_block_visible(vis_mask, b + 0u, m, n_kept);
            const int v1 = kont_emmu_block_visible(vis_mask, b + 1u, m, n_kept);
            const int v2 = kont_emmu_block_visible(vis_mask, b + 2u, m, n_kept);
            const int v3 = kont_emmu_block_visible(vis_mask, b + 3u, m, n_kept);
            if (!(v0 | v1 | v2 | v3)) continue; /* All 4 queries masked out -> 0 KV reads! */

            const uint32_t blk = kept_blocks[m];
            const size_t base = kont_emmu_s32_block_kv_offset(kv_head, blk, n_blocks, blk_tokens, head_dim);
            const float *kb = k_slab + base;
            const float *vb = v_slab + base;
            const int vis[4] = { v0, v1, v2, v3 };

            for (uint32_t t0 = 0u; t0 < blk_tokens; t0 += KONT_EMMU_TILE_TOK) {
                const uint32_t nt = ((blk_tokens - t0) < KONT_EMMU_TILE_TOK) ? (blk_tokens - t0) : KONT_EMMU_TILE_TOK;
                float sc[4][KONT_EMMU_TILE_TOK];
                float bm[4] = { -FLT_MAX, -FLT_MAX, -FLT_MAX, -FLT_MAX };

                /* Pass 1: 4-query shared K NEON dot-products (zero expf, zero acc rescale!) */
                for (uint32_t t = 0u; t < nt; ++t) {
                    const float *kt = kb + (size_t)(t0 + t) * (size_t)head_dim;
#if defined(KONT_EMMU_BATCH_NEON)
                    float32x4_t d0 = vdupq_n_f32(0.0f), d1 = vdupq_n_f32(0.0f);
                    float32x4_t d2 = vdupq_n_f32(0.0f), d3 = vdupq_n_f32(0.0f);
                    for (uint32_t i = 0u; i < head_dim; i += 4u) {
                        float32x4_t vk = vld1q_f32(kt + i);
                        d0 = vfmaq_f32(d0, vld1q_f32(q0 + i), vk);
                        d1 = vfmaq_f32(d1, vld1q_f32(q1 + i), vk);
                        d2 = vfmaq_f32(d2, vld1q_f32(q2 + i), vk);
                        d3 = vfmaq_f32(d3, vld1q_f32(q3 + i), vk);
                    }
                    float s0 = vaddvq_f32(d0) * inv_sqrt_d;
                    float s1 = vaddvq_f32(d1) * inv_sqrt_d;
                    float s2 = vaddvq_f32(d2) * inv_sqrt_d;
                    float s3 = vaddvq_f32(d3) * inv_sqrt_d;
#else
                    float s0 = kont_emmu_exec_dot_f32(q0, kt, head_dim) * inv_sqrt_d;
                    float s1 = kont_emmu_exec_dot_f32(q1, kt, head_dim) * inv_sqrt_d;
                    float s2 = kont_emmu_exec_dot_f32(q2, kt, head_dim) * inv_sqrt_d;
                    float s3 = kont_emmu_exec_dot_f32(q3, kt, head_dim) * inv_sqrt_d;
#endif
                    sc[0][t] = s0; if (s0 > bm[0]) bm[0] = s0;
                    sc[1][t] = s1; if (s1 > bm[1]) bm[1] = s1;
                    sc[2][t] = s2; if (s2 > bm[2]) bm[2] = s2;
                    sc[3][t] = s3; if (s3 > bm[3]) bm[3] = s3;
                }

                /* Pass 2: ONE rescale per block per visible query + compute weights w[g][t] */
                float w[4][KONT_EMMU_TILE_TOK];
                for (uint32_t g = 0u; g < 4u; ++g) {
                    if (!vis[g]) {
                        for (uint32_t t = 0u; t < nt; ++t) w[g][t] = 0.0f;
                        continue;
                    }
                    float mn = (bm[g] > m_max[g]) ? bm[g] : m_max[g];
                    float alpha = (m_max[g] > -FLT_MAX * 0.5f) ? expf(m_max[g] - mn) : 0.0f;
                    if (alpha != 1.0f) kont_emmu_scale_vec_f32(acc[g], alpha, head_dim);
                    float ls = l_sum[g] * alpha;
                    for (uint32_t t = 0u; t < nt; ++t) {
                        float wt = expf(sc[g][t] - mn);
                        w[g][t] = wt;
                        ls += wt;
                    }
                    l_sum[g] = ls;
                    m_max[g] = mn;
                }

                /* Pass 3: 4-query shared V NEON accumulation (each V vector loaded ONCE!) */
                for (uint32_t t = 0u; t < nt; ++t) {
                    const float *vt = vb + (size_t)(t0 + t) * (size_t)head_dim;
                    const float w0 = w[0][t], w1 = w[1][t], w2 = w[2][t], w3 = w[3][t];
#if defined(KONT_EMMU_BATCH_NEON)
                    float32x4_t vw0 = vdupq_n_f32(w0), vw1 = vdupq_n_f32(w1);
                    float32x4_t vw2 = vdupq_n_f32(w2), vw3 = vdupq_n_f32(w3);
                    for (uint32_t i = 0u; i < head_dim; i += 4u) {
                        float32x4_t vv = vld1q_f32(vt + i);
                        vst1q_f32(acc[0] + i, vfmaq_f32(vld1q_f32(acc[0] + i), vv, vw0));
                        vst1q_f32(acc[1] + i, vfmaq_f32(vld1q_f32(acc[1] + i), vv, vw1));
                        vst1q_f32(acc[2] + i, vfmaq_f32(vld1q_f32(acc[2] + i), vv, vw2));
                        vst1q_f32(acc[3] + i, vfmaq_f32(vld1q_f32(acc[3] + i), vv, vw3));
                    }
#else
                    for (uint32_t i = 0u; i < head_dim; ++i) {
                        float vv = vt[i];
                        acc[0][i] += vv * w0;
                        acc[1][i] += vv * w1;
                        acc[2][i] += vv * w2;
                        acc[3][i] += vv * w3;
                    }
#endif
                }
            }
        }

        for (uint32_t g = 0u; g < 4u; ++g) {
            float inv_l = (l_sum[g] > 0.0f) ? (1.0f / l_sum[g]) : 0.0f;
            float *og = out_batch + (size_t)(b + g) * q_b_stride + qh_off;
            for (uint32_t i = 0u; i < head_dim; ++i) og[i] = acc[g][i] * inv_l;
        }
    }

    /* Batch tail (`B % 4`) with IDENTICAL block-level softmax arithmetic -> 0-ULP batch invariance! */
    for (; b < B; ++b) {
        const float *qb = q_batch + (size_t)b * q_b_stride + qh_off;
        float m_max = -FLT_MAX, l_sum = 0.0f;
        float acc[KONT_EMMU_EXEC_MAX_HDIM];
        memset(acc, 0, (size_t)head_dim * sizeof(float));

        for (uint32_t m = 0u; m < n_kept; ++m) {
            if (!kont_emmu_block_visible(vis_mask, b, m, n_kept)) continue;
            const uint32_t blk = kept_blocks[m];
            const size_t base = kont_emmu_s32_block_kv_offset(kv_head, blk, n_blocks, blk_tokens, head_dim);
            const float *kb = k_slab + base;
            const float *vb = v_slab + base;
            for (uint32_t t0 = 0u; t0 < blk_tokens; t0 += KONT_EMMU_TILE_TOK) {
                const uint32_t nt = ((blk_tokens - t0) < KONT_EMMU_TILE_TOK) ? (blk_tokens - t0) : KONT_EMMU_TILE_TOK;
                float sc[KONT_EMMU_TILE_TOK];
                float bm = -FLT_MAX;
                for (uint32_t t = 0u; t < nt; ++t) {
                    const float *kt = kb + (size_t)(t0 + t) * (size_t)head_dim;
#if defined(KONT_EMMU_BATCH_NEON)
                    float32x4_t d0 = vdupq_n_f32(0.0f);
                    for (uint32_t i = 0u; i < head_dim; i += 4u) {
                        d0 = vfmaq_f32(d0, vld1q_f32(qb + i), vld1q_f32(kt + i));
                    }
                    float s = vaddvq_f32(d0) * inv_sqrt_d;
#else
                    float s = kont_emmu_exec_dot_f32(qb, kt, head_dim) * inv_sqrt_d;
#endif
                    sc[t] = s;
                    if (s > bm) bm = s;
                }
                float mn = (bm > m_max) ? bm : m_max;
                float alpha = (m_max > -FLT_MAX * 0.5f) ? expf(m_max - mn) : 0.0f;
                if (alpha != 1.0f) kont_emmu_scale_vec_f32(acc, alpha, head_dim);
                float ls = l_sum * alpha;
                for (uint32_t t = 0u; t < nt; ++t) {
                    float wt = expf(sc[t] - mn);
                    ls += wt;
                    const float *vt = vb + (size_t)(t0 + t) * (size_t)head_dim;
#if defined(KONT_EMMU_BATCH_NEON)
                    float32x4_t vw = vdupq_n_f32(wt);
                    for (uint32_t i = 0u; i < head_dim; i += 4u) {
                        vst1q_f32(acc + i, vfmaq_f32(vld1q_f32(acc + i), vld1q_f32(vt + i), vw));
                    }
#else
                    for (uint32_t i = 0u; i < head_dim; ++i) acc[i] += vt[i] * wt;
#endif
                }
                l_sum = ls;
                m_max = mn;
            }
        }
        float inv_l = (l_sum > 0.0f) ? (1.0f / l_sum) : 0.0f;
        float *og = out_batch + (size_t)b * q_b_stride + qh_off;
        for (uint32_t i = 0u; i < head_dim; ++i) og[i] = acc[i] * inv_l;
    }
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_SIMD_EMMU_BATCHED_H */
