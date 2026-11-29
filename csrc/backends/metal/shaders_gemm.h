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
        float v = src[gid];
        if (v > 65504.0f) v = 65504.0f;
        if (v < -65504.0f) v = -65504.0f;
        dst[gid] = half(v);
    }
}

struct RmsParams {
    uint B;
    uint H;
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
    uint  _pad;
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

/* Cross-kernel 0-ULP Q4_0 simdgroup_matrix family (half8x8 x half8x8 -> float8x8):
 * All 5 tile sizes (8x32, 8x64, 16x64, 32x64, 64x64) execute the exact same
 * K=0..K-1 step-8 hardware MMA sequence per (b, n), guaranteeing bit-exact
 * 0-ULP output across B=1..128, arbitrary batch-row permutations, and chunked
 * prefill waves. */

kernel void kont_msl_gemm_q4_0ulp_8x32(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 32u;

    threadgroup half sA[8][72];
    threadgroup half sW[32][72];

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    ulong nb = ulong(p.K >> 5u);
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

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        if (valid_a && (k_base + ulong(ca0) < ulong(p.K))) {
            *(threadgroup half4*)(&sA[r_a][ca0]) =
                q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0)));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][(bi << 5u) + (hi << 4u)]);
        if (valid_w && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = q2[idx * 2ul + ulong(hi)];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h); dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint ks = 0u; ks < 64u; ks += 8u) {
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

    uint ro = tid >> 4u;
    uint co = (tid & 15u) << 1u;
    if (b0 + ro < p.B) {
        if (n0 + co < p.N)      C[ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co)]      = sOut[ro * 32u + co];
        if (n0 + co + 1u < p.N) C[ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co + 1u)] = sOut[ro * 32u + co + 1u];
    }
}

