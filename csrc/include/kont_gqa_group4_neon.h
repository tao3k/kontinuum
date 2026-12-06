/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * 4-Query-Head Register-Shared EMMU KV Group Attention, 16-Wide Hardware F16
 * KV Packer & 16-Wide NEON Residual Add (`csrc/include/kont_gqa_group4_neon.h`,
 * ADR-0087):
 *   - Loads and dequantizes each Q8_0 / F16 / F32 KV vector ONCE into ARM64
 *     NEON registers and feeds 4 query heads sharing the same `kvh`
 *     simultaneously (4x DRAM KV bandwidth & dequantization reduction).
 *   - Identical per-head 4-accumulator reduction order guarantees literal
 *     `memcmp == 0` 0-ULP parity vs 1-head-at-a-time execution and scalar.
 *   - Pure C11 CBMC contract guards at top of file (verified under CBMC 6.11).
 */

#ifndef KONT_GQA_GROUP4_NEON_H
#define KONT_GQA_GROUP4_NEON_H

#include <stdint.h>

/* =========================================================================
 * 1. CBMC-Verified Pure C11 Group Partition & Bounds Contract Guards
 * ========================================================================= */

static inline uint32_t kont_gqa_groups_per_kvh(uint32_t kv_mul) {
#ifdef MUTANT_GQA4_TRUNCATE_GROUPS
    return kv_mul / 4u;
#else
    return (kv_mul > 0u) ? ((kv_mul + 3u) / 4u) : 0u;
#endif
}

static inline uint32_t kont_gqa_group_size(uint32_t kv_mul, uint32_t sub) {
    uint32_t off = sub * 4u;
    if (off >= kv_mul) return 0u;
    uint32_t rem = kv_mul - off;
#ifdef MUTANT_GQA4_OVERFLOW_GSIZE
    return 4u;
#elif defined(MUTANT_GQA4_DROP_TAIL_HEAD)
    return (rem >= 4u) ? 4u : 0u;
#else
    return (rem < 4u) ? rem : 4u;
#endif
}

static inline uint32_t kont_gqa_group_head_base(uint32_t kvh, uint32_t kv_mul, uint32_t sub) {
#ifdef MUTANT_GQA4_WRONG_KVH_STRIDE
    return kvh * 4u + sub * 4u;
#else
    return kvh * kv_mul + sub * 4u;
#endif
}

static inline uint32_t kont_gqa_att4_slot_offset(uint32_t slot, uint32_t sub_stride) {
#ifdef MUTANT_GQA4_ATT_SLOT_ALIAS
    (void)slot;
    return 0u;
#else
    return slot * sub_stride;
#endif
}

static inline uint32_t kont_gqa_block_slot_hi(uint32_t blk, uint32_t blk_end,
                                              uint32_t pos, uint32_t tpb) {
#ifdef MUTANT_GQA4_BLOCK_SLOT_OOB
    (void)blk; (void)blk_end; (void)pos;
    return tpb;
#else
    return (blk == blk_end) ? (pos % tpb) : (tpb - 1u);
#endif
}

static inline uint32_t kont_gqa_pack_f16_body16(uint32_t n) {
#ifdef MUTANT_GQA4_F16_PACK_OVERREAD
    return ((n + 15u) / 16u) * 16u;
#else
    return (n / 16u) * 16u;
#endif
}

static inline uint32_t kont_gqa_vec_add_body16(uint32_t n) {
#ifdef MUTANT_GQA4_VEC_ADD_OVERREAD
    return ((n + 15u) / 16u) * 16u;
#else
    return (n / 16u) * 16u;
#endif
}

/* =========================================================================
 * 2. 4-Query-Head Register-Shared NEON KV Dot & AXPY + F16 Pack + Vec Add
 * ========================================================================= */

#if !defined(__CPROVER__)

#include "cpu_gqa_simd.h"
#include <stddef.h>

