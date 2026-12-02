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

/* =========================================================================
 * 5. Parallel Post-MultiProj MLA RoPE & Latent Norm/Scatter, Tiled MoE
 *    Router Select, and Cross-Layer Fused MoE Canonical Reduce + RMSNorm
 *    (`Kontinuum.Compute.ParallelAttentionAndFusion`)
 * ========================================================================= */

__global__ void kont_cu_mla_q_rope_inplace_0ulp(
    float *__restrict__ Q_buf,
    const uint32_t *__restrict__ pos_buf,
    uint32_t B, uint32_t n_heads, uint32_t d_nope, uint32_t d_rope,
    uint32_t rope_neox, float rope_theta)
{
    const uint32_t h = blockIdx.x, b = blockIdx.y;
    if (h >= n_heads || b >= B) return;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    const uint32_t lane = 0u, step = 1u;
#else
    const uint32_t lane = threadIdx.x, step = 32u;
#endif
    const uint32_t q_hd = d_nope + d_rope;
    const uint32_t pos = pos_buf[b];
    const uint32_t half_d = d_rope >> 1u;
    float *qh = Q_buf + ((size_t)b * n_heads + h) * q_hd;
    for (uint32_t j = lane; j < half_d; j += step) {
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

__global__ void kont_cu_mla_norm_rope_scatter_0ulp(
    const float *__restrict__ ckv_buf,
    const float *__restrict__ kv_norm,
    const float *__restrict__ kpe_buf,
    const uint32_t *__restrict__ pos_buf,
    const int32_t *__restrict__ page_table,
    uint8_t *__restrict__ slab_bytes,
    float *__restrict__ lat_buf,
    kont_cu_mla_params_t p)
{
    const uint32_t b = blockIdx.x;
    if (b >= p.B) return;
    const float *ckv = ckv_buf + (size_t)b * p.r_kv;
    const float *kpe = kpe_buf + (size_t)b * p.d_rope;
    float *lat       = lat_buf + (size_t)b * p.latent_dim;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sdata[KONT_CU_CORE_TG];
    for (uint32_t t = 0u; t < KONT_CU_CORE_TG; ++t) {
        float acc = 0.0f;
        for (uint32_t r = t; r < p.r_kv; r += KONT_CU_CORE_TG) {
            acc = __fadd_rn(acc, __fmul_rn(ckv[r], ckv[r]));
        }
        sdata[t] = acc;
    }
    for (uint32_t stride = KONT_CU_CORE_TG >> 1u; stride > 0u; stride >>= 1u) {
        for (uint32_t t = 0u; t < stride; ++t) sdata[t] = __fadd_rn(sdata[t], sdata[t + stride]);
    }
    const float inv = 1.0f / sqrtf(sdata[0] / (float)p.r_kv + p.rms_eps);
    for (uint32_t r = 0u; r < p.r_kv; ++r) lat[r] = __fmul_rn(__fmul_rn(ckv[r], inv), kv_norm[r]);
    const uint32_t tid = 0u, step = 1u;
#else
    __shared__ float sdata[KONT_CU_CORE_TG];
    const uint32_t tid = threadIdx.x, step = KONT_CU_CORE_TG;
    float partial = 0.0f;
    for (uint32_t r = tid; r < p.r_kv; r += KONT_CU_CORE_TG) {
        partial = __fadd_rn(partial, __fmul_rn(ckv[r], ckv[r]));
    }
    sdata[tid] = partial;
    __syncthreads();
    for (uint32_t stride = KONT_CU_CORE_TG >> 1u; stride > 0u; stride >>= 1u) {
        if (tid < stride) sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
        __syncthreads();
    }
    const float inv = 1.0f / sqrtf(sdata[0] / (float)p.r_kv + p.rms_eps);
    for (uint32_t r = tid; r < p.r_kv; r += KONT_CU_CORE_TG) {
        lat[r] = __fmul_rn(__fmul_rn(ckv[r], inv), kv_norm[r]);
    }
#endif
    const uint32_t pos = pos_buf[b];
    const uint32_t half_d = p.d_rope >> 1u;
    for (uint32_t j = tid; j < half_d; j += step) {
        float freq = 1.0f / powf(p.rope_theta, (2.0f * (float)j) / (float)p.d_rope);
        float ang  = (float)pos * freq;
        float cs = cosf(ang), sn = sinf(ang);
        uint32_t k0 = p.rope_neox ? j : (2u * j);
        uint32_t k1 = p.rope_neox ? (j + half_d) : (2u * j + 1u);
        float x0 = kpe[k0], x1 = kpe[k1];
        lat[p.r_kv + k0] = x0 * cs - x1 * sn;
        lat[p.r_kv + k1] = x0 * sn + x1 * cs;
    }
    __syncthreads();
    const int32_t bid = page_table[(size_t)b * p.max_blocks_per_seq + (pos / p.tokens_per_block)];
    const uint32_t sl = pos % p.tokens_per_block;
    const size_t layer_stride = (size_t)p.tokens_per_block * p.slot_bytes;
    uint8_t *sp = slab_bytes + (size_t)bid * p.block_bytes + (size_t)p.layer * layer_stride + (size_t)sl * p.slot_bytes;
    if (p.kv_dtype == 6u) {
        int8_t *qs = (int8_t *)sp;
        __half *sc = (__half *)(sp + p.latent_dim);
        uint32_t ng = p.latent_dim >> 5u;
        for (uint32_t g = tid; g < ng; g += step) {
            const float *src = lat + (size_t)g * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(src[i]);
                if (a > amax) amax = a;
            }
            float sc_f32 = (amax > 0.0f) ? (amax / 127.0f) : 0.0f;
            if (sc_f32 > 65504.0f) sc_f32 = 65504.0f;
            __half dh = __float2half(sc_f32);
            sc[g] = dh;
            float df = __half2float(dh);
            float inv_d = (df > 0.0f) ? (1.0f / df) : 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                int q = (int)lrintf(src[i] * inv_d);
                if (q > 127) q = 127;
                if (q < -127) q = -127;
                qs[(size_t)g * 32u + i] = (int8_t)q;
            }
        }
    } else if (p.kv_dtype == 1u) {
        __half *hp = (__half *)sp;
        for (uint32_t i = tid; i < p.latent_dim; i += step) hp[i] = __float2half(lat[i]);
    } else {
        float *fp = (float *)sp;
        for (uint32_t i = tid; i < p.latent_dim; i += step) fp[i] = lat[i];
    }
}

