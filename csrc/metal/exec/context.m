/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Persistent Unified-Memory Metal context lifecycle, weight upload, and
 * level-triggered `KontMetalFence` completion primitive.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_helpers.h"
#include <stdio.h>
#include <stdlib.h>
#include <stdatomic.h>

static _Atomic uint64_t last_queue_instance;

static uint64_t allocate_queue_instance(void) {
    uint64_t last = atomic_load_explicit(&last_queue_instance, memory_order_relaxed);
    while (last != UINT64_MAX) {
        if (atomic_compare_exchange_weak_explicit(&last_queue_instance, &last, last + 1,
                memory_order_relaxed, memory_order_relaxed)) return last + 1;
    }
    return 0;
}

@implementation KontMetalFence {
    _Atomic int32_t _signaled;
    int32_t         _wakeFd;
}
- (instancetype)initWithTicket:(kont_metal_ticket_t)ticket wakeFd:(int32_t)wakeFd {
    if ((self = [super init])) {
        _ticket = ticket;
        _doneGroup = dispatch_group_create();
        atomic_init(&_signaled, 0);
        _wakeFd = wakeFd;
        if (!_doneGroup) return nil;
    }
    return self;
}
- (void)signalDoneOnce {
    /* Strict release-store-before-pipe-write ordering (`ActorSmpZeroSleepWakeup.lean`):
     * guarantees zero lost wakeups against Gambit SMP `##wait-for-io!` drain-then-recheck. */
    if (atomic_exchange_explicit(&_signaled, 1, memory_order_acq_rel) == 0) {
        dispatch_group_leave(_doneGroup);
        if (_wakeFd >= 0) {
            uint8_t byte = 1u;
            ssize_t n = write(_wakeFd, &byte, 1);
            (void)n;
        }
    }
}
- (BOOL)isSignaled {
    return atomic_load_explicit(&_signaled, memory_order_acquire) != 0;
}
@end

void kont_metal_ctx_set_wake_fd(kont_metal_ctx_t *mc, int32_t fd) {
    if (!mc) return;
    atomic_store_explicit(&mc->wake_fd, fd, memory_order_release);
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
        atomic_init(&mc->gpu_prefill_us, 0ULL);
        atomic_init(&mc->gpu_decode_us, 0ULL);
        atomic_init(&mc->wake_fd, -1);
        mc->cb_drain_group = dispatch_group_create();
        if (!mc->cb_drain_group) { free(mc); return NULL; }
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
        if (mc->cb_drain_group) {
            dispatch_group_wait(mc->cb_drain_group, DISPATCH_TIME_FOREVER);
            mc->cb_drain_group = nil;
        }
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
    return atomic_load_explicit(&mc->gpu_prefill_us, memory_order_acquire);
}

uint64_t kont_metal_ctx_gpu_decode_us(kont_metal_ctx_t *mc) {
    if (!mc) return 0ULL;
    return atomic_load_explicit(&mc->gpu_decode_us, memory_order_acquire);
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
