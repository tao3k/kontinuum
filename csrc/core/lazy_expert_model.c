/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 16-17 (ADR-0074): Live Model Emergent Physical Floor Introspection,
 * 3-Segment `(gate, up, down)` Physical `mmap` (`F_RDADVISE` / `MADV_WILLNEED`
 * / `MADV_DONTNEED`) C4 Lazy Expert Binding, OS `mincore()` Physical RSS Probe,
 * & Live MoE Inference-Wave Automatic Reconciler (`csrc/core/lazy_expert_model.c`).
 *
 * ZERO hardcoded GiB floor constants: every model's true resident floor is
 * derived directly from its actual loaded tensor byte extents, quantization
 * dtype, routed-expert split, and rolling-window layer streaming policy.
 */

#include "kont_internal.h"
#include "kont_lazy_expert_overclock.h"

#include <stdlib.h>
#include <string.h>

#if defined(__unix__) || defined(__APPLE__)
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#endif

static uint64_t tensor_physical_bytes(const kont_weight_tensor_t *wt,
                                      const float *f32_ptr,
                                      const uint16_t *f16_ptr,
                                      const uint8_t *q4_ptr,
                                      uint64_t rows, uint64_t cols) {
    if (wt && wt->data && wt->byte_len > 0u) return (uint64_t)wt->byte_len;
    const uint64_t elems = rows * cols;
    if (f32_ptr) return elems * (uint64_t)sizeof(float);
    if (f16_ptr) return elems * (uint64_t)sizeof(uint16_t);
    if (q4_ptr) {
        return ((elems + 31ULL) / 32ULL) * 18ULL;
    }
    return 0ULL;
}

static uint64_t vec_f32_bytes(const float *p, uint64_t n) {
    return p ? (n * (uint64_t)sizeof(float)) : 0ULL;
}

static uint64_t ptr_to_mmap_offset(const kont_model_t *m, const void *ptr, uint64_t span) {
    if (!m || !m->mmap_base || m->mmap_size == 0u || !ptr || span == 0ULL) return UINT64_MAX;
    const uintptr_t base = (uintptr_t)m->mmap_base;
    const uintptr_t p    = (uintptr_t)ptr;
    if (p < base) return UINT64_MAX;
    const uint64_t off = (uint64_t)(p - base);
    return kont_lazy_mmap_range_ok(off, span, (uint64_t)m->mmap_size) ? off : UINT64_MAX;
}

static void record_extent_seg(const kont_model_t *m,
                              kont_lazy_expert_extents_t *ext,
                              const kont_weight_tensor_t *wt,
                              const float *f32_ptr,
                              uint64_t expert_idx, uint64_t n_slots,
                              uint64_t f32_elems_per_expert) {
    if (!ext || ext->count >= KONT_LAZY_MAX_SEGMENTS) return;
    const uint8_t *base_ptr = NULL;
    uint64_t stride = 0ULL;
    if (wt && wt->data && wt->byte_len > 0u && n_slots > 0ULL) {
        base_ptr = (const uint8_t *)wt->data;
        stride   = (uint64_t)wt->byte_len / n_slots;
    } else if (f32_ptr && f32_elems_per_expert > 0ULL) {
        base_ptr = (const uint8_t *)f32_ptr;
        stride   = f32_elems_per_expert * (uint64_t)sizeof(float);
    }
    if (!base_ptr || stride == 0ULL) return;
    const uint64_t off = ptr_to_mmap_offset(m, base_ptr + expert_idx * stride, stride);
    if (off != UINT64_MAX) {
        const uint32_t s = ext->count++;
        ext->off[s] = off;
        ext->len[s] = stride;
    }
}

