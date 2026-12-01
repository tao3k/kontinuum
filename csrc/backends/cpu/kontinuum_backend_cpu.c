/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable Multi-Threaded Linux / macOS CPU Execution Backend (`csrc/backends/cpu/`).
 *
 * Implements the full `kont_backend_ops_t` VTable in 100% portable C11 + POSIX
 * pthreads (ZERO Apple Metal, Accelerate, CUDA, or Ascend dependencies):
 *   - Supports all three weight formats: Q4_0 (split-SoA 4.5-bit), F16, and F32.
 *   - Exact NeoX & interleaved RoPE, QKV bias, FP16/FP32 Paged COW KV slabs
 *     (bit-layout identical to Metal for seamless two-tier DRAM offload/restore),
 *     and persistent pthread worker-pool row-parallel GEMM.
 *   - Fixed left-to-right reduction order -> strict 0-ULP batch invariance (`B=1 == B=N`).
 *   - Batch-invariant SplitMix64 masked sampler (`temperature`, `top_p`, `top_k`,
 *     `seed`, 152k `kont_bitset_t` / Byte-DFA masks) + exact FP32 log-probabilities.
 */

#include "kontinuum_device.h"
#include "kontinuum_internal.h"

#include <float.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define CPU_MAX_WORKERS 8u
#define CPU_TICKET_SLOTS 2

typedef struct {
    int      occupied;
    uint64_t epoch;
    int32_t  ran;
} cpu_ticket_slot_t;

typedef struct kont_cpu_ctx kont_cpu_ctx_t;

typedef struct {
    const void *W;          /* uint8_t* (Q4), uint16_t* (F16), or float* (F32) */
    const float *X;         /* [B, K] */
    float *Y;               /* [B, N] */
    uint32_t B;
    uint32_t N;
    uint32_t K;
    uint32_t dtype;         /* 0=F32, 1=F16, 2=Q4_0 */
} cpu_gemm_job_t;

typedef struct {
    kont_cpu_ctx_t *ctx;
    uint32_t        worker_id;
} cpu_worker_arg_t;

struct kont_cpu_ctx {
    const kont_model_t *model;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint64_t            epoch;
    cpu_ticket_slot_t   slots[CPU_TICKET_SLOTS];
    uint64_t            prefill_us;
    uint64_t            decode_us;

    /* Precomputed 65,536-entry IEEE-754 FP16 -> FP32 LUT (256 KB) */
    float               f16_lut[65536];

    /* Host-owned activation buffers for packed (F16/Q4_0) and F32 models */
    float              *X;
    float              *XB;
    float              *XB2;
    float              *Q;
    float              *K;
    float              *V;
    float              *HB;
    float              *HB2;
    float              *att;
    float              *logits;

    /* Persistent pthread worker pool for row-parallel GEMM */
    uint32_t            n_workers;
    pthread_t           workers[CPU_MAX_WORKERS];
    cpu_worker_arg_t    wargs[CPU_MAX_WORKERS];
    pthread_mutex_t     pool_mu;
    pthread_cond_t      pool_go_cv;
    pthread_cond_t      pool_done_cv;
    uint64_t            pool_gen;
    uint32_t            pool_remaining;
    int                 pool_stop;
    cpu_gemm_job_t      cur_job;
};

static uint64_t cpu_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)ts.tv_nsec / 1000ULL;
}

static void init_f16_lut(float *lut) {
    for (uint32_t i = 0; i < 65536u; ++i) {
        lut[i] = kont_f16_to_f32((uint16_t)i);
    }
}

/* -------------------------------------------------------------------------
 * Row-Parallel Deterministic GEMM (Q4_0 / F16 / F32)
 * ------------------------------------------------------------------------- */

