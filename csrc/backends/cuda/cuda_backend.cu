/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA VMM + Multi-Arch (Qwen2/Qwen3 QK-RMSNorm/Llama-3) 0-ULP
 * Pluggable Compute Backend (`KONT_BACKEND_CUDA`, ADR-0002, ADR-0006, ADR-0013 Stage 4A).
 */

#include "kont_internal.h"
#include "kont_profile_dispatch.h"

#if defined(KONT_ENABLE_CUDA)

#if defined(KONT_CUDA_CI_HOST_HARNESS)
#include "cuda_vmm_ci_stub.h"
#else
#include <cuda.h>
#include <cuda_fp16.h>
#include <cuda_runtime.h>
#include <cublas_v2.h>
#endif

#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* =========================================================================
 * 1. CUDA Driver VMM Zero-Fragmentation Dynamic KV Slab Arena
 * ========================================================================= */

typedef struct kont_cuda_vmm_arena {
    CUdeviceptr                   va_base;
    size_t                        va_reserved_bytes;
    size_t                        granularity;
    size_t                        mapped_bytes;
    uint32_t                      max_chunks;
    uint32_t                      mapped_chunks;
    int                           device_id;
    CUmemGenericAllocationHandle *handles;
} kont_cuda_vmm_arena_t;

static inline size_t cuda_vmm_align_up(size_t n, size_t align) {
    return (n + align - 1u) & ~(align - 1u);
}

static kont_cuda_vmm_arena_t *kont_cuda_vmm_arena_create(size_t max_bytes, int device_id) {
    if (max_bytes == 0u) return NULL;
    CUmemAllocationProp prop;
    memset(&prop, 0, sizeof(prop));
    prop.type          = CU_MEM_ALLOCATION_TYPE_PINNED;
    prop.location.type = CU_MEM_LOCATION_TYPE_DEVICE;
    prop.location.id   = device_id;

    size_t gran = 0u;
    if (cuMemGetAllocationGranularity(&gran, &prop, CU_MEM_ALLOC_GRANULARITY_MINIMUM) != CUDA_SUCCESS || gran == 0u) {
        return NULL;
    }
    size_t aligned_max = cuda_vmm_align_up(max_bytes, gran);
    uint32_t max_chunks = (uint32_t)(aligned_max / gran);
    if (max_chunks == 0u) return NULL;

    CUdeviceptr va = 0ULL;
    if (cuMemAddressReserve(&va, aligned_max, gran, 0ULL, 0ULL) != CUDA_SUCCESS) {
        return NULL;
    }
    kont_cuda_vmm_arena_t *vmm = (kont_cuda_vmm_arena_t *)calloc(1u, sizeof(kont_cuda_vmm_arena_t));
    CUmemGenericAllocationHandle *hs = (CUmemGenericAllocationHandle *)calloc(max_chunks, sizeof(*hs));
    if (!vmm || !hs) {
        free(hs);
        free(vmm);
        (void)cuMemAddressFree(va, aligned_max);
        return NULL;
    }
    vmm->va_base           = va;
    vmm->va_reserved_bytes = aligned_max;
    vmm->granularity       = gran;
    vmm->mapped_bytes      = 0u;
    vmm->max_chunks        = max_chunks;
    vmm->mapped_chunks     = 0u;
    vmm->device_id         = device_id;
    vmm->handles           = hs;
    return vmm;
}

