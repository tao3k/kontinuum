/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 SIMD-Accelerated Runtime Engine & Factory for Hybrid Gated
 * DeltaNet Linear-Attention SSM + GQA + Sparse MoE (`KONT_STATE_SSM_SNAPSHOT = 2`)
 * with O(1) Block-Boundary COW Checkpoints & Zero-Race Causal-Chain Execution
 * (ADR-0025; Quint Spec #33; Lean 4 Theorems 116--119).
 */

#include "kont_internal.h"

#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static uint64_t ssm_splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static float *ssm_alloc_seeded(size_t count, float scale, uint64_t *rng) {
    float *p = kont_alloc_aligned_f32(count);
    if (!p) return NULL;
    for (size_t i = 0u; i < count; ++i) {
        uint32_t r = (uint32_t)(ssm_splitmix64(rng) >> 40);
        float u = ((float)r / 16777216.0f) * 2.0f - 1.0f;
        p[i] = u * scale;
    }
    return p;
}

static float *ssm_alloc_ones(size_t count) {
    float *p = kont_alloc_aligned_f32(count);
    if (!p) return NULL;
    for (size_t i = 0u; i < count; ++i) p[i] = 1.0f;
    return p;
}

static inline size_t align64_sz(size_t x) {
    return (x == 0u) ? 0u : ((x + (size_t)(KONT_CACHELINE - 1u)) & ~(size_t)(KONT_CACHELINE - 1u));
}

static inline float det_silu_f32(float x) {
    return x / (1.0f + expf(-x));
}

static inline float det_sigmoid_f32(float x) {
    return 1.0f / (1.0f + expf(-x));
}

static void free_wt_if_owned(kont_weight_tensor_t *wt) {
    if (wt && wt->owned && wt->data) free((void *)wt->data);
    if (wt && wt->scale_owned && wt->scale_inv) free((void *)wt->scale_inv);
    if (wt) memset(wt, 0, sizeof(*wt));
}

void kont_hybrid_ssm_free_layer_weights(kont_layer_weights_t *lw) {
    if (!lw) return;
    free(lw->ssm_w_qkv);  lw->ssm_w_qkv  = NULL;
    free(lw->ssm_w_z);    lw->ssm_w_z    = NULL;
    free(lw->ssm_w_a);    lw->ssm_w_a    = NULL;
    free(lw->ssm_w_b);    lw->ssm_w_b    = NULL;
    free(lw->ssm_conv_w); lw->ssm_conv_w = NULL;
    free(lw->ssm_a_bias); lw->ssm_a_bias = NULL;
    free(lw->ssm_norm_w); lw->ssm_norm_w = NULL;
    free_wt_if_owned(&lw->wt_ssm_qkv);
    free_wt_if_owned(&lw->wt_ssm_z);
    free_wt_if_owned(&lw->wt_ssm_a);
    free_wt_if_owned(&lw->wt_ssm_b);
}

/* =========================================================================
 * Unified 64B-Aligned Hybrid Slab Layout (Lean Theorem 119)
 * ========================================================================= */

uint32_t kont_model_ssm_n_heads(const kont_model_t *m)      { return m ? m->ssm_n_heads : 0u; }
uint32_t kont_model_ssm_head_k_dim(const kont_model_t *m)   { return m ? m->ssm_head_k_dim : 0u; }
uint32_t kont_model_ssm_head_v_dim(const kont_model_t *m)   { return m ? m->ssm_head_v_dim : 0u; }
uint32_t kont_model_ssm_conv_kernel(const kont_model_t *m)  { return m ? m->ssm_conv_kernel : 0u; }
uint32_t kont_model_ssm_n_layers(const kont_model_t *m)     { return m ? m->ssm_n_layers : 0u; }

uint32_t kont_model_layer_kind(const kont_model_t *m, uint32_t layer_idx) {
    if (!m || layer_idx >= m->n_layers) return (uint32_t)KONT_LAYER_ATTN_GQA;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || !m->layer_kinds) {
        return (uint32_t)KONT_LAYER_ATTN_GQA;
    }
    return (uint32_t)m->layer_kinds[layer_idx];
}

uint32_t kont_model_ssm_snapshot_bytes(const kont_model_t *m) {
    if (!m || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT) return 0u;
    size_t d_k = (size_t)m->ssm_n_heads * (size_t)m->ssm_head_k_dim;
    size_t d_v = (size_t)m->ssm_n_heads * (size_t)m->ssm_head_v_dim;
    size_t d_qkv = 2u * d_k + d_v;
    size_t conv_elems = ((m->ssm_conv_kernel > 1u) ? (size_t)(m->ssm_conv_kernel - 1u) : 0u) * d_qkv;
    size_t state_elems = (size_t)m->ssm_n_heads * (size_t)m->ssm_head_k_dim * (size_t)m->ssm_head_v_dim;
    return (uint32_t)align64_sz((conv_elems + state_elems) * sizeof(float));
}

int32_t kont_hybrid_ssm_recompute_slab_layout(kont_model_t *m) {
    if (!m || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || !m->layer_kinds) return 0;
    if (!m->layer_slab_offsets) {
        m->layer_slab_offsets = (size_t *)calloc(m->n_layers, sizeof(size_t));
        if (!m->layer_slab_offsets) return 0;
    }
    uint32_t kv_dt = kont_model_kv_dtype(m);
    size_t kv_slot_b = (size_t)kont_kv_slot_bytes(m->kv_dim, kv_dt);
    size_t gqa_layer_b = align64_sz((size_t)m->tokens_per_block * kv_slot_b);
    size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    if (ssm_layer_b == 0u) return 0;

    size_t off = 0u;
    uint32_t n_ssm = 0u, n_attn = 0u;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        m->layer_slab_offsets[l] = off;
        if (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            off += ssm_layer_b;
            n_ssm++;
        } else {
            if (gqa_layer_b == 0u) return 0;
            off += gqa_layer_b;
            n_attn++;
        }
    }
    if (n_ssm == 0u || off == 0u || (off % KONT_CACHELINE) != 0u) return 0;
    m->ssm_n_layers      = n_ssm;
    m->attn_n_layers     = n_attn;
    m->hybrid_slab_bytes = off;
    return 1;
}

