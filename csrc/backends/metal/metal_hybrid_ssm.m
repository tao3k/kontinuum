/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Execution Extension for Hybrid Gated DeltaNet
 * Linear-Attention SSM + GQA + Sparse MoE (`KONT_STATE_SSM_SNAPSHOT = 2`)
 * with O(1) Block-Boundary Immutable COW Checkpoints & Zero-Race Causal-Chain
 * Execution (ADR-0025; Quint Spec #33; Lean 4 Theorems 116--119).
 *
 * Reuses:
 *   - Unified 8-dtype full-FP32 AMX dense GEMM (`kont_metal_encode_dense_amx_8dt`)
 *   - Zero-Sync GPU-Indirect Grouped AMX Sparse MoE (`kont_metal_encode_moe_ffn_layer`)
 *   - Native Metal RoPE/KV-scatter & Split-8 Flash-GQA / Paged-GQA shaders via
 *     64B-aligned `slab_buf` buffer offsets (`m->layer_slab_offsets[l]`, `layer=0`)
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "shaders_hybrid_ssm.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    uint32_t B;
    uint32_t n_chains;
    uint32_t n_heads;
    uint32_t d_k;
    uint32_t d_v;
    uint32_t d_conv;
    uint32_t D_k;
    uint32_t D_v;
    uint32_t D_qkv;
    uint32_t tokens_per_block;
    uint32_t max_blocks_per_seq;
    uint32_t block_stride_f32;
    uint32_t conv_elems;
    uint32_t state_elems;
    float    rms_eps;
    uint32_t ring_capture;
    uint32_t ring_row_stride_f32;
    uint32_t _pad1;
    uint32_t _pad2;
    uint32_t _pad3;
} host_ssm_layer_params_t;

typedef struct {
    id<MTLBuffer> w_qkv;  kont_dtype_t dt_qkv; uint64_t scale_off_qkv;
    id<MTLBuffer> w_z;    kont_dtype_t dt_z;   uint64_t scale_off_z;
    id<MTLBuffer> w_a;    kont_dtype_t dt_a;   uint64_t scale_off_a;
    id<MTLBuffer> w_b;    kont_dtype_t dt_b;   uint64_t scale_off_b;
    id<MTLBuffer> conv_w;
    id<MTLBuffer> a_bias;
    id<MTLBuffer> norm_w;
} kont_metal_ssm_layer_t;

typedef struct {
    uint32_t                    n_layers;
    id<MTLComputePipelineState> pso_ssm_conv1d_chain;
    id<MTLComputePipelineState> pso_ssm_deltanet_chain;
    kont_metal_ssm_layer_t     *layers;
    id<MTLBuffer>               buf_chain_offsets[KONT_METAL_SLOTS];
    id<MTLBuffer>               buf_chain_rows[KONT_METAL_SLOTS];
    id<MTLBuffer>               buf_ssm_qkv;
    id<MTLBuffer>               buf_ssm_qkv_act;
    id<MTLBuffer>               buf_ssm_z;
    id<MTLBuffer>               buf_ssm_a;
    id<MTLBuffer>               buf_ssm_b;
    id<MTLBuffer>               buf_ssm_o;
    id<MTLBuffer>               buf_ssm_conv_spill;
    id<MTLBuffer>               buf_ssm_S_spill;
    id<MTLBuffer>               buf_ssm_raw_o_spill;
    id<MTLBuffer>               buf_spec_ring;
    void                       *cached_spec_ring_ptr;
    size_t                      cached_spec_ring_bytes;
} kont_metal_hybrid_ssm_ext_t;

static id<MTLBuffer> ssm_wrap_or_copy(id<MTLDevice> dev, const void *ptr, size_t nbytes) {
    if (!ptr || nbytes == 0u) return nil;
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz >= 4096u && (((uintptr_t)ptr) & (page_sz - 1u)) == 0u) {
        size_t aligned = (nbytes + page_sz - 1u) & ~(page_sz - 1u);
        id<MTLBuffer> buf = [dev newBufferWithBytesNoCopy:(void *)ptr
                                                   length:aligned
                                                  options:MTLResourceStorageModeShared
                                              deallocator:nil];
        if (buf) return buf;
    }
    return [dev newBufferWithBytes:ptr length:nbytes options:MTLResourceStorageModeShared];
}

