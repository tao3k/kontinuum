/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * CBMC 6.11.0 Direct C11 Verification & Red-Team Mutation Harness (ADR-0107):
 *   Verifies `csrc/include/kont_emmu_metal_async_ffn.h` linear UMA slot FSM,
 *   tenant binding, ping-pong disjointness, and capacity guards + 8 Red-Team mutants!
 */
#include <assert.h>
#include <stdint.h>
#include "kont_emmu_metal_async_ffn.h"

#ifndef MUTANT
#define MUTANT 0
#endif

int main(void) {
    kont_emmu_mtl_ring_fsm_t fsm;
    assert(kont_emmu_mtl_fsm_init(&fsm, 64u, 2048u, 2048u) == 1);

    /* 1. Positive ping-pong cycle across both disjoint UMA slots (0 and 1) */
    assert(kont_emmu_mtl_fsm_begin_submit(&fsm, 0u, 64u, 2048u, 2048u, 0u, 42u, 42u) == 1);
    assert(kont_emmu_mtl_fsm_begin_submit(&fsm, 1u, 64u, 2048u, 2048u, 1u, 42u, 42u) == 1);

    /* 2. RT-2: Double-submit on INFLIGHT slot 0 MUST fail closed */
    uint32_t ds_slot = 0u;
#if MUTANT == 1
    assert(kont_emmu_mtl_fsm_finish_await(&fsm, 0u, 64u, 2048u, 42u) == 1);
#endif
    assert(kont_emmu_mtl_fsm_begin_submit(&fsm, ds_slot, 64u, 2048u, 2048u, 0u, 42u, 42u) == 0);

    /* 3. RT-1: Cross-tenant await theft on slot 0 (domain 99 != 42) MUST fail closed */
    uint32_t thief_dom = 99u;
#if MUTANT == 2
    thief_dom = 42u;
#endif
    assert(kont_emmu_mtl_fsm_finish_await(&fsm, 0u, 64u, 2048u, thief_dom) == 0);

    /* 4. RT-4: Output shape mismatch on await (B=32 != 64) MUST fail closed */
    uint32_t bad_b = 32u;
#if MUTANT == 3
    bad_b = 64u;
#endif
    assert(kont_emmu_mtl_fsm_finish_await(&fsm, 0u, bad_b, 2048u, 42u) == 0);

    /* Legitimate awaits return both slots to IDLE */
    assert(kont_emmu_mtl_fsm_finish_await(&fsm, 0u, 64u, 2048u, 42u) == 1);
    assert(kont_emmu_mtl_fsm_finish_await(&fsm, 1u, 64u, 2048u, 42u) == 1);

    /* 5. RT-2: Premature await on IDLE slot 0 MUST fail closed */
#if MUTANT == 4
    assert(kont_emmu_mtl_fsm_begin_submit(&fsm, 0u, 64u, 2048u, 2048u, 0u, 42u, 42u) == 1);
#endif
    assert(kont_emmu_mtl_fsm_finish_await(&fsm, 0u, 64u, 2048u, 42u) == 0);

    /* 6. RT-1: Cross-tenant submit & zero domain MUST fail closed */
    uint32_t sub_dom_a = 42u, sub_dom_b = 43u;
#if MUTANT == 5
    sub_dom_b = 42u;
#endif
    assert(kont_emmu_mtl_fsm_begin_submit(&fsm, 0u, 64u, 2048u, 2048u, 0u, sub_dom_a, sub_dom_b) == 0);

    uint32_t zdom = 0u;
#if MUTANT == 6
    zdom = 42u;
#endif
    assert(kont_emmu_mtl_fsm_begin_submit(&fsm, 0u, 64u, 2048u, 2048u, 0u, zdom, zdom) == 0);

    /* 7. RT-3: Out-of-bounds slot_id >= 2 MUST fail closed */
    uint32_t oob_slot = 2u;
#if MUTANT == 7
    oob_slot = 0u;
#endif
    assert(kont_emmu_mtl_fsm_begin_submit(&fsm, oob_slot, 64u, 2048u, 2048u, 0u, 42u, 42u) == 0);

    /* 8. RT-4: Batch B > max_B (65 > 64) MUST fail closed */
    uint32_t over_b = 65u;
#if MUTANT == 8
    over_b = 64u;
#endif
    assert(kont_emmu_mtl_fsm_begin_submit(&fsm, 0u, over_b, 2048u, 2048u, 0u, 42u, 42u) == 0);

    /* Conservation invariant: submits_total == awaits_total on both slots */
    assert(fsm.slots[0].submits_total == fsm.slots[0].awaits_total);
    assert(fsm.slots[1].submits_total == fsm.slots[1].awaits_total);
    return 0;
}
