/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Split-SoA 2-Bit Ternary (`Q2T`) Lossless Repack & 0-ULP
 * Batch-Invariant Microkernel (`csrc/backends/cuda/cuda_q2t_fast.cuh`,
 * `Kontinuum.Runtime.SmpTokenizerAndCudaQ2tGdn`).
 *
 * Mirrors Apple Metal `shaders_q2t.h` lossless bijective Split-SoA view of
 * 1.75 bpw `PTQ1_0`:
 *   - 34 B / 128 weights = 32 B naturally 16B-aligned `uint32_t` 2-bit codes
 *     (`q = t + 1 in {0, 1, 2}`, 8 words/block) at offset `0` + 2 B FP16 scale
 *     at byte offset `n_blks_total * 32` (`uint16_t` offset `n_blks_total * 16`).
 *   - Exact IEEE-754 `0x6400` FP16 magic unpack into FP32-exact `{-1, 0, +1}`:
 *       `f16_to_f32(0x6400u | q) - 1025.0f == (float)q - 1.0f`
 *     with zero LUT, zero branches, zero divisions/modulos.
 *   - Fixed 32-lane binary warp reduction independent of `B` and `N`, yielding
 *     literal `memcmp == 0` across `B=1 == B=4 == B=13` under both `nvcc` and
 *     `KONT_CUDA_CI_HOST_HARNESS`.
 */

#ifndef KONT_CUDA_Q2T_FAST_CUH
#define KONT_CUDA_Q2T_FAST_CUH

#define KONT_CU_Q2T_BLK_ELEMS      128u
#define KONT_CU_Q2T_WORDS_PER_BLK    8u
#define KONT_CU_Q2T_CODE_BYTES      32u
#define KONT_CU_Q2T_SCALE_BYTES      2u
#define KONT_CU_Q2T_BLK_BYTES       34u
#define KONT_CU_Q2T_BM               8u

/* Exact bijective mapping from canonical PTQ1_0 28-byte block (`kont_dequant_ptq1_0_row`)
 * to 2-bit code `q = t + 1 in {0, 1, 2}`: zero divisions, zero modulos. */
__device__ __forceinline__ uint32_t cu_q2t_ptq1_trit_q_at(const uint8_t *bp, uint32_t idx) {
    uint32_t b, n;
    if (idx < 80u) {
        n = idx >> 4u;
        b = (uint32_t)bp[idx & 15u];
    } else if (idx < 120u) {
        uint32_t r = idx - 80u;
        n = r >> 3u;
        b = (uint32_t)bp[16u + (r & 7u)];
    } else {
        uint32_t r = idx - 120u;
        n = r >> 1u;
        b = (uint32_t)bp[24u + (r & 1u)];
    }
    uint32_t pw = (n == 0u) ? 1u : ((n == 1u) ? 3u : ((n == 2u) ? 9u : ((n == 3u) ? 27u : 81u)));
    return (((b * pw) & 0xFFu) * 3u) >> 8u;
}

/* Exact IEEE-754 FP16 `0x6400` magic unpack for 2-bit ternary code `q in {0, 1, 2}`:
 *   0x6400 -> 1024.0h - 1025.0 = -1.0f
 *   0x6401 -> 1025.0h - 1025.0 =  0.0f
 *   0x6402 -> 1026.0h - 1025.0 = +1.0f */
__device__ __forceinline__ float cu_q2t_code_to_f32_magic(uint32_t q) {
    uint16_t hbits = (uint16_t)(0x6400u | (q & 3u));
    return __fadd_rn(cu_f16_le_to_f32((uint8_t)(hbits & 0xFFu), (uint8_t)(hbits >> 8u)), -1025.0f);
}

