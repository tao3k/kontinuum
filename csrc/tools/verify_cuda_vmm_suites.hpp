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
            0u, 1u, (uint64_t)snap_f32, 1e-6f, 0u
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

static uint8_t *alloc_fp8_2d_packed_ci(const float *src, uint32_t rows, uint32_t cols,
                                       uint32_t br, uint32_t bc, float scale_bias,
                                       uint64_t *scale_off_out) {
    uint32_t srows = (rows + br - 1u) / br;
    uint32_t scols = (cols + bc - 1u) / bc;
    size_t fp8_bytes = (size_t)rows * cols;
    size_t afp8 = (fp8_bytes + 15u) & ~(size_t)15u;
    size_t sbytes = (size_t)srows * scols * sizeof(float);
    uint8_t *buf = (uint8_t *)std::calloc(1u, afp8 + 16u + sbytes);
    if (!buf) return NULL;
    if (!kont_quantize_f32_to_dtype(src, rows, cols, KONT_DTYPE_FP8_E4M3, buf)) {
        std::free(buf);
        return NULL;
    }
    uint32_t meta[4] = { br, bc, scols, 0u };
    std::memcpy(buf + afp8, meta, sizeof(meta));
    float *sc = (float *)(buf + afp8 + 16u);
    for (uint32_t i = 0u; i < srows * scols; ++i) {
        sc[i] = scale_bias + 0.03f * (float)((i % 7u) + 1u);
    }
    *scale_off_out = (uint64_t)afp8;
    return buf;
}

