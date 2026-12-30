/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC C11 Bounded Model Checking & Fault-Injection Mutant Suite for
 * Surge Wave-Union Parity, Concurrent DAG Admission, Mid-Turn Zero-NVMe
 * Tier-2 -> Surge Blit Promotion, Calm Working-Set Surge Sizing, and
 * Partial-Surge Anti-Cliff Governance (`SWU-1..SWU-5`).
 *
 * Mirrors `BeyondTransformerEdvm/SurgeWaveUnionDagAndMidturnBlitLaw.lean`
 * and `runtime/wavefront/features/elastic-wavefront-moe/surge-wave-union-dag-policy.ss`.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool nondet_bool(void);

static uint32_t u32_min(uint32_t a, uint32_t b) { return a < b ? a : b; }
static uint32_t u32_max(uint32_t a, uint32_t b) { return a > b ? a : b; }

static uint32_t swu_coalesced_spec_floor_q16(
    uint32_t cert_rank, uint32_t res_floor_q16, uint32_t batch, bool surge_1cb) {
#ifdef MUTANT_1
  /* Fault: pass legacy res_floor_q16 (45430) on Surge BoundedKl instead of 39322 */
  if (batch > 16u || cert_rank >= 2u || res_floor_q16 >= 65536u) return 65536u;
  return u32_max(39322u, u32_min(65536u, res_floor_q16));
#else
  if (batch > 16u || cert_rank >= 2u || res_floor_q16 >= 65536u) {
    return 65536u;
  }
  if (surge_1cb) {
    if (batch >= 2u || (cert_rank == 0u && res_floor_q16 < 52429u)) return 39322u;
    return u32_max(52429u, u32_min(65536u, res_floor_q16));
  }
  return u32_max(39322u, u32_min(65536u, res_floor_q16));
#endif
}

static uint32_t swu_surge_spec_union_cap(
    bool surge_1cb, uint32_t fl_spec_q16, uint32_t batch,
    uint32_t top_k, uint32_t eff_cap, uint32_t n_experts, uint32_t cap_pct) {
#ifdef MUTANT_2
  /* Fault: forget ZeroUlpExact immunity (`fl_spec_q16 >= 65536` still pruned) */
  if (!surge_1cb || batch < 2u || batch > 16u ||
      top_k == 0u || eff_cap == 0u || n_experts == 0u || cap_pct == 0u) {
    return 0u;
  }
#else
  if (!surge_1cb || fl_spec_q16 >= 65536u || batch < 2u || batch > 16u ||
      top_k == 0u || eff_cap == 0u || n_experts == 0u || cap_pct == 0u) {
    return 0u;
  }
#endif
  uint32_t eff_pct = u32_max(100u, u32_min(300u, cap_pct));
  uint32_t raw_cap = (top_k * eff_pct + 99u) / 100u;
  uint32_t min_cap = top_k + (top_k >= 4u ? 2u : 1u);
  uint32_t b_step  = (top_k + 3u) / 4u;
  uint32_t b_bud   = top_k + (batch - 1u) * b_step;
  uint32_t bounded = u32_max(min_cap, u32_min(raw_cap, b_bud));
  uint32_t lim_eff = u32_min(bounded, u32_min(eff_cap, n_experts));
  return u32_min(255u, lim_eff);
}

static bool swu_surge_lmhead_tail_fuse_admissible(
    uint32_t batch, uint32_t cap, uint32_t n_experts,
    bool surge_1cb, bool full_mode, uint32_t consec_clean) {
#ifdef MUTANT_3
  /* Fault: admit partial Surge LM-head fuse on prefill B > 16 */
  if (surge_1cb) return true;
#endif
  if (batch == 1u) return true;
  if (n_experts > 0u && cap >= n_experts) return true;
  return surge_1cb && batch >= 1u && batch <= 16u && (full_mode || consec_clean >= 1u);
}

static bool swu_surge_concurrent_dag_admissible(
    bool dag_enabled, bool ok_tpl, uint32_t batch,
    uint32_t cap, uint32_t n_experts, bool surge_1cb) {
#ifdef MUTANT_4
  /* Fault: ignore ok_tpl template check */
  return dag_enabled && batch >= 1u && batch <= 16u &&
         ((n_experts > 0u && cap >= n_experts) || surge_1cb);
#else
  return dag_enabled && ok_tpl && batch >= 1u && batch <= 16u &&
         ((n_experts > 0u && cap >= n_experts) || surge_1cb);
#endif
}

