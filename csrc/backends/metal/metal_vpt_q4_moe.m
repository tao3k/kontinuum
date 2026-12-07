/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 3 Backend Actuator (`csrc/backends/metal/metal_vpt_q4_moe.m`):
 *   - REQ-EMMU-29..31: Open-Strata Metal 3 GPU VPT & Mixed-Precision AMX
 *   - REQ-EMMU-32..33: Per-Tensor Strata, IQ4_XS/Q4_K & Single-CB Multi-Layer
 *   - REQ-EMMU-34..35: FP16-Input/FP32-Acc K64 Bank-Skewed AMX & Split-M
 *   - REQ-EMMU-36..37: 256-Thread 4M x 2N 2D-Mesh M64, FP16 mid & GPU Indirect
 *
 * Modularized strictly under the <=800-line repo engineering standard:
 *   - `metal_vpt_moe_internal.h`    : internal context & parameter types
 *   - `metal_vpt_msl_decoders.h`    : open-dtype K32/K64/octant decoders & reduce
 *   - `metal_vpt_msl_k32.h`         : K32 FP32 AMX fallback & baseline kernels
 *   - `metal_vpt_msl_fp16_splitn.h` : FP16-K64 Split-N AMX (M8 & M16)
 *   - `metal_vpt_msl_fp16_splitm.h` : FP16-K64 Split-M (M32), 2D-Mesh (M64) & GPU coalescer
 *   - `metal_vpt_moe_lifecycle.h`   : Metal 3 PSO compilation, teardown & host coalescer
 */

#include "metal_vpt_moe_internal.h"
#include "metal_vpt_msl_decoders.h"
#include "metal_vpt_msl_k32.h"
#include "metal_vpt_msl_fp16_splitn.h"
#include "metal_vpt_msl_fp16_splitm.h"
#include "metal_vpt_msl_gemv_m4.h"
#include "metal_vpt_msl_router.h"
#include "metal_vpt_msl_full_ffn.h"
#include "metal_vpt_msl_ws128.h"
#include "metal_vpt_msl_super32_attn.h"
#include "metal_vpt_msl_gdn_ws64.h"
#include "metal_vpt_msl_gdn_fused_ws16.h"
#include "metal_vpt_msl_oopp_pyramid.h"
#include "metal_vpt_msl_ws256_fwht.h"
#include "metal_vpt_msl_fused_reduce_r64.h"
#include "metal_vpt_msl_superwave.h"
#include "metal_vpt_msl_epistemic_coalesce.h"
#include "metal_vpt_msl_online_exfold.h"
#include "metal_vpt_msl_megawave_pyramid.h"
#include "metal_vpt_msl_requant_q2.h"
#include "metal_vpt_msl_shared_multitile.h"
#include "metal_vpt_msl_parallel_coalesce.h"
#include "metal_vpt_msl_zerospill_paired.h"
#include "metal_vpt_msl_conv_compact_act.h"
#include "metal_vpt_msl_graded_k_block_sparse.h"
#include "metal_vpt_msl_active_shared_spine_pure.h"
#include "metal_vpt_msl_conv_pyramid_gate_compact.h"
#include "metal_vpt_moe_lifecycle.h"
#include "metal_vpt_moe_bucketed.h"
#include "metal_vpt_moe_async.h"
#include "metal_vpt_moe_full_ffn.h"
#include "metal_vpt_moe_ws128_concurrent.h"
#include "metal_vpt_moe_unified_layer.h"
#include "metal_vpt_moe_hybrid_cb.h"
#include "metal_vpt_moe_oopp_cb.h"
#include "metal_vpt_moe_par_coalesce_dispatch.h"
#include "metal_vpt_moe_conv_dispatch.h"
#include "metal_vpt_moe_graded_sparse_dispatch.h"
#include "metal_vpt_moe_active_shared_dispatch.h"
#include "metal_vpt_moe_conv_pyramid_dispatch.h"
#include "metal_vpt_moe_hetero_cb.h"
#include "metal_vpt_moe_tiered_ring.h"

