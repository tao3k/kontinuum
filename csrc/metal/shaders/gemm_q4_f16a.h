/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) — 0-ULP Direct-FP16A, Direct-FP16IO & Zero-TG Sequential-FMA Q4_0 Kernels.
 */

#ifndef KONTINUUM_METAL_SHADERS_GEMM_Q4_F16A_H
#define KONTINUUM_METAL_SHADERS_GEMM_Q4_F16A_H

static NSString *const kKontinuumMslQ4F16aPart = @R"(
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

#endif /* KONTINUUM_METAL_SHADERS_GEMM_Q4_F16A_H */
