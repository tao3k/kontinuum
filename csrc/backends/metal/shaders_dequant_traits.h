/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Single-Source-of-Truth Metal Shading Language (MSL) 8-Dtype Dequantization
 * Traits Header (ADR-0022; Quint Spec #30; Lean Theorem 106):
 *   - Shared branchless scalar helpers (`BF16`, `F16`, branchless `select()`
 *     `FP8_E4M3` with zero `ldexp()`, `Q4_K_M` scale/min unpack, 5-step
 *     canonical `kont_simd_reduce_sum_0ulp`)
 *   - Unified 8-Dtype C++14 `DequantLoader` Trait Structs (`F32`, `F16`,
 *     Split-SoA `Q4_0`, `BF16`, `FP8_E4M3`, `Q8_0`, `Q4_K_M`, byte-safe `Q6_K`)
 *   - Shared total 8-Dtype element reader `kont_read_wt_elem_8dt` (zero
 *     silent-zero fallthrough across all 8 production weight dtypes)
 *
 * Included identically by BOTH dense `shaders_quant_ext.h` (via `metal_runtime.m`)
 * and orthogonal MLA / Grouped-AMX Sparse MoE `shaders_mla_moe.h` (via `metal_mla_moe.m`).
 */

#ifndef KONTINUUM_SHADERS_DEQUANT_TRAITS_H
#define KONTINUUM_SHADERS_DEQUANT_TRAITS_H

static NSString *const kKontinuumMslDequantTraitsPart = @R"(

static inline float kont_bf16_bits_to_f32(ushort b) {
    return as_type<float>(uint(b) << 16u);
}

static inline float kont_f16_le_to_f32(uchar lo, uchar hi) {
    ushort bits = ushort(lo) | (ushort(hi) << 8u);
    return float(as_type<half>(bits));
}

/* Branchless IEEE FP8 E4M3FN decoder (zero ldexp(), zero warp divergence). */
static inline float kont_fp8_e4m3_unpack(uchar bits) {
    uint u    = uint(bits);
    uint sign = (u & 0x80u) << 24u;
    uint em   = u & 0x7Fu;
    uint norm = sign | ((em + (120u << 3u)) << 20u);
    uint subn = sign | as_type<uint>(float(em) * 0.001953125f);
    uint raw  = select(norm, subn, em < 8u);
    return select(as_type<float>(raw), 0.0f, em == 0x7Fu);
}

/* Branchless OCP E8M0 shared exponent + FP4 E2M1 decoders (ADR-0030):
 *   e == 0   -> 2^-127 (0x00400000u)
 *   1..254   -> 2^(e - 127)
 *   e == 255 -> 0.0f (fail-closed deterministic zero, zero NaN propagation) */
static inline float kont_e8m0_to_f32(uchar e) {
    uint u = uint(e);
    uint bits = select(u << 23u, 0x00400000u, u == 0u);
    return select(as_type<float>(bits), 0.0f, u == 255u);
}

constant float k_kont_mxfp4_e2m1_lut[16] = {
     0.0f,  0.5f,  1.0f,  1.5f,  2.0f,  3.0f,  4.0f,  6.0f,
     0.0f, -0.5f, -1.0f, -1.5f, -2.0f, -3.0f, -4.0f, -6.0f
};

static inline float kont_mxfp4_e2m1_to_f32(uint nib) {
    return k_kont_mxfp4_e2m1_lut[nib & 0xFu];
}

/* Parametric 2D block-wise FP8 inverse scale lookup (ADR-0025, Lean Thm 116):
 * When `scale_off == 0ul`, returns 1.0f with zero extra memory reads. */
static inline float kont_fp8_block_scale(device const uchar* W_raw, ulong scale_off, uint row, uint col) {
    if (scale_off == 0ul) return 1.0f;
    device const uint* meta = (device const uint*)(W_raw + scale_off);
    uint br    = meta[0];
    uint bc    = meta[1];
    uint scols = meta[2];
    device const float* sc = (device const float*)(W_raw + scale_off + 16ul);
    return sc[ulong(row / br) * ulong(scols) + ulong(col / bc)];
}

static inline float kont_simd_reduce_sum_0ulp(float v) {
    v = v + simd_shuffle_down(v, 16);
    v = v + simd_shuffle_down(v, 8);
    v = v + simd_shuffle_down(v, 4);
    v = v + simd_shuffle_down(v, 2);
    v = v + simd_shuffle_down(v, 1);
    return v;
}

static inline void kont_q4k_scale_min(device const uchar* sba, uint sub,
                                      thread uint& sc, thread uint& mn) {
    if (sub < 4u) {
        sc = uint(sba[sub] & 63u);
        mn = uint(sba[sub + 4u] & 63u);
    } else {
        sc = uint(sba[sub + 4u] & 0xFu) | (uint(sba[sub - 4u] >> 6u) << 4u);
        mn = uint(sba[sub + 4u] >> 4u)  | (uint(sba[sub] >> 6u) << 4u);
    }
}

/* =========================================================================
 * Unified 8-Dtype DequantLoader Traits (16 Contiguous Weights/Call)
 * Signature: load_16(W_raw, q4_qs_off, ng, N_lim, k_base, K, h16, dst16)
 * Strict out-of-bounds zero-padding for ng >= N_lim or k >= K.
 * ========================================================================= */

struct KontF32Loader {
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        (void)q4_qs_off;
        uint c0 = k_base + (h16 << 4u);
        if (ng < N && c0 + 15u < K) {
            device const float* wp = (device const float*)W_raw + ulong(ng) * ulong(K) + ulong(c0);
            if ((K & 3u) == 0u) {
                #pragma unroll
                for (uint j = 0u; j < 16u; j += 4u)
                    *(threadgroup float4*)(dst16 + j) = *(device const float4*)(wp + j);
            } else {
                #pragma unroll
                for (uint j = 0u; j < 16u; j += 4u)
                    *(threadgroup float4*)(dst16 + j) = float4(wp[j], wp[j + 1u], wp[j + 2u], wp[j + 3u]);
            }
        } else {
            device const float* wr = (device const float*)W_raw + ulong(ng) * ulong(K);
            for (uint j = 0u; j < 16u; ++j)
                dst16[j] = (ng < N && c0 + j < K) ? wr[c0 + j] : 0.0f;
        }
    }
};