/* Activation + canonical tie-broken Top-K over tiled GEMM router logits in `probs_buf`. */
__global__ void kont_cu_moe_router_select_topk_0ulp(
    float *__restrict__ probs_buf,
    const float *__restrict__ W_bias,
    uint32_t *__restrict__ top_idx,
    float *__restrict__ top_w,
    float *__restrict__ sel_buf,
    uint8_t *__restrict__ used_buf,
    kont_cu_moe_params_t p)
{
    const uint32_t b = blockIdx.x;
    if (b >= p.B) return;
#if !defined(KONT_CUDA_CI_HOST_HARNESS)
    if (threadIdx.x != 0u) return;
#endif
    float   *probs = probs_buf + (size_t)b * p.E;
    float   *sels  = sel_buf   + (size_t)b * p.E;
    uint8_t *used  = used_buf  + (size_t)b * p.E;

    if (p.routing_kind == 1u) {
        for (uint32_t e = 0u; e < p.E; ++e) {
            float pr = 1.0f / (1.0f + expf(-probs[e]));
            probs[e] = pr;
            sels[e]  = __fadd_rn(pr, W_bias ? W_bias[e] : 0.0f);
            used[e]  = 0u;
        }
    } else {
        float max_r = -FLT_MAX;
        for (uint32_t e = 0u; e < p.E; ++e) {
            if (probs[e] > max_r) max_r = probs[e];
            used[e] = 0u;
        }
        float sum_r = 0.0f;
        for (uint32_t e = 0u; e < p.E; ++e) {
            probs[e] = expf(probs[e] - max_r);
            sum_r = __fadd_rn(sum_r, probs[e]);
        }
        float inv_r = 1.0f / sum_r;
        for (uint32_t e = 0u; e < p.E; ++e) {
            probs[e] = __fmul_rn(probs[e], inv_r);
            sels[e]  = probs[e];
        }
    }
    float top_sum = 0.0f;
    for (uint32_t k = 0u; k < p.K; ++k) {
        uint32_t best_e = 0u;
        float best_s = -FLT_MAX;
        bool found = false;
        for (uint32_t e = 0u; e < p.E; ++e) {
            if (used[e]) continue;
            float sc = sels[e];
            if (!found || sc > best_s || (sc == best_s && e < best_e)) {
                best_s = sc; best_e = e; found = true;
            }
        }
        used[best_e] = 1u;
        float w = probs[best_e];
        top_idx[(size_t)b * p.K + k] = best_e;
        top_w[(size_t)b * p.K + k]   = w;
        top_sum = __fadd_rn(top_sum, w);
    }
    if (p.norm_topk && top_sum > 0.0f) {
        float inv_t = 1.0f / top_sum;
        for (uint32_t k = 0u; k < p.K; ++k) {
            top_w[(size_t)b * p.K + k] = __fmul_rn(top_w[(size_t)b * p.K + k], inv_t);
        }
    }
}

