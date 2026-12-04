/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable CUDA CI Suite (Part 2): CUDA Graph Capture/Replay, Cross-Layer
 * MLA+MoE Fusion, Live Scheme DAG Hot-Swap, and Split-8 Flash-GQA
 * (`csrc/tools/verify_cuda_vmm_dag_suites.hpp`).
 *
 * Extracted from `verify_cuda_vmm_suites.hpp` to keep every CI verification
 * header modular and well below the 1,000-line structural ceiling.
 */

#ifndef KONT_VERIFY_CUDA_VMM_DAG_SUITES_HPP
#define KONT_VERIFY_CUDA_VMM_DAG_SUITES_HPP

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

#endif /* KONT_VERIFY_CUDA_VMM_DAG_SUITES_HPP */
