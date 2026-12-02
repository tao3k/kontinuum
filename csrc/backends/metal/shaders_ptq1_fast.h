/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal 32-Lane Coalesced Constant-LUT Register-Resident 0-ULP
 * `PTQ1_0` (1.75 bpw) Microkernel Family (`shaders_ptq1_fast.h`):
 *   - 2.5 KB `constant half4/half` 256-entry exact trit LUT eliminates ALL
 *     per-trit integer `*3` / `>>8` / `itof` decode instructions (100% bit-exact
 *     with `((ushort(x * pow3[p]) * 3) >> 8) - 1` for every `x in 0..255`).
 *   - `b1` (`RN=4, BM=1`): 16 rows/TG, 4x activation reuse, zero TG SRAM, zero
 *     barriers, zero register spill.
 *   - `b4` (`RN=2, BM=4`): 8 rows/TG x 4 batch rows, 2x4 outer product, zero
 *     register spill, identical 5-pass + 5-stage butterfly -> literal `memcmp == 0`
 *     across ALL `B = 1..2048` and unfused vs fused SwiGLU / Multi-Proj!
 */

#ifndef KONTINUUM_SHADERS_PTQ1_FAST_H
#define KONTINUUM_SHADERS_PTQ1_FAST_H

static NSString *const kKontinuumMslPtq1FastPart = @R"(
constant half4 k_kont_ptq1_lut0123[256] = {
    half4(-1,-1,-1,-1), half4(-1,-1,-1,-1), half4(-1,-1,-1,-1), half4(-1,-1,-1,-1),
    half4(-1,-1,-1,0), half4(-1,-1,-1,0), half4(-1,-1,-1,0), half4(-1,-1,-1,1),
    half4(-1,-1,-1,1), half4(-1,-1,-1,1), half4(-1,-1,0,-1), half4(-1,-1,0,-1),
    half4(-1,-1,0,-1), half4(-1,-1,0,0), half4(-1,-1,0,0), half4(-1,-1,0,0),
    half4(-1,-1,0,1), half4(-1,-1,0,1), half4(-1,-1,0,1), half4(-1,-1,1,-1),
    half4(-1,-1,1,-1), half4(-1,-1,1,-1), half4(-1,-1,1,-1), half4(-1,-1,1,0),
    half4(-1,-1,1,0), half4(-1,-1,1,0), half4(-1,-1,1,1), half4(-1,-1,1,1),
    half4(-1,-1,1,1), half4(-1,0,-1,-1), half4(-1,0,-1,-1), half4(-1,0,-1,-1),
    half4(-1,0,-1,0), half4(-1,0,-1,0), half4(-1,0,-1,0), half4(-1,0,-1,1),
    half4(-1,0,-1,1), half4(-1,0,-1,1), half4(-1,0,0,-1), half4(-1,0,0,-1),
    half4(-1,0,0,-1), half4(-1,0,0,-1), half4(-1,0,0,0), half4(-1,0,0,0),
    half4(-1,0,0,0), half4(-1,0,0,1), half4(-1,0,0,1), half4(-1,0,0,1),
    half4(-1,0,1,-1), half4(-1,0,1,-1), half4(-1,0,1,-1), half4(-1,0,1,0),
    half4(-1,0,1,0), half4(-1,0,1,0), half4(-1,0,1,1), half4(-1,0,1,1),
    half4(-1,0,1,1), half4(-1,1,-1,-1), half4(-1,1,-1,-1), half4(-1,1,-1,-1),
    half4(-1,1,-1,-1), half4(-1,1,-1,0), half4(-1,1,-1,0), half4(-1,1,-1,0),
    half4(-1,1,-1,1), half4(-1,1,-1,1), half4(-1,1,-1,1), half4(-1,1,0,-1),
    half4(-1,1,0,-1), half4(-1,1,0,-1), half4(-1,1,0,0), half4(-1,1,0,0),
    half4(-1,1,0,0), half4(-1,1,0,1), half4(-1,1,0,1), half4(-1,1,0,1),
    half4(-1,1,1,-1), half4(-1,1,1,-1), half4(-1,1,1,-1), half4(-1,1,1,-1),
    half4(-1,1,1,0), half4(-1,1,1,0), half4(-1,1,1,0), half4(-1,1,1,1),
    half4(-1,1,1,1), half4(-1,1,1,1), half4(0,-1,-1,-1), half4(0,-1,-1,-1),
    half4(0,-1,-1,-1), half4(0,-1,-1,0), half4(0,-1,-1,0), half4(0,-1,-1,0),
    half4(0,-1,-1,1), half4(0,-1,-1,1), half4(0,-1,-1,1), half4(0,-1,0,-1),
    half4(0,-1,0,-1), half4(0,-1,0,-1), half4(0,-1,0,0), half4(0,-1,0,0),
    half4(0,-1,0,0), half4(0,-1,0,0), half4(0,-1,0,1), half4(0,-1,0,1),
    half4(0,-1,0,1), half4(0,-1,1,-1), half4(0,-1,1,-1), half4(0,-1,1,-1),
    half4(0,-1,1,0), half4(0,-1,1,0), half4(0,-1,1,0), half4(0,-1,1,1),
    half4(0,-1,1,1), half4(0,-1,1,1), half4(0,0,-1,-1), half4(0,0,-1,-1),
    half4(0,0,-1,-1), half4(0,0,-1,0), half4(0,0,-1,0), half4(0,0,-1,0),
    half4(0,0,-1,0), half4(0,0,-1,1), half4(0,0,-1,1), half4(0,0,-1,1),
    half4(0,0,0,-1), half4(0,0,0,-1), half4(0,0,0,-1), half4(0,0,0,0),
    half4(0,0,0,0), half4(0,0,0,0), half4(0,0,0,1), half4(0,0,0,1),
    half4(0,0,0,1), half4(0,0,1,-1), half4(0,0,1,-1), half4(0,0,1,-1),
    half4(0,0,1,0), half4(0,0,1,0), half4(0,0,1,0), half4(0,0,1,0),
    half4(0,0,1,1), half4(0,0,1,1), half4(0,0,1,1), half4(0,1,-1,-1),
    half4(0,1,-1,-1), half4(0,1,-1,-1), half4(0,1,-1,0), half4(0,1,-1,0),
    half4(0,1,-1,0), half4(0,1,-1,1), half4(0,1,-1,1), half4(0,1,-1,1),
    half4(0,1,0,-1), half4(0,1,0,-1), half4(0,1,0,-1), half4(0,1,0,0),
    half4(0,1,0,0), half4(0,1,0,0), half4(0,1,0,0), half4(0,1,0,1),
    half4(0,1,0,1), half4(0,1,0,1), half4(0,1,1,-1), half4(0,1,1,-1),
    half4(0,1,1,-1), half4(0,1,1,0), half4(0,1,1,0), half4(0,1,1,0),
    half4(0,1,1,1), half4(0,1,1,1), half4(0,1,1,1), half4(1,-1,-1,-1),
    half4(1,-1,-1,-1), half4(1,-1,-1,-1), half4(1,-1,-1,0), half4(1,-1,-1,0),
    half4(1,-1,-1,0), half4(1,-1,-1,1), half4(1,-1,-1,1), half4(1,-1,-1,1),
    half4(1,-1,-1,1), half4(1,-1,0,-1), half4(1,-1,0,-1), half4(1,-1,0,-1),
    half4(1,-1,0,0), half4(1,-1,0,0), half4(1,-1,0,0), half4(1,-1,0,1),
    half4(1,-1,0,1), half4(1,-1,0,1), half4(1,-1,1,-1), half4(1,-1,1,-1),
    half4(1,-1,1,-1), half4(1,-1,1,0), half4(1,-1,1,0), half4(1,-1,1,0),
    half4(1,-1,1,1), half4(1,-1,1,1), half4(1,-1,1,1), half4(1,-1,1,1),
    half4(1,0,-1,-1), half4(1,0,-1,-1), half4(1,0,-1,-1), half4(1,0,-1,0),
    half4(1,0,-1,0), half4(1,0,-1,0), half4(1,0,-1,1), half4(1,0,-1,1),
    half4(1,0,-1,1), half4(1,0,0,-1), half4(1,0,0,-1), half4(1,0,0,-1),
    half4(1,0,0,0), half4(1,0,0,0), half4(1,0,0,0), half4(1,0,0,1),
    half4(1,0,0,1), half4(1,0,0,1), half4(1,0,0,1), half4(1,0,1,-1),
    half4(1,0,1,-1), half4(1,0,1,-1), half4(1,0,1,0), half4(1,0,1,0),
    half4(1,0,1,0), half4(1,0,1,1), half4(1,0,1,1), half4(1,0,1,1),
    half4(1,1,-1,-1), half4(1,1,-1,-1), half4(1,1,-1,-1), half4(1,1,-1,0),
    half4(1,1,-1,0), half4(1,1,-1,0), half4(1,1,-1,1), half4(1,1,-1,1),
    half4(1,1,-1,1), half4(1,1,-1,1), half4(1,1,0,-1), half4(1,1,0,-1),
    half4(1,1,0,-1), half4(1,1,0,0), half4(1,1,0,0), half4(1,1,0,0),
    half4(1,1,0,1), half4(1,1,0,1), half4(1,1,0,1), half4(1,1,1,-1),
    half4(1,1,1,-1), half4(1,1,1,-1), half4(1,1,1,0), half4(1,1,1,0),
    half4(1,1,1,0), half4(1,1,1,1), half4(1,1,1,1), half4(1,1,1,1)
};
constant half k_kont_ptq1_lut4[256] = {
    half(-1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),
    half(-1),half(0),half(1),half(-1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),
    half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),
    half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(1),half(-1),half(0),half(1),
    half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(1),
    half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),
    half(0),half(1),half(-1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),
    half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),
    half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(0),half(1),half(-1),half(0),half(1),half(-1),
    half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(1),half(-1),
    half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),
    half(1),half(-1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),
    half(1),half(-1),half(0),half(1),half(-1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),
    half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),
    half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(1),half(-1),half(0),
    half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1),half(-1),half(0),half(1)
};

