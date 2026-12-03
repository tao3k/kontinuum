/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Full-Engine Execution Context & Dual-Slot Async Ticket Pipeline
 * (`ctx_create`, `ctx_destroy`, `plan_compile`, `submit_ticket`, `await_ticket`,
 * `inflight_slots`, `batch_logits_*`, `ticket_status`, ADR-0024).
 *
 * Supports all orthogonal capability axes (`GQA+QK-Norm | MLA | DSA Sparse-MLA |
 * Hybrid-SSM`) x `Dense SwiGLU | Sparse MoE Softmax & Sigmoid+Aux-Free Bias` across
 * all 9 weight dtypes (`F32`/`F16`/`Q4_0`/`BF16`/`FP8_E4M3`/`Q8_0`/`Q4_K_M`/`Q6_K`/`MXFP4`)
 * and `F32`/`F16`/`Q8_0` paged COW KV slabs with zero hardcoded stack limits.
 */

#ifndef KONT_CUDA_EXEC_CUH
#define KONT_CUDA_EXEC_CUH

#include "kont_linear_backend.h"
#include "kont_model_spec.h"

#include <pthread.h>

#define KONT_CUDA_SLOTS 2u

/* =========================================================================
 * 1. CUDA Dual-Slot Context, Host/Device Launcher & Full Backend Vtable
 *    (Embed, RMSNorm, Matvec, SMEM Tiled GEMM live in `cuda_tiled_gemm.cuh`;
 *     GQA RoPE/Scatter, Bounded-SMEM Flash-GQA, Flash-MLA/DSA & SwiGLU live
 *     in `cuda_flash_attn.cuh` per ADR-0032.)
 * ========================================================================= */

typedef struct {
    const void *src_key;
    uint8_t    *packed_buf;
    uint64_t    scale_off;
} kont_cuda_fp8_pack_t;

typedef struct {
    kont_exec_ticket_t ticket;
    kont_exec_plan_t  *pinned_plan;
    kont_seq_t       **pinned_seqs;
    uint32_t           pinned_count;
    int32_t            batch_len;
    int32_t            compute_logits;
    int32_t            used_selective;
    uint32_t           sel_k;
    int32_t            in_flight;
    int32_t           *out_tokens;
    uint32_t          *sel_idx;
    uint32_t          *d_sel_idx;
    float             *slot_logits;
    cudaStream_t          stream;
    cudaEvent_t           start_event;
    cudaEvent_t           done_event;
    kont_cuda_wake_ctx_t  wake_ctx;
    kont_graph_cache_t    graph_cache;
} kont_cuda_slot_t;

typedef struct {
    const kont_model_t *model;
    kont_model_spec_t   spec;
    kont_dag_desc_t     active_dag;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint32_t            max_blks;
    uint64_t            queue_instance;
    uint64_t            submitted_epoch;
    uint64_t            retired_epoch;
    int32_t             wake_fd;
    cudaEvent_t         timeline_origin;
    double              tl_first_start_ms;
    double              tl_last_end_ms;
    int32_t             tl_has_window;
    kont_gpu_timeline_stats_t timeline;
    pthread_mutex_t     lock;
    kont_cuda_slot_t    slots[KONT_CUDA_SLOTS];
    float              *last_logits;
    uint32_t            last_logits_batch;
    kont_cuda_fp8_pack_t *fp8_packs;
    uint32_t            fp8_pack_len;
    uint32_t            fp8_pack_cap;
    /* Dynamically sized activation / MLA / DSA / Token-Grouped MoE device scratch buffers */
    float              *d_X;
    const void         *d_x_owner_bc;
    uint32_t            d_x_owner_b;
    uint8_t             d_x_resident;
    float              *d_XB;
    float              *d_XB2;
    float              *d_Q;
    float              *d_K;
    float              *d_V;
    float              *d_HB;
    float              *d_HB2;
    /* Split-8 Flash-Decoding & Lineage-Batched GQA scratch (0 B on MLA models) */
    float              *d_gqa_split_O;
    float              *d_gqa_split_MS;
    uint32_t           *d_lin_rows;
    uint32_t           *d_lin_sh_blks;
    uint32_t           *h_lin_rows;
    uint32_t           *h_lin_sh_blks;
    float              *d_mla_q;
    float              *d_mla_ckv;
    float              *d_mla_kpe;
    float              *d_mla_lat;
    float              *d_mla_qabs;
    float              *d_mla_olat;
    float              *d_mla_blk_scores;
    uint8_t            *d_mla_blk_sel;
    uint32_t           *d_moe_top_idx;
    float              *d_moe_top_w;
    float              *d_moe_probs;
    float              *d_moe_sel;
    uint8_t            *d_moe_used;
    uint32_t           *d_moe_counts;
    uint32_t           *d_moe_offsets;
    uint32_t           *d_moe_cursors;
    uint32_t           *d_moe_sorted_b;
    uint32_t           *d_moe_sorted_k;
    float              *d_moe_hb;
    float              *d_moe_out_bk;
    float              *d_sh_hb;
    float              *d_sh_out;
    /* Dynamically sized Hybrid Gated DeltaNet SSM device scratch (NULL for non-SSM) */
    float              *d_ssm_qkv;
    float              *d_ssm_qkv_act;
    float              *d_ssm_z;
    float              *d_ssm_a;
    float              *d_ssm_b;
    float              *d_ssm_o;
    float              *d_ssm_conv_work;
    float              *d_ssm_S_work;
    float              *d_ssm_qn_work;
    float              *d_ssm_kn_work;
    float              *d_ssm_ro_work;
    uint32_t           *d_ssm_chain_offsets;
    uint32_t           *d_ssm_chain_rows;
    uint32_t           *h_ssm_chain_offsets;
    uint32_t           *h_ssm_chain_rows;
    uint8_t            *d_ssm_spec_ring;
    size_t              d_ssm_spec_ring_cap;
    void               *looped_ext;
    int32_t            *d_page_table;
    uint32_t           *d_positions;
    int32_t            *d_tokens;
} kont_cuda_ctx_t;

