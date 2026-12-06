/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Hybrid SSM CPU Parallel Worker Kernels (`hybrid_ssm_cpu_workers.h`):
 *   Extracted from `csrc/core/hybrid_ssm_cpu.c` for strict < 600-line
 *   modularity. Implements bit-exact (NEON == AVX2 == Scalar, 1T == 8T):
 *     1. Disjoint channel-tile causal depthwise Conv1d + SiLU (`ssm_conv_worker`)
 *     2. Column-tiled SIMD FMA Gated DeltaNet recurrence (`ssm_deltanet_worker`)
 *     3. Disjoint `(batch_row, q_head)` Hybrid GQA attention (`ssm_gqa_attend_worker`)
 */

#ifndef KONTINUUM_HYBRID_SSM_CPU_WORKERS_H
#define KONTINUUM_HYBRID_SSM_CPU_WORKERS_H

#include "kont_gemm_4b4r_neon.h"

/* =========================================================================
 * Phase 1: Parallel Causal Depthwise Conv1d + SiLU (Disjoint Channel Tiles)
 * ========================================================================= */

typedef struct {
    const kont_model_t                 *m;
    const kont_layer_weights_t         *lw;
    const kont_batch_ctx_t             *bc;
    struct kont_hybrid_ssm_cpu_scratch *sc;
    uint32_t                            layer;
    uint32_t                            n_chains;
    uint32_t                            n_ch_tiles;
    float                              *ring_layer_base;
    size_t                              ring_row_stride_f32;
    uint32_t                            ring_capture;
} ssm_conv_task_ctx_t;

static inline int32_t cpu_ssm_ring_target_slot(uint32_t rc, uint32_t n_chains, uint32_t g,
                                               uint32_t idx, uint32_t c_start, uint32_t c_end,
                                               uint32_t b, const uint32_t *chain_offsets) {
    uint32_t mode = rc & 0xFFu;
    if (mode == 0u || (mode == 2u && (idx + 1u >= c_end))) return -1;
    uint32_t stride = rc >> 8u;
    if (stride <= 1u) return (int32_t)b;
    uint32_t step = idx - c_start;
    if ((step % stride) != 0u) return -1;
    return (int32_t)(chain_offsets[n_chains + 1u + g] + (step / stride));
}

static inline float *cpu_ssm_slot_ptr(const kont_model_t *m, const kont_seq_t *seq,
                                      uint32_t pos, int is_src, uint32_t layer) {
    if (m->ssm_decoupled_pool && seq->arena && seq->arena->ssm_pool && m->ssm_slot_offsets) {
        int32_t sid = seq->ssm_slot_id;
        return (float *)(seq->arena->ssm_pool->slab_mem +
                         (size_t)sid * (size_t)seq->arena->ssm_pool->bytes_per_block +
                         m->ssm_slot_offsets[layer]);
    }
    const uint32_t tpb = m->tokens_per_block;
    uint32_t blk_idx = is_src
        ? (((pos % tpb) == 0u) ? ((pos / tpb) - 1u) : (pos / tpb))
        : (pos / tpb);
    int32_t bid = seq->block_ids[blk_idx];
    return (float *)hybrid_layer_slab_ptr(m, seq->arena, bid, layer);
}

static void load_conv_slice(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                            uint32_t pos, uint32_t c0, uint32_t len, uint32_t hist_taps,
                            float *dst) {
    const size_t n = (size_t)len * hist_taps;
    if (n == 0u) return;
    if (pos == 0u) {
        memset(dst, 0, n * sizeof(float));
        return;
    }
    const float *src = cpu_ssm_slot_ptr(m, seq, pos, 1, layer);
    memcpy(dst, src + (size_t)c0 * hist_taps, n * sizeof(float));
}

static void store_conv_slice(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                             uint32_t pos, uint32_t c0, uint32_t len, uint32_t hist_taps,
                             const float *src) {
    const size_t n = (size_t)len * hist_taps;
    if (n == 0u) return;
    float *dst = cpu_ssm_slot_ptr(m, seq, pos, 0, layer);
    memcpy(dst + (size_t)c0 * hist_taps, src, n * sizeof(float));
}

