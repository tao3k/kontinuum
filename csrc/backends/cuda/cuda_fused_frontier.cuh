/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0036: Cross-Backend 9-Dtype 0-ULP Bounded-SMEM CUDA Frontier Fusion:
 *   1. `kont_cu_multi_proj_9dt_0ulp`: Fused 2..4-way Multi-Output Projection
 *      (GQA `Q+K+V`, Hybrid-SSM `QKV+Z+A+B`, arbitrary unaligned `N_i > 0`,
 *      homogeneous OR heterogeneous per-projection dtypes across all 9 weight
 *      dtypes + independent 2D FP8 block scales; `3,072 B <= 48 KiB` SMEM).
 *      Each CTA owns exactly one projection via `tile_end[0..3]`, ensuring zero
 *      warp divergence across heterogeneous dtypes.
 *   2. `kont_cu_fused_gate_up_swiglu_9dt_0ulp`: Single-pass Dense & Shared-Expert
 *      `Gate + Up + SwiGLU` across all 9 weight dtypes (`5,120 B <= 48 KiB` SMEM,
 *      `3 -> 1` dispatches, eliminates `HB2` DRAM round-trip and double `A` read).
 *   3. `kont_cu_moe_grouped_fused_swiglu_9dt_0ulp` + `kont_cu_moe_grouped_down_9dt_0ulp`:
 *      CSR token-grouped active-expert SMEM tiled `Gate+Up+SwiGLU` & `Down` across
 *      all 9 weight dtypes (`5,120 B` / `3,072 B <= 48 KiB` SMEM), sharing each
 *      active expert's weights across up to `BM=8` routed tokens per CTA while
 *      skipping empty experts (`counts[e] == 0`) completely.
 *
 * Accumulation order is strictly sequential `k = 0..K-1` via `__fadd_rn` /
 * `__fmul_rn` across ALL `B >= 1`, guaranteeing literal `memcmp == 0` (0-ULP)
 * between fused and unfused kernels and across `B = 1 == B = 4 == B = 13`.
 */

#ifndef KONT_CUDA_FUSED_FRONTIER_CUH
#define KONT_CUDA_FUSED_FRONTIER_CUH

#include "kont_frontier_fusion.h"

#define KONT_CU_MULTI_PROJ_SMEM_BYTES   ((KONT_CU_TILE_BM * KONT_CU_TILE_BK + KONT_CU_TILE_BN * KONT_CU_TILE_BK) * 4u)
#define KONT_CU_FUSED_SWIGLU_SMEM_BYTES ((KONT_CU_TILE_BM * KONT_CU_TILE_BK + 2u * KONT_CU_TILE_BN * KONT_CU_TILE_BK) * 4u)

typedef struct {
    const uint8_t *W[4];
    float         *C[4];
    uint64_t       q4_off[4];
    uint32_t       N[4];
    uint32_t       tile_end[4];
    uint32_t       dt[4];
    uint32_t       n_projs;
    uint32_t       B;
    uint32_t       K;
} kont_cu_multi_proj_params_t;

