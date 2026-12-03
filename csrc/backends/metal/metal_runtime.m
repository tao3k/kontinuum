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
#include "shaders_dequant_traits.h"
#include "shaders_quant_ext.h"
#include "shaders_fused_ext.h"
#include "shaders_decode_fast.h"
#include "shaders_ptq1_fast.h"
#include "shaders_q2t.h"
#include "shaders_ptq1_b1_fast.h"
#include "shaders_fused_p3.h"
#include "shaders_p3b_decode.h"
#include "shaders_lineage_gqa.h"
#include "shaders_p3c_decode_bw.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static kont_metal_runtime_t g_metal_rt;
static dispatch_once_t      g_metal_once;

@implementation KontMetalFence
- (instancetype)initWithTicket:(kont_exec_ticket_t)ticket wakeFd:(int32_t)wakeFd {
    if ((self = [super init])) {
        _ticket = ticket;
        _wakeFd = wakeFd;
        atomic_init(&_signaled, 0);
        _done = dispatch_semaphore_create(0);
        if (!_done) return nil;
    }
    return self;
}

- (int32_t)isSignaled {
    return atomic_load_explicit(&_signaled, memory_order_acquire);
}

- (void)signalDoneOnce {
    if (atomic_exchange_explicit(&_signaled, 1, memory_order_acq_rel) == 0) {
        dispatch_semaphore_signal(_done);
        int32_t fd = _wakeFd;
        if (fd >= 0) {
            uint8_t byte = 1u;
            ssize_t wr = write(fd, &byte, 1u);
            (void)wr;
        }
    }
}
@end

id<MTLComputePipelineState> kont_metal_compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name) {
    NSError *err = nil;
    id<MTLFunction> fn = [lib newFunctionWithName:name];
    if (!fn) return nil;
    return [dev newComputePipelineStateWithFunction:fn error:&err];
}

