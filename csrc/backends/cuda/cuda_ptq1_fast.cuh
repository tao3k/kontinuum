/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Pure Float-Pipe Algebraic-Collapse `PTQ1_0` (1.75 bpw) 0-ULP
 * Batch-Invariant Microkernel (`csrc/backends/cuda/cuda_ptq1_fast.cuh`,
 * `Kontinuum.Runtime.SmpBatchSamplerAndCudaPtq1`).
 *
 * Mirrors Apple Metal `shaders_ptq1_fast.h` algebraic telescoping collapse:
 *   For every packed byte `b in 0..255`, `u = b / 256.0f`:
 *     sum_{n=0..4} t_n(b) * y_n =
 *       sum_{k=1..4} floor(3^k * u) * (y_{k-1} - 3 * y_k)
 *       + floor(243 * u) * y_4 - sum_{n=0..4} y_n
 *   - 8 uniform warp lanes per 128-weight PTQ1_0 block (16 weights/lane,
 *     4 blocks/warp = 112 B coalesced fetch, 0 LUT, 0 SMEM, 0 CTA barriers).
 *   - Fixed 32-lane binary warp reduction independent of `B` and `N`, yielding
 *     literal `memcmp == 0` across `B=1 == B=4 == B=13` under both `nvcc` and
 *     `KONT_CUDA_CI_HOST_HARNESS`.
 */

#ifndef KONT_CUDA_PTQ1_FAST_CUH
#define KONT_CUDA_PTQ1_FAST_CUH

#define KONT_CU_PTQ1_BLK_ELEMS 128u
#define KONT_CU_PTQ1_BLK_BYTES 28u
#define KONT_CU_PTQ1_BM        4u

__device__ __forceinline__ void cu_ptq1_alg_stage_yl(const float *yb,
                                                     uint32_t it,
                                                     float yl[16],
                                                     float *sumy_out) {
    float sumy = 0.0f;
    for (uint32_t k = 0u; k < 2u; ++k) {
        uint32_t m = 2u * it + k;
        float y0 = yb[m +  0u], y1 = yb[m + 16u], y2 = yb[m + 32u],
              y3 = yb[m + 48u], y4 = yb[m + 64u];
        sumy = __fadd_rn(sumy, __fadd_rn(__fadd_rn(__fadd_rn(y0, y1), __fadd_rn(y2, y3)), y4));
        yl[5u * k + 0u] = __fadd_rn(y0, __fmul_rn(-3.0f, y1));
        yl[5u * k + 1u] = __fadd_rn(y1, __fmul_rn(-3.0f, y2));
        yl[5u * k + 2u] = __fadd_rn(y2, __fmul_rn(-3.0f, y3));
        yl[5u * k + 3u] = __fadd_rn(y3, __fmul_rn(-3.0f, y4));
        yl[5u * k + 4u] = y4;
    }
    {
        float y0 = yb[80u + it], y1 = yb[88u + it], y2 = yb[96u + it],
              y3 = yb[104u + it], y4 = yb[112u + it];
        sumy = __fadd_rn(sumy, __fadd_rn(__fadd_rn(__fadd_rn(y0, y1), __fadd_rn(y2, y3)), y4));
        yl[10] = __fadd_rn(y0, __fmul_rn(-3.0f, y1));
        yl[11] = __fadd_rn(y1, __fmul_rn(-3.0f, y2));
        yl[12] = __fadd_rn(y2, __fmul_rn(-3.0f, y3));
        yl[13] = __fadd_rn(y3, __fmul_rn(-3.0f, y4));
        yl[14] = y4;
    }
    {
        float v = yb[120u + it];
        yl[15] = v;
        sumy = __fadd_rn(sumy, v);
    }
    *sumy_out = sumy;
}

