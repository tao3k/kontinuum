/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Isolated Apple Metal 0-ULP Evaluators for Fused & Standalone FWHT Shaders
 * (`rmsnorm_fwht_f32`, `residual_rmsnorm_fwht_f32`, `gdn_v_perm_fwht_f32`,
 *  `fwht_f32`, `sigmoid_gate_fwht_f32`).
 * Included exclusively by `csrc/backends/metal/metal_eval_pso.m`.
 */

static id<MTLComputePipelineState> ensure_base_fwht_pso(kont_metal_runtime_t *rt, int kind) {
    id<MTLComputePipelineState> __strong *slots[5] = {
        &rt->base_pso_rmsnorm_fwht_0ulp, &rt->base_pso_residual_rmsnorm_fwht_0ulp,
        &rt->base_pso_gdn_v_perm_fwht_0ulp, &rt->base_pso_fwht_0ulp,
        &rt->base_pso_sigmoid_gate_fwht_0ulp
    };
    os_unfair_lock_lock(&rt->pso_swap_lock);
    id<MTLComputePipelineState> base = *slots[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    if (base) return base;

    NSString *fullSrc = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\n%@\n",
                         kKontinuumMslLoopedDepthPart];
    NSError *err = nil;
    id<MTLLibrary> lib = [rt->device newLibraryWithSource:fullSrc options:make_strict_msl_opts() error:&err];
    if (!lib) return nil;
    static NSString *const kNames[5] = {
        @"kont_msl_qwen35_rmsnorm_fwht_f32_0ulp", @"kont_msl_qwen35_residual_rmsnorm_fwht_f32_0ulp",
        @"kont_msl_qwen35_gdn_v_perm_fwht_f32_0ulp", @"kont_msl_looped_fwht_f32_0ulp",
        @"kont_msl_qwen35_sigmoid_gate_fwht_f32_0ulp"
    };
    id<MTLComputePipelineState> ps[5];
    for (int i = 0; i < 5; ++i) {
        ps[i] = kont_metal_compile_pso(rt->device, lib, kNames[i]);
        if (!ps[i]) return nil;
    }
    os_unfair_lock_lock(&rt->pso_swap_lock);
    for (int i = 0; i < 5; ++i) if (!*slots[i]) *slots[i] = ps[i];
    base = *slots[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    return base;
}

static uint32_t choose_fwht_eval_block(uint32_t dim) {
    static const uint32_t kCand[4] = {1024u, 256u, 128u, 64u};
    for (int i = 0; i < 4; ++i) if (dim >= kCand[i] && (dim % kCand[i]) == 0u) return kCand[i];
    return 32u;
}

static int32_t eval_fwht_common(const char *msl_source, const char *fn_name,
                                uint32_t dim, uint32_t batch_size, int is_res,
                                id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 32u || (dim % 32u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_fwht_pso(rt, is_res);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        uint32_t blk = choose_fwht_eval_block(dim);
        size_t row_bytes = (size_t)dim * sizeof(float), x_bytes = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufXBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXCand  = is_res ? eval_alloc_buf(rt, x_bytes)   : bufXBase;
        id<MTLBuffer> bufXCand1 = is_res ? eval_alloc_buf(rt, row_bytes) : bufXBase;
        id<MTLBuffer> bufAdd    = is_res ? eval_alloc_buf(rt, x_bytes)   : nil;
        id<MTLBuffer> bufW      = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufSigns  = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufYBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufRBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufYCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufRCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufYCand1 = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufRCand1 = eval_alloc_buf(rt, row_bytes);
        if (!bufXBase || !bufXCand || !bufXCand1 || (is_res && !bufAdd) || !bufW || !bufSigns ||
            !bufYBase || !bufRBase || !bufYCand || !bufRCand || !bufYCand1 || !bufRCand1) return -4;

        float *xb = (float *)bufXBase.contents, *ad = is_res ? (float *)bufAdd.contents : NULL;
        float *w  = (float *)bufW.contents;
        for (uint32_t i = 0u; i < dim; ++i) w[i] = 0.75f + 0.001f * (float)(i % 31u);
        eval_fill_signs((float *)bufSigns.contents, dim);
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t i = 0u; i < dim; ++i) {
                size_t idx = (size_t)b * dim + i;
                xb[idx] = sinf(0.11f * (float)(i + 1u) + 0.29f * (float)(b + 1u));
                if (ad) ad[idx] = cosf(0.07f * (float)(i + 1u) + 0.19f * (float)(b + 1u)) * 0.25f;
            }
        }
        if (is_res) {
            memcpy(bufXCand.contents,  bufXBase.contents, x_bytes);
            memcpy(bufXCand1.contents, bufXBase.contents, row_bytes);
        }
        uint64_t fp_ro0 = kont_fnv1a64_bytes(is_res ? bufAdd.contents : bufXBase.contents, x_bytes);
        uint64_t fp_w   = kont_fnv1a64_bytes(bufW.contents, row_bytes);
        uint64_t fp_s   = kont_fnv1a64_bytes(bufSigns.contents, row_bytes);

        typedef struct { uint32_t B, H; float eps; uint32_t block; } kont_eval_rms_fwht_params_t;
        kont_eval_rms_fwht_params_t pN = { batch_size, dim, 1e-6f, blk }, p1 = { 1u, dim, 1e-6f, blk };

        int (^dispatch_fwht)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>, id<MTLBuffer>,
                             const kont_eval_rms_fwht_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bx, id<MTLBuffer> by, id<MTLBuffer> br,
                 const kont_eval_rms_fwht_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bx offset:0 atIndex:0];
                uint32_t idx = 1u;
                if (is_res) [enc setBuffer:bufAdd offset:0 atIndex:idx++];
                [enc setBuffer:bufW     offset:0 atIndex:idx++];
                [enc setBuffer:bufSigns offset:0 atIndex:idx++];
                [enc setBuffer:by       offset:0 atIndex:idx++];
                [enc setBuffer:br       offset:0 atIndex:idx++];
                [enc setBytes:p length:sizeof(*p) atIndex:idx];
                [enc dispatchThreadgroups:MTLSizeMake(p->B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            });
        };

        if (!dispatch_fwht(base_pso, bufXBase,  bufYBase,  bufRBase,  &pN, &g_metal_eval_baseline_us) ||
            !dispatch_fwht(cand_pso, bufXCand,  bufYCand,  bufRCand,  &pN, &g_metal_eval_candidate_us) ||
            !dispatch_fwht(cand_pso, bufXCand1, bufYCand1, bufRCand1, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(is_res ? bufAdd.contents : bufXBase.contents, x_bytes) != fp_ro0 ||
            kont_fnv1a64_bytes(bufW.contents, row_bytes) != fp_w ||
            kont_fnv1a64_bytes(bufSigns.contents, row_bytes) != fp_s) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        int ok = (memcmp(bufYBase.contents, bufYCand.contents, x_bytes) == 0) &&
                 (memcmp(bufRBase.contents, bufRCand.contents, x_bytes) == 0) &&
                 (memcmp(bufYCand1.contents, bufYCand.contents, row_bytes) == 0) &&
                 (memcmp(bufRCand1.contents, bufRCand.contents, row_bytes) == 0);
        if (is_res) {
            ok = ok && (memcmp(bufXBase.contents, bufXCand.contents, x_bytes) == 0) &&
                       (memcmp(bufXCand1.contents, bufXCand.contents, row_bytes) == 0);
        }
        if (ok) { if (out_pso) *out_pso = cand_pso; return 1; }
        return 0;
    }
}

