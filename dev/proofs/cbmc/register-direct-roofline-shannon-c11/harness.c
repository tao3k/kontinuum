/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC C11 Bounded Model Checking & 10-Mutant Kill Harness for
 * Zero-`sB` Register-Direct Hardware Roofline Saturation &
 * Shannon Ultra-Low-Entropy Velocity Multiplication
 * (`dev/proofs/cbmc/register-direct-roofline-shannon-c11/harness.c`).
 *
 * Strictly bit-exact with `RegisterDirectRooflineAndShannonVelocityLaw.lean`
 * and `register-direct-roofline-shannon-policy.ss`.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool cond);

static uint32_t umin32(uint32_t a, uint32_t b) { return a < b ? a : b; }
static uint32_t umax32(uint32_t a, uint32_t b) { return a > b ? a : b; }

static uint32_t reg_direct_dense_sram_bytes(bool is_glu, uint32_t bm) {
  if (bm == 0u) return 0u;
#ifdef MUTANT_SRAM_EXCEEDS_12KIB
  return is_glu ? 16384u : 4096u;
#else
  return is_glu ? 8192u : 4096u;
#endif
}

static uint32_t reg_direct_dense_live_gpr_words(bool is_fp16, uint32_t bm) {
#ifdef MUTANT_UNDERCOUNT_FP32_GPRS
  return 22u + bm * 2u;
#else
  return 22u + bm * (is_fp16 ? 2u : 4u);
#endif
}

static bool reg_direct_dense_admissible(
    uint32_t cert_rank, uint32_t B, bool is_fp16, bool is_glu, bool is_lmhead,
    uint32_t max_sram_bytes, uint32_t max_gpr_words) {
#ifdef MUTANT_ALLOW_LMHEAD
  if (B < 3u || B > 16u) return false;
#elif defined(MUTANT_ALLOW_B1_B2)
  if (is_lmhead || B == 0u || B > 16u) return false;
#else
  if (is_lmhead || B < 3u || B > 16u) return false;
#endif
  uint32_t bm = (B <= 8u) ? 8u : 16u;
#ifdef MUTANT_FP16_ALLOW_ZERO_ULP
  bool cert_ok = true;
#else
  bool cert_ok = (!is_fp16) || (cert_rank == 0u);
#endif
  bool sram_ok = reg_direct_dense_sram_bytes(is_glu, bm) <= max_sram_bytes;
#ifdef MUTANT_SKIP_GPR_CHECK
  bool gpr_ok = true;
#else
  bool gpr_ok = reg_direct_dense_live_gpr_words(is_fp16, bm) <= max_gpr_words;
#endif
  return cert_ok && sram_ok && gpr_ok;
}

static bool hot_moe_reg_q40_admissible(
    uint32_t dtype_id, uint32_t B, uint32_t H, uint32_t ff_e) {
#ifdef MUTANT_HOT_MOE_ALLOW_Q4K
  bool dt_ok = (dtype_id == 2u || dtype_id == 12u);
#else
  bool dt_ok = (dtype_id == 2u);
#endif
#ifdef MUTANT_HOT_MOE_ALLOW_B1
  bool b_ok = (B >= 1u && B <= 16u);
#else
  bool b_ok = (B >= 2u && B <= 16u);
#endif
  return dt_ok && b_ok && H > 0u && (H % 32u == 0u) && ff_e > 0u && (ff_e % 32u == 0u);
}

static bool dflash_reg_direct_admissible(
    bool packed_q4gpu, uint32_t bd, uint32_t K, bool is_fp16, uint32_t cert_rank) {
  return packed_q4gpu && (bd == 8u || bd == 16u) && K >= 64u && (K % 64u == 0u) &&
         reg_direct_dense_admissible(cert_rank, bd, is_fp16, false, false, 12288u, 64u);
}

static uint32_t superwave_saturating_union_cap_pct(
    uint32_t B, uint32_t cert_rank, bool live_h_valid, uint32_t live_h_mbits, uint32_t base_pct) {
  if (cert_rank >= 2u || base_pct == 0u || B <= 1u || B > 32u) return 0u;
  uint32_t floor_pct = (B == 2u) ? 150u : (B <= 4u) ? 200u : (B <= 8u) ? 250u : (B <= 16u) ? 325u : 400u;
  uint32_t cap_lim   = (B <= 16u) ? 450u : 500u;
  uint32_t eff_base  = umax32(base_pct, floor_pct);
  uint32_t extra = 0u;
  if (live_h_valid) {
    if (live_h_mbits <= 1500u) extra = 0u;
    else if (live_h_mbits <= 2200u) extra = 50u;
    else if (live_h_mbits <= 3000u) extra = 100u;
    else extra = 150u;
  }
  uint32_t with_cert = (cert_rank == 1u) ? (eff_base + 50u) : eff_base;
  return umin32(cap_lim, with_cert + extra);
}

