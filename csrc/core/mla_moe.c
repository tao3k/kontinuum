/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 Zero-Churn Parallel SIMD Runtime Engine for MLA & Sparse MoE
 * (`Kontinuum.Runtime.PortableStateMoeParallel`):
 *   - Multi-Head Latent Attention (MLA, `KONT_STATE_MLA_LATENT`) with Weight
 *     Absorption across `F32` / `F16` / Split-SoA `Q8_0` KV slabs.
 *   - Dynamic Sparse Attention (DSA) Top-K Latent Block Selection with
 *     deterministic sink-block (0) + active-tail retention.
 *   - Two-phase deadlock-free parallel MLA execution:
 *       Phase A: disjoint `(b, h)` task-parallel dispatch on the persistent
 *                POSIX CPU pool (`B * n_heads` tasks, 64B-padded worker scratch,
 *                zero nested thread-pool calls).
 *       Phase B: batched per-head `W_uv` GEMM across all `B` rows simultaneously
 *                (eliminates `B`-way redundant `W_uv` weight streaming).
 *   - Bit-exact ARM64 NEON / x86-64 AVX2+FMA / C11 `fmaf` Scalar helpers for
 *     Q8_0 latent load, `q_abs` FMA accumulation, online softmax value combine,
 *     and canonical ascending-rank MoE reduction (`memcmp == 0` across ISA,
 *     thread count, and `KONTINUUM_CPU_MLA_MOE_OPT=0/1`).
 *   - Lazy per-context zero-churn scratch on `kont_batch_ctx_t` (`0` bytes on
 *     Metal/CUDA; `realloc_count == 1` in steady state; zero per-layer `calloc/free`).
 */

#include "kont_internal.h"

#include <float.h>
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
    /* MLA batch & 64B-padded per-worker scratch */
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
    /* MoE routing & grouped GEMM scratch */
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

/* =========================================================================
 * 3. Deterministic RMSNorm, RoPE, and Latent KV Slab Scatter & Load
 * ========================================================================= */

void kont_mla_det_rmsnorm_f32(const float *x, const float *w, float *out, uint32_t n, float eps) {
    float ss = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) ss += x[i] * x[i];
    float inv = 1.0f / sqrtf(ss / (float)n + eps);
    for (uint32_t i = 0u; i < n; ++i) out[i] = x[i] * inv * w[i];
}

void kont_mla_apply_rope_single_head(float *v, uint32_t dim, uint32_t pos, float theta, uint32_t neox) {
    uint32_t half = dim / 2u;
    for (uint32_t p = 0u; p < half; ++p) {
        float freq = 1.0f / powf(theta, (2.0f * (float)p) / (float)dim);
        float ang  = (float)pos * freq;
        float c = cosf(ang), s = sinf(ang);
        uint32_t i0 = neox ? p : (2u * p);
        uint32_t i1 = neox ? (p + half) : (2u * p + 1u);
        float x0 = v[i0], x1 = v[i1];
        v[i0] = x0 * c - x1 * s;
        v[i1] = x0 * s + x1 * c;
    }
}

static inline uint8_t *mla_slab_slot_ptr(const kont_model_t *m, const kont_arena_t *arena,
                                         int32_t block_id, uint32_t layer, uint32_t slot) {
    uint32_t kv_dt = kont_model_kv_dtype(m);
    size_t slot_b = (size_t)kont_mla_slot_bytes(m->mla_latent_dim, kv_dt);
    size_t layer_stride = (size_t)m->tokens_per_block * slot_b;
    return arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block
           + (size_t)layer * layer_stride + (size_t)slot * slot_b;
}

