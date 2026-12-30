/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking Harness for:
 *   Machine-Adaptive DFlash Elastic Admission, Fused-MoE K-Scaled Shannon
 *   Working-Set Single-CB, Surge-Backed DFlash Speculative Fastpath, and
 *   Partial-Surge Split-Ind MTP Width Cap (`ElasticSurgeDflashAndMtpWidthLaw.lean`).
 *
 * Intentional fault-injection mutants (each MUST trigger a CBMC assertion failure):
 *   -DMUTANT_1 : Admit DFlash load under OS memory pressure (`pressure_level > 0`)
 *   -DMUTANT_2 : Violate `base_floor + dflash_ram <= 65% * total_ram` ceiling
 *   -DMUTANT_3 : Admit Fused-MoE Surge Single-CB on prefill (`batch > 16`)
 *   -DMUTANT_4 : Keep Surge-backed DFlash fastpath active when Surge is contracted (`surge_live == 0`)
 *   -DMUTANT_5 : Allow `B = 3` (`rollout = 2`) under partial Surge (`eff_live < 25% * E`)
 *   -DMUTANT_6 : Preserve stale MTP latency EWMA across `recal_pending = true`
 *   -DMUTANT_7 : Allocate non-zero Surge slots when `observed_max_c == 0`
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern bool nondet_bool(void);
extern uint32_t nondet_u32(void);

static bool esd_dflash_load_admissible(
    bool has_ckpt, uint32_t total_ram_mib, uint32_t avail_mib,
    uint32_t base_floor_mib, uint32_t dflash_ram_mib,
    uint32_t pressure_level, uint32_t swapout_pps)
{
    uint64_t hw_safe = ((uint64_t)total_ram_mib * 65ULL) / 100ULL;
    uint64_t os_res = ((uint64_t)total_ram_mib * 10ULL) / 100ULL;
#ifdef MUTANT_1
    (void)pressure_level;
    bool prs_ok = (swapout_pps == 0U);
#else
    bool prs_ok = (pressure_level == 0U) && (swapout_pps == 0U);
#endif
#ifdef MUTANT_2
    bool ceil_ok = true;
#else
    bool ceil_ok = ((uint64_t)base_floor_mib + (uint64_t)dflash_ram_mib <= hw_safe);
#endif
    return has_ckpt && prs_ok && (total_ram_mib > 0U) && (dflash_ram_mib > 0U) &&
           ceil_ok && ((uint64_t)dflash_ram_mib + os_res <= (uint64_t)avail_mib);
}

static bool esd_fused_surge_single_cb_admissible(
    bool closed, bool has_recurrent, bool t2_ready,
    uint32_t batch, uint32_t max_batch, uint32_t cooldown,
    uint32_t surge_live, uint32_t eff_live, uint32_t n_experts, uint32_t top_k)
{
#ifdef MUTANT_3
    uint32_t cap_b = max_batch;
#else
    uint32_t cap_b = (max_batch < 16U) ? max_batch : 16U;
#endif
    bool pct_ok = ((uint64_t)eff_live * 100ULL >= (uint64_t)n_experts * 25ULL);
    bool k_ok = (surge_live >= top_k) && ((uint64_t)eff_live >= (uint64_t)top_k * 2ULL);
    return (!closed) && (!has_recurrent) && t2_ready &&
           (batch >= 1U) && (batch <= cap_b) &&
           (cooldown == 0U) && (surge_live > 0U) &&
           (n_experts > 0U) && (top_k > 0U) &&
           (eff_live >= top_k) && (pct_ok || k_ok);
}

static bool esd_surge_dflash_fastpath_admissible(
    bool inram_strided, bool t2_ready, bool coal_ready,
    uint32_t pressure_level, uint32_t swapout_pps,
    uint32_t surge_live, uint32_t eff_live, uint32_t n_experts, uint32_t top_k)
{
    if (inram_strided) return true;
#ifdef MUTANT_4
    bool sg_ok = true;
#else
    bool sg_ok = (surge_live >= top_k);
#endif
    return t2_ready && coal_ready &&
           (pressure_level == 0U) && (swapout_pps == 0U) &&
           (n_experts > 0U) && (top_k > 0U) &&
           sg_ok && ((uint64_t)eff_live >= (uint64_t)top_k * 2ULL);
}

