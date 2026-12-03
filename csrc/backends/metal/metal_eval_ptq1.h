/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Live Metal 0-ULP Qualification Evaluators for Hygienic GPU-DSL 27B Raw 1.75bpw
 * `PTQ1_0` Zero-Sidecar TG-LUT Kernels (`ptq1_gemm_bm_0ulp` & `ptq1_fused_swiglu_bm_0ulp`,
 * authored in `kernel/tile-pipeline/cross-backend-ast.ss` via `compiler/abi/gpu-dsl.ss`,
 * included by `metal_eval_pso.m`).
 *
 * Verifies:
 *   1. Strict `fastMathEnabled = NO` Metal JIT compilation of candidate MSL.
 *   2. Exact read-only FNV-1a integrity of `A` and raw 28B/128-wt `PTQ1_0` weights.
 *   3. Literal `memcmp == 0` `B=1 == B=N` 0-ULP batch invariance.
 *   4. Apples-to-apples parity vs `kont_get_ptq1_strict_psos` + C11 `kont_dequant_ptq1_0_row`.
 */

#ifndef KONTINUUM_METAL_EVAL_PTQ1_H
#define KONTINUUM_METAL_EVAL_PTQ1_H

typedef struct {
    uint32_t B;
    uint32_t N_or_F;
    uint32_t K;
    uint32_t nb;
} kont_eval_ptq1_params_t;

static void eval_ptq1_fill_matrix(uint8_t *w_u8, uint32_t N, uint32_t nb, uint32_t seed) {
    static const uint16_t k_scales_f16[4] = { 0x3800u, 0x3400u, 0x3C00u, 0xB800u };
    uint32_t x = seed ? seed : 0x27B51u;
    for (uint32_t n = 0u; n < N; ++n) {
        for (uint32_t b = 0u; b < nb; ++b) {
            uint8_t *bp = w_u8 + ((size_t)n * nb + b) * 28u;
            for (uint32_t j = 0u; j < 26u; ++j) {
                x = x * 1664525u + 1013904223u;
                bp[j] = (uint8_t)((x >> 24u) & 0xFFu);
            }
            uint16_t sc = k_scales_f16[(n + b + seed) & 3u];
            bp[26] = (uint8_t)(sc & 0xFFu);
            bp[27] = (uint8_t)(sc >> 8u);
        }
    }
}

static float eval_ptq1_cpu_dot_row(const float *a_row, const uint8_t *w_u8,
                                   uint32_t n, uint32_t nb) {
    const uint8_t *row_p = w_u8 + (size_t)n * nb * 28u;
    float deq[128];
    double acc = 0.0;
    for (uint32_t b = 0u; b < nb; ++b) {
        kont_dequant_ptq1_0_row(row_p + (size_t)b * 28u, deq, 128u);
        const float *x = a_row + (size_t)b * 128u;
        for (uint32_t j = 0u; j < 128u; ++j) {
            acc += (double)deq[j] * (double)x[j];
        }
    }
    return (float)acc;
}

static int32_t eval_ptq1_gemm_bm_internal(const char *msl_source, const char *fn_name,
                                          uint32_t dim, uint32_t batch_size,
                                          id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 128u || (dim % 128u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t N = 64u, K = dim, nb = K / 128u, bm = eval_q2t_parse_bm(fn_name);
        const size_t a_bytes = (size_t)batch_size * K * sizeof(float);
        const size_t w_bytes = (size_t)N * nb * 28u;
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
                ap[(size_t)b * K + k] = sinf(0.067f * (float)(k + 1u) + 0.29f * (float)(b + 1u)) * 0.25f;
            }
        }
        eval_ptq1_fill_matrix((uint8_t *)bufW.contents, N, nb, 0x27B11u);
        uint64_t fp_a = kont_fnv1a64_bytes(bufA.contents, a_bytes);
        uint64_t fp_w = kont_fnv1a64_bytes(bufW.contents, w_bytes);

        kont_eval_ptq1_params_t pN = { batch_size, N, K, nb };
        kont_eval_ptq1_params_t p1 = { 1u,         N, K, nb };

        int (^dispatch_cand)(id<MTLBuffer>, const kont_eval_ptq1_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLBuffer> bC, const kont_eval_ptq1_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:cand_pso];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:bufW offset:0 atIndex:1];
                [enc setBuffer:bC   offset:0 atIndex:2];
                [enc setBytes:p length:sizeof(*p) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake((N + 7u) / 8u, (p->B + bm - 1u) / bm, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };

        int base_ok = eval_run_cb(rt, &g_metal_eval_baseline_us, ^(id<MTLComputeCommandEncoder> enc) {
            kont_metal_ptq1_x3_encode_strict_gemm_raw(rt, enc, bufA, bufW, 0ULL, bufCBase, batch_size, N, K);
        });
        if (!base_ok ||
            !dispatch_cand(bufCN, &pN, &g_metal_eval_candidate_us) ||
            !dispatch_cand(bufC1, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufA.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufW.contents, w_bytes) != fp_w) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufC1.contents, bufCN.contents, c_row_bytes) != 0) return 0;

        const float *cn = (const float *)bufCN.contents;
        const float *cb = (const float *)bufCBase.contents;
        for (size_t i = 0; i < (size_t)batch_size * N; ++i) {
            if (!isfinite(cn[i]) || fabsf(cn[i] - cb[i]) > 1e-4f) return 0;
        }
        const uint8_t *wu = (const uint8_t *)bufW.contents;
        const uint32_t step = (N > 32u) ? (N / 16u) : 1u;
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t n = 0u; n < N; n += step) {
                float ref = eval_ptq1_cpu_dot_row(ap + (size_t)b * K, wu, n, nb);
                float got = cn[(size_t)b * N + n];
                if (!isfinite(got) || fabsf(got - ref) > 1e-3f) return 0;
            }
        }
        if (out_pso) *out_pso = cand_pso;
        return 1;
    }
}

