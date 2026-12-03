/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Live Metal 0-ULP Qualification & Apples-to-Apples Evaluators for Compile-Time
 * GPU-DSL 27B 4SG=128t TG-LUT Q2T Kernels (`q2t_gemm_bm_0ulp` &
 * `q2t_fused_swiglu_bm_0ulp`, included by `metal_eval_pso.m`).
 *
 * Verifies:
 *   1. Strict `fastMathEnabled = NO` Metal JIT compilation of candidate MSL.
 *   2. Exact read-only FNV-1a integrity of `A` and Split-SoA `Q2T` weight buffers.
 *   3. Literal `memcmp == 0` `B=1 == B=N` 0-ULP batch invariance.
 *   4. Apples-to-apples timing & full-tensor parity (`<= 1e-4` abs error) against
 *      the built-in hand-written Metal Audit0ULP baseline (`pso_q2t_gemm_0ulp_b4` /
 *      `pso_swiglu_0ulp_b8`) PLUS independent C11 FP32 oracle parity.
 */

#ifndef KONTINUUM_METAL_EVAL_Q2T_H
#define KONTINUUM_METAL_EVAL_Q2T_H

#include "shaders_q2t_bm8.h"

typedef struct {
    uint32_t B;
    uint32_t N_or_F;
    uint32_t K;
    uint32_t nb;
    uint64_t sc_offset_u16;
} kont_eval_q2t_params_t;

static uint32_t eval_q2t_parse_bm(const char *fn_name) {
    if (!fn_name) return 8u;
    if (strstr(fn_name, "_bm1_") != NULL) return 1u;
    if (strstr(fn_name, "_bm4_") != NULL) return 4u;
    return 8u;
}

static void eval_q2t_fill_matrix(uint32_t *w_u32, uint32_t N, uint32_t nb, uint32_t seed) {
    static const uint16_t k_scales_f16[4] = { 0x3800u, 0x3400u, 0x3C00u, 0xB800u };
    const uint32_t n_words = nb * 8u;
    uint16_t *scales = (uint16_t *)(w_u32 + (size_t)N * n_words);
    uint32_t x = seed ? seed : 0x13579BDFu;
    for (uint32_t n = 0u; n < N; ++n) {
        for (uint32_t wi = 0u; wi < n_words; ++wi) {
            uint32_t word = 0u;
            for (uint32_t j = 0u; j < 16u; ++j) {
                x = x * 1664525u + 1013904223u;
                uint32_t q = (x >> 24u) % 3u;
                word |= (q << (j * 2u));
            }
            w_u32[(size_t)n * n_words + wi] = word;
        }
        for (uint32_t b = 0u; b < nb; ++b) {
            scales[(size_t)n * nb + b] = k_scales_f16[(n + b + seed) & 3u];
        }
    }
}

static float eval_q2t_scale_f16_to_f32(uint16_t h) {
    if (h == 0x3800u) return  0.5f;
    if (h == 0x3400u) return  0.25f;
    if (h == 0x3C00u) return  1.0f;
    if (h == 0xB800u) return -0.5f;
    return 0.0f;
}

static float eval_q2t_cpu_dot_row(const float *a_row, const uint32_t *w_u32,
                                  uint32_t N, uint32_t n, uint32_t nb) {
    const uint32_t n_words = nb * 8u;
    const uint32_t *w_row = w_u32 + (size_t)n * n_words;
    const uint16_t *sc_row = (const uint16_t *)(w_u32 + (size_t)N * n_words) + (size_t)n * nb;
    double acc = 0.0;
    for (uint32_t wi = 0u; wi < n_words; ++wi) {
        double d = (double)eval_q2t_scale_f16_to_f32(sc_row[wi >> 3u]);
        uint32_t word = w_row[wi];
        const float *x16 = a_row + (size_t)wi * 16u;
        double dot16 = 0.0;
        for (uint32_t j = 0u; j < 16u; ++j) {
            int32_t trit = (int32_t)((word >> (j * 2u)) & 3u) - 1;
            dot16 += (double)trit * (double)x16[j];
        }
        acc += d * dot16;
    }
    return (float)acc;
}