static inline id<MTLComputePipelineState> compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name) {
    return kont_metal_compile_pso(dev, lib, name);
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
                kKontinuumMslDequantTraitsPart,
                kKontinuumMslQuantExtPart,
                kKontinuumMslFusedExtPart,
                kKontinuumMslDecodeFastPart,
                kKontinuumMslPtq1FastPart,
                kKontinuumMslQ2tPart,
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
            g_metal_rt.pso_embed_mxfp4               = compile_pso(dev, lib, @"kont_msl_embed_gather_mxfp4");
            g_metal_rt.pso_embed_ptq1_0              = compile_pso(dev, lib, @"kont_msl_embed_gather_ptq1_0");
            g_metal_rt.pso_f32_to_f16                = compile_pso(dev, lib, @"kont_msl_f32_to_f16");
            g_metal_rt.pso_rmsnorm_0ulp              = compile_pso(dev, lib, @"kont_msl_rmsnorm_0ulp");
            g_metal_rt.pso_residual_add_rmsnorm_0ulp = compile_pso(dev, lib, @"kont_msl_residual_add_rmsnorm_0ulp");
            g_metal_rt.pso_head_rmsnorm_0ulp         = compile_pso(dev, lib, @"kont_msl_head_rmsnorm_0ulp");
            g_metal_rt.pso_gemm_0ulp                 = compile_pso(dev, lib, @"kont_msl_gemm_0ulp");
            g_metal_rt.pso_gemv_f16_0ulp             = compile_pso(dev, lib, @"kont_msl_gemv_f16_0ulp");
            {
                static NSString *const ext_names[7]    = {@"bf16", @"fp8_e4m3", @"q8_0", @"q4_k", @"q6_k", @"mxfp4", @"ptq1_0"};
                static NSString *const tile_names[5]   = {@"1sg_8x16", @"8x32", @"16x64", @"32x64", @"64x64"};
                static NSString *const swiglu_names[2] = {@"8x32", @"16x64"};
                static NSString *const multi_names[3]  = {@"8x32", @"16x64", @"32x64"};
                for (int ei = 0; ei < 7; ++ei) {
                    for (int ti = 0; ti < 5; ++ti) {
                        NSString *kname = [NSString stringWithFormat:@"kont_msl_gemm_%@_tiled_%@", ext_names[ei], tile_names[ti]];
                        g_metal_rt.pso_ext_tiled[ei][ti] = compile_pso(dev, lib, kname);
                    }
                    for (int si = 0; si < 2; ++si) {
                        NSString *s_name = [NSString stringWithFormat:@"kont_msl_ext_fused_swiglu_%@_%@", ext_names[ei], swiglu_names[si]];
                        g_metal_rt.pso_ext_fused_swiglu[ei][si] = compile_pso(dev, lib, s_name);
                    }
                    for (int fi = 0; fi < 3; ++fi) {
                        NSString *m_name = [NSString stringWithFormat:@"kont_msl_ext_fused_multi_%@_%@", ext_names[ei], multi_names[fi]];
                        g_metal_rt.pso_ext_fused_multi[ei][fi] = compile_pso(dev, lib, m_name);
                    }
                    g_metal_rt.pso_ext_64x64_dirA[ei]  = compile_pso(dev, lib, [NSString stringWithFormat:@"kont_msl_gemm_%@_tiled_64x64_dirA", ext_names[ei]]);
                    g_metal_rt.pso_ext_fast_gemv[ei]   = compile_pso(dev, lib, [NSString stringWithFormat:@"kont_msl_fast_gemv_%@", ext_names[ei]]);
                    g_metal_rt.pso_ext_fast_swiglu[ei] = compile_pso(dev, lib, [NSString stringWithFormat:@"kont_msl_fast_fused_swiglu_%@", ext_names[ei]]);
                    g_metal_rt.pso_ext_fast_multi[ei]  = compile_pso(dev, lib, [NSString stringWithFormat:@"kont_msl_fast_fused_multi_%@", ext_names[ei]]);
                }
                static NSString *const ptq1_sfxs[3] = {@"b1", @"b4", @"b8"};
                for (int pi = 0; pi < 3; ++pi) {
                    g_metal_rt.pso_ptq1_fast[pi]              = compile_pso(dev, lib, [NSString stringWithFormat:@"kont_msl_gemm_ptq1_0_fast_%@", ptq1_sfxs[pi]]);
                    g_metal_rt.pso_ptq1_fused_swiglu_fast[pi] = compile_pso(dev, lib, [NSString stringWithFormat:@"kont_msl_ext_fused_swiglu_ptq1_0_fast_%@", ptq1_sfxs[pi]]);
                    g_metal_rt.pso_ptq1_fused_multi_fast[pi]  = compile_pso(dev, lib, [NSString stringWithFormat:@"kont_msl_ext_fused_multi_ptq1_0_fast_%@", ptq1_sfxs[pi]]);
                }
                g_metal_rt.pso_ptq1_amx_half_8x16       = compile_pso(dev, lib, @"kont_msl_ptq1_amx_half_8x16");
                g_metal_rt.pso_ptq1_amx_half_16x64      = compile_pso(dev, lib, @"kont_msl_ptq1_amx_half_16x64");
                g_metal_rt.pso_ptq1_amx_half_64x64      = compile_pso(dev, lib, @"kont_msl_ptq1_amx_half_64x64");
                g_metal_rt.pso_ptq1_amx_half_64x64_dirA = compile_pso(dev, lib, @"kont_msl_ptq1_amx_half_64x64_dirA");
                g_metal_rt.pso_ptq1_to_q2t_repack       = compile_pso(dev, lib, @"kont_msl_ptq1_to_q2t_repack");
                g_metal_rt.pso_f32_to_f16_pad           = compile_pso(dev, lib, @"kont_msl_f32_to_f16_pad");
                g_metal_rt.pso_q2t_gemv_b1_nr2          = compile_pso(dev, lib, @"kont_msl_q2t_gemv_b1_nr2");
                g_metal_rt.pso_q2t_gemv_b1_nr4          = compile_pso(dev, lib, @"kont_msl_q2t_gemv_b1_nr4");
                g_metal_rt.pso_q2t_gemm_0ulp_b4         = compile_pso(dev, lib, @"kont_msl_q2t_gemm_0ulp_b4");
                g_metal_rt.pso_q2t_fused_swiglu_b1      = compile_pso(dev, lib, @"kont_msl_q2t_fused_swiglu_b1");
                g_metal_rt.pso_q2t_fused_swiglu_0ulp_b4 = compile_pso(dev, lib, @"kont_msl_q2t_fused_swiglu_0ulp_b4");
                g_metal_rt.pso_q2t_fused_multi_b1       = compile_pso(dev, lib, @"kont_msl_q2t_fused_multi_b1");
                g_metal_rt.pso_q2t_amx_8x64_dirA        = compile_pso(dev, lib, @"kont_msl_q2t_amx_8x64_dirA");
                g_metal_rt.pso_q2t_amx_64x64_dirA       = compile_pso(dev, lib, @"kont_msl_q2t_amx_64x64_dirA");
                g_metal_rt.pso_q2t_amx_8x16_bk64_1sg    = compile_pso(dev, lib, @"kont_msl_q2t_amx_8x16_bk64_1sg");
                g_metal_rt.pso_q2t_amx_16x16_bk64_1sg   = compile_pso(dev, lib, @"kont_msl_q2t_amx_16x16_bk64_1sg");

                /* Dedicated FastCommodity-only library (`fastMathEnabled = YES`) for Wave B4
                 * B=1 TG-LUT roofline kernels; Audit0ULP never dispatches PSOs from `fastLib`. */
                MTLCompileOptions *fastOpts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
                fastOpts.fastMathEnabled = YES;
#pragma clang diagnostic pop
                NSError *fastErr = nil;
                id<MTLLibrary> fastLib = [dev newLibraryWithSource:kKontinuumMslPtq1B1FastPart options:fastOpts error:&fastErr];
                if (fastLib) {
                    g_metal_rt.pso_q2t_gemv_b1_tglut_4sg_nr2          = compile_pso(dev, fastLib, @"kont_msl_q2t_gemv_b1_tglut_4sg_nr2");
                    g_metal_rt.pso_q2t_gemv_b1_tglut_2sg_nr4          = compile_pso(dev, fastLib, @"kont_msl_q2t_gemv_b1_tglut_2sg_nr4");
                    g_metal_rt.pso_q2t_fused_swiglu_b1_tglut_4sg_nr4  = compile_pso(dev, fastLib, @"kont_msl_q2t_fused_swiglu_b1_tglut_4sg_nr4");
                    g_metal_rt.pso_q2t_fused_multi_b1_tglut_4sg_nr2   = compile_pso(dev, fastLib, @"kont_msl_q2t_fused_multi_b1_tglut_4sg_nr2");
                    g_metal_rt.pso_ptq1_gemv_b1_tglut_4sg_nr2         = compile_pso(dev, fastLib, @"kont_msl_ptq1_gemv_b1_tglut_4sg_nr2");
                    g_metal_rt.pso_ptq1_fused_swiglu_b1_tglut_4sg_nr2 = compile_pso(dev, fastLib, @"kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr2");
                    g_metal_rt.pso_ptq1_fused_multi_b1_tglut_4sg_nr2  = compile_pso(dev, fastLib, @"kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr2");
                    g_metal_rt.pso_q2t_gemm_bm4_tglut_4sg_nr2         = compile_pso(dev, fastLib, @"kont_msl_q2t_gemm_bm4_tglut_4sg_nr2");
                    g_metal_rt.pso_q2t_fused_swiglu_bm4_tglut_4sg_nr1 = compile_pso(dev, fastLib, @"kont_msl_q2t_fused_swiglu_bm4_tglut_4sg_nr1");
                } else {
                    fprintf(stderr, "kontinuum_metal: Wave B4 FastCommodity MSL compile error: %s\n",
                            fastErr ? [[fastErr localizedDescription] UTF8String] : "unknown");
                }
            }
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
            g_metal_rt.pso_rope_scatter_q8_0         = compile_pso(dev, lib, @"kont_msl_rope_kv_scatter_q8_0");
            g_metal_rt.pso_paged_gqa                 = compile_pso(dev, lib, @"kont_msl_paged_cow_gqa");
            g_metal_rt.pso_paged_gqa_f16             = compile_pso(dev, lib, @"kont_msl_paged_cow_gqa_f16");
            g_metal_rt.pso_paged_gqa_q8_0            = compile_pso(dev, lib, @"kont_msl_paged_cow_gqa_q8_0");
            g_metal_rt.pso_flash_gqa_f16_s8_d128     = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d128");
            g_metal_rt.pso_flash_gqa_f16_s8_d64      = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_d64");
            g_metal_rt.pso_flash_gqa_f16_s8_1row_d128 = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d128");
            g_metal_rt.pso_flash_gqa_f16_s8_1row_d64  = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_1row_d64");
            g_metal_rt.pso_flash_gqa_q8_s8_d128      = compile_pso(dev, lib, @"kont_msl_flash_gqa_q8_s8_d128");
            g_metal_rt.pso_flash_gqa_q8_s8_d64       = compile_pso(dev, lib, @"kont_msl_flash_gqa_q8_s8_d64");
            g_metal_rt.pso_flash_gqa_q8_s8_1row_d128 = compile_pso(dev, lib, @"kont_msl_flash_gqa_q8_s8_1row_d128");
            g_metal_rt.pso_flash_gqa_q8_s8_1row_d64  = compile_pso(dev, lib, @"kont_msl_flash_gqa_q8_s8_1row_d64");
            g_metal_rt.pso_flash_gqa_f16_s8_merge    = compile_pso(dev, lib, @"kont_msl_flash_gqa_f16_s8_merge");
            g_metal_rt.pso_flash_gqa_lineage_cow8_d128 = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_cow8_d128");
            g_metal_rt.pso_flash_gqa_lineage_cow8_d64  = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_cow8_d64");
            g_metal_rt.pso_flash_gqa_lineage_cow4_d128 = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_cow4_d128");
            g_metal_rt.pso_flash_gqa_lineage_cow4_d64  = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_cow4_d64");
            g_metal_rt.pso_flash_gqa_lineage_q8_cow8_d128 = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_q8_cow8_d128");
            g_metal_rt.pso_flash_gqa_lineage_q8_cow8_d64  = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_q8_cow8_d64");
            g_metal_rt.pso_flash_gqa_lineage_q8_cow4_d128 = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_q8_cow4_d128");
            g_metal_rt.pso_flash_gqa_lineage_q8_cow4_d64  = compile_pso(dev, lib, @"kont_msl_flash_gqa_lineage_q8_cow4_d64");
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

            int ext_tiled_ok = 1;
            for (int ei = 0; ei < 7; ++ei) {
                for (int ti = 0; ti < 5; ++ti) {
                    if (!g_metal_rt.pso_ext_tiled[ei][ti]) ext_tiled_ok = 0;
                }
                for (int si = 0; si < 2; ++si) {
                    if (!g_metal_rt.pso_ext_fused_swiglu[ei][si]) ext_tiled_ok = 0;
                }
                for (int fi = 0; fi < 3; ++fi) {
                    if (!g_metal_rt.pso_ext_fused_multi[ei][fi]) ext_tiled_ok = 0;
                }
                if (!g_metal_rt.pso_ext_64x64_dirA[ei] || !g_metal_rt.pso_ext_fast_gemv[ei] ||
                    !g_metal_rt.pso_ext_fast_swiglu[ei] || !g_metal_rt.pso_ext_fast_multi[ei]) {
                    ext_tiled_ok = 0;
                }
            }
            for (int pi = 0; pi < 3; ++pi) {
                if (!g_metal_rt.pso_ptq1_fast[pi] ||
                    !g_metal_rt.pso_ptq1_fused_swiglu_fast[pi] ||
                    !g_metal_rt.pso_ptq1_fused_multi_fast[pi]) ext_tiled_ok = 0;
            }
            if (!g_metal_rt.pso_ptq1_amx_half_8x16 || !g_metal_rt.pso_ptq1_amx_half_16x64 || !g_metal_rt.pso_ptq1_amx_half_64x64 ||
                !g_metal_rt.pso_ptq1_amx_half_64x64_dirA ||
                !g_metal_rt.pso_ptq1_to_q2t_repack || !g_metal_rt.pso_f32_to_f16_pad ||
                !g_metal_rt.pso_q2t_gemv_b1_nr2 || !g_metal_rt.pso_q2t_gemv_b1_nr4 ||
                !g_metal_rt.pso_q2t_gemm_0ulp_b4 || !g_metal_rt.pso_q2t_fused_swiglu_b1 ||
                !g_metal_rt.pso_q2t_fused_swiglu_0ulp_b4 || !g_metal_rt.pso_q2t_fused_multi_b1 ||
                !g_metal_rt.pso_q2t_amx_8x64_dirA || !g_metal_rt.pso_q2t_amx_64x64_dirA ||
                !g_metal_rt.pso_q2t_amx_8x16_bk64_1sg || !g_metal_rt.pso_q2t_amx_16x16_bk64_1sg ||
                !g_metal_rt.pso_q2t_gemv_b1_tglut_4sg_nr2 || !g_metal_rt.pso_q2t_gemv_b1_tglut_2sg_nr4 ||
                !g_metal_rt.pso_q2t_fused_swiglu_b1_tglut_4sg_nr4 || !g_metal_rt.pso_q2t_fused_multi_b1_tglut_4sg_nr2 ||
                !g_metal_rt.pso_ptq1_gemv_b1_tglut_4sg_nr2 || !g_metal_rt.pso_ptq1_fused_swiglu_b1_tglut_4sg_nr2 ||
                !g_metal_rt.pso_ptq1_fused_multi_b1_tglut_4sg_nr2 ||
                !g_metal_rt.pso_q2t_gemm_bm4_tglut_4sg_nr2 ||
                !g_metal_rt.pso_q2t_fused_swiglu_bm4_tglut_4sg_nr1) ext_tiled_ok = 0;

            if (!ext_tiled_ok ||
                !g_metal_rt.pso_embed || !g_metal_rt.pso_embed_f16 || !g_metal_rt.pso_embed_q4 ||
                !g_metal_rt.pso_embed_bf16 || !g_metal_rt.pso_embed_fp8_e4m3 || !g_metal_rt.pso_embed_q8_0 ||
                !g_metal_rt.pso_embed_q4_k || !g_metal_rt.pso_embed_q6_k || !g_metal_rt.pso_embed_mxfp4 ||
                !g_metal_rt.pso_embed_ptq1_0 ||
                !g_metal_rt.pso_f32_to_f16 || !g_metal_rt.pso_rmsnorm_0ulp || !g_metal_rt.pso_residual_add_rmsnorm_0ulp ||
                !g_metal_rt.pso_head_rmsnorm_0ulp ||
                !g_metal_rt.pso_gemm_0ulp || !g_metal_rt.pso_gemv_f16_0ulp ||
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
                !g_metal_rt.pso_rope_scatter || !g_metal_rt.pso_rope_scatter_f16 || !g_metal_rt.pso_rope_scatter_q8_0 ||
                !g_metal_rt.pso_paged_gqa || !g_metal_rt.pso_paged_gqa_f16 || !g_metal_rt.pso_paged_gqa_q8_0 ||
                !g_metal_rt.pso_flash_gqa_f16_s8_d128 || !g_metal_rt.pso_flash_gqa_f16_s8_d64 ||
                !g_metal_rt.pso_flash_gqa_f16_s8_1row_d128 || !g_metal_rt.pso_flash_gqa_f16_s8_1row_d64 ||
                !g_metal_rt.pso_flash_gqa_q8_s8_d128 || !g_metal_rt.pso_flash_gqa_q8_s8_d64 ||
                !g_metal_rt.pso_flash_gqa_q8_s8_1row_d128 || !g_metal_rt.pso_flash_gqa_q8_s8_1row_d64 ||
                !g_metal_rt.pso_flash_gqa_f16_s8_merge ||
                !g_metal_rt.pso_flash_gqa_lineage_cow8_d128 || !g_metal_rt.pso_flash_gqa_lineage_cow8_d64 ||
                !g_metal_rt.pso_flash_gqa_lineage_cow4_d128 || !g_metal_rt.pso_flash_gqa_lineage_cow4_d64 ||
                !g_metal_rt.pso_flash_gqa_lineage_q8_cow8_d128 || !g_metal_rt.pso_flash_gqa_lineage_q8_cow8_d64 ||
                !g_metal_rt.pso_flash_gqa_lineage_q8_cow4_d128 || !g_metal_rt.pso_flash_gqa_lineage_q8_cow4_d64 ||
                !g_metal_rt.pso_residual_add || !g_metal_rt.pso_swiglu ||
                !g_metal_rt.pso_fused_gate_up_swiglu_f16_1sg_8x8 ||
                !g_metal_rt.pso_fused_gate_up_swiglu_f16_8x32 || !g_metal_rt.pso_fused_gate_up_swiglu_f16_16x32 ||
                !g_metal_rt.pso_fused_gate_up_swiglu_q4_1sg_8x8 ||
                !g_metal_rt.pso_fused_gate_up_swiglu_q4_8x32 || !g_metal_rt.pso_fused_gate_up_swiglu_q4_32x32 ||
                !g_metal_rt.pso_fused_qkv_f16_1sg_8x8 || !g_metal_rt.pso_fused_qkv_q4_1sg_8x8 || !g_metal_rt.pso_fused_qkv_q4_8x32 ||
                !g_metal_rt.pso_bitset_argmax || !g_metal_rt.pso_gather_rows_f32) {
                return;
            }

            g_metal_rt.base_pso_rmsnorm_0ulp              = g_metal_rt.pso_rmsnorm_0ulp;
            g_metal_rt.base_pso_residual_add_rmsnorm_0ulp = g_metal_rt.pso_residual_add_rmsnorm_0ulp;
            g_metal_rt.base_pso_gemm_q4_8x64              = g_metal_rt.pso_gemm_q4_8x64;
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
            w_dtype == KONT_DTYPE_Q8_0 || w_dtype == KONT_DTYPE_Q4_K_M ||
            w_dtype == KONT_DTYPE_Q6_K || w_dtype == KONT_DTYPE_MXFP4 ||
            w_dtype == KONT_DTYPE_PTQ1_0) {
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
                                    (1u << KONT_DTYPE_Q8_0) | (1u << KONT_DTYPE_Q4_K_M) | (1u << KONT_DTYPE_Q6_K) |
                                    (1u << KONT_DTYPE_MXFP4) | (1u << KONT_DTYPE_PTQ1_0);
    return rt->ready;
}

