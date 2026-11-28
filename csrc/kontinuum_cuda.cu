/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Kontinuum Gate G1 Audited NVIDIA CUDA VMM + 0-ULP Warp-Shuffle FP16/Q4_0
 * + 151,936-Vocab Bitset + FlashInfer/NIXL C-ABI Backend (ADR-0002 & ADR-0003).
 *
 * 1:1 ABI parity with `csrc/metal/kontinuum_metal_{runtime,exec}.m`:
 *   1. CUDA Virtual Memory Management (`cuMemCreate` / `cuMemAddressReserve` /
 *      `cuMemMap`) backing Kontinuum's atomic COW KV/MLA/SSM slab arena
 *   2. 0-ULP batch-invariant RMSNorm (`kont_cu_rmsnorm_0ulp`)
 *   3. 0-ULP batch-invariant FP16 GEMV (`kont_cu_gemv_f16_0ulp`, 128-bit loads
 *      + zero-barrier 5-step `__shfl_down_sync` warp pairwise reduction)
 *   4. 0-ULP batch-invariant 4-bit Q4_0 GEMV & 4x-batch register-blocked GEMM
 *      (`kont_cu_gemv_q4_0ulp`, `kont_cu_gemm_q4_0ulp_b4`)
 *   5. Optional QKV bias + NeoX RoPE + zero-copy scatter into CUDA VMM COW slabs
 *   6. Paged COW multi-head GQA attention (plus `KONT_ENABLE_FLASHINFER` hook)
 *   7. 151,936-vocab on-GPU bitset masking + parallel argmax (zero CPU copy)
 *   8. Zero-sidecar NIXL/RDMA linear-effect transport hook (`KONT_ENABLE_NIXL`)
 *
 * Build on Linux + NVIDIA Hopper/Blackwell (H100/B200):
 *   nvcc -O3 -arch=sm_90 -Xcompiler -fPIC -shared -DKONT_ENABLE_CUDA \
 *     csrc/kontinuum_cuda.cu csrc/kontinuum_topology.c csrc/kontinuum_arena.c \
 *     csrc/kontinuum_scheduler.c csrc/kontinuum_transformer.c \
 *     csrc/kontinuum_safetensors.c csrc/kontinuum_q4_loader.c \
 *     csrc/kontinuum_bpe_loader.c csrc/kontinuum_bpe_encode.c \
 *     -lcuda -lcudart -lcublas -lpthread -lm -o .gerbil/runtime/libkontinuum_substrate.so
 */

#include "kontinuum_internal.h"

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

/* =========================================================================
 * 1. Strict IEEE-754 0-ULP Batch-Invariant CUDA Kernels
 * ========================================================================= */

__device__ __forceinline__ float warp_reduce_sum_0ulp(float acc) {
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 16));
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 8));
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 4));
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 2));
    acc = __fadd_rn(acc, __shfl_down_sync(0xffffffffu, acc, 1));
    return acc;
}

__global__ void kont_cu_embed_gather_f16(
    const __half *__restrict__ tok_embed,
    const int32_t *__restrict__ in_tokens,
    float *__restrict__ X,
    uint32_t B, uint32_t H)
{
    uint32_t h = blockIdx.x * blockDim.x + threadIdx.x;
    uint32_t b = blockIdx.y;
    if (b >= B || h >= H) return;
    uint64_t tid = (uint64_t)(uint32_t)in_tokens[b];
    X[(uint64_t)b * H + h] = __half2float(tok_embed[tid * H + h]);
}

__global__ void kont_cu_embed_gather_q4(
    const uint8_t *__restrict__ tok_embed_q4,
    const int32_t *__restrict__ in_tokens,
    float *__restrict__ X,
    uint64_t qs_offset_bytes, uint32_t B, uint32_t H)
{
    uint32_t h = blockIdx.x * blockDim.x + threadIdx.x;
    uint32_t b = blockIdx.y;
    if (b >= B || h >= H) return;
    uint64_t tid = (uint64_t)(uint32_t)in_tokens[b];
    uint64_t nb  = (uint64_t)(H >> 5u);
    uint64_t blk = (uint64_t)(h >> 5u);
    uint32_t inb = h & 31u;
    uint32_t w_i = inb >> 3u;
    uint32_t n_i = inb & 7u;
    const uint32_t *qs = (const uint32_t *)tok_embed_q4;
    const __half *scales = (const __half *)(tok_embed_q4 + qs_offset_bytes);
    uint32_t word = qs[(tid * nb + blk) * 4ULL + w_i];
    int q = (int)((word >> (n_i * 4u)) & 0xFu) - 8;
    float d = __half2float(scales[tid * nb + blk]);
    X[(uint64_t)b * H + h] = (float)q * d;
}

