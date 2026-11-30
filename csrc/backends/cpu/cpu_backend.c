/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CPU / Apple Accelerate AMX Pluggable Compute Backend (`KONT_BACKEND_CPU`):
 *   - 0-ULP batch-invariant pairwise RMSNorm & GEMM (F32, F16, Q4_0)
 *   - Unified `kont_backend_ops_t` vtable with Quint-verified ticket FIFO,
 *     refcounted `kont_exec_plan_t` pins, and deferred COW slab reclamation
 *   - 6-tuple deterministic kernel registry registration
 */

#include "kont_internal.h"
#include "cpu_simd_q4.h"

#include <float.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#if defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
#define ACCELERATE_NEW_LAPACK
#include <Accelerate/Accelerate.h>
#endif

/* =========================================================================
 * 1. 0-ULP Batch-Invariant Pairwise Reduction & GEMM Primitives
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

static float pairwise_dot_f32_f16(const float *a, const uint16_t *w, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n == 0) return 0.0f;
    if (n == 1) return a[lo] * kont_cpu_f16_lut_read(w[lo]);
    if (n == 2) return (a[lo] * kont_cpu_f16_lut_read(w[lo])) + (a[lo + 1] * kont_cpu_f16_lut_read(w[lo + 1]));
    uint32_t mid = lo + (n / 2);
    return pairwise_dot_f32_f16(a, w, lo, mid) + pairwise_dot_f32_f16(a, w, mid, hi);
}

static void deterministic_rmsnorm_row_f32(const float *x, const float *w, float *out,
                                          uint32_t dim, float eps) {
    float sum_sq = pairwise_sum_sq_f32(x, 0, dim);
    float inv_rms = 1.0f / sqrtf((sum_sq / (float)dim) + eps);
    for (uint32_t i = 0; i < dim; ++i) {
        out[i] = (x[i] * inv_rms) * w[i];
    }
}

typedef struct {
    float       *y;
    const float *x;
    const void  *w;
    uint32_t     B;
    uint32_t     N;
    uint32_t     K;
} kont_det_gemm_task_t;

static void det_gemm_f32_row_slice(void *raw, uint32_t r_lo, uint32_t r_hi) {
    const kont_det_gemm_task_t *t = (const kont_det_gemm_task_t *)raw;
    const float *w = (const float *)t->w;
    for (uint32_t n = r_lo; n < r_hi; ++n) {
        const float *wn = w + (size_t)n * t->K;
        for (uint32_t b = 0u; b < t->B; ++b) {
            t->y[(size_t)b * t->N + n] = pairwise_dot_f32(t->x + (size_t)b * t->K, wn, 0u, t->K);
        }
    }
}

static void det_gemm_f16_row_slice(void *raw, uint32_t r_lo, uint32_t r_hi) {
    const kont_det_gemm_task_t *t = (const kont_det_gemm_task_t *)raw;
    const uint16_t *w = (const uint16_t *)t->w;
    for (uint32_t n = r_lo; n < r_hi; ++n) {
        const uint16_t *wn = w + (size_t)n * t->K;
        for (uint32_t b = 0u; b < t->B; ++b) {
            t->y[(size_t)b * t->N + n] = pairwise_dot_f32_f16(t->x + (size_t)b * t->K, wn, 0u, t->K);
        }
    }
}

static void deterministic_gemm_nt_f32(float *y, const float *x, const float *w,
                                      uint32_t B, uint32_t N, uint32_t K) {
    kont_det_gemm_task_t task = { y, x, w, B, N, K };
    kont_cpu_pool_parallel_for_ex(det_gemm_f32_row_slice, &task, N,
                                  (uint64_t)B * (uint64_t)N * (uint64_t)K, 0u, 0);
}

static void kont_gemm_nt_f32(float *y, const float *x, const float *w,
                             uint32_t B, uint32_t N, uint32_t K, int32_t deterministic) {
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

static void kont_gemm_nt_f16(float *y, const float *x, const uint16_t *w,
                             uint32_t B, uint32_t N, uint32_t K) {
    kont_cpu_f16_lut_ensure();
    kont_det_gemm_task_t task = { y, x, w, B, N, K };
    kont_cpu_pool_parallel_for_ex(det_gemm_f16_row_slice, &task, N,
                                  (uint64_t)B * (uint64_t)N * (uint64_t)K, 0u, 0);
}

static void kont_gemm_nt_q4(float *y, const float *x, const uint8_t *w_q4,
                            uint32_t B, uint32_t N, uint32_t K) {
    kont_gemm_nt_q4_simd_ex(y, x, w_q4, B, N, K, 0u, 0);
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
                ? row0[i] : (row0[i] * (float)(b + 1) * 0.37f);
        }
    }
    deterministic_rmsnorm_row_f32(row0, w, out1, hidden_dim, 1e-6f);
    for (uint32_t b = 0; b < batch_size; ++b) {
        deterministic_rmsnorm_row_f32(&batch_in[b * hidden_dim], w,
                                      &batch_out[b * hidden_dim], hidden_dim, 1e-6f);
    }
    int eq = (memcmp(out1, &batch_out[0], (size_t)hidden_dim * sizeof(float)) == 0) &&
             (memcmp(out1, &batch_out[(batch_size - 1) * hidden_dim], (size_t)hidden_dim * sizeof(float)) == 0);
    free(row0); free(w); free(out1); free(batch_in); free(batch_out);
    return eq ? 1 : 0;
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
            xb[(size_t)b * dim + i] = (b == 0 || b == batch_size - 1) ? x1[i] : x1[i] * (float)(b + 2) * 0.17f;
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
 * 2. RoPE, COW KV Access (F32 / F16 Slabs), & Multi-Dtype Transformer Exec
 * ========================================================================= */

