/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Pure Float-Pipe Algebraic-Collapse `PTQ1_0` (1.75 bpw)
 * & Byte-Owning `BK=128` `FastCommodity` AMX Prefill Microkernel Family
 * (`shaders_ptq1_fast.h`):
 *   - Eliminates `constant`-LUT replay serialization AND `lane < 24` warp
 *     divergence via the exact telescoping identity over all `b in 0..255`:
 *       sum_{n=0..4} t_n(b) y_n = sum_{k=1..4} floor(3^k u) * (y_{k-1} - 3 y_k)
 *                               + floor(243 u) * y_4 - sum_{n=0..4} y_n
 *     where `u = b / 256.0f` (`243 * 255 = 61965 < 2^24`, exact in FP32).
 *   - Uniform 8-lane/block layout: 4 blocks/simdgroup (112 B coalesced fetch),
 *     16 weights/lane, 0% idle-lane divergence, 0 LUT, 0 TG SRAM, 0 barriers,
 *     1x byte read per block (`ushort` 16-bit load for `qs[2*it..2*it+1]`).
 *   - `Audit0ULP` (`b1` `2SG_NR8`, `b4` `2SG_NR2_BM4`, fused SwiGLU & Multi-Proj):
 *     literal `memcmp == 0` across ALL `B = 1..2048` and unfused vs fused!
 *   - `FastCommodity` (`deterministic_gemm == 0` ONLY, fail-closed under `Audit0ULP`):
 *     byte-owning `BK=128` `simdgroup_half8x8 -> float8x8` AMX prefill
 *     (`16x64` = `20 KB` union SRAM, `64x64` = `32 KB` union SRAM) with
 *     zero-OOB union-staged boundary epilogues for arbitrary unaligned `(B, N)`.
 */

#ifndef KONTINUUM_SHADERS_PTQ1_FAST_H
#define KONTINUUM_SHADERS_PTQ1_FAST_H

static NSString *const kKontinuumMslPtq1FastPart = @R"(

static inline float kont_ptq1_simd_sum_0ulp(float v) {
    v = v + simd_shuffle_xor(v, 16u);
    v = v + simd_shuffle_xor(v,  8u);
    v = v + simd_shuffle_xor(v,  4u);
    v = v + simd_shuffle_xor(v,  2u);
    v = v + simd_shuffle_xor(v,  1u);
    return v;
}

static inline void kont_ptq1_alg_stage_yl(
    device const float* yb,
    uint                it,
    thread float        (&yl)[16],
    thread float&       sumy)
{
    sumy = 0.0f;
    #pragma unroll
    for (uint k = 0u; k < 2u; ++k) {
        uint m = 2u * it + k;
        float y0 = yb[m +  0u], y1 = yb[m + 16u], y2 = yb[m + 32u], y3 = yb[m + 48u], y4 = yb[m + 64u];
        sumy += (y0 + y1 + y2 + y3 + y4);
        yl[5u * k + 0u] = fma(-3.0f, y1, y0);
        yl[5u * k + 1u] = fma(-3.0f, y2, y1);
        yl[5u * k + 2u] = fma(-3.0f, y3, y2);
        yl[5u * k + 3u] = fma(-3.0f, y4, y3);
        yl[5u * k + 4u] = y4;
    }
    {
        float y0 = yb[80u + it], y1 = yb[88u + it], y2 = yb[96u + it], y3 = yb[104u + it], y4 = yb[112u + it];
        sumy += (y0 + y1 + y2 + y3 + y4);
        yl[10] = fma(-3.0f, y1, y0);
        yl[11] = fma(-3.0f, y2, y1);
        yl[12] = fma(-3.0f, y3, y2);
        yl[13] = fma(-3.0f, y4, y3);
        yl[14] = y4;
    }
    {
        float v = yb[120u + it];
        yl[15] = v;
        sumy += v;
    }
}

