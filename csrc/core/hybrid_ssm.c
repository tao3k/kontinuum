/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 SIMD-Accelerated Runtime Engine & Factory for Hybrid Gated
 * DeltaNet Linear-Attention SSM + GQA + Sparse MoE (`KONT_STATE_SSM_SNAPSHOT = 2`)
 * with O(1) Block-Boundary COW Checkpoints & Zero-Race Causal-Chain Execution
 * (ADR-0025; Quint Spec #33; Lean 4 Theorems 116--119).
 */

#include "kont_internal.h"
#include "looped_depth.h"

#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <dispatch/dispatch.h>
#endif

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
    free(lw->ssm_conv_w);  lw->ssm_conv_w  = NULL;
    free(lw->ssm_a_bias);  lw->ssm_a_bias  = NULL;
    free(lw->ssm_a_scale); lw->ssm_a_scale = NULL;
    free(lw->ssm_norm_w);  lw->ssm_norm_w  = NULL;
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
    size_t d_k = (size_t)kont_model_ssm_n_k_heads(m) * (size_t)m->ssm_head_k_dim;
    size_t d_v = (size_t)m->ssm_n_heads * (size_t)m->ssm_head_v_dim;
    size_t d_qkv = 2u * d_k + d_v;
    size_t conv_elems = ((m->ssm_conv_kernel > 1u) ? (size_t)(m->ssm_conv_kernel - 1u) : 0u) * d_qkv;
    size_t conv_bytes = conv_elems * sizeof(float);
    size_t state_elems = (size_t)m->ssm_n_heads * (size_t)m->ssm_head_k_dim * (size_t)m->ssm_head_v_dim;
    size_t state_bytes = 0u;
    if (m->ssm_state_mode == 2u && m->ssm_head_k_dim == 128u) {
        /* Split-SoA Q8_0 per-64-elem half-column: [state_elems x int8] + [2 * n_heads * d_v x fp16 scale]. */
        size_t n_halves = (size_t)m->ssm_n_heads * (size_t)m->ssm_head_v_dim * 2u;
        state_bytes = state_elems * sizeof(int8_t) + n_halves * sizeof(uint16_t);
    } else if (m->ssm_state_mode == 1u) {
        state_bytes = state_elems * sizeof(uint16_t);
    } else {
        state_bytes = state_elems * sizeof(float);
    }
    return (uint32_t)align64_sz(conv_bytes + state_bytes);
}

