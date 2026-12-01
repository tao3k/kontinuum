/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) — Common structs, embeddings, RMSNorm/4-in-1 fused epilogues, strict FP32/FP16 GEMM, and Q4/SeqFMA helpers.
 */

#ifndef KONTINUUM_METAL_SHADERS_COMMON_H
#define KONTINUUM_METAL_SHADERS_COMMON_H

static NSString *const kKontinuumMslCommonPart = @R"(
#include <metal_stdlib>
#include <metal_simdgroup_matrix>
using namespace metal;

struct EmbedParams {
    uint B;
    uint H;
};

kernel void kont_msl_embed_gather(
    device const float* tok_embed [[buffer(0)]],
    device const int*   in_tokens [[buffer(1)]],
    device float*       X         [[buffer(2)]],
    constant EmbedParams& p       [[buffer(3)]],
    uint2 gid                     [[thread_position_in_grid]])
{
    uint h = gid.x;
    uint b = gid.y;
    if (b >= p.B || h >= p.H) return;
    int tid = in_tokens[b];
    X[b * p.H + h] = tok_embed[uint(tid) * p.H + h];
}

kernel void kont_msl_embed_gather_f16(
    device const half* tok_embed [[buffer(0)]],
    device const int*  in_tokens [[buffer(1)]],
    device float*      X         [[buffer(2)]],
    constant EmbedParams& p      [[buffer(3)]],
    uint2 gid                    [[thread_position_in_grid]])
{
    uint h = gid.x;
    uint b = gid.y;
    if (b >= p.B || h >= p.H) return;
    int tid = in_tokens[b];
    X[b * p.H + h] = float(tok_embed[uint(tid) * p.H + h]);
}

struct Q4EmbedParams {
    ulong qs_offset_bytes;
    uint  B;
    uint  H;
};

kernel void kont_msl_embed_gather_q4(
    device const uchar* tok_embed_q4 [[buffer(0)]],
    device const int*   in_tokens    [[buffer(1)]],
    device float*       X            [[buffer(2)]],
    constant Q4EmbedParams& p        [[buffer(3)]],
    uint2 gid                        [[thread_position_in_grid]])
{
    uint h = gid.x;
    uint b = gid.y;
    if (b >= p.B || h >= p.H) return;
    ulong tid = ulong(uint(in_tokens[b]));
    ulong nb  = ulong(p.H >> 5u);
    ulong blk = ulong(h >> 5u);
    uint  inb = h & 31u;
    uint  w_i = inb >> 3u;
    uint  n_i = inb & 7u;
    device const uint* qs = (device const uint*)tok_embed_q4;
    device const half* scales = (device const half*)(tok_embed_q4 + p.qs_offset_bytes);
    uint word = qs[(tid * nb + blk) * 4ul + ulong(w_i)];
    int  q    = int((word >> (n_i * 4u)) & 0xFu) - 8;
    float d   = float(scales[tid * nb + blk]);
    X[b * p.H + h] = float(q) * d;
}

kernel void kont_msl_f32_to_f16(
    device const float* src [[buffer(0)]],
    device half*        dst [[buffer(1)]],
    constant uint&      len [[buffer(2)]],
    uint gid                [[thread_position_in_grid]])
{
    if (gid < len) {
        dst[gid] = half(clamp(src[gid], -65504.0f, 65504.0f));
    }
}

struct RmsParams {
    uint B;
    uint H;
    float eps;
};

struct SplitRmsParams {
    uint B;
    uint H;
    uint splits;
    float eps;
};

