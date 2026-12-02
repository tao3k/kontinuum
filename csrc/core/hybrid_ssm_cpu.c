/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Hybrid SSM CPU Execution Engine (`Kontinuum.HybridSsm.SimdLineageRollback`):
 * 8-thread column-tiled SIMD FMA DeltaNet recurrence, parallel causal conv1d,
 * parallel hybrid GQA attention, and zero-churn lazy per-context scratch.
 *
 * Verified invariants:
 *   1. Lazy `kont_hybrid_ssm_cpu_scratch_t` on `kont_batch_ctx_t`: strictly
 *      0 bytes on Metal/CUDA or non-SSM models; eliminates per-batch heap
 *      allocations (`lazy_ssm_cpu_scratch_zero_gpu_footprint_and_bounds`).
 *   2. Column-tiled `j` SIMD FMA DeltaNet recurrence (4-wide ARM64 NEON
 *      `vfmaq_f32` / 8-wide x86-64 AVX2 `_mm256_fmadd_ps` / C11 scalar `fmaf`)
 *      preserving exact sequential `i = 0..d_k-1` accumulation order per lane
 *      -> literal `memcmp == 0` across NEON, AVX2, and Scalar
 *      (`simd_column_tiled_deltanet_exact_scalar_equivalence`).
 *   3. Disjoint task-parallel dispatch on the persistent POSIX CPU pool across:
 *      - Causal depthwise Conv1d `(chain, channel_tile)`
 *      - Gated DeltaNet recurrence `(chain, head)` with L1-resident `S_h`
 *      - Hybrid GQA full attention `(batch_row, q_head)`
 *      -> literal `memcmp == 0` across `1-thread == 8-thread`.
 */

#include "kont_internal.h"
#include "looped_depth.h"
#include "cpu_gqa_simd.h"
#include "qwen35_ops.h"

#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#if !defined(KONT_CPU_FORCE_SCALAR) && defined(__ARM_NEON)
#include <arm_neon.h>
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
#include <immintrin.h>
#endif

static inline float ssm_det_sigmoid_f32(float x) {
    return 1.0f / (1.0f + expf(-x));
}

static inline float ssm_det_silu_f32(float x) {
    return x / (1.0f + expf(-x));
}

static inline uint8_t *hybrid_layer_slab_ptr(const kont_model_t *m, const kont_arena_t *arena,
                                             int32_t block_id, uint32_t layer) {
    return arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block +
           m->layer_slab_offsets[layer];
}

static inline size_t pad16_f32(size_t elems) {
    return (elems + 15u) & ~(size_t)15u;
}

/* =========================================================================
 * 1. Lazy Zero-Churn CPU Hybrid SSM Scratch
 * ========================================================================= */

struct kont_hybrid_ssm_cpu_scratch {
    uint32_t  cap_B;
    uint32_t  cap_D_qkv;
    uint32_t  cap_D_v;
    uint32_t  cap_n_h;
    uint32_t  cap_workers;
    size_t    worker_conv_stride;  /* 64B-padded floats per worker (tile_w * hist_taps) */
    size_t    worker_S_stride;     /* 64B-padded floats per worker (d_k * d_v) */
    size_t    worker_qk_stride;    /* 64B-padded floats per worker (2*d_k + d_v) */
    size_t    worker_att_stride;   /* 64B-padded floats per worker (max_seq_len) */
    size_t    cap_bytes;
    uint32_t  realloc_count;
    uint32_t *chain_offsets;
    uint32_t *chain_rows;
    float    *qkv_all;
    float    *qkv_act_all;
    float    *z_all;
    float    *a_all;
    float    *b_all;
    float    *o_all;
    uint32_t  cap_H;
    uint32_t  cap_R;
    uint32_t  cap_qdim;
    uint32_t  cap_F;
    uint32_t  cap_looped;
    uint32_t  cap_hadamard;
    uint32_t  cap_qgate;
    uint32_t  cap_rot_qd;
    uint32_t  cap_rot_ffn;
    float    *worker_conv;
    float    *worker_S;
    float    *worker_qk;
    float    *worker_att;
    float    *lp_anchor;
    float    *lp_m_prev;
    float    *lp_s_ref;
    float    *lp_tmp_2h;
    float    *lp_tmp_r;
    float    *lp_x_rot;
    float    *q_full;
    float    *q_gate;
    float    *lp_x_rot_qdim;
    float    *lp_x_rot_ffn;
};

#define KONT_SSM_CONV_TILE_W 64u