int32_t kont_hybrid_ssm_recompute_slab_layout(kont_model_t *m) {
    if (!m || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || !m->layer_kinds) return 0;
    uint32_t alloc_p = 1u;
    if (m->loop_adapter && m->loop_adapter->max_passes > 1u) {
        const struct kont_looped_adapter *ad = m->loop_adapter;
        alloc_p = (ad->alloc_passes >= 1u) ? ad->alloc_passes : ad->active_passes;
        if (alloc_p < 1u) alloc_p = 1u;
        if (alloc_p > ad->max_passes) alloc_p = ad->max_passes;
    }
    uint32_t total_slots = m->n_layers + ((alloc_p > 1u && m->loop_adapter)
        ? (alloc_p - 1u) * m->loop_adapter->n_core : 0u);
    size_t  *new_offs     = (size_t *)calloc(total_slots, sizeof(size_t));
    size_t  *new_ssm_offs = (size_t *)calloc(total_slots, sizeof(size_t));
    uint8_t *new_kinds    = (uint8_t *)calloc(total_slots, sizeof(uint8_t));
    if (!new_offs || !new_ssm_offs || !new_kinds) {
        free(new_offs);
        free(new_ssm_offs);
        free(new_kinds);
        return 0;
    }
    /* ADR-0071 Step 1 identity-prefix layout: [Prelude | Core0 | Coda | Core1..Core(alloc_p-1)].
     * Pass-0 matches unlooped layer indexing (slot = l), Coda [core_end..n_layers) never shifts,
     * and zero dead pass slots are allocated above alloc_passes (72 vs 84 SSM on 27B T=3 = -14.3%). */
    memcpy(new_kinds, m->layer_kinds, (size_t)m->n_layers);
    if (m->loop_adapter && alloc_p > 1u) {
        const struct kont_looped_adapter *ad = m->loop_adapter;
        uint32_t slot = m->n_layers;
        for (uint32_t p = 1u; p < alloc_p; ++p) {
            for (uint32_t j = 0u; j < ad->n_core; ++j) new_kinds[slot++] = m->layer_kinds[ad->core_start + j];
        }
    }

    uint32_t kv_dt = kont_model_kv_dtype(m);
    size_t kv_slot_b = (size_t)kont_kv_slot_bytes(m->kv_dim, kv_dt);
    size_t gqa_layer_b = align64_sz((size_t)m->tokens_per_block * kv_slot_b);
    size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    if (ssm_layer_b == 0u) {
        free(new_offs);
        free(new_ssm_offs);
        free(new_kinds);
        return 0;
    }

    size_t off = 0u, ssm_off = 0u;
    uint32_t n_ssm = 0u, n_attn = 0u;
    for (uint32_t s = 0u; s < total_slots; ++s) {
        if (new_kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            if (m->ssm_decoupled_pool) {
                new_offs[s]     = 0u;
                new_ssm_offs[s] = ssm_off;
                ssm_off        += ssm_layer_b;
            } else {
                new_offs[s]     = off;
                new_ssm_offs[s] = off;
                off            += ssm_layer_b;
            }
            n_ssm++;
        } else {
            if (gqa_layer_b == 0u) {
                free(new_offs);
                free(new_ssm_offs);
                free(new_kinds);
                return 0;
            }
            new_offs[s]     = off;
            new_ssm_offs[s] = 0u;
            off            += gqa_layer_b;
            n_attn++;
        }
    }
    if (n_ssm == 0u || (off % KONT_CACHELINE) != 0u || (ssm_off % KONT_CACHELINE) != 0u ||
        (!m->ssm_decoupled_pool && off == 0u) ||
        (m->ssm_decoupled_pool && ssm_off == 0u)) {
        free(new_offs);
        free(new_ssm_offs);
        free(new_kinds);
        return 0;
    }
    /* Pure-SSM model in decoupled mode still needs a minimal 64B KV slab stride. */
    if (m->ssm_decoupled_pool && off == 0u) off = KONT_CACHELINE;
    free(m->layer_slab_offsets);
    free(m->ssm_slot_offsets);
    free(m->slot_kinds);
    m->layer_slab_offsets  = new_offs;
    m->ssm_slot_offsets    = new_ssm_offs;
    m->slot_kinds          = new_kinds;
    m->logical_cache_slots = total_slots;
    m->ssm_n_layers        = n_ssm;
    m->attn_n_layers       = n_attn;
    m->hybrid_slab_bytes   = off;
    m->ssm_pool_slot_bytes = m->ssm_decoupled_pool ? ssm_off : 0u;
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
    uint8_t visited_stk[256];
    uint8_t *visited = (B <= 256u) ? visited_stk : (uint8_t *)calloc(B, sizeof(uint8_t));
    if (!visited) return 0u;
    if (B <= 256u) memset(visited_stk, 0, B);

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
                if (visited != visited_stk) free(visited);
                return 0u;
            }
        }
        n_chains++;
    }
    chain_offsets[n_chains] = cursor;
    if (visited != visited_stk) free(visited);
    return n_chains;
}

/* Commit SSM snapshots from `spec_ssm_ring[ring_slot]` into `seq` with COW isolation.
 * BUG A fix (Step1SpecFrontierLayoutAndSparseRing Thm 6): zero-copy `is_tail` fast path
 * is ONLY sound when `allow_tail_fastpath && bc->spec_ssm_seq_mutated != 0u` (read-only
 * Spec-Tree leaves `seq->ssm_slot_id` untouched and MUST copy from `spec_ssm_ring`). */
#if defined(__APPLE__)
typedef struct {
    uint8_t *dst_slab; const uint8_t *src_row;
    const size_t *dst_offs; const uint32_t *src_slots; size_t ssm_layer_b;
} kont_ssm_copy_ctx_t;
static void kont_ssm_commit_layer_worker(void *vctx, size_t idx) {
    const kont_ssm_copy_ctx_t *c = (const kont_ssm_copy_ctx_t *)vctx;
    memcpy(c->dst_slab + c->dst_offs[idx], c->src_row + (size_t)c->src_slots[idx] * c->ssm_layer_b, c->ssm_layer_b);
}
#endif

