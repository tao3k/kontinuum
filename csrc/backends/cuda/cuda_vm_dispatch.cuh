/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Plan-VM Layer & Looped-Depth Op Dispatcher
 * (`csrc/backends/cuda/cuda_vm_dispatch.cuh`).
 *
 * Extracted from `cuda_exec.cuh` to keep every backend header modular and well
 * below the 1,000-line structural ceiling. Handles:
 *   - Hybrid Gated DeltaNet SSM (grouped `n_k_heads <= n_heads`, `q_scale_inv_sqrt`,
 *     softplus `ssm_a_scale`, decoupled O(1) SSM pool, speculative ring capture),
 *   - Output-gated GQA (`has_attn_q_gate`, `q_dim != H`, partial RoPE `rope_dim`),
 *   - MLA / DSA Sparse-MLA, Dense SwiGLU & Sparse MoE FFN,
 *   - 3-width PrismML Signed FWHT (`H`, `qdim`/`D_v`, `F`), `hadamard_skip_ssm_ab`,
 *     `hadamard_gdn_v_grouped`, and Looped-Depth `T=1..max_passes` Plan-VM ops.
 */

#ifndef KONT_CUDA_VM_DISPATCH_CUH
#define KONT_CUDA_VM_DISPATCH_CUH

typedef struct {
    kont_cuda_ctx_t         *cc;
    cudaStream_t             stream;
    const kont_model_t      *m;
    const kont_model_spec_t *mspec;
    kont_batch_ctx_t        *bc;
    kont_cuda_looped_ext_t  *lp_ext;
    uint32_t B, H, KV, F, slot_b, kv_dt, max_pos;
    int is_mla, is_ssm, use_lineage_mla, use_lineage_gqa, use_splitk_gqa, use_fwht;
    uint32_t lin_tg_rows, lin_n_groups;
    uint32_t n_ssm_chains;
    uint32_t ssm_ring_on;
    size_t ssm_layer_b, ssm_ring_row_stride_f32;
    int32_t deterministic_gemm, compute_logits;
    uint8_t lstage;
    uint32_t attn_ran_layer;
    int attn_ran_any;
    int unrolled_plan;
} cuda_vm_ctx_t;

static inline uint32_t cu_ssm_slot_for_cache_slot(const kont_model_t *m, uint32_t cache_slot) {
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    uint32_t cnt = 0u;
    for (uint32_t s = 0u; s < cache_slot; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) cnt++;
    }
    return cnt;
}

