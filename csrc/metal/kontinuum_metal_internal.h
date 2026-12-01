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
#include <stdatomic.h>

#include "kontinuum_internal.h"

typedef struct {
    id<MTLDevice>               device;
    id<MTLCommandQueue>         queue;
    id<MTLSharedEvent>          wake_event;
    MTLSharedEventListener     *wake_listener;
    _Atomic uint64_t            wake_seq;
    id<MTLComputePipelineState> pso_embed;
    id<MTLComputePipelineState> pso_embed_f16;
    id<MTLComputePipelineState> pso_embed_q4;
    id<MTLComputePipelineState> pso_f32_to_f16;
    id<MTLComputePipelineState> pso_rmsnorm_0ulp;
    id<MTLComputePipelineState> pso_rmsnorm_f16a_0ulp;
    id<MTLComputePipelineState> pso_splitk_res_rmsnorm_f16a_0ulp;
    id<MTLComputePipelineState> pso_splitk_res_rmsnorm_f32_0ulp;
    id<MTLComputePipelineState> pso_gemm_0ulp;
    id<MTLComputePipelineState> pso_gemv_f16_0ulp;
    id<MTLComputePipelineState> pso_gemm_f16_strict_tile;
    id<MTLComputePipelineState> pso_gate_up_strict;
    id<MTLComputePipelineState> pso_pack_gate_up;
    id<MTLComputePipelineState> pso_flash_strict_d64;
    id<MTLComputePipelineState> pso_flash_strict_1row_d64;
    id<MTLComputePipelineState> pso_flash_strict_merge;
    id<MTLComputePipelineState> pso_gemm_f16_8x32;
    id<MTLComputePipelineState> pso_gemm_f16_8x64;
    id<MTLComputePipelineState> pso_gemm_f16_16x64;
    id<MTLComputePipelineState> pso_gemm_f16_32x64;
    id<MTLComputePipelineState> pso_gemm_f16_64x64;
    id<MTLComputePipelineState> pso_gemm_f16_64x64_dirA;
    id<MTLComputePipelineState> pso_lm_head_sparse_f16;
    id<MTLComputePipelineState> pso_lm_head_sparse_q4;
    id<MTLComputePipelineState> pso_gemv_q4_0ulp;
    id<MTLComputePipelineState> pso_gemv_q4_0ulp_b4;
    id<MTLComputePipelineState> pso_splitk_reduce;
    id<MTLComputePipelineState> pso_gemm_q4_8sg_8x64;
    id<MTLComputePipelineState> pso_gemm_q4_1sg_8x16;
    id<MTLComputePipelineState> pso_gemm_q4_1sg_8x16_f16a;
    id<MTLComputePipelineState> pso_gate_up_swiglu_q4_1sg_8x8;
    id<MTLComputePipelineState> pso_gate_up_swiglu_q4_8x64;
    id<MTLComputePipelineState> pso_gate_up_swiglu_q4_32x64;
    id<MTLComputePipelineState> pso_gate_up_swiglu_q4_64x64;
    id<MTLComputePipelineState> pso_gate_up_swiglu_q4_64x32_f16a;
    id<MTLComputePipelineState> pso_gemm_q4_8x32;
    id<MTLComputePipelineState> pso_gemm_q4_8x64;
    id<MTLComputePipelineState> pso_gemm_q4_16x64;
    id<MTLComputePipelineState> pso_gemm_q4_32x64;
    id<MTLComputePipelineState> pso_gemm_q4_64x64;
    id<MTLComputePipelineState> pso_gemm_q4_64x64_f16a;
    id<MTLComputePipelineState> pso_gemm_q4_4sg_64x64_bk64_f16a;
    id<MTLComputePipelineState> pso_gemv_q4_seqfma_b1_f16a;
    id<MTLComputePipelineState> pso_gate_up_swiglu_q4_seqfma_b1_f16io;
    id<MTLComputePipelineState> pso_gate_up_swiglu_q4_1sg_8x16_f16io;
    id<MTLComputePipelineState> pso_gate_up_swiglu_q4_64x32_f16io;
    id<MTLComputePipelineState> pso_rope_scatter;
    id<MTLComputePipelineState> pso_rope_scatter_f16;
    id<MTLComputePipelineState> pso_paged_gqa;
    id<MTLComputePipelineState> pso_paged_gqa_f16;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_d128;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_d64;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_1row_d128;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_1row_d64;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_merge;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s32_d128;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s32_d64;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s32_1row_d128;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s32_1row_d64;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s32_merge;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_1row_d64;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_1row_4sg_seqfma_d64;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_cow8_d64;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_2slab_d64;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_merge_d64;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_merge_f16a_d64;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_1row_d128;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_1row_4sg_seqfma_d128;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_cow2_8sg_seqfma_d128;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_cow8_d128;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_cow4_d128;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_uni_d128;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_uni4_d128;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_merge_d128;
    id<MTLComputePipelineState> pso_flash_gqa_h16_s32_merge_f16a_d128;
    id<MTLComputePipelineState> pso_residual_add;
    id<MTLComputePipelineState> pso_swiglu;
    id<MTLComputePipelineState> pso_bitset_argmax;
    char                        dev_name[128];
    int32_t                     unified_memory;
    uint32_t                    working_set_mb;
    int32_t                     seqfma_0ulp_verified;
    int32_t                     ready;
} kont_metal_runtime_t;

