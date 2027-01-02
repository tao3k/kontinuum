/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Zero-Graph Blind NVIDIA CUDA Driver & NVRTC Actuator Types
 * (`csrc/backends/cuda/cuda_device_types.h`, ADR-0207, `policy_bits == 0`).
 *
 * Architectural Boundary:
 *   - ZERO GGUF/Safetensors parsing, ZERO computation-graph concepts, ZERO ML
 *     opcodes, ZERO hardcoded shaders, ZERO hidden worker thread pools!
 *   - Dynamically resolves `libcuda.so.1` + `libnvrtc.so` via `dlopen` so
 *     `libkontinuum_substrate.so` builds cleanly on any POSIX C++17 host.
 *   - Calls `cuCtxSetCurrent` on entry so Gambit SMP N:M green-thread migration
 *     across OS carrier cores never encounters `CUDA_ERROR_INVALID_CONTEXT`.
 */
#pragma once

#include "kont_gpu_device.h"
#include <atomic>
#include <dlfcn.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <string>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

/* Minimal ABI-stable NVIDIA CUDA Driver & NVRTC typedefs (64-bit Linux). */
typedef int           CUresult;
typedef int           CUdevice;
typedef struct CUctx_st  *CUcontext;
typedef struct CUmod_st  *CUmodule;
typedef struct CUfunc_st *CUfunction;
typedef struct CUstream_st *CUstream;
typedef struct CUevent_st  *CUevent;
typedef struct CUgraph_st     *CUgraph;
typedef struct CUgraphExec_st *CUgraphExec;
typedef unsigned long long CUdeviceptr;
typedef void (*CUhostFn)(void *userData);
typedef struct _nvrtcProgram *nvrtcProgram;
typedef int nvrtcResult;

#define KONT_CUDA_SUCCESS               0
#define KONT_CUDA_ERROR_NOT_READY       600
#define KONT_CU_STREAM_NON_BLOCKING     0x1u
#define KONT_CU_EVENT_DISABLE_TIMING    0x2u
#define KONT_NVRTC_SUCCESS              0
#define KONT_STORAGE_PINNED_HOST        2u

/* Exact `CUdevice_attribute` enum ordinals verified against `cuda.h`. */
#define KONT_CU_ATTR_MAX_THREADS_PER_BLOCK       1
#define KONT_CU_ATTR_MAX_SMEM_PER_BLOCK          8
#define KONT_CU_ATTR_WARP_SIZE                   10
#define KONT_CU_ATTR_CLOCK_RATE_KHZ              13
#define KONT_CU_ATTR_MULTIPROCESSOR_COUNT        16
#define KONT_CU_ATTR_MEMORY_CLOCK_RATE_KHZ       36
#define KONT_CU_ATTR_GLOBAL_MEMORY_BUS_WIDTH     37
#define KONT_CU_ATTR_L2_CACHE_SIZE               38
#define KONT_CU_ATTR_COMPUTE_CAPABILITY_MAJOR    75
#define KONT_CU_ATTR_COMPUTE_CAPABILITY_MINOR    76
#define KONT_CU_ATTR_MAX_SMEM_PER_MP                 81
#define KONT_CU_ATTR_MAX_SMEM_PER_BLOCK_OPTIN        97
#define KONT_CU_ATTR_MAX_PERSISTING_L2_CACHE_SIZE    108

#define KONT_CU_LIMIT_PERSISTING_L2_CACHE_SIZE       0x06
#define KONT_CU_FUNC_ATTR_MAX_DYNAMIC_SHARED_BYTES   8
#define KONT_CU_STREAM_ATTR_ACCESS_POLICY_WINDOW     1
#define KONT_CU_ACCESS_PROPERTY_NORMAL               0
#define KONT_CU_ACCESS_PROPERTY_PERSISTING           2
#define KONT_CU_STREAM_CAPTURE_MODE_THREAD_LOCAL     1
#define KONT_CUDA_MAX_GRAPHS                         16u

typedef struct {
    void   *base_ptr;
    size_t  num_bytes;
    float   hitRatio;
    int     hitProp;
    int     missProp;
} kont_cu_access_policy_window_t;

