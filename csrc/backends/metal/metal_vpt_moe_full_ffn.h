/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Single-CB Multi-Layer Fused Full-FFN Block Dispatcher (`REQ-EMMU-42`,
 * `csrc/backends/metal/metal_vpt_moe_full_ffn.h`):
 *   Executes RMSNorm + Fused Real-GGUF Router-TopK-Softmax + Zero-Copy Q8_0/Q4_0
 *   Shared Expert (with optional Sigmoid Gate) + 5-Bucket Sparse MoE + Fused
 *   Residual/Shared/Sparse Reduce across all `layer_count` layers in ONE CB!
 */

#ifndef KONT_METAL_VPT_MOE_FULL_FFN_H
#define KONT_METAL_VPT_MOE_FULL_FFN_H

typedef struct {
    uint32_t batch_tokens;
    uint32_t top_k;
    uint32_t hidden_dim;
    uint32_t shared_ffn_dim;
    uint32_t act_kind;
    uint32_t shared_dtype;
    uint32_t layer_idx;
    uint32_t flags;
} kont_vpt_full_ffn_params_t;

int kont_metal_vpt_moe_dispatch_full_ffn_multilayer(kont_metal_vpt_moe_ctx_t *ctx,
                                                    void *mtl_command_queue_opaque,
                                                    uint32_t layer_start,
                                                    uint32_t layer_count,
                                                    uint32_t batch_tokens,
                                                    uint32_t top_k,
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

    uint32_t active_bank = 0u;
    const kont_gpu_expert_pte_t *ptes = NULL; size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -2;

    if (!kont_gpu_vpt_full_ffn_plan_ok(batch_tokens, st.n_experts, top_k, hidden_dim,
                                        sparse_ffn_dim, shared_ffn_dim, shared_dtype_code)) return -1;
    if (!kont_apple_vpt_sw8_blk32_ok(hidden_dim, sparse_ffn_dim, KONT_APPLE_VPT_GEMV_SUBWARP_LANES,
                                     KONT_APPLE_VPT_GEMV_BLOCK_WEIGHTS)) return -1;
    if (!kont_apple_vpt_amx_mesh2d_m64_ok(hidden_dim, sparse_ffn_dim, KONT_APPLE_AMX_MESH2D_SG_COUNT)) return -1;

    uint32_t worst_groups = 0u;
    if (!kont_gpu_vpt_indirect_plan_ok(st.n_experts, batch_tokens, top_k, KONT_APPLE_AMX_MESH2D_M,
                                        KONT_VPT_MAX_WAVE_GROUPS, KONT_VPT_MAX_WAVE_PAIRS, &worst_groups)) return -1;

    uint32_t gu_slot = (hint_gu_dtype < 4u) ? (hint_gu_dtype + 1u) : 0u;
    uint32_t dn_slot = (hint_dn_dtype < 4u) ? (hint_dn_dtype + 1u) : 0u;
    uint32_t max_bkt = kont_apple_vpt_bucket_for_count((batch_tokens > KONT_APPLE_AMX_MESH2D_M) ? KONT_APPLE_AMX_MESH2D_M : batch_tokens);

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
        size_t need_out_bk = (size_t)pairs * (size_t)hidden_dim * sizeof(float);
        if (!ctx->buf_out_bk || ctx->out_bk_cap < need_out_bk) {
            ctx->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared];
            if (!ctx->buf_out_bk) return -5;
            ctx->out_bk_cap = need_out_bk;
        }
        size_t need_xnorm = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(float);
        size_t need_shmid = (size_t)batch_tokens * (size_t)(shared_ffn_dim > 0u ? shared_ffn_dim : 64u) * sizeof(uint16_t);
        size_t need_shout = (size_t)batch_tokens * (size_t)hidden_dim * sizeof(uint16_t);
        size_t need_shg   = (size_t)batch_tokens * sizeof(float);
        if (!ctx->buf_ffn_xnorm || ctx->ffn_xnorm_cap < need_xnorm) {
            ctx->buf_ffn_xnorm = [ctx->device newBufferWithLength:need_xnorm options:MTLResourceStorageModeShared];
            ctx->ffn_xnorm_cap = need_xnorm;
        }
        if (!ctx->buf_ffn_sh_mid || ctx->ffn_sh_mid_cap < need_shmid) {
            ctx->buf_ffn_sh_mid = [ctx->device newBufferWithLength:need_shmid options:MTLResourceStorageModeShared];
            ctx->ffn_sh_mid_cap = need_shmid;
        }
        if (!ctx->buf_ffn_sh_out || ctx->ffn_sh_out_cap < need_shout) {
            ctx->buf_ffn_sh_out = [ctx->device newBufferWithLength:need_shout options:MTLResourceStorageModeShared];
            ctx->ffn_sh_out_cap = need_shout;
        }
        if (!ctx->buf_ffn_sh_gate || ctx->ffn_sh_gate_cap < need_shg) {
            ctx->buf_ffn_sh_gate = [ctx->device newBufferWithLength:need_shg options:MTLResourceStorageModeShared];
            ctx->ffn_sh_gate_cap = need_shg;
        }
        if (!ctx->buf_ffn_layers) {
            ctx->buf_ffn_layers = [ctx->device newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * sizeof(kont_metal_full_ffn_layer_desc_t)) options:MTLResourceStorageModeShared];
        }
        size_t need_logits = (size_t)batch_tokens * (size_t)st.n_experts * sizeof(float);
        if (!ctx->buf_ffn_logits || ctx->ffn_logits_cap < need_logits) {
            ctx->buf_ffn_logits = [ctx->device newBufferWithLength:need_logits options:MTLResourceStorageModeShared];
            ctx->ffn_logits_cap = need_logits;
        }
        if (!ctx->buf_ffn_xnorm || !ctx->buf_ffn_sh_mid || !ctx->buf_ffn_sh_out ||
            !ctx->buf_ffn_sh_gate || !ctx->buf_ffn_layers || !ctx->buf_ffn_logits) return -5;
        memcpy(ctx->buf_ffn_layers.contents, layer_descs, (size_t)layer_count * sizeof(kont_metal_full_ffn_layer_desc_t));

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA]; uint32_t n_strata = 0u;
        int rc_s = (strata_mask != 0ULL)
            ? kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, strata_mask, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata)
            : kont_emmu_gpu_vpt_collect_active_strata(ctx->vpt, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata);
        if (rc_s != 0 || n_strata == 0u) return -3;
        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) res_list[i] = (__bridge id<MTLResource>)raw_strata[i];

        static const uint32_t kBktRows[KONT_APPLE_VPT_BUCKET_COUNT] = { KONT_APPLE_VPT_GEMV_TG_ROWS, 32u, 32u, 16u, 32u };
        static const uint32_t kBktThr[KONT_APPLE_VPT_BUCKET_COUNT]  = { 128u, 128u, 128u, 128u, 256u };
        id<MTLComputePipelineState> pso_gu[KONT_APPLE_VPT_BUCKET_COUNT] = {
            ctx->pso_gemv_fp16_gu_m4[gu_slot], ctx->pso_amx_fp16_k64_gu_m8[gu_slot],
            ctx->pso_amx_fp16_k64_gu_m16[gu_slot], ctx->pso_amx_fp16_k64_gu_m32[gu_slot], ctx->pso_amx_fp16_k64_gu_m64[gu_slot]
        };
        id<MTLComputePipelineState> pso_dn[KONT_APPLE_VPT_BUCKET_COUNT] = {
            ctx->pso_gemv_fp16_dn_m4[dn_slot], ctx->pso_amx_fp16_k64_dn_m8[dn_slot],
            ctx->pso_amx_fp16_k64_dn_m16[dn_slot], ctx->pso_amx_fp16_k64_dn_m32[dn_slot], ctx->pso_amx_fp16_k64_dn_m64[dn_slot]
        };

        kont_vpt_bucket_coalesce_params_t cp = {
            layer_start, st.n_experts, batch_tokens, top_k, hidden_dim, sparse_ffn_dim, act_kind, KONT_APPLE_AMX_MESH2D_M, {0}, {0}
        };
        for (uint32_t b = 0u; b < KONT_APPLE_VPT_BUCKET_COUNT; ++b) {
            cp.tg_x_gu[b] = (sparse_ffn_dim + kBktRows[b] - 1u) / kBktRows[b];
            cp.tg_x_dn[b] = (hidden_dim + kBktRows[b] - 1u) / kBktRows[b];
        }

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        int use_sh_amx = (batch_tokens > 4u && (shared_ffn_dim & 63u) == 0u) ? 1 : 0;
        kont_vpt_router_params_t rp = { batch_tokens, st.n_experts, top_k, hidden_dim };

        for (uint32_t li = 0u; li < layer_count; ++li) {
            id<MTLBuffer> cur_in  = ((li & 1u) == 0u) ? bping : bpong;
            id<MTLBuffer> cur_out = ((li & 1u) == 0u) ? bpong : bping;
            NSUInteger pair_off = (NSUInteger)li * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t);
            NSUInteger ids_off  = (NSUInteger)li * (NSUInteger)pairs * sizeof(uint32_t);
            NSUInteger wts_off  = (NSUInteger)li * (NSUInteger)pairs * sizeof(float);

            kont_vpt_full_ffn_params_t fp = {
                batch_tokens, top_k, hidden_dim, shared_ffn_dim, act_kind, shared_dtype_code, li,
                (add_residual != 0u) ? 1u : 0u
            };

            /* Stage 1: Fused RMSNorm + Optional Shared-Expert Sigmoid Gate */
            [enc setComputePipelineState:ctx->pso_rmsnorm_shgate];
            [enc setBuffer:cur_in               offset:0 atIndex:0];
            [enc setBuffer:ctx->buf_ffn_layers  offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_ffn_xnorm   offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_ffn_sh_gate offset:0 atIndex:3];
            [enc setBytes:&fp length:sizeof(fp) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(batch_tokens, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            /* Stage 2: Multi-Core SW8 (B<=4) / FP32-AMX (B>4) Router Logits -> TopK-Softmax -> 5-Bucket Coalescer */
            if (layer_descs[li].router_gpu_va != 0ULL) {
                if (batch_tokens <= 4u) {
                    [enc setComputePipelineState:ctx->pso_router_logits_sw8];
                    [enc setBuffer:ctx->buf_ffn_xnorm  offset:0 atIndex:0];
                    [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                    [enc setBytes:&li length:sizeof(li) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 15u) / 16u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else {
                    [enc setComputePipelineState:ctx->pso_router_logits_amx];
                    [enc setBuffer:ctx->buf_ffn_xnorm  offset:0 atIndex:0];
                    [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_logits offset:0 atIndex:2];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                    [enc setBytes:&li length:sizeof(li) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((st.n_experts + 31u) / 32u, (batch_tokens + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }
                [enc setComputePipelineState:ctx->pso_router_topk_logits];
                [enc setBuffer:ctx->buf_ffn_logits offset:0       atIndex:0];
                [enc setBuffer:bids_all            offset:ids_off atIndex:1];
                [enc setBuffer:bwts_all            offset:wts_off atIndex:2];
                [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(batch_tokens, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            }
            kont_vpt_bucket_coalesce_params_t cp1 = cp;
            cp1.layer_start = layer_start + li;
            NSUInteger l_goff = (NSUInteger)li * KONT_APPLE_VPT_BUCKET_COUNT * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
            NSUInteger l_ioff = (NSUInteger)li * KONT_APPLE_VPT_BUCKET_COUNT * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments);
            NSUInteger l_poff = (NSUInteger)li * KONT_APPLE_VPT_BUCKET_COUNT * sizeof(kont_vpt_moe_params_t);
            [enc setComputePipelineState:ctx->pso_gpu_coalesce_bucketed];
            [enc setBuffer:bids_all                 offset:ids_off  atIndex:0];
            [enc setBuffer:ctx->buf_bucket_groups   offset:l_goff   atIndex:1];
            [enc setBuffer:ctx->buf_sorted_tok      offset:pair_off atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk       offset:pair_off atIndex:3];
            [enc setBuffer:ctx->buf_bucket_indirect offset:l_ioff   atIndex:4];
            [enc setBuffer:ctx->buf_bucket_params   offset:l_poff   atIndex:5];
            [enc setBytes:&cp1 length:sizeof(cp1) atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

            /* Stage 3: Zero-Copy Q8_0 / Q4_0 Shared Expert (SW8 for B<=4, FP16-K64 AMX for B>4) */
            if (shared_ffn_dim > 0u) {
                if (use_sh_amx) {
                    uint32_t m_tiles = (batch_tokens + 15u) / 16u;
                    [enc setComputePipelineState:ctx->pso_sh_gu_amx];
                    [enc setBuffer:ctx->buf_ffn_xnorm  offset:0 atIndex:0];
                    [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:2];
                    [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((shared_ffn_dim + 31u) / 32u, m_tiles, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

                    [enc setComputePipelineState:ctx->pso_sh_dn_amx];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:0];
                    [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:2];
                    [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((hidden_dim + 31u) / 32u, m_tiles, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else {
                    [enc setComputePipelineState:ctx->pso_sh_gu_sw8];
                    [enc setBuffer:ctx->buf_ffn_xnorm  offset:0 atIndex:0];
                    [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:2];
                    [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((shared_ffn_dim + 15u) / 16u, batch_tokens, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

                    [enc setComputePipelineState:ctx->pso_sh_dn_sw8];
                    [enc setBuffer:ctx->buf_ffn_sh_mid offset:0 atIndex:0];
                    [enc setBuffer:ctx->buf_ffn_layers offset:0 atIndex:1];
                    [enc setBuffer:ctx->buf_ffn_sh_out offset:0 atIndex:2];
                    [enc setBytes:&fp length:sizeof(fp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake((hidden_dim + 15u) / 16u, batch_tokens, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }
            }

            /* Stage 4: 5-Bucket Heterogeneous Sparse MoE (SW8-BLK32 + FP16-K64 AMX) */
            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * KONT_APPLE_VPT_BUCKET_COUNT + b;
                NSUInteger goff = (NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
                NSUInteger poff = (NSUInteger)slot * sizeof(kont_vpt_moe_params_t);
                NSUInteger ioff = (NSUInteger)(slot * 2u + 0u) * sizeof(MTLDispatchThreadgroupsIndirectArguments);
                [enc setComputePipelineState:pso_gu[b]];
                [enc setBuffer:bvpt                   offset:0        atIndex:0];
                [enc setBuffer:ctx->buf_ffn_xnorm     offset:0        atIndex:1];
                [enc setBuffer:ctx->buf_bucket_groups offset:goff     atIndex:2];
                [enc setBuffer:ctx->buf_sorted_tok    offset:pair_off atIndex:3];
                [enc setBuffer:ctx->buf_sorted_bk     offset:pair_off atIndex:4];
                [enc setBuffer:bmid                   offset:0        atIndex:5];
                [enc setBuffer:ctx->buf_bucket_params offset:poff     atIndex:6];
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket_indirect indirectBufferOffset:ioff threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * KONT_APPLE_VPT_BUCKET_COUNT + b;
                NSUInteger goff = (NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
                NSUInteger poff = (NSUInteger)slot * sizeof(kont_vpt_moe_params_t);
                NSUInteger ioff = (NSUInteger)(slot * 2u + 1u) * sizeof(MTLDispatchThreadgroupsIndirectArguments);
                [enc setComputePipelineState:pso_dn[b]];
                [enc setBuffer:bvpt                   offset:0        atIndex:0];
                [enc setBuffer:bmid                   offset:0        atIndex:1];
                [enc setBuffer:ctx->buf_bucket_groups offset:goff     atIndex:2];
                [enc setBuffer:ctx->buf_sorted_bk     offset:pair_off atIndex:3];
                [enc setBuffer:ctx->buf_out_bk        offset:0        atIndex:4];
                [enc setBuffer:ctx->buf_bucket_params offset:poff     atIndex:5];
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket_indirect indirectBufferOffset:ioff threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }

            /* Stage 5: Single-Pass Fused Residual + Gated Shared Expert + Canonical Sparse Reduce */
            [enc setComputePipelineState:ctx->pso_fused_ffn_reduce];
            [enc setBuffer:ctx->buf_out_bk      offset:0       atIndex:0];
            [enc setBuffer:bwts_all             offset:wts_off atIndex:1];
            [enc setBuffer:cur_in               offset:0       atIndex:2];
            [enc setBuffer:ctx->buf_ffn_sh_out  offset:0       atIndex:3];
            [enc setBuffer:ctx->buf_ffn_sh_gate offset:0       atIndex:4];
            [enc setBuffer:cur_out              offset:0       atIndex:5];
            [enc setBytes:&fp length:sizeof(fp) atIndex:6];
            [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, batch_tokens, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (out_gpu_ms) *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

#endif /* KONT_METAL_VPT_MOE_FULL_FFN_H */
