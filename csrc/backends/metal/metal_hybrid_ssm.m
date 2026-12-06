/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Execution Extension for Hybrid Gated DeltaNet
 * Linear-Attention SSM + GQA + Sparse MoE (`KONT_STATE_SSM_SNAPSHOT = 2`)
 * with O(1) Block-Boundary Immutable COW Checkpoints & Zero-Race Causal-Chain
 * Execution (ADR-0025; Quint Spec #33; Lean 4 Theorems 116--119).
 *
 * Reuses:
 *   - Unified 8-dtype full-FP32 AMX dense GEMM (`kont_metal_encode_dense_amx_8dt`)
 *   - Zero-Sync GPU-Indirect Grouped AMX Sparse MoE (`kont_metal_encode_moe_ffn_layer`)
 *   - Native Metal RoPE/KV-scatter & Split-8 Flash-GQA / Paged-GQA shaders via
 *     64B-aligned `slab_buf` buffer offsets (`m->layer_slab_offsets[l]`, `layer=0`)
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_hybrid_ssm_internal.h"
#include "kont_idwr.h"
#include "kont_profile_dispatch.h"
#include "looped_depth.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    kont_metal_runtime_t        *rt;
    kont_metal_ctx_t            *mc;
    kont_metal_hybrid_ssm_ext_t *ext;
    kont_metal_cmd_slot_t       *slot;
    id<MTLComputeCommandEncoder> enc;
    uint32_t                     slot_id, B;
    int32_t                      compute_logits;
    uint32_t                     n_chains, kv_stride_elems;
    int                          use_q8_kv, use_f16_kv, use_lineage_gqa;
    const kont_lineage_plan_t   *lin_plan;
    const host_ssm_layer_params_t *sp;
    id<MTLBuffer>                spec_ring_buf, spec_tree_kv_buf;
    uint32_t                     ring_capture;
    size_t                       ssm_layer_b;
    int                          use_fwht, use_fused_rms_fwht;
    int32_t                      deterministic_gemm;
    id<MTLBuffer>                buf_x_rot;
    uint32_t                     max_chain_len;
    int                          all_chains_contiguous;
    const kont_batch_ctx_t      *bc;
} metal_hybrid_layer_env_t;
#include "metal_spec_tree.h"

static inline int encode_hybrid_f32_to_f16(const metal_hybrid_layer_env_t *e,
                                           id<MTLBuffer> bufA, uint32_t B, uint32_t K) {
    if (!kont_dag_metal_ptq1_amx_allowed(&e->mc->active_dag, e->deterministic_gemm)) return 0;
    int b_pad = kont_metal_q2t_f32_to_f16_pad(e->rt, e->mc, e->enc, bufA, B, K, e->deterministic_gemm);
    if (b_pad > 0) return b_pad;
    if (B < 64u || (B & 63u) != 0u || !e->mc->buf_A_f16 ||
        e->mc->buf_A_f16.length < (size_t)B * K * sizeof(uint16_t)) return 0;
    kont_metal_encode_elemwise_buf2(e->enc, e->rt->pso_f32_to_f16, bufA, e->mc->buf_A_f16, B * K);
    return (int)B;
}

static inline void encode_hybrid_gemm_f16a(const metal_hybrid_layer_env_t *e,
                                           id<MTLBuffer> bufA, int a_is_f16_ready,
                                           id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                           kont_dtype_t w_dt, uint64_t scale_off,
                                           uint32_t B, uint32_t N, uint32_t K) {
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        if (kont_metal_q2t_encode_gemm_f16a_off(e->rt, e->mc, e->enc, bufA, a_is_f16_ready,
                                                bufW, w_off, bufC, B, N, K, e->deterministic_gemm)) {
            return;
        }
        if (w_off == 0ULL) bufW = kont_metal_q2t_resolve_raw_ptq1(e->mc, bufW, N, K);
        if (kont_dag_metal_ptq1_amx_allowed(&e->mc->active_dag, e->deterministic_gemm)) {
            if (a_is_f16_ready &&
                kont_metal_encode_ptq1_prefill_dirA_f16_off(e->rt, e->enc, e->mc->buf_A_f16, bufW, w_off, bufC, B, N, K, e->deterministic_gemm)) {
                return;
            }
            if (B >= 5u && kont_metal_encode_ptq1_prefill_fast_off(e->rt, e->enc, bufA, bufW, w_off, bufC, B, N, K, e->deterministic_gemm)) {
                return;
            }
        }
    }
    kont_metal_encode_dense_amx_8dt_off(e->rt, e->mc, e->enc, bufA, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
}

static inline void encode_hybrid_gemm(const metal_hybrid_layer_env_t *e,
                                      id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                      kont_dtype_t w_dt, uint64_t scale_off,
                                      uint32_t B, uint32_t N, uint32_t K) {
    int f16_ok = (w_dt == KONT_DTYPE_PTQ1_0 && B >= 2u &&
                  kont_dag_metal_ptq1_amx_allowed(&e->mc->active_dag, e->deterministic_gemm) &&
                  (kont_metal_q2t_lookup_off(e->mc, bufW, w_off, N, K, NULL) != nil || (B >= 64u && (B & 63u) == 0u)))
               ? encode_hybrid_f32_to_f16(e, bufA, B, K) : 0;
    encode_hybrid_gemm_f16a(e, bufA, f16_ok, bufW, w_off, bufC, w_dt, scale_off, B, N, K);
}

