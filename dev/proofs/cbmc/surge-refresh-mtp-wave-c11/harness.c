/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking Harness for:
 *   Bounded Hysteresis In-Place Elastic Surge Replacement, Zero-NVMe Tier-2 to
 *   Surge GPU Blit Promotion, and Dynamic Surge-Coupled Native MTP Wave-Union
 *   (`SurgeRefreshAndMtpWaveLaw.lean`).
 *
 * Intentional fault-injection mutants (each MUST trigger a CBMC assertion failure):
 *   -DMUTANT_1 : Admit Over-RAM Surge MTP under OS memory pressure
 *   -DMUTANT_2 : Fail to detach MTP slot when Surge contracts (`roi_admissible = false`)
 *   -DMUTANT_3 : Admit in-place Surge replacement for an expert already in Tier-1
 *   -DMUTANT_4 : Bypass multiplicative anti-thrash hysteresis on equal affinity
 *   -DMUTANT_5 : Admit Tier-2 to Surge GPU blit on an inflight async slot
 *   -DMUTANT_6 : Admit Tier-2 to Surge GPU blit on an unquiesced GPU epoch
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern bool nondet_bool(void);
extern uint32_t nondet_u32(void);

static uint32_t srm_effective_residency(uint32_t base_cnt, uint32_t surge_cnt, uint32_t n_experts)
{
    uint64_t sum = (uint64_t)base_cnt + (uint64_t)surge_cnt;
    return (sum > (uint64_t)n_experts) ? n_experts : (uint32_t)sum;
}

static bool srm_surge_mtp_turn_admissible(
    bool over_ram, bool split_ind_ready, bool mtp_warm, bool mtp_kv_synced,
    uint32_t pressure_level, uint32_t swapout_pps,
    uint32_t base_hot, uint32_t surge_live, uint32_t base_cap, uint32_t surge_cap,
    uint32_t n_experts, uint32_t top_k)
{
    if (!over_ram) return true;
#ifndef MUTANT_1
    if (pressure_level > 0U || swapout_pps > 0U) return false;
#else
    (void)pressure_level;
    if (swapout_pps > 0U) return false;
#endif
    uint32_t eff_hot = srm_effective_residency(base_hot, surge_live, n_experts);
    uint32_t eff_cap = srm_effective_residency(base_cap, surge_cap, n_experts);
    bool cond_a = ((uint64_t)eff_hot * 100ULL >= (uint64_t)n_experts * 30ULL);
    bool cond_b = ((uint64_t)eff_cap * 100ULL >= (uint64_t)n_experts * 28ULL) &&
                  ((uint64_t)eff_hot * 100ULL >= (uint64_t)n_experts * 15ULL);
    bool cond_c = (surge_live >= top_k) &&
                  ((uint64_t)eff_hot >= (uint64_t)top_k * 2ULL) &&
                  ((uint64_t)eff_cap >= (uint64_t)top_k * 2ULL);
    return split_ind_ready && mtp_warm && mtp_kv_synced &&
           (n_experts > 0U) && (top_k > 0U) && (cond_a || cond_b || cond_c);
}

static uint32_t srm_dynamic_mtp_slot_action(
    bool has_draft_fn, bool over_ram, bool currently_attached, bool roi_admissible,
    uint32_t pressure_level, uint32_t swapout_pps)
{
    if (!has_draft_fn) return currently_attached ? 2U : 0U;
    if (over_ram && (pressure_level > 0U || swapout_pps > 0U)) {
        return currently_attached ? 2U : 0U;
    }
    if (roi_admissible) return currently_attached ? 0U : 1U;
#ifdef MUTANT_2
    return 0U;
#else
    return currently_attached ? 2U : 0U;
#endif
}

static uint32_t srm_surge_replace_budget(
    uint32_t surge_cap, uint32_t pressure_level, uint32_t swapout_pps)
{
    if (pressure_level > 0U || swapout_pps > 0U || surge_cap == 0U) return 0U;
    uint32_t q = surge_cap / 4U;
    if (q < 1U) q = 1U;
    if (q > 8U) q = 8U;
    return q;
}

static bool srm_surge_replace_admissible(
    bool in_tier1, bool in_surge, bool victim_pinned,
    uint32_t pressure_level, uint32_t swapout_pps,
    uint32_t replaced_in_layer, uint32_t surge_cap,
    uint32_t cand_affinity, uint32_t victim_affinity, uint32_t hyst_pct)
{
    uint32_t budget = srm_surge_replace_budget(surge_cap, pressure_level, swapout_pps);
#ifdef MUTANT_3
    (void)in_tier1;
    bool disj_t1 = true;
#else
    bool disj_t1 = !in_tier1;
#endif
#ifdef MUTANT_4
    (void)hyst_pct;
    bool hyst_ok = (cand_affinity >= victim_affinity);
#else
    bool hyst_ok = ((uint64_t)cand_affinity * 100ULL >=
                    (uint64_t)victim_affinity * (100ULL + (uint64_t)hyst_pct));
#endif
    return disj_t1 && (!in_surge) && (!victim_pinned) &&
           (budget > 0U) && (replaced_in_layer < budget) &&
           (cand_affinity > 0U) && hyst_ok;
}

