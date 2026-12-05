/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable Host Mock Header for CUDA Driver VMM & Runtime CI Verification
 * (`KONT_CUDA_CI_HOST_HARNESS`, ADR-0009 & ADR-0013 Stage 4A).
 *
 * Compiles `csrc/backends/cuda/cuda_backend.cu` cleanly under strict C++17
 * `-Wall -Wextra -Werror` on any POSIX host (Linux x86-64 / macOS ARM64)
 * without an NVIDIA GPU, exercising VMM slab reservation/mapping/unmapping
 * balance, OOM fail-closed rollback, and 0-ULP kernel execution parity.
 */

#ifndef KONT_CUDA_VMM_CI_STUB_H
#define KONT_CUDA_VMM_CI_STUB_H

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#define __global__
#define __device__
#define __forceinline__ inline
#define __shared__ static
#define __restrict__

typedef int CUresult;
typedef int CUdevice;
typedef uint64_t CUdeviceptr;
typedef uint64_t CUmemGenericAllocationHandle;

enum {
    CUDA_SUCCESS = 0,
    CUDA_ERROR_OUT_OF_MEMORY = 2,
    CUDA_ERROR_INVALID_VALUE = 1
};

typedef enum {
    CU_MEM_ALLOCATION_TYPE_PINNED = 1
} CUmemAllocationType;

typedef enum {
    CU_MEM_LOCATION_TYPE_DEVICE = 1
} CUmemLocationType;

typedef enum {
    CU_MEM_ALLOC_GRANULARITY_MINIMUM = 0
} CUmemAllocationGranularity_flags;

typedef enum {
    CU_MEM_ACCESS_FLAGS_PROT_READWRITE = 3
} CUmemAccess_flags;

typedef struct {
    CUmemLocationType type;
    int id;
} CUmemLocation;

typedef struct {
    CUmemAllocationType type;
    int requestedHandleTypes;
    CUmemLocation location;
} CUmemAllocationProp;

typedef struct {
    CUmemLocation location;
    CUmemAccess_flags flags;
} CUmemAccessDesc;

typedef enum {
    cudaSuccess = 0,
    cudaErrorMemoryAllocation = 2,
    cudaErrorNotReady = 600
} cudaError_t;

enum {
    cudaEventDisableTiming = 0x02
};

typedef struct kont_mock_cuda_stream {
    uint64_t id;
    uint32_t alive;
} *cudaStream_t;

typedef struct kont_mock_cuda_event {
    uint64_t id;
    uint32_t alive;
    uint32_t recorded;
    uint32_t ready;
    uint64_t stamp_us;
} *cudaEvent_t;

typedef void (*cudaHostFn_t)(void *userData);

typedef enum {
    cudaMemcpyHostToDevice = 1,
    cudaMemcpyDeviceToHost = 2,
    cudaMemcpyDeviceToDevice = 3
} cudaMemcpyKind;

struct dim3 {
    uint32_t x, y, z;
    dim3(uint32_t vx = 1u, uint32_t vy = 1u, uint32_t vz = 1u) : x(vx), y(vy), z(vz) {}
};

struct uint4 { uint32_t x, y, z, w; };
struct float4 { float x, y, z, w; };
typedef uint16_t __half;

/* Host-side mock grid/thread indices updated by harness kernel launcher. */
static thread_local dim3 blockIdx(0u, 0u, 0u);
static thread_local dim3 threadIdx(0u, 0u, 0u);
static thread_local dim3 blockDim(1u, 1u, 1u);

