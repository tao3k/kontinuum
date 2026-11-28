/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Parallel multi-threaded Q4_0 (4.5 bits/weight, group_size=32, 16B split-SoA)
 * quantizer, atomic binary `.bin` weight cache, and multi-shard HF Q4 loader.
 */

#include "kontinuum_internal.h"

#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    uint8_t       *dst_q4;
    const uint8_t *src;
    uint32_t       N;
    uint32_t       K;
    uint32_t       r0;
    uint32_t       r1;
    int            src_kind; /* 0 = BF16, 1 = F16, 2 = F32 */
} kont_q4_job_t;

static void *q4_quantize_worker(void *arg) {
    kont_q4_job_t *job = (kont_q4_job_t *)arg;
    const uint32_t nb = job->K / 32u;
    const size_t qs_off = kont_q4_qs_bytes(job->N, job->K);
    uint32_t *qs_u32 = (uint32_t *)job->dst_q4;
    uint16_t *scales = (uint16_t *)(job->dst_q4 + qs_off);

    float vals[32];
    for (uint32_t r = job->r0; r < job->r1; ++r) {
        const size_t row_elem_off = (size_t)r * job->K;
        for (uint32_t b = 0; b < nb; ++b) {
            const size_t base = row_elem_off + (size_t)b * 32u;
            float amax = 0.0f;
            if (job->src_kind == 0) {
                const uint16_t *s16 = (const uint16_t *)job->src + base;
                for (uint32_t i = 0; i < 32u; ++i) {
                    float v = kont_bf16_to_f32(s16[i]);
                    vals[i] = v;
                    float av = fabsf(v);
                    if (av > amax) amax = av;
                }
            } else if (job->src_kind == 1) {
                const uint16_t *s16 = (const uint16_t *)job->src + base;
                for (uint32_t i = 0; i < 32u; ++i) {
                    float v = kont_f16_to_f32(s16[i]);
                    vals[i] = v;
                    float av = fabsf(v);
                    if (av > amax) amax = av;
                }
            } else {
                const float *sf = (const float *)job->src + base;
                for (uint32_t i = 0; i < 32u; ++i) {
                    float v = sf[i];
                    vals[i] = v;
                    float av = fabsf(v);
                    if (av > amax) amax = av;
                }
            }

            float d = amax / 7.0f;
            float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
            scales[(size_t)r * nb + b] = kont_pack_f16(d);

            uint32_t *out4 = qs_u32 + ((size_t)r * nb + b) * 4u;
            for (uint32_t w = 0; w < 4u; ++w) {
                uint32_t packed = 0u;
                for (uint32_t j = 0; j < 8u; ++j) {
                    float qf = vals[w * 8u + j] * inv_d + 8.5f;
                    int qi = (int)floorf(qf);
                    if (qi < 0) qi = 0;
                    if (qi > 15) qi = 15;
                    packed |= ((uint32_t)qi) << (j * 4u);
                }
                out4[w] = packed;
            }
        }
    }
    return NULL;
}

static int load_tensor_q4_from_mmap(uint8_t *dst_q4, uint32_t N, uint32_t K,
                                    const uint8_t *data_base, size_t data_size,
                                    const char *dtype, size_t s0, size_t s1) {
    if ((K & 31u) != 0u || s1 < s0 || s1 > data_size) return 0;
    size_t nbytes = s1 - s0;
    size_t count = (size_t)N * K;
    int src_kind = -1;
    if (strcmp(dtype, "BF16") == 0) {
        if (nbytes != count * sizeof(uint16_t)) return 0;
        src_kind = 0;
    } else if (strcmp(dtype, "F16") == 0) {
        if (nbytes != count * sizeof(uint16_t)) return 0;
        src_kind = 1;
    } else if (strcmp(dtype, "F32") == 0) {
        if (nbytes != count * sizeof(float)) return 0;
        src_kind = 2;
    } else {
        return 0;
    }

    const uint8_t *src = data_base + s0;
    uint32_t pcores = kont_hw_pcore_count();
    uint32_t max_t = (pcores >= 8u) ? 8u : (pcores > 0u ? pcores : 1u);
    uint32_t n_threads = (N >= 1024u) ? max_t : ((N >= 256u && max_t >= 4u) ? 4u : 1u);
    if (n_threads == 1u) {
        kont_q4_job_t job = {dst_q4, src, N, K, 0, N, src_kind};
        q4_quantize_worker(&job);
        return 1;
    }
    pthread_t tids[8];
    kont_q4_job_t jobs[8];
    uint32_t chunk = (N + n_threads - 1u) / n_threads;
    uint32_t launched = 0;
    for (uint32_t t = 0; t < n_threads; ++t) {
        uint32_t r0 = t * chunk;
        uint32_t r1 = r0 + chunk;
        if (r0 >= N) break;
        if (r1 > N) r1 = N;
        jobs[launched] = (kont_q4_job_t){dst_q4, src, N, K, r0, r1, src_kind};
        pthread_create(&tids[launched], NULL, q4_quantize_worker, &jobs[launched]);
        launched++;
    }
    for (uint32_t t = 0; t < launched; ++t) pthread_join(tids[t], NULL);
    return 1;
}

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t n_layers;
    uint32_t hidden_dim;
    uint32_t n_heads;
    uint32_t n_kv_heads;
    uint32_t ffn_dim;
    uint32_t vocab_size;
    uint32_t tie_emb;
    uint32_t has_qkv_bias;
    float    rms_eps;
    float    rope_theta;
} kont_q4_cache_hdr_t;