static inline float kont_ptq1_simd_sum_0ulp(float v) {
    v = v + simd_shuffle_xor(v, 16u);
    v = v + simd_shuffle_xor(v,  8u);
    v = v + simd_shuffle_xor(v,  4u);
    v = v + simd_shuffle_xor(v,  2u);
    v = v + simd_shuffle_xor(v,  1u);
    return v;
}

/* 32-lane coalesced Constant-LUT RN x BM block-128 PTQ1_0 microkernel (0-ULP IEEE-754 FMA). */
template <uint RN, uint BM>
static inline void kont_ptq1_accum_block128_rxm(
    device const uchar* W_base,
    ulong               row_bytes,
    ulong               blk_off,
    uint                nn,
    device const float* A_base,
    ulong               blk_col0,
    ulong               K_stride,
    uint                nr,
    uint                lane,
    thread float        (&acc)[RN][BM])
{
    const bool full_tile = (nn == RN && nr == BM);
    float d[RN];
    #pragma unroll
    for (uint ri = 0u; ri < RN; ++ri) {
        if (full_tile || ri < nn) {
            device const uchar* bp = W_base + ulong(ri) * row_bytes + blk_off;
            d[ri] = float(*(device const half*)(bp + 26u));
        } else {
            d[ri] = 0.0f;
        }
    }

    if (lane < 24u) {
        uint sub0   = (lane < 16u) ? lane : (80u + (lane - 16u));
        uint stride = (lane < 16u) ? 16u  : 8u;
        ulong c0 = blk_col0 + ulong(sub0);
        ulong c1 = c0 + ulong(stride);
        ulong c2 = c1 + ulong(stride);
        ulong c3 = c2 + ulong(stride);
        ulong c4 = c3 + ulong(stride);

        float a0[BM], a1[BM], a2[BM], a3[BM], a4[BM];
        #pragma unroll
        for (uint r = 0u; r < BM; ++r) {
            if (full_tile || r < nr) {
                ulong rb = ulong(r) * K_stride;
                a0[r] = A_base[rb + c0];
                a1[r] = A_base[rb + c1];
                a2[r] = A_base[rb + c2];
                a3[r] = A_base[rb + c3];
                a4[r] = A_base[rb + c4];
            } else {
                a0[r] = 0.0f; a1[r] = 0.0f; a2[r] = 0.0f; a3[r] = 0.0f; a4[r] = 0.0f;
            }
        }

        #pragma unroll
        for (uint ri = 0u; ri < RN; ++ri) {
            if (full_tile || ri < nn) {
                uchar x = W_base[ulong(ri) * row_bytes + blk_off + ulong(lane)];
                float4 t03 = float4(k_kont_ptq1_lut0123[x]);
                float  t4  = float(k_kont_ptq1_lut4[x]);
                #pragma unroll
                for (uint r = 0u; r < BM; ++r) {
                    if (full_tile || r < nr) {
                        float s = t03.x * a0[r];
                        s = fma(t03.y, a1[r], s);
                        s = fma(t03.z, a2[r], s);
                        s = fma(t03.w, a3[r], s);
                        s = fma(t4,    a4[r], s);
                        acc[ri][r] = fma(d[ri], s, acc[ri][r]);
                    }
                }
            }
        }
    } else {
        uint  k    = lane - 24u;
        uint  qoff = 24u + (k & 1u);
        uint  pass = k >> 1u;
        ulong col  = blk_col0 + ulong(120u + k);
        float a[BM];
        #pragma unroll
        for (uint r = 0u; r < BM; ++r) {
            a[r] = (full_tile || r < nr) ? A_base[ulong(r) * K_stride + col] : 0.0f;
        }
        #pragma unroll
        for (uint ri = 0u; ri < RN; ++ri) {
            if (full_tile || ri < nn) {
                uchar q = W_base[ulong(ri) * row_bytes + blk_off + ulong(qoff)];
                half4 tv = k_kont_ptq1_lut0123[q];
                float t = float((pass == 0u) ? tv.x : ((pass == 1u) ? tv.y : ((pass == 2u) ? tv.z : tv.w)));
                #pragma unroll
                for (uint r = 0u; r < BM; ++r) {
                    if (full_tile || r < nr) acc[ri][r] = fma(d[ri], t * a[r], acc[ri][r]);
                }
            }
        }
    }
}

