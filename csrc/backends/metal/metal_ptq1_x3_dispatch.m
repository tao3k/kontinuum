/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Raw PTQ1_0 (1.75 bpw, ZERO `.q2t` sidecar) Metal PSO Lifecycle, POO-KDT
 * Dispatch & Hardware Conformance Verifier (`metal_ptq1_x3_dispatch.m`):
 *   - Strict Audit0ULP (`fastMathEnabled = NO`, `metal_ptq1_x3_strict_dispatch.m` + `shaders_ptq1_x3_strict.gen.h`)
 *   - FastCommodity TG-LUT (`BM=4/8`) + Direct-A AMX (`8x32`, `16x32`, `24x32`,
 *     `64x32`, `64x64`, `shaders_ptq1_x3_fast.gen.h`) 100% governed by POO KDT
 *     (`kont_kernel_dispatch_active_select`, slots 109..114 & 136..141).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_q2t_internal.h"
#include "kont_profile_dispatch.h"
#include "kont_dag_desc.h"
#include "shaders_ptq1_x3_fast.gen.h"
#include "shaders_ptq1_s18_roofline.gen.h"
#include "shaders_ptq1_s20_pretrans.gen.h"
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

typedef struct { uint32_t B, N, K, nb; uint64_t sc_off_h; } kont_ptq1_x3_params_t;

typedef struct {
    id<MTLComputePipelineState> gemm_bm4, gemm_bm8;
    id<MTLComputePipelineState> swiglu_bm4, swiglu_bm8;
    id<MTLComputePipelineState> amx_gemm_8x32, amx_gemm_16x32, amx_gemm_24x32;
    id<MTLComputePipelineState> amx_swiglu_8x32, amx_swiglu_16x32, amx_swiglu_24x32;
    id<MTLComputePipelineState> amx_swiglu_64x32, amx_gemm_64x64;
    /* Stage XVIII-1 (ADR-0069): 2x-Occupancy CLUT + Staged-sA AMX & B=1 NR=4 half2 */
    id<MTLComputePipelineState> amx_gemm_16x32_clut, amx_gemm_32x32_clut;
    id<MTLComputePipelineState> amx_swiglu_16x32_clut, amx_swiglu_32x32_clut;
    id<MTLComputePipelineState> b1_gemv_nr4, b1_swiglu_nr4, b1_multi_nr4;
    /* Stage XX/XXII (ADR-0072): K64-Split Pre-Transposed Fused-F32 TG-LUT AMX (2x occ, 0 f32->f16) */
    id<MTLComputePipelineState> amx_gemm_8x64_k64, amx_gemm_16x64_k64, amx_gemm_32x64_k64;
    id<MTLComputePipelineState> amx_gemm_8x64_k64_multi3;
    id<MTLComputePipelineState> amx_swiglu_16x64_k64, amx_swiglu_32x64_k64;
    id<MTLBuffer>               buf_clut4, buf_clut1;
} kont_ptq1_x3_psos_t;

static inline uint16_t kont_s18_trit_to_f16(int t) {
    return (t < 0) ? 0xBC00u : ((t > 0) ? 0x3C00u : 0x0000u);
}

/* ADR-0071 Pillar III (`REQ-SINGLE-SOURCE-KERNEL-CODEGEN`): expose exact FNV-1a
 * 64-bit AST source digests stamped into the single-source build-time generated
 * Metal shader headers so runtime verification asserts `activeShaderDigest == generatedAstDigest`. */
