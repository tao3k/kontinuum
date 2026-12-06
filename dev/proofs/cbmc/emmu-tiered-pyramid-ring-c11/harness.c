/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC 6.11.0 Bounded Model Checking Harness for ADR-0111:
 *   Tiered Q4_K / Q2_EMMU On-GPU Requantized Pyramidal Mega-Wave x
 *   0-ULP Radix Merkle Compaction x Open N-Bank Ring
 *   (`csrc/include/kont_emmu_tiered_pyramid_ring_bridge.h`).
 *
 * Verified via Native C11 `proc_pidinfo` x FunFlow Memory-Budgeted OOM Guard.
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 10
 * CBMC_MUTANTS: MUTANT_1_PYRAMID_DROPS_PINNED MUTANT_2_PYRAMID_INCREASES_TOKENS MUTANT_3_AUDIT_EXACT_SHRINKS_PYRAMID MUTANT_4_AUDIT_EXACT_USES_Q2 MUTANT_5_HOT_EXPERT_DEMOTED_TO_Q2 MUTANT_6_ZERO_TENANT_RING_ADMIT MUTANT_7_HIGH_PRESSURE_OVERLAPS_BANKS MUTANT_8_INVALID_BANK_COUNT_ADMIT
 */
#include <assert.h>
#include <stdint.h>
#include <stddef.h>
#include "kont_emmu_tiered_pyramid_ring_bridge.h"

extern uint32_t nondet_uint(void);

int main(void) {
    /* 1. Pyramidal Merkle Schedule Safety (`L = 6`, bounded for fast exact CBMC) */
    uint32_t b_uniq = (nondet_uint() & 511u) + 64u; /* [64..575] */
    uint32_t sink = 8u, tail = 8u;
    uint32_t prot = nondet_uint() & 31u; /* [0..31] */
    uint32_t pinned = sink + tail + prot;
    uint32_t l_toks[6];

    int32_t ok_p = kont_tpr_build_pyramid_schedule(
        b_uniq, 6u, 2u, 4u, 2500u, sink, tail, prot, 0u, l_toks);
    assert(ok_p == 1);

#ifdef MUTANT_1_PYRAMID_DROPS_PINNED
    l_toks[5] = (pinned > 0u) ? (pinned - 1u) : 0u;
#endif
#ifdef MUTANT_2_PYRAMID_INCREASES_TOKENS
    l_toks[5] = l_toks[4] + 1u;
#endif
    for (uint32_t l = 0u; l < 6u; ++l) {
        assert(l_toks[l] >= pinned);
        assert(l_toks[l] <= b_uniq);
        if (l > 0u) assert(l_toks[l] <= l_toks[l - 1u]);
    }

    /* Audit-Exact mode MUST stay strictly flat (`l_toks[l] == b_uniq`) */
    uint32_t l_aud[6];
    int32_t ok_a = kont_tpr_build_pyramid_schedule(
        b_uniq, 6u, 2u, 4u, 2500u, sink, tail, prot, 1u, l_aud);
    assert(ok_a == 1);
#ifdef MUTANT_3_AUDIT_EXACT_SHRINKS_PYRAMID
    l_aud[5] = b_uniq >> 1u;
#endif
    for (uint32_t l = 0u; l < 6u; ++l) {
        assert(l_aud[l] == b_uniq);
    }

    /* 2. Tiered Q4_K / Q2_EMMU Precision Plan & Audit-Exact Lock */
    uint32_t fb = 0u, tb = 0u;
    assert(kont_tpr_plan_tiered_vpt(128u, 12u, 1u, 0u, &fb, &tb) == 1);
    assert(tb < fb);

    /* Audit-Exact MUST lock all experts to Q4_K (`cold == hot == 18 B/32w`) */
    uint32_t fb_a = 0u, tb_a = 0u;
    assert(kont_tpr_plan_tiered_vpt(128u, 12u, 1u, 1u, &fb_a, &tb_a) == 1);
#ifdef MUTANT_4_AUDIT_EXACT_USES_Q2
    tb_a = tb;
#endif
    assert(tb_a == fb_a);

    /* SLC-pinned hot expert MUST retain Q4_K (3), NEVER Q2_EMMU (1) */
    uint32_t dt_hot = kont_tiered_precision_dtype_for_expert(1u, 0u, 3u, 1u);
#ifdef MUTANT_5_HOT_EXPERT_DEMOTED_TO_Q2
    dt_hot = 1u;
#endif
    assert(dt_hot == 3u);

    /* 3. Open N-Bank Ring Admission & High-Pressure Degradation */
    uint32_t eff_nom = 0u;
    assert(kont_tpr_ring_exec_admit(7u, 4u, 2u, 64u, 12000u, 2048u, 0u, &eff_nom) == 1);
    assert(eff_nom == 2u);

    /* Zero tenant fails closed */
    int32_t ok_zt = kont_tpr_ring_exec_admit(0u, 4u, 2u, 64u, 12000u, 2048u, 0u, &eff_nom);
#ifdef MUTANT_6_ZERO_TENANT_RING_ADMIT
    ok_zt = 1;
#endif
    assert(ok_zt == 0);

    /* High OS pressure (plvl=2) MUST degrade eff_inflight to 1 */
    uint32_t eff_hi = 0u;
    assert(kont_tpr_ring_exec_admit(7u, 4u, 3u, 64u, 12000u, 2048u, 2u, &eff_hi) == 1);
#ifdef MUTANT_7_HIGH_PRESSURE_OVERLAPS_BANKS
    eff_hi = 3u;
#endif
    assert(eff_hi == 1u);

    /* Invalid bank count (5 > 4) fails closed */
    int32_t ok_ib = kont_tpr_ring_exec_admit(7u, 4u, 5u, 64u, 12000u, 2048u, 0u, &eff_nom);
#ifdef MUTANT_8_INVALID_BANK_COUNT_ADMIT
    ok_ib = 1;
#endif
    assert(ok_ib == 0);

    return 0;
}
