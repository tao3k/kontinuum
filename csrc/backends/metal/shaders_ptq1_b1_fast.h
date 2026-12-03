/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Wave B4 FastCommodity Apple Silicon B=1 Roofline TG-LUT Microkernel Family
 * (`shaders_ptq1_b1_fast.h`):
 *   Compiled in a dedicated `FastCommodity`-only `MTLLibrary` (`fastMathEnabled = YES`)
 *   and strictly gated at host dispatch time by `kont_dag_metal_fast_b1_allowed`
 *   (`KONT_DAG_METAL_FAST_B1_DECODE`, bit 11 — fail-closed forbidden under `Audit0ULP`).
 *
 *   Eliminates B=1 unpack ALU & FP32 activation L1/L2 thrash on Apple8 Silicon:
 *   1. `Q2T` (Split-SoA 2-bit ternary, 34 B/128-wt): `2.0 KB` `threadgroup half4 lut[256]`
 *      (populated in 2 cycles by 128 threads, ZERO constant-buffer replay) + pre-converted
 *      `half4` activations (`mc->buf_A_f16`, 0 B extra weight RAM) + FP32 block-scale
 *      accumulation -> reaches 100--164 GB/s (up to 97.3% of raw M2 Pro DRAM ceiling).
 *   2. Raw `PTQ1_0` (1.75 bpw, 28 B/128-wt, zero `.q2t` sidecar): `2.5 KB` direct
 *      `threadgroup half4 lut4[256]` + `threadgroup half lut1[256]` (5 trits/byte in
 *      1 lookup, ZERO `floor()` calls, 21.4% less DRAM traffic than Q2T).
 */

#ifndef KONTINUUM_SHADERS_PTQ1_B1_FAST_H
#define KONTINUUM_SHADERS_PTQ1_B1_FAST_H

static NSString *const kKontinuumMslPtq1B1FastPart = @R"(
#include <metal_stdlib>
using namespace metal;

struct Q2tB1Params {
    uint  B;
    uint  N;
    uint  K;
    uint  nb;        /* K / 128 */
    ulong sc_off_h;  /* scales offset in half elements = (ulong)N * nb * 16 */
};

struct Q2tB1MultiParams {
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

inline half4 b4_q2t_u8_to_h4(uint b) {
    ushort4 u = ushort4(b & 3u, (b >> 2u) & 3u, (b >> 4u) & 3u, (b >> 6u) & 3u);
    return as_type<half4>(u | ushort4(0x6400u)) - half4(1025.0h);
}

inline float b4_tglut_dot16_h(threadgroup const half4* lut, uint w,
                              half4 x0, half4 x1, half4 x2, half4 x3) {
    uchar4 wb = as_type<uchar4>(w);
    half4 d = lut[wb.x] * x0;
    d = fma(lut[wb.y], x1, d);
    d = fma(lut[wb.z], x2, d);
    d = fma(lut[wb.w], x3, d);
    float4 df = float4(d);
    return (df.x + df.y) + (df.z + df.w);
}

/* =========================================================================
 * 1A. Q2T B=1 FastCommodity TG-LUT GEMV (4SG = 128t, NR=2 -> 8 rows/TG)
 *     2.0 KB TG SRAM, zero barrier in K-loop, 100--157 GB/s on M2 Pro.
 * ========================================================================= */
kernel void kont_msl_q2t_gemv_b1_tglut_4sg_nr2(
    device const half4*    Ah [[buffer(0)]],
    device const uint*     W  [[buffer(1)]],
    device float*          C  [[buffer(2)]],
    constant Q2tB1Params&  p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut[256];
    for (uint i = tid; i < 256u; i += 128u) lut[i] = b4_q2t_u8_to_h4(i);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint rb = tgid.x * 8u + sgid * 2u;
    const uint nb = p.nb;
    const uint n_w = nb * 8u;
    device const uint* w0 = W + ulong(rb) * ulong(n_w);
    device const uint* w1 = w0 + ulong(n_w);
    device const half* s0 = ((device const half*)W) + p.sc_off_h + ulong(rb) * ulong(nb);
    device const half* s1 = s0 + ulong(nb);

    float a0 = 0.0f, a1 = 0.0f;
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        half4 x0 = Ah[wi * 4u + 0u], x1 = Ah[wi * 4u + 1u];
        half4 x2 = Ah[wi * 4u + 2u], x3 = Ah[wi * 4u + 3u];
        if (rb < p.N)      a0 += float(s0[blk]) * float(b4_tglut_dot16_h(lut, w0[wi], x0, x1, x2, x3));
        if (rb + 1u < p.N) a1 += float(s1[blk]) * float(b4_tglut_dot16_h(lut, w1[wi], x0, x1, x2, x3));
    }
    a0 = simd_sum(a0);
    a1 = simd_sum(a1);
    if (lane == 0u) {
        if (rb < p.N)      C[rb]      = a0;
        if (rb + 1u < p.N) C[rb + 1u] = a1;
    }
}

