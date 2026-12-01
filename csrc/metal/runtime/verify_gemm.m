/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal 0-ULP GPU verifiers for RMSNorm, FP32/FP16 GEMM, and Q4_0 GEMM/SwiGLU/SeqFMA.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_internal.h"
#include <math.h>
#include <string.h>

int32_t kont_metal_verify_0ulp_rmsnorm_f32(uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || dim == 0 || batch_size == 0) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        id<MTLBuffer> bufX  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufY1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufX || !bufW || !bufY1 || !bufYN) return 0;

        float *x = (float *)bufX.contents;
        float *w = (float *)bufW.contents;
        for (uint32_t i = 0; i < dim; ++i) {
            w[i] = 0.75f + (float)((i * 19u) % 31u) * 0.02f;
            float base = sinf((float)(i + 1u) * 0.137f) * 2.5f + cosf((float)i * 0.071f);
            for (uint32_t b = 0; b < batch_size; ++b) {
                x[(size_t)b * dim + i] = (b == 0) ? base : (base * 0.5f + (float)(b % 7u) * 0.1f);
            }
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_rmsnorm_0ulp];

        host_rms_params_t p1 = {1u, dim, 1e-6f};
        [enc setBuffer:bufX  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufY1 offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        host_rms_params_t pN = {batch_size, dim, 1e-6f};
        [enc setBuffer:bufX  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufYN offset:0 atIndex:2];
        [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (memcmp(bufY1.contents, bufYN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_0ulp_gemm_f32(uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || dim == 0 || batch_size == 0) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t mat_bytes = (size_t)dim * (size_t)dim * sizeof(float);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:mat_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN) return 0;

        float *a = (float *)bufA.contents;
        float *w = (float *)bufW.contents;
        for (uint32_t i = 0; i < dim * dim; ++i) w[i] = sinf((float)(i + 3u) * 0.017f) * 0.25f;
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                a[(size_t)b * dim + k] = (b == 0) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
            }
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_gemm_0ulp];

        host_gemm_params_t p1 = {1u, dim, dim};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreads:MTLSizeMake(dim, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

        host_gemm_params_t pN = {batch_size, dim, dim};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufCN offset:0 atIndex:2];
        [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreads:MTLSizeMake(dim, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_0ulp_gemm_f16(uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || dim == 0 || batch_size == 0) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t mat_bytes = (size_t)dim * (size_t)dim * sizeof(uint16_t);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:mat_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN) return 0;

        float *a = (float *)bufA.contents;
        __fp16 *w = (__fp16 *)bufW.contents;
        for (uint32_t i = 0; i < dim * dim; ++i) w[i] = (__fp16)(sinf((float)(i + 3u) * 0.017f) * 0.25f);
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                a[(size_t)b * dim + k] = (b == 0) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
            }
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        /* Cross-kernel 0-ULP verification: B=1 (8x32) vs B=batch_size (8x64..64x64) */
        [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
        host_gemm_params_t p1 = {1u, dim, dim};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 31u) / 32u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

        id<MTLComputePipelineState> pso_n = rt->pso_gemm_f16_8x64;
        uint32_t tile_y = 8u;
        uint32_t tg_threads = 128u;
        if (batch_size > 32u)      { pso_n = rt->pso_gemm_f16_64x64; tile_y = 64u; tg_threads = 256u; }
        else if (batch_size > 16u) { pso_n = rt->pso_gemm_f16_32x64; tile_y = 32u; }
        else if (batch_size > 8u)  { pso_n = rt->pso_gemm_f16_16x64; tile_y = 16u; }
        [enc setComputePipelineState:pso_n];
        host_gemm_params_t pN = {batch_size, dim, dim};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufCN offset:0 atIndex:2];
        [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 63u) / 64u, (batch_size + tile_y - 1u) / tile_y, 1)
            threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_0ulp_gemm_q4(uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || dim == 0 || (dim & 31u) != 0u || batch_size == 0) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t qs_off    = kont_q4_qs_bytes(dim, dim);
        size_t mat_bytes = kont_q4_matrix_bytes(dim, dim);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:mat_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW2 = [rt->device newBufferWithLength:mat_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1      = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC_8x32  = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC_8sg64 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN      = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPart1   = [rt->device newBufferWithLength:row_bytes * KONT_Q4_MAX_SPLITK options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPartN   = [rt->device newBufferWithLength:row_bytes * batch_size * KONT_Q4_MAX_SPLITK options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSk1     = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSkN     = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufGemv1   = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufGemvN   = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRefUp   = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFused8   = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFusedN   = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFused64  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufAf16     = [rt->device newBufferWithLength:(size_t)dim * batch_size * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC_1sg     = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC_1sg_f16 = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC_64f16   = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC_4sg64   = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFused1sg  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFused32f  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSeq1      = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSeqSk1    = [rt->device newBufferWithLength:row_bytes * KONT_Q4_MAX_SPLITK options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFusedRefH = [rt->device newBufferWithLength:(size_t)dim * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufGuSeq1H   = [rt->device newBufferWithLength:(size_t)dim * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufGu16H     = [rt->device newBufferWithLength:(size_t)dim * batch_size * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufGu64H     = [rt->device newBufferWithLength:(size_t)dim * batch_size * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufXRef      = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufXFus      = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufXFus32    = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRmsW      = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRmsRefF32 = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRmsRefH   = [rt->device newBufferWithLength:(size_t)dim * batch_size * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRmsDirH   = [rt->device newBufferWithLength:(size_t)dim * batch_size * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSpRmsH    = [rt->device newBufferWithLength:(size_t)dim * batch_size * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSpRmsF32  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufW2 || !bufC1 || !bufC_8x32 || !bufC_8sg64 || !bufCN ||
            !bufPart1 || !bufPartN || !bufSk1 || !bufSkN ||
            !bufGemv1 || !bufGemvN || !bufRefUp || !bufFused8 || !bufFusedN || !bufFused64 ||
            !bufAf16 || !bufC_1sg || !bufC_1sg_f16 || !bufC_64f16 || !bufC_4sg64 || !bufFused1sg || !bufFused32f ||
            !bufSeq1 || !bufSeqSk1 || !bufFusedRefH || !bufGuSeq1H || !bufGu16H || !bufGu64H ||
            !bufXRef || !bufXFus || !bufXFus32 || !bufRmsW || !bufRmsRefF32 || !bufRmsRefH ||
            !bufRmsDirH || !bufSpRmsH || !bufSpRmsF32) return 0;

        float *a = (float *)bufA.contents;
        uint8_t *wraw = (uint8_t *)bufW.contents;
        uint32_t *qs = (uint32_t *)wraw;
        __fp16 *sc = (__fp16 *)(wraw + qs_off);
        uint8_t *w2raw = (uint8_t *)bufW2.contents;
        uint32_t *qs2 = (uint32_t *)w2raw;
        __fp16 *sc2 = (__fp16 *)(w2raw + qs_off);
        uint32_t nb = dim / 32u;
        for (uint32_t n = 0; n < dim; ++n) {
            for (uint32_t blk = 0; blk < nb; ++blk) {
                sc[(size_t)n * nb + blk]  = (__fp16)(0.03f + 0.01f * sinf((float)(n * 17u + blk)));
                sc2[(size_t)n * nb + blk] = (__fp16)(0.025f + 0.012f * cosf((float)(n * 13u + blk * 3u)));
                for (uint32_t w = 0; w < 4u; ++w) {
                    qs[((size_t)n * nb + blk) * 4u + w]  = 0x9753ECA8u ^ ((n + 1u) * 2654435761u + blk * 31u + w);
                    qs2[((size_t)n * nb + blk) * 4u + w] = 0x5A3C6E19u ^ ((n + 7u) * 2246822519u + blk * 19u + w);
                }
            }
        }
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                float val  = (b == 0) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
                a[(size_t)b * dim + k] = val;
                ((float *)bufXRef.contents)[(size_t)b * dim + k] = val * 0.5f;
                ((float *)bufXFus.contents)[(size_t)b * dim + k] = val * 0.5f;
                ((float *)bufXFus32.contents)[(size_t)b * dim + k] = val * 0.5f;
            }
        }
        for (uint32_t k = 0; k < dim; ++k) {
            ((float *)bufRmsW.contents)[k] = 0.85f + 0.01f * (float)(k % 29u);
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        /* 1. Cross-tile Q4_0 MMA 0-ULP parity (splits=1: 8x32 vs 8sg_8x64 vs batched tile) */
        [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
        host_q4_gemm_params_t p1 = {(uint64_t)qs_off, 1u, dim, dim, 1u};
        [enc setBuffer:bufA      offset:0 atIndex:0];
        [enc setBuffer:bufW      offset:0 atIndex:1];
        [enc setBuffer:bufC_8x32 offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 31u) / 32u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

        [enc setBuffer:bufC1 offset:0 atIndex:2];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 31u) / 32u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

        [enc setComputePipelineState:rt->pso_gemm_q4_8sg_8x64];
        [enc setBuffer:bufC_8sg64 offset:0 atIndex:2];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 63u) / 64u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        id<MTLComputePipelineState> pso_n = rt->pso_gemm_q4_8sg_8x64;
        uint32_t tile_x = 64u;
        uint32_t tile_y = 8u;
        uint32_t tg_threads = 256u;
        if (batch_size > 32u)      { pso_n = rt->pso_gemm_q4_64x64; tile_x = 64u; tile_y = 64u; tg_threads = 256u; }
        else if (batch_size > 16u) { pso_n = rt->pso_gemm_q4_32x64; tile_x = 64u; tile_y = 32u; tg_threads = 128u; }
        else if (batch_size > 8u)  { pso_n = rt->pso_gemm_q4_16x64; tile_x = 64u; tile_y = 16u; tg_threads = 128u; }
        [enc setComputePipelineState:pso_n];
        host_q4_gemm_params_t pN = {(uint64_t)qs_off, batch_size, dim, dim, 1u};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufCN offset:0 atIndex:2];
        [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + tile_x - 1u) / tile_x, (batch_size + tile_y - 1u) / tile_y, 1)
            threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];

        /* 2. Static-Shape Split-K (splits=4) cross-tile 0-ULP parity (B=1 8x32 vs B=N tiled + reduce) */
        const uint32_t sk_splits = (nb >= KONT_Q4_MAX_SPLITK) ? KONT_Q4_MAX_SPLITK : 1u;
        host_q4_gemm_params_t pSk1 = {(uint64_t)qs_off, 1u, dim, dim, sk_splits};
        host_q4_gemm_params_t pSkN = {(uint64_t)qs_off, batch_size, dim, dim, sk_splits};
        [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufW     offset:0 atIndex:1];
        [enc setBuffer:bufPart1 offset:0 atIndex:2];
        [enc setBytes:&pSk1 length:sizeof(pSk1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 31u) / 32u, 1, sk_splits)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc setComputePipelineState:rt->pso_splitk_reduce];
        [enc setBuffer:bufPart1 offset:0 atIndex:0];
        [enc setBuffer:bufSk1   offset:0 atIndex:1];
        [enc setBytes:&pSk1 length:sizeof(pSk1) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(dim, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc setComputePipelineState:pso_n];
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufW     offset:0 atIndex:1];
        [enc setBuffer:bufPartN offset:0 atIndex:2];
        [enc setBytes:&pSkN length:sizeof(pSkN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + tile_x - 1u) / tile_x, (batch_size + tile_y - 1u) / tile_y, sk_splits)
            threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];
        [enc setComputePipelineState:rt->pso_splitk_reduce];
        [enc setBuffer:bufPartN offset:0 atIndex:0];
        [enc setBuffer:bufSkN   offset:0 atIndex:1];
        [enc setBytes:&pSkN length:sizeof(pSkN) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(batch_size * dim, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        /* 3. Decode LM-head Q4_0 GEMV 0-ULP batch invariance (B=1 single-row vs B=N 4-row weight-shared) */
        [enc setComputePipelineState:rt->pso_gemv_q4_0ulp];
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufW     offset:0 atIndex:1];
        [enc setBuffer:bufGemv1 offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 3u) / 4u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_gemv_q4_0ulp_b4];
        [enc setBuffer:bufGemvN offset:0 atIndex:2];
        [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 3u) / 4u, (batch_size + 3u) / 4u, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        /* 4. Fused Q4_0 gate+up+SwiGLU (8x64 B=1 and 32x64 B=batch_size) vs unfused reference */
        [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_8x64];
        [enc setBuffer:bufA      offset:0 atIndex:0];
        [enc setBuffer:bufW      offset:0 atIndex:1];
        [enc setBuffer:bufW2     offset:0 atIndex:2];
        [enc setBuffer:bufFused8 offset:0 atIndex:3];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 63u) / 64u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_32x64];
        [enc setBuffer:bufFusedN offset:0 atIndex:3];
        [enc setBytes:&pN length:sizeof(pN) atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 63u) / 64u, (batch_size + 31u) / 32u, 1)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_64x64];
        [enc setBuffer:bufFused64 offset:0 atIndex:3];
        [enc setBytes:&pN length:sizeof(pN) atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 63u) / 64u, (batch_size + 63u) / 64u, 1)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        /* Unfused reference: bufC1 holds W*A[0]; compute bufRefUp = W2*A[0], then SwiGLU in-place on bufC1. */
        [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufW2    offset:0 atIndex:1];
        [enc setBuffer:bufRefUp offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 31u) / 32u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

        [enc setComputePipelineState:rt->pso_swiglu];
        uint32_t sw_len = dim;
        [enc setBuffer:bufC1    offset:0 atIndex:0];
        [enc setBuffer:bufRefUp offset:0 atIndex:1];
        [enc setBytes:&sw_len length:sizeof(sw_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(sw_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        /* 5. Phase 7 0-ULP verification: 1sg_8x16, 64x64_f16a, gate_up_1sg_8x8, gate_up_64x32_f16a */
        {
            uint32_t af_len = batch_size * dim;
            [enc setComputePipelineState:rt->pso_f32_to_f16];
            [enc setBuffer:bufA    offset:0 atIndex:0];
            [enc setBuffer:bufAf16 offset:0 atIndex:1];
            [enc setBytes:&af_len length:sizeof(af_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(af_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            [enc setComputePipelineState:rt->pso_gemm_q4_1sg_8x16];
            [enc setBuffer:bufA     offset:0 atIndex:0];
            [enc setBuffer:bufW     offset:0 atIndex:1];
            [enc setBuffer:bufC_1sg offset:0 atIndex:2];
            [enc setBytes:&pN length:sizeof(pN) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((dim + 15u) / 16u, (batch_size + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

            [enc setComputePipelineState:rt->pso_gemm_q4_1sg_8x16_f16a];
            [enc setBuffer:bufAf16      offset:0 atIndex:0];
            [enc setBuffer:bufW         offset:0 atIndex:1];
            [enc setBuffer:bufC_1sg_f16 offset:0 atIndex:2];
            [enc setBytes:&pN length:sizeof(pN) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((dim + 15u) / 16u, (batch_size + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

            [enc setComputePipelineState:rt->pso_gemm_q4_64x64_f16a];
            [enc setBuffer:bufAf16    offset:0 atIndex:0];
            [enc setBuffer:bufW       offset:0 atIndex:1];
            [enc setBuffer:bufC_64f16 offset:0 atIndex:2];
            [enc setBytes:&pN length:sizeof(pN) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((dim + 63u) / 64u, (batch_size + 63u) / 64u, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            [enc setComputePipelineState:rt->pso_gemm_q4_4sg_64x64_bk64_f16a];
            [enc setBuffer:bufAf16    offset:0 atIndex:0];
            [enc setBuffer:bufW       offset:0 atIndex:1];
            [enc setBuffer:bufC_4sg64 offset:0 atIndex:2];
            [enc setBytes:&pN length:sizeof(pN) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((dim + 63u) / 64u, (batch_size + 63u) / 64u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_1sg_8x8];
            [enc setBuffer:bufA        offset:0 atIndex:0];
            [enc setBuffer:bufW        offset:0 atIndex:1];
            [enc setBuffer:bufW2       offset:0 atIndex:2];
            [enc setBuffer:bufFused1sg offset:0 atIndex:3];
            [enc setBytes:&pN length:sizeof(pN) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake((dim + 7u) / 8u, (batch_size + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

            [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_64x32_f16a];
            [enc setBuffer:bufAf16     offset:0 atIndex:0];
            [enc setBuffer:bufW        offset:0 atIndex:1];
            [enc setBuffer:bufW2       offset:0 atIndex:2];
            [enc setBuffer:bufFused32f offset:0 atIndex:3];
            [enc setBytes:&pN length:sizeof(pN) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake((dim + 31u) / 32u, (batch_size + 63u) / 64u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            /* 6. Phase 12 0-ULP verification: Zero-TG SeqFMA B=1 (s=1 & s=sk_splits),
             * direct-FP16IO gate+up (seqfma_b1, 1sg_8x16, 64x32), rmsnorm_f16a,
             * and 4-in-1 fused splitk_res_rmsnorm_{f16a,f32}. */
            if (rt->seqfma_0ulp_verified) {
                [enc setComputePipelineState:rt->pso_gemv_q4_seqfma_b1_f16a];
                [enc setBuffer:bufAf16 offset:0 atIndex:0];
                [enc setBuffer:bufW    offset:0 atIndex:1];
                [enc setBuffer:bufSeq1 offset:0 atIndex:2];
                [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
                [enc dispatchThreads:MTLSizeMake(dim, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

                [enc setBuffer:bufSeqSk1 offset:0 atIndex:2];
                [enc setBytes:&pSk1 length:sizeof(pSk1) atIndex:3];
                uint32_t tg_x = (64u / sk_splits > 0u) ? (64u / sk_splits) : 1u;
                if (tg_x > dim) tg_x = dim;
                [enc dispatchThreads:MTLSizeMake(dim, sk_splits, 1) threadsPerThreadgroup:MTLSizeMake(tg_x, sk_splits, 1)];
            }

            uint32_t row1_len = dim;
            [enc setComputePipelineState:rt->pso_f32_to_f16];
            [enc setBuffer:bufC1        offset:0 atIndex:0];
            [enc setBuffer:bufFusedRefH offset:0 atIndex:1];
            [enc setBytes:&row1_len length:sizeof(row1_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(row1_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            if (rt->seqfma_0ulp_verified) {
                [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_seqfma_b1_f16io];
                [enc setBuffer:bufAf16    offset:0 atIndex:0];
                [enc setBuffer:bufW       offset:0 atIndex:1];
                [enc setBuffer:bufW2      offset:0 atIndex:2];
                [enc setBuffer:bufGuSeq1H offset:0 atIndex:3];
                [enc setBytes:&p1 length:sizeof(p1) atIndex:4];
                [enc dispatchThreads:MTLSizeMake(dim, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            }

            [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_1sg_8x16_f16io];
            [enc setBuffer:bufAf16  offset:0 atIndex:0];
            [enc setBuffer:bufW     offset:0 atIndex:1];
            [enc setBuffer:bufW2    offset:0 atIndex:2];
            [enc setBuffer:bufGu16H offset:0 atIndex:3];
            [enc setBytes:&pN length:sizeof(pN) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake((dim + 15u) / 16u, (batch_size + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

            [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_64x32_f16io];
            [enc setBuffer:bufAf16  offset:0 atIndex:0];
            [enc setBuffer:bufW     offset:0 atIndex:1];
            [enc setBuffer:bufW2    offset:0 atIndex:2];
            [enc setBuffer:bufGu64H offset:0 atIndex:3];
            [enc setBytes:&pN length:sizeof(pN) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake((dim + 31u) / 32u, (batch_size + 63u) / 64u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            /* Unfused 4-pass reference: bufSkN already holds splitk_reduce(bufPartN);
             * compute XRef += bufSkN -> rmsnorm_0ulp -> f32_to_f16, then compare against
             * rmsnorm_f16a_0ulp and 1-pass splitk_res_rmsnorm_{f16a,f32}_0ulp. */
            uint32_t bn_len = batch_size * dim;
            [enc setComputePipelineState:rt->pso_residual_add];
            [enc setBuffer:bufXRef offset:0 atIndex:0];
            [enc setBuffer:bufSkN  offset:0 atIndex:1];
            [enc setBytes:&bn_len length:sizeof(bn_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bn_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            host_rms_params_t rpN = {batch_size, dim, 1e-6f};
            [enc setComputePipelineState:rt->pso_rmsnorm_0ulp];
            [enc setBuffer:bufXRef      offset:0 atIndex:0];
            [enc setBuffer:bufRmsW      offset:0 atIndex:1];
            [enc setBuffer:bufRmsRefF32 offset:0 atIndex:2];
            [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            [enc setComputePipelineState:rt->pso_f32_to_f16];
            [enc setBuffer:bufRmsRefF32 offset:0 atIndex:0];
            [enc setBuffer:bufRmsRefH   offset:0 atIndex:1];
            [enc setBytes:&bn_len length:sizeof(bn_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bn_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            [enc setComputePipelineState:rt->pso_rmsnorm_f16a_0ulp];
            [enc setBuffer:bufXRef    offset:0 atIndex:0];
            [enc setBuffer:bufRmsW    offset:0 atIndex:1];
            [enc setBuffer:bufRmsDirH offset:0 atIndex:2];
            [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            host_split_rms_params_t srpN = {batch_size, dim, sk_splits, 1e-6f};
            [enc setComputePipelineState:rt->pso_splitk_res_rmsnorm_f16a_0ulp];
            [enc setBuffer:bufXFus   offset:0 atIndex:0];
            [enc setBuffer:bufPartN  offset:0 atIndex:1];
            [enc setBuffer:bufRmsW   offset:0 atIndex:2];
            [enc setBuffer:bufSpRmsH offset:0 atIndex:3];
            [enc setBytes:&srpN length:sizeof(srpN) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            [enc setComputePipelineState:rt->pso_splitk_res_rmsnorm_f32_0ulp];
            [enc setBuffer:bufXFus32   offset:0 atIndex:0];
            [enc setBuffer:bufPartN    offset:0 atIndex:1];
            [enc setBuffer:bufRmsW     offset:0 atIndex:2];
            [enc setBuffer:bufSpRmsF32 offset:0 atIndex:3];
            [enc setBytes:&srpN length:sizeof(srpN) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        size_t row_hbytes = (size_t)dim * sizeof(uint16_t);
        size_t all_hbytes = (size_t)batch_size * row_hbytes;
        size_t all_fbytes = (size_t)batch_size * row_bytes;
        int seq_ok = (!rt->seqfma_0ulp_verified) ||
                     (memcmp(bufC_8x32.contents, bufSeq1.contents, row_bytes) == 0 &&
                      memcmp(bufPart1.contents, bufSeqSk1.contents, row_bytes * sk_splits) == 0 &&
                      memcmp(bufFusedRefH.contents, bufGuSeq1H.contents, row_hbytes) == 0);
        return (seq_ok &&
                memcmp(bufC_8x32.contents, bufC_8sg64.contents, row_bytes) == 0 &&
                memcmp(bufC_8x32.contents, bufCN.contents, row_bytes) == 0 &&
                memcmp(bufC_8x32.contents, bufC_1sg.contents, row_bytes) == 0 &&
                memcmp(bufC_8x32.contents, bufC_1sg_f16.contents, row_bytes) == 0 &&
                memcmp(bufC_8x32.contents, bufC_64f16.contents, row_bytes) == 0 &&
                memcmp(bufC_8x32.contents, bufC_4sg64.contents, row_bytes) == 0 &&
                memcmp(bufSk1.contents, bufSkN.contents, row_bytes) == 0 &&
                memcmp(bufGemv1.contents, bufGemvN.contents, row_bytes) == 0 &&
                memcmp(bufC1.contents, bufFused8.contents, row_bytes) == 0 &&
                memcmp(bufC1.contents, bufFusedN.contents, row_bytes) == 0 &&
                memcmp(bufC1.contents, bufFused64.contents, row_bytes) == 0 &&
                memcmp(bufC1.contents, bufFused1sg.contents, row_bytes) == 0 &&
                memcmp(bufC1.contents, bufFused32f.contents, row_bytes) == 0 &&
                memcmp(bufFusedRefH.contents, bufGu16H.contents, row_hbytes) == 0 &&
                memcmp(bufFusedRefH.contents, bufGu64H.contents, row_hbytes) == 0 &&
                memcmp(bufRmsRefH.contents, bufRmsDirH.contents, all_hbytes) == 0 &&
                memcmp(bufXRef.contents, bufXFus.contents, all_fbytes) == 0 &&
                memcmp(bufRmsRefH.contents, bufSpRmsH.contents, all_hbytes) == 0 &&
                memcmp(bufXRef.contents, bufXFus32.contents, all_fbytes) == 0 &&
                memcmp(bufRmsRefF32.contents, bufSpRmsF32.contents, all_fbytes) == 0) ? 1 : 0;
    }
}


#endif /* KONT_ENABLE_METAL && __APPLE__ */