kernel void kont_msl_gemm_q4_0ulp_8x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 64u;

    threadgroup half sA[8][72];
    threadgroup half sW[64][72];

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 16u;

    ulong nb = ulong(p.K >> 5u);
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

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        if (valid_a && (k_base + ulong(ca0) < ulong(p.K))) {
            *(threadgroup half4*)(&sA[r_a][ca0]) =
                q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0)));
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < nb) {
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

        for (uint ks = 0u; ks < 64u; ks += 8u) {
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

    if (valid_a) {
        uint ng0 = n0 + ca0;
        for (uint j = 0u; j < 4u; ++j) {
            if (ng0 + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(ng0 + j)] = sOut[r_a * 64u + ca0 + j];
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_16x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 16u;
    uint n0 = tgid.x * 64u;

    threadgroup half sA[16][72];
    threadgroup half sW[64][72];

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 8u;
    uint sg_n = (sg & 1u)  * 32u;

    ulong nb = ulong(p.K >> 5u);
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

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) =
                (k_base + ulong(ca0 +  0u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) =
                (k_base + ulong(ca0 + 32u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 32u)) : half4(0.0h);
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < nb) {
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

        for (uint ks = 0u; ks < 64u; ks += 8u) {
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

    if (valid_a) {
        uint ng0 = n0 + ca0;
        for (uint j = 0u; j < 4u; ++j) {
            if (ng0 + j       < p.N) C[ulong(bg) * ulong(p.N) + ulong(ng0 + j)]       = sOut[r_a * 64u + ca0 + j];
            if (ng0 + 32u + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(ng0 + 32u + j)] = sOut[r_a * 64u + ca0 + 32u + j];
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_32x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 32u;
    uint n0 = tgid.x * 64u;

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

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) =
                (k_base + ulong(ca0 +  0u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) =
                (k_base + ulong(ca0 + 16u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 16u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) =
                (k_base + ulong(ca0 + 32u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 32u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 48u]) =
                (k_base + ulong(ca0 + 48u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 48u)) : half4(0.0h);
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 48u]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);
        if (valid_w && blk < nb) {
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

        for (uint ks = 0u; ks < 64u; ks += 8u) {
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

    if (valid_a) {
        for (uint p4 = 0u; p4 < 4u; ++p4) {
            uint col = ca0 + p4 * 16u;
            uint ng_out = n0 + col;
            for (uint j = 0u; j < 4u; ++j) {
                if (ng_out + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(ng_out + j)] = sOut[r_a * 64u + col + j];
            }
        }
    }
}

kernel void kont_msl_gemm_q4_0ulp_64x64(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  tid                [[thread_index_in_threadgroup]],
    uint  sg                 [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u;
    uint n0 = tgid.x * 64u;

    threadgroup half sA[64][72];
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
    device const uint2* q2 = (device const uint2*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_a = tid >> 2u;
    uint ca0 = (tid & 3u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 2u;
    uint bi  = (tid >> 1u) & 1u;
    uint hi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        if (valid_a) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base;
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) =
                (k_base + ulong(ca0 +  0u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 +  0u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) =
                (k_base + ulong(ca0 + 16u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 16u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) =
                (k_base + ulong(ca0 + 32u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 32u)) : half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 48u]) =
                (k_base + ulong(ca0 + 48u) < ulong(p.K)) ? q4_clamp_h4(*(device const float4*)(ap + ca0 + 48u)) : half4(0.0h);
        } else {
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 16u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 32u]) = half4(0.0h);
            *(threadgroup half4*)(&sA[r_a][ca0 + 48u]) = half4(0.0h);
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][(bi << 5u) + (hi << 4u)]);
        if (valid_w && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = q2[idx * 2ul + ulong(hi)];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h); dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }

        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint ks = 0u; ks < 64u; ks += 8u) {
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

    threadgroup float* outL = (threadgroup float*)(&sA[0][0]);
    threadgroup float* outR = (threadgroup float*)(&sW[0][0]);
    if (sg_n == 0u) {
        simdgroup_store(c00, outL + (sg_m + 0u) * 32u +  0u, 32);
        simdgroup_store(c01, outL + (sg_m + 0u) * 32u +  8u, 32);
        simdgroup_store(c02, outL + (sg_m + 0u) * 32u + 16u, 32);
        simdgroup_store(c03, outL + (sg_m + 0u) * 32u + 24u, 32);
        simdgroup_store(c10, outL + (sg_m + 8u) * 32u +  0u, 32);
        simdgroup_store(c11, outL + (sg_m + 8u) * 32u +  8u, 32);
        simdgroup_store(c12, outL + (sg_m + 8u) * 32u + 16u, 32);
        simdgroup_store(c13, outL + (sg_m + 8u) * 32u + 24u, 32);
    } else {
        simdgroup_store(c00, outR + (sg_m + 0u) * 32u +  0u, 32);
        simdgroup_store(c01, outR + (sg_m + 0u) * 32u +  8u, 32);
        simdgroup_store(c02, outR + (sg_m + 0u) * 32u + 16u, 32);
        simdgroup_store(c03, outR + (sg_m + 0u) * 32u + 24u, 32);
        simdgroup_store(c10, outR + (sg_m + 8u) * 32u +  0u, 32);
        simdgroup_store(c11, outR + (sg_m + 8u) * 32u +  8u, 32);
        simdgroup_store(c12, outR + (sg_m + 8u) * 32u + 16u, 32);
        simdgroup_store(c13, outR + (sg_m + 8u) * 32u + 24u, 32);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (valid_a) {
        uint c0 = n0 + ca0;
        for (uint j = 0u; j < 4u; ++j) {
            if (c0 + j       < p.N) C[ulong(bg) * ulong(p.N) + ulong(c0 + j)]       = outL[r_a * 32u + ca0 + j];
            if (c0 + 16u + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(c0 + 16u + j)] = outL[r_a * 32u + ca0 + 16u + j];
            if (c0 + 32u + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(c0 + 32u + j)] = outR[r_a * 32u + ca0 + j];
            if (c0 + 48u + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(c0 + 48u + j)] = outR[r_a * 32u + ca0 + 16u + j];
        }
    }
}
)";

#endif /* KONTINUUM_SHADERS_GEMM_H */
