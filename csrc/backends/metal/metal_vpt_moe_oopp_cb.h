/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Single-CB OOPP-1/3 Pyramidal Prefill + ATTN-1/3/4 Head-Role Epistemic Attention
 * + B<=512 Fused DynK-ExFold + 4-SG GDN Dispatcher (`REQ-EMMU-52..53`, `ADR-0097`,
 * `csrc/backends/metal/metal_vpt_moe_oopp_cb.h`).
 */

#ifndef KONT_METAL_VPT_MOE_OOPP_CB_H
#define KONT_METAL_VPT_MOE_OOPP_CB_H

#include "kont_emmu_oopp_pyramid.h"
#include "kont_emmu_ws256_fwht_lmhead.h"
#include "kont_emmu_fused_reduce_attn2.h"

typedef struct {
    uint32_t batch_tokens; uint32_t n_q_heads; uint32_t n_kv_heads; uint32_t n_blocks;
    uint32_t head_dim;     uint32_t wave_domain; uint32_t sink_blocks; uint32_t local_blocks;
    float    attn_scale;   float    score_threshold; uint32_t causal_base_pos; uint32_t flags;
    uint64_t retrieval_head_mask;
    float    theta_ulp;
    uint32_t epistemic_flags;
} kont_vpt_epistemic_attn_params_t;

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

