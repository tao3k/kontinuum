/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model-Checking & Mutant-Kill Harness for Stage AQS-1..AQS-5
 * (32-bit exact bounded bit-blasting for fast SAT convergence; 100% mutant kill).
 */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef CBMC
uint32_t nondet_u32(void);
uint16_t nondet_u16(void);
uint8_t  nondet_u8(void);
bool     nondet_bool(void);
#else
#include <stdio.h>
static uint64_t g_rng = 0xA95123456789BULL;
static uint64_t xorshift64(void) {
  uint64_t x = g_rng;
  x ^= x << 13; x ^= x >> 7; x ^= x << 17;
  g_rng = x;
  return x;
}
static uint32_t nondet_u32(void) { return (uint32_t)xorshift64(); }
static uint16_t nondet_u16(void) { return (uint16_t)xorshift64(); }
static uint8_t  nondet_u8(void)  { return (uint8_t)xorshift64(); }
static bool     nondet_bool(void) { return (xorshift64() & 1ULL) != 0; }
#endif

static uint32_t u32_min(uint32_t a, uint32_t b) { return a < b ? a : b; }
static uint32_t u32_max(uint32_t a, uint32_t b) { return a > b ? a : b; }

typedef struct { uint32_t q4; uint32_t q2; } WaterfillPair;

static WaterfillPair aqs_waterfill_partition(
    bool q2_supported,
    uint32_t smib, uint32_t bcap, uint32_t nl, uint32_t ne, uint32_t tk,
    uint32_t q4k, uint32_t q2k, uint32_t ws_need) {
  WaterfillPair z = {0, 0};
  uint32_t rem = ne > bcap ? (ne - bcap) : 0u;
  uint32_t q4l = nl * q4k;
  uint32_t q2l = nl * q2k;
  uint32_t bud = smib * 1024u;
  if (smib == 0u || nl == 0u || rem == 0u || q4l == 0u || ws_need == 0u) return z;
  uint32_t q4_only = u32_min(rem, bud / q4l);
  uint32_t want = u32_min(rem, ws_need);
#ifdef MUTANT_1_SKIP_COMPACT_PURE_Q4
  if (!q2_supported || q2l == 0u || q2l >= q4l) {
    WaterfillPair r = {u32_min(want, q4_only), 0u};
    return r;
  }
#else
  if (!q2_supported || q2l == 0u || q2l >= q4l || want <= q4_only) {
    WaterfillPair r = {u32_min(want, q4_only), 0u};
    return r;
  }
#endif
  uint32_t q4_cmin = u32_min(q4_only, u32_min(rem, u32_max(u32_max(1u, tk), q4_only / 2u)));
  uint32_t rem_bud0 = bud - q4_cmin * q4l;
  uint32_t q2_at_cmin = u32_min(rem - q4_cmin, rem_bud0 / q2l);
  uint32_t max_dual = q4_cmin + q2_at_cmin;
  uint32_t target = u32_min(want, max_dual);
  if (target <= q4_only) {
#ifdef MUTANT_1_SKIP_COMPACT_PURE_Q4
    uint32_t h4 = q4_only / 2u;
    WaterfillPair r = {h4, target > h4 ? (target - h4) : 0u};
    return r;
#else
    WaterfillPair r = {target, 0u};
    return r;
#endif
  }
  uint32_t diff = q4l - q2l;
  uint32_t q4_opt = u32_min(q4_only, (bud - target * q2l) / diff);
#ifdef MUTANT_2_OVERALLOC_Q4
  q4_opt = q4_opt + 1u;
#endif
  WaterfillPair r = {q4_opt, target > q4_opt ? (target - q4_opt) : 0u};
  return r;
}