int32_t kont_metal_eval_rmsnorm_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_fwht_common(s, fn, d, b, 0, NULL);
}
int32_t kont_metal_eval_residual_rmsnorm_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_fwht_common(s, fn, d, b, 1, NULL);
}

static int32_t eval_gdn_v_perm_fwht_internal(const char *msl_source, const char *fn_name,
                                             uint32_t dim, uint32_t batch_size,
                                             id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 32u || (dim % 32u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_fwht_pso(rt, 2);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        uint32_t d_v = (dim >= 256u && (dim % 256u) == 0u) ? 128u
                     : ((dim >= 128u && (dim % 128u) == 0u) ? 64u : 32u);
        uint32_t n_v = dim / d_v, n_k = (n_v >= 2u && (n_v % 2u) == 0u) ? (n_v / 2u) : n_v;
        uint32_t blk = choose_fwht_eval_block(dim), tg = (blk < 32u) ? 32u : ((blk > 256u) ? 256u : blk);
        size_t row_bytes = (size_t)dim * sizeof(float), x_bytes = (size_t)batch_size * row_bytes;

        id<MTLBuffer> bufSrc      = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufSigns    = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufGrpBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufRotBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufGrpCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufRotCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufGrpCand1 = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufRotCand1 = eval_alloc_buf(rt, row_bytes);
        if (!bufSrc || !bufSigns || !bufGrpBase || !bufRotBase ||
            !bufGrpCand || !bufRotCand || !bufGrpCand1 || !bufRotCand1) return -4;

        float *src = (float *)bufSrc.contents;
        eval_fill_signs((float *)bufSigns.contents, dim);
        for (uint32_t b = 0u; b < batch_size; ++b)
            for (uint32_t i = 0u; i < dim; ++i)
                src[(size_t)b * dim + i] = sinf(0.13f * (float)(i + 1u) + 0.31f * (float)(b + 1u));
        uint64_t fp_src = kont_fnv1a64_bytes(bufSrc.contents, x_bytes);
        uint64_t fp_s   = kont_fnv1a64_bytes(bufSigns.contents, row_bytes);

        typedef struct { uint32_t B, n_k, n_v, d_v, block, write_grouped; } kont_eval_gdn_perm_fwht_params_t;
        kont_eval_gdn_perm_fwht_params_t pN = { batch_size, n_k, n_v, d_v, blk, 1u };
        kont_eval_gdn_perm_fwht_params_t p1 = { 1u, n_k, n_v, d_v, blk, 1u };

        int (^dispatch_gdn)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>,
                            const kont_eval_gdn_perm_fwht_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bgrp, id<MTLBuffer> brot,
                 const kont_eval_gdn_perm_fwht_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bufSrc   offset:0 atIndex:0];
                [enc setBuffer:bufSigns offset:0 atIndex:1];
                [enc setBuffer:bgrp     offset:0 atIndex:2];
                [enc setBuffer:brot     offset:0 atIndex:3];
                [enc setBytes:p length:sizeof(*p) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(dim / blk, p->B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
            });
        };

        if (!dispatch_gdn(base_pso, bufGrpBase,  bufRotBase,  &pN, &g_metal_eval_baseline_us) ||
            !dispatch_gdn(cand_pso, bufGrpCand,  bufRotCand,  &pN, &g_metal_eval_candidate_us) ||
            !dispatch_gdn(cand_pso, bufGrpCand1, bufRotCand1, &p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufSrc.contents, x_bytes) != fp_src ||
            kont_fnv1a64_bytes(bufSigns.contents, row_bytes) != fp_s) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufGrpBase.contents, bufGrpCand.contents, x_bytes) == 0 &&
            memcmp(bufRotBase.contents, bufRotCand.contents, x_bytes) == 0 &&
            memcmp(bufGrpCand1.contents, bufGrpCand.contents, row_bytes) == 0 &&
            memcmp(bufRotCand1.contents, bufRotCand.contents, row_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_gdn_v_perm_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_gdn_v_perm_fwht_internal(s, fn, d, b, NULL);
}

