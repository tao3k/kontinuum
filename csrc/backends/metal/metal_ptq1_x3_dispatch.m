/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Raw PTQ1_0 (1.75 bpw, ZERO `.q2t` sidecar) Metal PSO Lifecycle & Dispatch:
 *   - Strict Audit0ULP (`fastMathEnabled = NO`, `shaders_ptq1_x3_strict.h`)
 *   - FastCommodity TG-LUT (`BM=4/8`) + Direct-A AMX (`8x32`, `16x32`, `24x32`,
 *     `64x32`, `64x64`, `shaders_ptq1_x3_fast.h`), single-weight-sweep up to B=24!
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_q2t_internal.h"
#include "kont_profile_dispatch.h"
#include "kont_dag_desc.h"
#include "shaders_ptq1_x3_fast.h"
#include "shaders_ptq1_x3_strict.h"
#include <dispatch/dispatch.h>

typedef struct { uint32_t B, N, K, nb; uint64_t sc_off_h; } kont_ptq1_x3_params_t;

typedef struct {
    id<MTLComputePipelineState> gemm_bm4, gemm_bm8;
    id<MTLComputePipelineState> swiglu_bm4, swiglu_bm8;
    id<MTLComputePipelineState> amx_gemm_8x32, amx_gemm_16x32, amx_gemm_24x32;
    id<MTLComputePipelineState> amx_swiglu_8x32, amx_swiglu_16x32, amx_swiglu_24x32;
    id<MTLComputePipelineState> amx_swiglu_64x32, amx_gemm_64x64;
} kont_ptq1_x3_psos_t;

static const kont_ptq1_x3_psos_t *kont_get_ptq1_x3_psos(id<MTLDevice> dev) {
    static dispatch_once_t once;
    static kont_ptq1_x3_psos_t psos;
    dispatch_once(&once, ^{
        @autoreleasepool {
            if (!dev) return;
            MTLCompileOptions *opts = [MTLCompileOptions new];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = YES;
#pragma clang diagnostic pop
            NSError *err = nil;
            id<MTLLibrary> lib = [dev newLibraryWithSource:kKontinuumMslPtq1X3FastPart options:opts error:&err];
            if (!lib) return;
            psos.gemm_bm4         = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_gemm_bm4_tglut_4sg_nr4");
            psos.gemm_bm8         = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_gemm_bm8_tglut_4sg_nr2");
            psos.swiglu_bm4       = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_fused_swiglu_bm4_tglut_4sg_nr2");
            psos.swiglu_bm8       = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_fused_swiglu_bm8_tglut_4sg_nr1");
            psos.amx_gemm_8x32    = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_8x32_tglut_dirA");
            psos.amx_gemm_16x32   = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_16x32_tglut_dirA");
            psos.amx_gemm_24x32   = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_24x32_tglut_dirA");
            psos.amx_swiglu_8x32  = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_fused_swiglu_8x32_tglut_dirA");
            psos.amx_swiglu_16x32 = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_fused_swiglu_16x32_tglut_dirA");
            psos.amx_swiglu_24x32 = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_fused_swiglu_24x32_tglut_dirA");
            psos.amx_swiglu_64x32 = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_fused_swiglu_64x32_tglut_dirA");
            psos.amx_gemm_64x64   = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_64x64_tglut_dirA");
        }
    });
    return &psos;
}

static inline int kont_ptq1_x3_f32_to_f16_rows(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                               id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> bufA, uint32_t B, uint32_t K) {
    if (!rt->pso_f32_to_f16 || !mc->buf_A_f16 ||
        mc->buf_A_f16.length < (size_t)B * (size_t)K * sizeof(uint16_t)) return 0;
    kont_metal_encode_elemwise_buf2(enc, rt->pso_f32_to_f16, bufA, mc->buf_A_f16, B * K);
    return 1;
}

