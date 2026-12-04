/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XX (ADR-0071): K64-Split Pre-Transposed TG-LUT + Fused F32->F16 Raw PTQ1_0
 * (1.75 bpw, ZERO `.q2t` sidecar) High-Occupancy Apple Silicon AMX Kernel Family
 * (`csrc/backends/metal/shaders_ptq1_s20_pretrans.h`).
 *
 * Formally verified in:
 *   - `dev/proofs/lean/Ptq1K64PreTransAndCoalescedSpecSafety.lean` (8/8 theorems, 0 sorry)
 *   - `dev/proofs/quint/ptq1-k64-pretrans-coalesced-spec/` (6/6 mutants + Apalache NoError)
 *
 * Key architectural levers (all <= 14.5 KiB SRAM = 2x occupancy on 32 KiB M2 Pro cores):
 *   1. Exact K64-Split of each 28-byte (128-trit) PTQ1_0 block without re-reading
 *      bytes 0..15 (saved in register `uint2` across Half 0 -> Half 1), unpacking
 *      directly into pre-transposed `sW[64][64]` (`transpose_matrix = false`, zero
 *      8-way SRAM bank conflict on `simdgroup_load`, up to 5.08 TFLOP/s on M2 Pro).
 *   2. On-core SRAM TG-LUT (`lut4[256]` + `lut1[256]`, 2.5 KiB) eliminates Apple8
 *      constant-cache serialization on divergent byte lookups (+4.2% on real 5.7 GiB mmap).
 *   3. Fused `F32 -> F16` staging into `sA[BM][64]` eliminates 100% of standalone
 *      `f32_to_f16` kernel launches.
 *   4. Fused Multi3 (`w_qkv+w_z` on 48 SSM layers, `w_q+w_k+w_v` on 16 GQA layers)
 *      via provably bijective tile router (Lean Thm 8): +6.8% + eliminates 80 barriers/wave.
 *
 * Strictly FastCommodity-only (`fastMathEnabled = YES`), fail-closed forbidden under
 * `Audit0ULP` by `kont_dag_metal_ptq1_amx_allowed`.
 */

#ifndef KONTINUUM_SHADERS_PTQ1_S20_PRETRANS_H
#define KONTINUUM_SHADERS_PTQ1_S20_PRETRANS_H

#import <Foundation/Foundation.h>

static NSString *const kKontinuumMslPtq1S20PretransPart = @R"(
#include <metal_stdlib>
using namespace metal;

struct Ptq1S20Params {
    uint  B;
    uint  N;
    uint  K;
    uint  nb;
    ulong sc_off_h;
};

struct Ptq1S20Multi3Params {
    uint B;
    uint K;
    uint nb;
    uint N0;
    uint N1;
    uint N2;
    uint n_outs;
    uint _pad;
};

