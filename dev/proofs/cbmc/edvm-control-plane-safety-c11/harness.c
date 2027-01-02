/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & Mutation-Kill Harness for EDVM Control-Plane
 * Safety & Smooth Q3/Q2 Pyramid Tiering:
 *   1. Caller certificate-floor preservation (`runner_asym_bkl_attach_admissible`)
 *   2. Cooldown-tick epistemic canary sanctity (`dflash_cooldown_skip_inc_admissible`)
 *   3. Resident zero-miss governance parity (`resident_zero_miss_gov_parity`)
 *   4. Quantized surge-slab prior-slot bijection & fail-closed GPU unbind (`q2_slab_mutation_guard`)
 *   5. Smooth Q3/Q2 cold-tail pyramid tier budget & full-coverage partition
 *      (`smooth_pyramid_tier_budget_mib`, `smooth_pyramid_tier_full_coverage`)
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

static uint64_t u64_min(uint64_t a, uint64_t b) { return a < b ? a : b; }
static uint64_t u64_max(uint64_t a, uint64_t b) { return a > b ? a : b; }
static uint64_t u64_sub_sat(uint64_t a, uint64_t b) { return a > b ? (a - b) : 0; }

static bool runner_asym_bkl_attach_admissible(
    bool has_custom_cert, bool exact_lossless, bool has_drv,
    bool dflash_ok, bool topo_ok, uint64_t caller_floor_rank) {
#ifdef MUTANT_1
    /* Defect: ignores exact_lossless, downgrading strict lossless callers */
    (void)exact_lossless;
    return (!has_custom_cert && has_drv && dflash_ok && topo_ok && caller_floor_rank < 2);
#elif defined(MUTANT_2)
    /* Defect: ignores caller_floor_rank == 2 (ZeroUlpExact) */
    (void)caller_floor_rank;
    return (!has_custom_cert && !exact_lossless && has_drv && dflash_ok && topo_ok);
#else
    return (!has_custom_cert && !exact_lossless && has_drv && dflash_ok && topo_ok &&
            caller_floor_rank < 2);
#endif
}

static bool dflash_cooldown_skip_inc_admissible(
    bool had_veto_cd, bool had_cd, bool res_zm,
    bool overram_pre_ok, bool res_pre_ok,
    uint64_t veto_cd_after, uint64_t cd_after) {
#ifdef MUTANT_3
    /* Defect: ignores entry cooldown flags, falsely incrementing skips on calm expiry */
    (void)had_veto_cd;
    (void)had_cd;
    return (veto_cd_after == 0 && cd_after == 0 &&
            (res_zm ? !res_pre_ok : !overram_pre_ok));
#else
    return (!had_veto_cd && !had_cd && veto_cd_after == 0 && cd_after == 0 &&
            (res_zm ? !res_pre_ok : !overram_pre_ok));
#endif
}

static uint64_t q2_slab_mutation_guard_packed(
    bool has_prev, uint64_t prev_slot, uint64_t dst_slot, uint64_t q2_cap,
    bool requant_ok, bool in_q4_surge) {
#ifdef MUTANT_4
    /* Defect: never evicts prior distinct slot when relocating eid */
    uint64_t evict_prior = 0;
    (void)has_prev; (void)prev_slot; (void)dst_slot; (void)q2_cap;
#else
    uint64_t evict_prior = (has_prev && prev_slot < q2_cap && prev_slot != dst_slot) ? 1 : 0;
#endif
#ifdef MUTANT_5
    /* Defect: skips fail-closed GPU unbind on requant failure */
    uint64_t unbind_fail = 0;
    (void)requant_ok; (void)in_q4_surge;
#else
    uint64_t unbind_fail = (!requant_ok && !in_q4_surge) ? 2 : 0;
#endif
    return evict_prior + unbind_fail;
}