static int verify_cuda_frontier_fusion_9dt_0ulp(void) {
    /* 1. Bounded CTA shared memory ceilings (strictly <= 48 KiB) */
    CHECK(KONT_CU_MULTI_PROJ_SMEM_BYTES   == 3072u && KONT_CU_MULTI_PROJ_SMEM_BYTES   <= 49152u);
    CHECK(KONT_CU_FUSED_SWIGLU_SMEM_BYTES == 5120u && KONT_CU_FUSED_SWIGLU_SMEM_BYTES <= 49152u);

    const uint32_t B_list[3] = { 1u, 4u, 13u };
    const uint32_t Bmax = 13u, K = 256u, F = 273u; /* Unaligned F=273 */
    const uint32_t Ns[4] = { 273u, 137u, 19u, 65u }; /* Arbitrary unaligned widths */
    const uint32_t E = 8u, Ktop = 2u;

    std::vector<float> A((size_t)Bmax * K);
    for (size_t i = 0; i < A.size(); ++i) A[i] = 0.28f * std::sin((float)(i + 1u) * 0.071f);

    std::vector<float> Wg_f((size_t)F * K), Wu_f((size_t)F * K);
    for (size_t i = 0; i < Wg_f.size(); ++i) Wg_f[i] = 0.09f * std::sin((float)(i + 3u) * 0.037f);
    for (size_t i = 0; i < Wu_f.size(); ++i) Wu_f[i] = 0.08f * std::cos((float)(i + 5u) * 0.041f);

    std::vector<float> Wp_f[4];
    for (int pi = 0; pi < 4; ++pi) {
        Wp_f[pi].resize((size_t)Ns[pi] * K);
        for (size_t i = 0; i < Wp_f[pi].size(); ++i)
            Wp_f[pi][i] = 0.07f * std::sin((float)(i + (size_t)(pi + 1) * 19u) * (0.029f + 0.004f * (float)pi));
    }

    static const kont_dtype_t dtypes[9] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0, KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K,
        KONT_DTYPE_MXFP4
    };

    /* 2. Exhaustive 9-dtype Fused Gate+Up+SwiGLU (including 2D FP8 independent scales):
     *    memcmp==0 vs unfused AND B=1 == B=4 == B=13! */
    for (int di = 0; di < 9; ++di) {
        kont_dtype_t dt = dtypes[di];
        uint64_t off_g = 0ULL, off_u = 0ULL;
        uint8_t *wg = (dt == KONT_DTYPE_FP8_E4M3)
            ? alloc_fp8_2d_packed_ci(Wg_f.data(), F, K, 64u, 64u, 0.75f, &off_g)
            : alloc_quant_mat_ci(Wg_f.data(), F, K, dt, &off_g);
        uint8_t *wu = (dt == KONT_DTYPE_FP8_E4M3)
            ? alloc_fp8_2d_packed_ci(Wu_f.data(), F, K, 64u, 64u, 1.15f, &off_u)
            : alloc_quant_mat_ci(Wu_f.data(), F, K, dt, &off_u);
        CHECK(wg && wu);

        std::vector<float> b1_fused(F, 0.0f);
        for (int bi = 0; bi < 3; ++bi) {
            uint32_t B = B_list[bi];
            std::vector<float> hb_fused((size_t)B * F, 0.0f);
            std::vector<float> hb_ref((size_t)B * F, 0.0f), hb2_ref((size_t)B * F, 0.0f);
            cu_launch_fused_gate_up_swiglu_9dt(NULL, A.data(), wg, wu, hb_fused.data(),
                                               B, F, K, (uint32_t)dt, off_g, (uint32_t)dt, off_u);
            cu_launch_gemm_tiled(NULL, A.data(), wg, hb_ref.data(),  B, F, K, (uint32_t)dt, off_g);
            cu_launch_gemm_tiled(NULL, A.data(), wu, hb2_ref.data(), B, F, K, (uint32_t)dt, off_u);
            kont_cu_swiglu_row_0ulp(hb_ref.data(), hb2_ref.data(), B * F);
            CHECK(std::memcmp(hb_fused.data(), hb_ref.data(), (size_t)B * F * sizeof(float)) == 0);
            if (bi == 0) std::memcpy(b1_fused.data(), hb_fused.data(), (size_t)F * sizeof(float));
            else CHECK(std::memcmp(b1_fused.data(), hb_fused.data(), (size_t)F * sizeof(float)) == 0);
        }
        std::free(wg); std::free(wu);
    }

    /* 3. Heterogeneous 4-way Multi-Proj (`MXFP4 + 2D-FP8 + Q8_0 + BF16`) on arbitrary
     *    unaligned widths `Ns={273, 137, 19, 65}`: memcmp==0 vs unfused & B=1==4==13! */
    {
        const kont_dtype_t het_dts[4] = {
            KONT_DTYPE_MXFP4, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_BF16
        };
        uint8_t *Ws_alloc[4] = { NULL, NULL, NULL, NULL };
        uint64_t offs[4] = { 0, 0, 0, 0 };
        uint32_t dts_u32[4] = { 0, 0, 0, 0 };
        for (int pi = 0; pi < 4; ++pi) {
            dts_u32[pi] = (uint32_t)het_dts[pi];
            Ws_alloc[pi] = (het_dts[pi] == KONT_DTYPE_FP8_E4M3)
                ? alloc_fp8_2d_packed_ci(Wp_f[pi].data(), Ns[pi], K, 64u, 64u, 0.90f, &offs[pi])
                : alloc_quant_mat_ci(Wp_f[pi].data(), Ns[pi], K, het_dts[pi], &offs[pi]);
            CHECK(Ws_alloc[pi] != NULL);
        }
        const uint8_t *Ws[4] = { Ws_alloc[0], Ws_alloc[1], Ws_alloc[2], Ws_alloc[3] };
        std::vector<float> b1_mp[4];
        for (int bi = 0; bi < 3; ++bi) {
            uint32_t B = B_list[bi];
            std::vector<float> C_fused[4], C_ref[4];
            float *Cs[4];
            for (int pi = 0; pi < 4; ++pi) {
                C_fused[pi].assign((size_t)B * Ns[pi], 0.0f);
                C_ref[pi].assign((size_t)B * Ns[pi], 0.0f);
                Cs[pi] = C_fused[pi].data();
            }
            cu_launch_multi_proj_9dt(NULL, A.data(), 4u, Ws, Cs, Ns, dts_u32, offs, B, K);
            for (int pi = 0; pi < 4; ++pi) {
                cu_launch_gemm_tiled(NULL, A.data(), Ws[pi], C_ref[pi].data(), B, Ns[pi], K, dts_u32[pi], offs[pi]);
                CHECK(std::memcmp(C_fused[pi].data(), C_ref[pi].data(), (size_t)B * Ns[pi] * sizeof(float)) == 0);
                if (bi == 0) b1_mp[pi].assign(C_fused[pi].begin(), C_fused[pi].begin() + Ns[pi]);
                else CHECK(std::memcmp(b1_mp[pi].data(), C_fused[pi].data(), (size_t)Ns[pi] * sizeof(float)) == 0);
            }
        }
        for (int pi = 0; pi < 4; ++pi) std::free(Ws_alloc[pi]);
    }

    /* 4. CSR Token-Grouped Active-Expert SMEM Tiled MoE Fused Gate+Up+SwiGLU + Down
     *    across all 9 weight dtypes with sparse active subset (inactive experts skipped):
     *    memcmp==0 vs scalar `kont_cu_moe_grouped_expert_exec_0ulp` & B=1 == B=13! */
    {
        const uint32_t F_exp = 256u, H = 256u;
        std::vector<float> mWg_f((size_t)E * F_exp * H), mWu_f((size_t)E * F_exp * H), mWd_f((size_t)E * H * F_exp);
        for (size_t i = 0; i < mWg_f.size(); ++i) mWg_f[i] = 0.06f * std::sin((float)(i + 1u) * 0.023f);
        for (size_t i = 0; i < mWu_f.size(); ++i) mWu_f[i] = 0.06f * std::cos((float)(i + 7u) * 0.031f);
        for (size_t i = 0; i < mWd_f.size(); ++i) mWd_f[i] = 0.05f * std::sin((float)(i + 11u) * 0.019f);

        /* Sparse routing: only experts {1, 3, 6} receive tokens (5/8 experts idle & skipped) */
        std::vector<uint32_t> top_idx((size_t)Bmax * Ktop);
        for (uint32_t b = 0u; b < Bmax; ++b) {
            top_idx[(size_t)b * Ktop + 0u] = (b % 2u == 0u) ? 1u : 3u;
            top_idx[(size_t)b * Ktop + 1u] = (b % 3u == 0u) ? 6u : 3u;
            if (top_idx[(size_t)b * Ktop + 1u] == top_idx[(size_t)b * Ktop + 0u]) top_idx[(size_t)b * Ktop + 1u] = 6u;
        }

        for (int di = 0; di < 9; ++di) {
            kont_dtype_t dt = dtypes[di];
            uint64_t off_g = 0ULL, off_u = 0ULL, off_d = 0ULL;
            uint8_t *wg = (dt == KONT_DTYPE_FP8_E4M3)
                ? alloc_fp8_2d_packed_ci(mWg_f.data(), E * F_exp, H, 64u, 64u, 0.80f, &off_g)
                : alloc_quant_mat_ci(mWg_f.data(), E * F_exp, H, dt, &off_g);
            uint8_t *wu = (dt == KONT_DTYPE_FP8_E4M3)
                ? alloc_fp8_2d_packed_ci(mWu_f.data(), E * F_exp, H, 64u, 64u, 1.10f, &off_u)
                : alloc_quant_mat_ci(mWu_f.data(), E * F_exp, H, dt, &off_u);
            uint8_t *wd = (dt == KONT_DTYPE_FP8_E4M3)
                ? alloc_fp8_2d_packed_ci(mWd_f.data(), E * H, F_exp, 64u, 64u, 0.95f, &off_d)
                : alloc_quant_mat_ci(mWd_f.data(), E * H, F_exp, dt, &off_d);
            CHECK(wg && wu && wd);

            std::vector<float> b1_out((size_t)Ktop * H, 0.0f);
            for (int bi = 0; bi < 2; ++bi) {
                uint32_t B = (bi == 0) ? 1u : Bmax;
                std::vector<uint32_t> counts(E, 0u), offsets(E, 0u), cursors(E, 0u);
                std::vector<uint32_t> sb((size_t)B * Ktop, 0u), sk((size_t)B * Ktop, 0u);
                blockIdx = dim3(0u, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_moe_build_group_plan(top_idx.data(), counts.data(), offsets.data(), cursors.data(),
                                             sb.data(), sk.data(), B, E, Ktop);
                CHECK(counts[0] == 0u && counts[2] == 0u && counts[4] == 0u && counts[5] == 0u && counts[7] == 0u);

                kont_cu_moe_params_t mp;
                std::memset(&mp, 0, sizeof(mp));
                mp.q4_off_gate = off_g; mp.q4_off_up = off_u; mp.q4_off_down = off_d;
                mp.B = B; mp.H = H; mp.E = E; mp.K = Ktop; mp.F_exp = F_exp;
                mp.dt_gate = (uint32_t)dt; mp.dt_up = (uint32_t)dt; mp.dt_down = (uint32_t)dt;

                std::vector<float> hb_fused((size_t)B * Ktop * F_exp, 0.0f), out_fused((size_t)B * Ktop * H, 0.0f);
                std::vector<float> hb_ref((size_t)B * Ktop * F_exp, 0.0f),   out_ref((size_t)B * Ktop * H, 0.0f);
                cu_launch_moe_grouped_fused_9dt(NULL, A.data(), wg, wu, wd,
                                                counts.data(), offsets.data(), sb.data(), sk.data(),
                                                hb_fused.data(), out_fused.data(), mp);
                for (uint32_t e = 0u; e < E; ++e) {
                    blockIdx = dim3(e, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
                    kont_cu_moe_grouped_expert_exec_0ulp(A.data(), wg, wu, wd,
                                                         counts.data(), offsets.data(), sb.data(), sk.data(),
                                                         hb_ref.data(), out_ref.data(), mp);
                }
                CHECK(std::memcmp(hb_fused.data(),  hb_ref.data(),  hb_fused.size()  * sizeof(float)) == 0);
                CHECK(std::memcmp(out_fused.data(), out_ref.data(), out_fused.size() * sizeof(float)) == 0);
                if (bi == 0) std::memcpy(b1_out.data(), out_fused.data(), b1_out.size() * sizeof(float));
                else CHECK(std::memcmp(b1_out.data(), out_fused.data(), b1_out.size() * sizeof(float)) == 0);
            }
            std::free(wg); std::free(wu); std::free(wd);
        }
    }
    return 0;
}

static int verify_cuda_parallel_core_and_fused_rmsnorm(void) {
    /* 1. Constant 256-thread CTA geometry and 1,024 B <= 48 KiB SMEM bound. */
    CHECK(KONT_CU_CORE_TG == 256u);
    CHECK(KONT_CU_RMSNORM_SMEM_BYTES == 1024u && KONT_CU_RMSNORM_SMEM_BYTES <= 49152u);

    /* 2. Fused residual_add_rmsnorm == unfused residual_add + rmsnorm (memcmp == 0)
     *    and strict batch invariance across B in {1, 4, 13} for non-power-of-two H=384. */
    const uint32_t H = 384u, KV = 192u, n_heads = 6u, n_kv_heads = 3u, hd = 64u, V = 16u;
    const float eps = 1e-6f;
    std::vector<float> x0(H), y0(H), w_rms(H), hb0(H), hb2_0(H), emb_tbl((size_t)V * H);
    std::vector<float> q0(H), k0(KV), v0(KV), bq(H), bk(KV), bv(KV), qn(hd), kn(hd);
    for (uint32_t i = 0u; i < H; ++i) {
        x0[i]    = 0.75f * std::sin((float)(i * 3u + 1u) * 0.031f);
        y0[i]    = 0.45f * std::cos((float)(i * 5u + 2u) * 0.023f);
        w_rms[i] = 0.85f + 0.15f * std::sin((float)i * 0.047f);
        hb0[i]   = 1.25f * std::sin((float)(i * 7u + 3u) * 0.019f);
        hb2_0[i] = 0.65f * std::cos((float)(i * 11u + 5u) * 0.017f);
        q0[i]    = 0.35f * std::sin((float)(i * 13u + 1u) * 0.029f);
        bq[i]    = 0.05f * std::cos((float)i * 0.011f);
    }
    for (uint32_t i = 0u; i < KV; ++i) {
        k0[i] = 0.30f * std::cos((float)(i * 7u + 4u) * 0.037f);
        v0[i] = 0.40f * std::sin((float)(i * 9u + 2u) * 0.041f);
        bk[i] = 0.04f * std::sin((float)i * 0.013f);
        bv[i] = -0.03f * std::cos((float)i * 0.017f);
    }
    for (uint32_t d = 0u; d < hd; ++d) {
        qn[d] = 0.9f + 0.1f * std::cos((float)d * 0.05f);
        kn[d] = 0.95f - 0.1f * std::sin((float)d * 0.05f);
    }
    for (size_t i = 0; i < emb_tbl.size(); ++i) {
        emb_tbl[i] = 0.25f * std::sin((float)(i + 1u) * 0.007f);
    }

    const uint32_t Bs[3] = { 1u, 4u, 13u };
    std::vector<float> ref_x(H), ref_out(H), ref_sw(H), ref_emb(H), ref_q(H);
    const uint32_t slot_b = kont_kv_slot_bytes(KV, (uint32_t)KONT_DTYPE_Q8_0);
    const uint32_t tpb = 8u, blk_bytes = tpb * slot_b;
    std::vector<uint8_t> ref_slab(slot_b);

    for (int bi = 0; bi < 3; ++bi) {
        const uint32_t B = Bs[bi];
        std::vector<float> xf((size_t)B * H), xu((size_t)B * H), yy((size_t)B * H);
        std::vector<float> out_f((size_t)B * H), out_u((size_t)B * H);
        std::vector<float> hb((size_t)B * H), hb2((size_t)B * H), emb_out((size_t)B * H);
        std::vector<float> qq((size_t)B * H), kk((size_t)B * KV), vv((size_t)B * KV);
        std::vector<int32_t> toks(B), pt((size_t)B * 2u, 0);
        std::vector<uint32_t> pos(B, 0u);
        std::vector<uint8_t> slab((size_t)B * blk_bytes, 0u);

        for (uint32_t b = 0u; b < B; ++b) {
            float sc = (b == 0u) ? 1.0f : (0.7f + 0.1f * (float)(b % 5u));
            for (uint32_t i = 0u; i < H; ++i) {
                xf[(size_t)b * H + i]  = x0[i] * sc;
                xu[(size_t)b * H + i]  = x0[i] * sc;
                yy[(size_t)b * H + i]  = y0[i] * sc;
                hb[(size_t)b * H + i]  = hb0[i] * sc;
                hb2[(size_t)b * H + i] = hb2_0[i] * sc;
                qq[(size_t)b * H + i]  = q0[i] * sc;
            }
            for (uint32_t i = 0u; i < KV; ++i) {
                kk[(size_t)b * KV + i] = k0[i] * sc;
                vv[(size_t)b * KV + i] = v0[i] * sc;
            }
            toks[b] = (b == 0u) ? 5 : (int32_t)((b * 3u + 1u) % V);
            pos[b]  = (b == 0u) ? 3u : (b % 7u);
            pt[(size_t)b * 2u + 0u] = (int32_t)b;
        }

        cu_launch_residual_add_rmsnorm_0ulp(NULL, xf.data(), yy.data(), w_rms.data(), out_f.data(), B, H, eps);
        cu_launch_residual_add_0ulp(NULL, xu.data(), yy.data(), B * H);
        cu_launch_rmsnorm_0ulp(NULL, xu.data(), w_rms.data(), out_u.data(), B, H, eps);
        CHECK(std::memcmp(xf.data(), xu.data(), (size_t)B * H * sizeof(float)) == 0);
        CHECK(std::memcmp(out_f.data(), out_u.data(), (size_t)B * H * sizeof(float)) == 0);

        cu_launch_swiglu_0ulp(NULL, hb.data(), hb2.data(), B * H);
        cu_launch_embed_8dt_0ulp(NULL, (const uint8_t *)emb_tbl.data(), toks.data(), emb_out.data(),
                                 B, H, (uint32_t)KONT_DTYPE_F32, 0ULL);
        cu_launch_gqa_rope_scatter_0ulp(NULL, qq.data(), kk.data(), vv.data(), slab.data(),
                                        pt.data(), pos.data(), bq.data(), bk.data(), bv.data(),
                                        qn.data(), kn.data(), B, H, KV, n_heads, n_kv_heads, hd,
                                        0u, tpb, blk_bytes, slot_b, 2u, (uint32_t)KONT_DTYPE_Q8_0,
                                        1u, 1u, 1u, 10000.0f, eps);

        const uint8_t *row0_slot = slab.data() + (size_t)3u * slot_b;
        if (bi == 0) {
            std::memcpy(ref_x.data(),   xf.data(),      (size_t)H * sizeof(float));
            std::memcpy(ref_out.data(), out_f.data(),   (size_t)H * sizeof(float));
            std::memcpy(ref_sw.data(),  hb.data(),      (size_t)H * sizeof(float));
            std::memcpy(ref_emb.data(), emb_out.data(), (size_t)H * sizeof(float));
            std::memcpy(ref_q.data(),   qq.data(),      (size_t)H * sizeof(float));
            std::memcpy(ref_slab.data(), row0_slot, slot_b);
        } else {
            CHECK(std::memcmp(ref_x.data(),   xf.data(),      (size_t)H * sizeof(float)) == 0);
            CHECK(std::memcmp(ref_out.data(), out_f.data(),   (size_t)H * sizeof(float)) == 0);
            CHECK(std::memcmp(ref_sw.data(),  hb.data(),      (size_t)H * sizeof(float)) == 0);
            CHECK(std::memcmp(ref_emb.data(), emb_out.data(), (size_t)H * sizeof(float)) == 0);
            CHECK(std::memcmp(ref_q.data(),   qq.data(),      (size_t)H * sizeof(float)) == 0);
            CHECK(std::memcmp(ref_slab.data(), row0_slot, slot_b) == 0);
        }
    }
    return 0;
}

static int verify_cuda_graph_capture_and_replay_0ulp(void) {
    /* Verify portable C11 bucketed graph cache + live CUDA Graph capture/replay lifecycle
     * (hit/miss, Audit0ULP vs FastCommodity isolation, eager bypass, zero handle leaks). */
    CHECK(kont_verify_graph_capture_cache_c11() == 1);
    const uint64_t cap0 = g_cuda_graph_mock.total_captures;
    const uint64_t lch0 = g_cuda_graph_mock.total_launches;

    kont_model_t *m = kont_model_create_gqa_moe(
        2u, 256u, 4u, 2u, 1u, 4u, 2u, 256u, 256u, 128u, 8u, 20263700ULL);
    CHECK(m != NULL);
    kont_arena_t *a = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    kont_engine_t *cu_eng = a ? kont_engine_create("cuda", m, a, 8u, 64u) : NULL;
    kont_batch_ctx_t *bc  = kont_batch_ctx_create(m, 8u, 64u);
    CHECK(a && cu_eng && bc);

    kont_seq_t *s0 = kont_seq_create(a, 8u);
    CHECK(s0 != NULL);
    /* 1. 4 decode steps at B=1 Audit0ULP: 1 capture miss + 3 replay hits! */
    for (uint32_t p = 0u; p < 4u; ++p) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s0, p, (int32_t)(5u + p * 3u), NULL);
        CHECK(kont_engine_batch_exec(cu_eng, bc, 1, 1) == 1);
    }
    CHECK(g_cuda_graph_mock.total_captures == cap0 + 1ULL);
    CHECK(g_cuda_graph_mock.total_launches == lch0 + 4ULL);
    CHECK(g_cuda_graph_mock.live_graphs == 0u);
    CHECK(g_cuda_graph_mock.live_graph_execs == 1u);

    /* 2. Switching Audit0ULP -> FastCommodity MUST NOT alias captured graph! */
    kont_seq_t *s_fast = kont_seq_fork(s0);
    CHECK(s_fast != NULL);
    kont_batch_reset(bc);
    kont_batch_push(bc, s_fast, 4u, 19, NULL);
    CHECK(kont_engine_batch_exec(cu_eng, bc, 0, 1) == 1);
    CHECK(g_cuda_graph_mock.total_captures == cap0 + 2ULL);
    CHECK(g_cuda_graph_mock.live_graph_execs == 2u);

    /* 3. Captured B=1 replay == eager non-bucket B=3 row 0 memcmp==0! */
    kont_seq_t *s_cap = kont_seq_fork(s0);
    kont_seq_t *s_eag[3];
    for (int i = 0; i < 3; ++i) { s_eag[i] = kont_seq_fork(s0); CHECK(s_eag[i] != NULL); }
    CHECK(s_cap != NULL);
    kont_batch_reset(bc);
    kont_batch_push(bc, s_cap, 4u, 23, NULL);
    CHECK(kont_engine_batch_exec(cu_eng, bc, 1, 1) == 1);
    CHECK(g_cuda_graph_mock.total_captures == cap0 + 2ULL); /* Hit existing Audit0ULP B=1 graph! */
    std::vector<float> cap_logits(kont_engine_batch_logits_ptr(cu_eng, 0u),
                                  kont_engine_batch_logits_ptr(cu_eng, 0u) + m->vocab_size);
    kont_batch_reset(bc);
    for (int i = 0; i < 3; ++i) kont_batch_push(bc, s_eag[i], 4u, (i == 0) ? 23 : (31 + i), NULL);
    CHECK(kont_engine_batch_exec(cu_eng, bc, 1, 1) == 3);
    CHECK(g_cuda_graph_mock.total_captures == cap0 + 2ULL); /* B=3 eager bypass -> 0 captures! */
    CHECK(std::memcmp(cap_logits.data(), kont_engine_batch_logits_ptr(cu_eng, 0u),
                      (size_t)m->vocab_size * sizeof(float)) == 0);

    for (int i = 0; i < 3; ++i) (void)kont_seq_release_all(s_eag[i]);
    (void)kont_seq_release_all(s_cap);
    (void)kont_seq_release_all(s_fast);
    (void)kont_seq_release_all(s0);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(cu_eng);
    CHECK(g_cuda_graph_mock.live_graphs == 0u);
    CHECK(g_cuda_graph_mock.live_graph_execs == 0u);
    CHECK(g_cuda_graph_mock.capturing_streams == 0u);
    CHECK(kont_arena_live_blocks(a) == 0u);
    kont_arena_destroy(a);
    kont_model_destroy(m);
    return 0;
}

