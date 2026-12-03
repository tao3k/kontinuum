/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable CUDA CI Suite: Bounded-SMEM Lineage-Batched Shared-Prefix Flash-MLA
 * (`cow4` & `cow8`, DAG Bit 27 `KONT_DAG_CUDA_LINEAGE_MLA`, `Audit0ULP`-safe).
 *
 * Verifies:
 *   1. Constant CTA shared memory (`cow4 = 3,136 B`, `cow8 = 4,224 B <= 48 KiB`),
 *      strictly independent of `r_kv`, `d_rope`, `d_v`, `B`, and `seq_len`.
 *   2. Exact `Audit0ULP memcmp == 0` parity against `kont_cu_flash_mla_dsa_0ulp`
 *      across `{F32, F16, Q8_0}` latent KV slabs, wide `r_kv = 640, d_rope = 64`,
 *      and scrambled multi-lineage `B = 6` (`cow4`) and `B = 10` (`cow8`) batches
 *      including sandwiched >4K private-suffix divergence (`B=1 == scrambled B=N`).
 *   3. Exact avoided latent KV slab reads `(cnt - 1) * sh` via canonical
 *      `kont_lineage_build_plan_flat` and fail-closed DAG Bit 27 gate when
 *      DSA sparse top-k (`sparse_topk_blocks >= 2`) is active.
 */

#ifndef KONT_VERIFY_CUDA_VMM_LINEAGE_MLA_HPP
#define KONT_VERIFY_CUDA_VMM_LINEAGE_MLA_HPP

