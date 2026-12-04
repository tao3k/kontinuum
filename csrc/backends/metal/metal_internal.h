/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal Objective-C/Metal runtime structs and host/GPU parameter layouts
 * shared between `metal_runtime.m` and `metal_exec.m` (`KONT_BACKEND_METAL`).
 */

#ifndef KONT_METAL_INTERNAL_H
#define KONT_METAL_INTERNAL_H

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <dispatch/dispatch.h>
#import <os/lock.h>
#include <stdatomic.h>

#include "kont_internal.h"
#include "kont_model_spec.h"
#include "kont_frontier_fusion.h"

typedef struct {
    id<MTLDevice>               device;
    id<MTLCommandQueue>         queue;
    id<MTLComputePipelineState> pso_embed;
    id<MTLComputePipelineState> pso_embed_f16;
    id<MTLComputePipelineState> pso_embed_q4;
    id<MTLComputePipelineState> pso_embed_bf16;
    id<MTLComputePipelineState> pso_embed_fp8_e4m3;
    id<MTLComputePipelineState> pso_embed_q8_0;
    id<MTLComputePipelineState> pso_embed_q4_k;
    id<MTLComputePipelineState> pso_embed_q6_k;
    id<MTLComputePipelineState> pso_embed_mxfp4;
    id<MTLComputePipelineState> pso_embed_ptq1_0;
    id<MTLComputePipelineState> pso_f32_to_f16;
    id<MTLComputePipelineState> pso_rmsnorm_0ulp;
    id<MTLComputePipelineState> pso_residual_add_rmsnorm_0ulp;
    id<MTLComputePipelineState> pso_rmsnorm_fwht_0ulp;
    id<MTLComputePipelineState> pso_residual_rmsnorm_fwht_0ulp;
    id<MTLComputePipelineState> pso_gdn_v_perm_fwht_0ulp;
    id<MTLComputePipelineState> pso_sigmoid_gate_fwht_0ulp;
    id<MTLComputePipelineState> pso_fwht_0ulp;
    id<MTLComputePipelineState> pso_head_rmsnorm_0ulp;
    id<MTLComputePipelineState> pso_gemm_0ulp;
    id<MTLComputePipelineState> pso_gemv_f16_0ulp;
    /* ADR-0021, ADR-0030 & ADR-0035 Parametric 0-ULP Multi-Quant AMX Tiled GEMM table:
     * [0:bf16, 1:fp8_e4m3, 2:q8_0, 3:q4_k, 4:q6_k, 5:mxfp4, 6:ptq1_0] x [0:1sg_8x16, 1:8x32, 2:16x64, 3:32x64, 4:64x64]. */
    id<MTLComputePipelineState> pso_ext_tiled[7][5];
    /* ADR-0035 Zero-Spill BK=64 Fused `Gate+Up+SwiGLU` ([0:8x32, 1:16x64]) & `Multi-Proj` ([0:8x32, 1:16x64, 2:32x64]). */
    id<MTLComputePipelineState> pso_ext_fused_swiglu[7][2];
    id<MTLComputePipelineState> pso_ext_fused_multi[7][3];
    /* ADR-0038 Direct-A Zero-Copy `64x64` (`BK=64`, `16.0 KB`, 0-ULP) & `FastCommodity` 0-SRAM decode (`B == 1`). */
    id<MTLComputePipelineState> pso_ext_64x64_dirA[7];
    id<MTLComputePipelineState> pso_ext_fast_gemv[7];
    id<MTLComputePipelineState> pso_ext_fast_swiglu[7];
    id<MTLComputePipelineState> pso_ext_fast_multi[7];
    /* Pure float-pipe algebraic-collapse 0-ULP PTQ1_0 (1.75 bpw) microkernel family: [0:b1, 1:b4, 2:b8]
     * + ADR-0038 FastCommodity byte-owning BK=128 AMX half prefill (`deterministic_gemm == 0` ONLY). */
    id<MTLComputePipelineState> pso_ptq1_fast[3];
    id<MTLComputePipelineState> pso_ptq1_fused_swiglu_fast[3];
    id<MTLComputePipelineState> pso_ptq1_fused_multi_fast[3];
    id<MTLComputePipelineState> pso_ptq1_amx_half_8x16;
    id<MTLComputePipelineState> pso_ptq1_amx_half_16x64;
    id<MTLComputePipelineState> pso_ptq1_amx_half_64x64;
    id<MTLComputePipelineState> pso_ptq1_amx_half_64x64_dirA;
    /* Split-SoA 2-bit Ternary (`Q2T`) bijective PTQ1_0 runtime kernels (`shaders_q2t.h`). */
    id<MTLComputePipelineState> pso_ptq1_to_q2t_repack;
    id<MTLComputePipelineState> pso_f32_to_f16_pad;
    id<MTLComputePipelineState> pso_q2t_gemv_b1_nr2;
    id<MTLComputePipelineState> pso_q2t_gemv_b1_nr4;
    id<MTLComputePipelineState> pso_q2t_gemm_0ulp_b4;
    id<MTLComputePipelineState> pso_q2t_fused_swiglu_b1;
    id<MTLComputePipelineState> pso_q2t_fused_swiglu_0ulp_b4;
    id<MTLComputePipelineState> pso_q2t_gemm_staged_0ulp;
    id<MTLComputePipelineState> pso_q2t_swiglu_staged_0ulp;
    uint32_t                    staged_q2t_gemm_bm;
    uint32_t                    staged_q2t_swiglu_bm;
    id<MTLComputePipelineState> pso_ptq1_gemm_staged_0ulp;
    id<MTLComputePipelineState> pso_ptq1_swiglu_staged_0ulp;
    id<MTLComputePipelineState> pso_ptq1_multi_staged_0ulp;
    uint32_t                    staged_ptq1_gemm_bm;
    uint32_t                    staged_ptq1_swiglu_bm;
    uint32_t                    staged_ptq1_multi_bm;
    id<MTLComputePipelineState> pso_q2t_fused_multi_b1;
    id<MTLComputePipelineState> pso_q2t_amx_8x64_dirA;
    id<MTLComputePipelineState> pso_q2t_amx_64x64_dirA;
    id<MTLComputePipelineState> pso_q2t_amx_8x16_bk64_1sg;
    id<MTLComputePipelineState> pso_q2t_amx_16x16_bk64_1sg;
    /* Wave B4 FastCommodity-only (`fastMathEnabled = YES`, KONT_DAG_METAL_FAST_B1_DECODE)
     * B=1 TG-LUT roofline kernels (`shaders_ptq1_b1_fast.h`, strictly forbidden under Audit0ULP). */
    id<MTLComputePipelineState> pso_q2t_gemv_b1_tglut_4sg_nr2;
    id<MTLComputePipelineState> pso_q2t_gemv_b1_tglut_2sg_nr4;
    id<MTLComputePipelineState> pso_q2t_fused_swiglu_b1_tglut_4sg_nr4;
    id<MTLComputePipelineState> pso_q2t_fused_multi_b1_tglut_4sg_nr2;
    id<MTLComputePipelineState> pso_ptq1_gemv_b1_tglut_4sg_nr2;
    id<MTLComputePipelineState> pso_ptq1_fused_swiglu_b1_tglut_4sg_nr2;
    id<MTLComputePipelineState> pso_ptq1_fused_multi_b1_tglut_4sg_nr2;
    id<MTLComputePipelineState> pso_q2t_gemm_bm4_tglut_4sg_nr2;
    id<MTLComputePipelineState> pso_q2t_fused_swiglu_bm4_tglut_4sg_nr1;
    id<MTLComputePipelineState> pso_gemm_f16_8x32;
    id<MTLComputePipelineState> pso_gemm_f16_8x64;
    id<MTLComputePipelineState> pso_gemm_f16_16x64;
    id<MTLComputePipelineState> pso_gemm_f16_32x64;
    id<MTLComputePipelineState> pso_gemm_f16_64x64;
    id<MTLComputePipelineState> pso_gemm_f16_64x64_dirA;
    id<MTLComputePipelineState> pso_lm_head_f16_vec4;
    id<MTLComputePipelineState> pso_lm_head_f16_vec4_b4;
    id<MTLComputePipelineState> pso_lm_head_q4_vec4;
    id<MTLComputePipelineState> pso_lm_head_q4_vec4_b4;
    id<MTLComputePipelineState> pso_lm_head_sparse_f16;
    id<MTLComputePipelineState> pso_lm_head_sparse_q4;
    id<MTLComputePipelineState> pso_gemm_f16_1sg_8x16;
    id<MTLComputePipelineState> pso_gemm_q4_1sg_8x16;
    id<MTLComputePipelineState> pso_gemm_q4_8x32;
    id<MTLComputePipelineState> pso_gemm_q4_8x64;
    id<MTLComputePipelineState> pso_gemm_q4_16x64;
    id<MTLComputePipelineState> pso_gemm_q4_32x64;
    id<MTLComputePipelineState> pso_gemm_q4_64x64;
    id<MTLComputePipelineState> pso_rope_scatter;
    id<MTLComputePipelineState> pso_rope_scatter_f16;
    id<MTLComputePipelineState> pso_rope_scatter_q8_0;
    id<MTLComputePipelineState> pso_paged_gqa;
    id<MTLComputePipelineState> pso_paged_gqa_f16;
    id<MTLComputePipelineState> pso_paged_gqa_q8_0;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_d128;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_d64;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_1row_d128;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_1row_d64;
    id<MTLComputePipelineState> pso_flash_gqa_q8_s8_d128;
    id<MTLComputePipelineState> pso_flash_gqa_q8_s8_d64;
    id<MTLComputePipelineState> pso_flash_gqa_q8_s8_1row_d128;
    id<MTLComputePipelineState> pso_flash_gqa_q8_s8_1row_d64;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s8_merge;
    id<MTLComputePipelineState> pso_flash_gqa_lineage_cow8_d128;
    id<MTLComputePipelineState> pso_flash_gqa_lineage_cow8_d64;
    id<MTLComputePipelineState> pso_flash_gqa_lineage_cow4_d128;
    id<MTLComputePipelineState> pso_flash_gqa_lineage_cow4_d64;
    id<MTLComputePipelineState> pso_flash_gqa_lineage_q8_cow8_d128;
    id<MTLComputePipelineState> pso_flash_gqa_lineage_q8_cow8_d64;
    id<MTLComputePipelineState> pso_flash_gqa_lineage_q8_cow4_d128;
    id<MTLComputePipelineState> pso_flash_gqa_lineage_q8_cow4_d64;
    id<MTLComputePipelineState> pso_residual_add;
    id<MTLComputePipelineState> pso_swiglu;
    id<MTLComputePipelineState> pso_fused_gate_up_swiglu_f16_1sg_8x8;
    id<MTLComputePipelineState> pso_fused_gate_up_swiglu_f16_8x32;
    id<MTLComputePipelineState> pso_fused_gate_up_swiglu_f16_16x32;
    id<MTLComputePipelineState> pso_fused_gate_up_swiglu_q4_1sg_8x8;
    id<MTLComputePipelineState> pso_fused_gate_up_swiglu_q4_8x32;
    id<MTLComputePipelineState> pso_fused_gate_up_swiglu_q4_32x32;
    id<MTLComputePipelineState> pso_fused_qkv_f16_1sg_8x8;
    id<MTLComputePipelineState> pso_fused_qkv_q4_1sg_8x8;
    id<MTLComputePipelineState> pso_fused_qkv_q4_8x32;
    id<MTLComputePipelineState> pso_bitset_argmax;
    id<MTLComputePipelineState> pso_gather_rows_f32;
    /* Immutable genesis certified baselines (0-ULP diff reference + rollback target) */
    id<MTLComputePipelineState> base_pso_rmsnorm_0ulp;
    id<MTLComputePipelineState> base_pso_residual_add_rmsnorm_0ulp;
    id<MTLComputePipelineState> base_pso_head_rmsnorm_0ulp;
    id<MTLComputePipelineState> base_pso_rmsnorm_fwht_0ulp;
    id<MTLComputePipelineState> base_pso_residual_rmsnorm_fwht_0ulp;
    id<MTLComputePipelineState> base_pso_gdn_v_perm_fwht_0ulp;
    id<MTLComputePipelineState> base_pso_sigmoid_gate_fwht_0ulp;
    id<MTLComputePipelineState> base_pso_fwht_0ulp;
    id<MTLComputePipelineState> base_pso_gemm_q4_8x64;
    id<MTLComputePipelineState> base_pso_flash_gqa_f16_s8_merge;
    os_unfair_lock              pso_swap_lock;
    char                        dev_name[128];
    int32_t                     unified_memory;
    uint32_t                    working_set_mb;
    int32_t                     ready;
} kont_metal_runtime_t;

