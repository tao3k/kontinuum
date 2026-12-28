/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Red-Team Harness for Adaptive Entropy/Margin-Gated Precision
 * Tiering, Hysteresis Anti-Thrashing, Heterogeneous Wave Residency Conservation,
 * and Flat Zero-GC Control-Plane Group/Member Indexing.
 *
 * Adversarial mutants (compiled with -DMUTANT_K, expected rc=10):
 *   1: Drop exact_lossless escalation check
 *   2: Drop verify/answer phase escalation check
 *   3: Drop low-margin / high-entropy uncertainty escalation check
 *   4: Drop hysteresis streak guard (immediate ping-pong de-escalation)
 *   5: Drop in_thinking_explore guard during de-escalation
 *   6: Aliasing flat group-member index (g + j instead of g * m + j)
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

extern uint32_t nondet_uint(void);
extern uint16_t nondet_u16(void);
extern uint8_t nondet_u8(void);
extern bool nondet_bool(void);

enum {
    TIER_ELASTIC = 0,
    TIER_EXACT   = 1
};

static bool requires_exact(bool exact_lossless, bool grammar_constrained,
                           bool in_thinking_explore, bool in_verify_or_answer,
                           uint16_t margin_mu, uint16_t entropy_mu,
                           uint16_t margin_floor, uint16_t entropy_ceil) {
#ifdef MUTANT_1
    bool loss_trig = false;
#else
    bool loss_trig = exact_lossless;
#endif
#ifdef MUTANT_2
    bool phase_trig = false;
#else
    bool phase_trig = in_verify_or_answer;
#endif
#ifdef MUTANT_3
    bool unc_trig = false;
#else
    bool unc_trig = (margin_mu < margin_floor) || (entropy_mu > entropy_ceil);
#endif
#ifdef MUTANT_5
    bool explore_trig = false;
#else
    bool explore_trig = !in_thinking_explore;
#endif
    return loss_trig || grammar_constrained || phase_trig || explore_trig || unc_trig;
}

static uint8_t step_tier(uint8_t cur_tier, uint8_t *streak_io, uint8_t hyst_k,
                         bool exact_lossless, bool grammar_constrained,
                         bool in_thinking_explore, bool in_verify_or_answer,
                         uint16_t margin_mu, uint16_t entropy_mu,
                         uint16_t margin_floor, uint16_t entropy_ceil) {
    if (requires_exact(exact_lossless, grammar_constrained, in_thinking_explore,
                       in_verify_or_answer, margin_mu, entropy_mu,
                       margin_floor, entropy_ceil)) {
        *streak_io = 0;
        return TIER_EXACT;
    }
    uint8_t next_s = (uint8_t)(*streak_io + 1u);
    uint8_t min_h = (hyst_k == 0u) ? 1u : hyst_k;
    if (cur_tier == TIER_ELASTIC) {
        *streak_io = next_s;
        return TIER_ELASTIC;
    }
#ifdef MUTANT_4
    *streak_io = 0;
    return TIER_ELASTIC;
#else
    if (next_s >= min_h) {
        *streak_io = 0;
        return TIER_ELASTIC;
    }
    *streak_io = next_s;
    return TIER_EXACT;
#endif
}

static uint32_t flat_member_idx(uint32_t g, uint32_t m, uint32_t j) {
#ifdef MUTANT_6
    return g + j;
#else
    return g * m + j;
#endif
}

int main(void) {
    /* 1. Fail-closed escalation & hysteresis across arbitrary nondet observations */
    uint16_t margin_floor = 1500u;
    uint16_t entropy_ceil = 1200u;
    uint8_t hyst_k = 3u;

    bool exact_lossless = nondet_bool();
    bool grammar_c = nondet_bool();
    bool in_explore = nondet_bool();
    bool in_ver_ans = nondet_bool();
    uint16_t margin_mu = nondet_u16() % 5000u;
    uint16_t entropy_mu = nondet_u16() % 5000u;
    uint8_t cur_tier = nondet_bool() ? TIER_EXACT : TIER_ELASTIC;
    uint8_t streak = nondet_u8() % 4u;

    uint8_t st1 = streak;
    uint8_t nxt = step_tier(cur_tier, &st1, hyst_k, exact_lossless, grammar_c,
                            in_explore, in_ver_ans, margin_mu, entropy_mu,
                            margin_floor, entropy_ceil);

    if (exact_lossless) assert(nxt == TIER_EXACT);
    if (grammar_c) assert(nxt == TIER_EXACT);
    if (in_ver_ans) assert(nxt == TIER_EXACT);
    if (!in_explore) assert(nxt == TIER_EXACT);
    if (margin_mu < margin_floor) assert(nxt == TIER_EXACT);
    if (entropy_mu > entropy_ceil) assert(nxt == TIER_EXACT);

    /* Hysteresis anti-thrashing: from TIER_EXACT with streak=0, single calm step must stay TIER_EXACT */
    uint8_t s0 = 0u;
    uint8_t after1 = step_tier(TIER_EXACT, &s0, 3u, false, false, true, false,
                               3500u, 200u, margin_floor, entropy_ceil);
    assert(after1 == TIER_EXACT);
    assert(s0 == 1u);
    uint8_t after2 = step_tier(after1, &s0, 3u, false, false, true, false,
                               3500u, 200u, margin_floor, entropy_ceil);
    assert(after2 == TIER_EXACT);
    assert(s0 == 2u);
    uint8_t after3 = step_tier(after2, &s0, 3u, false, false, true, false,
                               3500u, 200u, margin_floor, entropy_ceil);
    assert(after3 == TIER_ELASTIC);
    assert(s0 == 0u);

    /* 2. Flat zero-GC control-plane group/member indexing bounds & injectivity */
    uint32_t m = 1u + (nondet_uint() % 8u);
    uint32_t topk = 1u + (nondet_uint() % 4u);
    uint32_t max_g = m * topk;
    uint32_t cap = max_g * m;

    uint32_t g1 = nondet_uint() % max_g;
    uint32_t j1 = nondet_uint() % m;
    uint32_t g2 = nondet_uint() % max_g;
    uint32_t j2 = nondet_uint() % m;

    uint32_t idx1 = flat_member_idx(g1, m, j1);
    uint32_t idx2 = flat_member_idx(g2, m, j2);
    assert(idx1 < cap);
    assert(idx2 < cap);
    if (g1 != g2 || j1 != j2) {
        assert(idx1 != idx2);
    }

    /* 3. Heterogeneous wave residency strictly dominates full FP32 bank */
    uint64_t elastic_b = 1048576ULL;
    uint64_t fp32_b = 12582912ULL;
    uint64_t hetero_b = 16ULL * elastic_b + 2ULL * fp32_b;
    uint64_t dense_b = 16ULL * fp32_b;
    assert(hetero_b < dense_b);

    return 0;
}
