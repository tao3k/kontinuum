/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & Mutation Harness for Warp-Autonomous K-Split
 * (`WKS`) `Q4_0` Hot-MoE / `BM=16` Dense Roofline Saturation & Scale-Invariant
 * Dual-Pass Native-`bd=8` -> `B=16` Shannon Super-Wave Drafting
 * (`dev/proofs/cbmc/wks-moe-dual-pass-superwave-c11/harness.c`).
 */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

static uint32_t wks_hot_moe_sram_bytes(bool is_gu, uint32_t bm) {
  uint32_t eff_bm = (bm <= 8u) ? 8u : 16u;
  uint32_t sa1 = eff_bm * 20u * 2u;
  uint32_t sb1 = 16u * 36u * 2u;
  return is_gu ? (8u * sa1 + 8u * sb1) : (4u * sa1 + 4u * sb1);
}

static bool wks_hot_moe_admissible(bool is_gu, uint32_t dt, uint32_t B,
                                   uint32_t H, uint32_t ff_e, uint32_t max_sram) {
#ifdef MUTANT_ALLOW_NON_Q40_WKS
  (void)dt;
  bool dt_ok = true;
#else
  bool dt_ok = (dt == 2u);
#endif
#ifdef MUTANT_IGNORE_SRAM_CAP
  (void)max_sram;
  bool sram_ok = true;
#else
  bool sram_ok = (wks_hot_moe_sram_bytes(is_gu, B) <= max_sram);
#endif
  return dt_ok && B >= 5u && B <= 16u &&
         H >= 64u && (H % 64u == 0u) &&
         ff_e >= 64u && (ff_e % 64u == 0u) &&
         sram_ok;
}

static uint32_t wks_dense_m16_sram_bytes(bool is_glu) {
  return is_glu ? 14336u : 7168u;
}

static bool wks_dense_m16_admissible(bool is_glu, uint32_t rk, uint32_t B,
                                     uint32_t H, uint32_t N, uint32_t max_sram) {
#ifdef MUTANT_ALLOW_ZERO_ULP_M16
  (void)rk;
  bool rk_ok = true;
#else
  bool rk_ok = (rk == 0u);
#endif
#ifdef MUTANT_ALLOW_B8_M16
  bool b_ok = (B >= 8u && B <= 16u);
#else
  bool b_ok = (B >= 9u && B <= 16u);
#endif
  return rk_ok && b_ok &&
         H >= 64u && (H % 64u == 0u) &&
         N >= 32u &&
         wks_dense_m16_sram_bytes(is_glu) <= max_sram;
}

static uint32_t shannon_geo_acc_milli(uint32_t width, uint32_t emp_p) {
  uint32_t w = (width > 32u) ? 32u : width;
  uint32_t p = (emp_p > 1000u) ? 1000u : emp_p;
  if (w == 0u) return 0u;
  uint32_t term = 1000u, acc = 1000u;
  for (uint32_t k = 1u; k < w; ++k) {
    term = (term * p) / 1000u;
    acc += term;
  }
  return acc;
}

static uint32_t dual_pass_fork_gain_milli(uint32_t fd, uint32_t pp, uint32_t p2,
                                          uint32_t ep, uint32_t bd) {
  if (fd == 0u || fd >= bd || bd > 16u || p2 == 0u) return 0u;
  uint32_t pfx = (pp > 1000u) ? 1000u : pp;
  uint32_t q2  = (p2 > 1000u) ? 1000u : p2;
  uint32_t pfk = (pfx * q2) / 1000u;
  uint32_t rem = bd - fd;
  uint32_t ben = shannon_geo_acc_milli(rem, ep);
  return (pfk * ben) / 1000u;
}

static uint32_t dual_pass_cascade_gain_milli(uint32_t ts, uint32_t epc, uint32_t ext) {
  if (ts == 0u || ext == 0u) return 0u;
  uint32_t tip = (ts > 1000u) ? 1000u : ts;
  uint32_t e   = (ext > 16u) ? 16u : ext;
  uint32_t cen = shannon_geo_acc_milli(e, epc);
  return (tip * cen) / 1000u;
}

static bool renewal_gain_admissible(uint32_t b_rew, uint32_t c_rew,
                                    uint32_t b_cost, uint32_t c_cost) {
#ifdef MUTANT_DROP_HYSTERESIS
  return b_cost > 0u && c_cost > 0u && (c_rew * b_cost >= b_rew * c_cost);
#else
  return b_cost > 0u && c_cost > 0u && (c_rew * b_cost * 100u >= b_rew * c_cost * 103u);
#endif
}