/* ARC-safe atomic PSO snapshot helpers for live certified Metal hot-swap. */
static inline id<MTLComputePipelineState> kont_metal_snapshot_pso(kont_metal_runtime_t *rt,
                                                                  id<MTLComputePipelineState> __strong *slot,
                                                                  id<MTLComputePipelineState> fallback) {
    if (!rt) return fallback;
    os_unfair_lock_lock(&rt->pso_swap_lock);
    id<MTLComputePipelineState> p = *slot;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    return p ? p : fallback;
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_rmsnorm(kont_metal_runtime_t *rt) {
    return kont_metal_snapshot_pso(rt, &rt->pso_rmsnorm_0ulp, nil);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_residual_rmsnorm(kont_metal_runtime_t *rt) {
    return kont_metal_snapshot_pso(rt, &rt->pso_residual_add_rmsnorm_0ulp, nil);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_head_rmsnorm(kont_metal_runtime_t *rt) {
    return kont_metal_snapshot_pso(rt, &rt->pso_head_rmsnorm_0ulp, nil);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_rmsnorm_fwht(kont_metal_runtime_t *rt,
                                                                              id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_rmsnorm_fwht_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_residual_rmsnorm_fwht(kont_metal_runtime_t *rt,
                                                                                       id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_residual_rmsnorm_fwht_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_gdn_v_perm_fwht(kont_metal_runtime_t *rt,
                                                                                 id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_gdn_v_perm_fwht_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_sigmoid_gate_fwht(kont_metal_runtime_t *rt,
                                                                                   id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_sigmoid_gate_fwht_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_fwht(kont_metal_runtime_t *rt,
                                                                     id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_fwht_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_gemm_q4_8x64(kont_metal_runtime_t *rt) {
    return kont_metal_snapshot_pso(rt, &rt->pso_gemm_q4_8x64, nil);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_flash_gqa_merge(kont_metal_runtime_t *rt) {
    return kont_metal_snapshot_pso(rt, &rt->pso_flash_gqa_f16_s8_merge, nil);
}

typedef struct { uint32_t B; uint32_t H; float eps; } host_rms_params_t;
typedef struct { uint32_t B; uint32_t n_heads; uint32_t head_dim; float eps; } host_head_rms_params_t;
typedef struct { uint32_t B; uint32_t N; uint32_t K; } host_gemm_params_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t N; uint32_t K; uint32_t _pad; } host_q4_gemm_params_t;
typedef struct { uint32_t B; uint32_t H; } host_embed_params_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t H; } host_q4_embed_params_t;
typedef struct {
    uint32_t B, H, KV, n_heads, n_kv_heads, head_dim, layer, tokens_per_block,
             block_stride_elems, max_blocks_per_seq, has_bias, rope_neox;
    float    rope_theta;
    uint32_t rope_dim;
} host_rope_params_t;
typedef struct { uint32_t B; uint32_t V; uint32_t n_words; } host_argmax_params_t;
typedef struct { uint32_t K; uint32_t H; } host_gather_rows_params_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t K; uint32_t max_cands; uint32_t _pad; } host_sparse_lm_params_t;
typedef struct { uint64_t qs_off_q; uint64_t qs_off_kv; uint32_t B; uint32_t H; uint32_t KV; uint32_t _pad; } host_fused_qkv_params_t;

#define KONT_SPARSE_LM_MAX_CANDS 2048u
#define KONT_METAL_SLOTS 2u
#define KONT_MPS_CACHE_CAP 32
#define KONT_LINEAGE_MAX_BATCH 256u
#define KONT_LINEAGE_MAX_GROUPS 64u

typedef struct {
    uint32_t row_offset;
    uint32_t group_size;
    uint32_t shared_blocks;
    uint32_t rep_row;
} kont_lineage_group_t;

typedef struct {
    uint32_t             n_groups;
    int32_t              active;
    uint64_t             total_slabs_saved;
    kont_lineage_group_t groups[KONT_LINEAGE_MAX_GROUPS];
} kont_lineage_plan_t;

/* Retained independently by the slot and completion/MTLSharedEvent block so
 * delayed delivery never dereferences reusable slot storage. */
@interface KontMetalFence : NSObject {
    _Atomic int32_t _signaled;
}
@property(nonatomic, readonly) kont_exec_ticket_t ticket;
@property(nonatomic, readonly, strong) dispatch_semaphore_t done;
@property(nonatomic, readonly) int32_t wakeFd;
- (instancetype)initWithTicket:(kont_exec_ticket_t)ticket wakeFd:(int32_t)wakeFd;
- (int32_t)isSignaled;
- (void)signalDoneOnce;
@end

typedef struct {
    id<MTLBuffer> rms_att;
    id<MTLBuffer> q_norm;
    id<MTLBuffer> k_norm;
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
    kont_dtype_t  wq_dt;
    kont_dtype_t  wk_dt;
    kont_dtype_t  wv_dt;
    kont_dtype_t  wo_dt;
    kont_dtype_t  w_gate_dt;
    kont_dtype_t  w_up_dt;
    kont_dtype_t  w_down_dt;
    uint64_t      wq_scale_off;
    uint64_t      wk_scale_off;
    uint64_t      wv_scale_off;
    uint64_t      wo_scale_off;
    uint64_t      w_gate_scale_off;
    uint64_t      w_up_scale_off;
    uint64_t      w_down_scale_off;
    /* Zero-copy file-backed mmap byte offsets inside `mc->mmap_weights_buf` (0 for standalone buffers). */
    uint64_t      rms_att_off;
    uint64_t      q_norm_off;
    uint64_t      k_norm_off;
    uint64_t      wq_off;
    uint64_t      wk_off;
    uint64_t      wv_off;
    uint64_t      bq_off;
    uint64_t      bk_off;
    uint64_t      bv_off;
    uint64_t      wo_off;
    uint64_t      rms_ffn_off;
    uint64_t      w_gate_off;
    uint64_t      w_up_off;
    uint64_t      w_down_off;
} kont_metal_layer_t;

typedef struct {
    uint32_t                 B;
    uint32_t                 N;
    uint32_t                 K;
    MPSMatrixMultiplication *mm;
} kont_mps_cache_entry_t;

/* Double-buffered per-slot host->GPU command metadata, deferred COW slab pins,
 * and refcounted execution plan pin (Lean Theorem 16 & Quint Spec #5). */
typedef struct {
    id<MTLBuffer>        buf_in_tokens;
    id<MTLBuffer>        buf_positions;
    id<MTLBuffer>        buf_page_table;
    id<MTLBuffer>        buf_ssm_slots;
    id<MTLBuffer>        buf_has_mask;
    id<MTLBuffer>        buf_mask_words;
    id<MTLBuffer>        buf_out_tokens;
    id<MTLBuffer>        buf_sparse_ids;
    id<MTLBuffer>        buf_sparse_counts;
    id<MTLBuffer>        buf_lineage_rows;
    id<MTLBuffer>        buf_row_shared_blks;
    id<MTLBuffer>        buf_sel_idx;
    id<MTLBuffer>        buf_logits;
    uint32_t             logits_cap;
    int32_t             *logits_row_map;
    uint32_t             logits_batch;
    uint32_t            *sel_src_rows;
    uint32_t             sel_count;
    uint32_t             mask_cap;
    KontMetalFence      *fence;
    id<MTLCommandBuffer> cb;
    kont_exec_plan_t    *pinned_plan;
    kont_seq_t         **pinned_seqs;
    uint32_t             pinned_count;
    int32_t              batch_len;
    int32_t              compute_logits;
    uint8_t              looped_stage_mode;
    int32_t              in_flight;
    int32_t              retiring;
} kont_metal_cmd_slot_t;

typedef struct kont_metal_ctx {
    const kont_model_t *model;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            buf_batch_cap;
    uint32_t            max_seq_len;
    uint32_t            max_blocks_per_seq;
    uint32_t            mask_n_words;
    int32_t             last_logits_slot;
    int32_t             zero_copy_arena;
    uint32_t            weight_dtype;

    id<MTLBuffer>       mmap_weights_buf;
    size_t              mmap_weights_len;
    id<MTLBuffer>       tok_embed;
    id<MTLBuffer>       rms_final;
    id<MTLBuffer>       lm_head;
    id<MTLBuffer>       dummy_bias;
    kont_dtype_t        tok_embed_dt;
    kont_dtype_t        lm_head_dt;
    uint64_t            tok_embed_scale_off;
    uint64_t            lm_head_scale_off;
    uint64_t            tok_embed_off;
    uint64_t            rms_final_off;
    uint64_t            lm_head_off;
    kont_metal_layer_t *layers;

    id<MTLBuffer>       slab_buf;
    id<MTLBuffer>       ssm_slab_buf;
    uint32_t            ssm_slab_bound_slots;

    kont_mps_cache_entry_t mps_cache[KONT_MPS_CACHE_CAP];
    uint32_t               mps_cache_len;

    kont_metal_cmd_slot_t  slots[KONT_METAL_SLOTS];
    os_unfair_lock         owner_lock;
    uint64_t               queue_instance;
    uint64_t               submitted_epoch;
    uint64_t               retired_epoch;
    id<MTLSharedEvent>     shared_event;
    MTLSharedEventListener *event_listener;
    dispatch_queue_t       event_queue;
    _Atomic int32_t        wake_fd;

    /* Hardware Metal GPU command-time coverage accumulators (`cb.GPUStartTime`/`GPUEndTime`, interval union). */
    uint64_t               gpu_cmd_count;
    double                 gpu_active_ms_total;
    double                 gpu_union_active_ms_total;
    double                 gpu_overlap_ms_total;
    double                 gpu_window_start_s;
    double                 gpu_window_end_s;
    double                 gpu_merged_end_s;
    double                 gpu_gap_ms_total;
    double                 host_wait_ms_total;
    double                 prev_gpu_end_s;
    double                 last_gpu_active_ms;
    double                 last_gpu_gap_ms;
    double                 last_host_wait_ms;
    uint64_t               lineage_gqa_batches;
    uint64_t               lineage_shared_slabs_saved;
    uint64_t               lineage_kv_bytes_saved;

    id<MTLBuffer>       buf_X;
    const void         *buf_x_owner_bc;
    uint32_t            buf_x_owner_b;
    uint8_t             buf_x_resident;
    id<MTLBuffer>       buf_XB;
    id<MTLBuffer>       buf_XB2;
    id<MTLBuffer>       buf_Q;
    id<MTLBuffer>       buf_K;
    id<MTLBuffer>       buf_V;
    id<MTLBuffer>       buf_HB;
    id<MTLBuffer>       buf_HB2;
    id<MTLBuffer>       buf_A_f16;
    id<MTLBuffer>       buf_attn_split_O;
    id<MTLBuffer>       buf_attn_split_MS;
    void               *mla_moe_ext;
    void               *hybrid_ssm_ext;
    void               *looped_ext;
    void               *q2t_ext;
    kont_model_spec_t   spec;
    uint64_t            spec_op_dispatches;
    /* Lowered 64-byte Scheme Compute DAG descriptor stamped on submit (zero getenv()). */
    kont_dag_desc_t     active_dag;
} kont_metal_ctx_t;

kont_metal_runtime_t       *kont_metal_rt_get(void);
id<MTLComputePipelineState> kont_metal_compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name);
int                   kont_metal_upload_model_weights(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
void                  kont_metal_encode_embed(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                              kont_metal_ctx_t *mc, id<MTLBuffer> buf_in_tokens,
                                              uint32_t B, uint32_t H, uint32_t V);
id<MTLBuffer>         kont_metal_pack_fp8_block_scaled(id<MTLDevice> dev,
                                                       const kont_weight_tensor_t *wt,
                                                       uint64_t *scale_off_out);
int                   kont_metal_encode_gemm_ext(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                 id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                 kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K);
int                   kont_metal_encode_gemm_ext_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                    id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                    kont_dtype_t w_dt, uint64_t scale_off,
                                                    uint32_t B, uint32_t N, uint32_t K);
void                  kont_metal_encode_head_rmsnorm(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufX, id<MTLBuffer> bufW,
                                                     uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps);
int                   kont_metal_encode_fused_gate_up_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                             id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                                             id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                                             kont_dtype_t w_dt, uint32_t B, uint32_t F, uint32_t H);
int                   kont_metal_encode_fused_gate_up_swiglu_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                                id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                                                id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                                                kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                                kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                                uint32_t B, uint32_t F, uint32_t H);
int                   kont_metal_encode_fused_qkv(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> bufA, id<MTLBuffer> bufWq, id<MTLBuffer> bufWk,
                                                  id<MTLBuffer> bufWv, id<MTLBuffer> bufQ, id<MTLBuffer> bufK,
                                                  id<MTLBuffer> bufV, kont_dtype_t w_dt,
                                                  uint32_t B, uint32_t H, uint32_t KV);
int                   kont_metal_encode_fused_qkv_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufA, id<MTLBuffer> bufWq, id<MTLBuffer> bufWk,
                                                     id<MTLBuffer> bufWv, id<MTLBuffer> bufQ, id<MTLBuffer> bufK,
                                                     id<MTLBuffer> bufV,
                                                     kont_dtype_t q_dt, uint64_t q_scale_off,
                                                     kont_dtype_t k_dt, uint64_t k_scale_off,
                                                     kont_dtype_t v_dt, uint64_t v_scale_off,
                                                     uint32_t B, uint32_t H, uint32_t KV);
int                   kont_metal_encode_ext_fused_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                         id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                                         id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                                         kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                         kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                         uint32_t B, uint32_t F, uint32_t H);
int                   kont_metal_encode_ext_fused_multi_proj(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                             id<MTLBuffer> bufA, uint32_t n_projs,
                                                             id<MTLBuffer> const *bufWs, id<MTLBuffer> const *bufCs,
                                                             const kont_dtype_t *dts, const uint64_t *scale_offs,
                                                             const uint32_t *Ns, uint32_t B, uint32_t K);
/* ADR-0038 FastCommodity (`deterministic_gemm == 0` ONLY; fail-closed 0 under `Audit0ULP`). */
int                   kont_metal_encode_ext_fast_gemv(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                      id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                      kont_dtype_t w_dt, uint64_t scale_off,
                                                      uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm);
int                   kont_metal_encode_ext_fast_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                                        id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                                        kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                        kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                        uint32_t B, uint32_t F, uint32_t H, int32_t deterministic_gemm);
int                   kont_metal_encode_ext_fast_multi_proj(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                            id<MTLBuffer> bufA, uint32_t n_projs,
                                                            id<MTLBuffer> const *bufWs, id<MTLBuffer> const *bufCs,
                                                            const kont_dtype_t *dts, const uint64_t *scale_offs,
                                                            const uint32_t *Ns, uint32_t B, uint32_t K,
                                                            int32_t deterministic_gemm);
int                   kont_metal_encode_ptq1_prefill_fast(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                          id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                          uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm);
int                   kont_metal_encode_ptq1_prefill_dirA_f16(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                              id<MTLBuffer> bufA_f16, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                                              uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm);
int32_t               kont_metal_verify_frontier_fusion_0ulp(void);
int32_t               kont_metal_verify_moe_grouped_fused_0ulp(void);
int32_t               kont_metal_verify_0ulp_ext(kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size);

/* Internal Metal backend plugin entry points wired by `metal_runtime.m` (`metal_ctx.m` & `metal_exec.m`). */
int                kont_metal_ensure_slot_mask_capacity(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                                        kont_metal_cmd_slot_t *slot, uint32_t B);
int                kont_metal_ensure_slot_logits_capacity(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                                          kont_metal_cmd_slot_t *slot, uint32_t B);
void              *kont_metal_plugin_ctx_create(const kont_model_t *m, kont_arena_t *arena,
                                                uint32_t max_batch, uint32_t max_seq_len);
void               kont_metal_plugin_ctx_destroy(void *ctx);
int32_t            kont_metal_plugin_zero_copy_arena(const void *ctx);
kont_exec_ticket_t kont_metal_plugin_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                                   int32_t deterministic_gemm, int32_t compute_logits);
int32_t            kont_metal_plugin_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc);
int32_t            kont_metal_plugin_inflight_slots(void *ctx);
uint64_t           kont_metal_plugin_logits_fnv64(const void *ctx, uint32_t batch_idx);
int32_t            kont_metal_plugin_logits_equal(const void *ctx, uint32_t idx_a, uint32_t idx_b);
int32_t            kont_metal_plugin_gpu_timeline_stats(const void *ctx, kont_gpu_timeline_stats_t *out);
void               kont_metal_plugin_gpu_timeline_reset(void *ctx);
void               kont_metal_plugin_set_wake_fd(void *ctx, int32_t wake_fd);
int32_t            kont_metal_plugin_ticket_status(void *ctx, kont_exec_ticket_t ticket);