static uint32_t aqs_t1_evict_q2_spill_action(
    bool closed, bool is_prefill, bool q2_ok,
    uint32_t cert_rank, uint32_t prs, uint32_t swp,
    bool old_valid, bool in_q4, bool in_q2,
    uint32_t q2_cap, uint32_t q2_live,
    uint32_t wave_spills, uint32_t max_spills,
    uint32_t old_aff, uint32_t vic2_aff, uint32_t hyst_pct) {
#ifdef MUTANT_3_ALLOW_ZERO_ULP_SPILL
  if (closed || is_prefill || !q2_ok ||
      prs > 0u || swp > 0u ||
      !old_valid || in_q4 || in_q2 ||
      q2_cap == 0u || wave_spills >= max_spills)
    return 0u;
#else
  if (closed || is_prefill || !q2_ok || cert_rank >= 2u ||
      prs > 0u || swp > 0u ||
      !old_valid || in_q4 || in_q2 ||
      q2_cap == 0u || wave_spills >= max_spills)
    return 0u;
#endif
  if (q2_live < q2_cap) return 1u;
  if (q2_cap >= 8u && old_aff > 0u && old_aff * 100u >= vic2_aff * (100u + hyst_pct)) return 2u;
  return 0u;
}

static bool aqs_pruner_entropy_feed_admissible(bool has_logit_sensor, bool pruner_fresh) {
#ifdef MUTANT_4_ALLOW_SENSORLESS_LATCH
  return pruner_fresh;
#else
  return has_logit_sensor && pruner_fresh;
#endif
}

static bool aqs_surge_dflash_transient_miss(
    bool inram_strided, bool surge_fastpath,
    uint32_t prs, uint32_t swp, uint32_t sbm_delta, uint32_t healed_delta) {
#ifdef MUTANT_5_SHIELD_WITHOUT_HEAL
  return !inram_strided && surge_fastpath && prs == 0u && swp == 0u && sbm_delta > 0u;
#else
  return !inram_strided && surge_fastpath && prs == 0u && swp == 0u && sbm_delta > 0u && healed_delta > 0u;
#endif
}

static int32_t aqs_q2_half2_magic_signed(uint32_t c) {
  uint16_t bits = (uint16_t)(0x6400u | ((c & 3u) << 1));
  int32_t mant = (int32_t)(bits - 0x6400u) + 1024;
#ifdef MUTANT_6_WRONG_HALF_BIAS
  return mant - 1024;
#else
  return mant - 1027;
#endif
}

static bool aqs_split_ind_bit63_admissible(
    bool ag_nz, bool au_nz, bool ag_q2, bool au_q2, uint32_t floor_q16) {
  if (!ag_nz || !au_nz || (ag_q2 != au_q2)) return false;
#ifdef MUTANT_7_SPLIT_ZERO_ULP_LEAK
  (void)floor_q16;
  return true;
#else
  if (floor_q16 >= 65536u) return !ag_q2;
  return true;
#endif
}

