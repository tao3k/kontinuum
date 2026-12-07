/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Metal 3 Host Dispatcher Helpers for:
 *   - REQ-EMMU-82: Closed-Loop Convergence-Novelty Pyramidal Compaction
 *   - REQ-EMMU-83: Shared-Gate Adaptive Token Compaction, Warmup-Safe
 *                  Non-Spine Router-Mass & Compact-Bucket Block-Sparse Execution
 *   - Extracted Online ExFold SLC Update Helper (modularity <= 800 lines)
 * (`csrc/backends/metal/metal_vpt_moe_conv_pyramid_dispatch.h`).
 */

#ifndef KONT_METAL_VPT_MOE_CONV_PYRAMID_DISPATCH_H
#define KONT_METAL_VPT_MOE_CONV_PYRAMID_DISPATCH_H

#include "kont_emmu_conv_pyramid_gate_compact.h"
#include "kont_emmu_online_exfold_slc.h"

typedef struct {
    uint32_t conv_tau_bps;
    uint32_t max_skip_streak;
    uint32_t min_warmup_layers;
    uint32_t layer_local_idx;
    uint32_t graded_ceil_bps;
    uint32_t graded_floor;
    uint32_t blk_energy_words;
    uint32_t enable_active_sh;
    uint32_t enable_spine_pure;
    uint32_t shared_ffn_dim;
    uint32_t sh_gate_skip_tau_bps;
    uint32_t warmup_mass_bps;
    uint32_t warmup_k_floor;
    uint32_t enable_compact_blk_sparse;
    uint32_t _pad0;
    uint32_t _pad1;
} kont_vpt_conv_gate_extra_t;

typedef struct {
    uint32_t layer_start; uint32_t layer_count; uint32_t n_experts; uint32_t pairs_per_layer;
    uint32_t max_slc_pinned; uint32_t decay_bps; uint32_t min_ema_promote_q8; uint32_t _pad;
} kont_vpt_slc_ema_params_t;

typedef struct {
    uint32_t layer_count; uint32_t n_experts; uint32_t hidden_dim; uint32_t max_slc_pinned;
    uint32_t min_cos_bps; uint32_t _pad0; uint32_t _pad1; uint32_t _pad2;
} kont_vpt_online_exfold_params_t;

static inline int kont_vpt_validate_conv_pyramid_gate_cfg(
    const kont_metal_megawave_dispatch_cfg_t *mc,
    uint32_t top_k,
    uint32_t use_compact_act,
    uint32_t *out_sh_gate_tau,
    uint32_t *out_warmup_mass,
    uint32_t *out_warmup_k_floor,
    uint32_t *out_compact_b2_sp,
    uint32_t *out_conv_pyr_radix,
    uint32_t *out_use_req82_83)
{
    *out_sh_gate_tau = 0u; *out_warmup_mass = 0u; *out_warmup_k_floor = top_k;
    *out_compact_b2_sp = 0u; *out_conv_pyr_radix = 0u; *out_use_req82_83 = 0u;
    if (!mc || use_compact_act == 0u) return 0;
    uint32_t sg_tau = mc->sh_gate_skip_tau_bps;
    uint32_t wm_bps = mc->warmup_mass_bps;
    uint32_t wm_flr = mc->warmup_k_floor;
    uint32_t c_b2   = mc->enable_compact_bucket_blk_sparse;
    uint32_t c_pyr  = mc->enable_conv_novelty_pyramid;
    if (c_pyr > 1u) return -1;
    if (sg_tau == 0u && wm_bps == 0u && c_b2 == 0u && c_pyr == 0u) return 0;
    if (wm_bps != 0u && wm_bps < KONT_CONV_PYR_BPS_SCALE && wm_flr == 0u) {
        wm_flr = (top_k >= 4u) ? 4u : top_k;
    }
    kont_sh_gate_warmup_cfg_t gcfg = { top_k, sg_tau, wm_bps, wm_flr, c_b2, 0u };
    if (!kont_sh_gate_warmup_cfg_valid(&gcfg)) return -1;
    *out_sh_gate_tau = sg_tau;
    *out_warmup_mass = wm_bps;
    *out_warmup_k_floor = (wm_flr > 0u) ? wm_flr : top_k;
    *out_compact_b2_sp = c_b2;
    *out_conv_pyr_radix = c_pyr;
    *out_use_req82_83 = 1u;
    return 0;
}