int32_t kont_model_compute_physical_floor(const kont_model_t *m,
                                          uint32_t rolling_window_layers,
                                          uint32_t active_batch_cap,
                                          kont_physical_floor_report_t *out) {
    if (!m || !out || m->n_layers == 0u) return -1;
    const uint64_t H  = (uint64_t)m->hidden_dim;
    const uint64_t V  = (uint64_t)m->vocab_size;
    const uint64_t F  = (uint64_t)m->ffn_dim;
    const uint64_t E  = (uint64_t)m->n_routed_experts;
    const uint64_t EF = (uint64_t)m->moe_ffn_dim;
    const uint64_t SF = (uint64_t)m->shared_ffn_dim;

    uint64_t embed_head = tensor_physical_bytes(&m->wt_tok_embed, m->tok_embed,
                                                m->tok_embed_f16, m->tok_embed_q4, V, H);
    if (!m->tie_word_embeddings) {
        embed_head += tensor_physical_bytes(&m->wt_lm_head, m->lm_head,
                                            m->lm_head_f16, m->lm_head_q4, V, H);
    }
    embed_head += vec_f32_bytes(m->rms_final, H);

    uint64_t spine_bytes  = 0ULL;
    uint64_t routed_bytes = 0ULL;

    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const uint64_t hd_l  = (uint64_t)kont_model_layer_head_dim(m, l);
        const uint64_t qd_l  = (uint64_t)kont_model_layer_q_dim(m, l);
        const uint64_t kvd_l = (uint64_t)kont_model_layer_kv_dim(m, l);

        spine_bytes += vec_f32_bytes(lw->rms_att, H);
        spine_bytes += vec_f32_bytes(lw->rms_ffn, H);
        spine_bytes += vec_f32_bytes(lw->post_att_norm, H);
        spine_bytes += vec_f32_bytes(lw->post_ffn_norm, H);
        spine_bytes += vec_f32_bytes(lw->q_norm, hd_l);
        spine_bytes += vec_f32_bytes(lw->k_norm, hd_l);
        spine_bytes += vec_f32_bytes(lw->v_norm, hd_l);

        spine_bytes += tensor_physical_bytes(&lw->wt_q, lw->wq, lw->wq_f16, lw->wq_q4, qd_l, H);
        spine_bytes += tensor_physical_bytes(&lw->wt_k, lw->wk, lw->wk_f16, lw->wk_q4, kvd_l, H);
        spine_bytes += tensor_physical_bytes(&lw->wt_v, lw->wv, lw->wv_f16, lw->wv_q4, kvd_l, H);
        spine_bytes += tensor_physical_bytes(&lw->wt_o, lw->wo, lw->wo_f16, lw->wo_q4, H, qd_l);
        spine_bytes += tensor_physical_bytes(&lw->wt_mla_q, lw->mla_w_q, NULL, NULL,
                                             (uint64_t)m->n_heads * (uint64_t)(m->mla_qk_nope_dim + m->mla_qk_rope_dim), H);
        spine_bytes += tensor_physical_bytes(&lw->wt_mla_dkv, lw->mla_w_dkv, NULL, NULL, (uint64_t)m->mla_kv_lora_rank, H);
        spine_bytes += tensor_physical_bytes(&lw->wt_mla_kr, lw->mla_w_kr, NULL, NULL, (uint64_t)m->mla_qk_rope_dim, H);
        spine_bytes += tensor_physical_bytes(&lw->wt_mla_uk, lw->mla_w_uk, NULL, NULL,
                                             (uint64_t)m->n_heads * (uint64_t)m->mla_qk_nope_dim, (uint64_t)m->mla_kv_lora_rank);
        spine_bytes += tensor_physical_bytes(&lw->wt_mla_uv, lw->mla_w_uv, NULL, NULL,
                                             (uint64_t)m->n_heads * (uint64_t)m->mla_v_head_dim, (uint64_t)m->mla_kv_lora_rank);
        spine_bytes += tensor_physical_bytes(&lw->wt_ssm_qkv, lw->ssm_w_qkv, NULL, NULL, H, H);
        spine_bytes += tensor_physical_bytes(&lw->wt_ssm_z, lw->ssm_w_z, NULL, NULL, H, H);
        spine_bytes += tensor_physical_bytes(&lw->wt_ssm_a, lw->ssm_w_a, NULL, NULL, (uint64_t)m->ssm_n_heads, H);
        spine_bytes += tensor_physical_bytes(&lw->wt_ssm_b, lw->ssm_w_b, NULL, NULL, (uint64_t)m->ssm_n_heads, H);

        if (E > 0u) {
            spine_bytes += tensor_physical_bytes(&lw->wt_moe_router, lw->moe_router, NULL, NULL, E, H);
            spine_bytes += vec_f32_bytes(lw->moe_router_bias, E);
            if (SF > 0u) {
                spine_bytes += tensor_physical_bytes(&lw->wt_moe_sh_gate, lw->moe_sh_gate, NULL, NULL, SF, H);
                spine_bytes += tensor_physical_bytes(&lw->wt_moe_sh_up,   lw->moe_sh_up,   NULL, NULL, SF, H);
                spine_bytes += tensor_physical_bytes(&lw->wt_moe_sh_down, lw->moe_sh_down, NULL, NULL, H, SF);
            }
            routed_bytes += tensor_physical_bytes(&lw->wt_moe_gate, lw->moe_w_gate, NULL, NULL, E * EF, H);
            routed_bytes += tensor_physical_bytes(&lw->wt_moe_up,   lw->moe_w_up,   NULL, NULL, E * EF, H);
            routed_bytes += tensor_physical_bytes(&lw->wt_moe_down, lw->moe_w_down, NULL, NULL, E * H, EF);
        } else {
            spine_bytes += tensor_physical_bytes(&lw->wt_gate, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, F, H);
            spine_bytes += tensor_physical_bytes(&lw->wt_up,   lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   F, H);
            spine_bytes += tensor_physical_bytes(&lw->wt_down, lw->w_down, lw->w_down_f16, lw->w_down_q4, H, F);
        }
    }

    const uint64_t bcap   = (active_batch_cap > 0u) ? (uint64_t)active_batch_cap : 1ULL;
    const uint64_t kv_blk = (m->hybrid_slab_bytes > 0u)
                                ? (uint64_t)m->hybrid_slab_bytes
                                : (uint64_t)kont_model_kv_block_bytes(m);
    const uint64_t scratch = bcap * ((H * 8ULL + V) * (uint64_t)sizeof(float) + kv_blk);

    if (kont_lazy_compute_emergent_floor(embed_head, spine_bytes, routed_bytes, scratch,
                                         m->n_layers, m->n_routed_experts,
                                         rolling_window_layers, out) != 0) {
        return -1;
    }
    out->mmap_backed = (m->mmap_base != NULL && m->mmap_size > 0u) ? 1u : 0u;
    return 0;
}

uint64_t kont_model_physical_floor_field(const kont_model_t *m,
                                         uint32_t rolling_window_layers,
                                         uint32_t active_batch_cap,
                                         uint32_t field_id) {
    kont_physical_floor_report_t r;
    if (kont_model_compute_physical_floor(m, rolling_window_layers, active_batch_cap, &r) != 0) {
        return 0ULL;
    }
    switch (field_id) {
    case 0u:  return r.embed_and_head_bytes;
    case 1u:  return r.per_layer_spine_bytes;
    case 2u:  return r.total_spine_bytes;
    case 3u:  return r.total_routed_expert_bytes;
    case 4u:  return r.per_expert_bytes;
    case 5u:  return r.active_scratch_bytes;
    case 6u:  return r.emergent_floor_bytes;
    case 7u:  return (uint64_t)r.total_layers;
    case 8u:  return (uint64_t)r.resident_spine_layers;
    case 9u:  return (uint64_t)r.n_routed_experts;
    case 10u: return (uint64_t)r.mmap_backed;
    default:  return 0ULL;
    }
}

