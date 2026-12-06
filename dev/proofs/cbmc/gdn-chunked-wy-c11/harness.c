/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Gate-1 Bounded Model-Checking Harness for ADR-0094:
 *   Stateless Chunked-WY Gated DeltaNet (GDN) Microkernels & Zero-Rollback
 *   Speculative Prefix Commit.
 *
 * Includes 8 red-team negative mutants (`MUTANT=1..8`) that MUST fail (`rc=10`).
 */

#include <assert.h>
#include <stdint.h>
#include <stddef.h>

#define KONT_CPU_FORCE_SCALAR 1
#include "kont_simd_gdn_chunked_wy.h"

#ifndef MUTANT
#define MUTANT 0
#endif

extern uint32_t nondet_u32(void);

int main(void) {
    /* 1. Dimension & chunk alignment bounds */
    uint32_t T  = nondet_u32();
    uint32_t dk = nondet_u32();
    uint32_t dv = nondet_u32();
    __CPROVER_assume(T >= 1u && T <= KONT_GDN_WY_MAX_CHUNK);
    __CPROVER_assume(dk == 16u || dk == 64u || dk == 128u || dk == 256u);
    __CPROVER_assume(dv == 16u || dv == 64u || dv == 128u || dv == 256u);
    assert(kont_gdn_wy_dims_valid(T, dk, dv) == 1);

#if MUTANT == 1
    /* Red-team mutant 1: claim chunk T=33 (>32) is valid */
    assert(kont_gdn_wy_dims_valid(33u, 128u, 128u) == 1);
#else
    assert(kont_gdn_wy_dims_valid(33u, 128u, 128u) == 0);
#endif

#if MUTANT == 2
    /* Red-team mutant 2: claim unaligned dk=120 is valid */
    assert(kont_gdn_wy_dims_valid(16u, 120u, 128u) == 1);
#else
    assert(kont_gdn_wy_dims_valid(16u, 120u, 128u) == 0);
#endif

    /* 2. Prefix commit bounds (`0 <= commit_len <= T`) */
    uint32_t a = nondet_u32();
    __CPROVER_assume(a <= T);
    assert(kont_gdn_wy_commit_valid(a, T) == 1);
#if MUTANT == 3
    /* Red-team mutant 3: claim commit_len = T + 1 is valid */
    assert(kont_gdn_wy_commit_valid(T + 1u, T) == 1);
#else
    assert(kont_gdn_wy_commit_valid(T + 1u, T) == 0);
#endif

    /* 3. Exact sweep reduction (`4*T - 2` saved; strictly >= 2 for T >= 1) */
    uint32_t saved_sweeps = kont_gdn_wy_sweeps_saved(T);
#if MUTANT == 4
    /* Red-team mutant 4: claim sweeps saved can be 0 for T >= 1 */
    assert(saved_sweeps == 0u);
#else
    assert(saved_sweeps + 2u == 4u * T);
    assert(saved_sweeps >= 2u);
#endif

    /* 4. L1 Gram matrix footprint <= 8 KiB for all T <= 32 */
    uint32_t gram_b = kont_gdn_wy_gram_bytes(T);
#if MUTANT == 5
    /* Red-team mutant 5: claim Gram footprint exceeds 8 KiB */
    assert(gram_b > 8192u);
#else
    assert(gram_b <= 8192u);
#endif

    /* 5. COW snapshot bytes saved for Qwen4-35B-A3B (32 heads x 128 x 128 x 4B = 2 MiB/layer) */
    uint64_t cow_b = kont_gdn_wy_cow_saved_bytes(32u, 128u, 128u);
#if MUTANT == 6
    /* Red-team mutant 6: claim wrong COW saved bytes */
    assert(cow_b == 1048576ULL);
#else
    assert(cow_b == 2097152ULL);
#endif

    /* 6. Disjoint head-slice validation */
    uint32_t nh = nondet_u32();
    uint32_t hlo = nondet_u32();
    uint32_t hhi = nondet_u32();
    __CPROVER_assume(nh >= 1u && nh <= 128u);
    __CPROVER_assume(hlo <= hhi && hhi <= nh);
    assert(kont_gdn_wy_head_slice_valid(hlo, hhi, nh) == 1);
#if MUTANT == 7
    /* Red-team mutant 7: claim OOB head range (h_hi > n_heads) is valid */
    assert(kont_gdn_wy_head_slice_valid(0u, nh + 1u, nh) == 1);
#else
    assert(kont_gdn_wy_head_slice_valid(0u, nh + 1u, nh) == 0);
#endif

    /* 7. Backward decay builder exactness with hard reset alpha[1] = 0.0f (zero divisions!) */
    float alpha3[3] = { 0.5f, 0.0f, 0.25f };
    float cum_a[KONT_GDN_WY_MAX_CHUNK];
    float G[KONT_GDN_WY_MAX_CHUNK][KONT_GDN_WY_MAX_CHUNK];
    kont_gdn_wy_build_decays(alpha3, 3u, cum_a, G);
    assert(G[0][0] == 1.0f && G[1][1] == 1.0f && G[2][2] == 1.0f);
    assert(G[1][0] == 0.0f);
#if MUTANT == 8
    /* Red-team mutant 8: claim G[2][1] != alpha[2] */
    assert(G[2][1] == 0.5f);
#else
    assert(G[2][1] == 0.25f);
    assert(G[2][0] == 0.0f);
    assert(cum_a[0] == 0.5f && cum_a[1] == 0.0f && cum_a[2] == 0.0f);
#endif

    return 0;
}