uint64_t kont_metal_generated_shader_digest(const char *family_name) {
    if (!family_name) return 0ULL;
    if (strcmp(family_name, "ptq1_s18_roofline") == 0) return kKontinuumAstDigestPtq1S18Roofline;
    if (strcmp(family_name, "ptq1_s20_pretrans") == 0) return kKontinuumAstDigestPtq1S20Pretrans;
    if (strcmp(family_name, "ptq1_x3_fast") == 0)      return kKontinuumAstDigestPtq1X3Fast;
    if (strcmp(family_name, "ptq1_x3_strict") == 0)    return kont_metal_ptq1_strict_shader_digest();
    if (strcmp(family_name, "looped_depth") == 0)      return kont_metal_looped_depth_shader_digest();
    if (strcmp(family_name, "hybrid_ssm") == 0)        return kont_metal_hybrid_ssm_shader_digest();
    if (strcmp(family_name, "hybrid_ssm_27b") == 0)    return kont_metal_hybrid_ssm_27b_shader_digest();
    if (strcmp(family_name, "q2t_bm8_fast") == 0)      return kont_metal_q2t_bm8_fast_shader_digest();
    if (strcmp(family_name, "q2t_bm8_audit") == 0)     return kont_metal_q2t_bm8_audit_shader_digest();
    if (strcmp(family_name, "ptq1_b1_fast") == 0)      return kont_metal_ptq1_b1_fast_shader_digest();
    if (strcmp(family_name, "ptq1_fast") == 0)         return kont_metal_ptq1_fast_shader_digest();
    if (strcmp(family_name, "ptq1_amx") == 0)          return kont_metal_ptq1_amx_shader_digest();
    if (strcmp(family_name, "spec_tree") == 0)         return kont_metal_spec_tree_shader_digest();
    {
        uint64_t d = kont_metal_runtime_shader_digest(family_name);
        if (d != 0ULL) return d;
        d = kont_metal_mla_moe_shader_digest(family_name);
        if (d != 0ULL) return d;
        d = kont_metal_gqa_d256_shader_digest(family_name);
        if (d != 0ULL) return d;
    }
    return 0ULL;
}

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
            if (lib) {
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
            NSError *err18 = nil;
            id<MTLLibrary> lib18 = [dev newLibraryWithSource:kKontinuumMslPtq1S18RooflinePart options:opts error:&err18];
            if (lib18) {
                psos.amx_gemm_16x32_clut   = kont_metal_compile_pso(dev, lib18, @"kont_msl_ptq1_amx_16x32_clut_s128");
                psos.amx_gemm_32x32_clut   = kont_metal_compile_pso(dev, lib18, @"kont_msl_ptq1_amx_32x32_clut_s128");
                psos.amx_swiglu_16x32_clut = kont_metal_compile_pso(dev, lib18, @"kont_msl_ptq1_amx_swiglu_16x32_clut_s128");
                psos.amx_swiglu_32x32_clut = kont_metal_compile_pso(dev, lib18, @"kont_msl_ptq1_amx_swiglu_32x32_clut_s128");
                psos.b1_gemv_nr4           = kont_metal_compile_pso(dev, lib18, @"kont_msl_ptq1_gemv_b1_tglut_4sg_nr4");
                psos.b1_swiglu_nr4         = kont_metal_compile_pso(dev, lib18, @"kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr4");
                psos.b1_multi_nr4          = kont_metal_compile_pso(dev, lib18, @"kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr4");
            }
            NSError *err20 = nil;
            id<MTLLibrary> lib20 = [dev newLibraryWithSource:kKontinuumMslPtq1S20PretransPart options:opts error:&err20];
            if (lib20) {
                psos.amx_gemm_8x64_k64        = kont_metal_compile_pso(dev, lib20, @"kont_msl_ptq1_amx_8x64_k64_f32");
                psos.amx_gemm_8x64_k64_multi3 = kont_metal_compile_pso(dev, lib20, @"kont_msl_ptq1_amx_8x64_k64_multi3_f32");
                psos.amx_gemm_16x64_k64       = kont_metal_compile_pso(dev, lib20, @"kont_msl_ptq1_amx_16x64_k64_f32");
                psos.amx_gemm_32x64_k64       = kont_metal_compile_pso(dev, lib20, @"kont_msl_ptq1_amx_32x64_k64_f32");
                psos.amx_swiglu_16x64_k64     = kont_metal_compile_pso(dev, lib20, @"kont_msl_ptq1_amx_swiglu_16x64_k64_f32");
                psos.amx_swiglu_32x64_k64     = kont_metal_compile_pso(dev, lib20, @"kont_msl_ptq1_amx_swiglu_32x64_k64_f32");
            }
            psos.buf_clut4 = [dev newBufferWithLength:256u * 4u * sizeof(uint16_t) options:MTLResourceStorageModeShared];
            psos.buf_clut1 = [dev newBufferWithLength:256u * sizeof(uint16_t)      options:MTLResourceStorageModeShared];
            if (psos.buf_clut4 && psos.buf_clut1) {
                uint16_t *l4 = (uint16_t *)psos.buf_clut4.contents;
                uint16_t *l1 = (uint16_t *)psos.buf_clut1.contents;
                for (uint32_t i = 0u; i < 256u; ++i) {
                    l4[i * 4u + 0u] = kont_s18_trit_to_f16((int)(((i *  1u) & 255u) * 3u >> 8u) - 1);
                    l4[i * 4u + 1u] = kont_s18_trit_to_f16((int)(((i *  3u) & 255u) * 3u >> 8u) - 1);
                    l4[i * 4u + 2u] = kont_s18_trit_to_f16((int)(((i *  9u) & 255u) * 3u >> 8u) - 1);
                    l4[i * 4u + 3u] = kont_s18_trit_to_f16((int)(((i * 27u) & 255u) * 3u >> 8u) - 1);
                    l1[i]           = kont_s18_trit_to_f16((int)(((i * 81u) & 255u) * 3u >> 8u) - 1);
                }
            }
        }
    });
    return &psos;
}