/* Exact PTQ1_0 5-trit/byte LUT initializer in on-core SRAM (2.5 KiB, matches host LUT bit-for-bit). */
inline void s20_init_tglut(uint tid, threadgroup half4* lut4, threadgroup half* lut1) {
    for (uint i = tid; i < 256u; i += 128u) {
        half t0 = half(int(((i *  1u) & 255u) * 3u >> 8u) - 1);
        half t1 = half(int(((i *  3u) & 255u) * 3u >> 8u) - 1);
        half t2 = half(int(((i *  9u) & 255u) * 3u >> 8u) - 1);
        half t3 = half(int(((i * 27u) & 255u) * 3u >> 8u) - 1);
        half t4 = half(int(((i * 81u) & 255u) * 3u >> 8u) - 1);
        lut4[i] = half4(t0, t1, t2, t3);
        lut1[i] = t4;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
}

/* Unpack Half 0 (k=0..63) of row `wn` into pre-transposed sW[64][64] (2 threads/row). */
inline void s20_unpack_k64_half0(device const uchar* bp, half d, threadgroup half (&sW)[64][64],
                                 uint wn, uint wt, threadgroup const half4* lut4, thread uint2& saved_q) {
    uint2 q = *(device const uint2*)(bp + wt * 8u);
    saved_q = q;
    uint w0 = q.x, w1 = q.y;
    uint base = wt * 8u;
    #pragma unroll
    for (uint j = 0u; j < 4u; ++j) {
        half4 t = lut4[(w0 >> (j * 8u)) & 0xFFu] * d;
        sW[ 0u + base + j][wn] = t.x;
        sW[16u + base + j][wn] = t.y;
        sW[32u + base + j][wn] = t.z;
        sW[48u + base + j][wn] = t.w;
    }
    #pragma unroll
    for (uint j = 0u; j < 4u; ++j) {
        half4 t = lut4[(w1 >> (j * 8u)) & 0xFFu] * d;
        sW[ 4u + base + j][wn] = t.x;
        sW[20u + base + j][wn] = t.y;
        sW[36u + base + j][wn] = t.z;
        sW[52u + base + j][wn] = t.w;
    }
}

/* Unpack Half 1 (k=64..127 -> local 0..63) reusing `saved_q` from registers (zero re-read of bytes 0..15). */
inline void s20_unpack_k64_half1(device const uchar* bp, half d, threadgroup half (&sW)[64][64],
                                 uint wn, uint wt, threadgroup const half4* lut4, threadgroup const half* lut1, uint2 saved_q) {
    uint w0 = saved_q.x, w1 = saved_q.y;
    uint base = wt * 8u;
    #pragma unroll
    for (uint j = 0u; j < 4u; ++j) sW[0u + base + j][wn] = lut1[(w0 >> (j * 8u)) & 0xFFu] * d;
    #pragma unroll
    for (uint j = 0u; j < 4u; ++j) sW[4u + base + j][wn] = lut1[(w1 >> (j * 8u)) & 0xFFu] * d;
    uint q2 = *(device const uint*)(bp + 16u + wt * 4u);
    uint b2 = wt * 4u;
    #pragma unroll
    for (uint j = 0u; j < 4u; ++j) {
        uint by = (q2 >> (j * 8u)) & 0xFFu;
        half4 t = lut4[by] * d;
        sW[16u + b2 + j][wn] = t.x;
        sW[24u + b2 + j][wn] = t.y;
        sW[32u + b2 + j][wn] = t.z;
        sW[40u + b2 + j][wn] = t.w;
        sW[48u + b2 + j][wn] = lut1[by] * d;
    }
    half4 t3 = lut4[bp[24u + wt]] * d;
    sW[56u + wt][wn] = t3.x;
    sW[58u + wt][wn] = t3.y;
    sW[60u + wt][wn] = t3.z;
    sW[62u + wt][wn] = t3.w;
}

/* Shared 8x64 K64-Split TG-LUT AMX core (used by both single GEMM and Fused Multi3). */
inline void s20_gemm_8x64_core(device const float* Af, device const uchar* W, device float* C,
                               uint B, uint N, uint K, uint nb, uint b0, uint n0,
                               uint tid, uint sg,
                               threadgroup half4* lut4, threadgroup half* lut1,
                               threadgroup half (&sA)[8][64], threadgroup half (&sW)[64][64]) {
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint wn = tid >> 1u, wt = tid & 1u;
    const uint ar = tid >> 4u, ac = (tid & 15u) * 4u;
    const bool valid_a = (b0 + ar < B);
    const bool valid_w = (n0 + wn < N);
    device const uchar* wr = W + ulong(min(n0 + wn, N - 1u)) * row_bytes;
    device const float* arow = Af + ulong(min(b0 + ar, B - 1u)) * ulong(K);
    simdgroup_float8x8 acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint ib = 0u; ib < nb; ++ib) {
        const uint k0 = ib << 7u;
        device const uchar* bp = wr + ulong(ib) * 28ul;
        half d = valid_w ? *(device const half*)(bp + 26u) : 0.0h;
        uint2 saved_q = uint2(0);

        *(threadgroup half4*)(&sA[ar][ac]) = valid_a ? half4(*(device const float4*)(arow + k0 + ac)) : half4(0.0h);
        if (valid_w) s20_unpack_k64_half0(bp, d, sW, wn, wt, lut4, saved_q);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sW[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1;
            simdgroup_load(ma,  &sA[0][kk], 64ul);
            simdgroup_load(mb0, &sW[kk][sg * 16u + 0u], 64ul);
            simdgroup_load(mb1, &sW[kk][sg * 16u + 8u], 64ul);
            simdgroup_multiply_accumulate(acc0, ma, mb0, acc0);
            simdgroup_multiply_accumulate(acc1, ma, mb1, acc1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        *(threadgroup half4*)(&sA[ar][ac]) = valid_a ? half4(*(device const float4*)(arow + k0 + 64u + ac)) : half4(0.0h);
        if (valid_w) s20_unpack_k64_half1(bp, d, sW, wn, wt, lut4, lut1, saved_q);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sW[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1;
            simdgroup_load(ma,  &sA[0][kk], 64ul);
            simdgroup_load(mb0, &sW[kk][sg * 16u + 0u], 64ul);
            simdgroup_load(mb1, &sW[kk][sg * 16u + 8u], 64ul);
            simdgroup_multiply_accumulate(acc0, ma, mb0, acc0);
            simdgroup_multiply_accumulate(acc1, ma, mb1, acc1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (b0 + 8u <= B && n0 + 64u <= N) {
        simdgroup_store(acc0, C + ulong(b0) * ulong(N) + ulong(n0 + sg * 16u + 0u), ulong(N));
        simdgroup_store(acc1, C + ulong(b0) * ulong(N) + ulong(n0 + sg * 16u + 8u), ulong(N));
    } else {
        threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
        simdgroup_store(acc0, sOut + sg * 16u + 0u, 64ul);
        simdgroup_store(acc1, sOut + sg * 16u + 8u, 64ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 8u * 64u; idx += 128u) {
            uint r = idx >> 6u, c = idx & 63u;
            if (b0 + r < B && n0 + c < N) C[ulong(b0 + r) * ulong(N) + ulong(n0 + c)] = sOut[idx];
        }
    }
}

/* 1. Stage XX 8x64 K64-Split Pre-Transposed TG-LUT + Fused F32->F16 AMX GEMM (11.5 KiB = 2x occ, B in [5..8]). */
kernel void kont_msl_ptq1_amx_8x64_k64_f32(
    device const float*      Af [[buffer(0)]],
    device const uchar*      W  [[buffer(1)]],
    device float*            C  [[buffer(2)]],
    constant Ptq1S20Params&  p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 8u, n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    s20_init_tglut(tid, lut4, lut1);
    threadgroup half sA[8][64];
    threadgroup half sW[64][64];
    s20_gemm_8x64_core(Af, W, C, p.B, p.N, p.K, p.nb, b0, n0, tid, sg, lut4, lut1, sA, sW);
}

/* 2. Stage XX-A.2 Fused Multi-Output 8x64 K64-Split TG-LUT AMX (w_qkv+w_z / w_q+w_k+w_v, Lean Thm 8). */
kernel void kont_msl_ptq1_amx_8x64_k64_multi3_f32(
    device const float*           Af [[buffer(0)]],
    device const uchar*           W0 [[buffer(1)]],
    device const uchar*           W1 [[buffer(2)]],
    device const uchar*           W2 [[buffer(3)]],
    device float*                 C0 [[buffer(4)]],
    device float*                 C1 [[buffer(5)]],
    device float*                 C2 [[buffer(6)]],
    constant Ptq1S20Multi3Params& p  [[buffer(7)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 8u;
    if (b0 >= p.B) return;
    const uint tg0 = (p.N0 + 63u) >> 6u;
    const uint tg1 = (p.N1 + 63u) >> 6u;
    uint n0 = 0u, N = p.N0;
    device const uchar* W = W0;
    device float* C = C0;
    if (tgid.x < tg0) {
        n0 = tgid.x * 64u;
    } else if (tgid.x < tg0 + tg1) {
        n0 = (tgid.x - tg0) * 64u; N = p.N1; W = W1; C = C1;
    } else if (p.n_outs >= 3u) {
        n0 = (tgid.x - tg0 - tg1) * 64u; N = p.N2; W = W2; C = C2;
    } else {
        return;
    }
    if (n0 >= N) return;
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    s20_init_tglut(tid, lut4, lut1);
    threadgroup half sA[8][64];
    threadgroup half sW[64][64];
    s20_gemm_8x64_core(Af, W, C, p.B, N, p.K, p.nb, b0, n0, tid, sg, lut4, lut1, sA, sW);
}

/* 3. Stage XX 16x64 K64-Split Pre-Transposed TG-LUT + Fused F32->F16 AMX GEMM (12.5 KiB = 2x occ, B in [9..16]). */
kernel void kont_msl_ptq1_amx_16x64_k64_f32(
    device const float*      Af [[buffer(0)]],
    device const uchar*      W  [[buffer(1)]],
    device float*            C  [[buffer(2)]],
    constant Ptq1S20Params&  p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 16u, n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    s20_init_tglut(tid, lut4, lut1);
    threadgroup half sA[16][64];
    threadgroup half sW[64][64];
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint wn = tid >> 1u, wt = tid & 1u;
    const uint ar = tid >> 3u, ac = (tid & 7u) * 8u;
    const bool valid_a = (b0 + ar < p.B);
    const bool valid_w = (n0 + wn < p.N);
    device const uchar* wr = W + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const float* arow = Af + ulong(min(b0 + ar, p.B - 1u)) * ulong(p.K);
    const uint sm = (sg >> 1u) * 8u, sn = (sg & 1u) * 32u;
    simdgroup_float8x8 acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint ib = 0u; ib < nb; ++ib) {
        const uint k0 = ib << 7u;
        device const uchar* bp = wr + ulong(ib) * 28ul;
        half d = valid_w ? *(device const half*)(bp + 26u) : 0.0h;
        uint2 saved_q = uint2(0);

        device const float4* ap0 = (device const float4*)(arow + k0 + ac);
        threadgroup half4* dp = (threadgroup half4*)(&sA[ar][ac]);
        if (valid_a) { dp[0] = half4(ap0[0]); dp[1] = half4(ap0[1]); } else { dp[0] = 0; dp[1] = 0; }
        if (valid_w) s20_unpack_k64_half0(bp, d, sW, wn, wt, lut4, saved_q);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sW[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1, mb2, mb3;
            simdgroup_load(ma,  &sA[sm][kk], 64ul);
            simdgroup_load(mb0, &sW[kk][sn +  0u], 64ul); simdgroup_load(mb1, &sW[kk][sn +  8u], 64ul);
            simdgroup_load(mb2, &sW[kk][sn + 16u], 64ul); simdgroup_load(mb3, &sW[kk][sn + 24u], 64ul);
            simdgroup_multiply_accumulate(acc0, ma, mb0, acc0); simdgroup_multiply_accumulate(acc1, ma, mb1, acc1);
            simdgroup_multiply_accumulate(acc2, ma, mb2, acc2); simdgroup_multiply_accumulate(acc3, ma, mb3, acc3);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        device const float4* ap1 = (device const float4*)(arow + k0 + 64u + ac);
        if (valid_a) { dp[0] = half4(ap1[0]); dp[1] = half4(ap1[1]); } else { dp[0] = 0; dp[1] = 0; }
        if (valid_w) s20_unpack_k64_half1(bp, d, sW, wn, wt, lut4, lut1, saved_q);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sW[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1, mb2, mb3;
            simdgroup_load(ma,  &sA[sm][kk], 64ul);
            simdgroup_load(mb0, &sW[kk][sn +  0u], 64ul); simdgroup_load(mb1, &sW[kk][sn +  8u], 64ul);
            simdgroup_load(mb2, &sW[kk][sn + 16u], 64ul); simdgroup_load(mb3, &sW[kk][sn + 24u], 64ul);
            simdgroup_multiply_accumulate(acc0, ma, mb0, acc0); simdgroup_multiply_accumulate(acc1, ma, mb1, acc1);
            simdgroup_multiply_accumulate(acc2, ma, mb2, acc2); simdgroup_multiply_accumulate(acc3, ma, mb3, acc3);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (b0 + 16u <= p.B && n0 + 64u <= p.N) {
        simdgroup_store(acc0, C + ulong(b0 + sm) * ulong(p.N) + ulong(n0 + sn +  0u), ulong(p.N));
        simdgroup_store(acc1, C + ulong(b0 + sm) * ulong(p.N) + ulong(n0 + sn +  8u), ulong(p.N));
        simdgroup_store(acc2, C + ulong(b0 + sm) * ulong(p.N) + ulong(n0 + sn + 16u), ulong(p.N));
        simdgroup_store(acc3, C + ulong(b0 + sm) * ulong(p.N) + ulong(n0 + sn + 24u), ulong(p.N));
    } else {
        threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
        simdgroup_store(acc0, sOut + sm * 64u + sn +  0u, 64ul);
        simdgroup_store(acc1, sOut + sm * 64u + sn +  8u, 64ul);
        simdgroup_store(acc2, sOut + sm * 64u + sn + 16u, 64ul);
        simdgroup_store(acc3, sOut + sm * 64u + sn + 24u, 64ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 16u * 64u; idx += 128u) {
            uint r = idx >> 6u, c = idx & 63u;
            if (b0 + r < p.B && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[idx];
        }
    }
}

/* 4. Stage XX 32x64 K64-Split Pre-Transposed TG-LUT + Fused F32->F16 AMX GEMM (14.5 KiB = 2x occ, B >= 17). */
kernel void kont_msl_ptq1_amx_32x64_k64_f32(
    device const float*      Af [[buffer(0)]],
    device const uchar*      W  [[buffer(1)]],
    device float*            C  [[buffer(2)]],
    constant Ptq1S20Params&  p  [[buffer(3)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 32u, n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    s20_init_tglut(tid, lut4, lut1);
    threadgroup half sA[32][64];
    threadgroup half sW[64][64];
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint wn = tid >> 1u, wt = tid & 1u;
    const uint ar = tid >> 2u, ac = (tid & 3u) * 16u;
    const bool valid_a = (b0 + ar < p.B);
    const bool valid_w = (n0 + wn < p.N);
    device const uchar* wr = W + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const float* arow = Af + ulong(min(b0 + ar, p.B - 1u)) * ulong(p.K);
    const uint sm = (sg >> 1u) * 16u, sn = (sg & 1u) * 32u;
    simdgroup_float8x8 acc[2][4];
    #pragma unroll
    for (uint i = 0u; i < 2u; ++i)
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j) acc[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    for (uint ib = 0u; ib < nb; ++ib) {
        const uint k0 = ib << 7u;
        device const uchar* bp = wr + ulong(ib) * 28ul;
        half d = valid_w ? *(device const half*)(bp + 26u) : 0.0h;
        uint2 saved_q = uint2(0);

        device const float4* ap0 = (device const float4*)(arow + k0 + ac);
        threadgroup half4* dp = (threadgroup half4*)(&sA[ar][ac]);
        if (valid_a) { dp[0]=half4(ap0[0]); dp[1]=half4(ap0[1]); dp[2]=half4(ap0[2]); dp[3]=half4(ap0[3]); }
        else         { dp[0]=0; dp[1]=0; dp[2]=0; dp[3]=0; }
        if (valid_w) s20_unpack_k64_half0(bp, d, sW, wn, wt, lut4, saved_q);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sW[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma0, ma1, mb0, mb1, mb2, mb3;
            simdgroup_load(ma0, &sA[sm + 0u][kk], 64ul); simdgroup_load(ma1, &sA[sm + 8u][kk], 64ul);
            simdgroup_load(mb0, &sW[kk][sn +  0u], 64ul); simdgroup_load(mb1, &sW[kk][sn +  8u], 64ul);
            simdgroup_load(mb2, &sW[kk][sn + 16u], 64ul); simdgroup_load(mb3, &sW[kk][sn + 24u], 64ul);
            simdgroup_multiply_accumulate(acc[0][0], ma0, mb0, acc[0][0]); simdgroup_multiply_accumulate(acc[0][1], ma0, mb1, acc[0][1]);
            simdgroup_multiply_accumulate(acc[0][2], ma0, mb2, acc[0][2]); simdgroup_multiply_accumulate(acc[0][3], ma0, mb3, acc[0][3]);
            simdgroup_multiply_accumulate(acc[1][0], ma1, mb0, acc[1][0]); simdgroup_multiply_accumulate(acc[1][1], ma1, mb1, acc[1][1]);
            simdgroup_multiply_accumulate(acc[1][2], ma1, mb2, acc[1][2]); simdgroup_multiply_accumulate(acc[1][3], ma1, mb3, acc[1][3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        device const float4* ap1 = (device const float4*)(arow + k0 + 64u + ac);
        if (valid_a) { dp[0]=half4(ap1[0]); dp[1]=half4(ap1[1]); dp[2]=half4(ap1[2]); dp[3]=half4(ap1[3]); }
        else         { dp[0]=0; dp[1]=0; dp[2]=0; dp[3]=0; }
        if (valid_w) s20_unpack_k64_half1(bp, d, sW, wn, wt, lut4, lut1, saved_q);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sW[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma0, ma1, mb0, mb1, mb2, mb3;
            simdgroup_load(ma0, &sA[sm + 0u][kk], 64ul); simdgroup_load(ma1, &sA[sm + 8u][kk], 64ul);
            simdgroup_load(mb0, &sW[kk][sn +  0u], 64ul); simdgroup_load(mb1, &sW[kk][sn +  8u], 64ul);
            simdgroup_load(mb2, &sW[kk][sn + 16u], 64ul); simdgroup_load(mb3, &sW[kk][sn + 24u], 64ul);
            simdgroup_multiply_accumulate(acc[0][0], ma0, mb0, acc[0][0]); simdgroup_multiply_accumulate(acc[0][1], ma0, mb1, acc[0][1]);
            simdgroup_multiply_accumulate(acc[0][2], ma0, mb2, acc[0][2]); simdgroup_multiply_accumulate(acc[0][3], ma0, mb3, acc[0][3]);
            simdgroup_multiply_accumulate(acc[1][0], ma1, mb0, acc[1][0]); simdgroup_multiply_accumulate(acc[1][1], ma1, mb1, acc[1][1]);
            simdgroup_multiply_accumulate(acc[1][2], ma1, mb2, acc[1][2]); simdgroup_multiply_accumulate(acc[1][3], ma1, mb3, acc[1][3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    if (b0 + 32u <= p.B && n0 + 64u <= p.N) {
        #pragma unroll
        for (uint i = 0u; i < 2u; ++i)
            #pragma unroll
            for (uint j = 0u; j < 4u; ++j)
                simdgroup_store(acc[i][j], C + ulong(b0 + sm + i * 8u) * ulong(p.N) + ulong(n0 + sn + j * 8u), ulong(p.N));
    } else {
        threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
        #pragma unroll
        for (uint i = 0u; i < 2u; ++i)
            #pragma unroll
            for (uint j = 0u; j < 4u; ++j)
                simdgroup_store(acc[i][j], sOut + (sm + i * 8u) * 64u + (sn + j * 8u), 64ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 32u * 64u; idx += 128u) {
            uint r = idx >> 6u, c = idx & 63u;
            if (b0 + r < p.B && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[idx];
        }
    }
}

/* 5. Stage XX-A.2 16x64 K64-Split TG-LUT Shared-sW Fused SwiGLU (+ UpBias, 12.5 KiB = 2x occ, B in [9..16]). */
kernel void kont_msl_ptq1_amx_swiglu_16x64_k64_f32(
    device const float*      Af     [[buffer(0)]],
    device const uchar*      Wg     [[buffer(1)]],
    device const uchar*      Wu     [[buffer(2)]],
    device float*            C      [[buffer(3)]],
    constant Ptq1S20Params&  p      [[buffer(4)]],
    device const float*      UpBias [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 16u, n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    s20_init_tglut(tid, lut4, lut1);
    threadgroup half sA[16][64];
    threadgroup union { half w[64][64]; struct { float g[1024]; float u[1024]; } out; } sm;
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint wn = tid >> 1u, wt = tid & 1u;
    const uint ar = tid >> 3u, ac = (tid & 7u) * 8u;
    const bool valid_a = (b0 + ar < p.B), valid_w = (n0 + wn < p.N);
    device const uchar* wgr = Wg + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const uchar* wur = Wu + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const float* arow = Af + ulong(min(b0 + ar, p.B - 1u)) * ulong(p.K);
    const uint sm_m = (sg >> 1u) * 8u, sm_n = (sg & 1u) * 32u;
    simdgroup_float8x8 ag[4], au[4];
    #pragma unroll
    for (uint j = 0u; j < 4u; ++j) {
        ag[j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        au[j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    }

    for (uint ib = 0u; ib < nb; ++ib) {
        const uint k0 = ib << 7u;
        device const uchar* bpg = wgr + ulong(ib) * 28ul;
        device const uchar* bpu = wur + ulong(ib) * 28ul;
        half dg = valid_w ? *(device const half*)(bpg + 26u) : 0.0h;
        half du = valid_w ? *(device const half*)(bpu + 26u) : 0.0h;
        uint2 qg = uint2(0), qu = uint2(0);

        device const float4* ap0 = (device const float4*)(arow + k0 + ac);
        threadgroup half4* dp = (threadgroup half4*)(&sA[ar][ac]);
        if (valid_a) { dp[0] = half4(ap0[0]); dp[1] = half4(ap0[1]); } else { dp[0] = 0; dp[1] = 0; }
        if (valid_w) s20_unpack_k64_half0(bpg, dg, sm.w, wn, wt, lut4, qg);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sm.w[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1, mb2, mb3;
            simdgroup_load(ma, &sA[sm_m][kk], 64ul);
            simdgroup_load(mb0, &sm.w[kk][sm_n+0u], 64ul); simdgroup_load(mb1, &sm.w[kk][sm_n+8u], 64ul);
            simdgroup_load(mb2, &sm.w[kk][sm_n+16u], 64ul); simdgroup_load(mb3, &sm.w[kk][sm_n+24u], 64ul);
            simdgroup_multiply_accumulate(ag[0], ma, mb0, ag[0]); simdgroup_multiply_accumulate(ag[1], ma, mb1, ag[1]);
            simdgroup_multiply_accumulate(ag[2], ma, mb2, ag[2]); simdgroup_multiply_accumulate(ag[3], ma, mb3, ag[3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (valid_w) s20_unpack_k64_half0(bpu, du, sm.w, wn, wt, lut4, qu);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sm.w[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1, mb2, mb3;
            simdgroup_load(ma, &sA[sm_m][kk], 64ul);
            simdgroup_load(mb0, &sm.w[kk][sm_n+0u], 64ul); simdgroup_load(mb1, &sm.w[kk][sm_n+8u], 64ul);
            simdgroup_load(mb2, &sm.w[kk][sm_n+16u], 64ul); simdgroup_load(mb3, &sm.w[kk][sm_n+24u], 64ul);
            simdgroup_multiply_accumulate(au[0], ma, mb0, au[0]); simdgroup_multiply_accumulate(au[1], ma, mb1, au[1]);
            simdgroup_multiply_accumulate(au[2], ma, mb2, au[2]); simdgroup_multiply_accumulate(au[3], ma, mb3, au[3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        device const float4* ap1 = (device const float4*)(arow + k0 + 64u + ac);
        if (valid_a) { dp[0] = half4(ap1[0]); dp[1] = half4(ap1[1]); } else { dp[0] = 0; dp[1] = 0; }
        if (valid_w) s20_unpack_k64_half1(bpg, dg, sm.w, wn, wt, lut4, lut1, qg);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sm.w[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1, mb2, mb3;
            simdgroup_load(ma, &sA[sm_m][kk], 64ul);
            simdgroup_load(mb0, &sm.w[kk][sm_n+0u], 64ul); simdgroup_load(mb1, &sm.w[kk][sm_n+8u], 64ul);
            simdgroup_load(mb2, &sm.w[kk][sm_n+16u], 64ul); simdgroup_load(mb3, &sm.w[kk][sm_n+24u], 64ul);
            simdgroup_multiply_accumulate(ag[0], ma, mb0, ag[0]); simdgroup_multiply_accumulate(ag[1], ma, mb1, ag[1]);
            simdgroup_multiply_accumulate(ag[2], ma, mb2, ag[2]); simdgroup_multiply_accumulate(ag[3], ma, mb3, ag[3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (valid_w) s20_unpack_k64_half1(bpu, du, sm.w, wn, wt, lut4, lut1, qu);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sm.w[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma, mb0, mb1, mb2, mb3;
            simdgroup_load(ma, &sA[sm_m][kk], 64ul);
            simdgroup_load(mb0, &sm.w[kk][sm_n+0u], 64ul); simdgroup_load(mb1, &sm.w[kk][sm_n+8u], 64ul);
            simdgroup_load(mb2, &sm.w[kk][sm_n+16u], 64ul); simdgroup_load(mb3, &sm.w[kk][sm_n+24u], 64ul);
            simdgroup_multiply_accumulate(au[0], ma, mb0, au[0]); simdgroup_multiply_accumulate(au[1], ma, mb1, au[1]);
            simdgroup_multiply_accumulate(au[2], ma, mb2, au[2]); simdgroup_multiply_accumulate(au[3], ma, mb3, au[3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    const bool has_ub = (p.sc_off_h != 0ul);
    #pragma unroll
    for (uint j = 0u; j < 4u; ++j) {
        simdgroup_store(ag[j], sm.out.g + sm_m * 64u + sm_n + j * 8u, 64ul);
        simdgroup_store(au[j], sm.out.u + sm_m * 64u + sm_n + j * 8u, 64ul);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for (uint idx = tid; idx < 1024u; idx += 128u) {
        uint r = idx >> 6u, c = idx & 63u;
        if (b0 + r < p.B && n0 + c < p.N) {
            ulong co = ulong(b0 + r) * ulong(p.N) + ulong(n0 + c);
            float gv = sm.out.g[idx], uv = sm.out.u[idx];
            if (has_ub) uv += UpBias[co];
            C[co] = (gv / (1.0f + exp(-gv))) * uv;
        }
    }
}

/* 6. Stage XX 32x64 K64-Split TG-LUT Shared-sW Staged-sA Fused SwiGLU (+ UpBias, 14.5 KiB = 2x occ, B >= 17). */
kernel void kont_msl_ptq1_amx_swiglu_32x64_k64_f32(
    device const float*      Af     [[buffer(0)]],
    device const uchar*      Wg     [[buffer(1)]],
    device const uchar*      Wu     [[buffer(2)]],
    device float*            C      [[buffer(3)]],
    constant Ptq1S20Params&  p      [[buffer(4)]],
    device const float*      UpBias [[buffer(5)]],
    uint3 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    const uint b0 = tgid.y * 32u, n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;
    threadgroup half4 lut4[256];
    threadgroup half  lut1[256];
    s20_init_tglut(tid, lut4, lut1);
    threadgroup half sA[32][64];
    threadgroup union { half w[64][64]; struct { float g[1024]; float u[1024]; } out; } sm;
    const uint nb = p.nb;
    const ulong row_bytes = ulong(nb) * 28ul;
    const uint wn = tid >> 1u, wt = tid & 1u;
    const uint ar = tid >> 2u, ac = (tid & 3u) * 16u;
    const bool valid_a = (b0 + ar < p.B), valid_w = (n0 + wn < p.N);
    device const uchar* wgr = Wg + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const uchar* wur = Wu + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const float* arow = Af + ulong(min(b0 + ar, p.B - 1u)) * ulong(p.K);
    const uint sm_m = (sg >> 1u) * 16u, sm_n = (sg & 1u) * 32u;
    simdgroup_float8x8 ag[2][4], au[2][4];
    #pragma unroll
    for (uint i = 0u; i < 2u; ++i)
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j) {
            ag[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
            au[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        }

    for (uint ib = 0u; ib < nb; ++ib) {
        const uint k0 = ib << 7u;
        device const uchar* bpg = wgr + ulong(ib) * 28ul;
        device const uchar* bpu = wur + ulong(ib) * 28ul;
        half dg = valid_w ? *(device const half*)(bpg + 26u) : 0.0h;
        half du = valid_w ? *(device const half*)(bpu + 26u) : 0.0h;
        uint2 qg = uint2(0), qu = uint2(0);

        device const float4* ap0 = (device const float4*)(arow + k0 + ac);
        threadgroup half4* dp = (threadgroup half4*)(&sA[ar][ac]);
        if (valid_a) { dp[0]=half4(ap0[0]); dp[1]=half4(ap0[1]); dp[2]=half4(ap0[2]); dp[3]=half4(ap0[3]); }
        else         { dp[0]=0; dp[1]=0; dp[2]=0; dp[3]=0; }
        if (valid_w) s20_unpack_k64_half0(bpg, dg, sm.w, wn, wt, lut4, qg);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sm.w[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma0, ma1, mb0, mb1, mb2, mb3;
            simdgroup_load(ma0, &sA[sm_m + 0u][kk], 64ul); simdgroup_load(ma1, &sA[sm_m + 8u][kk], 64ul);
            simdgroup_load(mb0, &sm.w[kk][sm_n+0u], 64ul); simdgroup_load(mb1, &sm.w[kk][sm_n+8u], 64ul);
            simdgroup_load(mb2, &sm.w[kk][sm_n+16u], 64ul); simdgroup_load(mb3, &sm.w[kk][sm_n+24u], 64ul);
            simdgroup_multiply_accumulate(ag[0][0], ma0, mb0, ag[0][0]); simdgroup_multiply_accumulate(ag[0][1], ma0, mb1, ag[0][1]);
            simdgroup_multiply_accumulate(ag[0][2], ma0, mb2, ag[0][2]); simdgroup_multiply_accumulate(ag[0][3], ma0, mb3, ag[0][3]);
            simdgroup_multiply_accumulate(ag[1][0], ma1, mb0, ag[1][0]); simdgroup_multiply_accumulate(ag[1][1], ma1, mb1, ag[1][1]);
            simdgroup_multiply_accumulate(ag[1][2], ma1, mb2, ag[1][2]); simdgroup_multiply_accumulate(ag[1][3], ma1, mb3, ag[1][3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (valid_w) s20_unpack_k64_half0(bpu, du, sm.w, wn, wt, lut4, qu);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sm.w[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma0, ma1, mb0, mb1, mb2, mb3;
            simdgroup_load(ma0, &sA[sm_m + 0u][kk], 64ul); simdgroup_load(ma1, &sA[sm_m + 8u][kk], 64ul);
            simdgroup_load(mb0, &sm.w[kk][sm_n+0u], 64ul); simdgroup_load(mb1, &sm.w[kk][sm_n+8u], 64ul);
            simdgroup_load(mb2, &sm.w[kk][sm_n+16u], 64ul); simdgroup_load(mb3, &sm.w[kk][sm_n+24u], 64ul);
            simdgroup_multiply_accumulate(au[0][0], ma0, mb0, au[0][0]); simdgroup_multiply_accumulate(au[0][1], ma0, mb1, au[0][1]);
            simdgroup_multiply_accumulate(au[0][2], ma0, mb2, au[0][2]); simdgroup_multiply_accumulate(au[0][3], ma0, mb3, au[0][3]);
            simdgroup_multiply_accumulate(au[1][0], ma1, mb0, au[1][0]); simdgroup_multiply_accumulate(au[1][1], ma1, mb1, au[1][1]);
            simdgroup_multiply_accumulate(au[1][2], ma1, mb2, au[1][2]); simdgroup_multiply_accumulate(au[1][3], ma1, mb3, au[1][3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        device const float4* ap1 = (device const float4*)(arow + k0 + 64u + ac);
        if (valid_a) { dp[0]=half4(ap1[0]); dp[1]=half4(ap1[1]); dp[2]=half4(ap1[2]); dp[3]=half4(ap1[3]); }
        else         { dp[0]=0; dp[1]=0; dp[2]=0; dp[3]=0; }
        if (valid_w) s20_unpack_k64_half1(bpg, dg, sm.w, wn, wt, lut4, lut1, qg);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sm.w[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma0, ma1, mb0, mb1, mb2, mb3;
            simdgroup_load(ma0, &sA[sm_m + 0u][kk], 64ul); simdgroup_load(ma1, &sA[sm_m + 8u][kk], 64ul);
            simdgroup_load(mb0, &sm.w[kk][sm_n+0u], 64ul); simdgroup_load(mb1, &sm.w[kk][sm_n+8u], 64ul);
            simdgroup_load(mb2, &sm.w[kk][sm_n+16u], 64ul); simdgroup_load(mb3, &sm.w[kk][sm_n+24u], 64ul);
            simdgroup_multiply_accumulate(ag[0][0], ma0, mb0, ag[0][0]); simdgroup_multiply_accumulate(ag[0][1], ma0, mb1, ag[0][1]);
            simdgroup_multiply_accumulate(ag[0][2], ma0, mb2, ag[0][2]); simdgroup_multiply_accumulate(ag[0][3], ma0, mb3, ag[0][3]);
            simdgroup_multiply_accumulate(ag[1][0], ma1, mb0, ag[1][0]); simdgroup_multiply_accumulate(ag[1][1], ma1, mb1, ag[1][1]);
            simdgroup_multiply_accumulate(ag[1][2], ma1, mb2, ag[1][2]); simdgroup_multiply_accumulate(ag[1][3], ma1, mb3, ag[1][3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (valid_w) s20_unpack_k64_half1(bpu, du, sm.w, wn, wt, lut4, lut1, qu);
        else for (uint k = wt * 32u; k < (wt + 1u) * 32u; ++k) sm.w[k][wn] = 0.0h;
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint kk = 0u; kk < 64u; kk += 8u) {
            simdgroup_half8x8 ma0, ma1, mb0, mb1, mb2, mb3;
            simdgroup_load(ma0, &sA[sm_m + 0u][kk], 64ul); simdgroup_load(ma1, &sA[sm_m + 8u][kk], 64ul);
            simdgroup_load(mb0, &sm.w[kk][sm_n+0u], 64ul); simdgroup_load(mb1, &sm.w[kk][sm_n+8u], 64ul);
            simdgroup_load(mb2, &sm.w[kk][sm_n+16u], 64ul); simdgroup_load(mb3, &sm.w[kk][sm_n+24u], 64ul);
            simdgroup_multiply_accumulate(au[0][0], ma0, mb0, au[0][0]); simdgroup_multiply_accumulate(au[0][1], ma0, mb1, au[0][1]);
            simdgroup_multiply_accumulate(au[0][2], ma0, mb2, au[0][2]); simdgroup_multiply_accumulate(au[0][3], ma0, mb3, au[0][3]);
            simdgroup_multiply_accumulate(au[1][0], ma1, mb0, au[1][0]); simdgroup_multiply_accumulate(au[1][1], ma1, mb1, au[1][1]);
            simdgroup_multiply_accumulate(au[1][2], ma1, mb2, au[1][2]); simdgroup_multiply_accumulate(au[1][3], ma1, mb3, au[1][3]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    const bool has_ub = (p.sc_off_h != 0ul);
    for (uint half_m = 0u; half_m < 2u; ++half_m) {
        if ((sg >> 1u) == half_m) {
            #pragma unroll
            for (uint i = 0u; i < 2u; ++i)
                #pragma unroll
                for (uint j = 0u; j < 4u; ++j) {
                    simdgroup_store(ag[i][j], sm.out.g + (i * 8u) * 64u + (sm_n + j * 8u), 64ul);
                    simdgroup_store(au[i][j], sm.out.u + (i * 8u) * 64u + (sm_n + j * 8u), 64ul);
                }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 1024u; idx += 128u) {
            uint r = half_m * 16u + (idx >> 6u), c = idx & 63u;
            if (b0 + r < p.B && n0 + c < p.N) {
                ulong co = ulong(b0 + r) * ulong(p.N) + ulong(n0 + c);
                float gv = sm.out.g[idx], uv = sm.out.u[idx];
                if (has_ub) uv += UpBias[co];
                C[co] = (gv / (1.0f + exp(-gv))) * uv;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}
)";

#endif /* KONTINUUM_SHADERS_PTQ1_S20_PRETRANS_H */