static void ssm_conv_worker(void *raw, uint32_t worker_id, uint32_t t_lo, uint32_t t_hi) {
    const ssm_conv_task_ctx_t *ctx = (const ssm_conv_task_ctx_t *)raw;
    const kont_model_t *m = ctx->m;
    const kont_layer_weights_t *lw = ctx->lw;
    const kont_batch_ctx_t *bc = ctx->bc;
    struct kont_hybrid_ssm_cpu_scratch *sc = ctx->sc;

    const uint32_t d_c       = m->ssm_conv_kernel;
    const uint32_t hist_taps = (d_c > 0u) ? (d_c - 1u) : 0u;
    const uint32_t D_qkv     = 2u * kont_model_ssm_n_k_heads(m) * m->ssm_head_k_dim + m->ssm_n_heads * m->ssm_head_v_dim;
    const uint32_t tpb       = m->tokens_per_block;
    float *local_conv = sc->worker_conv + (size_t)worker_id * sc->worker_conv_stride;

    for (uint32_t tid = t_lo; tid < t_hi; ++tid) {
        uint32_t g    = tid / ctx->n_ch_tiles;
        uint32_t tile = tid % ctx->n_ch_tiles;
        uint32_t c0   = tile * KONT_SSM_CONV_TILE_W;
        uint32_t c1   = c0 + KONT_SSM_CONV_TILE_W;
        if (c1 > D_qkv) c1 = D_qkv;
        uint32_t len  = c1 - c0;

        uint32_t c_start = sc->chain_offsets[g];
        uint32_t c_end   = sc->chain_offsets[g + 1u];
        if (c_start >= c_end) continue;
        const kont_seq_t *seq = bc->seqs[sc->chain_rows[c_start]];
        uint32_t prev_pos = 0u;

        for (uint32_t idx = c_start; idx < c_end; ++idx) {
            uint32_t b   = sc->chain_rows[idx];
            uint32_t pos = bc->positions[b];

            if (idx == c_start) {
                load_conv_slice(m, seq, ctx->layer, pos, c0, len, hist_taps, local_conv);
            } else if (pos != prev_pos + 1u) {
                store_conv_slice(m, seq, ctx->layer, prev_pos, c0, len, hist_taps, local_conv);
                load_conv_slice(m, seq, ctx->layer, pos, c0, len, hist_taps, local_conv);
            }

            const float *qkv_in  = sc->qkv_all     + (size_t)b * D_qkv;
            float       *qkv_act = sc->qkv_act_all + (size_t)b * D_qkv;
            for (uint32_t c = c0; c < c1; ++c) {
                const float *cw   = lw->ssm_conv_w + (size_t)c * d_c;
                float       *ring = local_conv + (size_t)(c - c0) * hist_taps;
                float acc = 0.0f;
                for (uint32_t tap = 0u; tap < hist_taps; ++tap) {
                    acc = fmaf(ring[tap], cw[tap], acc);
                }
                acc = fmaf(qkv_in[c], cw[hist_taps], acc);
                for (uint32_t tap = 0u; tap + 1u < hist_taps; ++tap) {
                    ring[tap] = ring[tap + 1u];
                }
                if (hist_taps > 0u) ring[hist_taps - 1u] = qkv_in[c];
                qkv_act[c] = ssm_det_silu_f32(acc);
            }

            if (ctx->ring_layer_base && hist_taps > 0u) {
                int32_t rslot = cpu_ssm_ring_target_slot(ctx->ring_capture, ctx->n_chains, g,
                                                         idx, c_start, c_end, b, sc->chain_offsets);
                if (rslot >= 0) {
                    float *rdst = ctx->ring_layer_base + (size_t)rslot * ctx->ring_row_stride_f32 +
                                  (size_t)c0 * hist_taps;
                    memcpy(rdst, local_conv, (size_t)len * hist_taps * sizeof(float));
                }
            }
            if (!bc->ephemeral_ro_ssm && (((pos % tpb) == (tpb - 1u)) || (idx + 1u == c_end))) {
                store_conv_slice(m, seq, ctx->layer, pos, c0, len, hist_taps, local_conv);
            }
            prev_pos = pos;
        }
    }
}