/* 1. Fused 2..4-way Multi-Output Projection across all 9 weight dtypes (3,072 B SMEM). */
__global__ void kont_cu_multi_proj_9dt_0ulp(const float *__restrict__ A,
                                            kont_cu_multi_proj_params_t p) {
    const uint32_t gx = blockIdx.x;
    uint32_t pi = 0u;
    uint32_t prev_end = 0u;
    if (gx < p.tile_end[0]) {
        pi = 0u; prev_end = 0u;
    } else if (p.n_projs > 1u && gx < p.tile_end[1]) {
        pi = 1u; prev_end = p.tile_end[0];
    } else if (p.n_projs > 2u && gx < p.tile_end[2]) {
        pi = 2u; prev_end = p.tile_end[1];
    } else if (p.n_projs > 3u && gx < p.tile_end[3]) {
        pi = 3u; prev_end = p.tile_end[2];
    } else {
        return;
    }
    const uint8_t *W   = p.W[pi];
    float         *C   = p.C[pi];
    const uint32_t N   = p.N[pi];
    const uint32_t wdt = p.dt[pi];
    const uint64_t off = p.q4_off[pi];
    const uint32_t b0  = blockIdx.y * KONT_CU_TILE_BM;
    const uint32_t n0  = (gx - prev_end) * KONT_CU_TILE_BN;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    float sW[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    float acc[KONT_CU_TILE_BM][KONT_CU_TILE_BN];
    for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m)
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) acc[m][n] = 0.0f;
    for (uint32_t k0 = 0u; k0 < p.K; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= p.K) ? KONT_CU_TILE_BK : (p.K - k0);
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            uint32_t br = b0 + m;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                sA[m][kk] = (br < p.B) ? A[(size_t)br * p.K + (k0 + kk)] : 0.0f;
            }
        }
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            uint32_t nr = n0 + n;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                sW[n][kk] = (nr < N) ? cu_read_wt_elem_8dt(W, nr, k0 + kk, p.K, wdt, off) : 0.0f;
            }
        }
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            if (b0 + m >= p.B) continue;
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
        if (b0 + m >= p.B) continue;
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            if (n0 + n < N) C[(size_t)(b0 + m) * N + (n0 + n)] = acc[m][n];
        }
    }
#else
    __shared__ float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    __shared__ float sW[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    const uint32_t tx  = threadIdx.x;
    const uint32_t ty  = threadIdx.y;
    const uint32_t tid = ty * KONT_CU_TILE_BN + tx;
    const uint32_t br  = b0 + ty;
    const uint32_t nr  = n0 + tx;
    float acc = 0.0f;
    for (uint32_t k0 = 0u; k0 < p.K; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= p.K) ? KONT_CU_TILE_BK : (p.K - k0);
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BM * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t m = idx / KONT_CU_TILE_BK, kk = idx % KONT_CU_TILE_BK;
            uint32_t gb = b0 + m, gk = k0 + kk;
            sA[m][kk] = (gb < p.B && gk < p.K) ? A[(size_t)gb * p.K + gk] : 0.0f;
        }
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BN * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t n = idx / KONT_CU_TILE_BK, kk = idx % KONT_CU_TILE_BK;
            uint32_t gn = n0 + n, gk = k0 + kk;
            sW[n][kk] = (gn < N && gk < p.K) ? cu_read_wt_elem_8dt(W, gn, gk, p.K, wdt, off) : 0.0f;
        }
        __syncthreads();
        if (br < p.B && nr < N) {
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                acc = __fadd_rn(acc, __fmul_rn(sA[ty][kk], sW[tx][kk]));
            }
        }
        __syncthreads();
    }
    if (br < p.B && nr < N) C[(size_t)br * N + nr] = acc;
#endif
}

static void cu_launch_multi_proj_9dt(cudaStream_t stream, const float *A,
                                     uint32_t n_projs,
                                     const uint8_t *const *Ws, float *const *Cs,
                                     const uint32_t *Ns, const uint32_t *dts,
                                     const uint64_t *q4_offs,
                                     uint32_t B, uint32_t K) {
    kont_dtype_t kdts[4] = { KONT_DTYPE_F32, KONT_DTYPE_F32, KONT_DTYPE_F32, KONT_DTYPE_F32 };
    for (uint32_t i = 0u; i < n_projs && i < 4u; ++i) kdts[i] = (kont_dtype_t)dts[i];
    kont_multi_proj_plan_t plan;
    if (!kont_frontier_plan_multi_proj_9dt(n_projs, kdts, Ns, B, K,
                                           KONT_CU_TILE_BM, KONT_CU_TILE_BN, &plan)) {
        for (uint32_t i = 0u; i < n_projs; ++i) {
            cu_launch_matvec(stream, A, Ws[i], Cs[i], B, Ns[i], K, dts[i], q4_offs[i]);
        }
        return;
    }
    kont_cu_multi_proj_params_t p;
    memset(&p, 0, sizeof(p));
    p.n_projs = n_projs;
    p.B       = B;
    p.K       = K;
    for (uint32_t i = 0u; i < n_projs; ++i) {
        p.W[i]        = Ws[i];
        p.C[i]        = Cs[i];
        p.N[i]        = Ns[i];
        p.tile_end[i] = plan.tile_end[i];
        p.dt[i]       = dts[i];
        p.q4_off[i]   = q4_offs[i];
    }
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t by = 0u; by < plan.grid_y; ++by) {
        for (uint32_t bx = 0u; bx < plan.total_grid_x; ++bx) {
            blockIdx = dim3(bx, by, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_multi_proj_9dt_0ulp(A, p);
        }
    }
#else
    kont_cu_multi_proj_9dt_0ulp<<<dim3(plan.total_grid_x, plan.grid_y, 1u),
                                  dim3(KONT_CU_TILE_BN, KONT_CU_TILE_BM, 1u), 0, stream>>>(A, p);
#endif
}