int32_t kont_hybrid_ssm_commit_ring_slot(const kont_model_t *m, kont_seq_t *seq,
                                         uint32_t win_blk, const kont_batch_ctx_t *bc,
                                         uint32_t ring_slot, int allow_tail_fastpath,
                                         uint32_t win_row) {
    if (!m || !seq || !seq->arena || !bc) return 0;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || m->ssm_n_layers == 0u) return 1;
    if (!m->layer_kinds || !m->layer_slab_offsets || !bc->spec_ssm_ring) return 0;
    if (win_blk >= seq->num_blocks) return 0;

    if (m->ssm_decoupled_pool && allow_tail_fastpath && bc->spec_ssm_seq_mutated != 0u &&
        win_row < bc->cur_batch && seq->arena->ssm_pool && m->ssm_slot_offsets &&
        bc->seqs[win_row] == seq && seq->ssm_slot_id >= 0 &&
        (uint32_t)seq->ssm_slot_id < seq->arena->ssm_pool->max_blocks &&
        kont_slab_refcount(seq->arena->ssm_pool, seq->ssm_slot_id) <= 1u) {
        const uint32_t win_pos = bc->positions[win_row];
        const int32_t  win_sid = seq->ssm_slot_id;
        int is_tail = 1;
        for (uint32_t k = 0u; k < bc->cur_batch; ++k) {
            if (k != win_row && bc->seqs[k] && bc->seqs[k]->ssm_slot_id == win_sid &&
                bc->positions[k] > win_pos) {
                is_tail = 0;
                break;
            }
        }
        if (is_tail) return 1;
    }

    size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    size_t row_b = (size_t)m->ssm_n_layers * ssm_layer_b;
    if (ssm_layer_b == 0u || ((size_t)(ring_slot + 1u) * row_b) > bc->spec_ssm_ring_cap_bytes) return 0;

    const uint8_t *src_row = bc->spec_ssm_ring + (size_t)ring_slot * row_b;
    uint8_t *dst_slab = NULL;
    const size_t *ssm_offs = NULL;
    if (m->ssm_decoupled_pool) {
        if (!seq->arena->ssm_pool || !m->ssm_slot_offsets) return 0;
        int32_t dst_sid = kont_seq_ensure_writable_ssm_slot(seq);
        if (dst_sid < 0 || (uint32_t)dst_sid >= seq->arena->ssm_pool->max_blocks) return 0;
        dst_slab = seq->arena->ssm_pool->slab_mem +
                   (size_t)dst_sid * (size_t)seq->arena->ssm_pool->bytes_per_block;
        ssm_offs = m->ssm_slot_offsets;
    } else {
        if (kont_seq_ensure_writable_block(seq, win_blk) < 0) return 0;
        int32_t dst_bid = seq->block_ids[win_blk];
        if (dst_bid < 0 || (uint32_t)dst_bid >= seq->arena->max_blocks) return 0;
        dst_slab = seq->arena->slab_mem + (size_t)dst_bid * (size_t)seq->arena->bytes_per_block;
        ssm_offs = m->layer_slab_offsets;
    }
    const uint32_t total_slots = (m->logical_cache_slots > 0u) ? m->logical_cache_slots : m->n_layers;
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    const struct kont_looped_adapter *ad = m->loop_adapter;
    const uint32_t active_slots = (ad && ad->active_passes >= 1u)
        ? (m->n_layers + (ad->active_passes - 1u) * ad->n_core) : total_slots;
    const uint32_t limit = (active_slots < total_slots) ? active_slots : total_slots;
    uint32_t ssm_slot = 0u;
