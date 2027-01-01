/*
 * CBMC C11 Bounded Model Checking Harness for EBC-1..EBC-4:
 *   - EBC-1: Calm-Entry Backoff Sanctity & True Entropy-Drop Probation Wakeup
 *   - EBC-2a: Dual-Sensor Non-Polluting Poll Source Selector
 *   - EBC-2b: Fused-Tail Decode vs Prefill Tap-Pending Isolation
 *   - EBC-3: Vocab-Proportional Roofline Survivor Gate for Bitplane Pruner
 *   - EBC-4: Calibrated Resident Zero-Miss Sunk-Cost B=2 Dominance
 *
 * Includes 8 adversarial mutants (MUTANT_1..MUTANT_8) to prove non-vacuity.
 */
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_u32(void);
extern bool nondet_bool(void);
extern void __CPROVER_assume(bool);

static uint32_t ebc_wakeup_h_cap_mbits(uint32_t backoff_cur) {
    return (backoff_cur >= 6u) ? 650u : 900u;
}

static bool ebc_calm_backoff_wakeup_admissible(
    uint32_t pause_rem, uint32_t backoff_cur,
    bool live_h_valid, uint32_t live_h_mbits, uint32_t backoff_h_mbits) {
    uint32_t cap = ebc_wakeup_h_cap_mbits(backoff_cur);
#ifdef MUTANT_1
    /* Mutant 1: legacy zero-pause storm ignoring backoff_h_mbits! */
    return (pause_rem > 0u) && live_h_valid && (live_h_mbits <= cap);
#elif defined(MUTANT_2)
    /* Mutant 2: omit 250 mbits strict entropy-drop margin! */
    return (pause_rem > 0u) && live_h_valid &&
           (backoff_h_mbits > cap) && (live_h_mbits <= cap);
#else
    return (pause_rem > 0u) && live_h_valid &&
           (backoff_h_mbits > cap) && (live_h_mbits <= cap) &&
           ((uint64_t)live_h_mbits + 250ull <= (uint64_t)backoff_h_mbits);
#endif
}

static uint32_t ebc_dual_sensor_poll_source(
    bool has_logit_sensor, bool pruner_present,
    uint32_t pruner_nonce, uint32_t last_pruner_nonce) {
#ifdef MUTANT_3
    /* Mutant 3: poll logit-sensor first even when pruner has a fresh wave nonce! */
    if (has_logit_sensor) return 1u;
    if (pruner_present && pruner_nonce > last_pruner_nonce) return 2u;
    return 0u;
#else
    if (pruner_present && pruner_nonce > last_pruner_nonce) return 2u;
    if (has_logit_sensor) return 1u;
    return 0u;
#endif
}

static bool ebc_tap_prefill_pending_admissible(
    bool run_lm, uint32_t batch_size, bool fused_lmhead_tail_active) {
#ifdef MUTANT_4
    /* Mutant 4: ignore fused_lmhead_tail_active (misclassifies pruner B=1 as prefill)! */
    return (!run_lm) && (batch_size > 0u);
#else
    return (!run_lm) && (batch_size > 0u) && (!fused_lmhead_tail_active);
#endif
}

static uint32_t ebc_pruner_max_roofline_survivors(uint32_t vocab_size) {
    uint32_t q = vocab_size / 64u;
    return (q > 1024u) ? q : 1024u;
}

static bool ebc_pruner_roofline_survivor_admissible(
    bool overflow_full, uint32_t survivors, uint32_t vocab_size) {
#ifdef MUTANT_5
    /* Mutant 5: legacy full-vocab reject only (admits 15515 survivors on 262K vocab)! */
    return (!overflow_full) && (vocab_size > 0u) && (survivors < vocab_size);
#elif defined(MUTANT_6)
    /* Mutant 6: ignore overflow_full flag! */
    return (vocab_size > 0u) && (survivors <= ebc_pruner_max_roofline_survivors(vocab_size));
#else
    return (!overflow_full) && (vocab_size > 0u) &&
           (survivors <= ebc_pruner_max_roofline_survivors(vocab_size));
#endif
}