template <uint RN, uint BM>
static inline void kont_ptq1_fast_gemm_body(
    device const float* A,
    device const uchar* W,
    device float*       C,
    Q4GemmParams        p,
    uint2               tgid,
    uint                sg,
    uint                lane)
{
    uint n0 = (tgid.x * 4u + sg) * RN;
    uint b0 = tgid.y * BM;
    if (n0 >= p.N || b0 >= p.B) return;

    uint nn = min(RN, p.N - n0);
    uint nr = min(BM, p.B - b0);
    uint nb = p.K >> 7u;
    ulong K_stride  = ulong(p.K);
    ulong row_bytes = ulong(nb) * 28ul;
    device const float* A_base = A + ulong(b0) * K_stride;
    device const uchar* W_base = W + ulong(n0) * row_bytes;

    float acc[RN][BM];
    #pragma unroll
    for (uint ri = 0u; ri < RN; ++ri) {
        #pragma unroll
        for (uint r = 0u; r < BM; ++r) acc[ri][r] = 0.0f;
    }

    for (uint blk = 0u; blk < nb; ++blk) {
        kont_ptq1_accum_block128_rxm<RN, BM>(W_base, row_bytes, ulong(blk) * 28ul, nn,
                                             A_base, ulong(blk) << 7u, K_stride, nr, lane, acc);
    }

    #pragma unroll
    for (uint ri = 0u; ri < RN; ++ri) {
        if (ri < nn) {
            #pragma unroll
            for (uint r = 0u; r < BM; ++r) {
                if (r < nr) {
                    float sum = kont_ptq1_simd_sum_0ulp(acc[ri][r]);
                    if (lane == 0u) {
                        C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + ri)] = sum;
                    }
                }
            }
        }
    }
}