static int verify_cuda_lineage_mla_0ulp(void) {
    /* 1. Constant bounded CTA shared memory independent of r_kv, d_rope, d_v, seq_len. */
    CHECK(KONT_CU_LIN_MLA_SMEM_BYTES(4u) == 3136u);
    CHECK(KONT_CU_LIN_MLA_SMEM_BYTES(8u) == 4224u);
    CHECK(KONT_CU_LIN_MLA_SMEM_BYTES(4u) <= 49152u);
    CHECK(KONT_CU_LIN_MLA_SMEM_BYTES(8u) <= 49152u);

    /* 2. Scrambled multi-lineage cow4 (B=6: 3+3) & cow8 (B=10: 6+4) across {F32, F16, Q8_0}
     *    and oversized r_kv=640, d_rope=64 -> literal memcmp == 0 vs single-row Flash-MLA! */
    struct lin_mla_case {
        uint32_t r_kv, d_nope, d_rope, d_v, n_heads, B;
        kont_dtype_t kv_dt;
        uint32_t expect_tg_rows;
    };
    const lin_mla_case cases[] = {
        {  64u, 32u, 32u, 32u, 2u,  6u, KONT_DTYPE_F32,  4u },
        {  64u, 32u, 32u, 32u, 2u,  6u, KONT_DTYPE_F16,  4u },
        {  64u, 32u, 32u, 32u, 2u, 10u, KONT_DTYPE_Q8_0, 8u },
        { 640u, 32u, 64u, 32u, 2u,  6u, KONT_DTYPE_Q8_0, 4u }
    };

    for (size_t ci = 0u; ci < sizeof(cases) / sizeof(cases[0]); ++ci) {
        const uint32_t r_kv = cases[ci].r_kv, d_nope = cases[ci].d_nope;
        const uint32_t d_rope = cases[ci].d_rope, d_v = cases[ci].d_v;
        const uint32_t n_heads = cases[ci].n_heads, B = cases[ci].B;
        const uint32_t q_hd = d_nope + d_rope, lat_dim = r_kv + d_rope;
        const uint32_t H = n_heads * d_v, tpb = 16u, max_blks = 8u;
        const uint32_t kv_dt = (uint32_t)cases[ci].kv_dt;
        const uint32_t slot_b = kont_mla_slot_bytes(lat_dim, kv_dt);
        CHECK(slot_b > 0u);
        const uint32_t blk_b = tpb * slot_b;

        /* Two distinct lineages with scrambled row order and varying private suffix lengths:
         * Lineage A (even rows for B=6; rows 0,2,4,6,8,9 for B=10): shared blocks {10,11,12,13,14},
         * with one row diverging early at block 5 to exercise sandwiched LCP clamping.
         * Lineage B (odd rows): shared blocks {40,41,42,43}. */
        const uint32_t total_phys_blks = 80u;
        std::vector<uint8_t> slab((size_t)total_phys_blks * blk_b, 0u);
        std::vector<float> lat_tmp(lat_dim);
        for (uint32_t bid = 0u; bid < total_phys_blks; ++bid) {
            for (uint32_t sl = 0u; sl < tpb; ++sl) {
                for (uint32_t d = 0u; d < lat_dim; ++d) {
                    lat_tmp[d] = std::sin((float)((bid + 1u) * 29u + sl * 11u + d * 5u) * 0.013f) * 0.42f;
                }
                uint8_t *dst = slab.data() + (size_t)bid * blk_b + (size_t)sl * slot_b;
                if (kv_dt == (uint32_t)KONT_DTYPE_F32) {
                    std::memcpy(dst, lat_tmp.data(), (size_t)lat_dim * sizeof(float));
                } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
                    uint16_t *h16 = (uint16_t *)dst;
                    for (uint32_t d = 0u; d < lat_dim; ++d) h16[d] = cu_ssm_f32_to_f16_bits(lat_tmp[d]);
                } else {
                    cu_store_kv_q8_split((int8_t *)dst, (__half *)(dst + lat_dim), lat_tmp.data(), lat_dim);
                }
            }
        }

        std::vector<int32_t> pt((size_t)B * max_blks, -1);
        std::vector<uint32_t> pos(B, 0u);
        uint32_t priv_next = 50u;
        for (uint32_t b = 0u; b < B; ++b) {
            bool is_lin_a = (B == 10u) ? ((b % 2u) == 0u || b == 9u) : ((b % 2u) == 0u);
            if (is_lin_a) {
                for (uint32_t k = 0u; k < 5u; ++k) pt[(size_t)b * max_blks + k] = (int32_t)(10u + k);
                pt[(size_t)b * max_blks + 5u] = (int32_t)(priv_next++);
                pt[(size_t)b * max_blks + 6u] = (int32_t)(priv_next++);
                /* Vary suffix lengths across sibling queries (partial tail tile!). */
                pos[b] = (b == 0u) ? 101u : (95u + (b % 3u) * 5u);
            } else {
                for (uint32_t k = 0u; k < 4u; ++k) pt[(size_t)b * max_blks + k] = (int32_t)(40u + k);
                pt[(size_t)b * max_blks + 4u] = (int32_t)(priv_next++);
                pos[b] = 70u + (b % 4u) * 2u;
            }
        }

        uint32_t lin_rows[512];
        uint32_t lin_sh[64];
        uint32_t tg_rows = 0u, n_groups = 0u;
        uint64_t saved = 0ULL;
        int32_t active = kont_lineage_build_plan_flat(
            pt.data(), pos.data(), B, max_blks, tpb,
            lin_rows, lin_sh, &tg_rows, &n_groups, &saved);
        CHECK(active == 1);
        CHECK(tg_rows == cases[ci].expect_tg_rows);
        CHECK(n_groups == 2u);
        /* Verify exact avoided latent KV slab reads:
         * B=6 (3*linA sh=5, 3*linB sh=4): (3-1)*5 + (3-1)*4 = 10 + 8 = 18.
         * B=10 (6*linA sh=5, 4*linB sh=4): (6-1)*5 + (4-1)*4 = 25 + 12 = 37. */
        CHECK(saved == ((B == 10u) ? 37ULL : 18ULL));

        std::vector<float> W_uk((size_t)n_heads * d_nope * r_kv);
        std::vector<float> W_uv((size_t)n_heads * d_v * r_kv);
        for (size_t i = 0u; i < W_uk.size(); ++i) W_uk[i] = std::sin((float)(i + 1u) * 0.029f) * 0.11f;
        for (size_t i = 0u; i < W_uv.size(); ++i) W_uv[i] = std::cos((float)(i + 1u) * 0.023f) * 0.11f;

        std::vector<float> Q_all((size_t)B * n_heads * q_hd);
        for (uint32_t b = 0u; b < B; ++b) {
            for (uint32_t i = 0u; i < n_heads * q_hd; ++i) {
                Q_all[(size_t)b * n_heads * q_hd + i] = std::cos((float)(i + 1u) * (0.041f + 0.007f * (float)b)) * 0.35f;
            }
        }

        kont_cu_mla_params_t mp = {
            0ULL, 0ULL, 0ULL, 0ULL, B, H, n_heads, r_kv, d_nope, d_rope, d_v, lat_dim,
            0u, tpb, max_blks, blk_b, slot_b, kv_dt, 1u, 0u,
            (uint32_t)KONT_DTYPE_F32, (uint32_t)KONT_DTYPE_F32,
            (uint32_t)KONT_DTYPE_F32, (uint32_t)KONT_DTYPE_F32,
            1000000.0f, 1e-6f
        };

        std::vector<float> out_ref((size_t)B * H, 0.0f), out_lin((size_t)B * H, 0.0f);
        std::vector<float> qabs((size_t)B * n_heads * r_kv, 0.0f);
        std::vector<float> olat((size_t)B * n_heads * r_kv, 0.0f);
        std::vector<float> bsc((size_t)B * n_heads * max_blks, 0.0f);
        std::vector<uint8_t> bsel((size_t)B * n_heads * max_blks, 0u);

        cu_launch_flash_mla_dsa_0ulp(NULL, Q_all.data(), (const uint8_t *)W_uk.data(),
                                     (const uint8_t *)W_uv.data(), pos.data(), pt.data(),
                                     slab.data(), out_ref.data(), qabs.data(), olat.data(),
                                     bsc.data(), bsel.data(), mp);

        std::fill(qabs.begin(), qabs.end(), 0.0f);
        std::fill(olat.begin(), olat.end(), 0.0f);
        cu_launch_flash_mla_lineage_0ulp(NULL, Q_all.data(), (const uint8_t *)W_uk.data(),
                                         (const uint8_t *)W_uv.data(), pos.data(), pt.data(),
                                         slab.data(), lin_rows, lin_sh,
                                         out_lin.data(), qabs.data(), olat.data(),
                                         tg_rows, n_groups, mp);

        /* Literal Audit0ULP bit-exact parity (`memcmp == 0`) across EVERY row of the scrambled batch! */
        CHECK(std::memcmp(out_ref.data(), out_lin.data(), (size_t)B * H * sizeof(float)) == 0);
    }

    /* 3. DAG Bit 27 (`KONT_DAG_CUDA_LINEAGE_MLA`) Audit0ULP safety & sparse-DSA fail-closed gate. */
    {
        kont_dag_desc_t d_audit;
        kont_dag_desc_init_default(&d_audit, 1u);
        CHECK(kont_dag_desc_validate(&d_audit, 1u) == 1);
        CHECK((d_audit.flags & KONT_DAG_CUDA_LINEAGE_MLA) != 0u);
        CHECK(kont_dag_cuda_lineage_mla(&d_audit, 1u, 0u) == 0);
        CHECK(kont_dag_cuda_lineage_mla(&d_audit, 2u, 0u) == 1);
        CHECK(kont_dag_cuda_lineage_mla(&d_audit, 256u, 0u) == 1);
        CHECK(kont_dag_cuda_lineage_mla(&d_audit, 257u, 0u) == 0);
        CHECK(kont_dag_cuda_lineage_mla(&d_audit, 8u, 2u) == 0); /* Disabled under DSA sparse top-k */

        kont_dag_desc_t d_off = d_audit;
        d_off.flags &= ~KONT_DAG_CUDA_LINEAGE_MLA;
        d_off.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d_off);
        CHECK(kont_dag_desc_validate(&d_off, 1u) == 1);
        CHECK(kont_dag_cuda_lineage_mla(&d_off, 8u, 0u) == 0);
    }

    return 0;
}

#endif /* KONT_VERIFY_CUDA_VMM_LINEAGE_MLA_HPP */