static inline id<MTLComputePipelineState> x3_select_amx_mx32_gemm(const kont_ptq1_x3_psos_t *x3,
                                                                  uint32_t B, uint32_t *out_bm) {
    if (B >= 17u && B <= 24u && x3->amx_gemm_24x32) { *out_bm = 24u; return x3->amx_gemm_24x32; }
    if (B >= 13u && B <= 16u && x3->amx_gemm_16x32) { *out_bm = 16u; return x3->amx_gemm_16x32; }
    if (B == 8u              && x3->amx_gemm_8x32)  { *out_bm = 8u;  return x3->amx_gemm_8x32; }
    *out_bm = 0u;
    return nil;
}

static inline id<MTLComputePipelineState> x3_select_amx_mx32_swiglu(const kont_ptq1_x3_psos_t *x3,
                                                                    uint32_t B, uint32_t *out_bm) {
    if (B >= 17u && B <= 24u && x3->amx_swiglu_24x32) { *out_bm = 24u; return x3->amx_swiglu_24x32; }
    if (B >= 13u && B <= 16u && x3->amx_swiglu_16x32) { *out_bm = 16u; return x3->amx_swiglu_16x32; }
    if (B == 8u              && x3->amx_swiglu_8x32)  { *out_bm = 8u;  return x3->amx_swiglu_8x32; }
    *out_bm = 0u;
    return nil;
}

