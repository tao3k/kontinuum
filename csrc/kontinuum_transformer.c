/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * 0-ULP batch-invariant deterministic RMSNorm/GEMM verifiers, model lifecycle,
 * and CPU/Accelerate AMX single-step & continuous-batching Transformer engine.
 */

#include "kontinuum_internal.h"

#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#if defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
#define ACCELERATE_NEW_LAPACK
#include <Accelerate/Accelerate.h>
#endif

/* =========================================================================
 * 1. Aligned Allocation Helpers & Model Lifecycle
 * ========================================================================= */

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

uint32_t kont_model_kv_block_bytes(const kont_model_t *model) {
    if (!model) return 0;
    size_t elems_per_block = (size_t)model->n_layers
                           * (size_t)model->tokens_per_block
                           * 2u
                           * (size_t)model->kv_dim;
    size_t elem_sz = (model->weight_dtype != 0u) ? sizeof(uint16_t) : sizeof(float);
    size_t bytes = elems_per_block * elem_sz;
    size_t aligned = (bytes + KONT_CACHELINE - 1u) & ~(size_t)(KONT_CACHELINE - 1u);
    return (uint32_t)aligned;
}

uint32_t kont_model_tokens_per_block(const kont_model_t *model) { return model ? model->tokens_per_block : 0; }
uint32_t kont_model_n_layers(const kont_model_t *model)         { return model ? model->n_layers : 0; }
uint32_t kont_model_hidden_dim(const kont_model_t *model)       { return model ? model->hidden_dim : 0; }
uint32_t kont_model_vocab_size(const kont_model_t *model)       { return model ? model->vocab_size : 0; }
uint32_t kont_model_weight_dtype(const kont_model_t *model)     { return model ? model->weight_dtype : 0; }

kont_model_t *kont_alloc_empty_model(uint32_t n_layers, uint32_t hidden_dim,
                                     uint32_t n_heads, uint32_t n_kv_heads,
                                     uint32_t ffn_dim, uint32_t vocab_size,
                                     uint32_t tokens_per_block) {
    if (n_layers == 0 || hidden_dim == 0 || n_heads == 0 || n_kv_heads == 0 ||
        ffn_dim == 0 || vocab_size == 0 || tokens_per_block == 0) {
        return NULL;
    }
    if ((hidden_dim % n_heads) != 0 || (n_heads % n_kv_heads) != 0) return NULL;
    uint32_t head_dim = hidden_dim / n_heads;
    if ((head_dim % 2) != 0) return NULL;

    kont_model_t *m = (kont_model_t *)calloc(1, sizeof(kont_model_t));
    if (!m) return NULL;
    m->n_layers = n_layers;
    m->hidden_dim = hidden_dim;
    m->n_heads = n_heads;
    m->n_kv_heads = n_kv_heads;
    m->head_dim = head_dim;
    m->kv_dim = n_kv_heads * head_dim;
    m->ffn_dim = ffn_dim;
    m->vocab_size = vocab_size;
    m->tokens_per_block = tokens_per_block;
    m->weight_dtype = 0u;
    m->tie_word_embeddings = 0u;
    m->has_qkv_bias = 0u;
    m->rope_neox = 0u;
    m->rms_eps = 1e-5f;
    m->rope_theta = 10000.0f;
    m->layers = (kont_layer_weights_t *)calloc(n_layers, sizeof(kont_layer_weights_t));
    if (!m->layers) {
        free(m);
        return NULL;
    }
    return m;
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

void kont_model_destroy(kont_model_t *m) {
    if (!m) return;
    if (m->layers) {
        for (uint32_t l = 0; l < m->n_layers; ++l) {
            free(m->layers[l].rms_att);
            free(m->layers[l].rms_ffn);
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
        }
        free(m->layers);
    }
    free(m->tok_embed);
    free(m->rms_final);
    free(m->lm_head);
    if (m->lm_head_f16 && m->lm_head_f16 != m->tok_embed_f16) free(m->lm_head_f16);
    free(m->tok_embed_f16);
    if (m->lm_head_q4 && m->lm_head_q4 != m->tok_embed_q4) free(m->lm_head_q4);
    free(m->tok_embed_q4);
    free(m);
}

/* =========================================================================
 * 2. 0-ULP Batch-Invariant Deterministic RMSNorm & Fixed-Tile GEMM
 * ========================================================================= */

static float pairwise_sum_sq_f32(const float *x, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n == 0) return 0.0f;
    if (n == 1) return x[lo] * x[lo];
    if (n == 2) return (x[lo] * x[lo]) + (x[lo + 1] * x[lo + 1]);
    uint32_t mid = lo + (n / 2);
    return pairwise_sum_sq_f32(x, lo, mid) + pairwise_sum_sq_f32(x, mid, hi);
}