static inline void kont_gqa_dot4_q8_0_head_simd(const float *q0, const float *q1,
                                                const float *q2, const float *q3,
                                                const int8_t *k_qs, const uint16_t *k_scales,
                                                uint32_t head_dim, float out4[4]) {
#if defined(KONT_GQA_SIMD_NEON)
    const uint32_t n_groups = head_dim >> 5u;
    float t0 = 0.0f, t1 = 0.0f, t2 = 0.0f, t3 = 0.0f;
    for (uint32_t g = 0u; g < n_groups; ++g) {
        const size_t goff = (size_t)g * 32u;
        const int8_t *kg = k_qs + goff;
        const float sc = kont_gqa_f16_to_f32_scalar(k_scales[g]);
        /* Single DRAM load + int8->f32 unpack shared across all 4 query heads! */
        int8x16_t b0 = vld1q_s8(kg +  0u), b1 = vld1q_s8(kg + 16u);
        int16x8_t l0 = vmovl_s8(vget_low_s8(b0)), h0 = vmovl_s8(vget_high_s8(b0));
        int16x8_t l1 = vmovl_s8(vget_low_s8(b1)), h1 = vmovl_s8(vget_high_s8(b1));
        float32x4_t k0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(l0)));
        float32x4_t k1 = vcvtq_f32_s32(vmovl_s16(vget_high_s16(l0)));
        float32x4_t k2 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(h0)));
        float32x4_t k3 = vcvtq_f32_s32(vmovl_s16(vget_high_s16(h0)));
        float32x4_t k4 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(l1)));
        float32x4_t k5 = vcvtq_f32_s32(vmovl_s16(vget_high_s16(l1)));
        float32x4_t k6 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(h1)));
        float32x4_t k7 = vcvtq_f32_s32(vmovl_s16(vget_high_s16(h1)));

        const float *qs[4] = { q0 + goff, q1 + goff, q2 + goff, q3 + goff };
        float gsums[4];
        for (int qi = 0; qi < 4; ++qi) {
            const float *qg = qs[qi];
            float32x4_t a0 = vfmaq_f32(vmulq_f32(vld1q_f32(qg +  0u), k0), vld1q_f32(qg + 16u), k4);
            float32x4_t a1 = vfmaq_f32(vmulq_f32(vld1q_f32(qg +  4u), k1), vld1q_f32(qg + 20u), k5);
            float32x4_t a2 = vfmaq_f32(vmulq_f32(vld1q_f32(qg +  8u), k2), vld1q_f32(qg + 24u), k6);
            float32x4_t a3 = vfmaq_f32(vmulq_f32(vld1q_f32(qg + 12u), k3), vld1q_f32(qg + 28u), k7);
            float32x4_t acc = vaddq_f32(vaddq_f32(a0, a1), vaddq_f32(a2, a3));
            float lanes[4];
            vst1q_f32(lanes, acc);
            gsums[qi] = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
        }
        t0 = fmaf(gsums[0], sc, t0);
        t1 = fmaf(gsums[1], sc, t1);
        t2 = fmaf(gsums[2], sc, t2);
        t3 = fmaf(gsums[3], sc, t3);
    }
    out4[0] = t0; out4[1] = t1; out4[2] = t2; out4[3] = t3;
#else
    out4[0] = kont_gqa_dot_q8_0_head_simd(q0, k_qs, k_scales, head_dim);
    out4[1] = kont_gqa_dot_q8_0_head_simd(q1, k_qs, k_scales, head_dim);
    out4[2] = kont_gqa_dot_q8_0_head_simd(q2, k_qs, k_scales, head_dim);
    out4[3] = kont_gqa_dot_q8_0_head_simd(q3, k_qs, k_scales, head_dim);
#endif
}

static inline void kont_gqa_axpy4_q8_0_head_simd(float *o0, float *o1, float *o2, float *o3,
                                                 const int8_t *v_qs, const uint16_t *v_scales,
                                                 const float p4[4], uint32_t head_dim) {
#if defined(KONT_GQA_SIMD_NEON)
    const uint32_t hd_groups = head_dim >> 5u;
    for (uint32_t g = 0u; g < hd_groups; ++g) {
        const size_t goff = (size_t)g * 32u;
        const float vs = kont_gqa_f16_to_f32_scalar(v_scales[g]);
        const float32x4_t vp0 = vdupq_n_f32(p4[0] * vs), vp1 = vdupq_n_f32(p4[1] * vs);
        const float32x4_t vp2 = vdupq_n_f32(p4[2] * vs), vp3 = vdupq_n_f32(p4[3] * vs);
        const int8_t *vg = v_qs + goff;
        for (uint32_t off = 0u; off < 32u; off += 16u) {
            int8x16_t b = vld1q_s8(vg + off);
            int16x8_t lo16 = vmovl_s8(vget_low_s8(b)), hi16 = vmovl_s8(vget_high_s8(b));
            float32x4_t vv0 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo16)));
            float32x4_t vv1 = vcvtq_f32_s32(vmovl_s16(vget_high_s16(lo16)));
            float32x4_t vv2 = vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi16)));
            float32x4_t vv3 = vcvtq_f32_s32(vmovl_s16(vget_high_s16(hi16)));
            const size_t d = goff + (size_t)off;
            float *outs[4] = { o0 + d, o1 + d, o2 + d, o3 + d };
            const float32x4_t vps[4] = { vp0, vp1, vp2, vp3 };
            for (int oi = 0; oi < 4; ++oi) {
                float *og = outs[oi];
                float32x4_t vp = vps[oi];
                vst1q_f32(og +  0u, vfmaq_f32(vld1q_f32(og +  0u), vp, vv0));
                vst1q_f32(og +  4u, vfmaq_f32(vld1q_f32(og +  4u), vp, vv1));
                vst1q_f32(og +  8u, vfmaq_f32(vld1q_f32(og +  8u), vp, vv2));
                vst1q_f32(og + 12u, vfmaq_f32(vld1q_f32(og + 12u), vp, vv3));
            }
        }
    }
