/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal structs for Apple Silicon Metal Looped Recurrent Latent Depth
 * (`metal_looped_lifecycle.m` + `metal_looped_depth.m`).
 */

#ifndef KONT_METAL_LOOPED_INTERNAL_H
#define KONT_METAL_LOOPED_INTERNAL_H

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "looped_depth.h"

typedef struct { uint32_t B, N, K, add_mode; } host_loop_matvec_params_t;
typedef struct { uint32_t B, N, K, add_mode, has_gate, _pad0, _pad1, _pad2; } host_loop_matvec_bf16_params_t;
typedef struct { uint32_t B, H, has_delta, _pad; } host_loop_ws_params_t;
typedef struct { uint32_t B, H; float omega; uint32_t rms_match; } host_loop_cd_params_t;
typedef struct { uint32_t B, width, block, inverse; } host_loop_fwht_params_t;
typedef struct { uint32_t B, n_heads, hd, _pad; } host_qwen35_split_qg_params_t;
typedef struct { uint32_t B, n_k, n_v, d_v; } host_qwen35_gdn_perm_params_t;
typedef struct { uint32_t B, H; float eps; uint32_t block; } host_qwen35_rms_fwht_params_t;
typedef struct { uint32_t B, n_k, n_v, d_v, block, write_grouped; } host_qwen35_gdn_perm_fwht_params_t;
typedef struct { uint32_t B, width, block, write_unrot; } host_qwen35_sig_gate_fwht_params_t;

typedef struct {
    uint32_t      in_dim;
    uint32_t      out_dim;
    uint32_t      rank;
    int32_t       present;
    id<MTLBuffer> lora_a_bf16;
    id<MTLBuffer> lora_b_bf16;
    float        *gate_scale[KONT_LOOP_MAX_PASSES]; /* Tiny [rank] folded diagonal scale * g[p, r] */
} kont_metal_lora_pair_t;

typedef struct {
    kont_metal_lora_pair_t ssm_qkv, ssm_a, ssm_b, ssm_o;
    kont_metal_lora_pair_t q, k, v, o;
    kont_metal_lora_pair_t mlp_up, mlp_down;
} kont_metal_layer_lora_t;

typedef struct {
    uint32_t      mixer_rank;
    id<MTLBuffer> norm;
    id<MTLBuffer> mix_a;
    id<MTLBuffer> mix_b;
    id<MTLBuffer> one_plus_dk[KONT_LOOP_MAX_PASSES];
    id<MTLBuffer> g_eff[KONT_LOOP_MAX_PASSES];
} kont_metal_cross_mixer_t;

typedef struct {
    id<MTLComputePipelineState> pso_copy;
    id<MTLComputePipelineState> pso_matvec;
    id<MTLComputePipelineState> pso_matvec_kpar;
    id<MTLComputePipelineState> pso_matvec_bf16;
    id<MTLComputePipelineState> pso_matvec_kpar_bf16_gated;
    id<MTLComputePipelineState> pso_ws_prep;
    id<MTLComputePipelineState> pso_ws_combine;
    id<MTLComputePipelineState> pso_mixer_prep;
    id<MTLComputePipelineState> pso_mixer_combine;
    id<MTLComputePipelineState> pso_cd_hidden;
    id<MTLComputePipelineState> pso_fwht;
    id<MTLComputePipelineState> pso_split_qg;
    id<MTLComputePipelineState> pso_sigmoid_gate;
    id<MTLComputePipelineState> pso_gdn_v_perm;
    id<MTLComputePipelineState> pso_rmsnorm_fwht;
    id<MTLComputePipelineState> pso_residual_rmsnorm_fwht;
    id<MTLComputePipelineState> pso_gdn_v_perm_fwht;
    id<MTLComputePipelineState> pso_sigmoid_gate_fwht;

    /* WorkspaceEntry */
    uint32_t                    ws_rank;
    id<MTLBuffer>               ws_norm_s;
    id<MTLBuffer>               ws_norm_a;
    id<MTLBuffer>               ws_entry_a;
    id<MTLBuffer>               ws_entry_b;
    id<MTLBuffer>               ws_gs_eff[KONT_LOOP_MAX_PASSES];
    id<MTLBuffer>               ws_gm_eff[KONT_LOOP_MAX_PASSES];

    /* Per-core CrossPassMixers & LoRAs */
    uint32_t                    n_core;
    uint32_t                    coda_lora_layers;
    kont_metal_cross_mixer_t   *mixers;
    kont_metal_layer_lora_t    *core_lora;
    kont_metal_layer_lora_t    *coda_lora;

    /* Scratch & Hadamard buffers */
    id<MTLBuffer>               buf_anchor;
    id<MTLBuffer>               buf_m_prev;
    id<MTLBuffer>               buf_s_ref;
    id<MTLBuffer>               buf_cat_2h;
    id<MTLBuffer>               buf_ws_scales;
    id<MTLBuffer>               buf_tmp_r;
    id<MTLBuffer>               buf_delta_h;
    id<MTLBuffer>               buf_x_rot;
    id<MTLBuffer>               buf_q_full;
    id<MTLBuffer>               buf_q_gate;
    id<MTLBuffer>               buf_x_rot_qdim;
    id<MTLBuffer>               buf_x_rot_ffn;
    id<MTLBuffer>               buf_hadamard_signs;
    id<MTLBuffer>               buf_hadamard_signs_qdim;
    id<MTLBuffer>               buf_hadamard_signs_ffn;
    uint32_t                    synced_hadamard_block;
    uint64_t                    synced_epoch;
    uint64_t                    zero_copy_bytes;
} kont_metal_looped_ext_t;

#endif /* KONT_ENABLE_METAL && __APPLE__ */
#endif /* KONT_METAL_LOOPED_INTERNAL_H */