struct KontF16Loader {
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        (void)q4_qs_off;
        uint c0 = k_base + (h16 << 4u);
        if (ng < N && c0 + 15u < K) {
            device const half* wp = (device const half*)W_raw + ulong(ng) * ulong(K) + ulong(c0);
            if ((K & 7u) == 0u) {
                /* ADR-0037: 2x 128-bit (`uint4`) coalesced global loads for 16 F16 weights. */
                device const uint4* wp4 = (device const uint4*)wp;
                uint4 u0 = wp4[0];
                uint4 u1 = wp4[1];
                *(threadgroup float4*)(dst16 +  0u) = float4(float2(as_type<half2>(u0.x)), float2(as_type<half2>(u0.y)));
                *(threadgroup float4*)(dst16 +  4u) = float4(float2(as_type<half2>(u0.z)), float2(as_type<half2>(u0.w)));
                *(threadgroup float4*)(dst16 +  8u) = float4(float2(as_type<half2>(u1.x)), float2(as_type<half2>(u1.y)));
                *(threadgroup float4*)(dst16 + 12u) = float4(float2(as_type<half2>(u1.z)), float2(as_type<half2>(u1.w)));
            } else if ((K & 3u) == 0u) {
                #pragma unroll
                for (uint j = 0u; j < 16u; j += 4u)
                    *(threadgroup float4*)(dst16 + j) = float4(*(device const half4*)(wp + j));
            } else {
                #pragma unroll
                for (uint j = 0u; j < 16u; j += 4u)
                    *(threadgroup float4*)(dst16 + j) = float4(float(wp[j]), float(wp[j + 1u]), float(wp[j + 2u]), float(wp[j + 3u]));
            }
        } else {
            device const half* wr = (device const half*)W_raw + ulong(ng) * ulong(K);
            for (uint j = 0u; j < 16u; ++j)
                dst16[j] = (ng < N && c0 + j < K) ? float(wr[c0 + j]) : 0.0f;
        }
    }
};