static void free_scratch_arrays(struct kont_hybrid_ssm_cpu_scratch *sc) {
    free(sc->chain_offsets); sc->chain_offsets = NULL;
    free(sc->chain_rows);    sc->chain_rows    = NULL;
    free(sc->qkv_all);       sc->qkv_all       = NULL;
    free(sc->qkv_act_all);   sc->qkv_act_all   = NULL;
    free(sc->z_all);         sc->z_all         = NULL;
    free(sc->a_all);         sc->a_all         = NULL;
    free(sc->b_all);         sc->b_all         = NULL;
    free(sc->o_all);         sc->o_all         = NULL;
    free(sc->worker_conv);   sc->worker_conv   = NULL;
    free(sc->worker_S);      sc->worker_S      = NULL;
    free(sc->worker_qk);     sc->worker_qk     = NULL;
    free(sc->worker_att);    sc->worker_att    = NULL;
    free(sc->lp_anchor);     sc->lp_anchor     = NULL;
    free(sc->lp_m_prev);     sc->lp_m_prev     = NULL;
    free(sc->lp_s_ref);      sc->lp_s_ref      = NULL;
    free(sc->lp_tmp_2h);     sc->lp_tmp_2h     = NULL;
    free(sc->lp_tmp_r);      sc->lp_tmp_r      = NULL;
    free(sc->lp_x_rot);      sc->lp_x_rot      = NULL;
    free(sc->q_full);        sc->q_full        = NULL;
    free(sc->q_gate);        sc->q_gate        = NULL;
    free(sc->lp_x_rot_qdim); sc->lp_x_rot_qdim = NULL;
    free(sc->lp_x_rot_ffn);  sc->lp_x_rot_ffn  = NULL;
    sc->cap_H = sc->cap_R = sc->cap_qdim = sc->cap_F = 0u;
    sc->cap_looped = sc->cap_hadamard = sc->cap_qgate = sc->cap_rot_qd = sc->cap_rot_ffn = 0u;
    sc->cap_bytes = 0u;
}

void kont_hybrid_ssm_cpu_scratch_destroy(struct kont_hybrid_ssm_cpu_scratch *sc) {
    if (!sc) return;
    free_scratch_arrays(sc);
    free(sc);
}

size_t kont_batch_ctx_ssm_cpu_scratch_bytes(const kont_batch_ctx_t *bc) {
    return (bc && bc->ssm_cpu_scratch) ? bc->ssm_cpu_scratch->cap_bytes : 0u;
}

uint32_t kont_batch_ctx_ssm_cpu_scratch_reallocs(const kont_batch_ctx_t *bc) {
    return (bc && bc->ssm_cpu_scratch) ? bc->ssm_cpu_scratch->realloc_count : 0u;
}