#include "cuda_looped_vm.cuh"
#include "cuda_exec_lifecycle.cuh"
#include "cuda_mla_dispatch.cuh"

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
    int ssm_ring_on;
    size_t ssm_layer_b, ssm_ring_row_stride_f32;
    int32_t deterministic_gemm, compute_logits;
    uint8_t lstage;
    uint32_t ssm_layer_slot;
    uint32_t attn_ran_layer;
    int attn_ran_any;
    int unrolled_plan;
} cuda_vm_ctx_t;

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
            const uint32_t n_h = m->ssm_n_heads, d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim;
            const uint32_t D_k = n_h * d_k, D_v = n_h * d_v, D_qkv = 2u * D_k + D_v;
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
            cu_launch_multi_proj_9dt(stream, x_att, 4u, ssm_Ws, ssm_Cs, ssm_Ns, ssm_ds, ssm_os, B, H);
            if (ll && lp_ext) {
                cuda_looped_encode_lora_add(lp_ext, stream, &ll->ssm_qkv, lora_p_idx, cc->d_XB, cc->d_ssm_qkv, B);
                cuda_looped_encode_lora_add(lp_ext, stream, &ll->ssm_a,   lora_p_idx, cc->d_XB, cc->d_ssm_a,   B);
                cuda_looped_encode_lora_add(lp_ext, stream, &ll->ssm_b,   lora_p_idx, cc->d_XB, cc->d_ssm_b,   B);
            }
            const int capture_this_ring = (vc->ssm_ring_on && vc->ssm_layer_slot < m->ssm_n_layers) ? 1 : 0;
            float *ring_layer = capture_this_ring
                ? (float *)(cc->d_ssm_spec_ring + (size_t)vc->ssm_layer_slot * vc->ssm_layer_b) : NULL;
            const uint32_t ssm_state_mode = cu_kdt_select_ssm_state_mode(
                B, (uint32_t)((size_t)d_k * d_v), &cc->active_dag, vc->deterministic_gemm);
            kont_cu_ssm_params_t sp = {
                vc->n_ssm_chains, n_h, d_k, d_v, m->ssm_conv_kernel, D_qkv,
                m->tokens_per_block, cc->max_blks, cc->arena->bytes_per_block,
                (uint32_t)m->layer_slab_offsets[cache_slot], (uint32_t)capture_this_ring,
                (uint64_t)vc->ssm_ring_row_stride_f32, m->rms_eps, ssm_state_mode
            };
            cu_launch_ssm_layer_0ulp(stream, cc->d_ssm_qkv, lw->ssm_conv_w, cc->d_ssm_qkv_act,
                                     cc->d_ssm_z, cc->d_ssm_a, cc->d_ssm_b,
                                     lw->ssm_a_bias, lw->ssm_norm_w, cc->d_ssm_o,
                                     cc->arena->slab_mem, ring_layer,
                                     cc->d_ssm_conv_work, cc->d_ssm_S_work,
                                     cc->d_ssm_qn_work, cc->d_ssm_kn_work, cc->d_ssm_ro_work,
                                     cc->d_page_table, cc->d_positions,
                                     cc->d_ssm_chain_offsets, cc->d_ssm_chain_rows, sp);
            vc->ssm_layer_slot++;
        } else if (vc->is_mla) {
            cu_exec_mla_attention_layer(cc, stream, m, lw, l, B, H, vc->slot_b, vc->kv_dt,
                                        vc->max_pos, vc->use_lineage_mla, vc->lin_tg_rows, vc->lin_n_groups, vc->deterministic_gemm);
        } else {
            cu_exec_gqa_attention_layer(cc, stream, m, lw, l, cache_slot, B, H, KV, vc->slot_b, vc->kv_dt,
                                        vc->is_ssm, vc->use_lineage_gqa, vc->use_splitk_gqa, vc->lin_tg_rows, vc->lin_n_groups,
                                        vc->deterministic_gemm, x_att, lp_ext, ll, lora_p_idx);
        }
    } else if (op == KONT_GRAPH_OP_O_PROJ) {
        uint32_t o_k = is_ssm_layer ? (m->ssm_n_heads * m->ssm_head_v_dim) : H;
        const float *o_in = is_ssm_layer ? cc->d_ssm_o : cc->d_XB;
        uint32_t dt_o; uint64_t off_o;
        const uint8_t *wo = cu_wt_ptr_and_meta(cc, &lw->wt_o, lw->wo, H, o_k, &dt_o, &off_o);
        cu_launch_linear_dag(stream, &cc->active_dag, o_in, wo, cc->d_XB2, B, H, o_k, dt_o, off_o, vc->deterministic_gemm);
        if (ll && lp_ext) {
            cuda_looped_encode_lora_add(lp_ext, stream, is_ssm_layer ? &ll->ssm_o : &ll->o,
                                        lora_p_idx, o_in, cc->d_XB2, B);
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
        const uint8_t *wg = cu_wt_ptr_and_meta(cc, &lw->wt_gate, lw->w_gate, F, H, &dt_g, &off_g);
        const uint8_t *wu = cu_wt_ptr_and_meta(cc, &lw->wt_up,   lw->w_up,   F, H, &dt_u, &off_u);
        const uint8_t *wd = cu_wt_ptr_and_meta(cc, &lw->wt_down, lw->w_down, H, F, &dt_d, &off_d);
        if (ll && lp_ext && ll->mlp_up.present) {
            cu_launch_matvec(stream, x_ffn, wg, cc->d_HB,  B, F, H, dt_g, off_g);
            cu_launch_matvec(stream, x_ffn, wu, cc->d_HB2, B, F, H, dt_u, off_u);
            cuda_looped_encode_lora_add(lp_ext, stream, &ll->mlp_up, lora_p_idx, cc->d_XB, cc->d_HB2, B);
            cu_launch_swiglu_0ulp(stream, cc->d_HB, cc->d_HB2, B * F);
        } else {
            cu_launch_fused_gate_up_swiglu_9dt(stream, x_ffn, wg, wu, cc->d_HB, B, F, H, dt_g, off_g, dt_u, off_u);
        }
        cu_launch_linear_dag(stream, &cc->active_dag, cc->d_HB, wd, cc->d_XB2, B, H, F, dt_d, off_d, vc->deterministic_gemm);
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

static int32_t cuda_exec_forward_0ulp(kont_cuda_ctx_t *cc, kont_cuda_slot_t *slot,
                                      kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                      int32_t deterministic_gemm, int32_t compute_logits) {
    const kont_model_t *m = cc->model;
    const kont_model_spec_t *mspec = &cc->spec;
    const uint32_t B = bc->cur_batch, H = mspec->hidden_dim, KV = m->kv_dim, F = mspec->ffn_dim;
    const int is_mla = (mspec->attn_kind == KONT_ATTN_MLA_LATENT ||
                        mspec->attn_kind == KONT_ATTN_MLA_SPARSE_DSA);
    const int is_ssm = (mspec->attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM);
    const uint32_t kv_dt = (uint32_t)mspec->kv_dtype;
    const uint32_t slot_b = is_mla ? kont_mla_slot_bytes(mspec->mla_latent_dim, kv_dt)
                                   : kont_kv_slot_bytes(KV, kv_dt);
    cudaStream_t stream = slot->stream;
    (void)cudaEventRecord(slot->start_event, stream);

    /* Pass 1: COW-isolate every target block before populating page tables. */
    for (uint32_t b = 0u; b < B; ++b) {
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (blk_idx >= cc->max_blks) return 0;
        if (kont_seq_ensure_writable_block(bc->seqs[b], blk_idx) < 0) return 0;
    }
    for (uint32_t b = 0u; b < B; ++b) {
        uint32_t pos = bc->positions[b];
        uint32_t blk_idx = pos / m->tokens_per_block;
        cc->d_positions[b] = pos;
        cc->d_tokens[b]    = bc->in_tokens[b];
        for (uint32_t k = 0u; k <= blk_idx; ++k) {
            cc->d_page_table[(size_t)b * cc->max_blks + k] = bc->seqs[b]->block_ids[k];
        }
    }

    uint32_t lin_tg_rows = 0u, lin_n_groups = 0u;
    uint64_t lin_slabs_saved = 0ULL;
    int use_lineage_gqa = 0;
    int use_lineage_mla = 0;
    const int want_lineage = (m->tokens_per_block == 16u && cc->d_lin_rows && cc->d_lin_sh_blks) &&
                             (is_mla
                                  ? kont_dag_cuda_lineage_mla(&cc->active_dag, B, m->mla_sparse_topk_blocks)
                                  : kont_dag_cuda_lineage_gqa(&cc->active_dag, B));
    if (want_lineage) {
        int lin_ok = kont_lineage_build_plan_flat(
            cc->d_page_table, cc->d_positions, B, cc->max_blks, 16u,
            cc->h_lin_rows, cc->h_lin_sh_blks, &lin_tg_rows, &lin_n_groups, &lin_slabs_saved);
        if (lin_ok && lin_n_groups > 0u) {
            (void)cudaMemcpy(cc->d_lin_rows, cc->h_lin_rows,
                             (size_t)lin_n_groups * lin_tg_rows * sizeof(uint32_t), cudaMemcpyHostToDevice);
            (void)cudaMemcpy(cc->d_lin_sh_blks, cc->h_lin_sh_blks,
                             (size_t)lin_n_groups * sizeof(uint32_t), cudaMemcpyHostToDevice);
            if (is_mla) use_lineage_mla = 1;
            else        use_lineage_gqa = 1;
        }
    }

    /* ADR-0037 Bucketed CUDA Graph Capture & Replay:
     * Invalidate stale plans fail-closed; on bucket hit replay entire layer graph
     * with ONE `cudaGraphLaunch` call (zero per-layer CPU launch overhead!). */
    const uint64_t active_plan_id = plan ? plan->plan_id : 0ULL;
    const uint64_t active_digest  = ((uint64_t)(uintptr_t)m) ^
                                    ((uint64_t)m->n_layers << 16u) ^
                                    ((uint64_t)m->vocab_size << 32u) ^
                                    cc->active_dag.dag_digest_fnv64 ^
                                    ((plan && plan->plan_bytecode) ? plan->plan_bytecode->plan_digest_fnv64 : 0ULL) ^
                                    kont_kernel_dispatch_active_digest() ^
                                    ((uint64_t)(uintptr_t)kont_linear_get_external() << 3u) ^
                                    ((uint64_t)(uintptr_t)kont_attn_get_external() << 7u);
    (void)kont_graph_cache_invalidate_stale(&slot->graph_cache, active_plan_id, active_digest);
    const uint8_t lstage = m->loop_adapter ? bc->looped_stage_mode : 0u;
    const kont_slice_plan_t sp = (lstage == 0u)
        ? kont_resolve_slice_plan(bc, mspec->n_layers)
        : (kont_slice_plan_t){ 0u, mspec->n_layers, 0u, 0u, 0u, (uint8_t)(lstage != 3u), 0u };
    const int32_t eff_logits = (sp.exit_logits && lstage != 3u) ? compute_logits : 0;
    if (lstage != 0u && (!bc->looped_anchor_buf || !bc->looped_core0_buf || bc->looped_buf_cap_rows < B)) {
        return 0;
    }
    if (m->loop_adapter || (m->hadamard_block > 0u && m->hadamard_signs)) {
        if (!cuda_looped_sync_state(cc, m)) return 0;
    }
    kont_cuda_looped_ext_t *lp_ext = (kont_cuda_looped_ext_t *)cc->looped_ext;
    const int use_fwht = (m->hadamard_block > 0u && m->hadamard_signs != NULL &&
                          lp_ext != NULL && lp_ext->d_hadamard_signs != NULL);
    if (sp.is_sliced && !bc->X) {
        bc->X = (float *)calloc((size_t)bc->max_batch * H, sizeof(float));
        if (!bc->X) return 0;
    }
    const int can_graph = !sp.is_sliced && !m->loop_adapter && !use_fwht && (lstage == 0u) &&
                          (eff_logits != 2) && !use_lineage_gqa && !use_lineage_mla &&
                          kont_cuda_graph_capture_eligible_dag(B, is_ssm, &cc->active_dag);
    kont_graph_capture_key_t gkey = kont_cuda_make_graph_key(
        active_plan_id, active_digest, B, compute_logits, deterministic_gemm, kv_dt, (uint32_t)mspec->state_kind);
    kont_cuda_graph_handle_t *ghit = can_graph
        ? (kont_cuda_graph_handle_t *)kont_graph_cache_lookup(&slot->graph_cache, &gkey)
        : NULL;
    int capturing_now = 0;
    if (ghit && ghit->exec) {
        (void)cudaGraphLaunch(ghit->exec, stream);
#if !defined(KONT_CUDA_CI_HOST_HARNESS)
        (void)cudaEventRecord(slot->done_event, stream);
        if (__atomic_load_n(&cc->wake_fd, __ATOMIC_ACQUIRE) >= 0) {
            (void)cudaLaunchHostFunc(stream, cuda_wake_host_cb, &slot->wake_ctx);
        }
        return (int32_t)B;
#endif
    } else if (can_graph) {
        /* Pre-warm any lazy 2D FP8 packs BEFORE `cudaStreamBeginCapture` (no cudaMalloc in capture). */
        uint32_t dt_tmp = 0u; uint64_t off_tmp = 0ULL;
        (void)cu_wt_ptr_and_meta(cc, &m->wt_tok_embed, m->tok_embed, m->vocab_size, H, &dt_tmp, &off_tmp);
        if (compute_logits) (void)cu_wt_ptr_and_meta(cc, &m->wt_lm_head, m->lm_head, m->vocab_size, H, &dt_tmp, &off_tmp);
        for (uint32_t l = 0u; l < mspec->n_layers; ++l) {
            const kont_layer_weights_t *lw = &m->layers[l];
            if (is_mla) {
                uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_q,   lw->mla_w_q,   m->n_heads * q_hd, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_dkv, lw->mla_w_dkv, m->mla_kv_lora_rank, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_kr,  lw->mla_w_kr,  m->mla_qk_rope_dim, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_uk,  lw->mla_w_uk,  m->n_heads * m->mla_qk_nope_dim, m->mla_kv_lora_rank, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_mla_uv,  lw->mla_w_uv,  m->n_heads * m->mla_v_head_dim,  m->mla_kv_lora_rank, &dt_tmp, &off_tmp);
            } else {
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_q, lw->wq, H,  H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_k, lw->wk, KV, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_v, lw->wv, KV, H, &dt_tmp, &off_tmp);
            }
            (void)cu_wt_ptr_and_meta(cc, &lw->wt_o, lw->wo, H, H, &dt_tmp, &off_tmp);
            if (mspec->n_routed_experts > 0u) {
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_router, lw->moe_router, m->n_routed_experts, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_gate,   lw->moe_w_gate, m->n_routed_experts * m->moe_ffn_dim, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_up,     lw->moe_w_up,   m->n_routed_experts * m->moe_ffn_dim, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_down,   lw->moe_w_down, m->n_routed_experts * H, m->moe_ffn_dim, &dt_tmp, &off_tmp);
                if (m->shared_ffn_dim > 0u) {
                    (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_gate, lw->moe_sh_gate, m->shared_ffn_dim, H, &dt_tmp, &off_tmp);
                    (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_up,   lw->moe_sh_up,   m->shared_ffn_dim, H, &dt_tmp, &off_tmp);
                    (void)cu_wt_ptr_and_meta(cc, &lw->wt_moe_sh_down, lw->moe_sh_down, H, m->shared_ffn_dim, &dt_tmp, &off_tmp);
                }
            } else {
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_gate, lw->w_gate, F, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_up,   lw->w_up,   F, H, &dt_tmp, &off_tmp);
                (void)cu_wt_ptr_and_meta(cc, &lw->wt_down, lw->w_down, H, F, &dt_tmp, &off_tmp);
            }
        }
        if (cudaStreamBeginCapture(stream, cudaStreamCaptureModeThreadLocal) == cudaSuccess) {
            capturing_now = 1;
        }
    }

    uint32_t n_ssm_chains = 0u;
    size_t ssm_layer_b = 0u, ssm_ring_row_stride_f32 = 0u;
    int ssm_ring_on = 0;
    if (is_ssm) {
        n_ssm_chains = kont_hybrid_build_causal_chains(bc, cc->h_ssm_chain_offsets, cc->h_ssm_chain_rows);
        cudaMemcpy(cc->d_ssm_chain_offsets, cc->h_ssm_chain_offsets,
                   ((size_t)n_ssm_chains + 1u) * sizeof(uint32_t), cudaMemcpyHostToDevice);
        cudaMemcpy(cc->d_ssm_chain_rows, cc->h_ssm_chain_rows,
                   (size_t)B * sizeof(uint32_t), cudaMemcpyHostToDevice);
        ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
        if (bc->spec_ssm_capture && bc->spec_ssm_ring && m->ssm_n_layers > 0u && ssm_layer_b > 0u) {
            size_t need_ring = (size_t)B * (size_t)m->ssm_n_layers * ssm_layer_b;
            if (need_ring <= bc->spec_ssm_ring_cap_bytes) {
                if (cc->d_ssm_spec_ring_cap < need_ring) {
                    cudaFree(cc->d_ssm_spec_ring);
                    cc->d_ssm_spec_ring = NULL;
                    cc->d_ssm_spec_ring_cap = 0u;
                    if (cudaMalloc((void **)&cc->d_ssm_spec_ring, need_ring) != cudaSuccess) return 0;
                    cc->d_ssm_spec_ring_cap = need_ring;
                }
                ssm_ring_row_stride_f32 = ((size_t)m->ssm_n_layers * ssm_layer_b) / sizeof(float);
                if (sp.entry_load_x) {
                    cudaMemcpy(cc->d_ssm_spec_ring, bc->spec_ssm_ring, need_ring, cudaMemcpyHostToDevice);
                }
                ssm_ring_on = 1;
            }
        }
    }

    uint32_t max_pos = 0u;
    for (uint32_t b = 0u; b < B; ++b) {
        if (bc->positions[b] > max_pos) max_pos = bc->positions[b];
    }
    const int use_splitk_gqa = (!is_mla && cc->d_gqa_split_O && cc->d_gqa_split_MS &&
                                kont_dag_cuda_splitk_gqa(&cc->active_dag, max_pos)) ? 1 : 0;

    if (lstage == 2u) {
        const size_t x_bytes = (size_t)B * H * sizeof(float);
        cc->d_x_resident = 0u;
        (void)cudaMemcpy(lp_ext->d_anchor, bc->looped_anchor_buf, x_bytes, cudaMemcpyHostToDevice);
        (void)cudaMemcpy(lp_ext->d_m_prev, bc->looped_core0_buf,  x_bytes, cudaMemcpyHostToDevice);
        (void)cudaMemcpy(cc->d_X,          bc->looped_core0_buf,  x_bytes, cudaMemcpyHostToDevice);
        bc->looped_prelude_skips += 1ULL;
    } else if (sp.entry_load_x) {
        if (!(sp.keep_gpu_x && cc->d_x_resident &&
              cc->d_x_owner_bc == (const void *)bc && cc->d_x_owner_b == B)) {
            cudaMemcpy(cc->d_X, bc->X, (size_t)B * H * sizeof(float), cudaMemcpyHostToDevice);
        }
        cc->d_x_resident = 0u;
    } else {
        cc->d_x_resident = 0u;
        uint32_t dt_emb = 0u; uint64_t off_emb = 0ULL;
        const uint8_t *w_emb = cu_wt_ptr_and_meta(cc, &m->wt_tok_embed, m->tok_embed, m->vocab_size, H, &dt_emb, &off_emb);
        cu_launch_embed_8dt_0ulp(stream, w_emb, cc->d_tokens, cc->d_X, B, H, dt_emb, off_emb);
        if (use_fwht && m->hadamard_inv_embed) {
            cu_launch_fwht_signed_0ulp(stream, cc->d_X, lp_ext->d_hadamard_signs, cc->d_X,
                                       B, H, m->hadamard_block, 1u);
        }
    }
    if (!m->loop_adapter && sp.le > sp.ls) {
        cu_launch_rmsnorm_0ulp(stream, cc->d_X, m->layers[sp.ls].rms_att, cc->d_XB, B, H, m->rms_eps);
    }

    const kont_plan_program_t *plan_bc = plan ? plan->plan_bytecode : NULL;
    cuda_vm_ctx_t vm_ctx = {
        cc, stream, m, mspec, bc, lp_ext, B, H, KV, F, slot_b, kv_dt, max_pos,
        is_mla, is_ssm, use_lineage_mla, use_lineage_gqa, use_splitk_gqa, use_fwht,
        lin_tg_rows, lin_n_groups, n_ssm_chains, ssm_ring_on,
        ssm_layer_b, ssm_ring_row_stride_f32, deterministic_gemm, eff_logits,
        lstage, 0u, 0u, 0, (plan_bc && plan_bc->unrolled_layers) ? 1 : 0
    };
    kont_plan_vm_stats_t vm_stats;
    int32_t fb_ops[KONT_MODEL_SPEC_MAX_LAYER_OPS];
    for (uint32_t oi = 0u; oi < mspec->layer_op_count; ++oi) fb_ops[oi] = (int32_t)mspec->layer_ops[oi];
    if (!m->loop_adapter) {
        if (!kont_plan_vm_exec_range(plan_bc, fb_ops, mspec->layer_op_count,
                                     sp.ls, sp.le, mspec->n_layers, deterministic_gemm ? 1u : 0u,
                                     cuda_vm_exec_op, &vm_ctx, &vm_stats)) {
            return 0;
        }
    } else {
        const struct kont_looped_adapter *ad = m->loop_adapter;
        const kont_plan_loop_desc_t ldesc = {
            ad->core_start, ad->core_end, ad->active_passes, ad->max_passes, ad->coda_lora_layers,
            (uint8_t)((ad->loop_cd_omega != 0.0f) ? 1u : 0u),
            (uint8_t)(ad->loop_cd_ref_first ? 1u : 0u),
            lstage, 0u
        };
        if (!kont_plan_vm_exec_looped_range(plan_bc, fb_ops, mspec->layer_op_count, &ldesc,
                                            sp.ls, sp.le, mspec->n_layers, deterministic_gemm ? 1u : 0u,
                                            cuda_loop_vm_exec_op, &vm_ctx, &vm_stats)) {
            return 0;
        }
    }
    bc->spec_op_dispatches += vm_stats.ops_dispatched;
    if (lstage == 3u) {
        slot->used_selective = 0;
        slot->sel_k = 0u;
        (void)cudaEventRecord(slot->done_event, stream);
        if (__atomic_load_n(&cc->wake_fd, __ATOMIC_ACQUIRE) >= 0) {
            (void)cudaLaunchHostFunc(stream, cuda_wake_host_cb, &slot->wake_ctx);
        }
        return (int32_t)B;
    }
    if (sp.exit_save_x) {
        if (sp.keep_gpu_x) {
            cc->d_x_owner_bc = (const void *)bc;
            cc->d_x_owner_b  = B;
            cc->d_x_resident = 1u;
        } else {
            cudaMemcpy(bc->X, cc->d_X, (size_t)B * H * sizeof(float), cudaMemcpyDeviceToHost);
            cc->d_x_resident = 0u;
        }
    }

    if (ssm_ring_on && cc->d_ssm_spec_ring && bc->spec_ssm_ring) {
        size_t copy_b = (size_t)B * (size_t)m->ssm_n_layers * ssm_layer_b;
        cudaMemcpy(bc->spec_ssm_ring, cc->d_ssm_spec_ring, copy_b, cudaMemcpyDeviceToHost);
    }

    slot->used_selective = 0;
    slot->sel_k = 0u;
    if (eff_logits) {
        if (mspec->n_layers == 0u || m->loop_adapter != NULL) {
            cu_launch_rmsnorm_0ulp(stream, cc->d_X, m->rms_final, cc->d_XB, B, H, m->rms_eps);
        }
        const float *x_lm = cc->d_XB;
        if (use_fwht) {
            cu_launch_fwht_signed_0ulp(stream, cc->d_XB, lp_ext->d_hadamard_signs,
                                       lp_ext->d_x_rot, B, H, m->hadamard_block, 0u);
            x_lm = lp_ext->d_x_rot;
        }
        uint32_t dt_lm; uint64_t off_lm;
        const uint8_t *w_lm = cu_wt_ptr_and_meta(cc, &m->wt_lm_head, m->lm_head, m->vocab_size, H, &dt_lm, &off_lm);
        if (kont_dag_cuda_selective_logits(&cc->active_dag, compute_logits) && bc->want_logits) {
            uint32_t sel_k = 0u;
            for (uint32_t b = 0u; b < B; ++b) {
                if (bc->want_logits[b]) slot->sel_idx[sel_k++] = b;
            }
            slot->used_selective = 1;
            slot->sel_k = sel_k;
            if (sel_k > 0u) {
                cudaMemcpy(slot->d_sel_idx, slot->sel_idx, (size_t)sel_k * sizeof(uint32_t), cudaMemcpyHostToDevice);
                cu_launch_gather_rows_f32(stream, x_lm, cc->d_XB2, slot->d_sel_idx, sel_k, H);
                cu_launch_linear_dag(stream, &cc->active_dag, cc->d_XB2, w_lm, slot->slot_logits, sel_k, m->vocab_size, H, dt_lm, off_lm, deterministic_gemm);
            }
        } else {
            cu_launch_linear_dag(stream, &cc->active_dag, x_lm, w_lm, slot->slot_logits, B, m->vocab_size, H, dt_lm, off_lm, deterministic_gemm);
        }
    }
    if (capturing_now) {
        cudaGraph_t cap_graph = NULL;
        if (cudaStreamEndCapture(stream, &cap_graph) == cudaSuccess && cap_graph) {
            cudaGraphExec_t cap_exec = NULL;
            if (cudaGraphInstantiate(&cap_exec, cap_graph, 0ULL) == cudaSuccess && cap_exec) {
                kont_cuda_graph_handle_t *gh = (kont_cuda_graph_handle_t *)calloc(1u, sizeof(*gh));
                if (gh) {
                    gh->exec = cap_exec;
                    if (kont_graph_cache_insert(&slot->graph_cache, &gkey, gh)) {
                        (void)cudaGraphLaunch(cap_exec, stream);
                    }
                } else {
                    (void)cudaGraphExecDestroy(cap_exec);
                }
            }
            (void)cudaGraphDestroy(cap_graph);
        }
    }
    (void)cudaEventRecord(slot->done_event, stream);
    if (__atomic_load_n(&cc->wake_fd, __ATOMIC_ACQUIRE) >= 0) {
        (void)cudaLaunchHostFunc(stream, cuda_wake_host_cb, &slot->wake_ctx);
    }
    return (int32_t)B;
}

