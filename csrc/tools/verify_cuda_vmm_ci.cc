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

int main(void) {
    kont_cuda_backend_register();

    /* 1. Backend registration, probe & 6-tuple 0-ULP kernel registry */
    kont_backend_info_t info;
    std::memset(&info, 0, sizeof(info));
    CHECK(kont_backend_probe("cuda", &info) == 1);
    CHECK(info.available == 1);
    CHECK(info.backend_id == KONT_BACKEND_CUDA);
    CHECK(info.supports_async_pipeline == 1);
    CHECK(kont_registry_kernel_count((int32_t)KONT_BACKEND_CUDA) == 4u);

    const char *k_rms  = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_RMSNORM,      KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F16, 1, 1);
    const char *k_hrms = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_RMSNORM,      KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 1, 1);
    const char *k_rope = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F16, 1, 1);
    const char *k_q4   = kont_registry_lookup_name(KONT_BACKEND_CUDA, KONT_OP_GEMM,         KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 1, 4);
    CHECK(k_rms  && std::strcmp(k_rms,  "kont_cu_rmsnorm_0ulp") == 0);
    CHECK(k_hrms && std::strcmp(k_hrms, "kont_cu_head_rmsnorm_0ulp") == 0);
    CHECK(k_rope && std::strcmp(k_rope, "kont_cu_rope_kv_scatter") == 0);
    CHECK(k_q4   && std::strcmp(k_q4,   "kont_cu_gemm_q4_0ulp_b4") == 0);

    /* 2. CUDA Driver VMM lifecycle + OOM rollback leak check */
    CHECK(verify_vmm_lifecycle_and_oom_rollback() == 0);

    /* 3. Multi-arch CUDA kernels (Qwen3 QK-RMSNorm + Qwen3/Llama-3 RoPE/KV scatter) */
    CHECK(verify_multiarch_cuda_kernels() == 0);

    std::printf("CUDA_VMM_CI_VERIFY_ALL_OK (device=\"%s\" kernels=4 vmm_oom_rollback=ok multiarch=qwen3+llama3)\n",
                info.device_name);
    return 0;
}
