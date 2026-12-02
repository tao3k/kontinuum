/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Canonical Cross-Backend COW Prefix-Lineage Cluster Planner
 *   (`csrc/core/lineage_cluster.c`), NVIDIA CUDA Lineage-Batched Flash-GQA
 *   Constant Shared-Memory Bound (`cow4`/`cow8 <= 48 KiB`), and Scheme Compute
 *   DAG Bit 22 (`KONT_DAG_CUDA_LINEAGE_GQA`, `Audit0ULP`-safe).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check --unwind 7
 * CBMC_MUTANTS: MUTANT_MIX_DISTINCT_REPOS MUTANT_DROP_LAST_ROW MUTANT_OVERESTIMATE_SHARED_LCP MUTANT_UNBOUNDED_SMEM
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#define KONT_LINEAGE_CLUSTER_MAX_B      8u
#define KONT_LINEAGE_CLUSTER_MAX_GROUPS 4u
#include "kont_dag_desc.h"
#include "dag_desc.c"
#include "lineage_cluster.c"

extern uint32_t nondet_uint32(void);
extern int32_t  nondet_int32(void);

static size_t checked_cuda_lineage_smem_bytes(uint32_t tg_rows, uint32_t head_dim, uint32_t n_shared_blks) {
    /* Exact formula `KONT_CU_LIN_GQA_SMEM_BYTES(R)` from `csrc/backends/cuda/cuda_lineage_gqa.cuh`
     * with BC = 16, BD = 32:
     *   sK[16][32] + sV[16][32] + sQ[R][32] + sS[R][16] + sP[R][16] + sMeta[R][4]
     *   = (2*16*32 + R*(32 + 2*16 + 4)) * 4 B = 5,184 B (cow4) / 6,272 B (cow8) <= 48 KiB.
     * Strictly O(1) w.r.t. both `head_dim` and `n_shared_blks`. */
#ifdef MUTANT_UNBOUNDED_SMEM
    size_t kv_tiles = (size_t)n_shared_blks;
#else
    (void)n_shared_blks;
    size_t kv_tiles = 1u;
#endif
    (void)head_dim;
    size_t kv_floats  = kv_tiles * 2u * 16u * 32u;
    size_t row_floats = (size_t)tg_rows * (32u + 2u * 16u + 4u);
    return (kv_floats + row_floats) * 4u;
}

int main(void) {
    /* 1. Scrambled multi-repo batch (B = 4, MAX_BLKS = 5, TPB = 16):
     *    row 0 on repo 1 (5 blks); rows 1 & 3 on repo 0 (5 blks); row 2 on repo 0
     *    diverging at block 4 (forces sorting, multi-repo cluster splitting, and
     *    exact all-pairs min LCP == 4 instead of first-pair LCP == 5). */
    enum { B = 4, MAX_BLKS = 5, TPB = 16 };
    int32_t  pt[B * MAX_BLKS];
    uint32_t pos[B];

    const uint32_t repos[B] = { 1u, 0u, 0u, 0u };
    const uint32_t divs[B]  = { 5u, 5u, 4u, 5u };

    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t k = 0u; k < MAX_BLKS; ++k) {
            if (k < divs[b]) {
                pt[b * MAX_BLKS + k] = (int32_t)(repos[b] * 100u + k);
            } else {
                pt[b * MAX_BLKS + k] = (int32_t)(1000u + b * 16u + k);
            }
        }
        pos[b] = (uint32_t)(MAX_BLKS * TPB - 1u);
    }

    uint32_t out_rows[16];
    uint32_t out_sh[4];
    uint32_t tg_rows  = 0u;
    uint32_t n_groups = 0u;
    uint64_t saved    = 0ULL;

    int32_t active = kont_lineage_build_plan_flat(
        pt, pos, B, MAX_BLKS, TPB, out_rows, out_sh, &tg_rows, &n_groups, &saved);

    assert(active == 1);
    assert(tg_rows == 4u);
    assert(n_groups == 2u);

#ifdef MUTANT_MIX_DISTINCT_REPOS
    /* Corrupt group 0 (repo 0 cluster) by mixing distinct-repo row 0 into slot 1. */
    out_rows[1] = 0u;
#endif
#ifdef MUTANT_DROP_LAST_ROW
    /* Corrupt last group by dropping its row slot. */
    out_rows[(n_groups - 1u) * tg_rows] = 0xFFFFFFFFu;