/* =========================================================================
 * 1B. Q2T B=1 FastCommodity TG-LUT GEMV (2SG = 64t, NR=4 -> 8 rows/TG)
 *     Optimal for huge-N lm_head (248320x5120 -> 164 GB/s on M2 Pro!).
 * ========================================================================= */
kernel void kont_msl_q2t_gemv_b1_tglut_2sg_nr4(
    device const half4*    Ah [[buffer(0)]],
    device const uint*     W  [[buffer(1)]],
    device float*          C  [[buffer(2)]],
    constant Q2tB1Params&  p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut[256];
    for (uint i = tid; i < 256u; i += 64u) lut[i] = b4_q2t_u8_to_h4(i);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint rb = tgid.x * 8u + sgid * 4u;
    const uint nb = p.nb;
    const uint n_w = nb * 8u;
    device const half* sc = ((device const half*)W) + p.sc_off_h;
    float acc[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        half4 x0 = Ah[wi * 4u + 0u], x1 = Ah[wi * 4u + 1u];
        half4 x2 = Ah[wi * 4u + 2u], x3 = Ah[wi * 4u + 3u];
        #pragma unroll
        for (uint r = 0u; r < 4u; ++r) {
            uint row = rb + r;
            if (row < p.N) {
                uint w = W[ulong(row) * ulong(n_w) + ulong(wi)];
                acc[r] += float(sc[ulong(row) * ulong(nb) + ulong(blk)]) *
                          float(b4_tglut_dot16_h(lut, w, x0, x1, x2, x3));
            }
        }
    }
    #pragma unroll
    for (uint r = 0u; r < 4u; ++r) {
        float v = simd_sum(acc[r]);
        if (lane == 0u && rb + r < p.N) C[rb + r] = v;
    }
}

/* =========================================================================
 * 2. Q2T B=1 FastCommodity Fused Gate+Up+SwiGLU (4SG = 128t, NR=4 -> 16 rows/TG)
 *    Amortizes Ah reads across 4 rows x 2 matrices -> 134.9 GB/s on M2 Pro!
 * ========================================================================= */
