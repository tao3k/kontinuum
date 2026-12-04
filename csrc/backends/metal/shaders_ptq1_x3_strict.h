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
    float4 w0 = float4(p0), w1 = float4(p1), w2 = float4(p2), w3 = float4(p3);
    float s0 = w0.x * y0a.x, s1 = w0.y * y0a.y, s2 = w0.z * y0a.z, s3 = w0.w * y0a.w;
    s0 = fma(w1.x, y1a.x, s0); s1 = fma(w1.y, y1a.y, s1); s2 = fma(w1.z, y1a.z, s2); s3 = fma(w1.w, y1a.w, s3);
    s0 = fma(w2.x, y2a.x, s0); s1 = fma(w2.y, y2a.y, s1); s2 = fma(w2.z, y2a.z, s2); s3 = fma(w2.w, y2a.w, s3);
    s0 = fma(w3.x, yrem.x, s0); s1 = fma(w3.y, yrem.y, s1); s2 = fma(w3.z, yrem.z, s2); s3 = fma(w3.w, yrem.w, s3);
    return d * ((s0 + s1) + (s2 + s3));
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

/* 0-ULP NR=2 (8 rows/TG, 2x L1 A reuse, 2.5 KiB LUT only, zero barriers in K-loop) */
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
        half4 p0, p1, p2, p3, q0 = half4(0.0h), q1 = half4(0.0h), q2 = half4(0.0h), q3 = half4(0.0h);
        float d0, d1 = 0.0f;
        x3_strict_decode_blk(W0 + boff, it, trit_k, lut4, lut1, p0, p1, p2, p3, d0);
        if (has1) x3_strict_decode_blk(W1 + boff, it, trit_k, lut4, lut1, q0, q1, q2, q3, d1);

        #pragma unroll
        for (uint b = 0u; b < BM; ++b) {
            if (b < bn) {
                float4 y0a, y1a, y2a, yrem;
                x3_strict_load_yb(A + ulong(b0 + b) * ulong(K) + aoff, it, y0a, y1a, y2a, yrem);
                a0[b] = a0[b] + x3_strict_dot16(p0, p1, p2, p3, d0, y0a, y1a, y2a, yrem);
                if (has1) a1[b] = a1[b] + x3_strict_dot16(q0, q1, q2, q3, d1, y0a, y1a, y2a, yrem);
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

/* BM=4 NR=4 (16 rows/TG, 4 rows/SG): halves A L1/L2 cache reads -> 1.24x-1.51x faster at B=4 & B=8! */
inline void x3_strict_gemm_bm4_nr4_core(
    device const float* A, device const uchar* W, device float* C,
    uint b0, uint r0, uint B, uint N, uint K, uint nb,
    threadgroup const half4* lut4, threadgroup const half* lut1, uint lane)
{
    if (b0 >= B || r0 >= N) return;
    const uint bn = min(4u, B - b0);
    const bool has1 = (r0 + 1u < N), has2 = (r0 + 2u < N), has3 = (r0 + 3u < N);
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    device const uchar* W0 = W + ulong(r0) * row_bytes;
    device const uchar* W1 = has1 ? (W0 + row_bytes) : W0;
    device const uchar* W2 = has2 ? (W1 + row_bytes) : W0;
    device const uchar* W3 = has3 ? (W2 + row_bytes) : W0;

    float a0[4] = {0.0f, 0.0f, 0.0f, 0.0f}, a1[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    float a2[4] = {0.0f, 0.0f, 0.0f, 0.0f}, a3[4] = {0.0f, 0.0f, 0.0f, 0.0f};

    for (uint ib = ix; ib < nb; ib += 4u) {
        ulong boff = ulong(ib) * 28ul, aoff = ulong(ib) * 128ul;
        half4 p0, p1, p2, p3, q0, q1, q2, q3, u0, u1, u2, u3, v0, v1, v2, v3;
        float d0, d1, d2, d3;
        x3_strict_decode_blk(W0 + boff, it, trit_k, lut4, lut1, p0, p1, p2, p3, d0);
        x3_strict_decode_blk(W1 + boff, it, trit_k, lut4, lut1, q0, q1, q2, q3, d1);
        x3_strict_decode_blk(W2 + boff, it, trit_k, lut4, lut1, u0, u1, u2, u3, d2);
        x3_strict_decode_blk(W3 + boff, it, trit_k, lut4, lut1, v0, v1, v2, v3, d3);

        #pragma unroll
        for (uint b = 0u; b < 4u; ++b) {
            if (b < bn) {
                float4 y0a, y1a, y2a, yrem;
                x3_strict_load_yb(A + ulong(b0 + b) * ulong(K) + aoff, it, y0a, y1a, y2a, yrem);
                a0[b] = a0[b] + x3_strict_dot16(p0, p1, p2, p3, d0, y0a, y1a, y2a, yrem);
                if (has1) a1[b] = a1[b] + x3_strict_dot16(q0, q1, q2, q3, d1, y0a, y1a, y2a, yrem);
                if (has2) a2[b] = a2[b] + x3_strict_dot16(u0, u1, u2, u3, d2, y0a, y1a, y2a, yrem);
                if (has3) a3[b] = a3[b] + x3_strict_dot16(v0, v1, v2, v3, d3, y0a, y1a, y2a, yrem);
            }
        }
    }
    #pragma unroll
    for (uint b = 0u; b < 4u; ++b) {
        float t0 = x3_strict_simd_sum_0ulp(a0[b]), t1 = x3_strict_simd_sum_0ulp(a1[b]);
        float t2 = x3_strict_simd_sum_0ulp(a2[b]), t3 = x3_strict_simd_sum_0ulp(a3[b]);
        if (lane == 0u && b < bn) {
            ulong co = ulong(b0 + b) * ulong(N) + ulong(r0);
            C[co] = t0;
            if (has1) C[co + 1ul] = t1;
            if (has2) C[co + 2ul] = t2;
            if (has3) C[co + 3ul] = t3;
        }
    }
}

template <uint BM>
inline void x3_strict_swiglu_core(
    device const float* A, device const uchar* Wg, device const uchar* Wu, device float* C,
    constant Ptq1StrictParams& p, device const float* UpBias,
    threadgroup half4* lut4, threadgroup half* lut1,
    uint3 tgid, uint tid, uint sgid, uint lane)
{
    x3_strict_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint b0 = tgid.y * BM, r0 = tgid.x * 4u + sgid;
    if (b0 >= p.B || r0 >= p.N) return;
    const uint nb = p.nb, bn = min(BM, p.B - b0);
    const bool has_ub = (p.sc_off_h != 0ul);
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
        if (lane == 0u && b < bn) {
            ulong co = ulong(b0 + b) * ulong(p.N) + ulong(r0);
            if (has_ub) tu = tu + UpBias[co];
            C[co] = (tg / (1.0f + exp(-tg))) * tu;
        }
    }
}

/* BM=4 NR=2 SwiGLU (8 rows/TG, 2 rows/SG): 4 weight matrices share 1 A load -> 1.22x-1.28x faster! */
inline void x3_strict_swiglu_bm4_nr2_core(
    device const float* A, device const uchar* Wg, device const uchar* Wu, device float* C,
    constant Ptq1StrictParams& p, device const float* UpBias,
    threadgroup half4* lut4, threadgroup half* lut1,
    uint3 tgid, uint tid, uint sgid, uint lane)
{
    x3_strict_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint b0 = tgid.y * 4u, r0 = tgid.x * 8u + sgid * 2u;
    if (b0 >= p.B || r0 >= p.N) return;
    const uint nb = p.nb, bn = min(4u, p.B - b0);
    const bool has1 = (r0 + 1u < p.N);
    const bool has_ub = (p.sc_off_h != 0ul);
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    device const uchar* wg0 = Wg + ulong(r0) * row_bytes, *wu0 = Wu + ulong(r0) * row_bytes;
    device const uchar* wg1 = has1 ? (wg0 + row_bytes) : wg0, *wu1 = has1 ? (wu0 + row_bytes) : wu0;

    float ag0[4] = {0.0f, 0.0f, 0.0f, 0.0f}, au0[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    float ag1[4] = {0.0f, 0.0f, 0.0f, 0.0f}, au1[4] = {0.0f, 0.0f, 0.0f, 0.0f};

    for (uint ib = ix; ib < nb; ib += 4u) {
        ulong boff = ulong(ib) * 28ul, aoff = ulong(ib) * 128ul;
        half4 g00, g01, g02, g03, u00, u01, u02, u03; float dg0, du0;
        half4 g10, g11, g12, g13, u10, u11, u12, u13; float dg1, du1;
        x3_strict_decode_blk(wg0 + boff, it, trit_k, lut4, lut1, g00, g01, g02, g03, dg0);
        x3_strict_decode_blk(wu0 + boff, it, trit_k, lut4, lut1, u00, u01, u02, u03, du0);
        x3_strict_decode_blk(wg1 + boff, it, trit_k, lut4, lut1, g10, g11, g12, g13, dg1);
        x3_strict_decode_blk(wu1 + boff, it, trit_k, lut4, lut1, u10, u11, u12, u13, du1);

        #pragma unroll
        for (uint b = 0u; b < 4u; ++b) {
            if (b < bn) {
                float4 y0a, y1a, y2a, yrem;
                x3_strict_load_yb(A + ulong(b0 + b) * ulong(p.K) + aoff, it, y0a, y1a, y2a, yrem);
                ag0[b] = ag0[b] + x3_strict_dot16(g00, g01, g02, g03, dg0, y0a, y1a, y2a, yrem);
                au0[b] = au0[b] + x3_strict_dot16(u00, u01, u02, u03, du0, y0a, y1a, y2a, yrem);
                if (has1) {
                    ag1[b] = ag1[b] + x3_strict_dot16(g10, g11, g12, g13, dg1, y0a, y1a, y2a, yrem);
                    au1[b] = au1[b] + x3_strict_dot16(u10, u11, u12, u13, du1, y0a, y1a, y2a, yrem);
                }
            }
        }
    }
    #pragma unroll
    for (uint b = 0u; b < 4u; ++b) {
        float tg0 = x3_strict_simd_sum_0ulp(ag0[b]), tu0 = x3_strict_simd_sum_0ulp(au0[b]);
        float tg1 = x3_strict_simd_sum_0ulp(ag1[b]), tu1 = x3_strict_simd_sum_0ulp(au1[b]);
        if (lane == 0u && b < bn) {
            ulong co = ulong(b0 + b) * ulong(p.N) + ulong(r0);
            if (has_ub) tu0 = tu0 + UpBias[co];
            C[co] = (tg0 / (1.0f + exp(-tg0))) * tu0;
            if (has1) {
                if (has_ub) tu1 = tu1 + UpBias[co + 1ul];
                C[co + 1ul] = (tg1 / (1.0f + exp(-tg1))) * tu1;
            }
        }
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

inline void x3_strict_multi_bm4_nr4_core(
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
    x3_strict_gemm_bm4_nr4_core(A, W, C, tgid.y * 4u, (tgid.x - t0) * 16u + sgid * 4u,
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

kernel void kont_msl_ptq1_strict_gemm_bm4_tglut(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Ptq1StrictParams& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_strict_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    x3_strict_gemm_bm4_nr4_core(A, W, C, tgid.y * 4u, tgid.x * 16u + sgid * 4u,
                                p.B, p.N, p.K, p.nb, lut4, lut1, lane);
}

#define KONT_STRICT_PTQ1_SWIGLU_KERNEL(NM, BM) \
kernel void NM( \
    device const float* A [[buffer(0)]], device const uchar* Wg [[buffer(1)]], \
    device const uchar* Wu [[buffer(2)]], device float* C [[buffer(3)]], \
    constant Ptq1StrictParams& p [[buffer(4)]], device const float* UpBias [[buffer(5)]], \
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]], \
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) { \
    threadgroup half4 lut4[256]; threadgroup half lut1[256]; \
    x3_strict_swiglu_core<BM>(A, Wg, Wu, C, p, UpBias, lut4, lut1, tgid, tid, sgid, lane); \
}

kernel void kont_msl_ptq1_strict_swiglu_bm4_tglut(
    device const float* A [[buffer(0)]], device const uchar* Wg [[buffer(1)]],
    device const uchar* Wu [[buffer(2)]], device float* C [[buffer(3)]],
    constant Ptq1StrictParams& p [[buffer(4)]], device const float* UpBias [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_strict_swiglu_bm4_nr2_core(A, Wg, Wu, C, p, UpBias, lut4, lut1, tgid, tid, sgid, lane);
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

kernel void kont_msl_ptq1_strict_multi_bm4_tglut(
    device const float* A [[buffer(0)]],
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]],
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]],
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]],
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]],
    constant Ptq1StrictMultiParams& p [[buffer(9)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_strict_multi_bm4_nr4_core(A, W0, W1, W2, W3, C0, C1, C2, C3, p, lut4, lut1, tgid, tid, sgid, lane);
}

KONT_STRICT_PTQ1_GEMM_KERNEL(kont_msl_ptq1_strict_gemm_bm8_tglut, 8u)
KONT_STRICT_PTQ1_SWIGLU_KERNEL(kont_msl_ptq1_strict_swiglu_b1_tglut, 1u)
KONT_STRICT_PTQ1_SWIGLU_KERNEL(kont_msl_ptq1_strict_swiglu_bm8_tglut, 8u)
KONT_STRICT_PTQ1_MULTI_KERNEL(kont_msl_ptq1_strict_multi_b1_tglut, 1u)
KONT_STRICT_PTQ1_MULTI_KERNEL(kont_msl_ptq1_strict_multi_bm8_tglut, 8u)

/* Stage XVII-2: Zero-spill 8SG=256t cooperative TG-A BM=8 NR=2 strict 0-ULP GEMM
 * (maxTG=768, 18.5 KiB SRAM, 1 weight sweep per 8 rows, literal memcmp==0 vs B=1;
 *  +17% on 27B lm_head B=8, +6-9% on Up/Gate/Down B=8/16 on Apple M2 Pro). */
kernel void kont_msl_ptq1_strict_gemm_tga_8sg_bm8_nr2(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Ptq1StrictParams& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    threadgroup float4 Atg[1024]; /* 4 blocks (ix) * 8 rows * 4 slots * 8 lanes = 16 KiB */
    x3_strict_init_lut(tid, 256u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    const uint b0 = tgid.y * 8u, r0 = tgid.x * 16u + sgid * 2u;
    const uint bn = (b0 < p.B) ? min(8u, p.B - b0) : 0u;
    const bool active = (b0 < p.B && r0 < p.N);
    const bool has1 = (r0 + 1u < p.N);
    const ulong rb = ulong(p.nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, tk = it >> 1u;
    float a0[8] = {0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f};
    float a1[8] = {0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f};
    for (uint ib_base = 0u; ib_base < p.nb; ib_base += 4u) {
        uint ib = ib_base + ix;
        if (ib < p.nb && sgid < bn) {
            float4 y0, y1, y2, y3;
            x3_strict_load_yb(A + ulong(b0 + sgid) * ulong(p.K) + ulong(ib) * 128ul, it, y0, y1, y2, y3);
            uint tb = (ix * 8u + sgid) * 32u + it;
            Atg[tb] = y0; Atg[tb + 8u] = y1; Atg[tb + 16u] = y2; Atg[tb + 24u] = y3;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (active && ib < p.nb) {
            ulong bo = ulong(ib) * 28ul;
            half4 p0, p1, p2, p3, q0, q1, q2, q3; float d0, d1;
            x3_strict_decode_blk(W + ulong(r0) * rb + bo, it, tk, lut4, lut1, p0, p1, p2, p3, d0);
            x3_strict_decode_blk(W + ulong(has1 ? (r0 + 1u) : r0) * rb + bo, it, tk, lut4, lut1, q0, q1, q2, q3, d1);
            #pragma unroll
            for (uint b = 0u; b < 8u; ++b) {
                if (b < bn) {
                    uint tb = (ix * 8u + b) * 32u + it;
                    float4 y0 = Atg[tb], y1 = Atg[tb + 8u], y2 = Atg[tb + 16u], y3 = Atg[tb + 24u];
                    a0[b] = a0[b] + x3_strict_dot16(p0, p1, p2, p3, d0, y0, y1, y2, y3);
                    if (has1) a1[b] = a1[b] + x3_strict_dot16(q0, q1, q2, q3, d1, y0, y1, y2, y3);
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (!active) return;
    #pragma unroll
    for (uint b = 0u; b < 8u; ++b) {
        float t0 = x3_strict_simd_sum_0ulp(a0[b]), t1 = x3_strict_simd_sum_0ulp(a1[b]);
        if (lane == 0u && b < bn) {
            ulong co = ulong(b0 + b) * ulong(p.N) + ulong(r0);
            C[co] = t0;
            if (has1) C[co + 1ul] = t1;
        }
    }
}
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
    id<MTLComputePipelineState> gemv_b1, gemm_bm4, gemm_bm8, gemm_tga_8sg_bm8;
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
            psos.gemm_tga_8sg_bm8 = kont_metal_compile_pso(dev, slib, @"kont_msl_ptq1_strict_gemm_tga_8sg_bm8_nr2");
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
    /* Stage XVII-2 silicon-calibrated M2 Pro routing (literal memcmp==0 across all variants):
     * - B>=8 aligned to 8 (or B>=12): 8SG=256t cooperative TG-A BM=8 NR=2 (1 weight sweep/8 rows, +6-17%).
     * - B in [2..7] and [9..11]: 4SG=128t BM=4 NR=4 (16 rows/TG, zero barriers in K-loop). */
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
#endif /* __OBJC__ && KONT_METAL_INTERNAL_H */

#endif /* KONTINUUM_SHADERS_PTQ1_X3_STRICT_H */
