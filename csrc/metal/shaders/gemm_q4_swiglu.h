/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) — 0-ULP Q4_0 Fused Gate+Up+SwiGLU MMA Kernels.
 */

#ifndef KONTINUUM_METAL_SHADERS_GEMM_Q4_SWIGLU_H
#define KONTINUUM_METAL_SHADERS_GEMM_Q4_SWIGLU_H

static NSString *const kKontinuumMslQ4SwigluPart = @R"(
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
)";

#endif /* KONTINUUM_METAL_SHADERS_GEMM_Q4_SWIGLU_H */