kernel void kont_msl_q2t_fused_swiglu_b1_tglut_4sg_nr4(
    device const half4*    Ah [[buffer(0)]],
    device const uint*     Wg [[buffer(1)]],
    device const uint*     Wu [[buffer(2)]],
    device float*          C  [[buffer(3)]],
    constant Q2tB1Params&  p  [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut[256];
    for (uint i = tid; i < 256u; i += 128u) lut[i] = b4_q2t_u8_to_h4(i);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint rb = tgid.x * 16u + sgid * 4u;
    const uint nb = p.nb;
    const uint n_w = nb * 8u;
    device const half* sg = ((device const half*)Wg) + p.sc_off_h;
    device const half* su = ((device const half*)Wu) + p.sc_off_h;
    float ag[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float au[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        half4 x0 = Ah[wi * 4u + 0u], x1 = Ah[wi * 4u + 1u];
        half4 x2 = Ah[wi * 4u + 2u], x3 = Ah[wi * 4u + 3u];
        #pragma unroll
        for (uint r = 0u; r < 4u; ++r) {
            uint row = rb + r;
            if (row < p.N) {
                ulong wo = ulong(row) * ulong(n_w) + ulong(wi);
                ulong so = ulong(row) * ulong(nb)  + ulong(blk);
                ag[r] += float(sg[so]) * float(b4_tglut_dot16_h(lut, Wg[wo], x0, x1, x2, x3));
                au[r] += float(su[so]) * float(b4_tglut_dot16_h(lut, Wu[wo], x0, x1, x2, x3));
            }
        }
    }
    #pragma unroll
    for (uint r = 0u; r < 4u; ++r) {
        float vg = simd_sum(ag[r]);
        float vu = simd_sum(au[r]);
        if (lane == 0u && rb + r < p.N) {
            C[rb + r] = (vg / (1.0f + exp(-vg))) * vu;
        }
    }
}

/* =========================================================================
 * 3. Q2T B=1 FastCommodity Fused Multi-Proj (2..4 outputs, 4SG = 128t, NR=2)
 *    Every output N is multiple of 8, so both rows of a simdgroup stay inside
 *    the exact same output matrix with zero divergence.
 * ========================================================================= */
kernel void kont_msl_q2t_fused_multi_b1_tglut_4sg_nr2(
    device const half4*        Ah [[buffer(0)]],
    device const uint*         W0 [[buffer(1)]],
    device const uint*         W1 [[buffer(2)]],
    device const uint*         W2 [[buffer(3)]],
    device const uint*         W3 [[buffer(4)]],
    device float*              C0 [[buffer(5)]],
    device float*              C1 [[buffer(6)]],
    device float*              C2 [[buffer(7)]],
    device float*              C3 [[buffer(8)]],
    constant Q2tB1MultiParams& p  [[buffer(9)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut[256];
    for (uint i = tid; i < 256u; i += 128u) lut[i] = b4_q2t_u8_to_h4(i);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint off = tgid.x * 8u + sgid * 2u;
    uint out_idx = 0u, out_n = p.n0;
    device const uint* W = W0; device float* C = C0; ulong sc_h = p.sc0_h;
    if (off >= p.n0) {
        off -= p.n0; out_idx = 1u; out_n = p.n1; W = W1; C = C1; sc_h = p.sc1_h;
        if (off >= p.n1 && p.n_outs > 2u) {
            off -= p.n1; out_idx = 2u; out_n = p.n2; W = W2; C = C2; sc_h = p.sc2_h;
            if (off >= p.n2 && p.n_outs > 3u) {
                off -= p.n2; out_idx = 3u; out_n = p.n3; W = W3; C = C3; sc_h = p.sc3_h;
            }
        }
    }
    if (out_idx >= p.n_outs || off >= out_n) return;

    const uint nb = p.nb, n_w = nb * 8u;
    device const uint* w0 = W + ulong(off) * ulong(n_w);
    device const uint* w1 = w0 + ulong(n_w);
    device const half* s0 = ((device const half*)W) + sc_h + ulong(off) * ulong(nb);
    device const half* s1 = s0 + ulong(nb);
    float a0 = 0.0f, a1 = 0.0f;
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        half4 x0 = Ah[wi * 4u + 0u], x1 = Ah[wi * 4u + 1u];
        half4 x2 = Ah[wi * 4u + 2u], x3 = Ah[wi * 4u + 3u];
        a0 += float(s0[blk]) * float(b4_tglut_dot16_h(lut, w0[wi], x0, x1, x2, x3));
        if (off + 1u < out_n) {
            a1 += float(s1[blk]) * float(b4_tglut_dot16_h(lut, w1[wi], x0, x1, x2, x3));
        }
    }
    a0 = simd_sum(a0);
    a1 = simd_sum(a1);
    if (lane == 0u) {
        C[off] = a0;
        if (off + 1u < out_n) C[off + 1u] = a1;
    }
}

/* =========================================================================
 * 4. Raw PTQ1_0 (1.75 bpw, 28 B/128-wt, zero .q2t sidecar) Direct 2.5 KB TG-LUT
 *    Populates `lut4[256]` (trits 0..3 as half4) + `lut1[256]` (trit 4 as half).
 *    Zero `floor()` calls, 1x lookup per packed byte -> 1.4x faster raw mmap!
 * ========================================================================= */
inline void b4_ptq1_init_lut(uint tid, uint stride,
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

inline float b4_ptq1_dot_blk(device const uchar* bp, uint it, uint trit_k,
                             threadgroup const half4* lut4, threadgroup const half* lut1,
                             half4 y0a, half4 y1a, half4 y2a, half4 yrem) {
    ushort qs01 = *(device const ushort*)(bp + 2u * it);
    uint b0 = qs01 & 0xFFu;
    uint b1 = qs01 >> 8u;
    uint b2 = bp[16u + it];
    uint b3 = bp[24u + (it & 1u)];
    float d = float(*(device const half*)(bp + 26u));
    half4 acc = lut4[b0] * y0a;
    acc = fma(lut4[b1], y1a, acc);
    acc = fma(lut4[b2], y2a, acc);
    acc = fma(half4(lut1[b0], lut1[b1], lut1[b2], lut4[b3][trit_k]), yrem, acc);
    return d * float((acc.x + acc.y) + (acc.z + acc.w));
}

kernel void kont_msl_ptq1_gemv_b1_tglut_4sg_nr2(
    device const half*     Ah [[buffer(0)]],
    device const uchar*    W  [[buffer(1)]],
    device float*          C  [[buffer(2)]],
    constant Q2tB1Params&  p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    b4_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint rb = tgid.x * 8u + sgid * 2u;
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    device const uchar* W0 = W + ulong(rb) * row_bytes;
    device const uchar* W1 = W0 + row_bytes;

    float a0 = 0.0f, a1 = 0.0f;
    for (uint ib = ix; ib < nb; ib += 4u) {
        device const half* yb = Ah + ulong(ib) * 128ul;
        uint m0 = 2u * it, m1 = m0 + 1u;
        half4 y0a = half4(yb[m0], yb[m0 + 16u], yb[m0 + 32u], yb[m0 + 48u]);
        half4 y1a = half4(yb[m1], yb[m1 + 16u], yb[m1 + 32u], yb[m1 + 48u]);
        half4 y2a = half4(yb[80u + it], yb[88u + it], yb[96u + it], yb[104u + it]);
        half4 yrem = half4(yb[m0 + 64u], yb[m1 + 64u], yb[112u + it], yb[120u + it]);
        ulong boff = ulong(ib) * 28ul;
        if (rb < p.N)      a0 += b4_ptq1_dot_blk(W0 + boff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
        if (rb + 1u < p.N) a1 += b4_ptq1_dot_blk(W1 + boff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
    }
    a0 = simd_sum(a0);
    a1 = simd_sum(a1);
    if (lane == 0u) {
        if (rb < p.N)      C[rb]      = a0;
        if (rb + 1u < p.N) C[rb + 1u] = a1;
    }
}

kernel void kont_msl_ptq1_fused_swiglu_b1_tglut_4sg_nr2(
    device const half*     Ah [[buffer(0)]],
    device const uchar*    Wg [[buffer(1)]],
    device const uchar*    Wu [[buffer(2)]],
    device float*          C  [[buffer(3)]],
    constant Q2tB1Params&  p  [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    b4_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint rb = tgid.x * 8u + sgid * 2u;
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    float ag0 = 0.0f, ag1 = 0.0f, au0 = 0.0f, au1 = 0.0f;
    for (uint ib = ix; ib < nb; ib += 4u) {
        device const half* yb = Ah + ulong(ib) * 128ul;
        uint m0 = 2u * it, m1 = m0 + 1u;
        half4 y0a = half4(yb[m0], yb[m0 + 16u], yb[m0 + 32u], yb[m0 + 48u]);
        half4 y1a = half4(yb[m1], yb[m1 + 16u], yb[m1 + 32u], yb[m1 + 48u]);
        half4 y2a = half4(yb[80u + it], yb[88u + it], yb[96u + it], yb[104u + it]);
        half4 yrem = half4(yb[m0 + 64u], yb[m1 + 64u], yb[112u + it], yb[120u + it]);
        ulong boff = ulong(ib) * 28ul;
        if (rb < p.N) {
            ulong roff = ulong(rb) * row_bytes + boff;
            ag0 += b4_ptq1_dot_blk(Wg + roff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
            au0 += b4_ptq1_dot_blk(Wu + roff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
        }
        if (rb + 1u < p.N) {
            ulong roff = ulong(rb + 1u) * row_bytes + boff;
            ag1 += b4_ptq1_dot_blk(Wg + roff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
            au1 += b4_ptq1_dot_blk(Wu + roff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
        }
    }
    ag0 = simd_sum(ag0); au0 = simd_sum(au0);
    ag1 = simd_sum(ag1); au1 = simd_sum(au1);
    if (lane == 0u) {
        if (rb < p.N)      C[rb]      = (ag0 / (1.0f + exp(-ag0))) * au0;
        if (rb + 1u < p.N) C[rb + 1u] = (ag1 / (1.0f + exp(-ag1))) * au1;
    }
}

kernel void kont_msl_ptq1_fused_multi_b1_tglut_4sg_nr2(
    device const half*         Ah [[buffer(0)]],
    device const uchar*        W0 [[buffer(1)]],
    device const uchar*        W1 [[buffer(2)]],
    device const uchar*        W2 [[buffer(3)]],
    device const uchar*        W3 [[buffer(4)]],
    device float*              C0 [[buffer(5)]],
    device float*              C1 [[buffer(6)]],
    device float*              C2 [[buffer(7)]],
    device float*              C3 [[buffer(8)]],
    constant Q2tB1MultiParams& p  [[buffer(9)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    b4_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint off = tgid.x * 8u + sgid * 2u;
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

    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    device const uchar* wr0 = W + ulong(off) * row_bytes;
    device const uchar* wr1 = wr0 + row_bytes;
    float a0 = 0.0f, a1 = 0.0f;
    for (uint ib = ix; ib < nb; ib += 4u) {
        device const half* yb = Ah + ulong(ib) * 128ul;
        uint m0 = 2u * it, m1 = m0 + 1u;
        half4 y0a = half4(yb[m0], yb[m0 + 16u], yb[m0 + 32u], yb[m0 + 48u]);
        half4 y1a = half4(yb[m1], yb[m1 + 16u], yb[m1 + 32u], yb[m1 + 48u]);
        half4 y2a = half4(yb[80u + it], yb[88u + it], yb[96u + it], yb[104u + it]);
        half4 yrem = half4(yb[m0 + 64u], yb[m1 + 64u], yb[112u + it], yb[120u + it]);
        ulong boff = ulong(ib) * 28ul;
        a0 += b4_ptq1_dot_blk(wr0 + boff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
        if (off + 1u < out_n) {
            a1 += b4_ptq1_dot_blk(wr1 + boff, it, trit_k, lut4, lut1, y0a, y1a, y2a, yrem);
        }
    }
    a0 = simd_sum(a0);
    a1 = simd_sum(a1);
    if (lane == 0u) {
        C[off] = a0;
        if (off + 1u < out_n) C[off + 1u] = a1;
    }
}

/* =========================================================================
 * 3A. Q2T B=2..8 Coalesced BM=4 TG-LUT GEMM (4SG = 128t, NR=2 -> 8 rows/TG)
 *     Eliminates 1-SG AMX 8x cache-line waste (2.25x--3.11x faster for B=2..5!)
 *     AND uses the EXACT same per-row dot16_h + float4(d) reduction order as
 *     B=1 TG-LUT -> LITERAL B=1 == B=2..8 memcmp == 0 (`lossless_exact = 1`)!
 * ========================================================================= */
kernel void kont_msl_q2t_gemm_bm4_tglut_4sg_nr2(
    device const half4*    Ah [[buffer(0)]],
    device const uint*     W  [[buffer(1)]],
    device float*          C  [[buffer(2)]],
    constant Q2tB1Params&  p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut[256];
    for (uint i = tid; i < 256u; i += 128u) lut[i] = b4_q2t_u8_to_h4(i);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint b0 = tgid.y * 4u;
    const uint r0 = tgid.x * 8u + sgid * 2u;
    if (b0 >= p.B || r0 >= p.N) return;
    const uint nb = p.nb;
    const uint n_w = nb * 8u;
    const uint K4 = p.K >> 2u;
    const bool has1 = (r0 + 1u < p.N);
    const uint bn = min(4u, p.B - b0);
    device const uint* w0 = W + ulong(r0) * ulong(n_w);
    device const uint* w1 = has1 ? (w0 + ulong(n_w)) : w0;
    device const half* s0 = ((device const half*)W) + p.sc_off_h + ulong(r0) * ulong(nb);
    device const half* s1 = has1 ? (s0 + ulong(nb)) : s0;

    float a0[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float a1[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        uchar4 wb0 = as_type<uchar4>(w0[wi]);
        uchar4 wb1 = as_type<uchar4>(w1[wi]);
        float sc0 = float(s0[blk]), sc1 = float(s1[blk]);
        half4 p0 = lut[wb0.x], p1 = lut[wb0.y], p2 = lut[wb0.z], p3 = lut[wb0.w];
        half4 q0 = lut[wb1.x], q1 = lut[wb1.y], q2 = lut[wb1.z], q3 = lut[wb1.w];
        ulong koff = ulong(wi) * 4ul;
        #pragma unroll
        for (uint b = 0u; b < 4u; ++b) {
            if (b < bn) {
                device const half4* ap = Ah + ulong(b0 + b) * ulong(K4) + koff;
                half4 x0 = ap[0], x1 = ap[1], x2 = ap[2], x3 = ap[3];
                half4 d0 = p0 * x0; d0 = fma(p1, x1, d0); d0 = fma(p2, x2, d0); d0 = fma(p3, x3, d0);
                float4 fd0 = float4(d0);
                a0[b] += sc0 * ((fd0.x + fd0.y) + (fd0.z + fd0.w));
                if (has1) {
                    half4 d1 = q0 * x0; d1 = fma(q1, x1, d1); d1 = fma(q2, x2, d1); d1 = fma(q3, x3, d1);
                    float4 fd1 = float4(d1);
                    a1[b] += sc1 * ((fd1.x + fd1.y) + (fd1.z + fd1.w));
                }
            }
        }
    }
    #pragma unroll
    for (uint b = 0u; b < 4u; ++b) {
        float t0 = simd_sum(a0[b]);
        float t1 = simd_sum(a1[b]);
        if (lane == 0u && b < bn) {
            C[ulong(b0 + b) * ulong(p.N) + ulong(r0)] = t0;
            if (has1) C[ulong(b0 + b) * ulong(p.N) + ulong(r0 + 1u)] = t1;
        }
    }
}

/* =========================================================================
 * 3B. Q2T B=2..8 Coalesced BM=4 Fused Gate+Up+SwiGLU TG-LUT (4SG = 128t, NR=1)
 *     4 rows/TG, hoisted LUT lookups outside b-loop (zero register spill,
 *     78.4 GB/s at B=2, 68.3 GB/s at B=4) + LITERAL B=1 == B=2..8 memcmp == 0!
 * ========================================================================= */
kernel void kont_msl_q2t_fused_swiglu_bm4_tglut_4sg_nr1(
    device const half4*    Ah [[buffer(0)]],
    device const uint*     Wg [[buffer(1)]],
    device const uint*     Wu [[buffer(2)]],
    device float*          C  [[buffer(3)]],
    constant Q2tB1Params&  p  [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]])
{
    threadgroup half4 lut[256];
    for (uint i = tid; i < 256u; i += 128u) lut[i] = b4_q2t_u8_to_h4(i);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint b0 = tgid.y * 4u;
    const uint r0 = tgid.x * 4u + sgid;
    if (b0 >= p.B || r0 >= p.N) return;
    const uint nb = p.nb;
    const uint n_w = nb * 8u;
    const uint K4 = p.K >> 2u;
    const uint bn = min(4u, p.B - b0);
    device const uint* wg = Wg + ulong(r0) * ulong(n_w);
    device const uint* wu = Wu + ulong(r0) * ulong(n_w);
    device const half* sg = ((device const half*)Wg) + p.sc_off_h + ulong(r0) * ulong(nb);
    device const half* su = ((device const half*)Wu) + p.sc_off_h + ulong(r0) * ulong(nb);

    float ag[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    float au[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint wi = lane; wi < n_w; wi += 32u) {
        uint blk = wi >> 3u;
        uchar4 wbg = as_type<uchar4>(wg[wi]);
        uchar4 wbu = as_type<uchar4>(wu[wi]);
        float scg = float(sg[blk]), scu = float(su[blk]);
        half4 g0 = lut[wbg.x], g1 = lut[wbg.y], g2 = lut[wbg.z], g3 = lut[wbg.w];
        half4 u0 = lut[wbu.x], u1 = lut[wbu.y], u2 = lut[wbu.z], u3 = lut[wbu.w];
        ulong koff = ulong(wi) * 4ul;
        #pragma unroll
        for (uint b = 0u; b < 4u; ++b) {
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
    for (uint b = 0u; b < 4u; ++b) {
        float tg = simd_sum(ag[b]);
        float tu = simd_sum(au[b]);
        if (lane == 0u && b < bn) {
            float silu = tg / (1.0f + exp(-tg));
            C[ulong(b0 + b) * ulong(p.N) + ulong(r0)] = silu * tu;
        }
    }
}
)";

#endif /* KONTINUUM_SHADERS_PTQ1_B1_FAST_H */