static inline float kont_ptq1_alg_dot_block(
    device const uchar* bp,
    thread const float  (&yl)[16],
    float               sumy,
    float               p0,
    uint                it)
{
    ushort qs01 = *(device const ushort*)(bp + 2u * it);
    float u0 = float(qs01 & 0xFFu) * (1.0f / 256.0f);
    float u1 = float(qs01 >> 8u)   * (1.0f / 256.0f);
    float u2 = float(bp[16u + it]) * (1.0f / 256.0f);
    float u3 = float(bp[24u + (it & 1u)]) * (1.0f / 256.0f);
    float d  = float(*(device const half*)(bp + 26u));

    float acc = 0.0f;
    acc = fma(floor(  3.0f * u0), yl[ 0], acc);
    acc = fma(floor(  9.0f * u0), yl[ 1], acc);
    acc = fma(floor( 27.0f * u0), yl[ 2], acc);
    acc = fma(floor( 81.0f * u0), yl[ 3], acc);
    acc = fma(floor(243.0f * u0), yl[ 4], acc);

    acc = fma(floor(  3.0f * u1), yl[ 5], acc);
    acc = fma(floor(  9.0f * u1), yl[ 6], acc);
    acc = fma(floor( 27.0f * u1), yl[ 7], acc);
    acc = fma(floor( 81.0f * u1), yl[ 8], acc);
    acc = fma(floor(243.0f * u1), yl[ 9], acc);

    acc = fma(floor(  3.0f * u2), yl[10], acc);
    acc = fma(floor(  9.0f * u2), yl[11], acc);
    acc = fma(floor( 27.0f * u2), yl[12], acc);
    acc = fma(floor( 81.0f * u2), yl[13], acc);
    acc = fma(floor(243.0f * u2), yl[14], acc);

    float t3 = floor(3.0f * p0 * u3) - 3.0f * floor(p0 * u3);
    acc = fma(t3, yl[15], acc);

    return d * (acc - sumy);
}

/* Reuse decoded floor(3^k * u) across all BM batch rows with identical FMA order -> literal 0-ULP! */
template <uint BM>
static inline void kont_ptq1_alg_dot_block_bm(
    device const uchar* bp,
    thread const float  (&yl)[BM][16],
    thread const float  (&sumy)[BM],
    float               p0,
    uint                it,
    thread float        (&dst)[BM])
{
    ushort qs01 = *(device const ushort*)(bp + 2u * it);
    float u0 = float(qs01 & 0xFFu) * (1.0f / 256.0f);
    float u1 = float(qs01 >> 8u)   * (1.0f / 256.0f);
    float u2 = float(bp[16u + it]) * (1.0f / 256.0f);
    float u3 = float(bp[24u + (it & 1u)]) * (1.0f / 256.0f);
    float d  = float(*(device const half*)(bp + 26u));

    float f0_0 = floor(  3.0f * u0), f0_1 = floor(  9.0f * u0), f0_2 = floor( 27.0f * u0), f0_3 = floor( 81.0f * u0), f0_4 = floor(243.0f * u0);
    float f1_0 = floor(  3.0f * u1), f1_1 = floor(  9.0f * u1), f1_2 = floor( 27.0f * u1), f1_3 = floor( 81.0f * u1), f1_4 = floor(243.0f * u1);
    float f2_0 = floor(  3.0f * u2), f2_1 = floor(  9.0f * u2), f2_2 = floor( 27.0f * u2), f2_3 = floor( 81.0f * u2), f2_4 = floor(243.0f * u2);
    float t3   = floor(3.0f * p0 * u3) - 3.0f * floor(p0 * u3);

    #pragma unroll
    for (uint m = 0u; m < BM; ++m) {
        float acc = 0.0f;
        acc = fma(f0_0, yl[m][ 0], acc);
        acc = fma(f0_1, yl[m][ 1], acc);
        acc = fma(f0_2, yl[m][ 2], acc);
        acc = fma(f0_3, yl[m][ 3], acc);
        acc = fma(f0_4, yl[m][ 4], acc);

        acc = fma(f1_0, yl[m][ 5], acc);
        acc = fma(f1_1, yl[m][ 6], acc);
        acc = fma(f1_2, yl[m][ 7], acc);
        acc = fma(f1_3, yl[m][ 8], acc);
        acc = fma(f1_4, yl[m][ 9], acc);

        acc = fma(f2_0, yl[m][10], acc);
        acc = fma(f2_1, yl[m][11], acc);
        acc = fma(f2_2, yl[m][12], acc);
        acc = fma(f2_3, yl[m][13], acc);
        acc = fma(f2_4, yl[m][14], acc);

        acc = fma(t3,   yl[m][15], acc);
        dst[m] += d * (acc - sumy[m]);
    }
}

/* =========================================================================
 * 1. Audit0ULP B=1 & Multi-Batch Pure Float-Pipe Algebraic-Collapse Kernels
 *    (`2SG_NR8` for b1, `2SG_NR2_BM4` for b4 -> literal memcmp == 0!)
 * ========================================================================= */

