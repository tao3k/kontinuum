/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 Model-Checking Harness for Aligned `uint32` Quad-Shuffle `Q4_0`
 * Hot-MoE Roofline Saturation, Single-Barrier FP32 Hot-MoE, Hyper-Calm Shannon
 * Union/Shortlist Contraction, & Scale-Invariant Renewal-Reward Super-Wave
 * (`dev/proofs/cbmc/quad-shuffle-roofline-renewal-c11/harness.c`).
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

static uint32_t q40_quad_loads_per_row(bool is_quad) {
#ifdef MUTANT_WRONG_QUAD_LOADS
    return is_quad ? 24u : 24u;
#else
    return is_quad ? 9u : 24u;
#endif
}

static bool q40_quad_admissible(uint32_t dt, uint32_t K, uint32_t am, bool is_v16) {
#ifdef MUTANT_SKIP_ALIGN_GUARD
    return is_v16 && dt == 2u && K >= 64u && (K % 64u) == 0u;
#elif defined(MUTANT_ALLOW_Q4K_QUAD)
    return is_v16 && (dt == 2u || dt == 12u) && K >= 64u && (K % 64u) == 0u && (am % 4u) == 0u;
#else
    return is_v16 && dt == 2u && K >= 64u && (K % 64u) == 0u && (am % 4u) == 0u;
#endif
}

static bool hot_moe_fp32_1bar_admissible(uint32_t dt, uint32_t B, uint32_t H, uint32_t ff_e) {
#ifdef MUTANT_ALLOW_B4_1BAR
    return dt == 2u && B >= 4u && B <= 16u && H >= 64u && (H % 64u) == 0u && ff_e >= 64u && (ff_e % 64u) == 0u;
#else
    return dt == 2u && B >= 5u && B <= 16u && H >= 64u && (H % 64u) == 0u && ff_e >= 64u && (ff_e % 64u) == 0u;
#endif
}

static uint32_t shannon_ultra_cap(uint32_t B, uint32_t rk, bool zm, bool lhv,
                                  uint32_t lh, uint32_t ep, uint32_t bp) {
    if (rk >= 2u || bp == 0u || B <= 1u || B > 32u) return 0u;
    uint32_t base = (B <= 8u) ? 200u : (B <= 16u ? 275u : 350u);
    if (bp > base) base = (bp <= 450u ? bp : 450u);
    if (zm && rk == 0u && lhv && lh <= 600u && ep >= 700u) {
        uint32_t uf = (B == 2u) ? 125u : (B <= 8u ? 150u : (B <= 16u ? 200u : 275u));
        return (base < uf) ? base : uf;
    }
    return base;
}

static uint32_t shannon_hyper_calm_ucap(uint32_t B, uint32_t rk, bool zm, bool lhv,
                                        uint32_t lh, uint32_t ep, uint32_t bp) {
#ifdef MUTANT_HYPER_CAP_ZERO_ULP
    if (bp == 0u || B <= 1u || B > 32u) return 0u;
    if (zm && lhv && lh <= 350u && ep >= 820u) return (B <= 8u) ? 125u : 150u;
    return 0u;
#elif defined(MUTANT_HYPER_CAP_OVERRAM)
    if (rk >= 2u || bp == 0u || B <= 1u || B > 32u) return 0u;
    uint32_t ul = shannon_ultra_cap(B, rk, zm, lhv, lh, ep, bp);
    if (rk == 0u && lhv && lh <= 350u && ep >= 820u) {
        uint32_t hc = (B <= 8u) ? 125u : (B <= 16u ? 150u : 225u);
        return (ul < hc) ? ul : hc;
    }
    return ul;
#else
    if (rk >= 2u || bp == 0u || B <= 1u || B > 32u) return 0u;
    uint32_t ul = shannon_ultra_cap(B, rk, zm, lhv, lh, ep, bp);
    if (zm && rk == 0u && lhv && lh <= 350u && ep >= 820u) {
        uint32_t hc = (B <= 8u) ? 125u : (B <= 16u ? 150u : 225u);
        return (ul < hc) ? ul : hc;
    }
    return ul;
#endif
}