static int32_t eval_fwht_standalone_internal(const char *msl_source, const char *fn_name,
                                             uint32_t dim, uint32_t batch_size,
                                             id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 32u || (dim % 32u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_fwht_pso(rt, 3);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        uint32_t blk = choose_fwht_eval_block(dim), tg = (blk < 32u) ? 32u : ((blk > 256u) ? 256u : blk);
        size_t row_bytes = (size_t)dim * sizeof(float), x_bytes = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufSrc     = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufSigns   = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufDstBase = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDstCand = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDstC1   = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufInvBase = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufInvCand = eval_alloc_buf(rt, x_bytes);
        if (!bufSrc || !bufSigns || !bufDstBase || !bufDstCand || !bufDstC1 ||
            !bufInvBase || !bufInvCand) return -4;

        float *src = (float *)bufSrc.contents;
        eval_fill_signs((float *)bufSigns.contents, dim);
        for (uint32_t b = 0u; b < batch_size; ++b)
            for (uint32_t i = 0u; i < dim; ++i)
                src[(size_t)b * dim + i] = sinf(0.17f * (float)(i + 1u) + 0.23f * (float)(b + 1u));
        memcpy(bufInvBase.contents, bufSrc.contents, x_bytes);
        memcpy(bufInvCand.contents, bufSrc.contents, x_bytes);
        uint64_t fp_src = kont_fnv1a64_bytes(bufSrc.contents, x_bytes);
        uint64_t fp_s   = kont_fnv1a64_bytes(bufSigns.contents, row_bytes);

        typedef struct { uint32_t B, width, block, inverse; } kont_eval_loop_fwht_params_t;
        kont_eval_loop_fwht_params_t pN = { batch_size, dim, blk, 0u }, p1 = { 1u, dim, blk, 0u }, pInv = { batch_size, dim, blk, 1u };

        int (^dispatch_op)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>,
                           const kont_eval_loop_fwht_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bsrc, id<MTLBuffer> bdst,
                 const kont_eval_loop_fwht_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bsrc     offset:0 atIndex:0];
                [enc setBuffer:bufSigns offset:0 atIndex:1];
                [enc setBuffer:bdst     offset:0 atIndex:2];
                [enc setBytes:p length:sizeof(*p) atIndex:3];
                [enc dispatchThreadgroups:MTLSizeMake(dim / blk, p->B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
            });
        };

        if (!dispatch_op(base_pso, bufSrc,     bufDstBase, &pN,   &g_metal_eval_baseline_us) ||
            !dispatch_op(cand_pso, bufSrc,     bufDstCand, &pN,   &g_metal_eval_candidate_us) ||
            !dispatch_op(cand_pso, bufSrc,     bufDstC1,   &p1,   NULL) ||
            !dispatch_op(base_pso, bufInvBase, bufInvBase, &pInv, NULL) ||
            !dispatch_op(cand_pso, bufInvCand, bufInvCand, &pInv, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufSrc.contents, x_bytes) != fp_src ||
            kont_fnv1a64_bytes(bufSigns.contents, row_bytes) != fp_s) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufDstBase.contents, bufDstCand.contents, x_bytes) == 0 &&
            memcmp(bufDstC1.contents, bufDstCand.contents, row_bytes) == 0 &&
            memcmp(bufInvBase.contents, bufInvCand.contents, x_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_fwht_standalone_internal(s, fn, d, b, NULL);
}