static float pairwise_dot_f32(const float *a, const float *b, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n == 0) return 0.0f;
    if (n == 1) return a[lo] * b[lo];
    if (n == 2) return (a[lo] * b[lo]) + (a[lo + 1] * b[lo + 1]);
    uint32_t mid = lo + (n / 2);
    return pairwise_dot_f32(a, b, lo, mid) + pairwise_dot_f32(a, b, mid, hi);
}

static void deterministic_rmsnorm_row_f32(const float *x, const float *w, float *out,
                                          uint32_t dim, float eps) {
    float sum_sq = pairwise_sum_sq_f32(x, 0, dim);
    float inv_rms = 1.0f / sqrtf((sum_sq / (float)dim) + eps);
    for (uint32_t i = 0; i < dim; ++i) {
        out[i] = (x[i] * inv_rms) * w[i];
    }
}

static void deterministic_gemm_nt_f32(float *y, const float *x, const float *w,
                                      uint32_t B, uint32_t N, uint32_t K) {
    for (uint32_t b = 0; b < B; ++b) {
        const float *xb = x + (size_t)b * K;
        float *yb = y + (size_t)b * N;
        for (uint32_t n = 0; n < N; ++n) {
            const float *wn = w + (size_t)n * K;
            yb[n] = pairwise_dot_f32(xb, wn, 0, K);
        }
    }
}

static void kont_gemm_nt_f32(float *y, const float *x, const float *w,
                             uint32_t B, uint32_t N, uint32_t K,
                             int32_t deterministic) {
    if (deterministic) {
        deterministic_gemm_nt_f32(y, x, w, B, N, K);
        return;
    }
#if defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans,
                (int)B, (int)N, (int)K,
                1.0f, x, (int)K, w, (int)K, 0.0f, y, (int)N);
#else
    for (uint32_t b = 0; b < B; ++b) {
        const float *xb = x + (size_t)b * K;
        float *yb = y + (size_t)b * N;
        for (uint32_t n = 0; n < N; ++n) {
            const float *wn = w + (size_t)n * K;
            float acc = 0.0f;
            for (uint32_t k = 0; k < K; ++k) acc += xb[k] * wn[k];
            yb[n] = acc;
        }
    }
#endif
}

static void kont_matvec_f32(float *y, const float *w, const float *x,
                            uint32_t out_dim, uint32_t in_dim) {
#if defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
    cblas_sgemv(CblasRowMajor, CblasNoTrans,
                (int)out_dim, (int)in_dim,
                1.0f, w, (int)in_dim, x, 1, 0.0f, y, 1);
#else
    for (uint32_t r = 0; r < out_dim; ++r) {
        const float *row = w + (size_t)r * in_dim;
        float acc = 0.0f;
        for (uint32_t c = 0; c < in_dim; ++c) acc += row[c] * x[c];
        y[r] = acc;
    }
#endif
}