/* 2. Single-pass Fused Gate + Up + SwiGLU across all 9 weight dtypes (5,120 B SMEM). */
__global__ void kont_cu_fused_gate_up_swiglu_9dt_0ulp(
    const float *__restrict__ A,
    const uint8_t *__restrict__ W_gate,
    const uint8_t *__restrict__ W_up,
    float *__restrict__ HB,
    uint32_t B, uint32_t F, uint32_t K,
    uint32_t dt_g, uint64_t off_g,
    uint32_t dt_u, uint64_t off_u)
{
    const uint32_t b0 = blockIdx.y * KONT_CU_TILE_BM;
    const uint32_t f0 = blockIdx.x * KONT_CU_TILE_BN;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    float sWg[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    float sWu[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    float ag[KONT_CU_TILE_BM][KONT_CU_TILE_BN];
    float au[KONT_CU_TILE_BM][KONT_CU_TILE_BN];
    for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m)
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) { ag[m][n] = 0.0f; au[m][n] = 0.0f; }
    for (uint32_t k0 = 0u; k0 < K; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= K) ? KONT_CU_TILE_BK : (K - k0);
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            uint32_t br = b0 + m;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                sA[m][kk] = (br < B) ? A[(size_t)br * K + (k0 + kk)] : 0.0f;
            }
        }
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            uint32_t fr = f0 + n;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                sWg[n][kk] = (fr < F) ? cu_read_wt_elem_8dt(W_gate, fr, k0 + kk, K, dt_g, off_g) : 0.0f;
                sWu[n][kk] = (fr < F) ? cu_read_wt_elem_8dt(W_up,   fr, k0 + kk, K, dt_u, off_u) : 0.0f;
            }
        }
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            if (b0 + m >= B) continue;
            for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
                if (f0 + n >= F) continue;
                float vg = ag[m][n], vu = au[m][n];
                for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                    float a = sA[m][kk];
                    vg = __fadd_rn(vg, __fmul_rn(a, sWg[n][kk]));
                    vu = __fadd_rn(vu, __fmul_rn(a, sWu[n][kk]));
                }
                ag[m][n] = vg;
                au[m][n] = vu;
            }
        }
    }
    for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
        if (b0 + m >= B) continue;
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            if (f0 + n < F) {
                float g = ag[m][n];
                HB[(size_t)(b0 + m) * F + (f0 + n)] = __fmul_rn(g / (1.0f + expf(-g)), au[m][n]);
            }
        }
    }
