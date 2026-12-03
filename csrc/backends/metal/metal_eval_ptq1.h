/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Live Metal 0-ULP Qualification & Apples-to-Apples Evaluators for Single-Grammar
 * 27B 4SG=128t 2.5 KiB TG-LUT Raw 1.75bpw `PTQ1_0` Kernels (`ptq1_gemm_bm_0ulp`,
 * `ptq1_fused_swiglu_bm_0ulp`, `ptq1_fused_multi_bm_0ulp`, included by `metal_eval_pso.m`).
 *
 * Verifies:
 *   1. Strict `fastMathEnabled = NO` Metal JIT compilation of candidate MSL.
 *   2. Exact read-only FNV-1a integrity of `A` and raw 28B/128-wt `PTQ1_0` weight buffers.
 *   3. Literal `memcmp == 0` `B=1 == B=N` 0-ULP batch invariance.
 *   4. Literal `memcmp == 0` parity & apples-to-apples GPU timing against built-in
 *      hand-written Metal strict PTQ1_0 encoders PLUS independent C11 FP32 oracle
 *      parity via `kont_dequant_ptq1_0_row`.
 */

#ifndef KONTINUUM_METAL_EVAL_PTQ1_H
#define KONTINUUM_METAL_EVAL_PTQ1_H

typedef struct {
    uint32_t B;
    uint32_t N;
    uint32_t K;
    uint32_t nb;
    uint64_t sc_off_h;
} kont_eval_ptq1_params_t;

typedef struct {
    uint32_t B;
    uint32_t K;
    uint32_t nb;
    uint32_t n_projs;
    uint32_t N[4];
    uint32_t tile_end[4];
} kont_eval_ptq1_multi_params_t;

static void eval_ptq1_fill_matrix(uint8_t *w, uint32_t N, uint32_t nb, uint32_t seed) {
    /* Non-power-of-2 realistic FP16 scales so FMA-contraction / 1-ULP regressions NEVER hide! */
    static const uint16_t k_scales_f16[4] = { 0x25A3u, 0x29F7u, 0xAD1Bu, 0x31C5u };
    uint32_t x = seed ? seed : 0x2468ACE1u;
    for (uint32_t n = 0u; n < N; ++n) {
        for (uint32_t b = 0u; b < nb; ++b) {
            uint8_t *blk = w + ((size_t)n * nb + b) * 28u;
            for (uint32_t i = 0u; i < 24u; ++i) {
                x = x * 1664525u + 1013904223u;
                blk[i] = (uint8_t)((x >> 16u) % 243u);
            }
            for (uint32_t i = 24u; i < 26u; ++i) {
                x = x * 1664525u + 1013904223u;
                blk[i] = (uint8_t)((x >> 16u) % 81u);
            }
            uint16_t sc = k_scales_f16[(n + b + seed) & 3u];
            memcpy(blk + 26u, &sc, sizeof(sc));
        }
    }
}