static int32_t cuda_vm_exec_layer_op(cuda_vm_ctx_t *vc, uint32_t l, uint32_t cache_slot,
                                     const kont_cuda_layer_lora_t *ll, int32_t lora_p_idx,
                                     const kont_plan_op_t *plan_op, int32_t gop,
                                     const float *next_rms, int need_entry_rms) {
    kont_cuda_ctx_t *cc = vc->cc;
    cudaStream_t stream = vc->stream;
    const kont_model_t *m = vc->m;
    const kont_layer_weights_t *lw = &m->layers[l];
    const uint32_t B = vc->B, H = vc->H, KV = vc->KV, F = vc->F;
    const int is_ssm_layer = (vc->is_ssm && m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
    kont_cuda_looped_ext_t *lp_ext = vc->lp_ext;

    if (plan_op && vc->unrolled_plan && vc->is_ssm) {
        if (plan_op->opcode == (uint16_t)KONT_PLAN_OP_SSM_DELTANET && !is_ssm_layer) return KONT_PLAN_VM_ERR;
        if ((plan_op->opcode == (uint16_t)KONT_PLAN_OP_QKV_PROJ || plan_op->opcode == (uint16_t)KONT_PLAN_OP_GQA_ATTN) && is_ssm_layer) return KONT_PLAN_VM_ERR;
    }
    if (gop < 0) return KONT_PLAN_VM_CONT;
    kont_graph_op_kind_t op = (kont_graph_op_kind_t)gop;

    if (op == KONT_GRAPH_OP_RMSNORM_ATT) {
        /* Hoisted or run on entry below when `!fused_rms_prev`. */
    } else if ((!vc->attn_ran_any || vc->attn_ran_layer != cache_slot) &&
               (op == KONT_GRAPH_OP_SSM_DELTANET ||
                op == KONT_GRAPH_OP_MLA_LATENT_PROJ ||
                op == KONT_GRAPH_OP_QKV_PROJ)) {
        vc->attn_ran_any = 1;
        vc->attn_ran_layer = cache_slot;
        if (need_entry_rms) {
            cu_launch_rmsnorm_0ulp(stream, cc->d_X, lw->rms_att, cc->d_XB, B, H, m->rms_eps);
        }
        const float *x_att = cc->d_XB;
        if (vc->use_fwht && lp_ext && lp_ext->d_hadamard_signs) {
            cu_launch_fwht_signed_0ulp(stream, cc->d_XB, lp_ext->d_hadamard_signs,
                                       lp_ext->d_x_rot, B, H, m->hadamard_block, 0u);
            x_att = lp_ext->d_x_rot;
        }
        if (is_ssm_layer) {
            const uint32_t n_h = m->ssm_n_heads, n_k = kont_model_ssm_n_k_heads(m);
            const uint32_t d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim;
            const uint32_t D_k = n_k * d_k, D_v = n_h * d_v, D_qkv = 2u * D_k + D_v;
            uint32_t dt_qkv, dt_z, dt_a, dt_b; uint64_t off_qkv, off_z, off_a, off_b;
            const uint8_t *w_qkv = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_qkv, lw->ssm_w_qkv, D_qkv, H, &dt_qkv, &off_qkv);
            const uint8_t *w_z   = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_z,   lw->ssm_w_z,   D_v,   H, &dt_z,   &off_z);
            const uint8_t *w_a   = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_a,   lw->ssm_w_a,   n_h,   H, &dt_a,   &off_a);
            const uint8_t *w_b   = cu_wt_ptr_and_meta(cc, &lw->wt_ssm_b,   lw->ssm_w_b,   n_h,   H, &dt_b,   &off_b);
            const uint8_t *ssm_Ws[4] = { w_qkv, w_z, w_a, w_b };
            float         *ssm_Cs[4] = { cc->d_ssm_qkv, cc->d_ssm_z, cc->d_ssm_a, cc->d_ssm_b };
            const uint32_t ssm_Ns[4] = { D_qkv, D_v, n_h, n_h };
            const uint32_t ssm_ds[4] = { dt_qkv, dt_z, dt_a, dt_b };
            const uint64_t ssm_os[4] = { off_qkv, off_z, off_a, off_b };
            if (m->hadamard_skip_ssm_ab && x_att != cc->d_XB) {
                cu_launch_multi_proj_9dt(stream, x_att,    2u, ssm_Ws,     ssm_Cs,     ssm_Ns,     ssm_ds,     ssm_os,     B, H);
                cu_launch_multi_proj_9dt(stream, cc->d_XB, 2u, ssm_Ws + 2, ssm_Cs + 2, ssm_Ns + 2, ssm_ds + 2, ssm_os + 2, B, H);
            } else {
                cu_launch_multi_proj_9dt(stream, x_att, 4u, ssm_Ws, ssm_Cs, ssm_Ns, ssm_ds, ssm_os, B, H);
            }
            if (ll && lp_ext) {
                cuda_looped_encode_lora_add(lp_ext, stream, &ll->ssm_qkv, lora_p_idx, cc->d_XB, cc->d_ssm_qkv, B);
                cuda_looped_encode_lora_add(lp_ext, stream, &ll->ssm_a,   lora_p_idx, cc->d_XB, cc->d_ssm_a,   B);
                cuda_looped_encode_lora_add(lp_ext, stream, &ll->ssm_b,   lora_p_idx, cc->d_XB, cc->d_ssm_b,   B);
            }
            const uint32_t ssm_slot = vc->ssm_ring_on ? cu_ssm_slot_for_cache_slot(m, cache_slot) : 0u;
            const uint32_t capture_this_ring = (vc->ssm_ring_on && ssm_slot < m->ssm_n_layers) ? vc->ssm_ring_on : 0u;
            float *ring_layer = capture_this_ring
                ? (float *)(cc->d_ssm_spec_ring + (size_t)ssm_slot * vc->ssm_layer_b) : NULL;
            const uint32_t ssm_state_mode = (m->ssm_state_mode > 0u)
                ? (uint32_t)m->ssm_state_mode
                : cu_kdt_select_ssm_state_mode(B, (uint32_t)((size_t)d_k * d_v), &cc->active_dag, vc->deterministic_gemm);
            uint8_t *ssm_slab = m->ssm_decoupled_pool ? cc->arena->ssm_pool->slab_mem : cc->arena->slab_mem;
            const uint32_t ssm_blk_b = m->ssm_decoupled_pool ? cc->arena->ssm_pool->bytes_per_block : cc->arena->bytes_per_block;
            const uint32_t ssm_layer_off = (uint32_t)(m->ssm_decoupled_pool ? m->ssm_slot_offsets[cache_slot] : m->layer_slab_offsets[cache_slot]);
            kont_cu_ssm_params_t sp = {
                vc->n_ssm_chains, n_h, d_k, d_v, m->ssm_conv_kernel, D_qkv,
                m->tokens_per_block, cc->max_blks, ssm_blk_b,
                ssm_layer_off, (uint32_t)capture_this_ring,
                (uint64_t)vc->ssm_ring_row_stride_f32, m->rms_eps, ssm_state_mode,
                n_k, m->ssm_q_scale_inv_sqrt, (uint32_t)m->ssm_decoupled_pool
            };
            cu_launch_ssm_layer_0ulp(stream, cc->d_ssm_qkv, lw->ssm_conv_w, cc->d_ssm_qkv_act,
                                     cc->d_ssm_z, cc->d_ssm_a, cc->d_ssm_b,
                                     lw->ssm_a_bias, lw->ssm_norm_w, cc->d_ssm_o,
                                     ssm_slab, ring_layer,
                                     cc->d_ssm_conv_work, cc->d_ssm_S_work,
                                     cc->d_ssm_qn_work, cc->d_ssm_kn_work, cc->d_ssm_ro_work,
                                     cc->d_page_table, cc->d_positions,
                                     cc->d_ssm_chain_offsets, cc->d_ssm_chain_rows, sp,
                                     m->ssm_decoupled_pool ? cc->d_ssm_slots : NULL,
                                     lw->ssm_a_scale);
        } else if (vc->is_mla) {
            cu_exec_mla_attention_layer(cc, stream, m, lw, l, B, H, vc->slot_b, vc->kv_dt,
                                        vc->max_pos, vc->use_lineage_mla, vc->lin_tg_rows, vc->lin_n_groups, vc->deterministic_gemm);
        } else {
            cu_exec_gqa_attention_layer(cc, stream, m, lw, l, cache_slot, B, H, KV, vc->slot_b, vc->kv_dt,
                                        vc->is_ssm, vc->use_lineage_gqa, vc->use_splitk_gqa, vc->lin_tg_rows, vc->lin_n_groups,
                                        vc->deterministic_gemm, x_att, lp_ext, ll, lora_p_idx);
        }
    } else if (op == KONT_GRAPH_OP_O_PROJ) {
        const uint32_t o_k = is_ssm_layer ? (m->ssm_n_heads * m->ssm_head_v_dim) : kont_model_q_dim(m);
        const float *o_primal = is_ssm_layer ? cc->d_ssm_o : cc->d_XB;
        const float *o_wo = o_primal;
        if (is_ssm_layer && m->hadamard_gdn_v_grouped && lp_ext && lp_ext->d_x_rot_qdim) {
            cu_launch_gdn_v_perm_0ulp(stream, cc->d_ssm_o, lp_ext->d_x_rot_qdim,
                                      B, kont_model_ssm_n_k_heads(m), m->ssm_n_heads, m->ssm_head_v_dim);
            o_primal = lp_ext->d_x_rot_qdim;
            if (vc->use_fwht && lp_ext->d_hadamard_signs_qdim) {
                cu_launch_fwht_signed_0ulp(stream, o_primal, lp_ext->d_hadamard_signs_qdim,
                                           cc->d_ssm_o, B, o_k, m->hadamard_block, 0u);
                o_wo = cc->d_ssm_o;
            } else {
                o_wo = o_primal;
            }
        } else if (vc->use_fwht && lp_ext && lp_ext->d_hadamard_signs_qdim && lp_ext->d_x_rot_qdim) {
            cu_launch_fwht_signed_0ulp(stream, o_primal, lp_ext->d_hadamard_signs_qdim,
                                       lp_ext->d_x_rot_qdim, B, o_k, m->hadamard_block, 0u);
            o_wo = lp_ext->d_x_rot_qdim;
        }
        uint32_t dt_o; uint64_t off_o;
        const uint8_t *wo = cu_wt_ptr_and_meta_legacy(cc, &lw->wt_o, lw->wo, lw->wo_f16, lw->wo_q4, H, o_k, &dt_o, &off_o);
        cu_launch_linear_dag(stream, &cc->active_dag, o_wo, wo, cc->d_XB2, B, H, o_k, dt_o, off_o, vc->deterministic_gemm);
        if (ll && lp_ext) {
            cuda_looped_encode_lora_add(lp_ext, stream, is_ssm_layer ? &ll->ssm_o : &ll->o,
                                        lora_p_idx, o_primal, cc->d_XB2, B);
        }
    } else if (op == KONT_GRAPH_OP_RESIDUAL_RMS_FFN) {
        cu_launch_residual_add_rmsnorm_0ulp(stream, cc->d_X, cc->d_XB2, lw->rms_ffn, cc->d_XB, B, H, m->rms_eps);
        if (vc->use_fwht && lp_ext && lp_ext->d_hadamard_signs) {
            cu_launch_fwht_signed_0ulp(stream, cc->d_XB, lp_ext->d_hadamard_signs,
                                       lp_ext->d_x_rot, B, H, m->hadamard_block, 0u);
        }
    } else if (op == KONT_GRAPH_OP_SPARSE_MOE_FFN) {
        uint32_t dt_r, dt_g, dt_u, dt_d, dt_sg = 0u, dt_su = 0u, dt_sd = 0u;
        uint64_t off_r, off_g, off_u, off_d, off_sg = 0ULL, off_su = 0ULL, off_sd = 0ULL;
        const uint8_t *wr = cu_wt_ptr_and_meta(cc, &lw->wt_moe_router, lw->moe_router, m->n_routed_experts, H, &dt_r, &off_r);
        const uint8_t *wg = cu_wt_ptr_and_meta(cc, &lw->wt_moe_gate, lw->moe_w_gate, m->n_routed_experts * m->moe_ffn_dim, H, &dt_g, &off_g);
        const uint8_t *wu = cu_wt_ptr_and_meta(cc, &lw->wt_moe_up,   lw->moe_w_up,   m->n_routed_experts * m->moe_ffn_dim, H, &dt_u, &off_u);
        const uint8_t *wd = cu_wt_ptr_and_meta(cc, &lw->wt_moe_down, lw->moe_w_down, m->n_routed_experts * H, m->moe_ffn_dim, &dt_d, &off_d);
        const uint8_t *wsg = (m->shared_ffn_dim > 0u) ? cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_gate, lw->moe_sh_gate, m->shared_ffn_dim, H, &dt_sg, &off_sg) : NULL;
        const uint8_t *wsu = (m->shared_ffn_dim > 0u) ? cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_up,   lw->moe_sh_up,   m->shared_ffn_dim, H, &dt_su, &off_su) : NULL;
        const uint8_t *wsd = (m->shared_ffn_dim > 0u) ? cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_down, lw->moe_sh_down, m->shared_ffn_dim, H, &dt_sd, &off_sd) : NULL;
        kont_cu_moe_params_t moep = {
            off_r, off_g, off_u, off_d, off_sg, off_su, off_sd,
            B, H, m->n_routed_experts, m->n_experts_per_tok, m->moe_ffn_dim, m->shared_ffn_dim,
            m->moe_norm_topk_prob, m->moe_routing_kind, dt_r, dt_g, dt_u, dt_d, dt_sg, dt_su, dt_sd
        };
        cu_launch_matvec(stream, cc->d_XB, wr, cc->d_moe_probs, B, m->n_routed_experts, H, dt_r, off_r);
        cu_launch_moe_router_select_topk_0ulp(stream, cc->d_moe_probs, lw->moe_router_bias,
                                              cc->d_moe_top_idx, cc->d_moe_top_w,
                                              cc->d_moe_sel, cc->d_moe_used, moep);