static bool ebc_calibrated_sunk_cost_b2_admissible(
    bool resident_zero_miss, bool post_diff_sunk,
    uint32_t avail_width, uint32_t p1_milli, uint32_t cal_b2_q16,
    uint32_t tau2_milli, uint32_t c_obs_milli) {
    uint32_t eff_cal = cal_b2_q16;
    if (eff_cal > 81920u) eff_cal = 81920u;
    if (eff_cal < 32768u) eff_cal = 32768u;
    uint64_t raw_cal = ((uint64_t)p1_milli * (uint64_t)eff_cal) / 65536ull;
    uint64_t cal_p1 = (raw_cal > 1000ull) ? 1000ull : raw_cal;
#ifdef MUTANT_7
    /* Mutant 7: bypass resident_zero_miss fail-closed guard on Over-RAM! */
    (void)resident_zero_miss;
    return post_diff_sunk && (avail_width >= 2u) && (p1_milli >= 200u) && (tau2_milli >= 1000u) &&
           ((1000ull + cal_p1) * (1000ull + (uint64_t)c_obs_milli) >=
            1020ull * ((uint64_t)tau2_milli + (uint64_t)c_obs_milli));
#elif defined(MUTANT_8)
    /* Mutant 8: drop raw p1 >= 200 noise floor! */
    return resident_zero_miss && post_diff_sunk && (avail_width >= 2u) && (tau2_milli >= 1000u) &&
           ((1000ull + cal_p1) * (1000ull + (uint64_t)c_obs_milli) >=
            1020ull * ((uint64_t)tau2_milli + (uint64_t)c_obs_milli));
#else
    return resident_zero_miss && post_diff_sunk && (avail_width >= 2u) &&
           (p1_milli >= 200u) && (tau2_milli >= 1000u) &&
           ((1000ull + cal_p1) * (1000ull + (uint64_t)c_obs_milli) >=
            1020ull * ((uint64_t)tau2_milli + (uint64_t)c_obs_milli));
#endif
}

static uint32_t ebc_resident_backoff_emit_pause(bool is_eblk, uint32_t consec, uint32_t cur_pause) {
    if (!is_eblk) return 0u;
    if (consec + 1u >= 2u) {
#ifdef MUTANT_9
        /* Mutant 9: legacy 3->6->12 sleep cliff! */
        uint32_t p = cur_pause * 2u;
        if (p < 3u) p = 3u;
        if (p > 12u) p = 12u;
        return p;
#else
        return (cur_pause == 0u) ? 2u : 3u;
#endif
    }
    return 0u;
}

