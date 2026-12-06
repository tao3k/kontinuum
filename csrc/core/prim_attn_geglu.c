/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-blind reusable C11 primitives:
 *   1. Per-layer Sliding Window Attention (SWA), heterogeneous global/local
 *      head_dim (up to 512), K=V reuse, per-layer RoPE theta/dim, and packed
 *      64B-aligned per-layer KV slab offsets.
 *   2. Exact overflow-free expf-based GeGLU tanh gated FFN activation.
 *   3. Optional 4-RMSNorm sandwich (post-attention & post-FFN) and per-head
 *      V-RMSNorm allocation/configuration helpers.
 */

#include "kont_internal.h"
#include "kont_lazy_expert_overclock.h"
#include "kont_activation_neon.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static uint64_t prim_splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static float *prim_alloc_seeded_f32(size_t count, float scale, uint64_t *rng) {
    float *p = kont_alloc_aligned_f32(count);
    if (!p) return NULL;
    for (size_t i = 0u; i < count; ++i) {
        uint32_t r = (uint32_t)(prim_splitmix64(rng) >> 40);
        float u = ((float)r / 16777216.0f) * 2.0f - 1.0f;
        p[i] = u * scale;
    }
    return p;
}

static float *prim_alloc_norm_f32(size_t count, uint32_t seed_non_unit, uint64_t *rng) {
    float *p = kont_alloc_aligned_f32(count);
    if (!p) return NULL;
    if (seed_non_unit == 0u) {
        for (size_t i = 0u; i < count; ++i) p[i] = 1.0f;
    } else {
        for (size_t i = 0u; i < count; ++i) {
            uint32_t r = (uint32_t)(prim_splitmix64(rng) >> 40);
            float u = (float)r / 16777216.0f;
            p[i] = 0.85f + 0.30f * u;
        }
    }
    return p;
}

static inline int prim_layer_is_global_rope(const kont_model_t *m, uint32_t layer) {
    if (!m || !m->layer_attn_flags || layer >= m->n_layers) return 0;
    uint8_t f = m->layer_attn_flags[layer];
    if ((f & (uint8_t)KONT_ALAYER_GLOBAL) != 0u) return 1;
    if (m->sliding_window > 0u && (f & (uint8_t)KONT_ALAYER_SWA) == 0u) return 1;
    return 0;
}

/* =========================================================================
 * 1. Per-Layer Attention Geometry & RoPE Accessors
 * ========================================================================= */

uint32_t kont_model_layer_head_dim(const kont_model_t *m, uint32_t layer) {
    if (!m) return 0u;
    if (m->global_head_dim > 0u && m->layer_attn_flags && layer < m->n_layers &&
        (m->layer_attn_flags[layer] & (uint8_t)KONT_ALAYER_GLOBAL) != 0u) {
        return m->global_head_dim;
    }
    return m->head_dim;
}

uint32_t kont_model_layer_q_dim(const kont_model_t *m, uint32_t layer) {
    if (!m) return 0u;
    uint32_t hd = kont_model_layer_head_dim(m, layer);
    if (hd != m->head_dim) return m->n_heads * hd;
    return kont_model_q_dim(m);
}

uint32_t kont_model_layer_kv_dim(const kont_model_t *m, uint32_t layer) {
    if (!m) return 0u;
    uint32_t hd = kont_model_layer_head_dim(m, layer);
    if (hd != m->head_dim) return m->n_kv_heads * hd;
    return m->kv_dim;
}

uint32_t kont_model_max_head_dim(const kont_model_t *m) {
    if (!m) return 0u;
    return (m->global_head_dim > m->head_dim) ? m->global_head_dim : m->head_dim;
}

uint32_t kont_model_max_q_dim(const kont_model_t *m) {
    if (!m) return 0u;
    uint32_t mx = kont_model_q_dim(m);
    if (m->global_head_dim > 0u) {
        uint32_t gq = m->n_heads * m->global_head_dim;
        if (gq > mx) mx = gq;
    }
    return mx;
}