static struct kont_hybrid_ssm_cpu_scratch *ensure_ssm_cpu_scratch(kont_batch_ctx_t *bc,
                                                                  const kont_model_t *m,
                                                                  uint32_t B) {
    const uint32_t n_h   = m->ssm_n_heads;
    const uint32_t n_k   = kont_model_ssm_n_k_heads(m);
    const uint32_t d_k   = m->ssm_head_k_dim;
    const uint32_t d_v   = m->ssm_head_v_dim;
    const uint32_t d_c   = m->ssm_conv_kernel;
    const uint32_t D_k   = n_k * d_k;
    const uint32_t D_v   = n_h * d_v;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const uint32_t qdim  = kont_model_q_dim(m);
    const uint32_t max_qd = (qdim > D_v) ? qdim : D_v;
    const uint32_t hist_taps = (d_c > 0u) ? (d_c - 1u) : 0u;
    uint32_t n_workers = kont_cpu_pool_thread_count();
    if (n_workers < 1u) n_workers = 1u;
    if (n_workers > 16u) n_workers = 16u;

    const uint32_t want_B = (bc->max_batch > B) ? bc->max_batch : B;
    const size_t want_conv_s = pad16_f32((size_t)KONT_SSM_CONV_TILE_W * (hist_taps > 0u ? hist_taps : 1u));
    const size_t want_S_s    = pad16_f32((size_t)d_k * d_v);
    const size_t want_qk_s   = pad16_f32((size_t)(2u * d_k + d_v));
    const size_t want_att_s  = pad16_f32((size_t)(bc->max_seq_len > 0u ? bc->max_seq_len : 1u));

    const uint32_t want_looped   = (m->loop_adapter != NULL) ? 1u : 0u;
    const uint32_t want_hadamard = (m->hadamard_block > 0u && m->hadamard_signs != NULL) ? 1u : 0u;
    const uint32_t want_qgate    = m->has_attn_q_gate ? 1u : 0u;
    const uint32_t want_rot_qd   = (m->hadamard_signs_qdim != NULL || m->hadamard_gdn_v_grouped) ? 1u : 0u;
    const uint32_t want_rot_ffn  = (m->hadamard_signs_ffn != NULL) ? 1u : 0u;
    uint32_t want_R = 16u;
    if (m->loop_adapter) {
        if (m->loop_adapter->entry_rank > want_R) want_R = m->loop_adapter->entry_rank;
        if (m->loop_adapter->mixer_rank > want_R) want_R = m->loop_adapter->mixer_rank;
        if (m->loop_adapter->lora_rank  > want_R) want_R = m->loop_adapter->lora_rank;
    }

    struct kont_hybrid_ssm_cpu_scratch *sc = bc->ssm_cpu_scratch;
    if (sc && sc->cap_B >= want_B && sc->cap_D_qkv >= D_qkv && sc->cap_D_v >= D_v &&
        sc->cap_n_h >= n_h && sc->cap_workers >= n_workers &&
        sc->worker_conv_stride >= want_conv_s && sc->worker_S_stride >= want_S_s &&
        sc->worker_qk_stride >= want_qk_s && sc->worker_att_stride >= want_att_s &&
        (!want_looped   || (sc->cap_looped && sc->cap_H >= m->hidden_dim && sc->cap_R >= want_R)) &&
        (!want_hadamard || (sc->cap_hadamard && sc->cap_H >= m->hidden_dim)) &&
        (!want_qgate    || (sc->cap_qgate && sc->cap_qdim >= qdim)) &&
        (!want_rot_qd   || (sc->cap_rot_qd && sc->cap_qdim >= max_qd)) &&
        (!want_rot_ffn  || (sc->cap_rot_ffn && sc->cap_F >= m->ffn_dim))) {
        return sc;
    }

    if (!sc) {
        sc = (struct kont_hybrid_ssm_cpu_scratch *)calloc(1u, sizeof(*sc));
        if (!sc) return NULL;
        bc->ssm_cpu_scratch = sc;
    } else {
        free_scratch_arrays(sc);
    }

    sc->chain_offsets = (uint32_t *)calloc((size_t)want_B + 1u, sizeof(uint32_t));
    sc->chain_rows    = (uint32_t *)calloc(want_B, sizeof(uint32_t));
    sc->qkv_all       = kont_alloc_aligned_f32((size_t)want_B * D_qkv);
    sc->qkv_act_all   = kont_alloc_aligned_f32((size_t)want_B * D_qkv);
    sc->z_all         = kont_alloc_aligned_f32((size_t)want_B * D_v);
    sc->a_all         = kont_alloc_aligned_f32((size_t)want_B * n_h);
    sc->b_all         = kont_alloc_aligned_f32((size_t)want_B * n_h);
    sc->o_all         = kont_alloc_aligned_f32((size_t)want_B * D_v);
    sc->worker_conv   = kont_alloc_aligned_f32((size_t)n_workers * want_conv_s);
    sc->worker_S      = kont_alloc_aligned_f32((size_t)n_workers * want_S_s);
    sc->worker_qk     = kont_alloc_aligned_f32((size_t)n_workers * want_qk_s);
    sc->worker_att    = kont_alloc_aligned_f32((size_t)n_workers * want_att_s);
    if (want_looped) {
        sc->lp_anchor = kont_alloc_aligned_f32((size_t)want_B * m->hidden_dim);
        sc->lp_m_prev = kont_alloc_aligned_f32((size_t)want_B * m->hidden_dim);
        sc->lp_s_ref  = kont_alloc_aligned_f32((size_t)want_B * m->hidden_dim);
        sc->lp_tmp_2h = kont_alloc_aligned_f32(2u * (size_t)m->hidden_dim);
        sc->lp_tmp_r  = kont_alloc_aligned_f32((size_t)want_R);
    }
    if (want_hadamard) sc->lp_x_rot      = kont_alloc_aligned_f32((size_t)want_B * m->hidden_dim);
    if (want_qgate)   { sc->q_full = kont_alloc_aligned_f32((size_t)want_B * 2u * qdim); sc->q_gate = kont_alloc_aligned_f32((size_t)want_B * qdim); }
    if (want_rot_qd)   sc->lp_x_rot_qdim = kont_alloc_aligned_f32((size_t)want_B * max_qd);
    if (want_rot_ffn)  sc->lp_x_rot_ffn  = kont_alloc_aligned_f32((size_t)want_B * m->ffn_dim);

    if (!sc->chain_offsets || !sc->chain_rows || !sc->qkv_all || !sc->qkv_act_all ||
        !sc->z_all || !sc->a_all || !sc->b_all || !sc->o_all ||
        !sc->worker_conv || !sc->worker_S || !sc->worker_qk || !sc->worker_att ||
        (want_looped && (!sc->lp_anchor || !sc->lp_m_prev || !sc->lp_s_ref || !sc->lp_tmp_2h || !sc->lp_tmp_r)) ||
        (want_hadamard && !sc->lp_x_rot) || (want_qgate && (!sc->q_full || !sc->q_gate)) ||
        (want_rot_qd && !sc->lp_x_rot_qdim) || (want_rot_ffn && !sc->lp_x_rot_ffn)) {
        free_scratch_arrays(sc);
        return NULL;
    }

    sc->cap_B = want_B; sc->cap_D_qkv = D_qkv; sc->cap_D_v = D_v; sc->cap_n_h = n_h;
    sc->cap_workers = n_workers; sc->cap_H = m->hidden_dim; sc->cap_R = want_R;
    sc->cap_qdim = max_qd; sc->cap_F = m->ffn_dim;
    sc->cap_looped = want_looped; sc->cap_hadamard = want_hadamard;
    sc->cap_qgate = want_qgate; sc->cap_rot_qd = want_rot_qd; sc->cap_rot_ffn = want_rot_ffn;
    sc->worker_conv_stride = want_conv_s; sc->worker_S_stride = want_S_s;
    sc->worker_qk_stride = want_qk_s; sc->worker_att_stride = want_att_s;
    sc->realloc_count += 1u;
    sc->cap_bytes =
        ((size_t)want_B + 1u + (size_t)want_B) * sizeof(uint32_t) +
        ((size_t)want_B * (2u * D_qkv + 2u * D_v + 2u * n_h) +
         (size_t)n_workers * (want_conv_s + want_S_s + want_qk_s + want_att_s) +
         (want_looped ? ((size_t)want_B * 3u * m->hidden_dim + 2u * m->hidden_dim + want_R) : 0u) +
         (want_hadamard ? ((size_t)want_B * m->hidden_dim) : 0u) +
         (want_qgate ? ((size_t)want_B * 3u * qdim) : 0u) +
         (want_rot_qd ? ((size_t)want_B * max_qd) : 0u) +
         (want_rot_ffn ? ((size_t)want_B * m->ffn_dim) : 0u)) * sizeof(float);
    return sc;
}

