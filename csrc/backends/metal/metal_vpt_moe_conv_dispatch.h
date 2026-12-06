/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Metal 3 Host Dispatcher Helpers for Online Self-Measured Residual-
 * Convergence Epistemic Depth-Skip & Unified Compact-Activation Zero-Dead-Write
 * FFN Pipeline (`REQ-EMMU-76..77`,
 * `csrc/backends/metal/metal_vpt_moe_conv_dispatch.h`).
 */

#ifndef KONT_METAL_VPT_MOE_CONV_DISPATCH_H
#define KONT_METAL_VPT_MOE_CONV_DISPATCH_H

#include "kont_emmu_convergence_skip_compact_act.h"

typedef struct {
    uint32_t conv_tau_bps;
    uint32_t max_skip_streak;
    uint32_t min_warmup_layers;
    uint32_t layer_local_idx;
} kont_vpt_conv_coalesce_extra_t;

static inline void kont_vpt_ensure_conv_compact_scratch(id<MTLDevice> device,
                                                        kont_vpt_async_scratch_bank_t *sb,
                                                        uint32_t max_tokens) {
    uint32_t need = (max_tokens > 4096u) ? max_tokens : 4096u;
    if (!sb->buf_conv_scores || sb->conv_tok_cap < need) {
        sb->buf_conv_scores = [device newBufferWithLength:(size_t)need * sizeof(float) options:MTLResourceStorageModeShared];
        sb->buf_conv_streak = [device newBufferWithLength:(size_t)need * sizeof(uint8_t) options:MTLResourceStorageModeShared];
        sb->conv_tok_cap = need;
    }
    memset(sb->buf_conv_streak.contents, 0, (size_t)need * sizeof(uint8_t));
    float *cs = (float *)sb->buf_conv_scores.contents;
    for (uint32_t i = 0u; i < need; ++i) cs[i] = 1.0f;
}

/* Encodes the 3-Phase All-Core Parallel Coalescer with Closed-Loop Online
 * Convergence Self-Bypass & Bounded Anti-Drift Streak (`REQ-EMMU-76`). */
static inline void kont_vpt_encode_conv_par_coalesce_3phase(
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
    const kont_vpt_conv_coalesce_extra_t *cx,
    uint32_t cur_B,
    uint32_t top_k)
{
    uint32_t topk_tgs = kont_par_coalesce_topk_tgs(cur_B);
    uint32_t scat_tgs = kont_par_coalesce_scatter_tgs(cur_B, top_k);

    /* Phase 1 (ALL CORES): Closed-Loop Convergence Self-Bypass + Top-K + Local SRAM Histogram */
    [enc setComputePipelineState:ctx->pso_par_coalesce_conv_topk_hist];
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
    [enc setBytes:ecp_ptr length:ecp_len atIndex:10];
    [enc setBytes:cx length:sizeof(*cx) atIndex:11];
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

/* Encodes Zero-Dead-Write Compact Fused Reduce + Next RMSNorm + Convergence Telemetry (`REQ-EMMU-76..77`). */
static inline void kont_vpt_encode_fused_reduce_compact_conv(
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
    [enc setComputePipelineState:ctx->pso_fused_reduce_compact_conv_norm];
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
    [enc dispatchThreadgroups:MTLSizeMake(cur_B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

#endif /* KONT_METAL_VPT_MOE_CONV_DISPATCH_H */