#else
    __shared__ float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    __shared__ float sWg[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    __shared__ float sWu[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    const uint32_t tx  = threadIdx.x;
    const uint32_t ty  = threadIdx.y;
    const uint32_t tid = ty * KONT_CU_TILE_BN + tx;
    const uint32_t br  = b0 + ty;
    const uint32_t fr  = f0 + tx;
    float acc_g = 0.0f, acc_u = 0.0f;
    for (uint32_t k0 = 0u; k0 < K; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= K) ? KONT_CU_TILE_BK : (K - k0);
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BM * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t m = idx / KONT_CU_TILE_BK, kk = idx % KONT_CU_TILE_BK;
            uint32_t gb = b0 + m, gk = k0 + kk;
            sA[m][kk] = (gb < B && gk < K) ? A[(size_t)gb * K + gk] : 0.0f;
        }
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BN * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t n = idx / KONT_CU_TILE_BK, kk = idx % KONT_CU_TILE_BK;
            uint32_t gf = f0 + n, gk = k0 + kk;
            sWg[n][kk] = (gf < F && gk < K) ? cu_read_wt_elem_8dt(W_gate, gf, gk, K, dt_g, off_g) : 0.0f;
            sWu[n][kk] = (gf < F && gk < K) ? cu_read_wt_elem_8dt(W_up,   gf, gk, K, dt_u, off_u) : 0.0f;
        }
        __syncthreads();
        if (br < B && fr < F) {
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                float a = sA[ty][kk];
                acc_g = __fadd_rn(acc_g, __fmul_rn(a, sWg[tx][kk]));
                acc_u = __fadd_rn(acc_u, __fmul_rn(a, sWu[tx][kk]));
            }
        }
        __syncthreads();
    }
    if (br < B && fr < F) {
        HB[(size_t)br * F + fr] = __fmul_rn(acc_g / (1.0f + expf(-acc_g)), acc_u);
    }
#endif
}

static void cu_launch_fused_gate_up_swiglu_9dt(cudaStream_t stream,
                                               const float *A,
                                               const uint8_t *W_gate, const uint8_t *W_up,
                                               float *HB,
                                               uint32_t B, uint32_t F, uint32_t K,
                                               uint32_t dt_g, uint64_t off_g,
                                               uint32_t dt_u, uint64_t off_u) {
    const uint32_t gx = (F + KONT_CU_TILE_BN - 1u) / KONT_CU_TILE_BN;
    const uint32_t gy = (B + KONT_CU_TILE_BM - 1u) / KONT_CU_TILE_BM;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t by = 0u; by < gy; ++by) {
        for (uint32_t bx = 0u; bx < gx; ++bx) {
            blockIdx = dim3(bx, by, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_fused_gate_up_swiglu_9dt_0ulp(A, W_gate, W_up, HB, B, F, K,
                                                  dt_g, off_g, dt_u, off_u);
        }
    }
#else
    kont_cu_fused_gate_up_swiglu_9dt_0ulp<<<dim3(gx, gy, 1u),
                                            dim3(KONT_CU_TILE_BN, KONT_CU_TILE_BM, 1u), 0, stream>>>(
        A, W_gate, W_up, HB, B, F, K, dt_g, off_g, dt_u, off_u);
#endif
}