static uint32_t shannon_hyper_calm_frspec_k(uint32_t rk, uint32_t lh, uint32_t ep,
                                            uint32_t oov, uint32_t bk) {
#ifdef MUTANT_OOV_FRSPEC_BYPASS
    if (rk >= 2u || bk <= 8192u) return bk;
    if (rk == 0u && lh <= 350u && ep >= 850u) return (bk < 8192u) ? bk : 8192u;
    return bk;
#elif defined(MUTANT_ZERO_ULP_FRSPEC_LEAK)
    if (oov > 0u || bk <= 8192u) return bk;
    if (lh <= 350u && ep >= 850u) return (bk < 8192u) ? bk : 8192u;
    return bk;
#else
    if (rk >= 2u || oov > 0u || bk <= 8192u) return bk;
    if (rk == 0u && lh <= 350u && ep >= 850u) return (bk < 8192u) ? bk : 8192u;
    if (rk == 0u && lh <= 1200u && ep >= 650u) return (bk < 16384u) ? bk : 16384u;
    if (rk == 0u && lh <= 2000u && ep >= 450u) return (bk < 32768u) ? bk : 32768u;
    return bk;
#endif
}

static uint32_t shannon_geo_acc_milli(uint32_t w, uint32_t p) {
    if (w > 32u) w = 32u;
    if (p > 1000u) p = 1000u;
    if (w == 0u) return 0u;
    uint32_t term = 1000u;
    uint32_t acc = 1000u;
    for (uint32_t k = 1u; k < w; ++k) {
        term = (term * p) / 1000u;
        acc += term;
    }
    return acc;
}

static uint32_t shannon_renewal_blk(bool zm, uint32_t cb, uint32_t mb, uint32_t ep,
                                    uint32_t t8, uint32_t t16, uint32_t cd8, uint32_t cd16) {
    if (ep > 1000u) ep = 1000u;
    uint32_t cap = (cb < mb) ? cb : mb;
#ifdef MUTANT_OVERRAM_BLK16
    (void)zm;
    if (mb >= 16u && ep >= 780u) return 16u;
    return cap;
#elif defined(MUTANT_HARDCODE_TAU16_1950)
    if (!zm) return (cap < 4u) ? cap : 4u;
    if (mb >= 16u && ep >= 780u && t8 > 0u && t16 > 0u && t16 <= 1950u) return 16u;
    return (mb >= 8u && cap > 8u) ? 8u : cap;
#elif defined(MUTANT_DROP_HYSTERESIS)
    if (!zm) return (cap < 4u) ? cap : 4u;
    uint64_t c8  = (uint64_t)t8 + (uint64_t)cd8;
    uint64_t c16 = (uint64_t)t16 + (uint64_t)cd16;
    uint64_t en8 = shannon_geo_acc_milli(8u, ep);
    uint64_t en16 = shannon_geo_acc_milli(16u, ep);
    if (mb >= 16u && ep >= 780u && t8 > 0u && t16 > 0u && c8 > 0u && c16 > 0u &&
        en16 * c8 >= en8 * c16) return 16u;
    return cap;
#else
    if (!zm) return (cap < 4u) ? cap : 4u;
    uint64_t c8  = (uint64_t)t8 + (uint64_t)cd8;
    uint64_t c16 = (uint64_t)t16 + (uint64_t)cd16;
    uint64_t en8 = shannon_geo_acc_milli(8u, ep);
    uint64_t en16 = shannon_geo_acc_milli(16u, ep);
    if (mb >= 16u && ep >= 780u && t8 > 0u && t16 > 0u && c8 > 0u && c16 > 0u &&
        en16 * c8 * 100u >= en8 * c16 * 103u) return 16u;
    if (mb >= 8u && cap > 8u && t8 > 0u && t16 > 0u && c8 > 0u && c16 > 0u &&
        en16 * c8 <= en8 * c16) return 8u;
    if (mb >= 8u && cap > 8u && ep < 780u) return 8u;
    if (mb >= 8u && cap < 8u && ep >= 400u) return 8u;
    return cap;
#endif
}

