/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Live-Evolution Isolated Metal Candidate PSO Hot-Compile, 0-ULP Diff Gate,
 * `B=1 == B=N` Batch-Invariance Verification, Read-Only Input/Weight FNV-1a
 * Integrity Guard, and ARC-Safe Atomic Live PSO Promotion / Genesis Rollback.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "shaders_looped_depth.h"

#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static _Atomic int32_t  g_metal_eval_healthy = 1;
static _Atomic uint64_t g_metal_eval_compile_us = 0;
static _Atomic uint64_t g_metal_eval_baseline_us = 0;
static _Atomic uint64_t g_metal_eval_candidate_us = 0;
static _Atomic uint64_t g_metal_pso_generation = 0;

static uint64_t kont_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)(ts.tv_nsec / 1000L);
}

static uint64_t kont_fnv1a64_bytes(const void *ptr, size_t nbytes) {
    const uint8_t *p = (const uint8_t *)ptr;
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < nbytes; ++i) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static id<MTLComputePipelineState> compile_candidate_pso(kont_metal_runtime_t *rt,
                                                         const char *msl_source,
                                                         const char *fn_name) {
    uint64_t t0 = kont_now_us();
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    NSString *srcStr = [NSString stringWithUTF8String:msl_source];
    NSString *fnStr  = [NSString stringWithUTF8String:fn_name];
    if (!srcStr || !fnStr) {
        atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
        return nil;
    }
    NSError *err = nil;
    id<MTLLibrary> lib = [rt->device newLibraryWithSource:srcStr options:opts error:&err];
    if (!lib) {
        atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
        return nil;
    }
    id<MTLComputePipelineState> pso = kont_metal_compile_pso(rt->device, lib, fnStr);
    atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
    return pso;
}

int32_t kont_metal_eval_is_healthy(void) {
    return atomic_load_explicit(&g_metal_eval_healthy, memory_order_acquire);
}

void kont_metal_eval_trip_fault(void) {
    atomic_store_explicit(&g_metal_eval_healthy, 0, memory_order_release);
}

void kont_metal_eval_reset_worker(void) {
    atomic_store_explicit(&g_metal_eval_healthy, 1, memory_order_release);
}

uint64_t kont_metal_eval_last_compile_us(void) {
    return atomic_load_explicit(&g_metal_eval_compile_us, memory_order_acquire);
}

uint64_t kont_metal_eval_last_baseline_us(void) {
    return atomic_load_explicit(&g_metal_eval_baseline_us, memory_order_acquire);
}

uint64_t kont_metal_eval_last_candidate_us(void) {
    return atomic_load_explicit(&g_metal_eval_candidate_us, memory_order_acquire);
}

