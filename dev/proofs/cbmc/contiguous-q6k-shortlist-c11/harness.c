/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC C11 Bounded Model Checking Harness for Lossless Contiguous Q6_K_GPU
 * Shortlist Arena, Width-Normalized Survival Confidence, Quiescent Swizzle
 * Refresh, & Contiguous-Roofline tau(16) Prior Laws.
 *
 * Verify:
 *   perl -e 'alarm 20; exec @ARGV' cbmc --bounds-check --pointer-check --signed-overflow-check --unwind 16 harness.c
 * Mutant kill check:
 *   -DMUTANT_1=1 .. -DMUTANT_9=1 (every mutant must fail verification -> 9/9 killed).
 */

#include <assert.h>
#include <stdint.h>
#include <stdbool.h>

extern uint64_t nondet_u64(void);
extern uint32_t nondet_u32(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

static uint64_t q6k_arena_bytes(uint64_t k_fr, uint64_t H) {
    if (k_fr == 0 || H < 64) return 0;
    return ((k_fr + 31u) / 32u) * (H / 64u) * 1792u;
}

static bool q6k_arena_admissible(
    bool res_zm, uint32_t lm_dtype, uint64_t H, uint64_t k_fr,
    uint64_t avail_mib, uint64_t floor_mib, uint64_t share_pct,
    uint32_t pressure, uint32_t swapouts)
{
#ifdef MUTANT_1
    (void)res_zm; /* Mutant 1: omit Over-RAM fail-closed gate */
#else
    if (!res_zm) return false;
#endif
#ifdef MUTANT_2
    (void)pressure; /* Mutant 2: ignore OS pressure */
#else
    if (pressure > 0 || swapouts > 0) return false;
#endif
#ifdef MUTANT_3
    (void)lm_dtype; /* Mutant 3: allow non-Q6_K dtype into Q6_K_GPU packer */
#else
    if (lm_dtype != 14u) return false;
#endif
    if (H < 256u || (H % 256u) != 0u || k_fr < 64u || (k_fr % 64u) != 0u) return false;
    if (avail_mib <= floor_mib || share_pct == 0u) return false;
    uint64_t sp = share_pct > 100u ? 100u : share_pct;
    uint64_t usable = (((avail_mib - floor_mib) * 1048576ull) * sp) / 100ull;
    uint64_t need = q6k_arena_bytes(k_fr, H);
#ifdef MUTANT_4
    (void)usable; /* Mutant 4: omit headroom byte-envelope check */
    return need > 0u;
#else
    return need > 0u && need <= usable;
#endif
}

static uint32_t q6k_lmhead_sram_bytes(uint32_t bm) {
#ifdef MUTANT_5
    return bm <= 8u ? 10304u : 16896u; /* Mutant 5: exceed 12 KiB SRAM occupancy ceiling */
#else
    return bm <= 8u ? 10304u : 11392u;
#endif
}

static bool q6k_lmhead_dispatch_admissible(
    bool enable_sl, bool sl_ok, bool q6_ok,
    uint32_t sl_len, uint32_t q6_len, uint32_t V,
    uint32_t lm_dtype, uint32_t H, uint32_t lmB)
{
    if (!enable_sl || !sl_ok || !q6_ok || lm_dtype != 14u) return false;
    if (H < 256u || (H % 256u) != 0u) return false;
    if (sl_len < 64u || (sl_len % 64u) != 0u) return false;
#ifdef MUTANT_6
    (void)q6_len; /* Mutant 6: omit sl_len <= q6_len OOB guard */
    return sl_len <= V && lmB >= 2u && lmB <= 32u;
#else
    return sl_len <= q6_len && sl_len <= V && lmB >= 2u && lmB <= 32u;
#endif
}

static uint32_t pow1000_milli(uint32_t p, uint32_t span) {
    uint32_t cp = p > 1000u ? 1000u : p;
    uint32_t acc = 1000u;
    for (uint32_t i = 0; i < span; i++) {
        acc = (acc * cp) / 1000u;
    }
    return acc;
}

static uint32_t width_norm_eff_conf(
    bool res_zm, uint32_t cert_rank, bool lh_valid,
    uint32_t lh_mbits, uint32_t emp_p, uint32_t ts, uint32_t spine_len, uint32_t oov)
{
    uint32_t base = emp_p > 1000u ? 1000u : emp_p;
    uint32_t inst = 0u;
    if (spine_len > 0u) {
        uint32_t cts = ts > 1000u ? 1000u : ts;
        if (lh_mbits <= 350u && pow1000_milli(820u, spine_len) <= cts) inst = 860u;
        else if (lh_mbits <= 350u && pow1000_milli(760u, spine_len) <= cts) inst = 760u;
        else if (lh_mbits <= 600u && pow1000_milli(710u, spine_len) <= cts) inst = 710u;
    }
#ifdef MUTANT_7
    bool gate = res_zm && lh_valid && oov == 0u && spine_len >= 3u; /* Mutant 7: omit cert_rank == 0 guard */
#else
    bool gate = res_zm && cert_rank == 0u && lh_valid && oov == 0u && spine_len >= 3u;
#endif
    if (!gate || base < 250u) return base;
    uint32_t m = base > inst ? base : inst;
    return m > 1000u ? 1000u : m;
}

static bool quiescent_swizzle_refresh_admissible(
    bool res_zm, bool populated, uint32_t active_turns,
    uint32_t obs_total, uint32_t last_obs, uint32_t min_delta,
    uint32_t refreshes, uint32_t max_refreshes,
    uint32_t pressure, uint32_t swapouts)
{
#ifdef MUTANT_8
    (void)active_turns; /* Mutant 8: allow mid-turn swizzle mutation */
#else
    if (active_turns > 0u) return false;
#endif
    if (!res_zm || !populated || pressure > 0u || swapouts > 0u) return false;
    if (min_delta == 0u || refreshes >= max_refreshes) return false;
    return obs_total >= last_obs + min_delta;
}

static uint32_t contig_tau16_prior(
    bool res_zm, bool coal_ready, bool has_contig, uint32_t b8, uint32_t b16)
{
#ifdef MUTANT_9
    if (coal_ready && has_contig && b8 > 0u && b16 > 0u) { /* Mutant 9: ignore res_zm Over-RAM guard */
        uint32_t c = (b8 * 135u) / 100u;
        return c < b16 ? c : b16;
    }
    return b16;
#else
    if (res_zm && coal_ready && has_contig && b8 > 0u && b16 > 0u) {
        uint32_t c = (b8 * 135u) / 100u;
        return c < b16 ? c : b16;
    }
    return b16;
#endif
}

int main(void) {
    bool res_zm = nondet_bool();
    uint32_t lm_dtype = nondet_u32();
    uint64_t H = nondet_u32();
    uint64_t k_fr = nondet_u32();
    uint64_t avail = nondet_u32();
    uint64_t floor_m = nondet_u32();
    uint64_t share = nondet_u32();
    uint32_t pressure = nondet_u32();
    uint32_t swapouts = nondet_u32();

    __CPROVER_assume(lm_dtype == 2u || lm_dtype == 14u);
    __CPROVER_assume(H == 256u || H == 2816u || H == 4096u);
    __CPROVER_assume(k_fr == 64u || k_fr == 8192u || k_fr == 88064u);
    __CPROVER_assume(avail <= 16384u);
    __CPROVER_assume(floor_m <= 8192u);
    __CPROVER_assume(share == 0u || share == 25u || share == 50u);
    __CPROVER_assume(pressure <= 2u);
    __CPROVER_assume(swapouts <= 2u);

    /* Property 1-4: Q6_K_GPU arena fail-closed & byte envelope */
    bool adm = q6k_arena_admissible(res_zm, lm_dtype, H, k_fr, avail, floor_m, share, pressure, swapouts);
    if (!res_zm) assert(!adm);
    if (pressure > 0u || swapouts > 0u) assert(!adm);
    if (lm_dtype != 14u) assert(!adm);
    if (adm) {
        uint64_t usable = (((avail - floor_m) * 1048576ull) * share) / 100ull;
        assert(q6k_arena_bytes(k_fr, H) <= usable);
        assert((q6k_arena_bytes(k_fr, H) % 128ull) == 0ull);
    }

    /* Property 5: Dual-N BN=64 Q6_K_GPU LM-Head SRAM <= 12 KiB */
    uint32_t bm = nondet_u32();
    __CPROVER_assume(bm <= 32u);
    assert(q6k_lmhead_sram_bytes(bm) <= 12288u);

    /* Property 6: OOB shortlist length strictly rejected */
    uint32_t sl_len = nondet_u32();
    uint32_t q6_len = nondet_u32();
    uint32_t V = nondet_u32();
    uint32_t lmB = nondet_u32();
    __CPROVER_assume(sl_len <= 262144u && q6_len <= 262144u && V <= 262144u && lmB <= 32u);
    if (sl_len > q6_len) {
        assert(!q6k_lmhead_dispatch_admissible(true, true, true, sl_len, q6_len, V, 14u, 2816u, lmB));
    }

    /* Property 7: Width-normalized confidence fails closed on ZeroUlpExact / ArgmaxInvariant */
    uint32_t rk = nondet_u32();
    uint32_t lh = nondet_u32();
    uint32_t ep = nondet_u32();
    uint32_t ts = nondet_u32();
    uint32_t sl = nondet_u32();
    uint32_t oov = nondet_u32();
    __CPROVER_assume(rk <= 2u && lh <= 1000u && ep <= 1200u && ts <= 1200u && (sl == 0u || sl == 3u || sl == 7u) && oov <= 2u);
    uint32_t ceff = width_norm_eff_conf(res_zm, rk, true, lh, ep, ts, sl, oov);
    uint32_t cbase = ep > 1000u ? 1000u : ep;
    assert(ceff >= cbase && ceff <= 1000u);
    if (rk > 0u || !res_zm) assert(ceff == cbase);

    /* Property 8: Quiescent swizzle refresh strictly forbids active turns & pressure */
    uint32_t act = nondet_u32();
    uint32_t obs = nondet_u32();
    uint32_t lobs = nondet_u32();
    uint32_t md = nondet_u32();
    uint32_t refc = nondet_u32();
    uint32_t mref = nondet_u32();
    __CPROVER_assume(act <= 2u && obs <= 100000u && lobs <= 50000u && md <= 4096u && refc <= 4u && mref <= 4u);
    bool qok = quiescent_swizzle_refresh_admissible(res_zm, true, act, obs, lobs, md, refc, mref, pressure, swapouts);
    if (act > 0u || pressure > 0u || swapouts > 0u || refc >= mref) assert(!qok);

    /* Property 9: Contiguous tau16 prior never inflates and is identity on Over-RAM */
    uint32_t b8 = nondet_u32();
    uint32_t b16 = nondet_u32();
    __CPROVER_assume(b8 <= 4000u && b16 <= 4000u);
    uint32_t tp = contig_tau16_prior(res_zm, true, true, b8, b16);
    assert(tp <= b16);
    if (!res_zm) assert(tp == b16);

    return 0;
}
