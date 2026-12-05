/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Isolated Apple Metal Bit-Exact Qualification Evaluators for All 6 Remaining
 * Fast Raw PTQ1_0 Pareto KDT Kernels from `shaders_ptq1_x3_fast.h`:
 *   0: `ptq1_gemm_bm4_tglut_nr4`   (slot 109, BM=4 NR=4 h2)
 *   1: `ptq1_gemm_bm8_tglut_nr2`   (slot 110, BM=8 NR=2 h1)
 *   2: `ptq1_swiglu_bm4_tglut_nr2` (slot 111, BM=4 NR=2 h2, UpBias=0/1)
 *   3: `ptq1_swiglu_bm8_tglut_nr1` (slot 112, BM=8 NR=1 h1, UpBias=0/1)
 *   4: `ptq1_amx_swiglu_64x32`     (slot 113, 64x32 Direct-A AMX, UpBias=0/1)
 *   5: `ptq1_amx_gemm_64x64`       (slot 114, 64x64 Direct-A AMX)
 * Included exclusively by `csrc/backends/metal/metal_eval_pso.m`.
 */

#ifndef KONTINUUM_METAL_EVAL_PTQ1_FAST_H
#define KONTINUUM_METAL_EVAL_PTQ1_FAST_H

static id<MTLComputePipelineState> ensure_base_x3_fast_pso(kont_metal_runtime_t *rt, int kind) {
    if (kind < 0 || kind >= 6) return nil;
    os_unfair_lock_lock(&rt->pso_swap_lock);
    id<MTLComputePipelineState> base = rt->base_pso_ptq1_x3_fast[kind];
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
    static NSString *const kNames[6] = {
        @"kont_msl_ptq1_gemm_bm4_tglut_4sg_nr4",
        @"kont_msl_ptq1_gemm_bm8_tglut_4sg_nr2",
        @"kont_msl_ptq1_fused_swiglu_bm4_tglut_4sg_nr2",
        @"kont_msl_ptq1_fused_swiglu_bm8_tglut_4sg_nr1",
        @"kont_msl_ptq1_amx_fused_swiglu_64x32_tglut_dirA",
        @"kont_msl_ptq1_amx_64x64_tglut_dirA"
    };
    id<MTLComputePipelineState> ps[6];
    for (int i = 0; i < 6; ++i) {
        ps[i] = kont_metal_compile_pso(rt->device, lib, kNames[i]);
        if (!ps[i]) return nil;
    }
    os_unfair_lock_lock(&rt->pso_swap_lock);
    for (int i = 0; i < 6; ++i) if (!rt->base_pso_ptq1_x3_fast[i]) rt->base_pso_ptq1_x3_fast[i] = ps[i];
    base = rt->base_pso_ptq1_x3_fast[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    return base;
}

static int32_t eval_ptq1_x3_fast_common(const char *msl_source, const char *fn_name,
                                        uint32_t dim, int kind,
                                        id<MTLComputePipelineState> __strong *out_pso) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return -2;
    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_x3_fast_pso(rt, kind);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_fast_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        static const uint32_t kB[6]    = { 7u,  11u,  7u,  11u, 65u, 65u };
        static const uint32_t kTileM[6]= { 4u,   8u,  4u,   8u, 64u, 64u };
        static const uint32_t kTileN[6]= { 16u,  8u,  8u,   4u, 32u, 64u };
        static const uint32_t kTG[6]   = { 128u, 128u, 128u, 128u, 128u, 256u };
        static const int      kDual[6] = { 0,    0,   1,    1,   1,   0 };
        static const int      kPad[6]  = { 0,    0,   0,    0,   1,   1 };

        const uint32_t B     = kB[kind];
        const uint32_t tm    = kTileM[kind];
        const uint32_t tn    = kTileN[kind];
        const uint32_t B_pad = kPad[kind] ? ((B + tm - 1u) & ~(tm - 1u)) : B;
        const uint32_t N     = 273u; /* unaligned tail coverage */
        const uint32_t K     = (dim >= 128u && (dim & 127u) == 0u) ? ((dim > 512u) ? 512u : dim) : 256u;
        const uint32_t nb    = K >> 7u;
        const uint32_t sent  = 16u;
        const size_t a_bytes = (size_t)B_pad * K * sizeof(uint16_t);
        const size_t w_bytes = (size_t)N * nb * 28u;
        const size_t c_elems = (size_t)B * N;
        const size_t c_bytes = (c_elems + sent) * sizeof(float);

        id<MTLBuffer> bufAf16 = eval_alloc_buf(rt, a_bytes);
        id<MTLBuffer> bufWg   = eval_alloc_buf(rt, w_bytes);
        id<MTLBuffer> bufWu   = kDual[kind] ? eval_alloc_buf(rt, w_bytes) : nil;
        id<MTLBuffer> bufUb   = kDual[kind] ? eval_alloc_buf(rt, c_elems * sizeof(float)) : nil;
        id<MTLBuffer> bufRef  = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufCand = eval_alloc_buf(rt, c_bytes);
        if (!bufAf16 || !bufWg || !bufRef || !bufCand || (kDual[kind] && (!bufWu || !bufUb))) return -4;

        memset(bufAf16.contents, 0, a_bytes);
        __fp16 *ah = (__fp16 *)bufAf16.contents;
        for (uint32_t i = 0u; i < B * K; ++i) {
            float v = (float)((int)((i * 19u + 7u) % 23u) - 11) * 0.0625f;
            ah[i] = (__fp16)v;
        }
        eval_ptq1_fill_matrix((uint8_t *)bufWg.contents, N, nb, 0xF0500u + (uint32_t)kind);
        if (kDual[kind]) {
            eval_ptq1_fill_matrix((uint8_t *)bufWu.contents, N, nb, 0xF0600u + (uint32_t)kind);
            float *ub = (float *)bufUb.contents;
            for (size_t i = 0; i < c_elems; ++i) ub[i] = ((float)((int)((i * 11u) % 15u) - 7)) * 0.05f;
        }
        const uint64_t fp_a  = kont_fnv1a64_bytes(bufAf16.contents, a_bytes);
        const uint64_t fp_wg = kont_fnv1a64_bytes(bufWg.contents, w_bytes);
        const uint64_t fp_wu = kDual[kind] ? kont_fnv1a64_bytes(bufWu.contents, w_bytes) : 0ULL;

        typedef struct { uint32_t B, N, K, nb; uint64_t sc_off_h; } kont_eval_x3_fast_p_t;
        const int n_modes = kDual[kind] ? 2 : 1;
        for (int mode = 0; mode < n_modes; ++mode) {
            kont_eval_x3_fast_p_t p = { B, N, K, nb, (uint64_t)mode };
            uint32_t *cu = (uint32_t *)bufCand.contents;
            for (uint32_t s = 0u; s < sent; ++s) cu[c_elems + s] = 0xDEADBEEFu;
            int (^run_one)(id<MTLComputePipelineState>, id<MTLBuffer>, _Atomic uint64_t *) =
                ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> out_buf, _Atomic uint64_t *metric) {
                return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                    [enc setComputePipelineState:pso];
                    [enc setBuffer:bufAf16 offset:0 atIndex:0];
                    [enc setBuffer:bufWg   offset:0 atIndex:1];
                    if (kDual[kind]) {
                        [enc setBuffer:bufWu   offset:0 atIndex:2];
                        [enc setBuffer:out_buf offset:0 atIndex:3];
                        [enc setBytes:&p       length:sizeof(p) atIndex:4];
                        [enc setBuffer:bufUb   offset:0 atIndex:5];
                    } else {
                        [enc setBuffer:out_buf offset:0 atIndex:2];
                        [enc setBytes:&p       length:sizeof(p) atIndex:3];
                    }
                    [enc dispatchThreadgroups:MTLSizeMake((N + tn - 1u) / tn, (B + tm - 1u) / tm, 1)
                        threadsPerThreadgroup:MTLSizeMake(kTG[kind], 1, 1)];
                });
            };
            if (!run_one(base_pso, bufRef,  &g_metal_eval_baseline_us) ||
                !run_one(cand_pso, bufCand, &g_metal_eval_candidate_us)) return -4;
            for (uint32_t s = 0u; s < sent; ++s) {
                if (cu[c_elems + s] != 0xDEADBEEFu) { kont_metal_eval_trip_fault(); return -3; }
            }
            if (memcmp(bufRef.contents, bufCand.contents, c_elems * sizeof(float)) != 0) return 0;
        }
        if (kont_fnv1a64_bytes(bufAf16.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufWg.contents, w_bytes) != fp_wg ||
            (kDual[kind] && kont_fnv1a64_bytes(bufWu.contents, w_bytes) != fp_wu)) {
            kont_metal_eval_trip_fault(); return -3;
        }
        if (out_pso) *out_pso = cand_pso;
        return 1;
    }
}

static int32_t eval_ptq1_fast_gemm_bm4_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_x3_fast_common(s, f, d, 0, o); }
static int32_t eval_ptq1_fast_gemm_bm8_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_x3_fast_common(s, f, d, 1, o); }
static int32_t eval_ptq1_fast_swiglu_bm4_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_x3_fast_common(s, f, d, 2, o); }
static int32_t eval_ptq1_fast_swiglu_bm8_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_x3_fast_common(s, f, d, 3, o); }
static int32_t eval_ptq1_amx_swiglu_64x32_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_x3_fast_common(s, f, d, 4, o); }
static int32_t eval_ptq1_amx_gemm_64x64_internal(const char *s, const char *f, uint32_t d, uint32_t b, id<MTLComputePipelineState> __strong *o) { (void)b; return eval_ptq1_x3_fast_common(s, f, d, 5, o); }

#endif /* KONTINUUM_METAL_EVAL_PTQ1_FAST_H */