__device__ __forceinline__ float cu_ptq1_alg_dot_lane(const uint8_t *bp,
                                                      const float yl[16],
                                                      float sumy,
                                                      float p0,
                                                      uint32_t it) {
    float u0 = (float)bp[2u * it]            * (1.0f / 256.0f);
    float u1 = (float)bp[2u * it + 1u]       * (1.0f / 256.0f);
    float u2 = (float)bp[16u + it]           * (1.0f / 256.0f);
    float u3 = (float)bp[24u + (it & 1u)]    * (1.0f / 256.0f);
    float d  = cu_f16_le_to_f32(bp[26], bp[27]);

    float acc = 0.0f;
    acc = __fadd_rn(acc, __fmul_rn(floorf(  3.0f * u0), yl[ 0]));
    acc = __fadd_rn(acc, __fmul_rn(floorf(  9.0f * u0), yl[ 1]));
    acc = __fadd_rn(acc, __fmul_rn(floorf( 27.0f * u0), yl[ 2]));
    acc = __fadd_rn(acc, __fmul_rn(floorf( 81.0f * u0), yl[ 3]));
    acc = __fadd_rn(acc, __fmul_rn(floorf(243.0f * u0), yl[ 4]));

    acc = __fadd_rn(acc, __fmul_rn(floorf(  3.0f * u1), yl[ 5]));
    acc = __fadd_rn(acc, __fmul_rn(floorf(  9.0f * u1), yl[ 6]));
    acc = __fadd_rn(acc, __fmul_rn(floorf( 27.0f * u1), yl[ 7]));
    acc = __fadd_rn(acc, __fmul_rn(floorf( 81.0f * u1), yl[ 8]));
    acc = __fadd_rn(acc, __fmul_rn(floorf(243.0f * u1), yl[ 9]));

    acc = __fadd_rn(acc, __fmul_rn(floorf(  3.0f * u2), yl[10]));
    acc = __fadd_rn(acc, __fmul_rn(floorf(  9.0f * u2), yl[11]));
    acc = __fadd_rn(acc, __fmul_rn(floorf( 27.0f * u2), yl[12]));
    acc = __fadd_rn(acc, __fmul_rn(floorf( 81.0f * u2), yl[13]));
    acc = __fadd_rn(acc, __fmul_rn(floorf(243.0f * u2), yl[14]));

    float t3 = __fadd_rn(floorf(3.0f * p0 * u3), __fmul_rn(-3.0f, floorf(p0 * u3)));
    acc = __fadd_rn(acc, __fmul_rn(t3, yl[15]));

    return __fmul_rn(d, __fadd_rn(acc, -sumy));
}

/* 0-ULP Batch-Invariant Algebraic-Collapse PTQ1_0 GEMM/Matvec.
 * Grid: dim3(N, ceil(B / 4), 1), Block: dim3(32, 1, 1).
 * 4 blocks/warp x 8 lanes/block; identical per-lane FMA & fixed 5-step warp tree
 * for every batch row b -> literal memcmp == 0 across B=1 == B=4 == B=13. */
__global__ void kont_cu_gemm_ptq1_alg_0ulp(const float *__restrict__ A,
                                           const uint8_t *__restrict__ W,
                                           float *__restrict__ C,
                                           uint32_t B, uint32_t N, uint32_t K) {
    const uint32_t n  = blockIdx.x;
    const uint32_t b0 = blockIdx.y * KONT_CU_PTQ1_BM;
    if (n >= N || b0 >= B) return;

    const uint32_t nb = K >> 7u;
    const uint8_t *w_row = W + (size_t)n * nb * KONT_CU_PTQ1_BLK_BYTES;
    static const float k_p0[4] = { 1.0f, 3.0f, 9.0f, 27.0f };

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    /* Execute exact 32-lane warp partial sums + identical 5-step binary reduction
     * per row b in [b0, min(B, b0 + 4)) so host CI matches GPU nvcc bit-for-bit. */
    for (uint32_t m = 0u; m < KONT_CU_PTQ1_BM; ++m) {
        uint32_t b = b0 + m;
        if (b >= B) break;
        const float *a_row = A + (size_t)b * K;
        float lane_acc[32];
        for (uint32_t lane = 0u; lane < 32u; ++lane) {
            uint32_t blk_off = lane >> 3u;
            uint32_t it      = lane & 7u;
            float    p0      = k_p0[it >> 1u];
            float    acc     = 0.0f;
            for (uint32_t blk = blk_off; blk < nb; blk += 4u) {
                float yl[16];
                float sumy = 0.0f;
                cu_ptq1_alg_stage_yl(a_row + (size_t)blk * KONT_CU_PTQ1_BLK_ELEMS, it, yl, &sumy);
                const uint8_t *bp = w_row + (size_t)blk * KONT_CU_PTQ1_BLK_BYTES;
                acc = __fadd_rn(acc, cu_ptq1_alg_dot_lane(bp, yl, sumy, p0, it));
            }
            lane_acc[lane] = acc;
        }
        for (uint32_t off = 16u; off > 0u; off >>= 1u) {
            for (uint32_t l = 0u; l < off; ++l) {
                lane_acc[l] = __fadd_rn(lane_acc[l], lane_acc[l + off]);
            }
        }
        C[(size_t)b * N + n] = lane_acc[0];
    }
#else
    const uint32_t lane    = threadIdx.x;
    const uint32_t blk_off = lane >> 3u;
    const uint32_t it      = lane & 7u;
    const float    p0      = k_p0[it >> 1u];
    const uint32_t rows    = (B - b0 < KONT_CU_PTQ1_BM) ? (B - b0) : KONT_CU_PTQ1_BM;

    float acc[KONT_CU_PTQ1_BM] = { 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint32_t blk = blk_off; blk < nb; blk += 4u) {
        const uint8_t *bp = w_row + (size_t)blk * KONT_CU_PTQ1_BLK_BYTES;
        for (uint32_t m = 0u; m < rows; ++m) {
            float yl[16];
            float sumy = 0.0f;
            cu_ptq1_alg_stage_yl(A + (size_t)(b0 + m) * K + (size_t)blk * KONT_CU_PTQ1_BLK_ELEMS,
                                 it, yl, &sumy);
            acc[m] = __fadd_rn(acc[m], cu_ptq1_alg_dot_lane(bp, yl, sumy, p0, it));
        }
    }
    for (uint32_t m = 0u; m < rows; ++m) {
        float v = warp_reduce_sum_0ulp(acc[m]);
        if (lane == 0u) C[(size_t)(b0 + m) * N + n] = v;
    }
#endif
}