static void cpu_gemm_rows(const kont_cpu_ctx_t *ctx, const cpu_gemm_job_t *job,
                          uint32_t r0, uint32_t r1) {
    const uint32_t B = job->B;
    const uint32_t N = job->N;
    const uint32_t K = job->K;
    const float *f16_lut = ctx->f16_lut;

    if (job->dtype == 2u) {
        const uint8_t *w_q4 = (const uint8_t *)job->W;
        const uint32_t nb = K >> 5;
        const size_t qs_off = kont_q4_qs_bytes(N, K);
        const uint32_t *qs_u32 = (const uint32_t *)w_q4;
        const uint16_t *scales = (const uint16_t *)(w_q4 + qs_off);

        for (uint32_t r = r0; r < r1; ++r) {
            const uint32_t *qs_row = qs_u32 + (size_t)r * nb * 4u;
            const uint16_t *sc_row = scales + (size_t)r * nb;
            for (uint32_t b = 0; b < B; ++b) {
                const float *x_row = job->X + (size_t)b * K;
                float acc = 0.0f;
                for (uint32_t blk = 0; blk < nb; ++blk) {
                    const float scale = f16_lut[sc_row[blk]];
                    const float *xp = x_row + (size_t)blk * 32u;
                    const uint32_t *q4 = qs_row + (size_t)blk * 4u;
                    float bsum = 0.0f;
                    for (uint32_t w = 0; w < 4u; ++w) {
                        uint32_t p = q4[w];
                        const float *xw = xp + (w << 3);
                        bsum += (float)((int)(p & 0xFu) - 8) * xw[0];
                        bsum += (float)((int)((p >> 4) & 0xFu) - 8) * xw[1];
                        bsum += (float)((int)((p >> 8) & 0xFu) - 8) * xw[2];
                        bsum += (float)((int)((p >> 12) & 0xFu) - 8) * xw[3];
                        bsum += (float)((int)((p >> 16) & 0xFu) - 8) * xw[4];
                        bsum += (float)((int)((p >> 20) & 0xFu) - 8) * xw[5];
                        bsum += (float)((int)((p >> 24) & 0xFu) - 8) * xw[6];
                        bsum += (float)((int)((p >> 28) & 0xFu) - 8) * xw[7];
                    }
                    acc += bsum * scale;
                }
                job->Y[(size_t)b * N + r] = acc;
            }
        }
    } else if (job->dtype == 1u) {
        const uint16_t *w_f16 = (const uint16_t *)job->W;
        for (uint32_t r = r0; r < r1; ++r) {
            const uint16_t *w_row = w_f16 + (size_t)r * K;
            for (uint32_t b = 0; b < B; ++b) {
                const float *x_row = job->X + (size_t)b * K;
                float acc = 0.0f;
                for (uint32_t k = 0; k < K; ++k) {
                    acc += f16_lut[w_row[k]] * x_row[k];
                }
                job->Y[(size_t)b * N + r] = acc;
            }
        }
    } else {
        const float *w_f32 = (const float *)job->W;
        for (uint32_t r = r0; r < r1; ++r) {
            const float *w_row = w_f32 + (size_t)r * K;
            for (uint32_t b = 0; b < B; ++b) {
                const float *x_row = job->X + (size_t)b * K;
                float acc = 0.0f;
                for (uint32_t k = 0; k < K; ++k) {
                    acc += w_row[k] * x_row[k];
                }
                job->Y[(size_t)b * N + r] = acc;
            }
        }
    }
}

static void *cpu_pool_worker(void *arg) {
    cpu_worker_arg_t *wa = (cpu_worker_arg_t *)arg;
    kont_cpu_ctx_t *ctx = wa->ctx;
    uint32_t wid = wa->worker_id;
    uint64_t seen_gen = 0ULL;

    pthread_mutex_lock(&ctx->pool_mu);
    for (;;) {
        while (!ctx->pool_stop && ctx->pool_gen == seen_gen) {
            pthread_cond_wait(&ctx->pool_go_cv, &ctx->pool_mu);
        }
        if (ctx->pool_stop) break;
        seen_gen = ctx->pool_gen;
        cpu_gemm_job_t job = ctx->cur_job;
        uint32_t nw = ctx->n_workers;
        pthread_mutex_unlock(&ctx->pool_mu);

        uint32_t chunk = (job.N + nw - 1u) / nw;
        uint32_t r0 = wid * chunk;
        uint32_t r1 = r0 + chunk;
        if (r1 > job.N) r1 = job.N;
        if (r0 < r1) {
            cpu_gemm_rows(ctx, &job, r0, r1);
        }

        pthread_mutex_lock(&ctx->pool_mu);
        ctx->pool_remaining--;
        if (ctx->pool_remaining == 0u) {
            pthread_cond_signal(&ctx->pool_done_cv);
        }
    }
    pthread_mutex_unlock(&ctx->pool_mu);
    return NULL;
}