void kont_mla_store_latent_slot(const kont_model_t *m, const kont_arena_t *arena,
                                int32_t block_id, uint32_t layer, uint32_t slot,
                                const float *latent_vec) {
    uint32_t L = m->mla_latent_dim;
    uint32_t kv_dt = kont_model_kv_dtype(m);
    uint8_t *sp = mla_slab_slot_ptr(m, arena, block_id, layer, slot);
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        int8_t *qs = (int8_t *)sp;
        uint16_t *sc = (uint16_t *)(sp + (size_t)L);
        uint32_t ng = L >> 5u;
        for (uint32_t g = 0u; g < ng; ++g) {
            const float *src = latent_vec + (size_t)g * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(src[i]);
                if (a > amax) amax = a;
            }
            float d = amax / 127.0f;
            uint16_t dh = kont_pack_f16(d);
            sc[g] = dh;
            float df = kont_f16_to_f32(dh);
            float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                int q = (int)lrintf(src[i] * inv);
                if (q > 127) q = 127;
                if (q < -127) q = -127;
                qs[(size_t)g * 32u + i] = (int8_t)q;
            }
        }
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        uint16_t *dst = (uint16_t *)sp;
        for (uint32_t i = 0u; i < L; ++i) dst[i] = kont_pack_f16(latent_vec[i]);
    } else {
        memcpy(sp, latent_vec, (size_t)L * sizeof(float));
    }
}

void kont_mla_load_latent_slot(const kont_model_t *m, const kont_arena_t *arena,
                               int32_t block_id, uint32_t layer, uint32_t slot,
                               float *out_vec) {
    uint32_t L = m->mla_latent_dim;
    uint32_t kv_dt = kont_model_kv_dtype(m);
    const uint8_t *sp = mla_slab_slot_ptr(m, arena, block_id, layer, slot);
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        const int8_t *qs = (const int8_t *)sp;
        const uint16_t *sc = (const uint16_t *)(sp + (size_t)L);
        uint32_t ng = L >> 5u;
        for (uint32_t g = 0u; g < ng; ++g) {
            mla_dequant_q8_group_f32(qs + (size_t)g * 32u, kont_f16_to_f32(sc[g]),
                                     out_vec + (size_t)g * 32u);
        }
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        const uint16_t *src = (const uint16_t *)sp;
        for (uint32_t i = 0u; i < L; ++i) out_vec[i] = kont_f16_to_f32(src[i]);
    } else {
        memcpy(out_vec, sp, (size_t)L * sizeof(float));
    }
}

/* =========================================================================
 * 4. Weight-Absorbed Dense & DSA Sparse-MLA Attention (2-Phase Parallel)
 * ========================================================================= */