/* =========================================================================
 * 2. Phase 1: Parallel Causal Depthwise Conv1d + SiLU (Disjoint Channel Tiles)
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
} ssm_conv_task_ctx_t;

static void load_conv_slice(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                            uint32_t pos, uint32_t c0, uint32_t len, uint32_t hist_taps,
                            float *dst) {
    const size_t n = (size_t)len * hist_taps;
    if (n == 0u) return;
    if (pos == 0u) {
        memset(dst, 0, n * sizeof(float));
        return;
    }
    const uint32_t tpb = m->tokens_per_block;
    uint32_t src_blk_idx = ((pos % tpb) == 0u) ? ((pos / tpb) - 1u) : (pos / tpb);
    int32_t src_bid = seq->block_ids[src_blk_idx];
    const float *src = (const float *)hybrid_layer_slab_ptr(m, seq->arena, src_bid, layer);
    memcpy(dst, src + (size_t)c0 * hist_taps, n * sizeof(float));
}

static void store_conv_slice(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                             uint32_t pos, uint32_t c0, uint32_t len, uint32_t hist_taps,
                             const float *src) {
    const size_t n = (size_t)len * hist_taps;
    if (n == 0u) return;
    uint32_t dst_blk_idx = pos / m->tokens_per_block;
    int32_t dst_bid = seq->block_ids[dst_blk_idx];
    float *dst = (float *)hybrid_layer_slab_ptr(m, seq->arena, dst_bid, layer);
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
                float *rdst = ctx->ring_layer_base + (size_t)b * ctx->ring_row_stride_f32 +
                              (size_t)c0 * hist_taps;
                memcpy(rdst, local_conv, (size_t)len * hist_taps * sizeof(float));
            }
            if (((pos % tpb) == (tpb - 1u)) || (idx + 1u == c_end)) {
                store_conv_slice(m, seq, ctx->layer, pos, c0, len, hist_taps, local_conv);
            }
            prev_pos = pos;
        }
    }
}

/* =========================================================================
 * 3. Phase 2: Column-Tiled SIMD FMA Gated DeltaNet `(chain, head)` Worker
 *    Bit-exact invariant: NEON == AVX2 == Scalar (`memcmp == 0`)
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
} ssm_deltanet_task_ctx_t;

static void load_head_state(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                            uint32_t pos, size_t head_off_f32, size_t head_elems, float *dst) {
    if (pos == 0u) {
        memset(dst, 0, head_elems * sizeof(float));
        return;
    }
    const uint32_t tpb = m->tokens_per_block;
    uint32_t src_blk_idx = ((pos % tpb) == 0u) ? ((pos / tpb) - 1u) : (pos / tpb);
    int32_t src_bid = seq->block_ids[src_blk_idx];
    const float *src = (const float *)hybrid_layer_slab_ptr(m, seq->arena, src_bid, layer);
    memcpy(dst, src + head_off_f32, head_elems * sizeof(float));
}

static void store_head_state(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                             uint32_t pos, size_t head_off_f32, size_t head_elems, const float *src) {
    uint32_t dst_blk_idx = pos / m->tokens_per_block;
    int32_t dst_bid = seq->block_ids[dst_blk_idx];
    float *dst = (float *)hybrid_layer_slab_ptr(m, seq->arena, dst_bid, layer);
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
                float *rdst = ctx->ring_layer_base + (size_t)b * ctx->ring_row_stride_f32 + head_off_f32;
                memcpy(rdst, Sh, head_elems * sizeof(float));
            }
            if (((pos % tpb) == (tpb - 1u)) || (idx + 1u == c_end)) {
                store_head_state(m, seq, ctx->layer, pos, head_off_f32, head_elems, Sh);
            }
            prev_pos = pos;
        }
    }
}

/* =========================================================================
 * 4. Phase 3: Parallel Hybrid GQA KV Store & Attention `(batch_row, q_head)`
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

/* =========================================================================
 * 5. Complete 0-ULP Portable C11 SIMD Parallel Hybrid SSM Batch Forward Pass
 * ========================================================================= */

static uint32_t ssm_slot_for_cache_slot(const kont_model_t *m, uint32_t cache_slot) {
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    uint32_t cnt = 0u;
    for (uint32_t s = 0u; s < cache_slot; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) cnt++;
    }
    return cnt;
}

typedef struct {
    const kont_model_t                 *m;
    kont_batch_ctx_t                   *bc;
    struct kont_hybrid_ssm_cpu_scratch *sc;
    uint32_t                            n_chains;
    uint32_t                            n_ch_tiles;
    size_t                              ssm_layer_b;
    size_t                              ring_row_stride_f32;
    int                                 capture_ring;
    int                                 compute_logits;
    uint32_t                            max_threads;
    int                                 force_par;
    int                                 force_scalar;
} hybrid_layer_exec_env_t;

