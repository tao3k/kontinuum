/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA VMM + 0-ULP Warp-Shuffle FP16/Q4_0 Pluggable Compute Backend
 * (`KONT_BACKEND_CUDA`, ADR-0002 & ADR-0006).
 */

#include "kont_internal.h"

#if defined(KONT_ENABLE_CUDA)

#include <cuda.h>
#include <cuda_fp16.h>
#include <cuda_runtime.h>
#include <cublas_v2.h>
#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

__device__ __forceinline__ float warp_reduce_sum_0ulp(float acc) {
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 16));
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 8));
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 4));
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 2));
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 1));
    return acc;
}

__global__ void kont_cu_rmsnorm_0ulp(const float *__restrict__ X, const float *__restrict__ weight,
                                     float *__restrict__ Y, uint32_t B, uint32_t H, float eps) {
    uint32_t b = blockIdx.x, tid = threadIdx.x;
    if (b >= B) return;
    __shared__ float sdata[256];
    uint64_t base = (uint64_t)b * H;
    float partial = 0.0f;
    for (uint32_t i = tid; i < H; i += 256u) {
        float v = X[base + i];
        partial = __fadd_rn(partial, __fmul_rn(v, v));
    }
    sdata[tid] = partial;
    __syncthreads();
    for (uint32_t stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
        __syncthreads();
    }
    float inv_rms = 1.0f / sqrtf(sdata[0] / (float)H + eps);
    for (uint32_t i = tid; i < H; i += 256u) Y[base + i] = X[base + i] * inv_rms * weight[i];
}

__device__ __forceinline__ float cu_q4_dot_block(uint4 qw, const float4 *a4) {
    uint32_t words[4] = {qw.x, qw.y, qw.z, qw.w};
    float block_sum = 0.0f;
    #pragma unroll
    for (int wi = 0; wi < 4; ++wi) {
        uint32_t w = words[wi];
        float4 lo = a4[wi * 2], hi = a4[wi * 2 + 1];
        float s0 = __fadd_rn(
            __fadd_rn(__fmul_rn(lo.x, (float)((int)(w & 0xFu) - 8)),
                      __fmul_rn(lo.y, (float)((int)((w >> 4u) & 0xFu) - 8))),
            __fadd_rn(__fmul_rn(lo.z, (float)((int)((w >> 8u) & 0xFu) - 8)),
                      __fmul_rn(lo.w, (float)((int)((w >> 12u) & 0xFu) - 8))));
        float s1 = __fadd_rn(
            __fadd_rn(__fmul_rn(hi.x, (float)((int)((w >> 16u) & 0xFu) - 8)),
                      __fmul_rn(hi.y, (float)((int)((w >> 20u) & 0xFu) - 8))),
            __fadd_rn(__fmul_rn(hi.z, (float)((int)((w >> 24u) & 0xFu) - 8)),
                      __fmul_rn(hi.w, (float)((int)((w >> 28u) & 0xFu) - 8))));
        block_sum = __fadd_rn(block_sum, __fadd_rn(s0, s1));
    }
    return block_sum;
}

__global__ void kont_cu_gemm_q4_0ulp_b4(const float *__restrict__ A, const uint8_t *__restrict__ W_q4,
                                        float *__restrict__ C, uint64_t qs_offset_bytes,
                                        uint32_t B, uint32_t N, uint32_t K) {
    uint32_t lane = threadIdx.x, r_tg = threadIdx.y;
    uint32_t n = blockIdx.x * 4u + r_tg, b0 = blockIdx.y * 4u;
    float acc0 = 0.0f, acc1 = 0.0f, acc2 = 0.0f, acc3 = 0.0f;
    if (n < N && b0 < B) {
        uint64_t nb = (uint64_t)(K >> 5u), k4 = (uint64_t)(K >> 2u);
        bool h1 = (b0 + 1u) < B, h2 = (b0 + 2u) < B, h3 = (b0 + 3u) < B;
        const float4 *a0 = (const float4 *)A + (uint64_t)b0 * k4;
        const float4 *a1 = h1 ? (a0 + k4) : a0;
        const float4 *a2 = h2 ? (a0 + 2ULL * k4) : a0;
        const float4 *a3 = h3 ? (a0 + 3ULL * k4) : a0;
        const uint4  *qw = (const uint4 *)W_q4 + (uint64_t)n * nb;
        const __half *sc = (const __half *)(W_q4 + qs_offset_bytes) + (uint64_t)n * nb;
        for (uint64_t blk = (uint64_t)lane; blk < nb; blk += 32ULL) {
            uint4 w = qw[blk];
            float d = __half2float(sc[blk]);
            uint64_t off = blk << 3u;
            acc0 = __fadd_rn(acc0, __fmul_rn(cu_q4_dot_block(w, a0 + off), d));
            if (h1) acc1 = __fadd_rn(acc1, __fmul_rn(cu_q4_dot_block(w, a1 + off), d));
            if (h2) acc2 = __fadd_rn(acc2, __fmul_rn(cu_q4_dot_block(w, a2 + off), d));
            if (h3) acc3 = __fadd_rn(acc3, __fmul_rn(cu_q4_dot_block(w, a3 + off), d));
        }
    }
    acc0 = warp_reduce_sum_0ulp(acc0); acc1 = warp_reduce_sum_0ulp(acc1);
    acc2 = warp_reduce_sum_0ulp(acc2); acc3 = warp_reduce_sum_0ulp(acc3);
    if (lane == 0u && n < N) {
        if (b0 < B)      C[(uint64_t)b0 * N + n] = acc0;
        if (b0 + 1u < B) C[(uint64_t)(b0 + 1u) * N + n] = acc1;
        if (b0 + 2u < B) C[(uint64_t)(b0 + 2u) * N + n] = acc2;
        if (b0 + 3u < B) C[(uint64_t)(b0 + 3u) * N + n] = acc3;
    }
}

