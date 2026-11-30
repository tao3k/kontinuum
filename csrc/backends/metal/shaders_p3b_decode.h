/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 7 (Step D / P3b Single-Request
 * Decode Speed Crusher — 100% Cross-Kernel 0-ULP):
 *   1. `kont_msl_lm_head_q4_vec4_0ulp` (Lean Theorem 31):
 *      32-lane coalesced `uint4` Q4_0 LM-Head streaming at DRAM roofline
 *      with deterministic FP32 binary-tree shuffle reduction (`B=1..2048`).
 *   2. Zero-`threadgroup_barrier` 1-Simdgroup (`32` threads, `2.3-6.5 KB` TG)
 *      `B <= 8` 0-ULP GEMM kernels (`1sg_8x16`) for `Q4_0` & `FP16`:
 *      replaces 4-simdgroup cross-TG barriers with single-simdgroup
 *      `simdgroup_barrier`, loads only `min(8, B - b0)` active rows of `A`,
 *      and executes the exact step-8 hardware MMA sequence (`memcmp == 0` vs `64x64`).
 *   3. Zero-`threadgroup_barrier` Dual-Matrix 1-Simdgroup Fused `Gate+Up+SwiGLU`
 *      (`1sg_8x8`) for `Q4_0` (`3.45 KB` TG, lanes 0..15 unpack `W_gate` while
 *      lanes 16..31 unpack `W_up` in parallel -> 1 barrier per K-tile instead of 4!).
 *   4. Zero-`threadgroup_barrier` Single-Pass Fused `QKV` (`1sg_8x8`, Lean Theorem 32):
 *      merges `Wq`, `Wk`, `Wv` into a single grid across `H + 2*KV` output rows,
 *      eliminating 72/48 kernel dispatches per token and curing GPU core starvation
 *      on small `KV=128..256` projections while preserving bit-exact `memcmp == 0`.
 */

#ifndef KONTINUUM_SHADERS_P3B_DECODE_H
#define KONTINUUM_SHADERS_P3B_DECODE_H

static NSString *const kKontinuumMslP3bDecodePart = @R"(

struct FusedQkvParams {
    ulong qs_off_q;
    ulong qs_off_kv;
    uint  B;
    uint  H;
    uint  KV;
    uint  _pad;
};

/* =========================================================================
 * 1. Vectorized 32-Lane 0-ULP Q4_0 LM-Head (Lean Theorem 31, B=1 & B>1 b4)
 *    Zero stack spills: dedicated scalar-register B=1 kernel plus 4-row
 *    register-tiled `b4` kernel reading Q4_0 weights ONCE per 4 batch rows.
 * ========================================================================= */

kernel void kont_msl_lm_head_q4_vec4_0ulp(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  sg                 [[simdgroup_index_in_threadgroup]],
    uint  lane               [[thread_index_in_simdgroup]])
{
    uint b = tgid.y;
    uint n = tgid.x * 4u + sg;
    if (b >= p.B || n >= p.N) return;

    ulong nb = ulong(p.K >> 5u);
    device const float4* a4_row = (device const float4*)(A + ulong(b) * ulong(p.K));
    device const uint4*  qw     = (device const uint4*)W_q4;
    device const half*   sc     = (device const half*)(W_q4 + p.qs_offset_bytes);

    float acc = 0.0f;
    for (ulong blk = ulong(lane); blk < nb; blk += 32ul) {
        ulong idx = ulong(n) * nb + blk;
        uint4 w = qw[idx];
        float d = float(sc[idx]);
        device const float4* ap = a4_row + (blk << 3u);
        float4 bsum = float4(0.0f);
        uint words[4] = {w.x, w.y, w.z, w.w};
        #pragma unroll
        for (uint wi = 0u; wi < 4u; ++wi) {
            uint wd = words[wi];
            float4 q0 = float4(float(int(wd & 0xFu) - 8),
                               float(int((wd >> 4u) & 0xFu) - 8),
                               float(int((wd >> 8u) & 0xFu) - 8),
                               float(int((wd >> 12u) & 0xFu) - 8));
            float4 q1 = float4(float(int((wd >> 16u) & 0xFu) - 8),
                               float(int((wd >> 20u) & 0xFu) - 8),
                               float(int((wd >> 24u) & 0xFu) - 8),
                               float(int((wd >> 28u) & 0xFu) - 8));
            bsum = fma(ap[wi * 2u + 0u], q0, bsum);
            bsum = fma(ap[wi * 2u + 1u], q1, bsum);
        }
        acc = fma((bsum.x + bsum.y) + (bsum.z + bsum.w), d, acc);
    }
    acc = acc + simd_shuffle_down(acc, 16);
    acc = acc + simd_shuffle_down(acc, 8);
    acc = acc + simd_shuffle_down(acc, 4);
    acc = acc + simd_shuffle_down(acc, 2);
    acc = acc + simd_shuffle_down(acc, 1);
    if (lane == 0u) C[ulong(b) * ulong(p.N) + ulong(n)] = acc;
}

