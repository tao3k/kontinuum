/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 0-ULP Quantization, Fused SwiGLU/QKV & LM-Head Verifiers
 * (extracted from `metal_quant_dispatch.m`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "kont_dag_desc.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int32_t kont_metal_verify_0ulp_ext(kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || dim == 0u || batch_size == 0u) return 0;
    size_t wbytes = kont_dtype_matrix_bytes(w_dtype, dim, dim);
    if (wbytes == 0u) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        float *wf = (float *)malloc((size_t)dim * dim * sizeof(float));
        if (!wf) return 0;
        for (size_t i = 0; i < (size_t)dim * dim; ++i) wf[i] = sinf((float)(i + 5u) * 0.019f) * 0.35f;

        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:wbytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN ||
            !kont_quantize_f32_to_dtype(wf, dim, dim, w_dtype, (uint8_t *)bufW.contents)) {
            free(wf);
            return 0;
        }
        free(wf);

        float *a = (float *)bufA.contents;
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.15f;
                a[(size_t)b * dim + k] = (b == 0u) ? base : (base * 0.65f + (float)(b % 5u) * 0.07f);
            }
        }
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (!kont_metal_encode_gemm_ext(rt, enc, bufA, bufW, bufC1, w_dtype, 1u, dim, dim) ||
            !kont_metal_encode_gemm_ext(rt, enc, bufA, bufW, bufCN, w_dtype, batch_size, dim, dim)) {
            [enc endEncoding];
            return 0;
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

/* ADR-0021 Comprehensive 5-Dtype x 11-Batch x Aligned/Unaligned + Fail-Closed Oracle
 * (Quint Spec #29 & Lean Theorems 100--102). */
int32_t kont_metal_verify_ext_quant_tiled_0ulp(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready) return 0;

    static const kont_dtype_t dtypes[KONT_EXT_DTYPE_COUNT] = {
#define KONT_EXT_DTYPE_ENUM(slot, c_enum, msl, tl, fl, belm, sram, mask) c_enum,
        KONT_FOR_EACH_EXT_DTYPE(KONT_EXT_DTYPE_ENUM)
#undef KONT_EXT_DTYPE_ENUM
    };
    static const uint32_t batches[11] = {1u, 2u, 7u, 8u, 9u, 16u, 17u, 32u, 33u, 64u, 65u};
    static const uint32_t shapes_n[2] = {256u, 273u};
    const uint32_t K = 256u;
    const uint32_t max_B = 65u;
    const uint32_t sentinel_bits = 0xDEADBEEFu;

    @autoreleasepool {
        /* 1. Fail-closed block alignment rejection (`invBlockAlignmentFailClosed`). */
        {
            id<MTLBuffer> dummy = [rt->device newBufferWithLength:4096 options:MTLResourceStorageModeShared];
            if (!dummy) return 0;
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            int bad1 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_Q8_0,   4u, 64u, 48u);
            int bad2 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_Q4_K_M, 4u, 64u, 128u);
            int bad3 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_Q6_K,   4u, 64u, 128u);
            int bad4 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_MXFP4,  4u, 64u, 48u);
            int bad5 = kont_metal_encode_gemm_ext(rt, enc, dummy, dummy, dummy, KONT_DTYPE_PTQ1_0, 4u, 64u, 64u);
            [enc endEncoding];
            if (bad1 != 0 || bad2 != 0 || bad3 != 0 || bad4 != 0 || bad5 != 0) return 0;
        }

        /* 2. Matrix 0-ULP across every dtype, tile boundary, aligned & unaligned N,
         *    CPU dequant parity, and out-of-bounds sentinel preservation. */
        id<MTLBuffer> bufA = [rt->device newBufferWithLength:(size_t)max_B * K * sizeof(float)
                                                    options:MTLResourceStorageModeShared];
        if (!bufA) return 0;
        float *a = (float *)bufA.contents;
        for (uint32_t b = 0u; b < max_B; ++b) {
            for (uint32_t k = 0u; k < K; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.15f + sinf((float)(k + 3u) * 0.047f) * 0.35f;
                a[(size_t)b * K + k] = (b == 0u) ? base : (base * 0.65f + (float)((b * 7u + k) % 13u) * 0.04f);
            }
        }

        for (int si = 0; si < 2; ++si) {
            uint32_t N = shapes_n[si];
            size_t row_bytes = (size_t)N * sizeof(float), guard_floats = 64u;
            size_t c_cap_floats = (size_t)max_B * N + guard_floats;
            float *wf = (float *)malloc((size_t)N * K * sizeof(float));
            float *wdeq = (float *)malloc((size_t)N * K * sizeof(float));
            float *cref0 = (float *)malloc(row_bytes);
            int ok_shape = (wf && wdeq && cref0) ? 1 : 0;
            if (ok_shape) {
                for (size_t i = 0; i < (size_t)N * K; ++i)
                    wf[i] = sinf((float)(i + 5u) * 0.019f) * 0.35f + cosf((float)(i + 11u) * 0.007f) * 0.15f;
            }
            id<MTLBuffer> bufC1 = ok_shape ? [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared] : nil;
            id<MTLBuffer> bufCN = ok_shape ? [rt->device newBufferWithLength:c_cap_floats * sizeof(float) options:MTLResourceStorageModeShared] : nil;
            if (!bufC1 || !bufCN) ok_shape = 0;

            for (uint32_t di = 0u; ok_shape && di < KONT_EXT_DTYPE_COUNT; ++di) {
                kont_dtype_t dt = dtypes[di];
                const kont_dtype_traits_t *tr = kont_dtype_traits(dt);
                size_t wbytes = kont_dtype_matrix_bytes(dt, N, K);
                id<MTLBuffer> bufW = (tr && tr->dequant_row_f32 && wbytes > 0u)
                                   ? [rt->device newBufferWithLength:wbytes options:MTLResourceStorageModeShared] : nil;
                if (!bufW || !kont_quantize_f32_to_dtype(wf, N, K, dt, (uint8_t *)bufW.contents)) { ok_shape = 0; break; }

                size_t row_wbytes = wbytes / (size_t)N;
                const uint8_t *wraw = (const uint8_t *)bufW.contents;
                if (dt == KONT_DTYPE_Q4_0) {
                    size_t qs_off = kont_q4_qs_bytes(N, K);
                    const uint32_t *qs_all = (const uint32_t *)wraw;
                    const uint16_t *sc_all = (const uint16_t *)(wraw + qs_off);
                    size_t nb = (size_t)(K / 32u);
                    for (uint32_t n = 0u; n < N; ++n) {
                        const uint32_t *qrow = qs_all + (size_t)n * nb * 4u;
                        const uint16_t *srow = sc_all + (size_t)n * nb;
                        for (size_t b = 0u; b < nb; ++b) {
                            float d = kont_f16_to_f32(srow[b]);
                            for (size_t wi = 0u; wi < 4u; ++wi) {
                                uint32_t w = qrow[b * 4u + wi];
                                for (size_t ni = 0u; ni < 8u; ++ni) {
                                    int q = (int)((w >> (ni * 4u)) & 0xFu) - 8;
                                    wdeq[(size_t)n * K + b * 32u + wi * 8u + ni] = (float)q * d;
                                }
                            }
                        }
                        double acc = 0.0;
                        for (uint32_t k = 0u; k < K; ++k) acc += (double)a[k] * (double)wdeq[(size_t)n * K + k];
                        cref0[n] = (float)acc;
                    }
                } else {
                    for (uint32_t n = 0u; n < N; ++n) {
                        tr->dequant_row_f32(wraw + (size_t)n * row_wbytes, wdeq + (size_t)n * K, K);
                        double acc = 0.0;
                        for (uint32_t k = 0u; k < K; ++k) acc += (double)a[k] * (double)wdeq[(size_t)n * K + k];
                        cref0[n] = (float)acc;
                    }
                }

                id<MTLCommandBuffer> cb1 = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc1 = [cb1 computeCommandEncoder];
                int ok1 = kont_metal_encode_gemm_ext(rt, enc1, bufA, bufW, bufC1, dt, 1u, N, K);
                [enc1 endEncoding];
                if (!ok1) { ok_shape = 0; break; }
                [cb1 commit]; [cb1 waitUntilCompleted];

                const float *c1 = (const float *)bufC1.contents;
                for (uint32_t n = 0u; n < N; ++n)
                    if (!(fabsf(c1[n] - cref0[n]) < 1e-4f)) { ok_shape = 0; break; }

                for (int bi = 0; ok_shape && bi < 11; ++bi) {
                    uint32_t B = batches[bi];
                    uint32_t *cu = (uint32_t *)bufCN.contents;
                    size_t active_elems = (size_t)B * N;
                    for (size_t g = 0u; g < guard_floats; ++g) cu[active_elems + g] = sentinel_bits;
                    id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
                    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                    int ok = kont_metal_encode_gemm_ext(rt, enc, bufA, bufW, bufCN, dt, B, N, K);
                    [enc endEncoding];
                    if (!ok) { ok_shape = 0; break; }
                    [cb commit]; [cb waitUntilCompleted];
                    if (memcmp(bufC1.contents, bufCN.contents, row_bytes) != 0) { ok_shape = 0; break; }
                    for (size_t g = 0u; g < guard_floats; ++g)
                        if (cu[active_elems + g] != sentinel_bits) { ok_shape = 0; break; }
                }
            }
            free(wf); free(wdeq); free(cref0);
            if (!ok_shape) return 0;
        }
    }
    return 1;
}


