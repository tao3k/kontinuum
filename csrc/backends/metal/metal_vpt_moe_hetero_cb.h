/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Non-Blocking Async B<=1024 Super-Wave OOPP Metal 3 Dispatcher & Await Handle
 * (`REQ-EMMU-58..59`, `ADR-0097`, `ADR-0104`, `ADR-0106`,
 * `csrc/backends/metal/metal_vpt_moe_hetero_cb.h`):
 *   - Supports `B <= 1024` super-waves (2x active tokens/expert -> collapses
 *     fragmented low-occupancy buckets into WS128!), 1-cycle register-shuffle
 *     IQ4_XS WS128, and Half-Core `WS128-Router` (`12,800 B <= 16 KiB`).
 *   - Commits ONE concurrent CB asynchronously and returns an opaque retained
 *     CB handle so Apple Silicon 8 P-Cores (`ADR-0104/0106` Q8_0 I8MM GDN +
 *     Super32 + Speculative Tree Verification) run TRUE-CONCURRENTLY on the
 *     disjoint ping-pong slot while the 16-Core Metal GPU executes pure MoE FFN!
 */

#ifndef KONT_METAL_VPT_MOE_HETERO_CB_H
#define KONT_METAL_VPT_MOE_HETERO_CB_H

#include "kont_emmu_superwave_hetero.h"

