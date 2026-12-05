/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Backend-agnostic aligned allocators, universal model lifecycle, decode &
 * batch staging contexts, and COW tree / partial-block isolation verifiers.
 */

#include "kont_internal.h"
#include "looped_depth.h"
#include "moe_strata_cache.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

static uint64_t splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static void *alloc_page_aligned_zeroed(size_t raw_bytes) {
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz < KONT_CACHELINE) page_sz = KONT_CACHELINE;
    size_t sz = (raw_bytes > 0 ? raw_bytes : page_sz);
    size_t alloc_bytes = (sz + page_sz - 1u) & ~(page_sz - 1u);
    void *p = NULL;
    if (posix_memalign(&p, page_sz, alloc_bytes) != 0 || !p) return NULL;
    memset(p, 0, alloc_bytes);
    return p;
}

float *kont_alloc_aligned_f32(size_t count) {
    return (float *)alloc_page_aligned_zeroed(count * sizeof(float));
}

uint16_t *kont_alloc_aligned_u16(size_t count) {
    return (uint16_t *)alloc_page_aligned_zeroed(count * sizeof(uint16_t));
}

uint8_t *kont_alloc_aligned_u8(size_t nbytes) {
    return (uint8_t *)alloc_page_aligned_zeroed(nbytes);
}

static float *alloc_seeded_f32(size_t count, float scale, uint64_t *rng) {
    float *p = kont_alloc_aligned_f32(count);
    if (!p) return NULL;
    for (size_t i = 0; i < count; ++i) {
        uint32_t r = (uint32_t)(splitmix64(rng) >> 40);
        float u = ((float)r / 16777216.0f) * 2.0f - 1.0f;
        p[i] = u * scale;
    }
    return p;
}

static float *alloc_ones_f32(size_t count) {
    float *p = kont_alloc_aligned_f32(count);
    if (!p) return NULL;
    for (size_t i = 0; i < count; ++i) p[i] = 1.0f;
    return p;
}

uint32_t kont_kv_slot_bytes(uint32_t kv_dim, uint32_t kv_dtype) {
    if (kv_dim == 0u) return 0u;
    if (kv_dtype == (uint32_t)KONT_DTYPE_Q8_0) {
        if ((kv_dim % 32u) != 0u) return 0u;
        return 2u * kv_dim + 4u * (kv_dim / 32u);
    }
    if (kv_dtype == (uint32_t)KONT_DTYPE_F32) {
        return 2u * kv_dim * (uint32_t)sizeof(float);
    }
    return 2u * kv_dim * (uint32_t)sizeof(uint16_t);
}

uint32_t kont_mla_slot_bytes(uint32_t latent_dim, uint32_t kv_dtype) {
    if (latent_dim == 0u) return 0u;
    if (kv_dtype == (uint32_t)KONT_DTYPE_Q8_0) {
        if ((latent_dim % 32u) != 0u) return 0u;
        return latent_dim + 2u * (latent_dim / 32u);
    }
    if (kv_dtype == (uint32_t)KONT_DTYPE_F32) {
        return latent_dim * (uint32_t)sizeof(float);
    }
    return latent_dim * (uint32_t)sizeof(uint16_t);
}

uint32_t kont_model_kv_dtype(const kont_model_t *model) {
    if (!model) return (uint32_t)KONT_DTYPE_F32;
    if (model->kv_dtype != 0xFFFFFFFFu) return model->kv_dtype;
    return (model->weight_dtype != (uint32_t)KONT_DTYPE_F32)
        ? (uint32_t)KONT_DTYPE_F16
        : (uint32_t)KONT_DTYPE_F32;
}

int32_t kont_model_set_kv_dtype(kont_model_t *model, int32_t kv_dtype) {
    if (!model) return -1;
    if (kv_dtype < 0) {
        model->kv_dtype = 0xFFFFFFFFu;
    } else if (kv_dtype == (int32_t)KONT_DTYPE_F32 || kv_dtype == (int32_t)KONT_DTYPE_F16) {
        model->kv_dtype = (uint32_t)kv_dtype;
    } else if (kv_dtype == (int32_t)KONT_DTYPE_Q8_0) {
        if (model->state_kind == (uint32_t)KONT_STATE_MLA_LATENT) {
            if (model->mla_latent_dim == 0u || (model->mla_latent_dim % 32u) != 0u) return -1;
        } else if (model->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT) {
            if (model->attn_n_layers > 0u &&
                ((model->head_dim % 32u) != 0u || (model->kv_dim % 32u) != 0u)) {
                return -1;
            }
        } else {
            if ((model->head_dim % 32u) != 0u || (model->kv_dim % 32u) != 0u) return -1;
        }
        model->kv_dtype = (uint32_t)KONT_DTYPE_Q8_0;
    } else {
        return -1;
    }
    if (model->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT) {
        return kont_hybrid_ssm_recompute_slab_layout(model) ? 0 : -1;
    }
    if (model->state_kind == (uint32_t)KONT_STATE_PAGED_KV && model->global_head_dim > 0u) {
        return kont_model_recompute_gqa_slab_layout(model) ? 0 : -1;
    }
    return 0;
}

