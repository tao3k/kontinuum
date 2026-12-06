/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC 6.11.0 Bounded Model Checking + 8 Red-Team Adversarial Mutants for ADR-0105:
 *   Verifies production `csrc/include/kont_simd_emmu_merkle_prefix.h` directly!
 */

#include <assert.h>
#include <stdint.h>
#include "kont_simd_emmu_merkle_prefix.h"

extern uint32_t nondet_u32(void);
extern uint64_t nondet_u64(void);

int main(void) {
    /* 1. Red-Team RT-1: Merkle block hash MUST reject zero domain, bind parent & tenant! */
    uint32_t toks[4] = { 101u, 202u, 303u, 404u };
    assert(kont_emmu_merkle_block_hash(1ULL, 0u, 0u, toks, 4u) == 0ULL);
    uint64_t h_d7  = kont_emmu_merkle_block_hash(1ULL, 7u, 1u, toks, 4u);
    uint64_t h_d8  = kont_emmu_merkle_block_hash(1ULL, 8u, 1u, toks, 4u);
    uint64_t h_p2  = kont_emmu_merkle_block_hash(2ULL, 7u, 1u, toks, 4u);
    assert(h_d7 != 0ULL && h_d8 != 0ULL && h_p2 != 0ULL);
    assert(h_d7 != h_d8); /* Different tenants with IDENTICAL tokens -> DIFFERENT seals! */
    assert(h_d7 != h_p2); /* Different parent chains with IDENTICAL tokens -> DIFFERENT seals! */

    /* 2. Fail-closed Merkle prefix dedup admissibility */
    uint32_t da = nondet_u32(), db = nondet_u32(), sa = nondet_u32(), sb = nondet_u32();
    uint64_t ha = nondet_u64(), hb = nondet_u64();
    int adm = kont_emmu_merkle_prefix_dedup_admissible(da, db, sa, sb, ha, hb);
    if (da == 0u || da != db || (sa & 3u) != 0u || (sb & 3u) != 0u || ha == 0ULL || ha != hb) {
        assert(adm == 0);
    }
    if (da > 0u && da == db && (sa & 3u) == 0u && (sb & 3u) == 0u && ha != 0ULL && ha == hb) {
        assert(adm == 1);
    }

    /* 3. Prefix-chain monotonicity: gap at blk=1 MUST stop LCP at 1 even if blk=2 matches! */
    uint64_t bh[2 * 3] = { 11ULL, 22ULL, 33ULL,
                           11ULL, 99ULL, 33ULL };
    uint32_t bdom[2]   = { 7u, 7u };
    assert(kont_emmu_merkle_lcp_blocks(bh, bdom, 2u, 3u) == 1u);

    /* 4. Suffix disjointness guard (RT-3) */
    uint32_t blk = nondet_u32(), lcp = nondet_u32(), pa = nondet_u32(), pb = nondet_u32();
    __CPROVER_assume(blk <= 16u && lcp <= 16u);
    int sd = kont_emmu_merkle_suffix_slot_disjoint(blk, lcp, pa, pb);
    if (blk < lcp)  assert(sd == ((pa == pb) ? 1 : 0));
    if (blk >= lcp) assert(sd == ((pa != pb) ? 1 : 0));

    /* 5. Hybrid 40L schedule guard (rejects unknown layer kind=2; accepts Qwen4 3:1 schedule) */
    uint8_t bad_sched[4] = { 0u, 0u, 2u, 1u };
    assert(kont_emmu_hybrid_schedule_valid(bad_sched, 4u, NULL, NULL) == 0);
    uint8_t q4_sched[4]  = { 0u, 0u, 0u, 1u };
    uint32_t gdn = 0u, gqa = 0u;
    assert(kont_emmu_hybrid_schedule_valid(q4_sched, 4u, &gdn, &gqa) == 1);
    assert(gdn == 3u && gqa == 1u);

    /* 6. Exact dedup physical block conservation (`496 + 3600 = 4096`) */
    assert(kont_emmu_merkle_dedup_physical_blocks(16u, 256u, 240u) == 496ULL);
    return 0;
}
