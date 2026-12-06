/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Transformer execution context lifecycle, zero-copy C11 COW slab
 * wrapping, lazy per-slot mask/logits capacity growth, FP32 logits FNV-64 /
 * memcmp inspection, and hardware GPU timeline telemetry (`KONT_BACKEND_METAL`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"

#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>
#import <os/lock.h>

static _Atomic uint64_t last_queue_instance;

static uint64_t allocate_queue_instance(void) {
    uint64_t last = atomic_load_explicit(&last_queue_instance, memory_order_relaxed);
    while (last != UINT64_MAX) {
        if (atomic_compare_exchange_weak_explicit(&last_queue_instance, &last, last + 1,
                memory_order_relaxed, memory_order_relaxed)) return last + 1;
    }
    return 0;
}

int kont_metal_ensure_slot_mask_capacity(id<MTLDevice> dev, kont_metal_ctx_t *mc,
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

int kont_metal_ensure_slot_logits_capacity(id<MTLDevice> dev, kont_metal_ctx_t *mc,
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
    if (kont_model_max_head_dim(m) > 512u) return NULL;

    @autoreleasepool {
        kont_metal_ctx_t *mc = (kont_metal_ctx_t *)calloc(1, sizeof(kont_metal_ctx_t));
        if (!mc) return NULL;
        mc->model = m;
        if (!kont_model_spec_derive(m, &mc->spec)) { free(mc); return NULL; }
        mc->arena = arena;
        mc->max_batch = max_batch;
        mc->max_seq_len = max_seq_len;
        mc->max_blocks_per_seq = (max_seq_len + m->tokens_per_block - 1u) / m->tokens_per_block + 2u;
        mc->mask_n_words = (m->vocab_size + 63u) / 64u;
        mc->weight_dtype = m->weight_dtype;
        mc->owner_lock = (os_unfair_lock)OS_UNFAIR_LOCK_INIT;
        atomic_init(&mc->wake_fd, -1);
        mc->queue_instance = allocate_queue_instance();
        if (!mc->queue_instance) { free(mc); return NULL; }
        mc->shared_event = [rt->device newSharedEvent];
        if (mc->shared_event) {
            dispatch_queue_attr_t qattr = dispatch_queue_attr_make_with_qos_class(
                DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
            mc->event_queue = dispatch_queue_create("tao3k.kontinuum.metal.fence", qattr);
            if (mc->event_queue) {
                mc->event_listener = [[MTLSharedEventListener alloc] initWithDispatchQueue:mc->event_queue];
            }
        }

        mc->slab_buf = [rt->device newBufferWithBytesNoCopy:arena->slab_mem
                                                     length:arena->slab_alloc_bytes
                                                    options:MTLResourceStorageModeShared
                                                deallocator:nil];
        if (!mc->slab_buf) { free(mc); return NULL; }
        mc->zero_copy_arena = 1;
        mc->dummy_bias = [rt->device newBufferWithLength:16 options:MTLResourceStorageModeShared];

        if (m->qwen4_model) {
            mc->prim_exec = kont_metal_prim_exec_create(rt->device, m->qwen4_model);
            if (!mc->prim_exec) {
                kont_metal_plugin_ctx_destroy(mc);
                return NULL;
            }
        } else if (!kont_metal_upload_model_weights(rt->device, mc, m)) {
            kont_metal_plugin_ctx_destroy(mc);
            return NULL;
        }

        const uint32_t B = max_batch;
        const uint32_t H = m->hidden_dim;
        const uint32_t max_q = kont_model_max_q_dim(m);
        const uint32_t max_hq = (max_q > H) ? max_q : H;
        const uint32_t max_kv = kont_model_max_kv_dim(m);
        const uint32_t F = m->ffn_dim;
        const uint32_t init_decode_cap = (B < 64u) ? B : 64u;
        const uint32_t max_k = (F > max_hq) ? F : max_hq;

        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            kont_metal_cmd_slot_t *sl = &mc->slots[s];
            sl->buf_in_tokens     = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_positions     = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_page_table    = [rt->device newBufferWithLength:(size_t)B * mc->max_blocks_per_seq * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_ssm_slots     = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_has_mask      = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_out_tokens    = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];
            sl->buf_sparse_counts  = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_lineage_rows   = [rt->device newBufferWithLength:(size_t)B * 8u * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_row_shared_blks= [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->buf_sel_idx        = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
            sl->logits_row_map     = (int32_t *)calloc(B, sizeof(int32_t));
            sl->sel_src_rows       = (uint32_t *)calloc(B, sizeof(uint32_t));
            sl->pinned_seqs        = (kont_seq_t **)calloc(B, sizeof(kont_seq_t *));
            if (!sl->buf_in_tokens || !sl->buf_positions || !sl->buf_page_table || !sl->buf_ssm_slots ||
                !sl->buf_has_mask || !sl->buf_out_tokens || !sl->buf_sparse_counts ||
                !sl->buf_lineage_rows || !sl->buf_row_shared_blks || !sl->buf_sel_idx ||
                !sl->logits_row_map || !sl->sel_src_rows || !sl->pinned_seqs ||
                !kont_metal_ensure_slot_mask_capacity(rt->device, mc, sl, init_decode_cap)) {
                kont_metal_plugin_ctx_destroy(mc);
                return NULL;
            }
        }
        mc->last_logits_slot = -1;
        kont_dag_desc_init_default(&mc->active_dag, 1u);

        const uint32_t B_cap = (B + 63u) & ~63u;
        mc->buf_batch_cap = B_cap;
        mc->buf_X      = [rt->device newBufferWithLength:(size_t)B_cap * H      * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB     = [rt->device newBufferWithLength:(size_t)B_cap * max_hq * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB2    = [rt->device newBufferWithLength:(size_t)B_cap * H      * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_Q      = [rt->device newBufferWithLength:(size_t)B_cap * max_hq * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_K      = [rt->device newBufferWithLength:(size_t)B_cap * max_kv * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_V      = [rt->device newBufferWithLength:(size_t)B_cap * max_kv * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB     = [rt->device newBufferWithLength:(size_t)B_cap * F      * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB2    = [rt->device newBufferWithLength:(size_t)B_cap * F      * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_A_f16  = [rt->device newBufferWithLength:(size_t)B_cap * max_k  * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        const uint32_t split_slots = (B * 8u > 2u * 32u) ? (B * 8u) : (2u * 32u);
        mc->buf_attn_split_O  = [rt->device newBufferWithLength:(size_t)split_slots * max_hq * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_attn_split_MS = [rt->device newBufferWithLength:(size_t)split_slots * m->n_heads * 2u * sizeof(float) options:MTLResourceStorageModeShared];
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
                mc->layers[l].v_norm = nil; mc->layers[l].post_att_norm = nil; mc->layers[l].post_ffn_norm = nil;
                mc->layers[l].wq      = nil; mc->layers[l].wk     = nil; mc->layers[l].wv     = nil;
                mc->layers[l].bq      = nil; mc->layers[l].bk     = nil; mc->layers[l].bv     = nil;
                mc->layers[l].wo      = nil; mc->layers[l].rms_ffn = nil; mc->layers[l].w_gate = nil;
                mc->layers[l].w_up    = nil; mc->layers[l].w_down = nil;
            }
            free(mc->layers);
        }
        mc->tok_embed = nil; mc->rms_final = nil; mc->lm_head = nil; mc->dummy_bias = nil;
        mc->mmap_weights_buf = nil;
        for (uint32_t w = 0u; w < mc->mmap_window_count && w < KONT_METAL_MMAP_MAX_WINDOWS; ++w) {
            mc->mmap_windows[w] = nil;
        }
        mc->mmap_window_count  = 0u;
        mc->mmap_window_stride = 0ULL;
        mc->slab_buf = nil;
        mc->ssm_slab_buf = nil;
        for (uint32_t i = 0; i < mc->mps_cache_len; ++i) mc->mps_cache[i].mm = nil;
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            kont_metal_cmd_slot_t *sl = &mc->slots[s];
            sl->buf_in_tokens = nil; sl->buf_positions = nil; sl->buf_page_table = nil;
            sl->buf_ssm_slots = nil;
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
        kont_metal_mla_moe_destroy(mc->mla_moe_ext);
        mc->mla_moe_ext = NULL;
        kont_metal_hybrid_ssm_destroy(mc->hybrid_ssm_ext);
        mc->hybrid_ssm_ext = NULL;
        kont_metal_looped_destroy(mc->looped_ext);
        mc->looped_ext = NULL;
        kont_metal_q2t_destroy(mc->q2t_ext);
        mc->q2t_ext = NULL;
        kont_metal_prim_exec_destroy(mc->prim_exec);
        mc->prim_exec = NULL;
        atomic_store_explicit(&mc->wake_fd, -1, memory_order_release);
        mc->event_listener = nil;
        mc->event_queue = nil;
        mc->shared_event = nil;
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

void kont_metal_plugin_set_wake_fd(void *ctx, int32_t wake_fd) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc) return;
    atomic_store_explicit(&mc->wake_fd, wake_fd, memory_order_release);
}

int32_t kont_metal_plugin_ticket_status(void *ctx, kont_exec_ticket_t ticket) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)ctx;
    if (!mc || ticket.backend_id != (int32_t)KONT_BACKEND_METAL ||
        ticket.queue_instance != mc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_METAL_SLOTS) {
        return -1;
    }
    os_unfair_lock_lock(&mc->owner_lock);
    if (ticket.submit_epoch <= mc->retired_epoch) {
        os_unfair_lock_unlock(&mc->owner_lock);
        return 1;
    }
    kont_metal_cmd_slot_t *slot = &mc->slots[ticket.slot_id];
    if (!slot->in_flight || !slot->fence || ticket.submit_epoch != slot->fence.ticket.submit_epoch) {
        os_unfair_lock_unlock(&mc->owner_lock);
        return -1;
    }
    int32_t sig = [slot->fence isSignaled];
    os_unfair_lock_unlock(&mc->owner_lock);
    return sig ? 1 : 0;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
