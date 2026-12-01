/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Orthogonal Frontier Primitives (ADR-0019 & ADR-0020;
 * Quint Specs #27--#28; Lean Thms 90--99):
 *   - Multi-Head Latent Attention (MLA, `KONT_STATE_MLA_LATENT`) with Weight
 *     Absorption across `F32` / `F16` / Split-SoA `Q8_0` KV slabs.
 *   - Dynamic Sparse Attention (DSA) Top-K Latent Block Selection with
 *     deterministic sink-block (0) + active-tail retention (`mla_sparse_topk_blocks`).
 *   - 0-ULP Deterministic Sparse Mixture-of-Experts (MoE) supporting both
 *     Softmax and Sigmoid + Auxiliary-Free Expert-Bias routing, canonical
 *     tie-broken Top-K, rank-ordered SwiGLU experts, and optional Shared Expert,
 *     composable orthogonally with MLA, Sparse-MLA, or GQA (+ QK-Norm).
 *   - Native quantized `kont_weight_tensor_t` execution (`F32`, `F16`, `Q4_0`,
 *     `BF16`, `FP8_E4M3`, `Q8_0`, `Q4_K_M`, `Q6_K`) for zero-copy GGUF models.
 *
 * Zero hardcoded expert/rank/block stack limits: all routing, dequantization,
 * and sparse-block scratch arrays scale dynamically with model/sequence dims.
 */

#include "kont_internal.h"

#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint64_t mla_splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static float *mla_alloc_seeded(size_t count, float scale, uint64_t *rng) {
    float *p = kont_alloc_aligned_f32(count);
    if (!p) return NULL;
    for (size_t i = 0u; i < count; ++i) {
        uint32_t r = (uint32_t)(mla_splitmix64(rng) >> 40);
        float u = ((float)r / 16777216.0f) * 2.0f - 1.0f;
        p[i] = u * scale;
    }
    return p;
}

static float *mla_alloc_ones(size_t count) {
    float *p = kont_alloc_aligned_f32(count);
    if (!p) return NULL;
    for (size_t i = 0u; i < count; ++i) p[i] = 1.0f;
    return p;
}

static void free_wt(kont_weight_tensor_t *wt) {
    if (wt && wt->owned && wt->data) free((void *)wt->data);
    if (wt) memset(wt, 0, sizeof(*wt));
}

void kont_mla_moe_free_layer_weights(kont_layer_weights_t *lw) {
    if (!lw) return;
    free(lw->mla_w_q);         lw->mla_w_q         = NULL;
    free(lw->mla_w_dkv);       lw->mla_w_dkv       = NULL;
    free(lw->mla_kv_norm);     lw->mla_kv_norm     = NULL;
    free(lw->mla_w_kr);        lw->mla_w_kr        = NULL;
    free(lw->mla_w_uk);        lw->mla_w_uk        = NULL;
    free(lw->mla_w_uv);        lw->mla_w_uv        = NULL;
    free(lw->moe_router);      lw->moe_router      = NULL;
    free(lw->moe_router_bias); lw->moe_router_bias = NULL;
    free(lw->moe_w_gate);      lw->moe_w_gate      = NULL;
    free(lw->moe_w_up);        lw->moe_w_up        = NULL;
    free(lw->moe_w_down);      lw->moe_w_down      = NULL;
    free(lw->moe_sh_gate);     lw->moe_sh_gate     = NULL;
    free(lw->moe_sh_up);       lw->moe_sh_up       = NULL;
    free(lw->moe_sh_down);     lw->moe_sh_down     = NULL;
    free_wt(&lw->wt_mla_q);    free_wt(&lw->wt_mla_dkv); free_wt(&lw->wt_mla_kr);
    free_wt(&lw->wt_mla_uk);   free_wt(&lw->wt_mla_uv);
    free_wt(&lw->wt_moe_router);
    free_wt(&lw->wt_moe_gate); free_wt(&lw->wt_moe_up);  free_wt(&lw->wt_moe_down);
    free_wt(&lw->wt_moe_sh_gate); free_wt(&lw->wt_moe_sh_up); free_wt(&lw->wt_moe_sh_down);
}

static int alloc_layer_moe_or_dense(kont_layer_weights_t *lw,
                                    uint32_t hidden_dim, uint32_t ffn_nominal,
                                    uint32_t n_routed_experts, uint32_t moe_ffn_dim,
                                    uint32_t shared_ffn_dim,
                                    float s_h, float s_f, uint64_t *rng) {
    if (n_routed_experts > 0u) {
        lw->moe_router      = mla_alloc_seeded((size_t)n_routed_experts * hidden_dim, s_h, rng);
        lw->moe_router_bias = mla_alloc_seeded((size_t)n_routed_experts, 0.05f, rng);
        lw->moe_w_gate      = mla_alloc_seeded((size_t)n_routed_experts * moe_ffn_dim * hidden_dim, s_h, rng);
        lw->moe_w_up        = mla_alloc_seeded((size_t)n_routed_experts * moe_ffn_dim * hidden_dim, s_h, rng);
        lw->moe_w_down      = mla_alloc_seeded((size_t)n_routed_experts * hidden_dim * moe_ffn_dim, s_f, rng);
        if (!lw->moe_router || !lw->moe_router_bias ||
            !lw->moe_w_gate || !lw->moe_w_up || !lw->moe_w_down) {
            return 0;
        }
        if (shared_ffn_dim > 0u) {
            float s_sh = 0.5f / sqrtf((float)shared_ffn_dim);
            lw->moe_sh_gate = mla_alloc_seeded((size_t)shared_ffn_dim * hidden_dim, s_h, rng);
            lw->moe_sh_up   = mla_alloc_seeded((size_t)shared_ffn_dim * hidden_dim, s_h, rng);
            lw->moe_sh_down = mla_alloc_seeded((size_t)hidden_dim * shared_ffn_dim, s_sh, rng);
            if (!lw->moe_sh_gate || !lw->moe_sh_up || !lw->moe_sh_down) return 0;
        }
    } else {
        lw->w_gate = mla_alloc_seeded((size_t)ffn_nominal * hidden_dim, s_h, rng);
        lw->w_up   = mla_alloc_seeded((size_t)ffn_nominal * hidden_dim, s_h, rng);
        lw->w_down = mla_alloc_seeded((size_t)hidden_dim * ffn_nominal, s_f, rng);
        if (!lw->w_gate || !lw->w_up || !lw->w_down) return 0;
    }
    return 1;
}