static uint32_t dual_pass_superwave_mode(
    bool res_zm, uint32_t bd, uint32_t vn, uint32_t max_cap, uint32_t fd,
    uint32_t pp, uint32_t p1, uint32_t p2, uint32_t ts,
    uint32_t ep, uint32_t epc,
    uint32_t t8, uint32_t t16, uint32_t cd1, uint32_t cd2f, uint32_t cd2c) {
#ifdef MUTANT_ALLOW_OVERRAM_DUAL_PASS
  (void)res_zm;
  bool zm_ok = true;
#else
  bool zm_ok = res_zm;
#endif
#ifdef MUTANT_HARDCODED_TAU16_CEILING
  if (t16 > 400u) return 0u;
#endif
  if (!zm_ok || bd != 8u || vn < 4u || vn > 8u || max_cap < 16u || t8 == 0u || t16 == 0u)
    return 0u;
  uint32_t base_en = shannon_geo_acc_milli(vn, ep);
  uint32_t t_base  = t8 + cd1;
  uint32_t fk_gain = dual_pass_fork_gain_milli(fd, pp, p2, ep, bd);
  uint32_t t_fork  = t16 + cd1 + cd2f;
  bool fk_ok = (fd >= 1u && fd <= 5u && p2 >= 180u && p1 <= 750u && fk_gain > 0u &&
                renewal_gain_admissible(base_en, base_en + fk_gain, t_base, t_fork));
  uint32_t cs_gain = dual_pass_cascade_gain_milli(ts, epc, 8u);
  uint32_t t_casc  = t16 + cd1 + cd2c;
  bool cs_ok = (ts >= 220u && epc >= 550u && cs_gain > 0u &&
                renewal_gain_admissible(base_en, base_en + cs_gain, t_base, t_casc));
  if (fk_ok && cs_ok) {
    return ((base_en + fk_gain) * t_casc >= (base_en + cs_gain) * t_fork) ? 1u : 2u;
  }
  if (fk_ok) return 1u;
  if (cs_ok) return 2u;
  return 0u;
}

static uint32_t dual_pass_verify_cap(bool res_zm, uint32_t mode, uint32_t vn, uint32_t max_cap) {
  if (!res_zm) {
    uint32_t m = (vn < max_cap) ? vn : max_cap;
#ifdef MUTANT_OVERRAM_VERIFY_CAP_16
    return m;
#else
    return (m < 4u) ? m : 4u;
#endif
  }
#ifdef MUTANT_ZERO_SLACK_CAP8_TRAP
  (void)mode;
  return (vn < max_cap) ? vn : max_cap;
#else
  if ((mode == 1u || mode == 2u) && max_cap >= 16u) {
    return (max_cap < 16u) ? max_cap : 16u;
  }
  return (vn < max_cap) ? vn : max_cap;
#endif
}

static uint32_t effective_toks_x10(uint32_t base_en, uint32_t extra_en, uint32_t wave_ms_x10) {
  if (wave_ms_x10 == 0u) return 0u;
  return (uint32_t)((((uint64_t)base_en + (uint64_t)extra_en) * 100u) / (uint64_t)wave_ms_x10);
}