static float eval_ptq1_cpu_dot_row(const float *a_row, const uint8_t *w,
                                   uint32_t n, uint32_t K, float *scratch) {
    const uint32_t nb = K / 128u;
    kont_dequant_ptq1_0_row(w + (size_t)n * nb * 28u, scratch, K);
    double acc = 0.0;
    for (uint32_t k = 0u; k < K; ++k) acc += (double)scratch[k] * (double)a_row[k];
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

        const uint32_t N = (dim >= 4096u) ? 1024u : 64u;
        const uint32_t K = dim, nb = K / 128u, bm = eval_q2t_parse_bm(fn_name);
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
        for (uint32_t b = 0u; b < batch_size; ++b)
            for (uint32_t k = 0u; k < K; ++k)
                ap[(size_t)b * K + k] = sinf(0.073f * (float)(k + 1u) + 0.31f * (float)(b + 1u)) * 0.25f;
        eval_ptq1_fill_matrix((uint8_t *)bufW.contents, N, nb, 0x27B11u);
        uint64_t fp_a = kont_fnv1a64_bytes(bufA.contents, a_bytes);
        uint64_t fp_w = kont_fnv1a64_bytes(bufW.contents, w_bytes);

        kont_eval_ptq1_params_t pN = { batch_size, N, K, nb, 0ULL };
        kont_eval_ptq1_params_t p1 = { 1u,         N, K, nb, 0ULL };

        os_unfair_lock_lock(&rt->pso_swap_lock);
        id<MTLComputePipelineState> saved_pso = rt->pso_ptq1_gemm_staged_0ulp;
        rt->pso_ptq1_gemm_staged_0ulp = nil;
        os_unfair_lock_unlock(&rt->pso_swap_lock);

        int base_ok = eval_run_cb(rt, &g_metal_eval_baseline_us, ^(id<MTLComputeCommandEncoder> enc) {
            (void)kont_metal_ptq1_x3_encode_strict_gemm_raw(rt, enc, bufA, bufW, 0ULL, bufCBase, batch_size, N, K);
        });

        os_unfair_lock_lock(&rt->pso_swap_lock);
        rt->pso_ptq1_gemm_staged_0ulp = saved_pso;
        os_unfair_lock_unlock(&rt->pso_swap_lock);
        if (!base_ok) return -4;

        const uint32_t cand_rn = (bm == 4u) ? 16u : 8u;
        int (^dispatch_cand)(id<MTLBuffer>, const kont_eval_ptq1_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLBuffer> bC, const kont_eval_ptq1_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:cand_pso];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:bufW offset:0 atIndex:1];
                [enc setBuffer:bC   offset:0 atIndex:2];
                [enc setBytes:p length:sizeof(*p) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake((N + cand_rn - 1u) / cand_rn, (p->B + bm - 1u) / bm, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };
        if (!dispatch_cand(bufCN, &pN, &g_metal_eval_candidate_us) ||
            !dispatch_cand(bufC1, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufA.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufW.contents, w_bytes) != fp_w) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufC1.contents, bufCN.contents, c_row_bytes) != 0) return 0;
        if (memcmp(bufCBase.contents, bufCN.contents, c_bytes) != 0) return 0;

        float *scratch = (float *)malloc((size_t)K * sizeof(float));
        if (!scratch) return -4;
        const float *cn = (const float *)bufCN.contents;
        const uint8_t *wp = (const uint8_t *)bufW.contents;
        const uint32_t step = (N > 64u) ? (N / 32u) : 1u;
        int32_t ok = 1;
        for (uint32_t b = 0u; b < batch_size && ok; ++b) {
            for (uint32_t n = 0u; n < N; n += step) {
                float ref = eval_ptq1_cpu_dot_row(ap + (size_t)b * K, wp, n, K, scratch);
                float got = cn[(size_t)b * N + n];
                if (!isfinite(got) || fabsf(got - ref) > 1e-3f) { ok = 0; break; }
            }
        }
        free(scratch);
        if (ok && out_pso) *out_pso = cand_pso;
        return ok;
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

        const uint32_t F = (dim >= 4096u) ? 1024u : 64u;
        const uint32_t K = dim, nb = K / 128u, bm = eval_q2t_parse_bm(fn_name);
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
        for (uint32_t b = 0u; b < batch_size; ++b)
            for (uint32_t k = 0u; k < K; ++k)
                ap[(size_t)b * K + k] = cosf(0.061f * (float)(k + 2u) - 0.23f * (float)(b + 1u)) * 0.25f;
        eval_ptq1_fill_matrix((uint8_t *)bufWg.contents, F, nb, 0x27B12u);
        eval_ptq1_fill_matrix((uint8_t *)bufWu.contents, F, nb, 0x27B13u);
        uint64_t fp_a  = kont_fnv1a64_bytes(bufA.contents, a_bytes);
        uint64_t fp_wg = kont_fnv1a64_bytes(bufWg.contents, w_bytes);
        uint64_t fp_wu = kont_fnv1a64_bytes(bufWu.contents, w_bytes);

        kont_eval_ptq1_params_t pN = { batch_size, F, K, nb, 0ULL };
        kont_eval_ptq1_params_t p1 = { 1u,         F, K, nb, 0ULL };

        os_unfair_lock_lock(&rt->pso_swap_lock);
        id<MTLComputePipelineState> saved_pso = rt->pso_ptq1_swiglu_staged_0ulp;
        rt->pso_ptq1_swiglu_staged_0ulp = nil;
        os_unfair_lock_unlock(&rt->pso_swap_lock);

        int base_ok = eval_run_cb(rt, &g_metal_eval_baseline_us, ^(id<MTLComputeCommandEncoder> enc) {
            (void)kont_metal_ptq1_x3_encode_strict_swiglu_raw(rt, enc, bufA, bufWg, 0ULL, bufWu, 0ULL, bufCBase, batch_size, F, K);
        });

        os_unfair_lock_lock(&rt->pso_swap_lock);
        rt->pso_ptq1_swiglu_staged_0ulp = saved_pso;
        os_unfair_lock_unlock(&rt->pso_swap_lock);
        if (!base_ok) return -4;

        id<MTLBuffer> bufUpBias = eval_alloc_buf(rt, c_bytes);
        if (!bufUpBias) return -4;
        float *ubp = (float *)bufUpBias.contents;
        for (size_t i = 0; i < (size_t)batch_size * F; ++i) ubp[i] = sinf(0.113f * (float)(i + 1u)) * 0.15f;

        const uint32_t cand_rn = (bm == 4u) ? 8u : 4u;
        int (^dispatch_cand)(id<MTLBuffer>, id<MTLBuffer>, const kont_eval_ptq1_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLBuffer> bC, id<MTLBuffer> bUb, const kont_eval_ptq1_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:cand_pso];
                [enc setBuffer:bufA  offset:0 atIndex:0];
                [enc setBuffer:bufWg offset:0 atIndex:1];
                [enc setBuffer:bufWu offset:0 atIndex:2];
                [enc setBuffer:bC    offset:0 atIndex:3];
                [enc setBytes:p length:sizeof(*p) atIndex:4];
                [enc setBuffer:(bUb ? bUb : bC) offset:0 atIndex:5];
                [enc dispatchThreadgroups:MTLSizeMake((F + cand_rn - 1u) / cand_rn, (p->B + bm - 1u) / bm, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };
        if (!dispatch_cand(bufCN, nil, &pN, &g_metal_eval_candidate_us) ||
            !dispatch_cand(bufC1, nil, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufA.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufWg.contents, w_bytes) != fp_wg ||
            kont_fnv1a64_bytes(bufWu.contents, w_bytes) != fp_wu) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufC1.contents, bufCN.contents, c_row_bytes) != 0) return 0;
        if (memcmp(bufCBase.contents, bufCN.contents, c_bytes) != 0) return 0;

        /* Also certify fused up-LoRA UpBias mode (`sc_off_h = 1`) bit-for-bit against built-in strict Metal! */
        kont_eval_ptq1_params_t pUb = { batch_size, F, K, nb, 1ULL };
        os_unfair_lock_lock(&rt->pso_swap_lock);
        saved_pso = rt->pso_ptq1_swiglu_staged_0ulp;
        rt->pso_ptq1_swiglu_staged_0ulp = nil;
        os_unfair_lock_unlock(&rt->pso_swap_lock);
        int ub_base_ok = eval_run_cb(rt, NULL, ^(id<MTLComputeCommandEncoder> enc) {
            (void)kont_metal_ptq1_x3_encode_strict_swiglu_upbias_raw(
                rt, enc, bufA, bufWg, 0ULL, bufWu, 0ULL, bufCBase, bufUpBias, batch_size, F, K);
        });
        os_unfair_lock_lock(&rt->pso_swap_lock);
        rt->pso_ptq1_swiglu_staged_0ulp = saved_pso;
        os_unfair_lock_unlock(&rt->pso_swap_lock);
        if (!ub_base_ok || !dispatch_cand(bufCN, bufUpBias, &pUb, NULL)) return -4;
        if (memcmp(bufCBase.contents, bufCN.contents, c_bytes) != 0) return 0;
        /* Restore sc_off_h=0 result into bufCN for CPU oracle check below. */
        if (!dispatch_cand(bufCN, nil, &pN, NULL)) return -4;

        float *scratch = (float *)malloc((size_t)K * sizeof(float));
        if (!scratch) return -4;
        const float *cn = (const float *)bufCN.contents;
        const uint8_t *wgp = (const uint8_t *)bufWg.contents;
        const uint8_t *wup = (const uint8_t *)bufWu.contents;
        const uint32_t step = (F > 64u) ? (F / 32u) : 1u;
        int32_t ok = 1;
        for (uint32_t b = 0u; b < batch_size && ok; ++b) {
            for (uint32_t f = 0u; f < F; f += step) {
                float gv  = eval_ptq1_cpu_dot_row(ap + (size_t)b * K, wgp, f, K, scratch);
                float uv  = eval_ptq1_cpu_dot_row(ap + (size_t)b * K, wup, f, K, scratch);
                float ref = (gv / (1.0f + expf(-gv))) * uv;
                float got = cn[(size_t)b * F + f];
                if (!isfinite(got) || fabsf(got - ref) > 1e-3f) { ok = 0; break; }
            }
        }
        free(scratch);
        if (ok && out_pso) *out_pso = cand_pso;
        return ok;
    }
}

