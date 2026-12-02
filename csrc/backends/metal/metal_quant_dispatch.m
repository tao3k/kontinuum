/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Multi-Quant Weight Uploader, Qwen3 QK-Norm & Extended 0-ULP GEMM
 * Dispatch (`BF16`, `FP8_E4M3`, `Q8_0`, `Q4_K_M`, `Q6_K`, mixed-quant GGUF).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static id<MTLBuffer> wrap_or_copy(id<MTLDevice> dev, const void *src, size_t nbytes) {
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz >= 4096 && (((uintptr_t)src) & (page_sz - 1u)) == 0 && nbytes > 0) {
        size_t aligned_len = (nbytes + page_sz - 1u) & ~(page_sz - 1u);
        id<MTLBuffer> buf = [dev newBufferWithBytesNoCopy:(void *)src
                                                   length:aligned_len
                                                  options:MTLResourceStorageModeShared
                                              deallocator:nil];
        if (buf) return buf;
    }
    return [dev newBufferWithBytes:src length:nbytes options:MTLResourceStorageModeShared];
}

id<MTLBuffer> kont_metal_pack_fp8_block_scaled(id<MTLDevice> dev,
                                               const kont_weight_tensor_t *wt,
                                               uint64_t *scale_off_out) {
    if (scale_off_out) *scale_off_out = 0ULL;
    if (!dev || !wt || !wt->data || wt->byte_len == 0u) return nil;
    if (wt->dtype != KONT_DTYPE_FP8_E4M3 || !wt->scale_inv ||
        wt->scale_block_r == 0u || wt->scale_block_c == 0u || wt->scale_cols == 0u) {
        return wrap_or_copy(dev, wt->data, wt->byte_len);
    }
    uint32_t srows = (wt->rows + wt->scale_block_r - 1u) / wt->scale_block_r;
    size_t scale_bytes = (size_t)srows * (size_t)wt->scale_cols * sizeof(float);
    size_t aligned_fp8 = (wt->byte_len + 15u) & ~(size_t)15u;
    size_t total = aligned_fp8 + 16u + scale_bytes;
    id<MTLBuffer> buf = [dev newBufferWithLength:total options:MTLResourceStorageModeShared];
    if (!buf) return nil;
    uint8_t *dst = (uint8_t *)buf.contents;
    memcpy(dst, wt->data, wt->byte_len);
    if (aligned_fp8 > wt->byte_len) memset(dst + wt->byte_len, 0, aligned_fp8 - wt->byte_len);
    uint32_t meta[4] = { wt->scale_block_r, wt->scale_block_c, wt->scale_cols, 0u };
    memcpy(dst + aligned_fp8, meta, sizeof(meta));
    memcpy(dst + aligned_fp8 + 16u, wt->scale_inv, scale_bytes);
    if (scale_off_out) *scale_off_out = (uint64_t)aligned_fp8;
    return buf;
}

static id<MTLBuffer> upload_wt_or_legacy(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m,
                                         const kont_weight_tensor_t *wt,
                                         const float *w_f32, const uint16_t *w_f16, const uint8_t *w_q4,
                                         uint32_t rows, uint32_t cols, int allow_q2t_inplace,
                                         kont_dtype_t *dt_out, uint64_t *scale_off_out, uint64_t *buf_off_out) {
    if (scale_off_out) *scale_off_out = 0ULL;
    if (buf_off_out)   *buf_off_out   = 0ULL;
    if (wt && wt->data && wt->byte_len > 0u) {
        *dt_out = wt->dtype;
        if (allow_q2t_inplace && m->weight_mem_mode != 1u && m->weight_mem_mode != 3u &&
            wt->dtype == KONT_DTYPE_PTQ1_0 && (cols & 127u) == 0u) {
            id<MTLBuffer> q2t = kont_metal_q2t_upload_direct(dev, mc, wt, rows, cols);
            if (q2t) return q2t;
        }
        if (wt->dtype == KONT_DTYPE_FP8_E4M3 && wt->scale_inv &&
            wt->scale_block_r > 0u && wt->scale_block_c > 0u && wt->scale_cols > 0u) {
            return kont_metal_pack_fp8_block_scaled(dev, wt, scale_off_out);
        }
        return kont_metal_wrap_mmap_or_copy(dev, mc, wt->data, wt->byte_len, buf_off_out);
    }
    if (m->weight_dtype == (uint32_t)KONT_DTYPE_Q4_0) {
        *dt_out = KONT_DTYPE_Q4_0;
        return kont_metal_wrap_mmap_or_copy(dev, mc, w_q4, kont_q4_matrix_bytes(rows, cols), buf_off_out);
    }
    if (m->weight_dtype == (uint32_t)KONT_DTYPE_F16) {
        *dt_out = KONT_DTYPE_F16;
        return kont_metal_wrap_mmap_or_copy(dev, mc, w_f16, (size_t)rows * cols * sizeof(uint16_t), buf_off_out);
    }
    *dt_out = KONT_DTYPE_F32;
    return kont_metal_wrap_mmap_or_copy(dev, mc, w_f32, (size_t)rows * cols * sizeof(float), buf_off_out);
}

