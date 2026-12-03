/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Metal Shading Language (MSL) Kernels — Part 4:
 *   1. Cross-Kernel 0-ULP FP16-Weight x FP32-Activation `simdgroup_float8x8`
 *      Tiled GEMM Family (`8x32`, `8x64`, `16x64`, `32x64`, `64x64`, `64x64_dirA`).
 *      Cooperative FP16->FP32 conversion once per threadgroup into `float sW`
 *      keeps full-rate Apple M2 Pro `simdgroup_float8x8` AMX pipelining (zero
 *      per-simdgroup register casts in the inner K loop), while `64x64_dirA`
 *      drops `sA` entirely (`9.2 KB` TG -> 3 TGs/core = 768 threads/core +
 *      zero-barrier direct `simdgroup_store` on interior 64x64 tiles).
 *      Preserves full IEEE-754 FP32 activations (zero FP16 activation truncation)
 *      and executes the identical K=0..K-1 step-8 `simdgroup_float8x8` MMA
 *      sequence across every tile -> bit-exact 0-ULP invariance from B=1..2048.
 *   2. Sparse Row-Gather LM-Head (`f16` and `q4`) for grammar / repair masks
 *      with compact allowed candidate sets (`1 <= count <= 2048`).
 */

#ifndef KONTINUUM_SHADERS_F16_GEMM_H
#define KONTINUUM_SHADERS_F16_GEMM_H

static NSString *const kKontinuumMslF16GemmPart = @R"(

inline void kont_f16_load_a4(threadgroup float* dst, device const float* A,
                             uint bg, uint B, uint k_base, uint c0, uint K) {
    if (bg < B && (k_base + c0 + 3u < K)) {
        *(threadgroup float4*)(dst) = *(device const float4*)(A + ulong(bg) * ulong(K) + ulong(k_base + c0));
    } else {
        for (uint j = 0u; j < 4u; ++j)
            dst[j] = (bg < B && (k_base + c0 + j < K)) ? A[ulong(bg) * ulong(K) + ulong(k_base + c0 + j)] : 0.0f;
    }
}

inline void kont_f16_load_w4(threadgroup float* dst, device const half* W,
                             uint ng, uint N, uint k_base, uint c0, uint K) {
    if (ng < N && (k_base + c0 + 3u < K)) {
        *(threadgroup float4*)(dst) = float4(*(device const half4*)(W + ulong(ng) * ulong(K) + ulong(k_base + c0)));
    } else {
        for (uint j = 0u; j < 4u; ++j)
            dst[j] = (ng < N && (k_base + c0 + j < K)) ? float(W[ulong(ng) * ulong(K) + ulong(k_base + c0 + j)]) : 0.0f;
    }
}

inline void kont_f16_mma_2x4(thread simdgroup_float8x8 (&c)[2][4],
                             simdgroup_float8x8 a0, simdgroup_float8x8 a1,
                             threadgroup const float (&sW)[64][36], uint sg_n, uint ks) {
    simdgroup_float8x8 w0, w1, w2, w3;
    simdgroup_load(w0, &sW[sg_n +  0u][ks], 36, ulong2(0, 0), true);
    simdgroup_load(w1, &sW[sg_n +  8u][ks], 36, ulong2(0, 0), true);
    simdgroup_load(w2, &sW[sg_n + 16u][ks], 36, ulong2(0, 0), true);
    simdgroup_load(w3, &sW[sg_n + 24u][ks], 36, ulong2(0, 0), true);
    simdgroup_multiply_accumulate(c[0][0], a0, w0, c[0][0]);
    simdgroup_multiply_accumulate(c[0][1], a0, w1, c[0][1]);
    simdgroup_multiply_accumulate(c[0][2], a0, w2, c[0][2]);
    simdgroup_multiply_accumulate(c[0][3], a0, w3, c[0][3]);
    simdgroup_multiply_accumulate(c[1][0], a1, w0, c[1][0]);
    simdgroup_multiply_accumulate(c[1][1], a1, w1, c[1][1]);
    simdgroup_multiply_accumulate(c[1][2], a1, w2, c[1][2]);
    simdgroup_multiply_accumulate(c[1][3], a1, w3, c[1][3]);
}

