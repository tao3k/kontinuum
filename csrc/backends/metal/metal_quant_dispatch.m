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

static id<MTLBuffer> upload_wt_or_legacy(id<MTLDevice> dev, const kont_model_t *m,
                                         const kont_weight_tensor_t *wt,
                                         const float *w_f32, const uint16_t *w_f16, const uint8_t *w_q4,
                                         uint32_t rows, uint32_t cols, kont_dtype_t *dt_out) {
    if (wt && wt->data && wt->byte_len > 0u) {
        *dt_out = wt->dtype;
        return wrap_or_copy(dev, wt->data, wt->byte_len);
    }
    if (m->weight_dtype == (uint32_t)KONT_DTYPE_Q4_0) {
        *dt_out = KONT_DTYPE_Q4_0;
        return wrap_or_copy(dev, w_q4, kont_q4_matrix_bytes(rows, cols));
    }
    if (m->weight_dtype == (uint32_t)KONT_DTYPE_F16) {
        *dt_out = KONT_DTYPE_F16;
        return wrap_or_copy(dev, w_f16, (size_t)rows * cols * sizeof(uint16_t));
    }
    *dt_out = KONT_DTYPE_F32;
    return wrap_or_copy(dev, w_f32, (size_t)rows * cols * sizeof(float));
}

int kont_metal_upload_model_weights(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    mc->rms_final = wrap_or_copy(dev, m->rms_final, (size_t)m->hidden_dim * sizeof(float));
    mc->tok_embed = upload_wt_or_legacy(dev, m, &m->wt_tok_embed,
                                        m->tok_embed, m->tok_embed_f16, m->tok_embed_q4,
                                        m->vocab_size, m->hidden_dim, &mc->tok_embed_dt);
    int tied = (m->tie_word_embeddings &&
                ((m->wt_tok_embed.data && m->wt_lm_head.data == m->wt_tok_embed.data) ||
                 (m->tok_embed_f16 && m->lm_head_f16 == m->tok_embed_f16) ||
                 (m->tok_embed_q4 && m->lm_head_q4 == m->tok_embed_q4)));
    if (tied) {
        mc->lm_head    = mc->tok_embed;
        mc->lm_head_dt = mc->tok_embed_dt;
    } else {
        mc->lm_head = upload_wt_or_legacy(dev, m, &m->wt_lm_head,
                                          m->lm_head, m->lm_head_f16, m->lm_head_q4,
                                          m->vocab_size, m->hidden_dim, &mc->lm_head_dt);
    }
    mc->layers = (kont_metal_layer_t *)calloc(m->n_layers, sizeof(kont_metal_layer_t));
    if (!mc->tok_embed || !mc->rms_final || !mc->lm_head || !mc->layers || !mc->dummy_bias) return 0;

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        kont_metal_layer_t *ml = &mc->layers[l];
        ml->rms_att = wrap_or_copy(dev, lw->rms_att, (size_t)m->hidden_dim * sizeof(float));
        ml->rms_ffn = wrap_or_copy(dev, lw->rms_ffn, (size_t)m->hidden_dim * sizeof(float));
        ml->q_norm  = lw->q_norm ? wrap_or_copy(dev, lw->q_norm, (size_t)m->head_dim * sizeof(float)) : nil;
        ml->k_norm  = lw->k_norm ? wrap_or_copy(dev, lw->k_norm, (size_t)m->head_dim * sizeof(float)) : nil;
        ml->bq = lw->bq ? wrap_or_copy(dev, lw->bq, (size_t)m->hidden_dim * sizeof(float)) : mc->dummy_bias;
        ml->bk = lw->bk ? wrap_or_copy(dev, lw->bk, (size_t)m->kv_dim     * sizeof(float)) : mc->dummy_bias;
        ml->bv = lw->bv ? wrap_or_copy(dev, lw->bv, (size_t)m->kv_dim     * sizeof(float)) : mc->dummy_bias;

        ml->wq     = upload_wt_or_legacy(dev, m, &lw->wt_q,    lw->wq,     lw->wq_f16,     lw->wq_q4,     m->hidden_dim, m->hidden_dim, &ml->wq_dt);
        ml->wk     = upload_wt_or_legacy(dev, m, &lw->wt_k,    lw->wk,     lw->wk_f16,     lw->wk_q4,     m->kv_dim,     m->hidden_dim, &ml->wk_dt);
        ml->wv     = upload_wt_or_legacy(dev, m, &lw->wt_v,    lw->wv,     lw->wv_f16,     lw->wv_q4,     m->kv_dim,     m->hidden_dim, &ml->wv_dt);
        ml->wo     = upload_wt_or_legacy(dev, m, &lw->wt_o,    lw->wo,     lw->wo_f16,     lw->wo_q4,     m->hidden_dim, m->hidden_dim, &ml->wo_dt);
        ml->w_gate = upload_wt_or_legacy(dev, m, &lw->wt_gate, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, m->ffn_dim,    m->hidden_dim, &ml->w_gate_dt);
        ml->w_up   = upload_wt_or_legacy(dev, m, &lw->wt_up,   lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   m->ffn_dim,    m->hidden_dim, &ml->w_up_dt);
        ml->w_down = upload_wt_or_legacy(dev, m, &lw->wt_down, lw->w_down, lw->w_down_f16, lw->w_down_q4, m->hidden_dim, m->ffn_dim,    &ml->w_down_dt);
        if (!ml->rms_att || !ml->rms_ffn || !ml->wq || !ml->wk || !ml->wv || !ml->wo ||
            !ml->w_gate || !ml->w_up || !ml->w_down) return 0;
    }
    return 1;
}

