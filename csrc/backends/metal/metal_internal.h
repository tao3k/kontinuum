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

#include "kont_metal_mmap_window.h"
#include "kont_internal.h"
#include "kont_dtype_matrix_gen.h"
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
    /* Single-source generated Frontier / Quantized Weight Dtype Capability Matrix
     * (`csrc/include/kont_dtype_matrix_gen.h`, `KONT_EXT_DTYPE_COUNT` slots; zero hardcoded `[7]`). */
    id<MTLComputePipelineState> pso_ext_tiled[KONT_EXT_DTYPE_COUNT][5];
    /* ADR-0035 Zero-Spill BK=64 Fused `Gate+Up+SwiGLU` ([0:8x32, 1:16x64]) & `Multi-Proj` ([0:8x32, 1:16x64, 2:32x64]). */
    id<MTLComputePipelineState> pso_ext_fused_swiglu[KONT_EXT_DTYPE_COUNT][2];
    id<MTLComputePipelineState> pso_ext_fused_multi[KONT_EXT_DTYPE_COUNT][3];
    /* ADR-0038 Direct-A Zero-Copy `64x64` (`BK=64`, `16.0 KB`, 0-ULP) & `FastCommodity` 0-SRAM decode (`B == 1`). */
    id<MTLComputePipelineState> pso_ext_64x64_dirA[KONT_EXT_DTYPE_COUNT];
    id<MTLComputePipelineState> pso_ext_fast_gemv[KONT_EXT_DTYPE_COUNT];
    id<MTLComputePipelineState> pso_ext_fast_swiglu[KONT_EXT_DTYPE_COUNT];
    id<MTLComputePipelineState> pso_ext_fast_multi[KONT_EXT_DTYPE_COUNT];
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
    /* Stage XVIII: Pure-AST POO-promoted 27B Hybrid-SSM / Qwen3.5 0-ULP + Raw PTQ1_0 AMX PSOs */
    id<MTLComputePipelineState> pso_ssm_f32_ab_bm8_staged_0ulp;
    id<MTLComputePipelineState> pso_ssm_conv1d_d4_par_staged_0ulp;
    id<MTLComputePipelineState> pso_qwen35_split_qg_staged_0ulp;
    id<MTLComputePipelineState> pso_qwen35_sigmoid_gate_staged_0ulp;
    id<MTLComputePipelineState> pso_qwen35_gdn_v_perm_staged_0ulp;
    id<MTLComputePipelineState> pso_ptq1_amx_gemm_staged[3];
    id<MTLComputePipelineState> pso_ptq1_amx_swiglu_staged[3];
    /* Stage XIX: POO-promoted Stage XVIII-1 2x-Occupancy CLUT AMX & B=1 NR=4 Roofline PSOs */
    id<MTLComputePipelineState> pso_ptq1_s18_amx_gemm_clut_staged[3];
    id<MTLComputePipelineState> pso_ptq1_s18_amx_swiglu_clut_staged[2];
    id<MTLComputePipelineState> pso_ptq1_s18_b1_nr4_staged[3];
    /* Stage XX: POO/MOP Method-Combination Fast PTQ1_0 Pareto KDT PSOs (slots 109..114) */
    id<MTLComputePipelineState> pso_ptq1_x3_fast_staged[6];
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
    id<MTLComputePipelineState> pso_flash_gqa_f16_s32_0sram_d128;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s32_0sram_d64;
    id<MTLComputePipelineState> pso_flash_gqa_q8_s32_0sram_d128;
    id<MTLComputePipelineState> pso_flash_gqa_q8_s32_0sram_d64;
    id<MTLComputePipelineState> pso_flash_gqa_f16_s32_merge;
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
    id<MTLComputePipelineState> pso_geglu;
    id<MTLComputePipelineState> pso_scale_inplace_f32;
    id<MTLComputePipelineState> pso_softcap_inplace_f32;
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
    id<MTLComputePipelineState> base_pso_ssm_f32_ab_bm8_0ulp;
    id<MTLComputePipelineState> base_pso_ssm_conv1d_d4_par_0ulp;
    id<MTLComputePipelineState> base_pso_qwen35_split_qg_0ulp;
    id<MTLComputePipelineState> base_pso_qwen35_sigmoid_gate_0ulp;
    id<MTLComputePipelineState> base_pso_qwen35_gdn_v_perm_0ulp;
    id<MTLComputePipelineState> base_pso_ptq1_amx_gemm_8x32;
    id<MTLComputePipelineState> base_pso_ptq1_amx_swiglu_8x32;
    id<MTLComputePipelineState> base_pso_ptq1_s18_amx_gemm_clut[3];
    id<MTLComputePipelineState> base_pso_ptq1_s18_amx_swiglu_clut[2];
    id<MTLComputePipelineState> base_pso_ptq1_s18_b1_nr4[3];
    id<MTLComputePipelineState> base_pso_ptq1_x3_fast[6];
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
static inline id<MTLComputePipelineState> kont_metal_active_pso_ssm_ab_bm8(kont_metal_runtime_t *rt,
                                                                           id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_ssm_f32_ab_bm8_staged_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_ssm_conv1d_par(kont_metal_runtime_t *rt,
                                                                               id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_ssm_conv1d_d4_par_staged_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_qwen35_split_qg(kont_metal_runtime_t *rt,
                                                                                id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_qwen35_split_qg_staged_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_qwen35_sigmoid_gate(kont_metal_runtime_t *rt,
                                                                                    id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_qwen35_sigmoid_gate_staged_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_qwen35_gdn_v_perm(kont_metal_runtime_t *rt,
                                                                                  id<MTLComputePipelineState> fallback) {
    return kont_metal_snapshot_pso(rt, &rt->pso_qwen35_gdn_v_perm_staged_0ulp, fallback);
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_ptq1_amx_gemm(kont_metal_runtime_t *rt,
                                                                              uint32_t idx,
                                                                              id<MTLComputePipelineState> fallback) {
    return (idx < 3u) ? kont_metal_snapshot_pso(rt, &rt->pso_ptq1_amx_gemm_staged[idx], fallback) : fallback;
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_ptq1_amx_swiglu(kont_metal_runtime_t *rt,
                                                                                uint32_t idx,
                                                                                id<MTLComputePipelineState> fallback) {
    return (idx < 3u) ? kont_metal_snapshot_pso(rt, &rt->pso_ptq1_amx_swiglu_staged[idx], fallback) : fallback;
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_ptq1_s18_gemm_clut(kont_metal_runtime_t *rt,
                                                                                   uint32_t idx,
                                                                                   id<MTLComputePipelineState> fallback) {
    return (idx < 3u) ? kont_metal_snapshot_pso(rt, &rt->pso_ptq1_s18_amx_gemm_clut_staged[idx], fallback) : fallback;
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_ptq1_s18_swiglu_clut(kont_metal_runtime_t *rt,
                                                                                     uint32_t idx,
                                                                                     id<MTLComputePipelineState> fallback) {
    return (idx < 2u) ? kont_metal_snapshot_pso(rt, &rt->pso_ptq1_s18_amx_swiglu_clut_staged[idx], fallback) : fallback;
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_ptq1_s18_b1_nr4(kont_metal_runtime_t *rt,
                                                                                uint32_t idx,
                                                                                id<MTLComputePipelineState> fallback) {
    return (idx < 3u) ? kont_metal_snapshot_pso(rt, &rt->pso_ptq1_s18_b1_nr4_staged[idx], fallback) : fallback;
}
static inline id<MTLComputePipelineState> kont_metal_active_pso_ptq1_x3_fast(kont_metal_runtime_t *rt,
                                                                             uint32_t idx,
                                                                             id<MTLComputePipelineState> fallback) {
    return (idx < 6u) ? kont_metal_snapshot_pso(rt, &rt->pso_ptq1_x3_fast_staged[idx], fallback) : fallback;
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
    uint32_t swa_window;
    uint32_t k_eq_v;
    float    attn_softcap;
    uint32_t _pad_sc;
} host_rope_params_t;
typedef struct { uint32_t len; float scale; } host_scale_params_t;
typedef struct { uint32_t len; float cap; } host_softcap_params_t;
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
    id<MTLBuffer> v_norm;
    id<MTLBuffer> post_att_norm;
    id<MTLBuffer> post_ffn_norm;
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
    uint64_t      v_norm_off;
    uint64_t      post_att_norm_off;
    uint64_t      post_ffn_norm_off;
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
    uint32_t             moe_slice_ls;
    uint32_t             moe_slice_le;
    int32_t              in_flight;
    int32_t              retiring;
} kont_metal_cmd_slot_t;

struct kont_metal_prim_exec;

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
    id<MTLBuffer>       mmap_windows[KONT_METAL_MMAP_MAX_WINDOWS];
    uint32_t            mmap_window_count;
    uint64_t            mmap_window_stride;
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
    void               *idwr_ext;
    void               *q2t_ext;
    struct kont_metal_prim_exec *prim_exec;
    kont_model_spec_t   spec;
    uint64_t            spec_op_dispatches;
    /* Lowered 64-byte Scheme Compute DAG descriptor stamped on submit (zero getenv()). */
    kont_dag_desc_t     active_dag;
} kont_metal_ctx_t;

#include "metal_ops_decl.h"

struct kont_metal_prim_exec *kont_metal_prim_exec_create(id<MTLDevice> dev,
                                                         struct kont_qwen4_model *qm);
void                         kont_metal_prim_exec_destroy(struct kont_metal_prim_exec *exec);
kont_exec_ticket_t           kont_metal_prim_submit_slot(kont_metal_runtime_t *rt,
                                                         kont_metal_ctx_t *mc,
                                                         kont_metal_cmd_slot_t *slot,
                                                         int32_t slot_id,
                                                         kont_exec_plan_t *plan,
                                                         kont_batch_ctx_t *bc,
                                                         kont_exec_ticket_t ticket,
                                                         KontMetalFence *fence,
                                                         id<MTLCommandBuffer> cb,
                                                         int32_t deterministic_gemm,
                                                         int eff_logits);

#endif /* KONT_ENABLE_METAL && __APPLE__ */
#endif /* KONT_METAL_INTERNAL_H */
