/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Shared-Memory Tiled 8-Dtype 0-ULP GEMM (`BM=8, BN=16, BK=32`),
 * Core Layer Projection Kernels, and Non-Blocking `wake_fd` Host Callback
 * (`cudaLaunchHostFunc`, ADR-0028; Lean 4 Theorems 128--131; Quint Spec #36).
 *
 * Shared memory per CTA:
 *   `sA[8][32] + sW[16][32]` = `(256 + 512) * 4 B = 3,072 B <= 48 KB`.
 * Accumulation order is strictly sequential `k = 0..K-1` via `__fadd_rn` and
 * `__fmul_rn`, independent of batch size `B` and output width `N`, guaranteeing
 * literal `memcmp == 0` across `B=1 == B=4 == B=13` and non-tile-multiple `N`
 * across all 8 weight dtypes + parametric 2D block-scaled `FP8_E4M3`.
 */

#ifndef KONT_CUDA_TILED_GEMM_CUH
#define KONT_CUDA_TILED_GEMM_CUH

#include <unistd.h>

#define KONT_CU_TILE_BM 8u
#define KONT_CU_TILE_BN 16u
#define KONT_CU_TILE_BK 32u

/* Warp-parallel core block geometry (`Kontinuum.Runtime.PortableStateMoeParallel`):
 * 256 threads/CTA, fixed binary reduction tree (`stride = 128..1`), constant
 * `1,024 B <= 49,152 B` SMEM (independent of H and B). */
#define KONT_CU_CORE_TG            256u
#define KONT_CU_RMSNORM_SMEM_BYTES (KONT_CU_CORE_TG * 4u)

__global__ void kont_cu_embed_8dt_0ulp(const uint8_t *__restrict__ W_emb,
                                       const int32_t *__restrict__ tokens,
                                       float *__restrict__ X_out,
                                       uint32_t B, uint32_t H, uint32_t w_dt, uint64_t q4_off) {
    const uint32_t b = blockIdx.x;
    if (b >= B) return;
    int32_t tok = tokens[b];
    if (tok < 0) tok = 0;
    float *dst = X_out + (size_t)b * H;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    for (uint32_t i = 0u; i < H; ++i) {
        dst[i] = cu_read_wt_elem_8dt(W_emb, (uint32_t)tok, i, H, w_dt, q4_off);
    }
#else
    for (uint32_t i = threadIdx.x; i < H; i += KONT_CU_CORE_TG) {
        dst[i] = cu_read_wt_elem_8dt(W_emb, (uint32_t)tok, i, H, w_dt, q4_off);
    }
#endif
}

__global__ void kont_cu_rmsnorm_row_0ulp(const float *__restrict__ X, const float *__restrict__ W,
                                         float *__restrict__ Y, uint32_t B, uint32_t H, float eps) {
    const uint32_t b = blockIdx.x;
    if (b >= B) return;
    const float *xr = X + (size_t)b * H;
    float *yr = Y + (size_t)b * H;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    /* Exact 256-lane strided partial sums + fixed binary tree (stride = 128..1),
     * bit-identical to GPU SMEM reduction and invariant to batch size B. */
    float sdata[KONT_CU_CORE_TG];
    for (uint32_t tid = 0u; tid < KONT_CU_CORE_TG; ++tid) {
        float partial = 0.0f;
        for (uint32_t i = tid; i < H; i += KONT_CU_CORE_TG) {
            partial = __fadd_rn(partial, __fmul_rn(xr[i], xr[i]));
        }
        sdata[tid] = partial;
    }
    for (uint32_t stride = 128u; stride > 0u; stride >>= 1u) {
        for (uint32_t tid = 0u; tid < stride; ++tid) {
            sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
        }
    }
    float inv = 1.0f / sqrtf(sdata[0] / (float)H + eps);
    for (uint32_t i = 0u; i < H; ++i) yr[i] = __fmul_rn(__fmul_rn(xr[i], inv), W[i]);
#else
    __shared__ float sdata[KONT_CU_CORE_TG];
    const uint32_t tid = threadIdx.x;
    float partial = 0.0f;
    for (uint32_t i = tid; i < H; i += KONT_CU_CORE_TG) {
        float v = xr[i];
        partial = __fadd_rn(partial, __fmul_rn(v, v));
    }
    sdata[tid] = partial;
    __syncthreads();
    for (uint32_t stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
        __syncthreads();
    }
    float inv = 1.0f / sqrtf(sdata[0] / (float)H + eps);
    for (uint32_t i = tid; i < H; i += KONT_CU_CORE_TG) {
        yr[i] = __fmul_rn(__fmul_rn(xr[i], inv), W[i]);
    }
#endif
}

/* Single-pass fused Residual Add + 256-thread Binary-Tree RMSNorm (`1,024 B` SMEM):
 * halves DRAM traffic on `X` while preserving literal `memcmp == 0` parity with
 * unfused `kont_cu_residual_add_row_0ulp` + `kont_cu_rmsnorm_row_0ulp`. */
__global__ void kont_cu_residual_add_rmsnorm_0ulp(float *__restrict__ X,
                                                  const float *__restrict__ Y,
                                                  const float *__restrict__ W,
                                                  float *__restrict__ Out,
                                                  uint32_t B, uint32_t H, float eps) {
    const uint32_t b = blockIdx.x;
    if (b >= B) return;
    float *xr = X + (size_t)b * H;
    const float *yr = Y + (size_t)b * H;
    float *outr = Out + (size_t)b * H;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sdata[KONT_CU_CORE_TG];
    for (uint32_t tid = 0u; tid < KONT_CU_CORE_TG; ++tid) {
        float partial = 0.0f;
        for (uint32_t i = tid; i < H; i += KONT_CU_CORE_TG) {
            float v = __fadd_rn(xr[i], yr[i]);
            xr[i] = v;
            partial = __fadd_rn(partial, __fmul_rn(v, v));
        }
        sdata[tid] = partial;
    }
    for (uint32_t stride = 128u; stride > 0u; stride >>= 1u) {
        for (uint32_t tid = 0u; tid < stride; ++tid) {
            sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
        }
    }
    float inv = 1.0f / sqrtf(sdata[0] / (float)H + eps);
    for (uint32_t i = 0u; i < H; ++i) outr[i] = __fmul_rn(__fmul_rn(xr[i], inv), W[i]);
#else
    __shared__ float sdata[KONT_CU_CORE_TG];
    const uint32_t tid = threadIdx.x;
    float partial = 0.0f;
    for (uint32_t i = tid; i < H; i += KONT_CU_CORE_TG) {
        float v = __fadd_rn(xr[i], yr[i]);
        xr[i] = v;
        partial = __fadd_rn(partial, __fmul_rn(v, v));
    }
    sdata[tid] = partial;
    __syncthreads();
    for (uint32_t stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
        __syncthreads();
    }
    float inv = 1.0f / sqrtf(sdata[0] / (float)H + eps);
    for (uint32_t i = tid; i < H; i += KONT_CU_CORE_TG) {
        outr[i] = __fmul_rn(__fmul_rn(xr[i], inv), W[i]);
    }
#endif
}

__global__ void kont_cu_head_rmsnorm_row_0ulp(float *__restrict__ X, const float *__restrict__ W,
                                              uint32_t B, uint32_t n_heads, uint32_t hd, float eps) {
    uint32_t h = blockIdx.x, b = blockIdx.y;
    if (h >= n_heads || b >= B) return;
    float *v = X + ((size_t)b * n_heads + h) * hd;
    float ss = 0.0f;
    for (uint32_t d = 0u; d < hd; ++d) ss = __fadd_rn(ss, __fmul_rn(v[d], v[d]));
    float inv = 1.0f / sqrtf(ss / (float)hd + eps);
    for (uint32_t d = 0u; d < hd; ++d) v[d] = __fmul_rn(__fmul_rn(v[d], inv), W[d]);
}

__global__ void kont_cu_matvec_8dt_0ulp(const float *__restrict__ A, const uint8_t *__restrict__ W,
                                        float *__restrict__ C, uint32_t B, uint32_t N, uint32_t K,
                                        uint32_t w_dt, uint64_t q4_off) {
    uint32_t n = blockIdx.x, b = blockIdx.y, lane = threadIdx.x;
    if (n >= N || b >= B) return;
    float v = cu_mla_dot_wt_row_0ulp(A + (size_t)b * K, W, n, K, w_dt, q4_off, lane);
    if (lane == 0u) C[(size_t)b * N + n] = v;
}

__global__ void kont_cu_mla_q_rope_0ulp(const float *__restrict__ XB, const uint8_t *__restrict__ W_q,
                                        const uint32_t *__restrict__ pos_buf, float *__restrict__ Q_out,
                                        uint32_t B, uint32_t H, uint32_t n_heads,
                                        uint32_t d_nope, uint32_t d_rope, uint32_t rope_neox,
                                        float rope_theta, uint32_t dt_q, uint64_t q4_off_q) {
    uint32_t h = blockIdx.x, b = blockIdx.y, lane = threadIdx.x;
    if (h >= n_heads || b >= B) return;
    uint32_t q_hd = d_nope + d_rope;
    const float *x = XB + (size_t)b * H;
    float *qh = Q_out + ((size_t)b * n_heads + h) * q_hd;
    for (uint32_t i = 0u; i < q_hd; ++i) {
        float v = cu_mla_dot_wt_row_0ulp(x, W_q, h * q_hd + i, H, dt_q, q4_off_q, lane);
        if (lane == 0u) qh[i] = v;
    }
    __syncwarp();
    if (lane == 0u) {
        uint32_t pos = pos_buf[b];
        uint32_t half_d = d_rope >> 1u;
        for (uint32_t j = 0u; j < half_d; ++j) {
            float freq = 1.0f / powf(rope_theta, (2.0f * (float)j) / (float)d_rope);
            float ang  = (float)pos * freq;
            float cs = cosf(ang), sn = sinf(ang);
            uint32_t i0 = d_nope + (rope_neox ? j : (2u * j));
            uint32_t i1 = d_nope + (rope_neox ? (j + half_d) : (2u * j + 1u));
            float x0 = qh[i0], x1 = qh[i1];
            qh[i0] = x0 * cs - x1 * sn;
            qh[i1] = x0 * sn + x1 * cs;
        }
    }
}

__global__ void kont_cu_gemm_tiled_8dt_0ulp(const float *__restrict__ A, const uint8_t *__restrict__ W,
                                            float *__restrict__ C, uint32_t B, uint32_t N, uint32_t K,
                                            uint32_t w_dt, uint64_t q4_off) {
    const uint32_t b0 = blockIdx.y * KONT_CU_TILE_BM;
    const uint32_t n0 = blockIdx.x * KONT_CU_TILE_BN;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    float sW[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    float acc[KONT_CU_TILE_BM][KONT_CU_TILE_BN];
    for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m)
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) acc[m][n] = 0.0f;
    for (uint32_t k0 = 0u; k0 < K; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= K) ? KONT_CU_TILE_BK : (K - k0);
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            uint32_t br = b0 + m;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                sA[m][kk] = (br < B) ? A[(size_t)br * K + (k0 + kk)] : 0.0f;
            }
        }
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            uint32_t nr = n0 + n;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                sW[n][kk] = (nr < N) ? cu_read_wt_elem_8dt(W, nr, k0 + kk, K, w_dt, q4_off) : 0.0f;
            }
        }
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            if (b0 + m >= B) continue;
            for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
                if (n0 + n >= N) continue;
                float v = acc[m][n];
                for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                    v = __fadd_rn(v, __fmul_rn(sA[m][kk], sW[n][kk]));
                }
                acc[m][n] = v;
            }
        }
    }
    for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
        if (b0 + m >= B) continue;
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            if (n0 + n < N) C[(size_t)(b0 + m) * N + (n0 + n)] = acc[m][n];
        }
    }
