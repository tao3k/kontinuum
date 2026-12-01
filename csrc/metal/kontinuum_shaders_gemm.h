/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 1: Embeddings, 0-ULP RMSNorm,
 * and 0-ULP FP32 / FP16 / Q4_0 Matrix-Vector & Register-Blocked GEMM.
 */

#ifndef KONTINUUM_SHADERS_GEMM_H
#define KONTINUUM_SHADERS_GEMM_H

static NSString *const kKontinuumMslGemmPart = @R"(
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

/* Cross-kernel 0-ULP Q4_0 simdgroup_matrix family (half8x8 x half8x8 -> float8x8)
 * with Static-Shape Split-K (p.splits determined solely by static layer (N, K),
 * never by B):
 *  - All MMA tiles (8x32, 8sg_8x64, 8x64, 16x64, 32x64, 64x64) execute the exact
 *    same step-8 hardware MMA sequence per (b, n, split) followed by deterministic
 *    binary-tree `kont_msl_splitk_reduce`, guaranteeing bit-exact 0-ULP output
 *    across B=1..256, arbitrary batch-row permutations, and chunked prefill waves.
 *  - `gemv_q4_0ulp` (32 thr, 0 B TG, 8-lane 128B cache-line coalesced, ~161 GB/s)
 *    for decode-only LM-head (`compute_logits == 1`, bit-exact across B=1..max_batch).
 *  - `gate_up_swiglu_q4_0ulp_{8sg_8x64,32x64}`: fused w_gate + w_up + SwiGLU sharing
 *    sA and eliminating buf_HB2 DRAM traffic while preserving exact 0-ULP parity. */

kernel void kont_msl_gemv_q4_0ulp(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  lane               [[thread_index_in_simdgroup]])
{
    uint r_local = lane >> 3u;
    uint q8 = lane & 7u;
    uint n = tgid.x * 4u + r_local;
    uint b = tgid.y;
    if (b >= p.B) return;
    bool valid_n = (n < p.N);

    ulong nb = ulong(p.K >> 5u);
    device const uint4* qw = (device const uint4*)W_q4 + (valid_n ? ulong(n) * nb : 0ul);
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes) + (valid_n ? ulong(n) * nb : 0ul);
    device const float* a_row = A + ulong(b) * ulong(p.K);
    float acc = 0.0f;

    if (valid_n) {
        for (ulong blk = ulong(q8); blk < nb; blk += 8ul) {
            uint4 w = qw[blk];
            float d = float(sc[blk]);
            device const float4* ap = (device const float4*)(a_row + (blk << 5u));
            float4 s = float4(0.0f);
            uint u;
            u = w.x;
            s = fma(ap[0], float4(float(u & 0xFu), float((u >> 4u) & 0xFu), float((u >> 8u) & 0xFu), float((u >> 12u) & 0xFu)) - 8.0f, s);
            s = fma(ap[1], float4(float((u >> 16u) & 0xFu), float((u >> 20u) & 0xFu), float((u >> 24u) & 0xFu), float((u >> 28u) & 0xFu)) - 8.0f, s);
            u = w.y;
            s = fma(ap[2], float4(float(u & 0xFu), float((u >> 4u) & 0xFu), float((u >> 8u) & 0xFu), float((u >> 12u) & 0xFu)) - 8.0f, s);
            s = fma(ap[3], float4(float((u >> 16u) & 0xFu), float((u >> 20u) & 0xFu), float((u >> 24u) & 0xFu), float((u >> 28u) & 0xFu)) - 8.0f, s);
            u = w.z;
            s = fma(ap[4], float4(float(u & 0xFu), float((u >> 4u) & 0xFu), float((u >> 8u) & 0xFu), float((u >> 12u) & 0xFu)) - 8.0f, s);
            s = fma(ap[5], float4(float((u >> 16u) & 0xFu), float((u >> 20u) & 0xFu), float((u >> 24u) & 0xFu), float((u >> 28u) & 0xFu)) - 8.0f, s);
            u = w.w;
            s = fma(ap[6], float4(float(u & 0xFu), float((u >> 4u) & 0xFu), float((u >> 8u) & 0xFu), float((u >> 12u) & 0xFu)) - 8.0f, s);
            s = fma(ap[7], float4(float((u >> 16u) & 0xFu), float((u >> 20u) & 0xFu), float((u >> 24u) & 0xFu), float((u >> 28u) & 0xFu)) - 8.0f, s);
            acc = acc + ((s.x + s.y) + (s.z + s.w)) * d;
        }
    }

    acc = acc + simd_shuffle_down(acc, 4);
    acc = acc + simd_shuffle_down(acc, 2);
    acc = acc + simd_shuffle_down(acc, 1);
    if (valid_n && q8 == 0u) {
        C[ulong(b) * ulong(p.N) + ulong(n)] = acc;
    }
}

/* Exact IEEE-754 float bit-trick unpack for 4-bit Q4_0 nibbles (0..15 -> -8.0f..7.0f):
 * 0x4B000000 = 8388608.0f -> (float(q) + 8388608.0f) - 8388616.0f == float(q) - 8.0f bit-exactly. */
inline float4 q4_u4_to_f4_m8(uint u) {
    uint4 b = uint4(u & 0xFu, (u >> 4u) & 0xFu, (u >> 8u) & 0xFu, (u >> 12u) & 0xFu) | uint4(0x4B000000u);
    return as_type<float4>(b) - float4(8388616.0f);
}

/* Multi-peer batched (B > 1) decode-only LM-head Q4_0 GEMV (Phase 8 low-register
 * bit-trick edition, MaxThr 384 -> 576, 1.20x faster at B=4): shares each 128B
 * coalesced Q4_0 weight cache-line load across up to 4 concurrent decode rows
 * with bit-exact 0-ULP parity vs B=1 `gemv_q4_0ulp`. */
kernel void kont_msl_gemv_q4_0ulp_b4(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  lane               [[thread_index_in_simdgroup]])
{
    uint r_local = lane >> 3u;
    uint q8 = lane & 7u;
    uint n = tgid.x * 4u + r_local;
    uint b0 = tgid.y * 4u;
    if (b0 >= p.B) return;
    bool valid_n = (n < p.N);
    uint rem = min(4u, p.B - b0);

    ulong nb = ulong(p.K >> 5u);
    device const uint4* qw = (device const uint4*)W_q4 + (valid_n ? ulong(n) * nb : 0ul);
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes) + (valid_n ? ulong(n) * nb : 0ul);

    float acc[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    if (valid_n) {
        for (ulong blk = ulong(q8); blk < nb; blk += 8ul) {
            uint4 w = qw[blk];
            float d = float(sc[blk]);
            ulong off = blk << 5u;
            float4 v0 = q4_u4_to_f4_m8(w.x), v1 = q4_u4_to_f4_m8(w.x >> 16u);
            float4 v2 = q4_u4_to_f4_m8(w.y), v3 = q4_u4_to_f4_m8(w.y >> 16u);
            float4 v4 = q4_u4_to_f4_m8(w.z), v5 = q4_u4_to_f4_m8(w.z >> 16u);
            float4 v6 = q4_u4_to_f4_m8(w.w), v7 = q4_u4_to_f4_m8(w.w >> 16u);
            for (uint r = 0u; r < rem; ++r) {
                device const float4* ap = (device const float4*)(A + ulong(b0 + r) * ulong(p.K) + off);
                float4 s = float4(0.0f);
                s = fma(ap[0], v0, s); s = fma(ap[1], v1, s);
                s = fma(ap[2], v2, s); s = fma(ap[3], v3, s);
                s = fma(ap[4], v4, s); s = fma(ap[5], v5, s);
                s = fma(ap[6], v6, s); s = fma(ap[7], v7, s);
                acc[r] = acc[r] + ((s.x + s.y) + (s.z + s.w)) * d;
            }
        }
    }

    for (uint r = 0u; r < rem; ++r) {
        float a = acc[r];
        a = a + simd_shuffle_down(a, 4);
        a = a + simd_shuffle_down(a, 2);
        a = a + simd_shuffle_down(a, 1);
        if (valid_n && q8 == 0u) {
            C[ulong(b0 + r) * ulong(p.N) + ulong(n)] = a;
        }
    }
}

kernel void kont_msl_splitk_reduce(
    device const float* partials [[buffer(0)]],
    device float*       C        [[buffer(1)]],
    constant Q4GemmParams& p     [[buffer(2)]],
    uint gid                     [[thread_position_in_grid]])
{
    ulong tot = ulong(p.B) * ulong(p.N);
    if (ulong(gid) >= tot) return;
    if (p.splits == 8u) {
        float s0 = (partials[0ul * tot + gid] + partials[1ul * tot + gid]) +
                   (partials[2ul * tot + gid] + partials[3ul * tot + gid]);
        float s1 = (partials[4ul * tot + gid] + partials[5ul * tot + gid]) +
                   (partials[6ul * tot + gid] + partials[7ul * tot + gid]);
        C[gid] = s0 + s1;
    } else if (p.splits == 4u) {
        float s0 = partials[gid] + partials[tot + gid];
        float s1 = partials[2ul * tot + gid] + partials[3ul * tot + gid];
        C[gid] = s0 + s1;
    } else if (p.splits == 2u) {
        C[gid] = partials[gid] + partials[tot + gid];
    } else {
        float acc = 0.0f;
        for (uint s = 0u; s < p.splits; ++s) {
            acc = acc + partials[ulong(s) * tot + gid];
        }
        C[gid] = acc;
    }
}

