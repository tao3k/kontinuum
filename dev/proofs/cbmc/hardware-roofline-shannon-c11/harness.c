/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Verification Harness:
 * Hardware Roofline Saturation, Warp-Autonomous K-Split SRAM Disjointness,
 * Certificate-Gated Dual-Rate AMX, Shannon Adaptive FR-Spec & Union-Cap Laws.
 *
 * Mirrors `BeyondTransformerEdvm.HardwareRooflineAndShannonBreakthroughLaw`.
 * Every `MUTANT_*` flag injects a concrete business-logic fault that MUST fail
 * with genuine `VERIFICATION FAILED` (never timeout).
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool nondet_bool(void);

static inline uint32_t q4gpu_arena_effective_min_batch(bool has_rec, bool has_moe) {
#ifdef MUTANT_Q4GPU_B1_MOE_REGRESSION
  return has_rec && !has_moe ? 2u : 1u;
#else
  if (has_moe) return 3u;
  if (has_rec) return 2u;
  return 1u;
#endif
}

static inline uint32_t wks_multi3_sram_bytes(uint32_t bm) {
  return 4u * bm * 20u * 2u + 4u * 576u * 2u;
}

static inline uint32_t wks_glu_sram_bytes(uint32_t bm) {
#ifdef MUTANT_WKS_GLU_SRAM_OVERFLOW
  return 8u * 16u * 20u * 2u + 8u * 576u * 2u;
#else
  return 8u * bm * 20u * 2u + 8u * 576u * 2u;
#endif
}

static inline bool wks_kernel_admissible(bool is_glu, uint32_t bm, uint32_t max_sram) {
#ifdef MUTANT_WKS_IGNORE_SRAM_FIREWALL
  return bm == 8u || bm == 16u;
#else
  uint32_t bytes = is_glu ? wks_glu_sram_bytes(bm) : wks_multi3_sram_bytes(bm);
  return bm == 8u && bytes <= max_sram;
#endif
}

static inline bool fp16_amx_speculative_admissible(uint32_t cert_rank, uint32_t B, bool is_lm) {
#ifdef MUTANT_FP16_LEAK_ZERO_ULP
  return B >= 5u && !is_lm;
#elif defined(MUTANT_FP16_LEAK_NARROW_B4)
  return cert_rank == 0u && B >= 3u && !is_lm;
#elif defined(MUTANT_FP16_LEAK_LMHEAD)
  return cert_rank == 0u && B >= 5u;
#else
  return cert_rank == 0u && B >= 5u && !is_lm;
#endif
}

static inline uint32_t shannon_entropy_mbits_from_probs(uint32_t p1_m, uint32_t p2_m) {
  uint32_t p1 = p1_m > 1000u ? 1000u : p1_m;
  uint32_t rem = 1000u - p1;
  uint32_t p2 = p2_m > rem ? rem : p2_m;
  uint32_t base_h =
      p1 >= 950u ? 250u :
      p1 >= 880u ? 600u :
      p1 >= 800u ? 950u :
      p1 >= 700u ? 1200u :
      p1 >= 580u ? 1650u :
      p1 >= 450u ? 2250u : 3200u;
  uint32_t boost = (p1 <= 750u && p2 >= 180u) ? 450u : 0u;
  uint32_t tot = base_h + boost;
#ifdef MUTANT_ENTROPY_UNBOUNDED
  return tot + 1000u;
#else
  return tot > 4000u ? 4000u : tot;
#endif
}

static inline uint32_t shannon_adaptive_frspec_k(
    uint32_t cert_rank, uint32_t live_h, uint32_t emp_p, uint32_t recent_oov, uint32_t base_k) {
#ifdef MUTANT_STICKY_FRSPEC_ON_OOV
  if (cert_rank >= 2u || base_k <= 16384u) return base_k;
  if (cert_rank == 0u && live_h <= 1200u && emp_p >= 650u) {
    return base_k < 16384u ? base_k : 16384u;
  }
  if (cert_rank == 0u && live_h <= 2000u && emp_p >= 450u) {
    return base_k < 32768u ? base_k : 32768u;
  }
#elif defined(MUTANT_FRSPEC_LEAK_ZERO_ULP)
  if (recent_oov > 0u || base_k <= 16384u) return base_k;
  if (live_h <= 1200u && emp_p >= 650u) {
    return base_k < 16384u ? base_k : 16384u;
  }
  if (live_h <= 2000u && emp_p >= 450u) {
    return base_k < 32768u ? base_k : 32768u;
  }
#else
  if (cert_rank >= 2u || recent_oov > 0u || base_k <= 16384u) return base_k;
  if (cert_rank == 0u && live_h <= 1200u && emp_p >= 650u) {
    return base_k < 16384u ? base_k : 16384u;
  }
  if (cert_rank == 0u && live_h <= 2000u && emp_p >= 450u) {
    return base_k < 32768u ? base_k : 32768u;
  }
#endif
  return base_k;
}