/* =========================================================================
 * Phase 2: Column-Tiled SIMD FMA Gated DeltaNet `(chain, head)` Worker
 * Bit-exact invariant: NEON == AVX2 == Scalar (`memcmp == 0`)
 * ========================================================================= */

static inline void deltanet_head_step_col_tiled(float *Sh,
                                                const float *qh_norm,
                                                const float *kh_norm,
                                                const float *v_src,
                                                float *raw_o,
                                                uint32_t d_k,
                                                uint32_t d_v,
                                                float alpha,
                                                float beta,
                                                int force_scalar) {
    uint32_t j = 0u;
#if !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
    if (!force_scalar) {
        const __m256 v_alpha = _mm256_set1_ps(alpha);
        const __m256 v_beta  = _mm256_set1_ps(beta);
        for (; j + 8u <= d_v; j += 8u) {
            __m256 v_pred = _mm256_setzero_ps();
            for (uint32_t i = 0u; i < d_k; ++i) {
                float *srow = Sh + (size_t)i * d_v + j;
                __m256 s_dec = _mm256_mul_ps(v_alpha, _mm256_loadu_ps(srow));
                _mm256_storeu_ps(srow, s_dec);
                v_pred = _mm256_fmadd_ps(s_dec, _mm256_set1_ps(kh_norm[i]), v_pred);
            }
            __m256 v_delta = _mm256_mul_ps(v_beta, _mm256_sub_ps(_mm256_loadu_ps(v_src + j), v_pred));
            __m256 v_ro = _mm256_setzero_ps();
            for (uint32_t i = 0u; i < d_k; ++i) {
                float *srow = Sh + (size_t)i * d_v + j;
                __m256 s_new = _mm256_fmadd_ps(_mm256_set1_ps(kh_norm[i]), v_delta, _mm256_loadu_ps(srow));
                _mm256_storeu_ps(srow, s_new);
                v_ro = _mm256_fmadd_ps(s_new, _mm256_set1_ps(qh_norm[i]), v_ro);
            }
            _mm256_storeu_ps(raw_o + j, v_ro);
        }
    }
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__ARM_NEON)
    if (!force_scalar) {
        j = kont_deltanet_head_step_col16_neon(Sh, qh_norm, kh_norm, v_src, raw_o,
                                               d_k, d_v, alpha, beta);
        const float32x4_t v_alpha = vdupq_n_f32(alpha);
        const float32x4_t v_beta  = vdupq_n_f32(beta);
        for (; j + 4u <= d_v; j += 4u) {
            float32x4_t v_pred = vdupq_n_f32(0.0f);
            for (uint32_t i = 0u; i < d_k; ++i) {
                float *srow = Sh + (size_t)i * d_v + j;
                float32x4_t s_dec = vmulq_f32(v_alpha, vld1q_f32(srow));
                vst1q_f32(srow, s_dec);
                v_pred = vfmaq_f32(v_pred, s_dec, vdupq_n_f32(kh_norm[i]));
            }
            float32x4_t v_delta = vmulq_f32(v_beta, vsubq_f32(vld1q_f32(v_src + j), v_pred));
            float32x4_t v_ro = vdupq_n_f32(0.0f);
            for (uint32_t i = 0u; i < d_k; ++i) {
                float *srow = Sh + (size_t)i * d_v + j;
                float32x4_t s_new = vfmaq_f32(vld1q_f32(srow), vdupq_n_f32(kh_norm[i]), v_delta);
                vst1q_f32(srow, s_new);
                v_ro = vfmaq_f32(v_ro, s_new, vdupq_n_f32(qh_norm[i]));
            }
            vst1q_f32(raw_o + j, v_ro);
        }
    }
#else
    (void)force_scalar;