uint32_t kont_model_kv_block_bytes(const kont_model_t *model) {
    if (!model) return 0;
    if (model->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT) {
        return (uint32_t)model->hybrid_slab_bytes;
    }
    if (model->state_kind == (uint32_t)KONT_STATE_PAGED_KV &&
        model->global_head_dim > 0u && model->layer_slab_offsets) {
        return (uint32_t)model->hybrid_slab_bytes;
    }
    uint32_t kv_dt = kont_model_kv_dtype(model);
    uint32_t slot_b = (model->state_kind == (uint32_t)KONT_STATE_MLA_LATENT)
        ? kont_mla_slot_bytes(model->mla_latent_dim, kv_dt)
        : kont_kv_slot_bytes(model->kv_dim, kv_dt);
    if (slot_b == 0u) return 0u;
    size_t bytes = (size_t)model->n_layers * (size_t)model->tokens_per_block * (size_t)slot_b;
    size_t aligned = (bytes + KONT_CACHELINE - 1u) & ~(size_t)(KONT_CACHELINE - 1u);
    return (uint32_t)aligned;
}

uint32_t kont_model_mla_latent_dim(const kont_model_t *model)        { return model ? model->mla_latent_dim : 0u; }
uint32_t kont_model_n_routed_experts(const kont_model_t *model)      { return model ? model->n_routed_experts : 0u; }
uint32_t kont_model_n_experts_per_tok(const kont_model_t *model)     { return model ? model->n_experts_per_tok : 0u; }
uint32_t kont_model_mla_sparse_topk_blocks(const kont_model_t *model){ return model ? model->mla_sparse_topk_blocks : 0u; }
uint32_t kont_model_moe_routing_kind(const kont_model_t *model)      { return model ? model->moe_routing_kind : 0u; }

int32_t kont_model_set_mla_sparse_topk_blocks(kont_model_t *model, uint32_t topk_blocks) {
    if (!model) return -1;
    /* 0 = dense MLA; >= 2 = DSA Top-K sparse latent blocks (pins sink block 0 + active tail; Lean Thm 92). */
    if (topk_blocks == 1u) return -1;
    model->mla_sparse_topk_blocks = topk_blocks;
    return 0;
}

