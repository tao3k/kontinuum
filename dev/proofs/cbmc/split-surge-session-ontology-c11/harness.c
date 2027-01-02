/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking Harness for:
 *   Split-MoE Ontology-Surge Single-CB, Zero-Deferral LUMI Tier-1 Hot-Reload,
 *   Session-Coherent Ontology-Memory Surge Lease Retention, and Wave-Union Cold
 *   Amortization (`SplitSurgeAndSessionOntologyLaw.lean`).
 *
 * Intentional fault-injection mutants (each MUST trigger a CBMC assertion failure):
 *   -DMUTANT_1 : Admit ungated recurrent Split-MoE into Single-CB
 *   -DMUTANT_2 : Admit zero-surge Split-MoE into targeted Surge Single-CB
 *   -DMUTANT_3 : Defer mid-decode eviction on LUMI fixed-buffer slabs
 *   -DMUTANT_4 : Retain Surge instead of contracting under OS pressure
 *   -DMUTANT_5 : Leak Surge on ontology invalidation / session close
 *   -DMUTANT_6 : Ignore idle lease TTL expiry on quiescent tick
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern bool nondet_bool(void);
extern uint32_t nondet_u32(void);

static bool sso_split_surge_single_cb_admissible(
    bool closed, bool split_ind_ready, bool t2_ready,
    bool ind_gate_ready, bool compact_plan_ready, bool has_save_res,
    bool has_recurrent, bool gated_rec_ready, bool gated_batch_rec_ready,
    uint32_t batch, uint32_t max_ind_b, uint32_t gdn_ro,
    uint32_t cooldown_left, uint32_t surge_live, uint32_t eff_live,
    uint32_t n_experts, uint32_t top_k)
{
    uint32_t b_cap = (max_ind_b < 8U) ? max_ind_b : 8U;
#ifdef MUTANT_1
    bool rec_ok = true;
#else
    bool rec_ok = (!has_recurrent) || gated_rec_ready;
#endif
#ifdef MUTANT_2
    bool surge_ok = true;
#else
    bool surge_ok = (surge_live > 0U);
#endif
    bool batch_rec_ok = (batch == 1U) || (!has_recurrent) || (gdn_ro > 0U) || gated_batch_rec_ready;
    return (!closed) && split_ind_ready && t2_ready && ind_gate_ready &&
           compact_plan_ready && has_save_res && rec_ok &&
           (batch >= 1U) && (batch <= b_cap) && batch_rec_ok &&
           (cooldown_left == 0U) && surge_ok &&
           (n_experts > 0U) && (top_k > 0U) && (eff_live >= top_k) &&
           (((uint64_t)eff_live * 100ULL >= (uint64_t)n_experts * 15ULL) ||
            ((surge_live >= top_k) && ((uint64_t)eff_live >= (uint64_t)top_k * 2ULL)));
}

static bool sso_lumi_mid_decode_defer_evict(
    bool has_lumi_slab, bool split_t2_direct, bool is_prefill)
{
#ifdef MUTANT_3
    (void)has_lumi_slab;
    return split_t2_direct && (!is_prefill);
#else
    if (has_lumi_slab) return false;
    return split_t2_direct && (!is_prefill);
#endif
}

static uint32_t sso_adaptive_lease_ttl_sec(
    uint32_t avail_ram_mib, uint32_t total_ram_mib,
    uint32_t pressure_level, uint32_t swapout_pps)
{
    if (pressure_level > 0U || swapout_pps > 0U || total_ram_mib == 0U) {
        return 0U;
    }
    uint64_t scaled = ((uint64_t)avail_ram_mib * 150ULL) / (uint64_t)total_ram_mib;
    if (scaled < 5ULL) scaled = 5ULL;
    if (scaled > 120ULL) scaled = 120ULL;
    return (uint32_t)scaled;
}

static uint32_t sso_session_surge_lease_action(
    uint32_t event_kind, bool same_concept,
    uint32_t pressure_level, uint32_t swapout_pps,
    uint32_t idle_sec, uint32_t lease_ttl_sec,
    bool surge_active, bool has_learned_affinity)
{
    if (pressure_level > 0U || swapout_pps > 0U) {
#ifdef MUTANT_4
        return surge_active ? 1U : 0U;
#else
        return surge_active ? 3U : 0U;
#endif
    }
    if (event_kind == 3U || event_kind == 4U) {
#ifdef MUTANT_5
        return 0U;
#else
        return surge_active ? 3U : 0U;
#endif
    }
    if (event_kind == 2U) {
#ifdef MUTANT_6
        return 0U;
#else
        return (surge_active && idle_sec > lease_ttl_sec) ? 3U : 0U;
#endif
    }
    if (event_kind == 1U) {
        if (surge_active) return 1U;
        if (has_learned_affinity && lease_ttl_sec > 0U) return 2U;
        return 0U;
    }
    if (event_kind == 0U) {
        if (surge_active) return same_concept ? 1U : 3U;
        if (has_learned_affinity && lease_ttl_sec > 0U) return 2U;
        return 0U;
    }
    return 0U;
}