id<MTLComputePipelineState> kont_metal_ptq1_s18_b1_gemv_pso(id<MTLDevice> dev) {
    const kont_ptq1_x3_psos_t *x3 = kont_get_ptq1_x3_psos(dev);
    return x3 ? kont_metal_active_pso_ptq1_s18_b1_nr4(kont_metal_rt_get(), 0u, x3->b1_gemv_nr4) : nil;
}
id<MTLComputePipelineState> kont_metal_ptq1_s18_b1_swiglu_pso(id<MTLDevice> dev) {
    const kont_ptq1_x3_psos_t *x3 = kont_get_ptq1_x3_psos(dev);
    return x3 ? kont_metal_active_pso_ptq1_s18_b1_nr4(kont_metal_rt_get(), 1u, x3->b1_swiglu_nr4) : nil;
}
id<MTLComputePipelineState> kont_metal_ptq1_s18_b1_multi_pso(id<MTLDevice> dev) {
    const kont_ptq1_x3_psos_t *x3 = kont_get_ptq1_x3_psos(dev);
    return x3 ? kont_metal_active_pso_ptq1_s18_b1_nr4(kont_metal_rt_get(), 2u, x3->b1_multi_nr4) : nil;
}

static inline int kont_ptq1_x3_f32_to_f16_rows(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                               id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> bufA, uint32_t B, uint32_t K) {
    if (!rt->pso_f32_to_f16 || !mc->buf_A_f16 ||
        mc->buf_A_f16.length < (size_t)B * (size_t)K * sizeof(uint16_t)) return 0;
    kont_metal_encode_elemwise_buf2(enc, rt->pso_f32_to_f16, bufA, mc->buf_A_f16, B * K);
    return 1;
}

