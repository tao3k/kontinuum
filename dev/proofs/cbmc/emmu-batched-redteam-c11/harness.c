/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Gate-1 Red-Team / Blue-Team Bounded Model-Checking Harness for ADR-0096:
 *   Zero-Stack-Probe NEON/FP16 EMMU 5-Tier Stratified GDN & Batched Multi-Query
 *   Shared-Prefix EMMU Super32 Sparse Attention.
 *
 * Includes 8 adversarial Red-Team negative mutants (`MUTANT=1..8`) that MUST fail (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include <stddef.h>

#define KONT_CPU_FORCE_SCALAR 1
#include "kont_simd_emmu_batched.h"

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Red-Team Attack 3A: Cross-tenant & zero-domain wave coalescing rejected */
    uint32_t dom = nondet_u32();
    __CPROVER_assume(dom >= 1u && dom <= 64u);
    uint32_t same_doms[4]  = { dom, dom, dom, dom };
    uint32_t cross_doms[4] = { dom, dom, dom + 1u, dom };
    assert(kont_emmu_wave_tenants_valid(dom, same_doms, 4u) == 1);

#if MUTANT == 1
    /* Red-team mutant 1: allow cross-tenant coalescing into same Super32 wave */
    assert(kont_emmu_wave_tenants_valid(dom, cross_doms, 4u) == 1);
#else
    assert(kont_emmu_wave_tenants_valid(dom, cross_doms, 4u) == 0);
#endif

#if MUTANT == 2
    /* Red-team mutant 2: allow zero Weaver domain */
    assert(kont_emmu_wave_tenants_valid(0u, NULL, 4u) == 1);
#else
    assert(kont_emmu_wave_tenants_valid(0u, NULL, 4u) == 0);
#endif

#if MUTANT == 3
    /* Red-team mutant 3: allow B > KONT_EMMU_BATCH_MAX_B (65) */
    assert(kont_emmu_wave_tenants_valid(dom, NULL, 65u) == 1);
#else
    assert(kont_emmu_wave_tenants_valid(dom, NULL, 65u) == 0);
#endif

    /* 2. Red-Team Attack 3A: Per-(query, block) visibility mask isolates sibling branches */
    uint8_t vis[8] = { 1u, 1u, 0u, 1u,  1u, 0u, 1u, 1u };
    assert(kont_emmu_block_visible(vis, 0u, 1u, 4u) == 1);
#if MUTANT == 4
    /* Red-team mutant 4: leak hidden sibling block (vis[0, 2] == 0) */
    assert(kont_emmu_block_visible(vis, 0u, 2u, 4u) == 1);
#else
    assert(kont_emmu_block_visible(vis, 0u, 2u, 4u) == 0);
    assert(kont_emmu_block_visible(vis, 1u, 1u, 4u) == 0);
#endif

    /* 3. Red-Team Attack 3B: Compressed tier capacity pre-check blocks truncated buffers */
    assert(kont_emmu_strat_cap_valid(KONT_EMMU_HEAD_COW_PARENT,  0u) == 1);
    assert(kont_emmu_strat_cap_valid(KONT_EMMU_HEAD_FAST_ELIDED, 0u) == 1);
    assert(kont_emmu_strat_cap_valid(KONT_EMMU_HEAD_FAST_Q4,  9216u) == 1);
    assert(kont_emmu_strat_cap_valid(KONT_EMMU_HEAD_MID_Q8,  17408u) == 1);
    assert(kont_emmu_strat_cap_valid(KONT_EMMU_HEAD_SLOW_FP16, 32768u) == 1);
#if MUTANT == 5
    /* Red-team mutant 5: admit truncated FAST_Q4 buffer (9215 < 9216) */
    assert(kont_emmu_strat_cap_valid(KONT_EMMU_HEAD_FAST_Q4, 9215u) == 1);
#else
    assert(kont_emmu_strat_cap_valid(KONT_EMMU_HEAD_FAST_Q4, 9215u) == 0);
#endif
#if MUTANT == 6
    /* Red-team mutant 6: admit truncated MID_Q8 buffer (17407 < 17408) */
    assert(kont_emmu_strat_cap_valid(KONT_EMMU_HEAD_MID_Q8, 17407u) == 1);
#else
    assert(kont_emmu_strat_cap_valid(KONT_EMMU_HEAD_MID_Q8, 17407u) == 0);
#endif
#if MUTANT == 7
    /* Red-team mutant 7: admit out-of-range tier 5 */
    assert(kont_emmu_strat_cap_valid(5u, 65536u) == 1);
#else
    assert(kont_emmu_strat_cap_valid(5u, 65536u) == 0);
#endif

    /* 4. Batched 4-query KV reuse math (`B=16, n_kept=32 -> 128 loads vs 16*256=4096 dense -> 32x`) */
    uint32_t B = nondet_u32();
    uint32_t nk = nondet_u32();
    __CPROVER_assume(B >= 4u && B <= 64u && (B & 3u) == 0u);
    __CPROVER_assume(nk >= 1u && nk <= 64u);
    uint32_t loads = kont_emmu_batched_kv_loads(B, nk);
#if MUTANT == 8
    /* Red-team mutant 8: claim 4-query batching saves zero KV loads */
    assert(loads == B * nk);
#else
    assert(loads * 4u == B * nk);
    assert(loads < B * nk);
#endif

    return 0;
}