typedef struct { uint32_t B; uint32_t H; float eps; } host_rms_params_t;
typedef struct { uint32_t B; uint32_t H; uint32_t splits; float eps; } host_split_rms_params_t;
typedef struct { uint32_t B; uint32_t N; uint32_t K; } host_gemm_params_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t N; uint32_t K; uint32_t splits; } host_q4_gemm_params_t;
typedef struct { uint32_t B; uint32_t H; } host_embed_params_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t H; } host_q4_embed_params_t;
typedef struct {
    uint32_t B, H, KV, n_heads, n_kv_heads, head_dim, layer, tokens_per_block,
             block_stride_elems, max_blocks_per_seq, has_bias, rope_neox;
    float    rope_theta;
} host_rope_params_t;
typedef struct { uint32_t B; uint32_t V; uint32_t n_words; } host_argmax_params_t;
typedef struct {
    float    temperature;
    float    top_p;
    uint32_t top_k;
    uint32_t pos;
    uint64_t seed;
} host_sample_row_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t K; uint32_t max_cands; uint32_t _pad; } host_sparse_lm_params_t;

#define KONT_SPARSE_LM_MAX_CANDS 2048u
#define KONT_METAL_SLOTS 2u
#define KONT_MPS_CACHE_CAP 32
#define KONT_FLASH_STRICT_SPLITS 8u
#define KONT_FLASH_FAST_SPLITS 32u
#define KONT_Q4_MAX_SPLITK 8u

/* Retained independently by the slot and completion block so delayed delivery
 * never dereferences reusable slot storage. Uses a level-triggered
 * `dispatch_group_t` so bounded non-consuming status waits and `await_ticket`
 * both wake immediately (<20 us) upon Metal completion. */
@interface KontMetalFence : NSObject
@property(nonatomic, readonly) kont_metal_ticket_t ticket;
@property(nonatomic, readonly, strong) dispatch_group_t doneGroup;
- (instancetype)initWithTicket:(kont_metal_ticket_t)ticket wakeFd:(int32_t)wakeFd;
- (void)signalDoneOnce;
- (BOOL)isSignaled;
@end

typedef struct {
    id<MTLBuffer> rms_att;
    id<MTLBuffer> wq;
    id<MTLBuffer> wk;
    id<MTLBuffer> wv;
    id<MTLBuffer> bq;
    id<MTLBuffer> bk;
    id<MTLBuffer> bv;
    id<MTLBuffer> wo;
    id<MTLBuffer> rms_ffn;
    id<MTLBuffer> w_gate;
    id<MTLBuffer> w_up;
    id<MTLBuffer> w_down;
} kont_metal_layer_t;

