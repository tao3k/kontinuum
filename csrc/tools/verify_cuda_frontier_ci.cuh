/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular NVIDIA CUDA Frontier CI Oracles (extracted from `verify_cuda_vmm_ci.cc`
 * per ADR-0033 to keep every CI harness file cleanly < 850 lines):
 *   - Parametric 2D Block-Scaled FP8 + Dual-Stream Async Events + CSR Grouped MoE (ADR-0027)
 *   - SMEM Tiled 9-Dtype GEMM + POSIX pipe `wake_fd` + Interval-Union GPU Timeline (ADR-0028/0029/0031)
 *   - Bounded-SMEM Online-Softmax Flash-GQA (`hd=320`) & Flash-MLA/DSA (`r_kv=640`) (ADR-0032)
 */

#ifndef KONT_VERIFY_CUDA_FRONTIER_CI_CUH
#define KONT_VERIFY_CUDA_FRONTIER_CI_CUH

static int verify_cuda_fp8_blockscale_and_async_grouped_moe(void) {
    /* 1. Full-model CUDA == CPU parity on Parametric 2D Block-Scaled FP8 `[64,64]` & `[128,128]`
     *    + Real Dual-Stream Async Event Lifecycle + Token-Grouped Sparse MoE (ADR-0027). */
    const uint32_t before_rec  = g_cuda_stream_mock.event_records;
    const uint32_t before_sync = g_cuda_stream_mock.event_syncs;
    CHECK(kont_verify_fp8_block_scale_0ulp("cuda") == 1);
    CHECK(kont_verify_fp8_block_scale_0ulp("cpu") == 1);
    CHECK(g_cuda_stream_mock.live_streams == 0u);
    CHECK(g_cuda_stream_mock.live_events  == 0u);
    CHECK(g_cuda_stream_mock.event_records > before_rec);
    CHECK(g_cuda_stream_mock.event_syncs   > before_sync);

    /* 2. Direct CSR Token-Grouped MoE Partition Conservation & Grouped == Per-Row memcmp==0 */
    const uint32_t B = 4u, H = 64u, E = 6u, K = 2u, F_exp = 64u, F_sh = 32u;
    std::vector<float> XB(B * H), W_r(E * H), bias(E), W_g(E * F_exp * H), W_u(E * F_exp * H), W_d(E * H * F_exp);
    std::vector<float> W_sg(F_sh * H), W_su(F_sh * H), W_sd(H * F_sh);
    for (size_t i = 0; i < XB.size(); ++i)   XB[i]   = 0.1f * std::sin((float)(i + 1));
    for (size_t i = 0; i < W_r.size(); ++i)  W_r[i]  = 0.12f * std::cos((float)(i * 3 + 1));
    for (size_t i = 0; i < bias.size(); ++i) bias[i] = 0.05f * (float)i;
    for (size_t i = 0; i < W_g.size(); ++i)  W_g[i]  = 0.08f * std::sin((float)(i * 5 + 2));
    for (size_t i = 0; i < W_u.size(); ++i)  W_u[i]  = 0.08f * std::cos((float)(i * 7 + 3));
    for (size_t i = 0; i < W_d.size(); ++i)  W_d[i]  = 0.08f * std::sin((float)(i * 11 + 4));
    for (size_t i = 0; i < W_sg.size(); ++i) W_sg[i] = 0.07f * std::cos((float)(i * 2 + 1));
    for (size_t i = 0; i < W_su.size(); ++i) W_su[i] = 0.07f * std::sin((float)(i * 3 + 2));
    for (size_t i = 0; i < W_sd.size(); ++i) W_sd[i] = 0.07f * std::cos((float)(i * 5 + 3));

    std::vector<uint32_t> top_idx(B * K), counts(E), offsets(E), cursors(E), sb(B * K), sk(B * K);
    std::vector<float> top_w(B * K), probs(B * E), sel(B * E), hb(B * K * F_exp), out_bk(B * K * H), sh_hb(B * F_sh);
    std::vector<uint8_t> used(B * E);
    std::vector<float> X_ref(B * H, 0.25f), X_grp(B * H, 0.25f);
    kont_cu_moe_params_t mp = { 0,0,0,0,0,0,0, B, H, E, K, F_exp, F_sh, 1u, 1u, 0,0,0,0,0,0,0 };

    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_moe_router_topk_0ulp(XB.data(), (const uint8_t *)W_r.data(), bias.data(),
                                     top_idx.data(), top_w.data(), probs.data(), sel.data(), used.data(), mp);
        kont_cu_moe_canonical_swiglu_down_0ulp(XB.data(), (const uint8_t *)W_g.data(), (const uint8_t *)W_u.data(),
                                               (const uint8_t *)W_d.data(), top_idx.data(), top_w.data(),
                                               (const uint8_t *)W_sg.data(), (const uint8_t *)W_su.data(),
                                               (const uint8_t *)W_sd.data(), hb.data(), sh_hb.data(), X_ref.data(), mp);
    }
    blockIdx = dim3(0u, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
    kont_cu_moe_build_group_plan(top_idx.data(), counts.data(), offsets.data(), cursors.data(), sb.data(), sk.data(), B, E, K);
    uint32_t sum_cnt = 0u;
    for (uint32_t e = 0u; e < E; ++e) sum_cnt += counts[e];
    CHECK(sum_cnt == B * K);
    for (uint32_t e = 0u; e < E; ++e) {
        blockIdx = dim3(e, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_moe_grouped_expert_exec_0ulp(XB.data(), (const uint8_t *)W_g.data(), (const uint8_t *)W_u.data(),
                                             (const uint8_t *)W_d.data(), counts.data(), offsets.data(),
                                             sb.data(), sk.data(), hb.data(), out_bk.data(), mp);
    }
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_moe_canonical_reduce_0ulp(XB.data(), out_bk.data(), top_w.data(),
                                          (const uint8_t *)W_sg.data(), (const uint8_t *)W_su.data(),
                                          (const uint8_t *)W_sd.data(), sh_hb.data(), X_grp.data(), mp);
    }
    CHECK(std::memcmp(X_ref.data(), X_grp.data(), X_ref.size() * sizeof(float)) == 0);
    return 0;
}