static void hot_pool_free_slab_idx(kont_model_t *m, uint64_t idx) {
    if (!m || !m->lazy_hot_pool_slabs) return;
    void *p = m->lazy_hot_pool_slabs[idx];
    if (!p) return;
    const uint64_t len = m->lazy_hot_pool_slab_lens ? m->lazy_hot_pool_slab_lens[idx] : 0ULL;
#if defined(__APPLE__) && defined(MADV_FREE_REUSABLE)
    if (len >= 4096ULL) (void)madvise(p, (size_t)len, MADV_FREE_REUSABLE);
#elif defined(__unix__) && defined(MADV_DONTNEED)
    if (len >= 4096ULL) (void)madvise(p, (size_t)len, MADV_DONTNEED);
#else
    (void)len;
#endif
    free(p);
    m->lazy_hot_pool_slabs[idx] = NULL;
    if (m->lazy_hot_pool_slab_lens) m->lazy_hot_pool_slab_lens[idx] = 0ULL;
}

void kont_model_detach_lazy_overclock(kont_model_t *m) {
    if (!m) return;
    if (m->lazy_oc && m->lazy_hot_pool_slabs) {
        const uint64_t total = (uint64_t)m->lazy_oc->n_layers * (uint64_t)m->lazy_oc->n_experts;
        for (uint64_t i = 0ULL; i < total; ++i) hot_pool_free_slab_idx(m, i);
    }
    free(m->lazy_hot_pool_slabs);
    free(m->lazy_hot_pool_slab_lens);
    m->lazy_hot_pool_slabs     = NULL;
    m->lazy_hot_pool_slab_lens = NULL;
    if (m->lazy_oc) {
        kont_lazy_overclock_destroy(m->lazy_oc);
        m->lazy_oc = NULL;
    }
    free(m->lazy_expert_extents);
    m->lazy_expert_extents = NULL;
    m->lazy_expert_span    = 0ULL;
#if defined(__unix__) || defined(__APPLE__)
    if (m->lazy_mmap_fd_open && m->lazy_mmap_fd >= 0) {
        close(m->lazy_mmap_fd);
    }
#endif
    m->lazy_mmap_fd      = -1;
    m->lazy_mmap_fd_open = 0u;
}

int32_t kont_model_attach_lazy_overclock(kont_model_t *m,
                                         uint64_t usable_bytes,
                                         uint32_t rolling_window_layers,
                                         uint32_t active_batch_cap,
                                         uint64_t cooldown_epochs) {
    if (!m || m->n_layers == 0u) return -1;
    kont_physical_floor_report_t rep;
    if (kont_model_compute_physical_floor(m, rolling_window_layers, active_batch_cap, &rep) != 0) {
        return -1;
    }
    const uint32_t n_slots = (m->n_routed_experts > 0u) ? m->n_routed_experts : 1u;
    uint64_t slot_bytes = (m->n_routed_experts > 0u) ? rep.per_expert_bytes : rep.per_layer_spine_bytes;
    if (slot_bytes == 0ULL) slot_bytes = 4096ULL;
    if (rep.emergent_floor_bytes > usable_bytes) return -1;

    kont_model_detach_lazy_overclock(m);

    kont_lazy_overclock_t *ctx = kont_lazy_overclock_create(
        m->n_layers, n_slots, slot_bytes, usable_bytes, rep.emergent_floor_bytes, cooldown_epochs);
    if (!ctx) return -1;

    const uint64_t total = (uint64_t)m->n_layers * (uint64_t)n_slots;
    kont_lazy_expert_extents_t *exts =
        (kont_lazy_expert_extents_t *)calloc((size_t)total, sizeof(kont_lazy_expert_extents_t));
    void **slabs = (void **)calloc((size_t)total, sizeof(void *));
    uint64_t *slab_lens = (uint64_t *)calloc((size_t)total, sizeof(uint64_t));
    if (!exts || !slabs || !slab_lens) {
        free(exts);
        free(slabs);
        free(slab_lens);
        kont_lazy_overclock_destroy(ctx);
        return -1;
    }

    /* Map ALL 3 disjoint physical mmap segments `(gate, up, down)` per `(layer, expert)`
     * so `F_RDADVISE` / `MADV_WILLNEED` and `MADV_DONTNEED` cover 100% of expert RSS! */
    if (m->mmap_base && m->mmap_size > 0u) {
        const uint64_t H  = (uint64_t)m->hidden_dim;
        const uint64_t EF = (uint64_t)m->moe_ffn_dim;
        const uint64_t F  = (uint64_t)m->ffn_dim;
        for (uint32_t l = 0u; l < m->n_layers; ++l) {
            const kont_layer_weights_t *lw = &m->layers[l];
            if (m->n_routed_experts > 0u) {
                for (uint32_t e = 0u; e < n_slots; ++e) {
                    kont_lazy_expert_extents_t *ex = &exts[(uint64_t)l * n_slots + e];
                    record_extent_seg(m, ex, &lw->wt_moe_gate, lw->moe_w_gate, e, n_slots, EF * H);
                    record_extent_seg(m, ex, &lw->wt_moe_up,   lw->moe_w_up,   e, n_slots, EF * H);
                    record_extent_seg(m, ex, &lw->wt_moe_down, lw->moe_w_down, e, n_slots, H * EF);
                }
            } else {
                kont_lazy_expert_extents_t *ex = &exts[(uint64_t)l];
                record_extent_seg(m, ex, &lw->wt_gate, lw->w_gate, 0u, 1u, F * H);
                record_extent_seg(m, ex, &lw->wt_up,   lw->w_up,   0u, 1u, F * H);
                record_extent_seg(m, ex, &lw->wt_down, lw->w_down, 0u, 1u, H * F);
            }
        }
    }

    int fd = -1;
#if defined(__unix__) || defined(__APPLE__)
    if (m->source_path && m->source_path[0] != '\0') {
        fd = open(m->source_path, O_RDONLY);
    }
#endif
    m->lazy_oc                 = ctx;
    m->lazy_expert_extents     = exts;
    m->lazy_hot_pool_slabs     = slabs;
    m->lazy_hot_pool_slab_lens = slab_lens;
    m->lazy_expert_span        = slot_bytes;
    m->lazy_mmap_fd        = fd;
    m->lazy_mmap_fd_open   = (fd >= 0) ? 1u : 0u;
    if (m->gpu_zero_copy_moe_bytes > 0ULL || m->gpu_copied_moe_bytes > 0ULL) {
        KONT_ATOMIC_STORE(&ctx->gpu_zero_copy_moe_bytes, m->gpu_zero_copy_moe_bytes, memory_order_release);
        KONT_ATOMIC_STORE(&ctx->gpu_copied_moe_bytes,    m->gpu_copied_moe_bytes,    memory_order_release);
    }
    return 0;
}

