/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XIII-A: Strict Audit0ULP (`fastMathEnabled = NO`, IEEE-754 FP32) Raw PTQ1_0
 * (1.75 bpw, 28 B/128-wt, ZERO `.q2t` sidecar) High-Throughput Apple Silicon Metal Kernels
 * (`shaders_ptq1_x3_strict.h`):
 *   - 2.5 KiB TG SRAM (`half4 lut4[256] + half lut1[256]`, exact `{-1, 0, +1}`, zero rounding
 *     error, 1.78x faster TG bandwidth than `float4`), ZERO `floor()` calls, ZERO register spill,
 *     deterministic `simd_shuffle_xor` reduction tree.
 *   - B=1 uses NR=4 sequential decode (16 rows/TG, loads A once for 4 weight rows -> 83--105 GB/s
 *     on 27B geometries, up to 2.60x faster than legacy `floor()`); BM=4/8 use NR=2 (8 rows/TG ->
 *     118--132 GB/s effective) with IDENTICAL per-block FP32 FMA order -> literal `memcmp == 0`
 *     across B=1 == B=2..2048 AND unfused vs Fused SwiGLU vs Fused Multi-Proj!
 */

#ifndef KONTINUUM_SHADERS_PTQ1_X3_STRICT_H
#define KONTINUUM_SHADERS_PTQ1_X3_STRICT_H

#import <Foundation/Foundation.h>

static NSString *const kKontinuumMslPtq1X3StrictPart = @R"(
#include <metal_stdlib>
using namespace metal;

struct Ptq1StrictParams {
    uint  B;
    uint  N;
    uint  K;
    uint  nb;
    ulong sc_off_h;
};

struct Ptq1StrictMultiParams {
    uint  B;
    uint  K;
    uint  nb;
    uint  n_projs;
    uint  N[4];
    uint  tile_end[4];
};

