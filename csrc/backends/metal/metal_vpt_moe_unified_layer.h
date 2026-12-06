/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal 3 GPU Super32 Block-Sparse Flash-Attention + Unified Single-CB
 * Full-Transformer-Layer Dispatcher (`csrc/backends/metal/metal_vpt_moe_unified_layer.h`,
 * `REQ-EMMU-46..47`):
 *
 *   1. `kont_metal_vpt_dispatch_super32_attn`:
 *      Standalone GPU Super32 Block-Sparse Flash-Attention (Prefill & Decode,
 *      `B = 1..512`, `ctx` up to `64K`, Weaver + 2-bit Seqlock fail-closed).
 *   2. `kont_metal_vpt_dispatch_unified_transformer_cb`:
 *      Single `MTLDispatchTypeConcurrent` command buffer executing across ALL
 *      `layer_count` layers with ZERO host-CPU sync:
 *        Stage 0 (optional per-layer `attn_layer_mask`): GPU Super32 Flash-Attn
 *        Stage 1: FP16-direct RMSNorm + Sigmoid Gate (`x_norm_f32` + `x_norm_h`)
 *        Stage 2A (CONCURRENT): Router Logits || WS128-2Bar Shared Expert GU
 *        Stage 2B (CONCURRENT): Router DynK Softmax || WS128-2Bar Shared Expert DN
 *        Stage 3A: 6-Bucket Prune-Aware GPU Coalescer
 *        Stage 3B (CONCURRENT): 6-Bucket Sparse GU (Bucket-5 FP16-direct WS128!)
 *        Stage 4  (CONCURRENT): 6-Bucket Sparse DN
 *        Stage 5: Fused Residual + Gated Shared + Canonical Sparse Reduce
 */

#ifndef KONT_METAL_VPT_MOE_UNIFIED_LAYER_H
#define KONT_METAL_VPT_MOE_UNIFIED_LAYER_H

#include "kont_emmu_gpu_super32_attn.h"

typedef struct {
    uint32_t batch_tokens;
    uint32_t n_q_heads;
    uint32_t n_kv_heads;
    uint32_t n_blocks;
    uint32_t head_dim;
    uint32_t wave_domain;
    uint32_t sink_blocks;
    uint32_t local_blocks;
    float    attn_scale;
    float    score_threshold;
    uint32_t causal_base_pos;
    uint32_t flags;
} kont_vpt_super32_attn_params_t;