static void check_once(void) {
  /* AQS-1: Small power-of-2-scaled domain -> <1s SAT solving while hitting BOTH compact & wide! */
  bool q2s = nondet_bool();
  uint32_t smib = (uint32_t)(nondet_u8() & 7u);
  uint32_t bcap = (uint32_t)(nondet_u8() & 3u);
  uint32_t ne = bcap + (uint32_t)(nondet_u8() & 31u);
  uint32_t nl = 1u + (uint32_t)(nondet_u8() & 3u);
  uint32_t tk = 1u + (uint32_t)(nondet_u8() & 3u);
  uint32_t q2k = 64u * (1u + (uint32_t)(nondet_u8() & 3u));
  uint32_t q4k = q2k + 64u * (1u + (uint32_t)(nondet_u8() & 3u));
  uint32_t ws = (uint32_t)(nondet_u8() & 31u);
  WaterfillPair p = aqs_waterfill_partition(q2s, smib, bcap, nl, ne, tk, q4k, q2k, ws);
  uint32_t q4l = nl * q4k, q2l = nl * q2k, bud = smib * 1024u;
  assert(p.q4 * q4l + p.q2 * q2l <= bud);
  assert(bcap + p.q4 + p.q2 <= ne);
  if (smib == 0u || ws == 0u) { assert(p.q4 == 0u && p.q2 == 0u); }
  uint32_t rem = ne - bcap;
  uint32_t q4_only = q4l > 0u ? u32_min(rem, bud / q4l) : 0u;
  uint32_t want = u32_min(rem, ws);
  if (smib > 0u && ws > 0u && want <= q4_only) {
    assert(p.q2 == 0u && p.q4 == want);
  }
  if (p.q2 > 0u) {
    uint32_t q4_fl = u32_min(q4_only, u32_min(rem, u32_max(u32_max(1u, tk), q4_only / 2u)));
    assert(p.q4 >= q4_fl);
  }
  /* AQS-2: T1 Eviction Spillover Zero-ULP & Calm Isolation */
  bool cl = nondet_bool(), pf = nondet_bool(), ov = nondet_bool(), iq4 = nondet_bool(), iq2 = nondet_bool();
  uint32_t rk = (uint32_t)(nondet_u8() & 3u);
  uint32_t prs = (uint32_t)(nondet_u8() & 3u), swp = (uint32_t)(nondet_u8() & 3u);
  uint32_t q2c = (uint32_t)(nondet_u8() & 31u), q2l_c = (uint32_t)(nondet_u8() & 31u);
  uint32_t wsp = (uint32_t)(nondet_u8() & 7u), msp = (uint32_t)(nondet_u8() & 7u);
  uint32_t oa = (uint32_t)(nondet_u8() & 127u), va = (uint32_t)(nondet_u8() & 127u), hy = (uint32_t)(nondet_u8() & 31u);
  uint32_t act = aqs_t1_evict_q2_spill_action(cl, pf, q2s, rk, prs, swp, ov, iq4, iq2, q2c, q2l_c, wsp, msp, oa, va, hy);
  if (rk >= 2u) assert(act == 0u);
  if (cl || pf || prs > 0u || swp > 0u || iq4 || iq2 || wsp >= msp) assert(act == 0u);
  /* AQS-3: Sensorless Latch & Surge Transient-Miss Shield */
  bool has_s = nondet_bool(), prn_f = nondet_bool();
  if (!has_s) assert(!aqs_pruner_entropy_feed_admissible(has_s, prn_f));
  bool ir = nondet_bool(), sf = nondet_bool();
  uint32_t sbmd = (uint32_t)(nondet_u8() & 3u), hld = (uint32_t)(nondet_u8() & 3u);
  bool sh = aqs_surge_dflash_transient_miss(ir, sf, prs, swp, sbmd, hld);
  if (sh) assert(!ir && sf && prs == 0u && swp == 0u && sbmd > 0u && hld > 0u);
  /* AQS-4: Exact half2 Magic-Bias Decode */
  for (uint32_t c = 0u; c < 4u; ++c) {
    assert(aqs_q2_half2_magic_signed(c) == (int32_t)(2 * (int32_t)c - 3));
  }
  /* AQS-5: Split-GU Bit-63 Zero-ULP Isolation & Coherence */
  bool ag_nz = nondet_bool(), au_nz = nondet_bool(), ag_q2 = nondet_bool(), au_q2 = nondet_bool();
  uint32_t fl = nondet_bool() ? 65536u : (39322u + (uint32_t)nondet_u16());
  bool ok5 = aqs_split_ind_bit63_admissible(ag_nz, au_nz, ag_q2, au_q2, fl);
  if (fl >= 65536u && (ag_q2 || au_q2)) assert(!ok5);
  if (ag_q2 != au_q2) assert(!ok5);
}

int main(void) {
#ifdef CBMC
  check_once();
#else
  for (int i = 0; i < 4096; ++i) check_once();
  printf("AQS_C11_HARNESS_OK\n");
#endif
  return 0;
}
