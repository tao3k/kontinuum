/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable POSIX C11 + SIMD CPU Compute Kernels (`KONT_BACKEND_CPU`):
 *   - 0-ULP batch-invariant pairwise RMSNorm, RoPE, COW GQA attention, and
 *     multi-dtype GEMM (F32, F16, Q4_0, BF16, FP8_E4M3, Q8_0, Q4_K_M, Q6_K)
 *   - Optional Apple Accelerate SGEMM fast path when `KONT_ENABLE_ACCELERATE`
 *     is explicitly enabled on Darwin (disabled in portable POSIX builds)
 *   - Extracted from `csrc/backends/cpu/cpu_backend.c` (851L -> ~298L) so the
 *     backend vtable & ticket FIFO stay cleanly decoupled from SIMD math.
 */

#include "cpu_internal.h"
#include "cpu_gqa_simd.h"
#include "cpu_simd_q4.h"
#include "cpu_simd_quant.h"
#include "kont_model_spec.h"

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
    kont_gemm_nt_quant_simd_ex(KONT_DTYPE_F32, y, x, w, B, N, K, 0u, 0);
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
    kont_gemm_nt_quant_simd_ex(KONT_DTYPE_F32, y, x, w, B, N, K, 0u, 0);
#endif
}

static void kont_gemm_nt_f16(float *y, const float *x, const uint16_t *w,
                             uint32_t B, uint32_t N, uint32_t K) {
    kont_gemm_nt_quant_simd_ex(KONT_DTYPE_F16, y, x, w, B, N, K, 0u, 0);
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
    float cos_buf[256], sin_buf[256];
    if (half <= 256u) {
        for (uint32_t i = 0u; i < half; ++i) {
            float freq = 1.0f / powf(theta, (float)(2u * i) / (float)head_dim);
            float val = (float)pos * freq;
            cos_buf[i] = cosf(val);
            sin_buf[i] = sinf(val);
        }
        for (uint32_t h = 0u; h < n_heads; ++h) {
            float *vh = vec + (size_t)h * head_dim;
            if (rope_neox) {
                for (uint32_t i = 0u; i < half; ++i) {
                    float c = cos_buf[i], s = sin_buf[i];
                    float v0 = vh[i], v1 = vh[i + half];
                    vh[i]        = v0 * c - v1 * s;
                    vh[i + half] = v0 * s + v1 * c;
                }
            } else {
                for (uint32_t i = 0u; i < half; ++i) {
                    float c = cos_buf[i], s = sin_buf[i];
                    float v0 = vh[2u * i], v1 = vh[2u * i + 1u];
                    vh[2u * i]      = v0 * c - v1 * s;
                    vh[2u * i + 1u] = v0 * s + v1 * c;
                }
            }
        }
        return;
    }
    for (uint32_t h = 0u; h < n_heads; ++h) {
        float *vh = vec + (size_t)h * head_dim;
        for (uint32_t i = 0u; i < half; ++i) {
            float freq = 1.0f / powf(theta, (float)(2u * i) / (float)head_dim);
            float val = (float)pos * freq;
            float c = cosf(val), s = sinf(val);
            uint32_t i0 = rope_neox ? i : (2u * i);
            uint32_t i1 = rope_neox ? (i + half) : (2u * i + 1u);
            float v0 = vh[i0], v1 = vh[i1];
            vh[i0] = v0 * c - v1 * s;
            vh[i1] = v0 * s + v1 * c;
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

static inline uint8_t *slab_kv_slot_ptr_q8(const kont_model_t *m, const kont_arena_t *arena,
                                           int32_t block_id, uint32_t layer, uint32_t slot) {
    size_t slot_b = (size_t)kont_kv_slot_bytes(m->kv_dim, (uint32_t)KONT_DTYPE_Q8_0);
    size_t per_layer = (size_t)m->tokens_per_block * slot_b;
    return arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block
         + (size_t)layer * per_layer + (size_t)slot * slot_b;
}

static void cpu_quantize_vec_q8_0_kv(const float *src, int8_t *dst_qs, uint16_t *dst_scales, uint32_t n) {
    const uint32_t n_groups = n >> 5u;
    for (uint32_t g = 0u; g < n_groups; ++g) {
        const float *xg = src + (size_t)g * 32u;
        int8_t *qg = dst_qs + (size_t)g * 32u;
        float amax = 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) {
            float a = fabsf(xg[i]);
            if (a > amax) amax = a;
        }
        float sc_f32 = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
        if (sc_f32 > 65504.0f) sc_f32 = 65504.0f;
        uint16_t sc_h = kont_pack_f16(sc_f32);
        dst_scales[g] = sc_h;
        float d = kont_cpu_f16_lut_read(sc_h);
        float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
        for (uint32_t i = 0u; i < 32u; ++i) {
            float qf = rintf(xg[i] * inv_d);
            if (qf > 127.0f) qf = 127.0f;
            else if (qf < -127.0f) qf = -127.0f;
            qg[i] = (int8_t)qf;
        }
    }
}

size_t kont_batch_ctx_gqa_worker_att_bytes(const kont_batch_ctx_t *bc) {
    if (!bc || !bc->gqa_worker_att) return 0u;
    return (size_t)bc->gqa_worker_att_workers * bc->gqa_worker_att_stride * sizeof(float);
}

uint32_t kont_batch_ctx_gqa_worker_att_reallocs(const kont_batch_ctx_t *bc) {
    return bc ? bc->gqa_worker_att_reallocs : 0u;
}

static int ensure_cpu_gqa_worker_att(kont_batch_ctx_t *bc, uint32_t need_len, uint32_t n_workers) {
    if (!bc || need_len == 0u) return 0;
    if (n_workers < 1u) n_workers = 1u;
    size_t want_len = (bc->max_seq_len > need_len) ? (size_t)bc->max_seq_len : (size_t)need_len;
    size_t stride = (want_len + 15u) & ~(size_t)15u; /* 64-byte cache-line isolation */
    if (bc->gqa_worker_att && bc->gqa_worker_att_workers >= n_workers &&
        bc->gqa_worker_att_stride >= stride) {
        return 1;
    }
    float *buf = kont_alloc_aligned_f32((size_t)n_workers * stride);
    if (!buf) return 0;
    free(bc->gqa_worker_att);
    bc->gqa_worker_att = buf;
    bc->gqa_worker_att_stride = stride;
    bc->gqa_worker_att_workers = n_workers;
    bc->gqa_worker_att_reallocs++;
    return 1;
}

static void gqa_cow_attention_head(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                                   uint32_t pos, uint32_t h, const float *q_row,
                                   float *att_buf, float *out_row) {
    const uint32_t hd        = m->head_dim;
    const uint32_t kv_mul    = m->n_heads / m->n_kv_heads;
    const float    inv_sqrt_hd = 1.0f / sqrtf((float)hd);
    const uint32_t kv_dt     = kont_model_kv_dtype(m);
    const uint32_t kv_groups = m->kv_dim >> 5u;
    const uint32_t hd_groups = hd >> 5u;
    const float   *qh        = q_row + (size_t)h * hd;
    const uint32_t kvh       = h / kv_mul;
    float max_score = -FLT_MAX;

    for (uint32_t t = 0u; t <= pos; ++t) {
        int32_t t_bid   = seq->block_ids[t / m->tokens_per_block];
        uint32_t t_slot = t % m->tokens_per_block;
        float score;
        if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
            const uint8_t *sp = slab_kv_slot_ptr_q8(m, seq->arena, t_bid, layer, t_slot);
            const int8_t *kt = (const int8_t *)sp + (size_t)kvh * hd;
            const uint16_t *ks = (const uint16_t *)(sp + 2u * (size_t)m->kv_dim) + (size_t)kvh * hd_groups;
            score = kont_gqa_dot_q8_0_head_simd(qh, kt, ks, hd) * inv_sqrt_hd;
        } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
            const uint16_t *kt = slab_kv_ptr_f16(m, seq->arena, t_bid, layer, t_slot, 0) + (size_t)kvh * hd;
            score = kont_gqa_dot_f16_head_simd(qh, kt, hd) * inv_sqrt_hd;
        } else {
            const float *kt = slab_kv_ptr_f32(m, seq->arena, t_bid, layer, t_slot, 0) + (size_t)kvh * hd;
            score = kont_gqa_dot_f32_head_simd(qh, kt, hd) * inv_sqrt_hd;
        }
        att_buf[t] = score;
        if (score > max_score) max_score = score;
    }

    float sum_exp = 0.0f;
    for (uint32_t t = 0u; t <= pos; ++t) {
        float e = expf(att_buf[t] - max_score);
        att_buf[t] = e;
        sum_exp += e;
    }
    float inv_sum = 1.0f / sum_exp;
    float *out_h = out_row + (size_t)h * hd;
    memset(out_h, 0, (size_t)hd * sizeof(float));

    for (uint32_t t = 0u; t <= pos; ++t) {
        float p = att_buf[t] * inv_sum;
        int32_t t_bid   = seq->block_ids[t / m->tokens_per_block];
        uint32_t t_slot = t % m->tokens_per_block;
        if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
            const uint8_t *sp = slab_kv_slot_ptr_q8(m, seq->arena, t_bid, layer, t_slot);
            const int8_t *vt = (const int8_t *)(sp + (size_t)m->kv_dim) + (size_t)kvh * hd;
            const uint16_t *vs = (const uint16_t *)(sp + 2u * (size_t)m->kv_dim + 2u * (size_t)kv_groups)
                               + (size_t)kvh * hd_groups;
            kont_gqa_axpy_q8_0_head_simd(out_h, vt, vs, p, hd);
        } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
            const uint16_t *vt = slab_kv_ptr_f16(m, seq->arena, t_bid, layer, t_slot, 1) + (size_t)kvh * hd;
            kont_gqa_axpy_f16_head_simd(out_h, vt, p, hd);
        } else {
            const float *vt = slab_kv_ptr_f32(m, seq->arena, t_bid, layer, t_slot, 1) + (size_t)kvh * hd;
            kont_gqa_axpy_f32_head_simd(out_h, vt, p, hd);
        }
    }
}