static void apply_rope_f32(float *vec, uint32_t n_heads, uint32_t head_dim,
                           uint32_t pos, float theta, uint32_t rope_neox) {
    uint32_t half = head_dim / 2u;
    for (uint32_t h = 0; h < n_heads; ++h) {
        float *vh = vec + (size_t)h * head_dim;
        if (rope_neox) {
            for (uint32_t i = 0; i < half; ++i) {
                float freq = 1.0f / powf(theta, (float)(2u * i) / (float)head_dim);
                float val = (float)pos * freq;
                float c = cosf(val), s = sinf(val);
                float v0 = vh[i], v1 = vh[i + half];
                vh[i]        = v0 * c - v1 * s;
                vh[i + half] = v0 * s + v1 * c;
            }
        } else {
            for (uint32_t i = 0; i + 1 < head_dim; i += 2) {
                float freq = 1.0f / powf(theta, (float)i / (float)head_dim);
                float val = (float)pos * freq;
                float c = cosf(val), s = sinf(val);
                float v0 = vh[i], v1 = vh[i + 1];
                vh[i]     = v0 * c - v1 * s;
                vh[i + 1] = v0 * s + v1 * c;
            }
        }
    }
}

static inline float *slab_kv_ptr_f32(const kont_model_t *m, const kont_arena_t *arena,
                                     int32_t block_id, uint32_t layer, uint32_t slot, uint32_t is_v) {
    float *base = (float *)(arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block);
    size_t per_layer = (size_t)m->tokens_per_block * 2u * (size_t)m->kv_dim;
    size_t per_slot  = 2u * (size_t)m->kv_dim;
    return base + (size_t)layer * per_layer + (size_t)slot * per_slot + (size_t)is_v * (size_t)m->kv_dim;
}

static inline uint16_t *slab_kv_ptr_f16(const kont_model_t *m, const kont_arena_t *arena,
                                        int32_t block_id, uint32_t layer, uint32_t slot, uint32_t is_v) {
    uint16_t *base = (uint16_t *)(arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block);
    size_t per_layer = (size_t)m->tokens_per_block * 2u * (size_t)m->kv_dim;
    size_t per_slot  = 2u * (size_t)m->kv_dim;
    return base + (size_t)layer * per_layer + (size_t)slot * per_slot + (size_t)is_v * (size_t)m->kv_dim;
}

static void gqa_cow_attention_row(const kont_model_t *m, kont_seq_t *seq, uint32_t layer,
                                  uint32_t pos, const float *q_row, float *att_buf, float *out_row) {
    const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
    const float inv_sqrt_hd = 1.0f / sqrtf((float)m->head_dim);
    const int use_f16_kv = (m->weight_dtype != (uint32_t)KONT_DTYPE_F32);
    memset(out_row, 0, (size_t)m->hidden_dim * sizeof(float));

    for (uint32_t h = 0; h < m->n_heads; ++h) {
        const float *qh = q_row + (size_t)h * m->head_dim;
        const uint32_t kvh = h / kv_mul;
        float max_score = -FLT_MAX;

        for (uint32_t t = 0; t <= pos; ++t) {
            int32_t t_bid = seq->block_ids[t / m->tokens_per_block];
            uint32_t t_slot = t % m->tokens_per_block;
            float score;
            if (use_f16_kv) {
                const uint16_t *kt = slab_kv_ptr_f16(m, seq->arena, t_bid, layer, t_slot, 0) + (size_t)kvh * m->head_dim;
                score = pairwise_dot_f32_f16(qh, kt, 0, m->head_dim) * inv_sqrt_hd;
            } else {
                const float *kt = slab_kv_ptr_f32(m, seq->arena, t_bid, layer, t_slot, 0) + (size_t)kvh * m->head_dim;
                score = pairwise_dot_f32(qh, kt, 0, m->head_dim) * inv_sqrt_hd;
            }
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
            if (use_f16_kv) {
                const uint16_t *vt = slab_kv_ptr_f16(m, seq->arena, t_bid, layer, t_slot, 1) + (size_t)kvh * m->head_dim;
                for (uint32_t d = 0; d < m->head_dim; ++d) out_h[d] += p * kont_cpu_f16_lut_read(vt[d]);
            } else {
                const float *vt = slab_kv_ptr_f32(m, seq->arena, t_bid, layer, t_slot, 1) + (size_t)kvh * m->head_dim;
                for (uint32_t d = 0; d < m->head_dim; ++d) out_h[d] += p * vt[d];
            }
        }
    }
}

