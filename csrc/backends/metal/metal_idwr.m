/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Fused Single-CB `OP_SET_INTERACT_DECIDE` Runtime
 * (`csrc/backends/metal/metal_idwr.m`, REQ-IDWR-1):
 *   Consumes single-source CST-generated `shaders_idwr.gen.h`
 *   (`kont_msl_idwr_option_interact_decide_0ulp`, 0 B threadgroup SRAM,
 *   96 B <= 128 B compact unified writeback, zero hand-written Metal shaders).
 *   Supports zero-extra-CB-submit encoding onto an already-open
 *   `MTLComputeCommandEncoder` inside `CB_BEGIN..CB_END`.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "kont_idwr.h"
#include "kont_plan_bytecode.h"
#include "shaders_idwr.gen.h"

uint64_t kont_metal_idwr_shader_digest(void) {
    return kKontinuumAstDigestIdwr;
}

typedef struct {
    id<MTLDevice>               device;
    id<MTLCommandQueue>         queue;
    id<MTLComputePipelineState> pso_interact;
    id<MTLComputePipelineState> pso_fused_gather;
    int32_t                     ready;
} kont_metal_idwr_state_t;

static kont_metal_idwr_state_t g_idwr_metal;
static dispatch_once_t         g_idwr_metal_once;

static kont_metal_idwr_state_t *idwr_metal_ensure_state(void) {
    dispatch_once(&g_idwr_metal_once, ^{
        @autoreleasepool {
            id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
            if (!dev) return;
            id<MTLCommandQueue> q = [dev newCommandQueue];
            if (!q) return;

            NSError *err = nil;
            NSString *src = [@[
                @"#include <metal_stdlib>\nusing namespace metal;\n",
                kKontinuumMslIdwrPart
            ] componentsJoinedByString:@""];
            MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
            id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
            if (!lib) return;
            id<MTLFunction> fn = [lib newFunctionWithName:@"kont_msl_idwr_option_interact_decide_0ulp"];
            if (!fn) return;
            id<MTLComputePipelineState> pso = [dev newComputePipelineStateWithFunction:fn error:&err];
            if (!pso) return;
            id<MTLFunction> fn_fg = [lib newFunctionWithName:@"kont_msl_idwr_fused_gather_decide_0ulp"];
            if (!fn_fg) return;
            id<MTLComputePipelineState> pso_fg = [dev newComputePipelineStateWithFunction:fn_fg error:&err];
            if (!pso_fg) return;

            g_idwr_metal.device           = dev;
            g_idwr_metal.queue            = q;
            g_idwr_metal.pso_interact     = pso;
            g_idwr_metal.pso_fused_gather = pso_fg;
            g_idwr_metal.ready            = 1;
        }
    });
    return g_idwr_metal.ready ? &g_idwr_metal : NULL;
}

/* Encode `KONT_PLAN_OP_SET_INTERACT_DECIDE` directly onto an already-open
 * `MTLComputeCommandEncoder` (0 extra CB submit, K simdgroups in parallel,
 * 160 B static threadgroup SRAM, algebraic projection fusion). */
int32_t kont_metal_idwr_encode_fused(void *enc_ptr,
                                     uint32_t num_options,
                                     void *buf_opt_h,
                                     void *buf_q,
                                     void *buf_k,
                                     void *buf_v,
                                     void *buf_head_w,
                                     void *buf_head_bias,
                                     void *buf_meta,
                                     void *buf_out_probs,
                                     void *buf_out_meta) {
    kont_metal_idwr_state_t *st = idwr_metal_ensure_state();
    if (!st || !enc_ptr || num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS) return 0;
    id<MTLComputeCommandEncoder> enc = (__bridge id<MTLComputeCommandEncoder>)enc_ptr;
    [enc setComputePipelineState:st->pso_interact];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_opt_h     offset:0 atIndex:0];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_q         offset:0 atIndex:1];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_k         offset:0 atIndex:2];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_v         offset:0 atIndex:3];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_head_w    offset:0 atIndex:4];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_head_bias offset:0 atIndex:5];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_meta      offset:0 atIndex:6];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_out_probs offset:0 atIndex:7];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_out_meta  offset:0 atIndex:8];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1)
        threadsPerThreadgroup:MTLSizeMake((NSUInteger)(32u * num_options), 1, 1)];
    return 1;
}