int32_t kont_model_set_moe_routing_kind(kont_model_t *model, uint32_t routing_kind) {
    if (!model) return -1;
    if (routing_kind != (uint32_t)KONT_MOE_ROUTE_SOFTMAX &&
        routing_kind != (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) {
        return -1;
    }
    model->moe_routing_kind = routing_kind;
    return 0;
}

uint32_t kont_model_tokens_per_block(const kont_model_t *model) { return model ? model->tokens_per_block : 0u; }
uint32_t kont_model_n_layers(const kont_model_t *model)         { return model ? model->n_layers : 0u; }
uint32_t kont_model_hidden_dim(const kont_model_t *model)       { return model ? model->hidden_dim : 0u; }
uint32_t kont_model_head_dim(const kont_model_t *model)         { return model ? model->head_dim : 0u; }
uint32_t kont_model_vocab_size(const kont_model_t *model)       { return model ? model->vocab_size : 0u; }
uint32_t kont_model_weight_dtype(const kont_model_t *model)     { return model ? model->weight_dtype : 0u; }
uint32_t kont_model_state_kind(const kont_model_t *model)       { return model ? model->state_kind : 0u; }

int32_t kont_model_set_weight_mem_mode(kont_model_t *model, uint32_t mode) {
    if (!model || mode > 3u) return -1;
    model->weight_mem_mode = (uint8_t)mode;
    return 0;
}

uint32_t kont_model_weight_mem_mode(const kont_model_t *model) {
    return model ? (uint32_t)model->weight_mem_mode : 0u;
}

uint64_t kont_model_mmap_bytes(const kont_model_t *model) {
    return (model && model->mmap_base) ? (uint64_t)model->mmap_size : 0ULL;
}

int32_t kont_model_set_ssm_pool_config(kont_model_t *model, uint32_t state_mode, uint32_t decoupled) {
    if (!model || model->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT) return -1;
    if (state_mode > 2u || decoupled > 1u) return -1;
    if (state_mode == 2u && model->ssm_head_k_dim != 128u) return -1;
    uint8_t prev_mode = model->ssm_state_mode;
    uint8_t prev_dec  = model->ssm_decoupled_pool;
    model->ssm_state_mode     = (uint8_t)state_mode;
    model->ssm_decoupled_pool = (uint8_t)decoupled;
    if (!kont_hybrid_ssm_recompute_slab_layout(model)) {
        model->ssm_state_mode     = prev_mode;
        model->ssm_decoupled_pool = prev_dec;
        (void)kont_hybrid_ssm_recompute_slab_layout(model);
        return -1;
    }
    return 0;
}

uint32_t kont_model_ssm_pool_slot_bytes(const kont_model_t *model) {
    return model ? (uint32_t)model->ssm_pool_slot_bytes : 0u;
}

uint32_t kont_model_ssm_state_mode(const kont_model_t *model) {
    return model ? (uint32_t)model->ssm_state_mode : 0u;
}

uint32_t kont_model_ssm_decoupled(const kont_model_t *model) {
    return model ? (uint32_t)model->ssm_decoupled_pool : 0u;
}

/* ADR-0030 (Quint Spec #38 & Lean Thms 136--137): Canonical state-aware prefix
 * boundary contract shared identically by C11 and Gerbil serving planes.
 * - PAGED_KV / MLA_LATENT (slot-addressed): exact token reuse up to plen-1, ceil blocks.
 * - SSM_SNAPSHOT (recurrent snapshot-per-slab): strictly finalized full blocks only
 *   (`floor(pos / tpb) * tpb`), preventing partial tail-slab state corruption. */
uint32_t kont_model_prefix_align_pos(const kont_model_t *model, uint32_t best_lcp, uint32_t plen) {
    if (!model || plen == 0u || best_lcp == 0u) return 0u;
    uint32_t max_pos = (best_lcp >= plen) ? (plen - 1u) : best_lcp;
    if (model->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT) {
        uint32_t tpb = (model->tokens_per_block > 0u) ? model->tokens_per_block : 1u;
        return (max_pos / tpb) * tpb;
    }
    return max_pos;
}

uint32_t kont_model_prefix_keep_blocks(const kont_model_t *model, uint32_t prefix_tokens) {
    if (!model || prefix_tokens == 0u) return 0u;
    uint32_t tpb = (model->tokens_per_block > 0u) ? model->tokens_per_block : 1u;
    if (model->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT) {
        return prefix_tokens / tpb;
    }
    return (prefix_tokens + tpb - 1u) / tpb;
}

uint32_t kont_model_prefix_publish_tokens(const kont_model_t *model, uint32_t raw_tok_len) {
    if (!model || raw_tok_len == 0u) return 0u;
    if (model->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT) {
        uint32_t tpb = (model->tokens_per_block > 0u) ? model->tokens_per_block : 1u;
        return (raw_tok_len / tpb) * tpb;
    }
    return raw_tok_len;
}

const char *kont_model_arch_name(const kont_model_t *model)     { return (model && model->arch_name[0]) ? model->arch_name : "transformer"; }
const char *kont_model_name(const kont_model_t *model)          { return (model && model->model_name[0]) ? model->model_name : kont_model_arch_name(model); }
uint32_t kont_model_has_qk_norm(const kont_model_t *model)      { return model ? model->has_qk_norm : 0u; }

kont_model_t *kont_alloc_empty_model_ex(uint32_t n_layers, uint32_t hidden_dim,
                                        uint32_t n_heads, uint32_t n_kv_heads,
                                        uint32_t explicit_head_dim,
                                        uint32_t ffn_dim, uint32_t vocab_size,
                                        uint32_t tokens_per_block) {
    if (n_layers == 0 || hidden_dim == 0 || n_heads == 0 || n_kv_heads == 0 ||
        ffn_dim == 0 || vocab_size == 0 || tokens_per_block == 0) {
        return NULL;
    }
    if ((n_heads % n_kv_heads) != 0) return NULL;
    uint32_t head_dim = explicit_head_dim;
    if (head_dim == 0u) {
        if ((hidden_dim % n_heads) != 0) return NULL;
        head_dim = hidden_dim / n_heads;
    }
    if ((head_dim % 2) != 0) return NULL;

    kont_model_t *m = (kont_model_t *)calloc(1, sizeof(kont_model_t));
    if (!m) return NULL;
    m->n_layers = n_layers;
    m->hidden_dim = hidden_dim;
    m->n_heads = n_heads;
    m->n_kv_heads = n_kv_heads;
    m->head_dim = head_dim;
    m->q_dim = n_heads * head_dim;
    m->kv_dim = n_kv_heads * head_dim;
    m->ffn_dim = ffn_dim;
    m->vocab_size = vocab_size;
    m->tokens_per_block = tokens_per_block;
    m->weight_dtype = (uint32_t)KONT_DTYPE_F32;
    m->kv_dtype = 0xFFFFFFFFu;
    m->state_kind = (uint32_t)KONT_STATE_PAGED_KV;
    m->tie_word_embeddings = 0u;
    m->has_qkv_bias = 0u;
    m->has_qk_norm = 0u;
    m->rope_neox = 0u;
    m->rms_eps = 1e-5f;
    m->rope_theta = 10000.0f;
    snprintf(m->arch_name, sizeof(m->arch_name), "transformer");
    snprintf(m->model_name, sizeof(m->model_name), "transformer-%uL-%ud", n_layers, hidden_dim);
    m->layers = (kont_layer_weights_t *)calloc(n_layers, sizeof(kont_layer_weights_t));
    if (!m->layers) {
        free(m);
        return NULL;
    }
    return m;
}

kont_model_t *kont_alloc_empty_model(uint32_t n_layers, uint32_t hidden_dim,
                                     uint32_t n_heads, uint32_t n_kv_heads,
                                     uint32_t ffn_dim, uint32_t vocab_size,
                                     uint32_t tokens_per_block) {
    return kont_alloc_empty_model_ex(n_layers, hidden_dim, n_heads, n_kv_heads, 0u,
                                     ffn_dim, vocab_size, tokens_per_block);
}

kont_model_t *kont_model_create(uint32_t n_layers, uint32_t hidden_dim,
                                uint32_t n_heads, uint32_t n_kv_heads,
                                uint32_t ffn_dim, uint32_t vocab_size,
                                uint32_t tokens_per_block, uint64_t seed) {
    kont_model_t *m = kont_alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                             ffn_dim, vocab_size, tokens_per_block);
    if (!m) return NULL;

    uint64_t rng = seed ? seed : 0x517cc1b727220a95ULL;
    float s_h = 1.0f / sqrtf((float)hidden_dim);
    float s_f = 1.0f / sqrtf((float)ffn_dim);

    m->tok_embed = alloc_seeded_f32((size_t)vocab_size * hidden_dim, 0.25f, &rng);
    m->rms_final = alloc_ones_f32(hidden_dim);
    m->lm_head   = alloc_seeded_f32((size_t)vocab_size * hidden_dim, s_h, &rng);
    if (!m->tok_embed || !m->rms_final || !m->lm_head) {
        kont_model_destroy(m);
        return NULL;
    }
    for (uint32_t l = 0; l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att = alloc_ones_f32(hidden_dim);
        lw->wq      = alloc_seeded_f32((size_t)hidden_dim * hidden_dim, s_h, &rng);
        lw->wk      = alloc_seeded_f32((size_t)m->kv_dim * hidden_dim, s_h, &rng);
        lw->wv      = alloc_seeded_f32((size_t)m->kv_dim * hidden_dim, s_h, &rng);
        lw->wo      = alloc_seeded_f32((size_t)hidden_dim * hidden_dim, s_h, &rng);
        lw->rms_ffn = alloc_ones_f32(hidden_dim);
        lw->w_gate  = alloc_seeded_f32((size_t)ffn_dim * hidden_dim, s_h, &rng);
        lw->w_up    = alloc_seeded_f32((size_t)ffn_dim * hidden_dim, s_h, &rng);
        lw->w_down  = alloc_seeded_f32((size_t)hidden_dim * ffn_dim, s_f, &rng);
        if (!lw->rms_att || !lw->wq || !lw->wk || !lw->wv || !lw->wo ||
            !lw->rms_ffn || !lw->w_gate || !lw->w_up || !lw->w_down) {
            kont_model_destroy(m);
            return NULL;
        }
    }
    return m;
}

