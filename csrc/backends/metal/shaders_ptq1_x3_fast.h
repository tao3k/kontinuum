/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage X-3 / ADR-0061: Raw PTQ1_0 (1.75 bpw, 28 B/128-wt, ZERO `.q2t` sidecar)
 * High-Throughput Apple Silicon Metal Kernel Family (`shaders_ptq1_x3_fast.h`):
 *   Eliminates the +768 MiB `.q2t` sidecar RAM bloat on 27B (keeping the 64L body
 *   at 4.95 GiB inside the 4--5 GB unified memory envelope) while delivering:
 *     1. `BM=4` (half2-vectorized) & `BM=8` (zero-spill) TG-LUT GEMM & Fused
 *        Gate+Up+SwiGLU for B in [2..8] speculative verification & decode:
 *        2.5 KiB TG-LUT, ZERO `floor()` calls, LITERAL `B=1 == B=2..8 memcmp == 0`!
 *     2. Direct-A_f16 `64x32` TG-LUT AMX Fused Gate+Up+SwiGLU (19.5 KiB SRAM,
 *        0.00e+00 bit-exact with Q2T `64x32` AMX SwiGLU) for B in [25..256].
 *     3. Direct-A_f16 `64x64` TG-LUT AMX GEMM (19.5 KiB SRAM, ZERO `floor()`,
 *        0.00e+00 bit-exact with legacy `floor()` `64x64_dirA`).
 *   All dispatch cutovers query the POO-governed C11 `kont_kernel_dispatch_table_t`.
 */

#ifndef KONTINUUM_SHADERS_PTQ1_X3_FAST_H
#define KONTINUUM_SHADERS_PTQ1_X3_FAST_H

#import <Foundation/Foundation.h>

static NSString *const kKontinuumMslPtq1X3FastPart = @R"(
#include <metal_stdlib>
using namespace metal;

struct Ptq1X3Params {
    uint  B;
    uint  N;
    uint  K;
    uint  nb;
    ulong sc_off_h;
};