uint32_t kont_model_max_kv_dim(const kont_model_t *m) {
    if (!m) return 0u;
    uint32_t mx = m->kv_dim;
    if (m->global_head_dim > 0u) {
        uint32_t gkv = m->n_kv_heads * m->global_head_dim;
        if (gkv > mx) mx = gkv;
    }
    return mx;
}

uint32_t kont_model_layer_swa_window(const kont_model_t *m, uint32_t layer) {
    if (!m || m->sliding_window == 0u) return 0u;
    if (m->layer_attn_flags) {
        if (layer < m->n_layers &&
            (m->layer_attn_flags[layer] & (uint8_t)KONT_ALAYER_SWA) != 0u) {
            return m->sliding_window;
        }
        return 0u;
    }
    return m->sliding_window;
}

uint32_t kont_model_layer_k_eq_v(const kont_model_t *m, uint32_t layer) {
    if (!m) return 0u;
    if (m->layer_attn_flags) {
        return (layer < m->n_layers &&
                (m->layer_attn_flags[layer] & (uint8_t)KONT_ALAYER_K_EQ_V) != 0u) ? 1u : 0u;
    }
    return m->attention_k_eq_v ? 1u : 0u;
}

float kont_model_layer_rope_theta(const kont_model_t *m, uint32_t layer) {
    if (!m) return 10000.0f;
    if (m->global_rope_theta > 0.0f && prim_layer_is_global_rope(m, layer)) {
        return m->global_rope_theta;
    }
    return m->rope_theta;
}

uint32_t kont_model_layer_rope_dim(const kont_model_t *m, uint32_t layer) {
    if (!m) return 0u;
    if (m->global_rope_dim > 0u && prim_layer_is_global_rope(m, layer)) {
        return m->global_rope_dim;
    }
    return m->rope_dim;
}

/* =========================================================================
 * 2. Packed Heterogeneous GQA KV Slab Layout & Extended Field Cleanup
 * ========================================================================= */

int kont_model_recompute_gqa_slab_layout(kont_model_t *m) {
    if (!m || m->state_kind != (uint32_t)KONT_STATE_PAGED_KV ||
        m->n_layers == 0u || m->tokens_per_block == 0u) {
        return 0;
    }
    const uint32_t kv_dt = kont_model_kv_dtype(m);
    size_t *offs = (size_t *)calloc(m->n_layers, sizeof(size_t));
    if (!offs) return 0;

    size_t cursor = 0u;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const uint32_t kv_dim_l = kont_model_layer_kv_dim(m, l);
        const uint32_t slot_b   = kont_kv_slot_bytes(kv_dim_l, kv_dt);
        if (slot_b == 0u) {
            free(offs);
            return 0;
        }
        offs[l] = cursor;
        const size_t layer_b = (size_t)slot_b * (size_t)m->tokens_per_block;
        const size_t aligned = (layer_b + KONT_CACHELINE - 1u) & ~(size_t)(KONT_CACHELINE - 1u);
        if (aligned < layer_b || cursor > (size_t)UINT32_MAX - aligned) {
            free(offs);
            return 0;
        }
        cursor += aligned;
    }
    const size_t total = (cursor + KONT_CACHELINE - 1u) & ~(size_t)(KONT_CACHELINE - 1u);
    if (total == 0u || total > (size_t)UINT32_MAX) {
        free(offs);
        return 0;
    }
    free(m->layer_slab_offsets);
    m->layer_slab_offsets = offs;
    m->hybrid_slab_bytes  = total;
    return 1;
}

void kont_model_free_ext_fields(kont_model_t *m) {
    if (!m) return;
    if (m->layers) {
        for (uint32_t l = 0u; l < m->n_layers; ++l) {
            free(m->layers[l].post_att_norm);
            free(m->layers[l].post_ffn_norm);
            free(m->layers[l].v_norm);
            m->layers[l].post_att_norm = NULL;
            m->layers[l].post_ffn_norm = NULL;
            m->layers[l].v_norm        = NULL;
        }
    }
    free(m->layer_attn_flags);
    m->layer_attn_flags = NULL;
    kont_model_detach_lazy_overclock(m);
}

