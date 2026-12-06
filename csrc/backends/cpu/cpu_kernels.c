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
#include "kont_activation_neon.h"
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

#pragma STDC FP_CONTRACT OFF
static inline float pairwise_sum_sq_scalar_f32(const float *x, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n == 0u) return 0.0f;
    if (n == 1u) return x[lo] * x[lo];
    if (n == 2u) return (x[lo] * x[lo]) + (x[lo + 1u] * x[lo + 1u]);
    uint32_t mid = lo + (n / 2u);
    return pairwise_sum_sq_scalar_f32(x, lo, mid) + pairwise_sum_sq_scalar_f32(x, mid, hi);
}

static inline float pairwise_sum_sq_32_f32(const float *x) {
#if defined(KONT_CPU_SIMD_NEON)
    float32x4_t v0 = vld1q_f32(x +  0u), v1 = vld1q_f32(x +  4u);
    float32x4_t v2 = vld1q_f32(x +  8u), v3 = vld1q_f32(x + 12u);
    float32x4_t v4 = vld1q_f32(x + 16u), v5 = vld1q_f32(x + 20u);
    float32x4_t v6 = vld1q_f32(x + 24u), v7 = vld1q_f32(x + 28u);
    float32x4_t p1_0 = vpaddq_f32(vmulq_f32(v0, v0), vmulq_f32(v1, v1));
    float32x4_t p1_1 = vpaddq_f32(vmulq_f32(v2, v2), vmulq_f32(v3, v3));
    float32x4_t p1_2 = vpaddq_f32(vmulq_f32(v4, v4), vmulq_f32(v5, v5));
    float32x4_t p1_3 = vpaddq_f32(vmulq_f32(v6, v6), vmulq_f32(v7, v7));
    float32x4_t p2_0 = vpaddq_f32(p1_0, p1_1);
    float32x4_t p2_1 = vpaddq_f32(p1_2, p1_3);
    float32x4_t p3   = vpaddq_f32(p2_0, p2_1);
    float32x4_t p4   = vpaddq_f32(p3, p3);
    return vgetq_lane_f32(p4, 0) + vgetq_lane_f32(p4, 1);
#else
    return pairwise_sum_sq_scalar_f32(x, 0u, 32u);
#endif
}

static float pairwise_sum_sq_chunks_f32(const float *x, uint32_t lo_c, uint32_t hi_c) {
    uint32_t n = hi_c - lo_c;
    if (n == 0u) return 0.0f;
    if (n == 1u) return pairwise_sum_sq_32_f32(x + (size_t)lo_c * 32u);
    if (n == 2u) {
        return pairwise_sum_sq_32_f32(x + (size_t)lo_c * 32u)
             + pairwise_sum_sq_32_f32(x + (size_t)(lo_c + 1u) * 32u);
    }
    uint32_t mid = lo_c + (n / 2u);
    return pairwise_sum_sq_chunks_f32(x, lo_c, mid) + pairwise_sum_sq_chunks_f32(x, mid, hi_c);
}

static float pairwise_sum_sq_f32(const float *x, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n < 32u) return pairwise_sum_sq_scalar_f32(x, lo, hi);
    uint32_t n_chunks = n >> 5u;
    uint32_t body_end = lo + (n_chunks << 5u);
    float sum = pairwise_sum_sq_chunks_f32(x + lo, 0u, n_chunks);
    return (body_end < hi) ? (sum + pairwise_sum_sq_scalar_f32(x, body_end, hi)) : sum;
}