/* 3. CSR Token-Grouped Active-Expert SMEM Tiled Fused Gate+Up+SwiGLU (5,120 B SMEM). */
__global__ void kont_cu_moe_grouped_fused_swiglu_9dt_0ulp(
    const float *__restrict__ XB,
    const uint8_t *__restrict__ W_gate,
    const uint8_t *__restrict__ W_up,
    const uint32_t *__restrict__ counts,
    const uint32_t *__restrict__ offsets,
    const uint32_t *__restrict__ sorted_b,
    const uint32_t *__restrict__ sorted_k,
    float *__restrict__ moe_hb,
    kont_cu_moe_params_t p)
{
    const uint32_t e = blockIdx.z;
    if (e >= p.E) return;
    const uint32_t cnt = counts[e];
    const uint32_t s0  = blockIdx.y * KONT_CU_TILE_BM;
    if (s0 >= cnt) return;
    const uint32_t off = offsets[e];
    const uint32_t f0  = blockIdx.x * KONT_CU_TILE_BN;
    const uint32_t row_base = e * p.F_exp;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    float sWg[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    float sWu[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    float ag[KONT_CU_TILE_BM][KONT_CU_TILE_BN];
    float au[KONT_CU_TILE_BM][KONT_CU_TILE_BN];
    for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m)
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) { ag[m][n] = 0.0f; au[m][n] = 0.0f; }
    for (uint32_t k0 = 0u; k0 < p.H; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= p.H) ? KONT_CU_TILE_BK : (p.H - k0);
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            uint32_t s = s0 + m;
            uint32_t b = (s < cnt) ? sorted_b[off + s] : 0u;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                sA[m][kk] = (s < cnt) ? XB[(size_t)b * p.H + (k0 + kk)] : 0.0f;
            }
        }
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            uint32_t f = f0 + n;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                sWg[n][kk] = (f < p.F_exp) ? cu_read_wt_elem_8dt(W_gate, row_base + f, k0 + kk, p.H, p.dt_gate, p.q4_off_gate) : 0.0f;
                sWu[n][kk] = (f < p.F_exp) ? cu_read_wt_elem_8dt(W_up,   row_base + f, k0 + kk, p.H, p.dt_up,   p.q4_off_up)   : 0.0f;
            }
        }
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            if (s0 + m >= cnt) continue;
            for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
                if (f0 + n >= p.F_exp) continue;
                float vg = ag[m][n], vu = au[m][n];
                for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                    float a = sA[m][kk];
                    vg = __fadd_rn(vg, __fmul_rn(a, sWg[n][kk]));
                    vu = __fadd_rn(vu, __fmul_rn(a, sWu[n][kk]));
                }
                ag[m][n] = vg; au[m][n] = vu;
            }
        }
    }
    for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
        uint32_t s = s0 + m;
        if (s >= cnt) continue;
        uint32_t b = sorted_b[off + s];
        uint32_t k = sorted_k[off + s];
        float *hb = moe_hb + ((size_t)b * p.K + k) * p.F_exp;
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            if (f0 + n < p.F_exp) {
                float g = ag[m][n];
                hb[f0 + n] = __fmul_rn(g / (1.0f + expf(-g)), au[m][n]);
            }
        }
    }
#else
    __shared__ float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    __shared__ float sWg[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    __shared__ float sWu[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    const uint32_t tx  = threadIdx.x;
    const uint32_t ty  = threadIdx.y;
    const uint32_t tid = ty * KONT_CU_TILE_BN + tx;
    const uint32_t s   = s0 + ty;
    const uint32_t f   = f0 + tx;
    float acc_g = 0.0f, acc_u = 0.0f;
    for (uint32_t k0 = 0u; k0 < p.H; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= p.H) ? KONT_CU_TILE_BK : (p.H - k0);
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BM * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t m = idx / KONT_CU_TILE_BK, kk = idx % KONT_CU_TILE_BK;
            uint32_t sm = s0 + m, gk = k0 + kk;
            float v = 0.0f;
            if (sm < cnt && gk < p.H) {
                uint32_t bm_row = sorted_b[off + sm];
                v = XB[(size_t)bm_row * p.H + gk];
            }
            sA[m][kk] = v;
        }
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BN * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t n = idx / KONT_CU_TILE_BK, kk = idx % KONT_CU_TILE_BK;
            uint32_t gf = f0 + n, gk = k0 + kk;
            sWg[n][kk] = (gf < p.F_exp && gk < p.H) ? cu_read_wt_elem_8dt(W_gate, row_base + gf, gk, p.H, p.dt_gate, p.q4_off_gate) : 0.0f;
            sWu[n][kk] = (gf < p.F_exp && gk < p.H) ? cu_read_wt_elem_8dt(W_up,   row_base + gf, gk, p.H, p.dt_up,   p.q4_off_up)   : 0.0f;
        }
        __syncthreads();
        if (s < cnt && f < p.F_exp) {
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                float a = sA[ty][kk];
                acc_g = __fadd_rn(acc_g, __fmul_rn(a, sWg[tx][kk]));
                acc_u = __fadd_rn(acc_u, __fmul_rn(a, sWu[tx][kk]));
            }
        }
        __syncthreads();
    }
    if (s < cnt && f < p.F_exp) {
        uint32_t b = sorted_b[off + s];
        uint32_t k = sorted_k[off + s];
        moe_hb[((size_t)b * p.K + k) * p.F_exp + f] = __fmul_rn(acc_g / (1.0f + expf(-acc_g)), acc_u);
    }