static uint32_t shannon_roofline_union_cap_pct(
    uint32_t B, uint32_t cert_rank, bool live_h_valid, uint32_t live_h_mbits, uint32_t base_pct) {
  if (cert_rank >= 2u || base_pct == 0u || B <= 1u || B > 32u) return 0u;
  uint32_t sw = superwave_saturating_union_cap_pct(B, cert_rank, live_h_valid, live_h_mbits, base_pct);
  if (cert_rank == 0u && live_h_valid && live_h_mbits <= 1200u) {
    uint32_t tf = (B == 2u) ? 150u : (B <= 4u) ? 175u : (B <= 8u) ? 200u : (B <= 16u) ? 275u : 350u;
    uint32_t lim = (B <= 16u) ? 450u : 500u;
    return umin32(lim, umin32(umax32(base_pct, tf), sw));
  }
  return sw;
}

static uint32_t shannon_ultra_low_entropy_union_cap_pct(
    uint32_t B, uint32_t cert_rank, bool res_zero_miss, bool live_h_valid,
    uint32_t live_h_mbits, uint32_t emp_p_milli, uint32_t base_pct) {
  if (cert_rank >= 2u || base_pct == 0u || B <= 1u || B > 32u) return 0u;
  uint32_t base = shannon_roofline_union_cap_pct(B, cert_rank, live_h_valid, live_h_mbits, base_pct);
#ifdef MUTANT_ULTRA_ALLOW_OVERRAM
  bool gate = (cert_rank == 0u && live_h_valid && live_h_mbits <= 600u && emp_p_milli >= 700u);
#elif defined(MUTANT_ULTRA_ALLOW_ARGMAX)
  bool gate = (res_zero_miss && live_h_valid && live_h_mbits <= 600u && emp_p_milli >= 700u);
#else
  bool gate = (res_zero_miss && cert_rank == 0u && live_h_valid && live_h_mbits <= 600u && emp_p_milli >= 700u);
#endif
  if (gate) {
    uint32_t uf = (B == 2u) ? 125u : (B <= 4u) ? 150u : (B <= 8u) ? 150u : (B <= 16u) ? 200u : 275u;
    return umin32(base, uf);
  }
  return base;
}

static uint32_t shannon_calibrated_superwave_block(
    bool res_zero_miss, uint32_t cur_blk, uint32_t max_blk,
    uint32_t emp_p_milli, uint32_t tau_b8_milli, uint32_t tau_b16_milli) {
  uint32_t capped = umin32(cur_blk, max_blk);
  if (!res_zero_miss) {
#ifdef MUTANT_OVERRAM_BLK16
    return capped;
#else
    return umin32(capped, 4u);
#endif
  }
  if (max_blk >= 16u && emp_p_milli >= 780u && tau_b8_milli > 0u && tau_b16_milli > 0u &&
      tau_b16_milli <= 1950u && tau_b16_milli * 100u <= tau_b8_milli * 125u) {
    return 16u;
  }
  if (max_blk >= 8u && capped > 8u && tau_b16_milli > 0u) return 8u;
  if (max_blk >= 8u && capped < 8u && emp_p_milli >= 400u) return 8u;
  return capped;
}

static uint32_t roofline_to_shannon_effective_toks_x10(
    uint32_t expected_acc_milli, uint32_t wave_ms_x10) {
  if (wave_ms_x10 == 0u) return 0u;
  return (expected_acc_milli * 100u) / wave_ms_x10;
}