typedef union {
    kont_cu_access_policy_window_t accessPolicyWindow;
    uint64_t                       pad[8];
} kont_cu_stream_attr_val_t;

/* Hardware-blind 64-byte silicon register readback sentinel (`0` new FFI fns). */
#define KONT_CUDA_CAPS_BUF_SENTINEL  0x7FFFFFFFu
#define KONT_CUDA_CAPS_MAGIC         0x4B435544u /* "KCUD" */

typedef struct {
    uint32_t magic;
    uint32_t cc_major;
    uint32_t cc_minor;
    uint32_t sm_count;
    uint32_t max_smem_per_block_optin;
    uint32_t max_smem_per_sm;
    uint32_t l2_cache_bytes;
    uint32_t warp_size;
    uint32_t vram_mib;
    uint32_t mem_bus_width_bits;
    uint32_t mem_clock_khz;
    uint32_t sm_clock_khz;
    uint32_t driver_version;
    uint32_t nvrtc_compiles;
    uint32_t ptx_cache_hits;
    uint32_t tape_submits;
} kont_cuda_hw_caps_t;

static_assert(sizeof(kont_cuda_hw_caps_t) == 64u, "kont_cuda_hw_caps_t must be 64 bytes");

typedef struct {
    void *cuda_dl;
    void *nvrtc_dl;
    char  cuda_inc_dir[512];

    CUresult (*cuInit)(unsigned int);
    CUresult (*cuDriverGetVersion)(int *);
    CUresult (*cuDeviceGetCount)(int *);
    CUresult (*cuDeviceGet)(CUdevice *, int);
    CUresult (*cuDeviceGetName)(char *, int, CUdevice);
    CUresult (*cuDeviceGetAttribute)(int *, int, CUdevice);
    CUresult (*cuDevicePrimaryCtxRetain)(CUcontext *, CUdevice);
    CUresult (*cuDevicePrimaryCtxRelease)(CUdevice);
    CUresult (*cuCtxSetCurrent)(CUcontext);
    CUresult (*cuStreamCreate)(CUstream *, unsigned int);
    CUresult (*cuStreamDestroy)(CUstream);
    CUresult (*cuStreamSynchronize)(CUstream);
    CUresult (*cuMemGetInfo)(size_t *, size_t *);
    CUresult (*cuMemAlloc)(CUdeviceptr *, size_t);
    CUresult (*cuMemFree)(CUdeviceptr);
    CUresult (*cuMemHostAlloc)(void **, size_t, unsigned int);
    CUresult (*cuMemFreeHost)(void *);
    CUresult (*cuMemcpyHtoD)(CUdeviceptr, const void *, size_t);
    CUresult (*cuMemcpyDtoH)(void *, CUdeviceptr, size_t);
    CUresult (*cuMemcpyHtoDAsync)(CUdeviceptr, const void *, size_t, CUstream);
    CUresult (*cuMemcpyDtoHAsync)(void *, CUdeviceptr, size_t, CUstream);
    CUresult (*cuMemcpyDtoDAsync)(CUdeviceptr, CUdeviceptr, size_t, CUstream);
    CUresult (*cuMemsetD8Async)(CUdeviceptr, unsigned char, size_t, CUstream);
    CUresult (*cuModuleLoadDataEx)(CUmodule *, const void *, unsigned int, void *, void **);
    CUresult (*cuModuleUnload)(CUmodule);
    CUresult (*cuModuleGetFunction)(CUfunction *, CUmodule, const char *);
    CUresult (*cuLaunchKernel)(CUfunction, unsigned int, unsigned int, unsigned int,
                               unsigned int, unsigned int, unsigned int,
                               unsigned int, CUstream, void **, void **);
    CUresult (*cuLaunchHostFunc)(CUstream, CUhostFn, void *);
    CUresult (*cuEventCreate)(CUevent *, unsigned int);
    CUresult (*cuEventDestroy)(CUevent);
    CUresult (*cuEventRecord)(CUevent, CUstream);
    CUresult (*cuEventQuery)(CUevent);
    CUresult (*cuEventSynchronize)(CUevent);

    /* Optional thin hardware-control passthroughs (0 C policy; Scheme-directed). */
    CUresult (*cuCtxSetLimit)(int, size_t);
    CUresult (*cuFuncSetAttribute)(CUfunction, int, int);
    CUresult (*cuStreamSetAttribute)(CUstream, int, const kont_cu_stream_attr_val_t *);
    CUresult (*cuStreamWaitEvent)(CUstream, CUevent, unsigned int);
    CUresult (*cuStreamBeginCapture)(CUstream, int);
    CUresult (*cuStreamEndCapture)(CUstream, CUgraph *);
    CUresult (*cuGraphInstantiateWithFlags)(CUgraphExec *, CUgraph, unsigned long long);
    CUresult (*cuGraphLaunch)(CUgraphExec, CUstream);
    CUresult (*cuGraphExecDestroy)(CUgraphExec);
    CUresult (*cuGraphDestroy)(CUgraph);

    nvrtcResult (*nvrtcCreateProgram)(nvrtcProgram *, const char *, const char *,
                                      int, const char * const *, const char * const *);
    nvrtcResult (*nvrtcDestroyProgram)(nvrtcProgram *);
    nvrtcResult (*nvrtcCompileProgram)(nvrtcProgram, int, const char * const *);
    nvrtcResult (*nvrtcGetPTXSize)(nvrtcProgram, size_t *);
    nvrtcResult (*nvrtcGetPTX)(nvrtcProgram, char *);
    nvrtcResult (*nvrtcGetProgramLogSize)(nvrtcProgram, size_t *);
    nvrtcResult (*nvrtcGetProgramLog)(nvrtcProgram, char *);
    nvrtcResult (*nvrtcGetNumSupportedArchs)(int *);
    nvrtcResult (*nvrtcGetSupportedArchs)(int *);
} kont_cuda_api_t;