/* =========================================================================
 * Synthetic Constructor: Arbitrary Schedule Hybrid Gated DeltaNet + GQA + MoE
 * ========================================================================= */

kont_model_t *kont_model_create_hybrid_ssm(uint32_t n_layers, uint32_t hidden_dim,
                                           uint32_t n_heads, uint32_t n_kv_heads,
                                           uint32_t has_qk_norm,
                                           uint32_t ssm_n_heads, uint32_t ssm_head_k_dim,
                                           uint32_t ssm_head_v_dim, uint32_t ssm_conv_kernel,
                                           const char *layer_schedule,
                                           uint32_t n_routed_experts, uint32_t n_experts_per_tok,
                                           uint32_t moe_ffn_dim, uint32_t shared_ffn_dim,
                                           uint32_t vocab_size, uint32_t tokens_per_block,
                                           uint64_t seed) {
    if (n_layers == 0u || hidden_dim == 0u || n_heads == 0u || n_kv_heads == 0u ||
        ssm_n_heads == 0u || ssm_head_k_dim == 0u || ssm_head_v_dim == 0u ||
        ssm_conv_kernel < 2u || vocab_size == 0u || tokens_per_block == 0u) {
        return NULL;
    }
    if ((hidden_dim % n_heads) != 0u || (n_heads % n_kv_heads) != 0u) return NULL;
    if (n_routed_experts > 0u &&
        (n_experts_per_tok == 0u || n_experts_per_tok > n_routed_experts || moe_ffn_dim == 0u)) {
        return NULL;
    }

    uint8_t *kinds = (uint8_t *)calloc(n_layers, sizeof(uint8_t));
    if (!kinds) return NULL;
    uint32_t n_ssm = 0u;
    if (layer_schedule && layer_schedule[0] != '\0') {
        if (strlen(layer_schedule) != (size_t)n_layers) { free(kinds); return NULL; }
        for (uint32_t l = 0u; l < n_layers; ++l) {
            char c = layer_schedule[l];
            if (c == 'S' || c == 's') {
                kinds[l] = (uint8_t)KONT_LAYER_DELTANET_SSM;
                n_ssm++;
            } else if (c == 'A' || c == 'a') {
                kinds[l] = (uint8_t)KONT_LAYER_ATTN_GQA;
            } else {
                free(kinds);
                return NULL;
            }
        }
    } else {
        /* Default Qwen3-Next 3:1 schedule: 3 DeltaNet layers per 1 GQA layer (all S if n_layers < 4) */
        for (uint32_t l = 0u; l < n_layers; ++l) {
            if (n_layers >= 4u && (l % 4u) == 3u) {
                kinds[l] = (uint8_t)KONT_LAYER_ATTN_GQA;
            } else {
                kinds[l] = (uint8_t)KONT_LAYER_DELTANET_SSM;
                n_ssm++;
            }
        }
    }
    if (n_ssm == 0u) { free(kinds); return NULL; }

    uint32_t dense_ffn = (moe_ffn_dim > 0u) ? moe_ffn_dim : (hidden_dim * 2u);
    kont_model_t *m = kont_alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                             dense_ffn, vocab_size, tokens_per_block);
    if (!m) { free(kinds); return NULL; }

    m->state_kind         = (uint32_t)KONT_STATE_SSM_SNAPSHOT;
    m->has_qk_norm        = has_qk_norm ? 1u : 0u;
    m->rope_neox          = 1u;
    m->ssm_n_heads        = ssm_n_heads;
    m->ssm_head_k_dim     = ssm_head_k_dim;
    m->ssm_head_v_dim     = ssm_head_v_dim;
    m->ssm_conv_kernel    = ssm_conv_kernel;
    m->layer_kinds        = kinds;
    m->n_routed_experts   = n_routed_experts;
    m->n_experts_per_tok  = n_experts_per_tok;
    m->moe_ffn_dim        = moe_ffn_dim;
    m->shared_ffn_dim     = shared_ffn_dim;
    m->moe_norm_topk_prob = 1u;
    m->moe_routing_kind   = (uint32_t)KONT_MOE_ROUTE_SOFTMAX;
    snprintf(m->arch_name, sizeof(m->arch_name), "qwen3next");
    snprintf(m->model_name, sizeof(m->model_name), "qwen3next-deltanet-%uL-%ud%s",
             n_layers, hidden_dim, n_routed_experts > 0u ? "-moe" : "");

    if (!kont_hybrid_ssm_recompute_slab_layout(m)) {
        kont_model_destroy(m);
        return NULL;
    }

    uint64_t rng = seed ? seed : 0x3141592653589793ULL;
    const uint32_t H     = hidden_dim;
    const uint32_t D_k   = ssm_n_heads * ssm_head_k_dim;
    const uint32_t D_v   = ssm_n_heads * ssm_head_v_dim;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const float s_h  = 1.0f / sqrtf((float)H);
    const float s_dv = 1.0f / sqrtf((float)D_v);
    const float s_f  = 1.0f / sqrtf((float)dense_ffn);

    m->tok_embed = ssm_alloc_seeded((size_t)vocab_size * H, 0.25f, &rng);
    m->rms_final = ssm_alloc_ones(H);
    m->lm_head   = ssm_alloc_seeded((size_t)vocab_size * H, s_h, &rng);
    if (!m->tok_embed || !m->rms_final || !m->lm_head) {
        kont_model_destroy(m);
        return NULL;
    }

    for (uint32_t l = 0u; l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att = ssm_alloc_ones(H);
        lw->rms_ffn = ssm_alloc_ones(H);
        if (!lw->rms_att || !lw->rms_ffn) { kont_model_destroy(m); return NULL; }

        if (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            lw->ssm_w_qkv  = ssm_alloc_seeded((size_t)D_qkv * H, s_h, &rng);
            lw->ssm_w_z    = ssm_alloc_seeded((size_t)D_v * H, s_h, &rng);
            lw->ssm_w_a    = ssm_alloc_seeded((size_t)ssm_n_heads * H, s_h * 0.5f, &rng);
            lw->ssm_w_b    = ssm_alloc_seeded((size_t)ssm_n_heads * H, s_h * 0.5f, &rng);
            lw->ssm_conv_w = ssm_alloc_seeded((size_t)D_qkv * ssm_conv_kernel, 0.5f, &rng);
            lw->ssm_a_bias = kont_alloc_aligned_f32(ssm_n_heads);
            lw->ssm_norm_w = ssm_alloc_ones(ssm_head_v_dim);
            lw->wo         = ssm_alloc_seeded((size_t)H * D_v, s_dv, &rng);
            if (!lw->ssm_w_qkv || !lw->ssm_w_z || !lw->ssm_w_a || !lw->ssm_w_b ||
                !lw->ssm_conv_w || !lw->ssm_a_bias || !lw->ssm_norm_w || !lw->wo) {
                kont_model_destroy(m);
                return NULL;
            }
            /* Mild positive decay bias so sigmoid(a) sits cleanly around ~0.75..0.90 */
            for (uint32_t h = 0u; h < ssm_n_heads; ++h) {
                lw->ssm_a_bias[h] = 1.2f + 0.1f * (float)(h % 4u);
            }
        } else {
            lw->wq = ssm_alloc_seeded((size_t)H * H, s_h, &rng);
            lw->wk = ssm_alloc_seeded((size_t)m->kv_dim * H, s_h, &rng);
            lw->wv = ssm_alloc_seeded((size_t)m->kv_dim * H, s_h, &rng);
            lw->wo = ssm_alloc_seeded((size_t)H * H, s_h, &rng);
            if (!lw->wq || !lw->wk || !lw->wv || !lw->wo) { kont_model_destroy(m); return NULL; }
            if (m->has_qk_norm) {
                lw->q_norm = ssm_alloc_ones(m->head_dim);
                lw->k_norm = ssm_alloc_ones(m->head_dim);
                if (!lw->q_norm || !lw->k_norm) { kont_model_destroy(m); return NULL; }
            }
        }

        if (n_routed_experts > 0u) {
            const float s_me = 1.0f / sqrtf((float)moe_ffn_dim);
            lw->moe_router      = ssm_alloc_seeded((size_t)n_routed_experts * H, s_h, &rng);
            lw->moe_router_bias = ssm_alloc_seeded(n_routed_experts, 0.05f, &rng);
            lw->moe_w_gate      = ssm_alloc_seeded((size_t)n_routed_experts * moe_ffn_dim * H, s_h, &rng);
            lw->moe_w_up        = ssm_alloc_seeded((size_t)n_routed_experts * moe_ffn_dim * H, s_h, &rng);
            lw->moe_w_down      = ssm_alloc_seeded((size_t)n_routed_experts * H * moe_ffn_dim, s_me, &rng);
            if (!lw->moe_router || !lw->moe_router_bias ||
                !lw->moe_w_gate || !lw->moe_w_up || !lw->moe_w_down) {
                kont_model_destroy(m);
                return NULL;
            }
            if (shared_ffn_dim > 0u) {
                const float s_sf = 1.0f / sqrtf((float)shared_ffn_dim);
                lw->moe_sh_gate = ssm_alloc_seeded((size_t)shared_ffn_dim * H, s_h, &rng);
                lw->moe_sh_up   = ssm_alloc_seeded((size_t)shared_ffn_dim * H, s_h, &rng);
                lw->moe_sh_down = ssm_alloc_seeded((size_t)H * shared_ffn_dim, s_sf, &rng);
                if (!lw->moe_sh_gate || !lw->moe_sh_up || !lw->moe_sh_down) {
                    kont_model_destroy(m);
                    return NULL;
                }
            }
        } else {
            lw->w_gate = ssm_alloc_seeded((size_t)dense_ffn * H, s_h, &rng);
            lw->w_up   = ssm_alloc_seeded((size_t)dense_ffn * H, s_h, &rng);
            lw->w_down = ssm_alloc_seeded((size_t)H * dense_ffn, s_f, &rng);
            if (!lw->w_gate || !lw->w_up || !lw->w_down) {
                kont_model_destroy(m);
                return NULL;
            }
        }
    }
    return m;
}

