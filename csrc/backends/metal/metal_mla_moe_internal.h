/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Shared internal types for Apple Silicon Metal MLA/DSA + Grouped AMX MoE
 * (`metal_mla_moe_lifecycle.m` and `metal_mla_moe.m`).
 */
#ifndef KONTINUUM_METAL_MLA_MOE_INTERNAL_H
#define KONTINUUM_METAL_MLA_MOE_INTERNAL_H

#include "metal_internal.h"

typedef struct {
    id<MTLBuffer> w_q;            uint32_t dt_q;       uint64_t q4_off_q;       uint64_t off_w_q;
    id<MTLBuffer> w_dkv;          uint32_t dt_dkv;     uint64_t q4_off_dkv;     uint64_t off_w_dkv;
    id<MTLBuffer> kv_norm;                                                      uint64_t off_kv_norm;
    id<MTLBuffer> w_kr;           uint32_t dt_kr;      uint64_t q4_off_kr;      uint64_t off_w_kr;
    id<MTLBuffer> w_uk;           uint32_t dt_uk;      uint64_t q4_off_uk;      uint64_t off_w_uk;
    id<MTLBuffer> w_uv;           uint32_t dt_uv;      uint64_t q4_off_uv;      uint64_t off_w_uv;
    id<MTLBuffer> moe_router;     uint32_t dt_router;  uint64_t q4_off_router;  uint64_t off_moe_router;
    id<MTLBuffer> moe_router_bias;                                              uint64_t off_moe_router_bias;
    id<MTLBuffer> moe_w_gate;     uint32_t dt_gate;    uint64_t q4_off_gate;    uint64_t off_moe_w_gate;
    id<MTLBuffer> moe_w_up;       uint32_t dt_up;      uint64_t q4_off_up;      uint64_t off_moe_w_up;
    id<MTLBuffer> moe_w_down;     uint32_t dt_down;    uint64_t q4_off_down;    uint64_t off_moe_w_down;
    id<MTLBuffer> moe_sh_gate;    uint32_t dt_sh_gate; uint64_t q4_off_sh_gate; uint64_t off_moe_sh_gate;
    id<MTLBuffer> moe_sh_up;      uint32_t dt_sh_up;   uint64_t q4_off_sh_up;   uint64_t off_moe_sh_up;
    id<MTLBuffer> moe_sh_down;    uint32_t dt_sh_down; uint64_t q4_off_sh_down; uint64_t off_moe_sh_down;
} kont_metal_mla_layer_t;

/* Canonical 10-dtype slot index for grouped AMX MoE PSO table (Lean Thms 106 & 139). */
static inline int moe_dtype_slot(uint32_t dt) {
    switch ((kont_dtype_t)dt) {
        case KONT_DTYPE_F32:      return 0;
        case KONT_DTYPE_F16:      return 1;
        case KONT_DTYPE_Q4_0:     return 2;
        case KONT_DTYPE_BF16:     return 3;
        case KONT_DTYPE_FP8_E4M3: return 4;
        case KONT_DTYPE_Q8_0:     return 5;
        case KONT_DTYPE_Q4_K_M:   return 6;
        case KONT_DTYPE_Q6_K:     return 7;
        case KONT_DTYPE_MXFP4:    return 8;
        case KONT_DTYPE_PTQ1_0:   return 9;
        default:                  return -1;
    }
}

typedef struct {
    uint32_t                    n_layers;
    id<MTLComputePipelineState> pso_dense_f32_1sg_8x16;
    id<MTLComputePipelineState> pso_dense_f32_32x64;
    id<MTLComputePipelineState> pso_dense_q4_f32_1sg_8x16;
    id<MTLComputePipelineState> pso_dense_q4_f32_32x64;
    id<MTLComputePipelineState> pso_mla_q_rope_inplace;
    id<MTLComputePipelineState> pso_mla_norm_rope_scatter;
    id<MTLComputePipelineState> pso_mla_absorbed_attn_split8;
    id<MTLComputePipelineState> pso_moe_router_select_topk;
    id<MTLComputePipelineState> pso_moe_build_group_plan;
    id<MTLComputePipelineState> pso_moe_grouped[10];
    id<MTLComputePipelineState> pso_moe_grouped_fused[10];
    id<MTLComputePipelineState> pso_moe_grouped_4sg[10];
    id<MTLComputePipelineState> pso_moe_grouped_fused_gu_4sg[10];
    id<MTLComputePipelineState> pso_mla_wuk_amx[10];
    id<MTLComputePipelineState> pso_mla_wuv_amx[10];
    id<MTLComputePipelineState> pso_moe_canonical_reduce;
    id<MTLComputePipelineState> pso_moe_canonical_reduce_rmsnorm;
    id<MTLComputePipelineState> pso_moe_canonical_reduce_store;
    kont_metal_mla_layer_t     *layers;
    id<MTLBuffer>               buf_mla_q;
    id<MTLBuffer>               buf_mla_ckv;
    id<MTLBuffer>               buf_mla_kpe;
    id<MTLBuffer>               buf_mla_lat;
    id<MTLBuffer>               buf_mla_qabs;
    id<MTLBuffer>               buf_mla_olat;
    id<MTLBuffer>               buf_mla_sg_olat;
    id<MTLBuffer>               buf_mla_blk_scores;
    id<MTLBuffer>               buf_mla_blk_sel;
    id<MTLBuffer>               buf_moe_top_idx;
    id<MTLBuffer>               buf_moe_top_w;
    id<MTLBuffer>               buf_moe_probs;
    id<MTLBuffer>               buf_moe_sel;
    id<MTLBuffer>               buf_moe_used;
    id<MTLBuffer>               buf_moe_counts; /* [n_layers * moe_counts_stride] zero-sync per-layer histogram */
    uint32_t                    moe_counts_stride;
    uint32_t                    moe_n_experts;
    uint64_t                    zero_copy_moe_bytes;
    uint64_t                    copied_moe_bytes;
    id<MTLBuffer>               buf_moe_cursors;
    id<MTLBuffer>               buf_moe_sorted_b;
    id<MTLBuffer>               buf_moe_sorted_k;
    id<MTLBuffer>               buf_moe_tile_descs;
    id<MTLBuffer>               buf_moe_indirect;
    id<MTLBuffer>               buf_moe_hb_gate;
    id<MTLBuffer>               buf_moe_hb_up;
    id<MTLBuffer>               buf_moe_out_bk;
    id<MTLBuffer>               buf_sh_hb;
    id<MTLBuffer>               buf_sh_hb2;
    id<MTLBuffer>               buf_sh_out;
    id<MTLBuffer>               buf_zero_bias;
} kont_metal_mla_moe_ext_t;

int compile_mla_moe_psos(id<MTLDevice> dev, kont_metal_mla_moe_ext_t *ext);

#endif /* KONTINUUM_METAL_MLA_MOE_INTERNAL_H */