kernel void kont_msl_rmsnorm_0ulp(
    device const float* X      [[buffer(0)]],
    device const float* weight [[buffer(1)]],
    device float*       Y      [[buffer(2)]],
    constant RmsParams& p      [[buffer(3)]],
    uint b                     [[threadgroup_position_in_grid]],
    uint tid                   [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sdata[256];
    uint base = b * p.H;
    float partial = 0.0f;
    for (uint i = tid; i < p.H; i += 256u) {
        float v = X[base + i];
        partial = partial + (v * v);
    }
    sdata[tid] = partial;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) {
            sdata[tid] = sdata[tid] + sdata[tid + stride];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);
    for (uint i = tid; i < p.H; i += 256u) {
        Y[base + i] = X[base + i] * inv_rms * weight[i];
    }
}

/* Phase 12 fused 0-ULP RMSNorm directly to clamped FP16 activation buffer
 * (bit-exact `memcmp == 0` with `rmsnorm_0ulp` + `f32_to_f16`). */
kernel void kont_msl_rmsnorm_f16a_0ulp(
    device const float* X      [[buffer(0)]],
    device const float* weight [[buffer(1)]],
    device half*        Y_f16  [[buffer(2)]],
    constant RmsParams& p      [[buffer(3)]],
    uint b                     [[threadgroup_position_in_grid]],
    uint tid                   [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sdata[256];
    uint base = b * p.H;
    float partial = 0.0f;
    for (uint i = tid; i < p.H; i += 256u) {
        float v = X[base + i];
        partial = partial + (v * v);
    }
    sdata[tid] = partial;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) {
            sdata[tid] = sdata[tid] + sdata[tid + stride];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);
    for (uint i = tid; i < p.H; i += 256u) {
        float y = X[base + i] * inv_rms * weight[i];
        Y_f16[base + i] = half(clamp(y, -65504.0f, 65504.0f));
    }
}

inline float kont_splitk_reduce_elem(device const float* partials, ulong tot, ulong gid, uint splits) {
    if (splits == 8u) {
        float s0 = (partials[0ul * tot + gid] + partials[1ul * tot + gid]) +
                   (partials[2ul * tot + gid] + partials[3ul * tot + gid]);
        float s1 = (partials[4ul * tot + gid] + partials[5ul * tot + gid]) +
                   (partials[6ul * tot + gid] + partials[7ul * tot + gid]);
        return s0 + s1;
    } else if (splits == 4u) {
        float s0 = partials[gid] + partials[tot + gid];
        float s1 = partials[2ul * tot + gid] + partials[3ul * tot + gid];
        return s0 + s1;
    } else if (splits == 2u) {
        return partials[gid] + partials[tot + gid];
    } else {
        float acc = 0.0f;
        for (uint s = 0u; s < splits; ++s) {
            acc = acc + partials[ulong(s) * tot + gid];
        }
        return acc;
    }
}

/* Phase 12 4-in-1 fused Split-K reduce + residual add + 0-ULP RMSNorm -> FP16 activation.
 * Bit-exact `memcmp == 0` with `splitk_reduce` + `residual_add` + `rmsnorm_0ulp` + `f32_to_f16`. */
kernel void kont_msl_splitk_res_rmsnorm_f16a_0ulp(
    device float*            X        [[buffer(0)]],
    device const float*      partials [[buffer(1)]],
    device const float*      weight   [[buffer(2)]],
    device half*             Y_f16    [[buffer(3)]],
    constant SplitRmsParams& p        [[buffer(4)]],
    uint b                            [[threadgroup_position_in_grid]],
    uint tid                          [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sdata[256];
    ulong tot  = ulong(p.B) * ulong(p.H);
    ulong base = ulong(b) * ulong(p.H);
    float partial = 0.0f;
    for (uint i = tid; i < p.H; i += 256u) {
        ulong gid = base + ulong(i);
        float delta = kont_splitk_reduce_elem(partials, tot, gid, p.splits);
        float v = X[gid] + delta;
        X[gid] = v;
        partial = partial + (v * v);
    }
    sdata[tid] = partial;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) {
            sdata[tid] = sdata[tid] + sdata[tid + stride];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);
    for (uint i = tid; i < p.H; i += 256u) {
        float y = X[base + ulong(i)] * inv_rms * weight[i];
        Y_f16[base + ulong(i)] = half(clamp(y, -65504.0f, 65504.0f));
    }
}

