/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Bit-Exact SIMD Helpers and Lazy Zero-Churn Scratch Storage for
 * CPU MLA & Sparse MoE (`Kontinuum.Runtime.PortableStateMoeParallel`).
 * Included exclusively by `csrc/core/mla_moe.c`.
 */

#ifndef KONT_MLA_MOE_SCRATCH_H
#define KONT_MLA_MOE_SCRATCH_H

#include "kont_internal.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#if !defined(KONT_CPU_FORCE_SCALAR) && defined(__ARM_NEON)
#include <arm_neon.h>
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
#include <immintrin.h>
#endif

static inline size_t mla_pad16_f32(size_t elems) {
    return (elems + 15u) & ~(size_t)15u;
}

static inline size_t mla_pad64_u8(size_t bytes) {
    return (bytes + 63u) & ~(size_t)63u;
}

static int mla_moe_cpu_opt_enabled(void) {
    const char *v = getenv("KONTINUUM_CPU_MLA_MOE_OPT");
    if (v && strcmp(v, "0") == 0) return 0;
    return 1;
}

static int mla_force_parallel_enabled(void) {
    const char *v = getenv("KONTINUUM_CPU_MLA_FORCE_PARALLEL");
    return (v && strcmp(v, "1") == 0) ? 1 : 0;
}

/* =========================================================================
 * 1. Bit-Exact SIMD Helpers (NEON / AVX2+FMA / C11 Scalar `fmaf`)
 * ========================================================================= */

static inline void mla_dequant_q8_group_f32(const int8_t *qs, float d, float *dst) {
#if !defined(KONT_CPU_FORCE_SCALAR) && defined(__ARM_NEON)
    float32x4_t vd = vdupq_n_f32(d);
    for (uint32_t off = 0u; off < 32u; off += 16u) {
        int8x16_t b = vld1q_s8(qs + off);
        int16x8_t lo16 = vmovl_s8(vget_low_s8(b));
        int16x8_t hi16 = vmovl_s8(vget_high_s8(b));
        vst1q_f32(dst + off +  0u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(lo16))),  vd));
        vst1q_f32(dst + off +  4u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(lo16))), vd));
        vst1q_f32(dst + off +  8u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_low_s16(hi16))),  vd));
        vst1q_f32(dst + off + 12u, vmulq_f32(vcvtq_f32_s32(vmovl_s16(vget_high_s16(hi16))), vd));
    }
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
    __m256 vd = _mm256_set1_ps(d);
    for (uint32_t off = 0u; off < 32u; off += 8u) {
        __m128i b8 = _mm_loadl_epi64((const __m128i *)(qs + off));
        __m256 vf  = _mm256_cvtepi32_ps(_mm256_cvtepi8_epi32(b8));
        _mm256_storeu_ps(dst + off, _mm256_mul_ps(vf, vd));
    }
#else
    for (uint32_t i = 0u; i < 32u; ++i) dst[i] = (float)qs[i] * d;
#endif
}

static inline void mla_axpy_fma_f32(float *dst, const float *src, float scale, uint32_t n) {
    uint32_t i = 0u;
#if !defined(KONT_CPU_FORCE_SCALAR) && defined(__ARM_NEON)
    float32x4_t vs = vdupq_n_f32(scale);
    for (; i + 4u <= n; i += 4u) {
        vst1q_f32(dst + i, vfmaq_f32(vld1q_f32(dst + i), vs, vld1q_f32(src + i)));
    }
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
    __m256 vs = _mm256_set1_ps(scale);
    for (; i + 8u <= n; i += 8u) {
        __m256 vd = _mm256_loadu_ps(dst + i);
        __m256 vx = _mm256_loadu_ps(src + i);
        _mm256_storeu_ps(dst + i, _mm256_fmadd_ps(vs, vx, vd));
    }
#endif
    for (; i < n; ++i) dst[i] = fmaf(scale, src[i], dst[i]);
}

