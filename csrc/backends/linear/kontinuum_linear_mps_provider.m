/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Bare-Device-Pointer External Commodity Linear Provider
 * (`csrc/backends/linear/kontinuum_linear_mps_provider.m`).
 *
 * Zero Python, zero `libtorch`, zero intermediate tensor copies:
 *   - Consumes bare `id<MTLBuffer>` (`buf_a`, `buf_w`, `buf_c`) and
 *     `id<MTLCommandBuffer>` (`stream_or_cb`) via `kont_linear_gemm_desc_t`.
 *   - Registers cleanly through the public `kont_linear_register_external()` VTable
 *     with `supports_audit_0ulp = 0` so `Audit0ULP` (`det=1`) NEVER dispatches
 *     through it (`ModelSpecDecoupling.lean::external_commodity_never_downgrades_audit`).
 *   - Encodes Apple's vendor AMX/GPU `MPSMatrixMultiplication` directly for
 *     `FastCommodity` dense F16/F32 prefill/large-batch waves (`kappa -> 1.0`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kont_linear_backend.h"
#include "metal_internal.h"

#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static _Atomic uint64_t g_mps_ext_dispatches = 0ULL;
static _Atomic uint64_t g_mps_ext_fallbacks  = 0ULL;

static int32_t mps_ext_available(void) {
    return kont_backend_available("metal");
}

static MPSMatrixMultiplication *mps_ext_get_mm(kont_metal_runtime_t *rt,
                                               kont_metal_ctx_t *mc,
                                               uint32_t B, uint32_t N, uint32_t K) {
    if (mc) {
        for (uint32_t i = 0u; i < mc->mps_cache_len; ++i) {
            if (mc->mps_cache[i].B == B && mc->mps_cache[i].N == N && mc->mps_cache[i].K == K) {
                return mc->mps_cache[i].mm;
            }
        }
    }
    MPSMatrixMultiplication *mm =
        [[MPSMatrixMultiplication alloc] initWithDevice:rt->device
                                          transposeLeft:NO
                                         transposeRight:YES
                                             resultRows:B
                                          resultColumns:N
                                        interiorColumns:K
                                                  alpha:1.0
                                                   beta:0.0];
    if (mc && mc->mps_cache_len < KONT_MPS_CACHE_CAP) {
        uint32_t idx = mc->mps_cache_len++;
        mc->mps_cache[idx].B  = B;
        mc->mps_cache[idx].N  = N;
        mc->mps_cache[idx].K  = K;
        mc->mps_cache[idx].mm = mm;
    }
    return mm;
}

static int32_t mps_ext_encode_gemm(const kont_linear_gemm_desc_t *desc) {
    if (!desc || !desc->stream_or_cb || !desc->buf_a || !desc->buf_w || !desc->buf_c) {
        return -1;
    }
    /* Defense-in-depth fail-closed custody: NEVER execute under Audit0ULP! */
    if (desc->mode == KONT_LINEAR_MODE_AUDIT_0ULP) {
        return 0;
    }
    if (desc->B == 0u || desc->N == 0u || desc->K == 0u) {
        return 0;
    }
    /* For tiny decode batches (B < 16), custom zero-conversion MSL GEMV wins;
     * return 0 so FastCommodity falls back cleanly to built-in MSL. */
    if (desc->B < 16u) {
        atomic_fetch_add_explicit(&g_mps_ext_fallbacks, 1ULL, memory_order_relaxed);
        return 0;
    }

    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt || !rt->ready) return 0;

    id<MTLCommandBuffer> cb = (__bridge id<MTLCommandBuffer>)desc->stream_or_cb;
    id<MTLBuffer> bufA = (__bridge id<MTLBuffer>)desc->buf_a;
    id<MTLBuffer> bufW = (__bridge id<MTLBuffer>)desc->buf_w;
    id<MTLBuffer> bufC = (__bridge id<MTLBuffer>)desc->buf_c;
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)desc->aux_state;

    if (desc->weight_dtype == (uint32_t)KONT_DTYPE_F16) {
        if (!mc || !mc->buf_A_f16) {
            atomic_fetch_add_explicit(&g_mps_ext_fallbacks, 1ULL, memory_order_relaxed);
            return 0;
        }
        uint32_t bk_len = desc->B * desc->K;
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_f32_to_f16];
        [enc setBuffer:bufA          offset:0 atIndex:0];
        [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:1];
        [enc setBytes:&bk_len length:sizeof(bk_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bk_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc endEncoding];

        MPSMatrixDescriptor *descA =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->B columns:desc->K
                                                 rowBytes:(size_t)desc->K * sizeof(uint16_t)
                                                 dataType:MPSDataTypeFloat16];
        MPSMatrixDescriptor *descW =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->N columns:desc->K
                                                 rowBytes:(size_t)desc->K * sizeof(uint16_t)
                                                 dataType:MPSDataTypeFloat16];
        MPSMatrixDescriptor *descC =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->B columns:desc->N
                                                 rowBytes:(size_t)desc->N * sizeof(float)
                                                 dataType:MPSDataTypeFloat32];
        MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:mc->buf_A_f16 descriptor:descA];
        MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW          descriptor:descW];
        MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC          descriptor:descC];
        MPSMatrixMultiplication *mm = mps_ext_get_mm(rt, mc, desc->B, desc->N, desc->K);
        [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
        atomic_fetch_add_explicit(&g_mps_ext_dispatches, 1ULL, memory_order_relaxed);
        return 1;
    }

    if (desc->weight_dtype == (uint32_t)KONT_DTYPE_F32) {
        MPSMatrixDescriptor *descA =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->B columns:desc->K
                                                 rowBytes:(size_t)desc->K * sizeof(float)
                                                 dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descW =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->N columns:desc->K
                                                 rowBytes:(size_t)desc->K * sizeof(float)
                                                 dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descC =
            [MPSMatrixDescriptor matrixDescriptorWithRows:desc->B columns:desc->N
                                                 rowBytes:(size_t)desc->N * sizeof(float)
                                                 dataType:MPSDataTypeFloat32];
        MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:bufA descriptor:descA];
        MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW descriptor:descW];
        MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
        MPSMatrixMultiplication *mm = mps_ext_get_mm(rt, mc, desc->B, desc->N, desc->K);
        [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
        atomic_fetch_add_explicit(&g_mps_ext_dispatches, 1ULL, memory_order_relaxed);
        return 1;
    }

    return 0;
}