int kont_metal_ptq1_x3_encode_gemm_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                       id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> bufA, int b_pad_f16,
                                       id<MTLBuffer> bufW, uint64_t w_off,
                                       id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K,
                                       int32_t deterministic_gemm) {
    if (B == 0u || N == 0u || (K & 127u) != 0u) return 0;
    const kont_ptq1_x3_psos_t *x3 = kont_get_ptq1_x3_psos(rt->device);
    const uint32_t nb = K >> 7u;
    kont_ptq1_x3_params_t p = { B, N, K, nb, 0ULL };
    id<MTLBuffer> rawW = (w_off == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufW, N, K) : bufW;
    if (deterministic_gemm) {
        return kont_metal_ptq1_x3_encode_strict_gemm_raw(rt, enc, bufA, rawW, w_off, bufC, B, N, K);
    }
    if (B < 2u) return 0;

    /* Single-weight-sweep Direct-A (8*MT)x32 TG-LUT AMX (11.0 KiB SRAM, ZERO .q2t):
     *   - B=8:      8x32 AMX (1 sweep)
     *   - B=9..16: 16x32 AMX (1 sweep — eliminates 3x BM4 & 2x 8x32 sweeps on coalesced R=2/3!)
     *   - B=17..24: 24x32 AMX (1 sweep — eliminates 3x 8x32 sweeps on coalesced R=4 B=20!) */
    uint32_t amx_bm = 0u;
    id<MTLComputePipelineState> amx_pso = kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)
        ? x3_select_amx_mx32_gemm(x3, B, &amx_bm) : nil;
    if (amx_pso && amx_bm > 0u) {
        const uint32_t need_pad = ((B + amx_bm - 1u) / amx_bm) * amx_bm;
        int pad_ready = (b_pad_f16 >= (int)need_pad && ((uint32_t)b_pad_f16 & 7u) == 0u)
                      ? b_pad_f16 : kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, K, deterministic_gemm);
        if (pad_ready >= (int)need_pad) {
            [enc setComputePipelineState:amx_pso];
            [enc setBuffer:mc->buf_A_f16 offset:0                 atIndex:0];
            [enc setBuffer:rawW          offset:(NSUInteger)w_off atIndex:1];
            [enc setBuffer:bufC          offset:0                 atIndex:2];
            [enc setBytes:&p             length:sizeof(p)         atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + amx_bm - 1u) / amx_bm, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }

    const uint32_t def_slot = (B <= 4u || (B >= 9u && B <= 12u)) ? (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM4
                            : ((B <= 8u) ? (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM8
                            : ((B >= 25u) ? (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_64X64 : 0u));
    const uint32_t sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_LINEAR, (uint16_t)KONT_KDTYPE_PTQ1,
        (uint8_t)KONT_KREGIME_FAST, B, N, 0u, def_slot);

    if ((sel == (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM4 || sel == (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM8) &&
        kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) &&
        (b_pad_f16 >= (int)B || kont_ptq1_x3_f32_to_f16_rows(rt, mc, enc, bufA, B, K))) {
        const int is_bm8 = (sel == (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM8 && x3->gemm_bm8 != nil);
        id<MTLComputePipelineState> pso = is_bm8 ? x3->gemm_bm8 : x3->gemm_bm4;
        if (pso) {
            const uint32_t bm = is_bm8 ? 8u : 4u;
            const uint32_t rn = is_bm8 ? 8u : 16u;
            [enc setComputePipelineState:pso];
            [enc setBuffer:mc->buf_A_f16 offset:0                 atIndex:0];
            [enc setBuffer:rawW          offset:(NSUInteger)w_off atIndex:1];
            [enc setBuffer:bufC          offset:0                 atIndex:2];
            [enc setBytes:&p             length:sizeof(p)         atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + rn - 1u) / rn, (B + bm - 1u) / bm, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    if (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_64X64 && x3->amx_gemm_64x64 &&
        kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) {
        const uint32_t need_pad = (B + 63u) & ~63u;
        int pad_ready = (b_pad_f16 >= (int)need_pad && ((uint32_t)b_pad_f16 & 63u) == 0u)
                      ? b_pad_f16 : kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, K, deterministic_gemm);
        if (pad_ready >= (int)need_pad) {
            [enc setComputePipelineState:x3->amx_gemm_64x64];
            [enc setBuffer:mc->buf_A_f16 offset:0                 atIndex:0];
            [enc setBuffer:rawW          offset:(NSUInteger)w_off atIndex:1];
            [enc setBuffer:bufC          offset:0                 atIndex:2];
            [enc setBytes:&p             length:sizeof(p)         atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + 63u) / 64u, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            return 1;
        }
    }
    return 0;
}

int kont_metal_ptq1_x3_encode_fused_swiglu_upbias_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                      id<MTLComputeCommandEncoder> enc,
                                                      id<MTLBuffer> bufA,
                                                      id<MTLBuffer> bufWg, uint64_t wg_off,
                                                      id<MTLBuffer> bufWu, uint64_t wu_off,
                                                      id<MTLBuffer> bufC, id<MTLBuffer> bufUpBias,
                                                      uint32_t B, uint32_t F, uint32_t H,
                                                      int32_t deterministic_gemm) {
    if (B == 0u || F == 0u || (H & 127u) != 0u) return 0;
    const kont_ptq1_x3_psos_t *x3 = kont_get_ptq1_x3_psos(rt->device);
    const uint32_t nb = H >> 7u;
    kont_ptq1_x3_params_t p = { B, F, H, nb, bufUpBias ? 1ULL : 0ULL };
    id<MTLBuffer> ub_buf = bufUpBias ? bufUpBias : bufC;
    id<MTLBuffer> rg = (wg_off == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufWg, F, H) : bufWg;
    id<MTLBuffer> ru = (wu_off == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufWu, F, H) : bufWu;
    if (deterministic_gemm) {
        return kont_metal_ptq1_x3_encode_strict_swiglu_upbias_raw(rt, enc, bufA, rg, wg_off, ru, wu_off, bufC, bufUpBias, B, F, H);
    }
    if (B < 2u) {
        return bufUpBias
            ? kont_metal_ptq1_x3_encode_strict_swiglu_upbias_raw(rt, enc, bufA, rg, wg_off, ru, wu_off, bufC, bufUpBias, B, F, H)
            : 0;
    }

    uint32_t amx_bm = 0u;
    id<MTLComputePipelineState> amx_pso = kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)
        ? x3_select_amx_mx32_swiglu(x3, B, &amx_bm) : nil;
    if (amx_pso && amx_bm > 0u) {
        const uint32_t need_pad = ((B + amx_bm - 1u) / amx_bm) * amx_bm;
        int pad_ready = kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, H, deterministic_gemm);
        if (pad_ready >= (int)need_pad) {
            [enc setComputePipelineState:amx_pso];
            [enc setBuffer:mc->buf_A_f16 offset:0                  atIndex:0];
            [enc setBuffer:rg            offset:(NSUInteger)wg_off atIndex:1];
            [enc setBuffer:ru            offset:(NSUInteger)wu_off atIndex:2];
            [enc setBuffer:bufC          offset:0                  atIndex:3];
            [enc setBytes:&p             length:sizeof(p)          atIndex:4];
            [enc setBuffer:ub_buf        offset:0                  atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + amx_bm - 1u) / amx_bm, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }

    const uint32_t def_slot = (B <= 4u || (B >= 9u && B <= 12u)) ? (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM4
                            : ((B <= 8u) ? (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM8
                            : ((B >= 25u && B <= 96u) ? (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_64X32 : 0u));
    const uint32_t sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_FUSED_SWIGLU, (uint16_t)KONT_KDTYPE_PTQ1,
        (uint8_t)KONT_KREGIME_FAST, B, F, 0u, def_slot);

    if ((sel == (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM4 || sel == (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM8) &&
        kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) &&
        kont_ptq1_x3_f32_to_f16_rows(rt, mc, enc, bufA, B, H)) {
        const int is_bm8 = (sel == (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM8 && x3->swiglu_bm8 != nil);
        id<MTLComputePipelineState> pso = is_bm8 ? x3->swiglu_bm8 : x3->swiglu_bm4;
        if (pso) {
            const uint32_t bm = is_bm8 ? 8u : 4u;
            const uint32_t rn = is_bm8 ? 4u : 8u;
            [enc setComputePipelineState:pso];
            [enc setBuffer:mc->buf_A_f16 offset:0                  atIndex:0];
            [enc setBuffer:rg            offset:(NSUInteger)wg_off atIndex:1];
            [enc setBuffer:ru            offset:(NSUInteger)wu_off atIndex:2];
            [enc setBuffer:bufC          offset:0                  atIndex:3];
            [enc setBytes:&p             length:sizeof(p)          atIndex:4];
            [enc setBuffer:ub_buf        offset:0                  atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake((F + rn - 1u) / rn, (B + bm - 1u) / bm, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    if (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_64X32 && x3->amx_swiglu_64x32 &&
        kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) {
        const uint32_t need_pad = (B + 63u) & ~63u;
        int pad_ready = kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, H, deterministic_gemm);
        if (pad_ready >= (int)need_pad) {
            [enc setComputePipelineState:x3->amx_swiglu_64x32];
            [enc setBuffer:mc->buf_A_f16 offset:0                  atIndex:0];
            [enc setBuffer:rg            offset:(NSUInteger)wg_off atIndex:1];
            [enc setBuffer:ru            offset:(NSUInteger)wu_off atIndex:2];
            [enc setBuffer:bufC          offset:0                  atIndex:3];
            [enc setBytes:&p             length:sizeof(p)          atIndex:4];
            [enc setBuffer:ub_buf        offset:0                  atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 63u) / 64u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    return 0;
}

int kont_metal_ptq1_x3_encode_fused_swiglu_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                               id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> bufA,
                                               id<MTLBuffer> bufWg, uint64_t wg_off,
                                               id<MTLBuffer> bufWu, uint64_t wu_off,
                                               id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H,
                                               int32_t deterministic_gemm) {
    return kont_metal_ptq1_x3_encode_fused_swiglu_upbias_off(
        rt, mc, enc, bufA, bufWg, wg_off, bufWu, wu_off, bufC, nil, B, F, H, deterministic_gemm);
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