static void cpu_dispatch_gemm(kont_cpu_ctx_t *ctx, float *Y, const float *X,
                              const void *W, uint32_t B, uint32_t N, uint32_t K,
                              uint32_t dtype) {
    cpu_gemm_job_t job = { W, X, Y, B, N, K, dtype };
    if (ctx->n_workers <= 1u || (size_t)N * B < 512u) {
        cpu_gemm_rows(ctx, &job, 0u, N);
        return;
    }
    pthread_mutex_lock(&ctx->pool_mu);
    ctx->cur_job = job;
    ctx->pool_remaining = ctx->n_workers;
    ctx->pool_gen++;
    pthread_cond_broadcast(&ctx->pool_go_cv);
    while (ctx->pool_remaining > 0u) {
        pthread_cond_wait(&ctx->pool_done_cv, &ctx->pool_mu);
    }
    pthread_mutex_unlock(&ctx->pool_mu);
}

/* -------------------------------------------------------------------------
 * Exact Transformer Operators (Embed, RMSNorm, RoPE, FP16/FP32 COW GQA)
 * ------------------------------------------------------------------------- */

static void cpu_embed_row(const kont_cpu_ctx_t *ctx, const kont_model_t *m,
                          int32_t tid, float *dst) {
    const uint32_t H = m->hidden_dim;
    const float *f16_lut = ctx->f16_lut;
    if (m->weight_dtype == 2u) {
        const uint32_t nb = H >> 5;
        const size_t qs_off = kont_q4_qs_bytes(m->vocab_size, H);
        const uint32_t *qs_row = (const uint32_t *)m->tok_embed_q4 + (size_t)tid * nb * 4u;
        const uint16_t *sc_row = (const uint16_t *)(m->tok_embed_q4 + qs_off) + (size_t)tid * nb;
        for (uint32_t blk = 0; blk < nb; ++blk) {
            float scale = f16_lut[sc_row[blk]];
            const uint32_t *q4 = qs_row + (size_t)blk * 4u;
            float *out = dst + (size_t)blk * 32u;
            for (uint32_t w = 0; w < 4u; ++w) {
                uint32_t p = q4[w];
                for (uint32_t j = 0; j < 8u; ++j) {
                    out[(w << 3) + j] = (float)((int)((p >> (j << 2)) & 0xFu) - 8) * scale;
                }
            }
        }
    } else if (m->weight_dtype == 1u) {
        const uint16_t *src = m->tok_embed_f16 + (size_t)tid * H;
        for (uint32_t i = 0; i < H; ++i) dst[i] = f16_lut[src[i]];
    } else {
        memcpy(dst, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
    }
}

static void cpu_rmsnorm(const float *x, const float *w, float *out, uint32_t H, float eps) {
    float ss = 0.0f;
    for (uint32_t i = 0; i < H; ++i) ss += x[i] * x[i];
    float inv = 1.0f / sqrtf(ss / (float)H + eps);
    for (uint32_t i = 0; i < H; ++i) out[i] = x[i] * inv * w[i];
}

static void cpu_rope_and_scatter(const kont_model_t *m, const kont_layer_weights_t *lw,
                                 kont_seq_t *seq, uint32_t layer, uint32_t pos,
                                 float *q, float *k, const float *v) {
    const uint32_t hd = m->head_dim;
    const uint32_t half_hd = hd >> 1;
    const uint32_t has_bias = m->has_qkv_bias;
    const uint32_t neox = m->rope_neox;
    const float theta = m->rope_theta;

    for (uint32_t h = 0; h < m->n_heads; ++h) {
        float *qh = q + (size_t)h * hd;
        const float *bq = (has_bias && lw->bq) ? (lw->bq + (size_t)h * hd) : NULL;
        for (uint32_t i = 0; i < half_hd; ++i) {
            uint32_t d0 = neox ? i : (i << 1);
            uint32_t d1 = neox ? (i + half_hd) : (d0 + 1u);
            float freq = 1.0f / powf(theta, (float)(i << 1) / (float)hd);
            float angle = (float)pos * freq;
            float c = cosf(angle), s = sinf(angle);
            float v0 = qh[d0] + (bq ? bq[d0] : 0.0f);
            float v1 = qh[d1] + (bq ? bq[d1] : 0.0f);
            qh[d0] = v0 * c - v1 * s;
            qh[d1] = v0 * s + v1 * c;
        }
    }

    int32_t bid = seq->block_ids[pos / m->tokens_per_block];
    uint32_t slot = pos % m->tokens_per_block;
    const size_t per_layer = (size_t)m->tokens_per_block * 2u * (size_t)m->kv_dim;
    const size_t per_slot = 2u * (size_t)m->kv_dim;
    const size_t elem_off = (size_t)layer * per_layer + (size_t)slot * per_slot;
    uint8_t *blk_base = seq->arena->slab_mem + (size_t)bid * (size_t)seq->arena->bytes_per_block;

    for (uint32_t kvh = 0; kvh < m->n_kv_heads; ++kvh) {
        float *kh = k + (size_t)kvh * hd;
        const float *vh = v + (size_t)kvh * hd;
        const float *bk = (has_bias && lw->bk) ? (lw->bk + (size_t)kvh * hd) : NULL;
        const float *bv = (has_bias && lw->bv) ? (lw->bv + (size_t)kvh * hd) : NULL;
        for (uint32_t i = 0; i < half_hd; ++i) {
            uint32_t d0 = neox ? i : (i << 1);
            uint32_t d1 = neox ? (i + half_hd) : (d0 + 1u);
            float freq = 1.0f / powf(theta, (float)(i << 1) / (float)hd);
            float angle = (float)pos * freq;
            float c = cosf(angle), s = sinf(angle);
            float k0 = kh[d0] + (bk ? bk[d0] : 0.0f);
            float k1 = kh[d1] + (bk ? bk[d1] : 0.0f);
            float rk0 = k0 * c - k1 * s;
            float rk1 = k0 * s + k1 * c;
            kh[d0] = rk0;
            kh[d1] = rk1;
            float vv0 = vh[d0] + (bv ? bv[d0] : 0.0f);
            float vv1 = vh[d1] + (bv ? bv[d1] : 0.0f);

            size_t k_idx = elem_off + (size_t)kvh * hd;
            size_t v_idx = elem_off + (size_t)m->kv_dim + (size_t)kvh * hd;
            if (m->weight_dtype != 0u) {
                uint16_t *s16 = (uint16_t *)blk_base;
                s16[k_idx + d0] = kont_pack_f16(rk0);
                s16[k_idx + d1] = kont_pack_f16(rk1);
                s16[v_idx + d0] = kont_pack_f16(vv0);
                s16[v_idx + d1] = kont_pack_f16(vv1);
            } else {
                float *sf = (float *)blk_base;
                sf[k_idx + d0] = rk0;
                sf[k_idx + d1] = rk1;
                sf[v_idx + d0] = vv0;
                sf[v_idx + d1] = vv1;
            }
        }
    }
}

static void cpu_gqa_attention(const kont_cpu_ctx_t *ctx, const kont_model_t *m,
                              const kont_seq_t *seq, uint32_t layer, uint32_t pos,
                              const float *q_row, float *att, float *out_row) {
    const uint32_t hd = m->head_dim;
    const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
    const float inv_sqrt_hd = 1.0f / sqrtf((float)hd);
    const size_t per_layer = (size_t)m->tokens_per_block * 2u * (size_t)m->kv_dim;
    const size_t per_slot = 2u * (size_t)m->kv_dim;
    const float *f16_lut = ctx->f16_lut;
    const uint32_t use_f16 = (m->weight_dtype != 0u);

    memset(out_row, 0, (size_t)m->hidden_dim * sizeof(float));
    for (uint32_t h = 0; h < m->n_heads; ++h) {
        const float *qh = q_row + (size_t)h * hd;
        const uint32_t kvh = h / kv_mul;
        float max_s = -FLT_MAX;

        for (uint32_t t = 0; t <= pos; ++t) {
            int32_t bid = seq->block_ids[t / m->tokens_per_block];
            uint32_t slot = t % m->tokens_per_block;
            const uint8_t *blk = seq->arena->slab_mem + (size_t)bid * (size_t)seq->arena->bytes_per_block;
            size_t k_off = (size_t)layer * per_layer + (size_t)slot * per_slot + (size_t)kvh * hd;
            float dot = 0.0f;
            if (use_f16) {
                const uint16_t *kt = (const uint16_t *)blk + k_off;
                for (uint32_t d = 0; d < hd; ++d) dot += qh[d] * f16_lut[kt[d]];
            } else {
                const float *kt = (const float *)blk + k_off;
                for (uint32_t d = 0; d < hd; ++d) dot += qh[d] * kt[d];
            }
            float sc = dot * inv_sqrt_hd;
            att[t] = sc;
            if (sc > max_s) max_s = sc;
        }
        float sum_e = 0.0f;
        for (uint32_t t = 0; t <= pos; ++t) {
            float e = expf(att[t] - max_s);
            att[t] = e;
            sum_e += e;
        }
        float inv_sum = 1.0f / sum_e;
        float *oh = out_row + (size_t)h * hd;
        for (uint32_t t = 0; t <= pos; ++t) {
            float p = att[t] * inv_sum;
            int32_t bid = seq->block_ids[t / m->tokens_per_block];
            uint32_t slot = t % m->tokens_per_block;
            const uint8_t *blk = seq->arena->slab_mem + (size_t)bid * (size_t)seq->arena->bytes_per_block;
            size_t v_off = (size_t)layer * per_layer + (size_t)slot * per_slot
                         + (size_t)m->kv_dim + (size_t)kvh * hd;
            if (use_f16) {
                const uint16_t *vt = (const uint16_t *)blk + v_off;
                for (uint32_t d = 0; d < hd; ++d) oh[d] += p * f16_lut[vt[d]];
            } else {
                const float *vt = (const float *)blk + v_off;
                for (uint32_t d = 0; d < hd; ++d) oh[d] += p * vt[d];
            }
        }
    }
}

/* -------------------------------------------------------------------------
 * Batch-Invariant SplitMix64 Masked Sampler & Exact FP32 Logprobs
 * ------------------------------------------------------------------------- */

static inline int cpu_tok_allowed(uint32_t v, const kont_bitset_t *bs) {
    if (!bs) return 1;
    return ((bs->words[v >> 6] >> (v & 63u)) & 1ULL) != 0ULL;
}

static inline float cpu_splitmix64_u01(uint64_t seed, uint32_t pos) {
    uint64_t z = seed ^ ((uint64_t)pos * 0x9E3779B97F4A7C15ULL) ^ 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    z = z ^ (z >> 31);
    return (float)((z >> 40) & 0xFFFFFFULL) * (1.0f / 16777216.0f);
}

static void cpu_bitset_sample(const float *logits, uint32_t V, const kont_bitset_t *bs,
                              float temp, float top_p, uint32_t top_k, uint64_t seed,
                              uint32_t pos, int32_t *out_tok, float *out_lp) {
    float max_l = -FLT_MAX;
    int32_t best_tok = 0;
    for (uint32_t v = 0; v < V; ++v) {
        if (!cpu_tok_allowed(v, bs)) continue;
        float val = logits[v];
        if (val > max_l) {
            max_l = val;
            best_tok = (int32_t)v;
        }
    }
    double sum_exp_unscaled = 0.0;
    for (uint32_t v = 0; v < V; ++v) {
        if (!cpu_tok_allowed(v, bs)) continue;
        sum_exp_unscaled += exp((double)(logits[v] - max_l));
    }
    double log_z = log(sum_exp_unscaled > 0.0 ? sum_exp_unscaled : 1.0);

    int32_t chosen = best_tok;
    if (temp > 0.0f) {
        float inv_t = 1.0f / temp;
        float cutoff = -FLT_MAX;
        /* Optional Top-K cutoff via exact selection over top_k candidates (capped at 512). */
        if (top_k > 0u && top_k < V) {
            uint32_t k = (top_k > 512u) ? 512u : top_k;
            float top_vals[512];
            uint32_t cnt = 0u;
            for (uint32_t v = 0; v < V; ++v) {
                if (!cpu_tok_allowed(v, bs)) continue;
                float lv = logits[v];
                if (cnt < k) {
                    top_vals[cnt++] = lv;
                } else {
                    uint32_t min_i = 0u;
                    for (uint32_t j = 1u; j < k; ++j) {
                        if (top_vals[j] < top_vals[min_i]) min_i = j;
                    }
                    if (lv > top_vals[min_i]) top_vals[min_i] = lv;
                }
            }
            if (cnt > 0u) {
                float min_v = top_vals[0];
                for (uint32_t j = 1u; j < cnt; ++j) {
                    if (top_vals[j] < min_v) min_v = top_vals[j];
                }
                cutoff = min_v;
            }
        }
        /* Compute scaled partition sum & optional nucleus Top-P threshold. */
        double sum_p = 0.0;
        for (uint32_t v = 0; v < V; ++v) {
            if (!cpu_tok_allowed(v, bs) || logits[v] < cutoff) continue;
            sum_p += exp((double)((logits[v] - max_l) * inv_t));
        }
        double target = (double)cpu_splitmix64_u01(seed, pos) * sum_p * (double)(top_p > 0.0f && top_p < 1.0f ? top_p : 1.0f);
        double cdf = 0.0;
        for (uint32_t v = 0; v < V; ++v) {
            if (!cpu_tok_allowed(v, bs) || logits[v] < cutoff) continue;
            cdf += exp((double)((logits[v] - max_l) * inv_t));
            if (cdf >= target) {
                chosen = (int32_t)v;
                break;
            }
        }
    }
    *out_tok = chosen;
    *out_lp = (float)((double)(logits[chosen] - max_l) - log_z);
}

/* -------------------------------------------------------------------------
 * Full Batch Forward Pass & `kont_backend_ops_t` VTable Implementation
 * ------------------------------------------------------------------------- */

static int32_t cpu_exec_batch(kont_cpu_ctx_t *ctx, kont_batch_ctx_t *bc, int32_t compute_logits) {
    const kont_model_t *m = ctx->model;
    const uint32_t B = bc->cur_batch;
    if (B == 0u || B > ctx->max_batch) return 0;

    const uint32_t H = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F = m->ffn_dim;
    const uint32_t V = m->vocab_size;
    const uint32_t dt = m->weight_dtype;

    for (uint32_t b = 0; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        cpu_embed_row(ctx, m, tid, ctx->X + (size_t)b * H);
    }

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const void *wq = (dt == 2u) ? (const void *)lw->wq_q4 : (dt == 1u ? (const void *)lw->wq_f16 : (const void *)lw->wq);
        const void *wk = (dt == 2u) ? (const void *)lw->wk_q4 : (dt == 1u ? (const void *)lw->wk_f16 : (const void *)lw->wk);
        const void *wv = (dt == 2u) ? (const void *)lw->wv_q4 : (dt == 1u ? (const void *)lw->wv_f16 : (const void *)lw->wv);
        const void *wo = (dt == 2u) ? (const void *)lw->wo_q4 : (dt == 1u ? (const void *)lw->wo_f16 : (const void *)lw->wo);
        const void *wg = (dt == 2u) ? (const void *)lw->w_gate_q4 : (dt == 1u ? (const void *)lw->w_gate_f16 : (const void *)lw->w_gate);
        const void *wu = (dt == 2u) ? (const void *)lw->w_up_q4   : (dt == 1u ? (const void *)lw->w_up_f16   : (const void *)lw->w_up);
        const void *wd = (dt == 2u) ? (const void *)lw->w_down_q4 : (dt == 1u ? (const void *)lw->w_down_f16 : (const void *)lw->w_down);

        for (uint32_t b = 0; b < B; ++b) {
            cpu_rmsnorm(ctx->X + (size_t)b * H, lw->rms_att, ctx->XB + (size_t)b * H, H, m->rms_eps);
        }
        cpu_dispatch_gemm(ctx, ctx->Q, ctx->XB, wq, B, H,  H, dt);
        cpu_dispatch_gemm(ctx, ctx->K, ctx->XB, wk, B, KV, H, dt);
        cpu_dispatch_gemm(ctx, ctx->V, ctx->XB, wv, B, KV, H, dt);

        /* Pass 1: RoPE + KV scatter for all rows in the wave first so causal
         * multi-token prefill waves can safely pack interleaved sequences. */
        for (uint32_t b = 0; b < B; ++b) {
            cpu_rope_and_scatter(m, lw, bc->seqs[b], l, bc->positions[b],
                                 ctx->Q + (size_t)b * H,
                                 ctx->K + (size_t)b * KV,
                                 ctx->V + (size_t)b * KV);
        }
        /* Pass 2: Causal Paged COW GQA attention over 0..pos. */
        for (uint32_t b = 0; b < B; ++b) {
            cpu_gqa_attention(ctx, m, bc->seqs[b], l, bc->positions[b],
                              ctx->Q + (size_t)b * H, ctx->att,
                              ctx->XB + (size_t)b * H);
        }

        cpu_dispatch_gemm(ctx, ctx->XB2, ctx->XB, wo, B, H, H, dt);
        for (size_t i = 0; i < (size_t)B * H; ++i) ctx->X[i] += ctx->XB2[i];

        for (uint32_t b = 0; b < B; ++b) {
            cpu_rmsnorm(ctx->X + (size_t)b * H, lw->rms_ffn, ctx->XB + (size_t)b * H, H, m->rms_eps);
        }
        cpu_dispatch_gemm(ctx, ctx->HB,  ctx->XB, wg, B, F, H, dt);
        cpu_dispatch_gemm(ctx, ctx->HB2, ctx->XB, wu, B, F, H, dt);
        for (size_t i = 0; i < (size_t)B * F; ++i) {
            float g = ctx->HB[i];
            ctx->HB[i] = (g / (1.0f + expf(-g))) * ctx->HB2[i];
        }
        cpu_dispatch_gemm(ctx, ctx->XB, ctx->HB, wd, B, H, F, dt);
        for (size_t i = 0; i < (size_t)B * H; ++i) ctx->X[i] += ctx->XB[i];
    }

    if (compute_logits) {
        const void *lm = (dt == 2u) ? (const void *)m->lm_head_q4
                       : (dt == 1u ? (const void *)m->lm_head_f16 : (const void *)m->lm_head);
        for (uint32_t b = 0; b < B; ++b) {
            cpu_rmsnorm(ctx->X + (size_t)b * H, m->rms_final, ctx->XB + (size_t)b * H, H, m->rms_eps);
        }
        cpu_dispatch_gemm(ctx, ctx->logits, ctx->XB, lm, B, V, H, dt);
        for (uint32_t b = 0; b < B; ++b) {
            cpu_bitset_sample(ctx->logits + (size_t)b * V, V, bc->masks[b],
                              bc->temperatures[b], bc->top_ps[b], bc->top_ks[b],
                              bc->seeds[b], bc->positions[b],
                              &bc->out_tokens[b], &bc->out_logprobs[b]);
        }
    }
    return (int32_t)B;
}

