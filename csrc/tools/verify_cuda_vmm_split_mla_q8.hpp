/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable CUDA CI Suite: Split-8 Bounded-SMEM Flash-MLA (DAG Bit 25,
 * `Audit0ULP`-safe, `{F32, F16, Q8_0}` latent KV, oversized `r_kv=512, d_rope=64`)
 * and FastCommodity Split-SoA `Q8_0` Gated DeltaNet State (DAG Bit 26,
 * `17/64` byte footprint = 3.76x BW reduction, fail-closed under `Audit0ULP`).
 */

#ifndef KONT_VERIFY_CUDA_VMM_SPLIT_MLA_Q8_HPP
#define KONT_VERIFY_CUDA_VMM_SPLIT_MLA_Q8_HPP

static int verify_cuda_splitk_mla_and_q8_gdn_0ulp(void) {
    /* 1. Constant CTA shared-memory ceiling independent of r_kv, d_rope, d_v, B, seq_len. */
    CHECK(KONT_CU_SPLITK_MLA_SMEM_BYTES == 2320u);
    CHECK(KONT_CU_SPLITK_MLA_SMEM_BYTES <= 49152u);

    /* 2. Direct Split-8 Flash-MLA vs single-pass Flash-MLA parity across {F32, F16, Q8_0}
     *    and oversized r_kv=512, d_rope=64 (beyond BD=32 tile width), plus B=1==4==13 memcmp==0. */
    struct mla_case { uint32_t r_kv, d_nope, d_rope, d_v, n_heads, kv_len; kont_dtype_t kv_dt; };
    const mla_case cases[] = {
        {  64u, 32u, 32u, 32u, 2u,  96u, KONT_DTYPE_F32  },
        {  64u, 32u, 32u, 32u, 2u,  96u, KONT_DTYPE_F16  },
        {  64u, 32u, 32u, 32u, 2u,  96u, KONT_DTYPE_Q8_0 },
        { 512u, 32u, 64u, 32u, 2u,  80u, KONT_DTYPE_Q8_0 }
    };
    for (size_t ci = 0u; ci < sizeof(cases) / sizeof(cases[0]); ++ci) {
        const uint32_t r_kv = cases[ci].r_kv, d_nope = cases[ci].d_nope;
        const uint32_t d_rope = cases[ci].d_rope, d_v = cases[ci].d_v;
        const uint32_t n_heads = cases[ci].n_heads, kv_len = cases[ci].kv_len;
        const uint32_t q_hd = d_nope + d_rope, lat_dim = r_kv + d_rope;
        const uint32_t H = n_heads * d_v, tpb = 16u;
        const uint32_t max_blks = (kv_len + tpb - 1u) / tpb;
        const uint32_t kv_dt = (uint32_t)cases[ci].kv_dt;
        const uint32_t slot_b = kont_mla_slot_bytes(lat_dim, kv_dt);
        CHECK(slot_b > 0u);
        const uint32_t blk_b  = tpb * slot_b;

        std::vector<float> W_uk((size_t)n_heads * d_nope * r_kv);
        std::vector<float> W_uv((size_t)n_heads * d_v * r_kv);
        for (size_t i = 0u; i < W_uk.size(); ++i) W_uk[i] = std::sin((float)(i + 1u) * 0.031f) * 0.12f;
        for (size_t i = 0u; i < W_uv.size(); ++i) W_uv[i] = std::cos((float)(i + 1u) * 0.027f) * 0.12f;

        const uint32_t B_max = 13u;
        std::vector<uint8_t> slab((size_t)max_blks * blk_b, 0u);
        std::vector<float> lat_tmp(lat_dim);
        for (uint32_t t = 0u; t < kv_len; ++t) {
            for (uint32_t d = 0u; d < lat_dim; ++d) {
                lat_tmp[d] = std::sin((float)((t + 1u) * 13u + d * 7u) * 0.017f) * 0.45f;
            }
            uint8_t *dst = slab.data() + (size_t)(t / tpb) * blk_b + (size_t)(t % tpb) * slot_b;
            if (kv_dt == (uint32_t)KONT_DTYPE_F32) {
                std::memcpy(dst, lat_tmp.data(), (size_t)lat_dim * sizeof(float));
            } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
                uint16_t *h16 = (uint16_t *)dst;
                for (uint32_t d = 0u; d < lat_dim; ++d) h16[d] = cu_ssm_f32_to_f16_bits(lat_tmp[d]);
            } else {
                cu_store_kv_q8_split((int8_t *)dst, (__half *)(dst + lat_dim), lat_tmp.data(), lat_dim);
            }
        }

        std::vector<float> Q_all((size_t)B_max * n_heads * q_hd);
        for (uint32_t b = 0u; b < B_max; ++b) {
            for (uint32_t i = 0u; i < n_heads * q_hd; ++i) {
                float phase = (b == 0u) ? 0.053f : (0.053f + (float)b * 0.011f);
                Q_all[(size_t)b * n_heads * q_hd + i] = std::cos((float)(i + 1u) * phase) * 0.4f;
            }
        }
        std::vector<uint32_t> pos_all(B_max, kv_len - 1u);
        std::vector<int32_t> pt_all((size_t)B_max * max_blks, 0);
        for (uint32_t b = 0u; b < B_max; ++b) {
            for (uint32_t k = 0u; k < max_blks; ++k) pt_all[(size_t)b * max_blks + k] = (int32_t)k;
        }

        auto run_one = [&](uint32_t B, bool split8, std::vector<float> &out) {
            out.assign((size_t)B * H, 0.0f);
            std::vector<float> qabs((size_t)B * n_heads * r_kv, 0.0f);
            std::vector<float> olat((size_t)B * n_heads * r_kv, 0.0f);
            std::vector<float> bsc((size_t)B * n_heads * max_blks, 0.0f);
            std::vector<uint8_t> bsel((size_t)B * n_heads * max_blks, 0u);
            std::vector<float> spO((size_t)B * n_heads * KONT_CU_MLA_SPLITS * r_kv, 0.0f);
            std::vector<float> spMS((size_t)B * n_heads * KONT_CU_MLA_SPLITS * 2u, 0.0f);
            kont_cu_mla_params_t mp = {
                0ULL, 0ULL, 0ULL, 0ULL, B, H, n_heads, r_kv, d_nope, d_rope, d_v, lat_dim,
                0u, tpb, max_blks, blk_b, slot_b, kv_dt, 1u, 0u,
                (uint32_t)KONT_DTYPE_F32, (uint32_t)KONT_DTYPE_F32,
                (uint32_t)KONT_DTYPE_F32, (uint32_t)KONT_DTYPE_F32,
                1000000.0f, 1e-6f
            };
            if (split8) {
                cu_launch_flash_mla_split8_0ulp(NULL, Q_all.data(), (const uint8_t *)W_uk.data(),
                                                (const uint8_t *)W_uv.data(), pos_all.data(), pt_all.data(),
                                                slab.data(), out.data(), qabs.data(), olat.data(),
                                                spO.data(), spMS.data(), mp);
            } else {
                cu_launch_flash_mla_dsa_0ulp(NULL, Q_all.data(), (const uint8_t *)W_uk.data(),
                                             (const uint8_t *)W_uv.data(), pos_all.data(), pt_all.data(),
                                             slab.data(), out.data(), qabs.data(), olat.data(),
                                             bsc.data(), bsel.data(), mp);
            }
        };

        std::vector<float> ref_b1, sp_b1, sp_b4, sp_b13;
        run_one(1u, false, ref_b1);
        run_one(1u, true,  sp_b1);
        run_one(4u, true,  sp_b4);
        run_one(13u, true, sp_b13);
        float max_diff = 0.0f;
        for (uint32_t i = 0u; i < H; ++i) {
            max_diff = std::fmax(max_diff, std::fabs(ref_b1[i] - sp_b1[i]));
        }
        CHECK(max_diff < 2e-5f);
        CHECK(std::memcmp(sp_b1.data(), sp_b4.data(),  (size_t)H * sizeof(float)) == 0);
        CHECK(std::memcmp(sp_b1.data(), sp_b13.data(), (size_t)H * sizeof(float)) == 0);
    }

    /* 3. FastCommodity Split-SoA Q8_0 GDN State (`state_f16 == KONT_CU_SSM_STATE_Q8`):
     *    3.76x byte compression (17/64 of FP32), bounded accuracy vs FP32, B=1==4==13 memcmp==0. */
    {
        const uint32_t n_h = 2u, d_k = 32u, d_v = 32u, d_c = 4u, tpb = 4u, max_blks = 4u;
        const uint32_t D_k = n_h * d_k, D_v = n_h * d_v, D_qkv = 2u * D_k + D_v;
        const size_t conv_e = (size_t)(d_c - 1u) * D_qkv;
        const size_t head_e = (size_t)d_k * d_v;
        CHECK(cu_ssm_q8_head_bytes(head_e) * 64u == (head_e * sizeof(float)) * 17u);
        const uint32_t blk_b = (uint32_t)((conv_e + (size_t)n_h * head_e) * sizeof(float));

        const uint32_t B_max = 13u;
        std::vector<float> qkv_in((size_t)B_max * D_qkv);
        std::vector<float> conv_w((size_t)D_qkv * d_c, 0.25f);
        std::vector<float> z_all((size_t)B_max * D_v);
        std::vector<float> a_all((size_t)B_max * n_h, 0.35f);
        std::vector<float> b_all((size_t)B_max * n_h, 0.25f);
        std::vector<float> norm_w(d_v, 1.0f);
        for (size_t i = 0u; i < qkv_in.size(); ++i) qkv_in[i] = std::sin((float)(i + 1u) * 0.043f) * 0.6f;
        for (size_t i = 0u; i < z_all.size(); ++i)  z_all[i]  = std::cos((float)(i + 1u) * 0.037f) * 0.5f;

        auto run_gdn_steps = [&](uint32_t B, uint32_t state_mode, std::vector<float> &out_final) {
            std::vector<uint8_t> slab((size_t)B * max_blks * blk_b, 0u);
            std::vector<int32_t> pt((size_t)B * max_blks, 0);
            for (uint32_t b = 0u; b < B; ++b)
                for (uint32_t k = 0u; k < max_blks; ++k)
                    pt[(size_t)b * max_blks + k] = (int32_t)(b * max_blks + k);
            std::vector<uint32_t> coff(B + 1u), crows(B);
            for (uint32_t b = 0u; b < B; ++b) { coff[b] = b; crows[b] = b; }
            coff[B] = B;
            std::vector<float> qkv_act((size_t)B * D_qkv, 0.0f);
            std::vector<float> conv_wbuf((size_t)B * D_qkv * (d_c - 1u), 0.0f);
            std::vector<float> S_w((size_t)B * n_h * head_e, 0.0f);
            std::vector<float> qn_w((size_t)B * n_h * d_k, 0.0f);
            std::vector<float> kn_w((size_t)B * n_h * d_k, 0.0f);
            std::vector<float> ro_w((size_t)B * n_h * d_v, 0.0f);
            out_final.assign((size_t)B * D_v, 0.0f);
            for (uint32_t pos = 0u; pos < 6u; ++pos) {
                std::vector<uint32_t> positions(B, pos);
                kont_cu_ssm_params_t sp = {
                    B, n_h, d_k, d_v, d_c, D_qkv, tpb, max_blks, blk_b,
                    0u, 0u, 0ULL, 1e-6f, state_mode
                };
                cu_launch_ssm_layer_0ulp(NULL, qkv_in.data(), conv_w.data(), qkv_act.data(),
                                         z_all.data(), a_all.data(), b_all.data(), NULL, norm_w.data(),
                                         out_final.data(), slab.data(), NULL,
                                         conv_wbuf.data(), S_w.data(), qn_w.data(), kn_w.data(), ro_w.data(),
                                         pt.data(), positions.data(), coff.data(), crows.data(), sp);
            }
        };

        std::vector<float> o_f32_b1, o_q8_b1, o_q8_b4, o_q8_b13;
        run_gdn_steps(1u,  KONT_CU_SSM_STATE_F32, o_f32_b1);
        run_gdn_steps(1u,  KONT_CU_SSM_STATE_Q8,  o_q8_b1);
        run_gdn_steps(4u,  KONT_CU_SSM_STATE_Q8,  o_q8_b4);
        run_gdn_steps(13u, KONT_CU_SSM_STATE_Q8,  o_q8_b13);
        float max_q8_diff = 0.0f;
        for (uint32_t i = 0u; i < D_v; ++i) {
            max_q8_diff = std::fmax(max_q8_diff, std::fabs(o_f32_b1[i] - o_q8_b1[i]));
        }
        CHECK(max_q8_diff < 0.05f);
        CHECK(std::memcmp(o_q8_b1.data(), o_q8_b4.data(),  (size_t)D_v * sizeof(float)) == 0);
        CHECK(std::memcmp(o_q8_b1.data(), o_q8_b13.data(), (size_t)D_v * sizeof(float)) == 0);
    }

    /* 4. Scheme DAG Bits 25 (Audit0ULP-safe Split-8 MLA) & 26 (FastCommodity-only Q8_0 GDN). */
    {
        kont_dag_desc_t d_audit;
        kont_dag_desc_init_default(&d_audit, 1u);
        CHECK(kont_dag_desc_validate(&d_audit, 1u) == 1);
        CHECK(kont_dag_cuda_splitk_mla(&d_audit, 62u, 0u) == 0);
        CHECK(kont_dag_cuda_splitk_mla(&d_audit, 63u, 0u) == 1);
        CHECK(kont_dag_cuda_splitk_mla(&d_audit, 96u, 4u) == 0); /* Disabled when DSA sparse top-k is active */
        CHECK(kont_dag_cuda_gdn_state_q8_allowed(&d_audit, 1) == 0);
        CHECK(kont_dag_cuda_gdn_state_q8_allowed(&d_audit, 0) == 0);

        kont_dag_desc_t d_bad = d_audit;
        d_bad.flags |= KONT_DAG_CUDA_GDN_STATE_Q8;
        d_bad.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d_bad);
        CHECK(kont_dag_desc_validate(&d_bad, 1u) == 0); /* Audit0ULP strictly rejects bit 26 */
        CHECK(kont_dag_cuda_gdn_state_q8_allowed(&d_bad, 0) == 0);

        kont_dag_desc_t d_fast;
        kont_dag_desc_init_default(&d_fast, 0u);
        d_fast.flags |= KONT_DAG_CUDA_GDN_STATE_Q8;
        d_fast.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d_fast);
        CHECK(kont_dag_desc_validate(&d_fast, 0u) == 1);
        CHECK(kont_dag_cuda_gdn_state_q8_allowed(&d_fast, 0) == 1);
        CHECK(kont_dag_cuda_gdn_state_q8_allowed(&d_fast, 1) == 0);
    }

    return 0;
}

#endif /* KONT_VERIFY_CUDA_VMM_SPLIT_MLA_Q8_HPP */
