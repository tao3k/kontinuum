/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Byte-Owning BK=128 FastCommodity AMX Prefill Microkernels
 * (`16x64` = 20 KB union SRAM, `64x64` = 32 KB union SRAM, `64x64_dirA` = 16 KB
 * Direct-A_f16 SRAM) split from `shaders_ptq1_fast.h`.
 */

#ifndef KONTINUUM_SHADERS_PTQ1_AMX_H
#define KONTINUUM_SHADERS_PTQ1_AMX_H

static NSString *const kKontinuumMslPtq1AmxPart = @R"(
/* =========================================================================
 * 2. ADR-0038 FastCommodity Byte-Owning BK=128 AMX Half Prefill Kernels
 *    (`deterministic_gemm == 0` ONLY; strictly fail-closed under `Audit0ULP`)
 *    - Zero extra weight RAM, 1x byte read per PTQ1_0 block (zero 5x reload).
 *    - Union TG SRAM (`16x64`: 20 KB, `64x64`: 32 KB) provides zero-overhead
 *      direct `simdgroup_store` on interior tiles AND zero-OOB staging on
 *      arbitrary unaligned `(B, N)` boundary tiles.
 * ========================================================================= */

union KontPtq1Amx8x16Smem {
    struct { half sW[16][128]; half sA[8][128]; } ab;
    float sOut[8][16];
};

union KontPtq1Amx16x64Smem {
    struct { half sW[64][128]; half sA[16][128]; } ab;
    float sOut[16][64];
};

union KontPtq1Amx64x64Smem {
    struct { half sW[64][128]; half sA[64][128]; } ab;
    float sOut[64][64];
};

static inline void kont_ptq1_unpack_5trits_u16(uchar byte, half d, threadgroup half* dst, uint base, uint stride) {
    ushort v  = byte;
    ushort q1 = (v * 3u)   >> 8u; dst[base + 0u * stride] = half(short(q1) - 1) * d;
    ushort q2 = (v * 9u)   >> 8u; dst[base + 1u * stride] = half(short(q2 - 3u * q1) - 1) * d;
    ushort q3 = (v * 27u)  >> 8u; dst[base + 2u * stride] = half(short(q3 - 3u * q2) - 1) * d;
    ushort q4 = (v * 81u)  >> 8u; dst[base + 3u * stride] = half(short(q4 - 3u * q3) - 1) * d;
    ushort q5 = (v * 243u) >> 8u; dst[base + 4u * stride] = half(short(q5 - 3u * q4) - 1) * d;
}

static inline void kont_ptq1_unpack_5trits_f32(uchar byte, half d, threadgroup half* dst, uint base, uint stride) {
    float u  = float(byte) * (1.0f / 256.0f);
    float g1 = floor(  3.0f * u); dst[base + 0u * stride] = half(g1 - 1.0f) * d;
    float g2 = floor(  9.0f * u); dst[base + 1u * stride] = half(g2 - 3.0f * g1 - 1.0f) * d;
    float g3 = floor( 27.0f * u); dst[base + 2u * stride] = half(g3 - 3.0f * g2 - 1.0f) * d;
    float g4 = floor( 81.0f * u); dst[base + 3u * stride] = half(g4 - 3.0f * g3 - 1.0f) * d;
    float g5 = floor(243.0f * u); dst[base + 4u * stride] = half(g5 - 3.0f * g4 - 1.0f) * d;
}

static inline void kont_ptq1_unpack_row_f32_4w(device const uchar* bp, threadgroup half* row_w, uint wt) {
    half d = *(device const half*)(bp + 26u);
    #pragma unroll
    for (uint j = 0u; j < 4u; ++j) kont_ptq1_unpack_5trits_f32(bp[wt * 4u + j], d, row_w, wt * 4u + j, 16u);
    #pragma unroll
    for (uint j = 0u; j < 2u; ++j) kont_ptq1_unpack_5trits_f32(bp[16u + wt * 2u + j], d, row_w, 80u + wt * 2u + j, 8u);
    const float p3[4] = { 1.0f, 3.0f, 9.0f, 27.0f };
    float p0 = p3[wt];
    float u0 = float(bp[24u]) * (1.0f / 256.0f);
    float u1 = float(bp[25u]) * (1.0f / 256.0f);
    row_w[120u + wt * 2u + 0u] = half(floor(3.0f * p0 * u0) - 3.0f * floor(p0 * u0) - 1.0f) * d;
    row_w[120u + wt * 2u + 1u] = half(floor(3.0f * p0 * u1) - 3.0f * floor(p0 * u1) - 1.0f) * d;
}