/* =========================================================================
 * Zero-Race Causal-Chain Partitioning (Lean Theorem 117)
 * ========================================================================= */

uint32_t kont_hybrid_build_causal_chains(const kont_batch_ctx_t *bc,
                                         uint32_t *chain_offsets,
                                         uint32_t *chain_rows) {
    if (!bc || !chain_offsets || !chain_rows || bc->cur_batch == 0u) return 0u;
    const uint32_t B = bc->cur_batch;
    uint8_t *visited = (uint8_t *)calloc(B, sizeof(uint8_t));
    if (!visited) return 0u;

    uint32_t n_chains = 0u;
    uint32_t cursor   = 0u;
    for (uint32_t b = 0u; b < B; ++b) {
        if (visited[b]) continue;
        kont_seq_t *seq = bc->seqs[b];
        uint32_t start = cursor;
        chain_offsets[n_chains] = start;
        for (uint32_t k = b; k < B; ++k) {
            if (!visited[k] && bc->seqs[k] == seq) {
                visited[k] = 1u;
                chain_rows[cursor++] = k;
            }
        }
        /* Insertion-sort this sequence's rows by strictly ascending `pos` */
        for (uint32_t i = start + 1u; i < cursor; ++i) {
            uint32_t key_row = chain_rows[i];
            uint32_t key_pos = bc->positions[key_row];
            uint32_t j = i;
            while (j > start && bc->positions[chain_rows[j - 1u]] > key_pos) {
                chain_rows[j] = chain_rows[j - 1u];
                j--;
            }
            chain_rows[j] = key_row;
        }
        /* Fail closed if duplicate positions exist for the same sequence */
        for (uint32_t i = start + 1u; i < cursor; ++i) {
            if (bc->positions[chain_rows[i]] == bc->positions[chain_rows[i - 1u]]) {
                free(visited);
                return 0u;
            }
        }
        n_chains++;
    }
    chain_offsets[n_chains] = cursor;
    free(visited);
    return n_chains;
}

