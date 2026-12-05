/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Shared Metal Compute-Encoder Primitives (`metal_exec_ops.m`, Stage XIII-1):
 *   Elementwise, 0-ULP RMSNorm, Fused Residual+RMSNorm, RoPE/KV-Scatter, and
 *   GQA Attention Dispatch (Lineage-GQA / SUPER32 Cascade / Flash-GQA / Paged).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "metal_gqa_d256_dispatch.h"

extern int kont_metal_try_encode_d256_lineage_or_cascade(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                         kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                                         const host_rope_params_t *rp, NSUInteger slab_offset,
                                                         int use_f16_kv, int use_q8_kv, int already_counted);

void kont_metal_encode_elemwise_buf2(id<MTLComputeCommandEncoder> enc,
                                     id<MTLComputePipelineState> pso,
                                     id<MTLBuffer> buf0, id<MTLBuffer> buf1, uint32_t len) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:buf0 offset:0 atIndex:0];
    [enc setBuffer:buf1 offset:0 atIndex:1];
    [enc setBytes:&len length:sizeof(len) atIndex:2];
    [enc dispatchThreads:MTLSizeMake(len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_encode_scale_inplace_f32(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                         id<MTLBuffer> buf, uint32_t len, float scale) {
    if (len == 0u) return;
    host_scale_params_t p = {len, scale};
    [enc setComputePipelineState:rt->pso_scale_inplace_f32];
    [enc setBuffer:buf offset:0 atIndex:0];
    [enc setBytes:&p length:sizeof(p) atIndex:1];
    [enc dispatchThreads:MTLSizeMake(len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_encode_softcap_inplace_f32(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> buf, uint32_t len, float cap) {
    if (len == 0u) return;
    host_softcap_params_t p = {len, cap};
    [enc setComputePipelineState:rt->pso_softcap_inplace_f32];
    [enc setBuffer:buf offset:0 atIndex:0];
    [enc setBytes:&p length:sizeof(p) atIndex:1];
    [enc dispatchThreads:MTLSizeMake(len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_encode_rmsnorm_enc(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                   id<MTLBuffer> bufY, uint32_t B, uint32_t H, float eps) {
    host_rms_params_t p = {B, H, eps};
    [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufY offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_encode_residual_rmsnorm_enc(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                            id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                            id<MTLBuffer> bufW, uint64_t w_off,
                                            id<MTLBuffer> bufY, uint32_t B, uint32_t H, float eps) {
    host_rms_params_t p = {B, H, eps};
    [enc setComputePipelineState:kont_metal_active_pso_residual_rmsnorm(rt)];
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufAdd offset:0 atIndex:1];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:2];
    [enc setBuffer:bufY offset:0 atIndex:3];
    [enc setBytes:&p length:sizeof(p) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

void kont_metal_encode_rope_scatter_at(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                       kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                       const kont_metal_layer_t *ml, const host_rope_params_t *rp,
                                       NSUInteger layer_off, uint32_t q_dim,
                                       int use_f16_kv, int use_q8_kv) {
    id<MTLComputePipelineState> pso = use_q8_kv
        ? rt->pso_rope_scatter_q8_0
        : (use_f16_kv ? rt->pso_rope_scatter_f16 : rt->pso_rope_scatter);
    [enc setComputePipelineState:pso];
    [enc setBuffer:mc->buf_Q            offset:0                  atIndex:0];
    [enc setBuffer:mc->buf_K            offset:0                  atIndex:1];
    [enc setBuffer:mc->buf_V            offset:0                  atIndex:2];
    [enc setBuffer:mc->slab_buf         offset:layer_off          atIndex:3];
    [enc setBuffer:slot->buf_page_table offset:0                  atIndex:4];
    [enc setBuffer:slot->buf_positions  offset:0                  atIndex:5];
    [enc setBytes:rp length:sizeof(*rp) atIndex:6];
    [enc setBuffer:ml->bq               offset:(NSUInteger)ml->bq_off atIndex:7];
    [enc setBuffer:ml->bk               offset:(NSUInteger)ml->bk_off atIndex:8];
    [enc setBuffer:ml->bv               offset:(NSUInteger)ml->bv_off atIndex:9];
    if (use_q8_kv) {
        [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, rp->B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    } else {
        [enc dispatchThreads:MTLSizeMake(q_dim / 2u, rp->B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    }
}

void kont_metal_encode_gqa_attention_at(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                        kont_metal_cmd_slot_t *slot, id<MTLComputeCommandEncoder> enc,
                                        const host_rope_params_t *rp, NSUInteger layer_off,
                                        int use_f16_kv, int use_q8_kv,
                                        int use_lineage_gqa, const kont_lineage_plan_t *lin_plan) {
    if (rp->swa_window == 0u && rp->head_dim <= 256u && rp->attn_softcap <= 0.0f) {
        const uint32_t kv_mul = rp->n_heads / rp->n_kv_heads;
        if (rp->head_dim == 256u) {
            if (kont_metal_try_encode_d256_lineage_or_cascade(rt, mc, slot, enc, rp, layer_off, use_f16_kv, use_q8_kv, use_lineage_gqa)) {
                return;
            }
            if (kont_metal_try_encode_flash_gqa_d256(rt, mc, slot, enc, rp, layer_off, use_f16_kv, use_q8_kv)) {
                return;
            }
        }
        if (use_lineage_gqa) {
            kont_metal_encode_lineage_gqa_at(rt, mc, slot, enc, rp, lin_plan, layer_off);
            return;
        }
        if ((use_f16_kv || use_q8_kv) && rp->tokens_per_block == 16u &&
            (rp->head_dim == 128u || rp->head_dim == 64u)) {
            const int req_0ulp = ((mc->active_dag.flags & KONT_DAG_REQUIRE_0ULP) != 0u);
            if (!req_0ulp && rp->B <= 2u && rt->pso_flash_gqa_f16_s32_merge != nil) {
                id<MTLComputePipelineState> pso_s32 = use_q8_kv
                    ? (rp->head_dim == 128u ? rt->pso_flash_gqa_q8_s32_0sram_d128  : rt->pso_flash_gqa_q8_s32_0sram_d64)
                    : (rp->head_dim == 128u ? rt->pso_flash_gqa_f16_s32_0sram_d128 : rt->pso_flash_gqa_f16_s32_0sram_d64);
                [enc setComputePipelineState:pso_s32];
                [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
                [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
                [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
                [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
                [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:4];
                [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:5];
                [enc setBytes:rp length:sizeof(*rp) atIndex:6];
                [enc dispatchThreadgroups:MTLSizeMake((rp->n_heads + 3u) / 4u, rp->B, 32u)
                    threadsPerThreadgroup:MTLSizeMake(128u, 1u, 1u)];

                [enc setComputePipelineState:rt->pso_flash_gqa_f16_s32_merge];
                [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
                [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
                [enc setBytes:rp length:sizeof(*rp) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, rp->B, 1u)
                    threadsPerThreadgroup:MTLSizeMake(32u, 1u, 1u)];
                return;
            }
            if (kv_mul <= 8u) {
                const int is_1r = (rp->B <= 2u);
                id<MTLComputePipelineState> pso = use_q8_kv
                    ? (is_1r ? (rp->head_dim == 128u ? rt->pso_flash_gqa_q8_s8_1row_d128 : rt->pso_flash_gqa_q8_s8_1row_d64)
                             : (rp->head_dim == 128u ? rt->pso_flash_gqa_q8_s8_d128      : rt->pso_flash_gqa_q8_s8_d64))
                    : (is_1r ? (rp->head_dim == 128u ? rt->pso_flash_gqa_f16_s8_1row_d128 : rt->pso_flash_gqa_f16_s8_1row_d64)
                             : (rp->head_dim == 128u ? rt->pso_flash_gqa_f16_s8_d128      : rt->pso_flash_gqa_f16_s8_d64));
                [enc setComputePipelineState:pso];
                [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
                [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
                [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
                [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
                [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:4];
                [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:5];
                [enc setBytes:rp length:sizeof(*rp) atIndex:6];
                [enc dispatchThreadgroups:MTLSizeMake(rp->n_kv_heads, is_1r ? rp->B : ((rp->B + 7u) / 8u), 8)
                    threadsPerThreadgroup:MTLSizeMake(is_1r ? 32 : 256, 1, 1)];

                [enc setComputePipelineState:kont_metal_active_pso_flash_gqa_merge(rt)];
                [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
                [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
                [enc setBytes:rp length:sizeof(*rp) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, rp->B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                return;
            }
        }
    }
    [enc setComputePipelineState:(use_q8_kv ? rt->pso_paged_gqa_q8_0 : (use_f16_kv ? rt->pso_paged_gqa_f16 : rt->pso_paged_gqa))];
    [enc setBuffer:mc->buf_Q            offset:0         atIndex:0];
    [enc setBuffer:mc->slab_buf         offset:layer_off atIndex:1];
    [enc setBuffer:slot->buf_page_table offset:0         atIndex:2];
    [enc setBuffer:slot->buf_positions  offset:0         atIndex:3];
    [enc setBuffer:mc->buf_XB           offset:0         atIndex:4];
    [enc setBytes:rp length:sizeof(*rp) atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake(rp->n_heads, rp->B, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