static uint32_t esd_surge_mtp_rollout_cap(
    bool over_ram, bool split_ind_ready,
    uint32_t cfg_roll, uint32_t ent_roll,
    uint32_t surge_live, uint32_t eff_live, uint32_t n_experts)
{
    if (!over_ram) return ent_roll;
    if (!split_ind_ready) return (ent_roll < 1U) ? ent_roll : 1U;
    bool partial = (surge_live > 0U) && (n_experts > 0U) &&
                   ((uint64_t)eff_live * 100ULL < (uint64_t)n_experts * 25ULL);
#ifdef MUTANT_5
    (void)partial;
    uint32_t floor_r = (cfg_roll < 2U) ? cfg_roll : 2U;
    return (ent_roll > floor_r) ? ent_roll : floor_r;
#else
    if (partial) {
        uint32_t m = (ent_roll > 1U) ? ent_roll : 1U;
        return (m < 1U) ? m : 1U;
    }
    uint32_t floor_r = (cfg_roll < 2U) ? cfg_roll : 2U;
    return (ent_roll > floor_r) ? ent_roll : floor_r;
#endif
}

static bool esd_mtp_preserve_ewma(
    bool residency_improved, bool recal_pending,
    uint32_t pressure_level, uint32_t swapout_pps)
{
#ifdef MUTANT_6
    (void)recal_pending;
    bool rec_ok = true;
#else
    bool rec_ok = !recal_pending;
#endif
    return residency_improved && rec_ok && (pressure_level == 0U) && (swapout_pps == 0U);
}

static uint32_t esd_surge_working_set_slot_target(
    uint32_t scap, uint32_t base_cap, uint32_t n_experts,
    uint32_t top_k, uint32_t observed_max_c)
{
#ifdef MUTANT_7
    if (scap == 0U) return 0U;
#else
    if (scap == 0U || observed_max_c == 0U) return 0U;
#endif
    uint32_t k_min = (top_k == 0U) ? 1U : top_k;
    uint64_t obs_need = (uint64_t)observed_max_c + (uint64_t)k_min;
    uint64_t k_ws = (uint64_t)k_min * 3ULL;
    uint64_t q_floor = ((uint64_t)n_experts * 25ULL + 99ULL) / 100ULL;
    uint64_t q_extra = (q_floor > (uint64_t)base_cap) ? (q_floor - (uint64_t)base_cap) : 0ULL;
    uint64_t target = obs_need;
    if (k_ws > target) target = k_ws;
    if (q_extra > target) target = q_extra;
    return ((uint64_t)scap < target) ? scap : (uint32_t)target;
}

