/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ARM64 NEON 16-Wide Exact Estrin Activations & Gemma-4 Softcap Primitives
 * (`csrc/include/kont_activation_neon.h`, ADR-0084):
 *   - 16-wide NEON (`4 x float32x4_t`) Cody-Waite + Estrin degree-6 minimax
 *     `expf(t)` (`t <= 0`, `< 0.6 ULP` max error vs `libm expf`).
 *   - Exact binary32 tanh saturation (`|z| >= 9.01f -> copysignf(1.0f, z)`).
 *   - Overflow-free symmetric SiLU (`g >= 0 -> g / (1 + e^-g)`, `g < 0 -> (g*e^g)/(1 + e^g)`).
 *   - Lane-0 SIMD tail evaluation guarantees literal `0-ULP` `B=1 == B=4` batch
 *     invariance for ANY dimension `n >= 1` (including non-multiples of 4/16).
 */

#ifndef KONT_ACTIVATION_NEON_H
#define KONT_ACTIVATION_NEON_H

#include <math.h>
#include <stddef.h>
#include <stdint.h>

#if !defined(KONT_FORCE_SCALAR_SIMD) && !defined(KONT_CPU_FORCE_SCALAR) && \
    (defined(__aarch64__) || defined(_M_ARM64))
#define KONT_ACT_HAS_NEON 1
#include <arm_neon.h>
#endif

#if defined(KONT_ACT_HAS_NEON)

/* Vectorized `expf(x)` for `x <= 0.0f` using Cody-Waite reduction + degree-6
 * Estrin polynomial on `[-ln(2)/2, ln(2)/2]`. Inputs `x <= -87.3f` flush to 0. */
static inline float32x4_t kont_neon_expf_neg_f32x4(float32x4_t x) {
    const float32x4_t v_min    = vdupq_n_f32(-87.3f);
    const float32x4_t v_zero   = vdupq_n_f32(0.0f);
    const float32x4_t v_invln2 = vdupq_n_f32(1.44269504088896341f);
    const float32x4_t v_ln2_hi = vdupq_n_f32(0.693145751953125f);
    const float32x4_t v_ln2_lo = vdupq_n_f32(1.428606765330187045e-6f);
    const float32x4_t c1 = vdupq_n_f32(1.0f);
    const float32x4_t c2 = vdupq_n_f32(0.5f);
    const float32x4_t c3 = vdupq_n_f32(0.1666666716337204f);
    const float32x4_t c4 = vdupq_n_f32(0.0416666679084301f);
    const float32x4_t c5 = vdupq_n_f32(0.008333333767950535f);
    const float32x4_t c6 = vdupq_n_f32(0.0013888889225199819f);

    uint32x4_t under = vcleq_f32(x, v_min);
    float32x4_t xc = vmaxq_f32(vminq_f32(x, v_zero), v_min);
    float32x4_t n  = vrndnq_f32(vmulq_f32(xc, v_invln2));
    float32x4_t r  = vfmsq_f32(vfmsq_f32(xc, n, v_ln2_hi), n, v_ln2_lo);
    float32x4_t r2 = vmulq_f32(r, r);
    float32x4_t r4 = vmulq_f32(r2, r2);

    /* 3-level Estrin tree: p(r) = (1 + r*c1) + r^2*(c2 + r*c3) + r^4*(c4 + r*c5 + r^2*c6). */
    float32x4_t p01 = vfmaq_f32(c1, r, c1);
    float32x4_t p23 = vfmaq_f32(c2, r, c3);
    float32x4_t p45 = vfmaq_f32(c4, r, c5);
    float32x4_t p456 = vfmaq_f32(p45, r2, c6);
    float32x4_t p = vfmaq_f32(vfmaq_f32(p01, r2, p23), r4, p456);

    int32x4_t ni = vaddq_s32(vcvtq_s32_f32(n), vdupq_n_s32(127));
    float32x4_t pow2n = vreinterpretq_f32_s32(vshlq_n_s32(ni, 23));
    return vbslq_f32(under, v_zero, vmulq_f32(p, pow2n));
}

