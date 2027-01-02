/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Verification & Semantic Mutant Kill Harness for
 * Single-Stream Super-Wave Roofline Laws
 * (`dev/proofs/cbmc/single-stream-superwave-c11/harness.c`).
 */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

static inline uint32_t min_u32(uint32_t a, uint32_t b) { return a < b ? a : b; }
static inline uint32_t max_u32(uint32_t a, uint32_t b) { return a > b ? a : b; }

static inline uint32_t kmajor_double_buffer_sram_bytes(uint32_t bm, uint32_t sw) {
#ifdef MUTANT_SRAM_UNDERCOUNT
  return bm * 136u + sw * 4608u;
#else
  return 2u * bm * 68u * 2u + sw * 64u * 36u * 2u;
#endif
}

static inline bool kmajor_q40_narrow_admissible(uint32_t B, uint32_t H, uint32_t N) {
#ifdef MUTANT_ADMIT_B1
  return B >= 1u && B <= 16u && H >= 64u && (H % 64u) == 0u && N >= 32u;
#else
  return B >= 3u && B <= 16u && H >= 64u && (H % 64u) == 0u && N >= 32u;
#endif
}

static inline bool superwave_coalesced_moe_admissible(
    bool coal_ready, uint32_t B, uint32_t H, uint32_t K, uint32_t ym_tmp_bytes) {
#ifdef MUTANT_B_OVERFLOW_32
  return coal_ready && B >= 2u && B <= 64u && K > 0u && B * K <= 256u &&
         ym_tmp_bytes >= B * K * H * 4u;
#else
  return coal_ready && B >= 2u && B <= 32u && K > 0u && B * K <= 256u &&
         ym_tmp_bytes >= B * K * H * 4u;
#endif
}

static inline uint32_t superwave_saturating_union_cap_pct(
    uint32_t B, uint32_t cert_rank, bool live_h_valid, uint32_t live_h_mbits, uint32_t base_pct) {
#ifdef MUTANT_CAP_ZEROULP
  if (base_pct == 0u || B <= 1u || B > 32u) return 0u;
#else
  if (cert_rank >= 2u || base_pct == 0u || B <= 1u || B > 32u) return 0u;
#endif
  uint32_t tier = (live_h_valid && live_h_mbits <= 1500u) ? 0u
                : (live_h_valid && live_h_mbits <= 2500u) ? 1u : 2u;
  uint32_t bfl = (B == 2u) ? 150u
               : (B <= 4u) ? 225u
               : (B <= 8u) ? (275u + 25u * tier)
               : (B <= 16u) ? (350u + 25u * tier)
               : (425u + 25u * tier);
  uint32_t rbst = (cert_rank == 1u) ? 25u : 0u;
  uint32_t cap_lim = (B <= 16u) ? 450u : 500u;
#ifdef MUTANT_UNBOUNDED_PCT
  return max_u32(base_pct, bfl + rbst);
#else
  return min_u32(cap_lim, max_u32(base_pct, bfl + rbst));
#endif
}

static inline uint32_t superwave_speculative_union_cap(
    bool res_full, uint32_t fl_spec, uint32_t B, uint32_t K, uint32_t E, uint32_t cap_pct) {
  if (!res_full || fl_spec >= 65536u || B < 2u || B > 32u || K == 0u || cap_pct == 0u) return 0u;
  uint32_t eff_pct = max_u32(100u, min_u32(500u, cap_pct));
  uint32_t raw_cap = (K * eff_pct + 99u) / 100u;
  uint32_t min_cap = K + (K >= 4u ? 2u : 1u);
  uint32_t bounded = max_u32(min_cap, raw_cap);
  uint32_t lim_e = (E > 0u) ? min_u32(bounded, E) : bounded;
  return min_u32(255u, lim_e);
}

static inline uint32_t legacy_frechet_step_milli(uint32_t pi_prev, uint32_t p0, uint32_t emp_p) {
  uint32_t pp = min_u32(1000u, pi_prev);
  uint32_t q0 = min_u32(1000u, p0);
  uint32_t ind = (pp * q0) / 1000u;
  if (emp_p == 0u) return ind;
  uint32_t ep = max_u32(250u, min_u32(920u, emp_p));
  uint32_t cnd = min_u32((pp * ep) / 1000u, q0);
  return min_u32(pp, max_u32(ind, cnd));
}

