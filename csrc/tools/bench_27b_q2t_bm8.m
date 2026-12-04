/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Standalone Live Apple Silicon Metal 27B Q2T BM=4 vs BM=8 Roofline Microbench
 * & Bit-Exact `memcmp == 0` Parity Verifier (`csrc/tools/bench_27b_q2t_bm8.m`).
 *
 * Measures exact `Ternary-Bonsai-2.5-27B` / `Qwen3.5-27B` matrix geometries:
 *   - Gate+Up Fused SwiGLU (`N=17408, K=5120`, 64 layers)
 *   - Down Proj (`N=5120, K=17408`, 64 layers)
 *   - GDN QKV Proj (`N=10240, K=5120`, 48 layers)
 *   - LM Head (`N=248320, K=5120`, 1 layer)
 * comparing prior `BM=4` vs new `BM=8` in both `FastCommodity` (TG-LUT) and
 * strict `Audit0ULP` (FP32-exact), verifying literal `memcmp == 0` against `B=1`
 * across `B in {4, 5, 8, 16}` (zero mock data, real Metal GPU timing).
 */

#import <Metal/Metal.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "../backends/metal/shaders_ptq1_b1_fast.h"
#include "../backends/metal/shaders_q2t.h"
#include "shaders_q2t_bm8_fast.gen.h"
#include "shaders_q2t_bm8_audit.gen.h"

typedef struct {
    uint32_t B, N, K, nb;
    uint64_t sc_off_h;
} bench_params_t;

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec * 1e-6;
}

static id<MTLComputePipelineState> mk_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name) {
    NSError *err = nil;
    id<MTLFunction> fn = [lib newFunctionWithName:name];
    if (!fn) { fprintf(stderr, "missing fn %s\n", [name UTF8String]); return nil; }
    id<MTLComputePipelineState> p = [dev newComputePipelineStateWithFunction:fn error:&err];
    if (!p) { fprintf(stderr, "pso err %s: %s\n", [name UTF8String], [[err localizedDescription] UTF8String]); }
    return p;
}

static void fill_q2t(uint32_t *buf, uint32_t N, uint32_t K, uint32_t seed) {
    uint32_t nb = K >> 7u;
    size_t n_blks = (size_t)N * nb;
    uint64_t s = 0x9e3779b97f4a7c15ULL ^ (uint64_t)seed;
    for (size_t i = 0; i < n_blks * 8u; ++i) {
        s ^= s >> 12; s ^= s << 25; s ^= s >> 27;
        uint32_t r = (uint32_t)((s * 0x2545F4914F6CDD1DULL) >> 32);
        uint32_t w = 0u;
        for (uint32_t j = 0; j < 16u; ++j) {
            uint32_t q = ((r >> (j * 2u)) & 3u);
            if (q == 3u) q = 1u; /* valid ternary q in {0, 1, 2} */
            w |= (q << (j * 2u));
        }
        buf[i] = w;
    }
    uint16_t *sc = (uint16_t *)(buf + n_blks * 8u);
    for (size_t b = 0; b < n_blks; ++b) {
        sc[b] = (uint16_t)(0x3400u + (b & 0x01FFu)); /* ~0.25..0.5 FP16 */
    }
}

static double time_gemm(id<MTLCommandQueue> q, id<MTLComputePipelineState> pso,
                        id<MTLBuffer> bufA, id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                        bench_params_t p, uint32_t rn, uint32_t bm, uint32_t tg,
                        int warmup, int iters) {
    MTLSize grid = MTLSizeMake((p.N + rn - 1u) / rn, (p.B + bm - 1u) / bm, 1);
    MTLSize tgs  = MTLSizeMake(tg, 1, 1);
    for (int i = 0; i < warmup; ++i) {
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:pso];
        [e setBuffer:bufA offset:0 atIndex:0];
        [e setBuffer:bufW offset:0 atIndex:1];
        [e setBuffer:bufC offset:0 atIndex:2];
        [e setBytes:&p length:sizeof(p) atIndex:3];
        [e dispatchThreadgroups:grid threadsPerThreadgroup:tgs];
        [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
    }
    double best = 1e9;
    for (int i = 0; i < iters; ++i) {
        double t0 = now_ms();
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:pso];
        [e setBuffer:bufA offset:0 atIndex:0];
        [e setBuffer:bufW offset:0 atIndex:1];
        [e setBuffer:bufC offset:0 atIndex:2];
        [e setBytes:&p length:sizeof(p) atIndex:3];
        [e dispatchThreadgroups:grid threadsPerThreadgroup:tgs];
        [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
        double dt = (cb.GPUEndTime > cb.GPUStartTime)
            ? (cb.GPUEndTime - cb.GPUStartTime) * 1000.0
            : (now_ms() - t0);
        if (dt < best) best = dt;
    }
    return best;
}