static int verify_cuda_mla_moe_cross_layer_fusion_0ulp(void) {
    /* 1. Heterogeneous 9-dtype 3-way MLA Multi-Proj (MXFP4 + FP8 + Q4_K_M) + parallel
     *    Q-RoPE & norm/rope/scatter vs unfused matvec + same post-ops (`memcmp == 0`),
     *    and strict B=1 == B=7 == B=13 cross-batch invariance. */
    const uint32_t H = 256u, n_h = 4u, d_np = 32u, d_rp = 32u, r_kv = 64u;
    const uint32_t q_hd = d_np + d_rp, L = r_kv + d_rp;
    const uint32_t Nq = n_h * q_hd, slot_b = kont_mla_slot_bytes(L, (uint32_t)KONT_DTYPE_Q8_0);
    CHECK(slot_b > 0u);
    const uint32_t tpb = 8u, blk_b = tpb * slot_b;
    const float eps = 1e-6f;

    std::vector<float> wq_f((size_t)Nq * H), wdkv_f((size_t)r_kv * H), wkr_f((size_t)d_rp * H);
    for (size_t i = 0; i < wq_f.size(); ++i)   wq_f[i]   = 0.08f * std::sin((float)(i + 11u) * 0.031f);
    for (size_t i = 0; i < wdkv_f.size(); ++i) wdkv_f[i] = 0.09f * std::cos((float)(i + 17u) * 0.029f);
    for (size_t i = 0; i < wkr_f.size(); ++i)  wkr_f[i]  = 0.07f * std::sin((float)(i + 23u) * 0.037f);
    uint64_t off_q = 0ULL, off_dkv = 0ULL, off_kr = 0ULL;
    uint8_t *wq   = alloc_quant_mat_ci(wq_f.data(),   Nq,   H, KONT_DTYPE_MXFP4,  &off_q);
    uint8_t *wdkv = alloc_fp8_2d_packed_ci(wdkv_f.data(), r_kv, H, 32u, 64u, 0.85f, &off_dkv);
    uint8_t *wkr  = alloc_quant_mat_ci(wkr_f.data(),  d_rp, H, KONT_DTYPE_Q4_K_M, &off_kr);
    CHECK(wq && wdkv && wkr);
    std::vector<float> kv_norm(r_kv), x_row0(H);
    for (uint32_t r = 0u; r < r_kv; ++r) kv_norm[r] = 0.8f + 0.2f * std::cos((float)r * 0.07f);
    for (uint32_t k = 0u; k < H; ++k) x_row0[k] = 0.9f * std::sin((float)(k + 1u) * 0.043f);

    const uint32_t Bs[3] = { 1u, 7u, 13u };
    std::vector<float> b1_q(Nq);
    std::vector<uint8_t> b1_slot(slot_b);
    for (int bi = 0; bi < 3; ++bi) {
        const uint32_t B = Bs[bi];
        std::vector<float> X((size_t)B * H);
        std::vector<uint32_t> pos(B);
        std::vector<int32_t> pt((size_t)B * 2u, 0);
        for (uint32_t b = 0u; b < B; ++b) {
            float s = (b == 0u) ? 1.0f : (0.6f + 0.11f * (float)(b % 5u));
            for (uint32_t k = 0u; k < H; ++k) X[(size_t)b * H + k] = x_row0[k] * s;
            pos[b] = (b == 0u) ? 5u : (b % 7u);
            pt[(size_t)b * 2u] = (int32_t)b;
        }
        std::vector<float> q_f((size_t)B * Nq), ckv_f((size_t)B * r_kv), kpe_f((size_t)B * d_rp), lat_f((size_t)B * L);
        std::vector<float> q_u((size_t)B * Nq), ckv_u((size_t)B * r_kv), kpe_u((size_t)B * d_rp), lat_u((size_t)B * L);
        std::vector<uint8_t> slab_f((size_t)B * blk_b, 0u), slab_u((size_t)B * blk_b, 0u);
        const uint8_t *Ws[3] = { wq, wdkv, wkr };
        float         *Cs[3] = { q_f.data(), ckv_f.data(), kpe_f.data() };
        const uint32_t Ns[3] = { Nq, r_kv, d_rp };
        const uint32_t ds[3] = { (uint32_t)KONT_DTYPE_MXFP4, (uint32_t)KONT_DTYPE_FP8_E4M3, (uint32_t)KONT_DTYPE_Q4_K_M };
        const uint64_t os[3] = { off_q, off_dkv, off_kr };
        kont_cu_mla_params_t mp;
        std::memset(&mp, 0, sizeof(mp));
        mp.B = B; mp.H = H; mp.n_heads = n_h; mp.r_kv = r_kv; mp.d_nope = d_np; mp.d_rope = d_rp;
        mp.latent_dim = L; mp.tokens_per_block = tpb; mp.max_blocks_per_seq = 2u;
        mp.block_bytes = blk_b; mp.slot_bytes = slot_b; mp.kv_dtype = (uint32_t)KONT_DTYPE_Q8_0;
        mp.rope_neox = 1u; mp.rope_theta = 10000.0f; mp.rms_eps = eps;

        cu_launch_multi_proj_9dt(NULL, X.data(), 3u, Ws, Cs, Ns, ds, os, B, H);
        cu_launch_mla_q_rope_inplace_0ulp(NULL, q_f.data(), pos.data(), B, n_h, d_np, d_rp, 1u, 10000.0f);
        cu_launch_mla_norm_rope_scatter_0ulp(NULL, ckv_f.data(), kv_norm.data(), kpe_f.data(),
                                             pos.data(), pt.data(), slab_f.data(), lat_f.data(), mp);

        cu_launch_matvec(NULL, X.data(), wq,   q_u.data(),   B, Nq,   H, ds[0], os[0]);
        cu_launch_matvec(NULL, X.data(), wdkv, ckv_u.data(), B, r_kv, H, ds[1], os[1]);
        cu_launch_matvec(NULL, X.data(), wkr,  kpe_u.data(), B, d_rp, H, ds[2], os[2]);
        cu_launch_mla_q_rope_inplace_0ulp(NULL, q_u.data(), pos.data(), B, n_h, d_np, d_rp, 1u, 10000.0f);
        cu_launch_mla_norm_rope_scatter_0ulp(NULL, ckv_u.data(), kv_norm.data(), kpe_u.data(),
                                             pos.data(), pt.data(), slab_u.data(), lat_u.data(), mp);

        CHECK(std::memcmp(q_f.data(), q_u.data(), q_f.size() * sizeof(float)) == 0);
        CHECK(std::memcmp(slab_f.data(), slab_u.data(), slab_f.size()) == 0);
        const uint8_t *row0_sl = slab_f.data() + (size_t)5u * slot_b;
        if (bi == 0) {
            std::memcpy(b1_q.data(), q_f.data(), (size_t)Nq * sizeof(float));
            std::memcpy(b1_slot.data(), row0_sl, slot_b);
        } else {
            CHECK(std::memcmp(b1_q.data(), q_f.data(), (size_t)Nq * sizeof(float)) == 0);
            CHECK(std::memcmp(b1_slot.data(), row0_sl, slot_b) == 0);
        }
    }
    std::free(wq); std::free(wdkv); std::free(wkr);

    /* 2. Cross-layer fused MoE canonical reduce + shared expert + next RMSNorm ==
     *    unfused canonical reduce + standalone kont_cu_rmsnorm_0ulp (`memcmp == 0`). */
    const uint32_t Hm = 384u, K = 4u, F_sh = 128u;
    std::vector<float> rms_w(Hm), ref_xf(Hm), ref_xbf(Hm);
    for (uint32_t h = 0u; h < Hm; ++h) rms_w[h] = 0.75f + 0.25f * std::sin((float)h * 0.037f);
    for (int bi = 0; bi < 3; ++bi) {
        const uint32_t B = Bs[bi];
        std::vector<float> moe_out((size_t)B * K * Hm), top_w((size_t)B * K), sh_out((size_t)B * Hm);
        std::vector<float> xf((size_t)B * Hm), xu((size_t)B * Hm), xbf((size_t)B * Hm), xbu((size_t)B * Hm);
        for (uint32_t b = 0u; b < B; ++b) {
            float sc = (b == 0u) ? 1.0f : (0.55f + 0.13f * (float)(b % 5u));
            for (uint32_t k = 0u; k < K; ++k) {
                top_w[(size_t)b * K + k] = (0.15f + 0.07f * (float)k) * (b == 0u ? 1.0f : 0.9f);
                for (uint32_t h = 0u; h < Hm; ++h) {
                    moe_out[((size_t)b * K + k) * Hm + h] =
                        0.4f * std::sin((float)(h * 5u + k * 13u + 1u) * 0.021f) * sc;
                }
            }
            for (uint32_t h = 0u; h < Hm; ++h) {
                sh_out[(size_t)b * Hm + h] = 0.3f * std::cos((float)(h * 3u + 2u) * 0.029f) * sc;
                xf[(size_t)b * Hm + h] = 0.7f * std::sin((float)(h + 7u) * 0.017f) * sc;
                xu[(size_t)b * Hm + h] = xf[(size_t)b * Hm + h];
            }
        }
        cu_launch_moe_canonical_reduce_rmsnorm_0ulp(NULL, moe_out.data(), top_w.data(), sh_out.data(),
                                                    xf.data(), rms_w.data(), xbf.data(),
                                                    B, Hm, K, F_sh, eps);
        cu_launch_moe_canonical_reduce_rmsnorm_0ulp(NULL, moe_out.data(), top_w.data(), sh_out.data(),
                                                    xu.data(), NULL, NULL,
                                                    B, Hm, K, F_sh, eps);
        cu_launch_rmsnorm_0ulp(NULL, xu.data(), rms_w.data(), xbu.data(), B, Hm, eps);

        CHECK(std::memcmp(xf.data(),  xu.data(),  xf.size()  * sizeof(float)) == 0);
        CHECK(std::memcmp(xbf.data(), xbu.data(), xbf.size() * sizeof(float)) == 0);
        if (bi == 0) {
            std::memcpy(ref_xf.data(),  xf.data(),  (size_t)Hm * sizeof(float));
            std::memcpy(ref_xbf.data(), xbf.data(), (size_t)Hm * sizeof(float));
        } else {
            CHECK(std::memcmp(ref_xf.data(),  xf.data(),  (size_t)Hm * sizeof(float)) == 0);
            CHECK(std::memcmp(ref_xbf.data(), xbf.data(), (size_t)Hm * sizeof(float)) == 0);
        }
    }
    return 0;
}