int kont_metal_vpt_dispatch_oopp_epistemic_cb(kont_metal_vpt_moe_ctx_t *ctx,
                                              void *mtl_command_queue_opaque,
                                              uint32_t layer_start,
                                              uint32_t layer_count,
                                              uint64_t attn_layer_mask,
                                              const kont_metal_super32_attn_desc_t *attn_desc,
                                              uint64_t retrieval_head_mask,
                                              float theta_ulp,
                                              uint32_t epistemic_flags,
                                              uint64_t gdn_layer_mask,
                                              const kont_metal_gdn_wy_desc_t *gdn_desc,
                                              const kont_metal_oopp_pyramid_desc_t *oopp_desc,
                                              uint32_t batch_tokens,
                                              uint32_t top_k,
                                              uint32_t k_min,
                                              uint32_t mass_threshold_bps,
                                              uint32_t hidden_dim,
                                              uint32_t sparse_ffn_dim,
                                              uint32_t shared_ffn_dim,
                                              uint32_t shared_dtype_code,
                                              uint32_t act_kind,
                                              uint32_t add_residual,
                                              uint64_t strata_mask,
                                              uint32_t hint_gu_dtype,
                                              uint32_t hint_dn_dtype,
                                              const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                              void *buf_x_ping_opaque,
                                              void *buf_y_pong_opaque,
                                              void *buf_ids_all_layers_opaque,
                                              void *buf_wts_all_layers_opaque,
                                              void *buf_mid_opaque,
                                              uint64_t gpu_dispatch_epoch,
                                              double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !layer_descs ||
        !buf_x_ping_opaque || !buf_y_pong_opaque || !buf_ids_all_layers_opaque ||
        !buf_wts_all_layers_opaque || !buf_mid_opaque) return -1;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS) return -1;
    if (!kont_gpu_hybrid_schedule_ok(layer_count, attn_layer_mask, gdn_layer_mask)) return -1;
    if (!kont_apple_oopp_compact_ok(batch_tokens, KONT_APPLE_OOPP_COMPACT_THREADS)) return -1;
    if (!kont_apple_gdn_4sg_delta_ok(KONT_APPLE_GDN_WY_COL_STRIP, KONT_APPLE_GDN_DELTA_PARALLEL_SGS)) return -1;

    kont_dyn_topk_policy_t dkpol = { k_min, top_k, mass_threshold_bps };
    if (!kont_dyn_topk_policy_ok(&dkpol)) return -1;

    uint32_t active_bank = 0u; const kont_gpu_expert_pte_t *ptes = NULL; size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -2;

    if (!kont_gpu_vpt_full_ffn_plan_ok(batch_tokens, st.n_experts, top_k, hidden_dim,
                                       sparse_ffn_dim, shared_ffn_dim, shared_dtype_code)) return -1;
    if (!kont_gpu_fused_dynk_coalesce_b512_ok(batch_tokens, st.n_experts, top_k, k_min,
                                              mass_threshold_bps, KONT_OOPP_FUSED_B512_THREADS)) return -1;
    uint32_t worst_groups = 0u;
    if (!kont_gpu_vpt_indirect_plan_ok(st.n_experts, batch_tokens, top_k, KONT_APPLE_VPT_WS128_M,
                                       KONT_VPT_MAX_WAVE_GROUPS, KONT_VPT_MAX_WAVE_PAIRS, &worst_groups)) return -1;

    uint32_t l_toks[KONT_VPT_MAX_PIPE_LAYERS];
    uint32_t sink_toks = 0u, tail_toks = 0u, tau_fold_bps = 0u, max_fold_fanin = 4u;
    int has_exfold = 0;
    if (oopp_desc != NULL) {
        if (!kont_oopp_pyramid_plan_ok(layer_count, batch_tokens,
                                       oopp_desc->sink_tokens, oopp_desc->local_tail_tokens,
                                       oopp_desc->spine_pinned_count, oopp_desc->pyramidal_prunable_mask,
                                       oopp_desc->layer_tokens)) return -1;
        for (uint32_t l = 0u; l < layer_count; ++l) l_toks[l] = oopp_desc->layer_tokens[l];
        sink_toks = oopp_desc->sink_tokens;
        tail_toks = oopp_desc->local_tail_tokens;
        tau_fold_bps = oopp_desc->tau_fold_bps;
        max_fold_fanin = (oopp_desc->max_fold_fanin > 0u) ? oopp_desc->max_fold_fanin : 4u;
        has_exfold = (oopp_desc->exfold_table_all_layers != NULL && tau_fold_bps > 0u) ? 1 : 0;
    } else {
        for (uint32_t l = 0u; l < layer_count; ++l) l_toks[l] = batch_tokens;
    }

    int has_attn = (attn_desc != NULL && attn_layer_mask != 0ULL) ? 1 : 0;
    if (has_attn) {
        if (!attn_desc->buf_k_min_opaque || !attn_desc->buf_k_max_opaque ||
            !attn_desc->buf_meta_opaque || !attn_desc->buf_k_cache_opaque ||
            !attn_desc->buf_v_cache_opaque) return -1;
        if (!kont_gpu_super32_attn_plan_ok(attn_desc->batch_tokens, attn_desc->n_q_heads, attn_desc->n_kv_heads,
                                           attn_desc->n_blocks, KONT_GPU_SUPER32_BLK_TOKENS,
                                           attn_desc->head_dim, attn_desc->wave_domain,
                                           attn_desc->sink_blocks, attn_desc->local_blocks)) return -1;
        uint64_t eff_ret = (retrieval_head_mask != 0ULL)
            ? retrieval_head_mask
            : ((attn_desc->n_q_heads >= 64u) ? ~0ULL : ((1ULL << attn_desc->n_q_heads) - 1ULL));
        if (!kont_epistemic_attn_head_role_ok(attn_desc->n_q_heads, attn_desc->n_kv_heads,
                                              attn_desc->n_blocks, attn_desc->sink_blocks,
                                              attn_desc->local_blocks, eff_ret,
                                              (epistemic_flags & 1u) ? 1u : 0u,
                                              (epistemic_flags & 2u) ? 1u : 0u)) return -1;
        retrieval_head_mask = eff_ret;
    }

    int has_gdn = (gdn_desc != NULL && gdn_layer_mask != 0ULL) ? 1 : 0;
    if (has_gdn) {
        uint32_t ro_ev = (gdn_desc->flags & 1u) ? 1u : 0u;
        if (!gdn_desc->buf_state_opaque || !gdn_desc->buf_q_opaque || !gdn_desc->buf_k_opaque ||
            !gdn_desc->buf_v_opaque || !gdn_desc->buf_alpha_opaque || !gdn_desc->buf_beta_opaque ||
            !gdn_desc->buf_o_opaque) return -1;
        if (!kont_gpu_gdn_wy_plan_ok(gdn_desc->n_heads, gdn_desc->chunk_tokens, gdn_desc->commit_len,
                                     gdn_desc->d_k, gdn_desc->d_v, ro_ev)) return -1;
    }

    uint32_t gu_slot = (hint_gu_dtype < 4u) ? (hint_gu_dtype + 1u) : 0u;
    uint32_t dn_slot = (hint_dn_dtype < 4u) ? (hint_dn_dtype + 1u) : 0u;
    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bping = (__bridge id<MTLBuffer>)buf_x_ping_opaque;
        id<MTLBuffer> bpong = (__bridge id<MTLBuffer>)buf_y_pong_opaque;
        id<MTLBuffer> bids_all = (__bridge id<MTLBuffer>)buf_ids_all_layers_opaque;
        id<MTLBuffer> bwts_all = (__bridge id<MTLBuffer>)buf_wts_all_layers_opaque;
        id<MTLBuffer> bmid = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> bvpt = ctx->bank_bufs[active_bank];

        uint32_t pairs_max = batch_tokens * top_k;
        size_t need_out_bk  = (size_t)pairs_max * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_xnorm   = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(float);
        size_t need_xnorm_h = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_shmid   = (size_t)batch_tokens * (size_t)(shared_ffn_dim > 0u ? shared_ffn_dim : 64u) * sizeof(uint16_t);
        size_t need_shout   = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_shg     = (size_t)batch_tokens * sizeof(float);
        size_t need_logits  = (size_t)batch_tokens * (size_t)st.n_experts * sizeof(float);
        size_t need_exfold  = (size_t)layer_count * (size_t)st.n_experts * sizeof(kont_oopp_exfold_entry_t);
        if (!ctx->buf_out_bk || ctx->out_bk_cap < need_out_bk) { ctx->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared]; ctx->out_bk_cap = need_out_bk; }
        if (!ctx->buf_ffn_xnorm || ctx->ffn_xnorm_cap < need_xnorm) { ctx->buf_ffn_xnorm = [ctx->device newBufferWithLength:need_xnorm options:MTLResourceStorageModeShared]; ctx->ffn_xnorm_cap = need_xnorm; }
        if (!ctx->buf_ffn_xnorm_h || ctx->ffn_xnorm_h_cap < need_xnorm_h) { ctx->buf_ffn_xnorm_h = [ctx->device newBufferWithLength:need_xnorm_h options:MTLResourceStorageModeShared]; ctx->ffn_xnorm_h_cap = need_xnorm_h; }
        if (!ctx->buf_ffn_sh_mid || ctx->ffn_sh_mid_cap < need_shmid) { ctx->buf_ffn_sh_mid = [ctx->device newBufferWithLength:need_shmid options:MTLResourceStorageModeShared]; ctx->ffn_sh_mid_cap = need_shmid; }
        if (!ctx->buf_ffn_sh_out || ctx->ffn_sh_out_cap < need_shout) { ctx->buf_ffn_sh_out = [ctx->device newBufferWithLength:need_shout options:MTLResourceStorageModeShared]; ctx->ffn_sh_out_cap = need_shout; }
        if (!ctx->buf_ffn_sh_gate || ctx->ffn_sh_gate_cap < need_shg) { ctx->buf_ffn_sh_gate = [ctx->device newBufferWithLength:need_shg options:MTLResourceStorageModeShared]; ctx->ffn_sh_gate_cap = need_shg; }
        if (!ctx->buf_ffn_logits || ctx->ffn_logits_cap < need_logits) { ctx->buf_ffn_logits = [ctx->device newBufferWithLength:need_logits options:MTLResourceStorageModeShared]; ctx->ffn_logits_cap = need_logits; }
        if (!ctx->buf_oopp_epistemic) { ctx->buf_oopp_epistemic = [ctx->device newBufferWithLength:(512u * sizeof(float)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_spine_bits) { ctx->buf_oopp_spine_bits = [ctx->device newBufferWithLength:(16u * sizeof(uint32_t)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_orig_a) { ctx->buf_oopp_orig_a = [ctx->device newBufferWithLength:(512u * sizeof(uint32_t)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_orig_b) { ctx->buf_oopp_orig_b = [ctx->device newBufferWithLength:(512u * sizeof(uint32_t)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_kept_idx) { ctx->buf_oopp_kept_idx = [ctx->device newBufferWithLength:(512u * sizeof(uint32_t)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_exfold || ctx->oopp_exfold_cap < need_exfold) {
            ctx->buf_oopp_exfold = [ctx->device newBufferWithLength:need_exfold options:MTLResourceStorageModeShared];
            ctx->oopp_exfold_cap = need_exfold;
        }
        if (has_gdn && gdn_desc->chunk_tokens > 1u) {
            size_t need_gram = (size_t)kont_gpu_gdn_gram_scratch_bytes(gdn_desc->n_heads);
            if (!ctx->buf_gdn_gram || ctx->gdn_gram_cap < need_gram) { ctx->buf_gdn_gram = [ctx->device newBufferWithLength:need_gram options:MTLResourceStorageModeShared]; ctx->gdn_gram_cap = need_gram; }
        }
        if (!ctx->buf_ffn_layers) { ctx->buf_ffn_layers = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * sizeof(kont_metal_full_ffn_layer_desc_t)) options:MTLResourceStorageModeShared]; }
        memcpy(ctx->buf_ffn_layers.contents, layer_descs, (size_t)layer_count * sizeof(kont_metal_full_ffn_layer_desc_t));

        uint32_t *orig_init = (uint32_t *)ctx->buf_oopp_orig_a.contents;
        for (uint32_t b = 0u; b < batch_tokens; ++b) orig_init[b] = b;
        memset(ctx->buf_oopp_epistemic.contents, 0, batch_tokens * sizeof(float));
        if (oopp_desc != NULL) {
            memcpy(ctx->buf_oopp_spine_bits.contents, oopp_desc->protected_spine_bits, 16u * sizeof(uint32_t));
            if (has_exfold) memcpy(ctx->buf_oopp_exfold.contents, oopp_desc->exfold_table_all_layers, need_exfold);
        } else {
            memset(ctx->buf_oopp_spine_bits.contents, 0, 16u * sizeof(uint32_t));
        }

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA]; uint32_t n_strata = 0u;
        int rc_s = (strata_mask != 0ULL)
            ? kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, strata_mask, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata)
            : kont_emmu_gpu_vpt_collect_active_strata(ctx->vpt, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata);
        if (rc_s != 0 || n_strata == 0u) return -3;
        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) res_list[i] = (__bridge id<MTLResource>)raw_strata[i];

        static const uint32_t kGuRows[6] = { KONT_APPLE_VPT_GEMV_TG_ROWS, 32u, KONT_APPLE_VPT_WS16_N_GU, 32u, KONT_APPLE_VPT_WS64_N_GU, KONT_APPLE_VPT_WS128_N_GU };
        static const uint32_t kDnRows[6] = { KONT_APPLE_VPT_GEMV_TG_ROWS, 32u, KONT_APPLE_VPT_WS16_N_DN, 64u, KONT_APPLE_VPT_WS64_N_DN, KONT_APPLE_VPT_WS128_N_DN };
        static const uint32_t kBktThr[6] = { 128u, 128u, 128u, 128u, 256u, 256u };
        id<MTLComputePipelineState> pso_gu[6] = {
            ctx->pso_gemv_fp16_gu_m4[gu_slot], ctx->pso_amx_fp16_k64_gu_m8[gu_slot],
            ctx->pso_ws16_2bar_gu_h[gu_slot], ctx->pso_ws32_2bar_gu_h[gu_slot],
            ctx->pso_ws64_2bar_gu_h[gu_slot], ctx->pso_ws128_2bar_gu_h[gu_slot]
        };
        id<MTLComputePipelineState> pso_dn[6] = {
            ctx->pso_gemv_fp16_dn_m4[dn_slot], ctx->pso_amx_fp16_k64_dn_m8[dn_slot],
            ctx->pso_ws16_2bar_dn[dn_slot], ctx->pso_ws32_2bar_dn[dn_slot],
            ctx->pso_ws64_2bar_dn[dn_slot], ctx->pso_ws128_2bar_dn[dn_slot]
        };
        uint32_t tg_x_gu[6], tg_x_dn[6];
        for (uint32_t b = 0u; b < 6u; ++b) {
            tg_x_gu[b] = (sparse_ffn_dim + kGuRows[b] - 1u) / kGuRows[b];
            tg_x_dn[b] = (hidden_dim + kDnRows[b] - 1u) / kDnRows[b];
        }

        id<MTLBuffer> attn_bq = nil, attn_bkmin = nil, attn_bkmax = nil, attn_bmeta = nil, attn_bkc = nil, attn_bvc = nil, attn_bo = nil;
        if (has_attn) {
            if (attn_desc->buf_q_opaque) attn_bq = (__bridge id<MTLBuffer>)attn_desc->buf_q_opaque;
            if (attn_desc->buf_o_opaque) attn_bo = (__bridge id<MTLBuffer>)attn_desc->buf_o_opaque;
            attn_bkmin = (__bridge id<MTLBuffer>)attn_desc->buf_k_min_opaque;
            attn_bkmax = (__bridge id<MTLBuffer>)attn_desc->buf_k_max_opaque;
            attn_bmeta = (__bridge id<MTLBuffer>)attn_desc->buf_meta_opaque;
            attn_bkc   = (__bridge id<MTLBuffer>)attn_desc->buf_k_cache_opaque;
            attn_bvc   = (__bridge id<MTLBuffer>)attn_desc->buf_v_cache_opaque;
        }
        kont_vpt_gdn_wy_params_t gp = {0};
        id<MTLBuffer> gdn_bs = nil, gdn_bq = nil, gdn_bk = nil, gdn_bv = nil, gdn_ba = nil, gdn_bb = nil, gdn_bo = nil;
        if (has_gdn) {
            gp.n_heads = gdn_desc->n_heads; gp.chunk_tokens = gdn_desc->chunk_tokens;
            gp.commit_len = gdn_desc->commit_len; gp.d_k = gdn_desc->d_k;
            gp.d_v = gdn_desc->d_v; gp.flags = gdn_desc->flags;
            gdn_bs = (__bridge id<MTLBuffer>)gdn_desc->buf_state_opaque;
            gdn_bq = (__bridge id<MTLBuffer>)gdn_desc->buf_q_opaque;
            gdn_bk = (__bridge id<MTLBuffer>)gdn_desc->buf_k_opaque;
            gdn_bv = (__bridge id<MTLBuffer>)gdn_desc->buf_v_opaque;
            gdn_ba = (__bridge id<MTLBuffer>)gdn_desc->buf_alpha_opaque;
            gdn_bb = (__bridge id<MTLBuffer>)gdn_desc->buf_beta_opaque;
            gdn_bo = (__bridge id<MTLBuffer>)gdn_desc->buf_o_opaque;
        }

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        id<MTLBuffer> cur_in = bping, cur_out = bpong;
        id<MTLBuffer> orig_cur = ctx->buf_oopp_orig_a, orig_nxt = ctx->buf_oopp_orig_b;
        uint32_t prev_B = batch_tokens;
        int has_live_epistemic = 0;
        int stage1_fused_by_prev = 0;

        for (uint32_t li = 0u; li < layer_count; ++li) {
            uint32_t cur_B = l_toks[li];
            /* OOPP-1 On-GPU Zero-Copy AST-Protected Pyramidal Compaction (ONLY at step-down boundaries!) */
            if (li > 0u && cur_B < prev_B) {
                kont_vpt_oopp_compact_params_t ocp = { prev_B, cur_B, hidden_dim, sink_toks, tail_toks, (uint32_t)has_live_epistemic };
                [enc setComputePipelineState:ctx->pso_oopp_pyramid_select];
                [enc setBuffer:cur_in offset:0 atIndex:0];
                [enc setBuffer:ctx->buf_oopp_epistemic offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_oopp_spine_bits offset:0 atIndex:2];
                [enc setBuffer:orig_cur offset:0 atIndex:3];
                [enc setBuffer:ctx->buf_oopp_kept_idx offset:0 atIndex:4];
                [enc setBuffer:orig_nxt offset:0 atIndex:5];
                [enc setBytes:&ocp length:sizeof(ocp) atIndex:6];
                [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

                [enc setComputePipelineState:ctx->pso_oopp_pyramid_gather];
                [enc setBuffer:cur_in offset:0 atIndex:0];
                [enc setBuffer:ctx->buf_oopp_kept_idx offset:0 atIndex:1];
                [enc setBuffer:cur_out offset:0 atIndex:2];
                [enc setBytes:&ocp length:sizeof(ocp) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

                id<MTLBuffer> tmp_b = cur_in; cur_in = cur_out; cur_out = tmp_b;
                id<MTLBuffer> tmp_o = orig_cur; orig_cur = orig_nxt; orig_nxt = tmp_o;
                prev_B = cur_B;
            }

            uint32_t cur_pairs = cur_B * top_k;
            uint32_t max_bkt = kont_apple_vpt_bucket6_for_count((cur_B > KONT_APPLE_VPT_WS128_M) ? KONT_APPLE_VPT_WS128_M : cur_B);
            NSUInteger pair_off = (NSUInteger)li * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t);
            NSUInteger ids_off  = (NSUInteger)li * (NSUInteger)pairs_max * sizeof(uint32_t);
            NSUInteger wts_off  = (NSUInteger)li * (NSUInteger)pairs_max * sizeof(float);
            kont_vpt_full_ffn_params_t fp = { cur_B, top_k, hidden_dim, shared_ffn_dim, act_kind, shared_dtype_code, li, (add_residual != 0u) ? 1u : 0u };
            kont_vpt_router_params_t rp = { cur_B, st.n_experts, top_k, hidden_dim };
            int use_sh_ws128 = (cur_B >= 25u && (shared_ffn_dim & 31u) == 0u) ? 1 : 0;
            int use_sh_amx   = (!use_sh_ws128 && cur_B > 4u && (shared_ffn_dim & 63u) == 0u) ? 1 : 0;

            /* Stage 0 + Stage 1 + Stage 2A/2B:
             * When `kont_gpu_stage0_overlap_ok` holds (Layer l-1 ALREADY computed x_norm/x_norm_h/sh_gate
             * and Stage-0 buffers are 100% disjoint from FFN Stage-2A/2B), overlap:
             *   Wave A (CONCURRENT): Stage-0A (GDN-A Gram / GDN-T1 / Disjoint Attn) || Router || Shared GU
             *   -> 1 barrier ->
             *   Wave B (CONCURRENT): Stage-0B (GDN-B Sweep) || 1-TG Coalescer || Shared DN
             *   -> 1 barrier!
             * Eliminates up to 70 full-chip GPU barriers across 40L and hides GDN/Attn behind FFN! */
            uint32_t layer_is_attn = (has_attn && ((attn_layer_mask >> li) & 1ULL) != 0ULL) ? 1u : 0u;
            uint32_t layer_is_gdn  = (!layer_is_attn && has_gdn && ((gdn_layer_mask >> li) & 1ULL) != 0ULL) ? 1u : 0u;
            uint32_t attn_disjoint = (layer_is_attn && attn_bq != nil && attn_bo != nil) ? 1u : 0u;
            int overlap_stage0 = kont_gpu_stage0_overlap_ok((uint32_t)stage1_fused_by_prev, layer_is_gdn, layer_is_attn, attn_disjoint);
            int gdn_defer_sweep = 0;

            /* Dispatch Stage-0A (either sequentially with barrier, or overlapped directly into Wave A!) */
            if (layer_is_attn) {
                if (cur_B >= 8u && (attn_desc->flags & 2u) == 0u) {
                    kont_vpt_epistemic_attn_params_t eap = {
                        cur_B, attn_desc->n_q_heads, attn_desc->n_kv_heads, attn_desc->n_blocks,
                        attn_desc->head_dim, attn_desc->wave_domain, attn_desc->sink_blocks, attn_desc->local_blocks,
                        attn_desc->attn_scale, attn_desc->score_threshold, attn_desc->causal_base_pos, attn_desc->flags,
                        retrieval_head_mask, theta_ulp, epistemic_flags
                    };
                    [enc setComputePipelineState:ctx->pso_super32_epistemic_attn_amx];
                    [enc setBuffer:(attn_bq ? attn_bq : cur_in) offset:0 atIndex:0];
                    [enc setBuffer:attn_bkmin offset:0 atIndex:1]; [enc setBuffer:attn_bkmax offset:0 atIndex:2];
                    [enc setBuffer:attn_bmeta offset:0 atIndex:3]; [enc setBuffer:attn_bkc offset:0 atIndex:4];
                    [enc setBuffer:attn_bvc offset:0 atIndex:5]; [enc setBuffer:(attn_bo ? attn_bo : cur_in) offset:0 atIndex:6];
                    [enc setBuffer:ctx->buf_oopp_epistemic offset:0 atIndex:7];
                    [enc setBytes:&eap length:sizeof(eap) atIndex:8];
                    [enc dispatchThreadgroups:MTLSizeMake((cur_B + 31u) / 32u, attn_desc->n_q_heads, 1)
                        threadsPerThreadgroup:MTLSizeMake(KONT_APPLE_SUPER32_ATTN_SG_PER_TG * 32u, 1, 1)];
                    if ((epistemic_flags & 2u) != 0u) has_live_epistemic = 1;
                } else {
                    kont_vpt_super32_attn_params_t ap = {
                        cur_B, attn_desc->n_q_heads, attn_desc->n_kv_heads, attn_desc->n_blocks,
                        attn_desc->head_dim, attn_desc->wave_domain, attn_desc->sink_blocks, attn_desc->local_blocks,
                        attn_desc->attn_scale, attn_desc->score_threshold, attn_desc->causal_base_pos, attn_desc->flags
                    };
                    [enc setComputePipelineState:ctx->pso_super32_flash_attn];
                    [enc setBuffer:(attn_bq ? attn_bq : cur_in) offset:0 atIndex:0];
                    [enc setBuffer:attn_bkmin offset:0 atIndex:1]; [enc setBuffer:attn_bkmax offset:0 atIndex:2];
                    [enc setBuffer:attn_bmeta offset:0 atIndex:3]; [enc setBuffer:attn_bkc offset:0 atIndex:4];
                    [enc setBuffer:attn_bvc offset:0 atIndex:5]; [enc setBuffer:(attn_bo ? attn_bo : cur_in) offset:0 atIndex:6];
                    [enc setBytes:&ap length:sizeof(ap) atIndex:7];
                    [enc dispatchThreadgroups:MTLSizeMake(cur_B, attn_desc->n_q_heads, 1)
                        threadsPerThreadgroup:MTLSizeMake(KONT_APPLE_SUPER32_ATTN_SG_PER_TG * 32u, 1, 1)];
                }
                if (!overlap_stage0) [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            } else if (layer_is_gdn) {
                uint32_t g_ro = (gp.flags & 1u) ? 1u : 0u;
                if (kont_gpu_gdn_use_t1_fast(gp.chunk_tokens, gp.commit_len, g_ro)) {
                    [enc setComputePipelineState:ctx->pso_gdn_decode_t1];
                    [enc setBuffer:gdn_bs offset:0 atIndex:0]; [enc setBuffer:gdn_bq offset:0 atIndex:1];
                    [enc setBuffer:gdn_bk offset:0 atIndex:2]; [enc setBuffer:gdn_bv offset:0 atIndex:3];
                    [enc setBuffer:gdn_ba offset:0 atIndex:4]; [enc setBuffer:gdn_bb offset:0 atIndex:5];
                    [enc setBuffer:gdn_bo offset:0 atIndex:6]; [enc setBytes:&gp length:sizeof(gp) atIndex:7];
                    [enc dispatchThreadgroups:MTLSizeMake(gp.n_heads, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    if (!overlap_stage0) [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                } else {
                    [enc setComputePipelineState:ctx->pso_gdn_wy_gram_amx];
                    [enc setBuffer:gdn_bq offset:0 atIndex:0]; [enc setBuffer:gdn_bk offset:0 atIndex:1];
                    [enc setBuffer:gdn_ba offset:0 atIndex:2]; [enc setBuffer:ctx->buf_gdn_gram offset:0 atIndex:3];
                    [enc setBytes:&gp length:sizeof(gp) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake(gp.n_heads, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    if (overlap_stage0) {
                        gdn_defer_sweep = 1; /* GDN-B Sweep will run CONCURRENTLY in Wave B after the Wave A barrier! */
                    } else {
                        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                        [enc setComputePipelineState:ctx->pso_gdn_wy_sweep_hc];
                        [enc setBuffer:gdn_bs offset:0 atIndex:0]; [enc setBuffer:gdn_bq offset:0 atIndex:1];
                        [enc setBuffer:gdn_bk offset:0 atIndex:2]; [enc setBuffer:gdn_bv offset:0 atIndex:3];
                        [enc setBuffer:gdn_bb offset:0 atIndex:4]; [enc setBuffer:ctx->buf_gdn_gram offset:0 atIndex:5];
                        [enc setBuffer:gdn_bo offset:0 atIndex:6]; [enc setBytes:&gp length:sizeof(gp) atIndex:7];
                        [enc dispatchThreadgroups:MTLSizeMake(gp.n_heads, gp.d_v / KONT_APPLE_GDN_WY_COL_STRIP, 1)
                            threadsPerThreadgroup:MTLSizeMake(KONT_APPLE_GDN_WY_THREADS, 1, 1)];
                        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                    }
                }
            }

            /* Stage 1: RMSNorm + ShGate -> FP32 x_norm + FP16 x_norm_h (SKIPPED when fused into prev Stage 5!) */
            if (!stage1_fused_by_prev) {
                [enc setComputePipelineState:ctx->pso_rmsnorm_shgate_fp16];
                [enc setBuffer:cur_in offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:2]; [enc setBuffer:ctx->buf_ffn_xnorm_h offset:0 atIndex:3];
                [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBytes:&fp length:sizeof(fp) atIndex:5];
                [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            }

            /* Stage 2A (CONCURRENT Wave A): [Optional Stage-0A] || Router Logits || Shared Expert GU (100% disjoint!) */
            NSUInteger l_goff = (NSUInteger)li * 6u * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
            NSUInteger l_ioff = (NSUInteger)li * 6u * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments);
            NSUInteger l_poff = (NSUInteger)li * 6u * sizeof(kont_vpt_moe_params_t);
            if (cur_B <= 4u) {
                [enc setComputePipelineState:ctx->pso_router_logits_sw8];
                [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else if (kont_gpu_router_m64_fp16_ok(cur_B, st.n_experts, hidden_dim) &&
                       kont_apple_router_m64_fp16_ok(hidden_dim, 8u)) {
                [enc setComputePipelineState:ctx->pso_router_logits_amx_m64_h];
                [enc setBuffer:ctx->buf_ffn_xnorm_h offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 31u) / 32u, (cur_B + 63u) / 64u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else {
                [enc setComputePipelineState:ctx->pso_router_logits_amx];
                [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 31u) / 32u, (cur_B + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            }
            if (shared_ffn_dim > 0u) {
                if (use_sh_ws128) {
                    [enc setComputePipelineState:ctx->pso_sh_gu_ws128];
                    [enc setBuffer:ctx->buf_ffn_xnorm_h offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((shared_ffn_dim + 31u) / 32u, (cur_B + 127u) / 128u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else {
                    [enc setComputePipelineState:(use_sh_amx ? ctx->pso_sh_gu_amx : ctx->pso_sh_gu_sw8)];
                    [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:(use_sh_amx ? MTLSizeMake((shared_ffn_dim + 31u) / 32u, (cur_B + 15u) / 16u, 1)
                                                          : MTLSizeMake((shared_ffn_dim + 15u) / 16u, cur_B, 1))
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 2B (CONCURRENT Wave B): [Optional GDN-B Sweep] || 1-TG Coalescer || Shared Expert DN (fills all 16 GPU cores!) */
            if (gdn_defer_sweep) {
                [enc setComputePipelineState:ctx->pso_gdn_wy_sweep_hc];
                [enc setBuffer:gdn_bs offset:0 atIndex:0]; [enc setBuffer:gdn_bq offset:0 atIndex:1];
                [enc setBuffer:gdn_bk offset:0 atIndex:2]; [enc setBuffer:gdn_bv offset:0 atIndex:3];
                [enc setBuffer:gdn_bb offset:0 atIndex:4]; [enc setBuffer:ctx->buf_gdn_gram offset:0 atIndex:5];
                [enc setBuffer:gdn_bo offset:0 atIndex:6]; [enc setBytes:&gp length:sizeof(gp) atIndex:7];
                [enc dispatchThreadgroups:MTLSizeMake(gp.n_heads, gp.d_v / KONT_APPLE_GDN_WY_COL_STRIP, 1)
                    threadsPerThreadgroup:MTLSizeMake(KONT_APPLE_GDN_WY_THREADS, 1, 1)];
            }
            kont_vpt_fused_b512_coalesce_params_t fbp = {
                layer_start + li, st.n_experts, cur_B, top_k, k_min, mass_threshold_bps,
                hidden_dim, sparse_ffn_dim, act_kind, KONT_APPLE_VPT_WS128_M,
                tau_fold_bps, max_fold_fanin, (uint32_t)has_exfold, {0}, {0}
            };
            for (uint32_t b = 0u; b < 6u; ++b) { fbp.tg_x_gu[b] = tg_x_gu[b]; fbp.tg_x_dn[b] = tg_x_dn[b]; }
            NSUInteger exfold_off = (NSUInteger)li * (NSUInteger)st.n_experts * sizeof(kont_oopp_exfold_entry_t);
            [enc setComputePipelineState:ctx->pso_router_dynk_exfold_b512];
            [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:0];
            [enc setBuffer:ctx->buf_oopp_exfold offset:exfold_off atIndex:1];
            [enc setBuffer:ctx->buf_oopp_spine_bits offset:0 atIndex:2];
            [enc setBuffer:orig_cur offset:0 atIndex:3];
            [enc setBuffer:bids_all offset:ids_off atIndex:4]; [enc setBuffer:bwts_all offset:wts_off atIndex:5];
            [enc setBuffer:ctx->buf_bucket6_groups offset:l_goff atIndex:6];
            [enc setBuffer:ctx->buf_sorted_tok offset:pair_off atIndex:7]; [enc setBuffer:ctx->buf_sorted_bk offset:pair_off atIndex:8];
            [enc setBuffer:ctx->buf_bucket6_indirect offset:l_ioff atIndex:9]; [enc setBuffer:ctx->buf_bucket6_params offset:l_poff atIndex:10];
            [enc setBytes:&fbp length:sizeof(fbp) atIndex:11];
            [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            if (shared_ffn_dim > 0u) {
                if (use_sh_ws128) {
                    [enc setComputePipelineState:ctx->pso_sh_dn_ws128];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((hidden_dim + 63u) / 64u, (cur_B + 127u) / 128u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else {
                    [enc setComputePipelineState:(use_sh_amx ? ctx->pso_sh_dn_amx : ctx->pso_sh_dn_sw8)];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:(use_sh_amx ? MTLSizeMake((hidden_dim + 31u) / 32u, (cur_B + 15u) / 16u, 1)
                                                          : MTLSizeMake((hidden_dim + 15u) / 16u, cur_B, 1))
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 3 (CONCURRENT): ALL 6 Sparse GU Buckets (full 16 GPU cores dedicated!) */
            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * 6u + b;
                [enc setComputePipelineState:pso_gu[b]];
                [enc setBuffer:bvpt offset:0 atIndex:0];
                [enc setBuffer:((b >= 2u) ? ctx->buf_ffn_xnorm_h : ctx->buf_ffn_xnorm) offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_bucket6_groups offset:(NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t) atIndex:2];
                [enc setBuffer:ctx->buf_sorted_tok offset:pair_off atIndex:3];
                [enc setBuffer:ctx->buf_sorted_bk offset:pair_off atIndex:4];
                [enc setBuffer:bmid offset:0 atIndex:5];
                [enc setBuffer:ctx->buf_bucket6_params offset:(NSUInteger)slot * sizeof(kont_vpt_moe_params_t) atIndex:6];
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket6_indirect
                                       indirectBufferOffset:(NSUInteger)(slot * 2u) * sizeof(MTLDispatchThreadgroupsIndirectArguments)
                                      threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 4 (CONCURRENT): ALL 6 Sparse DN Buckets (full 16 GPU cores dedicated!) */
            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * 6u + b;
                [enc setComputePipelineState:pso_dn[b]];
                [enc setBuffer:bvpt offset:0 atIndex:0]; [enc setBuffer:bmid offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_bucket6_groups offset:(NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t) atIndex:2];
                [enc setBuffer:ctx->buf_sorted_bk offset:pair_off atIndex:3];
                [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:4];
                [enc setBuffer:ctx->buf_bucket6_params offset:(NSUInteger)slot * sizeof(kont_vpt_moe_params_t) atIndex:5];
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket6_indirect
                                       indirectBufferOffset:(NSUInteger)(slot * 2u + 1u) * sizeof(MTLDispatchThreadgroupsIndirectArguments)
                                      threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 5: Zero-Barrier Fused Reduce + Next-Layer Stage-1 RMSNorm/FP16/ShGate (when causally safe!) */
            uint32_t next_mut_in_place = ((li + 1u < layer_count) && has_attn &&
                                          (((attn_layer_mask >> (li + 1u)) & 1ULL) != 0ULL) &&
                                          attn_bo == nil) ? 1u : 0u;
            int can_fuse_next = ((li + 1u < layer_count) &&
                                 kont_gpu_fused_reduce_rmsnorm_ok(cur_B, l_toks[li + 1u], hidden_dim, top_k, next_mut_in_place)) ? 1 : 0;
            if (can_fuse_next) {
                [enc setComputePipelineState:ctx->pso_fused_reduce_next_rmsnorm_fp16];
                [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0]; [enc setBuffer:bwts_all offset:wts_off atIndex:1];
                [enc setBuffer:cur_in offset:0 atIndex:2]; [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:3];
                [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBuffer:cur_out offset:0 atIndex:5];
                [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:6];
                [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:7]; [enc setBuffer:ctx->buf_ffn_xnorm_h offset:0 atIndex:8];
                [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:9]; [enc setBytes:&fp length:sizeof(fp) atIndex:10];
                [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                stage1_fused_by_prev = 1;
            } else {
                [enc setComputePipelineState:ctx->pso_fused_ffn_reduce];
                [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0]; [enc setBuffer:bwts_all offset:wts_off atIndex:1];
                [enc setBuffer:cur_in offset:0 atIndex:2]; [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:3];
                [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBuffer:cur_out offset:0 atIndex:5];
                [enc setBytes:&fp length:sizeof(fp) atIndex:6];
                [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, cur_B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                stage1_fused_by_prev = 0;
            }
            if (li + 1u < layer_count) [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            (void)cur_pairs;
            id<MTLBuffer> sw = cur_in; cur_in = cur_out; cur_out = sw;
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -6;
        if (out_gpu_ms) *out_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
        return 0;
    }
}

typedef struct {
    uint32_t batch_tokens; uint32_t n_q_heads; uint32_t n_kv_heads; uint32_t n_blocks;
    uint32_t wave_domain;  uint32_t sink_blocks; uint32_t local_blocks; uint32_t flags;
    float    attn_scale;   float    beta_sigma; float theta_ulp; uint32_t _pad;
} kont_vpt_fwht_1bit_params_t;

typedef struct {
    uint32_t batch_tokens; uint32_t hidden_dim; uint32_t vocab_size; uint32_t n_valid; uint32_t dtype_code;
} kont_vpt_sparse_lm_head_params_t;

int kont_metal_vpt_dispatch_fwht_1bit_attn(kont_metal_vpt_moe_ctx_t *ctx,
                                           void *mtl_command_queue_opaque,
                                           const kont_metal_fwht_1bit_attn_desc_t *desc,
                                           uint32_t *out_skipped_blocks,
                                           double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !desc) return -1;
    if (!kont_fwht_1bit_plan_ok(256u, 32u, desc->n_blocks)) return -1;
    if (desc->batch_tokens == 0u || desc->batch_tokens > 512u || desc->n_q_heads == 0u ||
        desc->n_kv_heads == 0u || (desc->n_q_heads % desc->n_kv_heads) != 0u) return -1;
    if (!desc->buf_q_opaque || !desc->buf_q_bits_opaque || !desc->buf_k_bits_opaque ||
        !desc->buf_k_norms_opaque || !desc->buf_meta_opaque || !desc->buf_k_cache_opaque ||
        !desc->buf_v_cache_opaque || !desc->buf_o_opaque) return -1;
    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bstat = [ctx->device newBufferWithLength:sizeof(uint32_t) options:MTLResourceStorageModeShared];
        *(uint32_t *)bstat.contents = 0u;
        kont_vpt_fwht_1bit_params_t fp = {
            desc->batch_tokens, desc->n_q_heads, desc->n_kv_heads, desc->n_blocks,
            desc->wave_domain, desc->sink_blocks, desc->local_blocks, desc->flags,
            desc->attn_scale, desc->beta_sigma, desc->theta_ulp, 0u
        };
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:ctx->pso_fwht_1bit_attn_d256];
        [enc setBuffer:(__bridge id<MTLBuffer>)desc->buf_q_opaque offset:0 atIndex:0];
        [enc setBuffer:(__bridge id<MTLBuffer>)desc->buf_q_bits_opaque offset:0 atIndex:1];
        [enc setBuffer:(__bridge id<MTLBuffer>)desc->buf_k_bits_opaque offset:0 atIndex:2];
        [enc setBuffer:(__bridge id<MTLBuffer>)desc->buf_k_norms_opaque offset:0 atIndex:3];
        [enc setBuffer:(__bridge id<MTLBuffer>)desc->buf_meta_opaque offset:0 atIndex:4];
        [enc setBuffer:(__bridge id<MTLBuffer>)desc->buf_k_cache_opaque offset:0 atIndex:5];
        [enc setBuffer:(__bridge id<MTLBuffer>)desc->buf_v_cache_opaque offset:0 atIndex:6];
        [enc setBuffer:(__bridge id<MTLBuffer>)desc->buf_o_opaque offset:0 atIndex:7];
        [enc setBuffer:bstat offset:0 atIndex:8];
        [enc setBytes:&fp length:sizeof(fp) atIndex:9];
        [enc dispatchThreadgroups:MTLSizeMake(desc->batch_tokens, desc->n_q_heads, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -4;
        if (out_skipped_blocks) *out_skipped_blocks = *(const uint32_t *)bstat.contents;
        if (out_gpu_ms) *out_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
        return 0;
    }
}

int kont_metal_vpt_dispatch_sparse_lm_head(kont_metal_vpt_moe_ctx_t *ctx,
                                           void *mtl_command_queue_opaque,
                                           uint32_t batch_tokens,
                                           uint32_t hidden_dim,
                                           uint32_t vocab_size,
                                           uint32_t n_valid,
                                           uint32_t dtype_code,
                                           void *buf_x_opaque,
                                           void *buf_w_vocab_opaque,
                                           void *buf_valid_ids_opaque,
                                           void *buf_logits_out_opaque,
                                           double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !buf_x_opaque || !buf_w_vocab_opaque ||
        !buf_valid_ids_opaque || !buf_logits_out_opaque) return -1;
    if (!kont_sparse_lm_head_plan_ok(vocab_size, n_valid, hidden_dim, batch_tokens)) return -1;
    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        kont_vpt_sparse_lm_head_params_t sp = { batch_tokens, hidden_dim, vocab_size, n_valid, dtype_code };
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:ctx->pso_sparse_lm_head_q4];
        [enc setBuffer:(__bridge id<MTLBuffer>)buf_x_opaque offset:0 atIndex:0];
        [enc setBuffer:(__bridge id<MTLBuffer>)buf_w_vocab_opaque offset:0 atIndex:1];
        [enc setBuffer:(__bridge id<MTLBuffer>)buf_valid_ids_opaque offset:0 atIndex:2];
        [enc setBuffer:(__bridge id<MTLBuffer>)buf_logits_out_opaque offset:0 atIndex:3];
        [enc setBytes:&sp length:sizeof(sp) atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake((n_valid + 3u) / 4u, batch_tokens, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -4;
        if (out_gpu_ms) *out_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
        return 0;
    }
}

#endif /* KONT_METAL_VPT_MOE_OOPP_CB_H */
