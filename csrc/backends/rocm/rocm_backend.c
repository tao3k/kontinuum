/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * AMD ROCm/HIP Pluggable Compute Backend (`KONT_BACKEND_ROCM`, ADR-0009):
 *   - Targets AMD Instinct MI250/MI300X GPUs on Linux via HIP (`hip/hip_runtime.h`).
 *   - Strictly fail-closed under `require_0ulp = 1` until physical CDNA/RDNA
 *     wavefront 0-ULP qualification is complete (Lean Thm 15).
 */

#include "kont_internal.h"

#include <stdio.h>
#include <string.h>

#if defined(KONT_ENABLE_ROCM)
#if defined(KONT_ROCM_CI_HOST_HARNESS)
#include "accel_ci_stubs.h"
#else
#include <hip/hip_runtime.h>
#endif

static int32_t rocm_probe(kont_backend_info_t *info) {
    static char dev_name[128] = "AMD ROCm/HIP GPU";
    if (!info) return 0;
    int count = 0;
    if (hipGetDeviceCount(&count) != hipSuccess || count <= 0) return 0;

    hipDeviceProp_t prop;
    memset(&prop, 0, sizeof(prop));
    uint32_t ws_mb = 16384u;
    if (hipGetDeviceProperties(&prop, 0) == hipSuccess) {
        snprintf(dev_name, sizeof(dev_name), "%s (ROCm/HIP)", prop.name);
        if (prop.totalGlobalMem > 0u) {
            ws_mb = (uint32_t)(prop.totalGlobalMem / (1024ULL * 1024ULL));
        }
    }

    info->backend_id              = KONT_BACKEND_ROCM;
    info->name                    = "rocm";
    info->device_name             = dev_name;
    info->available               = 1;
    info->has_unified_memory      = 0;
    info->working_set_mb          = ws_mb;
    info->supports_async_pipeline = 1;
    info->native_dtype_mask       = (1u << KONT_DTYPE_F16) | (1u << KONT_DTYPE_BF16) |
                                    (1u << KONT_DTYPE_FP8_E4M3) | (1u << KONT_DTYPE_Q4_0);
    return 1;
}

static void *rocm_ctx_create(const kont_model_t *m, kont_arena_t *a, uint32_t mb, uint32_t ms) {
    (void)m; (void)a; (void)mb; (void)ms;
    return NULL; /* Fail closed until HIP 0-ULP kernels are hardware-qualified. */
}

static void rocm_ctx_destroy(void *ctx) { (void)ctx; }
static int32_t rocm_zero_copy_arena(const void *ctx) { (void)ctx; return 0; }
static kont_exec_ticket_t rocm_submit_ticket(void *ctx, kont_exec_plan_t *p, kont_batch_ctx_t *bc,
                                             int32_t det, int32_t logits) {
    (void)ctx; (void)p; (void)bc; (void)det; (void)logits;
    kont_exec_ticket_t invalid = { (int32_t)KONT_BACKEND_ROCM, -1, 0ULL, 0ULL, 0ULL };
    return invalid;
}
static int32_t rocm_await_ticket(void *ctx, kont_exec_ticket_t t, kont_batch_ctx_t *bc) {
    (void)ctx; (void)t; (void)bc; return 0;
}
static int32_t rocm_inflight_slots(void *ctx) { (void)ctx; return 0; }
static uint64_t rocm_logits_fnv64(const void *ctx, uint32_t b) { (void)ctx; (void)b; return 0ULL; }
static int32_t rocm_logits_equal(const void *ctx, uint32_t a, uint32_t b) { (void)ctx; (void)a; (void)b; return 0; }
static const float *rocm_logits_ptr(const void *ctx, uint32_t b) { (void)ctx; (void)b; return NULL; }
static int32_t rocm_verify_0ulp(kont_op_kind_t op, kont_dtype_t dt, uint32_t d, uint32_t b) {
    (void)op; (void)dt; (void)d; (void)b; return 0;
}
static uint64_t rocm_bench_bitset_152k(uint32_t b, uint32_t it) { return kont_bitset_bench_152k(b * it); }

static const kont_backend_ops_t g_rocm_backend_ops = {
    .backend_id          = KONT_BACKEND_ROCM,
    .name                = "rocm",
    .probe               = rocm_probe,
    .ctx_create          = rocm_ctx_create,
    .ctx_destroy         = rocm_ctx_destroy,
    .ctx_zero_copy_arena = rocm_zero_copy_arena,
    .plan_compile        = NULL,
    .plan_destroy        = NULL,
    .submit_ticket       = rocm_submit_ticket,
    .await_ticket        = rocm_await_ticket,
    .inflight_slots      = rocm_inflight_slots,
    .batch_logits_fnv64  = rocm_logits_fnv64,
    .batch_logits_equal  = rocm_logits_equal,
    .batch_logits_ptr    = rocm_logits_ptr,
    .verify_0ulp         = rocm_verify_0ulp,
    .bench_bitset_152k   = rocm_bench_bitset_152k,
    .gpu_timeline_stats  = NULL,
    .gpu_timeline_reset  = NULL,
    .set_wake_fd         = NULL,
    .ticket_status       = NULL
};

void kont_rocm_backend_register(void) {
    kont_backend_register(&g_rocm_backend_ops);
    const kont_kernel_entry_t entries[] = {
        { { KONT_BACKEND_ROCM, KONT_OP_RMSNORM,      KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "rocm_hip_rmsnorm_f32",         0u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_ROCM, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "rocm_hip_rope_kv_scatter_f16", 0u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_ROCM, KONT_OP_GEMM,         KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "rocm_hip_gemm_f16",            0u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_ROCM, KONT_OP_GEMM,         KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "rocm_hip_gemm_q4_0",           0u, 1u, 0u, 10u, NULL }
    };
    for (size_t i = 0u; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        kont_registry_register_kernel(&entries[i]);
    }
}

#else

int kont_rocm_backend_compiled_without_sdk(void) {
    return 0;
}

#endif /* KONT_ENABLE_ROCM */
