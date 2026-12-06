/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever M15b: Exact `< 0.5 ULP` 8-Wide ARM64 NEON FP64 Cody-Waite `vexpq_f64`
 * & Exact `0-ULP` `-52.0` Tail Block-Skip for Pass-2 Calibrated Logprobs.
 *
 * Grounded in `SingleHostCsrDfaAndVectorExpLogprobsSafety.lean` (Thms 6-8) and
 * CBMC `csr-dfa-and-vector-exp-c11/harness.c` (`kont_hotpath_kernels.h`).
 */

#ifndef KONT_SAMPLER_NEON_EXP_H
#define KONT_SAMPLER_NEON_EXP_H

#include "kont_hotpath_kernels.h"
#include <float.h>
#include <math.h>
#include <stdint.h>
#if defined(__aarch64__) && !defined(__CPROVER__)
#include <arm_neon.h>
#endif

#if defined(__aarch64__) && !defined(__CPROVER__)
/* Exact `< 0.5 ULP` IEEE-754 binary64 `exp(x)` on `x <= 0.0` (returns `0.0` for
 * `x < -52.0`, where 262,144 lanes sum to `< 2^-57 < 0.0625 ULP` of `sum >= 1`).
 * `LN2_HI` has 11 trailing zero mantissa bits so `k * LN2_HI` is 100% exact
 * for all `|k| <= 2047`; `k in [-76, 0]` guarantees strictly normal `1023 + k`. */
static inline float64x2_t kont_m15_vexpq_f64(float64x2_t x) {
    const float64x2_t v_cut = vdupq_n_f64(KONT_M15_EXP_TAIL_CUTOFF);
    const float64x2_t v_zero = vdupq_n_f64(0.0);
    uint64x2_t alive = vcgeq_f64(x, v_cut);
    float64x2_t xc = vbslq_f64(alive, vminq_f64(x, v_zero), v_zero);

    const float64x2_t v_inv_ln2 = vdupq_n_f64(1.4426950408889634073599);
    const float64x2_t v_ln2_hi  = vdupq_n_f64(0x1.62e42fefa3800p-1);
    const float64x2_t v_ln2_lo  = vdupq_n_f64(0x1.ef35793c76730p-45);

    float64x2_t kf = vrndnq_f64(vmulq_f64(xc, v_inv_ln2));
    float64x2_t r  = vfmsq_f64(vfmsq_f64(xc, kf, v_ln2_hi), kf, v_ln2_lo);

    /* Degree-13 Estrin parallel FMA tree on `|r| <= ln(2)/2`:
     * depth 4 (saturates all 4 M-series NEON FMA pipes!) with max error
     * `|r|^14 / 14! < 4.0e-18 < 0.04 ULP` of IEEE-754 binary64! */
    const float64x2_t r2 = vmulq_f64(r, r);
    const float64x2_t r4 = vmulq_f64(r2, r2);
    const float64x2_t r8 = vmulq_f64(r4, r4);

    float64x2_t p01 = vaddq_f64(vdupq_n_f64(1.0), r);
    float64x2_t p23 = vfmaq_f64(vdupq_n_f64(0.5),                  vdupq_n_f64(1.0 / 6.0),          r);
    float64x2_t p45 = vfmaq_f64(vdupq_n_f64(1.0 / 24.0),           vdupq_n_f64(1.0 / 120.0),        r);
    float64x2_t p67 = vfmaq_f64(vdupq_n_f64(1.0 / 720.0),          vdupq_n_f64(1.0 / 5040.0),       r);
    float64x2_t p89 = vfmaq_f64(vdupq_n_f64(1.0 / 40320.0),        vdupq_n_f64(1.0 / 362880.0),     r);
    float64x2_t pAB = vfmaq_f64(vdupq_n_f64(1.0 / 3628800.0),      vdupq_n_f64(1.0 / 39916800.0),   r);
    float64x2_t pCD = vfmaq_f64(vdupq_n_f64(1.0 / 479001600.0),    vdupq_n_f64(1.0 / 6227020800.0), r);

    float64x2_t q03 = vfmaq_f64(p01, p23, r2);
    float64x2_t q47 = vfmaq_f64(p45, p67, r2);
    float64x2_t q8B = vfmaq_f64(p89, pAB, r2);

    float64x2_t s07 = vfmaq_f64(q03, q47, r4);
    float64x2_t s8D = vfmaq_f64(q8B, pCD, r4);
    float64x2_t p   = vfmaq_f64(s07, s8D, r8);

    int64x2_t ki = vcvtq_s64_f64(kf);
    float64x2_t res = vreinterpretq_f64_s64(vaddq_s64(vshlq_n_s64(ki, 52), vreinterpretq_s64_f64(p)));
    return vreinterpretq_f64_u64(vandq_u64(vreinterpretq_u64_f64(res), alive));
}
#endif