int kont_metal_vpt_dispatch_oopp_superwave_async(kont_metal_vpt_moe_ctx_t *ctx,
                                                 void *mtl_command_queue_opaque,
                                                 uint32_t layer_start,
                                                 uint32_t layer_count,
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
                                                 void **out_mtl_cb_opaque) {
    if (!ctx || !mtl_command_queue_opaque || !layer_descs || !out_mtl_cb_opaque ||
        !buf_x_ping_opaque || !buf_y_pong_opaque || !buf_ids_all_layers_opaque ||
        !buf_wts_all_layers_opaque || !buf_mid_opaque) return -1;
    *out_mtl_cb_opaque = NULL;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS) return -1;
    kont_dyn_topk_policy_t dkpol = { k_min, top_k, mass_threshold_bps };
    if (!kont_dyn_topk_policy_ok(&dkpol)) return -1;

    uint32_t active_bank = 0u; const kont_gpu_expert_pte_t *ptes = NULL; size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -2;

    if (!kont_superwave_plan_ok(batch_tokens, st.n_experts, top_k, hidden_dim, sparse_ffn_dim, KONT_APPLE_VPT_WS128_M)) return -1;

    uint32_t l_toks[KONT_VPT_MAX_PIPE_LAYERS];
    uint32_t sink_toks = 0u, tail_toks = 0u, tau_fold_bps = 0u, max_fold_fanin = 4u;
    int has_exfold = 0;
    if (oopp_desc != NULL) {
        for (uint32_t l = 0u; l < layer_count; ++l) {
            uint32_t lt = oopp_desc->layer_tokens[l];
            if (lt == 0u || lt > batch_tokens) return -1;
            if (l > 0u && lt > l_toks[l - 1u]) return -1;
            if (l > 0u && lt < l_toks[l - 1u]) {
                if (!kont_superwave_oopp_compact_ok(l_toks[l - 1u], lt, KONT_SUPERWAVE_MAX_BATCH,
                                                    oopp_desc->sink_tokens, oopp_desc->local_tail_tokens,
                                                    oopp_desc->spine_pinned_count)) return -1;
            }
            l_toks[l] = lt;
        }
        sink_toks = oopp_desc->sink_tokens; tail_toks = oopp_desc->local_tail_tokens;
        tau_fold_bps = oopp_desc->tau_fold_bps;
        max_fold_fanin = (oopp_desc->max_fold_fanin > 0u) ? oopp_desc->max_fold_fanin : 4u;
        has_exfold = (oopp_desc->exfold_table_all_layers != NULL && tau_fold_bps > 0u) ? 1 : 0;
    } else {
        for (uint32_t l = 0u; l < layer_count; ++l) l_toks[l] = batch_tokens;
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
        if (!ctx->buf_oopp_epistemic || ctx->buf_oopp_epistemic.length < 1024u * sizeof(float)) { ctx->buf_oopp_epistemic = [ctx->device newBufferWithLength:(1024u * sizeof(float)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_spine_bits || ctx->buf_oopp_spine_bits.length < 32u * sizeof(uint32_t)) { ctx->buf_oopp_spine_bits = [ctx->device newBufferWithLength:(32u * sizeof(uint32_t)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_orig_a || ctx->buf_oopp_orig_a.length < 1024u * sizeof(uint32_t)) { ctx->buf_oopp_orig_a = [ctx->device newBufferWithLength:(1024u * sizeof(uint32_t)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_orig_b || ctx->buf_oopp_orig_b.length < 1024u * sizeof(uint32_t)) { ctx->buf_oopp_orig_b = [ctx->device newBufferWithLength:(1024u * sizeof(uint32_t)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_kept_idx || ctx->buf_oopp_kept_idx.length < 1024u * sizeof(uint32_t)) { ctx->buf_oopp_kept_idx = [ctx->device newBufferWithLength:(1024u * sizeof(uint32_t)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_oopp_exfold || ctx->oopp_exfold_cap < need_exfold) { ctx->buf_oopp_exfold = [ctx->device newBufferWithLength:need_exfold options:MTLResourceStorageModeShared]; ctx->oopp_exfold_cap = need_exfold; }
        if (!ctx->buf_ffn_layers) { ctx->buf_ffn_layers = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * sizeof(kont_metal_full_ffn_layer_desc_t)) options:MTLResourceStorageModeShared]; }
        memcpy(ctx->buf_ffn_layers.contents, layer_descs, (size_t)layer_count * sizeof(kont_metal_full_ffn_layer_desc_t));

        uint32_t *orig_init = (uint32_t *)ctx->buf_oopp_orig_a.contents;
        for (uint32_t b = 0u; b < batch_tokens; ++b) orig_init[b] = b;
        memset(ctx->buf_oopp_epistemic.contents, 0, batch_tokens * sizeof(float));
        memset(ctx->buf_oopp_spine_bits.contents, 0, 32u * sizeof(uint32_t));
        if (oopp_desc != NULL) {
            memcpy(ctx->buf_oopp_spine_bits.contents, oopp_desc->protected_spine_bits, 16u * sizeof(uint32_t));
            if (has_exfold) memcpy(ctx->buf_oopp_exfold.contents, oopp_desc->exfold_table_all_layers, need_exfold);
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

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        id<MTLBuffer> cur_in = bping, cur_out = bpong;
        id<MTLBuffer> orig_cur = ctx->buf_oopp_orig_a, orig_nxt = ctx->buf_oopp_orig_b;
        uint32_t prev_B = batch_tokens;
        int stage1_fused_by_prev = 0;

        for (uint32_t li = 0u; li < layer_count; ++li) {
            uint32_t cur_B = l_toks[li];
            if (li > 0u && cur_B < prev_B) {
                kont_vpt_oopp_compact_params_t ocp = { prev_B, cur_B, hidden_dim, sink_toks, tail_toks, 0u };
                [enc setComputePipelineState:ctx->pso_oopp_pyramid_select_superwave];
                [enc setBuffer:cur_in offset:0 atIndex:0]; [enc setBuffer:ctx->buf_oopp_epistemic offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_oopp_spine_bits offset:0 atIndex:2]; [enc setBuffer:orig_cur offset:0 atIndex:3];
                [enc setBuffer:ctx->buf_oopp_kept_idx offset:0 atIndex:4]; [enc setBuffer:orig_nxt offset:0 atIndex:5];
                [enc setBytes:&ocp length:sizeof(ocp) atIndex:6];
                [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

                [enc setComputePipelineState:ctx->pso_oopp_pyramid_gather];
                [enc setBuffer:cur_in offset:0 atIndex:0]; [enc setBuffer:ctx->buf_oopp_kept_idx offset:0 atIndex:1];
                [enc setBuffer:cur_out offset:0 atIndex:2]; [enc setBytes:&ocp length:sizeof(ocp) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                id<MTLBuffer> tb = cur_in; cur_in = cur_out; cur_out = tb;
                id<MTLBuffer> to = orig_cur; orig_cur = orig_nxt; orig_nxt = to;
                prev_B = cur_B;
                stage1_fused_by_prev = 0;
            }

            uint32_t max_bkt = kont_apple_vpt_bucket6_for_count((cur_B > KONT_APPLE_VPT_WS128_M) ? KONT_APPLE_VPT_WS128_M : cur_B);
            NSUInteger pair_off = (NSUInteger)li * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t);
            NSUInteger ids_off  = (NSUInteger)li * (NSUInteger)pairs_max * sizeof(uint32_t);
            NSUInteger wts_off  = (NSUInteger)li * (NSUInteger)pairs_max * sizeof(float);
            kont_vpt_full_ffn_params_t fp = { cur_B, top_k, hidden_dim, shared_ffn_dim, act_kind, shared_dtype_code, li, (add_residual != 0u) ? 1u : 0u };
            kont_vpt_router_params_t rp = { cur_B, st.n_experts, top_k, hidden_dim };
            int use_sh_ws128 = (cur_B >= 25u && (shared_ffn_dim & 31u) == 0u) ? 1 : 0;
            int use_sh_amx   = (!use_sh_ws128 && cur_B > 4u && (shared_ffn_dim & 63u) == 0u) ? 1 : 0;

            if (!stage1_fused_by_prev) {
                [enc setComputePipelineState:ctx->pso_rmsnorm_shgate_fp16];
                [enc setBuffer:cur_in offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:2]; [enc setBuffer:ctx->buf_ffn_xnorm_h offset:0 atIndex:3];
                [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBytes:&fp length:sizeof(fp) atIndex:5];
                [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            }

            /* Wave A (CONCURRENT): WS128-Router || Shared Expert GU */
            NSUInteger l_goff = (NSUInteger)li * 6u * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
            NSUInteger l_ioff = (NSUInteger)li * 6u * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments);
            NSUInteger l_poff = (NSUInteger)li * 6u * sizeof(kont_vpt_moe_params_t);
            if (kont_superwave_router_ws_ok(cur_B, st.n_experts, hidden_dim, 128u, 32u) &&
                kont_apple_router_ws_ok(hidden_dim, 128u, 32u, 32u, 40u, 8u)) {
                [enc setComputePipelineState:ctx->pso_router_logits_ws_h];
                [enc setBuffer:ctx->buf_ffn_xnorm_h offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 31u) / 32u, (cur_B + 127u) / 128u, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (cur_B > 4u) {
                [enc setComputePipelineState:ctx->pso_router_logits_amx];
                [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 31u) / 32u, (cur_B + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else {
                [enc setComputePipelineState:ctx->pso_router_logits_sw8];
                [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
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

            /* Wave B (CONCURRENT): 1-TG B<=1024 Coalescer || Shared Expert DN */
            kont_vpt_fused_b512_coalesce_params_t fbp = {
                layer_start + li, st.n_experts, cur_B, top_k, k_min, mass_threshold_bps,
                hidden_dim, sparse_ffn_dim, act_kind, KONT_APPLE_VPT_WS128_M,
                tau_fold_bps, max_fold_fanin, (uint32_t)has_exfold, {0}, {0}
            };
            for (uint32_t b = 0u; b < 6u; ++b) { fbp.tg_x_gu[b] = tg_x_gu[b]; fbp.tg_x_dn[b] = tg_x_dn[b]; }
            NSUInteger exfold_off = (NSUInteger)li * (NSUInteger)st.n_experts * sizeof(kont_oopp_exfold_entry_t);
            [enc setComputePipelineState:ctx->pso_router_dynk_exfold_b512];
            [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:0]; [enc setBuffer:ctx->buf_oopp_exfold offset:exfold_off atIndex:1];
            [enc setBuffer:ctx->buf_oopp_spine_bits offset:0 atIndex:2]; [enc setBuffer:orig_cur offset:0 atIndex:3];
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

            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * 6u + b;
                [enc setComputePipelineState:pso_gu[b]];
                [enc setBuffer:bvpt offset:0 atIndex:0];
                [enc setBuffer:((b >= 2u) ? ctx->buf_ffn_xnorm_h : ctx->buf_ffn_xnorm) offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_bucket6_groups offset:(NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t) atIndex:2];
                [enc setBuffer:ctx->buf_sorted_tok offset:pair_off atIndex:3]; [enc setBuffer:ctx->buf_sorted_bk offset:pair_off atIndex:4];
                [enc setBuffer:bmid offset:0 atIndex:5]; [enc setBuffer:ctx->buf_bucket6_params offset:(NSUInteger)slot * sizeof(kont_vpt_moe_params_t) atIndex:6];
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket6_indirect indirectBufferOffset:(NSUInteger)(slot * 2u) * sizeof(MTLDispatchThreadgroupsIndirectArguments) threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * 6u + b;
                [enc setComputePipelineState:pso_dn[b]];
                [enc setBuffer:bvpt offset:0 atIndex:0]; [enc setBuffer:bmid offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_bucket6_groups offset:(NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t) atIndex:2];
                [enc setBuffer:ctx->buf_sorted_bk offset:pair_off atIndex:3]; [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:4];
                [enc setBuffer:ctx->buf_bucket6_params offset:(NSUInteger)slot * sizeof(kont_vpt_moe_params_t) atIndex:5];
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket6_indirect indirectBufferOffset:(NSUInteger)(slot * 2u + 1u) * sizeof(MTLDispatchThreadgroupsIndirectArguments) threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            int can_fuse_next = ((li + 1u < layer_count) && cur_B == l_toks[li + 1u] && hidden_dim >= 256u && hidden_dim <= 4096u && (hidden_dim & 31u) == 0u) ? 1 : 0;
            if (can_fuse_next) {
                [enc setComputePipelineState:ctx->pso_fused_reduce_next_rmsnorm_fp16];
                [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0]; [enc setBuffer:bwts_all offset:wts_off atIndex:1];
                [enc setBuffer:cur_in offset:0 atIndex:2]; [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:3];
                [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBuffer:cur_out offset:0 atIndex:5];
                [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:6]; [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:7];
                [enc setBuffer:ctx->buf_ffn_xnorm_h offset:0 atIndex:8]; [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:9];
                [enc setBytes:&fp length:sizeof(fp) atIndex:10];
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
            id<MTLBuffer> sw = cur_in; cur_in = cur_out; cur_out = sw;
        }
        [enc endEncoding];
        [cb commit]; /* NON-BLOCKING ASYNC COMMIT -> CPU P-Cores run Stage-0 on disjoint slot concurrently! */
        *out_mtl_cb_opaque = (__bridge_retained void *)cb;
        return 0;
    }
}

int kont_metal_vpt_await_cb(void *mtl_cb_opaque, double *out_gpu_ms) {
    if (!mtl_cb_opaque) return -1;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = (__bridge_transfer id<MTLCommandBuffer>)mtl_cb_opaque;
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -6;
        if (out_gpu_ms) *out_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
        return 0;
    }
}

#endif /* KONT_METAL_VPT_MOE_HETERO_CB_H */
