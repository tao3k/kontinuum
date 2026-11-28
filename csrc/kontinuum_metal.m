/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Kontinuum Audited Apple Silicon Metal GPU Backend (ADR-0002 & ADR-0003).
 *
 * Zero Python, zero Rust, zero PyTorch/MLX middleware: direct Objective-C/C11
 * Metal Compute & MetalPerformanceShaders backend sharing Kontinuum's C11
 * atomic COW KV slab arena via Apple Silicon Unified Memory zero-copy
 * (`newBufferWithBytesNoCopy:` + `MTLResourceStorageModeShared`).
 *
 * GPU Kernels (compiled once with strict IEEE-754 non-fast-math precision):
 *   1. `kont_msl_embed_gather`      — Token embedding gather on GPU
 *   2. `kont_msl_rmsnorm_0ulp`      — 0-ULP batch-invariant tree-reduction RMSNorm
 *   3. `kont_msl_gemm_0ulp`         — 0-ULP batch-invariant fixed-K-tile (TILE_K=16) GEMM
 *   4. `MPSMatrixMultiplication`    — Hardware simdgroup fast GPU GEMM (det=0)
 *   5. `kont_msl_rope_kv_scatter`   — RoPE + zero-copy write into C11 COW KV slabs
 *   6. `kont_msl_paged_cow_gqa`     — Paged COW multi-head GQA reading C11 page table
 *   7. `kont_msl_residual_add` & `kont_msl_swiglu`
 *   8. `kont_msl_bitset_argmax`     — 151,936-vocab L1 bitset masking + parallel argmax
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <dispatch/dispatch.h>

#include "kontinuum_internal.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * Metal Shading Language (MSL) Kernel Source — Strict IEEE-754 Precision
 * ========================================================================= */
static NSString *const kKontinuumMslSource = @R"(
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

/* 0-ULP batch-invariant deterministic RMSNorm:
 * Every batch row executes the exact same 256-lane tree reduction over x[b, 0..H-1]^2,
 * completely independent of batch size B. */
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

/* 0-ULP batch-invariant fixed-K-tile (TILE_K = 16) deterministic GEMM:
 * C[b, n] = sum_{k=0..K-1} A[b, k] * W[n, k].
 * Every output element (b, n) executes an identical fixed 16-wide pairwise
 * reduction tree per K-chunk in strict ascending chunk order, independent of B. */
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

/* 0-ULP batch-invariant FP16-weight x FP32-activation simdgroup-coalesced GEMV/GEMM.
 * 1 simdgroup (32 lanes) per output row (b, n), 4 rows per threadgroup (32x4 = 128 threads).
 * 128-bit coalesced half4x2 loads along K + ZERO-BARRIER fixed 5-step simd_shuffle_down
 * FP32 pairwise reduction tree => saturates M2 Pro 200 GB/s unified memory AND guarantees
 * memcmp==0 B=1==B=16==B=64 invariance! */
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

    /* Zero-barrier fixed 32-lane pairwise reduction tree (identical across all B). */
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

/* 0-ULP batch-invariant 4-bit (Q4_0, group_size=32) Metal GEMV for B=1..3.
 * 128-bit coalesced `uint4` weight loads + zero-barrier 5-step simd_shuffle_down. */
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

/* 0-ULP batch-invariant 4-bit (Q4_0) 4x-Batch Register-Blocked GEMM (B >= 4):
 * Reads & unpacks each 128-bit `uint4` weight block & FP16 scale ONCE across 4 batch rows,
 * cutting weight memory traffic AND 4-bit ALU unpack 4x while calling the exact same
 * `q4_dot_unpacked` to guarantee memcmp==0 bit-exactness with B=1! */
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

struct RopeScatterParams {
    uint  B;
    uint  H;
    uint  KV;
    uint  n_heads;
    uint  n_kv_heads;
    uint  head_dim;
    uint  layer;
    uint  tokens_per_block;
    uint  block_stride_floats;
    uint  max_blocks_per_seq;
    uint  has_bias;
    uint  rope_neox;
    float rope_theta;
};

/* Apply optional QKV bias + exact RoPE (interleaved or NeoX half-split for Qwen2.5/Llama-3)
 * and scatter K/V directly into Kontinuum's zero-copy unified-memory C11 COW KV slab arena. */
kernel void kont_msl_rope_kv_scatter(
    device float*       Q          [[buffer(0)]],
    device float*       K          [[buffer(1)]],
    device const float* V          [[buffer(2)]],
    device float*       slab_mem   [[buffer(3)]],
    device const int*   page_table [[buffer(4)]],
    device const uint*  positions  [[buffer(5)]],
    constant RopeScatterParams& p  [[buffer(6)]],
    device const float* bq         [[buffer(7)]],
    device const float* bk         [[buffer(8)]],
    device const float* bv         [[buffer(9)]],
    uint2 gid                      [[thread_position_in_grid]])
{
    uint pair_idx = gid.x; /* 0 .. H/2 - 1 */
    uint b        = gid.y;
    if (b >= p.B) return;

    uint pos = positions[b];
    uint half_hd = p.head_dim >> 1u;
    uint q_total_pairs = p.n_heads * half_hd;
    if (pair_idx < q_total_pairs) {
        uint h = pair_idx / half_hd;
        uint i = pair_idx % half_hd;
        uint d0 = (p.rope_neox != 0u) ? i : (i << 1u);
        uint d1 = (p.rope_neox != 0u) ? (i + half_hd) : (d0 + 1u);
        float freq = 1.0f / pow(p.rope_theta, float(i << 1u) / float(p.head_dim));
        float angle = float(pos) * freq;
        float c = cos(angle);
        float s = sin(angle);
        uint qbase = b * p.H + h * p.head_dim;
        uint qbi   = h * p.head_dim;
        float v0 = Q[qbase + d0] + ((p.has_bias != 0u) ? bq[qbi + d0] : 0.0f);
        float v1 = Q[qbase + d1] + ((p.has_bias != 0u) ? bq[qbi + d1] : 0.0f);
        Q[qbase + d0] = v0 * c - v1 * s;
        Q[qbase + d1] = v0 * s + v1 * c;
    }

    uint kv_total_pairs = p.n_kv_heads * half_hd;
    if (pair_idx < kv_total_pairs) {
        uint kvh = pair_idx / half_hd;
        uint i   = pair_idx % half_hd;
        uint d0  = (p.rope_neox != 0u) ? i : (i << 1u);
        uint d1  = (p.rope_neox != 0u) ? (i + half_hd) : (d0 + 1u);
        float freq = 1.0f / pow(p.rope_theta, float(i << 1u) / float(p.head_dim));
        float angle = float(pos) * freq;
        float c = cos(angle);
        float s = sin(angle);
        uint kbase = b * p.KV + kvh * p.head_dim;
        uint kbi   = kvh * p.head_dim;
        float k0 = K[kbase + d0] + ((p.has_bias != 0u) ? bk[kbi + d0] : 0.0f);
        float k1 = K[kbase + d1] + ((p.has_bias != 0u) ? bk[kbi + d1] : 0.0f);
        float rk0 = k0 * c - k1 * s;
        float rk1 = k0 * s + k1 * c;
        K[kbase + d0] = rk0;
        K[kbase + d1] = rk1;

        uint blk_idx  = pos / p.tokens_per_block;
        uint blk_slot = pos % p.tokens_per_block;
        int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];

        uint per_layer = p.tokens_per_block * 2u * p.KV;
        uint per_slot  = 2u * p.KV;
        uint base = uint(bid) * p.block_stride_floats
                  + p.layer * per_layer
                  + blk_slot * per_slot;
        uint k_dst = base + kvh * p.head_dim;
        uint v_dst = base + p.KV + kvh * p.head_dim;

        slab_mem[k_dst + d0] = rk0;
        slab_mem[k_dst + d1] = rk1;
        slab_mem[v_dst + d0] = V[kbase + d0] + ((p.has_bias != 0u) ? bv[kbi + d0] : 0.0f);
        slab_mem[v_dst + d1] = V[kbase + d1] + ((p.has_bias != 0u) ? bv[kbi + d1] : 0.0f);
    }
}