static inline void mla_online_combine_fma_f32(float *dst, const float *src,
                                              float alpha, float beta, uint32_t n) {
    uint32_t i = 0u;
#if !defined(KONT_CPU_FORCE_SCALAR) && defined(__ARM_NEON)
    float32x4_t va = vdupq_n_f32(alpha);
    float32x4_t vb = vdupq_n_f32(beta);
    for (; i + 4u <= n; i += 4u) {
        float32x4_t scaled = vmulq_f32(vld1q_f32(dst + i), va);
        vst1q_f32(dst + i, vfmaq_f32(scaled, vb, vld1q_f32(src + i)));
    }
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
    __m256 va = _mm256_set1_ps(alpha);
    __m256 vb = _mm256_set1_ps(beta);
    for (; i + 8u <= n; i += 8u) {
        __m256 scaled = _mm256_mul_ps(_mm256_loadu_ps(dst + i), va);
        _mm256_storeu_ps(dst + i, _mm256_fmadd_ps(vb, _mm256_loadu_ps(src + i), scaled));
    }
#endif
    for (; i < n; ++i) dst[i] = fmaf(beta, src[i], dst[i] * alpha);
}

static inline void mla_scale_f32(float *dst, float scale, uint32_t n) {
    uint32_t i = 0u;
#if !defined(KONT_CPU_FORCE_SCALAR) && defined(__ARM_NEON)
    float32x4_t vs = vdupq_n_f32(scale);
    for (; i + 4u <= n; i += 4u) vst1q_f32(dst + i, vmulq_f32(vld1q_f32(dst + i), vs));
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
    __m256 vs = _mm256_set1_ps(scale);
    for (; i + 8u <= n; i += 8u) _mm256_storeu_ps(dst + i, _mm256_mul_ps(_mm256_loadu_ps(dst + i), vs));
#endif
    for (; i < n; ++i) dst[i] *= scale;
}

static inline void mla_add_inplace_f32(float *dst, const float *src, size_t n) {
    size_t i = 0u;
#if !defined(KONT_CPU_FORCE_SCALAR) && defined(__ARM_NEON)
    for (; i + 4u <= n; i += 4u) {
        vst1q_f32(dst + i, vaddq_f32(vld1q_f32(dst + i), vld1q_f32(src + i)));
    }
#elif !defined(KONT_CPU_FORCE_SCALAR) && defined(__AVX2__) && defined(__FMA__)
    for (; i + 8u <= n; i += 8u) {
        _mm256_storeu_ps(dst + i, _mm256_add_ps(_mm256_loadu_ps(dst + i), _mm256_loadu_ps(src + i)));
    }
#endif
    for (; i < n; ++i) dst[i] += src[i];
}

/* =========================================================================
 * 2. Lazy Zero-Churn CPU MLA & Sparse MoE Scratch
 * ========================================================================= */

struct kont_mla_moe_cpu_scratch {
    int       has_mla;
    int       has_moe;
    uint32_t  cap_B;
    uint32_t  cap_H;
    uint32_t  cap_n_h;
    uint32_t  cap_q_hd;
    uint32_t  cap_r_kv;
    uint32_t  cap_d_rp;
    uint32_t  cap_d_v;
    uint32_t  cap_L;
    uint32_t  cap_rbuf;
    uint32_t  cap_blocks;
    uint32_t  cap_workers;
    uint32_t  cap_E;
    uint32_t  cap_K;
    uint32_t  cap_max_f;
    size_t    w_qabs_stride;
    size_t    w_lat_stride;
    size_t    w_row_stride;
    size_t    w_bsc_stride;
    size_t    w_bsel_stride;
    size_t    cap_bytes;
    uint32_t  realloc_count;
    float    *q_all;
    float    *ckv_all;
    float    *kpe_all;
    float    *olat_all;
    float    *out_h_all;
    float    *worker_qabs;
    float    *worker_lat;
    float    *worker_row;
    float    *worker_blk_sc;
    uint8_t  *worker_blk_sel;
    float    *probs;
    float    *sels;
    uint8_t  *used;
    uint32_t *top_e;
    float    *top_w;
    uint32_t *counts;
    uint32_t *offsets;
    uint32_t *cursors;
    uint32_t *sorted_b;
    uint32_t *sorted_k;
    float    *x_grp;
    float    *h1;
    float    *h2;
    float    *exp_y;
    float    *out_bk;
};