static kont_lazy_expert_extents_t *model_slot_extents_mut(kont_model_t *m,
                                                          uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc || !m->lazy_expert_extents ||
        layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) {
        return NULL;
    }
    kont_lazy_expert_extents_t *exts = (kont_lazy_expert_extents_t *)m->lazy_expert_extents;
    return &exts[(uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert];
}

static const kont_lazy_expert_extents_t *model_slot_extents(const kont_model_t *m,
                                                            uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc || !m->lazy_expert_extents ||
        layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) {
        return NULL;
    }
    const kont_lazy_expert_extents_t *exts =
        (const kont_lazy_expert_extents_t *)m->lazy_expert_extents;
    return &exts[(uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert];
}

int32_t kont_model_lazy_set_c4_rank(kont_model_t *m, uint32_t layer, uint32_t expert, uint32_t c4_rank) {
    if (!m || !m->lazy_oc) return -1;
    return kont_lazy_set_c4_rank(m->lazy_oc, layer, expert, c4_rank);
}

int32_t kont_model_lazy_load_expert(kont_model_t *m, uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc || layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const uint32_t prev_st = kont_lazy_state(kont_lazy_slot_word(m->lazy_oc, layer, expert));
    const int32_t ok = kont_lazy_load_expert(m->lazy_oc, layer, expert, -1, NULL, 0ULL);
    if (ok == 1 && prev_st == KONT_LAZY_COLD_MMAP && m->mmap_base && m->mmap_size > 0u) {
        kont_lazy_expert_extents_t *ext = model_slot_extents_mut(m, layer, expert);
        int fd = m->lazy_mmap_fd_open ? m->lazy_mmap_fd : -1;
        kont_lazy_advise_extents_prefetch(fd, m->mmap_base, (uint64_t)m->mmap_size, ext);
        if (ext && ext->last_reclaimed_bytes > 0ULL) {
            const uint64_t rel = ext->last_reclaimed_bytes;
            ext->last_reclaimed_bytes = 0ULL;
            uint64_t cur = KONT_ATOMIC_LOAD(&m->lazy_oc->reclaimable_mmap_bytes, memory_order_acquire);
            while (cur > 0ULL) {
                const uint64_t next = (rel <= cur) ? (cur - rel) : 0ULL;
                if (KONT_ATOMIC_CAS_WEAK(&m->lazy_oc->reclaimable_mmap_bytes, &cur, next,
                                         memory_order_acq_rel, memory_order_acquire)) {
                    break;
                }
            }
        }
    }
    return ok;
}

int32_t kont_model_lazy_pin_expert(kont_model_t *m, uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc) return 0;
    return kont_lazy_pin_expert(m->lazy_oc, layer, expert);
}

int32_t kont_model_lazy_unpin_expert(kont_model_t *m, uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc) return 0;
    return kont_lazy_unpin_expert(m->lazy_oc, layer, expert);
}

int32_t kont_model_lazy_alloc_overclock(kont_model_t *m, uint32_t lane, uint64_t delta_bytes) {
    if (!m || !m->lazy_oc) return 0;
    return kont_lazy_alloc_overclock(m->lazy_oc, lane, delta_bytes);
}

uint64_t kont_model_lazy_shed_overclock(kont_model_t *m, uint64_t target_bytes) {
    if (!m || !m->lazy_oc) return 0ULL;
    return kont_lazy_shed_overclock(m->lazy_oc, target_bytes);
}

uint64_t kont_model_lazy_advance_epoch(kont_model_t *m) {
    if (!m || !m->lazy_oc) return 0ULL;
    return kont_lazy_advance_epoch(m->lazy_oc);
}