int main(void)
{
    /* 1. Machine-Adaptive DFlash Elastic Admission */
    bool has_ckpt = nondet_bool();
    uint32_t tr = nondet_u32();
    uint32_t av = nondet_u32();
    uint32_t bf = nondet_u32();
    uint32_t df = nondet_u32();
    uint32_t prs = nondet_u32();
    uint32_t swp = nondet_u32();
    __CPROVER_assume(tr <= 131072U && av <= 131072U && bf <= 131072U && df <= 4096U);
    __CPROVER_assume(prs <= 3U && swp <= 10U);

    bool df_ok = esd_dflash_load_admissible(has_ckpt, tr, av, bf, df, prs, swp);
    if (prs > 0U || swp > 0U) assert(!df_ok);
    if (df_ok) {
        assert((uint64_t)bf + (uint64_t)df <= ((uint64_t)tr * 65ULL) / 100ULL);
        assert((uint64_t)df + ((uint64_t)tr * 10ULL) / 100ULL <= (uint64_t)av);
    }
    assert(esd_dflash_load_admissible(true, 32768U, 10240U, 3686U, 384U, 0U, 0U));
    assert(!esd_dflash_load_admissible(true, 32768U, 10240U, 21200U, 384U, 0U, 0U));

    /* 2. Fused-MoE K-Scaled Shannon Single-CB Admission */
    bool cls = nondet_bool();
    bool rec = nondet_bool();
    bool t2r = nondet_bool();
    uint32_t b = nondet_u32();
    uint32_t mb = nondet_u32();
    uint32_t cd = nondet_u32();
    uint32_t sl = nondet_u32();
    uint32_t ef = nondet_u32();
    uint32_t ne = nondet_u32();
    uint32_t tk = nondet_u32();
    __CPROVER_assume(b <= 64U && mb <= 64U && cd <= 16U);
    __CPROVER_assume(ne <= 512U && tk <= 16U && sl <= 256U && ef <= 512U);

    bool cb_ok = esd_fused_surge_single_cb_admissible(cls, rec, t2r, b, mb, cd, sl, ef, ne, tk);
    if (b > 16U) assert(!cb_ok);
    if (cls || rec || sl == 0U) assert(!cb_ok);
    assert(esd_fused_surge_single_cb_admissible(false, false, true, 8U, 16U, 0U, 22U, 30U, 128U, 8U));
    assert(!esd_fused_surge_single_cb_admissible(false, false, true, 24U, 32U, 0U, 22U, 30U, 128U, 8U));

    /* 3. Surge-Backed DFlash Fastpath Admission */
    bool ir = nondet_bool();
    bool coal = nondet_bool();
    bool fp_ok = esd_surge_dflash_fastpath_admissible(ir, t2r, coal, prs, swp, sl, ef, ne, tk);
    if (ir) assert(fp_ok);
    if (!ir && (prs > 0U || swp > 0U || sl == 0U)) assert(!fp_ok);
    assert(!esd_surge_dflash_fastpath_admissible(false, true, true, 0U, 0U, 0U, 24U, 128U, 8U));
    assert(esd_surge_dflash_fastpath_admissible(false, true, true, 0U, 0U, 22U, 30U, 128U, 8U));

    /* 4. Partial-Surge MTP Width Cap & Cross-Turn EWMA Retention */
    bool ov = nondet_bool();
    bool spl = nondet_bool();
    uint32_t cfgr = nondet_u32();
    uint32_t entr = nondet_u32();
    __CPROVER_assume(cfgr <= 4U && entr <= 4U);
    uint32_t rcap = esd_surge_mtp_rollout_cap(ov, spl, cfgr, entr, sl, ef, ne);
    if (!ov) assert(rcap == entr);
    if (ov && spl && sl > 0U && ne > 0U && (uint64_t)ef * 100ULL < (uint64_t)ne * 25ULL) {
        assert(rcap <= 1U);
    }
    assert(esd_surge_mtp_rollout_cap(true, true, 2U, 2U, 26U, 34U, 256U) == 1U);

    bool rimp = nondet_bool();
    bool rpen = nondet_bool();
    bool keep = esd_mtp_preserve_ewma(rimp, rpen, prs, swp);
    if (rpen || prs > 0U || swp > 0U) assert(!keep);
    assert(!esd_mtp_preserve_ewma(true, true, 0U, 0U));
    assert(esd_mtp_preserve_ewma(true, false, 0U, 0U));

    /* 5. K-Scaled Shannon Working-Set Surge Slot Target (ESD-5) */
    uint32_t scap = nondet_u32();
    uint32_t bcap = nondet_u32();
    uint32_t obs_c = nondet_u32();
    __CPROVER_assume(scap <= 256U && bcap <= 128U && obs_c <= 256U);
    uint32_t ws_tgt = esd_surge_working_set_slot_target(scap, bcap, ne, tk, obs_c);
    assert(ws_tgt <= scap);
    if (scap == 0U || obs_c == 0U) assert(ws_tgt == 0U);
    if (obs_c > 0U && ((uint64_t)ne * 25ULL + 99ULL) / 100ULL <= (uint64_t)bcap + (uint64_t)scap) {
        assert(((uint64_t)ne * 25ULL + 99ULL) / 100ULL <= (uint64_t)bcap + (uint64_t)ws_tgt);
    }
    assert(esd_surge_working_set_slot_target(30U, 8U, 128U, 8U, 7U) == 24U);
    assert(esd_surge_working_set_slot_target(32U, 8U, 256U, 8U, 10U) == 32U);
    assert(esd_surge_working_set_slot_target(30U, 8U, 128U, 8U, 0U) == 0U);
    return 0;
}