struct KontQ40Loader {
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        if (ng < N && k_base < K) {
            ulong nb   = ulong(K >> 5u);
            ulong blk  = ulong(k_base >> 5u);
            ulong bidx = ulong(ng) * nb + blk;
            device const uint* qs = (device const uint*)W_raw;
            device const half* sc = (device const half*)(W_raw + q4_qs_off);
            float d  = float(sc[bidx]);
            uint  w0 = qs[bidx * 4ul + ulong(h16 * 2u + 0u)];
            uint  w1 = qs[bidx * 4ul + ulong(h16 * 2u + 1u)];
            *(threadgroup float4*)(dst16 +  0u) = float4(
                float(int((w0 >>  0u) & 0xFu) - 8) * d, float(int((w0 >>  4u) & 0xFu) - 8) * d,
                float(int((w0 >>  8u) & 0xFu) - 8) * d, float(int((w0 >> 12u) & 0xFu) - 8) * d);
            *(threadgroup float4*)(dst16 +  4u) = float4(
                float(int((w0 >> 16u) & 0xFu) - 8) * d, float(int((w0 >> 20u) & 0xFu) - 8) * d,
                float(int((w0 >> 24u) & 0xFu) - 8) * d, float(int((w0 >> 28u) & 0xFu) - 8) * d);
            *(threadgroup float4*)(dst16 +  8u) = float4(
                float(int((w1 >>  0u) & 0xFu) - 8) * d, float(int((w1 >>  4u) & 0xFu) - 8) * d,
                float(int((w1 >>  8u) & 0xFu) - 8) * d, float(int((w1 >> 12u) & 0xFu) - 8) * d);
            *(threadgroup float4*)(dst16 + 12u) = float4(
                float(int((w1 >> 16u) & 0xFu) - 8) * d, float(int((w1 >> 20u) & 0xFu) - 8) * d,
                float(int((w1 >> 24u) & 0xFu) - 8) * d, float(int((w1 >> 28u) & 0xFu) - 8) * d);
        } else {
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) *(threadgroup float4*)(dst16 + j) = float4(0.0f);
        }
    }
};

struct KontBf16Loader {
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        (void)q4_qs_off;
        uint c0 = k_base + (h16 << 4u);
        if (ng < N && c0 + 15u < K) {
            device const ushort* wp = (device const ushort*)W_raw + ulong(ng) * ulong(K) + ulong(c0);
            if ((K & 7u) == 0u) {
                /* ADR-0037: 2x 128-bit (`uint4`) coalesced loads + zero-shift odd-element BF16 unpack. */
                device const uint4* wp4 = (device const uint4*)wp;
                uint4 u0 = wp4[0];
                uint4 u1 = wp4[1];
                *(threadgroup float4*)(dst16 +  0u) = float4(
                    as_type<float>((u0.x & 0xFFFFu) << 16u), as_type<float>(u0.x & 0xFFFF0000u),
                    as_type<float>((u0.y & 0xFFFFu) << 16u), as_type<float>(u0.y & 0xFFFF0000u));
                *(threadgroup float4*)(dst16 +  4u) = float4(
                    as_type<float>((u0.z & 0xFFFFu) << 16u), as_type<float>(u0.z & 0xFFFF0000u),
                    as_type<float>((u0.w & 0xFFFFu) << 16u), as_type<float>(u0.w & 0xFFFF0000u));
                *(threadgroup float4*)(dst16 +  8u) = float4(
                    as_type<float>((u1.x & 0xFFFFu) << 16u), as_type<float>(u1.x & 0xFFFF0000u),
                    as_type<float>((u1.y & 0xFFFFu) << 16u), as_type<float>(u1.y & 0xFFFF0000u));
                *(threadgroup float4*)(dst16 + 12u) = float4(
                    as_type<float>((u1.z & 0xFFFFu) << 16u), as_type<float>(u1.z & 0xFFFF0000u),
                    as_type<float>((u1.w & 0xFFFFu) << 16u), as_type<float>(u1.w & 0xFFFF0000u));
            } else if ((K & 3u) == 0u) {
                #pragma unroll
                for (uint j = 0u; j < 16u; j += 4u) {
                    ushort4 b = *(device const ushort4*)(wp + j);
                    *(threadgroup float4*)(dst16 + j) = float4(
                        kont_bf16_bits_to_f32(b.x), kont_bf16_bits_to_f32(b.y),
                        kont_bf16_bits_to_f32(b.z), kont_bf16_bits_to_f32(b.w));
                }
            } else {
                #pragma unroll
                for (uint j = 0u; j < 16u; j += 4u) {
                    *(threadgroup float4*)(dst16 + j) = float4(
                        kont_bf16_bits_to_f32(wp[j + 0u]), kont_bf16_bits_to_f32(wp[j + 1u]),
                        kont_bf16_bits_to_f32(wp[j + 2u]), kont_bf16_bits_to_f32(wp[j + 3u]));
                }
            }
        } else {
            device const ushort* wr = (device const ushort*)W_raw + ulong(ng) * ulong(K);
            for (uint j = 0u; j < 16u; ++j)
                dst16[j] = (ng < N && c0 + j < K) ? kont_bf16_bits_to_f32(wr[c0 + j]) : 0.0f;
        }
    }
};