static int verify_cuda_scheme_dag_hotswap_0ulp(void) {
    kont_model_t *m = kont_model_create_mla_moe(
        2u, 128u, 4u, 48u, 32u, 16u, 8u, 2u, 96u, 64u, 64u, 8u, 24681ULL);
    CHECK(m != NULL);
    CHECK(kont_model_set_kv_dtype(m, (int32_t)KONT_DTYPE_Q8_0) == 0);
    CHECK(kont_model_set_moe_routing_kind(m, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) == 0);

    const uint32_t B = 4u, V = m->vocab_size;
    kont_arena_t *a = kont_arena_create(32u, kont_model_kv_block_bytes(m));
    kont_engine_t *e = kont_engine_create("cuda", m, a, B, 32u);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, B, 32u);
    CHECK(a && e && bc);

    /* 1. Fail-closed custody non-downgrade, OOB ceiling, and forged digest rejections. */
    uint32_t fl_fused = KONT_DAG_DEFAULT_FLAGS | KONT_DAG_REQUIRE_0ULP | KONT_DAG_SCHEME_OWNED;
    uint64_t dig_fused = kont_dag_desc_compute_digest_fields(
        fl_fused, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
        KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_MOE_4SG_MIN_B,
        KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
        KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, 32u);
    CHECK(kont_engine_install_scheme_dag(
        e, KONT_REGIME_MIXED, 1, dig_fused, fl_fused,
        KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
        KONT_DAG_DEFAULT_MOE_4SG_MIN_B, KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
        KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, 32u, 7u) == 1);
    CHECK(kont_engine_active_dag_digest(e) == dig_fused);
    CHECK(kont_engine_active_dag_flags(e) == fl_fused);
    CHECK(kont_engine_active_dag_generation(e) == 7u);

    /* Custody downgrade (missing KONT_DAG_REQUIRE_0ULP under require_0ulp=1) MUST fail closed. */
    uint32_t fl_fast = KONT_DAG_DEFAULT_FLAGS | KONT_DAG_SCHEME_OWNED;
    uint64_t dig_fast = kont_dag_desc_compute_digest_fields(
        fl_fast, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
        KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_MOE_4SG_MIN_B,
        KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
        KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, 32u);
    CHECK(kont_engine_install_scheme_dag(
        e, KONT_REGIME_MIXED, 1, dig_fast, fl_fast,
        KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
        KONT_DAG_DEFAULT_MOE_4SG_MIN_B, KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
        KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, 32u, 8u) == 0);
    /* OOB cuda_graph_max_batch > 32 and forged zero digest MUST fail closed. */
    uint64_t dig_oob = kont_dag_desc_compute_digest_fields(
        fl_fused, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
        KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_MOE_4SG_MIN_B,
        KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
        KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, 99u);
    CHECK(kont_engine_install_scheme_dag(
        e, KONT_REGIME_MIXED, 1, dig_oob, fl_fused,
        KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
        KONT_DAG_DEFAULT_MOE_4SG_MIN_B, KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
        KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, 99u, 8u) == 0);
    CHECK(kont_engine_install_scheme_dag(
        e, KONT_REGIME_MIXED, 1, 0ULL, fl_fused,
        KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
        KONT_DAG_DEFAULT_MOE_4SG_MIN_B, KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
        KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, 32u, 8u) == 0);
    CHECK(kont_engine_active_dag_digest(e) == dig_fused);
    CHECK(kont_engine_active_dag_generation(e) == 7u);

    /* 2. Live hot-swap toggle of CUDA Graph Capture & Cross-Layer MoE RMSNorm -> memcmp == 0. */
    std::vector<float> lg_fused((size_t)B * V), lg_unfused((size_t)B * V);
    for (int mode = 0; mode <= 1; ++mode) {
        uint32_t fl = fl_fused;
        if (mode == 1) fl &= ~(KONT_DAG_CUDA_GRAPH_CAPTURE | KONT_DAG_CUDA_CROSS_LAYER_RMS);
        uint64_t dig = kont_dag_desc_compute_digest_fields(
            fl, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
            KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_MOE_4SG_MIN_B,
            KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
            KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, mode ? 0u : 32u);
        CHECK(kont_engine_install_scheme_dag(
            e, KONT_REGIME_MIXED, 1, dig, fl,
            KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
            KONT_DAG_DEFAULT_MOE_4SG_MIN_B, KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
            KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B,
            mode ? 0u : 32u, (uint32_t)(10 + mode)) == 1);
        kont_seq_t *seqs[4] = { NULL, NULL, NULL, NULL };
        for (uint32_t b = 0u; b < B; ++b) { seqs[b] = kont_seq_create(a, 8u); CHECK(seqs[b] != NULL); }
        for (uint32_t p = 0u; p < 3u; ++p) {
            kont_batch_reset(bc);
            for (uint32_t b = 0u; b < B; ++b) {
                kont_batch_push(bc, seqs[b], p, (int32_t)((p * 11u + b * 5u + 1u) % V), NULL);
            }
            CHECK(kont_engine_batch_exec(e, bc, 1, (p == 2u) ? 1 : 0) == (int32_t)B);
        }
        float *dst = mode ? lg_unfused.data() : lg_fused.data();
        for (uint32_t b = 0u; b < B; ++b) {
            const float *lp = kont_engine_batch_logits_ptr(e, b);
            CHECK(lp != NULL);
            std::memcpy(dst + (size_t)b * V, lp, (size_t)V * sizeof(float));
        }
        for (uint32_t b = 0u; b < B; ++b) kont_seq_release_all(seqs[b]);
    }
    CHECK(std::memcmp(lg_fused.data(), lg_unfused.data(), (size_t)B * V * sizeof(float)) == 0);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(e);
    CHECK(kont_arena_live_blocks(a) == 0u);
    kont_arena_destroy(a);
    kont_model_destroy(m);
    return 0;
}

