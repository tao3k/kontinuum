/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Pluggable Compute Backend (`KONT_BACKEND_METAL`):
 *   - Strict IEEE-754 MSL pipeline compilation (`fastMathEnabled = NO`)
 *   - 0-ULP GPU conformance verifiers (`RMSNorm`, `GEMM F32/F16/Q4_0`)
 *   - 152k GPU bitset masking benchmark
 *   - `kont_backend_ops_t` vtable & 6-tuple Kernel Registry registration
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "shaders_gemm.h"
#include "shaders_f16_gemm.h"
#include "shaders_attn.h"
#include "shaders_flash_gqa.h"
#include "shaders_quant_ext.h"
#include "shaders_fused_p3.h"
#include "shaders_p3b_decode.h"
#include "shaders_lineage_gqa.h"
#include "shaders_p3c_decode_bw.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static kont_metal_runtime_t g_metal_rt;
static dispatch_once_t      g_metal_once;

@implementation KontMetalFence
- (instancetype)initWithTicket:(kont_exec_ticket_t)ticket {
    if ((self = [super init])) {
        _ticket = ticket;
        _done = dispatch_semaphore_create(0);
        if (!_done) return nil;
    }
    return self;
}
@end

static id<MTLComputePipelineState> compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name) {
    NSError *err = nil;
    id<MTLFunction> fn = [lib newFunctionWithName:name];
    if (!fn) return nil;
    return [dev newComputePipelineStateWithFunction:fn error:&err];
}

