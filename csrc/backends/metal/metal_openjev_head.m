/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal GPU FP16 (`18.9 MB`) Single-CB Runtime for Real `OpenJev-4B`
 * `decision_head.safetensors` (`csrc/backends/metal/metal_openjev_head.m`):
 *   - Consumes pure Scheme CST-generated `shaders_idwr.gen.h` (0 hand-written Metal!)
 *   - Converts all 30 real FP32 weight tensors + folded `M_compat` ONCE at load time
 *     into `18.9 MB` FP16 `MTLResourceStorageModeShared` buffers
 *   - Executes full 2-block 8-head Transformer Option-Set Interactor + folded
 *     bilinear scorer in ONE `CB_BEGIN..CB_END` Metal command buffer.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "kont_idwr_head.h"
#include "shaders_idwr.gen.h"

typedef struct {
    id<MTLDevice>               device;
    id<MTLCommandQueue>         queue;
    id<MTLComputePipelineState> pso_linear;
    id<MTLComputePipelineState> pso_ln;
    id<MTLComputePipelineState> pso_mha;
    id<MTLComputePipelineState> pso_bisoft;
    int32_t                     ready;
} oj_metal_psos_t;

static oj_metal_psos_t g_oj_metal;
static dispatch_once_t g_oj_metal_once;

static oj_metal_psos_t *oj_metal_ensure_psos(void) {
    dispatch_once(&g_oj_metal_once, ^{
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
            id<MTLFunction> f0 = [lib newFunctionWithName:@"kont_msl_oj_linear_f16w_0ulp"];
            id<MTLFunction> f1 = [lib newFunctionWithName:@"kont_msl_oj_layernorm_0ulp"];
            id<MTLFunction> f2 = [lib newFunctionWithName:@"kont_msl_oj_mha_set_0ulp"];
            id<MTLFunction> f3 = [lib newFunctionWithName:@"kont_msl_oj_bilinear_softmax_0ulp"];
            if (!f0 || !f1 || !f2 || !f3) return;
            g_oj_metal.pso_linear = [dev newComputePipelineStateWithFunction:f0 error:&err];
            g_oj_metal.pso_ln     = [dev newComputePipelineStateWithFunction:f1 error:&err];
            g_oj_metal.pso_mha    = [dev newComputePipelineStateWithFunction:f2 error:&err];
            g_oj_metal.pso_bisoft = [dev newComputePipelineStateWithFunction:f3 error:&err];
            if (!g_oj_metal.pso_linear || !g_oj_metal.pso_ln ||
                !g_oj_metal.pso_mha || !g_oj_metal.pso_bisoft) return;
            g_oj_metal.device = dev;
            g_oj_metal.queue  = q;
            g_oj_metal.ready  = 1;
        }
    });
    return g_oj_metal.ready ? &g_oj_metal : NULL;
}

static id<MTLBuffer> oj_upload_f16(id<MTLDevice> dev, const float *src, size_t n) {
    id<MTLBuffer> b = [dev newBufferWithLength:n * sizeof(_Float16)
                                       options:MTLResourceStorageModeShared];
    if (!b) return nil;
    _Float16 *dst = (_Float16 *)b.contents;
    for (size_t i = 0; i < n; ++i) dst[i] = (_Float16)src[i];
    return b;
}

static id<MTLBuffer> oj_upload_f32(id<MTLDevice> dev, const float *src, size_t n) {
    return [dev newBufferWithBytes:src length:n * sizeof(float)
                           options:MTLResourceStorageModeShared];
}

typedef struct {
    id<MTLBuffer> an_w, an_b, ip_w, ip_b, op_w, op_b;
    id<MTLBuffer> fn_w, fn_b, f0_w, f0_b, f2_w, f2_b;
} oj_metal_blk_t;

struct kont_metal_openjev_head {
    oj_metal_psos_t *psos;
    id<MTLBuffer> q_proj_w, q_proj_b, o_proj_w, o_proj_b, m_compat;
    oj_metal_blk_t blk[KONT_OPENJEV_SET_LAYERS];
    /* Reusable zero-alloc unified activation scratchpad (all K <= 20) */
    id<MTLBuffer> b_qh, b_oh, b_qemb, b_cq, b_opts, b_norm, b_qkv, b_attn, b_ffn;
    id<MTLBuffer> b_out_probs, b_out_meta;
};