kont_model_t *kont_model_create_mla_moe(uint32_t n_layers, uint32_t hidden_dim,
                                        uint32_t n_heads, uint32_t kv_lora_rank,
                                        uint32_t qk_nope_dim, uint32_t qk_rope_dim,
                                        uint32_t n_routed_experts, uint32_t n_experts_per_tok,
                                        uint32_t moe_ffn_dim, uint32_t shared_ffn_dim,
                                        uint32_t vocab_size, uint32_t tokens_per_block,
                                        uint64_t seed) {
    if (n_layers == 0u || hidden_dim == 0u || n_heads == 0u || (hidden_dim % n_heads) != 0u ||
        kv_lora_rank == 0u || qk_nope_dim == 0u || qk_rope_dim == 0u || (qk_rope_dim % 2u) != 0u ||
        vocab_size == 0u || tokens_per_block == 0u) {
        return NULL;
    }
    if (n_routed_experts > 0u) {
        if (n_experts_per_tok == 0u || n_experts_per_tok > n_routed_experts || moe_ffn_dim == 0u) {
            return NULL;
        }
    }

    uint32_t v_head_dim = hidden_dim / n_heads;
    uint32_t ffn_nominal = (moe_ffn_dim > 0u) ? moe_ffn_dim : (hidden_dim * 2u);
    kont_model_t *m = kont_alloc_empty_model(n_layers, hidden_dim, n_heads, n_heads,
                                             ffn_nominal, vocab_size, tokens_per_block);
    if (!m) return NULL;

    m->state_kind             = (uint32_t)KONT_STATE_MLA_LATENT;
    m->weight_dtype           = (uint32_t)KONT_DTYPE_F32;
    m->kv_dtype               = (uint32_t)KONT_DTYPE_F32;
    m->mla_kv_lora_rank       = kv_lora_rank;
    m->mla_qk_nope_dim        = qk_nope_dim;
    m->mla_qk_rope_dim        = qk_rope_dim;
    m->mla_v_head_dim         = v_head_dim;
    m->mla_latent_dim         = kv_lora_rank + qk_rope_dim;
    m->mla_sparse_topk_blocks = 0u;
    m->n_routed_experts       = n_routed_experts;
    m->n_experts_per_tok      = n_experts_per_tok;
    m->moe_ffn_dim            = moe_ffn_dim;
    m->shared_ffn_dim         = shared_ffn_dim;
    m->moe_norm_topk_prob     = 1u;
    m->moe_routing_kind       = (uint32_t)KONT_MOE_ROUTE_SOFTMAX;
    m->rope_neox              = 0u;
    m->rope_theta             = 10000.0f;
    snprintf(m->arch_name, sizeof(m->arch_name), "%s",
             (n_routed_experts > 0u) ? "mla-moe" : "mla-dense");

    uint64_t rng = seed ? seed : 0xA0180001ULL;
    float s_h  = 0.5f / sqrtf((float)hidden_dim);
    float s_r  = 0.5f / sqrtf((float)kv_lora_rank);
    float s_f  = 0.5f / sqrtf((float)ffn_nominal);
    uint32_t q_head_dim = qk_nope_dim + qk_rope_dim;

    m->tok_embed = mla_alloc_seeded((size_t)vocab_size * hidden_dim, s_h, &rng);
    m->rms_final = mla_alloc_ones(hidden_dim);
    m->lm_head   = mla_alloc_seeded((size_t)vocab_size * hidden_dim, s_h, &rng);
    if (!m->tok_embed || !m->rms_final || !m->lm_head) {
        kont_model_destroy(m);
        return NULL;
    }

    for (uint32_t l = 0u; l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att     = mla_alloc_ones(hidden_dim);
        lw->rms_ffn     = mla_alloc_ones(hidden_dim);
        lw->wo          = mla_alloc_seeded((size_t)hidden_dim * hidden_dim, s_h, &rng);
        lw->mla_w_q     = mla_alloc_seeded((size_t)n_heads * q_head_dim * hidden_dim, s_h, &rng);
        lw->mla_w_dkv   = mla_alloc_seeded((size_t)kv_lora_rank * hidden_dim, s_h, &rng);
        lw->mla_kv_norm = mla_alloc_ones(kv_lora_rank);
        lw->mla_w_kr    = mla_alloc_seeded((size_t)qk_rope_dim * hidden_dim, s_h, &rng);
        lw->mla_w_uk    = mla_alloc_seeded((size_t)n_heads * qk_nope_dim * kv_lora_rank, s_r, &rng);
        lw->mla_w_uv    = mla_alloc_seeded((size_t)n_heads * v_head_dim * kv_lora_rank, s_r, &rng);
        if (!lw->rms_att || !lw->rms_ffn || !lw->wo || !lw->mla_w_q || !lw->mla_w_dkv ||
            !lw->mla_kv_norm || !lw->mla_w_kr || !lw->mla_w_uk || !lw->mla_w_uv ||
            !alloc_layer_moe_or_dense(lw, hidden_dim, ffn_nominal, n_routed_experts,
                                      moe_ffn_dim, shared_ffn_dim, s_h, s_f, &rng)) {
            kont_model_destroy(m);
            return NULL;
        }
    }
    return m;
}

