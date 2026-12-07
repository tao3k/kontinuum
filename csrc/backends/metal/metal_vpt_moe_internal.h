/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal Types & Context Layout for Apple Silicon Metal 3 VPT MoE Actuator
 * (`csrc/backends/metal/metal_vpt_moe_internal.h`).
 */

#ifndef KONT_METAL_VPT_MOE_INTERNAL_H
#define KONT_METAL_VPT_MOE_INTERNAL_H

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include "kont_metal_vpt_moe.h"
#include "kont_emmu_tiered_vpt_ring.h"
#include "platform/apple_silicon.h"

#include <stdlib.h>
#include <string.h>

#define KONT_VPT_MAX_WAVE_GROUPS  512u
#define KONT_VPT_MAX_WAVE_PAIRS   8192u
#define KONT_VPT_MAX_GROUP_TOKS   16u
#define KONT_VPT_MAX_PIPE_LAYERS  64u
#define KONT_VPT_SPEC_SLOTS       5u /* 0=dynamic(255), 1=Q4_0(0), 2=Q2(1), 3=IQ4_XS(2), 4=Q4_K(3) */

typedef struct {
    uint32_t expert_id;
    uint32_t offset;
    uint32_t count;
    uint32_t _pad;
} kont_vpt_group_desc_t;

typedef struct {
    id<MTLBuffer> buf_out_bk;
    id<MTLBuffer> buf_ffn_xnorm;
    id<MTLBuffer> buf_ffn_xnorm_h;
    id<MTLBuffer> buf_ffn_sh_mid;
    id<MTLBuffer> buf_ffn_sh_out;
    id<MTLBuffer> buf_ffn_sh_gate;
    id<MTLBuffer> buf_ffn_logits;
    id<MTLBuffer> buf_ffn_layers;
    id<MTLBuffer> buf_sorted_tok;
    id<MTLBuffer> buf_sorted_bk;
    id<MTLBuffer> buf_bucket6_groups;
    id<MTLBuffer> buf_bucket6_indirect;
    id<MTLBuffer> buf_bucket6_params;
    id<MTLBuffer> buf_oopp_epistemic;
    id<MTLBuffer> buf_oopp_epistemic_b;
    id<MTLBuffer> buf_oopp_radix_bins;
    id<MTLBuffer> buf_oopp_spine_bits;
    id<MTLBuffer> buf_oopp_orig_a;
    id<MTLBuffer> buf_oopp_orig_b;
    id<MTLBuffer> buf_oopp_kept_idx;
    id<MTLBuffer> buf_oopp_exfold;
    id<MTLBuffer> buf_par_counts;
    id<MTLBuffer> buf_par_prot_cnts;
    id<MTLBuffer> buf_par_cursors;
    id<MTLBuffer> buf_par_fold_dst;
    id<MTLBuffer> buf_par_fold_scale;
    id<MTLBuffer> buf_conv_scores;
    id<MTLBuffer> buf_conv_streak;
    id<MTLBuffer> buf_blk_energy;
    id<MTLBuffer> buf_par_prot_cursors;
    id<MTLBuffer> buf_active_sh_cnt;
    id<MTLBuffer> buf_active_sh_indirect;
    id<MTLBuffer> buf_active_sh_toks;
    id<MTLBuffer> buf_tok_active_flag;
    uint32_t      conv_tok_cap;
    uint32_t      blk_energy_words;
    uint32_t      active_sh_tok_cap;
    size_t        out_bk_cap;
    size_t        ffn_xnorm_cap;
    size_t        ffn_xnorm_h_cap;
    size_t        ffn_sh_mid_cap;
    size_t        ffn_sh_out_cap;
    size_t        ffn_sh_gate_cap;
    size_t        ffn_logits_cap;
    size_t        oopp_exfold_cap;
    size_t        sorted_pairs_cap;
    uint32_t      oopp_tok_cap;
    uint32_t      bucket_slots_cap;
} kont_vpt_async_scratch_bank_t;

