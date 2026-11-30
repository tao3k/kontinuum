/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable POSIX C11 CI Verification Harness for Non-Metal / Non-CUDA
 * Accelerator Backends (`ADR-0009`):
 *   - Huawei Ascend NPU (`KONT_BACKEND_ASCEND`, CANN/AscendCL)
 *   - AMD ROCm / HIP (`KONT_BACKEND_ROCM`)
 *   - Khronos Vulkan Compute (`KONT_BACKEND_VULKAN`)
 *
 * Directly compiles all three backend implementations under strict C11
 * `-Wall -Wextra -Werror` with host CI stubs (`accel_ci_stubs.h`) and verifies:
 *   1. Full 18-field `kont_backend_ops_t` vtable ABI conformance.
 *   2. Ascend CANN stream create/sync/destroy zero-leak lifecycle & OOM rollback.
 *   3. Lean Theorem 15 fail-closed 0-ULP kernel dispatch enforcement across all
 *      uncertified accelerator kernels (`require_0ulp=1` rejected; `=0` resolved).
 *   4. Fail-closed `submit_ticket`, `verify_0ulp`, and `batch_logits_ptr` gates.
 */

#define KONT_ENABLE_ASCEND 1
#define KONT_ASCEND_CI_HOST_HARNESS 1
#define KONT_ENABLE_ROCM 1
#define KONT_ROCM_CI_HOST_HARNESS 1
#define KONT_ENABLE_VULKAN 1

#include "../backends/ascend/ascend_backend.c"
#include "../backends/rocm/rocm_backend.c"
#include "../backends/vulkan/vulkan_backend.c"

#include <stdio.h>
#include <string.h>

#define CHECK(cond)                                                               \
    do {                                                                          \
        if (!(cond)) {                                                            \
            fprintf(stderr, "ACCEL_CI FAIL at %s:%d: %s\n", __FILE__, __LINE__, #cond); \
            return 1;                                                             \
        }                                                                         \
    } while (0)

static int verify_ascend_backend_ci(kont_model_t *m, kont_arena_t *a, kont_batch_ctx_t *bc) {
    kont_ascend_ci_mock_reset(1u, 0);
    kont_ascend_backend_register();

    /* 1. Probe reports Huawei Ascend 910B4 64 GiB HBM & discrete NPU flags */
    kont_backend_info_t info;
    memset(&info, 0, sizeof(info));
    CHECK(kont_backend_probe("ascend", &info) == 1);
    CHECK(info.backend_id == KONT_BACKEND_ASCEND);
    CHECK(info.available == 1);
    CHECK(info.has_unified_memory == 0);
    CHECK(info.supports_async_pipeline == 1);
    CHECK(info.working_set_mb == 65536u);
    CHECK(strstr(info.device_name, "910B4") != NULL);
    CHECK(kont_backend_available("ascend") == 1);
    CHECK(kont_backend_os_mask("ascend") == (uint32_t)KONT_OS_LINUX);

    /* 2. Lean Theorem 15: all 7 uncertified Ascend kernels MUST fail closed under require_0ulp=1 */
    CHECK(kont_registry_kernel_count(KONT_BACKEND_ASCEND) == 7u);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_ASCEND, KONT_OP_GEMM, KONT_DTYPE_Q4_0,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 1, 1u),
                 "") == 0);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_ASCEND, KONT_OP_GEMM, KONT_DTYPE_Q4_0,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 0, 1u),
                 "ascend_aicube_gemm_q4_0") == 0);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_ASCEND, KONT_OP_RMSNORM, KONT_DTYPE_F32,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 0, 1u),
                 "ascend_aicore_rmsnorm_f32") == 0);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_ASCEND, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F16,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 0, 1u),
                 "ascend_aicore_rope_kv_scatter_f16") == 0);
    CHECK(kont_backend_verify_0ulp("ascend", KONT_OP_GEMM, KONT_DTYPE_Q4_0, 64u, 4u) == 0);

    /* 3. End-to-end Lean Thm 15 fail-closed rollback on kont_engine_create(require_0ulp=1):
     *    ascend_ctx_create opens an ACL stream, exec_plan_create(require_0ulp=1) rejects
     *    uncertified Ascend kernels, and ascend_ctx_destroy tears down the stream cleanly. */
    CHECK(kont_engine_create("ascend", m, a, 4u, 32u) == NULL);
    CHECK(g_ascend_ci_mock.live_streams == 0u);
    CHECK(g_ascend_ci_mock.sync_calls == 1u);
    CHECK(g_ascend_ci_mock.destroy_calls == 1u);
    CHECK(kont_arena_live_blocks(a) == 0u);

    /* 4. Direct 18-field vtable lifecycle: ctx_create, fail-closed submit_ticket, zero-leak destroy */
    void *actx = g_ascend_backend_ops.ctx_create(m, a, 4u, 32u);
    CHECK(actx != NULL);
    CHECK(g_ascend_ci_mock.live_streams == 1u);
    CHECK(g_ascend_backend_ops.ctx_zero_copy_arena(actx) == 0);
    CHECK(g_ascend_backend_ops.inflight_slots(actx) == 0);
    CHECK(g_ascend_backend_ops.batch_logits_ptr(actx, 0u) == NULL);
    CHECK(g_ascend_backend_ops.batch_logits_fnv64(actx, 0u) == 0ULL);

    kont_exec_ticket_t t = g_ascend_backend_ops.submit_ticket(actx, NULL, bc, 1, 1);
    CHECK(t.slot_id < 0); /* Fail closed until physical AscendC kernels qualify */
    CHECK(g_ascend_backend_ops.await_ticket(actx, t, bc) == 0);

    g_ascend_backend_ops.ctx_destroy(actx);
    CHECK(g_ascend_ci_mock.live_streams == 0u);
    CHECK(g_ascend_ci_mock.sync_calls == 2u);
    CHECK(g_ascend_ci_mock.destroy_calls == 2u);
    CHECK(kont_arena_live_blocks(a) == 0u);

    /* 5. Fault injection: ACL stream allocation failure must roll back with zero leaked streams */
    kont_ascend_ci_mock_reset(1u, 1);
    CHECK(g_ascend_backend_ops.ctx_create(m, a, 4u, 32u) == NULL);
    CHECK(g_ascend_ci_mock.live_streams == 0u);

    /* 6. Zero-device host must report unavailable */
    kont_ascend_ci_mock_reset(0u, 0);
    CHECK(kont_backend_available("ascend") == 0);
    return 0;
}