kernel void kont_msl_lm_head_q4_vec4_b4_0ulp(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  sg                 [[simdgroup_index_in_threadgroup]],
    uint  lane               [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 4u;
    uint n  = tgid.x * 4u + sg;
    if (b0 >= p.B || n >= p.N) return;

    ulong nb = ulong(p.K >> 5u);
    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);
    bool v1 = (b0 + 1u < p.B), v2 = (b0 + 2u < p.B), v3 = (b0 + 3u < p.B);
    device const float4* a0 = (device const float4*)(A + ulong(b0 + 0u) * ulong(p.K));
    device const float4* a1 = v1 ? (device const float4*)(A + ulong(b0 + 1u) * ulong(p.K)) : a0;
    device const float4* a2 = v2 ? (device const float4*)(A + ulong(b0 + 2u) * ulong(p.K)) : a0;
    device const float4* a3 = v3 ? (device const float4*)(A + ulong(b0 + 3u) * ulong(p.K)) : a0;

    float acc0 = 0.0f, acc1 = 0.0f, acc2 = 0.0f, acc3 = 0.0f;
    for (ulong blk = ulong(lane); blk < nb; blk += 32ul) {
        ulong idx = ulong(n) * nb + blk;
        uint4 w = qw[idx];
        float d = float(sc[idx]);
        ulong bo = blk << 3u;
        float4 s0 = float4(0.0f), s1 = float4(0.0f), s2 = float4(0.0f), s3 = float4(0.0f);
        uint words[4] = {w.x, w.y, w.z, w.w};
        #pragma unroll
        for (uint wi = 0u; wi < 4u; ++wi) {
            uint wd = words[wi];
            float4 q0 = float4(float(int(wd & 0xFu) - 8),
                               float(int((wd >> 4u) & 0xFu) - 8),
                               float(int((wd >> 8u) & 0xFu) - 8),
                               float(int((wd >> 12u) & 0xFu) - 8));
            float4 q1 = float4(float(int((wd >> 16u) & 0xFu) - 8),
                               float(int((wd >> 20u) & 0xFu) - 8),
                               float(int((wd >> 24u) & 0xFu) - 8),
                               float(int((wd >> 28u) & 0xFu) - 8));
            ulong wo = bo + ulong(wi * 2u);
            s0 = fma(a0[wo], q0, s0); s0 = fma(a0[wo + 1ul], q1, s0);
            if (v1) { s1 = fma(a1[wo], q0, s1); s1 = fma(a1[wo + 1ul], q1, s1); }
            if (v2) { s2 = fma(a2[wo], q0, s2); s2 = fma(a2[wo + 1ul], q1, s2); }
            if (v3) { s3 = fma(a3[wo], q0, s3); s3 = fma(a3[wo + 1ul], q1, s3); }
        }
        acc0 = fma((s0.x + s0.y) + (s0.z + s0.w), d, acc0);
        if (v1) acc1 = fma((s1.x + s1.y) + (s1.z + s1.w), d, acc1);
        if (v2) acc2 = fma((s2.x + s2.y) + (s2.z + s2.w), d, acc2);
        if (v3) acc3 = fma((s3.x + s3.y) + (s3.z + s3.w), d, acc3);
    }
    acc0 += simd_shuffle_down(acc0, 16); acc0 += simd_shuffle_down(acc0, 8); acc0 += simd_shuffle_down(acc0, 4); acc0 += simd_shuffle_down(acc0, 2); acc0 += simd_shuffle_down(acc0, 1);
    if (lane == 0u) C[ulong(b0 + 0u) * ulong(p.N) + ulong(n)] = acc0;
    if (v1) {
        acc1 += simd_shuffle_down(acc1, 16); acc1 += simd_shuffle_down(acc1, 8); acc1 += simd_shuffle_down(acc1, 4); acc1 += simd_shuffle_down(acc1, 2); acc1 += simd_shuffle_down(acc1, 1);
        if (lane == 0u) C[ulong(b0 + 1u) * ulong(p.N) + ulong(n)] = acc1;
    }
    if (v2) {
        acc2 += simd_shuffle_down(acc2, 16); acc2 += simd_shuffle_down(acc2, 8); acc2 += simd_shuffle_down(acc2, 4); acc2 += simd_shuffle_down(acc2, 2); acc2 += simd_shuffle_down(acc2, 1);
        if (lane == 0u) C[ulong(b0 + 2u) * ulong(p.N) + ulong(n)] = acc2;
    }
    if (v3) {
        acc3 += simd_shuffle_down(acc3, 16); acc3 += simd_shuffle_down(acc3, 8); acc3 += simd_shuffle_down(acc3, 4); acc3 += simd_shuffle_down(acc3, 2); acc3 += simd_shuffle_down(acc3, 1);
        if (lane == 0u) C[ulong(b0 + 3u) * ulong(p.N) + ulong(n)] = acc3;
    }
}