kont_metal_openjev_head_t *kont_metal_openjev_head_open(const char *safetensors_path) {
    oj_metal_psos_t *psos = oj_metal_ensure_psos();
    if (!psos) return NULL;
    kont_openjev_head_t *cpu_h = kont_openjev_head_open(safetensors_path);
    if (!cpu_h) return NULL;
    kont_openjev_head_view_t vw;
    if (!kont_openjev_head_view(cpu_h, &vw)) { kont_openjev_head_close(cpu_h); return NULL; }

    kont_metal_openjev_head_t *mh = (kont_metal_openjev_head_t *)calloc(1u, sizeof(*mh));
    if (!mh) { kont_openjev_head_close(cpu_h); return NULL; }
    mh->psos = psos;

    const size_t H = KONT_OPENJEV_INPUT_DIM;
    const size_t D = KONT_OPENJEV_SET_DIM;
    const size_t F = KONT_OPENJEV_FFN_DIM;
    const size_t Kmax = KONT_IDWR_MAX_OPTIONS;

    @autoreleasepool {
        id<MTLDevice> dev = psos->device;
        mh->q_proj_w = oj_upload_f16(dev, vw.q_proj_w, D * H);
        mh->q_proj_b = oj_upload_f32(dev, vw.q_proj_b, D);
        mh->o_proj_w = oj_upload_f16(dev, vw.o_proj_w, D * H);
        mh->o_proj_b = oj_upload_f32(dev, vw.o_proj_b, D);
        mh->m_compat = oj_upload_f16(dev, vw.m_compat, D * D);
        for (uint32_t l = 0u; l < KONT_OPENJEV_SET_LAYERS; ++l) {
            mh->blk[l].an_w = oj_upload_f32(dev, vw.attn_norm_w[l], D);
            mh->blk[l].an_b = oj_upload_f32(dev, vw.attn_norm_b[l], D);
            mh->blk[l].ip_w = oj_upload_f16(dev, vw.in_proj_w[l],   3u * D * D);
            mh->blk[l].ip_b = oj_upload_f32(dev, vw.in_proj_b[l],   3u * D);
            mh->blk[l].op_w = oj_upload_f16(dev, vw.out_proj_w[l],  D * D);
            mh->blk[l].op_b = oj_upload_f32(dev, vw.out_proj_b[l],  D);
            mh->blk[l].fn_w = oj_upload_f32(dev, vw.ffn_norm_w[l],  D);
            mh->blk[l].fn_b = oj_upload_f32(dev, vw.ffn_norm_b[l],  D);
            mh->blk[l].f0_w = oj_upload_f16(dev, vw.ffn0_w[l],      F * D);
            mh->blk[l].f0_b = oj_upload_f32(dev, vw.ffn0_b[l],      F);
            mh->blk[l].f2_w = oj_upload_f16(dev, vw.ffn2_w[l],      D * F);
            mh->blk[l].f2_b = oj_upload_f32(dev, vw.ffn2_b[l],      D);
        }
        MTLResourceOptions opts = MTLResourceStorageModeShared;
        mh->b_qh        = [dev newBufferWithLength:H * sizeof(float) options:opts];
        mh->b_oh        = [dev newBufferWithLength:Kmax * H * sizeof(float) options:opts];
        mh->b_qemb      = [dev newBufferWithLength:D * sizeof(float) options:opts];
        mh->b_cq        = [dev newBufferWithLength:D * sizeof(float) options:opts];
        mh->b_opts      = [dev newBufferWithLength:Kmax * D * sizeof(float) options:opts];
        mh->b_norm      = [dev newBufferWithLength:Kmax * D * sizeof(float) options:opts];
        mh->b_qkv       = [dev newBufferWithLength:Kmax * 3u * D * sizeof(float) options:opts];
        mh->b_attn      = [dev newBufferWithLength:Kmax * D * sizeof(float) options:opts];
        mh->b_ffn       = [dev newBufferWithLength:Kmax * F * sizeof(float) options:opts];
        mh->b_out_probs = [dev newBufferWithLength:21u * sizeof(float) options:opts];
        mh->b_out_meta  = [dev newBufferWithLength:4u * sizeof(uint32_t) options:opts];
    }
    kont_openjev_head_close(cpu_h);
    return mh;
}