static int vpt_dispatch_internal(kont_metal_vpt_moe_ctx_t *ctx,
                                 void *mtl_command_queue_opaque,
                                 uint32_t layer_idx,
                                 uint32_t batch_tokens,
                                 uint32_t top_k,
                                 uint32_t hidden_dim,
                                 uint32_t ffn_dim,
                                 uint32_t act_kind,
                                 int use_apple_amx_mixed,
                                 void *buf_x_opaque,
                                 void *buf_expert_ids_opaque,
                                 void *buf_expert_weights_opaque,
                                 void *buf_mid_opaque,
                                 void *buf_y_opaque,
                                 uint64_t gpu_dispatch_epoch,
                                 double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !buf_x_opaque ||
        !buf_expert_ids_opaque || !buf_expert_weights_opaque ||
        !buf_mid_opaque || !buf_y_opaque) return -1;
    if (batch_tokens == 0u || top_k == 0u || (hidden_dim & 31u) != 0u || (ffn_dim & 31u) != 0u) return -1;

    const uint32_t pareto_cap = kont_apple_vpt_amx_select_group_cap(batch_tokens);
    const int use_fp16_k64 = (use_apple_amx_mixed &&
                              kont_apple_vpt_amx_fp16_k64_ok(pareto_cap, hidden_dim, ffn_dim,
                                                             KONT_APPLE_AMX_MAX_SG_PER_TG)) ? 1 : 0;
    const int use_m32 = (use_apple_amx_mixed && batch_tokens > 16u) ? 1 : 0;
    uint32_t max_grp = use_apple_amx_mixed
                       ? (use_fp16_k64 ? pareto_cap
                                       : (use_m32 ? KONT_APPLE_AMX_WAVE_GROUP_MAX : KONT_APPLE_AMX_TILE_M))
                       : KONT_VPT_MAX_GROUP_TOKS;
    if (use_apple_amx_mixed &&
        !kont_apple_vpt_amx_tile_ok(KONT_APPLE_AMX_TILE_M, hidden_dim, ffn_dim, KONT_APPLE_AMX_MAX_SG_PER_TG)) {
        return -1;
    }

    uint32_t active_bank = 0u;
    const kont_gpu_expert_pte_t *ptes = NULL;
    size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    if (active_bank >= ctx->bank_count) return -2;

    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;

    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bx   = (__bridge id<MTLBuffer>)buf_x_opaque;
        id<MTLBuffer> bids = (__bridge id<MTLBuffer>)buf_expert_ids_opaque;
        id<MTLBuffer> bwts = (__bridge id<MTLBuffer>)buf_expert_weights_opaque;
        id<MTLBuffer> bmid = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> by   = (__bridge id<MTLBuffer>)buf_y_opaque;
        id<MTLBuffer> bvpt = ctx->bank_bufs[active_bank];

        size_t need_out_bk = (size_t)batch_tokens * (size_t)top_k * (size_t)hidden_dim * sizeof(float);
        if (!ctx->buf_out_bk || ctx->out_bk_cap < need_out_bk) {
            ctx->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared];
            if (!ctx->buf_out_bk) return -5;
            ctx->out_bk_cap = need_out_bk;
        }

        kont_vpt_group_desc_t *grp_ptr = (kont_vpt_group_desc_t *)ctx->buf_groups.contents;
        uint32_t n_groups = vpt_build_coalesced_groups(
            (const uint32_t *)bids.contents,
            batch_tokens, top_k, st.n_experts, max_grp,
            grp_ptr,
            (uint32_t *)ctx->buf_sorted_tok.contents,
            (uint32_t *)ctx->buf_sorted_bk.contents);
        if (n_groups == 0u) return -6;

        /* Build exact wave-scoped stratum bitmask & specialized dtype slot fail-closed. */
        uint64_t wave_strata_mask = 0ULL;
        uint32_t gu_dt_mask = 0u, dn_dt_mask = 0u;
        for (uint32_t g = 0u; g < n_groups; ++g) {
            uint64_t pte_idx = 0ULL;
            if (!kont_gpu_vpt_index(layer_idx, grp_ptr[g].expert_id, st.n_layers, st.n_experts, &pte_idx)) {
                return -7;
            }
            const kont_gpu_expert_pte_t *pe = &ptes[pte_idx];
            if (use_apple_amx_mixed && !kont_gpu_vpt_pte_dtype_covers(pe, hidden_dim, ffn_dim)) {
                return -7;
            }
            uint32_t dtg = pe->dtype_flags & 0xFFu;
            uint32_t dtu = (pe->dtype_flags >> 8u) & 0xFFu;
            uint32_t dtd = (pe->dtype_flags >> 16u) & 0xFFu;
            gu_dt_mask |= (dtg == dtu && dtg < 4u) ? (1u << dtg) : (1u << 7u);
            dn_dt_mask |= (dtd < 4u) ? (1u << dtd) : (1u << 7u);
            uint32_t gs = 0u, us = 0u, ds = 0u;
            kont_gpu_vpt_pte_strata(pe, &gs, &us, &ds);
            if (gs < 64u) wave_strata_mask |= (1ULL << gs);
            if (us < 64u) wave_strata_mask |= (1ULL << us);
            if (ds < 64u) wave_strata_mask |= (1ULL << ds);
        }
        uint32_t gu_slot = (gu_dt_mask == 1u) ? 1u : (gu_dt_mask == 2u) ? 2u : (gu_dt_mask == 4u) ? 3u : (gu_dt_mask == 8u) ? 4u : 0u;
        uint32_t dn_slot = (dn_dt_mask == 1u) ? 1u : (dn_dt_mask == 2u) ? 2u : (dn_dt_mask == 4u) ? 3u : (dn_dt_mask == 8u) ? 4u : 0u;

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA];
        uint32_t n_strata = 0u;
        if (kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, wave_strata_mask, raw_strata,
                                                      KONT_GPU_VPT_MAX_STRATA, &n_strata) != 0 ||
            n_strata == 0u) {
            return -3;
        }

        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) {
            res_list[i] = (__bridge id<MTLResource>)raw_strata[i];
        }

        kont_vpt_moe_params_t params = {
            layer_idx, st.n_experts, batch_tokens, top_k, hidden_dim, ffn_dim, act_kind, n_groups
        };

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        if (use_apple_amx_mixed) {
            int use_mesh2d = (use_fp16_k64 && pareto_cap == KONT_APPLE_AMX_MESH2D_M &&
                              kont_apple_vpt_amx_mesh2d_m64_ok(hidden_dim, ffn_dim, KONT_APPLE_AMX_MESH2D_SG_COUNT)) ? 1 : 0;
            uint32_t tg_rows = use_mesh2d ? KONT_APPLE_AMX_MESH2D_N
                                          : (use_fp16_k64 ? kont_apple_vpt_amx_fp16_k64_tg_rows(pareto_cap) : 32u);
            uint32_t tg_threads = use_mesh2d ? KONT_APPLE_AMX_MESH2D_THREADS : 128u;
            id<MTLComputePipelineState> pso_gu_sel = use_fp16_k64
                ? ((pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_gu_m8[gu_slot]
                   : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_gu_m16[gu_slot]
                   : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_gu_m32[gu_slot]
                                                                   : ctx->pso_amx_fp16_k64_gu_m64[gu_slot])
                : (use_m32 ? ctx->pso_amx_gate_up_mixed : ctx->pso_amx_gate_up_m8);
            id<MTLComputePipelineState> pso_dn_sel = use_fp16_k64
                ? ((pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_dn_m8[dn_slot]
                   : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_dn_m16[dn_slot]
                   : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_dn_m32[dn_slot]
                                                                   : ctx->pso_amx_fp16_k64_dn_m64[dn_slot])
                : (use_m32 ? ctx->pso_amx_down_mixed : ctx->pso_amx_down_m8);

            [enc setComputePipelineState:pso_gu_sel];
            [enc setBuffer:bvpt                offset:0 atIndex:0];
            [enc setBuffer:bx                  offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups     offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_tok offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_sorted_bk  offset:0 atIndex:4];
            [enc setBuffer:bmid                offset:0 atIndex:5];
            [enc setBytes:&params length:sizeof(params) atIndex:6];
            uint32_t tg_x_gu = (ffn_dim + tg_rows - 1u) / tg_rows;
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_gu, n_groups, 1)
                threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];

            [enc setComputePipelineState:pso_dn_sel];
            [enc setBuffer:bvpt               offset:0 atIndex:0];
            [enc setBuffer:bmid               offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups    offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_out_bk    offset:0 atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            uint32_t tg_x_dn = (hidden_dim + tg_rows - 1u) / tg_rows;
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_dn, n_groups, 1)
                threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];
        } else {
            [enc setComputePipelineState:ctx->pso_gate_up_coalesced];
            [enc setBuffer:bvpt                offset:0 atIndex:0];
            [enc setBuffer:bx                  offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups     offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_tok offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_sorted_bk  offset:0 atIndex:4];
            [enc setBuffer:bmid                offset:0 atIndex:5];
            [enc setBytes:&params length:sizeof(params) atIndex:6];
            uint32_t tg_x_gu = (ffn_dim + 3u) / 4u;
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_gu, n_groups, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

            [enc setComputePipelineState:ctx->pso_down_coalesced];
            [enc setBuffer:bvpt               offset:0 atIndex:0];
            [enc setBuffer:bmid               offset:0 atIndex:1];
            [enc setBuffer:ctx->buf_groups    offset:0 atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk offset:0 atIndex:3];
            [enc setBuffer:ctx->buf_out_bk    offset:0 atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            uint32_t tg_x_dn = (hidden_dim + 3u) / 4u;
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_dn, n_groups, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }

        if (use_fp16_k64) {
            [enc setComputePipelineState:ctx->pso_canonical_reduce_vec4];
            [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0];
            [enc setBuffer:bwts            offset:0 atIndex:1];
            [enc setBuffer:by              offset:0 atIndex:2];
            [enc setBytes:&params length:sizeof(params) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, batch_tokens, 1)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        } else {
            [enc setComputePipelineState:ctx->pso_canonical_reduce];
            [enc setBuffer:ctx->buf_out_bk offset:0 atIndex:0];
            [enc setBuffer:bwts            offset:0 atIndex:1];
            [enc setBuffer:by              offset:0 atIndex:2];
            [enc setBytes:&params length:sizeof(params) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(hidden_dim, batch_tokens, 1)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        if (out_gpu_ms) {
            *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        }
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

int kont_metal_vpt_moe_dispatch_q4_0(kont_metal_vpt_moe_ctx_t *ctx,
                                     void *mtl_command_queue_opaque,
                                     uint32_t layer_idx,
                                     uint32_t batch_tokens,
                                     uint32_t top_k,
                                     uint32_t hidden_dim,
                                     uint32_t ffn_dim,
                                     uint32_t act_kind,
                                     void *buf_x_opaque,
                                     void *buf_expert_ids_opaque,
                                     void *buf_expert_weights_opaque,
                                     void *buf_mid_opaque,
                                     void *buf_y_opaque,
                                     uint64_t gpu_dispatch_epoch,
                                     double *out_gpu_ms) {
    return vpt_dispatch_internal(ctx, mtl_command_queue_opaque, layer_idx,
                                 batch_tokens, top_k, hidden_dim, ffn_dim,
                                 act_kind, 0,
                                 buf_x_opaque, buf_expert_ids_opaque,
                                 buf_expert_weights_opaque, buf_mid_opaque,
                                 buf_y_opaque, gpu_dispatch_epoch, out_gpu_ms);
}

int kont_metal_vpt_moe_dispatch_mixed_amx(kont_metal_vpt_moe_ctx_t *ctx,
                                          void *mtl_command_queue_opaque,
                                          uint32_t layer_idx,
                                          uint32_t batch_tokens,
                                          uint32_t top_k,
                                          uint32_t hidden_dim,
                                          uint32_t ffn_dim,
                                          uint32_t act_kind,
                                          void *buf_x_opaque,
                                          void *buf_expert_ids_opaque,
                                          void *buf_expert_weights_opaque,
                                          void *buf_mid_opaque,
                                          void *buf_y_opaque,
                                          uint64_t gpu_dispatch_epoch,
                                          double *out_gpu_ms) {
    return vpt_dispatch_internal(ctx, mtl_command_queue_opaque, layer_idx,
                                 batch_tokens, top_k, hidden_dim, ffn_dim,
                                 act_kind, 1,
                                 buf_x_opaque, buf_expert_ids_opaque,
                                 buf_expert_weights_opaque, buf_mid_opaque,
                                 buf_y_opaque, gpu_dispatch_epoch, out_gpu_ms);
}

int kont_metal_vpt_moe_dispatch_multilayer_amx(kont_metal_vpt_moe_ctx_t *ctx,
                                               void *mtl_command_queue_opaque,
                                               uint32_t layer_start,
                                               uint32_t layer_count,
                                               uint32_t batch_tokens,
                                               uint32_t top_k,
                                               uint32_t hidden_dim,
                                               uint32_t ffn_dim,
                                               uint32_t act_kind,
                                               void *buf_x_ping_opaque,
                                               void *buf_y_pong_opaque,
                                               void *buf_ids_all_layers_opaque,
                                               void *buf_wts_all_layers_opaque,
                                               void *buf_mid_opaque,
                                               uint64_t gpu_dispatch_epoch,
                                               double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !buf_x_ping_opaque || !buf_y_pong_opaque ||
        !buf_ids_all_layers_opaque || !buf_wts_all_layers_opaque || !buf_mid_opaque) return -1;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS) return -1;
    if (batch_tokens == 0u || top_k == 0u) return -1;
    if (!kont_apple_vpt_amx_tile_ok(KONT_APPLE_AMX_TILE_M, hidden_dim, ffn_dim,
                                    KONT_APPLE_AMX_MAX_SG_PER_TG)) return -1;

    uint32_t active_bank = 0u;
    const kont_gpu_expert_pte_t *ptes = NULL;
    size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    if (active_bank >= ctx->bank_count) return -2;

    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -1;

    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);

    @autoreleasepool {
        id<MTLCommandQueue> q  = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bping    = (__bridge id<MTLBuffer>)buf_x_ping_opaque;
        id<MTLBuffer> bpong    = (__bridge id<MTLBuffer>)buf_y_pong_opaque;
        id<MTLBuffer> bids_all = (__bridge id<MTLBuffer>)buf_ids_all_layers_opaque;
        id<MTLBuffer> bwts_all = (__bridge id<MTLBuffer>)buf_wts_all_layers_opaque;
        id<MTLBuffer> bmid     = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> bvpt     = ctx->bank_bufs[active_bank];

        size_t need_out_bk = (size_t)batch_tokens * (size_t)top_k * (size_t)hidden_dim * sizeof(float);
        if (!ctx->buf_out_bk || ctx->out_bk_cap < need_out_bk) {
            ctx->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared];
            if (!ctx->buf_out_bk) return -5;
            ctx->out_bk_cap = need_out_bk;
        }

        const uint32_t pairs = batch_tokens * top_k;
        const uint32_t *all_ids = (const uint32_t *)bids_all.contents;
        kont_vpt_group_desc_t *all_grps = (kont_vpt_group_desc_t *)ctx->buf_groups.contents;
        uint32_t *all_stok = (uint32_t *)ctx->buf_sorted_tok.contents;
        uint32_t *all_sbk  = (uint32_t *)ctx->buf_sorted_bk.contents;

        uint32_t layer_ngroups[KONT_VPT_MAX_PIPE_LAYERS];
        uint64_t union_strata_mask = 0ULL;
        uint32_t gu_dt_mask = 0u, dn_dt_mask = 0u;

        const uint32_t pareto_cap = kont_apple_vpt_amx_select_group_cap(batch_tokens);
        const int use_fp16_k64 = kont_apple_vpt_amx_fp16_k64_ok(pareto_cap, hidden_dim, ffn_dim,
                                                                KONT_APPLE_AMX_MAX_SG_PER_TG);
        const int use_mesh2d = (use_fp16_k64 && pareto_cap == KONT_APPLE_AMX_MESH2D_M &&
                                kont_apple_vpt_amx_mesh2d_m64_ok(hidden_dim, ffn_dim, KONT_APPLE_AMX_MESH2D_SG_COUNT)) ? 1 : 0;
        const int use_m32 = (batch_tokens > 16u) ? 1 : 0;
        const uint32_t amx_grp_max = use_fp16_k64 ? pareto_cap
                                                  : (use_m32 ? KONT_APPLE_AMX_WAVE_GROUP_MAX : KONT_APPLE_AMX_TILE_M);
        const uint32_t tg_rows = use_mesh2d ? KONT_APPLE_AMX_MESH2D_N
                                            : (use_fp16_k64 ? kont_apple_vpt_amx_fp16_k64_tg_rows(pareto_cap) : 32u);
        const uint32_t tg_threads = use_mesh2d ? KONT_APPLE_AMX_MESH2D_THREADS : 128u;

        for (uint32_t li = 0u; li < layer_count; ++li) {
            uint32_t layer = layer_start + li;
            kont_vpt_group_desc_t *lgrps = all_grps + (size_t)li * KONT_VPT_MAX_WAVE_GROUPS;
            uint32_t *lstok = all_stok + (size_t)li * KONT_VPT_MAX_WAVE_PAIRS;
            uint32_t *lsbk  = all_sbk  + (size_t)li * KONT_VPT_MAX_WAVE_PAIRS;
            uint32_t ng = vpt_build_coalesced_groups(
                all_ids + (size_t)li * pairs,
                batch_tokens, top_k, st.n_experts, amx_grp_max,
                lgrps, lstok, lsbk);
            if (ng == 0u) return -6;
            layer_ngroups[li] = ng;

            for (uint32_t g = 0u; g < ng; ++g) {
                uint64_t pte_idx = 0ULL;
                if (!kont_gpu_vpt_index(layer, lgrps[g].expert_id, st.n_layers, st.n_experts, &pte_idx)) return -7;
                const kont_gpu_expert_pte_t *pe = &ptes[pte_idx];
                if (!kont_gpu_vpt_pte_dtype_covers(pe, hidden_dim, ffn_dim)) return -7;
                uint32_t dtg = pe->dtype_flags & 0xFFu;
                uint32_t dtu = (pe->dtype_flags >> 8u) & 0xFFu;
                uint32_t dtd = (pe->dtype_flags >> 16u) & 0xFFu;
                gu_dt_mask |= (dtg == dtu && dtg < 4u) ? (1u << dtg) : (1u << 7u);
                dn_dt_mask |= (dtd < 4u) ? (1u << dtd) : (1u << 7u);
                uint32_t gs = 0u, us = 0u, ds = 0u;
                kont_gpu_vpt_pte_strata(pe, &gs, &us, &ds);
                if (gs < 64u) union_strata_mask |= (1ULL << gs);
                if (us < 64u) union_strata_mask |= (1ULL << us);
                if (ds < 64u) union_strata_mask |= (1ULL << ds);
            }
        }
        uint32_t gu_slot = (gu_dt_mask == 1u) ? 1u : (gu_dt_mask == 2u) ? 2u : (gu_dt_mask == 4u) ? 3u : (gu_dt_mask == 8u) ? 4u : 0u;
        uint32_t dn_slot = (dn_dt_mask == 1u) ? 1u : (dn_dt_mask == 2u) ? 2u : (dn_dt_mask == 4u) ? 3u : (dn_dt_mask == 8u) ? 4u : 0u;
        id<MTLComputePipelineState> pso_gu_sel = use_fp16_k64
            ? ((pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_gu_m8[gu_slot]
               : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_gu_m16[gu_slot]
               : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_gu_m32[gu_slot]
                                                               : ctx->pso_amx_fp16_k64_gu_m64[gu_slot])
            : (use_m32 ? ctx->pso_amx_gate_up_mixed : ctx->pso_amx_gate_up_m8);
        id<MTLComputePipelineState> pso_dn_sel = use_fp16_k64
            ? ((pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_dn_m8[dn_slot]
               : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_dn_m16[dn_slot]
               : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_dn_m32[dn_slot]
                                                               : ctx->pso_amx_fp16_k64_dn_m64[dn_slot])
            : (use_m32 ? ctx->pso_amx_down_mixed : ctx->pso_amx_down_m8);

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA];
        uint32_t n_strata = 0u;
        if (kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, union_strata_mask, raw_strata,
                                                      KONT_GPU_VPT_MAX_STRATA, &n_strata) != 0 ||
            n_strata == 0u) {
            return -3;
        }
        __unsafe_unretained id<MTLResource> res_list[KONT_GPU_VPT_MAX_STRATA];
        for (uint32_t i = 0u; i < n_strata; ++i) {
            res_list[i] = (__bridge id<MTLResource>)raw_strata[i];
        }

        /* ONE single command buffer & ONE compute encoder for ALL `layer_count` layers! */
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        uint32_t tg_x_gu = (ffn_dim + tg_rows - 1u) / tg_rows;
        uint32_t tg_x_dn = (hidden_dim + tg_rows - 1u) / tg_rows;

        for (uint32_t li = 0u; li < layer_count; ++li) {
            id<MTLBuffer> cur_in  = ((li & 1u) == 0u) ? bping : bpong;
            id<MTLBuffer> cur_out = ((li & 1u) == 0u) ? bpong : bping;
            NSUInteger grp_byte_off  = (NSUInteger)li * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
            NSUInteger pair_byte_off = (NSUInteger)li * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t);
            NSUInteger wts_byte_off  = (NSUInteger)li * (NSUInteger)pairs * sizeof(float);

            kont_vpt_moe_params_t params = {
                layer_start + li, st.n_experts, batch_tokens, top_k,
                hidden_dim, ffn_dim, act_kind, layer_ngroups[li]
            };

            [enc setComputePipelineState:pso_gu_sel];
            [enc setBuffer:bvpt                offset:0             atIndex:0];
            [enc setBuffer:cur_in              offset:0             atIndex:1];
            [enc setBuffer:ctx->buf_groups     offset:grp_byte_off  atIndex:2];
            [enc setBuffer:ctx->buf_sorted_tok offset:pair_byte_off atIndex:3];
            [enc setBuffer:ctx->buf_sorted_bk  offset:pair_byte_off atIndex:4];
            [enc setBuffer:bmid                offset:0             atIndex:5];
            [enc setBytes:&params length:sizeof(params) atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_gu, layer_ngroups[li], 1)
                threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];

            [enc setComputePipelineState:pso_dn_sel];
            [enc setBuffer:bvpt               offset:0             atIndex:0];
            [enc setBuffer:bmid               offset:0             atIndex:1];
            [enc setBuffer:ctx->buf_groups    offset:grp_byte_off  atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk offset:pair_byte_off atIndex:3];
            [enc setBuffer:ctx->buf_out_bk    offset:0             atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake(tg_x_dn, layer_ngroups[li], 1)
                threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];

            if (use_fp16_k64) {
                [enc setComputePipelineState:ctx->pso_canonical_reduce_vec4];
                [enc setBuffer:ctx->buf_out_bk offset:0            atIndex:0];
                [enc setBuffer:bwts_all        offset:wts_byte_off atIndex:1];
                [enc setBuffer:cur_out         offset:0            atIndex:2];
                [enc setBytes:&params length:sizeof(params) atIndex:3];
                [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, batch_tokens, 1)
                    threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            } else {
                [enc setComputePipelineState:ctx->pso_canonical_reduce];
                [enc setBuffer:ctx->buf_out_bk offset:0            atIndex:0];
                [enc setBuffer:bwts_all        offset:wts_byte_off atIndex:1];
                [enc setBuffer:cur_out         offset:0            atIndex:2];
                [enc setBytes:&params length:sizeof(params) atIndex:3];
                [enc dispatchThreads:MTLSizeMake(hidden_dim, batch_tokens, 1)
                    threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            }
        }

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        if (out_gpu_ms) {
            *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        }
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