static int32_t eval_ptq1_swiglu_bm_internal(const char *msl_source, const char *fn_name,
                                            uint32_t dim, uint32_t batch_size,
                                            id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 128u || (dim % 128u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t F = 64u, K = dim, nb = K / 128u, bm = eval_q2t_parse_bm(fn_name);
        const size_t a_bytes = (size_t)batch_size * K * sizeof(float);
        const size_t w_bytes = (size_t)F * nb * 28u;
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
                ap[(size_t)b * K + k] = sinf(0.059f * (float)(k + 1u) - 0.23f * (float)(b + 1u)) * 0.25f;
            }
        }
        eval_ptq1_fill_matrix((uint8_t *)bufWg.contents, F, nb, 0x27B21u);
        eval_ptq1_fill_matrix((uint8_t *)bufWu.contents, F, nb, 0x27B31u);
        uint64_t fp_a  = kont_fnv1a64_bytes(bufA.contents, a_bytes);
        uint64_t fp_wg = kont_fnv1a64_bytes(bufWg.contents, w_bytes);
        uint64_t fp_wu = kont_fnv1a64_bytes(bufWu.contents, w_bytes);

        kont_eval_ptq1_params_t pN = { batch_size, F, K, nb };
        kont_eval_ptq1_params_t p1 = { 1u,         F, K, nb };

        int (^dispatch_cand)(id<MTLBuffer>, const kont_eval_ptq1_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLBuffer> bC, const kont_eval_ptq1_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:cand_pso];
                [enc setBuffer:bufA  offset:0 atIndex:0];
                [enc setBuffer:bufWg offset:0 atIndex:1];
                [enc setBuffer:bufWu offset:0 atIndex:2];
                [enc setBuffer:bC    offset:0 atIndex:3];
                [enc setBytes:p length:sizeof(*p) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake((F + 3u) / 4u, (p->B + bm - 1u) / bm, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };

        int base_ok = eval_run_cb(rt, &g_metal_eval_baseline_us, ^(id<MTLComputeCommandEncoder> enc) {
            kont_metal_ptq1_x3_encode_strict_swiglu_raw(rt, enc, bufA, bufWg, 0ULL, bufWu, 0ULL, bufCBase, batch_size, F, K);
        });
        if (!base_ok ||
            !dispatch_cand(bufCN, &pN, &g_metal_eval_candidate_us) ||
            !dispatch_cand(bufC1, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufA.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufWg.contents, w_bytes) != fp_wg ||
            kont_fnv1a64_bytes(bufWu.contents, w_bytes) != fp_wu) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufC1.contents, bufCN.contents, c_row_bytes) != 0) return 0;

        const float *cn = (const float *)bufCN.contents;
        const float *cb = (const float *)bufCBase.contents;
        for (size_t i = 0; i < (size_t)batch_size * F; ++i) {
            if (!isfinite(cn[i]) || fabsf(cn[i] - cb[i]) > 1e-4f) return 0;
        }
        const uint8_t *wgu = (const uint8_t *)bufWg.contents;
        const uint8_t *wuu = (const uint8_t *)bufWu.contents;
        const uint32_t step = (F > 32u) ? (F / 16u) : 1u;
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t f = 0u; f < F; f += step) {
                float gv = eval_ptq1_cpu_dot_row(ap + (size_t)b * K, wgu, f, nb);
                float uv = eval_ptq1_cpu_dot_row(ap + (size_t)b * K, wuu, f, nb);
                float ref = (gv / (1.0f + expf(-gv))) * uv;
                float got = cn[(size_t)b * F + f];
                if (!isfinite(got) || fabsf(got - ref) > 1e-3f) return 0;
            }
        }
        if (out_pso) *out_pso = cand_pso;
        return 1;
    }
}

int32_t kont_metal_eval_ptq1_gemm_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_ptq1_gemm_bm_internal(s, fn, d, b, NULL);
}

int32_t kont_metal_eval_ptq1_swiglu_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_ptq1_swiglu_bm_internal(s, fn, d, b, NULL);
}

#endif /* KONTINUUM_METAL_EVAL_PTQ1_H */