int32_t kont_verify_batch_invariance_f32(uint32_t hidden_dim, uint32_t batch_size) {
    if (hidden_dim == 0 || batch_size == 0) return 0;
    float *row0 = (float *)malloc((size_t)hidden_dim * sizeof(float));
    float *w    = (float *)malloc((size_t)hidden_dim * sizeof(float));
    float *out1 = (float *)malloc((size_t)hidden_dim * sizeof(float));
    float *batch_in  = (float *)malloc((size_t)batch_size * (size_t)hidden_dim * sizeof(float));
    float *batch_out = (float *)malloc((size_t)batch_size * (size_t)hidden_dim * sizeof(float));
    if (!row0 || !w || !out1 || !batch_in || !batch_out) {
        free(row0); free(w); free(out1); free(batch_in); free(batch_out);
        return 0;
    }
    for (uint32_t i = 0; i < hidden_dim; ++i) {
        row0[i] = sinf((float)(i + 1) * 0.137f) * 2.5f;
        w[i]    = 0.75f + 0.25f * cosf((float)(i + 3) * 0.091f);
    }
    for (uint32_t b = 0; b < batch_size; ++b) {
        for (uint32_t i = 0; i < hidden_dim; ++i) {
            batch_in[b * hidden_dim + i] = (b == 0 || b == batch_size - 1)
                ? row0[i]
                : (row0[i] * (float)(b + 1) * 0.37f);
        }
    }
    deterministic_rmsnorm_row_f32(row0, w, out1, hidden_dim, 1e-6f);
    for (uint32_t b = 0; b < batch_size; ++b) {
        deterministic_rmsnorm_row_f32(&batch_in[b * hidden_dim], w,
                                      &batch_out[b * hidden_dim], hidden_dim, 1e-6f);
    }
    int eq_first = (memcmp(out1, &batch_out[0], (size_t)hidden_dim * sizeof(float)) == 0);
    int eq_last  = (memcmp(out1, &batch_out[(batch_size - 1) * hidden_dim],
                           (size_t)hidden_dim * sizeof(float)) == 0);
    free(row0); free(w); free(out1); free(batch_in); free(batch_out);
    return (eq_first && eq_last) ? 1 : 0;
}

int32_t kont_verify_batch_gemm_invariance_f32(uint32_t dim, uint32_t batch_size) {
    if (dim == 0 || batch_size == 0) return 0;
    float *w  = (float *)malloc((size_t)dim * dim * sizeof(float));
    float *x1 = (float *)malloc((size_t)dim * sizeof(float));
    float *y1 = (float *)malloc((size_t)dim * sizeof(float));
    float *xb = (float *)malloc((size_t)batch_size * dim * sizeof(float));
    float *yb = (float *)malloc((size_t)batch_size * dim * sizeof(float));
    if (!w || !x1 || !y1 || !xb || !yb) {
        free(w); free(x1); free(y1); free(xb); free(yb);
        return 0;
    }
    for (uint32_t i = 0; i < dim; ++i) {
        x1[i] = sinf((float)(i + 1) * 0.19f);
        for (uint32_t j = 0; j < dim; ++j) {
            w[(size_t)i * dim + j] = cosf((float)(i * 7 + j + 1) * 0.031f) * 0.25f;
        }
    }
    for (uint32_t b = 0; b < batch_size; ++b) {
        for (uint32_t i = 0; i < dim; ++i) {
            xb[(size_t)b * dim + i] = (b == 0 || b == batch_size - 1)
                ? x1[i]
                : x1[i] * (float)(b + 2) * 0.17f;
        }
    }
    deterministic_gemm_nt_f32(y1, x1, w, 1, dim, dim);
    deterministic_gemm_nt_f32(yb, xb, w, batch_size, dim, dim);
    int ok = (memcmp(y1, yb, (size_t)dim * sizeof(float)) == 0) &&
             (memcmp(y1, yb + (size_t)(batch_size - 1) * dim, (size_t)dim * sizeof(float)) == 0);
    free(w); free(x1); free(y1); free(xb); free(yb);
    return ok ? 1 : 0;
}

/* =========================================================================
 * 3. Single-Step & Continuous-Batching COW Transformer Execution
 * ========================================================================= */