static int32_t eval_rmsnorm_internal(const char *msl_source,
                                     const char *fn_name,
                                     uint32_t dim,
                                     uint32_t batch_size,
                                     id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim == 0 || batch_size == 0) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t x_bytes   = (size_t)batch_size * row_bytes;
        size_t w_bytes   = row_bytes;
        id<MTLBuffer> bufX      = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW      = [rt->device newBufferWithLength:w_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYBase  = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYCand  = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYCand1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        if (!bufX || !bufW || !bufYBase || !bufYCand || !bufYCand1) return -4;

        float *x = (float *)bufX.contents;
        float *w = (float *)bufW.contents;
        for (uint32_t i = 0; i < dim; ++i) {
            w[i] = 0.75f + 0.001f * (float)(i % 31u);
        }
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t i = 0; i < dim; ++i) {
                x[(size_t)b * dim + i] = ((float)((b * 37u + i * 17u) % 97u) - 48.0f) * 0.05f;
            }
        }
        memset(bufYBase.contents, 0, x_bytes);
        memset(bufYCand.contents, 0, x_bytes);
        memset(bufYCand1.contents, 0, row_bytes);

        uint64_t x_fp_before = kont_fnv1a64_bytes(bufX.contents, x_bytes);
        uint64_t w_fp_before = kont_fnv1a64_bytes(bufW.contents, w_bytes);
        host_rms_params_t pN = {batch_size, dim, 1e-6f};
        host_rms_params_t p1 = {1u, dim, 1e-6f};

        /* 1. Immutable Genesis Certified Baseline PSO execution */
        id<MTLCommandBuffer> cbBase = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encBase = [cbBase computeCommandEncoder];
        [encBase setComputePipelineState:rt->base_pso_rmsnorm_0ulp];
        [encBase setBuffer:bufX     offset:0 atIndex:0];
        [encBase setBuffer:bufW     offset:0 atIndex:1];
        [encBase setBuffer:bufYBase offset:0 atIndex:2];
        [encBase setBytes:&pN length:sizeof(pN) atIndex:3];
        [encBase dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [encBase endEncoding];
        uint64_t tb0 = kont_now_us();
        [cbBase commit];
        [cbBase waitUntilCompleted];
        uint64_t base_us = kont_now_us() - tb0;
        if (cbBase.GPUEndTime > cbBase.GPUStartTime) {
            base_us = (uint64_t)((cbBase.GPUEndTime - cbBase.GPUStartTime) * 1e6);
        }
        atomic_store_explicit(&g_metal_eval_baseline_us, base_us, memory_order_release);
        if (cbBase.status != MTLCommandBufferStatusCompleted) {
            kont_metal_eval_trip_fault();
            return -4;
        }

        /* 2. Isolated Candidate PSO execution (both B=batch_size and B=1 batch-invariance probe) */
        id<MTLCommandBuffer> cbCand = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encCand = [cbCand computeCommandEncoder];
        [encCand setComputePipelineState:cand_pso];
        [encCand setBuffer:bufX     offset:0 atIndex:0];
        [encCand setBuffer:bufW     offset:0 atIndex:1];
        [encCand setBuffer:bufYCand offset:0 atIndex:2];
        [encCand setBytes:&pN length:sizeof(pN) atIndex:3];
        [encCand dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [encCand setBuffer:bufX      offset:0 atIndex:0];
        [encCand setBuffer:bufW      offset:0 atIndex:1];
        [encCand setBuffer:bufYCand1 offset:0 atIndex:2];
        [encCand setBytes:&p1 length:sizeof(p1) atIndex:3];
        [encCand dispatchThreadgroups:MTLSizeMake(1, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [encCand endEncoding];
        uint64_t tc0 = kont_now_us();
        [cbCand commit];
        [cbCand waitUntilCompleted];
        uint64_t cand_us = kont_now_us() - tc0;
        if (cbCand.GPUEndTime > cbCand.GPUStartTime) {
            cand_us = (uint64_t)((cbCand.GPUEndTime - cbCand.GPUStartTime) * 1e6);
        }
        atomic_store_explicit(&g_metal_eval_candidate_us, cand_us, memory_order_release);
        if (cbCand.status != MTLCommandBufferStatusCompleted) {
            kont_metal_eval_trip_fault();
            return -4;
        }

        /* 3. Verify BOTH read-only input activation & weight buffer integrity */
        uint64_t x_fp_after = kont_fnv1a64_bytes(bufX.contents, x_bytes);
        uint64_t w_fp_after = kont_fnv1a64_bytes(bufW.contents, w_bytes);
        if (x_fp_after != x_fp_before || w_fp_after != w_fp_before) {
            kont_metal_eval_trip_fault();
            return -3;
        }

        /* 4. Require BOTH exact 0-ULP parity vs immutable genesis baseline AND B=1==B=N invariance */
        int match_base = (memcmp(bufYBase.contents, bufYCand.contents, x_bytes) == 0);
        int match_b1   = (memcmp(bufYCand1.contents, bufYCand.contents, row_bytes) == 0);
        if (match_base && match_b1) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_rmsnorm_candidate_0ulp(const char *msl_source,
                                               const char *fn_name,
                                               uint32_t dim,
                                               uint32_t batch_size) {
    return eval_rmsnorm_internal(msl_source, fn_name, dim, batch_size, NULL);
}

static int32_t eval_residual_rmsnorm_internal(const char *msl_source,
                                              const char *fn_name,
                                              uint32_t dim,
                                              uint32_t batch_size,
                                              id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim == 0 || batch_size == 0) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t x_bytes   = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufXBase  = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufXCand  = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufXCand1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufAdd    = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW      = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYBase  = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYCand  = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYCand1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        if (!bufXBase || !bufXCand || !bufXCand1 || !bufAdd || !bufW || !bufYBase || !bufYCand || !bufYCand1) return -4;

        float *xb = (float *)bufXBase.contents;
        float *ad = (float *)bufAdd.contents;
        float *w  = (float *)bufW.contents;
        for (uint32_t i = 0; i < dim; ++i) w[i] = 0.75f + 0.001f * (float)(i % 31u);
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t i = 0; i < dim; ++i) {
                size_t idx = (size_t)b * dim + i;
                xb[idx] = ((float)((b * 37u + i * 17u) % 97u) - 48.0f) * 0.05f;
                ad[idx] = ((float)((b * 23u + i * 29u) % 89u) - 44.0f) * 0.03f;
            }
        }
        memcpy(bufXCand.contents,  bufXBase.contents, x_bytes);
        memcpy(bufXCand1.contents, bufXBase.contents, row_bytes);
        memset(bufYBase.contents,  0, x_bytes);
        memset(bufYCand.contents,  0, x_bytes);
        memset(bufYCand1.contents, 0, row_bytes);

        uint64_t add_fp_before = kont_fnv1a64_bytes(bufAdd.contents, x_bytes);
        uint64_t w_fp_before   = kont_fnv1a64_bytes(bufW.contents, row_bytes);
        host_rms_params_t pN = {batch_size, dim, 1e-6f};
        host_rms_params_t p1 = {1u, dim, 1e-6f};

        id<MTLCommandBuffer> cbBase = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encBase = [cbBase computeCommandEncoder];
        [encBase setComputePipelineState:rt->base_pso_residual_add_rmsnorm_0ulp];
        [encBase setBuffer:bufXBase offset:0 atIndex:0];
        [encBase setBuffer:bufAdd   offset:0 atIndex:1];
        [encBase setBuffer:bufW     offset:0 atIndex:2];
        [encBase setBuffer:bufYBase offset:0 atIndex:3];
        [encBase setBytes:&pN length:sizeof(pN) atIndex:4];
        [encBase dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [encBase endEncoding];
        uint64_t tb0 = kont_now_us();
        [cbBase commit];
        [cbBase waitUntilCompleted];
        uint64_t base_us = kont_now_us() - tb0;
        if (cbBase.GPUEndTime > cbBase.GPUStartTime) base_us = (uint64_t)((cbBase.GPUEndTime - cbBase.GPUStartTime) * 1e6);
        atomic_store_explicit(&g_metal_eval_baseline_us, base_us, memory_order_release);
        if (cbBase.status != MTLCommandBufferStatusCompleted) { kont_metal_eval_trip_fault(); return -4; }

        id<MTLCommandBuffer> cbCand = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encCand = [cbCand computeCommandEncoder];
        [encCand setComputePipelineState:cand_pso];
        [encCand setBuffer:bufXCand offset:0 atIndex:0];
        [encCand setBuffer:bufAdd   offset:0 atIndex:1];
        [encCand setBuffer:bufW     offset:0 atIndex:2];
        [encCand setBuffer:bufYCand offset:0 atIndex:3];
        [encCand setBytes:&pN length:sizeof(pN) atIndex:4];
        [encCand dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [encCand setBuffer:bufXCand1 offset:0 atIndex:0];
        [encCand setBuffer:bufAdd    offset:0 atIndex:1];
        [encCand setBuffer:bufW      offset:0 atIndex:2];
        [encCand setBuffer:bufYCand1 offset:0 atIndex:3];
        [encCand setBytes:&p1 length:sizeof(p1) atIndex:4];
        [encCand dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [encCand endEncoding];
        uint64_t tc0 = kont_now_us();
        [cbCand commit];
        [cbCand waitUntilCompleted];
        uint64_t cand_us = kont_now_us() - tc0;
        if (cbCand.GPUEndTime > cbCand.GPUStartTime) cand_us = (uint64_t)((cbCand.GPUEndTime - cbCand.GPUStartTime) * 1e6);
        atomic_store_explicit(&g_metal_eval_candidate_us, cand_us, memory_order_release);
        if (cbCand.status != MTLCommandBufferStatusCompleted) { kont_metal_eval_trip_fault(); return -4; }

        if (kont_fnv1a64_bytes(bufAdd.contents, x_bytes) != add_fp_before ||
            kont_fnv1a64_bytes(bufW.contents, row_bytes) != w_fp_before) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        int match_x  = (memcmp(bufXBase.contents, bufXCand.contents, x_bytes) == 0);
        int match_y  = (memcmp(bufYBase.contents, bufYCand.contents, x_bytes) == 0);
        int match_b1 = (memcmp(bufXCand1.contents, bufXCand.contents, row_bytes) == 0) &&
                       (memcmp(bufYCand1.contents, bufYCand.contents, row_bytes) == 0);
        if (match_x && match_y && match_b1) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_residual_rmsnorm_candidate_0ulp(const char *msl_source,
                                                        const char *fn_name,
                                                        uint32_t dim,
                                                        uint32_t batch_size) {
    return eval_residual_rmsnorm_internal(msl_source, fn_name, dim, batch_size, NULL);
}

static int32_t eval_q4_gemm_internal(const char *msl_source,
                                     const char *fn_name,
                                     uint32_t dim,
                                     uint32_t batch_size,
                                     id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim == 0 || (dim & 31u) != 0u || batch_size == 0) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t qs_off    = kont_q4_qs_bytes(dim, dim);
        size_t mat_bytes = kont_q4_matrix_bytes(dim, dim);
        id<MTLBuffer> bufA     = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW     = [rt->device newBufferWithLength:mat_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCBase = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCCand = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCC1   = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufCBase || !bufCCand || !bufCC1) return -4;

        float *a = (float *)bufA.contents;
        uint8_t *wraw = (uint8_t *)bufW.contents;
        uint32_t *qs = (uint32_t *)wraw;
        __fp16 *sc = (__fp16 *)(wraw + qs_off);
        uint32_t nb = dim / 32u;
        for (uint32_t n = 0; n < dim; ++n) {
            for (uint32_t blk = 0; blk < nb; ++blk) {
                sc[(size_t)n * nb + blk] = (__fp16)(0.03f + 0.01f * sinf((float)(n * 17u + blk)));
                for (uint32_t w = 0; w < 4u; ++w) {
                    qs[((size_t)n * nb + blk) * 4u + w] = 0x9753ECA8u ^ ((n + 1u) * 2654435761u + blk * 31u + w);
                }
            }
        }
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                a[(size_t)b * dim + k] = (b == 0) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
            }
        }
        memset(bufCBase.contents, 0, row_bytes * batch_size);
        memset(bufCCand.contents, 0, row_bytes * batch_size);
        memset(bufCC1.contents, 0, row_bytes);

        uint64_t a_fp_before = kont_fnv1a64_bytes(bufA.contents, row_bytes * batch_size);
        uint64_t w_fp_before = kont_fnv1a64_bytes(bufW.contents, mat_bytes);
        host_q4_gemm_params_t pN = {(uint64_t)qs_off, batch_size, dim, dim, 0u};
        host_q4_gemm_params_t p1 = {(uint64_t)qs_off, 1u, dim, dim, 0u};
        MTLSize gridN = MTLSizeMake((dim + 63u) / 64u, (batch_size + 7u) / 8u, 1);
        MTLSize grid1 = MTLSizeMake((dim + 63u) / 64u, 1, 1);

        /* 1. Immutable Genesis Certified Baseline Q4_0 8x64 PSO */
        id<MTLCommandBuffer> cbBase = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encBase = [cbBase computeCommandEncoder];
        [encBase setComputePipelineState:rt->base_pso_gemm_q4_8x64];
        [encBase setBuffer:bufA     offset:0 atIndex:0];
        [encBase setBuffer:bufW     offset:0 atIndex:1];
        [encBase setBuffer:bufCBase offset:0 atIndex:2];
        [encBase setBytes:&pN length:sizeof(pN) atIndex:3];
        [encBase dispatchThreadgroups:gridN threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [encBase endEncoding];
        uint64_t tb0 = kont_now_us();
        [cbBase commit];
        [cbBase waitUntilCompleted];
        uint64_t base_us = kont_now_us() - tb0;
        if (cbBase.GPUEndTime > cbBase.GPUStartTime) {
            base_us = (uint64_t)((cbBase.GPUEndTime - cbBase.GPUStartTime) * 1e6);
        }
        atomic_store_explicit(&g_metal_eval_baseline_us, base_us, memory_order_release);
        if (cbBase.status != MTLCommandBufferStatusCompleted) {
            kont_metal_eval_trip_fault();
            return -4;
        }

        /* 2. Isolated Candidate Q4_0 PSO (both B=batch_size and B=1 batch-invariance probe) */
        id<MTLCommandBuffer> cbCand = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encCand = [cbCand computeCommandEncoder];
        [encCand setComputePipelineState:cand_pso];
        [encCand setBuffer:bufA     offset:0 atIndex:0];
        [encCand setBuffer:bufW     offset:0 atIndex:1];
        [encCand setBuffer:bufCCand offset:0 atIndex:2];
        [encCand setBytes:&pN length:sizeof(pN) atIndex:3];
        [encCand dispatchThreadgroups:gridN threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

        [encCand setBuffer:bufA   offset:0 atIndex:0];
        [encCand setBuffer:bufW   offset:0 atIndex:1];
        [encCand setBuffer:bufCC1 offset:0 atIndex:2];
        [encCand setBytes:&p1 length:sizeof(p1) atIndex:3];
        [encCand dispatchThreadgroups:grid1 threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [encCand endEncoding];
        uint64_t tc0 = kont_now_us();
        [cbCand commit];
        [cbCand waitUntilCompleted];
        uint64_t cand_us = kont_now_us() - tc0;
        if (cbCand.GPUEndTime > cbCand.GPUStartTime) {
            cand_us = (uint64_t)((cbCand.GPUEndTime - cbCand.GPUStartTime) * 1e6);
        }
        atomic_store_explicit(&g_metal_eval_candidate_us, cand_us, memory_order_release);
        if (cbCand.status != MTLCommandBufferStatusCompleted) {
            kont_metal_eval_trip_fault();
            return -4;
        }

        /* 3. Verify BOTH read-only input activation & packed Q4_0 weight buffer integrity */
        uint64_t a_fp_after = kont_fnv1a64_bytes(bufA.contents, row_bytes * batch_size);
        uint64_t w_fp_after = kont_fnv1a64_bytes(bufW.contents, mat_bytes);
        if (a_fp_after != a_fp_before || w_fp_after != w_fp_before) {
            kont_metal_eval_trip_fault();
            return -3;
        }

        /* 4. Require BOTH exact 0-ULP parity vs immutable genesis baseline AND B=1==B=N invariance */
        int match_base = (memcmp(bufCBase.contents, bufCCand.contents, row_bytes * batch_size) == 0);
        int match_b1   = (memcmp(bufCC1.contents, bufCCand.contents, row_bytes) == 0);
        if (match_base && match_b1) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_q4_gemm_candidate_0ulp(const char *msl_source,
                                               const char *fn_name,
                                               uint32_t dim,
                                               uint32_t batch_size) {
    return eval_q4_gemm_internal(msl_source, fn_name, dim, batch_size, NULL);
}

static int32_t eval_flash_gqa_internal(const char *msl_source,
                                       const char *fn_name,
                                       uint32_t n_heads,
                                       uint32_t batch_size,
                                       id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || n_heads == 0 || (n_heads & 1u) != 0u || batch_size == 0) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        /* Build an authentic multi-branch COW-shared FP16 KV slab layout:
         * 4 shared ancestor prefix slabs (IDs 0..3) + 1 private tail slab per branch. */
        const uint32_t head_dim = 64u;
        const uint32_t n_kv_heads = (n_heads >= 4u) ? (n_heads / 4u) : 1u;
        const uint32_t H = n_heads * head_dim;
        const uint32_t KV = n_kv_heads * head_dim;
        const uint32_t tpb = 16u;
        const uint32_t shared_blocks = 4u;
        const uint32_t max_blocks_per_seq = shared_blocks + 1u;
        const uint32_t total_slabs = shared_blocks + batch_size;
        const uint32_t block_stride_elems = 2u * tpb * KV;

        size_t row_bytes      = (size_t)H * sizeof(float);
        size_t q_bytes        = (size_t)batch_size * row_bytes;
        size_t slab_bytes     = (size_t)total_slabs * block_stride_elems * sizeof(__fp16);
        size_t pt_bytes       = (size_t)batch_size * max_blocks_per_seq * sizeof(int32_t);
        size_t pos_bytes      = (size_t)batch_size * sizeof(uint32_t);
        size_t split_o_bytes  = (size_t)batch_size * 8u * H * sizeof(float);
        size_t split_ms_bytes = (size_t)batch_size * 8u * n_heads * 2u * sizeof(float);

        id<MTLBuffer> bufQ        = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSlab     = [rt->device newBufferWithLength:slab_bytes     options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPT       = [rt->device newBufferWithLength:pt_bytes       options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPos      = [rt->device newBufferWithLength:pos_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitO   = [rt->device newBufferWithLength:split_o_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitMS  = [rt->device newBufferWithLength:split_ms_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOutBase  = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOutCand  = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOutCand1 = [rt->device newBufferWithLength:row_bytes      options:MTLResourceStorageModeShared];
        if (!bufQ || !bufSlab || !bufPT || !bufPos || !bufSplitO || !bufSplitMS || !bufOutBase || !bufOutCand || !bufOutCand1) return -4;

        float *q = (float *)bufQ.contents;
        for (size_t i = 0; i < (size_t)batch_size * H; ++i) {
            q[i] = sinf((float)(i * 13u + 7u) * 0.017f) * 0.6f;
        }
        __fp16 *slabs = (__fp16 *)bufSlab.contents;
        for (size_t i = 0; i < (size_t)total_slabs * block_stride_elems; ++i) {
            slabs[i] = (__fp16)(cosf((float)(i * 11u + 3u) * 0.019f) * 0.4f);
        }
        int32_t *pt = (int32_t *)bufPT.contents;
        uint32_t *pos = (uint32_t *)bufPos.contents;
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < shared_blocks; ++k) {
                pt[(size_t)b * max_blocks_per_seq + k] = (int32_t)k; /* shared COW prefix */
            }
            pt[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)(shared_blocks + b); /* private tail */
            pos[b] = shared_blocks * tpb + (b % tpb);
        }
        memset(bufOutBase.contents, 0, q_bytes);
        memset(bufOutCand.contents, 0, q_bytes);
        memset(bufOutCand1.contents, 0, row_bytes);

        host_rope_params_t rp = {
            batch_size, H, KV, n_heads, n_kv_heads, head_dim, 0u, tpb,
            block_stride_elems, max_blocks_per_seq, 0u, 1u, 10000.0f, 0u
        };
        host_rope_params_t rp1 = rp;
        rp1.B = 1u;

        /* 1. Produce real Split-8 COW-Coalesced FlashGQA intermediate splits */
        id<MTLCommandBuffer> cbPrep = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encPrep = [cbPrep computeCommandEncoder];
        [encPrep setComputePipelineState:rt->pso_flash_gqa_f16_s8_d64];
        [encPrep setBuffer:bufQ       offset:0 atIndex:0];
        [encPrep setBuffer:bufSlab    offset:0 atIndex:1];
        [encPrep setBuffer:bufPT      offset:0 atIndex:2];
        [encPrep setBuffer:bufPos     offset:0 atIndex:3];
        [encPrep setBuffer:bufSplitO  offset:0 atIndex:4];
        [encPrep setBuffer:bufSplitMS offset:0 atIndex:5];
        [encPrep setBytes:&rp length:sizeof(rp) atIndex:6];
        [encPrep dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, 8)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [encPrep endEncoding];
        [cbPrep commit];
        [cbPrep waitUntilCompleted];
        if (cbPrep.status != MTLCommandBufferStatusCompleted) {
            kont_metal_eval_trip_fault();
            return -4;
        }

        uint64_t fp_o_before  = kont_fnv1a64_bytes(bufSplitO.contents, split_o_bytes);
        uint64_t fp_ms_before = kont_fnv1a64_bytes(bufSplitMS.contents, split_ms_bytes);

        /* 2. Immutable Genesis Certified Baseline FlashGQA Split-8 Merge */
        id<MTLCommandBuffer> cbBase = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encBase = [cbBase computeCommandEncoder];
        [encBase setComputePipelineState:rt->base_pso_flash_gqa_f16_s8_merge];
        [encBase setBuffer:bufSplitO  offset:0 atIndex:0];
        [encBase setBuffer:bufSplitMS offset:0 atIndex:1];
        [encBase setBuffer:bufOutBase offset:0 atIndex:2];
        [encBase setBytes:&rp length:sizeof(rp) atIndex:3];
        [encBase dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [encBase endEncoding];
        uint64_t tb0 = kont_now_us();
        [cbBase commit];
        [cbBase waitUntilCompleted];
        uint64_t base_us = kont_now_us() - tb0;
        if (cbBase.GPUEndTime > cbBase.GPUStartTime) {
            base_us = (uint64_t)((cbBase.GPUEndTime - cbBase.GPUStartTime) * 1e6);
        }
        atomic_store_explicit(&g_metal_eval_baseline_us, base_us, memory_order_release);
        if (cbBase.status != MTLCommandBufferStatusCompleted) {
            kont_metal_eval_trip_fault();
            return -4;
        }

        /* 3. Isolated Candidate FlashGQA Split-8 Merge (both B=batch_size and B=1 invariance) */
        id<MTLCommandBuffer> cbCand = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encCand = [cbCand computeCommandEncoder];
        [encCand setComputePipelineState:cand_pso];
        [encCand setBuffer:bufSplitO  offset:0 atIndex:0];
        [encCand setBuffer:bufSplitMS offset:0 atIndex:1];
        [encCand setBuffer:bufOutCand offset:0 atIndex:2];
        [encCand setBytes:&rp length:sizeof(rp) atIndex:3];
        [encCand dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [encCand setBuffer:bufSplitO   offset:0 atIndex:0];
        [encCand setBuffer:bufSplitMS  offset:0 atIndex:1];
        [encCand setBuffer:bufOutCand1 offset:0 atIndex:2];
        [encCand setBytes:&rp1 length:sizeof(rp1) atIndex:3];
        [encCand dispatchThreadgroups:MTLSizeMake(n_heads, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [encCand endEncoding];
        uint64_t tc0 = kont_now_us();
        [cbCand commit];
        [cbCand waitUntilCompleted];
        uint64_t cand_us = kont_now_us() - tc0;
        if (cbCand.GPUEndTime > cbCand.GPUStartTime) {
            cand_us = (uint64_t)((cbCand.GPUEndTime - cbCand.GPUStartTime) * 1e6);
        }
        atomic_store_explicit(&g_metal_eval_candidate_us, cand_us, memory_order_release);
        if (cbCand.status != MTLCommandBufferStatusCompleted) {
            kont_metal_eval_trip_fault();
            return -4;
        }

        /* 4. Verify read-only Split-8 attention buffers were not mutated */
        if (kont_fnv1a64_bytes(bufSplitO.contents, split_o_bytes) != fp_o_before ||
            kont_fnv1a64_bytes(bufSplitMS.contents, split_ms_bytes) != fp_ms_before) {
            kont_metal_eval_trip_fault();
            return -3;
        }

        int match_base = (memcmp(bufOutBase.contents, bufOutCand.contents, q_bytes) == 0);
        int match_b1   = (memcmp(bufOutCand1.contents, bufOutCand.contents, row_bytes) == 0);
        if (match_base && match_b1) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_flash_gqa_candidate_0ulp(const char *msl_source,
                                                 const char *fn_name,
                                                 uint32_t n_heads,
                                                 uint32_t batch_size) {
    return eval_flash_gqa_internal(msl_source, fn_name, n_heads, batch_size, NULL);
}

static id<MTLComputePipelineState> ensure_base_rmsnorm_fwht_pso(kont_metal_runtime_t *rt) {
    os_unfair_lock_lock(&rt->pso_swap_lock);
    id<MTLComputePipelineState> base = rt->base_pso_rmsnorm_fwht_0ulp;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    if (base) return base;

    NSString *fullSrc = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\n%@\n",
                         kKontinuumMslLoopedDepthPart];
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    NSError *err = nil;
    id<MTLLibrary> lib = [rt->device newLibraryWithSource:fullSrc options:opts error:&err];
    if (!lib) return nil;
    id<MTLComputePipelineState> pso = kont_metal_compile_pso(rt->device, lib, @"kont_msl_qwen35_rmsnorm_fwht_f32_0ulp");
    if (!pso) return nil;
    os_unfair_lock_lock(&rt->pso_swap_lock);
    if (!rt->base_pso_rmsnorm_fwht_0ulp) rt->base_pso_rmsnorm_fwht_0ulp = pso;
    base = rt->base_pso_rmsnorm_fwht_0ulp;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    return base;
}

static uint32_t choose_fwht_eval_block(uint32_t dim) {
    if (dim >= 1024u && (dim % 1024u) == 0u) return 1024u;
    if (dim >= 256u && (dim % 256u) == 0u) return 256u;
    if (dim >= 128u && (dim % 128u) == 0u) return 128u;
    if (dim >= 64u && (dim % 64u) == 0u) return 64u;
    return 32u;
}

static int32_t eval_rmsnorm_fwht_internal(const char *msl_source,
                                          const char *fn_name,
                                          uint32_t dim,
                                          uint32_t batch_size,
                                          id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 32u || (dim % 32u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_rmsnorm_fwht_pso(rt);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        uint32_t blk = choose_fwht_eval_block(dim);
        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t x_bytes   = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufX        = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW        = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSigns    = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYBase    = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRBase    = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYCand    = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRCand    = [rt->device newBufferWithLength:x_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYCand1   = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRCand1   = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        if (!bufX || !bufW || !bufSigns || !bufYBase || !bufRBase ||
            !bufYCand || !bufRCand || !bufYCand1 || !bufRCand1) return -4;

        float *x = (float *)bufX.contents;
        float *w = (float *)bufW.contents;
        float *s = (float *)bufSigns.contents;
        for (uint32_t i = 0u; i < dim; ++i) {
            w[i] = 0.75f + 0.001f * (float)(i % 31u);
            s[i] = ((i * 2654435761u) & 1u) ? -1.0f : 1.0f;
        }
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t i = 0u; i < dim; ++i) {
                x[(size_t)b * dim + i] = sinf(0.11f * (float)(i + 1u) + 0.29f * (float)(b + 1u));
            }
        }
        uint64_t fp_x = kont_fnv1a64_bytes(bufX.contents, x_bytes);
        uint64_t fp_w = kont_fnv1a64_bytes(bufW.contents, row_bytes);
        uint64_t fp_s = kont_fnv1a64_bytes(bufSigns.contents, row_bytes);

        typedef struct { uint32_t B; uint32_t H; float eps; uint32_t block; } kont_eval_rms_fwht_params_t;
        kont_eval_rms_fwht_params_t pN = { batch_size, dim, 1e-6f, blk };
        kont_eval_rms_fwht_params_t p1 = { 1u, dim, 1e-6f, blk };

        id<MTLCommandBuffer> cbBase = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encBase = [cbBase computeCommandEncoder];
        [encBase setComputePipelineState:base_pso];
        [encBase setBuffer:bufX     offset:0 atIndex:0];
        [encBase setBuffer:bufW     offset:0 atIndex:1];
        [encBase setBuffer:bufSigns offset:0 atIndex:2];
        [encBase setBuffer:bufYBase offset:0 atIndex:3];
        [encBase setBuffer:bufRBase offset:0 atIndex:4];
        [encBase setBytes:&pN length:sizeof(pN) atIndex:5];
        [encBase dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [encBase endEncoding];
        uint64_t tb0 = kont_now_us();
        [cbBase commit];
        [cbBase waitUntilCompleted];
        uint64_t base_us = kont_now_us() - tb0;
        if (cbBase.GPUEndTime > cbBase.GPUStartTime) base_us = (uint64_t)((cbBase.GPUEndTime - cbBase.GPUStartTime) * 1e6);
        atomic_store_explicit(&g_metal_eval_baseline_us, base_us, memory_order_release);
        if (cbBase.status != MTLCommandBufferStatusCompleted) { kont_metal_eval_trip_fault(); return -4; }

        id<MTLCommandBuffer> cbCand = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encCand = [cbCand computeCommandEncoder];
        [encCand setComputePipelineState:cand_pso];
        [encCand setBuffer:bufX     offset:0 atIndex:0];
        [encCand setBuffer:bufW     offset:0 atIndex:1];
        [encCand setBuffer:bufSigns offset:0 atIndex:2];
        [encCand setBuffer:bufYCand offset:0 atIndex:3];
        [encCand setBuffer:bufRCand offset:0 atIndex:4];
        [encCand setBytes:&pN length:sizeof(pN) atIndex:5];
        [encCand dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [encCand setBuffer:bufX      offset:0 atIndex:0];
        [encCand setBuffer:bufW      offset:0 atIndex:1];
        [encCand setBuffer:bufSigns  offset:0 atIndex:2];
        [encCand setBuffer:bufYCand1 offset:0 atIndex:3];
        [encCand setBuffer:bufRCand1 offset:0 atIndex:4];
        [encCand setBytes:&p1 length:sizeof(p1) atIndex:5];
        [encCand dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [encCand endEncoding];
        uint64_t tc0 = kont_now_us();
        [cbCand commit];
        [cbCand waitUntilCompleted];
        uint64_t cand_us = kont_now_us() - tc0;
        if (cbCand.GPUEndTime > cbCand.GPUStartTime) cand_us = (uint64_t)((cbCand.GPUEndTime - cbCand.GPUStartTime) * 1e6);
        atomic_store_explicit(&g_metal_eval_candidate_us, cand_us, memory_order_release);
        if (cbCand.status != MTLCommandBufferStatusCompleted) { kont_metal_eval_trip_fault(); return -4; }

        if (kont_fnv1a64_bytes(bufX.contents, x_bytes) != fp_x ||
            kont_fnv1a64_bytes(bufW.contents, row_bytes) != fp_w ||
            kont_fnv1a64_bytes(bufSigns.contents, row_bytes) != fp_s) {
            kont_metal_eval_trip_fault();
            return -3;
        }

        int ok_y  = (memcmp(bufYBase.contents, bufYCand.contents, x_bytes) == 0);
        int ok_r  = (memcmp(bufRBase.contents, bufRCand.contents, x_bytes) == 0);
        int ok_y1 = (memcmp(bufYCand1.contents, bufYCand.contents, row_bytes) == 0);
        int ok_r1 = (memcmp(bufRCand1.contents, bufRCand.contents, row_bytes) == 0);
        if (ok_y && ok_r && ok_y1 && ok_r1) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_rmsnorm_fwht_candidate_0ulp(const char *msl_source,
                                                    const char *fn_name,
                                                    uint32_t dim,
                                                    uint32_t batch_size) {
    return eval_rmsnorm_fwht_internal(msl_source, fn_name, dim, batch_size, NULL);
}

int32_t kont_metal_promote_certified_pso(const char *op,
                                         const char *msl_source,
                                         const char *fn_name,
                                         uint32_t dim,
                                         uint32_t batch_size) {
    if (!op || !msl_source || !fn_name) return -1;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return -2;

    @autoreleasepool {
        id<MTLComputePipelineState> promoted = nil;
        int32_t rc = -1;
        if (strcmp(op, "rmsnorm_f32") == 0) {
            rc = eval_rmsnorm_internal(msl_source, fn_name, dim, batch_size, &promoted);
            if (rc == 1 && promoted != nil) {
                os_unfair_lock_lock(&rt->pso_swap_lock);
                rt->pso_rmsnorm_0ulp = promoted;
                os_unfair_lock_unlock(&rt->pso_swap_lock);
                atomic_fetch_add_explicit(&g_metal_pso_generation, 1ULL, memory_order_release);
            }
        } else if (strcmp(op, "residual_rmsnorm_f32") == 0) {
            rc = eval_residual_rmsnorm_internal(msl_source, fn_name, dim, batch_size, &promoted);
            if (rc == 1 && promoted != nil) {
                os_unfair_lock_lock(&rt->pso_swap_lock);
                rt->pso_residual_add_rmsnorm_0ulp = promoted;
                os_unfair_lock_unlock(&rt->pso_swap_lock);
                atomic_fetch_add_explicit(&g_metal_pso_generation, 1ULL, memory_order_release);
            }
        } else if (strcmp(op, "gemm_q4_0") == 0) {
            rc = eval_q4_gemm_internal(msl_source, fn_name, dim, batch_size, &promoted);
            if (rc == 1 && promoted != nil) {
                os_unfair_lock_lock(&rt->pso_swap_lock);
                rt->pso_gemm_q4_8x64 = promoted;
                os_unfair_lock_unlock(&rt->pso_swap_lock);
                atomic_fetch_add_explicit(&g_metal_pso_generation, 1ULL, memory_order_release);
            }
        } else if (strcmp(op, "flash_gqa_s8_merge") == 0) {
            rc = eval_flash_gqa_internal(msl_source, fn_name, dim, batch_size, &promoted);
            if (rc == 1 && promoted != nil) {
                os_unfair_lock_lock(&rt->pso_swap_lock);
                rt->pso_flash_gqa_f16_s8_merge = promoted;
                os_unfair_lock_unlock(&rt->pso_swap_lock);
                atomic_fetch_add_explicit(&g_metal_pso_generation, 1ULL, memory_order_release);
            }
        } else if (strcmp(op, "rmsnorm_fwht_f32") == 0) {
            rc = eval_rmsnorm_fwht_internal(msl_source, fn_name, dim, batch_size, &promoted);
            if (rc == 1 && promoted != nil) {
                os_unfair_lock_lock(&rt->pso_swap_lock);
                rt->pso_rmsnorm_fwht_0ulp = promoted;
                os_unfair_lock_unlock(&rt->pso_swap_lock);
                atomic_fetch_add_explicit(&g_metal_pso_generation, 1ULL, memory_order_release);
            }
        }
        return rc;
    }
}

uint64_t kont_metal_pso_generation(void) {
    return atomic_load_explicit(&g_metal_pso_generation, memory_order_acquire);
}

void kont_metal_rollback_psos(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return;
    os_unfair_lock_lock(&rt->pso_swap_lock);
    rt->pso_rmsnorm_0ulp              = rt->base_pso_rmsnorm_0ulp;
    rt->pso_residual_add_rmsnorm_0ulp = rt->base_pso_residual_add_rmsnorm_0ulp;
    rt->pso_rmsnorm_fwht_0ulp         = nil;
    rt->pso_gemm_q4_8x64              = rt->base_pso_gemm_q4_8x64;
    rt->pso_flash_gqa_f16_s8_merge = rt->base_pso_flash_gqa_f16_s8_merge;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    atomic_store_explicit(&g_metal_pso_generation, 0ULL, memory_order_release);
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