static inline void __syncthreads(void) {}
static inline void __syncwarp(unsigned = 0xffffffffu) {}
static inline float __fadd_rn(float a, float b) { return a + b; }
static inline float __fmul_rn(float a, float b) { return a * b; }
static inline float __shfl_down_sync(unsigned, float v, unsigned) { return v; }
static inline float __shfl_sync(unsigned, float v, int) { return v; }
static inline float __uint_as_float(uint32_t u) {
    float f = 0.0f;
    std::memcpy(&f, &u, sizeof(float));
    return f;
}
static inline __half __float2half(float f) {
    uint32_t bits = 0u;
    std::memcpy(&bits, &f, sizeof(float));
    uint32_t sign = (bits >> 16) & 0x8000u;
    int32_t  exp  = (int32_t)((bits >> 23) & 0xFFu) - 127 + 15;
    uint32_t mant = bits & 0x7FFFFFu;
    if (exp <= 0) {
        if (exp < -10) return (__half)sign;
        mant |= 0x800000u;
        uint32_t shift = (uint32_t)(14 - exp);
        uint32_t r = (mant >> shift);
        uint32_t rem = mant & ((1u << shift) - 1u);
        uint32_t half_bit = 1u << (shift - 1u);
        if (rem > half_bit || (rem == half_bit && (r & 1u))) r++;
        return (__half)(sign | r);
    }
    if (exp >= 31) return (__half)(sign | 0x7C00u);
    uint32_t round_bits = mant & 0x1FFFu;
    uint32_t hm = mant >> 13;
    if (round_bits > 0x1000u || (round_bits == 0x1000u && (hm & 1u))) {
        hm++;
        if (hm == 0x400u) { hm = 0u; exp++; if (exp >= 31) return (__half)(sign | 0x7C00u); }
    }
    return (__half)(sign | ((uint32_t)exp << 10) | hm);
}
static inline float __half2float(__half h) {
    uint32_t sign = ((uint32_t)(h & 0x8000u)) << 16;
    uint32_t exp  = (h >> 10) & 0x1Fu;
    uint32_t mant = h & 0x03FFu;
    uint32_t bits = 0u;
    if (exp == 0u) {
        if (mant == 0u) bits = sign;
        else {
            exp = 127u - 14u;
            while ((mant & 0x0400u) == 0u) { mant <<= 1; exp--; }
            mant &= 0x03FFu;
            bits = sign | (exp << 23) | (mant << 13);
        }
    } else if (exp == 31u) {
        bits = sign | 0x7F800000u | (mant << 13);
    } else {
        bits = sign | ((exp + (127u - 15u)) << 23) | (mant << 13);
    }
    float f = 0.0f;
    std::memcpy(&f, &bits, sizeof(float));
    return f;
}

/* Mock CUDA Driver VMM state tracker for deterministic CI leak/OOM assertions. */
struct kont_cuda_vmm_mock_stats_t {
    size_t   granularity;
    uint64_t next_va;
    uint64_t next_handle;
    uint32_t live_va_ranges;
    uint32_t live_handles;
    uint64_t mapped_bytes;
    uint32_t total_creates;
    uint32_t fail_create_after; /* 0 = never fail; >0 = fail when total_creates >= N */
};

static kont_cuda_vmm_mock_stats_t g_cuda_vmm_mock = {
    2u * 1024u * 1024u, 0x100000000ULL, 1ULL, 0u, 0u, 0ULL, 0u, 0u
};

static inline void kont_cuda_vmm_mock_reset(uint32_t fail_after) {
    g_cuda_vmm_mock.granularity       = 2u * 1024u * 1024u;
    g_cuda_vmm_mock.next_va           = 0x100000000ULL;
    g_cuda_vmm_mock.next_handle       = 1ULL;
    g_cuda_vmm_mock.live_va_ranges    = 0u;
    g_cuda_vmm_mock.live_handles      = 0u;
    g_cuda_vmm_mock.mapped_bytes      = 0ULL;
    g_cuda_vmm_mock.total_creates     = 0u;
    g_cuda_vmm_mock.fail_create_after = fail_after;
}

static inline CUresult cuMemGetAllocationGranularity(size_t *granularity,
                                                     const CUmemAllocationProp *prop,
                                                     CUmemAllocationGranularity_flags) {
    if (!granularity || !prop) return CUDA_ERROR_INVALID_VALUE;
    *granularity = g_cuda_vmm_mock.granularity;
    return CUDA_SUCCESS;
}

static inline CUresult cuMemAddressReserve(CUdeviceptr *ptr, size_t size, size_t alignment,
                                           CUdeviceptr, unsigned long long) {
    if (!ptr || size == 0u) return CUDA_ERROR_INVALID_VALUE;
    size_t align = alignment ? alignment : g_cuda_vmm_mock.granularity;
    uint64_t base = (g_cuda_vmm_mock.next_va + (uint64_t)align - 1ULL) & ~((uint64_t)align - 1ULL);
    g_cuda_vmm_mock.next_va = base + (uint64_t)size;
    g_cuda_vmm_mock.live_va_ranges++;
    *ptr = base;
    return CUDA_SUCCESS;
}