inline void kont_f16_store_2x4_dev(const thread simdgroup_float8x8 (&c)[2][4],
                                   device float* C, uint b0, uint n0, uint sg_m, uint sg_n, uint N) {
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi) {
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni) {
            simdgroup_store(c[mi][ni], C + ulong(b0 + sg_m + mi * 8u) * ulong(N) + ulong(n0 + sg_n + ni * 8u), ulong(N));
        }
    }
}

inline void kont_f16_store_2x4_tg(const thread simdgroup_float8x8 (&c)[2][4],
                                  threadgroup float* dst, uint row_base, uint col_base, uint stride) {
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi) {
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni) {
            simdgroup_store(c[mi][ni], dst + (row_base + mi * 8u) * stride + col_base + ni * 8u, stride);
        }
    }
}

inline float kont_f16_simd_sum_down(float acc) {
    acc = acc + simd_shuffle_down(acc, 16);
    acc = acc + simd_shuffle_down(acc, 8);
    acc = acc + simd_shuffle_down(acc, 4);
    acc = acc + simd_shuffle_down(acc, 2);
    acc = acc + simd_shuffle_down(acc, 1);
    return acc;
}

inline void kont_sparse_lm_head_finish_tg(bool found, float best_v, int best_i,
                                          threadgroup float (&s_val)[8], threadgroup int (&s_idx)[8],
                                          device int* out_tokens, uint b, uint tid, uint sg, uint lane) {
    if (lane == 0u) {
        s_val[sg] = found ? best_v : -FLT_MAX;
        s_idx[sg] = found ? best_i : 0x7fffffff;
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (tid == 0u) {
        float gv = -FLT_MAX;
        int   gi = 0x7fffffff;
        for (uint s = 0u; s < 8u; ++s) {
            if (s_idx[s] != 0x7fffffff &&
                (gi == 0x7fffffff || s_val[s] > gv || (s_val[s] == gv && s_idx[s] < gi))) {
                gv = s_val[s];
                gi = s_idx[s];
            }
        }
        out_tokens[b] = (gi == 0x7fffffff) ? 0 : gi;
    }
}

kernel void kont_msl_gemm_f16_0ulp_8x32(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  tid              [[thread_index_in_threadgroup]],
    uint  sg               [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u;
    uint n0 = tgid.x * 32u;

    /* K_TILE = 64 -> 10.9 KB TG (2 TGs/core), 128B full cache line per row of W, 2x fewer barriers */
    threadgroup float sA[8][68];
    threadgroup float sW[32][68];

    simdgroup_float8x8 acc = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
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
        if (valid_a) kont_f16_load_a4(&sA[r_a][ca0], A, bg, p.B, k_base, ca0, p.K);

        if (valid_w && (k_base + cw0 + 15u < p.K)) {
            device const half* wp = W + ulong(ng) * ulong(p.K) + ulong(k_base + cw0);
            *(threadgroup float4*)(&sW[r_w][cw0 +  0u]) = float4(*(device const half4*)(wp +  0u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  4u]) = float4(*(device const half4*)(wp +  4u));
            *(threadgroup float4*)(&sW[r_w][cw0 +  8u]) = float4(*(device const half4*)(wp +  8u));
            *(threadgroup float4*)(&sW[r_w][cw0 + 12u]) = float4(*(device const half4*)(wp + 12u));
        } else {
            for (uint j = 0u; j < 16u; ++j)
                sW[r_w][cw0 + j] = (valid_w && (k_base + cw0 + j < p.K))
                    ? float(W[ulong(ng) * ulong(p.K) + ulong(k_base + cw0 + j)]) : 0.0f;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);

        #pragma unroll
        for (uint ks = 0u; ks < 64u; ks += 8u) {
            simdgroup_float8x8 a_m, w_m;
            simdgroup_load(a_m, &sA[0][ks], 68);
            simdgroup_load(w_m, &sW[sg_n][ks], 68, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(acc, a_m, w_m, acc);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(acc, sOut + sg_n, 32);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    if (valid_a) {
        uint co = (tid & 15u) << 1u;
        if (n0 + co      < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + co)]      = sOut[r_a * 32u + co];
        if (n0 + co + 1u < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + co + 1u)] = sOut[r_a * 32u + co + 1u];
    }
}

kernel void kont_msl_gemm_f16_0ulp_8x64(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  tid              [[thread_index_in_threadgroup]],
    uint  sg               [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 8u, n0 = tgid.x * 64u;
    threadgroup float sA[8][36];
    threadgroup float sW[64][36];
    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_n = sg * 16u, r0 = tid >> 3u, c0_idx = (tid & 7u) << 2u;
    bool load_a = (r0 < 8u);
    uint bg = b0 + r0;
    bool valid_a = (load_a && bg < p.B);
    if (load_a && !valid_a) { *(threadgroup float4*)(&sA[r0][c0_idx]) = float4(0.0f); }

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        if (valid_a) kont_f16_load_a4(&sA[r0][c0_idx], A, bg, p.B, k_base, c0_idx, p.K);
        #pragma unroll
        for (uint rr = 0u; rr < 64u; rr += 16u)
            kont_f16_load_w4(&sW[r0 + rr][c0_idx], W, n0 + r0 + rr, p.N, k_base, c0_idx, p.K);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1;
            simdgroup_load(a_m, &sA[0][ks], 36);
            simdgroup_load(w0, &sW[sg_n + 0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n + 8u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c0, sOut + sg_n + 0u, 64);
    simdgroup_store(c1, sOut + sg_n + 8u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (valid_a) {
        for (uint j = 0u; j < 4u; ++j) {
            if (n0 + c0_idx + j       < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + c0_idx + j)]       = sOut[r0 * 64u + c0_idx + j];
            if (n0 + c0_idx + 32u + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + c0_idx + 32u + j)] = sOut[r0 * 64u + c0_idx + 32u + j];
        }
    }
}

kernel void kont_msl_gemm_f16_0ulp_16x64(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  tid              [[thread_index_in_threadgroup]],
    uint  sg               [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 16u, n0 = tgid.x * 64u;
    threadgroup float sA[16][36];
    threadgroup float sW[64][36];
    simdgroup_float8x8 c0 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c1 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c2 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    simdgroup_float8x8 c3 = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 8u, sg_n = (sg & 1u) * 32u;
    uint r0 = tid >> 3u, c0_idx = (tid & 7u) << 2u, bg = b0 + r0;
    bool valid_a = (bg < p.B);
    if (!valid_a) { *(threadgroup float4*)(&sA[r0][c0_idx]) = float4(0.0f); }

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        if (valid_a) kont_f16_load_a4(&sA[r0][c0_idx], A, bg, p.B, k_base, c0_idx, p.K);
        #pragma unroll
        for (uint rr = 0u; rr < 64u; rr += 16u)
            kont_f16_load_w4(&sW[r0 + rr][c0_idx], W, n0 + r0 + rr, p.N, k_base, c0_idx, p.K);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a_m, w0, w1, w2, w3;
            simdgroup_load(a_m, &sA[sg_m][ks], 36);
            simdgroup_load(w0, &sW[sg_n +  0u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w1, &sW[sg_n +  8u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w2, &sW[sg_n + 16u][ks], 36, ulong2(0, 0), true);
            simdgroup_load(w3, &sW[sg_n + 24u][ks], 36, ulong2(0, 0), true);
            simdgroup_multiply_accumulate(c0, a_m, w0, c0);
            simdgroup_multiply_accumulate(c1, a_m, w1, c1);
            simdgroup_multiply_accumulate(c2, a_m, w2, c2);
            simdgroup_multiply_accumulate(c3, a_m, w3, c3);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    threadgroup float* sOut = &sW[0][0];
    simdgroup_store(c0, sOut + sg_m * 64u + sg_n +  0u, 64);
    simdgroup_store(c1, sOut + sg_m * 64u + sg_n +  8u, 64);
    simdgroup_store(c2, sOut + sg_m * 64u + sg_n + 16u, 64);
    simdgroup_store(c3, sOut + sg_m * 64u + sg_n + 24u, 64);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    if (valid_a) {
        for (uint j = 0u; j < 4u; ++j) {
            if (n0 + c0_idx + j       < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + c0_idx + j)]       = sOut[r0 * 64u + c0_idx + j];
            if (n0 + c0_idx + 32u + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + c0_idx + 32u + j)] = sOut[r0 * 64u + c0_idx + 32u + j];
        }
    }
}

kernel void kont_msl_gemm_f16_0ulp_32x64(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  tid              [[thread_index_in_threadgroup]],
    uint  sg               [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 32u, n0 = tgid.x * 64u;
    threadgroup float sA[32][36];
    threadgroup float sW[64][36];
    simdgroup_float8x8 c[2][4];
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi)
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni) c[mi][ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 16u, sg_n = (sg & 1u) * 32u;
    uint r0 = tid >> 3u, c0_idx = (tid & 7u) << 2u;

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        #pragma unroll
        for (uint rr = 0u; rr < 32u; rr += 16u)
            kont_f16_load_a4(&sA[r0 + rr][c0_idx], A, b0 + r0 + rr, p.B, k_base, c0_idx, p.K);
        #pragma unroll
        for (uint rr = 0u; rr < 64u; rr += 16u)
            kont_f16_load_w4(&sW[r0 + rr][c0_idx], W, n0 + r0 + rr, p.N, k_base, c0_idx, p.K);
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a0, a1;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 36);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 36);
            kont_f16_mma_2x4(c, a0, a1, sW, sg_n, ks);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (b0 + 32u <= p.B && n0 + 64u <= p.N) {
        kont_f16_store_2x4_dev(c, C, b0, n0, sg_m, sg_n, p.N);
        return;
    }
    threadgroup float* sOut = &sW[0][0];
    kont_f16_store_2x4_tg(c, sOut, sg_m, sg_n, 64u);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    #pragma unroll
    for (uint rr = 0u; rr < 32u; rr += 16u) {
        uint ra = r0 + rr, bg = b0 + ra;
        if (bg < p.B) {
            for (uint j = 0u; j < 4u; ++j) {
                if (n0 + c0_idx + j       < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + c0_idx + j)]       = sOut[ra * 64u + c0_idx + j];
                if (n0 + c0_idx + 32u + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + c0_idx + 32u + j)] = sOut[ra * 64u + c0_idx + 32u + j];
            }
        }
    }
}

