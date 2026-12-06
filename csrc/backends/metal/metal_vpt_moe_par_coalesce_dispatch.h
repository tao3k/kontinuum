/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Metal 3 Host Dispatcher Helpers for All-Core Multi-TG Parallel
 * Epistemic Coalescing & Zero-Spill Paired-Block Shared-Expert Dispatch
 * (`REQ-EMMU-74..75`, `csrc/backends/metal/metal_vpt_moe_par_coalesce_dispatch.h`).
 */

#ifndef KONT_METAL_VPT_MOE_PAR_COALESCE_DISPATCH_H
#define KONT_METAL_VPT_MOE_PAR_COALESCE_DISPATCH_H

#include "kont_emmu_parallel_coalesce_zerospill.h"

static inline void kont_vpt_ensure_par_coalesce_scratch(id<MTLDevice> device,
                                                        kont_vpt_async_scratch_bank_t *sb) {
    if (!sb->buf_par_counts) {
        size_t sz_u32 = KONT_PAR_COALESCE_MAX_EXPERTS * sizeof(uint32_t);
        size_t sz_u16 = KONT_PAR_COALESCE_MAX_EXPERTS * sizeof(uint16_t);
        sb->buf_par_counts     = [device newBufferWithLength:sz_u32 options:MTLResourceStorageModeShared];
        sb->buf_par_prot_cnts  = [device newBufferWithLength:sz_u32 options:MTLResourceStorageModeShared];
        sb->buf_par_cursors    = [device newBufferWithLength:sz_u32 options:MTLResourceStorageModeShared];
        sb->buf_par_fold_dst   = [device newBufferWithLength:sz_u16 options:MTLResourceStorageModeShared];
        sb->buf_par_fold_scale = [device newBufferWithLength:sz_u16 options:MTLResourceStorageModeShared];
        memset(sb->buf_par_counts.contents,    0, sz_u32);
        memset(sb->buf_par_prot_cnts.contents, 0, sz_u32);
        memset(sb->buf_par_cursors.contents,   0, sz_u32);
    }
}

/* Encodes the 3-Phase All-Core Parallel Coalescer (REQ-EMMU-74) inside the
 * active concurrent command encoder, optionally overlapping Shared-Expert GU
 * during Phase 2+3 when decoupled DAG is active. */