static void free_weight_tensor(kont_weight_tensor_t *wt) {
    if (wt && wt->owned && wt->data) {
        free((void *)wt->data);
    }
    if (wt && wt->scale_owned && wt->scale_inv) {
        free((void *)wt->scale_inv);
    }
    if (wt) memset(wt, 0, sizeof(*wt));
}

void kont_model_destroy(kont_model_t *m) {
    if (!m) return;
    kont_model_free_ext_fields(m);
    if (m->layers) {
        for (uint32_t l = 0; l < m->n_layers; ++l) {
            free(m->layers[l].rms_att);
            free(m->layers[l].rms_ffn);
            free(m->layers[l].q_norm);
            free(m->layers[l].k_norm);
            free(m->layers[l].bq);
            free(m->layers[l].bk);
            free(m->layers[l].bv);
            free(m->layers[l].wq);
            free(m->layers[l].wk);
            free(m->layers[l].wv);
            free(m->layers[l].wo);
            free(m->layers[l].w_gate);
            free(m->layers[l].w_up);
            free(m->layers[l].w_down);
            free(m->layers[l].wq_f16);
            free(m->layers[l].wk_f16);
            free(m->layers[l].wv_f16);
            free(m->layers[l].wo_f16);
            free(m->layers[l].w_gate_f16);
            free(m->layers[l].w_up_f16);
            free(m->layers[l].w_down_f16);
            free(m->layers[l].wq_q4);
            free(m->layers[l].wk_q4);
            free(m->layers[l].wv_q4);
            free(m->layers[l].wo_q4);
            free(m->layers[l].w_gate_q4);
            free(m->layers[l].w_up_q4);
            free(m->layers[l].w_down_q4);
            free_weight_tensor(&m->layers[l].wt_q);
            free_weight_tensor(&m->layers[l].wt_k);
            free_weight_tensor(&m->layers[l].wt_v);
            free_weight_tensor(&m->layers[l].wt_o);
            free_weight_tensor(&m->layers[l].wt_gate);
            free_weight_tensor(&m->layers[l].wt_up);
            free_weight_tensor(&m->layers[l].wt_down);
            kont_mla_moe_free_layer_weights(&m->layers[l]);
            kont_hybrid_ssm_free_layer_weights(&m->layers[l]);
        }
        free(m->layers);
    }
    free(m->layer_kinds);
    free(m->slot_kinds);
    free(m->layer_slab_offsets);
    free(m->ssm_slot_offsets);
    kont_looped_adapter_destroy(m->loop_adapter);
    m->loop_adapter = NULL;
    kont_mtp_head_destroy(m->mtp_head);
    m->mtp_head = NULL;
    kont_moe_strata_destroy(m->moe_strata);
    m->moe_strata = NULL;
    if (m->qwen4_model) {
        kont_qwen4_model_destroy(m->qwen4_model);
        m->qwen4_model = NULL;
    }
    free(m->hadamard_signs);
    m->hadamard_signs = NULL;
    free(m->hadamard_signs_qdim);
    m->hadamard_signs_qdim = NULL;
    free(m->hadamard_signs_ffn);
    m->hadamard_signs_ffn = NULL;
    free(m->tok_embed);
    free(m->rms_final);
    free(m->lm_head);
    if (m->lm_head_f16 && m->lm_head_f16 != m->tok_embed_f16) free(m->lm_head_f16);
    free(m->tok_embed_f16);
    if (m->lm_head_q4 && m->lm_head_q4 != m->tok_embed_q4) free(m->lm_head_q4);
    free(m->tok_embed_q4);
    if (m->wt_lm_head.data && m->wt_lm_head.data != m->wt_tok_embed.data) {
        free_weight_tensor(&m->wt_lm_head);
    }
    free_weight_tensor(&m->wt_tok_embed);
    if (m->mmap_base && m->mmap_size > 0) {
        munmap(m->mmap_base, m->mmap_size);
    }
    free(m->source_path);
    free(m);
}