/* Phase E1: Lineage-Driven Shared-Prefix Batched Attention (`metal_lineage_gqa.m`). */
int32_t kont_metal_build_lineage_plan(const kont_batch_ctx_t *bc, uint32_t tpb, uint32_t head_dim,
                                      uint32_t *out_lineage_rows, uint32_t *out_row_shared_blks,
                                      kont_lineage_plan_t *plan);
void    kont_metal_encode_lineage_gqa_at(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                         const host_rope_params_t *rp, const kont_lineage_plan_t *plan,
                                         NSUInteger slab_offset);
void    kont_metal_encode_lineage_gqa(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                      kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                      const host_rope_params_t *rp, const kont_lineage_plan_t *plan);

/* Phase J2: Selective Final-Token Logits & Sparse LM-Head Helpers (`metal_quant_dispatch.m`). */
int      kont_metal_prepare_sparse_lm_head(kont_metal_ctx_t *mc, const kont_batch_ctx_t *bc,
                                           kont_metal_cmd_slot_t *slot, uint32_t B, uint32_t V);
uint32_t kont_metal_prepare_selective_rows(const kont_batch_ctx_t *bc, kont_metal_cmd_slot_t *slot, uint32_t B);
void     kont_metal_populate_selective_masks(kont_metal_ctx_t *mc, const kont_batch_ctx_t *bc,
                                             kont_metal_cmd_slot_t *slot, uint32_t K);