/* Phase 12 3-in-1 fused Split-K reduce + residual add + 0-ULP RMSNorm -> FP32 (for final rms_final). */
kernel void kont_msl_splitk_res_rmsnorm_f32_0ulp(
    device float*            X        [[buffer(0)]],
    device const float*      partials [[buffer(1)]],
    device const float*      weight   [[buffer(2)]],
    device float*            Y_f32    [[buffer(3)]],
    constant SplitRmsParams& p        [[buffer(4)]],
    uint b                            [[threadgroup_position_in_grid]],
    uint tid                          [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float sdata[256];
    ulong tot  = ulong(p.B) * ulong(p.H);
    ulong base = ulong(b) * ulong(p.H);
    float partial = 0.0f;
    for (uint i = tid; i < p.H; i += 256u) {
        ulong gid = base + ulong(i);
        float delta = kont_splitk_reduce_elem(partials, tot, gid, p.splits);
        float v = X[gid] + delta;
        X[gid] = v;
        partial = partial + (v * v);
    }
    sdata[tid] = partial;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) {
            sdata[tid] = sdata[tid] + sdata[tid + stride];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    float inv_rms = 1.0f / sqrt(sdata[0] / float(p.H) + p.eps);
    for (uint i = tid; i < p.H; i += 256u) {
        Y_f32[base + ulong(i)] = X[base + ulong(i)] * inv_rms * weight[i];
    }
}

struct GemmParams {
    uint B;
    uint N;
    uint K;
};

kernel void kont_msl_gemm_0ulp(
    device const float* A [[buffer(0)]],
    device const float* W [[buffer(1)]],
    device float*       C [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 gid             [[thread_position_in_grid]])
{
    uint n = gid.x;
    uint b = gid.y;
    if (b >= p.B || n >= p.N) return;

    device const float* a_row = A + b * p.K;
    device const float* w_row = W + n * p.K;
    float total = 0.0f;

    uint k = 0u;
    for (; k + 16u <= p.K; k += 16u) {
        float t0  = a_row[k +  0u] * w_row[k +  0u];
        float t1  = a_row[k +  1u] * w_row[k +  1u];
        float t2  = a_row[k +  2u] * w_row[k +  2u];
        float t3  = a_row[k +  3u] * w_row[k +  3u];
        float t4  = a_row[k +  4u] * w_row[k +  4u];
        float t5  = a_row[k +  5u] * w_row[k +  5u];
        float t6  = a_row[k +  6u] * w_row[k +  6u];
        float t7  = a_row[k +  7u] * w_row[k +  7u];
        float t8  = a_row[k +  8u] * w_row[k +  8u];
        float t9  = a_row[k +  9u] * w_row[k +  9u];
        float t10 = a_row[k + 10u] * w_row[k + 10u];
        float t11 = a_row[k + 11u] * w_row[k + 11u];
        float t12 = a_row[k + 12u] * w_row[k + 12u];
        float t13 = a_row[k + 13u] * w_row[k + 13u];
        float t14 = a_row[k + 14u] * w_row[k + 14u];
        float t15 = a_row[k + 15u] * w_row[k + 15u];

        float s0 = (t0 + t1) + (t2 + t3);
        float s1 = (t4 + t5) + (t6 + t7);
        float s2 = (t8 + t9) + (t10 + t11);
        float s3 = (t12 + t13) + (t14 + t15);
        float chunk = (s0 + s1) + (s2 + s3);
        total = total + chunk;
    }
    for (; k < p.K; ++k) {
        total = total + (a_row[k] * w_row[k]);
    }
    C[b * p.N + n] = total;
}

kernel void kont_msl_gemv_f16_0ulp(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  lane             [[thread_index_in_simdgroup]],
    uint  r_tg             [[simdgroup_index_in_threadgroup]])
{
    uint n = tgid.x * 4u + r_tg;
    uint b = tgid.y;
    float acc = 0.0f;

    if (b < p.B && n < p.N) {
        device const float* a_row = A + b * p.K;
        device const half*  w_row = W + n * p.K;
        if ((p.K & 7u) == 0u) {
            uint k8_count = p.K >> 3u;
            device const float4* a4 = (device const float4*)a_row;
            device const half4*  w4 = (device const half4*)w_row;
            float acc0 = 0.0f;
            float acc1 = 0.0f;
            for (uint g = lane; g < k8_count; g += 32u) {
                uint i0 = g << 1u;
                float4 p0 = a4[i0]      * float4(w4[i0]);
                float4 p1 = a4[i0 + 1u] * float4(w4[i0 + 1u]);
                acc0 = acc0 + ((p0.x + p0.y) + (p0.z + p0.w));
                acc1 = acc1 + ((p1.x + p1.y) + (p1.z + p1.w));
            }
            acc = acc0 + acc1;
        } else if ((p.K & 3u) == 0u) {
            uint k4_count = p.K >> 2u;
            device const float4* a4 = (device const float4*)a_row;
            device const half4*  w4 = (device const half4*)w_row;
            for (uint idx = lane; idx < k4_count; idx += 32u) {
                float4 pr = a4[idx] * float4(w4[idx]);
                acc = acc + ((pr.x + pr.y) + (pr.z + pr.w));
            }
        } else {
            for (uint k = lane; k < p.K; k += 32u) {
                acc = acc + (a_row[k] * float(w_row[k]));
            }
        }
    }

    acc = acc + simd_shuffle_down(acc, 16);
    acc = acc + simd_shuffle_down(acc, 8);
    acc = acc + simd_shuffle_down(acc, 4);
    acc = acc + simd_shuffle_down(acc, 2);
    acc = acc + simd_shuffle_down(acc, 1);

    if (lane == 0u && b < p.B && n < p.N) {
        C[b * p.N + n] = acc;
    }
}

// A SIMD group covers two input rows and eight output channels. Each lane
// reproduces the original lanes l and l+16 before the 16,8,4,2,1 reduction.
kernel void kont_msl_gemm_f16_strict_tile(
    device const float4* A [[buffer(0)]], device const half4* W [[buffer(1)]],
    device float* C [[buffer(2)]], constant GemmParams& p [[buffer(3)]],
    uint2 group [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]],
    uint sg [[simdgroup_index_in_threadgroup]])
{
    const uint row = group.y * 2u;
    const uint column = group.x * 32u + sg * 8u + (lane / 16u) * 4u;
    const uint k4 = p.K / 4u;
    // An odd final row reuses its own input for the masked second output.
    A += row * k4;
    W += column * k4;
    const uint next_row = row + 1u < p.B ? k4 : 0u;
    float partial[2][2][4];
    #pragma clang loop unroll(full)
    for (uint half_group = 0; half_group < 2; ++half_group) {
        float lo[2][4] = {}, hi[2][4] = {};
        for (uint k = 2u * ((lane % 16u) + 16u * half_group); k < k4; k += 64u) {
            float4 w0[4], w1[4];
            #pragma clang loop unroll(full)
            for (uint j = 0; j < 4; ++j) {
                uint w = j * k4 + k;
                w0[j] = float4(W[w]);
                w1[j] = float4(W[w + 1u]);
            }
            #pragma clang loop unroll(full)
            for (uint i = 0; i < 2; ++i) {
                uint a = i * next_row + k;
                float4 a0 = A[a], a1 = A[a + 1u];
                #pragma clang loop unroll(full)
                for (uint j = 0; j < 4; ++j) {
                    float4 u = a0 * w0[j], v = a1 * w1[j];
                    lo[i][j] += (u.x + u.y) + (u.z + u.w);
                    hi[i][j] += (v.x + v.y) + (v.z + v.w);
                }
            }
        }
        for (uint i = 0; i < 2; ++i)
            for (uint j = 0; j < 4; ++j)
                partial[half_group][i][j] = lo[i][j] + hi[i][j];
    }
    #pragma clang loop unroll(full)
    for (uint i = 0; i < 2; ++i) {
        #pragma clang loop unroll(full)
        for (uint j = 0; j < 4; ++j) {
            float sum = partial[0][i][j] + partial[1][i][j];
            sum += simd_shuffle_down(sum, 8);
            sum += simd_shuffle_down(sum, 4);
            sum += simd_shuffle_down(sum, 2);
            sum += simd_shuffle_down(sum, 1);
            if ((lane % 16u) == 0 && row + i < p.B)
                C[(row + i) * p.N + column + j] = sum;
        }
    }
}

// Interleave gate and up in FP16 panels of 16 virtual channels by 32 half4s.
// Adjacent virtual channels hold the gate and up for the same FFN channel.
kernel void kont_msl_pack_gate_up(device const half4 *gate [[buffer(0)]],
    device const half4 *up [[buffer(1)]], device half4 *packed [[buffer(2)]],
    uint tid [[thread_position_in_grid]]) {
    const uint k = tid % 224u;
    const uint column = 2u * (tid / 224u);
    const uint tile = (column / 16u) * 16u * 224u + (k / 32u) * 16u * 32u;
    const uint offset = tile + (column % 16u) * 32u + k % 32u;
    packed[offset] = gate[tid];
    packed[offset + 32u] = up[tid];
}

kernel void kont_msl_gate_up_strict(
    device const float4* A [[buffer(0)]], device const half4* packed [[buffer(1)]],
    device float* C [[buffer(2)]], constant GemmParams& p [[buffer(3)]],
    uint2 group [[threadgroup_position_in_grid]], uint lane [[thread_index_in_simdgroup]],
    uint sg [[simdgroup_index_in_threadgroup]])
{
    const uint row = group.y * 2u;
    const uint column = group.x * 64u + (sg * 4u + lane / 8u) * 4u;
    const uint k4 = p.K / 4u;
    // An odd final row reuses its own input for the masked second output.
    A += row * k4;
    packed += (column / 16u) * 16u * k4;
    float partial[4][2][4];
    #pragma clang loop unroll(full)
    for (uint quarter = 0; quarter < 4; ++quarter) {
        float lo[2][4] = {}, hi[2][4] = {};
        for (uint k = 2u * ((lane % 8u) + 8u * quarter); k < k4; k += 64u) {
            float4 w0[4], w1[4];
            #pragma clang loop unroll(full)
            for (uint j = 0; j < 4; ++j) {
                uint w = (k / 32u) * 16u * 32u + ((column + j) % 16u) * 32u + k % 32u;
                w0[j] = float4(packed[w]);
                w1[j] = float4(packed[w + 1u]);
            }
            #pragma clang loop unroll(full)
            for (uint i = 0; i < 2; ++i) {
                uint a = min(i, p.B - 1u - row) * k4 + k;
                float4 a0 = A[a], a1 = A[a + 1u];
                #pragma clang loop unroll(full)
                for (uint j = 0; j < 4; ++j) {
                    float4 u = a0 * w0[j], v = a1 * w1[j];
                    lo[i][j] += (u.x + u.y) + (u.z + u.w);
                    hi[i][j] += (v.x + v.y) + (v.z + v.w);
                }
            }
        }
        for (uint i = 0; i < 2; ++i)
            for (uint j = 0; j < 4; ++j)
                partial[quarter][i][j] = lo[i][j] + hi[i][j];
    }
    #pragma clang loop unroll(full)
    for (uint i = 0; i < 2; ++i) {
        float gate = 0.0f;
        #pragma clang loop unroll(full)
        for (uint j = 0; j < 4; ++j) {
            // Recreate the original 16- and 8-lane reductions before shuffling.
            float sum = (partial[0][i][j] + partial[2][i][j]) + (partial[1][i][j] + partial[3][i][j]);
            sum += simd_shuffle_down(sum, 4);
            sum += simd_shuffle_down(sum, 2);
            sum += simd_shuffle_down(sum, 1);
            if ((j & 1u) == 0u)
                gate = sum;
            else if ((lane % 8u) == 0u && row + i < p.B)
                C[(row + i) * p.N + ((column + j) / 2u)] = (gate / (1.0f + exp(-gate))) * sum;
        }
    }
}

struct Q4GemmParams {
    ulong qs_offset_bytes;
    uint  B;
    uint  N;
    uint  K;
    uint  splits;
};

inline half4 q4_clamp_h4(float4 v) {
    return half4(clamp(v, -65504.0f, 65504.0f));
}

inline void q4_unpack_h4(uint w, half d, threadgroup half4* dst) {
    half m8d = half(-8.0h) * d;
    dst[0] = fma(half4(half(w & 0xFu), half((w >> 4u) & 0xFu),
                       half((w >> 8u) & 0xFu), half((w >> 12u) & 0xFu)), d, m8d);
    dst[1] = fma(half4(half((w >> 16u) & 0xFu), half((w >> 20u) & 0xFu),
                       half((w >> 24u) & 0xFu), half((w >> 28u) & 0xFu)), d, m8d);
}

/* Exact IEEE-754 half bit-trick unpack (1024.0h + q - 1024.0h == q for all q in 0..15):
 * eliminates scalar int-to-half conversions while remaining bit-identical to q4_unpack_h4. */
inline void q4_unpack_h4_fast(uint w, half d, threadgroup half4* dst) {
    half m8d = half(-8.0h) * d;
    ushort4 lo = ushort4(w & 0xFu, (w >> 4u) & 0xFu, (w >> 8u) & 0xFu, (w >> 12u) & 0xFu) | ushort4(0x6400u);
    ushort4 hi = ushort4((w >> 16u) & 0xFu, (w >> 20u) & 0xFu, (w >> 24u) & 0xFu, (w >> 28u) & 0xFu) | ushort4(0x6400u);
    dst[0] = fma(as_type<half4>(lo) - half4(1024.0h), d, m8d);
    dst[1] = fma(as_type<half4>(hi) - half4(1024.0h), d, m8d);
}

/* Exact IEEE-754 float bit-trick unpack for 4-bit Q4_0 nibbles (0..15 -> -8.0f..7.0f):
 * 0x4B000000 = 8388608.0f -> (float(q) + 8388608.0f) - 8388616.0f == float(q) - 8.0f bit-exactly. */
inline float4 q4_u4_to_f4_m8(uint u) {
    uint4 b = uint4(u & 0xFu, (u >> 4u) & 0xFu, (u >> 8u) & 0xFu, (u >> 12u) & 0xFu) | uint4(0x4B000000u);
    return as_type<float4>(b) - float4(8388616.0f);
}

inline half4 q4_u16_to_h4_fast(uint u16, half d, half m8d) {
    ushort4 lo = ushort4(u16 & 0xFu, (u16 >> 4u) & 0xFu, (u16 >> 8u) & 0xFu, (u16 >> 12u) & 0xFu) | ushort4(0x6400u);
    return fma(as_type<half4>(lo) - half4(1024.0h), d, m8d);
}

inline float kont_seq_fma4(float acc, half4 a, half4 w) {
    float4 af = float4(a), wf = float4(w);
    acc = fma(af.x, wf.x, acc);
    acc = fma(af.y, wf.y, acc);
    acc = fma(af.z, wf.z, acc);
    acc = fma(af.w, wf.w, acc);
    return acc;
}
)";

#endif /* KONTINUUM_METAL_SHADERS_COMMON_H */