static const float *kont_metal_plugin_logits_ptr(const void *ctx, uint32_t batch_idx) {
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)ctx;
    if (!mc || !mc->model || mc->last_logits_slot < 0 || (uint32_t)mc->last_logits_slot >= KONT_METAL_SLOTS) return NULL;
    const kont_metal_cmd_slot_t *sl = &mc->slots[mc->last_logits_slot];
    if (!sl->buf_logits) return NULL;
    uint32_t row = batch_idx;
    if (sl->logits_batch > 0u) {
        if (batch_idx >= sl->logits_batch || !sl->logits_row_map || sl->logits_row_map[batch_idx] < 0) return NULL;
        row = (uint32_t)sl->logits_row_map[batch_idx];
    }
    if (row >= sl->logits_cap) return NULL;
    return (const float *)sl->buf_logits.contents + (size_t)row * mc->model->vocab_size;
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
    .batch_logits_ptr    = kont_metal_plugin_logits_ptr,
    .verify_0ulp         = metal_verify_0ulp,
    .bench_bitset_152k   = metal_bench_bitset_152k,
    .gpu_timeline_stats  = kont_metal_plugin_gpu_timeline_stats,
    .gpu_timeline_reset  = kont_metal_plugin_gpu_timeline_reset,
    .set_wake_fd         = kont_metal_plugin_set_wake_fd,
    .ticket_status       = kont_metal_plugin_ticket_status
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
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_BF16,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_bf16_tiled",           1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_fp8_e4m3_tiled",       1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q8_0,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q8_0_tiled",           1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q4_K_M,   KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q4_k_tiled",           1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q6_K,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_q6_k_tiled",           1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_MXFP4,    KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_mxfp4_tiled",          1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_PTQ1_0,   KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_gemm_ptq1_0_tiled",         1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_ATTN,          KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_flash_gqa_f16_s8",              1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_SWIGLU,        KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_fused_gate_up_swiglu_f16_0ulp", 1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_SWIGLU,        KONT_DTYPE_Q4_0,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_fused_gate_up_swiglu_q4_0ulp",  1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_LM_HEAD,       KONT_DTYPE_F16,  KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_lm_head_f16_vec4_0ulp",         1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_LM_HEAD,       KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_msl_lm_head_q4_vec4_0ulp",          1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_BITSET_ARGMAX, KONT_DTYPE_F32,      KONT_DTYPE_F32, KONT_DTYPE_F32,  1u }, "kont_msl_bitset_argmax",                 1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F32,      KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_0ulp_kvq8",                1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_f16_0ulp_kvq8",            1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q4_0,     KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_q4_0ulp_kvq8",             1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_BF16,     KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_bf16_tiled_kvq8",          1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_fp8_tiled_kvq8",           1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q8_0,     KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_q8_0_tiled_kvq8",          1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q4_K_M,   KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_q4_k_tiled_kvq8",          1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q6_K,     KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_q6_k_tiled_kvq8",          1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_MXFP4,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_mxfp4_tiled_kvq8",         1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_PTQ1_0,   KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_gemm_ptq1_0_tiled_kvq8",        1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F32,      KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "kont_msl_gemm_0ulp_kvf16",               1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_F32,  1u }, "kont_msl_gemm_f16_0ulp_kvf32",           1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_GEMM,          KONT_DTYPE_Q4_0,     KONT_DTYPE_F32, KONT_DTYPE_F32,  1u }, "kont_msl_gemm_q4_0ulp_kvf32",            1u,  1u,  0u, 10u, NULL },
        { { KONT_BACKEND_METAL, KONT_OP_ATTN,          KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_msl_flash_gqa_q8_s8",               1u,  1u,  0u, 10u, NULL }
    };
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        kont_registry_register_kernel(&entries[i]);
    }
}



#endif /* KONT_ENABLE_METAL && __APPLE__ */