#else
    kont_gqa_axpy_q8_0_head_simd(o0, v_qs, v_scales, p4[0], head_dim);
    kont_gqa_axpy_q8_0_head_simd(o1, v_qs, v_scales, p4[1], head_dim);
    kont_gqa_axpy_q8_0_head_simd(o2, v_qs, v_scales, p4[2], head_dim);
    kont_gqa_axpy_q8_0_head_simd(o3, v_qs, v_scales, p4[3], head_dim);
#endif
}

static inline void kont_gqa_dot4_f16_head_simd(const float *q0, const float *q1,
                                               const float *q2, const float *q3,
                                               const uint16_t *k, uint32_t head_dim, float out4[4]) {
#if defined(KONT_GQA_SIMD_NEON) && (defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC))
    float32x4_t a0[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
    float32x4_t a1[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
    float32x4_t a2[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
    float32x4_t a3[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
    const float *qs[4] = { q0, q1, q2, q3 };
    uint32_t d = 0u;
    for (; d + 16u <= head_dim; d += 16u) {
        float32x4_t kv0 = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d +  0u)));
        float32x4_t kv1 = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d +  4u)));
        float32x4_t kv2 = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d +  8u)));
        float32x4_t kv3 = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d + 12u)));
        for (int qi = 0; qi < 4; ++qi) {
            a0[qi] = vfmaq_f32(a0[qi], vld1q_f32(qs[qi] + d +  0u), kv0);
            a1[qi] = vfmaq_f32(a1[qi], vld1q_f32(qs[qi] + d +  4u), kv1);
            a2[qi] = vfmaq_f32(a2[qi], vld1q_f32(qs[qi] + d +  8u), kv2);
            a3[qi] = vfmaq_f32(a3[qi], vld1q_f32(qs[qi] + d + 12u), kv3);
        }
    }
    for (; d + 4u <= head_dim; d += 4u) {
        float32x4_t kv = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(k + d)));
        for (int qi = 0; qi < 4; ++qi) a0[qi] = vfmaq_f32(a0[qi], vld1q_f32(qs[qi] + d), kv);
    }
    for (int qi = 0; qi < 4; ++qi) {
        float32x4_t acc = vaddq_f32(vaddq_f32(a0[qi], a1[qi]), vaddq_f32(a2[qi], a3[qi]));
        float lanes[4];
        vst1q_f32(lanes, acc);
        float tot = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
        for (uint32_t dt = d; dt < head_dim; ++dt) tot = fmaf(qs[qi][dt], kont_gqa_f16_to_f32_scalar(k[dt]), tot);
        out4[qi] = tot;
    }
#else
    out4[0] = kont_gqa_dot_f16_head_simd(q0, k, head_dim);
    out4[1] = kont_gqa_dot_f16_head_simd(q1, k, head_dim);
    out4[2] = kont_gqa_dot_f16_head_simd(q2, k, head_dim);
    out4[3] = kont_gqa_dot_f16_head_simd(q3, k, head_dim);
#endif
}