/* Real GPU Paged/COW Tree GQA Attention reading Kontinuum's C11 COW slab arena
 * directly in unified memory via page_table. 1 thread per (head_dim lane, (b, h))
 * with threadgroup reduction over head_dim for each past token t <= pos. */
kernel void kont_msl_paged_cow_gqa(
    device const float* Q          [[buffer(0)]],
    device const float* slab_mem   [[buffer(1)]],
    device const int*   page_table [[buffer(2)]],
    device const uint*  positions  [[buffer(3)]],
    device float*       OUT        [[buffer(4)]],
    constant RopeScatterParams& p  [[buffer(5)]],
    uint2 tgid                     [[threadgroup_position_in_grid]],
    uint tid                       [[thread_index_in_threadgroup]])
{
    uint h = tgid.x;
    uint b = tgid.y;
    if (b >= p.B || h >= p.n_heads) return;

    uint pos = positions[b];
    uint kv_mul = p.n_heads / p.n_kv_heads;
    uint kvh = h / kv_mul;
    float inv_sqrt_hd = 1.0f / sqrt(float(p.head_dim));
    uint per_layer = p.tokens_per_block * 2u * p.KV;
    uint per_slot  = 2u * p.KV;
    uint q_base = b * p.H + h * p.head_dim;

    /* Online Flash-style numerically stable softmax across t = 0..pos (zero scratch!) */
    threadgroup float dot_buf[128];
    float q_val = (tid < p.head_dim) ? Q[q_base + tid] : 0.0f;
    float out_acc = 0.0f;
    float running_max = -FLT_MAX;
    float running_sum = 0.0f;

    for (uint t = 0u; t <= pos; ++t) {
        uint blk_idx  = t / p.tokens_per_block;
        uint blk_slot = t % p.tokens_per_block;
        int  bid      = page_table[b * p.max_blocks_per_seq + blk_idx];
        uint kv_base  = uint(bid) * p.block_stride_floats
                      + p.layer * per_layer
                      + blk_slot * per_slot;
        uint k_off = kv_base + kvh * p.head_dim;
        uint v_off = kv_base + p.KV + kvh * p.head_dim;

        dot_buf[tid] = (tid < p.head_dim) ? (q_val * slab_mem[k_off + tid]) : 0.0f;
        threadgroup_barrier(mem_flags::mem_threadgroup);

        /* Fixed 128-lane deterministic pairwise reduction for Q.K */
        for (uint stride = 64u; stride > 0u; stride >>= 1u) {
            if (tid < stride) {
                dot_buf[tid] = dot_buf[tid] + dot_buf[tid + stride];
            }
            threadgroup_barrier(mem_flags::mem_threadgroup);
        }

        float score = dot_buf[0] * inv_sqrt_hd;
        float new_max = (score > running_max) ? score : running_max;
        float scale_old = (running_sum == 0.0f) ? 0.0f : exp(running_max - new_max);
        float weight_t  = exp(score - new_max);
        running_sum = running_sum * scale_old + weight_t;
        running_max = new_max;

        if (tid < p.head_dim) {
            out_acc = out_acc * scale_old + weight_t * slab_mem[v_off + tid];
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (tid < p.head_dim) {
        OUT[b * p.H + h * p.head_dim + tid] = out_acc / running_sum;
    }
}

kernel void kont_msl_residual_add(
    device float*       X   [[buffer(0)]],
    device const float* DX  [[buffer(1)]],
    constant uint&      len [[buffer(2)]],
    uint gid                [[thread_position_in_grid]])
{
    if (gid < len) {
        X[gid] = X[gid] + DX[gid];
    }
}

kernel void kont_msl_swiglu(
    device float*       HB  [[buffer(0)]],
    device const float* HB2 [[buffer(1)]],
    constant uint&      len [[buffer(2)]],
    uint gid                [[thread_position_in_grid]])
{
    if (gid < len) {
        float g = HB[gid];
        HB[gid] = (g / (1.0f + exp(-g))) * HB2[gid];
    }
}

struct ArgmaxParams {
    uint B;
    uint V;
    uint n_words;
};

/* Real GPU 151,936-vocab XGrammar-aligned Bitset Masking + Deterministic Argmax.
 * 1 threadgroup (256 threads) per batch sequence b; deterministic tie-break by
 * lowest token id so B=1 == B=N bit-exactness is preserved end-to-end. */
kernel void kont_msl_bitset_argmax(
    device const float*    logits     [[buffer(0)]],
    device const uint64_t* mask_words [[buffer(1)]],
    device const uint*     has_mask   [[buffer(2)]],
    device int*            out_tokens [[buffer(3)]],
    constant ArgmaxParams& p          [[buffer(4)]],
    uint b                            [[threadgroup_position_in_grid]],
    uint tid                          [[thread_index_in_threadgroup]])
{
    if (b >= p.B) return;
    threadgroup float s_val[256];
    threadgroup int   s_idx[256];

    device const float* row = logits + b * p.V;
    uint masked = has_mask[b];
    device const uint64_t* mw = mask_words + b * p.n_words;

    float best_v = -FLT_MAX;
    int   best_i = 0;
    bool  found  = false;

    for (uint v = tid; v < p.V; v += 256u) {
        bool allowed = true;
        if (masked != 0u) {
            uint64_t w = mw[v >> 6u];
            allowed = ((w >> (v & 63u)) & 1ULL) != 0ULL;
        }
        if (allowed) {
            float val = row[v];
            if (!found || val > best_v || (val == best_v && int(v) < best_i)) {
                best_v = val;
                best_i = int(v);
                found  = true;
            }
        }
    }

    s_val[tid] = found ? best_v : -FLT_MAX;
    s_idx[tid] = found ? best_i : 0x7fffffff;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) {
            float v0 = s_val[tid];
            int   i0 = s_idx[tid];
            float v1 = s_val[tid + stride];
            int   i1 = s_idx[tid + stride];
            bool pick1 = false;
            if (i0 == 0x7fffffff && i1 != 0x7fffffff) {
                pick1 = true;
            } else if (i1 != 0x7fffffff) {
                if (v1 > v0 || (v1 == v0 && i1 < i0)) pick1 = true;
            }
            if (pick1) {
                s_val[tid] = v1;
                s_idx[tid] = i1;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (tid == 0u) {
        out_tokens[b] = (s_idx[0] == 0x7fffffff) ? 0 : s_idx[0];
    }
}
)";

/* =========================================================================
 * Global Singleton Metal Runtime (Thread-Safe under 12-Core True-SMP)
 * ========================================================================= */
typedef struct {
    id<MTLDevice>               device;
    id<MTLCommandQueue>         queue;
    id<MTLComputePipelineState> pso_embed;
    id<MTLComputePipelineState> pso_embed_f16;
    id<MTLComputePipelineState> pso_embed_q4;
    id<MTLComputePipelineState> pso_f32_to_f16;
    id<MTLComputePipelineState> pso_rmsnorm_0ulp;
    id<MTLComputePipelineState> pso_gemm_0ulp;
    id<MTLComputePipelineState> pso_gemv_f16_0ulp;
    id<MTLComputePipelineState> pso_gemv_q4_0ulp;
    id<MTLComputePipelineState> pso_gemm_q4_0ulp_b4;
    id<MTLComputePipelineState> pso_rope_scatter;
    id<MTLComputePipelineState> pso_paged_gqa;
    id<MTLComputePipelineState> pso_residual_add;
    id<MTLComputePipelineState> pso_swiglu;
    id<MTLComputePipelineState> pso_bitset_argmax;
    char                        dev_name[128];
    int32_t                     unified_memory;
    uint32_t                    working_set_mb;
    int32_t                     ready;
} kont_metal_runtime_t;

static kont_metal_runtime_t g_metal_rt;
static dispatch_once_t      g_metal_once;

static id<MTLComputePipelineState> compile_pso(id<MTLDevice> dev, id<MTLLibrary> lib, NSString *name) {
    NSError *err = nil;
    id<MTLFunction> fn = [lib newFunctionWithName:name];
    if (!fn) return nil;
    return [dev newComputePipelineStateWithFunction:fn error:&err];
}

static kont_metal_runtime_t *metal_rt_get(void) {
    dispatch_once(&g_metal_once, ^{
        @autoreleasepool {
            id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
            if (!dev) return;
            id<MTLCommandQueue> q = [dev newCommandQueue];
            if (!q) return;

            MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            opts.fastMathEnabled = NO;
#pragma clang diagnostic pop

            NSError *err = nil;
            id<MTLLibrary> lib = [dev newLibraryWithSource:kKontinuumMslSource options:opts error:&err];
            if (!lib) {
                fprintf(stderr, "kontinuum_metal: MSL compile error: %s\n",
                        err ? [[err localizedDescription] UTF8String] : "unknown");
                return;
            }

            g_metal_rt.device            = dev;
            g_metal_rt.queue             = q;
            g_metal_rt.pso_embed         = compile_pso(dev, lib, @"kont_msl_embed_gather");
            g_metal_rt.pso_embed_f16     = compile_pso(dev, lib, @"kont_msl_embed_gather_f16");
            g_metal_rt.pso_embed_q4      = compile_pso(dev, lib, @"kont_msl_embed_gather_q4");
            g_metal_rt.pso_f32_to_f16    = compile_pso(dev, lib, @"kont_msl_f32_to_f16");
            g_metal_rt.pso_rmsnorm_0ulp  = compile_pso(dev, lib, @"kont_msl_rmsnorm_0ulp");
            g_metal_rt.pso_gemm_0ulp     = compile_pso(dev, lib, @"kont_msl_gemm_0ulp");
            g_metal_rt.pso_gemv_f16_0ulp = compile_pso(dev, lib, @"kont_msl_gemv_f16_0ulp");
            g_metal_rt.pso_gemv_q4_0ulp  = compile_pso(dev, lib, @"kont_msl_gemv_q4_0ulp");
            g_metal_rt.pso_gemm_q4_0ulp_b4 = compile_pso(dev, lib, @"kont_msl_gemm_q4_0ulp_b4");
            g_metal_rt.pso_rope_scatter  = compile_pso(dev, lib, @"kont_msl_rope_kv_scatter");
            g_metal_rt.pso_paged_gqa     = compile_pso(dev, lib, @"kont_msl_paged_cow_gqa");
            g_metal_rt.pso_residual_add  = compile_pso(dev, lib, @"kont_msl_residual_add");
            g_metal_rt.pso_swiglu        = compile_pso(dev, lib, @"kont_msl_swiglu");
            g_metal_rt.pso_bitset_argmax = compile_pso(dev, lib, @"kont_msl_bitset_argmax");

            if (!g_metal_rt.pso_embed || !g_metal_rt.pso_embed_f16 || !g_metal_rt.pso_embed_q4 ||
                !g_metal_rt.pso_f32_to_f16 || !g_metal_rt.pso_rmsnorm_0ulp ||
                !g_metal_rt.pso_gemm_0ulp || !g_metal_rt.pso_gemv_f16_0ulp ||
                !g_metal_rt.pso_gemv_q4_0ulp || !g_metal_rt.pso_gemm_q4_0ulp_b4 ||
                !g_metal_rt.pso_rope_scatter || !g_metal_rt.pso_paged_gqa ||
                !g_metal_rt.pso_residual_add || !g_metal_rt.pso_swiglu ||
                !g_metal_rt.pso_bitset_argmax) {
                return;
            }

            const char *nm = [[dev name] UTF8String];
            snprintf(g_metal_rt.dev_name, sizeof(g_metal_rt.dev_name), "%s", nm ? nm : "Apple-Metal");
            g_metal_rt.unified_memory = [dev hasUnifiedMemory] ? 1 : 0;
            g_metal_rt.working_set_mb = (uint32_t)([dev recommendedMaxWorkingSetSize] / (1024ULL * 1024ULL));
            g_metal_rt.ready = 1;
        }
    });
    return &g_metal_rt;
}

int32_t kont_metal_available(void) {
    return metal_rt_get()->ready;
}

const char *kont_metal_device_name(void) {
    kont_metal_runtime_t *rt = metal_rt_get();
    return rt->ready ? rt->dev_name : "unavailable";
}

int32_t kont_metal_has_unified_memory(void) {
    return metal_rt_get()->unified_memory;
}

uint32_t kont_metal_working_set_mb(void) {
    return metal_rt_get()->working_set_mb;
}

/* =========================================================================
 * Metal GPU 0-ULP Batch-Invariance Verifiers & 152k Bitset GPU Benchmark
 * ========================================================================= */
typedef struct { uint32_t B; uint32_t H; float eps; } host_rms_params_t;
typedef struct { uint32_t B; uint32_t N; uint32_t K; } host_gemm_params_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t N; uint32_t K; uint32_t _pad; } host_q4_gemm_params_t;
typedef struct { uint32_t B; uint32_t H; } host_embed_params_t;
typedef struct { uint64_t qs_offset_bytes; uint32_t B; uint32_t H; } host_q4_embed_params_t;
typedef struct {
    uint32_t B, H, KV, n_heads, n_kv_heads, head_dim, layer, tokens_per_block,
             block_stride_floats, max_blocks_per_seq, has_bias, rope_neox;
    float    rope_theta;
} host_rope_params_t;
typedef struct { uint32_t B; uint32_t V; uint32_t n_words; } host_argmax_params_t;

int32_t kont_metal_verify_0ulp_rmsnorm_f32(uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = metal_rt_get();
    if (!rt->ready || dim == 0 || batch_size == 0) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        id<MTLBuffer> bufX  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufY1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufYN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufX || !bufW || !bufY1 || !bufYN) return 0;

        float *x = (float *)bufX.contents;
        float *w = (float *)bufW.contents;
        for (uint32_t i = 0; i < dim; ++i) {
            w[i] = 0.75f + (float)((i * 19u) % 31u) * 0.02f;
            float base = sinf((float)(i + 1u) * 0.137f) * 2.5f + cosf((float)i * 0.071f);
            for (uint32_t b = 0; b < batch_size; ++b) {
                x[(size_t)b * dim + i] = (b == 0) ? base : (base * 0.5f + (float)(b % 7u) * 0.1f);
            }
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_rmsnorm_0ulp];

        host_rms_params_t p1 = {1u, dim, 1e-6f};
        [enc setBuffer:bufX  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufY1 offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        host_rms_params_t pN = {batch_size, dim, 1e-6f};
        [enc setBuffer:bufX  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufYN offset:0 atIndex:2];
        [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        return (memcmp(bufY1.contents, bufYN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_0ulp_gemm_f32(uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = metal_rt_get();
    if (!rt->ready || dim == 0 || batch_size == 0) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t mat_bytes = (size_t)dim * (size_t)dim * sizeof(float);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:mat_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN) return 0;

        float *a = (float *)bufA.contents;
        float *w = (float *)bufW.contents;
        for (uint32_t i = 0; i < dim * dim; ++i) {
            w[i] = sinf((float)(i + 3u) * 0.017f) * 0.25f;
        }
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                a[(size_t)b * dim + k] = (b == 0) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
            }
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_gemm_0ulp];

        host_gemm_params_t p1 = {1u, dim, dim};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreads:MTLSizeMake(dim, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

        host_gemm_params_t pN = {batch_size, dim, dim};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufCN offset:0 atIndex:2];
        [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreads:MTLSizeMake(dim, batch_size, 1) threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_0ulp_gemm_f16(uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = metal_rt_get();
    if (!rt->ready || dim == 0 || batch_size == 0) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t mat_bytes = (size_t)dim * (size_t)dim * sizeof(uint16_t);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:mat_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN) return 0;

        float *a = (float *)bufA.contents;
        __fp16 *w = (__fp16 *)bufW.contents;
        for (uint32_t i = 0; i < dim * dim; ++i) {
            w[i] = (__fp16)(sinf((float)(i + 3u) * 0.017f) * 0.25f);
        }
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                a[(size_t)b * dim + k] = (b == 0) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
            }
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_gemv_f16_0ulp];

        host_gemm_params_t p1 = {1u, dim, dim};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 3u) / 4u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];

        host_gemm_params_t pN = {batch_size, dim, dim};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufCN offset:0 atIndex:2];
        [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 3u) / 4u, batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