static void deterministic_rmsnorm_row_f32(const float *x, const float *w, float *out,
                                          uint32_t dim, float eps) {
    float sum_sq = pairwise_sum_sq_f32(x, 0u, dim);
    float inv_rms = 1.0f / sqrtf((sum_sq / (float)dim) + eps);
    uint32_t i = 0u;
#if defined(KONT_CPU_SIMD_NEON)
    const float32x4_t v_ir = vdupq_n_f32(inv_rms);
    for (; i + 16u <= dim; i += 16u) {
        vst1q_f32(out + i +  0u, vmulq_f32(vmulq_f32(vld1q_f32(x + i +  0u), v_ir), vld1q_f32(w + i +  0u)));
        vst1q_f32(out + i +  4u, vmulq_f32(vmulq_f32(vld1q_f32(x + i +  4u), v_ir), vld1q_f32(w + i +  4u)));
        vst1q_f32(out + i +  8u, vmulq_f32(vmulq_f32(vld1q_f32(x + i +  8u), v_ir), vld1q_f32(w + i +  8u)));
        vst1q_f32(out + i + 12u, vmulq_f32(vmulq_f32(vld1q_f32(x + i + 12u), v_ir), vld1q_f32(w + i + 12u)));
    }
    for (; i + 4u <= dim; i += 4u) {
        vst1q_f32(out + i, vmulq_f32(vmulq_f32(vld1q_f32(x + i), v_ir), vld1q_f32(w + i)));
    }
#endif
    for (; i < dim; ++i) {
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

#pragma STDC FP_CONTRACT OFF
static void apply_rope_partial_f32(float *vec, uint32_t n_heads, uint32_t head_dim,
                                   uint32_t rope_dim, uint32_t pos, float theta, uint32_t rope_neox) {
    uint32_t rdim = (rope_dim > 0u && rope_dim < head_dim) ? rope_dim : head_dim;
    uint32_t half = rdim / 2u;
    float cos_buf[256], sin_buf[256];
    if (half <= 256u) {
        for (uint32_t i = 0u; i < half; ++i) {
            float freq = 1.0f / powf(theta, (float)(2u * i) / (float)rdim);
            float val = (float)pos * freq;
            cos_buf[i] = cosf(val);
            sin_buf[i] = sinf(val);
        }
        for (uint32_t h = 0u; h < n_heads; ++h) {
            float *vh = vec + (size_t)h * head_dim;
            if (rope_neox) {
                uint32_t i = 0u;
#if defined(KONT_CPU_SIMD_NEON)
                for (; i + 8u <= half; i += 8u) {
                    float32x4_t vc0 = vld1q_f32(cos_buf + i + 0u), vs0 = vld1q_f32(sin_buf + i + 0u);
                    float32x4_t vc1 = vld1q_f32(cos_buf + i + 4u), vs1 = vld1q_f32(sin_buf + i + 4u);
                    float32x4_t a0 = vld1q_f32(vh + i + 0u), b0 = vld1q_f32(vh + i + half + 0u);
                    float32x4_t a1 = vld1q_f32(vh + i + 4u), b1 = vld1q_f32(vh + i + half + 4u);
                    vst1q_f32(vh + i + 0u,        vsubq_f32(vmulq_f32(a0, vc0), vmulq_f32(b0, vs0)));
                    vst1q_f32(vh + i + half + 0u, vaddq_f32(vmulq_f32(a0, vs0), vmulq_f32(b0, vc0)));
                    vst1q_f32(vh + i + 4u,        vsubq_f32(vmulq_f32(a1, vc1), vmulq_f32(b1, vs1)));
                    vst1q_f32(vh + i + half + 4u, vaddq_f32(vmulq_f32(a1, vs1), vmulq_f32(b1, vc1)));
                }
                for (; i + 4u <= half; i += 4u) {
                    float32x4_t vc = vld1q_f32(cos_buf + i);
                    float32x4_t vs = vld1q_f32(sin_buf + i);
                    float32x4_t v0 = vld1q_f32(vh + i);
                    float32x4_t v1 = vld1q_f32(vh + i + half);
                    vst1q_f32(vh + i,        vsubq_f32(vmulq_f32(v0, vc), vmulq_f32(v1, vs)));
                    vst1q_f32(vh + i + half, vaddq_f32(vmulq_f32(v0, vs), vmulq_f32(v1, vc)));
                }
#endif
                for (; i < half; ++i) {
                    float c = cos_buf[i], s = sin_buf[i];
                    float v0 = vh[i], v1 = vh[i + half];
                    vh[i]        = (v0 * c) - (v1 * s);
                    vh[i + half] = (v0 * s) + (v1 * c);
                }
            } else {
                for (uint32_t i = 0u; i < half; ++i) {
                    float c = cos_buf[i], s = sin_buf[i];
                    float v0 = vh[2u * i], v1 = vh[2u * i + 1u];
                    vh[2u * i]      = (v0 * c) - (v1 * s);
                    vh[2u * i + 1u] = (v0 * s) + (v1 * c);
                }
            }
        }
        return;
    }
    for (uint32_t h = 0u; h < n_heads; ++h) {
        float *vh = vec + (size_t)h * head_dim;
        for (uint32_t i = 0u; i < half; ++i) {
            float freq = 1.0f / powf(theta, (float)(2u * i) / (float)rdim);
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

static void apply_rope_f32(float *vec, uint32_t n_heads, uint32_t head_dim,
                           uint32_t pos, float theta, uint32_t rope_neox) {
    apply_rope_partial_f32(vec, n_heads, head_dim, 0u, pos, theta, rope_neox);
}

static inline float *slab_kv_ptr_f32(const kont_model_t *m, const kont_arena_t *arena,
                                     int32_t block_id, uint32_t layer, uint32_t slot, uint32_t is_v) {
    uint8_t *blk = arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block;
    if (m->layer_slab_offsets) {
        size_t kvd = (size_t)kont_model_layer_kv_dim(m, layer);
        float *lbase = (float *)(blk + m->layer_slab_offsets[layer]);
        return lbase + (size_t)slot * (2u * kvd) + (size_t)is_v * kvd;
    }
    float *base = (float *)blk;
    size_t per_layer = (size_t)m->tokens_per_block * 2u * (size_t)m->kv_dim;
    size_t per_slot  = 2u * (size_t)m->kv_dim;
    return base + (size_t)layer * per_layer + (size_t)slot * per_slot + (size_t)is_v * (size_t)m->kv_dim;
}

static inline uint16_t *slab_kv_ptr_f16(const kont_model_t *m, const kont_arena_t *arena,
                                        int32_t block_id, uint32_t layer, uint32_t slot, uint32_t is_v) {
    uint8_t *blk = arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block;
    if (m->layer_slab_offsets) {
        size_t kvd = (size_t)kont_model_layer_kv_dim(m, layer);
        uint16_t *lbase = (uint16_t *)(blk + m->layer_slab_offsets[layer]);
        return lbase + (size_t)slot * (2u * kvd) + (size_t)is_v * kvd;
    }
    uint16_t *base = (uint16_t *)blk;
    size_t per_layer = (size_t)m->tokens_per_block * 2u * (size_t)m->kv_dim;
    size_t per_slot  = 2u * (size_t)m->kv_dim;
    return base + (size_t)layer * per_layer + (size_t)slot * per_slot + (size_t)is_v * (size_t)m->kv_dim;
}

static inline uint8_t *slab_kv_slot_ptr_q8(const kont_model_t *m, const kont_arena_t *arena,
                                           int32_t block_id, uint32_t layer, uint32_t slot) {
    uint8_t *blk = arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block;
    if (m->layer_slab_offsets) {
        uint32_t kvd = kont_model_layer_kv_dim(m, layer);
        size_t slot_b = (size_t)kont_kv_slot_bytes(kvd, (uint32_t)KONT_DTYPE_Q8_0);
        return blk + m->layer_slab_offsets[layer] + (size_t)slot * slot_b;
    }
    size_t slot_b = (size_t)kont_kv_slot_bytes(m->kv_dim, (uint32_t)KONT_DTYPE_Q8_0);
    size_t per_layer = (size_t)m->tokens_per_block * slot_b;
    return blk + (size_t)layer * per_layer + (size_t)slot * slot_b;
}

static void cpu_quantize_vec_q8_0_kv(const float *src, int8_t *dst_qs, uint16_t *dst_scales, uint32_t n) {
    const uint32_t n_groups = n >> 5u;
#if defined(KONT_CPU_SIMD_NEON)
    const float32x4_t v_p127 = vdupq_n_f32(127.0f);
    const float32x4_t v_n127 = vdupq_n_f32(-127.0f);
#endif
    for (uint32_t g = 0u; g < n_groups; ++g) {
        const float *xg = src + (size_t)g * 32u;
        int8_t *qg = dst_qs + (size_t)g * 32u;
#if defined(KONT_CPU_SIMD_NEON)
        float32x4_t v0 = vld1q_f32(xg +  0u), v1 = vld1q_f32(xg +  4u);
        float32x4_t v2 = vld1q_f32(xg +  8u), v3 = vld1q_f32(xg + 12u);
        float32x4_t v4 = vld1q_f32(xg + 16u), v5 = vld1q_f32(xg + 20u);
        float32x4_t v6 = vld1q_f32(xg + 24u), v7 = vld1q_f32(xg + 28u);
        float32x4_t m0 = vmaxq_f32(vabsq_f32(v0), vabsq_f32(v1));
        float32x4_t m1 = vmaxq_f32(vabsq_f32(v2), vabsq_f32(v3));
        float32x4_t m2 = vmaxq_f32(vabsq_f32(v4), vabsq_f32(v5));
        float32x4_t m3 = vmaxq_f32(vabsq_f32(v6), vabsq_f32(v7));
        float amax = vmaxvq_f32(vmaxq_f32(vmaxq_f32(m0, m1), vmaxq_f32(m2, m3)));
        float sc_f32 = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
        if (sc_f32 > 65504.0f) sc_f32 = 65504.0f;
        uint16_t sc_h = kont_pack_f16(sc_f32);
        dst_scales[g] = sc_h;
        float d = kont_cpu_f16_lut_read(sc_h);
        float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
        float32x4_t vi = vdupq_n_f32(inv_d);
        int16x4_t s0 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(v_n127, vminq_f32(v_p127, vrndnq_f32(vmulq_f32(v0, vi))))));
        int16x4_t s1 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(v_n127, vminq_f32(v_p127, vrndnq_f32(vmulq_f32(v1, vi))))));
        int16x4_t s2 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(v_n127, vminq_f32(v_p127, vrndnq_f32(vmulq_f32(v2, vi))))));
        int16x4_t s3 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(v_n127, vminq_f32(v_p127, vrndnq_f32(vmulq_f32(v3, vi))))));
        int16x4_t s4 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(v_n127, vminq_f32(v_p127, vrndnq_f32(vmulq_f32(v4, vi))))));
        int16x4_t s5 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(v_n127, vminq_f32(v_p127, vrndnq_f32(vmulq_f32(v5, vi))))));
        int16x4_t s6 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(v_n127, vminq_f32(v_p127, vrndnq_f32(vmulq_f32(v6, vi))))));
        int16x4_t s7 = vqmovn_s32(vcvtq_s32_f32(vmaxq_f32(v_n127, vminq_f32(v_p127, vrndnq_f32(vmulq_f32(v7, vi))))));
        vst1q_s8(qg +  0u, vcombine_s8(vqmovn_s16(vcombine_s16(s0, s1)), vqmovn_s16(vcombine_s16(s2, s3))));
        vst1q_s8(qg + 16u, vcombine_s8(vqmovn_s16(vcombine_s16(s4, s5)), vqmovn_s16(vcombine_s16(s6, s7))));