#else
    __shared__ float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    __shared__ float sW[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    const uint32_t tx  = threadIdx.x; /* 0..15 */
    const uint32_t ty  = threadIdx.y; /* 0..7  */
    const uint32_t tid = ty * KONT_CU_TILE_BN + tx; /* 0..127 */
    const uint32_t br  = b0 + ty;
    const uint32_t nr  = n0 + tx;
    float acc = 0.0f;
    for (uint32_t k0 = 0u; k0 < K; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= K) ? KONT_CU_TILE_BK : (K - k0);
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BM * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t m = idx / KONT_CU_TILE_BK;
            uint32_t kk = idx % KONT_CU_TILE_BK;
            uint32_t gb = b0 + m;
            uint32_t gk = k0 + kk;
            sA[m][kk] = (gb < B && gk < K) ? A[(size_t)gb * K + gk] : 0.0f;
        }
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BN * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t n = idx / KONT_CU_TILE_BK;
            uint32_t kk = idx % KONT_CU_TILE_BK;
            uint32_t gn = n0 + n;
            uint32_t gk = k0 + kk;
            sW[n][kk] = (gn < N && gk < K) ? cu_read_wt_elem_8dt(W, gn, gk, K, w_dt, q4_off) : 0.0f;
        }
        __syncthreads();
        if (br < B && nr < N) {
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                acc = __fadd_rn(acc, __fmul_rn(sA[ty][kk], sW[tx][kk]));
            }
        }
        __syncthreads();
    }
    if (br < B && nr < N) C[(size_t)br * N + nr] = acc;
