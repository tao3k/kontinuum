/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & 12-Mutant Red-Team Suite for Tiered
 * Mixed-Precision VPT Strata & Open N-Bank Disjoint Async Mega-Wave Ring
 * (`REQ-EMMU-70..71`, `kont_emmu_tiered_vpt_ring.h`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_tiered_vpt_ring.h"

extern uint32_t nondet_u32(void);
extern int32_t  nondet_i32(void);

int main(void) {
    /* 1. Tiered Mixed-Precision Plan & Audit-Exact Immunity */
    uint32_t nE   = 16u + (nondet_u32() & 255u);
    uint32_t nHot = 8u + (nondet_u32() & 31u);
    __CPROVER_assume(nHot <= nE);
    uint32_t audit = nondet_u32() & 1u;
    uint32_t coldB = (nondet_u32() & 1u) ? KONT_TIERED_VPT_Q2_BLK32_BYTES : KONT_TIERED_VPT_Q4K_BLK32_BYTES;
    kont_tiered_precision_plan_t tp = { nE, nHot, 8u, KONT_TIERED_VPT_Q4K_BLK32_BYTES, coldB, audit };
    int pok = kont_tiered_precision_plan_ok(&tp);
#ifdef MUTANT_AUDIT_ALLOWS_DEMOTION
    if (audit != 0u && coldB != KONT_TIERED_VPT_Q4K_BLK32_BYTES) pok = 1;
#endif
    if (audit != 0u && coldB != KONT_TIERED_VPT_Q4K_BLK32_BYTES) assert(pok == 0);

    uint32_t hot_dt = kont_tiered_precision_dtype_for_expert(1u, 0u, 3u, 1u);
    uint32_t aud_dt = kont_tiered_precision_dtype_for_expert(0u, 1u, 3u, 1u);
#ifdef MUTANT_HOT_EXPERT_DEMOTED
    hot_dt = 1u;
#endif
#ifdef MUTANT_AUDIT_EXPERT_DEMOTED
    aud_dt = 1u;
#endif
    assert(hot_dt == 3u && aud_dt == 3u);

    /* 2. Footprint strictly <= homogeneous Q4_K */
    kont_tiered_precision_plan_t mp = { 128u, 12u, 8u, 18u, 10u, 0u };
    uint32_t mixed_b = kont_tiered_precision_layer_blk32_bytes(&mp);
#ifdef MUTANT_MIXED_EXCEEDS_FULL
    mixed_b = 128u * 18u + 1u;
#endif
    assert(mixed_b < 128u * 18u);

    /* 3. Symmetric 2-bit Q2_EMMU quantizer bounds & monotonicity */
    int32_t x1 = (nondet_i32() % 2048);
    int32_t x2 = (nondet_i32() % 2048);
    __CPROVER_assume(x1 <= x2);
    uint32_t q1 = kont_q2_emmu_quantize_level_q8(x1);
    uint32_t q2 = kont_q2_emmu_quantize_level_q8(x2);
#ifdef MUTANT_Q2_OUT_OF_RANGE
    q2 = 4u;
#endif
#ifdef MUTANT_Q2_NON_MONOTONE
    if (x1 < x2) q1 = q2 + 1u;
#endif
    assert(q1 < 4u && q2 < 4u && q1 <= q2);

    /* 4. Open N-Bank Disjoint Async Ring (2 <= N <= 4) */
    uint32_t nb = 2u + (nondet_u32() % 3u); /* {2, 3, 4} */
    uint32_t ep = nondet_u32() & 1023u;
    uint32_t d  = 1u + (nondet_u32() & 3u);
    __CPROVER_assume(d >= 1u && d < nb);
    uint32_t s0 = kont_megawave_ring_slot((uint64_t)ep, nb);
    uint32_t s1 = kont_megawave_ring_slot((uint64_t)(ep + d), nb);
    int disj = kont_megawave_ring_slots_disjoint((uint64_t)ep, (uint64_t)(ep + d), nb);
#ifdef MUTANT_SLOT_OOB
    s0 = nb;
#endif
#ifdef MUTANT_RING_COLLISION
    disj = 0;
#endif
    assert(s0 < nb && s1 < nb);
    assert(disj == 1);

    /* 5. Live-RAM & OS pressure admission gate for N-Bank ring */
    uint32_t infl  = nondet_u32() & 7u;
    uint32_t ws    = 64u + (nondet_u32() & 255u);
    uint32_t avail = nondet_u32() & 16383u;
    uint32_t head  = 4096u;
    uint32_t press = nondet_u32() & 3u;
    int adm = kont_megawave_ring_admit_ok(nb, infl, ws, avail, head, press);
#ifdef MUTANT_SATURATED_RING_ADMIT
    if (infl >= nb) adm = 1;
#endif
#ifdef MUTANT_PRESSURE_OVERLAP_ADMIT
    if (press >= 2u && infl > 0u) adm = 1;
#endif
#ifdef MUTANT_HEADROOM_BYPASS
    if (avail < head) adm = 1;
#endif
#ifdef MUTANT_RING_RAM_OVERFLOW
    if (avail >= head && nb * ws > avail - head) adm = 1;
#endif
    if (infl >= nb) assert(adm == 0);
    if (press >= 2u && infl > 0u) assert(adm == 0);
    if (avail < head) assert(adm == 0);
    if (avail >= head && nb * ws > avail - head) assert(adm == 0);
    return 0;
}
