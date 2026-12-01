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

#include "kontinuum_metal_helpers.h"

#include <stdio.h>
#include <stdlib.h>
#include <stdatomic.h>

static const kont_metal_ticket_t invalid_ticket = { .slot_id = -1 };
static _Atomic uint64_t last_queue_instance;

static uint64_t allocate_queue_instance(void) {
    uint64_t last = atomic_load_explicit(&last_queue_instance, memory_order_relaxed);
    while (last != UINT64_MAX) {
        if (atomic_compare_exchange_weak_explicit(&last_queue_instance, &last, last + 1,
                memory_order_relaxed, memory_order_relaxed)) return last + 1;
    }
    return 0;
}

@implementation KontMetalFence
- (instancetype)initWithTicket:(kont_metal_ticket_t)ticket {
    if ((self = [super init])) {
        _ticket = ticket;
        _done = dispatch_semaphore_create(0);
        if (!_done) return nil;
    }
    return self;
}
@end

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
        /* This Qwen/M2 Pro geometry defaults to the verified reduction order.
         * Set KONTINUUM_MMA_PREFILL=1 to benchmark the alternate MMA reduction. */
        const char *mma = getenv("KONTINUUM_MMA_PREFILL");
        mc->strict_qwen_f16 = (!mma || strcmp(mma, "1") != 0) &&
            m->weight_dtype == 1u && m->n_layers == 24u &&
            m->hidden_dim == 896u && m->ffn_dim == 4864u && m->vocab_size == 151936u &&
            m->n_heads == 14u && m->n_kv_heads == 2u && m->tokens_per_block == 16u &&
            strcmp(rt->dev_name, "Apple M2 Pro") == 0;
        if (mc->strict_qwen_f16 && (!rt->pso_flash_strict_d64 || !rt->pso_flash_strict_1row_d64 ||
                                    !rt->pso_flash_strict_merge)) {
            free(mc);
            return NULL;
        }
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
        mc->pso_bitset_sample = compile_sample_pso(rt->device);
        if (!mc->pso_bitset_sample) { kont_metal_ctx_destroy(mc); return NULL; }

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
        const uint32_t init_decode_cap = (B < 64u) ? B : 64u;
        const uint32_t max_k = (F > H) ? F : H;

        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            kont_metal_cmd_slot_t *sl = &mc->slots[s];
            sl->buf_in_tokens     = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_positions     = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_page_table    = [rt->device newBufferWithLength:(size_t)B * mc->max_blocks_per_seq * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_has_mask      = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_out_tokens    = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_out_logprobs  = [rt->device newBufferWithLength:(size_t)B * sizeof(float) options:MTLResourceStorageModeShared];
            sl->buf_sample_rows   = [rt->device newBufferWithLength:(size_t)B * sizeof(host_sample_row_t) options:MTLResourceStorageModeShared];
            sl->buf_sparse_counts = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->pinned_seqs       = (kont_seq_t **)calloc(B, sizeof(kont_seq_t *));
            if (!sl->buf_in_tokens || !sl->buf_positions || !sl->buf_page_table ||
                !sl->buf_has_mask || !sl->buf_out_tokens || !sl->buf_out_logprobs ||
                !sl->buf_sample_rows || !sl->buf_sparse_counts ||
                !sl->pinned_seqs ||
                !ensure_slot_mask_capacity(rt->device, mc, sl, init_decode_cap)) {
                kont_metal_ctx_destroy(mc);
                return NULL;
            }
        }

        mc->buf_X      = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB     = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB2    = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_Q      = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_K      = [rt->device newBufferWithLength:(size_t)B * KV    * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_V      = [rt->device newBufferWithLength:(size_t)B * KV    * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB     = [rt->device newBufferWithLength:(size_t)B * F     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB2    = [rt->device newBufferWithLength:(size_t)B * F     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_A_f16  = [rt->device newBufferWithLength:(size_t)B * max_k * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        const uint32_t flash_splits = mc->strict_qwen_f16 ? KONT_FLASH_STRICT_SPLITS : KONT_FLASH_FAST_SPLITS;
        mc->buf_attn_split_O    = [rt->device newBufferWithLength:(size_t)B * flash_splits * H * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_attn_split_MS   = [rt->device newBufferWithLength:(size_t)B * flash_splits * m->n_heads * 2u * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_splitk_partials = [rt->device newBufferWithLength:(size_t)KONT_Q4_MAX_SPLITK * B * H * sizeof(float) options:MTLResourceStorageModeShared];
        if (!mc->buf_attn_split_O || !mc->buf_attn_split_MS || !mc->buf_splitk_partials ||
            !ensure_logits_capacity(rt->device, mc, init_decode_cap)) {
            kont_metal_ctx_destroy(mc);
            return NULL;
        }
        return mc;
    }
}

static void drain_all_inflight_slots(kont_metal_ctx_t *mc) {
    while (mc->retired_epoch < mc->submitted_epoch) {
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            if (mc->slots[s].in_flight && mc->slots[s].fence.ticket.submit_epoch == mc->retired_epoch + 1) {
                (void)kont_metal_batch_await_ticket(mc, mc->slots[s].fence.ticket, NULL);
                break;
            }
        }
    }
}

void kont_metal_ctx_destroy(kont_metal_ctx_t *mc) {
    if (!mc) return;
    @autoreleasepool {
        drain_all_inflight_slots(mc);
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
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            kont_metal_cmd_slot_t *sl = &mc->slots[s];
            sl->buf_in_tokens = nil; sl->buf_positions = nil; sl->buf_page_table = nil;
            sl->buf_has_mask = nil; sl->buf_mask_words = nil; sl->buf_out_tokens = nil;
            sl->buf_out_logprobs = nil; sl->buf_sample_rows = nil;
            sl->buf_sparse_ids = nil; sl->buf_sparse_counts = nil;
            sl->cb = nil;
            sl->fence = nil;
            free(sl->pinned_seqs);
            sl->pinned_seqs = NULL;
        }
        mc->buf_X = nil; mc->buf_XB = nil; mc->buf_XB2 = nil;
        mc->buf_Q = nil; mc->buf_K = nil; mc->buf_V = nil;
        mc->buf_HB = nil; mc->buf_HB2 = nil; mc->buf_A_f16 = nil;
        mc->buf_attn_split_O = nil; mc->buf_attn_split_MS = nil;
        mc->buf_splitk_partials = nil; mc->buf_logits = nil;
        mc->pso_bitset_sample = nil;
        free(mc);
    }
}

/* Scale-free Static-Shape Split-K policy: depends ONLY on static shape (N, K),
 * never on dynamic batch size B -> preserves bit-exact 0-ULP invariance across
 * B=1..512 while saturating GPU cores on narrow/square decode matrices:
 *  - K >= 4*N (w_down, wk/wv): 8-way Split-K (when nb >= 16, else 4-way)
 *  - K >= N   (wq, wo):        2-way Split-K (when nb >= 16) -> 1.51x-1.74x decode,
 *                              1.05x prefill with zero regression. */
static inline uint32_t kont_q4_splitk_count(uint32_t N, uint32_t K, uint32_t max_splitk_n) {
    uint32_t nb = K >> 5u;
    if (N == 0u || N > max_splitk_n || nb < 8u) return 1u;
    if ((uint64_t)K >= 4ULL * (uint64_t)N) return (nb >= 16u) ? KONT_Q4_MAX_SPLITK : 4u;
    if ((uint64_t)K >= (uint64_t)N && nb >= 16u) return 2u;
    return 1u;
}

static inline void encode_f32_to_f16(kont_metal_runtime_t *rt,
                                     id<MTLCommandBuffer> cb,
                                     id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                     id<MTLBuffer> src, id<MTLBuffer> dst, uint32_t len) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:rt->pso_f32_to_f16];
    [enc setBuffer:src offset:0 atIndex:0];
    [enc setBuffer:dst offset:0 atIndex:1];
    [enc setBytes:&len length:sizeof(len) atIndex:2];
    [enc dispatchThreads:MTLSizeMake(len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static void encode_gemm_ex(kont_metal_runtime_t *rt,
                           kont_metal_ctx_t *mc,
                           id<MTLCommandBuffer> cb,
                           id<MTLComputeCommandEncoder> __strong *enc_ptr,
                           id<MTLBuffer> bufA,
                           id<MTLBuffer> bufW,
                           id<MTLBuffer> bufC,
                           uint32_t B, uint32_t N, uint32_t K,
                           int32_t deterministic_gemm, bool prefill,
                           bool reuse_prefilled_f16a,
                           id<MTLBuffer> bufA_f16_override,
                           bool defer_splitk) {
    if (mc->weight_dtype == 2u) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        const uint32_t splits = kont_q4_splitk_count(N, K, mc->model->hidden_dim);
        id<MTLBuffer> dst = (splits > 1u) ? mc->buf_splitk_partials : bufC;
        id<MTLBuffer> af16 = bufA_f16_override ? bufA_f16_override : mc->buf_A_f16;
        host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(N, K), B, N, K, splits};
        if (B > 32u) {
            if (!reuse_prefilled_f16a && !bufA_f16_override) {
                encode_f32_to_f16(rt, cb, enc_ptr, bufA, af16, B * K);
            }
            [enc setComputePipelineState:rt->pso_gemm_q4_4sg_64x64_bk64_f16a];
            [enc setBuffer:af16 offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:dst  offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, splits)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        } else if (B == 1u && rt->seqfma_0ulp_verified) {
            /* Phase 12 Zero-TG Zero-Barrier Sequential-FMA 0-ULP Q4_0 GEMV (MaxThr=1024):
             * executes exact sequential IEEE-754 FMA matching Apple Silicon simdgroup_half8x8
             * MMA bit-for-bit (runtime-verified at init) at 101-165 GB/s (1.56x-2.24x decode). */
            if (!reuse_prefilled_f16a && !bufA_f16_override) {
                encode_f32_to_f16(rt, cb, enc_ptr, bufA, af16, B * K);
            }
            uint32_t tg_x = (64u / splits > 0u) ? (64u / splits) : 1u;
            if (tg_x > N) tg_x = N;
            [enc setComputePipelineState:rt->pso_gemv_q4_seqfma_b1_f16a];
            [enc setBuffer:af16 offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:dst  offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreads:MTLSizeMake(N, splits, 1)
                threadsPerThreadgroup:MTLSizeMake(tg_x, splits, 1)];
        } else if (B <= 8u) {
            /* Phase 11 compact-TG (1.5 KB) software-pipelined 1-SG 8x16 Q4_0 MMA
             * with pre-converted FP16 activation + static Split-K (0-ULP bit-exact). */
            if (!reuse_prefilled_f16a && !bufA_f16_override) {
                encode_f32_to_f16(rt, cb, enc_ptr, bufA, af16, B * K);
            }
            [enc setComputePipelineState:rt->pso_gemm_q4_1sg_8x16_f16a];
            [enc setBuffer:af16 offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:dst  offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, (B + 7u) / 8u, splits)
                threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
        } else {
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:dst  offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            if (B > 16u) {
                [enc setComputePipelineState:rt->pso_gemm_q4_32x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, splits)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else {
                [enc setComputePipelineState:rt->pso_gemm_q4_16x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, splits)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            }
        }
        if (splits > 1u && !defer_splitk) {
            uint32_t bn = B * N;
            [enc setComputePipelineState:rt->pso_splitk_reduce];
            [enc setBuffer:mc->buf_splitk_partials offset:0 atIndex:0];
            [enc setBuffer:bufC                    offset:0 atIndex:1];
            [enc setBytes:&p length:sizeof(p) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bn, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        return;
    }

    if (mc->weight_dtype == 1u) {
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
            if (mc->strict_qwen_f16) {
                /* Preserve the published GEMV reduction for decode and small chunks. */
                if (prefill && B >= 64u && B <= 8192u && K % 8u == 0 && N % 32u == 0 &&
                    rt->pso_gemm_f16_strict_tile.threadExecutionWidth == 32u &&
                    rt->pso_gemm_f16_strict_tile.maxTotalThreadsPerThreadgroup >= 128u) {
                    [enc setComputePipelineState:rt->pso_gemm_f16_strict_tile];
                    [enc dispatchThreadgroups:MTLSizeMake(N / 32u, (B + 1u) / 2u, 1)
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else {
                    [enc setComputePipelineState:rt->pso_gemv_f16_0ulp];
                    [enc dispatchThreadgroups:MTLSizeMake((N + 3u) / 4u, B, 1)
                        threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
                }
                return;
            }
            if (B >= 64u && (N & 63u) == 0u && (K & 31u) == 0u) {
                uint32_t B_full = B & ~63u;
                host_gemm_params_t pf = {B_full, N, K};
                [enc setComputePipelineState:rt->pso_gemm_f16_64x64_dirA];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:bufW offset:0 atIndex:1];
                [enc setBuffer:bufC offset:0 atIndex:2];
                [enc setBytes:&pf length:sizeof(pf) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(N / 64u, B_full / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                uint32_t B_rem = B - B_full;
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
            } else if (B > 32u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_64x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            } else if (B > 16u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_32x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            } else if (B > 8u) {
                [enc setComputePipelineState:rt->pso_gemm_f16_16x64];
                [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1)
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

static inline void encode_gemm(kont_metal_runtime_t *rt,
                               kont_metal_ctx_t *mc,
                               id<MTLCommandBuffer> cb,
                               id<MTLComputeCommandEncoder> __strong *enc_ptr,
                               id<MTLBuffer> bufA,
                               id<MTLBuffer> bufW,
                               id<MTLBuffer> bufC,
                               uint32_t B, uint32_t N, uint32_t K,
                               int32_t deterministic_gemm, bool prefill,
                               bool reuse_prefilled_f16a) {
    encode_gemm_ex(rt, mc, cb, enc_ptr, bufA, bufW, bufC, B, N, K,
                   deterministic_gemm, prefill, reuse_prefilled_f16a, nil, false);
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

static void encode_rmsnorm_f16a(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                                id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                id<MTLBuffer> bufX, id<MTLBuffer> bufW, id<MTLBuffer> bufYf16,
                                uint32_t B, uint32_t H, float eps) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:rt->pso_rmsnorm_f16a_0ulp];
    host_rms_params_t p = {B, H, eps};
    [enc setBuffer:bufX    offset:0 atIndex:0];
    [enc setBuffer:bufW    offset:0 atIndex:1];
    [enc setBuffer:bufYf16 offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static void encode_splitk_res_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                                      id<MTLComputeCommandEncoder> __strong *enc_ptr,
                                      id<MTLBuffer> bufX, id<MTLBuffer> bufPartials,
                                      id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                                      uint32_t B, uint32_t H, uint32_t splits, float eps,
                                      bool out_f16) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:(out_f16 ? rt->pso_splitk_res_rmsnorm_f16a_0ulp
                                          : rt->pso_splitk_res_rmsnorm_f32_0ulp)];
    host_split_rms_params_t p = {B, H, splits, eps};
    [enc setBuffer:bufX        offset:0 atIndex:0];
    [enc setBuffer:bufPartials offset:0 atIndex:1];
    [enc setBuffer:bufW        offset:0 atIndex:2];
    [enc setBuffer:bufY        offset:0 atIndex:3];
    [enc setBytes:&p length:sizeof(p) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static int try_prepare_sparse_lm_head(const kont_metal_ctx_t *mc,
                                      const kont_batch_ctx_t *bc,
                                      kont_metal_cmd_slot_t *slot,
                                      uint32_t B, uint32_t V) {
    if (mc->weight_dtype == 0u || B == 0u) return 0;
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

static kont_metal_ticket_t submit_locked(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc,
                                      int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !bc || bc->cur_batch == 0 || mc->submitted_epoch == UINT64_MAX) return invalid_ticket;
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
        if (compute_logits) {
            if (!ensure_slot_mask_capacity(rt->device, mc, slot, B) ||
                !ensure_logits_capacity(rt->device, mc, B)) {
                return invalid_ticket;
            }
        }

        int32_t  *in_toks    = (int32_t  *)slot->buf_in_tokens.contents;
        uint32_t *positions  = (uint32_t *)slot->buf_positions.contents;
        int32_t  *page_table = (int32_t  *)slot->buf_page_table.contents;
        uint32_t *has_mask   = (uint32_t *)slot->buf_has_mask.contents;
        uint64_t *mask_words = (uint64_t *)slot->buf_mask_words.contents;

        const kont_metal_ticket_t ticket = { mc->queue_instance, slot_id, mc->submitted_epoch + 1 };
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

        int any_stochastic = 0;
        for (uint32_t b = 0; b < B; ++b) {
            if (bc->temperatures && bc->temperatures[b] > 0.0f) {
                any_stochastic = 1;
                break;
            }
        }
        const int use_sparse_lm = (compute_logits && !any_stochastic)
                                  ? try_prepare_sparse_lm_head(mc, bc, slot, B, V)
                                  : 0;

        host_sample_row_t *sample_rows = (host_sample_row_t *)slot->buf_sample_rows.contents;

        /* Pass 2: populate per-slot Metal input metadata, page tables, sampling params, and vocab masks. */
        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            uint32_t pos = bc->positions[b];
            uint32_t blk_idx = pos / m->tokens_per_block;
            in_toks[b]   = bc->in_tokens[b];
            positions[b] = pos;
            sample_rows[b].temperature = bc->temperatures ? bc->temperatures[b] : 0.0f;
            sample_rows[b].top_p       = bc->top_ps ? bc->top_ps[b] : 1.0f;
            sample_rows[b].top_k       = bc->top_ks ? bc->top_ks[b] : 0u;
            sample_rows[b].pos         = pos;
            sample_rows[b].seed        = bc->seeds ? bc->seeds[b] : 0ULL;
            memcpy(page_table + (size_t)b * mc->max_blocks_per_seq,
                   seq->block_ids,
                   (size_t)(blk_idx + 1u) * sizeof(int32_t));
            const kont_bitset_t *bs = bc->masks[b];
            if (compute_logits && !use_sparse_lm && bs && bs->n_words >= mc->mask_n_words) {
                has_mask[b] = 1u;
                memcpy(mask_words + (size_t)b * mc->mask_n_words,
                       bs->words,
                       (size_t)mc->mask_n_words * sizeof(uint64_t));
            } else {
                has_mask[b] = 0u;
            }
        }

        id<MTLComputeCommandEncoder> active_enc = nil;

        {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            [enc setBuffer:mc->tok_embed       offset:0 atIndex:0];
            [enc setBuffer:slot->buf_in_tokens offset:0 atIndex:1];
            [enc setBuffer:mc->buf_X           offset:0 atIndex:2];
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
        bool uniform_pt = (B >= 3u);
        for (uint32_t b = 1u; uniform_pt && b < B; ++b) {
            if (bc->seqs[b] != bc->seqs[0] || bc->positions[b] < bc->positions[b - 1u]) {
                uniform_pt = false;
            }
        }

        const bool use_f16a_q4 = (mc->weight_dtype == 2u && (B <= 8u || B > 32u));
        bool final_rms_done = false;
        if (use_f16a_q4 && m->n_layers > 0u) {
            /* Layer 0 pre-norm writes clamped FP16 directly to buf_A_f16; subsequent
             * layers receive pre-populated buf_A_f16 from the previous layer's fused
             * `w_down` Split-K + residual + RMSNorm epilogue. */
            encode_rmsnorm_f16a(rt, cb, &active_enc, mc->buf_X, mc->layers[0].rms_att, mc->buf_A_f16, B, H, m->rms_eps);
        }

        for (uint32_t l = 0; l < m->n_layers; ++l) {
            kont_metal_layer_t *ml = &mc->layers[l];

            if (!use_f16a_q4) {
                encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_att, mc->buf_XB, B, H, m->rms_eps);
            }
            /* Only K/V survive the last layer of a headless prefill. */
            const bool kv_only = mc->strict_qwen_f16 && deterministic_gemm && !compute_logits &&
                                 use_kv_only_tail(B) && l + 1u == m->n_layers;
            if (!kv_only)
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wq, mc->buf_Q, B, H,  H, deterministic_gemm, !compute_logits, use_f16a_q4);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wk, mc->buf_K, B, KV, H, deterministic_gemm, !compute_logits, use_f16a_q4);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wv, mc->buf_V, B, KV, H, deterministic_gemm, !compute_logits, use_f16a_q4);

            bool attn_out_in_f16a = false;
            {
                host_rope_params_t rp = {
                    B, H, KV, kv_only ? 0u : m->n_heads, m->n_kv_heads, m->head_dim,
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
                [enc dispatchThreads:MTLSizeMake((kv_only ? KV : H) / 2u, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

                /* With no logits, the last layer's persistent output ends at its KV scatter. */
                if (!compute_logits && l + 1u == m->n_layers)
                    break;

                const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
                const uint32_t flash_splits = mc->strict_qwen_f16 ? KONT_FLASH_STRICT_SPLITS : KONT_FLASH_FAST_SPLITS;
                if (use_f16_kv && m->tokens_per_block == 16u && kv_mul <= 8u &&
                    (m->head_dim == 128u || m->head_dim == 64u)) {
                    const bool use_h16_fast_d64  = (!mc->strict_qwen_f16 && m->head_dim == 64u);
                    const bool use_h16_fast_d128 = (!mc->strict_qwen_f16 && m->head_dim == 128u);
                    if (B <= 2u) {
                        [enc setComputePipelineState:(use_h16_fast_d128
                                                      ? rt->pso_flash_gqa_h16_s32_1row_d128
                                                      : (m->head_dim == 128u
                                                         ? rt->pso_flash_gqa_f16_s32_1row_d128
                                                         : (mc->strict_qwen_f16
                                                            ? rt->pso_flash_strict_1row_d64
                                                            : rt->pso_flash_gqa_h16_s32_1row_d64)))];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, B, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    } else if (use_h16_fast_d128 && !uniform_pt && B > 4u) {
                        /* Phase 12 8-SG COW D=128 FlashGQA for B>4 multi-peer decode:
                         * loads shared COW KV cache ONCE across up to 8 peers (1.19x-1.37x). */
                        [enc setComputePipelineState:rt->pso_flash_gqa_h16_s32_cow8_d128];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, (B + 7u) / 8u, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    } else if (use_h16_fast_d128) {
                        /* Phase 8 4-SG overlaid-sP/sPh D=128 FlashGQA (10.88 KB TG, 1.27x prefill, 1.37x B=4 decode). */
                        [enc setComputePipelineState:(uniform_pt
                                                      ? rt->pso_flash_gqa_h16_s32_uni4_d128
                                                      : rt->pso_flash_gqa_h16_s32_cow4_d128)];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, (B + 3u) / 4u, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else {
                        [enc setComputePipelineState:(m->head_dim == 128u
                                                      ? rt->pso_flash_gqa_f16_s32_d128
                                                      : (mc->strict_qwen_f16
                                                         ? rt->pso_flash_strict_d64
                                                         : (uniform_pt
                                                            ? rt->pso_flash_gqa_h16_s32_2slab_d64
                                                            : rt->pso_flash_gqa_h16_s32_cow8_d64)))];
                        [enc setBuffer:mc->buf_Q             offset:0 atIndex:0];
                        [enc setBuffer:mc->slab_buf          offset:0 atIndex:1];
                        [enc setBuffer:slot->buf_page_table  offset:0 atIndex:2];
                        [enc setBuffer:slot->buf_positions   offset:0 atIndex:3];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:4];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:5];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                        [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, (B + 7u) / 8u, flash_splits)
                            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    }

                    attn_out_in_f16a = (use_f16a_q4 && (use_h16_fast_d64 || use_h16_fast_d128));
                    if (attn_out_in_f16a) {
                        [enc setComputePipelineState:(use_h16_fast_d64
                                                      ? rt->pso_flash_gqa_h16_s32_merge_f16a_d64
                                                      : rt->pso_flash_gqa_h16_s32_merge_f16a_d128)];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
                        [enc setBuffer:mc->buf_A_f16         offset:0 atIndex:2];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                    } else {
                        [enc setComputePipelineState:(mc->strict_qwen_f16
                                                      ? rt->pso_flash_strict_merge
                                                      : (use_h16_fast_d64
                                                         ? rt->pso_flash_gqa_h16_s32_merge_d64
                                                         : (use_h16_fast_d128
                                                            ? rt->pso_flash_gqa_h16_s32_merge_d128
                                                            : rt->pso_flash_gqa_f16_s32_merge)))];
                        [enc setBuffer:mc->buf_attn_split_O  offset:0 atIndex:0];
                        [enc setBuffer:mc->buf_attn_split_MS offset:0 atIndex:1];
                        [enc setBuffer:mc->buf_XB            offset:0 atIndex:2];
                        [enc setBytes:&rp length:sizeof(rp) atIndex:3];
                    }
                    [enc dispatchThreadgroups:MTLSizeMake(use_h16_fast_d64 ? ((m->n_heads + 1u) / 2u) : m->n_heads, B, 1)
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

            if (use_f16a_q4) {
                const uint32_t wo_splits = kont_q4_splitk_count(H, H, H);
                encode_gemm_ex(rt, mc, cb, &active_enc, mc->buf_XB, ml->wo, mc->buf_XB2,
                               B, H, H, deterministic_gemm, !compute_logits, attn_out_in_f16a, nil, true);
                /* 4-in-1 fused wo Split-K reduce + residual add + FFN RMSNorm -> buf_A_f16. */
                encode_splitk_res_rmsnorm(rt, cb, &active_enc, mc->buf_X,
                                          (wo_splits > 1u ? mc->buf_splitk_partials : mc->buf_XB2),
                                          ml->rms_ffn, mc->buf_A_f16, B, H, wo_splits, m->rms_eps, true);

                /* Phase 12 direct-FP16IO fused gate+up+SwiGLU: reads buf_A_f16, writes clamped
                 * FP16 SwiGLU directly into buf_HB (consumed directly by w_down, zero f32_to_f16). */
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                host_q4_gemm_params_t qp = {(uint64_t)kont_q4_qs_bytes(F, H), B, F, H, 1u};
                if (B == 1u && rt->seqfma_0ulp_verified) {
                    [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_seqfma_b1_f16io];
                    [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:0];
                    [enc setBuffer:ml->w_gate    offset:0 atIndex:1];
                    [enc setBuffer:ml->w_up      offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_HB    offset:0 atIndex:3];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:4];
                    [enc dispatchThreads:MTLSizeMake(F, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                } else if (B <= 8u) {
                    [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_1sg_8x16_f16io];
                    [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:0];
                    [enc setBuffer:ml->w_gate    offset:0 atIndex:1];
                    [enc setBuffer:ml->w_up      offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_HB    offset:0 atIndex:3];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((F + 15u) / 16u, (B + 7u) / 8u, 1)
                        threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                } else {
                    [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_64x32_f16io];
                    [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:0];
                    [enc setBuffer:ml->w_gate    offset:0 atIndex:1];
                    [enc setBuffer:ml->w_up      offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_HB    offset:0 atIndex:3];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 63u) / 64u, 1)
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                }

                const uint32_t wd_splits = kont_q4_splitk_count(H, F, H);
                encode_gemm_ex(rt, mc, cb, &active_enc, mc->buf_HB, ml->w_down, mc->buf_XB,
                               B, H, F, deterministic_gemm, !compute_logits, true, mc->buf_HB, true);
                id<MTLBuffer> wd_src = (wd_splits > 1u) ? mc->buf_splitk_partials : mc->buf_XB;
                if (l + 1u < m->n_layers) {
                    /* Fuse w_down Split-K reduce + residual add + next layer rms_att -> buf_A_f16. */
                    encode_splitk_res_rmsnorm(rt, cb, &active_enc, mc->buf_X, wd_src,
                                              mc->layers[l + 1u].rms_att, mc->buf_A_f16,
                                              B, H, wd_splits, m->rms_eps, true);
                } else {
                    /* Final layer (compute_logits == 1): fuse into rms_final -> FP32 buf_XB for LM-head. */
                    encode_splitk_res_rmsnorm(rt, cb, &active_enc, mc->buf_X, wd_src,
                                              mc->rms_final, mc->buf_XB,
                                              B, H, wd_splits, m->rms_eps, false);
                    final_rms_done = true;
                }
            } else {
                encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wo, mc->buf_XB2, B, H, H, deterministic_gemm, !compute_logits, false);

                {
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    [enc setComputePipelineState:rt->pso_residual_add];
                    [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
                    [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
                    [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                    [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }

                encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_ffn, mc->buf_XB, B, H, m->rms_eps);
                const bool fuse_gate_up = mc->strict_qwen_f16 && deterministic_gemm && !compute_logits &&
                    B == 2047u && F == 4864u && H == 896u &&
                    rt->pso_pack_gate_up.maxTotalThreadsPerThreadgroup >= 128u &&
                    rt->pso_gate_up_strict.threadExecutionWidth == 32u &&
                    rt->pso_gate_up_strict.maxTotalThreadsPerThreadgroup >= 128u;
                if (fuse_gate_up) {
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    host_gemm_params_t p = {B, F, H};
                    // HB2 is free until down and holds both packed FP16 matrices on this shape.
                    [enc setComputePipelineState:rt->pso_pack_gate_up];
                    [enc setBuffer:ml->w_gate offset:0 atIndex:0];
                    [enc setBuffer:ml->w_up offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_HB2 offset:0 atIndex:2];
                    [enc dispatchThreads:MTLSizeMake(F * (H / 4u), 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    [enc setComputePipelineState:rt->pso_gate_up_strict];
                    [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
                    [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_HB offset:0 atIndex:2];
                    [enc setBytes:&p length:sizeof(p) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake(F / 32u, (B + 1u) / 2u, 1)
                        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else if (mc->weight_dtype == 2u) {
                    /* B in [9..32] Q4_0 path: fused 32x64 gate+up+SwiGLU. */
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    host_q4_gemm_params_t qp = {(uint64_t)kont_q4_qs_bytes(F, H), B, F, H, 1u};
                    [enc setComputePipelineState:rt->pso_gate_up_swiglu_q4_32x64];
                    [enc setBuffer:mc->buf_XB offset:0 atIndex:0];
                    [enc setBuffer:ml->w_gate offset:0 atIndex:1];
                    [enc setBuffer:ml->w_up   offset:0 atIndex:2];
                    [enc setBuffer:mc->buf_HB offset:0 atIndex:3];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((F + 63u) / 64u, (B + 31u) / 32u, 1)
                        threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                } else {
                    encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_gate, mc->buf_HB,  B, F, H, deterministic_gemm, !compute_logits, false);
                    encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_up,   mc->buf_HB2, B, F, H, deterministic_gemm, !compute_logits, false);

                    {
                        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                        [enc setComputePipelineState:rt->pso_swiglu];
                        [enc setBuffer:mc->buf_HB  offset:0 atIndex:0];
                        [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                        [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
                        [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                    }
                }

                encode_gemm(rt, mc, cb, &active_enc, mc->buf_HB, ml->w_down, mc->buf_XB, B, H, F, deterministic_gemm, !compute_logits, false);

                {
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    [enc setComputePipelineState:rt->pso_residual_add];
                    [enc setBuffer:mc->buf_X  offset:0 atIndex:0];
                    [enc setBuffer:mc->buf_XB offset:0 atIndex:1];
                    [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                    [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                }
            }
        }

        if (compute_logits) {
            if (!final_rms_done) {
                encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->rms_final, mc->buf_XB, B, H, m->rms_eps);
            }
            if (use_sparse_lm) {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                host_sparse_lm_params_t sp = {
                    (mc->weight_dtype == 2u) ? (uint64_t)kont_q4_qs_bytes(V, H) : 0ULL,
                    B, H, KONT_SPARSE_LM_MAX_CANDS, 0u
                };
                [enc setComputePipelineState:(mc->weight_dtype == 2u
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
                if (mc->weight_dtype == 2u) {
                    /* Decode-only LM-head (`compute_logits == 1`): zero-TG-memory 8-lane
                     * 128B-coalesced Q4_0 GEMV (B==1 single-row or B>1 4-row weight-shared,
                     * bit-exact 0-ULP across ALL B=1..max_batch). */
                    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                    host_q4_gemm_params_t qp = {(uint64_t)kont_q4_qs_bytes(V, H), B, V, H, 1u};
                    [enc setBuffer:mc->buf_XB     offset:0 atIndex:0];
                    [enc setBuffer:mc->lm_head    offset:0 atIndex:1];
                    [enc setBuffer:mc->buf_logits offset:0 atIndex:2];
                    [enc setBytes:&qp length:sizeof(qp) atIndex:3];
                    if (B <= 2u) {
                        [enc setComputePipelineState:rt->pso_gemv_q4_0ulp];
                        [enc dispatchThreadgroups:MTLSizeMake((V + 3u) / 4u, B, 1)
                            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    } else {
                        [enc setComputePipelineState:rt->pso_gemv_q4_0ulp_b4];
                        [enc dispatchThreadgroups:MTLSizeMake((V + 3u) / 4u, (B + 3u) / 4u, 1)
                            threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
                    }
                } else {
                    encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, mc->lm_head, mc->buf_logits, B, V, H, deterministic_gemm, false, false);
                }

                host_argmax_params_t ap = {B, V, mc->mask_n_words};
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:mc->pso_bitset_sample];
                [enc setBuffer:mc->buf_logits         offset:0 atIndex:0];
                [enc setBuffer:slot->buf_mask_words   offset:0 atIndex:1];
                [enc setBuffer:slot->buf_has_mask     offset:0 atIndex:2];
                [enc setBuffer:slot->buf_sample_rows  offset:0 atIndex:3];
                [enc setBuffer:slot->buf_out_tokens   offset:0 atIndex:4];
                [enc setBuffer:slot->buf_out_logprobs offset:0 atIndex:5];
                [enc setBytes:&ap length:sizeof(ap) atIndex:6];
                [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
        }
        flush_enc(&active_enc);

        slot->cb = cb;
        slot->fence = fence;
        mc->submitted_epoch = ticket.submit_epoch;
        slot->batch_len = (int32_t)B;
        slot->compute_logits = compute_logits;
        slot->used_sparse_lm = use_sparse_lm;
        slot->in_flight = 1;

        [cb addCompletedHandler:^(id<MTLCommandBuffer> _) {
            dispatch_semaphore_signal(fence.done);
        }];
        [cb commit];
        return ticket;
    }
}

kont_metal_ticket_t kont_metal_batch_submit_ticket(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc,
                                                  int32_t deterministic_gemm, int32_t compute_logits) {
    if (!mc) return invalid_ticket;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_metal_ticket_t ticket = submit_locked(mc, bc, deterministic_gemm, compute_logits);
    os_unfair_lock_unlock(&mc->owner_lock);
    return ticket;
}

kont_ticket_status_t kont_metal_ticket_status(kont_metal_ctx_t *mc, kont_metal_ticket_t ticket) {
    if (!mc || ticket.queue_instance != mc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_METAL_SLOTS) return KONT_TICKET_UNKNOWN;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_metal_cmd_slot_t *slot = &mc->slots[ticket.slot_id];
    kont_ticket_status_t result = KONT_TICKET_UNKNOWN;
    if (slot->in_flight && ticket.submit_epoch == slot->fence.ticket.submit_epoch) {
        switch (slot->cb.status) {
            case MTLCommandBufferStatusCompleted: result = KONT_TICKET_COMPLETE; break;
            case MTLCommandBufferStatusError: result = KONT_TICKET_FAILED; break;
            default: result = KONT_TICKET_PENDING; break;
        }
    }
    os_unfair_lock_unlock(&mc->owner_lock);
    return result;
}

int32_t kont_metal_batch_await_ticket(kont_metal_ctx_t *mc, kont_metal_ticket_t ticket, kont_batch_ctx_t *bc) {
    if (!mc || ticket.queue_instance != mc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_METAL_SLOTS) return 0;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_metal_cmd_slot_t *slot = &mc->slots[ticket.slot_id];
    if (!slot->in_flight || slot->retiring || ticket.submit_epoch != slot->fence.ticket.submit_epoch ||
        ticket.submit_epoch != mc->retired_epoch + 1) {
        os_unfair_lock_unlock(&mc->owner_lock);
        return 0;
    }
    slot->retiring = 1;
    KontMetalFence *fence = slot->fence;
    os_unfair_lock_unlock(&mc->owner_lock);

    @autoreleasepool {
        dispatch_semaphore_wait(fence.done, DISPATCH_TIME_FOREVER);
        os_unfair_lock_lock(&mc->owner_lock);
        int32_t had_err = slot->cb.status == MTLCommandBufferStatusError;
        if (had_err) {
            fprintf(stderr, "kontinuum_metal: command buffer error: %s\n",
                    (slot->cb && slot->cb.error) ? [[slot->cb.error localizedDescription] UTF8String] : "unknown");
        }
        int32_t ran = had_err ? 0 : slot->batch_len;
        if (!had_err && slot->cb) {
            double g0 = slot->cb.GPUStartTime;
            double g1 = slot->cb.GPUEndTime;
            if (g1 > g0) {
                uint64_t gpu_us = (uint64_t)llround((g1 - g0) * 1000000.0);
                if (slot->compute_logits) {
                    mc->gpu_decode_us += gpu_us;
                } else {
                    mc->gpu_prefill_us += gpu_us;
                }
            }
        }
        if (bc && ran > 0) {
            if (slot->compute_logits) {
                memcpy(bc->out_tokens, slot->buf_out_tokens.contents, (size_t)ran * sizeof(int32_t));
                if (bc->out_logprobs) {
                    if (!slot->used_sparse_lm) {
                        memcpy(bc->out_logprobs, slot->buf_out_logprobs.contents, (size_t)ran * sizeof(float));
                    } else {
                        memset(bc->out_logprobs, 0, (size_t)ran * sizeof(float));
                    }
                }
            } else {
                memset(bc->out_tokens, 0, (size_t)ran * sizeof(int32_t));
                if (bc->out_logprobs) memset(bc->out_logprobs, 0, (size_t)ran * sizeof(float));
            }
        }
        /* Deferred COW KV slab reclamation (`invZeroLeakAfterFenceDrain`). */
        for (uint32_t j = 0u; j < slot->pinned_count; ++j) {
            if (slot->pinned_seqs[j]) {
                kont_seq_release_all(slot->pinned_seqs[j]);
                slot->pinned_seqs[j] = NULL;
            }
        }
        slot->pinned_count = 0u;
        slot->cb = nil;
        mc->retired_epoch = ticket.submit_epoch;
        slot->fence = nil;
        slot->retiring = 0;
        slot->in_flight = 0;
        os_unfair_lock_unlock(&mc->owner_lock);
        return ran;
    }
}

int32_t kont_metal_batch_exec(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc, int32_t deterministic_gemm) {
    return kont_metal_batch_exec_ex(mc, bc, deterministic_gemm, 1);
}

int32_t kont_metal_batch_exec_ex(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc,
                                 int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_ticket_t ticket = kont_metal_batch_submit_ticket(mc, bc, deterministic_gemm, compute_logits);
    return kont_metal_batch_await_ticket(mc, ticket, bc);
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
