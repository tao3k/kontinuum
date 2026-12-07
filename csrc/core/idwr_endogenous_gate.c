/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: Endogenous Self-Gated 8D Epistemic Controller
 * (`csrc/core/idwr_endogenous_gate.c`, `REQ-IDWR-71`, 200-Mutant Milestone!). */

#include "kont_idwr_endogenous_gate.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#define EG8_HAS_NEON 1
#else
#define EG8_HAS_NEON 0
#endif

static double eg8_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static inline float eg8_dot_f32(const float *a, const float *b, uint32_t n) {
#if EG8_HAS_NEON
    float32x4_t acc0 = vdupq_n_f32(0.0f);
    float32x4_t acc1 = vdupq_n_f32(0.0f);
    uint32_t i = 0u;
    for (; i + 8u <= n; i += 8u) {
        acc0 = vfmaq_f32(acc0, vld1q_f32(a + i),      vld1q_f32(b + i));
        acc1 = vfmaq_f32(acc1, vld1q_f32(a + i + 4u), vld1q_f32(b + i + 4u));
    }
    float s = vaddvq_f32(vaddq_f32(acc0, acc1));
    for (; i < n; ++i) s += a[i] * b[i];
    return s;
#else
    float s = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) s += a[i] * b[i];
    return s;
#endif
}

int32_t kont_idwr_endogenous_self_gate(const kont_idwr_spectral_bank_t *sb,
                                       const float *x_f32,
                                       const float *router_wts_b_k,
                                       uint32_t wave_tokens,
                                       uint32_t k_max,
                                       uint32_t escape_thresh_milli,
                                       uint32_t risk_thresh_milli,
                                       uint32_t exit_conf_thresh_milli,
                                       float *out_per_tok_esc_f32,
                                       double out_f64_4[4],
                                       uint64_t out_u64_8[8]) {
    if (!sb || !x_f32 || !router_wts_b_k || !out_f64_4 || !out_u64_8 ||
        wave_tokens == 0u || wave_tokens > 32u || k_max == 0u) return 0;

    const float *vr = NULL;
    uint32_t R = 0u, H = 0u;
    if (!kont_idwr_spectral_bank_raw_vr(sb, &vr, &R, &H) || !vr || R == 0u || H == 0u) return 0;

    double t0 = eg8_now_us();
    double esc_lim  = (double)escape_thresh_milli / 1000.0;
    double risk_lim = (double)risk_thresh_milli   / 1000.0;
    double inv_lnk  = (k_max > 1u) ? (1.0 / log((double)k_max)) : 0.0;

    uint32_t dirty_mask = 0u, n_dirty = 0u;
    uint64_t nan_inf = 0ULL;
    double sum_esc = 0.0, max_esc = 0.0, sum_ent = 0.0, sum_risk = 0.0;

    for (uint32_t b = 0u; b < wave_tokens; ++b) {
        const float *xb = x_f32 + (size_t)b * H;
        double x_sq = (double)eg8_dot_f32(xb, xb, H);
        /* Orthonormal Pythagorean identity: `||x_perp||^2 = ||x||^2 - ||V_r x||^2`!
         * Computes exact `sin(theta_b)` in O(r * H) without even allocating `x_perp`! */
        double z_sq = 0.0;
        for (uint32_t k = 0u; k < R; ++k) {
            double zk = (double)eg8_dot_f32(vr + (size_t)k * H, xb, H);
            z_sq += zk * zk;
        }
        double perp_sq = x_sq - z_sq;
        if (perp_sq < 0.0) perp_sq = 0.0;
        double esc = (x_sq > 1e-12) ? sqrt(perp_sq / x_sq) : 1.0;
        if (!isfinite(esc)) { ++nan_inf; esc = 1.0; }
        if (out_per_tok_esc_f32) out_per_tok_esc_f32[b] = (float)esc;

        /* Normalized Shannon entropy of top-k real router probabilities */
        const float *wb = router_wts_b_k + (size_t)b * k_max;
        double wsum = 0.0;
        for (uint32_t k = 0u; k < k_max; ++k) {
            double w = (wb[k] > 0.0f) ? (double)wb[k] : 0.0;
            wsum += w;
        }
        double ent = 0.0;
        if (wsum > 1e-12 && k_max > 1u) {
            double h_nat = 0.0;
            for (uint32_t k = 0u; k < k_max; ++k) {
                double p = ((wb[k] > 0.0f) ? (double)wb[k] : 0.0) / wsum;
                if (p > 1e-12) h_nat -= p * log(p);
            }
            ent = h_nat * inv_lnk;
            if (ent < 0.0) ent = 0.0;
            if (ent > 1.0) ent = 1.0;
        }
        if (!isfinite(ent)) { ++nan_inf; ent = 1.0; }

        double risk = 0.85 * esc + 0.15 * ent;
        if (esc >= esc_lim || risk >= risk_lim) {
            dirty_mask |= (1u << b);
            ++n_dirty;
        }
        sum_esc  += esc;
        if (esc > max_esc) max_esc = esc;
        sum_ent  += ent;
        sum_risk += risk;
    }

    double wall_us  = eg8_now_us() - t0;
    double mean_esc = sum_esc  / (double)wave_tokens;
    double mean_ent = sum_ent  / (double)wave_tokens;
    double mean_rsk = sum_risk / (double)wave_tokens;
    uint64_t conf_milli = (mean_rsk < 1.0)
        ? (uint64_t)llround(1000.0 * (1.0 - mean_rsk))
        : 0ULL;
    if (conf_milli > 1000ULL) conf_milli = 1000ULL;

    out_f64_4[0] = wall_us;
    out_f64_4[1] = mean_esc;
    out_f64_4[2] = max_esc;
    out_f64_4[3] = mean_ent;

    out_u64_8[0] = (uint64_t)dirty_mask;
    out_u64_8[1] = (uint64_t)n_dirty;
    out_u64_8[2] = (uint64_t)(wave_tokens - n_dirty);
    out_u64_8[3] = conf_milli;
    out_u64_8[4] = (conf_milli >= (uint64_t)exit_conf_thresh_milli) ? 1ULL : 0ULL;
    out_u64_8[5] = 0ULL; /* aux_router_ram_mb == 0 (OpenJev-4B completely eliminated!) */
    out_u64_8[6] = 0ULL; /* anon_slab_bytes == 0 */
    out_u64_8[7] = nan_inf;
    return 1;
}
