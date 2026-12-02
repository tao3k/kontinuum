/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — ADR-0038 FastCommodity Zero-SRAM
 * Ultra-Lean `B == 1` 128-Bit Direct-Register Decode Microkernels (`K % 16 == 0`):
 *   - ZERO threadgroup SRAM (`0 B`), ZERO `threadgroup_barrier`, ONLY ~18 live
 *     FP32 registers/thread (100% GPU occupancy -> ~160 GB/s M2 Pro DRAM peak).
 *   - 8 threads/row (4 rows/simdgroup): `BF16` reads 1x `uint4` (8 weights = 16B)
 *     per thread -> exact 128B coalesced cache-line fetch per row-group!
 *   - Fused `Gate+Up+SwiGLU` evaluates `W_gate` and `W_up` SEQUENTIALLY against
 *     resident `float4` activations so `W_gate` and `W_up` never coexist in
 *     registers (halves register pressure vs naive dual-load fusion).
 *   - STRICT DUAL-REGIME CUSTODY (`AuditNonDowngrade`, Lean Thm 170):
 *     dispatched ONLY when `deterministic_gemm == 0 && B == 1`;
 *     `Audit0ULP` (`deterministic_gemm == 1`) & `B >= 2` ALWAYS run 0-ULP AMX.
 */

#ifndef KONTINUUM_SHADERS_DECODE_FAST_H
#define KONTINUUM_SHADERS_DECODE_FAST_H

static NSString *const kKontinuumMslDecodeFastPart = @R"(

/* =========================================================================
 * 1. Direct-Register `dot_16` Frontier Weight Loaders (Zero `w[4]` Array Bloat)
 *    Consumes 16 activations `(x0, x1, x2, x3)` directly -> returns scalar dot!
 * ========================================================================= */

struct KontFastBf16 {
    static inline float dot_16(device const uchar* W, ulong scale_off, uint row, uint K,
                               uint c0, float4 x0, float4 x1, float4 x2, float4 x3) {
        (void)scale_off;
        device const uint4* wp = (device const uint4*)(W + (ulong(row) * ulong(K) + ulong(c0)) * 2ul);
        uint4 u0 = wp[0];
        float s = dot(x0, float4(as_type<float>(u0.x << 16u), as_type<float>(u0.x & 0xFFFF0000u),
                                 as_type<float>(u0.y << 16u), as_type<float>(u0.y & 0xFFFF0000u)))
                + dot(x1, float4(as_type<float>(u0.z << 16u), as_type<float>(u0.z & 0xFFFF0000u),
                                 as_type<float>(u0.w << 16u), as_type<float>(u0.w & 0xFFFF0000u)));
        uint4 u1 = wp[1];
        s += dot(x2, float4(as_type<float>(u1.x << 16u), as_type<float>(u1.x & 0xFFFF0000u),
                            as_type<float>(u1.y << 16u), as_type<float>(u1.y & 0xFFFF0000u)))
           + dot(x3, float4(as_type<float>(u1.z << 16u), as_type<float>(u1.z & 0xFFFF0000u),
                            as_type<float>(u1.w << 16u), as_type<float>(u1.w & 0xFFFF0000u)));
        return s;
    }
};