/* Interior-tile 64x64 fast path: ONLY 9.2 KB TG (`sW` only -> 3 TGs/core = 768 thr/core!),
 * direct L1 `simdgroup_load` of `A`, and zero-barrier direct `simdgroup_store` to `C`. */
kernel void kont_msl_gemm_f16_0ulp_64x64_dirA(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  tid              [[thread_index_in_threadgroup]],
    uint  sg               [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u, n0 = tgid.x * 64u;
    threadgroup float sW[64][36];
    simdgroup_float8x8 c[2][4];
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi)
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni) c[mi][ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 16u, sg_n = (sg & 1u) * 32u;
    uint r0 = tid >> 3u, c0_idx = (tid & 7u) << 2u;

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        #pragma unroll
        for (uint rr = 0u; rr < 64u; rr += 32u) {
            uint rw = r0 + rr;
            *(threadgroup float4*)(&sW[rw][c0_idx]) =
                float4(*(device const half4*)(W + ulong(n0 + rw) * ulong(p.K) + ulong(k_base + c0_idx)));
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a0, a1;
            simdgroup_load(a0, A + ulong(b0 + sg_m + 0u) * ulong(p.K) + ulong(k_base + ks), ulong(p.K));
            simdgroup_load(a1, A + ulong(b0 + sg_m + 8u) * ulong(p.K) + ulong(k_base + ks), ulong(p.K));
            kont_f16_mma_2x4(c, a0, a1, sW, sg_n, ks);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }
    kont_f16_store_2x4_dev(c, C, b0, n0, sg_m, sg_n, p.N);
}

