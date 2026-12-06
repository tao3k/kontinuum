/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Gate-1 Bounded Model-Checking Harness for ADR-0095:
 *   100% EMMU-Native Super32-Pruned Sparse Block Attention & 5-Tier Stratified
 *   Chunked-WY GDN Execution.
 *
 * Includes 8 red-team negative mutants (`MUTANT=1..8`) that MUST fail (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include <stddef.h>

#define KONT_CPU_FORCE_SCALAR 1
#include "kont_simd_emmu_exec.h"

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. EMMU Super32 kept block index list validation */
    uint32_t good_kept[4] = { 0u, 1u, 12u, 63u };
    uint32_t dup_kept[3]  = { 0u, 5u, 5u };
    uint32_t oob_kept[2]  = { 0u, 64u };
    assert(kont_emmu_s32_kept_valid(good_kept, 4u, 64u) == 1);

#if MUTANT == 1
    /* Red-team mutant 1: claim duplicate kept block index is valid */
    assert(kont_emmu_s32_kept_valid(dup_kept, 3u, 64u) == 1);
#else
    assert(kont_emmu_s32_kept_valid(dup_kept, 3u, 64u) == 0);
#endif

#if MUTANT == 2
    /* Red-team mutant 2: claim OOB kept block index (== n_blocks) is valid */
    assert(kont_emmu_s32_kept_valid(oob_kept, 2u, 64u) == 1);
#else
    assert(kont_emmu_s32_kept_valid(oob_kept, 2u, 64u) == 0);
#endif

    /* 2. EMMU Super32 KV DRAM skip ratio exactness */
    uint32_t skip_75 = kont_emmu_s32_dram_skip_milli(512u, 128u);
    uint32_t skip_87 = kont_emmu_s32_dram_skip_milli(512u,  64u);
#if MUTANT == 3
    /* Red-team mutant 3: claim 64/512 kept gives 0 skip */
    assert(skip_87 == 0u);
#else
    assert(skip_75 == 750u);
    assert(skip_87 == 875u);
#endif

    /* 3. EMMU Super32 tenant isolation + 2-bit Seqlock/DRed guard */
    uint32_t dom = nondet_u32();
    uint32_t sv  = nondet_u32();
    __CPROVER_assume(dom >= 1u && dom <= 64u);
    __CPROVER_assume(sv <= 64u && (sv & 3u) == 0u);
    assert(kont_emmu_super32_block_eligible(dom, dom, sv) == 1);
#if MUTANT == 4
    /* Red-team mutant 4: claim cross-tenant block is eligible */
    assert(kont_emmu_super32_block_eligible(dom + 1u, dom, sv) == 1);
#else
    assert(kont_emmu_super32_block_eligible(dom + 1u, dom, sv) == 0);
#endif
#if MUTANT == 5
    /* Red-team mutant 5: claim dirty Seqlock/DRed block is eligible */
    assert(kont_emmu_super32_block_eligible(dom, dom, sv + 1u) == 1);
#else
    assert(kont_emmu_super32_block_eligible(dom, dom, sv + 1u) == 0);
#endif

    /* 4. EMMU 5-tier head classifier & serialized byte ceiling */
    uint32_t tier = nondet_u32();
    __CPROVER_assume(tier <= KONT_EMMU_HEAD_SLOW_FP16);
    assert(kont_emmu_strat_tier_valid(tier) == 1);
    uint32_t tb = kont_emmu_tier_bytes_128x128(tier);
#if MUTANT == 6
    /* Red-team mutant 6: claim tier > SLOW_FP16 is valid */
    assert(kont_emmu_strat_tier_valid(5u) == 1);
#else
    assert(kont_emmu_strat_tier_valid(5u) == 0);
#endif
#if MUTANT == 7
    /* Red-team mutant 7: claim tier bytes can exceed 32,768 B */
    assert(tb > 32768u);
#else
    assert(tb <= 32768u);
#endif

    /* 5. EMMU Super32 KV offset bounds check */
    uint32_t kvh = nondet_u32();
    uint32_t blk = nondet_u32();
    __CPROVER_assume(kvh < 8u && blk < 64u);
    size_t off = kont_emmu_s32_block_kv_offset(kvh, blk, 64u, 32u, 128u);
    size_t max_elems = (size_t)8u * 64u * 32u * 128u;
#if MUTANT == 8
    /* Red-team mutant 8: claim valid KV offset overflows slab */
    assert(off + (size_t)32u * 128u > max_elems);
#else
    assert(off + (size_t)32u * 128u <= max_elems);
#endif

    return 0;
}