/* =========================================================================
 * Hybrid Slab Pointers for GQA KV & DeltaNet SSM Snapshots
 * ========================================================================= */

static inline uint8_t *hybrid_layer_slab_ptr(const kont_model_t *m, const kont_arena_t *arena,
                                             int32_t block_id, uint32_t layer) {
    return arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block +
           m->layer_slab_offsets[layer];
}

static void hybrid_gqa_store_kv_slot(const kont_model_t *m, const kont_arena_t *arena,
                                     int32_t block_id, uint32_t layer, uint32_t slot,
                                     const float *k_vec, const float *v_vec) {
    const uint32_t KV = m->kv_dim;
    const uint32_t kv_dt = kont_model_kv_dtype(m);
    const size_t slot_b = (size_t)kont_kv_slot_bytes(KV, kv_dt);
    uint8_t *sp = hybrid_layer_slab_ptr(m, arena, block_id, layer) + (size_t)slot * slot_b;
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        uint32_t ng = KV >> 5u;
        int8_t *k_qs = (int8_t *)sp;
        int8_t *v_qs = (int8_t *)(sp + (size_t)KV);
        uint16_t *k_sc = (uint16_t *)(sp + 2u * (size_t)KV);
        uint16_t *v_sc = (uint16_t *)(sp + 2u * (size_t)KV + 2u * (size_t)ng);
        const float *vecs[2] = { k_vec, v_vec };
        int8_t      *qdst[2] = { k_qs, v_qs };
        uint16_t    *sdst[2] = { k_sc, v_sc };
        for (int which = 0; which < 2; ++which) {
            for (uint32_t g = 0u; g < ng; ++g) {
                const float *src = vecs[which] + (size_t)g * 32u;
                float amax = 0.0f;
                for (uint32_t i = 0u; i < 32u; ++i) {
                    float a = fabsf(src[i]);
                    if (a > amax) amax = a;
                }
                float d = amax / 127.0f;
                uint16_t dh = kont_pack_f16(d);
                sdst[which][g] = dh;
                float df = kont_f16_to_f32(dh);
                float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
                for (uint32_t i = 0u; i < 32u; ++i) {
                    int q = (int)lrintf(src[i] * inv);
                    if (q > 127) q = 127;
                    if (q < -127) q = -127;
                    qdst[which][(size_t)g * 32u + i] = (int8_t)q;
                }
            }
        }
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        uint16_t *kdst = (uint16_t *)sp;
        uint16_t *vdst = kdst + KV;
        for (uint32_t i = 0u; i < KV; ++i) {
            kdst[i] = kont_pack_f16(k_vec[i]);
            vdst[i] = kont_pack_f16(v_vec[i]);
        }
    } else {
        float *kdst = (float *)sp;
        float *vdst = kdst + KV;
        memcpy(kdst, k_vec, (size_t)KV * sizeof(float));
        memcpy(vdst, v_vec, (size_t)KV * sizeof(float));
    }
}

static void hybrid_gqa_attend_row(const kont_model_t *m, const kont_seq_t *seq,
                                  uint32_t layer, uint32_t pos, const float *q_row,
                                  float *att_buf, float *out_row) {
    const uint32_t hd     = m->head_dim;
    const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
    const uint32_t KV     = m->kv_dim;
    const uint32_t tpb    = m->tokens_per_block;
    const uint32_t kv_dt  = kont_model_kv_dtype(m);
    const size_t   slot_b = (size_t)kont_kv_slot_bytes(KV, kv_dt);
    const uint32_t ng     = KV >> 5u;
    const float    inv_sq = 1.0f / sqrtf((float)hd);

    for (uint32_t h = 0u; h < m->n_heads; ++h) {
        const float *qh = q_row + (size_t)h * hd;
        uint32_t kvh = h / kv_mul;
        float max_s = -FLT_MAX;
        for (uint32_t t = 0u; t <= pos; ++t) {
            int32_t bid = seq->block_ids[t / tpb];
            uint32_t sl = t % tpb;
            const uint8_t *sp = hybrid_layer_slab_ptr(m, seq->arena, bid, layer) + (size_t)sl * slot_b;
            float dot = 0.0f;
            if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
                const int8_t *k_qs = (const int8_t *)sp + (size_t)kvh * hd;
                const uint16_t *k_sc = (const uint16_t *)(sp + 2u * (size_t)KV) + (size_t)(kvh * (hd >> 5u));
                uint32_t hg = hd >> 5u;
                for (uint32_t g = 0u; g < hg; ++g) {
                    float sc = kont_f16_to_f32(k_sc[g]);
                    for (uint32_t i = 0u; i < 32u; ++i) {
                        dot += qh[(size_t)g * 32u + i] * ((float)k_qs[(size_t)g * 32u + i] * sc);
                    }
                }
            } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
                const uint16_t *kh = (const uint16_t *)sp + (size_t)kvh * hd;
                for (uint32_t i = 0u; i < hd; ++i) dot += qh[i] * kont_f16_to_f32(kh[i]);
            } else {
                const float *kh = (const float *)sp + (size_t)kvh * hd;
                for (uint32_t i = 0u; i < hd; ++i) dot += qh[i] * kh[i];
            }
            float s = dot * inv_sq;
            att_buf[t] = s;
            if (s > max_s) max_s = s;
        }
        float sum = 0.0f;
        for (uint32_t t = 0u; t <= pos; ++t) {
            att_buf[t] = expf(att_buf[t] - max_s);
            sum += att_buf[t];
        }
        float inv = 1.0f / sum;
        float *oh = out_row + (size_t)h * hd;
        memset(oh, 0, (size_t)hd * sizeof(float));
        for (uint32_t t = 0u; t <= pos; ++t) {
            float w = att_buf[t] * inv;
            int32_t bid = seq->block_ids[t / tpb];
            uint32_t sl = t % tpb;
            const uint8_t *sp = hybrid_layer_slab_ptr(m, seq->arena, bid, layer) + (size_t)sl * slot_b;
            if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
                const int8_t *v_qs = (const int8_t *)(sp + (size_t)KV) + (size_t)kvh * hd;
                const uint16_t *v_sc = (const uint16_t *)(sp + 2u * (size_t)KV + 2u * (size_t)ng) + (size_t)(kvh * (hd >> 5u));
                uint32_t hg = hd >> 5u;
                for (uint32_t g = 0u; g < hg; ++g) {
                    float sc = kont_f16_to_f32(v_sc[g]);
                    for (uint32_t i = 0u; i < 32u; ++i) {
                        oh[(size_t)g * 32u + i] += w * ((float)v_qs[(size_t)g * 32u + i] * sc);
                    }
                }
            } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
                const uint16_t *vh = (const uint16_t *)sp + KV + (size_t)kvh * hd;
                for (uint32_t i = 0u; i < hd; ++i) oh[i] += w * kont_f16_to_f32(vh[i]);
            } else {
                const float *vh = (const float *)sp + KV + (size_t)kvh * hd;
                for (uint32_t i = 0u; i < hd; ++i) oh[i] += w * vh[i];
            }
        }
    }
}