#endif
    /* Exact IEEE-754 FMA scalar path / non-multiple-of-W remainder tail. */
    for (; j < d_v; ++j) {
        float pred = 0.0f;
        for (uint32_t i = 0u; i < d_k; ++i) {
            float s_dec = alpha * Sh[(size_t)i * d_v + j];
            Sh[(size_t)i * d_v + j] = s_dec;
            pred = fmaf(s_dec, kh_norm[i], pred);
        }
        float delta = beta * (v_src[j] - pred);
        float ro = 0.0f;
        for (uint32_t i = 0u; i < d_k; ++i) {
            float s_new = fmaf(kh_norm[i], delta, Sh[(size_t)i * d_v + j]);
            Sh[(size_t)i * d_v + j] = s_new;
            ro = fmaf(s_new, qh_norm[i], ro);
        }
        raw_o[j] = ro;
    }
}

typedef struct {
    const kont_model_t                 *m;
    const kont_layer_weights_t         *lw;
    const kont_batch_ctx_t             *bc;
    struct kont_hybrid_ssm_cpu_scratch *sc;
    uint32_t                            layer;
    uint32_t                            n_chains;
    int                                 force_scalar;
    float                              *ring_layer_base;
    size_t                              ring_row_stride_f32;
    uint32_t                            ring_capture;
} ssm_deltanet_task_ctx_t;

static void load_head_state(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                            uint32_t pos, size_t head_off_f32, size_t head_elems, float *dst) {
    if (pos == 0u) {
        memset(dst, 0, head_elems * sizeof(float));
        return;
    }
    const float *src = cpu_ssm_slot_ptr(m, seq, pos, 1, layer);
    memcpy(dst, src + head_off_f32, head_elems * sizeof(float));
}

static void store_head_state(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                             uint32_t pos, size_t head_off_f32, size_t head_elems, const float *src) {
    float *dst = cpu_ssm_slot_ptr(m, seq, pos, 0, layer);
    memcpy(dst + head_off_f32, src, head_elems * sizeof(float));
}