#if defined(__APPLE__)
    size_t par_dst_offs[256]; uint32_t par_src_slots[256]; uint32_t n_par = 0u;
    if (limit <= 256u) {
        for (uint32_t s = 0u; s < limit; ++s) {
            if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
                par_dst_offs[n_par] = ssm_offs[s]; par_src_slots[n_par++] = ssm_slot++;
            }
        }
        if (n_par >= 8u && (size_t)n_par * ssm_layer_b >= (4u << 20u)) {
            kont_ssm_copy_ctx_t cctx = { dst_slab, src_row, par_dst_offs, par_src_slots, ssm_layer_b };
            dispatch_apply_f((size_t)n_par, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0),
                             &cctx, kont_ssm_commit_layer_worker);
            return 1;
        }
        for (uint32_t i = 0u; i < n_par; ++i) {
            memcpy(dst_slab + par_dst_offs[i], src_row + (size_t)par_src_slots[i] * ssm_layer_b, ssm_layer_b);
        }
        return 1;
    }
#endif
    for (uint32_t s = 0u; s < limit; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            memcpy(dst_slab + ssm_offs[s], src_row + (size_t)ssm_slot * ssm_layer_b, ssm_layer_b);
            ssm_slot++;
        }
    }
    return 1;
}

int32_t kont_hybrid_ssm_commit_spec_row(const kont_model_t *m, kont_seq_t *seq,
                                        uint32_t win_blk, const kont_batch_ctx_t *bc,
                                        uint32_t win_row) {
    if (!bc || win_row >= bc->cur_batch) return 0;
    return kont_hybrid_ssm_commit_ring_slot(m, seq, win_blk, bc, win_row, 1, win_row);
}

/* Wave B3-B: Snapshot ONLY Prelude + Core Pass 0 SSM slots (`s < ad->core_end`)
 * from `seq` into `bc->spec_ssm_ring[row_idx]` after a `T=1` draft step so a
 * subsequent `T=target` `RESUME_CORE1` wave can skip Prelude + Core0 while still
 * preserving exact rollback snapshots across every speculative row. */
int32_t kont_hybrid_ssm_capture_prelude_core0_row(const kont_model_t *m, const kont_seq_t *seq,
                                                  uint32_t blk_idx, kont_batch_ctx_t *bc,
                                                  uint32_t row_idx) {
    if (!m || !seq || !seq->arena || !bc || !m->loop_adapter) return 0;
    if (m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || m->ssm_n_layers == 0u) return 1;
    if (!m->layer_kinds || !m->layer_slab_offsets || !bc->spec_ssm_ring) return 0;

    const size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    const size_t row_b = (size_t)m->ssm_n_layers * ssm_layer_b;
    if (ssm_layer_b == 0u || ((size_t)(row_idx + 1u) * row_b) > bc->spec_ssm_ring_cap_bytes) return 0;

    const uint8_t *src_slab = NULL;
    const size_t *ssm_offs = NULL;
    if (m->ssm_decoupled_pool) {
        if (!seq->arena->ssm_pool || !m->ssm_slot_offsets || seq->ssm_slot_id < 0 ||
            (uint32_t)seq->ssm_slot_id >= seq->arena->ssm_pool->max_blocks) return 0;
        src_slab = seq->arena->ssm_pool->slab_mem +
                   (size_t)seq->ssm_slot_id * (size_t)seq->arena->ssm_pool->bytes_per_block;
        ssm_offs = m->ssm_slot_offsets;
    } else {
        if (blk_idx >= seq->num_blocks) return 0;
        int32_t bid = seq->block_ids[blk_idx];
        if (bid < 0 || (uint32_t)bid >= seq->arena->max_blocks) return 0;
        src_slab = seq->arena->slab_mem + (size_t)bid * (size_t)seq->arena->bytes_per_block;
        ssm_offs = m->layer_slab_offsets;
    }

    uint8_t *dst_row = bc->spec_ssm_ring + (size_t)row_idx * row_b;
    const uint32_t total_slots = (m->logical_cache_slots > 0u) ? m->logical_cache_slots : m->n_layers;
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    const uint32_t core_end = m->loop_adapter->core_end;
    uint32_t ssm_slot = 0u;
    for (uint32_t s = 0u; s < total_slots && s < core_end; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            memcpy(dst_row + (size_t)ssm_slot * ssm_layer_b,
                   src_slab + ssm_offs[s],
                   ssm_layer_b);
            ssm_slot++;
        }
    }
    return 1;
}

/* Wave B3-B: Restore ONLY Coda SSM slots (`s >= core_start + max_passes * n_core`)
 * on `dst_seq` from pre-draft committed `src_seq` before launching a `T=target`
 * `RESUME_CORE1` wave (Prelude+Core0 remain at draft state; Core1..Core_{T-1}
 * were untouched by T=1 draft and already match `src_seq`!). */
