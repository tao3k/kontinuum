/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal Objective-C/Metal runtime structs and host/GPU parameter layouts
 * shared between `kontinuum_metal_runtime.m` and `kontinuum_metal_exec.m`.
 */

#ifndef KONTINUUM_METAL_INTERNAL_H
#define KONTINUUM_METAL_INTERNAL_H

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <dispatch/dispatch.h>

#include "kontinuum_internal.h"

typedef struct {
    id<MTLDevice>               device;
    id<MTLCommandQueue>         queue;
    id<MTLComputePipelineState> pso_embed;
    id<MTLComputePipelineState> pso_embed_f16;
    id<MTLComputePipelineState> pso_embed_q4;
    id<MTLComputePipelineState> pso_f32_to_f16;
    id<MTLComputePipelineState> pso_rmsnorm_0ulp;
    id<MTLComputePipelineState> pso_gemm_0ulp;
    id<MTLComputePipelineState> pso_gemv_f16_0ulp;
    id<MTLComputePipelineState> pso_gemm_q4_8x32;
    id<MTLComputePipelineState> pso_gemm_q4_8x64;
    id<MTLComputePipelineState> pso_gemm_q4_16x64;
    id<MTLComputePipelineState> pso_gemm_q4_32x64;
    id<MTLComputePipelineState> pso_gemm_q4_64x64;
    id<MTLComputePipelineState> pso_rope_scatter;
    id<MTLComputePipelineState> pso_rope_scatter_f16;
    id<MTLComputePipelineState> pso_paged_gqa;
    id<MTLComputePipelineState> pso_paged_gqa_f16;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_d128;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_d64;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_merge;
    id<MTLComputePipelineState> pso_residual_add;
    id<MTLComputePipelineState> pso_swiglu;
    id<MTLComputePipelineState> pso_bitset_argmax;
    char                        dev_name[128];
    int32_t                     unified_memory;
    uint32_t                    working_set_mb;
    int32_t                     ready;
} kont_metal_runtime_t;

typedef struct { uint32_t B; uint32_t H; float eps; } host_rms_params_t;
typedef struct { uint32_t B; uint32_t N; uint32_t K; } host_gemm_params_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t N; uint32_t K; uint32_t _pad; } host_q4_gemm_params_t;
typedef struct { uint32_t B; uint32_t H; } host_embed_params_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t H; } host_q4_embed_params_t;
typedef struct {
    uint32_t B, H, KV, n_heads, n_kv_heads, head_dim, layer, tokens_per_block,
             block_stride_elems, max_blocks_per_seq, has_bias, rope_neox;
    float    rope_theta;
} host_rope_params_t;
typedef struct { uint32_t B; uint32_t V; uint32_t n_words; } host_argmax_params_t;

kont_metal_runtime_t *kont_metal_rt_get(void);

#endif /* KONT_ENABLE_METAL && __APPLE__ */
#endif /* KONTINUUM_METAL_INTERNAL_H */