kont_model_t *kont_model_create_gqa_moe(uint32_t n_layers, uint32_t hidden_dim,
                                        uint32_t n_heads, uint32_t n_kv_heads,
                                        uint32_t has_qk_norm,
                                        uint32_t n_routed_experts, uint32_t n_experts_per_tok,
                                        uint32_t moe_ffn_dim, uint32_t shared_ffn_dim,
                                        uint32_t vocab_size, uint32_t tokens_per_block,
                                        uint64_t seed) {
    if (n_routed_experts == 0u || n_experts_per_tok == 0u ||
        n_experts_per_tok > n_routed_experts || moe_ffn_dim == 0u) {
        return NULL;
    }
    kont_model_t *m = kont_alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                             moe_ffn_dim, vocab_size, tokens_per_block);
    if (!m) return NULL;

    m->state_kind         = (uint32_t)KONT_STATE_PAGED_KV;
    m->weight_dtype       = (uint32_t)KONT_DTYPE_F32;
    m->kv_dtype           = (uint32_t)KONT_DTYPE_F32;
    m->has_qk_norm        = has_qk_norm ? 1u : 0u;
    m->n_routed_experts   = n_routed_experts;
    m->n_experts_per_tok  = n_experts_per_tok;
    m->moe_ffn_dim        = moe_ffn_dim;
    m->shared_ffn_dim     = shared_ffn_dim;
    m->moe_norm_topk_prob = 1u;
    m->moe_routing_kind   = (uint32_t)KONT_MOE_ROUTE_SOFTMAX;
    m->rope_neox          = 1u;
    m->rope_theta         = 10000.0f;
    snprintf(m->arch_name, sizeof(m->arch_name), "gqa-moe");

    uint64_t rng = seed ? seed : 0xA0180002ULL;
    float s_h = 0.5f / sqrtf((float)hidden_dim);
    float s_f = 0.5f / sqrtf((float)moe_ffn_dim);

    m->tok_embed = mla_alloc_seeded((size_t)vocab_size * hidden_dim, s_h, &rng);
    m->rms_final = mla_alloc_ones(hidden_dim);
    m->lm_head   = mla_alloc_seeded((size_t)vocab_size * hidden_dim, s_h, &rng);
    if (!m->tok_embed || !m->rms_final || !m->lm_head) {
        kont_model_destroy(m);
        return NULL;
    }

    for (uint32_t l = 0u; l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att = mla_alloc_ones(hidden_dim);
        lw->rms_ffn = mla_alloc_ones(hidden_dim);
        lw->wq      = mla_alloc_seeded((size_t)hidden_dim * hidden_dim, s_h, &rng);
        lw->wk      = mla_alloc_seeded((size_t)m->kv_dim * hidden_dim, s_h, &rng);
        lw->wv      = mla_alloc_seeded((size_t)m->kv_dim * hidden_dim, s_h, &rng);
        lw->wo      = mla_alloc_seeded((size_t)hidden_dim * hidden_dim, s_h, &rng);
        if (m->has_qk_norm) {
            lw->q_norm = mla_alloc_ones(m->head_dim);
            lw->k_norm = mla_alloc_ones(m->head_dim);
            if (!lw->q_norm || !lw->k_norm) {
                kont_model_destroy(m);
                return NULL;
            }
        }
        if (!lw->rms_att || !lw->rms_ffn || !lw->wq || !lw->wk || !lw->wv || !lw->wo ||
            !alloc_layer_moe_or_dense(lw, hidden_dim, moe_ffn_dim, n_routed_experts,
                                      moe_ffn_dim, shared_ffn_dim, s_h, s_f, &rng)) {
            kont_model_destroy(m);
            return NULL;
        }
    }
    return m;
}

/* =========================================================================
 * Deterministic 0-ULP Primitives + Universal Quantized Row Dequantization
 * ========================================================================= */

static inline float det_dot_f32(const float *a, const float *b, uint32_t n) {
    float acc = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) acc += a[i] * b[i];
    return acc;
}

static void det_rmsnorm_f32(const float *x, const float *w, float *out, uint32_t n, float eps) {
    float ss = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) ss += x[i] * x[i];
    float inv = 1.0f / sqrtf(ss / (float)n + eps);
    for (uint32_t i = 0u; i < n; ++i) out[i] = x[i] * inv * w[i];
}

static void det_dequant_wt_row(const kont_weight_tensor_t *wt, uint32_t row, float *dst, uint32_t cols) {
    if (wt->dtype == KONT_DTYPE_F32) {
        memcpy(dst, (const float *)wt->data + (size_t)row * cols, (size_t)cols * sizeof(float));
        return;
    }
    if (wt->dtype == KONT_DTYPE_Q4_0) {
        size_t qs_off = kont_q4_qs_bytes(wt->rows, cols);
        uint32_t nb = cols >> 5u;
        const uint32_t *qs = (const uint32_t *)wt->data + ((size_t)row * nb) * 4u;
        const uint16_t *sc = (const uint16_t *)((const uint8_t *)wt->data + qs_off) + (size_t)row * nb;
        for (uint32_t blk = 0u; blk < nb; ++blk) {
            float d = kont_f16_to_f32(sc[blk]);
            for (uint32_t wi = 0u; wi < 4u; ++wi) {
                uint32_t w = qs[(size_t)blk * 4u + wi];
                for (uint32_t ni = 0u; ni < 8u; ++ni) {
                    dst[blk * 32u + wi * 8u + ni] = (float)((int)((w >> (ni * 4u)) & 0xFu) - 8) * d;
                }
            }
        }
        return;
    }
    const kont_dtype_traits_t *tr = kont_dtype_traits(wt->dtype);
    if (!tr || !tr->dequant_row_f32 || tr->block_elems == 0u) {
        memset(dst, 0, (size_t)cols * sizeof(float));
        return;
    }
    size_t row_bytes = ((size_t)cols / (size_t)tr->block_elems) * (size_t)tr->block_bytes;
    tr->dequant_row_f32((const uint8_t *)wt->data + (size_t)row * row_bytes, dst, cols);
}

static void det_matvec_slice(float *y, const float *x, const float *w_f32,
                             const kont_weight_tensor_t *wt, uint32_t row_off,
                             uint32_t M, uint32_t K, float *row_buf) {
    if (wt && wt->data) {
        if (wt->dtype == KONT_DTYPE_F32) {
            const float *base = (const float *)wt->data + (size_t)row_off * K;
            for (uint32_t m = 0u; m < M; ++m) y[m] = det_dot_f32(x, base + (size_t)m * K, K);
            return;
        }
        for (uint32_t m = 0u; m < M; ++m) {
            det_dequant_wt_row(wt, row_off + m, row_buf, K);
            y[m] = det_dot_f32(x, row_buf, K);
        }
        return;
    }
    const float *base = w_f32 + (size_t)row_off * K;
    for (uint32_t m = 0u; m < M; ++m) y[m] = det_dot_f32(x, base + (size_t)m * K, K);
}

static void apply_rope_single_head(float *v, uint32_t dim, uint32_t pos, float theta, uint32_t neox) {
    uint32_t half = dim / 2u;
    for (uint32_t p = 0u; p < half; ++p) {
        float freq = 1.0f / powf(theta, (2.0f * (float)p) / (float)dim);
        float ang  = (float)pos * freq;
        float c = cosf(ang), s = sinf(ang);
        uint32_t i0 = neox ? p : (2u * p);
        uint32_t i1 = neox ? (p + half) : (2u * p + 1u);
        float x0 = v[i0], x1 = v[i1];
        v[i0] = x0 * c - x1 * s;
        v[i1] = x0 * s + x1 * c;
    }
}

/* =========================================================================
 * MLA Latent KV Slab Scatter & Read (`F32` / `F16` / Split-SoA `Q8_0`)
 * ========================================================================= */

