/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Coalesced BM=8 Split-SoA Q2T Fused SwiGLU Microkernels
 * (`csrc/backends/metal/shaders_q2t_bm8.h`):
 *   Single-pass weight-read BM=8 fused Gate+Up+SwiGLU microkernels for 27B
 *   64-layer MLP (`N=17408, K=5120`, 2.89 GiB across 64 layers — the dominant
 *   matrix family in `Ternary-Bonsai-2.5-27B` / `Qwen3.5-27B`), amortizing each
 *   activation load across BOTH `Wg` and `Wu` (`NR=1`, zero Apple8 register
 *   spill!) and preserving literal `memcmp == 0` parity with `B=1` in both:
 *     1. `FastCommodity` (`fastMathEnabled = YES`, gated by
 *        `kont_dag_metal_fast_b1_allowed`, `B in [5..8]`):
 *        - `kont_msl_q2t_fused_swiglu_bm8_tglut_4sg_nr1`
 *     2. `Audit0ULP` (`fastMathEnabled = NO`, physically separate MTLLibrary,
 *        `B >= 5`):
 *        - `kont_msl_q2t_fused_swiglu_0ulp_b8`
 */

#ifndef KONTINUUM_SHADERS_Q2T_BM8_H
#define KONTINUUM_SHADERS_Q2T_BM8_H

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Metal/Metal.h>
#include <dispatch/dispatch.h>

static NSString *const kKontinuumMslQ2tBm8FastSrc = @R"(
#include <metal_stdlib>
using namespace metal;

struct Q2tBm8Params {
    uint  B;
    uint  N;
    uint  K;
    uint  nb;
    ulong sc_off_h;
};

inline half4 bm8_q2t_u8_to_h4(uint b) {
    ushort4 u = ushort4(b & 3u, (b >> 2u) & 3u, (b >> 4u) & 3u, (b >> 6u) & 3u);
    return as_type<half4>(u | ushort4(0x6400u)) - half4(1025.0h);
}

/* FastCommodity BM=8 NR=1 Q2T Fused Gate+Up+SwiGLU TG-LUT (4SG = 128t, 4 rows/TG, BM=8).
 * Literal B=1 == B=5..8 memcmp == 0 parity with B=1 TG-LUT; 1x gate+up weight read! */
kernel void kont_msl_q2t_fused_swiglu_bm8_tglut_4sg_nr1(
    device const half4*     Ah [[buffer(0)]],
    device const uint*      Wg [[buffer(1)]],
    device const uint*      Wu [[buffer(2)]],
    device float*           C  [[buffer(3)]],
    constant Q2tBm8Params&  p  [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut[256];
    for (uint i = tid; i < 256u; i += 128u) lut[i] = bm8_q2t_u8_to_h4(i);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint b0 = tgid.y * 8u;
    const uint r0 = tgid.x * 4u + sgid;
    if (b0 >= p.B || r0 >= p.N) return;
    const uint nb  = p.nb;
    const uint n_w = nb * 8u;
    const uint K4  = p.K >> 2u;
    const uint bn  = min(8u, p.B - b0);
    device const uint* wg = Wg + ulong(r0) * ulong(n_w);
    device const uint* wu = Wu + ulong(r0) * ulong(n_w);
    device const half* sg = ((device const half*)Wg) + p.sc_off_h + ulong(r0) * ulong(nb);
    device const half* su = ((device const half*)Wu) + p.sc_off_h + ulong(r0) * ulong(nb);

    float ag[8] = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f };
    float au[8] = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        uchar4 wbg = as_type<uchar4>(wg[wi]);
        uchar4 wbu = as_type<uchar4>(wu[wi]);
        float scg = float(sg[blk]), scu = float(su[blk]);
        half4 g0 = lut[wbg.x], g1 = lut[wbg.y], g2 = lut[wbg.z], g3 = lut[wbg.w];
        half4 u0 = lut[wbu.x], u1 = lut[wbu.y], u2 = lut[wbu.z], u3 = lut[wbu.w];
        ulong koff = ulong(wi) * 4ul;
        #pragma unroll
        for (uint b = 0u; b < 8u; ++b) {
            if (b < bn) {
                device const half4* ap = Ah + ulong(b0 + b) * ulong(K4) + koff;
                half4 x0 = ap[0], x1 = ap[1], x2 = ap[2], x3 = ap[3];
                half4 dg = g0 * x0; dg = fma(g1, x1, dg); dg = fma(g2, x2, dg); dg = fma(g3, x3, dg);
                half4 du = u0 * x0; du = fma(u1, x1, du); du = fma(u2, x2, du); du = fma(u3, x3, du);
                float4 fdg = float4(dg), fdu = float4(du);
                ag[b] += scg * ((fdg.x + fdg.y) + (fdg.z + fdg.w));
                au[b] += scu * ((fdu.x + fdu.y) + (fdu.z + fdu.w));
            }
        }
    }
    #pragma unroll
    for (uint b = 0u; b < 8u; ++b) {
        float tg = simd_sum(ag[b]);
        float tu = simd_sum(au[b]);
        if (lane == 0u && b < bn) {
            float silu = tg / (1.0f + exp(-tg));
            C[ulong(b0 + b) * ulong(p.N) + ulong(r0)] = silu * tu;
        }
    }
}
)";

static NSString *const kKontinuumMslQ2tBm8AuditSrc = @R"(
#include <metal_stdlib>
using namespace metal;

struct Q2tBm8Params {
    uint  B;
    uint  N;
    uint  K;
    uint  nb;
    ulong sc_off_h;
};