static inline CUresult cuMemAddressFree(CUdeviceptr ptr, size_t size) {
    if (ptr == 0ULL || size == 0u || g_cuda_vmm_mock.live_va_ranges == 0u) return CUDA_ERROR_INVALID_VALUE;
    g_cuda_vmm_mock.live_va_ranges--;
    return CUDA_SUCCESS;
}

static inline CUresult cuMemCreate(CUmemGenericAllocationHandle *handle, size_t size,
                                   const CUmemAllocationProp *prop, unsigned long long) {
    if (!handle || !prop || size == 0u || (size % g_cuda_vmm_mock.granularity) != 0u) {
        return CUDA_ERROR_INVALID_VALUE;
    }
    if (g_cuda_vmm_mock.fail_create_after > 0u &&
        g_cuda_vmm_mock.total_creates >= g_cuda_vmm_mock.fail_create_after) {
        return CUDA_ERROR_OUT_OF_MEMORY;
    }
    g_cuda_vmm_mock.total_creates++;
    g_cuda_vmm_mock.live_handles++;
    *handle = g_cuda_vmm_mock.next_handle++;
    return CUDA_SUCCESS;
}

static inline CUresult cuMemMap(CUdeviceptr ptr, size_t size, size_t,
                                CUmemGenericAllocationHandle handle, unsigned long long) {
    if (ptr == 0ULL || handle == 0ULL || size == 0u) return CUDA_ERROR_INVALID_VALUE;
    g_cuda_vmm_mock.mapped_bytes += (uint64_t)size;
    return CUDA_SUCCESS;
}

static inline CUresult cuMemSetAccess(CUdeviceptr ptr, size_t size,
                                      const CUmemAccessDesc *desc, size_t count) {
    if (ptr == 0ULL || size == 0u || !desc || count == 0u) return CUDA_ERROR_INVALID_VALUE;
    return CUDA_SUCCESS;
}

static inline CUresult cuMemUnmap(CUdeviceptr ptr, size_t size) {
    if (ptr == 0ULL || size == 0u || g_cuda_vmm_mock.mapped_bytes < (uint64_t)size) {
        return CUDA_ERROR_INVALID_VALUE;
    }
    g_cuda_vmm_mock.mapped_bytes -= (uint64_t)size;
    return CUDA_SUCCESS;
}

static inline CUresult cuMemRelease(CUmemGenericAllocationHandle handle) {
    if (handle == 0ULL || g_cuda_vmm_mock.live_handles == 0u) return CUDA_ERROR_INVALID_VALUE;
    g_cuda_vmm_mock.live_handles--;
    return CUDA_SUCCESS;
}

struct cudaDeviceProp {
    char   name[256];
    int    major;
    int    minor;
    int    unifiedAddressing;
    size_t totalGlobalMem;
};

static inline cudaError_t cudaGetDeviceCount(int *count) {
    if (!count) return cudaErrorMemoryAllocation;
    *count = 1;
    return cudaSuccess;
}

static inline cudaError_t cudaGetDeviceProperties(cudaDeviceProp *prop, int) {
    if (!prop) return cudaErrorMemoryAllocation;
    std::snprintf(prop->name, sizeof(prop->name), "Mock-NVIDIA-H100-CI");
    prop->major = 9;
    prop->minor = 0;
    prop->unifiedAddressing = 1;
    prop->totalGlobalMem = 80ULL * 1024ULL * 1024ULL * 1024ULL;
    return cudaSuccess;
}

static inline cudaError_t cudaMalloc(void **ptr, size_t bytes) {
    *ptr = std::calloc(1u, bytes ? bytes : 1u);
    return *ptr ? cudaSuccess : cudaErrorMemoryAllocation;
}
static inline cudaError_t cudaFree(void *ptr) { std::free(ptr); return cudaSuccess; }
static inline cudaError_t cudaMemcpy(void *dst, const void *src, size_t n, cudaMemcpyKind) {
    std::memcpy(dst, src, n);
    return cudaSuccess;
}
static inline cudaError_t cudaMemcpyAsync(void *dst, const void *src, size_t n, cudaMemcpyKind, cudaStream_t) {
    std::memcpy(dst, src, n);
    return cudaSuccess;
}
static inline cudaError_t cudaDeviceSynchronize(void) { return cudaSuccess; }