static kont_exec_ticket_t cuda_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                             int32_t deterministic_gemm, int32_t compute_logits) {
    kont_exec_ticket_t invalid = { (int32_t)KONT_BACKEND_CUDA, -1, 0ULL, 0ULL, 0ULL };
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc || !plan || !bc || bc->cur_batch == 0u || bc->cur_batch > cc->max_batch) return invalid;

    pthread_mutex_lock(&cc->lock);
    int32_t slot_id = -1;
    for (uint32_t s = 0u; s < KONT_CUDA_SLOTS; ++s) {
        if (!cc->slots[s].in_flight) { slot_id = (int32_t)s; break; }
    }
    if (slot_id < 0) { pthread_mutex_unlock(&cc->lock); return invalid; }

    kont_cuda_slot_t *slot = &cc->slots[slot_id];
    slot->pinned_count = 0u;
    for (uint32_t b = 0u; b < bc->cur_batch; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int seen = 0;
        for (uint32_t k = 0u; k < b; ++k) if (bc->seqs[k] == seq) { seen = 1; break; }
        if (!seen) {
            kont_seq_t *pin = kont_seq_fork(seq);
            if (!pin) {
                cuda_release_slot_locked(slot);
                pthread_mutex_unlock(&cc->lock);
                return invalid;
            }
            slot->pinned_seqs[slot->pinned_count++] = pin;
        }
    }

    cc->active_dag = plan->dag;
    int32_t ran = cuda_exec_forward_0ulp(cc, slot, plan, bc, deterministic_gemm, compute_logits);
    if (ran <= 0) {
        cuda_release_slot_locked(slot);
        pthread_mutex_unlock(&cc->lock);
        return invalid;
    }
    kont_exec_plan_retain(plan);
    slot->pinned_plan    = plan;
    slot->batch_len      = ran;
    slot->compute_logits = (cc->model->loop_adapter && bc->looped_stage_mode == 3u) ? 0 : compute_logits;
    slot->in_flight      = 1;
    cc->submitted_epoch++;
    slot->ticket.backend_id     = (int32_t)KONT_BACKEND_CUDA;
    slot->ticket.slot_id        = slot_id;
    slot->ticket.queue_instance = cc->queue_instance;
    slot->ticket.submit_epoch   = cc->submitted_epoch;
    slot->ticket.plan_id        = plan->plan_id;
    kont_exec_ticket_t out = slot->ticket;
    pthread_mutex_unlock(&cc->lock);
    return out;
}