int32_t kont_hybrid_ssm_restore_coda_from_seq(const kont_model_t *m, kont_seq_t *dst_seq,
                                              const kont_seq_t *src_seq, uint32_t cur_pos) {
    if (!m || !dst_seq || !src_seq || !dst_seq->arena || !src_seq->arena || !m->loop_adapter) return 0;
    if (cur_pos == 0u || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || m->ssm_n_layers == 0u) return 1;
    if (!m->layer_kinds || !m->layer_slab_offsets) return 0;

    const size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    if (ssm_layer_b == 0u) return 0;

    const uint8_t *src_slab = NULL;
    uint8_t *dst_slab = NULL;
    const size_t *ssm_offs = NULL;
    if (m->ssm_decoupled_pool) {
        if (src_seq->ssm_slot_id < 0) return 1;
        if (!dst_seq->arena->ssm_pool || !src_seq->arena->ssm_pool || !m->ssm_slot_offsets) return 0;
        int32_t dst_sid = kont_seq_ensure_writable_ssm_slot(dst_seq);
        if (dst_sid < 0 || (uint32_t)dst_sid >= dst_seq->arena->ssm_pool->max_blocks ||
            (uint32_t)src_seq->ssm_slot_id >= src_seq->arena->ssm_pool->max_blocks) return 0;
        src_slab = src_seq->arena->ssm_pool->slab_mem +
                   (size_t)src_seq->ssm_slot_id * (size_t)src_seq->arena->ssm_pool->bytes_per_block;
        dst_slab = dst_seq->arena->ssm_pool->slab_mem +
                   (size_t)dst_sid * (size_t)dst_seq->arena->ssm_pool->bytes_per_block;
        ssm_offs = m->ssm_slot_offsets;
    } else {
        if ((cur_pos % m->tokens_per_block) == 0u) return 1; /* prev block untouched by draft */
        uint32_t cur_blk = cur_pos / m->tokens_per_block;
        if (cur_blk >= src_seq->num_blocks || cur_blk >= dst_seq->num_blocks) return 0;
        if (kont_seq_ensure_writable_block(dst_seq, cur_blk) < 0) return 0;
        int32_t sbid = src_seq->block_ids[cur_blk];
        int32_t dbid = dst_seq->block_ids[cur_blk];
        if (sbid < 0 || dbid < 0 ||
            (uint32_t)sbid >= src_seq->arena->max_blocks ||
            (uint32_t)dbid >= dst_seq->arena->max_blocks) return 0;
        src_slab = src_seq->arena->slab_mem + (size_t)sbid * (size_t)src_seq->arena->bytes_per_block;
        dst_slab = dst_seq->arena->slab_mem + (size_t)dbid * (size_t)dst_seq->arena->bytes_per_block;
        ssm_offs = m->layer_slab_offsets;
    }

    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    const uint32_t coda_start = m->loop_adapter->core_end;
    const uint32_t coda_end   = m->n_layers;
    for (uint32_t s = coda_start; s < coda_end; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            memcpy(dst_slab + ssm_offs[s], src_slab + ssm_offs[s], ssm_layer_b);
        }
    }
    return 1;
}

/* Stage XX: Advise page-aligned anonymous `looped_coda_ssm_buf` pages back to the OS
 * (`MADV_FREE_REUSABLE` on Darwin / `MADV_DONTNEED` on Linux) right after Coda restore
 * or on idle drain so the 16 MiB/seq temporary backup has zero steady-state footprint. */