int32_t kont_model_decode_step(const kont_model_t *m, kont_decode_ctx_t *ctx,
                               kont_seq_t *seq, uint32_t pos, int32_t token_id,
                               uint64_t allowed_mask_lo) {
    if (!m || !ctx || !seq || !seq->arena || m->weight_dtype != (uint32_t)KONT_DTYPE_F32) return -1;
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
        deterministic_rmsnorm_row_f32(ctx->x, lw->rms_att, ctx->xb, m->hidden_dim, m->rms_eps);
        kont_matvec_f32(ctx->q, lw->wq, ctx->xb, m->hidden_dim, m->hidden_dim);
        kont_matvec_f32(ctx->k, lw->wk, ctx->xb, m->kv_dim, m->hidden_dim);
        kont_matvec_f32(ctx->v, lw->wv, ctx->xb, m->kv_dim, m->hidden_dim);
        apply_rope_f32(ctx->q, m->n_heads, m->head_dim, pos, m->rope_theta, m->rope_neox);
        apply_rope_f32(ctx->k, m->n_kv_heads, m->head_dim, pos, m->rope_theta, m->rope_neox);

        memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 0), ctx->k, (size_t)m->kv_dim * sizeof(float));
        memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 1), ctx->v, (size_t)m->kv_dim * sizeof(float));

        gqa_cow_attention_row(m, seq, l, pos, ctx->q, ctx->att, ctx->xb);

        kont_matvec_f32(ctx->xb2, lw->wo, ctx->xb, m->hidden_dim, m->hidden_dim);
        for (uint32_t i = 0; i < m->hidden_dim; ++i) ctx->x[i] += ctx->xb2[i];

        deterministic_rmsnorm_row_f32(ctx->x, lw->rms_ffn, ctx->xb, m->hidden_dim, m->rms_eps);
        kont_matvec_f32(ctx->hb,  lw->w_gate, ctx->xb, m->ffn_dim, m->hidden_dim);
        kont_matvec_f32(ctx->hb2, lw->w_up,   ctx->xb, m->ffn_dim, m->hidden_dim);
        for (uint32_t i = 0; i < m->ffn_dim; ++i) {
            float g = ctx->hb[i];
            ctx->hb[i] = (g / (1.0f + expf(-g))) * ctx->hb2[i];
        }
        kont_matvec_f32(ctx->xb, lw->w_down, ctx->hb, m->hidden_dim, m->ffn_dim);
        for (uint32_t i = 0; i < m->hidden_dim; ++i) ctx->x[i] += ctx->xb[i];
    }

    deterministic_rmsnorm_row_f32(ctx->x, m->rms_final, ctx->xb, m->hidden_dim, m->rms_eps);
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

static void cpu_linear_wt_dispatch(const kont_weight_tensor_t *wt, float *y, const float *x,
                                   uint32_t B, uint32_t N, uint32_t K, int32_t det) {
    if (wt->dtype == KONT_DTYPE_Q4_0) {
        kont_gemm_nt_q4(y, x, (const uint8_t *)wt->data, B, N, K);
        return;
    }
    if (wt->dtype == KONT_DTYPE_F16) {
        kont_gemm_nt_f16(y, x, (const uint16_t *)wt->data, B, N, K);
        return;
    }
    if (wt->dtype == KONT_DTYPE_F32) {
        kont_gemm_nt_f32(y, x, (const float *)wt->data, B, N, K, det);
        return;
    }
    const kont_dtype_traits_t *tr = kont_dtype_traits(wt->dtype);
    if (!tr || !tr->dequant_row_f32 || tr->block_elems == 0u) return;
    size_t row_bytes = ((size_t)K / (size_t)tr->block_elems) * (size_t)tr->block_bytes;
    float stack_buf[4096];
    float *row_buf = (K <= 4096u) ? stack_buf : (float *)malloc((size_t)K * sizeof(float));
    if (!row_buf) return;
    const uint8_t *base = (const uint8_t *)wt->data;
    for (uint32_t n = 0; n < N; ++n) {
        tr->dequant_row_f32(base + (size_t)n * row_bytes, row_buf, K);
        for (uint32_t b = 0; b < B; ++b) {
            y[(size_t)b * N + n] = pairwise_dot_f32(x + (size_t)b * K, row_buf, 0, K);
        }
    }
    if (row_buf != stack_buf) free(row_buf);
}

static void cpu_linear_dispatch(const kont_model_t *m, float *y, const float *x,
                                const float *w_f32, const uint16_t *w_f16, const uint8_t *w_q4,
                                const kont_weight_tensor_t *wt,
                                uint32_t B, uint32_t N, uint32_t K, int32_t det) {
    if (wt && wt->data) {
        cpu_linear_wt_dispatch(wt, y, x, B, N, K, det);
    } else if (m->weight_dtype == (uint32_t)KONT_DTYPE_Q4_0) {
        kont_gemm_nt_q4(y, x, w_q4, B, N, K);
    } else if (m->weight_dtype == (uint32_t)KONT_DTYPE_F16) {
        kont_gemm_nt_f16(y, x, w_f16, B, N, K);
    } else {
        kont_gemm_nt_f32(y, x, w_f32, B, N, K, det);
    }
}

