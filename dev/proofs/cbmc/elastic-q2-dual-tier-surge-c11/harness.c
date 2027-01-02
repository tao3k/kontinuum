/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC C11 Bounded Model Checking & Fault-Injection Mutant Suite for
 * Elastic Dual-Tier (`Q4` Hot Core + `Q2_0_OPT` Warm Tail) Quantized Surge,
 * Bit-63 Zero-ULP Isolation, Retained-Turn Dynamic Surge Expansion,
 * Protected-Span Asymmetric Anti-Cliff, and Dual-Tier Speculative Wave-Union
 * Fidelity (`EQD-1..EQD-5`).
 *
 * Mirrors `BeyondTransformerEdvm/ElasticQ2DualTierSurgeLaw.lean`
 * and `runtime/wavefront/features/elastic-wavefront-moe/elastic-q2-dual-tier-policy.ss`.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern bool nondet_bool(void);

static uint64_t u64_min(uint64_t a, uint64_t b) { return a < b ? a : b; }
static uint64_t u64_max(uint64_t a, uint64_t b) { return a > b ? a : b; }
static uint32_t u32_min(uint32_t a, uint32_t b) { return a < b ? a : b; }
static uint32_t u32_max(uint32_t a, uint32_t b) { return a > b ? a : b; }

typedef struct {
  uint32_t q4_cap;
  uint32_t q2_cap;
} eqd_part_t;

static eqd_part_t eqd_dual_tier_partition(
    bool q2_supported,
    uint32_t surge_extra_mib, uint32_t base_cap, uint32_t n_layers,
    uint32_t n_experts, uint32_t top_k, uint32_t q4_slice_kib, uint32_t q2_slice_kib) {
  eqd_part_t res = {0u, 0u};
  uint32_t rem_exp    = (n_experts > base_cap) ? (n_experts - base_cap) : 0u;
  uint32_t q4_lay_kib = n_layers * q4_slice_kib;
  uint32_t q2_lay_kib = n_layers * q2_slice_kib;
  uint32_t budget_kib = surge_extra_mib * 1024u;
  if (surge_extra_mib == 0u || n_layers == 0u || rem_exp == 0u || q4_lay_kib == 0u) {
    return res;
  }
  uint32_t q4_only = u32_min(rem_exp, budget_kib / q4_lay_kib);
  if (!q2_supported || q2_lay_kib == 0u || q2_lay_kib >= q4_lay_kib || q4_only >= rem_exp) {
    res.q4_cap = q4_only;
    res.q2_cap = 0u;
    return res;
  }
  uint32_t q4_half    = ((budget_kib * 50u) / 100u) / q4_lay_kib;
  uint32_t q4_core_mn = u32_min(q4_only, u32_min(rem_exp, u32_max(1u, top_k)));
  uint32_t q4_init    = u32_min(q4_only, u32_max(q4_half, q4_core_mn));
  uint32_t rem_kib0   = budget_kib - q4_init * q4_lay_kib;
  uint32_t q2_init    = u32_min(rem_exp - q4_init, rem_kib0 / q2_lay_kib);
#ifdef MUTANT_1
  /* Fault: allocate extra Q2 slot bypassing RAM budget */
  if (q4_init + q2_init < rem_exp) q2_init += 1u;
#endif
  uint32_t used_kib   = q4_init * q4_lay_kib + q2_init * q2_lay_kib;
  uint32_t spare_kib  = budget_kib - used_kib;
  uint32_t diff_kib   = q4_lay_kib - q2_lay_kib;
  uint32_t upg        = (q4_init + q2_init >= rem_exp && diff_kib > 0u)
                          ? u32_min(q2_init, spare_kib / diff_kib)
                          : 0u;
  res.q4_cap = q4_init + upg;
  res.q2_cap = q2_init - upg;
  return res;
}