int main(void) {
    /* EBC-1 symbolic verification */
    uint32_t pr = nondet_u32();
    uint32_t bc = nondet_u32();
    bool lv = nondet_bool();
    uint32_t lh = nondet_u32();
    uint32_t bh = nondet_u32();
    __CPROVER_assume(pr <= 64u && bc <= 64u && lh <= 20000u && bh <= 20000u);
    uint32_t cap = ebc_wakeup_h_cap_mbits(bc);
    bool w = ebc_calm_backoff_wakeup_admissible(pr, bc, lv, lh, bh);
    if (pr == 0u || !lv || bh <= cap) {
        assert(!w);
    }
    if (w) {
        assert(lh <= cap);
        assert(bh > cap);
        assert((uint64_t)lh + 250ull <= (uint64_t)bh);
    }
    /* Concrete silicon calm-entry storm witness (T2 w17 -> w18) */
    assert(!ebc_calm_backoff_wakeup_admissible(3u, 3u, true, 240u, 280u));
    /* Marginal non-drop witness (bh = 950 > 900, lh = 850 <= 900, drop only 100 < 250) */
    assert(!ebc_calm_backoff_wakeup_admissible(3u, 3u, true, 850u, 950u));
    /* Genuine drop witness */
    assert(ebc_calm_backoff_wakeup_admissible(3u, 3u, true, 400u, 1500u));

    /* EBC-2a symbolic verification */
    bool hs = nondet_bool();
    bool hp = nondet_bool();
    uint32_t pn = nondet_u32();
    uint32_t lpn = nondet_u32();
    __CPROVER_assume(pn <= 10000u && lpn <= 10000u);
    uint32_t src = ebc_dual_sensor_poll_source(hs, hp, pn, lpn);
    assert(src <= 2u);
    if (hp && pn > lpn) {
        assert(src == 2u);
    } else if (hs) {
        assert(src == 1u);
    } else {
        assert(src == 0u);
    }

    /* EBC-2b symbolic verification */
    bool rlm = nondet_bool();
    uint32_t bs = nondet_u32();
    bool ft = nondet_bool();
    __CPROVER_assume(bs <= 4096u);
    bool pend = ebc_tap_prefill_pending_admissible(rlm, bs, ft);
    if (ft) {
        assert(!pend);
    }
    if (!rlm && bs > 0u && !ft) {
        assert(pend);
    }
    assert(!ebc_tap_prefill_pending_admissible(false, 1u, true));

    /* EBC-3 symbolic verification */
    bool ovf = nondet_bool();
    uint32_t surv = nondet_u32();
    uint32_t vsz = nondet_u32();
    __CPROVER_assume(surv <= 524288u && vsz <= 524288u);
    bool padm = ebc_pruner_roofline_survivor_admissible(ovf, surv, vsz);
    if (ovf || vsz == 0u) {
        assert(!padm);
    }
    if (!ovf && vsz > 0u && surv <= 1024u) {
        assert(padm);
    }
    assert(!ebc_pruner_roofline_survivor_admissible(false, 15515u, 262144u));
    assert(ebc_pruner_roofline_survivor_admissible(false, 256u, 262144u));

    /* EBC-4 symbolic verification */
    bool rzm = nondet_bool();
    bool sunk = nondet_bool();
    uint32_t aw = nondet_u32();
    uint32_t p1 = nondet_u32();
    uint32_t cal = nondet_u32();
    uint32_t t2 = nondet_u32();
    uint32_t co = nondet_u32();
    __CPROVER_assume(aw <= 32u && p1 <= 1000u && cal <= 200000u && t2 <= 10000u && co <= 10000u);
    bool b2 = ebc_calibrated_sunk_cost_b2_admissible(rzm, sunk, aw, p1, cal, t2, co);
    if (!rzm || !sunk || aw < 2u || p1 < 200u || t2 < 1000u) {
        assert(!b2);
    }
    assert(ebc_calibrated_sunk_cost_b2_admissible(true, true, 8u, 260u, 78958u, 1280u, 220u));
    assert(!ebc_calibrated_sunk_cost_b2_admissible(true, true, 8u, 180u, 81920u, 1000u, 220u));
    assert(!ebc_calibrated_sunk_cost_b2_admissible(false, true, 8u, 260u, 78958u, 1280u, 220u));

    /* EBC-1b symbolic verification */
    bool ie = nondet_bool();
    uint32_t cc = nondet_u32();
    uint32_t cp = nondet_u32();
    __CPROVER_assume(cc <= 16u && cp <= 16u);
    uint32_t ep = ebc_resident_backoff_emit_pause(ie, cc, cp);
    assert(ep <= 3u);
    if (!ie) assert(ep == 0u);
    assert(ebc_resident_backoff_emit_pause(true, 1u, 0u) == 2u);
    assert(ebc_resident_backoff_emit_pause(true, 1u, 2u) == 3u);
    assert(ebc_resident_backoff_emit_pause(true, 1u, 6u) == 3u);
    return 0;
}