/* Mock CUDA async stream, event & host callback tracker for CI lifecycle assertions (ADR-0027/0028). */
struct kont_cuda_stream_mock_stats_t {
    uint64_t next_id;
    uint32_t live_streams;
    uint32_t live_events;
    uint32_t event_records;
    uint32_t event_syncs;
    uint32_t host_callbacks;
    uint32_t elapsed_queries;
    uint64_t clock_us;
    uint64_t next_start_rewind_us; /* >0 rewinds next event record to simulate dual-stream overlap */
};
static kont_cuda_stream_mock_stats_t g_cuda_stream_mock = { 1ULL, 0u, 0u, 0u, 0u, 0u, 0u, 1000ULL, 0ULL };

static inline cudaError_t cudaStreamCreate(cudaStream_t *s) {
    if (!s) return cudaErrorMemoryAllocation;
    *s = (cudaStream_t)std::calloc(1u, sizeof(struct kont_mock_cuda_stream));
    if (!*s) return cudaErrorMemoryAllocation;
    (*s)->id = g_cuda_stream_mock.next_id++;
    (*s)->alive = 1u;
    g_cuda_stream_mock.live_streams++;
    return cudaSuccess;
}
static inline cudaError_t cudaStreamDestroy(cudaStream_t s) {
    if (!s) return cudaSuccess;
    if (s->alive && g_cuda_stream_mock.live_streams > 0u) g_cuda_stream_mock.live_streams--;
    s->alive = 0u;
    std::free(s);
    return cudaSuccess;
}
static inline cudaError_t cudaStreamSynchronize(cudaStream_t) { return cudaSuccess; }
static inline cudaError_t cudaEventCreateWithFlags(cudaEvent_t *e, unsigned int) {
    if (!e) return cudaErrorMemoryAllocation;
    *e = (cudaEvent_t)std::calloc(1u, sizeof(struct kont_mock_cuda_event));
    if (!*e) return cudaErrorMemoryAllocation;
    (*e)->id = g_cuda_stream_mock.next_id++;
    (*e)->alive = 1u;
    g_cuda_stream_mock.live_events++;
    return cudaSuccess;
}
static inline cudaError_t cudaEventDestroy(cudaEvent_t e) {
    if (!e) return cudaSuccess;
    if (e->alive && g_cuda_stream_mock.live_events > 0u) g_cuda_stream_mock.live_events--;
    e->alive = 0u;
    std::free(e);
    return cudaSuccess;
}
static inline cudaError_t cudaEventRecord(cudaEvent_t e, cudaStream_t) {
    if (!e || !e->alive) return cudaErrorMemoryAllocation;
    if (g_cuda_stream_mock.next_start_rewind_us > 0ULL &&
        g_cuda_stream_mock.clock_us > g_cuda_stream_mock.next_start_rewind_us) {
        g_cuda_stream_mock.clock_us -= g_cuda_stream_mock.next_start_rewind_us;
        g_cuda_stream_mock.next_start_rewind_us = 0ULL;
    } else {
        g_cuda_stream_mock.clock_us += 250ULL;
    }
    e->recorded = 1u;
    e->ready = 1u;
    e->stamp_us = g_cuda_stream_mock.clock_us;
    g_cuda_stream_mock.event_records++;
    return cudaSuccess;
}
static inline cudaError_t cudaEventQuery(cudaEvent_t e) {
    if (!e || !e->alive) return cudaErrorMemoryAllocation;
    return e->ready ? cudaSuccess : cudaErrorNotReady;
}
static inline cudaError_t cudaEventSynchronize(cudaEvent_t e) {
    if (!e || !e->alive) return cudaErrorMemoryAllocation;
    e->ready = 1u;
    g_cuda_stream_mock.event_syncs++;
    return cudaSuccess;
}
static inline cudaError_t cudaEventElapsedTime(float *ms, cudaEvent_t start, cudaEvent_t end) {
    if (!ms || !start || !end || !start->alive || !end->alive) return cudaErrorMemoryAllocation;
    uint64_t diff = (end->stamp_us >= start->stamp_us) ? (end->stamp_us - start->stamp_us) : 0ULL;
    *ms = (float)((double)diff / 1000.0);
    g_cuda_stream_mock.elapsed_queries++;
    return cudaSuccess;
}
static inline cudaError_t cudaLaunchHostFunc(cudaStream_t stream, cudaHostFn_t fn, void *userData) {
    if (!stream || !stream->alive || !fn) return cudaErrorMemoryAllocation;
    g_cuda_stream_mock.host_callbacks++;
    fn(userData);
    return cudaSuccess;
}