static void cpu_dequant_embed_wt(const kont_weight_tensor_t *wt, int32_t tid, float *xrow, uint32_t H) {
    if (wt->dtype == KONT_DTYPE_Q4_0) {
        size_t qs_off = kont_q4_qs_bytes(wt->rows, H);
        uint32_t nb = H >> 5u;
        const uint32_t *qs = (const uint32_t *)wt->data + ((size_t)tid * nb) * 4u;
        const uint16_t *sc = (const uint16_t *)((const uint8_t *)wt->data + qs_off) + (size_t)tid * nb;
        for (uint32_t blk = 0; blk < nb; ++blk) {
            float d = kont_f16_to_f32(sc[blk]);
            for (uint32_t wi = 0; wi < 4u; ++wi) {
                uint32_t w = qs[(size_t)blk * 4u + wi];
                for (uint32_t ni = 0; ni < 8u; ++ni) {
                    xrow[blk * 32u + wi * 8u + ni] = (float)((int)((w >> (ni * 4u)) & 0xFu) - 8) * d;
                }
            }
        }
        return;
    }
    const kont_dtype_traits_t *tr = kont_dtype_traits(wt->dtype);
    if (!tr || !tr->dequant_row_f32 || tr->block_elems == 0u) return;
    size_t row_bytes = ((size_t)H / (size_t)tr->block_elems) * (size_t)tr->block_bytes;
    tr->dequant_row_f32((const uint8_t *)wt->data + (size_t)tid * row_bytes, xrow, H);
}

