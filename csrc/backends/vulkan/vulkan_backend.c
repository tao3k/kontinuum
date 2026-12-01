/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Cross-Vendor Vulkan Compute Pluggable Backend (`KONT_BACKEND_VULKAN`, ADR-0009):
 *   - Targets Linux Vulkan 1.3 compute devices (SPIR-V).
 *   - Strictly fail-closed under `require_0ulp = 1` until subgroup 0-ULP
 *     SPIR-V shaders are hardware-qualified (Lean Thm 15).
 */

#include "kont_internal.h"

#include <stddef.h>

#if defined(KONT_ENABLE_VULKAN)

static int32_t vulkan_probe(kont_backend_info_t *info) {
    if (!info) return 0;
    info->backend_id              = KONT_BACKEND_VULKAN;
    info->name                    = "vulkan";
    info->device_name             = "Vulkan Compute (unqualified)";
    info->available               = 0; /* Fail closed until physical VkDevice queue init lands. */
    info->has_unified_memory      = 0;
    info->working_set_mb          = 0u;
    info->supports_async_pipeline = 0;
    info->native_dtype_mask       = (1u << KONT_DTYPE_F32) | (1u << KONT_DTYPE_F16) | (1u << KONT_DTYPE_Q4_0);
    return 0;
}

static void *vulkan_ctx_create(const kont_model_t *m, kont_arena_t *a, uint32_t mb, uint32_t ms) {
    (void)m; (void)a; (void)mb; (void)ms;
    return NULL;
}
static void vulkan_ctx_destroy(void *ctx) { (void)ctx; }
static int32_t vulkan_zero_copy_arena(const void *ctx) { (void)ctx; return 0; }
static kont_exec_ticket_t vulkan_submit_ticket(void *ctx, kont_exec_plan_t *p, kont_batch_ctx_t *bc,
                                               int32_t det, int32_t logits) {
    (void)ctx; (void)p; (void)bc; (void)det; (void)logits;
    kont_exec_ticket_t invalid = { (int32_t)KONT_BACKEND_VULKAN, -1, 0ULL, 0ULL, 0ULL };
    return invalid;
}
static int32_t vulkan_await_ticket(void *ctx, kont_exec_ticket_t t, kont_batch_ctx_t *bc) {
    (void)ctx; (void)t; (void)bc; return 0;
}
static int32_t vulkan_inflight_slots(void *ctx) { (void)ctx; return 0; }
static uint64_t vulkan_logits_fnv64(const void *ctx, uint32_t b) { (void)ctx; (void)b; return 0ULL; }
static int32_t vulkan_logits_equal(const void *ctx, uint32_t a, uint32_t b) { (void)ctx; (void)a; (void)b; return 0; }
static const float *vulkan_logits_ptr(const void *ctx, uint32_t b) { (void)ctx; (void)b; return NULL; }
static int32_t vulkan_verify_0ulp(kont_op_kind_t op, kont_dtype_t dt, uint32_t d, uint32_t b) {
    (void)op; (void)dt; (void)d; (void)b; return 0;
}
static uint64_t vulkan_bench_bitset_152k(uint32_t b, uint32_t it) { return kont_bitset_bench_152k(b * it); }

static const kont_backend_ops_t g_vulkan_backend_ops = {
    .backend_id          = KONT_BACKEND_VULKAN,
    .name                = "vulkan",
    .probe               = vulkan_probe,
    .ctx_create          = vulkan_ctx_create,
    .ctx_destroy         = vulkan_ctx_destroy,
    .ctx_zero_copy_arena = vulkan_zero_copy_arena,
    .plan_compile        = NULL,
    .plan_destroy        = NULL,
    .submit_ticket       = vulkan_submit_ticket,
    .await_ticket        = vulkan_await_ticket,
    .inflight_slots      = vulkan_inflight_slots,
    .batch_logits_fnv64  = vulkan_logits_fnv64,
    .batch_logits_equal  = vulkan_logits_equal,
    .batch_logits_ptr    = vulkan_logits_ptr,
    .verify_0ulp         = vulkan_verify_0ulp,
    .bench_bitset_152k   = vulkan_bench_bitset_152k,
    .gpu_timeline_stats  = NULL,
    .gpu_timeline_reset  = NULL,
    .set_wake_fd         = NULL,
    .ticket_status       = NULL
};

void kont_vulkan_backend_register(void) {
    kont_backend_register(&g_vulkan_backend_ops);
    const kont_kernel_entry_t entries[] = {
        { { KONT_BACKEND_VULKAN, KONT_OP_RMSNORM, KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "vulkan_spirv_rmsnorm_f32", 0u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_VULKAN, KONT_OP_GEMM,    KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "vulkan_spirv_gemm_q4_0",   0u, 1u, 0u, 10u, NULL }
    };
    for (size_t i = 0u; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        kont_registry_register_kernel(&entries[i]);
    }
}

#else

int kont_vulkan_backend_compiled_without_sdk(void) {
    return 0;
}

#endif /* KONT_ENABLE_VULKAN */