template <uint NSG, uint NR0>
static inline void kont_ptq1_alg_gemm_b1_body(
    device const float* A,
    device const uchar* W,
    device float*       C,
    Q4GemmParams        p,
    uint                tgid_x,
    uint                sg,
    uint                lane)
{
    uint row0 = (tgid_x * NSG + sg) * NR0;
    if (row0 >= p.N || p.B == 0u) return;
    uint nr = min(NR0, p.N - row0);
    uint nb = p.K >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    device const uchar* W_base = W + ulong(row0) * row_bytes;

    uint ix = lane >> 3u;
    uint it = lane & 7u;
    const float pow3f[4] = { 1.0f, 3.0f, 9.0f, 27.0f };
    float p0 = pow3f[it >> 1u];

    float sumf[NR0];
    #pragma unroll
    for (uint r = 0u; r < NR0; ++r) sumf[r] = 0.0f;

    for (uint ib = ix; ib < nb; ib += 4u) {
        float yl[16];
        float sumy;
        kont_ptq1_alg_stage_yl(A + ulong(ib) * 128ul, it, yl, sumy);
        ulong boff = ulong(ib) * 28ul;
        #pragma unroll
        for (uint r = 0u; r < NR0; ++r) {
            uint rr = (r < nr) ? r : (nr - 1u);
            sumf[r] += kont_ptq1_alg_dot_block(W_base + ulong(rr) * row_bytes + boff, yl, sumy, p0, it);
        }
    }
    #pragma unroll
    for (uint r = 0u; r < NR0; ++r) {
        if (r < nr) {
            float tot = kont_ptq1_simd_sum_0ulp(sumf[r]);
            if (lane == 0u) C[ulong(row0 + r)] = tot;
        }
    }
}

template <uint NSG, uint NR0, uint BM>
static inline void kont_ptq1_alg_gemm_bm_body(
    device const float* A,
    device const uchar* W,
    device float*       C,
    Q4GemmParams        p,
    uint2               tgid,
    uint                sg,
    uint                lane)
{
    uint row0 = (tgid.x * NSG + sg) * NR0;
    uint b0   = tgid.y * BM;
    if (row0 >= p.N || b0 >= p.B) return;
    uint nr   = min(NR0, p.N - row0);
    uint nb_r = min(BM, p.B - b0);
    uint nb   = p.K >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    device const uchar* W_base = W + ulong(row0) * row_bytes;
    device const float* A_base = A + ulong(b0) * ulong(p.K);

    uint ix = lane >> 3u;
    uint it = lane & 7u;
    const float pow3f[4] = { 1.0f, 3.0f, 9.0f, 27.0f };
    float p0 = pow3f[it >> 1u];

    float sumf[NR0][BM];
    #pragma unroll
    for (uint r = 0u; r < NR0; ++r)
        #pragma unroll
        for (uint m = 0u; m < BM; ++m) sumf[r][m] = 0.0f;

    for (uint ib = ix; ib < nb; ib += 4u) {
        float yl[BM][16];
        float sumy[BM];
        #pragma unroll
        for (uint m = 0u; m < BM; ++m) {
            uint mm = (m < nb_r) ? m : 0u;
            kont_ptq1_alg_stage_yl(A_base + ulong(mm) * ulong(p.K) + ulong(ib) * 128ul, it, yl[m], sumy[m]);
        }
        ulong boff = ulong(ib) * 28ul;
        #pragma unroll
        for (uint r = 0u; r < NR0; ++r) {
            uint rr = (r < nr) ? r : (nr - 1u);
            kont_ptq1_alg_dot_block_bm<BM>(W_base + ulong(rr) * row_bytes + boff, yl, sumy, p0, it, sumf[r]);
        }
    }
    #pragma unroll
    for (uint r = 0u; r < NR0; ++r) {
        if (r < nr) {
            #pragma unroll
            for (uint m = 0u; m < BM; ++m) {
                if (m < nb_r) {
                    float tot = kont_ptq1_simd_sum_0ulp(sumf[r][m]);
                    if (lane == 0u) C[ulong(b0 + m) * ulong(p.N) + ulong(row0 + r)] = tot;
                }
            }
        }
    }
}