inline void x3_strict_init_lut(uint tid, uint stride,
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

inline float x3_strict_simd_sum_0ulp(float v) {
    v = v + simd_shuffle_xor(v, 16u);
    v = v + simd_shuffle_xor(v,  8u);
    v = v + simd_shuffle_xor(v,  4u);
    v = v + simd_shuffle_xor(v,  2u);
    v = v + simd_shuffle_xor(v,  1u);
    return v;
}

inline void x3_strict_load_yb(device const float* yb, uint it,
                              thread float4& y0a, thread float4& y1a,
                              thread float4& y2a, thread float4& yrem) {
    device const float2* yb2 = (device const float2*)yb;
    float2 v0 = yb2[it], v1 = yb2[it + 8u], v2 = yb2[it + 16u], v3 = yb2[it + 24u], v4 = yb2[it + 32u];
    y0a  = float4(v0.x, v1.x, v2.x, v3.x);
    y1a  = float4(v0.y, v1.y, v2.y, v3.y);
    y2a  = float4(yb[80u + it], yb[88u + it], yb[96u + it], yb[104u + it]);
    yrem = float4(v4.x, v4.y, yb[112u + it], yb[120u + it]);
}

inline void x3_strict_decode_blk(device const uchar* bp, uint it, uint trit_k,
                                 threadgroup const half4* lut4, threadgroup const half* lut1,
                                 thread half4& p0, thread half4& p1,
                                 thread half4& p2, thread half4& p3, thread float& d) {
    ushort q0 = *(device const ushort*)(bp + 2u * it);
    uint b0 = q0 & 0xFFu, b1 = q0 >> 8u, b2 = bp[16u + it], b3 = bp[24u + (it & 1u)];
    d  = float(*(device const half*)(bp + 26u));
    p0 = lut4[b0]; p1 = lut4[b1]; p2 = lut4[b2];
    p3 = half4(lut1[b0], lut1[b1], lut1[b2], lut4[b3][trit_k]);
}

inline float x3_strict_dot16(half4 p0, half4 p1, half4 p2, half4 p3, float d,
                             float4 y0a, float4 y1a, float4 y2a, float4 yrem) {
    float4 acc = float4(p0) * y0a;
    acc = fma(float4(p1), y1a, acc);
    acc = fma(float4(p2), y2a, acc);
    acc = fma(float4(p3), yrem, acc);
    return d * ((acc.x + acc.y) + (acc.z + acc.w));
}

inline void x3_strict_gemv_b1_core(
    device const float* A, device const uchar* W, device float* C,
    uint r0, uint N, uint nb,
    threadgroup const half4* lut4, threadgroup const half* lut1, uint lane)
{
    if (r0 >= N) return;
    const ulong rb = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    device const uchar* W0 = W + ulong(r0) * rb;
    device const uchar* W1 = W + ulong(min(r0 + 1u, N - 1u)) * rb;
    device const uchar* W2 = W + ulong(min(r0 + 2u, N - 1u)) * rb;
    device const uchar* W3 = W + ulong(min(r0 + 3u, N - 1u)) * rb;
    float a0 = 0.0f, a1 = 0.0f, a2 = 0.0f, a3 = 0.0f;

    for (uint ib = ix; ib < nb; ib += 4u) {
        ulong bo = ulong(ib) * 28ul;
        float4 y0a, y1a, y2a, yrem;
        x3_strict_load_yb(A + ulong(ib) * 128ul, it, y0a, y1a, y2a, yrem);
        half4 p0, p1, p2, p3; float d;
        x3_strict_decode_blk(W0 + bo, it, trit_k, lut4, lut1, p0, p1, p2, p3, d);
        a0 = a0 + x3_strict_dot16(p0, p1, p2, p3, d, y0a, y1a, y2a, yrem);
        x3_strict_decode_blk(W1 + bo, it, trit_k, lut4, lut1, p0, p1, p2, p3, d);
        a1 = a1 + x3_strict_dot16(p0, p1, p2, p3, d, y0a, y1a, y2a, yrem);
        x3_strict_decode_blk(W2 + bo, it, trit_k, lut4, lut1, p0, p1, p2, p3, d);
        a2 = a2 + x3_strict_dot16(p0, p1, p2, p3, d, y0a, y1a, y2a, yrem);
        x3_strict_decode_blk(W3 + bo, it, trit_k, lut4, lut1, p0, p1, p2, p3, d);
        a3 = a3 + x3_strict_dot16(p0, p1, p2, p3, d, y0a, y1a, y2a, yrem);
    }
    float t0 = x3_strict_simd_sum_0ulp(a0), t1 = x3_strict_simd_sum_0ulp(a1);
    float t2 = x3_strict_simd_sum_0ulp(a2), t3 = x3_strict_simd_sum_0ulp(a3);
    if (lane == 0u) {
        C[r0] = t0;
        if (r0 + 1u < N) C[r0 + 1u] = t1;
        if (r0 + 2u < N) C[r0 + 2u] = t2;
        if (r0 + 3u < N) C[r0 + 3u] = t3;
    }
}

template <uint BM>
inline void x3_strict_gemm_core(
    device const float* A, device const uchar* W, device float* C,
    uint b0, uint r0, uint B, uint N, uint K, uint nb,
    threadgroup const half4* lut4, threadgroup const half* lut1, uint lane)
{
    if (b0 >= B || r0 >= N) return;
    const uint bn = min(BM, B - b0);
    const bool has1 = (r0 + 1u < N);
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    device const uchar* W0 = W + ulong(r0) * row_bytes;
    device const uchar* W1 = has1 ? (W0 + row_bytes) : W0;

    float a0[BM], a1[BM];
    #pragma unroll
    for (uint b = 0u; b < BM; ++b) { a0[b] = 0.0f; a1[b] = 0.0f; }

    for (uint ib = ix; ib < nb; ib += 4u) {
        ulong boff = ulong(ib) * 28ul, aoff = ulong(ib) * 128ul;
        half4 p0, p1, p2, p3, q0, q1, q2, q3; float d0, d1;
        x3_strict_decode_blk(W0 + boff, it, trit_k, lut4, lut1, p0, p1, p2, p3, d0);
        x3_strict_decode_blk(W1 + boff, it, trit_k, lut4, lut1, q0, q1, q2, q3, d1);

        #pragma unroll
        for (uint b = 0u; b < BM; ++b) {
            if (b < bn) {
                float4 y0a, y1a, y2a, yrem;
                x3_strict_load_yb(A + ulong(b0 + b) * ulong(K) + aoff, it, y0a, y1a, y2a, yrem);
                a0[b] = a0[b] + x3_strict_dot16(p0, p1, p2, p3, d0, y0a, y1a, y2a, yrem);
                a1[b] = a1[b] + x3_strict_dot16(q0, q1, q2, q3, d1, y0a, y1a, y2a, yrem);
            }
        }
    }
    #pragma unroll
    for (uint b = 0u; b < BM; ++b) {
        float t0 = x3_strict_simd_sum_0ulp(a0[b]), t1 = x3_strict_simd_sum_0ulp(a1[b]);
        if (lane == 0u && b < bn) {
            C[ulong(b0 + b) * ulong(N) + ulong(r0)] = t0;
            if (has1) C[ulong(b0 + b) * ulong(N) + ulong(r0 + 1u)] = t1;
        }
    }
}

kernel void kont_msl_ptq1_strict_swiglu_b1_tglut(
    device const float* A [[buffer(0)]], device const uchar* Wg [[buffer(1)]],
    device const uchar* Wu [[buffer(2)]], device float* C [[buffer(3)]],
    constant Ptq1StrictParams& p [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_strict_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint r0 = tgid.x * 8u + sgid * 2u;
    if (r0 >= p.N) return;
    const bool has1 = (r0 + 1u < p.N);
    const ulong rb = ulong(p.nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    device const uchar* wg0 = Wg + ulong(r0) * rb;
    device const uchar* wu0 = Wu + ulong(r0) * rb;
    device const uchar* wg1 = has1 ? (wg0 + rb) : wg0;
    device const uchar* wu1 = has1 ? (wu0 + rb) : wu0;
    float ag0 = 0.0f, au0 = 0.0f, ag1 = 0.0f, au1 = 0.0f;
    for (uint ib = ix; ib < p.nb; ib += 4u) {
        ulong bo = ulong(ib) * 28ul;
        float4 y0a, y1a, y2a, yrem;
        x3_strict_load_yb(A + ulong(ib) * 128ul, it, y0a, y1a, y2a, yrem);
        half4 p0, p1, p2, p3; float d;
        x3_strict_decode_blk(wg0 + bo, it, trit_k, lut4, lut1, p0, p1, p2, p3, d);
        ag0 = ag0 + x3_strict_dot16(p0, p1, p2, p3, d, y0a, y1a, y2a, yrem);
        x3_strict_decode_blk(wu0 + bo, it, trit_k, lut4, lut1, p0, p1, p2, p3, d);
        au0 = au0 + x3_strict_dot16(p0, p1, p2, p3, d, y0a, y1a, y2a, yrem);
        x3_strict_decode_blk(wg1 + bo, it, trit_k, lut4, lut1, p0, p1, p2, p3, d);
        ag1 = ag1 + x3_strict_dot16(p0, p1, p2, p3, d, y0a, y1a, y2a, yrem);
        x3_strict_decode_blk(wu1 + bo, it, trit_k, lut4, lut1, p0, p1, p2, p3, d);
        au1 = au1 + x3_strict_dot16(p0, p1, p2, p3, d, y0a, y1a, y2a, yrem);
    }
    float tg0 = x3_strict_simd_sum_0ulp(ag0), tu0 = x3_strict_simd_sum_0ulp(au0);
    float tg1 = x3_strict_simd_sum_0ulp(ag1), tu1 = x3_strict_simd_sum_0ulp(au1);
    if (lane == 0u) {
        C[r0] = (tg0 / (1.0f + exp(-tg0))) * tu0;
        if (has1) C[r0 + 1u] = (tg1 / (1.0f + exp(-tg1))) * tu1;
    }
}

template <uint BM>
inline void x3_strict_swiglu_core(
    device const float* A, device const uchar* Wg, device const uchar* Wu, device float* C,
    constant Ptq1StrictParams& p, threadgroup half4* lut4, threadgroup half* lut1,
    uint3 tgid, uint tid, uint sgid, uint lane)
{
    x3_strict_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint b0 = tgid.y * BM, r0 = tgid.x * 4u + sgid;
    if (b0 >= p.B || r0 >= p.N) return;
    const uint nb = p.nb, bn = min(BM, p.B - b0);
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    device const uchar* wg = Wg + ulong(r0) * row_bytes;
    device const uchar* wu = Wu + ulong(r0) * row_bytes;

    float ag[BM], au[BM];
    #pragma unroll
    for (uint b = 0u; b < BM; ++b) { ag[b] = 0.0f; au[b] = 0.0f; }

    for (uint ib = ix; ib < nb; ib += 4u) {
        ulong boff = ulong(ib) * 28ul, aoff = ulong(ib) * 128ul;
        half4 g0, g1, g2, g3, u0, u1, u2, u3; float dg, du;
        x3_strict_decode_blk(wg + boff, it, trit_k, lut4, lut1, g0, g1, g2, g3, dg);
        x3_strict_decode_blk(wu + boff, it, trit_k, lut4, lut1, u0, u1, u2, u3, du);

        #pragma unroll
        for (uint b = 0u; b < BM; ++b) {
            if (b < bn) {
                float4 y0a, y1a, y2a, yrem;
                x3_strict_load_yb(A + ulong(b0 + b) * ulong(p.K) + aoff, it, y0a, y1a, y2a, yrem);
                ag[b] = ag[b] + x3_strict_dot16(g0, g1, g2, g3, dg, y0a, y1a, y2a, yrem);
                au[b] = au[b] + x3_strict_dot16(u0, u1, u2, u3, du, y0a, y1a, y2a, yrem);
            }
        }
    }
    #pragma unroll
    for (uint b = 0u; b < BM; ++b) {
        float tg = x3_strict_simd_sum_0ulp(ag[b]), tu = x3_strict_simd_sum_0ulp(au[b]);
        if (lane == 0u && b < bn) C[ulong(b0 + b) * ulong(p.N) + ulong(r0)] = (tg / (1.0f + exp(-tg))) * tu;
    }
}

kernel void kont_msl_ptq1_strict_gemv_b1_tglut(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Ptq1StrictParams& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_strict_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    x3_strict_gemv_b1_core(A, W, C, tgid.x * 16u + sgid * 4u, p.N, p.nb, lut4, lut1, lane);
}

kernel void kont_msl_ptq1_strict_multi_b1_tglut(
    device const float* A [[buffer(0)]],
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]],
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]],
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]],
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]],
    constant Ptq1StrictMultiParams& p [[buffer(9)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_strict_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint pi = 0u, t0 = 0u;
    if (tgid.x < p.tile_end[0])      { pi = 0u; t0 = 0u; }
    else if (tgid.x < p.tile_end[1]) { pi = 1u; t0 = p.tile_end[0]; }
    else if (tgid.x < p.tile_end[2]) { pi = 2u; t0 = p.tile_end[1]; }
    else                             { pi = 3u; t0 = p.tile_end[2]; }
    if (pi >= p.n_projs) return;
    device const uchar* W = (pi == 0u) ? W0 : ((pi == 1u) ? W1 : ((pi == 2u) ? W2 : W3));
    device float*       C = (pi == 0u) ? C0 : ((pi == 1u) ? C1 : ((pi == 2u) ? C2 : C3));
    x3_strict_gemv_b1_core(A, W, C, (tgid.x - t0) * 16u + sgid * 4u, p.N[pi], p.nb, lut4, lut1, lane);
}

template <uint BM>
inline void x3_strict_multi_core(
    device const float* A,
    device const uchar* W0, device const uchar* W1, device const uchar* W2, device const uchar* W3,
    device float* C0, device float* C1, device float* C2, device float* C3,
    constant Ptq1StrictMultiParams& p, threadgroup half4* lut4, threadgroup half* lut1,
    uint3 tgid, uint tid, uint sgid, uint lane)
{
    x3_strict_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint pi = 0u, t0 = 0u;
    if (tgid.x < p.tile_end[0])      { pi = 0u; t0 = 0u; }
    else if (tgid.x < p.tile_end[1]) { pi = 1u; t0 = p.tile_end[0]; }
    else if (tgid.x < p.tile_end[2]) { pi = 2u; t0 = p.tile_end[1]; }
    else                             { pi = 3u; t0 = p.tile_end[2]; }
    if (pi >= p.n_projs) return;
    device const uchar* W = (pi == 0u) ? W0 : ((pi == 1u) ? W1 : ((pi == 2u) ? W2 : W3));
    device float*       C = (pi == 0u) ? C0 : ((pi == 1u) ? C1 : ((pi == 2u) ? C2 : C3));
    x3_strict_gemm_core<BM>(A, W, C, tgid.y * BM, (tgid.x - t0) * 8u + sgid * 2u,
                            p.B, p.N[pi], p.K, p.nb, lut4, lut1, lane);
}

#define KONT_STRICT_PTQ1_GEMM_KERNEL(NM, BM) \
kernel void NM( \
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]], \
    device float* C [[buffer(2)]], constant Ptq1StrictParams& p [[buffer(3)]], \
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup half4 lut4[256]; threadgroup half lut1[256]; \
    x3_strict_init_lut(tid, 128u, lut4, lut1); \
    threadgroup_barrier(mem_flags::mem_threadgroup); \
    x3_strict_gemm_core<BM>(A, W, C, tgid.y * BM, tgid.x * 8u + sgid * 2u, \
                            p.B, p.N, p.K, p.nb, lut4, lut1, lane); \
}

