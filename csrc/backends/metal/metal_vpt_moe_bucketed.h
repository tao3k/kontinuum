/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * 5-Bucket Heterogeneous Per-Group GPU-Resident Indirect Dispatcher
 * (`csrc/backends/metal/metal_vpt_moe_bucketed.h`, `REQ-EMMU-38`).
 *
 * Routes each coalesced expert group dynamically on GPU by actual token count:
 *   - Bucket 0 (`1..4`):   Zero-staging streaming SIMD GEMV (`M1..4`)
 *   - Bucket 1 (`5..8`):   FP16-K64 Split-N AMX (`M8`)
 *   - Bucket 2 (`9..16`):  FP16-K64 Split-N AMX (`M16`)
 *   - Bucket 3 (`17..32`): FP16-K64 Split-M AMX (`M32`)
 *   - Bucket 4 (`33..64`): 256-thread `4M x 2N` 2D-Mesh AMX (`M64`)
 */

#ifndef KONT_METAL_VPT_MOE_BUCKETED_H
#define KONT_METAL_VPT_MOE_BUCKETED_H

int kont_metal_vpt_moe_dispatch_multilayer_bucketed_indirect(kont_metal_vpt_moe_ctx_t *ctx,
                                                             void *mtl_command_queue_opaque,
                                                             uint32_t layer_start,
                                                             uint32_t layer_count,
                                                             uint32_t batch_tokens,
                                                             uint32_t top_k,
                                                             uint32_t hidden_dim,
                                                             uint32_t ffn_dim,
                                                             uint32_t act_kind,
                                                             uint64_t strata_mask,
                                                             uint32_t hint_gu_dtype,
                                                             uint32_t hint_dn_dtype,
                                                             void *buf_x_ping_opaque,
                                                             void *buf_y_pong_opaque,
                                                             void *buf_ids_all_layers_opaque,
                                                             void *buf_wts_all_layers_opaque,
                                                             void *buf_mid_opaque,
                                                             uint64_t gpu_dispatch_epoch,
                                                             double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !buf_x_ping_opaque || !buf_y_pong_opaque ||
        !buf_ids_all_layers_opaque || !buf_wts_all_layers_opaque || !buf_mid_opaque) return -1;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS || batch_tokens == 0u || top_k == 0u) return -1;
    if (!kont_apple_vpt_sw8_blk32_ok(hidden_dim, ffn_dim, KONT_APPLE_VPT_GEMV_SUBWARP_LANES, KONT_APPLE_VPT_GEMV_BLOCK_WEIGHTS)) return -1;
    if (!kont_apple_vpt_amx_mesh2d_m64_ok(hidden_dim, ffn_dim, KONT_APPLE_AMX_MESH2D_SG_COUNT)) return -1;

    uint32_t active_bank = 0u;
    const kont_gpu_expert_pte_t *ptes = NULL;
    size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    if (active_bank >= ctx->bank_count) return -2;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -2;

    uint32_t worst_groups = 0u;
    if (!kont_gpu_vpt_indirect_plan_ok(st.n_experts, batch_tokens, top_k,
                                        KONT_APPLE_AMX_MESH2D_M, KONT_VPT_MAX_WAVE_GROUPS,
                                        KONT_VPT_MAX_WAVE_PAIRS, &worst_groups)) return -1;

    uint32_t gu_slot = (hint_gu_dtype < 4u) ? (hint_gu_dtype + 1u) : 0u;
    uint32_t dn_slot = (hint_dn_dtype < 4u) ? (hint_dn_dtype + 1u) : 0u;
    uint32_t max_bkt = kont_apple_vpt_bucket_for_count(
        (batch_tokens > KONT_APPLE_AMX_MESH2D_M) ? KONT_APPLE_AMX_MESH2D_M : batch_tokens);
    if (max_bkt >= KONT_APPLE_VPT_BUCKET_COUNT) return -1;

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

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA];
        uint32_t n_strata = 0u;
        int rc_s = (strata_mask != 0ULL)
            ? kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, strata_mask, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata)
            : kont_emmu_gpu_vpt_collect_active_strata(ctx->vpt, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata);
        if (rc_s != 0 || n_strata == 0u) return -3;
        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) res_list[i] = (__bridge id<MTLResource>)raw_strata[i];

        static const uint32_t kBktRows[KONT_APPLE_VPT_BUCKET_COUNT] = { KONT_APPLE_VPT_GEMV_TG_ROWS, 32u, 32u, 16u, 32u };
        static const uint32_t kBktThr[KONT_APPLE_VPT_BUCKET_COUNT]  = { 128u, 128u, 128u, 128u, 256u };
        id<MTLComputePipelineState> pso_gu[KONT_APPLE_VPT_BUCKET_COUNT] = {
            ctx->pso_gemv_fp16_gu_m4[gu_slot],     ctx->pso_amx_fp16_k64_gu_m8[gu_slot],
            ctx->pso_amx_fp16_k64_gu_m16[gu_slot], ctx->pso_amx_fp16_k64_gu_m32[gu_slot],
            ctx->pso_amx_fp16_k64_gu_m64[gu_slot]
        };
        id<MTLComputePipelineState> pso_dn[KONT_APPLE_VPT_BUCKET_COUNT] = {
            ctx->pso_gemv_fp16_dn_m4[dn_slot],     ctx->pso_amx_fp16_k64_dn_m8[dn_slot],
            ctx->pso_amx_fp16_k64_dn_m16[dn_slot], ctx->pso_amx_fp16_k64_dn_m32[dn_slot],
            ctx->pso_amx_fp16_k64_dn_m64[dn_slot]
        };

        kont_vpt_bucket_coalesce_params_t cp = {
            layer_start, st.n_experts, batch_tokens, top_k, hidden_dim, ffn_dim, act_kind,
            KONT_APPLE_AMX_MESH2D_M, {0}, {0}
        };
        for (uint32_t b = 0u; b < KONT_APPLE_VPT_BUCKET_COUNT; ++b) {
            cp.tg_x_gu[b] = (ffn_dim + kBktRows[b] - 1u) / kBktRows[b];
            cp.tg_x_dn[b] = (hidden_dim + kBktRows[b] - 1u) / kBktRows[b];
        }

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        [enc setComputePipelineState:ctx->pso_gpu_coalesce_bucketed];
        [enc setBuffer:bids_all                 offset:0 atIndex:0];
        [enc setBuffer:ctx->buf_bucket_groups   offset:0 atIndex:1];
        [enc setBuffer:ctx->buf_sorted_tok      offset:0 atIndex:2];
        [enc setBuffer:ctx->buf_sorted_bk       offset:0 atIndex:3];
        [enc setBuffer:ctx->buf_bucket_indirect offset:0 atIndex:4];
        [enc setBuffer:ctx->buf_bucket_params   offset:0 atIndex:5];
        [enc setBytes:&cp length:sizeof(cp) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(layer_count, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        for (uint32_t li = 0u; li < layer_count; ++li) {
            id<MTLBuffer> cur_in  = ((li & 1u) == 0u) ? bping : bpong;
            id<MTLBuffer> cur_out = ((li & 1u) == 0u) ? bpong : bping;
            NSUInteger pair_off = (NSUInteger)li * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t);
            NSUInteger wts_off  = (NSUInteger)li * (NSUInteger)pairs * sizeof(float);

            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * KONT_APPLE_VPT_BUCKET_COUNT + b;
                NSUInteger goff = (NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
                NSUInteger poff = (NSUInteger)slot * sizeof(kont_vpt_moe_params_t);
                NSUInteger ioff = (NSUInteger)(slot * 2u + 0u) * sizeof(MTLDispatchThreadgroupsIndirectArguments);
                [enc setComputePipelineState:pso_gu[b]];
                [enc setBuffer:bvpt                   offset:0        atIndex:0];
                [enc setBuffer:cur_in                 offset:0        atIndex:1];
                [enc setBuffer:ctx->buf_bucket_groups offset:goff     atIndex:2];
                [enc setBuffer:ctx->buf_sorted_tok    offset:pair_off atIndex:3];
                [enc setBuffer:ctx->buf_sorted_bk     offset:pair_off atIndex:4];
                [enc setBuffer:bmid                   offset:0        atIndex:5];
                [enc setBuffer:ctx->buf_bucket_params offset:poff     atIndex:6];
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket_indirect
                                       indirectBufferOffset:ioff
                                      threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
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
                [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_bucket_indirect
                                       indirectBufferOffset:ioff
                                      threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            NSUInteger red_poff = (NSUInteger)(li * KONT_APPLE_VPT_BUCKET_COUNT) * sizeof(kont_vpt_moe_params_t);
            [enc setComputePipelineState:ctx->pso_canonical_reduce_vec4];
            [enc setBuffer:ctx->buf_out_bk        offset:0        atIndex:0];
            [enc setBuffer:bwts_all               offset:wts_off  atIndex:1];
            [enc setBuffer:cur_out                offset:0        atIndex:2];
            [enc setBuffer:ctx->buf_bucket_params offset:red_poff atIndex:3];
            [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, batch_tokens, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (out_gpu_ms) *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

#endif /* KONT_METAL_VPT_MOE_BUCKETED_H */