#else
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
#endif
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
    const uint32_t hd          = kont_model_layer_head_dim(m, layer);
    const uint32_t kv_dim_l    = kont_model_layer_kv_dim(m, layer);
    const uint32_t swa_w       = kont_model_layer_swa_window(m, layer);
    const uint32_t t_start     = (swa_w > 0u && pos >= swa_w) ? (pos + 1u - swa_w) : 0u;
    const uint32_t kv_mul      = m->n_heads / m->n_kv_heads;
    const float    inv_sqrt_hd = 1.0f / sqrtf((float)hd);
    const uint32_t kv_dt       = kont_model_kv_dtype(m);
    const uint32_t kv_groups   = kv_dim_l >> 5u;
    const uint32_t hd_groups   = hd >> 5u;
    const float   *qh          = q_row + (size_t)h * hd;
    const uint32_t kvh         = h / kv_mul;

    for (uint32_t t = t_start; t <= pos; ++t) {
        int32_t t_bid   = seq->block_ids[t / m->tokens_per_block];
        uint32_t t_slot = t % m->tokens_per_block;
        float score;
        if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
            const uint8_t *sp = slab_kv_slot_ptr_q8(m, seq->arena, t_bid, layer, t_slot);
            const int8_t *kt = (const int8_t *)sp + (size_t)kvh * hd;
            const uint16_t *ks = (const uint16_t *)(sp + 2u * (size_t)kv_dim_l) + (size_t)kvh * hd_groups;
            score = kont_gqa_dot_q8_0_head_simd(qh, kt, ks, hd) * inv_sqrt_hd;
        } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
            const uint16_t *kt = slab_kv_ptr_f16(m, seq->arena, t_bid, layer, t_slot, 0) + (size_t)kvh * hd;
            score = kont_gqa_dot_f16_head_simd(qh, kt, hd) * inv_sqrt_hd;
        } else {
            const float *kt = slab_kv_ptr_f32(m, seq->arena, t_bid, layer, t_slot, 0) + (size_t)kvh * hd;
            score = kont_gqa_dot_f32_head_simd(qh, kt, hd) * inv_sqrt_hd;
        }
        att_buf[t] = score;
    }

    const uint32_t att_len = pos - t_start + 1u;
    if (m->attn_logit_softcap > 0.0f) {
        kont_cpu_softcap_inplace_f32(att_buf + t_start, (size_t)att_len, m->attn_logit_softcap);
    }
    kont_softmax_inplace_f32(att_buf + t_start, att_len);

    float *out_h = out_row + (size_t)h * hd;
    memset(out_h, 0, (size_t)hd * sizeof(float));

    for (uint32_t t = t_start; t <= pos; ++t) {
        float p = att_buf[t];
        int32_t t_bid   = seq->block_ids[t / m->tokens_per_block];
        uint32_t t_slot = t % m->tokens_per_block;
        if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
            const uint8_t *sp = slab_kv_slot_ptr_q8(m, seq->arena, t_bid, layer, t_slot);
            const int8_t *vt = (const int8_t *)(sp + (size_t)kv_dim_l) + (size_t)kvh * hd;
            const uint16_t *vs = (const uint16_t *)(sp + 2u * (size_t)kv_dim_l + 2u * (size_t)kv_groups)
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
    const uint32_t q_dim_l = kont_model_layer_q_dim(m, a->layer);
    const uint32_t n_h = m->n_heads;
    float *att_buf = bc->gqa_worker_att + (size_t)worker_id * bc->gqa_worker_att_stride;
    for (uint32_t t = task_lo; t < task_hi; ++t) {
        uint32_t b = t / n_h;
        uint32_t h = t % n_h;
        gqa_cow_attention_head(m, bc->seqs[b], a->layer, bc->positions[b], h,
                               bc->Q + (size_t)b * q_dim_l, att_buf, bc->XB + (size_t)b * q_dim_l);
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
    if (m->embed_scale > 0.0f) {
        kont_cpu_scale_inplace_f32(ctx->x, m->hidden_dim, m->embed_scale);
    }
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
        kont_cpu_swiglu_inplace_f32(ctx->hb, ctx->hb2, m->ffn_dim);
        kont_matvec_f32(ctx->xb, lw->w_down, ctx->hb, m->hidden_dim, m->ffn_dim);
        for (uint32_t i = 0; i < m->hidden_dim; ++i) ctx->x[i] += ctx->xb[i];
    }

    deterministic_rmsnorm_row_f32(ctx->x, m->rms_final, ctx->xb, m->hidden_dim, m->rms_eps);
    kont_matvec_f32(ctx->logits, m->lm_head, ctx->xb, m->vocab_size, m->hidden_dim);
    if (m->final_logit_softcap > 0.0f) {
        kont_cpu_softcap_inplace_f32(ctx->logits, m->vocab_size, m->final_logit_softcap);
    }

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

#include "cpu_gqa_vm.h"

const char *kont_cpu_simd_device_name(void) {
    return kont_cpu_device_name();
}

int32_t kont_cpu_verify_simd_quant_parity_ex(kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    return kont_verify_cpu_simd_quant_parity(w_dtype, dim, batch_size);
}
