/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 3 On-GPU Live Cold-Tail Q4_K -> Q2_EMMU Requantizer &
 * Open N-Bank Disjoint Async Overlapped Mega-Wave Ring Executor
 * (`REQ-EMMU-70..71`, `csrc/backends/metal/metal_vpt_moe_tiered_ring.h`).
 */

#ifndef KONT_METAL_VPT_MOE_TIERED_RING_H
#define KONT_METAL_VPT_MOE_TIERED_RING_H

#include "kont_emmu_tiered_vpt_ring.h"

typedef struct {
    uint32_t n_rows;
    uint32_t n_cols;
    uint32_t n_k32;
    uint32_t _pad;
} kont_vpt_requant_q2_params_t;

int kont_metal_vpt_requant_q4k_to_q2_emmu(kont_metal_vpt_moe_ctx_t *ctx,
                                          void *mtl_command_queue_opaque,
                                          void *src_q4k_buf_opaque,
                                          size_t src_byte_offset,
                                          void *dst_q2_buf_opaque,
                                          size_t dst_byte_offset,
                                          uint32_t n_rows,
                                          uint32_t n_cols,
                                          double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !src_q4k_buf_opaque || !dst_q2_buf_opaque) return -1;
    if (n_rows == 0u || n_cols == 0u || (n_cols & 255u) != 0u) return -1;
    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bsrc = (__bridge id<MTLBuffer>)src_q4k_buf_opaque;
        id<MTLBuffer> bdst = (__bridge id<MTLBuffer>)dst_q2_buf_opaque;
        uint32_t n_k32 = n_cols >> 5u;
        kont_vpt_requant_q2_params_t rp = { n_rows, n_cols, n_k32, 0u };
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:ctx->pso_requant_q4k_to_q2_emmu];
        [enc setBuffer:bsrc offset:(NSUInteger)src_byte_offset atIndex:0];
        [enc setBuffer:bdst offset:(NSUInteger)dst_byte_offset atIndex:1];
        [enc setBytes:&rp length:sizeof(rp) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(n_k32, n_rows, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -6;
        if (out_gpu_ms) *out_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;
        return 0;
    }
}

int kont_metal_vpt_execute_megawave_ring(kont_metal_vpt_moe_ctx_t *ctx,
                                         void *mtl_command_queue_opaque,
                                         uint32_t layer_start,
                                         uint32_t layer_count,
                                         const kont_metal_oopp_pyramid_desc_t *oopp_desc,
                                         const kont_metal_epistemic_bypass_desc_t *bypass_desc,
                                         const kont_metal_megawave_dispatch_cfg_t *megawave_cfg,
                                         uint32_t n_waves,
                                         uint32_t n_banks,
                                         const kont_metal_megawave_ring_bank_t *ring_banks,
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
                                         uint64_t base_dispatch_epoch,
                                         double *out_total_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !ring_banks || !layer_descs || n_waves == 0u) return -1;
    if (n_banks < KONT_MEGAWAVE_RING_MIN_BANKS || n_banks > KONT_MEGAWAVE_RING_MAX_BANKS) return -1;
    uint64_t tot_b = 0ULL, avail_b = 0ULL;
    uint32_t plvl = kont_apple_query_os_pressure_level(&tot_b, &avail_b);
    uint32_t avail_mib = (uint32_t)(avail_b >> 20u);
    uint32_t ws_mib = (megawave_cfg && megawave_cfg->max_workspace_mib > 0u) ? megawave_cfg->max_workspace_mib : 128u;
    uint32_t head_mib = (megawave_cfg && megawave_cfg->min_live_headroom_mib > 0u) ? megawave_cfg->min_live_headroom_mib : 4096u;
    uint32_t max_inflight = kont_megawave_ring_admit_ok(n_banks, 1u, ws_mib, avail_mib, head_mib, plvl) ? n_banks : 1u;

    kont_metal_megawave_dispatch_cfg_t local_cfg = {0};
    if (megawave_cfg != NULL) local_cfg = *megawave_cfg;
    local_cfg.ring_banks = n_banks;
    const kont_metal_megawave_dispatch_cfg_t *eff_cfg = (megawave_cfg != NULL) ? &local_cfg : NULL;

    void *inflight_cbs[KONT_MEGAWAVE_RING_MAX_BANKS] = { NULL, NULL, NULL, NULL };
    uint32_t head_idx = 0u, inflight = 0u;
    double gpu_sum = 0.0;
    for (uint32_t w = 0u; w < n_waves; ++w) {
        uint64_t ep = base_dispatch_epoch + (uint64_t)w;
        uint32_t bslot = kont_megawave_ring_slot(ep, n_banks);
        const kont_metal_megawave_ring_bank_t *rb = &ring_banks[bslot];
        void *cb = NULL;
        int rc = kont_metal_vpt_dispatch_megawave_slc_async(
            ctx, mtl_command_queue_opaque, layer_start, layer_count, oopp_desc, bypass_desc, eff_cfg,
            batch_tokens, top_k, k_min, mass_threshold_bps, hidden_dim, sparse_ffn_dim,
            shared_ffn_dim, shared_dtype_code, act_kind, add_residual, strata_mask,
            hint_gu_dtype, hint_dn_dtype, layer_descs,
            rb->buf_x_ping_opaque, rb->buf_y_pong_opaque,
            rb->buf_ids_all_layers_opaque, rb->buf_wts_all_layers_opaque, rb->buf_mid_opaque,
            ep, &cb);
        if (rc != 0) {
            while (inflight > 0u) {
                (void)kont_metal_vpt_await_cb(inflight_cbs[head_idx], NULL);
                inflight_cbs[head_idx] = NULL;
                head_idx = (head_idx + 1u) % KONT_MEGAWAVE_RING_MAX_BANKS;
                inflight--;
            }
            return rc;
        }
        uint32_t tail_idx = (head_idx + inflight) % KONT_MEGAWAVE_RING_MAX_BANKS;
        inflight_cbs[tail_idx] = cb;
        inflight++;
        if (inflight >= max_inflight) {
            double gms = 0.0;
            int arc = kont_metal_vpt_await_cb(inflight_cbs[head_idx], &gms);
            inflight_cbs[head_idx] = NULL;
            head_idx = (head_idx + 1u) % KONT_MEGAWAVE_RING_MAX_BANKS;
            inflight--;
            if (arc != 0) return arc;
            gpu_sum += gms;
        }
    }
    while (inflight > 0u) {
        double gms = 0.0;
        int arc = kont_metal_vpt_await_cb(inflight_cbs[head_idx], &gms);
        inflight_cbs[head_idx] = NULL;
        head_idx = (head_idx + 1u) % KONT_MEGAWAVE_RING_MAX_BANKS;
        inflight--;
        if (arc != 0) return arc;
        gpu_sum += gms;
    }
    if (out_total_gpu_ms) *out_total_gpu_ms = gpu_sum;
    return 0;
}

#endif /* KONT_METAL_VPT_MOE_TIERED_RING_H */