kont_metal_runtime_t *kont_metal_rt_get(void) {
    dispatch_once(&g_metal_once, ^{
        @autoreleasepool {
            id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
            if (!dev) return;
            id<MTLCommandQueue> q = [dev newCommandQueue];
            if (!q) return;

            MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = NO;
#pragma clang diagnostic pop

            NSString *fullSrc = [@[
                kKontinuumMslGemmPart,
                kKontinuumMslF16GemmPart,
                kKontinuumMslAttnPart,
                kKontinuumMslFlashGqaPart,
                kKontinuumMslQuantExtPart,
                kKontinuumMslFusedP3Part,
                kKontinuumMslP3bDecodePart,
                kKontinuumMslLineageGqaPart,
                kKontinuumMslP3cDecodeBwPart,
            ] componentsJoinedByString:@""];
            NSError *err = nil;
            id<MTLLibrary> lib = [dev newLibraryWithSource:fullSrc options:opts error:&err];
            if (!lib) {
                fprintf(stderr, "kontinuum_metal: MSL compile error: %s\n",
                        err ? [[err localizedDescription] UTF8String] : "unknown");
                return;
            }

            g_metal_rt.device                        = dev;
            g_metal_rt.queue                         = q;
            g_metal_rt.pso_embed                     = compile_pso(dev, lib, @"kont_msl_embed_gather");
            g_metal_rt.pso_embed_f16                 = compile_pso(dev, lib, @"kont_msl_embed_gather_f16");
            g_metal_rt.pso_embed_q4                  = compile_pso(dev, lib, @"kont_msl_embed_gather_q4");
            g_metal_rt.pso_embed_bf16                = compile_pso(dev, lib, @"kont_msl_embed_gather_bf16");
            g_metal_rt.pso_embed_fp8_e4m3            = compile_pso(dev, lib, @"kont_msl_embed_gather_fp8_e4m3");
            g_metal_rt.pso_embed_q8_0                = compile_pso(dev, lib, @"kont_msl_embed_gather_q8_0");
            g_metal_rt.pso_embed_q4_k                = compile_pso(dev, lib, @"kont_msl_embed_gather_q4_k");
            g_metal_rt.pso_embed_q6_k                = compile_pso(dev, lib, @"kont_msl_embed_gather_q6_k");
            g_metal_rt.pso_f32_to_f16                = compile_pso(dev, lib, @"kont_msl_f32_to_f16");
            g_metal_rt.pso_rmsnorm_0ulp              = compile_pso(dev, lib, @"kont_msl_rmsnorm_0ulp");
            g_metal_rt.pso_residual_add_rmsnorm_0ulp = compile_pso(dev, lib, @"kont_msl_residual_add_rmsnorm_0ulp");
            g_metal_rt.pso_head_rmsnorm_0ulp         = compile_pso(dev, lib, @"kont_msl_head_rmsnorm_0ulp");
            g_metal_rt.pso_gemm_0ulp                 = compile_pso(dev, lib, @"kont_msl_gemm_0ulp");
            g_metal_rt.pso_gemv_f16_0ulp             = compile_pso(dev, lib, @"kont_msl_gemv_f16_0ulp");
            g_metal_rt.pso_gemm_bf16_0ulp            = compile_pso(dev, lib, @"kont_msl_gemm_bf16_0ulp");
            g_metal_rt.pso_gemm_fp8_e4m3_0ulp        = compile_pso(dev, lib, @"kont_msl_gemm_fp8_e4m3_0ulp");
            g_metal_rt.pso_gemm_q8_0_0ulp            = compile_pso(dev, lib, @"kont_msl_gemm_q8_0_0ulp");
            g_metal_rt.pso_gemm_q8_0_b8_0ulp         = compile_pso(dev, lib, @"kont_msl_gemm_q8_0_b8_0ulp");
            g_metal_rt.pso_gemm_q4_k_0ulp            = compile_pso(dev, lib, @"kont_msl_gemm_q4_k_0ulp");
            g_metal_rt.pso_gemm_q6_k_0ulp            = compile_pso(dev, lib, @"kont_msl_gemm_q6_k_0ulp");
            g_metal_rt.pso_gemm_f16_8x32             = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_8x32");
            g_metal_rt.pso_gemm_f16_8x64             = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_8x64");
            g_metal_rt.pso_gemm_f16_16x64            = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_16x64");
            g_metal_rt.pso_gemm_f16_32x64            = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_32x64");
            g_metal_rt.pso_gemm_f16_64x64            = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_64x64");
            g_metal_rt.pso_gemm_f16_64x64_dirA       = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_64x64_dirA");
            g_metal_rt.pso_lm_head_f16_vec4          = compile_pso(dev, lib, @"kont_msl_lm_head_f16_vec4_0ulp");
            g_metal_rt.pso_lm_head_f16_vec4_b4       = compile_pso(dev, lib, @"kont_msl_lm_head_f16_vec4_b4_0ulp");
            g_metal_rt.pso_lm_head_q4_vec4           = compile_pso(dev, lib, @"kont_msl_lm_head_q4_vec4_0ulp");
            g_metal_rt.pso_lm_head_q4_vec4_b4        = compile_pso(dev, lib, @"kont_msl_lm_head_q4_vec4_b4_0ulp");
            g_metal_rt.pso_lm_head_sparse_f16        = compile_pso(dev, lib, @"kont_msl_lm_head_sparse_f16");
            g_metal_rt.pso_lm_head_sparse_q4         = compile_pso(dev, lib, @"kont_msl_lm_head_sparse_q4");
            g_metal_rt.pso_gemm_f16_1sg_8x16         = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_1sg_8x16");
            g_metal_rt.pso_gemm_q4_1sg_8x16          = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_1sg_8x16");
            g_metal_rt.pso_gemm_q4_8x32              = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_8x32");
            g_metal_rt.pso_gemm_q4_8x64              = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_8x64");
            g_metal_rt.pso_gemm_q4_16x64             = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_16x64");
            g_metal_rt.pso_gemm_q4_32x64             = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_32x64");
            g_metal_rt.pso_gemm_q4_64x64             = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_64x64");
            g_metal_rt.pso_rope_scatter              = compile_pso(dev, lib, @"kont_msl_rope_kv_scatter");
            g_metal_rt.pso_rope_scatter_f16          = compile_pso(dev, lib, @"kont_msl_rope_kv_scatter_f16");
            g_metal_rt.pso_paged_gqa                 = compile_pso(dev, lib, @"kont_msl_paged_cow_gqa");
            g_metal_rt.pso_paged_gqa_f16             = compile_pso(dev, lib, @"kont_msl_paged_cow_gqa_f16");
            g_metal_rt.pso_flash_gqa_f16_s8_d128     = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d128");
            g_metal_rt.pso_flash_gqa_f16_s8_d64      = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d64");
            g_metal_rt.pso_flash_gqa_f16_s8_1row_d128 = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d128");
            g_metal_rt.pso_flash_gqa_f16_s8_1row_d64  = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d64");
            g_metal_rt.pso_flash_gqa_f16_s8_merge    = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_merge");
            g_metal_rt.pso_flash_gqa_lineage_cow8_d128 = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_cow8_d128");
            g_metal_rt.pso_flash_gqa_lineage_cow8_d64  = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_cow8_d64");
            g_metal_rt.pso_flash_gqa_lineage_cow4_d128 = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_cow4_d128");
            g_metal_rt.pso_flash_gqa_lineage_cow4_d64  = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_cow4_d64");
            g_metal_rt.pso_residual_add                     = compile_pso(dev, lib, @"kont_msl_residual_add");
            g_metal_rt.pso_swiglu                           = compile_pso(dev, lib, @"kont_msl_swiglu");
            g_metal_rt.pso_fused_gate_up_swiglu_f16_1sg_8x8 = compile_pso(dev, lib, @"kont_msl_fused_gate_up_swiglu_f16_1sg_8x8");
            g_metal_rt.pso_fused_gate_up_swiglu_f16_8x32    = compile_pso(dev, lib, @"kont_msl_fused_gate_up_swiglu_f16_8x32");
            g_metal_rt.pso_fused_gate_up_swiglu_f16_16x32   = compile_pso(dev, lib, @"kont_msl_fused_gate_up_swiglu_f16_16x32");
            g_metal_rt.pso_fused_gate_up_swiglu_q4_1sg_8x8  = compile_pso(dev, lib, @"kont_msl_fused_gate_up_swiglu_q4_1sg_8x8");
            g_metal_rt.pso_fused_gate_up_swiglu_q4_8x32     = compile_pso(dev, lib, @"kont_msl_fused_gate_up_swiglu_q4_8x32");
            g_metal_rt.pso_fused_gate_up_swiglu_q4_32x32    = compile_pso(dev, lib, @"kont_msl_fused_gate_up_swiglu_q4_32x32");
            g_metal_rt.pso_fused_qkv_f16_1sg_8x8            = compile_pso(dev, lib, @"kont_msl_fused_qkv_f16_1sg_8x8");
            g_metal_rt.pso_fused_qkv_q4_1sg_8x8             = compile_pso(dev, lib, @"kont_msl_fused_qkv_q4_1sg_8x8");
            g_metal_rt.pso_fused_qkv_q4_8x32                = compile_pso(dev, lib, @"kont_msl_fused_qkv_q4_8x32");
            g_metal_rt.pso_bitset_argmax                    = compile_pso(dev, lib, @"kont_msl_bitset_argmax");
            g_metal_rt.pso_gather_rows_f32                  = compile_pso(dev, lib, @"kont_msl_gather_rows_f32");

            if (!g_metal_rt.pso_embed || !g_metal_rt.pso_embed_f16 || !g_metal_rt.pso_embed_q4 ||
                !g_metal_rt.pso_embed_bf16 || !g_metal_rt.pso_embed_fp8_e4m3 || !g_metal_rt.pso_embed_q8_0 ||
                !g_metal_rt.pso_embed_q4_k || !g_metal_rt.pso_embed_q6_k ||
                !g_metal_rt.pso_f32_to_f16 || !g_metal_rt.pso_rmsnorm_0ulp || !g_metal_rt.pso_residual_add_rmsnorm_0ulp ||
                !g_metal_rt.pso_head_rmsnorm_0ulp ||
                !g_metal_rt.pso_gemm_0ulp || !g_metal_rt.pso_gemv_f16_0ulp ||
                !g_metal_rt.pso_gemm_bf16_0ulp || !g_metal_rt.pso_gemm_fp8_e4m3_0ulp ||
                !g_metal_rt.pso_gemm_q8_0_0ulp || !g_metal_rt.pso_gemm_q8_0_b8_0ulp || !g_metal_rt.pso_gemm_q4_k_0ulp || !g_metal_rt.pso_gemm_q6_k_0ulp ||
                !g_metal_rt.pso_gemm_f16_8x32 || !g_metal_rt.pso_gemm_f16_8x64 ||
                !g_metal_rt.pso_gemm_f16_16x64 || !g_metal_rt.pso_gemm_f16_32x64 ||
                !g_metal_rt.pso_gemm_f16_64x64 || !g_metal_rt.pso_gemm_f16_64x64_dirA ||
                !g_metal_rt.pso_gemm_f16_1sg_8x16 || !g_metal_rt.pso_gemm_q4_1sg_8x16 ||
                !g_metal_rt.pso_lm_head_f16_vec4 || !g_metal_rt.pso_lm_head_f16_vec4_b4 ||
                !g_metal_rt.pso_lm_head_q4_vec4 || !g_metal_rt.pso_lm_head_q4_vec4_b4 ||
                !g_metal_rt.pso_lm_head_sparse_f16 || !g_metal_rt.pso_lm_head_sparse_q4 ||
                !g_metal_rt.pso_gemm_q4_8x32 || !g_metal_rt.pso_gemm_q4_8x64 ||
                !g_metal_rt.pso_gemm_q4_16x64 || !g_metal_rt.pso_gemm_q4_32x64 ||
                !g_metal_rt.pso_gemm_q4_64x64 ||
                !g_metal_rt.pso_rope_scatter || !g_metal_rt.pso_rope_scatter_f16 ||
                !g_metal_rt.pso_paged_gqa || !g_metal_rt.pso_paged_gqa_f16 ||
                !g_metal_rt.pso_flash_gqa_f16_s8_d128 || !g_metal_rt.pso_flash_gqa_f16_s8_d64 ||
                !g_metal_rt.pso_flash_gqa_f16_s8_1row_d128 || !g_metal_rt.pso_flash_gqa_f16_s8_1row_d64 ||
                !g_metal_rt.pso_flash_gqa_f16_s8_merge ||
                !g_metal_rt.pso_flash_gqa_lineage_cow8_d128 || !g_metal_rt.pso_flash_gqa_lineage_cow8_d64 ||
                !g_metal_rt.pso_flash_gqa_lineage_cow4_d128 || !g_metal_rt.pso_flash_gqa_lineage_cow4_d64 ||
                !g_metal_rt.pso_residual_add || !g_metal_rt.pso_swiglu ||
                !g_metal_rt.pso_fused_gate_up_swiglu_f16_1sg_8x8 ||
                !g_metal_rt.pso_fused_gate_up_swiglu_f16_8x32 || !g_metal_rt.pso_fused_gate_up_swiglu_f16_16x32 ||
                !g_metal_rt.pso_fused_gate_up_swiglu_q4_1sg_8x8 ||
                !g_metal_rt.pso_fused_gate_up_swiglu_q4_8x32 || !g_metal_rt.pso_fused_gate_up_swiglu_q4_32x32 ||
                !g_metal_rt.pso_fused_qkv_f16_1sg_8x8 || !g_metal_rt.pso_fused_qkv_q4_1sg_8x8 || !g_metal_rt.pso_fused_qkv_q4_8x32 ||
                !g_metal_rt.pso_bitset_argmax || !g_metal_rt.pso_gather_rows_f32) {
                return;
            }

            g_metal_rt.base_pso_rmsnorm_0ulp         = g_metal_rt.pso_rmsnorm_0ulp;
            g_metal_rt.base_pso_gemm_q4_8x64         = g_metal_rt.pso_gemm_q4_8x64;
            g_metal_rt.base_pso_flash_gqa_f16_s8_merge = g_metal_rt.pso_flash_gqa_f16_s8_merge;
            g_metal_rt.pso_swap_lock                 = OS_UNFAIR_LOCK_INIT;

            const char *nm = [[dev name] UTF8String];
            snprintf(g_metal_rt.dev_name, sizeof(g_metal_rt.dev_name), "%s", nm ? nm : "Apple-Metal");
            g_metal_rt.unified_memory = [dev hasUnifiedMemory] ? 1 : 0;
            g_metal_rt.working_set_mb = (uint32_t)([dev recommendedMaxWorkingSetSize] / (1024ULL * 1024ULL));
            g_metal_rt.ready = 1;
        }
    });
    return &g_metal_rt;
}