static inline uint32_t conditional_diffusion_step_milli(
    uint32_t pi_prev, uint32_t p0, uint32_t p1, uint32_t emp_p, uint32_t depth, bool res_zm) {
  uint32_t pp = min_u32(1000u, pi_prev);
  uint32_t q0 = min_u32(1000u, p0);
  uint32_t q1 = min_u32(1000u, p1);
#ifdef MUTANT_OVERRAM_COND_SURV
  if (emp_p == 0u || depth <= 1u) return legacy_frechet_step_milli(pp, q0, emp_p);
#else
  if (!res_zm || emp_p == 0u || depth <= 1u) return legacy_frechet_step_milli(pp, q0, emp_p);
#endif
  uint32_t ep = max_u32(250u, min_u32(920u, emp_p));
#ifdef MUTANT_BIMODAL_BLIND
  bool clear_margin = (q0 >= 120u);
#else
  bool clear_margin = (q0 >= 120u && q0 >= 2u * q1);
#endif
  if (clear_margin && ep > q0) {
    uint32_t blend_p = min_u32(ep, max_u32(q0, (2u * ep + q0) / 3u));
    return min_u32(pp, (pp * blend_p) / 1000u);
  }
  return legacy_frechet_step_milli(pp, q0, emp_p);
}

static inline uint32_t sunk_cost_flat_tile_fill_width(
    bool res_zm, uint32_t best_k, uint32_t added,
    uint32_t tau_base, uint32_t tau_ceil, uint32_t el_base, uint32_t el_ceil, uint32_t c_obs) {
  if (!res_zm || best_k < 3u || added <= best_k) return best_k;
  uint32_t q_ceil = (best_k < 8u && added >= 8u) ? 8u
                  : (best_k < 16u && added >= 16u) ? 16u : best_k;
#ifdef MUTANT_IGNORE_REWARD_GATE
  if (q_ceil > best_k && tau_base > 0u && tau_ceil > 0u &&
      tau_ceil * 1000u <= tau_base * 1060u) {
    return q_ceil;
  }
#else
  if (q_ceil > best_k && tau_base > 0u && tau_ceil > 0u &&
      tau_ceil * 1000u <= tau_base * 1060u &&
      el_ceil * (tau_base + c_obs) > el_base * (tau_ceil + c_obs)) {
    return q_ceil;
  }
#endif
  return best_k;
}

static inline uint32_t dual_block_pass_mode(
    bool res_zm, uint32_t added, uint32_t fork_d, uint32_t p1_f, uint32_t p2_f,
    uint32_t tip_s, uint32_t emp_p, uint32_t t_df, uint32_t t_ver,
    uint32_t max_cap, uint32_t t16, uint32_t t32) {
#ifdef MUTANT_DUAL_OVERRAM
  if (t_ver == 0u || t_df == 0u) return 0u;
#else
  if (!res_zm || t_ver == 0u || t_df == 0u) return 0u;
#endif
  uint32_t ep_c = min_u32(920u, emp_p);
  uint32_t denom = 1000u - ep_c;
  uint32_t base_toks = 1000u + (ep_c * 1000u) / denom;
  if (max_cap >= 24u && added >= 14u && emp_p >= 780u && tip_s >= 250u && t16 > 0u && t32 >= t16) {
    uint32_t extra = min_u32(15000u, (tip_s * 1000u) / denom);
    if ((base_toks + extra) * (t16 + t_df) * 100u >= base_toks * (t32 + 2u * t_df) * 108u) {
      return 2u;
    }
  }
  if (fork_d >= 1u && fork_d <= 5u && p2_f >= 180u && p1_f <= 750u && emp_p >= 500u) {
    uint32_t fgain = min_u32(7000u, (p2_f * 1000u) / denom);
    if ((base_toks + fgain) * (t_ver + t_df) * 100u >= base_toks * (t_ver + 2u * t_df) * 108u) {
      return 1u;
    }
  }
  return 0u;
}