static int32_t cpu_available(void) { return 1; }

static const char *cpu_device_name(void) {
#if defined(__linux__)
    return "Linux Portable CPU (C11 Q4_0/F16/F32)";
#elif defined(__APPLE__)
    return "macOS Portable CPU (C11 Q4_0/F16/F32)";
#else
    return "Portable CPU (C11 Q4_0/F16/F32)";
#endif
}

static void cpu_ctx_destroy(void *impl) {
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    if (!ctx) return;
    if (ctx->n_workers > 1u) {
        pthread_mutex_lock(&ctx->pool_mu);
        ctx->pool_stop = 1;
        pthread_cond_broadcast(&ctx->pool_go_cv);
        pthread_mutex_unlock(&ctx->pool_mu);
        for (uint32_t i = 0; i < ctx->n_workers; ++i) {
            pthread_join(ctx->workers[i], NULL);
        }
        pthread_mutex_destroy(&ctx->pool_mu);
        pthread_cond_destroy(&ctx->pool_go_cv);
        pthread_cond_destroy(&ctx->pool_done_cv);
    }
    free(ctx->X); free(ctx->XB); free(ctx->XB2);
    free(ctx->Q); free(ctx->K);  free(ctx->V);
    free(ctx->HB); free(ctx->HB2);
    free(ctx->att); free(ctx->logits);
    free(ctx);
}

