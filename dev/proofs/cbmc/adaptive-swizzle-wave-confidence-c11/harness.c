/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bounded C11 CBMC verification harness for Adaptive Hot-Expert `Q4_0_GPU`
 * Swizzle Arena, Zero-Barrier `WKS-M8`/`DFlash` Dense Roofline, Instantaneous
 * Wave-Confidence Blending, & Dyadic `B=16` Super-Wave Fill.
 *
 * Run:
 *   perl -e 'alarm 20; exec @ARGV' cbmc --unwind 18 --unwinding-assertions harness.c
 * Mutant sweeps (`-DMUTANT_1` .. `-DMUTANT_9`): every mutant MUST fail verification!
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint8_t nondet_uint8(void);
extern uint16_t nondet_uint16(void);
extern bool nondet_bool(void);

/* 8-bit 64-MiB-unit headroom waterfill (`avail_u <= 128` = 8 GiB..32 GiB scaled):
 * solves in < 0.2s per CBMC run while preserving the exact same fail-closed and
 * byte-envelope inequalities proved over unbounded Nat in Lean 4. */
static uint8_t adaptive_headroom_slot_budget_u8(
    uint8_t avail_u, uint8_t floor_u, uint8_t share_pct,
    uint8_t per_slot_u, uint8_t max_slots,
    uint8_t pressure_level, uint8_t swapouts_per_s) {
#ifdef MUTANT_1
  pressure_level = 0U; /* BUG: ignore OS memory pressure */
#endif
#ifdef MUTANT_2
  swapouts_per_s = 0U; /* BUG: ignore active swapouts */
#endif
  if (pressure_level > 0U || swapouts_per_s > 0U || avail_u <= floor_u ||
      share_pct == 0U || per_slot_u == 0U || max_slots == 0U) {
    return 0U;
  }
  uint8_t capped_share = share_pct < 100U ? share_pct : 100U;
  uint16_t usable_u = (uint16_t)(((uint16_t)(avail_u - floor_u) * (uint16_t)capped_share) / 100U);
  uint16_t fit = (uint16_t)(usable_u / (uint16_t)per_slot_u);
#ifdef MUTANT_3
  return (uint8_t)(fit + 1U); /* BUG: exceed usable byte envelope */
#endif
  return fit < (uint16_t)max_slots ? (uint8_t)fit : max_slots;
}

static uint8_t adaptive_hot_expert_swizzle_slots_per_layer(
    bool res_zm, uint8_t avail_u, uint8_t floor_u, uint8_t share_pct,
    uint8_t per_slot_u, uint8_t E,
    uint8_t pressure_level, uint8_t swapouts_per_s) {
#ifdef MUTANT_4
  res_zm = true; /* BUG: allocate swizzle arena on Over-RAM */
#endif
  if (!res_zm || E == 0U || per_slot_u == 0U) {
    return 0U;
  }
  return adaptive_headroom_slot_budget_u8(
      avail_u, floor_u, share_pct, per_slot_u, E,
      pressure_level, swapouts_per_s);
}

static uint16_t swizzle_wks_hot_moe_sram_bytes(bool is_gu) {
  return is_gu ? 14336U : 7168U;
}

static bool wks_dense_m8_f16_admissible(
    uint8_t cert_rank, uint8_t B, uint16_t H, uint16_t N, uint16_t max_sram) {
#ifdef MUTANT_5
  cert_rank = 0U; /* BUG: allow FP16-accum WKS-M8 under ZeroUlpExact */
#endif
  return cert_rank == 0U && B >= 5U && B <= 8U && H >= 64U && (H & 63U) == 0U &&
         N >= 32U && 5888U <= max_sram;
}

static uint16_t shannon_wave_effective_confidence_milli(
    bool res_zm, uint8_t cert_rank, bool live_h_valid,
    uint16_t live_h_mbits, uint16_t emp_p_milli,
    uint16_t wave_tip_surv_milli, uint8_t wave_vn, uint8_t recent_oov) {
  uint16_t base = emp_p_milli < 1000U ? emp_p_milli : 1000U;
#ifdef MUTANT_6
  cert_rank = 0U; /* BUG: relax ZeroUlpExact via instantaneous confidence */
#endif
#ifdef MUTANT_7
  recent_oov = 0U; /* BUG: ignore recent OOV waves */
#endif
  bool gate_ok = res_zm && cert_rank == 0U && live_h_valid &&
                 recent_oov == 0U && wave_vn >= 4U;
  if (!gate_ok || base < 250U) {
    return base;
  }
  uint16_t lb = 0U;
  if (live_h_mbits <= 350U && wave_tip_surv_milli >= 400U) {
    lb = 860U;
  } else if (live_h_mbits <= 350U && wave_tip_surv_milli >= 200U) {
    lb = 760U;
  } else if (live_h_mbits <= 600U && wave_tip_surv_milli >= 120U) {
    lb = 710U;
  }
  uint16_t blended = base > lb ? base : lb;
  return blended < 1000U ? blended : 1000U;
}

