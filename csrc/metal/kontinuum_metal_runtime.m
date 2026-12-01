/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal singleton runtime initialization (compiling strict IEEE-754
 * MSL pipelines), hardware capability queries, 0-ULP GPU verifiers, and 152k
 * GPU bitset masking benchmark.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_internal.h"
#include "kontinuum_shaders_gemm.h"
#include "kontinuum_shaders_f16_gemm.h"
#include "kontinuum_shaders_attn.h"
#include "kontinuum_shaders_flash_gqa.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static kont_metal_runtime_t g_metal_rt;
static dispatch_once_t      g_metal_once;

static id<MTLComputePipelineState> compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name) {
    NSError *err = nil;
    id<MTLFunction> fn = [lib newFunctionWithName:name];
    if (!fn) return nil;
    return [dev newComputePipelineStateWithFunction:fn error:&err];
}

static id<MTLComputePipelineState> compile_flash_pso(id<MTLDevice> dev, id<MTLLibrary> lib,
                                                    NSString *name, bool reference, uint32_t splits) {
    MTLFunctionConstantValues *values = [MTLFunctionConstantValues new];
    [values setConstantValue:&reference type:MTLDataTypeBool atIndex:0];
    [values setConstantValue:&splits    type:MTLDataTypeUInt atIndex:1];
    NSError *err = nil;
    id<MTLFunction> fn = [lib newFunctionWithName:name constantValues:values error:&err];
    return fn ? [dev newComputePipelineStateWithFunction:fn error:&err] : nil;
}