#define KONT_Q4_CACHE_MAGIC 0x4B4E5451u

static int q4_cache_try_load(kont_model_t *m, const char *cache_path) {
    FILE *fp = fopen(cache_path, "rb");
    if (!fp) return 0;
    kont_q4_cache_hdr_t h;
    if (fread(&h, sizeof(h), 1, fp) != 1 ||
        h.magic != KONT_Q4_CACHE_MAGIC || h.version != 1u ||
        h.n_layers != m->n_layers || h.hidden_dim != m->hidden_dim ||
        h.ffn_dim != m->ffn_dim || h.vocab_size != m->vocab_size) {
        fclose(fp);
        return 0;
    }
    m->tie_word_embeddings = h.tie_emb;
    m->has_qkv_bias = h.has_qkv_bias;
    m->rms_eps = h.rms_eps;
    m->rope_theta = h.rope_theta;

    size_t emb_b  = kont_q4_matrix_bytes(m->vocab_size, m->hidden_dim);
    size_t wq_b   = kont_q4_matrix_bytes(m->hidden_dim, m->hidden_dim);
    size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, m->hidden_dim);
    size_t wffn_b = kont_q4_matrix_bytes(m->ffn_dim, m->hidden_dim);
    size_t wdn_b  = kont_q4_matrix_bytes(m->hidden_dim, m->ffn_dim);

    m->tok_embed_q4 = kont_alloc_aligned_u8(emb_b);
    m->rms_final    = kont_alloc_aligned_f32(m->hidden_dim);
    int ok = m->tok_embed_q4 && m->rms_final &&
             fread(m->tok_embed_q4, 1, emb_b, fp) == emb_b &&
             fread(m->rms_final, sizeof(float), m->hidden_dim, fp) == m->hidden_dim;
    if (ok) {
        if (m->tie_word_embeddings) {
            m->lm_head_q4 = m->tok_embed_q4;
        } else {
            m->lm_head_q4 = kont_alloc_aligned_u8(emb_b);
            ok = m->lm_head_q4 && fread(m->lm_head_q4, 1, emb_b, fp) == emb_b;
        }
    }
    for (uint32_t l = 0; ok && l < m->n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att   = kont_alloc_aligned_f32(m->hidden_dim);
        lw->rms_ffn   = kont_alloc_aligned_f32(m->hidden_dim);
        lw->wq_q4     = kont_alloc_aligned_u8(wq_b);
        lw->wk_q4     = kont_alloc_aligned_u8(wkv_b);
        lw->wv_q4     = kont_alloc_aligned_u8(wkv_b);
        lw->wo_q4     = kont_alloc_aligned_u8(wq_b);
        lw->w_gate_q4 = kont_alloc_aligned_u8(wffn_b);
        lw->w_up_q4   = kont_alloc_aligned_u8(wffn_b);
        lw->w_down_q4 = kont_alloc_aligned_u8(wdn_b);
        if (!lw->rms_att || !lw->rms_ffn || !lw->wq_q4 || !lw->wk_q4 || !lw->wv_q4 ||
            !lw->wo_q4 || !lw->w_gate_q4 || !lw->w_up_q4 || !lw->w_down_q4) { ok = 0; break; }
        ok = fread(lw->rms_att, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fread(lw->rms_ffn, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fread(lw->wq_q4, 1, wq_b, fp) == wq_b &&
             fread(lw->wk_q4, 1, wkv_b, fp) == wkv_b &&
             fread(lw->wv_q4, 1, wkv_b, fp) == wkv_b &&
             fread(lw->wo_q4, 1, wq_b, fp) == wq_b &&
             fread(lw->w_gate_q4, 1, wffn_b, fp) == wffn_b &&
             fread(lw->w_up_q4, 1, wffn_b, fp) == wffn_b &&
             fread(lw->w_down_q4, 1, wdn_b, fp) == wdn_b;
        if (ok && m->has_qkv_bias) {
            lw->bq = kont_alloc_aligned_f32(m->hidden_dim);
            lw->bk = kont_alloc_aligned_f32(m->kv_dim);
            lw->bv = kont_alloc_aligned_f32(m->kv_dim);
            ok = lw->bq && lw->bk && lw->bv &&
                 fread(lw->bq, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
                 fread(lw->bk, sizeof(float), m->kv_dim, fp) == m->kv_dim &&
                 fread(lw->bv, sizeof(float), m->kv_dim, fp) == m->kv_dim;
        }
    }
    fclose(fp);
    return ok;
}

static void q4_cache_save(const kont_model_t *m, const char *cache_path) {
    char tmp_path[1100];
    snprintf(tmp_path, sizeof(tmp_path), "%s.tmp", cache_path);
    FILE *fp = fopen(tmp_path, "wb");
    if (!fp) return;
    kont_q4_cache_hdr_t h = {
        KONT_Q4_CACHE_MAGIC, 1u, m->n_layers, m->hidden_dim, m->n_heads,
        m->n_kv_heads, m->ffn_dim, m->vocab_size, m->tie_word_embeddings,
        m->has_qkv_bias, m->rms_eps, m->rope_theta
    };
    size_t emb_b  = kont_q4_matrix_bytes(m->vocab_size, m->hidden_dim);
    size_t wq_b   = kont_q4_matrix_bytes(m->hidden_dim, m->hidden_dim);
    size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, m->hidden_dim);
    size_t wffn_b = kont_q4_matrix_bytes(m->ffn_dim, m->hidden_dim);
    size_t wdn_b  = kont_q4_matrix_bytes(m->hidden_dim, m->ffn_dim);
    int ok = fwrite(&h, sizeof(h), 1, fp) == 1 &&
             fwrite(m->tok_embed_q4, 1, emb_b, fp) == emb_b &&
             fwrite(m->rms_final, sizeof(float), m->hidden_dim, fp) == m->hidden_dim;
    if (ok && !m->tie_word_embeddings) {
        ok = fwrite(m->lm_head_q4, 1, emb_b, fp) == emb_b;
    }
    for (uint32_t l = 0; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        ok = fwrite(lw->rms_att, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fwrite(lw->rms_ffn, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fwrite(lw->wq_q4, 1, wq_b, fp) == wq_b &&
             fwrite(lw->wk_q4, 1, wkv_b, fp) == wkv_b &&
             fwrite(lw->wv_q4, 1, wkv_b, fp) == wkv_b &&
             fwrite(lw->wo_q4, 1, wq_b, fp) == wq_b &&
             fwrite(lw->w_gate_q4, 1, wffn_b, fp) == wffn_b &&
             fwrite(lw->w_up_q4, 1, wffn_b, fp) == wffn_b &&
             fwrite(lw->w_down_q4, 1, wdn_b, fp) == wdn_b;
        if (ok && m->has_qkv_bias) {
            ok = fwrite(lw->bq, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
                 fwrite(lw->bk, sizeof(float), m->kv_dim, fp) == m->kv_dim &&
                 fwrite(lw->bv, sizeof(float), m->kv_dim, fp) == m->kv_dim;
        }
    }
    fclose(fp);
    if (ok) rename(tmp_path, cache_path);
    else unlink(tmp_path);
}

kont_model_t *kont_model_load_hf_dir_q4(const char *model_dir, uint32_t tokens_per_block) {
    if (!model_dir || tokens_per_block == 0) return NULL;
    uint32_t n_layers = 0, hidden_dim = 0, n_heads = 0, n_kv_heads = 0, ffn_dim = 0, vocab_size = 0, tie_emb = 0;
    float rms_eps = 1e-6f, rope_theta = 1000000.0f;
    if (!kont_parse_hf_config(model_dir, &n_layers, &hidden_dim, &n_heads, &n_kv_heads,
                              &ffn_dim, &vocab_size, &tie_emb, &rms_eps, &rope_theta)) return NULL;
    if ((hidden_dim & 31u) != 0u || (ffn_dim & 31u) != 0u) return NULL;

    kont_model_t *m = kont_alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                             ffn_dim, vocab_size, tokens_per_block);
    if (!m) return NULL;
    m->weight_dtype = 2u;
    m->tie_word_embeddings = tie_emb;
    m->rope_neox = 1u;
    m->rms_eps = rms_eps;
    m->rope_theta = rope_theta;

    char cache_path[1024];
    snprintf(cache_path, sizeof(cache_path), "%s/kontinuum_q4_0.bin", model_dir);
    if (q4_cache_try_load(m, cache_path)) return m;

    kont_model_destroy(m);
    m = kont_alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads, ffn_dim, vocab_size, tokens_per_block);
    if (!m) return NULL;
    m->weight_dtype = 2u;
    m->tie_word_embeddings = tie_emb;
    m->rope_neox = 1u;
    m->rms_eps = rms_eps;
    m->rope_theta = rope_theta;

    kont_hf_shards_t hs;
    if (!kont_hf_shards_open(&hs, model_dir)) { kont_model_destroy(m); return NULL; }

    int ok = 1;
    uint32_t sh = 0;
    char dtype[16], tname[128];
    size_t s0 = 0, s1 = 0;

    size_t emb_b  = kont_q4_matrix_bytes(vocab_size, hidden_dim);
    size_t wq_b   = kont_q4_matrix_bytes(hidden_dim, hidden_dim);
    size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, hidden_dim);
    size_t wffn_b = kont_q4_matrix_bytes(ffn_dim, hidden_dim);
    size_t wdn_b  = kont_q4_matrix_bytes(hidden_dim, ffn_dim);

    m->tok_embed_q4 = kont_alloc_aligned_u8(emb_b);
    m->rms_final    = kont_alloc_aligned_f32(hidden_dim);
    if (!m->tok_embed_q4 || !m->rms_final) ok = 0;

    if (ok && (!kont_hf_shards_find(&hs, "model.embed_tokens.weight", &sh, dtype, &s0, &s1) ||
               !load_tensor_q4_from_mmap(m->tok_embed_q4, vocab_size, hidden_dim,
                                         hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1))) ok = 0;
    if (ok && (!kont_hf_shards_find(&hs, "model.norm.weight", &sh, dtype, &s0, &s1) ||
               !kont_load_tensor_f32_from_mmap(m->rms_final, hidden_dim,
                                               hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1))) ok = 0;
    if (ok) {
        if (kont_hf_shards_find(&hs, "lm_head.weight", &sh, dtype, &s0, &s1)) {
            m->lm_head_q4 = kont_alloc_aligned_u8(emb_b);
            if (!m->lm_head_q4 ||
                !load_tensor_q4_from_mmap(m->lm_head_q4, vocab_size, hidden_dim,
                                          hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) ok = 0;
            m->tie_word_embeddings = 0u;
        } else {
            m->lm_head_q4 = m->tok_embed_q4;
            m->tie_word_embeddings = 1u;
        }
    }

    for (uint32_t l = 0; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att   = kont_alloc_aligned_f32(hidden_dim);
        lw->rms_ffn   = kont_alloc_aligned_f32(hidden_dim);
        lw->wq_q4     = kont_alloc_aligned_u8(wq_b);
        lw->wk_q4     = kont_alloc_aligned_u8(wkv_b);
        lw->wv_q4     = kont_alloc_aligned_u8(wkv_b);
        lw->wo_q4     = kont_alloc_aligned_u8(wq_b);
        lw->w_gate_q4 = kont_alloc_aligned_u8(wffn_b);
        lw->w_up_q4   = kont_alloc_aligned_u8(wffn_b);
        lw->w_down_q4 = kont_alloc_aligned_u8(wdn_b);
        if (!lw->rms_att || !lw->rms_ffn || !lw->wq_q4 || !lw->wk_q4 || !lw->wv_q4 ||
            !lw->wo_q4 || !lw->w_gate_q4 || !lw->w_up_q4 || !lw->w_down_q4) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.input_layernorm.weight", l);
        if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !kont_load_tensor_f32_from_mmap(lw->rms_att, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.post_attention_layernorm.weight", l);
        if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !kont_load_tensor_f32_from_mmap(lw->rms_ffn, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight", l);
        if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->wq_q4, hidden_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.weight", l);
        if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->wk_q4, m->kv_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.weight", l);
        if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->wv_q4, m->kv_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.o_proj.weight", l);
        if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->wo_q4, hidden_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate_proj.weight", l);
        if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->w_gate_q4, ffn_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.up_proj.weight", l);
        if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->w_up_q4, ffn_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.down_proj.weight", l);
        if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->w_down_q4, hidden_dim, ffn_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.bias", l);
        if (kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1)) {
            m->has_qkv_bias = 1u;
            lw->bq = kont_alloc_aligned_f32(hidden_dim);
            lw->bk = kont_alloc_aligned_f32(m->kv_dim);
            lw->bv = kont_alloc_aligned_f32(m->kv_dim);
            if (!lw->bq || !lw->bk || !lw->bv ||
                !kont_load_tensor_f32_from_mmap(lw->bq, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.bias", l);
            if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
                !kont_load_tensor_f32_from_mmap(lw->bk, m->kv_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.bias", l);
            if (!kont_hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
                !kont_load_tensor_f32_from_mmap(lw->bv, m->kv_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }
        }
    }

    kont_hf_shards_close(&hs);
    if (!ok) { kont_model_destroy(m); return NULL; }
    q4_cache_save(m, cache_path);
    return m;
}
