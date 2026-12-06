/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Open N-Slot Async Ring-Buffered Command Queue & Fused Routed-MoE Dispatcher
 * (`csrc/backends/metal/metal_vpt_moe_async.h`, `REQ-EMMU-41`).
 *
 * Eliminates inter-wave CPU-GPU `[cb waitUntilCompleted]` bubbles by maintaining
 * `N in {2, 4, 8, 16}` isolated scratch slots + pending Metal command buffers,
 * governed fail-closed by `kont_emmu_async_ring.h` (zero slot aliasing, strict
 * FIFO ticket retirement, and QSBR VPT-bank epoch pinning).
 */

#ifndef KONT_METAL_VPT_MOE_ASYNC_H
#define KONT_METAL_VPT_MOE_ASYNC_H

#include "kont_emmu_async_ring.h"

typedef struct {
    id<MTLBuffer>        buf_bucket_groups;
    id<MTLBuffer>        buf_sorted_tok;
    id<MTLBuffer>        buf_sorted_bk;
    id<MTLBuffer>        buf_bucket_indirect;
    id<MTLBuffer>        buf_bucket_params;
    id<MTLBuffer>        buf_out_bk;
    size_t               out_bk_cap;
    id<MTLCommandBuffer> pending_cb;
} kont_metal_async_slot_t;

struct kont_metal_vpt_moe_async_ring {
    kont_metal_vpt_moe_ctx_t    *ctx;
    kont_emmu_async_ring_state_t state;
    kont_metal_async_slot_t      slots[KONT_ASYNC_RING_MAX_DEPTH];
};

typedef struct {
    uint32_t batch_tokens;
    uint32_t n_experts;
    uint32_t top_k;
    uint32_t hidden_dim;
} kont_vpt_router_params_t;

int kont_metal_vpt_moe_async_create(kont_metal_vpt_moe_ctx_t *ctx,
                                    uint32_t ring_depth,
                                    kont_metal_vpt_moe_async_ring_t **out_ring) {
    if (!ctx || !out_ring || !kont_emmu_async_ring_depth_ok(ring_depth)) return -1;
    kont_metal_vpt_moe_async_ring_t *r = (kont_metal_vpt_moe_async_ring_t *)calloc(1u, sizeof(*r));
    if (!r) return -2;
    r->ctx = ctx;
    if (kont_emmu_async_ring_init(&r->state, ring_depth) != 0) { free(r); return -1; }
    @autoreleasepool {
        id<MTLDevice> dev = ctx->device;
        for (uint32_t s = 0u; s < ring_depth; ++s) {
            r->slots[s].buf_bucket_groups   = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_APPLE_VPT_BUCKET_COUNT * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t)) options:MTLResourceStorageModeShared];
            r->slots[s].buf_sorted_tok      = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
            r->slots[s].buf_sorted_bk       = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t)) options:MTLResourceStorageModeShared];
            r->slots[s].buf_bucket_indirect = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_APPLE_VPT_BUCKET_COUNT * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments)) options:MTLResourceStorageModeShared];
            r->slots[s].buf_bucket_params   = [dev newBufferWithLength:(NSUInteger)(KONT_VPT_MAX_PIPE_LAYERS * KONT_APPLE_VPT_BUCKET_COUNT * sizeof(kont_vpt_moe_params_t)) options:MTLResourceStorageModeShared];
            if (!r->slots[s].buf_bucket_groups || !r->slots[s].buf_sorted_tok ||
                !r->slots[s].buf_sorted_bk || !r->slots[s].buf_bucket_indirect ||
                !r->slots[s].buf_bucket_params) {
                kont_metal_vpt_moe_async_destroy(r);
                return -3;
            }
        }
    }
    *out_ring = r;
    return 0;
}

void kont_metal_vpt_moe_async_destroy(kont_metal_vpt_moe_async_ring_t *ring) {
    if (!ring) return;
    @autoreleasepool {
        for (uint32_t s = 0u; s < KONT_ASYNC_RING_MAX_DEPTH; ++s) {
            if (ring->slots[s].pending_cb) {
                [ring->slots[s].pending_cb waitUntilCompleted];
                ring->slots[s].pending_cb = nil;
            }
            ring->slots[s].buf_bucket_groups = nil;
            ring->slots[s].buf_sorted_tok = nil;
            ring->slots[s].buf_sorted_bk = nil;
            ring->slots[s].buf_bucket_indirect = nil;
            ring->slots[s].buf_bucket_params = nil;
            ring->slots[s].buf_out_bk = nil;
        }
    }
    free(ring);
}

