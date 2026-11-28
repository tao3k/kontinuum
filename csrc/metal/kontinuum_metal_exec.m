/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Persistent Unified-Memory Metal Transformer batch execution context:
 * zero-copy C11 COW slab arena wrapping, weight upload, MPS kernel cache,
 * and single-command-buffer continuous-batch Transformer forward pass.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    id<MTLBuffer> rms_att;
    id<MTLBuffer> wq;
    id<MTLBuffer> wk;
    id<MTLBuffer> wv;
    id<MTLBuffer> bq;
    id<MTLBuffer> bk;
    id<MTLBuffer> bv;
    id<MTLBuffer> wo;
    id<MTLBuffer> rms_ffn;
    id<MTLBuffer> w_gate;
    id<MTLBuffer> w_up;
    id<MTLBuffer> w_down;
} kont_metal_layer_t;

#define KONT_MPS_CACHE_CAP 32

typedef struct {
    uint32_t                 B;
    uint32_t                 N;
    uint32_t                 K;
    MPSMatrixMultiplication *mm;
} kont_mps_cache_entry_t;

struct kont_metal_ctx {
    const kont_model_t *model;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint32_t            max_blocks_per_seq;
    uint32_t            mask_n_words;
    int32_t             zero_copy_arena;
    uint32_t            weight_dtype;

    id<MTLBuffer>       tok_embed;
    id<MTLBuffer>       rms_final;
    id<MTLBuffer>       lm_head;
    id<MTLBuffer>       dummy_bias;
    kont_metal_layer_t *layers;

    id<MTLBuffer>       slab_buf;

    kont_mps_cache_entry_t mps_cache[KONT_MPS_CACHE_CAP];
    uint32_t               mps_cache_len;

    id<MTLBuffer>       buf_in_tokens;
    id<MTLBuffer>       buf_positions;
    id<MTLBuffer>       buf_page_table;
    id<MTLBuffer>       buf_has_mask;
    id<MTLBuffer>       buf_mask_words;
    id<MTLBuffer>       buf_out_tokens;

    id<MTLBuffer>       buf_X;
    id<MTLBuffer>       buf_XB;
    id<MTLBuffer>       buf_XB2;
    id<MTLBuffer>       buf_Q;
    id<MTLBuffer>       buf_K;
    id<MTLBuffer>       buf_V;
    id<MTLBuffer>       buf_HB;
    id<MTLBuffer>       buf_HB2;
    id<MTLBuffer>       buf_A_f16;
    id<MTLBuffer>       buf_attn_split_O;
    id<MTLBuffer>       buf_attn_split_MS;
    id<MTLBuffer>       buf_logits;
};

