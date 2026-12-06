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
#include "kont_emmu_vpt_migration_dag.h"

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

int kont_metal_vpt_migrate_cold_tail_online(kont_metal_vpt_moe_ctx_t *ctx,
                                            void *mtl_command_queue_opaque,
                                            const kont_residency_cmd_t *cmd,
                                            void *src_q4k_stratum_buf_opaque,
                                            uint64_t src_q4k_base_gpu_va,
                                            void *dst_q2_stratum_buf_opaque,
                                            const kont_metal_cold_migration_cfg_t *cfg,
                                            uint32_t *out_migrated_experts,
                                            double *out_gpu_ms) {
    if (!ctx || !mtl_command_queue_opaque || !cmd || !src_q4k_stratum_buf_opaque ||
        !dst_q2_stratum_buf_opaque || !cfg) return -1;
    if (cfg->hidden_dim == 0u || (cfg->hidden_dim & 255u) != 0u ||
        cfg->ffn_dim == 0u || (cfg->ffn_dim & 255u) != 0u) return -1;

    uint32_t active_bank = 0u; const kont_gpu_expert_pte_t *ptes = NULL; size_t pte_bytes = 0u;
    if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &active_bank, &ptes, &pte_bytes) != 0) return -2;
    kont_gpu_vpt_stats_t st = {0};
    if (kont_emmu_gpu_vpt_get_stats(ctx->vpt, &st) != 0) return -2;
    if (cfg->layer_start + cfg->layer_count > st.n_layers) return -2;

    const uint32_t *hot_masks = cfg->hot_mask_override;
    if (!hot_masks && ctx->buf_slc_hot_mask != nil) {
        hot_masks = (const uint32_t *)ctx->buf_slc_hot_mask.contents;
    }
    if (!hot_masks) return -3;

    const size_t gu_q2_bytes = (size_t)cfg->ffn_dim * (cfg->hidden_dim >> 5u) * 10u;
    const size_t dn_q2_bytes = (size_t)cfg->hidden_dim * (cfg->ffn_dim >> 5u) * 10u;
    const size_t exp_q2_bytes = 2u * gu_q2_bytes + dn_q2_bytes;

    uint32_t total_mig = 0u;
    uint32_t min_layer_hot = st.n_experts;
    for (uint32_t li = 0u; li < cfg->layer_count; ++li) {
        uint32_t l = cfg->layer_start + li;
        const uint32_t *lm = hot_masks + (size_t)l * 16u;
        uint32_t lhot = 0u;
        for (uint32_t e = 0u; e < st.n_experts; ++e) {
            uint32_t is_hot = (lm[e >> 5u] >> (e & 31u)) & 1u;
            if (is_hot) lhot++;
            const kont_gpu_expert_pte_t *pe = &ptes[(size_t)l * st.n_experts + e];
            uint32_t dt_g = pe->dtype_flags & 0xFFu;
            if (kont_cold_migration_should_migrate(is_hot, cfg->audit_exact, dt_g)) total_mig++;
        }
        if (lhot < min_layer_hot) min_layer_hot = lhot;
    }
    uint64_t req_bytes = (uint64_t)total_mig * (uint64_t)exp_q2_bytes;
    kont_cold_migration_plan_t plan = {
        cfg->layer_start, cfg->layer_count, st.n_experts, min_layer_hot, cfg->min_hot_floor,
        (uint32_t)(cfg->cold_stratum_bytes >> 10u), (uint32_t)((req_bytes + 1023ULL) >> 10u),
        ctx->bank_count, cfg->audit_exact
    };
    if (!kont_cold_migration_plan_ok(&plan) || req_bytes > cfg->cold_stratum_bytes) return -4;

    @autoreleasepool {
        id<MTLCommandQueue> q = (__bridge id<MTLCommandQueue>)mtl_command_queue_opaque;
        id<MTLBuffer> bsrc = (__bridge id<MTLBuffer>)src_q4k_stratum_buf_opaque;
        id<MTLBuffer> bdst = (__bridge id<MTLBuffer>)dst_q2_stratum_buf_opaque;
        uint64_t dst_base_va = bdst.gpuAddress;
        kont_vpt_requant_q2_params_t pgu = { cfg->ffn_dim, cfg->hidden_dim, cfg->hidden_dim >> 5u, 0u };
        kont_vpt_requant_q2_params_t pdn = { cfg->hidden_dim, cfg->ffn_dim, cfg->ffn_dim >> 5u, 0u };

        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
        [enc setComputePipelineState:ctx->pso_requant_q4k_to_q2_emmu];

        size_t dst_off = 0u;
        uint32_t migrated = 0u;
        for (uint32_t li = 0u; li < cfg->layer_count; ++li) {
            uint32_t l = cfg->layer_start + li;
            const uint32_t *lm = hot_masks + (size_t)l * 16u;
            for (uint32_t e = 0u; e < st.n_experts; ++e) {
                uint32_t is_hot = (lm[e >> 5u] >> (e & 31u)) & 1u;
                kont_gpu_expert_pte_t pte = ptes[(size_t)l * st.n_experts + e];
                uint32_t dt_g = pte.dtype_flags & 0xFFu;
                if (kont_cold_migration_should_migrate(is_hot, cfg->audit_exact, dt_g)) {
                    size_t g_off = (size_t)(pte.gate_gpu_va - src_q4k_base_gpu_va);
                    size_t u_off = (size_t)(pte.up_gpu_va   - src_q4k_base_gpu_va);
                    size_t d_off = (size_t)(pte.down_gpu_va - src_q4k_base_gpu_va);
                    uint64_t ng_va = dst_base_va + dst_off;
                    [enc setBuffer:bsrc offset:(NSUInteger)g_off atIndex:0]; [enc setBuffer:bdst offset:(NSUInteger)dst_off atIndex:1];
                    [enc setBytes:&pgu length:sizeof(pgu) atIndex:2];
                    [enc dispatchThreads:MTLSizeMake(pgu.n_k32, pgu.n_rows, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
                    dst_off += gu_q2_bytes;

                    uint64_t nu_va = dst_base_va + dst_off;
                    [enc setBuffer:bsrc offset:(NSUInteger)u_off atIndex:0]; [enc setBuffer:bdst offset:(NSUInteger)dst_off atIndex:1];
                    [enc setBytes:&pgu length:sizeof(pgu) atIndex:2];
                    [enc dispatchThreads:MTLSizeMake(pgu.n_k32, pgu.n_rows, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
                    dst_off += gu_q2_bytes;

                    uint64_t nd_va = dst_base_va + dst_off;
                    [enc setBuffer:bsrc offset:(NSUInteger)d_off atIndex:0]; [enc setBuffer:bdst offset:(NSUInteger)dst_off atIndex:1];
                    [enc setBytes:&pdn length:sizeof(pdn) atIndex:2];
                    [enc dispatchThreads:MTLSizeMake(pdn.n_k32, pdn.n_rows, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
                    dst_off += dn_q2_bytes;

                    pte.gate_gpu_va = ng_va; pte.up_gpu_va = nu_va; pte.down_gpu_va = nd_va;
                    pte.gate_bytes = (uint32_t)gu_q2_bytes; pte.up_bytes = (uint32_t)gu_q2_bytes; pte.down_bytes = (uint32_t)dn_q2_bytes;
                    pte.stratum_id = cfg->cold_stratum_id; pte.up_stratum_id = cfg->cold_stratum_id; pte.down_stratum_id = cfg->cold_stratum_id;
                    pte.dtype_flags = KONT_GPU_VPT_PACK_DTYPES(KONT_GPU_VPT_DTYPE_Q2_EMMU, KONT_GPU_VPT_DTYPE_Q2_EMMU, KONT_GPU_VPT_DTYPE_Q2_EMMU)
                                    | KONT_GPU_VPT_PER_TENSOR_STRATA_BIT;
                    migrated++;
                }
                if (kont_emmu_gpu_vpt_stage_pte(ctx->vpt, cmd, l, e, &pte, cfg->gpu_safe_epoch) != 0) return -5;
            }
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return -6;
        if (out_gpu_ms) *out_gpu_ms = (cb.GPUEndTime - cb.GPUStartTime) * 1000.0;

        /* Atomic epoch-safe shadow bank publication + GPU VPT buffer sync! */
        uint32_t new_bank = 0u;
        if (kont_emmu_gpu_vpt_publish_bank(ctx->vpt, cmd, cfg->gpu_safe_epoch, &new_bank) != 0) return -7;
        const kont_gpu_expert_pte_t *new_ptes = NULL; size_t new_bytes = 0u;
        if (kont_emmu_gpu_vpt_active_bank(ctx->vpt, &new_bank, &new_ptes, &new_bytes) != 0) return -7;
        memcpy(ctx->bank_bufs[new_bank].contents, new_ptes, new_bytes);
        if (out_migrated_experts) *out_migrated_experts = migrated;
        return 0;
    }
}

#endif /* KONT_METAL_VPT_MOE_TIERED_RING_H */