struct KontFastFp8E4m3 {
    static inline float dot_16(device const uchar* W, ulong scale_off, uint row, uint K,
                               uint c0, float4 x0, float4 x1, float4 x2, float4 x3) {
        uint4 u = *(device const uint4*)(W + ulong(row) * ulong(K) + ulong(c0));
        float4 w0 = float4(kont_fp8_e4m3_unpack(uchar(u.x >>  0u)), kont_fp8_e4m3_unpack(uchar(u.x >>  8u)),
                           kont_fp8_e4m3_unpack(uchar(u.x >> 16u)), kont_fp8_e4m3_unpack(uchar(u.x >> 24u)));
        float4 w1 = float4(kont_fp8_e4m3_unpack(uchar(u.y >>  0u)), kont_fp8_e4m3_unpack(uchar(u.y >>  8u)),
                           kont_fp8_e4m3_unpack(uchar(u.y >> 16u)), kont_fp8_e4m3_unpack(uchar(u.y >> 24u)));
        float4 w2 = float4(kont_fp8_e4m3_unpack(uchar(u.z >>  0u)), kont_fp8_e4m3_unpack(uchar(u.z >>  8u)),
                           kont_fp8_e4m3_unpack(uchar(u.z >> 16u)), kont_fp8_e4m3_unpack(uchar(u.z >> 24u)));
        float4 w3 = float4(kont_fp8_e4m3_unpack(uchar(u.w >>  0u)), kont_fp8_e4m3_unpack(uchar(u.w >>  8u)),
                           kont_fp8_e4m3_unpack(uchar(u.w >> 16u)), kont_fp8_e4m3_unpack(uchar(u.w >> 24u)));
        if (scale_off == 0ul) {
            return dot(x0, w0) + dot(x1, w1) + dot(x2, w2) + dot(x3, w3);
        }
        device const uint* meta = (device const uint*)(W + scale_off);
        uint br = meta[0], bc = meta[1], scols = meta[2];
        device const float* sc = (device const float*)(W + scale_off + 16ul);
        ulong srow = ulong(row / br) * ulong(scols);
        uint sc0 = c0 / bc;
        if (((c0 + 15u) / bc) == sc0) {
            return (dot(x0, w0) + dot(x1, w1) + dot(x2, w2) + dot(x3, w3)) * sc[srow + ulong(sc0)];
        }
        return dot(x0, w0 * float4(sc[srow + ulong((c0 +  0u) / bc)], sc[srow + ulong((c0 +  1u) / bc)],
                                   sc[srow + ulong((c0 +  2u) / bc)], sc[srow + ulong((c0 +  3u) / bc)]))
             + dot(x1, w1 * float4(sc[srow + ulong((c0 +  4u) / bc)], sc[srow + ulong((c0 +  5u) / bc)],
                                   sc[srow + ulong((c0 +  6u) / bc)], sc[srow + ulong((c0 +  7u) / bc)]))
             + dot(x2, w2 * float4(sc[srow + ulong((c0 +  8u) / bc)], sc[srow + ulong((c0 +  9u) / bc)],
                                   sc[srow + ulong((c0 + 10u) / bc)], sc[srow + ulong((c0 + 11u) / bc)]))
             + dot(x3, w3 * float4(sc[srow + ulong((c0 + 12u) / bc)], sc[srow + ulong((c0 + 13u) / bc)],
                                   sc[srow + ulong((c0 + 14u) / bc)], sc[srow + ulong((c0 + 15u) / bc)]));
    }
};

struct KontFastQ80 {
    static inline float dot_16(device const uchar* W, ulong scale_off, uint row, uint K,
                               uint c0, float4 x0, float4 x1, float4 x2, float4 x3) {
        (void)scale_off;
        ulong nb  = ulong(K >> 5u);
        ulong blk = ulong(c0 >> 5u);
        uint  h16 = (c0 >> 4u) & 1u;
        device const uchar* bp = W + (ulong(row) * nb + blk) * 34ul;
        float d = kont_f16_le_to_f32(bp[0], bp[1]);
        device const char* qs = (device const char*)(bp + 2u + (h16 << 4u));
        float s = dot(x0, float4(float(qs[ 0]), float(qs[ 1]), float(qs[ 2]), float(qs[ 3])))
                + dot(x1, float4(float(qs[ 4]), float(qs[ 5]), float(qs[ 6]), float(qs[ 7])))
                + dot(x2, float4(float(qs[ 8]), float(qs[ 9]), float(qs[10]), float(qs[11])))
                + dot(x3, float4(float(qs[12]), float(qs[13]), float(qs[14]), float(qs[15])));
        return s * d;
    }
};

