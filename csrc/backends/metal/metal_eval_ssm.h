/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Isolated Apple Metal Strict 0-ULP Evaluators for Pure-AST 27B Hybrid-SSM &
 * Qwen3.5 Utility Kernels (`ssm_f32_ab_bm_0ulp`, `ssm_conv1d_d4_par_0ulp`,
 * `qwen35_split_qg_0ulp`, `qwen35_sigmoid_gate_0ulp`, `qwen35_gdn_v_perm_0ulp`).
 * Included exclusively by `csrc/backends/metal/metal_eval_pso.m`.
 */

#ifndef KONTINUUM_METAL_EVAL_SSM_H
#define KONTINUUM_METAL_EVAL_SSM_H

static id<MTLComputePipelineState> ensure_base_ssm_pso(kont_metal_runtime_t *rt, int kind) {
    id<MTLComputePipelineState> __strong *slots[2] = {
        &rt->base_pso_ssm_f32_ab_bm8_0ulp,
        &rt->base_pso_ssm_conv1d_d4_par_0ulp
    };
    os_unfair_lock_lock(&rt->pso_swap_lock);
    id<MTLComputePipelineState> base = *slots[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    if (base) return base;

    NSString *fullSrc = [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\n%@\n%@\n",
                         kKontinuumMslHybridSsmPart, kKontinuumMslHybridSsm27bPart];
    NSError *err = nil;
    id<MTLLibrary> lib = [rt->device newLibraryWithSource:fullSrc options:make_strict_msl_opts() error:&err];
    if (!lib) return nil;
    static NSString *const kNames[2] = {
        @"kont_msl_ssm_f32_ab_bm8_0ulp",
        @"kont_msl_ssm_conv1d_d4_par_0ulp"
    };
    id<MTLComputePipelineState> ps[2];
    for (int i = 0; i < 2; ++i) {
        ps[i] = kont_metal_compile_pso(rt->device, lib, kNames[i]);
        if (!ps[i]) return nil;
    }
    os_unfair_lock_lock(&rt->pso_swap_lock);
    for (int i = 0; i < 2; ++i) if (!*slots[i]) *slots[i] = ps[i];
    base = *slots[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    return base;
}

static id<MTLComputePipelineState> ensure_base_qwen35_op_pso(kont_metal_runtime_t *rt, int kind) {
    id<MTLComputePipelineState> __strong *slots[3] = {
        &rt->base_pso_qwen35_split_qg_0ulp,
        &rt->base_pso_qwen35_sigmoid_gate_0ulp,
        &rt->base_pso_qwen35_gdn_v_perm_0ulp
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
    static NSString *const kNames[3] = {
        @"kont_msl_qwen35_split_qg",
        @"kont_msl_qwen35_apply_sigmoid_gate",
        @"kont_msl_qwen35_gdn_v_perm"
    };
    id<MTLComputePipelineState> ps[3];
    for (int i = 0; i < 3; ++i) {
        ps[i] = kont_metal_compile_pso(rt->device, lib, kNames[i]);
        if (!ps[i]) return nil;
    }
    os_unfair_lock_lock(&rt->pso_swap_lock);
    for (int i = 0; i < 3; ++i) if (!*slots[i]) *slots[i] = ps[i];
    base = *slots[kind];
    os_unfair_lock_unlock(&rt->pso_swap_lock);
    return base;
}

static int32_t eval_ssm_ab_bm8_internal(const char *msl_source, const char *fn_name,
                                        uint32_t dim, uint32_t batch_size,
                                        id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 4u || (dim & 3u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_ssm_pso(rt, 0);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t B = (batch_size < 2u) ? 8u : batch_size;
        const uint32_t K = (dim > 512u) ? 512u : dim;
        const uint32_t n_h = 48u;
        const size_t a_bytes = (size_t)B * K * sizeof(float);
        const size_t w_bytes = (size_t)n_h * K * sizeof(float);
        const size_t c_row_bytes = (size_t)n_h * sizeof(float);
        const size_t c_bytes = (size_t)B * c_row_bytes;

        id<MTLBuffer> bufA      = eval_alloc_buf(rt, a_bytes);
        id<MTLBuffer> bufWa     = eval_alloc_buf(rt, w_bytes);
        id<MTLBuffer> bufWb     = eval_alloc_buf(rt, w_bytes);
        id<MTLBuffer> bufCaBase = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufCbBase = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufCaCand = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufCbCand = eval_alloc_buf(rt, c_bytes);
        id<MTLBuffer> bufCa1    = eval_alloc_buf(rt, c_row_bytes);
        id<MTLBuffer> bufCb1    = eval_alloc_buf(rt, c_row_bytes);
        if (!bufA || !bufWa || !bufWb || !bufCaBase || !bufCbBase ||
            !bufCaCand || !bufCbCand || !bufCa1 || !bufCb1) return -4;

        float *ap = (float *)bufA.contents, *wa = (float *)bufWa.contents, *wb = (float *)bufWb.contents;
        for (size_t i = 0; i < (size_t)B * K; ++i) ap[i] = sinf(0.071f * (float)(i + 1u)) * 0.4f;
        for (size_t i = 0; i < (size_t)n_h * K; ++i) {
            wa[i] = cosf(0.053f * (float)(i + 3u)) * 0.25f;
            wb[i] = sinf(0.067f * (float)(i + 5u)) * 0.25f;
        }
        uint64_t fp_a  = kont_fnv1a64_bytes(bufA.contents, a_bytes);
        uint64_t fp_wa = kont_fnv1a64_bytes(bufWa.contents, w_bytes);
        uint64_t fp_wb = kont_fnv1a64_bytes(bufWb.contents, w_bytes);

        uint32_t pN[4] = { B,  n_h, K >> 2u, 0u };
        uint32_t p1[4] = { 1u, n_h, K >> 2u, 0u };
        int (^dispatch_ab)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>,
                           const uint32_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bca, id<MTLBuffer> bcb,
                 const uint32_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bufA  offset:0 atIndex:0];
                [enc setBuffer:bufWa offset:0 atIndex:1];
                [enc setBuffer:bufWb offset:0 atIndex:2];
                [enc setBuffer:bca   offset:0 atIndex:3];
                [enc setBuffer:bcb   offset:0 atIndex:4];
                [enc setBytes:p length:16u atIndex:5];
                [enc dispatchThreadgroups:MTLSizeMake(2u * n_h, (p[0] + 7u) / 8u, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            });
        };

        if (!dispatch_ab(base_pso, bufCaBase, bufCbBase, pN, &g_metal_eval_baseline_us) ||
            !dispatch_ab(cand_pso, bufCaCand, bufCbCand, pN, &g_metal_eval_candidate_us) ||
            !dispatch_ab(cand_pso, bufCa1,    bufCb1,    p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufA.contents, a_bytes) != fp_a ||
            kont_fnv1a64_bytes(bufWa.contents, w_bytes) != fp_wa ||
            kont_fnv1a64_bytes(bufWb.contents, w_bytes) != fp_wb) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        int ok = (memcmp(bufCaBase.contents, bufCaCand.contents, c_bytes) == 0) &&
                 (memcmp(bufCbBase.contents, bufCbCand.contents, c_bytes) == 0) &&
                 (memcmp(bufCa1.contents, bufCaCand.contents, c_row_bytes) == 0) &&
                 (memcmp(bufCb1.contents, bufCbCand.contents, c_row_bytes) == 0);
        if (ok) { if (out_pso) *out_pso = cand_pso; return 1; }
        return 0;
    }
}

static int32_t eval_ssm_conv1d_d4_par_internal(const char *msl_source, const char *fn_name,
                                               uint32_t dim, uint32_t batch_size,
                                               id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim < 4u || (dim & 3u) != 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_ssm_pso(rt, 1);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t D_qkv = 512u, n_chains = 2u, chain_len = (batch_size < 4u) ? 4u : batch_size;
        const uint32_t B = n_chains * chain_len, tpb = 16u, max_blks = 2u;
        const uint32_t conv_elems = D_qkv * 3u, block_stride = conv_elems + 64u;
        const size_t qkv_bytes = (size_t)B * D_qkv * sizeof(float);
        const size_t cw_bytes  = (size_t)D_qkv * 4u * sizeof(float);
        const size_t slb_bytes = (size_t)4u * block_stride * sizeof(float);

        id<MTLBuffer> bufIn   = eval_alloc_buf(rt, qkv_bytes);
        id<MTLBuffer> bufCw   = eval_alloc_buf(rt, cw_bytes);
        id<MTLBuffer> bufBase = eval_alloc_buf(rt, qkv_bytes);
        id<MTLBuffer> bufCand = eval_alloc_buf(rt, qkv_bytes);
        id<MTLBuffer> bufSlab = eval_alloc_buf(rt, slb_bytes);
        id<MTLBuffer> bufPT   = eval_alloc_buf(rt, (size_t)B * max_blks * sizeof(int32_t));
        id<MTLBuffer> bufPos  = eval_alloc_buf(rt, (size_t)B * sizeof(uint32_t));
        id<MTLBuffer> bufOff  = eval_alloc_buf(rt, (size_t)(n_chains + 1u) * sizeof(uint32_t));
        id<MTLBuffer> bufRows = eval_alloc_buf(rt, (size_t)B * sizeof(uint32_t));
        id<MTLBuffer> bufSS   = eval_alloc_buf(rt, (size_t)B * sizeof(int32_t));
        if (!bufIn || !bufCw || !bufBase || !bufCand || !bufSlab ||
            !bufPT || !bufPos || !bufOff || !bufRows || !bufSS) return -4;

        float *ip = (float *)bufIn.contents, *cw = (float *)bufCw.contents, *sl = (float *)bufSlab.contents;
        for (size_t i = 0; i < (size_t)B * D_qkv; ++i) ip[i] = sinf(0.037f * (float)(i + 1u)) * 0.5f;
        for (size_t i = 0; i < (size_t)D_qkv * 4u; ++i) cw[i] = cosf(0.041f * (float)(i + 2u)) * 0.25f;
        for (size_t i = 0; i < (size_t)4u * block_stride; ++i) sl[i] = sinf(0.019f * (float)(i + 7u)) * 0.3f;
        int32_t  *pt  = (int32_t *)bufPT.contents;
        uint32_t *pos = (uint32_t *)bufPos.contents;
        uint32_t *off = (uint32_t *)bufOff.contents;
        uint32_t *rws = (uint32_t *)bufRows.contents;
        int32_t  *ss  = (int32_t *)bufSS.contents;
        for (uint32_t g = 0u; g < n_chains; ++g) {
            off[g] = g * chain_len;
            for (uint32_t t = 0u; t < chain_len; ++t) {
                uint32_t b = g * chain_len + t;
                rws[b] = b;
                pos[b] = (g == 0u) ? t : (tpb + t); /* g=0 starts at pos=0; g=1 reads slab history! */
                pt[b * max_blks + 0u] = (int32_t)(g * 2u);
                pt[b * max_blks + 1u] = (int32_t)(g * 2u + 1u);
                ss[b] = (int32_t)g;
            }
        }
        off[n_chains] = B;

        typedef struct {
            uint32_t B, n_chains, n_heads, d_k, d_v, d_conv, D_k, D_v, D_qkv;
            uint32_t tokens_per_block, max_blocks_per_seq, block_stride_f32;
            uint32_t conv_elems, state_elems;
            float    rms_eps;
            uint32_t ring_capture, ring_row_stride_f32, n_k_heads;
            uint32_t q_scale_inv_sqrt, has_a_scale, state_mode, decoupled_ssm;
        } kont_eval_ssm_layer_params_t;
        kont_eval_ssm_layer_params_t sp = {
            B, n_chains, 4u, 32u, 32u, 4u, 128u, 128u, D_qkv,
            tpb, max_blks, block_stride, conv_elems, 64u, 1e-6f,
            0u, 0u, 4u, 0u, 0u, 0u, 0u
        };

        uint64_t fp_in = kont_fnv1a64_bytes(bufIn.contents, qkv_bytes);
        uint64_t fp_cw = kont_fnv1a64_bytes(bufCw.contents, cw_bytes);
        uint64_t fp_sl = kont_fnv1a64_bytes(bufSlab.contents, slb_bytes);

        int (^dispatch_conv)(id<MTLComputePipelineState>, id<MTLBuffer>, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bout, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bufIn   offset:0 atIndex:0];
                [enc setBuffer:bufCw   offset:0 atIndex:1];
                [enc setBuffer:bout    offset:0 atIndex:2];
                [enc setBuffer:bufSlab offset:0 atIndex:3];
                [enc setBuffer:bufPT   offset:0 atIndex:4];
                [enc setBuffer:bufPos  offset:0 atIndex:5];
                [enc setBuffer:bufOff  offset:0 atIndex:6];
                [enc setBuffer:bufRows offset:0 atIndex:7];
                [enc setBytes:&sp length:sizeof(sp) atIndex:8];
                [enc setBuffer:bufSS   offset:0 atIndex:9];
                [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 255u) / 256u, chain_len, n_chains)
                    threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            });
        };

        if (!dispatch_conv(base_pso, bufBase, &g_metal_eval_baseline_us) ||
            !dispatch_conv(cand_pso, bufCand, &g_metal_eval_candidate_us)) return -4;

        if (kont_fnv1a64_bytes(bufIn.contents, qkv_bytes) != fp_in ||
            kont_fnv1a64_bytes(bufCw.contents, cw_bytes) != fp_cw ||
            kont_fnv1a64_bytes(bufSlab.contents, slb_bytes) != fp_sl) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufBase.contents, bufCand.contents, qkv_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