int32_t kont_metal_verify_0ulp_gemm_q4(uint32_t dim, uint32_t batch_size) {
    kont_metal_runtime_t *rt = metal_rt_get();
    if (!rt->ready || dim == 0 || (dim & 31u) != 0u || batch_size == 0) return 0;
    @autoreleasepool {
        size_t row_bytes = (size_t)dim * sizeof(float);
        size_t qs_off    = kont_q4_qs_bytes(dim, dim);
        size_t mat_bytes = kont_q4_matrix_bytes(dim, dim);
        id<MTLBuffer> bufA  = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufW  = [rt->device newBufferWithLength:mat_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:row_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufCN = [rt->device newBufferWithLength:row_bytes * batch_size options:MTLResourceStorageModeShared];
        if (!bufA || !bufW || !bufC1 || !bufCN) return 0;

        float *a = (float *)bufA.contents;
        uint8_t *wraw = (uint8_t *)bufW.contents;
        uint32_t *qs = (uint32_t *)wraw;
        __fp16 *sc = (__fp16 *)(wraw + qs_off);
        uint32_t nb = dim / 32u;
        for (uint32_t n = 0; n < dim; ++n) {
            for (uint32_t blk = 0; blk < nb; ++blk) {
                sc[(size_t)n * nb + blk] = (__fp16)(0.03f + 0.01f * sinf((float)(n * 17u + blk)));
                for (uint32_t w = 0; w < 4u; ++w) {
                    qs[((size_t)n * nb + blk) * 4u + w] = 0x9753ECA8u ^ ((n + 1u) * 2654435761u + blk * 31u + w);
                }
            }
        }
        for (uint32_t b = 0; b < batch_size; ++b) {
            for (uint32_t k = 0; k < dim; ++k) {
                float base = cosf((float)(k + 1u) * 0.113f) * 1.25f;
                a[(size_t)b * dim + k] = (b == 0) ? base : (base * 0.7f + (float)(b % 5u) * 0.05f);
            }
        }

        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];

        /* B=1 via single-row Q4_0 GEMV */
        [enc setComputePipelineState:rt->pso_gemv_q4_0ulp];
        host_q4_gemm_params_t p1 = {(uint64_t)qs_off, 1u, dim, dim, 0u};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufC1 offset:0 atIndex:2];
        [enc setBytes:&p1 length:sizeof(p1) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 3u) / 4u, 1, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];

        /* B=batch_size via 4x-batch register-blocked Q4_0 GEMM -> MUST match B=1 bit-for-bit! */
        [enc setComputePipelineState:(batch_size >= 4u ? rt->pso_gemm_q4_0ulp_b4 : rt->pso_gemv_q4_0ulp)];
        host_q4_gemm_params_t pN = {(uint64_t)qs_off, batch_size, dim, dim, 0u};
        [enc setBuffer:bufA  offset:0 atIndex:0];
        [enc setBuffer:bufW  offset:0 atIndex:1];
        [enc setBuffer:bufCN offset:0 atIndex:2];
        [enc setBytes:&pN length:sizeof(pN) atIndex:3];
        [enc dispatchThreadgroups:MTLSizeMake((dim + 3u) / 4u, batch_size >= 4u ? (batch_size + 3u) / 4u : batch_size, 1)
            threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];

        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        return (memcmp(bufC1.contents, bufCN.contents, row_bytes) == 0) ? 1 : 0;
    }
}