static void mla_attend_single_head_latent(const kont_model_t *m, const kont_layer_weights_t *lw,
                                          const kont_seq_t *seq, uint32_t layer, uint32_t pos,
                                          uint32_t h, const float *q_row, float *olat_out,
                                          float *tmp_qabs, float *tmp_lat, float *row_buf,
                                          float *blk_scores, uint8_t *blk_sel) {
    const uint32_t r_kv     = m->mla_kv_lora_rank;
    const uint32_t d_np     = m->mla_qk_nope_dim;
    const uint32_t d_rp     = m->mla_qk_rope_dim;
    const uint32_t q_hd     = d_np + d_rp;
    const uint32_t tpb      = m->tokens_per_block;
    const uint32_t n_blocks = (pos / tpb) + 1u;
    const uint32_t k_blk    = m->mla_sparse_topk_blocks;
    const int      sparse   = (k_blk >= 2u && n_blocks > k_blk) ? 1 : 0;
    const float    inv_sq   = 1.0f / sqrtf((float)q_hd);

    const float *q_nope = q_row + (size_t)h * q_hd;
    const float *q_pe   = q_nope + d_np;

    memset(tmp_qabs, 0, (size_t)r_kv * sizeof(float));
    memset(olat_out, 0, (size_t)r_kv * sizeof(float));
    for (uint32_t d = 0u; d < d_np; ++d) {
        const float qd = q_nope[d];
        if (lw->wt_mla_uk.data) {
            kont_cpu_dequant_wt_row(&lw->wt_mla_uk, h * d_np + d, row_buf, r_kv);
            mla_axpy_fma_f32(tmp_qabs, row_buf, qd, r_kv);
        } else {
            const float *wr = lw->mla_w_uk + (size_t)(h * d_np + d) * r_kv;
            mla_axpy_fma_f32(tmp_qabs, wr, qd, r_kv);
        }
    }

    if (sparse) {
        memset(blk_sel, 0, (size_t)n_blocks);
        blk_sel[0u] = 1u;
        blk_sel[n_blocks - 1u] = 1u;
        for (uint32_t blk = 1u; blk + 1u < n_blocks; ++blk) {
            kont_mla_load_latent_slot(m, seq->arena, seq->block_ids[blk], layer, 0u, tmp_lat);
            blk_scores[blk] = (kont_cpu_dot_f32_0ulp(tmp_qabs, tmp_lat, r_kv) +
                               kont_cpu_dot_f32_0ulp(q_pe, tmp_lat + r_kv, d_rp)) * inv_sq;
        }
        for (uint32_t pick = 0u; pick < k_blk - 2u; ++pick) {
            uint32_t best_b = 1u;
            float best_s = -FLT_MAX;
            int found = 0;
            for (uint32_t blk = 1u; blk + 1u < n_blocks; ++blk) {
                if (blk_sel[blk]) continue;
                float sc = blk_scores[blk];
                if (!found || sc > best_s || (sc == best_s && blk < best_b)) {
                    best_s = sc;
                    best_b = blk;
                    found = 1;
                }
            }
            if (found) blk_sel[best_b] = 1u;
        }
    }

    float m_max = -FLT_MAX;
    float l_sum = 0.0f;
    int first = 1;
    for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
        if (sparse && !blk_sel[blk]) continue;
        int32_t bid = seq->block_ids[blk];
        uint32_t sl_end = (blk + 1u == n_blocks) ? ((pos % tpb) + 1u) : tpb;
        for (uint32_t sl = 0u; sl < sl_end; ++sl) {
            kont_mla_load_latent_slot(m, seq->arena, bid, layer, sl, tmp_lat);
            float sc = (kont_cpu_dot_f32_0ulp(tmp_qabs, tmp_lat, r_kv) +
                        kont_cpu_dot_f32_0ulp(q_pe, tmp_lat + r_kv, d_rp)) * inv_sq;
            float new_m = first ? sc : ((sc > m_max) ? sc : m_max);
            float alpha = first ? 0.0f : expf(m_max - new_m);
            float beta  = expf(sc - new_m);
            l_sum = l_sum * alpha + beta;
            mla_online_combine_fma_f32(olat_out, tmp_lat, alpha, beta, r_kv);
            m_max = new_m;
            first = 0;
        }
    }
    float inv_l = (l_sum > 0.0f) ? (1.0f / l_sum) : 0.0f;
    mla_scale_f32(olat_out, inv_l, r_kv);
}

void kont_mla_attend_row_absorbed(const kont_model_t *m, const kont_layer_weights_t *lw,
                                  const kont_seq_t *seq, uint32_t layer, uint32_t pos,
                                  const float *q_row, float *out_row,
                                  float *tmp_qabs, float *tmp_lat, float *tmp_olat,
                                  float *row_buf, float *blk_scores, uint8_t *blk_sel) {
    const uint32_t n_h  = m->n_heads;
    const uint32_t r_kv = m->mla_kv_lora_rank;
    const uint32_t d_v  = m->mla_v_head_dim;
    for (uint32_t h = 0u; h < n_h; ++h) {
        mla_attend_single_head_latent(m, lw, seq, layer, pos, h, q_row, tmp_olat,
                                      tmp_qabs, tmp_lat, row_buf, blk_scores, blk_sel);
        kont_cpu_gemm_nt_weight_slice(out_row + (size_t)h * d_v, tmp_olat,
                                      lw->mla_w_uv, &lw->wt_mla_uv, h * d_v, 1u, d_v, r_kv);
    }
}