static id<MTLBuffer> ssm_upload_wt_or_f32(id<MTLDevice> dev,
                                          const kont_weight_tensor_t *wt,
                                          const float *f32_ptr,
                                          uint32_t rows, uint32_t cols,
                                          kont_dtype_t *dt_out,
                                          uint64_t *scale_off_out) {
    if (scale_off_out) *scale_off_out = 0ULL;
    if (wt && wt->data && wt->byte_len > 0u) {
        *dt_out = wt->dtype;
        if (wt->dtype == KONT_DTYPE_FP8_E4M3 && wt->scale_inv &&
            wt->scale_block_r > 0u && wt->scale_block_c > 0u && wt->scale_cols > 0u) {
            uint32_t srows = (wt->rows + wt->scale_block_r - 1u) / wt->scale_block_r;
            size_t   sbytes = (size_t)srows * (size_t)wt->scale_cols * sizeof(float);
            size_t   afp8   = (wt->byte_len + 15u) & ~(size_t)15u;
            id<MTLBuffer> buf = [dev newBufferWithLength:(afp8 + 16u + sbytes)
                                                 options:MTLResourceStorageModeShared];
            if (!buf) return nil;
            uint8_t *dst = (uint8_t *)[buf contents];
            memcpy(dst, wt->data, wt->byte_len);
            if (afp8 > wt->byte_len) memset(dst + wt->byte_len, 0, afp8 - wt->byte_len);
            uint32_t meta[4] = { wt->scale_block_r, wt->scale_block_c, wt->scale_cols, 0u };
            memcpy(dst + afp8, meta, sizeof(meta));
            memcpy(dst + afp8 + 16u, wt->scale_inv, sbytes);
            if (scale_off_out) *scale_off_out = (uint64_t)afp8;
            return buf;
        }
        return ssm_wrap_or_copy(dev, wt->data, wt->byte_len);
    }
    *dt_out = KONT_DTYPE_F32;
    return ssm_wrap_or_copy(dev, f32_ptr, (size_t)rows * cols * sizeof(float));
}