static void ssm_deltanet_worker(void *raw, uint32_t worker_id, uint32_t t_lo, uint32_t t_hi) {
    const ssm_deltanet_task_ctx_t *ctx = (const ssm_deltanet_task_ctx_t *)raw;
    const kont_model_t *m = ctx->m;
    const kont_layer_weights_t *lw = ctx->lw;
    const kont_batch_ctx_t *bc = ctx->bc;
    struct kont_hybrid_ssm_cpu_scratch *sc = ctx->sc;

    const uint32_t n_h   = m->ssm_n_heads;
    const uint32_t n_k   = kont_model_ssm_n_k_heads(m);
    const uint32_t d_k   = m->ssm_head_k_dim;
    const uint32_t d_v   = m->ssm_head_v_dim;
    const uint32_t d_c   = m->ssm_conv_kernel;
    const uint32_t D_k   = n_k * d_k;
    const uint32_t D_v   = n_h * d_v;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const uint32_t tpb   = m->tokens_per_block;
    const float q_scale  = m->ssm_q_scale_inv_sqrt ? (1.0f / sqrtf((float)d_k)) : 1.0f;
    const size_t conv_elems = (size_t)(d_c - 1u) * (size_t)D_qkv;
    const size_t head_elems = (size_t)d_k * (size_t)d_v;

    float *Sh      = sc->worker_S  + (size_t)worker_id * sc->worker_S_stride;
    float *qk_base = sc->worker_qk + (size_t)worker_id * sc->worker_qk_stride;
    float *qh_norm = qk_base;
    float *kh_norm = qk_base + d_k;
    float *raw_o   = qk_base + 2u * d_k;

    for (uint32_t tid = t_lo; tid < t_hi; ++tid) {
        uint32_t g = tid / n_h;
        uint32_t h = tid % n_h;
        uint32_t k_h = h % n_k;
        uint32_t c_start = sc->chain_offsets[g];
        uint32_t c_end   = sc->chain_offsets[g + 1u];
        if (c_start >= c_end) continue;

        const kont_seq_t *seq = bc->seqs[sc->chain_rows[c_start]];
        const size_t head_off_f32 = conv_elems + (size_t)h * head_elems;
        uint32_t prev_pos = 0u;

        for (uint32_t idx = c_start; idx < c_end; ++idx) {
            uint32_t b   = sc->chain_rows[idx];
            uint32_t pos = bc->positions[b];

            if (idx == c_start) {
                load_head_state(m, seq, ctx->layer, pos, head_off_f32, head_elems, Sh);
            } else if (pos != prev_pos + 1u) {
                store_head_state(m, seq, ctx->layer, prev_pos, head_off_f32, head_elems, Sh);
                load_head_state(m, seq, ctx->layer, pos, head_off_f32, head_elems, Sh);
            }

            const float *qkv_act = sc->qkv_act_all + (size_t)b * D_qkv;
            const float *q_src   = qkv_act + (size_t)k_h * d_k;
            const float *k_src   = qkv_act + (size_t)D_k + (size_t)k_h * d_k;
            const float *v_src   = qkv_act + (size_t)(2u * D_k) + (size_t)h * d_v;
            float q_ss = 0.0f, k_ss = 0.0f;
            for (uint32_t i = 0u; i < d_k; ++i) {
                q_ss = fmaf(q_src[i], q_src[i], q_ss);
                k_ss = fmaf(k_src[i], k_src[i], k_ss);
            }
            float inv_q = q_scale / sqrtf(q_ss + m->rms_eps);
            float inv_k = 1.0f / sqrtf(k_ss + m->rms_eps);
            for (uint32_t i = 0u; i < d_k; ++i) {
                qh_norm[i] = q_src[i] * inv_q;
                kh_norm[i] = k_src[i] * inv_k;
            }

            const float *a_row = sc->a_all + (size_t)b * n_h;
            const float *b_row = sc->b_all + (size_t)b * n_h;
            float a_in  = a_row[h] + (lw->ssm_a_bias ? lw->ssm_a_bias[h] : 0.0f);
            float alpha = lw->ssm_a_scale
                ? expf(lw->ssm_a_scale[h] * qwen35_softplus_f32(a_in))
                : ssm_det_sigmoid_f32(a_in);
            float beta  = ssm_det_sigmoid_f32(b_row[h]);

            deltanet_head_step_col_tiled(Sh, qh_norm, kh_norm, v_src, raw_o,
                                         d_k, d_v, alpha, beta, ctx->force_scalar);

            float o_ss = 0.0f;
            for (uint32_t j = 0u; j < d_v; ++j) o_ss = fmaf(raw_o[j], raw_o[j], o_ss);
            float inv_rms = 1.0f / sqrtf(o_ss / (float)d_v + m->rms_eps);
            const float *zh = sc->z_all + (size_t)b * D_v + (size_t)h * d_v;
            float       *oh = sc->o_all + (size_t)b * D_v + (size_t)h * d_v;
            for (uint32_t j = 0u; j < d_v; ++j) {
                oh[j] = raw_o[j] * inv_rms * lw->ssm_norm_w[j] * ssm_det_silu_f32(zh[j]);
            }

            if (ctx->ring_layer_base) {
                int32_t rslot = cpu_ssm_ring_target_slot(ctx->ring_capture, ctx->n_chains, g,
                                                         idx, c_start, c_end, b, sc->chain_offsets);
                if (rslot >= 0) {
                    float *rdst = ctx->ring_layer_base + (size_t)rslot * ctx->ring_row_stride_f32 + head_off_f32;
                    memcpy(rdst, Sh, head_elems * sizeof(float));
                }
            }
            if (!bc->ephemeral_ro_ssm && (((pos % tpb) == (tpb - 1u)) || (idx + 1u == c_end))) {
                store_head_state(m, seq, ctx->layer, pos, head_off_f32, head_elems, Sh);
            }
            prev_pos = pos;
        }
    }
}

/* =========================================================================
 * Phase 3: Parallel Hybrid GQA KV Store & Attention `(batch_row, q_head)`
 * ========================================================================= */

typedef struct {
    const kont_model_t                 *m;
    const kont_batch_ctx_t             *bc;
    struct kont_hybrid_ssm_cpu_scratch *sc;
    uint32_t                            layer;
} ssm_gqa_task_ctx_t;