static void apply_rope_f32(float *vec, uint32_t n_heads, uint32_t head_dim, uint32_t pos) {
    for (uint32_t h = 0; h < n_heads; ++h) {
        float *vh = vec + (size_t)h * head_dim;
        for (uint32_t i = 0; i + 1 < head_dim; i += 2) {
            float freq = 1.0f / powf(10000.0f, (float)i / (float)head_dim);
            float val = (float)pos * freq;
            float c = cosf(val);
            float s = sinf(val);
            float v0 = vh[i];
            float v1 = vh[i + 1];
            vh[i]     = v0 * c - v1 * s;
            vh[i + 1] = v0 * s + v1 * c;
        }
    }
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

static inline float *slab_kv_ptr(const kont_model_t *m, const kont_arena_t *arena,
                                 int32_t block_id, uint32_t layer, uint32_t slot, uint32_t is_v) {
    float *base = (float *)(arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block);
    size_t per_layer = (size_t)m->tokens_per_block * 2u * (size_t)m->kv_dim;
    size_t per_slot  = 2u * (size_t)m->kv_dim;
    return base + (size_t)layer * per_layer + (size_t)slot * per_slot + (size_t)is_v * (size_t)m->kv_dim;
}

static void gqa_cow_attention_row(const kont_model_t *m, kont_seq_t *seq, uint32_t layer,
                                  uint32_t pos, const float *q_row, float *att_buf, float *out_row) {
    const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
    const float inv_sqrt_hd = 1.0f / sqrtf((float)m->head_dim);
    memset(out_row, 0, (size_t)m->hidden_dim * sizeof(float));

    for (uint32_t h = 0; h < m->n_heads; ++h) {
        const float *qh = q_row + (size_t)h * m->head_dim;
        const uint32_t kvh = h / kv_mul;
        float max_score = -FLT_MAX;

        for (uint32_t t = 0; t <= pos; ++t) {
            int32_t t_bid = seq->block_ids[t / m->tokens_per_block];
            uint32_t t_slot = t % m->tokens_per_block;
            const float *kt = slab_kv_ptr(m, seq->arena, t_bid, layer, t_slot, 0)
                            + (size_t)kvh * m->head_dim;
            float score = pairwise_dot_f32(qh, kt, 0, m->head_dim) * inv_sqrt_hd;
            att_buf[t] = score;
            if (score > max_score) max_score = score;
        }
        float sum_exp = 0.0f;
        for (uint32_t t = 0; t <= pos; ++t) {
            float e = expf(att_buf[t] - max_score);
            att_buf[t] = e;
            sum_exp += e;
        }
        float inv_sum = 1.0f / sum_exp;
        float *out_h = out_row + (size_t)h * m->head_dim;
        for (uint32_t t = 0; t <= pos; ++t) {
            float p = att_buf[t] * inv_sum;
            int32_t t_bid = seq->block_ids[t / m->tokens_per_block];
            uint32_t t_slot = t % m->tokens_per_block;
            const float *vt = slab_kv_ptr(m, seq->arena, t_bid, layer, t_slot, 1)
                            + (size_t)kvh * m->head_dim;
            for (uint32_t d = 0; d < m->head_dim; ++d) out_h[d] += p * vt[d];
        }
    }
}

int32_t kont_model_decode_step(const kont_model_t *m, kont_decode_ctx_t *ctx,
                               kont_seq_t *seq, uint32_t pos, int32_t token_id,
                               uint64_t allowed_mask_lo) {
    if (!m || !ctx || !seq || !seq->arena) return -1;
    if (token_id < 0 || (uint32_t)token_id >= m->vocab_size) return -1;
    if (pos >= ctx->max_seq_len) return -1;
    if (seq->arena->bytes_per_block < kont_model_kv_block_bytes(m)) return -1;

    uint32_t blk_idx = pos / m->tokens_per_block;
    uint32_t blk_slot = pos % m->tokens_per_block;
    if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return -1;

    memcpy(ctx->x, m->tok_embed + (size_t)token_id * m->hidden_dim,
           (size_t)m->hidden_dim * sizeof(float));
    const int32_t dst_block = seq->block_ids[blk_idx];

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        deterministic_rmsnorm_row_f32(ctx->x, lw->rms_att, ctx->xb, m->hidden_dim, 1e-6f);
        kont_matvec_f32(ctx->q, lw->wq, ctx->xb, m->hidden_dim, m->hidden_dim);
        kont_matvec_f32(ctx->k, lw->wk, ctx->xb, m->kv_dim, m->hidden_dim);
        kont_matvec_f32(ctx->v, lw->wv, ctx->xb, m->kv_dim, m->hidden_dim);
        apply_rope_f32(ctx->q, m->n_heads, m->head_dim, pos);
        apply_rope_f32(ctx->k, m->n_kv_heads, m->head_dim, pos);

        memcpy(slab_kv_ptr(m, seq->arena, dst_block, l, blk_slot, 0), ctx->k, (size_t)m->kv_dim * sizeof(float));
        memcpy(slab_kv_ptr(m, seq->arena, dst_block, l, blk_slot, 1), ctx->v, (size_t)m->kv_dim * sizeof(float));

        gqa_cow_attention_row(m, seq, l, pos, ctx->q, ctx->att, ctx->xb);

        kont_matvec_f32(ctx->xb2, lw->wo, ctx->xb, m->hidden_dim, m->hidden_dim);
        for (uint32_t i = 0; i < m->hidden_dim; ++i) ctx->x[i] += ctx->xb2[i];

        deterministic_rmsnorm_row_f32(ctx->x, lw->rms_ffn, ctx->xb, m->hidden_dim, 1e-6f);
        kont_matvec_f32(ctx->hb,  lw->w_gate, ctx->xb, m->ffn_dim, m->hidden_dim);
        kont_matvec_f32(ctx->hb2, lw->w_up,   ctx->xb, m->ffn_dim, m->hidden_dim);
        for (uint32_t i = 0; i < m->ffn_dim; ++i) {
            float g = ctx->hb[i];
            ctx->hb[i] = (g / (1.0f + expf(-g))) * ctx->hb2[i];
        }
        kont_matvec_f32(ctx->xb, lw->w_down, ctx->hb, m->hidden_dim, m->ffn_dim);
        for (uint32_t i = 0; i < m->hidden_dim; ++i) ctx->x[i] += ctx->xb[i];
    }

    deterministic_rmsnorm_row_f32(ctx->x, m->rms_final, ctx->xb, m->hidden_dim, 1e-6f);
    kont_matvec_f32(ctx->logits, m->lm_head, ctx->xb, m->vocab_size, m->hidden_dim);

    int32_t best_tok = -1;
    float best_val = -FLT_MAX;
    for (uint32_t v = 0; v < m->vocab_size; ++v) {
        if (allowed_mask_lo != 0ULL && v < 64u) {
            if (((allowed_mask_lo >> v) & 1ULL) == 0ULL) {
                ctx->logits[v] = -INFINITY;
                continue;
            }
        }
        if (ctx->logits[v] > best_val) {
            best_val = ctx->logits[v];
            best_tok = (int32_t)v;
        }
    }
    return best_tok;
}