int64_t kont_model_lazy_begin_drain_c4_packed(kont_model_t *m, int32_t emergency_crit) {
    if (!m || !m->lazy_oc) return -1LL;
    const int64_t packed = kont_lazy_begin_drain_c4_packed(m->lazy_oc, emergency_crit);
    if (packed >= 0LL) {
        const uint32_t l = (uint32_t)((uint64_t)packed >> 32u);
        const uint32_t e = (uint32_t)((uint64_t)packed & 0xFFFFFFFFULL);
        const uint64_t idx = (uint64_t)l * (uint64_t)m->lazy_oc->n_experts + (uint64_t)e;
        hot_pool_free_slab_idx(m, idx);
        (void)kont_lazy_hot_pool_evict_slot(m->lazy_oc, l, e);
    }
    return packed;
}

int32_t kont_model_lazy_complete_drain_qsbr(kont_model_t *m,
                                            uint32_t layer, uint32_t expert,
                                            uint64_t cpu_safe_epoch,
                                            uint64_t gpu_fence_epoch,
                                            uint64_t min_parked_epoch,
                                            int32_t export_to_warm) {
    if (!m || !m->lazy_oc || layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const int32_t ok = kont_lazy_complete_drain_qsbr(
        m->lazy_oc, layer, expert, cpu_safe_epoch, gpu_fence_epoch, min_parked_epoch,
        export_to_warm, NULL, 0ULL);
    if (ok == 1 && export_to_warm == 0 && m->mmap_base && m->mmap_size > 0u) {
        kont_lazy_expert_extents_t *ext = model_slot_extents_mut(m, layer, expert);
        const uint64_t advised = kont_lazy_advise_extents_dontneed(m->mmap_base, (uint64_t)m->mmap_size, ext);
        if (ext && advised > 0ULL) {
            ext->last_reclaimed_bytes = advised;
            KONT_ATOMIC_FETCH_ADD(&m->lazy_oc->advised_dontneed_bytes, advised, memory_order_relaxed);
            KONT_ATOMIC_FETCH_ADD(&m->lazy_oc->reclaimable_mmap_bytes, advised, memory_order_release);
        }
    }
    return ok;
}

uint64_t kont_model_lazy_slot_word(const kont_model_t *m, uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc) return 0ULL;
    return kont_lazy_slot_word(m->lazy_oc, layer, expert);
}

uint64_t kont_model_lazy_stat_field(const kont_model_t *m, uint32_t field_id) {
    if (!m || !m->lazy_oc) return 0ULL;
    return kont_lazy_overclock_stat_field(m->lazy_oc, field_id);
}

uint64_t kont_model_lazy_expert_mmap_offset(const kont_model_t *m, uint32_t layer, uint32_t expert) {
    return kont_model_lazy_expert_segment_offset(m, layer, expert, 0u);
}

uint32_t kont_model_lazy_expert_segment_count(const kont_model_t *m, uint32_t layer, uint32_t expert) {
    const kont_lazy_expert_extents_t *ext = model_slot_extents(m, layer, expert);
    return ext ? ext->count : 0u;
}

uint64_t kont_model_lazy_expert_segment_offset(const kont_model_t *m,
                                               uint32_t layer, uint32_t expert, uint32_t seg) {
    const kont_lazy_expert_extents_t *ext = model_slot_extents(m, layer, expert);
    if (!ext || seg >= ext->count) return UINT64_MAX;
    return ext->off[seg];
}

uint64_t kont_model_lazy_expert_segment_len(const kont_model_t *m,
                                            uint32_t layer, uint32_t expert, uint32_t seg) {
    const kont_lazy_expert_extents_t *ext = model_slot_extents(m, layer, expert);
    if (!ext || seg >= ext->count) return 0ULL;
    return ext->len[seg];
}

uint64_t kont_model_lazy_resident_mmap_bytes(const kont_model_t *m) {
    if (!m || !m->mmap_base || m->mmap_size == 0u) return 0ULL;
    const uint64_t raw = kont_mincore_resident_bytes(m->mmap_base, m->mmap_size);
    if (!m->lazy_oc) return raw;
    /* Stage XIII XNU active-vs-reclaimable accounting: on unpressured Darwin XNU,
     * clean file-backed pages stay in UBC `mincore()` after `MADV_DONTNEED` until VM
     * pressure; on Linux or pressured XNU, `raw` drops directly. `min(raw, peak - recl)`
     * tracks active non-reclaimable RSS while NEVER double-subtracting! */
    uint64_t peak = KONT_ATOMIC_LOAD(&m->lazy_oc->peak_mincore_bytes, memory_order_acquire);
    while (raw > peak) {
        if (KONT_ATOMIC_CAS_WEAK(&m->lazy_oc->peak_mincore_bytes, &peak, raw,
                                 memory_order_acq_rel, memory_order_acquire)) {
            peak = raw;
            break;
        }
    }
    const uint64_t recl = KONT_ATOMIC_LOAD(&m->lazy_oc->reclaimable_mmap_bytes, memory_order_acquire);
    const uint64_t bounded_active = (peak > recl) ? (peak - recl) : 0ULL;
    return (raw < bounded_active) ? raw : bounded_active;
}

void kont_model_lazy_wave_enter(kont_model_t *m, uint32_t layer,
                                const uint32_t *expert_ids, uint32_t n_ids) {
    if (!m || !m->lazy_oc || !expert_ids || n_ids == 0u) return;
    for (uint32_t i = 0u; i < n_ids; ++i) {
        const uint32_t e = expert_ids[i];
        (void)kont_lazy_record_slot_hits(m->lazy_oc, layer, e, 1ULL);
        if (kont_model_lazy_load_expert(m, layer, e) == 1) {
            (void)kont_model_lazy_pin_expert(m, layer, e);
        }
    }
}

