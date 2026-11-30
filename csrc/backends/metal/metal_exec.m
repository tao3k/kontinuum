/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Persistent Unified-Memory Metal Transformer batch execution context:
 * zero-copy C11 COW slab arena wrapping, weight upload, 5-tile Cross-Kernel
 * 0-ULP FP16 (`simdgroup_float8x8`) & Q4_0 (`simdgroup_half8x8`) GEMM dispatch,
 * Sparse Row-Gather LM-Head, and Quint-verified Double-Buffered Asynchronous
 * GPU Completion Fence with Deferred COW KV Slab Reclamation (`async_metal_pipeline.qnt`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <stdatomic.h>
#import <os/lock.h>

static const kont_exec_ticket_t invalid_ticket = {
    .backend_id = (int32_t)KONT_BACKEND_METAL,
    .slot_id    = -1
};
static _Atomic uint64_t last_queue_instance;

static uint64_t allocate_queue_instance(void) {
    uint64_t last = atomic_load_explicit(&last_queue_instance, memory_order_relaxed);
    while (last != UINT64_MAX) {
        if (atomic_compare_exchange_weak_explicit(&last_queue_instance, &last, last + 1,
                memory_order_relaxed, memory_order_relaxed)) return last + 1;
    }
    return 0;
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

static int ensure_slot_logits_capacity(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                       kont_metal_cmd_slot_t *slot, uint32_t B) {
    if (slot->logits_cap >= B && slot->buf_logits) return 1;
    uint32_t new_cap = (B <= 16u) ? 16u : ((B <= 64u) ? 64u : B);
    slot->buf_logits = [dev newBufferWithLength:(size_t)new_cap * mc->model->vocab_size * sizeof(float)
                                        options:MTLResourceStorageModeShared];
    if (!slot->buf_logits) return 0;
    slot->logits_cap = new_cap;
    return 1;
}

void *kont_metal_plugin_ctx_create(const kont_model_t *m, kont_arena_t *arena,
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
        mc->owner_lock = (os_unfair_lock)OS_UNFAIR_LOCK_INIT;
        mc->queue_instance = allocate_queue_instance();
        if (!mc->queue_instance) { free(mc); return NULL; }

        mc->slab_buf = [rt->device newBufferWithBytesNoCopy:arena->slab_mem
                                                     length:arena->slab_alloc_bytes
                                                    options:MTLResourceStorageModeShared
                                                deallocator:nil];
        if (!mc->slab_buf) { free(mc); return NULL; }
        mc->zero_copy_arena = 1;
        mc->dummy_bias = [rt->device newBufferWithLength:16 options:MTLResourceStorageModeShared];

        if (!kont_metal_upload_model_weights(rt->device, mc, m)) {
            kont_metal_plugin_ctx_destroy(mc);
            return NULL;
        }

        const uint32_t B = max_batch;
        const uint32_t H = m->hidden_dim;
        const uint32_t KV = m->kv_dim;
        const uint32_t F = m->ffn_dim;
        const uint32_t init_decode_cap = (B < 64u) ? B : 64u;
        const uint32_t max_k = (F > H) ? F : H;

        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            kont_metal_cmd_slot_t *sl = &mc->slots[s];
            sl->buf_in_tokens     = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_positions     = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_page_table    = [rt->device newBufferWithLength:(size_t)B * mc->max_blocks_per_seq * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_has_mask      = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_out_tokens    = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_sparse_counts  = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_lineage_rows   = [rt->device newBufferWithLength:(size_t)B * 8u * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_row_shared_blks= [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_sel_idx        = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->logits_row_map     = (int32_t *)calloc(B, sizeof(int32_t));
            sl->sel_src_rows       = (uint32_t *)calloc(B, sizeof(uint32_t));
            sl->pinned_seqs        = (kont_seq_t **)calloc(B, sizeof(kont_seq_t *));
            if (!sl->buf_in_tokens || !sl->buf_positions || !sl->buf_page_table ||
                !sl->buf_has_mask || !sl->buf_out_tokens || !sl->buf_sparse_counts ||
                !sl->buf_lineage_rows || !sl->buf_row_shared_blks || !sl->buf_sel_idx ||
                !sl->logits_row_map || !sl->sel_src_rows || !sl->pinned_seqs ||
                !ensure_slot_mask_capacity(rt->device, mc, sl, init_decode_cap)) {
                kont_metal_plugin_ctx_destroy(mc);
                return NULL;
            }
        }
        mc->last_logits_slot = -1;

        const uint32_t B_cap = (B + 63u) & ~63u;
        mc->buf_batch_cap = B_cap;
        mc->buf_X      = [rt->device newBufferWithLength:(size_t)B_cap * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB     = [rt->device newBufferWithLength:(size_t)B_cap * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB2    = [rt->device newBufferWithLength:(size_t)B_cap * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_Q      = [rt->device newBufferWithLength:(size_t)B_cap * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_K      = [rt->device newBufferWithLength:(size_t)B_cap * KV    * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_V      = [rt->device newBufferWithLength:(size_t)B_cap * KV    * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB     = [rt->device newBufferWithLength:(size_t)B_cap * F     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB2    = [rt->device newBufferWithLength:(size_t)B_cap * F     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_A_f16  = [rt->device newBufferWithLength:(size_t)B_cap * max_k * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        mc->buf_attn_split_O  = [rt->device newBufferWithLength:(size_t)B * 8u * H * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_attn_split_MS = [rt->device newBufferWithLength:(size_t)B * 8u * m->n_heads * 2u * sizeof(float) options:MTLResourceStorageModeShared];
        return mc;
    }
}

static void drain_all_inflight_slots(kont_metal_ctx_t *mc) {
    while (mc->retired_epoch < mc->submitted_epoch) {
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            if (mc->slots[s].in_flight && mc->slots[s].fence.ticket.submit_epoch == mc->retired_epoch + 1) {
                (void)kont_metal_plugin_await_ticket(mc, mc->slots[s].fence.ticket, NULL);
                break;
            }
        }
    }
}

void kont_metal_plugin_ctx_destroy(void *ctx) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc) return;
    @autoreleasepool {
        drain_all_inflight_slots(mc);
        if (mc->layers && mc->model) {
            for (uint32_t l = 0; l < mc->model->n_layers; ++l) {
                mc->layers[l].rms_att = nil; mc->layers[l].q_norm = nil; mc->layers[l].k_norm = nil;
                mc->layers[l].wq      = nil; mc->layers[l].wk     = nil; mc->layers[l].wv     = nil;
                mc->layers[l].bq      = nil; mc->layers[l].bk     = nil; mc->layers[l].bv     = nil;
                mc->layers[l].wo      = nil; mc->layers[l].rms_ffn = nil; mc->layers[l].w_gate = nil;
                mc->layers[l].w_up    = nil; mc->layers[l].w_down = nil;
            }
            free(mc->layers);
        }
        mc->tok_embed = nil; mc->rms_final = nil; mc->lm_head = nil; mc->dummy_bias = nil;
        mc->slab_buf = nil;
        for (uint32_t i = 0; i < mc->mps_cache_len; ++i) mc->mps_cache[i].mm = nil;
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            kont_metal_cmd_slot_t *sl = &mc->slots[s];
            sl->buf_in_tokens = nil; sl->buf_positions = nil; sl->buf_page_table = nil;
            sl->buf_has_mask = nil; sl->buf_mask_words = nil; sl->buf_out_tokens = nil;
            sl->buf_sparse_ids = nil; sl->buf_sparse_counts = nil;
            sl->buf_lineage_rows = nil; sl->buf_row_shared_blks = nil; sl->buf_sel_idx = nil;
            sl->buf_logits = nil;
            sl->cb = nil;
            sl->fence = nil;
            sl->pinned_plan = NULL;
            free(sl->logits_row_map); sl->logits_row_map = NULL;
            free(sl->sel_src_rows); sl->sel_src_rows = NULL;
            free(sl->pinned_seqs);
            sl->pinned_seqs = NULL;
        }
        mc->buf_X = nil; mc->buf_XB = nil; mc->buf_XB2 = nil;
        mc->buf_Q = nil; mc->buf_K = nil; mc->buf_V = nil;
        mc->buf_HB = nil; mc->buf_HB2 = nil; mc->buf_A_f16 = nil;
        mc->buf_attn_split_O = nil; mc->buf_attn_split_MS = nil;
        free(mc);
    }
}

int32_t kont_metal_plugin_zero_copy_arena(const void *ctx) {
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)ctx;
    return mc ? mc->zero_copy_arena : 0;
}

int32_t kont_metal_plugin_inflight_slots(void *ctx) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc) return 0;
    int32_t n = 0;
    os_unfair_lock_lock(&mc->owner_lock);
    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
        if (mc->slots[s].in_flight) ++n;
    }
    os_unfair_lock_unlock(&mc->owner_lock);
    return n;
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
                        kont_dtype_t w_dt,
                        uint32_t B, uint32_t N, uint32_t K,
                        int32_t deterministic_gemm) {
    if (w_dt == KONT_DTYPE_BF16 || w_dt == KONT_DTYPE_FP8_E4M3 ||
        w_dt == KONT_DTYPE_Q8_0 || w_dt == KONT_DTYPE_Q4_K_M || w_dt == KONT_DTYPE_Q6_K) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        kont_metal_encode_gemm_ext(rt, enc, bufA, bufW, bufC, w_dt, B, N, K);
        return;
    }
    if (w_dt == KONT_DTYPE_Q4_0) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u};
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        /* Phase H1/I1 Occupancy-Optimal 0-ULP Q4_0 Tile Dispatch (Lean Thms 42 & 47):
         * N<=512 (W_kv) keeps 8x32 up to B<=128 (2.43x faster at B=64); N<=2048 keeps 8x32 for B<=24. */
        if ((N <= 512u && B <= 128u) || (N <= 2048u && B <= 24u)) {
            [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else if (N <= 2048u) {
            if (B <= 32u) {
                [enc setComputePipelineState:rt->pso_gemm_q4_16x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else if (K >= 4096u) {
                [enc setComputePipelineState:rt->pso_gemm_q4_64x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else {
                [enc setComputePipelineState:rt->pso_gemm_q4_32x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            }
        } else if (B > 32u) {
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
        } else {
            [enc setComputePipelineState:rt->pso_gemm_q4_8x32];
            [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        }
        return;
    }

    if (w_dt == KONT_DTYPE_F16) {
        /* Cross-kernel 0-ULP FP16-weight x FP32-activation `simdgroup_float8x8`
         * tiled GEMM family: zero FP16 activation rounding, 64x weight reuse on
         * prefill, and bit-exact 0-ULP invariance across B=1..2048. */
        if (deterministic_gemm || B < 24u) {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
            host_gemm_params_t p = {B, N, K};
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:bufC offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            uint32_t B_pad = (B + 63u) & ~63u;
            const int is_logits_buf = (bufC == mc->slots[0].buf_logits || bufC == mc->slots[1].buf_logits);
            if ((N > 1024u || B >= 128u) &&
                (B >= 64u || (B >= 48u && !is_logits_buf && B_pad <= mc->buf_batch_cap)) &&
                (N & 63u) == 0u && (K & 31u) == 0u) {
                /* Single-wave 64-aligned dispatch eliminates 187 tail launches on B=2047/1023/127. */
                uint32_t B_full = ((B & 63u) >= 48u && !is_logits_buf && B_pad <= mc->buf_batch_cap)
                                  ? B_pad : (B & ~63u);
                host_gemm_params_t pf = {B_full, N, K};
                [enc setComputePipelineState:rt->pso_gemm_f16_64x64_dirA];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:bufW offset:0 atIndex:1];
                [enc setBuffer:bufC offset:0 atIndex:2];
                [enc setBytes:&pf length:sizeof(pf) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(N / 64u, B_full / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                uint32_t B_rem = (B > B_full) ? (B - B_full) : 0u;
                if (B_rem > 0u) {
                    host_gemm_params_t pr = {B_rem, N, K};
                    [enc setBuffer:bufA offset:(NSUInteger)((size_t)B_full * K * sizeof(float)) atIndex:0];
                    [enc setBuffer:bufW offset:0 atIndex:1];
                    [enc setBuffer:bufC offset:(NSUInteger)((size_t)B_full * N * sizeof(float)) atIndex:2];
                    [enc setBytes:&pr length:sizeof(pr) atIndex:3];
                    if (B_rem > 32u) {
                        [enc setComputePipelineState:rt->pso_gemm_f16_64x64];
                        [enc dispatchThreadgroups:MTLSizeMake(N / 64u, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    } else if (B_rem > 16u) {
                        [enc setComputePipelineState:rt->pso_gemm_f16_32x64];
                        [enc dispatchThreadgroups:MTLSizeMake(N / 64u, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else if (B_rem > 8u) {
                        [enc setComputePipelineState:rt->pso_gemm_f16_16x64];
                        [enc dispatchThreadgroups:MTLSizeMake(N / 64u, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else {
                        [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
                        [enc dispatchThreadgroups:MTLSizeMake(N / 32u, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    }
                }
            } else if (N <= 1024u && B <= 64u) {
                /* Phase H1 Occupancy-Optimal FP16 8x32 (2.0x-4.27x faster than 16x64/32x64 on N<=1024). */
                [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
                [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else if (B > 32u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_64x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (B > 24u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_32x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else {
                [enc setComputePipelineState:rt->pso_gemm_f16_8x32];
                [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            }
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
    [enc setComputePipelineState:kont_metal_active_pso_rmsnorm(rt)];
    host_rms_params_t p = {B, H, eps};
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufY offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static void encode_residual_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                                    id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                    id<MTLBuffer> bufX, id<MTLBuffer> bufAdd,
                                    id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                                    uint32_t B, uint32_t H, float eps) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:rt->pso_residual_add_rmsnorm_0ulp];
    host_rms_params_t p = {B, H, eps};
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufAdd offset:0 atIndex:1];
    [enc setBuffer:bufW offset:0 atIndex:2];
    [enc setBuffer:bufY offset:0 atIndex:3];
    [enc setBytes:&p length:sizeof(p) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static kont_exec_ticket_t submit_locked(kont_metal_ctx_t *mc, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                        int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !plan || !bc || bc->cur_batch == 0 || mc->submitted_epoch == UINT64_MAX) return invalid_ticket;
    const kont_model_t *m = mc->model;
    const uint32_t B  = bc->cur_batch;
    const uint32_t H  = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F  = m->ffn_dim;
    const uint32_t V  = m->vocab_size;
    if (B > mc->max_batch) return invalid_ticket;

    int32_t slot_id = -1;
    for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
        if (!mc->slots[s].in_flight) { slot_id = (int32_t)s; break; }
    }
    if (slot_id < 0) return invalid_ticket;

    kont_metal_cmd_slot_t *slot = &mc->slots[slot_id];

    @autoreleasepool {
        uint32_t sel_k = (compute_logits == 2) ? kont_metal_prepare_selective_rows(bc, slot, B) : 0u;
        const int eff_logits = (compute_logits == 2) ? (sel_k > 0u ? 2 : 0) : (compute_logits ? 1 : 0);
        const uint32_t logits_rows = (eff_logits == 2) ? sel_k : B;
        if (eff_logits) {
            if (!ensure_slot_mask_capacity(rt->device, mc, slot, logits_rows) ||
                !ensure_slot_logits_capacity(rt->device, mc, slot, logits_rows)) {
                return invalid_ticket;
            }
        }

        int32_t  *in_toks    = (int32_t  *)slot->buf_in_tokens.contents;
        uint32_t *positions  = (uint32_t *)slot->buf_positions.contents;
        int32_t  *page_table = (int32_t  *)slot->buf_page_table.contents;
        uint32_t *has_mask   = (uint32_t *)slot->buf_has_mask.contents;
        uint64_t *mask_words = (uint64_t *)slot->buf_mask_words.contents;

        const kont_exec_ticket_t ticket = {
            (int32_t)KONT_BACKEND_METAL, slot_id, mc->queue_instance, mc->submitted_epoch + 1, plan->plan_id
        };
        KontMetalFence *fence = [[KontMetalFence alloc] initWithTicket:ticket];
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        if (!fence || !cb) return invalid_ticket;

        /* Pass 1: validate all batch rows and ensure writable/COW-isolated blocks. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            int32_t tid = bc->in_tokens[b];
            uint32_t pos = bc->positions[b];
            if (!seq || seq->arena != mc->arena || tid < 0 || (uint32_t)tid >= V) return invalid_ticket;
            uint32_t blk_idx = pos / m->tokens_per_block;
            if (blk_idx >= mc->max_blocks_per_seq) return invalid_ticket;
            if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return invalid_ticket;
        }

        /* Pass 1b (Quint `invNoGpuUseAfterFree`): retain COW pins for every unique seq
         * referenced by this in-flight GPU command buffer until fence retirement. */
        slot->pinned_count = 0u;
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            int seen = 0;
            for (uint32_t k = 0; k < b; ++k) {
                if (bc->seqs[k] == seq) { seen = 1; break; }
            }
            if (!seen) {
                kont_seq_t *pin = kont_seq_fork(seq);
                if (!pin) {
                    for (uint32_t j = 0; j < slot->pinned_count; ++j) {
                        kont_seq_release_all(slot->pinned_seqs[j]);
                        slot->pinned_seqs[j] = NULL;
                    }
                    slot->pinned_count = 0u;
                    return invalid_ticket;
                }
                slot->pinned_seqs[slot->pinned_count++] = pin;
            }
        }

        const int use_sparse_lm = (eff_logits == 1 && compute_logits != 3) ? kont_metal_prepare_sparse_lm_head(mc, bc, slot, B, V) : 0;

        /* Pass 2: populate per-slot Metal input metadata, page tables, and vocab masks. */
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
            if (eff_logits == 1 && !use_sparse_lm && bs && bs->n_words >= mc->mask_n_words) {
                has_mask[b] = 1u;
                memcpy(mask_words + (size_t)b * mc->mask_n_words,
                       bs->words,
                       (size_t)mc->mask_n_words * sizeof(uint64_t));
            } else if (eff_logits == 1) {
                has_mask[b] = 0u;
            }
        }
        if (eff_logits == 2) {
            kont_metal_populate_selective_masks(mc, bc, slot, sel_k);
        }

        const uint32_t kv_mul_check = m->n_heads / m->n_kv_heads;
        kont_lineage_plan_t lineage_plan;
        memset(&lineage_plan, 0, sizeof(lineage_plan));
        const int use_lineage_gqa =
            (mc->weight_dtype != 0u && m->tokens_per_block == 16u &&
             kv_mul_check <= 8u && (m->head_dim == 128u || m->head_dim == 64u) &&
             (B >= 4u || (m->head_dim == 128u && B >= 3u)) &&
             kont_metal_build_lineage_plan(bc, m->tokens_per_block, m->head_dim,
                                           (uint32_t *)slot->buf_lineage_rows.contents,
                                           (uint32_t *)slot->buf_row_shared_blks.contents,
                                           &lineage_plan) &&
             ((m->head_dim == 128u && B >= 4u) || B >= 5u || lineage_plan.total_slabs_saved >= 128u));
        if (use_lineage_gqa) {
            uint64_t per_layer_kv_bytes = (uint64_t)m->tokens_per_block * 2ULL * (uint64_t)KV * sizeof(uint16_t);
            mc->lineage_gqa_batches += 1ULL;
            mc->lineage_shared_slabs_saved += lineage_plan.total_slabs_saved * (uint64_t)m->n_layers;
            mc->lineage_kv_bytes_saved += lineage_plan.total_slabs_saved * (uint64_t)m->n_layers * per_layer_kv_bytes;
        }

        id<MTLComputeCommandEncoder> active_enc = nil;

        {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            kont_metal_encode_embed(rt, enc, mc, slot->buf_in_tokens, B, H, V);
        }

        const int use_f16_kv = (mc->weight_dtype != 0u);
        const uint32_t block_stride_elems = mc->arena->bytes_per_block /
            (uint32_t)(use_f16_kv ? sizeof(uint16_t) : sizeof(float));
        const uint32_t bh_len = B * H;
        const uint32_t bf_len = B * F;

        if (m->n_layers > 0u) {
            encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->layers[0].rms_att, mc->buf_XB, B, H, m->rms_eps);
        }
        for (uint32_t l = 0; l < m->n_layers; ++l) {
            kont_metal_layer_t *ml = &mc->layers[l];

            if (deterministic_gemm && B <= 32u && ml->wq_dt == ml->wk_dt && ml->wk_dt == ml->wv_dt &&
                kont_metal_encode_fused_qkv(rt, ensure_enc(cb, &active_enc),
                                            mc->buf_XB, ml->wq, ml->wk, ml->wv,
                                            mc->buf_Q, mc->buf_K, mc->buf_V,
                                            ml->wq_dt, B, H, KV)) {
                /* P3b Single-Pass Fused QKV (Lean Theorem 32): 100% 0-ULP! */
            } else {
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wq, mc->buf_Q, ml->wq_dt, B, H,  H, deterministic_gemm);
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wk, mc->buf_K, ml->wk_dt, B, KV, H, deterministic_gemm);
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wv, mc->buf_V, ml->wv_dt, B, KV, H, deterministic_gemm);
            }

            if (m->has_qk_norm && ml->q_norm && ml->k_norm) {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                kont_metal_encode_head_rmsnorm(rt, enc, mc->buf_Q, ml->q_norm, B, m->n_heads, m->head_dim, m->rms_eps);
                kont_metal_encode_head_rmsnorm(rt, enc, mc->buf_K, ml->k_norm, B, m->n_kv_heads, m->head_dim, m->rms_eps);
            }

            {
                host_rope_params_t rp = {
                    B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                    l, m->tokens_per_block, block_stride_elems, mc->max_blocks_per_seq,
                    m->has_qkv_bias, m->rope_neox, m->rope_theta
                };
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:(use_f16_kv ? rt->pso_rope_scatter_f16 : rt->pso_rope_scatter)];
                [enc setBuffer:mc->buf_Q            offset:0 atIndex:0];
                [enc setBuffer:mc->buf_K            offset:0 atIndex:1];
                [enc setBuffer:mc->buf_V            offset:0 atIndex:2];
                [enc setBuffer:mc->slab_buf         offset:0 atIndex:3];
                [enc setBuffer:slot->buf_page_table offset:0 atIndex:4];
                [enc setBuffer:slot->buf_positions  offset:0 atIndex:5];
                [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                [enc setBuffer:ml->bq               offset:0 atIndex:7];
                [enc setBuffer:ml->bk               offset:0 atIndex:8];
                [enc setBuffer:ml->bv               offset:0 atIndex:9];
                [enc dispatchThreads:MTLSizeMake(H / 2u, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

                /* With no logits, the last layer's persistent output ends at its KV scatter. */
                if (!eff_logits && l + 1u == m->n_layers)
                    break;

                const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
                if (use_lineage_gqa) {
                    kont_metal_encode_lineage_gqa(rt, mc, slot, enc, &rp, &lineage_plan);
                } else if (use_f16_kv && m->tokens_per_block == 16u && kv_mul <= 8u &&
                    (m->head_dim == 128u || m->head_dim == 64u)) {
                    if (B <= 2u) {
                        [enc setComputePipelineState:(m->head_dim == 128u
                                                      ? rt->pso_flash_gqa_f16_s8_1row_d128
                                                      : rt->pso_flash_gqa_f16_s8_1row_d64)];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, B, 8)
                            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    } else {
                        [enc setComputePipelineState:(m->head_dim == 128u
                                                      ? rt->pso_flash_gqa_f16_s8_d128
                                                      : rt->pso_flash_gqa_f16_s8_d64)];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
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
                    [enc setComputePipelineState:(use_f16_kv ? rt->pso_paged_gqa_f16 : rt->pso_paged_gqa)];
                    [enc setBuffer:mc->buf_Q            offset:0 atIndex:0];
                    [enc setBuffer:mc->slab_buf         offset:0 atIndex:1];
                    [enc setBuffer:slot->buf_page_table offset:0 atIndex:2];
                    [enc setBuffer:slot->buf_positions  offset:0 atIndex:3];
                    [enc setBuffer:mc->buf_XB           offset:0 atIndex:4];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:5];
                    [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1)
                        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }
            }

            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wo, mc->buf_XB2, ml->wo_dt, B, H, H, deterministic_gemm);
            encode_residual_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->buf_XB2, ml->rms_ffn, mc->buf_XB, B, H, m->rms_eps);
            if (deterministic_gemm && ml->w_gate_dt == ml->w_up_dt &&
                kont_metal_encode_fused_gate_up_swiglu(rt, ensure_enc(cb, &active_enc),
                                                       mc->buf_XB, ml->w_gate, ml->w_up, mc->buf_HB,
                                                       ml->w_gate_dt, B, F, H)) {
                /* P3 0-ULP Fused Gate+Up+SwiGLU (Lean Theorem 27): bit-exact with unfused! */
            } else {
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_gate, mc->buf_HB,  ml->w_gate_dt, B, F, H, deterministic_gemm);
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_up,   mc->buf_HB2, ml->w_up_dt,   B, F, H, deterministic_gemm);
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_swiglu];
                [enc setBuffer:mc->buf_HB  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }

            encode_gemm(rt, mc, cb, &active_enc, mc->buf_HB, ml->w_down, mc->buf_XB2, ml->w_down_dt, B, H, F, deterministic_gemm);
            if (l + 1u < m->n_layers) {
                encode_residual_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->buf_XB2, mc->layers[l + 1u].rms_att, mc->buf_XB, B, H, m->rms_eps);
            } else if (eff_logits) {
                encode_residual_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->buf_XB2, mc->rms_final, mc->buf_XB, B, H, m->rms_eps);
            } else {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_residual_add];
                [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
                [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
        }

        if (eff_logits) {
            if (m->n_layers == 0u) {
                encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->rms_final, mc->buf_XB, B, H, m->rms_eps);
            }
            if (eff_logits == 2) {
                kont_metal_encode_gather_rows(rt, ensure_enc(cb, &active_enc),
                                              mc->buf_XB, mc->buf_XB2, slot->buf_sel_idx, sel_k, H);
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB2, mc->lm_head, slot->buf_logits, mc->lm_head_dt, sel_k, V, H, deterministic_gemm);
                host_argmax_params_t ap = {sel_k, V, mc->mask_n_words};
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_bitset_argmax];
                [enc setBuffer:slot->buf_logits     offset:0 atIndex:0];
                [enc setBuffer:slot->buf_mask_words offset:0 atIndex:1];
                [enc setBuffer:slot->buf_has_mask   offset:0 atIndex:2];
                [enc setBuffer:slot->buf_out_tokens offset:0 atIndex:3];
                [enc setBytes:&ap length:sizeof(ap) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(sel_k, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (use_sparse_lm) {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                host_sparse_lm_params_t sp = {
                    (mc->lm_head_dt == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(V, H) : 0ULL,
                    B, H, KONT_SPARSE_LM_MAX_CANDS, 0u
                };
                [enc setComputePipelineState:(mc->lm_head_dt == KONT_DTYPE_Q4_0
                                              ? rt->pso_lm_head_sparse_q4
                                              : rt->pso_lm_head_sparse_f16)];
                [enc setBuffer:mc->buf_XB              offset:0 atIndex:0];
                [enc setBuffer:mc->lm_head             offset:0 atIndex:1];
                [enc setBuffer:slot->buf_sparse_ids    offset:0 atIndex:2];
                [enc setBuffer:slot->buf_sparse_counts offset:0 atIndex:3];
                [enc setBuffer:slot->buf_out_tokens    offset:0 atIndex:4];
                [enc setBytes:&sp length:sizeof(sp) atIndex:5];
                [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else {
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, mc->lm_head, slot->buf_logits, mc->lm_head_dt, B, V, H, deterministic_gemm);

                host_argmax_params_t ap = {B, V, mc->mask_n_words};
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_bitset_argmax];
                [enc setBuffer:slot->buf_logits     offset:0 atIndex:0];
                [enc setBuffer:slot->buf_mask_words offset:0 atIndex:1];
                [enc setBuffer:slot->buf_has_mask   offset:0 atIndex:2];
                [enc setBuffer:slot->buf_out_tokens offset:0 atIndex:3];
                [enc setBytes:&ap length:sizeof(ap) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
        }
        flush_enc(&active_enc);

        kont_exec_plan_retain(plan);
        slot->pinned_plan = plan;
        slot->cb = cb;
        slot->fence = fence;
        mc->submitted_epoch = ticket.submit_epoch;
        slot->batch_len = (int32_t)B;
        slot->compute_logits = eff_logits;
        slot->in_flight = 1;
        [cb commit];
        return ticket;
    }
}

kont_exec_ticket_t kont_metal_plugin_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                                   int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc || !plan) return invalid_ticket;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_exec_ticket_t ticket = submit_locked(mc, plan, bc, deterministic_gemm, compute_logits);
    os_unfair_lock_unlock(&mc->owner_lock);
    return ticket;
}

int32_t kont_metal_plugin_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc || ticket.backend_id != (int32_t)KONT_BACKEND_METAL ||
        ticket.queue_instance != mc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_METAL_SLOTS) return 0;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_metal_cmd_slot_t *slot = &mc->slots[ticket.slot_id];
    if (!slot->in_flight || slot->retiring || ticket.submit_epoch != slot->fence.ticket.submit_epoch ||
        ticket.submit_epoch != mc->retired_epoch + 1) {
        os_unfair_lock_unlock(&mc->owner_lock);
        return 0;
    }
    slot->retiring = 1;
    id<MTLCommandBuffer> wait_cb = slot->cb;
    os_unfair_lock_unlock(&mc->owner_lock);

    @autoreleasepool {
        struct timespec tw0, tw1;
        clock_gettime(CLOCK_MONOTONIC, &tw0);
        [wait_cb waitUntilCompleted];
        clock_gettime(CLOCK_MONOTONIC, &tw1);
        double wait_ms = ((double)(tw1.tv_sec - tw0.tv_sec) * 1000.0) +
                         ((double)(tw1.tv_nsec - tw0.tv_nsec) * 1e-6);

        os_unfair_lock_lock(&mc->owner_lock);
        int32_t had_err = slot->cb.status == MTLCommandBufferStatusError;
        if (had_err) {
            fprintf(stderr, "kontinuum_metal: command buffer error: %s\n",
                    (slot->cb && slot->cb.error) ? [[slot->cb.error localizedDescription] UTF8String] : "unknown");
        } else {
            double gpu_start = (double)slot->cb.GPUStartTime;
            double gpu_end   = (double)slot->cb.GPUEndTime;
            if (gpu_end >= gpu_start && gpu_start > 0.0) {
                double active_ms = (gpu_end - gpu_start) * 1000.0;
                double union_add_ms = active_ms;
                double overlap_add_ms = 0.0;
                double gap_ms = 0.0;
                if (mc->gpu_cmd_count == 0ULL) {
                    mc->gpu_window_start_s = gpu_start;
                    mc->gpu_window_end_s   = gpu_end;
                    mc->gpu_merged_end_s   = gpu_end;
                } else {
                    if (gpu_start >= mc->gpu_merged_end_s) {
                        gap_ms = (gpu_start - mc->gpu_merged_end_s) * 1000.0;
                        mc->gpu_merged_end_s = gpu_end;
                    } else if (gpu_end > mc->gpu_merged_end_s) {
                        union_add_ms = (gpu_end - mc->gpu_merged_end_s) * 1000.0;
                        overlap_add_ms = active_ms - union_add_ms;
                        mc->gpu_merged_end_s = gpu_end;
                    } else {
                        union_add_ms = 0.0;
                        overlap_add_ms = active_ms;
                    }
                    if (gpu_start < mc->gpu_window_start_s) mc->gpu_window_start_s = gpu_start;
                    if (gpu_end > mc->gpu_window_end_s) mc->gpu_window_end_s = gpu_end;
                }
                mc->gpu_cmd_count += 1ULL;
                mc->gpu_active_ms_total += active_ms;
                mc->gpu_union_active_ms_total += union_add_ms;
                mc->gpu_overlap_ms_total += overlap_add_ms;
                mc->gpu_gap_ms_total += gap_ms;
                mc->host_wait_ms_total += wait_ms;
                mc->last_gpu_active_ms = active_ms;
                mc->last_gpu_gap_ms = gap_ms;
                mc->last_host_wait_ms = wait_ms;
                mc->prev_gpu_end_s = gpu_end;
            }
        }
        int32_t ran = had_err ? 0 : slot->batch_len;
        kont_metal_unpack_selective_results(mc, slot, ticket.slot_id, bc, ran);
        /* Deferred COW KV slab & refcounted plan reclamation (Lean Thm 8 & 16). */
        for (uint32_t j = 0u; j < slot->pinned_count; ++j) {
            if (slot->pinned_seqs[j]) {
                kont_seq_release_all(slot->pinned_seqs[j]);
                slot->pinned_seqs[j] = NULL;
            }
        }
        slot->pinned_count = 0u;
        kont_exec_plan_t *rel_plan = slot->pinned_plan;
        slot->pinned_plan = NULL;
        slot->cb = nil;
        mc->retired_epoch = ticket.submit_epoch;
        slot->fence = nil;
        slot->retiring = 0;
        slot->in_flight = 0;
        os_unfair_lock_unlock(&mc->owner_lock);
        if (rel_plan) kont_exec_plan_release(rel_plan);
        return ran;
    }
}

uint64_t kont_metal_plugin_logits_fnv64(const void *ctx, uint32_t batch_idx) {
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)ctx;
    if (!mc || !mc->model || mc->last_logits_slot < 0 || (uint32_t)mc->last_logits_slot >= KONT_METAL_SLOTS) return 0ULL;
    const kont_metal_cmd_slot_t *sl = &mc->slots[mc->last_logits_slot];
    if (!sl->buf_logits) return 0ULL;
    uint32_t row = batch_idx;
    if (sl->logits_batch > 0u) {
        if (batch_idx >= sl->logits_batch || !sl->logits_row_map || sl->logits_row_map[batch_idx] < 0) return 0ULL;
        row = (uint32_t)sl->logits_row_map[batch_idx];
    }
    if (row >= sl->logits_cap) return 0ULL;
    const uint32_t V = mc->model->vocab_size;
    const uint32_t *words = (const uint32_t *)sl->buf_logits.contents + (size_t)row * V;
    uint64_t h = 14695981039346656037ULL;
    for (uint32_t i = 0; i < V; ++i) {
        h ^= (uint64_t)words[i];
        h *= 1099511628211ULL;
    }
    return h;
}

int32_t kont_metal_plugin_logits_equal(const void *ctx, uint32_t idx_a, uint32_t idx_b) {
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)ctx;
    if (!mc || !mc->model || mc->last_logits_slot < 0 || (uint32_t)mc->last_logits_slot >= KONT_METAL_SLOTS) return 0;
    const kont_metal_cmd_slot_t *sl = &mc->slots[mc->last_logits_slot];
    if (!sl->buf_logits) return 0;
    uint32_t ra = idx_a, rb = idx_b;
    if (sl->logits_batch > 0u) {
        if (idx_a >= sl->logits_batch || idx_b >= sl->logits_batch ||
            !sl->logits_row_map || sl->logits_row_map[idx_a] < 0 || sl->logits_row_map[idx_b] < 0) return 0;
        ra = (uint32_t)sl->logits_row_map[idx_a];
        rb = (uint32_t)sl->logits_row_map[idx_b];
    }
    if (ra >= sl->logits_cap || rb >= sl->logits_cap) return 0;
    const uint32_t V = mc->model->vocab_size;
    const float *base = (const float *)sl->buf_logits.contents;
    return (memcmp(base + (size_t)ra * V, base + (size_t)rb * V, (size_t)V * sizeof(float)) == 0) ? 1 : 0;
}

int32_t kont_metal_plugin_gpu_timeline_stats(const void *ctx, kont_gpu_timeline_stats_t *out) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc || !out) return 0;
    os_unfair_lock_lock(&mc->owner_lock);
    out->cmd_count                 = mc->gpu_cmd_count;
    out->gpu_active_ms_total       = mc->gpu_active_ms_total;
    out->gpu_union_active_ms_total = mc->gpu_union_active_ms_total;
    out->gpu_overlap_ms_total      = mc->gpu_overlap_ms_total;
    out->gpu_window_ms_total       = (mc->gpu_cmd_count > 0ULL && mc->gpu_window_end_s >= mc->gpu_window_start_s)
                                       ? (mc->gpu_window_end_s - mc->gpu_window_start_s) * 1000.0
                                       : 0.0;
    out->gpu_gap_ms_total          = mc->gpu_gap_ms_total;
    out->host_wait_ms_total        = mc->host_wait_ms_total;
    out->last_gpu_active_ms        = mc->last_gpu_active_ms;
    out->last_gpu_gap_ms           = mc->last_gpu_gap_ms;
    out->last_host_wait_ms         = mc->last_host_wait_ms;
    out->lineage_gqa_batches       = mc->lineage_gqa_batches;
    out->lineage_shared_slabs_saved= mc->lineage_shared_slabs_saved;
    out->lineage_kv_bytes_saved    = mc->lineage_kv_bytes_saved;
    os_unfair_lock_unlock(&mc->owner_lock);
    return 1;
}

void kont_metal_plugin_gpu_timeline_reset(void *ctx) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc) return;
    os_unfair_lock_lock(&mc->owner_lock);
    mc->gpu_cmd_count             = 0ULL;
    mc->gpu_active_ms_total       = 0.0;
    mc->gpu_union_active_ms_total = 0.0;
    mc->gpu_overlap_ms_total      = 0.0;
    mc->gpu_window_start_s        = 0.0;
    mc->gpu_window_end_s          = 0.0;
    mc->gpu_merged_end_s          = 0.0;
    mc->gpu_gap_ms_total          = 0.0;
    mc->host_wait_ms_total        = 0.0;
    mc->prev_gpu_end_s            = 0.0;
    mc->last_gpu_active_ms        = 0.0;
    mc->last_gpu_gap_ms           = 0.0;
    mc->last_host_wait_ms         = 0.0;
    mc->lineage_gqa_batches       = 0ULL;
    mc->lineage_shared_slabs_saved= 0ULL;
    mc->lineage_kv_bytes_saved    = 0ULL;
    os_unfair_lock_unlock(&mc->owner_lock);
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