int kont_metal_upload_model_weights(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    kont_metal_mmap_weights_init(dev, mc, m);
    mc->rms_final = kont_metal_wrap_mmap_or_copy(dev, mc, m->rms_final, (size_t)m->hidden_dim * sizeof(float), &mc->rms_final_off);
    mc->tok_embed = upload_wt_or_legacy(dev, mc, m, &m->wt_tok_embed,
                                        m->tok_embed, m->tok_embed_f16, m->tok_embed_q4,
                                        m->vocab_size, m->hidden_dim, 0, &mc->tok_embed_dt,
                                        &mc->tok_embed_scale_off, &mc->tok_embed_off);
    int tied = (m->tie_word_embeddings &&
                ((m->wt_tok_embed.data && m->wt_lm_head.data == m->wt_tok_embed.data) ||
                 (m->tok_embed_f16 && m->lm_head_f16 == m->tok_embed_f16) ||
                 (m->tok_embed_q4 && m->lm_head_q4 == m->tok_embed_q4)));
    if (tied) {
        mc->lm_head           = mc->tok_embed;
        mc->lm_head_dt        = mc->tok_embed_dt;
        mc->lm_head_scale_off = mc->tok_embed_scale_off;
        mc->lm_head_off       = mc->tok_embed_off;
    } else {
        mc->lm_head = upload_wt_or_legacy(dev, mc, m, &m->wt_lm_head,
                                          m->lm_head, m->lm_head_f16, m->lm_head_q4,
                                          m->vocab_size, m->hidden_dim, 1, &mc->lm_head_dt,
                                          &mc->lm_head_scale_off, &mc->lm_head_off);
    }
    mc->layers = (kont_metal_layer_t *)calloc(m->n_layers, sizeof(kont_metal_layer_t));
    if (!mc->tok_embed || !mc->rms_final || !mc->lm_head || !mc->layers || !mc->dummy_bias) return 0;

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        kont_metal_layer_t *ml = &mc->layers[l];
        ml->rms_att = kont_metal_wrap_mmap_or_copy(dev, mc, lw->rms_att, (size_t)m->hidden_dim * sizeof(float), &ml->rms_att_off);
        ml->rms_ffn = kont_metal_wrap_mmap_or_copy(dev, mc, lw->rms_ffn, (size_t)m->hidden_dim * sizeof(float), &ml->rms_ffn_off);
        ml->q_norm  = lw->q_norm ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->q_norm, (size_t)m->head_dim * sizeof(float), &ml->q_norm_off) : nil;
        ml->k_norm  = lw->k_norm ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->k_norm, (size_t)m->head_dim * sizeof(float), &ml->k_norm_off) : nil;
        const uint32_t q_dim = kont_model_q_dim(m);
        const uint32_t wq_rows = m->has_attn_q_gate ? (2u * q_dim) : q_dim;
        ml->bq = lw->bq ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->bq, (size_t)q_dim * sizeof(float), &ml->bq_off) : mc->dummy_bias;
        ml->bk = lw->bk ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->bk, (size_t)m->kv_dim * sizeof(float), &ml->bk_off) : mc->dummy_bias;
        ml->bv = lw->bv ? kont_metal_wrap_mmap_or_copy(dev, mc, lw->bv, (size_t)m->kv_dim * sizeof(float), &ml->bv_off) : mc->dummy_bias;

        const int is_ssm_layer = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
                                  m->layer_kinds &&
                                  m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        const uint32_t wo_cols = is_ssm_layer ? (m->ssm_n_heads * m->ssm_head_v_dim) : q_dim;
        ml->wo = upload_wt_or_legacy(dev, mc, m, &lw->wt_o, lw->wo, lw->wo_f16, lw->wo_q4, m->hidden_dim, wo_cols, 1, &ml->wo_dt, &ml->wo_scale_off, &ml->wo_off);
        if (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT || is_ssm_layer) {
            if (m->n_routed_experts == 0u) {
                ml->w_gate = upload_wt_or_legacy(dev, mc, m, &lw->wt_gate, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, m->ffn_dim,    m->hidden_dim, 1, &ml->w_gate_dt, &ml->w_gate_scale_off, &ml->w_gate_off);
                ml->w_up   = upload_wt_or_legacy(dev, mc, m, &lw->wt_up,   lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   m->ffn_dim,    m->hidden_dim, 1, &ml->w_up_dt,   &ml->w_up_scale_off,   &ml->w_up_off);
                ml->w_down = upload_wt_or_legacy(dev, mc, m, &lw->wt_down, lw->w_down, lw->w_down_f16, lw->w_down_q4, m->hidden_dim, m->ffn_dim,    1, &ml->w_down_dt, &ml->w_down_scale_off, &ml->w_down_off);
                if (!ml->w_gate || !ml->w_up || !ml->w_down) return 0;
            }
            if (!ml->rms_att || !ml->rms_ffn || !ml->wo) return 0;
            continue;
        }
        ml->wq = upload_wt_or_legacy(dev, mc, m, &lw->wt_q, lw->wq, lw->wq_f16, lw->wq_q4, wq_rows,   m->hidden_dim, 1, &ml->wq_dt, &ml->wq_scale_off, &ml->wq_off);
        ml->wk = upload_wt_or_legacy(dev, mc, m, &lw->wt_k, lw->wk, lw->wk_f16, lw->wk_q4, m->kv_dim, m->hidden_dim, 1, &ml->wk_dt, &ml->wk_scale_off, &ml->wk_off);
        ml->wv = upload_wt_or_legacy(dev, mc, m, &lw->wt_v, lw->wv, lw->wv_f16, lw->wv_q4, m->kv_dim, m->hidden_dim, 1, &ml->wv_dt, &ml->wv_scale_off, &ml->wv_off);
        if (m->n_routed_experts == 0u) {
            ml->w_gate = upload_wt_or_legacy(dev, mc, m, &lw->wt_gate, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, m->ffn_dim,    m->hidden_dim, 1, &ml->w_gate_dt, &ml->w_gate_scale_off, &ml->w_gate_off);
            ml->w_up   = upload_wt_or_legacy(dev, mc, m, &lw->wt_up,   lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   m->ffn_dim,    m->hidden_dim, 1, &ml->w_up_dt,   &ml->w_up_scale_off,   &ml->w_up_off);
            ml->w_down = upload_wt_or_legacy(dev, mc, m, &lw->wt_down, lw->w_down, lw->w_down_f16, lw->w_down_q4, m->hidden_dim, m->ffn_dim,    1, &ml->w_down_dt, &ml->w_down_scale_off, &ml->w_down_off);
            if (!ml->w_gate || !ml->w_up || !ml->w_down) return 0;
        }
        if (!ml->rms_att || !ml->rms_ffn || !ml->wq || !ml->wk || !ml->wv || !ml->wo) return 0;
    }
    if (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT ||
        m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT ||
        m->n_routed_experts > 0u) {
        if (!kont_metal_mla_moe_init(dev, mc, m)) return 0;
    }
    if (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT) {
        if (!kont_metal_ssm_pool_bind(dev, mc, m)) return 0;
        if (!kont_metal_hybrid_ssm_init(dev, mc, m)) return 0;
    }
    if (m->weight_mem_mode == 3u) {
        (void)kont_metal_q2t_mmap_init(dev, mc, m);
    }
    kont_metal_q2t_finish_upload(mc);
    return 1;
}