static bool eqd_tagged_addr_admissible(bool addr_nz, bool addr_is_q2, uint32_t floor_q16) {
#ifdef MUTANT_2
  /* Fault: admit Q2-tagged address under ZeroUlpExact (floor >= 65536) */
  (void)addr_is_q2;
  (void)floor_q16;
  return addr_nz;
#else
  if (floor_q16 >= 65536u) {
    return addr_nz && !addr_is_q2;
  }
  return addr_nz;
#endif
}

static uint32_t eqd_midturn_dual_tier_blit_action(
    bool slab_closed, bool is_prefill, bool in_t1, bool in_q4, bool in_q2, bool t2_inflight,
    uint32_t cert_rank, uint32_t batch, uint32_t prs, uint32_t swp,
    uint32_t q4_cap, uint32_t q4_live, uint32_t q2_cap, uint32_t q2_live,
    uint32_t t2_slot, uint32_t stage_cap, uint32_t t2_ep, uint32_t comp_ep,
    uint32_t wblits, uint32_t max_wb, uint32_t ca, uint32_t q4_va, uint32_t q2_va, uint32_t hyst) {
  if (slab_closed || is_prefill || in_t1 || in_q4 || t2_inflight ||
      batch < 1u || batch > 8u ||
#ifndef MUTANT_3
      prs > 0u || swp > 0u ||
#endif
      t2_slot >= stage_cap || comp_ep < t2_ep || wblits >= max_wb) {
    return 0u;
  }
  if (q4_cap > 0u && q4_live < q4_cap) return 1u;
#ifdef MUTANT_4
  /* Fault: allow Q2 requantize blit under ZeroUlpExact (cert_rank == 2) */
  if (!in_q2 && q2_cap > 0u && q2_live < q2_cap) return 3u;
#else
  if (!in_q2 && cert_rank < 2u && q2_cap > 0u && q2_live < q2_cap) return 3u;
#endif
  uint32_t rlim = u32_min(2u, max_wb);
  if (q4_cap >= 8u && wblits < rlim && ca > 0u &&
      (uint64_t)ca * 100ull >= (uint64_t)q4_va * (uint64_t)(100u + hyst)) {
    return 2u;
  }
  if (!in_q2 && cert_rank < 2u && q2_cap >= 8u && wblits < rlim && ca > 0u &&
      (uint64_t)ca * 100ull >= (uint64_t)q2_va * (uint64_t)(100u + hyst)) {
    return 4u;
  }
  return 0u;
}

static uint32_t eqd_retained_surge_resize_action(
    bool slab_closed, bool active_surge,
    uint32_t prs, uint32_t swp, uint32_t cur_tot, uint32_t want_tot) {
  if (slab_closed || prs > 0u || swp > 0u || want_tot == 0u) return 0u;
  if (!active_surge) return 2u;
#ifdef MUTANT_5
  /* Fault: remount on +1 slot change (causes turn-boundary thrash) */
  if (want_tot > cur_tot) return 2u;
#else
  uint32_t step = u32_max(8u, cur_tot / 4u);
  if (want_tot >= cur_tot + step) return 2u;
#endif
  return 1u;
}

typedef struct {
  uint32_t gov;
  uint32_t eff;
  uint32_t dw;
} cert_st_t;