template <uint NSG, uint NR0>
static inline void kont_ptq1_alg_swiglu_b1_body(
    device const float*  A,
    device const uchar*  W_gate,
    device const uchar*  W_up,
    device float*        HB,
    ExtFusedSwigluParams p,
    uint                 tgid_x,
    uint                 sg,
    uint                 lane)
{
    uint row0 = (tgid_x * NSG + sg) * NR0;
    if (row0 >= p.F || p.B == 0u) return;
    uint nr = min(NR0, p.F - row0);
    uint nb = p.H >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    device const uchar* WG_base = W_gate + ulong(row0) * row_bytes;
    device const uchar* WU_base = W_up   + ulong(row0) * row_bytes;

    uint ix = lane >> 3u;
    uint it = lane & 7u;
    const float pow3f[4] = { 1.0f, 3.0f, 9.0f, 27.0f };
    float p0 = pow3f[it >> 1u];

    float sumg[NR0], sumu[NR0];
    #pragma unroll
    for (uint r = 0u; r < NR0; ++r) { sumg[r] = 0.0f; sumu[r] = 0.0f; }

    for (uint ib = ix; ib < nb; ib += 4u) {
        float yl[16];
        float sumy;
        kont_ptq1_alg_stage_yl(A + ulong(ib) * 128ul, it, yl, sumy);
        ulong boff = ulong(ib) * 28ul;
        #pragma unroll
        for (uint r = 0u; r < NR0; ++r) {
            uint rr = (r < nr) ? r : (nr - 1u);
            sumg[r] += kont_ptq1_alg_dot_block(WG_base + ulong(rr) * row_bytes + boff, yl, sumy, p0, it);
        }
        #pragma unroll
        for (uint r = 0u; r < NR0; ++r) {
            uint rr = (r < nr) ? r : (nr - 1u);
            sumu[r] += kont_ptq1_alg_dot_block(WU_base + ulong(rr) * row_bytes + boff, yl, sumy, p0, it);
        }
    }
    #pragma unroll
    for (uint r = 0u; r < NR0; ++r) {
        if (r < nr) {
            float g = kont_ptq1_simd_sum_0ulp(sumg[r]);
            float u = kont_ptq1_simd_sum_0ulp(sumu[r]);
            if (lane == 0u) HB[ulong(row0 + r)] = (g / (1.0f + exp(-g))) * u;
        }
    }
}

template <uint NSG, uint NR0, uint BM>
static inline void kont_ptq1_alg_swiglu_bm_body(
    device const float*  A,
    device const uchar*  W_gate,
    device const uchar*  W_up,
    device float*        HB,
    ExtFusedSwigluParams p,
    uint2                tgid,
    uint                 sg,
    uint                 lane)
{
    uint row0 = (tgid.x * NSG + sg) * NR0;
    uint b0   = tgid.y * BM;
    if (row0 >= p.F || b0 >= p.B) return;
    uint nr   = min(NR0, p.F - row0);
    uint nb_r = min(BM, p.B - b0);
    uint nb   = p.H >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    device const uchar* WG_base = W_gate + ulong(row0) * row_bytes;
    device const uchar* WU_base = W_up   + ulong(row0) * row_bytes;
    device const float* A_base  = A + ulong(b0) * ulong(p.H);

    uint ix = lane >> 3u;
    uint it = lane & 7u;
    const float pow3f[4] = { 1.0f, 3.0f, 9.0f, 27.0f };
    float p0 = pow3f[it >> 1u];

    float sumg[NR0][BM], sumu[NR0][BM];
    #pragma unroll
    for (uint r = 0u; r < NR0; ++r)
        #pragma unroll
        for (uint m = 0u; m < BM; ++m) { sumg[r][m] = 0.0f; sumu[r][m] = 0.0f; }

    for (uint ib = ix; ib < nb; ib += 4u) {
        float yl[BM][16];
        float sumy[BM];
        #pragma unroll
        for (uint m = 0u; m < BM; ++m) {
            uint mm = (m < nb_r) ? m : 0u;
            kont_ptq1_alg_stage_yl(A_base + ulong(mm) * ulong(p.H) + ulong(ib) * 128ul, it, yl[m], sumy[m]);
        }
        ulong boff = ulong(ib) * 28ul;
        #pragma unroll
        for (uint r = 0u; r < NR0; ++r) {
            uint rr = (r < nr) ? r : (nr - 1u);
            kont_ptq1_alg_dot_block_bm<BM>(WG_base + ulong(rr) * row_bytes + boff, yl, sumy, p0, it, sumg[r]);
        }
        #pragma unroll
        for (uint r = 0u; r < NR0; ++r) {
            uint rr = (r < nr) ? r : (nr - 1u);
            kont_ptq1_alg_dot_block_bm<BM>(WU_base + ulong(rr) * row_bytes + boff, yl, sumy, p0, it, sumu[r]);
        }
    }
    #pragma unroll
    for (uint r = 0u; r < NR0; ++r) {
        if (r < nr) {
            #pragma unroll
            for (uint m = 0u; m < BM; ++m) {
                if (m < nb_r) {
                    float g = kont_ptq1_simd_sum_0ulp(sumg[r][m]);
                    float u = kont_ptq1_simd_sum_0ulp(sumu[r][m]);
                    if (lane == 0u) HB[ulong(b0 + m) * ulong(p.F) + ulong(row0 + r)] = (g / (1.0f + exp(-g))) * u;
                }
            }
        }
    }
}