static int32_t cpu_batch_exec_ex(const kont_model_t *m, kont_batch_ctx_t *bc,
                                 int32_t deterministic_gemm, int32_t compute_logits) {
    if (!m || !bc || bc->cur_batch == 0) return 0;
    kont_cpu_f16_lut_ensure();
    if (!kont_batch_ctx_ensure_cpu_scratch(bc, m, compute_logits != 0)) return 0;
    const uint32_t B  = bc->cur_batch;
    const uint32_t H  = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F  = m->ffn_dim;
    const uint32_t V  = m->vocab_size;
    const int use_f16_kv = (m->weight_dtype != (uint32_t)KONT_DTYPE_F32);

    for (uint32_t b = 0; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        float *xrow = bc->X + (size_t)b * H;
        if (m->wt_tok_embed.data) {
            cpu_dequant_embed_wt(&m->wt_tok_embed, tid, xrow, H);
        } else if (m->weight_dtype == (uint32_t)KONT_DTYPE_Q4_0) {
            size_t qs_off = kont_q4_qs_bytes(V, H);
            uint32_t nb = H >> 5u;
            const uint32_t *qs = (const uint32_t *)m->tok_embed_q4 + ((size_t)tid * nb) * 4u;
            const uint16_t *sc = (const uint16_t *)(m->tok_embed_q4 + qs_off) + (size_t)tid * nb;
            for (uint32_t blk = 0; blk < nb; ++blk) {
                float d = kont_f16_to_f32(sc[blk]);
                for (uint32_t wi = 0; wi < 4u; ++wi) {
                    uint32_t w = qs[(size_t)blk * 4u + wi];
                    for (uint32_t ni = 0; ni < 8u; ++ni) {
                        xrow[blk * 32u + wi * 8u + ni] = (float)((int)((w >> (ni * 4u)) & 0xFu) - 8) * d;
                    }
                }
            }
        } else if (m->weight_dtype == (uint32_t)KONT_DTYPE_F16) {
            const uint16_t *src = m->tok_embed_f16 + (size_t)tid * H;
            for (uint32_t i = 0; i < H; ++i) xrow[i] = kont_f16_to_f32(src[i]);
        } else {
            memcpy(xrow, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
        }
    }

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_att,
                                          bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        cpu_linear_dispatch(m, bc->Q, bc->XB, lw->wq, lw->wq_f16, lw->wq_q4, &lw->wt_q, B, H,  H, deterministic_gemm);
        cpu_linear_dispatch(m, bc->K, bc->XB, lw->wk, lw->wk_f16, lw->wk_q4, &lw->wt_k, B, KV, H, deterministic_gemm);
        cpu_linear_dispatch(m, bc->V, bc->XB, lw->wv, lw->wv_f16, lw->wv_q4, &lw->wt_v, B, KV, H, deterministic_gemm);

        for (uint32_t b = 0; b < B; ++b) {
            uint32_t pos = bc->positions[b];
            kont_seq_t *seq = bc->seqs[b];
            float *qb = bc->Q + (size_t)b * H;
            float *kb = bc->K + (size_t)b * KV;
            float *vb = bc->V + (size_t)b * KV;
            if (m->has_qkv_bias && lw->bq && lw->bk && lw->bv) {
                for (uint32_t i = 0; i < H;  ++i) qb[i] += lw->bq[i];
                for (uint32_t i = 0; i < KV; ++i) { kb[i] += lw->bk[i]; vb[i] += lw->bv[i]; }
            }
            /* Qwen3 per-head Q/K RMSNorm before RoPE */
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                for (uint32_t h = 0; h < m->n_heads; ++h) {
                    deterministic_rmsnorm_row_f32(qb + (size_t)h * m->head_dim, lw->q_norm,
                                                  qb + (size_t)h * m->head_dim, m->head_dim, m->rms_eps);
                }
                for (uint32_t h = 0; h < m->n_kv_heads; ++h) {
                    deterministic_rmsnorm_row_f32(kb + (size_t)h * m->head_dim, lw->k_norm,
                                                  kb + (size_t)h * m->head_dim, m->head_dim, m->rms_eps);
                }
            }
            apply_rope_f32(qb, m->n_heads, m->head_dim, pos, m->rope_theta, m->rope_neox);
            apply_rope_f32(kb, m->n_kv_heads, m->head_dim, pos, m->rope_theta, m->rope_neox);
            int32_t dst_block = seq->block_ids[pos / m->tokens_per_block];
            uint32_t blk_slot = pos % m->tokens_per_block;
            if (use_f16_kv) {
                uint16_t *kdst = slab_kv_ptr_f16(m, seq->arena, dst_block, l, blk_slot, 0);
                uint16_t *vdst = slab_kv_ptr_f16(m, seq->arena, dst_block, l, blk_slot, 1);
                for (uint32_t i = 0; i < KV; ++i) { kdst[i] = kont_pack_f16(kb[i]); vdst[i] = kont_pack_f16(vb[i]); }
            } else {
                memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 0), kb, (size_t)KV * sizeof(float));
                memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 1), vb, (size_t)KV * sizeof(float));
            }
        }
        if (!compute_logits && l + 1u == m->n_layers) break;

        for (uint32_t b = 0; b < B; ++b) {
            gqa_cow_attention_row(m, bc->seqs[b], l, bc->positions[b],
                                  bc->Q + (size_t)b * H, bc->att, bc->XB + (size_t)b * H);
        }
        cpu_linear_dispatch(m, bc->XB2, bc->XB, lw->wo, lw->wo_f16, lw->wo_q4, &lw->wt_o, B, H, H, deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];

        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_ffn,
                                          bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        cpu_linear_dispatch(m, bc->HB,  bc->XB, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, &lw->wt_gate, B, F, H, deterministic_gemm);
        cpu_linear_dispatch(m, bc->HB2, bc->XB, lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   &lw->wt_up,   B, F, H, deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * F; ++i) {
            float g = bc->HB[i];
            bc->HB[i] = (g / (1.0f + expf(-g))) * bc->HB2[i];
        }
        cpu_linear_dispatch(m, bc->XB, bc->HB, lw->w_down, lw->w_down_f16, lw->w_down_q4, &lw->wt_down, B, H, F, deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB[i];
    }

    if (compute_logits == 2) {
        for (uint32_t b = 0; b < B; ++b) {
            if (bc->want_logits && bc->want_logits[b]) {
                deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, m->rms_final,
                                              bc->XB + (size_t)b * H, H, m->rms_eps);
                cpu_linear_dispatch(m, bc->logits + (size_t)b * V, bc->XB + (size_t)b * H,
                                    m->lm_head, m->lm_head_f16, m->lm_head_q4, &m->wt_lm_head,
                                    1u, V, H, deterministic_gemm);
                bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
            } else {
                bc->out_tokens[b] = -1;
            }
        }
    } else if (compute_logits) {
        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, m->rms_final,
                                          bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        cpu_linear_dispatch(m, bc->logits, bc->XB, m->lm_head, m->lm_head_f16, m->lm_head_q4, &m->wt_lm_head, B, V, H, deterministic_gemm);
        for (uint32_t b = 0; b < B; ++b) {
            bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
        }
    } else {
        memset(bc->out_tokens, 0, (size_t)B * sizeof(int32_t));
    }
    return (int32_t)B;
}

int32_t kont_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc, int32_t deterministic_gemm) {
    return cpu_batch_exec_ex(m, bc, deterministic_gemm, 1);
}

/* =========================================================================
 * 3. `kont_backend_ops_t` Plugin Implementation (`KONT_BACKEND_CPU`)
 * ========================================================================= */

#define KONT_CPU_SLOTS 2u

typedef struct {
    kont_exec_ticket_t ticket;
    kont_exec_plan_t  *pinned_plan;
    kont_seq_t       **pinned_seqs;
    uint32_t           pinned_count;
    int32_t            batch_len;
    int32_t            compute_logits;
    int32_t            in_flight;
    int32_t           *out_tokens;
} kont_cpu_slot_t;

typedef struct {
    const kont_model_t *model;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint64_t            queue_instance;
    uint64_t            submitted_epoch;
    uint64_t            retired_epoch;
    pthread_mutex_t     lock;
    kont_cpu_slot_t     slots[KONT_CPU_SLOTS];
    float              *last_logits;
    uint32_t            last_logits_batch;
} kont_cpu_ctx_t;

static _Atomic uint64_t g_cpu_queue_inst = 1u;

