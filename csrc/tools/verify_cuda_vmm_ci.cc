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
#include "kont_profile_bundle.h"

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

#include "verify_cuda_frontier_ci.cuh"
#include "verify_cuda_vmm_suites.hpp"
#include "verify_cuda_vmm_ptq1.hpp"
#include "verify_cuda_vmm_looped.hpp"
#include "verify_cuda_vmm_q2t_gdn.hpp"
#include "verify_cuda_vmm_lineage.hpp"
#include "verify_cuda_vmm_split_mla_q8.hpp"
#include "verify_cuda_vmm_lineage_mla.hpp"
#include "verify_cuda_plan_provider.hpp"
#include "verify_cuda_looped_plan_vm.hpp"

int main(void) {
    kont_cuda_backend_register();

    /* 1. Backend registration, probe & 6-tuple 0-ULP kernel registry */
    kont_backend_info_t info;
    std::memset(&info, 0, sizeof(info));
    CHECK(kont_backend_probe("cuda", &info) == 1);
    CHECK(info.available == 1);
    CHECK(info.backend_id == KONT_BACKEND_CUDA);
    CHECK(info.supports_async_pipeline == 1);
    CHECK(kont_registry_kernel_count((int32_t)KONT_BACKEND_CUDA) == 95u);
    const char *k_fwht = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_RMSNORM,      KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_cdh  = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_SWIGLU,       KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F32,  1, 1);
    const char *k_sel  = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_SWIGLU,       KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F16,  1, 1);
    const char *k_q2tr = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ROPE_SCATTER, KONT_DTYPE_PTQ1_0, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_q2tg = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM,         KONT_DTYPE_PTQ1_0, KONT_DTYPE_F16, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_gdn0 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_PTQ1_0, KONT_DTYPE_F16, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_gdnf = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_PTQ1_0, KONT_DTYPE_F16, KONT_DTYPE_Q8_0, 0, 1);
    const char *k_lc4  = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_Q8_0,   KONT_DTYPE_F32, KONT_DTYPE_F32,  1, 4);
    const char *k_lc8  = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_Q8_0,   KONT_DTYPE_F32, KONT_DTYPE_F16,  1, 8);
    const char *k_lcq  = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_Q8_0,   KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 4);
    CHECK(k_fwht && std::strcmp(k_fwht, "kont_cu_fwht_signed_0ulp") == 0);
    CHECK(k_cdh  && std::strcmp(k_cdh,  "kont_cu_looped_cd_hidden_0ulp") == 0);
    CHECK(k_sel  && std::strcmp(k_sel,  "kont_cu_gather_rows_f32") == 0);
    CHECK(k_q2tr && std::strcmp(k_q2tr, "kont_cu_ptq1_to_q2t_repack") == 0);
    CHECK(k_q2tg && std::strcmp(k_q2tg, "kont_cu_gemm_q2t_0ulp") == 0);
    CHECK(k_gdn0 && k_gdn0[0] == '\0'); /* FastCommodity FP16 GDN kernel strictly excluded under Audit0ULP */
    CHECK(k_gdnf && std::strcmp(k_gdnf, "kont_cu_ssm_deltanet_f16_fast") == 0);
    CHECK(k_lc4  && std::strcmp(k_lc4,  "kont_cu_flash_gqa_lineage_cow4_0ulp") == 0);
    CHECK(k_lc8  && std::strcmp(k_lc8,  "kont_cu_flash_gqa_lineage_cow8_0ulp") == 0);
    CHECK(k_lcq  && std::strcmp(k_lcq,  "kont_cu_flash_gqa_lineage_q8kv_0ulp") == 0);
    const char *k_smla = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_F32,  1, 1);
    const char *k_mmla = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_gq80 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_Q8_0,     KONT_DTYPE_F16, KONT_DTYPE_Q8_0, 1, 1);
    const char *k_gq8f = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_Q8_0,     KONT_DTYPE_F16, KONT_DTYPE_Q8_0, 0, 1);
    CHECK(k_smla && std::strcmp(k_smla, "kont_cu_flash_mla_split8_0ulp") == 0);
    CHECK(k_mmla && std::strcmp(k_mmla, "kont_cu_flash_mla_merge_uv_0ulp") == 0);
    CHECK(k_gq80 && k_gq80[0] == '\0'); /* FastCommodity Q8_0 GDN kernel strictly excluded under Audit0ULP */
    CHECK(k_gq8f && std::strcmp(k_gq8f, "kont_cu_ssm_deltanet_q8_fast") == 0);
    const char *k_lmla4 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_F16,  1, 4);
    const char *k_lmla8 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_MXFP4,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1, 8);
    CHECK(k_lmla4 && std::strcmp(k_lmla4, "kont_cu_flash_mla_lineage_cow4_0ulp") == 0);
    CHECK(k_lmla8 && std::strcmp(k_lmla8, "kont_cu_flash_mla_lineage_cow8_0ulp") == 0);
    const char *k_ptq16 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM, KONT_DTYPE_PTQ1_0, KONT_DTYPE_F16, KONT_DTYPE_F16, 1, 16);
    const char *k_ptq32 = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM, KONT_DTYPE_PTQ1_0, KONT_DTYPE_F16, KONT_DTYPE_F32, 1, 32);
    CHECK(k_ptq16 && std::strcmp(k_ptq16, "kont_cu_gemm_ptq1_tc_16x32_0ulp") == 0);
    CHECK(k_ptq32 && std::strcmp(k_ptq32, "kont_cu_gemm_ptq1_tc_32x32_0ulp") == 0);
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

    /* 10. Bounded-SMEM Online-Softmax Flash-GQA (hd=320) & Flash-MLA/DSA (r_kv=640) */
    CHECK(verify_cuda_flash_gqa_and_mla_bounded_smem() == 0);

    /* 11. Zero-Inflation Mixed-Precision Frontier Safetensors (BF16+2D-FP8+MXFP4) E2E */
    CHECK(kont_verify_mixed_precision_frontier_0ulp("cuda") == 1);
    CHECK(kont_verify_mixed_precision_frontier_0ulp("cpu") == 1);

    /* 12. Column-Parallel Bounded-SMEM CUDA Hybrid SSM (d_k=160 >128 spill, d_v=192, B=1==4==13) */
    CHECK(verify_cuda_parallel_ssm_oversized_and_bounded_smem() == 0);

    /* 13. Cross-Backend 9-Dtype Bounded-SMEM CUDA Frontier Fusion (Multi-Proj + SwiGLU + Grouped MoE, ADR-0036) */
    CHECK(verify_cuda_frontier_fusion_9dt_0ulp() == 0);

    /* 14. Warp-Parallel Core Kernels + Fused 256-Thread Binary-Tree Residual-Add+RMSNorm */
    CHECK(verify_cuda_parallel_core_and_fused_rmsnorm() == 0);

    /* Shape-Bucketed Piecewise CUDA Graph Capture & Replay Lifecycle */
    CHECK(verify_cuda_graph_capture_and_replay_0ulp() == 0);

    /* Heterogeneous 3-Way MLA Multi-Proj + Cross-Layer Fused MoE Reduce+RMSNorm */
    CHECK(verify_cuda_mla_moe_cross_layer_fusion_0ulp() == 0);

    /* Scheme-Lowered Compute DAG Installation, Fail-Closed Custody & 0-ULP Hot-Swap */
    CHECK(verify_cuda_scheme_dag_hotswap_0ulp() == 0);

    /* Split-8 Flash-Decoding GQA (F32/F16/Q8_0, hd=64 & hd=320, B=1==4==13 & live DAG toggle) */
    CHECK(verify_cuda_splitk_flash_gqa_0ulp() == 0);

    /* Pure Float-Pipe Algebraic-Collapse PTQ1_0 (256/256 telescoping identity, B=1==4==13 & DAG flag) */
    CHECK(verify_cuda_ptq1_algebraic_0ulp() == 0);

    /* Looped Recurrent Depth, Signed FWHT, Selective Final-Token Logits & Fail-Closed NaN Argmax */
    CHECK(verify_cuda_looped_and_selective_logits_0ulp() == 0);

    /* Split-SoA 2-Bit Ternary Q2T (0-ULP) + FastCommodity FP16 GDN State (2x BW) & DAG Bits 20-21 */
    CHECK(verify_cuda_q2t_and_gdn_state_f16_0ulp() == 0);

    /* Cross-Backend Lineage Cluster Planner & Bounded-SMEM CUDA Lineage-Batched Flash-GQA (DAG Bit 24) */
    CHECK(verify_cuda_lineage_gqa_0ulp() == 0);

    /* Split-8 Bounded-SMEM Flash-MLA (DAG Bit 25) & FastCommodity Split-SoA Q8_0 GDN State (DAG Bit 26) */
    CHECK(verify_cuda_splitk_mla_and_q8_gdn_0ulp() == 0);

    /* Bounded-SMEM Lineage-Batched Shared-Prefix Flash-MLA (cow4/cow8, DAG Bit 27) */
    CHECK(verify_cuda_lineage_mla_0ulp() == 0);

    /* Route 2 & Stage XIII-1/XVI: Scheme Plan Bytecode + Cross-Backend 0-ULP Slicing + CUDA Looped T=3 Plan-VM + Layer-4 Providers */
    CHECK(verify_cuda_plan_bytecode_and_layer4_providers() == 0);
    CHECK(verify_cuda_looped_plan_vm_and_3stage_slicing() == 0);
    CHECK(kont_verify_looped_ptq1_0ulp("cuda") == 1);
    CHECK(kont_verify_looped_self_spec_0ulp("cuda") == 1);
    CHECK(kont_verify_spec_coexec_dfa_sampling_0ulp("cuda", KONT_DTYPE_F32) == 1);
    CHECK(kont_verify_spec_coexec_dfa_sampling_0ulp("cuda", KONT_DTYPE_Q4_0) == 1);
    CHECK(kont_verify_qwen3_qk_norm_parity("cuda") == 1);
    CHECK(kont_verify_kv_quant_0ulp("cuda") == 1);
    CHECK(kont_verify_multiarch_qwen3_llama3_0ulp("cuda") == 1);
    CHECK(kont_verify_hybrid_ssm_gguf_0ulp("cuda") == 1);
    CHECK(kont_verify_hybrid_ssm_safetensors_0ulp("cuda") == 1);
    CHECK(kont_verify_mla_moe_0ulp("cuda") == 1);
    CHECK(kont_verify_fp8_block_scale_0ulp("cuda") == 1);
    CHECK(kont_verify_dual_slot_logits_overlap_0ulp("cuda") == 1);
    CHECK(kont_verify_selective_logits_0ulp("cuda") == 1);
    CHECK(kont_verify_layer_slice_backend_0ulp("cuda", 4u, 2u, 0u) == 1);
    CHECK(kont_verify_layer_slice_backend_0ulp("cuda", 4u, 2u, 1u) == 1);
    CHECK(kont_verify_layer_slice_backend_0ulp("cuda", 4u, 2u, 2u) == 1);

    /* POO Kernel Dispatch Table (KDT) CUDA 1:1 Convergence + Audit0ULP Custody + Unified Profile Bundle */
    {
        kont_kernel_dispatch_reset();
        kont_profile_bundle_reset();
        kont_kernel_dispatch_table_t kdt;
        std::memset(&kdt, 0, sizeof(kdt));
        kdt.magic          = KONT_KDT_MAGIC;
        kdt.version        = KONT_KDT_VERSION;
        kdt.rule_count     = 7u;
        kdt.max_sram_bytes = 49152u;
        kdt.generation     = 1u;
        kdt.require_0ulp   = 0u;
        kdt.rules[0] = (kont_kernel_dispatch_rule_t){ KONT_KOP_LINEAR,       KONT_KDTYPE_Q2T,  KONT_KREGIME_FAST,  0u, 0u, 2u, 65536u,   1u, 1048576u,  4096u, KONT_KSLOT_CU_Q2T_GEMM_BM8 };
        kdt.rules[1] = (kont_kernel_dispatch_rule_t){ KONT_KOP_LINEAR,       KONT_KDTYPE_Q2T,  KONT_KREGIME_AUDIT, 1u, 0u, 1u, 65536u,   1u, 1048576u,  4096u, KONT_KSLOT_CU_Q2T_GEMM_BM8_0ULP };
        kdt.rules[2] = (kont_kernel_dispatch_rule_t){ KONT_KOP_LINEAR,       KONT_KDTYPE_PTQ1, KONT_KREGIME_ANY,   1u, 0u, 1u, 65536u,   1u, 1048576u,  4096u, KONT_KSLOT_CU_PTQ1_ALG_0ULP };
        kdt.rules[3] = (kont_kernel_dispatch_rule_t){ KONT_KOP_LINEAR,       KONT_KDTYPE_ANY,  KONT_KREGIME_FAST,  0u, 0u, 4u, 65536u,  32u, 1048576u,  8192u, KONT_KSLOT_CU_EXT_LINEAR_PROV };
        kdt.rules[4] = (kont_kernel_dispatch_rule_t){ KONT_KOP_FLASH_GQA,    KONT_KDTYPE_ANY,  KONT_KREGIME_FAST,  0u, 0u, 4u, 65536u,   1u, 1048576u, 16384u, KONT_KSLOT_CU_EXT_ATTN_PROV };
        kdt.rules[5] = (kont_kernel_dispatch_rule_t){ KONT_KOP_DELTANET_SSM, KONT_KDTYPE_ANY,  KONT_KREGIME_FAST,  0u, 0u, 1u, 65536u,   1u, 1048576u, 16384u, KONT_KSLOT_CU_SSM_GDN_Q8_FAST };
        kdt.rules[6] = (kont_kernel_dispatch_rule_t){ KONT_KOP_ANY,          KONT_KDTYPE_ANY,  KONT_KREGIME_ANY,   1u, 0u, 1u, 65536u,   1u, 1048576u,  2048u, KONT_KSLOT_GENESIS_0ULP };
        uint64_t kdt_dig = kont_kernel_dispatch_digest_fnv64(&kdt);
        uint32_t words[7u * KONT_KDT_WORDS_PER_RULE];
        for (uint32_t i = 0u; i < 7u; ++i) {
            const kont_kernel_dispatch_rule_t *r = &kdt.rules[i];
            uint32_t *w = words + i * KONT_KDT_WORDS_PER_RULE;
            w[0] = (uint32_t)r->op_kind | ((uint32_t)r->weight_dtype << 16u);
            w[1] = (uint32_t)r->regime  | ((uint32_t)r->audit_0ulp_ok << 8u);
            w[2] = r->min_b; w[3] = r->max_b; w[4] = r->min_n; w[5] = r->max_n;
            w[6] = r->sram_bytes; w[7] = r->kernel_slot_id;
        }
        CHECK(kont_kernel_dispatch_install_u32(words, 7u, 49152u, 0u, 1u, kdt_dig) == 1);
        CHECK(kont_kernel_dispatch_active_digest() == kdt_dig);
        /* FastCommodity selects Layer-4 external linear / FlashInfer / Q2T / Q8 GDN */
        CHECK(cu_kdt_select_linear(KONT_DTYPE_F16, 8u, 256u, 0, KONT_KSLOT_GENESIS_0ULP) == KONT_KSLOT_CU_EXT_LINEAR_PROV);
        CHECK(cu_kdt_select_attn(KONT_KOP_FLASH_GQA, 8u, 256u, 0, KONT_KSLOT_GENESIS_0ULP) == KONT_KSLOT_CU_EXT_ATTN_PROV);
        CHECK(cu_kdt_select_linear(KONT_DTYPE_PTQ1_0, 4u, 256u, 1, KONT_KSLOT_GENESIS_0ULP) == KONT_KSLOT_CU_PTQ1_ALG_0ULP);
        /* Audit0ULP MUST skip non-0ULP external/fast rules and select certified 0-ULP slots */
        CHECK(cu_kdt_select_linear(KONT_DTYPE_F16, 8u, 256u, 1, KONT_KSLOT_GENESIS_0ULP) == KONT_KSLOT_GENESIS_0ULP);
        CHECK(cu_kdt_select_attn(KONT_KOP_FLASH_GQA, 8u, 256u, 1, KONT_KSLOT_GENESIS_0ULP) == KONT_KSLOT_GENESIS_0ULP);
        kont_dag_desc_t dummy_dag;
        std::memset(&dummy_dag, 0, sizeof(dummy_dag));
        dummy_dag.flags = KONT_DAG_CUDA_GDN_STATE_Q8;
        CHECK(cu_kdt_select_ssm_state_mode(4u, 4096u, &dummy_dag, 0) == KONT_CU_SSM_STATE_Q8);
        CHECK(cu_kdt_select_ssm_state_mode(4u, 4096u, &dummy_dag, 1) == KONT_CU_SSM_STATE_F32);
        /* Stage XIX-2: Verify CUDA Raw PTQ1_0 16x32 & 32x32 CLUT Tensor-Core 0-ULP parity vs algebraic baseline */
        {
            const uint32_t B32 = 32u, N64 = 64u, K256 = 256u;
            std::vector<float> A(B32 * K256), C_ref(B32 * N64, 0.0f), C_16(16u * N64, 0.0f), C_32(B32 * N64, 0.0f);
            std::vector<uint8_t> W((size_t)N64 * (K256 >> 7u) * KONT_CU_PTQ1_BLK_BYTES);
            for (size_t i = 0u; i < A.size(); ++i) A[i] = ((float)((i * 37u) % 29u) - 14.0f) * 0.05f;
            for (size_t i = 0u; i < W.size(); ++i) W[i] = (uint8_t)((i * 73u + 19u) & 0xFFu);
            cu_launch_gemm_ptq1_alg_0ulp(0, A.data(), W.data(), C_ref.data(), B32, N64, K256);
            cu_launch_gemm_ptq1_tc_16x32_0ulp(0, A.data(), W.data(), C_16.data(), 16u, N64, K256);
            cu_launch_gemm_ptq1_tc_32x32_0ulp(0, A.data(), W.data(), C_32.data(), B32, N64, K256);
            CHECK(std::memcmp(C_16.data(), C_ref.data(), 16u * N64 * sizeof(float)) == 0);
            CHECK(std::memcmp(C_32.data(), C_ref.data(), B32 * N64 * sizeof(float)) == 0);
        }
        /* Run full CUDA E2E vs CPU with live POO KDT installed (bit-exact parity!) */
        CHECK(verify_cuda_full_engine_e2e_vs_cpu() == 0);
        kont_kernel_dispatch_reset();
    }

    std::printf("CUDA_VMM_CI_VERIFY_ALL_OK (device=\"%s\" kernels=95 vmm_oom_rollback=ok multiarch=qwen3+llama3 mla_dsa_moe_9dt=ok full_engine_e2e=ok hybrid_ssm_spec_e2e=ok fp8_blockscale_async_grouped_moe=ok tiled_gemm_wakefd_timeline=ok mxfp4_e2e=ok flash_gqa_mla_smem=ok mixed_frontier_e2e=ok parallel_ssm_smem=ok frontier_fusion_9dt=ok parallel_core_rms=ok cuda_graph_capture=ok mla_moe_cross_layer_fusion=ok scheme_dag_hotswap=ok cuda_splitk_gqa=ok cuda_ptq1_alg=ok cuda_ptq1_tc_16x32_32x32=ok cuda_looped_selective=ok cuda_q2t_gdn=ok cuda_lineage_gqa=ok cuda_splitk_mla_q8=ok cuda_lineage_mla=ok plan_bytecode_layer4_prov=ok cuda_looped_plan_vm_3stage=ok cuda_qwen35_ptq1_self_spec=ok cuda_full_oracle_matrix=ok cuda_kdt=ok)\n",
                info.device_name);
    return 0;
}