inline void x3_ptq1_init_lut(uint tid, uint stride,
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

template <bool USE_H2>
inline void x3_ptq1_load_yb(device const half* yb, uint it,
                            thread half4& y0a, thread half4& y1a,
                            thread half4& y2a, thread half4& yrem) {
    if (USE_H2) {
        device const half2* yb2 = (device const half2*)yb;
        half2 v0 = yb2[it], v1 = yb2[it + 8u], v2 = yb2[it + 16u], v3 = yb2[it + 24u], v4 = yb2[it + 32u];
        y0a  = half4(v0.x, v1.x, v2.x, v3.x);
        y1a  = half4(v0.y, v1.y, v2.y, v3.y);
        y2a  = half4(yb[80u + it], yb[88u + it], yb[96u + it], yb[104u + it]);
        yrem = half4(v4.x, v4.y, yb[112u + it], yb[120u + it]);
    } else {
        uint m0 = 2u * it, m1 = m0 + 1u;
        y0a  = half4(yb[m0], yb[m0 + 16u], yb[m0 + 32u], yb[m0 + 48u]);
        y1a  = half4(yb[m1], yb[m1 + 16u], yb[m1 + 32u], yb[m1 + 48u]);
        y2a  = half4(yb[80u + it], yb[88u + it], yb[96u + it], yb[104u + it]);
        yrem = half4(yb[m0 + 64u], yb[m1 + 64u], yb[112u + it], yb[120u + it]);
    }
}

/* 1. Raw PTQ1_0 Coalesced BM=4/8 TG-LUT GEMM (4SG=128t, NR=2 -> 8 rows/TG, memcmp==0 vs B=1). */
template <uint BM, bool USE_H2>
inline void x3_ptq1_gemm_bm_body(
    device const half* Ah, device const uchar* W, device float* C,
    constant Ptq1X3Params& p, threadgroup half4* lut4, threadgroup half* lut1,
    uint3 tgid, uint tid, uint sgid, uint lane)
{
    x3_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint b0 = tgid.y * BM;
    const uint r0 = tgid.x * 8u + sgid * 2u;
    if (b0 >= p.B || r0 >= p.N) return;
    const uint nb = p.nb, bn = min(BM, p.B - b0);
    const bool has1 = (r0 + 1u < p.N);
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint ix = lane >> 3u, it = lane & 7u, trit_k = it >> 1u;
    device const uchar* W0 = W + ulong(r0) * row_bytes;
    device const uchar* W1 = has1 ? (W0 + row_bytes) : W0;

    float a0[BM], a1[BM];
    #pragma unroll
    for (uint b = 0u; b < BM; ++b) { a0[b] = 0.0f; a1[b] = 0.0f; }

    for (uint ib = ix; ib < nb; ib += 4u) {
        ulong boff = ulong(ib) * 28ul;
        device const uchar* bp0 = W0 + boff;
        ushort q0 = *(device const ushort*)(bp0 + 2u * it);
        uint w0_b0 = q0 & 0xFFu, w0_b1 = q0 >> 8u, w0_b2 = bp0[16u + it], w0_b3 = bp0[24u + (it & 1u)];
        float d0 = float(*(device const half*)(bp0 + 26u));
        half4 p0 = lut4[w0_b0], p1 = lut4[w0_b1], p2 = lut4[w0_b2];
        half4 p3 = half4(lut1[w0_b0], lut1[w0_b1], lut1[w0_b2], lut4[w0_b3][trit_k]);

        device const uchar* bp1 = W1 + boff;
        ushort q1 = *(device const ushort*)(bp1 + 2u * it);
        uint w1_b0 = q1 & 0xFFu, w1_b1 = q1 >> 8u, w1_b2 = bp1[16u + it], w1_b3 = bp1[24u + (it & 1u)];
        float d1 = float(*(device const half*)(bp1 + 26u));
        half4 q0h = lut4[w1_b0], q1h = lut4[w1_b1], q2h = lut4[w1_b2];
        half4 q3h = half4(lut1[w1_b0], lut1[w1_b1], lut1[w1_b2], lut4[w1_b3][trit_k]);

        #pragma unroll
        for (uint b = 0u; b < BM; ++b) {
            if (b < bn) {
                half4 y0a, y1a, y2a, yrem;
                x3_ptq1_load_yb<USE_H2>(Ah + ulong(b0 + b) * ulong(p.K) + ulong(ib) * 128ul, it, y0a, y1a, y2a, yrem);
                half4 acc0 = p0 * y0a; acc0 = fma(p1, y1a, acc0); acc0 = fma(p2, y2a, acc0); acc0 = fma(p3, yrem, acc0);
                a0[b] += d0 * float((acc0.x + acc0.y) + (acc0.z + acc0.w));
                if (has1) {
                    half4 acc1 = q0h * y0a; acc1 = fma(q1h, y1a, acc1); acc1 = fma(q2h, y2a, acc1); acc1 = fma(q3h, yrem, acc1);
                    a1[b] += d1 * float((acc1.x + acc1.y) + (acc1.z + acc1.w));
                }
            }
        }
    }
    #pragma unroll
    for (uint b = 0u; b < BM; ++b) {
        float t0 = simd_sum(a0[b]), t1 = simd_sum(a1[b]);
        if (lane == 0u && b < bn) {
            C[ulong(b0 + b) * ulong(p.N) + ulong(r0)] = t0;
            if (has1) C[ulong(b0 + b) * ulong(p.N) + ulong(r0 + 1u)] = t1;
        }
    }
}

/* 2. Raw PTQ1_0 Coalesced BM=4/8 Fused Gate+Up+SwiGLU TG-LUT (4SG=128t, NR=1 -> 4 rows/TG, memcmp==0 vs B=1). */
template <uint BM, bool USE_H2>
inline void x3_ptq1_swiglu_bm_body(
    device const half* Ah, device const uchar* Wg, device const uchar* Wu, device float* C,
    constant Ptq1X3Params& p, threadgroup half4* lut4, threadgroup half* lut1,
    uint3 tgid, uint tid, uint sgid, uint lane)
{
    x3_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint b0 = tgid.y * BM;
    const uint r0 = tgid.x * 4u + sgid;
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
        ulong boff = ulong(ib) * 28ul;
        device const uchar* bg = wg + boff;
        ushort qg = *(device const ushort*)(bg + 2u * it);
        uint gb0 = qg & 0xFFu, gb1 = qg >> 8u, gb2 = bg[16u + it], gb3 = bg[24u + (it & 1u)];
        float dg = float(*(device const half*)(bg + 26u));
        half4 g0 = lut4[gb0], g1 = lut4[gb1], g2 = lut4[gb2];
        half4 g3 = half4(lut1[gb0], lut1[gb1], lut1[gb2], lut4[gb3][trit_k]);

        device const uchar* bu = wu + boff;
        ushort qu = *(device const ushort*)(bu + 2u * it);
        uint ub0 = qu & 0xFFu, ub1 = qu >> 8u, ub2 = bu[16u + it], ub3 = bu[24u + (it & 1u)];
        float du = float(*(device const half*)(bu + 26u));
        half4 u0 = lut4[ub0], u1 = lut4[ub1], u2 = lut4[ub2];
        half4 u3 = half4(lut1[ub0], lut1[ub1], lut1[ub2], lut4[ub3][trit_k]);

        #pragma unroll
        for (uint b = 0u; b < BM; ++b) {
            if (b < bn) {
                half4 y0a, y1a, y2a, yrem;
                x3_ptq1_load_yb<USE_H2>(Ah + ulong(b0 + b) * ulong(p.K) + ulong(ib) * 128ul, it, y0a, y1a, y2a, yrem);
                half4 accg = g0 * y0a; accg = fma(g1, y1a, accg); accg = fma(g2, y2a, accg); accg = fma(g3, yrem, accg);
                ag[b] += dg * float((accg.x + accg.y) + (accg.z + accg.w));
                half4 accu = u0 * y0a; accu = fma(u1, y1a, accu); accu = fma(u2, y2a, accu); accu = fma(u3, yrem, accu);
                au[b] += du * float((accu.x + accu.y) + (accu.z + accu.w));
            }
        }
    }
    #pragma unroll
    for (uint b = 0u; b < BM; ++b) {
        float tg = simd_sum(ag[b]), tu = simd_sum(au[b]);
        if (lane == 0u && b < bn) C[ulong(b0 + b) * ulong(p.N) + ulong(r0)] = (tg / (1.0f + exp(-tg))) * tu;
    }
}