static int32_t eval_q2t_gemm_bm_internal(const char *msl_source, const char *fn_name,
                                         uint32_t dim, uint32_t batch_size,
                                         id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 128u || (dim % 128u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t N = (dim >= 4096u) ? 1024u : 64u;
        const uint32_t K = dim, nb = K / 128u, bm = eval_q2t_parse_bm(fn_name);
        const size_t a_bytes = (size_t)batch_size * K * sizeof(float);
        const size_t w_bytes = (size_t)N * nb * 34u;
        const size_t c_row_bytes = (size_t)N * sizeof(float);
        const size_t c_bytes = (size_t)batch_size * c_row_bytes;

        id<MTLBuffer> bufA     = eval_alloc_buf(rt, a_bytes);
        id<MTLBuffer> bufW     = eval_alloc_buf(rt, w_bytes);
        id<MTLBuffer> bufCN    = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufCBase = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufC1    = eval_alloc_buf(rt, c_row_bytes);
        if (!bufA || !bufW || !bufCN || !bufCBase || !bufC1) return -4;

        float *ap = (float *)bufA.contents;
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t k = 0u; k < K; ++k) {
                ap[(size_t)b * K + k] = sinf(0.073f * (float)(k + 1u) + 0.31f * (float)(b + 1u)) * 0.25f;
            }
        }
        eval_q2t_fill_matrix((uint32_t *)bufW.contents, N, nb, 0x27B01u);
        uint64_t fp_a = kont_fnv1a64_bytes(bufA.contents, a_bytes);
        uint64_t fp_w = kont_fnv1a64_bytes(bufW.contents, w_bytes);

        kont_eval_q2t_params_t pN = { batch_size, N, K, nb, (uint64_t)N * nb * 16ULL };
        kont_eval_q2t_params_t p1 = { 1u,         N, K, nb, (uint64_t)N * nb * 16ULL };

        int (^dispatch_cand)(id<MTLBuffer>, const kont_eval_q2t_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLBuffer> bC, const kont_eval_q2t_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:cand_pso];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:bufW offset:0 atIndex:1];
                [enc setBuffer:bC   offset:0 atIndex:2];
                [enc setBytes:p length:sizeof(*p) atIndex:3];
                uint32_t gx = (N + 7u) / 8u;
                uint32_t gy = (p->B + bm - 1u) / bm;
                [enc dispatchThreadgroups:MTLSizeMake(gx, gy, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };

        /* True apples-to-apples hand-written Metal Audit0ULP baseline on identical (B, N, K). */
        id<MTLComputePipelineState> base_pso = (batch_size == 1u) ? rt->pso_q2t_gemv_b1_nr2 : rt->pso_q2t_gemm_0ulp_b4;
        if (base_pso) {
            uint32_t bgx = (N + 3u) / 4u;
            uint32_t bgy = (batch_size == 1u) ? 1u : ((batch_size + 3u) / 4u);
            if (!eval_run_cb(rt, &g_metal_eval_baseline_us, ^(id<MTLComputeCommandEncoder> enc) {
                    [enc setComputePipelineState:base_pso];
                    [enc setBuffer:bufA     offset:0 atIndex:0];
                    [enc setBuffer:bufW     offset:0 atIndex:1];
                    [enc setBuffer:bufCBase offset:0 atIndex:2];
                    [enc setBytes:&pN length:sizeof(pN) atIndex:3];
                    [enc dispatchThreadgroups:MTLSizeMake(bgx, bgy, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                })) return -4;
        }
        if (!dispatch_cand(bufCN, &pN, &g_metal_eval_candidate_us) ||
            !dispatch_cand(bufC1, &p1, base_pso ? NULL : &g_metal_eval_baseline_us)) return -4;

        if (kont_fnv1a64_bytes(bufA.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufW.contents, w_bytes) != fp_w) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufC1.contents, bufCN.contents, c_row_bytes) != 0) return 0;

        const float *cn = (const float *)bufCN.contents;
        const float *cb = (const float *)bufCBase.contents;
        const uint32_t *wu = (const uint32_t *)bufW.contents;
        if (base_pso) {
            for (size_t i = 0; i < (size_t)batch_size * N; ++i) {
                if (!isfinite(cn[i]) || fabsf(cn[i] - cb[i]) > 1e-4f) return 0;
            }
        }
        const uint32_t step = (N > 64u) ? (N / 32u) : 1u;
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t n = 0u; n < N; n += step) {
                float ref = eval_q2t_cpu_dot_row(ap + (size_t)b * K, wu, N, n, nb);
                float got = cn[(size_t)b * N + n];
                if (!isfinite(got) || fabsf(got - ref) > 1e-3f) return 0;
            }
        }
        if (out_pso) *out_pso = cand_pso;
        return 1;
    }
}