void     kont_metal_encode_gather_rows(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> src, id<MTLBuffer> dst, id<MTLBuffer> idx_buf,
                                       uint32_t K, uint32_t H);
void     kont_metal_unpack_selective_results(kont_metal_ctx_t *mc, kont_metal_cmd_slot_t *slot,
                                             int32_t slot_id, kont_batch_ctx_t *bc, int32_t ran);

/* ADR-0018: Orthogonal MLA / DSA Sparse-MLA & 0-ULP Sparse MoE (`metal_mla_moe.m`). */
int      kont_metal_mla_moe_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
void     kont_metal_mla_moe_destroy(void *ext_ptr);
void     kont_metal_encode_moe_ffn_layer(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         id<MTLComputeCommandEncoder> enc,
                                         uint32_t layer_idx, uint32_t B);
void     kont_metal_encode_moe_ffn_layer_fused_rms(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                   id<MTLComputeCommandEncoder> enc,
                                                   uint32_t layer_idx, uint32_t B,
                                                   id<MTLBuffer> next_rms_w, uint64_t next_rms_off);
int      kont_metal_encode_mla_moe_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                          kont_batch_ctx_t *bc, const kont_plan_program_t *plan_bc,
                                          kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                          uint32_t B, int32_t deterministic_gemm, int32_t compute_logits);