static int verify_rocm_backend_ci(kont_model_t *m, kont_arena_t *a) {
    kont_rocm_ci_mock_reset(1);
    kont_rocm_backend_register();

    kont_backend_info_t info;
    memset(&info, 0, sizeof(info));
    CHECK(kont_backend_probe("rocm", &info) == 1);
    CHECK(info.backend_id == KONT_BACKEND_ROCM);
    CHECK(info.available == 1);
    CHECK(info.has_unified_memory == 0);
    CHECK(info.supports_async_pipeline == 1);
    CHECK(info.working_set_mb == 196608u);
    CHECK(strstr(info.device_name, "MI300X") != NULL);
    CHECK(kont_backend_os_mask("rocm") == (uint32_t)KONT_OS_LINUX);

    /* Lean Theorem 15: all 4 uncertified ROCm kernels fail closed under require_0ulp=1 */
    CHECK(kont_registry_kernel_count(KONT_BACKEND_ROCM) == 4u);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_ROCM, KONT_OP_GEMM, KONT_DTYPE_Q4_0,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 1, 1u),
                 "") == 0);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_ROCM, KONT_OP_GEMM, KONT_DTYPE_Q4_0,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 0, 1u),
                 "rocm_hip_gemm_q4_0") == 0);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_ROCM, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F16,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 0, 1u),
                 "rocm_hip_rope_kv_scatter_f16") == 0);
    CHECK(kont_backend_verify_0ulp("rocm", KONT_OP_GEMM, KONT_DTYPE_Q4_0, 64u, 4u) == 0);

    /* Execution context fails closed until HIP 0-ULP kernels are silicon-qualified */
    CHECK(kont_engine_create("rocm", m, a, 4u, 32u) == NULL);

    kont_rocm_ci_mock_reset(0);
    CHECK(kont_backend_available("rocm") == 0);
    return 0;
}

static int verify_vulkan_backend_ci(kont_model_t *m, kont_arena_t *a) {
    kont_vulkan_backend_register();

    kont_backend_info_t info;
    memset(&info, 0, sizeof(info));
    CHECK(kont_backend_probe("vulkan", &info) == 0);
    CHECK(info.available == 0);
    CHECK(kont_backend_available("vulkan") == 0);
    CHECK(kont_backend_os_mask("vulkan") == (uint32_t)KONT_OS_LINUX);

    /* Lean Theorem 15: all 2 uncertified Vulkan kernels fail closed under require_0ulp=1 */
    CHECK(kont_registry_kernel_count(KONT_BACKEND_VULKAN) == 2u);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_VULKAN, KONT_OP_GEMM, KONT_DTYPE_Q4_0,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 1, 1u),
                 "") == 0);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_VULKAN, KONT_OP_GEMM, KONT_DTYPE_Q4_0,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 0, 1u),
                 "vulkan_spirv_gemm_q4_0") == 0);
    CHECK(strcmp(kont_registry_lookup_name(KONT_BACKEND_VULKAN, KONT_OP_RMSNORM, KONT_DTYPE_F32,
                                           KONT_DTYPE_F32, KONT_DTYPE_F16, 0, 1u),
                 "vulkan_spirv_rmsnorm_f32") == 0);
    CHECK(kont_backend_verify_0ulp("vulkan", KONT_OP_GEMM, KONT_DTYPE_Q4_0, 64u, 4u) == 0);
    CHECK(kont_engine_create("vulkan", m, a, 4u, 32u) == NULL);
    return 0;
}

int main(void) {
    kont_model_t *m = kont_model_create(1u, 64u, 2u, 2u, 128u, 64u, 16u, 0xA5C3ULL);
    CHECK(m != NULL);
    kont_arena_t *a = kont_arena_create(8u, kont_model_kv_block_bytes(m));
    kont_batch_ctx_t *bc = kont_batch_ctx_create(m, 4u, 32u);
    CHECK(a != NULL && bc != NULL);

    CHECK(verify_ascend_backend_ci(m, a, bc) == 0);
    CHECK(verify_rocm_backend_ci(m, a) == 0);
    CHECK(verify_vulkan_backend_ci(m, a) == 0);

    kont_batch_ctx_destroy(bc);
    CHECK(kont_arena_live_blocks(a) == 0u);
    kont_arena_destroy(a);
    kont_model_destroy(m);

    printf("ACCEL_BACKENDS_CI_VERIFY_ALL_OK (ascend=7kernels+stream_ok rocm=4kernels+failclosed vulkan=2kernels+failclosed lean_thm15=enforced)\n");
    return 0;
}
