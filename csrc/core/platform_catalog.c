/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * OS-Neutral Hardware Backend Taxonomy & Platform Introspection Catalog (ADR-0009).
 * Explicitly classifies host CPUs, discrete GPUs (NVIDIA CUDA, AMD ROCm),
 * unified GPUs (Apple Metal, Vulkan), and AI NPUs (Huawei Ascend CANN/ACL)
 * so macOS/Metal development never leaks into core platform abstractions.
 */

#include "kont_internal.h"

#include <stddef.h>

static const kont_backend_descriptor_t g_backend_catalog[KONT_BACKEND_COUNT] = {
    [KONT_BACKEND_CPU] = {
        .backend_id             = KONT_BACKEND_CPU,
        .name                   = "cpu",
        .vendor                 = "Portable",
        .runtime_api            = "C11/SIMD/POSIX",
        .device_class           = KONT_DEVICE_CLASS_CPU,
        .supported_os_mask      = KONT_OS_POSIX,
        .supports_vmm           = 0u,
        .supports_0ulp_contract = 1u
    },
    [KONT_BACKEND_METAL] = {
        .backend_id             = KONT_BACKEND_METAL,
        .name                   = "metal",
        .vendor                 = "Apple",
        .runtime_api            = "Metal/MSL",
        .device_class           = KONT_DEVICE_CLASS_UNIFIED_GPU,
        .supported_os_mask      = KONT_OS_DARWIN,
        .supports_vmm           = 0u,
        .supports_0ulp_contract = 1u
    },
    [KONT_BACKEND_CUDA] = {
        .backend_id             = KONT_BACKEND_CUDA,
        .name                   = "cuda",
        .vendor                 = "NVIDIA",
        .runtime_api            = "CUDA/cuBLAS/VMM",
        .device_class           = KONT_DEVICE_CLASS_DISCRETE_GPU,
        .supported_os_mask      = KONT_OS_LINUX,
        .supports_vmm           = 1u,
        .supports_0ulp_contract = 1u
    },
    [KONT_BACKEND_ROCM] = {
        .backend_id             = KONT_BACKEND_ROCM,
        .name                   = "rocm",
        .vendor                 = "AMD",
        .runtime_api            = "ROCm/HIP/rocBLAS",
        .device_class           = KONT_DEVICE_CLASS_DISCRETE_GPU,
        .supported_os_mask      = KONT_OS_LINUX,
        .supports_vmm           = 1u,
        .supports_0ulp_contract = 1u
    },
    [KONT_BACKEND_VULKAN] = {
        .backend_id             = KONT_BACKEND_VULKAN,
        .name                   = "vulkan",
        .vendor                 = "Khronos",
        .runtime_api            = "Vulkan Compute",
        .device_class           = KONT_DEVICE_CLASS_UNIFIED_GPU,
        .supported_os_mask      = KONT_OS_LINUX,
        .supports_vmm           = 0u,
        .supports_0ulp_contract = 1u
    },
    [KONT_BACKEND_ASCEND] = {
        .backend_id             = KONT_BACKEND_ASCEND,
        .name                   = "ascend",
        .vendor                 = "Huawei",
        .runtime_api            = "CANN/AscendCL",
        .device_class           = KONT_DEVICE_CLASS_NPU,
        .supported_os_mask      = KONT_OS_LINUX,
        .supports_vmm           = 1u,
        .supports_0ulp_contract = 1u
    }
};

const char *kont_host_os_name(void) {
#if defined(__linux__)
    return "linux";
#elif defined(__APPLE__)
    return "darwin";
#else
    return "unsupported";
#endif
}

const char *kont_host_arch_name(void) {
#if defined(__aarch64__) || defined(_M_ARM64)
    return "arm64";
#elif defined(__x86_64__) || defined(_M_X64)
    return "x86_64";
#elif defined(__riscv) && (__riscv_xlen == 64)
    return "riscv64";
#else
    return "unknown";
#endif
}

uint32_t kont_backend_count(void) {
    return (uint32_t)KONT_BACKEND_COUNT;
}

const kont_backend_descriptor_t *kont_backend_descriptor(kont_backend_id_t id) {
    if ((int32_t)id < 0 || (uint32_t)id >= (uint32_t)KONT_BACKEND_COUNT) return NULL;
    return &g_backend_catalog[(uint32_t)id];
}

static const kont_backend_descriptor_t *resolve_descriptor(const char *backend_name) {
    int32_t id = kont_backend_parse(backend_name);
    if (id == (int32_t)KONT_BACKEND_AUTO) {
        kont_backend_info_t info;
        if (kont_backend_probe("auto", &info) && info.available) {
            return kont_backend_descriptor(info.backend_id);
        }
        return kont_backend_descriptor(KONT_BACKEND_CPU);
    }
    if (id < 0 || (uint32_t)id >= (uint32_t)KONT_BACKEND_COUNT) return NULL;
    return kont_backend_descriptor((kont_backend_id_t)id);
}

const char *kont_backend_vendor(const char *backend_name) {
    const kont_backend_descriptor_t *d = resolve_descriptor(backend_name);
    return d ? d->vendor : "unknown";
}

const char *kont_backend_runtime_api(const char *backend_name) {
    const kont_backend_descriptor_t *d = resolve_descriptor(backend_name);
    return d ? d->runtime_api : "unknown";
}

int32_t kont_backend_device_class(const char *backend_name) {
    const kont_backend_descriptor_t *d = resolve_descriptor(backend_name);
    return d ? (int32_t)d->device_class : -1;
}

uint32_t kont_backend_os_mask(const char *backend_name) {
    const kont_backend_descriptor_t *d = resolve_descriptor(backend_name);
    return d ? d->supported_os_mask : 0u;
}