static cert_st_t eqd_protected_span_cert_next(
    uint32_t cur_gov, uint32_t floor_rk, uint32_t dw,
    bool in_span, bool fresh, uint32_t h_mb, uint32_t margin_m) {
  uint32_t c = u32_min(2u, cur_gov);
  uint32_t f = u32_min(2u, floor_rk);
  cert_st_t out = {2u, 2u, 0u};
  if (!fresh) return out;
  if (in_span) {
#ifdef MUTANT_6
    /* Fault: ignore narrow margin (< 750) inside protected span */
    if (h_mb > 1800u) {
#else
    if (h_mb > 1800u || margin_m < 750u) {
#endif
      uint32_t t = u32_max(f, 1u);
      out.gov = t; out.eff = t; out.dw = 0u;
      return out;
    }
    if (h_mb > 1500u || margin_m < 1000u) {
      uint32_t t = u32_max(f, c);
      out.gov = t; out.eff = t; out.dw = 0u;
      return out;
    }
    if (c <= f) {
      out.gov = f; out.eff = f; out.dw = dw + 1u;
      return out;
    }
    if (dw >= 1u) {
      uint32_t n = u32_max(f, c - 1u);
      out.gov = n; out.eff = n; out.dw = 0u;
      return out;
    }
    out.gov = c; out.eff = u32_max(f, c); out.dw = dw + 1u;
    return out;
  }
  /* Prose path matches SWU-5 */
  if (h_mb > 3500u || margin_m < 250u) {
    uint32_t t = u32_max(f, 1u);
    out.gov = t; out.eff = t; out.dw = 0u;
    return out;
  }
  if (h_mb > 2500u) {
    if (c == 2u && h_mb + 250u <= 3500u) {
      if (dw >= 1u) { uint32_t t = u32_max(f, 1u); out.gov = t; out.eff = t; out.dw = 0u; return out; }
      out.gov = 2u; out.eff = 2u; out.dw = dw + 1u; return out;
    }
    uint32_t t = u32_max(f, c);
    out.gov = t; out.eff = t; out.dw = 0u; return out;
  }
  if (c <= f) { out.gov = f; out.eff = f; out.dw = dw + 1u; return out; }
  if ((c >= 2u && h_mb + 250u <= 3500u) || (c < 2u && h_mb + 250u <= 2500u)) {
    if (dw >= 1u) { uint32_t n = u32_max(f, c - 1u); out.gov = n; out.eff = n; out.dw = 0u; return out; }
    out.gov = c; out.eff = u32_max(f, c); out.dw = dw + 1u; return out;
  }
  out.gov = c; out.eff = u32_max(f, c); out.dw = 0u; return out;
}

static uint32_t swu_spec_union_cap_ref(
    bool surge_1cb, uint32_t fl_spec, uint32_t batch,
    uint32_t top_k, uint32_t eff_cap, uint32_t n_exp, uint32_t cap_pct) {
  if (!surge_1cb || fl_spec >= 65536u || batch < 2u || batch > 16u ||
      top_k == 0u || eff_cap == 0u || n_exp == 0u || cap_pct == 0u) return 0u;
  uint32_t ep  = u32_max(100u, u32_min(300u, cap_pct));
  uint32_t raw = (top_k * ep + 99u) / 100u;
  uint32_t mn  = top_k + (top_k >= 4u ? 2u : 1u);
  uint32_t bs  = (top_k + 3u) / 4u;
  uint32_t bb  = top_k + (batch - 1u) * bs;
  uint32_t bd  = u32_max(mn, u32_min(raw, bb));
  return u32_min(255u, u32_min(bd, u32_min(eff_cap, n_exp)));
}

static uint32_t eqd_dual_tier_spec_union_cap(
    bool surge_1cb, uint32_t fl_spec, uint32_t batch,
    uint32_t top_k, uint32_t eff_cap, uint32_t q2_live, uint32_t n_exp, uint32_t cap_pct) {
  if (!surge_1cb ||
#ifndef MUTANT_7
      fl_spec >= 65536u ||
#endif
      batch < 2u || batch > 16u ||
      top_k == 0u || eff_cap == 0u || n_exp == 0u || cap_pct == 0u) {
    return 0u;
  }
  uint32_t base_c = swu_spec_union_cap_ref(true, fl_spec, batch, top_k, eff_cap, n_exp, cap_pct);
  if (q2_live > 0u && (uint64_t)eff_cap * 100ull >= (uint64_t)n_exp * 50ull) {
    uint32_t fid_pct = u32_max(200u, u32_min(250u, cap_pct + 50u));
    uint32_t raw_fid = (top_k * fid_pct + 99u) / 100u;
    uint32_t b_step  = (top_k + 1u) / 2u;
    uint32_t b_bud   = top_k + (batch - 1u) * b_step;
    uint32_t tgt     = u32_max(base_c, u32_min(raw_fid, b_bud));
    return u32_min(255u, u32_min(tgt, u32_min(eff_cap, n_exp)));
  }
  return base_c;
}

int main(void) {
  /* EQD-1: RAM conservation, non-overflow, and strict capacity dominance */
  {
    bool q2_ok    = nondet_bool();
    uint32_t smib = nondet_uint(); __CPROVER_assume(smib <= 1024u);
    uint32_t ne   = nondet_uint(); __CPROVER_assume(ne >= 8u && ne <= 256u);
    uint32_t bc   = nondet_uint(); __CPROVER_assume(bc <= ne);
    uint32_t tk   = nondet_uint(); __CPROVER_assume(tk >= 1u && tk <= 16u);
    bool mode_eq  = nondet_bool();
    uint32_t nl   = 4u;
    uint32_t q4k  = 64u;
    uint32_t q2k  = mode_eq ? 64u : 32u;

    eqd_part_t p = eqd_dual_tier_partition(q2_ok, smib, bc, nl, ne, tk, q4k, q2k);
    uint32_t used = p.q4_cap * nl * q4k + p.q2_cap * nl * q2k;
    assert(used <= smib * 1024u);
    assert(bc + p.q4_cap + p.q2_cap <= ne);
    if (smib == 0u) {
      assert(p.q4_cap == 0u && p.q2_cap == 0u);
    }
    if (q2_ok && q2k < q4k && smib > 0u) {
      uint32_t q4_only = u32_min(ne - bc, (smib * 1024u) / (nl * q4k));
      assert(p.q4_cap + p.q2_cap >= q4_only);
    }
  }

  /* EQD-2a: ZeroUlpExact never admits bit-63 Q2 addresses */
  {
    bool nz = nondet_bool();
    bool q2 = nondet_bool();
    uint32_t fl = nondet_uint(); __CPROVER_assume(fl <= 80000u);
    bool ok = eqd_tagged_addr_admissible(nz, q2, fl);
    if (fl >= 65536u && q2) assert(!ok);
    if (!nz) assert(!ok);
    if (nz && fl < 65536u) assert(ok);
  }

  /* EQD-2b: Mid-turn blit pressure fail-closed & ZeroUlpExact Q2 isolation */
  {
    bool sc = nondet_bool(), pf = nondet_bool(), t1 = nondet_bool();
    bool q4 = nondet_bool(), q2 = nondet_bool(), inf = nondet_bool();
    uint32_t rk  = nondet_uint(); __CPROVER_assume(rk <= 2u);
    uint32_t b   = nondet_uint(); __CPROVER_assume(b <= 12u);
    uint32_t prs = nondet_uint(); __CPROVER_assume(prs <= 2u);
    uint32_t swp = nondet_uint(); __CPROVER_assume(swp <= 2u);
    uint32_t q4c = nondet_uint(); __CPROVER_assume(q4c <= 48u);
    uint32_t q4l = nondet_uint(); __CPROVER_assume(q4l <= q4c);
    uint32_t q2c = nondet_uint(); __CPROVER_assume(q2c <= 96u);
    uint32_t q2l = nondet_uint(); __CPROVER_assume(q2l <= q2c);
    uint32_t stc = nondet_uint(); __CPROVER_assume(stc >= 1u && stc <= 64u);
    uint32_t t2s = nondet_uint(); __CPROVER_assume(t2s <= 64u);
    uint32_t ep0 = nondet_uint(); __CPROVER_assume(ep0 <= 32u);
    uint32_t ep1 = nondet_uint(); __CPROVER_assume(ep1 <= 32u);
    uint32_t wb  = nondet_uint(); __CPROVER_assume(wb <= 6u);
    uint32_t mwb = nondet_uint(); __CPROVER_assume(mwb >= 1u && mwb <= 6u);
    uint32_t ca  = nondet_uint(); __CPROVER_assume(ca <= 50000u);
    uint32_t va4 = nondet_uint(); __CPROVER_assume(va4 <= 50000u);
    uint32_t va2 = nondet_uint(); __CPROVER_assume(va2 <= 50000u);
    uint32_t hy  = 25u;

    uint32_t act = eqd_midturn_dual_tier_blit_action(
        sc, pf, t1, q4, q2, inf, rk, b, prs, swp, q4c, q4l, q2c, q2l,
        t2s, stc, ep0, ep1, wb, mwb, ca, va4, va2, hy);
    assert(act <= 4u);
    if (prs > 0u || swp > 0u || sc || pf || t1 || q4 || inf) assert(act == 0u);
    if (rk >= 2u) assert(act != 3u && act != 4u);
    if (q2) assert(act != 3u && act != 4u);
  }

  /* EQD-3: Retained-turn hysteresis resize */
  {
    bool sc = nondet_bool(), act = nondet_bool();
    uint32_t prs = nondet_uint(); __CPROVER_assume(prs <= 2u);
    uint32_t swp = nondet_uint(); __CPROVER_assume(swp <= 2u);
    uint32_t cur = nondet_uint(); __CPROVER_assume(cur <= 128u);
    uint32_t wnt = nondet_uint(); __CPROVER_assume(wnt <= 128u);
    uint32_t r = eqd_retained_surge_resize_action(sc, act, prs, swp, cur, wnt);
    assert(r <= 2u);
    if (sc || prs > 0u || swp > 0u || wnt == 0u) assert(r == 0u);
    if (!sc && act && prs == 0u && swp == 0u && wnt > 0u &&
        wnt < cur + u32_max(8u, cur / 4u)) {
      assert(r == 1u);
    }
  }

  /* EQD-4: Protected-span floor safety & 0-wave ambiguity snap */
  {
    uint32_t cg = nondet_uint(); __CPROVER_assume(cg <= 3u);
    uint32_t fl = nondet_uint(); __CPROVER_assume(fl <= 3u);
    uint32_t dw = nondet_uint(); __CPROVER_assume(dw <= 3u);
    bool sp = nondet_bool(), fr = nondet_bool();
    uint32_t hm = nondet_uint(); __CPROVER_assume(hm <= 5000u);
    uint32_t mg = nondet_uint(); __CPROVER_assume(mg <= 2000u);
    cert_st_t st = eqd_protected_span_cert_next(cg, fl, dw, sp, fr, hm, mg);
    assert(st.eff >= u32_min(2u, fl) && st.eff <= 2u);
    if (!fr) assert(st.eff == 2u && st.dw == 0u);
    if (sp && fr && (hm > 1800u || mg < 750u)) assert(st.eff >= 1u && st.dw == 0u);
    if (sp && fr && cg == 1u && fl == 0u && dw >= 1u && hm <= 1500u && mg >= 1000u) {
      assert(st.eff == 0u);
    }
  }

  /* EQD-5: Speculative wave-union bounds, ZeroUlpExact immunity & SWU dominance */
  {
    bool s1 = nondet_bool();
    uint32_t fl  = nondet_uint(); __CPROVER_assume(fl <= 80000u);
    uint32_t b   = nondet_uint(); __CPROVER_assume(b <= 20u);
    uint32_t tk  = nondet_uint(); __CPROVER_assume(tk <= 16u);
    uint32_t ne  = nondet_uint(); __CPROVER_assume(ne <= 256u);
    uint32_t ef  = nondet_uint(); __CPROVER_assume(ef <= 256u);
    uint32_t q2l = nondet_uint(); __CPROVER_assume(q2l <= 128u);
    uint32_t pct = nondet_uint(); __CPROVER_assume(pct <= 350u);
    uint32_t u   = eqd_dual_tier_spec_union_cap(s1, fl, b, tk, ef, q2l, ne, pct);
    uint32_t sw  = swu_spec_union_cap_ref(s1, fl, b, tk, ef, ne, pct);
    assert(u <= 255u && u <= ef && u <= ne);
    assert(u >= sw);
    if (fl >= 65536u) assert(u == 0u);
  }
  return 0;
}