#define KONT_INIT_MMAP_CAP         16u
#define KONT_INIT_CHUNK_CAP        64u
#define KONT_INIT_BUF_CAP          256u
#define KONT_INIT_WEIGHT_CAP       512u
#define KONT_INIT_PSO_CAP          128u
#define KONT_INIT_TICKET_CAP       64u

#define KONT_SLOT_FREE             0u
#define KONT_SLOT_LIVE             1u
#define KONT_SLOT_QUARANTINED      2u

#define KONT_TICKET_FREE           0u
#define KONT_TICKET_LIVE           1u
#define KONT_TICKET_ENCODING       2u

#define KONT_WAITFREE_TICKET_SLOTS 256u
#define KONT_TICKET_POLL_INVALID   0u
#define KONT_TICKET_POLL_PENDING   1u
#define KONT_TICKET_POLL_DONE_OK   2u
#define KONT_TICKET_POLL_DONE_ERR  3u

typedef struct {
    std::atomic<uint32_t> refs;
    std::atomic<int>      wake_write_fd;
    std::atomic<uint8_t>  state[KONT_WAITFREE_TICKET_SLOTS];
    std::atomic<uint32_t> gen[KONT_WAITFREE_TICKET_SLOTS];
} kont_cuda_poll_state_t;

typedef struct {
    kont_cuda_poll_state_t *ps;
    uint32_t                slot;
    uint32_t                expected_gen;
} kont_cuda_wake_cb_arg_t;

static inline void cuda_poll_notify_wake(kont_cuda_poll_state_t *ps) {
    if (!ps) return;
    int wfd = ps->wake_write_fd.load(std::memory_order_acquire);
    if (wfd >= 0) {
        uint8_t b = 1u;
        ssize_t wr = write(wfd, &b, 1u);
        (void)wr;
    }
}

typedef struct {
    char     *path;
    void     *mmap_base;
    uint64_t  mmap_len;
    uint32_t  chunk_base;
    uint32_t  n_chunks;
} kont_cuda_mmap_reg_t;

typedef struct {
    CUdeviceptr dptr;
    void       *host_ptr;
    uint64_t    length;
    uint8_t     state;
    uint8_t     is_pinned_host;
    uint64_t    retire_epoch;
} kont_cuda_buf_t;

