/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Isolated Apple Metal Bit-Exact Qualification Evaluators for Pure-AST Raw
 * `PTQ1_0` Direct-A `(8*MT)x32` TG-LUT AMX Kernels (`ptq1_amx_gemm_{8,16,24}x32`,
 * `ptq1_amx_swiglu_{8,16,24}x32`).
 * Included exclusively by `csrc/backends/metal/metal_eval_pso.m`.
 *
 * Verifies:
 *   1. FastCommodity `fastMathEnabled = YES` Metal JIT compilation of candidate MSL.
 *   2. Exact read-only FNV-1a integrity of `Ah`, `Wg`, `Wu`, and `UpBias`.
 *   3. Zero OOB writes via 16x `0xDEADBEEF` tail sentinels on unaligned `N=273`
 *      and both unaligned & aligned `B` (`MT=1:{5,8}`, `MT=2:{13,16}`, `MT=3:{19,24}`).
 *   4. Literal `memcmp == 0` bit-exactness against genesis `8x32` Direct-A AMX
 *      (including BOTH `UpBias=0` and `UpBias=1` for Fused SwiGLU!).
 */

#ifndef KONTINUUM_METAL_EVAL_PTQ1_AMX_H
#define KONTINUUM_METAL_EVAL_PTQ1_AMX_H

static id<MTLComputePipelineState> compile_fast_candidate_pso(kont_metal_runtime_t *rt,
                                                              const char *msl_source,
                                                              const char *fn_name) {
    uint64_t t0 = kont_now_us();
    NSString *srcStr = [NSString stringWithUTF8String:msl_source];
    NSString *fnStr  = [NSString stringWithUTF8String:fn_name];
    id<MTLComputePipelineState> pso = nil;
    if (srcStr && fnStr) {
        MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        opts.fastMathEnabled = YES;
#pragma clang diagnostic pop
        NSError *err = nil;
        id<MTLLibrary> lib = [rt->device newLibraryWithSource:srcStr options:opts error:&err];
        if (lib) pso = kont_metal_compile_pso(rt->device, lib, fnStr);
    }
    atomic_store_explicit(&g_metal_eval_compile_us, kont_now_us() - t0, memory_order_release);
    return pso;
}

static id<MTLComputePipelineState> ensure_base_ptq1_amx_8x32_pso(kont_metal_runtime_t *rt, int is_swiglu) {
    id<MTLComputePipelineState> __strong *slot = is_swiglu
        ? &rt->base_pso_ptq1_amx_swiglu_8x32 : &rt->base_pso_ptq1_amx_gemm_8x32;
    os_unfair_lock_lock(&rt->pso_swap_lock);
    id<MTLComputePipelineState> base = *slot;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    if (base) return base;

    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = YES;
#pragma clang diagnostic pop
    NSError *err = nil;
    id<MTLLibrary> lib = [rt->device newLibraryWithSource:kKontinuumMslPtq1X3FastPart options:opts error:&err];
    if (!lib) return nil;
    id<MTLComputePipelineState> pg = kont_metal_compile_pso(rt->device, lib, @"kont_msl_ptq1_amx_8x32_tglut_dirA");
    id<MTLComputePipelineState> ps = kont_metal_compile_pso(rt->device, lib, @"kont_msl_ptq1_amx_fused_swiglu_8x32_tglut_dirA");
    if (!pg || !ps) return nil;
    os_unfair_lock_lock(&rt->pso_swap_lock);
    if (!rt->base_pso_ptq1_amx_gemm_8x32)   rt->base_pso_ptq1_amx_gemm_8x32   = pg;
    if (!rt->base_pso_ptq1_amx_swiglu_8x32) rt->base_pso_ptq1_amx_swiglu_8x32 = ps;
    base = *slot;
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    return base;
}