static inline uint8_t *mla_slab_slot_ptr(const kont_model_t *m, const kont_arena_t *arena,
                                         int32_t block_id, uint32_t layer, uint32_t slot) {
    uint32_t kv_dt = kont_model_kv_dtype(m);
    size_t slot_b = (size_t)kont_mla_slot_bytes(m->mla_latent_dim, kv_dt);
    size_t layer_stride = (size_t)m->tokens_per_block * slot_b;
    return arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block
           + (size_t)layer * layer_stride + (size_t)slot * slot_b;
}

static void mla_store_latent_slot(const kont_model_t *m, const kont_arena_t *arena,
                                  int32_t block_id, uint32_t layer, uint32_t slot,
                                  const float *latent_vec) {
    uint32_t L = m->mla_latent_dim;
    uint32_t kv_dt = kont_model_kv_dtype(m);
    uint8_t *sp = mla_slab_slot_ptr(m, arena, block_id, layer, slot);
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        int8_t *qs = (int8_t *)sp;
        uint16_t *sc = (uint16_t *)(sp + (size_t)L);
        uint32_t ng = L >> 5u;
        for (uint32_t g = 0u; g < ng; ++g) {
            const float *src = latent_vec + (size_t)g * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(src[i]);
                if (a > amax) amax = a;
            }
            float d = amax / 127.0f;
            uint16_t dh = kont_pack_f16(d);
            sc[g] = dh;
            float df = kont_f16_to_f32(dh);
            float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                int q = (int)lrintf(src[i] * inv);
                if (q > 127) q = 127;
                if (q < -127) q = -127;
                qs[(size_t)g * 32u + i] = (int8_t)q;
            }
        }
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        uint16_t *dst = (uint16_t *)sp;
        for (uint32_t i = 0u; i < L; ++i) dst[i] = kont_pack_f16(latent_vec[i]);
    } else {
        memcpy(sp, latent_vec, (size_t)L * sizeof(float));
    }
}

static void mla_load_latent_slot(const kont_model_t *m, const kont_arena_t *arena,
                                 int32_t block_id, uint32_t layer, uint32_t slot,
                                 float *out_vec) {
    uint32_t L = m->mla_latent_dim;
    uint32_t kv_dt = kont_model_kv_dtype(m);
    const uint8_t *sp = mla_slab_slot_ptr(m, arena, block_id, layer, slot);
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        const int8_t *qs = (const int8_t *)sp;
        const uint16_t *sc = (const uint16_t *)(sp + (size_t)L);
        uint32_t ng = L >> 5u;
        for (uint32_t g = 0u; g < ng; ++g) {
            float d = kont_f16_to_f32(sc[g]);
            for (uint32_t i = 0u; i < 32u; ++i) {
                out_vec[(size_t)g * 32u + i] = (float)qs[(size_t)g * 32u + i] * d;
            }
        }
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        const uint16_t *src = (const uint16_t *)sp;
        for (uint32_t i = 0u; i < L; ++i) out_vec[i] = kont_f16_to_f32(src[i]);
    } else {
        memcpy(out_vec, sp, (size_t)L * sizeof(float));
    }
}

/* =========================================================================
 * Weight-Absorbed Dense & DSA Sparse-MLA Attention (Lean Thms 90, 95, 98)
 * ========================================================================= */

static void mla_attend_row_absorbed(const kont_model_t *m, const kont_layer_weights_t *lw,
                                    const kont_seq_t *seq, uint32_t layer, uint32_t pos,
                                    const float *q_row, float *out_row,
                                    float *tmp_qabs, float *tmp_lat, float *tmp_olat,
                                    float *row_buf, float *blk_scores, uint8_t *blk_sel) {
    const uint32_t n_h      = m->n_heads;
    const uint32_t r_kv     = m->mla_kv_lora_rank;
    const uint32_t d_np     = m->mla_qk_nope_dim;
    const uint32_t d_rp     = m->mla_qk_rope_dim;
    const uint32_t d_v      = m->mla_v_head_dim;
    const uint32_t q_hd     = d_np + d_rp;
    const uint32_t tpb      = m->tokens_per_block;
    const uint32_t n_blocks = (pos / tpb) + 1u;
    const uint32_t k_blk    = m->mla_sparse_topk_blocks;
    const int      sparse   = (k_blk >= 2u && n_blocks > k_blk) ? 1 : 0;
    const float    inv_sq   = 1.0f / sqrtf((float)q_hd);

    for (uint32_t h = 0u; h < n_h; ++h) {
        const float *q_nope = q_row + (size_t)h * q_hd;
        const float *q_pe   = q_nope + d_np;

        /* Absorb W_uk^T into q_nope once per query: q_abs[r] = sum_d W_uk[h*d_np+d, r] * q_nope[d] */
        memset(tmp_qabs, 0, (size_t)r_kv * sizeof(float));
        memset(tmp_olat, 0, (size_t)r_kv * sizeof(float));
        for (uint32_t d = 0u; d < d_np; ++d) {
            const float qd = q_nope[d];
            if (lw->wt_mla_uk.data) {
                det_dequant_wt_row(&lw->wt_mla_uk, h * d_np + d, row_buf, r_kv);
                for (uint32_t r = 0u; r < r_kv; ++r) tmp_qabs[r] += row_buf[r] * qd;
            } else {
                const float *wr = lw->mla_w_uk + (size_t)(h * d_np + d) * r_kv;
                for (uint32_t r = 0u; r < r_kv; ++r) tmp_qabs[r] += wr[r] * qd;
            }
        }

        if (sparse) {
            /* DSA Top-K Latent Block Selection: pin sink block 0 & active tail n_blocks - 1 */
            memset(blk_sel, 0, (size_t)n_blocks);
            blk_sel[0u] = 1u;
            blk_sel[n_blocks - 1u] = 1u;
            for (uint32_t blk = 1u; blk + 1u < n_blocks; ++blk) {
                mla_load_latent_slot(m, seq->arena, seq->block_ids[blk], layer, 0u, tmp_lat);
                blk_scores[blk] = (det_dot_f32(tmp_qabs, tmp_lat, r_kv) +
                                   det_dot_f32(q_pe, tmp_lat + r_kv, d_rp)) * inv_sq;
            }
            for (uint32_t pick = 0u; pick < k_blk - 2u; ++pick) {
                uint32_t best_b = 1u;
                float best_s = -FLT_MAX;
                int found = 0;
                for (uint32_t blk = 1u; blk + 1u < n_blocks; ++blk) {
                    if (blk_sel[blk]) continue;
                    float sc = blk_scores[blk];
                    if (!found || sc > best_s || (sc == best_s && blk < best_b)) {
                        best_s = sc;
                        best_b = blk;
                        found = 1;
                    }
                }
                if (found) blk_sel[best_b] = 1u;
            }
        }

        /* Single-pass canonical ascending block/slot online softmax in latent space */
        float m_max = -FLT_MAX;
        float l_sum = 0.0f;
        int first = 1;
        for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
            if (sparse && !blk_sel[blk]) continue;
            int32_t bid = seq->block_ids[blk];
            uint32_t sl_end = (blk + 1u == n_blocks) ? ((pos % tpb) + 1u) : tpb;
            for (uint32_t sl = 0u; sl < sl_end; ++sl) {
                mla_load_latent_slot(m, seq->arena, bid, layer, sl, tmp_lat);
                float sc = (det_dot_f32(tmp_qabs, tmp_lat, r_kv) +
                            det_dot_f32(q_pe, tmp_lat + r_kv, d_rp)) * inv_sq;
                float new_m = first ? sc : ((sc > m_max) ? sc : m_max);
                float alpha = first ? 0.0f : expf(m_max - new_m);
                float beta  = expf(sc - new_m);
                l_sum = l_sum * alpha + beta;
                for (uint32_t r = 0u; r < r_kv; ++r) {
                    tmp_olat[r] = tmp_olat[r] * alpha + beta * tmp_lat[r];
                }
                m_max = new_m;
                first = 0;
            }
        }
        float inv_l = (l_sum > 0.0f) ? (1.0f / l_sum) : 0.0f;
        for (uint32_t r = 0u; r < r_kv; ++r) tmp_olat[r] *= inv_l;

        /* Project latent output back once per query: o_h = W_uv_h * o_lat */
        det_matvec_slice(out_row + (size_t)h * d_v, tmp_olat,
                         lw->mla_w_uv, &lw->wt_mla_uv, h * d_v, d_v, r_kv, row_buf);
    }
}

