/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 MLA & Sparse MoE Fixture Factories, Layer Weight Teardown, and
 * Weight-Absorbed vs Decompressed Full-KV Equivalence Verifier (Lean Thm 90).
 *
 * Extracted from `csrc/core/mla_moe.c` (ADR-0022) so the SIMD runtime execution
 * engine stays focused and well under the 1,000-line file hygiene ceiling.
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
    if (wt && wt->scale_owned && wt->scale_inv) free((void *)wt->scale_inv);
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