static inline uint32_t superwave_hybrid_tree_cap(
    bool res_zm, bool sw_ready, uint32_t df_n, uint32_t aux_len, uint32_t room) {
  if (room <= 1u) return 1u;
  if (!res_zm) {
#ifdef MUTANT_HYBRID_OVERRAM_32
    return min_u32(room, min_u32(32u, df_n + aux_len));
#else
    return min_u32(room, min_u32(4u, max_u32(df_n, aux_len > 0u ? 1u + aux_len : 1u)));
#endif
  }
  if (sw_ready && aux_len > 0u && df_n >= 2u) {
#ifdef MUTANT_HYBRID_EXCEEDS_32
    return min_u32(room, df_n + aux_len);
#else
    return min_u32(room, min_u32(32u, df_n + aux_len));
#endif
  }
  return min_u32(room, min_u32(16u, max_u32(df_n, aux_len > 0u ? 1u + aux_len : 1u)));
}

static inline bool router_proj_amx_occupancy_admissible(uint32_t B, uint32_t E, uint32_t H) {
#ifdef MUTANT_ROUTER_AMX_UNDEROC
  return H > 0u && (H % 32u) == 0u && B >= 5u;
#else
  return H > 0u && (H % 32u) == 0u && (B >= 17u || (B >= 5u && E >= 512u));
#endif
}

static inline bool wide_verify_pk32_admissible(bool is_glu, bool req_zero_ulp, uint32_t B, uint32_t H, uint32_t N) {
#ifdef MUTANT_PK32_ZEROULP_LIN
  (void)is_glu; (void)req_zero_ulp;
  return B >= 17u && B <= 32u && H >= 64u && (H % 64u) == 0u && N >= 32u;
#else
  return B >= 17u && B <= 32u && H >= 64u && (H % 64u) == 0u && N >= 32u && (is_glu || !req_zero_ulp);
#endif
}

static inline bool compressed_cold_split_admissible(bool emit_q2, bool q3_mma, bool cold_psos, uint32_t B) {
#ifdef MUTANT_COLD_SPLIT_GT16
  return emit_q2 && q3_mma && cold_psos && B >= 2u && B <= 32u;
#else
  return emit_q2 && q3_mma && cold_psos && B >= 2u && B <= 16u;
#endif
}

static inline uint32_t compressed_cold_split_dispatch_count(bool emit_q2, bool q3_mma, bool cold_psos, uint32_t B) {
  if (!emit_q2) return 6u;
  if (compressed_cold_split_admissible(emit_q2, q3_mma, cold_psos, B)) return 10u;
  return q3_mma ? 8u : 6u;
}

static inline uint32_t resident_sunk_cost_rescue_width(
    bool res_zm, bool post_sunk, uint32_t aw, uint32_t p1, uint32_t emp_p,
    uint32_t cal_b2, uint32_t t2, uint32_t t4, uint32_t co) {
#ifdef MUTANT_RESCUE_OVERRAM
  if (!post_sunk || aw < 2u || p1 < 200u || t2 < 1000u) return 1u;
#else
  if (!res_zm || !post_sunk || aw < 2u || p1 < 200u || t2 < 1000u) return 1u;
#endif
  uint32_t eff_cal = max_u32(32768u, min_u32(81920u, cal_b2));
  uint32_t cal_p1 = min_u32(1000u, (p1 * eff_cal) / 65536u);
  if ((1000u + cal_p1) * (1000u + co) >= 1020u * (t2 + co)) return 2u;
  if (aw >= 4u && p1 >= 250u && emp_p >= 550u && t4 >= 1000u) {
    uint32_t ep = min_u32(920u, emp_p);
    uint32_t s2 = (cal_p1 * ep) / 1000u;
    uint32_t s3 = (s2 * ep) / 1000u;
    uint32_t el4 = min_u32(4000u, 1000u + cal_p1 + s2 + s3);
    if (el4 * (1000u + co) >= 1020u * (t4 + co)) return 4u;
  }
  return 1u;
}