typedef struct {
    const kont_model_t              *m;
    const kont_layer_weights_t      *lw;
    const kont_batch_ctx_t          *bc;
    struct kont_mla_moe_cpu_scratch *sc;
    uint32_t                         layer;
    uint32_t                         B;
} mla_attend_task_arg_t;

static void mla_attend_parallel_worker(void *varg, uint32_t worker_id,
                                       uint32_t task_lo, uint32_t task_hi) {
    const mla_attend_task_arg_t *a = (const mla_attend_task_arg_t *)varg;
    const kont_model_t *m = a->m;
    struct kont_mla_moe_cpu_scratch *sc = a->sc;
    const uint32_t n_h  = m->n_heads;
    const uint32_t r_kv = m->mla_kv_lora_rank;
    const uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
    const uint32_t B    = a->B;

    float   *tmp_qabs = sc->worker_qabs    + (size_t)worker_id * sc->w_qabs_stride;
    float   *tmp_lat  = sc->worker_lat     + (size_t)worker_id * sc->w_lat_stride;
    float   *row_buf  = sc->worker_row     + (size_t)worker_id * sc->w_row_stride;
    float   *blk_sc   = sc->worker_blk_sc  + (size_t)worker_id * sc->w_bsc_stride;
    uint8_t *blk_sel  = sc->worker_blk_sel + (size_t)worker_id * sc->w_bsel_stride;

    for (uint32_t t = task_lo; t < task_hi; ++t) {
        uint32_t b = t / n_h;
        uint32_t h = t % n_h;
        float *olat_dst = sc->olat_all + (size_t)(h * B + b) * r_kv;
        mla_attend_single_head_latent(m, a->lw, a->bc->seqs[b], a->layer, a->bc->positions[b],
                                      h, sc->q_all + (size_t)b * n_h * q_hd, olat_dst,
                                      tmp_qabs, tmp_lat, row_buf, blk_sc, blk_sel);
    }
}

/* =========================================================================
 * 5. Zero-Churn 0-ULP Expert-Grouped Multi-Thread SIMD Sparse MoE FFN
 * ========================================================================= */