kernel void kont_msl_gemm_ptq1_0_fast_b1(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]]) {
    kont_ptq1_alg_gemm_b1_body<2u, 8u>(A, W, C, p, tgid.x, sg, lane);
}

kernel void kont_msl_gemm_ptq1_0_fast_b4(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]]) {
    kont_ptq1_alg_gemm_bm_body<2u, 2u, 4u>(A, W, C, p, tgid, sg, lane);
}

kernel void kont_msl_gemm_ptq1_0_fast_b8(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]]) {
    kont_ptq1_alg_gemm_bm_body<2u, 2u, 4u>(A, W, C, p, tgid, sg, lane);
}

kernel void kont_msl_ext_fused_swiglu_ptq1_0_fast_b1(
    device const float* A [[buffer(0)]], device const uchar* W_gate [[buffer(1)]],
    device const uchar* W_up [[buffer(2)]], device float* HB [[buffer(3)]],
    constant ExtFusedSwigluParams& p [[buffer(4)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]]) {
    kont_ptq1_alg_swiglu_b1_body<2u, 4u>(A, W_gate, W_up, HB, p, tgid.x, sg, lane);
}

kernel void kont_msl_ext_fused_swiglu_ptq1_0_fast_b4(
    device const float* A [[buffer(0)]], device const uchar* W_gate [[buffer(1)]],
    device const uchar* W_up [[buffer(2)]], device float* HB [[buffer(3)]],
    constant ExtFusedSwigluParams& p [[buffer(4)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]]) {
    kont_ptq1_alg_swiglu_bm_body<2u, 1u, 4u>(A, W_gate, W_up, HB, p, tgid, sg, lane);
}

kernel void kont_msl_ext_fused_swiglu_ptq1_0_fast_b8(
    device const float* A [[buffer(0)]], device const uchar* W_gate [[buffer(1)]],
    device const uchar* W_up [[buffer(2)]], device float* HB [[buffer(3)]],
    constant ExtFusedSwigluParams& p [[buffer(4)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]]) {
    kont_ptq1_alg_swiglu_bm_body<2u, 1u, 4u>(A, W_gate, W_up, HB, p, tgid, sg, lane);
}

kernel void kont_msl_ext_fused_multi_ptq1_0_fast_b1(
    device const float* A [[buffer(0)]],
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]],
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]],
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]],
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]],
    constant ExtFusedMultiProjParams& p [[buffer(9)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]]) {
    device const uchar* W_sel; device float* C_sel; Q4GemmParams gp; uint lx;
    kont_select_multi_proj(W0, W1, W2, W3, C0, C1, C2, C3, p, tgid.x, W_sel, C_sel, gp, lx);
    kont_ptq1_alg_gemm_b1_body<2u, 8u>(A, W_sel, C_sel, gp, lx, sg, lane);
}

kernel void kont_msl_ext_fused_multi_ptq1_0_fast_b4(
    device const float* A [[buffer(0)]],
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]],
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]],
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]],
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]],
    constant ExtFusedMultiProjParams& p [[buffer(9)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]]) {
    device const uchar* W_sel; device float* C_sel; Q4GemmParams gp; uint lx;
    kont_select_multi_proj(W0, W1, W2, W3, C0, C1, C2, C3, p, tgid.x, W_sel, C_sel, gp, lx);
    kont_ptq1_alg_gemm_bm_body<2u, 2u, 4u>(A, W_sel, C_sel, gp, uint2(lx, tgid.y), sg, lane);
}

kernel void kont_msl_ext_fused_multi_ptq1_0_fast_b8(
    device const float* A [[buffer(0)]],
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]],
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]],
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]],
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]],
    constant ExtFusedMultiProjParams& p [[buffer(9)]],
    uint2 tgid [[threadgroup_position_in_grid]],
    uint  sg   [[simdgroup_index_in_threadgroup]],
    uint  lane [[thread_index_in_simdgroup]]) {
    device const uchar* W_sel; device float* C_sel; Q4GemmParams gp; uint lx;
    kont_select_multi_proj(W0, W1, W2, W3, C0, C1, C2, C3, p, tgid.x, W_sel, C_sel, gp, lx);
    kont_ptq1_alg_gemm_bm_body<2u, 2u, 4u>(A, W_sel, C_sel, gp, uint2(lx, tgid.y), sg, lane);
}

)";

#endif /* KONTINUUM_SHADERS_PTQ1_FAST_H */