template <bool CheckB>
static inline void kont_ptq1_store_64x64(thread simdgroup_float8x8 (&acc)[2][4],
                                         threadgroup float (&sOut)[64][64],
                                         device float* C, constant Q4GemmParams& p,
                                         uint b0, uint n0, uint sg_m, uint sg_n, uint tid) {
    if ((!CheckB || b0 + 64u <= p.B) && n0 + 64u <= p.N) {
        #pragma unroll
        for (uint mi = 0u; mi < 2u; ++mi)
            #pragma unroll
            for (uint ni = 0u; ni < 4u; ++ni)
                simdgroup_store(acc[mi][ni],
                                C + ulong(b0 + sg_m * 16u + mi * 8u) * ulong(p.N) + ulong(n0 + sg_n * 32u + ni * 8u),
                                ulong(p.N));
    } else {
        #pragma unroll
        for (uint mi = 0u; mi < 2u; ++mi)
            #pragma unroll
            for (uint ni = 0u; ni < 4u; ++ni)
                simdgroup_store(acc[mi][ni], &sOut[sg_m * 16u + mi * 8u][sg_n * 32u + ni * 8u], 64ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 64u * 64u; idx += 256u) {
            uint r = idx >> 6u, c = idx & 63u;
            if ((!CheckB || b0 + r < p.B) && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = sOut[r][c];
        }
    }
}

/* High-occupancy 6 KB TG SRAM, 1-simdgroup (32 threads, zero cross-warp barrier)
 * BK=128 AMX small-batch microkernel (`B = 2..8`) with pure 16-bit integer
 * `(v * 3^k) >> 8` ternary unpacking (exact identity for all v in 0..255). */
kernel void kont_msl_ptq1_amx_half_8x16(
    device const float*    A [[buffer(0)]],
    device const uchar*    W [[buffer(1)]],
    device float*          C [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 16u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup KontPtq1Amx8x16Smem smem;
    simdgroup_float8x8 acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint nb = p.K >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    uint wn = tid >> 1u; /* 0..15 weight rows */
    uint wt = tid &  1u; /* 0..1 sub-workers/row (64 weights each) */
    uint gn = min(n0 + wn, p.N - 1u);
    device const uchar* wrow = W + ulong(gn) * row_bytes;

    uint ar = tid >> 2u; /* 0..7 batch rows */
    uint ac = (tid & 3u) * 32u;
    uint gb = min(b0 + ar, p.B - 1u);
    bool a_valid = (b0 + ar < p.B);

    for (uint ib = 0u; ib < nb; ++ib) {
        uint k0 = ib << 7u;
        {
            device const float4* ap = (device const float4*)(A + ulong(gb) * ulong(p.K) + ulong(k0 + ac));
            #pragma unroll
            for (uint q = 0u; q < 8u; ++q) {
                float4 v = a_valid ? clamp(ap[q], float4(-65504.0f), float4(65504.0f)) : float4(0.0f);
                smem.ab.sA[ar][ac + q * 4u + 0u] = half(v.x);
                smem.ab.sA[ar][ac + q * 4u + 1u] = half(v.y);
                smem.ab.sA[ar][ac + q * 4u + 2u] = half(v.z);
                smem.ab.sA[ar][ac + q * 4u + 3u] = half(v.w);
            }
        }
        device const uchar* bp = wrow + ulong(ib) * 28ul;
        half d = *(device const half*)(bp + 26u);
        #pragma unroll
        for (uint j = 0u; j < 8u; ++j) kont_ptq1_unpack_5trits_u16(bp[wt * 8u + j], d, &smem.ab.sW[wn][0], wt * 8u + j, 16u);
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j) kont_ptq1_unpack_5trits_u16(bp[16u + wt * 4u + j], d, &smem.ab.sW[wn][0], 80u + wt * 4u + j, 8u);
        {
            ushort v  = bp[24u + wt];
            ushort q1 = (v * 3u)  >> 8u; smem.ab.sW[wn][120u + wt] = half(short(q1) - 1) * d;
            ushort q2 = (v * 9u)  >> 8u; smem.ab.sW[wn][122u + wt] = half(short(q2 - 3u * q1) - 1) * d;
            ushort q3 = (v * 27u) >> 8u; smem.ab.sW[wn][124u + wt] = half(short(q3 - 3u * q2) - 1) * d;
            ushort q4 = (v * 81u) >> 8u; smem.ab.sW[wn][126u + wt] = half(short(q4 - 3u * q3) - 1) * d;
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 amat, w0, w1;
            simdgroup_load(amat, &smem.ab.sA[0][kk], 128ul);
            simdgroup_load(w0,   &smem.ab.sW[0][kk], 128ul, ulong2(0, 0), true);
            simdgroup_load(w1,   &smem.ab.sW[8][kk], 128ul, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc0, amat, w0, acc0);
            simdgroup_multiply_accumulate(acc1, amat, w1, acc1);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (b0 + 8u <= p.B && n0 + 16u <= p.N) {
        simdgroup_store(acc0, C + ulong(b0) * ulong(p.N) + ulong(n0),       ulong(p.N));
        simdgroup_store(acc1, C + ulong(b0) * ulong(p.N) + ulong(n0 + 8u),  ulong(p.N));
    } else {
        simdgroup_store(acc0, &smem.sOut[0][0], 16ul);
        simdgroup_store(acc1, &smem.sOut[0][8], 16ul);
        simdgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 128u; idx += 32u) {
            uint r = idx >> 4u, c = idx & 15u;
            if (b0 + r < p.B && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = smem.sOut[r][c];
        }
    }
}

kernel void kont_msl_ptq1_amx_half_16x64(
    device const float*    A [[buffer(0)]],
    device const uchar*    W [[buffer(1)]],
    device float*          C [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 16u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup KontPtq1Amx16x64Smem smem;
    uint sg_m = sg >> 1u, sg_n = sg & 1u;

    simdgroup_float8x8 acc[4];
    #pragma unroll
    for (uint ni = 0u; ni < 4u; ++ni) acc[ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint nb = p.K >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    uint wn = tid >> 1u, wt = tid & 1u;
    uint gn = min(n0 + wn, p.N - 1u);
    device const uchar* wrow = W + ulong(gn) * row_bytes;

    for (uint ib = 0u; ib < nb; ++ib) {
        uint k0 = ib << 7u;
        {
            uint ar = tid >> 3u, ac = (tid & 7u) * 16u;
            uint gb = min(b0 + ar, p.B - 1u);
            device const float4* ap = (device const float4*)(A + ulong(gb) * ulong(p.K) + ulong(k0 + ac));
            #pragma unroll
            for (uint q = 0u; q < 4u; ++q) {
                float4 v = (b0 + ar < p.B) ? clamp(ap[q], float4(-65504.0f), float4(65504.0f)) : float4(0.0f);
                smem.ab.sA[ar][ac + q * 4u + 0u] = half(v.x);
                smem.ab.sA[ar][ac + q * 4u + 1u] = half(v.y);
                smem.ab.sA[ar][ac + q * 4u + 2u] = half(v.z);
                smem.ab.sA[ar][ac + q * 4u + 3u] = half(v.w);
            }
        }
        device const uchar* bp = wrow + ulong(ib) * 28ul;
        half d = *(device const half*)(bp + 26u);
        #pragma unroll
        for (uint j = 0u; j < 8u; ++j) kont_ptq1_unpack_5trits_f32(bp[wt * 8u + j], d, &smem.ab.sW[wn][0], wt * 8u + j, 16u);
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j) kont_ptq1_unpack_5trits_f32(bp[16u + wt * 4u + j], d, &smem.ab.sW[wn][0], 80u + wt * 4u + j, 8u);
        {
            float u  = float(bp[24u + wt]) * (1.0f / 256.0f);
            float g1 = floor( 3.0f * u); smem.ab.sW[wn][120u + wt] = half(g1 - 1.0f) * d;
            float g2 = floor( 9.0f * u); smem.ab.sW[wn][122u + wt] = half(g2 - 3.0f * g1 - 1.0f) * d;
            float g3 = floor(27.0f * u); smem.ab.sW[wn][124u + wt] = half(g3 - 3.0f * g2 - 1.0f) * d;
            float g4 = floor(81.0f * u); smem.ab.sW[wn][126u + wt] = half(g4 - 3.0f * g3 - 1.0f) * d;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 amat;
            simdgroup_load(amat, &smem.ab.sA[sg_m * 8u][kk], 128ul);
            #pragma unroll
            for (uint ni = 0u; ni < 4u; ++ni) {
                simdgroup_half8x8 wmat;
                simdgroup_load(wmat, &smem.ab.sW[sg_n * 32u + ni * 8u][kk], 128ul, ulong2(0, 0), true);
                simdgroup_multiply_accumulate(acc[ni], amat, wmat, acc[ni]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (b0 + 16u <= p.B && n0 + 64u <= p.N) {
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni)
            simdgroup_store(acc[ni], C + ulong(b0 + sg_m * 8u) * ulong(p.N) + ulong(n0 + sg_n * 32u + ni * 8u), ulong(p.N));
    } else {
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni) simdgroup_store(acc[ni], &smem.sOut[sg_m * 8u][sg_n * 32u + ni * 8u], 64ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 16u * 64u; idx += 128u) {
            uint r = idx >> 6u, c = idx & 63u;
            if (b0 + r < p.B && n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = smem.sOut[r][c];
        }
    }
}

kernel void kont_msl_ptq1_amx_half_64x64(
    device const float*    A [[buffer(0)]],
    device const uchar*    W [[buffer(1)]],
    device float*          C [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u, n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup KontPtq1Amx64x64Smem smem;
    uint sg_m = sg >> 1u, sg_n = sg & 1u;

    simdgroup_float8x8 acc[2][4];
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi)
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni)
            acc[mi][ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint nb = p.K >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    uint wn = tid >> 2u, wt = tid & 3u;
    device const uchar* wrow = W + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const float* arow = A + ulong(min(b0 + wn, p.B - 1u)) * ulong(p.K);

    for (uint ib = 0u; ib < nb; ++ib) {
        uint k0 = ib << 7u;
        {
            uint ac = wt * 32u;
            device const float4* ap = (device const float4*)(arow + ulong(k0 + ac));
            #pragma unroll
            for (uint q = 0u; q < 8u; ++q) {
                float4 v = (b0 + wn < p.B) ? clamp(ap[q], float4(-65504.0f), float4(65504.0f)) : float4(0.0f);
                smem.ab.sA[wn][ac + q * 4u + 0u] = half(v.x);
                smem.ab.sA[wn][ac + q * 4u + 1u] = half(v.y);
                smem.ab.sA[wn][ac + q * 4u + 2u] = half(v.z);
                smem.ab.sA[wn][ac + q * 4u + 3u] = half(v.w);
            }
        }
        kont_ptq1_unpack_row_f32_4w(wrow + ulong(ib) * 28ul, &smem.ab.sW[wn][0], wt);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 a0h, a1h;
            simdgroup_load(a0h, &smem.ab.sA[sg_m * 16u + 0u][kk], 128ul);
            simdgroup_load(a1h, &smem.ab.sA[sg_m * 16u + 8u][kk], 128ul);
            #pragma unroll
            for (uint ni = 0u; ni < 4u; ++ni) {
                simdgroup_half8x8 wmat;
                simdgroup_load(wmat, &smem.ab.sW[sg_n * 32u + ni * 8u][kk], 128ul, ulong2(0, 0), true);
                simdgroup_multiply_accumulate(acc[0][ni], a0h, wmat, acc[0][ni]);
                simdgroup_multiply_accumulate(acc[1][ni], a1h, wmat, acc[1][ni]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    kont_ptq1_store_64x64<true>(acc, smem.sOut, C, p, b0, n0, sg_m, sg_n, tid);
}

/* 16.0 KB EXACT TG SRAM Direct-A_f16 64x64 (`2 TGs/core` occupancy, 1.31x-1.36x faster!).
 * Caller guarantees `(B & 63u) == 0u` and `A_f16` holds pre-converted FP16 activations. */
union KontPtq1Amx64x64DirASmem {
    half  sW[64][128];
    float sOut[64][64];
};

kernel void kont_msl_ptq1_amx_half_64x64_dirA(
    device const half*     A_f16 [[buffer(0)]],
    device const uchar*    W     [[buffer(1)]],
    device float*          C     [[buffer(2)]],
    constant Q4GemmParams& p     [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  tid  [[thread_index_in_threadgroup]],
    uint  sg   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u, n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup KontPtq1Amx64x64DirASmem smem;
    uint sg_m = sg >> 1u, sg_n = sg & 1u;

    simdgroup_float8x8 acc[2][4];
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi)
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni)
            acc[mi][ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint nb = p.K >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    uint wn = tid >> 2u, wt = tid & 3u;
    device const uchar* wrow = W + ulong(min(n0 + wn, p.N - 1u)) * row_bytes;
    device const half*  A0   = A_f16 + ulong(b0 + sg_m * 16u + 0u) * ulong(p.K);
    device const half*  A1   = A_f16 + ulong(b0 + sg_m * 16u + 8u) * ulong(p.K);

    for (uint ib = 0u; ib < nb; ++ib) {
        uint k0 = ib << 7u;
        kont_ptq1_unpack_row_f32_4w(wrow + ulong(ib) * 28ul, &smem.sW[wn][0], wt);
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint kk = 0u; kk < 128u; kk += 8u) {
            simdgroup_half8x8 a0h, a1h;
            simdgroup_load(a0h, A0 + ulong(k0 + kk), ulong(p.K));
            simdgroup_load(a1h, A1 + ulong(k0 + kk), ulong(p.K));
            #pragma unroll
            for (uint ni = 0u; ni < 4u; ++ni) {
                simdgroup_half8x8 wmat;
                simdgroup_load(wmat, &smem.sW[sg_n * 32u + ni * 8u][kk], 128ul, ulong2(0, 0), true);
                simdgroup_multiply_accumulate(acc[0][ni], a0h, wmat, acc[0][ni]);
                simdgroup_multiply_accumulate(acc[1][ni], a1h, wmat, acc[1][ni]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    kont_ptq1_store_64x64<false>(acc, smem.sOut, C, p, b0, n0, sg_m, sg_n, tid);
}


)";

#endif /* KONTINUUM_SHADERS_PTQ1_AMX_H */