static inline uint32_t superwave_saturating_union_cap_pct(
    uint32_t B, uint32_t cert_rank, bool live_h_valid, uint32_t live_h, uint32_t base_pct) {
  if (cert_rank >= 2u || base_pct == 0u || B <= 1u || B > 32u) return 0u;
  uint32_t tier = (live_h_valid && live_h <= 1500u) ? 0u :
                  (live_h_valid && live_h <= 2500u) ? 1u : 2u;
  uint32_t bfl = B == 2u ? 150u :
                 B <= 4u ? 225u :
                 B <= 8u ? (275u + 25u * tier) :
                 B <= 16u ? (350u + 25u * tier) : (425u + 25u * tier);
  uint32_t rbst = cert_rank == 1u ? 25u : 0u;
  uint32_t lim = B <= 16u ? 450u : 500u;
  uint32_t m = base_pct > (bfl + rbst) ? base_pct : (bfl + rbst);
  return m < lim ? m : lim;
}

static inline uint32_t shannon_roofline_union_cap_pct(
    uint32_t B, uint32_t cert_rank, bool live_h_valid, uint32_t live_h, uint32_t base_pct) {
  if (cert_rank >= 2u || base_pct == 0u || B <= 1u || B > 32u) return 0u;
  uint32_t sw = superwave_saturating_union_cap_pct(B, cert_rank, live_h_valid, live_h, base_pct);
  if (cert_rank == 0u && live_h_valid && live_h <= 1200u) {
    uint32_t tf = B == 2u ? 150u : B <= 4u ? 175u : B <= 8u ? 200u : B <= 16u ? 275u : 350u;
    uint32_t lim = B <= 16u ? 450u : 500u;
    uint32_t m = base_pct > tf ? base_pct : tf;
#ifdef MUTANT_SHANNON_UNION_EXCEEDS_SUPERWAVE
    return m + 100u;
#else
    uint32_t c = m < sw ? m : sw;
    return c < lim ? c : lim;
#endif
  }
  return sw;
}

static inline uint32_t shannon_superwave_promote_blk(
    bool res_zm, uint32_t cur_blk, uint32_t max_blk,
    uint32_t emp_p, uint32_t tau8, uint32_t tau16) {
  uint32_t capped = cur_blk < max_blk ? cur_blk : max_blk;
  if (!res_zm) {
#ifdef MUTANT_OVERRAM_PROMOTE_16
    return 16u;
#else
    return capped < 4u ? capped : 4u;
#endif
  }
  if (max_blk >= 16u && emp_p >= 800u && tau8 > 0u && tau16 > 0u &&
      tau16 <= 1950u && 100u * tau16 <= 120u * tau8) {
    return 16u;
  }
  if (max_blk >= 8u && capped > 8u && tau16 > 0u) return 8u;
  if (max_blk >= 8u && capped < 8u && emp_p >= 400u) return 8u;
  return capped;
}