#define KONT_STRICT_PTQ1_SWIGLU_KERNEL(NM, BM) \
kernel void NM( \
    device const float* A [[buffer(0)]], device const uchar* Wg [[buffer(1)]], \
    device const uchar* Wu [[buffer(2)]], device float* C [[buffer(3)]], \
    constant Ptq1StrictParams& p [[buffer(4)]], \
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup half4 lut4[256]; threadgroup half lut1[256]; \
    x3_strict_swiglu_core<BM>(A, Wg, Wu, C, p, lut4, lut1, tgid, tid, sgid, lane); \
}

#define KONT_STRICT_PTQ1_MULTI_KERNEL(NM, BM) \
kernel void NM( \
    device const float* A [[buffer(0)]], \
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]], \
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]], \
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]], \
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]], \
    constant Ptq1StrictMultiParams& p [[buffer(9)]], \
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup half4 lut4[256]; threadgroup half lut1[256]; \
    x3_strict_multi_core<BM>(A, W0, W1, W2, W3, C0, C1, C2, C3, p, lut4, lut1, tgid, tid, sgid, lane); \
}

KONT_STRICT_PTQ1_GEMM_KERNEL(kont_msl_ptq1_strict_gemm_bm4_tglut, 4u)
KONT_STRICT_PTQ1_GEMM_KERNEL(kont_msl_ptq1_strict_gemm_bm8_tglut, 8u)
KONT_STRICT_PTQ1_SWIGLU_KERNEL(kont_msl_ptq1_strict_swiglu_bm4_tglut, 4u)
KONT_STRICT_PTQ1_SWIGLU_KERNEL(kont_msl_ptq1_strict_swiglu_bm8_tglut, 8u)
KONT_STRICT_PTQ1_MULTI_KERNEL(kont_msl_ptq1_strict_multi_bm4_tglut, 4u)
KONT_STRICT_PTQ1_MULTI_KERNEL(kont_msl_ptq1_strict_multi_bm8_tglut, 8u)
)";

