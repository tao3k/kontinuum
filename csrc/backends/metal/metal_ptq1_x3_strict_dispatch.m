/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Raw PTQ1_0 Strict Audit0ULP (`fastMathEnabled = NO`, IEEE-754 FP32)
 * Metal PSO Lifecycle & POO-KDT Host Encoder (`metal_ptq1_x3_strict_dispatch.m`):
 *   Consumes single-source build-time generated `shaders_ptq1_x3_strict.gen.h`
 *   emitted directly from `kernel/tile-pipeline/ptq1-strict-ast.ss`
 *   (ADR-0071 Pillar III, `REQ-SINGLE-SOURCE-KERNEL-CODEGEN`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_q2t_internal.h"
#include "kont_profile_dispatch.h"
#include "shaders_ptq1_x3_strict.gen.h"
#include <dispatch/dispatch.h>
#include <string.h>

typedef struct { uint32_t B, N, K, nb; uint64_t sc_off_h; } kont_ptq1_strict_params_t;
typedef struct {
    uint32_t B, K, nb, n_projs;
    uint32_t N[4];
    uint32_t tile_end[4];
} kont_ptq1_strict_multi_params_t;

typedef struct {
    id<MTLComputePipelineState> gemv_b1, gemm_bm4, gemm_bm8, gemm_tga_8sg_bm8;
    id<MTLComputePipelineState> swiglu_b1, swiglu_bm4, swiglu_bm8;
    id<MTLComputePipelineState> multi_b1, multi_bm4, multi_bm8;
} kont_ptq1_strict_psos_t;

uint64_t kont_metal_ptq1_strict_shader_digest(void) {
    return kKontinuumAstDigestPtq1X3Strict;
}

static const kont_ptq1_strict_psos_t *kont_get_ptq1_strict_psos(id<MTLDevice> dev) {
    static dispatch_once_t once;
    static kont_ptq1_strict_psos_t psos;
    dispatch_once(&once, ^{
        @autoreleasepool {
            if (!dev) return;
            MTLCompileOptions *sopts = [MTLCompileOptions new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            sopts.fastMathEnabled = NO;
#pragma clang diagnostic pop
            NSError *serr = nil;
            id<MTLLibrary> slib = [dev newLibraryWithSource:kKontinuumMslPtq1X3StrictPart options:sopts error:&serr];
            if (!slib) return;
            psos.gemv_b1          = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_gemv_b1_tglut");
            psos.gemm_bm4         = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_gemm_bm4_tglut");
            psos.gemm_bm8         = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_gemm_bm8_tglut");
            psos.gemm_tga_8sg_bm8 = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_gemm_tga_8sg_bm8_nr2");
            psos.swiglu_b1        = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_swiglu_b1_tglut");
            psos.swiglu_bm4       = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_swiglu_bm4_tglut");
            psos.swiglu_bm8       = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_swiglu_bm8_tglut");
            psos.multi_b1         = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_multi_b1_tglut");
            psos.multi_bm4        = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_multi_bm4_tglut");
            psos.multi_bm8        = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_multi_bm8_tglut");
        }
    });
    return &psos;
}

int kont_metal_ptq1_x3_encode_strict_gemm_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                              id<MTLBuffer> bufA, id<MTLBuffer> rawW, uint64_t w_off,
                                              id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K) {
    if (!rt || !enc || !bufA || !rawW || !bufC || B == 0u || N == 0u || K == 0u || (K & 127u) != 0u) return 0;
    kont_ptq1_strict_params_t p = { B, N, K, K >> 7u, 0ULL };
    if (B > 1u && rt->pso_ptq1_gemm_staged_0ulp) {
        const uint32_t sbm = rt->staged_ptq1_gemm_bm ? rt->staged_ptq1_gemm_bm : 4u;
        const uint32_t srn = (sbm == 4u) ? 16u : 8u;
        [enc setComputePipelineState:rt->pso_ptq1_gemm_staged_0ulp];
        [enc setBuffer:bufA offset:0                 atIndex:0];
        [enc setBuffer:rawW offset:(NSUInteger)w_off atIndex:1];
        [enc setBuffer:bufC offset:0                 atIndex:2];
        [enc setBytes:&p    length:sizeof(p)         atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((N + srn - 1u) / srn, (B + sbm - 1u) / sbm, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return 1;
    }
    const kont_ptq1_strict_psos_t *sp = kont_get_ptq1_strict_psos(rt->device);
    const uint32_t def_slot = (B == 1u) ? (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_0ULP_B1
                            : ((B <= 4u) ? (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_0ULP_B4
                                         : (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_0ULP_B8);
    const uint32_t sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_LINEAR, (uint16_t)KONT_KDTYPE_PTQ1,
        (uint8_t)KONT_KREGIME_AUDIT, B, N, 1u, def_slot);
    const int is_b1  = (B == 1u) || (sel == (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_0ULP_B1);
    const int use_tga8 = (!is_b1 && B >= 8u && ((B & 7u) == 0u || B >= 12u) && sp->gemm_tga_8sg_bm8 != nil);
    const int use_bm4  = (!is_b1 && !use_tga8) && (sp->gemm_bm4 != nil);
    id<MTLComputePipelineState> pso = is_b1 ? sp->gemv_b1
        : (use_tga8 ? sp->gemm_tga_8sg_bm8 : (use_bm4 ? sp->gemm_bm4 : sp->gemm_bm8));
    if (!pso) return 0;
    const uint32_t bm  = is_b1 ? 1u : (use_bm4 ? 4u : 8u);
    const uint32_t rn  = (is_b1 || use_bm4 || use_tga8) ? 16u : 8u;
    const uint32_t tgs = use_tga8 ? 256u : 128u;
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0                 atIndex:0];
    [enc setBuffer:rawW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC offset:0                 atIndex:2];
    [enc setBytes:&p    length:sizeof(p)         atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake((N + rn - 1u) / rn, (B + bm - 1u) / bm, 1)
        threadsPerThreadgroup:MTLSizeMake(tgs, 1, 1)];
    return 1;
}

int kont_metal_ptq1_x3_encode_strict_swiglu_upbias_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                       id<MTLBuffer> bufA,
                                                       id<MTLBuffer> rg, uint64_t wg_off,
                                                       id<MTLBuffer> ru, uint64_t wu_off,
                                                       id<MTLBuffer> bufC, id<MTLBuffer> up_bias,
                                                       uint32_t B, uint32_t F, uint32_t H) {
    if (!rt || !enc || !bufA || !rg || !ru || !bufC || B == 0u || F == 0u || H == 0u || (H & 127u) != 0u) return 0;
    kont_ptq1_strict_params_t p = { B, F, H, H >> 7u, up_bias ? 1ULL : 0ULL };
    id<MTLBuffer> ub_buf = up_bias ? up_bias : bufC;
    if (B > 1u && rt->pso_ptq1_swiglu_staged_0ulp) {
        const uint32_t sbm = rt->staged_ptq1_swiglu_bm ? rt->staged_ptq1_swiglu_bm : 4u;
        const uint32_t srn = (sbm == 4u) ? 8u : 4u;
        [enc setComputePipelineState:rt->pso_ptq1_swiglu_staged_0ulp];
        [enc setBuffer:bufA   offset:0                  atIndex:0];
        [enc setBuffer:rg     offset:(NSUInteger)wg_off atIndex:1];
        [enc setBuffer:ru     offset:(NSUInteger)wu_off atIndex:2];
        [enc setBuffer:bufC   offset:0                  atIndex:3];
        [enc setBytes:&p      length:sizeof(p)          atIndex:4];
        [enc setBuffer:ub_buf offset:0                  atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake((F + srn - 1u) / srn, (B + sbm - 1u) / sbm, 1)
            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        return 1;
    }
    const kont_ptq1_strict_psos_t *sp = kont_get_ptq1_strict_psos(rt->device);
    const uint32_t def_slot = (B == 1u) ? (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_0ULP_B1
                            : ((B <= 4u) ? (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_0ULP_B4
                                         : (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_0ULP_B8);
    const uint32_t sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_FUSED_SWIGLU, (uint16_t)KONT_KDTYPE_PTQ1,
        (uint8_t)KONT_KREGIME_AUDIT, B, F, 1u, def_slot);
    const int is_b1   = (B == 1u) || (sel == (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_0ULP_B1);
    const int use_bm4 = (!is_b1) && (sp->swiglu_bm4 != nil);
    id<MTLComputePipelineState> pso = is_b1 ? sp->swiglu_b1 : (use_bm4 ? sp->swiglu_bm4 : sp->swiglu_bm8);
    if (!pso) return 0;
    const uint32_t bm = is_b1 ? 1u : (use_bm4 ? 4u : 8u);
    const uint32_t rn = use_bm4 ? 8u : 4u;
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA   offset:0                  atIndex:0];
    [enc setBuffer:rg     offset:(NSUInteger)wg_off atIndex:1];
    [enc setBuffer:ru     offset:(NSUInteger)wu_off atIndex:2];
    [enc setBuffer:bufC   offset:0                  atIndex:3];
    [enc setBytes:&p      length:sizeof(p)          atIndex:4];
    [enc setBuffer:ub_buf offset:0                  atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake((F + rn - 1u) / rn, (B + bm - 1u) / bm, 1)
        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    return 1;
}

int kont_metal_ptq1_x3_encode_strict_swiglu_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                id<MTLBuffer> bufA,
                                                id<MTLBuffer> rg, uint64_t wg_off,
                                                id<MTLBuffer> ru, uint64_t wu_off,
                                                id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H) {
    return kont_metal_ptq1_x3_encode_strict_swiglu_upbias_raw(rt, enc, bufA, rg, wg_off, ru, wu_off, bufC, nil, B, F, H);
}

int kont_metal_ptq1_x3_encode_strict_multi_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> bufA, uint32_t n_projs,
                                               id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                               id<MTLBuffer> const *bufCs, const uint32_t *Ns,
                                               uint32_t B, uint32_t K) {
    if (!rt || !enc || !bufA || !bufWs || !bufCs || !Ns ||
        n_projs < 2u || n_projs > 4u || B == 0u || K == 0u || (K & 127u) != 0u) return 0;
    id<MTLComputePipelineState> pso = nil;
    uint32_t bm = 4u;
    uint32_t rn = 16u;
    if (B > 1u && rt->pso_ptq1_multi_staged_0ulp) {
        pso = rt->pso_ptq1_multi_staged_0ulp;
        bm  = rt->staged_ptq1_multi_bm ? rt->staged_ptq1_multi_bm : 4u;
        rn  = (bm == 4u) ? 16u : 8u;
    } else {
        const kont_ptq1_strict_psos_t *sp = kont_get_ptq1_strict_psos(rt->device);
        const uint32_t def_slot = (B == 1u) ? (uint32_t)KONT_KSLOT_M_PTQ1_MULTI_0ULP_B1
                                : ((B <= 4u) ? (uint32_t)KONT_KSLOT_M_PTQ1_MULTI_0ULP_B4
                                             : (uint32_t)KONT_KSLOT_M_PTQ1_MULTI_0ULP_B8);
        const uint32_t sel = kont_kernel_dispatch_active_select(
            (uint16_t)KONT_KOP_FUSED_MULTI, (uint16_t)KONT_KDTYPE_PTQ1,
            (uint8_t)KONT_KREGIME_AUDIT, B, Ns[0], 1u, def_slot);
        const int is_b1   = (B == 1u) || (sel == (uint32_t)KONT_KSLOT_M_PTQ1_MULTI_0ULP_B1);
        const int use_bm4 = (!is_b1) && (sp->multi_bm4 != nil);
        pso = is_b1 ? sp->multi_b1 : (use_bm4 ? sp->multi_bm4 : sp->multi_bm8);
        bm  = is_b1 ? 1u : (use_bm4 ? 4u : 8u);
        rn  = use_bm4 ? 16u : 8u;
    }
    if (!pso) return 0;
    kont_ptq1_strict_multi_params_t p;
    memset(&p, 0, sizeof(p));
    p.B = B; p.K = K; p.nb = K >> 7u; p.n_projs = n_projs;
    uint32_t cum = 0u;
    for (uint32_t i = 0u; i < 4u; ++i) {
        p.N[i] = (i < n_projs) ? Ns[i] : 0u;
        if (i < n_projs) cum += (Ns[i] + rn - 1u) / rn;
        p.tile_end[i] = cum;
    }
    if (cum == 0u) return 0;
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0 atIndex:0];
    for (uint32_t i = 0u; i < 4u; ++i) {
        id<MTLBuffer> wb = (i < n_projs) ? bufWs[i] : bufWs[0];
        uint64_t      wo = w_offs ? ((i < n_projs) ? w_offs[i] : w_offs[0]) : 0ULL;
        id<MTLBuffer> cb = (i < n_projs) ? bufCs[i] : bufCs[0];
        [enc setBuffer:wb offset:(NSUInteger)wo atIndex:(1u + i)];
        [enc setBuffer:cb offset:0              atIndex:(5u + i)];
    }
    [enc setBytes:&p length:sizeof(p) atIndex:9];
    [enc dispatchThreadgroups:MTLSizeMake(cum, (B + bm - 1u) / bm, 1)
        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    return 1;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
