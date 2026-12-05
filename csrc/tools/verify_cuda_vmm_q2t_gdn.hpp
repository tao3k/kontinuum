/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CUDA VMM CI Suite for Split-SoA 2-Bit Ternary `Q2T` (0-ULP `Audit0ULP`),
 * FastCommodity FP16 Gated DeltaNet State (`state_f16`, 2x HBM BW), and
 * Fail-Closed Compute DAG Bits 20 & 21 (`Kontinuum.Runtime.SmpTokenizerAndCudaQ2tGdn`).
 */

#ifndef KONT_VERIFY_CUDA_VMM_Q2T_GDN_HPP
#define KONT_VERIFY_CUDA_VMM_Q2T_GDN_HPP

static int verify_cuda_q2t_and_gdn_state_f16_0ulp(void) {
    /* 1. Exhaustive 0x6400 IEEE-754 FP16 magic unpack check for all q in {0, 1, 2}. */
    CHECK(cu_q2t_code_to_f32_magic(0u) == -1.0f);
    CHECK(cu_q2t_code_to_f32_magic(1u) ==  0.0f);
    CHECK(cu_q2t_code_to_f32_magic(2u) ==  1.0f);

    /* 2. Exhaustive 256/256 PTQ1_0 -> Q2T repack bijection across all 128-weight layouts
     *    and 0-ULP batch invariance B=1 == B=4 == B=13 across K in {128, 256, 512}, N in {37, 128}. */
    static const uint32_t k_Ks[3] = { 128u, 256u, 512u };
    static const uint32_t k_Ns[2] = { 37u, 128u };
    for (int ki = 0; ki < 3; ++ki) {
        const uint32_t K = k_Ks[ki];
        const uint32_t nb = K / 128u;
        for (int ni = 0; ni < 2; ++ni) {
            const uint32_t N = k_Ns[ni];
            const uint32_t total_blks = N * nb;
            std::vector<uint8_t> ptq((size_t)total_blks * 28u, 0u);
            for (uint32_t b = 0u; b < total_blks; ++b) {
                uint8_t *bp = ptq.data() + (size_t)b * 28u;
                for (uint32_t j = 0u; j < 26u; ++j) {
                    bp[j] = (uint8_t)((b * 37u + j * 13u + ki * 7u + ni * 3u) & 0xFFu);
                }
                /* Deterministic positive FP16 scales in [0.125, 1.5]. */
                uint16_t hsc = (uint16_t)(0x3800u + ((b * 17u) & 0x03FFu));
                bp[26] = (uint8_t)(hsc & 0xFFu);
                bp[27] = (uint8_t)(hsc >> 8u);
            }

            /* Repack in two chunks to verify blk_offset & chunk_blks streaming equivalence. */
            const size_t q2t_u32_words = (size_t)total_blks * 8u + ((size_t)total_blks * 2u + 3u) / 4u;
            std::vector<uint32_t> q2t(q2t_u32_words, 0u);
            uint32_t half_blks = total_blks / 2u;
            cu_launch_ptq1_to_q2t_repack(NULL, ptq.data(), q2t.data(), total_blks, 0u, half_blks);
            cu_launch_ptq1_to_q2t_repack(NULL, ptq.data() + (size_t)half_blks * 28u, q2t.data(),
                                         total_blks, half_blks, total_blks - half_blks);

            /* Verify literal element-by-element bijection vs canonical C11 PTQ1_0 dequantizer. */
            std::vector<float> deq_ref(128u, 0.0f);
            const uint8_t *q2t_scales = (const uint8_t *)(q2t.data() + (size_t)total_blks * 8u);
            for (uint32_t b = 0u; b < total_blks; ++b) {
                kont_dequant_ptq1_0_row(ptq.data() + (size_t)b * 28u, deq_ref.data(), 128u);
                float d_q2t = cu_f16_le_to_f32(q2t_scales[(size_t)b * 2u], q2t_scales[(size_t)b * 2u + 1u]);
                for (uint32_t e = 0u; e < 128u; ++e) {
                    uint32_t w = q2t[(size_t)b * 8u + (e >> 4u)];
                    uint32_t q = (w >> ((e & 15u) * 2u)) & 3u;
                    CHECK(q <= 2u);
                    float v_q2t = cu_q2t_code_to_f32_magic(q) * d_q2t;
                    CHECK(std::fabs(v_q2t - deq_ref[e]) <= 1e-6f);
                }
            }

            /* Verify B=1 == B=4 == B=13 literal memcmp == 0 AND parity vs PTQ1_0 alg-collapse. */
            const uint32_t Bmax = 13u;
            std::vector<float> A((size_t)Bmax * K, 0.0f);
            for (uint32_t b = 0u; b < Bmax; ++b) {
                for (uint32_t k = 0u; k < K; ++k) {
                    A[(size_t)b * K + k] = 0.25f * std::sin((float)(b * 19u + k * 7u + 1u) * 0.031f);
                }
            }
            std::vector<float> C1(N, 0.0f), C4((size_t)4u * N, 0.0f), C13((size_t)Bmax * N, 0.0f);
            std::vector<float> C_alg((size_t)Bmax * N, 0.0f);
            cu_launch_gemm_q2t_0ulp(NULL, A.data(), q2t.data(), C1.data(), 1u, N, K);
            cu_launch_gemm_q2t_0ulp(NULL, A.data(), q2t.data(), C4.data(), 4u, N, K);
            cu_launch_gemm_q2t_0ulp(NULL, A.data(), q2t.data(), C13.data(), Bmax, N, K);
            cu_launch_gemm_ptq1_alg_0ulp(NULL, A.data(), ptq.data(), C_alg.data(), Bmax, N, K);

            CHECK(std::memcmp(C1.data(), C4.data(), (size_t)N * sizeof(float)) == 0);
            CHECK(std::memcmp(C1.data(), C13.data(), (size_t)N * sizeof(float)) == 0);
            CHECK(std::memcmp(C4.data(), C13.data(), (size_t)4u * N * sizeof(float)) == 0);
            for (size_t idx = 0u; idx < (size_t)Bmax * N; ++idx) {
                CHECK(std::fabs(C13[idx] - C_alg[idx]) <= 1e-4f);
            }
        }
    }

    /* 3. CUDA FastCommodity FP16 Gated DeltaNet State (`state_f16=1`) vs FP32 (`state_f16=0`):
     *    verifies 2x HBM state footprint halving + multi-step causal chain parity. */
    {
        const uint32_t n_chains = 2u, seq_len = 6u, total_rows = n_chains * seq_len;
        const uint32_t n_h = 2u, d_k = 16u, d_v = 16u, d_c = 4u;
        const uint32_t D_k = n_h * d_k, D_v = n_h * d_v, d_qkv = 2u * D_k + D_v;
        const uint32_t tpb = 4u, max_blks = 4u;
        const size_t conv_elems = (size_t)(d_c - 1u) * d_qkv;
        const size_t state_elems = (size_t)n_h * d_k * d_v;
        const uint32_t blk_bytes = (uint32_t)(((conv_elems + state_elems) * sizeof(float) + 63u) & ~63u);
        const size_t state_bytes_f32 = state_elems * sizeof(float);
        const size_t state_bytes_f16 = state_elems * sizeof(uint16_t);
        CHECK(state_bytes_f16 * 2u == state_bytes_f32);

        std::vector<float> qkv_in((size_t)total_rows * d_qkv), qkv_act0((size_t)total_rows * d_qkv), qkv_act1((size_t)total_rows * d_qkv);
        std::vector<float> conv_w((size_t)d_qkv * d_c, 0.25f);
        std::vector<float> z_in((size_t)total_rows * D_v), a_in((size_t)total_rows * n_h), b_in((size_t)total_rows * n_h);
        std::vector<float> a_bias(n_h, 0.1f), norm_w(d_v, 1.0f);
        for (size_t i = 0u; i < qkv_in.size(); ++i) qkv_in[i] = 0.2f * std::sin((float)(i + 1u) * 0.17f);
        for (size_t i = 0u; i < z_in.size(); ++i)   z_in[i]   = 0.3f * std::cos((float)(i + 1u) * 0.13f);
        for (size_t i = 0u; i < a_in.size(); ++i)   a_in[i]   = 0.15f * std::sin((float)(i + 1u) * 0.23f);
        for (size_t i = 0u; i < b_in.size(); ++i)   b_in[i]   = -0.1f * std::cos((float)(i + 1u) * 0.19f);

        std::vector<uint32_t> pos(total_rows), coff(n_chains + 1u), crows(total_rows);
        std::vector<int32_t> pt((size_t)total_rows * max_blks, 0);
        uint32_t r = 0u;
        for (uint32_t g = 0u; g < n_chains; ++g) {
            coff[g] = r;
            for (uint32_t t = 0u; t < seq_len; ++t) {
                pos[r] = t;
                crows[r] = r;
                for (uint32_t k = 0u; k < max_blks; ++k) pt[(size_t)r * max_blks + k] = (int32_t)(g * max_blks + k);
                r++;
            }
        }
        coff[n_chains] = total_rows;

        std::vector<uint8_t> slab_f32((size_t)n_chains * max_blks * blk_bytes, 0u);
        std::vector<uint8_t> slab_f16((size_t)n_chains * max_blks * blk_bytes, 0xA5u);
        std::vector<float> conv_work((size_t)n_chains * d_qkv * (d_c - 1u), 0.0f);
        std::vector<float> S_work((size_t)n_chains * n_h * d_k * d_v, 0.0f);
        std::vector<float> qn_work((size_t)n_chains * n_h * d_k, 0.0f);
        std::vector<float> kn_work((size_t)n_chains * n_h * d_k, 0.0f);
        std::vector<float> ro_work((size_t)n_chains * n_h * d_v, 0.0f);
        std::vector<float> o_f32((size_t)total_rows * D_v, 0.0f), o_f16((size_t)total_rows * D_v, 0.0f);

        kont_cu_ssm_params_t p32 = {
            n_chains, n_h, d_k, d_v, d_c, d_qkv, tpb, max_blks, blk_bytes,
            0u, 0u, 0ULL, 1e-6f, 0u
        };
        kont_cu_ssm_params_t p16 = p32;
        p16.state_f16 = 1u;

        cu_launch_ssm_layer_0ulp(NULL, qkv_in.data(), conv_w.data(), qkv_act0.data(), z_in.data(),
                                 a_in.data(), b_in.data(), a_bias.data(), norm_w.data(), o_f32.data(),
                                 slab_f32.data(), NULL, conv_work.data(), S_work.data(),
                                 qn_work.data(), kn_work.data(), ro_work.data(),
                                 pt.data(), pos.data(), coff.data(), crows.data(), p32);
        std::fill(conv_work.begin(), conv_work.end(), 0.0f);
        std::fill(S_work.begin(), S_work.end(), 0.0f);
        cu_launch_ssm_layer_0ulp(NULL, qkv_in.data(), conv_w.data(), qkv_act1.data(), z_in.data(),
                                 a_in.data(), b_in.data(), a_bias.data(), norm_w.data(), o_f16.data(),
                                 slab_f16.data(), NULL, conv_work.data(), S_work.data(),
                                 qn_work.data(), kn_work.data(), ro_work.data(),
                                 pt.data(), pos.data(), coff.data(), crows.data(), p16);

        for (size_t i = 0u; i < o_f32.size(); ++i) {
            CHECK(std::fabs(o_f32[i] - o_f16[i]) <= 2e-2f);
        }
        /* Verify upper half of state region in slab_f16 stayed untouched (strict 2x HBM footprint). */
        const size_t f16_end_byte = conv_elems * sizeof(float) + state_bytes_f16;
        const size_t f32_end_byte = conv_elems * sizeof(float) + state_bytes_f32;
        for (size_t b = f16_end_byte; b < f32_end_byte; ++b) {
            CHECK(slab_f16[b] == 0xA5u);
        }
    }

    /* 4. Fail-closed Compute DAG Custody & Bit 20/21 Toggles. */
    {
        kont_dag_desc_t d_audit, d_fast;
        kont_dag_desc_init_default(&d_audit, 1u);
        kont_dag_desc_init_default(&d_fast, 0u);
        CHECK(kont_dag_cuda_ptq1_q2t_allowed(&d_audit, 11u, 128u) == 1);
        CHECK(kont_dag_cuda_ptq1_q2t_allowed(&d_audit, 11u, 96u) == 0);
        CHECK(kont_dag_cuda_gdn_state_f16_allowed(&d_audit, 1) == 0);
        CHECK(kont_dag_cuda_gdn_state_f16_allowed(&d_audit, 0) == 0);

        /* Attempting to set KONT_DAG_CUDA_GDN_STATE_F16 under Audit0ULP MUST fail closed. */
        kont_dag_desc_t d_bad = d_audit;
        d_bad.flags |= KONT_DAG_CUDA_GDN_STATE_F16;
        d_bad.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d_bad);
        CHECK(kont_dag_desc_validate(&d_bad, 1u) == 0);
        CHECK(kont_dag_cuda_gdn_state_f16_allowed(&d_bad, 0) == 0);

        /* Under FastCommodity (require_0ulp=0, det=0), KONT_DAG_CUDA_GDN_STATE_F16 is admitted. */
        d_fast.flags |= KONT_DAG_CUDA_GDN_STATE_F16;
        d_fast.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&d_fast);
        CHECK(kont_dag_desc_validate(&d_fast, 0u) == 1);
        CHECK(kont_dag_cuda_gdn_state_f16_allowed(&d_fast, 0) == 1);
        CHECK(kont_dag_cuda_gdn_state_f16_allowed(&d_fast, 1) == 0);
    }

    return 0;
}

#endif /* KONT_VERIFY_CUDA_VMM_Q2T_GDN_HPP */