void kont_metal_encode_embed(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                             kont_metal_ctx_t *mc, id<MTLBuffer> buf_in_tokens,
                             uint32_t B, uint32_t H, uint32_t V) {
    [enc setBuffer:mc->tok_embed offset:(NSUInteger)mc->tok_embed_off atIndex:0];
    [enc setBuffer:buf_in_tokens offset:0 atIndex:1];
    [enc setBuffer:mc->buf_X     offset:0 atIndex:2];
    if (mc->tok_embed_dt == KONT_DTYPE_Q4_0) {
        [enc setComputePipelineState:rt->pso_embed_q4];
        host_q4_embed_params_t qep = {(uint64_t)kont_q4_qs_bytes(V, H), B, H};
        [enc setBytes:&qep length:sizeof(qep) atIndex:3];
    } else if (mc->tok_embed_dt == KONT_DTYPE_FP8_E4M3) {
        [enc setComputePipelineState:rt->pso_embed_fp8_e4m3];
        host_q4_embed_params_t qep = {mc->tok_embed_scale_off, B, H};
        [enc setBytes:&qep length:sizeof(qep) atIndex:3];
    } else {
        id<MTLComputePipelineState> pso = rt->pso_embed;
        switch (mc->tok_embed_dt) {
            case KONT_DTYPE_F16:      pso = rt->pso_embed_f16;      break;
            case KONT_DTYPE_BF16:     pso = rt->pso_embed_bf16;     break;
            case KONT_DTYPE_Q8_0:     pso = rt->pso_embed_q8_0;     break;
            case KONT_DTYPE_Q4_K_M:   pso = rt->pso_embed_q4_k;     break;
            case KONT_DTYPE_Q6_K:     pso = rt->pso_embed_q6_k;     break;
            case KONT_DTYPE_MXFP4:    pso = rt->pso_embed_mxfp4;    break;
            case KONT_DTYPE_PTQ1_0:   pso = rt->pso_embed_ptq1_0;   break;
            default:                  pso = rt->pso_embed;          break;
        }
        [enc setComputePipelineState:pso];
        host_embed_params_t ep = {B, H};
        [enc setBytes:&ep length:sizeof(ep) atIndex:3];
    }
    [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

int kont_metal_encode_gemm_ext_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                   id<MTLBuffer> bufC, kont_dtype_t w_dt, uint64_t scale_off,
                                   uint32_t B, uint32_t N, uint32_t K) {
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        if (!rt || !enc || !bufA || !bufW || !bufC || B == 0u || N == 0u || K == 0u || (K % 128u) != 0u) return 0;
        uint32_t pi = (B == 1u) ? 0u : 1u;
        uint32_t bm = (pi == 0u) ? 1u : 4u;
        uint32_t bn = (pi == 0u) ? 16u : 4u; /* 2 sg x NR0 (8 for b1, 2 for b4) */
        id<MTLComputePipelineState> pso = rt->pso_ptq1_fast[pi];
        if (!pso) return 0;
        host_q4_gemm_params_t p = {scale_off, B, N, K, 0u};
        [enc setComputePipelineState:pso];
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((N + bn - 1u) / bn, (B + bm - 1u) / bm, 1)
            threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        return 1;
    }
    int ei = kont_frontier_ext_dtype_slot(w_dt);
    kont_ext_tile_plan_t tp;
    if (ei < 0 || !rt || !enc || !kont_frontier_select_ext_tile(w_dt, B, N, K, &tp)) return 0;

    /* ADR-0021, ADR-0035 & ADR-0038 (Quint #29, #43, #46; Lean Thms 100--102, 156, 168):
     * Geometry-driven 5-tile AMX dispatch + interior Direct-A `64x64` (`BK=64`, `16.0 KB`
     * TG SRAM, zero `sA` copy, 2x fewer barriers). Every tile executes identical K=0..K-1
     * step-8 `simdgroup_float8x8` MMA -> literal 0-ULP (`memcmp == 0`)! */
    id<MTLComputePipelineState> pso = rt->pso_ext_tiled[ei][tp.tile_id];
    if (tp.tile_id == (uint32_t)KONT_EXT_TILE_64X64 &&
        (B & 63u) == 0u && (N & 63u) == 0u && (K & 63u) == 0u &&
        rt->pso_ext_64x64_dirA[ei]) {
        pso = rt->pso_ext_64x64_dirA[ei];
    }
    if (!pso) return 0;

    host_q4_gemm_params_t p = {scale_off, B, N, K, 0u};
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(tp.grid_x, tp.grid_y, 1)
        threadsPerThreadgroup:MTLSizeMake(tp.tgx, 1, 1)];
    return 1;
}

int kont_metal_encode_gemm_ext_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                  id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                  kont_dtype_t w_dt, uint64_t scale_off,
                                  uint32_t B, uint32_t N, uint32_t K) {
    return kont_metal_encode_gemm_ext_off(rt, enc, bufA, bufW, 0ULL, bufC, w_dt, scale_off, B, N, K);
}

int kont_metal_encode_gemm_ext(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                               id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                               kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K) {
    return kont_metal_encode_gemm_ext_off(rt, enc, bufA, bufW, 0ULL, bufC, w_dt, 0ULL, B, N, K);
}