static bool srm_t2_to_surge_blit_admissible(
    bool slab_closed, bool t2_inflight,
    uint32_t surge_cap, uint32_t t2_slot, uint32_t stage_cap,
    uint32_t t2_layer, uint32_t target_layer,
    uint32_t t2_eid, uint32_t target_eid,
    uint32_t t2_gpu_ep, uint32_t completed_ep)
{
#ifdef MUTANT_5
    (void)t2_inflight;
    bool inf_ok = true;
#else
    bool inf_ok = !t2_inflight;
#endif
#ifdef MUTANT_6
    (void)t2_gpu_ep;
    (void)completed_ep;
    bool ep_ok = true;
#else
    bool ep_ok = (t2_gpu_ep <= completed_ep);
#endif
    return (!slab_closed) && inf_ok &&
           (surge_cap > 0U) && (t2_slot < stage_cap) &&
           (t2_layer == target_layer) && (t2_eid == target_eid) && ep_ok;
}

int main(void)
{
    /* 1. Surge-inclusive Over-RAM MTP turn admission */
    bool over_ram = nondet_bool();
    bool spl_ok = nondet_bool();
    bool mtp_w = nondet_bool();
    bool mtp_kv = nondet_bool();
    uint32_t prs = nondet_u32();
    uint32_t swp = nondet_u32();
    uint32_t b_hot = nondet_u32();
    uint32_t s_liv = nondet_u32();
    uint32_t b_cap = nondet_u32();
    uint32_t s_cap = nondet_u32();
    uint32_t n_exp = nondet_u32();
    uint32_t top_k = nondet_u32();
    __CPROVER_assume(prs <= 3U && swp <= 10U);
    __CPROVER_assume(n_exp <= 512U && top_k <= 16U);
    __CPROVER_assume(b_hot <= 512U && s_liv <= 256U && b_cap <= 512U && s_cap <= 256U);

    bool mtp_ok = srm_surge_mtp_turn_admissible(
        over_ram, spl_ok, mtp_w, mtp_kv, prs, swp, b_hot, s_liv, b_cap, s_cap, n_exp, top_k);
    if (!over_ram) assert(mtp_ok);
    if (over_ram && (prs > 0U || swp > 0U)) assert(!mtp_ok);
    assert(!srm_surge_mtp_turn_admissible(true, true, true, true, 0U, 0U, 13U, 0U, 13U, 0U, 256U, 8U));
    assert(srm_surge_mtp_turn_admissible(true, true, true, true, 0U, 0U, 13U, 23U, 13U, 23U, 256U, 8U));
    assert(srm_surge_mtp_turn_admissible(true, true, true, true, 0U, 0U, 31U, 60U, 31U, 60U, 256U, 8U));

    /* 2. Dynamic MTP slot attach / detach invariants */
    bool has_df = nondet_bool();
    bool cur_att = nondet_bool();
    bool roi_ok = nondet_bool();
    uint32_t dact = srm_dynamic_mtp_slot_action(has_df, over_ram, cur_att, roi_ok, prs, swp);
    assert(dact <= 2U);
    if (!has_df) assert(dact != 1U);
    if (has_df && over_ram && cur_att && (prs > 0U || swp > 0U)) assert(dact == 2U);
    if (has_df && cur_att && !roi_ok && prs == 0U && swp == 0U) assert(dact == 2U);
    if (has_df && !cur_att && roi_ok && prs == 0U && swp == 0U) assert(dact == 1U);

    /* 3. Bounded hysteresis in-place Surge replacement invariants */
    bool in_t1 = nondet_bool();
    bool in_sg = nondet_bool();
    bool v_pin = nondet_bool();
    uint32_t rep_n = nondet_u32();
    uint32_t sg_cap = nondet_u32();
    uint32_t c_aff = nondet_u32();
    uint32_t v_aff = nondet_u32();
    uint32_t hyst = nondet_u32();
    __CPROVER_assume(rep_n <= 16U && sg_cap <= 256U);
    __CPROVER_assume(c_aff <= 1000000U && v_aff <= 1000000U && hyst <= 100U);

    bool rep_ok = srm_surge_replace_admissible(
        in_t1, in_sg, v_pin, prs, swp, rep_n, sg_cap, c_aff, v_aff, hyst);
    if (in_t1 || in_sg || v_pin || prs > 0U || swp > 0U || sg_cap == 0U) assert(!rep_ok);
    if (v_aff > 0U && c_aff <= v_aff && hyst > 0U) assert(!rep_ok);
    if (rep_ok) {
        assert(rep_n < sg_cap);
        assert(rep_n < 8U);
        assert(c_aff > 0U);
    }

    /* 4. Zero-NVMe Tier-2 to Surge GPU blit safety invariants */
    bool s_cls = nondet_bool();
    bool t2_inf = nondet_bool();
    uint32_t t2_s = nondet_u32();
    uint32_t st_cap = nondet_u32();
    uint32_t t2_l = nondet_u32();
    uint32_t tg_l = nondet_u32();
    uint32_t t2_e = nondet_u32();
    uint32_t tg_e = nondet_u32();
    uint32_t t2_ep = nondet_u32();
    uint32_t c_ep = nondet_u32();
    __CPROVER_assume(t2_s <= 512U && st_cap <= 512U && t2_l <= 64U && tg_l <= 64U);
    __CPROVER_assume(t2_e <= 512U && tg_e <= 512U && t2_ep <= 1000U && c_ep <= 1000U);

    bool blit_ok = srm_t2_to_surge_blit_admissible(
        s_cls, t2_inf, sg_cap, t2_s, st_cap, t2_l, tg_l, t2_e, tg_e, t2_ep, c_ep);
    if (s_cls || t2_inf || sg_cap == 0U || t2_s >= st_cap ||
        t2_l != tg_l || t2_e != tg_e || t2_ep > c_ep) {
        assert(!blit_ok);
    }

    return 0;
}