/* General bounds-safe 64x64 fallback for arbitrary (B, N, K) edge tiles. */
kernel void kont_msl_gemm_f16_0ulp_64x64(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  tid              [[thread_index_in_threadgroup]],
    uint  sg               [[simdgroup_index_in_threadgroup]])
{
    uint b0 = tgid.y * 64u, n0 = tgid.x * 64u;
    threadgroup float sA[64][36];
    threadgroup float sW[64][36];
    simdgroup_float8x8 c[2][4];
    #pragma unroll
    for (uint mi = 0u; mi < 2u; ++mi)
        #pragma unroll
        for (uint ni = 0u; ni < 4u; ++ni) c[mi][ni] = make_filled_simdgroup_matrix<float, 8, 8>(0.0f);
    uint sg_m = (sg >> 1u) * 16u, sg_n = (sg & 1u) * 32u;
    uint r0 = tid >> 3u, c0_idx = (tid & 7u) << 2u;

    for (uint k_base = 0u; k_base < p.K; k_base += 32u) {
        #pragma unroll
        for (uint rr = 0u; rr < 64u; rr += 32u) {
            uint ra = r0 + rr;
            kont_f16_load_a4(&sA[ra][c0_idx], A, b0 + ra, p.B, k_base, c0_idx, p.K);
            kont_f16_load_w4(&sW[ra][c0_idx], W, n0 + ra, p.N, k_base, c0_idx, p.K);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
        #pragma unroll
        for (uint ks = 0u; ks < 32u; ks += 8u) {
            simdgroup_float8x8 a0, a1;
            simdgroup_load(a0, &sA[sg_m + 0u][ks], 36);
            simdgroup_load(a1, &sA[sg_m + 8u][ks], 36);
            kont_f16_mma_2x4(c, a0, a1, sW, sg_n, ks);
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    if (b0 + 64u <= p.B && n0 + 64u <= p.N) {
        kont_f16_store_2x4_dev(c, C, b0, n0, sg_m, sg_n, p.N);
        return;
    }

    threadgroup float* outL = &sA[0][0];
    threadgroup float* outR = &sW[0][0];
    kont_f16_store_2x4_tg(c, (sg_n == 0u) ? outL : outR, sg_m, 0u, 32u);
    threadgroup_barrier(mem_flags::mem_threadgroup);

    #pragma unroll
    for (uint rr = 0u; rr < 64u; rr += 32u) {
        uint ra = r0 + rr, bg = b0 + ra;
        if (bg < p.B) {
            if (n0 + c0_idx + 3u < p.N) {
                *(device float4*)(C + ulong(bg) * ulong(p.N) + ulong(n0 + c0_idx)) = *(threadgroup float4*)(outL + ra * 32u + c0_idx);
            } else {
                for (uint j = 0u; j < 4u; ++j)
                    if (n0 + c0_idx + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + c0_idx + j)] = outL[ra * 32u + c0_idx + j];
            }
            if (n0 + 32u + c0_idx + 3u < p.N) {
                *(device float4*)(C + ulong(bg) * ulong(p.N) + ulong(n0 + 32u + c0_idx)) = *(threadgroup float4*)(outR + ra * 32u + c0_idx);
            } else {
                for (uint j = 0u; j < 4u; ++j)
                    if (n0 + 32u + c0_idx + j < p.N) C[ulong(bg) * ulong(p.N) + ulong(n0 + 32u + c0_idx + j)] = outR[ra * 32u + c0_idx + j];
            }
        }
    }
}

struct SparseLmHeadParams {
    ulong qs_offset_bytes;
    uint  B;
    uint  K;
    uint  max_cands;
    uint  _pad;
};

/* Sparse Row-Gather FP16 LM-Head + Argmax (Lean Theorem 10). */
kernel void kont_msl_lm_head_sparse_f16(
    device const float* A             [[buffer(0)]],
    device const half*  W             [[buffer(1)]],
    device const uint*  sparse_ids    [[buffer(2)]],
    device const uint*  sparse_counts [[buffer(3)]],
    device int*         out_tokens    [[buffer(4)]],
    constant SparseLmHeadParams& p    [[buffer(5)]],
    uint b                            [[threadgroup_position_in_grid]],
    uint tid                          [[thread_index_in_threadgroup]],
    uint sg                           [[simdgroup_index_in_threadgroup]],
    uint lane                         [[thread_index_in_simdgroup]])
{
    if (b >= p.B) return;
    uint count = sparse_counts[b];
    device const float* a_row = A + ulong(b) * ulong(p.K);
    device const uint*  ids   = sparse_ids + ulong(b) * ulong(p.max_cands);
    float best_v = -FLT_MAX;
    int   best_i = 0x7fffffff;
    bool  found  = false;
    uint k4 = p.K >> 2u;
    device const float4* a4 = (device const float4*)a_row;

    for (uint ci = sg; ci < count; ci += 8u) {
        uint tok_id = ids[ci];
        device const half4* w4 = (device const half4*)(W + ulong(tok_id) * ulong(p.K));
        float4 acc4 = float4(0.0f);
        for (uint i = lane; i < k4; i += 32u) acc4 = fma(a4[i], float4(w4[i]), acc4);
        float acc = kont_f16_simd_sum_down((acc4.x + acc4.y) + (acc4.z + acc4.w));
        if (lane == 0u && (!found || acc > best_v || (acc == best_v && int(tok_id) < best_i))) {
            best_v = acc; best_i = int(tok_id); found = true;
        }
    }
    threadgroup float s_val[8];
    threadgroup int   s_idx[8];
    kont_sparse_lm_head_finish_tg(found, best_v, best_i, s_val, s_idx, out_tokens, b, tid, sg, lane);
}

/* Sparse Row-Gather Q4_0 LM-Head + Argmax (Lean Theorem 10). */
kernel void kont_msl_lm_head_sparse_q4(
    device const float* A             [[buffer(0)]],
    device const uchar* W_q4          [[buffer(1)]],
    device const uint*  sparse_ids    [[buffer(2)]],
    device const uint*  sparse_counts [[buffer(3)]],
    device int*         out_tokens    [[buffer(4)]],
    constant SparseLmHeadParams& p    [[buffer(5)]],
    uint b                            [[threadgroup_position_in_grid]],
    uint tid                          [[thread_index_in_threadgroup]],
    uint sg                           [[simdgroup_index_in_threadgroup]],
    uint lane                         [[thread_index_in_simdgroup]])
{
    if (b >= p.B) return;
    uint count = sparse_counts[b];
    ulong nb = ulong(p.K >> 5u);
    device const float* a_row = A + ulong(b) * ulong(p.K);
    device const uint*  ids   = sparse_ids + ulong(b) * ulong(p.max_cands);
    device const uint4* qw    = (device const uint4*)W_q4;
    device const half*  sc    = (device const half*)(W_q4 + p.qs_offset_bytes);
    float best_v = -FLT_MAX;
    int   best_i = 0x7fffffff;
    bool  found  = false;

    for (uint ci = sg; ci < count; ci += 8u) {
        uint tok_id = ids[ci];
        float acc = 0.0f;
        for (ulong blk = ulong(lane); blk < nb; blk += 32ul) {
            ulong idx = ulong(tok_id) * nb + blk;
            uint4 w = qw[idx];
            float d = float(sc[idx]);
            device const float* ap = a_row + (blk << 5u);
            float blk_sum = 0.0f;
            uint words[4] = {w.x, w.y, w.z, w.w};
            #pragma unroll
            for (uint wi = 0u; wi < 4u; ++wi) {
                uint wd = words[wi];
                #pragma unroll
                for (uint ni = 0u; ni < 8u; ++ni)
                    blk_sum = blk_sum + ap[wi * 8u + ni] * (float(int((wd >> (ni * 4u)) & 0xFu) - 8) * d);
            }
            acc = acc + blk_sum;
        }
        acc = kont_f16_simd_sum_down(acc);
        if (lane == 0u && (!found || acc > best_v || (acc == best_v && int(tok_id) < best_i))) {
            best_v = acc; best_i = int(tok_id); found = true;
        }
    }
    threadgroup float s_val[8];
    threadgroup int   s_idx[8];
    kont_sparse_lm_head_finish_tg(found, best_v, best_i, s_val, s_idx, out_tokens, b, tid, sg, lane);
}

/* Vectorized 32-Lane 0-ULP FP16 LM-Head (Lean Theorem 14). */
kernel void kont_msl_lm_head_f16_vec4_0ulp(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  sg               [[simdgroup_index_in_threadgroup]],
    uint  lane             [[thread_index_in_simdgroup]])
{
    uint b = tgid.y, n = tgid.x * 4u + sg;
    if (b >= p.B || n >= p.N) return;
    device const float4* a4 = (device const float4*)(A + ulong(b) * ulong(p.K));
    device const half4*  w4 = (device const half4*)(W + ulong(n) * ulong(p.K));
    uint k4 = p.K >> 2u;
    float4 acc4 = float4(0.0f);
    for (uint i = lane; i < k4; i += 32u) acc4 = fma(a4[i], float4(w4[i]), acc4);
    float acc = kont_f16_simd_sum_down((acc4.x + acc4.y) + (acc4.z + acc4.w));
    if (lane == 0u) C[ulong(b) * ulong(p.N) + ulong(n)] = acc;
}

kernel void kont_msl_lm_head_f16_vec4_b4_0ulp(
    device const float* A  [[buffer(0)]],
    device const half*  W  [[buffer(1)]],
    device float*       C  [[buffer(2)]],
    constant GemmParams& p [[buffer(3)]],
    uint2 tgid             [[threadgroup_position_in_grid]],
    uint  sg               [[simdgroup_index_in_threadgroup]],
    uint  lane             [[thread_index_in_simdgroup]])
{
    uint b0 = tgid.y * 4u, n = tgid.x * 4u + sg;
    if (b0 >= p.B || n >= p.N) return;
    uint k4 = p.K >> 2u;
    device const half4* w4 = (device const half4*)(W + ulong(n) * ulong(p.K));
    bool v1 = (b0 + 1u < p.B), v2 = (b0 + 2u < p.B), v3 = (b0 + 3u < p.B);
    device const float4* a0 = (device const float4*)(A + ulong(b0 + 0u) * ulong(p.K));
    device const float4* a1 = v1 ? (device const float4*)(A + ulong(b0 + 1u) * ulong(p.K)) : a0;
    device const float4* a2 = v2 ? (device const float4*)(A + ulong(b0 + 2u) * ulong(p.K)) : a0;
    device const float4* a3 = v3 ? (device const float4*)(A + ulong(b0 + 3u) * ulong(p.K)) : a0;
    float4 c0 = float4(0.0f), c1 = float4(0.0f), c2 = float4(0.0f), c3 = float4(0.0f);
    for (uint i = lane; i < k4; i += 32u) {
        float4 wf = float4(w4[i]);
        c0 = fma(a0[i], wf, c0);
        if (v1) c1 = fma(a1[i], wf, c1);
        if (v2) c2 = fma(a2[i], wf, c2);
        if (v3) c3 = fma(a3[i], wf, c3);
    }
    float s0 = kont_f16_simd_sum_down((c0.x + c0.y) + (c0.z + c0.w));
    if (lane == 0u) C[ulong(b0 + 0u) * ulong(p.N) + ulong(n)] = s0;
    if (v1) { float s1 = kont_f16_simd_sum_down((c1.x + c1.y) + (c1.z + c1.w)); if (lane == 0u) C[ulong(b0 + 1u) * ulong(p.N) + ulong(n)] = s1; }
    if (v2) { float s2 = kont_f16_simd_sum_down((c2.x + c2.y) + (c2.z + c2.w)); if (lane == 0u) C[ulong(b0 + 2u) * ulong(p.N) + ulong(n)] = s2; }
    if (v3) { float s3 = kont_f16_simd_sum_down((c3.x + c3.y) + (c3.z + c3.w)); if (lane == 0u) C[ulong(b0 + 3u) * ulong(p.N) + ulong(n)] = s3; }
}
)";

#endif /* KONTINUUM_SHADERS_F16_GEMM_H */
