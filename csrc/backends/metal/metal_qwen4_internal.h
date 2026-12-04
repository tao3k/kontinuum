/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal Apple Silicon Metal context, ABI parameter mirrors, and command
 * encoder helpers shared between `metal_qwen4_moe_dispatch.m` and
 * `metal_qwen4_moe_full.m` (single-source C4-Tile PSOs, `fastMathEnabled=NO`).
 */

#ifndef KONT_METAL_QWEN4_INTERNAL_H
#define KONT_METAL_QWEN4_INTERNAL_H

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stddef.h>
#include <stdint.h>

/* Public C ABI declarations for reusable Metal `qwen4_moe` dispatchers. */
uint64_t kont_metal_qwen4_moe_active_digest(void);
int32_t  kont_verify_qwen4_moe_metal_0ulp(void);
int32_t  kont_verify_qwen4_moe_metal_fused_step_0ulp(void);
int32_t  kont_metal_qwen4_rmsnorm_zc_f32(const float *x, const float *w, float *out, uint32_t n_streams, uint32_t H, float eps);
int32_t  kont_metal_qwen4_hc_pre_mix_f32(const float *h_4H, const float *hc_norm_w, const float *w_down, const float *w_up,
                                         const float *w_inject, uint32_t H, uint32_t lowrank, float eps, float *out_x_H, float *out_alpha_4);
int32_t  kont_metal_qwen4_hc_post_inject_f32(float *h_4H, const float *y_H, const float *alpha_4, uint32_t H);
int32_t  kont_metal_qwen4_qsa_compress_and_score_f32(const float *k_4GxD, const float *k_ln_w, const float *q_idx_HxD, uint32_t n_q_heads,
                                                     uint32_t D, uint32_t rotary_dim, uint32_t G, float rope_theta, float eps,
                                                     float *out_k_bars_GxD, float *out_scores_G);
int32_t  kont_metal_qwen4_ple_gather_bf16_f32(const uint16_t *table_bf16, uint64_t n_rows, uint32_t head_dim, const uint64_t *row_idx_16, float *out_f32);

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

const kont_qwen4_metal_ctx_t *kont_qwen4_metal_get_ctx(void);

static inline id<MTLBuffer> qwen4_buf_from(id<MTLDevice> dev, const void *src, size_t bytes) {
    return [dev newBufferWithBytes:src length:bytes options:MTLResourceStorageModeShared];
}
static inline id<MTLBuffer> qwen4_buf_empty(id<MTLDevice> dev, size_t bytes) {
    return [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
}
static inline void qwen4_encode_3buf(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pso,
                                     id<MTLBuffer> b0, id<MTLBuffer> b1, id<MTLBuffer> b2,
                                     const void *params, size_t params_len, MTLSize tg_grid, MTLSize tg_size) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:b0 offset:0 atIndex:0]; [enc setBuffer:b1 offset:0 atIndex:1]; [enc setBuffer:b2 offset:0 atIndex:2];
    [enc setBytes:params length:params_len atIndex:3];
    [enc dispatchThreadgroups:tg_grid threadsPerThreadgroup:tg_size];
}
static inline void qwen4_encode_hc_pre_mix(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pso,
                                           id<MTLBuffer> bh, id<MTLBuffer> bnw, id<MTLBuffer> bwd,
                                           id<MTLBuffer> bwu, id<MTLBuffer> bwi, id<MTLBuffer> bx,
                                           id<MTLBuffer> ba, const kont_qwen4_hc_pre_mix_params_t *p) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:bh offset:0 atIndex:0]; [enc setBuffer:bnw offset:0 atIndex:1]; [enc setBuffer:bwd offset:0 atIndex:2];
    [enc setBuffer:bwu offset:0 atIndex:3]; [enc setBuffer:bwi offset:0 atIndex:4]; [enc setBuffer:bx offset:0 atIndex:5];
    [enc setBuffer:ba offset:0 atIndex:6]; [enc setBytes:p length:sizeof(*p) atIndex:7];
    [enc dispatchThreadgroups:MTLSizeMake(p->B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}
static inline int qwen4_dispatch_3buf(const kont_qwen4_metal_ctx_t *ctx, id<MTLComputePipelineState> pso,
                                      id<MTLBuffer> b0, id<MTLBuffer> b1, id<MTLBuffer> b2,
                                      const void *params, size_t params_len, MTLSize tg_grid, MTLSize tg_size) {
    id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
    id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
    if (!cb || !enc) return 0;
    qwen4_encode_3buf(enc, pso, b0, b1, b2, params, params_len, tg_grid, tg_size);
    [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
    return cb.status == MTLCommandBufferStatusCompleted;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
#endif /* KONT_METAL_QWEN4_INTERNAL_H */