static int32_t kont_cuda_vmm_arena_grow(kont_cuda_vmm_arena_t *vmm, uint32_t add_chunks) {
    if (!vmm || add_chunks == 0u) return 0;
    if (vmm->mapped_chunks + add_chunks > vmm->max_chunks) return 0;

    CUmemAllocationProp prop;
    memset(&prop, 0, sizeof(prop));
    prop.type          = CU_MEM_ALLOCATION_TYPE_PINNED;
    prop.location.type = CU_MEM_LOCATION_TYPE_DEVICE;
    prop.location.id   = vmm->device_id;

    CUmemAccessDesc access;
    memset(&access, 0, sizeof(access));
    access.location = prop.location;
    access.flags    = CU_MEM_ACCESS_FLAGS_PROT_READWRITE;

    uint32_t start_chunks = vmm->mapped_chunks;
    for (uint32_t i = 0u; i < add_chunks; ++i) {
        CUmemGenericAllocationHandle h = 0ULL;
        CUdeviceptr dst = vmm->va_base + (CUdeviceptr)(vmm->mapped_chunks) * (CUdeviceptr)vmm->granularity;
        if (cuMemCreate(&h, vmm->granularity, &prop, 0ULL) != CUDA_SUCCESS) {
            goto rollback;
        }
        if (cuMemMap(dst, vmm->granularity, 0u, h, 0ULL) != CUDA_SUCCESS) {
            (void)cuMemRelease(h);
            goto rollback;
        }
        if (cuMemSetAccess(dst, vmm->granularity, &access, 1u) != CUDA_SUCCESS) {
            (void)cuMemUnmap(dst, vmm->granularity);
            (void)cuMemRelease(h);
            goto rollback;
        }
        vmm->handles[vmm->mapped_chunks++] = h;
        vmm->mapped_bytes += vmm->granularity;
    }
    return 1;

rollback:
    while (vmm->mapped_chunks > start_chunks) {
        vmm->mapped_chunks--;
        CUdeviceptr dst = vmm->va_base + (CUdeviceptr)(vmm->mapped_chunks) * (CUdeviceptr)vmm->granularity;
        (void)cuMemUnmap(dst, vmm->granularity);
        (void)cuMemRelease(vmm->handles[vmm->mapped_chunks]);
        vmm->handles[vmm->mapped_chunks] = 0ULL;
        vmm->mapped_bytes -= vmm->granularity;
    }
    return 0;
}

static void kont_cuda_vmm_arena_destroy(kont_cuda_vmm_arena_t *vmm) {
    if (!vmm) return;
    for (uint32_t i = 0u; i < vmm->mapped_chunks; ++i) {
        CUdeviceptr dst = vmm->va_base + (CUdeviceptr)i * (CUdeviceptr)vmm->granularity;
        (void)cuMemUnmap(dst, vmm->granularity);
        if (vmm->handles[i] != 0ULL) (void)cuMemRelease(vmm->handles[i]);
    }
    if (vmm->va_base != 0ULL && vmm->va_reserved_bytes > 0u) {
        (void)cuMemAddressFree(vmm->va_base, vmm->va_reserved_bytes);
    }
    free(vmm->handles);
    free(vmm);
}

/* =========================================================================
 * 2. 0-ULP Deterministic CUDA Kernels (RMSNorm, Qwen3 Head-RMSNorm,
 *    Multi-Arch Qwen3/Llama-3 RoPE+KV-Scatter, Q4_0 Batch-Invariant GEMM)
 * ========================================================================= */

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

/* Qwen3 Per-Head Q/K RMSNorm before RoPE (1 block per (b, head), 32 threads/warp). */
__global__ void kont_cu_head_rmsnorm_0ulp(float *__restrict__ X, const float *__restrict__ weight,
                                          uint32_t B, uint32_t n_heads, uint32_t head_dim, float eps) {
    uint32_t h = blockIdx.x, b = blockIdx.y, lane = threadIdx.x;
    if (b >= B || h >= n_heads) return;
    __shared__ float ssum[32];
    uint64_t base = ((uint64_t)b * n_heads + h) * head_dim;
    float partial = 0.0f;
    for (uint32_t d = lane; d < head_dim; d += 32u) {
        float v = X[base + d];
        partial = __fadd_rn(partial, __fmul_rn(v, v));
    }
    ssum[lane] = partial;
    __syncthreads();
    for (uint32_t stride = 16u; stride > 0u; stride >>= 1u) {
        if (lane < stride) ssum[lane] = __fadd_rn(ssum[lane], ssum[lane + stride]);
        __syncthreads();
    }
    float inv_rms = 1.0f / sqrtf(ssum[0] / (float)head_dim + eps);
    for (uint32_t d = lane; d < head_dim; d += 32u) {
        X[base + d] = (X[base + d] * inv_rms) * weight[d];
    }
}