static int32_t probe_seqfma_0ulp_parity(kont_metal_runtime_t *rt) {
    /* Runtime silicon probe (<0.5 ms once at startup): confirms bit-exact
     * `memcmp == 0` equivalence between zero-TG sequential-FMA Q4_0 GEMV and
     * hardware `simdgroup_half8x8` MMA on mixed-sign wide-exponent Q4 inputs. */
    const uint32_t N = 64u, K = 256u, nb = K / 32u, splits = 2u;
    size_t qs_off = kont_q4_qs_bytes(N, K);
    size_t w_bytes = kont_q4_matrix_bytes(N, K);
    id<MTLBuffer> bufA   = [rt->device newBufferWithLength:(size_t)K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bufW   = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
    id<MTLBuffer> bufMma = [rt->device newBufferWithLength:(size_t)splits * N * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bufSeq = [rt->device newBufferWithLength:(size_t)splits * N * sizeof(float) options:MTLResourceStorageModeShared];
    if (!bufA || !bufW || !bufMma || !bufSeq) return 0;

    uint32_t rng = 0x51A7F00Du;
    __fp16 *ah = (__fp16 *)bufA.contents;
    for (uint32_t k = 0u; k < K; ++k) {
        rng = rng * 1664525u + 1013904223u;
        int e = (int)((rng >> 24) & 7u) - 4;
        float m = ((float)(rng & 0xFFFFu) / 32768.0f) - 1.0f;
        ah[k] = (__fp16)ldexpf(m, e);
    }
    uint8_t *wraw = (uint8_t *)bufW.contents;
    for (size_t k = 0; k < qs_off; ++k) {
        rng = rng * 1664525u + 1013904223u;
        wraw[k] = (uint8_t)(rng >> 24);
    }
    __fp16 *sc = (__fp16 *)(wraw + qs_off);
    for (size_t k = 0; k < (size_t)N * nb; ++k) {
        rng = rng * 1664525u + 1013904223u;
        int e = (int)((rng >> 24) & 5u) - 5;
        float m = 0.25f + (float)(rng & 0xFFFu) / 4096.0f;
        sc[k] = (__fp16)ldexpf(m, e);
    }

    host_q4_gemm_params_t p = {(uint64_t)qs_off, 1u, N, K, splits};
    id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    [enc setComputePipelineState:rt->pso_gemm_q4_1sg_8x16_f16a];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufMma offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, 1, splits)
        threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

    [enc setComputePipelineState:rt->pso_gemv_q4_seqfma_b1_f16a];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufSeq offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreads:MTLSizeMake(N, splits, 1)
        threadsPerThreadgroup:MTLSizeMake(32, splits, 1)];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    return (memcmp(bufMma.contents, bufSeq.contents, (size_t)splits * N * sizeof(float)) == 0) ? 1 : 0;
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

            NSString *fullSrc = [[[kKontinuumMslGemmPart stringByAppendingString:kKontinuumMslF16GemmPart]
                                  stringByAppendingString:kKontinuumMslAttnPart]
                                 stringByAppendingString:kKontinuumMslFlashGqaPart];
            NSError *err = nil;
            id<MTLLibrary> lib = [dev newLibraryWithSource:fullSrc options:opts error:&err];
            if (!lib) {
                fprintf(stderr, "kontinuum_metal: MSL compile error: %s\n",
                        err ? [[err localizedDescription] UTF8String] : "unknown");
                return;
            }

            g_metal_rt.device                     = dev;
            g_metal_rt.queue                      = q;
            g_metal_rt.pso_embed                  = compile_pso(dev, lib, @"kont_msl_embed_gather");
            g_metal_rt.pso_embed_f16              = compile_pso(dev, lib, @"kont_msl_embed_gather_f16");
            g_metal_rt.pso_embed_q4               = compile_pso(dev, lib, @"kont_msl_embed_gather_q4");
            g_metal_rt.pso_f32_to_f16             = compile_pso(dev, lib, @"kont_msl_f32_to_f16");
            g_metal_rt.pso_rmsnorm_0ulp           = compile_pso(dev, lib, @"kont_msl_rmsnorm_0ulp");
            g_metal_rt.pso_rmsnorm_f16a_0ulp      = compile_pso(dev, lib, @"kont_msl_rmsnorm_f16a_0ulp");
            g_metal_rt.pso_splitk_res_rmsnorm_f16a_0ulp = compile_pso(dev, lib, @"kont_msl_splitk_res_rmsnorm_f16a_0ulp");
            g_metal_rt.pso_splitk_res_rmsnorm_f32_0ulp  = compile_pso(dev, lib, @"kont_msl_splitk_res_rmsnorm_f32_0ulp");
            g_metal_rt.pso_gemm_0ulp              = compile_pso(dev, lib, @"kont_msl_gemm_0ulp");
            g_metal_rt.pso_gemv_f16_0ulp          = compile_pso(dev, lib, @"kont_msl_gemv_f16_0ulp");
            g_metal_rt.pso_gemm_f16_8x32          = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_8x32");
            g_metal_rt.pso_gemm_f16_8x64          = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_8x64");
            g_metal_rt.pso_gemm_f16_16x64         = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_16x64");
            g_metal_rt.pso_gemm_f16_32x64         = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_32x64");
            g_metal_rt.pso_gemm_f16_64x64         = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_64x64");
            g_metal_rt.pso_gemm_f16_64x64_dirA    = compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_64x64_dirA");
            g_metal_rt.pso_lm_head_sparse_f16     = compile_pso(dev, lib, @"kont_msl_lm_head_sparse_f16");
            g_metal_rt.pso_lm_head_sparse_q4      = compile_pso(dev, lib, @"kont_msl_lm_head_sparse_q4");
            g_metal_rt.pso_gemv_q4_0ulp           = compile_pso(dev, lib, @"kont_msl_gemv_q4_0ulp");
            g_metal_rt.pso_gemv_q4_0ulp_b4        = compile_pso(dev, lib, @"kont_msl_gemv_q4_0ulp_b4");
            g_metal_rt.pso_splitk_reduce          = compile_pso(dev, lib, @"kont_msl_splitk_reduce");
            g_metal_rt.pso_gemm_q4_8sg_8x64       = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_8sg_8x64");
            g_metal_rt.pso_gemm_q4_1sg_8x16       = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_1sg_8x16");
            g_metal_rt.pso_gemm_q4_1sg_8x16_f16a  = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_1sg_8x16_f16a");
            g_metal_rt.pso_gate_up_swiglu_q4_1sg_8x8 = compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_1sg_8x8");
            g_metal_rt.pso_gate_up_swiglu_q4_8x64 = compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_8sg_8x64");
            g_metal_rt.pso_gate_up_swiglu_q4_32x64= compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_32x64");
            g_metal_rt.pso_gate_up_swiglu_q4_64x64= compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_64x64");
            g_metal_rt.pso_gate_up_swiglu_q4_64x32_f16a = compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_64x32_f16a");
            g_metal_rt.pso_gemm_q4_8x32           = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_8x32");
            g_metal_rt.pso_gemm_q4_8x64           = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_8x64");
            g_metal_rt.pso_gemm_q4_16x64          = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_16x64");
            g_metal_rt.pso_gemm_q4_32x64          = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_32x64");
            g_metal_rt.pso_gemm_q4_64x64          = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_64x64");
            g_metal_rt.pso_gemm_q4_64x64_f16a     = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_64x64_f16a");
            g_metal_rt.pso_gemm_q4_4sg_64x64_bk64_f16a = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_4sg_64x64_bk64_f16a");
            g_metal_rt.pso_gemv_q4_seqfma_b1_f16a = compile_pso(dev, lib, @"kont_msl_gemv_q4_0ulp_seqfma_b1_f16a");
            g_metal_rt.pso_gate_up_swiglu_q4_seqfma_b1_f16io = compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_seqfma_b1_f16io");
            g_metal_rt.pso_gate_up_swiglu_q4_1sg_8x16_f16io  = compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_1sg_8x16_f16io");
            g_metal_rt.pso_gate_up_swiglu_q4_64x32_f16io     = compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_64x32_f16io");
            g_metal_rt.pso_rope_scatter           = compile_pso(dev, lib, @"kont_msl_rope_kv_scatter");
            g_metal_rt.pso_rope_scatter_f16       = compile_pso(dev, lib, @"kont_msl_rope_kv_scatter_f16");
            g_metal_rt.pso_paged_gqa              = compile_pso(dev, lib, @"kont_msl_paged_cow_gqa");
            g_metal_rt.pso_paged_gqa_f16          = compile_pso(dev, lib, @"kont_msl_paged_cow_gqa_f16");
            g_metal_rt.pso_flash_gqa_f16_s8_d128  = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d128", false, KONT_FLASH_STRICT_SPLITS);
            g_metal_rt.pso_flash_gqa_f16_s8_d64   = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d64", false, KONT_FLASH_STRICT_SPLITS);
            g_metal_rt.pso_flash_gqa_f16_s8_1row_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d128", false, KONT_FLASH_STRICT_SPLITS);
            g_metal_rt.pso_flash_gqa_f16_s8_1row_d64  = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d64", false, KONT_FLASH_STRICT_SPLITS);
            g_metal_rt.pso_flash_gqa_f16_s8_merge = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_merge", false, KONT_FLASH_STRICT_SPLITS);
            g_metal_rt.pso_flash_gqa_f16_s32_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_f16_s32_d64  = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_f16_s32_1row_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_f16_s32_1row_d64  = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_f16_s32_merge = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_merge", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_1row_d64  = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_1row_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_cow8_d64  = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_cow8_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_2slab_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_2slab_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_merge_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_merge_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_merge_f16a_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_merge_f16a_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_1row_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_1row_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_cow8_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_cow8_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_cow4_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_cow4_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_uni_d128  = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_uni_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_uni4_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_uni4_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_merge_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_merge_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_merge_f16a_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_merge_f16a_d128", false, KONT_FLASH_FAST_SPLITS);
            if ([dev.name isEqualToString:@"Apple M2 Pro"]) {
                g_metal_rt.pso_gemm_f16_strict_tile = compile_pso(dev, lib, @"kont_msl_gemm_f16_strict_tile");
                g_metal_rt.pso_pack_gate_up = compile_pso(dev, lib, @"kont_msl_pack_gate_up");
                g_metal_rt.pso_gate_up_strict = compile_pso(dev, lib, @"kont_msl_gate_up_strict");
                g_metal_rt.pso_flash_strict_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d64", true, KONT_FLASH_STRICT_SPLITS);
                g_metal_rt.pso_flash_strict_1row_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d64", true, KONT_FLASH_STRICT_SPLITS);
                g_metal_rt.pso_flash_strict_merge = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_merge", true, KONT_FLASH_STRICT_SPLITS);
            }
            g_metal_rt.pso_residual_add           = compile_pso(dev, lib, @"kont_msl_residual_add");
            g_metal_rt.pso_swiglu                 = compile_pso(dev, lib, @"kont_msl_swiglu");
            g_metal_rt.pso_bitset_argmax          = compile_pso(dev, lib, @"kont_msl_bitset_argmax");

            if (!g_metal_rt.pso_embed || !g_metal_rt.pso_embed_f16 || !g_metal_rt.pso_embed_q4 ||
                !g_metal_rt.pso_f32_to_f16 || !g_metal_rt.pso_rmsnorm_0ulp ||
                !g_metal_rt.pso_rmsnorm_f16a_0ulp || !g_metal_rt.pso_splitk_res_rmsnorm_f16a_0ulp ||
                !g_metal_rt.pso_splitk_res_rmsnorm_f32_0ulp ||
                !g_metal_rt.pso_gemm_0ulp || !g_metal_rt.pso_gemv_f16_0ulp ||
                !g_metal_rt.pso_gemm_f16_8x32 || !g_metal_rt.pso_gemm_f16_8x64 ||
                !g_metal_rt.pso_gemm_f16_16x64 || !g_metal_rt.pso_gemm_f16_32x64 ||
                !g_metal_rt.pso_gemm_f16_64x64 || !g_metal_rt.pso_gemm_f16_64x64_dirA ||
                !g_metal_rt.pso_lm_head_sparse_f16 || !g_metal_rt.pso_lm_head_sparse_q4 ||
                !g_metal_rt.pso_gemv_q4_0ulp || !g_metal_rt.pso_gemv_q4_0ulp_b4 || !g_metal_rt.pso_splitk_reduce ||
                !g_metal_rt.pso_gemm_q4_8sg_8x64 || !g_metal_rt.pso_gemm_q4_1sg_8x16 ||
                !g_metal_rt.pso_gemm_q4_1sg_8x16_f16a ||
                !g_metal_rt.pso_gate_up_swiglu_q4_1sg_8x8 || !g_metal_rt.pso_gate_up_swiglu_q4_8x64 ||
                !g_metal_rt.pso_gate_up_swiglu_q4_32x64 || !g_metal_rt.pso_gate_up_swiglu_q4_64x64 ||
                !g_metal_rt.pso_gate_up_swiglu_q4_64x32_f16a ||
                !g_metal_rt.pso_gemm_q4_8x32 || !g_metal_rt.pso_gemm_q4_8x64 ||
                !g_metal_rt.pso_gemm_q4_16x64 || !g_metal_rt.pso_gemm_q4_32x64 ||
                !g_metal_rt.pso_gemm_q4_64x64 || !g_metal_rt.pso_gemm_q4_64x64_f16a ||
                !g_metal_rt.pso_gemm_q4_4sg_64x64_bk64_f16a ||
                !g_metal_rt.pso_gemv_q4_seqfma_b1_f16a ||
                !g_metal_rt.pso_gate_up_swiglu_q4_seqfma_b1_f16io ||
                !g_metal_rt.pso_gate_up_swiglu_q4_1sg_8x16_f16io ||
                !g_metal_rt.pso_gate_up_swiglu_q4_64x32_f16io ||
                !g_metal_rt.pso_rope_scatter || !g_metal_rt.pso_rope_scatter_f16 ||
                !g_metal_rt.pso_paged_gqa || !g_metal_rt.pso_paged_gqa_f16 ||
                !g_metal_rt.pso_flash_gqa_f16_s8_d128 || !g_metal_rt.pso_flash_gqa_f16_s8_d64 ||
                !g_metal_rt.pso_flash_gqa_f16_s8_1row_d128 || !g_metal_rt.pso_flash_gqa_f16_s8_1row_d64 ||
                !g_metal_rt.pso_flash_gqa_f16_s8_merge ||
                !g_metal_rt.pso_flash_gqa_f16_s32_d128 || !g_metal_rt.pso_flash_gqa_f16_s32_d64 ||
                !g_metal_rt.pso_flash_gqa_f16_s32_1row_d128 || !g_metal_rt.pso_flash_gqa_f16_s32_1row_d64 ||
                !g_metal_rt.pso_flash_gqa_f16_s32_merge ||
                !g_metal_rt.pso_flash_gqa_h16_s32_1row_d64 || !g_metal_rt.pso_flash_gqa_h16_s32_cow8_d64 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_2slab_d64 || !g_metal_rt.pso_flash_gqa_h16_s32_merge_d64 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_merge_f16a_d64 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_1row_d128 || !g_metal_rt.pso_flash_gqa_h16_s32_cow8_d128 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_cow4_d128 || !g_metal_rt.pso_flash_gqa_h16_s32_uni_d128 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_uni4_d128 || !g_metal_rt.pso_flash_gqa_h16_s32_merge_d128 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_merge_f16a_d128 ||
                !g_metal_rt.pso_residual_add || !g_metal_rt.pso_swiglu ||
                !g_metal_rt.pso_bitset_argmax) {
                return;
            }

            const char *nm = [[dev name] UTF8String];
            snprintf(g_metal_rt.dev_name, sizeof(g_metal_rt.dev_name), "%s", nm ? nm : "Apple-Metal");
            g_metal_rt.unified_memory = [dev hasUnifiedMemory] ? 1 : 0;
            g_metal_rt.working_set_mb = (uint32_t)([dev recommendedMaxWorkingSetSize] / (1024ULL * 1024ULL));
            g_metal_rt.seqfma_0ulp_verified = probe_seqfma_0ulp_parity(&g_metal_rt);
            g_metal_rt.ready = 1;
        }
    });
    return &g_metal_rt;
}