void     kont_metal_encode_dense_amx_8dt_ex(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                            id<MTLComputeCommandEncoder> enc,
                                            id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                            kont_dtype_t w_dt, uint64_t scale_off, uint32_t B, uint32_t N, uint32_t K);
void     kont_metal_encode_dense_amx_8dt(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         id<MTLComputeCommandEncoder> enc,
                                         id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                         kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K);

/* ADR-0025: Hybrid Gated DeltaNet SSM + GQA + Sparse MoE (`metal_hybrid_ssm.m`). */
int      kont_metal_hybrid_ssm_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
void     kont_metal_hybrid_ssm_destroy(void *ext_ptr);
int      kont_metal_encode_hybrid_ssm_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                             kont_batch_ctx_t *bc, const kont_plan_program_t *plan_bc,
                                             kont_metal_cmd_slot_t *slot,
                                             uint32_t slot_id, id<MTLComputeCommandEncoder> enc,
                                             uint32_t B, int32_t deterministic_gemm, int32_t compute_logits);

/* Looped Recurrent Latent Depth + Blockwise Signed FWHT (`metal_looped_depth.m`). */
int      kont_metal_looped_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
void     kont_metal_looped_destroy(void *ext_ptr);
void     kont_metal_looped_sync_epoch(kont_metal_ctx_t *mc, const kont_model_t *m);
id<MTLBuffer> kont_metal_looped_buf(kont_metal_ctx_t *mc, int which);
void     kont_metal_looped_encode_copy(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> src, id<MTLBuffer> dst, uint32_t count);
void     kont_metal_looped_encode_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> src, id<MTLBuffer> dst,
                                       uint32_t B, uint32_t width, uint32_t block, uint32_t inverse);