int main(void) {
  /* 1. Concrete exact SRAM, gain, mode, and >200 tok/s Roofline -> Shannon witnesses */
  assert(wks_hot_moe_sram_bytes(false, 8u) == 5888u);
  assert(wks_hot_moe_sram_bytes(false, 16u) == 7168u);
  assert(wks_hot_moe_sram_bytes(true, 8u) == 11776u);
  assert(wks_hot_moe_sram_bytes(true, 16u) == 14336u);
  assert(wks_dense_m16_sram_bytes(false) == 7168u);
  assert(wks_dense_m16_sram_bytes(true) == 14336u);

  assert(wks_hot_moe_admissible(true, 2u, 16u, 2816u, 704u, 16384u));
  assert(!wks_hot_moe_admissible(true, 12u, 16u, 2816u, 704u, 16384u));
  assert(!wks_hot_moe_admissible(true, 2u, 16u, 2816u, 704u, 8192u));

  assert(wks_dense_m16_admissible(false, 0u, 16u, 2816u, 2816u, 16384u));
  assert(!wks_dense_m16_admissible(false, 2u, 16u, 2816u, 2816u, 16384u));
  assert(!wks_dense_m16_admissible(false, 0u, 8u, 2816u, 2816u, 16384u));

  assert(dual_pass_fork_gain_milli(1u, 1000u, 380u, 750u, 8u) == 1315u);
  assert(dual_pass_cascade_gain_milli(450u, 850u, 8u) == 2178u);
  assert(dual_pass_superwave_mode(true, 8u, 8u, 16u, 1u, 1000u, 550u, 380u, 150u,
                                  750u, 750u, 260u, 300u, 0u, 42u, 48u) == 1u);
  assert(dual_pass_superwave_mode(true, 8u, 8u, 16u, 0u, 900u, 900u, 50u, 450u,
                                  850u, 850u, 260u, 300u, 0u, 42u, 48u) == 2u);
  /* Hysteresis deadband check: ~1.3% net gain MUST stay 0 (requires >= 3%) */
  assert(dual_pass_superwave_mode(true, 8u, 8u, 16u, 0u, 900u, 900u, 50u, 450u,
                                  850u, 850u, 260u, 324u, 0u, 42u, 48u) == 0u);
  /* Anti-hardcode ceiling check: rescaled 2x latency (t16=600 > 400) MUST still select mode 2 */
  assert(dual_pass_superwave_mode(true, 8u, 8u, 16u, 0u, 900u, 900u, 50u, 450u,
                                  850u, 850u, 520u, 600u, 0u, 84u, 96u) == 2u);
  assert(dual_pass_verify_cap(true, 1u, 8u, 16u) == 16u);
  assert(dual_pass_verify_cap(true, 2u, 8u, 16u) == 16u);
  assert(dual_pass_verify_cap(false, 2u, 8u, 16u) == 4u);
  assert(effective_toks_x10(4841u, 2178u, 345u) == 2034u);

  /* 2. Symbolic bounded safety & exact multiplicative scale-invariance check */
  bool is_gu = nondet_bool();
  bool is_glu = nondet_bool();
  bool zm = nondet_bool();
  uint32_t dt = nondet_uint();
  uint32_t rk = nondet_uint();
  uint32_t B = nondet_uint();
  uint32_t cap = nondet_uint();
  __CPROVER_assume(dt <= 16u && rk <= 3u && B <= 32u && cap <= 32768u);

  if (dt != 2u) {
    assert(!wks_hot_moe_admissible(is_gu, dt, B, 2816u, 704u, cap));
  }
  if (wks_hot_moe_sram_bytes(is_gu, B) > cap) {
    assert(!wks_hot_moe_admissible(is_gu, 2u, B, 2816u, 704u, cap));
  }
  if (rk != 0u || B < 9u || B > 16u) {
    assert(!wks_dense_m16_admissible(is_glu, rk, B, 2816u, 2816u, cap));
  }

  uint32_t mc = nondet_uint();
  uint32_t t8 = nondet_uint();
  uint32_t t16 = nondet_uint();
  uint32_t cd1 = nondet_uint();
  uint32_t cd2f = nondet_uint();
  uint32_t cd2c = nondet_uint();
  uint32_t sc = nondet_uint();
  __CPROVER_assume(mc == 8u || mc == 16u || mc == 32u);
  __CPROVER_assume(t8 >= 100u && t8 <= 220u && t16 >= 100u && t16 <= 280u);
  __CPROVER_assume(cd1 <= 50u && cd2f <= 50u && cd2c <= 50u);
  __CPROVER_assume(sc == 1u || sc == 2u);

  uint32_t m1 = dual_pass_superwave_mode(zm, 8u, 8u, mc, 1u, 1000u, 550u, 380u, 450u,
                                         750u, 850u, t8, t16, cd1, cd2f, cd2c);
  uint32_t m2 = dual_pass_superwave_mode(zm, 8u, 8u, mc, 1u, 1000u, 550u, 380u, 450u,
                                         750u, 850u, sc * t8, sc * t16, sc * cd1, sc * cd2f, sc * cd2c);
  assert(m1 <= 2u);
  assert(m1 == m2); /* Exact scale invariance under positive multiplicative rescaling */
  if (!zm) {
    assert(m1 == 0u);
    assert(dual_pass_verify_cap(false, 2u, 8u, mc) <= 4u);
  }
  return 0;
}