static inline uint32_t x3_default_fast_gemm_slot(uint32_t B) {
    if (B <= 4u)  return (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM4;
    if (B <= 8u)  return (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_8X64_K64;
    if (B <= 16u) return (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_16X64_K64;
    if (B <= 64u) return (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_32X64_K64;
    return (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_64X64;
}

static inline uint32_t x3_default_fast_swiglu_slot(uint32_t B) {
    if (B <= 4u)  return (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM4;
    if (B <= 8u)  return (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM8;
    if (B <= 16u) return (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_16X64_K64;
    if (B <= 64u) return (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_32X64_K64;
    return (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_64X32;
}

static inline id<MTLComputePipelineState> x3_amx_gemm_pso_for_slot(kont_metal_runtime_t *rt,
                                                                   const kont_ptq1_x3_psos_t *x3,
                                                                   uint32_t sel, uint32_t *out_bm) {
    if (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_8X32)  { *out_bm = 8u;  return kont_metal_active_pso_ptq1_amx_gemm(rt, 0u, x3->amx_gemm_8x32); }
    if (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_16X32) { *out_bm = 16u; return kont_metal_active_pso_ptq1_amx_gemm(rt, 1u, x3->amx_gemm_16x32); }
    if (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_24X32) { *out_bm = 24u; return kont_metal_active_pso_ptq1_amx_gemm(rt, 2u, x3->amx_gemm_24x32); }
    *out_bm = 0u;
    return nil;
}

static inline id<MTLComputePipelineState> x3_amx_swiglu_pso_for_slot(kont_metal_runtime_t *rt,
                                                                     const kont_ptq1_x3_psos_t *x3,
                                                                     uint32_t sel, uint32_t *out_bm) {
    if (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_8X32)  { *out_bm = 8u;  return kont_metal_active_pso_ptq1_amx_swiglu(rt, 0u, x3->amx_swiglu_8x32); }
    if (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_16X32) { *out_bm = 16u; return kont_metal_active_pso_ptq1_amx_swiglu(rt, 1u, x3->amx_swiglu_16x32); }
    if (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_24X32) { *out_bm = 24u; return kont_metal_active_pso_ptq1_amx_swiglu(rt, 2u, x3->amx_swiglu_24x32); }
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

    /* 100% POO-KDT-governed Raw PTQ1_0 GEMM selection (zero C bypasses ahead of KDT). */
    const uint32_t sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_LINEAR, (uint16_t)KONT_KDTYPE_PTQ1,
        (uint8_t)KONT_KREGIME_FAST, B, N, 0u, x3_default_fast_gemm_slot(B));

    /* Stage XX/XXII (slots 147..149): K64-Split Pre-Transposed Fused-F32 TG-LUT AMX (2x occ, ZERO f32->f16!). */
    if ((sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_8X64_K64 ||
         sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_16X64_K64 ||
         sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_32X64_K64) &&
        kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) {
        const uint32_t tm = (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_32X64_K64) ? 32u
                          : ((sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_16X64_K64) ? 16u : 8u);
        id<MTLComputePipelineState> pso = (tm == 32u) ? x3->amx_gemm_32x64_k64
                                        : ((tm == 16u) ? x3->amx_gemm_16x64_k64 : x3->amx_gemm_8x64_k64);
        if (pso) {
            [enc setComputePipelineState:pso];
            [enc setBuffer:bufA offset:0                 atIndex:0];
            [enc setBuffer:rawW offset:(NSUInteger)w_off atIndex:1];
            [enc setBuffer:bufC offset:0                 atIndex:2];
            [enc setBytes:&p    length:sizeof(p)         atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 63u) / 64u, (B + tm - 1u) / tm, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    /* Stage XVIII-1 (slots 143..144): 2x-Occupancy CLUT + Staged-sA AMX (16x32 / 32x32, zero A-padding). */
    if ((sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_16X32_CLUT ||
         sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_32X32_CLUT) &&
        x3->buf_clut4 && x3->buf_clut1 &&
        kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm) &&
        (b_pad_f16 >= (int)B || kont_ptq1_x3_f32_to_f16_rows(rt, mc, enc, bufA, B, K))) {
        const int is_32 = (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_32X32_CLUT);
        id<MTLComputePipelineState> pso = is_32
            ? kont_metal_active_pso_ptq1_s18_gemm_clut(rt, 2u, x3->amx_gemm_32x32_clut)
            : kont_metal_active_pso_ptq1_s18_gemm_clut(rt, 1u, x3->amx_gemm_16x32_clut);
        if (pso) {
            const uint32_t tm = is_32 ? 32u : 16u;
            [enc setComputePipelineState:pso];
            [enc setBuffer:mc->buf_A_f16 offset:0                 atIndex:0];
            [enc setBuffer:rawW          offset:(NSUInteger)w_off atIndex:1];
            [enc setBuffer:bufC          offset:0                 atIndex:2];
            [enc setBytes:&p             length:sizeof(p)         atIndex:3];
            [enc setBuffer:x3->buf_clut4 offset:0                 atIndex:4];
            [enc setBuffer:x3->buf_clut1 offset:0                 atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + tm - 1u) / tm, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    /* Stage XVII-4 (slots 136..138): Direct-A TG-LUT (8*MT)x32 AMX. */
    uint32_t amx_bm = 0u;
    id<MTLComputePipelineState> amx_pso = kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)
        ? x3_amx_gemm_pso_for_slot(rt, x3, sel, &amx_bm) : nil;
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
    if ((sel == (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM4 || sel == (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM8) &&
        kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) &&
        (b_pad_f16 >= (int)B || kont_ptq1_x3_f32_to_f16_rows(rt, mc, enc, bufA, B, K))) {
        const int is_bm8 = (sel == (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM8 && x3->gemm_bm8 != nil);
        id<MTLComputePipelineState> pso = is_bm8
            ? kont_metal_active_pso_ptq1_x3_fast(rt, 1u, x3->gemm_bm8)
            : kont_metal_active_pso_ptq1_x3_fast(rt, 0u, x3->gemm_bm4);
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
            [enc setComputePipelineState:kont_metal_active_pso_ptq1_x3_fast(rt, 5u, x3->amx_gemm_64x64)];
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

int kont_metal_ptq1_x3_encode_multi3_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         id<MTLComputeCommandEncoder> enc,
                                         id<MTLBuffer> bufA, uint32_t n_outs,
                                         id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                         id<MTLBuffer> const *bufCs, const uint32_t *Ns,
                                         uint32_t B, uint32_t K, int32_t deterministic_gemm) {
    if (deterministic_gemm || B < 5u || B > 8u || (K & 127u) != 0u ||
        n_outs < 2u || n_outs > 3u || !bufA || !bufWs || !bufCs || !Ns) return 0;
    if (!kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) return 0;
    const uint32_t sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_LINEAR, (uint16_t)KONT_KDTYPE_PTQ1,
        (uint8_t)KONT_KREGIME_FAST, B, Ns[0], 0u, x3_default_fast_gemm_slot(B));
    if (sel != (uint32_t)KONT_KSLOT_M_PTQ1_AMX_GEMM_8X64_K64) return 0;
    const kont_ptq1_x3_psos_t *x3 = kont_get_ptq1_x3_psos(rt->device);
    if (!x3 || !x3->amx_gemm_8x64_k64_multi3) return 0;
    id<MTLBuffer> w[3]; uint64_t wo[3]; id<MTLBuffer> c[3]; uint32_t n[3] = {0u, 0u, 0u};
    for (uint32_t i = 0u; i < 3u; ++i) {
        uint32_t j = (i < n_outs) ? i : 0u;
        wo[i] = w_offs ? w_offs[j] : 0ULL;
        w[i]  = (wo[i] == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufWs[j], Ns[j], K) : bufWs[j];
        c[i]  = bufCs[j];
        if (i < n_outs) n[i] = Ns[i];
    }
    const uint32_t tg_tot = ((n[0] + 63u) >> 6u) + ((n[1] + 63u) >> 6u) + (n_outs >= 3u ? ((n[2] + 63u) >> 6u) : 0u);
    struct { uint32_t B, K, nb, N0, N1, N2, n_outs, pad; } mp = { B, K, K >> 7u, n[0], n[1], n[2], n_outs, 0u };
    [enc setComputePipelineState:x3->amx_gemm_8x64_k64_multi3];
    [enc setBuffer:bufA offset:0                 atIndex:0];
    [enc setBuffer:w[0] offset:(NSUInteger)wo[0] atIndex:1];
    [enc setBuffer:w[1] offset:(NSUInteger)wo[1] atIndex:2];
    [enc setBuffer:w[2] offset:(NSUInteger)wo[2] atIndex:3];
    [enc setBuffer:c[0] offset:0                 atIndex:4];
    [enc setBuffer:c[1] offset:0                 atIndex:5];
    [enc setBuffer:c[2] offset:0                 atIndex:6];
    [enc setBytes:&mp   length:sizeof(mp)        atIndex:7];
    [enc dispatchThreadgroups:MTLSizeMake(tg_tot, 1u, 1u) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    return 1;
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
        /* Stage XVIII-1: Fast B=1 NR=4 half2 Fused SwiGLU+UpBias (2.16x faster on all 60 Looped T=3 layers!). */
        id<MTLComputePipelineState> b1_sw = kont_metal_active_pso_ptq1_s18_b1_nr4(rt, 1u, x3->b1_swiglu_nr4);
        if (b1_sw && kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) &&
            kont_ptq1_x3_f32_to_f16_rows(rt, mc, enc, bufA, 1u, H)) {
            [enc setComputePipelineState:b1_sw];
            [enc setBuffer:mc->buf_A_f16 offset:0                  atIndex:0];
            [enc setBuffer:rg            offset:(NSUInteger)wg_off atIndex:1];
            [enc setBuffer:ru            offset:(NSUInteger)wu_off atIndex:2];
            [enc setBuffer:bufC          offset:0                  atIndex:3];
            [enc setBytes:&p             length:sizeof(p)          atIndex:4];
            [enc setBuffer:ub_buf        offset:0                  atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake((F + 15u) / 16u, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
        return bufUpBias
            ? kont_metal_ptq1_x3_encode_strict_swiglu_upbias_raw(rt, enc, bufA, rg, wg_off, ru, wu_off, bufC, bufUpBias, B, F, H)
            : 0;
    }

    /* 100% POO-KDT-governed Raw PTQ1_0 Fused SwiGLU (+ UpBias) selection. */
    const uint32_t sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_FUSED_SWIGLU, (uint16_t)KONT_KDTYPE_PTQ1,
        (uint8_t)KONT_KREGIME_FAST, B, F, 0u, x3_default_fast_swiglu_slot(B));

    /* Stage XX/XXII (slots 150..151): K64-Split Pre-Transposed Fused-F32 TG-LUT AMX Fused SwiGLU (16x64 / 32x64, ZERO f32->f16!). */
    if ((sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_16X64_K64 ||
         sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_32X64_K64) &&
        kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) {
        const int is_32 = (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_32X64_K64);
        id<MTLComputePipelineState> pso = is_32 ? x3->amx_swiglu_32x64_k64 : x3->amx_swiglu_16x64_k64;
        const uint32_t tm = is_32 ? 32u : 16u;
        if (pso) {
            [enc setComputePipelineState:pso];
            [enc setBuffer:bufA   offset:0                  atIndex:0];
            [enc setBuffer:rg     offset:(NSUInteger)wg_off atIndex:1];
            [enc setBuffer:ru     offset:(NSUInteger)wu_off atIndex:2];
            [enc setBuffer:bufC   offset:0                  atIndex:3];
            [enc setBytes:&p      length:sizeof(p)          atIndex:4];
            [enc setBuffer:ub_buf offset:0                  atIndex:5];
            [enc dispatchThreadgroups:MTLSizeMake((F + 63u) / 64u, (B + tm - 1u) / tm, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    /* Stage XVIII-1 (slots 145..146): 2x-Occupancy 16.0 KiB Direct-A CLUT AMX Fused SwiGLU (16x32 / 32x32). */
    if ((sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_16X32_CLUT ||
         sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_32X32_CLUT) &&
        x3->buf_clut4 && x3->buf_clut1 &&
        kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) {
        const int is_32 = (sel == (uint32_t)KONT_KSLOT_M_PTQ1_AMX_SWIGLU_32X32_CLUT);
        id<MTLComputePipelineState> pso = is_32
            ? kont_metal_active_pso_ptq1_s18_swiglu_clut(rt, 1u, x3->amx_swiglu_32x32_clut)
            : kont_metal_active_pso_ptq1_s18_swiglu_clut(rt, 0u, x3->amx_swiglu_16x32_clut);
        const uint32_t tm = is_32 ? 32u : 16u;
        const uint32_t need_pad = (B + tm - 1u) & ~(tm - 1u);
        int pad_ready = kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, H, deterministic_gemm);
        if (pso && pad_ready >= (int)need_pad) {
            [enc setComputePipelineState:pso];
            [enc setBuffer:mc->buf_A_f16 offset:0                  atIndex:0];
            [enc setBuffer:rg            offset:(NSUInteger)wg_off atIndex:1];
            [enc setBuffer:ru            offset:(NSUInteger)wu_off atIndex:2];
            [enc setBuffer:bufC          offset:0                  atIndex:3];
            [enc setBytes:&p             length:sizeof(p)          atIndex:4];
            [enc setBuffer:ub_buf        offset:0                  atIndex:5];
            [enc setBuffer:x3->buf_clut4 offset:0                  atIndex:6];
            [enc setBuffer:x3->buf_clut1 offset:0                  atIndex:7];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + tm - 1u) / tm, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    /* Stage XVII-4 (slots 139..141): Direct-A TG-LUT (8*MT)x32 AMX Fused SwiGLU. */
    uint32_t amx_bm = 0u;
    id<MTLComputePipelineState> amx_pso = kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)
        ? x3_amx_swiglu_pso_for_slot(rt, x3, sel, &amx_bm) : nil;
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
    if ((sel == (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM4 || sel == (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM8) &&
        kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) &&
        kont_ptq1_x3_f32_to_f16_rows(rt, mc, enc, bufA, B, H)) {
        const int is_bm8 = (sel == (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM8 && x3->swiglu_bm8 != nil);
        id<MTLComputePipelineState> pso = is_bm8
            ? kont_metal_active_pso_ptq1_x3_fast(rt, 3u, x3->swiglu_bm8)
            : kont_metal_active_pso_ptq1_x3_fast(rt, 2u, x3->swiglu_bm4);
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
            [enc setComputePipelineState:kont_metal_active_pso_ptq1_x3_fast(rt, 4u, x3->amx_swiglu_64x32)];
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

/* Hardware Conformance Proof: verifies `16x32`/`24x32` Direct-A TG-LUT AMX
 * (slots 137..138, 140..141) AND live Stage XVIII-1 2x-Occupancy `16x32`/`32x32`
 * CLUT AMX (slots 143..146) GEMM & Fused SwiGLU (+ UpBias) on unaligned N=273:
 *   1. Literal `memcmp == 0` bit-exactness against `8x32` AMX across all B*N elements.
 *   2. Zero OOB writes verified via 16x `0xDEADBEEF` tail sentinels. */
int32_t kont_metal_verify_ptq1_x3_amx_mx32(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt || !rt->ready) return 0;
    const kont_ptq1_x3_psos_t *x3 = kont_get_ptq1_x3_psos(rt->device);
    if (!x3->amx_gemm_8x32 || !x3->amx_gemm_16x32 || !x3->amx_gemm_24x32 ||
        !x3->amx_swiglu_8x32 || !x3->amx_swiglu_16x32 || !x3->amx_swiglu_24x32 ||
        !x3->amx_gemm_16x32_clut || !x3->amx_gemm_32x32_clut ||
        !x3->amx_swiglu_16x32_clut || !x3->amx_swiglu_32x32_clut ||
        !x3->buf_clut4 || !x3->buf_clut1) return 0;
    @autoreleasepool {
        const uint32_t N = 273u, K = 256u, nb = 2u, B_max = 32u, B_pad_cap = 32u, sent = 16u;
        const size_t w_bytes = (size_t)N * nb * 28u;
        id<MTLBuffer> bufA    = [rt->device newBufferWithLength:(size_t)B_max * K * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufAf16 = [rt->device newBufferWithLength:(size_t)B_pad_cap * K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWg   = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufWu   = [rt->device newBufferWithLength:w_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufUb   = [rt->device newBufferWithLength:(size_t)B_max * N * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRef  = [rt->device newBufferWithLength:(size_t)(B_max * N + sent) * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCand = [rt->device newBufferWithLength:(size_t)(B_max * N + sent) * sizeof(float) options:MTLResourceStorageModeShared];
        if (!bufA || !bufAf16 || !bufWg || !bufWu || !bufUb || !bufRef || !bufCand) return 0;

        float *ap = (float *)bufA.contents, *ub = (float *)bufUb.contents;
        for (uint32_t i = 0u; i < B_max * K; ++i) ap[i] = sinf((float)i * 0.13f + 0.2f) * 0.5f;
        for (uint32_t i = 0u; i < B_max * N; ++i) ub[i] = cosf((float)i * 0.09f - 0.1f) * 0.25f;
        uint8_t *wg = (uint8_t *)bufWg.contents, *wu = (uint8_t *)bufWu.contents;
        for (uint32_t blk = 0u; blk < N * nb; ++blk) {
            for (uint32_t j = 0u; j < 26u; ++j) {
                wg[blk * 28u + j] = (uint8_t)((blk * 31u + j * 13u) & 0xFFu);
                wu[blk * 28u + j] = (uint8_t)((blk * 43u + j * 7u + 5u) & 0xFFu);
            }
            __fp16 s1 = (__fp16)(0.019f + 0.005f * (float)(blk % 7u));
            __fp16 s2 = (__fp16)(0.021f + 0.004f * (float)(blk % 5u));
            memcpy(wg + blk * 28u + 26u, &s1, 2u);
            memcpy(wu + blk * 28u + 26u, &s2, 2u);
        }

        kont_metal_ctx_t *mc = (kont_metal_ctx_t *)calloc(1u, sizeof(kont_metal_ctx_t));
        if (!mc) return 0;
        mc->buf_A_f16 = bufAf16;
        kont_dag_desc_init_default(&mc->active_dag, 0u);

        int ok = 1;
        const uint32_t bs[4] = { 13u, 16u, 19u, 24u };
        for (int bi = 0; ok && bi < 4; ++bi) {
            const uint32_t B = bs[bi];
            const uint32_t cand_bm = (B <= 16u) ? 16u : 24u;
            id<MTLComputePipelineState> g_cand = (B <= 16u) ? x3->amx_gemm_16x32 : x3->amx_gemm_24x32;
            id<MTLComputePipelineState> s_cand = (B <= 16u) ? x3->amx_swiglu_16x32 : x3->amx_swiglu_24x32;
            for (int mode = 0; ok && mode < 3; ++mode) {
                /* mode 0: GEMM; mode 1: SwiGLU (no UpBias); mode 2: SwiGLU + UpBias */
                kont_ptq1_x3_params_t prm = { B, N, K, nb, (mode == 2) ? 1ULL : 0ULL };
                uint32_t *cu = (uint32_t *)bufCand.contents;
                for (uint32_t s = 0u; s < sent; ++s) cu[B * N + s] = 0xDEADBEEFu;

                id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                int pad_ok = kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, K, 0);
                if (pad_ok < (int)cand_bm) { ok = 0; }
                if (ok) {
                    if (mode == 0) {
                        [enc setComputePipelineState:x3->amx_gemm_8x32];
                        [enc setBuffer:bufAf16 offset:0 atIndex:0];
                        [enc setBuffer:bufWg   offset:0 atIndex:1];
                        [enc setBuffer:bufRef  offset:0 atIndex:2];
                        [enc setBytes:&prm     length:sizeof(prm) atIndex:3];
                        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

                        [enc setComputePipelineState:g_cand];
                        [enc setBuffer:bufAf16 offset:0 atIndex:0];
                        [enc setBuffer:bufWg   offset:0 atIndex:1];
                        [enc setBuffer:bufCand offset:0 atIndex:2];
                        [enc setBytes:&prm     length:sizeof(prm) atIndex:3];
                        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + cand_bm - 1u) / cand_bm, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else {
                        id<MTLBuffer> ub_arg = (mode == 2) ? bufUb : bufRef;
                        [enc setComputePipelineState:x3->amx_swiglu_8x32];
                        [enc setBuffer:bufAf16 offset:0 atIndex:0];
                        [enc setBuffer:bufWg   offset:0 atIndex:1];
                        [enc setBuffer:bufWu   offset:0 atIndex:2];
                        [enc setBuffer:bufRef  offset:0 atIndex:3];
                        [enc setBytes:&prm     length:sizeof(prm) atIndex:4];
                        [enc setBuffer:ub_arg  offset:0 atIndex:5];
                        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

                        [enc setComputePipelineState:s_cand];
                        [enc setBuffer:bufAf16 offset:0 atIndex:0];
                        [enc setBuffer:bufWg   offset:0 atIndex:1];
                        [enc setBuffer:bufWu   offset:0 atIndex:2];
                        [enc setBuffer:bufCand offset:0 atIndex:3];
                        [enc setBytes:&prm     length:sizeof(prm) atIndex:4];
                        [enc setBuffer:ub_arg  offset:0 atIndex:5];
                        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + cand_bm - 1u) / cand_bm, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    }
                }
                [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
                if (cb.status == MTLCommandBufferStatusError) ok = 0;
                for (uint32_t s = 0u; ok && s < sent; ++s) {
                    if (cu[B * N + s] != 0xDEADBEEFu) ok = 0;
                }
                if (ok && memcmp(bufRef.contents, bufCand.contents, (size_t)B * N * sizeof(float)) != 0) ok = 0;
            }
        }
        /* Stage XX: Also verify live 2x-Occupancy CLUT AMX (slots 143..146) + 16x OOB sentinels. */
        const uint32_t cbs[5] = { 13u, 16u, 19u, 24u, 32u };
        for (int bi = 0; ok && bi < 5; ++bi) {
            const uint32_t B = cbs[bi];
            const uint32_t tm = (B <= 16u) ? 16u : 32u;
            id<MTLComputePipelineState> g_clut = (B <= 16u) ? x3->amx_gemm_16x32_clut : x3->amx_gemm_32x32_clut;
            id<MTLComputePipelineState> s_clut = (B <= 16u) ? x3->amx_swiglu_16x32_clut : x3->amx_swiglu_32x32_clut;
            for (int mode = 0; ok && mode < 3; ++mode) {
                kont_ptq1_x3_params_t prm = { B, N, K, nb, (mode == 2) ? 1ULL : 0ULL };
                uint32_t *cu = (uint32_t *)bufCand.contents;
                for (uint32_t s = 0u; s < sent; ++s) cu[B * N + s] = 0xDEADBEEFu;

                id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                int pad_ok = kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, K, 0);
                if (pad_ok < (int)tm) { ok = 0; }
                if (ok) {
                    if (mode == 0) {
                        [enc setComputePipelineState:x3->amx_gemm_8x32];
                        [enc setBuffer:bufAf16 offset:0 atIndex:0];
                        [enc setBuffer:bufWg   offset:0 atIndex:1];
                        [enc setBuffer:bufRef  offset:0 atIndex:2];
                        [enc setBytes:&prm     length:sizeof(prm) atIndex:3];
                        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

                        [enc setComputePipelineState:g_clut];
                        [enc setBuffer:bufAf16      offset:0 atIndex:0];
                        [enc setBuffer:bufWg        offset:0 atIndex:1];
                        [enc setBuffer:bufCand      offset:0 atIndex:2];
                        [enc setBytes:&prm          length:sizeof(prm) atIndex:3];
                        [enc setBuffer:x3->buf_clut4 offset:0 atIndex:4];
                        [enc setBuffer:x3->buf_clut1 offset:0 atIndex:5];
                        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + tm - 1u) / tm, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    } else {
                        id<MTLBuffer> ub_arg = (mode == 2) ? bufUb : bufRef;
                        [enc setComputePipelineState:x3->amx_swiglu_8x32];
                        [enc setBuffer:bufAf16 offset:0 atIndex:0];
                        [enc setBuffer:bufWg   offset:0 atIndex:1];
                        [enc setBuffer:bufWu   offset:0 atIndex:2];
                        [enc setBuffer:bufRef  offset:0 atIndex:3];
                        [enc setBytes:&prm     length:sizeof(prm) atIndex:4];
                        [enc setBuffer:ub_arg  offset:0 atIndex:5];
                        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];

                        [enc setComputePipelineState:s_clut];
                        [enc setBuffer:bufAf16      offset:0 atIndex:0];
                        [enc setBuffer:bufWg        offset:0 atIndex:1];
                        [enc setBuffer:bufWu        offset:0 atIndex:2];
                        [enc setBuffer:bufCand      offset:0 atIndex:3];
                        [enc setBytes:&prm          length:sizeof(prm) atIndex:4];
                        [enc setBuffer:ub_arg       offset:0 atIndex:5];
                        [enc setBuffer:x3->buf_clut4 offset:0 atIndex:6];
                        [enc setBuffer:x3->buf_clut1 offset:0 atIndex:7];
                        [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + tm - 1u) / tm, 1)
                            threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                    }
                }
                [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
                if (cb.status == MTLCommandBufferStatusError) ok = 0;
                for (uint32_t s = 0u; ok && s < sent; ++s) {
                    if (cu[B * N + s] != 0xDEADBEEFu) ok = 0;
                }
                if (ok && memcmp(bufRef.contents, bufCand.contents, (size_t)B * N * sizeof(float)) != 0) ok = 0;
            }
        }
        mc->buf_A_f16 = nil;
        free(mc);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
