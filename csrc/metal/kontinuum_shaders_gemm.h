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

struct Q4GemmParams {
    ulong qs_offset_bytes;
    uint  B;
    uint  N;
    uint  K;
    uint  _pad;
};

inline float q4_dot_unpacked(
    float4 f0, float4 f1, float4 f2, float4 f3,
    float4 f4, float4 f5, float4 f6, float4 f7,
    device const float4* a4)
{
    float4 p0 = a4[0] * f0;
    float4 p1 = a4[1] * f1;
    float4 p2 = a4[2] * f2;
    float4 p3 = a4[3] * f3;
    float4 p4 = a4[4] * f4;
    float4 p5 = a4[5] * f5;
    float4 p6 = a4[6] * f6;
    float4 p7 = a4[7] * f7;
    float4 s = ((p0 + p1) + (p2 + p3)) + ((p4 + p5) + (p6 + p7));
    return (s.x + s.y) + (s.z + s.w);
}

inline void q4_unpack_block(
    uint4 w,
    thread float4& f0, thread float4& f1, thread float4& f2, thread float4& f3,
    thread float4& f4, thread float4& f5, thread float4& f6, thread float4& f7)
{
    uint w0 = w.x;
    f0 = float4(float(int(w0 & 0xFu) - 8), float(int((w0 >> 4u) & 0xFu) - 8),
                float(int((w0 >> 8u) & 0xFu) - 8), float(int((w0 >> 12u) & 0xFu) - 8));
    f1 = float4(float(int((w0 >> 16u) & 0xFu) - 8), float(int((w0 >> 20u) & 0xFu) - 8),
                float(int((w0 >> 24u) & 0xFu) - 8), float(int((w0 >> 28u) & 0xFu) - 8));
    uint w1 = w.y;
    f2 = float4(float(int(w1 & 0xFu) - 8), float(int((w1 >> 4u) & 0xFu) - 8),
                float(int((w1 >> 8u) & 0xFu) - 8), float(int((w1 >> 12u) & 0xFu) - 8));
    f3 = float4(float(int((w1 >> 16u) & 0xFu) - 8), float(int((w1 >> 20u) & 0xFu) - 8),
                float(int((w1 >> 24u) & 0xFu) - 8), float(int((w1 >> 28u) & 0xFu) - 8));
    uint w2 = w.z;
    f4 = float4(float(int(w2 & 0xFu) - 8), float(int((w2 >> 4u) & 0xFu) - 8),
                float(int((w2 >> 8u) & 0xFu) - 8), float(int((w2 >> 12u) & 0xFu) - 8));
    f5 = float4(float(int((w2 >> 16u) & 0xFu) - 8), float(int((w2 >> 20u) & 0xFu) - 8),
                float(int((w2 >> 24u) & 0xFu) - 8), float(int((w2 >> 28u) & 0xFu) - 8));
    uint w3 = w.w;
    f6 = float4(float(int(w3 & 0xFu) - 8), float(int((w3 >> 4u) & 0xFu) - 8),
                float(int((w3 >> 8u) & 0xFu) - 8), float(int((w3 >> 12u) & 0xFu) - 8));
    f7 = float4(float(int((w3 >> 16u) & 0xFu) - 8), float(int((w3 >> 20u) & 0xFu) - 8),
                float(int((w3 >> 24u) & 0xFu) - 8), float(int((w3 >> 28u) & 0xFu) - 8));
}

kernel void kont_msl_gemv_q4_0ulp(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  lane               [[thread_index_in_simdgroup]],
    uint  r_tg               [[simdgroup_index_in_threadgroup]])
{
    uint n = tgid.x * 4u + r_tg;
    uint b = tgid.y;
    float acc = 0.0f;

    if (b < p.B && n < p.N) {
        ulong nb = ulong(p.K >> 5u);
        device const float4* a4 = (device const float4*)(A + ulong(b) * ulong(p.K));
        device const uint4*  qw = (device const uint4*)W_q4 + ulong(n) * nb;
        device const half*   sc = (device const half*)(W_q4 + p.qs_offset_bytes) + ulong(n) * nb;
        for (ulong blk = ulong(lane); blk < nb; blk += 32ul) {
            float4 f0, f1, f2, f3, f4, f5, f6, f7;
            q4_unpack_block(qw[blk], f0, f1, f2, f3, f4, f5, f6, f7);
            float d = float(sc[blk]);
            acc = acc + (q4_dot_unpacked(f0, f1, f2, f3, f4, f5, f6, f7, a4 + (blk << 3u)) * d);
        }
    }

    acc = acc + simd_shuffle_down(acc, 16);
    acc = acc + simd_shuffle_down(acc, 8);
    acc = acc + simd_shuffle_down(acc, 4);
    acc = acc + simd_shuffle_down(acc, 2);
    acc = acc + simd_shuffle_down(acc, 1);

    if (lane == 0u && b < p.B && n < p.N) {
        C[ulong(b) * ulong(p.N) + ulong(n)] = acc;
    }
}