/* =========================================================================
 * 3. Exact Overflow-Free GeGLU (tanh approximation) Activation
 * ========================================================================= */

void kont_cpu_geglu_inplace_f32(float *hb, const float *hb2, size_t n) {
    if (!hb || !hb2 || n == 0u) return;
#if defined(KONT_ACT_HAS_NEON)
    kont_neon_geglu_inplace_f32(hb, hb2, n);
#else
    for (size_t i = 0u; i < n; ++i) {
        float g = hb[i];
        float z = 0.7978845608028654f * (g + 0.044715f * g * g * g);
        float th;
        if (z >= 0.0f) {
            float e = expf(-2.0f * z);
            th = (1.0f - e) / (1.0f + e);
        } else {
            float e = expf(2.0f * z);
            th = (e - 1.0f) / (e + 1.0f);
        }
        hb[i] = (0.5f * g * (1.0f + th)) * hb2[i];
    }
#endif
}

void kont_cpu_swiglu_inplace_f32(float *hb, const float *hb2, size_t n) {
    if (!hb || !hb2 || n == 0u) return;
#if defined(KONT_ACT_HAS_NEON)
    kont_neon_swiglu_inplace_f32(hb, hb2, n);
#else
    for (size_t i = 0u; i < n; ++i) {
        float g = hb[i];
        if (g >= 0.0f) {
            hb[i] = (g / (1.0f + expf(-g))) * hb2[i];
        } else {
            float e = expf(g);
            hb[i] = ((g * e) / (1.0f + e)) * hb2[i];
        }
    }
#endif
}

float kont_softcap_f32(float x, float cap) {
    if (cap <= 0.0f) return x;
    float z = x / cap;
    float th;
    if (z >= 0.0f) {
        float e = expf(-2.0f * z);
        th = (1.0f - e) / (1.0f + e);
    } else {
        float e = expf(2.0f * z);
        th = (e - 1.0f) / (e + 1.0f);
    }
    return cap * th;
}

void kont_cpu_scale_inplace_f32(float *x, size_t n, float scale) {
    if (!x || n == 0u) return;
#if defined(KONT_ACT_HAS_NEON)
    kont_neon_scale_inplace_f32(x, n, scale);
#else
    for (size_t i = 0u; i < n; ++i) {
        x[i] *= scale;
    }
#endif
}

void kont_cpu_softcap_inplace_f32(float *x, size_t n, float cap) {
    if (!x || n == 0u || cap <= 0.0f) return;
#if defined(KONT_ACT_HAS_NEON)
    kont_neon_softcap_inplace_f32(x, n, cap);
#else
    for (size_t i = 0u; i < n; ++i) {
        x[i] = kont_softcap_f32(x[i], cap);
    }
#endif
}

/* =========================================================================
 * 4. Public Model ABI Configuration & Query Entrypoints
 * ========================================================================= */

int32_t kont_model_set_ffn_act_kind(kont_model_t *model, uint32_t act_kind) {
    if (!model) return -1;
    if (act_kind != KONT_ACT_SWIGLU && act_kind != KONT_ACT_GEGLU_TANH) return -1;
    model->ffn_act_kind = act_kind;
    return 0;
}

uint32_t kont_model_ffn_act_kind(const kont_model_t *model) {
    return model ? model->ffn_act_kind : KONT_ACT_SWIGLU;
}

uint32_t kont_model_sliding_window(const kont_model_t *model) {
    return model ? model->sliding_window : 0u;
}

uint32_t kont_model_global_head_dim(const kont_model_t *model) {
    return model ? model->global_head_dim : 0u;
}

uint32_t kont_model_attention_k_eq_v(const kont_model_t *model) {
    return model ? model->attention_k_eq_v : 0u;
}