static inline void kont_vpt_encode_par_coalesce_3phase(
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
    uint32_t cur_B,
    uint32_t top_k)
{
    uint32_t topk_tgs = kont_par_coalesce_topk_tgs(cur_B);
    uint32_t scat_tgs = kont_par_coalesce_scatter_tgs(cur_B, top_k);

    /* Phase 1 (ALL CORES): Multi-TG Top-K Softmax + Spine-Immune Bypass + Local SRAM Histogram */
    [enc setComputePipelineState:ctx->pso_par_coalesce_topk_hist];
    [enc setBuffer:sb->buf_ffn_logits offset:0 atIndex:0];
    [enc setBuffer:sb->buf_oopp_spine_bits offset:0 atIndex:1];
    [enc setBuffer:orig_cur offset:0 atIndex:2];
    [enc setBuffer:epist_cur offset:0 atIndex:3];
    [enc setBuffer:bids_all offset:ids_off atIndex:4];
    [enc setBuffer:bwts_all offset:wts_off atIndex:5];
    [enc setBuffer:sb->buf_par_counts offset:0 atIndex:6];
    [enc setBuffer:sb->buf_par_prot_cnts offset:0 atIndex:7];
    [enc setBytes:ecp_ptr length:ecp_len atIndex:8];
    [enc dispatchThreadgroups:MTLSizeMake(topk_tgs, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(KONT_PAR_COALESCE_TG_THREADS, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    /* Phase 2 (1-TG Expert-Only): ExFold-2 + 8-SG Prefix-Sum + Self-Cleaning Reset + Bucket Emit */
    [enc setComputePipelineState:ctx->pso_par_coalesce_exfold_emit];
    [enc setBuffer:active_exfold_buf offset:exfold_off atIndex:0];
    [enc setBuffer:sb->buf_par_counts offset:0 atIndex:1];
    [enc setBuffer:sb->buf_par_prot_cnts offset:0 atIndex:2];
    [enc setBuffer:sb->buf_par_cursors offset:0 atIndex:3];
    [enc setBuffer:sb->buf_par_fold_dst offset:0 atIndex:4];
    [enc setBuffer:sb->buf_par_fold_scale offset:0 atIndex:5];
    [enc setBuffer:sb->buf_bucket6_groups offset:l_goff atIndex:6];
    [enc setBuffer:sb->buf_bucket6_indirect offset:l_ioff atIndex:7];
    [enc setBuffer:sb->buf_bucket6_params offset:l_poff atIndex:8];
    [enc setBytes:ecp_ptr length:ecp_len atIndex:9];
    [enc setBuffer:slc_mask_buf offset:slc_mask_off atIndex:10];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(KONT_PAR_COALESCE_TG_THREADS, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    /* Phase 3 (ALL CORES): Multi-TG ExFold Remap + Lock-Free Pair Scatter */
    [enc setComputePipelineState:ctx->pso_par_coalesce_scatter];
    [enc setBuffer:bids_all offset:ids_off atIndex:0];
    [enc setBuffer:bwts_all offset:wts_off atIndex:1];
    [enc setBuffer:sb->buf_par_cursors offset:0 atIndex:2];
    [enc setBuffer:sb->buf_par_fold_dst offset:0 atIndex:3];
    [enc setBuffer:sb->buf_par_fold_scale offset:0 atIndex:4];
    [enc setBuffer:sb->buf_sorted_tok offset:pair_off atIndex:5];
    [enc setBuffer:sb->buf_sorted_bk offset:pair_off atIndex:6];
    [enc setBytes:ecp_ptr length:ecp_len atIndex:7];
    [enc dispatchThreadgroups:MTLSizeMake(scat_tgs, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(KONT_PAR_COALESCE_TG_THREADS, 1, 1)];
}

/* Encodes Zero-Spill Paired-Block Shared Expert GU or DN (`REQ-EMMU-75`, maxT=1024!) */
static inline void kont_vpt_encode_shared_zerospill_gu(
    kont_metal_vpt_moe_ctx_t *ctx, id<MTLComputeCommandEncoder> enc,
    kont_vpt_async_scratch_bank_t *sb, const void *fp_ptr, size_t fp_len,
    uint32_t cur_B, uint32_t shared_ffn_dim)
{
    [enc setComputePipelineState:ctx->pso_sh_gu_zerospill_paired];
    [enc setBuffer:sb->buf_ffn_xnorm_h offset:0 atIndex:0];
    [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
    [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:2];
    [enc setBytes:fp_ptr length:fp_len atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake((shared_ffn_dim + 31u) / 32u, (cur_B + 63u) / 64u, 1)
        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static inline void kont_vpt_encode_shared_zerospill_dn(
    kont_metal_vpt_moe_ctx_t *ctx, id<MTLComputeCommandEncoder> enc,
    kont_vpt_async_scratch_bank_t *sb, const void *fp_ptr, size_t fp_len,
    uint32_t cur_B, uint32_t hidden_dim)
{
    [enc setComputePipelineState:ctx->pso_sh_dn_zerospill_paired];
    [enc setBuffer:sb->buf_ffn_sh_mid offset:0 atIndex:0];
    [enc setBuffer:sb->buf_ffn_layers offset:0 atIndex:1];
    [enc setBuffer:sb->buf_ffn_sh_out offset:0 atIndex:2];
    [enc setBytes:fp_ptr length:fp_len atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake((hidden_dim + 63u) / 64u, (cur_B + 63u) / 64u, 1)
        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

#endif /* KONT_METAL_VPT_MOE_PAR_COALESCE_DISPATCH_H */