int kont_metal_vpt_moe_dispatch_multilayer_gpu_indirect(kont_metal_vpt_moe_ctx_t *ctx,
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
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS) return -1;
    const uint32_t pareto_cap = kont_apple_vpt_amx_select_group_cap(batch_tokens);
    if (!kont_apple_vpt_amx_fp16_k64_ok(pareto_cap, hidden_dim, ffn_dim,
                                        KONT_APPLE_AMX_MAX_SG_PER_TG)) return -1;

    uint32_t active_bank = 0u;
    const kont_gpu_expert_pte_t *ptes = NULL;
    size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    if (active_bank >= ctx->bank_count) return -2;

    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -1;

    /* Fail-closed worst-case GPU indirect group capacity verification (`REQ-EMMU-37`). */
    if (!kont_gpu_vpt_indirect_plan_ok(st.n_experts, batch_tokens, top_k, pareto_cap,
                                       KONT_VPT_MAX_WAVE_GROUPS, KONT_VPT_MAX_WAVE_PAIRS, NULL)) {
        return -1;
    }

    const int use_mesh2d = (pareto_cap == KONT_APPLE_AMX_MESH2D_M &&
                            kont_apple_vpt_amx_mesh2d_m64_ok(hidden_dim, ffn_dim, KONT_APPLE_AMX_MESH2D_SG_COUNT)) ? 1 : 0;
    const uint32_t tg_rows = use_mesh2d ? KONT_APPLE_AMX_MESH2D_N
                                        : kont_apple_vpt_amx_fp16_k64_tg_rows(pareto_cap);
    const uint32_t tg_threads = use_mesh2d ? KONT_APPLE_AMX_MESH2D_THREADS : 128u;
    const uint32_t gu_slot = (hint_gu_dtype < 4u) ? (hint_gu_dtype + 1u) : 0u;
    const uint32_t dn_slot = (hint_dn_dtype < 4u) ? (hint_dn_dtype + 1u) : 0u;

    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);

    @autoreleasepool {
        id<MTLCommandQueue> q  = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bping    = (__bridge id<MTLBuffer>)buf_x_ping_opaque;
        id<MTLBuffer> bpong    = (__bridge id<MTLBuffer>)buf_y_pong_opaque;
        id<MTLBuffer> bids_all = (__bridge id<MTLBuffer>)buf_ids_all_layers_opaque;
        id<MTLBuffer> bwts_all = (__bridge id<MTLBuffer>)buf_wts_all_layers_opaque;
        id<MTLBuffer> bmid     = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> bvpt     = ctx->bank_bufs[active_bank];

        size_t need_out_bk = (size_t)batch_tokens * (size_t)top_k * (size_t)hidden_dim * sizeof(uint16_t);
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
        for (uint32_t i = 0u; i < n_strata; ++i) {
            res_list[i] = (__bridge id<MTLResource>)raw_strata[i];
        }

        uint32_t tg_x_gu = (ffn_dim + tg_rows - 1u) / tg_rows;
        uint32_t tg_x_dn = (hidden_dim + tg_rows - 1u) / tg_rows;
        uint32_t pairs = batch_tokens * top_k;

        id<MTLComputePipelineState> pso_gu_sel =
            (pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_gu_m8[gu_slot]
            : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_gu_m16[gu_slot]
            : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_gu_m32[gu_slot]
                                                            : ctx->pso_amx_fp16_k64_gu_m64[gu_slot];
        id<MTLComputePipelineState> pso_dn_sel =
            (pareto_cap == KONT_APPLE_AMX_TILE_M) ? ctx->pso_amx_fp16_k64_dn_m8[dn_slot]
            : (pareto_cap == KONT_APPLE_AMX_M_STRIP_MEDIUM) ? ctx->pso_amx_fp16_k64_dn_m16[dn_slot]
            : (pareto_cap == KONT_APPLE_AMX_M_STRIP_LARGE)  ? ctx->pso_amx_fp16_k64_dn_m32[dn_slot]
                                                            : ctx->pso_amx_fp16_k64_dn_m64[dn_slot];

        kont_vpt_coalesce_params_t cp = {
            layer_start, st.n_experts, batch_tokens, top_k,
            hidden_dim, ffn_dim, act_kind, pareto_cap, tg_x_gu, tg_x_dn
        };

        /* ZERO CPU reads of `expert_ids`: GPU coalesces ALL `layer_count` layers in 1 grid! */
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        [enc setComputePipelineState:ctx->pso_gpu_coalesce];
        [enc setBuffer:bids_all            offset:0 atIndex:0];
        [enc setBuffer:ctx->buf_groups     offset:0 atIndex:1];
        [enc setBuffer:ctx->buf_sorted_tok offset:0 atIndex:2];
        [enc setBuffer:ctx->buf_sorted_bk  offset:0 atIndex:3];
        [enc setBuffer:ctx->buf_indirect   offset:0 atIndex:4];
        [enc setBuffer:ctx->buf_params     offset:0 atIndex:5];
        [enc setBytes:&cp length:sizeof(cp) atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(layer_count, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        for (uint32_t li = 0u; li < layer_count; ++li) {
            id<MTLBuffer> cur_in  = ((li & 1u) == 0u) ? bping : bpong;
            id<MTLBuffer> cur_out = ((li & 1u) == 0u) ? bpong : bping;
            NSUInteger grp_byte_off   = (NSUInteger)li * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
            NSUInteger pair_byte_off  = (NSUInteger)li * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t);
            NSUInteger wts_byte_off   = (NSUInteger)li * (NSUInteger)pairs * sizeof(float);
            NSUInteger param_byte_off = (NSUInteger)li * sizeof(kont_vpt_moe_params_t);
            NSUInteger gu_ind_off     = (NSUInteger)(li * 2u + 0u) * sizeof(MTLDispatchThreadgroupsIndirectArguments);
            NSUInteger dn_ind_off     = (NSUInteger)(li * 2u + 1u) * sizeof(MTLDispatchThreadgroupsIndirectArguments);

            [enc setComputePipelineState:pso_gu_sel];
            [enc setBuffer:bvpt                offset:0              atIndex:0];
            [enc setBuffer:cur_in              offset:0              atIndex:1];
            [enc setBuffer:ctx->buf_groups     offset:grp_byte_off   atIndex:2];
            [enc setBuffer:ctx->buf_sorted_tok offset:pair_byte_off  atIndex:3];
            [enc setBuffer:ctx->buf_sorted_bk  offset:pair_byte_off  atIndex:4];
            [enc setBuffer:bmid                offset:0              atIndex:5];
            [enc setBuffer:ctx->buf_params     offset:param_byte_off atIndex:6];
            [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_indirect
                                   indirectBufferOffset:gu_ind_off
                                  threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];

            [enc setComputePipelineState:pso_dn_sel];
            [enc setBuffer:bvpt               offset:0              atIndex:0];
            [enc setBuffer:bmid               offset:0              atIndex:1];
            [enc setBuffer:ctx->buf_groups    offset:grp_byte_off   atIndex:2];
            [enc setBuffer:ctx->buf_sorted_bk offset:pair_byte_off  atIndex:3];
            [enc setBuffer:ctx->buf_out_bk    offset:0              atIndex:4];
            [enc setBuffer:ctx->buf_params    offset:param_byte_off atIndex:5];
            [enc dispatchThreadgroupsWithIndirectBuffer:ctx->buf_indirect
                                   indirectBufferOffset:dn_ind_off
                                  threadsPerThreadgroup:MTLSizeMake(tg_threads, 1, 1)];

            [enc setComputePipelineState:ctx->pso_canonical_reduce_vec4];
            [enc setBuffer:ctx->buf_out_bk offset:0              atIndex:0];
            [enc setBuffer:bwts_all        offset:wts_byte_off   atIndex:1];
            [enc setBuffer:cur_out         offset:0              atIndex:2];
            [enc setBuffer:ctx->buf_params offset:param_byte_off atIndex:3];
            [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, batch_tokens, 1)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        if (out_gpu_ms) {
            *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        }
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}