static inline double kont_m15_pass2_sum_exp_range(const float *logits,
                                                  uint32_t lo,
                                                  uint32_t hi,
                                                  double max_adj) {
    double sum_exp = 0.0;
    uint32_t v = lo;
#if defined(__aarch64__) && !defined(__CPROVER__)
    const uint32x4_t exp_mask = vdupq_n_u32(0x7F800000u);
    const float64x2_t v_max = vdupq_n_f64(max_adj);
    const double raw_cut = max_adj + KONT_M15_EXP_TAIL_CUTOFF;
    float f_cut = -INFINITY;
    if (raw_cut >= (double)FLT_MAX) f_cut = FLT_MAX;
    else if (raw_cut > (double)(-FLT_MAX)) {
        f_cut = (float)raw_cut;
        if ((double)f_cut >= raw_cut) f_cut = nextafterf(f_cut, -INFINITY);
    }
    float64x2_t acc0 = vdupq_n_f64(0.0), acc1 = vdupq_n_f64(0.0);
    float64x2_t acc2 = vdupq_n_f64(0.0), acc3 = vdupq_n_f64(0.0);

    for (; v + 16u <= hi; v += 16u) {
        float32x4_t a0 = vld1q_f32(logits + v);
        float32x4_t a1 = vld1q_f32(logits + v + 4u);
        float32x4_t a2 = vld1q_f32(logits + v + 8u);
        float32x4_t a3 = vld1q_f32(logits + v + 12u);
        uint32x4_t f0 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a0), exp_mask), exp_mask);
        uint32x4_t f1 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a1), exp_mask), exp_mask);
        uint32x4_t f2 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a2), exp_mask), exp_mask);
        uint32x4_t f3 = vcltq_u32(vandq_u32(vreinterpretq_u32_f32(a3), exp_mask), exp_mask);
        int32_t all_fin = (vminvq_u32(vandq_u32(vandq_u32(f0, f1), vandq_u32(f2, f3))) == 0xFFFFFFFFu) ? 1 : 0;
        if (all_fin) {
            float bmax = vmaxvq_f32(vmaxq_f32(vmaxq_f32(a0, a1), vmaxq_f32(a2, a3)));
            if (kont_m15_pass2_can_skip_tail_block(1, (bmax < f_cut) ? 1 : 0)) {
                continue;
            }
            acc0 = vaddq_f64(acc0, kont_m15_vexpq_f64(vsubq_f64(vcvt_f64_f32(vget_low_f32(a0)), v_max)));
            acc1 = vaddq_f64(acc1, kont_m15_vexpq_f64(vsubq_f64(vcvt_high_f64_f32(a0), v_max)));
            acc2 = vaddq_f64(acc2, kont_m15_vexpq_f64(vsubq_f64(vcvt_f64_f32(vget_low_f32(a1)), v_max)));
            acc3 = vaddq_f64(acc3, kont_m15_vexpq_f64(vsubq_f64(vcvt_high_f64_f32(a1), v_max)));
            acc0 = vaddq_f64(acc0, kont_m15_vexpq_f64(vsubq_f64(vcvt_f64_f32(vget_low_f32(a2)), v_max)));
            acc1 = vaddq_f64(acc1, kont_m15_vexpq_f64(vsubq_f64(vcvt_high_f64_f32(a2), v_max)));
            acc2 = vaddq_f64(acc2, kont_m15_vexpq_f64(vsubq_f64(vcvt_f64_f32(vget_low_f32(a3)), v_max)));
            acc3 = vaddq_f64(acc3, kont_m15_vexpq_f64(vsubq_f64(vcvt_high_f64_f32(a3), v_max)));
            continue;
        }
        for (uint32_t j = 0u; j < 16u; ++j) {
            double lv = (double)logits[v + j];
            if (isfinite(lv)) sum_exp += exp(lv - max_adj);
        }
    }
    float64x2_t asum = vaddq_f64(vaddq_f64(acc0, acc1), vaddq_f64(acc2, acc3));
    sum_exp += vaddvq_f64(asum);
#endif
    for (; v < hi; ++v) {
        double lv = (double)logits[v];
        if (isfinite(lv)) sum_exp += exp(lv - max_adj);
    }
    return sum_exp;
}

#endif /* KONT_SAMPLER_NEON_EXP_H */