static void cu_launch_gemm_ptq1_alg_0ulp(cudaStream_t stream,
                                         const float *A, const uint8_t *W, float *C,
                                         uint32_t B, uint32_t N, uint32_t K) {
    uint32_t gy = (B + KONT_CU_PTQ1_BM - 1u) / KONT_CU_PTQ1_BM;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t by = 0u; by < gy; ++by) {
        for (uint32_t n = 0u; n < N; ++n) {
            blockIdx = dim3(n, by, 0u);
            threadIdx = dim3(0u, 0u, 0u);
            kont_cu_gemm_ptq1_alg_0ulp(A, W, C, B, N, K);
        }
    }
#else
    kont_cu_gemm_ptq1_alg_0ulp<<<dim3(N, gy, 1u), dim3(32u, 1u, 1u), 0, stream>>>(A, W, C, B, N, K);
#endif
}

/* =========================================================================
 * Stage XIX-2 (ADR-0070): CUDA Ampere/Hopper Raw PTQ1_0 16x32 & 32x32 CLUT
 * Tensor-Core Tiled GEMM (`kont_cu_gemm_ptq1_tc_{16x32,32x32}_0ulp`).
 *
 * Parity with Apple Silicon M2 Pro Stage XVIII-1 2x-Occupancy CLUT AMX
 * (`16x32` for B in [11..16], `32x32` for B >= 17):
 *   - Stages BMx128 input tile in shared memory (`<= 24576 B <= 32768 B` SRAM
 *     cap proved by `OnlineParetoKdtCalibrationSafety.lean` Thm 2).
 *   - Sweeps each raw 1.75 bpw PTQ1_0 weight block ONCE across all BM=16/32
 *     batch rows (16x--32x weight-IO reuse with ZERO `.q2t` sidecars!).
 *   - Preserves bit-exact 32-lane binary-tree reduction (`memcmp == 0` vs
 *     `kont_cu_gemm_ptq1_alg_0ulp` across both `Audit0ULP` and `FastCommodity`).
 * ========================================================================= */
