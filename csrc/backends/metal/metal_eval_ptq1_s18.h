/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Isolated Apple Metal Bit-Exact Qualification Evaluators for Stage XVIII-1
 * (ADR-0069) 2x-Occupancy CLUT AMX & B=1 NR=4 Half2 Roofline Kernels:
 *   - `ptq1_amx_gemm_{8x64,16x32,32x32}_clut`
 *   - `ptq1_amx_swiglu_{16x32,32x32}_clut` (with UpBias=0/1)
 *   - `ptq1_b1_{gemv,swiglu,multi}_nr4`
 * Included exclusively by `csrc/backends/metal/metal_eval_pso.m`.
 */

#ifndef KONTINUUM_METAL_EVAL_PTQ1_S18_H
#define KONTINUUM_METAL_EVAL_PTQ1_S18_H

static inline uint16_t eval_s18_trit_to_f16(int t) {
    return (t < 0) ? 0xBC00u : ((t > 0) ? 0x3C00u : 0x0000u);
}

static void eval_s18_fill_clut(id<MTLBuffer> buf4, id<MTLBuffer> buf1) {
    uint16_t *l4 = (uint16_t *)buf4.contents;
    uint16_t *l1 = (uint16_t *)buf1.contents;
    for (uint32_t i = 0u; i < 256u; ++i) {
        l4[i * 4u + 0u] = eval_s18_trit_to_f16((int)(((i *  1u) & 255u) * 3u >> 8u) - 1);
        l4[i * 4u + 1u] = eval_s18_trit_to_f16((int)(((i *  3u) & 255u) * 3u >> 8u) - 1);
        l4[i * 4u + 2u] = eval_s18_trit_to_f16((int)(((i *  9u) & 255u) * 3u >> 8u) - 1);
        l4[i * 4u + 3u] = eval_s18_trit_to_f16((int)(((i * 27u) & 255u) * 3u >> 8u) - 1);
        l1[i]           = eval_s18_trit_to_f16((int)(((i * 81u) & 255u) * 3u >> 8u) - 1);
    }
}

