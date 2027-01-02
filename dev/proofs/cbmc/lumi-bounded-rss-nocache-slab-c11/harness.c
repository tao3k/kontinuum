/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded C11 Verification Harness for ESPA/LUMI Hard-Bounded Low-RSS MoE:
 *   - LBR-1: Hard-bounded working-set slot allocation & zero full-wiring conservation
 *   - LBR-2: Fixed-slab F_NOCACHE QSBR WAR-safe in-place replacement + 64-bit GPU address bounds
 *   - LBR-3: Shannon-weighted reasoning-phase expert utility monotonicity & Base-Core dominance
 *   - LBR-4: Non-blocking single-flight HostOsProbe refresh & fail-closed staleness ceiling
 *
 * Uses bounded symbolic 32-bit domain arithmetic for fast SAT convergence while verifying
 * exact 64-bit GPU slab address arithmetic. Supports `-DMUTANT_1 .. -DMUTANT_6` (6/6 killed).
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __CPROVER__
extern uint32_t nondet_uint32(void);
extern bool     nondet_bool(void);
#else
static uint32_t nondet_uint32(void) { return 0u; }
static bool     nondet_bool(void)   { return false; }
#endif

static uint32_t ceil_mib_from_kib(uint32_t kib) {
    return (kib + 1023u) >> 10;
}

typedef struct {
    uint32_t regime;
    bool     allow_inram;
    bool     allow_bg_advise;
    bool     allow_q4_arena;
    bool     use_nocache_t1;
    uint32_t tier1_cap;
    uint32_t tier2_slots;
    uint32_t lean_batch_cap;
    uint32_t eff_budget_mib;
} lumi_plan_t;

static uint32_t lumi_eff_budget(
    uint32_t total_ram, uint32_t avail, uint32_t budget_cap,
    uint32_t dense_mib, uint32_t kv_mib,
    uint32_t pressure, uint32_t swapout) {
    uint32_t hw_safe = (total_ram * 65u) / 100u;
    if (budget_cap > 0u) {
        if (pressure >= 2u || swapout > 0u) return (budget_cap * 60u) / 100u;
        if (pressure == 1u)                 return (budget_cap * 80u) / 100u;
        return budget_cap;
    }
    uint32_t base = dense_mib + kv_mib;
    uint32_t av80 = (avail * 80u) / 100u;
    uint32_t av_c = (avail > 0u) ? ((av80 > base) ? av80 : base) : hw_safe;
    uint32_t raw  = (hw_safe < av_c) ? hw_safe : av_c;
    if (pressure >= 2u || swapout > 0u) return (raw * 60u) / 100u;
    if (pressure == 1u)                 return (raw * 80u) / 100u;
    return raw;
}

static lumi_plan_t lumi_plan(
    uint32_t total_ram, uint32_t avail, uint32_t budget_cap,
    uint32_t dense_mib, uint32_t kv_mib,
    uint32_t nl, uint32_t ne, uint32_t tk, uint32_t slice_kib,
    uint32_t pressure, uint32_t swapout) {
    lumi_plan_t p;
    uint32_t full_routed = ceil_mib_from_kib(nl * ne * slice_kib);
    uint32_t full_model  = dense_mib + kv_mib + full_routed;
    uint32_t hw_safe     = (total_ram * 65u) / 100u;
    uint32_t eff_bud     = lumi_eff_budget(total_ram, avail, budget_cap, dense_mib, kv_mib, pressure, swapout);
    p.eff_budget_mib = eff_bud;

    if (nl == 0u || ne == 0u || slice_kib == 0u) {
        p.regime = 0u; p.allow_inram = true; p.allow_bg_advise = true; p.allow_q4_arena = true;
        p.use_nocache_t1 = false; p.tier1_cap = ne;
        uint32_t s = (tk > 16u) ? tk : 16u;
        p.tier2_slots = (ne < s) ? ne : s;
        p.lean_batch_cap = 2048u;
        return p;
    }

    uint32_t regime = 0u;
    if (budget_cap > 0u) {
#ifdef MUTANT_1
        /* Mutant 1: ignores tight budget_cap and falls back to 70% total RAM */
        regime = (full_model > (total_ram * 70u) / 100u) ? 1u : 0u;
#else
        regime = (full_model > eff_bud || pressure > 0u || swapout > 0u) ? 1u : 0u;
#endif
    } else {
        regime = (full_model > hw_safe || pressure > 0u || swapout > 0u) ? 2u : 0u;
    }

    if (regime == 0u) {
        p.regime = 0u; p.allow_inram = true; p.allow_bg_advise = true; p.allow_q4_arena = true;
        p.use_nocache_t1 = false; p.tier1_cap = ne;
        uint32_t s = (tk > 16u) ? tk : 16u;
        p.tier2_slots = (ne < s) ? ne : s;
        p.lean_batch_cap = 2048u;
        return p;
    }

    uint32_t min_st = (tk > 1u) ? tk : 1u;
    if (ne < min_st) min_st = ne;
    uint32_t fit96  = 98304u / slice_kib;
    uint32_t cap32  = (fit96 < 32u) ? fit96 : 32u;
    uint32_t want   = (cap32 > min_st) ? cap32 : min_st;
    if (ne < want) want = ne;
    uint32_t t2     = (dense_mib + kv_mib + ceil_mib_from_kib(want * slice_kib) <= eff_bud)
                      ? want : min_st;
    uint32_t t2_mib = ceil_mib_from_kib(t2 * slice_kib);
    uint32_t base   = dense_mib + kv_mib + t2_mib;
    uint32_t rem    = (eff_bud > base) ? (eff_bud - base) : 0u;
    uint32_t lkib   = nl * slice_kib;
#ifdef MUTANT_2
    /* Mutant 2: rounds tier1_cap UP instead of DOWN, breaching eff_budget_mib! */
    uint32_t raw_c  = ((rem << 10) + lkib - 1u) / lkib;
#else
    uint32_t raw_c  = (rem << 10) / lkib;
#endif
    uint32_t t1     = (raw_c < ne) ? raw_c : ne;

    p.regime = regime;
    p.allow_inram = false;
    p.allow_bg_advise = false;
    p.allow_q4_arena = false;
    p.use_nocache_t1 = true;
    p.tier1_cap = t1;
    p.tier2_slots = t2;
    p.lean_batch_cap = 256u;
    return p;
}