/* Oracle check: verify Weight-Absorbed MLA equals Decompressed Full-KV MLA (Lean Thm 90). */
int32_t kont_mla_verify_absorbed_vs_decompressed(const kont_model_t *m) {
    if (!m || m->state_kind != (uint32_t)KONT_STATE_MLA_LATENT || m->n_layers == 0u) return 0;
    const uint32_t H    = m->hidden_dim;
    const uint32_t n_h  = m->n_heads;
    const uint32_t r_kv = m->mla_kv_lora_rank;
    const uint32_t d_np = m->mla_qk_nope_dim;
    const uint32_t d_rp = m->mla_qk_rope_dim;
    const uint32_t d_v  = m->mla_v_head_dim;
    const uint32_t q_hd = d_np + d_rp;
    const uint32_t L    = m->mla_latent_dim;
    const uint32_t seq_len = 9u;
    const uint32_t n_blocks = ((seq_len - 1u) / m->tokens_per_block) + 1u;
    const uint32_t rbuf_sz = (H > r_kv) ? H : r_kv;

    uint32_t bpb = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(8u, bpb);
    kont_seq_t *seq = arena ? kont_seq_create(arena, 8u) : NULL;
    float *q_row    = (float *)calloc((size_t)n_h * q_hd, sizeof(float));
    float *att_buf  = (float *)calloc(seq_len, sizeof(float));
    float *out_abs  = (float *)calloc(H, sizeof(float));
    float *out_ref  = (float *)calloc(H, sizeof(float));
    float *tmp_qabs = (float *)calloc(r_kv, sizeof(float));
    float *tmp_lat  = (float *)calloc(L, sizeof(float));
    float *tmp_olat = (float *)calloc(r_kv, sizeof(float));
    float *k_dec    = (float *)calloc(d_np, sizeof(float));
    float *v_dec    = (float *)calloc(d_v, sizeof(float));
    float *row_buf  = (float *)calloc(rbuf_sz, sizeof(float));
    float *x_tmp    = (float *)calloc(H, sizeof(float));
    float *blk_sc   = (float *)calloc(n_blocks, sizeof(float));
    uint8_t *blk_sl = (uint8_t *)calloc(n_blocks, sizeof(uint8_t));
    if (!arena || !seq || !q_row || !att_buf || !out_abs || !out_ref ||
        !tmp_qabs || !tmp_lat || !tmp_olat || !k_dec || !v_dec ||
        !row_buf || !x_tmp || !blk_sc || !blk_sl) {
        free(q_row); free(att_buf); free(out_abs); free(out_ref);
        free(tmp_qabs); free(tmp_lat); free(tmp_olat); free(k_dec); free(v_dec);
        free(row_buf); free(x_tmp); free(blk_sc); free(blk_sl);
        if (seq) (void)kont_seq_release_all(seq);
        if (arena) kont_arena_destroy(arena);
        return 0;
    }

    const kont_layer_weights_t *lw = &m->layers[0];
    for (uint32_t t = 0u; t < seq_len; ++t) {
        if (kont_seq_ensure_writable_block(seq, t / m->tokens_per_block) < 0) goto done_fail;
        uint32_t tid = t % m->vocab_size;
        if (m->wt_tok_embed.data) det_dequant_wt_row(&m->wt_tok_embed, tid, x_tmp, H);
        else memcpy(x_tmp, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
        det_matvec_slice(tmp_lat, x_tmp, lw->mla_w_dkv, &lw->wt_mla_dkv, 0u, r_kv, H, row_buf);
        det_rmsnorm_f32(tmp_lat, lw->mla_kv_norm, tmp_lat, r_kv, m->rms_eps);
        det_matvec_slice(tmp_lat + r_kv, x_tmp, lw->mla_w_kr, &lw->wt_mla_kr, 0u, d_rp, H, row_buf);
        apply_rope_single_head(tmp_lat + r_kv, d_rp, t, m->rope_theta, m->rope_neox);
        mla_store_latent_slot(m, arena, seq->block_ids[t / m->tokens_per_block], 0u, t % m->tokens_per_block, tmp_lat);
    }

    uint32_t qtid = 3u % m->vocab_size;
    if (m->wt_tok_embed.data) det_dequant_wt_row(&m->wt_tok_embed, qtid, x_tmp, H);
    else memcpy(x_tmp, m->tok_embed + (size_t)qtid * H, (size_t)H * sizeof(float));
    det_matvec_slice(q_row, x_tmp, lw->mla_w_q, &lw->wt_mla_q, 0u, n_h * q_hd, H, row_buf);
    for (uint32_t h = 0u; h < n_h; ++h) {
        apply_rope_single_head(q_row + (size_t)h * q_hd + d_np, d_rp, seq_len - 1u, m->rope_theta, m->rope_neox);
    }

    mla_attend_row_absorbed(m, lw, seq, 0u, seq_len - 1u, q_row, out_abs,
                            tmp_qabs, tmp_lat, tmp_olat, row_buf, blk_sc, blk_sl);

    const float inv_sq = 1.0f / sqrtf((float)q_hd);
    for (uint32_t h = 0u; h < n_h; ++h) {
        const float *q_nope = q_row + (size_t)h * q_hd;
        const float *q_pe   = q_nope + d_np;
        float max_s = -FLT_MAX;
        for (uint32_t t = 0u; t < seq_len; ++t) {
            mla_load_latent_slot(m, arena, seq->block_ids[t / m->tokens_per_block], 0u, t % m->tokens_per_block, tmp_lat);
            det_matvec_slice(k_dec, tmp_lat, lw->mla_w_uk, &lw->wt_mla_uk, h * d_np, d_np, r_kv, row_buf);
            float sc = (det_dot_f32(q_nope, k_dec, d_np) + det_dot_f32(q_pe, tmp_lat + r_kv, d_rp)) * inv_sq;
            att_buf[t] = sc;
            if (sc > max_s) max_s = sc;
        }
        float sum_e = 0.0f;
        for (uint32_t t = 0u; t < seq_len; ++t) { att_buf[t] = expf(att_buf[t] - max_s); sum_e += att_buf[t]; }
        float *oh = out_ref + (size_t)h * d_v;
        memset(oh, 0, (size_t)d_v * sizeof(float));
        for (uint32_t t = 0u; t < seq_len; ++t) {
            float w = att_buf[t] / sum_e;
            mla_load_latent_slot(m, arena, seq->block_ids[t / m->tokens_per_block], 0u, t % m->tokens_per_block, tmp_lat);
            det_matvec_slice(v_dec, tmp_lat, lw->mla_w_uv, &lw->wt_mla_uv, h * d_v, d_v, r_kv, row_buf);
            for (uint32_t d = 0u; d < d_v; ++d) oh[d] += w * v_dec[d];
        }
    }

    int ok = 1;
    for (uint32_t i = 0u; i < H; ++i) {
        if (fabsf(out_abs[i] - out_ref[i]) > 1e-4f) { ok = 0; break; }
    }
    free(q_row); free(att_buf); free(out_abs); free(out_ref);
    free(tmp_qabs); free(tmp_lat); free(tmp_olat); free(k_dec); free(v_dec);
    free(row_buf); free(x_tmp); free(blk_sc); free(blk_sl);
    (void)kont_seq_release_all(seq);
    if (kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_arena_destroy(arena);
    return ok;

done_fail:
    free(q_row); free(att_buf); free(out_abs); free(out_ref);
    free(tmp_qabs); free(tmp_lat); free(tmp_olat); free(k_dec); free(v_dec);
    free(row_buf); free(x_tmp); free(blk_sc); free(blk_sl);
    (void)kont_seq_release_all(seq);
    kont_arena_destroy(arena);
    return 0;
}

/* =========================================================================
 * 0-ULP Deterministic Sparse MoE FFN (Softmax & Sigmoid+Aux-Free Bias)
 * Supports arbitrary E, K, and quantized `kont_weight_tensor_t` experts.
 * ========================================================================= */

typedef struct {
    float    *probs;
    float    *sel_scores;
    uint32_t *top_e;
    float    *top_w;
    uint8_t  *used;
    float    *h1;
    float    *h2;
    float    *exp_y;
    float    *row_buf;
} moe_scratch_t;

static int moe_scratch_init(moe_scratch_t *sc, uint32_t E, uint32_t K, uint32_t max_f, uint32_t H) {
    memset(sc, 0, sizeof(*sc));
    uint32_t e_sz = (E > 0u) ? E : 1u;
    uint32_t k_sz = (K > 0u) ? K : 1u;
    uint32_t f_sz = (max_f > 0u) ? max_f : 1u;
    uint32_t r_sz = (H > f_sz) ? H : f_sz;
    sc->probs      = (float    *)calloc(e_sz, sizeof(float));
    sc->sel_scores = (float    *)calloc(e_sz, sizeof(float));
    sc->top_e      = (uint32_t *)calloc(k_sz, sizeof(uint32_t));
    sc->top_w      = (float    *)calloc(k_sz, sizeof(float));
    sc->used       = (uint8_t  *)calloc(e_sz, sizeof(uint8_t));
    sc->h1         = (float    *)calloc(f_sz, sizeof(float));
    sc->h2         = (float    *)calloc(f_sz, sizeof(float));
    sc->exp_y      = (float    *)calloc(H, sizeof(float));
    sc->row_buf    = (float    *)calloc(r_sz, sizeof(float));
    if (!sc->probs || !sc->sel_scores || !sc->top_e || !sc->top_w ||
        !sc->used || !sc->h1 || !sc->h2 || !sc->exp_y || !sc->row_buf) {
        free(sc->probs); free(sc->sel_scores); free(sc->top_e); free(sc->top_w);
        free(sc->used);  free(sc->h1);         free(sc->h2);    free(sc->exp_y);
        free(sc->row_buf);
        memset(sc, 0, sizeof(*sc));
        return 0;
    }
    return 1;
}

static void moe_scratch_free(moe_scratch_t *sc) {
    if (!sc) return;
    free(sc->probs); free(sc->sel_scores); free(sc->top_e); free(sc->top_w);
    free(sc->used);  free(sc->h1);         free(sc->h2);    free(sc->exp_y);
    free(sc->row_buf);
    memset(sc, 0, sizeof(*sc));
}

static void moe_ffn_row_f32(const kont_model_t *m, const kont_layer_weights_t *lw,
                            const float *x_in, float *y_out, moe_scratch_t *sc) {
    const uint32_t H = m->hidden_dim;
    const uint32_t E = m->n_routed_experts;
    const uint32_t K = m->n_experts_per_tok;
    const uint32_t F = m->moe_ffn_dim;

    /* 1. Router logits (supports F32 or typed wt_moe_router) -> Softmax OR Sigmoid+Bias */
    det_matvec_slice(sc->probs, x_in, lw->moe_router, &lw->wt_moe_router, 0u, E, H, sc->row_buf);
    if (m->moe_routing_kind == (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) {
        for (uint32_t e = 0u; e < E; ++e) {
            float prob = 1.0f / (1.0f + expf(-sc->probs[e]));
            float bias = lw->moe_router_bias ? lw->moe_router_bias[e] : 0.0f;
            sc->probs[e]      = prob;
            sc->sel_scores[e] = prob + bias;
        }
    } else {
        float max_r = -FLT_MAX;
        for (uint32_t e = 0u; e < E; ++e) if (sc->probs[e] > max_r) max_r = sc->probs[e];
        float sum_r = 0.0f;
        for (uint32_t e = 0u; e < E; ++e) {
            float p = expf(sc->probs[e] - max_r);
            sc->probs[e] = p;
            sum_r += p;
        }
        float inv_r = 1.0f / sum_r;
        for (uint32_t e = 0u; e < E; ++e) {
            sc->probs[e] *= inv_r;
            sc->sel_scores[e] = sc->probs[e];
        }
    }

    /* 2. Canonical tie-broken Top-K selection over arbitrary E and K */
    memset(sc->used, 0, (size_t)E);
    float top_sum = 0.0f;
    for (uint32_t k = 0u; k < K; ++k) {
        uint32_t best_e = 0u;
        float best_s = -FLT_MAX;
        int found = 0;
        for (uint32_t e = 0u; e < E; ++e) {
            if (sc->used[e]) continue;
            float s = sc->sel_scores[e];
            if (!found || s > best_s || (s == best_s && e < best_e)) {
                best_s = s;
                best_e = e;
                found = 1;
            }
        }
        sc->used[best_e] = 1u;
        sc->top_e[k] = best_e;
        sc->top_w[k] = sc->probs[best_e];
        top_sum += sc->probs[best_e];
    }
    if (m->moe_norm_topk_prob && top_sum > 0.0f) {
        float inv_top = 1.0f / top_sum;
        for (uint32_t k = 0u; k < K; ++k) sc->top_w[k] *= inv_top;
    }

    /* 3. Canonical ascending rank-order SwiGLU expert accumulation (0-ULP batch-invariant) */
    memset(y_out, 0, (size_t)H * sizeof(float));
    for (uint32_t k = 0u; k < K; ++k) {
        uint32_t e = sc->top_e[k];
        float w = sc->top_w[k];
        det_matvec_slice(sc->h1, x_in, lw->moe_w_gate, &lw->wt_moe_gate, e * F, F, H, sc->row_buf);
        det_matvec_slice(sc->h2, x_in, lw->moe_w_up,   &lw->wt_moe_up,   e * F, F, H, sc->row_buf);
        for (uint32_t i = 0u; i < F; ++i) {
            float g = sc->h1[i];
            sc->h1[i] = (g / (1.0f + expf(-g))) * sc->h2[i];
        }
        det_matvec_slice(sc->exp_y, sc->h1, lw->moe_w_down, &lw->wt_moe_down, e * H, H, F, sc->row_buf);
        for (uint32_t i = 0u; i < H; ++i) y_out[i] += w * sc->exp_y[i];
    }

    /* 4. Optional always-on Shared Expert */
    if (m->shared_ffn_dim > 0u &&
        ((lw->moe_sh_gate && lw->moe_sh_up && lw->moe_sh_down) ||
         (lw->wt_moe_sh_gate.data && lw->wt_moe_sh_up.data && lw->wt_moe_sh_down.data))) {
        uint32_t SF = m->shared_ffn_dim;
        det_matvec_slice(sc->h1, x_in, lw->moe_sh_gate, &lw->wt_moe_sh_gate, 0u, SF, H, sc->row_buf);
        det_matvec_slice(sc->h2, x_in, lw->moe_sh_up,   &lw->wt_moe_sh_up,   0u, SF, H, sc->row_buf);
        for (uint32_t i = 0u; i < SF; ++i) {
            float g = sc->h1[i];
            sc->h1[i] = (g / (1.0f + expf(-g))) * sc->h2[i];
        }
        det_matvec_slice(sc->exp_y, sc->h1, lw->moe_sh_down, &lw->wt_moe_sh_down, 0u, H, SF, sc->row_buf);
        for (uint32_t i = 0u; i < H; ++i) y_out[i] += sc->exp_y[i];
    }
}

/* Orthogonal CPU Sparse MoE FFN layer pass for GQA/Hybrid models (`cpu_kernels.c`). */
int32_t kont_cpu_moe_ffn_batch(const kont_model_t *m, const kont_layer_weights_t *lw,
                               const float *X_in, float *Y_out, uint32_t B) {
    if (!m || !lw || !X_in || !Y_out || B == 0u || m->n_routed_experts == 0u) return 0;
    const uint32_t max_f = (m->moe_ffn_dim > m->shared_ffn_dim) ? m->moe_ffn_dim : m->shared_ffn_dim;
    moe_scratch_t sc;
    if (!moe_scratch_init(&sc, m->n_routed_experts, m->n_experts_per_tok, max_f, m->hidden_dim)) {
        return 0;
    }
    const uint32_t H = m->hidden_dim;
    for (uint32_t b = 0u; b < B; ++b) {
        moe_ffn_row_f32(m, lw, X_in + (size_t)b * H, Y_out + (size_t)b * H, &sc);
    }
    moe_scratch_free(&sc);
    return 1;
}

/* =========================================================================
 * Complete 0-ULP CPU Batch Forward Pass for MLA / Sparse-MLA Models
 * ========================================================================= */

int32_t kont_cpu_mla_moe_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc,
                                    int32_t deterministic_gemm, int32_t compute_logits) {
    (void)deterministic_gemm;
    if (!m || !bc || bc->cur_batch == 0u || bc->cur_batch > bc->max_batch) return 0;
    if (!kont_batch_ctx_ensure_cpu_scratch(bc, m, compute_logits != 0)) return 0;

    const uint32_t B    = bc->cur_batch;
    const uint32_t H    = m->hidden_dim;
    const uint32_t V    = m->vocab_size;
    const uint32_t n_h  = m->n_heads;
    const uint32_t r_kv = m->mla_kv_lora_rank;
    const uint32_t d_np = m->mla_qk_nope_dim;
    const uint32_t d_rp = m->mla_qk_rope_dim;
    const uint32_t q_hd = d_np + d_rp;
    const uint32_t L    = m->mla_latent_dim;
    const uint32_t max_f = (m->moe_ffn_dim > m->shared_ffn_dim)
                         ? ((m->moe_ffn_dim > m->ffn_dim) ? m->moe_ffn_dim : m->ffn_dim)
                         : ((m->shared_ffn_dim > m->ffn_dim) ? m->shared_ffn_dim : m->ffn_dim);
    uint32_t rbuf_sz = H;
    if (max_f > rbuf_sz) rbuf_sz = max_f;
    if (r_kv  > rbuf_sz) rbuf_sz = r_kv;

    uint32_t max_blocks = 1u;
    for (uint32_t b = 0u; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (blk_idx + 1u > max_blocks) max_blocks = blk_idx + 1u;
        if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        float *xrow = bc->X + (size_t)b * H;
        if (m->wt_tok_embed.data) {
            det_dequant_wt_row(&m->wt_tok_embed, (uint32_t)tid, xrow, H);
        } else {
            memcpy(xrow, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
        }
    }

    float   *q_row    = (float   *)calloc((size_t)n_h * q_hd, sizeof(float));
    float   *tmp_qabs = (float   *)calloc((r_kv > 0u ? r_kv : 1u), sizeof(float));
    float   *tmp_lat  = (float   *)calloc((L > 0u ? L : 1u), sizeof(float));
    float   *tmp_olat = (float   *)calloc((r_kv > 0u ? r_kv : 1u), sizeof(float));
    float   *row_buf  = (float   *)calloc(rbuf_sz, sizeof(float));
    float   *blk_sc   = (float   *)calloc(max_blocks, sizeof(float));
    uint8_t *blk_sel  = (uint8_t *)calloc(max_blocks, sizeof(uint8_t));
    moe_scratch_t msc;
    if (!q_row || !tmp_qabs || !tmp_lat || !tmp_olat || !row_buf || !blk_sc || !blk_sel ||
        !moe_scratch_init(&msc, m->n_routed_experts, m->n_experts_per_tok, max_f, H)) {
        free(q_row); free(tmp_qabs); free(tmp_lat); free(tmp_olat);
        free(row_buf); free(blk_sc); free(blk_sel);
        moe_scratch_free(&msc);
        return 0;
    }

    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        for (uint32_t b = 0u; b < B; ++b) {
            float *x = bc->X + (size_t)b * H;
            float *xb = bc->XB + (size_t)b * H;
            float *xb2 = bc->XB2 + (size_t)b * H;
            uint32_t pos = bc->positions[b];
            kont_seq_t *seq = bc->seqs[b];

            /* 1. Attention RMSNorm + MLA Latent Compression & Scatter */
            det_rmsnorm_f32(x, lw->rms_att, xb, H, m->rms_eps);
            det_matvec_slice(q_row, xb, lw->mla_w_q, &lw->wt_mla_q, 0u, n_h * q_hd, H, row_buf);
            for (uint32_t h = 0u; h < n_h; ++h) {
                apply_rope_single_head(q_row + (size_t)h * q_hd + d_np, d_rp, pos, m->rope_theta, m->rope_neox);
            }
            det_matvec_slice(tmp_lat, xb, lw->mla_w_dkv, &lw->wt_mla_dkv, 0u, r_kv, H, row_buf);
            det_rmsnorm_f32(tmp_lat, lw->mla_kv_norm, tmp_lat, r_kv, m->rms_eps);
            det_matvec_slice(tmp_lat + r_kv, xb, lw->mla_w_kr, &lw->wt_mla_kr, 0u, d_rp, H, row_buf);
            apply_rope_single_head(tmp_lat + r_kv, d_rp, pos, m->rope_theta, m->rope_neox);

            int32_t dst_blk = seq->block_ids[pos / m->tokens_per_block];
            uint32_t blk_sl = pos % m->tokens_per_block;
            mla_store_latent_slot(m, seq->arena, dst_blk, l, blk_sl, tmp_lat);
            if (!compute_logits && l + 1u == m->n_layers) continue;

            /* 2. Weight-Absorbed MLA / DSA Sparse-MLA Attention + O-Proj + Residual */
            mla_attend_row_absorbed(m, lw, seq, l, pos, q_row, xb,
                                    tmp_qabs, tmp_lat, tmp_olat, row_buf, blk_sc, blk_sel);
            det_matvec_slice(xb2, xb, lw->wo, &lw->wt_o, 0u, H, H, row_buf);
            for (uint32_t i = 0u; i < H; ++i) x[i] += xb2[i];

            /* 3. FFN RMSNorm + Sparse MoE (or Dense SwiGLU) + Residual */
            det_rmsnorm_f32(x, lw->rms_ffn, xb, H, m->rms_eps);
            if (m->n_routed_experts > 0u && (lw->moe_router || lw->wt_moe_router.data)) {
                moe_ffn_row_f32(m, lw, xb, xb2, &msc);
            } else {
                uint32_t F = m->ffn_dim;
                det_matvec_slice(msc.h1, xb, lw->w_gate, &lw->wt_gate, 0u, F, H, row_buf);
                det_matvec_slice(msc.h2, xb, lw->w_up,   &lw->wt_up,   0u, F, H, row_buf);
                for (uint32_t i = 0u; i < F; ++i) {
                    float g = msc.h1[i];
                    msc.h1[i] = (g / (1.0f + expf(-g))) * msc.h2[i];
                }
                det_matvec_slice(xb2, msc.h1, lw->w_down, &lw->wt_down, 0u, H, F, row_buf);
            }
            for (uint32_t i = 0u; i < H; ++i) x[i] += xb2[i];
        }
    }

    if (compute_logits == 2) {
        for (uint32_t b = 0u; b < B; ++b) {
            if (bc->want_logits && bc->want_logits[b]) {
                det_rmsnorm_f32(bc->X + (size_t)b * H, m->rms_final, bc->XB + (size_t)b * H, H, m->rms_eps);
                det_matvec_slice(bc->logits + (size_t)b * V, bc->XB + (size_t)b * H,
                                 m->lm_head, &m->wt_lm_head, 0u, V, H, row_buf);
                bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
            } else {
                bc->out_tokens[b] = -1;
            }
        }
    } else if (compute_logits) {
        for (uint32_t b = 0u; b < B; ++b) {
            det_rmsnorm_f32(bc->X + (size_t)b * H, m->rms_final, bc->XB + (size_t)b * H, H, m->rms_eps);
            det_matvec_slice(bc->logits + (size_t)b * V, bc->XB + (size_t)b * H,
                             m->lm_head, &m->wt_lm_head, 0u, V, H, row_buf);
            bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
        }
    } else {
        memset(bc->out_tokens, 0, (size_t)B * sizeof(int32_t));
    }

    free(q_row); free(tmp_qabs); free(tmp_lat); free(tmp_olat);
    free(row_buf); free(blk_sc); free(blk_sel);
    moe_scratch_free(&msc);
    return (int32_t)B;
}