struct KontFastQ4KM {
    static inline float dot_16(device const uchar* W, ulong scale_off, uint row, uint K,
                               uint c0, float4 x0, float4 x1, float4 x2, float4 x3) {
        (void)scale_off;
        ulong nb  = ulong(K >> 8u);
        ulong blk = ulong(c0 >> 8u);
        uint  inb = c0 & 255u;
        device const uchar* bp = W + (ulong(row) * nb + blk) * 144ul;
        float d    = kont_f16_le_to_f32(bp[0], bp[1]);
        float dmin = kont_f16_le_to_f32(bp[2], bp[3]);
        uint sc, mn;
        kont_q4k_scale_min(bp + 4u, inb >> 5u, sc, mn);
        float ds = d * float(sc);
        float dm = dmin * float(mn);
        uint  g  = inb >> 6u;
        uint  hi = (inb & 32u) ? 4u : 0u;
        device const uchar* qg = bp + 16u + g * 32u + (inb & 16u);
        float4 q0 = float4(float((uint(qg[ 0]) >> hi) & 0xFu), float((uint(qg[ 1]) >> hi) & 0xFu),
                           float((uint(qg[ 2]) >> hi) & 0xFu), float((uint(qg[ 3]) >> hi) & 0xFu));
        float4 q1 = float4(float((uint(qg[ 4]) >> hi) & 0xFu), float((uint(qg[ 5]) >> hi) & 0xFu),
                           float((uint(qg[ 6]) >> hi) & 0xFu), float((uint(qg[ 7]) >> hi) & 0xFu));
        float4 q2 = float4(float((uint(qg[ 8]) >> hi) & 0xFu), float((uint(qg[ 9]) >> hi) & 0xFu),
                           float((uint(qg[10]) >> hi) & 0xFu), float((uint(qg[11]) >> hi) & 0xFu));
        float4 q3 = float4(float((uint(qg[12]) >> hi) & 0xFu), float((uint(qg[13]) >> hi) & 0xFu),
                           float((uint(qg[14]) >> hi) & 0xFu), float((uint(qg[15]) >> hi) & 0xFu));
        return dot(x0, q0 * ds - dm) + dot(x1, q1 * ds - dm)
             + dot(x2, q2 * ds - dm) + dot(x3, q3 * ds - dm);
    }
};

struct KontFastQ6K {
    static inline float dot_16(device const uchar* W, ulong scale_off, uint row, uint K,
                               uint c0, float4 x0, float4 x1, float4 x2, float4 x3) {
        (void)scale_off;
        ulong nb  = ulong(K >> 8u);
        ulong blk = ulong(c0 >> 8u);
        uint  inb = c0 & 255u;
        device const uchar* bp = W + (ulong(row) * nb + blk) * 210ul;
        uint half_i = inb >> 7u;
        uint rem    = inb & 127u;
        uint quad   = rem >> 5u;
        uint l0     = rem & 16u;
        device const uchar* ql = bp + half_i * 64u + ((quad & 1u) ? 32u : 0u) + l0;
        device const uchar* qh = bp + 128u + half_i * 32u + l0;
        device const char*  sc = (device const char*)(bp + 192u) + half_i * 8u;
        float ds = kont_f16_le_to_f32(bp[208], bp[209]) * float(sc[(l0 >> 4u) + quad * 2u]);
        uint ql_sh = (quad >= 2u) ? 4u : 0u;
        uint qh_sh = quad * 2u;
        float s = 0.0f;
        float4 xs[4] = { x0, x1, x2, x3 };
        #pragma unroll
        for (uint q = 0u; q < 4u; ++q) {
            uint k0 = q * 4u;
            int q0 = int(((uint(ql[k0 + 0u]) >> ql_sh) & 0xFu) | (((uint(qh[k0 + 0u]) >> qh_sh) & 3u) << 4u)) - 32;
            int q1 = int(((uint(ql[k0 + 1u]) >> ql_sh) & 0xFu) | (((uint(qh[k0 + 1u]) >> qh_sh) & 3u) << 4u)) - 32;
            int q2 = int(((uint(ql[k0 + 2u]) >> ql_sh) & 0xFu) | (((uint(qh[k0 + 2u]) >> qh_sh) & 3u) << 4u)) - 32;
            int q3 = int(((uint(ql[k0 + 3u]) >> ql_sh) & 0xFu) | (((uint(qh[k0 + 3u]) >> qh_sh) & 3u) << 4u)) - 32;
            s += dot(xs[q], float4(float(q0), float(q1), float(q2), float(q3)));
        }
        return s * ds;
    }
};

struct KontFastMxfp4 {
    static inline float dot_16(device const uchar* W, ulong scale_off, uint row, uint K,
                               uint c0, float4 x0, float4 x1, float4 x2, float4 x3) {
        (void)scale_off;
        ulong nb  = ulong(K >> 5u);
        ulong blk = ulong(c0 >> 5u);
        uint  h16 = (c0 >> 4u) & 1u;
        device const uchar* bp = W + (ulong(row) * nb + blk) * 17ul;
        float sc = kont_e8m0_to_f32(bp[0]);
        device const uchar* qs = bp + 1u;
        uint sh = h16 ? 4u : 0u;
        float s = dot(x0, float4(kont_mxfp4_e2m1_to_f32((uint(qs[ 0]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[ 1]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[ 2]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[ 3]) >> sh) & 0xFu)))
                + dot(x1, float4(kont_mxfp4_e2m1_to_f32((uint(qs[ 4]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[ 5]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[ 6]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[ 7]) >> sh) & 0xFu)))
                + dot(x2, float4(kont_mxfp4_e2m1_to_f32((uint(qs[ 8]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[ 9]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[10]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[11]) >> sh) & 0xFu)))
                + dot(x3, float4(kont_mxfp4_e2m1_to_f32((uint(qs[12]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[13]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[14]) >> sh) & 0xFu),
                                 kont_mxfp4_e2m1_to_f32((uint(qs[15]) >> sh) & 0xFu)));
        return s * sc;
    }
};