static inline void kont_gqa_axpy4_f16_head_simd(float *o0, float *o1, float *o2, float *o3,
                                                const uint16_t *vt, const float p4[4], uint32_t head_dim) {
#if defined(KONT_GQA_SIMD_NEON) && (defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC))
    const float32x4_t vp0 = vdupq_n_f32(p4[0]), vp1 = vdupq_n_f32(p4[1]);
    const float32x4_t vp2 = vdupq_n_f32(p4[2]), vp3 = vdupq_n_f32(p4[3]);
    uint32_t d = 0u;
    for (; d + 4u <= head_dim; d += 4u) {
        float32x4_t vv = vcvt_f32_f16(vreinterpret_f16_u16(vld1_u16(vt + d)));
        vst1q_f32(o0 + d, vfmaq_f32(vld1q_f32(o0 + d), vp0, vv));
        vst1q_f32(o1 + d, vfmaq_f32(vld1q_f32(o1 + d), vp1, vv));
        vst1q_f32(o2 + d, vfmaq_f32(vld1q_f32(o2 + d), vp2, vv));
        vst1q_f32(o3 + d, vfmaq_f32(vld1q_f32(o3 + d), vp3, vv));
    }
    for (; d < head_dim; ++d) {
        float vv = kont_gqa_f16_to_f32_scalar(vt[d]);
        o0[d] = fmaf(p4[0], vv, o0[d]); o1[d] = fmaf(p4[1], vv, o1[d]);
        o2[d] = fmaf(p4[2], vv, o2[d]); o3[d] = fmaf(p4[3], vv, o3[d]);
    }
#else
    kont_gqa_axpy_f16_head_simd(o0, vt, p4[0], head_dim);
    kont_gqa_axpy_f16_head_simd(o1, vt, p4[1], head_dim);
    kont_gqa_axpy_f16_head_simd(o2, vt, p4[2], head_dim);
    kont_gqa_axpy_f16_head_simd(o3, vt, p4[3], head_dim);
#endif
}