/* Canonical 16-weight FP32-exact inner dot over one packed uint32 Q2T word. */
__device__ __forceinline__ float cu_q2t_dot16_f32(uint32_t word, const float *x16) {
    float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
    for (uint32_t g = 0u; g < 4u; ++g) {
        uint32_t byte_q = (word >> (g * 8u)) & 0xFFu;
        const float *xg = x16 + g * 4u;
        s0 = __fadd_rn(s0, __fmul_rn(cu_q2t_code_to_f32_magic(byte_q & 3u),         xg[0]));
        s1 = __fadd_rn(s1, __fmul_rn(cu_q2t_code_to_f32_magic((byte_q >> 2u) & 3u), xg[1]));
        s2 = __fadd_rn(s2, __fmul_rn(cu_q2t_code_to_f32_magic((byte_q >> 4u) & 3u), xg[2]));
        s3 = __fadd_rn(s3, __fmul_rn(cu_q2t_code_to_f32_magic((byte_q >> 6u) & 3u), xg[3]));
    }
    return __fadd_rn(__fadd_rn(s0, s1), __fadd_rn(s2, s3));
}

/* Kernel 1: Lossless GPU PTQ1_0 (28 B/blk) -> Split-SoA Q2T (34 B/blk) repack.
 * 8 threads per 128-weight block (1 thread per uint32 word = 16 weights).
 * Grid: dim3(ceil((chunk_blks * 8) / 256), 1, 1), Block: dim3(256, 1, 1). */
__global__ void kont_cu_ptq1_to_q2t_repack(const uint8_t *__restrict__ ptq_in,
                                           uint32_t *__restrict__ q2t_out,
                                           uint32_t n_blks_total,
                                           uint32_t blk_offset,
                                           uint32_t chunk_blks) {
    uint32_t gid       = blockIdx.x * blockDim.x + threadIdx.x;
    uint32_t local_blk = gid >> 3u;
    uint32_t w_in_blk  = gid & 7u;
    if (local_blk >= chunk_blks) return;
    uint32_t global_blk = blk_offset + local_blk;
    if (global_blk >= n_blks_total) return;

    const uint8_t *bp = ptq_in + (size_t)local_blk * KONT_CU_PTQ1_BLK_BYTES;
    if (w_in_blk == 0u) {
        uint8_t *scales = (uint8_t *)(q2t_out + (size_t)n_blks_total * KONT_CU_Q2T_WORDS_PER_BLK);
        scales[(size_t)global_blk * 2u + 0u] = bp[26];
        scales[(size_t)global_blk * 2u + 1u] = bp[27];
    }
    uint32_t base = w_in_blk * 16u;
    uint32_t acc = 0u;
    for (uint32_t j = 0u; j < 16u; ++j) {
        acc |= (cu_q2t_ptq1_trit_q_at(bp, base + j) << (j * 2u));
    }
    q2t_out[(size_t)global_blk * KONT_CU_Q2T_WORDS_PER_BLK + w_in_blk] = acc;
}

/* Kernel 2: 0-ULP Batch-Invariant Split-SoA Q2T GEMV/GEMM (BM=8, hoisted unpack + float4 loads).
 * Grid: dim3(N, ceil(B / 8), 1), Block: dim3(32, 1, 1).
 * Hoists 16-weight 0x6400 unpack once per BM=8 tile (8x less unpack ALU, 2x fewer weight reads)
 * with identical ascending `wi` FP32 order + fixed 5-step binary warp tree -> literal `memcmp == 0`. */