static uint32_t swu_midturn_t2_blit_action(
    bool slab_closed, bool is_prefill, bool in_tier1, bool in_surge, bool t2_inflight,
    uint32_t batch, uint32_t pressure_level, uint32_t swapout_pps,
    uint32_t surge_cap, uint32_t surge_live,
    uint32_t t2_slot, uint32_t stage_cap, uint32_t t2_gpu_ep, uint32_t comp_ep,
    uint32_t wave_blits, uint32_t max_wave_blits,
    uint32_t cand_aff, uint32_t vic_aff, uint32_t hyst_pct) {
#ifdef MUTANT_5
  /* Fault: skip QSBR GPU epoch check `comp_ep < t2_gpu_ep` */
  if (slab_closed || is_prefill || in_tier1 || in_surge || t2_inflight ||
      batch < 1u || batch > 8u || pressure_level > 0u || swapout_pps > 0u ||
      surge_cap == 0u || t2_slot >= stage_cap || wave_blits >= max_wave_blits) {
    return 0u;
  }
#else
  if (slab_closed || is_prefill || in_tier1 || in_surge || t2_inflight ||
      batch < 1u || batch > 8u || pressure_level > 0u || swapout_pps > 0u ||
      surge_cap == 0u || t2_slot >= stage_cap || comp_ep < t2_gpu_ep ||
      wave_blits >= max_wave_blits) {
    return 0u;
  }
#endif
  if (surge_live < surge_cap) return 1u;
  if (surge_cap >= 8u && wave_blits < u32_min(2u, max_wave_blits) &&
      cand_aff > 0u &&
      (uint64_t)cand_aff * 100ull >= (uint64_t)vic_aff * (uint64_t)(100u + hyst_pct)) {
    return 2u;
  }
  return 0u;
}

static uint32_t swu_working_set_surge_target(
    uint32_t scap, uint32_t base_cap, uint32_t n_experts,
    uint32_t top_k, uint32_t observed_max_c, bool has_spec_drafter) {
  if (scap == 0u || observed_max_c == 0u) return 0u;
  uint32_t k_min    = (top_k == 0u) ? 1u : top_k;
  uint32_t ws_pct   = has_spec_drafter ? 50u : 40u;
  uint32_t ws_floor = (n_experts * ws_pct + 99u) / 100u;
  uint32_t ws_extra = (base_cap < ws_floor) ? (ws_floor - base_cap) : 0u;
  uint32_t obs_need = observed_max_c + k_min * 2u;
  uint32_t k_ws     = k_min * 4u;
  uint32_t target   = u32_max(obs_need, u32_max(k_ws, ws_extra));
#ifdef MUTANT_6
  /* Fault: return target without clamping to OEH-1 scap */
  return target;
#else
  return u32_min(scap, target);
#endif
}

static uint32_t swu_partial_surge_cert_next_packed(
    bool asym_root_exact, bool partial_surge, bool in_protected_span, bool fresh,
    uint32_t cur_gov_rank, uint32_t caller_floor_rank, uint32_t calm_dwell,
    uint32_t h_mbits, uint32_t margin_milli) {
  if (!(asym_root_exact && partial_surge && !in_protected_span && caller_floor_rank < 2u)) {
    return 65535u;
  }
  uint32_t c = u32_min(2u, cur_gov_rank);
  uint32_t f = u32_min(2u, caller_floor_rank);
  uint32_t dw = calm_dwell;
  if (!fresh) {
#ifdef MUTANT_7
    /* Fault: stale sensor stays at ArgmaxInvariant (1) instead of fail-closed ZeroUlpExact (2) */
    return 1u + 1u * 4u;
#else
    return 2u + 2u * 4u;
#endif
  }
  if (h_mbits > 3500u || margin_milli < 250u) {
    uint32_t tgt = u32_max(f, 1u);
    return tgt + tgt * 4u;
  }
  if (h_mbits > 2500u) {
    if (c == 2u && h_mbits + 250u <= 3500u) {
      if (dw >= 1u) {
        uint32_t tgt = u32_max(f, 1u);
        return tgt + tgt * 4u;
      }
      return 2u + 2u * 4u + u32_min(255u, dw + 1u) * 16u;
    }
    uint32_t tgt = u32_max(f, c);
    return tgt + tgt * 4u;
  }
  if (c <= f) {
    return f + f * 4u + u32_min(255u, dw + 1u) * 16u;
  }
  if ((c >= 2u && h_mbits + 250u <= 3500u) || (c < 2u && h_mbits + 250u <= 2500u)) {
    if (dw >= 1u) {
      uint32_t nxt = u32_max(f, c - 1u);
      return nxt + nxt * 4u;
    }
    uint32_t eff = u32_max(f, c);
    return c + eff * 4u + u32_min(255u, dw + 1u) * 16u;
  }
  uint32_t eff = u32_max(f, c);
  return c + eff * 4u;
}