kont_batch_ctx_t *kont_batch_ctx_create(const kont_model_t *m, uint32_t max_batch, uint32_t max_seq_len) {
    if (!m || max_batch == 0 || max_seq_len == 0) return NULL;
    kont_batch_ctx_t *bc = (kont_batch_ctx_t *)calloc(1, sizeof(kont_batch_ctx_t));
    if (!bc) return NULL;
    bc->max_batch   = max_batch;
    bc->max_seq_len = max_seq_len;
    bc->seqs         = (kont_seq_t **)calloc(max_batch, sizeof(kont_seq_t *));
    bc->positions    = (uint32_t *)calloc(max_batch, sizeof(uint32_t));
    bc->in_tokens    = (int32_t *)calloc(max_batch, sizeof(int32_t));
    bc->masks        = (const kont_bitset_t **)calloc(max_batch, sizeof(const kont_bitset_t *));
    bc->temperatures = (float *)calloc(max_batch, sizeof(float));
    bc->top_ps       = (float *)calloc(max_batch, sizeof(float));
    bc->top_ks       = (uint32_t *)calloc(max_batch, sizeof(uint32_t));
    bc->seeds        = (uint64_t *)calloc(max_batch, sizeof(uint64_t));
    bc->out_tokens   = (int32_t *)calloc(max_batch, sizeof(int32_t));
    bc->out_logprobs = (float *)calloc(max_batch, sizeof(float));
    if (!bc->seqs || !bc->positions || !bc->in_tokens || !bc->masks ||
        !bc->temperatures || !bc->top_ps || !bc->top_ks || !bc->seeds ||
        !bc->out_tokens || !bc->out_logprobs) {
        kont_batch_ctx_destroy(bc);
        return NULL;
    }
    /* CPU batch execution reads FP32 weight arrays. For packed weights the
     * Metal context owns the activations and logits; only row metadata is shared. */
    if (m->weight_dtype != 0u) return bc;
    bc->X           = kont_alloc_aligned_f32((size_t)max_batch * m->hidden_dim);
    bc->XB          = kont_alloc_aligned_f32((size_t)max_batch * m->hidden_dim);
    bc->XB2         = kont_alloc_aligned_f32((size_t)max_batch * m->hidden_dim);
    bc->Q           = kont_alloc_aligned_f32((size_t)max_batch * m->hidden_dim);
    bc->K           = kont_alloc_aligned_f32((size_t)max_batch * m->kv_dim);
    bc->V           = kont_alloc_aligned_f32((size_t)max_batch * m->kv_dim);
    bc->HB          = kont_alloc_aligned_f32((size_t)max_batch * m->ffn_dim);
    bc->HB2         = kont_alloc_aligned_f32((size_t)max_batch * m->ffn_dim);
    bc->att         = kont_alloc_aligned_f32(max_seq_len);
    bc->logits      = kont_alloc_aligned_f32((size_t)max_batch * m->vocab_size);
    if (!bc->X || !bc->XB || !bc->XB2 || !bc->Q || !bc->K || !bc->V ||
        !bc->HB || !bc->HB2 || !bc->att || !bc->logits) {
        kont_batch_ctx_destroy(bc);
        return NULL;
    }
    return bc;
}