__global__ void kont_cu_gemm_q2t_0ulp(const float *__restrict__ A,
                                      const uint32_t *__restrict__ W_q2t,
                                      float *__restrict__ C,
                                      uint32_t B, uint32_t N, uint32_t K) {
    const uint32_t n  = blockIdx.x;
    const uint32_t b0 = blockIdx.y * KONT_CU_Q2T_BM;
    if (n >= N || b0 >= B) return;

    const uint32_t nb       = K >> 7u;
    const uint32_t n_words  = nb * KONT_CU_Q2T_WORDS_PER_BLK;
    const size_t   tot_blks = (size_t)N * nb;
    const uint32_t *w_row   = W_q2t + (size_t)n * n_words;
    const uint8_t  *sc_row  = (const uint8_t *)(W_q2t + tot_blks * KONT_CU_Q2T_WORDS_PER_BLK)
                              + (size_t)n * nb * KONT_CU_Q2T_SCALE_BYTES;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    for (uint32_t m = 0u; m < KONT_CU_Q2T_BM; ++m) {
        uint32_t b = b0 + m;
        if (b >= B) break;
        const float *a_row = A + (size_t)b * K;
        float lane_acc[32];
        for (uint32_t lane = 0u; lane < 32u; ++lane) {
            float acc = 0.0f;
            for (uint32_t wi = lane; wi < n_words; wi += 32u) {
                uint32_t blk = wi >> 3u;
                float d = cu_f16_le_to_f32(sc_row[(size_t)blk * 2u], sc_row[(size_t)blk * 2u + 1u]);
                float dot16 = cu_q2t_dot16_f32(w_row[wi], a_row + (size_t)wi * 16u);
                acc = __fadd_rn(acc, __fmul_rn(d, dot16));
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
    const uint32_t lane = threadIdx.x;
    const uint32_t rows = (B - b0 < KONT_CU_Q2T_BM) ? (B - b0) : KONT_CU_Q2T_BM;
    float acc[KONT_CU_Q2T_BM] = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f };
    for (uint32_t wi = lane; wi < n_words; wi += 32u) {
        uint32_t blk = wi >> 3u;
        uint32_t w   = w_row[wi];
        float    d   = cu_f16_le_to_f32(sc_row[(size_t)blk * 2u], sc_row[(size_t)blk * 2u + 1u]);
        float wv[16];
        #pragma unroll
        for (uint32_t g = 0u; g < 4u; ++g) {
            uint32_t bq = (w >> (g * 8u)) & 0xFFu;
            wv[g * 4u + 0u] = cu_q2t_code_to_f32_magic(bq & 3u);
            wv[g * 4u + 1u] = cu_q2t_code_to_f32_magic((bq >> 2u) & 3u);
            wv[g * 4u + 2u] = cu_q2t_code_to_f32_magic((bq >> 4u) & 3u);
            wv[g * 4u + 3u] = cu_q2t_code_to_f32_magic((bq >> 6u) & 3u);
        }
        #pragma unroll
        for (uint32_t m = 0u; m < KONT_CU_Q2T_BM; ++m) {
            if (m < rows) {
                const float4 *x4 = (const float4 *)(A + (size_t)(b0 + m) * K + (size_t)wi * 16u);
                float s0 = 0.0f, s1 = 0.0f, s2 = 0.0f, s3 = 0.0f;
                #pragma unroll
                for (uint32_t g = 0u; g < 4u; ++g) {
                    float4 xv = x4[g];
                    s0 = __fadd_rn(s0, __fmul_rn(wv[g * 4u + 0u], xv.x));
                    s1 = __fadd_rn(s1, __fmul_rn(wv[g * 4u + 1u], xv.y));
                    s2 = __fadd_rn(s2, __fmul_rn(wv[g * 4u + 2u], xv.z));
                    s3 = __fadd_rn(s3, __fmul_rn(wv[g * 4u + 3u], xv.w));
                }
                float dot16 = __fadd_rn(__fadd_rn(s0, s1), __fadd_rn(s2, s3));
                acc[m] = __fadd_rn(acc[m], __fmul_rn(d, dot16));
            }
        }
    }
    #pragma unroll
    for (uint32_t m = 0u; m < KONT_CU_Q2T_BM; ++m) {
        if (m < rows) {
            float v = warp_reduce_sum_0ulp(acc[m]);
            if (lane == 0u) C[(size_t)(b0 + m) * N + n] = v;
        }
    }
#endif
}

static inline void cu_launch_ptq1_to_q2t_repack(cudaStream_t stream,
                                                const uint8_t *ptq_in, uint32_t *q2t_out,
                                                uint32_t n_blks_total, uint32_t blk_offset,
                                                uint32_t chunk_blks) {
    uint32_t total_threads = chunk_blks * KONT_CU_Q2T_WORDS_PER_BLK;
    uint32_t gx = (total_threads + 255u) / 256u;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    blockDim = dim3(256u, 1u, 1u);
    for (uint32_t bx = 0u; bx < gx; ++bx) {
        for (uint32_t tx = 0u; tx < 256u; ++tx) {
            blockIdx = dim3(bx, 0u, 0u);
            threadIdx = dim3(tx, 0u, 0u);
            kont_cu_ptq1_to_q2t_repack(ptq_in, q2t_out, n_blks_total, blk_offset, chunk_blks);
        }
    }
#else
    kont_cu_ptq1_to_q2t_repack<<<dim3(gx, 1u, 1u), dim3(256u, 1u, 1u), 0, stream>>>(
        ptq_in, q2t_out, n_blks_total, blk_offset, chunk_blks);
#endif
}

static inline void cu_launch_gemm_q2t_0ulp(cudaStream_t stream,
                                           const float *A, const uint32_t *W_q2t, float *C,
                                           uint32_t B, uint32_t N, uint32_t K) {
    uint32_t gy = (B + KONT_CU_Q2T_BM - 1u) / KONT_CU_Q2T_BM;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t by = 0u; by < gy; ++by) {
        for (uint32_t n = 0u; n < N; ++n) {
            blockIdx = dim3(n, by, 0u);
            threadIdx = dim3(0u, 0u, 0u);
            kont_cu_gemm_q2t_0ulp(A, W_q2t, C, B, N, K);
        }
    }
#else
    kont_cu_gemm_q2t_0ulp<<<dim3(N, gy, 1u), dim3(32u, 1u, 1u), 0, stream>>>(A, W_q2t, C, B, N, K);
#endif
}

/* POO Kernel Dispatch Table (KDT) selectors for NVIDIA CUDA hot paths:
 * mirrors Metal's `kont_kernel_dispatch_active_select` 1:1 while preserving
 * fail-closed `Audit0ULP` custody and backward-compatible defaults when no KDT is active. */
static inline uint16_t cu_kdt_dtype_code(uint32_t dt) {
    if (dt == (uint32_t)KONT_DTYPE_PTQ1_0)   return (uint16_t)KONT_KDTYPE_PTQ1;
    if (dt == (uint32_t)KONT_DTYPE_Q4_0)     return (uint16_t)KONT_KDTYPE_Q4_0;
    if (dt == (uint32_t)KONT_DTYPE_FP8_E4M3) return (uint16_t)KONT_KDTYPE_FP8;
    if (dt == (uint32_t)KONT_DTYPE_MXFP4)    return (uint16_t)KONT_KDTYPE_MXFP4;
    return (uint16_t)KONT_KDTYPE_ANY;
}

static inline uint32_t cu_kdt_select_linear(uint32_t dt, uint32_t B, uint32_t N,
                                            int32_t deterministic_gemm,
                                            uint32_t fallback_slot) {
    const uint8_t reg  = deterministic_gemm ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST;
    const uint8_t req0 = deterministic_gemm ? 1u : 0u;
    return kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_LINEAR, cu_kdt_dtype_code(dt), reg, B, N, req0, fallback_slot);
}

