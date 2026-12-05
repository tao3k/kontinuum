/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal structs shared between `metal_hybrid_ssm.m` and
 * `metal_hybrid_ssm_lifecycle.m` (Stage XIII-1).
 */

#ifndef KONT_METAL_HYBRID_SSM_INTERNAL_H
#define KONT_METAL_HYBRID_SSM_INTERNAL_H

#include "metal_internal.h"

typedef struct {
    uint32_t B, n_chains, n_heads, d_k, d_v, d_conv, D_k, D_v, D_qkv;
    uint32_t tokens_per_block, max_blocks_per_seq, block_stride_f32;
    uint32_t conv_elems, state_elems;
    float    rms_eps;
    uint32_t ring_capture, ring_row_stride_f32, n_k_heads;
    uint32_t q_scale_inv_sqrt, has_a_scale, state_mode, decoupled_ssm;
} host_ssm_layer_params_t;

typedef struct {
    id<MTLBuffer> w_qkv;  kont_dtype_t dt_qkv; uint64_t scale_off_qkv; uint64_t off_qkv;
    id<MTLBuffer> w_z;    kont_dtype_t dt_z;   uint64_t scale_off_z;   uint64_t off_z;
    id<MTLBuffer> w_a;    kont_dtype_t dt_a;   uint64_t scale_off_a;   uint64_t off_a;
    id<MTLBuffer> w_b;    kont_dtype_t dt_b;   uint64_t scale_off_b;   uint64_t off_b;
    id<MTLBuffer> conv_w;  uint64_t off_conv_w;
    id<MTLBuffer> a_bias;  uint64_t off_a_bias;
    id<MTLBuffer> a_scale; uint64_t off_a_scale;
    id<MTLBuffer> norm_w;  uint64_t off_norm_w;
} kont_metal_ssm_layer_t;

typedef struct {
    uint32_t                    n_layers;
    id<MTLComputePipelineState> pso_ssm_conv1d_chain, pso_ssm_deltanet_chain, pso_ssm_deltanet_chain_d128, pso_ssm_f32_ab_kpar;
    id<MTLComputePipelineState> pso_ssm_f32_ab_bm8, pso_ssm_f32_ab_amx32, pso_ssm_conv1d_d4_par, pso_ssm_conv1d_d4_flush;
    id<MTLComputePipelineState> pso_ssm_deltanet_chunk16_d128_amx;
    id<MTLComputePipelineState> pso_ssm_conv1d_tree, pso_ssm_deltanet_tree, pso_gqa_rope_tree_kv, pso_gqa_tree_attend;
    kont_metal_ssm_layer_t     *layers;
    id<MTLBuffer>               buf_chain_offsets[KONT_METAL_SLOTS], buf_chain_rows[KONT_METAL_SLOTS];
    id<MTLBuffer>               buf_ssm_qkv, buf_ssm_qkv_act, buf_ssm_z, buf_ssm_a, buf_ssm_b, buf_ssm_o;
    id<MTLBuffer>               buf_ssm_conv_spill, buf_ssm_S_spill, buf_ssm_raw_o_spill, buf_spec_ring, buf_spec_tree_kv;
    void                       *cached_spec_ring_ptr, *cached_spec_tree_kv_ptr;
    size_t                      cached_spec_ring_bytes, cached_spec_tree_kv_bytes;
} kont_metal_hybrid_ssm_ext_t;

#endif /* KONT_METAL_HYBRID_SSM_INTERNAL_H */