kernel void kont_msl_gemm_q4_0ulp_8sg_8x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (b0 >= p.B || n0 >= p.N || s >= p.splits) return;
    uint valid_b = min(8u, p.B - b0);

    threadgroup half sA[8][36];
    threadgroup half sW[64][36];
    if (tid < 32u) {
        for (uint r = valid_b; r < 8u; ++r) sA[r][tid] = half(0.0h);
    }

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    device const uint* q1 = (device const uint*)W_q4;
    device const half* sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint rw = tid >> 2u;
    uint wi = tid & 3u;
    uint ng = n0 + rw;
    bool vw = (ng < p.N);

    for (ulong blk = blk_start; blk < blk_end; ++blk) {
        ulong kb = blk << 5u;
        if (valid_b == 1u) {
            if (tid < 8u) {
                uint c = tid << 2u;
                *(threadgroup half4*)(&sA[0][c]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0) * ulong(p.K) + kb + ulong(c)));
            }
        } else if (tid < 64u) {
            uint r = tid >> 3u;
            uint c = (tid & 7u) << 2u;
            if (r < valid_b) {
                *(threadgroup half4*)(&sA[r][c]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0 + r) * ulong(p.K) + kb + ulong(c)));
            }
        }

        threadgroup half4* dst = (threadgroup half4*)(&sW[rw][wi << 3u]);
        if (vw) {
            ulong idx = ulong(ng) * nb + blk;
            q4_unpack_h4(q1[idx * 4ul + ulong(wi)], sc[idx], dst);
        } else {
            dst[0] = half4(0.0h);
            dst[1] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w_m, &sW[sg_n][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, a_m, w_m, acc);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(acc, sOut + sg_n, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    if (valid_b == 1u) {
        if (tid < 64u && n0 + tid < p.N) {
            C[s_base + ulong(b0) * ulong(p.N) + ulong(n0 + tid)] = sOut[tid];
        }
    } else {
        uint ro = tid >> 5u;
        uint co = (tid & 31u) << 1u;
        if (ro < valid_b) {
            if (n0 + co      < p.N) C[s_base + ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co)]      = sOut[ro * 64u + co];
            if (n0 + co + 1u < p.N) C[s_base + ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co + 1u)] = sOut[ro * 64u + co + 1u];
        }
    }
}

/* Fused 0-ULP Q4_0 w_gate + w_up + SwiGLU for B<=8 (256 thr, 9.79 KB TG):
 * Unpacks W_gate and W_up into sWg/sWu in parallel before a single barrier,
 * halving threadgroup barriers and sharing sA/a_m in registers (2.5x faster). */