struct KontFp8E4m3Loader {
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        uint c0 = k_base + (h16 << 4u);
        if (ng < N && c0 + 15u < K) {
            device const uchar* wp = W_raw + ulong(ng) * ulong(K) + ulong(c0);
            if (q4_qs_off == 0ul) {
                if ((K & 15u) == 0u) {
                    /* ADR-0037: Single 128-bit (`uint4`) coalesced load for all 16 FP8 weights. */
                    uint4 w = *(device const uint4*)wp;
                    *(threadgroup float4*)(dst16 +  0u) = float4(
                        kont_fp8_e4m3_unpack(uchar(w.x)),       kont_fp8_e4m3_unpack(uchar(w.x >> 8u)),
                        kont_fp8_e4m3_unpack(uchar(w.x >> 16u)), kont_fp8_e4m3_unpack(uchar(w.x >> 24u)));
                    *(threadgroup float4*)(dst16 +  4u) = float4(
                        kont_fp8_e4m3_unpack(uchar(w.y)),       kont_fp8_e4m3_unpack(uchar(w.y >> 8u)),
                        kont_fp8_e4m3_unpack(uchar(w.y >> 16u)), kont_fp8_e4m3_unpack(uchar(w.y >> 24u)));
                    *(threadgroup float4*)(dst16 +  8u) = float4(
                        kont_fp8_e4m3_unpack(uchar(w.z)),       kont_fp8_e4m3_unpack(uchar(w.z >> 8u)),
                        kont_fp8_e4m3_unpack(uchar(w.z >> 16u)), kont_fp8_e4m3_unpack(uchar(w.z >> 24u)));
                    *(threadgroup float4*)(dst16 + 12u) = float4(
                        kont_fp8_e4m3_unpack(uchar(w.w)),       kont_fp8_e4m3_unpack(uchar(w.w >> 8u)),
                        kont_fp8_e4m3_unpack(uchar(w.w >> 16u)), kont_fp8_e4m3_unpack(uchar(w.w >> 24u)));
                } else if ((K & 3u) == 0u) {
                    #pragma unroll
                    for (uint j = 0u; j < 16u; j += 4u) {
                        uchar4 b = *(device const uchar4*)(wp + j);
                        *(threadgroup float4*)(dst16 + j) = float4(
                            kont_fp8_e4m3_unpack(b.x), kont_fp8_e4m3_unpack(b.y),
                            kont_fp8_e4m3_unpack(b.z), kont_fp8_e4m3_unpack(b.w));
                    }
                } else {
                    #pragma unroll
                    for (uint j = 0u; j < 16u; j += 4u) {
                        *(threadgroup float4*)(dst16 + j) = float4(
                            kont_fp8_e4m3_unpack(wp[j + 0u]), kont_fp8_e4m3_unpack(wp[j + 1u]),
                            kont_fp8_e4m3_unpack(wp[j + 2u]), kont_fp8_e4m3_unpack(wp[j + 3u]));
                    }
                }
            } else {
                device const uint* meta = (device const uint*)(W_raw + q4_qs_off);
                uint br = meta[0], bc = meta[1], scols = meta[2];
                device const float* srow = (device const float*)(W_raw + q4_qs_off + 16ul) + ulong(ng / br) * ulong(scols);
                uint b0 = c0 / bc;
                if ((c0 + 15u) / bc == b0) {
                    float sc = srow[b0];
                    if ((K & 15u) == 0u) {
                        /* ADR-0037: 16x fewer global load instructions on 2D block-scaled FP8! */
                        uint4 w = *(device const uint4*)wp;
                        *(threadgroup float4*)(dst16 +  0u) = float4(
                            kont_fp8_e4m3_unpack(uchar(w.x))        * sc, kont_fp8_e4m3_unpack(uchar(w.x >> 8u))  * sc,
                            kont_fp8_e4m3_unpack(uchar(w.x >> 16u)) * sc, kont_fp8_e4m3_unpack(uchar(w.x >> 24u)) * sc);
                        *(threadgroup float4*)(dst16 +  4u) = float4(
                            kont_fp8_e4m3_unpack(uchar(w.y))        * sc, kont_fp8_e4m3_unpack(uchar(w.y >> 8u))  * sc,
                            kont_fp8_e4m3_unpack(uchar(w.y >> 16u)) * sc, kont_fp8_e4m3_unpack(uchar(w.y >> 24u)) * sc);
                        *(threadgroup float4*)(dst16 +  8u) = float4(
                            kont_fp8_e4m3_unpack(uchar(w.z))        * sc, kont_fp8_e4m3_unpack(uchar(w.z >> 8u))  * sc,
                            kont_fp8_e4m3_unpack(uchar(w.z >> 16u)) * sc, kont_fp8_e4m3_unpack(uchar(w.z >> 24u)) * sc);
                        *(threadgroup float4*)(dst16 + 12u) = float4(
                            kont_fp8_e4m3_unpack(uchar(w.w))        * sc, kont_fp8_e4m3_unpack(uchar(w.w >> 8u))  * sc,
                            kont_fp8_e4m3_unpack(uchar(w.w >> 16u)) * sc, kont_fp8_e4m3_unpack(uchar(w.w >> 24u)) * sc);
                    } else {
                        #pragma unroll
                        for (uint j = 0u; j < 16u; j += 4u) {
                            *(threadgroup float4*)(dst16 + j) = float4(
                                kont_fp8_e4m3_unpack(wp[j + 0u]) * sc, kont_fp8_e4m3_unpack(wp[j + 1u]) * sc,
                                kont_fp8_e4m3_unpack(wp[j + 2u]) * sc, kont_fp8_e4m3_unpack(wp[j + 3u]) * sc);
                        }
                    }
                } else {
                    for (uint j = 0u; j < 16u; ++j) {
                        dst16[j] = kont_fp8_e4m3_unpack(wp[j]) * srow[(c0 + j) / bc];
                    }
                }
            }
        } else {
            device const uchar* wr = W_raw + ulong(ng) * ulong(K);
            for (uint j = 0u; j < 16u; ++j)
                dst16[j] = (ng < N && c0 + j < K)
                    ? (kont_fp8_e4m3_unpack(wr[c0 + j]) * kont_fp8_block_scale(W_raw, q4_qs_off, ng, c0 + j))
                    : 0.0f;
        }
    }
};