static id<MTLBuffer> wrap_or_upload_bytes(id<MTLDevice> dev, const void *src, size_t nbytes) {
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

static id<MTLBuffer> upload_f32(id<MTLDevice> dev, const float *src, size_t count) {
    return wrap_or_upload_bytes(dev, src, count * sizeof(float));
}

static id<MTLBuffer> upload_u16(id<MTLDevice> dev, const uint16_t *src, size_t count) {
    return wrap_or_upload_bytes(dev, src, count * sizeof(uint16_t));
}

static id<MTLBuffer> upload_bytes(id<MTLDevice> dev, const uint8_t *src, size_t nbytes) {
    return wrap_or_upload_bytes(dev, src, nbytes);
}

kont_metal_ctx_t *kont_metal_ctx_create(const kont_model_t *m, kont_arena_t *arena,
                                        uint32_t max_batch, uint32_t max_seq_len) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !m || !arena || max_batch == 0 || max_seq_len == 0) return NULL;
    if (m->head_dim > 128u) return NULL;

    @autoreleasepool {
        kont_metal_ctx_t *mc = (kont_metal_ctx_t *)calloc(1, sizeof(kont_metal_ctx_t));
        if (!mc) return NULL;
        mc->model = m;
        mc->arena = arena;
        mc->max_batch = max_batch;
        mc->max_seq_len = max_seq_len;
        mc->max_blocks_per_seq = (max_seq_len + m->tokens_per_block - 1u) / m->tokens_per_block + 2u;
        mc->mask_n_words = (m->vocab_size + 63u) / 64u;
        mc->weight_dtype = m->weight_dtype;

        mc->slab_buf = [rt->device newBufferWithBytesNoCopy:arena->slab_mem
                                                     length:arena->slab_alloc_bytes
                                                    options:MTLResourceStorageModeShared
                                                deallocator:nil];
        if (!mc->slab_buf) { free(mc); return NULL; }
        mc->zero_copy_arena = 1;
        mc->dummy_bias = [rt->device newBufferWithLength:16 options:MTLResourceStorageModeShared];

        mc->rms_final = upload_f32(rt->device, m->rms_final, m->hidden_dim);
        if (m->weight_dtype == 2u) {
            size_t emb_b = kont_q4_matrix_bytes(m->vocab_size, m->hidden_dim);
            mc->tok_embed = upload_bytes(rt->device, m->tok_embed_q4, emb_b);
            mc->lm_head   = (m->tie_word_embeddings && m->lm_head_q4 == m->tok_embed_q4)
                            ? mc->tok_embed
                            : upload_bytes(rt->device, m->lm_head_q4, emb_b);
        } else if (m->weight_dtype == 1u) {
            mc->tok_embed = upload_u16(rt->device, m->tok_embed_f16, (size_t)m->vocab_size * m->hidden_dim);
            mc->lm_head   = (m->tie_word_embeddings && m->lm_head_f16 == m->tok_embed_f16)
                            ? mc->tok_embed
                            : upload_u16(rt->device, m->lm_head_f16, (size_t)m->vocab_size * m->hidden_dim);
        } else {
            mc->tok_embed = upload_f32(rt->device, m->tok_embed, (size_t)m->vocab_size * m->hidden_dim);
            mc->lm_head   = upload_f32(rt->device, m->lm_head,   (size_t)m->vocab_size * m->hidden_dim);
        }
        mc->layers = (kont_metal_layer_t *)calloc(m->n_layers, sizeof(kont_metal_layer_t));
        if (!mc->tok_embed || !mc->rms_final || !mc->lm_head || !mc->layers || !mc->dummy_bias) {
            kont_metal_ctx_destroy(mc);
            return NULL;
        }
        for (uint32_t l = 0; l < m->n_layers; ++l) {
            const kont_layer_weights_t *lw = &m->layers[l];
            mc->layers[l].rms_att = upload_f32(rt->device, lw->rms_att, m->hidden_dim);
            mc->layers[l].rms_ffn = upload_f32(rt->device, lw->rms_ffn, m->hidden_dim);
            mc->layers[l].bq = lw->bq ? upload_f32(rt->device, lw->bq, m->hidden_dim) : mc->dummy_bias;
            mc->layers[l].bk = lw->bk ? upload_f32(rt->device, lw->bk, m->kv_dim)     : mc->dummy_bias;
            mc->layers[l].bv = lw->bv ? upload_f32(rt->device, lw->bv, m->kv_dim)     : mc->dummy_bias;
            if (m->weight_dtype == 2u) {
                size_t wq_b   = kont_q4_matrix_bytes(m->hidden_dim, m->hidden_dim);
                size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, m->hidden_dim);
                size_t wffn_b = kont_q4_matrix_bytes(m->ffn_dim, m->hidden_dim);
                size_t wdn_b  = kont_q4_matrix_bytes(m->hidden_dim, m->ffn_dim);
                mc->layers[l].wq     = upload_bytes(rt->device, lw->wq_q4,     wq_b);
                mc->layers[l].wk     = upload_bytes(rt->device, lw->wk_q4,     wkv_b);
                mc->layers[l].wv     = upload_bytes(rt->device, lw->wv_q4,     wkv_b);
                mc->layers[l].wo     = upload_bytes(rt->device, lw->wo_q4,     wq_b);
                mc->layers[l].w_gate = upload_bytes(rt->device, lw->w_gate_q4, wffn_b);
                mc->layers[l].w_up   = upload_bytes(rt->device, lw->w_up_q4,   wffn_b);
                mc->layers[l].w_down = upload_bytes(rt->device, lw->w_down_q4, wdn_b);
            } else if (m->weight_dtype == 1u) {
                mc->layers[l].wq     = upload_u16(rt->device, lw->wq_f16,     (size_t)m->hidden_dim * m->hidden_dim);
                mc->layers[l].wk     = upload_u16(rt->device, lw->wk_f16,     (size_t)m->kv_dim * m->hidden_dim);
                mc->layers[l].wv     = upload_u16(rt->device, lw->wv_f16,     (size_t)m->kv_dim * m->hidden_dim);
                mc->layers[l].wo     = upload_u16(rt->device, lw->wo_f16,     (size_t)m->hidden_dim * m->hidden_dim);
                mc->layers[l].w_gate = upload_u16(rt->device, lw->w_gate_f16, (size_t)m->ffn_dim * m->hidden_dim);
                mc->layers[l].w_up   = upload_u16(rt->device, lw->w_up_f16,   (size_t)m->ffn_dim * m->hidden_dim);
                mc->layers[l].w_down = upload_u16(rt->device, lw->w_down_f16, (size_t)m->hidden_dim * m->ffn_dim);
            } else {
                mc->layers[l].wq     = upload_f32(rt->device, lw->wq,     (size_t)m->hidden_dim * m->hidden_dim);
                mc->layers[l].wk     = upload_f32(rt->device, lw->wk,     (size_t)m->kv_dim * m->hidden_dim);
                mc->layers[l].wv     = upload_f32(rt->device, lw->wv,     (size_t)m->kv_dim * m->hidden_dim);
                mc->layers[l].wo     = upload_f32(rt->device, lw->wo,     (size_t)m->hidden_dim * m->hidden_dim);
                mc->layers[l].w_gate = upload_f32(rt->device, lw->w_gate, (size_t)m->ffn_dim * m->hidden_dim);
                mc->layers[l].w_up   = upload_f32(rt->device, lw->w_up,   (size_t)m->ffn_dim * m->hidden_dim);
                mc->layers[l].w_down = upload_f32(rt->device, lw->w_down, (size_t)m->hidden_dim * m->ffn_dim);
            }
        }

        const uint32_t B = max_batch;
        const uint32_t H = m->hidden_dim;
        const uint32_t KV = m->kv_dim;
        const uint32_t F = m->ffn_dim;
        const uint32_t V = m->vocab_size;
        const uint32_t max_k = (F > H) ? F : H;

        mc->buf_in_tokens  = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];
        mc->buf_positions  = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        mc->buf_page_table = [rt->device newBufferWithLength:(size_t)B * mc->max_blocks_per_seq * sizeof(int32_t) options:MTLResourceStorageModeShared];
        mc->buf_has_mask   = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        mc->buf_mask_words = [rt->device newBufferWithLength:(size_t)B * mc->mask_n_words * sizeof(uint64_t) options:MTLResourceStorageModeShared];
        mc->buf_out_tokens = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];

        mc->buf_X      = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB     = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB2    = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_Q      = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_K      = [rt->device newBufferWithLength:(size_t)B * KV    * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_V      = [rt->device newBufferWithLength:(size_t)B * KV    * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB     = [rt->device newBufferWithLength:(size_t)B * F     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB2    = [rt->device newBufferWithLength:(size_t)B * F     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_A_f16  = [rt->device newBufferWithLength:(size_t)B * max_k * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        mc->buf_attn_split_O  = [rt->device newBufferWithLength:(size_t)B * 8u * H * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_attn_split_MS = [rt->device newBufferWithLength:(size_t)B * 8u * m->n_heads * 2u * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_logits = [rt->device newBufferWithLength:(size_t)B * V     * sizeof(float) options:MTLResourceStorageModeShared];
        return mc;
    }
}

void kont_metal_ctx_destroy(kont_metal_ctx_t *mc) {
    if (!mc) return;
    @autoreleasepool {
        if (mc->layers && mc->model) {
            for (uint32_t l = 0; l < mc->model->n_layers; ++l) {
                mc->layers[l].rms_att = nil; mc->layers[l].wq     = nil;
                mc->layers[l].wk      = nil; mc->layers[l].wv     = nil;
                mc->layers[l].bq      = nil; mc->layers[l].bk     = nil;
                mc->layers[l].bv      = nil; mc->layers[l].wo     = nil;
                mc->layers[l].rms_ffn = nil; mc->layers[l].w_gate = nil;
                mc->layers[l].w_up    = nil; mc->layers[l].w_down = nil;
            }
            free(mc->layers);
        }
        mc->tok_embed = nil; mc->rms_final = nil; mc->lm_head = nil; mc->dummy_bias = nil;
        mc->slab_buf = nil;
        for (uint32_t i = 0; i < mc->mps_cache_len; ++i) mc->mps_cache[i].mm = nil;
        mc->buf_in_tokens = nil; mc->buf_positions = nil; mc->buf_page_table = nil;
        mc->buf_has_mask = nil; mc->buf_mask_words = nil; mc->buf_out_tokens = nil;
        mc->buf_X = nil; mc->buf_XB = nil; mc->buf_XB2 = nil;
        mc->buf_Q = nil; mc->buf_K = nil; mc->buf_V = nil;
        mc->buf_HB = nil; mc->buf_HB2 = nil; mc->buf_A_f16 = nil;
        mc->buf_attn_split_O = nil; mc->buf_attn_split_MS = nil; mc->buf_logits = nil;
        free(mc);
    }
}

int32_t kont_metal_ctx_zero_copy_arena(const kont_metal_ctx_t *mc) {
    return mc ? mc->zero_copy_arena : 0;
}

static MPSMatrixMultiplication *get_cached_mps_mm(kont_metal_runtime_t *rt,
                                                  kont_metal_ctx_t *mc,
                                                  uint32_t B, uint32_t N, uint32_t K) {
    for (uint32_t i = 0; i < mc->mps_cache_len; ++i) {
        if (mc->mps_cache[i].B == B && mc->mps_cache[i].N == N && mc->mps_cache[i].K == K) {
            return mc->mps_cache[i].mm;
        }
    }
    MPSMatrixMultiplication *mm = [[MPSMatrixMultiplication alloc] initWithDevice:rt->device
                                                                    transposeLeft:NO
                                                                   transposeRight:YES
                                                                       resultRows:B
                                                                    resultColumns:N
                                                                  interiorColumns:K
                                                                            alpha:1.0
                                                                             beta:0.0];
    if (mc->mps_cache_len < KONT_MPS_CACHE_CAP) {
        uint32_t idx = mc->mps_cache_len++;
        mc->mps_cache[idx].B  = B;
        mc->mps_cache[idx].N  = N;
        mc->mps_cache[idx].K  = K;
        mc->mps_cache[idx].mm = mm;
    }
    return mm;
}

static inline id<MTLComputeCommandEncoder> ensure_enc(id<MTLCommandBuffer> cb,
                                                      id<MTLComputeCommandEncoder> __strong *enc_ptr) {
    if (!*enc_ptr) *enc_ptr = [cb computeCommandEncoder];
    return *enc_ptr;
}

static inline void flush_enc(id<MTLComputeCommandEncoder> __strong *enc_ptr) {
    if (*enc_ptr) {
        [*enc_ptr endEncoding];
        *enc_ptr = nil;
    }
}

static void encode_gemm(kont_metal_runtime_t *rt,
                        kont_metal_ctx_t *mc,
                        id<MTLCommandBuffer> cb,
                        id<MTLComputeCommandEncoder> __strong *enc_ptr,
                        id<MTLBuffer> bufA,
                        id<MTLBuffer> bufW,
                        id<MTLBuffer> bufC,
                        uint32_t B, uint32_t N, uint32_t K,
                        int32_t deterministic_gemm) {
    if (mc->weight_dtype == 2u) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u};
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        if (B > 32u) {
            [enc setComputePipelineState:rt->pso_gemm_q4_64x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        } else if (B > 16u) {
            [enc setComputePipelineState:rt->pso_gemm_q4_32x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else if (B > 8u) {
            [enc setComputePipelineState:rt->pso_gemm_q4_16x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else if (N <= 2048u) {
            [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else {
            [enc setComputePipelineState:rt->pso_gemm_q4_8x64];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        return;
    }

    if (mc->weight_dtype == 1u) {
        if (deterministic_gemm || B < 24u) {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
            [enc setComputePipelineState:rt->pso_gemv_f16_0ulp];
            host_gemm_params_t p = {B, N, K};
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:bufC offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 3u) / 4u, B, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
        } else {
            uint32_t bk_len = B * K;
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
            [enc setComputePipelineState:rt->pso_f32_to_f16];
            [enc setBuffer:bufA          offset:0 atIndex:0];
            [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:1];
            [enc setBytes:&bk_len length:sizeof(bk_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bk_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            flush_enc(enc_ptr);

            MPSMatrixDescriptor *descA = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:K
                                                                              rowBytes:(size_t)K * sizeof(uint16_t)
                                                                              dataType:MPSDataTypeFloat16];
            MPSMatrixDescriptor *descW = [MPSMatrixDescriptor matrixDescriptorWithRows:N columns:K
                                                                              rowBytes:(size_t)K * sizeof(uint16_t)
                                                                              dataType:MPSDataTypeFloat16];
            MPSMatrixDescriptor *descC = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:N
                                                                              rowBytes:(size_t)N * sizeof(float)
                                                                              dataType:MPSDataTypeFloat32];
            MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:mc->buf_A_f16 descriptor:descA];
            MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW descriptor:descW];
            MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
            MPSMatrixMultiplication *mm = get_cached_mps_mm(rt, mc, B, N, K);
            [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
        }
        return;
    }

    if (deterministic_gemm || B < 32u) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        [enc setComputePipelineState:rt->pso_gemm_0ulp];
        host_gemm_params_t p = {B, N, K};
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        NSUInteger tx = (N >= 64u) ? 32u : ((N >= 16u) ? 16u : 8u);
        NSUInteger ty = (B >= 8u)  ? 8u  : B;
        [enc dispatchThreads:MTLSizeMake(N, B, 1) threadsPerThreadgroup:MTLSizeMake(tx, ty, 1)];
    } else {
        flush_enc(enc_ptr);
        MPSMatrixDescriptor *descA = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:K
                                                                          rowBytes:(size_t)K * sizeof(float)
                                                                          dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descW = [MPSMatrixDescriptor matrixDescriptorWithRows:N columns:K
                                                                          rowBytes:(size_t)K * sizeof(float)
                                                                          dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descC = [MPSMatrixDescriptor matrixDescriptorWithRows:B columns:N
                                                                          rowBytes:(size_t)N * sizeof(float)
                                                                          dataType:MPSDataTypeFloat32];
        MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:bufA descriptor:descA];
        MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW descriptor:descW];
        MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
        MPSMatrixMultiplication *mm = get_cached_mps_mm(rt, mc, B, N, K);
        [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
    }
}

static void encode_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                           id<MTLComputeCommandEncoder> __strong *enc_ptr,
                           id<MTLBuffer> bufX, id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                           uint32_t B, uint32_t H, float eps) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:rt->pso_rmsnorm_0ulp];
    host_rms_params_t p = {B, H, eps};
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufY offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

int32_t kont_metal_batch_exec(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc, int32_t deterministic_gemm) {
    return kont_metal_batch_exec_ex(mc, bc, deterministic_gemm, 1);
}

int32_t kont_metal_batch_exec_ex(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc,
                                 int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !mc || !bc || bc->cur_batch == 0) return 0;
    const kont_model_t *m = mc->model;
    const uint32_t B  = bc->cur_batch;
    const uint32_t H  = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F  = m->ffn_dim;
    const uint32_t V  = m->vocab_size;
    if (B > mc->max_batch) return 0;

    @autoreleasepool {
        int32_t  *in_toks    = (int32_t  *)mc->buf_in_tokens.contents;
        uint32_t *positions  = (uint32_t *)mc->buf_positions.contents;
        int32_t  *page_table = (int32_t  *)mc->buf_page_table.contents;
        uint32_t *has_mask   = (uint32_t *)mc->buf_has_mask.contents;
        uint64_t *mask_words = (uint64_t *)mc->buf_mask_words.contents;

        /* Pass 1: validate all batch rows and ensure writable/COW-isolated blocks
         * BEFORE copying page tables so multi-token chunked prefill on the same seq
         * sees the final block IDs across all rows in the wave. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            int32_t tid = bc->in_tokens[b];
            uint32_t pos = bc->positions[b];
            if (!seq || seq->arena != mc->arena || tid < 0 || (uint32_t)tid >= V) return 0;
            uint32_t blk_idx = pos / m->tokens_per_block;
            if (blk_idx >= mc->max_blocks_per_seq) return 0;
            if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        }
        /* Pass 2: populate Metal input metadata, page tables, and vocab masks. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            uint32_t pos = bc->positions[b];
            uint32_t blk_idx = pos / m->tokens_per_block;
            in_toks[b]   = bc->in_tokens[b];
            positions[b] = pos;
            memcpy(page_table + (size_t)b * mc->max_blocks_per_seq,
                   seq->block_ids,
                   (size_t)(blk_idx + 1u) * sizeof(int32_t));
            const kont_bitset_t *bs = bc->masks[b];
            if (compute_logits && bs && bs->n_words >= mc->mask_n_words) {
                has_mask[b] = 1u;
                memcpy(mask_words + (size_t)b * mc->mask_n_words,
                       bs->words,
                       (size_t)mc->mask_n_words * sizeof(uint64_t));
            } else {
                has_mask[b] = 0u;
            }
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> active_enc = nil;

        {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            [enc setBuffer:mc->tok_embed     offset:0 atIndex:0];
            [enc setBuffer:mc->buf_in_tokens offset:0 atIndex:1];
            [enc setBuffer:mc->buf_X         offset:0 atIndex:2];
            if (mc->weight_dtype == 2u) {
                [enc setComputePipelineState:rt->pso_embed_q4];
                host_q4_embed_params_t qep = {(uint64_t)kont_q4_qs_bytes(V, H), B, H};
                [enc setBytes:&qep length:sizeof(qep) atIndex:3];
            } else {
                [enc setComputePipelineState:(mc->weight_dtype == 1u ? rt->pso_embed_f16 : rt->pso_embed)];
                host_embed_params_t ep = {B, H};
                [enc setBytes:&ep length:sizeof(ep) atIndex:3];
            }
            [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }

        const int use_f16_kv = (mc->weight_dtype != 0u);
        const uint32_t block_stride_elems = mc->arena->bytes_per_block /
            (uint32_t)(use_f16_kv ? sizeof(uint16_t) : sizeof(float));
        const uint32_t bh_len = B * H;
        const uint32_t bf_len = B * F;

        for (uint32_t l = 0; l < m->n_layers; ++l) {
            kont_metal_layer_t *ml = &mc->layers[l];

            encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_att, mc->buf_XB, B, H, m->rms_eps);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wq, mc->buf_Q, B, H,  H, deterministic_gemm);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wk, mc->buf_K, B, KV, H, deterministic_gemm);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wv, mc->buf_V, B, KV, H, deterministic_gemm);

            {
                host_rope_params_t rp = {
                    B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                    l, m->tokens_per_block, block_stride_elems, mc->max_blocks_per_seq,
                    m->has_qkv_bias, m->rope_neox, m->rope_theta
                };
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:(use_f16_kv ? rt->pso_rope_scatter_f16 : rt->pso_rope_scatter)];
                [enc setBuffer:mc->buf_Q          offset:0 atIndex:0];
                [enc setBuffer:mc->buf_K          offset:0 atIndex:1];
                [enc setBuffer:mc->buf_V          offset:0 atIndex:2];
                [enc setBuffer:mc->slab_buf       offset:0 atIndex:3];
                [enc setBuffer:mc->buf_page_table offset:0 atIndex:4];
                [enc setBuffer:mc->buf_positions  offset:0 atIndex:5];
                [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                [enc setBuffer:ml->bq             offset:0 atIndex:7];
                [enc setBuffer:ml->bk             offset:0 atIndex:8];
                [enc setBuffer:ml->bv             offset:0 atIndex:9];
                [enc dispatchThreads:MTLSizeMake(H / 2u, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

                const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
                if (use_f16_kv && m->tokens_per_block == 16u && kv_mul <= 8u &&
                    (m->head_dim == 128u || m->head_dim == 64u)) {
                    [enc setComputePipelineState:(m->head_dim == 128u
                                                  ? rt->pso_flash_gqa_f16_s8_d128
                                                  : rt->pso_flash_gqa_f16_s8_d64)];
                    [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                    [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_page_table    offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_positions     offset:0 atIndex:3];
                    [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                    [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                    [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, (B + 7u) / 8u, 8)
                        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

                    [enc setComputePipelineState:rt->pso_flash_gqa_f16_s8_merge];
                    [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
                    [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1)
                        threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                } else {
                    [enc setComputePipelineState:(use_f16_kv ? rt->pso_paged_gqa_f16 : rt->pso_paged_gqa)];
                    [enc setBuffer:mc->buf_Q          offset:0 atIndex:0];
                    [enc setBuffer:mc->slab_buf       offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_page_table offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_positions  offset:0 atIndex:3];
                    [enc setBuffer:mc->buf_XB         offset:0 atIndex:4];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:5];
                    [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1)
                        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }
            }

            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wo, mc->buf_XB2, B, H, H, deterministic_gemm);

            {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_residual_add];
                [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
                [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }

            encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_ffn, mc->buf_XB, B, H, m->rms_eps);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_gate, mc->buf_HB,  B, F, H, deterministic_gemm);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_up,   mc->buf_HB2, B, F, H, deterministic_gemm);

            {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_swiglu];
                [enc setBuffer:mc->buf_HB  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }

            encode_gemm(rt, mc, cb, &active_enc, mc->buf_HB, ml->w_down, mc->buf_XB, B, H, F, deterministic_gemm);

            {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_residual_add];
                [enc setBuffer:mc->buf_X  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB offset:0 atIndex:1];
                [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
        }

        if (compute_logits) {
            encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->rms_final, mc->buf_XB, B, H, m->rms_eps);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, mc->lm_head, mc->buf_logits, B, V, H, deterministic_gemm);

            host_argmax_params_t ap = {B, V, mc->mask_n_words};
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            [enc setComputePipelineState:rt->pso_bitset_argmax];
            [enc setBuffer:mc->buf_logits     offset:0 atIndex:0];
            [enc setBuffer:mc->buf_mask_words offset:0 atIndex:1];
            [enc setBuffer:mc->buf_has_mask   offset:0 atIndex:2];
            [enc setBuffer:mc->buf_out_tokens offset:0 atIndex:3];
            [enc setBytes:&ap length:sizeof(ap) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        flush_enc(&active_enc);

        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status == MTLCommandBufferStatusError) {
            fprintf(stderr, "kontinuum_metal: command buffer error: %s\n",
                    cb.error ? [[cb.error localizedDescription] UTF8String] : "unknown");
            return 0;
        }

        if (compute_logits) {
            memcpy(bc->out_tokens, mc->buf_out_tokens.contents, (size_t)B * sizeof(int32_t));
        } else {
            memset(bc->out_tokens, 0, (size_t)B * sizeof(int32_t));
        }
        return (int32_t)B;
    }
}

uint64_t kont_metal_batch_logits_fnv64(const kont_metal_ctx_t *mc, uint32_t batch_idx) {
    if (!mc || !mc->model || batch_idx >= mc->max_batch || !mc->buf_logits) return 0ULL;
    const uint32_t V = mc->model->vocab_size;
    const uint32_t *words = (const uint32_t *)mc->buf_logits.contents + (size_t)batch_idx * V;
    uint64_t h = 14695981039346656037ULL;
    for (uint32_t i = 0; i < V; ++i) {
        h ^= (uint64_t)words[i];
        h *= 1099511628211ULL;
    }
    return h;
}

int32_t kont_metal_batch_logits_equal(const kont_metal_ctx_t *mc, uint32_t idx_a, uint32_t idx_b) {
    if (!mc || !mc->model || idx_a >= mc->max_batch || idx_b >= mc->max_batch || !mc->buf_logits) return 0;
    const uint32_t V = mc->model->vocab_size;
    const float *base = (const float *)mc->buf_logits.contents;
    return (memcmp(base + (size_t)idx_a * V, base + (size_t)idx_b * V, (size_t)V * sizeof(float)) == 0) ? 1 : 0;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