/* Mock CUDA Runtime Graph Capture & Replay APIs (ADR-0037):
 * Tracks exact live `cudaGraph_t` / `cudaGraphExec_t` handles and replay counts. */
typedef enum {
    cudaStreamCaptureModeGlobal      = 0,
    cudaStreamCaptureModeThreadLocal = 1,
    cudaStreamCaptureModeRelaxed     = 2
} cudaStreamCaptureMode;

typedef struct kont_mock_cuda_graph {
    uint64_t id;
    uint32_t alive;
    uint32_t captured;
} *cudaGraph_t;

typedef struct kont_mock_cuda_graph_exec {
    uint64_t id;
    uint32_t alive;
    uint64_t launches;
} *cudaGraphExec_t;

struct kont_cuda_graph_mock_stats_t {
    uint64_t next_id;
    uint32_t live_graphs;
    uint32_t live_graph_execs;
    uint64_t total_captures;
    uint64_t total_launches;
    uint32_t capturing_streams;
};
static kont_cuda_graph_mock_stats_t g_cuda_graph_mock = { 1ULL, 0u, 0u, 0ULL, 0ULL, 0u };

static inline cudaError_t cudaStreamBeginCapture(cudaStream_t stream, cudaStreamCaptureMode) {
    if (!stream || !stream->alive) return cudaErrorMemoryAllocation;
    g_cuda_graph_mock.capturing_streams++;
    return cudaSuccess;
}
static inline cudaError_t cudaStreamEndCapture(cudaStream_t stream, cudaGraph_t *pGraph) {
    if (!stream || !stream->alive || !pGraph || g_cuda_graph_mock.capturing_streams == 0u) {
        return cudaErrorMemoryAllocation;
    }
    g_cuda_graph_mock.capturing_streams--;
    *pGraph = (cudaGraph_t)std::calloc(1u, sizeof(struct kont_mock_cuda_graph));
    if (!*pGraph) return cudaErrorMemoryAllocation;
    (*pGraph)->id = g_cuda_graph_mock.next_id++;
    (*pGraph)->alive = 1u;
    (*pGraph)->captured = 1u;
    g_cuda_graph_mock.live_graphs++;
    g_cuda_graph_mock.total_captures++;
    return cudaSuccess;
}
static inline cudaError_t cudaGraphInstantiate(cudaGraphExec_t *pGraphExec, cudaGraph_t graph, unsigned long long) {
    if (!pGraphExec || !graph || !graph->alive) return cudaErrorMemoryAllocation;
    *pGraphExec = (cudaGraphExec_t)std::calloc(1u, sizeof(struct kont_mock_cuda_graph_exec));
    if (!*pGraphExec) return cudaErrorMemoryAllocation;
    (*pGraphExec)->id = g_cuda_graph_mock.next_id++;
    (*pGraphExec)->alive = 1u;
    (*pGraphExec)->launches = 0ULL;
    g_cuda_graph_mock.live_graph_execs++;
    return cudaSuccess;
}
static inline cudaError_t cudaGraphLaunch(cudaGraphExec_t graphExec, cudaStream_t stream) {
    if (!graphExec || !graphExec->alive || !stream || !stream->alive) return cudaErrorMemoryAllocation;
    graphExec->launches++;
    g_cuda_graph_mock.total_launches++;
    return cudaSuccess;
}
static inline cudaError_t cudaGraphDestroy(cudaGraph_t graph) {
    if (!graph) return cudaSuccess;
    if (graph->alive && g_cuda_graph_mock.live_graphs > 0u) g_cuda_graph_mock.live_graphs--;
    graph->alive = 0u;
    std::free(graph);
    return cudaSuccess;
}
static inline cudaError_t cudaGraphExecDestroy(cudaGraphExec_t graphExec) {
    if (!graphExec) return cudaSuccess;
    if (graphExec->alive && g_cuda_graph_mock.live_graph_execs > 0u) g_cuda_graph_mock.live_graph_execs--;
    graphExec->alive = 0u;
    std::free(graphExec);
    return cudaSuccess;
}

#endif /* KONT_CUDA_VMM_CI_STUB_H */