static int32_t eval_q2t_swiglu_bm_internal(const char *msl_source, const char *fn_name,
                                           uint32_t dim, uint32_t batch_size,
                                           id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 128u || (dim % 128u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t F = (dim >= 4096u) ? 1024u : 64u;
        const uint32_t K = dim, nb = K / 128u, bm = eval_q2t_parse_bm(fn_name);
        const size_t a_bytes = (size_t)batch_size * K * sizeof(float);
        const size_t w_bytes = (size_t)F * nb * 34u;
        const size_t c_row_bytes = (size_t)F * sizeof(float);
        const size_t c_bytes = (size_t)batch_size * c_row_bytes;

        id<MTLBuffer> bufA     = eval_alloc_buf(rt, a_bytes);
        id<MTLBuffer> bufWg    = eval_alloc_buf(rt, w_bytes);
        id<MTLBuffer> bufWu    = eval_alloc_buf(rt, w_bytes);
        id<MTLBuffer> bufCN    = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufCBase = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufC1    = eval_alloc_buf(rt, c_row_bytes);
        if (!bufA || !bufWg || !bufWu || !bufCN || !bufCBase || !bufC1) return -4;

        float *ap = (float *)bufA.contents;
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t k = 0u; k < K; ++k) {
                ap[(size_t)b * K + k] = cosf(0.061f * (float)(k + 2u) - 0.23f * (float)(b + 1u)) * 0.25f;
            }
        }
        eval_q2t_fill_matrix((uint32_t *)bufWg.contents, F, nb, 0x27B02u);
        eval_q2t_fill_matrix((uint32_t *)bufWu.contents, F, nb, 0x27B03u);
        uint64_t fp_a  = kont_fnv1a64_bytes(bufA.contents, a_bytes);
        uint64_t fp_wg = kont_fnv1a64_bytes(bufWg.contents, w_bytes);
        uint64_t fp_wu = kont_fnv1a64_bytes(bufWu.contents, w_bytes);

        kont_eval_q2t_params_t pN = { batch_size, F, K, nb, (uint64_t)F * nb * 16ULL };
        kont_eval_q2t_params_t p1 = { 1u,         F, K, nb, (uint64_t)F * nb * 16ULL };

        int (^dispatch_cand)(id<MTLBuffer>, const kont_eval_q2t_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLBuffer> bC, const kont_eval_q2t_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:cand_pso];
                [enc setBuffer:bufA  offset:0 atIndex:0];
                [enc setBuffer:bufWg offset:0 atIndex:1];
                [enc setBuffer:bufWu offset:0 atIndex:2];
                [enc setBuffer:bC    offset:0 atIndex:3];
                [enc setBytes:p length:sizeof(*p) atIndex:4];
                uint32_t gx = (F + 3u) / 4u;
                uint32_t gy = (p->B + bm - 1u) / bm;
                [enc dispatchThreadgroups:MTLSizeMake(gx, gy, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };

        /* True apples-to-apples hand-written Metal Audit0ULP SwiGLU baseline (BM=8 4SG=128t for B>=5). */
        const kont_q2t_bm8_psos_t *bm8s = (batch_size >= 5u) ? kont_metal_q2t_bm8_psos(rt->device) : NULL;
        id<MTLComputePipelineState> base_pso = (bm8s && bm8s->pso_swiglu_0ulp_b8)
            ? bm8s->pso_swiglu_0ulp_b8
            : ((batch_size == 1u) ? rt->pso_q2t_fused_swiglu_b1 : rt->pso_q2t_fused_swiglu_0ulp_b4);
        if (base_pso) {
            const int use_b8 = (bm8s && bm8s->pso_swiglu_0ulp_b8 && base_pso == bm8s->pso_swiglu_0ulp_b8);
            const uint32_t brn = use_b8 ? 4u : ((batch_size == 1u) ? 8u : 2u);
            const uint32_t bbm = use_b8 ? 8u : ((batch_size == 1u) ? 1u : 4u);
            const uint32_t btg = use_b8 ? 128u : 64u;
            if (!eval_run_cb(rt, &g_metal_eval_baseline_us, ^(id<MTLComputeCommandEncoder> enc) {
                    [enc setComputePipelineState:base_pso];
                    [enc setBuffer:bufA     offset:0 atIndex:0];
                    [enc setBuffer:bufWg    offset:0 atIndex:1];
                    [enc setBuffer:bufWu    offset:0 atIndex:2];
                    [enc setBuffer:bufCBase offset:0 atIndex:3];
                    [enc setBytes:&pN length:sizeof(pN) atIndex:4];
                    [enc dispatchThreadgroups:MTLSizeMake((F + brn - 1u) / brn, (batch_size + bbm - 1u) / bbm, 1)
                        threadsPerThreadgroup:MTLSizeMake(btg, 1, 1)];
                })) return -4;
        }
        if (!dispatch_cand(bufCN, &pN, &g_metal_eval_candidate_us) ||
            !dispatch_cand(bufC1, &p1, base_pso ? NULL : &g_metal_eval_baseline_us)) return -4;

        if (kont_fnv1a64_bytes(bufA.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufWg.contents, w_bytes) != fp_wg ||
            kont_fnv1a64_bytes(bufWu.contents, w_bytes) != fp_wu) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufC1.contents, bufCN.contents, c_row_bytes) != 0) return 0;

        const float *cn = (const float *)bufCN.contents;
        const float *cb = (const float *)bufCBase.contents;
        const uint32_t *wgu = (const uint32_t *)bufWg.contents;
        const uint32_t *wuu = (const uint32_t *)bufWu.contents;
        if (base_pso) {
            for (size_t i = 0; i < (size_t)batch_size * F; ++i) {
                if (!isfinite(cn[i]) || fabsf(cn[i] - cb[i]) > 1e-4f) return 0;
            }
        }
        const uint32_t step = (F > 64u) ? (F / 32u) : 1u;
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t f = 0u; f < F; f += step) {
                float gv = eval_q2t_cpu_dot_row(ap + (size_t)b * K, wgu, F, f, nb);
                float uv = eval_q2t_cpu_dot_row(ap + (size_t)b * K, wuu, F, f, nb);
                float ref = (gv / (1.0f + expf(-gv))) * uv;
                float got = cn[(size_t)b * F + f];
                if (!isfinite(got) || fabsf(got - ref) > 1e-3f) return 0;
            }
        }
        if (out_pso) *out_pso = cand_pso;
        return 1;
    }
}

int32_t kont_metal_eval_q2t_gemm_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_q2t_gemm_bm_internal(s, fn, d, b, NULL);
}

int32_t kont_metal_eval_q2t_swiglu_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_q2t_swiglu_bm_internal(s, fn, d, b, NULL);
}

#endif /* KONTINUUM_METAL_EVAL_Q2T_H */
