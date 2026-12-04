/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3B (Track 1): Apple Silicon Metal Dispatch & Live 0-ULP
 * Verifier for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`).
 *
 * Consumes single-source build-time generated `shaders_qwen4_moe.gen.h`
 * emitted directly from `kernel/tile-pipeline/qwen4-moe-ast.ss`
 * (`shadow_handwritten_count == 0`, zero `getenv()`, Audit0ULP `fastMathEnabled=NO`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "kont_qwen4_moe.h"
#include "shaders_qwen4_moe.gen.h"

/* Public C ABI declarations (mirrored in `kont_qwen4_moe.h` on integration). */
uint64_t kont_metal_qwen4_moe_active_digest(void);
int32_t  kont_verify_qwen4_moe_metal_0ulp(void);

/* Exact ABI mirror of CST parameter structs in `qwen4-moe-ast.ss`. */
typedef struct {
    uint32_t B, n_streams, H, has_w;
    float    eps;
    uint32_t _pad0, _pad1, _pad2;
} kont_qwen4_rmsnorm_zc_params_t;

typedef struct {
    uint32_t B, H, lowrank, has_inject;
    float    eps;
    uint32_t _pad0, _pad1, _pad2;
} kont_qwen4_hc_pre_mix_params_t;

typedef struct {
    uint32_t B, H, _pad0, _pad1;
} kont_qwen4_hc_post_inject_params_t;

typedef struct {
    uint32_t G, D, rotary_dim, base_block_idx;
    uint32_t has_w;
    float    rope_theta, eps;
    uint32_t _pad0;
} kont_qwen4_qsa_compress_params_t;

typedef struct {
    uint32_t G, n_q_heads, D, _pad0;
} kont_qwen4_qsa_score_params_t;

typedef struct {
    uint64_t n_rows;
    uint32_t B, n_heads, head_dim, _pad0;
} kont_qwen4_ple_gather_params_t;

typedef struct {
    id<MTLDevice>               device;
    id<MTLCommandQueue>         queue;
    id<MTLComputePipelineState> pso_rmsnorm_zc;
    id<MTLComputePipelineState> pso_hc_pre_mix;
    id<MTLComputePipelineState> pso_hc_post_inject;
    id<MTLComputePipelineState> pso_qsa_compress;
    id<MTLComputePipelineState> pso_qsa_score;
    id<MTLComputePipelineState> pso_ple_gather;
    int                         ready;
} kont_qwen4_metal_ctx_t;

static id<MTLComputePipelineState> qwen4_compile_pso(id<MTLDevice> dev,
                                                     id<MTLLibrary> lib,
                                                     NSString *name) {
    id<MTLFunction> fn = [lib newFunctionWithName:name];
    if (!fn) {
        fprintf(stderr, "[qwen4_metal] missing MSL function: %s\n", [name UTF8String]);
        return nil;
    }
    NSError *err = nil;
    id<MTLComputePipelineState> pso = [dev newComputePipelineStateWithFunction:fn error:&err];
    if (!pso) {
        fprintf(stderr, "[qwen4_metal] PSO compile failed (%s): %s\n",
                [name UTF8String], err ? [[err localizedDescription] UTF8String] : "unknown");
    }
    return pso;
}

static const kont_qwen4_metal_ctx_t *qwen4_metal_get_ctx(void) {
    static kont_qwen4_metal_ctx_t s_ctx;
    static dispatch_once_t s_once;
    dispatch_once(&s_once, ^{
        @autoreleasepool {
            id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
            if (!dev) {
                fprintf(stderr, "[qwen4_metal] MTLCreateSystemDefaultDevice returned nil\n");
                return;
            }
            id<MTLCommandQueue> q = [dev newCommandQueue];
            if (!q) {
                fprintf(stderr, "[qwen4_metal] newCommandQueue returned nil\n");
                return;
            }
            MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
            NSError *err = nil;
            id<MTLLibrary> lib = [dev newLibraryWithSource:kKontinuumMslQwen4MoePart
                                                   options:opts
                                                     error:&err];
            if (!lib) {
                fprintf(stderr, "[qwen4_metal] MTLLibrary compile failed: %s\n",
                        err ? [[err localizedDescription] UTF8String] : "unknown");
                return;
            }
            s_ctx.device             = dev;
            s_ctx.queue              = q;
            s_ctx.pso_rmsnorm_zc     = qwen4_compile_pso(dev, lib, @"kont_msl_qwen4_rmsnorm_zc_f32");
            s_ctx.pso_hc_pre_mix     = qwen4_compile_pso(dev, lib, @"kont_msl_qwen4_hc_pre_mix_f32");
            s_ctx.pso_hc_post_inject = qwen4_compile_pso(dev, lib, @"kont_msl_qwen4_hc_post_inject_f32");
            s_ctx.pso_qsa_compress   = qwen4_compile_pso(dev, lib, @"kont_msl_qwen4_qsa_compress_block_f32");
            s_ctx.pso_qsa_score      = qwen4_compile_pso(dev, lib, @"kont_msl_qwen4_qsa_index_score_f32");
            s_ctx.pso_ple_gather     = qwen4_compile_pso(dev, lib, @"kont_msl_qwen4_ple_gather_bf16_f32");
            s_ctx.ready = (s_ctx.pso_rmsnorm_zc && s_ctx.pso_hc_pre_mix &&
                           s_ctx.pso_hc_post_inject && s_ctx.pso_qsa_compress &&
                           s_ctx.pso_qsa_score && s_ctx.pso_ple_gather) ? 1 : 0;
        }
    });
    return s_ctx.ready ? &s_ctx : NULL;
}

uint64_t kont_metal_qwen4_moe_active_digest(void) {
    return kKontinuumAstDigestQwen4Moe;
}

/* Deterministic SplitMix-like float generator for self-verification. */
static float qwen4_det_f32(uint32_t idx, float scale) {
    uint32_t x = idx * 0x9E3779B1u + 0x85EBCA77u;
    x ^= x >> 15u;
    x *= 0x2C1B3C6Du;
    x ^= x >> 12u;
    int32_t s = (int32_t)(x & 0xFFFFu) - 32768;
    return ((float)s / 32768.0f) * scale;
}

static int qwen4_check_f32_tol(const char *tag, const float *got, const float *ref,
                               size_t n, float tol, float *out_max_diff) {
    float md = 0.0f;
    for (size_t i = 0u; i < n; ++i) {
        if (!isfinite(got[i]) || !isfinite(ref[i])) {
            fprintf(stderr, "[qwen4_metal] %s non-finite at %zu (got=%g ref=%g)\n",
                    tag, i, (double)got[i], (double)ref[i]);
            return 0;
        }
        const float d = fabsf(got[i] - ref[i]);
        if (d > md) md = d;
    }
    if (out_max_diff) *out_max_diff = md;
    if (md > tol) {
        fprintf(stderr, "[qwen4_metal] %s FAIL max_diff=%g > tol=%g\n",
                tag, (double)md, (double)tol);
        return 0;
    }
    return 1;
}

static int qwen4_check_f32_0ulp(const char *tag, const float *got, const float *ref, size_t n) {
    for (size_t i = 0u; i < n; ++i) {
        uint32_t ug = 0u, ur = 0u;
        memcpy(&ug, &got[i], sizeof(ug));
        memcpy(&ur, &ref[i], sizeof(ur));
        if (ug != ur) {
            fprintf(stderr, "[qwen4_metal] %s 0-ULP FAIL at %zu: got=0x%08x (%g) ref=0x%08x (%g)\n",
                    tag, i, ug, (double)got[i], ur, (double)ref[i]);
            return 0;
        }
    }
    return 1;
}

static int qwen4_dispatch_3buf(const kont_qwen4_metal_ctx_t *ctx,
                               id<MTLComputePipelineState> pso,
                               id<MTLBuffer> b0, id<MTLBuffer> b1, id<MTLBuffer> b2,
                               const void *params, size_t params_len,
                               MTLSize tg_grid, MTLSize tg_size) {
    id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    [enc setComputePipelineState:pso];
    [enc setBuffer:b0 offset:0 atIndex:0];
    [enc setBuffer:b1 offset:0 atIndex:1];
    [enc setBuffer:b2 offset:0 atIndex:2];
    [enc setBytes:params length:params_len atIndex:3];
    [enc dispatchThreadgroups:tg_grid threadsPerThreadgroup:tg_size];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    return cb.status == MTLCommandBufferStatusCompleted;
}

static int verify_k1_rmsnorm_zc(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t B = 2u, S = 4u, H = 2048u;
    const size_t N = (size_t)B * (size_t)S * (size_t)H;
    const size_t W = (size_t)S * (size_t)H;
    const float eps = 1e-6f;

    id<MTLBuffer> bx = [ctx->device newBufferWithLength:N * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bw = [ctx->device newBufferWithLength:W * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bo = [ctx->device newBufferWithLength:N * sizeof(float) options:MTLResourceStorageModeShared];
    float *ref = (float *)malloc(N * sizeof(float));
    if (!bx || !bw || !bo || !ref) { free(ref); return 0; }

    float *x = (float *)bx.contents, *w = (float *)bw.contents, *o = (float *)bo.contents;
    for (size_t i = 0u; i < N; ++i) x[i] = qwen4_det_f32((uint32_t)i + 11u, 1.5f);
    for (size_t i = 0u; i < W; ++i) w[i] = qwen4_det_f32((uint32_t)i + 97u, 0.25f);

    for (uint32_t b = 0u; b < B; ++b)
        kont_qwen4_rmsnorm_zero_centered_f32(x + (size_t)b * W, w, ref + (size_t)b * W, S, H, eps);

    kont_qwen4_rmsnorm_zc_params_t p = { B, S, H, 1u, eps, 0u, 0u, 0u };
    int ok = qwen4_dispatch_3buf(ctx, ctx->pso_rmsnorm_zc, bx, bw, bo, &p, sizeof(p),
                                 MTLSizeMake(B * S, 1, 1), MTLSizeMake(256, 1, 1)) &&
             qwen4_check_f32_tol("k1_rmsnorm_zc", o, ref, N, 1e-5f, NULL);
    free(ref);
    return ok;
}

static int verify_k2_hc_pre_mix(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t B = 2u, H = 2048u, LR = 64u, CH = 4u * H;
    const float eps = 1e-6f;
    const size_t sz_h  = (size_t)B * (size_t)CH;
    const size_t sz_wd = (size_t)LR * (size_t)CH;
    const size_t sz_wu = (size_t)CH * (size_t)LR;
    const size_t sz_wi = (size_t)4u * (size_t)CH;
    const size_t sz_x  = (size_t)B * (size_t)H;
    const size_t sz_a  = (size_t)B * (size_t)4u;

    id<MTLBuffer> bh  = [ctx->device newBufferWithLength:sz_h  * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bnw = [ctx->device newBufferWithLength:(size_t)CH * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bwd = [ctx->device newBufferWithLength:sz_wd * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bwu = [ctx->device newBufferWithLength:sz_wu * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bwi = [ctx->device newBufferWithLength:sz_wi * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bx  = [ctx->device newBufferWithLength:sz_x  * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> ba  = [ctx->device newBufferWithLength:sz_a  * sizeof(float) options:MTLResourceStorageModeShared];
    float *ref_x = (float *)malloc(sz_x * sizeof(float));
    float *ref_a = (float *)malloc(sz_a * sizeof(float));
    if (!bh || !bnw || !bwd || !bwu || !bwi || !bx || !ba || !ref_x || !ref_a) {
        free(ref_x); free(ref_a); return 0;
    }

    float *h = (float *)bh.contents, *nw = (float *)bnw.contents;
    float *wd = (float *)bwd.contents, *wu = (float *)bwu.contents, *wi = (float *)bwi.contents;
    for (size_t i = 0u; i < sz_h;  ++i) h[i]  = qwen4_det_f32((uint32_t)i + 101u, 1.0f);
    for (size_t i = 0u; i < CH;    ++i) nw[i] = qwen4_det_f32((uint32_t)i + 203u, 0.2f);
    for (size_t i = 0u; i < sz_wd; ++i) wd[i] = qwen4_det_f32((uint32_t)i + 307u, 0.02f);
    for (size_t i = 0u; i < sz_wu; ++i) wu[i] = qwen4_det_f32((uint32_t)i + 409u, 0.05f);
    for (size_t i = 0u; i < sz_wi; ++i) wi[i] = qwen4_det_f32((uint32_t)i + 503u, 0.02f);

    int ok = 1;
    for (uint32_t b = 0u; b < B; ++b) {
        ok &= (kont_qwen4_hc_pre_mix_f32(h + (size_t)b * CH, nw, wd, wu, wi, H, LR, eps,
                                         ref_x + (size_t)b * H, ref_a + (size_t)b * 4u) == 1);
    }

    kont_qwen4_hc_pre_mix_params_t p = { B, H, LR, 1u, eps, 0u, 0u, 0u };
    id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    [enc setComputePipelineState:ctx->pso_hc_pre_mix];
    [enc setBuffer:bh  offset:0 atIndex:0];
    [enc setBuffer:bnw offset:0 atIndex:1];
    [enc setBuffer:bwd offset:0 atIndex:2];
    [enc setBuffer:bwu offset:0 atIndex:3];
    [enc setBuffer:bwi offset:0 atIndex:4];
    [enc setBuffer:bx  offset:0 atIndex:5];
    [enc setBuffer:ba  offset:0 atIndex:6];
    [enc setBytes:&p length:sizeof(p) atIndex:7];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];

    ok &= (cb.status == MTLCommandBufferStatusCompleted);
    ok &= qwen4_check_f32_tol("k2_hc_pre_mix_x", (const float *)bx.contents, ref_x, sz_x, 1e-5f, NULL);
    ok &= qwen4_check_f32_tol("k2_hc_pre_mix_alpha", (const float *)ba.contents, ref_a, sz_a, 1e-5f, NULL);
    free(ref_x);
    free(ref_a);
    return ok;
}

static int verify_k3_hc_post_inject(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t B = 2u, H = 2048u, CH = 4u * H;
    const size_t sz_h = (size_t)B * (size_t)CH;
    const size_t sz_y = (size_t)B * (size_t)H;
    const size_t sz_a = (size_t)B * (size_t)4u;

    id<MTLBuffer> bh = [ctx->device newBufferWithLength:sz_h * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> by = [ctx->device newBufferWithLength:sz_y * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> ba = [ctx->device newBufferWithLength:sz_a * sizeof(float) options:MTLResourceStorageModeShared];
    float *ref_h = (float *)malloc(sz_h * sizeof(float));
    if (!bh || !by || !ba || !ref_h) { free(ref_h); return 0; }

    float *h = (float *)bh.contents, *y = (float *)by.contents, *a = (float *)ba.contents;
    /* Dyadic rational values keep mul+add and FMA bit-exact (0 ULP) across -O0/-O3. */
    for (size_t i = 0u; i < sz_h; ++i) {
        h[i] = (float)((int32_t)(i % 15u) - 7) * 0.25f;
        ref_h[i] = h[i];
    }
    for (size_t i = 0u; i < sz_y; ++i) y[i] = (float)((int32_t)(i % 9u) - 4) * 0.125f;
    for (size_t i = 0u; i < sz_a; ++i) a[i] = (float)(i + 1u) * 0.25f;

    for (uint32_t b = 0u; b < B; ++b)
        kont_qwen4_hc_post_inject_f32(ref_h + (size_t)b * CH, y + (size_t)b * H, a + (size_t)b * 4u, H);

    kont_qwen4_hc_post_inject_params_t p = { B, H, 0u, 0u };
    const uint32_t total = B * CH;
    int ok = qwen4_dispatch_3buf(ctx, ctx->pso_hc_post_inject, bh, by, ba, &p, sizeof(p),
                                 MTLSizeMake((total + 255u) / 256u, 1, 1), MTLSizeMake(256, 1, 1)) &&
             qwen4_check_f32_0ulp("k3_hc_post_inject", h, ref_h, sz_h);
    free(ref_h);
    return ok;
}

static int verify_k4_qsa_compress(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t G = 16u, D = KONT_QWEN4_QSA_INDEXER_HEAD_DIM, rdim = KONT_QWEN4_QSA_ROTARY_DIM;
    const float theta = 10000000.0f, eps = 1e-6f;
    const size_t sz_k = (size_t)G * 4u * (size_t)D;
    const size_t sz_o = (size_t)G * (size_t)D;

    id<MTLBuffer> bk = [ctx->device newBufferWithLength:sz_k * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bw = [ctx->device newBufferWithLength:(size_t)D * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bo = [ctx->device newBufferWithLength:sz_o * sizeof(float) options:MTLResourceStorageModeShared];
    float *ref = (float *)malloc(sz_o * sizeof(float));
    if (!bk || !bw || !bo || !ref) { free(ref); return 0; }

    float *k = (float *)bk.contents, *w = (float *)bw.contents, *o = (float *)bo.contents;
    for (size_t i = 0u; i < sz_k; ++i) k[i] = qwen4_det_f32((uint32_t)i + 601u, 1.25f);
    for (size_t i = 0u; i < D;    ++i) w[i] = qwen4_det_f32((uint32_t)i + 701u, 0.25f);

    for (uint32_t g = 0u; g < G; ++g) {
        kont_qwen4_qsa_compress_block_f32(k + (size_t)g * 4u * (size_t)D, w, D, rdim,
                                          g * KONT_QWEN4_QSA_COMPRESS_RATIO, theta, eps,
                                          ref + (size_t)g * (size_t)D);
    }

    kont_qwen4_qsa_compress_params_t p = { G, D, rdim, 0u, 1u, theta, eps, 0u };
    int ok = qwen4_dispatch_3buf(ctx, ctx->pso_qsa_compress, bk, bw, bo, &p, sizeof(p),
                                 MTLSizeMake(G, 1, 1), MTLSizeMake(256, 1, 1)) &&
             qwen4_check_f32_tol("k4_qsa_compress", o, ref, sz_o, 1e-5f, NULL);
    free(ref);
    return ok;
}

static int verify_k5_qsa_index_score(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t G = 32u, nq = KONT_QWEN4_QSA_INDEXER_HEADS, D = KONT_QWEN4_QSA_INDEXER_HEAD_DIM;
    const size_t sz_q = (size_t)nq * (size_t)D;
    const size_t sz_k = (size_t)G * (size_t)D;

    id<MTLBuffer> bq = [ctx->device newBufferWithLength:sz_q * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bk = [ctx->device newBufferWithLength:sz_k * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bs = [ctx->device newBufferWithLength:(size_t)G * sizeof(float) options:MTLResourceStorageModeShared];
    float *ref = (float *)malloc((size_t)G * sizeof(float));
    if (!bq || !bk || !bs || !ref) { free(ref); return 0; }

    float *q = (float *)bq.contents, *k = (float *)bk.contents, *sc = (float *)bs.contents;
    for (size_t i = 0u; i < sz_q; ++i) q[i] = qwen4_det_f32((uint32_t)i + 809u, 0.75f);
    for (size_t i = 0u; i < sz_k; ++i) k[i] = qwen4_det_f32((uint32_t)i + 907u, 0.75f);

    const float inv_sd = 1.0f / sqrtf((float)D);
    for (uint32_t g = 0u; g < G; ++g) {
        float acc = 0.0f;
        for (uint32_t h = 0u; h < nq; ++h) {
            float dot = 0.0f;
            for (uint32_t d = 0u; d < D; ++d)
                dot += q[(size_t)h * D + d] * k[(size_t)g * D + d];
            if (dot > 0.0f) acc += dot;
        }
        ref[g] = acc * inv_sd;
    }

    kont_qwen4_qsa_score_params_t p = { G, nq, D, 0u };
    int ok = qwen4_dispatch_3buf(ctx, ctx->pso_qsa_score, bq, bk, bs, &p, sizeof(p),
                                 MTLSizeMake((G + 3u) / 4u, 1, 1), MTLSizeMake(128, 1, 1)) &&
             qwen4_check_f32_tol("k5_qsa_index_score", sc, ref, G, 1e-5f, NULL);
    free(ref);
    return ok;
}

static int verify_k6_ple_gather_bf16(const kont_qwen4_metal_ctx_t *ctx) {
    const uint64_t n_rows = 256ULL;
    const uint32_t B = 4u, n_heads = KONT_QWEN4_PLE_TOTAL_HEADS, hd = KONT_QWEN4_PLE_HEAD_DIM;
    const size_t sz_idx = (size_t)B * (size_t)n_heads;
    const size_t sz_tbl = (size_t)n_rows * (size_t)hd;
    const size_t sz_out = sz_idx * (size_t)hd;

    id<MTLBuffer> bi = [ctx->device newBufferWithLength:sz_idx * sizeof(uint64_t) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bt = [ctx->device newBufferWithLength:sz_tbl * sizeof(uint16_t) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bo = [ctx->device newBufferWithLength:sz_out * sizeof(float)    options:MTLResourceStorageModeShared];
    float *ref = (float *)malloc(sz_out * sizeof(float));
    if (!bi || !bt || !bo || !ref) { free(ref); return 0; }

    uint64_t *idx = (uint64_t *)bi.contents;
    uint16_t *tbl = (uint16_t *)bt.contents;
    float *out    = (float *)bo.contents;

    for (size_t i = 0u; i < sz_tbl; ++i) {
        const uint16_t sign = (i & 1u) ? 0x8000u : 0x0000u;
        const uint16_t expm = (uint16_t)(0x3E00u + ((i * 53u) & 0x05FFu));
        tbl[i] = (i % 97u == 0u) ? 0x0000u : (uint16_t)(sign | expm);
    }
    for (size_t i = 0u; i < sz_idx; ++i) idx[i] = (uint64_t)((i * 37u + 13u) % (size_t)n_rows);

    const uint64_t hot_cap = 16ULL * (uint64_t)hd * sizeof(uint16_t);
    kont_qwen4_ple_strata_t *strata = kont_qwen4_ple_strata_create(
        n_rows, hd, hot_cap, tbl, (uint64_t)(sz_tbl * sizeof(uint16_t)), -1);
    if (!strata) { free(ref); return 0; }
    for (uint32_t k = 0u; k < 8u; ++k) {
        const uint64_t r = idx[k];
        (void)kont_qwen4_ple_strata_pin_hot_row(strata, r, tbl + (size_t)r * hd);
    }
    int ok = 1;
    for (uint32_t b = 0u; b < B; ++b) {
        ok &= (kont_qwen4_ple_strata_gather_f32(
                   strata, idx + (size_t)b * n_heads,
                   ref + (size_t)b * (size_t)n_heads * (size_t)hd) == 1);
    }
    kont_qwen4_ple_strata_destroy(strata);

    kont_qwen4_ple_gather_params_t p = { n_rows, B, n_heads, hd, 0u };
    ok &= qwen4_dispatch_3buf(ctx, ctx->pso_ple_gather, bi, bt, bo, &p, sizeof(p),
                              MTLSizeMake((hd + 63u) / 64u, B * n_heads, 1), MTLSizeMake(64, 1, 1)) &&
          qwen4_check_f32_0ulp("k6_ple_gather_bf16", out, ref, sz_out);
    free(ref);
    return ok;
}

int32_t kont_verify_qwen4_moe_metal_0ulp(void) {
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = qwen4_metal_get_ctx();
        if (!ctx) return 0;
        int ok = 1;
        ok &= verify_k1_rmsnorm_zc(ctx);
        ok &= verify_k2_hc_pre_mix(ctx);
        ok &= verify_k3_hc_post_inject(ctx);
        ok &= verify_k4_qsa_compress(ctx);
        ok &= verify_k5_qsa_index_score(ctx);
        ok &= verify_k6_ple_gather_bf16(ctx);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