uint64_t kont_batch_advise_looped_coda_idle(kont_batch_ctx_t *bc) {
    if (!bc || !bc->looped_coda_ssm_buf || bc->looped_coda_ssm_cap == 0u) return 0ULL;
    long ps = sysconf(_SC_PAGESIZE);
    size_t page_sz = (ps >= 4096L) ? (size_t)ps : 4096u;
    uintptr_t lo = ((uintptr_t)bc->looped_coda_ssm_buf + (page_sz - 1u)) & ~(page_sz - 1u);
    uintptr_t hi = ((uintptr_t)(bc->looped_coda_ssm_buf + bc->looped_coda_ssm_cap)) & ~(page_sz - 1u);
    if (hi <= lo) return 0ULL;
    size_t len = (size_t)(hi - lo);
#if defined(MADV_FREE_REUSABLE)
    if (madvise((void *)lo, len, MADV_FREE_REUSABLE) == 0) return (uint64_t)len;
#elif defined(MADV_FREE)
    if (madvise((void *)lo, len, MADV_FREE) == 0) return (uint64_t)len;
#elif defined(MADV_DONTNEED)
    if (madvise((void *)lo, len, MADV_DONTNEED) == 0) return (uint64_t)len;
#endif
    return 0ULL;
}

/* Wave B3-B / Stage XX zero-fork Coda-only SSM backup/restore (slot-indexed for K >= 1). */
int32_t kont_hybrid_ssm_backup_coda_slot_at(const kont_model_t *m, const kont_seq_t *seq,
                                            uint32_t cur_pos, kont_batch_ctx_t *bc,
                                            uint32_t slot_idx, uint32_t total_slots_needed) {
    if (!m || !seq || !seq->arena || !bc || !m->loop_adapter) return 0;
    if (cur_pos == 0u || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || m->ssm_n_layers == 0u) return 1;
    if (!m->layer_kinds || !m->layer_slab_offsets) return 0;
    if (total_slots_needed <= slot_idx) total_slots_needed = slot_idx + 1u;

    const uint8_t *src_slab = NULL;
    const size_t *ssm_offs = NULL;
    if (m->ssm_decoupled_pool) {
        if (seq->ssm_slot_id < 0) return 1;
        if (!seq->arena->ssm_pool || !m->ssm_slot_offsets ||
            (uint32_t)seq->ssm_slot_id >= seq->arena->ssm_pool->max_blocks) return 0;
        src_slab = seq->arena->ssm_pool->slab_mem +
                   (size_t)seq->ssm_slot_id * (size_t)seq->arena->ssm_pool->bytes_per_block;
        ssm_offs = m->ssm_slot_offsets;
    } else {
        if ((cur_pos % m->tokens_per_block) == 0u) return 1;
        uint32_t cur_blk = cur_pos / m->tokens_per_block;
        if (cur_blk >= seq->num_blocks) return 0;
        int32_t bid = seq->block_ids[cur_blk];
        if (bid < 0 || (uint32_t)bid >= seq->arena->max_blocks) return 0;
        src_slab = seq->arena->slab_mem + (size_t)bid * (size_t)seq->arena->bytes_per_block;
        ssm_offs = m->layer_slab_offsets;
    }

    const size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    const uint32_t coda_start = m->loop_adapter->core_end;
    const uint32_t coda_end   = m->n_layers;
    uint32_t n_coda_ssm = 0u;
    for (uint32_t s = coda_start; s < coda_end; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) n_coda_ssm++;
    }
    if (n_coda_ssm == 0u) return 1;
    const size_t per_seq_b = (size_t)n_coda_ssm * ssm_layer_b;
    const size_t need_b = (size_t)total_slots_needed * per_seq_b;
    if (bc->looped_coda_ssm_cap < need_b) {
        long ps = sysconf(_SC_PAGESIZE);
        size_t page_sz = (ps >= 4096L) ? (size_t)ps : 4096u;
        size_t alloc_b = (need_b + page_sz - 1u) & ~(page_sz - 1u);
#if defined(MAP_ANON)
        const int map_anon = MAP_ANON;
#elif defined(MAP_ANONYMOUS)
        const int map_anon = MAP_ANONYMOUS;
#else
        const int map_anon = 0;
#endif
        void *nb = mmap(NULL, alloc_b, PROT_READ | PROT_WRITE, MAP_PRIVATE | map_anon, -1, 0);
        if (nb == MAP_FAILED) return 0;
        if (bc->looped_coda_ssm_buf && bc->looped_coda_ssm_cap > 0u) {
            size_t preserve_b = (size_t)slot_idx * per_seq_b;
            if (preserve_b > bc->looped_coda_ssm_cap) preserve_b = bc->looped_coda_ssm_cap;
            if (preserve_b > 0u) memcpy(nb, bc->looped_coda_ssm_buf, preserve_b);
            munmap(bc->looped_coda_ssm_buf, bc->looped_coda_ssm_cap);
        }
        bc->looped_coda_ssm_buf = (uint8_t *)nb;
        bc->looped_coda_ssm_cap = alloc_b;
    }
    uint8_t *dst_base = bc->looped_coda_ssm_buf + (size_t)slot_idx * per_seq_b;
    uint32_t idx = 0u;
    for (uint32_t s = coda_start; s < coda_end; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            memcpy(dst_base + (size_t)idx * ssm_layer_b,
                   src_slab + ssm_offs[s], ssm_layer_b);
            idx++;
        }
    }
    return 1;
}

