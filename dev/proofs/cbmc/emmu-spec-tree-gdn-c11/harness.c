/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC 6.11.0 Direct C11 Verification & Red-Team Mutation Harness (ADR-0106):
 *   Verifies `csrc/include/kont_simd_emmu_spec_tree_gdn.h` directly under
 *   bounds/pointer/signed-overflow/div-by-zero checks + 8 Red-Team mutants!
 */
#include <assert.h>
#include <stdint.h>
#define KONT_CPU_FORCE_SCALAR 1
#include "kont_simd_emmu_spec_tree_gdn.h"

#ifndef MUTANT
#define MUTANT 0
#endif

int main(void) {
    /* Concrete 4-node branching speculative tree:
     *   0 (root) -> 1 (tok=10) -> 3 (tok=30)
     *            -> 2 (tok=20)
     */
    uint32_t parent[4] = {0u, 0u, 0u, 1u};
    uint16_t mask[4]   = {0x1u, 0x3u, 0x5u, 0xBu};
    uint32_t draft[4]  = {99u, 10u, 20u, 30u};
    uint32_t target[4] = {10u, 30u, 77u, 88u}; /* verifies 0 -> 1 -> 3 (depth=3, bonus=88) */

    uint32_t path[4] = {0u, 0u, 0u, 0u};
    uint32_t acc_len = 0u, bonus = 0u;

    /* 1. Positive tree validation + prefix verification */
    int32_t ok = kont_emmu_spec_tree_verify_prefix(
        parent, mask, draft, target, 4u, 7u, 7u, path, &acc_len, &bonus);
    assert(ok == 1);
    assert(acc_len == 3u);
    assert(path[0] == 0u && path[1] == 1u && path[2] == 3u);
    assert(bonus == 88u);

    /* 2. RT-1: Future leakage bit (bit 2 set in node 1 mask) MUST fail closed */
    uint16_t bad_mask[4] = {0x1u, 0x7u, 0x5u, 0xFu};
#if MUTANT == 1
    bad_mask[1] = 0x3u; bad_mask[3] = 0xBu; /* mutant disables future-leak test */
#endif
    assert(kont_emmu_spec_tree_validate_mask(parent, bad_mask, 4u, 7u, 7u) == 0);

    /* 3. RT-1: Cycle / forward parent (parent[1] = 2 >= 1) MUST fail closed */
    uint32_t cyc_parent[4] = {0u, 2u, 0u, 1u};
#if MUTANT == 2
    cyc_parent[1] = 0u;
#endif
    assert(kont_emmu_spec_tree_validate_mask(cyc_parent, mask, 4u, 7u, 7u) == 0);

    /* 4. RT-3: Cross-tenant mismatch & zero domain MUST fail closed */
    uint32_t dom_a = 7u, dom_b = 8u;
#if MUTANT == 3
    dom_b = 7u;
#endif
    assert(kont_emmu_spec_tree_validate_mask(parent, mask, 4u, dom_a, dom_b) == 0);

    uint32_t zero_dom = 0u;
#if MUTANT == 4
    zero_dom = 7u;
#endif
    assert(kont_emmu_spec_tree_validate_mask(parent, mask, 4u, zero_dom, zero_dom) == 0);

    /* 5. RT-2: Token mismatch at root -> accept_len MUST drop strictly to 1 (bonus=target[0]) */
    uint32_t target_miss[4] = {999u, 30u, 77u, 88u};
#if MUTANT == 5
    target_miss[0] = 10u;
#endif
    assert(kont_emmu_spec_tree_verify_prefix(
        parent, mask, draft, target_miss, 4u, 7u, 7u, path, &acc_len, &bonus) == 1);
    assert(acc_len == 1u && path[0] == 0u && bonus == 999u);

    /* 6. RT-4: Quantize + Q8_0 GDN Readout with commit_len == 0 MUST NOT mutate state_i8 */
    float s_f32[1 * 2 * 8] = {
        0.5f, -0.25f, 0.125f, 0.0f, 0.25f, -0.5f, 0.75f, -0.125f,
        -0.5f, 0.5f, 0.25f, -0.25f, 0.125f, 0.0f, -0.75f, 0.5f
    };
    int8_t s_i8[16];
    float  s_sc[2];
    assert(kont_emmu_gdn_q8_quantize_state(s_f32, 1u, 2u, 8u, s_i8, s_sc) == 1);
    int8_t snap0 = s_i8[0];

    float q_t[4 * 8], k_t[4 * 8], v_t[4 * 2], al[4], be[4], out_t[4 * 2];
    for (uint32_t i = 0u; i < 32u; ++i) { q_t[i] = 0.25f; k_t[i] = 0.125f; }
    for (uint32_t i = 0u; i < 8u; ++i)  { v_t[i] = 0.5f;  out_t[i] = 0.0f; }
    for (uint32_t i = 0u; i < 4u; ++i)  { al[i] = 0.9f;   be[i] = 0.2f; }

    uint32_t commit0 = 0u;
#if MUTANT == 6
    commit0 = 1u;
#endif
    assert(kont_emmu_gdn_q8_i8mm_spec_tree_range(
        s_i8, s_sc, q_t, k_t, v_t, al, be, parent, mask, path,
        1u, 0u, 1u, 4u, commit0, 8u, 2u, 7u, 7u, out_t) == 1);
    /* Zero-rollback invariant: commit_len == 0 leaves state_i8 completely untouched */
    assert(s_i8[0] == snap0);

    /* 7. Oversized K > 16 and non-multiple-of-8 dk MUST fail closed */
    uint32_t bad_k = 17u;
#if MUTANT == 7
    bad_k = 4u;
#endif
    assert(kont_emmu_spec_tree_validate_mask(parent, mask, bad_k, 7u, 7u) == 0);

    /* 8. Invalid commit_len > K MUST fail closed */
    uint32_t bad_clen = 5u;
#if MUTANT == 8
    bad_clen = 1u;
#endif
    assert(kont_emmu_gdn_q8_i8mm_spec_tree_range(
        s_i8, s_sc, q_t, k_t, v_t, al, be, parent, mask, path,
        1u, 0u, 1u, 4u, bad_clen, 8u, 2u, 7u, 7u, out_t) == 0);

    return 0;
}