#endif
}

static void cu_launch_gemm_tiled(cudaStream_t stream, const float *A, const uint8_t *W, float *C,
                                 uint32_t B, uint32_t N, uint32_t K, uint32_t dt, uint64_t q4_off) {
    const uint32_t gx = (N + KONT_CU_TILE_BN - 1u) / KONT_CU_TILE_BN;
    const uint32_t gy = (B + KONT_CU_TILE_BM - 1u) / KONT_CU_TILE_BM;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t by = 0u; by < gy; ++by) {
        for (uint32_t bx = 0u; bx < gx; ++bx) {
            blockIdx = dim3(bx, by, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_gemm_tiled_8dt_0ulp(A, W, C, B, N, K, dt, q4_off);
        }
    }
#else
    kont_cu_gemm_tiled_8dt_0ulp<<<dim3(gx, gy, 1u), dim3(KONT_CU_TILE_BN, KONT_CU_TILE_BM, 1u), 0, stream>>>(
        A, W, C, B, N, K, dt, q4_off);
#endif
}

static void cu_launch_matvec(cudaStream_t stream, const float *A, const uint8_t *W, float *C,
                             uint32_t B, uint32_t N, uint32_t K, uint32_t dt, uint64_t q4_off) {
    if (B > 1u) {
        cu_launch_gemm_tiled(stream, A, W, C, B, N, K, dt, q4_off);
        return;
    }
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t n = 0u; n < N; ++n) {
        blockIdx = dim3(n, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_matvec_8dt_0ulp(A, W, C, B, N, K, dt, q4_off);
    }
#else
    kont_cu_matvec_8dt_0ulp<<<dim3(N, 1u, 1u), dim3(32u, 1u, 1u), 0, stream>>>(A, W, C, B, N, K, dt, q4_off);
#endif
}