static int32_t eval_ptq1_multi_bm_internal(const char *msl_source, const char *fn_name,
                                           uint32_t dim, uint32_t batch_size,
                                           id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 128u || (dim % 128u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t Ns[3] = {
            (dim >= 4096u) ? 512u : 64u,
            (dim >= 4096u) ? 256u : 32u,
            (dim >= 4096u) ? 256u : 32u
        };
        const uint32_t K = dim, nb = K / 128u, bm = eval_q2t_parse_bm(fn_name);
        const size_t a_bytes = (size_t)batch_size * K * sizeof(float);
        id<MTLBuffer> bufA = eval_alloc_buf(rt, a_bytes);
        id<MTLBuffer> bufW[3], bufCN[3], bufCBase[3], bufC1[3];
        size_t w_bytes[3], c_row_bytes[3], c_bytes[3];
        uint64_t fp_w[3];
        if (!bufA) return -4;

        float *ap = (float *)bufA.contents;
        for (uint32_t b = 0u; b < batch_size; ++b)
            for (uint32_t k = 0u; k < K; ++k)
                ap[(size_t)b * K + k] = sinf(0.053f * (float)(k + 3u) + 0.17f * (float)(b + 1u)) * 0.25f;
        uint64_t fp_a = kont_fnv1a64_bytes(bufA.contents, a_bytes);

        for (uint32_t i = 0u; i < 3u; ++i) {
            w_bytes[i]     = (size_t)Ns[i] * nb * 28u;
            c_row_bytes[i] = (size_t)Ns[i] * sizeof(float);
            c_bytes[i]     = (size_t)batch_size * c_row_bytes[i];
            bufW[i]        = eval_alloc_buf(rt, w_bytes[i]);
            bufCN[i]       = eval_alloc_buf(rt, c_bytes[i]);
            bufCBase[i]    = eval_alloc_buf(rt, c_bytes[i]);
            bufC1[i]       = eval_alloc_buf(rt, c_row_bytes[i]);
            if (!bufW[i] || !bufCN[i] || !bufCBase[i] || !bufC1[i]) return -4;
            eval_ptq1_fill_matrix((uint8_t *)bufW[i].contents, Ns[i], nb, 0x27B20u + i);
            fp_w[i] = kont_fnv1a64_bytes(bufW[i].contents, w_bytes[i]);
        }

        const uint64_t zero_offs[3] = { 0ULL, 0ULL, 0ULL };
        const uint64_t *z_ptr = zero_offs;
        const uint32_t *ns_ptr = Ns;
        id<MTLBuffer> w0 = bufW[0], w1 = bufW[1], w2 = bufW[2];
        id<MTLBuffer> cb0 = bufCBase[0], cb1 = bufCBase[1], cb2 = bufCBase[2];

        os_unfair_lock_lock(&rt->pso_swap_lock);
        id<MTLComputePipelineState> saved_pso = rt->pso_ptq1_multi_staged_0ulp;
        rt->pso_ptq1_multi_staged_0ulp = nil;
        os_unfair_lock_unlock(&rt->pso_swap_lock);

        int base_ok = eval_run_cb(rt, &g_metal_eval_baseline_us, ^(id<MTLComputeCommandEncoder> enc) {
            id<MTLBuffer> ws[3] = { w0, w1, w2 };
            id<MTLBuffer> cs[3] = { cb0, cb1, cb2 };
            (void)kont_metal_ptq1_x3_encode_strict_multi_raw(
                rt, enc, bufA, 3u, ws, z_ptr, cs, ns_ptr, batch_size, K);
        });

        os_unfair_lock_lock(&rt->pso_swap_lock);
        rt->pso_ptq1_multi_staged_0ulp = saved_pso;
        os_unfair_lock_unlock(&rt->pso_swap_lock);
        if (!base_ok) return -4;

        const uint32_t cand_rn = (bm == 4u) ? 16u : 8u;
        kont_eval_ptq1_multi_params_t pN, p1;
        memset(&pN, 0, sizeof(pN));
        pN.B = batch_size; pN.K = K; pN.nb = nb; pN.n_projs = 3u;
        uint32_t cum = 0u;
        for (uint32_t i = 0u; i < 4u; ++i) {
            pN.N[i] = (i < 3u) ? Ns[i] : 0u;
            if (i < 3u) cum += (Ns[i] + cand_rn - 1u) / cand_rn;
            pN.tile_end[i] = cum;
        }
        p1 = pN; p1.B = 1u;

        int (^dispatch_cand)(id<MTLBuffer>, id<MTLBuffer>, id<MTLBuffer>,
                             const kont_eval_ptq1_multi_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLBuffer> c0, id<MTLBuffer> c1, id<MTLBuffer> c2,
                 const kont_eval_ptq1_multi_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:cand_pso];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:w0   offset:0 atIndex:1];
                [enc setBuffer:w1   offset:0 atIndex:2];
                [enc setBuffer:w2   offset:0 atIndex:3];
                [enc setBuffer:w0   offset:0 atIndex:4];
                [enc setBuffer:c0   offset:0 atIndex:5];
                [enc setBuffer:c1   offset:0 atIndex:6];
                [enc setBuffer:c2   offset:0 atIndex:7];
                [enc setBuffer:c0   offset:0 atIndex:8];
                [enc setBytes:p length:sizeof(*p) atIndex:9];
                [enc dispatchThreadgroups:MTLSizeMake(cum, (p->B + bm - 1u) / bm, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };
        if (!dispatch_cand(bufCN[0], bufCN[1], bufCN[2], &pN, &g_metal_eval_candidate_us) ||
            !dispatch_cand(bufC1[0], bufC1[1], bufC1[2], &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufA.contents, a_bytes) != fp_a) { kont_metal_eval_trip_fault(); return -3; }
        for (uint32_t i = 0u; i < 3u; ++i) {
            if (kont_fnv1a64_bytes(bufW[i].contents, w_bytes[i]) != fp_w[i]) {
                kont_metal_eval_trip_fault();
                return -3;
            }
            if (memcmp(bufC1[i].contents, bufCN[i].contents, c_row_bytes[i]) != 0) return 0;
            if (memcmp(bufCBase[i].contents, bufCN[i].contents, c_bytes[i]) != 0) return 0;
        }

        float *scratch = (float *)malloc((size_t)K * sizeof(float));
        if (!scratch) return -4;
        int32_t ok = 1;
        for (uint32_t i = 0u; i < 3u && ok; ++i) {
            const float *cn = (const float *)bufCN[i].contents;
            const uint8_t *wp = (const uint8_t *)bufW[i].contents;
            const uint32_t step = (Ns[i] > 32u) ? (Ns[i] / 16u) : 1u;
            for (uint32_t b = 0u; b < batch_size && ok; ++b) {
                for (uint32_t n = 0u; n < Ns[i]; n += step) {
                    float ref = eval_ptq1_cpu_dot_row(ap + (size_t)b * K, wp, n, K, scratch);
                    float got = cn[(size_t)b * Ns[i] + n];
                    if (!isfinite(got) || fabsf(got - ref) > 1e-3f) { ok = 0; break; }
                }
            }
        }
        free(scratch);
        if (ok && out_pso) *out_pso = cand_pso;
        return ok;
    }
}

int32_t kont_metal_eval_ptq1_gemm_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_ptq1_gemm_bm_internal(s, fn, d, b, NULL);
}

int32_t kont_metal_eval_ptq1_swiglu_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_ptq1_swiglu_bm_internal(s, fn, d, b, NULL);
}

int32_t kont_metal_eval_ptq1_multi_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_ptq1_multi_bm_internal(s, fn, d, b, NULL);
}

#endif /* KONTINUUM_METAL_EVAL_PTQ1_H */