static void *cpu_ctx_create(const kont_model_t *model, kont_arena_t *arena,
                            uint32_t max_batch, uint32_t max_seq_len) {
    if (!model || !arena || max_batch == 0u || max_seq_len == 0u) return NULL;
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)calloc(1, sizeof(kont_cpu_ctx_t));
    if (!ctx) return NULL;
    ctx->model = model;
    ctx->arena = arena;
    ctx->max_batch = max_batch;
    ctx->max_seq_len = max_seq_len;
    init_f16_lut(ctx->f16_lut);

    ctx->X      = kont_alloc_aligned_f32((size_t)max_batch * model->hidden_dim);
    ctx->XB     = kont_alloc_aligned_f32((size_t)max_batch * model->hidden_dim);
    ctx->XB2    = kont_alloc_aligned_f32((size_t)max_batch * model->hidden_dim);
    ctx->Q      = kont_alloc_aligned_f32((size_t)max_batch * model->hidden_dim);
    ctx->K      = kont_alloc_aligned_f32((size_t)max_batch * model->kv_dim);
    ctx->V      = kont_alloc_aligned_f32((size_t)max_batch * model->kv_dim);
    ctx->HB     = kont_alloc_aligned_f32((size_t)max_batch * model->ffn_dim);
    ctx->HB2    = kont_alloc_aligned_f32((size_t)max_batch * model->ffn_dim);
    ctx->att    = kont_alloc_aligned_f32(max_seq_len);
    ctx->logits = kont_alloc_aligned_f32((size_t)max_batch * model->vocab_size);
    if (!ctx->X || !ctx->XB || !ctx->XB2 || !ctx->Q || !ctx->K || !ctx->V ||
        !ctx->HB || !ctx->HB2 || !ctx->att || !ctx->logits) {
        cpu_ctx_destroy(ctx);
        return NULL;
    }

    uint32_t pcores = kont_hw_pcore_count();
    uint32_t nw = (pcores > CPU_MAX_WORKERS) ? CPU_MAX_WORKERS : (pcores > 0u ? pcores : 1u);
    ctx->n_workers = nw;
    if (nw > 1u) {
        pthread_mutex_init(&ctx->pool_mu, NULL);
        pthread_cond_init(&ctx->pool_go_cv, NULL);
        pthread_cond_init(&ctx->pool_done_cv, NULL);
        for (uint32_t i = 0; i < nw; ++i) {
            ctx->wargs[i].ctx = ctx;
            ctx->wargs[i].worker_id = i;
            pthread_create(&ctx->workers[i], NULL, cpu_pool_worker, &ctx->wargs[i]);
        }
    }
    return ctx;
}