static int32_t eval_ptq1_amx_mx32_common(const char *msl_source, const char *fn_name,
                                         uint32_t dim, uint32_t batch_size,
                                         uint32_t mt, int is_swiglu,
                                         id<MTLComputePipelineState> __strong *out_pso) {
    (void)batch_size;
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 128u || (dim % 128u) != 0u || mt < 1u || mt > 3u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_ptq1_amx_8x32_pso(rt, is_swiglu);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_fast_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t N = 273u, K = (dim > 512u) ? 512u : dim, nb = K / 128u;
        const uint32_t cand_bm = mt * 8u, B_pad = 32u, sent = 16u;
        const size_t a_bytes = (size_t)B_pad * K * sizeof(uint16_t);
        const size_t w_bytes = (size_t)N * nb * 28u;
        const size_t ub_bytes = (size_t)cand_bm * N * sizeof(float);
        const size_t c_bytes = (size_t)(cand_bm * N + sent) * sizeof(float);

        id<MTLBuffer> bufAf16 = eval_alloc_buf(rt, a_bytes);
        id<MTLBuffer> bufWg   = eval_alloc_buf(rt, w_bytes);
        id<MTLBuffer> bufWu   = is_swiglu ? eval_alloc_buf(rt, w_bytes) : nil;
        id<MTLBuffer> bufUb   = is_swiglu ? eval_alloc_buf(rt, ub_bytes) : nil;
        id<MTLBuffer> bufRef  = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufCand = eval_alloc_buf(rt, c_bytes);
        if (!bufAf16 || !bufWg || (is_swiglu && (!bufWu || !bufUb)) || !bufRef || !bufCand) return -4;

        __fp16 *ah = (__fp16 *)bufAf16.contents;
        memset(ah, 0, a_bytes);
        for (uint32_t b = 0u; b < cand_bm; ++b)
            for (uint32_t k = 0u; k < K; ++k)
                ah[(size_t)b * K + k] = (__fp16)(sinf(0.13f * (float)(b * K + k) + 0.2f) * 0.5f);
        eval_ptq1_fill_matrix((uint8_t *)bufWg.contents, N, nb, 0xA3201u + mt);
        if (is_swiglu) {
            eval_ptq1_fill_matrix((uint8_t *)bufWu.contents, N, nb, 0xA3211u + mt);
            float *ub = (float *)bufUb.contents;
            for (size_t i = 0; i < (size_t)cand_bm * N; ++i) ub[i] = cosf(0.09f * (float)i - 0.1f) * 0.25f;
        }
        uint64_t fp_a  = kont_fnv1a64_bytes(bufAf16.contents, a_bytes);
        uint64_t fp_wg = kont_fnv1a64_bytes(bufWg.contents, w_bytes);
        uint64_t fp_wu = is_swiglu ? kont_fnv1a64_bytes(bufWu.contents, w_bytes) : 0ULL;
        uint64_t fp_ub = is_swiglu ? kont_fnv1a64_bytes(bufUb.contents, ub_bytes) : 0ULL;

        const uint32_t bs[2] = { (mt == 1u) ? 5u : (cand_bm - 3u), cand_bm };
        const int n_modes = is_swiglu ? 2 : 1;
        for (int bi = 0; bi < 2; ++bi) {
            const uint32_t B = bs[bi];
            for (int mode = 0; mode < n_modes; ++mode) {
                kont_eval_ptq1_params_t prm = { B, N, K, nb, (mode == 1) ? 1ULL : 0ULL };
                uint32_t *cu = (uint32_t *)bufCand.contents;
                memset(bufRef.contents,  0, (size_t)B * N * sizeof(float));
                memset(bufCand.contents, 0, (size_t)B * N * sizeof(float));
                for (uint32_t s = 0u; s < sent; ++s) cu[(size_t)B * N + s] = 0xDEADBEEFu;

                int (^run_one)(id<MTLComputePipelineState>, id<MTLBuffer>, uint32_t, _Atomic uint64_t *) =
                    ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bout, uint32_t bm_tile, _Atomic uint64_t *metric) {
                    return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                        [enc setComputePipelineState:pso];
                        if (!is_swiglu) {
                            [enc setBuffer:bufAf16 offset:0 atIndex:0];
                            [enc setBuffer:bufWg   offset:0 atIndex:1];
                            [enc setBuffer:bout    offset:0 atIndex:2];
                            [enc setBytes:&prm length:sizeof(prm) atIndex:3];
                        } else {
                            id<MTLBuffer> ub_arg = (mode == 1) ? bufUb : bout;
                            [enc setBuffer:bufAf16 offset:0 atIndex:0];
                            [enc setBuffer:bufWg   offset:0 atIndex:1];
                            [enc setBuffer:bufWu   offset:0 atIndex:2];
                            [enc setBuffer:bout    offset:0 atIndex:3];
                            [enc setBytes:&prm length:sizeof(prm) atIndex:4];
                            [enc setBuffer:ub_arg  offset:0 atIndex:5];
                        }
                        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + bm_tile - 1u) / bm_tile, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    });
                };

                _Atomic uint64_t *m_base = (bi == 1 && mode == 0) ? &g_metal_eval_baseline_us : NULL;
                _Atomic uint64_t *m_cand = (bi == 1 && mode == 0) ? &g_metal_eval_candidate_us : NULL;
                if (!run_one(base_pso, bufRef,  8u,      m_base) ||
                    !run_one(cand_pso, bufCand, cand_bm, m_cand)) return -4;

                for (uint32_t s = 0u; s < sent; ++s) {
                    if (cu[(size_t)B * N + s] != 0xDEADBEEFu) {
                        kont_metal_eval_trip_fault();
                        return -3;
                    }
                }
                if (memcmp(bufRef.contents, bufCand.contents, (size_t)B * N * sizeof(float)) != 0) return 0;
            }
        }

        if (kont_fnv1a64_bytes(bufAf16.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufWg.contents, w_bytes) != fp_wg ||
            (is_swiglu && (kont_fnv1a64_bytes(bufWu.contents, w_bytes) != fp_wu ||
                           kont_fnv1a64_bytes(bufUb.contents, ub_bytes) != fp_ub))) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (out_pso) *out_pso = cand_pso;
        return 1;
    }
}

static int32_t eval_ptq1_amx_gemm_8x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_ptq1_amx_mx32_common(s, f, d, b, 1u, 0, o);
}
static int32_t eval_ptq1_amx_gemm_16x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_ptq1_amx_mx32_common(s, f, d, b, 2u, 0, o);
}
static int32_t eval_ptq1_amx_gemm_24x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_ptq1_amx_mx32_common(s, f, d, b, 3u, 0, o);
}
static int32_t eval_ptq1_amx_swiglu_8x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_ptq1_amx_mx32_common(s, f, d, b, 1u, 1, o);
}
static int32_t eval_ptq1_amx_swiglu_16x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_ptq1_amx_mx32_common(s, f, d, b, 2u, 1, o);
}
static int32_t eval_ptq1_amx_swiglu_24x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) {
    return eval_ptq1_amx_mx32_common(s, f, d, b, 3u, 1, o);
}

#endif /* KONTINUUM_METAL_EVAL_PTQ1_AMX_H */