void kont_metal_encode_embed(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                             kont_metal_ctx_t *mc, id<MTLBuffer> buf_in_tokens,
                             uint32_t B, uint32_t H, uint32_t V) {
    [enc setBuffer:mc->tok_embed offset:0 atIndex:0];
    [enc setBuffer:buf_in_tokens offset:0 atIndex:1];
    [enc setBuffer:mc->buf_X     offset:0 atIndex:2];
    if (mc->tok_embed_dt == KONT_DTYPE_Q4_0) {
        [enc setComputePipelineState:rt->pso_embed_q4];
        host_q4_embed_params_t qep = {(uint64_t)kont_q4_qs_bytes(V, H), B, H};
        [enc setBytes:&qep length:sizeof(qep) atIndex:3];
    } else {
        id<MTLComputePipelineState> pso = rt->pso_embed;
        switch (mc->tok_embed_dt) {
            case KONT_DTYPE_F16:      pso = rt->pso_embed_f16;      break;
            case KONT_DTYPE_BF16:     pso = rt->pso_embed_bf16;     break;
            case KONT_DTYPE_FP8_E4M3: pso = rt->pso_embed_fp8_e4m3; break;
            case KONT_DTYPE_Q8_0:     pso = rt->pso_embed_q8_0;     break;
            case KONT_DTYPE_Q4_K_M:   pso = rt->pso_embed_q4_k;     break;
            case KONT_DTYPE_Q6_K:     pso = rt->pso_embed_q6_k;     break;
            default:                  pso = rt->pso_embed;          break;
        }
        [enc setComputePipelineState:pso];
        host_embed_params_t ep = {B, H};
        [enc setBytes:&ep length:sizeof(ep) atIndex:3];
    }
    [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
}

int kont_metal_encode_gemm_ext(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                               id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                               kont_dtype_t w_dt, uint32_t B, uint32_t N, uint32_t K) {
    id<MTLComputePipelineState> pso = nil;
    switch (w_dt) {
        case KONT_DTYPE_BF16:     pso = rt->pso_gemm_bf16_0ulp;     break;
        case KONT_DTYPE_FP8_E4M3: pso = rt->pso_gemm_fp8_e4m3_0ulp; break;
        case KONT_DTYPE_Q8_0:     pso = rt->pso_gemm_q8_0_0ulp;     break;
        case KONT_DTYPE_Q4_K_M:   pso = rt->pso_gemm_q4_k_0ulp;     break;
        case KONT_DTYPE_Q6_K:     pso = rt->pso_gemm_q6_k_0ulp;     break;
        default:                  return 0;
    }
    host_gemm_params_t p = {B, N, K};
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    return 1;
}

void kont_metal_encode_head_rmsnorm(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                    id<MTLBuffer> bufX, id<MTLBuffer> bufW,
                                    uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps) {
    host_head_rms_params_t p = {B, n_heads, head_dim, eps};
    [enc setComputePipelineState:rt->pso_head_rmsnorm_0ulp];
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBytes:&p length:sizeof(p) atIndex:2];
    [enc dispatchThreadgroups:MTLSizeMake(n_heads, B, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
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

int kont_metal_encode_fused_gate_up_swiglu(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> bufA, id<MTLBuffer> bufWGate,
                                           id<MTLBuffer> bufWUp, id<MTLBuffer> bufHB,
                                           kont_dtype_t w_dt, uint32_t B, uint32_t F, uint32_t H) {
    if (B == 0u || B > 32u) return 0;
    if (w_dt == KONT_DTYPE_F16) {
        host_gemm_params_t p = {B, F, H};
        [enc setBuffer:bufA     offset:0 atIndex:0];
        [enc setBuffer:bufWGate offset:0 atIndex:1];
        [enc setBuffer:bufWUp   offset:0 atIndex:2];
        [enc setBuffer:bufHB    offset:0 atIndex:3];
        [enc setBytes:&p length:sizeof(p) atIndex:4];
        if (B <= 8u) {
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
        if (B <= 8u) {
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

int32_t kont_metal_verify_fused_swiglu_0ulp(kont_dtype_t w_dtype, uint32_t H, uint32_t F, uint32_t B) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || H == 0u || F == 0u || B == 0u || B > 32u) return 0;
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

#endif /* KONT_ENABLE_METAL && __APPLE__ */