kont_decode_ctx_t *kont_decode_ctx_create(const kont_model_t *m, uint32_t max_seq_len) {
    if (!m || max_seq_len == 0) return NULL;
    kont_decode_ctx_t *ctx = (kont_decode_ctx_t *)calloc(1, sizeof(kont_decode_ctx_t));
    if (!ctx) return NULL;
    ctx->max_seq_len = max_seq_len;
    ctx->x      = kont_alloc_aligned_f32(m->hidden_dim);
    ctx->xb     = kont_alloc_aligned_f32(m->hidden_dim);
    ctx->xb2    = kont_alloc_aligned_f32(m->hidden_dim);
    ctx->q      = kont_alloc_aligned_f32(m->hidden_dim);
    ctx->k      = kont_alloc_aligned_f32(m->kv_dim);
    ctx->v      = kont_alloc_aligned_f32(m->kv_dim);
    ctx->hb     = kont_alloc_aligned_f32(m->ffn_dim);
    ctx->hb2    = kont_alloc_aligned_f32(m->ffn_dim);
    ctx->att    = kont_alloc_aligned_f32(max_seq_len);
    ctx->logits = kont_alloc_aligned_f32(m->vocab_size);
    if (!ctx->x || !ctx->xb || !ctx->xb2 || !ctx->q || !ctx->k || !ctx->v ||
        !ctx->hb || !ctx->hb2 || !ctx->att || !ctx->logits) {
        kont_decode_ctx_destroy(ctx);
        return NULL;
    }
    return ctx;
}

void kont_decode_ctx_destroy(kont_decode_ctx_t *ctx) {
    if (!ctx) return;
    free(ctx->x); free(ctx->xb); free(ctx->xb2);
    free(ctx->q); free(ctx->k);  free(ctx->v);
    free(ctx->hb); free(ctx->hb2);
    free(ctx->att); free(ctx->logits);
    free(ctx);
}

kont_batch_ctx_t *kont_batch_ctx_create(const kont_model_t *m, uint32_t max_batch, uint32_t max_seq_len) {
    if (!m || max_batch == 0 || max_seq_len == 0) return NULL;
    kont_batch_ctx_t *bc = (kont_batch_ctx_t *)calloc(1, sizeof(kont_batch_ctx_t));
    if (!bc) return NULL;
    bc->max_batch   = max_batch;
    bc->max_seq_len = max_seq_len;
    kont_dag_desc_init_default(&bc->active_dag, 1u);
    bc->seqs        = (kont_seq_t **)calloc(max_batch, sizeof(kont_seq_t *));
    bc->positions   = (uint32_t *)calloc(max_batch, sizeof(uint32_t));
    bc->in_tokens   = (int32_t *)calloc(max_batch, sizeof(int32_t));
    bc->masks       = (const kont_bitset_t **)calloc(max_batch, sizeof(const kont_bitset_t *));
    bc->want_logits = (uint8_t *)calloc(max_batch, sizeof(uint8_t));
    bc->out_tokens  = (int32_t *)calloc(max_batch, sizeof(int32_t));
    /* Phase L2 (Lean Thm 56 & Quint #16): CPU activation/logits scratch buffers
     * (`X..att`, `logits`) stay NULL until `kont_batch_ctx_ensure_cpu_scratch`
     * is invoked by the CPU backend — zero wasted host RSS on Metal/CUDA! */
    if (!bc->seqs || !bc->positions || !bc->in_tokens ||
        !bc->masks || !bc->want_logits || !bc->out_tokens) {
        kont_batch_ctx_destroy(bc);
        return NULL;
    }
    return bc;
}