void kont_metal_openjev_head_close(kont_metal_openjev_head_t *mh) {
    if (!mh) return;
    @autoreleasepool {
        mh->q_proj_w = nil; mh->q_proj_b = nil; mh->o_proj_w = nil; mh->o_proj_b = nil; mh->m_compat = nil;
        for (uint32_t l = 0u; l < KONT_OPENJEV_SET_LAYERS; ++l) {
            mh->blk[l].an_w = nil; mh->blk[l].an_b = nil; mh->blk[l].ip_w = nil; mh->blk[l].ip_b = nil;
            mh->blk[l].op_w = nil; mh->blk[l].op_b = nil; mh->blk[l].fn_w = nil; mh->blk[l].fn_b = nil;
            mh->blk[l].f0_w = nil; mh->blk[l].f0_b = nil; mh->blk[l].f2_w = nil; mh->blk[l].f2_b = nil;
        }
        mh->b_qh = nil; mh->b_oh = nil; mh->b_qemb = nil; mh->b_cq = nil;
        mh->b_opts = nil; mh->b_norm = nil; mh->b_qkv = nil; mh->b_attn = nil;
        mh->b_ffn = nil; mh->b_out_probs = nil; mh->b_out_meta = nil;
    }
    free(mh);
}

static void oj_enc_linear(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pso,
                          id<MTLBuffer> A, id<MTLBuffer> W, id<MTLBuffer> bias, id<MTLBuffer> addv,
                          id<MTLBuffer> C, uint32_t M, uint32_t N, uint32_t Kin, uint32_t flags) {
    uint32_t meta[4] = { M, N, Kin, flags };
    [enc setComputePipelineState:pso];
    [enc setBuffer:A offset:0 atIndex:0];
    [enc setBuffer:W offset:0 atIndex:1];
    [enc setBuffer:(bias ? bias : A) offset:0 atIndex:2];
    [enc setBuffer:(addv ? addv : A) offset:0 atIndex:3];
    [enc setBytes:meta length:sizeof(meta) atIndex:4];
    [enc setBuffer:C offset:0 atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake((N + 3u) / 4u, (M + 3u) / 4u, 1)
        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
}

static void oj_enc_one_wave(kont_metal_openjev_head_t *mh, id<MTLComputeCommandEncoder> enc,
                            uint32_t K, float inv_temp) {
    const uint32_t H = KONT_OPENJEV_INPUT_DIM;
    const uint32_t D = KONT_OPENJEV_SET_DIM;
    const uint32_t F = KONT_OPENJEV_FFN_DIM;
    oj_metal_psos_t *p = mh->psos;

    /* 1. question_projection + folded c_q = M_compat * q_emb (ONCE per wave!) */
    oj_enc_linear(enc, p->pso_linear, mh->b_qh,   mh->q_proj_w, mh->q_proj_b, nil, mh->b_qemb, 1u, D, H, 1u);
    oj_enc_linear(enc, p->pso_linear, mh->b_qemb, mh->m_compat, nil,          nil, mh->b_cq,   1u, D, D, 0u);
    /* 2. option_projection + fused broadcast `+ question.unsqueeze(1)` */
    oj_enc_linear(enc, p->pso_linear, mh->b_oh, mh->o_proj_w, mh->o_proj_b, mh->b_qemb, mh->b_opts, K, D, H, 3u);

    /* 3. Two Pre-LN 8-head Transformer Option-Set Interactor blocks */
    uint32_t ln_meta[2]  = { K, D };
    uint32_t mha_meta[4] = { K, D, KONT_OPENJEV_SET_HEADS, KONT_OPENJEV_HEAD_DIM };
    for (uint32_t l = 0u; l < KONT_OPENJEV_SET_LAYERS; ++l) {
        [enc setComputePipelineState:p->pso_ln];
        [enc setBuffer:mh->b_opts offset:0 atIndex:0];
        [enc setBuffer:mh->blk[l].an_w offset:0 atIndex:1];
        [enc setBuffer:mh->blk[l].an_b offset:0 atIndex:2];
        [enc setBytes:ln_meta length:sizeof(ln_meta) atIndex:3];
        [enc setBuffer:mh->b_norm offset:0 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(K, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        oj_enc_linear(enc, p->pso_linear, mh->b_norm, mh->blk[l].ip_w, mh->blk[l].ip_b, nil, mh->b_qkv, K, 3u * D, D, 1u);

        [enc setComputePipelineState:p->pso_mha];
        [enc setBuffer:mh->b_qkv offset:0 atIndex:0];
        [enc setBytes:mha_meta length:sizeof(mha_meta) atIndex:1];
        [enc setBuffer:mh->b_attn offset:0 atIndex:2];
        [enc dispatchThreadgroups:MTLSizeMake(KONT_OPENJEV_SET_HEADS, K, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        oj_enc_linear(enc, p->pso_linear, mh->b_attn, mh->blk[l].op_w, mh->blk[l].op_b, nil, mh->b_opts, K, D, D, 9u);

        [enc setComputePipelineState:p->pso_ln];
        [enc setBuffer:mh->b_opts offset:0 atIndex:0];
        [enc setBuffer:mh->blk[l].fn_w offset:0 atIndex:1];
        [enc setBuffer:mh->blk[l].fn_b offset:0 atIndex:2];
        [enc setBytes:ln_meta length:sizeof(ln_meta) atIndex:3];
        [enc setBuffer:mh->b_norm offset:0 atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake(K, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];

        oj_enc_linear(enc, p->pso_linear, mh->b_norm, mh->blk[l].f0_w, mh->blk[l].f0_b, nil, mh->b_ffn,  K, F, D, 5u);
        oj_enc_linear(enc, p->pso_linear, mh->b_ffn,  mh->blk[l].f2_w, mh->blk[l].f2_b, nil, mh->b_opts, K, D, F, 9u);
    }

    /* 4. Folded bilinear dot `<c_q, opts[k]> / temp` + Softmax -> 96 B writeback */
    uint32_t bs_meta[2] = { K, D };
    [enc setComputePipelineState:p->pso_bisoft];
    [enc setBuffer:mh->b_cq offset:0 atIndex:0];
    [enc setBuffer:mh->b_opts offset:0 atIndex:1];
    [enc setBytes:&inv_temp length:sizeof(float) atIndex:2];
    [enc setBytes:bs_meta length:sizeof(bs_meta) atIndex:3];
    [enc setBuffer:mh->b_out_probs offset:0 atIndex:4];
    [enc setBuffer:mh->b_out_meta offset:0 atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake((NSUInteger)(32u * K), 1, 1)];
}

int32_t kont_metal_openjev_head_eval(kont_metal_openjev_head_t *mh,
                                     const float *question_h,
                                     const float *option_h,
                                     uint32_t num_options,
                                     float temperature,
                                     uint32_t n_bench_waves,
                                     kont_idwr_result_t *out_res,
                                     double *out_hw_gpu_us) {
    if (!mh || !question_h || !option_h || !out_res) return 0;
    if (num_options < KONT_IDWR_MIN_OPTIONS || num_options > KONT_IDWR_MAX_OPTIONS) return 0;
    if (!(temperature > 0.0f) || !isfinite(temperature)) return 0;
    uint32_t nw = (n_bench_waves > 0u) ? n_bench_waves : 1u;
    float inv_t = 1.0f / temperature;

    memcpy(mh->b_qh.contents, question_h, KONT_OPENJEV_INPUT_DIM * sizeof(float));
    memcpy(mh->b_oh.contents, option_h, (size_t)num_options * KONT_OPENJEV_INPUT_DIM * sizeof(float));

    @autoreleasepool {
        mach_timebase_info_data_t tb;
        mach_timebase_info(&tb);
        uint64_t t0 = mach_absolute_time();
        id<MTLCommandBuffer> cb = [mh->psos->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        for (uint32_t w = 0u; w < nw; ++w) {
            oj_enc_one_wave(mh, enc, num_options, inv_t);
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        uint64_t t1 = mach_absolute_time();

        double wall_us = ((double)(t1 - t0) * (double)tb.numer / (double)tb.denom) / (1000.0 * (double)nw);
        double hw_us = ([cb GPUEndTime] > [cb GPUStartTime])
            ? (([cb GPUEndTime] - [cb GPUStartTime]) * 1e6 / (double)nw)
            : wall_us;
        if (out_hw_gpu_us) *out_hw_gpu_us = hw_us;

        const float *gp = (const float *)mh->b_out_probs.contents;
        const uint32_t *gm = (const uint32_t *)mh->b_out_meta.contents;
        memset(out_res, 0, sizeof(*out_res));
        for (uint32_t i = 0u; i < KONT_IDWR_MAX_OPTIONS; ++i) out_res->probs[i] = gp[i];
        out_res->confidence  = gp[20];
        out_res->chosen_slot = gm[0];
        out_res->num_options = gm[1];
        out_res->flags       = gm[2];
    }
    return 1;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