typedef struct {
    CUdeviceptr dptr;
    uint64_t    start;
    uint64_t    len;
    uint32_t    mmap_idx;
    uint8_t     state;
    uint8_t     dedicated;
} kont_cuda_chunk_t;

typedef struct {
    uint32_t chunk;
    uint64_t off;
    uint64_t n_bytes;
    uint8_t  state;
    uint64_t retire_epoch;
} kont_cuda_wref_t;

typedef struct {
    char    *name;
    uint32_t ptr_param_mask;
    uint32_t param_count;
} kont_cuda_kern_sig_t;

typedef struct {
    CUmodule             mod;
    char                *raw_src;
    int32_t              fast_math;
    uint32_t             gen;
    kont_cuda_kern_sig_t *sigs;
    uint32_t             n_sigs;
} kont_cuda_lib_slot_t;

typedef struct {
    CUfunction fn;
    CUmodule   owned_spec_mod;
    uint32_t   lib_slot;
    uint32_t   lib_gen;
    int32_t    has_c0;
    uint32_t   c0;
    int32_t    has_c1;
    uint32_t   c1;
    uint32_t   ptr_param_mask;
    uint32_t   param_count;
    char      *fn_name;
} kont_cuda_pso_t;

/* Zero OS mutexes/rwlocks: concurrency is strictly owned by Scheme's M:N
 * green-thread scheduler (`completion-fifo-gate` / SRFI-226); async CUDA
 * driver wake callbacks use wait-free `std::atomic` only. */
struct kont_gpu_device {
    kont_cuda_api_t          api;
    CUdevice                 cu_dev;
    CUcontext                ctx;
    CUstream                 stream;
    CUstream                 copy_stream;
    CUevent                  copy_done_event;
    uint32_t                 max_persisting_l2_bytes;
    CUgraphExec              graphs[KONT_CUDA_MAX_GRAPHS];
    CUdeviceptr              dummy_dptr;
    CUdeviceptr              imm_ring_dptr;
    uint32_t                 imm_ring_cursor;
    char                     dev_name[128];
    int                      target_arch;
    kont_cuda_hw_caps_t      hw_caps;
    std::atomic<uint32_t>    nvrtc_compiles_atomic;
    std::atomic<uint32_t>    ptx_cache_hits_atomic;
    std::atomic<uint32_t>    tape_submits_atomic;

    kont_cuda_mmap_reg_t    *mmaps;
    uint32_t                 n_mmaps;
    uint32_t                 cap_mmaps;

    kont_cuda_chunk_t       *chunks;
    uint32_t                 n_chunks;
    uint32_t                 cap_chunks;

    kont_cuda_buf_t         *bufs;
    uint32_t                 n_bufs;
    uint32_t                 cap_bufs;

    kont_cuda_wref_t        *weights;
    uint32_t                 n_weights;
    uint32_t                 cap_weights;

    kont_cuda_lib_slot_t     libs[KONT_GPU_MAX_LIB_SLOTS];

    kont_cuda_pso_t         *psos;
    uint32_t                 n_psos;
    uint32_t                 cap_psos;

    CUevent                 *ticket_events;
    uint8_t                 *ticket_active;
    uint64_t                *ticket_epochs;
    uint32_t                 cap_tickets;
    uint32_t                 ticket_next;

    kont_cuda_poll_state_t  *poll_state;
    std::atomic<uint32_t>    n_active_tickets;
    std::atomic<uint32_t>    n_quarantined_slots;
    std::atomic<uint64_t>    submit_epoch;
    uint64_t                 completed_epoch;
};

static inline int cuda_bind_ctx(kont_gpu_device_t *d) {
    return (d && d->ctx && d->api.cuCtxSetCurrent(d->ctx) == KONT_CUDA_SUCCESS) ? 1 : 0;
}

template <typename T>
static inline int cuda_grow_array(T **arr, uint32_t *cap, uint32_t need, uint32_t init_cap) {
    if (need <= *cap) return 1;
    uint32_t ncap = (*cap == 0u) ? init_cap : *cap;
    while (ncap < need) ncap *= 2u;
    T *p = (T *)realloc(*arr, (size_t)ncap * sizeof(T));
    if (!p) return 0;
    memset(p + *cap, 0, (size_t)(ncap - *cap) * sizeof(T));
    *arr = p;
    *cap = ncap;
    return 1;
}