struct kont_metal_vpt_moe_ctx {
    id<MTLDevice>                device;
    kont_emmu_gpu_vpt_t         *vpt;
    uint32_t                     bank_count;
    id<MTLBuffer>                bank_bufs[KONT_GPU_VPT_MAX_BANKS];
    id<MTLBuffer>                buf_groups;
    id<MTLBuffer>                buf_sorted_tok;
    id<MTLBuffer>                buf_sorted_bk;
    id<MTLBuffer>                buf_out_bk;
    id<MTLBuffer>                buf_indirect;
    id<MTLBuffer>                buf_params;
    id<MTLBuffer>                buf_bucket_groups;
    id<MTLBuffer>                buf_bucket_indirect;
    id<MTLBuffer>                buf_bucket_params;
    id<MTLBuffer>                buf_bucket6_groups;
    id<MTLBuffer>                buf_bucket6_indirect;
    id<MTLBuffer>                buf_bucket6_params;
    id<MTLBuffer>                buf_ffn_xnorm;
    id<MTLBuffer>                buf_ffn_xnorm_h;
    id<MTLBuffer>                buf_ffn_sh_mid;
    id<MTLBuffer>                buf_ffn_sh_out;
    id<MTLBuffer>                buf_ffn_sh_gate;
    id<MTLBuffer>                buf_ffn_layers;
    id<MTLBuffer>                buf_ffn_logits;
    id<MTLBuffer>                buf_gdn_gram;
    id<MTLBuffer>                buf_oopp_epistemic;
    id<MTLBuffer>                buf_oopp_spine_bits;
    id<MTLBuffer>                buf_oopp_orig_a;
    id<MTLBuffer>                buf_oopp_orig_b;
    id<MTLBuffer>                buf_oopp_kept_idx;
    id<MTLBuffer>                buf_oopp_exfold;
    size_t                       out_bk_cap;
    size_t                       ffn_xnorm_cap;
    size_t                       ffn_xnorm_h_cap;
    size_t                       ffn_sh_mid_cap;
    size_t                       ffn_sh_out_cap;
    size_t                       ffn_sh_gate_cap;
    size_t                       ffn_logits_cap;
    size_t                       gdn_gram_cap;
    size_t                       oopp_exfold_cap;
    id<MTLComputePipelineState>  pso_gpu_coalesce;
    id<MTLComputePipelineState>  pso_gpu_coalesce_bucketed;
    id<MTLComputePipelineState>  pso_gpu_coalesce_bucket6;
    id<MTLComputePipelineState>  pso_gpu_coalesce_bucket6_par;
    id<MTLComputePipelineState>  pso_router_topk_softmax;
    id<MTLComputePipelineState>  pso_router_logits_sw8;
    id<MTLComputePipelineState>  pso_router_logits_amx;
    id<MTLComputePipelineState>  pso_router_logits_amx_m64_h;
    id<MTLComputePipelineState>  pso_router_logits_ws_h;
    id<MTLComputePipelineState>  pso_router_topk_logits;
    id<MTLComputePipelineState>  pso_router_topk_dynk_logits;
    id<MTLComputePipelineState>  pso_router_dynk_coalesce_fused;
    id<MTLComputePipelineState>  pso_router_dynk_exfold_b512;
    id<MTLComputePipelineState>  pso_router_epistemic_coalesce;
    id<MTLComputePipelineState>  pso_par_coalesce_topk_hist;
    id<MTLComputePipelineState>  pso_par_coalesce_conv_topk_hist;
    id<MTLComputePipelineState>  pso_par_coalesce_graded_topk_hist;
    id<MTLComputePipelineState>  pso_par_coalesce_active_sh_topk_hist;
    id<MTLComputePipelineState>  pso_par_coalesce_conv_gate_topk_hist;
    id<MTLComputePipelineState>  pso_par_coalesce_spine_pure_emit;
    id<MTLComputePipelineState>  pso_par_coalesce_spine_emit;
    id<MTLComputePipelineState>  pso_par_coalesce_spine_scatter;
    id<MTLComputePipelineState>  pso_par_coalesce_exfold_emit;
    id<MTLComputePipelineState>  pso_par_coalesce_scatter;
    id<MTLComputePipelineState>  pso_slc_hot_ema_update;
    id<MTLComputePipelineState>  pso_online_exfold_centroid;
    id<MTLComputePipelineState>  pso_requant_q4k_to_q2_emmu;
    id<MTLComputePipelineState>  pso_rmsnorm_shgate;
    id<MTLComputePipelineState>  pso_rmsnorm_shgate_fp16;
    id<MTLComputePipelineState>  pso_super32_flash_attn;
    id<MTLComputePipelineState>  pso_super32_flash_attn_amx;
    id<MTLComputePipelineState>  pso_super32_epistemic_attn_amx;
    id<MTLComputePipelineState>  pso_oopp_pyramid_select;
    id<MTLComputePipelineState>  pso_oopp_pyramid_select_superwave;
    id<MTLComputePipelineState>  pso_oopp_pyramid_radix_megawave;
    id<MTLComputePipelineState>  pso_oopp_pyramid_conv_radix;
    id<MTLComputePipelineState>  pso_oopp_pyramid_gather;
    id<MTLComputePipelineState>  pso_gdn_chunked_wy;
    id<MTLComputePipelineState>  pso_gdn_decode_t1;
    id<MTLComputePipelineState>  pso_gdn_wy_gram;
    id<MTLComputePipelineState>  pso_gdn_wy_gram_amx;
    id<MTLComputePipelineState>  pso_gdn_wy_sweep_hc;
    id<MTLComputePipelineState>  pso_fwht_1bit_attn_d256;
    id<MTLComputePipelineState>  pso_sparse_lm_head_q4;
    id<MTLComputePipelineState>  pso_sh_gu_sw8;
    id<MTLComputePipelineState>  pso_sh_dn_sw8;
    id<MTLComputePipelineState>  pso_sh_gu_amx;
    id<MTLComputePipelineState>  pso_sh_dn_amx;
    id<MTLComputePipelineState>  pso_sh_gu_ws128;
    id<MTLComputePipelineState>  pso_sh_dn_ws128;
    id<MTLComputePipelineState>  pso_sh_gu_multitile;
    id<MTLComputePipelineState>  pso_sh_dn_multitile;
    id<MTLComputePipelineState>  pso_sh_gu_zerospill_paired;
    id<MTLComputePipelineState>  pso_sh_dn_zerospill_paired;
    id<MTLComputePipelineState>  pso_sh_gu_zerospill_active;
    id<MTLComputePipelineState>  pso_sh_dn_zerospill_active;
    id<MTLComputePipelineState>  pso_fused_ffn_reduce;
    id<MTLComputePipelineState>  pso_fused_ffn_reduce_active_sh;
    id<MTLComputePipelineState>  pso_fused_reduce_next_rmsnorm_fp16;
    id<MTLComputePipelineState>  pso_fused_reduce_compact_conv_norm;
    id<MTLComputePipelineState>  pso_fused_reduce_active_sh_conv;
    id<MTLComputePipelineState>  pso_fused_reduce_gate_conv;
    id<MTLComputePipelineState>  pso_fused_reduce_gate_boundary_conv;
    id<MTLComputePipelineState>  pso_gate_up_coalesced;
    id<MTLComputePipelineState>  pso_down_coalesced;
    id<MTLComputePipelineState>  pso_amx_gate_up_m8;
    id<MTLComputePipelineState>  pso_amx_down_m8;
    id<MTLComputePipelineState>  pso_amx_gate_up_mixed;
    id<MTLComputePipelineState>  pso_amx_down_mixed;
    id<MTLComputePipelineState>  pso_amx_fp16_k64_gu_m8[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_gu_m16[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_gu_m32[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_gu_m64[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_dn_m8[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_dn_m16[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_dn_m32[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_fp16_k64_dn_m64[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_gemv_fp16_gu_m4[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_gemv_fp16_dn_m4[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws16_2bar_gu_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws16_2bar_dn[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws32_2bar_gu_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws32_2bar_dn[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws64_2bar_gu_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws64_2bar_dn[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws128_2bar_gu[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws128_2bar_gu_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws128_2bar_dn[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws_shuf_gu_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws_shuf_dn[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws256_2bar_gu_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_ws256_2bar_dn[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_zerospill_paired_gu_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_zerospill_paired_dn[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_zerospill_paired_gu_energy_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_zerospill_paired_dn_sparse[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_zerospill_paired_m32_gu_energy_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_zerospill_paired_m32_dn_sparse[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_zerospill_paired_compact_gu_energy_h[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_zerospill_paired_compact_dn_sparse[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_gemv_compact_gu_small[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_amx_compact_gu_medium[KONT_VPT_SPEC_SLOTS];
    id<MTLComputePipelineState>  pso_canonical_reduce;
    id<MTLComputePipelineState>  pso_canonical_reduce_vec4;
    kont_vpt_async_scratch_bank_t async_banks[KONT_MEGAWAVE_RING_MAX_BANKS];
    /* Persistent cross-wave SLC hot-expert EMA state & online GPU ExFold table (`REQ-EMMU-64..65`) */
    id<MTLBuffer>                buf_slc_ema_q8;
    id<MTLBuffer>                buf_slc_hot_ids;
    id<MTLBuffer>                buf_slc_hot_cnt;
    id<MTLBuffer>                buf_slc_hot_mask;
    id<MTLBuffer>                buf_slc_zero_mask;
    id<MTLBuffer>                buf_online_exfold_tbl;
    size_t                       slc_ema_cap;
    size_t                       online_exfold_cap;
    uint32_t                     online_exfold_ready;
};

typedef struct {
    uint32_t layer_idx;
    uint32_t n_experts;
    uint32_t batch_tokens;
    uint32_t top_k;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t act_kind;
    uint32_t n_groups;
} kont_vpt_moe_params_t;

typedef struct {
    uint32_t layer_start;
    uint32_t n_experts;
    uint32_t batch_tokens;
    uint32_t top_k;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t act_kind;
    uint32_t group_cap;
    uint32_t tg_x_gu;
    uint32_t tg_x_dn;
} kont_vpt_coalesce_params_t;

typedef struct {
    uint32_t layer_start;
    uint32_t n_experts;
    uint32_t batch_tokens;
    uint32_t top_k;
    uint32_t hidden_dim;
    uint32_t ffn_dim;
    uint32_t act_kind;
    uint32_t group_cap;
    uint32_t tg_x_gu[KONT_APPLE_VPT_BUCKET_COUNT];
    uint32_t tg_x_dn[KONT_APPLE_VPT_BUCKET_COUNT];
} kont_vpt_bucket_coalesce_params_t;

#include "kont_emmu_oopp_pyramid.h"
#include "kont_emmu_ws256_fwht_lmhead.h"
#include "kont_emmu_fused_reduce_attn2.h"
#include "kont_emmu_dynamic_topk.h"

typedef struct {
    uint32_t batch_tokens;
    uint32_t n_experts;
    uint32_t top_k;
    uint32_t hidden_dim;
} kont_vpt_router_params_t;

typedef struct {
    uint32_t batch_tokens;
    uint32_t top_k;
    uint32_t hidden_dim;
    uint32_t shared_ffn_dim;
    uint32_t act_kind;
    uint32_t shared_dtype;
    uint32_t layer_idx;
    uint32_t flags;
} kont_vpt_full_ffn_params_t;

typedef struct {
    uint32_t prev_tokens; uint32_t next_tokens; uint32_t hidden_dim;
    uint32_t sink_tokens; uint32_t local_tail_tokens; uint32_t use_epistemic_score;
} kont_vpt_oopp_compact_params_t;

typedef struct {
    uint32_t layer_idx; uint32_t n_experts; uint32_t batch_tokens; uint32_t top_k;
    uint32_t k_min; uint32_t mass_threshold_bps;
    uint32_t hidden_dim; uint32_t ffn_dim; uint32_t act_kind; uint32_t group_cap;
    uint32_t tau_fold_bps; uint32_t max_fold_fanin; uint32_t has_exfold;
    uint32_t tg_x_gu[6]; uint32_t tg_x_dn[6];
} kont_vpt_fused_b512_coalesce_params_t;

#endif /* KONT_METAL_VPT_MOE_INTERNAL_H */
