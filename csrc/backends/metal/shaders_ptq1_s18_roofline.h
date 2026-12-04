/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XVIII-1 (ADR-0069): 2x-Occupancy Constant-LUT + Staged-sA Raw PTQ1_0
 * (1.75 bpw, ZERO .q2t) Apple Silicon Roofline Kernel Family
 * (`csrc/backends/metal/shaders_ptq1_s18_roofline.h`).
 *
 *   1. GEMM (4SG=128t, Staged-sA, stride-128 sW, ZERO per-TG LUT SRAM/barrier):
 *        - `8x64`  (18.0 KiB, B in [5..8]):   1.17x--1.40x faster than 8x32/BM8
 *        - `16x32` (12.0 KiB, 2x occ, B in [9..16]): 1.56x--1.64x faster than 8x32/BM4
 *        - `32x32` (16.0 KiB, 2x occ, B >= 17):      1.53x--1.73x faster than 8x32/64x64
 *   2. Fused Gate+Up+SwiGLU with optional UpBias (4SG=128t, Direct-A, 16.0 KiB = 2x occ!):
 *        - `16x32` (16.0 KiB, B in [9..16])
 *        - `32x32` (16.0 KiB, B >= 17)
 *   3. High-BW B=1 TG-LUT NR=4 half2 Microkernels (2.16x faster B=1 raw PTQ1_0!):
 *        - `gemv_b1_tglut_4sg_nr4`
 *        - `fused_swiglu_b1_tglut_4sg_nr4` (with optional UpBias for Looped T=3!)
 *        - `fused_multi_b1_tglut_4sg_nr4`
 *
 * Strictly FastCommodity-only (`fastMathEnabled = YES`), fail-closed forbidden
 * under `Audit0ULP` by `kont_dag_metal_ptq1_amx_allowed` / `kont_dag_metal_fast_b1_allowed`
 * and POO KDT `audit_0ulp_ok = 0` (`RooflineAmxDispatchAndTailSkipSafety.lean`).
 */

#ifndef KONTINUUM_SHADERS_PTQ1_S18_ROOFLINE_H
#define KONTINUUM_SHADERS_PTQ1_S18_ROOFLINE_H

#import <Foundation/Foundation.h>

static NSString *const kKontinuumMslPtq1S18RooflinePart = @R"(
#include <metal_stdlib>
using namespace metal;

struct Ptq1S18Params {
    uint  B;
    uint  N;
    uint  K;
    uint  nb;
    ulong sc_off_h;
};

struct Ptq1S18MultiParams {
    uint  B;
    uint  K;
    uint  nb;
    uint  n_outs;
    uint  n0;
    uint  n1;
    uint  n2;
    uint  n3;
    ulong sc0_h;
    ulong sc1_h;
    ulong sc2_h;
    ulong sc3_h;
};

inline void s18_ptq1_init_lut(uint tid, uint stride,
                              threadgroup half4* lut4, threadgroup half* lut1) {
    for (uint i = tid; i < 256u; i += stride) {
        half t0 = half(int(((i * 1u)  & 255u) * 3u >> 8u) - 1);
        half t1 = half(int(((i * 3u)  & 255u) * 3u >> 8u) - 1);
        half t2 = half(int(((i * 9u)  & 255u) * 3u >> 8u) - 1);
        half t3 = half(int(((i * 27u) & 255u) * 3u >> 8u) - 1);
        half t4 = half(int(((i * 81u) & 255u) * 3u >> 8u) - 1);
        lut4[i] = half4(t0, t1, t2, t3);
        lut1[i] = t4;
    }
}