static inline int cuda_is_ident(unsigned char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_';
}

static inline int cuda_match_kw(const char *s, size_t n, size_t pos, const char *kw, size_t klen) {
    if (pos + klen > n) return 0;
    if (memcmp(s + pos, kw, klen) != 0) return 0;
    if (pos > 0u && cuda_is_ident((unsigned char)s[pos - 1u])) return 0;
    if (pos + klen < n && cuda_is_ident((unsigned char)s[pos + klen])) return 0;
    return 1;
}

static void cuda_discover_include_dir(kont_cuda_api_t *api) {
    api->cuda_inc_dir[0] = '\0';
    const char *envs[] = {"CUDA_INCLUDE_DIR", "CUDA_PATH", "CUDA_HOME"};
    for (size_t i = 0u; i < 3u; ++i) {
        const char *v = getenv(envs[i]);
        if (v && v[0]) {
            char cand[512];
            if (i == 0u) snprintf(cand, sizeof(cand), "%s/cuda_fp16.h", v);
            else         snprintf(cand, sizeof(cand), "%s/include/cuda_fp16.h", v);
            if (access(cand, R_OK) == 0) {
                if (i == 0u) snprintf(api->cuda_inc_dir, sizeof(api->cuda_inc_dir), "%s", v);
                else         snprintf(api->cuda_inc_dir, sizeof(api->cuda_inc_dir), "%s/include", v);
                return;
            }
        }
    }
    Dl_info dli;
    if (api->nvrtcCreateProgram && dladdr((void *)api->nvrtcCreateProgram, &dli) && dli.dli_fname) {
        std::string so_path(dli.dli_fname);
        size_t sl = so_path.find_last_of('/');
        if (sl != std::string::npos) {
            std::string dir = so_path.substr(0, sl);
            const char *rels[] = {"/../include", "/../../include"};
            for (size_t r = 0u; r < 2u; ++r) {
                std::string cand = dir + rels[r];
                if (access((cand + "/cuda_fp16.h").c_str(), R_OK) == 0) {
                    snprintf(api->cuda_inc_dir, sizeof(api->cuda_inc_dir), "%s", cand.c_str());
                    return;
                }
            }
        }
    }
    if (access("/usr/local/cuda/include/cuda_fp16.h", R_OK) == 0) {
        snprintf(api->cuda_inc_dir, sizeof(api->cuda_inc_dir), "/usr/local/cuda/include");
    } else if (access("/usr/include/cuda_fp16.h", R_OK) == 0) {
        snprintf(api->cuda_inc_dir, sizeof(api->cuda_inc_dir), "/usr/include");
    }
}

static inline int cuda_dlsym_pair(void *dl, void **out, const char *s1, const char *s2) {
    void *p = dlsym(dl, s1);
    if (!p && s2 != NULL) p = dlsym(dl, s2);
    *out = p;
    return (p != NULL) ? 1 : 0;
}

