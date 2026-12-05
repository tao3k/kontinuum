/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 16 (ADR-0074): Live Model Emergent Physical Floor Introspection &
 * Physical `mmap` (`F_RDADVISE` / `MADV_WILLNEED` / `MADV_DONTNEED`) C4 Lazy
 * Expert Loader Binding (`csrc/core/lazy_expert_model.c`).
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
        /* Q4_0 split-SoA: 18 bytes per 32-element block */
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

int32_t kont_model_compute_physical_floor(const kont_model_t *m,
                                          uint32_t rolling_window_layers,
                                          uint32_t active_batch_cap,
                                          kont_physical_floor_report_t *out) {
    if (!m || !out || m->n_layers == 0u) return -1;
    const uint64_t H = (uint64_t)m->hidden_dim;
    const uint64_t V = (uint64_t)m->vocab_size;
    const uint64_t F = (uint64_t)m->ffn_dim;
    const uint64_t E = (uint64_t)m->n_routed_experts;
    const uint64_t EF = (uint64_t)m->moe_ffn_dim;
    const uint64_t SF = (uint64_t)m->shared_ffn_dim;

    uint64_t embed_head = tensor_physical_bytes(&m->wt_tok_embed, m->tok_embed,
                                                m->tok_embed_f16, m->tok_embed_q4, V, H);
    if (!m->tie_word_embeddings) {
        embed_head += tensor_physical_bytes(&m->wt_lm_head, m->lm_head,
                                            m->lm_head_f16, m->lm_head_q4, V, H);
    }
    embed_head += vec_f32_bytes(m->rms_final, H);

    uint64_t spine_bytes = 0ULL;
    uint64_t routed_bytes = 0ULL;

    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const uint64_t hd_l  = (uint64_t)kont_model_layer_head_dim(m, l);
        const uint64_t qd_l  = (uint64_t)kont_model_layer_q_dim(m, l);
        const uint64_t kvd_l = (uint64_t)kont_model_layer_kv_dim(m, l);

        /* Layer norms */
        spine_bytes += vec_f32_bytes(lw->rms_att, H);
        spine_bytes += vec_f32_bytes(lw->rms_ffn, H);
        spine_bytes += vec_f32_bytes(lw->post_att_norm, H);
        spine_bytes += vec_f32_bytes(lw->post_ffn_norm, H);
        spine_bytes += vec_f32_bytes(lw->q_norm, hd_l);
        spine_bytes += vec_f32_bytes(lw->k_norm, hd_l);
        spine_bytes += vec_f32_bytes(lw->v_norm, hd_l);

        /* Attention / MLA / SSM spine projections */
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
            /* MoE router & shared FFN belong to resident spine; routed experts are lazy-streamable! */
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
            /* Dense FFN belongs to layer spine (squeezable via rolling_window_layers). */
            spine_bytes += tensor_physical_bytes(&lw->wt_gate, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, F, H);
            spine_bytes += tensor_physical_bytes(&lw->wt_up,   lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   F, H);
            spine_bytes += tensor_physical_bytes(&lw->wt_down, lw->w_down, lw->w_down_f16, lw->w_down_q4, H, F);
        }
    }

    const uint64_t bcap = (active_batch_cap > 0u) ? (uint64_t)active_batch_cap : 1ULL;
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