struct KontFastPtq1 {
    static inline float dot_16(device const uchar* W, ulong scale_off, uint row, uint K,
                               uint c0, float4 x0, float4 x1, float4 x2, float4 x3) {
        (void)scale_off;
        ulong nb  = ulong(K >> 7u);
        ulong blk = ulong(c0 >> 7u);
        uint  s0  = c0 & 127u;
        device const uchar* bp = W + (ulong(row) * nb + blk) * 28ul;
        float d = kont_f16_le_to_f32(bp[26], bp[27]);
        return dot(x0, float4(kont_ptq1_read_in_block(bp, s0 +  0u, d), kont_ptq1_read_in_block(bp, s0 +  1u, d),
                              kont_ptq1_read_in_block(bp, s0 +  2u, d), kont_ptq1_read_in_block(bp, s0 +  3u, d)))
             + dot(x1, float4(kont_ptq1_read_in_block(bp, s0 +  4u, d), kont_ptq1_read_in_block(bp, s0 +  5u, d),
                              kont_ptq1_read_in_block(bp, s0 +  6u, d), kont_ptq1_read_in_block(bp, s0 +  7u, d)))
             + dot(x2, float4(kont_ptq1_read_in_block(bp, s0 +  8u, d), kont_ptq1_read_in_block(bp, s0 +  9u, d),
                              kont_ptq1_read_in_block(bp, s0 + 10u, d), kont_ptq1_read_in_block(bp, s0 + 11u, d)))
             + dot(x3, float4(kont_ptq1_read_in_block(bp, s0 + 12u, d), kont_ptq1_read_in_block(bp, s0 + 13u, d),
                              kont_ptq1_read_in_block(bp, s0 + 14u, d), kont_ptq1_read_in_block(bp, s0 + 15u, d)));
    }
};

/* =========================================================================
 * 2. Ultra-Lean B=1 Zero-SRAM Direct-Register GEMV & Fused SwiGLU
 * ========================================================================= */

template <typename FastLoader>
inline void kont_msl_fast_gemv_body(
    device const float* A, device const uchar* W, device float* C,
    Q4GemmParams p, uint tgid_x, uint lane)
{
    uint row = tgid_x * 4u + (lane >> 3u);
    if (row >= p.N) return;
    uint sub = lane & 7u;
    float acc = 0.0f;
    uint K = p.K;
    for (uint c0 = sub * 16u; c0 < K; c0 += 128u) {
        device const float4* ap = (device const float4*)(A + ulong(c0));
        acc += FastLoader::dot_16(W, p.qs_offset_bytes, row, K, c0, ap[0], ap[1], ap[2], ap[3]);
    }
    acc += simd_shuffle_xor(acc, 4);
    acc += simd_shuffle_xor(acc, 2);
    acc += simd_shuffle_xor(acc, 1);
    if (sub == 0u) C[ulong(row)] = acc;
}

template <typename FastLoader>
inline void kont_msl_fast_fused_swiglu_body(
    device const float* A, device const uchar* Wg, device const uchar* Wu,
    device float* HB, constant ExtFusedSwigluParams& p, uint tgid_x, uint lane)
{
    uint row = tgid_x * 4u + (lane >> 3u);
    if (row >= p.F) return;
    uint sub = lane & 7u;
    float g = 0.0f, u = 0.0f;
    uint H = p.H;
    for (uint c0 = sub * 16u; c0 < H; c0 += 128u) {
        device const float4* ap = (device const float4*)(A + ulong(c0));
        float4 x0 = ap[0], x1 = ap[1], x2 = ap[2], x3 = ap[3];
        g += FastLoader::dot_16(Wg, p.scale_off_gate, row, H, c0, x0, x1, x2, x3);
        u += FastLoader::dot_16(Wu, p.scale_off_up,   row, H, c0, x0, x1, x2, x3);
    }
    g += simd_shuffle_xor(g, 4); g += simd_shuffle_xor(g, 2); g += simd_shuffle_xor(g, 1);
    u += simd_shuffle_xor(u, 4); u += simd_shuffle_xor(u, 2); u += simd_shuffle_xor(u, 1);
    if (sub == 0u) HB[ulong(row)] = (g / (1.0f + exp(-g))) * u;
}