static void ssm_gqa_attend_worker(void *raw, uint32_t worker_id, uint32_t t_lo, uint32_t t_hi) {
    const ssm_gqa_task_ctx_t *ctx = (const ssm_gqa_task_ctx_t *)raw;
    const kont_model_t *m = ctx->m;
    const kont_batch_ctx_t *bc = ctx->bc;
    struct kont_hybrid_ssm_cpu_scratch *sc = ctx->sc;

    const uint32_t qdim   = kont_model_q_dim(m);
    const uint32_t n_h    = m->n_heads;
    const uint32_t hd     = m->head_dim;
    const uint32_t kv_mul = n_h / m->n_kv_heads;
    const uint32_t KV     = m->kv_dim;
    const uint32_t tpb    = m->tokens_per_block;
    const uint32_t kv_dt  = kont_model_kv_dtype(m);
    const size_t   slot_b = (size_t)kont_kv_slot_bytes(KV, kv_dt);
    const uint32_t ng     = KV >> 5u;
    const float    inv_sq = 1.0f / sqrtf((float)hd);
    float *att_buf = sc->worker_att + (size_t)worker_id * sc->worker_att_stride;

    for (uint32_t tid = t_lo; tid < t_hi; ++tid) {
        uint32_t b = tid / n_h;
        uint32_t h = tid % n_h;
        const kont_seq_t *seq = bc->seqs[b];
        uint32_t pos = bc->positions[b];
        const float *qh = bc->Q + (size_t)b * qdim + (size_t)h * hd;
        uint32_t kvh = h / kv_mul;

        float max_s = -FLT_MAX;
        for (uint32_t t = 0u; t <= pos; ++t) {
            int32_t bid = seq->block_ids[t / tpb];
            uint32_t sl = t % tpb;
            const uint8_t *sp = hybrid_layer_slab_ptr(m, seq->arena, bid, ctx->layer) + (size_t)sl * slot_b;
            float dot = 0.0f;
            if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
                const int8_t   *k_qs = (const int8_t *)sp + (size_t)kvh * hd;
                const uint16_t *k_sc = (const uint16_t *)(sp + 2u * (size_t)KV) + (size_t)(kvh * (hd >> 5u));
                dot = kont_gqa_dot_q8_0_head_simd(qh, k_qs, k_sc, hd);
            } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
                const uint16_t *kh = (const uint16_t *)sp + (size_t)kvh * hd;
                dot = kont_gqa_dot_f16_head_simd(qh, kh, hd);
            } else {
                const float *kh = (const float *)sp + (size_t)kvh * hd;
                dot = kont_gqa_dot_f32_head_simd(qh, kh, hd);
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
        float *oh = bc->XB + (size_t)b * qdim + (size_t)h * hd;
        memset(oh, 0, (size_t)hd * sizeof(float));
        for (uint32_t t = 0u; t <= pos; ++t) {
            float w = att_buf[t] * inv;
            int32_t bid = seq->block_ids[t / tpb];
            uint32_t sl = t % tpb;
            const uint8_t *sp = hybrid_layer_slab_ptr(m, seq->arena, bid, ctx->layer) + (size_t)sl * slot_b;
            if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
                const int8_t   *v_qs = (const int8_t *)(sp + (size_t)KV) + (size_t)kvh * hd;
                const uint16_t *v_sc = (const uint16_t *)(sp + 2u * (size_t)KV + 2u * (size_t)ng) + (size_t)(kvh * (hd >> 5u));
                kont_gqa_axpy_q8_0_head_simd(oh, v_qs, v_sc, w, hd);
            } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
                const uint16_t *vh = (const uint16_t *)sp + KV + (size_t)kvh * hd;
                kont_gqa_axpy_f16_head_simd(oh, vh, w, hd);
            } else {
                const float *vh = (const float *)sp + KV + (size_t)kvh * hd;
                kont_gqa_axpy_f32_head_simd(oh, vh, w, hd);
            }
        }
    }
}

#endif /* KONTINUUM_HYBRID_SSM_CPU_WORKERS_H */