static int verify_cuda_splitk_flash_gqa_0ulp(void) {
    /* 1. Direct kernel parity across F32/F16/Q8_0 and hd=64 + oversized hd=320 (seq_len=80, B=1==4==13). */
    const uint32_t hds[2] = { 64u, 320u };
    const uint32_t dts[3] = { (uint32_t)KONT_DTYPE_F32, (uint32_t)KONT_DTYPE_F16, (uint32_t)KONT_DTYPE_Q8_0 };
    const uint32_t Bmax = 13u, n_heads = 2u, n_kv_heads = 1u, tpb = 8u, seq_len = 80u, max_blks = 12u;
    for (int hi = 0; hi < 2; ++hi) {
        const uint32_t hd = hds[hi], H = n_heads * hd, KV = n_kv_heads * hd;
        for (int di = 0; di < 3; ++di) {
            const uint32_t kv_dt = dts[di];
            const uint32_t slot_b = kont_kv_slot_bytes(KV, kv_dt);
            const uint32_t blk_b = tpb * slot_b;
            std::vector<uint8_t> slab((size_t)max_blks * blk_b, 0u);
            std::vector<int32_t> pt((size_t)Bmax * max_blks, 0);
            std::vector<uint32_t> pos(Bmax, seq_len - 1u);
            for (uint32_t b = 0u; b < Bmax; ++b) {
                for (uint32_t k = 0u; k < max_blks; ++k) pt[(size_t)b * max_blks + k] = (int32_t)k;
            }
            /* Populate shared KV blocks once via canonical scatter. */
            std::vector<float> Q1(H), K1(KV), V1(KV);
            for (uint32_t t = 0u; t < seq_len; ++t) {
                for (uint32_t d = 0u; d < H; ++d) Q1[d] = 0.25f * std::sin((float)(t * 17u + d + 1u) * 0.09f);
                for (uint32_t d = 0u; d < KV; ++d) {
                    K1[d] = 0.20f * std::cos((float)(t * 13u + d + 3u) * 0.07f);
                    V1[d] = 0.15f * std::sin((float)(t * 11u + d + 5u) * 0.05f);
                }
                uint32_t p1[1] = { t };
                cu_launch_gqa_rope_scatter_0ulp(0, Q1.data(), K1.data(), V1.data(), slab.data(),
                                                pt.data(), p1, NULL, NULL, NULL, NULL, NULL,
                                                1u, H, KV, n_heads, n_kv_heads, hd,
                                                0u, tpb, blk_b, slot_b, max_blks, kv_dt, 0u, 0u, 1u, 10000.0f, 1e-6f);
            }
            std::vector<float> Q(Bmax * H);
            for (uint32_t b = 0u; b < Bmax; ++b) std::memcpy(Q.data() + (size_t)b * H, Q1.data(), (size_t)H * sizeof(float));
            std::vector<float> out_ser(H), out_s1(H), out_s4(4u * H), out_s13(Bmax * H);
            std::vector<float> spO((size_t)Bmax * KONT_CU_GQA_SPLITS * H, 0.0f);
            std::vector<float> spMS((size_t)Bmax * n_heads * KONT_CU_GQA_SPLITS * 2u, 0.0f);

            cu_launch_flash_gqa_0ulp(0, Q.data(), slab.data(), pt.data(), pos.data(), out_ser.data(),
                                     1u, H, KV, n_heads, n_kv_heads, hd, 0u, tpb, blk_b, slot_b, max_blks, kv_dt);
            cu_launch_flash_gqa_split8_0ulp(0, Q.data(), slab.data(), pt.data(), pos.data(),
                                            spO.data(), spMS.data(), out_s1.data(),
                                            1u, H, KV, n_heads, n_kv_heads, hd, 0u, tpb, blk_b, slot_b, max_blks, kv_dt);
            cu_launch_flash_gqa_split8_0ulp(0, Q.data(), slab.data(), pt.data(), pos.data(),
                                            spO.data(), spMS.data(), out_s4.data(),
                                            4u, H, KV, n_heads, n_kv_heads, hd, 0u, tpb, blk_b, slot_b, max_blks, kv_dt);
            cu_launch_flash_gqa_split8_0ulp(0, Q.data(), slab.data(), pt.data(), pos.data(),
                                            spO.data(), spMS.data(), out_s13.data(),
                                            Bmax, H, KV, n_heads, n_kv_heads, hd, 0u, tpb, blk_b, slot_b, max_blks, kv_dt);
            float max_diff = 0.0f;
            for (uint32_t d = 0u; d < H; ++d) {
                float df = std::fabs(out_s1[d] - out_ser[d]);
                if (df > max_diff) max_diff = df;
            }
            CHECK(max_diff <= 1e-5f);
            for (uint32_t b = 0u; b < 4u; ++b) CHECK(std::memcmp(out_s4.data() + (size_t)b * H, out_s1.data(), (size_t)H * sizeof(float)) == 0);
            for (uint32_t b = 0u; b < Bmax; ++b) CHECK(std::memcmp(out_s13.data() + (size_t)b * H, out_s1.data(), (size_t)H * sizeof(float)) == 0);
        }
    }

    /* 2. Full-engine live Compute DAG toggle of KONT_DAG_CUDA_SPLITK_GQA at seq_len=70 (pos=69 >= 63). */
    kont_model_t *m = kont_model_create_gqa_moe(
        1u, 128u, 2u, 1u, 0u, 4u, 2u, 128u, 64u, 64u, 8u, 77331ULL);
    CHECK(m != NULL);
    kont_arena_t *a = kont_arena_create(32u, kont_model_kv_block_bytes(m));
    kont_engine_t *e = kont_engine_create("cuda", m, a, 2u, 96u);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 2u, 96u);
    CHECK(a && e && bc);
    std::vector<float> lg_on(m->vocab_size), lg_off(m->vocab_size);
    for (int mode = 0; mode <= 1; ++mode) {
        uint32_t fl = KONT_DAG_DEFAULT_FLAGS | KONT_DAG_REQUIRE_0ULP | KONT_DAG_SCHEME_OWNED;
        if (mode == 1) fl &= ~KONT_DAG_CUDA_SPLITK_GQA;
        uint64_t dig = kont_dag_desc_compute_digest_fields(
            fl, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
            KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_MOE_4SG_MIN_B,
            KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
            KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, 32u);
        CHECK(kont_engine_install_scheme_dag(
            e, KONT_REGIME_DECODE, 1, dig, fl,
            KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS, KONT_DAG_DEFAULT_CPU_MIN_OPS,
            KONT_DAG_DEFAULT_MOE_4SG_MIN_B, KONT_DAG_DEFAULT_MOE_4SG_MIN_DIM, KONT_DAG_DEFAULT_MOE_RMS_MIN_B,
            KONT_DAG_DEFAULT_SWIGLU_MAX_B, KONT_DAG_DEFAULT_MULTI_PROJ_MAX_B, 32u, (uint32_t)(20 + mode)) == 1);
        kont_seq_t *seq = kont_seq_create(a, 12u);
        CHECK(seq != NULL);
        for (uint32_t p = 0u; p < 70u; ++p) {
            kont_batch_reset(bc);
            kont_batch_push(bc, seq, p, (int32_t)((p * 7u + 3u) % m->vocab_size), NULL);
            CHECK(kont_engine_batch_exec(e, bc, 1, (p == 69u) ? 1 : 0) == 1);
        }
        const float *lp = kont_engine_batch_logits_ptr(e, 0u);
        CHECK(lp != NULL);
        std::memcpy(mode ? lg_off.data() : lg_on.data(), lp, (size_t)m->vocab_size * sizeof(float));
        kont_seq_release_all(seq);
    }
    float max_ld = 0.0f;
    for (uint32_t v = 0u; v < m->vocab_size; ++v) {
        float d = std::fabs(lg_on[v] - lg_off[v]);
        if (d > max_ld) max_ld = d;
    }
    CHECK(max_ld <= 1e-4f);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(e);
    CHECK(kont_arena_live_blocks(a) == 0u);
    kont_arena_destroy(a);
    kont_model_destroy(m);
    return 0;
}

#endif /* KONT_VERIFY_CUDA_VMM_SUITES_HPP */