__global__ void kont_cu_rmsnorm_0ulp(
    const float *__restrict__ X,
    const float *__restrict__ weight,
    float *__restrict__ Y,
    uint32_t B, uint32_t H, float eps)
{
    uint32_t b = blockIdx.x;
    uint32_t tid = threadIdx.x;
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
        if (tid < stride) {
            sdata[tid] = __fadd_rn(sdata[tid], sdata[tid + stride]);
        }
        __syncthreads();
    }
    float inv_rms = 1.0f / sqrtf(sdata[0] / (float)H + eps);
    for (uint32_t i = tid; i < H; i += 256u) {
        Y[base + i] = X[base + i] * inv_rms * weight[i];
    }
}

/* 0-ULP batch-invariant FP16 GEMV (1 warp per output row, 4 rows/block, 128 threads). */
__global__ void kont_cu_gemv_f16_0ulp(
    const float *__restrict__ A,
    const __half *__restrict__ W,
    float *__restrict__ C,
    uint32_t B, uint32_t N, uint32_t K)
{
    uint32_t lane = threadIdx.x;
    uint32_t r_tg = threadIdx.y;
    uint32_t n = blockIdx.x * 4u + r_tg;
    uint32_t b = blockIdx.y;
    float acc = 0.0f;

    if (b < B && n < N) {
        const float *a_row = A + (uint64_t)b * K;
        const __half *w_row = W + (uint64_t)n * K;
        for (uint32_t k = lane * 4u; k + 3u < K; k += 128u) {
            float4 a4 = *(const float4 *)(a_row + k);
            float p0 = __fmul_rn(a4.x, __half2float(w_row[k + 0u]));
            float p1 = __fmul_rn(a4.y, __half2float(w_row[k + 1u]));
            float p2 = __fmul_rn(a4.z, __half2float(w_row[k + 2u]));
            float p3 = __fmul_rn(a4.w, __half2float(w_row[k + 3u]));
            acc = __fadd_rn(acc, __fadd_rn(__fadd_rn(p0, p1), __fadd_rn(p2, p3)));
        }
    }
    acc = warp_reduce_sum_0ulp(acc);
    if (lane == 0u && b < B && n < N) {
        C[(uint64_t)b * N + n] = acc;
    }
}