void kont_metal_encode_head_rmsnorm_off(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                        id<MTLBuffer> bufX, id<MTLBuffer> bufW, uint64_t w_off,
                                        uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps) {
    host_head_rms_params_t p = {B, n_heads, head_dim, eps};
    [enc setComputePipelineState:rt->pso_head_rmsnorm_0ulp];
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBytes:&p length:sizeof(p) atIndex:2];
    [enc dispatchThreadgroups:MTLSizeMake(n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
}

void kont_metal_encode_head_rmsnorm(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                    id<MTLBuffer> bufX, id<MTLBuffer> bufW,
                                    uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps) {
    kont_metal_encode_head_rmsnorm_off(rt, enc, bufX, bufW, 0ULL, B, n_heads, head_dim, eps);
}

int32_t kont_metal_verify_0ulp_ext(kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || dim == 0u || batch_size == 0u) return 0;
    size_t wbytes = kont_dtype_matrix_bytes(w_dtype, dim, dim);
    if (wbytes == 0u) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        float *wf = (float *)malloc((size_t)dim * dim * sizeof(float));
        if (!wf) return 0;
        for (size_t i = 0; i < (size_t)dim * dim; ++i) wf[i] = sinf((float)(i + 5u) * 0.019f) * 0.35f;

        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:wbytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN ||
            !kont_quantize_f32_to_dtype(wf, dim, dim, w_dtype, (uint8_t *)bufW.contents)) {
            free(wf);
            return 0;
        }
        free(wf);

        float *a = (float *)bufA.contents;
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.15f;
                a[(size_t)b * dim + k] = (b == 0u) ? base : (base * 0.65f + (float)(b % 5u) * 0.07f);
            }
        }
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (!kont_metal_encode_gemm_ext(rt, enc, bufA, bufW, bufC1, w_dtype, 1u, dim, dim) ||
            !kont_metal_encode_gemm_ext(rt, enc, bufA, bufW, bufCN, w_dtype, batch_size, dim, dim)) {
            [enc endEncoding];
            return 0;
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

/* ADR-0021 Comprehensive 5-Dtype x 11-Batch x Aligned/Unaligned + Fail-Closed Oracle
 * (Quint Spec #29 & Lean Theorems 100--102). */
int32_t kont_metal_verify_ext_quant_tiled_0ulp(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return 0;

    static const kont_dtype_t dtypes[7] = {
        KONT_DTYPE_BF16, KONT_DTYPE_FP8_E4M3, KONT_DTYPE_Q8_0,
        KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K, KONT_DTYPE_MXFP4,
        KONT_DTYPE_PTQ1_0
    };
    static const uint32_t batches[11] = {1u, 2u, 7u, 8u, 9u, 16u, 17u, 32u, 33u, 64u, 65u};
    static const uint32_t shapes_n[2] = {256u, 273u};
    const uint32_t K = 256u;
    const uint32_t max_B = 65u;
    const uint32_t sentinel_bits = 0xDEADBEEFu;

    @autoreleasepool {
        /* 1. Fail-closed block alignment rejection (`invBlockAlignmentFailClosed`). */
        {
            id<MTLBuffer> dummy = [rt->device newBufferWithLength:4096 options:MTLResourceStorageModeShared];
            if (!dummy) return 0;
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            int bad1 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_Q8_0,   4u, 64u, 48u);
            int bad2 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_Q4_K_M, 4u, 64u, 128u);
            int bad3 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_Q6_K,   4u, 64u, 128u);
            int bad4 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_MXFP4,  4u, 64u, 48u);
            int bad5 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_PTQ1_0, 4u, 64u, 64u);
            [enc endEncoding];
            if (bad1 != 0 || bad2 != 0 || bad3 != 0 || bad4 != 0 || bad5 != 0) return 0;
        }

        /* 2. Matrix 0-ULP across every dtype, tile boundary, aligned & unaligned N,
         *    CPU dequant parity, and out-of-bounds sentinel preservation. */
        id<MTLBuffer> bufA = [rt->device newBufferWithLength:(size_t)max_B * K * sizeof(float)
                                                    options:MTLResourceStorageModeShared];
        if (!bufA) return 0;
        float *a = (float *)bufA.contents;
        for (uint32_t b = 0u; b < max_B; ++b) {
            for (uint32_t k = 0u; k < K; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.15f + sinf((float)(k + 3u) * 0.047f) * 0.35f;
                a[(size_t)b * K + k] = (b == 0u) ? base : (base * 0.65f + (float)((b * 7u + k) % 13u) * 0.04f);
            }
        }

        for (int si = 0; si < 2; ++si) {
            uint32_t N = shapes_n[si];
            size_t row_bytes = (size_t)N * sizeof(float);
            size_t guard_floats = 64u;
            size_t c_cap_floats = (size_t)max_B * N + guard_floats;

            float *wf    = (float *)malloc((size_t)N * K * sizeof(float));
            float *wdeq  = (float *)malloc((size_t)N * K * sizeof(float));
            float *cref0 = (float *)malloc(row_bytes);
            if (!wf || !wdeq || !cref0) {
                free(wf); free(wdeq); free(cref0);
                return 0;
            }
            for (size_t i = 0; i < (size_t)N * K; ++i) {
                wf[i] = sinf((float)(i + 5u) * 0.019f) * 0.35f + cosf((float)(i + 11u) * 0.007f) * 0.15f;
            }

            id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufCN = [rt->device newBufferWithLength:c_cap_floats * sizeof(float) options:MTLResourceStorageModeShared];
            if (!bufC1 || !bufCN) {
                free(wf); free(wdeq); free(cref0);
                return 0;
            }

            for (int di = 0; di < 7; ++di) {
                kont_dtype_t dt = dtypes[di];
                const kont_dtype_traits_t *tr = kont_dtype_traits(dt);
                size_t wbytes = kont_dtype_matrix_bytes(dt, N, K);
                if (!tr || !tr->dequant_row_f32 || wbytes == 0u) {
                    free(wf); free(wdeq); free(cref0);
                    return 0;
                }
                id<MTLBuffer> bufW = [rt->device newBufferWithLength:wbytes options:MTLResourceStorageModeShared];
                if (!bufW || !kont_quantize_f32_to_dtype(wf, N, K, dt, (uint8_t *)bufW.contents)) {
                    free(wf); free(wdeq); free(cref0);
                    return 0;
                }

                /* Portable C11 CPU dequant reference for row 0. */
                size_t row_wbytes = wbytes / (size_t)N;
                const uint8_t *wraw = (const uint8_t *)bufW.contents;
                for (uint32_t n = 0u; n < N; ++n) {
                    tr->dequant_row_f32(wraw + (size_t)n * row_wbytes, wdeq + (size_t)n * K, K);
                    double acc = 0.0;
                    for (uint32_t k = 0u; k < K; ++k) {
                        acc += (double)a[k] * (double)wdeq[(size_t)n * K + k];
                    }
                    cref0[n] = (float)acc;
                }

                /* Baseline B=1 via 1sg_8x16 tile. */
                {
                    id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
                    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                    int ok = kont_metal_encode_gemm_ext(rt, enc, bufA, bufW, bufC1, dt, 1u, N, K);
                    [enc endEncoding];
                    if (!ok) { free(wf); free(wdeq); free(cref0); return 0; }
                    [cb commit];
                    [cb waitUntilCompleted];
                }

                const float *c1 = (const float *)bufC1.contents;
                for (uint32_t n = 0u; n < N; ++n) {
                    float diff = fabsf(c1[n] - cref0[n]);
                    if (!(diff < 1e-4f)) {
                        free(wf); free(wdeq); free(cref0);
                        return 0;
                    }
                }

                /* Sweep all 11 batch sizes across all 4 tile boundaries. */
                for (int bi = 0; bi < 11; ++bi) {
                    uint32_t B = batches[bi];
                    uint32_t *cu = (uint32_t *)bufCN.contents;
                    size_t active_elems = (size_t)B * N;
                    for (size_t g = 0u; g < guard_floats; ++g) {
                        cu[active_elems + g] = sentinel_bits;
                    }
                    id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
                    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                    int ok = kont_metal_encode_gemm_ext(rt, enc, bufA, bufW, bufCN, dt, B, N, K);
                    [enc endEncoding];
                    if (!ok) { free(wf); free(wdeq); free(cref0); return 0; }
                    [cb commit];
                    [cb waitUntilCompleted];

                    /* Literal 0-ULP invariance: row 0 at batch B == row 0 at batch 1. */
                    if (memcmp(bufC1.contents, bufCN.contents, row_bytes) != 0) {
                        free(wf); free(wdeq); free(cref0);
                        return 0;
                    }
                    /* Zero out-of-bounds leak beyond active_elems (`invZeroOutOfBoundsLeak`). */
                    for (size_t g = 0u; g < guard_floats; ++g) {
                        if (cu[active_elems + g] != sentinel_bits) {
                            free(wf); free(wdeq); free(cref0);
                            return 0;
                        }
                    }
                }
            }

            free(wf); free(wdeq); free(cref0);
        }
    }
    return 1;
}