kernel void kont_msl_gemm_q4_0ulp_b4(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  lane               [[thread_index_in_simdgroup]],
    uint  r_tg               [[simdgroup_index_in_threadgroup]])
{
    uint n  = tgid.x * 4u + r_tg;
    uint b0 = tgid.y * 4u;
    float acc0 = 0.0f, acc1 = 0.0f, acc2 = 0.0f, acc3 = 0.0f;

    if (n < p.N && b0 < p.B) {
        ulong nb = ulong(p.K >> 5u);
        ulong k4 = ulong(p.K >> 2u);
        bool has1 = (b0 + 1u) < p.B;
        bool has2 = (b0 + 2u) < p.B;
        bool has3 = (b0 + 3u) < p.B;
        device const float4* a0 = (device const float4*)A + ulong(b0) * k4;
        device const float4* a1 = has1 ? (a0 + k4) : a0;
        device const float4* a2 = has2 ? (a0 + 2ul * k4) : a0;
        device const float4* a3 = has3 ? (a0 + 3ul * k4) : a0;
        device const uint4*  qw = (device const uint4*)W_q4 + ulong(n) * nb;
        device const half*   sc = (device const half*)(W_q4 + p.qs_offset_bytes) + ulong(n) * nb;
        for (ulong blk = ulong(lane); blk < nb; blk += 32ul) {
            float4 f0, f1, f2, f3, f4, f5, f6, f7;
            q4_unpack_block(qw[blk], f0, f1, f2, f3, f4, f5, f6, f7);
            float d = float(sc[blk]);
            ulong off = blk << 3u;
            acc0 = acc0 + (q4_dot_unpacked(f0, f1, f2, f3, f4, f5, f6, f7, a0 + off) * d);
            if (has1) acc1 = acc1 + (q4_dot_unpacked(f0, f1, f2, f3, f4, f5, f6, f7, a1 + off) * d);
            if (has2) acc2 = acc2 + (q4_dot_unpacked(f0, f1, f2, f3, f4, f5, f6, f7, a2 + off) * d);
            if (has3) acc3 = acc3 + (q4_dot_unpacked(f0, f1, f2, f3, f4, f5, f6, f7, a3 + off) * d);
        }
    }

    acc0 = acc0 + simd_shuffle_down(acc0, 16); acc0 = acc0 + simd_shuffle_down(acc0, 8);
    acc0 = acc0 + simd_shuffle_down(acc0, 4);  acc0 = acc0 + simd_shuffle_down(acc0, 2);
    acc0 = acc0 + simd_shuffle_down(acc0, 1);

    acc1 = acc1 + simd_shuffle_down(acc1, 16); acc1 = acc1 + simd_shuffle_down(acc1, 8);
    acc1 = acc1 + simd_shuffle_down(acc1, 4);  acc1 = acc1 + simd_shuffle_down(acc1, 2);
    acc1 = acc1 + simd_shuffle_down(acc1, 1);

    acc2 = acc2 + simd_shuffle_down(acc2, 16); acc2 = acc2 + simd_shuffle_down(acc2, 8);
    acc2 = acc2 + simd_shuffle_down(acc2, 4);  acc2 = acc2 + simd_shuffle_down(acc2, 2);
    acc2 = acc2 + simd_shuffle_down(acc2, 1);

    acc3 = acc3 + simd_shuffle_down(acc3, 16); acc3 = acc3 + simd_shuffle_down(acc3, 8);
    acc3 = acc3 + simd_shuffle_down(acc3, 4);  acc3 = acc3 + simd_shuffle_down(acc3, 2);
    acc3 = acc3 + simd_shuffle_down(acc3, 1);

    if (lane == 0u && n < p.N) {
        if (b0 < p.B)      C[ulong(b0)      * ulong(p.N) + ulong(n)] = acc0;
        if (b0 + 1u < p.B) C[ulong(b0 + 1u) * ulong(p.N) + ulong(n)] = acc1;
        if (b0 + 2u < p.B) C[ulong(b0 + 2u) * ulong(p.N) + ulong(n)] = acc2;
        if (b0 + 3u < p.B) C[ulong(b0 + 3u) * ulong(p.N) + ulong(n)] = acc3;
    }
}
)";

#endif /* KONTINUUM_SHADERS_GEMM_H */