int32_t kont_hybrid_ssm_restore_coda_slot_at(const kont_model_t *m, kont_seq_t *seq,
                                             uint32_t cur_pos, const kont_batch_ctx_t *bc,
                                             uint32_t slot_idx) {
    if (!m || !seq || !seq->arena || !bc || !m->loop_adapter) return 0;
    if (cur_pos == 0u || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || m->ssm_n_layers == 0u) return 1;
    if (!m->layer_kinds || !m->layer_slab_offsets) return 0;

    uint8_t *dst_slab = NULL;
    const size_t *ssm_offs = NULL;
    if (m->ssm_decoupled_pool) {
        if (seq->ssm_slot_id < 0) return 1;
        if (!seq->arena->ssm_pool || !m->ssm_slot_offsets) return 0;
        int32_t dst_sid = kont_seq_ensure_writable_ssm_slot(seq);
        if (dst_sid < 0 || (uint32_t)dst_sid >= seq->arena->ssm_pool->max_blocks) return 0;
        dst_slab = seq->arena->ssm_pool->slab_mem +
                   (size_t)dst_sid * (size_t)seq->arena->ssm_pool->bytes_per_block;
        ssm_offs = m->ssm_slot_offsets;
    } else {
        if ((cur_pos % m->tokens_per_block) == 0u) return 1;
        uint32_t cur_blk = cur_pos / m->tokens_per_block;
        if (cur_blk >= seq->num_blocks || kont_seq_ensure_writable_block(seq, cur_blk) < 0) return 0;
        int32_t bid = seq->block_ids[cur_blk];
        if (bid < 0 || (uint32_t)bid >= seq->arena->max_blocks) return 0;
        dst_slab = seq->arena->slab_mem + (size_t)bid * (size_t)seq->arena->bytes_per_block;
        ssm_offs = m->layer_slab_offsets;
    }

    const size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    const uint32_t coda_start = m->loop_adapter->core_end;
    const uint32_t coda_end   = m->n_layers;
    uint32_t n_coda_ssm = 0u;
    for (uint32_t s = coda_start; s < coda_end; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) n_coda_ssm++;
    }
    if (n_coda_ssm == 0u) return 1;
    const size_t per_seq_b = (size_t)n_coda_ssm * ssm_layer_b;
    if (!bc->looped_coda_ssm_buf || ((size_t)(slot_idx + 1u) * per_seq_b) > bc->looped_coda_ssm_cap) return 0;
    const uint8_t *src_base = bc->looped_coda_ssm_buf + (size_t)slot_idx * per_seq_b;
    uint32_t idx = 0u;
    for (uint32_t s = coda_start; s < coda_end; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            memcpy(dst_slab + ssm_offs[s],
                   src_base + (size_t)idx * ssm_layer_b, ssm_layer_b);
            idx++;
        }
    }
    return 1;
}

int32_t kont_hybrid_ssm_backup_coda_slots(const kont_model_t *m, const kont_seq_t *seq,
                                          uint32_t cur_pos, kont_batch_ctx_t *bc) {
    return kont_hybrid_ssm_backup_coda_slot_at(m, seq, cur_pos, bc, 0u, 1u);
}

int32_t kont_hybrid_ssm_restore_coda_slots(const kont_model_t *m, kont_seq_t *seq,
                                           uint32_t cur_pos, kont_batch_ctx_t *bc) {
    int32_t ok = kont_hybrid_ssm_restore_coda_slot_at(m, seq, cur_pos, bc, 0u);
    (void)kont_batch_advise_looped_coda_idle(bc);
    return ok;
}
