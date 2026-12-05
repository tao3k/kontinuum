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
        if (m->wt_tok_embed.data) kont_cpu_dequant_wt_row(&m->wt_tok_embed, tid, x_tmp, H);
        else memcpy(x_tmp, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
        kont_cpu_gemm_nt_weight_slice(tmp_lat, x_tmp, lw->mla_w_dkv, &lw->wt_mla_dkv, 0u, 1u, r_kv, H);
        kont_mla_det_rmsnorm_f32(tmp_lat, lw->mla_kv_norm, tmp_lat, r_kv, m->rms_eps);
        kont_cpu_gemm_nt_weight_slice(tmp_lat + r_kv, x_tmp, lw->mla_w_kr, &lw->wt_mla_kr, 0u, 1u, d_rp, H);
        kont_mla_apply_rope_single_head(tmp_lat + r_kv, d_rp, t, m->rope_theta, m->rope_neox);
        kont_mla_store_latent_slot(m, arena, seq->block_ids[t / m->tokens_per_block], 0u, t % m->tokens_per_block, tmp_lat);
    }

    uint32_t qtid = 3u % m->vocab_size;
    if (m->wt_tok_embed.data) kont_cpu_dequant_wt_row(&m->wt_tok_embed, qtid, x_tmp, H);
    else memcpy(x_tmp, m->tok_embed + (size_t)qtid * H, (size_t)H * sizeof(float));
    kont_cpu_gemm_nt_weight_slice(q_row, x_tmp, lw->mla_w_q, &lw->wt_mla_q, 0u, 1u, n_h * q_hd, H);
    for (uint32_t h = 0u; h < n_h; ++h) {
        kont_mla_apply_rope_single_head(q_row + (size_t)h * q_hd + d_np, d_rp, seq_len - 1u, m->rope_theta, m->rope_neox);
    }

    kont_mla_attend_row_absorbed(m, lw, seq, 0u, seq_len - 1u, q_row, out_abs,
                                 tmp_qabs, tmp_lat, tmp_olat, row_buf, blk_sc, blk_sl);

    const float inv_sq = 1.0f / sqrtf((float)q_hd);
    for (uint32_t h = 0u; h < n_h; ++h) {
        const float *q_nope = q_row + (size_t)h * q_hd;
        const float *q_pe   = q_nope + d_np;
        float max_s = -FLT_MAX;
        for (uint32_t t = 0u; t < seq_len; ++t) {
            kont_mla_load_latent_slot(m, arena, seq->block_ids[t / m->tokens_per_block], 0u, t % m->tokens_per_block, tmp_lat);
            kont_cpu_gemm_nt_weight_slice(k_dec, tmp_lat, lw->mla_w_uk, &lw->wt_mla_uk, h * d_np, 1u, d_np, r_kv);
            float sc = (kont_cpu_dot_f32_0ulp(q_nope, k_dec, d_np) +
                        kont_cpu_dot_f32_0ulp(q_pe, tmp_lat + r_kv, d_rp)) * inv_sq;
            att_buf[t] = sc;
            if (sc > max_s) max_s = sc;
        }
        float sum_e = 0.0f;
        for (uint32_t t = 0u; t < seq_len; ++t) { att_buf[t] = expf(att_buf[t] - max_s); sum_e += att_buf[t]; }
        float *oh = out_ref + (size_t)h * d_v;
        memset(oh, 0, (size_t)d_v * sizeof(float));
        for (uint32_t t = 0u; t < seq_len; ++t) {
            float w = att_buf[t] / sum_e;
            kont_mla_load_latent_slot(m, arena, seq->block_ids[t / m->tokens_per_block], 0u, t % m->tokens_per_block, tmp_lat);
            kont_cpu_gemm_nt_weight_slice(v_dec, tmp_lat, lw->mla_w_uv, &lw->wt_mla_uv, h * d_v, 1u, d_v, r_kv);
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