int kont_metal_encode_fused_gate_up_swiglu_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                              id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                              id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                              kont_dtype_t gate_dt, uint64_t gate_scale_off,
                                              kont_dtype_t up_dt,   uint64_t up_scale_off,
                                              uint32_t B, uint32_t F, uint32_t H) {
    if (gate_dt != up_dt || B == 0u || B > 48u) return 0;
    if (kont_frontier_ext_dtype_slot(gate_dt) >= 0) {
        return kont_metal_encode_ext_fused_swiglu(rt, enc, bufA, bufWGate, bufWUp, bufHB,
                                                  gate_dt, gate_scale_off, up_dt, up_scale_off, B, F, H);
    }
    if (gate_scale_off != 0ULL || up_scale_off != 0ULL) return 0;
    return kont_metal_encode_fused_gate_up_swiglu(rt, enc, bufA, bufWGate, bufWUp, bufHB, gate_dt, B, F, H);
}

int kont_metal_encode_fused_qkv_ex(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> bufA, id<MTLBuffer> bufWq, id<MTLBuffer> bufWk,
                                   id<MTLBuffer> bufWv, id<MTLBuffer> bufQ, id<MTLBuffer> bufK,
                                   id<MTLBuffer> bufV,
                                   kont_dtype_t q_dt, uint64_t q_scale_off,
                                   kont_dtype_t k_dt, uint64_t k_scale_off,
                                   kont_dtype_t v_dt, uint64_t v_scale_off,
                                   uint32_t B, uint32_t H, uint32_t KV) {
    if (q_dt != k_dt || k_dt != v_dt || B == 0u || B > 48u) return 0;
    if (kont_frontier_ext_dtype_slot(q_dt) >= 0) {
        id<MTLBuffer> ws[3] = { bufWq, bufWk, bufWv };
        id<MTLBuffer> cs[3] = { bufQ,  bufK,  bufV  };
        kont_dtype_t dts[3] = { q_dt,  k_dt,  v_dt  };
        uint64_t     sos[3] = { q_scale_off, k_scale_off, v_scale_off };
        uint32_t     ns[3]  = { H, KV, KV };
        return kont_metal_encode_ext_fused_multi_proj(rt, enc, bufA, 3u, ws, cs, dts, sos, ns, B, H);
    }
    if (q_scale_off != 0ULL || k_scale_off != 0ULL || v_scale_off != 0ULL) return 0;
    return kont_metal_encode_fused_qkv(rt, enc, bufA, bufWq, bufWk, bufWv, bufQ, bufK, bufV, q_dt, B, H, KV);
}

int kont_metal_encode_fused_gate_up_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                           id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                           kont_dtype_t w_dt, uint32_t B, uint32_t F, uint32_t H) {
    /* Phase I1 (Lean Theorem 47): B <= 48 stays fused; B >= 49 prefill routes to 64x64 / 64x64_dirA! */
    if (B == 0u || B > 48u) return 0;
    if (w_dt == KONT_DTYPE_F16) {
        host_gemm_params_t p = {B, F, H};
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufWGate offset:0 atIndex:1];
        [enc setBuffer:bufWUp   offset:0 atIndex:2];
        [enc setBuffer:bufHB    offset:0 atIndex:3];
        [enc setBytes:&p length:sizeof(p) atIndex:4];
        if (B <= 32u) {
            [enc setComputePipelineState:rt->pso_fused_gate_up_swiglu_f16_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            [enc setComputePipelineState:rt->pso_fused_gate_up_swiglu_f16_16x32];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 15u) / 16u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        return 1;
    }
    if (w_dt == KONT_DTYPE_Q4_0 && (H & 31u) == 0u) {
        host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(F, H), B, F, H, 0u};
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufWGate offset:0 atIndex:1];
        [enc setBuffer:bufWUp   offset:0 atIndex:2];
        [enc setBuffer:bufHB    offset:0 atIndex:3];
        [enc setBytes:&p length:sizeof(p) atIndex:4];
        if (B <= 16u) {
            [enc setComputePipelineState:rt->pso_fused_gate_up_swiglu_q4_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            [enc setComputePipelineState:rt->pso_fused_gate_up_swiglu_q4_32x32];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 31u) / 32u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        return 1;
    }
    return 0;
}

