/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & Mutation Refutation Harness for:
 *   Rate-Distortion Optimal Q3_NU32 / Q2_0_OPT Elastic Surge, IEEE-754 half2
 *   Cubic Lloyd-Max Q3_NU32 Decode & 2-Bit Top-Tag Isolation, Calm Elastic-Surge
 *   GDN Prefix Preservation, and Zero-Thrash Retained Surge Refresh (RDQ-1..RDQ-5).
 *
 * Run:
 *   cbmc --bounds-check --pointer-check --signed-overflow-check --unsigned-overflow-check harness.c
 *   for m in 1 2 3 4 5 6 7 8; do cbmc -DMUTANT=$m ... harness.c; done
 */

#include <stdint.h>
#include <stdbool.h>
#include <assert.h>

extern uint8_t  nondet_u8(void);
extern uint16_t nondet_u16(void);
extern bool     nondet_bool(void);

#ifndef MUTANT
#define MUTANT 0
#endif

static inline uint32_t u32_min(uint32_t a, uint32_t b) { return a < b ? a : b; }
static inline uint32_t u32_max(uint32_t a, uint32_t b) { return a > b ? a : b; }

typedef struct {
    uint32_t q4;
    uint32_t comp;
} wf_pair_t;

typedef struct {
    uint32_t tier;
    uint32_t q4;
    uint32_t comp;
} rdq_part_t;

static wf_pair_t waterfill_with_core_min(
    bool comp_supported,
    uint32_t surge_extra_mib, uint32_t base_cap, uint32_t n_layers,
    uint32_t n_experts, uint32_t top_k, uint32_t q4_kib, uint32_t comp_kib,
    uint32_t ws_need, bool half_core_min)
{
    wf_pair_t z = {0u, 0u};
    uint32_t rem = n_experts > base_cap ? (n_experts - base_cap) : 0u;
    uint32_t q4_l = n_layers * q4_kib;
    uint32_t comp_l = n_layers * comp_kib;
    uint32_t bud = surge_extra_mib * 1024u;
    if (surge_extra_mib == 0u || n_layers == 0u || rem == 0u || q4_l == 0u || ws_need == 0u) {
        return z;
    }
    uint32_t q4_only = u32_min(rem, bud / q4_l);
    uint32_t want = u32_min(rem, ws_need);
    if (!comp_supported || comp_l == 0u || comp_l >= q4_l || want <= q4_only) {
        wf_pair_t r = {u32_min(want, q4_only), 0u};
        return r;
    }
    uint32_t need_tk = top_k > base_cap ? (top_k - base_cap) : 0u;
    uint32_t fbase = half_core_min ? u32_max(need_tk, q4_only / 2u)
                                   : u32_max(need_tk, q4_only / 3u);
    uint32_t q4_cmin = u32_min(q4_only, u32_min(rem, fbase));
    uint32_t rem_bud0 = bud - q4_cmin * q4_l;
    uint32_t comp_at_cm = u32_min(rem - q4_cmin, rem_bud0 / comp_l);
    uint32_t max_dual = q4_cmin + comp_at_cm;
    uint32_t target = u32_min(want, max_dual);
    if (target <= q4_only) {
        wf_pair_t r = {target, 0u};
        return r;
    }
    uint32_t diff = q4_l - comp_l;
    uint32_t q4_opt = u32_min(q4_only, (bud - target * comp_l) / diff);
    wf_pair_t r = {q4_opt, target - q4_opt};
    return r;
}

