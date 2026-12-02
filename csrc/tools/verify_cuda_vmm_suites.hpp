/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular CUDA CI Verification Suites (`verify_cuda_vmm_suites.hpp`):
 *   Included directly by `csrc/tools/verify_cuda_vmm_ci.cc` under
 *   `KONT_ENABLE_CUDA` + `KONT_CUDA_CI_HOST_HARNESS` to keep every C/C++
 *   translation unit cleanly modular and strictly under 1,000 lines.
 */

#ifndef KONT_VERIFY_CUDA_VMM_SUITES_HPP
#define KONT_VERIFY_CUDA_VMM_SUITES_HPP

static int verify_cuda_hybrid_ssm_full_engine(void) {
    /* 1. Full CUDA Hybrid Gated DeltaNet SSM + GQA + QK-Norm + Sigmoid+Bias Sparse MoE
     *    on BOTH Q4_K_M GGUF and BF16 Split-QKV + Per-Expert Safetensors vs CPU! */
    for (int use_st = 0; use_st <= 1; ++use_st) {
        kont_model_t *m_src = kont_model_create_hybrid_ssm(
            4u, 256u, 4u, 2u, 1u,
            4u, 64u, 64u, 4u, "SSSA",
            8u, 2u, 256u, 256u, 128u, 8u, 20262688ULL + (uint64_t)use_st);
        CHECK(m_src != NULL);
        CHECK(kont_model_set_moe_routing_kind(m_src, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) == 0);

        kont_model_t *m = NULL;
        if (!use_st) {
            char gpath[256];
            std::snprintf(gpath, sizeof(gpath), "/tmp/kont-cuda-ci-ssm-%ld.gguf", (long)getpid());
            CHECK(kont_model_save_gguf(m_src, gpath, (int32_t)KONT_DTYPE_Q4_K_M) == 1);
            m = kont_model_load(gpath, "gguf", "auto", 8u);
            unlink(gpath);
        } else {
            char st_dir[256], cfg_p[300], bin_p[300];
            std::snprintf(st_dir, sizeof(st_dir), "/tmp/kont-cuda-ci-ssm-st-%ld", (long)getpid());
            std::snprintf(cfg_p,  sizeof(cfg_p),  "%s/config.json", st_dir);
            std::snprintf(bin_p,  sizeof(bin_p),  "%s/model.safetensors", st_dir);
            CHECK(kont_model_save_hybrid_ssm_safetensors_dir(m_src, st_dir, (int32_t)KONT_DTYPE_BF16, 1, 1) == 1);
            m = kont_model_load(st_dir, "safetensors", "bf16", 8u);
            unlink(cfg_p); unlink(bin_p); rmdir(st_dir);
        }
        kont_model_destroy(m_src);
        CHECK(m != NULL);
        CHECK(kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0) == 0);

        kont_arena_t *a = kont_arena_create(64u, kont_model_kv_block_bytes(m));
        kont_engine_t *cu_eng  = a ? kont_engine_create("cuda", m, a, 4u, 64u) : NULL;
        kont_engine_t *cpu_eng = a ? kont_engine_create("cpu",  m, a, 1u, 64u) : NULL;
        kont_batch_ctx_t *bc   = kont_batch_ctx_create(m, 4u, 64u);
        CHECK(a && cu_eng && cpu_eng && bc);

        const uint32_t prefill_n = 11u; /* Crosses block boundary 8 */
        kont_seq_t *s_cu  = kont_seq_create(a, 8u);
        kont_seq_t *s_cpu = kont_seq_create(a, 8u);
        CHECK(s_cu && s_cpu);
        for (uint32_t p = 0u; p < prefill_n; ++p) {
            int32_t tok = (int32_t)((p * 13u + 3u) % 128u);
            int32_t lg  = (p + 1u == prefill_n) ? 1 : 0;
            kont_batch_reset(bc); kont_batch_push(bc, s_cu, p, tok, NULL);
            CHECK(kont_engine_batch_exec(cu_eng, bc, 1, lg) == 1);
            kont_batch_reset(bc); kont_batch_push(bc, s_cpu, p, tok, NULL);
            CHECK(kont_engine_batch_exec(cpu_eng, bc, 1, lg) == 1);
        }
        int32_t tok_cpu = kont_batch_result_token(bc, 0u);
        const float *cu_lp = kont_engine_batch_logits_ptr(cu_eng, 0u);
        const float *cp_lp = kont_engine_batch_logits_ptr(cpu_eng, 0u);
        CHECK(cu_lp && cp_lp);
        std::vector<float> ref_cu(cu_lp, cu_lp + m->vocab_size);
        float max_diff = 0.0f;
        int32_t tok_cu = 0; float bv = -1e30f;
        for (uint32_t v = 0u; v < m->vocab_size; ++v) {
            if (ref_cu[v] > bv) { bv = ref_cu[v]; tok_cu = (int32_t)v; }
            float d = std::fabs(ref_cu[v] - cp_lp[v]);
            if (d > max_diff) max_diff = d;
        }
        CHECK(tok_cu == tok_cpu);
        CHECK(max_diff < 5e-3f);

        /* Verify B=1 == B=4 memcmp==0 across COW forks on CUDA Hybrid SSM */
        kont_seq_t *s_ref = kont_seq_fork(s_cu);
        kont_seq_t *s_f[4];
        for (uint32_t b = 0u; b < 4u; ++b) { s_f[b] = kont_seq_fork(s_cu); CHECK(s_f[b] != NULL); }
        CHECK(s_ref != NULL);
        kont_batch_reset(bc);
        kont_batch_push(bc, s_ref, prefill_n, tok_cu, NULL);
        CHECK(kont_engine_batch_exec(cu_eng, bc, 1, 1) == 1);
        std::vector<float> b1_lp(kont_engine_batch_logits_ptr(cu_eng, 0u),
                                 kont_engine_batch_logits_ptr(cu_eng, 0u) + m->vocab_size);
        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < 4u; ++b) {
            kont_batch_push(bc, s_f[b], prefill_n, (b == 0u) ? tok_cu : (int32_t)((tok_cu + b * 5u) % 128u), NULL);
        }
        CHECK(kont_engine_batch_exec(cu_eng, bc, 1, 1) == 4);
        CHECK(std::memcmp(b1_lp.data(), kont_engine_batch_logits_ptr(cu_eng, 0u),
                          (size_t)m->vocab_size * sizeof(float)) == 0);

        for (uint32_t b = 0u; b < 4u; ++b) (void)kont_seq_release_all(s_f[b]);
        (void)kont_seq_release_all(s_ref);
        (void)kont_seq_release_all(s_cu);
        (void)kont_seq_release_all(s_cpu);
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(cu_eng);
        kont_engine_destroy(cpu_eng);
        CHECK(kont_arena_live_blocks(a) == 0u);
        kont_arena_destroy(a);
        kont_model_destroy(m);
    }

    /* 2. Full Hybrid SSM COW/Tiering + Speculative Step-Ring (`w=4 == w=0 memcmp==0`)
     *    + 8-Dtype Safetensors==GGUF conformance directly on CUDA engine! */
    CHECK(kont_verify_hybrid_ssm_0ulp("cuda") == 1);
    CHECK(kont_verify_hybrid_ssm_spec_0ulp("cuda") == 1);
    return 0;
}