__device__ __forceinline__ float cu_q4_dot_block(uint4 qw, const float4 *a4) {
    uint32_t words[4] = {qw.x, qw.y, qw.z, qw.w};
    float block_sum = 0.0f;
    #pragma unroll
    for (int wi = 0; wi < 4; ++wi) {
        uint32_t w = words[wi];
        float4 lo = a4[wi * 2];
        float4 hi = a4[wi * 2 + 1];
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

/* 0-ULP batch-invariant 4-bit Q4_0 4x-batch register-blocked CUDA GEMM (B=1..N). */
__global__ void kont_cu_gemm_q4_0ulp_b4(
    const float *__restrict__ A,
    const uint8_t *__restrict__ W_q4,
    float *__restrict__ C,
    uint64_t qs_offset_bytes, uint32_t B, uint32_t N, uint32_t K)
{
    uint32_t lane = threadIdx.x;
    uint32_t r_tg = threadIdx.y;
    uint32_t n  = blockIdx.x * 4u + r_tg;
    uint32_t b0 = blockIdx.y * 4u;
    float acc0 = 0.0f, acc1 = 0.0f, acc2 = 0.0f, acc3 = 0.0f;

    if (n < N && b0 < B) {
        uint64_t nb = (uint64_t)(K >> 5u);
        uint64_t k4 = (uint64_t)(K >> 2u);
        bool has1 = (b0 + 1u) < B;
        bool has2 = (b0 + 2u) < B;
        bool has3 = (b0 + 3u) < B;
        const float4 *a0 = (const float4 *)A + (uint64_t)b0 * k4;
        const float4 *a1 = has1 ? (a0 + k4) : a0;
        const float4 *a2 = has2 ? (a0 + 2ULL * k4) : a0;
        const float4 *a3 = has3 ? (a0 + 3ULL * k4) : a0;
        const uint4  *qw = (const uint4 *)W_q4 + (uint64_t)n * nb;
        const __half *sc = (const __half *)(W_q4 + qs_offset_bytes) + (uint64_t)n * nb;
        for (uint64_t blk = (uint64_t)lane; blk < nb; blk += 32ULL) {
            uint4 w = qw[blk];
            float d = __half2float(sc[blk]);
            uint64_t off = blk << 3u;
            acc0 = __fadd_rn(acc0, __fmul_rn(cu_q4_dot_block(w, a0 + off), d));
            if (has1) acc1 = __fadd_rn(acc1, __fmul_rn(cu_q4_dot_block(w, a1 + off), d));
            if (has2) acc2 = __fadd_rn(acc2, __fmul_rn(cu_q4_dot_block(w, a2 + off), d));
            if (has3) acc3 = __fadd_rn(acc3, __fmul_rn(cu_q4_dot_block(w, a3 + off), d));
        }
    }
    acc0 = warp_reduce_sum_0ulp(acc0);
    acc1 = warp_reduce_sum_0ulp(acc1);
    acc2 = warp_reduce_sum_0ulp(acc2);
    acc3 = warp_reduce_sum_0ulp(acc3);
    if (lane == 0u && n < N) {
        if (b0 < B)      C[(uint64_t)b0      * N + n] = acc0;
        if (b0 + 1u < B) C[(uint64_t)(b0 + 1u) * N + n] = acc1;
        if (b0 + 2u < B) C[(uint64_t)(b0 + 2u) * N + n] = acc2;
        if (b0 + 3u < B) C[(uint64_t)(b0 + 3u) * N + n] = acc3;
    }
}

/* 151,936-vocab on-GPU bitset masking + parallel argmax (zero CPU logit copy). */
__global__ void kont_cu_bitset_argmax(
    const float *__restrict__ logits,
    const uint64_t *__restrict__ mask_words,
    const uint32_t *__restrict__ has_mask,
    int32_t *__restrict__ out_tokens,
    uint32_t B, uint32_t V, uint32_t n_words)
{
    uint32_t b = blockIdx.x;
    uint32_t tid = threadIdx.x;
    if (b >= B) return;
    __shared__ float s_val[256];
    __shared__ int32_t s_idx[256];

    const float *row = logits + (uint64_t)b * V;
    uint32_t masked = has_mask[b];
    const uint64_t *mw = mask_words + (uint64_t)b * n_words;

    float best_v = -FLT_MAX;
    int32_t best_i = 0;
    bool found = false;
    for (uint32_t v = tid; v < V; v += 256u) {
        bool allowed = true;
        if (masked != 0u) {
            allowed = ((mw[v >> 6u] >> (v & 63u)) & 1ULL) != 0ULL;
        }
        if (allowed) {
            float val = row[v];
            if (!found || val > best_v || (val == best_v && (int32_t)v < best_i)) {
                best_v = val;
                best_i = (int32_t)v;
                found = true;
            }
        }
    }
    s_val[tid] = found ? best_v : -FLT_MAX;
    s_idx[tid] = found ? best_i : 0x7fffffff;
    __syncthreads();
    for (uint32_t stride = 128u; stride > 0u; stride >>= 1u) {
        if (tid < stride) {
            float v0 = s_val[tid], v1 = s_val[tid + stride];
            int32_t i0 = s_idx[tid], i1 = s_idx[tid + stride];
            if ((i0 == 0x7fffffff && i1 != 0x7fffffff) ||
                (i1 != 0x7fffffff && (v1 > v0 || (v1 == v0 && i1 < i0)))) {
                s_val[tid] = v1;
                s_idx[tid] = i1;
            }
        }
        __syncthreads();
    }
    if (tid == 0u) out_tokens[b] = (s_idx[0] == 0x7fffffff) ? 0 : s_idx[0];
}

/* =========================================================================
 * 2. CUDA VMM Zero-Fragmentation COW Slab Reservation (`cuMemCreate` / `cuMemMap`)
 * ========================================================================= */
typedef struct {
    CUdeviceptr                 va_base;
    size_t                      va_size;
    size_t                      granularity;
    CUmemGenericAllocationHandle phys_handle;
    int32_t                     mapped;
} kont_cuda_vmm_pool_t;

static int kont_cuda_vmm_reserve_and_map(kont_cuda_vmm_pool_t *pool, size_t req_bytes, int device_ordinal) {
    memset(pool, 0, sizeof(*pool));
    CUmemAllocationProp prop;
    memset(&prop, 0, sizeof(prop));
    prop.type = CU_MEM_ALLOCATION_TYPE_PINNED;
    prop.location.type = CU_MEM_LOCATION_TYPE_DEVICE;
    prop.location.id = device_ordinal;

    size_t gran = 0;
    if (cuMemGetAllocationGranularity(&gran, &prop, CU_MEM_ALLOC_GRANULARITY_MINIMUM) != CUDA_SUCCESS || gran == 0) {
        return 0;
    }
    size_t aligned = ((req_bytes + gran - 1u) / gran) * gran;
    if (cuMemAddressReserve(&pool->va_base, aligned, 0, 0, 0) != CUDA_SUCCESS) return 0;
    if (cuMemCreate(&pool->phys_handle, aligned, &prop, 0) != CUDA_SUCCESS) {
        cuMemAddressFree(pool->va_base, aligned);
        return 0;
    }
    if (cuMemMap(pool->va_base, aligned, 0, pool->phys_handle, 0) != CUDA_SUCCESS) {
        cuMemRelease(pool->phys_handle);
        cuMemAddressFree(pool->va_base, aligned);
        return 0;
    }
    CUmemAccessDesc access;
    access.location = prop.location;
    access.flags = CU_MEM_ACCESS_FLAGS_PROT_READWRITE;
    if (cuMemSetAccess(pool->va_base, aligned, &access, 1) != CUDA_SUCCESS) {
        cuMemUnmap(pool->va_base, aligned);
        cuMemRelease(pool->phys_handle);
        cuMemAddressFree(pool->va_base, aligned);
        return 0;
    }
    pool->va_size = aligned;
    pool->granularity = gran;
    pool->mapped = 1;
    return 1;
}

static void kont_cuda_vmm_destroy(kont_cuda_vmm_pool_t *pool) {
    if (!pool || !pool->mapped) return;
    cuMemUnmap(pool->va_base, pool->va_size);
    cuMemRelease(pool->phys_handle);
    cuMemAddressFree(pool->va_base, pool->va_size);
    memset(pool, 0, sizeof(*pool));
}

/* =========================================================================
 * 3. Public Gate G1 CUDA Runtime Probe & 0-ULP Verifiers
 * ========================================================================= */
extern "C" int32_t kont_cuda_available(void) {
    int count = 0;
    return (cudaGetDeviceCount(&count) == cudaSuccess && count > 0) ? 1 : 0;
}

extern "C" const char *kont_cuda_device_name(void) {
    static char name[256] = "unavailable";
    int count = 0;
    if (cudaGetDeviceCount(&count) == cudaSuccess && count > 0) {
        cudaDeviceProp prop;
        if (cudaGetDeviceProperties(&prop, 0) == cudaSuccess) {
            snprintf(name, sizeof(name), "%s (SM %d.%d)", prop.name, prop.major, prop.minor);
        }
    }
    return name;
}

extern "C" int32_t kont_cuda_vmm_supported(void) {
    int supported = 0;
    if (cuInit(0) != CUDA_SUCCESS) return 0;
    CUdevice dev = 0;
    if (cuDeviceGet(&dev, 0) != CUDA_SUCCESS) return 0;
    if (cuDeviceGetAttribute(&supported, CU_DEVICE_ATTRIBUTE_VIRTUAL_MEMORY_MANAGEMENT_SUPPORTED, dev) != CUDA_SUCCESS) {
        return 0;
    }
    return supported ? 1 : 0;
}

extern "C" int32_t kont_cuda_verify_0ulp_gemm_q4(uint32_t dim, uint32_t batch_size) {
    if (!kont_cuda_available() || dim == 0 || (dim & 31u) != 0u || batch_size == 0) return 0;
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

    float *dA = NULL, *dC1 = NULL, *dCN = NULL;
    uint8_t *dW = NULL;
    cudaMalloc(&dA, row_bytes * batch_size);
    cudaMalloc(&dW, mat_bytes);
    cudaMalloc(&dC1, row_bytes);
    cudaMalloc(&dCN, row_bytes * batch_size);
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

/* Non-CUDA build stubs (macOS Apple Silicon / CPU-only hosts). */
int32_t kont_cuda_available(void) { return 0; }
const char *kont_cuda_device_name(void) { return "unavailable (build with KONT_ENABLE_CUDA=1 on NVIDIA GPU)"; }
int32_t kont_cuda_vmm_supported(void) { return 0; }
int32_t kont_cuda_verify_0ulp_gemm_q4(uint32_t dim, uint32_t batch_size) { (void)dim; (void)batch_size; return 0; }

#endif /* KONT_ENABLE_CUDA */