static uint32_t lumi_slab_replace_action(
    bool slot_pinned, bool is_prefill, bool victim_decode_touched,
    uint32_t slot_gpu_ep, uint32_t comp_ep,
    uint32_t victim_u, uint32_t cand_u, uint32_t hyst) {
#ifdef MUTANT_3
    /* Mutant 3: omits QSBR epoch check -> GPU WAR race! */
    if (slot_pinned) return 0u;
#else
    if (slot_pinned || comp_ep < slot_gpu_ep) return 0u;
#endif
#ifdef MUTANT_4
    /* Mutant 4: allows prefill to evict decode-touched hot experts! */
    (void)is_prefill; (void)victim_decode_touched;
#else
    if (is_prefill && victim_decode_touched) return 1u;
#endif
    if (cand_u < victim_u + hyst) return 1u;
    return 2u;
}

static uint32_t lumi_shannon_utility(
    bool base_core, bool phase_match,
    uint32_t mass_q16, uint32_t waves, uint32_t h_mbits) {
    uint32_t b = base_core ? 1000000u : 0u;
    uint32_t p = phase_match ? 50000u : 0u;
    uint32_t m = (mass_q16 <= 65536u) ? mass_q16 : 65536u;
    uint32_t w = (waves <= 20u) ? (waves * 500u) : 10000u;
    uint32_t c = (h_mbits <= 600u) ? 8000u : ((h_mbits <= 1800u) ? 4000u : 0u);
#ifdef MUTANT_5
    /* Mutant 5: drops base-core dominance weight */
    b = 0u;
#endif
    return b + p + m + w + c;
}

static uint32_t host_os_probe_cache_action(
    bool has_snap, bool inflight,
    uint32_t age_ms, uint32_t ttl_ms, uint32_t hard_ms) {
    if (!has_snap) return 3u;
#ifdef MUTANT_6
    /* Mutant 6: ignores hard staleness ceiling -> serves arbitrarily stale pressure! */
    (void)hard_ms;
#else
    if (hard_ms < age_ms) return 3u;
#endif
    if (age_ms <= ttl_ms) return 0u;
    if (inflight) return 2u;
    return 1u;
}