static uint64_t smooth_pyramid_tier_budget_mib(
    bool q3_sup, bool q2_sup,
    uint64_t tram, uint64_t av, uint64_t bfl, uint64_t bsg,
    uint64_t bc, uint64_t nl, uint64_t ne, uint64_t q4k, uint64_t q2k,
    uint64_t prs, uint64_t swp) {
#ifdef MUTANT_6
    /* Defect: ignores OS pressure/swapout stress */
    if (tram == 0 || av == 0 || nl == 0 || ne <= bc || !q3_sup || !q2_sup ||
        q2k == 0 || q4k <= q2k) {
        return bsg;
    }
    (void)prs; (void)swp;
#else
    if (prs > 0 || swp > 0 || tram == 0 || av == 0 || nl == 0 || ne <= bc ||
        !q3_sup || !q2_sup || q2k == 0 || q4k <= q2k) {
        return bsg;
    }
#endif
    uint64_t hw_safe = (tram * 65) / 100;
    uint64_t hw_room = u64_sub_sat(hw_safe, bfl);
    uint64_t calm_cap = u64_min((av * 70) / 100, hw_room);
    uint64_t rem = ne - bc;
    uint64_t fq2 = (nl * rem * q2k + 1023) / 1024;
    uint64_t fq3 = (fq2 * 7 + 4) / 5;
    uint64_t fq4 = (nl * rem * q4k + 1023) / 1024;
    uint64_t min_tri25 = fq2 + (3 * u64_sub_sat(fq3, fq2) + 3) / 4;
    uint64_t min_tri50 = fq2 + (u64_sub_sat(fq3, fq2) + 1) / 2;
    if (fq3 <= calm_cap) {
        return u64_min(calm_cap, u64_max(bsg, u64_min(fq4, fq3)));
    }
    if (min_tri25 <= calm_cap) {
        return u64_min(calm_cap, u64_max(bsg, min_tri25));
    }
#ifdef MUTANT_7
    /* Defect: omits smooth <= 50% Q2 cold-tail tier (re-introduces -50% cliff!) */
    (void)min_tri50;
    return bsg;
#elif defined(MUTANT_8)
    /* Defect: unlocks full Q2 even when calm_cap < fq2 (violates 50% cold-tail cap & leaks Over-RAM!) */
    return u64_min(calm_cap, u64_max(bsg, fq2));
#else
    if (min_tri50 <= calm_cap) {
        return u64_min(calm_cap, u64_max(bsg, min_tri50));
    }
    return bsg;
#endif
}

static bool smooth_pyramid_tier_full_coverage(
    bool q3_sup, bool q2_sup,
    uint64_t sm, uint64_t bc, uint64_t nl, uint64_t ne, uint64_t q3k, uint64_t q2k) {
    uint64_t rem = u64_sub_sat(ne, bc);
    uint64_t bud = sm * 1024;
    uint64_t q3l = nl * q3k;
    uint64_t q2l = nl * q2k;
    if (!q3_sup || nl == 0 || rem == 0 || q3l == 0) return false;
    if (bud >= rem * q3l) return true;
    if (q2_sup && q2l > 0 && q3l > q2l && bud >= rem * q2l) {
        uint64_t q3_cap = u64_min(rem, (bud - rem * q2l) / (q3l - q2l));
        uint64_t q2_cap = rem - q3_cap;
        return (2 * q2_cap <= rem);
    }
    return false;
}

static bool dflash_shortlist_tau_prior_active(
    uint64_t lane, bool sl_buf_valid, uint64_t k_fr, uint64_t vocab_size) {
#ifdef MUTANT_9
    /* Defect: omits lane < 2 guard, wrongly activating shortlist tau prior on ZeroUlpExact */
    (void)lane;
    return (sl_buf_valid && vocab_size > 65536ULL && k_fr >= 16384ULL && k_fr < vocab_size);
#else
    return (lane < 2ULL && sl_buf_valid && vocab_size > 65536ULL &&
            k_fr >= 16384ULL && k_fr < vocab_size);
#endif
}

static uint64_t slab_cert_kind_and_floor_rank(uint64_t cert_kind_code, uint64_t floor_q16) {
    if (cert_kind_code == 2ULL || floor_q16 >= 65536ULL) return 2ULL;
    if (cert_kind_code == 0ULL) return 0ULL;
    if (cert_kind_code == 1ULL) return 1ULL;
#ifdef MUTANT_10
    /* Defect: falls through custom-q16 (code 3) as ZeroUlpExact (rank 2) */
    return 2ULL;
#else
    if (cert_kind_code == 3ULL) return (floor_q16 >= 52429ULL) ? 1ULL : 0ULL;
    return 2ULL;
#endif
}