/* =========================================================================
 * 2. Zero-`threadgroup_barrier` 1-Simdgroup Q4_0 GEMM (`1sg_8x16`, B <= 8)
 * ========================================================================= */

kernel void kont_msl_gemm_q4_0ulp_1sg_8x16(
    device const float* A    [[buffer(0)]],
    device const uchar* W_q4 [[buffer(1)]],
    device float*       C    [[buffer(2)]],
    constant Q4GemmParams& p [[buffer(3)]],
    uint2 tgid               [[threadgroup_position_in_grid]],
    uint  lane               [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 16u;
    uint valid_rows = (b0 < p.B) ? min(8u, p.B - b0) : 0u;

    threadgroup half sA[8][72];
    threadgroup half sW[16][72];

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint ca2 = lane << 1u;
    for (uint r = valid_rows; r < 8u; ++r) {
        *(threadgroup half2*)(&sA[r][ca2]) = half2(0.0h);
    }

    ulong nb = ulong(p.K >> 5u);
    device const uint4* qw = (device const uint4*)W_q4;
    device const half*  sc = (device const half*)(W_q4 + p.qs_offset_bytes);

    uint r_w = lane >> 1u;
    uint bi  = lane & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);
    threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][bi << 5u]);

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        for (uint r = 0u; r < valid_rows; ++r) {
            if (k_base + ulong(ca2) + 1ul < ulong(p.K)) {
                float2 v = *(device const float2*)(A + ulong(b0 + r) * ulong(p.K) + k_base + ulong(ca2));
                *(threadgroup half2*)(&sA[r][ca2]) = half2(clamp(v, -65504.0f, 65504.0f));
            } else {
                sA[r][ca2] = (k_base + ulong(ca2) < ulong(p.K))
                    ? half(clamp(A[ulong(b0 + r) * ulong(p.K) + k_base + ulong(ca2)], -65504.0f, 65504.0f)) : 0.0h;
                sA[r][ca2 + 1u] = 0.0h;
            }
        }

        ulong blk = blk0 + ulong(bi);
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

        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_half8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 72);
            simdgroup_load(w0, &sW[0][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[8][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(c0, sOut + 0u, 16);
    simdgroup_store(c1, sOut + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    uint co = lane & 15u;
    if (n0 + co < p.N) {
        for (uint r = lane >> 4u; r < valid_rows; r += 2u) {
            C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + co)] = sOut[r * 16u + co];
        }
    }
}

/* =========================================================================
 * 3. Zero-`threadgroup_barrier` 1-Simdgroup FP16 GEMM (`1sg_8x16`, B <= 8)
 * ========================================================================= */

kernel void kont_msl_gemm_f16_0ulp_1sg_8x16(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  lane             [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 16u;
    uint valid_rows = (b0 < p.B) ? min(8u, p.B - b0) : 0u;

    threadgroup float sA[8][68];
    threadgroup float sW[16][68];

    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint ca2 = lane << 1u;
    for (uint r = valid_rows; r < 8u; ++r) {
        *(threadgroup float2*)(&sA[r][ca2]) = float2(0.0f);
    }

    uint r_w0 = lane >> 2u;
    uint cw0  = (lane & 3u) << 4u;

    for (uint k_base = 0u; k_base < p.K; k_base += 64u) {
        for (uint r = 0u; r < valid_rows; ++r) {
            if (k_base + ca2 + 1u < p.K) {
                *(threadgroup float2*)(&sA[r][ca2]) =
                    *(device const float2*)(A + ulong(b0 + r) * ulong(p.K) + ulong(k_base + ca2));
            } else {
                sA[r][ca2] = (k_base + ca2 < p.K)
                    ? A[ulong(b0 + r) * ulong(p.K) + ulong(k_base + ca2)] : 0.0f;
                sA[r][ca2 + 1u] = 0.0f;
            }
        }

        #pragma unroll
        for (uint rr = 0u; rr < 16u; rr += 8u) {
            uint rw = r_w0 + rr;
            uint ng = n0 + rw;
            if (ng < p.N && (k_base + cw0 + 15u < p.K)) {
                device const half* wp = W + ulong(ng) * ulong(p.K) + ulong(k_base + cw0);
                *(threadgroup float4*)(&sW[rw][cw0 +  0u]) = float4(*(device const half4*)(wp +  0u));
                *(threadgroup float4*)(&sW[rw][cw0 +  4u]) = float4(*(device const half4*)(wp +  4u));
                *(threadgroup float4*)(&sW[rw][cw0 +  8u]) = float4(*(device const half4*)(wp +  8u));
                *(threadgroup float4*)(&sW[rw][cw0 + 12u]) = float4(*(device const half4*)(wp + 12u));
            } else {
                for (uint j = 0u; j < 16u; ++j) {
                    sW[rw][cw0 + j] = (ng < p.N && (k_base + cw0 + j < p.K))
                        ? float(W[ulong(ng) * ulong(p.K) + ulong(k_base + cw0 + j)]) : 0.0f;
                }
            }
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 68);
            simdgroup_load(w0, &sW[0][ks], 68, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[8][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c0, sOut + 0u, 16);
    simdgroup_store(c1, sOut + 8u, 16);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    uint co = lane & 15u;
    if (n0 + co < p.N) {
        for (uint r = lane >> 4u; r < valid_rows; r += 2u) {
            C[ulong(b0 + r) * ulong(p.N) + ulong(n0 + co)] = sOut[r * 16u + co];
        }
    }
}

/* =========================================================================
 * 4. Zero-`threadgroup_barrier` Dual-Matrix 1-Simdgroup Fused Gate+Up+SwiGLU
 *    (`Q4_0`: 3.45 KB TG, lanes 0..15 load W_gate & lanes 16..31 load W_up!)
 * ========================================================================= */

kernel void kont_msl_fused_gate_up_swiglu_q4_1sg_8x8(
    device const float* A      [[buffer(0)]],
    device const uchar* W_gate [[buffer(1)]],
    device const uchar* W_up   [[buffer(2)]],
    device float*       HB     [[buffer(3)]],
    constant Q4GemmParams& p   [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  lane                 [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 8u;
    uint valid_rows = (b0 < p.B) ? min(8u, p.B - b0) : 0u;

    threadgroup half sA[8][72];
    threadgroup half sWg[8][72];
    threadgroup half sWu[8][72];

    simdgroup_float8x8 acc_g = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc_u = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint ca2 = lane << 1u;
    for (uint r = valid_rows; r < 8u; ++r) {
        *(threadgroup half2*)(&sA[r][ca2]) = half2(0.0h);
    }

    ulong nb = ulong(p.K >> 5u);
    uint is_up = lane >> 4u;
    uint sub   = lane & 15u;
    uint r_w   = sub >> 1u;
    uint bi    = sub & 1u;
    uint ng    = n0 + r_w;
    bool valid_w = (ng < p.N);

    device const uint4* qw = (device const uint4*)(is_up ? W_up : W_gate);
    device const half*  sc = (device const half*)((is_up ? W_up : W_gate) + p.qs_offset_bytes);
    threadgroup half4* dst = (threadgroup half4*)(is_up ? &sWu[r_w][bi << 5u] : &sWg[r_w][bi << 5u]);

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        for (uint r = 0u; r < valid_rows; ++r) {
            if (k_base + ulong(ca2) + 1ul < ulong(p.K)) {
                float2 v = *(device const float2*)(A + ulong(b0 + r) * ulong(p.K) + k_base + ulong(ca2));
                *(threadgroup half2*)(&sA[r][ca2]) = half2(clamp(v, -65504.0f, 65504.0f));
            } else {
                sA[r][ca2] = (k_base + ulong(ca2) < ulong(p.K))
                    ? half(clamp(A[ulong(b0 + r) * ulong(p.K) + k_base + ulong(ca2)], -65504.0f, 65504.0f)) : 0.0h;
                sA[r][ca2 + 1u] = 0.0h;
            }
        }

        ulong blk = blk0 + ulong(bi);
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

        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_half8x8 a_m, wg_m, wu_m;
            simdgroup_load(a_m,  &sA[0][ks],  72);
            simdgroup_load(wg_m, &sWg[0][ks], 72, ulong2(0, 0), true);
            simdgroup_load(wu_m, &sWu[0][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc_g, a_m, wg_m, acc_g);
            simdgroup_multiply_accumulate(acc_u, a_m, wu_m, acc_u);
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sGate = (threadgroup float*)(&sWg[0][0]);
    threadgroup float* sUp   = (threadgroup float*)(&sWu[0][0]);
    simdgroup_store(acc_g, sGate, 8);
    simdgroup_store(acc_u, sUp,   8);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    uint co = lane & 7u;
    if (n0 + co < p.N) {
        for (uint r = lane >> 3u; r < valid_rows; r += 4u) {
            float g = sGate[r * 8u + co];
            float u = sUp  [r * 8u + co];
            HB[ulong(b0 + r) * ulong(p.N) + ulong(n0 + co)] = (g / (1.0f + exp(-g))) * u;
        }
    }
}

/* =========================================================================
 * 5. Zero-`threadgroup_barrier` Dual-Matrix 1-Simdgroup Fused Gate+Up+SwiGLU
 *    (`FP16`: 6.5 KB TG, lanes 0..15 load W_gate & lanes 16..31 load W_up!)
 * ========================================================================= */

kernel void kont_msl_fused_gate_up_swiglu_f16_1sg_8x8(
    device const float* A      [[buffer(0)]],
    device const half*  W_gate [[buffer(1)]],
    device const half*  W_up   [[buffer(2)]],
    device float*       HB     [[buffer(3)]],
    constant GemmParams& p     [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  lane                 [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 8u;
    uint valid_rows = (b0 < p.B) ? min(8u, p.B - b0) : 0u;

    threadgroup float sA[8][68];
    threadgroup float sWg[8][68];
    threadgroup float sWu[8][68];

    simdgroup_float8x8 acc_g = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc_u = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint ca2 = lane << 1u;
    for (uint r = valid_rows; r < 8u; ++r) {
        *(threadgroup float2*)(&sA[r][ca2]) = float2(0.0f);
    }

    uint is_up = lane >> 4u;
    uint sub   = lane & 15u;
    uint r_w0  = sub >> 2u;
    uint cw0   = (sub & 3u) << 4u;
    device const half* W_src = is_up ? W_up : W_gate;

    for (uint k_base = 0u; k_base < p.K; k_base += 64u) {
        for (uint r = 0u; r < valid_rows; ++r) {
            if (k_base + ca2 + 1u < p.K) {
                *(threadgroup float2*)(&sA[r][ca2]) =
                    *(device const float2*)(A + ulong(b0 + r) * ulong(p.K) + ulong(k_base + ca2));
            } else {
                sA[r][ca2] = (k_base + ca2 < p.K)
                    ? A[ulong(b0 + r) * ulong(p.K) + ulong(k_base + ca2)] : 0.0f;
                sA[r][ca2 + 1u] = 0.0f;
            }
        }

        #pragma unroll
        for (uint rr = 0u; rr < 8u; rr += 4u) {
            uint rw = r_w0 + rr;
            uint ng = n0 + rw;
            threadgroup float* dst_row = is_up ? &sWu[rw][0] : &sWg[rw][0];
            if (ng < p.N && (k_base + cw0 + 15u < p.K)) {
                device const half* wp = W_src + ulong(ng) * ulong(p.K) + ulong(k_base + cw0);
                *(threadgroup float4*)(dst_row + cw0 +  0u) = float4(*(device const half4*)(wp +  0u));
                *(threadgroup float4*)(dst_row + cw0 +  4u) = float4(*(device const half4*)(wp +  4u));
                *(threadgroup float4*)(dst_row + cw0 +  8u) = float4(*(device const half4*)(wp +  8u));
                *(threadgroup float4*)(dst_row + cw0 + 12u) = float4(*(device const half4*)(wp + 12u));
            } else {
                for (uint j = 0u; j < 16u; ++j) {
                    dst_row[cw0 + j] = (ng < p.N && (k_base + cw0 + j < p.K))
                        ? float(W_src[ulong(ng) * ulong(p.K) + ulong(k_base + cw0 + j)]) : 0.0f;
                }
            }
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, wg_m, wu_m;
            simdgroup_load(a_m,  &sA[0][ks],  68);
            simdgroup_load(wg_m, &sWg[0][ks], 68, ulong2(0, 0), true);
            simdgroup_load(wu_m, &sWu[0][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc_g, a_m, wg_m, acc_g);
            simdgroup_multiply_accumulate(acc_u, a_m, wu_m, acc_u);
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sGate = &sWg[0][0];
    threadgroup float* sUp   = &sWu[0][0];
    simdgroup_store(acc_g, sGate, 8);
    simdgroup_store(acc_u, sUp,   8);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    uint co = lane & 7u;
    if (n0 + co < p.N) {
        for (uint r = lane >> 3u; r < valid_rows; r += 4u) {
            float g = sGate[r * 8u + co];
            float u = sUp  [r * 8u + co];
            HB[ulong(b0 + r) * ulong(p.N) + ulong(n0 + co)] = (g / (1.0f + exp(-g))) * u;
        }
    }
}

/* =========================================================================
 * 6. Zero-`threadgroup_barrier` Single-Pass Fused QKV (`Q4_0`, 1sg_8x8)
 *    (Lean Theorem 32: single dispatch across H + 2*KV rows, 2.3 KB TG)
 * ========================================================================= */

kernel void kont_msl_fused_qkv_q4_1sg_8x8(
    device const float* A         [[buffer(0)]],
    device const uchar* Wq        [[buffer(1)]],
    device const uchar* Wk        [[buffer(2)]],
    device const uchar* Wv        [[buffer(3)]],
    device float*       OutQ      [[buffer(4)]],
    device float*       OutK      [[buffer(5)]],
    device float*       OutV      [[buffer(6)]],
    constant FusedQkvParams& p    [[buffer(7)]],
    uint2 tgid                    [[threadgroup_position_in_grid]],
    uint  lane                    [[thread_index_in_simdgroup]])
{
    uint tg_q  = (p.H  + 7u) >> 3u;
    uint tg_kv = (p.KV + 7u) >> 3u;
    device const uchar* W_ptr;
    device float*       C_ptr;
    ulong               qs_off;
    uint                n0, local_N;
    if (tgid.x < tg_q) {
        W_ptr = Wq; C_ptr = OutQ; qs_off = p.qs_off_q;
        n0 = tgid.x * 8u; local_N = p.H;
    } else if (tgid.x < tg_q + tg_kv) {
        W_ptr = Wk; C_ptr = OutK; qs_off = p.qs_off_kv;
        n0 = (tgid.x - tg_q) * 8u; local_N = p.KV;
    } else {
        W_ptr = Wv; C_ptr = OutV; qs_off = p.qs_off_kv;
        n0 = (tgid.x - tg_q - tg_kv) * 8u; local_N = p.KV;
    }

    uint b0 = tgid.y * 8u;
    uint valid_rows = (b0 < p.B) ? min(8u, p.B - b0) : 0u;

    threadgroup half sA[8][72];
    threadgroup half sW[8][72];

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint ca2 = lane << 1u;
    for (uint r = valid_rows; r < 8u; ++r) {
        *(threadgroup half2*)(&sA[r][ca2]) = half2(0.0h);
    }

    ulong nb = ulong(p.H >> 5u);
    device const uint2* q2 = (device const uint2*)W_ptr;
    device const half*  sc = (device const half*)(W_ptr + qs_off);

    uint r_w = lane >> 2u;
    uint bi  = (lane >> 1u) & 1u;
    uint hi  = lane & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < local_N);
    threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][(bi << 5u) + (hi << 4u)]);

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        for (uint r = 0u; r < valid_rows; ++r) {
            if (k_base + ulong(ca2) + 1ul < ulong(p.H)) {
                float2 v = *(device const float2*)(A + ulong(b0 + r) * ulong(p.H) + k_base + ulong(ca2));
                *(threadgroup half2*)(&sA[r][ca2]) = half2(clamp(v, -65504.0f, 65504.0f));
            } else {
                sA[r][ca2] = (k_base + ulong(ca2) < ulong(p.H))
                    ? half(clamp(A[ulong(b0 + r) * ulong(p.H) + k_base + ulong(ca2)], -65504.0f, 65504.0f)) : 0.0h;
                sA[r][ca2 + 1u] = 0.0h;
            }
        }

        ulong blk = blk0 + ulong(bi);
        if (valid_w && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = q2[idx * 2ul + ulong(hi)];
            half d = sc[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h); dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_half8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 72);
            simdgroup_load(w_m, &sW[0][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, a_m, w_m, acc);
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(acc, sOut, 8);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    uint co = lane & 7u;
    if (n0 + co < local_N) {
        for (uint r = lane >> 3u; r < valid_rows; r += 4u) {
            C_ptr[ulong(b0 + r) * ulong(local_N) + ulong(n0 + co)] = sOut[r * 8u + co];
        }
    }
}

/* =========================================================================
 * 7. Zero-`threadgroup_barrier` Single-Pass Fused QKV (`FP16`, 1sg_8x8)
 *    (Lean Theorem 32: single dispatch across H + 2*KV rows, 4.35 KB TG)
 * ========================================================================= */

kernel void kont_msl_fused_qkv_f16_1sg_8x8(
    device const float* A         [[buffer(0)]],
    device const half*  Wq        [[buffer(1)]],
    device const half*  Wk        [[buffer(2)]],
    device const half*  Wv        [[buffer(3)]],
    device float*       OutQ      [[buffer(4)]],
    device float*       OutK      [[buffer(5)]],
    device float*       OutV      [[buffer(6)]],
    constant FusedQkvParams& p    [[buffer(7)]],
    uint2 tgid                    [[threadgroup_position_in_grid]],
    uint  lane                    [[thread_index_in_simdgroup]])
{
    uint tg_q  = (p.H  + 7u) >> 3u;
    uint tg_kv = (p.KV + 7u) >> 3u;
    device const half* W_ptr;
    device float*      C_ptr;
    uint               n0, local_N;
    if (tgid.x < tg_q) {
        W_ptr = Wq; C_ptr = OutQ; n0 = tgid.x * 8u; local_N = p.H;
    } else if (tgid.x < tg_q + tg_kv) {
        W_ptr = Wk; C_ptr = OutK; n0 = (tgid.x - tg_q) * 8u; local_N = p.KV;
    } else {
        W_ptr = Wv; C_ptr = OutV; n0 = (tgid.x - tg_q - tg_kv) * 8u; local_N = p.KV;
    }

    uint b0 = tgid.y * 8u;
    uint valid_rows = (b0 < p.B) ? min(8u, p.B - b0) : 0u;

    threadgroup float sA[8][68];
    threadgroup float sW[8][68];

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);

    uint ca2 = lane << 1u;
    for (uint r = valid_rows; r < 8u; ++r) {
        *(threadgroup float2*)(&sA[r][ca2]) = float2(0.0f);
    }

    uint r_w = lane >> 2u;
    uint cw0 = (lane & 3u) << 4u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < local_N);

    for (uint k_base = 0u; k_base < p.H; k_base += 64u) {
        for (uint r = 0u; r < valid_rows; ++r) {
            if (k_base + ca2 + 1u < p.H) {
                *(threadgroup float2*)(&sA[r][ca2]) =
                    *(device const float2*)(A + ulong(b0 + r) * ulong(p.H) + ulong(k_base + ca2));
            } else {
                sA[r][ca2] = (k_base + ca2 < p.H)
                    ? A[ulong(b0 + r) * ulong(p.H) + ulong(k_base + ca2)] : 0.0f;
                sA[r][ca2 + 1u] = 0.0f;
            }
        }

        if (valid_w && (k_base + cw0 + 15u < p.H)) {
            device const half* wp = W_ptr + ulong(ng) * ulong(p.H) + ulong(k_base + cw0);
            *(threadgroup float4*)(&sW[r_w][cw0 +  0u]) = float4(*(device const half4*)(wp +  0u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  4u]) = float4(*(device const half4*)(wp +  4u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  8u]) = float4(*(device const half4*)(wp +  8u));
            *(threadgroup float4*)(&sW[r_w][cw0 + 12u]) = float4(*(device const half4*)(wp + 12u));
        } else {
            for (uint j = 0u; j < 16u; ++j) {
                sW[r_w][cw0 + j] = (valid_w && (k_base + cw0 + j < p.H))
                    ? float(W_ptr[ulong(ng) * ulong(p.H) + ulong(k_base + cw0 + j)]) : 0.0f;
            }
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 68);
            simdgroup_load(w_m, &sW[0][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, a_m, w_m, acc);
        }

        simdgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(acc, sOut, 8);
    simdgroup_barrier(mem_flags::mem_threadgroup);

    uint co = lane & 7u;
    if (n0 + co < local_N) {
        for (uint r = lane >> 3u; r < valid_rows; r += 4u) {
            C_ptr[ulong(b0 + r) * ulong(local_N) + ulong(n0 + co)] = sOut[r * 8u + co];
        }
    }
}
)";

#endif /* KONTINUUM_SHADERS_P3B_DECODE_H */