struct KontQ80Loader {
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        (void)q4_qs_off;
        if (ng < N && k_base < K) {
            ulong nb  = ulong(K >> 5u);
            ulong blk = ulong(k_base >> 5u);
            device const uchar* bp = W_raw + (ulong(ng) * nb + blk) * 34ul;
            float d = kont_f16_le_to_f32(bp[0], bp[1]);
            device const char* qp = (device const char*)(bp + 2u + (h16 << 4u));
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) {
                *(threadgroup float4*)(dst16 + j) = float4(
                    float(qp[j + 0u]) * d, float(qp[j + 1u]) * d,
                    float(qp[j + 2u]) * d, float(qp[j + 3u]) * d);
            }
        } else {
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) *(threadgroup float4*)(dst16 + j) = float4(0.0f);
        }
    }
};

struct KontQ4KMLoader {
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        (void)q4_qs_off;
        if (ng < N && k_base < K) {
            ulong nb  = ulong(K >> 8u);
            ulong sb  = ulong(k_base >> 8u);
            uint  sub = (k_base >> 5u) & 7u;
            uint  g   = sub >> 1u;
            bool  hi  = ((sub & 1u) != 0u);
            device const uchar* bp = W_raw + (ulong(ng) * nb + sb) * 144ul;
            float d    = kont_f16_le_to_f32(bp[0], bp[1]);
            float dmin = kont_f16_le_to_f32(bp[2], bp[3]);
            uint sc, mn;
            kont_q4k_scale_min(bp + 4u, sub, sc, mn);
            float d_eff = d * float(sc);
            float m_eff = dmin * float(mn);
            device const uchar* qp = bp + 16u + g * 32u + (h16 << 4u);
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) {
                uchar b0 = qp[j + 0u], b1 = qp[j + 1u], b2 = qp[j + 2u], b3 = qp[j + 3u];
                float4 qv = hi
                    ? float4(float(b0 >> 4u), float(b1 >> 4u), float(b2 >> 4u), float(b3 >> 4u))
                    : float4(float(b0 & 0xFu), float(b1 & 0xFu), float(b2 & 0xFu), float(b3 & 0xFu));
                *(threadgroup float4*)(dst16 + j) = d_eff * qv - m_eff;
            }
        } else {
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) *(threadgroup float4*)(dst16 + j) = float4(0.0f);
        }
    }
};