inline void s18_unpack_4w_clut(device const uchar* bp, threadgroup half* dst, uint wt,
                               constant half4* lut4, constant half* lut1) {
    half d = *(device const half*)(bp + 26u);
    uint q = *(device const uint*)(bp + wt * 4u);
    uint b0 = q & 0xFFu, b1 = (q >> 8u) & 0xFFu, b2 = (q >> 16u) & 0xFFu, b3 = q >> 24u;
    half4 t0 = lut4[b0] * d, t1 = lut4[b1] * d, t2 = lut4[b2] * d, t3 = lut4[b3] * d;
    ((threadgroup half4*)(dst +  0u))[wt] = half4(t0.x, t1.x, t2.x, t3.x);
    ((threadgroup half4*)(dst + 16u))[wt] = half4(t0.y, t1.y, t2.y, t3.y);
    ((threadgroup half4*)(dst + 32u))[wt] = half4(t0.z, t1.z, t2.z, t3.z);
    ((threadgroup half4*)(dst + 48u))[wt] = half4(t0.w, t1.w, t2.w, t3.w);
    ((threadgroup half4*)(dst + 64u))[wt] = half4(lut1[b0], lut1[b1], lut1[b2], lut1[b3]) * d;
    ushort q2 = *(device const ushort*)(bp + 16u + wt * 2u);
    uint c0 = q2 & 0xFFu, c1 = q2 >> 8u;
    half4 u0 = lut4[c0] * d, u1 = lut4[c1] * d;
    ((threadgroup half2*)(dst +  80u))[wt] = half2(u0.x, u1.x);
    ((threadgroup half2*)(dst +  88u))[wt] = half2(u0.y, u1.y);
    ((threadgroup half2*)(dst +  96u))[wt] = half2(u0.z, u1.z);
    ((threadgroup half2*)(dst + 104u))[wt] = half2(u0.w, u1.w);
    ((threadgroup half2*)(dst + 112u))[wt] = half2(lut1[c0], lut1[c1]) * d;
    if (wt < 2u) {
        uint b = bp[24u + wt];
        half4 t = lut4[b] * d;
        dst[120u + wt] = t.x; dst[122u + wt] = t.y; dst[124u + wt] = t.z; dst[126u + wt] = t.w;
    }
}