uint64_t kont_metal_bench_bitset_152k(uint32_t batch_size, uint32_t iters) {
    kont_metal_runtime_t *rt = metal_rt_get();
    if (!rt->ready || batch_size == 0 || iters == 0) return 0;
    @autoreleasepool {
        const uint32_t V = 151936u;
        const uint32_t n_words = (V + 63u) / 64u;
        id<MTLBuffer> bufLogits = [rt->device newBufferWithLength:(size_t)batch_size * V * sizeof(float)
                                                          options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufMasks  = [rt->device newBufferWithLength:(size_t)batch_size * n_words * sizeof(uint64_t)
                                                          options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufHasM   = [rt->device newBufferWithLength:(size_t)batch_size * sizeof(uint32_t)
                                                          options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut    = [rt->device newBufferWithLength:(size_t)batch_size * sizeof(int32_t)
                                                          options:MTLResourceStorageModeShared];
        if (!bufLogits || !bufMasks || !bufHasM || !bufOut) return 0;

        float *lg = (float *)bufLogits.contents;
        uint64_t *mw = (uint64_t *)bufMasks.contents;
        uint32_t *hm = (uint32_t *)bufHasM.contents;
        memset(mw, 0, (size_t)batch_size * n_words * sizeof(uint64_t));
        for (uint32_t b = 0; b < batch_size; ++b) {
            hm[b] = 1u;
            for (uint32_t v = 0; v < V; ++v) {
                lg[(size_t)b * V + v] = (float)((v * 2654435761u + b) & 1023u) * 0.01f;
            }
            for (uint32_t k = 0; k < 256u; ++k) {
                uint32_t tok = (k * 577u + b * 13u) % V;
                mw[(size_t)b * n_words + (tok >> 6u)] |= (1ULL << (tok & 63u));
            }
        }

        host_argmax_params_t p = {batch_size, V, n_words};
        uint64_t acc = 0;
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_bitset_argmax];
        [enc setBuffer:bufLogits offset:0 atIndex:0];
        [enc setBuffer:bufMasks  offset:0 atIndex:1];
        [enc setBuffer:bufHasM   offset:0 atIndex:2];
        [enc setBuffer:bufOut    offset:0 atIndex:3];
        [enc setBytes:&p length:sizeof(p) atIndex:4];
        for (uint32_t it = 0; it < iters; ++it) {
            [enc dispatchThreadgroups:MTLSizeMake(batch_size, 1, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];

        const int32_t *out = (const int32_t *)bufOut.contents;
        for (uint32_t b = 0; b < batch_size; ++b) acc += (uint64_t)(out[b] + 1);
        return acc;
    }
}

/* =========================================================================
 * Persistent Unified-Memory Metal Transformer Batch Execution Context
 * ========================================================================= */
typedef struct {
    id<MTLBuffer> rms_att;
    id<MTLBuffer> wq;
    id<MTLBuffer> wk;
    id<MTLBuffer> wv;
    id<MTLBuffer> bq;
    id<MTLBuffer> bk;
    id<MTLBuffer> bv;
    id<MTLBuffer> wo;
    id<MTLBuffer> rms_ffn;
    id<MTLBuffer> w_gate;
    id<MTLBuffer> w_up;
    id<MTLBuffer> w_down;
} kont_metal_layer_t;

#define KONT_MPS_CACHE_CAP 32

typedef struct {
    uint32_t                 B;
    uint32_t                 N;
    uint32_t                 K;
    MPSMatrixMultiplication *mm;
} kont_mps_cache_entry_t;

struct kont_metal_ctx {
    const kont_model_t *model;
    kont_arena_t       *arena;
    uint32_t            max_batch;
    uint32_t            max_seq_len;
    uint32_t            max_blocks_per_seq;
    uint32_t            mask_n_words;
    int32_t             zero_copy_arena;
    uint32_t            weight_dtype; /* 0 = F32, 1 = F16 */

    /* Model weight buffers (uploaded once to Unified Memory) */
    id<MTLBuffer>       tok_embed;
    id<MTLBuffer>       rms_final;
    id<MTLBuffer>       lm_head;
    id<MTLBuffer>       dummy_bias;
    kont_metal_layer_t *layers;

    /* Live zero-copy C11 COW KV slab arena buffer */
    id<MTLBuffer>       slab_buf;

    /* Cached MPSMatrixMultiplication kernels keyed by (B, N, K) */
    kont_mps_cache_entry_t mps_cache[KONT_MPS_CACHE_CAP];
    uint32_t               mps_cache_len;

    /* Pre-allocated activation & control buffers (zero per-step malloc!) */
    id<MTLBuffer>       buf_in_tokens;
    id<MTLBuffer>       buf_positions;
    id<MTLBuffer>       buf_page_table;
    id<MTLBuffer>       buf_has_mask;
    id<MTLBuffer>       buf_mask_words;
    id<MTLBuffer>       buf_out_tokens;

    id<MTLBuffer>       buf_X;
    id<MTLBuffer>       buf_XB;
    id<MTLBuffer>       buf_XB2;
    id<MTLBuffer>       buf_Q;
    id<MTLBuffer>       buf_K;
    id<MTLBuffer>       buf_V;
    id<MTLBuffer>       buf_HB;
    id<MTLBuffer>       buf_HB2;
    id<MTLBuffer>       buf_A_f16;
    id<MTLBuffer>       buf_logits;
};

static id<MTLBuffer> upload_f32(id<MTLDevice> dev, const float *src, size_t count) {
    return [dev newBufferWithBytes:src
                            length:count * sizeof(float)
                           options:MTLResourceStorageModeShared];
}

static id<MTLBuffer> upload_u16(id<MTLDevice> dev, const uint16_t *src, size_t count) {
    return [dev newBufferWithBytes:src
                            length:count * sizeof(uint16_t)
                           options:MTLResourceStorageModeShared];
}

static id<MTLBuffer> upload_bytes(id<MTLDevice> dev, const uint8_t *src, size_t nbytes) {
    return [dev newBufferWithBytes:src
                            length:nbytes
                           options:MTLResourceStorageModeShared];
}

kont_metal_ctx_t *kont_metal_ctx_create(const kont_model_t *m, kont_arena_t *arena,
                                        uint32_t max_batch, uint32_t max_seq_len) {
    kont_metal_runtime_t *rt = metal_rt_get();
    if (!rt->ready || !m || !arena || max_batch == 0 || max_seq_len == 0) return NULL;
    if (m->head_dim > 128u) return NULL;

    @autoreleasepool {
        kont_metal_ctx_t *mc = (kont_metal_ctx_t *)calloc(1, sizeof(kont_metal_ctx_t));
        if (!mc) return NULL;
        mc->model = m;
        mc->arena = arena;
        mc->max_batch = max_batch;
        mc->max_seq_len = max_seq_len;
        mc->max_blocks_per_seq = (max_seq_len + m->tokens_per_block - 1u) / m->tokens_per_block + 2u;
        mc->mask_n_words = (m->vocab_size + 63u) / 64u;
        mc->weight_dtype = m->weight_dtype;

        /* Zero-copy wrap of Kontinuum's page-aligned C11 COW KV slab arena! */
        mc->slab_buf = [rt->device newBufferWithBytesNoCopy:arena->slab_mem
                                                     length:arena->slab_alloc_bytes
                                                    options:MTLResourceStorageModeShared
                                                deallocator:nil];
        if (!mc->slab_buf) {
            free(mc);
            return NULL;
        }
        mc->zero_copy_arena = 1;
        mc->dummy_bias = [rt->device newBufferWithLength:16 options:MTLResourceStorageModeShared];

        mc->rms_final = upload_f32(rt->device, m->rms_final, m->hidden_dim);
        if (m->weight_dtype == 2u) {
            size_t emb_b = kont_q4_matrix_bytes(m->vocab_size, m->hidden_dim);
            mc->tok_embed = upload_bytes(rt->device, m->tok_embed_q4, emb_b);
            mc->lm_head   = (m->tie_word_embeddings && m->lm_head_q4 == m->tok_embed_q4)
                            ? mc->tok_embed
                            : upload_bytes(rt->device, m->lm_head_q4, emb_b);
        } else if (m->weight_dtype == 1u) {
            mc->tok_embed = upload_u16(rt->device, m->tok_embed_f16, (size_t)m->vocab_size * m->hidden_dim);
            mc->lm_head   = (m->tie_word_embeddings && m->lm_head_f16 == m->tok_embed_f16)
                            ? mc->tok_embed
                            : upload_u16(rt->device, m->lm_head_f16, (size_t)m->vocab_size * m->hidden_dim);
        } else {
            mc->tok_embed = upload_f32(rt->device, m->tok_embed, (size_t)m->vocab_size * m->hidden_dim);
            mc->lm_head   = upload_f32(rt->device, m->lm_head,   (size_t)m->vocab_size * m->hidden_dim);
        }
        mc->layers = (kont_metal_layer_t *)calloc(m->n_layers, sizeof(kont_metal_layer_t));
        if (!mc->tok_embed || !mc->rms_final || !mc->lm_head || !mc->layers || !mc->dummy_bias) {
            kont_metal_ctx_destroy(mc);
            return NULL;
        }
        for (uint32_t l = 0; l < m->n_layers; ++l) {
            const kont_layer_weights_t *lw = &m->layers[l];
            mc->layers[l].rms_att = upload_f32(rt->device, lw->rms_att, m->hidden_dim);
            mc->layers[l].rms_ffn = upload_f32(rt->device, lw->rms_ffn, m->hidden_dim);
            mc->layers[l].bq = lw->bq ? upload_f32(rt->device, lw->bq, m->hidden_dim) : mc->dummy_bias;
            mc->layers[l].bk = lw->bk ? upload_f32(rt->device, lw->bk, m->kv_dim)     : mc->dummy_bias;
            mc->layers[l].bv = lw->bv ? upload_f32(rt->device, lw->bv, m->kv_dim)     : mc->dummy_bias;
            if (m->weight_dtype == 2u) {
                size_t wq_b   = kont_q4_matrix_bytes(m->hidden_dim, m->hidden_dim);
                size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, m->hidden_dim);
                size_t wffn_b = kont_q4_matrix_bytes(m->ffn_dim, m->hidden_dim);
                size_t wdn_b  = kont_q4_matrix_bytes(m->hidden_dim, m->ffn_dim);
                mc->layers[l].wq     = upload_bytes(rt->device, lw->wq_q4,     wq_b);
                mc->layers[l].wk     = upload_bytes(rt->device, lw->wk_q4,     wkv_b);
                mc->layers[l].wv     = upload_bytes(rt->device, lw->wv_q4,     wkv_b);
                mc->layers[l].wo     = upload_bytes(rt->device, lw->wo_q4,     wq_b);
                mc->layers[l].w_gate = upload_bytes(rt->device, lw->w_gate_q4, wffn_b);
                mc->layers[l].w_up   = upload_bytes(rt->device, lw->w_up_q4,   wffn_b);
                mc->layers[l].w_down = upload_bytes(rt->device, lw->w_down_q4, wdn_b);
            } else if (m->weight_dtype == 1u) {
                mc->layers[l].wq     = upload_u16(rt->device, lw->wq_f16,     (size_t)m->hidden_dim * m->hidden_dim);
                mc->layers[l].wk     = upload_u16(rt->device, lw->wk_f16,     (size_t)m->kv_dim * m->hidden_dim);
                mc->layers[l].wv     = upload_u16(rt->device, lw->wv_f16,     (size_t)m->kv_dim * m->hidden_dim);
                mc->layers[l].wo     = upload_u16(rt->device, lw->wo_f16,     (size_t)m->hidden_dim * m->hidden_dim);
                mc->layers[l].w_gate = upload_u16(rt->device, lw->w_gate_f16, (size_t)m->ffn_dim * m->hidden_dim);
                mc->layers[l].w_up   = upload_u16(rt->device, lw->w_up_f16,   (size_t)m->ffn_dim * m->hidden_dim);
                mc->layers[l].w_down = upload_u16(rt->device, lw->w_down_f16, (size_t)m->hidden_dim * m->ffn_dim);
            } else {
                mc->layers[l].wq     = upload_f32(rt->device, lw->wq,     (size_t)m->hidden_dim * m->hidden_dim);
                mc->layers[l].wk     = upload_f32(rt->device, lw->wk,     (size_t)m->kv_dim * m->hidden_dim);
                mc->layers[l].wv     = upload_f32(rt->device, lw->wv,     (size_t)m->kv_dim * m->hidden_dim);
                mc->layers[l].wo     = upload_f32(rt->device, lw->wo,     (size_t)m->hidden_dim * m->hidden_dim);
                mc->layers[l].w_gate = upload_f32(rt->device, lw->w_gate, (size_t)m->ffn_dim * m->hidden_dim);
                mc->layers[l].w_up   = upload_f32(rt->device, lw->w_up,   (size_t)m->ffn_dim * m->hidden_dim);
                mc->layers[l].w_down = upload_f32(rt->device, lw->w_down, (size_t)m->hidden_dim * m->ffn_dim);
            }
        }

        const uint32_t B = max_batch;
        const uint32_t H = m->hidden_dim;
        const uint32_t KV = m->kv_dim;
        const uint32_t F = m->ffn_dim;
        const uint32_t V = m->vocab_size;
        const uint32_t max_k = (F > H) ? F : H;

        mc->buf_in_tokens  = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];
        mc->buf_positions  = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        mc->buf_page_table = [rt->device newBufferWithLength:(size_t)B * mc->max_blocks_per_seq * sizeof(int32_t) options:MTLResourceStorageModeShared];
        mc->buf_has_mask   = [rt->device newBufferWithLength:(size_t)B * sizeof(uint32_t) options:MTLResourceStorageModeShared];
        mc->buf_mask_words = [rt->device newBufferWithLength:(size_t)B * mc->mask_n_words * sizeof(uint64_t) options:MTLResourceStorageModeShared];
        mc->buf_out_tokens = [rt->device newBufferWithLength:(size_t)B * sizeof(int32_t) options:MTLResourceStorageModeShared];

        mc->buf_X      = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB     = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_XB2    = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_Q      = [rt->device newBufferWithLength:(size_t)B * H     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_K      = [rt->device newBufferWithLength:(size_t)B * KV    * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_V      = [rt->device newBufferWithLength:(size_t)B * KV    * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB     = [rt->device newBufferWithLength:(size_t)B * F     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_HB2    = [rt->device newBufferWithLength:(size_t)B * F     * sizeof(float) options:MTLResourceStorageModeShared];
        mc->buf_A_f16  = [rt->device newBufferWithLength:(size_t)B * max_k * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        mc->buf_logits = [rt->device newBufferWithLength:(size_t)B * V     * sizeof(float) options:MTLResourceStorageModeShared];

        return mc;
    }
}

void kont_metal_ctx_destroy(kont_metal_ctx_t *mc) {
    if (!mc) return;
    @autoreleasepool {
        if (mc->layers && mc->model) {
            for (uint32_t l = 0; l < mc->model->n_layers; ++l) {
                mc->layers[l].rms_att = nil;
                mc->layers[l].wq      = nil;
                mc->layers[l].wk      = nil;
                mc->layers[l].wv      = nil;
                mc->layers[l].bq      = nil;
                mc->layers[l].bk      = nil;
                mc->layers[l].bv      = nil;
                mc->layers[l].wo      = nil;
                mc->layers[l].rms_ffn = nil;
                mc->layers[l].w_gate  = nil;
                mc->layers[l].w_up    = nil;
                mc->layers[l].w_down  = nil;
            }
            free(mc->layers);
        }
        mc->tok_embed = nil; mc->rms_final = nil; mc->lm_head = nil; mc->dummy_bias = nil;
        mc->slab_buf = nil;
        for (uint32_t i = 0; i < mc->mps_cache_len; ++i) {
            mc->mps_cache[i].mm = nil;
        }
        mc->buf_in_tokens = nil; mc->buf_positions = nil; mc->buf_page_table = nil;
        mc->buf_has_mask = nil; mc->buf_mask_words = nil; mc->buf_out_tokens = nil;
        mc->buf_X = nil; mc->buf_XB = nil; mc->buf_XB2 = nil;
        mc->buf_Q = nil; mc->buf_K = nil; mc->buf_V = nil;
        mc->buf_HB = nil; mc->buf_HB2 = nil; mc->buf_A_f16 = nil; mc->buf_logits = nil;
        free(mc);
    }
}

int32_t kont_metal_ctx_zero_copy_arena(const kont_metal_ctx_t *mc) {
    return mc ? mc->zero_copy_arena : 0;
}

static MPSMatrixMultiplication *get_cached_mps_mm(kont_metal_runtime_t *rt,
                                                  kont_metal_ctx_t *mc,
                                                  uint32_t B, uint32_t N, uint32_t K) {
    for (uint32_t i = 0; i < mc->mps_cache_len; ++i) {
        if (mc->mps_cache[i].B == B && mc->mps_cache[i].N == N && mc->mps_cache[i].K == K) {
            return mc->mps_cache[i].mm;
        }
    }
    MPSMatrixMultiplication *mm = [[MPSMatrixMultiplication alloc] initWithDevice:rt->device
                                                                    transposeLeft:NO
                                                                   transposeRight:YES
                                                                       resultRows:B
                                                                    resultColumns:N
                                                                  interiorColumns:K
                                                                            alpha:1.0
                                                                             beta:0.0];
    if (mc->mps_cache_len < KONT_MPS_CACHE_CAP) {
        uint32_t idx = mc->mps_cache_len++;
        mc->mps_cache[idx].B  = B;
        mc->mps_cache[idx].N  = N;
        mc->mps_cache[idx].K  = K;
        mc->mps_cache[idx].mm = mm;
    }
    return mm;
}

static inline id<MTLComputeCommandEncoder> ensure_enc(id<MTLCommandBuffer> cb,
                                                      id<MTLComputeCommandEncoder> __strong *enc_ptr) {
    if (!*enc_ptr) *enc_ptr = [cb computeCommandEncoder];
    return *enc_ptr;
}

static inline void flush_enc(id<MTLComputeCommandEncoder> __strong *enc_ptr) {
    if (*enc_ptr) {
        [*enc_ptr endEncoding];
        *enc_ptr = nil;
    }
}

static void encode_gemm(kont_metal_runtime_t *rt,
                        kont_metal_ctx_t *mc,
                        id<MTLCommandBuffer> cb,
                        id<MTLComputeCommandEncoder> __strong *enc_ptr,
                        id<MTLBuffer> bufA,
                        id<MTLBuffer> bufW,
                        id<MTLBuffer> bufC,
                        uint32_t B, uint32_t N, uint32_t K,
                        int32_t deterministic_gemm) {
    if (mc->weight_dtype == 2u) {
        /* 16B-aligned Q4_0 path (real 0.5B / 3B / 7B HuggingFace models):
         *   - Always stays in ONE continuous compute encoder AND is ALWAYS 100% 0-ULP batch-invariant!
         *   - B >= 4 uses 4x-batch register-blocked kernel (4x fewer weight reads, bit-exact with B=1!). */
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        host_q4_gemm_params_t p = {(uint64_t)kont_q4_qs_bytes(N, K), B, N, K, 0u};
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        if (B >= 4u) {
            [enc setComputePipelineState:rt->pso_gemm_q4_0ulp_b4];
            [enc dispatchThreadgroups:MTLSizeMake((N + 3u) / 4u, (B + 3u) / 4u, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
        } else {
            [enc setComputePipelineState:rt->pso_gemv_q4_0ulp];
            [enc dispatchThreadgroups:MTLSizeMake((N + 3u) / 4u, B, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
        }
        return;
    }

    if (mc->weight_dtype == 1u) {
        /* Packed FP16 weight path (real HuggingFace Qwen2.5 / Llama models):
         *   - det==1 OR B < 24: zero-barrier simdgroup-coalesced `pso_gemv_f16_0ulp`
         *     kept inside the SAME continuous compute encoder (zero encoder restart tax!)
         *   - det==0 && B >= 24: cast tiny B x K activations to FP16 + hardware MPS FP16xFP16->FP32! */
        if (deterministic_gemm || B < 24u) {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
            [enc setComputePipelineState:rt->pso_gemv_f16_0ulp];
            host_gemm_params_t p = {B, N, K};
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBuffer:bufW offset:0 atIndex:1];
            [enc setBuffer:bufC offset:0 atIndex:2];
            [enc setBytes:&p length:sizeof(p) atIndex:3];
            [enc dispatchThreadgroups:MTLSizeMake((N + 3u) / 4u, B, 1)
                threadsPerThreadgroup:MTLSizeMake(32, 4, 1)];
        } else {
            uint32_t bk_len = B * K;
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
            [enc setComputePipelineState:rt->pso_f32_to_f16];
            [enc setBuffer:bufA          offset:0 atIndex:0];
            [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:1];
            [enc setBytes:&bk_len length:sizeof(bk_len) atIndex:2];
            [enc dispatchThreads:MTLSizeMake(bk_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            flush_enc(enc_ptr);

            MPSMatrixDescriptor *descA = [MPSMatrixDescriptor matrixDescriptorWithRows:B
                                                                               columns:K
                                                                              rowBytes:(size_t)K * sizeof(uint16_t)
                                                                              dataType:MPSDataTypeFloat16];
            MPSMatrixDescriptor *descW = [MPSMatrixDescriptor matrixDescriptorWithRows:N
                                                                               columns:K
                                                                              rowBytes:(size_t)K * sizeof(uint16_t)
                                                                              dataType:MPSDataTypeFloat16];
            MPSMatrixDescriptor *descC = [MPSMatrixDescriptor matrixDescriptorWithRows:B
                                                                               columns:N
                                                                              rowBytes:(size_t)N * sizeof(float)
                                                                              dataType:MPSDataTypeFloat32];
            MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:mc->buf_A_f16 descriptor:descA];
            MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW descriptor:descW];
            MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
            MPSMatrixMultiplication *mm = get_cached_mps_mm(rt, mc, B, N, K);
            [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
        }
        return;
    }

    /* FP32 weight path (legacy/synthetic models) */
    if (deterministic_gemm || B < 32u) {
        id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
        [enc setComputePipelineState:rt->pso_gemm_0ulp];
        host_gemm_params_t p = {B, N, K};
        [enc setBuffer:bufA offset:0 atIndex:0];
        [enc setBuffer:bufW offset:0 atIndex:1];
        [enc setBuffer:bufC offset:0 atIndex:2];
        [enc setBytes:&p length:sizeof(p) atIndex:3];
        NSUInteger tx = (N >= 64u) ? 32u : ((N >= 16u) ? 16u : 8u);
        NSUInteger ty = (B >= 8u)  ? 8u  : B;
        [enc dispatchThreads:MTLSizeMake(N, B, 1)
       threadsPerThreadgroup:MTLSizeMake(tx, ty, 1)];
    } else {
        flush_enc(enc_ptr);
        MPSMatrixDescriptor *descA = [MPSMatrixDescriptor matrixDescriptorWithRows:B
                                                                           columns:K
                                                                          rowBytes:(size_t)K * sizeof(float)
                                                                          dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descW = [MPSMatrixDescriptor matrixDescriptorWithRows:N
                                                                           columns:K
                                                                          rowBytes:(size_t)K * sizeof(float)
                                                                          dataType:MPSDataTypeFloat32];
        MPSMatrixDescriptor *descC = [MPSMatrixDescriptor matrixDescriptorWithRows:B
                                                                           columns:N
                                                                          rowBytes:(size_t)N * sizeof(float)
                                                                          dataType:MPSDataTypeFloat32];
        MPSMatrix *matA = [[MPSMatrix alloc] initWithBuffer:bufA descriptor:descA];
        MPSMatrix *matW = [[MPSMatrix alloc] initWithBuffer:bufW descriptor:descW];
        MPSMatrix *matC = [[MPSMatrix alloc] initWithBuffer:bufC descriptor:descC];
        MPSMatrixMultiplication *mm = get_cached_mps_mm(rt, mc, B, N, K);
        [mm encodeToCommandBuffer:cb leftMatrix:matA rightMatrix:matW resultMatrix:matC];
    }
}

static void encode_rmsnorm(kont_metal_runtime_t *rt, id<MTLCommandBuffer> cb,
                           id<MTLComputeCommandEncoder> __strong *enc_ptr,
                           id<MTLBuffer> bufX, id<MTLBuffer> bufW, id<MTLBuffer> bufY,
                           uint32_t B, uint32_t H, float eps) {
    id<MTLComputeCommandEncoder> enc = ensure_enc(cb, enc_ptr);
    [enc setComputePipelineState:rt->pso_rmsnorm_0ulp];
    host_rms_params_t p = {B, H, eps};
    [enc setBuffer:bufX offset:0 atIndex:0];
    [enc setBuffer:bufW offset:0 atIndex:1];
    [enc setBuffer:bufY offset:0 atIndex:2];
    [enc setBytes:&p length:sizeof(p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

int32_t kont_metal_batch_exec(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc, int32_t deterministic_gemm) {
    return kont_metal_batch_exec_ex(mc, bc, deterministic_gemm, 1);
}

int32_t kont_metal_batch_exec_ex(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc,
                                 int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_runtime_t *rt = metal_rt_get();
    if (!rt->ready || !mc || !bc || bc->cur_batch == 0) return 0;
    const kont_model_t *m = mc->model;
    const uint32_t B  = bc->cur_batch;
    const uint32_t H  = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F  = m->ffn_dim;
    const uint32_t V  = m->vocab_size;
    if (B > mc->max_batch) return 0;

    @autoreleasepool {
        /* 1. Prepare COW slab blocks & compact page-table/masks in Unified Memory */
        int32_t  *in_toks    = (int32_t  *)mc->buf_in_tokens.contents;
        uint32_t *positions  = (uint32_t *)mc->buf_positions.contents;
        int32_t  *page_table = (int32_t  *)mc->buf_page_table.contents;
        uint32_t *has_mask   = (uint32_t *)mc->buf_has_mask.contents;
        uint64_t *mask_words = (uint64_t *)mc->buf_mask_words.contents;

        for (uint32_t b = 0; b < B; ++b) {
            kont_seq_t *seq = bc->seqs[b];
            int32_t tid = bc->in_tokens[b];
            uint32_t pos = bc->positions[b];
            if (!seq || seq->arena != mc->arena || tid < 0 || (uint32_t)tid >= V) return 0;
            uint32_t blk_idx = pos / m->tokens_per_block;
            if (blk_idx >= mc->max_blocks_per_seq) return 0;
            while (seq->num_blocks <= blk_idx) {
                if (kont_seq_append_new_block(seq) < 0) return 0;
            }
            in_toks[b]   = tid;
            positions[b] = pos;
            memcpy(page_table + (size_t)b * mc->max_blocks_per_seq,
                   seq->block_ids,
                   (size_t)(blk_idx + 1u) * sizeof(int32_t));
            const kont_bitset_t *bs = bc->masks[b];
            if (compute_logits && bs && bs->n_words >= mc->mask_n_words) {
                has_mask[b] = 1u;
                memcpy(mask_words + (size_t)b * mc->mask_n_words,
                       bs->words,
                       (size_t)mc->mask_n_words * sizeof(uint64_t));
            } else {
                has_mask[b] = 0u;
            }
        }

        /* 2. Encode the ENTIRE Multi-Layer Forward Pass + COW Attention + Bitset Argmax
         *    into ONE SINGLE Metal Command Buffer AND ONE CONTINUOUS Compute Encoder
         *    (zero encoder restarts across all 24 layers on the 0-ULP / small-batch path!). */
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> active_enc = nil;

        /* 2a. Token Embedding Gather on GPU (Q4_0, F16, or F32) */
        {
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            [enc setBuffer:mc->tok_embed     offset:0 atIndex:0];
            [enc setBuffer:mc->buf_in_tokens offset:0 atIndex:1];
            [enc setBuffer:mc->buf_X         offset:0 atIndex:2];
            if (mc->weight_dtype == 2u) {
                [enc setComputePipelineState:rt->pso_embed_q4];
                host_q4_embed_params_t qep = {(uint64_t)kont_q4_qs_bytes(V, H), B, H};
                [enc setBytes:&qep length:sizeof(qep) atIndex:3];
            } else {
                [enc setComputePipelineState:(mc->weight_dtype == 1u ? rt->pso_embed_f16 : rt->pso_embed)];
                host_embed_params_t ep = {B, H};
                [enc setBytes:&ep length:sizeof(ep) atIndex:3];
            }
            [enc dispatchThreads:MTLSizeMake(H, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        }

        const uint32_t block_stride_floats = mc->arena->bytes_per_block / (uint32_t)sizeof(float);
        const uint32_t bh_len = B * H;
        const uint32_t bf_len = B * F;

        /* 2b. Layer-by-Layer Transformer Blocks */
        for (uint32_t l = 0; l < m->n_layers; ++l) {
            kont_metal_layer_t *ml = &mc->layers[l];

            encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_att, mc->buf_XB, B, H, m->rms_eps);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wq, mc->buf_Q, B, H,  H, deterministic_gemm);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wk, mc->buf_K, B, KV, H, deterministic_gemm);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wv, mc->buf_V, B, KV, H, deterministic_gemm);

            /* Optional QKV Bias + RoPE (NeoX/interleaved) + Zero-Copy Scatter to COW Arena + Paged GQA */
            {
                host_rope_params_t rp = {
                    B, H, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                    l, m->tokens_per_block, block_stride_floats, mc->max_blocks_per_seq,
                    m->has_qkv_bias, m->rope_neox, m->rope_theta
                };
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_rope_scatter];
                [enc setBuffer:mc->buf_Q          offset:0 atIndex:0];
                [enc setBuffer:mc->buf_K          offset:0 atIndex:1];
                [enc setBuffer:mc->buf_V          offset:0 atIndex:2];
                [enc setBuffer:mc->slab_buf       offset:0 atIndex:3];
                [enc setBuffer:mc->buf_page_table offset:0 atIndex:4];
                [enc setBuffer:mc->buf_positions  offset:0 atIndex:5];
                [enc setBytes:&rp length:sizeof(rp) atIndex:6];
                [enc setBuffer:ml->bq             offset:0 atIndex:7];
                [enc setBuffer:ml->bk             offset:0 atIndex:8];
                [enc setBuffer:ml->bv             offset:0 atIndex:9];
                [enc dispatchThreads:MTLSizeMake(H / 2u, B, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

                [enc setComputePipelineState:rt->pso_paged_gqa];
                [enc setBuffer:mc->buf_Q          offset:0 atIndex:0];
                [enc setBuffer:mc->slab_buf       offset:0 atIndex:1];
                [enc setBuffer:mc->buf_page_table offset:0 atIndex:2];
                [enc setBuffer:mc->buf_positions  offset:0 atIndex:3];
                [enc setBuffer:mc->buf_XB         offset:0 atIndex:4];
                [enc setBytes:&rp length:sizeof(rp) atIndex:5];
                [enc dispatchThreadgroups:MTLSizeMake(m->n_heads, B, 1)
                    threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            }

            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->wo, mc->buf_XB2, B, H, H, deterministic_gemm);

            /* Residual Add */
            {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_residual_add];
                [enc setBuffer:mc->buf_X   offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB2 offset:0 atIndex:1];
                [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }

            /* FFN RMSNorm + SwiGLU MLP */
            encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, ml->rms_ffn, mc->buf_XB, B, H, m->rms_eps);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_gate, mc->buf_HB,  B, F, H, deterministic_gemm);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, ml->w_up,   mc->buf_HB2, B, F, H, deterministic_gemm);

            {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_swiglu];
                [enc setBuffer:mc->buf_HB  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_HB2 offset:0 atIndex:1];
                [enc setBytes:&bf_len length:sizeof(bf_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bf_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }

            encode_gemm(rt, mc, cb, &active_enc, mc->buf_HB, ml->w_down, mc->buf_XB, B, H, F, deterministic_gemm);

            {
                id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
                [enc setComputePipelineState:rt->pso_residual_add];
                [enc setBuffer:mc->buf_X  offset:0 atIndex:0];
                [enc setBuffer:mc->buf_XB offset:0 atIndex:1];
                [enc setBytes:&bh_len length:sizeof(bh_len) atIndex:2];
                [enc dispatchThreads:MTLSizeMake(bh_len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            }
        }

        /* 2c. Final RMSNorm + LM Head GEMM + GPU Bitset Masking & Argmax (skipped on non-final prefill tokens!) */
        if (compute_logits) {
            encode_rmsnorm(rt, cb, &active_enc, mc->buf_X, mc->rms_final, mc->buf_XB, B, H, m->rms_eps);
            encode_gemm(rt, mc, cb, &active_enc, mc->buf_XB, mc->lm_head, mc->buf_logits, B, V, H, deterministic_gemm);

            host_argmax_params_t ap = {B, V, mc->mask_n_words};
            id<MTLComputeCommandEncoder> enc = ensure_enc(cb, &active_enc);
            [enc setComputePipelineState:rt->pso_bitset_argmax];
            [enc setBuffer:mc->buf_logits     offset:0 atIndex:0];
            [enc setBuffer:mc->buf_mask_words offset:0 atIndex:1];
            [enc setBuffer:mc->buf_has_mask   offset:0 atIndex:2];
            [enc setBuffer:mc->buf_out_tokens offset:0 atIndex:3];
            [enc setBytes:&ap length:sizeof(ap) atIndex:4];
            [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        }
        flush_enc(&active_enc);

        /* 3. Single GPU Commit & Wait */
        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status == MTLCommandBufferStatusError) {
            fprintf(stderr, "kontinuum_metal: command buffer error: %s\n",
                    cb.error ? [[cb.error localizedDescription] UTF8String] : "unknown");
            return 0;
        }

        if (compute_logits) {
            memcpy(bc->out_tokens, mc->buf_out_tokens.contents, (size_t)B * sizeof(int32_t));
        } else {
            memset(bc->out_tokens, 0, (size_t)B * sizeof(int32_t));
        }
        return (int32_t)B;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