/* 1. Standalone GPU Super32 Block-Sparse Flash-Attention Dispatcher (`REQ-EMMU-46`) */
int kont_metal_vpt_dispatch_super32_attn(kont_metal_vpt_moe_ctx_t *ctx,
                                         void *mtl_command_queue_opaque,
                                         const kont_metal_super32_attn_desc_t *desc,
                                         double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !desc) return -1;
    if (!desc->buf_q_opaque || !desc->buf_k_min_opaque || !desc->buf_k_max_opaque ||
        !desc->buf_meta_opaque || !desc->buf_k_cache_opaque || !desc->buf_v_cache_opaque ||
        !desc->buf_o_opaque) return -1;

    if (!kont_gpu_super32_attn_plan_ok(desc->batch_tokens, desc->n_q_heads, desc->n_kv_heads,
                                       desc->n_blocks, KONT_GPU_SUPER32_BLK_TOKENS,
                                       desc->head_dim, desc->wave_domain,
                                       desc->sink_blocks, desc->local_blocks)) return -1;
    if (!kont_apple_super32_flash_attn_ok(desc->head_dim, KONT_GPU_SUPER32_BLK_TOKENS,
                                          KONT_APPLE_SUPER32_ATTN_SG_PER_TG)) return -1;

    @autoreleasepool {
        id<MTLCommandQueue> q  = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bq       = (__bridge id<MTLBuffer>)desc->buf_q_opaque;
        id<MTLBuffer> bkmin    = (__bridge id<MTLBuffer>)desc->buf_k_min_opaque;
        id<MTLBuffer> bkmax    = (__bridge id<MTLBuffer>)desc->buf_k_max_opaque;
        id<MTLBuffer> bmeta    = (__bridge id<MTLBuffer>)desc->buf_meta_opaque;
        id<MTLBuffer> bkcache  = (__bridge id<MTLBuffer>)desc->buf_k_cache_opaque;
        id<MTLBuffer> bvcache  = (__bridge id<MTLBuffer>)desc->buf_v_cache_opaque;
        id<MTLBuffer> bo       = (__bridge id<MTLBuffer>)desc->buf_o_opaque;

        kont_vpt_super32_attn_params_t ap = {
            desc->batch_tokens, desc->n_q_heads, desc->n_kv_heads, desc->n_blocks,
            desc->head_dim, desc->wave_domain, desc->sink_blocks, desc->local_blocks,
            desc->attn_scale, desc->score_threshold, desc->causal_base_pos, desc->flags
        };

        int use_amx_b32 = (desc->batch_tokens >= 8u && (desc->flags & 2u) == 0u) ? 1 : 0;
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:(use_amx_b32 ? ctx->pso_super32_flash_attn_amx : ctx->pso_super32_flash_attn)];
        [enc setBuffer:bq      offset:0 atIndex:0];
        [enc setBuffer:bkmin   offset:0 atIndex:1];
        [enc setBuffer:bkmax   offset:0 atIndex:2];
        [enc setBuffer:bmeta   offset:0 atIndex:3];
        [enc setBuffer:bkcache offset:0 atIndex:4];
        [enc setBuffer:bvcache offset:0 atIndex:5];
        [enc setBuffer:bo      offset:0 atIndex:6];
        [enc setBytes:&ap length:sizeof(ap) atIndex:7];
        uint32_t grid_x = use_amx_b32 ? ((desc->batch_tokens + 31u) / 32u) : desc->batch_tokens;
        [enc dispatchThreadgroups:MTLSizeMake(grid_x, desc->n_q_heads, 1)
            threadsPerThreadgroup:MTLSizeMake(KONT_APPLE_SUPER32_ATTN_SG_PER_TG * 32u, 1, 1)];
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (out_gpu_ms) *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