kernel void kont_msl_gate_up_swiglu_q4_0ulp_8sg_8x64(
    device const float* A      [[buffer(0)]],
    device const uchar* Wg_q4  [[buffer(1)]],
    device const uchar* Wu_q4  [[buffer(2)]],
    device float*       HB     [[buffer(3)]],
    constant Q4GemmParams& p   [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  tid                  [[thread_index_in_threadgroup]],
    uint  sg                   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;
    uint valid_b = min(8u, p.B - b0);

    threadgroup half sA[8][36];
    threadgroup half sWg[64][36];
    threadgroup half sWu[64][36];
    if (tid < 32u) {
        for (uint r = valid_b; r < 8u; ++r) sA[r][tid] = half(0.0h);
    }

    simdgroup_float8x8 accG = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 accU = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    ulong nb = ulong(p.K >> 5u);
    device const uint* qg = (device const uint*)Wg_q4;
    device const half* sg_sc = (device const half*)(Wg_q4 + p.qs_offset_bytes);
    device const uint* qu = (device const uint*)Wu_q4;
    device const half* su_sc = (device const half*)(Wu_q4 + p.qs_offset_bytes);

    uint rw = tid >> 2u;
    uint wi = tid & 3u;
    uint ng = n0 + rw;
    bool vw = (ng < p.N);

    for (ulong blk = 0ul; blk < nb; ++blk) {
        ulong kb = blk << 5u;
        if (valid_b == 1u) {
            if (tid < 8u) {
                uint c = tid << 2u;
                *(threadgroup half4*)(&sA[0][c]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0) * ulong(p.K) + kb + ulong(c)));
            }
        } else if (tid < 64u) {
            uint r = tid >> 3u;
            uint c = (tid & 7u) << 2u;
            if (r < valid_b) {
                *(threadgroup half4*)(&sA[r][c]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0 + r) * ulong(p.K) + kb + ulong(c)));
            }
        }

        threadgroup half4* dg = (threadgroup half4*)(&sWg[rw][wi << 3u]);
        threadgroup half4* du = (threadgroup half4*)(&sWu[rw][wi << 3u]);
        ulong idx = ulong(ng) * nb + blk;
        if (vw) {
            q4_unpack_h4(qg[idx * 4ul + ulong(wi)], sg_sc[idx], dg);
            q4_unpack_h4(qu[idx * 4ul + ulong(wi)], su_sc[idx], du);
        } else {
            dg[0] = half4(0.0h); dg[1] = half4(0.0h);
            du[0] = half4(0.0h); du[1] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a_m, wg_m, wu_m;
            simdgroup_load(a_m,  &sA[0][ks], 36);
            simdgroup_load(wg_m, &sWg[sg_n][ks], 36, ulong2(0, 0), true);
            simdgroup_load(wu_m, &sWu[sg_n][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(accG, a_m, wg_m, accG);
            simdgroup_multiply_accumulate(accU, a_m, wu_m, accU);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* outG = (threadgroup float*)(&sWg[0][0]);
    threadgroup float* outU = (threadgroup float*)(&sWu[0][0]);
    simdgroup_store(accG, outG + sg_n, 64);
    simdgroup_store(accU, outU + sg_n, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (valid_b == 1u) {
        if (tid < 64u && n0 + tid < p.N) {
            float g = outG[tid];
            HB[ulong(b0) * ulong(p.N) + ulong(n0 + tid)] = (g / (1.0f + exp(-g))) * outU[tid];
        }
    } else {
        uint ro = tid >> 5u;
        uint co = (tid & 31u) << 1u;
        if (ro < valid_b) {
            if (n0 + co < p.N) {
                float g0 = outG[ro * 64u + co];
                HB[ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co)] = (g0 / (1.0f + exp(-g0))) * outU[ro * 64u + co];
            }
            if (n0 + co + 1u < p.N) {
                float g1 = outG[ro * 64u + co + 1u];
                HB[ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co + 1u)] = (g1 / (1.0f + exp(-g1))) * outU[ro * 64u + co + 1u];
            }
        }
    }
}

/* Fused 0-ULP Q4_0 w_gate + w_up + SwiGLU for B>8 prefill (256 thr, 32x64 tile,
 * 6.91 KB TG -> 1024 thr/core, only 4+4=8 MMA accumulators/sg -> zero register spill!). */
kernel void kont_msl_gate_up_swiglu_q4_0ulp_32x64(
    device const float* A      [[buffer(0)]],
    device const uchar* Wg_q4  [[buffer(1)]],
    device const uchar* Wu_q4  [[buffer(2)]],
    device float*       HB     [[buffer(3)]],
    constant Q4GemmParams& p   [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  tid                  [[thread_index_in_threadgroup]],
    uint  sg                   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 32u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup half sA[32][36];
    threadgroup half sWg[64][36];
    threadgroup half sWu[64][36];

    simdgroup_float8x8 g0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 8u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    device const uint* qg = (device const uint*)Wg_q4;
    device const half* sg_sc = (device const half*)(Wg_q4 + p.qs_offset_bytes);
    device const uint* qu = (device const uint*)Wu_q4;
    device const half* su_sc = (device const half*)(Wu_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 3u;
    uint c_a = (tid & 7u) << 2u;
    uint bg_a = b0 + r_a;
    bool valid_a = (bg_a < p.B);

    uint rw = tid >> 2u;
    uint wi = tid & 3u;
    uint ng = n0 + rw;
    bool vw = (ng < p.N);

    for (ulong blk = 0ul; blk < nb; ++blk) {
        ulong kb = blk << 5u;
        if (valid_a) {
            *(threadgroup half4*)(&sA[r_a][c_a]) =
                q4_clamp_h4(*(device const float4*)(A + ulong(bg_a) * ulong(p.K) + kb + ulong(c_a)));
        } else {
            *(threadgroup half4*)(&sA[r_a][c_a]) = half4(0.0h);
        }

        threadgroup half4* dg = (threadgroup half4*)(&sWg[rw][wi << 3u]);
        threadgroup half4* du = (threadgroup half4*)(&sWu[rw][wi << 3u]);
        ulong idx = ulong(ng) * nb + blk;
        if (vw) {
            q4_unpack_h4(qg[idx * 4ul + ulong(wi)], sg_sc[idx], dg);
            q4_unpack_h4(qu[idx * 4ul + ulong(wi)], su_sc[idx], du);
        } else {
            dg[0] = half4(0.0h); dg[1] = half4(0.0h);
            du[0] = half4(0.0h); du[1] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1, w2, w3;
            simdgroup_load(a_m, &sA[sg_m][ks], 36);
            simdgroup_load(w0, &sWg[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sWg[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w2, &sWg[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w3, &sWg[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(g0, a_m, w0, g0);
            simdgroup_multiply_accumulate(g1, a_m, w1, g1);
            simdgroup_multiply_accumulate(g2, a_m, w2, g2);
            simdgroup_multiply_accumulate(g3, a_m, w3, g3);
            simdgroup_load(w0, &sWu[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sWu[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w2, &sWu[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w3, &sWu[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(u0, a_m, w0, u0);
            simdgroup_multiply_accumulate(u1, a_m, w1, u1);
            simdgroup_multiply_accumulate(u2, a_m, w2, u2);
            simdgroup_multiply_accumulate(u3, a_m, w3, u3);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* outG = (threadgroup float*)(&sWg[0][0]);
    threadgroup float* outU = (threadgroup float*)(&sWu[0][0]);
    uint ro = tid >> 5u;
    uint co = (tid & 31u) << 1u;
    for (uint pass = 0u; pass < 4u; ++pass) {
        uint row_lo = pass * 8u;
        if (sg_m == row_lo) {
            simdgroup_store(g0, outG + sg_n +  0u, 64);
            simdgroup_store(g1, outG + sg_n +  8u, 64);
            simdgroup_store(g2, outG + sg_n + 16u, 64);
            simdgroup_store(g3, outG + sg_n + 24u, 64);
            simdgroup_store(u0, outU + sg_n +  0u, 64);
            simdgroup_store(u1, outU + sg_n +  8u, 64);
            simdgroup_store(u2, outU + sg_n + 16u, 64);
            simdgroup_store(u3, outU + sg_n + 24u, 64);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint bg_out = b0 + row_lo + ro;
        if (bg_out < p.B) {
            if (n0 + co < p.N) {
                float gv0 = outG[ro * 64u + co];
                HB[ulong(bg_out) * ulong(p.N) + ulong(n0 + co)] = (gv0 / (1.0f + exp(-gv0))) * outU[ro * 64u + co];
            }
            if (n0 + co + 1u < p.N) {
                float gv1 = outG[ro * 64u + co + 1u];
                HB[ulong(bg_out) * ulong(p.N) + ulong(n0 + co + 1u)] = (gv1 / (1.0f + exp(-gv1))) * outU[ro * 64u + co + 1u];
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* Fused 0-ULP Q4_0 w_gate + w_up + SwiGLU for B>32 prefill (256 thr, 64x64 tile,
 * 13.8 KB TG <= 16 KB, 2x weight reuse vs 32x64 -> 1.82x faster at B=256,
 * bit-exact 0-ULP memcmp==0 with 8x64 and 32x64). */
kernel void kont_msl_gate_up_swiglu_q4_0ulp_64x64(
    device const float* A      [[buffer(0)]],
    device const uchar* Wg_q4  [[buffer(1)]],
    device const uchar* Wu_q4  [[buffer(2)]],
    device float*       HB     [[buffer(3)]],
    constant Q4GemmParams& p   [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  tid                  [[thread_index_in_threadgroup]],
    uint  sg                   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup half sA[64][36];
    threadgroup half sWg[64][36];
    threadgroup half sWu[64][36];

    simdgroup_float8x8 g00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    simdgroup_float8x8 u00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    device const uint* qg    = (device const uint*)Wg_q4;
    device const half* sg_sc = (device const half*)(Wg_q4 + p.qs_offset_bytes);
    device const uint* qu    = (device const uint*)Wu_q4;
    device const half* su_sc = (device const half*)(Wu_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 2u;
    uint ca0 = (tid & 3u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 2u;
    uint wi  = tid & 3u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk = 0ul; blk < nb; ++blk) {
        ulong kb = blk << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + kb;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u));
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = q4_clamp_h4(*(device const float4*)(ap + ca0 + 16u));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = half4(0.0h);
        }

        threadgroup half4* dg = (threadgroup half4*)(&sWg[r_w][wi << 3u]);
        threadgroup half4* du = (threadgroup half4*)(&sWu[r_w][wi << 3u]);
        if (valid_w) {
            ulong idx = ulong(ng) * nb + blk;
            q4_unpack_h4(qg[idx * 4ul + ulong(wi)], sg_sc[idx], dg);
            q4_unpack_h4(qu[idx * 4ul + ulong(wi)], su_sc[idx], du);
        } else {
            dg[0] = half4(0.0h); dg[1] = half4(0.0h);
            du[0] = half4(0.0h); du[1] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a0, a1, w0, w1, w2, w3;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 36);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 36);
            simdgroup_load(w0, &sWg[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sWg[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w2, &sWg[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w3, &sWg[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(g00, a0, w0, g00);
            simdgroup_multiply_accumulate(g01, a0, w1, g01);
            simdgroup_multiply_accumulate(g02, a0, w2, g02);
            simdgroup_multiply_accumulate(g03, a0, w3, g03);
            simdgroup_multiply_accumulate(g10, a1, w0, g10);
            simdgroup_multiply_accumulate(g11, a1, w1, g11);
            simdgroup_multiply_accumulate(g12, a1, w2, g12);
            simdgroup_multiply_accumulate(g13, a1, w3, g13);

            simdgroup_load(w0, &sWu[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sWu[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w2, &sWu[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w3, &sWu[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(u00, a0, w0, u00);
            simdgroup_multiply_accumulate(u01, a0, w1, u01);
            simdgroup_multiply_accumulate(u02, a0, w2, u02);
            simdgroup_multiply_accumulate(u03, a0, w3, u03);
            simdgroup_multiply_accumulate(u10, a1, w0, u10);
            simdgroup_multiply_accumulate(u11, a1, w1, u11);
            simdgroup_multiply_accumulate(u12, a1, w2, u12);
            simdgroup_multiply_accumulate(u13, a1, w3, u13);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* outG = (threadgroup float*)(&sWg[0][0]);
    threadgroup float* outU = (threadgroup float*)(&sWu[0][0]);
    uint ro = tid >> 4u;
    uint co = (tid & 15u) << 2u;
    for (uint pass = 0u; pass < 4u; ++pass) {
        uint row_lo = pass * 16u;
        if (sg_m == row_lo) {
            simdgroup_store(g00, outG + 0u * 64u + sg_n +  0u, 64);
            simdgroup_store(g01, outG + 0u * 64u + sg_n +  8u, 64);
            simdgroup_store(g02, outG + 0u * 64u + sg_n + 16u, 64);
            simdgroup_store(g03, outG + 0u * 64u + sg_n + 24u, 64);
            simdgroup_store(g10, outG + 8u * 64u + sg_n +  0u, 64);
            simdgroup_store(g11, outG + 8u * 64u + sg_n +  8u, 64);
            simdgroup_store(g12, outG + 8u * 64u + sg_n + 16u, 64);
            simdgroup_store(g13, outG + 8u * 64u + sg_n + 24u, 64);

            simdgroup_store(u00, outU + 0u * 64u + sg_n +  0u, 64);
            simdgroup_store(u01, outU + 0u * 64u + sg_n +  8u, 64);
            simdgroup_store(u02, outU + 0u * 64u + sg_n + 16u, 64);
            simdgroup_store(u03, outU + 0u * 64u + sg_n + 24u, 64);
            simdgroup_store(u10, outU + 8u * 64u + sg_n +  0u, 64);
            simdgroup_store(u11, outU + 8u * 64u + sg_n +  8u, 64);
            simdgroup_store(u12, outU + 8u * 64u + sg_n + 16u, 64);
            simdgroup_store(u13, outU + 8u * 64u + sg_n + 24u, 64);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint bg_out = b0 + row_lo + ro;
        if (bg_out < p.B) {
            uint c0 = n0 + co;
            for (uint j = 0u; j < 4u; ++j) {
                if (c0 + j < p.N) {
                    float g = outG[ro * 64u + co + j];
                    HB[ulong(bg_out) * ulong(p.N) + ulong(c0 + j)] = (g / (1.0f + exp(-g))) * outU[ro * 64u + co + j];
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

kernel void kont_msl_gemm_q4_0ulp_8x32(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 32u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    threadgroup half sA[8][72];
    threadgroup half sW[32][72];

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    ulong k_end     = blk_end << 5u;
    device const uint2* q2 = (device const uint2*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 4u;
    uint ca0 = (tid & 15u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 2u;
    uint bi  = (tid >> 1u) & 1u;
    uint hi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = blk_start; blk0 < blk_end; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < blk_end);
        ulong k_base = blk0 << 5u;
        if (valid_a && (k_base + ulong(ca0) < k_end)) {
            *(threadgroup half4*)(&sA[r_a][ca0]) =
                q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0)));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][(bi << 5u) + (hi << 4u)]);
        if (valid_w && blk < blk_end) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = q2[idx * 2ul + ulong(hi)];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h); dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint k_lim = has1 ? 64u : 32u;
        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 72);
            simdgroup_load(w_m, &sW[sg_n][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, a_m, w_m, acc);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(acc, sOut + sg_n, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    uint ro = tid >> 4u;
    uint co = (tid & 15u) << 1u;
    if (b0 + ro < p.B) {
        if (n0 + co < p.N)      C[s_base + ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co)]      = sOut[ro * 32u + co];
        if (n0 + co + 1u < p.N) C[s_base + ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co + 1u)] = sOut[ro * 32u + co + 1u];
    }
}

kernel void kont_msl_gemm_q4_0ulp_8x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    threadgroup half sA[8][72];
    threadgroup half sW[64][72];

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 16u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    ulong k_end     = blk_end << 5u;
    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 4u;
    uint ca0 = (tid & 15u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 1u;
    uint bi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = blk_start; blk0 < blk_end; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < blk_end);
        ulong k_base = blk0 << 5u;
        if (valid_a && (k_base + ulong(ca0) < k_end)) {
            *(threadgroup half4*)(&sA[r_a][ca0]) =
                q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0)));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < blk_end) {
            ulong idx = ulong(ng) * nb + blk;
            uint4 w = qw[idx];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
            q4_unpack_h4(w.z, d, dst + 4);
            q4_unpack_h4(w.w, d, dst + 6);
        } else {
            for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint k_lim = has1 ? 64u : 32u;
        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 72);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(c0, sOut + sg_n + 0u, 64);
    simdgroup_store(c1, sOut + sg_n + 8u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    if (valid_a) {
        uint ng0 = n0 + ca0;
        for (uint j = 0u; j < 4u; ++j) {
            if (ng0 + j < p.N) C[s_base + ulong(bg) * ulong(p.N) + ulong(ng0 + j)] = sOut[r_a * 64u + ca0 + j];
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_16x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 16u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    threadgroup half sA[16][72];
    threadgroup half sW[64][72];

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 8u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    ulong k_end     = blk_end << 5u;
    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 3u;
    uint ca0 = (tid & 7u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 1u;
    uint bi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = blk_start; blk0 < blk_end; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < blk_end);
        ulong k_base = blk0 << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) =
                (k_base + ulong(ca0 +  0u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) =
                (k_base + ulong(ca0 + 32u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 32u)) : half4(0.0h);
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < blk_end) {
            ulong idx = ulong(ng) * nb + blk;
            uint4 w = qw[idx];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
            q4_unpack_h4(w.z, d, dst + 4);
            q4_unpack_h4(w.w, d, dst + 6);
        } else {
            for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint k_lim = has1 ? 64u : 32u;
        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1, w2, w3;
            simdgroup_load(a_m, &sA[sg_m][ks], 72);
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
            simdgroup_multiply_accumulate(c2, a_m, w2, c2);
            simdgroup_multiply_accumulate(c3, a_m, w3, c3);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(c0, sOut + sg_m * 64u + sg_n +  0u, 64);
    simdgroup_store(c1, sOut + sg_m * 64u + sg_n +  8u, 64);
    simdgroup_store(c2, sOut + sg_m * 64u + sg_n + 16u, 64);
    simdgroup_store(c3, sOut + sg_m * 64u + sg_n + 24u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    if (valid_a) {
        uint ng0 = n0 + ca0;
        for (uint j = 0u; j < 4u; ++j) {
            if (ng0 + j       < p.N) C[s_base + ulong(bg) * ulong(p.N) + ulong(ng0 + j)]       = sOut[r_a * 64u + ca0 + j];
            if (ng0 + 32u + j < p.N) C[s_base + ulong(bg) * ulong(p.N) + ulong(ng0 + 32u + j)] = sOut[r_a * 64u + ca0 + 32u + j];
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_32x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 32u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    threadgroup half sA[32][72];
    threadgroup half sW[64][72];

    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    ulong k_end     = blk_end << 5u;
    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 2u;
    uint ca0 = (tid & 3u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 1u;
    uint bi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = blk_start; blk0 < blk_end; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < blk_end);
        ulong k_base = blk0 << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) =
                (k_base + ulong(ca0 +  0u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) =
                (k_base + ulong(ca0 + 16u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 16u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) =
                (k_base + ulong(ca0 + 32u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 32u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 48u]) =
                (k_base + ulong(ca0 + 48u) < k_end) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 48u)) : half4(0.0h);
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 48u]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < blk_end) {
            ulong idx = ulong(ng) * nb + blk;
            uint4 w = qw[idx];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
            q4_unpack_h4(w.z, d, dst + 4);
            q4_unpack_h4(w.w, d, dst + 6);
        } else {
            for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        uint k_lim = has1 ? 64u : 32u;
        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a0, a1, w0, w1, w2, w3;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 72);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 72);
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c00, a0, w0, c00);
            simdgroup_multiply_accumulate(c01, a0, w1, c01);
            simdgroup_multiply_accumulate(c02, a0, w2, c02);
            simdgroup_multiply_accumulate(c03, a0, w3, c03);
            simdgroup_multiply_accumulate(c10, a1, w0, c10);
            simdgroup_multiply_accumulate(c11, a1, w1, c11);
            simdgroup_multiply_accumulate(c12, a1, w2, c12);
            simdgroup_multiply_accumulate(c13, a1, w3, c13);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(c00, sOut + (sg_m + 0u) * 64u + sg_n +  0u, 64);
    simdgroup_store(c01, sOut + (sg_m + 0u) * 64u + sg_n +  8u, 64);
    simdgroup_store(c02, sOut + (sg_m + 0u) * 64u + sg_n + 16u, 64);
    simdgroup_store(c03, sOut + (sg_m + 0u) * 64u + sg_n + 24u, 64);
    simdgroup_store(c10, sOut + (sg_m + 8u) * 64u + sg_n +  0u, 64);
    simdgroup_store(c11, sOut + (sg_m + 8u) * 64u + sg_n +  8u, 64);
    simdgroup_store(c12, sOut + (sg_m + 8u) * 64u + sg_n + 16u, 64);
    simdgroup_store(c13, sOut + (sg_m + 8u) * 64u + sg_n + 24u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    if (valid_a) {
        for (uint p4 = 0u; p4 < 4u; ++p4) {
            uint col = ca0 + p4 * 16u;
            uint ng_out = n0 + col;
            for (uint j = 0u; j < 4u; ++j) {
                if (ng_out + j < p.N) C[s_base + ulong(bg) * ulong(p.N) + ulong(ng_out + j)] = sOut[r_a * 64u + col + j];
            }
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_64x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (s >= p.splits) return;

    /* K=32 (1 Q4_0 block) tile keeps TG memory at 9.2 KB (<10 KB -> 3 TGs/core). */
    threadgroup half sA[64][36];
    threadgroup half sW[64][36];

    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    device const uint* q1 = (device const uint*)W_q4;
    device const half* sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 2u;
    uint ca0 = (tid & 3u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 2u;
    uint wi  = tid & 3u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk = blk_start; blk < blk_end; ++blk) {
        ulong k_base = blk << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u));
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = q4_clamp_h4(*(device const float4*)(ap + ca0 + 16u));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = half4(0.0h);
        }

        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][wi << 3u]);
        if (valid_w) {
            ulong idx = ulong(ng) * nb + blk;
            uint w = q1[idx * 4ul + ulong(wi)];
            half d = sc[idx];
            q4_unpack_h4(w, d, dst);
        } else {
            dst[0] = half4(0.0h);
            dst[1] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a0, a1, w0, w1, w2, w3;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 36);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 36);
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c00, a0, w0, c00);
            simdgroup_multiply_accumulate(c01, a0, w1, c01);
            simdgroup_multiply_accumulate(c02, a0, w2, c02);
            simdgroup_multiply_accumulate(c03, a0, w3, c03);
            simdgroup_multiply_accumulate(c10, a1, w0, c10);
            simdgroup_multiply_accumulate(c11, a1, w1, c11);
            simdgroup_multiply_accumulate(c12, a1, w2, c12);
            simdgroup_multiply_accumulate(c13, a1, w3, c13);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* outL = (threadgroup float*)(&sA[0][0]);
    threadgroup float* outR = (threadgroup float*)(&sW[0][0]);
    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    uint ro = tid >> 3u;
    uint co = (tid & 7u) << 2u;
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint row_lo = pass * 32u;
        if (sg_m >= row_lo && sg_m < row_lo + 32u) {
            uint lm = sg_m - row_lo;
            threadgroup float* dst_out = (sg_n == 0u) ? outL : outR;
            simdgroup_store(c00, dst_out + (lm + 0u) * 32u +  0u, 32);
            simdgroup_store(c01, dst_out + (lm + 0u) * 32u +  8u, 32);
            simdgroup_store(c02, dst_out + (lm + 0u) * 32u + 16u, 32);
            simdgroup_store(c03, dst_out + (lm + 0u) * 32u + 24u, 32);
            simdgroup_store(c10, dst_out + (lm + 8u) * 32u +  0u, 32);
            simdgroup_store(c11, dst_out + (lm + 8u) * 32u +  8u, 32);
            simdgroup_store(c12, dst_out + (lm + 8u) * 32u + 16u, 32);
            simdgroup_store(c13, dst_out + (lm + 8u) * 32u + 24u, 32);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint bg_out = b0 + row_lo + ro;
        if (bg_out < p.B) {
            uint c0 = n0 + co;
            for (uint j = 0u; j < 4u; ++j) {
                if (c0 + j       < p.N) C[s_base + ulong(bg_out) * ulong(p.N) + ulong(c0 + j)]       = outL[ro * 32u + co + j];
                if (c0 + 32u + j < p.N) C[s_base + ulong(bg_out) * ulong(p.N) + ulong(c0 + 32u + j)] = outR[ro * 32u + co + j];
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* =========================================================================
 * Phase 7 Scale-Free 0-ULP Q4_0 Decode & Pipelined Prefill Kernels:
 *  1. `kont_msl_gemm_q4_0ulp_1sg_8x16`: single-simdgroup (32 thr, ZERO cross-SG
 *     threadgroup_barrier, 1.73 KB TG -> maxThr=1024, 1.68x-1.79x faster B=1..8
 *     w_down/wq/wo decode with bit-exact 0-ULP parity across ALL N and B).
 *  2. `kont_msl_gate_up_swiglu_q4_0ulp_1sg_8x8`: single-simdgroup fused SwiGLU
 *     (32 thr, ZERO threadgroup_barrier, 1.73 KB TG -> maxThr=1024, 1.13x-1.27x
 *     faster B=1..8 FFN decode).
 *  3. `kont_msl_gemm_q4_0ulp_64x64_f16a`: pre-converted FP16 activation +
 *     register-pipelined Q4 prefetch + fast bit-trick unpack (1.16x faster B>32).
 *  4. `kont_msl_gate_up_swiglu_q4_0ulp_64x32_f16a`: 4-SG BK=64 (2 Q4_0 blocks/iter,
 *     half barriers) + pre-converted FP16 activation (1.10x+ faster B>32 FFN).
 * ========================================================================= */
kernel void kont_msl_gemm_q4_0ulp_1sg_8x16(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint3 tgid               [[threadgroup_position_in_grid]],
    uint  lane               [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 16u;
    uint s  = tgid.z;
    if (b0 >= p.B || n0 >= p.N || s >= p.splits) return;
    uint valid_b = min(8u, p.B - b0);

    threadgroup half sA[8][36];
    threadgroup half sW[16][36];
    for (uint r = valid_b; r < 8u; ++r) sA[r][lane] = half(0.0h);

    simdgroup_float8x8 acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    device const uint2* q2 = (device const uint2*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_w = lane >> 1u;
    uint hi  = lane & 1u;
    uint ng  = n0 + r_w;
    bool vw  = (ng < p.N);

    for (ulong blk = blk_start; blk < blk_end; ++blk) {
        ulong kb = blk << 5u;
        if (valid_b == 1u) {
            if (lane < 8u) {
                uint c = lane << 2u;
                *(threadgroup half4*)(&sA[0][c]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0) * ulong(p.K) + kb + ulong(c)));
            }
        } else {
            uint ra = lane >> 3u;
            uint ca = (lane & 7u) << 2u;
            if (ra < valid_b) {
                *(threadgroup half4*)(&sA[ra][ca]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0 + ra) * ulong(p.K) + kb + ulong(ca)));
            }
            if (ra + 4u < valid_b) {
                *(threadgroup half4*)(&sA[ra + 4u][ca]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0 + ra + 4u) * ulong(p.K) + kb + ulong(ca)));
            }
        }

        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][hi << 4u]);
        if (vw) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = q2[idx * 2ul + ulong(hi)];
            half d = sc[idx];
            q4_unpack_h4_fast(w.x, d, dst + 0);
            q4_unpack_h4_fast(w.y, d, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h); dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0, &sW[0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[8][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc0, a_m, w0, acc0);
            simdgroup_multiply_accumulate(acc1, a_m, w1, acc1);
        }
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(acc0, sOut + 0u, 16);
    simdgroup_store(acc1, sOut + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    for (uint r = 0u; r < valid_b; ++r) {
        if (lane < 16u && n0 + lane < p.N) {
            C[s_base + ulong(b0 + r) * ulong(p.N) + ulong(n0 + lane)] = sOut[r * 16u + lane];
        }
    }
}

kernel void kont_msl_gate_up_swiglu_q4_0ulp_1sg_8x8(
    device const float* A      [[buffer(0)]],
    device const uchar* Wg_q4  [[buffer(1)]],
    device const uchar* Wu_q4  [[buffer(2)]],
    device float*       HB     [[buffer(3)]],
    constant Q4GemmParams& p   [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  lane                 [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 8u;
    if (b0 >= p.B || n0 >= p.N) return;
    uint valid_b = min(8u, p.B - b0);

    threadgroup half sA[8][36];
    threadgroup half sWg[8][36];
    threadgroup half sWu[8][36];
    for (uint r = valid_b; r < 8u; ++r) sA[r][lane] = half(0.0h);

    simdgroup_float8x8 accG = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 accU = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    ulong nb = ulong(p.K >> 5u);
    device const uint* qg    = (device const uint*)Wg_q4;
    device const half* sg_sc = (device const half*)(Wg_q4 + p.qs_offset_bytes);
    device const uint* qu    = (device const uint*)Wu_q4;
    device const half* su_sc = (device const half*)(Wu_q4 + p.qs_offset_bytes);

    uint r_w = lane >> 2u;
    uint wi  = lane & 3u;
    uint ng  = n0 + r_w;
    bool vw  = (ng < p.N);

    for (ulong blk = 0ul; blk < nb; ++blk) {
        ulong kb = blk << 5u;
        if (valid_b == 1u) {
            if (lane < 8u) {
                uint c = lane << 2u;
                *(threadgroup half4*)(&sA[0][c]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0) * ulong(p.K) + kb + ulong(c)));
            }
        } else {
            uint ra = lane >> 3u;
            uint ca = (lane & 7u) << 2u;
            if (ra < valid_b) {
                *(threadgroup half4*)(&sA[ra][ca]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0 + ra) * ulong(p.K) + kb + ulong(ca)));
            }
            if (ra + 4u < valid_b) {
                *(threadgroup half4*)(&sA[ra + 4u][ca]) =
                    q4_clamp_h4(*(device const float4*)(A + ulong(b0 + ra + 4u) * ulong(p.K) + kb + ulong(ca)));
            }
        }

        threadgroup half4* dg = (threadgroup half4*)(&sWg[r_w][wi << 3u]);
        threadgroup half4* du = (threadgroup half4*)(&sWu[r_w][wi << 3u]);
        if (vw) {
            ulong idx = ulong(ng) * nb + blk;
            q4_unpack_h4_fast(qg[idx * 4ul + ulong(wi)], sg_sc[idx], dg);
            q4_unpack_h4_fast(qu[idx * 4ul + ulong(wi)], su_sc[idx], du);
        } else {
            dg[0] = half4(0.0h); dg[1] = half4(0.0h);
            du[0] = half4(0.0h); du[1] = half4(0.0h);
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a_m, wg_m, wu_m;
            simdgroup_load(a_m,  &sA[0][ks], 36);
            simdgroup_load(wg_m, &sWg[0][ks], 36, ulong2(0, 0), true);
            simdgroup_load(wu_m, &sWu[0][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(accG, a_m, wg_m, accG);
            simdgroup_multiply_accumulate(accU, a_m, wu_m, accU);
        }
    }

    threadgroup float* outG = (threadgroup float*)(&sWg[0][0]);
    threadgroup float* outU = (threadgroup float*)(&sWu[0][0]);
    simdgroup_store(accG, outG, 8);
    simdgroup_store(accU, outU, 8);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    for (uint r = 0u; r < valid_b; ++r) {
        if (lane < 8u && n0 + lane < p.N) {
            float gv = outG[r * 8u + lane];
            HB[ulong(b0 + r) * ulong(p.N) + ulong(n0 + lane)] = (gv / (1.0f + exp(-gv))) * outU[r * 8u + lane];
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_64x64_f16a(
    device const half*  A_f16 [[buffer(0)]],
    device const uchar* W_q4  [[buffer(1)]],
    device float*       C     [[buffer(2)]],
    constant Q4GemmParams& p  [[buffer(3)]],
    uint3 tgid                [[threadgroup_position_in_grid]],
    uint  tid                 [[thread_index_in_threadgroup]],
    uint  sg                  [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (b0 >= p.B || n0 >= p.N || s >= p.splits) return;

    threadgroup half sA[64][36];
    threadgroup half sW[64][36];

    simdgroup_float8x8 c00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c02 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c03 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c12 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c13 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    if (blk_start >= blk_end) return;

    device const uint* q1 = (device const uint*)W_q4;
    device const half* sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 2u;
    uint c_a = (tid & 3u) << 3u;
    uint bg  = b0 + r_a;
    bool va  = (bg < p.B);

    uint r_w = tid >> 2u;
    uint wi  = tid & 3u;
    uint ng  = n0 + r_w;
    bool vw  = (ng < p.N);

    half4 a0 = half4(0.0h), a1 = half4(0.0h);
    uint w_reg = 0u;
    half d_reg = half(0.0h);
    if (va) {
        device const half4* ap = (device const half4*)(A_f16 + ulong(bg) * ulong(p.K) + (blk_start << 5u) + ulong(c_a));
        a0 = ap[0]; a1 = ap[1];
    }
    if (vw) {
        ulong idx = ulong(ng) * nb + blk_start;
        w_reg = q1[idx * 4ul + ulong(wi)];
        d_reg = sc[idx];
    }

    for (ulong blk = blk_start; blk < blk_end; ++blk) {
        *(threadgroup half4*)(&sA[r_a][c_a + 0u]) = a0;
        *(threadgroup half4*)(&sA[r_a][c_a + 4u]) = a1;

        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][wi << 3u]);
        if (vw) {
            q4_unpack_h4_fast(w_reg, d_reg, dst);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        ulong next_blk = blk + 1ul;
        if (next_blk < blk_end) {
            if (va) {
                device const half4* ap = (device const half4*)(A_f16 + ulong(bg) * ulong(p.K) + (next_blk << 5u) + ulong(c_a));
                a0 = ap[0]; a1 = ap[1];
            }
            if (vw) {
                ulong idx = ulong(ng) * nb + next_blk;
                w_reg = q1[idx * 4ul + ulong(wi)];
                d_reg = sc[idx];
            }
        }

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 ma0, ma1, mw0, mw1, mw2, mw3;
            simdgroup_load(ma0, &sA[sg_m + 0u][ks], 36);
            simdgroup_load(ma1, &sA[sg_m + 8u][ks], 36);
            simdgroup_load(mw0, &sW[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(mw1, &sW[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(mw2, &sW[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(mw3, &sW[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c00, ma0, mw0, c00);
            simdgroup_multiply_accumulate(c01, ma0, mw1, c01);
            simdgroup_multiply_accumulate(c02, ma0, mw2, c02);
            simdgroup_multiply_accumulate(c03, ma0, mw3, c03);
            simdgroup_multiply_accumulate(c10, ma1, mw0, c10);
            simdgroup_multiply_accumulate(c11, ma1, mw1, c11);
            simdgroup_multiply_accumulate(c12, ma1, mw2, c12);
            simdgroup_multiply_accumulate(c13, ma1, mw3, c13);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* outL = (threadgroup float*)(&sA[0][0]);
    threadgroup float* outR = (threadgroup float*)(&sW[0][0]);
    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    uint ro = tid >> 3u;
    uint co = (tid & 7u) << 2u;
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint row_lo = pass * 32u;
        if (sg_m >= row_lo && sg_m < row_lo + 32u) {
            uint lm = sg_m - row_lo;
            threadgroup float* dst_out = (sg_n == 0u) ? outL : outR;
            simdgroup_store(c00, dst_out + (lm + 0u) * 32u +  0u, 32);
            simdgroup_store(c01, dst_out + (lm + 0u) * 32u +  8u, 32);
            simdgroup_store(c02, dst_out + (lm + 0u) * 32u + 16u, 32);
            simdgroup_store(c03, dst_out + (lm + 0u) * 32u + 24u, 32);
            simdgroup_store(c10, dst_out + (lm + 8u) * 32u +  0u, 32);
            simdgroup_store(c11, dst_out + (lm + 8u) * 32u +  8u, 32);
            simdgroup_store(c12, dst_out + (lm + 8u) * 32u + 16u, 32);
            simdgroup_store(c13, dst_out + (lm + 8u) * 32u + 24u, 32);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint bg_out = b0 + row_lo + ro;
        if (bg_out < p.B) {
            uint c0 = n0 + co;
            for (uint j = 0u; j < 4u; ++j) {
                if (c0 + j       < p.N) C[s_base + ulong(bg_out) * ulong(p.N) + ulong(c0 + j)]       = outL[ro * 32u + co + j];
                if (c0 + 32u + j < p.N) C[s_base + ulong(bg_out) * ulong(p.N) + ulong(c0 + 32u + j)] = outR[ro * 32u + co + j];
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

kernel void kont_msl_gate_up_swiglu_q4_0ulp_64x32_f16a(
    device const half*  A_f16  [[buffer(0)]],
    device const uchar* Wg_q4  [[buffer(1)]],
    device const uchar* Wu_q4  [[buffer(2)]],
    device float*       HB     [[buffer(3)]],
    constant Q4GemmParams& p   [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  tid                  [[thread_index_in_threadgroup]],
    uint  sg                   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 32u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup half sA[64][64];
    threadgroup half sWg[32][64];
    threadgroup half sWu[32][64];

    simdgroup_float8x8 g[4][2], u[4][2];
    #pragma unroll
    for (uint i = 0u; i < 4u; ++i)
        #pragma unroll
        for (uint j = 0u; j < 2u; ++j) {
            g[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
            u[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        }

    uint sg_m = (sg >> 1u) * 32u;
    uint sg_n = (sg & 1u)  * 16u;

    ulong nb = ulong(p.K >> 5u);
    device const uint2* qg2   = (device const uint2*)Wg_q4;
    device const half*  sg_sc = (device const half*)(Wg_q4 + p.qs_offset_bytes);
    device const uint2* qu2   = (device const uint2*)Wu_q4;
    device const half*  su_sc = (device const half*)(Wu_q4 + p.qs_offset_bytes);

    uint r_w = tid >> 2u;
    uint bi  = (tid >> 1u) & 1u;
    uint hi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool vw  = (ng < p.N);

    uint r_a0 = tid >> 2u;
    uint c_a  = (tid & 3u) << 4u;

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < nb);
        ulong k_base = blk0 << 5u;
        uint k_lim = has1 ? 64u : 32u;

        #pragma unroll
        for (uint rr = 0u; rr < 2u; ++rr) {
            uint ra = r_a0 + rr * 32u;
            uint bg = b0 + ra;
            if (bg < p.B && c_a < k_lim) {
                device const half4* ap = (device const half4*)(A_f16 + ulong(bg) * ulong(p.K) + k_base + ulong(c_a));
                *(threadgroup half4*)(&sA[ra][c_a +  0u]) = ap[0];
                *(threadgroup half4*)(&sA[ra][c_a +  4u]) = ap[1];
                *(threadgroup half4*)(&sA[ra][c_a +  8u]) = ap[2];
                *(threadgroup half4*)(&sA[ra][c_a + 12u]) = ap[3];
            } else {
                *(threadgroup half4*)(&sA[ra][c_a +  0u]) = half4(0.0h);
                *(threadgroup half4*)(&sA[ra][c_a +  4u]) = half4(0.0h);
                *(threadgroup half4*)(&sA[ra][c_a +  8u]) = half4(0.0h);
                *(threadgroup half4*)(&sA[ra][c_a + 12u]) = half4(0.0h);
            }
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dg = (threadgroup half4*)(&sWg[r_w][(bi << 5u) + (hi << 4u)]);
        threadgroup half4* du = (threadgroup half4*)(&sWu[r_w][(bi << 5u) + (hi << 4u)]);
        if (vw && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 wg = qg2[idx * 2ul + ulong(hi)];
            half dgs = sg_sc[idx];
            q4_unpack_h4_fast(wg.x, dgs, dg + 0);
            q4_unpack_h4_fast(wg.y, dgs, dg + 2);
            uint2 wu = qu2[idx * 2ul + ulong(hi)];
            half dus = su_sc[idx];
            q4_unpack_h4_fast(wu.x, dus, du + 0);
            q4_unpack_h4_fast(wu.y, dus, du + 2);
        } else {
            dg[0] = half4(0.0h); dg[1] = half4(0.0h); dg[2] = half4(0.0h); dg[3] = half4(0.0h);
            du[0] = half4(0.0h); du[1] = half4(0.0h); du[2] = half4(0.0h); du[3] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a[4], w0, w1;
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) simdgroup_load(a[i], &sA[sg_m + i * 8u][ks], 64);
            simdgroup_load(w0, &sWg[sg_n + 0u][ks], 64, ulong2(0, 0), true);
            simdgroup_load(w1, &sWg[sg_n + 8u][ks], 64, ulong2(0, 0), true);
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) {
                simdgroup_multiply_accumulate(g[i][0], a[i], w0, g[i][0]);
                simdgroup_multiply_accumulate(g[i][1], a[i], w1, g[i][1]);
            }
            simdgroup_load(w0, &sWu[sg_n + 0u][ks], 64, ulong2(0, 0), true);
            simdgroup_load(w1, &sWu[sg_n + 8u][ks], 64, ulong2(0, 0), true);
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) {
                simdgroup_multiply_accumulate(u[i][0], a[i], w0, u[i][0]);
                simdgroup_multiply_accumulate(u[i][1], a[i], w1, u[i][1]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    uint ro = tid >> 2u;
    uint co = (tid & 3u) << 3u;
    threadgroup float* pG = (threadgroup float*)(&sA[0][0]);
    threadgroup float* pU = (threadgroup float*)(&sWg[0][0]);
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint row_lo = pass * 32u;
        if (sg_m == row_lo) {
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) {
                simdgroup_store(g[i][0], pG + (i * 8u) * 32u + sg_n + 0u, 32);
                simdgroup_store(g[i][1], pG + (i * 8u) * 32u + sg_n + 8u, 32);
                simdgroup_store(u[i][0], pU + (i * 8u) * 32u + sg_n + 0u, 32);
                simdgroup_store(u[i][1], pU + (i * 8u) * 32u + sg_n + 8u, 32);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint bg_out = b0 + row_lo + ro;
        if (bg_out < p.B) {
            for (uint j = 0u; j < 8u; ++j) {
                uint ng_out = n0 + co + j;
                if (ng_out < p.N) {
                    float gv = pG[ro * 32u + co + j];
                    HB[ulong(bg_out) * ulong(p.N) + ulong(ng_out)] = (gv / (1.0f + exp(-gv))) * pU[ro * 32u + co + j];
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* =========================================================================
 * Phase 11 Scale-Free 0-ULP Q4_0 Decode & BK=64 Prefill Kernels:
 *  1. `kont_msl_gemm_q4_0ulp_1sg_8x16_f16a`: compact 1.5 KB TG (21 TGs/core)
 *     + pre-converted FP16 activation (amortized 3x across Q/K/V) + register
 *     software-pipelined Q4 prefetch. Combined with static Split-K (s2 square,
 *     s8 wide-K): 1.51x-1.74x faster wq+wo and 1.17x-1.21x faster w_down decode.
 *  2. `kont_msl_gemm_q4_0ulp_4sg_64x64_bk64_f16a`: 4-SG 128-thread 32x32/SG
 *     tile with BK=64 (2 Q4 blocks/iter, uint4 loads, half barriers, 16 KB TG
 *     -> 2 TGs/core, MaxThr=640): 1.05x-1.07x faster B>32 prefill with bit-exact
 *     0-ULP memcmp==0 parity across ALL batch sizes B=1..512 and split counts.
 * ========================================================================= */
kernel void kont_msl_gemm_q4_0ulp_1sg_8x16_f16a(
    device const half*  A_f16 [[buffer(0)]],
    device const uchar* W_q4  [[buffer(1)]],
    device float*       C     [[buffer(2)]],
    constant Q4GemmParams& p  [[buffer(3)]],
    uint3 tgid                [[threadgroup_position_in_grid]],
    uint  lane                [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 16u;
    uint s  = tgid.z;
    if (b0 >= p.B || n0 >= p.N || s >= p.splits) return;
    uint valid_b = min(8u, p.B - b0);

    threadgroup half sA[8][32];
    threadgroup half sW[16][32];
    for (uint r = valid_b; r < 8u; ++r) sA[r][lane] = half(0.0h);

    simdgroup_float8x8 acc0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    if (blk_start >= blk_end) return;
    device const uint2* q2 = (device const uint2*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_w = lane >> 1u;
    uint hi  = lane & 1u;
    uint ng  = n0 + r_w;
    bool vw  = (ng < p.N);

    uint2 w_reg = uint2(0);
    half  d_reg = half(0.0h);
    if (vw) {
        ulong idx = ulong(ng) * nb + blk_start;
        w_reg = q2[idx * 2ul + ulong(hi)];
        d_reg = sc[idx];
    }

    uint ra = lane >> 2u;
    uint ca = (lane & 3u) << 3u;

    for (ulong blk = blk_start; blk < blk_end; ++blk) {
        ulong kb = blk << 5u;
        if (ra < valid_b) {
            device const half4* ap = (device const half4*)(A_f16 + ulong(b0 + ra) * ulong(p.K) + kb + ulong(ca));
            *(threadgroup half4*)(&sA[ra][ca + 0u]) = ap[0];
            *(threadgroup half4*)(&sA[ra][ca + 4u]) = ap[1];
        }
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][hi << 4u]);
        if (vw) {
            q4_unpack_h4_fast(w_reg.x, d_reg, dst + 0);
            q4_unpack_h4_fast(w_reg.y, d_reg, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h); dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }
        ulong next_blk = blk + 1ul;
        if (vw && next_blk < blk_end) {
            ulong idx = ulong(ng) * nb + next_blk;
            w_reg = q2[idx * 2ul + ulong(hi)];
            d_reg = sc[idx];
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 32);
            simdgroup_load(w0, &sW[0][ks], 32, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[8][ks], 32, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc0, a_m, w0, acc0);
            simdgroup_multiply_accumulate(acc1, a_m, w1, acc1);
        }
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(acc0, sOut + 0u, 16);
    simdgroup_store(acc1, sOut + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    for (uint r = 0u; r < valid_b; ++r) {
        if (lane < 16u && n0 + lane < p.N) {
            C[s_base + ulong(b0 + r) * ulong(p.N) + ulong(n0 + lane)] = sOut[r * 16u + lane];
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_4sg_64x64_bk64_f16a(
    device const half*  A_f16 [[buffer(0)]],
    device const uchar* W_q4  [[buffer(1)]],
    device float*       C     [[buffer(2)]],
    constant Q4GemmParams& p  [[buffer(3)]],
    uint3 tgid                [[threadgroup_position_in_grid]],
    uint  tid                 [[thread_index_in_threadgroup]],
    uint  sg                  [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;
    uint s  = tgid.z;
    if (b0 >= p.B || n0 >= p.N || s >= p.splits) return;

    threadgroup half sA[64][64];
    threadgroup half sW[64][64];

    simdgroup_float8x8 c[4][4];
    #pragma unroll
    for (uint i = 0u; i < 4u; ++i)
        #pragma unroll
        for (uint j = 0u; j < 4u; ++j)
            c[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint sg_m = (sg >> 1u) * 32u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    if (blk_start >= blk_end) return;

    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_w = tid >> 1u;
    uint bi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool vw  = (ng < p.N);

    uint r_a = tid >> 1u;
    uint c_a = (tid & 1u) << 5u;
    uint bg  = b0 + r_a;
    bool va  = (bg < p.B);

    for (ulong blk0 = blk_start; blk0 < blk_end; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < blk_end);
        uint k_lim = has1 ? 64u : 32u;
        ulong k_base = blk0 << 5u;

        if (va && c_a < k_lim) {
            device const half4* ap = (device const half4*)(A_f16 + ulong(bg) * ulong(p.K) + k_base + ulong(c_a));
            #pragma unroll
            for (uint j = 0u; j < 8u; ++j) {
                *(threadgroup half4*)(&sA[r_a][c_a + j * 4u]) = ap[j];
            }
        } else {
            #pragma unroll
            for (uint j = 0u; j < 8u; ++j) {
                *(threadgroup half4*)(&sA[r_a][c_a + j * 4u]) = half4(0.0h);
            }
        }

        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (vw && blk0 + ulong(bi) < blk_end) {
            ulong idx = ulong(ng) * nb + blk0 + ulong(bi);
            uint4 w = qw[idx];
            half d = sc[idx];
            q4_unpack_h4_fast(w.x, d, dst + 0);
            q4_unpack_h4_fast(w.y, d, dst + 2);
            q4_unpack_h4_fast(w.z, d, dst + 4);
            q4_unpack_h4_fast(w.w, d, dst + 6);
        } else {
            for (uint j = 0u; j < 8u; ++j) dst[j] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 ma[4], mw[4];
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) simdgroup_load(ma[i], &sA[sg_m + i * 8u][ks], 64);
            #pragma unroll
            for (uint j = 0u; j < 4u; ++j) simdgroup_load(mw[j], &sW[sg_n + j * 8u][ks], 64, ulong2(0, 0), true);
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i)
                #pragma unroll
                for (uint j = 0u; j < 4u; ++j)
                    simdgroup_multiply_accumulate(c[i][j], ma[i], mw[j], c[i][j]);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* outL = (threadgroup float*)(&sA[0][0]);
    threadgroup float* outR = (threadgroup float*)(&sW[0][0]);
    ulong s_base = ulong(s) * ulong(p.B) * ulong(p.N);
    uint ro = tid >> 2u;
    uint co = (tid & 3u) << 3u;
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint row_lo = pass * 32u;
        if (sg_m == row_lo) {
            threadgroup float* dst_out = (sg_n == 0u) ? outL : outR;
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i)
                #pragma unroll
                for (uint j = 0u; j < 4u; ++j)
                    simdgroup_store(c[i][j], dst_out + (i * 8u) * 32u + j * 8u, 32);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint bg_out = b0 + row_lo + ro;
        if (bg_out < p.B) {
            for (uint j = 0u; j < 8u; ++j) {
                if (n0 + co + j       < p.N) C[s_base + ulong(bg_out) * ulong(p.N) + ulong(n0 + co + j)]       = outL[ro * 32u + co + j];
                if (n0 + 32u + co + j < p.N) C[s_base + ulong(bg_out) * ulong(p.N) + ulong(n0 + 32u + co + j)] = outR[ro * 32u + co + j];
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}

/* =========================================================================
 * Phase 12 Zero-TG Sequential-FMA 0-ULP Q4_0 Decode & Direct-F16IO FFN Kernels:
 *  1. `kont_msl_gemv_q4_0ulp_seqfma_b1_f16a` (B=1): 0 B TG, 0 barriers,
 *     software-pipelined uint4 prefetch, MaxThr=1024. Executes the exact
 *     sequential IEEE-754 FMA reduction order matching Apple Silicon
 *     `simdgroup_half8x8` MMA bit-for-bit (`memcmp == 0`, verified at startup):
 *     2.24x faster wq+wo (165 GB/s), 1.56x faster w_down (101 GB/s).
 *  2. `kont_msl_gate_up_swiglu_q4_0ulp_seqfma_b1_f16io` (B=1): 2-phase
 *     software-pipelined sequential-FMA fused SwiGLU directly `A_f16 -> HB_f16`
 *     (0 B TG, MaxThr=1024, 1.80x-1.95x faster B=1 FFN, 123 GB/s).
 *  3. `kont_msl_gate_up_swiglu_q4_0ulp_1sg_8x16_f16io` (B=2..8): compact
 *     1-SG (2.5 KB TG, MaxThr=1024) software-pipelined uint2 fused SwiGLU
 *     directly `A_f16 -> HB_f16` (1.21x-1.29x faster B=2..4, 1.07x+ B=8).
 *  4. `kont_msl_gate_up_swiglu_q4_0ulp_64x32_f16io` (B>32 prefill): direct
 *     FP16 SwiGLU output eliminating buf_HB FP32 writes & f32_to_f16(B*F).
 * ========================================================================= */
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

kernel void kont_msl_gemv_q4_0ulp_seqfma_b1_f16a(
    device const half*  A_f16 [[buffer(0)]],
    device const uchar* W_q4  [[buffer(1)]],
    device float*       C     [[buffer(2)]],
    constant Q4GemmParams& p  [[buffer(3)]],
    uint2 gid                 [[thread_position_in_grid]])
{
    uint n = gid.x;
    uint s = gid.y;
    if (n >= p.N || s >= p.splits) return;
    ulong nb = ulong(p.K >> 5u);
    ulong blk_start = (nb * ulong(s)) / ulong(p.splits);
    ulong blk_end   = (nb * ulong(s + 1u)) / ulong(p.splits);
    if (blk_start >= blk_end) return;

    device const uint4* qw = (device const uint4*)W_q4 + ulong(n) * nb;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes) + ulong(n) * nb;
    device const half4* a4 = (device const half4*)A_f16;

    uint4 w = qw[blk_start];
    half  d = sc[blk_start];
    float acc = 0.0f;
    for (ulong blk = blk_start; blk < blk_end; ++blk) {
        uint4 wn = (blk + 1ul < blk_end) ? qw[blk + 1ul] : uint4(0u);
        half  dn = (blk + 1ul < blk_end) ? sc[blk + 1ul] : half(0.0h);
        half m8d = half(-8.0h) * d;
        ulong base4 = blk << 3u;
        acc = kont_seq_fma4(acc, a4[base4 + 0ul], q4_u16_to_h4_fast(w.x,        d, m8d));
        acc = kont_seq_fma4(acc, a4[base4 + 1ul], q4_u16_to_h4_fast(w.x >> 16u, d, m8d));
        acc = kont_seq_fma4(acc, a4[base4 + 2ul], q4_u16_to_h4_fast(w.y,        d, m8d));
        acc = kont_seq_fma4(acc, a4[base4 + 3ul], q4_u16_to_h4_fast(w.y >> 16u, d, m8d));
        acc = kont_seq_fma4(acc, a4[base4 + 4ul], q4_u16_to_h4_fast(w.z,        d, m8d));
        acc = kont_seq_fma4(acc, a4[base4 + 5ul], q4_u16_to_h4_fast(w.z >> 16u, d, m8d));
        acc = kont_seq_fma4(acc, a4[base4 + 6ul], q4_u16_to_h4_fast(w.w,        d, m8d));
        acc = kont_seq_fma4(acc, a4[base4 + 7ul], q4_u16_to_h4_fast(w.w >> 16u, d, m8d));
        w = wn;
        d = dn;
    }
    C[ulong(s) * ulong(p.B) * ulong(p.N) + ulong(n)] = acc;
}

kernel void kont_msl_gate_up_swiglu_q4_0ulp_seqfma_b1_f16io(
    device const half*  A_f16  [[buffer(0)]],
    device const uchar* Wg_q4  [[buffer(1)]],
    device const uchar* Wu_q4  [[buffer(2)]],
    device half*        HB_f16 [[buffer(3)]],
    constant Q4GemmParams& p   [[buffer(4)]],
    uint n                     [[thread_position_in_grid]])
{
    ulong nb = ulong(p.K >> 5u);
    if (n >= p.N || nb == 0ul) return;
    device const uint4* qg = (device const uint4*)Wg_q4 + ulong(n) * nb;
    device const half*  sg = (device const half*)(Wg_q4 + p.qs_offset_bytes) + ulong(n) * nb;
    device const uint4* qu = (device const uint4*)Wu_q4 + ulong(n) * nb;
    device const half*  su = (device const half*)(Wu_q4 + p.qs_offset_bytes) + ulong(n) * nb;
    device const half4* a4 = (device const half4*)A_f16;

    float g = 0.0f;
    {
        uint4 w = qg[0];
        half  d = sg[0];
        for (ulong blk = 0ul; blk < nb; ++blk) {
            uint4 wn = (blk + 1ul < nb) ? qg[blk + 1ul] : uint4(0u);
            half  dn = (blk + 1ul < nb) ? sg[blk + 1ul] : half(0.0h);
            half m8d = half(-8.0h) * d;
            ulong base4 = blk << 3u;
            g = kont_seq_fma4(g, a4[base4 + 0ul], q4_u16_to_h4_fast(w.x,        d, m8d));
            g = kont_seq_fma4(g, a4[base4 + 1ul], q4_u16_to_h4_fast(w.x >> 16u, d, m8d));
            g = kont_seq_fma4(g, a4[base4 + 2ul], q4_u16_to_h4_fast(w.y,        d, m8d));
            g = kont_seq_fma4(g, a4[base4 + 3ul], q4_u16_to_h4_fast(w.y >> 16u, d, m8d));
            g = kont_seq_fma4(g, a4[base4 + 4ul], q4_u16_to_h4_fast(w.z,        d, m8d));
            g = kont_seq_fma4(g, a4[base4 + 5ul], q4_u16_to_h4_fast(w.z >> 16u, d, m8d));
            g = kont_seq_fma4(g, a4[base4 + 6ul], q4_u16_to_h4_fast(w.w,        d, m8d));
            g = kont_seq_fma4(g, a4[base4 + 7ul], q4_u16_to_h4_fast(w.w >> 16u, d, m8d));
            w = wn;
            d = dn;
        }
    }
    float u = 0.0f;
    {
        uint4 w = qu[0];
        half  d = su[0];
        for (ulong blk = 0ul; blk < nb; ++blk) {
            uint4 wn = (blk + 1ul < nb) ? qu[blk + 1ul] : uint4(0u);
            half  dn = (blk + 1ul < nb) ? su[blk + 1ul] : half(0.0h);
            half m8d = half(-8.0h) * d;
            ulong base4 = blk << 3u;
            u = kont_seq_fma4(u, a4[base4 + 0ul], q4_u16_to_h4_fast(w.x,        d, m8d));
            u = kont_seq_fma4(u, a4[base4 + 1ul], q4_u16_to_h4_fast(w.x >> 16u, d, m8d));
            u = kont_seq_fma4(u, a4[base4 + 2ul], q4_u16_to_h4_fast(w.y,        d, m8d));
            u = kont_seq_fma4(u, a4[base4 + 3ul], q4_u16_to_h4_fast(w.y >> 16u, d, m8d));
            u = kont_seq_fma4(u, a4[base4 + 4ul], q4_u16_to_h4_fast(w.z,        d, m8d));
            u = kont_seq_fma4(u, a4[base4 + 5ul], q4_u16_to_h4_fast(w.z >> 16u, d, m8d));
            u = kont_seq_fma4(u, a4[base4 + 6ul], q4_u16_to_h4_fast(w.w,        d, m8d));
            u = kont_seq_fma4(u, a4[base4 + 7ul], q4_u16_to_h4_fast(w.w >> 16u, d, m8d));
            w = wn;
            d = dn;
        }
    }
    float sv = (g / (1.0f + exp(-g))) * u;
    HB_f16[ulong(n)] = half(clamp(sv, -65504.0f, 65504.0f));
}

kernel void kont_msl_gate_up_swiglu_q4_0ulp_1sg_8x16_f16io(
    device const half*  A_f16  [[buffer(0)]],
    device const uchar* Wg_q4  [[buffer(1)]],
    device const uchar* Wu_q4  [[buffer(2)]],
    device half*        HB_f16 [[buffer(3)]],
    constant Q4GemmParams& p   [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  lane                 [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 16u;
    if (b0 >= p.B || n0 >= p.N) return;
    uint valid_b = min(8u, p.B - b0);

    threadgroup half sA[8][32];
    threadgroup half sWg[16][32];
    threadgroup half sWu[16][32];
    for (uint r = valid_b; r < 8u; ++r) sA[r][lane] = half(0.0h);

    simdgroup_float8x8 g0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    ulong nb = ulong(p.K >> 5u);
    if (nb == 0ul) return;
    device const uint2* qg2   = (device const uint2*)Wg_q4;
    device const half*  sg_sc = (device const half*)(Wg_q4 + p.qs_offset_bytes);
    device const uint2* qu2   = (device const uint2*)Wu_q4;
    device const half*  su_sc = (device const half*)(Wu_q4 + p.qs_offset_bytes);

    uint r_w = lane >> 1u;
    uint hi  = lane & 1u;
    uint ng  = n0 + r_w;
    bool vw  = (ng < p.N);
    uint ra  = lane >> 2u;
    uint ca  = (lane & 3u) << 3u;

    uint2 wg_r = uint2(0), wu_r = uint2(0);
    half  dg_r = half(0.0h), du_r = half(0.0h);
    if (vw) {
        ulong idx = ulong(ng) * nb;
        wg_r = qg2[idx * 2ul + ulong(hi)]; dg_r = sg_sc[idx];
        wu_r = qu2[idx * 2ul + ulong(hi)]; du_r = su_sc[idx];
    }

    for (ulong blk = 0ul; blk < nb; ++blk) {
        ulong kb = blk << 5u;
        if (ra < valid_b) {
            device const half4* ap = (device const half4*)(A_f16 + ulong(b0 + ra) * ulong(p.K) + kb + ulong(ca));
            *(threadgroup half4*)(&sA[ra][ca + 0u]) = ap[0];
            *(threadgroup half4*)(&sA[ra][ca + 4u]) = ap[1];
        }
        threadgroup half4* dg = (threadgroup half4*)(&sWg[r_w][hi << 4u]);
        threadgroup half4* du = (threadgroup half4*)(&sWu[r_w][hi << 4u]);
        if (vw) {
            q4_unpack_h4_fast(wg_r.x, dg_r, dg + 0);
            q4_unpack_h4_fast(wg_r.y, dg_r, dg + 2);
            q4_unpack_h4_fast(wu_r.x, du_r, du + 0);
            q4_unpack_h4_fast(wu_r.y, du_r, du + 2);
        } else {
            dg[0] = half4(0.0h); dg[1] = half4(0.0h); dg[2] = half4(0.0h); dg[3] = half4(0.0h);
            du[0] = half4(0.0h); du[1] = half4(0.0h); du[2] = half4(0.0h); du[3] = half4(0.0h);
        }
        ulong nblk = blk + 1ul;
        if (vw && nblk < nb) {
            ulong idx = ulong(ng) * nb + nblk;
            wg_r = qg2[idx * 2ul + ulong(hi)]; dg_r = sg_sc[idx];
            wu_r = qu2[idx * 2ul + ulong(hi)]; du_r = su_sc[idx];
        }
        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 32);
            simdgroup_load(w0,  &sWg[0][ks], 32, ulong2(0, 0), true);
            simdgroup_load(w1,  &sWg[8][ks], 32, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(g0, a_m, w0, g0);
            simdgroup_multiply_accumulate(g1, a_m, w1, g1);
            simdgroup_load(w0,  &sWu[0][ks], 32, ulong2(0, 0), true);
            simdgroup_load(w1,  &sWu[8][ks], 32, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(u0, a_m, w0, u0);
            simdgroup_multiply_accumulate(u1, a_m, w1, u1);
        }
    }

    threadgroup float* outG = (threadgroup float*)(&sWg[0][0]);
    threadgroup float* outU = (threadgroup float*)(&sWu[0][0]);
    simdgroup_store(g0, outG + 0u, 16);
    simdgroup_store(g1, outG + 8u, 16);
    simdgroup_store(u0, outU + 0u, 16);
    simdgroup_store(u1, outU + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    for (uint r = 0u; r < valid_b; ++r) {
        if (lane < 16u && n0 + lane < p.N) {
            float gv = outG[r * 16u + lane];
            float sv = (gv / (1.0f + exp(-gv))) * outU[r * 16u + lane];
            HB_f16[ulong(b0 + r) * ulong(p.N) + ulong(n0 + lane)] = half(clamp(sv, -65504.0f, 65504.0f));
        }
    }
}

kernel void kont_msl_gate_up_swiglu_q4_0ulp_64x32_f16io(
    device const half*  A_f16  [[buffer(0)]],
    device const uchar* Wg_q4  [[buffer(1)]],
    device const uchar* Wu_q4  [[buffer(2)]],
    device half*        HB_f16 [[buffer(3)]],
    constant Q4GemmParams& p   [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  tid                  [[thread_index_in_threadgroup]],
    uint  sg                   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 32u;
    if (b0 >= p.B || n0 >= p.N) return;

    threadgroup half sA[64][64];
    threadgroup half sWg[32][64];
    threadgroup half sWu[32][64];

    simdgroup_float8x8 g[4][2], u[4][2];
    #pragma unroll
    for (uint i = 0u; i < 4u; ++i)
        #pragma unroll
        for (uint j = 0u; j < 2u; ++j) {
            g[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
            u[i][j] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
        }

    uint sg_m = (sg >> 1u) * 32u;
    uint sg_n = (sg & 1u)  * 16u;

    ulong nb = ulong(p.K >> 5u);
    device const uint2* qg2   = (device const uint2*)Wg_q4;
    device const half*  sg_sc = (device const half*)(Wg_q4 + p.qs_offset_bytes);
    device const uint2* qu2   = (device const uint2*)Wu_q4;
    device const half*  su_sc = (device const half*)(Wu_q4 + p.qs_offset_bytes);

    uint r_w = tid >> 2u;
    uint bi  = (tid >> 1u) & 1u;
    uint hi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool vw  = (ng < p.N);

    uint r_a0 = tid >> 2u;
    uint c_a  = (tid & 3u) << 4u;

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        bool has1 = (blk0 + 1ul < nb);
        ulong k_base = blk0 << 5u;
        uint k_lim = has1 ? 64u : 32u;

        #pragma unroll
        for (uint rr = 0u; rr < 2u; ++rr) {
            uint ra = r_a0 + rr * 32u;
            uint bg = b0 + ra;
            if (bg < p.B && c_a < k_lim) {
                device const half4* ap = (device const half4*)(A_f16 + ulong(bg) * ulong(p.K) + k_base + ulong(c_a));
                *(threadgroup half4*)(&sA[ra][c_a +  0u]) = ap[0];
                *(threadgroup half4*)(&sA[ra][c_a +  4u]) = ap[1];
                *(threadgroup half4*)(&sA[ra][c_a +  8u]) = ap[2];
                *(threadgroup half4*)(&sA[ra][c_a + 12u]) = ap[3];
            } else {
                *(threadgroup half4*)(&sA[ra][c_a +  0u]) = half4(0.0h);
                *(threadgroup half4*)(&sA[ra][c_a +  4u]) = half4(0.0h);
                *(threadgroup half4*)(&sA[ra][c_a +  8u]) = half4(0.0h);
                *(threadgroup half4*)(&sA[ra][c_a + 12u]) = half4(0.0h);
            }
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dg = (threadgroup half4*)(&sWg[r_w][(bi << 5u) + (hi << 4u)]);
        threadgroup half4* du = (threadgroup half4*)(&sWu[r_w][(bi << 5u) + (hi << 4u)]);
        if (vw && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 wg = qg2[idx * 2ul + ulong(hi)];
            half dgs = sg_sc[idx];
            q4_unpack_h4_fast(wg.x, dgs, dg + 0);
            q4_unpack_h4_fast(wg.y, dgs, dg + 2);
            uint2 wu = qu2[idx * 2ul + ulong(hi)];
            half dus = su_sc[idx];
            q4_unpack_h4_fast(wu.x, dus, du + 0);
            q4_unpack_h4_fast(wu.y, dus, du + 2);
        } else {
            dg[0] = half4(0.0h); dg[1] = half4(0.0h); dg[2] = half4(0.0h); dg[3] = half4(0.0h);
            du[0] = half4(0.0h); du[1] = half4(0.0h); du[2] = half4(0.0h); du[3] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint ks = 0u; ks < k_lim; ks += 8u) {
            simdgroup_half8x8 a[4], w0, w1;
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) simdgroup_load(a[i], &sA[sg_m + i * 8u][ks], 64);
            simdgroup_load(w0, &sWg[sg_n + 0u][ks], 64, ulong2(0, 0), true);
            simdgroup_load(w1, &sWg[sg_n + 8u][ks], 64, ulong2(0, 0), true);
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) {
                simdgroup_multiply_accumulate(g[i][0], a[i], w0, g[i][0]);
                simdgroup_multiply_accumulate(g[i][1], a[i], w1, g[i][1]);
            }
            simdgroup_load(w0, &sWu[sg_n + 0u][ks], 64, ulong2(0, 0), true);
            simdgroup_load(w1, &sWu[sg_n + 8u][ks], 64, ulong2(0, 0), true);
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) {
                simdgroup_multiply_accumulate(u[i][0], a[i], w0, u[i][0]);
                simdgroup_multiply_accumulate(u[i][1], a[i], w1, u[i][1]);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    uint ro = tid >> 2u;
    uint co = (tid & 3u) << 3u;
    threadgroup float* pG = (threadgroup float*)(&sA[0][0]);
    threadgroup float* pU = (threadgroup float*)(&sWg[0][0]);
    for (uint pass = 0u; pass < 2u; ++pass) {
        uint row_lo = pass * 32u;
        if (sg_m == row_lo) {
            #pragma unroll
            for (uint i = 0u; i < 4u; ++i) {
                simdgroup_store(g[i][0], pG + (i * 8u) * 32u + sg_n + 0u, 32);
                simdgroup_store(g[i][1], pG + (i * 8u) * 32u + sg_n + 8u, 32);
                simdgroup_store(u[i][0], pU + (i * 8u) * 32u + sg_n + 0u, 32);
                simdgroup_store(u[i][1], pU + (i * 8u) * 32u + sg_n + 8u, 32);
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        uint bg_out = b0 + row_lo + ro;
        if (bg_out < p.B) {
            for (uint j = 0u; j < 8u; ++j) {
                uint ng_out = n0 + co + j;
                if (ng_out < p.N) {
                    float gv = pG[ro * 32u + co + j];
                    float sv = (gv / (1.0f + exp(-gv))) * pU[ro * 32u + co + j];
                    HB_f16[ulong(bg_out) * ulong(p.N) + ulong(ng_out)] = half(clamp(sv, -65504.0f, 65504.0f));
                }
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
}
)";

#endif /* KONTINUUM_SHADERS_GEMM_H */