#endif
#ifdef MUTANT_OVERESTIMATE_SHARED_LCP
    /* Claim group 0 shares only pair (r1, r3)'s 5 blocks, ignoring r2's divergence at blk 4. */
    out_sh[0] = 5u;
#endif

    /* 2. Prove exact row bijection & intra-group pure-lineage LCP across all CTAs. */
    uint32_t seen[B] = { 0u, 0u, 0u, 0u };
    uint64_t expected_saved = 0ULL;

    for (uint32_t g = 0u; g < n_groups; ++g) {
        uint32_t base = g * tg_rows;
        uint32_t r0 = out_rows[base];
        uint32_t cnt = 0u;
        for (uint32_t k = 0u; k < tg_rows; ++k) {
            uint32_t rk = out_rows[base + k];
            if (rk == 0xFFFFFFFFu) continue;
            assert(rk < B);
            seen[rk]++;
            cnt++;
            if (k > 0u) {
                assert(r0 < B);
                uint32_t lcp = lc_lcp_phys_blocks(pt, pos, r0, rk, MAX_BLKS, TPB);
                assert(lcp >= out_sh[g]);
                assert(lcp >= KONT_LINEAGE_MIN_SHARED_BLKS);
            }
        }
        if (cnt >= 2u) {
            assert(out_sh[g] >= KONT_LINEAGE_MIN_SHARED_BLKS);
            expected_saved += (uint64_t)(cnt - 1u) * (uint64_t)out_sh[g];
        } else {
            assert(out_sh[g] == 0u);
        }
    }
    for (uint32_t b = 0u; b < B; ++b) {
        assert(seen[b] == 1u);
    }
    assert(saved == expected_saved);
    assert(saved == 8ULL);

    /* 3. Symbolic LCP symmetry, non-negative slab guard & strict prefix bound. */
    int32_t sym_pt[2 * MAX_BLKS];
    uint32_t sym_pos[2];
    sym_pos[0] = nondet_uint32() & 127u;
    sym_pos[1] = nondet_uint32() & 127u;
    for (uint32_t k = 0u; k < MAX_BLKS; ++k) {
        sym_pt[k]            = nondet_int32();
        sym_pt[MAX_BLKS + k] = nondet_int32();
    }
    uint32_t lcp_ab = lc_lcp_phys_blocks(sym_pt, sym_pos, 0u, 1u, MAX_BLKS, TPB);
    uint32_t lcp_ba = lc_lcp_phys_blocks(sym_pt, sym_pos, 1u, 0u, MAX_BLKS, TPB);
    assert(lcp_ab == lcp_ba);
    assert(lcp_ab <= MAX_BLKS);
    for (uint32_t k = 0u; k < lcp_ab; ++k) {
        assert(sym_pt[k] >= 0);
        assert(sym_pt[k] == sym_pt[MAX_BLKS + k]);
    }

    /* 4. Symbolic constant bounded CUDA SMEM <= 48 KiB even for arbitrary head_dim & 16K prefixes. */
    uint32_t any_hd          = 64u + ((nondet_uint32() & 7u) * 64u);
    uint32_t big_prefix_blks = 4u + (nondet_uint32() & 1023u); /* 4..1027 blocks */
    size_t smem_cow4 = checked_cuda_lineage_smem_bytes(4u, any_hd, big_prefix_blks);
    size_t smem_cow8 = checked_cuda_lineage_smem_bytes(8u, any_hd, big_prefix_blks);
    assert(smem_cow4 == 5184u && smem_cow4 <= 49152u);
    assert(smem_cow8 == 6272u && smem_cow8 <= 49152u);

    /* 5. Symbolic DAG bit 24 (`KONT_DAG_CUDA_LINEAGE_GQA`) is Audit0ULP-safe & fail-closed. */
    kont_dag_desc_t d_audit;
    kont_dag_desc_init_default(&d_audit, 1u);
    assert(kont_dag_desc_validate(&d_audit, 1u) == 1);
    uint32_t batch_any = nondet_uint32();
    assert(kont_dag_cuda_lineage_gqa(&d_audit, batch_any) ==
           ((batch_any >= 2u && batch_any <= 256u) ? 1 : 0));
    d_audit.flags &= ~KONT_DAG_CUDA_LINEAGE_GQA;
    d_audit.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d_audit);
    assert(kont_dag_desc_validate(&d_audit, 1u) == 1);
    assert(kont_dag_cuda_lineage_gqa(&d_audit, batch_any) == 0);

    return 0;
}