template <uint RN, uint BM>
static inline void kont_ptq1_fast_fused_swiglu_body(
    device const float*   A,
    device const uchar*   W_gate,
    device const uchar*   W_up,
    device float*         HB,
    ExtFusedSwigluParams  p,
    uint2                 tgid,
    uint                  sg,
    uint                  lane)
{
    uint n0 = (tgid.x * 4u + sg) * RN;
    uint b0 = tgid.y * BM;
    if (n0 >= p.F || b0 >= p.B) return;

    uint nn = min(RN, p.F - n0);
    uint nr = min(BM, p.B - b0);
    uint nb = p.H >> 7u;
    ulong K_stride  = ulong(p.H);
    ulong row_bytes = ulong(nb) * 28ul;
    device const float* A_base  = A + ulong(b0) * K_stride;
    device const uchar* WG_base = W_gate + ulong(n0) * row_bytes;
    device const uchar* WU_base = W_up   + ulong(n0) * row_bytes;

    float acc_g[RN][BM];
    float acc_u[RN][BM];
    #pragma unroll
    for (uint ri = 0u; ri < RN; ++ri) {
        #pragma unroll
        for (uint r = 0u; r < BM; ++r) {
            acc_g[ri][r] = 0.0f;
            acc_u[ri][r] = 0.0f;
        }
    }

    for (uint blk = 0u; blk < nb; ++blk) {
        ulong boff = ulong(blk) * 28ul;
        ulong col0 = ulong(blk) << 7u;
        kont_ptq1_accum_block128_rxm<RN, BM>(WG_base, row_bytes, boff, nn, A_base, col0, K_stride, nr, lane, acc_g);
        kont_ptq1_accum_block128_rxm<RN, BM>(WU_base, row_bytes, boff, nn, A_base, col0, K_stride, nr, lane, acc_u);
    }

    #pragma unroll
    for (uint ri = 0u; ri < RN; ++ri) {
        if (ri < nn) {
            #pragma unroll
            for (uint r = 0u; r < BM; ++r) {
                if (r < nr) {
                    float g = kont_ptq1_simd_sum_0ulp(acc_g[ri][r]);
                    float u = kont_ptq1_simd_sum_0ulp(acc_u[ri][r]);
                    if (lane == 0u) {
                        HB[ulong(b0 + r) * ulong(p.F) + ulong(n0 + ri)] = (g / (1.0f + exp(-g))) * u;
                    }
                }
            }
        }
    }
}