static int32_t eval_sigmoid_gate_fwht_internal(const char *msl_source, const char *fn_name,
                                               uint32_t dim, uint32_t batch_size,
                                               id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 32u || (dim % 32u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_fwht_pso(rt, 4);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        uint32_t blk = choose_fwht_eval_block(dim), tg = (blk < 32u) ? 32u : ((blk > 256u) ? 256u : blk);
        size_t row_bytes = (size_t)dim * sizeof(float), x_bytes = (size_t)batch_size * row_bytes;
        id<MTLBuffer> bufXBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXCand0 = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufXC1    = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufGate   = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufSigns  = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufDBase  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDCand  = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDCand0 = eval_alloc_buf(rt, x_bytes);
        id<MTLBuffer> bufDC1    = eval_alloc_buf(rt, row_bytes);
        if (!bufXBase || !bufXCand || !bufXCand0 || !bufXC1 || !bufGate || !bufSigns ||
            !bufDBase || !bufDCand || !bufDCand0 || !bufDC1) return -4;

        float *xb = (float *)bufXBase.contents, *gp = (float *)bufGate.contents;
        eval_fill_signs((float *)bufSigns.contents, dim);
        for (uint32_t b = 0u; b < batch_size; ++b) {
            for (uint32_t i = 0u; i < dim; ++i) {
                size_t idx = (size_t)b * dim + i;
                xb[idx] = sinf(0.13f * (float)(i + 1u) + 0.29f * (float)(b + 1u));
                gp[idx] = cosf(0.11f * (float)(i + 3u) - 0.19f * (float)(b + 2u)) * 1.7f;
            }
        }
        memcpy(bufXCand.contents,  bufXBase.contents, x_bytes);
        memcpy(bufXCand0.contents, bufXBase.contents, x_bytes);
        memcpy(bufXC1.contents,    bufXBase.contents, row_bytes);
        uint64_t fp_x0   = kont_fnv1a64_bytes(bufXCand0.contents, x_bytes);
        uint64_t fp_gate = kont_fnv1a64_bytes(bufGate.contents, x_bytes);
        uint64_t fp_s    = kont_fnv1a64_bytes(bufSigns.contents, row_bytes);

        typedef struct { uint32_t B, width, block, write_unrot; } kont_eval_sg_fwht_params_t;
        kont_eval_sg_fwht_params_t pN1 = { batch_size, dim, blk, 1u };
        kont_eval_sg_fwht_params_t pN0 = { batch_size, dim, blk, 0u };
        kont_eval_sg_fwht_params_t p1  = { 1u, dim, blk, 1u };

        int (^dispatch_op)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>,
                           const kont_eval_sg_fwht_params_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bx, id<MTLBuffer> bdst,
                 const kont_eval_sg_fwht_params_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bx       offset:0 atIndex:0];
                [enc setBuffer:bufGate  offset:0 atIndex:1];
                [enc setBuffer:bufSigns offset:0 atIndex:2];
                [enc setBuffer:bdst     offset:0 atIndex:3];
                [enc setBytes:p length:sizeof(*p) atIndex:4];
                [enc dispatchThreadgroups:MTLSizeMake(dim / blk, p->B, 1) threadsPerThreadgroup:MTLSizeMake(tg, 1, 1)];
            });
        };

        if (!dispatch_op(base_pso, bufXBase,  bufDBase,  &pN1, &g_metal_eval_baseline_us) ||
            !dispatch_op(cand_pso, bufXCand,  bufDCand,  &pN1, &g_metal_eval_candidate_us) ||
            !dispatch_op(cand_pso, bufXCand0, bufDCand0, &pN0, NULL) ||
            !dispatch_op(cand_pso, bufXC1,    bufDC1,    &p1,  NULL)) return -4;

        if (kont_fnv1a64_bytes(bufGate.contents, x_bytes) != fp_gate ||
            kont_fnv1a64_bytes(bufSigns.contents, row_bytes) != fp_s ||
            kont_fnv1a64_bytes(bufXCand0.contents, x_bytes) != fp_x0) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufXBase.contents, bufXCand.contents, x_bytes) == 0 &&
            memcmp(bufDBase.contents, bufDCand.contents, x_bytes) == 0 &&
            memcmp(bufDBase.contents, bufDCand0.contents, x_bytes) == 0 &&
            memcmp(bufXC1.contents,   bufXCand.contents, row_bytes) == 0 &&
            memcmp(bufDC1.contents,   bufDCand.contents, row_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

int32_t kont_metal_eval_sigmoid_gate_fwht_candidate_0ulp(const char *s, const char *fn, uint32_t d, uint32_t b) {
    return eval_sigmoid_gate_fwht_internal(s, fn, d, b, NULL);
}
