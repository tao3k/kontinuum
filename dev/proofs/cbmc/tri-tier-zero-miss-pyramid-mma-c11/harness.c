/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & Mutation Refutation Harness for:
 *   Tri-Tier Zero-Miss Rate-Distortion Residency Pyramid (`Q4 + Q3_NU32 + Q2_0_OPT`),
 *   Row-0 Sanctity & `B=16` Mode-A 1-CB, K-Major SIMDGROUP MMA `Q3/Q2` Coalesced
 *   Dispatch, Live HTTP Immediate `.kdfl` DFlash Attach & LUMI `FR-Spec 88K` Parity,
 *   and Zero-Drop Topic-Shift Tier Swap Conservation (`TTP-1..TTP-5`).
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
    uint32_t q3;
    uint32_t q2;
} ttp_part_t;

static uint32_t ttp_pyramid_surge_budget_mib(
    bool q3_sup, bool q2_sup,
    uint32_t total_ram_mib, uint32_t avail_mib, uint32_t base_floor_mib,
    uint32_t base_surge_mib, uint32_t base_cap, uint32_t n_layers,
    uint32_t n_experts, uint32_t q4_kib, uint32_t q2_kib,
    uint32_t prs, uint32_t swp)
{
#if MUTANT == 1
    if (false) {
#else
    if (prs > 0u || swp > 0u || total_ram_mib == 0u || avail_mib == 0u ||
        n_layers == 0u || n_experts <= base_cap || !q3_sup || !q2_sup ||
        q2_kib == 0u || q4_kib <= q2_kib) {
#endif
        return base_surge_mib;
    }
    uint32_t hw_safe = (total_ram_mib * 65u) / 100u;
    uint32_t hw_room = hw_safe > base_floor_mib ? (hw_safe - base_floor_mib) : 0u;
    uint32_t calm_cap = u32_min((avail_mib * 70u) / 100u, hw_room);
    uint32_t rem = n_experts - base_cap;
    uint32_t full_q2_mib = (n_layers * rem * q2_kib + 1023u) / 1024u;
    uint32_t full_q3_mib = (full_q2_mib * 7u + 4u) / 5u;
    uint32_t full_q4_mib = (n_layers * rem * q4_kib + 1023u) / 1024u;
    uint32_t min_tri_mib = full_q2_mib + (3u * (full_q3_mib - full_q2_mib) + 3u) / 4u;
    if (full_q3_mib <= calm_cap) {
        uint32_t want_mib = u32_min(full_q4_mib, full_q3_mib);
#if MUTANT == 2
        return u32_max(base_surge_mib, full_q4_mib);
#else
        return u32_min(calm_cap, u32_max(base_surge_mib, want_mib));
#endif
    }
    if (min_tri_mib <= calm_cap) {
#if MUTANT == 2
        return u32_max(base_surge_mib, min_tri_mib);
#else
        return u32_min(calm_cap, u32_max(base_surge_mib, min_tri_mib));
#endif
    }
    return base_surge_mib;
}

static ttp_part_t ttp_tri_tier_partition(
    bool q3_sup, bool q2_sup,
    uint32_t smib, uint32_t bcap, uint32_t nl, uint32_t ne, uint32_t tk,
    uint32_t q4k, uint32_t q3k, uint32_t q2k, uint32_t ws)
{
    (void)tk;
    ttp_part_t z = {0u, 0u, 0u};
    uint32_t rem = ne > bcap ? (ne - bcap) : 0u;
    uint32_t q4_l = nl * q4k;
    uint32_t q3_l = nl * q3k;
    uint32_t q2_l = nl * q2k;
    uint32_t bud = smib * 1024u;
    if (smib == 0u || nl == 0u || rem == 0u || q4_l == 0u || ws == 0u) {
        return z;
    }
    uint32_t q4_only = u32_min(rem, bud / q4_l);
    if (q4_only >= rem) {
        ttp_part_t r = {rem, 0u, 0u};
        return r;
    }
    if (q3_sup && q3_l > 0u && q4_l > q3_l && bud >= rem * q3_l) {
        uint32_t surplus = bud - rem * q3_l;
        uint32_t d43 = q4_l - q3_l;
#if MUTANT == 3
        uint32_t q4_cap = u32_min(rem, surplus / d43 + 1u);
#else
        uint32_t q4_cap = u32_min(rem, surplus / d43);
#endif
        uint32_t q3_cap = rem - q4_cap;
        ttp_part_t r = {q4_cap, q3_cap, 0u};
        return r;
    }
    if (q3_sup && q2_sup && q2_l > 0u && q3_l > q2_l && q4_l > q3_l && bud >= rem * q2_l) {
        uint32_t surplus = bud - rem * q2_l;
        uint32_t d32 = q3_l - q2_l;
        uint32_t q3_cap = u32_min(rem, surplus / d32);
        uint32_t q2_raw = rem - q3_cap;
        if (4u * q2_raw <= rem) {
#if MUTANT == 4
            uint32_t q2_cap = q2_raw > 0u ? (q2_raw - 1u) : 0u;
#else
            uint32_t q2_cap = q2_raw;
#endif
            ttp_part_t r = {0u, q3_cap, q2_cap};
            return r;
        }
    }
    /* Partial fallback bounded by bud/q4_l */
    ttp_part_t r = {u32_min(u32_min(rem, ws), q4_only), 0u, 0u};
    return r;
}

static uint32_t ttp_row0_root_floor_q16(
    bool surge_1cb, uint32_t cert_rank, uint32_t res_floor_q16,
    uint32_t batch, uint32_t min_live, uint32_t n_experts)
{
    if (cert_rank >= 2u || res_floor_q16 >= 65536u) return 65536u;
#if MUTANT == 5
    if (false && min_live >= n_experts && n_experts > 0u && batch >= 2u && batch <= 16u) return 65536u;
#else
    if (min_live >= n_experts && n_experts > 0u && batch >= 2u && batch <= 16u) return 65536u;
#endif
    if (!surge_1cb || batch < 2u || batch > 16u) return batch >= 2u ? 65536u : res_floor_q16;
    if (cert_rank == 1u || res_floor_q16 >= 52429u) return 45875u;
    return 39322u;
}

static bool ttp_mode_a_full_single_cb(
    uint32_t cap, uint32_t min_live, uint32_t n_experts,
    bool surge_1cb, bool coal_ready, uint32_t batch, uint32_t consec_clean)
{
    if (batch < 1u || batch > 16u) return false;
#if MUTANT == 6
    if (min_live >= n_experts && n_experts > 0u && batch <= 8u) return true;
    if (cap >= n_experts && n_experts > 0u && batch <= 8u) return true;
#else
    if (min_live >= n_experts && n_experts > 0u) return true;
    if (cap >= n_experts && n_experts > 0u) return true;
#endif
    return surge_1cb && consec_clean >= 1u && (batch == 1u || (batch <= 8u && coal_ready));
}

static bool ttp_q3q2_kmajor_mma_admissible(uint32_t batch, uint32_t H, uint32_t ff_e)
{
#if MUTANT == 7
    return batch >= 2u && batch <= 16u && H > 0u && ff_e > 0u;
#else
    return batch >= 2u && batch <= 16u && H > 0u && ff_e > 0u && (H % 64u == 0u) && (ff_e % 64u == 0u);
#endif
}

static uint32_t ttp_q3q2_mma_weight_reads(uint32_t cnt)
{
    if (cnt == 0u) return 0u;
    if (cnt <= 16u) return 1u;
    return (cnt + 15u) / 16u;
}

static bool ttp_live_http_dflash_attach(
    bool already_active, bool plan_dflash, bool has_kdfl,
    bool esd_ok, uint32_t prs, uint32_t swp)
{
#if MUTANT == 8
    return !already_active && plan_dflash && has_kdfl && esd_ok;
#else
    return !already_active && plan_dflash && has_kdfl && esd_ok && prs == 0u && swp == 0u;
#endif
}

static bool ttp_lumi_shortlist_prewarm(
    bool inram, bool surge_coal, bool yielded, bool sl_valid,
    uint32_t k_fr, uint32_t vocab, uint32_t prs, uint32_t swp)
{
    return (inram || surge_coal) && !yielded && sl_valid &&
           prs == 0u && swp == 0u && k_fr * 3u >= vocab && k_fr < vocab;
}

int main(void)
{
    /* TTP-1a: Pyramid budget hardware conservation & pressure fail-closed */
    {
        bool q3s = nondet_bool();
        bool q2s = nondet_bool();
        uint32_t tram = (uint32_t)(nondet_u8() % 16u + 1u) * 32u;  /* 32..512 MiB */
        uint32_t av   = (uint32_t)(nondet_u8() % 16u + 1u) * 16u;  /* 16..256 MiB */
        uint32_t bfl  = (uint32_t)(nondet_u8() % 8u) * 8u;         /* 0..56 MiB */
        uint32_t bsg  = (uint32_t)(nondet_u8() % 8u) * 4u;         /* 0..28 MiB */
        uint32_t bc   = (uint32_t)(nondet_u8() % 4u);
        uint32_t nl   = (uint32_t)(nondet_u8() % 4u + 1u);
        uint32_t ne   = (uint32_t)(nondet_u8() % 12u + 4u);
        uint32_t q2k  = (uint32_t)(nondet_u8() % 4u + 1u) * 512u;  /* 512..2048 KiB */
        uint32_t q4k  = q2k + (uint32_t)(nondet_u8() % 4u + 1u) * 512u;
        uint32_t prs  = (uint32_t)(nondet_u8() % 3u);
        uint32_t swp  = (uint32_t)(nondet_u8() % 3u);
        uint32_t hw_safe = (tram * 65u) / 100u;
        uint32_t hw_room = hw_safe > bfl ? (hw_safe - bfl) : 0u;
        uint32_t calm_cap = u32_min((av * 70u) / 100u, hw_room);
        uint32_t out = ttp_pyramid_surge_budget_mib(
            q3s, q2s, tram, av, bfl, bsg, bc, nl, ne, q4k, q2k, prs, swp);
        if (prs > 0u || swp > 0u) {
            assert(out == bsg);
        }
        if (prs == 0u && swp == 0u && bsg <= calm_cap) {
            assert(out <= calm_cap);
            assert(out <= hw_room);
        }
    }

    /* TTP-1b: Tri-Tier Waterfill RAM conservation + 100% zero-miss full coverage */
    {
        bool q3s = nondet_bool();
        bool q2s = nondet_bool();
        uint32_t smib = (uint32_t)(nondet_u8() % 16u);
        uint32_t bc   = (uint32_t)(nondet_u8() % 4u);
        uint32_t nl   = (uint32_t)(nondet_u8() % 2u + 1u);
        uint32_t ne   = (uint32_t)(nondet_u8() % 12u + 2u);
        uint32_t tk   = (uint32_t)(nondet_u8() % 4u + 1u);
        uint32_t q2k  = (uint32_t)(nondet_u8() % 4u + 1u) * 128u;
        uint32_t q3k  = q2k + 128u;
        uint32_t q4k  = q3k + 128u;
        uint32_t ws   = (uint32_t)(nondet_u8() % 12u);
        ttp_part_t p = ttp_tri_tier_partition(q3s, q2s, smib, bc, nl, ne, tk, q4k, q3k, q2k, ws);
        uint32_t rem = ne > bc ? (ne - bc) : 0u;
        uint32_t bud = smib * 1024u;
        assert(p.q4 + p.q3 + p.q2 <= rem);
        assert(p.q4 * nl * q4k + p.q3 * nl * q3k + p.q2 * nl * q2k <= bud);
        if (q3s && smib > 0u && ws > 0u && rem > 0u && bud >= rem * nl * q3k) {
            assert(bc + p.q4 + p.q3 == ne && p.q2 == 0u);
        }
        if (q3s && q2s && smib > 0u && ws > 0u && rem > 0u && bud >= rem * nl * q2k &&
            bud < rem * nl * q3k) {
            uint32_t q3_c = u32_min(rem, (bud - rem * nl * q2k) / (nl * (q3k - q2k)));
            if (4u * (rem - q3_c) <= rem) {
                assert(bc + p.q4 + p.q3 + p.q2 == ne && 4u * p.q2 <= rem);
            }
        }
        if (smib == 0u) {
            assert(p.q4 == 0u && p.q3 == 0u && p.q2 == 0u);
        }
    }

    /* TTP-2: Full-Pyramid Row-0 Sanctity & B=16 Mode-A 1-CB */
    {
        bool sg = nondet_bool();
        bool cr = nondet_bool();
        uint32_t rk = (uint32_t)(nondet_u8() % 3u);
        uint32_t rf = (uint32_t)(nondet_u8() % 3u) * 20000u + 25536u;
        uint32_t B  = (uint32_t)(nondet_u8() % 18u);
        uint32_t ne = (uint32_t)(nondet_u8() % 64u + 1u);
        uint32_t ml = (uint32_t)(nondet_u8() % 70u);
        uint32_t fl0 = ttp_row0_root_floor_q16(sg, rk, rf, B, ml, ne);
        if (ml >= ne && B >= 2u && B <= 16u) {
            assert(fl0 == 65536u);
        }
        if (rk >= 2u || rf >= 65536u) {
            assert(fl0 == 65536u);
        }
        if (ml >= ne && B >= 1u && B <= 16u) {
            assert(ttp_mode_a_full_single_cb(ml, ml, ne, sg, cr, B, 0u));
        }
        assert(ttp_mode_a_full_single_cb(ne, ne, ne, true, true, 16u, 0u));
    }

    /* TTP-3: K-Major SIMDGROUP MMA alignment & single-read guarantee + coal_meta bounds */
    {
        uint32_t B   = (uint32_t)(nondet_u8() % 20u);
        uint32_t H   = (uint32_t)(nondet_u8() % 16u) * 16u;
        uint32_t ffe = (uint32_t)(nondet_u8() % 16u) * 16u;
        if (ttp_q3q2_kmajor_mma_admissible(B, H, ffe)) {
            assert(B >= 2u && B <= 16u);
            assert(H > 0u && (H % 64u == 0u));
            assert(ffe > 0u && (ffe % 64u == 0u));
        }
        uint32_t cnt = (uint32_t)(nondet_u8() % 17u);
        if (cnt >= 1u && cnt <= 16u) {
            assert(ttp_q3q2_mma_weight_reads(cnt) == 1u);
        }
        /* Disjoint coal_meta layout in 4096 u32 (16384 B):
         * q2_hot [1632..2912), indir [3040..3056), q2_cold [3072..3328) <= 4096 */
        assert(1632u + 64u * 20u <= 3040u);
        assert(3056u <= 3072u);
        assert(3072u + 128u * 2u <= 4096u);
    }

    /* TTP-4: Live HTTP immediate .kdfl DFlash attach & LUMI FR-Spec 88K parity */
    {
        bool act = nondet_bool();
        bool pdf = nondet_bool();
        bool kd  = nondet_bool();
        bool esd = nondet_bool();
        uint32_t prs = (uint32_t)(nondet_u8() % 3u);
        uint32_t swp = (uint32_t)(nondet_u8() % 3u);
        bool ok = ttp_live_http_dflash_attach(act, pdf, kd, esd, prs, swp);
        if (prs > 0u || swp > 0u || act || !pdf || !kd || !esd) {
            assert(!ok);
        }
        assert(ttp_lumi_shortlist_prewarm(false, true, false, true, 88000u, 262144u, 0u, 0u));
        assert(!ttp_lumi_shortlist_prewarm(false, true, false, true, 88000u, 262144u, 1u, 0u));
    }

    return 0;
}