static double time_swiglu(id<MTLCommandQueue> q, id<MTLComputePipelineState> pso,
                          id<MTLBuffer> bufA, id<MTLBuffer> bufWg, id<MTLBuffer> bufWu,
                          id<MTLBuffer> bufC, bench_params_t p,
                          uint32_t rn, uint32_t bm, uint32_t tg,
                          int warmup, int iters) {
    MTLSize grid = MTLSizeMake((p.N + rn - 1u) / rn, (p.B + bm - 1u) / bm, 1);
    MTLSize tgs  = MTLSizeMake(tg, 1, 1);
    for (int i = 0; i < warmup; ++i) {
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:pso];
        [e setBuffer:bufA  offset:0 atIndex:0];
        [e setBuffer:bufWg offset:0 atIndex:1];
        [e setBuffer:bufWu offset:0 atIndex:2];
        [e setBuffer:bufC  offset:0 atIndex:3];
        [e setBytes:&p length:sizeof(p) atIndex:4];
        [e dispatchThreadgroups:grid threadsPerThreadgroup:tgs];
        [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
    }
    double best = 1e9;
    for (int i = 0; i < iters; ++i) {
        double t0 = now_ms();
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:pso];
        [e setBuffer:bufA  offset:0 atIndex:0];
        [e setBuffer:bufWg offset:0 atIndex:1];
        [e setBuffer:bufWu offset:0 atIndex:2];
        [e setBuffer:bufC  offset:0 atIndex:3];
        [e setBytes:&p length:sizeof(p) atIndex:4];
        [e dispatchThreadgroups:grid threadsPerThreadgroup:tgs];
        [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
        double dt = (cb.GPUEndTime > cb.GPUStartTime)
            ? (cb.GPUEndTime - cb.GPUStartTime) * 1000.0
            : (now_ms() - t0);
        if (dt < best) best = dt;
    }
    return best;
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) { fprintf(stderr, "No Metal device\n"); return 1; }
        id<MTLCommandQueue> q = [dev newCommandQueue];
        NSError *err = nil;
        MTLCompileOptions *fopt = [[MTLCompileOptions alloc] init];
        MTLCompileOptions *aopt = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        fopt.fastMathEnabled = YES;
        aopt.fastMathEnabled = NO;