static int verify_cuda_parallel_ssm_oversized_and_bounded_smem(void) {
    /* 1. Constant CTA SMEM budget <= 48 KiB and static warp-aligned TG selection. */
    CHECK(KONT_CU_SSM_DELTANET_SMEM_BYTES == 1104u && KONT_CU_SSM_DELTANET_SMEM_BYTES <= 49152u);
    CHECK(cu_ssm_deltanet_tg(32u)  == 32u);
    CHECK(cu_ssm_deltanet_tg(64u)  == 64u);
    CHECK(cu_ssm_deltanet_tg(128u) == 128u);
    CHECK(cu_ssm_deltanet_tg(192u) == 256u);
    CHECK(cu_ssm_deltanet_tg(320u) == 256u);

    /* 2. Oversized non-power-of-two d_k=160 (>128 SMEM spill!), d_v=192 (tg=256),
     *    d_c=4, tpb=4, seq_len=9 (crosses 2 block boundaries):
     *    verify FP64 reference parity, B=1 == B=4 == B=13 memcmp==0, and
     *    exact block-boundary slab vs speculative step-ring identity. */
    const uint32_t n_h = 2u, d_k = 160u, d_v = 192u, d_c = 4u;
    const uint32_t D_k = n_h * d_k, D_v = n_h * d_v, d_qkv = 2u * D_k + D_v;
    const uint32_t tpb = 4u, seq_len = 9u, max_blks = 4u;
    const size_t conv_elems = (size_t)(d_c - 1u) * d_qkv;
    const size_t state_elems = (size_t)n_h * d_k * d_v;
    const size_t snap_f32 = conv_elems + state_elems;
    const uint32_t blk_bytes = (uint32_t)(snap_f32 * sizeof(float));

    std::vector<float> conv_w((size_t)d_qkv * d_c), a_bias(n_h), norm_w(d_v);
    for (size_t i = 0; i < conv_w.size(); ++i) conv_w[i] = 0.25f * std::sin((float)(i * 3u + 1u) * 0.019f);
    for (size_t i = 0; i < a_bias.size(); ++i) a_bias[i] = -0.35f + 0.1f * (float)i;
    for (size_t i = 0; i < norm_w.size(); ++i) norm_w[i] = 0.8f + 0.2f * std::cos((float)i * 0.07f);

    /* Build deterministic token stream of length 9 for chain 0 */
    std::vector<float> qkv_seq((size_t)seq_len * d_qkv), z_seq((size_t)seq_len * D_v);
    std::vector<float> a_seq((size_t)seq_len * n_h), b_seq((size_t)seq_len * n_h);
    for (size_t i = 0; i < qkv_seq.size(); ++i) qkv_seq[i] = 0.20f * std::sin((float)(i * 5u + 7u) * 0.013f);
    for (size_t i = 0; i < z_seq.size();   ++i) z_seq[i]   = 0.18f * std::cos((float)(i * 7u + 3u) * 0.017f);
    for (size_t i = 0; i < a_seq.size();   ++i) a_seq[i]   = 0.15f * std::sin((float)(i * 11u + 2u) * 0.05f);
    for (size_t i = 0; i < b_seq.size();   ++i) b_seq[i]   = 0.15f * std::cos((float)(i * 13u + 5u) * 0.05f);

    /* Exact FP64 scalar reference for chain 0 over positions 0..seq_len-1 */
    std::vector<double> ref_conv(conv_elems, 0.0), ref_S(state_elems, 0.0);
    std::vector<float> ref_o_last(D_v, 0.0f);
    for (uint32_t t = 0u; t < seq_len; ++t) {
        std::vector<double> act(d_qkv, 0.0);
        for (uint32_t c = 0u; c < d_qkv; ++c) {
            double *rg = ref_conv.data() + (size_t)c * (d_c - 1u);
            double x = (double)qkv_seq[(size_t)t * d_qkv + c];
            double acc = 0.0;
            for (uint32_t k = 0u; k < d_c - 1u; ++k) acc += rg[k] * (double)conv_w[(size_t)c * d_c + k];
            acc += x * (double)conv_w[(size_t)c * d_c + (d_c - 1u)];
            for (uint32_t k = 0u; k + 1u < d_c - 1u; ++k) rg[k] = rg[k + 1u];
            rg[d_c - 2u] = x;
            act[c] = acc / (1.0 + std::exp(-acc));
        }
        for (uint32_t h = 0u; h < n_h; ++h) {
            const double *qs = act.data() + (size_t)h * d_k;
            const double *ks = act.data() + (size_t)D_k + (size_t)h * d_k;
            const double *vs = act.data() + (size_t)(2u * D_k) + (size_t)h * d_v;
            double qss = 0.0, kss = 0.0;
            for (uint32_t i = 0u; i < d_k; ++i) { qss += qs[i] * qs[i]; kss += ks[i] * ks[i]; }
            double iq = 1.0 / std::sqrt(qss + 1e-6), ik = 1.0 / std::sqrt(kss + 1e-6);
            double al = 1.0 / (1.0 + std::exp(-((double)a_seq[(size_t)t * n_h + h] + (double)a_bias[h])));
            double bt = 1.0 / (1.0 + std::exp(-(double)b_seq[(size_t)t * n_h + h]));
            double *Sh = ref_S.data() + (size_t)h * d_k * d_v;
            std::vector<double> raw(d_v, 0.0);
            double oss = 0.0;
            for (uint32_t j = 0u; j < d_v; ++j) {
                double pred = 0.0;
                for (uint32_t i = 0u; i < d_k; ++i) {
                    Sh[(size_t)i * d_v + j] *= al;
                    pred += Sh[(size_t)i * d_v + j] * (ks[i] * ik);
                }
                double delta = bt * (vs[j] - pred);
                double ro = 0.0;
                for (uint32_t i = 0u; i < d_k; ++i) {
                    Sh[(size_t)i * d_v + j] += (ks[i] * ik) * delta;
                    ro += Sh[(size_t)i * d_v + j] * (qs[i] * iq);
                }
                raw[j] = ro;
                oss += ro * ro;
            }
            double irms = 1.0 / std::sqrt(oss / (double)d_v + 1e-6);
            if (t + 1u == seq_len) {
                for (uint32_t j = 0u; j < d_v; ++j) {
                    double zv = (double)z_seq[(size_t)t * D_v + (size_t)h * d_v + j];
                    double sz = zv / (1.0 + std::exp(-zv));
                    ref_o_last[(size_t)h * d_v + j] = (float)(raw[j] * irms * (double)norm_w[j] * sz);
                }
            }
        }
    }

    /* Run CUDA parallel kernel across single-chain (1) and multi-chain (4, 13) waves */
    const uint32_t n_chains_list[3] = { 1u, 4u, 13u };
    std::vector<float> b1_last_o(D_v, 0.0f);
    for (int ci = 0; ci < 3; ++ci) {
        const uint32_t n_chains = n_chains_list[ci];
        const uint32_t total_rows = n_chains * seq_len;
        const uint32_t total_blks = n_chains * max_blks;
        std::vector<float> qkv_in((size_t)total_rows * d_qkv), qkv_act((size_t)total_rows * d_qkv, 0.0f);
        std::vector<float> z_in((size_t)total_rows * D_v), a_in((size_t)total_rows * n_h), b_in((size_t)total_rows * n_h);
        std::vector<float> o_out((size_t)total_rows * D_v, 0.0f);
        std::vector<uint8_t> slab((size_t)total_blks * blk_bytes, 0u);
        std::vector<float> spec_ring((size_t)total_rows * snap_f32, 0.0f);
        std::vector<float> conv_work((size_t)n_chains * conv_elems, 0.0f);
        std::vector<float> S_work((size_t)n_chains * state_elems, 0.0f);
        std::vector<float> qn_work((size_t)n_chains * D_k, 0.0f), kn_work((size_t)n_chains * D_k, 0.0f);
        std::vector<float> ro_work((size_t)n_chains * D_v, 0.0f);
        std::vector<int32_t> pt((size_t)total_rows * max_blks, 0);
        std::vector<uint32_t> pos(total_rows, 0u), coff(n_chains + 1u, 0u), crows(total_rows, 0u);

        for (uint32_t g = 0u; g < n_chains; ++g) {
            coff[g] = g * seq_len;
            for (uint32_t t = 0u; t < seq_len; ++t) {
                uint32_t row = g * seq_len + t;
                crows[row] = row;
                pos[row]   = t;
                for (uint32_t k = 0u; k < max_blks; ++k) pt[(size_t)row * max_blks + k] = (int32_t)(g * max_blks + k);
                if (g == 0u) {
                    std::memcpy(qkv_in.data() + (size_t)row * d_qkv, qkv_seq.data() + (size_t)t * d_qkv, (size_t)d_qkv * sizeof(float));
                    std::memcpy(z_in.data()   + (size_t)row * D_v,   z_seq.data()   + (size_t)t * D_v,   (size_t)D_v   * sizeof(float));
                    std::memcpy(a_in.data()   + (size_t)row * n_h,   a_seq.data()   + (size_t)t * n_h,   (size_t)n_h   * sizeof(float));
                    std::memcpy(b_in.data()   + (size_t)row * n_h,   b_seq.data()   + (size_t)t * n_h,   (size_t)n_h   * sizeof(float));
                } else {
                    float scale = 0.5f + 0.1f * (float)(g % 5u);
                    for (uint32_t i = 0u; i < d_qkv; ++i) qkv_in[(size_t)row * d_qkv + i] = scale * qkv_seq[(size_t)t * d_qkv + i];
                    for (uint32_t i = 0u; i < D_v;   ++i) z_in[(size_t)row * D_v + i]     = scale * z_seq[(size_t)t * D_v + i];
                    for (uint32_t i = 0u; i < n_h;   ++i) { a_in[(size_t)row * n_h + i] = a_seq[(size_t)t * n_h + i]; b_in[(size_t)row * n_h + i] = b_seq[(size_t)t * n_h + i]; }
                }
            }
        }
        coff[n_chains] = total_rows;

        kont_cu_ssm_params_t p = {
            n_chains, n_h, d_k, d_v, d_c, d_qkv, tpb, max_blks, blk_bytes,
            0u, 1u, (uint64_t)snap_f32, 1e-6f
        };
        cu_launch_ssm_layer_0ulp(NULL, qkv_in.data(), conv_w.data(), qkv_act.data(), z_in.data(),
                                 a_in.data(), b_in.data(), a_bias.data(), norm_w.data(), o_out.data(),
                                 slab.data(), spec_ring.data(), conv_work.data(), S_work.data(),
                                 qn_work.data(), kn_work.data(), ro_work.data(),
                                 pt.data(), pos.data(), coff.data(), crows.data(), p);

        const float *c0_last = o_out.data() + (size_t)(seq_len - 1u) * D_v;
        float max_diff = 0.0f;
        for (uint32_t i = 0u; i < D_v; ++i) {
            float d = std::fabs(c0_last[i] - ref_o_last[i]);
            if (d > max_diff) max_diff = d;
        }
        CHECK(max_diff < 1e-5f);
        /* Verify block-boundary snapshots (pos=3 -> blk 0, pos=7 -> blk 1) match spec ring bit-exact */
        CHECK(std::memcmp(slab.data() + (size_t)0u * blk_bytes, spec_ring.data() + (size_t)3u * snap_f32, blk_bytes) == 0);
        CHECK(std::memcmp(slab.data() + (size_t)1u * blk_bytes, spec_ring.data() + (size_t)7u * snap_f32, blk_bytes) == 0);
        if (ci == 0) std::memcpy(b1_last_o.data(), c0_last, (size_t)D_v * sizeof(float));
        else CHECK(std::memcmp(b1_last_o.data(), c0_last, (size_t)D_v * sizeof(float)) == 0);
    }
    return 0;
}

#endif /* KONT_VERIFY_CUDA_VMM_SUITES_HPP */