static void encode_hybrid_layer_metal(const metal_hybrid_layer_env_t *e,
                                      uint32_t phys_l, uint32_t cache_slot,
                                      int lora_mode, uint32_t lora_idx, int32_t lora_p_idx,
                                      int pre_normed, id<MTLBuffer> next_rms_or_nil, uint64_t next_rms_off,
                                      int is_final_exec) {
    kont_metal_runtime_t *rt = e->rt;
    kont_metal_ctx_t *mc = e->mc;
    kont_metal_hybrid_ssm_ext_t *ext = e->ext;
    id<MTLComputeCommandEncoder> enc = e->enc;
    const kont_model_t *m = mc->model;
    const uint32_t B = e->B, H = m->hidden_dim, KV = m->kv_dim, F = m->ffn_dim, q_dim = kont_model_q_dim(m);
    const uint32_t n_h = m->ssm_n_heads, n_k = kont_model_ssm_n_k_heads(m);
    const uint32_t d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim;
    const uint32_t D_v = n_h * d_v, D_qkv = 2u * n_k * d_k + D_v;
    kont_metal_layer_t *bl = &mc->layers[phys_l];
    NSUInteger layer_off = (NSUInteger)m->layer_slab_offsets[cache_slot];

    id<MTLBuffer> x_att = mc->buf_XB;
    if (!pre_normed) {
        if (e->use_fused_rms_fwht &&
            kont_metal_looped_encode_rmsnorm_fwht_off(mc, enc, mc->buf_X, bl->rms_att, bl->rms_att_off,
                                                      mc->buf_XB, e->buf_x_rot, B, H, m->rms_eps, m->hadamard_block)) {
            x_att = e->buf_x_rot;
        } else {
            kont_metal_encode_rmsnorm_enc(rt, enc, mc->buf_X, bl->rms_att, bl->rms_att_off, mc->buf_XB, B, H, m->rms_eps);
            if (e->use_fwht && e->buf_x_rot) {
                kont_metal_looped_encode_fwht(mc, enc, mc->buf_XB, e->buf_x_rot, B, H, m->hadamard_block, 0u);
                x_att = e->buf_x_rot;
            }
        }
    } else if (e->use_fused_rms_fwht) {
        x_att = e->buf_x_rot;
    } else if (e->use_fwht && e->buf_x_rot) {
        kont_metal_looped_encode_fwht(mc, enc, mc->buf_XB, e->buf_x_rot, B, H, m->hadamard_block, 0u);
        x_att = e->buf_x_rot;
    }

    if (m->layer_kinds[phys_l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
        kont_metal_ssm_layer_t *sl = &ext->layers[phys_l];

        {
            id<MTLBuffer> x_ab = m->hadamard_skip_ssm_ab ? mc->buf_XB : x_att;
            const int ptq1_pf = (kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, e->deterministic_gemm) && B >= 2u && sl->dt_qkv == KONT_DTYPE_PTQ1_0);
            const int q2t_ssm = (sl->dt_qkv == KONT_DTYPE_PTQ1_0 &&
                                 (kont_metal_q2t_lookup_off(mc, sl->w_qkv, sl->off_qkv, D_qkv, H, NULL) != nil ||
                                  e->deterministic_gemm ||
                                  (B == 1u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, e->deterministic_gemm))));
            id<MTLBuffer> ws4[4] = { sl->w_qkv, sl->w_z, sl->w_a, sl->w_b };
            uint64_t      wo4[4] = { sl->off_qkv, sl->off_z, sl->off_a, sl->off_b };
            id<MTLBuffer> cs4[4] = { ext->buf_ssm_qkv, ext->buf_ssm_z, ext->buf_ssm_a, ext->buf_ssm_b };
            kont_dtype_t dts4[4] = { sl->dt_qkv, sl->dt_z, sl->dt_a, sl->dt_b };
            uint64_t     sos4[4] = { sl->scale_off_qkv, sl->scale_off_z, sl->scale_off_a, sl->scale_off_b };
            uint32_t     ns4[4]  = { D_qkv, D_v, n_h, n_h };
            int ab_done = 0;
            if (ptq1_pf) {
                int f16_att = (B >= 5u && B <= 64u && kont_metal_q2t_lookup_off(mc, sl->w_qkv, sl->off_qkv, D_qkv, H, NULL) == nil) ? 0 : encode_hybrid_f32_to_f16(e, x_att, B, H);
                if (f16_att != 0 || sl->dt_z != KONT_DTYPE_PTQ1_0 ||
                    !kont_metal_ptq1_x3_encode_multi3_off(rt, mc, enc, x_att, 2u, ws4, wo4, cs4, ns4, B, H, e->deterministic_gemm)) {
                    encode_hybrid_gemm_f16a(e, x_att, f16_att, sl->w_qkv, sl->off_qkv, ext->buf_ssm_qkv, sl->dt_qkv, sl->scale_off_qkv, B, D_qkv, H);
                    encode_hybrid_gemm_f16a(e, x_att, f16_att, sl->w_z,   sl->off_z,   ext->buf_ssm_z,   sl->dt_z,   sl->scale_off_z,   B, D_v,   H);
                }
            } else if (q2t_ssm) {
                if (!m->hadamard_skip_ssm_ab &&
                    kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_att, 4u, ws4, wo4, cs4, dts4, ns4, B, H, e->deterministic_gemm)) {
                    ab_done = 1;
                } else if (!kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_att, 2u, ws4, wo4, cs4, dts4, ns4, B, H, e->deterministic_gemm)) {
                    encode_hybrid_gemm(e, x_att, sl->w_qkv, sl->off_qkv, ext->buf_ssm_qkv, sl->dt_qkv, sl->scale_off_qkv, B, D_qkv, H);
                    encode_hybrid_gemm(e, x_att, sl->w_z,   sl->off_z,   ext->buf_ssm_z,   sl->dt_z,   sl->scale_off_z,   B, D_v,   H);
                }
            } else if (!m->hadamard_skip_ssm_ab && sl->dt_qkv != KONT_DTYPE_PTQ1_0 &&
                       kont_metal_encode_ext_fused_multi_proj_off(rt, enc, x_att, 4u, ws4, wo4, cs4, dts4, sos4, ns4, B, H)) {
                ab_done = 1;
            } else if (sl->dt_qkv == KONT_DTYPE_PTQ1_0 ||
                       !kont_metal_encode_ext_fused_multi_proj_off(rt, enc, x_att, 2u, ws4, wo4, cs4, dts4, sos4, ns4, B, H)) {
                encode_hybrid_gemm(e, x_att, sl->w_qkv, sl->off_qkv, ext->buf_ssm_qkv, sl->dt_qkv, sl->scale_off_qkv, B, D_qkv, H);
                encode_hybrid_gemm(e, x_att, sl->w_z,   sl->off_z,   ext->buf_ssm_z,   sl->dt_z,   sl->scale_off_z,   B, D_v,   H);
            }
            if (!ab_done) {
                if (sl->dt_a == KONT_DTYPE_F32 && sl->dt_b == KONT_DTYPE_F32 &&
                    (H & 3u) == 0u && (sl->off_a & 15ULL) == 0ULL && (sl->off_b & 15ULL) == 0ULL &&
                    n_h <= 256u && ext->pso_ssm_f32_ab_kpar) {
                    uint32_t abp[4] = { B, n_h, H >> 2u, 0u };
                    const uint32_t ab_def = (!e->deterministic_gemm && B >= 96u) ? (uint32_t)KONT_KSLOT_M_SSM_AB_AMX32
                                          : ((B >= 2u) ? (uint32_t)KONT_KSLOT_M_SSM_AB_BM8_0ULP : 0u);
                    const uint32_t ab_sel = kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_SSM_AB_PROJ, (uint16_t)KONT_KDTYPE_ANY,
                        e->deterministic_gemm ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST, B, n_h, e->deterministic_gemm ? 1u : 0u, ab_def);
                    const int use_ab_amx = (!e->deterministic_gemm && ab_sel == (uint32_t)KONT_KSLOT_M_SSM_AB_AMX32 && ext->pso_ssm_f32_ab_amx32 != nil);
                    const int use_ab_bm8 = (!use_ab_amx && ab_sel == (uint32_t)KONT_KSLOT_M_SSM_AB_BM8_0ULP && ext->pso_ssm_f32_ab_bm8 != nil);
                    [enc setComputePipelineState:(use_ab_amx ? ext->pso_ssm_f32_ab_amx32
                                                            : (use_ab_bm8 ? kont_metal_active_pso_ssm_ab_bm8(rt, ext->pso_ssm_f32_ab_bm8)
                                                                          : ext->pso_ssm_f32_ab_kpar))];
                    [enc setBuffer:x_ab           offset:0 atIndex:0];
                    [enc setBuffer:sl->w_a        offset:(NSUInteger)sl->off_a atIndex:1];
                    [enc setBuffer:sl->w_b        offset:(NSUInteger)sl->off_b atIndex:2];
                    [enc setBuffer:ext->buf_ssm_a offset:0 atIndex:3];
                    [enc setBuffer:ext->buf_ssm_b offset:0 atIndex:4];
                    [enc setBytes:abp length:sizeof(abp) atIndex:5];
                    MTLSize ab_grid = use_ab_amx ? MTLSizeMake((2u * n_h + 31u) / 32u, (B + 31u) / 32u, 1)
                                                 : (use_ab_bm8 ? MTLSizeMake(2u * n_h, (B + 7u) / 8u, 1)
                                                               : MTLSizeMake(2u * n_h, B, 1));
                    [enc dispatchThreadgroups:ab_grid threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else if (!kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_ab, 2u, ws4 + 2, wo4 + 2, cs4 + 2, dts4 + 2, ns4 + 2, B, H, e->deterministic_gemm) &&
                           (sl->dt_a == KONT_DTYPE_PTQ1_0 ||
                            !kont_metal_encode_ext_fused_multi_proj_off(rt, enc, x_ab, 2u, ws4 + 2, wo4 + 2, cs4 + 2, dts4 + 2, sos4 + 2, ns4 + 2, B, H))) {
                    encode_hybrid_gemm(e, x_ab, sl->w_a, sl->off_a, ext->buf_ssm_a, sl->dt_a, sl->scale_off_a, B, n_h, H);
                    encode_hybrid_gemm(e, x_ab, sl->w_b, sl->off_b, ext->buf_ssm_b, sl->dt_b, sl->scale_off_b, B, n_h, H);
                }
            }
        }
        if (lora_mode >= 0) {
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 0, mc->buf_XB, ext->buf_ssm_qkv, B);
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 1, mc->buf_XB, ext->buf_ssm_a,   B);
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 2, mc->buf_XB, ext->buf_ssm_b,   B);
        }

        uint32_t ssm_slot = e->ring_capture ? metal_ssm_slot_for_cache_slot(m, cache_slot) : 0u;
        NSUInteger ring_layer_off = e->ring_capture ? ((NSUInteger)ssm_slot * (NSUInteger)e->ssm_layer_b) : 0u;
        id<MTLBuffer> ssm_state_buf = m->ssm_decoupled_pool ? mc->ssm_slab_buf : mc->slab_buf;
        NSUInteger ssm_layer_off = (NSUInteger)(m->ssm_decoupled_pool ? m->ssm_slot_offsets[cache_slot] : m->layer_slab_offsets[cache_slot]);
        host_ssm_layer_params_t spl = *e->sp;
        spl.has_a_scale = (sl->a_scale != nil) ? 1u : 0u;
        const int use_d128_reg = (d_k == 128u && d_v == 128u && ext->pso_ssm_deltanet_chain_d128 != nil && ext->pso_ssm_deltanet_chain_d128.maxTotalThreadsPerThreadgroup >= 256u);
        if (m->ssm_state_mode == 2u) spl.state_mode = 2u;
        else if (m->ssm_state_mode == 1u) spl.state_mode = 1u;
        else if (use_d128_reg && kont_dag_metal_gdn_state_q8_allowed(&mc->active_dag, e->deterministic_gemm)) spl.state_mode = 2u;
        else if (use_d128_reg && kont_dag_metal_gdn_state_f16_allowed(&mc->active_dag, e->deterministic_gemm)) spl.state_mode = 1u;
        else spl.state_mode = 0u;

        if (e->bc && e->bc->spec_tree_active) {
            kont_metal_encode_ssm_tree_layer(e, sl, &spl, ssm_state_buf, ssm_layer_off, ring_layer_off, D_qkv, n_h);
        } else {
        if (m->ssm_conv_kernel == 4u && (D_qkv & 3u) == 0u && e->ring_capture == 0u && e->all_chains_contiguous &&
            ext->pso_ssm_conv1d_d4_par != nil && ext->pso_ssm_conv1d_d4_flush != nil &&
            kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_CONV1D_SSM, (uint16_t)KONT_KDTYPE_ANY,
                e->deterministic_gemm ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST,
                e->max_chain_len, D_qkv, e->deterministic_gemm ? 1u : 0u,
                (e->max_chain_len >= 4u) ? (uint32_t)KONT_KSLOT_M_CONV1D_PAR_0ULP : 0u) == (uint32_t)KONT_KSLOT_M_CONV1D_PAR_0ULP) {
            [enc setComputePipelineState:kont_metal_active_pso_ssm_conv1d_par(rt, ext->pso_ssm_conv1d_d4_par)];
            [enc setBuffer:ext->buf_ssm_qkv                   offset:0                    atIndex:0];
            [enc setBuffer:sl->conv_w                         offset:(NSUInteger)sl->off_conv_w atIndex:1];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:2];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:3];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:4];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:5];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:6];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:7];
            [enc setBytes:&spl length:sizeof(spl) atIndex:8];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:9];
            [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 255u) / 256u, e->max_chain_len, e->n_chains)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            if (spl.decoupled_ssm != 2u) {
                [enc setComputePipelineState:ext->pso_ssm_conv1d_d4_flush];
                [enc setBuffer:ext->buf_ssm_qkv                   offset:0                    atIndex:0];
                [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:1];
                [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:2];
                [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:3];
                [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:4];
                [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:5];
                [enc setBytes:&spl length:sizeof(spl) atIndex:6];
                [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:7];
                [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 255u) / 256u, e->n_chains, 1)
                    threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            }
        } else {
            [enc setComputePipelineState:ext->pso_ssm_conv1d_chain];
            [enc setBuffer:ext->buf_ssm_qkv                   offset:0                    atIndex:0];
            [enc setBuffer:sl->conv_w                         offset:(NSUInteger)sl->off_conv_w atIndex:1];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:2];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:3];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:4];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:5];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:6];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:7];
            [enc setBuffer:ext->buf_ssm_conv_spill            offset:0                    atIndex:8];
            [enc setBytes:&spl length:sizeof(spl) atIndex:9];
            [enc setBuffer:e->spec_ring_buf                   offset:ring_layer_off       atIndex:10];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:11];
            [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 63u) / 64u, e->n_chains, 1)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }

        /* `use_d128_reg` and `spl.state_mode` hoisted above `spec_tree_active` (BUG H-1 fix). */
        const int use_d128_chunk_amx =
            (use_d128_reg && !e->deterministic_gemm && e->ring_capture == 0u && e->all_chains_contiguous &&
             ext->pso_ssm_deltanet_chunk16_d128_amx != nil &&
             ext->pso_ssm_deltanet_chunk16_d128_amx.maxTotalThreadsPerThreadgroup >= 256u &&
             kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_DELTANET_SSM, (uint16_t)KONT_KDTYPE_ANY,
                 (uint8_t)KONT_KREGIME_FAST, e->max_chain_len, d_k, 0u,
                 (e->max_chain_len >= 16u) ? (uint32_t)KONT_KSLOT_M_DELTANET_CHUNK16_AMX : 0u) == (uint32_t)KONT_KSLOT_M_DELTANET_CHUNK16_AMX);
        if (use_d128_chunk_amx) {
            [enc setComputePipelineState:ext->pso_ssm_deltanet_chunk16_d128_amx];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:0];
            [enc setBuffer:ext->buf_ssm_z                     offset:0                    atIndex:1];
            [enc setBuffer:ext->buf_ssm_a                     offset:0                    atIndex:2];
            [enc setBuffer:ext->buf_ssm_b                     offset:0                    atIndex:3];
            [enc setBuffer:sl->a_bias                         offset:(NSUInteger)sl->off_a_bias atIndex:4];
            [enc setBuffer:sl->norm_w                         offset:(NSUInteger)sl->off_norm_w atIndex:5];
            [enc setBuffer:ext->buf_ssm_o                     offset:0                    atIndex:6];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:7];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:8];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:9];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:10];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:11];
            [enc setBytes:&spl length:sizeof(spl) atIndex:12];
            [enc setBuffer:(sl->a_scale ? sl->a_scale : mc->dummy_bias) offset:(sl->a_scale ? (NSUInteger)sl->off_a_scale : 0u) atIndex:13];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:14];
            [enc dispatchThreadgroups:MTLSizeMake(n_h, e->n_chains, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        } else {
            [enc setComputePipelineState:(use_d128_reg ? ext->pso_ssm_deltanet_chain_d128 : ext->pso_ssm_deltanet_chain)];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:0];
            [enc setBuffer:ext->buf_ssm_z                     offset:0                    atIndex:1];
            [enc setBuffer:ext->buf_ssm_a                     offset:0                    atIndex:2];
            [enc setBuffer:ext->buf_ssm_b                     offset:0                    atIndex:3];
            [enc setBuffer:sl->a_bias                         offset:(NSUInteger)sl->off_a_bias atIndex:4];
            [enc setBuffer:sl->norm_w                         offset:(NSUInteger)sl->off_norm_w atIndex:5];
            [enc setBuffer:ext->buf_ssm_o                     offset:0                    atIndex:6];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:7];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:8];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:9];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:10];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:11];
            [enc setBuffer:ext->buf_ssm_S_spill               offset:0                    atIndex:12];
            [enc setBuffer:ext->buf_ssm_raw_o_spill           offset:0                    atIndex:13];
            [enc setBytes:&spl length:sizeof(spl) atIndex:14];
            [enc setBuffer:e->spec_ring_buf                   offset:ring_layer_off       atIndex:15];
            [enc setBuffer:(sl->a_scale ? sl->a_scale : mc->dummy_bias) offset:(sl->a_scale ? (NSUInteger)sl->off_a_scale : 0u) atIndex:16];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:17];
            uint32_t dn_tg = use_d128_reg ? 256u : ((d_v <= 32u) ? 32u : ((d_v <= 64u) ? 64u : ((d_v <= 128u) ? 128u : 256u)));
            [enc dispatchThreadgroups:MTLSizeMake(n_h, e->n_chains, 1)
                threadsPerThreadgroup:MTLSizeMake(dn_tg, 1, 1)];
        }
        }

        if (!e->compute_logits && !(e->bc && (e->bc->layer_slice_flags & KONT_SLICE_EXIT_SAVE_X)) && is_final_exec) return;

        id<MTLBuffer> o_primal = ext->buf_ssm_o, o_wo = ext->buf_ssm_o;
        id<MTLBuffer> buf_rot_qd = kont_metal_looped_buf(mc, 6);
        if (m->hadamard_gdn_v_grouped && buf_rot_qd) {
            id<MTLBuffer> g_out = (lora_mode >= 0) ? ext->buf_ssm_z : nil;
            if (e->use_fwht && m->hadamard_signs_qdim &&
                kont_metal_looped_encode_gdn_v_perm_fwht(mc, enc, ext->buf_ssm_o, g_out, buf_rot_qd,
                                                         B, n_k, n_h, d_v, m->hadamard_block)) {
                o_primal = g_out ? g_out : ext->buf_ssm_o;
                o_wo = buf_rot_qd;
            } else {
                kont_metal_looped_encode_gdn_v_perm(mc, enc, ext->buf_ssm_o, buf_rot_qd, B, n_k, n_h, d_v);
                o_primal = buf_rot_qd;
                if (e->use_fwht && m->hadamard_signs_qdim) {
                    kont_metal_looped_encode_fwht_kind(mc, enc, 1, o_primal, ext->buf_ssm_o, B, D_v, m->hadamard_block, 0u);
                    o_wo = ext->buf_ssm_o;
                } else {
                    o_wo = o_primal;
                }
            }
        } else if (e->use_fwht && m->hadamard_signs_qdim && buf_rot_qd) {
            kont_metal_looped_encode_fwht_kind(mc, enc, 1, ext->buf_ssm_o, buf_rot_qd, B, D_v, m->hadamard_block, 0u);
            o_wo = buf_rot_qd;
        }
        encode_hybrid_gemm(e, o_wo, bl->wo, bl->wo_off, mc->buf_XB2, bl->wo_dt, bl->wo_scale_off, B, H, D_v);
        if (lora_mode >= 0) {
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 3, o_primal, mc->buf_XB2, B);
        }
    } else {
        id<MTLBuffer> buf_q_full = kont_metal_looped_buf(mc, 4);
        id<MTLBuffer> buf_q_gate = kont_metal_looped_buf(mc, 5);
        const int gqa_ptq1_pf = (kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, e->deterministic_gemm) && B >= 2u && bl->wq_dt == KONT_DTYPE_PTQ1_0);
        const int gqa_q2t = (bl->wq_dt == KONT_DTYPE_PTQ1_0 &&
                             (kont_metal_q2t_lookup_off(mc, bl->wq, bl->wq_off, m->has_attn_q_gate ? (2u * q_dim) : q_dim, H, NULL) != nil ||
                              e->deterministic_gemm ||
                              (B == 1u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, e->deterministic_gemm))));
        if (m->has_attn_q_gate && buf_q_full && buf_q_gate) {
            id<MTLBuffer> ws3[3] = { bl->wq, bl->wk, bl->wv };
            uint64_t      wo3[3] = { bl->wq_off, bl->wk_off, bl->wv_off };
            id<MTLBuffer> cs3[3] = { buf_q_full, mc->buf_K, mc->buf_V };
            kont_dtype_t dts3[3] = { bl->wq_dt, bl->wk_dt, bl->wv_dt };
            uint64_t     sos3[3] = { bl->wq_scale_off, bl->wk_scale_off, bl->wv_scale_off };
            uint32_t     ns3[3]  = { 2u * q_dim, KV, KV };
            if (!gqa_ptq1_pf && gqa_q2t &&
                kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_att, 3u, ws3, wo3, cs3, dts3, ns3, B, H, e->deterministic_gemm)) {
                /* B=1 Q2T / FastCommodity PTQ1_0 Fused Q_gate+K+V */
            } else if (gqa_ptq1_pf || gqa_q2t || bl->wq_dt == KONT_DTYPE_PTQ1_0 ||
                !kont_metal_encode_ext_fused_multi_proj_off(rt, enc, x_att, 3u, ws3, wo3, cs3, dts3, sos3, ns3, B, H)) {
                int f16_att = (gqa_ptq1_pf && !(B >= 5u && B <= 64u && kont_metal_q2t_lookup_off(mc, bl->wq, bl->wq_off, 2u * q_dim, H, NULL) == nil)) ? encode_hybrid_f32_to_f16(e, x_att, B, H) : 0;
                if (!gqa_ptq1_pf || f16_att != 0 || bl->wk_dt != KONT_DTYPE_PTQ1_0 || bl->wv_dt != KONT_DTYPE_PTQ1_0 ||
                    !kont_metal_ptq1_x3_encode_multi3_off(rt, mc, enc, x_att, 3u, ws3, wo3, cs3, ns3, B, H, e->deterministic_gemm)) {
                    encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wq, bl->wq_off, buf_q_full, bl->wq_dt, bl->wq_scale_off, B, 2u * q_dim, H);
                    encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wk, bl->wk_off, mc->buf_K,  bl->wk_dt, bl->wk_scale_off, B, KV, H);
                    encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wv, bl->wv_off, mc->buf_V,  bl->wv_dt, bl->wv_scale_off, B, KV, H);
                }
            }
            if (lora_mode >= 0) {
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 4, mc->buf_XB, buf_q_full, B);
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 5, mc->buf_XB, mc->buf_K,  B);
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 6, mc->buf_XB, mc->buf_V,  B);
            }
            kont_metal_looped_encode_split_qg(mc, enc, buf_q_full, mc->buf_Q, buf_q_gate, B, m->n_heads, m->head_dim);
        } else {
            id<MTLBuffer> ws3[3] = { bl->wq, bl->wk, bl->wv };
            uint64_t      wo3[3] = { bl->wq_off, bl->wk_off, bl->wv_off };
            id<MTLBuffer> cs3[3] = { mc->buf_Q, mc->buf_K, mc->buf_V };
            kont_dtype_t dts3[3] = { bl->wq_dt, bl->wk_dt, bl->wv_dt };
            uint32_t      ns3[3] = { q_dim, KV, KV };
            if (!gqa_ptq1_pf && gqa_q2t &&
                kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, x_att, 3u, ws3, wo3, cs3, dts3, ns3, B, H, e->deterministic_gemm)) {
                /* B=1 Q2T / FastCommodity PTQ1_0 Fused QKV */
            } else if (!gqa_ptq1_pf && !gqa_q2t && bl->wq_off == 0ULL && bl->wk_off == 0ULL && bl->wv_off == 0ULL &&
                bl->wq_dt != KONT_DTYPE_PTQ1_0 && q_dim == H && bl->wq_dt == bl->wk_dt && bl->wk_dt == bl->wv_dt &&
                kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_FUSED_MULTI, (uint16_t)KONT_KDTYPE_ANY,
                    e->deterministic_gemm ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST,
                    B, q_dim, e->deterministic_gemm ? 1u : 0u,
                    (B <= 48u) ? (uint32_t)KONT_KSLOT_M_FUSED_QKV_EXT : 0u) == (uint32_t)KONT_KSLOT_M_FUSED_QKV_EXT &&
                kont_metal_encode_fused_qkv_ex(rt, enc, x_att, bl->wq, bl->wk, bl->wv,
                                               mc->buf_Q, mc->buf_K, mc->buf_V,
                                               bl->wq_dt, bl->wq_scale_off,
                                               bl->wk_dt, bl->wk_scale_off,
                                               bl->wv_dt, bl->wv_scale_off,
                                               B, H, KV)) {
                /* 0-ULP single-pass fused QKV */
            } else {
                int f16_att = gqa_ptq1_pf ? encode_hybrid_f32_to_f16(e, x_att, B, H) : 0;
                encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wq, bl->wq_off, mc->buf_Q, bl->wq_dt, bl->wq_scale_off, B, q_dim, H);
                encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wk, bl->wk_off, mc->buf_K, bl->wk_dt, bl->wk_scale_off, B, KV,    H);
                encode_hybrid_gemm_f16a(e, x_att, f16_att, bl->wv, bl->wv_off, mc->buf_V, bl->wv_dt, bl->wv_scale_off, B, KV,    H);
            }
            if (lora_mode >= 0) {
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 4, mc->buf_XB, mc->buf_Q, B);
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 5, mc->buf_XB, mc->buf_K, B);
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 6, mc->buf_XB, mc->buf_V, B);
            }
        }

        if (m->has_qk_norm && bl->q_norm && bl->k_norm) {
            kont_metal_encode_head_rmsnorm_off(rt, enc, mc->buf_Q, bl->q_norm, bl->q_norm_off, B, m->n_heads, m->head_dim, m->rms_eps);
            kont_metal_encode_head_rmsnorm_off(rt, enc, mc->buf_K, bl->k_norm, bl->k_norm_off, B, m->n_kv_heads, m->head_dim, m->rms_eps);
        }

        if (e->bc && e->bc->spec_tree_active) {
            kont_metal_encode_gqa_tree_layer(e, bl, cache_slot, layer_off, q_dim);
        } else {
            host_rope_params_t rp = {
                B, q_dim, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                0u, m->tokens_per_block, e->kv_stride_elems, mc->max_blocks_per_seq,
                m->has_qkv_bias, m->rope_neox, m->rope_theta, m->rope_dim, 0u, 0u, 0.0f, 0u
            };
            kont_metal_encode_rope_scatter_at(rt, mc, e->slot, enc, bl, &rp, layer_off, q_dim, e->use_f16_kv, e->use_q8_kv);
            if (!e->compute_logits && !(e->bc && (e->bc->layer_slice_flags & KONT_SLICE_EXIT_SAVE_X)) && is_final_exec) return;
            kont_metal_encode_gqa_attention_at(rt, mc, e->slot, enc, &rp, layer_off,
                                               e->use_f16_kv, e->use_q8_kv, e->use_lineage_gqa, e->lin_plan);
        }

        id<MTLBuffer> o_in = mc->buf_XB;
        id<MTLBuffer> buf_rot_qd = kont_metal_looped_buf(mc, 6);
        if (m->has_attn_q_gate && buf_q_gate && e->use_fwht && m->hadamard_signs_qdim && buf_rot_qd &&
            kont_metal_looped_encode_sigmoid_gate_fwht(mc, enc, mc->buf_XB, buf_q_gate, buf_rot_qd,
                                                       B, q_dim, m->hadamard_block, (lora_mode >= 0) ? 1u : 0u)) {
            o_in = buf_rot_qd;
        } else {
            if (m->has_attn_q_gate && buf_q_gate) {
                kont_metal_looped_encode_sigmoid_gate(mc, enc, mc->buf_XB, buf_q_gate, B * q_dim);
            }
            if (e->use_fwht && m->hadamard_signs_qdim && buf_rot_qd) {
                kont_metal_looped_encode_fwht_kind(mc, enc, 1, mc->buf_XB, buf_rot_qd, B, q_dim, m->hadamard_block, 0u);
                o_in = buf_rot_qd;
            }
        }
        encode_hybrid_gemm(e, o_in, bl->wo, bl->wo_off, mc->buf_XB2, bl->wo_dt, bl->wo_scale_off, B, H, q_dim);
        if (lora_mode >= 0) {
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 7, mc->buf_XB, mc->buf_XB2, B);
        }
    }

    id<MTLBuffer> x_ffn = mc->buf_XB;
    if (e->use_fused_rms_fwht &&
        kont_metal_looped_encode_residual_rmsnorm_fwht_off(mc, enc, mc->buf_X, mc->buf_XB2, bl->rms_ffn, bl->rms_ffn_off,
                                                           mc->buf_XB, e->buf_x_rot, B, H, m->rms_eps, m->hadamard_block)) {
        x_ffn = e->buf_x_rot;
    } else {
        kont_metal_encode_residual_rmsnorm_enc(rt, enc, mc->buf_X, mc->buf_XB2, bl->rms_ffn, bl->rms_ffn_off, mc->buf_XB, B, H, m->rms_eps);
        if (e->use_fwht && e->buf_x_rot) {
            kont_metal_looped_encode_fwht(mc, enc, mc->buf_XB, e->buf_x_rot, B, H, m->hadamard_block, 0u);
            x_ffn = e->buf_x_rot;
        }
    }

    if (m->n_routed_experts > 0u && mc->mla_moe_ext) {
        if (e->use_fwht && e->buf_x_rot) {
            kont_metal_looped_encode_copy(mc, enc, e->buf_x_rot, mc->buf_XB, B * H);
        }
        kont_metal_encode_moe_ffn_layer_fused_rms(rt, mc, enc, phys_l, B, next_rms_or_nil, next_rms_off);
    } else {
        int has_up_lora = (lora_mode >= 0) ? kont_metal_looped_has_mlp_up_lora(mc, lora_mode, lora_idx) : 0;
        const int ffn_ptq1_pf = (kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, e->deterministic_gemm) && B >= 2u && bl->w_gate_dt == KONT_DTYPE_PTQ1_0);
        const int ffn_q2t = (bl->w_gate_dt == KONT_DTYPE_PTQ1_0 && bl->w_up_dt == KONT_DTYPE_PTQ1_0 &&
                             (kont_metal_q2t_lookup_off(mc, bl->w_gate, bl->w_gate_off, F, H, NULL) != nil ||
                              e->deterministic_gemm ||
                              kont_dag_metal_fast_b1_allowed(&mc->active_dag, e->deterministic_gemm) ||
                              kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, e->deterministic_gemm)));
        const uint32_t swiglu_def = (!ffn_ptq1_pf || (B <= 256u))
            ? (uint32_t)KONT_KSLOT_M_Q2T_SWIGLU_BM8 : 0u;
        const uint32_t swiglu_sel = kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_FUSED_SWIGLU, (uint16_t)KONT_KDTYPE_PTQ1,
            e->deterministic_gemm ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST, B, F, e->deterministic_gemm ? 1u : 0u, swiglu_def);
        if (!has_up_lora && (swiglu_sel != 0u) && ffn_q2t &&
            kont_metal_q2t_encode_fused_swiglu_off(rt, mc, enc, x_ffn, bl->w_gate, bl->w_gate_off,
                                                   bl->w_up, bl->w_up_off, mc->buf_HB, B, F, H, e->deterministic_gemm)) {
            /* 0-ULP Q2T / Raw PTQ1_0 Fused Gate+Up+SwiGLU */
        } else if (has_up_lora && (swiglu_sel != 0u) &&
                   bl->w_gate_dt == KONT_DTYPE_PTQ1_0 && bl->w_up_dt == KONT_DTYPE_PTQ1_0 && (H & 127u) == 0u &&
                   kont_metal_q2t_lookup_off(mc, bl->w_gate, bl->w_gate_off, F, H, NULL) == nil &&
                   kont_metal_q2t_lookup_off(mc, bl->w_up,   bl->w_up_off,   F, H, NULL) == nil &&
                   kont_metal_looped_encode_lora_write(mc, enc, lora_mode, lora_idx, lora_p_idx, 8, mc->buf_XB, mc->buf_HB2, B)) {
            /* Stage XVI / XVII-2 / XX: Fused Raw PTQ1_0 Gate+Up+SwiGLU with up-LoRA cut. */
            if (!kont_metal_ptq1_x3_encode_fused_swiglu_upbias_off(rt, mc, enc, x_ffn, bl->w_gate, bl->w_gate_off,
                                                                   bl->w_up, bl->w_up_off, mc->buf_HB, mc->buf_HB2, B, F, H, e->deterministic_gemm)) {
                int f16_ffn = ffn_ptq1_pf ? encode_hybrid_f32_to_f16(e, x_ffn, B, H) : 0;
                encode_hybrid_gemm_f16a(e, x_ffn, f16_ffn, bl->w_gate, bl->w_gate_off, mc->buf_HB,  bl->w_gate_dt, bl->w_gate_scale_off, B, F, H);
                encode_hybrid_gemm_f16a(e, x_ffn, f16_ffn, bl->w_up,   bl->w_up_off,   mc->buf_HB2, bl->w_up_dt,   bl->w_up_scale_off,   B, F, H);
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 8, mc->buf_XB, mc->buf_HB2, B);
                kont_metal_encode_elemwise_buf2(enc, rt->pso_swiglu, mc->buf_HB, mc->buf_HB2, B * F);
            }
        } else if (!has_up_lora && !ffn_ptq1_pf && !ffn_q2t && bl->w_gate_off == 0ULL && bl->w_up_off == 0ULL &&
            bl->w_gate_dt != KONT_DTYPE_PTQ1_0 && bl->w_gate_dt == bl->w_up_dt &&
            kont_metal_encode_fused_gate_up_swiglu_ex(rt, enc, x_ffn, bl->w_gate, bl->w_up, mc->buf_HB,
                                                      bl->w_gate_dt, bl->w_gate_scale_off, bl->w_up_dt, bl->w_up_scale_off, B, F, H)) {
            /* P3 & ADR-0035 0-ULP Fused Gate+Up+SwiGLU */
        } else {
            int f16_ffn = ffn_ptq1_pf ? encode_hybrid_f32_to_f16(e, x_ffn, B, H) : 0;
            encode_hybrid_gemm_f16a(e, x_ffn, f16_ffn, bl->w_gate, bl->w_gate_off, mc->buf_HB,  bl->w_gate_dt, bl->w_gate_scale_off, B, F, H);
            encode_hybrid_gemm_f16a(e, x_ffn, f16_ffn, bl->w_up,   bl->w_up_off,   mc->buf_HB2, bl->w_up_dt,   bl->w_up_scale_off,   B, F, H);
            if (has_up_lora) {
                kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 8, mc->buf_XB, mc->buf_HB2, B);
            }
            kont_metal_encode_elemwise_buf2(enc, rt->pso_swiglu, mc->buf_HB, mc->buf_HB2, B * F);
        }
        id<MTLBuffer> d_in = mc->buf_HB;
        id<MTLBuffer> buf_rot_ffn = kont_metal_looped_buf(mc, 7);
        if (e->use_fwht && m->hadamard_signs_ffn && buf_rot_ffn) {
            kont_metal_looped_encode_fwht_kind(mc, enc, 2, mc->buf_HB, buf_rot_ffn, B, F, m->hadamard_block, 0u);
            d_in = buf_rot_ffn;
        }
        encode_hybrid_gemm(e, d_in, bl->w_down, bl->w_down_off, mc->buf_XB2, bl->w_down_dt, bl->w_down_scale_off, B, H, F);
        if (lora_mode >= 0) {
            kont_metal_looped_encode_lora_add(mc, enc, lora_mode, lora_idx, lora_p_idx, 9, mc->buf_HB, mc->buf_XB2, B);
        }
        if (next_rms_or_nil) {
            id<MTLBuffer> out_unrot = (is_final_exec && e->compute_logits) ? e->buf_x_rot : mc->buf_XB;
            id<MTLBuffer> out_rot   = (is_final_exec && e->compute_logits) ? mc->buf_XB   : e->buf_x_rot;
            if (!e->use_fused_rms_fwht ||
                !kont_metal_looped_encode_residual_rmsnorm_fwht_off(mc, enc, mc->buf_X, mc->buf_XB2, next_rms_or_nil, next_rms_off,
                                                                    out_unrot, out_rot, B, H, m->rms_eps, m->hadamard_block)) {
                kont_metal_encode_residual_rmsnorm_enc(rt, enc, mc->buf_X, mc->buf_XB2, next_rms_or_nil, next_rms_off, mc->buf_XB, B, H, m->rms_eps);
            }
        } else {
            kont_metal_encode_elemwise_buf2(enc, rt->pso_residual_add, mc->buf_X, mc->buf_XB2, B * H);
        }
    }
}

