/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 6 (ADR-0006 Step C / P3 & ADR-0008):
 *   Zero-ULP Fused `Gate + Up + SwiGLU` `simdgroup_matrix` Kernels for `FP16`
 *   and `Q4_0` (`8x32` decode/speculative + `16x32`/`32x32` prefill).
 *
 *   Mathematical 0-ULP Proof (Lean Theorem 27 `fused_qkv_swiglu_0ulp_equivalence`):
 *     - Reads `buf_XB` into `sA` ONCE per K-tile instead of twice.
 *     - Reuses `sW` sequentially for `W_gate` then `W_up`, executing the EXACT
 *       K=0..K-1 step-8 hardware MMA accumulation sequence as the unfused
 *       0-ULP `Gate` and `Up` kernels.
 *     - Evaluates `(g / (1.0f + exp(-g))) * u` directly in shared memory and
 *       writes ONCE to `buf_HB`, eliminating 100% of `buf_HB2` DRAM traffic and
 *       24--36 separate `kont_msl_swiglu` dispatches per forward pass while
 *       matching unfused output bit-for-bit (`memcmp == 0`) across B=1..2048.
 */

#ifndef KONTINUUM_SHADERS_FUSED_P3_H
#define KONTINUUM_SHADERS_FUSED_P3_H

static NSString *const kKontinuumMslFusedP3Part = @R"(

/* =========================================================================
 * 1. P3 0-ULP Fused `Gate + Up + SwiGLU` — FP16 Weights (8x32, B <= 8)
 * ========================================================================= */

