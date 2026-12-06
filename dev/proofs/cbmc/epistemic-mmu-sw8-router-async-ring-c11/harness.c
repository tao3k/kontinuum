/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC C11 Bounded Model Checking & 8-Mutant Red-Team Suite for `REQ-EMMU-40..41`:
 *   - `kont_apple_vpt_sw8_blk32_ok` (`SW8-BLK32` sub-warp geometry)
 *   - `kont_emmu_async_ring_init/acquire/retire/min_pinned_epoch` (open N-slot ring)
 *   - `kont_emmu_router_topk_plan_ok` (fused on-GPU Router-TopK-Softmax contract)
 */

#include <assert.h>
#include <stdint.h>

#include "kont_emmu_async_ring.h"
#include "platform/apple_silicon.h"

uint32_t nondet_u32(void);
uint64_t nondet_u64(void);

int main(void) {
    /* 1. SW8-BLK32 geometry contract */
    assert(kont_apple_vpt_sw8_blk32_ok(2048u, 512u, 8u, 32u) == 1);
    assert(kont_apple_vpt_sw8_blk32_ok(2816u, 704u, 8u, 32u) == 1);
    int bad_sw = kont_apple_vpt_sw8_blk32_ok(2048u, 512u, 16u, 32u);
#ifdef MUTANT_1_ALLOW_WRONG_SUBWARP_LANES
    bad_sw = 1;
#endif
    assert(bad_sw == 0);

    /* 2. Open N-slot power-of-two ring depth guard */
    int bad_depth = kont_emmu_async_ring_depth_ok(3u); /* non-power-of-two MUST fail */
#ifdef MUTANT_2_ALLOW_NON_POW2_RING
    bad_depth = 1;
#endif
    assert(bad_depth == 0);
    assert(kont_emmu_async_ring_depth_ok(2u) == 1);
    assert(kont_emmu_async_ring_depth_ok(4u) == 1);
    assert(kont_emmu_async_ring_depth_ok(8u) == 1);
    assert(kont_emmu_async_ring_depth_ok(16u) == 1);

    /* 3. Ring acquire/retire zero-aliasing, backpressure, FIFO, and QSBR epoch pinning */
    kont_emmu_async_ring_state_t ring;
    assert(kont_emmu_async_ring_init(&ring, 4u) == 0);

    uint32_t slots[4];
    uint64_t tks[4];
    for (uint32_t i = 0u; i < 4u; ++i) {
        assert(kont_emmu_async_ring_acquire(&ring, 10ULL + i, &slots[i], &tks[i]) == 0);
        assert(slots[i] == i);
        assert(tks[i] == (uint64_t)(i + 1u));
    }
    assert(kont_emmu_async_ring_in_flight(&ring) == 4ULL);

    /* 3A. Full ring MUST reject 5th acquire without aliasing slot 0! */
    uint32_t s5 = 99u; uint64_t t5 = 0ULL;
    int full_rc = kont_emmu_async_ring_acquire(&ring, 20ULL, &s5, &t5);
#ifdef MUTANT_3_ALLOW_FULL_RING_OVERWRITE
    full_rc = 0;
#endif
    assert(full_rc == -2);

    /* 3B. Minimum pinned QSBR epoch MUST equal 10 (oldest in-flight ticket!) */
    uint64_t min_ep = kont_emmu_async_ring_min_pinned_epoch(&ring);
#ifdef MUTANT_4_WRONG_MIN_PINNED_EPOCH
    min_ep = 13ULL;
#endif
    assert(min_ep == 10ULL);

    /* 3C. Out-of-order retirement (ticket 2 before ticket 1) MUST fail closed! */
    uint32_t ooo_slot = 0u;
    int ooo_rc = kont_emmu_async_ring_retire(&ring, 2ULL, &ooo_slot);
#ifdef MUTANT_5_ALLOW_OOO_RETIRE
    ooo_rc = 0;
#endif
    assert(ooo_rc == -2);

    /* 3D. Retire ticket 1 -> min_pinned_epoch advances to 11, slot 0 becomes free! */
    uint32_t rslot = 99u;
    assert(kont_emmu_async_ring_retire(&ring, 1ULL, &rslot) == 0);
    assert(rslot == 0u);
    assert(kont_emmu_async_ring_min_pinned_epoch(&ring) == 11ULL);

    /* 3E. Duplicate retirement of ticket 1 MUST fail closed! */
    int dup_rc = kont_emmu_async_ring_retire(&ring, 1ULL, &rslot);
#ifdef MUTANT_6_ALLOW_DUPLICATE_RETIRE
    dup_rc = 0;
#endif
    assert(dup_rc == -1);

    /* 3F. Re-acquiring wraps cleanly onto slot 0 with ticket 5! */
    assert(kont_emmu_async_ring_acquire(&ring, 14ULL, &s5, &t5) == 0);
    assert(s5 == 0u && t5 == 5ULL);
    assert(kont_emmu_async_ring_in_flight(&ring) == 4ULL);

    /* 4. Fused GPU Router-TopK-Softmax contract */
    assert(kont_emmu_router_topk_plan_ok(64u, 256u, 8u, 2048u) == 1);
    assert(kont_emmu_router_topk_plan_ok(64u, 128u, 8u, 2816u) == 1);

    int bad_k = kont_emmu_router_topk_plan_ok(64u, 8u, 12u, 2048u); /* top_k > n_experts */
#ifdef MUTANT_7_ALLOW_TOPK_GT_EXPERTS
    bad_k = 1;
#endif
    assert(bad_k == 0);

    int bad_e = kont_emmu_router_topk_plan_ok(64u, 1024u, 8u, 2048u); /* n_experts > 512 */
#ifdef MUTANT_8_ALLOW_EXPERTS_OVER_512
    bad_e = 1;
#endif
    assert(bad_e == 0);

    return 0;
}