int kont_batch_ctx_ensure_cpu_scratch(kont_batch_ctx_t *bc, const kont_model_t *m, int need_logits) {
    if (!bc || !m) return 0;
    if (!bc->XB) {
        uint32_t qd = kont_model_max_q_dim(m);
        uint32_t kvd = kont_model_max_kv_dim(m);
        uint32_t xb_w = (qd > m->hidden_dim) ? qd : m->hidden_dim;
        if (!bc->X) bc->X = kont_alloc_aligned_f32((size_t)bc->max_batch * m->hidden_dim);
        bc->XB  = kont_alloc_aligned_f32((size_t)bc->max_batch * xb_w);
        bc->XB2 = kont_alloc_aligned_f32((size_t)bc->max_batch * m->hidden_dim);
        bc->Q   = kont_alloc_aligned_f32((size_t)bc->max_batch * xb_w);
        bc->K   = kont_alloc_aligned_f32((size_t)bc->max_batch * kvd);
        bc->V   = kont_alloc_aligned_f32((size_t)bc->max_batch * kvd);
        bc->HB  = kont_alloc_aligned_f32((size_t)bc->max_batch * m->ffn_dim);
        bc->HB2 = kont_alloc_aligned_f32((size_t)bc->max_batch * m->ffn_dim);
        bc->att = kont_alloc_aligned_f32(bc->max_seq_len);
        if (!bc->X || !bc->XB || !bc->XB2 || !bc->Q || !bc->K || !bc->V ||
            !bc->HB || !bc->HB2 || !bc->att) {
            return 0;
        }
    }
    if (need_logits && !bc->logits) {
        bc->logits = kont_alloc_aligned_f32((size_t)bc->max_batch * m->vocab_size);
        if (!bc->logits) return 0;
    }
    return 1;
}

void kont_batch_ctx_destroy(kont_batch_ctx_t *bc) {
    if (!bc) return;
    free(bc->seqs); free(bc->positions); free(bc->in_tokens);
    free(bc->masks); free(bc->want_logits); free(bc->out_tokens);
    free(bc->X); free(bc->XB); free(bc->XB2);
    free(bc->Q); free(bc->K);  free(bc->V);
    free(bc->HB); free(bc->HB2);
    free(bc->att); free(bc->logits);
    if (bc->spec_ssm_ring && bc->spec_ssm_ring_cap_bytes > 0u) {
        munmap(bc->spec_ssm_ring, bc->spec_ssm_ring_cap_bytes);
    }
    free(bc->looped_anchor_buf);
    free(bc->looped_core0_buf);
    if (bc->looped_coda_ssm_buf && bc->looped_coda_ssm_cap > 0u) {
        munmap(bc->looped_coda_ssm_buf, bc->looped_coda_ssm_cap);
    }
    free(bc->spec_tree_kv_buf);
    kont_hybrid_ssm_cpu_scratch_destroy(bc->ssm_cpu_scratch);
    kont_mla_moe_cpu_scratch_destroy(bc->mla_moe_cpu_scratch);
    free(bc->gqa_worker_att);
    free(bc);
}

int32_t kont_batch_ensure_spec_ssm_ring(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t rows) {
    if (!bc || !m) return 0;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || m->ssm_n_layers == 0u || rows == 0u) {
        return 1; /* Strictly 0 bytes on PAGED_KV / MLA_LATENT (Lean Thm 122). */
    }
    size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    if (ssm_layer_b == 0u) return 0;
    size_t need = (size_t)rows * (size_t)m->ssm_n_layers * ssm_layer_b;
    if (bc->spec_ssm_ring && bc->spec_ssm_ring_cap_bytes >= need) return 1;
    long ps = sysconf(_SC_PAGESIZE);
    size_t page_sz = (ps > 0) ? (size_t)ps : 4096u;
    if (page_sz < 4096u) page_sz = 4096u;
    size_t alloc_b = (need + page_sz - 1u) & ~(page_sz - 1u);
#if defined(MAP_ANON)
    const int map_anon = MAP_ANON;
#elif defined(MAP_ANONYMOUS)
    const int map_anon = MAP_ANONYMOUS;
#else
    const int map_anon = 0;
#endif
    void *ptr = mmap(NULL, alloc_b, PROT_READ | PROT_WRITE, MAP_PRIVATE | map_anon, -1, 0);
    if (ptr == MAP_FAILED) return 0;
    if (bc->spec_ssm_ring && bc->spec_ssm_ring_cap_bytes > 0u) {
        munmap(bc->spec_ssm_ring, bc->spec_ssm_ring_cap_bytes);
    }
    bc->spec_ssm_ring = (uint8_t *)ptr;
    bc->spec_ssm_ring_cap_bytes = alloc_b;
    return 1;
}

void kont_batch_set_spec_ssm_capture(kont_batch_ctx_t *bc, int32_t enable) {
    if (!bc) return;
    if (enable <= 0) { bc->spec_ssm_capture = 0; return; }
    uint32_t mode = ((uint32_t)enable) & 0xFFu;
    uint32_t stride = ((uint32_t)enable) >> 8u;
    uint32_t norm_mode = (mode == 2u) ? 2u : 1u;
    bc->spec_ssm_capture = (int32_t)(norm_mode | (stride << 8u));
}

/* Stage XVII-3 (ADR-0068): Advise unused trailing `spec_ssm_ring` anonymous pages
 * above `keep_rows` back to the OS (`MADV_FREE_REUSABLE` on Darwin / `MADV_DONTNEED`
 * on Linux) without unmapping, immediately freeing burst ring footprint under 4.5 GB. */