static inline uint32_t cu_kdt_select_attn(uint16_t kop, uint32_t B, uint32_t N,
                                          int32_t deterministic_gemm,
                                          uint32_t fallback_slot) {
    const uint8_t reg  = deterministic_gemm ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST;
    const uint8_t req0 = deterministic_gemm ? 1u : 0u;
    return kont_kernel_dispatch_active_select(
        kop, (uint16_t)KONT_KDTYPE_ANY, reg, B, N, req0, fallback_slot);
}

static inline uint32_t cu_launch_gemm_q2t_kdt(cudaStream_t stream,
                                              const float *A, const uint32_t *W_q2t, float *C,
                                              uint32_t B, uint32_t N, uint32_t K,
                                              int32_t deterministic_gemm) {
    const uint8_t reg  = deterministic_gemm ? (uint8_t)KONT_KREGIME_AUDIT : (uint8_t)KONT_KREGIME_FAST;
    const uint8_t req0 = deterministic_gemm ? 1u : 0u;
    const uint32_t slot = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_LINEAR, (uint16_t)KONT_KDTYPE_Q2T, reg, B, N, req0,
        (uint32_t)KONT_KSLOT_CU_Q2T_GEMM_BM8_0ULP);
    cu_launch_gemm_q2t_0ulp(stream, A, W_q2t, C, B, N, K);
    return slot;
}

#endif /* KONT_CUDA_Q2T_FAST_CUH */