int32_t kont_model_configure_attn_geometry(kont_model_t *model,
                                           uint32_t sliding_window,
                                           uint32_t global_head_dim,
                                           uint32_t attention_k_eq_v,
                                           float global_rope_theta,
                                           uint32_t global_rope_dim,
                                           uint32_t global_period) {
    if (!model || model->n_layers == 0u || model->live_engines > 0u) return -1;
    if (global_head_dim > 512u) return -1;
    if (global_head_dim > 0u && ((global_head_dim & 31u) != 0u)) return -1;
    const uint32_t eff_global_hd = (global_head_dim > 0u) ? global_head_dim : model->head_dim;
    if (global_rope_dim > 0u && (((global_rope_dim & 1u) != 0u) || global_rope_dim > eff_global_hd)) {
        return -1;
    }

    uint8_t *flags = (uint8_t *)calloc(model->n_layers, sizeof(uint8_t));
    if (!flags) return -1;
    for (uint32_t l = 0u; l < model->n_layers; ++l) {
        uint8_t f = 0u;
        if (global_period > 0u) {
            if (((l + 1u) % global_period) == 0u) {
                if (global_head_dim > 0u) f |= (uint8_t)KONT_ALAYER_GLOBAL;
                if (attention_k_eq_v)     f |= (uint8_t)KONT_ALAYER_K_EQ_V;
            } else {
                if (sliding_window > 0u)  f |= (uint8_t)KONT_ALAYER_SWA;
            }
        } else {
            if (sliding_window > 0u)  f |= (uint8_t)KONT_ALAYER_SWA;
            if (global_head_dim > 0u) f |= (uint8_t)KONT_ALAYER_GLOBAL;
            if (attention_k_eq_v)     f |= (uint8_t)KONT_ALAYER_K_EQ_V;
        }
        flags[l] = f;
    }

    if (global_head_dim > 0u && global_head_dim != model->head_dim &&
        model->weight_dtype == (uint32_t)KONT_DTYPE_F32 && !model->mmap_base && model->layers) {
        const uint32_t H = model->hidden_dim;
        const uint32_t hd_l = global_head_dim;
        const uint32_t q_dim_l = model->n_heads * hd_l;
        const uint32_t kv_dim_l = model->n_kv_heads * hd_l;
        const float s_h = 0.5f / sqrtf((float)H);
        const float s_q = 0.5f / sqrtf((float)q_dim_l);

        for (uint32_t l = 0u; l < model->n_layers; ++l) {
            if ((flags[l] & (uint8_t)KONT_ALAYER_GLOBAL) == 0u) continue;
            kont_layer_weights_t *lw = &model->layers[l];
            const int is_kev = ((flags[l] & (uint8_t)KONT_ALAYER_K_EQ_V) != 0u);
            uint64_t rng = 0x5013A77100000001ULL ^ ((uint64_t)l * 0x9e3779b97f4a7c15ULL);

            float *nwq = prim_alloc_seeded_f32((size_t)q_dim_l * H, s_h, &rng);
            float *nwk = prim_alloc_seeded_f32((size_t)kv_dim_l * H, s_h, &rng);
            float *nwv = is_kev ? NULL : prim_alloc_seeded_f32((size_t)kv_dim_l * H, s_h, &rng);
            float *nwo = prim_alloc_seeded_f32((size_t)H * q_dim_l, s_q, &rng);
            float *nqn = model->has_qk_norm ? prim_alloc_norm_f32(hd_l, 0u, &rng) : NULL;
            float *nkn = model->has_qk_norm ? prim_alloc_norm_f32(hd_l, 0u, &rng) : NULL;
            float *nvn = lw->v_norm ? prim_alloc_norm_f32(hd_l, 0u, &rng) : NULL;

            if (!nwq || !nwk || (!is_kev && !nwv) || !nwo ||
                (model->has_qk_norm && (!nqn || !nkn)) || (lw->v_norm && !nvn)) {
                free(nwq); free(nwk); free(nwv); free(nwo);
                free(nqn); free(nkn); free(nvn);
                free(flags);
                return -1;
            }
            free(lw->wq); lw->wq = nwq;
            free(lw->wk); lw->wk = nwk;
            free(lw->wv); lw->wv = nwv;
            free(lw->wo); lw->wo = nwo;
            if (model->has_qk_norm) {
                free(lw->q_norm); lw->q_norm = nqn;
                free(lw->k_norm); lw->k_norm = nkn;
            }
            if (lw->v_norm) {
                free(lw->v_norm); lw->v_norm = nvn;
            }
        }
    }

    free(model->layer_attn_flags);
    model->layer_attn_flags  = flags;
    model->sliding_window    = sliding_window;
    model->global_head_dim   = global_head_dim;
    model->attention_k_eq_v  = attention_k_eq_v ? 1u : 0u;
    model->global_rope_theta = global_rope_theta;
    model->global_rope_dim   = global_rope_dim;

    if (model->state_kind == (uint32_t)KONT_STATE_PAGED_KV) {
        if (global_head_dim > 0u) {
            if (!kont_model_recompute_gqa_slab_layout(model)) return -1;
        } else if (model->layer_slab_offsets) {
            free(model->layer_slab_offsets);
            model->layer_slab_offsets = NULL;
            model->hybrid_slab_bytes  = 0u;
        }
    }
    return 0;
}

