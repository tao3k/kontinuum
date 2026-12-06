/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded Model Checking & 9-Mutant Red-Team Suite for Layer-Stationary
 * Mega-Wave Amortization, Adaptive Multi-Tile Promotion & Serpentine SLC
 * Scheduling (`REQ-EMMU-66..67`, `kont_emmu_megawave_slc_schedule.h`).
 */

#include <assert.h>
#include <stdint.h>
#include "kont_emmu_megawave_slc_schedule.h"

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Half-core SRAM bound */
    uint32_t sram = KONT_MEGAWAVE_COALESCE_SRAM_BYTES;
#ifdef MUTANT_SRAM_OVERFLOW
    sram = 16400u;
#endif
    assert(sram <= KONT_MEGAWAVE_HALF_CORE_SRAM_CAP);

    /* 2. Group-descriptor upper bound & multi-tile reduction */
    uint32_t nE = 1u + (nondet_u32() & 255u);
    uint32_t pairs = (nondet_u32() & 32767u);
    uint32_t g128 = kont_megawave_group_bound(nE, pairs, 128u);
    uint32_t g256 = kont_megawave_group_bound(nE, pairs, 256u);
#ifdef MUTANT_MULTITILE_MORE_GROUPS
    g256 = g128 + 1u;
#endif
    assert(g256 <= g128);
    assert(kont_megawave_group_bound(256u, 4096u * 8u, 256u) <= 512u);

    /* 3. Adaptive bucket monotonicity, bounds & promotion */
    uint32_t t1 = nondet_u32() & 511u;
    uint32_t t2 = t1 + (nondet_u32() & 255u);
    uint32_t cap = (nondet_u32() & 1u) ? 256u : 128u;
    uint32_t b1 = kont_megawave_adaptive_bucket_index(t1, cap);
    uint32_t b2 = kont_megawave_adaptive_bucket_index(t2, cap);
#ifdef MUTANT_BUCKET_OUT_OF_RANGE
    b2 = 7u;
#endif
#ifdef MUTANT_BUCKET_NON_MONOTONE
    if (t1 < t2) b1 = b2 + 1u;
#endif
    assert(b1 < KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX);
    assert(b2 < KONT_MEGAWAVE_ADAPTIVE_BUCKET_MAX);
    assert(b1 <= b2);
    uint32_t promo = kont_megawave_adaptive_bucket_index(200u, 256u);
#ifdef MUTANT_NO_MULTITILE_PROMO
    promo = 5u;
#endif
    assert(promo == 6u);
    assert(kont_megawave_adaptive_bucket_index(200u, 128u) == 5u);

    /* 4. Serpentine Cross-Wave SLC Hot-Boundary exact bijection & handoff */
    uint32_t par = nondet_u32() & 15u;
    uint32_t ph_hot_0  = kont_slc_serpentine_phase_for_expert(1u, par);
    uint32_t ph_cold_0 = kont_slc_serpentine_phase_for_expert(0u, par);
    uint32_t ph_hot_1  = kont_slc_serpentine_phase_for_expert(1u, par + 1u);
#ifdef MUTANT_SERPENTINE_SAME_PHASE
    ph_cold_0 = ph_hot_0;
#endif
#ifdef MUTANT_SERPENTINE_NO_HANDOFF
    ph_hot_1 = ph_hot_0;
#endif
    assert(ph_hot_0 <= 1u && ph_cold_0 <= 1u);
    assert(ph_hot_0 != ph_cold_0);
    assert(ph_hot_0 != ph_hot_1);
    /* Even wave puts hot last (1), odd wave puts hot first (0) */
    uint32_t ev_hot = kont_slc_serpentine_phase_for_expert(1u, 0u);
    uint32_t od_hot = kont_slc_serpentine_phase_for_expert(1u, 1u);
#ifdef MUTANT_EVEN_COLD_LAST
    ev_hot = 0u;
#endif
    assert(ev_hot == 1u && od_hot == 0u);

    /* 5. Live-RAM & OS pressure admission gate */
    uint32_t waves = 1u + (nondet_u32() & 3u);
    uint32_t baseB = 1024u;
    uint32_t topK  = 2u + (nondet_u32() & 6u);
    uint32_t avail = nondet_u32() & 16383u;
    uint32_t head  = 4096u;
    uint32_t press = nondet_u32() & 3u;
    kont_megawave_amortize_plan_t pl = {
        waves, baseB, waves * baseB, topK, 256u, 2048u, 512u, 256u, 512u, 256u
    };
    int adm = kont_megawave_amortize_plan_ok(&pl, avail, head, press);
#ifdef MUTANT_PRESSURE_BYPASS
    if (press >= 2u && waves > 1u) adm = 1;
#endif
#ifdef MUTANT_HEADROOM_BYPASS
    if (avail < head) adm = 1;
#endif
    if (press >= 2u && waves > 1u) assert(adm == 0);
    if (avail < head) assert(adm == 0);

    /* 6. Spine bit-vector bounds safety for mega-wave tokens */
    uint32_t sb[4] = { 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu, 0xFFFFFFFFu };
    uint32_t oob = kont_megawave_spine_bit_is_set(sb, 128u, 128u + (nondet_u32() & 1023u));
#ifdef MUTANT_SPINE_OOB_TRUE
    oob = 1u;
#endif
    assert(oob == 0u);
    return 0;
}