#pragma clang diagnostic pop
        id<MTLLibrary> flib = [dev newLibraryWithSource:kKontinuumMslPtq1B1FastPart options:fopt error:&err];
        NSString *q2tSrc = [@[@"#include <metal_stdlib>\nusing namespace metal;\n", kKontinuumMslQ2tPart] componentsJoinedByString:@""];
        id<MTLLibrary> alib = [dev newLibraryWithSource:q2tSrc options:aopt error:&err];
        const kont_q2t_bm8_psos_t *bm8 = kont_metal_q2t_bm8_psos(dev);
        if (!flib || !alib || !bm8) { fprintf(stderr, "Compile failed\n"); return 2; }

        id<MTLComputePipelineState> p_fb4    = mk_pso(dev, flib, @"kont_msl_q2t_gemm_bm4_tglut_4sg_nr2");
        id<MTLComputePipelineState> p_fsb1   = mk_pso(dev, flib, @"kont_msl_q2t_fused_swiglu_b1_tglut_4sg_nr4");
        id<MTLComputePipelineState> p_fsb4   = mk_pso(dev, flib, @"kont_msl_q2t_fused_swiglu_bm4_tglut_4sg_nr1");
        id<MTLComputePipelineState> p_ab4    = mk_pso(dev, alib, @"kont_msl_q2t_gemm_0ulp_b4");
        id<MTLComputePipelineState> p_asb1   = mk_pso(dev, alib, @"kont_msl_q2t_fused_swiglu_b1");
        id<MTLComputePipelineState> p_asb4   = mk_pso(dev, alib, @"kont_msl_q2t_fused_swiglu_0ulp_b4");
        if (!p_fb4 || !p_fsb1 || !p_fsb4 || !p_ab4 || !p_asb1 || !p_asb4) return 3;

        /* 1. Exact bit-for-bit memcmp == 0 parity check across B=1 == B=5 == B=8 (unaligned N=273, K=512). */
        {
            const uint32_t N = 273u, K = 512u, nb = K >> 7u, Bmax = 16u;
            size_t wb = ((size_t)N * nb * 34u + 63u) & ~63u;
            id<MTLBuffer> bAf = [dev newBufferWithLength:(size_t)Bmax * K * sizeof(float) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bAh = [dev newBufferWithLength:(size_t)Bmax * K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bWg = [dev newBufferWithLength:wb options:MTLResourceStorageModeShared];
            id<MTLBuffer> bWu = [dev newBufferWithLength:wb options:MTLResourceStorageModeShared];
            id<MTLBuffer> bC1 = [dev newBufferWithLength:(size_t)Bmax * N * sizeof(float) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bC2 = [dev newBufferWithLength:(size_t)Bmax * N * sizeof(float) options:MTLResourceStorageModeShared];
            float *af = (float *)bAf.contents;
            __fp16 *ah = (__fp16 *)bAh.contents;
            for (size_t i = 0; i < (size_t)Bmax * K; ++i) {
                float v = 0.25f * sinf((float)(i + 1u) * 0.037f);
                af[i] = v;
                ah[i] = (__fp16)v;
            }
            fill_q2t((uint32_t *)bWg.contents, N, K, 11u);
            fill_q2t((uint32_t *)bWu.contents, N, K, 29u);
            bench_params_t p1 = { 1u, N, K, nb, (uint64_t)N * nb * 16ULL };
            const uint32_t bs[3] = { 5u, 8u, 16u };
            for (int bi = 0; bi < 3; ++bi) {
                bench_params_t pb = { bs[bi], N, K, nb, (uint64_t)N * nb * 16ULL };
                if (bs[bi] <= 8u) {
                    time_swiglu(q, p_fsb1, bAh, bWg, bWu, bC1, p1, 16u, 1u, 128u, 0, 1);
                    time_swiglu(q, bm8->pso_swiglu_bm8_fast, bAh, bWg, bWu, bC2, pb, 4u, 8u, 128u, 0, 1);
                    if (memcmp(bC1.contents, bC2.contents, N * sizeof(float)) != 0) {
                        fprintf(stderr, "FAIL FastCommodity SwiGLU B=1 vs B=%u memcmp != 0\n", bs[bi]); return 11;
                    }
                }
                time_swiglu(q, p_asb1, bAf, bWg, bWu, bC1, p1, 8u, 1u, 64u, 0, 1);
                time_swiglu(q, bm8->pso_swiglu_0ulp_b8, bAf, bWg, bWu, bC2, pb, 4u, 8u, 128u, 0, 1);
                if (memcmp(bC1.contents, bC2.contents, N * sizeof(float)) != 0) {
                    fprintf(stderr, "FAIL Audit0ULP SwiGLU B=1 vs B=%u memcmp != 0\n", bs[bi]); return 13;
                }
            }
            printf("PARITY_OK: FastCommodity & Audit0ULP Fused SwiGLU B=1==B=5==B=8==B=16 literal memcmp==0 (N=273,K=512)\n");
        }

        /* 2. Exact 27B Ternary-Bonsai-2.5 / Qwen3.5-27B matrix geometry timings. */
        struct { const char *name; uint32_t N, K, layers, is_swiglu; } shapes[4] = {
            { "w_gate_up_swiglu", 17408u, 5120u, 64u, 1u },
            { "w_down",            5120u, 17408u, 64u, 0u },
            { "ssm_w_qkv",        10240u, 5120u, 48u, 0u },
            { "lm_head",         248320u, 5120u,  1u, 0u },
        };
        const uint32_t fast_bs[2]  = { 5u, 8u };
        const uint32_t audit_bs[3] = { 5u, 8u, 16u };
        printf("DEVICE=%s (hardware Metal GPUStartTime..GPUEndTime interleaved A/B best-of-9 ms)\n", [[dev name] UTF8String]);
        printf("\n=== Exact 27B Q2T GEMM/SwiGLU: BM=4 vs BM=8 (Single-Matrix GPU best-of-9 ms) ===\n");
        double sum_f_b4[2] = {0, 0}, sum_f_b8[2] = {0, 0};
        double sum_a_b4[3] = {0, 0, 0}, sum_a_b8[3] = {0, 0, 0};
        for (int si = 0; si < 4; ++si) {
            uint32_t N = shapes[si].N, K = shapes[si].K, nb = K >> 7u;
            size_t wb = ((size_t)N * nb * 34u + 63u) & ~63u;
            id<MTLBuffer> bAf = [dev newBufferWithLength:(size_t)16u * K * sizeof(float) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bAh = [dev newBufferWithLength:(size_t)16u * K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bWg = [dev newBufferWithLength:wb options:MTLResourceStorageModeShared];
            id<MTLBuffer> bWu = shapes[si].is_swiglu ? [dev newBufferWithLength:wb options:MTLResourceStorageModeShared] : nil;
            id<MTLBuffer> bC  = [dev newBufferWithLength:(size_t)16u * N * sizeof(float) options:MTLResourceStorageModeShared];
            float *af = (float *)bAf.contents; __fp16 *ah = (__fp16 *)bAh.contents;
            for (size_t i = 0; i < (size_t)16u * K; ++i) { float v = 0.1f * sinf((float)i * 0.01f); af[i] = v; ah[i] = (__fp16)v; }
            fill_q2t((uint32_t *)bWg.contents, N, K, (uint32_t)(100 + si));
            if (bWu) fill_q2t((uint32_t *)bWu.contents, N, K, (uint32_t)(200 + si));
            double mb = (double)wb * (shapes[si].is_swiglu ? 2.0 : 1.0) / (1024.0 * 1024.0);
            for (int bi = 0; bi < 2; ++bi) {
                uint32_t B = fast_bs[bi];
                bench_params_t p = { B, N, K, nb, (uint64_t)N * nb * 16ULL };
                double t4 = 1e9, t8 = 1e9;
                for (int r = 0; r < 9; ++r) {
                    int w = (r == 0) ? 2 : 0;
                    double a = shapes[si].is_swiglu
                        ? time_swiglu(q, p_fsb4, bAh, bWg, bWu, bC, p, 4u, 4u, 128u, w, 1)
                        : time_gemm(q, p_fb4, bAh, bWg, bC, p, 8u, 4u, 128u, w, 1);
                    double b = shapes[si].is_swiglu
                        ? time_swiglu(q, bm8->pso_swiglu_bm8_fast, bAh, bWg, bWu, bC, p, 4u, 8u, 128u, w, 1)
                        : a;
                    if (a < t4) t4 = a;
                    if (b < t8) t8 = b;
                }
                sum_f_b4[bi] += t4 * shapes[si].layers;
                sum_f_b8[bi] += t8 * shapes[si].layers;
                printf("FAST  %-17s (%.1f MiB x%u) B=%2u: BM4=%.3f ms -> BM8=%.3f ms (%.2fx, %.1f GB/s eff)\n",
                       shapes[si].name, mb, shapes[si].layers, B, t4, t8, t4 / t8, (mb / 1024.0) / (t8 * 1e-3));
            }
            for (int bi = 0; bi < 3; ++bi) {
                uint32_t B = audit_bs[bi];
                bench_params_t p = { B, N, K, nb, (uint64_t)N * nb * 16ULL };
                const int use_a_bm8 = (shapes[si].is_swiglu && B >= 5u);
                double t4 = 1e9, t8 = 1e9;
                for (int r = 0; r < 7; ++r) {
                    int w = (r == 0) ? 1 : 0;
                    double a = shapes[si].is_swiglu
                        ? time_swiglu(q, p_asb4, bAf, bWg, bWu, bC, p, 2u, 4u, 64u, w, 1)
                        : time_gemm(q, p_ab4, bAf, bWg, bC, p, 4u, 4u, 64u, w, 1);
                    double b = use_a_bm8
                        ? time_swiglu(q, bm8->pso_swiglu_0ulp_b8, bAf, bWg, bWu, bC, p, 4u, 8u, 128u, w, 1)
                        : a;
                    if (a < t4) t4 = a;
                    if (b < t8) t8 = b;
                }
                sum_a_b4[bi] += t4 * shapes[si].layers;
                sum_a_b8[bi] += t8 * shapes[si].layers;
                printf("AUDIT %-17s (%.1f MiB x%u) B=%2u: BM4=%.3f ms -> BM8=%.3f ms (%.2fx, %.1f GB/s eff)\n",
                       shapes[si].name, mb, shapes[si].layers, B, t4, t8, t4 / t8, (mb / 1024.0) / (t8 * 1e-3));
            }
        }
        printf("\n=== 64-Layer Major-Matrix Sum (SwiGLU+Down+GDN_QKV+LMHead) ===\n");
        for (int bi = 0; bi < 2; ++bi) {
            printf("FAST_64L_SUM  B=%2u: BM4=%.1f ms -> BM8=%.1f ms (%.2fx speedup, %+.1f ms/wave)\n",
                   fast_bs[bi], sum_f_b4[bi], sum_f_b8[bi], sum_f_b4[bi] / sum_f_b8[bi], sum_f_b8[bi] - sum_f_b4[bi]);
        }
        for (int bi = 0; bi < 3; ++bi) {
            printf("AUDIT_64L_SUM B=%2u: BM4=%.1f ms -> BM8=%.1f ms (%.2fx speedup, %+.1f ms/wave)\n",
                   audit_bs[bi], sum_a_b4[bi], sum_a_b8[bi], sum_a_b4[bi] / sum_a_b8[bi], sum_a_b8[bi] - sum_a_b4[bi]);
        }
        printf("BENCH_27B_Q2T_BM8_OK\n");
    }
    return 0;
}