/* 1A. Stage XVIII 8x64 CLUT + Staged-sA AMX GEMM (4SG=128t, 18.0 KiB, B in [5..8]). */
kernel void kont_msl_ptq1_amx_8x64_clut_s128(
    device const half*      Ah   [[buffer(0)]],
    device const uchar*     W    [[buffer(1)]],
    device float*           C    [[buffer(2)]],
    constant Ptq1S18Params& p    [[buffer(3)]],
    constant half4*         lut4 [[buffer(4)]],
    constant half*          lut1 [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 8u, n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;
    threadgroup half sA[8][128];
    threadgroup half sW[64][128];
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint wn0 = tid >> 2u, wt = tid & 3u;
    const uint ar = tid >> 4u, ac = (tid & 15u) * 8u;
    const bool valid_a = (b0 + ar < p.B);
    const bool valid_w0 = (n0 + wn0 < p.N);
    const bool valid_w1 = (n0 + wn0 + 32u < p.N);
    device const uchar* wr0 = W + ulong(min(n0 + wn0,       p.N - 1u)) * row_bytes;
    device const uchar* wr1 = W + ulong(min(n0 + wn0 + 32u, p.N - 1u)) * row_bytes;
    device const half* arow = Ah + ulong(min(b0 + ar, p.B - 1u)) * ulong(p.K);
    simdgroup_float8x8 acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint ib = 0u; ib < nb; ++ib) {
        const uint k0 = ib << 7u;
        *(threadgroup half4*)(&sA[ar][ac + 0u]) = valid_a ? *(device const half4*)(arow + k0 + ac + 0u) : half4(0.0h);
        *(threadgroup half4*)(&sA[ar][ac + 4u]) = valid_a ? *(device const half4*)(arow + k0 + ac + 4u) : half4(0.0h);
        if (valid_w0) s18_unpack_4w_clut(wr0 + ulong(ib) * 28ul, &sW[wn0][0], wt, lut4, lut1);
        else for (uint c = wt * 32u; c < (wt + 1u) * 32u; ++c) sW[wn0][c] = 0.0h;
        if (valid_w1) s18_unpack_4w_clut(wr1 + ulong(ib) * 28ul, &sW[wn0 + 32u][0], wt, lut4, lut1);
        else for (uint c = wt * 32u; c < (wt + 1u) * 32u; ++c) sW[wn0 + 32u][c] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1;
            simdgroup_load(ma,  &sA[0][kk], 128ul);
            simdgroup_load(mb0, &sW[sg * 16u + 0u][kk], 128ul, ulong2(0, 0), true);
            simdgroup_load(mb1, &sW[sg * 16u + 8u][kk], 128ul, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc0, ma, mb0, acc0);
            simdgroup_multiply_accumulate(acc1, ma, mb1, acc1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (b0 + 8u <= p.B && n0 + 64u <= p.N) {
        simdgroup_store(acc0, C + ulong(b0) * ulong(p.N) + ulong(n0 + sg * 16u + 0u), ulong(p.N));
        simdgroup_store(acc1, C + ulong(b0) * ulong(p.N) + ulong(n0 + sg * 16u + 8u), ulong(p.N));
    } else {
        threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
        simdgroup_store(acc0, sOut + sg * 16u + 0u, 64ul);
        simdgroup_store(acc1, sOut + sg * 16u + 8u, 64ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 8u * 64u; idx += 128u) {
            uint r = idx >> 6u, c = idx & 63u;
            if (b0 + r < p.B && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[idx];
        }
    }
}

/* 1B. Stage XVIII 16x32 CLUT + Staged-sA AMX GEMM (4SG=128t, 12.0 KiB = 2x occ!, B in [9..16]). */
kernel void kont_msl_ptq1_amx_16x32_clut_s128(
    device const half*      Ah   [[buffer(0)]],
    device const uchar*     W    [[buffer(1)]],
    device float*           C    [[buffer(2)]],
    constant Ptq1S18Params& p    [[buffer(3)]],
    constant half4*         lut4 [[buffer(4)]],
    constant half*          lut1 [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 16u, n0 = tgid.x * 32u;
    if (b0 >= p.B || n0 >= p.N) return;
    threadgroup half sA[16][128];
    threadgroup half sW[32][128];
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint sg_m = sg >> 1u, sg_n = sg & 1u;
    const uint wn = tid >> 2u, wt = tid & 3u;
    const uint ar = tid >> 3u, ac = (tid & 7u) * 16u;
    const bool valid_a = (b0 + ar < p.B);
    const bool valid_w = (n0 + wn < p.N);
    device const uchar* wr = W + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const half* arow = Ah + ulong(min(b0 + ar, p.B - 1u)) * ulong(p.K);
    simdgroup_float8x8 acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint ib = 0u; ib < nb; ++ib) {
        const uint k0 = ib << 7u;
        device const half4* ap = (device const half4*)(arow + k0 + ac);
        threadgroup half4* dp = (threadgroup half4*)(&sA[ar][ac]);
        if (valid_a) { dp[0] = ap[0]; dp[1] = ap[1]; dp[2] = ap[2]; dp[3] = ap[3]; }
        else { dp[0] = 0; dp[1] = 0; dp[2] = 0; dp[3] = 0; }
        if (valid_w) s18_unpack_4w_clut(wr + ulong(ib) * 28ul, &sW[wn][0], wt, lut4, lut1);
        else for (uint c = wt * 32u; c < (wt + 1u) * 32u; ++c) sW[wn][c] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1;
            simdgroup_load(ma,  &sA[sg_m * 8u][kk], 128ul);
            simdgroup_load(mb0, &sW[sg_n * 16u + 0u][kk], 128ul, ulong2(0, 0), true);
            simdgroup_load(mb1, &sW[sg_n * 16u + 8u][kk], 128ul, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc0, ma, mb0, acc0);
            simdgroup_multiply_accumulate(acc1, ma, mb1, acc1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (b0 + 16u <= p.B && n0 + 32u <= p.N) {
        simdgroup_store(acc0, C + ulong(b0 + sg_m * 8u) * ulong(p.N) + ulong(n0 + sg_n * 16u + 0u), ulong(p.N));
        simdgroup_store(acc1, C + ulong(b0 + sg_m * 8u) * ulong(p.N) + ulong(n0 + sg_n * 16u + 8u), ulong(p.N));
    } else {
        threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
        simdgroup_store(acc0, sOut + (sg_m * 8u) * 32u + (sg_n * 16u + 0u), 32ul);
        simdgroup_store(acc1, sOut + (sg_m * 8u) * 32u + (sg_n * 16u + 8u), 32ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 16u * 32u; idx += 128u) {
            uint r = idx >> 5u, c = idx & 31u;
            if (b0 + r < p.B && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[idx];
        }
    }
}

/* 1C. Stage XVIII 32x32 CLUT + Staged-sA AMX GEMM (4SG=128t, 16.0 KiB = 2x occ!, B >= 17). */
kernel void kont_msl_ptq1_amx_32x32_clut_s128(
    device const half*      Ah   [[buffer(0)]],
    device const uchar*     W    [[buffer(1)]],
    device float*           C    [[buffer(2)]],
    constant Ptq1S18Params& p    [[buffer(3)]],
    constant half4*         lut4 [[buffer(4)]],
    constant half*          lut1 [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 32u, n0 = tgid.x * 32u;
    if (b0 >= p.B || n0 >= p.N) return;
    threadgroup half sA[32][128];
    threadgroup half sW[32][128];
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint sg_m = sg >> 1u, sg_n = sg & 1u;
    const uint wn = tid >> 2u, wt = tid & 3u;
    const uint ar = tid >> 2u, ac = (tid & 3u) * 32u;
    const bool valid_a = (b0 + ar < p.B);
    const bool valid_w = (n0 + wn < p.N);
    device const uchar* wr = W + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const half* arow = Ah + ulong(min(b0 + ar, p.B - 1u)) * ulong(p.K);
    simdgroup_float8x8 acc[2][2];
    #pragma unroll
    for (uint i = 0u; i < 2u; ++i)
        #pragma unroll
        for (uint j = 0u; j < 2u; ++j) acc[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint ib = 0u; ib < nb; ++ib) {
        const uint k0 = ib << 7u;
        device const half4* ap = (device const half4*)(arow + k0 + ac);
        threadgroup half4* dp = (threadgroup half4*)(&sA[ar][ac]);
        if (valid_a) {
            #pragma unroll
            for (uint q = 0u; q < 8u; ++q) dp[q] = ap[q];
        } else {
            #pragma unroll
            for (uint q = 0u; q < 8u; ++q) dp[q] = 0;
        }
        if (valid_w) s18_unpack_4w_clut(wr + ulong(ib) * 28ul, &sW[wn][0], wt, lut4, lut1);
        else for (uint c = wt * 32u; c < (wt + 1u) * 32u; ++c) sW[wn][c] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 ma0, ma1, mb0, mb1;
            simdgroup_load(ma0, &sA[sg_m * 16u + 0u][kk], 128ul);
            simdgroup_load(ma1, &sA[sg_m * 16u + 8u][kk], 128ul);
            simdgroup_load(mb0, &sW[sg_n * 16u + 0u][kk], 128ul, ulong2(0, 0), true);
            simdgroup_load(mb1, &sW[sg_n * 16u + 8u][kk], 128ul, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc[0][0], ma0, mb0, acc[0][0]);
            simdgroup_multiply_accumulate(acc[0][1], ma0, mb1, acc[0][1]);
            simdgroup_multiply_accumulate(acc[1][0], ma1, mb0, acc[1][0]);
            simdgroup_multiply_accumulate(acc[1][1], ma1, mb1, acc[1][1]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (b0 + 32u <= p.B && n0 + 32u <= p.N) {
        simdgroup_store(acc[0][0], C + ulong(b0 + sg_m * 16u + 0u) * ulong(p.N) + ulong(n0 + sg_n * 16u + 0u), ulong(p.N));
        simdgroup_store(acc[0][1], C + ulong(b0 + sg_m * 16u + 0u) * ulong(p.N) + ulong(n0 + sg_n * 16u + 8u), ulong(p.N));
        simdgroup_store(acc[1][0], C + ulong(b0 + sg_m * 16u + 8u) * ulong(p.N) + ulong(n0 + sg_n * 16u + 0u), ulong(p.N));
        simdgroup_store(acc[1][1], C + ulong(b0 + sg_m * 16u + 8u) * ulong(p.N) + ulong(n0 + sg_n * 16u + 8u), ulong(p.N));
    } else {
        threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
        simdgroup_store(acc[0][0], sOut + (sg_m * 16u + 0u) * 32u + (sg_n * 16u + 0u), 32ul);
        simdgroup_store(acc[0][1], sOut + (sg_m * 16u + 0u) * 32u + (sg_n * 16u + 8u), 32ul);
        simdgroup_store(acc[1][0], sOut + (sg_m * 16u + 8u) * 32u + (sg_n * 16u + 0u), 32ul);
        simdgroup_store(acc[1][1], sOut + (sg_m * 16u + 8u) * 32u + (sg_n * 16u + 8u), 32ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 32u * 32u; idx += 128u) {
            uint r = idx >> 5u, c = idx & 31u;
            if (b0 + r < p.B && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[idx];
        }
    }
}

/* 2. Stage XVIII Direct-A CLUT 16x32 & 32x32 Fused Gate+Up+SwiGLU (4SG=128t, 16.0 KiB = 2x occ!, optional UpBias). */
template <uint BM>
inline void s18_amx_swiglu_clut_body(
    device const half* Ah, device const uchar* Wg, device const uchar* Wu,
    device float* C, constant Ptq1S18Params& p, device const float* UpBias,
    constant half4* lut4, constant half* lut1,
    threadgroup half* sBg, threadgroup half* sBu,
    threadgroup float* outG, threadgroup float* outU,
    uint3 tgid, uint tid, uint sgid)
{
    const uint b0 = tgid.y * BM, n0 = tgid.x * 32u;
    if (b0 >= p.B || n0 >= p.N) return;
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint lr = tid >> 2u, wt = tid & 3u, gr = n0 + lr;
    const bool valid_r = (gr < p.N);
    device const uchar* wgr = Wg + ulong(min(gr, p.N - 1u)) * row_bytes;
    device const uchar* wur = Wu + ulong(min(gr, p.N - 1u)) * row_bytes;
    const uint sg_m = (sgid >> 1u) * (BM / 2u);
    const uint sg_n = (sgid & 1u) * 16u;
    constexpr uint TM = BM / 16u;
    simdgroup_float8x8 ag[TM][2], au[TM][2];
    #pragma unroll
    for (uint i = 0u; i < TM; ++i)
        #pragma unroll
        for (uint j = 0u; j < 2u; ++j) {
            ag[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
            au[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        }
    for (uint ib = 0u; ib < nb; ++ib) {
        if (valid_r) {
            s18_unpack_4w_clut(wgr + ulong(ib) * 28ul, sBg + lr * 128u, wt, lut4, lut1);
            s18_unpack_4w_clut(wur + ulong(ib) * 28ul, sBu + lr * 128u, wt, lut4, lut1);
        } else {
            for (uint c = wt * 32u; c < (wt + 1u) * 32u; ++c) { sBg[lr * 128u + c] = 0.0h; sBu[lr * 128u + c] = 0.0h; }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        const uint k0 = ib << 7u;
        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 ma[TM], mbg0, mbg1, mbu0, mbu1;
            #pragma unroll
            for (uint i = 0u; i < TM; ++i)
                simdgroup_load(ma[i], Ah + ulong(b0 + sg_m + i * 8u) * ulong(p.K) + ulong(k0 + kk), ulong(p.K));
            simdgroup_load(mbg0, sBg + (sg_n + 0u) * 128u + kk, 128ul, ulong2(0, 0), true);
            simdgroup_load(mbg1, sBg + (sg_n + 8u) * 128u + kk, 128ul, ulong2(0, 0), true);
            simdgroup_load(mbu0, sBu + (sg_n + 0u) * 128u + kk, 128ul, ulong2(0, 0), true);
            simdgroup_load(mbu1, sBu + (sg_n + 8u) * 128u + kk, 128ul, ulong2(0, 0), true);
            #pragma unroll
            for (uint i = 0u; i < TM; ++i) {
                simdgroup_multiply_accumulate(ag[i][0], ma[i], mbg0, ag[i][0]);
                simdgroup_multiply_accumulate(ag[i][1], ma[i], mbg1, ag[i][1]);
                simdgroup_multiply_accumulate(au[i][0], ma[i], mbu0, au[i][0]);
                simdgroup_multiply_accumulate(au[i][1], ma[i], mbu1, au[i][1]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    #pragma unroll
    for (uint i = 0u; i < TM; ++i) {
        simdgroup_store(ag[i][0], outG + (sg_m + i * 8u) * 32u + (sg_n + 0u), 32ul);
        simdgroup_store(ag[i][1], outG + (sg_m + i * 8u) * 32u + (sg_n + 8u), 32ul);
        simdgroup_store(au[i][0], outU + (sg_m + i * 8u) * 32u + (sg_n + 0u), 32ul);
        simdgroup_store(au[i][1], outU + (sg_m + i * 8u) * 32u + (sg_n + 8u), 32ul);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    const bool has_ub = (p.sc_off_h != 0ul);
    for (uint idx = tid; idx < BM * 32u; idx += 128u) {
        uint r = idx >> 5u, c = idx & 31u;
        if (b0 + r < p.B && n0 + c < p.N) {
            ulong co = ulong(b0 + r) * ulong(p.N) + ulong(n0 + c);
            float gv = outG[idx], uv = outU[idx];
            if (has_ub) uv = uv + UpBias[co];
            C[co] = (gv / (1.0f + exp(-gv))) * uv;
        }
    }
}

kernel void kont_msl_ptq1_amx_swiglu_16x32_clut_s128(
    device const half* Ah [[buffer(0)]], device const uchar* Wg [[buffer(1)]],
    device const uchar* Wu [[buffer(2)]], device float* C [[buffer(3)]],
    constant Ptq1S18Params& p [[buffer(4)]], device const float* UpBias [[buffer(5)]],
    constant half4* lut4 [[buffer(6)]], constant half* lut1 [[buffer(7)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], uint sgid [[simdgroup_index_in_threadgroup]]) {
    threadgroup union { struct { half g[32 * 128]; half u[32 * 128]; } b; struct { float g[16 * 32]; float u[16 * 32]; } out; } sm;
    s18_amx_swiglu_clut_body<16u>(Ah, Wg, Wu, C, p, UpBias, lut4, lut1, sm.b.g, sm.b.u, sm.out.g, sm.out.u, tgid, tid, sgid);
}

kernel void kont_msl_ptq1_amx_swiglu_32x32_clut_s128(
    device const half* Ah [[buffer(0)]], device const uchar* Wg [[buffer(1)]],
    device const uchar* Wu [[buffer(2)]], device float* C [[buffer(3)]],
    constant Ptq1S18Params& p [[buffer(4)]], device const float* UpBias [[buffer(5)]],
    constant half4* lut4 [[buffer(6)]], constant half* lut1 [[buffer(7)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], uint sgid [[simdgroup_index_in_threadgroup]]) {
    threadgroup union { struct { half g[32 * 128]; half u[32 * 128]; } b; struct { float g[32 * 32]; float u[32 * 32]; } out; } sm;
    s18_amx_swiglu_clut_body<32u>(Ah, Wg, Wu, C, p, UpBias, lut4, lut1, sm.b.g, sm.b.u, sm.out.g, sm.out.u, tgid, tid, sgid);
}

/* 3. Stage XVIII B=1 High-BW Raw PTQ1_0 TG-LUT NR=4 half2 Microkernels (2.16x faster B=1!). */
inline void s18_load_yb_h2(device const half* yb, uint it,
                           thread half4& y0a, thread half4& y1a, thread half4& y2a, thread half4& yrem) {
    device const half2* yb2 = (device const half2*)yb;
    half2 v0 = yb2[it], v1 = yb2[it + 8u], v2 = yb2[it + 16u], v3 = yb2[it + 24u], v4 = yb2[it + 32u];
    y0a  = half4(v0.x, v1.x, v2.x, v3.x);
    y1a  = half4(v0.y, v1.y, v2.y, v3.y);
    y2a  = half4(yb[80u + it], yb[88u + it], yb[96u + it], yb[104u + it]);
    yrem = half4(v4.x, v4.y, yb[112u + it], yb[120u + it]);
}

inline float s18_b1_dot_blk(device const uchar* bp, uint it, uint trit_k,
                            threadgroup const half4* lut4, threadgroup const half* lut1,
                            half4 y0a, half4 y1a, half4 y2a, half4 yrem) {
    ushort q = *(device const ushort*)(bp + 2u * it);
    uint b0 = q & 0xFFu, b1 = q >> 8u, b2 = bp[16u + it], b3 = bp[24u + (it & 1u)];
    float d = float(*(device const half*)(bp + 26u));
    half4 a = lut4[b0] * y0a;
    a = fma(lut4[b1], y1a, a);
    a = fma(lut4[b2], y2a, a);
    a = fma(half4(lut1[b0], lut1[b1], lut1[b2], lut4[b3][trit_k]), yrem, a);
    return d * float((a.x + a.y) + (a.z + a.w));
}

kernel void kont_msl_ptq1_gemv_b1_tglut_4sg_nr4(
    device const half* Ah [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Ptq1S18Params& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    s18_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint rb = tgid.x * 16u + sgid * 4u;
    const uint nb = p.nb; const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint ib = ix; ib < nb; ib += 4u) {
        half4 y0a, y1a, y2a, yrem;
        s18_load_yb_h2(Ah + ulong(ib) * 128ul, it, y0a, y1a, y2a, yrem);
        ulong boff = ulong(ib) * 28ul;
        #pragma unroll
        for (uint r = 0u; r < 4u; ++r) {
            if (rb + r < p.N) acc[r] += s18_b1_dot_blk(W + ulong(rb + r) * row_bytes + boff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
        }
    }
    #pragma unroll
    for (uint r = 0u; r < 4u; ++r) {
        float t = simd_sum(acc[r]);
        if (lane == 0u && rb + r < p.N) C[rb + r] = t;
    }
}

kernel void kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr4(
    device const half* Ah [[buffer(0)]], device const uchar* Wg [[buffer(1)]],
    device const uchar* Wu [[buffer(2)]], device float* C [[buffer(3)]],
    constant Ptq1S18Params& p [[buffer(4)]], device const float* UpBias [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    s18_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint rb = tgid.x * 16u + sgid * 4u;
    const uint nb = p.nb; const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    float ag[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float au[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint ib = ix; ib < nb; ib += 4u) {
        half4 y0a, y1a, y2a, yrem;
        s18_load_yb_h2(Ah + ulong(ib) * 128ul, it, y0a, y1a, y2a, yrem);
        ulong boff = ulong(ib) * 28ul;
        #pragma unroll
        for (uint r = 0u; r < 4u; ++r) {
            if (rb + r < p.N) {
                ulong roff = ulong(rb + r) * row_bytes + boff;
                ag[r] += s18_b1_dot_blk(Wg + roff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
                au[r] += s18_b1_dot_blk(Wu + roff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
            }
        }
    }
    const bool has_ub = (p.sc_off_h != 0ul);
    #pragma unroll
    for (uint r = 0u; r < 4u; ++r) {
        float tg = simd_sum(ag[r]), tu = simd_sum(au[r]);
        if (lane == 0u && rb + r < p.N) {
            if (has_ub) tu = tu + UpBias[rb + r];
            C[rb + r] = (tg / (1.0f + exp(-tg))) * tu;
        }
    }
}

kernel void kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr4(
    device const half* Ah [[buffer(0)]],
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]],
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]],
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]],
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]],
    constant Ptq1S18MultiParams& p [[buffer(9)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    s18_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint off = tgid.x * 16u + sgid * 4u;
    uint out_idx = 0u, out_n = p.n0;
    device const uchar* W = W0; device float* C = C0;
    if (off >= p.n0) {
        off -= p.n0; out_idx = 1u; out_n = p.n1; W = W1; C = C1;
        if (off >= p.n1 && p.n_outs > 2u) {
            off -= p.n1; out_idx = 2u; out_n = p.n2; W = W2; C = C2;
            if (off >= p.n2 && p.n_outs > 3u) {
                off -= p.n2; out_idx = 3u; out_n = p.n3; W = W3; C = C3;
            }
        }
    }
    if (out_idx >= p.n_outs || off >= out_n) return;
    const uint nb = p.nb; const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint ib = ix; ib < nb; ib += 4u) {
        half4 y0a, y1a, y2a, yrem;
        s18_load_yb_h2(Ah + ulong(ib) * 128ul, it, y0a, y1a, y2a, yrem);
        ulong boff = ulong(ib) * 28ul;
        #pragma unroll
        for (uint r = 0u; r < 4u; ++r) {
            if (off + r < out_n) acc[r] += s18_b1_dot_blk(W + ulong(off + r) * row_bytes + boff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
        }
    }
    #pragma unroll
    for (uint r = 0u; r < 4u; ++r) {
        float t = simd_sum(acc[r]);
        if (lane == 0u && off + r < out_n) C[off + r] = t;
    }
}
)";

#endif /* KONTINUUM_SHADERS_PTQ1_S18_ROOFLINE_H */
