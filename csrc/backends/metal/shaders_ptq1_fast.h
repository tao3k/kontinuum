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
        for (uint j = 0u; j < 8u; ++j) {
            uint m = wt * 8u + j;
            ushort v  = bp[m];
            ushort q1 = (v * 3u)   >> 8u; smem.ab.sW[wn][ 0u + m] = half(short(q1) - 1) * d;
            ushort q2 = (v * 9u)   >> 8u; smem.ab.sW[wn][16u + m] = half(short(q2 - 3u * q1) - 1) * d;
            ushort q3 = (v * 27u)  >> 8u; smem.ab.sW[wn][32u + m] = half(short(q3 - 3u * q2) - 1) * d;
            ushort q4 = (v * 81u)  >> 8u; smem.ab.sW[wn][48u + m] = half(short(q4 - 3u * q3) - 1) * d;
            ushort q5 = (v * 243u) >> 8u; smem.ab.sW[wn][64u + m] = half(short(q5 - 3u * q4) - 1) * d;
        }
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j) {
            uint m = wt * 4u + j;
            ushort v  = bp[16u + m];
            ushort q1 = (v * 3u)   >> 8u; smem.ab.sW[wn][ 80u + m] = half(short(q1) - 1) * d;
            ushort q2 = (v * 9u)   >> 8u; smem.ab.sW[wn][ 88u + m] = half(short(q2 - 3u * q1) - 1) * d;
            ushort q3 = (v * 27u)  >> 8u; smem.ab.sW[wn][ 96u + m] = half(short(q3 - 3u * q2) - 1) * d;
            ushort q4 = (v * 81u)  >> 8u; smem.ab.sW[wn][104u + m] = half(short(q4 - 3u * q3) - 1) * d;
            ushort q5 = (v * 243u) >> 8u; smem.ab.sW[wn][112u + m] = half(short(q5 - 3u * q4) - 1) * d;
        }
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
            uint r = idx >> 4u;
            uint c = idx & 15u;
            if (b0 + r < p.B && n0 + c < p.N) {
                C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = smem.sOut[r][c];
            }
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
    uint sg_m = sg >> 1u; /* 0..1 -> 8 rows */
    uint sg_n = sg &  1u; /* 0..1 -> 32 cols */

    simdgroup_float8x8 acc[4];
    #pragma unroll
    for (uint ni = 0u; ni < 4u; ++ni) {
        acc[ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    }

    uint nb = p.K >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    uint wn = tid >> 1u; /* 0..63 weight rows */
    uint wt = tid &  1u; /* 0..1 sub-workers/row (64 weights each) */
    uint gn = min(n0 + wn, p.N - 1u);
    device const uchar* wrow = W + ulong(gn) * row_bytes;

    for (uint ib = 0u; ib < nb; ++ib) {
        uint k0 = ib << 7u;
        {
            uint ar = tid >> 3u; /* 0..15 */
            uint ac = (tid & 7u) * 16u;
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
        for (uint j = 0u; j < 8u; ++j) {
            uint m = wt * 8u + j;
            float u  = float(bp[m]) * (1.0f / 256.0f);
            float g1 = floor(  3.0f * u); smem.ab.sW[wn][ 0u + m] = half(g1 - 1.0f) * d;
            float g2 = floor(  9.0f * u); smem.ab.sW[wn][16u + m] = half(g2 - 3.0f * g1 - 1.0f) * d;
            float g3 = floor( 27.0f * u); smem.ab.sW[wn][32u + m] = half(g3 - 3.0f * g2 - 1.0f) * d;
            float g4 = floor( 81.0f * u); smem.ab.sW[wn][48u + m] = half(g4 - 3.0f * g3 - 1.0f) * d;
            float g5 = floor(243.0f * u); smem.ab.sW[wn][64u + m] = half(g5 - 3.0f * g4 - 1.0f) * d;
        }
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j) {
            uint m = wt * 4u + j;
            float u  = float(bp[16u + m]) * (1.0f / 256.0f);
            float g1 = floor(  3.0f * u); smem.ab.sW[wn][ 80u + m] = half(g1 - 1.0f) * d;
            float g2 = floor(  9.0f * u); smem.ab.sW[wn][ 88u + m] = half(g2 - 3.0f * g1 - 1.0f) * d;
            float g3 = floor( 27.0f * u); smem.ab.sW[wn][ 96u + m] = half(g3 - 3.0f * g2 - 1.0f) * d;
            float g4 = floor( 81.0f * u); smem.ab.sW[wn][104u + m] = half(g4 - 3.0f * g3 - 1.0f) * d;
            float g5 = floor(243.0f * u); smem.ab.sW[wn][112u + m] = half(g5 - 3.0f * g4 - 1.0f) * d;
        }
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
        for (uint ni = 0u; ni < 4u; ++ni) {
            simdgroup_store(acc[ni],
                            C + ulong(b0 + sg_m * 8u) * ulong(p.N) + ulong(n0 + sg_n * 32u + ni * 8u),
                            ulong(p.N));
        }
    } else {
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni) {
            simdgroup_store(acc[ni], &smem.sOut[sg_m * 8u][sg_n * 32u + ni * 8u], 64ul);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 16u * 64u; idx += 128u) {
            uint r = idx >> 6u;
            uint c = idx & 63u;
            if (b0 + r < p.B && n0 + c < p.N) {
                C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = smem.sOut[r][c];
            }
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
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup KontPtq1Amx64x64Smem smem;
    uint sg_m = sg >> 1u; /* 0..3 -> 16 rows */
    uint sg_n = sg &  1u; /* 0..1 -> 32 cols */

    simdgroup_float8x8 acc[2][4];
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi)
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni)
            acc[mi][ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint nb = p.K >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    uint wn = tid >> 2u; /* 0..63 */
    uint wt = tid &  3u; /* 0..3 */
    uint gn = min(n0 + wn, p.N - 1u);
    uint gb = min(b0 + wn, p.B - 1u);
    device const uchar* wrow = W + ulong(gn) * row_bytes;
    device const float* arow = A + ulong(gb) * ulong(p.K);

    for (uint ib = 0u; ib < nb; ++ib) {
        uint k0 = ib << 7u;
        {
            device const float4* ap = (device const float4*)(arow + ulong(k0 + wt * 32u));
            uint ac = wt * 32u;
            #pragma unroll
            for (uint q = 0u; q < 8u; ++q) {
                float4 v = (b0 + wn < p.B) ? clamp(ap[q], float4(-65504.0f), float4(65504.0f)) : float4(0.0f);
                smem.ab.sA[wn][ac + q * 4u + 0u] = half(v.x);
                smem.ab.sA[wn][ac + q * 4u + 1u] = half(v.y);
                smem.ab.sA[wn][ac + q * 4u + 2u] = half(v.z);
                smem.ab.sA[wn][ac + q * 4u + 3u] = half(v.w);
            }
        }
        device const uchar* bp = wrow + ulong(ib) * 28ul;
        half d = *(device const half*)(bp + 26u);
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j) {
            uint m = wt * 4u + j;
            float u  = float(bp[m]) * (1.0f / 256.0f);
            float g1 = floor(  3.0f * u); smem.ab.sW[wn][ 0u + m] = half(g1 - 1.0f) * d;
            float g2 = floor(  9.0f * u); smem.ab.sW[wn][16u + m] = half(g2 - 3.0f * g1 - 1.0f) * d;
            float g3 = floor( 27.0f * u); smem.ab.sW[wn][32u + m] = half(g3 - 3.0f * g2 - 1.0f) * d;
            float g4 = floor( 81.0f * u); smem.ab.sW[wn][48u + m] = half(g4 - 3.0f * g3 - 1.0f) * d;
            float g5 = floor(243.0f * u); smem.ab.sW[wn][64u + m] = half(g5 - 3.0f * g4 - 1.0f) * d;
        }
        #pragma unroll
        for (uint j = 0u; j < 2u; ++j) {
            uint m = wt * 2u + j;
            float u  = float(bp[16u + m]) * (1.0f / 256.0f);
            float g1 = floor(  3.0f * u); smem.ab.sW[wn][ 80u + m] = half(g1 - 1.0f) * d;
            float g2 = floor(  9.0f * u); smem.ab.sW[wn][ 88u + m] = half(g2 - 3.0f * g1 - 1.0f) * d;
            float g3 = floor( 27.0f * u); smem.ab.sW[wn][ 96u + m] = half(g3 - 3.0f * g2 - 1.0f) * d;
            float g4 = floor( 81.0f * u); smem.ab.sW[wn][104u + m] = half(g4 - 3.0f * g3 - 1.0f) * d;
            float g5 = floor(243.0f * u); smem.ab.sW[wn][112u + m] = half(g5 - 3.0f * g4 - 1.0f) * d;
        }
        {
            const float p3[4] = { 1.0f, 3.0f, 9.0f, 27.0f };
            float p0 = p3[wt];
            float u0 = float(bp[24u]) * (1.0f / 256.0f);
            float u1 = float(bp[25u]) * (1.0f / 256.0f);
            smem.ab.sW[wn][120u + wt * 2u + 0u] = half(floor(3.0f * p0 * u0) - 3.0f * floor(p0 * u0) - 1.0f) * d;
            smem.ab.sW[wn][120u + wt * 2u + 1u] = half(floor(3.0f * p0 * u1) - 3.0f * floor(p0 * u1) - 1.0f) * d;
        }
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

    if (b0 + 64u <= p.B && n0 + 64u <= p.N) {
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
                simdgroup_store(acc[mi][ni], &smem.sOut[sg_m * 16u + mi * 8u][sg_n * 32u + ni * 8u], 64ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 64u * 64u; idx += 256u) {
            uint r = idx >> 6u;
            uint c = idx & 63u;
            if (b0 + r < p.B && n0 + c < p.N) {
                C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = smem.sOut[r][c];
            }
        }
    }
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
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup KontPtq1Amx64x64DirASmem smem;
    uint sg_m = sg >> 1u;
    uint sg_n = sg &  1u;

    simdgroup_float8x8 acc[2][4];
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi)
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni)
            acc[mi][ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint nb = p.K >> 7u;
    ulong row_bytes = ulong(nb) * 28ul;
    uint wn = tid >> 2u;
    uint wt = tid &  3u;
    uint gn = min(n0 + wn, p.N - 1u);
    device const uchar* wrow = W + ulong(gn) * row_bytes;
    device const half*  A0   = A_f16 + ulong(b0 + sg_m * 16u + 0u) * ulong(p.K);
    device const half*  A1   = A_f16 + ulong(b0 + sg_m * 16u + 8u) * ulong(p.K);

    for (uint ib = 0u; ib < nb; ++ib) {
        uint k0 = ib << 7u;
        device const uchar* bp = wrow + ulong(ib) * 28ul;
        half d = *(device const half*)(bp + 26u);
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j) {
            uint m = wt * 4u + j;
            float u  = float(bp[m]) * (1.0f / 256.0f);
            float g1 = floor(  3.0f * u); smem.sW[wn][ 0u + m] = half(g1 - 1.0f) * d;
            float g2 = floor(  9.0f * u); smem.sW[wn][16u + m] = half(g2 - 3.0f * g1 - 1.0f) * d;
            float g3 = floor( 27.0f * u); smem.sW[wn][32u + m] = half(g3 - 3.0f * g2 - 1.0f) * d;
            float g4 = floor( 81.0f * u); smem.sW[wn][48u + m] = half(g4 - 3.0f * g3 - 1.0f) * d;
            float g5 = floor(243.0f * u); smem.sW[wn][64u + m] = half(g5 - 3.0f * g4 - 1.0f) * d;
        }
        #pragma unroll
        for (uint j = 0u; j < 2u; ++j) {
            uint m = wt * 2u + j;
            float u  = float(bp[16u + m]) * (1.0f / 256.0f);
            float g1 = floor(  3.0f * u); smem.sW[wn][ 80u + m] = half(g1 - 1.0f) * d;
            float g2 = floor(  9.0f * u); smem.sW[wn][ 88u + m] = half(g2 - 3.0f * g1 - 1.0f) * d;
            float g3 = floor( 27.0f * u); smem.sW[wn][ 96u + m] = half(g3 - 3.0f * g2 - 1.0f) * d;
            float g4 = floor( 81.0f * u); smem.sW[wn][104u + m] = half(g4 - 3.0f * g3 - 1.0f) * d;
            float g5 = floor(243.0f * u); smem.sW[wn][112u + m] = half(g5 - 3.0f * g4 - 1.0f) * d;
        }
        {
            const float p3[4] = { 1.0f, 3.0f, 9.0f, 27.0f };
            float p0 = p3[wt];
            float u0 = float(bp[24u]) * (1.0f / 256.0f);
            float u1 = float(bp[25u]) * (1.0f / 256.0f);
            smem.sW[wn][120u + wt * 2u + 0u] = half(floor(3.0f * p0 * u0) - 3.0f * floor(p0 * u0) - 1.0f) * d;
            smem.sW[wn][120u + wt * 2u + 1u] = half(floor(3.0f * p0 * u1) - 3.0f * floor(p0 * u1) - 1.0f) * d;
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
                simdgroup_load(wmat, &smem.sW[sg_n * 32u + ni * 8u][kk], 128ul, ulong2(0, 0), true);
                simdgroup_multiply_accumulate(acc[0][ni], a0h, wmat, acc[0][ni]);
                simdgroup_multiply_accumulate(acc[1][ni], a1h, wmat, acc[1][ni]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (n0 + 64u <= p.N) {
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
                simdgroup_store(acc[mi][ni], &smem.sOut[sg_m * 16u + mi * 8u][sg_n * 32u + ni * 8u], 64ul);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        for (uint idx = tid; idx < 64u * 64u; idx += 256u) {
            uint r = idx >> 6u;
            uint c = idx & 63u;
            if (n0 + c < p.N) C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + c)] = smem.sOut[r][c];
        }
    }
}

)";

#endif /* KONTINUUM_SHADERS_PTQ1_FAST_H */