/* =========================================================================
 * Gated DeltaNet Causal-Chain Step With Immutable Block-Boundary Checkpoints
 * ========================================================================= */

static void load_ssm_snapshot_for_entry(const kont_model_t *m, const kont_seq_t *seq,
                                        uint32_t layer, uint32_t pos,
                                        float *conv_buf, size_t conv_elems,
                                        float *S_buf, size_t state_elems) {
    const uint32_t tpb = m->tokens_per_block;
    if (pos == 0u) {
        memset(conv_buf, 0, conv_elems * sizeof(float));
        memset(S_buf, 0, state_elems * sizeof(float));
        return;
    }
    /* Block-boundary immutability rule (Lean Thm 116):
     *   pos % tpb == 0 -> read finalized block (pos/tpb - 1) READ-ONLY!
     *   pos % tpb != 0 -> read COW-isolated writable block (pos/tpb)! */
    uint32_t src_blk_idx = ((pos % tpb) == 0u) ? ((pos / tpb) - 1u) : (pos / tpb);
    int32_t src_bid = seq->block_ids[src_blk_idx];
    const float *src = (const float *)hybrid_layer_slab_ptr(m, seq->arena, src_bid, layer);
    memcpy(conv_buf, src, conv_elems * sizeof(float));
    memcpy(S_buf, src + conv_elems, state_elems * sizeof(float));
}

static void store_ssm_snapshot_to_block(const kont_model_t *m, const kont_seq_t *seq,
                                        uint32_t layer, uint32_t pos,
                                        const float *conv_buf, size_t conv_elems,
                                        const float *S_buf, size_t state_elems) {
    uint32_t dst_blk_idx = pos / m->tokens_per_block;
    int32_t dst_bid = seq->block_ids[dst_blk_idx];
    float *dst = (float *)hybrid_layer_slab_ptr(m, seq->arena, dst_bid, layer);
    memcpy(dst, conv_buf, conv_elems * sizeof(float));
    memcpy(dst + conv_elems, S_buf, state_elems * sizeof(float));
}