/* 2. Unified Single-CB Full-Transformer-Layer Dispatcher (`REQ-EMMU-46..47`) */
int kont_metal_vpt_dispatch_unified_transformer_cb(kont_metal_vpt_moe_ctx_t *ctx,
                                                   void *mtl_command_queue_opaque,
                                                   uint32_t layer_start,
                                                   uint32_t layer_count,
                                                   uint64_t attn_layer_mask,
                                                   const kont_metal_super32_attn_desc_t *attn_desc,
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
    if (!ctx || !mtl_command_queue_opaque || !layer_descs || !buf_x_ping_opaque || !buf_y_pong_opaque ||
        !buf_ids_all_layers_opaque || !buf_wts_all_layers_opaque || !buf_mid_opaque) return -1;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS) return -1;

    if (!kont_gpu_unified_layer_plan_ok(layer_count, batch_tokens, hidden_dim,
                                        sparse_ffn_dim, shared_ffn_dim, 1u)) return -1;
    kont_dyn_topk_policy_t dkpol = { k_min, top_k, mass_threshold_bps };
    if (!kont_dyn_topk_policy_ok(&dkpol)) return -1;

    uint32_t active_bank = 0u; const kont_gpu_expert_pte_t *ptes = NULL; size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -2;

    if (!kont_gpu_vpt_full_ffn_plan_ok(batch_tokens, st.n_experts, top_k, hidden_dim,
                                       sparse_ffn_dim, shared_ffn_dim, shared_dtype_code)) return -1;
    if (!kont_apple_vpt_ws128_2bar_ok(hidden_dim, sparse_ffn_dim, KONT_APPLE_VPT_WS128_M, KONT_APPLE_VPT_WS128_BARRIERS)) return -1;
    if (shared_ffn_dim > 0u && !kont_apple_shared_ws128_ok(hidden_dim, shared_ffn_dim, shared_dtype_code)) return -1;
    uint32_t worst_groups = 0u;
    if (!kont_gpu_vpt_indirect_plan_ok(st.n_experts, batch_tokens, top_k, KONT_APPLE_VPT_WS128_M,
                                       KONT_VPT_MAX_WAVE_GROUPS, KONT_VPT_MAX_WAVE_PAIRS, &worst_groups)) return -1;

    int has_attn = (attn_desc != NULL && attn_layer_mask != 0ULL) ? 1 : 0;
    if (has_attn) {
        if (!attn_desc->buf_k_min_opaque || !attn_desc->buf_k_max_opaque ||
            !attn_desc->buf_meta_opaque || !attn_desc->buf_k_cache_opaque ||
            !attn_desc->buf_v_cache_opaque) return -1;
        if (!kont_gpu_super32_attn_plan_ok(attn_desc->batch_tokens, attn_desc->n_q_heads, attn_desc->n_kv_heads,
                                           attn_desc->n_blocks, KONT_GPU_SUPER32_BLK_TOKENS,
                                           attn_desc->head_dim, attn_desc->wave_domain,
                                           attn_desc->sink_blocks, attn_desc->local_blocks)) return -1;
        if (!kont_apple_super32_flash_attn_ok(attn_desc->head_dim, KONT_GPU_SUPER32_BLK_TOKENS,
                                              KONT_APPLE_SUPER32_ATTN_SG_PER_TG)) return -1;
    }

    uint32_t gu_slot = (hint_gu_dtype < 4u) ? (hint_gu_dtype + 1u) : 0u;
    uint32_t dn_slot = (hint_dn_dtype < 4u) ? (hint_dn_dtype + 1u) : 0u;
    uint32_t max_bkt = kont_apple_vpt_bucket6_for_count((batch_tokens > KONT_APPLE_VPT_WS128_M) ? KONT_APPLE_VPT_WS128_M : batch_tokens);

    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bping = (__bridge id<MTLBuffer>)buf_x_ping_opaque;
        id<MTLBuffer> bpong = (__bridge id<MTLBuffer>)buf_y_pong_opaque;
        id<MTLBuffer> bids_all = (__bridge id<MTLBuffer>)buf_ids_all_layers_opaque;
        id<MTLBuffer> bwts_all = (__bridge id<MTLBuffer>)buf_wts_all_layers_opaque;
        id<MTLBuffer> bmid = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> bvpt = ctx->bank_bufs[active_bank];

        uint32_t pairs = batch_tokens * top_k;
        size_t need_out_bk  = (size_t)pairs * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_xnorm   = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(float);
        size_t need_xnorm_h = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_shmid   = (size_t)batch_tokens * (size_t)(shared_ffn_dim > 0u ? shared_ffn_dim : 64u) * sizeof(uint16_t);
        size_t need_shout   = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_shg     = (size_t)batch_tokens * sizeof(float);
        size_t need_logits  = (size_t)batch_tokens * (size_t)st.n_experts * sizeof(float);
        if (!ctx->buf_out_bk || ctx->out_bk_cap < need_out_bk) { ctx->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared]; ctx->out_bk_cap = need_out_bk; }
        if (!ctx->buf_ffn_xnorm || ctx->ffn_xnorm_cap < need_xnorm) { ctx->buf_ffn_xnorm = [ctx->device newBufferWithLength:need_xnorm options:MTLResourceStorageModeShared]; ctx->ffn_xnorm_cap = need_xnorm; }
        if (!ctx->buf_ffn_xnorm_h || ctx->ffn_xnorm_h_cap < need_xnorm_h) { ctx->buf_ffn_xnorm_h = [ctx->device newBufferWithLength:need_xnorm_h options:MTLResourceStorageModeShared]; ctx->ffn_xnorm_h_cap = need_xnorm_h; }
        if (!ctx->buf_ffn_sh_mid || ctx->ffn_sh_mid_cap < need_shmid) { ctx->buf_ffn_sh_mid = [ctx->device newBufferWithLength:need_shmid options:MTLResourceStorageModeShared]; ctx->ffn_sh_mid_cap = need_shmid; }
        if (!ctx->buf_ffn_sh_out || ctx->ffn_sh_out_cap < need_shout) { ctx->buf_ffn_sh_out = [ctx->device newBufferWithLength:need_shout options:MTLResourceStorageModeShared]; ctx->ffn_sh_out_cap = need_shout; }
        if (!ctx->buf_ffn_sh_gate || ctx->ffn_sh_gate_cap < need_shg) { ctx->buf_ffn_sh_gate = [ctx->device newBufferWithLength:need_shg options:MTLResourceStorageModeShared]; ctx->ffn_sh_gate_cap = need_shg; }
        if (!ctx->buf_ffn_logits || ctx->ffn_logits_cap < need_logits) { ctx->buf_ffn_logits = [ctx->device newBufferWithLength:need_logits options:MTLResourceStorageModeShared]; ctx->ffn_logits_cap = need_logits; }
        if (!ctx->buf_ffn_layers) { ctx->buf_ffn_layers = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * sizeof(kont_metal_full_ffn_layer_desc_t)) options:MTLResourceStorageModeShared]; }
        if (!ctx->buf_out_bk || !ctx->buf_ffn_xnorm || !ctx->buf_ffn_xnorm_h || !ctx->buf_ffn_sh_mid ||
            !ctx->buf_ffn_sh_out || !ctx->buf_ffn_sh_gate || !ctx->buf_ffn_layers || !ctx->buf_ffn_logits) return -5;
        memcpy(ctx->buf_ffn_layers.contents, layer_descs, (size_t)layer_count * sizeof(kont_metal_full_ffn_layer_desc_t));

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA]; uint32_t n_strata = 0u;
        int rc_s = (strata_mask != 0ULL)
            ? kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, strata_mask, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata)
            : kont_emmu_gpu_vpt_collect_active_strata(ctx->vpt, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata);
        if (rc_s != 0 || n_strata == 0u) return -3;
        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) res_list[i] = (__bridge id<MTLResource>)raw_strata[i];

        static const uint32_t kGuRows[6] = { KONT_APPLE_VPT_GEMV_TG_ROWS, 32u, 32u, 16u, 32u, KONT_APPLE_VPT_WS128_N_GU };
        static const uint32_t kDnRows[6] = { KONT_APPLE_VPT_GEMV_TG_ROWS, 32u, 32u, 16u, 32u, KONT_APPLE_VPT_WS128_N_DN };
        static const uint32_t kBktThr[6] = { 128u, 128u, 128u, 128u, 256u, 256u };
        id<MTLComputePipelineState> pso_gu[6] = {
            ctx->pso_gemv_fp16_gu_m4[gu_slot], ctx->pso_amx_fp16_k64_gu_m8[gu_slot],
            ctx->pso_amx_fp16_k64_gu_m16[gu_slot], ctx->pso_amx_fp16_k64_gu_m32[gu_slot],
            ctx->pso_amx_fp16_k64_gu_m64[gu_slot], ctx->pso_ws128_2bar_gu_h[gu_slot]
        };
        id<MTLComputePipelineState> pso_dn[6] = {
            ctx->pso_gemv_fp16_dn_m4[dn_slot], ctx->pso_amx_fp16_k64_dn_m8[dn_slot],
            ctx->pso_amx_fp16_k64_dn_m16[dn_slot], ctx->pso_amx_fp16_k64_dn_m32[dn_slot],
            ctx->pso_amx_fp16_k64_dn_m64[dn_slot], ctx->pso_ws128_2bar_dn[dn_slot]
        };

        kont_vpt_bucket6_coalesce_params_t cp = {
            layer_start, st.n_experts, batch_tokens, top_k, hidden_dim, sparse_ffn_dim, act_kind, KONT_APPLE_VPT_WS128_M, {0}, {0}
        };
        for (uint32_t b = 0u; b < 6u; ++b) {
            cp.tg_x_gu[b] = (sparse_ffn_dim + kGuRows[b] - 1u) / kGuRows[b];
            cp.tg_x_dn[b] = (hidden_dim + kDnRows[b] - 1u) / kDnRows[b];
        }
        kont_vpt_router_params_t rp = { batch_tokens, st.n_experts, top_k, hidden_dim };
        kont_vpt_dynk_params_t dkp = { batch_tokens, st.n_experts, top_k, k_min, mass_threshold_bps, 0u };
        int use_sh_ws128 = (batch_tokens >= 25u && (shared_ffn_dim & 31u) == 0u) ? 1 : 0;
        int use_sh_amx   = (!use_sh_ws128 && batch_tokens > 4u && (shared_ffn_dim & 63u) == 0u) ? 1 : 0;

        kont_vpt_super32_attn_params_t ap = {0};
        id<MTLBuffer> attn_bq = nil, attn_bkmin = nil, attn_bkmax = nil, attn_bmeta = nil, attn_bkc = nil, attn_bvc = nil, attn_bo = nil;
        if (has_attn) {
            ap.batch_tokens = attn_desc->batch_tokens; ap.n_q_heads = attn_desc->n_q_heads;
            ap.n_kv_heads = attn_desc->n_kv_heads; ap.n_blocks = attn_desc->n_blocks;
            ap.head_dim = attn_desc->head_dim; ap.wave_domain = attn_desc->wave_domain;
            ap.sink_blocks = attn_desc->sink_blocks; ap.local_blocks = attn_desc->local_blocks;
            ap.attn_scale = attn_desc->attn_scale; ap.score_threshold = attn_desc->score_threshold;
            ap.causal_base_pos = attn_desc->causal_base_pos; ap.flags = attn_desc->flags;
            if (attn_desc->buf_q_opaque) attn_bq = (__bridge id<MTLBuffer>)attn_desc->buf_q_opaque;
            if (attn_desc->buf_o_opaque) attn_bo = (__bridge id<MTLBuffer>)attn_desc->buf_o_opaque;
            attn_bkmin = (__bridge id<MTLBuffer>)attn_desc->buf_k_min_opaque;
            attn_bkmax = (__bridge id<MTLBuffer>)attn_desc->buf_k_max_opaque;
            attn_bmeta = (__bridge id<MTLBuffer>)attn_desc->buf_meta_opaque;
            attn_bkc   = (__bridge id<MTLBuffer>)attn_desc->buf_k_cache_opaque;
            attn_bvc   = (__bridge id<MTLBuffer>)attn_desc->buf_v_cache_opaque;
        }

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        for (uint32_t li = 0u; li < layer_count; ++li) {
            id<MTLBuffer> cur_in  = ((li & 1u) == 0u) ? bping : bpong;
            id<MTLBuffer> cur_out = ((li & 1u) == 0u) ? bpong : bping;
            NSUInteger pair_off = (NSUInteger)li * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t);
            NSUInteger ids_off  = (NSUInteger)li * (NSUInteger)pairs * sizeof(uint32_t);
            NSUInteger wts_off  = (NSUInteger)li * (NSUInteger)pairs * sizeof(float);
            kont_vpt_full_ffn_params_t fp = { batch_tokens, top_k, hidden_dim, shared_ffn_dim, act_kind, shared_dtype_code, li, (add_residual != 0u) ? 1u : 0u };

            /* Stage 0 (Attention layers): GPU Super32 Block-Sparse Flash-Attention inside SAME CB! */
            if (has_attn && li < 64u && ((attn_layer_mask >> li) & 1ULL) != 0ULL) {
                int use_amx_b32 = (ap.batch_tokens >= 8u && (ap.flags & 2u) == 0u) ? 1 : 0;
                uint32_t grid_x = use_amx_b32 ? ((ap.batch_tokens + 31u) / 32u) : ap.batch_tokens;
                [enc setComputePipelineState:(use_amx_b32 ? ctx->pso_super32_flash_attn_amx : ctx->pso_super32_flash_attn)];
                [enc setBuffer:(attn_bq ? attn_bq : cur_in) offset:0 atIndex:0];
                [enc setBuffer:attn_bkmin offset:0 atIndex:1];
                [enc setBuffer:attn_bkmax offset:0 atIndex:2];
                [enc setBuffer:attn_bmeta offset:0 atIndex:3];
                [enc setBuffer:attn_bkc   offset:0 atIndex:4];
                [enc setBuffer:attn_bvc   offset:0 atIndex:5];
                [enc setBuffer:(attn_bo ? attn_bo : cur_in) offset:0 atIndex:6];
                [enc setBytes:&ap length:sizeof(ap) atIndex:7];
                [enc dispatchThreadgroups:MTLSizeMake(grid_x, ap.n_q_heads, 1)
                    threadsPerThreadgroup:MTLSizeMake(KONT_APPLE_SUPER32_ATTN_SG_PER_TG * 32u, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            }

            /* Stage 1: Single-Pass RMSNorm + Sigmoid Gate emitting BOTH FP32 x_norm AND FP16 x_norm_h */
            [enc setComputePipelineState:ctx->pso_rmsnorm_shgate_fp16];
            [enc setBuffer:cur_in offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:2]; [enc setBuffer:ctx->buf_ffn_xnorm_h offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBytes:&fp length:sizeof(fp) atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake(batch_tokens, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 2A (CONCURRENT): Router Logits || WS128-2Bar FP16-Direct Shared Expert GU! */
            if (layer_descs[li].router_gpu_va != 0ULL) {
                if (batch_tokens <= 4u) {
                    [enc setComputePipelineState:ctx->pso_router_logits_sw8];
                    [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else {
                    [enc setComputePipelineState:ctx->pso_router_logits_amx];
                    [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2]; [enc setBytes:&rp length:sizeof(rp) atIndex:3]; [enc setBytes:&li length:sizeof(li) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 31u) / 32u, (batch_tokens + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }
            }
            if (shared_ffn_dim > 0u) {
                if (use_sh_ws128) {
                    [enc setComputePipelineState:ctx->pso_sh_gu_ws128];
                    [enc setBuffer:ctx->buf_ffn_xnorm_h offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((shared_ffn_dim + 31u) / 32u, (batch_tokens + 127u) / 128u, 1)
                        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else {
                    [enc setComputePipelineState:(use_sh_amx ? ctx->pso_sh_gu_amx : ctx->pso_sh_gu_sw8)];
                    [enc setBuffer:ctx->buf_ffn_xnorm offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:(use_sh_amx ? MTLSizeMake((shared_ffn_dim + 31u) / 32u, (batch_tokens + 15u) / 16u, 1)
                                                          : MTLSizeMake((shared_ffn_dim + 15u) / 16u, batch_tokens, 1))
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 2B (CONCURRENT): Router DynK Softmax || WS128-2Bar Shared Expert DN! */
            if (layer_descs[li].router_gpu_va != 0ULL) {
                [enc setComputePipelineState:ctx->pso_router_topk_dynk_logits];
                [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:0];
                [enc setBuffer:bids_all offset:ids_off atIndex:1]; [enc setBuffer:bwts_all offset:wts_off atIndex:2];
                [enc setBytes:&dkp length:sizeof(dkp) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(batch_tokens, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            }
            if (shared_ffn_dim > 0u) {
                if (use_sh_ws128) {
                    [enc setComputePipelineState:ctx->pso_sh_dn_ws128];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((hidden_dim + 63u) / 64u, (batch_tokens + 127u) / 128u, 1)
                        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else {
                    [enc setComputePipelineState:(use_sh_amx ? ctx->pso_sh_dn_amx : ctx->pso_sh_dn_sw8)];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:0]; [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:2]; [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:(use_sh_amx ? MTLSizeMake((hidden_dim + 31u) / 32u, (batch_tokens + 15u) / 16u, 1)
                                                          : MTLSizeMake((hidden_dim + 15u) / 16u, batch_tokens, 1))
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 3A: 6-Bucket Prune-Aware GPU Coalescer */
            kont_vpt_bucket6_coalesce_params_t cp1 = cp; cp1.layer_start = layer_start + li;
            NSUInteger l_goff = (NSUInteger)li * 6u * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
            NSUInteger l_ioff = (NSUInteger)li * 6u * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments);
            NSUInteger l_poff = (NSUInteger)li * 6u * sizeof(kont_vpt_moe_params_t);
            [enc setComputePipelineState:ctx->pso_gpu_coalesce_bucket6];
            [enc setBuffer:bids_all offset:ids_off atIndex:0]; [enc setBuffer:ctx->buf_bucket6_groups offset:l_goff atIndex:1];
            [enc setBuffer:ctx->buf_sorted_tok offset:pair_off atIndex:2]; [enc setBuffer:ctx->buf_sorted_bk offset:pair_off atIndex:3];
            [enc setBuffer:ctx->buf_bucket6_indirect offset:l_ioff atIndex:4]; [enc setBuffer:ctx->buf_bucket6_params offset:l_poff atIndex:5];
            [enc setBytes:&cp1 length:sizeof(cp1) atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 3B (CONCURRENT): ALL 6 Sparse GU Buckets (Bucket 5 uses FP16-direct x_norm_h!) */
            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * 6u + b;
                [enc setComputePipelineState:pso_gu[b]];
                [enc setBuffer:bvpt offset:0 atIndex:0];
                [enc setBuffer:((b == 5u) ? ctx->buf_ffn_xnorm_h : ctx->buf_ffn_xnorm) offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_bucket6_groups offset:(NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t) atIndex:2];
                [enc setBuffer:ctx->buf_sorted_tok offset:pair_off atIndex:3]; [enc setBuffer:ctx->buf_sorted_bk offset:pair_off atIndex:4];
                [enc setBuffer:bmid offset:0 atIndex:5]; [enc setBuffer:ctx->buf_bucket6_params offset:(NSUInteger)slot * sizeof(kont_vpt_moe_params_t) atIndex:6];
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket6_indirect
                                       indirectBufferOffset:(NSUInteger)(slot * 2u) * sizeof(MTLDispatchThreadgroupsIndirectArguments)
                                      threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 4 (CONCURRENT): ALL 6 Sparse DN Buckets! */
            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * 6u + b;
                [enc setComputePipelineState:pso_dn[b]];
                [enc setBuffer:bvpt offset:0 atIndex:0]; [enc setBuffer:bmid offset:0 atIndex:1];
                [enc setBuffer:ctx->buf_bucket6_groups offset:(NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t) atIndex:2];
                [enc setBuffer:ctx->buf_sorted_bk offset:pair_off atIndex:3]; [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:4];
                [enc setBuffer:ctx->buf_bucket6_params offset:(NSUInteger)slot * sizeof(kont_vpt_moe_params_t) atIndex:5];
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket6_indirect
                                       indirectBufferOffset:(NSUInteger)(slot * 2u + 1u) * sizeof(MTLDispatchThreadgroupsIndirectArguments)
                                      threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

            /* Stage 5: Fused Residual + Gated Shared + Canonical Sparse Reduce */
            [enc setComputePipelineState:ctx->pso_fused_ffn_reduce];
            [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0]; [enc setBuffer:bwts_all offset:wts_off atIndex:1];
            [enc setBuffer:cur_in offset:0 atIndex:2]; [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:4]; [enc setBuffer:cur_out offset:0 atIndex:5];
            [enc setBytes:&fp length:sizeof(fp) atIndex:6];
            [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, batch_tokens, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (out_gpu_ms) *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

#endif /* KONT_METAL_VPT_MOE_UNIFIED_LAYER_H */