static void fill_q4_verify_matrix(uint8_t *wraw, uint32_t rows, uint32_t cols,
                                  uint32_t seed_xor, uint32_t mult, uint32_t wstep,
                                  float sc_base, uint32_t sc_mod, float sc_step) {
    size_t qoff = kont_q4_qs_bytes(rows, cols);
    uint32_t nb = cols / 32u, *qs = (uint32_t *)wraw;
    uint16_t *sc = (uint16_t *)(wraw + qoff);
    for (size_t i = 0; i < (size_t)rows * nb; ++i) {
        sc[i] = kont_pack_f16(sc_base + (float)(i % sc_mod) * sc_step);
        for (uint32_t w = 0u; w < 4u; ++w)
            qs[i * 4u + w] = (uint32_t)(seed_xor ^ (uint32_t)((i + 1u) * mult + w * wstep));
    }
}

static void encode_ref_f16_or_q4_gemm(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                      kont_dtype_t dt, id<MTLBuffer> bufA, id<MTLBuffer> bufW,
                                      id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K, int force_8x32) {
    int tier = force_8x32 ? 0 : ((B > 16u) ? 2 : ((B > 8u) ? 1 : 0));
    id<MTLComputePipelineState> pso = (dt == KONT_DTYPE_F16)
        ? (tier == 2 ? rt->pso_gemm_f16_32x64 : (tier == 1 ? rt->pso_gemm_f16_16x64 : rt->pso_gemm_f16_8x32))
        : (tier == 2 ? rt->pso_gemm_q4_32x64  : (tier == 1 ? rt->pso_gemm_q4_16x64  : rt->pso_gemm_q4_8x32));
    MTLSize grid = (tier == 2) ? MTLSizeMake((N + 63u) / 64u, (B + 31u) / 32u, 1)
                 : (tier == 1) ? MTLSizeMake((N + 63u) / 64u, (B + 15u) / 16u, 1)
                               : MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1);
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    if (dt == KONT_DTYPE_F16) {
        host_gemm_params_t p = {B, N, K};
        [enc setBytes:&p length:sizeof(p) atIndex:3];
    } else {
        host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u};
        [enc setBytes:&p length:sizeof(p) atIndex:3];
    }
    [enc dispatchThreadgroups:grid threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
}