/* Specialized ultra-fast 8-element (`128B` exact cache line per 8-lane row-group!)
 * BF16 fast paths: 1x `uint4` load/iter, ~16 registers/thread -> 160 GB/s on M2 Pro! */
kernel void kont_msl_fast_gemv_bf16(
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]],
    uint tgid_x [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]])
{
    uint row = tgid_x * 4u + (lane >> 3u);
    if (row >= p.N) return;
    uint sub = lane & 7u;
    float acc = 0.0f;
    device const float4* ap = (device const float4*)A;
    device const uint4*  wp = (device const uint4*)(W + ulong(row) * ulong(p.K) * 2ul);
    uint n8 = p.K >> 3u;
    for (uint i = sub; i < n8; i += 8u) {
        uint4 u = wp[i];
        float4 a0 = ap[i * 2u + 0u];
        float4 a1 = ap[i * 2u + 1u];
        acc += dot(a0, float4(as_type<float>(u.x << 16u), as_type<float>(u.x & 0xFFFF0000u),
                              as_type<float>(u.y << 16u), as_type<float>(u.y & 0xFFFF0000u)))
             + dot(a1, float4(as_type<float>(u.z << 16u), as_type<float>(u.z & 0xFFFF0000u),
                              as_type<float>(u.w << 16u), as_type<float>(u.w & 0xFFFF0000u)));
    }
    acc += simd_shuffle_xor(acc, 4); acc += simd_shuffle_xor(acc, 2); acc += simd_shuffle_xor(acc, 1);
    if (sub == 0u) C[ulong(row)] = acc;
}

kernel void kont_msl_fast_fused_swiglu_bf16(
    device const float* A [[buffer(0)]], device const uchar* Wg [[buffer(1)]],
    device const uchar* Wu [[buffer(2)]], device float* HB [[buffer(3)]],
    constant ExtFusedSwigluParams& p [[buffer(4)]],
    uint tgid_x [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]])
{
    uint row = tgid_x * 4u + (lane >> 3u);
    if (row >= p.F) return;
    uint sub = lane & 7u;
    float g = 0.0f, u = 0.0f;
    device const float4* ap  = (device const float4*)A;
    device const uint4*  wgp = (device const uint4*)(Wg + ulong(row) * ulong(p.H) * 2ul);
    device const uint4*  wup = (device const uint4*)(Wu + ulong(row) * ulong(p.H) * 2ul);
    uint n8 = p.H >> 3u;
    for (uint i = sub; i < n8; i += 8u) {
        float4 a0 = ap[i * 2u + 0u];
        float4 a1 = ap[i * 2u + 1u];
        uint4 ug = wgp[i];
        g += dot(a0, float4(as_type<float>(ug.x << 16u), as_type<float>(ug.x & 0xFFFF0000u),
                            as_type<float>(ug.y << 16u), as_type<float>(ug.y & 0xFFFF0000u)))
           + dot(a1, float4(as_type<float>(ug.z << 16u), as_type<float>(ug.z & 0xFFFF0000u),
                            as_type<float>(ug.w << 16u), as_type<float>(ug.w & 0xFFFF0000u)));
        uint4 uu = wup[i];
        u += dot(a0, float4(as_type<float>(uu.x << 16u), as_type<float>(uu.x & 0xFFFF0000u),
                            as_type<float>(uu.y << 16u), as_type<float>(uu.y & 0xFFFF0000u)))
           + dot(a1, float4(as_type<float>(uu.z << 16u), as_type<float>(uu.z & 0xFFFF0000u),
                            as_type<float>(uu.w << 16u), as_type<float>(uu.w & 0xFFFF0000u)));
    }
    g += simd_shuffle_xor(g, 4); g += simd_shuffle_xor(g, 2); g += simd_shuffle_xor(g, 1);
    u += simd_shuffle_xor(u, 4); u += simd_shuffle_xor(u, 2); u += simd_shuffle_xor(u, 1);
    if (sub == 0u) HB[ulong(row)] = (g / (1.0f + exp(-g))) * u;
}