uint64_t kont_batch_advise_spec_ssm_ring_idle(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t keep_rows) {
    if (!bc) return 0ULL;
    uint64_t freed = (keep_rows == 0u) ? kont_batch_advise_looped_coda_idle(bc) : 0ULL;
    if (!bc->spec_ssm_ring || bc->spec_ssm_ring_cap_bytes == 0u) return freed;
    size_t keep_b = 0u;
    if (m && keep_rows > 0u && m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT && m->ssm_n_layers > 0u) {
        size_t row_b = (size_t)m->ssm_n_layers * (size_t)kont_model_ssm_snapshot_bytes(m);
        keep_b = (size_t)keep_rows * row_b;
    }
    if (keep_b >= bc->spec_ssm_ring_cap_bytes) return freed;
    long ps = sysconf(_SC_PAGESIZE);
    size_t page_sz = (ps >= 4096L) ? (size_t)ps : 4096u;
    uintptr_t lo = ((uintptr_t)(bc->spec_ssm_ring + keep_b) + (page_sz - 1u)) & ~(page_sz - 1u);
    uintptr_t hi = ((uintptr_t)(bc->spec_ssm_ring + bc->spec_ssm_ring_cap_bytes)) & ~(page_sz - 1u);
    if (hi <= lo) return freed;
    size_t len = (size_t)(hi - lo);
#if defined(MADV_FREE_REUSABLE)
    if (madvise((void *)lo, len, MADV_FREE_REUSABLE) == 0) freed += (uint64_t)len;
#elif defined(MADV_FREE)
    if (madvise((void *)lo, len, MADV_FREE) == 0) freed += (uint64_t)len;
#elif defined(MADV_DONTNEED)
    if (madvise((void *)lo, len, MADV_DONTNEED) == 0) freed += (uint64_t)len;
#endif
    return freed;
}

int kont_batch_ensure_looped_stage_bufs(kont_batch_ctx_t *bc, const kont_model_t *m, uint32_t rows) {
    if (!bc || !m || rows == 0u || m->hidden_dim == 0u) return 0;
    if (bc->looped_anchor_buf && bc->looped_core0_buf && bc->looped_buf_cap_rows >= rows) return 1;
    size_t elems = (size_t)rows * (size_t)m->hidden_dim;
    float *ab = kont_alloc_aligned_f32(elems);
    float *cb = kont_alloc_aligned_f32(elems);
    if (!ab || !cb) {
        free(ab);
        free(cb);
        return 0;
    }
    free(bc->looped_anchor_buf);
    free(bc->looped_core0_buf);
    bc->looped_anchor_buf   = ab;
    bc->looped_core0_buf    = cb;
    bc->looped_buf_cap_rows = rows;
    return 1;
}

uint64_t kont_batch_looped_prelude_skips(const kont_batch_ctx_t *bc) {
    return bc ? bc->looped_prelude_skips : 0ULL;
}

void kont_batch_reset(kont_batch_ctx_t *bc) {
    if (bc) {
        bc->cur_batch = 0;
        bc->spec_ssm_capture = 0;
        bc->looped_stage_mode = 0u;
        bc->layer_slice_start = 0u;
        bc->layer_slice_end = 0u;
        bc->layer_slice_flags = 0u;
    }
}

int32_t kont_batch_push_ex(kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos,
                           int32_t token_id, const kont_bitset_t *mask, int32_t want_logits) {
    if (!bc || !seq || bc->cur_batch >= bc->max_batch || pos >= bc->max_seq_len) return -1;
    uint32_t idx = bc->cur_batch++;
    bc->seqs[idx]        = seq;
    bc->positions[idx]   = pos;
    bc->in_tokens[idx]   = token_id;
    bc->masks[idx]       = mask;
    bc->want_logits[idx] = want_logits ? 1u : 0u;
    bc->out_tokens[idx]  = -1;
    return (int32_t)idx;
}

int32_t kont_batch_push(kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos,
                        int32_t token_id, const kont_bitset_t *mask) {
    return kont_batch_push_ex(bc, seq, pos, token_id, mask, 1);
}

int32_t kont_batch_result_token(const kont_batch_ctx_t *bc, uint32_t idx) {
    if (!bc || idx >= bc->cur_batch) return -1;
    return bc->out_tokens[idx];
}

uint32_t kont_batch_size(const kont_batch_ctx_t *bc) {
    return bc ? bc->cur_batch : 0u;
}

