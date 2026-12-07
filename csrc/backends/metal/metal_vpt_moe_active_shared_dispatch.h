/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Metal 3 Host Dispatcher Helpers for:
 *   - REQ-EMMU-80: Convergence-Compacted Active-Token Shared Expert,
 *                  Spine-Pure Disjoint Group Partitioning, and Medium-Bucket
 *                  Zero-Spill Paired-Block Block-Sparse Dispatch
 * (`csrc/backends/metal/metal_vpt_moe_active_shared_dispatch.h`).
 */

#ifndef KONT_METAL_VPT_MOE_ACTIVE_SHARED_DISPATCH_H
#define KONT_METAL_VPT_MOE_ACTIVE_SHARED_DISPATCH_H

#include "kont_emmu_active_shared_ctx_governor.h"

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
    uint32_t _pad0;
    uint32_t _pad1;
} kont_vpt_active_sh_extra_t;

static inline int kont_vpt_validate_active_shared_cfg(
    const kont_metal_megawave_dispatch_cfg_t *mc,
    uint32_t batch_tokens,
    uint32_t top_k,
    uint32_t mass_threshold_bps,
    uint32_t eff_group_cap,
    uint32_t use_compact_act,
    uint32_t *out_use_active_sh,
    uint32_t *out_use_spine_pure) {
    *out_use_active_sh = 0u; *out_use_spine_pure = 0u;
    if (!mc || use_compact_act == 0u) return 0;
    uint32_t ash = mc->enable_active_shared_compaction;
    uint32_t spp = mc->enable_spine_pure_partition;
    if (ash == 0u && spp == 0u) return 0;
    kont_active_shared_cfg_t cfg = {
        batch_tokens, top_k, mass_threshold_bps, 1u, eff_group_cap, ash, spp, 0u
    };
    if (!kont_active_shared_cfg_valid(&cfg)) return -1;
    *out_use_active_sh = ash;
    *out_use_spine_pure = spp;
    return 0;
}

static inline void kont_vpt_ensure_active_sh_scratch(id<MTLDevice> device,
                                                     kont_vpt_async_scratch_bank_t *sb,
                                                     uint32_t batch_tokens) {
    uint32_t words = 2048u * KONT_BLK_SPARSE_MAX_BLOCKS; /* b4: [0..1536), b3: [1536..2048) */
    if (!sb->buf_blk_energy || sb->blk_energy_words < words) {
        sb->buf_blk_energy = [device newBufferWithLength:(size_t)words * sizeof(uint32_t)
                                                 options:MTLResourceStorageModeShared];
        memset(sb->buf_blk_energy.contents, 0, (size_t)words * sizeof(uint32_t));
        sb->blk_energy_words = words;
    }
    if (!sb->buf_par_prot_cursors) {
        sb->buf_par_prot_cursors = [device newBufferWithLength:512u * sizeof(uint32_t)
                                                       options:MTLResourceStorageModeShared];
        memset(sb->buf_par_prot_cursors.contents, 0, 512u * sizeof(uint32_t));
    }
    if (!sb->buf_active_sh_cnt) {
        sb->buf_active_sh_cnt = [device newBufferWithLength:16u * sizeof(uint32_t)
                                                    options:MTLResourceStorageModeShared];
        memset(sb->buf_active_sh_cnt.contents, 0, 16u * sizeof(uint32_t));
    }
    if (!sb->buf_active_sh_indirect) {
        sb->buf_active_sh_indirect = [device newBufferWithLength:16u * sizeof(uint32_t)
                                                         options:MTLResourceStorageModeShared];
        memset(sb->buf_active_sh_indirect.contents, 0, 16u * sizeof(uint32_t));
    }
    uint32_t need = (batch_tokens > 0u) ? batch_tokens : 1u;
    if (!sb->buf_active_sh_toks || sb->active_sh_tok_cap < need) {
        sb->buf_active_sh_toks = [device newBufferWithLength:(size_t)need * sizeof(uint32_t)
                                                     options:MTLResourceStorageModeShared];
        sb->buf_tok_active_flag = [device newBufferWithLength:(size_t)need * sizeof(uint8_t)
                                                      options:MTLResourceStorageModeShared];
        memset(sb->buf_tok_active_flag.contents, 1, (size_t)need);
        sb->active_sh_tok_cap = need;
    }
}