static int32_t cpu_probe(kont_backend_info_t *info) {
    if (!info) return 0;
    info->backend_id              = KONT_BACKEND_CPU;
    info->name                    = "cpu";
    info->device_name             = kont_cpu_device_name();
    info->available               = 1;
    info->has_unified_memory      = 1;
    info->working_set_mb          = kont_hw_ram_mb();
    info->supports_async_pipeline = 0;
    info->native_dtype_mask       = (1u << KONT_DTYPE_F32) | (1u << KONT_DTYPE_F16) | (1u << KONT_DTYPE_Q4_0) |
                                    (1u << KONT_DTYPE_BF16) | (1u << KONT_DTYPE_FP8_E4M3) |
                                    (1u << KONT_DTYPE_Q8_0) | (1u << KONT_DTYPE_Q4_K_M) | (1u << KONT_DTYPE_Q6_K);
    return 1;
}

static void *cpu_ctx_create(const kont_model_t *model, kont_arena_t *arena,
                            uint32_t max_batch, uint32_t max_seq_len) {
    if (!model || !arena || max_batch == 0u || max_seq_len == 0u) return NULL;
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)calloc(1, sizeof(kont_cpu_ctx_t));
    if (!cc) return NULL;
    cc->model          = model;
    cc->arena          = arena;
    cc->max_batch      = max_batch;
    cc->max_seq_len    = max_seq_len;
    cc->queue_instance = atomic_fetch_add_explicit(&g_cpu_queue_inst, 1u, memory_order_relaxed);
    pthread_mutex_init(&cc->lock, NULL);
    cc->last_logits = kont_alloc_aligned_f32((size_t)max_batch * model->vocab_size);
    for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) {
        cc->slots[s].pinned_seqs = (kont_seq_t **)calloc(max_batch, sizeof(kont_seq_t *));
        cc->slots[s].out_tokens  = (int32_t *)calloc(max_batch, sizeof(int32_t));
        if (!cc->slots[s].pinned_seqs || !cc->slots[s].out_tokens) {
            pthread_mutex_destroy(&cc->lock);
            free(cc->last_logits);
            for (uint32_t j = 0u; j <= s; ++j) { free(cc->slots[j].pinned_seqs); free(cc->slots[j].out_tokens); }
            free(cc);
            return NULL;
        }
    }
    if (!cc->last_logits) {
        pthread_mutex_destroy(&cc->lock);
        for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) { free(cc->slots[s].pinned_seqs); free(cc->slots[s].out_tokens); }
        free(cc);
        return NULL;
    }
    return cc;
}

static void cpu_release_slot_locked(kont_cpu_slot_t *slot) {
    for (uint32_t j = 0u; j < slot->pinned_count; ++j) {
        if (slot->pinned_seqs[j]) {
            kont_seq_release_all(slot->pinned_seqs[j]);
            slot->pinned_seqs[j] = NULL;
        }
    }
    slot->pinned_count = 0u;
    if (slot->pinned_plan) {
        kont_exec_plan_release(slot->pinned_plan);
        slot->pinned_plan = NULL;
    }
    slot->in_flight = 0;
}

static void cpu_ctx_destroy(void *ctx) {
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)ctx;
    if (!cc) return;
    pthread_mutex_lock(&cc->lock);
    for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) {
        if (cc->slots[s].in_flight) cpu_release_slot_locked(&cc->slots[s]);
        free(cc->slots[s].pinned_seqs);
        free(cc->slots[s].out_tokens);
    }
    pthread_mutex_unlock(&cc->lock);
    pthread_mutex_destroy(&cc->lock);
    free(cc->last_logits);
    free(cc);
}

static int32_t cpu_zero_copy_arena(const void *ctx) { return ctx ? 1 : 0; }

static kont_exec_ticket_t cpu_submit_ticket(void *ctx, kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                            int32_t deterministic_gemm, int32_t compute_logits) {
    kont_exec_ticket_t invalid = { (int32_t)KONT_BACKEND_CPU, -1, 0ULL, 0ULL, 0ULL };
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)ctx;
    if (!cc || !plan || !bc || bc->cur_batch == 0u || bc->cur_batch > cc->max_batch) return invalid;

    pthread_mutex_lock(&cc->lock);
    int32_t slot_id = -1;
    for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) {
        if (!cc->slots[s].in_flight) { slot_id = (int32_t)s; break; }
    }
    if (slot_id < 0) { pthread_mutex_unlock(&cc->lock); return invalid; }

    kont_cpu_slot_t *slot = &cc->slots[slot_id];
    slot->pinned_count = 0u;
    for (uint32_t b = 0u; b < bc->cur_batch; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int seen = 0;
        for (uint32_t k = 0u; k < b; ++k) if (bc->seqs[k] == seq) { seen = 1; break; }
        if (!seen) {
            kont_seq_t *pin = kont_seq_fork(seq);
            if (!pin) {
                cpu_release_slot_locked(slot);
                pthread_mutex_unlock(&cc->lock);
                return invalid;
            }
            slot->pinned_seqs[slot->pinned_count++] = pin;
        }
    }

    int32_t ran = cpu_batch_exec_ex(cc->model, bc, deterministic_gemm, compute_logits);
    if (ran <= 0) {
        cpu_release_slot_locked(slot);
        pthread_mutex_unlock(&cc->lock);
        return invalid;
    }
    memcpy(slot->out_tokens, bc->out_tokens, (size_t)ran * sizeof(int32_t));
    if (compute_logits) {
        memcpy(cc->last_logits, bc->logits, (size_t)ran * cc->model->vocab_size * sizeof(float));
        cc->last_logits_batch = (uint32_t)ran;
    }

    kont_exec_plan_retain(plan);
    slot->pinned_plan    = plan;
    slot->batch_len      = ran;
    slot->compute_logits = compute_logits;
    slot->in_flight      = 1;
    cc->submitted_epoch++;
    slot->ticket.backend_id     = (int32_t)KONT_BACKEND_CPU;
    slot->ticket.slot_id        = slot_id;
    slot->ticket.queue_instance = cc->queue_instance;
    slot->ticket.submit_epoch   = cc->submitted_epoch;
    slot->ticket.plan_id        = plan->plan_id;
    kont_exec_ticket_t out = slot->ticket;
    pthread_mutex_unlock(&cc->lock);
    return out;
}