static int32_t eval_qwen35_split_qg_internal(const char *msl_source, const char *fn_name,
                                             uint32_t head_dim, uint32_t batch_size,
                                             id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || head_dim == 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_qwen35_op_pso(rt, 0);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t B = batch_size, n_heads = 24u, hd = head_dim;
        const size_t row_bytes = (size_t)n_heads * hd * sizeof(float);
        const size_t q_bytes   = (size_t)B * row_bytes;
        const size_t qf_bytes  = q_bytes * 2u;

        id<MTLBuffer> bufIn    = eval_alloc_buf(rt, qf_bytes);
        id<MTLBuffer> bufQBase = eval_alloc_buf(rt, q_bytes);
        id<MTLBuffer> bufGBase = eval_alloc_buf(rt, q_bytes);
        id<MTLBuffer> bufQCand = eval_alloc_buf(rt, q_bytes);
        id<MTLBuffer> bufGCand = eval_alloc_buf(rt, q_bytes);
        id<MTLBuffer> bufQ1    = eval_alloc_buf(rt, row_bytes);
        id<MTLBuffer> bufG1    = eval_alloc_buf(rt, row_bytes);
        if (!bufIn || !bufQBase || !bufGBase || !bufQCand || !bufGCand || !bufQ1 || !bufG1) return -4;

        float *ip = (float *)bufIn.contents;
        for (size_t i = 0; i < qf_bytes / sizeof(float); ++i) ip[i] = sinf(0.083f * (float)(i + 1u));
        uint64_t fp_in = kont_fnv1a64_bytes(bufIn.contents, qf_bytes);

        uint32_t pN[4] = { B,  n_heads, hd, 0u };
        uint32_t p1[4] = { 1u, n_heads, hd, 0u };
        uint32_t grid_x = ((hd & 3u) == 0u) ? (hd >> 2u) : hd;
        uint32_t tgx = (grid_x < 64u) ? grid_x : 64u;
        if (tgx == 0u) tgx = 1u;

        int (^dispatch_sqg)(id<MTLComputePipelineState>, id<MTLBuffer>, id<MTLBuffer>,
                            const uint32_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bq, id<MTLBuffer> bg,
                 const uint32_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bufIn offset:0 atIndex:0];
                [enc setBuffer:bq    offset:0 atIndex:1];
                [enc setBuffer:bg    offset:0 atIndex:2];
                [enc setBytes:p length:16u atIndex:3];
                [enc dispatchThreads:MTLSizeMake(grid_x, (size_t)p[0] * n_heads, 1)
                    threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
            });
        };

        if (!dispatch_sqg(base_pso, bufQBase, bufGBase, pN, &g_metal_eval_baseline_us) ||
            !dispatch_sqg(cand_pso, bufQCand, bufGCand, pN, &g_metal_eval_candidate_us) ||
            !dispatch_sqg(cand_pso, bufQ1,    bufG1,    p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufIn.contents, qf_bytes) != fp_in) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        int ok = (memcmp(bufQBase.contents, bufQCand.contents, q_bytes) == 0) &&
                 (memcmp(bufGBase.contents, bufGCand.contents, q_bytes) == 0) &&
                 (memcmp(bufQ1.contents, bufQCand.contents, row_bytes) == 0) &&
                 (memcmp(bufG1.contents, bufGCand.contents, row_bytes) == 0);
        if (ok) { if (out_pso) *out_pso = cand_pso; return 1; }
        return 0;
    }
}