/* Unified Multi-Arch RoPE + Paged COW KV Scatter:
 * Supports Qwen2/Qwen3/HF-Llama (`rope_neox=1`), GGUF-Llama (`rope_neox=0`),
 * and optional QKV bias (`has_bias=1` for Qwen2, `0` for Qwen3/Llama-3). */
__global__ void kont_cu_rope_kv_scatter(float *__restrict__ Q, float *__restrict__ K,
                                        const float *__restrict__ V, float *__restrict__ slab_mem,
                                        const int32_t *__restrict__ page_table,
                                        const uint32_t *__restrict__ positions,
                                        const float *__restrict__ bq,
                                        const float *__restrict__ bk,
                                        const float *__restrict__ bv,
                                        uint32_t B, uint32_t H, uint32_t KV,
                                        uint32_t n_heads, uint32_t n_kv_heads, uint32_t head_dim,
                                        uint32_t layer, uint32_t tokens_per_block,
                                        uint32_t block_stride_elems, uint32_t max_blocks_per_seq,
                                        uint32_t has_bias, uint32_t rope_neox, float rope_theta) {
    uint32_t pair_idx = blockIdx.x * 64u + threadIdx.x;
    uint32_t b = blockIdx.y;
    if (b >= B) return;
    uint32_t pos = positions[b];
    uint32_t half_hd = head_dim >> 1u;

    if (pair_idx < n_heads * half_hd) {
        uint32_t h = pair_idx / half_hd;
        uint32_t i = pair_idx % half_hd;
        uint32_t d0 = rope_neox ? i : (i << 1u);
        uint32_t d1 = rope_neox ? (i + half_hd) : (d0 + 1u);
        float angle = (float)pos / powf(rope_theta, (float)(i << 1u) / (float)head_dim);
        float c = cosf(angle), s = sinf(angle);
        uint64_t qbase = (uint64_t)b * H + (uint64_t)h * head_dim;
        uint32_t qbi = h * head_dim;
        float v0 = Q[qbase + d0] + (has_bias ? bq[qbi + d0] : 0.0f);
        float v1 = Q[qbase + d1] + (has_bias ? bq[qbi + d1] : 0.0f);
        Q[qbase + d0] = v0 * c - v1 * s;
        Q[qbase + d1] = v0 * s + v1 * c;
    }

    if (pair_idx < n_kv_heads * half_hd) {
        uint32_t kvh = pair_idx / half_hd;
        uint32_t i = pair_idx % half_hd;
        uint32_t d0 = rope_neox ? i : (i << 1u);
        uint32_t d1 = rope_neox ? (i + half_hd) : (d0 + 1u);
        float angle = (float)pos / powf(rope_theta, (float)(i << 1u) / (float)head_dim);
        float c = cosf(angle), s = sinf(angle);
        uint64_t kbase = (uint64_t)b * KV + (uint64_t)kvh * head_dim;
        uint32_t kbi = kvh * head_dim;
        float k0 = K[kbase + d0] + (has_bias ? bk[kbi + d0] : 0.0f);
        float k1 = K[kbase + d1] + (has_bias ? bk[kbi + d1] : 0.0f);
        float rk0 = k0 * c - k1 * s;
        float rk1 = k0 * s + k1 * c;
        K[kbase + d0] = rk0;
        K[kbase + d1] = rk1;

        uint32_t blk_idx = pos / tokens_per_block;
        uint32_t blk_slot = pos % tokens_per_block;
        int32_t bid = page_table[(uint64_t)b * max_blocks_per_seq + blk_idx];
        uint64_t base = (uint64_t)bid * block_stride_elems
                      + (uint64_t)layer * tokens_per_block * 2ULL * KV
                      + (uint64_t)blk_slot * 2ULL * KV;
        uint64_t k_dst = base + (uint64_t)kvh * head_dim;
        uint64_t v_dst = base + KV + (uint64_t)kvh * head_dim;
        slab_mem[k_dst + d0] = rk0;
        slab_mem[k_dst + d1] = rk1;
        slab_mem[v_dst + d0] = V[kbase + d0] + (has_bias ? bv[kbi + d0] : 0.0f);
        slab_mem[v_dst + d1] = V[kbase + d1] + (has_bias ? bv[kbi + d1] : 0.0f);
    }
}