static void cu_launch_embed_8dt_0ulp(cudaStream_t stream, const uint8_t *W_emb,
                                     const int32_t *tokens, float *X_out,
                                     uint32_t B, uint32_t H, uint32_t w_dt, uint64_t q4_off) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_embed_8dt_0ulp(W_emb, tokens, X_out, B, H, w_dt, q4_off);
    }
#else
    kont_cu_embed_8dt_0ulp<<<dim3(B, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
        W_emb, tokens, X_out, B, H, w_dt, q4_off);
#endif
}

static void cu_launch_rmsnorm_0ulp(cudaStream_t stream, const float *X, const float *W,
                                   float *Y, uint32_t B, uint32_t H, float eps) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_rmsnorm_row_0ulp(X, W, Y, B, H, eps);
    }
#else
    kont_cu_rmsnorm_row_0ulp<<<dim3(B, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
        X, W, Y, B, H, eps);
#endif
}

static void cu_launch_residual_add_rmsnorm_0ulp(cudaStream_t stream, float *X, const float *Y,
                                                const float *W, float *Out,
                                                uint32_t B, uint32_t H, float eps) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_residual_add_rmsnorm_0ulp(X, Y, W, Out, B, H, eps);
    }
#else
    kont_cu_residual_add_rmsnorm_0ulp<<<dim3(B, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
        X, Y, W, Out, B, H, eps);