int32_t kont_cpu_moe_ffn_batch_ctx(kont_batch_ctx_t *bc, const kont_model_t *m,
                                   const kont_layer_weights_t *lw,
                                   const float *X_in, float *Y_out, uint32_t B) {
    if (!m || !lw || !X_in || !Y_out || B == 0u || m->n_routed_experts == 0u) return 0;
    const uint32_t H     = m->hidden_dim;
    const uint32_t E     = m->n_routed_experts;
    const uint32_t K     = m->n_experts_per_tok;
    const uint32_t F     = m->moe_ffn_dim;
    const uint32_t SF    = m->shared_ffn_dim;
    const uint32_t slots = B * K;

    const int use_persistent = (bc != NULL && mla_moe_cpu_opt_enabled()) ? 1 : 0;
    struct kont_mla_moe_cpu_scratch local_sc;
    memset(&local_sc, 0, sizeof(local_sc));
    struct kont_mla_moe_cpu_scratch *sc = NULL;
    if (use_persistent) {
        sc = ensure_bc_mla_moe_scratch(bc, m, B, 1u, 0, 1);
    } else if (ensure_mla_moe_scratch_storage(&local_sc, NULL, m, B, 1u, 0, 1)) {
        sc = &local_sc;
    }
    if (!sc) return 0;

    float    *probs    = sc->probs;
    float    *sels     = sc->sels;
    uint8_t  *used     = sc->used;
    uint32_t *top_e    = sc->top_e;
    float    *top_w    = sc->top_w;
    uint32_t *counts   = sc->counts;
    uint32_t *offsets  = sc->offsets;
    uint32_t *cursors  = sc->cursors;
    uint32_t *sorted_b = sc->sorted_b;
    uint32_t *sorted_k = sc->sorted_k;
    float    *x_grp    = sc->x_grp;
    float    *h1       = sc->h1;
    float    *h2       = sc->h2;
    float    *exp_y    = sc->exp_y;
    float    *out_bk   = sc->out_bk;

    memset(counts, 0, (size_t)E * sizeof(uint32_t));

    /* 1. Batched SIMD router logits [B, E] */
    kont_cpu_gemm_nt_weight_slice(probs, X_in, lw->moe_router, &lw->wt_moe_router, 0u, B, E, H);

    /* 2. Per-token activation + canonical tie-broken Top-K */
    for (uint32_t b = 0u; b < B; ++b) {
        float *pb = probs + (size_t)b * E;
        if (m->moe_routing_kind == (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) {
            for (uint32_t e = 0u; e < E; ++e) {
                float pr = 1.0f / (1.0f + expf(-pb[e]));
                float bias = lw->moe_router_bias ? lw->moe_router_bias[e] : 0.0f;
                pb[e]   = pr;
                sels[e] = pr + bias;
            }
        } else {
            float max_r = -FLT_MAX;
            for (uint32_t e = 0u; e < E; ++e) if (pb[e] > max_r) max_r = pb[e];
            float sum_r = 0.0f;
            for (uint32_t e = 0u; e < E; ++e) { pb[e] = expf(pb[e] - max_r); sum_r += pb[e]; }
            float inv_r = 1.0f / sum_r;
            for (uint32_t e = 0u; e < E; ++e) { pb[e] *= inv_r; sels[e] = pb[e]; }
        }
        memset(used, 0, (size_t)E);
        float top_sum = 0.0f;
        for (uint32_t k = 0u; k < K; ++k) {
            uint32_t best_e = 0u;
            float best_s = -FLT_MAX;
            int found = 0;
            for (uint32_t e = 0u; e < E; ++e) {
                if (used[e]) continue;
                float s = sels[e];
                if (!found || s > best_s || (s == best_s && e < best_e)) {
                    best_s = s; best_e = e; found = 1;
                }
            }
            used[best_e] = 1u;
            top_e[(size_t)b * K + k] = best_e;
            top_w[(size_t)b * K + k] = pb[best_e];
            counts[best_e]++;
            top_sum += pb[best_e];
        }
        if (m->moe_norm_topk_prob && top_sum > 0.0f) {
            float inv_t = 1.0f / top_sum;
            for (uint32_t k = 0u; k < K; ++k) top_w[(size_t)b * K + k] *= inv_t;
        }
    }

    /* 3. Group routed (b, k) slots by active expert e -> batched 4-row L1-tiled SIMD */
    uint32_t off = 0u;
    for (uint32_t e = 0u; e < E; ++e) {
        offsets[e] = off;
        cursors[e] = off;
        off += counts[e];
    }
    for (uint32_t s = 0u; s < slots; ++s) {
        uint32_t e = top_e[s];
        uint32_t dst = cursors[e]++;
        sorted_b[dst] = s / K;
        sorted_k[dst] = s % K;
    }

    for (uint32_t e = 0u; e < E; ++e) {
        uint32_t cnt = counts[e];
        if (cnt == 0u) continue;
        uint32_t st = offsets[e];
        for (uint32_t i = 0u; i < cnt; ++i) {
            memcpy(x_grp + (size_t)i * H, X_in + (size_t)sorted_b[st + i] * H, (size_t)H * sizeof(float));
        }
        kont_cpu_gemm_nt_weight_slice(h1, x_grp, lw->moe_w_gate, &lw->wt_moe_gate, e * F, cnt, F, H);
        kont_cpu_gemm_nt_weight_slice(h2, x_grp, lw->moe_w_up,   &lw->wt_moe_up,   e * F, cnt, F, H);
        size_t total_f = (size_t)cnt * F;
        for (size_t i = 0u; i < total_f; ++i) {
            float g = h1[i];
            h1[i] = (g / (1.0f + expf(-g))) * h2[i];
        }
        kont_cpu_gemm_nt_weight_slice(exp_y, h1, lw->moe_w_down, &lw->wt_moe_down, e * H, cnt, H, F);
        for (uint32_t i = 0u; i < cnt; ++i) {
            size_t bk = (size_t)sorted_b[st + i] * K + sorted_k[st + i];
            memcpy(out_bk + bk * H, exp_y + (size_t)i * H, (size_t)H * sizeof(float));
        }
    }

    /* 4. Canonical ascending rank-order SIMD FMA reduction k = 0..K-1 (0-ULP batch invariance) */
    for (uint32_t b = 0u; b < B; ++b) {
        float *yb = Y_out + (size_t)b * H;
        memset(yb, 0, (size_t)H * sizeof(float));
        for (uint32_t k = 0u; k < K; ++k) {
            float w = top_w[(size_t)b * K + k];
            const float *src = out_bk + ((size_t)b * K + k) * H;
            mla_axpy_fma_f32(yb, src, w, H);
        }
    }

    /* 5. Optional always-on Shared Expert (batched SIMD across all B tokens) */
    if (SF > 0u &&
        ((lw->moe_sh_gate && lw->moe_sh_up && lw->moe_sh_down) ||
         (lw->wt_moe_sh_gate.data && lw->wt_moe_sh_up.data && lw->wt_moe_sh_down.data))) {
        kont_cpu_gemm_nt_weight_slice(h1, X_in, lw->moe_sh_gate, &lw->wt_moe_sh_gate, 0u, B, SF, H);
        kont_cpu_gemm_nt_weight_slice(h2, X_in, lw->moe_sh_up,   &lw->wt_moe_sh_up,   0u, B, SF, H);
        size_t total_sf = (size_t)B * SF;
        for (size_t i = 0u; i < total_sf; ++i) {
            float g = h1[i];
            h1[i] = (g / (1.0f + expf(-g))) * h2[i];
        }
        kont_cpu_gemm_nt_weight_slice(exp_y, h1, lw->moe_sh_down, &lw->wt_moe_sh_down, 0u, B, H, SF);
        mla_add_inplace_f32(Y_out, exp_y, (size_t)B * H);
    }

    if (!use_persistent) free_mla_moe_scratch_arrays(&local_sc);
    return 1;
}

int32_t kont_cpu_moe_ffn_batch(const kont_model_t *m, const kont_layer_weights_t *lw,
                               const float *X_in, float *Y_out, uint32_t B) {
    return kont_cpu_moe_ffn_batch_ctx(NULL, m, lw, X_in, Y_out, B);
}

/* =========================================================================
 * 6. Complete 0-ULP Zero-Churn Parallel SIMD CPU Batch Forward Pass for MLA
 * ========================================================================= */

int32_t kont_cpu_mla_moe_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc,
                                    int32_t deterministic_gemm, int32_t compute_logits) {
    (void)deterministic_gemm;
    if (!m || !bc || bc->cur_batch == 0u || bc->cur_batch > bc->max_batch) return 0;
    if (!kont_batch_ctx_ensure_cpu_scratch(bc, m, compute_logits != 0)) return 0;

    const uint32_t B    = bc->cur_batch;
    const uint32_t H    = m->hidden_dim;
    const uint32_t V    = m->vocab_size;
    const uint32_t n_h  = m->n_heads;
    const uint32_t r_kv = m->mla_kv_lora_rank;
    const uint32_t d_np = m->mla_qk_nope_dim;
    const uint32_t d_rp = m->mla_qk_rope_dim;
    const uint32_t d_v  = m->mla_v_head_dim;
    const uint32_t q_hd = d_np + d_rp;
    const uint32_t F    = m->ffn_dim;

    uint32_t max_blocks = 1u;
    uint32_t max_pos = 0u;
    for (uint32_t b = 0u; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t pos = bc->positions[b];
        if (pos > max_pos) max_pos = pos;
        uint32_t blk_idx = pos / m->tokens_per_block;
        if (blk_idx + 1u > max_blocks) max_blocks = blk_idx + 1u;
        if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        float *xrow = bc->X + (size_t)b * H;
        if (m->wt_tok_embed.data) {
            kont_cpu_dequant_wt_row(&m->wt_tok_embed, (uint32_t)tid, xrow, H);
        } else {
            memcpy(xrow, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
        }
    }

    const int opt_on = mla_moe_cpu_opt_enabled();
    const int force_par = mla_force_parallel_enabled();
    struct kont_mla_moe_cpu_scratch local_sc;
    memset(&local_sc, 0, sizeof(local_sc));
    struct kont_mla_moe_cpu_scratch *sc = NULL;
    if (opt_on) {
        sc = ensure_bc_mla_moe_scratch(bc, m, B, max_blocks, 1, m->n_routed_experts > 0u ? 1 : 0);
    } else if (ensure_mla_moe_scratch_storage(&local_sc, NULL, m, B, max_blocks, 1, 0)) {
        sc = &local_sc;
    }
    if (!sc) return 0;

    float *q_all    = sc->q_all;
    float *ckv_all  = sc->ckv_all;
    float *kpe_all  = sc->kpe_all;
    float *tmp_lat0 = sc->worker_lat;

    int ok = 1;
    for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];

        /* 1. Attention RMSNorm + Batched SIMD W_q, W_dkv, W_kr */
        for (uint32_t b = 0u; b < B; ++b) {
            kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, lw->rms_att,
                                     bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        kont_cpu_gemm_nt_weight_slice(q_all,   bc->XB, lw->mla_w_q,   &lw->wt_mla_q,   0u, B, n_h * q_hd, H);
        kont_cpu_gemm_nt_weight_slice(ckv_all, bc->XB, lw->mla_w_dkv, &lw->wt_mla_dkv, 0u, B, r_kv,       H);
        kont_cpu_gemm_nt_weight_slice(kpe_all, bc->XB, lw->mla_w_kr,  &lw->wt_mla_kr,  0u, B, d_rp,       H);

        for (uint32_t b = 0u; b < B; ++b) {
            uint32_t pos = bc->positions[b];
            kont_seq_t *seq = bc->seqs[b];
            float *qb = q_all + (size_t)b * n_h * q_hd;
            for (uint32_t h = 0u; h < n_h; ++h) {
                kont_mla_apply_rope_single_head(qb + (size_t)h * q_hd + d_np, d_rp, pos, m->rope_theta, m->rope_neox);
            }
            kont_mla_det_rmsnorm_f32(ckv_all + (size_t)b * r_kv, lw->mla_kv_norm, tmp_lat0, r_kv, m->rms_eps);
            memcpy(tmp_lat0 + r_kv, kpe_all + (size_t)b * d_rp, (size_t)d_rp * sizeof(float));
            kont_mla_apply_rope_single_head(tmp_lat0 + r_kv, d_rp, pos, m->rope_theta, m->rope_neox);

            int32_t dst_blk = seq->block_ids[pos / m->tokens_per_block];
            uint32_t blk_sl = pos % m->tokens_per_block;
            kont_mla_store_latent_slot(m, seq->arena, dst_blk, l, blk_sl, tmp_lat0);
        }
        if (!compute_logits && l + 1u == m->n_layers) break;

        /* 2. Weight-Absorbed MLA / DSA Sparse-MLA Attention + Batched SIMD O-Proj + Residual */
        if (opt_on) {
            /* Phase A: disjoint (b, h) task-parallel attention on CPU pool (zero nested GEMM).
             * Calibrated op count prevents pthread wakeup overhead on tiny B=1 short-ctx steps. */
            mla_attend_task_arg_t arg = { m, lw, bc, sc, l, B };
            uint64_t per_task_ops = (uint64_t)d_np * r_kv +
                                    (uint64_t)(max_pos + 1u) * (2ULL * r_kv + d_rp);
            uint64_t work_ops = (uint64_t)B * n_h * per_task_ops;
            kont_cpu_pool_parallel_for_tasks(mla_attend_parallel_worker, &arg,
                                             B * n_h, work_ops, sc->cap_workers, force_par);
            /* Phase B: batched W_uv across all B rows per head (avoids B-way weight streaming). */
            for (uint32_t h = 0u; h < n_h; ++h) {
                kont_cpu_gemm_nt_weight_slice(sc->out_h_all,
                                              sc->olat_all + (size_t)h * B * r_kv,
                                              lw->mla_w_uv, &lw->wt_mla_uv,
                                              h * d_v, B, d_v, r_kv);
                for (uint32_t b = 0u; b < B; ++b) {
                    memcpy(bc->XB + (size_t)b * H + (size_t)h * d_v,
                           sc->out_h_all + (size_t)b * d_v,
                           (size_t)d_v * sizeof(float));
                }
            }
        } else {
            for (uint32_t b = 0u; b < B; ++b) {
                kont_mla_attend_row_absorbed(m, lw, bc->seqs[b], l, bc->positions[b],
                                             q_all + (size_t)b * n_h * q_hd,
                                             bc->XB + (size_t)b * H,
                                             sc->worker_qabs, sc->worker_lat, sc->olat_all,
                                             sc->worker_row, sc->worker_blk_sc, sc->worker_blk_sel);
            }
        }
        kont_cpu_gemm_nt_weight_slice(bc->XB2, bc->XB, lw->wo, &lw->wt_o, 0u, B, H, H);
        mla_add_inplace_f32(bc->X, bc->XB2, (size_t)B * H);

        /* 3. FFN RMSNorm + Zero-Churn Expert-Grouped SIMD Sparse MoE (or Dense SwiGLU) + Residual */
        for (uint32_t b = 0u; b < B; ++b) {
            kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, lw->rms_ffn,
                                     bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        if (m->n_routed_experts > 0u && (lw->moe_router || lw->wt_moe_router.data)) {
            if (!kont_cpu_moe_ffn_batch_ctx(bc, m, lw, bc->XB, bc->XB2, B)) { ok = 0; break; }
        } else {
            kont_cpu_gemm_nt_weight_slice(bc->HB,  bc->XB, lw->w_gate, &lw->wt_gate, 0u, B, F, H);
            kont_cpu_gemm_nt_weight_slice(bc->HB2, bc->XB, lw->w_up,   &lw->wt_up,   0u, B, F, H);
            for (size_t i = 0u; i < (size_t)B * F; ++i) {
                float g = bc->HB[i];
                bc->HB[i] = (g / (1.0f + expf(-g))) * bc->HB2[i];
            }
            kont_cpu_gemm_nt_weight_slice(bc->XB2, bc->HB, lw->w_down, &lw->wt_down, 0u, B, H, F);
        }
        mla_add_inplace_f32(bc->X, bc->XB2, (size_t)B * H);
    }

    if (ok && compute_logits == 2) {
        for (uint32_t b = 0u; b < B; ++b) {
            if (bc->want_logits && bc->want_logits[b]) {
                kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, m->rms_final, bc->XB + (size_t)b * H, H, m->rms_eps);
                kont_cpu_gemm_nt_weight_slice(bc->logits + (size_t)b * V, bc->XB + (size_t)b * H,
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
        kont_cpu_gemm_nt_weight_slice(bc->logits, bc->XB, m->lm_head, &m->wt_lm_head, 0u, B, V, H);
        for (uint32_t b = 0u; b < B; ++b) {
            bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
        }
    } else if (ok) {
        memset(bc->out_tokens, 0, (size_t)B * sizeof(int32_t));
    }

    if (!opt_on) free_mla_moe_scratch_arrays(&local_sc);
    return ok ? (int32_t)B : 0;
}
