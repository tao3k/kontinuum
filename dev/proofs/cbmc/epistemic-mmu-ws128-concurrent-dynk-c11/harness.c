/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Exhaustive C11 Verification + 8/8 Red-Team Mutant Suite (`REQ-EMMU-44..45`):
 *   - Verifies `kont_emmu_dynamic_topk.h` (`kont_dyn_topk_policy_ok`,
 *     `kont_dyn_topk_select_bps`, `kont_dyn_topk_slot_active`).
 *   - Verifies `platform/apple_silicon.h` (`kont_apple_vpt_ws128_2bar_ok`,
 *     `kont_apple_vpt_bucket6_for_count`, `15,360 B <= 16,384 B` SRAM).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_dynamic_topk.h"
#include "platform/apple_silicon.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. REQ-EMMU-44: Apple Silicon 6-Bucket WS128-2Bar SRAM & bucket partition */
    uint64_t gu_sram = kont_apple_vpt_ws128_gu_sram_bytes();
    uint64_t dn_sram = kont_apple_vpt_ws128_dn_sram_bytes();
#ifdef MUTANT_1_WS128_SRAM_EXCEEDS_HALF_CORE
    gu_sram = 18944ULL;
#endif
    assert(gu_sram == 15360ULL && gu_sram <= (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES);
    assert(dn_sram == 15360ULL && dn_sram <= (uint64_t)KONT_APPLE_AMX_HALF_SRAM_CAP_BYTES);

    uint32_t m_tile = 128u, bars = 2u;
#ifdef MUTANT_2_ALLOW_WRONG_WS128_BARRIERS
    bars = 4u;
#endif
    assert(kont_apple_vpt_ws128_2bar_ok(2048u, 512u, m_tile, bars) == 1);
    assert(kont_apple_vpt_ws128_2bar_ok(2816u, 704u, 128u, 2u) == 1);
    assert(kont_apple_vpt_ws128_2bar_ok(2048u, 512u, 64u, 2u) == 0);
    assert(kont_apple_vpt_ws128_2bar_ok(2048u, 512u, 128u, 4u) == 0);

    uint32_t cnt = nondet_u32();
    if (cnt >= 1u && cnt <= 128u) {
        uint32_t b = kont_apple_vpt_bucket6_for_count(cnt);
#ifdef MUTANT_3_BUCKET6_MISROUTES_WS128
        if (cnt > 64u) b = 4u;
#endif
        assert(b < KONT_APPLE_VPT_BUCKET6_COUNT);
        if (cnt <= 4u)       assert(b == 0u);
        else if (cnt <= 8u)  assert(b == 1u);
        else if (cnt <= 16u) assert(b == 2u);
        else if (cnt <= 32u) assert(b == 3u);
        else if (cnt <= 64u) assert(b == 4u);
        else                 assert(b == 5u);
    }
    assert(kont_apple_vpt_bucket6_for_count(0u) == KONT_APPLE_VPT_BUCKET6_COUNT);
    assert(kont_apple_vpt_bucket6_for_count(129u) == KONT_APPLE_VPT_BUCKET6_COUNT);

    /* 2. REQ-EMMU-45: Dynamic Top-K policy fail-closed validation */
    kont_dyn_topk_policy_t bad_lo = { 4u, 8u, 4999u };
    int bad_lo_ok = kont_dyn_topk_policy_ok(&bad_lo);
#ifdef MUTANT_4_ALLOW_LOW_THRESHOLD
    bad_lo_ok = 1;
#endif
    assert(bad_lo_ok == 0);

    kont_dyn_topk_policy_t bad_k = { 9u, 8u, 9000u };
    int bad_k_ok = kont_dyn_topk_policy_ok(&bad_k);
#ifdef MUTANT_5_ALLOW_KMIN_GT_KMAX
    bad_k_ok = 1;
#endif
    assert(bad_k_ok == 0);

    /* 3. Exact non-pruning invariant when mass_threshold_bps == 10000 */
    kont_dyn_topk_policy_t pol_exact = { 4u, 8u, 10000u };
    uint32_t w_skew[8] = { 5000u, 2500u, 1500u, 600u, 200u, 100u, 60u, 40u };
    uint32_t rn[8] = {0};
    kont_dyn_topk_decision_t dec = {0};
    assert(kont_dyn_topk_select_bps(&pol_exact, w_skew, rn, &dec) == 0);
#ifdef MUTANT_6_PRUNE_IN_EXACT_MODE
    dec.k_eff = 4u;
#endif
    assert(dec.k_eff == 8u && dec.pruned_count == 0u && dec.retained_mass_bps == 10000u);

    /* 4. Confidence-gated pruning at 9000 bps (k_min=4): prefix(0..3) = 9600 >= 9000 -> k_eff=4! */
    kont_dyn_topk_policy_t pol_90 = { 4u, 8u, 9000u };
    assert(kont_dyn_topk_select_bps(&pol_90, w_skew, rn, &dec) == 0);
#ifdef MUTANT_7_DROP_BELOW_KMIN
    dec.k_eff = 3u;
#endif
    assert(dec.k_eff == 4u && dec.k_eff >= pol_90.k_min && dec.retained_mass_bps == 9600u);
    uint32_t sum_rn = 0u;
    for (uint32_t i = 0u; i < 8u; ++i) {
        if (i >= dec.k_eff) assert(rn[i] == 0u);
        sum_rn += rn[i];
    }
#ifdef MUTANT_8_BREAK_RENORM_CONSERVATION
    sum_rn = 9998u;
#endif
    assert(sum_rn == 10000u);

    /* 5. High-entropy flat distribution (1250 each): needs all 8 experts to hit 9000 bps! */
    uint32_t w_flat[8] = { 1250u, 1250u, 1250u, 1250u, 1250u, 1250u, 1250u, 1250u };
    assert(kont_dyn_topk_select_bps(&pol_90, w_flat, rn, &dec) == 0);
    assert(dec.k_eff == 8u && dec.retained_mass_bps == 10000u);

    /* 6. Pruned sentinel guard */
    assert(kont_dyn_topk_slot_active(KONT_VPT_PRUNED_EXPERT_ID, 256u) == 0);
    assert(kont_dyn_topk_slot_active(256u, 256u) == 0);
    assert(kont_dyn_topk_slot_active(7u, 256u) == 1);

    return 0;
}