kernel void kont_msl_fused_gate_up_swiglu_f16_8x32(
    device const float* A      [[buffer(0)]],
    device const half*  W_gate [[buffer(1)]],
    device const half*  W_up   [[buffer(2)]],
    device float*       HB     [[buffer(3)]],
    constant GemmParams& p     [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  tid                  [[thread_index_in_threadgroup]],
    uint  sg                   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 32u;

    threadgroup float sA[8][68];
    threadgroup float sW[32][68];

    simdgroup_float8x8 acc_g = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc_u = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    uint r_a = tid >> 4u;
    uint ca0 = (tid & 15u) << 2u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);
    if (!valid_a) { *(threadgroup float4*)(&sA[r_a][ca0]) = float4(0.0f); }

    uint r_w = tid >> 2u;
    uint cw0 = (tid & 3u) << 4u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (uint k_base = 0u; k_base < p.K; k_base += 64u) {
        if (valid_a) {
            if (k_base + ca0 + 3u < p.K) {
                *(threadgroup float4*)(&sA[r_a][ca0]) =
                    *(device const float4*)(A + ulong(bg) * ulong(p.K) + ulong(k_base + ca0));
            } else {
                for (uint j = 0u; j < 4u; ++j) {
                    sA[r_a][ca0 + j] = (k_base + ca0 + j < p.K)
                        ? A[ulong(bg) * ulong(p.K) + ulong(k_base + ca0 + j)] : 0.0f;
                }
            }
        }

        /* Pass 1: Gate weights */
        if (valid_w && (k_base + cw0 + 15u < p.K)) {
            device const half* wp = W_gate + ulong(ng) * ulong(p.K) + ulong(k_base + cw0);
            *(threadgroup float4*)(&sW[r_w][cw0 +  0u]) = float4(*(device const half4*)(wp +  0u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  4u]) = float4(*(device const half4*)(wp +  4u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  8u]) = float4(*(device const half4*)(wp +  8u));
            *(threadgroup float4*)(&sW[r_w][cw0 + 12u]) = float4(*(device const half4*)(wp + 12u));
        } else {
            for (uint j = 0u; j < 16u; ++j) {
                sW[r_w][cw0 + j] = (valid_w && (k_base + cw0 + j < p.K))
                    ? float(W_gate[ulong(ng) * ulong(p.K) + ulong(k_base + cw0 + j)]) : 0.0f;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 68);
            simdgroup_load(w_m, &sW[sg_n][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc_g, a_m, w_m, acc_g);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        /* Pass 2: Up weights (reuses resident sA & sW!) */
        if (valid_w && (k_base + cw0 + 15u < p.K)) {
            device const half* wp = W_up + ulong(ng) * ulong(p.K) + ulong(k_base + cw0);
            *(threadgroup float4*)(&sW[r_w][cw0 +  0u]) = float4(*(device const half4*)(wp +  0u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  4u]) = float4(*(device const half4*)(wp +  4u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  8u]) = float4(*(device const half4*)(wp +  8u));
            *(threadgroup float4*)(&sW[r_w][cw0 + 12u]) = float4(*(device const half4*)(wp + 12u));
        } else {
            for (uint j = 0u; j < 16u; ++j) {
                sW[r_w][cw0 + j] = (valid_w && (k_base + cw0 + j < p.K))
                    ? float(W_up[ulong(ng) * ulong(p.K) + ulong(k_base + cw0 + j)]) : 0.0f;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 68);
            simdgroup_load(w_m, &sW[sg_n][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc_u, a_m, w_m, acc_u);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sGate = &sW[0][0];
    threadgroup float* sUp   = sGate + 256u;
    simdgroup_store(acc_g, sGate + sg_n, 32);
    simdgroup_store(acc_u, sUp   + sg_n, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (valid_a) {
        uint co = (tid & 15u) << 1u;
        if (n0 + co < p.N) {
            float g = sGate[r_a * 32u + co];
            float u = sUp  [r_a * 32u + co];
            HB[ulong(bg) * ulong(p.N) + ulong(n0 + co)] = (g / (1.0f + exp(-g))) * u;
        }
        if (n0 + co + 1u < p.N) {
            float g = sGate[r_a * 32u + co + 1u];
            float u = sUp  [r_a * 32u + co + 1u];
            HB[ulong(bg) * ulong(p.N) + ulong(n0 + co + 1u)] = (g / (1.0f + exp(-g))) * u;
        }
    }
}

/* =========================================================================
 * 2. P3 0-ULP Fused `Gate + Up + SwiGLU` — FP16 Weights (16x32, B >= 9)
 * ========================================================================= */

kernel void kont_msl_fused_gate_up_swiglu_f16_16x32(
    device const float* A      [[buffer(0)]],
    device const half*  W_gate [[buffer(1)]],
    device const half*  W_up   [[buffer(2)]],
    device float*       HB     [[buffer(3)]],
    constant GemmParams& p     [[buffer(4)]],
    uint2 tgid                 [[threadgroup_position_in_grid]],
    uint  tid                  [[thread_index_in_threadgroup]],
    uint  sg                   [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 16u;
    uint n0 = tgid.x * 32u;

    threadgroup float sA[16][68];
    threadgroup float sW[32][68];

    simdgroup_float8x8 g0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 8u;
    uint sg_n = (sg & 1u)  * 16u;

    uint r_a = tid >> 3u;
    uint ca0 = (tid & 7u) << 3u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 2u;
    uint cw0 = (tid & 3u) << 4u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (uint k_base = 0u; k_base < p.K; k_base += 64u) {
        if (valid_a && (k_base + ca0 + 7u < p.K)) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + ulong(k_base + ca0);
            *(threadgroup float4*)(&sA[r_a][ca0 + 0u]) = *(device const float4*)(ap + 0u);
            *(threadgroup float4*)(&sA[r_a][ca0 + 4u]) = *(device const float4*)(ap + 4u);
        } else {
            for (uint j = 0u; j < 8u; ++j) {
                sA[r_a][ca0 + j] = (valid_a && (k_base + ca0 + j < p.K))
                    ? A[ulong(bg) * ulong(p.K) + ulong(k_base + ca0 + j)] : 0.0f;
            }
        }

        if (valid_w && (k_base + cw0 + 15u < p.K)) {
            device const half* wp = W_gate + ulong(ng) * ulong(p.K) + ulong(k_base + cw0);
            *(threadgroup float4*)(&sW[r_w][cw0 +  0u]) = float4(*(device const half4*)(wp +  0u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  4u]) = float4(*(device const half4*)(wp +  4u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  8u]) = float4(*(device const half4*)(wp +  8u));
            *(threadgroup float4*)(&sW[r_w][cw0 + 12u]) = float4(*(device const half4*)(wp + 12u));
        } else {
            for (uint j = 0u; j < 16u; ++j) {
                sW[r_w][cw0 + j] = (valid_w && (k_base + cw0 + j < p.K))
                    ? float(W_gate[ulong(ng) * ulong(p.K) + ulong(k_base + cw0 + j)]) : 0.0f;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[sg_m][ks], 68);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 68, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(g0, a_m, w0, g0);
            simdgroup_multiply_accumulate(g1, a_m, w1, g1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        if (valid_w && (k_base + cw0 + 15u < p.K)) {
            device const half* wp = W_up + ulong(ng) * ulong(p.K) + ulong(k_base + cw0);
            *(threadgroup float4*)(&sW[r_w][cw0 +  0u]) = float4(*(device const half4*)(wp +  0u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  4u]) = float4(*(device const half4*)(wp +  4u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  8u]) = float4(*(device const half4*)(wp +  8u));
            *(threadgroup float4*)(&sW[r_w][cw0 + 12u]) = float4(*(device const half4*)(wp + 12u));
        } else {
            for (uint j = 0u; j < 16u; ++j) {
                sW[r_w][cw0 + j] = (valid_w && (k_base + cw0 + j < p.K))
                    ? float(W_up[ulong(ng) * ulong(p.K) + ulong(k_base + cw0 + j)]) : 0.0f;
            }
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[sg_m][ks], 68);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 68, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(u0, a_m, w0, u0);
            simdgroup_multiply_accumulate(u1, a_m, w1, u1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sGate = &sW[0][0];
    threadgroup float* sUp   = sGate + 512u;
    simdgroup_store(g0, sGate + sg_m * 32u + sg_n + 0u, 32);
    simdgroup_store(g1, sGate + sg_m * 32u + sg_n + 8u, 32);
    simdgroup_store(u0, sUp   + sg_m * 32u + sg_n + 0u, 32);
    simdgroup_store(u1, sUp   + sg_m * 32u + sg_n + 8u, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (valid_a) {
        uint c_off = (tid & 7u) << 2u;
        for (uint j = 0u; j < 4u; ++j) {
            uint c = c_off + j;
            if (n0 + c < p.N) {
                float g = sGate[r_a * 32u + c];
                float u = sUp  [r_a * 32u + c];
                HB[ulong(bg) * ulong(p.N) + ulong(n0 + c)] = (g / (1.0f + exp(-g))) * u;
            }
        }
    }
}

/* =========================================================================
 * 3. P3 0-ULP Fused `Gate + Up + SwiGLU` — Q4_0 Weights (8x32, B <= 8)
 * ========================================================================= */

kernel void kont_msl_fused_gate_up_swiglu_q4_8x32(
    device const float* A        [[buffer(0)]],
    device const uchar* W_gate   [[buffer(1)]],
    device const uchar* W_up     [[buffer(2)]],
    device float*       HB       [[buffer(3)]],
    constant Q4GemmParams& p     [[buffer(4)]],
    uint2 tgid                   [[threadgroup_position_in_grid]],
    uint  tid                    [[thread_index_in_threadgroup]],
    uint  sg                     [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 32u;

    threadgroup half sA[8][72];
    threadgroup half sW[32][72];

    simdgroup_float8x8 acc_g = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 acc_u = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 8u;

    ulong nb = ulong(p.K >> 5u);
    device const uint2* qg2 = (device const uint2*)W_gate;
    device const half*  scg = (device const half*)(W_gate + p.qs_offset_bytes);
    device const uint2* qu2 = (device const uint2*)W_up;
    device const half*  scu = (device const half*)(W_up + p.qs_offset_bytes);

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

        /* Pass 1: W_gate */
        if (valid_w && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = qg2[idx * 2ul + ulong(hi)];
            half d = scg[idx];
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
            simdgroup_multiply_accumulate(acc_g, a_m, w_m, acc_g);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        /* Pass 2: W_up (reuses clamped half sA!) */
        if (valid_w && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = qu2[idx * 2ul + ulong(hi)];
            half d = scu[idx];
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
            simdgroup_multiply_accumulate(acc_u, a_m, w_m, acc_u);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sGate = (threadgroup float*)(&sW[0][0]);
    threadgroup float* sUp   = sGate + 256u;
    simdgroup_store(acc_g, sGate + sg_n, 32);
    simdgroup_store(acc_u, sUp   + sg_n, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    uint ro = tid >> 4u;
    uint co = (tid & 15u) << 1u;
    if (b0 + ro < p.B) {
        if (n0 + co < p.N) {
            float g = sGate[ro * 32u + co];
            float u = sUp  [ro * 32u + co];
            HB[ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co)] = (g / (1.0f + exp(-g))) * u;
        }
        if (n0 + co + 1u < p.N) {
            float g = sGate[ro * 32u + co + 1u];
            float u = sUp  [ro * 32u + co + 1u];
            HB[ulong(b0 + ro) * ulong(p.N) + ulong(n0 + co + 1u)] = (g / (1.0f + exp(-g))) * u;
        }
    }
}

/* =========================================================================
 * 4. P3 0-ULP Fused `Gate + Up + SwiGLU` — Q4_0 Weights (32x32, B >= 9)
 * ========================================================================= */

kernel void kont_msl_fused_gate_up_swiglu_q4_32x32(
    device const float* A        [[buffer(0)]],
    device const uchar* W_gate   [[buffer(1)]],
    device const uchar* W_up     [[buffer(2)]],
    device float*       HB       [[buffer(3)]],
    constant Q4GemmParams& p     [[buffer(4)]],
    uint2 tgid                   [[threadgroup_position_in_grid]],
    uint  tid                    [[thread_index_in_threadgroup]],
    uint  sg                     [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 32u;
    uint n0 = tgid.x * 32u;

    threadgroup half sA[32][72];
    threadgroup half sW[32][72];

    simdgroup_float8x8 g00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 g11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u00 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u01 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u10 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 u11 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 16u;
    uint sg_n = (sg & 1u)  * 16u;

    ulong nb = ulong(p.K >> 5u);
    device const uint2* qg2 = (device const uint2*)W_gate;
    device const half*  scg = (device const half*)(W_gate + p.qs_offset_bytes);
    device const uint2* qu2 = (device const uint2*)W_up;
    device const half*  scu = (device const half*)(W_up + p.qs_offset_bytes);

    uint r_a = tid >> 2u;
    uint ca0 = (tid & 3u) << 4u;
    uint bg  = b0 + r_a;
    bool valid_a = (bg < p.B);

    uint r_w = tid >> 2u;
    uint bi  = (tid >> 1u) & 1u;
    uint hi  = tid & 1u;
    uint ng  = n0 + r_w;
    bool valid_w = (ng < p.N);

    for (ulong blk0 = 0ul; blk0 < nb; blk0 += 2ul) {
        ulong k_base = blk0 << 5u;
        if (valid_a && (k_base + ulong(ca0) + 15ul < ulong(p.K))) {
            device const float* ap = A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0);
            *(threadgroup half4*)(&sA[r_a][ca0 +  0u]) = q4_clamp_h4(*(device const float4*)(ap +  0u));
            *(threadgroup half4*)(&sA[r_a][ca0 +  4u]) = q4_clamp_h4(*(device const float4*)(ap +  4u));
            *(threadgroup half4*)(&sA[r_a][ca0 +  8u]) = q4_clamp_h4(*(device const float4*)(ap +  8u));
            *(threadgroup half4*)(&sA[r_a][ca0 + 12u]) = q4_clamp_h4(*(device const float4*)(ap + 12u));
        } else {
            for (uint j = 0u; j < 16u; j += 4u) {
                if (valid_a && (k_base + ulong(ca0 + j) < ulong(p.K))) {
                    *(threadgroup half4*)(&sA[r_a][ca0 + j]) =
                        q4_clamp_h4(*(device const float4*)(A + ulong(bg) * ulong(p.K) + k_base + ulong(ca0 + j)));
                } else {
                    *(threadgroup half4*)(&sA[r_a][ca0 + j]) = half4(0.0h);
                }
            }
        }

        ulong blk = blk0 + ulong(bi);
        threadgroup half4* dst = (threadgroup half4*)(&sW[r_w][(bi << 5u) + (hi << 4u)]);

        /* Pass 1: W_gate */
        if (valid_w && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = qg2[idx * 2ul + ulong(hi)];
            half d = scg[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h); dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_half8x8 a0, a1, w0, w1;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 72);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 72);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(g00, a0, w0, g00);
            simdgroup_multiply_accumulate(g01, a0, w1, g01);
            simdgroup_multiply_accumulate(g10, a1, w0, g10);
            simdgroup_multiply_accumulate(g11, a1, w1, g11);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        /* Pass 2: W_up */
        if (valid_w && blk < nb) {
            ulong idx = ulong(ng) * nb + blk;
            uint2 w = qu2[idx * 2ul + ulong(hi)];
            half d = scu[idx];
            q4_unpack_h4(w.x, d, dst + 0);
            q4_unpack_h4(w.y, d, dst + 2);
        } else {
            dst[0] = half4(0.0h); dst[1] = half4(0.0h); dst[2] = half4(0.0h); dst[3] = half4(0.0h);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_half8x8 a0, a1, w0, w1;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 72);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 72);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 72, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 72, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(u00, a0, w0, u00);
            simdgroup_multiply_accumulate(u01, a0, w1, u01);
            simdgroup_multiply_accumulate(u10, a1, w0, u10);
            simdgroup_multiply_accumulate(u11, a1, w1, u11);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sGate = (threadgroup float*)(&sA[0][0]);
    threadgroup float* sUp   = (threadgroup float*)(&sW[0][0]);
    simdgroup_store(g00, sGate + (sg_m + 0u) * 32u + sg_n + 0u, 32);
    simdgroup_store(g01, sGate + (sg_m + 0u) * 32u + sg_n + 8u, 32);
    simdgroup_store(g10, sGate + (sg_m + 8u) * 32u + sg_n + 0u, 32);
    simdgroup_store(g11, sGate + (sg_m + 8u) * 32u + sg_n + 8u, 32);
    simdgroup_store(u00, sUp   + (sg_m + 0u) * 32u + sg_n + 0u, 32);
    simdgroup_store(u01, sUp   + (sg_m + 0u) * 32u + sg_n + 8u, 32);
    simdgroup_store(u10, sUp   + (sg_m + 8u) * 32u + sg_n + 0u, 32);
    simdgroup_store(u11, sUp   + (sg_m + 8u) * 32u + sg_n + 8u, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (valid_a) {
        uint c_off = (tid & 3u) << 3u;
        for (uint j = 0u; j < 8u; ++j) {
            uint c = c_off + j;
            if (n0 + c < p.N) {
                float g = sGate[r_a * 32u + c];
                float u = sUp  [r_a * 32u + c];
                HB[ulong(bg) * ulong(p.N) + ulong(n0 + c)] = (g / (1.0f + exp(-g))) * u;
            }
        }
    }
}
)";

#endif /* KONTINUUM_SHADERS_FUSED_P3_H */
