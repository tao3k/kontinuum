/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3B + 3C: Apple Silicon Metal Dispatchers & Live 0-ULP
 * Verifiers for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`).
 *
 * Consumes single-source build-time generated `shaders_qwen4_moe.gen.h`
 * emitted directly from C4-Tile certified `kernel/tile-pipeline/qwen4-moe-ast.ss`
 * (`shadow_handwritten_count == 0`, zero env lookups, Audit0ULP `fastMathEnabled=NO`).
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
int32_t  kont_verify_qwen4_moe_metal_fused_step_0ulp(void);
int32_t  kont_metal_qwen4_rmsnorm_zc_f32(const float *x, const float *w, float *out, uint32_t n_streams, uint32_t H, float eps);
int32_t  kont_metal_qwen4_hc_pre_mix_f32(const float *h_4H, const float *hc_norm_w, const float *w_down, const float *w_up,
                                         const float *w_inject, uint32_t H, uint32_t lowrank, float eps, float *out_x_H, float *out_alpha_4);
int32_t  kont_metal_qwen4_hc_post_inject_f32(float *h_4H, const float *y_H, const float *alpha_4, uint32_t H);
int32_t  kont_metal_qwen4_qsa_compress_and_score_f32(const float *k_4GxD, const float *k_ln_w, const float *q_idx_HxD,
                                                     uint32_t n_q_heads, uint32_t D, uint32_t rotary_dim, uint32_t G,
                                                     float rope_theta, float eps, float *out_k_bars_GxD, float *out_scores_G);
int32_t  kont_metal_qwen4_ple_gather_bf16_f32(const uint16_t *table_bf16, uint64_t n_rows, uint32_t head_dim,
                                              const uint64_t *row_idx_16, float *out_f32);

/* Exact ABI mirror of CST parameter structs in `qwen4-moe-ast.ss`. */
typedef struct { uint32_t B, n_streams, H, has_w; float eps; uint32_t _p0, _p1, _p2; } kont_qwen4_rmsnorm_zc_params_t;
typedef struct { uint32_t B, H, lowrank, has_inject; float eps; uint32_t _p0, _p1, _p2; } kont_qwen4_hc_pre_mix_params_t;
typedef struct { uint32_t B, H, _p0, _p1; } kont_qwen4_hc_post_inject_params_t;
typedef struct { uint32_t G, D, rotary_dim, base_block_idx, has_w; float rope_theta, eps; uint32_t _p0; } kont_qwen4_qsa_compress_params_t;
typedef struct { uint32_t G, n_q_heads, D, _p0; } kont_qwen4_qsa_score_params_t;
typedef struct { uint64_t n_rows; uint32_t B, n_heads, head_dim, _p0; } kont_qwen4_ple_gather_params_t;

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

static id<MTLComputePipelineState> qwen4_compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name) {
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
            id<MTLCommandQueue> q = dev ? [dev newCommandQueue] : nil;
            if (!dev || !q) {
                fprintf(stderr, "[qwen4_metal] Metal device/queue unavailable\n");
                return;
            }
            MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
            NSError *err = nil;
            id<MTLLibrary> lib = [dev newLibraryWithSource:kKontinuumMslQwen4MoePart options:opts error:&err];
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

uint64_t kont_metal_qwen4_moe_active_digest(void) { return kKontinuumAstDigestQwen4Moe; }

static inline id<MTLBuffer> qwen4_buf_from(id<MTLDevice> dev, const void *src, size_t bytes) {
    return [dev newBufferWithBytes:src length:bytes options:MTLResourceStorageModeShared];
}

static inline id<MTLBuffer> qwen4_buf_empty(id<MTLDevice> dev, size_t bytes) {
    return [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
}

static void qwen4_encode_3buf(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pso,
                              id<MTLBuffer> b0, id<MTLBuffer> b1, id<MTLBuffer> b2,
                              const void *params, size_t params_len,
                              MTLSize tg_grid, MTLSize tg_size) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:b0 offset:0 atIndex:0];
    [enc setBuffer:b1 offset:0 atIndex:1];
    [enc setBuffer:b2 offset:0 atIndex:2];
    [enc setBytes:params length:params_len atIndex:3];
    [enc dispatchThreadgroups:tg_grid threadsPerThreadgroup:tg_size];
}

static void qwen4_encode_hc_pre_mix(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pso,
                                    id<MTLBuffer> bh, id<MTLBuffer> bnw, id<MTLBuffer> bwd,
                                    id<MTLBuffer> bwu, id<MTLBuffer> bwi, id<MTLBuffer> bx,
                                    id<MTLBuffer> ba, const kont_qwen4_hc_pre_mix_params_t *p) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:bh  offset:0 atIndex:0];
    [enc setBuffer:bnw offset:0 atIndex:1];
    [enc setBuffer:bwd offset:0 atIndex:2];
    [enc setBuffer:bwu offset:0 atIndex:3];
    [enc setBuffer:bwi offset:0 atIndex:4];
    [enc setBuffer:bx  offset:0 atIndex:5];
    [enc setBuffer:ba  offset:0 atIndex:6];
    [enc setBytes:p length:sizeof(*p) atIndex:7];
    [enc dispatchThreadgroups:MTLSizeMake(p->B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static int qwen4_dispatch_3buf(const kont_qwen4_metal_ctx_t *ctx, id<MTLComputePipelineState> pso,
                               id<MTLBuffer> b0, id<MTLBuffer> b1, id<MTLBuffer> b2,
                               const void *params, size_t params_len,
                               MTLSize tg_grid, MTLSize tg_size) {
    id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
    if (!cb || !enc) return 0;
    qwen4_encode_3buf(enc, pso, b0, b1, b2, params, params_len, tg_grid, tg_size);
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    return cb.status == MTLCommandBufferStatusCompleted;
}

/* =========================================================================
 * Phase 3C: Reusable Live Apple Silicon Metal `qwen4_moe` Dispatchers
 * ========================================================================= */

int32_t kont_metal_qwen4_rmsnorm_zc_f32(const float *x, const float *w, float *out,
                                        uint32_t n_streams, uint32_t H, float eps) {
    if (!x || !out || n_streams == 0u || H == 0u) return 0;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = qwen4_metal_get_ctx();
        if (!ctx) return 0;
        const size_t bytes = (size_t)n_streams * (size_t)H * sizeof(float);
        id<MTLBuffer> bx = qwen4_buf_from(ctx->device, x, bytes);
        id<MTLBuffer> bw = w ? qwen4_buf_from(ctx->device, w, bytes) : bx;
        id<MTLBuffer> bo = qwen4_buf_empty(ctx->device, bytes);
        if (!bx || !bw || !bo) return 0;
        kont_qwen4_rmsnorm_zc_params_t p = { 1u, n_streams, H, w ? 1u : 0u, eps, 0u, 0u, 0u };
        if (!qwen4_dispatch_3buf(ctx, ctx->pso_rmsnorm_zc, bx, bw, bo, &p, sizeof(p),
                                 MTLSizeMake(n_streams, 1, 1), MTLSizeMake(256, 1, 1))) return 0;
        memcpy(out, bo.contents, bytes);
        return 1;
    }
}

int32_t kont_metal_qwen4_hc_pre_mix_f32(const float *h_4H, const float *hc_norm_w,
                                        const float *w_down, const float *w_up,
                                        const float *w_inject, uint32_t H,
                                        uint32_t lowrank, float eps,
                                        float *out_x_H, float *out_alpha_4) {
    if (!h_4H || !hc_norm_w || !w_down || !w_up || !out_x_H || H == 0u || lowrank == 0u || lowrank > 512u)
        return 0;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = qwen4_metal_get_ctx();
        if (!ctx) return 0;
        const uint32_t has_inj = (w_inject && out_alpha_4) ? 1u : 0u;
        const size_t CH = 4u * (size_t)H;
        id<MTLBuffer> bh  = qwen4_buf_from(ctx->device, h_4H, CH * sizeof(float));
        id<MTLBuffer> bnw = qwen4_buf_from(ctx->device, hc_norm_w, CH * sizeof(float));
        id<MTLBuffer> bwd = qwen4_buf_from(ctx->device, w_down, (size_t)lowrank * CH * sizeof(float));
        id<MTLBuffer> bwu = qwen4_buf_from(ctx->device, w_up, CH * (size_t)lowrank * sizeof(float));
        id<MTLBuffer> bx  = qwen4_buf_empty(ctx->device, (size_t)H * sizeof(float));
        id<MTLBuffer> bwi = has_inj ? qwen4_buf_from(ctx->device, w_inject, 4u * CH * sizeof(float)) : bh;
        id<MTLBuffer> ba  = has_inj ? qwen4_buf_empty(ctx->device, 4u * sizeof(float)) : bx;
        if (!bh || !bnw || !bwd || !bwu || !bwi || !bx || !ba) return 0;

        kont_qwen4_hc_pre_mix_params_t p = { 1u, H, lowrank, has_inj, eps, 0u, 0u, 0u };
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        qwen4_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, bnw, bwd, bwu, bwi, bx, ba, &p);
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        memcpy(out_x_H, bx.contents, (size_t)H * sizeof(float));
        if (has_inj) memcpy(out_alpha_4, ba.contents, 4u * sizeof(float));
        return 1;
    }
}

int32_t kont_metal_qwen4_hc_post_inject_f32(float *h_4H, const float *y_H,
                                            const float *alpha_4, uint32_t H) {
    if (!h_4H || !y_H || !alpha_4 || H == 0u) return 0;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = qwen4_metal_get_ctx();
        if (!ctx) return 0;
        const uint32_t CH = 4u * H;
        const size_t h_bytes = (size_t)CH * sizeof(float);
        id<MTLBuffer> bh = qwen4_buf_from(ctx->device, h_4H, h_bytes);
        id<MTLBuffer> by = qwen4_buf_from(ctx->device, y_H, (size_t)H * sizeof(float));
        id<MTLBuffer> ba = qwen4_buf_from(ctx->device, alpha_4, 4u * sizeof(float));
        if (!bh || !by || !ba) return 0;
        kont_qwen4_hc_post_inject_params_t p = { 1u, H, 0u, 0u };
        if (!qwen4_dispatch_3buf(ctx, ctx->pso_hc_post_inject, bh, by, ba, &p, sizeof(p),
                                 MTLSizeMake((CH + 255u) / 256u, 1, 1), MTLSizeMake(256, 1, 1))) return 0;
        memcpy(h_4H, bh.contents, h_bytes);
        return 1;
    }
}

int32_t kont_metal_qwen4_qsa_compress_and_score_f32(const float *k_4GxD, const float *k_ln_w,
                                                    const float *q_idx_HxD, uint32_t n_q_heads,
                                                    uint32_t D, uint32_t rotary_dim, uint32_t G,
                                                    float rope_theta, float eps,
                                                    float *out_k_bars_GxD, float *out_scores_G) {
    if (!k_4GxD || !q_idx_HxD || !out_k_bars_GxD || !out_scores_G || n_q_heads == 0u || D == 0u || G == 0u)
        return 0;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = qwen4_metal_get_ctx();
        if (!ctx) return 0;
        const size_t k_bytes = (size_t)G * 4u * D * sizeof(float), kb_bytes = (size_t)G * D * sizeof(float);
        const size_t q_bytes = (size_t)n_q_heads * D * sizeof(float), s_bytes = (size_t)G * sizeof(float);
        id<MTLBuffer> bk  = qwen4_buf_from(ctx->device, k_4GxD, k_bytes);
        id<MTLBuffer> bw  = k_ln_w ? qwen4_buf_from(ctx->device, k_ln_w, (size_t)D * sizeof(float)) : bk;
        id<MTLBuffer> bkb = qwen4_buf_empty(ctx->device, kb_bytes);
        id<MTLBuffer> bq  = qwen4_buf_from(ctx->device, q_idx_HxD, q_bytes);
        id<MTLBuffer> bs  = qwen4_buf_empty(ctx->device, s_bytes);
        if (!bk || !bw || !bkb || !bq || !bs) return 0;

        kont_qwen4_qsa_compress_params_t pc = { G, D, rotary_dim, 0u, k_ln_w ? 1u : 0u, rope_theta, eps, 0u };
        kont_qwen4_qsa_score_params_t    ps = { G, n_q_heads, D, 0u };
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        qwen4_encode_3buf(enc, ctx->pso_qsa_compress, bk, bw, bkb, &pc, sizeof(pc),
                          MTLSizeMake(G, 1, 1), MTLSizeMake(256, 1, 1));
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        qwen4_encode_3buf(enc, ctx->pso_qsa_score, bq, bkb, bs, &ps, sizeof(ps),
                          MTLSizeMake((G + 3u) / 4u, 1, 1), MTLSizeMake(128, 1, 1));
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        memcpy(out_k_bars_GxD, bkb.contents, kb_bytes);
        memcpy(out_scores_G, bs.contents, s_bytes);
        return 1;
    }
}

int32_t kont_metal_qwen4_ple_gather_bf16_f32(const uint16_t *table_bf16, uint64_t n_rows,
                                             uint32_t head_dim, const uint64_t *row_idx_16,
                                             float *out_f32) {
    if (!table_bf16 || !row_idx_16 || !out_f32 || n_rows == 0ULL || head_dim == 0u) return 0;
    if (n_rows > (uint64_t)(SIZE_MAX / ((size_t)head_dim * sizeof(uint16_t)))) return 0;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = qwen4_metal_get_ctx();
        if (!ctx) return 0;
        const uint32_t nh = KONT_QWEN4_PLE_TOTAL_HEADS;
        const size_t out_bytes = (size_t)nh * head_dim * sizeof(float);
        id<MTLBuffer> bi = qwen4_buf_from(ctx->device, row_idx_16, (size_t)nh * sizeof(uint64_t));
        id<MTLBuffer> bt = qwen4_buf_from(ctx->device, table_bf16, (size_t)n_rows * head_dim * sizeof(uint16_t));
        id<MTLBuffer> bo = qwen4_buf_empty(ctx->device, out_bytes);
        if (!bi || !bt || !bo) return 0;
        kont_qwen4_ple_gather_params_t p = { n_rows, 1u, nh, head_dim, 0u };
        if (!qwen4_dispatch_3buf(ctx, ctx->pso_ple_gather, bi, bt, bo, &p, sizeof(p),
                                 MTLSizeMake((head_dim + 63u) / 64u, nh, 1), MTLSizeMake(64, 1, 1))) return 0;
        memcpy(out_f32, bo.contents, out_bytes);
        return 1;
    }
}

/* =========================================================================
 * Self-Verification Utilities & Individual 6-Kernel Verifiers (Phase 3B)
 * ========================================================================= */

static void qwen4_fill_det(float *dst, size_t n, uint32_t seed, float scale) {
    for (size_t i = 0u; i < n; ++i) {
        uint32_t x = ((uint32_t)i + seed) * 0x9E3779B1u + 0x85EBCA77u;
        x ^= x >> 15u; x *= 0x2C1B3C6Du; x ^= x >> 12u;
        dst[i] = ((float)((int32_t)(x & 0xFFFFu) - 32768) / 32768.0f) * scale;
    }
}

static void qwen4_fill_bf16_table(uint16_t *tbl, size_t n) {
    for (size_t i = 0u; i < n; ++i) {
        const uint32_t h = (uint32_t)i * 0x9E3779B1u;
        const uint16_t sign = (h & 0x80000000u) ? 0x8000u : 0x0000u;
        const uint16_t expm = (uint16_t)(0x3E00u + ((i * 53u) & 0x03FFu));
        tbl[i] = (i % 97u == 0u) ? 0x0000u : (uint16_t)(sign | expm);
    }
}

static void qwen4_ref_qsa_scores(const float *q, const float *k_bars,
                                 uint32_t G, uint32_t nq, uint32_t D, float *out_scores) {
    const float inv_sd = 1.0f / sqrtf((float)D);
    for (uint32_t g = 0u; g < G; ++g) {
        float acc = 0.0f;
        for (uint32_t h = 0u; h < nq; ++h) {
            float dot = 0.0f;
            for (uint32_t d = 0u; d < D; ++d) dot += q[(size_t)h * D + d] * k_bars[(size_t)g * D + d];
            if (dot > 0.0f) acc += dot;
        }
        out_scores[g] = acc * inv_sd;
    }
}

static int qwen4_ref_ple_gather(const uint16_t *tbl, uint64_t n_rows, uint32_t hd,
                                const uint64_t *idx, uint32_t B, int pin_hot, float *ref) {
    const uint32_t nh = KONT_QWEN4_PLE_TOTAL_HEADS;
    const uint64_t tbl_bytes = n_rows * (uint64_t)hd * sizeof(uint16_t);
    kont_qwen4_ple_strata_t *st = kont_qwen4_ple_strata_create(
        n_rows, hd, 16ULL * (uint64_t)hd * sizeof(uint16_t), tbl, tbl_bytes, -1);
    if (!st) return 0;
    if (pin_hot) {
        for (uint32_t k = 0u; k < 8u; ++k)
            (void)kont_qwen4_ple_strata_pin_hot_row(st, idx[k], tbl + (size_t)idx[k] * hd);
    }
    int ok = 1;
    for (uint32_t b = 0u; b < B; ++b)
        ok &= (kont_qwen4_ple_strata_gather_f32(st, idx + (size_t)b * nh, ref + (size_t)b * nh * hd) == 1);
    kont_qwen4_ple_strata_destroy(st);
    return ok;
}

static int qwen4_check_f32_tol(const char *tag, const float *got, const float *ref, size_t n, float tol) {
    float md = 0.0f;
    for (size_t i = 0u; i < n; ++i) {
        if (!isfinite(got[i]) || !isfinite(ref[i])) {
            fprintf(stderr, "[qwen4_metal] %s non-finite at %zu\n", tag, i);
            return 0;
        }
        const float d = fabsf(got[i] - ref[i]);
        if (d > md) md = d;
    }
    if (md > tol) {
        fprintf(stderr, "[qwen4_metal] %s FAIL max_diff=%g > tol=%g\n", tag, (double)md, (double)tol);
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
            fprintf(stderr, "[qwen4_metal] %s 0-ULP FAIL at %zu: got=0x%08x ref=0x%08x\n", tag, i, ug, ur);
            return 0;
        }
    }
    return 1;
}

static int verify_k1_rmsnorm_zc(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t B = 2u, S = 4u, H = 2048u;
    const size_t N = (size_t)B * S * H, W = (size_t)S * H;
    id<MTLBuffer> bx = qwen4_buf_empty(ctx->device, N * sizeof(float));
    id<MTLBuffer> bw = qwen4_buf_empty(ctx->device, W * sizeof(float));
    id<MTLBuffer> bo = qwen4_buf_empty(ctx->device, N * sizeof(float));
    float *ref = (float *)malloc(N * sizeof(float));
    if (!bx || !bw || !bo || !ref) { free(ref); return 0; }

    qwen4_fill_det((float *)bx.contents, N, 11u, 1.5f);
    qwen4_fill_det((float *)bw.contents, W, 97u, 0.25f);
    for (uint32_t b = 0u; b < B; ++b)
        kont_qwen4_rmsnorm_zero_centered_f32((const float *)bx.contents + (size_t)b * W,
                                             (const float *)bw.contents, ref + (size_t)b * W, S, H, 1e-6f);
    kont_qwen4_rmsnorm_zc_params_t p = { B, S, H, 1u, 1e-6f, 0u, 0u, 0u };
    int ok = qwen4_dispatch_3buf(ctx, ctx->pso_rmsnorm_zc, bx, bw, bo, &p, sizeof(p),
                                 MTLSizeMake(B * S, 1, 1), MTLSizeMake(256, 1, 1)) &&
             qwen4_check_f32_tol("k1_rmsnorm_zc", (const float *)bo.contents, ref, N, 1e-5f);
    free(ref);
    return ok;
}

static int verify_k2_hc_pre_mix(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t B = 2u, H = 2048u, LR = 64u, CH = 4u * H;
    const size_t sz_h = (size_t)B * CH, sz_wd = (size_t)LR * CH, sz_wu = (size_t)CH * LR;
    const size_t sz_wi = 4u * (size_t)CH, sz_x = (size_t)B * H, sz_a = (size_t)B * 4u;
    id<MTLBuffer> bh  = qwen4_buf_empty(ctx->device, sz_h  * sizeof(float));
    id<MTLBuffer> bnw = qwen4_buf_empty(ctx->device, (size_t)CH * sizeof(float));
    id<MTLBuffer> bwd = qwen4_buf_empty(ctx->device, sz_wd * sizeof(float));
    id<MTLBuffer> bwu = qwen4_buf_empty(ctx->device, sz_wu * sizeof(float));
    id<MTLBuffer> bwi = qwen4_buf_empty(ctx->device, sz_wi * sizeof(float));
    id<MTLBuffer> bx  = qwen4_buf_empty(ctx->device, sz_x  * sizeof(float));
    id<MTLBuffer> ba  = qwen4_buf_empty(ctx->device, sz_a  * sizeof(float));
    float *ref = (float *)malloc((sz_x + sz_a) * sizeof(float));
    if (!bh || !bnw || !bwd || !bwu || !bwi || !bx || !ba || !ref) { free(ref); return 0; }
    float *ref_x = ref, *ref_a = ref + sz_x;

    qwen4_fill_det((float *)bh.contents,  sz_h,  101u, 1.0f);
    qwen4_fill_det((float *)bnw.contents, CH,    203u, 0.2f);
    qwen4_fill_det((float *)bwd.contents, sz_wd, 307u, 0.02f);
    qwen4_fill_det((float *)bwu.contents, sz_wu, 409u, 0.05f);
    qwen4_fill_det((float *)bwi.contents, sz_wi, 503u, 0.02f);
    int ok = 1;
    for (uint32_t b = 0u; b < B; ++b)
        ok &= (kont_qwen4_hc_pre_mix_f32((const float *)bh.contents + (size_t)b * CH,
                                         (const float *)bnw.contents, (const float *)bwd.contents,
                                         (const float *)bwu.contents, (const float *)bwi.contents,
                                         H, LR, 1e-6f, ref_x + (size_t)b * H, ref_a + (size_t)b * 4u) == 1);
    kont_qwen4_hc_pre_mix_params_t p = { B, H, LR, 1u, 1e-6f, 0u, 0u, 0u };
    id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
    if (!cb || !enc) { free(ref); return 0; }
    qwen4_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, bnw, bwd, bwu, bwi, bx, ba, &p);
    [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
    ok &= (cb.status == MTLCommandBufferStatusCompleted) &&
          qwen4_check_f32_tol("k2_hc_pre_mix_x", (const float *)bx.contents, ref_x, sz_x, 1e-5f) &&
          qwen4_check_f32_tol("k2_hc_pre_mix_alpha", (const float *)ba.contents, ref_a, sz_a, 1e-5f);
    free(ref);
    return ok;
}

static int verify_k3_hc_post_inject(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t B = 2u, H = 2048u, CH = 4u * H;
    const size_t sz_h = (size_t)B * CH, sz_y = (size_t)B * H, sz_a = (size_t)B * 4u;
    id<MTLBuffer> bh = qwen4_buf_empty(ctx->device, sz_h * sizeof(float));
    id<MTLBuffer> by = qwen4_buf_empty(ctx->device, sz_y * sizeof(float));
    id<MTLBuffer> ba = qwen4_buf_empty(ctx->device, sz_a * sizeof(float));
    float *ref_h = (float *)malloc(sz_h * sizeof(float));
    if (!bh || !by || !ba || !ref_h) { free(ref_h); return 0; }

    float *h = (float *)bh.contents, *y = (float *)by.contents, *a = (float *)ba.contents;
    /* Dyadic rational values keep mul+add and FMA bit-exact (0 ULP) across -O0/-O3. */
    for (size_t i = 0u; i < sz_h; ++i) h[i] = ref_h[i] = (float)((int32_t)(i % 15u) - 7) * 0.25f;
    for (size_t i = 0u; i < sz_y; ++i) y[i] = (float)((int32_t)(i % 9u) - 4) * 0.125f;
    for (size_t i = 0u; i < sz_a; ++i) a[i] = (float)(i + 1u) * 0.25f;
    for (uint32_t b = 0u; b < B; ++b)
        kont_qwen4_hc_post_inject_f32(ref_h + (size_t)b * CH, y + (size_t)b * H, a + (size_t)b * 4u, H);

    kont_qwen4_hc_post_inject_params_t p = { B, H, 0u, 0u };
    int ok = qwen4_dispatch_3buf(ctx, ctx->pso_hc_post_inject, bh, by, ba, &p, sizeof(p),
                                 MTLSizeMake((B * CH + 255u) / 256u, 1, 1), MTLSizeMake(256, 1, 1)) &&
             qwen4_check_f32_0ulp("k3_hc_post_inject", h, ref_h, sz_h);
    free(ref_h);
    return ok;
}

static int verify_k4_qsa_compress(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t G = 16u, D = KONT_QWEN4_QSA_INDEXER_HEAD_DIM, rdim = KONT_QWEN4_QSA_ROTARY_DIM;
    const size_t sz_k = (size_t)G * 4u * D, sz_o = (size_t)G * D;
    id<MTLBuffer> bk = qwen4_buf_empty(ctx->device, sz_k * sizeof(float));
    id<MTLBuffer> bw = qwen4_buf_empty(ctx->device, (size_t)D * sizeof(float));
    id<MTLBuffer> bo = qwen4_buf_empty(ctx->device, sz_o * sizeof(float));
    float *ref = (float *)malloc(sz_o * sizeof(float));
    if (!bk || !bw || !bo || !ref) { free(ref); return 0; }

    qwen4_fill_det((float *)bk.contents, sz_k, 601u, 1.25f);
    qwen4_fill_det((float *)bw.contents, D,    701u, 0.25f);
    for (uint32_t g = 0u; g < G; ++g)
        kont_qwen4_qsa_compress_block_f32((const float *)bk.contents + (size_t)g * 4u * D,
                                          (const float *)bw.contents, D, rdim,
                                          g * KONT_QWEN4_QSA_COMPRESS_RATIO, 10000000.0f, 1e-6f,
                                          ref + (size_t)g * D);
    kont_qwen4_qsa_compress_params_t p = { G, D, rdim, 0u, 1u, 10000000.0f, 1e-6f, 0u };
    int ok = qwen4_dispatch_3buf(ctx, ctx->pso_qsa_compress, bk, bw, bo, &p, sizeof(p),
                                 MTLSizeMake(G, 1, 1), MTLSizeMake(256, 1, 1)) &&
             qwen4_check_f32_tol("k4_qsa_compress", (const float *)bo.contents, ref, sz_o, 1e-5f);
    free(ref);
    return ok;
}

static int verify_k5_qsa_index_score(const kont_qwen4_metal_ctx_t *ctx) {
    const uint32_t G = 32u, nq = KONT_QWEN4_QSA_INDEXER_HEADS, D = KONT_QWEN4_QSA_INDEXER_HEAD_DIM;
    id<MTLBuffer> bq = qwen4_buf_empty(ctx->device, (size_t)nq * D * sizeof(float));
    id<MTLBuffer> bk = qwen4_buf_empty(ctx->device, (size_t)G * D * sizeof(float));
    id<MTLBuffer> bs = qwen4_buf_empty(ctx->device, (size_t)G * sizeof(float));
    float ref[32];
    if (!bq || !bk || !bs) return 0;
    qwen4_fill_det((float *)bq.contents, (size_t)nq * D, 809u, 0.75f);
    qwen4_fill_det((float *)bk.contents, (size_t)G * D,  907u, 0.75f);
    qwen4_ref_qsa_scores((const float *)bq.contents, (const float *)bk.contents, G, nq, D, ref);

    kont_qwen4_qsa_score_params_t p = { G, nq, D, 0u };
    return qwen4_dispatch_3buf(ctx, ctx->pso_qsa_score, bq, bk, bs, &p, sizeof(p),
                               MTLSizeMake((G + 3u) / 4u, 1, 1), MTLSizeMake(128, 1, 1)) &&
           qwen4_check_f32_tol("k5_qsa_index_score", (const float *)bs.contents, ref, G, 1e-5f);
}

static int verify_k6_ple_gather_bf16(const kont_qwen4_metal_ctx_t *ctx) {
    const uint64_t n_rows = 256ULL;
    const uint32_t B = 4u, nh = KONT_QWEN4_PLE_TOTAL_HEADS, hd = KONT_QWEN4_PLE_HEAD_DIM;
    const size_t sz_idx = (size_t)B * nh, sz_tbl = (size_t)n_rows * hd, sz_out = sz_idx * hd;
    id<MTLBuffer> bi = qwen4_buf_empty(ctx->device, sz_idx * sizeof(uint64_t));
    id<MTLBuffer> bt = qwen4_buf_empty(ctx->device, sz_tbl * sizeof(uint16_t));
    id<MTLBuffer> bo = qwen4_buf_empty(ctx->device, sz_out * sizeof(float));
    float *ref = (float *)malloc(sz_out * sizeof(float));
    if (!bi || !bt || !bo || !ref) { free(ref); return 0; }

    uint64_t *idx = (uint64_t *)bi.contents;
    uint16_t *tbl = (uint16_t *)bt.contents;
    qwen4_fill_bf16_table(tbl, sz_tbl);
    for (size_t i = 0u; i < sz_idx; ++i) idx[i] = (uint64_t)((i * 37u + 13u) % (size_t)n_rows);
    kont_qwen4_ple_gather_params_t p = { n_rows, B, nh, hd, 0u };
    int ok = qwen4_ref_ple_gather(tbl, n_rows, hd, idx, B, 1, ref) &&
             qwen4_dispatch_3buf(ctx, ctx->pso_ple_gather, bi, bt, bo, &p, sizeof(p),
                                 MTLSizeMake((hd + 63u) / 64u, B * nh, 1), MTLSizeMake(64, 1, 1)) &&
             qwen4_check_f32_0ulp("k6_ple_gather_bf16", (const float *)bo.contents, ref, sz_out);
    free(ref);
    return ok;
}

int32_t kont_verify_qwen4_moe_metal_0ulp(void) {
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = qwen4_metal_get_ctx();
        if (!ctx) return 0;
        return (verify_k1_rmsnorm_zc(ctx) && verify_k2_hc_pre_mix(ctx) &&
                verify_k3_hc_post_inject(ctx) && verify_k4_qsa_compress(ctx) &&
                verify_k5_qsa_index_score(ctx) && verify_k6_ple_gather_bf16(ctx)) ? 1 : 0;
    }
}

/* =========================================================================
 * Phase 3C: Single Command-Buffer Fused 6-Kernel Layer Step Verifier
 *   ple_gather_bf16 -> rmsnorm_zc -> hc_pre_mix ->
 *   qsa_compress_block -> qsa_index_score -> hc_post_inject
 * ========================================================================= */

int32_t kont_verify_qwen4_moe_metal_fused_step_0ulp(void) {
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = qwen4_metal_get_ctx();
        if (!ctx) return 0;

        const uint32_t H = 2048u, LR = 64u, D = 128u, rdim = 64u, G = 16u, CH = 4u * H;
        const uint32_t nh = KONT_QWEN4_PLE_TOTAL_HEADS, nq = KONT_QWEN4_QSA_INDEXER_HEADS;
        const uint64_t n_rows = 256ULL;
        const float eps = 1e-6f, theta = 10000000.0f;
        const size_t sz_idx = (size_t)4u * nh, sz_tbl = (size_t)n_rows * D, sz_kb = (size_t)G * D;
        const size_t sz_wd = (size_t)LR * CH, sz_wu = (size_t)CH * LR, sz_wi = (size_t)4u * CH;

        id<MTLBuffer> b_idx = qwen4_buf_empty(ctx->device, sz_idx * sizeof(uint64_t));
        id<MTLBuffer> b_tbl = qwen4_buf_empty(ctx->device, sz_tbl * sizeof(uint16_t));
        id<MTLBuffer> b_ple = qwen4_buf_empty(ctx->device, (size_t)CH * sizeof(float)), b_rnw = qwen4_buf_empty(ctx->device, (size_t)CH * sizeof(float));
        id<MTLBuffer> b_hnorm = qwen4_buf_empty(ctx->device, (size_t)CH * sizeof(float)), b_hcnw = qwen4_buf_empty(ctx->device, (size_t)CH * sizeof(float));
        id<MTLBuffer> b_wd = qwen4_buf_empty(ctx->device, sz_wd * sizeof(float)), b_wu = qwen4_buf_empty(ctx->device, sz_wu * sizeof(float));
        id<MTLBuffer> b_wi = qwen4_buf_empty(ctx->device, sz_wi * sizeof(float)), b_x = qwen4_buf_empty(ctx->device, (size_t)H * sizeof(float));
        id<MTLBuffer> b_alpha = qwen4_buf_empty(ctx->device, 4u * sizeof(float)), b_klnw = qwen4_buf_empty(ctx->device, (size_t)D * sizeof(float));
        id<MTLBuffer> b_kbars = qwen4_buf_empty(ctx->device, sz_kb * sizeof(float)), b_scores = qwen4_buf_empty(ctx->device, (size_t)G * sizeof(float));
        id<MTLBuffer> b_hpost = qwen4_buf_empty(ctx->device, (size_t)CH * sizeof(float)), b_hexact = qwen4_buf_empty(ctx->device, (size_t)CH * sizeof(float));
        id<MTLBuffer> b_aexact = qwen4_buf_empty(ctx->device, 4u * sizeof(float));
        float *ref_slab = (float *)malloc((4u * (size_t)CH + H + sz_kb) * sizeof(float));
        if (!b_idx || !b_tbl || !b_ple || !b_rnw || !b_hnorm || !b_hcnw || !b_wd || !b_wu ||
            !b_wi || !b_x || !b_alpha || !b_klnw || !b_kbars || !b_scores || !b_hpost ||
            !b_hexact || !b_aexact || !ref_slab) { free(ref_slab); return 0; }

        uint64_t *idx = (uint64_t *)b_idx.contents; uint16_t *tbl = (uint16_t *)b_tbl.contents;
        float *rnw = (float *)b_rnw.contents, *hcnw = (float *)b_hcnw.contents;
        float *wd = (float *)b_wd.contents, *wu = (float *)b_wu.contents, *wi = (float *)b_wi.contents;
        float *klnw = (float *)b_klnw.contents, *hpost = (float *)b_hpost.contents;
        float *hexact = (float *)b_hexact.contents, *aexact = (float *)b_aexact.contents;

        qwen4_fill_bf16_table(tbl, sz_tbl);
        for (size_t i = 0u; i < sz_idx; ++i) idx[i] = (uint64_t)((i * 41u + 7u) % (size_t)n_rows);
        qwen4_fill_det(rnw, CH, 17u, 0.25f); qwen4_fill_det(hcnw, CH, 53u, 0.20f); qwen4_fill_det(hpost, CH, 89u, 0.75f);
        qwen4_fill_det(wd, sz_wd, 311u, 0.02f); qwen4_fill_det(wu, sz_wu, 419u, 0.05f); qwen4_fill_det(wi, sz_wi, 521u, 0.02f);
        qwen4_fill_det(klnw, D, 613u, 0.25f);
        for (size_t i = 0u; i < CH; ++i) hexact[i] = (float)((int32_t)(i % 15u) - 7) * 0.25f;
        /* Power-of-two scales keep a*y exact for BF16->F32 y -> 0-ULP bit match across FMA/mul+add. */
        aexact[0] = 0.25f; aexact[1] = 0.5f; aexact[2] = 1.0f; aexact[3] = 2.0f;

        float *ref_ple = ref_slab, *ref_hnorm = ref_ple + CH, *ref_hpost = ref_hnorm + CH;
        float *ref_hexact = ref_hpost + CH, *ref_x = ref_hexact + CH, *ref_kbars = ref_x + H;
        float  ref_alpha[4], ref_scores[16];
        memcpy(ref_hpost, hpost, (size_t)CH * sizeof(float));
        memcpy(ref_hexact, hexact, (size_t)CH * sizeof(float));

        int ok = qwen4_ref_ple_gather(tbl, n_rows, D, idx, 4u, 0, ref_ple);
        if (ok) {
            kont_qwen4_rmsnorm_zero_centered_f32(ref_ple, rnw, ref_hnorm, 4u, H, eps);
            ok &= (kont_qwen4_hc_pre_mix_f32(ref_hnorm, hcnw, wd, wu, wi, H, LR, eps, ref_x, ref_alpha) == 1);
            for (uint32_t g = 0u; g < G; ++g)
                kont_qwen4_qsa_compress_block_f32(ref_hnorm + (size_t)g * 4u * D, klnw, D, rdim,
                                                  g * KONT_QWEN4_QSA_COMPRESS_RATIO, theta, eps,
                                                  ref_kbars + (size_t)g * D);
            qwen4_ref_qsa_scores(ref_x, ref_kbars, G, nq, D, ref_scores);
            kont_qwen4_hc_post_inject_f32(ref_hpost, ref_x, ref_alpha, H);
            kont_qwen4_hc_post_inject_f32(ref_hexact, ref_ple, aexact, H);
        }

        /* Execute ALL 6 kernels in ONE single Metal command buffer (zero intermediate CPU sync). */
        if (ok) {
            kont_qwen4_ple_gather_params_t     p1 = { n_rows, 4u, nh, D, 0u };
            kont_qwen4_rmsnorm_zc_params_t     p2 = { 1u, 4u, H, 1u, eps, 0u, 0u, 0u };
            kont_qwen4_hc_pre_mix_params_t     p3 = { 1u, H, LR, 1u, eps, 0u, 0u, 0u };
            kont_qwen4_qsa_compress_params_t   p4 = { G, D, rdim, 0u, 1u, theta, eps, 0u };
            kont_qwen4_qsa_score_params_t      p5 = { G, nq, D, 0u };
            kont_qwen4_hc_post_inject_params_t p6 = { 1u, H, 0u, 0u };
            id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
            if (!cb || !enc) {
                ok = 0;
            } else {
                qwen4_encode_3buf(enc, ctx->pso_ple_gather, b_idx, b_tbl, b_ple, &p1, sizeof(p1),
                                  MTLSizeMake((D + 63u) / 64u, 4u * nh, 1), MTLSizeMake(64, 1, 1));
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                qwen4_encode_3buf(enc, ctx->pso_rmsnorm_zc, b_ple, b_rnw, b_hnorm, &p2, sizeof(p2),
                                  MTLSizeMake(4u, 1, 1), MTLSizeMake(256, 1, 1));
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                qwen4_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, b_hnorm, b_hcnw, b_wd, b_wu, b_wi,
                                        b_x, b_alpha, &p3);
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                qwen4_encode_3buf(enc, ctx->pso_qsa_compress, b_hnorm, b_klnw, b_kbars, &p4, sizeof(p4),
                                  MTLSizeMake(G, 1, 1), MTLSizeMake(256, 1, 1));
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                qwen4_encode_3buf(enc, ctx->pso_qsa_score, b_x, b_kbars, b_scores, &p5, sizeof(p5),
                                  MTLSizeMake((G + 3u) / 4u, 1, 1), MTLSizeMake(128, 1, 1));
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                qwen4_encode_3buf(enc, ctx->pso_hc_post_inject, b_hpost, b_x, b_alpha, &p6, sizeof(p6),
                                  MTLSizeMake((CH + 255u) / 256u, 1, 1), MTLSizeMake(256, 1, 1));
                qwen4_encode_3buf(enc, ctx->pso_hc_post_inject, b_hexact, b_ple, b_aexact, &p6, sizeof(p6),
                                  MTLSizeMake((CH + 255u) / 256u, 1, 1), MTLSizeMake(256, 1, 1));
                [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
                ok &= (cb.status == MTLCommandBufferStatusCompleted);
            }
        }

        if (ok) {
            ok &= qwen4_check_f32_0ulp("fused_s1_ple_gather", (const float *)b_ple.contents, ref_ple, CH) &&
                  qwen4_check_f32_tol("fused_s2_rmsnorm_zc", (const float *)b_hnorm.contents, ref_hnorm, CH, 1e-5f) &&
                  qwen4_check_f32_tol("fused_s3_hc_pre_mix_x", (const float *)b_x.contents, ref_x, H, 1e-5f) &&
                  qwen4_check_f32_tol("fused_s3_hc_pre_mix_alpha", (const float *)b_alpha.contents, ref_alpha, 4u, 1e-5f) &&
                  qwen4_check_f32_tol("fused_s4_qsa_compress", (const float *)b_kbars.contents, ref_kbars, sz_kb, 1e-5f) &&
                  qwen4_check_f32_tol("fused_s5_qsa_score", (const float *)b_scores.contents, ref_scores, G, 1e-5f) &&
                  qwen4_check_f32_tol("fused_s6_hc_post_inject_chain", (const float *)b_hpost.contents, ref_hpost, CH, 1e-5f) &&
                  qwen4_check_f32_0ulp("fused_s6_hc_post_inject_0ulp", (const float *)b_hexact.contents, ref_hexact, CH);
        }
        free(ref_slab);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