struct KontQ6KLoader {
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        (void)q4_qs_off;
        if (ng < N && k_base < K) {
            ulong nb     = ulong(K >> 8u);
            ulong sb     = ulong(k_base >> 8u);
            uint  sub    = (k_base >> 5u) & 7u;
            uint  half_i = sub >> 2u;
            uint  quad   = sub & 3u;
            device const uchar* bp = W_raw + (ulong(ng) * nb + sb) * 210ul;
            float d = kont_f16_le_to_f32(bp[208], bp[209]);
            device const char* sc = (device const char*)(bp + 192u) + half_i * 8u;
            float ds = d * float(sc[quad * 2u + h16]);
            uint l0 = h16 << 4u;
            device const uchar* ql = bp + half_i * 64u + ((quad & 1u) ? 32u : 0u) + l0;
            device const uchar* qh = bp + 128u + half_i * 32u + l0;
            uint ql_sh = (quad >= 2u) ? 4u : 0u;
            uint qh_sh = quad * 2u;
            /* block_q6_K is 210 bytes (210 % 4 == 2), so use byte-safe scalar loads. */
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) {
                int q0 = int(((uint(ql[j + 0u]) >> ql_sh) & 0xFu) | (((uint(qh[j + 0u]) >> qh_sh) & 3u) << 4u)) - 32;
                int q1 = int(((uint(ql[j + 1u]) >> ql_sh) & 0xFu) | (((uint(qh[j + 1u]) >> qh_sh) & 3u) << 4u)) - 32;
                int q2 = int(((uint(ql[j + 2u]) >> ql_sh) & 0xFu) | (((uint(qh[j + 2u]) >> qh_sh) & 3u) << 4u)) - 32;
                int q3 = int(((uint(ql[j + 3u]) >> ql_sh) & 0xFu) | (((uint(qh[j + 3u]) >> qh_sh) & 3u) << 4u)) - 32;
                *(threadgroup float4*)(dst16 + j) = float4(
                    ds * float(q0), ds * float(q1), ds * float(q2), ds * float(q3));
            }
        } else {
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) *(threadgroup float4*)(dst16 + j) = float4(0.0f);
        }
    }
};

struct KontMxfp4Loader {
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        (void)q4_qs_off;
        if (ng < N && k_base < K) {
            ulong nb  = ulong(K >> 5u);
            ulong blk = ulong(k_base >> 5u);
            device const uchar* bp = W_raw + (ulong(ng) * nb + blk) * 17ul;
            float s = kont_e8m0_to_f32(bp[0]);
            device const uchar* qs = bp + 1u;
            uint sh = (h16 == 0u) ? 0u : 4u;
            /* block_mxfp4 is 17 bytes (17 % 4 == 1), so use byte-safe scalar loads. */
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) {
                uchar b0 = qs[j + 0u], b1 = qs[j + 1u], b2 = qs[j + 2u], b3 = qs[j + 3u];
                *(threadgroup float4*)(dst16 + j) = float4(
                    kont_mxfp4_e2m1_to_f32((uint(b0) >> sh) & 0xFu) * s,
                    kont_mxfp4_e2m1_to_f32((uint(b1) >> sh) & 0xFu) * s,
                    kont_mxfp4_e2m1_to_f32((uint(b2) >> sh) & 0xFu) * s,
                    kont_mxfp4_e2m1_to_f32((uint(b3) >> sh) & 0xFu) * s);
            }
        } else {
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) *(threadgroup float4*)(dst16 + j) = float4(0.0f);
        }
    }
};

static inline float kont_ptq1_trit_decode(uchar byte_q, uint n, float d) {
    const uchar pow3[5] = { 1u, 3u, 9u, 27u, 81u };
    uchar q = uchar(byte_q * pow3[n]);
    int   t = int((uint(q) * 3u) >> 8u) - 1;
    return float(t) * d;
}

static inline float kont_ptq1_read_in_block(device const uchar* bp, uint sub, float d) {
    if (sub < 80u) {
        return kont_ptq1_trit_decode(bp[sub & 15u], sub >> 4u, d);
    } else if (sub < 120u) {
        uint r = sub - 80u;
        return kont_ptq1_trit_decode(bp[16u + (r & 7u)], r >> 3u, d);
    } else {
        uint r = sub - 120u;
        return kont_ptq1_trit_decode(bp[24u + (r & 1u)], r >> 1u, d);
    }
}