static int32_t metal_verify_0ulp_rmsnorm_f32(uint32_t dim, uint32_t batch_size) {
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
        [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];

        host_rms_params_t p1 = {1u, dim, 1e-6f};
        [enc setBuffer:bufX offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufY1 offset:0 atIndex:2]; [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        host_rms_params_t pN = {batch_size, dim, 1e-6f};
        [enc setBuffer:bufX offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufYN offset:0 atIndex:2]; [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return (memcmp(bufY1.contents, bufYN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

static int32_t metal_verify_0ulp_gemm_f32(uint32_t dim, uint32_t batch_size) {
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
        [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2]; [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreads:MTLSizeMake(dim, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

        host_gemm_params_t pN = {batch_size, dim, dim};
        [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufCN offset:0 atIndex:2]; [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreads:MTLSizeMake(dim, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];

        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

static int32_t metal_verify_0ulp_gemm_f16(uint32_t dim, uint32_t batch_size) {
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

        [enc setComputePipelineState:rt->pso_gemm_f16_1sg_8x16];
        host_gemm_params_t p1 = {1u, dim, dim};
        [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2]; [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        id<MTLComputePipelineState> pso_n = rt->pso_gemm_f16_8x32;
        uint32_t tile_x = 32u, tile_y = 8u, tg_threads = 128u;
        if (dim <= 1024u && batch_size <= 64u) {
            pso_n = rt->pso_gemm_f16_8x32; tile_x = 32u; tile_y = 8u;
        } else if (batch_size > 32u) {
            pso_n = rt->pso_gemm_f16_64x64; tile_x = 64u; tile_y = 64u; tg_threads = 256u;
        } else if (batch_size > 24u) {
            pso_n = rt->pso_gemm_f16_32x64; tile_x = 64u; tile_y = 32u;
        } else {
            pso_n = rt->pso_gemm_f16_8x32; tile_x = 32u; tile_y = 8u;
        }
        [enc setComputePipelineState:pso_n];
        host_gemm_params_t pN = {batch_size, dim, dim};
        [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufCN offset:0 atIndex:2]; [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + tile_x - 1u) / tile_x, (batch_size + tile_y - 1u) / tile_y, 1)
            threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];

        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

static int32_t metal_verify_0ulp_gemm_q4(uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || dim == 0 || (dim & 31u) != 0u || batch_size == 0) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t qs_off    = kont_q4_qs_bytes(dim, dim);
        size_t mat_bytes = kont_q4_matrix_bytes(dim, dim);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:mat_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN) return 0;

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

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        [enc setComputePipelineState:rt->pso_gemm_q4_1sg_8x16];
        host_q4_gemm_params_t p1 = {(uint64_t)qs_off, 1u, dim, dim, 0u};
        [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2]; [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        id<MTLComputePipelineState> pso_n = rt->pso_gemm_q4_8x32;
        uint32_t tile_x = 32u, tile_y = 8u, tg_threads = 128u;
        if ((dim <= 512u && batch_size <= 128u) || (dim <= 2048u && batch_size <= 24u)) {
            pso_n = rt->pso_gemm_q4_8x32;  tile_x = 32u; tile_y = 8u;
        } else if (dim <= 2048u) {
            if (batch_size <= 32u)     { pso_n = rt->pso_gemm_q4_16x64; tile_x = 64u; tile_y = 16u; }
            else                       { pso_n = rt->pso_gemm_q4_32x64; tile_x = 64u; tile_y = 32u; }
        } else if (batch_size > 32u)   { pso_n = rt->pso_gemm_q4_64x64; tile_x = 64u; tile_y = 64u; tg_threads = 256u; }
        else if (batch_size > 16u)     { pso_n = rt->pso_gemm_q4_32x64; tile_x = 64u; tile_y = 32u; }
        else if (batch_size > 8u)      { pso_n = rt->pso_gemm_q4_16x64; tile_x = 64u; tile_y = 16u; }
        [enc setComputePipelineState:pso_n];
        host_q4_gemm_params_t pN = {(uint64_t)qs_off, batch_size, dim, dim, 0u};
        [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufCN offset:0 atIndex:2]; [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + tile_x - 1u) / tile_x, (batch_size + tile_y - 1u) / tile_y, 1)
            threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];

        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

static int32_t metal_verify_0ulp(kont_op_kind_t op_kind, kont_dtype_t w_dtype,
                                 uint32_t dim, uint32_t batch_size) {
    if (op_kind == KONT_OP_RMSNORM) return metal_verify_0ulp_rmsnorm_f32(dim, batch_size);
    if (op_kind == KONT_OP_GEMM) {
        if (w_dtype == KONT_DTYPE_F32)  return metal_verify_0ulp_gemm_f32(dim, batch_size);
        if (w_dtype == KONT_DTYPE_F16)  return metal_verify_0ulp_gemm_f16(dim, batch_size);
        if (w_dtype == KONT_DTYPE_Q4_0) return metal_verify_0ulp_gemm_q4(dim, batch_size);
        if (w_dtype == KONT_DTYPE_BF16 || w_dtype == KONT_DTYPE_FP8_E4M3 ||
            w_dtype == KONT_DTYPE_Q8_0 || w_dtype == KONT_DTYPE_Q4_K_M || w_dtype == KONT_DTYPE_Q6_K) {
            return kont_metal_verify_0ulp_ext(w_dtype, dim, batch_size);
        }
    }
    return 0;
}

static uint64_t metal_bench_bitset_152k(uint32_t batch_size, uint32_t iters) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || batch_size == 0 || iters == 0) return 0;
    @autoreleasepool {
        const uint32_t V = 151936u;
        const uint32_t n_words = (V + 63u) / 64u;
        id<MTLBuffer> bufLogits = [rt->device newBufferWithLength:(size_t)batch_size * V * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufMasks  = [rt->device newBufferWithLength:(size_t)batch_size * n_words * sizeof(uint64_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufHasM   = [rt->device newBufferWithLength:(size_t)batch_size * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut    = [rt->device newBufferWithLength:(size_t)batch_size * sizeof(int32_t) options:MTLResourceStorageModeShared];
        if (!bufLogits || !bufMasks || !bufHasM || !bufOut) return 0;

        float *lg = (float *)bufLogits.contents;
        uint64_t *mw = (uint64_t *)bufMasks.contents;
        uint32_t *hm = (uint32_t *)bufHasM.contents;
        memset(mw, 0, (size_t)batch_size * n_words * sizeof(uint64_t));
        for (uint32_t b = 0; b < batch_size; ++b) {
            hm[b] = 1u;
            for (uint32_t v = 0; v < V; ++v) lg[(size_t)b * V + v] = (float)((v * 2654435761u + b) & 1023u) * 0.01f;
            for (uint32_t k = 0; k < 256u; ++k) {
                uint32_t tok = (k * 577u + b * 13u) % V;
                mw[(size_t)b * n_words + (tok >> 6u)] |= (1ULL << (tok & 63u));
            }
        }

        host_argmax_params_t p = {batch_size, V, n_words};
        uint64_t acc = 0;
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_bitset_argmax];
        [enc setBuffer:bufLogits offset:0 atIndex:0];
        [enc setBuffer:bufMasks  offset:0 atIndex:1];
        [enc setBuffer:bufHasM   offset:0 atIndex:2];
        [enc setBuffer:bufOut    offset:0 atIndex:3];
        [enc setBytes:&p length:sizeof(p) atIndex:4];
        for (uint32_t it = 0; it < iters; ++it) {
            [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];

        const int32_t *out = (const int32_t *)bufOut.contents;
        for (uint32_t b = 0; b < batch_size; ++b) acc += (uint64_t)(out[b] + 1);
        return acc;
    }
}

static int32_t metal_probe(kont_backend_info_t *info) {
    if (!info) return 0;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    info->backend_id              = KONT_BACKEND_METAL;
    info->name                    = "metal";
    info->device_name             = rt->ready ? rt->dev_name : "unavailable";
    info->available               = rt->ready;
    info->has_unified_memory      = rt->unified_memory;
    info->working_set_mb          = rt->working_set_mb;
    info->supports_async_pipeline = rt->ready ? 1 : 0;
    info->native_dtype_mask       = (1u << KONT_DTYPE_F32) | (1u << KONT_DTYPE_F16) | (1u << KONT_DTYPE_Q4_0) |
                                    (1u << KONT_DTYPE_BF16) | (1u << KONT_DTYPE_FP8_E4M3) |
                                    (1u << KONT_DTYPE_Q8_0) | (1u << KONT_DTYPE_Q4_K_M) | (1u << KONT_DTYPE_Q6_K);
    return rt->ready;
}

static const kont_backend_ops_t g_metal_backend_ops = {
    .backend_id          = KONT_BACKEND_METAL,
    .name                = "metal",
    .probe               = metal_probe,
    .ctx_create          = kont_metal_plugin_ctx_create,
    .ctx_destroy         = kont_metal_plugin_ctx_destroy,
    .ctx_zero_copy_arena = kont_metal_plugin_zero_copy_arena,
    .plan_compile        = NULL,
    .plan_destroy        = NULL,
    .submit_ticket       = kont_metal_plugin_submit_ticket,
    .await_ticket        = kont_metal_plugin_await_ticket,
    .inflight_slots      = kont_metal_plugin_inflight_slots,
    .batch_logits_fnv64  = kont_metal_plugin_logits_fnv64,
    .batch_logits_equal  = kont_metal_plugin_logits_equal,
    .verify_0ulp         = metal_verify_0ulp,
    .bench_bitset_152k   = metal_bench_bitset_152k,
    .gpu_timeline_stats  = kont_metal_plugin_gpu_timeline_stats,
    .gpu_timeline_reset  = kont_metal_plugin_gpu_timeline_reset
};

void kont_metal_backend_register(void) {
    kont_backend_register(&g_metal_backend_ops);
    const kont_kernel_entry_t entries[] = {
        { { KONT_BACKEND_METAL, KONT_OP_RMSNORM,       KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 1u }, "kont_msl_rmsnorm_0ulp",              1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_RESIDUAL_RMS,  KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 1u }, "kont_msl_residual_add_rmsnorm_0ulp", 1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 1u }, "kont_msl_gemm_0ulp",                 1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 0u }, "mps_gemm_f32",                       0u, 32u,  0u, 20u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_f16_0ulp_8x32",        1u,  1u,  8u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_f16_0ulp_16x64",       1u,  9u, 16u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_f16_0ulp_32x64",       1u, 17u, 32u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_f16_0ulp_64x64_dirA",  1u, 33u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 0u }, "mps_gemm_f16",                       0u, 24u,  0u, 20u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q4_0ulp_8x32",         1u,  1u,  8u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q4_0ulp_16x64",        1u,  9u, 16u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q4_0ulp_32x64",        1u, 17u, 32u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q4_0,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q4_0ulp_64x64",        1u, 33u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_BF16,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_bf16_0ulp",            1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_fp8_e4m3_0ulp",        1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q8_0,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q8_0_0ulp",            1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q4_K_M,   KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q4_k_0ulp",            1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q6_K,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q6_k_0ulp",            1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_ATTN,          KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_flash_gqa_f16_s8",              1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_SWIGLU,        KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_fused_gate_up_swiglu_f16_0ulp", 1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_SWIGLU,        KONT_DTYPE_Q4_0,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_fused_gate_up_swiglu_q4_0ulp",  1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_LM_HEAD,       KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_lm_head_f16_vec4_0ulp",         1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_LM_HEAD,       KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_lm_head_q4_vec4_0ulp",          1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_BITSET_ARGMAX, KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 1u }, "kont_msl_bitset_argmax",                 1u,  1u,  0u, 10u, NULL }
    };
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        kont_registry_register_kernel(&entries[i]);
    }
}


/* =========================================================================
 * Live-Evolution Isolated Metal Candidate PSO Hot-Compile & 0-ULP Diff Gate
 * ========================================================================= */
#include <stdatomic.h>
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
        uint64_t t0 = kont_now_us();
        MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
        NSString *srcStr = [NSString stringWithUTF8String:msl_source];
        NSString *fnStr  = [NSString stringWithUTF8String:fn_name];
        if (!srcStr || !fnStr) return -1;

        NSError *err = nil;
        id<MTLLibrary> lib = [rt->device newLibraryWithSource:srcStr options:opts error:&err];
        if (!lib) {
            atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
            return -1;
        }
        id<MTLComputePipelineState> cand_pso = compile_pso(rt->device, lib, fnStr);
        atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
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
        uint64_t t0 = kont_now_us();
        MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
        NSString *srcStr = [NSString stringWithUTF8String:msl_source];
        NSString *fnStr  = [NSString stringWithUTF8String:fn_name];
        if (!srcStr || !fnStr) return -1;

        NSError *err = nil;
        id<MTLLibrary> lib = [rt->device newLibraryWithSource:srcStr options:opts error:&err];
        if (!lib) {
            atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
            return -1;
        }
        id<MTLComputePipelineState> cand_pso = compile_pso(rt->device, lib, fnStr);
        atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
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
        uint64_t t0 = kont_now_us();
        MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
        NSString *srcStr = [NSString stringWithUTF8String:msl_source];
        NSString *fnStr  = [NSString stringWithUTF8String:fn_name];
        if (!srcStr || !fnStr) return -1;

        NSError *err = nil;
        id<MTLLibrary> lib = [rt->device newLibraryWithSource:srcStr options:opts error:&err];
        if (!lib) {
            atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
            return -1;
        }
        id<MTLComputePipelineState> cand_pso = compile_pso(rt->device, lib, fnStr);
        atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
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
            block_stride_elems, max_blocks_per_seq, 0u, 1u, 10000.0f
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
    rt->pso_rmsnorm_0ulp           = rt->base_pso_rmsnorm_0ulp;
    rt->pso_gemm_q4_8x64           = rt->base_pso_gemm_q4_8x64;
    rt->pso_flash_gqa_f16_s8_merge = rt->base_pso_flash_gqa_f16_s8_merge;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    atomic_store_explicit(&g_metal_pso_generation, 0ULL, memory_order_release);
}


#endif /* KONT_ENABLE_METAL && __APPLE__ */