int main(void) {
  uint32_t cert_rank = nondet_u32();
  uint32_t B = nondet_u32();
  uint32_t dtype_id = nondet_u32();
  uint32_t H = nondet_u32();
  uint32_t ff_e = nondet_u32();
  uint32_t lh = nondet_u32();
  uint32_t ep = nondet_u32();
  uint32_t bp = nondet_u32();
  uint32_t cb = nondet_u32();
  uint32_t mb = nondet_u32();
  uint32_t t8 = nondet_u32();
  uint32_t t16 = nondet_u32();
  bool is_fp16 = nondet_bool();
  bool is_glu = nondet_bool();
  bool is_lm = nondet_bool();
  bool res_zm = nondet_bool();
  bool lhv = nondet_bool();

  __CPROVER_assume(cert_rank <= 3u);
  __CPROVER_assume(B <= 36u);
  __CPROVER_assume(dtype_id <= 16u);
  __CPROVER_assume(H <= 8192u && ff_e <= 8192u);
  __CPROVER_assume(lh <= 4000u && ep <= 1000u && bp <= 500u);
  __CPROVER_assume(cb <= 32u && mb <= 32u && t8 <= 4000u && t16 <= 4000u);

  /* 1. Zero-sB Register-Direct Dense SRAM, GPR, Certificate & LMHead safety */
  bool adm = reg_direct_dense_admissible(cert_rank, B, is_fp16, is_glu, is_lm, 12288u, 64u);
  if (is_lm) assert(!adm);
  if (B <= 2u || B > 16u) assert(!adm);
  if (is_fp16 && cert_rank >= 1u) assert(!adm);
  if (!is_fp16 && B >= 9u) assert(!adm);
  if (adm) {
    uint32_t bm = (B <= 8u) ? 8u : 16u;
    assert(reg_direct_dense_sram_bytes(is_glu, bm) <= 12288u);
    assert(reg_direct_dense_live_gpr_words(is_fp16, bm) <= 64u);
  }
  assert(reg_direct_dense_admissible(0u, 8u, true, true, false, 12288u, 64u));
  assert(reg_direct_dense_admissible(0u, 16u, true, true, false, 12288u, 64u));
  assert(reg_direct_dense_admissible(2u, 8u, false, true, false, 12288u, 64u));
  assert(!reg_direct_dense_admissible(2u, 16u, false, false, false, 12288u, 64u));

  /* 2. Zero-SRAM Register-Hoisted Q4_0 Hot-MoE safety */
  bool moe_ok = hot_moe_reg_q40_admissible(dtype_id, B, H, ff_e);
  if (dtype_id != 2u || B <= 1u || B > 16u) assert(!moe_ok);
  assert(hot_moe_reg_q40_admissible(2u, 8u, 2816u, 704u));
  assert(!hot_moe_reg_q40_admissible(12u, 8u, 2816u, 704u));

  /* 3. DFlash register-direct safety */
  assert(dflash_reg_direct_admissible(true, 8u, 2816u, false, 2u));
  assert(!dflash_reg_direct_admissible(true, 8u, 2816u, true, 2u));
  assert(dflash_reg_direct_admissible(true, 16u, 2816u, true, 0u));

  /* 4. Shannon ultra-low-entropy speculative union cap monotonicity & fail-closed */
  uint32_t roof_u = shannon_roofline_union_cap_pct(B, cert_rank, lhv, lh, bp);
  uint32_t ultr_u = shannon_ultra_low_entropy_union_cap_pct(B, cert_rank, res_zm, lhv, lh, ep, bp);
  assert(ultr_u <= roof_u);
  if (cert_rank >= 2u) assert(ultr_u == 0u);
  if (!res_zm || cert_rank == 1u) assert(ultr_u == roof_u);
  assert(shannon_ultra_low_entropy_union_cap_pct(8u, 0u, true, true, 250u, 780u, 200u) == 150u);
  assert(shannon_ultra_low_entropy_union_cap_pct(16u, 0u, true, true, 250u, 780u, 275u) == 200u);

  /* 5. Calibrated super-wave Over-RAM fail-closed & self-healing demotion */
  uint32_t blk = shannon_calibrated_superwave_block(res_zm, cb, mb, ep, t8, t16);
  if (!res_zm) assert(blk <= 4u);
  if (res_zm && mb >= 8u && cb > 8u && t16 > 1950u) assert(blk == 8u);

  /* 6. Roofline -> Shannon 200+ tok/s velocity progression */
  assert(roofline_to_shannon_effective_toks_x10(1000u, 102u) < 1000u);
  assert(roofline_to_shannon_effective_toks_x10(3730u, 270u) >= 1380u);
  assert(roofline_to_shannon_effective_toks_x10(4900u, 240u) >= 2040u);
  assert(roofline_to_shannon_effective_toks_x10(6100u, 300u) >= 2030u);

  return 0;
}