static int cuda_load_dynamic_api(kont_cuda_api_t *api) {
    memset(api, 0, sizeof(*api));
    const char *cuda_cands[] = {"libcuda.so.1", "libcuda.so"};
    for (size_t i = 0u; i < 2u && !api->cuda_dl; ++i) {
        api->cuda_dl = dlopen(cuda_cands[i], RTLD_LAZY | RTLD_LOCAL);
    }
    if (!api->cuda_dl) return 0;

    const char *nvrtc_cands[] = {
        "libnvrtc.so", "libnvrtc.so.12", "libnvrtc.so.13",
        "/usr/local/cuda/lib64/libnvrtc.so",
        "/usr/local/cuda/targets/x86_64-linux/lib/libnvrtc.so"
    };
    for (size_t i = 0u; i < 5u && !api->nvrtc_dl; ++i) {
        api->nvrtc_dl = dlopen(nvrtc_cands[i], RTLD_LAZY | RTLD_LOCAL);
    }
    if (!api->nvrtc_dl) {
        dlclose(api->cuda_dl);
        api->cuda_dl = NULL;
        return 0;
    }

#define KONT_DLSYM_CU(field, sym1, sym2) do { \
        if (!cuda_dlsym_pair(api->cuda_dl, (void **)(&api->field), sym1, sym2)) { \
            dlclose(api->nvrtc_dl); dlclose(api->cuda_dl); memset(api, 0, sizeof(*api)); return 0; \
        } \
    } while (0)

    KONT_DLSYM_CU(cuInit,                    "cuInit",                    NULL);
    KONT_DLSYM_CU(cuDriverGetVersion,        "cuDriverGetVersion",        NULL);
    KONT_DLSYM_CU(cuDeviceGetCount,          "cuDeviceGetCount",          NULL);
    KONT_DLSYM_CU(cuDeviceGet,               "cuDeviceGet",               NULL);
    KONT_DLSYM_CU(cuDeviceGetName,           "cuDeviceGetName",           NULL);
    KONT_DLSYM_CU(cuDeviceGetAttribute,      "cuDeviceGetAttribute",      NULL);
    KONT_DLSYM_CU(cuDevicePrimaryCtxRetain,  "cuDevicePrimaryCtxRetain",  NULL);
    KONT_DLSYM_CU(cuDevicePrimaryCtxRelease, "cuDevicePrimaryCtxRelease_v2", "cuDevicePrimaryCtxRelease");
    KONT_DLSYM_CU(cuCtxSetCurrent,           "cuCtxSetCurrent",           NULL);
    KONT_DLSYM_CU(cuStreamCreate,            "cuStreamCreate",            NULL);
    KONT_DLSYM_CU(cuStreamDestroy,           "cuStreamDestroy_v2",        "cuStreamDestroy");
    KONT_DLSYM_CU(cuStreamSynchronize,       "cuStreamSynchronize",       NULL);
    KONT_DLSYM_CU(cuMemGetInfo,              "cuMemGetInfo_v2",           "cuMemGetInfo");
    KONT_DLSYM_CU(cuMemAlloc,                "cuMemAlloc_v2",             "cuMemAlloc");
    KONT_DLSYM_CU(cuMemFree,                 "cuMemFree_v2",              "cuMemFree");
    KONT_DLSYM_CU(cuMemcpyHtoD,              "cuMemcpyHtoD_v2",           "cuMemcpyHtoD");
    KONT_DLSYM_CU(cuMemcpyDtoH,              "cuMemcpyDtoH_v2",           "cuMemcpyDtoH");
    KONT_DLSYM_CU(cuMemcpyHtoDAsync,         "cuMemcpyHtoDAsync_v2",      "cuMemcpyHtoDAsync");
    KONT_DLSYM_CU(cuMemcpyDtoHAsync,         "cuMemcpyDtoHAsync_v2",      "cuMemcpyDtoHAsync");
    KONT_DLSYM_CU(cuMemcpyDtoDAsync,         "cuMemcpyDtoDAsync_v2",      "cuMemcpyDtoDAsync");
    KONT_DLSYM_CU(cuMemsetD8Async,           "cuMemsetD8Async",           NULL);
    KONT_DLSYM_CU(cuModuleLoadDataEx,        "cuModuleLoadDataEx",        NULL);
    KONT_DLSYM_CU(cuModuleUnload,            "cuModuleUnload",            NULL);
    KONT_DLSYM_CU(cuModuleGetFunction,       "cuModuleGetFunction",       NULL);
    KONT_DLSYM_CU(cuLaunchKernel,            "cuLaunchKernel",            NULL);
    KONT_DLSYM_CU(cuLaunchHostFunc,          "cuLaunchHostFunc",          NULL);
    KONT_DLSYM_CU(cuEventCreate,             "cuEventCreate",             NULL);
    KONT_DLSYM_CU(cuEventDestroy,            "cuEventDestroy_v2",         "cuEventDestroy");
    KONT_DLSYM_CU(cuEventRecord,             "cuEventRecord",             NULL);
    KONT_DLSYM_CU(cuEventQuery,              "cuEventQuery",              NULL);
    KONT_DLSYM_CU(cuEventSynchronize,        "cuEventSynchronize",        NULL);