/* Encodes Phase-1 (Active-Shared Compaction + Spine-Immune Joint Routing),
 * Phase-2 (Spine-Pure Disjoint Emit + Shared Indirect Args), and
 * Phase-3 (Spine-First Scatter || Active-Token Shared GU concurrently!). */
static inline void kont_vpt_encode_active_sh_coalesce_and_sh_gu(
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
    const kont_vpt_active_sh_extra_t *ax,
    const void *fp_ptr,
    size_t fp_len,
    uint32_t cur_B,
    uint32_t top_k,
    uint32_t shared_ffn_dim,
    uint32_t use_active_sh)
{
    uint32_t topk_tgs = kont_par_coalesce_topk_tgs(cur_B);
    uint32_t scat_tgs = kont_par_coalesce_scatter_tgs(cur_B, top_k);

    [enc setComputePipelineState:ctx->pso_par_coalesce_active_sh_topk_hist];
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
    [enc setBytes:ecp_ptr length:ecp_len atIndex:14];
    [enc setBytes:ax length:sizeof(*ax) atIndex:15];
    [enc dispatchThreadgroups:MTLSizeMake(topk_tgs, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(KONT_PAR_COALESCE_TG_THREADS, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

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
    [enc setBytes:ax length:sizeof(*ax) atIndex:14];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(KONT_PAR_COALESCE_TG_THREADS, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    /* Stage 2c (CONCURRENT): Phase-3 Spine-First Scatter || Indirect Active-Token Shared GU! */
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

static inline void kont_vpt_encode_shared_zerospill_active_dn(
    kont_metal_vpt_moe_ctx_t *ctx,
    id<MTLComputeCommandEncoder> enc,
    kont_vpt_async_scratch_bank_t *sb,
    const void *fp_ptr,
    size_t fp_len)
{
    [enc setComputePipelineState:ctx->pso_sh_dn_zerospill_active];
    [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:0];
    [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
    [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:2];
    [enc setBytes:fp_ptr length:fp_len atIndex:3];
    [enc setBuffer:sb->buf_active_sh_indirect offset:0 atIndex:4];
    [enc setBuffer:sb->buf_active_sh_toks offset:0 atIndex:5];
    [enc dispatchThreadgroupsWithIndirectBuffer:sb->buf_active_sh_indirect
                           indirectBufferOffset:3u * sizeof(uint32_t)
                          threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static inline void kont_vpt_encode_fused_reduce_active_sh_conv(
    kont_metal_vpt_moe_ctx_t *ctx,
    id<MTLComputeCommandEncoder> enc,
    kont_vpt_async_scratch_bank_t *sb,
    id<MTLBuffer> bwts_all,
    NSUInteger wts_off,
    id<MTLBuffer> cur_in,
    id<MTLBuffer> cur_out,
    id<MTLBuffer> orig_cur,
    const void *fp_ptr,
    size_t fp_len,
    uint32_t cur_B)
{
    [enc setComputePipelineState:ctx->pso_fused_reduce_active_sh_conv];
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
    [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static inline void kont_vpt_encode_fused_reduce_active_sh_last(
    kont_metal_vpt_moe_ctx_t *ctx,
    id<MTLComputeCommandEncoder> enc,
    kont_vpt_async_scratch_bank_t *sb,
    id<MTLBuffer> bwts_all,
    NSUInteger wts_off,
    id<MTLBuffer> cur_in,
    id<MTLBuffer> cur_out,
    const void *fp_ptr,
    size_t fp_len,
    uint32_t cur_B,
    uint32_t hidden_dim)
{
    [enc setComputePipelineState:ctx->pso_fused_ffn_reduce_active_sh];
    [enc setBuffer:sb->buf_out_bk offset:0 atIndex:0];
    [enc setBuffer:bwts_all offset:wts_off atIndex:1];
    [enc setBuffer:cur_in offset:0 atIndex:2];
    [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:3];
    [enc setBuffer:sb->buf_ffn_sh_gate offset:0 atIndex:4];
    [enc setBuffer:cur_out offset:0 atIndex:5];
    [enc setBytes:fp_ptr length:fp_len atIndex:6];
    [enc setBuffer:sb->buf_tok_active_flag offset:0 atIndex:7];
    [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, cur_B, 1)
        threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

#endif /* KONT_METAL_VPT_MOE_ACTIVE_SHARED_DISPATCH_H */