#endif
}

/* 4. CSR Token-Grouped Active-Expert SMEM Tiled Down Projection (3,072 B SMEM). */
__global__ void kont_cu_moe_grouped_down_9dt_0ulp(
    const float *__restrict__ moe_hb,
    const uint8_t *__restrict__ W_down,
    const uint32_t *__restrict__ counts,
    const uint32_t *__restrict__ offsets,
    const uint32_t *__restrict__ sorted_b,
    const uint32_t *__restrict__ sorted_k,
    float *__restrict__ moe_out_bk,
    kont_cu_moe_params_t p)
{
    const uint32_t e = blockIdx.z;
    if (e >= p.E) return;
    const uint32_t cnt = counts[e];
    const uint32_t s0  = blockIdx.y * KONT_CU_TILE_BM;
    if (s0 >= cnt) return;
    const uint32_t off = offsets[e];
    const uint32_t h0  = blockIdx.x * KONT_CU_TILE_BN;
    const uint32_t row_base = e * p.H;

#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    float sW[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    float acc[KONT_CU_TILE_BM][KONT_CU_TILE_BN];
    for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m)
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) acc[m][n] = 0.0f;
    for (uint32_t k0 = 0u; k0 < p.F_exp; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= p.F_exp) ? KONT_CU_TILE_BK : (p.F_exp - k0);
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            uint32_t s = s0 + m;
            const float *hb = (s < cnt) ? (moe_hb + ((size_t)sorted_b[off + s] * p.K + sorted_k[off + s]) * p.F_exp) : NULL;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) sA[m][kk] = hb ? hb[k0 + kk] : 0.0f;
        }
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            uint32_t h = h0 + n;
            for (uint32_t kk = 0u; kk < k_lim; ++kk) {
                sW[n][kk] = (h < p.H) ? cu_read_wt_elem_8dt(W_down, row_base + h, k0 + kk, p.F_exp, p.dt_down, p.q4_off_down) : 0.0f;
            }
        }
        for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
            if (s0 + m >= cnt) continue;
            for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
                if (h0 + n >= p.H) continue;
                float v = acc[m][n];
                for (uint32_t kk = 0u; kk < k_lim; ++kk) v = __fadd_rn(v, __fmul_rn(sA[m][kk], sW[n][kk]));
                acc[m][n] = v;
            }
        }
    }
    for (uint32_t m = 0u; m < KONT_CU_TILE_BM; ++m) {
        uint32_t s = s0 + m;
        if (s >= cnt) continue;
        float *dst = moe_out_bk + ((size_t)sorted_b[off + s] * p.K + sorted_k[off + s]) * p.H;
        for (uint32_t n = 0u; n < KONT_CU_TILE_BN; ++n) {
            if (h0 + n < p.H) dst[h0 + n] = acc[m][n];
        }
    }