static void gqa_cow_attention_row(const kont_model_t *m, kont_seq_t *seq, uint32_t layer,
                                  uint32_t pos, const float *q_row, float *att_buf, float *out_row) {
    for (uint32_t h = 0u; h < m->n_heads; ++h) {
        gqa_cow_attention_head(m, seq, layer, pos, h, q_row, att_buf, out_row);
    }
}

typedef struct {
    const kont_model_t *m;
    kont_batch_ctx_t   *bc;
    uint32_t            layer;
} cpu_gqa_task_arg_t;

static void cpu_gqa_attend_parallel_worker(void *varg, uint32_t worker_id,
                                           uint32_t task_lo, uint32_t task_hi) {
    const cpu_gqa_task_arg_t *a = (const cpu_gqa_task_arg_t *)varg;
    const kont_model_t *m = a->m;
    kont_batch_ctx_t *bc  = a->bc;
    const uint32_t H   = m->hidden_dim;
    const uint32_t n_h = m->n_heads;
    float *att_buf = bc->gqa_worker_att + (size_t)worker_id * bc->gqa_worker_att_stride;
    for (uint32_t t = task_lo; t < task_hi; ++t) {
        uint32_t b = t / n_h;
        uint32_t h = t % n_h;
        gqa_cow_attention_head(m, bc->seqs[b], a->layer, bc->positions[b], h,
                               bc->Q + (size_t)b * H, att_buf, bc->XB + (size_t)b * H);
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
        if (m->has_qkv_bias && lw->bq && lw->bk && lw->bv) {
            for (uint32_t i = 0; i < m->hidden_dim; ++i) ctx->q[i] += lw->bq[i];
            for (uint32_t i = 0; i < m->kv_dim; ++i) { ctx->k[i] += lw->bk[i]; ctx->v[i] += lw->bv[i]; }
        }
        if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
            for (uint32_t h = 0; h < m->n_heads; ++h) {
                deterministic_rmsnorm_row_f32(ctx->q + (size_t)h * m->head_dim, lw->q_norm,
                                              ctx->q + (size_t)h * m->head_dim, m->head_dim, m->rms_eps);
            }
            for (uint32_t h = 0; h < m->n_kv_heads; ++h) {
                deterministic_rmsnorm_row_f32(ctx->k + (size_t)h * m->head_dim, lw->k_norm,
                                              ctx->k + (size_t)h * m->head_dim, m->head_dim, m->rms_eps);
            }
        }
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
    const int has_fp8_scale = (wt->dtype == KONT_DTYPE_FP8_E4M3 &&
                               wt->scale_inv && wt->scale_block_r > 0u && wt->scale_block_c > 0u);
    if (wt->dtype == KONT_DTYPE_Q4_0) {
        kont_gemm_nt_q4(y, x, (const uint8_t *)wt->data, B, N, K);
        return;
    }
    if (wt->dtype == KONT_DTYPE_F32) {
        kont_gemm_nt_f32(y, x, (const float *)wt->data, B, N, K, det);
        return;
    }
    if (has_fp8_scale && kont_gemm_nt_fp8_block_simd_ex(wt, 0u, y, x, B, N, K, 0u, 0)) {
        return;
    }
    if (!has_fp8_scale && kont_gemm_nt_quant_simd_ex(wt->dtype, y, x, wt->data, B, N, K, 0u, 0)) {
        return;
    }
    float stack_buf[4096];
    float *row_buf = (K <= 4096u) ? stack_buf : (float *)malloc((size_t)K * sizeof(float));
    if (!row_buf) return;
    for (uint32_t n = 0; n < N; ++n) {
        kont_cpu_dequant_wt_row(wt, n, row_buf, K);
        for (uint32_t b = 0; b < B; ++b) {
            y[(size_t)b * N + n] = kont_dot_f32_1row(x + (size_t)b * K, row_buf, K);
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

void kont_cpu_dequant_wt_row(const kont_weight_tensor_t *wt, uint32_t row, float *dst, uint32_t cols) {
    if (!wt || !wt->data || !dst || cols == 0u) return;
    if (wt->dtype == KONT_DTYPE_F32) {
        memcpy(dst, (const float *)wt->data + (size_t)row * cols, (size_t)cols * sizeof(float));
        return;
    }
    if (wt->dtype == KONT_DTYPE_Q4_0) {
        kont_cpu_f16_lut_ensure();
        size_t qs_off = kont_q4_qs_bytes(wt->rows, cols);
        uint32_t nb = cols >> 5u;
        const uint32_t *qs = (const uint32_t *)wt->data + ((size_t)row * nb) * 4u;
        const uint16_t *sc = (const uint16_t *)((const uint8_t *)wt->data + qs_off) + (size_t)row * nb;
        for (uint32_t blk = 0u; blk < nb; ++blk) {
            float d = kont_cpu_f16_lut_read(sc[blk]);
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
    if (wt->dtype == KONT_DTYPE_FP8_E4M3 &&
        wt->scale_inv && wt->scale_block_r > 0u && wt->scale_block_c > 0u && wt->scale_cols > 0u) {
        const float *srow = wt->scale_inv + (size_t)(row / wt->scale_block_r) * wt->scale_cols;
        uint32_t bc = wt->scale_block_c;
        for (uint32_t c = 0u; c < cols; ++c) {
            dst[c] *= srow[c / bc];
        }
    }
}

void kont_cpu_gemm_nt_weight_slice(float *y, const float *x, const float *w_f32,
                                   const kont_weight_tensor_t *wt, uint32_t row_off,
                                   uint32_t B, uint32_t N, uint32_t K) {
    if (!y || !x || B == 0u || N == 0u || K == 0u) return;
    if (wt && wt->data) {
        const int has_fp8_scale = (wt->dtype == KONT_DTYPE_FP8_E4M3 &&
                                   wt->scale_inv && wt->scale_block_r > 0u && wt->scale_block_c > 0u);
        if (wt->dtype == KONT_DTYPE_Q4_0) {
            uint32_t tot_rows = (wt->rows > 0u) ? wt->rows : (row_off + N);
            kont_gemm_nt_q4_slice_simd_ex(y, x, (const uint8_t *)wt->data,
                                          tot_rows, row_off, B, N, K, 0u, 0);
            return;
        }
        if (has_fp8_scale && kont_gemm_nt_fp8_block_simd_ex(wt, row_off, y, x, B, N, K, 0u, 0)) {
            return;
        }
        const kont_dtype_traits_t *tr = kont_dtype_traits(wt->dtype);
        if (!has_fp8_scale && tr && tr->block_elems > 0u && (K % tr->block_elems) == 0u) {
            size_t row_bytes = ((size_t)K / (size_t)tr->block_elems) * (size_t)tr->block_bytes;
            const uint8_t *base = (const uint8_t *)wt->data + (size_t)row_off * row_bytes;
            if (kont_gemm_nt_quant_simd_ex(wt->dtype, y, x, base, B, N, K, 0u, 0)) return;
        }
        float stack_buf[4096];
        float *row_buf = (K <= 4096u) ? stack_buf : (float *)malloc((size_t)K * sizeof(float));
        if (!row_buf) return;
        for (uint32_t n = 0u; n < N; ++n) {
            kont_cpu_dequant_wt_row(wt, row_off + n, row_buf, K);
            for (uint32_t b = 0u; b < B; ++b) {
                y[(size_t)b * N + n] = kont_dot_f32_1row(x + (size_t)b * K, row_buf, K);
            }
        }
        if (row_buf != stack_buf) free(row_buf);
        return;
    }
    if (w_f32) {
        kont_gemm_nt_quant_simd_ex(KONT_DTYPE_F32, y, x, w_f32 + (size_t)row_off * K, B, N, K, 0u, 0);
    }
}

float kont_cpu_dot_f32_0ulp(const float *a, const float *b, uint32_t n) {
    return kont_dot_f32_1row(a, b, n);
}

int32_t kont_verify_cpu_simd_frontier_0ulp(void) {
    return kont_verify_cpu_simd_frontier_0ulp_impl();
}

static void cpu_dequant_embed_wt(const kont_weight_tensor_t *wt, int32_t tid, float *xrow, uint32_t H) {
    kont_cpu_dequant_wt_row(wt, (uint32_t)tid, xrow, H);
}

typedef struct {
    const kont_model_t      *m;
    kont_batch_ctx_t        *bc;
    const kont_model_spec_t *spec;
    uint32_t                 B, H, KV, F;
    uint32_t                 kv_dt, kv_groups, rope_neox;
    int32_t                  deterministic_gemm;
    int32_t                  compute_logits;
    int                      next_rms_prefused;
} cpu_gqa_vm_ctx_t;

static int32_t cpu_gqa_vm_exec_op(void *vptr, uint32_t l, const kont_plan_op_t *op, int32_t gop, int32_t is_last_layer) {
    cpu_gqa_vm_ctx_t *vc = (cpu_gqa_vm_ctx_t *)vptr;
    const kont_model_t *m = vc->m;
    kont_batch_ctx_t *bc = vc->bc;
    const kont_model_spec_t *spec = vc->spec;
    const kont_layer_weights_t *lw = &m->layers[l];
    const uint32_t B = vc->B, H = vc->H, KV = vc->KV, F = vc->F;

    if (op && op->opcode == (uint16_t)KONT_PLAN_OP_RESIDUAL_RMS_NEXT) {
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
        if (!is_last_layer) {
            const float *next_rms = m->layers[l + 1u].rms_att;
            for (uint32_t b = 0; b < B; ++b) {
                deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, next_rms,
                                              bc->XB + (size_t)b * H, H, m->rms_eps);
            }
            vc->next_rms_prefused = 1;
        }
        return KONT_PLAN_VM_CONT;
    }

    if (gop < 0) return KONT_PLAN_VM_CONT;

    switch (gop) {
    case KONT_GRAPH_OP_RMSNORM_ATT:
        if (vc->next_rms_prefused) {
            vc->next_rms_prefused = 0;
        } else {
            for (uint32_t b = 0; b < B; ++b) {
                deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_att,
                                              bc->XB + (size_t)b * H, H, m->rms_eps);
            }
        }
        break;
    case KONT_GRAPH_OP_QKV_PROJ:
        vc->next_rms_prefused = 0;
        cpu_linear_dispatch(m, bc->Q, bc->XB, lw->wq, lw->wq_f16, lw->wq_q4, &lw->wt_q, B, H,  H, vc->deterministic_gemm);
        cpu_linear_dispatch(m, bc->K, bc->XB, lw->wk, lw->wk_f16, lw->wk_q4, &lw->wt_k, B, KV, H, vc->deterministic_gemm);
        cpu_linear_dispatch(m, bc->V, bc->XB, lw->wv, lw->wv_f16, lw->wv_q4, &lw->wt_v, B, KV, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bq && lw->bk && lw->bv) {
            for (uint32_t b = 0; b < B; ++b) {
                float *qb = bc->Q + (size_t)b * H;
                float *kb = bc->K + (size_t)b * KV;
                float *vb = bc->V + (size_t)b * KV;
                for (uint32_t i = 0; i < H;  ++i) qb[i] += lw->bq[i];
                for (uint32_t i = 0; i < KV; ++i) { kb[i] += lw->bk[i]; vb[i] += lw->bv[i]; }
            }
        }
        break;
    case KONT_GRAPH_OP_Q_PROJ:
        vc->next_rms_prefused = 0;
        cpu_linear_dispatch(m, bc->Q, bc->XB, lw->wq, lw->wq_f16, lw->wq_q4, &lw->wt_q, B, H, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bq) {
            for (uint32_t b = 0; b < B; ++b) {
                float *qb = bc->Q + (size_t)b * H;
                for (uint32_t i = 0; i < H; ++i) qb[i] += lw->bq[i];
            }
        }
        break;
    case KONT_GRAPH_OP_K_PROJ:
        cpu_linear_dispatch(m, bc->K, bc->XB, lw->wk, lw->wk_f16, lw->wk_q4, &lw->wt_k, B, KV, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bk) {
            for (uint32_t b = 0; b < B; ++b) {
                float *kb = bc->K + (size_t)b * KV;
                for (uint32_t i = 0; i < KV; ++i) kb[i] += lw->bk[i];
            }
        }
        break;
    case KONT_GRAPH_OP_V_PROJ:
        cpu_linear_dispatch(m, bc->V, bc->XB, lw->wv, lw->wv_f16, lw->wv_q4, &lw->wt_v, B, KV, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bv) {
            for (uint32_t b = 0; b < B; ++b) {
                float *vb = bc->V + (size_t)b * KV;
                for (uint32_t i = 0; i < KV; ++i) vb[i] += lw->bv[i];
            }
        }
        break;
    case KONT_GRAPH_OP_QK_NORM:
        if (lw->q_norm && lw->k_norm) {
            for (uint32_t b = 0; b < B; ++b) {
                float *qb = bc->Q + (size_t)b * H;
                float *kb = bc->K + (size_t)b * KV;
                for (uint32_t h = 0; h < spec->n_heads; ++h) {
                    deterministic_rmsnorm_row_f32(qb + (size_t)h * spec->head_dim, lw->q_norm,
                                                  qb + (size_t)h * spec->head_dim, spec->head_dim, m->rms_eps);
                }
                for (uint32_t h = 0; h < spec->n_kv_heads; ++h) {
                    deterministic_rmsnorm_row_f32(kb + (size_t)h * spec->head_dim, lw->k_norm,
                                                  kb + (size_t)h * spec->head_dim, spec->head_dim, m->rms_eps);
                }
            }
        }
        break;
    case KONT_GRAPH_OP_ROPE_SCATTER:
        for (uint32_t b = 0; b < B; ++b) {
            uint32_t pos = bc->positions[b];
            kont_seq_t *seq = bc->seqs[b];
            float *qb = bc->Q + (size_t)b * H;
            float *kb = bc->K + (size_t)b * KV;
            float *vb = bc->V + (size_t)b * KV;
            apply_rope_f32(qb, spec->n_heads, spec->head_dim, pos, m->rope_theta, vc->rope_neox);
            apply_rope_f32(kb, spec->n_kv_heads, spec->head_dim, pos, m->rope_theta, vc->rope_neox);
            int32_t dst_block = seq->block_ids[pos / spec->tokens_per_block];
            uint32_t blk_slot = pos % spec->tokens_per_block;
            if (vc->kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
                uint8_t *sp = slab_kv_slot_ptr_q8(m, seq->arena, dst_block, l, blk_slot);
                int8_t *k_qs = (int8_t *)sp;
                int8_t *v_qs = (int8_t *)(sp + (size_t)KV);
                uint16_t *k_sc = (uint16_t *)(sp + 2u * (size_t)KV);
                uint16_t *v_sc = (uint16_t *)(sp + 2u * (size_t)KV + 2u * (size_t)vc->kv_groups);
                cpu_quantize_vec_q8_0_kv(kb, k_qs, k_sc, KV);
                cpu_quantize_vec_q8_0_kv(vb, v_qs, v_sc, KV);
            } else if (vc->kv_dt == (uint32_t)KONT_DTYPE_F16) {
                uint16_t *kdst = slab_kv_ptr_f16(m, seq->arena, dst_block, l, blk_slot, 0);
                uint16_t *vdst = slab_kv_ptr_f16(m, seq->arena, dst_block, l, blk_slot, 1);
                for (uint32_t i = 0; i < KV; ++i) { kdst[i] = kont_pack_f16(kb[i]); vdst[i] = kont_pack_f16(vb[i]); }
            } else {
                memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 0), kb, (size_t)KV * sizeof(float));
                memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 1), vb, (size_t)KV * sizeof(float));
            }
        }
        if (!vc->compute_logits && is_last_layer) return KONT_PLAN_VM_LAYER_DONE;
        break;
    case KONT_GRAPH_OP_GQA_ATTN:
        if ((bc->active_dag.flags & KONT_DAG_CPU_GQA_PARALLEL) != 0u) {
            uint32_t max_len = 1u;
            uint64_t pos_sum = 0ULL;
            for (uint32_t b = 0u; b < B; ++b) {
                uint32_t len = bc->positions[b] + 1u;
                if (len > max_len) max_len = len;
                pos_sum += (uint64_t)len;
            }
            uint32_t n_workers = kont_cpu_pool_thread_count();
            if (!ensure_cpu_gqa_worker_att(bc, max_len, n_workers)) return KONT_PLAN_VM_ERR;
            cpu_gqa_task_arg_t garg = { m, bc, l };
            uint64_t gqa_ops = pos_sum * (uint64_t)spec->n_heads * (uint64_t)spec->head_dim * 2ULL;
            int use_par = kont_dag_cpu_gqa_parallel(&bc->active_dag, gqa_ops);
            kont_cpu_pool_parallel_for_tasks_ex(cpu_gqa_attend_parallel_worker, &garg,
                                                B * spec->n_heads, gqa_ops,
                                                (uint64_t)bc->active_dag.cpu_gqa_min_ops,
                                                use_par ? n_workers : 1u, use_par);
        } else {
            for (uint32_t b = 0u; b < B; ++b) {
                gqa_cow_attention_row(m, bc->seqs[b], l, bc->positions[b],
                                      bc->Q + (size_t)b * H, bc->att, bc->XB + (size_t)b * H);
            }
        }
        break;
    case KONT_GRAPH_OP_O_PROJ:
        cpu_linear_dispatch(m, bc->XB2, bc->XB, lw->wo, lw->wo_f16, lw->wo_q4, &lw->wt_o, B, H, H, vc->deterministic_gemm);
        break;
    case KONT_GRAPH_OP_RESIDUAL_RMS_FFN:
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_ffn,
                                          bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        break;
    case KONT_GRAPH_OP_SPARSE_MOE_FFN:
        if (lw->moe_router || lw->wt_moe_router.data) {
            if (!kont_cpu_moe_ffn_batch_ctx(bc, m, lw, bc->XB, bc->XB2, B)) return KONT_PLAN_VM_ERR;
        }
        break;
    case KONT_GRAPH_OP_DENSE_SWIGLU_FFN:
        cpu_linear_dispatch(m, bc->HB,  bc->XB, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, &lw->wt_gate, B, F, H, vc->deterministic_gemm);
        cpu_linear_dispatch(m, bc->HB2, bc->XB, lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   &lw->wt_up,   B, F, H, vc->deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * F; ++i) {
            float g = bc->HB[i];
            bc->HB[i] = (g / (1.0f + expf(-g))) * bc->HB2[i];
        }
        cpu_linear_dispatch(m, bc->XB2, bc->HB, lw->w_down, lw->w_down_f16, lw->w_down_q4, &lw->wt_down, B, H, F, vc->deterministic_gemm);
        break;
    case KONT_GRAPH_OP_RESIDUAL_ADD:
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
        break;
    default:
        break;
    }
    return KONT_PLAN_VM_CONT;
}