#if defined(__OBJC__) && defined(KONT_METAL_INTERNAL_H)
#include <dispatch/dispatch.h>

typedef struct { uint32_t B, N, K, nb; uint64_t sc_off_h; } kont_ptq1_strict_params_t;
typedef struct {
    uint32_t B, K, nb, n_projs;
    uint32_t N[4];
    uint32_t tile_end[4];
} kont_ptq1_strict_multi_params_t;

typedef struct {
    id<MTLComputePipelineState> gemv_b1, gemm_bm4, gemm_bm8;
    id<MTLComputePipelineState> swiglu_b1, swiglu_bm4, swiglu_bm8;
    id<MTLComputePipelineState> multi_b1, multi_bm4, multi_bm8;
} kont_ptq1_strict_psos_t;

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
            psos.gemv_b1    = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_gemv_b1_tglut");
            psos.gemm_bm4   = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_gemm_bm4_tglut");
            psos.gemm_bm8   = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_gemm_bm8_tglut");
            psos.swiglu_b1  = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_swiglu_b1_tglut");
            psos.swiglu_bm4 = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_swiglu_bm4_tglut");
            psos.swiglu_bm8 = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_swiglu_bm8_tglut");
            psos.multi_b1   = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_multi_b1_tglut");
            psos.multi_bm4  = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_multi_bm4_tglut");
            psos.multi_bm8  = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_multi_bm8_tglut");
        }
    });
    return &psos;
}