int main(void) {
  /* 1. Warp-private column bijection & double-buffered SRAM bounds */
  uint32_t tid = nondet_uint();
  __CPROVER_assume(tid < 256u);
  uint32_t sg = tid / 32u;
  uint32_t lr = (tid % 128u) / 4u;
  uint32_t plane = tid / 128u;
  uint32_t sg_up = sg / 4u;
  uint32_t sg_n = (sg % 4u) * 8u;
  assert(plane == sg_up);
  assert(sg_n <= lr && lr < sg_n + 8u);
  assert(kmajor_double_buffer_sram_bytes(8u, 1u) == 6784u);
  assert(kmajor_double_buffer_sram_bytes(8u, 2u) == 11392u);
  assert(kmajor_double_buffer_sram_bytes(16u, 1u) == 8960u);
  assert(kmajor_double_buffer_sram_bytes(16u, 2u) == 13568u);
  assert(!kmajor_q40_narrow_admissible(1u, 2816u, 9728u));
  assert(kmajor_q40_narrow_admissible(4u, 2816u, 9728u));

  /* 2. Super-Wave B<=32 coalesced MoE bitmask safety, hot-chunk cap & saturating union cap */
  bool cr = nondet_bool();
  uint32_t B = nondet_uint();
  uint32_t H = nondet_uint();
  uint32_t K = nondet_uint();
  uint32_t ym = nondet_uint();
  __CPROVER_assume(B <= 64u && (H == 128u || H == 2816u) && K <= 8u && ym <= 4000000u);
  if (superwave_coalesced_moe_admissible(cr, B, H, K, ym)) {
    assert(B >= 2u && B <= 32u);
    assert(B * K <= 256u);
    uint32_t b = nondet_uint();
    __CPROVER_assume(b < B);
    assert(b < 32u);
    uint32_t mask = (1u << b);
    assert(mask != 0u);
  }
  uint32_t rk = nondet_uint();
  bool lhv = nondet_bool();
  uint32_t lhm = nondet_uint();
  uint32_t bp = nondet_uint();
  __CPROVER_assume(rk <= 3u && lhm <= 4000u && bp <= 600u && B >= 2u && B <= 32u);
  uint32_t pct = superwave_saturating_union_cap_pct(B, rk, lhv, lhm, bp);
  if (rk >= 2u) assert(pct == 0u);
  assert(pct <= 500u);
  if (B <= 16u) assert(pct <= 450u);
  uint32_t ucap8 = superwave_speculative_union_cap(true, 52431u, B, 8u, 128u, pct);
  assert(ucap8 <= 40u);
  assert(ucap8 + (B * 8u) / 16u <= 56u);

  /* 3. Conditional diffusion survival & flat-tile quantum fill */
  uint32_t pp_q = nondet_uint();
  uint32_t p0_q = nondet_uint();
  uint32_t p1_q = nondet_uint();
  uint32_t dep = nondet_uint();
  bool rzm = nondet_bool();
  bool has_ep = nondet_bool();
  __CPROVER_assume(pp_q <= 10u && p0_q <= 10u && p1_q <= 10u && dep <= 8u);
  uint32_t pp = pp_q * 100u;
  uint32_t p0 = p0_q * 100u;
  uint32_t p1 = p1_q * 100u;
  uint32_t ep = has_ep ? 800u : 0u;
  uint32_t nxt = conditional_diffusion_step_milli(pp, p0, p1, ep, dep, rzm);
  assert(nxt <= pp && nxt <= 1000u);
  if (!rzm) assert(nxt == legacy_frechet_step_milli(pp, p0, ep));
  if (p0 < 2u * p1) assert(nxt == legacy_frechet_step_milli(pp, p0, ep));

  uint32_t bk = nondet_uint();
  uint32_t add = nondet_uint();
  uint32_t tb = nondet_uint();
  uint32_t tc = nondet_uint();
  uint32_t eb = nondet_uint();
  uint32_t ec = nondet_uint();
  uint32_t co = nondet_uint();
  __CPROVER_assume(bk <= 16u && add <= 16u && bk <= add &&
                   tb <= 31u && tc <= 31u && eb <= 31u && ec <= 31u && co <= 7u);
  uint32_t fw = sunk_cost_flat_tile_fill_width(rzm, bk, add, tb, tc, eb, ec, co);
  assert(fw >= bk && fw <= add);
  if (fw > bk) {
    assert(ec * (tb + co) > eb * (tc + co));
  }

  /* 4. Dual-block Bellman pass & B<=32 hybrid tree cap */
  uint32_t fd = nondet_uint();
  uint32_t p1f_q = nondet_uint();
  uint32_t p2f_q = nondet_uint();
  uint32_t ts_q = nondet_uint();
  uint32_t mcap = nondet_uint();
  __CPROVER_assume(fd <= 8u && p1f_q <= 10u && p2f_q <= 10u && ts_q <= 10u && mcap <= 32u);
  uint32_t dm = dual_block_pass_mode(
      rzm, add, fd, p1f_q * 100u, p2f_q * 100u, ts_q * 100u, 800u, 4u, 30u, mcap, 25u, 30u);
  assert(dm <= 2u);
  if (!rzm) assert(dm == 0u);
  /* Constructive witnesses for dual-block over-RAM fail-closed and conditional survival */
  assert(dual_block_pass_mode(false, 16u, 2u, 400u, 300u, 600u, 800u, 4u, 30u, 32u, 25u, 30u) == 0u);
  assert(dual_block_pass_mode(true, 16u, 2u, 400u, 300u, 600u, 840u, 200u, 2000u, 32u, 2000u, 2300u) == 2u);
  assert(conditional_diffusion_step_milli(700u, 250u, 50u, 840u, 4u, true) == 450u);
  assert(conditional_diffusion_step_milli(700u, 250u, 50u, 840u, 4u, false) == 250u);
  assert(conditional_diffusion_step_milli(700u, 250u, 200u, 840u, 4u, true) == 250u);

  bool swr = nondet_bool();
  uint32_t dfn = nondet_uint();
  uint32_t aux = nondet_uint();
  uint32_t rm = nondet_uint();
  __CPROVER_assume(dfn <= 32u && aux <= 32u && rm <= 64u);
  uint32_t hc = superwave_hybrid_tree_cap(rzm, swr, dfn, aux, rm);
  assert(hc <= max_u32(1u, rm));
  assert(hc <= 32u);
  if (!rzm) assert(hc <= 4u);

  /* 5. Occupancy-aware router AMX, wide-verify pk_v32, 4-bucket compressed cold split & resident rescue */
  assert(!router_proj_amx_occupancy_admissible(8u, 128u, 2816u));
  assert(!router_proj_amx_occupancy_admissible(16u, 128u, 2816u));
  assert(router_proj_amx_occupancy_admissible(17u, 128u, 2816u));
  assert(router_proj_amx_occupancy_admissible(8u, 512u, 2816u));

  assert(!wide_verify_pk32_admissible(false, true, 24u, 2816u, 4096u));
  assert(wide_verify_pk32_admissible(true, true, 24u, 2816u, 2112u));
  assert(wide_verify_pk32_admissible(false, false, 24u, 2816u, 4096u));
  assert(!wide_verify_pk32_admissible(true, false, 16u, 2816u, 2112u));

  bool eq2 = nondet_bool();
  bool q3m = nondet_bool();
  bool cp = nondet_bool();
  uint32_t bsp = nondet_uint();
  __CPROVER_assume(bsp <= 32u);
  uint32_t nd = compressed_cold_split_dispatch_count(eq2, q3m, cp, bsp);
  assert(nd == 6u || nd == 8u || nd == 10u);
  if (bsp > 16u) assert(!compressed_cold_split_admissible(eq2, q3m, cp, bsp));
  assert(compressed_cold_split_dispatch_count(true, true, true, 8u) == 10u);
  assert(compressed_cold_split_dispatch_count(true, true, true, 24u) == 8u);

  assert(resident_sunk_cost_rescue_width(false, true, 16u, 600u, 850u, 75000u, 1200u, 1600u, 200u) == 1u);
  assert(resident_sunk_cost_rescue_width(true, true, 16u, 350u, 780u, 75000u, 1600u, 1950u, 250u) == 4u);
  uint32_t aw_r = nondet_uint();
  uint32_t p1_r = nondet_uint();
  __CPROVER_assume(aw_r <= 16u && p1_r <= 10u);
  uint32_t rw = resident_sunk_cost_rescue_width(rzm, true, aw_r, p1_r * 100u, 780u, 75000u, 1600u, 1950u, 250u);
  assert(rw == 1u || rw == 2u || rw == 4u);
  assert(rw <= max_u32(1u, aw_r));
  if (!rzm) assert(rw == 1u);
  return 0;
}