void     kont_metal_looped_encode_fwht_kind(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                            int which_signs, id<MTLBuffer> src, id<MTLBuffer> dst,
                                            uint32_t B, uint32_t width, uint32_t block, uint32_t inverse);
void     kont_metal_looped_encode_split_qg(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> q_full, id<MTLBuffer> q_out, id<MTLBuffer> gate_out,
                                           uint32_t B, uint32_t n_heads, uint32_t hd);
void     kont_metal_looped_encode_sigmoid_gate(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> x_inout, id<MTLBuffer> gate, uint32_t count);
void     kont_metal_looped_encode_gdn_v_perm(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> src_tiled, id<MTLBuffer> dst_grouped,
                                             uint32_t B, uint32_t n_k, uint32_t n_v, uint32_t d_v);
int      kont_metal_looped_encode_rmsnorm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> bufX, id<MTLBuffer> bufW,
                                               id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                               uint32_t B, uint32_t H, float eps, uint32_t block);
int      kont_metal_looped_encode_residual_rmsnorm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                        id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                                                        id<MTLBuffer> bufYRot, uint32_t B, uint32_t H,
                                                        float eps, uint32_t block);
int      kont_metal_looped_encode_gdn_v_perm_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> src_tiled, id<MTLBuffer> dst_grouped,
                                                  id<MTLBuffer> dst_rot, uint32_t B, uint32_t n_k,
                                                  uint32_t n_v, uint32_t d_v, uint32_t block);
void     kont_metal_looped_encode_workspace_entry(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                  uint32_t p_idx, uint32_t B, uint32_t H);
void     kont_metal_looped_encode_cross_mixer(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                              uint32_t core_j, uint32_t p_idx, uint32_t B, uint32_t H);
void     kont_metal_looped_encode_cd_hidden(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                            uint32_t B, uint32_t H, float omega, uint32_t rms_match);
int      kont_metal_looped_encode_lora_add(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                           int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                           id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B);
int      kont_metal_looped_encode_lora_write(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                             int is_coda, uint32_t idx, int32_t p_idx, int target_id,
                                             id<MTLBuffer> bufX, id<MTLBuffer> bufY, uint32_t B);
int      kont_metal_looped_has_mlp_up_lora(kont_metal_ctx_t *mc, int is_coda, uint32_t idx);

/* Split-SoA 2-bit Ternary (`Q2T`) bijective PTQ1_0 runtime (`metal_q2t.m` & `metal_q2t_mmap.m`). */
typedef void (*kont_ptq1_visit_fn)(void *user, id<MTLBuffer> orig, kont_dtype_t dt, uint32_t N, uint32_t K);
typedef void (*kont_ptq1_visit_off_fn)(void *user, id<MTLBuffer> orig, uint64_t orig_off,
                                       const kont_weight_tensor_t *wt, kont_dtype_t dt,
                                       uint32_t N, uint32_t K);