void kont_model_lazy_wave_exit(kont_model_t *m, uint32_t layer,
                               const uint32_t *expert_ids, uint32_t n_ids) {
    if (!m || !m->lazy_oc || !expert_ids || n_ids == 0u) return;
    for (uint32_t i = 0u; i < n_ids; ++i) {
        (void)kont_model_lazy_unpin_expert(m, layer, expert_ids[i]);
    }
}

void kont_model_lazy_record_gpu_backing(kont_model_t *m,
                                        uint64_t zero_copy_bytes,
                                        uint64_t copied_bytes) {
    if (!m) return;
    m->gpu_zero_copy_moe_bytes = zero_copy_bytes;
    m->gpu_copied_moe_bytes    = copied_bytes;
    if (m->lazy_oc) {
        KONT_ATOMIC_STORE(&m->lazy_oc->gpu_zero_copy_moe_bytes, zero_copy_bytes, memory_order_release);
        KONT_ATOMIC_STORE(&m->lazy_oc->gpu_copied_moe_bytes,    copied_bytes,    memory_order_release);
    }
}

void kont_model_lazy_gpu_wave_retire(kont_model_t *m,
                                     uint64_t retired_epoch,
                                     const uint32_t *layer_counts,
                                     uint32_t n_layers, uint32_t n_experts,
                                     uint32_t counts_stride,
                                     uint32_t ls, uint32_t le) {
    if (!m || !m->lazy_oc) return;
    (void)kont_lazy_record_gpu_fence_wave(m->lazy_oc, retired_epoch);
    KONT_ATOMIC_FETCH_ADD(&m->lazy_oc->gpu_wave_retires, 1ULL, memory_order_relaxed);
    if (!layer_counts || n_layers == 0u || n_experts == 0u || counts_stride < n_experts) return;
    if (le == 0u || le > n_layers) le = n_layers;
    if (ls >= le) return;
    for (uint32_t l = ls; l < le; ++l) {
        const uint32_t *row = layer_counts + (size_t)l * (size_t)counts_stride;
        for (uint32_t e = 0u; e < n_experts; ++e) {
            if (row[e] > 0u) {
                (void)kont_lazy_record_slot_hits(m->lazy_oc, l, e, (uint64_t)row[e]);
                (void)kont_model_lazy_load_expert(m, l, e);
            }
        }
    }
}

uint64_t kont_model_lazy_slot_hits(const kont_model_t *m, uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc) return 0ULL;
    return kont_lazy_slot_hits(m->lazy_oc, layer, expert);
}

uint32_t kont_model_lazy_slot_in_hot_pool(const kont_model_t *m, uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc) return 0u;
    return kont_lazy_slot_in_hot_pool(m->lazy_oc, layer, expert);
}

int32_t kont_model_lazy_sync_hot_pool(kont_model_t *m) {
    if (!m || !m->lazy_oc) return 0;
    int32_t total_actions = 0;
    int32_t act = 0;
    uint32_t l = 0u, e = 0u;
    while (kont_lazy_hot_pool_sync_step(m->lazy_oc, &act, &l, &e) == 1) {
        const uint64_t idx = (uint64_t)l * (uint64_t)m->lazy_oc->n_experts + (uint64_t)e;
        if (act < 0) {
            hot_pool_free_slab_idx(m, idx);
        } else if (act > 0 && m->lazy_hot_pool_slabs && m->mmap_base && m->mmap_size > 0u) {
            const kont_lazy_expert_extents_t *ext = model_slot_extents(m, l, e);
            if (ext && kont_lazy_extents_all_in_bounds(ext, (uint64_t)m->mmap_size)) {
                uint64_t sum = 0ULL;
                for (uint32_t s = 0u; s < ext->count; ++s) sum += ext->len[s];
                if (sum > 0ULL && !m->lazy_hot_pool_slabs[idx]) {
                    void *buf = NULL;
                    size_t align = 16384u;
#if defined(__unix__) || defined(__APPLE__)
                    long ps = sysconf(_SC_PAGESIZE);
                    if (ps >= 4096L) align = (size_t)ps;
#endif
                    if (posix_memalign(&buf, align, ((size_t)sum + align - 1u) & ~(align - 1u)) == 0 && buf != NULL) {
                        uint8_t *dst = (uint8_t *)buf;
                        uint64_t cur = 0ULL;
                        for (uint32_t s = 0u; s < ext->count; ++s) {
                            memcpy(dst + cur, (const uint8_t *)m->mmap_base + ext->off[s], (size_t)ext->len[s]);
                            cur += ext->len[s];
                        }
                        m->lazy_hot_pool_slabs[idx]     = buf;
                        m->lazy_hot_pool_slab_lens[idx] = sum;
                    }
                }
            }
        }
        total_actions++;
    }
    return total_actions;
}

int32_t kont_model_lazy_hot_pool_verify_0ulp(const kont_model_t *m) {
    if (!m || !m->lazy_oc) return 0;
    kont_lazy_overclock_stats_t st;
    kont_lazy_overclock_get_stats(m->lazy_oc, &st);
    if (st.hot_pool_bytes > st.oc_lane_bytes[KONT_OC_AMX_PRETRANS]) return 0;
    const uint64_t total = (uint64_t)m->lazy_oc->n_layers * (uint64_t)m->lazy_oc->n_experts;
    uint32_t checked = 0u;
    for (uint64_t i = 0ULL; i < total; ++i) {
        if (m->lazy_oc->hot_pool_flags[i] == 0u) continue;
        checked++;
        if (m->mmap_base && m->mmap_size > 0u && m->lazy_hot_pool_slabs && m->lazy_hot_pool_slabs[i]) {
            const uint32_t l = (uint32_t)(i / m->lazy_oc->n_experts);
            const uint32_t e = (uint32_t)(i % m->lazy_oc->n_experts);
            const kont_lazy_expert_extents_t *ext = model_slot_extents(m, l, e);
            if (!ext || !kont_lazy_extents_all_in_bounds(ext, (uint64_t)m->mmap_size)) return 0;
            const uint8_t *slab = (const uint8_t *)m->lazy_hot_pool_slabs[i];
            uint64_t cur = 0ULL;
            for (uint32_t s = 0u; s < ext->count; ++s) {
                if (cur + ext->len[s] > m->lazy_hot_pool_slab_lens[i]) return 0;
                if (memcmp(slab + cur, (const uint8_t *)m->mmap_base + ext->off[s], (size_t)ext->len[s]) != 0) {
                    return 0;
                }
                cur += ext->len[s];
            }
        }
    }
    return (checked == st.hot_pool_slots) ? 1 : 0;
}