int main(void) {
  /* 1. MoE B=1 anti-regression */
  assert(q4gpu_arena_effective_min_batch(false, true) == 3u);
  assert(q4gpu_arena_effective_min_batch(true, true) == 3u);
  assert(q4gpu_arena_effective_min_batch(true, false) == 2u);
  assert(q4gpu_arena_effective_min_batch(false, false) == 1u);

  /* 2. WKS SRAM 12 KiB firewall + warp-private slice disjointness */
  assert(wks_multi3_sram_bytes(8u) == 5888u);
  assert(wks_glu_sram_bytes(8u) == 11776u);
  assert(wks_kernel_admissible(false, 8u, 12288u));
  assert(wks_kernel_admissible(true, 8u, 12288u));
  assert(!wks_kernel_admissible(true, 16u, 12288u));

  uint32_t sg1 = nondet_uint();
  uint32_t sg2 = nondet_uint();
  if (sg1 < 8u && sg2 < 8u && sg1 != sg2) {
    assert((sg1 * 160u + 160u <= sg2 * 160u) || (sg2 * 160u + 160u <= sg1 * 160u));
    assert((sg1 / 4u != sg2 / 4u) ||
           ((sg1 % 4u) * 576u + 576u <= (sg2 % 4u) * 576u) ||
           ((sg2 % 4u) * 576u + 576u <= (sg1 % 4u) * 576u));
  }

  /* 3. Certificate-gated FP16 AMX fail-closed safety */
  uint32_t rk = nondet_uint();
  uint32_t B = nondet_uint();
  bool is_lm = nondet_bool();
  if (rk <= 3u && B <= 32u) {
    bool ok = fp16_amx_speculative_admissible(rk, B, is_lm);
    if (rk >= 1u) assert(!ok);
    if (B <= 4u) assert(!ok);
    if (is_lm) assert(!ok);
  }
  assert(fp16_amx_speculative_admissible(0u, 8u, false));
  assert(fp16_amx_speculative_admissible(0u, 16u, false));

  /* 4. Shannon entropy bounds & adaptive FR-Spec fail-closed invariants */
  uint32_t p1 = nondet_uint();
  uint32_t p2 = nondet_uint();
  if (p1 <= 1200u && p2 <= 1200u) {
    uint32_t h = shannon_entropy_mbits_from_probs(p1, p2);
    assert(h <= 4000u);
  }

  uint32_t h_in = nondet_uint();
  uint32_t ep = nondet_uint();
  uint32_t oov = nondet_uint();
  uint32_t base_k = nondet_uint();
  if (rk <= 3u && h_in <= 4000u && ep <= 1000u && oov <= 4u &&
      (base_k == 16384u || base_k == 32768u || base_k == 65536u)) {
    uint32_t fk = shannon_adaptive_frspec_k(rk, h_in, ep, oov, base_k);
    assert(fk <= base_k);
    if (rk >= 2u) assert(fk == base_k);
    if (oov > 0u) assert(fk == base_k);
  }
  assert(shannon_adaptive_frspec_k(0u, 900u, 800u, 0u, 65536u) == 16384u);
  assert(shannon_adaptive_frspec_k(0u, 900u, 800u, 1u, 65536u) == 65536u);

  /* 5. Shannon union-cap monotonicity & super-wave Over-RAM fail-closed */
  bool hv = nondet_bool();
  uint32_t bp = nondet_uint();
  if (rk <= 2u && B <= 34u && h_in <= 4000u && bp <= 500u) {
    uint32_t sp = shannon_roofline_union_cap_pct(B, rk, hv, h_in, bp);
    uint32_t sw = superwave_saturating_union_cap_pct(B, rk, hv, h_in, bp);
    assert(sp <= sw);
    if (rk >= 2u) assert(sp == 0u);
  }

  bool zm = nondet_bool();
  uint32_t cur_b = nondet_uint();
  uint32_t max_b = nondet_uint();
  uint32_t t8 = nondet_uint();
  uint32_t t16 = nondet_uint();
  if (cur_b <= 32u && max_b <= 32u && ep <= 1000u && t8 <= 4000u && t16 <= 4000u) {
    uint32_t pb = shannon_superwave_promote_blk(zm, cur_b, max_b, ep, t8, t16);
    if (!zm) assert(pb <= 4u);
    if (zm && max_b >= 16u) assert(pb <= max_b);
  }
  assert(shannon_superwave_promote_blk(true, 8u, 16u, 850u, 1500u, 1750u) == 16u);
  assert(shannon_superwave_promote_blk(true, 16u, 16u, 850u, 1700u, 2490u) == 8u);
  assert(shannon_superwave_promote_blk(false, 8u, 16u, 900u, 1200u, 1500u) <= 4u);

  /* 6. Roofline 200+ tok/s arithmetic witness */
  assert((170u * 1000u) / (938u + 803u) == 97u);
  assert((4000u * 1000u) / 18000u == 222u);
  assert((5500u * 1000u) / 26000u == 211u);
  return 0;
}