static int32_t eval_qwen35_sigmoid_gate_internal(const char *msl_source, const char *fn_name,
                                                 uint32_t dim, uint32_t batch_size,
                                                 id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim == 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_qwen35_op_pso(rt, 1);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t cntN = batch_size * dim, cnt1 = dim;
        const size_t bytesN = (size_t)cntN * sizeof(float), bytes1 = (size_t)cnt1 * sizeof(float);
        id<MTLBuffer> bufXBase = eval_alloc_buf(rt, bytesN);
        id<MTLBuffer> bufXCand = eval_alloc_buf(rt, bytesN);
        id<MTLBuffer> bufX1    = eval_alloc_buf(rt, bytes1);
        id<MTLBuffer> bufGate  = eval_alloc_buf(rt, bytesN);
        if (!bufXBase || !bufXCand || !bufX1 || !bufGate) return -4;

        float *xb = (float *)bufXBase.contents, *gp = (float *)bufGate.contents;
        for (uint32_t i = 0u; i < cntN; ++i) {
            xb[i] = sinf(0.059f * (float)(i + 1u));
            gp[i] = cosf(0.043f * (float)(i + 3u)) * 1.5f;
        }
        memcpy(bufXCand.contents, bufXBase.contents, bytesN);
        memcpy(bufX1.contents,    bufXBase.contents, bytes1);
        uint64_t fp_g = kont_fnv1a64_bytes(bufGate.contents, bytesN);

        int (^dispatch_sg)(id<MTLComputePipelineState>, id<MTLBuffer>, uint32_t, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bx, uint32_t cnt, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bx      offset:0 atIndex:0];
                [enc setBuffer:bufGate offset:0 atIndex:1];
                [enc setBytes:&cnt length:sizeof(cnt) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(cnt, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            });
        };

        if (!dispatch_sg(base_pso, bufXBase, cntN, &g_metal_eval_baseline_us) ||
            !dispatch_sg(cand_pso, bufXCand, cntN, &g_metal_eval_candidate_us) ||
            !dispatch_sg(cand_pso, bufX1,    cnt1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufGate.contents, bytesN) != fp_g) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufXBase.contents, bufXCand.contents, bytesN) == 0 &&
            memcmp(bufX1.contents, bufXCand.contents, bytes1) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