struct KontPtq1Loader {
    static inline float4 decode_u4(uchar4 v, uchar p3, float d) {
        uchar4 q = uchar4(uchar(v.x * p3), uchar(v.y * p3), uchar(v.z * p3), uchar(v.w * p3));
        return float4(
            float(int((uint(q.x) * 3u) >> 8u) - 1) * d,
            float(int((uint(q.y) * 3u) >> 8u) - 1) * d,
            float(int((uint(q.z) * 3u) >> 8u) - 1) * d,
            float(int((uint(q.w) * 3u) >> 8u) - 1) * d);
    }
    static inline void load_16(device const uchar* W_raw, ulong q4_qs_off, uint ng, uint N,
                               uint k_base, uint K, uint h16, threadgroup float* dst16) {
        (void)q4_qs_off;
        if (ng < N && k_base < K) {
            ulong nb  = ulong(K >> 7u);
            ulong blk = ulong(k_base >> 7u);
            device const uchar* bp = W_raw + (ulong(ng) * nb + blk) * 28ul;
            float d = kont_f16_le_to_f32(bp[26], bp[27]);
            uint sub0 = (k_base & 127u) + (h16 << 4u);
            const uchar pow3[5] = { 1u, 3u, 9u, 27u, 81u };
            if (sub0 < 80u) {
                uchar p3 = pow3[sub0 >> 4u];
                device const uchar4* b4 = (device const uchar4*)bp;
                *(threadgroup float4*)(dst16 +  0u) = decode_u4(b4[0], p3, d);
                *(threadgroup float4*)(dst16 +  4u) = decode_u4(b4[1], p3, d);
                *(threadgroup float4*)(dst16 +  8u) = decode_u4(b4[2], p3, d);
                *(threadgroup float4*)(dst16 + 12u) = decode_u4(b4[3], p3, d);
            } else if (sub0 < 112u) {
                uint n0 = (sub0 - 80u) >> 3u;
                uchar p0 = pow3[n0], p1 = pow3[n0 + 1u];
                device const uchar4* b4 = (device const uchar4*)(bp + 16u);
                *(threadgroup float4*)(dst16 +  0u) = decode_u4(b4[0], p0, d);
                *(threadgroup float4*)(dst16 +  4u) = decode_u4(b4[1], p0, d);
                *(threadgroup float4*)(dst16 +  8u) = decode_u4(b4[0], p1, d);
                *(threadgroup float4*)(dst16 + 12u) = decode_u4(b4[1], p1, d);
            } else {
                device const uchar4* b4 = (device const uchar4*)(bp + 16u);
                *(threadgroup float4*)(dst16 +  0u) = decode_u4(b4[0], 81u, d);
                *(threadgroup float4*)(dst16 +  4u) = decode_u4(b4[1], 81u, d);
                uchar qh0 = bp[24], qh1 = bp[25];
                *(threadgroup float4*)(dst16 +  8u) = float4(
                    kont_ptq1_trit_decode(qh0, 0u, d), kont_ptq1_trit_decode(qh1, 0u, d),
                    kont_ptq1_trit_decode(qh0, 1u, d), kont_ptq1_trit_decode(qh1, 1u, d));
                *(threadgroup float4*)(dst16 + 12u) = float4(
                    kont_ptq1_trit_decode(qh0, 2u, d), kont_ptq1_trit_decode(qh1, 2u, d),
                    kont_ptq1_trit_decode(qh0, 3u, d), kont_ptq1_trit_decode(qh1, 3u, d));
            }
        } else {
            #pragma unroll
            for (uint j = 0u; j < 16u; j += 4u) *(threadgroup float4*)(dst16 + j) = float4(0.0f);
        }
    }
};

/* Total 10-dtype element reader: F32(0), F16(1), Q4_0(2), BF16(3), FP8_E4M3(4),
 * Q8_0(6), Q4_K_M(7), Q6_K(8), MXFP4(10), PTQ1_0(11). Zero silent-zero across all 10 formats. */