int main(void) {
  /* SWU-1a: spec floor exactness & BoundedKl fastpath */
  uint32_t rk = nondet_uint() % 4u;
  uint32_t rf = nondet_uint() % 70000u;
  uint32_t B  = nondet_uint() % 24u;
  bool sg     = nondet_bool();
  uint32_t fl = swu_coalesced_spec_floor_q16(rk, rf, B, sg);
  assert(fl >= 39322u && fl <= 65536u);
  if (B > 16u || rk >= 2u || rf >= 65536u) assert(fl == 65536u);
  assert(swu_coalesced_spec_floor_q16(0u, 45430u, 8u, true) == 39322u);

  /* SWU-1b: union cap bounds & ZeroUlpExact immunity */
  uint32_t K  = nondet_uint() % 16u;
  uint32_t ec = nondet_uint() % 256u;
  uint32_t E  = nondet_uint() % 256u;
  uint32_t cp = nondet_uint() % 350u;
  uint32_t uc = swu_surge_spec_union_cap(sg, fl, B, K, ec, E, cp);
  assert(uc <= 255u && uc <= ec && uc <= E);
  assert(swu_surge_spec_union_cap(true, 65536u, 8u, 8u, 64u, 128u, 200u) == 0u);

  /* SWU-1c: LM-head tail fusion rejects partial prefill */
  bool fm = nondet_bool();
  uint32_t cc = nondet_uint() % 8u;
  if (B > 16u && ec < E) {
    assert(!swu_surge_lmhead_tail_fuse_admissible(B, ec, E, sg, fm, cc));
  }

  /* SWU-2: Concurrent DAG requires dag_enabled && ok_tpl && 1 <= B <= 16 */
  bool de = nondet_bool();
  bool ot = nondet_bool();
  bool da = swu_surge_concurrent_dag_admissible(de, ot, B, ec, E, sg);
  if (!de || !ot || B == 0u || B > 16u) assert(!da);

  /* SWU-3: Mid-turn T2 -> Surge blit QSBR + pressure safety */
  bool cl = nondet_bool(), pf = nondet_bool(), t1 = nondet_bool(), ins = nondet_bool(), inf = nondet_bool();
  uint32_t prs = nondet_uint() % 3u, swp = nondet_uint() % 3u;
  uint32_t sc  = nondet_uint() % 128u, sl  = nondet_uint() % 128u;
  uint32_t t2s = nondet_uint() % 70u, stc  = 1u + (nondet_uint() % 64u);
  uint32_t gep = nondet_uint() % 100u, cep = nondet_uint() % 100u;
  uint32_t wb  = nondet_uint() % 6u, mwb   = nondet_uint() % 6u;
  uint32_t ca  = nondet_uint() % 20000u, va = nondet_uint() % 20000u, hy = nondet_uint() % 60u;
  uint32_t act = swu_midturn_t2_blit_action(
      cl, pf, t1, ins, inf, B, prs, swp, sc, sl, t2s, stc, gep, cep, wb, mwb, ca, va, hy);
  assert(act <= 2u);
  if (cl || pf || inf || prs > 0u || swp > 0u || cep < gep || wb >= mwb) {
    assert(act == 0u);
  }

  /* SWU-4: Working-set Surge target strictly <= OEH-1 scap */
  uint32_t bc = nondet_uint() % 64u;
  uint32_t ob = nondet_uint() % 128u;
  bool hsd    = nondet_bool();
  uint32_t wt = swu_working_set_surge_target(sc, bc, E, K, ob, hsd);
  assert(wt <= sc);
  if (sc == 0u || ob == 0u) assert(wt == 0u);

  /* SWU-5: Partial-Surge anti-cliff preserves exact callers & fails closed on stale sensor */
  bool ar = nondet_bool(), ps = nondet_bool(), isp = nondet_bool(), fr = nondet_bool();
  uint32_t cg = nondet_uint() % 4u, cf = nondet_uint() % 4u, dw = nondet_uint() % 8u;
  uint32_t hm = nondet_uint() % 8000u, mg = nondet_uint() % 2000u;
  uint32_t pk = swu_partial_surge_cert_next_packed(ar, ps, isp, fr, cg, cf, dw, hm, mg);
  if (cf >= 2u || !ar || !ps || isp) {
    assert(pk == 65535u);
  } else if (!fr) {
    assert(pk == 10u);
  } else {
    uint32_t ne = (pk / 4u) % 4u;
    assert(ne >= cf && ne <= 2u);
    if (hm > 3500u) assert(ne == 1u);
  }
  return 0;
}