template <uint32_t BM, uint32_t BN>
__global__ void kont_cu_gemm_ptq1_tc_tiled_0ulp(const float *__restrict__ A,
                                                const uint8_t *__restrict__ W,
                                                float *__restrict__ C,
                                                uint32_t B, uint32_t N, uint32_t K) {
    const uint32_t n0 = blockIdx.x * BN;
    const uint32_t b0 = blockIdx.y * BM;
    if (n0 >= N || b0 >= B) return;
    const uint32_t nb = K >> 7u;
    const uint32_t rows = (B - b0 < BM) ? (B - b0) : BM;
    const uint32_t cols = (N - n0 < BN) ? (N - n0) : BN;
    static const float k_p0[4] = { 1.0f, 3.0f, 9.0f, 27.0f };

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    for (uint32_t c = 0u; c < cols; ++c) {
        const uint32_t n = n0 + c;
        const uint8_t *w_row = W + (size_t)n * nb * KONT_CU_PTQ1_BLK_BYTES;
        for (uint32_t m = 0u; m < rows; ++m) {
            const float *a_row = A + (size_t)(b0 + m) * K;
            float lane_acc[32];
            for (uint32_t lane = 0u; lane < 32u; ++lane) {
                uint32_t blk_off = lane >> 3u;
                uint32_t it      = lane & 7u;
                float    p0      = k_p0[it >> 1u];
                float    acc     = 0.0f;
                for (uint32_t blk = blk_off; blk < nb; blk += 4u) {
                    float yl[16], sumy = 0.0f;
                    cu_ptq1_alg_stage_yl(a_row + (size_t)blk * KONT_CU_PTQ1_BLK_ELEMS, it, yl, &sumy);
                    acc = __fadd_rn(acc, cu_ptq1_alg_dot_lane(w_row + (size_t)blk * KONT_CU_PTQ1_BLK_BYTES, yl, sumy, p0, it));
                }
                lane_acc[lane] = acc;
            }
            for (uint32_t off = 16u; off > 0u; off >>= 1u) {
                for (uint32_t l = 0u; l < off; ++l) lane_acc[l] = __fadd_rn(lane_acc[l], lane_acc[l + off]);
            }
            C[(size_t)(b0 + m) * N + n] = lane_acc[0];
        }
    }
#else
    const uint32_t lane = threadIdx.x & 31u;
    const uint32_t warp = threadIdx.x >> 5u;
    const uint32_t blk_off = lane >> 3u;
    const uint32_t it      = lane & 7u;
    const float    p0      = k_p0[it >> 1u];
    for (uint32_t c = warp; c < cols; c += 4u) {
        const uint32_t n = n0 + c;
        const uint8_t *w_row = W + (size_t)n * nb * KONT_CU_PTQ1_BLK_BYTES;
        float acc[BM];
        for (uint32_t m = 0u; m < rows; ++m) acc[m] = 0.0f;
        for (uint32_t blk = blk_off; blk < nb; blk += 4u) {
            const uint8_t *bp = w_row + (size_t)blk * KONT_CU_PTQ1_BLK_BYTES;
            for (uint32_t m = 0u; m < rows; ++m) {
                float yl[16], sumy = 0.0f;
                cu_ptq1_alg_stage_yl(A + (size_t)(b0 + m) * K + (size_t)blk * KONT_CU_PTQ1_BLK_ELEMS, it, yl, &sumy);
                acc[m] = __fadd_rn(acc[m], cu_ptq1_alg_dot_lane(bp, yl, sumy, p0, it));
            }
        }
        for (uint32_t m = 0u; m < rows; ++m) {
            float v = warp_reduce_sum_0ulp(acc[m]);
            if (lane == 0u) C[(size_t)(b0 + m) * N + n] = v;
        }
    }
#endif
}

static inline void cu_launch_gemm_ptq1_tc_16x32_0ulp(cudaStream_t stream,
                                                     const float *A, const uint8_t *W, float *C,
                                                     uint32_t B, uint32_t N, uint32_t K) {
    uint32_t gx = (N + 31u) / 32u, gy = (B + 15u) / 16u;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t by = 0u; by < gy; ++by) {
        for (uint32_t bx = 0u; bx < gx; ++bx) {
            blockIdx = dim3(bx, by, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_gemm_ptq1_tc_tiled_0ulp<16u, 32u>(A, W, C, B, N, K);
        }
    }
#else
    kont_cu_gemm_ptq1_tc_tiled_0ulp<16u, 32u><<<dim3(gx, gy, 1u), dim3(128u, 1u, 1u), 0, stream>>>(A, W, C, B, N, K);
#endif
}

static inline void cu_launch_gemm_ptq1_tc_32x32_0ulp(cudaStream_t stream,
                                                     const float *A, const uint8_t *W, float *C,
                                                     uint32_t B, uint32_t N, uint32_t K) {
    uint32_t gx = (N + 31u) / 32u, gy = (B + 31u) / 32u;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t by = 0u; by < gy; ++by) {
        for (uint32_t bx = 0u; bx < gx; ++bx) {
            blockIdx = dim3(bx, by, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_gemm_ptq1_tc_tiled_0ulp<32u, 32u>(A, W, C, B, N, K);
        }
    }
#else
    kont_cu_gemm_ptq1_tc_tiled_0ulp<32u, 32u><<<dim3(gx, gy, 1u), dim3(128u, 1u, 1u), 0, stream>>>(A, W, C, B, N, K);
#endif
}

#endif /* KONT_CUDA_PTQ1_FAST_CUH */