#undef KONT_DLSYM_CU

    /* Optional NVIDIA hardware passthrough symbols (graceful no-op if absent). */
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuMemHostAlloc),              "cuMemHostAlloc",              NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuMemFreeHost),               "cuMemFreeHost",               NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuCtxSetLimit),               "cuCtxSetLimit",               NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuFuncSetAttribute),          "cuFuncSetAttribute",          NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuStreamSetAttribute),        "cuStreamSetAttribute",        NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuStreamWaitEvent),           "cuStreamWaitEvent",           NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuStreamBeginCapture),        "cuStreamBeginCapture_v2",     "cuStreamBeginCapture");
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuStreamEndCapture),          "cuStreamEndCapture",          NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuGraphInstantiateWithFlags), "cuGraphInstantiateWithFlags", NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuGraphLaunch),               "cuGraphLaunch",               NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuGraphExecDestroy),          "cuGraphExecDestroy",          NULL);
    cuda_dlsym_pair(api->cuda_dl, (void **)(&api->cuGraphDestroy),              "cuGraphDestroy",              NULL);

#define KONT_DLSYM_NVRTC(field, sym, req) do { \
        void *p = dlsym(api->nvrtc_dl, sym); \
        if (!p && req) { dlclose(api->nvrtc_dl); dlclose(api->cuda_dl); memset(api, 0, sizeof(*api)); return 0; } \
        *(void **)(&api->field) = p; \
    } while (0)

    KONT_DLSYM_NVRTC(nvrtcCreateProgram,        "nvrtcCreateProgram",        1);
    KONT_DLSYM_NVRTC(nvrtcDestroyProgram,       "nvrtcDestroyProgram",       1);
    KONT_DLSYM_NVRTC(nvrtcCompileProgram,       "nvrtcCompileProgram",       1);
    KONT_DLSYM_NVRTC(nvrtcGetPTXSize,           "nvrtcGetPTXSize",           1);
    KONT_DLSYM_NVRTC(nvrtcGetPTX,               "nvrtcGetPTX",               1);
    KONT_DLSYM_NVRTC(nvrtcGetProgramLogSize,    "nvrtcGetProgramLogSize",    1);
    KONT_DLSYM_NVRTC(nvrtcGetProgramLog,        "nvrtcGetProgramLog",        1);
    KONT_DLSYM_NVRTC(nvrtcGetNumSupportedArchs, "nvrtcGetNumSupportedArchs", 0);
    KONT_DLSYM_NVRTC(nvrtcGetSupportedArchs,    "nvrtcGetSupportedArchs",    0);
#undef KONT_DLSYM_NVRTC

    cuda_discover_include_dir(api);
    return 1;
}

static int cuda_resolve_target_arch(const kont_cuda_api_t *api, int cc_major, int cc_minor) {
    int hw_arch = cc_major * 10 + cc_minor;
    if (!api->nvrtcGetNumSupportedArchs || !api->nvrtcGetSupportedArchs) return hw_arch;
    int n_archs = 0;
    if (api->nvrtcGetNumSupportedArchs(&n_archs) != KONT_NVRTC_SUCCESS || n_archs <= 0) return hw_arch;
    std::vector<int> archs((size_t)n_archs, 0);
    if (api->nvrtcGetSupportedArchs(archs.data()) != KONT_NVRTC_SUCCESS) return hw_arch;
    int best = 0;
    for (int a : archs) {
        if (a <= hw_arch && a > best) best = a;
    }
    return (best > 0) ? best : archs.back();
}

static void cuda_free_lib_slot(kont_gpu_device_t *d, kont_cuda_lib_slot_t *ls) {
    if (!ls) return;
    if (ls->mod && d && d->api.cuModuleUnload) d->api.cuModuleUnload(ls->mod);
    free(ls->raw_src);
    for (uint32_t i = 0u; i < ls->n_sigs; ++i) free(ls->sigs[i].name);
    free(ls->sigs);
    memset(ls, 0, sizeof(*ls));
}