static const kont_linear_ops_t g_mps_ext_ops = {
    .id                  = KONT_LINEAR_PROV_EXTERNAL_C,
    .name                = "metal-mps-ext-v1",
    .device_backend      = KONT_BACKEND_METAL,
    .supports_audit_0ulp = 0,
    .dtype_mask          = KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F16) |
                           KONT_LINEAR_DTYPE_BIT(KONT_DTYPE_F32),
    .available           = mps_ext_available,
    .encode_gemm         = mps_ext_encode_gemm
};

int32_t kont_linear_mps_register_external(void) {
    if (!mps_ext_available()) return 0;
    return kont_linear_register_external(&g_mps_ext_ops);
}

int32_t kont_linear_mps_unregister_external(void) {
    return kont_linear_register_external(NULL);
}

uint64_t kont_linear_mps_dispatch_count(void) {
    return atomic_load_explicit(&g_mps_ext_dispatches, memory_order_acquire);
}

uint64_t kont_linear_mps_fallback_count(void) {
    return atomic_load_explicit(&g_mps_ext_fallbacks, memory_order_acquire);
}

void kont_linear_mps_reset_stats(void) {
    atomic_store_explicit(&g_mps_ext_dispatches, 0ULL, memory_order_release);
    atomic_store_explicit(&g_mps_ext_fallbacks, 0ULL, memory_order_release);
}
#endif