void kont_model_detach_lazy_overclock(kont_model_t *m) {
    if (!m) return;
    if (m->lazy_oc) {
        kont_lazy_overclock_destroy(m->lazy_oc);
        m->lazy_oc = NULL;
    }
    free(m->lazy_expert_offsets);
    m->lazy_expert_offsets = NULL;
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
    uint64_t *offs = (uint64_t *)malloc((size_t)total * sizeof(uint64_t));
    if (!offs) {
        kont_lazy_overclock_destroy(ctx);
        return -1;
    }
    for (uint64_t i = 0ULL; i < total; ++i) offs[i] = UINT64_MAX;

    /* Map physical mmap byte offsets for each `(layer, expert)` (or dense layer) so
     * load/unload issue real Darwin `F_RDADVISE` / `MADV_WILLNEED` and `MADV_DONTNEED`. */
    if (m->mmap_base && m->mmap_size > 0u) {
        for (uint32_t l = 0u; l < m->n_layers; ++l) {
            const kont_layer_weights_t *lw = &m->layers[l];
            if (m->n_routed_experts > 0u) {
                const uint8_t *base_ptr = NULL;
                uint64_t exp_stride = 0ULL;
                if (lw->wt_moe_gate.data && lw->wt_moe_gate.byte_len > 0u) {
                    base_ptr   = (const uint8_t *)lw->wt_moe_gate.data;
                    exp_stride = (uint64_t)lw->wt_moe_gate.byte_len / (uint64_t)n_slots;
                } else if (lw->moe_w_gate) {
                    base_ptr   = (const uint8_t *)lw->moe_w_gate;
                    exp_stride = (uint64_t)m->moe_ffn_dim * (uint64_t)m->hidden_dim * (uint64_t)sizeof(float);
                }
                if (base_ptr && exp_stride > 0ULL) {
                    for (uint32_t e = 0u; e < n_slots; ++e) {
                        offs[(uint64_t)l * n_slots + e] =
                            ptr_to_mmap_offset(m, base_ptr + (uint64_t)e * exp_stride, exp_stride);
                    }
                }
            } else {
                const void *p = lw->wt_gate.data ? lw->wt_gate.data : (const void *)lw->w_gate;
                uint64_t len  = lw->wt_gate.data ? (uint64_t)lw->wt_gate.byte_len
                                                 : (uint64_t)m->ffn_dim * (uint64_t)m->hidden_dim * (uint64_t)sizeof(float);
                offs[(uint64_t)l] = ptr_to_mmap_offset(m, p, len);
            }
        }
    }

    int fd = -1;
#if defined(__unix__) || defined(__APPLE__)
    if (m->source_path && m->source_path[0] != '\0') {
        fd = open(m->source_path, O_RDONLY);
    }
#endif
    m->lazy_oc             = ctx;
    m->lazy_expert_offsets = offs;
    m->lazy_expert_span    = slot_bytes;
    m->lazy_mmap_fd        = fd;
    m->lazy_mmap_fd_open   = (fd >= 0) ? 1u : 0u;
    return 0;
}

int32_t kont_model_lazy_set_c4_rank(kont_model_t *m, uint32_t layer, uint32_t expert, uint32_t c4_rank) {
    if (!m || !m->lazy_oc) return -1;
    return kont_lazy_set_c4_rank(m->lazy_oc, layer, expert, c4_rank);
}

int32_t kont_model_lazy_load_expert(kont_model_t *m, uint32_t layer, uint32_t expert) {
    if (!m || !m->lazy_oc || layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    const uint64_t off = m->lazy_expert_offsets ? m->lazy_expert_offsets[idx] : UINT64_MAX;
    void *base = (off != UINT64_MAX && kont_lazy_mmap_range_ok(off, m->lazy_oc->expert_bytes, (uint64_t)m->mmap_size))
                     ? m->mmap_base : NULL;
    int fd = (base && m->lazy_mmap_fd_open) ? m->lazy_mmap_fd : -1;
    return kont_lazy_load_expert(m->lazy_oc, layer, expert, fd, base, base ? off : 0ULL);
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
    return kont_lazy_begin_drain_c4_packed(m->lazy_oc, emergency_crit);
}

int32_t kont_model_lazy_complete_drain_qsbr(kont_model_t *m,
                                            uint32_t layer, uint32_t expert,
                                            uint64_t cpu_safe_epoch,
                                            uint64_t gpu_fence_epoch,
                                            uint64_t min_parked_epoch,
                                            int32_t export_to_warm) {
    if (!m || !m->lazy_oc || layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert;
    const uint64_t off = m->lazy_expert_offsets ? m->lazy_expert_offsets[idx] : UINT64_MAX;
    void *base = (off != UINT64_MAX && kont_lazy_mmap_range_ok(off, m->lazy_oc->expert_bytes, (uint64_t)m->mmap_size))
                     ? m->mmap_base : NULL;
    return kont_lazy_complete_drain_qsbr(m->lazy_oc, layer, expert,
                                         cpu_safe_epoch, gpu_fence_epoch, min_parked_epoch,
                                         export_to_warm, base, base ? off : 0ULL);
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
    if (!m || !m->lazy_oc || !m->lazy_expert_offsets ||
        layer >= m->lazy_oc->n_layers || expert >= m->lazy_oc->n_experts) {
        return UINT64_MAX;
    }
    return m->lazy_expert_offsets[(uint64_t)layer * (uint64_t)m->lazy_oc->n_experts + (uint64_t)expert];
}