static void run_deltanet_layer_chains(const kont_model_t *m, const kont_layer_weights_t *lw,
                                      const kont_batch_ctx_t *bc, uint32_t layer,
                                      uint32_t n_chains, const uint32_t *chain_offsets,
                                      const uint32_t *chain_rows,
                                      const float *qkv_all, const float *z_all,
                                      const float *a_all, const float *b_all,
                                      float *o_all, float *conv_buf, float *S_buf,
                                      float *qkv_act, float *qh_norm, float *kh_norm,
                                      float *raw_o,
                                      float *ring_layer_base, size_t ring_row_stride_f32) {
    const uint32_t n_h   = m->ssm_n_heads;
    const uint32_t d_k   = m->ssm_head_k_dim;
    const uint32_t d_v   = m->ssm_head_v_dim;
    const uint32_t d_c   = m->ssm_conv_kernel;
    const uint32_t D_k   = n_h * d_k;
    const uint32_t D_v   = n_h * d_v;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const uint32_t tpb   = m->tokens_per_block;
    const size_t conv_elems  = (size_t)(d_c - 1u) * (size_t)D_qkv;
    const size_t state_elems = (size_t)n_h * (size_t)d_k * (size_t)d_v;

    for (uint32_t g = 0u; g < n_chains; ++g) {
        uint32_t c_start = chain_offsets[g];
        uint32_t c_end   = chain_offsets[g + 1u];
        if (c_start >= c_end) continue;
        const kont_seq_t *seq = bc->seqs[chain_rows[c_start]];
        uint32_t prev_pos = 0u;

        for (uint32_t idx = c_start; idx < c_end; ++idx) {
            uint32_t b   = chain_rows[idx];
            uint32_t pos = bc->positions[b];

            if (idx == c_start) {
                load_ssm_snapshot_for_entry(m, seq, layer, pos, conv_buf, conv_elems, S_buf, state_elems);
            } else if (pos != prev_pos + 1u) {
                store_ssm_snapshot_to_block(m, seq, layer, prev_pos, conv_buf, conv_elems, S_buf, state_elems);
                load_ssm_snapshot_for_entry(m, seq, layer, pos, conv_buf, conv_elems, S_buf, state_elems);
            }

            /* 1. Causal depthwise conv1d + shift ring + SiLU */
            const float *qkv_in = qkv_all + (size_t)b * D_qkv;
            const uint32_t hist_taps = d_c - 1u;
            for (uint32_t c = 0u; c < D_qkv; ++c) {
                const float *cw = lw->ssm_conv_w + (size_t)c * d_c;
                float *ring = conv_buf + (size_t)c * hist_taps;
                float acc = 0.0f;
                for (uint32_t tap = 0u; tap < hist_taps; ++tap) {
                    acc += ring[tap] * cw[tap];
                }
                acc += qkv_in[c] * cw[hist_taps];
                for (uint32_t tap = 0u; tap + 1u < hist_taps; ++tap) {
                    ring[tap] = ring[tap + 1u];
                }
                if (hist_taps > 0u) ring[hist_taps - 1u] = qkv_in[c];
                qkv_act[c] = det_silu_f32(acc);
            }

            /* 2. Per-head L2-normalized Gated Delta Rule + Gated Output RMSNorm */
            const float *z_row = z_all + (size_t)b * D_v;
            const float *a_row = a_all + (size_t)b * n_h;
            const float *b_row = b_all + (size_t)b * n_h;
            float *o_row       = o_all + (size_t)b * D_v;

            for (uint32_t h = 0u; h < n_h; ++h) {
                const float *q_src = qkv_act + (size_t)h * d_k;
                const float *k_src = qkv_act + (size_t)D_k + (size_t)h * d_k;
                const float *v_src = qkv_act + (size_t)(2u * D_k) + (size_t)h * d_v;
                float q_ss = 0.0f, k_ss = 0.0f;
                for (uint32_t i = 0u; i < d_k; ++i) {
                    q_ss += q_src[i] * q_src[i];
                    k_ss += k_src[i] * k_src[i];
                }
                float inv_q = 1.0f / sqrtf(q_ss + m->rms_eps);
                float inv_k = 1.0f / sqrtf(k_ss + m->rms_eps);
                for (uint32_t i = 0u; i < d_k; ++i) {
                    qh_norm[i] = q_src[i] * inv_q;
                    kh_norm[i] = k_src[i] * inv_k;
                }

                float alpha = det_sigmoid_f32(a_row[h] + (lw->ssm_a_bias ? lw->ssm_a_bias[h] : 0.0f));
                float beta  = det_sigmoid_f32(b_row[h]);
                float *Sh   = S_buf + (size_t)h * d_k * d_v;

                for (uint32_t j = 0u; j < d_v; ++j) {
                    float pred = 0.0f;
                    for (uint32_t i = 0u; i < d_k; ++i) {
                        float s_dec = alpha * Sh[(size_t)i * d_v + j];
                        Sh[(size_t)i * d_v + j] = s_dec;
                        pred += s_dec * kh_norm[i];
                    }
                    float delta = beta * (v_src[j] - pred);
                    float ro = 0.0f;
                    for (uint32_t i = 0u; i < d_k; ++i) {
                        float s_new = Sh[(size_t)i * d_v + j] + kh_norm[i] * delta;
                        Sh[(size_t)i * d_v + j] = s_new;
                        ro += s_new * qh_norm[i];
                    }
                    raw_o[j] = ro;
                }

                float o_ss = 0.0f;
                for (uint32_t j = 0u; j < d_v; ++j) o_ss += raw_o[j] * raw_o[j];
                float inv_rms = 1.0f / sqrtf(o_ss / (float)d_v + m->rms_eps);
                const float *zh = z_row + (size_t)h * d_v;
                float *oh       = o_row + (size_t)h * d_v;
                for (uint32_t j = 0u; j < d_v; ++j) {
                    oh[j] = raw_o[j] * inv_rms * lw->ssm_norm_w[j] * det_silu_f32(zh[j]);
                }
            }

            /* 3. Capture exact per-step snapshot in speculative ring (ADR-0026, Lean Thm 120) */
            if (ring_layer_base) {
                float *rdst = ring_layer_base + (size_t)b * ring_row_stride_f32;
                if (conv_elems > 0u) memcpy(rdst, conv_buf, conv_elems * sizeof(float));
                memcpy(rdst + conv_elems, S_buf, state_elems * sizeof(float));
            }

            /* 4. Flush checkpoint strictly at block boundary (pos % tpb == tpb - 1) OR chain end (Lean Thm 117) */
            if (((pos % tpb) == (tpb - 1u)) || (idx + 1u == c_end)) {
                store_ssm_snapshot_to_block(m, seq, layer, pos, conv_buf, conv_elems, S_buf, state_elems);
            }
            prev_pos = pos;
        }
    }
}

/* ADR-0026 (Quint #34 & Lean Thms 120--121): Commit ONLY the SSM layer snapshots
 * for winning speculative row `win_row` into `seq->block_ids[win_blk]`, enforcing
 * defense-in-depth COW isolation and leaving all GQA KV layer slots untouched. */
int32_t kont_hybrid_ssm_commit_spec_row(const kont_model_t *m, kont_seq_t *seq,
                                        uint32_t win_blk, const kont_batch_ctx_t *bc,
                                        uint32_t win_row) {
    if (!m || !seq || !seq->arena || !bc) return 0;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || m->ssm_n_layers == 0u) return 1;
    if (!m->layer_kinds || !m->layer_slab_offsets || !bc->spec_ssm_ring) return 0;
    if (win_row >= bc->cur_batch || win_blk >= seq->num_blocks) return 0;

    size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    size_t row_b = (size_t)m->ssm_n_layers * ssm_layer_b;
    if (ssm_layer_b == 0u || ((size_t)(win_row + 1u) * row_b) > bc->spec_ssm_ring_cap_bytes) return 0;

    /* Defense-in-depth COW guard: NEVER mutate a shared slab (Quint #34 invSpecRingCowPreservesParent). */
    if (kont_seq_ensure_writable_block(seq, win_blk) < 0) return 0;
    int32_t dst_bid = seq->block_ids[win_blk];
    if (dst_bid < 0 || (uint32_t)dst_bid >= seq->arena->max_blocks) return 0;

    const uint8_t *src_row = bc->spec_ssm_ring + (size_t)win_row * row_b;
    uint8_t *dst_slab = seq->arena->slab_mem + (size_t)dst_bid * (size_t)seq->arena->bytes_per_block;
    uint32_t ssm_slot = 0u;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        if (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            memcpy(dst_slab + m->layer_slab_offsets[l],
                   src_row + (size_t)ssm_slot * ssm_layer_b,
                   ssm_layer_b);
            ssm_slot++;
        }
    }
    return 1;
}