static int vpt_submit_bucketed_async_impl(kont_metal_vpt_moe_async_ring_t *ring,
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
                                          void *buf_w_router_all_opaque, /* NULL => pre-routed ids/wts */
                                          void *buf_x_ping_opaque,
                                          void *buf_y_pong_opaque,
                                          void *buf_ids_all_layers_opaque,
                                          void *buf_wts_all_layers_opaque,
                                          void *buf_mid_opaque,
                                          uint64_t gpu_dispatch_epoch,
                                          uint64_t *out_ticket_seq) {
    if (!ring || !ring->ctx || !mtl_command_queue_opaque || !buf_x_ping_opaque || !buf_y_pong_opaque ||
        !buf_ids_all_layers_opaque || !buf_wts_all_layers_opaque || !buf_mid_opaque || !out_ticket_seq) return -1;
    kont_metal_vpt_moe_ctx_t *ctx = ring->ctx;
    if (layer_count == 0u || layer_count > KONT_VPT_MAX_PIPE_LAYERS || batch_tokens == 0u || top_k == 0u) return -1;
    if (!kont_apple_vpt_sw8_blk32_ok(hidden_dim, ffn_dim, KONT_APPLE_VPT_GEMV_SUBWARP_LANES, KONT_APPLE_VPT_GEMV_BLOCK_WEIGHTS)) return -1;
    if (!kont_apple_vpt_amx_mesh2d_m64_ok(hidden_dim, ffn_dim, KONT_APPLE_AMX_MESH2D_SG_COUNT)) return -1;

    uint32_t active_bank = 0u;
    const kont_gpu_expert_pte_t *ptes = NULL; size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (layer_start + layer_count > st.n_layers) return -2;
    if (buf_w_router_all_opaque && !kont_emmu_router_topk_plan_ok(batch_tokens, st.n_experts, top_k, hidden_dim)) return -1;

    uint32_t worst_groups = 0u;
    if (!kont_gpu_vpt_indirect_plan_ok(st.n_experts, batch_tokens, top_k, KONT_APPLE_AMX_MESH2D_M,
                                        KONT_VPT_MAX_WAVE_GROUPS, KONT_VPT_MAX_WAVE_PAIRS, &worst_groups)) return -1;

    uint32_t slot_idx = 0u; uint64_t tk_seq = 0ULL;
    int acq_rc = kont_emmu_async_ring_acquire(&ring->state, gpu_dispatch_epoch, &slot_idx, &tk_seq);
    if (acq_rc != 0) return acq_rc;

    uint32_t gu_slot = (hint_gu_dtype < 4u) ? (hint_gu_dtype + 1u) : 0u;
    uint32_t dn_slot = (hint_dn_dtype < 4u) ? (hint_dn_dtype + 1u) : 0u;
    uint32_t max_bkt = kont_apple_vpt_bucket_for_count((batch_tokens > KONT_APPLE_AMX_MESH2D_M) ? KONT_APPLE_AMX_MESH2D_M : batch_tokens);

    kont_emmu_gpu_vpt_mark_bank_in_flight(ctx->vpt, active_bank, gpu_dispatch_epoch);
    kont_metal_async_slot_t *sl = &ring->slots[slot_idx];

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bping = (__bridge id<MTLBuffer>)buf_x_ping_opaque;
        id<MTLBuffer> bpong = (__bridge id<MTLBuffer>)buf_y_pong_opaque;
        id<MTLBuffer> bids_all = (__bridge id<MTLBuffer>)buf_ids_all_layers_opaque;
        id<MTLBuffer> bwts_all = (__bridge id<MTLBuffer>)buf_wts_all_layers_opaque;
        id<MTLBuffer> bmid = (__bridge id<MTLBuffer>)buf_mid_opaque;
        id<MTLBuffer> bwrouter = buf_w_router_all_opaque ? (__bridge id<MTLBuffer>)buf_w_router_all_opaque : nil;
        id<MTLBuffer> bvpt = ctx->bank_bufs[active_bank];

        uint32_t pairs = batch_tokens * top_k;
        size_t need_out_bk = (size_t)pairs * (size_t)hidden_dim * sizeof(float);
        if (!sl->buf_out_bk || sl->out_bk_cap < need_out_bk) {
            sl->buf_out_bk = [ctx->device newBufferWithLength:need_out_bk options:MTLResourceStorageModeShared];
            if (!sl->buf_out_bk) { uint32_t dummy = 0u; kont_emmu_async_ring_retire(&ring->state, tk_seq, &dummy); return -5; }
            sl->out_bk_cap = need_out_bk;
        }

        void *raw_strata[KONT_GPU_VPT_MAX_STRATA]; uint32_t n_strata = 0u;
        int rc_s = (strata_mask != 0ULL)
            ? kont_emmu_gpu_vpt_collect_strata_for_mask(ctx->vpt, strata_mask, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata)
            : kont_emmu_gpu_vpt_collect_active_strata(ctx->vpt, raw_strata, KONT_GPU_VPT_MAX_STRATA, &n_strata);
        if (rc_s != 0 || n_strata == 0u) { uint32_t dummy = 0u; kont_emmu_async_ring_retire(&ring->state, tk_seq, &dummy); return -3; }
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
            layer_start, st.n_experts, batch_tokens, top_k, hidden_dim, ffn_dim, act_kind, KONT_APPLE_AMX_MESH2D_M, {0}, {0}
        };
        for (uint32_t b = 0u; b < KONT_APPLE_VPT_BUCKET_COUNT; ++b) {
            cp.tg_x_gu[b] = (ffn_dim + kBktRows[b] - 1u) / kBktRows[b];
            cp.tg_x_dn[b] = (hidden_dim + kBktRows[b] - 1u) / kBktRows[b];
        }

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc useResources:res_list count:(NSUInteger)n_strata usage:MTLResourceUsageRead];

        if (!bwrouter) {
            [enc setComputePipelineState:ctx->pso_gpu_coalesce_bucketed];
            [enc setBuffer:bids_all                offset:0 atIndex:0];
            [enc setBuffer:sl->buf_bucket_groups   offset:0 atIndex:1];
            [enc setBuffer:sl->buf_sorted_tok      offset:0 atIndex:2];
            [enc setBuffer:sl->buf_sorted_bk       offset:0 atIndex:3];
            [enc setBuffer:sl->buf_bucket_indirect offset:0 atIndex:4];
            [enc setBuffer:sl->buf_bucket_params   offset:0 atIndex:5];
            [enc setBytes:&cp length:sizeof(cp) atIndex:6];
            [enc dispatchThreadgroups:MTLSizeMake(layer_count, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }

        kont_vpt_router_params_t rp = { batch_tokens, st.n_experts, top_k, hidden_dim };
        for (uint32_t li = 0u; li < layer_count; ++li) {
            id<MTLBuffer> cur_in  = ((li & 1u) == 0u) ? bping : bpong;
            id<MTLBuffer> cur_out = ((li & 1u) == 0u) ? bpong : bping;
            NSUInteger pair_off = (NSUInteger)li * KONT_VPT_MAX_WAVE_PAIRS * sizeof(uint32_t);
            NSUInteger ids_off  = (NSUInteger)li * (NSUInteger)pairs * sizeof(uint32_t);
            NSUInteger wts_off  = (NSUInteger)li * (NSUInteger)pairs * sizeof(float);

            if (bwrouter) {
                /* Fused on-GPU Router-TopK-Softmax -> single-layer GPU bucketed coalescer! */
                NSUInteger wr_off = (NSUInteger)li * (NSUInteger)st.n_experts * (NSUInteger)hidden_dim * sizeof(float);
                [enc setComputePipelineState:ctx->pso_router_topk_softmax];
                [enc setBuffer:cur_in   offset:0       atIndex:0];
                [enc setBuffer:bwrouter offset:wr_off  atIndex:1];
                [enc setBuffer:bids_all offset:ids_off atIndex:2];
                [enc setBuffer:bwts_all offset:wts_off atIndex:3];
                [enc setBytes:&rp length:sizeof(rp) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(batch_tokens, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

                kont_vpt_bucket_coalesce_params_t cp1 = cp;
                cp1.layer_start = layer_start + li;
                NSUInteger l_goff = (NSUInteger)li * KONT_APPLE_VPT_BUCKET_COUNT * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
                NSUInteger l_ioff = (NSUInteger)li * KONT_APPLE_VPT_BUCKET_COUNT * 2u * sizeof(MTLDispatchThreadgroupsIndirectArguments);
                NSUInteger l_poff = (NSUInteger)li * KONT_APPLE_VPT_BUCKET_COUNT * sizeof(kont_vpt_moe_params_t);
                [enc setComputePipelineState:ctx->pso_gpu_coalesce_bucketed];
                [enc setBuffer:bids_all                offset:ids_off  atIndex:0];
                [enc setBuffer:sl->buf_bucket_groups   offset:l_goff   atIndex:1];
                [enc setBuffer:sl->buf_sorted_tok      offset:pair_off atIndex:2];
                [enc setBuffer:sl->buf_sorted_bk       offset:pair_off atIndex:3];
                [enc setBuffer:sl->buf_bucket_indirect offset:l_ioff   atIndex:4];
                [enc setBuffer:sl->buf_bucket_params   offset:l_poff   atIndex:5];
                [enc setBytes:&cp1 length:sizeof(cp1) atIndex:6];
                [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }

            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * KONT_APPLE_VPT_BUCKET_COUNT + b;
                NSUInteger goff = (NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
                NSUInteger poff = (NSUInteger)slot * sizeof(kont_vpt_moe_params_t);
                NSUInteger ioff = (NSUInteger)(slot * 2u + 0u) * sizeof(MTLDispatchThreadgroupsIndirectArguments);
                [enc setComputePipelineState:pso_gu[b]];
                [enc setBuffer:bvpt                  offset:0        atIndex:0];
                [enc setBuffer:cur_in                offset:0        atIndex:1];
                [enc setBuffer:sl->buf_bucket_groups offset:goff     atIndex:2];
                [enc setBuffer:sl->buf_sorted_tok    offset:pair_off atIndex:3];
                [enc setBuffer:sl->buf_sorted_bk     offset:pair_off atIndex:4];
                [enc setBuffer:bmid                  offset:0        atIndex:5];
                [enc setBuffer:sl->buf_bucket_params offset:poff     atIndex:6];
                [enc dispatchThreadgroupsWithIndirectBuffer:sl->buf_bucket_indirect
                                       indirectBufferOffset:ioff
                                      threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            for (uint32_t b = 0u; b <= max_bkt; ++b) {
                uint32_t slot = li * KONT_APPLE_VPT_BUCKET_COUNT + b;
                NSUInteger goff = (NSUInteger)slot * KONT_VPT_MAX_WAVE_GROUPS * sizeof(kont_vpt_group_desc_t);
                NSUInteger poff = (NSUInteger)slot * sizeof(kont_vpt_moe_params_t);
                NSUInteger ioff = (NSUInteger)(slot * 2u + 1u) * sizeof(MTLDispatchThreadgroupsIndirectArguments);
                [enc setComputePipelineState:pso_dn[b]];
                [enc setBuffer:bvpt                  offset:0        atIndex:0];
                [enc setBuffer:bmid                  offset:0        atIndex:1];
                [enc setBuffer:sl->buf_bucket_groups offset:goff     atIndex:2];
                [enc setBuffer:sl->buf_sorted_bk     offset:pair_off atIndex:3];
                [enc setBuffer:sl->buf_out_bk        offset:0        atIndex:4];
                [enc setBuffer:sl->buf_bucket_params offset:poff     atIndex:5];
                [enc dispatchThreadgroupsWithIndirectBuffer:sl->buf_bucket_indirect
                                       indirectBufferOffset:ioff
                                      threadsPerThreadgroup:MTLSizeMake(kBktThr[b], 1, 1)];
            }
            NSUInteger red_poff = (NSUInteger)(li * KONT_APPLE_VPT_BUCKET_COUNT) * sizeof(kont_vpt_moe_params_t);
            [enc setComputePipelineState:ctx->pso_canonical_reduce_vec4];
            [enc setBuffer:sl->buf_out_bk        offset:0        atIndex:0];
            [enc setBuffer:bwts_all              offset:wts_off  atIndex:1];
            [enc setBuffer:cur_out               offset:0        atIndex:2];
            [enc setBuffer:sl->buf_bucket_params offset:red_poff atIndex:3];
            [enc dispatchThreads:MTLSizeMake(hidden_dim >> 2u, batch_tokens, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }
        [enc endEncoding];
        [cb commit]; /* Non-blocking async submit: zero host-sync bubble! */
        sl->pending_cb = cb;
    }
    *out_ticket_seq = tk_seq;
    return 0;
}

int kont_metal_vpt_moe_submit_bucketed_async(kont_metal_vpt_moe_async_ring_t *ring,
                                             void *mtl_command_queue_opaque,
                                             uint32_t layer_start, uint32_t layer_count,
                                             uint32_t batch_tokens, uint32_t top_k,
                                             uint32_t hidden_dim, uint32_t ffn_dim,
                                             uint32_t act_kind, uint64_t strata_mask,
                                             uint32_t hint_gu_dtype, uint32_t hint_dn_dtype,
                                             void *buf_x_ping_opaque, void *buf_y_pong_opaque,
                                             void *buf_ids_all_layers_opaque, void *buf_wts_all_layers_opaque,
                                             void *buf_mid_opaque, uint64_t gpu_dispatch_epoch,
                                             uint64_t *out_ticket_seq) {
    return vpt_submit_bucketed_async_impl(ring, mtl_command_queue_opaque, layer_start, layer_count,
                                          batch_tokens, top_k, hidden_dim, ffn_dim, act_kind, strata_mask,
                                          hint_gu_dtype, hint_dn_dtype, NULL, buf_x_ping_opaque, buf_y_pong_opaque,
                                          buf_ids_all_layers_opaque, buf_wts_all_layers_opaque, buf_mid_opaque,
                                          gpu_dispatch_epoch, out_ticket_seq);
}

int kont_metal_vpt_moe_submit_routed_async(kont_metal_vpt_moe_async_ring_t *ring,
                                           void *mtl_command_queue_opaque,
                                           uint32_t layer_start, uint32_t layer_count,
                                           uint32_t batch_tokens, uint32_t top_k,
                                           uint32_t hidden_dim, uint32_t ffn_dim,
                                           uint32_t act_kind, uint64_t strata_mask,
                                           uint32_t hint_gu_dtype, uint32_t hint_dn_dtype,
                                           void *buf_w_router_all_opaque,
                                           void *buf_x_ping_opaque, void *buf_y_pong_opaque,
                                           void *buf_ids_all_layers_opaque, void *buf_wts_all_layers_opaque,
                                           void *buf_mid_opaque, uint64_t gpu_dispatch_epoch,
                                           uint64_t *out_ticket_seq) {
    if (!buf_w_router_all_opaque) return -1;
    return vpt_submit_bucketed_async_impl(ring, mtl_command_queue_opaque, layer_start, layer_count,
                                          batch_tokens, top_k, hidden_dim, ffn_dim, act_kind, strata_mask,
                                          hint_gu_dtype, hint_dn_dtype, buf_w_router_all_opaque,
                                          buf_x_ping_opaque, buf_y_pong_opaque,
                                          buf_ids_all_layers_opaque, buf_wts_all_layers_opaque, buf_mid_opaque,
                                          gpu_dispatch_epoch, out_ticket_seq);
}

int kont_metal_vpt_moe_wait_ticket(kont_metal_vpt_moe_async_ring_t *ring,
                                   uint64_t ticket_seq,
                                   double *out_gpu_ms) {
    if (!ring) return -1;
    uint32_t slot_idx = 0u;
    int rc = kont_emmu_async_ring_retire(&ring->state, ticket_seq, &slot_idx);
    if (rc != 0) return rc;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = ring->slots[slot_idx].pending_cb;
        ring->slots[slot_idx].pending_cb = nil;
        if (!cb) return -4;
        [cb waitUntilCompleted];
        if (out_gpu_ms) *out_gpu_ms = ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        return ([cb status] == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

#endif /* KONT_METAL_VPT_MOE_ASYNC_H */
