/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Metal 3 Host Dispatcher Helpers for Continuous Convergence-Modulated
 * Graded-K Budgeting (`REQ-EMMU-78`) and Same-Layer Activation-Energy
 * Block-Sparse Down-Projection (`REQ-EMMU-79`,
 * `csrc/backends/metal/metal_vpt_moe_graded_sparse_dispatch.h`).
 */

#ifndef KONT_METAL_VPT_MOE_GRADED_SPARSE_DISPATCH_H
#define KONT_METAL_VPT_MOE_GRADED_SPARSE_DISPATCH_H

#include "kont_emmu_graded_k_block_sparse.h"

typedef struct {
    uint32_t conv_tau_bps;
    uint32_t max_skip_streak;
    uint32_t min_warmup_layers;
    uint32_t layer_local_idx;
    uint32_t graded_ceil_bps;
    uint32_t graded_floor;
    uint32_t blk_energy_words;
    uint32_t _pad0;
} kont_vpt_graded_coalesce_extra_t;

typedef struct {
    uint32_t energy_mass_bps;
    uint32_t min_active_blocks;
    uint32_t is_audit_mode;
    uint32_t max_blocks_stride;
} kont_vpt_dn_blk_sparse_params_t;

static inline int kont_vpt_validate_graded_blk_sparse_cfg(
    const kont_metal_megawave_dispatch_cfg_t *mc,
    uint32_t top_k,
    uint32_t conv_tau_bps,
    uint32_t sparse_ffn_dim,
    uint32_t use_compact_act,
    uint32_t *out_graded_ceil,
    uint32_t *out_graded_floor,
    uint32_t *out_dn_mass_bps,
    uint32_t *out_dn_min_blk,
    uint32_t *out_use_graded_sparse,
    uint32_t *out_use_blk_sparse_dn) {
    *out_graded_ceil = 0u; *out_graded_floor = 0u;
    *out_dn_mass_bps = 0u; *out_dn_min_blk = 1u;
    *out_use_graded_sparse = 0u; *out_use_blk_sparse_dn = 0u;
    if (!mc || use_compact_act == 0u) return 0;
    uint32_t gc = mc->graded_k_ceil_bps, gf = mc->graded_k_floor;
    if (gc != 0u || gf != 0u) {
        if (!kont_graded_k_cfg_valid(top_k, conv_tau_bps, gc, gf, 1u)) return -1;
        *out_graded_ceil = gc; *out_graded_floor = gf;
    }
    uint32_t dm = mc->dn_block_energy_mass_bps;
    uint32_t dmin = (mc->dn_min_active_blocks > 0u) ? mc->dn_min_active_blocks : 1u;
    uint32_t nk64 = sparse_ffn_dim >> 6u;
    if (dm != 0u) {
        if (!kont_blk_sparse_dn_cfg_valid(nk64, dm, dmin)) return -1;
        *out_dn_mass_bps = dm; *out_dn_min_blk = dmin;
        if (dm < KONT_BLK_SPARSE_FULL_MASS_BPS) *out_use_blk_sparse_dn = 1u;
    }
    if ((gc != 0u && gf != 0u) || *out_use_blk_sparse_dn != 0u) *out_use_graded_sparse = 1u;
    return 0;
}

static inline void kont_vpt_ensure_blk_sparse_scratch(id<MTLDevice> device,
                                                      kont_vpt_async_scratch_bank_t *sb) {
    uint32_t words = 1536u * KONT_BLK_SPARSE_MAX_BLOCKS;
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
}

/* Encodes the 3-Phase All-Core Parallel Coalescer with Continuous Graded-K
 * Budgeting (`REQ-EMMU-78`) and Zero-Cost Parallel K64 Energy Buffer Clear. */
static inline void kont_vpt_encode_graded_par_coalesce_3phase(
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
    const kont_vpt_graded_coalesce_extra_t *gx,
    uint32_t cur_B,
    uint32_t top_k)
{
    uint32_t topk_tgs = kont_par_coalesce_topk_tgs(cur_B);
    uint32_t scat_tgs = kont_par_coalesce_scatter_tgs(cur_B, top_k);

    [enc setComputePipelineState:ctx->pso_par_coalesce_graded_topk_hist];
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
    [enc setBytes:ecp_ptr length:ecp_len atIndex:11];
    [enc setBytes:gx length:sizeof(*gx) atIndex:12];
    [enc dispatchThreadgroups:MTLSizeMake(topk_tgs, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(KONT_PAR_COALESCE_TG_THREADS, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    [enc setComputePipelineState:ctx->pso_par_coalesce_spine_emit];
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
}

#endif /* KONT_METAL_VPT_MOE_GRADED_SPARSE_DISPATCH_H */