kernel void kont_msl_fast_fused_multi_bf16(
    device const float* A  [[buffer(0)]],
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]],
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]],
    device float*       C0 [[buffer(5)]], device float*       C1 [[buffer(6)]],
    device float*       C2 [[buffer(7)]], device float*       C3 [[buffer(8)]],
    constant ExtFusedMultiProjParams& p [[buffer(9)]],
    uint tgid_x [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]])
{
    device const uchar* W_sel; device float* C_sel; Q4GemmParams gp; uint local_x;
    kont_select_multi_proj(W0, W1, W2, W3, C0, C1, C2, C3, p, tgid_x, W_sel, C_sel, gp, local_x);
    uint row = local_x * 4u + (lane >> 3u);
    if (row >= gp.N) return;
    uint sub = lane & 7u;
    float acc = 0.0f;
    device const float4* ap = (device const float4*)A;
    device const uint4*  wp = (device const uint4*)(W_sel + ulong(row) * ulong(gp.K) * 2ul);
    uint n8 = gp.K >> 3u;
    for (uint i = sub; i < n8; i += 8u) {
        uint4 u = wp[i];
        float4 a0 = ap[i * 2u + 0u];
        float4 a1 = ap[i * 2u + 1u];
        acc += dot(a0, float4(as_type<float>(u.x << 16u), as_type<float>(u.x & 0xFFFF0000u),
                              as_type<float>(u.y << 16u), as_type<float>(u.y & 0xFFFF0000u)))
             + dot(a1, float4(as_type<float>(u.z << 16u), as_type<float>(u.z & 0xFFFF0000u),
                              as_type<float>(u.w << 16u), as_type<float>(u.w & 0xFFFF0000u)));
    }
    acc += simd_shuffle_xor(acc, 4); acc += simd_shuffle_xor(acc, 2); acc += simd_shuffle_xor(acc, 1);
    if (sub == 0u) C_sel[ulong(row)] = acc;
}

#define KONT_DEFINE_FAST_DECODE_KERNELS(NAME, FAST_LOADER) \
kernel void kont_msl_fast_gemv_##NAME( \
    device const float* A [[buffer(0)]], device const uchar* W [[buffer(1)]], \
    device float* C [[buffer(2)]], constant Q4GemmParams& p [[buffer(3)]], \
    uint tgid_x [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) { \
    kont_msl_fast_gemv_body<FAST_LOADER>(A, W, C, p, tgid_x, lane); \
} \
kernel void kont_msl_fast_fused_swiglu_##NAME( \
    device const float* A [[buffer(0)]], device const uchar* Wg [[buffer(1)]], \
    device const uchar* Wu [[buffer(2)]], device float* HB [[buffer(3)]], \
    constant ExtFusedSwigluParams& p [[buffer(4)]], \
    uint tgid_x [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) { \
    kont_msl_fast_fused_swiglu_body<FAST_LOADER>(A, Wg, Wu, HB, p, tgid_x, lane); \
} \
kernel void kont_msl_fast_fused_multi_##NAME( \
    device const float* A  [[buffer(0)]], \
    device const uchar* W0 [[buffer(1)]], device const uchar* W1 [[buffer(2)]], \
    device const uchar* W2 [[buffer(3)]], device const uchar* W3 [[buffer(4)]], \
    device float*       C0 [[buffer(5)]], device float*       C1 [[buffer(6)]], \
    device float*       C2 [[buffer(7)]], device float*       C3 [[buffer(8)]], \
    constant ExtFusedMultiProjParams& p [[buffer(9)]], \
    uint tgid_x [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]]) { \
    device const uchar* W_sel; device float* C_sel; Q4GemmParams gp; uint local_x; \
    kont_select_multi_proj(W0, W1, W2, W3, C0, C1, C2, C3, p, tgid_x, W_sel, C_sel, gp, local_x); \
    kont_msl_fast_gemv_body<FAST_LOADER>(A, W_sel, C_sel, gp, local_x, lane); \
}

KONT_DEFINE_FAST_DECODE_KERNELS(fp8_e4m3, KontFastFp8E4m3)
KONT_DEFINE_FAST_DECODE_KERNELS(q8_0,     KontFastQ80)
KONT_DEFINE_FAST_DECODE_KERNELS(q4_k,     KontFastQ4KM)
KONT_DEFINE_FAST_DECODE_KERNELS(q6_k,     KontFastQ6K)
KONT_DEFINE_FAST_DECODE_KERNELS(mxfp4,    KontFastMxfp4)
KONT_DEFINE_FAST_DECODE_KERNELS(ptq1_0,   KontFastPtq1)
#undef KONT_DEFINE_FAST_DECODE_KERNELS
)";

#endif /* KONTINUUM_SHADERS_DECODE_FAST_H */