void          kont_metal_hybrid_ssm_for_each_ptq1(kont_metal_ctx_t *mc, void *user, kont_ptq1_visit_fn fn);
void          kont_metal_hybrid_ssm_for_each_ptq1_off(kont_metal_ctx_t *mc, void *user, kont_ptq1_visit_off_fn fn);
void          kont_metal_q2t_destroy(void *ext_ptr);
id<MTLBuffer> kont_metal_q2t_upload_direct(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                           const kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols);
void          kont_metal_q2t_finish_upload(kont_metal_ctx_t *mc);
int           kont_metal_q2t_register_mmap_backing(kont_metal_ctx_t *mc, void *mmap_base,
                                                   size_t mmap_size, id<MTLBuffer> mmap_buf);
int           kont_metal_q2t_register_mmap_entry(kont_metal_ctx_t *mc, id<MTLBuffer> orig_buf, uint64_t orig_off,
                                                 id<MTLBuffer> q2t_buf, uint64_t q2t_off, uint32_t N, uint32_t K);
void          kont_metal_q2t_mark_repacked(kont_metal_ctx_t *mc);
int           kont_metal_q2t_mmap_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
int32_t       kont_metal_q2t_mmap_verify_sidecar(void);
id<MTLBuffer> kont_metal_q2t_resolve_raw_ptq1(kont_metal_ctx_t *mc, id<MTLBuffer> bufW, uint32_t N, uint32_t K);
int           kont_metal_q2t_ensure_repacked(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc);
id<MTLBuffer> kont_metal_q2t_lookup_off(const kont_metal_ctx_t *mc, id<MTLBuffer> orig, uint64_t orig_off,
                                        uint32_t N, uint32_t K, uint64_t *q2t_off_out);
id<MTLBuffer> kont_metal_q2t_lookup(const kont_metal_ctx_t *mc, id<MTLBuffer> orig, uint32_t N, uint32_t K);
int           kont_metal_q2t_f32_to_f16_pad(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                            id<MTLComputeCommandEncoder> enc,
                                            id<MTLBuffer> bufA, uint32_t B, uint32_t K,
                                            int32_t deterministic_gemm);
int           kont_metal_q2t_encode_gemm_f16a_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                  id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> bufA, int b_pad_f16,
                                                  id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                                  uint32_t B, uint32_t N, uint32_t K,
                                                  int32_t deterministic_gemm);
int           kont_metal_q2t_encode_gemm_f16a(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                              id<MTLComputeCommandEncoder> enc,
                                              id<MTLBuffer> bufA, int b_pad_f16,
                                              id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                              uint32_t B, uint32_t N, uint32_t K,
                                              int32_t deterministic_gemm);
int           kont_metal_q2t_encode_fused_swiglu_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                     id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufA,
                                                     id<MTLBuffer> bufWg, uint64_t wg_off,
                                                     id<MTLBuffer> bufWu, uint64_t wu_off,
                                                     id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H,
                                                     int32_t deterministic_gemm);
int           kont_metal_q2t_encode_fused_swiglu(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                 id<MTLComputeCommandEncoder> enc,
                                                 id<MTLBuffer> bufA, id<MTLBuffer> bufWg, id<MTLBuffer> bufWu,
                                                 id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H,
                                                 int32_t deterministic_gemm);
int           kont_metal_q2t_encode_fused_multi_b1_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                       id<MTLComputeCommandEncoder> enc,
                                                       id<MTLBuffer> bufA, uint32_t n_outs,
                                                       id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                                       id<MTLBuffer> const *bufCs,
                                                       const kont_dtype_t *dts,
                                                       const uint32_t *Ns, uint32_t B, uint32_t K,
                                                       int32_t deterministic_gemm);
int           kont_metal_q2t_encode_fused_multi_b1(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                   id<MTLComputeCommandEncoder> enc,
                                                   id<MTLBuffer> bufA, uint32_t n_outs,
                                                   id<MTLBuffer> const *bufWs, id<MTLBuffer> const *bufCs,
                                                   const uint32_t *Ns, uint32_t B, uint32_t K);
int32_t       kont_metal_verify_q2t_0ulp(void);

/* Wave B1: Zero-Copy mmap Metal Weights & Decoupled O(1) SSM Pool (`metal_mmap_pool.m`). */
void          kont_metal_mmap_weights_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
id<MTLBuffer> kont_metal_wrap_mmap_or_copy(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                           const void *ptr, size_t nbytes, uint64_t *off_out);
int           kont_metal_ssm_pool_bind(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m);
int           kont_metal_ssm_pool_sync(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                       const int32_t *ssm_slots, uint32_t B);
int32_t       kont_metal_verify_mmap_and_decoupled_ssm_0ulp(void);

/* Offset-aware Metal encoder variants for zero-copy single-buffer mmap weight views. */
int           kont_metal_encode_gemm_ext_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                             id<MTLBuffer> bufC, kont_dtype_t w_dt, uint64_t scale_off,
                                             uint32_t B, uint32_t N, uint32_t K);
void          kont_metal_encode_head_rmsnorm_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                 id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                                 uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps);
void          kont_metal_encode_dense_amx_8dt_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                  id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                                  id<MTLBuffer> bufC, kont_dtype_t w_dt, uint64_t scale_off,
                                                  uint32_t B, uint32_t N, uint32_t K);
int           kont_metal_encode_ext_fused_swiglu_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufA,
                                                     id<MTLBuffer> bufWGate, uint64_t gate_off,
                                                     id<MTLBuffer> bufWUp,   uint64_t up_off,
                                                     id<MTLBuffer> bufHB,
                                                     kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                     kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                     uint32_t B, uint32_t F, uint32_t H);
int           kont_metal_encode_ext_fused_multi_proj_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                         id<MTLBuffer> bufA, uint32_t n_projs,
                                                         id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                                         id<MTLBuffer> const *bufCs,
                                                         const kont_dtype_t *dts, const uint64_t *scale_offs,
                                                         const uint32_t *Ns, uint32_t B, uint32_t K);
int           kont_metal_encode_ext_fast_gemv_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                  id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                                  id<MTLBuffer> bufC, kont_dtype_t w_dt, uint64_t scale_off,
                                                  uint32_t B, uint32_t N, uint32_t K, int32_t deterministic_gemm);