/* REQ-IDWR-10: Encode 1-kernel Zero-Intermediate Fused `buf_X` Gather + `W_v^T*w_head` Fold
 * directly onto an already-open `MTLComputeCommandEncoder` (0 W_v GEMM, 0 Q/K/V DRAM buffers). */
int32_t kont_metal_idwr_encode_fused_gather(void *enc_ptr,
                                            uint32_t num_options,
                                            void *buf_x,
                                            void *buf_terminal_nodes,
                                            void *buf_wqt,
                                            void *buf_wkt,
                                            void *buf_head_w,
                                            void *buf_wv_eff,
                                            void *buf_head_bias,
                                            void *buf_meta,
                                            void *buf_out_probs,
                                            void *buf_out_meta) {
    kont_metal_idwr_state_t *st = idwr_metal_ensure_state();
    if (!st || !enc_ptr || num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS) return 0;
    id<MTLComputeCommandEncoder> enc = (__bridge id<MTLComputeCommandEncoder>)enc_ptr;
    [enc setComputePipelineState:st->pso_fused_gather];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_x              offset:0 atIndex:0];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_terminal_nodes offset:0 atIndex:1];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_wqt            offset:0 atIndex:2];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_wkt            offset:0 atIndex:3];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_head_w         offset:0 atIndex:4];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_wv_eff         offset:0 atIndex:5];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_head_bias      offset:0 atIndex:6];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_meta           offset:0 atIndex:7];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_out_probs      offset:0 atIndex:8];
    [enc setBuffer:(__bridge id<MTLBuffer>)buf_out_meta       offset:0 atIndex:9];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1)
        threadsPerThreadgroup:MTLSizeMake((NSUInteger)(32u * num_options), 1, 1)];
    return 1;
}

typedef struct {
    uint32_t num_options;
    uint32_t probe_layer;
    uint32_t stop_at_probe;
    void    *buf_terminal_nodes;
    void    *buf_wqt;
    void    *buf_wkt;
    void    *buf_head_w;
    void    *buf_wv_eff;
    void    *buf_head_bias;
    void    *buf_meta;
    void    *buf_out_probs;
    void    *buf_out_meta;
} kont_metal_idwr_ext_t;

/* Direct Plan-VM dispatch hook invoked by `metal_hybrid_ssm.m` & `metal_mla_moe.m`. */
int32_t kont_metal_idwr_vm_dispatch(void *idwr_ext_ptr,
                                    void *enc_ptr,
                                    void *buf_x_ptr,
                                    uint32_t layer,
                                    const void *plan_op_ptr) {
    if (!idwr_ext_ptr || !enc_ptr || !buf_x_ptr) return KONT_PLAN_VM_ERR;
    const kont_metal_idwr_ext_t *ie = (const kont_metal_idwr_ext_t *)idwr_ext_ptr;
    const kont_plan_op_t *op = (const kont_plan_op_t *)plan_op_ptr;
    uint32_t k = (op && op->param0 >= KONT_IDWR_MIN_OPTIONS && op->param0 <= KONT_IDWR_MAX_OPTIONS)
        ? (uint32_t)op->param0 : ie->num_options;
    if (!kont_metal_idwr_encode_fused_gather(enc_ptr, k, buf_x_ptr,
            ie->buf_terminal_nodes, ie->buf_wqt, ie->buf_wkt, ie->buf_head_w,
            ie->buf_wv_eff, ie->buf_head_bias, ie->buf_meta,
            ie->buf_out_probs, ie->buf_out_meta)) {
        return KONT_PLAN_VM_ERR;
    }
    if (ie->stop_at_probe != 0u && layer + 1u == ie->probe_layer) {
        return KONT_PLAN_VM_STOP;
    }
    return KONT_PLAN_VM_CONT;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