static uint64_t sso_wave_union_kib_per_tok(
    uint32_t batch_width, uint32_t unique_cold, uint32_t slice_kib, bool all_resident)
{
    if (all_resident || batch_width == 0U) return 0ULL;
    return ((uint64_t)unique_cold * (uint64_t)slice_kib) / (uint64_t)batch_width;
}

int main(void)
{
    /* 1. Split-MoE Ontology-Surge Single-CB safety invariants */
    bool closed = nondet_bool();
    bool split_ok = nondet_bool();
    bool t2_ok = nondet_bool();
    bool ig_ok = nondet_bool();
    bool cmp_ok = nondet_bool();
    bool sres_ok = nondet_bool();
    bool has_rec = nondet_bool();
    bool grec_ok = nondet_bool();
    bool gbrec_ok = nondet_bool();
    uint32_t batch = nondet_u32();
    uint32_t max_b = nondet_u32();
    uint32_t gdn_ro = nondet_u32();
    uint32_t cd = nondet_u32();
    uint32_t sg_live = nondet_u32();
    uint32_t eff_live = nondet_u32();
    uint32_t n_exp = nondet_u32();
    uint32_t top_k = nondet_u32();

    __CPROVER_assume(batch <= 16U && max_b <= 16U && gdn_ro <= 2U && cd <= 8U);
    __CPROVER_assume(n_exp <= 512U && top_k <= 16U && sg_live <= 256U && eff_live <= 512U);

    bool admit = sso_split_surge_single_cb_admissible(
        closed, split_ok, t2_ok, ig_ok, cmp_ok, sres_ok,
        has_rec, grec_ok, gbrec_ok, batch, max_b, gdn_ro, cd,
        sg_live, eff_live, n_exp, top_k);

    if (closed) assert(!admit);
    if (has_rec && !grec_ok) assert(!admit);
    if (sg_live == 0U) assert(!admit);
    if (cd > 0U) assert(!admit);
    if (admit) {
        assert(eff_live >= top_k);
        assert(((uint64_t)eff_live * 100ULL >= (uint64_t)n_exp * 15ULL) ||
               ((sg_live >= top_k) && ((uint64_t)eff_live >= (uint64_t)top_k * 2ULL)));
        assert(batch >= 1U && batch <= 8U);
    }

    /* 2. Zero mid-decode eviction deferral on fixed-buffer LUMI slabs */
    bool has_lumi = nondet_bool();
    bool t2_dir = nondet_bool();
    bool is_pf = nondet_bool();
    bool defer = sso_lumi_mid_decode_defer_evict(has_lumi, t2_dir, is_pf);
    if (has_lumi) assert(!defer);
    if (!has_lumi) assert(defer == (t2_dir && !is_pf));

    /* 3. Session-coherent Ontology Surge Lease & adaptive TTL invariants */
    uint32_t avail = nondet_u32();
    uint32_t total = nondet_u32();
    uint32_t prs = nondet_u32();
    uint32_t swp = nondet_u32();
    uint32_t idle = nondet_u32();
    uint32_t ev = nondet_u32();
    bool same_c = nondet_bool();
    bool active = nondet_bool();
    bool learned = nondet_bool();

    __CPROVER_assume(total <= 524288U && avail <= total);
    __CPROVER_assume(prs <= 3U && swp <= 10U && idle <= 600U && ev <= 5U);

    uint32_t ttl = sso_adaptive_lease_ttl_sec(avail, total, prs, swp);
    if (prs > 0U || swp > 0U || total == 0U) {
        assert(ttl == 0U);
    } else {
        assert(ttl >= 5U && ttl <= 120U);
    }

    uint32_t act = sso_session_surge_lease_action(ev, same_c, prs, swp, idle, ttl, active, learned);
    if ((prs > 0U || swp > 0U) && active) assert(act == 3U);
    if ((prs > 0U || swp > 0U) && !active) assert(act == 0U);
    if ((ev == 3U || ev == 4U) && active) assert(act == 3U);
    if (ev == 2U && active && idle > ttl) assert(act == 3U);
    if (ev == 0U && prs == 0U && swp == 0U && active && same_c) assert(act == 1U);
    if (ev == 0U && prs == 0U && swp == 0U && active && !same_c) assert(act == 3U);

    /* 4. Wave-union cold NVMe amortization monotonicity */
    uint32_t bw = nondet_u32();
    uint32_t uc = nondet_u32();
    uint32_t sk = nondet_u32();
    __CPROVER_assume(bw >= 1U && bw <= 8U && uc <= 64U && sk <= 8192U);
    uint64_t k_b = sso_wave_union_kib_per_tok(bw, uc, sk, false);
    uint64_t k_1 = sso_wave_union_kib_per_tok(1U, uc, sk, false);
    assert(k_b <= k_1);
    assert(sso_wave_union_kib_per_tok(bw, uc, sk, true) == 0ULL);

    return 0;
}