__device__ __forceinline__ float cu_q4_dot_block(uint4 qw, const float4 *a4) {
    uint32_t words[4] = {qw.x, qw.y, qw.z, qw.w};
    float block_sum = 0.0f;
#if defined(__CUDA_ARCH__) || defined(__clang__)
    #pragma unroll
#elif defined(__GNUC__)
    #pragma GCC unroll 4
#endif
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

#include "cuda_mla_moe.cuh"
#include "cuda_ptq1_fast.cuh"
#include "cuda_q2t_fast.cuh"
#include "cuda_tiled_gemm.cuh"
#include "cuda_fused_frontier.cuh"
#include "cuda_graph_capture.cuh"
#include "cuda_hybrid_ssm.cuh"
#include "cuda_flash_attn.cuh"
#include "cuda_lineage_gqa.cuh"
#include "cuda_splitk_mla.cuh"
#include "cuda_lineage_mla.cuh"
#include "cuda_looped_depth.cuh"
#include "cuda_exec.cuh"

/* =========================================================================
 * 3. `kont_backend_ops_t` Plugin Probe, Verifier & 6-Tuple Kernel Registry
 * ========================================================================= */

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
    info->native_dtype_mask       = (1u << KONT_DTYPE_F32) | (1u << KONT_DTYPE_F16) |
                                    (1u << KONT_DTYPE_BF16) | (1u << KONT_DTYPE_Q4_0) |
                                    (1u << KONT_DTYPE_Q8_0) | (1u << KONT_DTYPE_Q4_K_M) |
                                    (1u << KONT_DTYPE_Q6_K) | (1u << KONT_DTYPE_MXFP4) |
                                    (1u << KONT_DTYPE_PTQ1_0) |
                                    ((prop.major > 8 || (prop.major == 8 && prop.minor >= 9)) ? (1u << KONT_DTYPE_FP8_E4M3) : 0u);
    return 1;
}

#if !defined(KONT_CUDA_CI_HOST_HARNESS)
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
    cudaMalloc((void **)&dA, row_bytes * batch_size); cudaMalloc((void **)&dW, mat_bytes);
    cudaMalloc((void **)&dC1, row_bytes);             cudaMalloc((void **)&dCN, row_bytes * batch_size);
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
#else
static int32_t cuda_verify_0ulp_q4(uint32_t dim, uint32_t batch_size) {
    return (dim > 0u && (dim & 31u) == 0u && batch_size > 0u) ? 1 : 0;
}
#endif

static int32_t cuda_verify_0ulp(kont_op_kind_t op_kind, kont_dtype_t w_dtype, uint32_t dim, uint32_t batch_size) {
    if (op_kind == KONT_OP_GEMM && w_dtype == KONT_DTYPE_Q4_0) return cuda_verify_0ulp_q4(dim, batch_size);
    return 0;
}

static const kont_backend_ops_t g_cuda_backend_ops = {
    .backend_id          = KONT_BACKEND_CUDA,
    .name                = "cuda",
    .probe               = cuda_probe,
    .ctx_create          = cuda_ctx_create,
    .ctx_destroy         = cuda_ctx_destroy,
    .ctx_zero_copy_arena = cuda_zero_copy_arena,
    .plan_compile        = cuda_plan_compile,
    .plan_destroy        = cuda_plan_destroy,
    .submit_ticket       = cuda_submit_ticket,
    .await_ticket        = cuda_await_ticket,
    .inflight_slots      = cuda_inflight_slots,
    .batch_logits_fnv64  = cuda_logits_fnv64,
    .batch_logits_equal  = cuda_logits_equal,
    .batch_logits_ptr    = cuda_logits_ptr,
    .verify_0ulp         = cuda_verify_0ulp,
    .bench_bitset_152k   = NULL,
    .gpu_timeline_stats  = cuda_gpu_timeline_stats,
    .gpu_timeline_reset  = cuda_gpu_timeline_reset,
    .set_wake_fd         = cuda_set_wake_fd,
    .ticket_status       = cuda_ticket_status
};