static id<MTLComputePipelineState> ensure_base_s18_pso(kont_metal_runtime_t *rt, int kind) {
    id<MTLComputePipelineState> __strong *slots[7] = {
        &rt->base_pso_ptq1_s18_amx_gemm_clut[1],
        &rt->base_pso_ptq1_s18_amx_gemm_clut[2],
        &rt->base_pso_ptq1_s18_amx_swiglu_clut[0],
        &rt->base_pso_ptq1_s18_amx_swiglu_clut[1],
        &rt->base_pso_ptq1_s18_b1_nr4[0],
        &rt->base_pso_ptq1_s18_b1_nr4[1],
        &rt->base_pso_ptq1_s18_b1_nr4[2]
    };
    if (kind < 0 || kind >= 7) return nil;
    os_unfair_lock_lock(&rt->pso_swap_lock);
    id<MTLComputePipelineState> base = *slots[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    if (base) return base;

    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    opts.fastMathEnabled = YES;
#pragma clang diagnostic pop
    NSError *err = nil;
    id<MTLLibrary> lib = [rt->device newLibraryWithSource:kKontinuumMslPtq1S18RooflinePart options:opts error:&err];
    if (!lib) return nil;
    static NSString *const kNames[7] = {
        @"kont_msl_ptq1_amx_16x32_clut_s128",
        @"kont_msl_ptq1_amx_32x32_clut_s128",
        @"kont_msl_ptq1_amx_swiglu_16x32_clut_s128",
        @"kont_msl_ptq1_amx_swiglu_32x32_clut_s128",
        @"kont_msl_ptq1_gemv_b1_tglut_4sg_nr4",
        @"kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr4",
        @"kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr4"
    };
    id<MTLComputePipelineState> ps[7];
    for (int i = 0; i < 7; ++i) {
        ps[i] = kont_metal_compile_pso(rt->device, lib, kNames[i]);
        if (!ps[i]) return nil;
    }
    os_unfair_lock_lock(&rt->pso_swap_lock);
    for (int i = 0; i < 7; ++i) if (!*slots[i]) *slots[i] = ps[i];
    base = *slots[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    return base;
}

static int32_t eval_ptq1_s18_clut_amx_common(const char *msl_source, const char *fn_name,
                                             uint32_t dim, uint32_t tm, uint32_t tn,
                                             int is_swiglu, int base_kind,
                                             id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 128u || (dim % 128u) != 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_s18_pso(rt, base_kind);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_fast_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t N = 273u, K = (dim > 512u) ? 512u : dim, nb = K / 128u, sent = 16u;
        const size_t a_bytes  = (size_t)tm * K * sizeof(uint16_t);
        const size_t w_bytes  = (size_t)N * nb * 28u;
        const size_t ub_bytes = (size_t)tm * N * sizeof(float);
        const size_t c_bytes  = (size_t)(tm * N + sent) * sizeof(float);
        const size_t l4_bytes = 256u * 4u * sizeof(uint16_t);
        const size_t l1_bytes = 256u * sizeof(uint16_t);

        id<MTLBuffer> bufAf16 = eval_alloc_buf(rt, a_bytes);
        id<MTLBuffer> bufWg   = eval_alloc_buf(rt, w_bytes);
        id<MTLBuffer> bufWu   = is_swiglu ? eval_alloc_buf(rt, w_bytes) : nil;
        id<MTLBuffer> bufUb   = is_swiglu ? eval_alloc_buf(rt, ub_bytes) : nil;
        id<MTLBuffer> bufL4   = eval_alloc_buf(rt, l4_bytes);
        id<MTLBuffer> bufL1   = eval_alloc_buf(rt, l1_bytes);
        id<MTLBuffer> bufRef  = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufCand = eval_alloc_buf(rt, c_bytes);
        if (!bufAf16 || !bufWg || (is_swiglu && (!bufWu || !bufUb)) || !bufL4 || !bufL1 || !bufRef || !bufCand) return -4;

        __fp16 *ah = (__fp16 *)bufAf16.contents;
        for (uint32_t i = 0u; i < tm * K; ++i) ah[i] = (__fp16)(sinf(0.11f * (float)i + 0.3f) * 0.5f);
        eval_ptq1_fill_matrix((uint8_t *)bufWg.contents, N, nb, 0xC1801u + tm);
        if (is_swiglu) {
            eval_ptq1_fill_matrix((uint8_t *)bufWu.contents, N, nb, 0xC1811u + tm);
            float *ub = (float *)bufUb.contents;
            for (size_t i = 0; i < (size_t)tm * N; ++i) ub[i] = cosf(0.07f * (float)i - 0.2f) * 0.25f;
        }
        eval_s18_fill_clut(bufL4, bufL1);

        uint64_t fp_a  = kont_fnv1a64_bytes(bufAf16.contents, a_bytes);
        uint64_t fp_wg = kont_fnv1a64_bytes(bufWg.contents, w_bytes);
        uint64_t fp_wu = is_swiglu ? kont_fnv1a64_bytes(bufWu.contents, w_bytes) : 0ULL;
        uint64_t fp_ub = is_swiglu ? kont_fnv1a64_bytes(bufUb.contents, ub_bytes) : 0ULL;
        uint64_t fp_l4 = kont_fnv1a64_bytes(bufL4.contents, l4_bytes);
        uint64_t fp_l1 = kont_fnv1a64_bytes(bufL1.contents, l1_bytes);

        const uint32_t bs[2] = { tm - 3u, tm };
        const int n_modes = is_swiglu ? 2 : 1;
        for (int bi = 0; bi < 2; ++bi) {
            const uint32_t B = bs[bi];
            for (int mode = 0; mode < n_modes; ++mode) {
                kont_eval_ptq1_params_t prm = { B, N, K, nb, (mode == 1) ? 1ULL : 0ULL };
                uint32_t *cu = (uint32_t *)bufCand.contents;
                memset(bufRef.contents,  0, (size_t)B * N * sizeof(float));
                memset(bufCand.contents, 0, (size_t)B * N * sizeof(float));
                for (uint32_t s = 0u; s < sent; ++s) cu[(size_t)B * N + s] = 0xDEADBEEFu;

                int (^run_one)(id<MTLComputePipelineState>, id<MTLBuffer>, _Atomic uint64_t *) =
                    ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bout, _Atomic uint64_t *metric) {
                    return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                        [enc setComputePipelineState:pso];
                        if (!is_swiglu) {
                            [enc setBuffer:bufAf16 offset:0 atIndex:0];
                            [enc setBuffer:bufWg   offset:0 atIndex:1];
                            [enc setBuffer:bout    offset:0 atIndex:2];
                            [enc setBytes:&prm length:sizeof(prm) atIndex:3];
                            [enc setBuffer:bufL4   offset:0 atIndex:4];
                            [enc setBuffer:bufL1   offset:0 atIndex:5];
                        } else {
                            id<MTLBuffer> ub_arg = (mode == 1) ? bufUb : bout;
                            [enc setBuffer:bufAf16 offset:0 atIndex:0];
                            [enc setBuffer:bufWg   offset:0 atIndex:1];
                            [enc setBuffer:bufWu   offset:0 atIndex:2];
                            [enc setBuffer:bout    offset:0 atIndex:3];
                            [enc setBytes:&prm length:sizeof(prm) atIndex:4];
                            [enc setBuffer:ub_arg  offset:0 atIndex:5];
                            [enc setBuffer:bufL4   offset:0 atIndex:6];
                            [enc setBuffer:bufL1   offset:0 atIndex:7];
                        }
                        [enc dispatchThreadgroups:MTLSizeMake((N + tn - 1u) / tn, (B + tm - 1u) / tm, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    });
                };

                _Atomic uint64_t *m_base = (bi == 1 && mode == 0) ? &g_metal_eval_baseline_us : NULL;
                _Atomic uint64_t *m_cand = (bi == 1 && mode == 0) ? &g_metal_eval_candidate_us : NULL;
                if (!run_one(base_pso, bufRef,  m_base) ||
                    !run_one(cand_pso, bufCand, m_cand)) return -4;

                for (uint32_t s = 0u; s < sent; ++s) {
                    if (cu[(size_t)B * N + s] != 0xDEADBEEFu) { kont_metal_eval_trip_fault(); return -3; }
                }
                if (memcmp(bufRef.contents, bufCand.contents, (size_t)B * N * sizeof(float)) != 0) return 0;
            }
        }
        if (kont_fnv1a64_bytes(bufAf16.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufWg.contents, w_bytes) != fp_wg ||
            kont_fnv1a64_bytes(bufL4.contents, l4_bytes) != fp_l4 ||
            kont_fnv1a64_bytes(bufL1.contents, l1_bytes) != fp_l1 ||
            (is_swiglu && (kont_fnv1a64_bytes(bufWu.contents, w_bytes) != fp_wu ||
                           kont_fnv1a64_bytes(bufUb.contents, ub_bytes) != fp_ub))) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (out_pso) *out_pso = cand_pso;
        return 1;
    }
}