typedef struct {
    uint32_t                 B;
    uint32_t                 N;
    uint32_t                 K;
    MPSMatrixMultiplication *mm;
} kont_mps_cache_entry_t;

/* Double-buffered per-slot host->GPU command metadata & deferred COW slab pins. */
typedef struct {
    id<MTLBuffer>        buf_in_tokens;
    id<MTLBuffer>        buf_positions;
    id<MTLBuffer>        buf_page_table;
    id<MTLBuffer>        buf_has_mask;
    id<MTLBuffer>        buf_mask_words;
    id<MTLBuffer>        buf_out_tokens;
    id<MTLBuffer>        buf_out_logprobs;
    id<MTLBuffer>        buf_sample_rows;
    id<MTLBuffer>        buf_sparse_ids;
    id<MTLBuffer>        buf_sparse_counts;
    uint32_t             mask_cap;
    KontMetalFence      *fence;
    id<MTLCommandBuffer> cb;
    kont_seq_t         **pinned_seqs;
    uint32_t             pinned_count;
    int32_t              batch_len;
    int32_t              compute_logits;
    int32_t              used_sparse_lm;
    int32_t              in_flight;
    int32_t              retiring;
} kont_metal_cmd_slot_t;

kont_metal_runtime_t *kont_metal_rt_get(void);
id<MTLComputePipelineState> kont_metal_compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name);

void kont_metal_encode_gemm_ex(kont_metal_runtime_t *rt,
                               kont_metal_ctx_t *mc,
                               id<MTLCommandBuffer> cb,
                               id<MTLComputeCommandEncoder> __strong *enc_ptr,
                               id<MTLBuffer> bufA,
                               id<MTLBuffer> bufW,
                               id<MTLBuffer> bufC,
                               uint32_t B, uint32_t N, uint32_t K,
                               int32_t deterministic_gemm, bool prefill,
                               bool reuse_prefilled_f16a,
                               id<MTLBuffer> bufA_f16_override,
                               bool defer_splitk);
void kont_metal_encode_gemm(kont_metal_runtime_t *rt,
                            kont_metal_ctx_t *mc,
                            id<MTLCommandBuffer> cb,
                            id<MTLComputeCommandEncoder> __strong *enc_ptr,
                            id<MTLBuffer> bufA,
                            id<MTLBuffer> bufW,
                            id<MTLBuffer> bufC,
                            uint32_t B, uint32_t N, uint32_t K,
                            int32_t deterministic_gemm, bool prefill,
                            bool reuse_prefilled_f16a);
void kont_metal_encode_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                               id<MTLComputeCommandEncoder> __strong *enc_ptr,
                               id<MTLBuffer> bufX, id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                               uint32_t B, uint32_t H, float eps);
void kont_metal_encode_rmsnorm_f16a(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                                    id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                    id<MTLBuffer> bufX, id<MTLBuffer> bufW, id<MTLBuffer> bufY_f16,
                                    uint32_t B, uint32_t H, float eps);
void kont_metal_encode_splitk_res_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                                          id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                          id<MTLBuffer> bufX, id<MTLBuffer> bufPartials,
                                          id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                                          uint32_t B, uint32_t H, uint32_t splits, float eps,
                                          bool out_f16);
int kont_metal_try_prepare_sparse_lm_head(const kont_metal_ctx_t *mc,
                                          const kont_batch_ctx_t *bc,
                                          kont_metal_cmd_slot_t *slot,
                                          uint32_t B, uint32_t V);
kont_metal_ticket_t kont_metal_submit_locked(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc,
                                             int32_t deterministic_gemm, int32_t compute_logits);

#endif /* KONT_ENABLE_METAL && __APPLE__ */
#endif /* KONTINUUM_METAL_INTERNAL_H */