int main(void) {
    /* 1. Quad-shuffle load reduction & alignment/dtype fail-closed */
    assert(q40_quad_loads_per_row(true) == 9u);
    assert(q40_quad_loads_per_row(false) == 24u);
    assert(q40_quad_loads_per_row(true) * 8u < q40_quad_loads_per_row(false) * 4u);

    uint32_t dt = nondet_uint();
    uint32_t K = nondet_uint();
    uint32_t am = nondet_uint();
    bool v16 = nondet_bool();
    __CPROVER_assume(dt <= 16u && K <= 4096u && am <= 16u);
    if (q40_quad_admissible(dt, K, am, v16)) {
        assert(v16 && dt == 2u && K >= 64u && (K % 64u) == 0u && (am % 4u) == 0u);
    }
    assert(!q40_quad_admissible(2u, 2816u, 2u, true));
    assert(!q40_quad_admissible(12u, 2816u, 0u, true));

    /* 2. Single-barrier FP32 Hot-MoE bounds */
    uint32_t B = nondet_uint();
    uint32_t H = nondet_uint();
    uint32_t fe = nondet_uint();
    __CPROVER_assume(B <= 20u && H <= 4096u && fe <= 2048u);
    if (hot_moe_fp32_1bar_admissible(dt, B, H, fe)) {
        assert(dt == 2u && B >= 5u && B <= 16u && H >= 64u && (H % 64u) == 0u);
    }
    assert(!hot_moe_fp32_1bar_admissible(2u, 4u, 2816u, 704u));

    /* 3. Hyper-calm union cap & FR-Spec 8192 fail-closed */
    uint32_t rk = nondet_uint();
    bool zm = nondet_bool();
    bool lhv = nondet_bool();
    uint32_t lh = nondet_uint();
    uint32_t ep = nondet_uint();
    uint32_t bp = nondet_uint();
    uint32_t oov = nondet_uint();
    uint32_t bk = nondet_uint();
    __CPROVER_assume(rk <= 3u && lh <= 4000u && ep <= 1000u && bp <= 500u && oov <= 4u && bk <= 131072u);

    uint32_t hc = shannon_hyper_calm_ucap(B, rk, zm, lhv, lh, ep, bp);
    if (rk >= 2u) assert(hc == 0u);
    if (!zm) assert(hc == shannon_ultra_cap(B, rk, false, lhv, lh, ep, bp));

    uint32_t fk = shannon_hyper_calm_frspec_k(rk, lh, ep, oov, bk);
    if (oov > 0u || rk >= 2u) assert(fk == bk);
    assert(shannon_hyper_calm_frspec_k(0u, 250u, 860u, 0u, 65536u) == 8192u);

    /* 4. Exact finite geometric acceptance & scale-invariant renewal-reward super-wave */
    assert(shannon_geo_acc_milli(1u, 900u) == 1000u);
    assert(shannon_geo_acc_milli(8u, 800u) == 4157u);
    assert(shannon_geo_acc_milli(8u, 850u) == 4841u);
    assert(shannon_geo_acc_milli(16u, 850u) == 6140u);
    assert(shannon_geo_acc_milli(16u, 900u) == 8128u);

    uint32_t cb = nondet_uint();
    uint32_t mb = nondet_uint();
    uint32_t t8 = nondet_uint();
    uint32_t t16 = nondet_uint();
    uint32_t cd8 = nondet_uint();
    uint32_t cd16 = nondet_uint();
    uint32_t sc = nondet_uint();
    __CPROVER_assume(cb <= 32u && mb <= 32u &&
                     t8 <= 2000u && t16 <= 2000u &&
                     cd8 <= 1000u && cd16 <= 1000u && sc >= 1u && sc <= 2u);

    assert(shannon_renewal_blk(false, cb, mb, 850u, t8, t16, cd8, cd16) <= 4u);
    assert(shannon_renewal_blk(zm, cb, mb, 850u, sc * t8, sc * t16, sc * cd8, sc * cd16) ==
           shannon_renewal_blk(zm, cb, mb, 850u, t8, t16, cd8, cd16));
    assert(shannon_renewal_blk(true, 8u, 16u, 850u, 3000u, 3600u, 600u, 700u) == 16u);

    /* Hysteresis gap check: ratio 1.0146 (< 1.03) must NOT promote 8 -> 16 */
    /* At ep=850: en8=4841, en16=6140 (ratio 1.2683); c8=2000, c16=2500 -> ratio 1.25 -> 1.0146 < 1.03 */
    assert(shannon_renewal_blk(true, 8u, 16u, 850u, 1680u, 2120u, 320u, 380u) == 8u);
    assert(shannon_renewal_blk(true, 8u, 16u, 850u, 1700u, 2040u, 320u, 380u) == 16u);
    return 0;
}