int main(void) {
    /* 1. Caller certificate-floor preservation */
    bool hc = nondet_bool(), ex = nondet_bool(), hd = nondet_bool(),
         df = nondet_bool(), tp = nondet_bool();
    uint64_t rk = nondet_uint32();
    __CPROVER_assume(rk <= 4);
    if (ex || rk >= 2 || hc) {
        assert(!runner_asym_bkl_attach_admissible(hc, ex, hd, df, tp, rk));
    }
    assert(runner_asym_bkl_attach_admissible(false, false, true, true, true, 0));

    /* 2. Cooldown-tick epistemic canary sanctity */
    bool hv = nondet_bool(), hcd = nondet_bool(), zm = nondet_bool(),
         op = nondet_bool(), rp = nondet_bool();
    uint64_t va = nondet_uint32(), ca = nondet_uint32();
    __CPROVER_assume(va <= 8 && ca <= 8);
    if (hv || hcd || va > 0 || ca > 0) {
        assert(!dflash_cooldown_skip_inc_admissible(hv, hcd, zm, op, rp, va, ca));
    }
    assert(dflash_cooldown_skip_inc_admissible(false, false, true, true, false, 0, 0));

    /* 3. Q2/Q3 surge-slab bijection & fail-closed unbind guard */
    bool hp = nondet_bool(), rok = nondet_bool(), iq4 = nondet_bool();
    uint64_t prev = nondet_uint32(), dst = nondet_uint32(), cap = nondet_uint32();
    __CPROVER_assume(cap <= 128 && prev <= 128 && dst <= 128);
    uint64_t g = q2_slab_mutation_guard_packed(hp, prev, dst, cap, rok, iq4);
    if (hp && prev < cap && prev != dst) {
        assert((g & 1ULL) == 1ULL);
    } else {
        assert((g & 1ULL) == 0ULL);
    }
    if (!rok && !iq4) {
        assert((g & 2ULL) == 2ULL);
    } else {
        assert((g & 2ULL) == 0ULL);
    }

    /* 4. Smooth Q3/Q2 pyramid tier budget: fail-closed, calm-cap bound, cliff elimination, 35B Over-RAM */
    bool q3s = nondet_bool(), q2s = nondet_bool();
    uint64_t tram = nondet_uint32(), av = nondet_uint32(), bfl = nondet_uint32(),
             bsg = nondet_uint32(), prs = nondet_uint32(), swp = nondet_uint32();
    __CPROVER_assume(tram <= 65536 && av <= tram && bfl <= 16384 &&
                     bsg <= 16384 && prs <= 3 && swp <= 10);
    if (prs > 0 || swp > 0) {
        assert(smooth_pyramid_tier_budget_mib(q3s, q2s, tram, av, bfl, bsg, 12, 30, 128, 2782, 1986, prs, swp) == bsg);
    }
    uint64_t hw_room = u64_sub_sat((tram * 65) / 100, bfl);
    uint64_t calm_cap = u64_min((av * 70) / 100, hw_room);
    if (bsg <= calm_cap) {
        uint64_t out = smooth_pyramid_tier_budget_mib(q3s, q2s, tram, av, bfl, bsg, 12, 30, 128, 2782, 1986, prs, swp);
        assert(out <= calm_cap);
    }
    /* Multitasking 26B Q4_K_M cliff elimination (12600 -> 12400 -> 11600 MiB) */
    uint64_t b1 = smooth_pyramid_tier_budget_mib(true, true, 32768, 12600, 6144, (12600 * 35) / 100, 12, 30, 128, 2782, 1986, 0, 0);
    uint64_t b2 = smooth_pyramid_tier_budget_mib(true, true, 32768, 12400, 6144, (12400 * 35) / 100, 12, 30, 128, 2782, 1986, 0, 0);
    uint64_t b3 = smooth_pyramid_tier_budget_mib(true, true, 32768, 11600, 6144, (11600 * 35) / 100, 12, 30, 128, 2782, 1986, 0, 0);
    assert(b1 >= b2 && (b1 - b2) <= 700);
    assert(b2 >= 8099 && b3 >= 8099);

    /* 35B Q4_K_M Over-RAM strictly fail-closed at baseSurgeMib = 4500 */
    uint64_t b35 = smooth_pyramid_tier_budget_mib(true, true, 32768, 15500, 7200, 4500, 24, 40, 256, 1920, 1360, 0, 0);
    assert(b35 == 4500);

    /* Full coverage predicate strictly enforces <= 50% cold-tail Q2 bound */
    assert(smooth_pyramid_tier_full_coverage(true, true, 8099, 12, 30, 128, 2780, 1986));
    assert(!smooth_pyramid_tier_full_coverage(true, true, 7000, 12, 30, 128, 2780, 1986));

    /* 5. Shortlist-aware resident tau prior activation */
    uint64_t lane = nondet_uint32(), kfr = nondet_uint32(), vsz = nondet_uint32();
    bool slv = nondet_bool();
    __CPROVER_assume(lane <= 4 && kfr <= 300000 && vsz <= 300000);
    if (lane >= 2) {
        assert(!dflash_shortlist_tau_prior_active(lane, slv, kfr, vsz));
    }
    assert(dflash_shortlist_tau_prior_active(0, true, 88064, 262144));
    assert(dflash_shortlist_tau_prior_active(1, true, 88064, 262144));
    assert(!dflash_shortlist_tau_prior_active(2, true, 88064, 262144));
    assert(!dflash_shortlist_tau_prior_active(0, true, 32768, 65536));

    /* 6. Slab certificate-kind and mass-floor rank resolution */
    uint64_t ckc = nondet_uint32(), flq = nondet_uint32();
    __CPROVER_assume(ckc <= 5 && flq <= 70000);
    uint64_t crk = slab_cert_kind_and_floor_rank(ckc, flq);
    assert(crk <= 2ULL);
    if (ckc == 2ULL || ckc >= 4ULL || flq >= 65536ULL) {
        assert(crk == 2ULL);
    }
    if (ckc == 3ULL && flq < 65536ULL) {
        assert(crk < 2ULL);
    }
    assert(slab_cert_kind_and_floor_rank(3ULL, 45430ULL) == 0ULL);
    assert(slab_cert_kind_and_floor_rank(3ULL, 58982ULL) == 1ULL);
    assert(slab_cert_kind_and_floor_rank(3ULL, 65536ULL) == 2ULL);

    return 0;
}