int kont_metal_ptq1_x3_encode_strict_gemm_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                              id<MTLBuffer> bufA, id<MTLBuffer> rawW, uint64_t w_off,
                                              id<MTLBuffer> bufC, uint32_t B, uint32_t N, uint32_t K) {
    if (!rt || !enc || !bufA || !rawW || !bufC || B == 0u || N == 0u || K == 0u || (K & 127u) != 0u) return 0;
    if (B > 1u && rt->pso_ptq1_gemm_staged_0ulp) {
        const uint32_t sbm = rt->staged_ptq1_gemm_bm ? rt->staged_ptq1_gemm_bm : 8u;
        const uint32_t sp_dsl[4] = { B, N, K, K >> 7u };
        [enc setComputePipelineState:rt->pso_ptq1_gemm_staged_0ulp];
        [enc setBuffer:bufA offset:0                 atIndex:0];
        [enc setBuffer:rawW offset:(NSUInteger)w_off atIndex:1];
        [enc setBuffer:bufC offset:0                 atIndex:2];
        [enc setBytes:sp_dsl length:sizeof(sp_dsl)   atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((N + 7u) / 8u, (B + sbm - 1u) / sbm, 1)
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
    const int is_bm4 = (!is_b1) && (sel == (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_0ULP_B4);
    id<MTLComputePipelineState> pso = is_b1 ? sp->gemv_b1 : (is_bm4 ? sp->gemm_bm4 : sp->gemm_bm8);
    if (!pso) return 0;
    const uint32_t bm = is_b1 ? 1u : (is_bm4 ? 4u : 8u);
    const uint32_t rn = is_b1 ? 16u : 8u;
    kont_ptq1_strict_params_t p = { B, N, K, K >> 7u, 0ULL };
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0                 atIndex:0];
    [enc setBuffer:rawW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC offset:0                 atIndex:2];
    [enc setBytes:&p    length:sizeof(p)         atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake((N + rn - 1u) / rn, (B + bm - 1u) / bm, 1)
        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    return 1;
}

int kont_metal_ptq1_x3_encode_strict_swiglu_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                                id<MTLBuffer> bufA,
                                                id<MTLBuffer> rg, uint64_t wg_off,
                                                id<MTLBuffer> ru, uint64_t wu_off,
                                                id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H) {
    if (!rt || !enc || !bufA || !rg || !ru || !bufC || B == 0u || F == 0u || H == 0u || (H & 127u) != 0u) return 0;
    if (B > 1u && rt->pso_ptq1_swiglu_staged_0ulp) {
        const uint32_t sbm = rt->staged_ptq1_swiglu_bm ? rt->staged_ptq1_swiglu_bm : 8u;
        const uint32_t sp_dsl[4] = { B, F, H, H >> 7u };
        [enc setComputePipelineState:rt->pso_ptq1_swiglu_staged_0ulp];
        [enc setBuffer:bufA offset:0                  atIndex:0];
        [enc setBuffer:rg   offset:(NSUInteger)wg_off atIndex:1];
        [enc setBuffer:ru   offset:(NSUInteger)wu_off atIndex:2];
        [enc setBuffer:bufC offset:0                  atIndex:3];
        [enc setBytes:sp_dsl length:sizeof(sp_dsl)    atIndex:4];
        [enc dispatchThreadgroups:MTLSizeMake((F + 3u) / 4u, (B + sbm - 1u) / sbm, 1)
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
    const int is_b1  = (B == 1u) || (sel == (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_0ULP_B1);
    const int is_bm4 = (!is_b1) && (sel == (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_0ULP_B4);
    id<MTLComputePipelineState> pso = is_b1 ? sp->swiglu_b1 : (is_bm4 ? sp->swiglu_bm4 : sp->swiglu_bm8);
    if (!pso) return 0;
    const uint32_t bm = is_b1 ? 1u : (is_bm4 ? 4u : 8u);
    const uint32_t rn = is_b1 ? 8u : 4u;
    kont_ptq1_strict_params_t p = { B, F, H, H >> 7u, 0ULL };
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0                  atIndex:0];
    [enc setBuffer:rg   offset:(NSUInteger)wg_off atIndex:1];
    [enc setBuffer:ru   offset:(NSUInteger)wu_off atIndex:2];
    [enc setBuffer:bufC offset:0                  atIndex:3];
    [enc setBytes:&p    length:sizeof(p)          atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake((F + rn - 1u) / rn, (B + bm - 1u) / bm, 1)
        threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    return 1;
}

int kont_metal_ptq1_x3_encode_strict_multi_raw(kont_metal_runtime_t *rt, id<MTLComputeCommandEncoder> enc,
                                               id<MTLBuffer> bufA, uint32_t n_projs,
                                               id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                               id<MTLBuffer> const *bufCs, const uint32_t *Ns,
                                               uint32_t B, uint32_t K) {
    if (!rt || !enc || !bufA || !bufWs || !bufCs || !Ns ||
        n_projs < 2u || n_projs > 4u || B == 0u || K == 0u || (K & 127u) != 0u) return 0;
    const kont_ptq1_strict_psos_t *sp = kont_get_ptq1_strict_psos(rt->device);
    const uint32_t def_slot = (B == 1u) ? (uint32_t)KONT_KSLOT_M_PTQ1_MULTI_0ULP_B1
                            : ((B <= 4u) ? (uint32_t)KONT_KSLOT_M_PTQ1_MULTI_0ULP_B4
                                         : (uint32_t)KONT_KSLOT_M_PTQ1_MULTI_0ULP_B8);
    const uint32_t sel = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_FUSED_MULTI, (uint16_t)KONT_KDTYPE_PTQ1,
        (uint8_t)KONT_KREGIME_AUDIT, B, Ns[0], 1u, def_slot);
    const int is_b1  = (B == 1u) || (sel == (uint32_t)KONT_KSLOT_M_PTQ1_MULTI_0ULP_B1);
    const int is_bm4 = (!is_b1) && (sel == (uint32_t)KONT_KSLOT_M_PTQ1_MULTI_0ULP_B4);
    id<MTLComputePipelineState> pso = is_b1 ? sp->multi_b1 : (is_bm4 ? sp->multi_bm4 : sp->multi_bm8);
    if (!pso) return 0;
    const uint32_t bm = is_b1 ? 1u : (is_bm4 ? 4u : 8u);
    const uint32_t rn = is_b1 ? 16u : 8u;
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
#endif /* __OBJC__ && KONT_METAL_INTERNAL_H */

#endif /* KONTINUUM_SHADERS_PTQ1_X3_STRICT_H */