#else
    __shared__ float sA[KONT_CU_TILE_BM][KONT_CU_TILE_BK];
    __shared__ float sW[KONT_CU_TILE_BN][KONT_CU_TILE_BK];
    const uint32_t tx  = threadIdx.x;
    const uint32_t ty  = threadIdx.y;
    const uint32_t tid = ty * KONT_CU_TILE_BN + tx;
    const uint32_t s   = s0 + ty;
    const uint32_t h   = h0 + tx;
    float acc = 0.0f;
    for (uint32_t k0 = 0u; k0 < p.F_exp; k0 += KONT_CU_TILE_BK) {
        uint32_t k_lim = (k0 + KONT_CU_TILE_BK <= p.F_exp) ? KONT_CU_TILE_BK : (p.F_exp - k0);
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BM * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t m = idx / KONT_CU_TILE_BK, kk = idx % KONT_CU_TILE_BK;
            uint32_t sm = s0 + m, gk = k0 + kk;
            float v = 0.0f;
            if (sm < cnt && gk < p.F_exp) {
                uint32_t bm_row = sorted_b[off + sm], km_row = sorted_k[off + sm];
                v = moe_hb[((size_t)bm_row * p.K + km_row) * p.F_exp + gk];
            }
            sA[m][kk] = v;
        }
        for (uint32_t idx = tid; idx < KONT_CU_TILE_BN * KONT_CU_TILE_BK; idx += 128u) {
            uint32_t n = idx / KONT_CU_TILE_BK, kk = idx % KONT_CU_TILE_BK;
            uint32_t gh = h0 + n, gk = k0 + kk;
            sW[n][kk] = (gh < p.H && gk < p.F_exp) ? cu_read_wt_elem_8dt(W_down, row_base + gh, gk, p.F_exp, p.dt_down, p.q4_off_down) : 0.0f;
        }
        __syncthreads();
        if (s < cnt && h < p.H) {
            for (uint32_t kk = 0u; kk < k_lim; ++kk) acc = __fadd_rn(acc, __fmul_rn(sA[ty][kk], sW[tx][kk]));
        }
        __syncthreads();
    }
    if (s < cnt && h < p.H) {
        uint32_t b = sorted_b[off + s], k = sorted_k[off + s];
        moe_out_bk[((size_t)b * p.K + k) * p.H + h] = acc;
    }
#endif
}

static void cu_launch_moe_grouped_fused_9dt(cudaStream_t stream,
                                            const float *XB,
                                            const uint8_t *W_gate, const uint8_t *W_up, const uint8_t *W_down,
                                            const uint32_t *counts, const uint32_t *offsets,
                                            const uint32_t *sorted_b, const uint32_t *sorted_k,
                                            float *moe_hb, float *moe_out_bk,
                                            kont_cu_moe_params_t p) {
    const uint32_t gxf = (p.F_exp   + KONT_CU_TILE_BN - 1u) / KONT_CU_TILE_BN;
    const uint32_t gxh = (p.H       + KONT_CU_TILE_BN - 1u) / KONT_CU_TILE_BN;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t e = 0u; e < p.E; ++e) {
        if (counts[e] == 0u) continue;
        uint32_t ey = (counts[e] + KONT_CU_TILE_BM - 1u) / KONT_CU_TILE_BM;
        for (uint32_t by = 0u; by < ey; ++by) {
            for (uint32_t bx = 0u; bx < gxf; ++bx) {
                blockIdx = dim3(bx, by, e); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_moe_grouped_fused_swiglu_9dt_0ulp(XB, W_gate, W_up, counts, offsets,
                                                          sorted_b, sorted_k, moe_hb, p);
            }
        }
        for (uint32_t by = 0u; by < ey; ++by) {
            for (uint32_t bx = 0u; bx < gxh; ++bx) {
                blockIdx = dim3(bx, by, e); threadIdx = dim3(0u, 0u, 0u);
                kont_cu_moe_grouped_down_9dt_0ulp(moe_hb, W_down, counts, offsets,
                                                  sorted_b, sorted_k, moe_out_bk, p);
            }
        }
    }
#else
    const uint32_t gy = (p.B * p.K + KONT_CU_TILE_BM - 1u) / KONT_CU_TILE_BM;
    kont_cu_moe_grouped_fused_swiglu_9dt_0ulp<<<dim3(gxf, gy, p.E),
                                                dim3(KONT_CU_TILE_BN, KONT_CU_TILE_BM, 1u), 0, stream>>>(
        XB, W_gate, W_up, counts, offsets, sorted_b, sorted_k, moe_hb, p);
    kont_cu_moe_grouped_down_9dt_0ulp<<<dim3(gxh, gy, p.E),
                                        dim3(KONT_CU_TILE_BN, KONT_CU_TILE_BM, 1u), 0, stream>>>(
        moe_hb, W_down, counts, offsets, sorted_b, sorted_k, moe_out_bk, p);
#endif
}

#include "cuda_mla_moe_fused.cuh"

#endif /* KONT_CUDA_FUSED_FRONTIER_CUH */