/* Single-pass 256-thread Canonical Ascending Rank-Order MoE Residual Reduction
 * + Optional Shared-Expert Residual + Optional Cross-Layer Next RMSNorm (`1,024 B` SMEM).
 * Matches `kont_cu_rmsnorm_0ulp`'s exact 256-thread binary tree for literal `memcmp == 0`. */
__global__ void kont_cu_moe_canonical_reduce_rmsnorm_0ulp(
    const float *__restrict__ moe_out_bk,
    const float *__restrict__ top_w,
    const float *__restrict__ sh_out,
    float *__restrict__ X_inout,
    const float *__restrict__ next_rms_w,
    float *__restrict__ XB_out,
    uint32_t B, uint32_t H, uint32_t K, uint32_t F_sh, float rms_eps)
{
    const uint32_t b = blockIdx.x;
    if (b >= B) return;
    const size_t base = (size_t)b * H;
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    float sdata[KONT_CU_CORE_TG];
    for (uint32_t t = 0u; t < KONT_CU_CORE_TG; ++t) {
        float acc = 0.0f;
        for (uint32_t h = t; h < H; h += KONT_CU_CORE_TG) {
            float y = 0.0f;
            for (uint32_t k = 0u; k < K; ++k) {
                size_t bk = (size_t)b * K + k;
                y = __fadd_rn(y, __fmul_rn(top_w[bk], moe_out_bk[bk * H + h]));
            }
            if (F_sh > 0u && sh_out) y = __fadd_rn(y, sh_out[base + h]);
            float v = __fadd_rn(X_inout[base + h], y);
            X_inout[base + h] = v;
            if (next_rms_w && XB_out) acc = __fadd_rn(acc, __fmul_rn(v, v));
        }
        sdata[t] = acc;
    }
    if (next_rms_w && XB_out) {
        for (uint32_t stride = KONT_CU_CORE_TG >> 1u; stride > 0u; stride >>= 1u) {
            for (uint32_t t = 0u; t < stride; ++t) sdata[t] = __fadd_rn(sdata[t], sdata[t + stride]);
        }
        const float inv = 1.0f / sqrtf(sdata[0] / (float)H + rms_eps);
        for (uint32_t h = 0u; h < H; ++h) {
            XB_out[base + h] = __fmul_rn(__fmul_rn(X_inout[base + h], inv), next_rms_w[h]);
        }
    }
#else
    __shared__ float sdata[KONT_CU_CORE_TG];
    const uint32_t tid = threadIdx.x;
    float partial = 0.0f;
    for (uint32_t h = tid; h < H; h += KONT_CU_CORE_TG) {
        float y = 0.0f;
        for (uint32_t k = 0u; k < K; ++k) {
            size_t bk = (size_t)b * K + k;
            y = __fadd_rn(y, __fmul_rn(top_w[bk], moe_out_bk[bk * H + h]));
        }
        if (F_sh > 0u && sh_out) y = __fadd_rn(y, sh_out[base + h]);
        float v = __fadd_rn(X_inout[base + h], y);
        X_inout[base + h] = v;
        if (next_rms_w && XB_out) partial = __fadd_rn(partial, __fmul_rn(v, v));
    }
    if (next_rms_w && XB_out) {
        sdata[tid] = partial;
        __syncthreads();
        for (uint32_t stride = KONT_CU_CORE_TG >> 1u; stride > 0u; stride >>= 1u) {
            if (tid < stride) sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
            __syncthreads();
        }
        const float inv = 1.0f / sqrtf(sdata[0] / (float)H + rms_eps);
        for (uint32_t h = tid; h < H; h += KONT_CU_CORE_TG) {
            XB_out[base + h] = __fmul_rn(__fmul_rn(X_inout[base + h], inv), next_rms_w[h]);
        }
    }
#endif
}