typedef struct {
    const metal_hybrid_layer_env_t *env;
    const kont_plan_program_t      *plan_bc;
    kont_slice_plan_t               sp;
    uint32_t last_ran_layer;
    int      ran_any;
} metal_hybrid_vm_ctx_t;

static int32_t metal_hybrid_vm_exec_op(void *vptr, uint32_t l, const kont_plan_op_t *op, int32_t gop, int32_t is_last_layer) {
    (void)is_last_layer;
    metal_hybrid_vm_ctx_t *hc = (metal_hybrid_vm_ctx_t *)vptr;
    const kont_metal_ctx_t *mc = hc->env->mc;
    if (op && op->opcode == (uint16_t)KONT_PLAN_OP_SET_INTERACT_DECIDE && mc->idwr_ext)
        return kont_metal_idwr_vm_dispatch(mc->idwr_ext, (__bridge void *)hc->env->enc, (__bridge void *)mc->buf_X, l, op);
    const kont_model_t *m = mc->model;
    const int is_ssm = (m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
    if (op && hc->plan_bc && hc->plan_bc->unrolled_layers) {
        if (op->opcode == (uint16_t)KONT_PLAN_OP_SSM_DELTANET && !is_ssm) return KONT_PLAN_VM_ERR;
        if ((op->opcode == (uint16_t)KONT_PLAN_OP_QKV_PROJ || op->opcode == (uint16_t)KONT_PLAN_OP_GQA_ATTN) && is_ssm) return KONT_PLAN_VM_ERR;
    }
    if ((gop == KONT_GRAPH_OP_SSM_DELTANET || gop == KONT_GRAPH_OP_QKV_PROJ ||
         gop == KONT_GRAPH_OP_GQA_ATTN) && (!hc->ran_any || hc->last_ran_layer != l)) {
        hc->ran_any = 1; hc->last_ran_layer = l;
        id<MTLBuffer> next_rms = (l + 1u < hc->sp.le) ? mc->layers[l + 1u].rms_att : ((hc->sp.exit_logits && hc->env->compute_logits) ? mc->rms_final : nil);
        uint64_t next_off = (l + 1u < hc->sp.le) ? mc->layers[l + 1u].rms_att_off : ((hc->sp.exit_logits && hc->env->compute_logits) ? mc->rms_final_off : 0ULL);
        encode_hybrid_layer_metal(hc->env, l, l, -1, 0u, -1, (l > hc->sp.ls), next_rms, next_off, (l + 1u == m->n_layers));
    }
    return KONT_PLAN_VM_CONT;
}

typedef struct {
    const metal_hybrid_layer_env_t *env;
    const kont_plan_program_t      *plan_bc;
    uint32_t                        bh_len;
    uint32_t                        last_cache_slot;
    int                             ran_any;
} metal_hybrid_loop_vm_ctx_t;

static int32_t metal_hybrid_loop_vm_exec_op(void *vptr, const kont_plan_loop_step_t *step,
                                            const kont_plan_op_t *op, int32_t gop) {
    metal_hybrid_loop_vm_ctx_t *hc = (metal_hybrid_loop_vm_ctx_t *)vptr;
    const metal_hybrid_layer_env_t *e = hc->env;
    kont_metal_ctx_t *mc = e->mc;
    const kont_model_t *m = mc->model;
    const struct kont_looped_adapter *ad = m->loop_adapter;
    if (!step && op) {
        id<MTLBuffer> buf_anchor = kont_metal_looped_buf(mc, 0);
        id<MTLBuffer> buf_m_prev = kont_metal_looped_buf(mc, 1);
        id<MTLBuffer> buf_s_ref  = kont_metal_looped_buf(mc, 2);
        switch (op->opcode) {
            case KONT_PLAN_OP_LOOP_ANCHOR_SAVE:
                if (op->param0 == 0u)      kont_metal_looped_encode_copy(mc, e->enc, mc->buf_X, buf_anchor, hc->bh_len);
                else if (op->param0 == 1u) kont_metal_looped_encode_copy(mc, e->enc, mc->buf_X, buf_m_prev, hc->bh_len);
                else                       kont_metal_looped_encode_copy(mc, e->enc, buf_m_prev, buf_s_ref, hc->bh_len);
                return KONT_PLAN_VM_CONT;
            case KONT_PLAN_OP_LOOP_WORKSPACE_ENTER:
                kont_metal_looped_encode_workspace_entry(mc, e->enc, op->param0, e->B, m->hidden_dim);
                return KONT_PLAN_VM_CONT;
            case KONT_PLAN_OP_LOOP_CROSS_PASS_MIX:
                kont_metal_looped_encode_cross_mixer(mc, e->enc, op->param0, op->param1, e->B, m->hidden_dim);
                return KONT_PLAN_VM_CONT;
            case KONT_PLAN_OP_LOOP_CD_HIDDEN:
                kont_metal_looped_encode_cd_hidden(mc, e->enc, e->B, m->hidden_dim, ad->loop_cd_omega, ad->loop_cd_rms_match);
                return KONT_PLAN_VM_CONT;
            default:
                return KONT_PLAN_VM_ERR;
        }
    }
    if (!step) return KONT_PLAN_VM_ERR;
    const uint32_t l = step->phys_layer;
    const int is_ssm = (m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
    if (op && hc->plan_bc && hc->plan_bc->unrolled_layers) {
        if (op->opcode == (uint16_t)KONT_PLAN_OP_SSM_DELTANET && !is_ssm) return KONT_PLAN_VM_ERR;
        if ((op->opcode == (uint16_t)KONT_PLAN_OP_QKV_PROJ || op->opcode == (uint16_t)KONT_PLAN_OP_GQA_ATTN) && is_ssm) return KONT_PLAN_VM_ERR;
    }
    if ((gop == KONT_GRAPH_OP_SSM_DELTANET || gop == KONT_GRAPH_OP_QKV_PROJ ||
         gop == KONT_GRAPH_OP_GQA_ATTN) && (!hc->ran_any || hc->last_cache_slot != step->cache_slot)) {
        hc->ran_any = 1;
        hc->last_cache_slot = step->cache_slot;
        id<MTLBuffer> next_rms = step->has_next_rms ? mc->layers[step->next_rms_layer].rms_att : nil;
        uint64_t next_off = step->has_next_rms ? mc->layers[step->next_rms_layer].rms_att_off : 0ULL;
        encode_hybrid_layer_metal(e, l, step->cache_slot, step->lora_mode, step->lora_idx,
                                  step->lora_pass_idx, step->fused_rms_prev, next_rms, next_off, step->is_final_exec);
    }
    return KONT_PLAN_VM_CONT;
}

int kont_metal_encode_hybrid_ssm_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                        kont_batch_ctx_t *bc, const kont_plan_program_t *plan_bc,
                                        kont_metal_cmd_slot_t *slot, uint32_t slot_id,
                                        id<MTLComputeCommandEncoder> enc, uint32_t B,
                                        int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)mc->hybrid_ssm_ext;
    const kont_model_t *m = mc->model;
    if (!ext || !m || !m->layer_kinds || !m->layer_slab_offsets) return 0;
    if (m->ssm_state_mode > 0u && deterministic_gemm != 0) return 0; /* Audit0ULP custody guard */
    if (m->ssm_decoupled_pool) {
        if (!mc->arena->ssm_pool || !m->ssm_slot_offsets || !slot->buf_ssm_slots) return 0;
        int32_t *ssm_slots = (int32_t *)slot->buf_ssm_slots.contents;
        for (uint32_t b = 0u; b < B; ++b) {
            int32_t sid = bc->seqs[b]->ssm_slot_id;
            if (sid < 0) return 0;
            ssm_slots[b] = sid;
        }
        if (!kont_metal_ssm_pool_sync(rt->device, mc, ssm_slots, B)) return 0;
    }
    if (m->loop_adapter && mc->looped_ext) kont_metal_looped_sync_epoch(mc, m);
    if (m->weight_mem_mode != 1u && m->weight_mem_mode != 3u) kont_metal_q2t_ensure_repacked(rt, mc);
    uint32_t *chain_offsets = (uint32_t *)ext->buf_chain_offsets[slot_id].contents;
    uint32_t *chain_rows    = (uint32_t *)ext->buf_chain_rows[slot_id].contents;
    uint32_t  n_chains      = bc->spec_tree_active ? 1u : kont_hybrid_build_causal_chains(bc, chain_offsets, chain_rows);
    if (bc->fork_star_active) kont_metal_fill_fork_star_chains(bc, B, chain_offsets, chain_rows);
    if (n_chains == 0u) return 0;
    const uint32_t *pos_host = (const uint32_t *)slot->buf_positions.contents;
    uint32_t max_chain_len = 0u; int all_chains_contiguous = bc->spec_tree_active ? 0 : 1;
    if (!bc->spec_tree_active) {
        for (uint32_t g = 0u; g < n_chains; ++g) {
            uint32_t cs = chain_offsets[g], ce = chain_offsets[g + 1u];
            if (ce - cs > max_chain_len) max_chain_len = ce - cs;
            for (uint32_t k = cs + 1u; k < ce; ++k)
                if (pos_host[chain_rows[k]] != pos_host[chain_rows[k - 1u]] + 1u) { all_chains_contiguous = 0; break; }
        }
    }
    const uint32_t H = m->hidden_dim, KV = m->kv_dim, n_h = m->ssm_n_heads, n_k = kont_model_ssm_n_k_heads(m);
    const uint32_t d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim, d_c = m->ssm_conv_kernel;
    const uint32_t D_k = n_k * d_k, D_v = n_h * d_v, D_qkv = 2u * D_k + D_v;
    const uint32_t conv_elems = (d_c - 1u) * D_qkv, state_elems = n_h * d_k * d_v, kv_dt = kont_model_kv_dtype(m);
    const int use_q8_kv = (kv_dt == (uint32_t)KONT_DTYPE_Q8_0), use_f16_kv = (kv_dt == (uint32_t)KONT_DTYPE_F16);
    const uint32_t kv_stride_elems = use_q8_kv ? mc->arena->bytes_per_block
        : (mc->arena->bytes_per_block / (uint32_t)(use_f16_kv ? sizeof(uint16_t) : sizeof(float)));
    const uint32_t ssm_stride_bytes = m->ssm_decoupled_pool ? mc->arena->ssm_pool->bytes_per_block : mc->arena->bytes_per_block;
    const uint32_t ssm_stride_f32 = ssm_stride_bytes / (uint32_t)sizeof(float);
    const size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m), ring_row_b = (size_t)m->ssm_n_layers * ssm_layer_b;
    const uint32_t ring_row_f32 = (uint32_t)(ring_row_b / sizeof(float));
    uint32_t ring_capture = kont_ssm_resolve_ring_capture(bc, m, chain_offsets, n_chains, B, ring_row_b, NULL);
    id<MTLBuffer> spec_ring_buf = mc->dummy_bias;
    bc->spec_ssm_seq_mutated = bc->spec_tree_active ? 0u : 1u;
    if (ring_capture) {
        if (ext->cached_spec_ring_ptr != bc->spec_ssm_ring ||
            ext->cached_spec_ring_bytes != bc->spec_ssm_ring_cap_bytes || !ext->buf_spec_ring) {
            ext->buf_spec_ring = [rt->device newBufferWithBytesNoCopy:bc->spec_ssm_ring length:bc->spec_ssm_ring_cap_bytes
                                                             options:MTLResourceStorageModeShared deallocator:nil];
            if (!ext->buf_spec_ring) return 0;
            ext->cached_spec_ring_ptr = bc->spec_ssm_ring; ext->cached_spec_ring_bytes = bc->spec_ssm_ring_cap_bytes;
        }
        spec_ring_buf = ext->buf_spec_ring;
    }

    host_ssm_layer_params_t sp = {
        B, n_chains, n_h, d_k, d_v, d_c, D_k, D_v, D_qkv, m->tokens_per_block, mc->max_blocks_per_seq,
        ssm_stride_f32, conv_elems, state_elems, m->rms_eps, ring_capture, ring_row_f32, n_k,
        m->ssm_q_scale_inv_sqrt, 0u, 0u,
        (bc && bc->ephemeral_ro_ssm && m->ssm_decoupled_pool) ? 2u : (uint32_t)m->ssm_decoupled_pool
    };
    const uint32_t n_gqa_layers = m->attn_n_layers, kv_mul_check = (m->n_kv_heads > 0u) ? (m->n_heads / m->n_kv_heads) : 0u;
    const int allow_hybrid_lineage = ((mc->active_dag.flags & KONT_DAG_METAL_HYBRID_LINEAGE) != 0u);
    kont_lineage_plan_t lin_plan; memset(&lin_plan, 0, sizeof(lin_plan));
    const int use_lineage_gqa =
        (allow_hybrid_lineage && n_gqa_layers > 0u &&
         (use_f16_kv || use_q8_kv || m->head_dim == 256u) &&
         (m->head_dim == 256u ? (m->tokens_per_block >= 16u && (m->tokens_per_block & 15u) == 0u)
                              : (m->tokens_per_block == 16u)) &&
         kv_mul_check > 0u && kv_mul_check <= 8u &&
         (m->head_dim == 256u || m->head_dim == 128u || m->head_dim == 64u) &&
         (B >= 4u || (m->head_dim == 128u && B >= 3u)) &&
         slot->buf_lineage_rows && slot->buf_row_shared_blks &&
         kont_metal_build_lineage_plan(bc, m->tokens_per_block, m->head_dim,
                                       (uint32_t *)slot->buf_lineage_rows.contents,
                                       (uint32_t *)slot->buf_row_shared_blks.contents, &lin_plan) &&
         (m->head_dim == 256u || (m->head_dim == 128u && B >= 4u) || B >= 5u || lin_plan.total_slabs_saved >= 48u));
    if (use_lineage_gqa) {
        uint64_t per_layer_kv_bytes = (uint64_t)m->tokens_per_block * (uint64_t)kont_kv_slot_bytes(KV, kv_dt);
        mc->lineage_gqa_batches += 1ULL;
        mc->lineage_shared_slabs_saved += lin_plan.total_slabs_saved * (uint64_t)n_gqa_layers;
        mc->lineage_kv_bytes_saved += lin_plan.total_slabs_saved * (uint64_t)n_gqa_layers * per_layer_kv_bytes;
    }

    const int use_fwht = (m->hadamard_block > 0u && m->hadamard_signs != NULL && mc->looped_ext != NULL);
    id<MTLBuffer> buf_x_rot = use_fwht ? kont_metal_looped_buf(mc, 3) : nil;
    const int use_fused_rms_fwht = (use_fwht && buf_x_rot != nil && m->n_routed_experts == 0u &&
                                    m->hadamard_block <= 1024u &&
                                    (m->hadamard_block & (m->hadamard_block - 1u)) == 0u &&
                                    (H % m->hadamard_block) == 0u);
    id<MTLBuffer> spec_tree_kv_buf = nil;
    if (bc->spec_tree_active) {
        const int tree_kv_ok = (kv_dt == (uint32_t)KONT_DTYPE_F32 ||
                                kv_dt == (uint32_t)KONT_DTYPE_F16 ||
                                kv_dt == (uint32_t)KONT_DTYPE_Q8_0);
        if (!ring_capture || !tree_kv_ok ||
            (m->ssm_state_mode != 0u && !(m->ssm_state_mode <= 2u && m->ssm_head_k_dim == 128u && m->ssm_head_v_dim == 128u))) return 0;
        spec_tree_kv_buf = kont_metal_ensure_spec_tree_kv_buf(rt->device, ext, bc);
        if (!spec_tree_kv_buf) return 0;
    }
    const metal_hybrid_layer_env_t env = {
        rt, mc, ext, slot, enc, slot_id, B, compute_logits, n_chains,
        kv_stride_elems, use_q8_kv, use_f16_kv, use_lineage_gqa, &lin_plan,
        &sp, spec_ring_buf, spec_tree_kv_buf, ring_capture, ssm_layer_b, use_fwht, use_fused_rms_fwht,
        deterministic_gemm, buf_x_rot, max_chain_len, all_chains_contiguous, bc
    };

    if (!m->loop_adapter || !mc->looped_ext) {
        const kont_slice_plan_t slp = kont_resolve_slice_plan(bc, m->n_layers);
        metal_hybrid_vm_ctx_t hvm = { &env, plan_bc, slp, 0u, 0 };
        if (!kont_plan_vm_exec_spec_range(plan_bc, mc->spec.layer_ops, mc->spec.layer_op_count,
                                          slp.ls, slp.le, m->n_layers, deterministic_gemm ? 1u : 0u,
                                          metal_hybrid_vm_exec_op, &hvm, &mc->spec_op_dispatches,
                                          bc ? &bc->spec_op_dispatches : NULL)) return 0;
    } else {
        const struct kont_looped_adapter *ad = m->loop_adapter;
        const uint8_t lstage = bc ? bc->looped_stage_mode : 0u;
        const kont_slice_plan_t slp = (lstage == 0u)
            ? kont_resolve_slice_plan(bc, m->n_layers)
            : (kont_slice_plan_t){ 0u, m->n_layers, 0u, 0u, 0u, 1u, 0u };
        if (lstage == 2u && bc) bc->looped_prelude_skips += 1ULL;
        const kont_plan_loop_desc_t ldesc = {
            ad->core_start, ad->core_end, ad->active_passes, ad->max_passes, ad->coda_lora_layers,
            (ad->loop_cd_omega != 0.0f) ? 1u : 0u, ad->loop_cd_ref_first ? 1u : 0u, lstage, 0u
        };
        metal_hybrid_loop_vm_ctx_t lvm = { &env, plan_bc, B * H, 0u, 0 };
        if (!kont_plan_vm_exec_spec_looped_range(plan_bc, mc->spec.layer_ops, mc->spec.layer_op_count, &ldesc,
                                                 slp.ls, slp.le, m->n_layers, deterministic_gemm ? 1u : 0u,
                                                 metal_hybrid_loop_vm_exec_op, &lvm, &mc->spec_op_dispatches,
                                                 bc ? &bc->spec_op_dispatches : NULL)) return 0;
        if (lstage == 3u) return 1;

        if (compute_logits && slp.exit_logits) {
            if (!use_fused_rms_fwht ||
                !kont_metal_looped_encode_rmsnorm_fwht_off(mc, enc, mc->buf_X, mc->rms_final, mc->rms_final_off,
                                                           buf_x_rot, mc->buf_XB, B, H, m->rms_eps, m->hadamard_block)) {
                kont_metal_encode_rmsnorm_enc(rt, enc, mc->buf_X, mc->rms_final, mc->rms_final_off, mc->buf_XB, B, H, m->rms_eps);
            }
        }
    }

    if (compute_logits && use_fwht && !use_fused_rms_fwht) {
        kont_metal_looped_encode_fwht(mc, enc, mc->buf_XB, mc->buf_XB, B, H, m->hadamard_block, 0u);
    }

    return 1;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
