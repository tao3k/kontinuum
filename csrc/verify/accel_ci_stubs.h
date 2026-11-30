/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable Host Mock Header for Huawei Ascend (CANN/AscendCL) & AMD ROCm/HIP
 * CI ABI & Lifecycle Verification (`ADR-0009`).
 *
 * Strictly CI-only: enables `csrc/backends/ascend/ascend_backend.c` and
 * `csrc/backends/rocm/rocm_backend.c` to compile under `-std=c11 -Wall -Wextra -Werror`
 * on any POSIX host (Linux x86-64 / macOS ARM64) without physical NPU/AMD SDKs,
 * verifying full 18-field `kont_backend_ops_t` vtable integrity, ACL stream
 * lifecycle/OOM rollback, and Lean Theorem 15 fail-closed 0-ULP enforcement.
 * NEVER linked into production binaries or claimed as physical hardware qualification.
 */

#ifndef KONT_ACCEL_CI_STUBS_H
#define KONT_ACCEL_CI_STUBS_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

/* =========================================================================
 * 1. Huawei Ascend CANN / AscendCL (`acl/acl.h`, `acl/acl_rt.h`) CI Mock
 * ========================================================================= */
#if defined(KONT_ASCEND_CI_HOST_HARNESS)

typedef int32_t aclError;
typedef void   *aclrtStream;

enum {
    ACL_SUCCESS                  = 0,
    ACL_ERROR_REPEAT_INITIALIZE  = 100002,
    ACL_ERROR_RT_FAILURE         = 507001
};

typedef enum {
    ACL_HBM_MEM = 1
} aclrtMemAttr;

typedef struct {
    int32_t  init_calls;
    uint32_t device_count;
    int32_t  fail_create_stream;
    uint32_t live_streams;
    uint32_t sync_calls;
    uint32_t destroy_calls;
    uint64_t next_stream_id;
} kont_ascend_ci_mock_t;

static kont_ascend_ci_mock_t g_ascend_ci_mock = {
    0, 1u, 0, 0u, 0u, 0u, 1u
};

static inline void kont_ascend_ci_mock_reset(uint32_t dev_cnt, int32_t fail_stream) {
    g_ascend_ci_mock.device_count       = dev_cnt;
    g_ascend_ci_mock.fail_create_stream = fail_stream;
    g_ascend_ci_mock.live_streams       = 0u;
    g_ascend_ci_mock.sync_calls         = 0u;
    g_ascend_ci_mock.destroy_calls      = 0u;
    g_ascend_ci_mock.next_stream_id     = 1u;
}

static inline aclError aclInit(const char *configPath) {
    (void)configPath;
    g_ascend_ci_mock.init_calls++;
    return (g_ascend_ci_mock.init_calls > 1) ? ACL_ERROR_REPEAT_INITIALIZE : ACL_SUCCESS;
}

static inline aclError aclrtGetDeviceCount(uint32_t *count) {
    if (!count) return ACL_ERROR_RT_FAILURE;
    *count = g_ascend_ci_mock.device_count;
    return ACL_SUCCESS;
}

static inline const char *aclrtGetSocName(void) {
    return "910B4";
}

static inline aclError aclrtSetDevice(int32_t deviceId) {
    if (deviceId < 0 || (uint32_t)deviceId >= g_ascend_ci_mock.device_count) {
        return ACL_ERROR_RT_FAILURE;
    }
    return ACL_SUCCESS;
}

static inline aclError aclrtGetMemInfo(aclrtMemAttr attr, size_t *free_bytes, size_t *total_bytes) {
    (void)attr;
    if (!free_bytes || !total_bytes) return ACL_ERROR_RT_FAILURE;
    *total_bytes = 64ULL * 1024ULL * 1024ULL * 1024ULL; /* 64 GiB HBM */
    *free_bytes  = 60ULL * 1024ULL * 1024ULL * 1024ULL;
    return ACL_SUCCESS;
}

static inline aclError aclrtCreateStream(aclrtStream *stream) {
    if (!stream || g_ascend_ci_mock.fail_create_stream) return ACL_ERROR_RT_FAILURE;
    uintptr_t handle = (uintptr_t)(0xA5C00000ULL + (g_ascend_ci_mock.next_stream_id++ << 4u));
    *stream = (aclrtStream)handle;
    g_ascend_ci_mock.live_streams++;
    return ACL_SUCCESS;
}

static inline aclError aclrtSynchronizeStream(aclrtStream stream) {
    if (!stream) return ACL_ERROR_RT_FAILURE;
    g_ascend_ci_mock.sync_calls++;
    return ACL_SUCCESS;
}

static inline aclError aclrtDestroyStream(aclrtStream stream) {
    if (!stream || g_ascend_ci_mock.live_streams == 0u) return ACL_ERROR_RT_FAILURE;
    g_ascend_ci_mock.live_streams--;
    g_ascend_ci_mock.destroy_calls++;
    return ACL_SUCCESS;
}

#endif /* KONT_ASCEND_CI_HOST_HARNESS */

/* =========================================================================
 * 2. AMD ROCm / HIP (`hip/hip_runtime.h`) CI Mock
 * ========================================================================= */
#if defined(KONT_ROCM_CI_HOST_HARNESS)

typedef int32_t hipError_t;

enum {
    hipSuccess               = 0,
    hipErrorNoDevice         = 100,
    hipErrorInvalidDevice    = 101
};

typedef struct {
    char   name[256];
    size_t totalGlobalMem;
} hipDeviceProp_t;

typedef struct {
    int32_t device_count;
} kont_rocm_ci_mock_t;

static kont_rocm_ci_mock_t g_rocm_ci_mock = { 1 };

static inline void kont_rocm_ci_mock_reset(int32_t dev_cnt) {
    g_rocm_ci_mock.device_count = dev_cnt;
}

static inline hipError_t hipGetDeviceCount(int *count) {
    if (!count) return hipErrorNoDevice;
    *count = g_rocm_ci_mock.device_count;
    return hipSuccess;
}

static inline hipError_t hipGetDeviceProperties(hipDeviceProp_t *prop, int deviceId) {
    if (!prop || deviceId < 0 || deviceId >= g_rocm_ci_mock.device_count) {
        return hipErrorInvalidDevice;
    }
    memset(prop, 0, sizeof(*prop));
    snprintf(prop->name, sizeof(prop->name), "AMD Instinct MI300X");
    prop->totalGlobalMem = 192ULL * 1024ULL * 1024ULL * 1024ULL; /* 192 GiB HBM3 */
    return hipSuccess;
}

#endif /* KONT_ROCM_CI_HOST_HARNESS */

#endif /* KONT_ACCEL_CI_STUBS_H */
