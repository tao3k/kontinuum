/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal singleton runtime initialization (compiling strict IEEE-754
 * MSL pipelines), startup 0-ULP SeqFMA silicon probe, and device queries.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_internal.h"
#include "shaders/common.h"
#include "shaders/gemm_f16.h"
#include "shaders/gemm_q4_gemm.h"
#include "shaders/gemm_q4_swiglu.h"
#include "shaders/gemm_q4_f16a.h"
#include "shaders/attn_rope.h"
#include "shaders/flash_gqa_fp32.h"
#include "shaders/flash_gqa_h16_d64.h"
#include "shaders/flash_gqa_h16_d128.h"
#include "shaders/flash_gqa_seqfma.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static kont_metal_runtime_t g_metal_rt;
static dispatch_once_t      g_metal_once;

id<MTLComputePipelineState> kont_metal_compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name) {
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
    if (memcmp(bufMma.contents, bufSeq.contents, (size_t)splits * N * sizeof(float)) != 0) return 0;

    /* Phase 13: also verify bank-conflict-free seqfma FlashGQA D=128 matches
     * hardware `simdgroup_half8x8` MMA `1row_d128` bit-for-bit (`memcmp == 0`). */
    const uint32_t H = 1024u, KV = 128u, n_heads = 8u, n_kv = 1u, D = 128u;
    const uint32_t tpb = 16u, n_blks = 4u, fsplits = KONT_FLASH_FAST_SPLITS;
    const uint32_t blk_stride = 2u * tpb * KV;
    size_t sp_o_bytes = (size_t)fsplits * H * sizeof(float);
    size_t sp_ms_bytes = (size_t)fsplits * n_heads * 2u * sizeof(float);
    id<MTLBuffer> bQ   = [rt->device newBufferWithLength:(size_t)H * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bSl  = [rt->device newBufferWithLength:(size_t)n_blks * blk_stride * sizeof(__fp16) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bPT  = [rt->device newBufferWithLength:(size_t)n_blks * sizeof(int32_t) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bPos = [rt->device newBufferWithLength:sizeof(uint32_t) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bO0  = [rt->device newBufferWithLength:sp_o_bytes options:MTLResourceStorageModeShared];
    id<MTLBuffer> bM0  = [rt->device newBufferWithLength:sp_ms_bytes options:MTLResourceStorageModeShared];
    id<MTLBuffer> bO1  = [rt->device newBufferWithLength:sp_o_bytes options:MTLResourceStorageModeShared];
    id<MTLBuffer> bM1  = [rt->device newBufferWithLength:sp_ms_bytes options:MTLResourceStorageModeShared];
    if (!bQ || !bSl || !bPT || !bPos || !bO0 || !bM0 || !bO1 || !bM1) return 0;

    float *qp = (float *)bQ.contents;
    for (uint32_t i = 0u; i < H; ++i) {
        rng = rng * 1664525u + 1013904223u;
        qp[i] = (((float)(rng & 0xFFFFu) / 32768.0f) - 1.0f) * 0.75f;
    }
    __fp16 *sp = (__fp16 *)bSl.contents;
    for (uint32_t i = 0u; i < n_blks * blk_stride; ++i) {
        rng = rng * 1664525u + 1013904223u;
        sp[i] = (__fp16)((((float)(rng & 0xFFFFu) / 32768.0f) - 1.0f) * 0.5f);
    }
    int32_t *ptp = (int32_t *)bPT.contents;
    for (uint32_t i = 0u; i < n_blks; ++i) ptp[i] = (int32_t)i;
    *(uint32_t *)bPos.contents = n_blks * tpb - 5u;
    memset(bO0.contents, 0, sp_o_bytes); memset(bM0.contents, 0, sp_ms_bytes);
    memset(bO1.contents, 0, sp_o_bytes); memset(bM1.contents, 0, sp_ms_bytes);

    host_rope_params_t rp = {1u, H, KV, n_heads, n_kv, D, 0u, tpb, blk_stride, n_blks, 0u, 1u, 1000000.0f};
    id<MTLCommandBuffer> cb2 = [rt->queue commandBuffer];
    id<MTLComputeCommandEncoder> e2 = [cb2 computeCommandEncoder];
    [e2 setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_d128];
    [e2 setBuffer:bQ offset:0 atIndex:0]; [e2 setBuffer:bSl offset:0 atIndex:1];
    [e2 setBuffer:bPT offset:0 atIndex:2]; [e2 setBuffer:bPos offset:0 atIndex:3];
    [e2 setBuffer:bO0 offset:0 atIndex:4]; [e2 setBuffer:bM0 offset:0 atIndex:5];
    [e2 setBytes:&rp length:sizeof(rp) atIndex:6];
    [e2 dispatchThreadgroups:MTLSizeMake(n_kv, 1, fsplits) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

    [e2 setComputePipelineState:rt->pso_flash_gqa_h16_s32_1row_4sg_seqfma_d128];
    [e2 setBuffer:bQ offset:0 atIndex:0]; [e2 setBuffer:bSl offset:0 atIndex:1];
    [e2 setBuffer:bPT offset:0 atIndex:2]; [e2 setBuffer:bPos offset:0 atIndex:3];
    [e2 setBuffer:bO1 offset:0 atIndex:4]; [e2 setBuffer:bM1 offset:0 atIndex:5];
    [e2 setBytes:&rp length:sizeof(rp) atIndex:6];
    [e2 dispatchThreadgroups:MTLSizeMake(n_kv, 1, fsplits) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    [e2 endEncoding];
    [cb2 commit];
    [cb2 waitUntilCompleted];
    return (memcmp(bO0.contents, bO1.contents, sp_o_bytes) == 0 &&
            memcmp(bM0.contents, bM1.contents, sp_ms_bytes) == 0) ? 1 : 0;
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
                kKontinuumMslCommonPart,
                kKontinuumMslF16GemmPart,
                kKontinuumMslQ4GemmPart,
                kKontinuumMslQ4SwigluPart,
                kKontinuumMslQ4F16aPart,
                kKontinuumMslAttnPart,
                kKontinuumMslFlashGqaFp32Part,
                kKontinuumMslFlashGqaH16D64Part,
                kKontinuumMslFlashGqaH16D128Part,
                kKontinuumMslFlashGqaSeqfmaPart,
            ] componentsJoinedByString:@"\n"];
            NSError *err = nil;
            id<MTLLibrary> lib = [dev newLibraryWithSource:fullSrc options:opts error:&err];
            if (!lib) {
                fprintf(stderr, "kontinuum_metal: MSL compile error: %s\n",
                        err ? [[err localizedDescription] UTF8String] : "unknown");
                return;
            }

            g_metal_rt.device                     = dev;
            g_metal_rt.queue                      = q;
            g_metal_rt.wake_event                 = [dev newSharedEvent];
            dispatch_queue_attr_t wake_attr       = dispatch_queue_attr_make_with_qos_class(
                                                        DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
            dispatch_queue_t wake_q               = dispatch_queue_create("kontinuum.metal.wake", wake_attr);
            g_metal_rt.wake_listener              = (g_metal_rt.wake_event && wake_q)
                                                    ? [[MTLSharedEventListener alloc] initWithDispatchQueue:wake_q]
                                                    : nil;
            atomic_init(&g_metal_rt.wake_seq, 0ULL);
            g_metal_rt.pso_embed                  = kont_metal_compile_pso(dev, lib, @"kont_msl_embed_gather");
            g_metal_rt.pso_embed_f16              = kont_metal_compile_pso(dev, lib, @"kont_msl_embed_gather_f16");
            g_metal_rt.pso_embed_q4               = kont_metal_compile_pso(dev, lib, @"kont_msl_embed_gather_q4");
            g_metal_rt.pso_f32_to_f16             = kont_metal_compile_pso(dev, lib, @"kont_msl_f32_to_f16");
            g_metal_rt.pso_rmsnorm_0ulp           = kont_metal_compile_pso(dev, lib, @"kont_msl_rmsnorm_0ulp");
            g_metal_rt.pso_rmsnorm_f16a_0ulp      = kont_metal_compile_pso(dev, lib, @"kont_msl_rmsnorm_f16a_0ulp");
            g_metal_rt.pso_splitk_res_rmsnorm_f16a_0ulp = kont_metal_compile_pso(dev, lib, @"kont_msl_splitk_res_rmsnorm_f16a_0ulp");
            g_metal_rt.pso_splitk_res_rmsnorm_f32_0ulp  = kont_metal_compile_pso(dev, lib, @"kont_msl_splitk_res_rmsnorm_f32_0ulp");
            g_metal_rt.pso_gemm_0ulp              = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_0ulp");
            g_metal_rt.pso_gemv_f16_0ulp          = kont_metal_compile_pso(dev, lib, @"kont_msl_gemv_f16_0ulp");
            g_metal_rt.pso_gemm_f16_8x32          = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_8x32");
            g_metal_rt.pso_gemm_f16_8x64          = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_8x64");
            g_metal_rt.pso_gemm_f16_16x64         = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_16x64");
            g_metal_rt.pso_gemm_f16_32x64         = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_32x64");
            g_metal_rt.pso_gemm_f16_64x64         = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_64x64");
            g_metal_rt.pso_gemm_f16_64x64_dirA    = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_f16_0ulp_64x64_dirA");
            g_metal_rt.pso_lm_head_sparse_f16     = kont_metal_compile_pso(dev, lib, @"kont_msl_lm_head_sparse_f16");
            g_metal_rt.pso_lm_head_sparse_q4      = kont_metal_compile_pso(dev, lib, @"kont_msl_lm_head_sparse_q4");
            g_metal_rt.pso_gemv_q4_0ulp           = kont_metal_compile_pso(dev, lib, @"kont_msl_gemv_q4_0ulp");
            g_metal_rt.pso_gemv_q4_0ulp_b4        = kont_metal_compile_pso(dev, lib, @"kont_msl_gemv_q4_0ulp_b4");
            g_metal_rt.pso_splitk_reduce          = kont_metal_compile_pso(dev, lib, @"kont_msl_splitk_reduce");
            g_metal_rt.pso_gemm_q4_8sg_8x64       = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_8sg_8x64");
            g_metal_rt.pso_gemm_q4_1sg_8x16       = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_1sg_8x16");
            g_metal_rt.pso_gemm_q4_1sg_8x16_f16a  = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_1sg_8x16_f16a");
            g_metal_rt.pso_gate_up_swiglu_q4_1sg_8x8 = kont_metal_compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_1sg_8x8");
            g_metal_rt.pso_gate_up_swiglu_q4_8x64 = kont_metal_compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_8sg_8x64");
            g_metal_rt.pso_gate_up_swiglu_q4_32x64= kont_metal_compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_32x64");
            g_metal_rt.pso_gate_up_swiglu_q4_64x64= kont_metal_compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_64x64");
            g_metal_rt.pso_gate_up_swiglu_q4_64x32_f16a = kont_metal_compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_64x32_f16a");
            g_metal_rt.pso_gemm_q4_8x32           = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_8x32");
            g_metal_rt.pso_gemm_q4_8x64           = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_8x64");
            g_metal_rt.pso_gemm_q4_16x64          = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_16x64");
            g_metal_rt.pso_gemm_q4_32x64          = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_32x64");
            g_metal_rt.pso_gemm_q4_64x64          = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_64x64");
            g_metal_rt.pso_gemm_q4_64x64_f16a     = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_64x64_f16a");
            g_metal_rt.pso_gemm_q4_4sg_64x64_bk64_f16a = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_4sg_64x64_bk64_f16a");
            g_metal_rt.pso_gemv_q4_seqfma_b1_f16a = kont_metal_compile_pso(dev, lib, @"kont_msl_gemv_q4_0ulp_seqfma_b1_f16a");
            g_metal_rt.pso_gate_up_swiglu_q4_seqfma_b1_f16io = kont_metal_compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_seqfma_b1_f16io");
            g_metal_rt.pso_gate_up_swiglu_q4_1sg_8x16_f16io  = kont_metal_compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_1sg_8x16_f16io");
            g_metal_rt.pso_gate_up_swiglu_q4_64x32_f16io     = kont_metal_compile_pso(dev, lib, @"kont_msl_gate_up_swiglu_q4_0ulp_64x32_f16io");
            g_metal_rt.pso_rope_scatter           = kont_metal_compile_pso(dev, lib, @"kont_msl_rope_kv_scatter");
            g_metal_rt.pso_rope_scatter_f16       = kont_metal_compile_pso(dev, lib, @"kont_msl_rope_kv_scatter_f16");
            g_metal_rt.pso_paged_gqa              = kont_metal_compile_pso(dev, lib, @"kont_msl_paged_cow_gqa");
            g_metal_rt.pso_paged_gqa_f16          = kont_metal_compile_pso(dev, lib, @"kont_msl_paged_cow_gqa_f16");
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
            g_metal_rt.pso_flash_gqa_h16_s32_1row_4sg_seqfma_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_1row_4sg_seqfma_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_cow8_d64  = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_cow8_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_2slab_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_2slab_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_merge_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_merge_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_merge_f16a_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_merge_f16a_d64", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_1row_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_1row_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_1row_4sg_seqfma_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_1row_4sg_seqfma_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_cow2_8sg_seqfma_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_cow2_8sg_seqfma_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_cow8_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_cow8_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_cow4_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_cow4_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_uni_d128  = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_uni_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_uni4_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_uni4_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_merge_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_merge_d128", false, KONT_FLASH_FAST_SPLITS);
            g_metal_rt.pso_flash_gqa_h16_s32_merge_f16a_d128 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_h16_s32_merge_f16a_d128", false, KONT_FLASH_FAST_SPLITS);
            if ([dev.name isEqualToString:@"Apple M2 Pro"]) {
                g_metal_rt.pso_gemm_f16_strict_tile = kont_metal_compile_pso(dev, lib, @"kont_msl_gemm_f16_strict_tile");
                g_metal_rt.pso_pack_gate_up = kont_metal_compile_pso(dev, lib, @"kont_msl_pack_gate_up");
                g_metal_rt.pso_gate_up_strict = kont_metal_compile_pso(dev, lib, @"kont_msl_gate_up_strict");
                g_metal_rt.pso_flash_strict_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d64", true, KONT_FLASH_STRICT_SPLITS);
                g_metal_rt.pso_flash_strict_1row_d64 = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d64", true, KONT_FLASH_STRICT_SPLITS);
                g_metal_rt.pso_flash_strict_merge = compile_flash_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_merge", true, KONT_FLASH_STRICT_SPLITS);
            }
            g_metal_rt.pso_residual_add           = kont_metal_compile_pso(dev, lib, @"kont_msl_residual_add");
            g_metal_rt.pso_swiglu                 = kont_metal_compile_pso(dev, lib, @"kont_msl_swiglu");
            g_metal_rt.pso_bitset_argmax          = kont_metal_compile_pso(dev, lib, @"kont_msl_bitset_argmax");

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
                !g_metal_rt.pso_flash_gqa_h16_s32_1row_d64 || !g_metal_rt.pso_flash_gqa_h16_s32_1row_4sg_seqfma_d64 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_cow8_d64 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_2slab_d64 || !g_metal_rt.pso_flash_gqa_h16_s32_merge_d64 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_merge_f16a_d64 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_1row_d128 || !g_metal_rt.pso_flash_gqa_h16_s32_1row_4sg_seqfma_d128 ||
                !g_metal_rt.pso_flash_gqa_h16_s32_cow2_8sg_seqfma_d128 || !g_metal_rt.pso_flash_gqa_h16_s32_cow8_d128 ||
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

#endif /* KONT_ENABLE_METAL && __APPLE__ */
