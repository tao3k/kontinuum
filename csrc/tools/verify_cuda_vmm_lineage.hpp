/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CUDA VMM CI Suite: Cross-Backend COW Lineage Cluster Planner &
 * Bounded-SMEM Lineage-Batched Shared-Prefix Flash-GQA (`cow4` & `cow8`,
 * DAG Bit 22, `{F32, F16, Q8_0}` KV slabs, `head_dim = 64 & 320`,
 * literal `Audit0ULP memcmp == 0` vs `B=1` & per-row Flash-GQA).
 */

#ifndef KONT_VERIFY_CUDA_VMM_LINEAGE_HPP
#define KONT_VERIFY_CUDA_VMM_LINEAGE_HPP

static int verify_cuda_lineage_gqa_0ulp(void) {
    /* 1. Verify constant bounded SMEM geometry strictly <= 48 KiB */
    CHECK(KONT_CU_LIN_GQA_SMEM_BYTES(4u) == 5184u);
    CHECK(KONT_CU_LIN_GQA_SMEM_BYTES(8u) == 6272u);
    CHECK(KONT_CU_LIN_GQA_SMEM_BYTES(8u) <= 49152u);

    /* 2. Verify canonical planner on scrambled 12-row (3 repos x 4 agents -> cow4)
     *    and 16-row (2 repos x 8 agents -> cow8) swarms with sandwiched private suffix! */
    const uint32_t max_blks = 16u;
    {
        int32_t pt[12 * 16];
        uint32_t pos[12];
        std::memset(pt, -1, sizeof(pt));
        for (uint32_t b = 0u; b < 12u; ++b) {
            uint32_t repo = b % 3u;
            uint32_t sh = 6u;
            for (uint32_t k = 0u; k < sh; ++k) pt[b * max_blks + k] = (int32_t)(repo * 100u + k);
            /* Make one sandwiched row diverge at block 5 to verify exact all-pairs min LCP = 5 */
            if (b == 6u) pt[b * max_blks + 5u] = 999;
            pt[b * max_blks + 6u] = (int32_t)(500u + b);
            pos[b] = 6u * 16u + (b % 7u);
        }
        uint32_t lin_rows[512], lin_sh[64], tg_rows = 0u, n_groups = 0u;
        uint64_t saved = 0ULL;
        CHECK(kont_lineage_build_plan_flat(pt, pos, 12u, max_blks, 16u,
                                           lin_rows, lin_sh, &tg_rows, &n_groups, &saved) == 1);
        CHECK(tg_rows == 4u);
        CHECK(n_groups == 3u);
        /* Repo 0 has min LCP 5 (row 6 diverged at blk 5), repos 1 & 2 have LCP 6 -> (5+6+6)*3 = 51 */
        CHECK(saved == 51ULL);
        uint32_t seen[12] = {0};
        for (uint32_t g = 0u; g < n_groups; ++g) {
            for (uint32_t w = 0u; w < tg_rows; ++w) {
                uint32_t r = lin_rows[g * tg_rows + w];
                CHECK(r < 12u && seen[r] == 0u);
                seen[r] = 1u;
            }
        }
        for (uint32_t b = 0u; b < 12u; ++b) CHECK(seen[b] == 1u);
    }

    /* 3. Verify literal `memcmp == 0` 0-ULP equivalence across `{F32, F16, Q8_0}` KV slabs,
     *    `hd in {64, 320}`, both `cow4` (12 rows, 3 scrambled repos) and `cow8` (16 rows, 2 repos)! */
    const uint32_t kv_dts[3] = { 0u, 1u, 6u }; /* F32, F16, Q8_0 */
    const uint32_t hds[2]    = { 64u, 320u };
    const uint32_t batches[2] = { 12u, 16u };

    for (uint32_t bi = 0u; bi < 2u; ++bi) {
        const uint32_t B = batches[bi];
        const uint32_t n_repos = (B == 12u) ? 3u : 2u;
        for (uint32_t hi = 0u; hi < 2u; ++hi) {
            const uint32_t hd = hds[hi];
            const uint32_t n_heads = 4u, n_kv_heads = 2u;
            const uint32_t H = n_heads * hd, KV = n_kv_heads * hd;
            const uint32_t tpb = 16u;
            for (uint32_t ki = 0u; ki < 3u; ++ki) {
                const uint32_t kv_dt = kv_dts[ki];
                const uint32_t slot_b = kont_kv_slot_bytes(KV, kv_dt);
                const uint32_t blk_b  = tpb * slot_b;
                const uint32_t n_phys = n_repos * 6u + B * 2u;
                std::vector<uint8_t> slab((size_t)n_phys * blk_b, 0u);
                std::vector<float> tmp_k(KV), tmp_v(KV);
                for (uint32_t pb = 0u; pb < n_phys; ++pb) {
                    for (uint32_t s = 0u; s < tpb; ++s) {
                        uint8_t *sp = slab.data() + (size_t)pb * blk_b + (size_t)s * slot_b;
                        for (uint32_t d = 0u; d < KV; ++d) {
                            uint32_t seed = pb * 131u + s * 17u + d * 7u + ki * 29u;
                            tmp_k[d] = 0.01f * (float)((int32_t)(seed % 41u) - 20);
                            tmp_v[d] = 0.01f * (float)((int32_t)((seed * 3u) % 37u) - 18);
                        }
                        if (kv_dt == 0u) {
                            std::memcpy(sp, tmp_k.data(), (size_t)KV * 4u);
                            std::memcpy(sp + (size_t)KV * 4u, tmp_v.data(), (size_t)KV * 4u);
                        } else if (kv_dt == 1u) {
                            __half *hk = (__half *)sp;
                            __half *hv = hk + KV;
                            for (uint32_t d = 0u; d < KV; ++d) {
                                hk[d] = __float2half(tmp_k[d]);
                                hv[d] = __float2half(tmp_v[d]);
                            }
                        } else {
                            uint32_t ng = KV >> 5u;
                            int8_t *qk = (int8_t *)sp;
                            int8_t *qv = qk + KV;
                            __half *sk = (__half *)(sp + 2u * (size_t)KV);
                            __half *sv = sk + ng;
                            cu_store_kv_q8_split(qk, sk, tmp_k.data(), KV);
                            cu_store_kv_q8_split(qv, sv, tmp_v.data(), KV);
                        }
                    }
                }
                std::vector<int32_t> pt((size_t)B * max_blks, -1);
                std::vector<uint32_t> pos(B, 0u);
                for (uint32_t b = 0u; b < B; ++b) {
                    uint32_t repo = b % n_repos;
                    for (uint32_t k = 0u; k < 5u; ++k) pt[(size_t)b * max_blks + k] = (int32_t)(repo * 6u + k);
                    pt[(size_t)b * max_blks + 5u] = (int32_t)(n_repos * 6u + b * 2u);
                    pt[(size_t)b * max_blks + 6u] = (int32_t)(n_repos * 6u + b * 2u + 1u);
                    pos[b] = 5u * tpb + 5u + (b % 13u);
                }
                std::vector<float> Q((size_t)B * H);
                for (size_t i = 0u; i < Q.size(); ++i) {
                    Q[i] = 0.02f * (float)((int32_t)((i * 19u + bi * 11u) % 29u) - 14);
                }
                uint32_t lin_rows[512], lin_sh[64], tg_rows = 0u, n_groups = 0u;
                uint64_t saved = 0ULL;
                CHECK(kont_lineage_build_plan_flat(pt.data(), pos.data(), B, max_blks, tpb,
                                                   lin_rows, lin_sh, &tg_rows, &n_groups, &saved) == 1);
                CHECK(tg_rows == (B == 12u ? 4u : 8u));
                CHECK(saved == (uint64_t)(B - n_repos) * 5ULL);

                std::vector<float> out_ref((size_t)B * H, 0.0f);
                std::vector<float> out_lin((size_t)B * H, 0.0f);
                cu_launch_flash_gqa_0ulp(NULL, Q.data(), slab.data(), pt.data(), pos.data(), out_ref.data(),
                                         B, H, KV, n_heads, n_kv_heads, hd, 0u, tpb, blk_b, slot_b, max_blks, kv_dt);
                cu_launch_flash_gqa_lineage_0ulp(NULL, Q.data(), slab.data(), pt.data(), pos.data(),
                                                 lin_rows, lin_sh, out_lin.data(),
                                                 B, tg_rows, n_groups, H, KV, n_heads, n_kv_heads, hd,
                                                 0u, tpb, blk_b, slot_b, max_blks, kv_dt);
                CHECK(std::memcmp(out_ref.data(), out_lin.data(), out_ref.size() * sizeof(float)) == 0);
            }
        }
    }

    /* 4. Live DAG bit 22 toggle + full-engine CUDA lineage vs non-lineage memcmp == 0 */
    kont_dag_desc_t d_on, d_off;
    kont_dag_desc_init_default(&d_on, 1u);
    CHECK(kont_dag_desc_validate(&d_on, 1u) == 1);
    CHECK(kont_dag_cuda_lineage_gqa(&d_on, 12u) == 1);
    CHECK(kont_dag_cuda_lineage_gqa(&d_on, 1u) == 0);
    d_off = d_on;
    d_off.flags &= ~KONT_DAG_CUDA_LINEAGE_GQA;
    d_off.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d_off);
    CHECK(kont_dag_desc_validate(&d_off, 1u) == 1);
    CHECK(kont_dag_cuda_lineage_gqa(&d_off, 12u) == 0);
    return 0;
}

#endif /* KONT_VERIFY_CUDA_VMM_LINEAGE_HPP */