void kont_batch_ctx_destroy(kont_batch_ctx_t *bc) {
    if (!bc) return;
    free(bc->seqs); free(bc->positions); free(bc->in_tokens);
    free(bc->masks); free(bc->temperatures); free(bc->top_ps);
    free(bc->top_ks); free(bc->seeds);
    free(bc->out_tokens); free(bc->out_logprobs);
    free(bc->X); free(bc->XB); free(bc->XB2);
    free(bc->Q); free(bc->K);  free(bc->V);
    free(bc->HB); free(bc->HB2);
    free(bc->att); free(bc->logits);
    free(bc);
}

void kont_batch_reset(kont_batch_ctx_t *bc) {
    if (bc) bc->cur_batch = 0;
}

int32_t kont_batch_push_sampled(kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos,
                                int32_t token_id, const kont_bitset_t *mask,
                                float temperature, float top_p, uint32_t top_k, uint64_t seed) {
    if (!bc || !seq || bc->cur_batch >= bc->max_batch || pos >= bc->max_seq_len) return -1;
    uint32_t idx = bc->cur_batch++;
    bc->seqs[idx]         = seq;
    bc->positions[idx]    = pos;
    bc->in_tokens[idx]    = token_id;
    bc->masks[idx]        = mask;
    bc->temperatures[idx] = (temperature > 0.0f) ? temperature : 0.0f;
    bc->top_ps[idx]       = (top_p > 0.0f && top_p <= 1.0f) ? top_p : 1.0f;
    bc->top_ks[idx]       = top_k;
    bc->seeds[idx]        = seed;
    bc->out_tokens[idx]   = -1;
    bc->out_logprobs[idx] = 0.0f;
    return (int32_t)idx;
}

int32_t kont_batch_push(kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos,
                        int32_t token_id, const kont_bitset_t *mask) {
    return kont_batch_push_sampled(bc, seq, pos, token_id, mask, 0.0f, 1.0f, 0u, 0ULL);
}