static int verify_cuda_tiled_gemm_wakefd_and_timeline(void) {
    /* 1. Shared-memory tiled 9-dtype GEMM (`BM=8, BN=16, BK=32`) vs matvec memcmp==0
     *    across all 9 dtypes + parametric `[64, 64]` block-scaled FP8 for B in {1, 4, 13}
     *    and non-tile-multiple N=19, K=256 (ADR-0028 & ADR-0031). */
    const uint32_t N = 19u, K = 256u;
    const uint32_t batches[3] = { 1u, 4u, 13u };
    std::vector<float> A(13u * K), W_f32(N * K);
    for (uint32_t b = 0u; b < 13u; ++b)
        for (uint32_t k = 0u; k < K; ++k)
            A[(size_t)b * K + k] = 0.15f * std::sin((float)(b * 17u + k * 3u + 1u));
    for (uint32_t n = 0u; n < N; ++n)
        for (uint32_t k = 0u; k < K; ++k)
            W_f32[(size_t)n * K + k] = 0.2f * std::cos((float)(n * 11u + k * 5u + 2u));

    static const kont_dtype_t k_dts[9] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0, KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K,
        KONT_DTYPE_MXFP4
    };
    for (int di = 0; di < 10; ++di) {
        kont_dtype_t dt = (di < 9) ? k_dts[di] : KONT_DTYPE_FP8_E4M3;
        std::vector<uint8_t> W_vec;
        uint8_t *w_raw = NULL;
        uint64_t q4_off = 0ULL;
        const uint8_t *W_ptr = NULL;
        if (di < 9) {
            w_raw = alloc_quant_mat_ci(W_f32.data(), N, K, dt, &q4_off);
            CHECK(w_raw != NULL);
            W_ptr = w_raw;
        } else {
            size_t fp8_b = (size_t)N * K;
            size_t afp8  = (fp8_b + 15u) & ~(size_t)15u;
            uint32_t br = 64u, bc = 64u;
            uint32_t srows = (N + br - 1u) / br;
            uint32_t scols = (K + bc - 1u) / bc;
            W_vec.assign(afp8 + 16u + (size_t)srows * scols * sizeof(float), 0u);
            CHECK(kont_quantize_f32_to_dtype(W_f32.data(), N, K, KONT_DTYPE_FP8_E4M3, W_vec.data()) == 1);
            uint32_t meta[4] = { br, bc, scols, 0u };
            std::memcpy(W_vec.data() + afp8, meta, sizeof(meta));
            float *sc = (float *)(W_vec.data() + afp8 + 16u);
            for (uint32_t i = 0u; i < srows * scols; ++i) sc[i] = (i & 1u) ? 2.5f : 0.25f;
            q4_off = (uint64_t)afp8;
            W_ptr = W_vec.data();
        }
        std::vector<float> C_b1_row0(N, 0.0f);
        for (int bi = 0; bi < 3; ++bi) {
            uint32_t B = batches[bi];
            std::vector<float> C_mv((size_t)B * N, 0.0f), C_tl((size_t)B * N, 0.0f);
            for (uint32_t b = 0u; b < B; ++b) {
                for (uint32_t n = 0u; n < N; ++n) {
                    blockIdx = dim3(n, b, 0u); threadIdx = dim3(0u, 0u, 0u);
                    kont_cu_matvec_8dt_0ulp(A.data(), W_ptr, C_mv.data(), B, N, K, (uint32_t)dt, q4_off);
                }
            }
            cu_launch_gemm_tiled(NULL, A.data(), W_ptr, C_tl.data(), B, N, K, (uint32_t)dt, q4_off);
            CHECK(std::memcmp(C_mv.data(), C_tl.data(), (size_t)B * N * sizeof(float)) == 0);
            if (bi == 0) std::memcpy(C_b1_row0.data(), C_tl.data(), (size_t)N * sizeof(float));
            else CHECK(std::memcmp(C_b1_row0.data(), C_tl.data(), (size_t)N * sizeof(float)) == 0);
        }
        std::free(w_raw);
    }

    /* 2. Real POSIX pipe `set_wake_fd` (`cudaLaunchHostFunc`) & `gpu_timeline_stats` / `reset` */
    int pfd[2] = { -1, -1 };
    CHECK(pipe(pfd) == 0);
    CHECK(fcntl(pfd[0], F_SETFL, O_NONBLOCK) == 0);
    CHECK(fcntl(pfd[1], F_SETFL, O_NONBLOCK) == 0);

    kont_model_t *m = kont_model_create_mla_moe(
        1u, 128u, 4u, 32u, 16u, 16u, 4u, 2u, 64u, 64u, 64u, 8u, 202628ULL);
    CHECK(m != NULL);
    kont_arena_t *a = kont_arena_create(32u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng = a ? kont_engine_create("cuda", m, a, 4u, 32u) : NULL;
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 4u, 32u);
    CHECK(a && eng && bc);

    const uint32_t cb_before = g_cuda_stream_mock.host_callbacks;
    const uint32_t el_before = g_cuda_stream_mock.elapsed_queries;
    kont_engine_set_wake_fd(eng, pfd[1]);
    kont_seq_t *s0 = kont_seq_create(a, 4u);
    kont_seq_t *s1 = kont_seq_create(a, 4u);
    CHECK(s0 && s1);

    kont_batch_reset(bc); kont_batch_push(bc, s0, 0u, 3, NULL);
    kont_exec_ticket_t t0 = kont_engine_submit_ticket(eng, bc, 1, 1);
    CHECK(t0.slot_id >= 0);
    kont_batch_reset(bc); kont_batch_push(bc, s1, 0u, 5, NULL); kont_batch_push(bc, s1, 1u, 7, NULL);
    kont_exec_ticket_t t1 = kont_engine_submit_ticket(eng, bc, 1, 1);
    CHECK(t1.slot_id >= 0 && t1.slot_id != t0.slot_id);

    uint8_t wake_bytes[4] = { 0, 0, 0, 0 };
    ssize_t nread = read(pfd[0], wake_bytes, sizeof(wake_bytes));
    CHECK(nread == 2);
    CHECK(g_cuda_stream_mock.host_callbacks >= cb_before + 2u);
    CHECK(kont_engine_await_ticket(eng, t0, bc) == 1);
    CHECK(kont_engine_await_ticket(eng, t1, bc) == 2);

    kont_gpu_timeline_stats_t ts;
    std::memset(&ts, 0, sizeof(ts));
    CHECK(kont_engine_gpu_timeline_stats(eng, &ts) == 1);
    CHECK(ts.cmd_count == 2ULL);
    CHECK(ts.gpu_active_ms_total > 0.0);
    CHECK(ts.gpu_gap_ms_total > 0.0);
    CHECK(std::fabs((ts.gpu_union_active_ms_total + ts.gpu_gap_ms_total) - ts.gpu_window_ms_total) < 1e-6);
    CHECK(std::fabs((ts.gpu_active_ms_total - ts.gpu_union_active_ms_total) - ts.gpu_overlap_ms_total) < 1e-6);
    CHECK(g_cuda_stream_mock.elapsed_queries >= el_before + 4u);

    /* 3. Dual-stream overlapping interval union conservation (`overlap > 0` & `union + gap == window`) */
    kont_engine_gpu_timeline_reset(eng);
    CHECK(kont_engine_gpu_timeline_stats(eng, &ts) == 1);
    CHECK(ts.cmd_count == 0ULL && ts.gpu_active_ms_total == 0.0);

    kont_batch_reset(bc); kont_batch_push(bc, s0, 1u, 4, NULL);
    kont_exec_ticket_t t2 = kont_engine_submit_ticket(eng, bc, 1, 1);
    CHECK(t2.slot_id >= 0);
    g_cuda_stream_mock.next_start_rewind_us = 100ULL;
    kont_batch_reset(bc); kont_batch_push(bc, s1, 2u, 6, NULL);
    kont_exec_ticket_t t3 = kont_engine_submit_ticket(eng, bc, 1, 1);
    CHECK(t3.slot_id >= 0);
    CHECK(kont_engine_await_ticket(eng, t2, bc) == 1);
    CHECK(kont_engine_await_ticket(eng, t3, bc) == 1);
    CHECK(kont_engine_gpu_timeline_stats(eng, &ts) == 1);
    CHECK(ts.cmd_count == 2ULL);
    CHECK(ts.gpu_overlap_ms_total > 0.0);
    CHECK(std::fabs((ts.gpu_union_active_ms_total + ts.gpu_gap_ms_total) - ts.gpu_window_ms_total) < 1e-6);
    CHECK(std::fabs((ts.gpu_active_ms_total - ts.gpu_union_active_ms_total) - ts.gpu_overlap_ms_total) < 1e-6);

    kont_engine_set_wake_fd(eng, -1);
    close(pfd[0]); close(pfd[1]);
    (void)kont_seq_release_all(s0);
    (void)kont_seq_release_all(s1);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    CHECK(g_cuda_stream_mock.live_streams == 0u);
    CHECK(g_cuda_stream_mock.live_events  == 0u);
    CHECK(kont_arena_live_blocks(a) == 0u);
    kont_arena_destroy(a);
    kont_model_destroy(m);

    /* 4. Full-model Hybrid Gated DeltaNet SSM + Parametric 2D Block-Scaled FP8 + Spec Ring on CUDA & CPU (ADR-0029) */
    CHECK(kont_verify_hybrid_ssm_fp8_block_0ulp("cuda") == 1);
    CHECK(kont_verify_hybrid_ssm_fp8_block_0ulp("cpu") == 1);
    CHECK(g_cuda_stream_mock.live_streams == 0u);
    CHECK(g_cuda_stream_mock.live_events  == 0u);
    return 0;
}