inline float4 bm8_q2t_u8_to_f4(uint b) {
    ushort4 u = ushort4(b & 3u, (b >> 2u) & 3u, (b >> 4u) & 3u, (b >> 6u) & 3u);
    return float4(as_type<half4>(u | ushort4(0x6400u)) - half4(1025.0h));
}

/* Strict Audit0ULP BM=8 NR=1 Q2T Fused Gate+Up+SwiGLU (4SG = 128t, 4 rows/TG, BM=8).
 * Compiled with fastMathEnabled = NO; literal memcmp == 0 with B=1 Audit0ULP! */
kernel void kont_msl_q2t_fused_swiglu_0ulp_b8(
    device const float4*    A  [[buffer(0)]],
    device const uint*      Wg [[buffer(1)]],
    device const uint*      Wu [[buffer(2)]],
    device float*           C  [[buffer(3)]],
    constant Q2tBm8Params&  p  [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    const uint row    = tgid.x * 4u + sgid;
    const uint m_base = tgid.y * 8u;
    if (row >= p.N || m_base >= p.B) return;
    const uint nb   = p.nb;
    const uint n_w  = nb * 8u;
    const uint k_f4 = p.K >> 2u;
    const uint bn   = min(8u, p.B - m_base);
    device const uint* wg = Wg + ulong(row) * ulong(n_w);
    device const uint* wu = Wu + ulong(row) * ulong(n_w);
    device const half* sg = ((device const half*)Wg) + p.sc_off_h + ulong(row) * ulong(nb);
    device const half* su = ((device const half*)Wu) + p.sc_off_h + ulong(row) * ulong(nb);

    float ag[8] = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f };
    float au[8] = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        uint wgv = wg[wi], wuv = wu[wi];
        float dsg = float(sg[blk]), dsu = float(su[blk]);
        float4 g0 = bm8_q2t_u8_to_f4(wgv),        g1 = bm8_q2t_u8_to_f4(wgv >> 8u),
               g2 = bm8_q2t_u8_to_f4(wgv >> 16u), g3 = bm8_q2t_u8_to_f4(wgv >> 24u);
        float4 u0 = bm8_q2t_u8_to_f4(wuv),        u1 = bm8_q2t_u8_to_f4(wuv >> 8u),
               u2 = bm8_q2t_u8_to_f4(wuv >> 16u), u3 = bm8_q2t_u8_to_f4(wuv >> 24u);
        ulong koff = ulong(wi) * 4ul;
        #pragma unroll
        for (uint bm = 0u; bm < 8u; ++bm) {
            if (bm < bn) {
                device const float4* am = A + ulong(m_base + bm) * ulong(k_f4) + koff;
                float4 x0 = am[0], x1 = am[1], x2 = am[2], x3 = am[3];
                float4 dg = g0 * x0; dg = fma(g1, x1, dg); dg = fma(g2, x2, dg); dg = fma(g3, x3, dg);
                float4 du = u0 * x0; du = fma(u1, x1, du); du = fma(u2, x2, du); du = fma(u3, x3, du);
                ag[bm] += dsg * ((dg.x + dg.y) + (dg.z + dg.w));
                au[bm] += dsu * ((du.x + du.y) + (du.z + du.w));
            }
        }
    }
    #pragma unroll
    for (uint bm = 0u; bm < 8u; ++bm) {
        float vg = simd_sum(ag[bm]);
        float vu = simd_sum(au[bm]);
        if (lane == 0u && bm < bn) {
            C[ulong(m_base + bm) * ulong(p.N) + ulong(row)] = (vg / (1.0f + exp(-vg))) * vu;
        }
    }
}
)";

typedef struct {
    id<MTLComputePipelineState> pso_swiglu_bm8_fast;
    id<MTLComputePipelineState> pso_swiglu_0ulp_b8;
    int                         ready;
} kont_q2t_bm8_psos_t;

static const kont_q2t_bm8_psos_t *kont_metal_q2t_bm8_psos(id<MTLDevice> dev) {
    static kont_q2t_bm8_psos_t s_bm8;
    static dispatch_once_t s_once;
    dispatch_once(&s_once, ^{
        if (!dev) return;
        NSError *err = nil;
        MTLCompileOptions *fastOpts = [[MTLCompileOptions alloc] init];
        MTLCompileOptions *auditOpts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        fastOpts.fastMathEnabled = YES;
        auditOpts.fastMathEnabled = NO;
#pragma clang diagnostic pop
        id<MTLLibrary> fastLib = [dev newLibraryWithSource:kKontinuumMslQ2tBm8FastSrc options:fastOpts error:&err];
        if (fastLib) {
            id<MTLFunction> f = [fastLib newFunctionWithName:@"kont_msl_q2t_fused_swiglu_bm8_tglut_4sg_nr1"];
            if (f) s_bm8.pso_swiglu_bm8_fast = [dev newComputePipelineStateWithFunction:f error:&err];
        }
        id<MTLLibrary> auditLib = [dev newLibraryWithSource:kKontinuumMslQ2tBm8AuditSrc options:auditOpts error:&err];
        if (auditLib) {
            id<MTLFunction> f = [auditLib newFunctionWithName:@"kont_msl_q2t_fused_swiglu_0ulp_b8"];
            if (f) s_bm8.pso_swiglu_0ulp_b8 = [dev newComputePipelineStateWithFunction:f error:&err];
        }
        s_bm8.ready = (s_bm8.pso_swiglu_bm8_fast && s_bm8.pso_swiglu_0ulp_b8) ? 1 : 0;
    });
    return s_bm8.ready ? &s_bm8 : NULL;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */

#endif /* KONTINUUM_SHADERS_Q2T_BM8_H */