static int32_t cuda_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc || ticket.backend_id != (int32_t)KONT_BACKEND_CUDA ||
        ticket.queue_instance != cc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_CUDA_SLOTS) return 0;

    pthread_mutex_lock(&cc->lock);
    kont_cuda_slot_t *slot = &cc->slots[ticket.slot_id];
    if (!slot->in_flight || ticket.submit_epoch != slot->ticket.submit_epoch ||
        ticket.submit_epoch != cc->retired_epoch + 1u) {
        pthread_mutex_unlock(&cc->lock);
        return 0;
    }
    (void)cudaEventSynchronize(slot->done_event);
    float s_ms = 0.0f, e_ms = 0.0f;
    if (cc->timeline_origin && slot->start_event && slot->done_event &&
        cudaEventElapsedTime(&s_ms, cc->timeline_origin, slot->start_event) == cudaSuccess &&
        cudaEventElapsedTime(&e_ms, cc->timeline_origin, slot->done_event) == cudaSuccess) {
        cuda_timeline_record_interval(&cc->timeline, &cc->tl_first_start_ms,
                                      &cc->tl_last_end_ms, &cc->tl_has_window,
                                      (double)s_ms, (double)e_ms);
    }
    int32_t ran = slot->batch_len;
    if (slot->compute_logits && cc->last_logits && slot->slot_logits && ran > 0) {
        const uint32_t V = cc->model->vocab_size;
        cc->last_logits_batch = (uint32_t)ran;
        if (slot->used_selective) {
            for (int32_t b = 0; b < ran; ++b) slot->out_tokens[b] = -1;
            for (uint32_t k = 0u; k < slot->sel_k; ++k) {
                uint32_t orig_b = slot->sel_idx[k];
                if (orig_b >= (uint32_t)ran) continue;
                const float *lg = slot->slot_logits + (size_t)k * V;
                memcpy(cc->last_logits + (size_t)orig_b * V, lg, (size_t)V * sizeof(float));
                const kont_bitset_t *mask = (bc && orig_b < bc->max_batch) ? bc->masks[orig_b] : NULL;
                slot->out_tokens[orig_b] = kont_cu_masked_argmax_f32_row(lg, mask, V);
            }
        } else {
            memcpy(cc->last_logits, slot->slot_logits, (size_t)ran * V * sizeof(float));
            for (int32_t b = 0; b < ran; ++b) {
                const float *lg = slot->slot_logits + (size_t)b * V;
                const kont_bitset_t *mask = (bc && (uint32_t)b < bc->max_batch) ? bc->masks[b] : NULL;
                slot->out_tokens[b] = kont_cu_masked_argmax_f32_row(lg, mask, V);
            }
        }
    }
    if (bc && ran > 0) {
        if (slot->compute_logits) memcpy(bc->out_tokens, slot->out_tokens, (size_t)ran * sizeof(int32_t));
        else memset(bc->out_tokens, 0, (size_t)ran * sizeof(int32_t));
    }
    cc->retired_epoch = ticket.submit_epoch;
    cuda_release_slot_locked(slot);
    pthread_mutex_unlock(&cc->lock);
    return ran;
}

