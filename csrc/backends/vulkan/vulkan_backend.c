/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Cross-Vendor Vulkan Compute Pluggable Backend (`KONT_BACKEND_VULKAN`, ADR-0009, ADR-0055):
 *   - Targets Linux Vulkan 1.3 compute devices (SPIR-V).
 *   - Shares fail-closed default stubs (`KONT_DEFINE_UNQUALIFIED_BACKEND_OPS`)
 *     until physical VkDevice queue init & subgroup 0-ULP shaders qualify (Lean Thm 15).
 */

#include "kont_backend_defaults.h"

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

KONT_DEFINE_UNQUALIFIED_BACKEND_OPS(vulkan, KONT_BACKEND_VULKAN, "vulkan", vulkan_probe);

void kont_vulkan_backend_register(void) {
    kont_backend_register(&g_vulkan_backend_ops);
    const kont_kernel_entry_t entries[] = {
        KONT_KERNEL_CAP_ENTRY(KONT_BACKEND_VULKAN, KONT_OP_RMSNORM, KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u, "vulkan_spirv_rmsnorm_f32", 10u),
        KONT_KERNEL_CAP_ENTRY(KONT_BACKEND_VULKAN, KONT_OP_GEMM,    KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 0u, "vulkan_spirv_gemm_q4_0",   10u)
    };
    KONT_REGISTER_KERNEL_TABLE(entries);
}

#else

int kont_vulkan_backend_compiled_without_sdk(void) {
    return 0;
}

#endif /* KONT_ENABLE_VULKAN */