static int32_t cpu_await_ticket(void *ctx, kont_exec_ticket_t ticket, kont_batch_ctx_t *bc) {
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)ctx;
    if (!cc || ticket.backend_id != (int32_t)KONT_BACKEND_CPU ||
        ticket.queue_instance != cc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_CPU_SLOTS) return 0;

    pthread_mutex_lock(&cc->lock);
    kont_cpu_slot_t *slot = &cc->slots[ticket.slot_id];
    if (!slot->in_flight || ticket.submit_epoch != slot->ticket.submit_epoch ||
        ticket.submit_epoch != cc->retired_epoch + 1u) {
        pthread_mutex_unlock(&cc->lock);
        return 0;
    }
    int32_t ran = slot->batch_len;
    if (bc && ran > 0) {
        if (slot->compute_logits) memcpy(bc->out_tokens, slot->out_tokens, (size_t)ran * sizeof(int32_t));
        else memset(bc->out_tokens, 0, (size_t)ran * sizeof(int32_t));
    }
    cc->retired_epoch = ticket.submit_epoch;
    cpu_release_slot_locked(slot);
    pthread_mutex_unlock(&cc->lock);
    return ran;
}

static int32_t cpu_inflight_slots(void *ctx) {
    kont_cpu_ctx_t *cc = (kont_cpu_ctx_t *)ctx;
    if (!cc) return 0;
    int32_t n = 0;
    pthread_mutex_lock(&cc->lock);
    for (uint32_t s = 0u; s < KONT_CPU_SLOTS; ++s) if (cc->slots[s].in_flight) ++n;
    pthread_mutex_unlock(&cc->lock);
    return n;
}

static uint64_t cpu_logits_fnv64(const void *ctx, uint32_t batch_idx) {
    const kont_cpu_ctx_t *cc = (const kont_cpu_ctx_t *)ctx;
    if (!cc || !cc->model || batch_idx >= cc->last_logits_batch || !cc->last_logits) return 0ULL;
    const uint32_t V = cc->model->vocab_size;
    const uint32_t *words = (const uint32_t *)cc->last_logits + (size_t)batch_idx * V;
    uint64_t h = 14695981039346656037ULL;
    for (uint32_t i = 0; i < V; ++i) { h ^= (uint64_t)words[i]; h *= 1099511628211ULL; }
    return h;
}

static int32_t cpu_logits_equal(const void *ctx, uint32_t idx_a, uint32_t idx_b) {
    const kont_cpu_ctx_t *cc = (const kont_cpu_ctx_t *)ctx;
    if (!cc || !cc->model || idx_a >= cc->last_logits_batch || idx_b >= cc->last_logits_batch) return 0;
    const uint32_t V = cc->model->vocab_size;
    return (memcmp(cc->last_logits + (size_t)idx_a * V,
                   cc->last_logits + (size_t)idx_b * V, (size_t)V * sizeof(float)) == 0) ? 1 : 0;
}

static const float *cpu_logits_ptr(const void *ctx, uint32_t batch_idx) {
    const kont_cpu_ctx_t *cc = (const kont_cpu_ctx_t *)ctx;
    if (!cc || !cc->model || !cc->last_logits || batch_idx >= cc->last_logits_batch) return NULL;
    return cc->last_logits + (size_t)batch_idx * cc->model->vocab_size;
}