static void cu_launch_mla_q_rope_inplace_0ulp(cudaStream_t stream, float *Q_buf,
                                              const uint32_t *pos_buf, uint32_t B,
                                              uint32_t n_heads, uint32_t d_nope, uint32_t d_rope,
                                              uint32_t rope_neox, float rope_theta) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t h = 0u; h < n_heads; ++h) {
            blockIdx = dim3(h, b, 0u); threadIdx = dim3(0u, 0u, 0u);
            kont_cu_mla_q_rope_inplace_0ulp(Q_buf, pos_buf, B, n_heads, d_nope, d_rope, rope_neox, rope_theta);
        }
    }
#else
    kont_cu_mla_q_rope_inplace_0ulp<<<dim3(n_heads, B, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        Q_buf, pos_buf, B, n_heads, d_nope, d_rope, rope_neox, rope_theta);
#endif
}

static void cu_launch_mla_norm_rope_scatter_0ulp(cudaStream_t stream,
                                                 const float *ckv_buf, const float *kv_norm,
                                                 const float *kpe_buf, const uint32_t *pos_buf,
                                                 const int32_t *page_table, uint8_t *slab_bytes,
                                                 float *lat_buf, kont_cu_mla_params_t p) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < p.B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_mla_norm_rope_scatter_0ulp(ckv_buf, kv_norm, kpe_buf, pos_buf, page_table, slab_bytes, lat_buf, p);
    }
#else
    kont_cu_mla_norm_rope_scatter_0ulp<<<dim3(p.B, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
        ckv_buf, kv_norm, kpe_buf, pos_buf, page_table, slab_bytes, lat_buf, p);
#endif
}

static void cu_launch_moe_router_select_topk_0ulp(cudaStream_t stream,
                                                  float *probs_buf, const float *W_bias,
                                                  uint32_t *top_idx, float *top_w,
                                                  float *sel_buf, uint8_t *used_buf,
                                                  kont_cu_moe_params_t p) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < p.B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_moe_router_select_topk_0ulp(probs_buf, W_bias, top_idx, top_w, sel_buf, used_buf, p);
    }
#else
    kont_cu_moe_router_select_topk_0ulp<<<dim3(p.B, 1u, 1u), dim3(32u, 1u, 1u), 0, stream>>>(
        probs_buf, W_bias, top_idx, top_w, sel_buf, used_buf, p);
#endif
}

static void cu_launch_moe_canonical_reduce_rmsnorm_0ulp(cudaStream_t stream,
                                                        const float *moe_out_bk, const float *top_w,
                                                        const float *sh_out, float *X_inout,
                                                        const float *next_rms_w, float *XB_out,
                                                        uint32_t B, uint32_t H, uint32_t K,
                                                        uint32_t F_sh, float rms_eps) {
#if defined(KONT_CUDA_CI_HOST_HARNESS)
    (void)stream;
    for (uint32_t b = 0u; b < B; ++b) {
        blockIdx = dim3(b, 0u, 0u); threadIdx = dim3(0u, 0u, 0u);
        kont_cu_moe_canonical_reduce_rmsnorm_0ulp(moe_out_bk, top_w, sh_out, X_inout,
                                                  next_rms_w, XB_out, B, H, K, F_sh, rms_eps);
    }
#else
    kont_cu_moe_canonical_reduce_rmsnorm_0ulp<<<dim3(B, 1u, 1u), dim3(KONT_CU_CORE_TG, 1u, 1u), 0, stream>>>(
        moe_out_bk, top_w, sh_out, X_inout, next_rms_w, XB_out, B, H, K, F_sh, rms_eps);
#endif
}

#endif /* KONT_CUDA_FUSED_FRONTIER_CUH */