/* =========================================================================
 * Complete 0-ULP Portable C11 SIMD Batch Forward Pass for Hybrid SSM Models
 * ========================================================================= */

int32_t kont_cpu_hybrid_ssm_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc,
                                       int32_t deterministic_gemm, int32_t compute_logits) {
    (void)deterministic_gemm;
    if (!m || !bc || bc->cur_batch == 0u || bc->cur_batch > bc->max_batch) return 0;
    if (!m->layer_kinds || !m->layer_slab_offsets || m->hybrid_slab_bytes == 0u) return 0;
    if (!kont_batch_ctx_ensure_cpu_scratch(bc, m, compute_logits != 0)) return 0;

    const uint32_t B     = bc->cur_batch;
    const uint32_t H     = m->hidden_dim;
    const uint32_t KV    = m->kv_dim;
    const uint32_t F     = m->ffn_dim;
    const uint32_t V     = m->vocab_size;
    const uint32_t n_h   = m->ssm_n_heads;
    const uint32_t d_k   = m->ssm_head_k_dim;
    const uint32_t d_v   = m->ssm_head_v_dim;
    const uint32_t d_c   = m->ssm_conv_kernel;
    const uint32_t D_k   = n_h * d_k;
    const uint32_t D_v   = n_h * d_v;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const size_t conv_elems  = (size_t)(d_c - 1u) * (size_t)D_qkv;
    const size_t state_elems = (size_t)n_h * (size_t)d_k * (size_t)d_v;

    /* Pass 1: validate batch, ensure COW-isolated writable blocks, load embeddings */
    for (uint32_t b = 0u; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        float *xrow = bc->X + (size_t)b * H;
        if (m->wt_tok_embed.data) {
            kont_cpu_dequant_wt_row(&m->wt_tok_embed, (uint32_t)tid, xrow, H);
        } else {
            memcpy(xrow, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
        }
    }

    uint32_t *chain_offsets = (uint32_t *)calloc((size_t)B + 1u, sizeof(uint32_t));
    uint32_t *chain_rows    = (uint32_t *)calloc(B, sizeof(uint32_t));
    float    *qkv_all       = (float *)calloc((size_t)B * D_qkv, sizeof(float));
    float    *z_all         = (float *)calloc((size_t)B * D_v, sizeof(float));
    float    *a_all         = (float *)calloc((size_t)B * n_h, sizeof(float));
    float    *b_all         = (float *)calloc((size_t)B * n_h, sizeof(float));
    float    *o_all         = (float *)calloc((size_t)B * D_v, sizeof(float));
    float    *conv_buf      = (float *)calloc(conv_elems > 0u ? conv_elems : 1u, sizeof(float));
    float    *S_buf         = (float *)calloc(state_elems > 0u ? state_elems : 1u, sizeof(float));
    float    *qkv_act       = (float *)calloc(D_qkv, sizeof(float));
    float    *qh_norm       = (float *)calloc(d_k, sizeof(float));
    float    *kh_norm       = (float *)calloc(d_k, sizeof(float));
    float    *raw_o         = (float *)calloc(d_v, sizeof(float));
    if (!chain_offsets || !chain_rows || !qkv_all || !z_all || !a_all || !b_all ||
        !o_all || !conv_buf || !S_buf || !qkv_act || !qh_norm || !kh_norm || !raw_o) {
        free(chain_offsets); free(chain_rows); free(qkv_all); free(z_all);
        free(a_all); free(b_all); free(o_all); free(conv_buf); free(S_buf);
        free(qkv_act); free(qh_norm); free(kh_norm); free(raw_o);
        return 0;
    }

    uint32_t n_chains = kont_hybrid_build_causal_chains(bc, chain_offsets, chain_rows);
    int ok = (n_chains > 0u) ? 1 : 0;
    const size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    const size_t ring_row_stride_f32 = ((size_t)m->ssm_n_layers * ssm_layer_b) / sizeof(float);
    const int capture_ring = (bc->spec_ssm_capture && bc->spec_ssm_ring &&
                              ((size_t)B * (size_t)m->ssm_n_layers * ssm_layer_b <= bc->spec_ssm_ring_cap_bytes));
    uint32_t ssm_slot = 0u;

    for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        for (uint32_t b = 0u; b < B; ++b) {
            kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, lw->rms_att,
                                     bc->XB + (size_t)b * H, H, m->rms_eps);
        }

        if (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            /* Batched 8-thread SIMD projections at full batch width B */
            kont_cpu_gemm_nt_weight_slice(qkv_all, bc->XB, lw->ssm_w_qkv, &lw->wt_ssm_qkv, 0u, B, D_qkv, H);
            kont_cpu_gemm_nt_weight_slice(z_all,   bc->XB, lw->ssm_w_z,   &lw->wt_ssm_z,   0u, B, D_v,   H);
            kont_cpu_gemm_nt_weight_slice(a_all,   bc->XB, lw->ssm_w_a,   &lw->wt_ssm_a,   0u, B, n_h,   H);
            kont_cpu_gemm_nt_weight_slice(b_all,   bc->XB, lw->ssm_w_b,   &lw->wt_ssm_b,   0u, B, n_h,   H);

            float *ring_layer_base = capture_ring
                ? (float *)(bc->spec_ssm_ring + (size_t)ssm_slot * ssm_layer_b)
                : NULL;
            run_deltanet_layer_chains(m, lw, bc, l, n_chains, chain_offsets, chain_rows,
                                      qkv_all, z_all, a_all, b_all, o_all,
                                      conv_buf, S_buf, qkv_act, qh_norm, kh_norm, raw_o,
                                      ring_layer_base, ring_row_stride_f32);
            ssm_slot++;
            /* Persistent (conv, S) state is now committed; skip O-proj/FFN on final prefill layer */
            if (!compute_logits && l + 1u == m->n_layers) break;

            kont_cpu_gemm_nt_weight_slice(bc->XB2, o_all, lw->wo, &lw->wt_o, 0u, B, H, D_v);
            for (size_t i = 0u; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
        } else {
            /* Standard GQA layer with optional QK-RMSNorm, RoPE, and F32/F16/Q8_0 KV at layer_slab_offsets[l] */
            kont_cpu_gemm_nt_weight_slice(bc->Q, bc->XB, lw->wq, &lw->wt_q, 0u, B, H,  H);
            kont_cpu_gemm_nt_weight_slice(bc->K, bc->XB, lw->wk, &lw->wt_k, 0u, B, KV, H);
            kont_cpu_gemm_nt_weight_slice(bc->V, bc->XB, lw->wv, &lw->wt_v, 0u, B, KV, H);

            for (uint32_t b = 0u; b < B; ++b) {
                uint32_t pos = bc->positions[b];
                kont_seq_t *seq = bc->seqs[b];
                float *qb = bc->Q + (size_t)b * H;
                float *kb = bc->K + (size_t)b * KV;
                float *vb = bc->V + (size_t)b * KV;
                if (m->has_qkv_bias && lw->bq && lw->bk && lw->bv) {
                    for (uint32_t i = 0u; i < H;  ++i) qb[i] += lw->bq[i];
                    for (uint32_t i = 0u; i < KV; ++i) { kb[i] += lw->bk[i]; vb[i] += lw->bv[i]; }
                }
                if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                    for (uint32_t h = 0u; h < m->n_heads; ++h) {
                        kont_mla_det_rmsnorm_f32(qb + (size_t)h * m->head_dim, lw->q_norm,
                                                 qb + (size_t)h * m->head_dim, m->head_dim, m->rms_eps);
                    }
                    for (uint32_t h = 0u; h < m->n_kv_heads; ++h) {
                        kont_mla_det_rmsnorm_f32(kb + (size_t)h * m->head_dim, lw->k_norm,
                                                 kb + (size_t)h * m->head_dim, m->head_dim, m->rms_eps);
                    }
                }
                for (uint32_t h = 0u; h < m->n_heads; ++h) {
                    kont_mla_apply_rope_single_head(qb + (size_t)h * m->head_dim, m->head_dim, pos, m->rope_theta, m->rope_neox);
                }
                for (uint32_t h = 0u; h < m->n_kv_heads; ++h) {
                    kont_mla_apply_rope_single_head(kb + (size_t)h * m->head_dim, m->head_dim, pos, m->rope_theta, m->rope_neox);
                }
                int32_t dst_bid = seq->block_ids[pos / m->tokens_per_block];
                uint32_t sl     = pos % m->tokens_per_block;
                hybrid_gqa_store_kv_slot(m, seq->arena, dst_bid, l, sl, kb, vb);
            }
            if (!compute_logits && l + 1u == m->n_layers) break;

            for (uint32_t b = 0u; b < B; ++b) {
                hybrid_gqa_attend_row(m, bc->seqs[b], l, bc->positions[b],
                                      bc->Q + (size_t)b * H, bc->att, bc->XB + (size_t)b * H);
            }
            kont_cpu_gemm_nt_weight_slice(bc->XB2, bc->XB, lw->wo, &lw->wt_o, 0u, B, H, H);
            for (size_t i = 0u; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
        }

        /* FFN RMSNorm + Expert-Grouped SIMD Sparse MoE OR Batched Dense SwiGLU + Residual */
        for (uint32_t b = 0u; b < B; ++b) {
            kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, lw->rms_ffn,
                                     bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        if (m->n_routed_experts > 0u && (lw->moe_router || lw->wt_moe_router.data)) {
            if (!kont_cpu_moe_ffn_batch(m, lw, bc->XB, bc->XB2, B)) { ok = 0; break; }
        } else {
            kont_cpu_gemm_nt_weight_slice(bc->HB,  bc->XB, lw->w_gate, &lw->wt_gate, 0u, B, F, H);
            kont_cpu_gemm_nt_weight_slice(bc->HB2, bc->XB, lw->w_up,   &lw->wt_up,   0u, B, F, H);
            for (size_t i = 0u; i < (size_t)B * F; ++i) {
                bc->HB[i] = det_silu_f32(bc->HB[i]) * bc->HB2[i];
            }
            kont_cpu_gemm_nt_weight_slice(bc->XB2, bc->HB, lw->w_down, &lw->wt_down, 0u, B, H, F);
        }
        for (size_t i = 0u; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
    }

    if (ok && compute_logits == 2) {
        for (uint32_t b = 0u; b < B; ++b) {
            if (bc->want_logits && bc->want_logits[b]) {
                kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, m->rms_final, bc->XB + (size_t)b * H, H, m->rms_eps);
                kont_cpu_gemm_nt_weight_slice(bc->logits + (size_t)b * V, bc->XB + (size_t)b * H,
                                              m->lm_head, &m->wt_lm_head, 0u, 1u, V, H);
                bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
            } else {
                bc->out_tokens[b] = -1;
            }
        }
    } else if (ok && compute_logits) {
        for (uint32_t b = 0u; b < B; ++b) {
            kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, m->rms_final, bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        kont_cpu_gemm_nt_weight_slice(bc->logits, bc->XB, m->lm_head, &m->wt_lm_head, 0u, B, V, H);
        for (uint32_t b = 0u; b < B; ++b) {
            bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
        }
    } else if (ok) {
        memset(bc->out_tokens, 0, (size_t)B * sizeof(int32_t));
    }

    free(chain_offsets); free(chain_rows); free(qkv_all); free(z_all);
    free(a_all); free(b_all); free(o_all); free(conv_buf); free(S_buf);
    free(qkv_act); free(qh_norm); free(kh_norm); free(raw_o);
    return ok ? (int32_t)B : 0;
}