int32_t kont_metal_available(void)          { return kont_metal_rt_get()->ready; }
int32_t kont_metal_has_unified_memory(void) { return kont_metal_rt_get()->unified_memory; }
uint32_t kont_metal_working_set_mb(void)    { return kont_metal_rt_get()->working_set_mb; }

const char *kont_metal_device_name(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    return rt->ready ? rt->dev_name : "unavailable";
}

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

int32_t kont_metal_verify_0ulp_flash_gqa_s32(uint32_t n_heads, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || n_heads == 0 || (n_heads & 1u) != 0u || batch_size == 0) return 0;
    @autoreleasepool {
        const uint32_t head_dim = 64u;
        const uint32_t n_kv_heads = (n_heads % 7u == 0u) ? (n_heads / 7u) : ((n_heads >= 4u) ? (n_heads / 4u) : 1u);
        const uint32_t kv_mul = n_heads / n_kv_heads;
        if (kv_mul > 8u) return 0;
        const uint32_t H = n_heads * head_dim;
        const uint32_t KV = n_kv_heads * head_dim;
        const uint32_t tpb = 16u;
        const uint32_t shared_blocks = 8u;
        const uint32_t max_blocks_per_seq = shared_blocks + 1u;
        const uint32_t total_slabs = shared_blocks + batch_size;
        const uint32_t block_stride_elems = 2u * tpb * KV;
        const uint32_t splits = KONT_FLASH_FAST_SPLITS;

        size_t row_bytes      = (size_t)H * sizeof(float);
        size_t q_bytes        = (size_t)batch_size * row_bytes;
        size_t slab_bytes     = (size_t)total_slabs * block_stride_elems * sizeof(__fp16);
        size_t pt_bytes       = (size_t)batch_size * max_blocks_per_seq * sizeof(int32_t);
        size_t pos_bytes      = (size_t)batch_size * sizeof(uint32_t);
        size_t split_o_bytes  = (size_t)batch_size * splits * row_bytes;
        size_t split_ms_bytes = (size_t)batch_size * splits * n_heads * 2u * sizeof(float);

        id<MTLBuffer> bufQ       = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSlab    = [rt->device newBufferWithLength:slab_bytes     options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPT      = [rt->device newBufferWithLength:pt_bytes       options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPos     = [rt->device newBufferWithLength:pos_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitO  = [rt->device newBufferWithLength:split_o_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitMS = [rt->device newBufferWithLength:split_ms_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut1      = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOutN      = [rt->device newBufferWithLength:q_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_1     = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Cow8  = [rt->device newBufferWithLength:q_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPTUni     = [rt->device newBufferWithLength:pt_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPosUni    = [rt->device newBufferWithLength:pos_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_2Slab  = [rt->device newBufferWithLength:q_bytes   options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_RefF16 = [rt->device newBufferWithLength:(size_t)batch_size * H * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_DirF16 = [rt->device newBufferWithLength:(size_t)batch_size * H * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        if (!bufQ || !bufSlab || !bufPT || !bufPos || !bufSplitO || !bufSplitMS ||
            !bufOut1 || !bufOutN || !bufH16_1 || !bufH16_Cow8 || !bufPTUni || !bufPosUni || !bufH16_2Slab ||
            !bufH16_RefF16 || !bufH16_DirF16) return 0;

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
        int32_t *pt_uni = (int32_t *)bufPTUni.contents;
        uint32_t *pos_uni = (uint32_t *)bufPosUni.contents;
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < shared_blocks; ++k) {
                pt[(size_t)b * max_blocks_per_seq + k] = (int32_t)k;
                pt_uni[(size_t)b * max_blocks_per_seq + k] = (int32_t)k;
            }
            pt[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)(shared_blocks + b);
            pt_uni[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)shared_blocks;
            pos[b] = shared_blocks * tpb + (b % tpb);
            pos_uni[b] = shared_blocks * tpb + ((b < tpb) ? b : (tpb - 1u));
        }

        host_rope_params_t rp1 = {
            1u, H, KV, n_heads, n_kv_heads, head_dim, 0u, tpb,
            block_stride_elems, max_blocks_per_seq, 0u, 1u, 10000.0f
        };
        host_rope_params_t rpN = rp1;
        rpN.B = batch_size;

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        /* 1. FP32-MMA Split-32 FlashGQA: B=1 1row vs B=batch_size COW cow8 */
        [enc setComputePipelineState:rt->pso_flash_gqa_f16_s32_1row_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPT      offset:0 atIndex:2];
        [enc setBuffer:bufPos     offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, 1, splits)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_f16_s32_merge];
        [enc setBuffer:bufSplitO  offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufOut1    offset:0 atIndex:2];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_f16_s32_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPT      offset:0 atIndex:2];
        [enc setBuffer:bufPos     offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_f16_s32_merge];
        [enc setBuffer:bufSplitO  offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufOutN    offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        /* 2. Phase 5 FP16-MMA Split-32 FlashGQA: B=1 1row == B=batch_size cow8 == B=batch_size uniform-PT 2slab */
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPT      offset:0 atIndex:2];
        [enc setBuffer:bufPos     offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, 1, splits)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d64];
        [enc setBuffer:bufSplitO  offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_1   offset:0 atIndex:2];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((n_heads + 1u) / 2u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow8_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPT      offset:0 atIndex:2];
        [enc setBuffer:bufPos     offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d64];
        [enc setBuffer:bufSplitO   offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS  offset:0 atIndex:1];
        [enc setBuffer:bufH16_Cow8 offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((n_heads + 1u) / 2u, batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_2slab_d64];
        [enc setBuffer:bufQ       offset:0 atIndex:0];
        [enc setBuffer:bufSlab    offset:0 atIndex:1];
        [enc setBuffer:bufPTUni   offset:0 atIndex:2];
        [enc setBuffer:bufPosUni  offset:0 atIndex:3];
        [enc setBuffer:bufSplitO  offset:0 atIndex:4];
        [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d64];
        [enc setBuffer:bufSplitO    offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS   offset:0 atIndex:1];
        [enc setBuffer:bufH16_2Slab offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((n_heads + 1u) / 2u, batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        uint32_t bh_len = batch_size * H;
        [enc setComputePipelineState:rt->pso_f32_to_f16];
        [enc setBuffer:bufH16_2Slab  offset:0 atIndex:0];
        [enc setBuffer:bufH16_RefF16 offset:0 atIndex:1];
        [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_f16a_d64];
        [enc setBuffer:bufSplitO     offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS    offset:0 atIndex:1];
        [enc setBuffer:bufH16_DirF16 offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((n_heads + 1u) / 2u, batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (memcmp(bufOut1.contents, bufOutN.contents, row_bytes) == 0 &&
                memcmp(bufH16_1.contents, bufH16_Cow8.contents, row_bytes) == 0 &&
                memcmp(bufH16_1.contents, bufH16_2Slab.contents, row_bytes) == 0 &&
                memcmp(bufH16_RefF16.contents, bufH16_DirF16.contents, (size_t)batch_size * H * sizeof(uint16_t)) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_0ulp_flash_gqa_d128_s32(uint32_t n_heads, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || n_heads == 0 || (n_heads & 1u) != 0u || batch_size == 0) return 0;
    @autoreleasepool {
        const uint32_t head_dim = 128u;
        const uint32_t n_kv_heads = (n_heads >= 8u && (n_heads % 8u == 0u)) ? (n_heads / 8u) : ((n_heads >= 4u) ? (n_heads / 4u) : 1u);
        const uint32_t kv_mul = n_heads / n_kv_heads;
        if (kv_mul > 8u) return 0;
        const uint32_t H = n_heads * head_dim;
        const uint32_t KV = n_kv_heads * head_dim;
        const uint32_t tpb = 16u;
        const uint32_t shared_blocks = 8u;
        const uint32_t max_blocks_per_seq = shared_blocks + 1u;
        const uint32_t total_slabs = shared_blocks + batch_size;
        const uint32_t block_stride_elems = 2u * tpb * KV;
        const uint32_t splits = KONT_FLASH_FAST_SPLITS;

        size_t row_bytes      = (size_t)H * sizeof(float);
        size_t q_bytes        = (size_t)batch_size * row_bytes;
        size_t slab_bytes     = (size_t)total_slabs * block_stride_elems * sizeof(__fp16);
        size_t pt_bytes       = (size_t)batch_size * max_blocks_per_seq * sizeof(int32_t);
        size_t pos_bytes      = (size_t)batch_size * sizeof(uint32_t);
        size_t split_o_bytes  = (size_t)batch_size * splits * row_bytes;
        size_t split_ms_bytes = (size_t)batch_size * splits * n_heads * 2u * sizeof(float);

        id<MTLBuffer> bufQ       = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSlab    = [rt->device newBufferWithLength:slab_bytes     options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPT      = [rt->device newBufferWithLength:pt_bytes       options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPos     = [rt->device newBufferWithLength:pos_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPTUni   = [rt->device newBufferWithLength:pt_bytes       options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPosUni  = [rt->device newBufferWithLength:pos_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitO  = [rt->device newBufferWithLength:split_o_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitMS = [rt->device newBufferWithLength:split_ms_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_1    = [rt->device newBufferWithLength:row_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Cow  = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Cow4 = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Uni  = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_Uni4   = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_RefF16 = [rt->device newBufferWithLength:(size_t)batch_size * H * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufH16_DirF16 = [rt->device newBufferWithLength:(size_t)batch_size * H * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        if (!bufQ || !bufSlab || !bufPT || !bufPos || !bufPTUni || !bufPosUni ||
            !bufSplitO || !bufSplitMS || !bufH16_1 || !bufH16_Cow || !bufH16_Cow4 || !bufH16_Uni || !bufH16_Uni4 ||
            !bufH16_RefF16 || !bufH16_DirF16) return 0;

        float *q = (float *)bufQ.contents;
        for (size_t i = 0; i < (size_t)batch_size * H; ++i) q[i] = sinf((float)(i * 13u + 7u) * 0.017f) * 0.6f;
        __fp16 *slabs = (__fp16 *)bufSlab.contents;
        for (size_t i = 0; i < (size_t)total_slabs * block_stride_elems; ++i) slabs[i] = (__fp16)(cosf((float)(i * 11u + 3u) * 0.019f) * 0.4f);
        int32_t *pt = (int32_t *)bufPT.contents, *pt_uni = (int32_t *)bufPTUni.contents;
        uint32_t *pos = (uint32_t *)bufPos.contents, *pos_uni = (uint32_t *)bufPosUni.contents;
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < shared_blocks; ++k) {
                pt[(size_t)b * max_blocks_per_seq + k] = (int32_t)k;
                pt_uni[(size_t)b * max_blocks_per_seq + k] = (int32_t)k;
            }
            pt[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)(shared_blocks + b);
            pt_uni[(size_t)b * max_blocks_per_seq + shared_blocks] = (int32_t)shared_blocks;
            pos[b] = shared_blocks * tpb + (b % tpb);
            pos_uni[b] = shared_blocks * tpb + ((b < tpb) ? b : (tpb - 1u));
        }

        host_rope_params_t rp1 = {1u, H, KV, n_heads, n_kv_heads, head_dim, 0u, tpb, block_stride_elems, max_blocks_per_seq, 0u, 1u, 10000.0f};
        host_rope_params_t rpN = rp1;
        rpN.B = batch_size;

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPT offset:0 atIndex:2]; [enc setBuffer:bufPos offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rp1 length:sizeof(rp1) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, 1, splits) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_1 offset:0 atIndex:2]; [enc setBytes:&rp1 length:sizeof(rp1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow8_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPT offset:0 atIndex:2]; [enc setBuffer:bufPos offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_Cow offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_uni_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPTUni offset:0 atIndex:2]; [enc setBuffer:bufPosUni offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 7u) / 8u, splits) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_Uni offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow4_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPT offset:0 atIndex:2]; [enc setBuffer:bufPos offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 3u) / 4u, splits) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_Cow4 offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_uni4_d128];
        [enc setBuffer:bufQ offset:0 atIndex:0]; [enc setBuffer:bufSlab offset:0 atIndex:1];
        [enc setBuffer:bufPTUni offset:0 atIndex:2]; [enc setBuffer:bufPosUni offset:0 atIndex:3];
        [enc setBuffer:bufSplitO offset:0 atIndex:4]; [enc setBuffer:bufSplitMS offset:0 atIndex:5];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(n_kv_heads, (batch_size + 3u) / 4u, splits) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_d128];
        [enc setBuffer:bufSplitO offset:0 atIndex:0]; [enc setBuffer:bufSplitMS offset:0 atIndex:1];
        [enc setBuffer:bufH16_Uni4 offset:0 atIndex:2]; [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        uint32_t bh_len = batch_size * H;
        [enc setComputePipelineState:rt->pso_f32_to_f16];
        [enc setBuffer:bufH16_Uni4   offset:0 atIndex:0];
        [enc setBuffer:bufH16_RefF16 offset:0 atIndex:1];
        [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_merge_f16a_d128];
        [enc setBuffer:bufSplitO     offset:0 atIndex:0];
        [enc setBuffer:bufSplitMS    offset:0 atIndex:1];
        [enc setBuffer:bufH16_DirF16 offset:0 atIndex:2];
        [enc setBytes:&rpN length:sizeof(rpN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (memcmp(bufH16_1.contents, bufH16_Cow.contents, row_bytes) == 0 &&
                memcmp(bufH16_1.contents, bufH16_Cow4.contents, row_bytes) == 0 &&
                memcmp(bufH16_1.contents, bufH16_Uni.contents, row_bytes) == 0 &&
                memcmp(bufH16_1.contents, bufH16_Uni4.contents, row_bytes) == 0 &&
                memcmp(bufH16_RefF16.contents, bufH16_DirF16.contents, (size_t)batch_size * H * sizeof(uint16_t)) == 0) ? 1 : 0;
    }
}

uint64_t kont_metal_bench_bitset_152k(uint32_t batch_size, uint32_t iters) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || batch_size == 0 || iters == 0) return 0;
    @autoreleasepool {
        const uint32_t V = 151936u;
        const uint32_t n_words = (V + 63u) / 64u;
        id<MTLBuffer> bufLogits = [rt->device newBufferWithLength:(size_t)batch_size * V * sizeof(float)
                                                          options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufMasks  = [rt->device newBufferWithLength:(size_t)batch_size * n_words * sizeof(uint64_t)
                                                          options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufHasM   = [rt->device newBufferWithLength:(size_t)batch_size * sizeof(uint32_t)
                                                          options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut    = [rt->device newBufferWithLength:(size_t)batch_size * sizeof(int32_t)
                                                          options:MTLResourceStorageModeShared];
        if (!bufLogits || !bufMasks || !bufHasM || !bufOut) return 0;

        float *lg = (float *)bufLogits.contents;
        uint64_t *mw = (uint64_t *)bufMasks.contents;
        uint32_t *hm = (uint32_t *)bufHasM.contents;
        memset(mw, 0, (size_t)batch_size * n_words * sizeof(uint64_t));
        for (uint32_t b = 0; b < batch_size; ++b) {
            hm[b] = 1u;
            for (uint32_t v = 0; v < V; ++v) {
                lg[(size_t)b * V + v] = (float)((v * 2654435761u + b) & 1023u) * 0.01f;
            }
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
            [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        const int32_t *out = (const int32_t *)bufOut.contents;
        for (uint32_t b = 0; b < batch_size; ++b) acc += (uint64_t)(out[b] + 1);
        return acc;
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

int32_t kont_metal_eval_rmsnorm_candidate_0ulp(const char *msl_source,
                                               const char *fn_name,
                                               uint32_t dim,
                                               uint32_t batch_size) {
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

        size_t x_bytes = (size_t)batch_size * dim * sizeof(float);
        size_t w_bytes = (size_t)dim * sizeof(float);
        id<MTLBuffer> bufX     = [rt->device newBufferWithLength:x_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW     = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYBase = [rt->device newBufferWithLength:x_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYCand = [rt->device newBufferWithLength:x_bytes options:MTLResourceStorageModeShared];
        if (!bufX || !bufW || !bufYBase || !bufYCand) return -4;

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

        uint64_t w_fp_before = kont_fnv1a64_bytes(bufW.contents, w_bytes);
        host_rms_params_t p = {batch_size, dim, 1e-6f};

        /* 1. Certified Baseline PSO execution */
        id<MTLCommandBuffer> cbBase = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encBase = [cbBase computeCommandEncoder];
        [encBase setComputePipelineState:rt->pso_rmsnorm_0ulp];
        [encBase setBuffer:bufX     offset:0 atIndex:0];
        [encBase setBuffer:bufW     offset:0 atIndex:1];
        [encBase setBuffer:bufYBase offset:0 atIndex:2];
        [encBase setBytes:&p length:sizeof(p) atIndex:3];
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

        /* 2. Isolated Candidate PSO execution over identical input & weight buffers */
        id<MTLCommandBuffer> cbCand = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encCand = [cbCand computeCommandEncoder];
        [encCand setComputePipelineState:cand_pso];
        [encCand setBuffer:bufX     offset:0 atIndex:0];
        [encCand setBuffer:bufW     offset:0 atIndex:1];
        [encCand setBuffer:bufYCand offset:0 atIndex:2];
        [encCand setBytes:&p length:sizeof(p) atIndex:3];
        [encCand dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1)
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

        /* 3. Verify read-only weight buffer integrity (fail-closed latch if mutated!) */
        uint64_t w_fp_after = kont_fnv1a64_bytes(bufW.contents, w_bytes);
        if (w_fp_after != w_fp_before) {
            kont_metal_eval_trip_fault();
            return -3;
        }

        /* 4. Exact bit-for-bit 0-ULP differential check */
        return (memcmp(bufYBase.contents, bufYCand.contents, x_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_eval_q4_gemm_candidate_0ulp(const char *msl_source,
                                               const char *fn_name,
                                               uint32_t dim,
                                               uint32_t batch_size) {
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

        uint64_t w_fp_before = kont_fnv1a64_bytes(bufW.contents, mat_bytes);
        host_q4_gemm_params_t pN = {(uint64_t)qs_off, batch_size, dim, dim, 1u};
        host_q4_gemm_params_t p1 = {(uint64_t)qs_off, 1u, dim, dim, 1u};
        MTLSize gridN = MTLSizeMake((dim + 63u) / 64u, (batch_size + 7u) / 8u, 1);
        MTLSize grid1 = MTLSizeMake((dim + 63u) / 64u, 1, 1);

        /* 1. Certified Baseline Q4_0 8x64 PSO */
        id<MTLCommandBuffer> cbBase = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encBase = [cbBase computeCommandEncoder];
        [encBase setComputePipelineState:rt->pso_gemm_q4_8x64];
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

        /* 3. Verify read-only packed Q4_0 weight buffer integrity */
        uint64_t w_fp_after = kont_fnv1a64_bytes(bufW.contents, mat_bytes);
        if (w_fp_after != w_fp_before) {
            kont_metal_eval_trip_fault();
            return -3;
        }

        /* 4. Require BOTH exact 0-ULP parity vs baseline across all B rows AND B=1==B=N invariance */
        int match_base = (memcmp(bufCBase.contents, bufCCand.contents, row_bytes * batch_size) == 0);
        int match_b1   = (memcmp(bufCC1.contents, bufCCand.contents, row_bytes) == 0);
        return (match_base && match_b1) ? 1 : 0;
    }
}

int32_t kont_metal_eval_flash_gqa_candidate_0ulp(const char *msl_source,
                                                 const char *fn_name,
                                                 uint32_t n_heads,
                                                 uint32_t batch_size) {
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

        size_t q_bytes       = (size_t)batch_size * H * sizeof(float);
        size_t slab_bytes    = (size_t)total_slabs * block_stride_elems * sizeof(__fp16);
        size_t pt_bytes      = (size_t)batch_size * max_blocks_per_seq * sizeof(int32_t);
        size_t pos_bytes     = (size_t)batch_size * sizeof(uint32_t);
        size_t split_o_bytes = (size_t)batch_size * 8u * H * sizeof(float);
        size_t split_ms_bytes = (size_t)batch_size * 8u * n_heads * 2u * sizeof(float);

        id<MTLBuffer> bufQ       = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSlab    = [rt->device newBufferWithLength:slab_bytes     options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPT      = [rt->device newBufferWithLength:pt_bytes       options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPos     = [rt->device newBufferWithLength:pos_bytes      options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitO  = [rt->device newBufferWithLength:split_o_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufSplitMS = [rt->device newBufferWithLength:split_ms_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOutBase = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOutCand = [rt->device newBufferWithLength:q_bytes        options:MTLResourceStorageModeShared];
        if (!bufQ || !bufSlab || !bufPT || !bufPos || !bufSplitO || !bufSplitMS || !bufOutBase || !bufOutCand) return -4;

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

        host_rope_params_t rp = {
            batch_size, H, KV, n_heads, n_kv_heads, head_dim, 0u, tpb,
            block_stride_elems, max_blocks_per_seq, 0u, 1u, 10000.0f
        };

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

        /* 2. Certified Baseline FlashGQA Split-8 Merge */
        id<MTLCommandBuffer> cbBase = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encBase = [cbBase computeCommandEncoder];
        [encBase setComputePipelineState:rt->pso_flash_gqa_f16_s8_merge];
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

        /* 3. Isolated Candidate FlashGQA Split-8 Merge */
        id<MTLCommandBuffer> cbCand = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> encCand = [cbCand computeCommandEncoder];
        [encCand setComputePipelineState:cand_pso];
        [encCand setBuffer:bufSplitO  offset:0 atIndex:0];
        [encCand setBuffer:bufSplitMS offset:0 atIndex:1];
        [encCand setBuffer:bufOutCand offset:0 atIndex:2];
        [encCand setBytes:&rp length:sizeof(rp) atIndex:3];
        [encCand dispatchThreadgroups:MTLSizeMake(n_heads, batch_size, 1)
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

        return (memcmp(bufOutBase.contents, bufOutCand.contents, q_bytes) == 0) ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