static int32_t eval_ptq1_s18_b1_nr4_common(const char *msl_source, const char *fn_name,
                                           uint32_t dim, int kind, /* 0=gemv, 1=swiglu, 2=multi */
                                           id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 128u || (dim % 128u) != 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_s18_pso(rt, 4 + kind);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_fast_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t N = 273u, K = (dim > 512u) ? 512u : dim, nb = K / 128u, sent = 16u;
        const size_t a_bytes = (size_t)K * sizeof(uint16_t);
        const size_t w_bytes = (size_t)N * nb * 28u;
        id<MTLBuffer> bufAf16 = eval_alloc_buf(rt, a_bytes);
        if (!bufAf16) return -4;
        __fp16 *ah = (__fp16 *)bufAf16.contents;
        for (uint32_t k = 0u; k < K; ++k) ah[k] = (__fp16)(sinf(0.091f * (float)k + 0.1f) * 0.5f);
        uint64_t fp_a = kont_fnv1a64_bytes(bufAf16.contents, a_bytes);

        if (kind < 2) {
            const int is_sw = (kind == 1);
            id<MTLBuffer> bufWg   = eval_alloc_buf(rt, w_bytes);
            id<MTLBuffer> bufWu   = is_sw ? eval_alloc_buf(rt, w_bytes) : nil;
            id<MTLBuffer> bufUb   = is_sw ? eval_alloc_buf(rt, (size_t)N * sizeof(float)) : nil;
            id<MTLBuffer> bufRef  = eval_alloc_buf(rt, (size_t)(N + sent) * sizeof(float));
            id<MTLBuffer> bufCand = eval_alloc_buf(rt, (size_t)(N + sent) * sizeof(float));
            if (!bufWg || (is_sw && (!bufWu || !bufUb)) || !bufRef || !bufCand) return -4;
            eval_ptq1_fill_matrix((uint8_t *)bufWg.contents, N, nb, 0xB1001u);
            if (is_sw) {
                eval_ptq1_fill_matrix((uint8_t *)bufWu.contents, N, nb, 0xB1002u);
                float *ub = (float *)bufUb.contents;
                for (uint32_t i = 0u; i < N; ++i) ub[i] = cosf(0.13f * (float)i) * 0.2f;
            }
            uint64_t fp_wg = kont_fnv1a64_bytes(bufWg.contents, w_bytes);
            const int n_modes = is_sw ? 2 : 1;
            for (int mode = 0; mode < n_modes; ++mode) {
                kont_eval_ptq1_params_t prm = { 1u, N, K, nb, (mode == 1) ? 1ULL : 0ULL };
                uint32_t *cu = (uint32_t *)bufCand.contents;
                for (uint32_t s = 0u; s < sent; ++s) cu[N + s] = 0xDEADBEEFu;
                int (^run_b1)(id<MTLComputePipelineState>, id<MTLBuffer>, _Atomic uint64_t *) =
                    ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bout, _Atomic uint64_t *metric) {
                    return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                        [enc setComputePipelineState:pso];
                        [enc setBuffer:bufAf16 offset:0 atIndex:0];
                        [enc setBuffer:bufWg   offset:0 atIndex:1];
                        if (!is_sw) {
                            [enc setBuffer:bout offset:0 atIndex:2];
                            [enc setBytes:&prm length:sizeof(prm) atIndex:3];
                        } else {
                            [enc setBuffer:bufWu offset:0 atIndex:2];
                            [enc setBuffer:bout  offset:0 atIndex:3];
                            [enc setBytes:&prm length:sizeof(prm) atIndex:4];
                            [enc setBuffer:(mode == 1 ? bufUb : bout) offset:0 atIndex:5];
                        }
                        [enc dispatchThreadgroups:MTLSizeMake((N + 15u) / 16u, 1, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    });
                };
                if (!run_b1(base_pso, bufRef,  mode == 0 ? &g_metal_eval_baseline_us : NULL) ||
                    !run_b1(cand_pso, bufCand, mode == 0 ? &g_metal_eval_candidate_us : NULL)) return -4;
                for (uint32_t s = 0u; s < sent; ++s) if (cu[N + s] != 0xDEADBEEFu) { kont_metal_eval_trip_fault(); return -3; }
                if (memcmp(bufRef.contents, bufCand.contents, (size_t)N * sizeof(float)) != 0) return 0;
            }
            if (kont_fnv1a64_bytes(bufAf16.contents, a_bytes) != fp_a ||
                kont_fnv1a64_bytes(bufWg.contents, w_bytes) != fp_wg) { kont_metal_eval_trip_fault(); return -3; }
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }

        /* kind == 2: B=1 NR=4 Fused 3-Projection Multi */
        const uint32_t ns[4] = { 128u, 64u, 48u, 0u };
        const uint32_t n_tot = ns[0] + ns[1] + ns[2];
        id<MTLBuffer> w[4], cref[4], ccand[4];
        for (int i = 0; i < 3; ++i) {
            w[i]     = eval_alloc_buf(rt, (size_t)ns[i] * nb * 28u);
            cref[i]  = eval_alloc_buf(rt, (size_t)(ns[i] + sent) * sizeof(float));
            ccand[i] = eval_alloc_buf(rt, (size_t)(ns[i] + sent) * sizeof(float));
            if (!w[i] || !cref[i] || !ccand[i]) return -4;
            eval_ptq1_fill_matrix((uint8_t *)w[i].contents, ns[i], nb, 0xB1100u + (uint32_t)i);
            uint32_t *cu = (uint32_t *)ccand[i].contents;
            for (uint32_t s = 0u; s < sent; ++s) cu[ns[i] + s] = 0xDEADBEEFu;
        }
        w[3] = w[0]; cref[3] = cref[0]; ccand[3] = ccand[0];
        typedef struct { uint32_t B, K, nb, n_outs, n0, n1, n2, n3; uint64_t sc0, sc1, sc2, sc3; } kont_eval_s18_mp_t;
        kont_eval_s18_mp_t mp = { 1u, K, nb, 3u, ns[0], ns[1], ns[2], 0u, 0ULL, 0ULL, 0ULL, 0ULL };
        id<MTLBuffer> w0 = w[0], w1 = w[1], w2 = w[2], w3 = w[3];
        int (^run_mp)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>, id<MTLBuffer>, id<MTLBuffer>, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> c0, id<MTLBuffer> c1, id<MTLBuffer> c2, id<MTLBuffer> c3, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bufAf16 offset:0 atIndex:0];
                [enc setBuffer:w0 offset:0 atIndex:1];
                [enc setBuffer:w1 offset:0 atIndex:2];
                [enc setBuffer:w2 offset:0 atIndex:3];
                [enc setBuffer:w3 offset:0 atIndex:4];
                [enc setBuffer:c0 offset:0 atIndex:5];
                [enc setBuffer:c1 offset:0 atIndex:6];
                [enc setBuffer:c2 offset:0 atIndex:7];
                [enc setBuffer:c3 offset:0 atIndex:8];
                [enc setBytes:&mp length:sizeof(mp) atIndex:9];
                [enc dispatchThreadgroups:MTLSizeMake((n_tot + 15u) / 16u, 1, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };
        if (!run_mp(base_pso, cref[0],  cref[1],  cref[2],  cref[3],  &g_metal_eval_baseline_us) ||
            !run_mp(cand_pso, ccand[0], ccand[1], ccand[2], ccand[3], &g_metal_eval_candidate_us)) return -4;
        if (kont_fnv1a64_bytes(bufAf16.contents, a_bytes) != fp_a) { kont_metal_eval_trip_fault(); return -3; }
        for (int i = 0; i < 3; ++i) {
            uint32_t *cu = (uint32_t *)ccand[i].contents;
            for (uint32_t s = 0u; s < sent; ++s) if (cu[ns[i] + s] != 0xDEADBEEFu) { kont_metal_eval_trip_fault(); return -3; }
            if (memcmp(cref[i].contents, ccand[i].contents, (size_t)ns[i] * sizeof(float)) != 0) return 0;
        }
        if (out_pso) *out_pso = cand_pso;
        return 1;
    }
}

static int32_t eval_ptq1_s18_gemm_16x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_s18_clut_amx_common(s, f, d, 16u, 32u, 0, 0, o); }
static int32_t eval_ptq1_s18_gemm_32x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_s18_clut_amx_common(s, f, d, 32u, 32u, 0, 1, o); }
static int32_t eval_ptq1_s18_swiglu_16x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_s18_clut_amx_common(s, f, d, 16u, 32u, 1, 2, o); }
static int32_t eval_ptq1_s18_swiglu_32x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_s18_clut_amx_common(s, f, d, 32u, 32u, 1, 3, o); }
static int32_t eval_ptq1_s18_b1_gemv_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_s18_b1_nr4_common(s, f, d, 0, o); }
static int32_t eval_ptq1_s18_b1_swiglu_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_s18_b1_nr4_common(s, f, d, 1, o); }
static int32_t eval_ptq1_s18_b1_multi_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_s18_b1_nr4_common(s, f, d, 2, o); }

#endif /* KONTINUUM_METAL_EVAL_PTQ1_S18_H */
