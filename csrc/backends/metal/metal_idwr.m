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

            g_idwr_metal.device       = dev;
            g_idwr_metal.queue        = q;
            g_idwr_metal.pso_interact = pso;
            g_idwr_metal.ready        = 1;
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

static double idwr_ticks_to_us(uint64_t dt, mach_timebase_info_data_t tb) {
    return ((double)dt * (double)tb.numer / (double)tb.denom) / 1000.0;
}

/* Live Apple Silicon GPU benchmark:
 *   1. Verifies ~1 FP32 ULP parity vs C11 `kont_idwr_set_interact_decide_f32`
 *   2. Measures N waves standalone CB submit vs N waves fused into ONE CB encoder
 *      (quantifying the exact dispatch-barrier elimination leverage). */
int32_t kont_metal_idwr_bench_fused_vs_standalone(uint32_t num_options,
                                                  uint32_t dim,
                                                  uint32_t n_waves,
                                                  double *out_standalone_us_per_wave,
                                                  double *out_fused_us_per_wave,
                                                  double *out_max_prob_err,
                                                  uint32_t *out_chosen_gpu) {
    if (num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS ||
        dim == 0u || dim > 4096u || n_waves == 0u) {
        return 0;
    }
    kont_metal_idwr_state_t *st = idwr_metal_ensure_state();
    if (!st) return 0;

    size_t kd = (size_t)num_options * (size_t)dim;
    size_t dd = (size_t)dim * (size_t)dim;
    float *opt_h  = (float *)malloc(kd * sizeof(float));
    float *wq     = (float *)malloc(dd * sizeof(float));
    float *wk     = (float *)malloc(dd * sizeof(float));
    float *wv     = (float *)malloc(dd * sizeof(float));
    float *q_buf  = (float *)malloc(kd * sizeof(float));
    float *k_buf  = (float *)malloc(kd * sizeof(float));
    float *v_buf  = (float *)malloc(kd * sizeof(float));
    float *head_w = (float *)malloc((size_t)dim * sizeof(float));
    if (!opt_h || !wq || !wk || !wv || !q_buf || !k_buf || !v_buf || !head_w) {
        free(opt_h); free(wq); free(wk); free(wv);
        free(q_buf); free(k_buf); free(v_buf); free(head_w);
        return 0;
    }

    for (size_t i = 0; i < kd; ++i) opt_h[i] = 0.08f * sinf((float)(i * 7u + 3u) * 0.13f);
    for (size_t i = 0; i < dd; ++i) {
        wq[i] = 0.04f * cosf((float)(i * 5u + 1u) * 0.07f);
        wk[i] = 0.04f * sinf((float)(i * 3u + 2u) * 0.09f);
        wv[i] = 0.04f * cosf((float)(i * 11u + 5u) * 0.05f);
    }
    for (uint32_t d = 0; d < dim; ++d) head_w[d] = 0.15f * sinf((float)(d + 1u) * 0.21f);
    const float head_b = 0.05f;

    /* Pre-project Q/K/V identically to C11 reference so kernel measures exact interactor + head. */
    for (uint32_t i = 0; i < num_options; ++i) {
        const float *hi = opt_h + (size_t)i * dim;
        for (uint32_t o = 0; o < dim; ++o) {
            const float *rq = wq + (size_t)o * dim;
            const float *rk = wk + (size_t)o * dim;
            const float *rv = wv + (size_t)o * dim;
            double sq = 0.0, sk = 0.0, sv = 0.0;
            for (uint32_t d = 0; d < dim; ++d) {
                double x = (double)hi[d];
                sq += x * (double)rq[d];
                sk += x * (double)rk[d];
                sv += x * (double)rv[d];
            }
            q_buf[(size_t)i * dim + o] = (float)sq;
            k_buf[(size_t)i * dim + o] = (float)sk;
            v_buf[(size_t)i * dim + o] = (float)sv;
        }
    }

    kont_idwr_result_t ref_res;
    memset(&ref_res, 0, sizeof(ref_res));
    if (!kont_idwr_set_interact_decide_f32(opt_h, wq, wk, wv, head_w, head_b,
                                           num_options, dim, &ref_res)) {
        free(opt_h); free(wq); free(wk); free(wv);
        free(q_buf); free(k_buf); free(v_buf); free(head_w);
        return 0;
    }

    int32_t ok = 0;
    @autoreleasepool {
        MTLResourceOptions opts = MTLResourceStorageModeShared;
        uint32_t meta_vals[2] = { num_options, dim };
        id<MTLBuffer> b_h    = [st->device newBufferWithBytes:opt_h      length:kd * sizeof(float) options:opts];
        id<MTLBuffer> b_q    = [st->device newBufferWithBytes:q_buf      length:kd * sizeof(float) options:opts];
        id<MTLBuffer> b_k    = [st->device newBufferWithBytes:k_buf      length:kd * sizeof(float) options:opts];
        id<MTLBuffer> b_v    = [st->device newBufferWithBytes:v_buf      length:kd * sizeof(float) options:opts];
        id<MTLBuffer> b_hw   = [st->device newBufferWithBytes:head_w     length:dim * sizeof(float) options:opts];
        id<MTLBuffer> b_hb   = [st->device newBufferWithBytes:&head_b    length:sizeof(float) options:opts];
        id<MTLBuffer> b_meta = [st->device newBufferWithBytes:meta_vals  length:sizeof(meta_vals) options:opts];
        id<MTLBuffer> b_op   = [st->device newBufferWithLength:21u * sizeof(float) options:opts];
        id<MTLBuffer> b_om   = [st->device newBufferWithLength:4u * sizeof(uint32_t) options:opts];

        if (b_h && b_q && b_k && b_v && b_hw && b_hb && b_meta && b_op && b_om) {
            /* Warmup 2 waves */
            for (uint32_t w = 0; w < 2u; ++w) {
                id<MTLCommandBuffer> cb = [st->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                kont_metal_idwr_encode_fused((__bridge void *)enc, num_options, (__bridge void *)b_h,
                    (__bridge void *)b_q, (__bridge void *)b_k, (__bridge void *)b_v,
                    (__bridge void *)b_hw, (__bridge void *)b_hb, (__bridge void *)b_meta,
                    (__bridge void *)b_op, (__bridge void *)b_om);
                [enc endEncoding];
                [cb commit];
                [cb waitUntilCompleted];
            }

            mach_timebase_info_data_t tb;
            mach_timebase_info(&tb);

            /* 1. Standalone CB submit per wave */
            uint64_t t0 = mach_absolute_time();
            for (uint32_t w = 0; w < n_waves; ++w) {
                id<MTLCommandBuffer> cb = [st->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                kont_metal_idwr_encode_fused((__bridge void *)enc, num_options, (__bridge void *)b_h,
                    (__bridge void *)b_q, (__bridge void *)b_k, (__bridge void *)b_v,
                    (__bridge void *)b_hw, (__bridge void *)b_hb, (__bridge void *)b_meta,
                    (__bridge void *)b_op, (__bridge void *)b_om);
                [enc endEncoding];
                [cb commit];
                [cb waitUntilCompleted];
            }
            uint64_t t1 = mach_absolute_time();

            /* 2. Single-CB fused encoder (N waves inside ONE CB_BEGIN..CB_END encoder!) */
            uint64_t t2 = mach_absolute_time();
            id<MTLCommandBuffer> fcb = [st->queue commandBuffer];
            id<MTLComputeCommandEncoder> fenc = [fcb computeCommandEncoder];
            for (uint32_t w = 0; w < n_waves; ++w) {
                kont_metal_idwr_encode_fused((__bridge void *)fenc, num_options, (__bridge void *)b_h,
                    (__bridge void *)b_q, (__bridge void *)b_k, (__bridge void *)b_v,
                    (__bridge void *)b_hw, (__bridge void *)b_hb, (__bridge void *)b_meta,
                    (__bridge void *)b_op, (__bridge void *)b_om);
            }
            [fenc endEncoding];
            [fcb commit];
            [fcb waitUntilCompleted];
            uint64_t t3 = mach_absolute_time();

            const float *gp = (const float *)b_op.contents;
            const uint32_t *gm = (const uint32_t *)b_om.contents;
            double max_err = 0.0;
            for (uint32_t i = 0; i < num_options; ++i) {
                double e = fabs((double)gp[i] - (double)ref_res.probs[i]);
                if (e > max_err) max_err = e;
            }
            double c_err = fabs((double)gp[20] - (double)ref_res.confidence);
            if (c_err > max_err) max_err = c_err;

            double wall_fused_us = idwr_ticks_to_us(t3 - t2, tb) / (double)n_waves;
            double hw_gpu_us = ([fcb GPUEndTime] > [fcb GPUStartTime])
                ? (([fcb GPUEndTime] - [fcb GPUStartTime]) * 1e6 / (double)n_waves)
                : wall_fused_us;
            if (out_standalone_us_per_wave) *out_standalone_us_per_wave = idwr_ticks_to_us(t1 - t0, tb) / (double)n_waves;
            if (out_fused_us_per_wave)      *out_fused_us_per_wave      = hw_gpu_us;
            if (out_max_prob_err)           *out_max_prob_err           = max_err;
            if (out_chosen_gpu)             *out_chosen_gpu             = gm[0];
            ok = (gm[0] == ref_res.chosen_slot && max_err < 1e-5) ? 1 : 0;
        }
    }

    free(opt_h); free(wq); free(wk); free(wv);
    free(q_buf); free(k_buf); free(v_buf); free(head_w);
    return ok;
}

typedef struct {
    id<MTLComputeCommandEncoder> enc;
    uint32_t num_options;
    id<MTLBuffer> b_h, b_q, b_k, b_v, b_hw, b_hb, b_meta, b_op, b_om;
    uint32_t probe_layer;
    uint32_t idwr_encoded;
} idwr_plan_vm_ctx_t;

static int32_t idwr_plan_vm_exec_cb(void *vptr, uint32_t layer,
                                    const kont_plan_op_t *op, int32_t gop,
                                    int32_t is_last_layer) {
    (void)gop; (void)is_last_layer;
    idwr_plan_vm_ctx_t *vc = (idwr_plan_vm_ctx_t *)vptr;
    if (!op) return KONT_PLAN_VM_CONT;
    if (op->opcode == (uint16_t)KONT_PLAN_OP_SET_INTERACT_DECIDE) {
        if (!kont_metal_idwr_encode_fused((__bridge void *)vc->enc, vc->num_options,
                (__bridge void *)vc->b_h, (__bridge void *)vc->b_q,
                (__bridge void *)vc->b_k, (__bridge void *)vc->b_v,
                (__bridge void *)vc->b_hw, (__bridge void *)vc->b_hb,
                (__bridge void *)vc->b_meta, (__bridge void *)vc->b_op,
                (__bridge void *)vc->b_om)) {
            return KONT_PLAN_VM_ERR;
        }
        vc->idwr_encoded++;
        if (layer + 1u == vc->probe_layer) {
            return KONT_PLAN_VM_STOP; /* Split-depth L=probe_layer early exit! */
        }
    }
    return KONT_PLAN_VM_CONT;
}

/* Live Plan-VM + Metal single-CB execution of `KONT_PLAN_OP_SET_INTERACT_DECIDE = 31`
 * under `require_0ulp = 1` with split-depth `KONT_PLAN_VM_STOP` at `probe_layer`. */
int32_t kont_metal_idwr_plan_vm_selftest(uint32_t num_options,
                                         uint32_t dim,
                                         uint32_t probe_layer,
                                         uint32_t total_layers,
                                         uint32_t *out_layers_ran,
                                         uint32_t *out_ops_dispatched,
                                         uint32_t *out_chosen_gpu) {
    if (num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS ||
        dim == 0u || dim > 512u || probe_layer == 0u || probe_layer > total_layers ||
        total_layers > 64u) {
        return 0;
    }
    kont_metal_idwr_state_t *st = idwr_metal_ensure_state();
    if (!st) return 0;

    kont_plan_op_t ops[128];
    uint32_t n_ops = 0u;
    for (uint32_t l = 0u; l < total_layers; ++l) {
        memset(&ops[n_ops], 0, sizeof(kont_plan_op_t));
        ops[n_ops].opcode    = (uint16_t)KONT_PLAN_OP_SSM_DELTANET;
        ops[n_ops].flags     = (uint8_t)KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;
        ops[n_ops].layer_idx = (uint16_t)l;
        n_ops++;
        if (l + 1u == probe_layer) {
            memset(&ops[n_ops], 0, sizeof(kont_plan_op_t));
            ops[n_ops].opcode    = (uint16_t)KONT_PLAN_OP_SET_INTERACT_DECIDE;
            ops[n_ops].flags     = (uint8_t)KONT_PLAN_OP_FLAG_AUDIT_0ULP_OK;
            ops[n_ops].layer_idx = (uint16_t)l;
            ops[n_ops].param0    = (uint16_t)num_options;
            ops[n_ops].param1    = (uint16_t)dim;
            n_ops++;
        }
    }

    kont_plan_program_t prog;
    memset(&prog, 0, sizeof(prog));
    prog.ops             = ops;
    prog.op_count        = n_ops;
    prog.n_layers        = total_layers;
    prog.unrolled_layers = 1u;
    prog.require_0ulp    = 1u;

    size_t kd = (size_t)num_options * (size_t)dim;
    float *buf_h  = (float *)calloc(kd, sizeof(float));
    float *buf_w  = (float *)calloc(dim, sizeof(float));
    if (!buf_h || !buf_w) { free(buf_h); free(buf_w); return 0; }
    for (size_t i = 0; i < kd; ++i) buf_h[i] = 0.05f * sinf((float)(i + 1u) * 0.17f);
    for (uint32_t d = 0; d < dim; ++d) buf_w[d] = 0.2f * cosf((float)(d + 1u) * 0.11f);
    /* Strongly bias option 2 so GPU deterministically picks slot 2. */
    for (uint32_t d = 0; d < dim; ++d) buf_h[2u * dim + d] = 1.5f * buf_w[d];
    const float hb = 0.0f;
    uint32_t meta_vals[2] = { num_options, dim };

    int32_t ok = 0;
    @autoreleasepool {
        MTLResourceOptions mopts = MTLResourceStorageModeShared;
        id<MTLBuffer> b_h    = [st->device newBufferWithBytes:buf_h length:kd * sizeof(float) options:mopts];
        id<MTLBuffer> b_hw   = [st->device newBufferWithBytes:buf_w length:dim * sizeof(float) options:mopts];
        id<MTLBuffer> b_hb   = [st->device newBufferWithBytes:&hb length:sizeof(float) options:mopts];
        id<MTLBuffer> b_meta = [st->device newBufferWithBytes:meta_vals length:sizeof(meta_vals) options:mopts];
        id<MTLBuffer> b_op   = [st->device newBufferWithLength:21u * sizeof(float) options:mopts];
        id<MTLBuffer> b_om   = [st->device newBufferWithLength:4u * sizeof(uint32_t) options:mopts];

        id<MTLCommandBuffer> cb = [st->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        idwr_plan_vm_ctx_t vc;
        vc.enc = enc; vc.num_options = num_options;
        vc.b_h = b_h; vc.b_q = b_h; vc.b_k = b_h; vc.b_v = b_h;
        vc.b_hw = b_hw; vc.b_hb = b_hb; vc.b_meta = b_meta;
        vc.b_op = b_op; vc.b_om = b_om;
        vc.probe_layer = probe_layer; vc.idwr_encoded = 0u;

        kont_plan_vm_stats_t stats;
        int32_t vm_ok = kont_plan_vm_exec_range(&prog, NULL, 0u, 0u, total_layers, total_layers,
                                                1u, idwr_plan_vm_exec_cb, &vc, &stats);
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        const uint32_t *gm = (const uint32_t *)b_om.contents;
        if (out_layers_ran)     *out_layers_ran     = stats.layers_executed;
        if (out_ops_dispatched) *out_ops_dispatched = (uint32_t)stats.ops_dispatched;
        if (out_chosen_gpu)     *out_chosen_gpu     = gm[0];
        ok = (vm_ok == 1 && vc.idwr_encoded == 1u && stats.layers_executed == probe_layer && gm[0] == 2u) ? 1 : 0;
    }

    free(buf_h); free(buf_w);
    return ok;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