int32_t kont_verify_cow_tree_decode(uint32_t n_layers, uint32_t hidden_dim, uint32_t vocab_size) {
    kont_model_t *m = kont_model_create(n_layers, hidden_dim, 4, 2,
                                        hidden_dim * 2, vocab_size, 4, 42ULL);
    if (!m) return 0;
    kont_arena_t *arena = kont_arena_create(32, kont_model_kv_block_bytes(m));
    kont_decode_ctx_t *ctx = kont_decode_ctx_create(m, 64);
    if (!arena || !ctx) {
        kont_decode_ctx_destroy(ctx); kont_arena_destroy(arena); kont_model_destroy(m);
        return 0;
    }

    kont_seq_t *root = kont_seq_create(arena, 16);
    int32_t tok = 1;
    for (uint32_t p = 0; p < 4; ++p) {
        tok = kont_model_decode_step(m, ctx, root, p, tok, 0ULL);
        if (tok < 0) goto fail;
    }
    if (kont_seq_block_count(root) != 1 || kont_arena_live_blocks(arena) != 1) goto fail;

    kont_seq_t *b1 = kont_seq_fork(root);
    kont_seq_t *b2 = kont_seq_fork(root);
    if (!b1 || !b2 || kont_arena_live_blocks(arena) != 1) goto fail;

    uint64_t mask1 = (1ULL << 2) | (1ULL << 3);
    uint64_t mask2 = (1ULL << 4) | (1ULL << 5);
    int32_t t1 = kont_model_decode_step(m, ctx, b1, 4, tok, mask1);
    int32_t t2 = kont_model_decode_step(m, ctx, b2, 4, tok, mask2);
    if (!((t1 == 2 || t1 == 3) && (t2 == 4 || t2 == 5))) goto fail;
    if (kont_arena_live_blocks(arena) != 3) goto fail;

    kont_seq_release_all(b1);
    kont_seq_release_all(b2);
    kont_seq_release_all(root);
    int ok = (kont_arena_live_blocks(arena) == 0);
    kont_decode_ctx_destroy(ctx); kont_arena_destroy(arena); kont_model_destroy(m);
    return ok ? 1 : 0;

fail:
    kont_decode_ctx_destroy(ctx); kont_arena_destroy(arena); kont_model_destroy(m);
    return 0;
}

int32_t kont_verify_partial_block_cow_isolation(void) {
    kont_model_t *m = kont_model_create(2, 64, 4, 2, 128, 64, 4, 1337ULL);
    if (!m) return 0;
    uint32_t bsz = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(16, bsz);
    kont_decode_ctx_t *ctx = kont_decode_ctx_create(m, 32);
    if (!arena || !ctx) {
        kont_decode_ctx_destroy(ctx); kont_arena_destroy(arena); kont_model_destroy(m);
        return 0;
    }

    int ok = 0;
    kont_seq_t *parent = kont_seq_create(arena, 8);
    kont_seq_t *ref_a  = kont_seq_create(arena, 8);
    kont_seq_t *ref_b  = kont_seq_create(arena, 8);
    kont_seq_t *child_a = NULL;
    kont_seq_t *child_b = NULL;
    if (!parent || !ref_a || !ref_b) goto cleanup;

    kont_model_decode_step(m, ctx, parent, 0, 3, 0ULL);
    kont_model_decode_step(m, ctx, parent, 1, 7, 0ULL);
    kont_model_decode_step(m, ctx, ref_a,  0, 3, 0ULL);
    kont_model_decode_step(m, ctx, ref_a,  1, 7, 0ULL);
    kont_model_decode_step(m, ctx, ref_b,  0, 3, 0ULL);
    kont_model_decode_step(m, ctx, ref_b,  1, 7, 0ULL);

    kont_arena_reset_stats(arena);
    child_a = kont_seq_fork(parent);
    child_b = kont_seq_fork(parent);
    if (!child_a || !child_b) goto cleanup;
    if (kont_arena_cow_copy_blocks(arena) != 0ULL) goto cleanup;
    if (kont_slab_refcount(arena, kont_seq_block_at(parent, 0)) != 3u) goto cleanup;

    int32_t ta2 = kont_model_decode_step(m, ctx, child_a, 2, 11, 0ULL);
    int32_t tb2 = kont_model_decode_step(m, ctx, child_b, 2, 29, 0ULL);
    int32_t ra2 = kont_model_decode_step(m, ctx, ref_a,   2, 11, 0ULL);
    int32_t rb2 = kont_model_decode_step(m, ctx, ref_b,   2, 29, 0ULL);
    int32_t ta3 = kont_model_decode_step(m, ctx, child_a, 3, ta2, 0ULL);
    int32_t tb3 = kont_model_decode_step(m, ctx, child_b, 3, tb2, 0ULL);
    int32_t ra3 = kont_model_decode_step(m, ctx, ref_a,   3, ra2, 0ULL);
    int32_t rb3 = kont_model_decode_step(m, ctx, ref_b,   3, rb2, 0ULL);

    int32_t p_bid = kont_seq_block_at(parent, 0);
    int32_t a_bid = kont_seq_block_at(child_a, 0);
    int32_t b_bid = kont_seq_block_at(child_b, 0);
    if (ta2 == ra2 && tb2 == rb2 && ta3 == ra3 && tb3 == rb3 &&
        p_bid != a_bid && p_bid != b_bid && a_bid != b_bid &&
        kont_arena_cow_copy_blocks(arena) == 2ULL &&
        kont_arena_cow_copy_bytes(arena) == 2ULL * (uint64_t)bsz &&
        kont_slab_refcount(arena, p_bid) == 1u) {
        ok = 1;
    }

cleanup:
    kont_seq_release_all(child_a);
    kont_seq_release_all(child_b);
    kont_seq_release_all(parent);
    kont_seq_release_all(ref_a);
    kont_seq_release_all(ref_b);
    if (ok && kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_decode_ctx_destroy(ctx);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}
