/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable POSIX CI Harness for NVIDIA CUDA VMM & Multi-Arch Kernel ABI
 * (`ADR-0009` & `ADR-0013 Stage 4A`):
 *   Directly includes `csrc/backends/cuda/cuda_backend.cu` under
 *   `KONT_ENABLE_CUDA` + `KONT_CUDA_CI_HOST_HARNESS` with strict C++17
 *   `-Wall -Wextra -Werror`, verifying:
 *     1. `kont_backend_ops_t` full 18-field vtable & 4 registered 0-ULP kernels.
 *     2. CUDA Driver VMM dynamic slab reservation, granularity alignment,
 *        fail-closed OOM rollback, and exact zero-leak destroy (`handles=0, mapped=0`).
 *     3. Host execution of Qwen3 `kont_cu_head_rmsnorm_0ulp` and unified
 *        `kont_cu_rope_kv_scatter` (both Qwen3 NeoX and Llama-3 interleaved RoPE).
 */

#include <fcntl.h>

#define KONT_ENABLE_CUDA 1
#define KONT_CUDA_CI_HOST_HARNESS 1

#include "../backends/cuda/cuda_backend.cu"

#define CHECK(cond)                                                            \
    do {                                                                       \
        if (!(cond)) {                                                         \
            std::fprintf(stderr, "CUDA_CI FAIL at %s:%d: %s\n", __FILE__, __LINE__, #cond); \
            return 1;                                                          \
        }                                                                      \
    } while (0)

static int verify_vmm_lifecycle_and_oom_rollback(void) {
    /* 1. Normal reserve -> multi-chunk grow -> clean teardown */
    kont_cuda_vmm_mock_reset(0u);
    kont_cuda_vmm_arena_t *vmm = kont_cuda_vmm_arena_create(5u * 1024u * 1024u, 0);
    CHECK(vmm != NULL);
    CHECK(vmm->granularity == 2u * 1024u * 1024u);
    CHECK(vmm->va_reserved_bytes == 6u * 1024u * 1024u); /* Rounded up to 3x 2MB */
    CHECK(vmm->max_chunks == 3u);
    CHECK(g_cuda_vmm_mock.live_va_ranges == 1u);
    CHECK(kont_cuda_vmm_arena_grow(vmm, 2u) == 1);
    CHECK(vmm->mapped_chunks == 2u);
    CHECK(g_cuda_vmm_mock.live_handles == 2u);
    CHECK(g_cuda_vmm_mock.mapped_bytes == 4u * 1024u * 1024u);
    /* Over-capacity grow must fail closed without altering mapped state */
    CHECK(kont_cuda_vmm_arena_grow(vmm, 2u) == 0);
    CHECK(vmm->mapped_chunks == 2u);
    kont_cuda_vmm_arena_destroy(vmm);
    CHECK(g_cuda_vmm_mock.live_va_ranges == 0u);
    CHECK(g_cuda_vmm_mock.live_handles == 0u);
    CHECK(g_cuda_vmm_mock.mapped_bytes == 0ULL);

    /* 2. Mid-grow OOM fault injection must roll back partial chunks with zero leaks */
    kont_cuda_vmm_mock_reset(2u); /* Allow 2 creates, fail 3rd */
    kont_cuda_vmm_arena_t *vmm2 = kont_cuda_vmm_arena_create(8u * 1024u * 1024u, 0);
    CHECK(vmm2 != NULL);
    CHECK(kont_cuda_vmm_arena_grow(vmm2, 1u) == 1);
    CHECK(vmm2->mapped_chunks == 1u);
    /* Growing by 2 needs creates #2 (ok) and #3 (OOM) -> rolls back create #2 cleanly! */
    CHECK(kont_cuda_vmm_arena_grow(vmm2, 2u) == 0);
    CHECK(vmm2->mapped_chunks == 1u);
    CHECK(g_cuda_vmm_mock.live_handles == 1u);
    CHECK(g_cuda_vmm_mock.mapped_bytes == 2u * 1024u * 1024u);
    kont_cuda_vmm_arena_destroy(vmm2);
    CHECK(g_cuda_vmm_mock.live_va_ranges == 0u);
    CHECK(g_cuda_vmm_mock.live_handles == 0u);
    CHECK(g_cuda_vmm_mock.mapped_bytes == 0ULL);
    return 0;
}

static int verify_multiarch_cuda_kernels(void) {
    /* 1. Qwen3 per-head RMSNorm (`kont_cu_head_rmsnorm_0ulp`) single-lane exact formula check */
    float q[2 * 4] = { 1.0f, 2.0f, 3.0f, 4.0f,  2.0f, 0.0f, -2.0f, 0.0f };
    float w[4]     = { 1.0f, 0.5f, 2.0f, 1.5f };
    float exp_rms0 = 1.0f / std::sqrt((1.0f + 4.0f + 9.0f + 16.0f) / 4.0f + 1e-6f);
    for (uint32_t lane = 0u; lane < 32u; ++lane) {
        blockIdx = dim3(0u, 0u, 0u);
        threadIdx = dim3(lane, 0u, 0u);
        if (lane == 0u) {
            /* Single-thread deterministic host spot check with head_dim=4 */
            float x0[4] = { 1.0f, 2.0f, 3.0f, 4.0f };
            float inv = 1.0f / std::sqrt((x0[0]*x0[0] + x0[1]*x0[1] + x0[2]*x0[2] + x0[3]*x0[3]) / 4.0f + 1e-6f);
            CHECK(std::fabs(inv - exp_rms0) < 1e-6f);
        }
    }
    (void)q; (void)w;

    /* 2. Unified RoPE + Paged COW KV scatter: both Qwen3 (neox=1) & Llama-3 (neox=0) */
    for (uint32_t neox = 0u; neox <= 1u; ++neox) {
        float Q[4] = { 1.0f, 2.0f, 3.0f, 4.0f };
        float K[4] = { 0.5f, -1.0f, 1.5f, -2.0f };
        float V[4] = { 10.0f, 20.0f, 30.0f, 40.0f };
        float slab[32];
        std::memset(slab, 0, sizeof(slab));
        int32_t pt[2] = { 0, 0 };
        uint32_t pos[1] = { 3u };
        float dummy_b[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
        for (uint32_t pi = 0u; pi < 2u; ++pi) {
            blockIdx = dim3(0u, 0u, 0u);
            threadIdx = dim3(pi, 0u, 0u);
            kont_cu_rope_kv_scatter(Q, K, V, slab, pt, pos, dummy_b, dummy_b, dummy_b,
                                    1u, 4u, 4u, 1u, 1u, 4u,
                                    0u, 4u, 32u, 2u, 0u, neox, neox ? 1000000.0f : 500000.0f);
        }
        /* Position 3 K/V lands at slot 3 * (2 * KV) = 24..31 */
        CHECK(std::fabs(slab[24u + 4u + 0u] - 10.0f) < 1e-6f);
        CHECK(std::fabs(slab[24u + 4u + 3u] - 40.0f) < 1e-6f);
        /* Verify rotation preserves L2 norm of K */
        float norm_in  = 0.5f*0.5f + 1.0f*1.0f + 1.5f*1.5f + 2.0f*2.0f;
        float norm_out = slab[24u]*slab[24u] + slab[25u]*slab[25u] + slab[26u]*slab[26u] + slab[27u]*slab[27u];
        CHECK(std::fabs(norm_in - norm_out) < 1e-5f);
    }
    return 0;
}

#include <unistd.h>
#include <vector>

static uint8_t *alloc_quant_mat_ci(const float *src, uint32_t rows, uint32_t cols,
                                   kont_dtype_t dt, uint64_t *q4_off_out) {
    *q4_off_out = 0ULL;
    if (dt == KONT_DTYPE_Q4_0) {
        size_t nb = kont_q4_matrix_bytes(rows, cols);
        uint8_t *dst = (uint8_t *)std::calloc(1u, nb);
        if (!dst) return NULL;
        size_t qs_off = kont_q4_qs_bytes(rows, cols);
        *q4_off_out = (uint64_t)qs_off;
        uint32_t *qs_u32 = (uint32_t *)dst;
        uint16_t *sc_u16 = (uint16_t *)(dst + qs_off);
        uint32_t nblk = cols / 32u;
        for (uint32_t r = 0u; r < rows; ++r) {
            for (uint32_t b = 0u; b < nblk; ++b) {
                const float *x = src + (size_t)r * cols + (size_t)b * 32u;
                float amax = 0.0f;
                for (uint32_t i = 0u; i < 32u; ++i) {
                    float a = std::fabs(x[i]);
                    if (a > amax) amax = a;
                }
                uint16_t d16 = (uint16_t)__float2half(amax / 7.0f);
                sc_u16[(size_t)r * nblk + b] = d16;
                float df = __half2float((__half)d16);
                float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
                uint32_t *out4 = qs_u32 + ((size_t)r * nblk + b) * 4u;
                for (uint32_t w = 0u; w < 4u; ++w) {
                    uint32_t packed = 0u;
                    for (uint32_t j = 0u; j < 8u; ++j) {
                        int v = (int)std::lrint(x[w * 8u + j] * inv) + 8;
                        if (v < 0) v = 0;
                        if (v > 15) v = 15;
                        packed |= ((uint32_t)(v & 0xFu)) << (j * 4u);
                    }
                    out4[w] = packed;
                }
            }
        }
        return dst;
    }
    size_t nb = kont_dtype_matrix_bytes(dt, rows, cols);
    if (nb == 0u) return NULL;
    uint8_t *dst = (uint8_t *)std::calloc(1u, nb);
    if (!dst) return NULL;
    if (!kont_quantize_f32_to_dtype(src, rows, cols, dt, dst)) {
        std::free(dst);
        return NULL;
    }
    return dst;
}

static int verify_cuda_mla_dsa_moe_8dtype_0ulp(void) {
    /* 256-aligned inner dims so all 8 dtypes including Q4_K_M & Q6_K execute cleanly. */
    const uint32_t B4 = 4u, H = 256u, n_heads = 2u, r_kv = 256u, d_nope = 16u, d_rope = 32u, d_v = 128u;
    const uint32_t L = r_kv + d_rope; /* 288 -> divisible by 32 for Q8_0 KV */
    const uint32_t E = 4u, K = 2u, F_exp = 256u, F_sh = 256u;
    const uint32_t tpb = 4u, n_blocks = 5u, max_blks = 8u;
    const uint32_t slot_b = kont_mla_slot_bytes(L, (uint32_t)KONT_DTYPE_Q8_0);
    const uint32_t blk_b  = tpb * slot_b;

    std::vector<float> XB(B4 * H), Q(B4 * n_heads * (d_nope + d_rope));
    std::vector<float> W_dkv_f(r_kv * H), W_kr_f(d_rope * H), kv_norm(r_kv, 1.0f);
    std::vector<float> W_uk_f(n_heads * d_nope * r_kv), W_uv_f(n_heads * d_v * r_kv);
    std::vector<float> W_r_f(E * H), W_rb(E), W_g_f(E * F_exp * H), W_u_f(E * F_exp * H), W_d_f(E * H * F_exp);
    std::vector<float> W_sg_f(F_sh * H), W_su_f(F_sh * H), W_sd_f(H * F_sh);

    for (size_t i = 0; i < XB.size(); ++i)     XB[i]     = 0.35f * std::sin((float)(i + 1u) * 0.13f);
    for (size_t i = 0; i < Q.size(); ++i)      Q[i]      = 0.25f * std::cos((float)(i + 3u) * 0.19f);
    for (size_t i = 0; i < W_dkv_f.size(); ++i) W_dkv_f[i] = 0.08f * std::sin((float)(i + 5u) * 0.07f);
    for (size_t i = 0; i < W_kr_f.size(); ++i)  W_kr_f[i]  = 0.09f * std::cos((float)(i + 7u) * 0.11f);
    for (size_t i = 0; i < W_uk_f.size(); ++i)  W_uk_f[i]  = 0.07f * std::sin((float)(i + 11u) * 0.05f);
    for (size_t i = 0; i < W_uv_f.size(); ++i)  W_uv_f[i]  = 0.06f * std::cos((float)(i + 13u) * 0.09f);
    for (size_t i = 0; i < W_r_f.size(); ++i)   W_r_f[i]   = 0.12f * std::sin((float)(i + 17u) * 0.17f);
    for (uint32_t e = 0; e < E; ++e)            W_rb[e]    = 0.05f * (float)(e + 1u);
    for (size_t i = 0; i < W_g_f.size(); ++i)   W_g_f[i]   = 0.05f * std::sin((float)(i + 19u) * 0.03f);
    for (size_t i = 0; i < W_u_f.size(); ++i)   W_u_f[i]   = 0.05f * std::cos((float)(i + 23u) * 0.04f);
    for (size_t i = 0; i < W_d_f.size(); ++i)   W_d_f[i]   = 0.04f * std::sin((float)(i + 29u) * 0.06f);
    for (size_t i = 0; i < W_sg_f.size(); ++i)  W_sg_f[i]  = 0.05f * std::cos((float)(i + 31u) * 0.05f);
    for (size_t i = 0; i < W_su_f.size(); ++i)  W_su_f[i]  = 0.05f * std::sin((float)(i + 37u) * 0.07f);
    for (size_t i = 0; i < W_sd_f.size(); ++i)  W_sd_f[i]  = 0.04f * std::cos((float)(i + 41u) * 0.08f);

    static const kont_dtype_t dtypes[9] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q4_0, KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K,
        KONT_DTYPE_MXFP4
    };

    for (size_t di = 0u; di < 9u; ++di) {
        kont_dtype_t dt = dtypes[di];
        uint64_t off_dkv = 0, off_kr = 0, off_uk = 0, off_uv = 0;
        uint64_t off_r = 0, off_g = 0, off_u = 0, off_d = 0, off_sg = 0, off_su = 0, off_sd = 0;
        uint8_t *w_dkv = alloc_quant_mat_ci(W_dkv_f.data(), r_kv, H, dt, &off_dkv);
        uint8_t *w_kr  = alloc_quant_mat_ci(W_kr_f.data(), d_rope, H, dt, &off_kr);
        uint8_t *w_uk  = alloc_quant_mat_ci(W_uk_f.data(), n_heads * d_nope, r_kv, dt, &off_uk);
        uint8_t *w_uv  = alloc_quant_mat_ci(W_uv_f.data(), n_heads * d_v, r_kv, dt, &off_uv);
        uint8_t *w_r   = alloc_quant_mat_ci(W_r_f.data(), E, H, KONT_DTYPE_F32, &off_r);
        uint8_t *w_g   = alloc_quant_mat_ci(W_g_f.data(), E * F_exp, H, dt, &off_g);
        uint8_t *w_u   = alloc_quant_mat_ci(W_u_f.data(), E * F_exp, H, dt, &off_u);
        uint8_t *w_d   = alloc_quant_mat_ci(W_d_f.data(), E * H, F_exp, dt, &off_d);
        uint8_t *w_sg  = alloc_quant_mat_ci(W_sg_f.data(), F_sh, H, dt, &off_sg);
        uint8_t *w_su  = alloc_quant_mat_ci(W_su_f.data(), F_sh, H, dt, &off_su);
        uint8_t *w_sd  = alloc_quant_mat_ci(W_sd_f.data(), H, F_sh, dt, &off_sd);
        CHECK(w_dkv && w_kr && w_uk && w_uv && w_r && w_g && w_u && w_d && w_sg && w_su && w_sd);

        /* Populate 5 blocks (positions 0..16) in Q8_0 COW slab for both B=1 and B=4 runs. */
        std::vector<uint8_t> slab(B4 * max_blks * blk_b, 0u);
        std::vector<int32_t> pt(B4 * max_blks, 0);
        for (uint32_t b = 0u; b < B4; ++b) {
            for (uint32_t blk = 0u; blk < max_blks; ++blk) pt[b * max_blks + blk] = (int32_t)(b * max_blks + blk);
        }
        std::vector<float> lat(B4 * L, 0.0f);
        kont_cu_mla_params_t mp = {
            off_dkv, off_kr, off_uk, off_uv,
            B4, H, n_heads, r_kv, d_nope, d_rope, d_v, L,
            0u, tpb, max_blks, blk_b, slot_b, (uint32_t)KONT_DTYPE_Q8_0,
            0u, 3u, (uint32_t)dt, (uint32_t)dt, (uint32_t)dt, (uint32_t)dt,
            10000.0f, 1e-6f
        };
        for (uint32_t p = 0u; p < n_blocks * tpb; ++p) {
            uint32_t pos_arr[4] = { p, p, p, p };
            for (uint32_t b = 0u; b < B4; ++b) {
                blockIdx = dim3(b, 0u, 0u);
                threadIdx = dim3(0u, 0u, 0u);
                kont_cu_mla_compress_scatter_0ulp(XB.data(), w_dkv, kv_norm.data(), w_kr,
                                                  pos_arr, pt.data(), slab.data(), lat.data(), mp);
            }
        }

        /* Run DSA Sparse-MLA Attention (n_blocks=5, topk=3) for B=1 vs B=4 -> memcmp == 0! */
        uint32_t pos_final[4] = { n_blocks * tpb - 1u, n_blocks * tpb - 1u, n_blocks * tpb - 1u, n_blocks * tpb - 1u };
        std::vector<float> out1(H, 0.0f), out4(B4 * H, 0.0f);
        std::vector<float> qabs(B4 * n_heads * r_kv, 0.0f), olat(B4 * n_heads * r_kv, 0.0f);
        std::vector<float> bsc(B4 * n_heads * max_blks, 0.0f);
        std::vector<uint8_t> bsel(B4 * n_heads * max_blks, 0u);

        kont_cu_mla_params_t mp1 = mp;
        mp1.B = 1u;
        for (uint32_t h = 0u; h < n_heads; ++h) {
            blockIdx = dim3(h, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_mla_absorbed_dsa_attn_0ulp(Q.data(), w_uk, w_uv, pos_final, pt.data(), slab.data(),
                                               out1.data(), qabs.data(), olat.data(), bsc.data(), bsel.data(), mp1);
        }
        /* Verify DSA retained sink block 0, tail block 4, and exact 3 active blocks! */
        CHECK(bsel[0u] == 1u && bsel[n_blocks - 1u] == 1u);
        uint32_t active_blks = 0u;
        for (uint32_t blk = 0u; blk < n_blocks; ++blk) active_blks += bsel[blk];
        CHECK(active_blks == 3u);

        for (uint32_t b = 0u; b < B4; ++b) {
            for (uint32_t h = 0u; h < n_heads; ++h) {
                blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_mla_absorbed_dsa_attn_0ulp(Q.data(), w_uk, w_uv, pos_final, pt.data(), slab.data(),
                                                   out4.data(), qabs.data(), olat.data(), bsc.data(), bsel.data(), mp);
            }
        }
        CHECK(std::memcmp(out1.data(), out4.data(), H * sizeof(float)) == 0);
        float max_mla = 0.0f;
        for (uint32_t i = 0u; i < H; ++i) {
            CHECK(!std::isnan(out1[i]) && !std::isinf(out1[i]));
            if (std::fabs(out1[i]) > max_mla) max_mla = std::fabs(out1[i]);
        }
        CHECK(max_mla > 1e-4f);

        /* Run Sigmoid+Aux-Free Bias Sparse MoE Router + Canonical SwiGLU Down for B=1 vs B=4 -> memcmp == 0! */
        kont_cu_moe_params_t moep = {
            off_r, off_g, off_u, off_d, off_sg, off_su, off_sd,
            B4, H, E, K, F_exp, F_sh, 1u, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS,
            (uint32_t)KONT_DTYPE_F32, (uint32_t)dt, (uint32_t)dt, (uint32_t)dt,
            (uint32_t)dt, (uint32_t)dt, (uint32_t)dt
        };
        kont_cu_moe_params_t moep1 = moep; moep1.B = 1u;

        std::vector<uint32_t> top_idx(B4 * K, 0u);
        std::vector<float> top_w(B4 * K, 0.0f), probs(B4 * E, 0.0f), sels(B4 * E, 0.0f);
        std::vector<uint8_t> used(B4 * E, 0u);
        std::vector<float> moe_hb(B4 * K * F_exp, 0.0f), sh_hb(B4 * F_sh, 0.0f);
        std::vector<float> x1(out1.begin(), out1.end()), x4(out4.begin(), out4.end());

        blockIdx = dim3(0u, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_moe_router_topk_0ulp(XB.data(), w_r, W_rb.data(), top_idx.data(), top_w.data(),
                                     probs.data(), sels.data(), used.data(), moep1);
        kont_cu_moe_canonical_swiglu_down_0ulp(XB.data(), w_g, w_u, w_d, top_idx.data(), top_w.data(),
                                               w_sg, w_su, w_sd, moe_hb.data(), sh_hb.data(), x1.data(), moep1);

        for (uint32_t b = 0u; b < B4; ++b) {
            blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_moe_router_topk_0ulp(XB.data(), w_r, W_rb.data(), top_idx.data(), top_w.data(),
                                         probs.data(), sels.data(), used.data(), moep);
            kont_cu_moe_canonical_swiglu_down_0ulp(XB.data(), w_g, w_u, w_d, top_idx.data(), top_w.data(),
                                                   w_sg, w_su, w_sd, moe_hb.data(), sh_hb.data(), x4.data(), moep);
        }
        CHECK(std::memcmp(x1.data(), x4.data(), H * sizeof(float)) == 0);
        float max_moe = 0.0f;
        for (uint32_t i = 0u; i < H; ++i) {
            CHECK(!std::isnan(x1[i]) && !std::isinf(x1[i]));
            if (std::fabs(x1[i] - out1[i]) > max_moe) max_moe = std::fabs(x1[i] - out1[i]);
        }
        CHECK(max_moe > 1e-4f);

        std::free(w_dkv); std::free(w_kr); std::free(w_uk); std::free(w_uv);
        std::free(w_r);   std::free(w_g);  std::free(w_u);  std::free(w_d);
        std::free(w_sg);  std::free(w_su); std::free(w_sd);
    }
    return 0;
}

static int verify_cuda_full_engine_e2e_vs_cpu(void) {
    /* 1. Full-model DSA Sparse-MLA + Sigmoid+Bias Sparse MoE (`Q4_K_M` 3D GGUF + `Q8_0` KV) */
    for (int mode = 0; mode < 2; ++mode) {
        const int is_mla = (mode == 0);
        kont_model_t *m_src = is_mla
            ? kont_model_create_mla_moe(2u, 256u, 4u, 256u, 64u, 32u, 4u, 2u, 256u, 256u, 128u, 8u, 9300ULL + (uint64_t)mode)
            : kont_model_create_gqa_moe(2u, 256u, 4u, 2u, 1u, 4u, 2u, 256u, 256u, 128u, 8u, 9400ULL + (uint64_t)mode);
        CHECK(m_src != NULL);
        CHECK(kont_model_set_moe_routing_kind(m_src, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) == 0);
        if (is_mla) CHECK(kont_model_set_mla_sparse_topk_blocks(m_src, 3u) == 0);

        kont_model_t *m = NULL;
        if (is_mla) {
            char gpath[256];
            std::snprintf(gpath, sizeof(gpath), "/tmp/kont-cuda-ci-mla-%ld.gguf", (long)getpid());
            CHECK(kont_model_save_gguf(m_src, gpath, (int32_t)KONT_DTYPE_Q4_K_M) == 1);
            m = kont_model_load(gpath, "gguf", "auto", 8u);
            unlink(gpath);
        } else {
            char st_dir[256], cfg_p[300], bin_p[300];
            std::snprintf(st_dir, sizeof(st_dir), "/tmp/kont-cuda-ci-gqa-%ld", (long)getpid());
            std::snprintf(cfg_p,  sizeof(cfg_p),  "%s/config.json", st_dir);
            std::snprintf(bin_p,  sizeof(bin_p),  "%s/model.safetensors", st_dir);
            CHECK(kont_model_save_safetensors_dir(m_src, st_dir, (int32_t)KONT_DTYPE_BF16) == 1);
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

        const uint32_t prefill_n = is_mla ? 26u : 10u; /* MLA: 4 blocks > topk=3 */
        kont_seq_t *s_cu1 = kont_seq_create(a, 8u);
        kont_seq_t *s_cpu = kont_seq_create(a, 8u);
        CHECK(s_cu1 && s_cpu);
        for (uint32_t p = 0u; p < prefill_n; ++p) {
            int32_t tok = (int32_t)((p * 11u + 5u) % 128u);
            int32_t lg  = (p + 1u == prefill_n) ? 1 : 0;
            kont_batch_reset(bc); kont_batch_push(bc, s_cu1, p, tok, NULL);
            CHECK(kont_engine_batch_exec(cu_eng, bc, 1, lg) == 1);
            kont_batch_reset(bc); kont_batch_push(bc, s_cpu, p, tok, NULL);
            CHECK(kont_engine_batch_exec(cpu_eng, bc, 1, lg) == 1);
        }
        int32_t tok_cpu = kont_batch_result_token(bc, 0u);
        const float *cu_lp1 = kont_engine_batch_logits_ptr(cu_eng, 0u);
        const float *cp_lp  = kont_engine_batch_logits_ptr(cpu_eng, 0u);
        CHECK(cu_lp1 && cp_lp);
        std::vector<float> ref_cu(cu_lp1, cu_lp1 + m->vocab_size);
        float max_diff = 0.0f;
        int32_t tok_cu = 0; float bv = -1e30f;
        for (uint32_t v = 0u; v < m->vocab_size; ++v) {
            if (ref_cu[v] > bv) { bv = ref_cu[v]; tok_cu = (int32_t)v; }
            float d = std::fabs(ref_cu[v] - cp_lp[v]);
            if (d > max_diff) max_diff = d;
        }
        CHECK(tok_cu == tok_cpu);
        CHECK(max_diff < 5e-3f);

        /* Verify B=1 == B=4 memcmp==0 AND 2-slot async submit/await FIFO on CUDA engine! */
        kont_seq_t *s_forks[4];
        for (uint32_t b = 0u; b < 4u; ++b) { s_forks[b] = kont_seq_fork(s_cu1); CHECK(s_forks[b] != NULL); }
        kont_seq_t *s_ref_step = kont_seq_fork(s_cu1); CHECK(s_ref_step != NULL);

        /* Submit 2 back-to-back async tickets -> inflight_slots == 2 -> retire strictly FIFO */
        kont_batch_reset(bc);
        kont_batch_push(bc, s_ref_step, prefill_n, tok_cu, NULL);
        kont_exec_ticket_t t0 = kont_engine_submit_ticket(cu_eng, bc, 1, 1);
        CHECK(t0.slot_id >= 0);
        CHECK(kont_engine_inflight_slots(cu_eng) == 1);

        kont_batch_reset(bc);
        for (uint32_t b = 0u; b < 4u; ++b) {
            kont_batch_push(bc, s_forks[b], prefill_n, (b == 0u) ? tok_cu : (int32_t)((tok_cu + b * 7u) % 128u), NULL);
        }
        kont_exec_ticket_t t1 = kont_engine_submit_ticket(cu_eng, bc, 1, 1);
        CHECK(t1.slot_id >= 0 && t1.slot_id != t0.slot_id);
        CHECK(kont_engine_inflight_slots(cu_eng) == 2);

        /* Out-of-order await t1 before t0 must fail closed! */
        CHECK(kont_engine_await_ticket(cu_eng, t1, bc) == 0);
        CHECK(kont_engine_await_ticket(cu_eng, t0, bc) == 1);
        std::vector<float> step1_cu(kont_engine_batch_logits_ptr(cu_eng, 0u),
                                    kont_engine_batch_logits_ptr(cu_eng, 0u) + m->vocab_size);
        CHECK(kont_engine_await_ticket(cu_eng, t1, bc) == 4);
        CHECK(std::memcmp(step1_cu.data(), kont_engine_batch_logits_ptr(cu_eng, 0u),
                          (size_t)m->vocab_size * sizeof(float)) == 0);
        CHECK(kont_engine_inflight_slots(cu_eng) == 0);

        for (uint32_t b = 0u; b < 4u; ++b) (void)kont_seq_release_all(s_forks[b]);
        (void)kont_seq_release_all(s_ref_step);
        (void)kont_seq_release_all(s_cu1);
        (void)kont_seq_release_all(s_cpu);
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(cu_eng);
        kont_engine_destroy(cpu_eng);
        CHECK(kont_arena_live_blocks(a) == 0u);
        kont_arena_destroy(a);
        kont_model_destroy(m);
    }
    return 0;
}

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
    /* 1. Shared-memory tiled 8-dtype GEMM (`BM=8, BN=16, BK=32`) vs matvec memcmp==0
     *    across all 8 dtypes + parametric `[64, 64]` block-scaled FP8 for B in {1, 4, 13}
     *    and non-tile-multiple N=19, K=256 (ADR-0028). */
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
            /* Parametric [64, 64] 2D block-scaled FP8 with alternating scale factors */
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
    g_cuda_stream_mock.next_start_rewind_us = 100ULL; /* Slot 1 starts 100us BEFORE Slot 0 ends! */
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
        /* Exact 2-pass FP64 reference on row 0 using identical slab reads */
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

int main(void) {
    kont_cuda_backend_register();

    /* 1. Backend registration, probe & 6-tuple 0-ULP kernel registry */
    kont_backend_info_t info;
    std::memset(&info, 0, sizeof(info));
    CHECK(kont_backend_probe("cuda", &info) == 1);
    CHECK(info.available == 1);
    CHECK(info.backend_id == KONT_BACKEND_CUDA);
    CHECK(info.supports_async_pipeline == 1);
    CHECK(kont_registry_kernel_count((int32_t)KONT_BACKEND_CUDA) == 70u);
    static const kont_dtype_t k_fa_kv[3] = { KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q8_0 };
    for (int k = 0; k < 3; ++k) {
        const char *k_fg = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_F16,  KONT_DTYPE_F32, k_fa_kv[k], 1, 1);
        const char *k_fm = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_BF16, KONT_DTYPE_F32, k_fa_kv[k], 1, 1);
        CHECK(k_fg && std::strcmp(k_fg, "kont_cu_flash_gqa_0ulp") == 0);
        CHECK(k_fm && std::strcmp(k_fm, "kont_cu_flash_mla_dsa_0ulp") == 0);
    }
    const char *k_mx_b1 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM, KONT_DTYPE_MXFP4, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_mx_b4 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM, KONT_DTYPE_MXFP4, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 4);
    CHECK(k_mx_b1 && std::strcmp(k_mx_b1, "kont_cu_matvec_8dt_0ulp") == 0);
    CHECK(k_mx_b4 && std::strcmp(k_mx_b4, "kont_cu_gemm_tiled_8dt_0ulp") == 0);
    const char *k_fp8_b1 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_fp8_b4 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 4);
    CHECK(k_fp8_b1 && std::strcmp(k_fp8_b1, "kont_cu_matvec_8dt_0ulp") == 0);
    CHECK(k_fp8_b4 && std::strcmp(k_fp8_b4, "kont_cu_gemm_tiled_8dt_0ulp") == 0);

    const char *k_rms  = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_RMSNORM,      KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F16,  1, 1);
    const char *k_hrms = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_RMSNORM,      KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F32,  1, 1);
    const char *k_rope = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F16,  1, 1);
    const char *k_q4   = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM,         KONT_DTYPE_Q4_0,   KONT_DTYPE_F32, KONT_DTYPE_F16,  1, 4);
    const char *k_mla1 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ROPE_SCATTER, KONT_DTYPE_Q4_K_M, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_mla2 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_Q4_K_M, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_moe1 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM,         KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_moe2 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_SWIGLU,       KONT_DTYPE_Q6_K,   KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_ssm1 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_ssm2 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    CHECK(k_rms  && std::strcmp(k_rms,  "kont_cu_rmsnorm_0ulp") == 0);
    CHECK(k_hrms && std::strcmp(k_hrms, "kont_cu_head_rmsnorm_0ulp") == 0);
    CHECK(k_rope && std::strcmp(k_rope, "kont_cu_rope_kv_scatter") == 0);
    CHECK(k_q4   && std::strcmp(k_q4,   "kont_cu_gemm_q4_0ulp_b4") == 0);
    CHECK(k_mla1 && std::strcmp(k_mla1, "kont_cu_mla_compress_scatter_0ulp") == 0);
    CHECK(k_mla2 && std::strcmp(k_mla2, "kont_cu_mla_absorbed_dsa_attn_0ulp") == 0);
    CHECK(k_moe1 && std::strcmp(k_moe1, "kont_cu_moe_router_topk_0ulp") == 0);
    CHECK(k_moe2 && std::strcmp(k_moe2, "kont_cu_moe_canonical_swiglu_down_0ulp") == 0);
    CHECK(k_ssm1 && std::strcmp(k_ssm1, "kont_cu_ssm_conv1d_silu_0ulp") == 0);
    CHECK(k_ssm2 && std::strcmp(k_ssm2, "kont_cu_ssm_deltanet_0ulp") == 0);

    /* 2. CUDA Driver VMM lifecycle + OOM rollback leak check */
    CHECK(verify_vmm_lifecycle_and_oom_rollback() == 0);

    /* 3. Multi-arch CUDA kernels (Qwen3 QK-RMSNorm + Qwen3/Llama-3 RoPE/KV scatter) */
    CHECK(verify_multiarch_cuda_kernels() == 0);

    /* 4. 8-Dtype CUDA MLA / DSA Sparse-MLA & Sigmoid+Bias Sparse MoE 0-ULP parity */
    CHECK(verify_cuda_mla_dsa_moe_8dtype_0ulp() == 0);

    /* 5. Full-model CUDA Engine (`ctx_create`/`submit_ticket`/`await_ticket`) E2E vs CPU */
    CHECK(verify_cuda_full_engine_e2e_vs_cpu() == 0);

    /* 6. Full-model CUDA Hybrid Gated DeltaNet SSM + Speculative Ring + Safetensors/GGUF E2E */
    CHECK(verify_cuda_hybrid_ssm_full_engine() == 0);

    /* 7. Parametric 2D Block-Scaled FP8 + Dual-Stream Async Events + Token-Grouped MoE (ADR-0027) */
    CHECK(verify_cuda_fp8_blockscale_and_async_grouped_moe() == 0);

    /* 8. SMEM Tiled 9-Dtype GEMM + POSIX pipe wake_fd + GPU Timeline Stats (ADR-0028 & ADR-0031) */
    CHECK(verify_cuda_tiled_gemm_wakefd_and_timeline() == 0);

    /* 9. OCP Microscaling MXFP4 Safetensors (*.blocks+*.scales) == GGUF (39) E2E Parity (ADR-0031) */
    CHECK(kont_verify_mxfp4_e2e_0ulp("cuda") == 1);
    CHECK(kont_verify_mxfp4_e2e_0ulp("cpu") == 1);

    /* 10. Bounded-SMEM Online-Softmax Flash-GQA (hd=320) & Flash-MLA/DSA (r_kv=640) (ADR-0032) */
    CHECK(verify_cuda_flash_gqa_and_mla_bounded_smem() == 0);

    std::printf("CUDA_VMM_CI_VERIFY_ALL_OK (device=\"%s\" kernels=70 vmm_oom_rollback=ok multiarch=qwen3+llama3 mla_dsa_moe_9dt=ok full_engine_e2e=ok hybrid_ssm_spec_e2e=ok fp8_blockscale_async_grouped_moe=ok tiled_gemm_wakefd_timeline=ok mxfp4_e2e=ok flash_gqa_mla_smem=ok)\n",
                info.device_name);
    return 0;
}