static int32_t cuda_inflight_slots(void *ctx) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc) return 0;
    int32_t n = 0;
    pthread_mutex_lock(&cc->lock);
    for (uint32_t s = 0u; s < KONT_CUDA_SLOTS; ++s) if (cc->slots[s].in_flight) ++n;
    pthread_mutex_unlock(&cc->lock);
    return n;
}

static uint64_t cuda_logits_fnv64(const void *ctx, uint32_t batch_idx) {
    const kont_cuda_ctx_t *cc = (const kont_cuda_ctx_t *)ctx;
    if (!cc || !cc->model || batch_idx >= cc->last_logits_batch || !cc->last_logits) return 0ULL;
    const uint32_t V = cc->model->vocab_size;
    const uint32_t *words = (const uint32_t *)cc->last_logits + (size_t)batch_idx * V;
    uint64_t h = 14695981039346656037ULL;
    for (uint32_t i = 0u; i < V; ++i) { h ^= (uint64_t)words[i]; h *= 1099511628211ULL; }
    return h;
}
static int32_t cuda_logits_equal(const void *ctx, uint32_t idx_a, uint32_t idx_b) {
    const kont_cuda_ctx_t *cc = (const kont_cuda_ctx_t *)ctx;
    if (!cc || !cc->model || idx_a >= cc->last_logits_batch || idx_b >= cc->last_logits_batch) return 0;
    const uint32_t V = cc->model->vocab_size;
    return (memcmp(cc->last_logits + (size_t)idx_a * V, cc->last_logits + (size_t)idx_b * V, (size_t)V * sizeof(float)) == 0) ? 1 : 0;
}
static const float *cuda_logits_ptr(const void *ctx, uint32_t batch_idx) {
    const kont_cuda_ctx_t *cc = (const kont_cuda_ctx_t *)ctx;
    return (!cc || !cc->model || !cc->last_logits || batch_idx >= cc->last_logits_batch) ? NULL : (cc->last_logits + (size_t)batch_idx * cc->model->vocab_size);
}
static int32_t cuda_gpu_timeline_stats(const void *ctx, kont_gpu_timeline_stats_t *out) {
    if (!ctx || !out) return 0;
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    pthread_mutex_lock(&cc->lock); *out = cc->timeline; pthread_mutex_unlock(&cc->lock);
    return 1;
}
static void cuda_gpu_timeline_reset(void *ctx) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc) return;
    pthread_mutex_lock(&cc->lock);
    memset(&cc->timeline, 0, sizeof(cc->timeline));
    cc->tl_first_start_ms = 0.0; cc->tl_last_end_ms = 0.0; cc->tl_has_window = 0;
    if (cc->timeline_origin && cc->slots[0].stream) (void)cudaEventRecord(cc->timeline_origin, cc->slots[0].stream);
    pthread_mutex_unlock(&cc->lock);
}
static void cuda_set_wake_fd(void *ctx, int32_t wake_fd) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (cc) __atomic_store_n(&cc->wake_fd, wake_fd, __ATOMIC_RELEASE);
}
static int32_t cuda_ticket_status(void *ctx, kont_exec_ticket_t ticket) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc || ticket.backend_id != (int32_t)KONT_BACKEND_CUDA || ticket.queue_instance != cc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_CUDA_SLOTS) return -1;
    pthread_mutex_lock(&cc->lock);
    kont_cuda_slot_t *slot = &cc->slots[ticket.slot_id];
    int32_t st = (slot->in_flight && slot->ticket.submit_epoch == ticket.submit_epoch)
               ? ((cudaEventQuery(slot->done_event) == cudaSuccess) ? 1 : 0) : -1;
    pthread_mutex_unlock(&cc->lock);
    return st;
}
#endif /* KONT_CUDA_EXEC_CUH */
