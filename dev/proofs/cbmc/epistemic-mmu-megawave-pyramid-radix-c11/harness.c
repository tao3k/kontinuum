/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & 11-Mutant Red-Team Suite for O(B) Linear-Time
 * Half-Core Radix-Histogram Mega-Wave Pyramidal Compaction (`REQ-EMMU-68..69`,
 * `kont_emmu_megawave_pyramid_radix.h`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_megawave_pyramid_radix.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Half-core SRAM bound (2,112 B <= 16,384 B, independent of B) */
    uint32_t sram = KONT_RADIX_PYRAMID_SRAM_BYTES;
#ifdef MUTANT_SRAM_OVERFLOW
    sram = 16500u;
#endif
    assert(sram <= KONT_RADIX_PYRAMID_HALF_CORE_CAP);

    /* 2. Pinned sentinel strictly above all non-pinned quantized bins */
    uint32_t s1 = nondet_u32() & 16383u;
    uint32_t s2 = s1 + (nondet_u32() & 4095u);
    uint32_t bp = kont_radix_pyramid_score_bin(1u, s1);
    uint32_t b1 = kont_radix_pyramid_score_bin(0u, s1);
    uint32_t b2 = kont_radix_pyramid_score_bin(0u, s2);
#ifdef MUTANT_PINNED_NOT_MAX
    bp = 254u;
#endif
#ifdef MUTANT_NONPINNED_HITS_PINNED
    b2 = 255u;
#endif
#ifdef MUTANT_SCORE_NON_MONOTONE
    if (s1 < s2) b1 = b2 + 1u;
#endif
    assert(bp == KONT_RADIX_PYRAMID_PINNED_BIN);
    assert(b1 < KONT_RADIX_PYRAMID_PINNED_BIN && b2 < KONT_RADIX_PYRAMID_PINNED_BIN);
    assert(b1 <= b2);

    /* 3. Mega-Wave compaction predicate: pinned preservation & batch cap */
    uint32_t prev_n = 1024u + (nondet_u32() & 3071u);
    uint32_t next_n = 1u + (nondet_u32() & 4095u);
    uint32_t sink   = nondet_u32() & 127u;
    uint32_t tail   = nondet_u32() & 127u;
    uint32_t spine  = nondet_u32() & 511u;
    int ok = kont_megawave_pyramid_compact_ok(prev_n, next_n, 4096u, sink, tail, spine);
#ifdef MUTANT_ALLOW_PINNED_DROP
    if (sink + tail + spine > next_n) ok = 1;
#endif
#ifdef MUTANT_ALLOW_EXPANSION
    if (next_n > prev_n) ok = 1;
#endif
    if (sink + tail + spine > next_n) assert(ok == 0);
    if (next_n > prev_n) assert(ok == 0);

    /* 4. Exact threshold solver & pinned immunity on synthetic 256-bin histogram */
    uint32_t hist[256];
    for (uint32_t i = 0u; i < 256u; ++i) hist[i] = 0u;
    uint32_t c_pin = 1u + (nondet_u32() & 255u);
    uint32_t c_hi  = 1u + (nondet_u32() & 255u);
    uint32_t c_mid = 1u + (nondet_u32() & 255u);
    uint32_t c_lo  = 1u + (nondet_u32() & 255u);
    hist[255] = c_pin; hist[180] = c_hi; hist[90] = c_mid; hist[10] = c_lo;
    uint32_t tot = c_pin + c_hi + c_mid + c_lo;
    uint32_t tgt = nondet_u32() & 1023u;
    __CPROVER_assume(tgt >= c_pin && tgt <= tot);
    kont_radix_threshold_t th = {0};
    int solved = kont_radix_pyramid_solve_threshold(hist, 256u, tgt, &th);
#ifdef MUTANT_SOLVER_FAIL
    solved = 0;
#endif
    assert(solved == 1);
    uint32_t total_kept = th.above_count + th.tie_quota;
#ifdef MUTANT_WRONG_CARDINALITY
    total_kept += 1u;
#endif
    assert(total_kept == tgt);
    /* Every pinned token (rank < c_pin) MUST be kept! */
    uint32_t pin_rank = nondet_u32() & 255u;
    __CPROVER_assume(pin_rank < c_pin);
    uint32_t pk = kont_radix_pyramid_keep_token(255u, th.tau_bin, pin_rank, th.tie_quota);
#ifdef MUTANT_PINNED_TOKEN_DROPPED
    pk = 0u;
#endif
    assert(pk == 1u);

    /* 5. Monotone pyramid curve & hard 25% survival floor */
    uint32_t floor_bps = nondet_u32() & 16383u;
    uint32_t pinned    = nondet_u32() & 1023u;
    uint32_t t_sh = kont_megawave_pyramid_layer_tokens(4096u, 2u,  4u, 10u, floor_bps, pinned);
    uint32_t t_md = kont_megawave_pyramid_layer_tokens(4096u, 6u,  4u, 10u, floor_bps, pinned);
    uint32_t t_dp = kont_megawave_pyramid_layer_tokens(4096u, 12u, 4u, 10u, floor_bps, pinned);
#ifdef MUTANT_CURVE_NON_MONOTONE
    t_dp = t_md + 1u;
#endif
#ifdef MUTANT_FLOOR_BELOW_25PCT
    t_dp = 512u;
#endif
#ifdef MUTANT_CURVE_DROPS_PINNED
    if (pinned > 0u) t_dp = pinned - 1u;
#endif
    assert(t_sh >= t_md && t_md >= t_dp);
    assert(t_dp >= 1024u);
    assert(t_dp >= pinned);
    return 0;
}