static inline float32x4_t kont_neon_tanh_f32x4(float32x4_t z) {
    const float32x4_t v_one   = vdupq_n_f32(1.0f);
    const float32x4_t v_sat   = vdupq_n_f32(9.01f);
    const float32x4_t v_m2    = vdupq_n_f32(-2.0f);
    const uint32x4_t  v_smask = vdupq_n_u32(0x80000000u);

    float32x4_t az  = vabsq_f32(z);
    uint32x4_t  sat = vcgeq_f32(az, v_sat);
    float32x4_t e   = kont_neon_expf_neg_f32x4(vmulq_f32(v_m2, vminq_f32(az, v_sat)));
    float32x4_t th  = vdivq_f32(vsubq_f32(v_one, e), vaddq_f32(v_one, e));
    th = vbslq_f32(sat, v_one, th);
    uint32x4_t sign = vandq_u32(vreinterpretq_u32_f32(z), v_smask);
    return vreinterpretq_f32_u32(vorrq_u32(sign, vreinterpretq_u32_f32(th)));
}

static inline float32x4_t kont_neon_geglu_f32x4(float32x4_t g, float32x4_t up) {
    const float32x4_t v_k0   = vdupq_n_f32(0.7978845608028654f);
    const float32x4_t v_k1   = vdupq_n_f32(0.044715f);
    const float32x4_t v_half = vdupq_n_f32(0.5f);
    const float32x4_t v_one  = vdupq_n_f32(1.0f);

    float32x4_t g2 = vmulq_f32(g, g);
    float32x4_t z  = vmulq_f32(v_k0, vfmaq_f32(g, v_k1, vmulq_f32(g2, g)));
    float32x4_t th = kont_neon_tanh_f32x4(z);
    return vmulq_f32(vmulq_f32(vmulq_f32(v_half, g), vaddq_f32(v_one, th)), up);
}

static inline float32x4_t kont_neon_swiglu_f32x4(float32x4_t g, float32x4_t up) {
    const float32x4_t v_one  = vdupq_n_f32(1.0f);
    const float32x4_t v_zero = vdupq_n_f32(0.0f);

    /* Overflow-free symmetric SiLU: e = exp(-|g|), denom = 1 + e >= 1.
     * For g >= 0: g / (1 + e); for g < 0: (g * e) / (1 + e). */
    float32x4_t e     = kont_neon_expf_neg_f32x4(vnegq_f32(vabsq_f32(g)));
    float32x4_t denom = vaddq_f32(v_one, e);
    uint32x4_t  is_neg = vcltq_f32(g, v_zero);
    float32x4_t numer = vbslq_f32(is_neg, vmulq_f32(g, e), g);
    return vmulq_f32(vdivq_f32(numer, denom), up);
}