int32_t kont_model_enable_sandwich_norms(kont_model_t *model, uint32_t seed_non_unit) {
    if (!model || !model->layers || model->n_layers == 0u ||
        model->hidden_dim == 0u || model->live_engines > 0u) {
        return -1;
    }
    const uint32_t H = model->hidden_dim;
    for (uint32_t l = 0u; l < model->n_layers; ++l) {
        kont_layer_weights_t *lw = &model->layers[l];
        uint64_t rng = 0x5A1D01C400000001ULL ^ ((uint64_t)(seed_non_unit + l) * 0x9e3779b97f4a7c15ULL);
        float *pa = prim_alloc_norm_f32(H, seed_non_unit, &rng);
        float *pf = prim_alloc_norm_f32(H, seed_non_unit, &rng);
        float *vn = NULL;
        if (model->has_qk_norm) {
            uint32_t hd_l = kont_model_layer_head_dim(model, l);
            vn = prim_alloc_norm_f32(hd_l, seed_non_unit, &rng);
        }
        if (!pa || !pf || (model->has_qk_norm && !vn)) {
            free(pa); free(pf); free(vn);
            return -1;
        }
        free(lw->post_att_norm); lw->post_att_norm = pa;
        free(lw->post_ffn_norm); lw->post_ffn_norm = pf;
        if (model->has_qk_norm) {
            free(lw->v_norm); lw->v_norm = vn;
        }
    }
    return 0;
}

int32_t kont_model_set_scalar_controls(kont_model_t *model,
                                       float embed_scale,
                                       float attn_logit_softcap,
                                       float final_logit_softcap) {
    if (!model || model->live_engines > 0u) return -1;
    if (!isfinite(embed_scale) || embed_scale < 0.0f ||
        !isfinite(attn_logit_softcap) || attn_logit_softcap < 0.0f ||
        !isfinite(final_logit_softcap) || final_logit_softcap < 0.0f) {
        return -1;
    }
    model->embed_scale         = embed_scale;
    model->attn_logit_softcap  = attn_logit_softcap;
    model->final_logit_softcap = final_logit_softcap;
    return 0;
}

float kont_model_embed_scale(const kont_model_t *model) {
    return model ? model->embed_scale : 0.0f;
}

float kont_model_attn_logit_softcap(const kont_model_t *model) {
    return model ? model->attn_logit_softcap : 0.0f;
}

float kont_model_final_logit_softcap(const kont_model_t *model) {
    return model ? model->final_logit_softcap : 0.0f;
}