static rdq_part_t rdq_partition(
    bool q3_sup, bool q2_sup,
    uint32_t smib, uint32_t bcap, uint32_t nl, uint32_t ne, uint32_t tk,
    uint32_t q4k, uint32_t q3k, uint32_t q2k, uint32_t ws)
{
    rdq_part_t z = {0u, 0u, 0u};
    uint32_t rem = ne > bcap ? (ne - bcap) : 0u;
    uint32_t q4_l = nl * q4k;
    uint32_t bud = smib * 1024u;
    if (smib == 0u || nl == 0u || rem == 0u || q4_l == 0u || ws == 0u) {
        return z;
    }
    uint32_t q4_only = u32_min(rem, bud / q4_l);
    uint32_t want = u32_min(rem, ws);
#if MUTANT == 1
    if (false && want <= q4_only) {
#else
    if (want <= q4_only) {
#endif
        rdq_part_t r = {0u, want, 0u};
        return r;
    }
    wf_pair_t p3 = waterfill_with_core_min(q3_sup, smib, bcap, nl, ne, tk, q4k, q3k, ws, false);
    wf_pair_t p2 = waterfill_with_core_min(q2_sup, smib, bcap, nl, ne, tk, q4k, q2k, ws, true);
    uint32_t scov3 = p3.q4 + p3.comp;
    uint32_t cov3 = bcap + scov3;
    uint32_t cov2 = bcap + p2.q4 + p2.comp;
#if MUTANT == 2
    if (q3_sup && p3.comp > 0u) {
        rdq_part_t r = {1u, p3.q4, p3.comp + 1u};
        return r;
    }
#endif
    if (q3_sup && p3.comp > 0u && (scov3 >= want || cov3 * 100u >= cov2 * 85u)) {
        rdq_part_t r = {1u, p3.q4, p3.comp};
        return r;
    } else if (q2_sup && p2.comp > 0u) {
        rdq_part_t r = {2u, p2.q4, p2.comp};
        return r;
    } else if (q3_sup && p3.comp > 0u) {
        rdq_part_t r = {1u, p3.q4, p3.comp};
        return r;
    } else {
        rdq_part_t r = {0u, q4_only, 0u};
        return r;
    }
}

static uint32_t rdq_q3_half2_offset(uint32_t c) {
#if MUTANT == 3
    uint32_t bits = 0x6400u + (c & 7u);
#else
    uint32_t bits = 0x6400u + 2u * (c & 7u);
#endif
    return ((bits - 0x6400u) + 1024u + 7u) - 1031u;
}

static uint32_t rdq_q3_slice_kib(uint32_t H, uint32_t ffE) {
    if (H == 0u || ffE == 0u || (H & 31u) != 0u || (ffE & 31u) != 0u) return 0u;
    uint32_t gu_b = ffE * (H >> 5) * 14u * 2u;
    uint32_t dn_b = H * (ffE >> 5) * 14u;
    return (gu_b + dn_b + 1023u) >> 10;
}

static bool rdq_addr_tag_admissible(bool ag_nz, bool au_nz, uint32_t tg, uint32_t tu, uint32_t fl_q16) {
    if (!ag_nz || !au_nz || tg >= 3u || tu >= 3u || tg != tu) return false;
#if MUTANT == 4
    if (fl_q16 >= 65536u) return tg <= 1u;
#else
    if (fl_q16 >= 65536u) return tg == 0u;
#endif
    return true;
}

static bool rdq_calm_surge_gdn_snapshot_ok(uint32_t bp_tier, bool inram, bool surge_act, uint32_t prs, uint32_t swp) {
#if MUTANT == 5
    if (bp_tier >= 2u || prs > 0u) return false;
#else
    if (bp_tier >= 2u || prs > 0u || swp > 0u) return false;
#endif
    if (bp_tier == 0u) return true;
    return inram || surge_act;
}

static bool rdq_recurrent_anchor_coherent(
    bool live_ok, uint32_t live_lcp, uint32_t slot_len,
    bool has_rec, bool oopp_compacted, uint32_t last_clean_pf, uint32_t cur_pos)
{
    if (slot_len == 0u) return false;
    if (live_ok && slot_len <= live_lcp) return true;
#if MUTANT == 6
    return has_rec && slot_len <= last_clean_pf && slot_len <= cur_pos;
#else
    return has_rec && !oopp_compacted && slot_len <= last_clean_pf && slot_len <= cur_pos;
#endif
}

static bool rdq_retained_refresh_ok(uint32_t obs_ep, uint32_t last_ep, uint32_t prs, uint32_t swp) {
#if MUTANT == 7
    return prs == 0u && swp == 0u;
#else
    return prs == 0u && swp == 0u && obs_ep != last_ep;
#endif
}

static uint32_t rdq_layer_replace_budget(uint32_t cap) {
    if (cap == 0u) return 0u;
#if MUTANT == 8
    return u32_max(2u, cap >> 2);
#else
    return u32_min(cap, u32_max(2u, cap >> 2));
#endif
}

int main(void) {
    /* 1. RDQ-1: Budget conservation, capacity ceiling & compact pure-Q4 */
    bool q3s = nondet_bool();
    bool q2s = nondet_bool();
    uint32_t smib = (uint32_t)(nondet_u8() & 31u);
    uint32_t nl   = 1u + (uint32_t)(nondet_u8() & 3u);
    uint32_t ne   = 8u + (uint32_t)(nondet_u8() & 31u);
    uint32_t bcap = (uint32_t)(nondet_u8() & 7u);
    uint32_t tk   = 1u + (uint32_t)(nondet_u8() & 3u);
    uint32_t q2k  = 64u * (1u + (uint32_t)(nondet_u8() & 3u));
    uint32_t q3k  = q2k + 64u * (1u + (uint32_t)(nondet_u8() & 1u));
    uint32_t q4k  = q3k + 64u * (1u + (uint32_t)(nondet_u8() & 1u));
    uint32_t ws   = (uint32_t)(nondet_u8() & 31u);

    rdq_part_t p = rdq_partition(q3s, q2s, smib, bcap, nl, ne, tk, q4k, q3k, q2k, ws);
    uint32_t ck = (p.tier == 1u) ? q3k : ((p.tier == 2u) ? q2k : 0u);
    assert(p.tier <= 2u);
    assert(bcap + p.q4 + p.comp <= ne);
    assert(nl * (p.q4 * q4k + p.comp * ck) <= smib * 1024u);

    uint32_t rem = ne - bcap;
    uint32_t q4_only = u32_min(rem, (smib * 1024u) / (nl * q4k));
    uint32_t want = u32_min(rem, ws);
    if (smib > 0u && rem > 0u && ws > 0u && want <= q4_only) {
        assert(p.tier == 0u && p.comp == 0u && p.q4 == want);
    }

    /* 2. RDQ-2: IEEE-754 half2 Q3_NU32 magic-bias bijection & ZeroUlpExact tag isolation */
    for (uint32_t c = 0u; c < 8u; ++c) {
        assert(rdq_q3_half2_offset(c) == 2u * c);
    }
    uint32_t H = (1u + (uint32_t)(nondet_u8() & 7u)) * 32u;
    uint32_t F = (1u + (uint32_t)(nondet_u8() & 7u)) * 32u;
    assert(rdq_q3_slice_kib(H, F) > 0u);

    bool agn = nondet_bool(), aun = nondet_bool();
    uint32_t tg = (uint32_t)(nondet_u8() & 3u), tu = (uint32_t)(nondet_u8() & 3u);
    uint32_t fl = nondet_bool() ? 65536u : (39322u + (uint32_t)nondet_u16());
    bool tag_ok = rdq_addr_tag_admissible(agn, aun, tg, tu, fl);
    if (fl >= 65536u && tg > 0u) assert(!tag_ok);
    if (tg != tu || tg >= 3u) assert(!tag_ok);

    /* 3. RDQ-4: Calm Surge GDN snapshot & post-speculative anchor coherence */
    uint32_t bp = (uint32_t)(nondet_u8() & 3u);
    bool ir = nondet_bool(), sg = nondet_bool();
    uint32_t prs = (uint32_t)(nondet_u8() & 3u), swp = (uint32_t)(nondet_u8() & 3u);
    bool gdn_ok = rdq_calm_surge_gdn_snapshot_ok(bp, ir, sg, prs, swp);
    if (bp >= 2u || prs > 0u || swp > 0u) assert(!gdn_ok);
    if (bp == 1u && sg && prs == 0u && swp == 0u) assert(gdn_ok);

    bool lok = nondet_bool(), hrec = nondet_bool(), ocomp = nondet_bool();
    uint32_t llcp = (uint32_t)nondet_u8(), slen = (uint32_t)nondet_u8();
    uint32_t lcpf = (uint32_t)nondet_u8(), cpos = (uint32_t)nondet_u8();
    bool anc_ok = rdq_recurrent_anchor_coherent(lok, llcp, slen, hrec, ocomp, lcpf, cpos);
    if (!lok && ocomp) assert(!anc_ok);
    if (!lok && hrec && !ocomp && slen > 0u && slen <= lcpf && slen <= cpos) assert(anc_ok);

    /* 4. RDQ-5: Zero-thrash epoch deduplication & bounded layer replace cap */
    uint32_t ep = (uint32_t)nondet_u8();
    assert(!rdq_retained_refresh_ok(ep, ep, 0u, 0u));
    uint32_t cap = (uint32_t)nondet_u8();
    assert(rdq_layer_replace_budget(cap) <= cap);

    return 0;
}