int           kont_metal_encode_ext_fast_swiglu_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                    id<MTLBuffer> bufA,
                                                    id<MTLBuffer> bufWGate, uint64_t gate_off,
                                                    id<MTLBuffer> bufWUp,   uint64_t up_off,
                                                    id<MTLBuffer> bufHB,
                                                    kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                                    kont_dtype_t up_dt,   uint64_t up_scale_off,
                                                    uint32_t B, uint32_t F, uint32_t H, int32_t deterministic_gemm);
int           kont_metal_encode_ext_fast_multi_proj_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufA, uint32_t n_projs,
                                                        id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                                        id<MTLBuffer> const *bufCs,
                                                        const kont_dtype_t *dts, const uint64_t *scale_offs,
                                                        const uint32_t *Ns, uint32_t B, uint32_t K,
                                                        int32_t deterministic_gemm);
int           kont_metal_encode_ptq1_prefill_fast_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                      id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                                      id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K,
                                                      int32_t deterministic_gemm);
int           kont_metal_encode_ptq1_prefill_dirA_f16_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                          id<MTLBuffer> bufA_f16, id<MTLBuffer> bufW, uint64_t w_off,
                                                          id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K,
                                                          int32_t deterministic_gemm);
int           kont_metal_looped_encode_rmsnorm_fwht_off(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                                        id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                                        uint32_t B, uint32_t H, float eps, uint32_t block);
int           kont_metal_looped_encode_residual_rmsnorm_fwht_off(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                                 id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                                 id<MTLBuffer> bufW, uint64_t w_off,
                                                                 id<MTLBuffer> bufY, id<MTLBuffer> bufYRot,
                                                                 uint32_t B, uint32_t H, float eps, uint32_t block);
int           kont_metal_looped_encode_sigmoid_gate_fwht(kont_metal_ctx_t *mc, id<MTLComputeCommandEncoder> enc,
                                                         id<MTLBuffer> x_inout, id<MTLBuffer> gate,
                                                         id<MTLBuffer> dst_rot, uint32_t B, uint32_t width,
                                                         uint32_t block, uint32_t write_unrot);

void          kont_metal_hybrid_ssm_detach_spec_ring(void *ext_ptr, void **ptr_out, size_t *cap_out);
int           kont_metal_q2t_mmap_range(const void *bctx, void **base_out, size_t *size_out);
uint64_t      kont_metal_mmap_resident_bytes(const void *bctx);
uint64_t      kont_metal_mmap_extent_bytes(const void *bctx);
uint64_t      kont_metal_mmap_resident_bytes_bounded(const void *bctx, uint64_t other_bytes,
                                                     uint64_t reclaim_bytes, uint64_t soft_bytes,
                                                     uint64_t hard_bytes, uint64_t crit_bytes);
uint64_t      kont_metal_advise_cold_weights(void *bctx, int32_t level);
uint64_t      kont_metal_looped_zero_copy_bytes(const void *bctx);

/* Stage XIII-A / XVII-2: Strict Audit0ULP & FastCommodity Raw PTQ1_0 encoders (`metal_q2t.m`). */
int           kont_metal_ptq1_x3_encode_strict_gemm_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                        id<MTLBuffer> bufA, id<MTLBuffer> rawW, uint64_t w_off,
                                                        id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K);
int           kont_metal_ptq1_x3_encode_strict_swiglu_upbias_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                                 id<MTLBuffer> bufA,
                                                                 id<MTLBuffer> rg, uint64_t wg_off,
                                                                 id<MTLBuffer> ru, uint64_t wu_off,
                                                                 id<MTLBuffer> bufC, id<MTLBuffer> up_bias,
                                                                 uint32_t B, uint32_t F, uint32_t H);
int           kont_metal_ptq1_x3_encode_fused_swiglu_upbias_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                                id<MTLComputeCommandEncoder> enc,
                                                                id<MTLBuffer> bufA,
                                                                id<MTLBuffer> bufWg, uint64_t wg_off,
                                                                id<MTLBuffer> bufWu, uint64_t wu_off,
                                                                id<MTLBuffer> bufC, id<MTLBuffer> bufUpBias,
                                                                uint32_t B, uint32_t F, uint32_t H,
                                                                int32_t deterministic_gemm);
int           kont_metal_ptq1_x3_encode_strict_swiglu_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                          id<MTLBuffer> bufA,
                                                          id<MTLBuffer> rg, uint64_t wg_off,
                                                          id<MTLBuffer> ru, uint64_t wu_off,
                                                          id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H);
int           kont_metal_ptq1_x3_encode_strict_multi_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                         id<MTLBuffer> bufA, uint32_t n_projs,
                                                         id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                                         id<MTLBuffer> const *bufCs, const uint32_t *Ns,
                                                         uint32_t B, uint32_t K);

/* Shared Metal compute encoder helpers (`metal_exec.m`, reused by `metal_hybrid_ssm.m`). */
void          kont_metal_encode_elemwise_buf2(id<MTLComputeCommandEncoder> enc,
                                              id<MTLComputePipelineState> pso,
                                              id<MTLBuffer> buf0, id<MTLBuffer> buf1, uint32_t len);
void          kont_metal_encode_rmsnorm_enc(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                            id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                            id<MTLBuffer> bufY, uint32_t B, uint32_t H, float eps);
void          kont_metal_encode_residual_rmsnorm_enc(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                     id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                                     id<MTLBuffer> bufW, uint64_t w_off,
                                                     id<MTLBuffer> bufY, uint32_t B, uint32_t H, float eps);
void          kont_metal_encode_rope_scatter_at(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                                const kont_metal_layer_t *ml, const host_rope_params_t *rp,
                                                NSUInteger layer_off, uint32_t q_dim,
                                                int use_f16_kv, int use_q8_kv);
void          kont_metal_encode_gqa_attention_at(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                 kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                                 const host_rope_params_t *rp, NSUInteger layer_off,
                                                 int use_f16_kv, int use_q8_kv,
                                                 int use_lineage_gqa, const kont_lineage_plan_t *lin_plan);

#endif /* KONT_ENABLE_METAL && __APPLE__ */
#endif /* KONT_METAL_INTERNAL_H */
