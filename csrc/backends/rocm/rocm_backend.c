/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * AMD ROCm/HIP Pluggable Compute Backend (`KONT_BACKEND_ROCM`, ADR-0009, ADR-0055):
 *   - Targets AMD Instinct MI250/MI300X GPUs on Linux via HIP (`hip/hip_runtime.h`).
 *   - Separates device discoverability (`rocm_probe`) from fail-closed operator
 *     qualification (`KONT_DEFINE_UNQUALIFIED_BACKEND_OPS`, Lean Thm 15).
 */

#include "kont_backend_defaults.h"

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

KONT_DEFINE_UNQUALIFIED_BACKEND_OPS(rocm, KONT_BACKEND_ROCM, "rocm", rocm_probe);

void kont_rocm_backend_register(void) {
    kont_backend_register(&g_rocm_backend_ops);
    const kont_kernel_entry_t entries[] = {
        KONT_KERNEL_CAP_ENTRY(KONT_BACKEND_ROCM, KONT_OP_RMSNORM,      KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u, "rocm_hip_rmsnorm_f32",         10u),
        KONT_KERNEL_CAP_ENTRY(KONT_BACKEND_ROCM, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u, "rocm_hip_rope_kv_scatter_f16", 10u),
        KONT_KERNEL_CAP_ENTRY(KONT_BACKEND_ROCM, KONT_OP_GEMM,         KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u, "rocm_hip_gemm_f16",            10u),
        KONT_KERNEL_CAP_ENTRY(KONT_BACKEND_ROCM, KONT_OP_GEMM,         KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 0u, "rocm_hip_gemm_q4_0",           10u)
    };
    KONT_REGISTER_KERNEL_TABLE(entries);
}

#else

int kont_rocm_backend_compiled_without_sdk(void) {
    return 0;
}

#endif /* KONT_ENABLE_ROCM */