int32_t kont_metal_verify_fused_swiglu_0ulp(kont_dtype_t w_dtype, uint32_t H, uint32_t F, uint32_t B) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || H == 0u || F == 0u || B == 0u || B > 48u) return 0;
    if (w_dtype != KONT_DTYPE_F16 && w_dtype != KONT_DTYPE_Q4_0) return 0;
    if (w_dtype == KONT_DTYPE_Q4_0 && (H & 31u) != 0u) return 0;
    @autoreleasepool {
        size_t a_bytes = (size_t)B * H * sizeof(float), c_bytes = (size_t)B * F * sizeof(float);
        size_t w_bytes = (w_dtype == KONT_DTYPE_F16) ? (size_t)F * H * sizeof(uint16_t) : kont_q4_matrix_bytes(F, H);
        id<MTLBuffer> bufA   = [rt->device newBufferWithLength:a_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWG  = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWU  = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRef = [rt->device newBufferWithLength:c_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufUp  = [rt->device newBufferWithLength:c_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufFus = [rt->device newBufferWithLength:c_bytes options:MTLResourceStorageModeShared];
        if (!bufA || !bufWG || !bufWU || !bufRef || !bufUp || !bufFus) return 0;

        float *a = (float *)bufA.contents;
        for (size_t i = 0; i < (size_t)B * H; ++i) a[i] = cosf((float)(i + 1u) * 0.097f) * 1.1f;
        if (w_dtype == KONT_DTYPE_F16) {
            uint16_t *wg = (uint16_t *)bufWG.contents, *wu = (uint16_t *)bufWU.contents;
            for (size_t i = 0; i < (size_t)F * H; ++i) {
                wg[i] = kont_pack_f16(sinf((float)(i + 3u) * 0.017f) * 0.3f);
                wu[i] = kont_pack_f16(cosf((float)(i + 7u) * 0.023f) * 0.3f);
            }
        } else {
            fill_q4_verify_matrix((uint8_t *)bufWG.contents, F, H, 0x13579BDFu, 2654435761u, 17u, 0.03f, 9u, 0.004f);
            fill_q4_verify_matrix((uint8_t *)bufWU.contents, F, H, 0x2468ACE0u, 2246822519u, 29u, 0.025f, 7u, 0.005f);
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        encode_ref_f16_or_q4_gemm(rt, enc, w_dtype, bufA, bufWG, bufRef, B, F, H, 0);
        encode_ref_f16_or_q4_gemm(rt, enc, w_dtype, bufA, bufWU, bufUp,  B, F, H, 0);
        uint32_t bf_len = B * F;
        [enc setComputePipelineState:rt->pso_swiglu];
        [enc setBuffer:bufRef offset:0 atIndex:0];
        [enc setBuffer:bufUp  offset:0 atIndex:1];
        [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
        [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        if (!kont_metal_encode_fused_gate_up_swiglu(rt, enc, bufA, bufWG, bufWU, bufFus, w_dtype, B, F, H)) {
            [enc endEncoding]; return 0;
        }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return (memcmp(bufRef.contents, bufFus.contents, c_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_fused_qkv_0ulp(kont_dtype_t w_dtype, uint32_t H, uint32_t KV, uint32_t B) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || H == 0u || KV == 0u || B == 0u || B > 32u) return 0;
    if (w_dtype != KONT_DTYPE_F16 && w_dtype != KONT_DTYPE_Q4_0) return 0;
    if (w_dtype == KONT_DTYPE_F16 && B > 8u) return 0;
    if (w_dtype == KONT_DTYPE_Q4_0 && (H & 31u) != 0u) return 0;
    @autoreleasepool {
        size_t a_bytes = (size_t)B * H * sizeof(float), q_bytes = a_bytes, kv_bytes = (size_t)B * KV * sizeof(float);
        size_t wq_bytes = (w_dtype == KONT_DTYPE_F16) ? (size_t)H * H * sizeof(uint16_t)  : kont_q4_matrix_bytes(H, H);
        size_t wk_bytes = (w_dtype == KONT_DTYPE_F16) ? (size_t)KV * H * sizeof(uint16_t) : kont_q4_matrix_bytes(KV, H);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:a_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWq = [rt->device newBufferWithLength:wq_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWk = [rt->device newBufferWithLength:wk_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWv = [rt->device newBufferWithLength:wk_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ1 = [rt->device newBufferWithLength:q_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufK1 = [rt->device newBufferWithLength:kv_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufV1 = [rt->device newBufferWithLength:kv_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ2 = [rt->device newBufferWithLength:q_bytes  options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufK2 = [rt->device newBufferWithLength:kv_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufV2 = [rt->device newBufferWithLength:kv_bytes options:MTLResourceStorageModeShared];
        if (!bufA || !bufWq || !bufWk || !bufWv || !bufQ1 || !bufK1 || !bufV1 || !bufQ2 || !bufK2 || !bufV2) return 0;

        float *a = (float *)bufA.contents;
        for (size_t i = 0; i < (size_t)B * H; ++i) a[i] = sinf((float)(i + 1u) * 0.083f) * 1.2f;
        if (w_dtype == KONT_DTYPE_F16) {
            uint16_t *wq = (uint16_t *)bufWq.contents, *wk = (uint16_t *)bufWk.contents, *wv = (uint16_t *)bufWv.contents;
            for (size_t i = 0; i < (size_t)H * H; ++i) wq[i] = kont_pack_f16(cosf((float)(i + 1u) * 0.019f) * 0.3f);
            for (size_t i = 0; i < (size_t)KV * H; ++i) {
                wk[i] = kont_pack_f16(sinf((float)(i + 5u) * 0.029f) * 0.3f);
                wv[i] = kont_pack_f16(cosf((float)(i + 9u) * 0.031f) * 0.3f);
            }
        } else {
            fill_q4_verify_matrix((uint8_t *)bufWq.contents, H,  H, 0xA5A55A5Au, 2654435761u, 13u, 0.02f, 11u, 0.004f);
            fill_q4_verify_matrix((uint8_t *)bufWk.contents, KV, H, 0xA5A55A5Bu, 2654435761u, 13u, 0.02f, 11u, 0.004f);
            fill_q4_verify_matrix((uint8_t *)bufWv.contents, KV, H, 0xA5A55A5Cu, 2654435761u, 13u, 0.02f, 11u, 0.004f);
        }
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        encode_ref_f16_or_q4_gemm(rt, enc, w_dtype, bufA, bufWq, bufQ1, B, H,  H, 1);
        encode_ref_f16_or_q4_gemm(rt, enc, w_dtype, bufA, bufWk, bufK1, B, KV, H, 1);
        encode_ref_f16_or_q4_gemm(rt, enc, w_dtype, bufA, bufWv, bufV1, B, KV, H, 1);
        if (!kont_metal_encode_fused_qkv(rt, enc, bufA, bufWq, bufWk, bufWv, bufQ2, bufK2, bufV2, w_dtype, B, H, KV)) {
            [enc endEncoding]; return 0;
        }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return (memcmp(bufQ1.contents, bufQ2.contents, q_bytes) == 0 &&
                memcmp(bufK1.contents, bufK2.contents, kv_bytes) == 0 &&
                memcmp(bufV1.contents, bufV2.contents, kv_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_q4_lm_head_vec4_0ulp(uint32_t V, uint32_t H, uint32_t B) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt->ready || V == 0u || H == 0u || (H & 31u) != 0u || B == 0u) return 0;
    @autoreleasepool {
        size_t a_bytes = (size_t)B * H * sizeof(float), w_bytes = kont_q4_matrix_bytes(V, H);
        size_t qoff = kont_q4_qs_bytes(V, H), c1_bytes = (size_t)V * sizeof(float);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:a_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:c1_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:c1_bytes * B options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN) return 0;

        float *a = (float *)bufA.contents;
        for (uint32_t b = 0; b < B; ++b)
            for (uint32_t k = 0; k < H; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                a[(size_t)b * H + k] = (b == 0u) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
            }
        fill_q4_verify_matrix((uint8_t *)bufW.contents, V, H, 0x13579BDFu, 2654435761u, 19u, 0.03f, 9u, 0.004f);
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_lm_head_q4_vec4];
        host_q4_gemm_params_t p1 = {(uint64_t)qoff, 1u, V, H, 0u};
        [enc setBuffer:bufA offset:0 atIndex:0]; [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2]; [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((V + 3u) / 4u, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
        host_q4_gemm_params_t pN = {(uint64_t)qoff, B, V, H, 0u};
        [enc setComputePipelineState:((B > 1u) ? rt->pso_lm_head_q4_vec4_b4 : rt->pso_lm_head_q4_vec4)];
        [enc setBuffer:bufCN offset:0 atIndex:2]; [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((V + 3u) / 4u, (B > 1u) ? ((B + 3u) / 4u) : 1u, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        return (memcmp(bufC1.contents, bufCN.contents, c1_bytes) == 0) ? 1 : 0;
    }
}

/* =========================================================================
 * Phase J2 Selective Final-Token Logits & Sparse LM-Head Helpers (Lean Thm 49)
 * ========================================================================= */

#endif /* KONT_ENABLE_METAL && __APPLE__ */