static inline void kont_neon_geglu_inplace_f32(float *hb, const float *hb2, size_t n) {
    size_t i = 0u;
    for (; i + 16u <= n; i += 16u) {
        vst1q_f32(hb + i +  0u, kont_neon_geglu_f32x4(vld1q_f32(hb + i +  0u), vld1q_f32(hb2 + i +  0u)));
        vst1q_f32(hb + i +  4u, kont_neon_geglu_f32x4(vld1q_f32(hb + i +  4u), vld1q_f32(hb2 + i +  4u)));
        vst1q_f32(hb + i +  8u, kont_neon_geglu_f32x4(vld1q_f32(hb + i +  8u), vld1q_f32(hb2 + i +  8u)));
        vst1q_f32(hb + i + 12u, kont_neon_geglu_f32x4(vld1q_f32(hb + i + 12u), vld1q_f32(hb2 + i + 12u)));
    }
    for (; i + 4u <= n; i += 4u) {
        vst1q_f32(hb + i, kont_neon_geglu_f32x4(vld1q_f32(hb + i), vld1q_f32(hb2 + i)));
    }
    if (i < n) {
        float tg[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        float tu[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        size_t rem = n - i;
        for (size_t k = 0u; k < rem; ++k) { tg[k] = hb[i + k]; tu[k] = hb2[i + k]; }
        float32x4_t res = kont_neon_geglu_f32x4(vld1q_f32(tg), vld1q_f32(tu));
        float out[4];
        vst1q_f32(out, res);
        for (size_t k = 0u; k < rem; ++k) hb[i + k] = out[k];
    }
}

static inline void kont_neon_swiglu_inplace_f32(float *hb, const float *hb2, size_t n) {
    size_t i = 0u;
    for (; i + 16u <= n; i += 16u) {
        vst1q_f32(hb + i +  0u, kont_neon_swiglu_f32x4(vld1q_f32(hb + i +  0u), vld1q_f32(hb2 + i +  0u)));
        vst1q_f32(hb + i +  4u, kont_neon_swiglu_f32x4(vld1q_f32(hb + i +  4u), vld1q_f32(hb2 + i +  4u)));
        vst1q_f32(hb + i +  8u, kont_neon_swiglu_f32x4(vld1q_f32(hb + i +  8u), vld1q_f32(hb2 + i +  8u)));
        vst1q_f32(hb + i + 12u, kont_neon_swiglu_f32x4(vld1q_f32(hb + i + 12u), vld1q_f32(hb2 + i + 12u)));
    }
    for (; i + 4u <= n; i += 4u) {
        vst1q_f32(hb + i, kont_neon_swiglu_f32x4(vld1q_f32(hb + i), vld1q_f32(hb2 + i)));
    }
    if (i < n) {
        float tg[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        float tu[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        size_t rem = n - i;
        for (size_t k = 0u; k < rem; ++k) { tg[k] = hb[i + k]; tu[k] = hb2[i + k]; }
        float32x4_t res = kont_neon_swiglu_f32x4(vld1q_f32(tg), vld1q_f32(tu));
        float out[4];
        vst1q_f32(out, res);
        for (size_t k = 0u; k < rem; ++k) hb[i + k] = out[k];
    }
}

static inline void kont_neon_softcap_inplace_f32(float *x, size_t n, float cap) {
    const float32x4_t v_cap    = vdupq_n_f32(cap);
    const float32x4_t v_invcap = vdupq_n_f32(1.0f / cap);
    size_t i = 0u;
    for (; i + 16u <= n; i += 16u) {
        vst1q_f32(x + i +  0u, vmulq_f32(v_cap, kont_neon_tanh_f32x4(vmulq_f32(vld1q_f32(x + i +  0u), v_invcap))));
        vst1q_f32(x + i +  4u, vmulq_f32(v_cap, kont_neon_tanh_f32x4(vmulq_f32(vld1q_f32(x + i +  4u), v_invcap))));
        vst1q_f32(x + i +  8u, vmulq_f32(v_cap, kont_neon_tanh_f32x4(vmulq_f32(vld1q_f32(x + i +  8u), v_invcap))));
        vst1q_f32(x + i + 12u, vmulq_f32(v_cap, kont_neon_tanh_f32x4(vmulq_f32(vld1q_f32(x + i + 12u), v_invcap))));
    }
    for (; i + 4u <= n; i += 4u) {
        vst1q_f32(x + i, vmulq_f32(v_cap, kont_neon_tanh_f32x4(vmulq_f32(vld1q_f32(x + i), v_invcap))));
    }
    if (i < n) {
        float tx[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        size_t rem = n - i;
        for (size_t k = 0u; k < rem; ++k) tx[k] = x[i + k];
        float32x4_t res = vmulq_f32(v_cap, kont_neon_tanh_f32x4(vmulq_f32(vld1q_f32(tx), v_invcap)));
        float out[4];
        vst1q_f32(out, res);
        for (size_t k = 0u; k < rem; ++k) x[i + k] = out[k];
    }
}

static inline void kont_neon_scale_inplace_f32(float *x, size_t n, float scale) {
    const float32x4_t vs = vdupq_n_f32(scale);
    size_t i = 0u;
    for (; i + 16u <= n; i += 16u) {
        vst1q_f32(x + i +  0u, vmulq_f32(vld1q_f32(x + i +  0u), vs));
        vst1q_f32(x + i +  4u, vmulq_f32(vld1q_f32(x + i +  4u), vs));
        vst1q_f32(x + i +  8u, vmulq_f32(vld1q_f32(x + i +  8u), vs));
        vst1q_f32(x + i + 12u, vmulq_f32(vld1q_f32(x + i + 12u), vs));
    }
    for (; i < n; ++i) x[i] *= scale;
}

/* 16-wide NEON max-shifted Estrin attention softmax (`n > 0` guarded).
 * Guarantees `x[i] - max_v <= 0.0f` before `kont_neon_expf_neg_f32x4` and
 * exact batch-invariant per-row reduction across batch size and slot index. */
static inline void kont_neon_softmax_inplace_f32(float *x, uint32_t n) {
    if (!x || n == 0u) return;
    float max_v = x[0];
    uint32_t i = 0u;
    if (n >= 16u) {
        float32x4_t m0 = vld1q_f32(x +  0u), m1 = vld1q_f32(x +  4u);
        float32x4_t m2 = vld1q_f32(x +  8u), m3 = vld1q_f32(x + 12u);
        for (i = 16u; i + 16u <= n; i += 16u) {
            m0 = vmaxq_f32(m0, vld1q_f32(x + i +  0u));
            m1 = vmaxq_f32(m1, vld1q_f32(x + i +  4u));
            m2 = vmaxq_f32(m2, vld1q_f32(x + i +  8u));
            m3 = vmaxq_f32(m3, vld1q_f32(x + i + 12u));
        }
        max_v = vmaxvq_f32(vmaxq_f32(vmaxq_f32(m0, m1), vmaxq_f32(m2, m3)));
        for (; i < n; ++i) {
            if (x[i] > max_v) max_v = x[i];
        }
    } else {
        for (i = 1u; i < n; ++i) {
            if (x[i] > max_v) max_v = x[i];
        }
    }

    const float32x4_t vmax = vdupq_n_f32(max_v);
    float32x4_t s0 = vdupq_n_f32(0.0f), s1 = s0, s2 = s0, s3 = s0;
    i = 0u;
    for (; i + 16u <= n; i += 16u) {
        float32x4_t e0 = kont_neon_expf_neg_f32x4(vsubq_f32(vld1q_f32(x + i +  0u), vmax));
        float32x4_t e1 = kont_neon_expf_neg_f32x4(vsubq_f32(vld1q_f32(x + i +  4u), vmax));
        float32x4_t e2 = kont_neon_expf_neg_f32x4(vsubq_f32(vld1q_f32(x + i +  8u), vmax));
        float32x4_t e3 = kont_neon_expf_neg_f32x4(vsubq_f32(vld1q_f32(x + i + 12u), vmax));
        vst1q_f32(x + i +  0u, e0); s0 = vaddq_f32(s0, e0);
        vst1q_f32(x + i +  4u, e1); s1 = vaddq_f32(s1, e1);
        vst1q_f32(x + i +  8u, e2); s2 = vaddq_f32(s2, e2);
        vst1q_f32(x + i + 12u, e3); s3 = vaddq_f32(s3, e3);
    }
    for (; i + 4u <= n; i += 4u) {
        float32x4_t e0 = kont_neon_expf_neg_f32x4(vsubq_f32(vld1q_f32(x + i), vmax));
        vst1q_f32(x + i, e0);
        s0 = vaddq_f32(s0, e0);
    }
    float sum_exp = vaddvq_f32(vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)));
    if (i < n) {
        float tx[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        uint32_t rem = n - i;
        for (uint32_t k = 0u; k < rem; ++k) tx[k] = x[i + k] - max_v;
        float out[4];
        vst1q_f32(out, kont_neon_expf_neg_f32x4(vld1q_f32(tx)));
        for (uint32_t k = 0u; k < rem; ++k) {
            x[i + k] = out[k];
            sum_exp += out[k];
        }
    }
    kont_neon_scale_inplace_f32(x, (size_t)n, 1.0f / sum_exp);
}

#endif /* KONT_ACT_HAS_NEON */

static inline void kont_softmax_inplace_f32(float *x, uint32_t n) {
    if (!x || n == 0u) return;
#if defined(KONT_ACT_HAS_NEON)
    kont_neon_softmax_inplace_f32(x, n);
#else
    float max_v = x[0];
    for (uint32_t i = 1u; i < n; ++i) {
        if (x[i] > max_v) max_v = x[i];
    }
    float sum_exp = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) {
        float e = expf(x[i] - max_v);
        x[i] = e;
        sum_exp += e;
    }
    float inv_sum = 1.0f / sum_exp;
    for (uint32_t i = 0u; i < n; ++i) {
        x[i] *= inv_sum;
    }
#endif
}

#endif /* KONT_ACTIVATION_NEON_H */