static inline void kont_vpt_ensure_conv_pyramid_scratch(id<MTLDevice> device,
                                                        kont_vpt_async_scratch_bank_t *sb,
                                                        uint32_t batch_tokens) {
    kont_vpt_ensure_active_sh_scratch(device, sb, batch_tokens);
    /* Expand blk_energy to 2,560 * 16 words: b4 [0..1536), b3 [1536..2048), b2 [2048..2560) */
    uint32_t words = KONT_COMPACT_BLK_ENERGY_TOTAL_SLOTS * KONT_BLK_SPARSE_MAX_BLOCKS;
    if (!sb->buf_blk_energy || sb->blk_energy_words < words) {
        sb->buf_blk_energy = [device newBufferWithLength:(size_t)words * sizeof(uint32_t)
                                                 options:MTLResourceStorageModeShared];
        memset(sb->buf_blk_energy.contents, 0, (size_t)words * sizeof(uint32_t));
        sb->blk_energy_words = words;
    }
}

static inline void kont_vpt_encode_conv_gate_coalesce_and_sh_gu(
    kont_metal_vpt_moe_ctx_t *ctx,
    id<MTLComputeCommandEncoder> enc,
    kont_vpt_async_scratch_bank_t *sb,
    id<MTLBuffer> active_exfold_buf,
    NSUInteger exfold_off,
    id<MTLBuffer> orig_cur,
    id<MTLBuffer> epist_cur,
    id<MTLBuffer> bids_all,
    NSUInteger ids_off,
    id<MTLBuffer> bwts_all,
    NSUInteger wts_off,
    NSUInteger l_goff,
    NSUInteger pair_off,
    NSUInteger l_ioff,
    NSUInteger l_poff,
    id<MTLBuffer> slc_mask_buf,
    NSUInteger slc_mask_off,
    const void *ecp_ptr,
    size_t ecp_len,
    const kont_vpt_conv_gate_extra_t *gx,
    const void *fp_ptr,
    size_t fp_len,
    uint32_t cur_B,
    uint32_t top_k,
    uint32_t shared_ffn_dim,
    uint32_t use_active_sh)
{
    uint32_t topk_tgs = kont_par_coalesce_topk_tgs(cur_B);
    uint32_t scat_tgs = kont_par_coalesce_scatter_tgs(cur_B, top_k);

    [enc setComputePipelineState:ctx->pso_par_coalesce_conv_gate_topk_hist];
    [enc setBuffer:sb->buf_ffn_logits offset:0 atIndex:0];
    [enc setBuffer:sb->buf_oopp_spine_bits offset:0 atIndex:1];
    [enc setBuffer:orig_cur offset:0 atIndex:2];
    [enc setBuffer:epist_cur offset:0 atIndex:3];
    [enc setBuffer:sb->buf_conv_scores offset:0 atIndex:4];
    [enc setBuffer:sb->buf_conv_streak offset:0 atIndex:5];
    [enc setBuffer:bids_all offset:ids_off atIndex:6];
    [enc setBuffer:bwts_all offset:wts_off atIndex:7];
    [enc setBuffer:sb->buf_par_counts offset:0 atIndex:8];
    [enc setBuffer:sb->buf_par_prot_cnts offset:0 atIndex:9];
    [enc setBuffer:sb->buf_blk_energy offset:0 atIndex:10];
    [enc setBuffer:sb->buf_active_sh_cnt offset:0 atIndex:11];
    [enc setBuffer:sb->buf_active_sh_toks offset:0 atIndex:12];
    [enc setBuffer:sb->buf_tok_active_flag offset:0 atIndex:13];
    [enc setBuffer:sb->buf_ffn_sh_gate offset:0 atIndex:14];
    [enc setBytes:ecp_ptr length:ecp_len atIndex:15];
    [enc setBytes:gx length:sizeof(*gx) atIndex:16];
    [enc dispatchThreadgroups:MTLSizeMake(topk_tgs, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(KONT_PAR_COALESCE_TG_THREADS, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_vpt_active_sh_extra_t ax = {
        gx->conv_tau_bps, gx->max_skip_streak, gx->min_warmup_layers, gx->layer_local_idx,
        gx->graded_ceil_bps, gx->graded_floor, gx->blk_energy_words, gx->enable_active_sh,
        gx->enable_spine_pure, gx->shared_ffn_dim, 0u, 0u
    };
    [enc setComputePipelineState:ctx->pso_par_coalesce_spine_pure_emit];
    [enc setBuffer:active_exfold_buf offset:exfold_off atIndex:0];
    [enc setBuffer:sb->buf_par_counts offset:0 atIndex:1];
    [enc setBuffer:sb->buf_par_prot_cnts offset:0 atIndex:2];
    [enc setBuffer:sb->buf_par_cursors offset:0 atIndex:3];
    [enc setBuffer:sb->buf_par_prot_cursors offset:0 atIndex:4];
    [enc setBuffer:sb->buf_par_fold_dst offset:0 atIndex:5];
    [enc setBuffer:sb->buf_par_fold_scale offset:0 atIndex:6];
    [enc setBuffer:sb->buf_bucket6_groups offset:l_goff atIndex:7];
    [enc setBuffer:sb->buf_bucket6_indirect offset:l_ioff atIndex:8];
    [enc setBuffer:sb->buf_bucket6_params offset:l_poff atIndex:9];
    [enc setBytes:ecp_ptr length:ecp_len atIndex:10];
    [enc setBuffer:slc_mask_buf offset:slc_mask_off atIndex:11];
    [enc setBuffer:sb->buf_active_sh_cnt offset:0 atIndex:12];
    [enc setBuffer:sb->buf_active_sh_indirect offset:0 atIndex:13];
    [enc setBytes:&ax length:sizeof(ax) atIndex:14];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(KONT_PAR_COALESCE_TG_THREADS, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    [enc setComputePipelineState:ctx->pso_par_coalesce_spine_scatter];
    [enc setBuffer:bids_all offset:ids_off atIndex:0];
    [enc setBuffer:bwts_all offset:wts_off atIndex:1];
    [enc setBuffer:sb->buf_par_cursors offset:0 atIndex:2];
    [enc setBuffer:sb->buf_par_prot_cursors offset:0 atIndex:3];
    [enc setBuffer:sb->buf_par_fold_dst offset:0 atIndex:4];
    [enc setBuffer:sb->buf_par_fold_scale offset:0 atIndex:5];
    [enc setBuffer:sb->buf_oopp_spine_bits offset:0 atIndex:6];
    [enc setBuffer:orig_cur offset:0 atIndex:7];
    [enc setBuffer:sb->buf_sorted_tok offset:pair_off atIndex:8];
    [enc setBuffer:sb->buf_sorted_bk offset:pair_off atIndex:9];
    [enc setBytes:ecp_ptr length:ecp_len atIndex:10];
    [enc dispatchThreadgroups:MTLSizeMake(scat_tgs, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(KONT_PAR_COALESCE_TG_THREADS, 1, 1)];

    if (shared_ffn_dim > 0u && use_active_sh != 0u) {
        [enc setComputePipelineState:ctx->pso_sh_gu_zerospill_active];
        [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:0];
        [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
        [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:2];
        [enc setBytes:fp_ptr length:fp_len atIndex:3];
        [enc setBuffer:sb->buf_active_sh_indirect offset:0 atIndex:4];
        [enc setBuffer:sb->buf_active_sh_toks offset:0 atIndex:5];
        [enc dispatchThreadgroupsWithIndirectBuffer:sb->buf_active_sh_indirect
                               indirectBufferOffset:0
                              threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }
}

static inline void kont_vpt_encode_fused_reduce_gate_conv(
    kont_metal_vpt_moe_ctx_t *ctx, id<MTLComputeCommandEncoder> enc,
    kont_vpt_async_scratch_bank_t *sb, id<MTLBuffer> bwts_all, NSUInteger wts_off,
    id<MTLBuffer> cur_in, id<MTLBuffer> cur_out, id<MTLBuffer> orig_cur,
    const void *fp_ptr, size_t fp_len, uint32_t cur_B)
{
    [enc setComputePipelineState:ctx->pso_fused_reduce_gate_conv];
    [enc setBuffer:sb->buf_out_bk offset:0 atIndex:0];
    [enc setBuffer:bwts_all offset:wts_off atIndex:1];
    [enc setBuffer:cur_in offset:0 atIndex:2];
    [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:3];
    [enc setBuffer:sb->buf_ffn_sh_gate offset:0 atIndex:4];
    [enc setBuffer:cur_out offset:0 atIndex:5];
    [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:6];
    [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:7];
    [enc setBuffer:sb->buf_ffn_sh_gate offset:0 atIndex:8];
    [enc setBuffer:sb->buf_conv_scores offset:0 atIndex:9];
    [enc setBuffer:orig_cur offset:0 atIndex:10];
    [enc setBytes:fp_ptr length:fp_len atIndex:11];
    [enc setBuffer:sb->buf_tok_active_flag offset:0 atIndex:12];
    [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static inline void kont_vpt_encode_fused_reduce_gate_boundary_conv(
    kont_metal_vpt_moe_ctx_t *ctx, id<MTLComputeCommandEncoder> enc,
    kont_vpt_async_scratch_bank_t *sb, id<MTLBuffer> bwts_all, NSUInteger wts_off,
    id<MTLBuffer> cur_in, id<MTLBuffer> cur_out, id<MTLBuffer> orig_cur,
    const void *fp_ptr, size_t fp_len, uint32_t cur_B)
{
    [enc setComputePipelineState:ctx->pso_fused_reduce_gate_boundary_conv];
    [enc setBuffer:sb->buf_out_bk offset:0 atIndex:0];
    [enc setBuffer:bwts_all offset:wts_off atIndex:1];
    [enc setBuffer:cur_in offset:0 atIndex:2];
    [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:3];
    [enc setBuffer:sb->buf_ffn_sh_gate offset:0 atIndex:4];
    [enc setBuffer:cur_out offset:0 atIndex:5];
    [enc setBuffer:sb->buf_conv_scores offset:0 atIndex:6];
    [enc setBuffer:orig_cur offset:0 atIndex:7];
    [enc setBytes:fp_ptr length:fp_len atIndex:8];
    [enc setBuffer:sb->buf_tok_active_flag offset:0 atIndex:9];
    [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

int kont_metal_vpt_online_exfold_slc_update(kont_metal_vpt_moe_ctx_t *ctx,
                                            void *mtl_command_queue_opaque,
                                            uint32_t layer_start,
                                            uint32_t layer_count,
                                            uint32_t hidden_dim,
                                            uint32_t pairs_per_layer,
                                            const kont_metal_full_ffn_layer_desc_t *layer_descs,
                                            void *buf_ids_all_layers_opaque,
                                            const kont_metal_online_exfold_slc_cfg_t *cfg,
                                            double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !layer_descs || !buf_ids_all_layers_opaque || !cfg) return -1;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS || hidden_dim == 0u || (hidden_dim & 3u) != 0u) return -1;
    if (!kont_slc_hot_set_budget_ok(cfg->max_slc_pinned, cfg->expert_bytes,
                                    cfg->slc_budget_bytes, cfg->slc_total_bytes, 1u)) return -1;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers || st.n_experts == 0u || st.n_experts > KONT_ONLINE_EXFOLD_MAX_EXPERTS) return -2;
    if (cfg->min_cos_bps == 0u || cfg->min_cos_bps > KONT_ONLINE_EXFOLD_BPS_SCALE) return -1;

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bids = (__bridge id<MTLBuffer>)buf_ids_all_layers_opaque;
        size_t need_ema = (size_t)layer_count * (size_t)st.n_experts * sizeof(uint32_t);
        size_t need_exf = (size_t)layer_count * (size_t)st.n_experts * sizeof(kont_oopp_exfold_entry_t);
        if (!ctx->buf_slc_ema_q8 || ctx->slc_ema_cap < need_ema) {
            ctx->buf_slc_ema_q8   = [ctx->device newBufferWithLength:need_ema options:MTLResourceStorageModeShared];
            ctx->buf_slc_hot_ids  = [ctx->device newBufferWithLength:(size_t)layer_count * 64u * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            ctx->buf_slc_hot_cnt  = [ctx->device newBufferWithLength:(size_t)layer_count * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            ctx->buf_slc_hot_mask = [ctx->device newBufferWithLength:(size_t)layer_count * 16u * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            memset(ctx->buf_slc_ema_q8.contents, 0, need_ema);
            memset(ctx->buf_slc_hot_cnt.contents, 0, (size_t)layer_count * sizeof(uint32_t));
            memset(ctx->buf_slc_hot_mask.contents, 0, (size_t)layer_count * 16u * sizeof(uint32_t));
            ctx->slc_ema_cap = need_ema;
        }
        if (!ctx->buf_online_exfold_tbl || ctx->online_exfold_cap < need_exf) {
            ctx->buf_online_exfold_tbl = [ctx->device newBufferWithLength:need_exf options:MTLResourceStorageModeShared];
            memset(ctx->buf_online_exfold_tbl.contents, 0, need_exf);
            ctx->online_exfold_cap = need_exf;
        }
        if (!ctx->buf_ffn_layers) {
            ctx->buf_ffn_layers = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * sizeof(kont_metal_full_ffn_layer_desc_t)) options:MTLResourceStorageModeShared];
        }
        memcpy(ctx->buf_ffn_layers.contents, layer_descs, (size_t)layer_count * sizeof(kont_metal_full_ffn_layer_desc_t));

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA]; uint32_t n_strata = 0u;
        if (kont_emmu_gpu_vpt_collect_active_strata(ctx->vpt, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata) != 0 || n_strata == 0u) return -3;
        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) res_list[i] = (__bridge id<MTLResource>)raw_strata[i];

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (!enc) return -4;
        [enc useResources:res_list count:n_strata usage:MTLResourceUsageRead];

        kont_vpt_slc_ema_params_t ep = {
            layer_start, layer_count, st.n_experts, pairs_per_layer,
            cfg->max_slc_pinned, cfg->decay_bps, cfg->min_ema_promote_q8, 0u
        };
        [enc setComputePipelineState:ctx->pso_slc_hot_ema_update];
        [enc setBuffer:bids offset:0 atIndex:0];
        [enc setBuffer:ctx->buf_slc_ema_q8 offset:0 atIndex:1];
        [enc setBuffer:ctx->buf_slc_hot_ids offset:0 atIndex:2];
        [enc setBuffer:ctx->buf_slc_hot_cnt offset:0 atIndex:3];
        [enc setBuffer:ctx->buf_slc_hot_mask offset:0 atIndex:4];
        [enc setBytes:&ep length:sizeof(ep) atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(layer_count, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        if (cfg->refresh_centroid != 0u) {
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            kont_vpt_online_exfold_params_t op = {
                layer_count, st.n_experts, hidden_dim, cfg->max_slc_pinned, cfg->min_cos_bps, 0u, 0u, 0u
            };
            [enc setComputePipelineState:ctx->pso_online_exfold_centroid];
            [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:0];
            [enc setBuffer:ctx->buf_slc_hot_ids offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_slc_hot_cnt offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_slc_hot_mask offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_online_exfold_tbl offset:0 atIndex:4];
            [enc setBytes:&op length:sizeof(op) atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake(st.n_experts, layer_count, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -6;
        if (cfg->refresh_centroid != 0u) ctx->online_exfold_ready = 1u;
        if (out_gpu_ms) *out_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
        return 0;
    }
}

#endif /* KONT_METAL_VPT_MOE_CONV_PYRAMID_DISPATCH_H */