static void free_mla_moe_scratch_arrays(struct kont_mla_moe_cpu_scratch *sc) {
    free(sc->q_all);          sc->q_all          = NULL;
    free(sc->ckv_all);        sc->ckv_all        = NULL;
    free(sc->kpe_all);        sc->kpe_all        = NULL;
    free(sc->olat_all);       sc->olat_all       = NULL;
    free(sc->out_h_all);      sc->out_h_all      = NULL;
    free(sc->worker_qabs);    sc->worker_qabs    = NULL;
    free(sc->worker_lat);     sc->worker_lat     = NULL;
    free(sc->worker_row);     sc->worker_row     = NULL;
    free(sc->worker_blk_sc);  sc->worker_blk_sc  = NULL;
    free(sc->worker_blk_sel); sc->worker_blk_sel = NULL;
    free(sc->probs);          sc->probs          = NULL;
    free(sc->sels);           sc->sels           = NULL;
    free(sc->used);           sc->used           = NULL;
    free(sc->top_e);          sc->top_e          = NULL;
    free(sc->top_w);          sc->top_w          = NULL;
    free(sc->counts);         sc->counts         = NULL;
    free(sc->offsets);        sc->offsets        = NULL;
    free(sc->cursors);        sc->cursors        = NULL;
    free(sc->sorted_b);       sc->sorted_b       = NULL;
    free(sc->sorted_k);       sc->sorted_k       = NULL;
    free(sc->x_grp);          sc->x_grp          = NULL;
    free(sc->h1);             sc->h1             = NULL;
    free(sc->h2);             sc->h2             = NULL;
    free(sc->exp_y);          sc->exp_y          = NULL;
    free(sc->out_bk);         sc->out_bk         = NULL;
    sc->has_mla = 0;
    sc->has_moe = 0;
    sc->cap_bytes = 0u;
}

void kont_mla_moe_cpu_scratch_destroy(struct kont_mla_moe_cpu_scratch *sc) {
    if (!sc) return;
    free_mla_moe_scratch_arrays(sc);
    free(sc);
}

size_t kont_batch_ctx_mla_moe_cpu_scratch_bytes(const kont_batch_ctx_t *bc) {
    return (bc && bc->mla_moe_cpu_scratch) ? bc->mla_moe_cpu_scratch->cap_bytes : 0u;
}

uint32_t kont_batch_ctx_mla_moe_cpu_scratch_reallocs(const kont_batch_ctx_t *bc) {
    return (bc && bc->mla_moe_cpu_scratch) ? bc->mla_moe_cpu_scratch->realloc_count : 0u;
}