static int32_t eval_qwen35_gdn_v_perm_internal(const char *msl_source, const char *fn_name,
                                               uint32_t dim, uint32_t batch_size,
                                               id<MTLComputePipelineState> __strong *out_pso) {
    if (out_pso) *out_pso = nil;
    if (!kont_metal_eval_is_healthy()) return -2;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || !msl_source || !fn_name || dim == 0u || batch_size == 0u) return -1;

    @autoreleasepool {
        id<MTLComputePipelineState> base_pso = ensure_base_qwen35_op_pso(rt, 2);
        if (!base_pso) return -2;
        id<MTLComputePipelineState> cand_pso = compile_candidate_pso(rt, msl_source, fn_name);
        if (!cand_pso) return -1;

        const uint32_t B = batch_size, n_k = 16u, n_v = 48u, d_v = 128u;
        const size_t row_bytes = (size_t)n_v * d_v * sizeof(float);
        const size_t tot_bytes = (size_t)B * row_bytes;
        id<MTLBuffer> bufSrc  = eval_alloc_buf(rt, tot_bytes);
        id<MTLBuffer> bufBase = eval_alloc_buf(rt, tot_bytes);
        id<MTLBuffer> bufCand = eval_alloc_buf(rt, tot_bytes);
        id<MTLBuffer> buf1    = eval_alloc_buf(rt, row_bytes);
        if (!bufSrc || !bufBase || !bufCand || !buf1) return -4;

        float *sp = (float *)bufSrc.contents;
        for (size_t i = 0; i < tot_bytes / sizeof(float); ++i) sp[i] = sinf(0.031f * (float)(i + 1u));
        uint64_t fp_src = kont_fnv1a64_bytes(bufSrc.contents, tot_bytes);

        uint32_t pN[4] = { B,  n_k, n_v, d_v };
        uint32_t p1[4] = { 1u, n_k, n_v, d_v };
        int (^dispatch_vp)(id<MTLComputePipelineState>, id<MTLBuffer>, const uint32_t *, _Atomic uint64_t *) =
            ^int(id<MTLComputePipelineState> pso, id<MTLBuffer> bdst, const uint32_t *p, _Atomic uint64_t *metric) {
            return eval_run_cb(rt, metric, ^(id<MTLComputeCommandEncoder> enc) {
                [enc setComputePipelineState:pso];
                [enc setBuffer:bufSrc offset:0 atIndex:0];
                [enc setBuffer:bdst   offset:0 atIndex:1];
                [enc setBytes:p length:16u atIndex:2];
                [enc dispatchThreads:MTLSizeMake(d_v, (size_t)p[0] * n_v, 1)
                    threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            });
        };

        if (!dispatch_vp(base_pso, bufBase, pN, &g_metal_eval_baseline_us) ||
            !dispatch_vp(cand_pso, bufCand, pN, &g_metal_eval_candidate_us) ||
            !dispatch_vp(cand_pso, buf1,    p1, NULL)) return -4;

        if (kont_fnv1a64_bytes(bufSrc.contents, tot_bytes) != fp_src) {
            kont_metal_eval_trip_fault();
            return -3;
        }
        if (memcmp(bufBase.contents, bufCand.contents, tot_bytes) == 0 &&
            memcmp(buf1.contents, bufCand.contents, row_bytes) == 0) {
            if (out_pso) *out_pso = cand_pso;
            return 1;
        }
        return 0;
    }
}

#endif /* KONTINUUM_METAL_EVAL_SSM_H */