kernel void kont_msl_ptq1_gemm_bm4_tglut_4sg_nr2(
    device const half* Ah [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Ptq1X3Params& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_ptq1_gemm_bm_body<4u, true>(Ah, W, C, p, lut4, lut1, tgid, tid, sgid, lane);
}

kernel void kont_msl_ptq1_gemm_bm8_tglut_4sg_nr2(
    device const half* Ah [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Ptq1X3Params& p [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_ptq1_gemm_bm_body<8u, false>(Ah, W, C, p, lut4, lut1, tgid, tid, sgid, lane);
}

kernel void kont_msl_ptq1_fused_swiglu_bm4_tglut_4sg_nr1(
    device const half* Ah [[buffer(0)]], device const uchar* Wg [[buffer(1)]],
    device const uchar* Wu [[buffer(2)]], device float* C [[buffer(3)]],
    constant Ptq1X3Params& p [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_ptq1_swiglu_bm_body<4u, true>(Ah, Wg, Wu, C, p, lut4, lut1, tgid, tid, sgid, lane);
}

kernel void kont_msl_ptq1_fused_swiglu_bm8_tglut_4sg_nr1(
    device const half* Ah [[buffer(0)]], device const uchar* Wg [[buffer(1)]],
    device const uchar* Wu [[buffer(2)]], device float* C [[buffer(3)]],
    constant Ptq1X3Params& p [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]], uint tid [[thread_index_in_threadgroup]],
    uint sgid [[simdgroup_index_in_threadgroup]], uint lane [[thread_index_in_simdgroup]]) {
    threadgroup half4 lut4[256]; threadgroup half lut1[256];
    x3_ptq1_swiglu_bm_body<8u, false>(Ah, Wg, Wu, C, p, lut4, lut1, tgid, tid, sgid, lane);
}

/* Helper: 4 threads unpack 1 Raw PTQ1_0 28-byte block (128 weights) into `dst[128]` via TG-LUT
 * using coalesced `uint`/`ushort` loads and `half4`/`half2` vector TG stores (3.5x fewer ops!). */
inline void x3_ptq1_unpack_row_tglut_4w(device const uchar* bp, threadgroup half* dst, uint wt,
                                        threadgroup const half4* lut4, threadgroup const half* lut1) {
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

/* 3. Raw PTQ1_0 Direct-A 64x32 AMX Fused Gate+Up+SwiGLU (128t = 4SG, 19.5 KiB SRAM, 0.00e+00 vs Q2T!). */
kernel void kont_msl_ptq1_amx_fused_swiglu_64x32_tglut_dirA(
    device const half*     Ah [[buffer(0)]],
    device const uchar*    Wg [[buffer(1)]],
    device const uchar*    Wu [[buffer(2)]],
    device float*          C  [[buffer(3)]],
    constant Ptq1X3Params& p  [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]])
{
    const uint bm = tgid.y * 64u, bn = tgid.x * 32u;
    if (bm >= p.B || bn >= p.N) return;

    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    threadgroup union {
        struct { half sBg[32][136]; half sBu[32][136]; } b;
        struct { float g[32][32]; float u[32][32]; } out;
    } smem;
    x3_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint sg_m = (sgid >> 1u) * 32u, sg_n = (sgid & 1u) * 16u;
    const uint lr = tid >> 2u, wt = tid & 3u, gr = bn + lr;
    const bool valid_r = (gr < p.N);
    device const uchar* wgr = Wg + ulong(min(gr, p.N - 1u)) * row_bytes;
    device const uchar* wur = Wu + ulong(min(gr, p.N - 1u)) * row_bytes;

    simdgroup_float8x8 ag[4][2], au[4][2];
    #pragma unroll
    for (uint i = 0u; i < 4u; ++i)
        #pragma unroll
        for (uint j = 0u; j < 2u; ++j) {
            ag[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
            au[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        }

    for (uint ib = 0u; ib < nb; ++ib) {
        if (valid_r) {
            x3_ptq1_unpack_row_tglut_4w(wgr + ulong(ib) * 28ul, &smem.b.sBg[lr][0], wt, lut4, lut1);
            x3_ptq1_unpack_row_tglut_4w(wur + ulong(ib) * 28ul, &smem.b.sBu[lr][0], wt, lut4, lut1);
        } else {
            for (uint c = wt * 32u; c < (wt + 1u) * 32u; ++c) { smem.b.sBg[lr][c] = 0.0h; smem.b.sBu[lr][c] = 0.0h; }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        const uint k_base = ib << 7u;
        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 ma[4], mbg0, mbg1, mbu0, mbu1;
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i)
                simdgroup_load(ma[i], Ah + ulong(bm + sg_m + i * 8u) * ulong(p.K) + ulong(k_base + kk), p.K);
            simdgroup_load(mbg0, &smem.b.sBg[sg_n + 0u][kk], 136, ulong2(0, 0), true);
            simdgroup_load(mbg1, &smem.b.sBg[sg_n + 8u][kk], 136, ulong2(0, 0), true);
            simdgroup_load(mbu0, &smem.b.sBu[sg_n + 0u][kk], 136, ulong2(0, 0), true);
            simdgroup_load(mbu1, &smem.b.sBu[sg_n + 8u][kk], 136, ulong2(0, 0), true);
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) {
                simdgroup_multiply_accumulate(ag[i][0], ma[i], mbg0, ag[i][0]);
                simdgroup_multiply_accumulate(ag[i][1], ma[i], mbg1, ag[i][1]);
                simdgroup_multiply_accumulate(au[i][0], ma[i], mbu0, au[i][0]);
                simdgroup_multiply_accumulate(au[i][1], ma[i], mbu1, au[i][1]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    for (uint half_m = 0u; half_m < 2u; ++half_m) {
        if ((sgid >> 1u) == half_m) {
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i)
                #pragma unroll
                for (uint j = 0u; j < 2u; ++j) {
                    simdgroup_store(ag[i][j], &smem.out.g[i * 8u][sg_n + j * 8u], 32);
                    simdgroup_store(au[i][j], &smem.out.u[i * 8u][sg_n + j * 8u], 32);
                }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 32u * 32u; idx += 128u) {
            uint lm = idx >> 5u, ln = idx & 31u;
            uint gm = bm + half_m * 32u + lm, gn = bn + ln;
            if (gm < p.B && gn < p.N) {
                float gv = smem.out.g[lm][ln];
                C[ulong(gm) * ulong(p.N) + ulong(gn)] = (gv / (1.0f + exp(-gv))) * smem.out.u[lm][ln];
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* 4. Raw PTQ1_0 Direct-A 64x64 TG-LUT AMX GEMM (256t = 8SG, 19.5 KiB SRAM, ZERO floor()!). */
kernel void kont_msl_ptq1_amx_64x64_tglut_dirA(
    device const half*     Ah [[buffer(0)]],
    device const uchar*    W  [[buffer(1)]],
    device float*          C  [[buffer(2)]],
    constant Ptq1X3Params& p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 64u, n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    threadgroup half  sW[64][136];
    x3_ptq1_init_lut(tid, 256u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint sg_m = sg >> 1u, sg_n = sg & 1u;
    const uint wn = tid >> 2u, wt = tid & 3u;
    device const uchar* wr = W + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const half* A0 = Ah + ulong(b0 + sg_m * 16u + 0u) * ulong(p.K);
    device const half* A1 = Ah + ulong(b0 + sg_m * 16u + 8u) * ulong(p.K);

    simdgroup_float8x8 acc[2][4];
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi)
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni)
            acc[mi][ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint ib = 0u; ib < nb; ++ib) {
        uint k0 = ib << 7u;
        if (n0 + wn < p.N) {
            x3_ptq1_unpack_row_tglut_4w(wr + ulong(ib) * 28ul, &sW[wn][0], wt, lut4, lut1);
        } else {
            for (uint c = wt * 32u; c < (wt + 1u) * 32u; ++c) sW[wn][c] = 0.0h;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 a0h, a1h;
            simdgroup_load(a0h, A0 + ulong(k0 + kk), ulong(p.K));
            simdgroup_load(a1h, A1 + ulong(k0 + kk), ulong(p.K));
            #pragma unroll
            for (uint ni = 0u; ni < 4u; ++ni) {
                simdgroup_half8x8 wmat;
                simdgroup_load(wmat, &sW[sg_n * 32u + ni * 8u][kk], 136ul, ulong2(0, 0), true);
                simdgroup_multiply_accumulate(acc[0][ni], a0h, wmat, acc[0][ni]);
                simdgroup_multiply_accumulate(acc[1][ni], a1h, wmat, acc[1][ni]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (b0 + 64u <= p.B && n0 + 64u <= p.N) {
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni) {
            simdgroup_store(acc[0][ni], C + ulong(b0 + sg_m * 16u + 0u) * ulong(p.N) + ulong(n0 + sg_n * 32u + ni * 8u), ulong(p.N));
            simdgroup_store(acc[1][ni], C + ulong(b0 + sg_m * 16u + 8u) * ulong(p.N) + ulong(n0 + sg_n * 32u + ni * 8u), ulong(p.N));
        }
    } else {
        threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni) {
            simdgroup_store(acc[0][ni], sOut + (sg_m * 16u + 0u) * 64u + (sg_n * 32u + ni * 8u), 64ul);
            simdgroup_store(acc[1][ni], sOut + (sg_m * 16u + 8u) * 64u + (sg_n * 32u + ni * 8u), 64ul);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 64u * 64u; idx += 256u) {
            uint r = idx >> 6u, c = idx & 63u;
            if (b0 + r < p.B && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[idx];
        }
    }
}
/* 5. Raw PTQ1_0 Direct-A 8x32 TG-LUT AMX GEMM (128t = 4SG, 11.0 KiB SRAM, B in [2..24], ZERO .q2t!). */
kernel void kont_msl_ptq1_amx_8x32_tglut_dirA(
    device const half*     Ah [[buffer(0)]],
    device const uchar*    W  [[buffer(1)]],
    device float*          C  [[buffer(2)]],
    constant Ptq1X3Params& p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 8u, n0 = tgid.x * 32u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    threadgroup half  sW[32][136];
    x3_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint lr = tid >> 2u, wt = tid & 3u, gr = n0 + lr;
    const bool valid_r = (gr < p.N);
    device const uchar* wr = W + ulong(min(gr, p.N - 1u)) * row_bytes;
    device const half*  A0 = Ah + ulong(b0) * ulong(p.K);

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    for (uint ib = 0u; ib < nb; ++ib) {
        if (valid_r) {
            x3_ptq1_unpack_row_tglut_4w(wr + ulong(ib) * 28ul, &sW[lr][0], wt, lut4, lut1);
        } else {
            for (uint c = wt * 32u; c < (wt + 1u) * 32u; ++c) sW[lr][c] = 0.0h;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        const uint k0 = ib << 7u;
        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 ma, mb;
            simdgroup_load(ma, A0 + ulong(k0 + kk), ulong(p.K));
            simdgroup_load(mb, &sW[sgid * 8u][kk], 136ul, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, ma, mb, acc);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (b0 + 8u <= p.B && n0 + 32u <= p.N) {
        simdgroup_store(acc, C + ulong(b0) * ulong(p.N) + ulong(n0 + sgid * 8u), ulong(p.N));
    } else {
        threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
        simdgroup_store(acc, sOut + sgid * 8u, 32ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 256u; idx += 128u) {
            uint r = idx >> 5u, c = idx & 31u;
            if (b0 + r < p.B && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[idx];
        }
    }
}

/* 6. Raw PTQ1_0 Direct-A 8x32 TG-LUT AMX Fused Gate+Up+SwiGLU (128t = 4SG, 19.5 KiB SRAM, B in [2..24]). */
kernel void kont_msl_ptq1_amx_fused_swiglu_8x32_tglut_dirA(
    device const half*     Ah [[buffer(0)]],
    device const uchar*    Wg [[buffer(1)]],
    device const uchar*    Wu [[buffer(2)]],
    device float*          C  [[buffer(3)]],
    constant Ptq1X3Params& p  [[buffer(4)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sgid [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 8u, n0 = tgid.x * 32u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    threadgroup union {
        struct { half sBg[32][136]; half sBu[32][136]; } b;
        struct { float g[8][32]; float u[8][32]; } out;
    } smem;
    x3_ptq1_init_lut(tid, 128u, lut4, lut1);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint lr = tid >> 2u, wt = tid & 3u, gr = n0 + lr;
    const bool valid_r = (gr < p.N);
    device const uchar* wgr = Wg + ulong(min(gr, p.N - 1u)) * row_bytes;
    device const uchar* wur = Wu + ulong(min(gr, p.N - 1u)) * row_bytes;
    device const half*  A0  = Ah + ulong(b0) * ulong(p.K);

    simdgroup_float8x8 ag = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 au = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    for (uint ib = 0u; ib < nb; ++ib) {
        if (valid_r) {
            x3_ptq1_unpack_row_tglut_4w(wgr + ulong(ib) * 28ul, &smem.b.sBg[lr][0], wt, lut4, lut1);
            x3_ptq1_unpack_row_tglut_4w(wur + ulong(ib) * 28ul, &smem.b.sBu[lr][0], wt, lut4, lut1);
        } else {
            for (uint c = wt * 32u; c < (wt + 1u) * 32u; ++c) { smem.b.sBg[lr][c] = 0.0h; smem.b.sBu[lr][c] = 0.0h; }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        const uint k0 = ib << 7u;
        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 ma, mbg, mbu;
            simdgroup_load(ma,  A0 + ulong(k0 + kk), ulong(p.K));
            simdgroup_load(mbg, &smem.b.sBg[sgid * 8u][kk], 136ul, ulong2(0, 0), true);
            simdgroup_load(mbu, &smem.b.sBu[sgid * 8u][kk], 136ul, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(ag, ma, mbg, ag);
            simdgroup_multiply_accumulate(au, ma, mbu, au);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    simdgroup_store(ag, &smem.out.g[0][sgid * 8u], 32ul);
    simdgroup_store(au, &smem.out.u[0][sgid * 8u], 32ul);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint idx = tid; idx < 256u; idx += 128u) {
        uint r = idx >> 5u, c = idx & 31u;
        if (b0 + r < p.B && n0 + c < p.N) {
            float gv = smem.out.g[r][c];
            C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = (gv / (1.0f + exp(-gv))) * smem.out.u[r][c];
        }
    }
}
)";

#include "shaders_ptq1_x3_strict.h"

#if defined(__OBJC__) && defined(KONT_METAL_INTERNAL_H)
#include <dispatch/dispatch.h>
#include "kont_profile_dispatch.h"

typedef struct { uint32_t B, N, K, nb; uint64_t sc_off_h; } kont_ptq1_x3_params_t;

typedef struct {
    id<MTLComputePipelineState> gemm_bm4, gemm_bm8;
    id<MTLComputePipelineState> swiglu_bm4, swiglu_bm8;
    id<MTLComputePipelineState> amx_gemm_8x32, amx_swiglu_8x32;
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
            psos.gemm_bm4         = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_gemm_bm4_tglut_4sg_nr2");
            psos.gemm_bm8         = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_gemm_bm8_tglut_4sg_nr2");
            psos.swiglu_bm4       = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_fused_swiglu_bm4_tglut_4sg_nr1");
            psos.swiglu_bm8       = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_fused_swiglu_bm8_tglut_4sg_nr1");
            psos.amx_gemm_8x32    = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_8x32_tglut_dirA");
            psos.amx_swiglu_8x32  = kont_metal_compile_pso(dev, lib, @"kont_msl_ptq1_amx_fused_swiglu_8x32_tglut_dirA");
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

static inline int kont_metal_ptq1_x3_encode_gemm_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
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
    /* Stage XVI-1: Raw PTQ1_0 8x32 TG-LUT AMX GEMM for B in [8..24] (11.0 KiB SRAM, ZERO .q2t).
     * Empirically calibrated on real 27B Apple M2 Pro: BM4/BM8 register-direct wins B in [2..7],
     * while vectorized 8x32 AMX wins B in [8..24] (2.5x--3.5x faster than Audit0ULP fallback on B=9..24). */
    if (B >= 8u && B <= 24u && x3->amx_gemm_8x32 &&
        kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) {
        const uint32_t need_pad = (B + 7u) & ~7u;
        int pad_ready = (b_pad_f16 >= (int)need_pad && ((uint32_t)b_pad_f16 & 7u) == 0u)
                      ? b_pad_f16 : kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, K, deterministic_gemm);
        if (pad_ready >= (int)need_pad) {
            [enc setComputePipelineState:x3->amx_gemm_8x32];
            [enc setBuffer:mc->buf_A_f16 offset:0                 atIndex:0];
            [enc setBuffer:rawW          offset:(NSUInteger)w_off atIndex:1];
            [enc setBuffer:bufC          offset:0                 atIndex:2];
            [enc setBytes:&p             length:sizeof(p)         atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    const uint32_t def_slot = (B <= 4u) ? (uint32_t)KONT_KSLOT_M_PTQ1_GEMM_BM4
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
            [enc setComputePipelineState:pso];
            [enc setBuffer:mc->buf_A_f16 offset:0                 atIndex:0];
            [enc setBuffer:rawW          offset:(NSUInteger)w_off atIndex:1];
            [enc setBuffer:bufC          offset:0                 atIndex:2];
            [enc setBytes:&p             length:sizeof(p)         atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 7u) / 8u, (B + bm - 1u) / bm, 1)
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

static inline int kont_metal_ptq1_x3_encode_fused_swiglu_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                             id<MTLComputeCommandEncoder> enc,
                                                             id<MTLBuffer> bufA,
                                                             id<MTLBuffer> bufWg, uint64_t wg_off,
                                                             id<MTLBuffer> bufWu, uint64_t wu_off,
                                                             id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H,
                                                             int32_t deterministic_gemm) {
    if (B == 0u || F == 0u || (H & 127u) != 0u) return 0;
    const kont_ptq1_x3_psos_t *x3 = kont_get_ptq1_x3_psos(rt->device);
    const uint32_t nb = H >> 7u;
    kont_ptq1_x3_params_t p = { B, F, H, nb, 0ULL };
    id<MTLBuffer> rg = (wg_off == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufWg, F, H) : bufWg;
    id<MTLBuffer> ru = (wu_off == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufWu, F, H) : bufWu;
    if (deterministic_gemm) {
        return kont_metal_ptq1_x3_encode_strict_swiglu_raw(rt, enc, bufA, rg, wg_off, ru, wu_off, bufC, B, F, H);
    }
    if (B < 2u) return 0;
    /* Stage XVI-1: Raw PTQ1_0 8x32 TG-LUT AMX Fused Gate+Up+SwiGLU for B in [8..24] (19.5 KiB SRAM). */
    if (B >= 8u && B <= 24u && x3->amx_swiglu_8x32 &&
        kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) {
        const uint32_t need_pad = (B + 7u) & ~7u;
        int pad_ready = kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, H, deterministic_gemm);
        if (pad_ready >= (int)need_pad) {
            [enc setComputePipelineState:x3->amx_swiglu_8x32];
            [enc setBuffer:mc->buf_A_f16 offset:0                  atIndex:0];
            [enc setBuffer:rg            offset:(NSUInteger)wg_off atIndex:1];
            [enc setBuffer:ru            offset:(NSUInteger)wu_off atIndex:2];
            [enc setBuffer:bufC          offset:0                  atIndex:3];
            [enc setBytes:&p             length:sizeof(p)          atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 7u) / 8u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    const uint32_t def_slot = (B <= 4u) ? (uint32_t)KONT_KSLOT_M_PTQ1_SWIGLU_BM4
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
            [enc setComputePipelineState:pso];
            [enc setBuffer:mc->buf_A_f16 offset:0                  atIndex:0];
            [enc setBuffer:rg            offset:(NSUInteger)wg_off atIndex:1];
            [enc setBuffer:ru            offset:(NSUInteger)wu_off atIndex:2];
            [enc setBuffer:bufC          offset:0                  atIndex:3];
            [enc setBytes:&p             length:sizeof(p)          atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake((F + 3u) / 4u, (B + bm - 1u) / bm, 1)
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
            [enc dispatchThreadgroups:MTLSizeMake((F + 31u) / 32u, (B + 63u) / 64u, 1)
                threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            return 1;
        }
    }
    return 0;
}
#endif /* __OBJC__ && KONT_METAL_INTERNAL_H */

#endif /* KONTINUUM_SHADERS_PTQ1_X3_FAST_H */
