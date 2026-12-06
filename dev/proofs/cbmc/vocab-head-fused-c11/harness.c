/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Gate-1 Bounded Model-Checking Harness for ADR-0093:
 *   Fused RMSNorm->Q8_0 & Zero-Logit-DRAM Streaming / Sparse-Candidate Vocab-Head.
 *
 * Includes 8 red-team negative mutants (`MUTANT=1..8`) that MUST fail (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include <stddef.h>

#define KONT_CPU_FORCE_SCALAR 1
#include "kont_simd_i8mm_lmhead.h"

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint32_t nondet_u32(void);
extern int32_t  nondet_s32(void);

int main(void) {
    /* 1. Canonical Top-K strict order & tie-breaking */
    int32_t sa_i = nondet_s32();
    int32_t sb_i = nondet_s32();
    __CPROVER_assume(sa_i >= -16 && sa_i <= 16);
    __CPROVER_assume(sb_i >= -16 && sb_i <= 16);
    float sa = (float)sa_i;
    float sb = (float)sb_i;
    uint32_t ia = nondet_u32();
    uint32_t ib = nondet_u32();
    __CPROVER_assume(ia < 64u && ib < 64u);

    int ab = kont_vocab_topk_better(sa, ia, sb, ib);
    int ba = kont_vocab_topk_better(sb, ib, sa, ia);

#if MUTANT == 1
    /* Red-team mutant 1: claim irreflexivity can fail */
    assert(kont_vocab_topk_better(sa, ia, sa, ia) == 1);
#else
    assert(kont_vocab_topk_better(sa, ia, sa, ia) == 0);
#endif

#if MUTANT == 2
    /* Red-team mutant 2: break asymmetry on distinct IDs */
    if (ia != ib) assert(ab && ba);
#else
    if (ia != ib) {
        assert(!(ab && ba));
        assert(ab || ba);
    }
#endif

    /* 2. Top-K insertion maintains sorted invariant & canonical tie-break */
    float sc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    uint32_t id[4] = { 0u, 0u, 0u, 0u };
    uint32_t cnt = 0u;
    const uint32_t k_top = 3u;
    kont_vocab_topk_insert(sc, id, &cnt, k_top, 5.0f, 20u);
    kont_vocab_topk_insert(sc, id, &cnt, k_top, 5.0f, 10u);
    kont_vocab_topk_insert(sc, id, &cnt, k_top, 9.0f, 30u);
    kont_vocab_topk_insert(sc, id, &cnt, k_top, 1.0f,  5u);
    kont_vocab_topk_insert(sc, id, &cnt, k_top, 5.0f, 15u);

    assert(cnt == k_top);
    assert(id[0] == 30u && sc[0] == 9.0f);
#if MUTANT == 3
    /* Red-team mutant 3: invert tie-break preference (claim larger ID wins) */
    assert(id[1] == 20u);
#else
    assert(id[1] == 10u && sc[1] == 5.0f);
    assert(id[2] == 15u && sc[2] == 5.0f);
#endif

    /* 3. Streaming Top-K DRAM savings strictly positive for V >= 2*k_top + 1 */
    uint32_t B = nondet_u32();
    uint32_t V = nondet_u32();
    uint32_t K = nondet_u32();
    __CPROVER_assume(B >= 1u && B <= 16u);
    __CPROVER_assume(K >= 1u && K <= 16u);
    __CPROVER_assume(V >= 2u * K + 1u && V <= 256u);
    uint64_t saved = kont_vocab_streaming_dram_saved_bytes(B, V, K);
    /* Concrete production checks: Qwen4-35B-A3B (V=151665) & Gemma-4 (V=262144) */
    uint64_t saved_qwen4 = kont_vocab_streaming_dram_saved_bytes(16u, 151665u, 16u);
    uint64_t saved_gemma4 = kont_vocab_streaming_dram_saved_bytes(64u, 262144u, 16u);
    assert(saved_qwen4 == (16ULL * 151665ULL * 4ULL) - (16ULL * 16ULL * 8ULL));
    assert(saved_gemma4 == (64ULL * 262144ULL * 4ULL) - (64ULL * 16ULL * 8ULL));
#if MUTANT == 4
    /* Red-team mutant 4: claim streaming saves zero DRAM */
    assert(saved == 0ULL);
#else
    assert(saved > 0ULL);
    assert(saved + (uint64_t)B * (uint64_t)K * 8ULL == (uint64_t)B * (uint64_t)V * 4ULL);
#endif

    /* 4. Top-K validity rejects k_top > 64 or k_top > V */
#if MUTANT == 5
    /* Red-team mutant 5: claim k_top=65 is valid */
    assert(kont_vocab_topk_valid(16u, 151665u, 65u) == 1);
#else
    assert(kont_vocab_topk_valid(16u, 151665u, 65u) == 0);
    assert(kont_vocab_topk_valid(16u, 151665u, 16u) == 1);
#endif

    /* 5. Sparse candidate row array validator enforces strict ascending & < V */
    uint32_t good_cands[4] = { 3u, 17u, 100u, 255u };
    uint32_t dup_cands[3]  = { 3u, 17u, 17u };
    uint32_t oob_cands[2]  = { 3u, 256u };
    assert(kont_vocab_sparse_rows_valid(good_cands, 4u, 256u) == 1);
#if MUTANT == 6
    /* Red-team mutant 6: claim duplicate candidate IDs are valid */
    assert(kont_vocab_sparse_rows_valid(dup_cands, 3u, 256u) == 1);
#else
    assert(kont_vocab_sparse_rows_valid(dup_cands, 3u, 256u) == 0);
#endif
#if MUTANT == 7
    /* Red-team mutant 7: claim OOB candidate ID (== V) is valid */
    assert(kont_vocab_sparse_rows_valid(oob_cands, 2u, 256u) == 1);
#else
    assert(kont_vocab_sparse_rows_valid(oob_cands, 2u, 256u) == 0);
#endif

    /* 6. Fused RMSNorm->Q8_0 batch slice validation & disjointness */
    uint32_t hdim = nondet_u32();
    __CPROVER_assume(hdim >= 32u && hdim <= 8192u && (hdim & 31u) == 0u);
    assert(kont_rmsnorm_q8_batch_slice_valid(0u, B, B, hdim) == 1);
#if MUTANT == 8
    /* Red-team mutant 8: claim non-32-aligned hidden_dim is valid */
    assert(kont_rmsnorm_q8_batch_slice_valid(0u, 4u, 4u, 2040u) == 1);
#else
    assert(kont_rmsnorm_q8_batch_slice_valid(0u, 4u, 4u, 2040u) == 0);
#endif

    return 0;
}