static int32_t cpu_zero_copy_arena(const void *impl) { return impl ? 1 : 0; }

static kont_exec_ticket_t cpu_submit_ticket(void *impl, kont_batch_ctx_t *bctx,
                                            int32_t deterministic_gemm,
                                            int32_t compute_logits) {
    (void)deterministic_gemm;
    kont_exec_ticket_t bad = { 0ULL, -1, 0ULL };
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    if (!ctx || !bctx) return bad;
    int32_t slot = -1;
    for (int32_t s = 0; s < CPU_TICKET_SLOTS; ++s) {
        if (!ctx->slots[s].occupied) { slot = s; break; }
    }
    if (slot < 0) return bad;
    uint64_t t0 = cpu_now_us();
    int32_t ran = cpu_exec_batch(ctx, bctx, compute_logits);
    uint64_t dt = cpu_now_us() - t0;
    if (compute_logits) ctx->decode_us += dt;
    else                ctx->prefill_us += dt;
    uint64_t ep = ++ctx->epoch;
    ctx->slots[slot].occupied = 1;
    ctx->slots[slot].epoch = ep;
    ctx->slots[slot].ran = ran;
    kont_exec_ticket_t tk = { 1ULL, slot, ep };
    return tk;
}

static kont_ticket_status_t cpu_ticket_status(void *impl, kont_exec_ticket_t ticket) {
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    if (!ctx || ticket.slot_id < 0 || ticket.slot_id >= CPU_TICKET_SLOTS) {
        return KONT_TICKET_UNKNOWN;
    }
    const cpu_ticket_slot_t *sl = &ctx->slots[ticket.slot_id];
    if (!sl->occupied || sl->epoch != ticket.submit_epoch) return KONT_TICKET_UNKNOWN;
    return KONT_TICKET_COMPLETE;
}