#endif
}

typedef struct {
    int32_t *wake_fd_ptr;
    uint8_t  slot_tag;
} kont_cuda_wake_ctx_t;

static void cuda_wake_host_cb(void *user_data) {
    kont_cuda_wake_ctx_t *wc = (kont_cuda_wake_ctx_t *)user_data;
    if (!wc || !wc->wake_fd_ptr) return;
    int32_t fd = __atomic_load_n(wc->wake_fd_ptr, __ATOMIC_ACQUIRE);
    if (fd >= 0) {
        uint8_t b = (uint8_t)('0' + (wc->slot_tag & 7u));
        ssize_t r = write(fd, &b, 1u);
        (void)r;
    }
}

/* Exact dual-stream time-interval union accounting (ADR-0029, Lean Thm 133):
 * Preserves `union + gap == window` and `raw_active - union == overlap >= 0`. */
static inline void cuda_timeline_record_interval(kont_gpu_timeline_stats_t *tl,
                                                 double *first_start_ms,
                                                 double *last_end_ms,
                                                 int32_t *has_window,
                                                 double start_ms, double end_ms) {
    if (!tl || !first_start_ms || !last_end_ms || !has_window) return;
    if (end_ms < start_ms) end_ms = start_ms;
    double dur = end_ms - start_ms;
    tl->cmd_count++;
    tl->gpu_active_ms_total += dur;
    tl->last_gpu_active_ms   = dur;
    if (!(*has_window)) {
        *first_start_ms               = start_ms;
        *last_end_ms                  = end_ms;
        *has_window                   = 1;
        tl->gpu_union_active_ms_total = dur;
        tl->gpu_overlap_ms_total      = 0.0;
        tl->gpu_gap_ms_total          = 0.0;
        tl->gpu_window_ms_total       = dur;
        tl->last_gpu_gap_ms           = 0.0;
        return;
    }
    if (start_ms < *first_start_ms) *first_start_ms = start_ms;
    if (start_ms < *last_end_ms) {
        double new_end     = (end_ms > *last_end_ms) ? end_ms : *last_end_ms;
        double added_union = new_end - *last_end_ms;
        double ovl         = dur - added_union;
        if (ovl < 0.0) ovl = 0.0;
        tl->gpu_union_active_ms_total += added_union;
        tl->gpu_overlap_ms_total      += ovl;
        tl->last_gpu_gap_ms            = 0.0;
        *last_end_ms                   = new_end;
    } else {
        double gap = start_ms - *last_end_ms;
        tl->gpu_union_active_ms_total += dur;
        tl->gpu_gap_ms_total          += gap;
        tl->last_gpu_gap_ms            = gap;
        *last_end_ms                   = end_ms;
    }
    tl->gpu_window_ms_total = *last_end_ms - *first_start_ms;
}

#endif /* KONT_CUDA_TILED_GEMM_CUH */