static inline void kont_gqa_dot4_f32_head_simd(const float *q0, const float *q1,
                                               const float *q2, const float *q3,
                                               const float *k, uint32_t head_dim, float out4[4]) {
#if defined(KONT_GQA_SIMD_NEON)
    float32x4_t a0[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
    float32x4_t a1[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
    float32x4_t a2[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
    float32x4_t a3[4] = { vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f), vdupq_n_f32(0.0f) };
    const float *qs[4] = { q0, q1, q2, q3 };
    uint32_t d = 0u;
    for (; d + 16u <= head_dim; d += 16u) {
        float32x4_t kv0 = vld1q_f32(k + d +  0u), kv1 = vld1q_f32(k + d +  4u);
        float32x4_t kv2 = vld1q_f32(k + d +  8u), kv3 = vld1q_f32(k + d + 12u);
        for (int qi = 0; qi < 4; ++qi) {
            a0[qi] = vfmaq_f32(a0[qi], vld1q_f32(qs[qi] + d +  0u), kv0);
            a1[qi] = vfmaq_f32(a1[qi], vld1q_f32(qs[qi] + d +  4u), kv1);
            a2[qi] = vfmaq_f32(a2[qi], vld1q_f32(qs[qi] + d +  8u), kv2);
            a3[qi] = vfmaq_f32(a3[qi], vld1q_f32(qs[qi] + d + 12u), kv3);
        }
    }
    for (; d + 4u <= head_dim; d += 4u) {
        float32x4_t kv = vld1q_f32(k + d);
        for (int qi = 0; qi < 4; ++qi) a0[qi] = vfmaq_f32(a0[qi], vld1q_f32(qs[qi] + d), kv);
    }
    for (int qi = 0; qi < 4; ++qi) {
        float32x4_t acc = vaddq_f32(vaddq_f32(a0[qi], a1[qi]), vaddq_f32(a2[qi], a3[qi]));
        float lanes[4];
        vst1q_f32(lanes, acc);
        float tot = (lanes[0] + lanes[1]) + (lanes[2] + lanes[3]);
        for (uint32_t dt = d; dt < head_dim; ++dt) tot = fmaf(qs[qi][dt], k[dt], tot);
        out4[qi] = tot;
    }
#else
    out4[0] = kont_gqa_dot_f32_head_simd(q0, k, head_dim);
    out4[1] = kont_gqa_dot_f32_head_simd(q1, k, head_dim);
    out4[2] = kont_gqa_dot_f32_head_simd(q2, k, head_dim);
    out4[3] = kont_gqa_dot_f32_head_simd(q3, k, head_dim);
#endif
}

static inline void kont_gqa_axpy4_f32_head_simd(float *o0, float *o1, float *o2, float *o3,
                                                const float *vt, const float p4[4], uint32_t head_dim) {
#if defined(KONT_GQA_SIMD_NEON)
    const float32x4_t vp0 = vdupq_n_f32(p4[0]), vp1 = vdupq_n_f32(p4[1]);
    const float32x4_t vp2 = vdupq_n_f32(p4[2]), vp3 = vdupq_n_f32(p4[3]);
    uint32_t d = 0u;
    for (; d + 4u <= head_dim; d += 4u) {
        float32x4_t vv = vld1q_f32(vt + d);
        vst1q_f32(o0 + d, vfmaq_f32(vld1q_f32(o0 + d), vp0, vv));
        vst1q_f32(o1 + d, vfmaq_f32(vld1q_f32(o1 + d), vp1, vv));
        vst1q_f32(o2 + d, vfmaq_f32(vld1q_f32(o2 + d), vp2, vv));
        vst1q_f32(o3 + d, vfmaq_f32(vld1q_f32(o3 + d), vp3, vv));
    }
    for (; d < head_dim; ++d) {
        float vv = vt[d];
        o0[d] = fmaf(p4[0], vv, o0[d]); o1[d] = fmaf(p4[1], vv, o1[d]);
        o2[d] = fmaf(p4[2], vv, o2[d]); o3[d] = fmaf(p4[3], vv, o3[d]);
    }
#else
    kont_gqa_axpy_f32_head_simd(o0, vt, p4[0], head_dim);
    kont_gqa_axpy_f32_head_simd(o1, vt, p4[1], head_dim);
    kont_gqa_axpy_f32_head_simd(o2, vt, p4[2], head_dim);
    kont_gqa_axpy_f32_head_simd(o3, vt, p4[3], head_dim);
#endif
}

/* 16-Wide ARM64 NEON IEEE-754 F32->F16 KV packer (0-ULP vs kont_pack_f16). */
static inline void kont_gqa_pack_f16_vec_simd(uint16_t *dst, const float *src, uint32_t n) {
    uint32_t i = 0u;
#if defined(KONT_GQA_SIMD_NEON) && (defined(__ARM_FP16_FORMAT_IEEE) || defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC))
    const uint32_t body16 = kont_gqa_pack_f16_body16(n);
    for (; i < body16; i += 16u) {
        uint16x4_t h0 = vreinterpret_u16_f16(vcvt_f16_f32(vld1q_f32(src + i +  0u)));
        uint16x4_t h1 = vreinterpret_u16_f16(vcvt_f16_f32(vld1q_f32(src + i +  4u)));
        uint16x4_t h2 = vreinterpret_u16_f16(vcvt_f16_f32(vld1q_f32(src + i +  8u)));
        uint16x4_t h3 = vreinterpret_u16_f16(vcvt_f16_f32(vld1q_f32(src + i + 12u)));
        vst1q_u16(dst + i + 0u, vcombine_u16(h0, h1));
        vst1q_u16(dst + i + 8u, vcombine_u16(h2, h3));
    }
    for (; i + 4u <= n; i += 4u) {
        vst1_u16(dst + i, vreinterpret_u16_f16(vcvt_f16_f32(vld1q_f32(src + i))));
    }
#endif
    for (; i < n; ++i) dst[i] = kont_pack_f16(src[i]);
}

/* 16-Wide NEON residual vector add (`dst[i] += src[i]`, exact IEEE-754 0-ULP). */
static inline void kont_vec_add_inplace_f32(float *dst, const float *src, size_t n) {
    size_t i = 0u;
#if defined(KONT_GQA_SIMD_NEON)
    for (; i + 16u <= n; i += 16u) {
        vst1q_f32(dst + i +  0u, vaddq_f32(vld1q_f32(dst + i +  0u), vld1q_f32(src + i +  0u)));
        vst1q_f32(dst + i +  4u, vaddq_f32(vld1q_f32(dst + i +  4u), vld1q_f32(src + i +  4u)));
        vst1q_f32(dst + i +  8u, vaddq_f32(vld1q_f32(dst + i +  8u), vld1q_f32(src + i +  8u)));
        vst1q_f32(dst + i + 12u, vaddq_f32(vld1q_f32(dst + i + 12u), vld1q_f32(src + i + 12u)));
    }
    for (; i + 4u <= n; i += 4u) {
        vst1q_f32(dst + i, vaddq_f32(vld1q_f32(dst + i), vld1q_f32(src + i)));
    }
#endif
    for (; i < n; ++i) dst[i] += src[i];
}

#endif /* !defined(__CPROVER__) */

#endif /* KONT_GQA_GROUP4_NEON_H */