static int verify_cuda_flash_gqa_and_mla_bounded_smem(void) {
    /* 1. Constant SMEM budget <= 48 KiB independent of head_dim / r_kv / kv_len (ADR-0032). */
    CHECK(KONT_CU_FLASH_GQA_SMEM_BYTES == 4368u && KONT_CU_FLASH_GQA_SMEM_BYTES <= 49152u);
    CHECK(KONT_CU_FLASH_MLA_SMEM_BYTES == 2320u && KONT_CU_FLASH_MLA_SMEM_BYTES <= 49152u);

    /* 2. Oversized head_dim=320 (>256, non-power-of-two), non-BC-multiple kv_len=37 (16+16+5),
     *    paged COW blocks (tpb=8), across F32/F16/Q8_0 KV slabs + B=1==B=4==B=13 memcmp==0. */
    const uint32_t hd = 320u, nh = 4u, nkvh = 2u, H = nh * hd, KV = nkvh * hd;
    const uint32_t kv_len = 37u, tpb = 8u, max_blks = 6u;
    const uint32_t batches[3] = { 1u, 4u, 13u };
    const kont_dtype_t kv_dts[3] = { KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q8_0 };
    std::vector<float> Q_all(13u * H), K_seq(kv_len * KV), V_seq(kv_len * KV);
    for (size_t i = 0; i < Q_all.size(); ++i) Q_all[i] = 0.25f * std::sin((float)(i * 7u + 1u) * 0.031f);
    for (size_t i = 0; i < K_seq.size(); ++i) K_seq[i] = 0.22f * std::cos((float)(i * 5u + 3u) * 0.023f);
    for (size_t i = 0; i < V_seq.size(); ++i) V_seq[i] = 0.30f * std::sin((float)(i * 3u + 11u) * 0.017f);

    for (int ki = 0; ki < 3; ++ki) {
        const uint32_t kv_dt = (uint32_t)kv_dts[ki];
        const uint32_t slot_b = kont_kv_slot_bytes(KV, kv_dt);
        const uint32_t blk_b  = tpb * slot_b;
        std::vector<uint8_t> slab((size_t)max_blks * blk_b, 0u);
        for (uint32_t t = 0u; t < kv_len; ++t) {
            uint8_t *sp = slab.data() + (size_t)(t / tpb) * blk_b + (size_t)(t % tpb) * slot_b;
            const float *kt = K_seq.data() + (size_t)t * KV;
            const float *vt = V_seq.data() + (size_t)t * KV;
            if (kv_dt == 6u) {
                uint32_t ng = KV >> 5u;
                cu_store_kv_q8_split((int8_t *)sp, (__half *)(sp + 2u * (size_t)KV), kt, KV);
                cu_store_kv_q8_split((int8_t *)(sp + KV), (__half *)(sp + 2u * (size_t)KV + (size_t)ng * sizeof(__half)), vt, KV);
            } else if (kv_dt == 1u) {
                __half *khp = (__half *)sp, *vhp = (__half *)sp + KV;
                for (uint32_t i = 0u; i < KV; ++i) { khp[i] = __float2half(kt[i]); vhp[i] = __float2half(vt[i]); }
            } else {
                std::memcpy(sp, kt, (size_t)KV * sizeof(float));
                std::memcpy(sp + (size_t)KV * sizeof(float), vt, (size_t)KV * sizeof(float));
            }
        }
        std::vector<float> ref_row0(H, 0.0f);
        const double inv_sq = 1.0 / std::sqrt((double)hd);
        for (uint32_t h = 0u; h < nh; ++h) {
            uint32_t kvh = h / (nh / nkvh);
            std::vector<double> sc(kv_len, 0.0);
            double mx = -1e300;
            for (uint32_t t = 0u; t < kv_len; ++t) {
                const uint8_t *sp = slab.data() + (size_t)(t / tpb) * blk_b + (size_t)(t % tpb) * slot_b;
                double s = 0.0;
                for (uint32_t d = 0u; d < hd; ++d)
                    s += (double)Q_all[(size_t)h * hd + d] * (double)cu_read_gqa_kv_elem(sp, KV, kv_dt, 0u, kvh * hd + d);
                sc[t] = s * inv_sq;
                if (sc[t] > mx) mx = sc[t];
            }
            double ls = 0.0;
            for (uint32_t t = 0u; t < kv_len; ++t) { sc[t] = std::exp(sc[t] - mx); ls += sc[t]; }
            for (uint32_t d = 0u; d < hd; ++d) {
                double acc = 0.0;
                for (uint32_t t = 0u; t < kv_len; ++t) {
                    const uint8_t *sp = slab.data() + (size_t)(t / tpb) * blk_b + (size_t)(t % tpb) * slot_b;
                    acc += sc[t] * (double)cu_read_gqa_kv_elem(sp, KV, kv_dt, 1u, kvh * hd + d);
                }
                ref_row0[(size_t)h * hd + d] = (float)(acc / ls);
            }
        }
        std::vector<float> b1_row0(H, 0.0f);
        for (int bi = 0; bi < 3; ++bi) {
            uint32_t B = batches[bi];
            std::vector<int32_t> pt((size_t)B * max_blks, 0);
            std::vector<uint32_t> pos(B, kv_len - 1u);
            for (uint32_t b = 0u; b < B; ++b) {
                pos[b] = (b == 0u) ? (kv_len - 1u) : (uint32_t)(5u + (b * 7u) % (kv_len - 5u));
                for (uint32_t k = 0u; k < max_blks; ++k) pt[(size_t)b * max_blks + k] = (int32_t)k;
            }
            std::vector<float> out((size_t)B * H, 0.0f);
            cu_launch_flash_gqa_0ulp(NULL, Q_all.data(), slab.data(), pt.data(), pos.data(), out.data(),
                                     B, H, KV, nh, nkvh, hd, 0u, tpb, blk_b, slot_b, max_blks, kv_dt);
            float max_diff = 0.0f;
            for (uint32_t i = 0u; i < H; ++i) {
                float d = std::fabs(out[i] - ref_row0[i]);
                if (d > max_diff) max_diff = d;
            }
            CHECK(max_diff < 1e-5f);
            if (bi == 0) std::memcpy(b1_row0.data(), out.data(), (size_t)H * sizeof(float));
            else CHECK(std::memcmp(b1_row0.data(), out.data(), (size_t)H * sizeof(float)) == 0);
        }
    }

    /* 3. Oversized r_kv=640 (>512 DeepSeek-V3!), d_nope=32, d_rope=64, Dense + DSA Top-K=3,
     *    F32/F16/Q8_0 latent slabs vs reference `kont_cu_mla_absorbed_dsa_attn_0ulp` + B=1==B=4 memcmp==0. */
    const uint32_t m_nh = 2u, r_kv = 640u, d_nope = 32u, d_rope = 64u, d_v = 64u, L = r_kv + d_rope;
    const uint32_t m_H = m_nh * d_v, q_hd = d_nope + d_rope;
    std::vector<float> Qm(4u * m_nh * q_hd), Wuk(m_nh * d_nope * r_kv), Wuv(m_nh * d_v * r_kv), Lat(kv_len * L);
    for (size_t i = 0; i < Qm.size(); ++i)  Qm[i]  = 0.18f * std::sin((float)(i * 5u + 2u) * 0.029f);
    for (size_t i = 0; i < Wuk.size(); ++i) Wuk[i] = 0.05f * std::cos((float)(i * 3u + 1u) * 0.013f);
    for (size_t i = 0; i < Wuv.size(); ++i) Wuv[i] = 0.04f * std::sin((float)(i * 7u + 3u) * 0.011f);
    for (size_t i = 0; i < Lat.size(); ++i) Lat[i] = 0.20f * std::cos((float)(i * 11u + 5u) * 0.019f);

    for (int ki = 0; ki < 3; ++ki) {
        const uint32_t kv_dt = (uint32_t)kv_dts[ki];
        const uint32_t slot_b = kont_mla_slot_bytes(L, kv_dt);
        const uint32_t blk_b  = tpb * slot_b;
        std::vector<uint8_t> slab((size_t)max_blks * blk_b, 0u);
        for (uint32_t t = 0u; t < kv_len; ++t) {
            uint8_t *sp = slab.data() + (size_t)(t / tpb) * blk_b + (size_t)(t % tpb) * slot_b;
            const float *lt = Lat.data() + (size_t)t * L;
            if (kv_dt == 6u) {
                cu_store_kv_q8_split((int8_t *)sp, (__half *)(sp + L), lt, L);
            } else if (kv_dt == 1u) {
                __half *hp = (__half *)sp;
                for (uint32_t i = 0u; i < L; ++i) hp[i] = __float2half(lt[i]);
            } else {
                std::memcpy(sp, lt, (size_t)L * sizeof(float));
            }
        }
        for (uint32_t topk_i = 0u; topk_i < 2u; ++topk_i) {
            const uint32_t topk = (topk_i == 0u) ? 0u : 3u;
            std::vector<float> b1_out(m_H, 0.0f);
            for (uint32_t B : { 1u, 4u }) {
                std::vector<int32_t> pt((size_t)B * max_blks, 0);
                std::vector<uint32_t> pos(B, kv_len - 1u);
                for (uint32_t b = 0u; b < B; ++b) {
                    pos[b] = (b == 0u) ? (kv_len - 1u) : (uint32_t)(10u + b * 5u);
                    for (uint32_t k = 0u; k < max_blks; ++k) pt[(size_t)b * max_blks + k] = (int32_t)k;
                }
                std::vector<float> out_f((size_t)B * m_H, 0.0f), out_ref((size_t)B * m_H, 0.0f);
                std::vector<float> qabs((size_t)B * m_nh * r_kv), olat((size_t)B * m_nh * r_kv), bsc((size_t)B * m_nh * max_blks);
                std::vector<uint8_t> bsel((size_t)B * m_nh * max_blks);
                kont_cu_mla_params_t mp = { 0,0,0,0, B, m_H, m_nh, r_kv, d_nope, d_rope, d_v, L,
                                            0u, tpb, max_blks, blk_b, slot_b, kv_dt, 1u, topk,
                                            0u, 0u, 0u, 0u, 10000.0f, 1e-6f };
                cu_launch_flash_mla_dsa_0ulp(NULL, Qm.data(), (const uint8_t *)Wuk.data(), (const uint8_t *)Wuv.data(),
                                             pos.data(), pt.data(), slab.data(), out_f.data(),
                                             qabs.data(), olat.data(), bsc.data(), bsel.data(), mp);
                if (B == 1u) {
                    for (uint32_t h = 0u; h < m_nh; ++h) {
                        blockIdx = dim3(h, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
                        kont_cu_mla_absorbed_dsa_attn_0ulp(Qm.data(), (const uint8_t *)Wuk.data(), (const uint8_t *)Wuv.data(),
                                                           pos.data(), pt.data(), slab.data(), out_ref.data(),
                                                           qabs.data(), olat.data(), bsc.data(), bsel.data(), mp);
                    }
                    float max_diff = 0.0f;
                    for (uint32_t i = 0u; i < m_H; ++i) {
                        float d = std::fabs(out_f[i] - out_ref[i]);
                        if (d > max_diff) max_diff = d;
                    }
                    CHECK(max_diff < 1e-5f);
                    std::memcpy(b1_out.data(), out_f.data(), (size_t)m_H * sizeof(float));
                } else {
                    CHECK(std::memcmp(b1_out.data(), out_f.data(), (size_t)m_H * sizeof(float)) == 0);
                }
            }
        }
    }
    return 0;
}

#endif /* KONT_VERIFY_CUDA_FRONTIER_CI_CUH */