int main(void) {
    /* 1. Verify LBR-1 across realistic MoE geometries (including 26B & 35B) */
    uint32_t tram  = nondet_uint32();
    uint32_t avail = nondet_uint32();
    uint32_t bcap  = nondet_uint32();
    uint32_t dense = nondet_uint32();
    uint32_t kv    = nondet_uint32();
    uint32_t nl    = nondet_uint32();
    uint32_t ne    = nondet_uint32();
    uint32_t tk    = nondet_uint32();
    uint32_t skib  = nondet_uint32();
    uint32_t prs   = nondet_uint32();
    uint32_t swp   = nondet_uint32();

#ifdef __CPROVER__
    __CPROVER_assume(tram == 16384u || tram == 32768u || tram == 65536u);
    __CPROVER_assume(avail <= tram);
    __CPROVER_assume(bcap >= 3072u && bcap <= 8192u);
    __CPROVER_assume(dense >= 1024u && dense <= 2560u);
    __CPROVER_assume(kv >= 256u && kv <= 768u);
    __CPROVER_assume(nl == 30u || nl == 40u);
    __CPROVER_assume(ne == 128u || ne == 256u);
    __CPROVER_assume(tk == 4u || tk == 8u);
    __CPROVER_assume(skib == 1992u || skib == 3267u);
    __CPROVER_assume(prs <= 2u && swp <= 1u);
#endif

    lumi_plan_t p = lumi_plan(tram, avail, bcap, dense, kv, nl, ne, tk, skib, prs, swp);
    uint32_t full_m = dense + kv + ceil_mib_from_kib(nl * ne * skib);
    if (full_m > p.eff_budget_mib) {
        assert(p.regime == 1u);
        assert(!p.allow_inram && !p.allow_bg_advise && !p.allow_q4_arena && p.use_nocache_t1);
        assert(p.lean_batch_cap == 256u);
        uint32_t min_st = (ne < tk) ? ne : tk;
        assert(p.tier2_slots >= min_st);
        uint32_t min_base = dense + kv + ceil_mib_from_kib(min_st * skib);
        if (min_base <= p.eff_budget_mib) {
            uint32_t used = dense + kv
                + ceil_mib_from_kib(p.tier2_slots * skib)
                + ceil_mib_from_kib(p.tier1_cap * nl * skib);
            assert(used <= p.eff_budget_mib);
        }
        uint64_t stride_b = (uint64_t)skib * 1024ULL;
        uint64_t layer_slab_b = (uint64_t)p.tier1_cap * stride_b;
        assert(layer_slab_b <= 0xFFFFFFFFULL);
        uint64_t base64 = 0x100000000ULL;
        if (p.tier1_cap > 0u) {
            uint64_t last_addr = base64 + (uint64_t)(p.tier1_cap - 1u) * stride_b;
            assert(last_addr >= base64);
        }
    }

    /* 2. Verify LBR-2 QSBR WAR safety & prefill decode-hot shield */
    bool pinned = nondet_bool(), is_pf = nondet_bool(), v_dt = nondet_bool();
    uint32_t s_ep = nondet_uint32(), c_ep = nondet_uint32();
    uint32_t vu = nondet_uint32(), cu = nondet_uint32(), hy = nondet_uint32();
#ifdef __CPROVER__
    __CPROVER_assume(s_ep <= 1000u && c_ep <= 1000u);
    __CPROVER_assume(vu <= 200000u && cu <= 200000u && hy <= 5000u);
#endif
    uint32_t ra = lumi_slab_replace_action(pinned, is_pf, v_dt, s_ep, c_ep, vu, cu, hy);
    if (ra == 2u) {
        assert(!pinned);
        assert(s_ep <= c_ep);
        assert(!(is_pf && v_dt));
        assert(cu >= vu + hy);
    }

    /* 3. Verify LBR-3 Base-Core dominance & phase boost */
    uint32_t m1 = nondet_uint32(), m2 = nondet_uint32();
    uint32_t w1 = nondet_uint32(), w2 = nondet_uint32();
    uint32_t h1 = nondet_uint32(), h2 = nondet_uint32();
#ifdef __CPROVER__
    __CPROVER_assume(m1 <= 100000u && m2 <= 100000u);
    __CPROVER_assume(w1 <= 100u && w2 <= 100u);
    __CPROVER_assume(h1 <= 4000u && h2 <= 4000u);
#endif
    assert(lumi_shannon_utility(false, true, m1, w1, h1) <
           lumi_shannon_utility(true, false, m2, w2, h2));
    assert(lumi_shannon_utility(false, false, m1, w1, h1) <
           lumi_shannon_utility(false, true, m1, w1, h1));

    /* 4. Verify LBR-4 HostOsProbe single-flight & hard staleness fail-closed */
    bool hsnap = nondet_bool(), infl = nondet_bool();
    uint32_t age = nondet_uint32();
#ifdef __CPROVER__
    __CPROVER_assume(age <= 5000u);
#endif
    uint32_t pa = host_os_probe_cache_action(hsnap, infl, age, 200u, 2000u);
    if (!hsnap)               assert(pa == 3u);
    if (age > 2000u)          assert(pa == 3u);
    if (infl)                 assert(pa != 1u);
    if (hsnap && age <= 2000u) assert(pa != 3u);

    return 0;
}