static int ensure_mla_moe_scratch_storage(struct kont_mla_moe_cpu_scratch *sc,
                                          const kont_batch_ctx_t *bc,
                                          const kont_model_t *m,
                                          uint32_t B, uint32_t max_blocks,
                                          int need_mla, int need_moe) {
    const uint32_t want_B   = (bc && bc->max_batch > B) ? bc->max_batch : B;
    const uint32_t H        = m->hidden_dim;
    const int      want_mla = (need_mla || m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT) ? 1 : 0;
    const int      want_moe = (need_moe || m->n_routed_experts > 0u) ? 1 : 0;

    const uint32_t n_h      = m->n_heads;
    const uint32_t r_kv     = m->mla_kv_lora_rank;
    const uint32_t d_np     = m->mla_qk_nope_dim;
    const uint32_t d_rp     = m->mla_qk_rope_dim;
    const uint32_t d_v      = m->mla_v_head_dim;
    const uint32_t q_hd     = d_np + d_rp;
    const uint32_t L        = m->mla_latent_dim;
    const uint32_t rbuf_sz  = (H > r_kv) ? H : (r_kv > 0u ? r_kv : 1u);
    uint32_t seq_blks = (bc && bc->max_seq_len > 0u && m->tokens_per_block > 0u)
        ? ((bc->max_seq_len + m->tokens_per_block - 1u) / m->tokens_per_block) : 1u;
    const uint32_t want_blk = (max_blocks > seq_blks) ? max_blocks : seq_blks;
    uint32_t n_workers = kont_cpu_pool_thread_count();
    if (n_workers < 1u) n_workers = 1u;

    const uint32_t E        = m->n_routed_experts;
    const uint32_t K        = m->n_experts_per_tok;
    const uint32_t F        = m->moe_ffn_dim;
    const uint32_t SF       = m->shared_ffn_dim;
    const uint32_t max_f    = (F > SF) ? F : (SF > 0u ? SF : 1u);

    const int mla_ok = !want_mla ||
        (sc->has_mla && sc->cap_B >= want_B && sc->cap_n_h >= n_h && sc->cap_q_hd >= q_hd &&
         sc->cap_r_kv >= r_kv && sc->cap_d_rp >= d_rp && sc->cap_d_v >= d_v &&
         sc->cap_L >= L && sc->cap_rbuf >= rbuf_sz && sc->cap_blocks >= want_blk &&
         sc->cap_workers >= n_workers);
    const int moe_ok = !want_moe ||
        (sc->has_moe && sc->cap_B >= want_B && sc->cap_H >= H &&
         sc->cap_E >= E && sc->cap_K >= K && sc->cap_max_f >= max_f);
    if (mla_ok && moe_ok) return 1;

    const int alloc_mla = want_mla || sc->has_mla;
    const int alloc_moe = want_moe || sc->has_moe;
    const uint32_t c_B     = (want_B > sc->cap_B) ? want_B : sc->cap_B;
    const uint32_t c_H     = (H > sc->cap_H) ? H : sc->cap_H;
    const uint32_t c_nh    = (n_h > sc->cap_n_h) ? n_h : sc->cap_n_h;
    const uint32_t c_qhd   = (q_hd > sc->cap_q_hd) ? q_hd : sc->cap_q_hd;
    const uint32_t c_rkv   = (r_kv > sc->cap_r_kv) ? r_kv : sc->cap_r_kv;
    const uint32_t c_drp   = (d_rp > sc->cap_d_rp) ? d_rp : sc->cap_d_rp;
    const uint32_t c_dv    = (d_v > sc->cap_d_v) ? d_v : sc->cap_d_v;
    const uint32_t c_L     = (L > sc->cap_L) ? L : sc->cap_L;
    const uint32_t c_rbuf  = (rbuf_sz > sc->cap_rbuf) ? rbuf_sz : sc->cap_rbuf;
    const uint32_t c_blk   = (want_blk > sc->cap_blocks) ? want_blk : sc->cap_blocks;
    const uint32_t c_w     = (n_workers > sc->cap_workers) ? n_workers : sc->cap_workers;
    const uint32_t c_E     = (E > sc->cap_E) ? E : sc->cap_E;
    const uint32_t c_K     = (K > sc->cap_K) ? K : sc->cap_K;
    const uint32_t c_max_f = (max_f > sc->cap_max_f) ? max_f : sc->cap_max_f;

    free_mla_moe_scratch_arrays(sc);
    size_t bytes = 0u;

    if (alloc_mla) {
        size_t rkv_nz = (c_rkv > 0u) ? (size_t)c_rkv : 1u;
        size_t drp_nz = (c_drp > 0u) ? (size_t)c_drp : 1u;
        size_t dv_nz  = (c_dv  > 0u) ? (size_t)c_dv  : 1u;
        size_t l_nz   = (c_L   > 0u) ? (size_t)c_L   : 1u;
        size_t q_cnt  = (size_t)c_B * c_nh * (c_qhd > 0u ? c_qhd : 1u);
        size_t w_qabs_s = mla_pad16_f32(rkv_nz);
        size_t w_lat_s  = mla_pad16_f32(l_nz);
        size_t w_row_s  = mla_pad16_f32(c_rbuf > 0u ? c_rbuf : 1u);
        size_t w_bsc_s  = mla_pad16_f32(c_blk > 0u ? c_blk : 1u);
        size_t w_bsel_s = mla_pad64_u8(c_blk > 0u ? c_blk : 1u);

        sc->q_all          = kont_alloc_aligned_f32(q_cnt);
        sc->ckv_all        = kont_alloc_aligned_f32((size_t)c_B * rkv_nz);
        sc->kpe_all        = kont_alloc_aligned_f32((size_t)c_B * drp_nz);
        sc->olat_all       = kont_alloc_aligned_f32((size_t)c_nh * c_B * rkv_nz);
        sc->out_h_all      = kont_alloc_aligned_f32((size_t)c_B * dv_nz);
        sc->worker_qabs    = kont_alloc_aligned_f32((size_t)c_w * w_qabs_s);
        sc->worker_lat     = kont_alloc_aligned_f32((size_t)c_w * w_lat_s);
        sc->worker_row     = kont_alloc_aligned_f32((size_t)c_w * w_row_s);
        sc->worker_blk_sc  = kont_alloc_aligned_f32((size_t)c_w * w_bsc_s);
        sc->worker_blk_sel = kont_alloc_aligned_u8((size_t)c_w * w_bsel_s);
        if (!sc->q_all || !sc->ckv_all || !sc->kpe_all || !sc->olat_all || !sc->out_h_all ||
            !sc->worker_qabs || !sc->worker_lat || !sc->worker_row ||
            !sc->worker_blk_sc || !sc->worker_blk_sel) {
            free_mla_moe_scratch_arrays(sc);
            return 0;
        }
        sc->w_qabs_stride = w_qabs_s;
        sc->w_lat_stride  = w_lat_s;
        sc->w_row_stride  = w_row_s;
        sc->w_bsc_stride  = w_bsc_s;
        sc->w_bsel_stride = w_bsel_s;
        sc->has_mla = 1;
        bytes += (q_cnt + (size_t)c_B * (rkv_nz + drp_nz + dv_nz) + (size_t)c_nh * c_B * rkv_nz +
                  (size_t)c_w * (w_qabs_s + w_lat_s + w_row_s + w_bsc_s)) * sizeof(float) +
                 (size_t)c_w * w_bsel_s;
    }

    if (alloc_moe) {
        size_t e_nz   = (c_E > 0u) ? (size_t)c_E : 1u;
        size_t slots  = (size_t)c_B * ((c_K > 0u) ? c_K : 1u);
        size_t h_nz   = (c_H > 0u) ? (size_t)c_H : 1u;
        size_t mf_nz  = (c_max_f > 0u) ? (size_t)c_max_f : 1u;

        sc->probs    = kont_alloc_aligned_f32((size_t)c_B * e_nz);
        sc->sels     = kont_alloc_aligned_f32(e_nz);
        sc->used     = kont_alloc_aligned_u8(e_nz);
        sc->top_e    = (uint32_t *)calloc(slots, sizeof(uint32_t));
        sc->top_w    = kont_alloc_aligned_f32(slots);
        sc->counts   = (uint32_t *)calloc(e_nz, sizeof(uint32_t));
        sc->offsets  = (uint32_t *)calloc(e_nz, sizeof(uint32_t));
        sc->cursors  = (uint32_t *)calloc(e_nz, sizeof(uint32_t));
        sc->sorted_b = (uint32_t *)calloc(slots, sizeof(uint32_t));
        sc->sorted_k = (uint32_t *)calloc(slots, sizeof(uint32_t));
        sc->x_grp    = kont_alloc_aligned_f32((size_t)c_B * h_nz);
        sc->h1       = kont_alloc_aligned_f32((size_t)c_B * mf_nz);
        sc->h2       = kont_alloc_aligned_f32((size_t)c_B * mf_nz);
        sc->exp_y    = kont_alloc_aligned_f32((size_t)c_B * h_nz);
        sc->out_bk   = kont_alloc_aligned_f32(slots * h_nz);
        if (!sc->probs || !sc->sels || !sc->used || !sc->top_e || !sc->top_w ||
            !sc->counts || !sc->offsets || !sc->cursors || !sc->sorted_b || !sc->sorted_k ||
            !sc->x_grp || !sc->h1 || !sc->h2 || !sc->exp_y || !sc->out_bk) {
            free_mla_moe_scratch_arrays(sc);
            return 0;
        }
        sc->has_moe = 1;
        bytes += ((size_t)c_B * e_nz + e_nz + slots + 2u * (size_t)c_B * h_nz +
                  2u * (size_t)c_B * mf_nz + slots * h_nz) * sizeof(float) +
                 (3u * e_nz + 3u * slots) * sizeof(uint32_t) + e_nz;
    }

    sc->cap_B = c_B; sc->cap_H = c_H; sc->cap_n_h = c_nh; sc->cap_q_hd = c_qhd;
    sc->cap_r_kv = c_rkv; sc->cap_d_rp = c_drp; sc->cap_d_v = c_dv; sc->cap_L = c_L;
    sc->cap_rbuf = c_rbuf; sc->cap_blocks = c_blk; sc->cap_workers = c_w;
    sc->cap_E = c_E; sc->cap_K = c_K; sc->cap_max_f = c_max_f;
    sc->cap_bytes = bytes;
    sc->realloc_count++;
    return 1;
}

static struct kont_mla_moe_cpu_scratch *ensure_bc_mla_moe_scratch(kont_batch_ctx_t *bc,
                                                                  const kont_model_t *m,
                                                                  uint32_t B, uint32_t max_blocks,
                                                                  int need_mla, int need_moe) {
    struct kont_mla_moe_cpu_scratch *sc = bc->mla_moe_cpu_scratch;
    if (!sc) {
        sc = (struct kont_mla_moe_cpu_scratch *)calloc(1u, sizeof(*sc));
        if (!sc) return NULL;
        bc->mla_moe_cpu_scratch = sc;
    }
    if (!ensure_mla_moe_scratch_storage(sc, bc, m, B, max_blocks, need_mla, need_moe)) return NULL;
    return sc;
}

#endif /* KONT_MLA_MOE_SCRATCH_H */