int32_t kont_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc, int32_t deterministic_gemm) {
    if (!m || !bc || m->weight_dtype != 0u || !bc->X || bc->cur_batch == 0) return 0;
    const uint32_t B = bc->cur_batch;
    const uint32_t H = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F = m->ffn_dim;
    const uint32_t V = m->vocab_size;

    for (uint32_t b = 0; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        memcpy(bc->X + (size_t)b * H, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
    }

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_att,
                                          bc->XB + (size_t)b * H, H, 1e-6f);
        }
        kont_gemm_nt_f32(bc->Q, bc->XB, lw->wq, B, H,  H, deterministic_gemm);
        kont_gemm_nt_f32(bc->K, bc->XB, lw->wk, B, KV, H, deterministic_gemm);
        kont_gemm_nt_f32(bc->V, bc->XB, lw->wv, B, KV, H, deterministic_gemm);

        for (uint32_t b = 0; b < B; ++b) {
            uint32_t pos = bc->positions[b];
            kont_seq_t *seq = bc->seqs[b];
            float *qb = bc->Q + (size_t)b * H;
            float *kb = bc->K + (size_t)b * KV;
            float *vb = bc->V + (size_t)b * KV;
            apply_rope_f32(qb, m->n_heads, m->head_dim, pos);
            apply_rope_f32(kb, m->n_kv_heads, m->head_dim, pos);
            int32_t dst_block = seq->block_ids[pos / m->tokens_per_block];
            uint32_t blk_slot = pos % m->tokens_per_block;
            memcpy(slab_kv_ptr(m, seq->arena, dst_block, l, blk_slot, 0), kb, (size_t)KV * sizeof(float));
            memcpy(slab_kv_ptr(m, seq->arena, dst_block, l, blk_slot, 1), vb, (size_t)KV * sizeof(float));
            gqa_cow_attention_row(m, seq, l, pos, qb, bc->att, bc->XB + (size_t)b * H);
        }

        kont_gemm_nt_f32(bc->XB2, bc->XB, lw->wo, B, H, H, deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];

        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_ffn,
                                          bc->XB + (size_t)b * H, H, 1e-6f);
        }
        kont_gemm_nt_f32(bc->HB,  bc->XB, lw->w_gate, B, F, H, deterministic_gemm);
        kont_gemm_nt_f32(bc->HB2, bc->XB, lw->w_up,   B, F, H, deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * F; ++i) {
            float g = bc->HB[i];
            bc->HB[i] = (g / (1.0f + expf(-g))) * bc->HB2[i];
        }
        kont_gemm_nt_f32(bc->XB, bc->HB, lw->w_down, B, H, F, deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB[i];
    }

    for (uint32_t b = 0; b < B; ++b) {
        deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, m->rms_final,
                                      bc->XB + (size_t)b * H, H, 1e-6f);
    }
    kont_gemm_nt_f32(bc->logits, bc->XB, m->lm_head, B, V, H, deterministic_gemm);

    for (uint32_t b = 0; b < B; ++b) {
        bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(
            bc->masks[b], bc->logits + (size_t)b * V, V);
    }
    return (int32_t)B;
}

int32_t kont_batch_result_token(const kont_batch_ctx_t *bc, uint32_t idx) {
    if (!bc || idx >= bc->cur_batch) return -1;
    return bc->out_tokens[idx];
}

float kont_batch_result_logprob(const kont_batch_ctx_t *bc, uint32_t idx) {
    if (!bc || idx >= bc->cur_batch) return 0.0f;
    return bc->out_logprobs[idx];
}

uint32_t kont_batch_size(const kont_batch_ctx_t *bc) {
    return bc ? bc->cur_batch : 0;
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
    /* Verify mid-block fork isolation (tokens_per_block=4, fork at pos=2):
     *   - Forking copies 0 bytes (shared block 0 has refcount 2).
     *   - Branch A writing pos=2 triggers exactly 1 partial-block COW copy (bytes_per_block).
     *   - Branch B writing a different token at pos=2 now owns original block exclusively (0 extra copies).
     *   - Divergent histories produce distinct isolated logits/KV without corrupting each other. */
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

    /* Populate positions 0 and 1 (half of block 0, tokens_per_block=4). */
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

    /* Divergent mid-block writes at pos=2 (inside shared partial block 0!). */
    int32_t ta2 = kont_model_decode_step(m, ctx, child_a, 2, 11, 0ULL);
    int32_t tb2 = kont_model_decode_step(m, ctx, child_b, 2, 29, 0ULL);
    int32_t ra2 = kont_model_decode_step(m, ctx, ref_a,   2, 11, 0ULL);
    int32_t rb2 = kont_model_decode_step(m, ctx, ref_b,   2, 29, 0ULL);
    /* Verify subsequent pos=3 step reads strictly isolated pos=2 KV! */
    int32_t ta3 = kont_model_decode_step(m, ctx, child_a, 3, ta2, 0ULL);
    int32_t tb3 = kont_model_decode_step(m, ctx, child_b, 3, tb2, 0ULL);
    int32_t ra3 = kont_model_decode_step(m, ctx, ref_a,   3, ra2, 0ULL);
    int32_t rb3 = kont_model_decode_step(m, ctx, ref_b,   3, rb2, 0ULL);

    /* Both child_a and child_b split from parent's shared block -> exactly 2 partial-block COW copies. */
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