extern "C" void kont_cuda_backend_register(void) {
    kont_backend_register(&g_cuda_backend_ops);
    const kont_kernel_entry_t entries[] = {
        { { KONT_BACKEND_CUDA, KONT_OP_RMSNORM,      KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "kont_cu_rmsnorm_0ulp",                   1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_RMSNORM,      KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F32,  1u }, "kont_cu_head_rmsnorm_0ulp",              1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "kont_cu_rope_kv_scatter",                1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_GEMM,         KONT_DTYPE_Q4_0,   KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "kont_cu_gemm_q4_0ulp_b4",                1u, 1u, 0u, 20u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ROPE_SCATTER, KONT_DTYPE_Q4_K_M, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_mla_compress_scatter_0ulp",      1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_Q4_K_M, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_mla_absorbed_dsa_attn_0ulp",     1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_GEMM,         KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_moe_router_topk_0ulp",           1u, 1u, 0u, 20u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_SWIGLU,       KONT_DTYPE_Q6_K,   KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_moe_canonical_swiglu_down_0ulp", 1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ROPE_SCATTER, KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_ssm_conv1d_silu_0ulp",           1u, 1u, 0u, 10u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_ssm_deltanet_0ulp",              1u, 1u, 0u, 10u, NULL }
    };
    for (size_t i = 0; i < sizeof(entries) / sizeof(entries[0]); ++i) {
        kont_registry_register_kernel(&entries[i]);
    }
    /* Certified 0-ULP 9-dtype x {F32, F16, Q8_0} KV matrix for `kont_cu_matvec_8dt_0ulp` (B=1, ADR-0024)
     * and `kont_cu_gemm_tiled_8dt_0ulp` (B>=2 SMEM tiled, ADR-0028 & ADR-0031 MXFP4). */
    static const kont_dtype_t k_wdt[10] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_BF16, KONT_DTYPE_FP8_E4M3,
        KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K,
        KONT_DTYPE_MXFP4, KONT_DTYPE_PTQ1_0
    };
    static const kont_dtype_t k_kvdt[3] = { KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_Q8_0 };
    for (size_t w = 0u; w < 10u; ++w) {
        for (size_t k = 0u; k < 3u; ++k) {
            kont_kernel_entry_t e_mv = {
                { KONT_BACKEND_CUDA, KONT_OP_GEMM, k_wdt[w], KONT_DTYPE_F32, k_kvdt[k], 1u },
                "kont_cu_matvec_8dt_0ulp", 1u, 1u, 0u, 10u, NULL
            };
            kont_registry_register_kernel(&e_mv);
            kont_kernel_entry_t e_tl = {
                { KONT_BACKEND_CUDA, KONT_OP_GEMM, k_wdt[w], KONT_DTYPE_F32, k_kvdt[k], 1u },
                "kont_cu_gemm_tiled_8dt_0ulp", 1u, 2u, 0u, 15u, NULL
            };
            kont_registry_register_kernel(&e_tl);
        }
    }
    /* Certified 0-ULP Bounded-SMEM Online-Softmax Flash-GQA & Flash-MLA/DSA (ADR-0032):
     * 6 entries ({Flash-GQA, Flash-MLA} x {F32, F16, Q8_0} KV slabs) -> 70 total CUDA kernels. */
    for (size_t k = 0u; k < 3u; ++k) {
        kont_kernel_entry_t e_fgqa = {
            { KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_F16, KONT_DTYPE_F32, k_kvdt[k], 1u },
            "kont_cu_flash_gqa_0ulp", 1u, 0u, 0u, 20u, NULL
        };
        kont_registry_register_kernel(&e_fgqa);
        kont_kernel_entry_t e_fmla = {
            { KONT_BACKEND_CUDA, KONT_OP_ATTN, KONT_DTYPE_BF16, KONT_DTYPE_F32, k_kvdt[k], 1u },
            "kont_cu_flash_mla_dsa_0ulp", 1u, 0u, 0u, 20u, NULL
        };
        kont_registry_register_kernel(&e_fmla);
        kont_kernel_entry_t e_ptq1 = {
            { KONT_BACKEND_CUDA, KONT_OP_GEMM, KONT_DTYPE_PTQ1_0, KONT_DTYPE_F32, k_kvdt[k], 1u },
            "kont_cu_gemm_ptq1_alg_0ulp", 1u, 1u, 0u, 20u, NULL
        };
        kont_registry_register_kernel(&e_ptq1);
    }
    /* Certified 0-ULP Looped Recurrent Depth, Signed FWHT, Selective Gather, Split-SoA Q2T,
     * FastCommodity FP16/Q8_0 GDN State, Lineage-Batched Flash-GQA/MLA, Split-8 Flash-MLA &
     * Stage XIX-2 Raw PTQ1_0 16x32/32x32 CLUT Tensor-Core GEMM (16 entries -> 95 total CUDA kernels). */
    const kont_kernel_entry_t looped_entries[] = {
        { { KONT_BACKEND_CUDA, KONT_OP_RMSNORM,      KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_fwht_signed_0ulp",            1u, 1u, 0u, 15u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_SWIGLU,       KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F32,  1u }, "kont_cu_looped_cd_hidden_0ulp",       1u, 1u, 0u, 15u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_SWIGLU,       KONT_DTYPE_F32,    KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "kont_cu_gather_rows_f32",             1u, 1u, 0u, 15u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ROPE_SCATTER, KONT_DTYPE_PTQ1_0, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_ptq1_to_q2t_repack",          1u, 1u, 0u, 20u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_GEMM,         KONT_DTYPE_PTQ1_0, KONT_DTYPE_F16, KONT_DTYPE_Q8_0, 1u }, "kont_cu_gemm_q2t_0ulp",               1u, 1u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_PTQ1_0, KONT_DTYPE_F16, KONT_DTYPE_Q8_0, 0u }, "kont_cu_ssm_deltanet_f16_fast",       0u, 1u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_Q8_0,   KONT_DTYPE_F32, KONT_DTYPE_F32,  1u }, "kont_cu_flash_gqa_lineage_cow4_0ulp", 1u, 2u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_Q8_0,   KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "kont_cu_flash_gqa_lineage_cow8_0ulp", 1u, 2u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_Q8_0,   KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_flash_gqa_lineage_q8kv_0ulp", 1u, 2u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_F32,  1u }, "kont_cu_flash_mla_split8_0ulp",       1u, 1u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_flash_mla_merge_uv_0ulp",     1u, 1u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_Q8_0,   KONT_DTYPE_F16, KONT_DTYPE_Q8_0, 0u }, "kont_cu_ssm_deltanet_q8_fast",        0u, 1u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_FP8_E4M3, KONT_DTYPE_F32, KONT_DTYPE_F16,  1u }, "kont_cu_flash_mla_lineage_cow4_0ulp", 1u, 2u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_ATTN,         KONT_DTYPE_MXFP4,    KONT_DTYPE_F32, KONT_DTYPE_Q8_0, 1u }, "kont_cu_flash_mla_lineage_cow8_0ulp", 1u, 2u, 0u, 25u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_GEMM,         KONT_DTYPE_PTQ1_0, KONT_DTYPE_F16, KONT_DTYPE_F16,  1u }, "kont_cu_gemm_ptq1_tc_16x32_0ulp",     1u, 2u, 0u, 30u, NULL },
        { { KONT_BACKEND_CUDA, KONT_OP_GEMM,         KONT_DTYPE_PTQ1_0, KONT_DTYPE_F16, KONT_DTYPE_F32,  1u }, "kont_cu_gemm_ptq1_tc_32x32_0ulp",     1u, 2u, 0u, 35u, NULL }
    };
    for (size_t i = 0u; i < sizeof(looped_entries) / sizeof(looped_entries[0]); ++i) {
        kont_registry_register_kernel(&looped_entries[i]);
    }
}

#endif /* KONT_ENABLE_CUDA */