static int exec_hybrid_layer_cpu(const hybrid_layer_exec_env_t *e,
                                 uint32_t phys_l, uint32_t cache_slot,
                                 const kont_loop_layer_lora_t *ll, int32_t lora_p_idx,
                                 int is_final_exec) {
    const kont_model_t *m = e->m;
    kont_batch_ctx_t *bc = e->bc;
    struct kont_hybrid_ssm_cpu_scratch *sc = e->sc;
    const kont_layer_weights_t *lw = &m->layers[phys_l];
    const uint32_t B = bc->cur_batch, H = m->hidden_dim, KV = m->kv_dim, F = m->ffn_dim, qdim = kont_model_q_dim(m);
    const uint32_t n_h = m->ssm_n_heads, n_k = kont_model_ssm_n_k_heads(m);
    const uint32_t d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim;
    const uint32_t D_v = n_h * d_v, D_qkv = 2u * n_k * d_k + D_v;
    const int use_fwht = (m->hadamard_block > 0u && m->hadamard_signs != NULL);

    for (uint32_t b = 0u; b < B; ++b)
        kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, lw->rms_att, bc->XB + (size_t)b * H, H, m->rms_eps);
    if (use_fwht) kont_fwht_f32(bc->XB, m->hadamard_signs, sc->lp_x_rot, B, H, m->hadamard_block, 0);
    const float *x_att = use_fwht ? sc->lp_x_rot : bc->XB;

    if (m->layer_kinds[phys_l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
        const float *x_ab = m->hadamard_skip_ssm_ab ? bc->XB : x_att;
        kont_cpu_gemm_nt_weight_slice(sc->qkv_all, x_att, lw->ssm_w_qkv, &lw->wt_ssm_qkv, 0u, B, D_qkv, H);
        kont_cpu_gemm_nt_weight_slice(sc->z_all,   x_att, lw->ssm_w_z,   &lw->wt_ssm_z,   0u, B, D_v,   H);
        kont_cpu_gemm_nt_weight_slice(sc->a_all,   x_ab,  lw->ssm_w_a,   &lw->wt_ssm_a,   0u, B, n_h,   H);
        kont_cpu_gemm_nt_weight_slice(sc->b_all,   x_ab,  lw->ssm_w_b,   &lw->wt_ssm_b,   0u, B, n_h,   H);
        if (ll) {
            kont_looped_lora_add_f32(&ll->ssm_qkv, lora_p_idx, bc->XB, sc->qkv_all, B, sc->lp_tmp_r);
            kont_looped_lora_add_f32(&ll->ssm_a,   lora_p_idx, bc->XB, sc->a_all,   B, sc->lp_tmp_r);
            kont_looped_lora_add_f32(&ll->ssm_b,   lora_p_idx, bc->XB, sc->b_all,   B, sc->lp_tmp_r);
        }
        uint32_t ssm_slot = e->capture_ring ? ssm_slot_for_cache_slot(m, cache_slot) : 0u;
        float *ring_layer_base = e->capture_ring
            ? (float *)(bc->spec_ssm_ring + (size_t)ssm_slot * e->ssm_layer_b) : NULL;

        ssm_conv_task_ctx_t cctx = { m, lw, bc, sc, cache_slot, e->n_chains, e->n_ch_tiles, ring_layer_base, e->ring_row_stride_f32 };
        uint64_t conv_ops = (uint64_t)B * D_qkv * m->ssm_conv_kernel * 4ULL;
        int conv_par = (e->max_threads != 1u) && (e->force_par || kont_dag_cpu_ssm_parallel(&bc->active_dag, conv_ops));
        kont_cpu_pool_parallel_for_tasks_ex(ssm_conv_worker, &cctx, e->n_chains * e->n_ch_tiles,
                                            conv_ops, (uint64_t)bc->active_dag.cpu_ssm_min_ops,
                                            conv_par ? e->max_threads : 1u, conv_par);
        ssm_deltanet_task_ctx_t dctx = { m, lw, bc, sc, cache_slot, e->n_chains, e->force_scalar, ring_layer_base, e->ring_row_stride_f32 };
        uint64_t dn_ops = (uint64_t)B * n_h * d_k * d_v * 6ULL;
        int dn_par = (e->max_threads != 1u) && (e->force_par || kont_dag_cpu_ssm_parallel(&bc->active_dag, dn_ops));
        kont_cpu_pool_parallel_for_tasks_ex(ssm_deltanet_worker, &dctx, e->n_chains * n_h,
                                            dn_ops, (uint64_t)bc->active_dag.cpu_ssm_min_ops,
                                            dn_par ? e->max_threads : 1u, dn_par);
        if (!e->compute_logits && is_final_exec) return 1;

        const float *o_primal = sc->o_all, *o_wo = sc->o_all;
        if (m->hadamard_gdn_v_grouped) {
            qwen35_gdn_v_perm_f32(sc->o_all, sc->lp_x_rot_qdim, B, n_k, n_h, d_v);
            o_primal = sc->lp_x_rot_qdim;
            if (use_fwht && m->hadamard_signs_qdim) {
                kont_fwht_f32(o_primal, m->hadamard_signs_qdim, sc->o_all, B, D_v, m->hadamard_block, 0);
                o_wo = sc->o_all;
            } else {
                o_wo = o_primal;
            }
        } else if (use_fwht && m->hadamard_signs_qdim) {
            kont_fwht_f32(sc->o_all, m->hadamard_signs_qdim, sc->lp_x_rot_qdim, B, D_v, m->hadamard_block, 0);
            o_wo = sc->lp_x_rot_qdim;
        }
        kont_cpu_gemm_nt_weight_slice(bc->XB2, o_wo, lw->wo, &lw->wt_o, 0u, B, H, D_v);
        if (ll) kont_looped_lora_add_f32(&ll->ssm_o, lora_p_idx, o_primal, bc->XB2, B, sc->lp_tmp_r);
        for (size_t i = 0u; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
    } else {
        if (m->has_attn_q_gate) {
            kont_cpu_gemm_nt_weight_slice(sc->q_full, x_att, lw->wq, &lw->wt_q, 0u, B, 2u * qdim, H);
            if (ll) kont_looped_lora_add_f32(&ll->q, lora_p_idx, bc->XB, sc->q_full, B, sc->lp_tmp_r);
            qwen35_split_qg_f32(sc->q_full, bc->Q, sc->q_gate, B, m->n_heads, m->head_dim);
        } else {
            kont_cpu_gemm_nt_weight_slice(bc->Q, x_att, lw->wq, &lw->wt_q, 0u, B, qdim, H);
            if (ll) kont_looped_lora_add_f32(&ll->q, lora_p_idx, bc->XB, bc->Q, B, sc->lp_tmp_r);
        }
        kont_cpu_gemm_nt_weight_slice(bc->K, x_att, lw->wk, &lw->wt_k, 0u, B, KV, H);
        kont_cpu_gemm_nt_weight_slice(bc->V, x_att, lw->wv, &lw->wt_v, 0u, B, KV, H);
        if (ll) {
            kont_looped_lora_add_f32(&ll->k, lora_p_idx, bc->XB, bc->K, B, sc->lp_tmp_r);
            kont_looped_lora_add_f32(&ll->v, lora_p_idx, bc->XB, bc->V, B, sc->lp_tmp_r);
        }
        uint64_t max_pos_sum = 0ULL;
        for (uint32_t b = 0u; b < B; ++b) {
            uint32_t pos = bc->positions[b];
            max_pos_sum += (uint64_t)(pos + 1u);
            kont_seq_t *seq = bc->seqs[b];
            float *qb = bc->Q + (size_t)b * qdim, *kb = bc->K + (size_t)b * KV, *vb = bc->V + (size_t)b * KV;
            if (m->has_qkv_bias && lw->bq && lw->bk && lw->bv) {
                for (uint32_t i = 0u; i < qdim; ++i) qb[i] += lw->bq[i];
                for (uint32_t i = 0u; i < KV;   ++i) { kb[i] += lw->bk[i]; vb[i] += lw->bv[i]; }
            }
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                for (uint32_t h = 0u; h < m->n_heads; ++h)
                    kont_mla_det_rmsnorm_f32(qb + (size_t)h * m->head_dim, lw->q_norm, qb + (size_t)h * m->head_dim, m->head_dim, m->rms_eps);
                for (uint32_t h = 0u; h < m->n_kv_heads; ++h)
                    kont_mla_det_rmsnorm_f32(kb + (size_t)h * m->head_dim, lw->k_norm, kb + (size_t)h * m->head_dim, m->head_dim, m->rms_eps);
            }
            for (uint32_t h = 0u; h < m->n_heads; ++h)
                qwen35_apply_partial_rope_head_f32(qb + (size_t)h * m->head_dim, m->head_dim, m->rope_dim, pos, m->rope_theta, m->rope_neox);
            for (uint32_t h = 0u; h < m->n_kv_heads; ++h)
                qwen35_apply_partial_rope_head_f32(kb + (size_t)h * m->head_dim, m->head_dim, m->rope_dim, pos, m->rope_theta, m->rope_neox);
            int32_t dst_bid = seq->block_ids[pos / m->tokens_per_block];
            qwen35_hybrid_gqa_store_kv_slot(m, seq->arena, dst_bid, cache_slot, pos % m->tokens_per_block, kb, vb);
        }
        if (!e->compute_logits && is_final_exec) return 1;

        ssm_gqa_task_ctx_t gctx = { m, bc, sc, cache_slot };
        uint64_t gqa_ops = max_pos_sum * (uint64_t)m->n_heads * m->head_dim * 4ULL;
        int gqa_par = (e->max_threads != 1u) && (e->force_par || kont_dag_cpu_gqa_parallel(&bc->active_dag, gqa_ops));
        kont_cpu_pool_parallel_for_tasks_ex(ssm_gqa_attend_worker, &gctx, B * m->n_heads,
                                            gqa_ops, (uint64_t)bc->active_dag.cpu_gqa_min_ops,
                                            gqa_par ? e->max_threads : 1u, gqa_par);
        if (m->has_attn_q_gate) qwen35_apply_sigmoid_gate_f32(bc->XB, sc->q_gate, (size_t)B * qdim);
        const float *o_in = bc->XB;
        if (use_fwht && m->hadamard_signs_qdim) {
            kont_fwht_f32(bc->XB, m->hadamard_signs_qdim, sc->lp_x_rot_qdim, B, qdim, m->hadamard_block, 0);
            o_in = sc->lp_x_rot_qdim;
        }
        kont_cpu_gemm_nt_weight_slice(bc->XB2, o_in, lw->wo, &lw->wt_o, 0u, B, H, qdim);
        if (ll) kont_looped_lora_add_f32(&ll->o, lora_p_idx, bc->XB, bc->XB2, B, sc->lp_tmp_r);
        for (size_t i = 0u; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
    }

    for (uint32_t b = 0u; b < B; ++b)
        kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, lw->rms_ffn, bc->XB + (size_t)b * H, H, m->rms_eps);
    if (use_fwht) kont_fwht_f32(bc->XB, m->hadamard_signs, sc->lp_x_rot, B, H, m->hadamard_block, 0);
    const float *x_ffn = use_fwht ? sc->lp_x_rot : bc->XB;
    if (m->n_routed_experts > 0u && (lw->moe_router || lw->wt_moe_router.data)) {
        if (!kont_cpu_moe_ffn_batch_ctx(bc, m, lw, x_ffn, bc->XB2, B)) return 0;
    } else {
        kont_cpu_gemm_nt_weight_slice(bc->HB,  x_ffn, lw->w_gate, &lw->wt_gate, 0u, B, F, H);
        kont_cpu_gemm_nt_weight_slice(bc->HB2, x_ffn, lw->w_up,   &lw->wt_up,   0u, B, F, H);
        if (ll) kont_looped_lora_add_f32(&ll->mlp_up, lora_p_idx, bc->XB, bc->HB2, B, sc->lp_tmp_r);
        for (size_t i = 0u; i < (size_t)B * F; ++i) bc->HB[i] = ssm_det_silu_f32(bc->HB[i]) * bc->HB2[i];
        const float *d_in = bc->HB;
        if (use_fwht && m->hadamard_signs_ffn) {
            kont_fwht_f32(bc->HB, m->hadamard_signs_ffn, sc->lp_x_rot_ffn, B, F, m->hadamard_block, 0);
            d_in = sc->lp_x_rot_ffn;
        }
        kont_cpu_gemm_nt_weight_slice(bc->XB2, d_in, lw->w_down, &lw->wt_down, 0u, B, H, F);
        if (ll) kont_looped_lora_add_f32(&ll->mlp_down, lora_p_idx, bc->HB, bc->XB2, B, sc->lp_tmp_r);
    }
    for (size_t i = 0u; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
    return 1;
}

int32_t kont_cpu_hybrid_ssm_batch_exec_ex(const kont_model_t *m, kont_batch_ctx_t *bc,
                                          int32_t deterministic_gemm, int32_t compute_logits,
                                          uint32_t max_threads, int force_scalar) {
    (void)deterministic_gemm;
    if (!m || !bc || bc->cur_batch == 0u || bc->cur_batch > bc->max_batch) return 0;
    if (!m->layer_kinds || !m->layer_slab_offsets || m->hybrid_slab_bytes == 0u) return 0;
    if (!kont_batch_ctx_ensure_cpu_scratch(bc, m, compute_logits != 0)) return 0;

    const uint32_t B = bc->cur_batch, H = m->hidden_dim, V = m->vocab_size;
    const uint32_t D_qkv = 2u * kont_model_ssm_n_k_heads(m) * m->ssm_head_k_dim + m->ssm_n_heads * m->ssm_head_v_dim;

    for (uint32_t b = 0u; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        if (kont_seq_ensure_writable_block(seq, bc->positions[b] / m->tokens_per_block) < 0) return 0;
        float *xrow = bc->X + (size_t)b * H;
        if (m->wt_tok_embed.data) {
            kont_cpu_dequant_wt_row(&m->wt_tok_embed, (uint32_t)tid, xrow, H);
        } else {
            memcpy(xrow, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
        }
    }
    if (m->hadamard_inv_embed && m->hadamard_block > 0u && m->hadamard_signs) {
        kont_fwht_f32(bc->X, m->hadamard_signs, bc->X, B, H, m->hadamard_block, 1);
    }

    struct kont_hybrid_ssm_cpu_scratch *sc = ensure_ssm_cpu_scratch(bc, m, B);
    if (!sc) return 0;

    uint32_t n_chains = kont_hybrid_build_causal_chains(bc, sc->chain_offsets, sc->chain_rows);
    int ok = (n_chains > 0u) ? 1 : 0;
    const size_t ssm_layer_b = (size_t)kont_model_ssm_snapshot_bytes(m);
    const size_t ring_row_stride_f32 = ((size_t)m->ssm_n_layers * ssm_layer_b) / sizeof(float);
    const int capture_ring = (bc->spec_ssm_capture && bc->spec_ssm_ring &&
                              ((size_t)B * (size_t)m->ssm_n_layers * ssm_layer_b <= bc->spec_ssm_ring_cap_bytes));
    const hybrid_layer_exec_env_t env = {
        m, bc, sc, n_chains, (D_qkv + KONT_SSM_CONV_TILE_W - 1u) / KONT_SSM_CONV_TILE_W,
        ssm_layer_b, ring_row_stride_f32, capture_ring, compute_logits,
        max_threads, (max_threads > 1u) ? 1 : 0, force_scalar
    };

    if (!m->loop_adapter) {
        for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
            ok = exec_hybrid_layer_cpu(&env, l, l, NULL, -1, (l + 1u == m->n_layers));
        }
    } else {
        const struct kont_looped_adapter *ad = m->loop_adapter;
        const uint32_t T = ad->active_passes;
        const uint32_t n_coda = m->n_layers - ad->core_end;
        const size_t x_bytes = (size_t)B * H * sizeof(float);

        for (uint32_t l = 0u; ok && l < ad->core_start; ++l) {
            ok = exec_hybrid_layer_cpu(&env, l, l, NULL, -1, 0);
        }
        if (ok && T > 1u) memcpy(sc->lp_anchor, bc->X, x_bytes);
        for (uint32_t j = 0u; ok && j < ad->n_core; ++j) {
            int is_fin = (T == 1u && n_coda == 0u && j + 1u == ad->n_core);
            ok = exec_hybrid_layer_cpu(&env, ad->core_start + j, ad->core_start + j, NULL, -1, is_fin);
        }
        if (ok && T > 1u) {
            memcpy(sc->lp_m_prev, bc->X, x_bytes);
            if (ad->loop_cd_omega != 0.0f && ad->loop_cd_ref_first) memcpy(sc->lp_s_ref, bc->X, x_bytes);
            for (uint32_t p = 1u; ok && p < T; ++p) {
                uint32_t p_idx = p - 1u;
                if (ad->loop_cd_omega != 0.0f && !ad->loop_cd_ref_first && p == T - 1u) {
                    memcpy(sc->lp_s_ref, sc->lp_m_prev, x_bytes);
                }
                kont_looped_workspace_entry_f32(&ad->ws, p_idx, sc->lp_anchor, sc->lp_m_prev,
                                                bc->X, B, H, sc->lp_tmp_2h, sc->lp_tmp_r);
                for (uint32_t j = 0u; ok && j < ad->n_core; ++j) {
                    kont_looped_cross_pass_mixer_f32(&ad->mixers[j], p_idx, bc->X, sc->lp_m_prev,
                                                     B, H, sc->lp_tmp_2h, sc->lp_tmp_r);
                    uint32_t slot = ad->core_start + p * ad->n_core + j;
                    int is_fin = (n_coda == 0u && p + 1u == T && j + 1u == ad->n_core);
                    ok = exec_hybrid_layer_cpu(&env, ad->core_start + j, slot, &ad->core_lora[j], (int32_t)p_idx, is_fin);
                }
                if (ok) memcpy(sc->lp_m_prev, bc->X, x_bytes);
            }
            if (ok && ad->loop_cd_omega != 0.0f) {
                kont_looped_cd_hidden_f32(sc->lp_m_prev, sc->lp_s_ref, bc->X, B, H,
                                          ad->loop_cd_omega, ad->loop_cd_rms_match);
            }
        }
        for (uint32_t k = 0u; ok && k < n_coda; ++k) {
            uint32_t slot = ad->core_start + ad->max_passes * ad->n_core + k;
            const kont_loop_layer_lora_t *ll = (T > 1u && k < ad->coda_lora_layers) ? &ad->coda_lora[k] : NULL;
            ok = exec_hybrid_layer_cpu(&env, ad->core_end + k, slot, ll, -1, (k + 1u == n_coda));
        }
    }

    const int use_fwht = (m->hadamard_block > 0u && m->hadamard_signs != NULL);
    if (ok && compute_logits == 2) {
        for (uint32_t b = 0u; b < B; ++b) {
            if (bc->want_logits && bc->want_logits[b]) {
                kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, m->rms_final, bc->XB + (size_t)b * H, H, m->rms_eps);
                const float *xf = bc->XB + (size_t)b * H;
                if (use_fwht) {
                    kont_fwht_f32(xf, m->hadamard_signs, sc->lp_x_rot + (size_t)b * H, 1u, H, m->hadamard_block, 0);
                    xf = sc->lp_x_rot + (size_t)b * H;
                }
                kont_cpu_gemm_nt_weight_slice(bc->logits + (size_t)b * V, xf,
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
        if (use_fwht) kont_fwht_f32(bc->XB, m->hadamard_signs, sc->lp_x_rot, B, H, m->hadamard_block, 0);
        kont_cpu_gemm_nt_weight_slice(bc->logits, use_fwht ? sc->lp_x_rot : bc->XB,
                                      m->lm_head, &m->wt_lm_head, 0u, B, V, H);
        for (uint32_t b = 0u; b < B; ++b) {
            bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
        }
    } else if (ok) {
        memset(bc->out_tokens, 0, (size_t)B * sizeof(int32_t));
    }

    return ok ? (int32_t)B : 0;
}

int32_t kont_cpu_hybrid_ssm_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc,
                                       int32_t deterministic_gemm, int32_t compute_logits) {
    return kont_cpu_hybrid_ssm_batch_exec_ex(m, bc, deterministic_gemm, compute_logits, 0u, 0);
}