#if defined(KONT_CUDA_CI_HOST_HARNESS)
        blockIdx = dim3(0u, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_moe_build_group_plan(cc->d_moe_top_idx, cc->d_moe_counts, cc->d_moe_offsets,
                                     cc->d_moe_cursors, cc->d_moe_sorted_b, cc->d_moe_sorted_k,
                                     B, m->n_routed_experts, m->n_experts_per_tok);
#else
        kont_cu_moe_build_group_plan<<<dim3(1u, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
            cc->d_moe_top_idx, cc->d_moe_counts, cc->d_moe_offsets,
            cc->d_moe_cursors, cc->d_moe_sorted_b, cc->d_moe_sorted_k,
            B, m->n_routed_experts, m->n_experts_per_tok);
#endif
        cu_launch_moe_grouped_fused_9dt(stream, cc->d_XB, wg, wu, wd,
                                        cc->d_moe_counts, cc->d_moe_offsets,
                                        cc->d_moe_sorted_b, cc->d_moe_sorted_k,
                                        cc->d_moe_hb, cc->d_moe_out_bk, moep);
        if (m->shared_ffn_dim > 0u && wsg && wsu && wsd) {
            cu_launch_fused_gate_up_swiglu_9dt(stream, cc->d_XB, wsg, wsu, cc->d_sh_hb,
                                               B, m->shared_ffn_dim, H, dt_sg, off_sg, dt_su, off_su);
            cu_launch_matvec(stream, cc->d_sh_hb, wsd, cc->d_sh_out, B, H, m->shared_ffn_dim, dt_sd, off_sd);
        }
        const int fuse_cross_rms = (next_rms != NULL &&
                                    (cc->active_dag.flags & KONT_DAG_CUDA_CROSS_LAYER_RMS) != 0u);
        cu_launch_moe_canonical_reduce_rmsnorm_0ulp(stream, cc->d_moe_out_bk, cc->d_moe_top_w,
                                                    (m->shared_ffn_dim > 0u && wsd) ? cc->d_sh_out : NULL,
                                                    cc->d_X,
                                                    fuse_cross_rms ? next_rms : NULL,
                                                    fuse_cross_rms ? cc->d_XB : NULL,
                                                    B, H, m->n_experts_per_tok, m->shared_ffn_dim, m->rms_eps);
        if (next_rms && !fuse_cross_rms) {
            cu_launch_rmsnorm_0ulp(stream, cc->d_X, next_rms, cc->d_XB, B, H, m->rms_eps);
        }
    } else if (op == KONT_GRAPH_OP_DENSE_SWIGLU_FFN) {
        const float *x_ffn = (vc->use_fwht && lp_ext && lp_ext->d_hadamard_signs) ? lp_ext->d_x_rot : cc->d_XB;
        uint32_t dt_g, dt_u, dt_d; uint64_t off_g, off_u, off_d;
        const uint8_t *wg = cu_wt_ptr_and_meta_legacy(cc, &lw->wt_gate, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, F, H, &dt_g, &off_g);
        const uint8_t *wu = cu_wt_ptr_and_meta_legacy(cc, &lw->wt_up,   lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   F, H, &dt_u, &off_u);
        const uint8_t *wd = cu_wt_ptr_and_meta_legacy(cc, &lw->wt_down, lw->w_down, lw->w_down_f16, lw->w_down_q4, H, F, &dt_d, &off_d);
        if (ll && lp_ext && ll->mlp_up.present) {
            cu_launch_matvec(stream, x_ffn, wg, cc->d_HB,  B, F, H, dt_g, off_g);
            cu_launch_matvec(stream, x_ffn, wu, cc->d_HB2, B, F, H, dt_u, off_u);
            cuda_looped_encode_lora_add(lp_ext, stream, &ll->mlp_up, lora_p_idx, cc->d_XB, cc->d_HB2, B);
            cu_launch_swiglu_0ulp(stream, cc->d_HB, cc->d_HB2, B * F);
        } else {
            cu_launch_fused_gate_up_swiglu_9dt(stream, x_ffn, wg, wu, cc->d_HB, B, F, H, dt_g, off_g, dt_u, off_u);
        }
        const float *d_in = cc->d_HB;
        if (vc->use_fwht && lp_ext && lp_ext->d_hadamard_signs_ffn && lp_ext->d_x_rot_ffn) {
            cu_launch_fwht_signed_0ulp(stream, cc->d_HB, lp_ext->d_hadamard_signs_ffn,
                                       lp_ext->d_x_rot_ffn, B, F, m->hadamard_block, 0u);
            d_in = lp_ext->d_x_rot_ffn;
        }
        cu_launch_linear_dag(stream, &cc->active_dag, d_in, wd, cc->d_XB2, B, H, F, dt_d, off_d, vc->deterministic_gemm);
        if (ll && lp_ext && ll->mlp_down.present) {
            cuda_looped_encode_lora_add(lp_ext, stream, &ll->mlp_down, lora_p_idx, cc->d_HB, cc->d_XB2, B);
        }
        if (next_rms) {
            cu_launch_residual_add_rmsnorm_0ulp(stream, cc->d_X, cc->d_XB2, next_rms, cc->d_XB, B, H, m->rms_eps);
        } else {
            cu_launch_residual_add_0ulp(stream, cc->d_X, cc->d_XB2, B * H);
        }
    }
    return KONT_PLAN_VM_CONT;
}