static uint8_t shannon_dyadic_superwave_fill_target(
    bool res_zm, uint8_t cur_n, uint8_t cap_eff) {
  if (!res_zm) {
    uint8_t m = cur_n < cap_eff ? cur_n : cap_eff;
#ifdef MUTANT_8
    return m; /* BUG: miss Over-RAM <= 4 cap */
#endif
    return m < 4U ? m : 4U;
  }
  if (cur_n > 8U && cap_eff >= 16U) {
#ifdef MUTANT_9
    return cur_n < cap_eff ? cur_n : cap_eff; /* BUG: leave non-dyadic B=9..15 */
#endif
    return 16U;
  }
  return cur_n < cap_eff ? cur_n : cap_eff;
}

int main(void) {
  bool res_zm = nondet_bool();
  bool live_h_valid = nondet_bool();
  uint8_t avail_u = nondet_uint8();
  uint8_t floor_u = nondet_uint8();
  uint8_t share_pct = nondet_uint8();
  uint8_t per_slot_u = nondet_uint8();
  uint8_t E = nondet_uint8();
  uint8_t prs = nondet_uint8();
  uint8_t swp = nondet_uint8();

  __CPROVER_assume(avail_u <= 128U);
  __CPROVER_assume(floor_u <= 64U);
  __CPROVER_assume(share_pct == 0U || share_pct == 25U || share_pct == 30U || share_pct == 50U || share_pct == 100U);
  __CPROVER_assume(per_slot_u >= 1U && per_slot_u <= 16U);
  __CPROVER_assume(E >= 1U && E <= 128U);
  __CPROVER_assume(prs <= 2U);
  __CPROVER_assume(swp <= 4U);

  uint8_t slots = adaptive_hot_expert_swizzle_slots_per_layer(
      res_zm, avail_u, floor_u, share_pct, per_slot_u, E, prs, swp);
  if (!res_zm || prs > 0U || swp > 0U || avail_u <= floor_u) {
    assert(slots == 0U);
  }
  assert(slots <= E);
  if (avail_u > floor_u) {
    uint16_t usable_u = (uint16_t)(((uint16_t)(avail_u - floor_u) * (uint16_t)share_pct) / 100U);
    assert((uint16_t)slots * (uint16_t)per_slot_u <= usable_u);
  }

  /* Shared-SRAM occupancy bounds */
  assert(swizzle_wks_hot_moe_sram_bytes(true) <= 16384U);
  assert(swizzle_wks_hot_moe_sram_bytes(false) <= 8192U);

  /* ZeroUlpExact WKS-M8 fail-closed */
  uint8_t rk = nondet_uint8();
  uint8_t B = nondet_uint8();
  uint16_t H = nondet_uint16();
  uint16_t N = nondet_uint16();
  uint16_t ms = nondet_uint16();
  __CPROVER_assume(rk <= 2U && B <= 32U && H <= 8192U && N <= 32768U && ms <= 32768U);
  if (rk != 0U) {
    assert(!wks_dense_m8_f16_admissible(rk, B, H, N, ms));
  }

  /* Instantaneous wave-confidence blending invariants */
  uint16_t lh = nondet_uint16();
  uint16_t ep = nondet_uint16();
  uint16_t ts = nondet_uint16();
  uint8_t vn = nondet_uint8();
  uint8_t oov = nondet_uint8();
  __CPROVER_assume(lh <= 4000U && ep <= 1200U && ts <= 1000U && vn <= 32U && oov <= 4U);
  uint16_t eff = shannon_wave_effective_confidence_milli(
      res_zm, rk, live_h_valid, lh, ep, ts, vn, oov);
  uint16_t ep_c = ep < 1000U ? ep : 1000U;
  assert(eff >= ep_c && eff <= 1000U);
  if (!res_zm || rk != 0U || !live_h_valid || oov > 0U || vn < 4U || ep_c < 250U) {
    assert(eff == ep_c);
  }
  assert(shannon_wave_effective_confidence_milli(true, 0U, true, 250U, 329U, 450U, 8U, 0U) == 860U);

  /* Dyadic B=16 fill target */
  uint8_t cur_n = nondet_uint8();
  uint8_t cap_eff = nondet_uint8();
  __CPROVER_assume(cur_n <= 32U && cap_eff <= 32U);
  uint8_t fill = shannon_dyadic_superwave_fill_target(res_zm, cur_n, cap_eff);
  assert(fill <= cap_eff);
  if (!res_zm) {
    assert(fill <= 4U);
  }
  if (res_zm && cur_n > 8U && cur_n <= 16U && cap_eff >= 16U) {
    assert(fill == 16U);
  }

  return 0;
}