static int32_t cpu_await_ticket(void *impl, kont_exec_ticket_t ticket, kont_batch_ctx_t *bctx) {
    (void)bctx;
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    if (!ctx || ticket.slot_id < 0 || ticket.slot_id >= CPU_TICKET_SLOTS) return 0;
    cpu_ticket_slot_t *sl = &ctx->slots[ticket.slot_id];
    if (!sl->occupied || sl->epoch != ticket.submit_epoch) return 0;
    int32_t ran = sl->ran;
    sl->occupied = 0;
    return ran;
}

static int32_t cpu_inflight_slots(void *impl) {
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    if (!ctx) return 0;
    int32_t n = 0;
    for (int32_t s = 0; s < CPU_TICKET_SLOTS; ++s) {
        if (ctx->slots[s].occupied) n++;
    }
    return n;
}

static uint64_t cpu_prefill_us(void *impl) {
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    return ctx ? ctx->prefill_us : 0ULL;
}

static uint64_t cpu_decode_us(void *impl) {
    kont_cpu_ctx_t *ctx = (kont_cpu_ctx_t *)impl;
    return ctx ? ctx->decode_us : 0ULL;
}

static const kont_backend_ops_t k_cpu_ops = {
    .id              = KONT_DEV_CPU,
    .name            = "cpu",
    .available       = cpu_available,
    .device_name     = cpu_device_name,
    .ctx_create      = cpu_ctx_create,
    .ctx_destroy     = cpu_ctx_destroy,
    .zero_copy_arena = cpu_zero_copy_arena,
    .submit_ticket   = cpu_submit_ticket,
    .ticket_status   = cpu_ticket_status,
    .await_ticket    = cpu_await_ticket,
    .inflight_slots  = cpu_inflight_slots,
    .prefill_us      = cpu_prefill_us,
    .decode_us       = cpu_decode_us,
    .set_wake_fd     = NULL
};

const kont_backend_ops_t *kont_backend_cpu_ops(void) {
    return &k_cpu_ops;
}