int kont_metal_encode_fused_qkv(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                id<MTLBuffer> bufA, id<MTLBuffer> bufWq, id<MTLBuffer> bufWk,
                                id<MTLBuffer> bufWv, id<MTLBuffer> bufQ, id<MTLBuffer> bufK,
                                id<MTLBuffer> bufV, kont_dtype_t w_dt,
                                uint32_t B, uint32_t H, uint32_t KV) {
    if (B == 0u || B > 32u) return 0;
    if (w_dt != KONT_DTYPE_F16 && !(w_dt == KONT_DTYPE_Q4_0 && (H & 31u) == 0u)) return 0;
    host_fused_qkv_params_t p = {
        (w_dt == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(H, H)  : 0ULL,
        (w_dt == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(KV, H) : 0ULL,
        B, H, KV, 0u
    };
    [enc setBuffer:bufA  offset:0 atIndex:0];
    [enc setBuffer:bufWq offset:0 atIndex:1];
    [enc setBuffer:bufWk offset:0 atIndex:2];
    [enc setBuffer:bufWv offset:0 atIndex:3];
    [enc setBuffer:bufQ  offset:0 atIndex:4];
    [enc setBuffer:bufK  offset:0 atIndex:5];
    [enc setBuffer:bufV  offset:0 atIndex:6];
    [enc setBytes:&p length:sizeof(p) atIndex:7];
    if (w_dt == KONT_DTYPE_Q4_0 && (H & 31u) == 0u && (KV & 31u) == 0u) {
        uint32_t total_tgs_x = (H + 2u * KV + 31u) / 32u;
        [enc setComputePipelineState:rt->pso_fused_qkv_q4_8x32];
        [enc dispatchThreadgroups:MTLSizeMake(total_tgs_x, (B + 7u) / 8u, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return 1;
    }
    if (B > 8u || (w_dt == KONT_DTYPE_Q4_0 && B > 2u)) return 0;
    uint32_t total_tgs_x = (H + 7u) / 8u + 2u * ((KV + 7u) / 8u);
    [enc setComputePipelineState:(w_dt == KONT_DTYPE_Q4_0
                                  ? rt->pso_fused_qkv_q4_1sg_8x8
                                  : rt->pso_fused_qkv_f16_1sg_8x8)];
    [enc dispatchThreadgroups:MTLSizeMake(total_tgs_x, (B + 7u) / 8u, 1)
        threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    return 1;
}

int32_t kont_metal_verify_fused_swiglu_0ulp(kont_dtype_t w_dtype, uint32_t H, uint32_t F, uint32_t B) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || H == 0u || F == 0u || B == 0u || B > 48u) return 0;
    if (w_dtype != KONT_DTYPE_F16 && w_dtype != KONT_DTYPE_Q4_0) return 0;
    if (w_dtype == KONT_DTYPE_Q4_0 && (H & 31u) != 0u) return 0;
    @autoreleasepool {
        size_t a_bytes = (size_t)B * H * sizeof(float);
        size_t c_bytes = (size_t)B * F * sizeof(float);
        size_t w_bytes = (w_dtype == KONT_DTYPE_F16)
                         ? (size_t)F * H * sizeof(uint16_t)
                         : kont_q4_matrix_bytes(F, H);
        id<MTLBuffer> bufA   = [rt->device newBufferWithLength:a_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWG  = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWU  = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRef = [rt->device newBufferWithLength:c_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufUp  = [rt->device newBufferWithLength:c_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFus = [rt->device newBufferWithLength:c_bytes options:MTLResourceStorageModeShared];
        if (!bufA || !bufWG || !bufWU || !bufRef || !bufUp || !bufFus) return 0;

        float *a = (float *)bufA.contents;
        for (size_t i = 0; i < (size_t)B * H; ++i) a[i] = cosf((float)(i + 1u) * 0.097f) * 1.1f;

        if (w_dtype == KONT_DTYPE_F16) {
            uint16_t *wg = (uint16_t *)bufWG.contents;
            uint16_t *wu = (uint16_t *)bufWU.contents;
            for (size_t i = 0; i < (size_t)F * H; ++i) {
                wg[i] = kont_pack_f16(sinf((float)(i + 3u) * 0.017f) * 0.3f);
                wu[i] = kont_pack_f16(cosf((float)(i + 7u) * 0.023f) * 0.3f);
            }
        } else {
            uint8_t *wg = (uint8_t *)bufWG.contents;
            uint8_t *wu = (uint8_t *)bufWU.contents;
            size_t qs_off = kont_q4_qs_bytes(F, H);
            uint32_t nb = H / 32u;
            uint32_t *qsg = (uint32_t *)wg, *qsu = (uint32_t *)wu;
            uint16_t *scg = (uint16_t *)(wg + qs_off), *scu = (uint16_t *)(wu + qs_off);
            for (size_t i = 0; i < (size_t)F * nb; ++i) {
                scg[i] = kont_pack_f16(0.03f + (float)(i % 9u) * 0.004f);
                scu[i] = kont_pack_f16(0.025f + (float)(i % 7u) * 0.005f);
                for (uint32_t w = 0; w < 4u; ++w) {
                    qsg[i * 4u + w] = (uint32_t)(0x13579BDFu ^ (uint32_t)((i + 1u) * 2654435761u + w * 17u));
                    qsu[i * 4u + w] = (uint32_t)(0x2468ACE0u ^ (uint32_t)((i + 5u) * 2246822519u + w * 29u));
                }
            }
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        /* 1. Unfused 0-ULP reference: Gate + Up + SwiGLU */
        if (w_dtype == KONT_DTYPE_F16) {
            host_gemm_params_t p = {B, F, H};
            id<MTLComputePipelineState> pso = (B > 16u) ? rt->pso_gemm_f16_32x64
                                            : ((B > 8u) ? rt->pso_gemm_f16_16x64 : rt->pso_gemm_f16_8x32);
            MTLSize grid = (B > 16u) ? MTLSizeMake((F + 63u) / 64u, (B + 31u) / 32u, 1)
                         : ((B > 8u) ? MTLSizeMake((F + 63u) / 64u, (B + 15u) / 16u, 1)
                                     : MTLSizeMake((F + 31u) / 32u, (B + 7u) / 8u, 1));
            [enc setComputePipelineState:pso];
            [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufWG offset:0 atIndex:1];
            [enc setBuffer:bufRef offset:0 atIndex:2]; [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:grid threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufWU offset:0 atIndex:1];
            [enc setBuffer:bufUp offset:0 atIndex:2]; [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:grid threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(F, H), B, F, H, 0u};
            id<MTLComputePipelineState> pso = (B > 16u) ? rt->pso_gemm_q4_32x64
                                            : ((B > 8u) ? rt->pso_gemm_q4_16x64 : rt->pso_gemm_q4_8x32);
            MTLSize grid = (B > 16u) ? MTLSizeMake((F + 63u) / 64u, (B + 31u) / 32u, 1)
                         : ((B > 8u) ? MTLSizeMake((F + 63u) / 64u, (B + 15u) / 16u, 1)
                                     : MTLSizeMake((F + 31u) / 32u, (B + 7u) / 8u, 1));
            [enc setComputePipelineState:pso];
            [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufWG offset:0 atIndex:1];
            [enc setBuffer:bufRef offset:0 atIndex:2]; [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:grid threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufWU offset:0 atIndex:1];
            [enc setBuffer:bufUp offset:0 atIndex:2]; [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:grid threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        uint32_t bf_len = B * F;
        [enc setComputePipelineState:rt->pso_swiglu];
        [enc setBuffer:bufRef offset:0 atIndex:0];
        [enc setBuffer:bufUp  offset:0 atIndex:1];
        [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        /* 2. Fused P3 0-ULP kernel */
        if (!kont_metal_encode_fused_gate_up_swiglu(rt, enc, bufA, bufWG, bufWU, bufFus, w_dtype, B, F, H)) {
            [enc endEncoding];
            return 0;
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (memcmp(bufRef.contents, bufFus.contents, c_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_fused_qkv_0ulp(kont_dtype_t w_dtype, uint32_t H, uint32_t KV, uint32_t B) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || H == 0u || KV == 0u || B == 0u || B > 32u) return 0;
    if (w_dtype != KONT_DTYPE_F16 && w_dtype != KONT_DTYPE_Q4_0) return 0;
    if (w_dtype == KONT_DTYPE_F16 && B > 8u) return 0;
    if (w_dtype == KONT_DTYPE_Q4_0 && (H & 31u) != 0u) return 0;
    @autoreleasepool {
        size_t a_bytes  = (size_t)B * H * sizeof(float);
        size_t q_bytes  = (size_t)B * H * sizeof(float);
        size_t kv_bytes = (size_t)B * KV * sizeof(float);
        size_t wq_bytes = (w_dtype == KONT_DTYPE_F16) ? (size_t)H * H * sizeof(uint16_t)  : kont_q4_matrix_bytes(H, H);
        size_t wk_bytes = (w_dtype == KONT_DTYPE_F16) ? (size_t)KV * H * sizeof(uint16_t) : kont_q4_matrix_bytes(KV, H);
        id<MTLBuffer> bufA   = [rt->device newBufferWithLength:a_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWq  = [rt->device newBufferWithLength:wq_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWk  = [rt->device newBufferWithLength:wk_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWv  = [rt->device newBufferWithLength:wk_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ1  = [rt->device newBufferWithLength:q_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufK1  = [rt->device newBufferWithLength:kv_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufV1  = [rt->device newBufferWithLength:kv_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ2  = [rt->device newBufferWithLength:q_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufK2  = [rt->device newBufferWithLength:kv_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufV2  = [rt->device newBufferWithLength:kv_bytes options:MTLResourceStorageModeShared];
        if (!bufA || !bufWq || !bufWk || !bufWv || !bufQ1 || !bufK1 || !bufV1 || !bufQ2 || !bufK2 || !bufV2) return 0;

        float *a = (float *)bufA.contents;
        for (size_t i = 0; i < (size_t)B * H; ++i) a[i] = sinf((float)(i + 1u) * 0.083f) * 1.2f;
        if (w_dtype == KONT_DTYPE_F16) {
            uint16_t *wq = (uint16_t *)bufWq.contents;
            uint16_t *wk = (uint16_t *)bufWk.contents;
            uint16_t *wv = (uint16_t *)bufWv.contents;
            for (size_t i = 0; i < (size_t)H * H; ++i) wq[i] = kont_pack_f16(cosf((float)(i + 1u) * 0.019f) * 0.3f);
            for (size_t i = 0; i < (size_t)KV * H; ++i) {
                wk[i] = kont_pack_f16(sinf((float)(i + 5u) * 0.029f) * 0.3f);
                wv[i] = kont_pack_f16(cosf((float)(i + 9u) * 0.031f) * 0.3f);
            }
        } else {
            uint32_t nb = H / 32u;
            uint8_t *ws[3] = { (uint8_t *)bufWq.contents, (uint8_t *)bufWk.contents, (uint8_t *)bufWv.contents };
            uint32_t rs[3] = { H, KV, KV };
            for (int m = 0; m < 3; ++m) {
                size_t qoff = kont_q4_qs_bytes(rs[m], H);
                uint32_t *qs = (uint32_t *)ws[m];
                uint16_t *sc = (uint16_t *)(ws[m] + qoff);
                for (size_t i = 0; i < (size_t)rs[m] * nb; ++i) {
                    sc[i] = kont_pack_f16(0.02f + (float)((i + (size_t)m * 3u) % 11u) * 0.004f);
                    for (uint32_t w = 0; w < 4u; ++w)
                        qs[i * 4u + w] = (uint32_t)(0xA5A55A5Au ^ (uint32_t)((i + (size_t)m + 1u) * 2654435761u + w * 13u));
                }
            }
        }
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (w_dtype == KONT_DTYPE_F16) {
            host_gemm_params_t pq = {B, H, H}, pkv = {B, KV, H};
            uint32_t gy = (B + 7u) / 8u;
            [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
            [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufWq offset:0 atIndex:1];
            [enc setBuffer:bufQ1 offset:0 atIndex:2]; [enc setBytes:&pq length:sizeof(pq) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((H + 31u) / 32u, gy, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setBuffer:bufWk offset:0 atIndex:1]; [enc setBuffer:bufK1 offset:0 atIndex:2];
            [enc setBytes:&pkv length:sizeof(pkv) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((KV + 31u) / 32u, gy, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setBuffer:bufWv offset:0 atIndex:1]; [enc setBuffer:bufV1 offset:0 atIndex:2];
            [enc dispatchThreadgroups:MTLSizeMake((KV + 31u) / 32u, gy, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            host_q4_gemm_params_t pq  = {(uint64_t)kont_q4_qs_bytes(H, H), B, H, H, 0u};
            host_q4_gemm_params_t pkv = {(uint64_t)kont_q4_qs_bytes(KV, H), B, KV, H, 0u};
            uint32_t gy = (B + 7u) / 8u;
            [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
            [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufWq offset:0 atIndex:1];
            [enc setBuffer:bufQ1 offset:0 atIndex:2]; [enc setBytes:&pq length:sizeof(pq) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((H + 31u) / 32u, gy, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setBuffer:bufWk offset:0 atIndex:1]; [enc setBuffer:bufK1 offset:0 atIndex:2];
            [enc setBytes:&pkv length:sizeof(pkv) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((KV + 31u) / 32u, gy, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc setBuffer:bufWv offset:0 atIndex:1]; [enc setBuffer:bufV1 offset:0 atIndex:2];
            [enc dispatchThreadgroups:MTLSizeMake((KV + 31u) / 32u, gy, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        if (!kont_metal_encode_fused_qkv(rt, enc, bufA, bufWq, bufWk, bufWv, bufQ2, bufK2, bufV2, w_dtype, B, H, KV)) {
            [enc endEncoding]; return 0;
        }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return (memcmp(bufQ1.contents, bufQ2.contents, q_bytes) == 0 &&
                memcmp(bufK1.contents, bufK2.contents, kv_bytes) == 0 &&
                memcmp(bufV1.contents, bufV2.contents, kv_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_q4_lm_head_vec4_0ulp(uint32_t V, uint32_t H, uint32_t B) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || V == 0u || H == 0u || (H & 31u) != 0u || B == 0u) return 0;
    @autoreleasepool {
        size_t a_bytes = (size_t)B * H * sizeof(float);
        size_t w_bytes = kont_q4_matrix_bytes(V, H);
        size_t qoff    = kont_q4_qs_bytes(V, H);
        size_t c1_bytes = (size_t)V * sizeof(float);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:a_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:c1_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:c1_bytes * B options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN) return 0;

        float *a = (float *)bufA.contents;
        for (uint32_t b = 0; b < B; ++b) {
            for (uint32_t k = 0; k < H; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                a[(size_t)b * H + k] = (b == 0u) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
            }
        }
        uint8_t *wraw = (uint8_t *)bufW.contents;
        uint32_t *qs = (uint32_t *)wraw;
        uint16_t *sc = (uint16_t *)(wraw + qoff);
        uint32_t nb = H / 32u;
        for (size_t i = 0; i < (size_t)V * nb; ++i) {
            sc[i] = kont_pack_f16(0.03f + (float)(i % 9u) * 0.004f);
            for (uint32_t w = 0; w < 4u; ++w)
                qs[i * 4u + w] = (uint32_t)(0x13579BDFu ^ (uint32_t)((i + 1u) * 2654435761u + w * 19u));
        }
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_lm_head_q4_vec4];
        host_q4_gemm_params_t p1 = {(uint64_t)qoff, 1u, V, H, 0u};
        [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2]; [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((V + 3u) / 4u, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
        host_q4_gemm_params_t pN = {(uint64_t)qoff, B, V, H, 0u};
        [enc setComputePipelineState:((B > 1u) ? rt->pso_lm_head_q4_vec4_b4 : rt->pso_lm_head_q4_vec4)];
        [enc setBuffer:bufCN offset:0 atIndex:2]; [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((V + 3u) / 4u, (B > 1u) ? ((B + 3u) / 4u) : 1u, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return (memcmp(bufC1.contents, bufCN.contents, c1_bytes) == 0) ? 1 : 0;
    }
}

/* =========================================================================
 * Phase J2 Selective Final-Token Logits & Sparse LM-Head Helpers (Lean Thm 49)
 * ========================================================================= */
int kont_metal_prepare_sparse_lm_head(kont_metal_ctx_t *mc,
                                      const kont_batch_ctx_t *bc,
                                      kont_metal_cmd_slot_t *slot,
                                      uint32_t B, uint32_t V) {
    if ((mc->lm_head_dt != KONT_DTYPE_F16 && mc->lm_head_dt != KONT_DTYPE_Q4_0) || B == 0u) return 0;
    uint32_t *sparse_ids    = (uint32_t *)slot->buf_sparse_ids.contents;
    uint32_t *sparse_counts = (uint32_t *)slot->buf_sparse_counts.contents;

    for (uint32_t b = 0u; b < B; ++b) {
        const kont_bitset_t *bs = bc->masks[b];
        if (!bs || bs->n_words < mc->mask_n_words) return 0;
        uint32_t cnt = 0u;
        for (uint32_t w = 0u; w < mc->mask_n_words; ++w) {
            cnt += (uint32_t)__builtin_popcountll(bs->words[w]);
            if (cnt > KONT_SPARSE_LM_MAX_CANDS) return 0;
        }
        if (cnt == 0u) return 0;
        uint32_t *dst = sparse_ids + (size_t)b * KONT_SPARSE_LM_MAX_CANDS;
        uint32_t out = 0u;
        for (uint32_t w = 0u; w < mc->mask_n_words; ++w) {
            uint64_t bits = bs->words[w];
            while (bits) {
                uint32_t tz = (uint32_t)__builtin_ctzll(bits);
                uint32_t id = (w << 6u) + tz;
                if (id < V && out < KONT_SPARSE_LM_MAX_CANDS) dst[out++] = id;
                bits &= bits - 1ULL;
            }
        }
        if (out == 0u) return 0;
        sparse_counts[b] = out;
    }
    return 1;
}

uint32_t kont_metal_prepare_selective_rows(const kont_batch_ctx_t *bc,
                                           kont_metal_cmd_slot_t *slot,
                                           uint32_t B) {
    uint32_t *gpu_idx = (uint32_t *)slot->buf_sel_idx.contents;
    uint32_t k = 0u;
    for (uint32_t b = 0u; b < B; ++b) {
        if (bc->want_logits && bc->want_logits[b]) {
            slot->sel_src_rows[k] = b;
            gpu_idx[k] = b;
            ++k;
        }
    }
    slot->sel_count = k;
    return k;
}

void kont_metal_populate_selective_masks(kont_metal_ctx_t *mc,
                                         const kont_batch_ctx_t *bc,
                                         kont_metal_cmd_slot_t *slot,
                                         uint32_t K) {
    uint32_t *has_mask   = (uint32_t *)slot->buf_has_mask.contents;
    uint64_t *mask_words = (uint64_t *)slot->buf_mask_words.contents;
    for (uint32_t k = 0u; k < K; ++k) {
        uint32_t b = slot->sel_src_rows[k];
        const kont_bitset_t *bs = bc->masks[b];
        if (bs && bs->n_words >= mc->mask_n_words) {
            has_mask[k] = 1u;
            memcpy(mask_words + (size_t)k * mc->mask_n_words,
                   bs->words, (size_t)mc->mask_n_words * sizeof(uint64_t));
        } else {
            has_mask[k] = 0u;
        }
    }
}

void kont_metal_encode_gather_rows(kont_metal_runtime_t *rt,
                                   id<MTLComputeCommandEncoder> enc,
                                   id<MTLBuffer> src,
                                   id<MTLBuffer> dst,
                                   id<MTLBuffer> idx_buf,
                                   uint32_t K, uint32_t H) {
    host_gather_rows_params_t gp = {K, H};
    [enc setComputePipelineState:rt->pso_gather_rows_f32];
    [enc setBuffer:src     offset:0 atIndex:0];
    [enc setBuffer:dst     offset:0 atIndex:1];
    [enc setBuffer:idx_buf offset:0 atIndex:2];
    [enc setBytes:&gp length:sizeof(gp) atIndex:3];
    [enc dispatchThreads:MTLSizeMake(H, K, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

void kont_metal_unpack_selective_results(kont_metal_ctx_t *mc,
                                         kont_metal_cmd_slot_t *slot,
                                         int32_t slot_id,
                                         kont_batch_ctx_t *bc,
                                         int32_t ran) {
    if (ran <= 0) return;
    if (slot->compute_logits == 2) {
        const int32_t *out = (const int32_t *)slot->buf_out_tokens.contents;
        if (bc) {
            for (int32_t i = 0; i < ran; ++i) bc->out_tokens[i] = -1;
        }
        if (slot->logits_row_map) {
            for (uint32_t i = 0u; i < (uint32_t)ran && i < mc->max_batch; ++i)
                slot->logits_row_map[i] = -1;
            slot->logits_batch = (uint32_t)ran;
        }
        for (uint32_t k = 0u; k < slot->sel_count; ++k) {
            uint32_t b = slot->sel_src_rows[k];
            if (bc && b < (uint32_t)ran) bc->out_tokens[b] = out[k];
            if (slot->logits_row_map && b < mc->max_batch)
                slot->logits_row_map[b] = (int32_t)k;
        }
        mc->last_logits_slot = slot_id;
    } else if (slot->compute_logits == 1) {
        slot->logits_batch = 0u;
        mc->last_logits_slot = slot_id;
        if (bc) memcpy(bc->out_tokens, slot->buf_out_tokens.contents, (size_t)ran * sizeof(int32_t));
    } else {
        slot->logits_batch = 0u;
        if (bc) memset(bc->out_tokens, 0, (size_t)ran * sizeof(int32_t));
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