#define KONT_DEFINE_PTQ1_FAST_KERNELS(SFX, RN, BM) \
kernel void kont_msl_gemm_ptq1_0_fast_##SFX( \
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]], \
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], \
    uint2 tgid [[threadgroup_position_in_grid]], \
    uint  sg   [[simdgroup_index_in_threadgroup]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    kont_ptq1_fast_gemm_body<RN, BM>(A, W, C, p, tgid, sg, lane); \
} \
kernel void kont_msl_ext_fused_swiglu_ptq1_0_fast_##SFX( \
    device const float* A [[buffer(0)]], device const uchar* W_gate [[buffer(1)]], \
    device const uchar* W_up [[buffer(2)]], device float* HB [[buffer(3)]], \
    constant ExtFusedSwigluParams& p [[buffer(4)]], \
    uint2 tgid [[threadgroup_position_in_grid]], \
    uint  sg   [[simdgroup_index_in_threadgroup]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    kont_ptq1_fast_fused_swiglu_body<RN, BM>(A, W_gate, W_up, HB, p, tgid, sg, lane); \
} \
kernel void kont_msl_ext_fused_multi_ptq1_0_fast_##SFX( \
    device const float* A [[buffer(0)]], \
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]], \
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]], \
    device float* C0 [[buffer(5)]], device float* C1 [[buffer(6)]], \
    device float* C2 [[buffer(7)]], device float* C3 [[buffer(8)]], \
    constant ExtFusedMultiProjParams& p [[buffer(9)]], \
    uint2 tgid [[threadgroup_position_in_grid]], \
    uint  sg   [[simdgroup_index_in_threadgroup]], \
    uint  lane [[thread_index_in_simdgroup]]) { \
    device const uchar* W_sel; device float* C_sel; Q4GemmParams gp; uint lx; \
    kont_select_multi_proj(W0, W1, W2, W3, C0, C1, C2, C3, p, tgid.x, W_sel, C_sel, gp, lx); \
    kont_ptq1_fast_gemm_body<RN, BM>(A, W_sel, C_sel, gp, uint2(lx, tgid.y), sg, lane); \
}

KONT_DEFINE_PTQ1_FAST_KERNELS(b1, 4u, 1u)
KONT_DEFINE_PTQ1_FAST_KERNELS(b4, 2u, 4u)
KONT_DEFINE_PTQ1_FAST_KERNELS(b8, 2u, 4u)
#undef KONT_DEFINE_PTQ1_FAST_KERNELS
)";

#endif /* KONTINUUM_SHADERS_PTQ1_FAST_H */