int32_t kont_cpu_batch_exec_ex(const kont_model_t *m, kont_batch_ctx_t *bc,
                                 int32_t deterministic_gemm, int32_t compute_logits) {
    if (!m || !bc || bc->cur_batch == 0) return 0;
    /* Unified Cross-Backend `ModelSpec` Graph IR execution driver.
     * Portable C11 SMP CPU executes the exact same canonical op schedule
     * derived from loaded tensor geometry as Metal GPU (`DistributedTreeRaceCancel.lean`). */
    kont_model_spec_t spec;
    if (!kont_model_spec_derive(m, &spec)) return 0;
    if (!kont_model_spec_apply_dag(&spec, &bc->active_dag)) return 0;
    bc->last_layer_op_count = spec.layer_op_count;
    bc->last_spec_topology_digest = spec.topology_digest_fnv64;
    if (spec.attn_kind == KONT_ATTN_MLA_LATENT ||
        spec.attn_kind == KONT_ATTN_MLA_SPARSE_DSA) {
        return kont_cpu_mla_moe_batch_exec(m, bc, deterministic_gemm, compute_logits);
    }
    if (spec.attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM) {
        return kont_cpu_hybrid_ssm_batch_exec(m, bc, deterministic_gemm, compute_logits);
    }
    kont_cpu_f16_lut_ensure();
    const kont_slice_plan_t sp = kont_resolve_slice_plan(bc, spec.n_layers);
    const int32_t eff_logits = sp.exit_logits ? compute_logits : 0;
    if (!kont_batch_ctx_ensure_cpu_scratch(bc, m, eff_logits != 0)) return 0;
    const uint32_t B  = bc->cur_batch;
    const uint32_t H  = spec.hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F  = spec.ffn_dim;
    const uint32_t V  = spec.vocab_size;
    const uint32_t kv_dt = (uint32_t)spec.kv_dtype;
    const uint32_t kv_groups = KV >> 5u;
    const uint32_t rope_neox = (spec.rope_kind == KONT_ROPE_NEOX) ? 1u : 0u;

    for (uint32_t b = 0; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        if (sp.entry_load_x) continue;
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

    cpu_gqa_vm_ctx_t vm_ctx = {
        m, bc, &spec, B, H, KV, F, kv_dt, kv_groups, rope_neox,
        deterministic_gemm, (eff_logits != 0 || sp.exit_save_x != 0) ? 1 : 0, 0
    };
    int32_t fb_ops[KONT_MODEL_SPEC_MAX_LAYER_OPS];
    for (uint32_t i = 0u; i < spec.layer_op_count && i < KONT_MODEL_SPEC_MAX_LAYER_OPS; ++i) {
        fb_ops[i] = (int32_t)spec.layer_ops[i];
    }
    kont_plan_vm_stats_t vm_stats;
    if (!kont_plan_vm_exec_range(bc->active_plan_bytecode, fb_ops, spec.layer_op_count,
                                 sp.ls, sp.le, spec.n_layers, deterministic_gemm ? 1u : 0u,
                                 cpu_gqa_vm_exec_op, &vm_ctx, &vm_stats)) {
        return 0;
    }
    bc->spec_op_dispatches += vm_stats.ops_dispatched;

    if (eff_logits == 2) {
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
    } else if (eff_logits) {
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
    return kont_cpu_batch_exec_ex(m, bc, deterministic_gemm, 1);
}


const char *kont_cpu_simd_device_name(void) {
    return kont_cpu_device_name();
}

int32_t kont_cpu_verify_simd_quant_parity_ex(kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    return kont_verify_cpu_simd_quant_parity(w_dtype, dim, batch_size);
}