static int32_t cuda_vm_exec_op(void *vptr, uint32_t l, const kont_plan_op_t *plan_op,
                               int32_t gop, int32_t is_last_layer) {
    cuda_vm_ctx_t *vc = (cuda_vm_ctx_t *)vptr;
    const float *next_rms = (!is_last_layer)
        ? vc->m->layers[l + 1u].rms_att
        : (vc->compute_logits ? vc->m->rms_final : NULL);
    return cuda_vm_exec_layer_op(vc, l, l, NULL, -1, plan_op, gop, next_rms, 0);
}

static int32_t cuda_loop_vm_exec_op(void *vptr, const kont_plan_loop_step_t *step,
                                    const kont_plan_op_t *op, int32_t gop) {
    cuda_vm_ctx_t *vc = (cuda_vm_ctx_t *)vptr;
    kont_cuda_ctx_t *cc = vc->cc;
    kont_cuda_looped_ext_t *ext = vc->lp_ext;
    const kont_model_t *m = vc->m;
    const struct kont_looped_adapter *ad = m->loop_adapter;
    const size_t x_bytes = (size_t)vc->B * vc->H * sizeof(float);
    if (!step && op) {
        if (!ext || !ad) return KONT_PLAN_VM_ERR;
        switch (op->opcode) {
            case KONT_PLAN_OP_LOOP_ANCHOR_SAVE:
                if (op->param0 == 0u) {
                    (void)cudaMemcpy(ext->d_anchor, cc->d_X, x_bytes, cudaMemcpyDeviceToDevice);
                    if ((vc->lstage == 1u || vc->lstage == 3u) && vc->bc && vc->bc->looped_anchor_buf) {
                        (void)cudaMemcpy(vc->bc->looped_anchor_buf, cc->d_X, x_bytes, cudaMemcpyDeviceToHost);
                    }
                } else if (op->param0 == 1u) {
                    (void)cudaMemcpy(ext->d_m_prev, cc->d_X, x_bytes, cudaMemcpyDeviceToDevice);
                    if ((vc->lstage == 1u || vc->lstage == 3u) && vc->bc && vc->bc->looped_core0_buf) {
                        (void)cudaMemcpy(vc->bc->looped_core0_buf, cc->d_X, x_bytes, cudaMemcpyDeviceToHost);
                    }
                } else {
                    (void)cudaMemcpy(ext->d_s_ref, ext->d_m_prev, x_bytes, cudaMemcpyDeviceToDevice);
                }
                return KONT_PLAN_VM_CONT;
            case KONT_PLAN_OP_LOOP_WORKSPACE_ENTER:
                cuda_looped_encode_workspace_entry(cc, ext, vc->stream, op->param0, vc->B, vc->H);
                return KONT_PLAN_VM_CONT;
            case KONT_PLAN_OP_LOOP_CROSS_PASS_MIX:
                cuda_looped_encode_cross_mixer(cc, ext, vc->stream, op->param0, op->param1, vc->B, vc->H);
                return KONT_PLAN_VM_CONT;
            case KONT_PLAN_OP_LOOP_CD_HIDDEN:
                cu_launch_looped_cd_hidden_0ulp(vc->stream, ext->d_m_prev, ext->d_s_ref, cc->d_X,
                                                vc->B, vc->H, ad->loop_cd_omega, ad->loop_cd_rms_match);
                return KONT_PLAN_VM_CONT;
            default:
                return KONT_PLAN_VM_ERR;
        }
    }
    if (!step) return KONT_PLAN_VM_ERR;
    const kont_cuda_layer_lora_t *ll = NULL;
    if (ext) {
        if (step->lora_mode == 0 && step->lora_idx < ext->n_core) {
            ll = &ext->core_lora[step->lora_idx];
        } else if (step->lora_mode == 1 && step->lora_idx < ext->coda_lora_layers) {
            ll = &ext->coda_lora[step->lora_idx];
        }
    }
    const float *next_rms = step->has_next_rms ? m->layers[step->next_rms_layer].rms_att : NULL;
    return cuda_vm_exec_layer_op(vc, step->phys_layer, step->cache_slot, ll, step->lora_pass_idx,
                                 op, gop, next_rms, !step->fused_rms_prev);
}

#endif /* KONT_CUDA_VM_DISPATCH_CUH */