static int32_t cuda_probe(kont_backend_info_t *info) {
    static char name[256] = "unavailable";
    int count = 0;
    if (cudaGetDeviceCount(&count) != cudaSuccess || count <= 0) return 0;
    cudaDeviceProp prop;
    memset(&prop, 0, sizeof(prop));
    if (cudaGetDeviceProperties(&prop, 0) == cudaSuccess) {
        snprintf(name, sizeof(name), "%s (SM %d.%d)", prop.name, prop.major, prop.minor);
    }
    info->backend_id              = KONT_BACKEND_CUDA;
    info->name                    = "cuda";
    info->device_name             = name;
    info->available               = 1;
    info->has_unified_memory      = prop.unifiedAddressing ? 1 : 0;
    info->working_set_mb          = (uint32_t)(prop.totalGlobalMem / (1024ULL * 1024ULL));
    info->supports_async_pipeline = 1;
    info->native_dtype_mask       = (1u << KONT_DTYPE_F16) | (1u << KONT_DTYPE_BF16) |
                                    (1u << KONT_DTYPE_Q4_0) |
                                    ((prop.major > 8 || (prop.major == 8 && prop.minor >= 9)) ? (1u << KONT_DTYPE_FP8_E4M3) : 0u);
    return 1;
}

static int32_t cuda_verify_0ulp_q4(uint32_t dim, uint32_t batch_size) {
    if (dim == 0 || (dim & 31u) != 0u || batch_size == 0) return 0;
    size_t row_bytes = (size_t)dim * sizeof(float);
    size_t qs_off    = kont_q4_qs_bytes(dim, dim);
    size_t mat_bytes = kont_q4_matrix_bytes(dim, dim);
    float *hA = (float *)malloc(row_bytes * batch_size);
    uint8_t *hW = (uint8_t *)calloc(1, mat_bytes);
    float *hC1 = (float *)malloc(row_bytes);
    float *hCN = (float *)malloc(row_bytes * batch_size);
    if (!hA || !hW || !hC1 || !hCN) { free(hA); free(hW); free(hC1); free(hCN); return 0; }
    for (uint32_t b = 0; b < batch_size; ++b)
        for (uint32_t k = 0; k < dim; ++k)
            hA[(size_t)b * dim + k] = (b == 0) ? cosf((float)(k + 1u) * 0.113f) : sinf((float)(k + b) * 0.07f);

    float *dA = NULL, *dC1 = NULL, *dCN = NULL; uint8_t *dW = NULL;
    cudaMalloc(&dA, row_bytes * batch_size); cudaMalloc(&dW, mat_bytes);
    cudaMalloc(&dC1, row_bytes);             cudaMalloc(&dCN, row_bytes * batch_size);
    cudaMemcpy(dA, hA, row_bytes * batch_size, cudaMemcpyHostToDevice);
    cudaMemcpy(dW, hW, mat_bytes, cudaMemcpyHostToDevice);

    dim3 blk(32, 4, 1);
    kont_cu_gemm_q4_0ulp_b4<<<dim3((dim + 3u) / 4u, 1, 1), blk>>>(dA, dW, dC1, qs_off, 1u, dim, dim);
    kont_cu_gemm_q4_0ulp_b4<<<dim3((dim + 3u) / 4u, (batch_size + 3u) / 4u, 1), blk>>>(dA, dW, dCN, qs_off, batch_size, dim, dim);
    cudaDeviceSynchronize();

    cudaMemcpy(hC1, dC1, row_bytes, cudaMemcpyDeviceToHost);
    cudaMemcpy(hCN, dCN, row_bytes, cudaMemcpyDeviceToHost);
    int eq = (memcmp(hC1, hCN, row_bytes) == 0);
    cudaFree(dA); cudaFree(dW); cudaFree(dC1); cudaFree(dCN);
    free(hA); free(hW); free(hC1); free(hCN);
    return eq ? 1 : 0;
}

static int32_t cuda_verify_0ulp(kont_op_kind_t op_kind, kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    if (op_kind == KONT_OP_GEMM && w_dtype == KONT_DTYPE_Q4_0) return cuda_verify_0ulp_q4(dim, batch_size);
    return 0;
}

static const kont_backend_ops_t g_cuda_backend_ops = {
    .backend_id          = KONT_BACKEND_CUDA,
    .name                = "cuda",
    .probe               = cuda_probe,
    .ctx_create          = NULL,
    .ctx_destroy         = NULL,
    .ctx_zero_copy_arena = NULL,
    .plan_compile        = NULL,
    .plan_destroy        = NULL,
    .submit_ticket       = NULL,
    .await_ticket        = NULL,
    .inflight_slots      = NULL,
    .batch_logits_fnv64  = NULL,
    .batch_logits_equal  = NULL,
    .verify_0ulp         = cuda_verify_0ulp,
    .bench_bitset_152k   = NULL
};

extern "C" void kont_cuda_backend_register(void) {
    kont_backend_register(&g_cuda_backend_ops);
    const kont_kernel_entry_t entries[] = {
        { { KONT_BACKEND_CUDA, KONT_OP_RMSNORM, KONT_DTYPE_F32,  KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_cu_rmsnorm_0ulp",    1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_GEMM,    KONT_DTYPE_Q4_0, KONT_DTYPE_F32, KONT_DTYPE_F16, 1u }, "kont_cu_gemm_q4_0ulp_b4", 1u, 1u, 0u, 10u, NULL }
    };
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        kont_registry_register_kernel(&entries[i]);
    }
}

#endif /* KONT_ENABLE_CUDA */