int kont_metal_hybrid_ssm_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    if (!dev || !mc || !m || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT) return 0;
    if (!m->layer_kinds || !m->layer_slab_offsets) return 0;

    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)calloc(1u, sizeof(*ext));
    if (!ext) return 0;
    ext->n_layers = m->n_layers;

    NSError *err = nil;
    NSString *src = [@[
        @"#include <metal_stdlib>\nusing namespace metal;\n",
        kKontinuumMslHybridSsmPart
    ] componentsJoinedByString:@""];
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    id<MTLLibrary> lib = [dev newLibraryWithSource:src options:opts error:&err];
    if (!lib) {
        fprintf(stderr, "kontinuum_metal(hybrid_ssm): MSL compile error: %s\n",
                err ? [[err localizedDescription] UTF8String] : "unknown");
        kont_metal_hybrid_ssm_destroy(ext);
        return 0;
    }
    ext->pso_ssm_conv1d_chain   = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_conv1d_chain_0ulp");
    ext->pso_ssm_deltanet_chain = kont_metal_compile_pso(dev, lib, @"kont_msl_ssm_deltanet_chain_0ulp");
    if (!ext->pso_ssm_conv1d_chain || !ext->pso_ssm_deltanet_chain) {
        kont_metal_hybrid_ssm_destroy(ext);
        return 0;
    }

    ext->layers = (kont_metal_ssm_layer_t *)calloc(m->n_layers, sizeof(kont_metal_ssm_layer_t));
    if (!ext->layers) { kont_metal_hybrid_ssm_destroy(ext); return 0; }

    const uint32_t H     = m->hidden_dim;
    const uint32_t n_h   = m->ssm_n_heads;
    const uint32_t d_k   = m->ssm_head_k_dim;
    const uint32_t d_v   = m->ssm_head_v_dim;
    const uint32_t d_c   = m->ssm_conv_kernel;
    const uint32_t D_k   = n_h * d_k;
    const uint32_t D_v   = n_h * d_v;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const uint32_t B_cap = (mc->max_batch + 63u) & ~63u;

    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        if (m->layer_kinds[l] != (uint8_t)KONT_LAYER_DELTANET_SSM) continue;
        const kont_layer_weights_t *lw = &m->layers[l];
        kont_metal_ssm_layer_t *sl = &ext->layers[l];
        sl->w_qkv  = ssm_upload_wt_or_f32(dev, &lw->wt_ssm_qkv, lw->ssm_w_qkv, D_qkv, H, &sl->dt_qkv, &sl->scale_off_qkv);
        sl->w_z    = ssm_upload_wt_or_f32(dev, &lw->wt_ssm_z,   lw->ssm_w_z,   D_v,   H, &sl->dt_z,   &sl->scale_off_z);
        sl->w_a    = ssm_upload_wt_or_f32(dev, &lw->wt_ssm_a,   lw->ssm_w_a,   n_h,   H, &sl->dt_a,   &sl->scale_off_a);
        sl->w_b    = ssm_upload_wt_or_f32(dev, &lw->wt_ssm_b,   lw->ssm_w_b,   n_h,   H, &sl->dt_b,   &sl->scale_off_b);
        sl->conv_w = ssm_wrap_or_copy(dev, lw->ssm_conv_w, (size_t)D_qkv * d_c * sizeof(float));
        sl->a_bias = ssm_wrap_or_copy(dev, lw->ssm_a_bias, (size_t)n_h * sizeof(float));
        sl->norm_w = ssm_wrap_or_copy(dev, lw->ssm_norm_w, (size_t)d_v * sizeof(float));
        if (!sl->w_qkv || !sl->w_z || !sl->w_a || !sl->w_b ||
            !sl->conv_w || !sl->a_bias || !sl->norm_w) {
            kont_metal_hybrid_ssm_destroy(ext);
            return 0;
        }
    }

    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
        ext->buf_chain_offsets[s] = [dev newBufferWithLength:((size_t)mc->max_batch + 1u) * sizeof(uint32_t)
                                                     options:MTLResourceStorageModeShared];
        ext->buf_chain_rows[s]    = [dev newBufferWithLength:(size_t)mc->max_batch * sizeof(uint32_t)
                                                     options:MTLResourceStorageModeShared];
        if (!ext->buf_chain_offsets[s] || !ext->buf_chain_rows[s]) {
            kont_metal_hybrid_ssm_destroy(ext);
            return 0;
        }
    }

    ext->buf_ssm_qkv     = [dev newBufferWithLength:(size_t)B_cap * D_qkv * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_qkv_act = [dev newBufferWithLength:(size_t)B_cap * D_qkv * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_z       = [dev newBufferWithLength:(size_t)B_cap * D_v   * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_a       = [dev newBufferWithLength:(size_t)B_cap * n_h   * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_b       = [dev newBufferWithLength:(size_t)B_cap * n_h   * sizeof(float) options:MTLResourceStorageModeShared];
    ext->buf_ssm_o       = [dev newBufferWithLength:(size_t)B_cap * D_v   * sizeof(float) options:MTLResourceStorageModeShared];

    size_t conv_spill_b  = (d_c > 8u) ? ((size_t)mc->max_batch * D_qkv * (d_c - 1u) * sizeof(float)) : 16u;
    size_t S_spill_b     = (d_k > 64u || d_v > 256u)
                         ? ((size_t)mc->max_batch * n_h * d_k * d_v * sizeof(float))
                         : 16u;
    size_t raw_o_spill_b = (d_v > 256u) ? ((size_t)mc->max_batch * n_h * d_v * sizeof(float)) : 16u;
    ext->buf_ssm_conv_spill  = [dev newBufferWithLength:conv_spill_b  options:MTLResourceStorageModeShared];
    ext->buf_ssm_S_spill     = [dev newBufferWithLength:S_spill_b     options:MTLResourceStorageModeShared];
    ext->buf_ssm_raw_o_spill = [dev newBufferWithLength:raw_o_spill_b options:MTLResourceStorageModeShared];

    if (!ext->buf_ssm_qkv || !ext->buf_ssm_qkv_act || !ext->buf_ssm_z ||
        !ext->buf_ssm_a || !ext->buf_ssm_b || !ext->buf_ssm_o ||
        !ext->buf_ssm_conv_spill || !ext->buf_ssm_S_spill || !ext->buf_ssm_raw_o_spill) {
        kont_metal_hybrid_ssm_destroy(ext);
        return 0;
    }

    mc->hybrid_ssm_ext = ext;
    return 1;
}

void kont_metal_hybrid_ssm_destroy(void *ext_ptr) {
    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)ext_ptr;
    if (!ext) return;
    if (ext->layers) {
        for (uint32_t l = 0u; l < ext->n_layers; ++l) {
            ext->layers[l].w_qkv = nil; ext->layers[l].w_z = nil;
            ext->layers[l].w_a   = nil; ext->layers[l].w_b = nil;
            ext->layers[l].conv_w = nil; ext->layers[l].a_bias = nil; ext->layers[l].norm_w = nil;
        }
        free(ext->layers);
    }
    ext->pso_ssm_conv1d_chain   = nil;
    ext->pso_ssm_deltanet_chain = nil;
    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
        ext->buf_chain_offsets[s] = nil;
        ext->buf_chain_rows[s]    = nil;
    }
    ext->buf_ssm_qkv = nil; ext->buf_ssm_qkv_act = nil;
    ext->buf_ssm_z   = nil; ext->buf_ssm_a = nil; ext->buf_ssm_b = nil; ext->buf_ssm_o = nil;
    ext->buf_ssm_conv_spill = nil; ext->buf_ssm_S_spill = nil; ext->buf_ssm_raw_o_spill = nil;
    ext->buf_spec_ring = nil;
    ext->cached_spec_ring_ptr = NULL;
    ext->cached_spec_ring_bytes = 0u;
    free(ext);
}

int kont_metal_encode_hybrid_ssm_layers(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                        const kont_batch_ctx_t *bc, kont_metal_cmd_slot_t *slot,
                                        uint32_t slot_id, id<MTLComputeCommandEncoder> enc,
                                        uint32_t B, int32_t compute_logits) {
    kont_metal_hybrid_ssm_ext_t *ext = (kont_metal_hybrid_ssm_ext_t *)mc->hybrid_ssm_ext;
    const kont_model_t *m = mc->model;
    if (!ext || !m || !m->layer_kinds || !m->layer_slab_offsets) return 0;

    uint32_t *chain_offsets = (uint32_t *)ext->buf_chain_offsets[slot_id].contents;
    uint32_t *chain_rows    = (uint32_t *)ext->buf_chain_rows[slot_id].contents;
    uint32_t  n_chains      = kont_hybrid_build_causal_chains(bc, chain_offsets, chain_rows);
    if (n_chains == 0u) return 0;

    const uint32_t H     = m->hidden_dim;
    const uint32_t KV    = m->kv_dim;
    const uint32_t F     = m->ffn_dim;
    const uint32_t n_h   = m->ssm_n_heads;
    const uint32_t d_k   = m->ssm_head_k_dim;
    const uint32_t d_v   = m->ssm_head_v_dim;
    const uint32_t d_c   = m->ssm_conv_kernel;
    const uint32_t D_k   = n_h * d_k;
    const uint32_t D_v   = n_h * d_v;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const uint32_t conv_elems  = (d_c - 1u) * D_qkv;
    const uint32_t state_elems = n_h * d_k * d_v;
    const uint32_t kv_dt       = kont_model_kv_dtype(m);
    const int      use_q8_kv   = (kv_dt == (uint32_t)KONT_DTYPE_Q8_0);
    const int      use_f16_kv  = (kv_dt == (uint32_t)KONT_DTYPE_F16);
    const uint32_t kv_stride_elems = use_q8_kv
        ? mc->arena->bytes_per_block
        : (mc->arena->bytes_per_block / (uint32_t)(use_f16_kv ? sizeof(uint16_t) : sizeof(float)));
    const uint32_t ssm_stride_f32 = mc->arena->bytes_per_block / (uint32_t)sizeof(float);
    const size_t   ssm_layer_b    = (size_t)kont_model_ssm_snapshot_bytes(m);
    const size_t   ring_row_b     = (size_t)m->ssm_n_layers * ssm_layer_b;
    const uint32_t ring_row_f32   = (uint32_t)(ring_row_b / sizeof(float));
    uint32_t       ring_capture   = 0u;
    id<MTLBuffer>  spec_ring_buf  = mc->dummy_bias;

    if (bc->spec_ssm_capture && bc->spec_ssm_ring && ring_row_b > 0u &&
        ((size_t)B * ring_row_b <= bc->spec_ssm_ring_cap_bytes)) {
        if (ext->cached_spec_ring_ptr != bc->spec_ssm_ring ||
            ext->cached_spec_ring_bytes != bc->spec_ssm_ring_cap_bytes ||
            !ext->buf_spec_ring) {
            ext->buf_spec_ring = [rt->device newBufferWithBytesNoCopy:bc->spec_ssm_ring
                                                              length:bc->spec_ssm_ring_cap_bytes
                                                             options:MTLResourceStorageModeShared
                                                         deallocator:nil];
            if (!ext->buf_spec_ring) return 0; /* fail closed if unified-memory wrap fails */
            ext->cached_spec_ring_ptr   = bc->spec_ssm_ring;
            ext->cached_spec_ring_bytes = bc->spec_ssm_ring_cap_bytes;
        }
        spec_ring_buf = ext->buf_spec_ring;
        ring_capture  = 1u;
    }

    host_ssm_layer_params_t sp = {
        B, n_chains, n_h, d_k, d_v, d_c, D_k, D_v, D_qkv,
        m->tokens_per_block, mc->max_blocks_per_seq, ssm_stride_f32,
        conv_elems, state_elems, m->rms_eps,
        ring_capture, ring_row_f32, 0u, 0u, 0u
    };
    uint32_t ssm_slot = 0u;

    /* Lineage-clustered shared-prefix Flash-GQA on Hybrid SSM full-attention GQA
     * layers (`Kontinuum.HybridSsm.SimdLineageRollback`: zero extra shaders/PSOs;
     * 64B-aligned per-layer `slab_offset = layer_slab_offsets[l]`, `rp.layer = 0`). */
    const uint32_t n_gqa_layers = (m->n_layers > m->ssm_n_layers) ? (m->n_layers - m->ssm_n_layers) : 0u;
    const uint32_t kv_mul_check = (m->n_kv_heads > 0u) ? (m->n_heads / m->n_kv_heads) : 0u;
    const char *lin_env = getenv("KONTINUUM_HYBRID_LINEAGE_GQA");
    const int allow_hybrid_lineage = (!lin_env || strcmp(lin_env, "0") != 0);
    kont_lineage_plan_t lin_plan;
    memset(&lin_plan, 0, sizeof(lin_plan));
    const int use_lineage_gqa =
        (allow_hybrid_lineage && n_gqa_layers > 0u &&
         (use_f16_kv || use_q8_kv) && m->tokens_per_block == 16u &&
         kv_mul_check > 0u && kv_mul_check <= 8u &&
         (m->head_dim == 128u || m->head_dim == 64u) &&
         (B >= 4u || (m->head_dim == 128u && B >= 3u)) &&
         slot->buf_lineage_rows && slot->buf_row_shared_blks &&
         kont_metal_build_lineage_plan(bc, m->tokens_per_block, m->head_dim,
                                       (uint32_t *)slot->buf_lineage_rows.contents,
                                       (uint32_t *)slot->buf_row_shared_blks.contents,
                                       &lin_plan) &&
         ((m->head_dim == 128u && B >= 4u) || B >= 5u || lin_plan.total_slabs_saved >= 48u));
    if (use_lineage_gqa) {
        uint64_t per_layer_kv_bytes = (uint64_t)m->tokens_per_block * (uint64_t)kont_kv_slot_bytes(KV, kv_dt);
        mc->lineage_gqa_batches += 1ULL;
        mc->lineage_shared_slabs_saved += lin_plan.total_slabs_saved * (uint64_t)n_gqa_layers;
        mc->lineage_kv_bytes_saved += lin_plan.total_slabs_saved * (uint64_t)n_gqa_layers * per_layer_kv_bytes;
    }

    /* ADR-0030 (Lean Thm 139): Layer-0 pre-attention RMSNorm once; subsequent layers
     * fuse FFN residual_add + next rms_att / rms_final via `pso_residual_add_rmsnorm_0ulp`! */
    if (m->n_layers > 0u) {
        host_rms_params_t rp = { B, H, m->rms_eps };
        [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
        [enc setBuffer:mc->buf_X              offset:0 atIndex:0];
        [enc setBuffer:mc->layers[0].rms_att  offset:0 atIndex:1];
        [enc setBuffer:mc->buf_XB             offset:0 atIndex:2];
        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }

    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        kont_metal_layer_t *bl = &mc->layers[l];
        NSUInteger layer_off   = (NSUInteger)m->layer_slab_offsets[l];

        if (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            kont_metal_ssm_layer_t *sl = &ext->layers[l];

            /* 2a. Full-batch ADR-0035 Fused 4-way (or heterogeneous 2-way+2-way) AMX projections */
            {
                id<MTLBuffer> ws4[4] = { sl->w_qkv, sl->w_z, sl->w_a, sl->w_b };
                id<MTLBuffer> cs4[4] = { ext->buf_ssm_qkv, ext->buf_ssm_z, ext->buf_ssm_a, ext->buf_ssm_b };
                kont_dtype_t dts4[4] = { sl->dt_qkv, sl->dt_z, sl->dt_a, sl->dt_b };
                uint64_t     sos4[4] = { sl->scale_off_qkv, sl->scale_off_z, sl->scale_off_a, sl->scale_off_b };
                uint32_t     ns4[4]  = { D_qkv, D_v, n_h, n_h };
                if (!kont_metal_encode_ext_fused_multi_proj(rt, enc, mc->buf_XB, 4u, ws4, cs4, dts4, sos4, ns4, B, H)) {
                    if (!kont_metal_encode_ext_fused_multi_proj(rt, enc, mc->buf_XB, 2u, ws4, cs4, dts4, sos4, ns4, B, H)) {
                        kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, sl->w_qkv, ext->buf_ssm_qkv, sl->dt_qkv, sl->scale_off_qkv, B, D_qkv, H);
                        kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, sl->w_z,   ext->buf_ssm_z,   sl->dt_z,   sl->scale_off_z,   B, D_v,   H);
                    }
                    if (!kont_metal_encode_ext_fused_multi_proj(rt, enc, mc->buf_XB, 2u, ws4 + 2, cs4 + 2, dts4 + 2, sos4 + 2, ns4 + 2, B, H)) {
                        kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, sl->w_a, ext->buf_ssm_a, sl->dt_a, sl->scale_off_a, B, n_h, H);
                        kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, sl->w_b, ext->buf_ssm_b, sl->dt_b, sl->scale_off_b, B, n_h, H);
                    }
                }
            }

            NSUInteger ring_layer_off = ring_capture ? ((NSUInteger)ssm_slot * (NSUInteger)ssm_layer_b) : 0u;

            /* 2b. Zero-race causal-chain depthwise conv1d + SiLU (bound at 64B-aligned layer_off) */
            [enc setComputePipelineState:ext->pso_ssm_conv1d_chain];
            [enc setBuffer:ext->buf_ssm_qkv            offset:0         atIndex:0];
            [enc setBuffer:sl->conv_w                  offset:0         atIndex:1];
            [enc setBuffer:ext->buf_ssm_qkv_act        offset:0         atIndex:2];
            [enc setBuffer:mc->slab_buf                offset:layer_off atIndex:3];
            [enc setBuffer:slot->buf_page_table        offset:0         atIndex:4];
            [enc setBuffer:slot->buf_positions         offset:0         atIndex:5];
            [enc setBuffer:ext->buf_chain_offsets[slot_id] offset:0     atIndex:6];
            [enc setBuffer:ext->buf_chain_rows[slot_id]    offset:0     atIndex:7];
            [enc setBuffer:ext->buf_ssm_conv_spill     offset:0         atIndex:8];
            [enc setBytes:&sp length:sizeof(sp) atIndex:9];
            [enc setBuffer:spec_ring_buf               offset:ring_layer_off atIndex:10];
            [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 63u) / 64u, n_chains, 1)
                threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

            /* 2c. Zero-race causal-chain column-parallel Gated DeltaNet + Gated Output RMSNorm */
            [enc setComputePipelineState:ext->pso_ssm_deltanet_chain];
            [enc setBuffer:ext->buf_ssm_qkv_act        offset:0         atIndex:0];
            [enc setBuffer:ext->buf_ssm_z              offset:0         atIndex:1];
            [enc setBuffer:ext->buf_ssm_a              offset:0         atIndex:2];
            [enc setBuffer:ext->buf_ssm_b              offset:0         atIndex:3];
            [enc setBuffer:sl->a_bias                  offset:0         atIndex:4];
            [enc setBuffer:sl->norm_w                  offset:0         atIndex:5];
            [enc setBuffer:ext->buf_ssm_o              offset:0         atIndex:6];
            [enc setBuffer:mc->slab_buf                offset:layer_off atIndex:7];
            [enc setBuffer:slot->buf_page_table        offset:0         atIndex:8];
            [enc setBuffer:slot->buf_positions         offset:0         atIndex:9];
            [enc setBuffer:ext->buf_chain_offsets[slot_id] offset:0     atIndex:10];
            [enc setBuffer:ext->buf_chain_rows[slot_id]    offset:0     atIndex:11];
            [enc setBuffer:ext->buf_ssm_S_spill        offset:0         atIndex:12];
            [enc setBuffer:ext->buf_ssm_raw_o_spill    offset:0         atIndex:13];
            [enc setBytes:&sp length:sizeof(sp) atIndex:14];
            [enc setBuffer:spec_ring_buf               offset:ring_layer_off atIndex:15];
            /* Exact simdgroup-aligned TG size matching d_v (avoids idle threads & register spill!) */
            uint32_t dn_tg = (d_v <= 32u) ? 32u : ((d_v <= 64u) ? 64u : ((d_v <= 128u) ? 128u : 256u));
            [enc dispatchThreadgroups:MTLSizeMake(n_h, n_chains, 1)
                threadsPerThreadgroup:MTLSizeMake(dn_tg, 1, 1)];
            ssm_slot++;

            if (!compute_logits && l + 1u == m->n_layers) break;

            /* 2d. Output projection [H, D_v] via unified 8-dtype AMX */
            kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, ext->buf_ssm_o, bl->wo, mc->buf_XB2, bl->wo_dt, bl->wo_scale_off, B, H, D_v);
        } else {
            /* 3a. GQA Q/K/V projections: P3b & ADR-0035 single-pass 0-ULP Fused QKV (incl. 2D FP8 scales) */
            if (B <= 48u && bl->wq_dt == bl->wk_dt && bl->wk_dt == bl->wv_dt &&
                kont_metal_encode_fused_qkv_ex(rt, enc, mc->buf_XB, bl->wq, bl->wk, bl->wv,
                                               mc->buf_Q, mc->buf_K, mc->buf_V,
                                               bl->wq_dt, bl->wq_scale_off,
                                               bl->wk_dt, bl->wk_scale_off,
                                               bl->wv_dt, bl->wv_scale_off,
                                               B, H, KV)) {
                /* 0-ULP single-pass fused QKV */
            } else {
                kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, bl->wq, mc->buf_Q, bl->wq_dt, bl->wq_scale_off, B, H,  H);
                kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, bl->wk, mc->buf_K, bl->wk_dt, bl->wk_scale_off, B, KV, H);
                kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, bl->wv, mc->buf_V, bl->wv_dt, bl->wv_scale_off, B, KV, H);
            }

            if (m->has_qk_norm && bl->q_norm && bl->k_norm) {
                kont_metal_encode_head_rmsnorm(rt, enc, mc->buf_Q, bl->q_norm, B, m->n_heads, m->head_dim, m->rms_eps);
                kont_metal_encode_head_rmsnorm(rt, enc, mc->buf_K, bl->k_norm, B, m->n_kv_heads, m->head_dim, m->rms_eps);
            }

            /* 3b. Native RoPE + KV scatter directly into 64B-aligned layer_off (layer=0, zero duplication!) */
            host_rope_params_t rp = {
                B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                0u, m->tokens_per_block, kv_stride_elems, mc->max_blocks_per_seq,
                m->has_qkv_bias, m->rope_neox, m->rope_theta
            };
            if (use_q8_kv) {
                [enc setComputePipelineState:rt->pso_rope_scatter_q8_0];
            } else {
                [enc setComputePipelineState:(use_f16_kv ? rt->pso_rope_scatter_f16 : rt->pso_rope_scatter)];
            }
            [enc setBuffer:mc->buf_Q            offset:0         atIndex:0];
            [enc setBuffer:mc->buf_K            offset:0         atIndex:1];
            [enc setBuffer:mc->buf_V            offset:0         atIndex:2];
            [enc setBuffer:mc->slab_buf         offset:layer_off atIndex:3];
            [enc setBuffer:slot->buf_page_table offset:0         atIndex:4];
            [enc setBuffer:slot->buf_positions  offset:0         atIndex:5];
            [enc setBytes:&rp length:sizeof(rp) atIndex:6];
            [enc setBuffer:bl->bq               offset:0         atIndex:7];
            [enc setBuffer:bl->bk               offset:0         atIndex:8];
            [enc setBuffer:bl->bv               offset:0         atIndex:9];
            if (use_q8_kv) {
                [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            } else {
                [enc dispatchThreads:MTLSizeMake(H / 2u, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            }

            if (!compute_logits && l + 1u == m->n_layers) break;

            /* 3c. Native Lineage-Clustered Shared-Prefix / Split-8 Flash-GQA on 64B-aligned layer_off */
            const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
            if (use_lineage_gqa) {
                kont_metal_encode_lineage_gqa_at(rt, mc, slot, enc, &rp, &lin_plan, layer_off);
            } else if ((use_f16_kv || use_q8_kv) && m->tokens_per_block == 16u && kv_mul <= 8u &&
                (m->head_dim == 128u || m->head_dim == 64u)) {
                if (B <= 2u) {
                    id<MTLComputePipelineState> pso_1r = use_q8_kv
                        ? (m->head_dim == 128u ? rt->pso_flash_gqa_q8_s8_1row_d128 : rt->pso_flash_gqa_q8_s8_1row_d64)
                        : (m->head_dim == 128u ? rt->pso_flash_gqa_f16_s8_1row_d128 : rt->pso_flash_gqa_f16_s8_1row_d64);
                    [enc setComputePipelineState:pso_1r];
                    [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
                    [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
                    [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
                    [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
                    [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:4];
                    [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:5];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                    [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, B, 8)
                        threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                } else {
                    id<MTLComputePipelineState> pso_c8 = use_q8_kv
                        ? (m->head_dim == 128u ? rt->pso_flash_gqa_q8_s8_d128 : rt->pso_flash_gqa_q8_s8_d64)
                        : (m->head_dim == 128u ? rt->pso_flash_gqa_f16_s8_d128 : rt->pso_flash_gqa_f16_s8_d64);
                    [enc setComputePipelineState:pso_c8];
                    [enc setBuffer:mc->buf_Q             offset:0         atIndex:0];
                    [enc setBuffer:mc->slab_buf          offset:layer_off atIndex:1];
                    [enc setBuffer:slot->buf_page_table  offset:0         atIndex:2];
                    [enc setBuffer:slot->buf_positions   offset:0         atIndex:3];
                    [enc setBuffer:mc->buf_attn_split_O  offset:0         atIndex:4];
                    [enc setBuffer:mc->buf_attn_split_MS offset:0         atIndex:5];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                    [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, (B + 7u) / 8u, 8)
                        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }
                [enc setComputePipelineState:kont_metal_active_pso_flash_gqa_merge(rt)];
                [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
                [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
                [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1)
                    threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
            } else {
                [enc setComputePipelineState:(use_q8_kv ? rt->pso_paged_gqa_q8_0 : (use_f16_kv ? rt->pso_paged_gqa_f16 : rt->pso_paged_gqa))];
                [enc setBuffer:mc->buf_Q            offset:0         atIndex:0];
                [enc setBuffer:mc->slab_buf         offset:layer_off atIndex:1];
                [enc setBuffer:slot->buf_page_table offset:0         atIndex:2];
                [enc setBuffer:slot->buf_positions  offset:0         atIndex:3];
                [enc setBuffer:mc->buf_XB           offset:0         atIndex:4];
                [enc setBytes:&rp length:sizeof(rp) atIndex:5];
                [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }

            /* 3d. GQA output projection [H, H] via unified 8-dtype AMX */
            kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, bl->wo, mc->buf_XB2, bl->wo_dt, bl->wo_scale_off, B, H, H);
        }

        /* 4. Fused Residual Add + FFN RMSNorm */
        {
            host_rms_params_t rp = { B, H, m->rms_eps };
            [enc setComputePipelineState:rt->pso_residual_add_rmsnorm_0ulp];
            [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
            [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
            [enc setBuffer:bl->rms_ffn offset:0 atIndex:2];
            [enc setBuffer:mc->buf_XB  offset:0 atIndex:3];
            [enc setBytes:&rp length:sizeof(rp) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }

        /* 5. Zero-Sync GPU-Indirect Grouped AMX Sparse MoE OR Fused 0-ULP Dense AMX SwiGLU FFN
         *    followed by cross-layer fused residual reduction + next RMSNorm / rms_final. */
        if (m->n_routed_experts > 0u && mc->mla_moe_ext) {
            id<MTLBuffer> next_rms = (l + 1u < m->n_layers)
                ? mc->layers[l + 1u].rms_att
                : (compute_logits ? mc->rms_final : nil);
            kont_metal_encode_moe_ffn_layer_fused_rms(rt, mc, enc, l, B, next_rms);
        } else {
            if (bl->w_gate_dt == bl->w_up_dt &&
                kont_metal_encode_fused_gate_up_swiglu_ex(rt, enc, mc->buf_XB, bl->w_gate, bl->w_up,
                                                          mc->buf_HB,
                                                          bl->w_gate_dt, bl->w_gate_scale_off,
                                                          bl->w_up_dt,   bl->w_up_scale_off,
                                                          B, F, H)) {
                /* P3 & ADR-0035 0-ULP Fused Gate+Up+SwiGLU (Lean Thms 27 & 157) */
            } else {
                kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, bl->w_gate, mc->buf_HB,  bl->w_gate_dt, bl->w_gate_scale_off, B, F, H);
                kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_XB, bl->w_up,   mc->buf_HB2, bl->w_up_dt,   bl->w_up_scale_off,   B, F, H);
                uint32_t bf_len = B * F;
                [enc setComputePipelineState:rt->pso_swiglu];
                [enc setBuffer:mc->buf_HB  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
            kont_metal_encode_dense_amx_8dt_ex(rt, mc, enc, mc->buf_HB, bl->w_down, mc->buf_XB2, bl->w_down_dt, bl->w_down_scale_off, B, H, F);
            if (l + 1u < m->n_layers) {
                host_rms_params_t rp = { B, H, m->rms_eps };
                [enc setComputePipelineState:rt->pso_residual_add_rmsnorm_0ulp];
                [enc setBuffer:mc->buf_X                  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB2                offset:0 atIndex:1];
                [enc setBuffer:mc->layers[l + 1u].rms_att offset:0 atIndex:2];
                [enc setBuffer:mc->buf_XB                 offset:0 atIndex:3];
                [enc setBytes:&rp length:sizeof(rp) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (compute_logits) {
                host_rms_params_t rp = { B, H, m->rms_eps };
                [enc setComputePipelineState:rt->pso_residual_add_rmsnorm_0ulp];
                [enc setBuffer:mc->buf_X     offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB2   offset:0 atIndex:1];
                [enc setBuffer:mc->rms_final offset:0 atIndex:2];
                [enc setBuffer:mc->buf_XB    offset:0 atIndex:3];
                [enc setBytes:&rp length:sizeof(rp) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else {
                uint32_t bh_len = B * H;
                [enc setComputePipelineState:rt->pso_residual_add];
                [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
                [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
        }
    }

    return 1;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