static uint64_t lazy_slab_fnv64(const uint8_t *p, uint64_t n) {
    uint64_t h = 14695981039346656037ULL;
    for (uint64_t i = 0ULL; i < n; ++i) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

uint64_t kont_model_lazy_expert_slab_bytes(const kont_model_t *m,
                                           uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc || !m->mmap_base || m->mmap_size == 0u) return 0ULL;
    const kont_lazy_expert_extents_t *ext = model_slot_extents(m, layer, expert);
    if (!ext || !kont_lazy_extents_all_in_bounds(ext, (uint64_t)m->mmap_size)) return 0ULL;
    uint64_t sum = 0ULL;
    for (uint32_t s = 0u; s < ext->count; ++s) {
        if (sum > UINT64_MAX - ext->len[s]) return 0ULL;
        sum += ext->len[s];
    }
    return sum;
}

int32_t kont_model_lazy_export_expert_to_addr(const kont_model_t *m,
                                              uint32_t layer, uint32_t expert,
                                              uint64_t dst_addr, uint64_t dst_cap,
                                              uint64_t *out_bytes, uint64_t *out_digest) {
    if (out_bytes)  *out_bytes  = 0ULL;
    if (out_digest) *out_digest = 0ULL;
    if (!m || !m->lazy_oc || dst_addr == 0ULL || !out_bytes || !out_digest) return 0;
    if (layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const uint64_t sum = kont_model_lazy_expert_slab_bytes(m, layer, expert);
    if (sum == 0ULL || sum > dst_cap) return 0;
    uint8_t *dst = (uint8_t *)(uintptr_t)dst_addr;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    if (m->lazy_hot_pool_slabs && m->lazy_hot_pool_slabs[idx] &&
        m->lazy_hot_pool_slab_lens && m->lazy_hot_pool_slab_lens[idx] == sum) {
        memcpy(dst, m->lazy_hot_pool_slabs[idx], (size_t)sum);
    } else {
        const kont_lazy_expert_extents_t *ext = model_slot_extents(m, layer, expert);
        if (!ext || !kont_lazy_extents_all_in_bounds(ext, (uint64_t)m->mmap_size)) return 0;
        uint64_t cur = 0ULL;
        for (uint32_t s = 0u; s < ext->count; ++s) {
            memcpy(dst + cur, (const uint8_t *)m->mmap_base + ext->off[s], (size_t)ext->len[s]);
            cur += ext->len[s];
        }
    }
    *out_bytes  = sum;
    *out_digest = lazy_slab_fnv64(dst, sum);
    return 1;
}

int32_t kont_model_lazy_import_expert_from_addr(kont_model_t *m,
                                                uint32_t layer, uint32_t expert,
                                                uint64_t src_addr, uint64_t src_len,
                                                uint64_t expected_digest) {
    if (!m || !m->lazy_oc || src_addr == 0ULL || src_len == 0ULL) return 0;
    if (layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const uint64_t expect_len = kont_model_lazy_expert_slab_bytes(m, layer, expert);
    if (expect_len == 0ULL || src_len != expect_len) return 0;
    const uint8_t *src = (const uint8_t *)(uintptr_t)src_addr;
    const uint64_t actual_digest = lazy_slab_fnv64(src, src_len);
    if (actual_digest != expected_digest) return 0;
    const kont_lazy_expert_extents_t *ext = model_slot_extents(m, layer, expert);
    if (!ext || !kont_lazy_extents_all_in_bounds(ext, (uint64_t)m->mmap_size)) return 0;
    uint64_t cur = 0ULL;
    for (uint32_t s = 0u; s < ext->count; ++s) {
        if (memcmp(src + cur, (const uint8_t *)m->mmap_base + ext->off[s], (size_t)ext->len[s]) != 0) {
            return 0;
        }
        cur += ext->len[s];
    }
    if (kont_model_lazy_load_expert(m, layer, expert) != 1) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    if (m->lazy_oc->hot_pool_flags && m->lazy_oc->hot_pool_flags[idx] == 0u &&
        m->lazy_hot_pool_slabs && m->lazy_hot_pool_slab_lens) {
        const uint64_t oc_amx = KONT_ATOMIC_LOAD(&m->lazy_oc->oc_lane_bytes[KONT_OC_AMX_PRETRANS], memory_order_acquire);
        const uint64_t hp_b   = KONT_ATOMIC_LOAD(&m->lazy_oc->hot_pool_bytes, memory_order_acquire);
        if (kont_lazy_slab_transfer_admissible(m->lazy_oc->expert_bytes, oc_amx, hp_b,
                                               expected_digest, actual_digest) == 1) {
            void *buf = NULL;
            size_t align = 16384u;
#if defined(__unix__) || defined(__APPLE__)
            long ps = sysconf(_SC_PAGESIZE);
            if (ps >= 4096L) align = (size_t)ps;
#endif
            if (posix_memalign(&buf, align, ((size_t)src_len + align - 1u) & ~(align - 1u)) == 0 && buf != NULL) {
                memcpy(buf, src, (size_t)src_len);
                m->lazy_hot_pool_slabs[idx]     = buf;
                m->lazy_hot_pool_slab_lens[idx] = src_len;
                m->lazy_oc->hot_pool_flags[idx] = 1u;
                KONT_ATOMIC_FETCH_ADD(&m->lazy_oc->hot_pool_slots, 1u, memory_order_acq_rel);
                KONT_ATOMIC_FETCH_ADD(&m->lazy_oc->hot_pool_bytes, m->lazy_oc->expert_bytes, memory_order_acq_rel);
                KONT_ATOMIC_FETCH_ADD(&m->lazy_oc->hot_pool_promotions, 1ULL, memory_order_relaxed);
                return 2;
            }
        }
    }
    return 1;
}

int32_t kont_model_lazy_resolve_expert_slab(const kont_model_t *m,
                                            uint32_t layer, uint32_t expert,
                                            const void **out_gate, const void **out_up,
                                            const void **out_down,
                                            uint64_t *out_gate_len, uint64_t *out_up_len,
                                            uint64_t *out_down_len) {
    if (!m || !m->lazy_oc || !m->lazy_oc->hot_pool_flags ||
        !m->lazy_hot_pool_slabs || !m->lazy_hot_pool_slab_lens) return 0;
    if (layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    if (m->lazy_oc->hot_pool_flags[idx] == 0u || !m->lazy_hot_pool_slabs[idx]) return 0;
    const kont_lazy_expert_extents_t *ext = model_slot_extents(m, layer, expert);
    if (!ext || ext->count != 3u) return 0;
    const uint64_t slen = m->lazy_hot_pool_slab_lens[idx];
    if (kont_lazy_tier1_offsets_ok(ext->len[0], ext->len[1], ext->len[2], slen) != 1) return 0;
    const uint8_t *base = (const uint8_t *)m->lazy_hot_pool_slabs[idx];
    if (out_gate)     *out_gate     = (const void *)base;
    if (out_up)       *out_up       = (const void *)(base + ext->len[0]);
    if (out_down)     *out_down     = (const void *)(base + ext->len[0] + ext->len[1]);
    if (out_gate_len) *out_gate_len = ext->len[0];
    if (out_up_len)   *out_up_len   = ext->len[1];
    if (out_down_len) *out_down_len = ext->len[2];
    KONT_ATOMIC_FETCH_ADD(&((kont_model_t *)m)->lazy_oc->hot_pool_dispatch_hits, 1ULL, memory_order_relaxed);
    return 1;
}

int32_t kont_model_lazy_export_expert_slab_bytes(const kont_model_t *m,
                                                 uint32_t layer, uint32_t expert,
                                                 uint8_t *dst_buf, uint64_t dst_cap,
                                                 uint64_t *out_bytes, uint64_t *out_digest) {
    if (!dst_buf) return 0;
    return kont_model_lazy_export_expert_to_addr(
        m, layer, expert, (uint64_t)(uintptr_t)dst_buf, dst_cap, out_bytes, out_digest);
}

int32_t kont_model_lazy_import_expert_slab_bytes(kont_model_t *m,
                                                 uint32_t layer, uint32_t expert,
                                                 const uint8_t *src_buf, uint64_t src_len,
                                                 uint64_t expected_digest) {
    if (!src_buf) return 0;
    return kont_model_lazy_import_expert_from_addr(
        m, layer, expert, (uint64_t)(uintptr_t)src_buf, src_len, expected_digest);
}

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
extern int32_t kont_metal_verify_nocopy_ptr(void *ptr, uint64_t aligned_len);
#endif

int32_t kont_model_lazy_hot_slab_metal_nocopy_ok(const kont_model_t *m,
                                                 uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc || !m->lazy_oc->hot_pool_flags ||
        !m->lazy_hot_pool_slabs || !m->lazy_hot_pool_slab_lens) return 0;
    if (layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    if (m->lazy_oc->hot_pool_flags[idx] == 0u || !m->lazy_hot_pool_slabs[idx]) return 0;
    uint64_t align = 16384ULL;
#if defined(__unix__) || defined(__APPLE__)
    long ps = sysconf(_SC_PAGESIZE);
    if (ps >= 4096L) align = (uint64_t)ps;
#endif
    const uint64_t slen = m->lazy_hot_pool_slab_lens[idx];
    const uint64_t aligned_len = (slen + align - 1ULL) & ~(align - 1ULL);
    if ((((uintptr_t)m->lazy_hot_pool_slabs[idx]) & (uintptr_t)(align - 1ULL)) != 0u) return 0;
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    return kont_metal_verify_nocopy_ptr(m->lazy_hot_pool_slabs[idx], aligned_len);
#else
    (void)aligned_len;
    return 1;
#endif
}

uint64_t kont_model_lazy_set_cooldown_epochs(kont_model_t *m, uint64_t new_cooldown) {
    if (!m || !m->lazy_oc) return 0ULL;
    return kont_lazy_set_cooldown_epochs(m->lazy_oc, new_cooldown);
}

uint64_t kont_model_lazy_get_cooldown_epochs(const kont_model_t *m) {
    if (!m || !m->lazy_oc) return 0ULL;
    return kont_lazy_get_cooldown_epochs(m->lazy_oc);
}