static inline float kont_read_wt_elem_8dt(device const uchar* W, ulong q4_qs_off,
                                          uint row, uint col, uint cols, uint w_dtype) {
    if (w_dtype == 0u) {
        return ((device const float*)W)[ulong(row) * ulong(cols) + ulong(col)];
    } else if (w_dtype == 1u) {
        return float(((device const half*)W)[ulong(row) * ulong(cols) + ulong(col)]);
    } else if (w_dtype == 2u) {
        ulong nb   = ulong(cols >> 5u);
        ulong blk  = ulong(col >> 5u);
        uint  sub  = col & 31u;
        uint  wi   = sub >> 3u;
        uint  ni   = sub & 7u;
        ulong bidx = ulong(row) * nb + blk;
        device const uint* qs = (device const uint*)W;
        device const half* sc = (device const half*)(W + q4_qs_off);
        uint packed = qs[bidx * 4ul + ulong(wi)];
        return float(int((packed >> (ni * 4u)) & 0xFu) - 8) * float(sc[bidx]);
    } else if (w_dtype == 3u) {
        return kont_bf16_bits_to_f32(((device const ushort*)W)[ulong(row) * ulong(cols) + ulong(col)]);
    } else if (w_dtype == 4u) {
        return kont_fp8_e4m3_unpack(W[ulong(row) * ulong(cols) + ulong(col)])
             * kont_fp8_block_scale(W, q4_qs_off, row, col);
    } else if (w_dtype == 6u) {
        ulong nb  = ulong(cols >> 5u);
        ulong blk = ulong(col >> 5u);
        uint  sub = col & 31u;
        device const uchar* bp = W + (ulong(row) * nb + blk) * 34ul;
        return float(as_type<char>(bp[2u + sub])) * kont_f16_le_to_f32(bp[0], bp[1]);
    } else if (w_dtype == 7u) {
        ulong nb  = ulong(cols >> 8u);
        ulong sb  = ulong(col >> 8u);
        uint  inb = col & 255u;
        device const uchar* bp = W + (ulong(row) * nb + sb) * 144ul;
        float d    = kont_f16_le_to_f32(bp[0], bp[1]);
        float dmin = kont_f16_le_to_f32(bp[2], bp[3]);
        uint sc, mn;
        kont_q4k_scale_min(bp + 4u, inb >> 5u, sc, mn);
        uint  g  = inb >> 6u;
        uint  l  = inb & 31u;
        uchar qb = bp[16u + g * 32u + l];
        uint  qv = ((inb & 32u) == 0u) ? uint(qb & 0xFu) : uint(qb >> 4u);
        return (d * float(sc)) * float(qv) - (dmin * float(mn));
    } else if (w_dtype == 8u) {
        ulong nb     = ulong(cols >> 8u);
        ulong sb     = ulong(col >> 8u);
        uint  inb    = col & 255u;
        uint  half_i = inb >> 7u;
        uint  rem    = inb & 127u;
        uint  quad   = rem >> 5u;
        uint  l      = rem & 31u;
        uint  is     = l >> 4u;
        device const uchar* bp = W + (ulong(row) * nb + sb) * 210ul;
        device const uchar* ql = bp + half_i * 64u;
        device const uchar* qh = bp + 128u + half_i * 32u;
        device const char*  sc = (device const char*)(bp + 192u) + half_i * 8u;
        float d = kont_f16_le_to_f32(bp[208], bp[209]);
        uint ql_v = ((quad == 0u) ? uint(ql[l] & 0xFu) :
                     (quad == 1u) ? uint(ql[l + 32u] & 0xFu) :
                     (quad == 2u) ? uint(ql[l] >> 4u) :
                                    uint(ql[l + 32u] >> 4u));
        uint qh_v = (uint(qh[l]) >> (quad * 2u)) & 3u;
        int  q    = int(ql_v | (qh_v << 4u)) - 32;
        return d * float(sc[is + quad * 2u]) * float(q);
    } else if (w_dtype == 10u) {
        ulong nb  = ulong(cols >> 5u);
        ulong blk = ulong(col >> 5u);
        uint  sub = col & 31u;
        device const uchar* bp = W + (ulong(row) * nb + blk) * 17ul;
        uchar qb = bp[1u + (sub & 15u)];
        uint nib = (sub < 16u) ? uint(qb & 0xFu) : uint(qb >> 4u);
        return kont_mxfp4_e2m1_to_f32(nib) * kont_e8m0_to_f32(bp[0]);
    } else if (w_dtype == 11u) {
        ulong nb  = ulong(cols >> 7u);
        ulong blk = ulong(col >> 7u);
        uint  sub = col & 127u;
        device const uchar* bp = W + (ulong(row) * nb + blk) * 28ul;
        return kont_ptq1_read_in_block(bp, sub, kont_f16_le_to_f32(bp[26], bp[27]));
    }
    return 0.0f;
}

)";

#endif /* KONTINUUM_SHADERS_DEQUANT_TRAITS_H */
