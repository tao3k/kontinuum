/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Persistent Metal execution context layout, zero-copy unified-memory buffer
 * upload helpers, MPS matrix-multiply cache, encoder lifecycle helpers,
 * hardware GPU device-timestamp accessors, and 0-ULP logits hashing/equality
 * utilities for `kontinuum_metal_exec.m`.
 */

#ifndef KONTINUUM_METAL_HELPERS_H
#define KONTINUUM_METAL_HELPERS_H

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_internal.h"
#include "kontinuum_shaders_sample.h"

#include <stdio.h>
#include <string.h>
#include <unistd.h>
#import <os/lock.h>

struct kont_metal_ctx {
    const kont_model_t *model;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint32_t            max_blocks_per_seq;
    uint32_t            mask_n_words;
    uint32_t            logits_cap;
    int32_t             zero_copy_arena;
    uint32_t            weight_dtype;
    bool                strict_qwen_f16;

    id<MTLBuffer>       tok_embed;
    id<MTLBuffer>       rms_final;
    id<MTLBuffer>       lm_head;
    id<MTLBuffer>       dummy_bias;
    kont_metal_layer_t *layers;

    id<MTLBuffer>       slab_buf;

    kont_mps_cache_entry_t mps_cache[KONT_MPS_CACHE_CAP];
    uint32_t               mps_cache_len;

    /* Quint-verified double-buffered command slots & FIFO epoch retirement. */
    kont_metal_cmd_slot_t  slots[KONT_METAL_SLOTS];
    os_unfair_lock         owner_lock;
    uint64_t               queue_instance;
    uint64_t               submitted_epoch;
    uint64_t               retired_epoch;
    uint64_t               gpu_prefill_us;
    uint64_t               gpu_decode_us;

    /* Shared device scratch buffers (hazard-tracked serially by MTLCommandQueue). */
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
    id<MTLBuffer>       buf_splitk_partials;
    id<MTLBuffer>       buf_logits;
    id<MTLComputePipelineState> pso_bitset_sample;
};

static id<MTLComputePipelineState> compile_sample_pso(id<MTLDevice> dev) {
    NSError *err = nil;
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    id<MTLLibrary> lib = [dev newLibraryWithSource:kKontinuumMslSampleSource options:opts error:&err];
    if (!lib) {
        fprintf(stderr, "kontinuum_metal: sampler MSL compile error: %s\n",
                err ? [[err localizedDescription] UTF8String] : "unknown");
        return nil;
    }
    id<MTLFunction> fn = [lib newFunctionWithName:@"kont_msl_bitset_sample"];
    if (!fn) return nil;
    id<MTLComputePipelineState> pso = [dev newComputePipelineStateWithFunction:fn error:&err];
    if (!pso) {
        fprintf(stderr, "kontinuum_metal: sampler PSO error: %s\n",
                err ? [[err localizedDescription] UTF8String] : "unknown");
    }
    return pso;
}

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

static int ensure_slot_mask_capacity(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                     kont_metal_cmd_slot_t *slot, uint32_t B) {
    if (slot->mask_cap >= B && slot->buf_mask_words && slot->buf_sparse_ids) return 1;
    uint32_t new_cap = (B < 64u) ? 64u : B;
    slot->buf_mask_words = [dev newBufferWithLength:(size_t)new_cap * mc->mask_n_words * sizeof(uint64_t)
                                            options:MTLResourceStorageModeShared];
    slot->buf_sparse_ids = [dev newBufferWithLength:(size_t)new_cap * KONT_SPARSE_LM_MAX_CANDS * sizeof(uint32_t)
                                            options:MTLResourceStorageModeShared];
    if (!slot->buf_mask_words || !slot->buf_sparse_ids) return 0;
    slot->mask_cap = new_cap;
    return 1;
}

static int ensure_logits_capacity(id<MTLDevice> dev, kont_metal_ctx_t *mc, uint32_t B) {
    if (mc->logits_cap >= B && mc->buf_logits) return 1;
    uint32_t new_cap = (B < 64u) ? 64u : B;
    mc->buf_logits = [dev newBufferWithLength:(size_t)new_cap * mc->model->vocab_size * sizeof(float)
                                      options:MTLResourceStorageModeShared];
    if (!mc->buf_logits) return 0;
    mc->logits_cap = new_cap;
    return 1;
}

int32_t kont_metal_ctx_zero_copy_arena(const kont_metal_ctx_t *mc) {
    return mc ? mc->zero_copy_arena : 0;
}

int32_t kont_metal_ctx_inflight_slots(kont_metal_ctx_t *mc) {
    if (!mc) return 0;
    int32_t n = 0;
    os_unfair_lock_lock(&mc->owner_lock);
    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
        if (mc->slots[s].in_flight) ++n;
    }
    os_unfair_lock_unlock(&mc->owner_lock);
    return n;
}

uint64_t kont_metal_ctx_gpu_prefill_us(kont_metal_ctx_t *mc) {
    if (!mc) return 0ULL;
    os_unfair_lock_lock(&mc->owner_lock);
    uint64_t v = mc->gpu_prefill_us;
    os_unfair_lock_unlock(&mc->owner_lock);
    return v;
}

uint64_t kont_metal_ctx_gpu_decode_us(kont_metal_ctx_t *mc) {
    if (!mc) return 0ULL;
    os_unfair_lock_lock(&mc->owner_lock);
    uint64_t v = mc->gpu_decode_us;
    os_unfair_lock_unlock(&mc->owner_lock);
    return v;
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

static bool use_kv_only_tail(uint32_t rows) {
    return rows >= 1024u && rows <= 2048u;
}

uint64_t kont_metal_batch_logits_fnv64(const kont_metal_ctx_t *mc, uint32_t batch_idx) {
    if (!mc || !mc->model || batch_idx >= mc->logits_cap || !mc->buf_logits) return 0ULL;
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
    if (!mc || !mc->model || idx_a >= mc->logits_cap || idx_b >= mc->logits_cap || !mc->buf_logits) return 0;
    const uint32_t V = mc->model->vocab_size;
    const float *base = (const float *)mc->buf_logits.contents;
    return (memcmp(base + (size_t)idx_a * V, base + (size_t)idx_b * V, (size_t)V * sizeof(float)) == 0) ? 1 : 0;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
#endif /* KONTINUUM_METAL_HELPERS_H */