static int32_t cpu_verify_quant_gemm_0ulp(kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    const kont_dtype_traits_t *tr = kont_dtype_traits(w_dtype);
    if (!tr || tr->block_elems == 0u || tr->block_bytes == 0u) return 0;
    uint32_t blk = tr->block_elems;
    uint32_t K = ((dim > 0u ? dim : blk) + blk - 1u) / blk * blk;
    uint32_t N = (dim >= 16u) ? ((dim > 64u) ? 64u : dim) : 16u;
    uint32_t B = (batch_size >= 2u) ? ((batch_size > 16u) ? 16u : batch_size) : 2u;
    size_t w_bytes = (size_t)N * ((size_t)K / (size_t)blk) * (size_t)tr->block_bytes;

    float *x = (float *)malloc((size_t)B * K * sizeof(float));
    float *w_f32 = (float *)malloc((size_t)N * K * sizeof(float));
    uint8_t *w_q = (uint8_t *)malloc(w_bytes);
    float *y_batched = (float *)malloc((size_t)B * N * sizeof(float));
    float *y_single = (float *)malloc((size_t)N * sizeof(float));
    if (!x || !w_f32 || !w_q || !y_batched || !y_single) {
        free(x); free(w_f32); free(w_q); free(y_batched); free(y_single);
        return 0;
    }

    uint64_t rng = 0x9e3779b97f4a7c15ULL ^ (uint64_t)w_dtype;
    for (size_t i = 0; i < (size_t)B * K; ++i) {
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        x[i] = ((float)((int32_t)(rng >> 33) - 1073741824) / 1073741824.0f) * 1.25f;
    }
    for (size_t i = 0; i < (size_t)N * K; ++i) {
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        w_f32[i] = ((float)((int32_t)(rng >> 33) - 1073741824) / 1073741824.0f) * 0.5f;
    }

    int32_t ok = kont_quantize_f32_to_dtype(w_f32, N, K, w_dtype, w_q);
    if (ok) {
        kont_weight_tensor_t wt;
        memset(&wt, 0, sizeof(wt));
        wt.data = w_q;
        wt.byte_len = w_bytes;
        wt.rows = N;
        wt.cols = K;
        wt.dtype = w_dtype;
        cpu_linear_wt_dispatch(&wt, y_batched, x, B, N, K, 1);
        for (uint32_t b = 0; b < B && ok; ++b) {
            cpu_linear_wt_dispatch(&wt, y_single, x + (size_t)b * K, 1u, N, K, 1);
            if (memcmp(y_batched + (size_t)b * N, y_single, (size_t)N * sizeof(float)) != 0 ||
                isnan(y_single[0])) {
                ok = 0;
            }
        }
    }
    free(x); free(w_f32); free(w_q); free(y_batched); free(y_single);
    return ok;
}

static int32_t cpu_verify_0ulp(kont_op_kind_t op_kind, kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    if (op_kind == KONT_OP_RMSNORM) return kont_verify_batch_invariance_f32(dim, batch_size);
    if (op_kind == KONT_OP_GEMM && w_dtype == KONT_DTYPE_F32) return kont_verify_batch_gemm_invariance_f32(dim, batch_size);
    if (op_kind == KONT_OP_GEMM && w_dtype == KONT_DTYPE_Q4_0) return kont_verify_cpu_simd_q4_parity(dim, batch_size);
    if (op_kind == KONT_OP_GEMM &&
        (w_dtype == KONT_DTYPE_F16 || w_dtype == KONT_DTYPE_BF16 ||
         w_dtype == KONT_DTYPE_FP8_E4M3 || w_dtype == KONT_DTYPE_Q8_0 ||
         w_dtype == KONT_DTYPE_Q4_K_M || w_dtype == KONT_DTYPE_Q6_K)) {
        return cpu_verify_quant_gemm_0ulp(w_dtype, dim, batch_size);
    }
    return 0;
}

static uint64_t cpu_bench_bitset_152k(uint32_t batch_size, uint32_t iters) {
    return kont_bitset_bench_152k(batch_size * iters);
}

static const kont_backend_ops_t g_cpu_backend_ops = {
    .backend_id          = KONT_BACKEND_CPU,
    .name                = "cpu",
    .probe               = cpu_probe,
    .ctx_create          = cpu_ctx_create,
    .ctx_destroy         = cpu_ctx_destroy,
    .ctx_zero_copy_arena = cpu_zero_copy_arena,
    .plan_compile        = NULL,
    .plan_destroy        = NULL,
    .submit_ticket       = cpu_submit_ticket,
    .await_ticket        = cpu_await_ticket,
    .inflight_slots      = cpu_inflight_slots,
    .batch_logits_fnv64  = cpu_logits_fnv64,
    .batch_logits_equal  = cpu_logits_equal,
    .batch_logits_ptr    = cpu_logits_ptr,
    .verify_0ulp         = cpu_verify_0ulp,
    .bench_bitset_152k   = cpu_bench_bitset_152k
};

void kont_cpu_backend_register(void) {
    kont_backend_register(&g_cpu_backend_ops);
    const kont_kernel_entry_t entries[] = {
        { { KONT_BACKEND_CPU, KONT_OP_RMSNORM, KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 1u }, "cpu_pairwise_rmsnorm_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 1u }, "cpu_pairwise_gemm_f32_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F32, 0u }, "cpu_accelerate_sgemm_f32",   0u, 1u, 0u, 20u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_F16,      KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_f16_0ulp",      1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q4_0,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_gemm_q4_0_0ulp",              1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_BF16,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_bf16_0ulp",     1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_fp8_e4m3_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q8_0,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_q8_0_0ulp",     1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q4_K_M,   KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_q4_k_m_0ulp",   1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CPU, KONT_OP_GEMM,    KONT_DTYPE_Q6_K,     KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "cpu_pairwise_gemm_q6_k_0ulp",     1u, 1u, 0u, 10u, NULL }
    };
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        kont_registry_register_kernel(&entries[i]);
    }
}
