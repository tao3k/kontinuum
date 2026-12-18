/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Sole Zero-Graph Blind Metal 3 Device & Dispatch-Tape Actuator
 * (`metal_device_actuator.m`, ADR-0207, REQ-DELC-58).
 *
 * Architectural Boundary Contract (`policy_bits == 0`):
 *   - ZERO GGUF/Safetensors parsing, ZERO computation-graph concepts, ZERO ML
 *     opcodes, ZERO hardcoded kernel names, ZERO model/layer/KV/recurrent/wave/
 *     sampling or OS telemetry/SHM logic!
 *   - Executes ONLY raw UMA buffers, zero-copy file-range weight bindings,
 *     Scheme-provided shader libraries/PSOs, and packed 256-byte POD tapes.
 *
 * Formally Verified Lifecycle Guarantees (`DeviceActuatorLifecycleSafety.lean`,
 * `device_actuator_lifecycle_spec.qnt`):
 *   - Dynamically growable tables (ARC-safe move, zero static 16/64/512/2048/4096 caps)
 *   - Epoch-quiesced buffer reclaim via `n_bytes == 0` sentinel (zero in-flight UAF/ABA)
 *   - Exact deduplication for `bind_file_range` and `resolve_pso`
 *   - Fail-closed handle resolution (only explicit `KONT_GPU_BUF_DUMMY` maps to `dummy_buf`)
 *   - Internal `pthread_rwlock_t` structural safety (never held across shader compile/GPU wait)
 */
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

/* SDK-agnostic forward declarations for macOS 15+ `MTLResidencySet` so the
 * blind Metal actuator compiles cleanly against both macOS 14 and 15+ SDKs
 * while using O(1) queue-attached residency sets at runtime when available. */
@protocol KontMTLResidencySetDescProto <NSObject>
@property (nullable, copy, nonatomic) NSString *label;
@property (nonatomic) NSUInteger initialCapacity;
@end
@protocol KontMTLResidencySetProto <NSObject>
- (void)addAllocation:(id<MTLResource>)allocation;
- (void)removeAllocation:(id<MTLResource>)allocation;
- (void)removeAllAllocations;
- (void)commit;
@end
@interface NSObject (KontMTLResidencyExt)
- (nullable id<KontMTLResidencySetProto>)newResidencySetWithDescriptor:(id)desc error:(NSError **)err;
- (void)addResidencySet:(id<KontMTLResidencySetProto>)residencySet;
- (void)removeResidencySet:(id<KontMTLResidencySetProto>)residencySet;
@end
#include <dispatch/dispatch.h>
#import <CommonCrypto/CommonDigest.h>
#include "kont_gpu_device.h"
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define KONT_INIT_MMAP_CAP    16u
#define KONT_INIT_CHUNK_CAP   64u
#define KONT_INIT_BUF_CAP     256u
#define KONT_INIT_WEIGHT_CAP  512u
#define KONT_INIT_PSO_CAP     128u
#define KONT_INIT_TICKET_CAP  32u
#define KONT_MAX_TICKET_CAP   256u

#define KONT_SLOT_FREE        0u
#define KONT_SLOT_LIVE        1u
#define KONT_SLOT_QUARANTINED 2u

typedef struct {
    char     *path;
    void     *mmap_base;
    uint64_t  mmap_len;
    uint32_t  chunk_base;
    uint32_t  n_chunks;
} kont_gpu_mmap_reg_t;

typedef struct {
    uint32_t chunk;
    uint64_t off;
    uint64_t n_bytes;
} kont_gpu_wref_t;

typedef struct {
    uint32_t lib_slot;
    uint32_t lib_gen;
    int32_t  has_c0;
    uint32_t c0;
    int32_t  has_c1;
    uint32_t c1;
    char    *fn_name;
} kont_gpu_pso_key_t;

typedef struct {
    char  *name;
    size_t off;
    size_t len;
} kont_gpu_msl_slice_t;

typedef struct {
    char                 *src;
    size_t                src_len;
    char                 *preamble;
    size_t                preamble_len;
    kont_gpu_msl_slice_t *slices;
    uint32_t              n_slices;
    int32_t               fast_math;
} kont_gpu_lazy_lib_t;

struct kont_gpu_device {
    pthread_rwlock_t                      lock;
    id<MTLDevice>                         dev;
    id<MTLCommandQueue>                   queue;
    id<MTLBuffer>                         dummy_buf;
    id<MTLBinaryArchive> __strong         bin_archive;
    NSString * __strong                   bin_archive_path;
    int                                   bin_archive_dirty;
#define KONT_RES_SHARDS 32u

    id __strong                           weight_res_sets[KONT_RES_SHARDS];
    int                                   weight_res_dirty[KONT_RES_SHARDS];
    int                                   weight_res_enabled;

    kont_gpu_mmap_reg_t                  *mmaps;
    uint32_t                              n_mmaps;
    uint32_t                              cap_mmaps;

    id<MTLBuffer> __strong               *mmap_chunks;
    uint64_t                             *chunk_starts;
    uint64_t                             *chunk_lens;
    uint8_t                              *chunk_states;
    uint8_t                              *chunk_dedicated;
    uint32_t                             *chunk_mmaps;
    uint32_t                              n_chunks;
    uint32_t                              cap_chunks;

    id<MTLBuffer> __strong               *bufs;
    uint8_t                              *buf_states;
    uint64_t                             *buf_retire_epoch;
    uint32_t                              n_bufs;
    uint32_t                              cap_bufs;

    kont_gpu_wref_t                      *weights;
    uint8_t                              *weight_states;
    uint64_t                             *weight_retire_epoch;
    uint32_t                              n_weights;
    uint32_t                              cap_weights;

    id<MTLLibrary> __strong               libs[KONT_GPU_MAX_LIB_SLOTS];
    uint32_t                              lib_gens[KONT_GPU_MAX_LIB_SLOTS];
    kont_gpu_lazy_lib_t                   lazy_libs[KONT_GPU_MAX_LIB_SLOTS];

    id<MTLComputePipelineState> __strong *dyn_psos;
    kont_gpu_pso_key_t                   *pso_keys;
    uint32_t                              n_dyn_psos;
    uint32_t                              cap_dyn_psos;

    id<MTLCommandBuffer> __strong        *ticket_cbs;
    uint8_t                              *ticket_active;
    uint64_t                             *ticket_epochs;
    uint32_t                              cap_tickets;
    uint32_t                              ticket_next;
    uint32_t                              n_active_tickets;

    uint64_t                              submit_epoch;
    uint64_t                              completed_epoch;
};

/* -------------------------------------------------------------------------
 * ARC-Safe Dynamic Growth Helpers (NEVER call `realloc` on `__strong` arrays!)
 * ------------------------------------------------------------------------- */

static int dev_grow_mmaps_locked(kont_gpu_device_t *d, uint32_t need) {
    if (need <= d->cap_mmaps) return 1;
    uint32_t nc = (d->cap_mmaps == 0u) ? KONT_INIT_MMAP_CAP : d->cap_mmaps;
    while (nc < need) nc *= 2u;
    kont_gpu_mmap_reg_t *arr = (kont_gpu_mmap_reg_t *)calloc(nc, sizeof(*arr));
    if (!arr) return 0;
    if (d->mmaps && d->n_mmaps > 0u) {
        memcpy(arr, d->mmaps, d->n_mmaps * sizeof(*arr));
    }
    free(d->mmaps);
    d->mmaps = arr;
    d->cap_mmaps = nc;
    return 1;
}

static int dev_grow_chunks_locked(kont_gpu_device_t *d, uint32_t need) {
    if (need <= d->cap_chunks) return 1;
    uint32_t nc = (d->cap_chunks == 0u) ? KONT_INIT_CHUNK_CAP : d->cap_chunks;
    while (nc < need) nc *= 2u;
    id<MTLBuffer> __strong *n_chunks = (id<MTLBuffer> __strong *)calloc(nc, sizeof(*n_chunks));
    uint64_t *n_starts = (uint64_t *)calloc(nc, sizeof(*n_starts));
    uint64_t *n_lens   = (uint64_t *)calloc(nc, sizeof(*n_lens));
    uint8_t  *n_states = (uint8_t *)calloc(nc, sizeof(*n_states));
    uint8_t  *n_dedic  = (uint8_t *)calloc(nc, sizeof(*n_dedic));
    uint32_t *n_mmaps  = (uint32_t *)calloc(nc, sizeof(*n_mmaps));
    if (!n_chunks || !n_starts || !n_lens || !n_states || !n_dedic || !n_mmaps) {
        free(n_chunks); free(n_starts); free(n_lens);
        free(n_states); free(n_dedic); free(n_mmaps);
        return 0;
    }
    for (uint32_t i = 0u; i < d->n_chunks; ++i) {
        n_chunks[i] = d->mmap_chunks[i];
        d->mmap_chunks[i] = nil;
        n_starts[i] = d->chunk_starts[i];
        n_lens[i]   = d->chunk_lens[i];
        n_states[i] = d->chunk_states[i];
        n_dedic[i]  = d->chunk_dedicated[i];
        n_mmaps[i]  = d->chunk_mmaps[i];
    }
    free(d->mmap_chunks); free(d->chunk_starts); free(d->chunk_lens);
    free(d->chunk_states); free(d->chunk_dedicated); free(d->chunk_mmaps);
    d->mmap_chunks     = n_chunks;
    d->chunk_starts    = n_starts;
    d->chunk_lens      = n_lens;
    d->chunk_states    = n_states;
    d->chunk_dedicated = n_dedic;
    d->chunk_mmaps     = n_mmaps;
    d->cap_chunks      = nc;
    return 1;
}

static int dev_grow_bufs_locked(kont_gpu_device_t *d, uint32_t need) {
    if (need <= d->cap_bufs) return 1;
    uint32_t nc = (d->cap_bufs == 0u) ? KONT_INIT_BUF_CAP : d->cap_bufs;
    while (nc < need) nc *= 2u;
    if (nc > KONT_GPU_BUF_DUMMY) return 0;
    id<MTLBuffer> __strong *n_bufs = (id<MTLBuffer> __strong *)calloc(nc, sizeof(*n_bufs));
    uint8_t  *n_states = (uint8_t *)calloc(nc, sizeof(*n_states));
    uint64_t *n_epochs = (uint64_t *)calloc(nc, sizeof(*n_epochs));
    if (!n_bufs || !n_states || !n_epochs) {
        free(n_bufs); free(n_states); free(n_epochs);
        return 0;
    }
    for (uint32_t i = 0u; i < d->n_bufs; ++i) {
        n_bufs[i] = d->bufs[i];
        d->bufs[i] = nil;
        n_states[i] = d->buf_states[i];
        n_epochs[i] = d->buf_retire_epoch[i];
    }
    free(d->bufs); free(d->buf_states); free(d->buf_retire_epoch);
    d->bufs             = n_bufs;
    d->buf_states       = n_states;
    d->buf_retire_epoch = n_epochs;
    d->cap_bufs         = nc;
    return 1;
}

static int dev_grow_weights_locked(kont_gpu_device_t *d, uint32_t need) {
    if (need <= d->cap_weights) return 1;
    uint32_t nc = (d->cap_weights == 0u) ? KONT_INIT_WEIGHT_CAP : d->cap_weights;
    while (nc < need) nc *= 2u;
    if (nc > KONT_GPU_BUF_DUMMY) return 0;
    kont_gpu_wref_t *arr = (kont_gpu_wref_t *)calloc(nc, sizeof(*arr));
    uint8_t  *n_states = (uint8_t *)calloc(nc, sizeof(*n_states));
    uint64_t *n_epochs = (uint64_t *)calloc(nc, sizeof(*n_epochs));
    if (!arr || !n_states || !n_epochs) {
        free(arr); free(n_states); free(n_epochs);
        return 0;
    }
    if (d->weights && d->n_weights > 0u) {
        memcpy(arr, d->weights, d->n_weights * sizeof(*arr));
        memcpy(n_states, d->weight_states, d->n_weights * sizeof(*n_states));
        memcpy(n_epochs, d->weight_retire_epoch, d->n_weights * sizeof(*n_epochs));
    }
    free(d->weights); free(d->weight_states); free(d->weight_retire_epoch);
    d->weights             = arr;
    d->weight_states       = n_states;
    d->weight_retire_epoch = n_epochs;
    d->cap_weights         = nc;
    return 1;
}

static int dev_grow_psos_locked(kont_gpu_device_t *d, uint32_t need) {
    if (need <= d->cap_dyn_psos) return 1;
    uint32_t nc = (d->cap_dyn_psos == 0u) ? KONT_INIT_PSO_CAP : d->cap_dyn_psos;
    while (nc < need) nc *= 2u;
    id<MTLComputePipelineState> __strong *n_psos =
        (id<MTLComputePipelineState> __strong *)calloc(nc, sizeof(*n_psos));
    kont_gpu_pso_key_t *n_keys = (kont_gpu_pso_key_t *)calloc(nc, sizeof(*n_keys));
    if (!n_psos || !n_keys) {
        free(n_psos); free(n_keys);
        return 0;
    }
    for (uint32_t i = 0u; i < d->n_dyn_psos; ++i) {
        n_psos[i] = d->dyn_psos[i];
        d->dyn_psos[i] = nil;
        n_keys[i] = d->pso_keys[i];
    }
    free(d->dyn_psos); free(d->pso_keys);
    d->dyn_psos     = n_psos;
    d->pso_keys     = n_keys;
    d->cap_dyn_psos = nc;
    return 1;
}

static int dev_grow_tickets_locked(kont_gpu_device_t *d, uint32_t need) {
    if (need <= d->cap_tickets) return 1;
    uint32_t nc = (d->cap_tickets == 0u) ? KONT_INIT_TICKET_CAP : d->cap_tickets * 2u;
    if (nc > KONT_MAX_TICKET_CAP) nc = KONT_MAX_TICKET_CAP;
    if (nc < need) return 0;
    id<MTLCommandBuffer> __strong *n_cbs =
        (id<MTLCommandBuffer> __strong *)calloc(nc, sizeof(*n_cbs));
    uint8_t  *n_act = (uint8_t *)calloc(nc, sizeof(*n_act));
    uint64_t *n_ep  = (uint64_t *)calloc(nc, sizeof(*n_ep));
    if (!n_cbs || !n_act || !n_ep) {
        free(n_cbs); free(n_act); free(n_ep);
        return 0;
    }
    for (uint32_t i = 0u; i < d->cap_tickets; ++i) {
        n_cbs[i] = d->ticket_cbs[i];
        d->ticket_cbs[i] = nil;
        n_act[i] = d->ticket_active[i];
        n_ep[i]  = d->ticket_epochs[i];
    }
    free(d->ticket_cbs); free(d->ticket_active); free(d->ticket_epochs);
    d->ticket_cbs    = n_cbs;
    d->ticket_active = n_act;
    d->ticket_epochs = n_ep;
    d->cap_tickets   = nc;
    return 1;
}

/* Advance `completed_epoch` strictly below the oldest remaining active ticket
 * (matches `advanceCompletedEpoch` in `DeviceActuatorLifecycleSafety.lean`),
 * then release any quarantined GPU buffers whose `retire_epoch <= completed_epoch`. */
static void dev_advance_epoch_and_drain_locked(kont_gpu_device_t *d) {
    uint64_t min_active = d->submit_epoch + 1ULL;
    uint32_t active_cnt = 0u;
    for (uint32_t k = 0u; k < d->cap_tickets; ++k) {
        if (d->ticket_active[k]) {
            active_cnt++;
            if (d->ticket_epochs[k] < min_active) min_active = d->ticket_epochs[k];
        }
    }
    d->n_active_tickets = active_cnt;
    uint64_t target = (min_active > 0ULL) ? (min_active - 1ULL) : 0ULL;
    if (target > d->completed_epoch) d->completed_epoch = target;

    for (uint32_t i = 0u; i < d->n_bufs; ++i) {
        if (d->buf_states[i] == KONT_SLOT_QUARANTINED &&
            d->buf_retire_epoch[i] <= d->completed_epoch) {
            if (d->bufs[i]) [d->bufs[i] setPurgeableState:MTLPurgeableStateEmpty];
            d->bufs[i] = nil;
            d->buf_states[i] = KONT_SLOT_FREE;
            d->buf_retire_epoch[i] = 0ULL;
        }
    }
    for (uint32_t w = 0u; w < d->n_weights; ++w) {
        if (d->weight_states[w] == KONT_SLOT_QUARANTINED &&
            d->weight_retire_epoch[w] <= d->completed_epoch) {
            uint32_t ci = d->weights[w].chunk;
            if (ci < d->n_chunks && d->chunk_dedicated[ci]) {
                if (d->weight_res_enabled && d->mmap_chunks[ci]) {
                    uint32_t sh = ci & (KONT_RES_SHARDS - 1u);
                    if (d->weight_res_sets[sh]) {
                        [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] removeAllocation:d->mmap_chunks[ci]];
                        d->weight_res_dirty[sh] = 1;
                    }
                }
                d->mmap_chunks[ci]     = nil;
                d->chunk_states[ci]    = KONT_SLOT_FREE;
                d->chunk_dedicated[ci] = 0u;
                d->chunk_starts[ci]    = 0ULL;
                d->chunk_lens[ci]      = 0ULL;
                d->chunk_mmaps[ci]     = 0u;
            }
            d->weight_states[w]       = KONT_SLOT_FREE;
            d->weight_retire_epoch[w] = 0ULL;
            d->weights[w].chunk       = 0u;
            d->weights[w].off         = 0ULL;
            d->weights[w].n_bytes     = 0ULL;
        }
    }
}

static int dev_map_zc_chunks_locked(kont_gpu_device_t *d, uint32_t mmap_idx,
                                    void *mmap_base, uint64_t mlen,
                                    uint32_t *out_base, uint32_t *out_n) {
    uint64_t max_buf = (uint64_t)[d->dev maxBufferLength];
    size_t ps = (size_t)sysconf(_SC_PAGESIZE);
    uint64_t pmask = ~(uint64_t)(ps - 1u);
    uint64_t pref_cap = 2048ULL * 1024ULL * 1024ULL;
    uint64_t overlap = 16ULL * 1024ULL * 1024ULL;
    uint64_t cap = (pref_cap < max_buf) ? pref_cap : (max_buf & pmask);
    if (overlap >= cap / 2ULL) overlap = (cap / 4ULL) & pmask;
    uint64_t step = (cap - overlap) & pmask;
    if (step == 0ULL) step = cap;

    uint32_t base_idx = d->n_chunks;
    uint64_t cur = 0ULL;
    uint32_t nc = 0u;
    while (cur < mlen) {
        if (!dev_grow_chunks_locked(d, base_idx + nc + 1u)) {
            for (uint32_t k = 0u; k < nc; ++k) {
                uint32_t rci = base_idx + k;
                if (d->weight_res_enabled && d->mmap_chunks[rci]) {
                    uint32_t sh = rci & (KONT_RES_SHARDS - 1u);
                    if (d->weight_res_sets[sh]) {
                        [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] removeAllocation:d->mmap_chunks[rci]];
                        d->weight_res_dirty[sh] = 1;
                    }
                }
                d->mmap_chunks[rci]  = nil;
                d->chunk_states[rci] = KONT_SLOT_FREE;
            }
            return 0;
        }
        uint64_t rem = mlen - cur;
        uint64_t clen = (rem <= cap) ? rem : cap;
        clen = (clen + ps - 1u) & pmask;
        if (cur + clen > mlen) clen = mlen - cur;
        id<MTLBuffer> b = [d->dev newBufferWithBytesNoCopy:(uint8_t *)mmap_base + cur
                                                    length:(NSUInteger)clen
                                                   options:MTLResourceStorageModeShared
                                               deallocator:nil];
        if (!b) {
            for (uint32_t k = 0u; k < nc; ++k) {
                uint32_t rci = base_idx + k;
                if (d->weight_res_enabled && d->mmap_chunks[rci]) {
                    uint32_t sh = rci & (KONT_RES_SHARDS - 1u);
                    if (d->weight_res_sets[sh]) {
                        [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] removeAllocation:d->mmap_chunks[rci]];
                        d->weight_res_dirty[sh] = 1;
                    }
                }
                d->mmap_chunks[rci]  = nil;
                d->chunk_states[rci] = KONT_SLOT_FREE;
            }
            return 0;
        }
        uint32_t ci = base_idx + nc;
        d->chunk_starts[ci]    = cur;
        d->chunk_lens[ci]      = clen;
        d->mmap_chunks[ci]     = b;
        d->chunk_states[ci]    = KONT_SLOT_LIVE;
        d->chunk_dedicated[ci] = 0u;
        d->chunk_mmaps[ci]     = mmap_idx;
        if (d->weight_res_enabled) {
            uint32_t sh = ci & (KONT_RES_SHARDS - 1u);
            if (d->weight_res_sets[sh]) {
                [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] addAllocation:b];
                d->weight_res_dirty[sh] = 1;
            }
        }
        nc++;
        if (cur + clen >= mlen) break;
        cur += step;
    }
    *out_base = base_idx;
    *out_n = nc;
    return nc > 0u;
}

static int dev_ensure_file_map_locked(kont_gpu_device_t *d, const char *file_path,
                                      int need_coarse_chunks) {
    int existing = -1;
    for (uint32_t i = 0u; i < d->n_mmaps; ++i) {
        if (d->mmaps[i].path && strcmp(d->mmaps[i].path, file_path) == 0) {
            existing = (int)i;
            break;
        }
    }
    if (existing >= 0) {
        if (need_coarse_chunks && d->mmaps[existing].n_chunks == 0u) {
            uint32_t cbase = 0u, nc = 0u;
            if (!dev_map_zc_chunks_locked(d, (uint32_t)existing,
                                          d->mmaps[existing].mmap_base,
                                          d->mmaps[existing].mmap_len,
                                          &cbase, &nc)) {
                return -1;
            }
            d->mmaps[existing].chunk_base = cbase;
            d->mmaps[existing].n_chunks   = nc;
            d->n_chunks += nc;
        }
        return existing;
    }
    if (!dev_grow_mmaps_locked(d, d->n_mmaps + 1u)) return -1;
    int fd = open(file_path, O_RDONLY);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0) { close(fd); return -1; }
    uint64_t mlen = (uint64_t)st.st_size;
#ifdef F_RDAHEAD
    (void)fcntl(fd, F_RDAHEAD, 1);
#endif
    void *base = mmap(NULL, (size_t)mlen, PROT_READ, MAP_SHARED, fd, 0);
    close(fd);
    if (base == MAP_FAILED) return -1;

    size_t plen = strlen(file_path);
    char *dup = (char *)malloc(plen + 1u);
    if (!dup) {
        munmap(base, (size_t)mlen);
        return -1;
    }
    memcpy(dup, file_path, plen + 1u);
    uint32_t idx = d->n_mmaps++;
    d->mmaps[idx].path       = dup;
    d->mmaps[idx].mmap_base  = base;
    d->mmaps[idx].mmap_len   = mlen;
    d->mmaps[idx].chunk_base = 0u;
    d->mmaps[idx].n_chunks   = 0u;
    if (need_coarse_chunks) {
        uint32_t cbase = 0u, nc = 0u;
        if (!dev_map_zc_chunks_locked(d, idx, base, mlen, &cbase, &nc)) {
            d->n_mmaps--;
            free(dup);
            munmap(base, (size_t)mlen);
            return -1;
        }
        d->mmaps[idx].chunk_base = cbase;
        d->mmaps[idx].n_chunks   = nc;
        d->n_chunks += nc;
    }
    return (int)idx;
}

static void dev_free_lazy_lib(kont_gpu_lazy_lib_t *lz) {
    if (!lz) return;
    free(lz->src);
    free(lz->preamble);
    for (uint32_t i = 0u; i < lz->n_slices; ++i) free(lz->slices[i].name);
    free(lz->slices);
    memset(lz, 0, sizeof(*lz));
}

static MTLCompileOptions *dev_make_compile_options(int32_t fast_math) {
    MTLCompileOptions *opts = [MTLCompileOptions new];
    /* Explicitly request the highest runtime-supported MSL version so device-scope
     * fences (`atomic_thread_fence(..., memory_order_seq_cst, thread_scope_device)`)
     * and `coherent(device)` compile identically even under host binaries linked
     * against an older macOS SDK (e.g. SDK 14.4 running on macOS 15+/26+). */
    NSOperatingSystemVersion os_ver = [[NSProcessInfo processInfo] operatingSystemVersion];
    if (os_ver.majorVersion >= 26) {
        opts.languageVersion = (MTLLanguageVersion)((4u << 16) + 0u);
    } else if (os_ver.majorVersion >= 15) {
        opts.languageVersion = (MTLLanguageVersion)((3u << 16) + 2u);
    }
    if (fast_math == 0) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        opts.fastMathEnabled = NO;
#pragma clang diagnostic pop
    }
    return opts;
}

static void dev_init_binary_archive(kont_gpu_device_t *d) {
    @autoreleasepool {
        NSArray<NSString *> *dirs = NSSearchPathForDirectoriesInDomains(
            NSCachesDirectory, NSUserDomainMask, YES);
        if (dirs.count == 0) return;
        NSString *cacheDir = [dirs.firstObject stringByAppendingPathComponent:@"kontinuum/metal"];
        [[NSFileManager defaultManager] createDirectoryAtPath:cacheDir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        NSOperatingSystemVersion os_ver = [[NSProcessInfo processInfo] operatingSystemVersion];
        const char *gname = d->dev.name ? d->dev.name.UTF8String : "metal";
        CC_SHA256_CTX ctx;
        CC_SHA256_Init(&ctx);
        const char *tag = "KONT_MTL_ARCHIVE_V1";
        CC_SHA256_Update(&ctx, tag, (CC_LONG)strlen(tag));
        CC_SHA256_Update(&ctx, gname, (CC_LONG)strlen(gname));
        int64_t maj = (int64_t)os_ver.majorVersion;
        int64_t min = (int64_t)os_ver.minorVersion;
        CC_SHA256_Update(&ctx, &maj, sizeof(maj));
        CC_SHA256_Update(&ctx, &min, sizeof(min));
        uint8_t digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256_Final(digest, &ctx);
        char hex[33];
        for (int i = 0; i < 16; ++i) snprintf(hex + i * 2, 3, "%02x", digest[i]);
        hex[32] = '\0';
        NSString *archPath = [cacheDir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"pso-archive-%s.metallib", hex]];
        d->bin_archive_path = archPath;
        d->bin_archive_dirty = 0;
        MTLBinaryArchiveDescriptor *adesc = [MTLBinaryArchiveDescriptor new];
        if ([[NSFileManager defaultManager] fileExistsAtPath:archPath]) {
            adesc.url = [NSURL fileURLWithPath:archPath];
        }
        NSError *err = nil;
        id<MTLBinaryArchive> arch = [d->dev newBinaryArchiveWithDescriptor:adesc error:&err];
        if (!arch && adesc.url != nil) {
            adesc.url = nil;
            arch = [d->dev newBinaryArchiveWithDescriptor:adesc error:&err];
        }
        d->bin_archive = arch;
    }
}

static void dev_flush_binary_archive_locked(kont_gpu_device_t *d) {
    if (!d->bin_archive || !d->bin_archive_dirty || !d->bin_archive_path) return;
    @autoreleasepool {
        NSString *tmpPath = [NSString stringWithFormat:@"%@.%d.%llu.tmp",
                             d->bin_archive_path, (int)getpid(),
                             (unsigned long long)(uintptr_t)pthread_self()];
        NSError *err = nil;
        if ([d->bin_archive serializeToURL:[NSURL fileURLWithPath:tmpPath] error:&err]) {
            if (rename(tmpPath.UTF8String, d->bin_archive_path.UTF8String) != 0) {
                unlink(tmpPath.UTF8String);
            }
        } else {
            unlink(tmpPath.UTF8String);
        }
        d->bin_archive_dirty = 0;
    }
}

/* Pure top-level MSL entry-point indexer (zero ML/model concepts): splits a
 * large translation unit into common preamble declarations + per-function
 * slices so only actually-dispatched PSOs pay Metal LLVM frontend compile cost. */
static inline int dev_is_ident(unsigned char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_';
}

static inline int dev_match_kw(const char *s, size_t n, size_t pos, const char *kw, size_t klen) {
    if (pos + klen > n) return 0;
    if (memcmp(s + pos, kw, klen) != 0) return 0;
    if (pos + klen < n && dev_is_ident((unsigned char)s[pos + klen])) return 0;
    return 1;
}

static int dev_parse_lazy_lib(const char *src, size_t n, int32_t fast_math, kont_gpu_lazy_lib_t *out) {
    memset(out, 0, sizeof(*out));
    char *copy = (char *)malloc(n + 1u);
    char *pre  = (char *)malloc(n + 1u);
    if (!copy || !pre) { free(copy); free(pre); return 0; }
    memcpy(copy, src, n);
    copy[n] = '\0';

    uint32_t cap = 64u, cnt = 0u;
    kont_gpu_msl_slice_t *slices = (kont_gpu_msl_slice_t *)calloc(cap, sizeof(*slices));
    if (!slices) { free(copy); free(pre); return 0; }

    size_t pre_len = 0u;
    size_t i = 0u;
    int depth = 0;
    int line_start = 1;
    while (i < n) {
        unsigned char c = (unsigned char)src[i];
        /* Skip line/block comments verbatim into preamble */
        if (c == '/' && i + 1u < n && src[i + 1u] == '/') {
            size_t j = i + 2u;
            while (j < n && src[j] != '\n') ++j;
            if (j < n) ++j;
            memcpy(pre + pre_len, src + i, j - i);
            pre_len += (j - i);
            i = j;
            line_start = 1;
            continue;
        }
        if (c == '/' && i + 1u < n && src[i + 1u] == '*') {
            size_t j = i + 2u;
            while (j + 1u < n && !(src[j] == '*' && src[j + 1u] == '/')) ++j;
            if (j + 1u < n) j += 2u; else j = n;
            memcpy(pre + pre_len, src + i, j - i);
            pre_len += (j - i);
            i = j;
            continue;
        }
        /* Detect top-level entry declaration: `kernel` + ws + `void` + ws + ident + '(' */
        if (depth == 0 && line_start && dev_match_kw(src, n, i, "kernel", 6u)) {
            size_t p = i + 6u;
            while (p < n && (src[p] == ' ' || src[p] == '\t')) ++p;
            if (p > i + 6u && dev_match_kw(src, n, p, "void", 4u)) {
                size_t q = p + 4u;
                while (q < n && (src[q] == ' ' || src[q] == '\t')) ++q;
                size_t nm0 = q;
                while (q < n && dev_is_ident((unsigned char)src[q])) ++q;
                size_t nm_len = q - nm0;
                size_t r = q;
                while (r < n && (src[r] == ' ' || src[r] == '\t' || src[r] == '\n' || src[r] == '\r')) ++r;
                if (nm_len > 0u && r < n && src[r] == '(') {
                    /* Scan forward to end of function body `{ ... }` */
                    size_t k = r;
                    int kd = 0;
                    int saw_brace = 0;
                    while (k < n) {
                        char ch = src[k];
                        if (ch == '/' && k + 1u < n && src[k + 1u] == '/') {
                            k += 2u;
                            while (k < n && src[k] != '\n') ++k;
                            continue;
                        }
                        if (ch == '/' && k + 1u < n && src[k + 1u] == '*') {
                            k += 2u;
                            while (k + 1u < n && !(src[k] == '*' && src[k + 1u] == '/')) ++k;
                            if (k + 1u < n) k += 2u; else k = n;
                            continue;
                        }
                        if (ch == '"' || ch == '\'') {
                            char qch = ch;
                            ++k;
                            while (k < n && src[k] != qch) {
                                if (src[k] == '\\' && k + 1u < n) k += 2u; else ++k;
                            }
                            if (k < n) ++k;
                            continue;
                        }
                        if (ch == '{') { ++kd; saw_brace = 1; }
                        else if (ch == '}') {
                            --kd;
                            if (saw_brace && kd == 0) { ++k; break; }
                        }
                        ++k;
                    }
                    if (saw_brace && kd == 0) {
                        while (k < n && (src[k] == ' ' || src[k] == '\t' || src[k] == '\r')) ++k;
                        if (k < n && src[k] == '\n') ++k;
                        if (cnt == cap) {
                            uint32_t ncap = cap * 2u;
                            kont_gpu_msl_slice_t *ns = (kont_gpu_msl_slice_t *)realloc(slices, ncap * sizeof(*ns));
                            if (!ns) {
                                for (uint32_t s = 0u; s < cnt; ++s) free(slices[s].name);
                                free(slices); free(copy); free(pre);
                                return 0;
                            }
                            slices = ns; cap = ncap;
                        }
                        char *nm = (char *)malloc(nm_len + 1u);
                        if (!nm) {
                            for (uint32_t s = 0u; s < cnt; ++s) free(slices[s].name);
                            free(slices); free(copy); free(pre);
                            return 0;
                        }
                        memcpy(nm, src + nm0, nm_len);
                        nm[nm_len] = '\0';
                        slices[cnt].name = nm;
                        slices[cnt].off  = i;
                        slices[cnt].len  = k - i;
                        ++cnt;
                        i = k;
                        line_start = 1;
                        continue;
                    }
                }
            }
        }
        /* Copy non-kernel byte to preamble and track brace depth */
        if (c == '"' || c == '\'') {
            char qch = (char)c;
            size_t j = i + 1u;
            while (j < n && src[j] != qch) {
                if (src[j] == '\\' && j + 1u < n) j += 2u; else ++j;
            }
            if (j < n) ++j;
            memcpy(pre + pre_len, src + i, j - i);
            pre_len += (j - i);
            i = j;
            line_start = 0;
            continue;
        }
        if (c == '{') ++depth;
        else if (c == '}' && depth > 0) --depth;
        pre[pre_len++] = (char)c;
        if (c == '\n') line_start = 1;
        else if (c != ' ' && c != '\t' && c != '\r') line_start = 0;
        ++i;
    }
    pre[pre_len] = '\0';
    if (cnt < 4u) {
        for (uint32_t s = 0u; s < cnt; ++s) free(slices[s].name);
        free(slices); free(copy); free(pre);
        return 0;
    }
    char *pre_trim = (char *)realloc(pre, pre_len + 1u);
    out->src          = copy;
    out->src_len      = n;
    out->preamble     = pre_trim ? pre_trim : pre;
    out->preamble_len = pre_len;
    out->slices       = slices;
    out->n_slices     = cnt;
    out->fast_math    = fast_math;
    return 1;
}

static char *dev_extract_lazy_unit_locked(const kont_gpu_lazy_lib_t *lz, const char *fn_name, int *is_single) {
    *is_single = 0;
    for (uint32_t i = 0u; i < lz->n_slices; ++i) {
        if (strcmp(lz->slices[i].name, fn_name) == 0) {
            size_t tot = lz->preamble_len + 1u + lz->slices[i].len;
            char *u = (char *)malloc(tot + 1u);
            if (!u) return NULL;
            memcpy(u, lz->preamble, lz->preamble_len);
            u[lz->preamble_len] = '\n';
            memcpy(u + lz->preamble_len + 1u, lz->src + lz->slices[i].off, lz->slices[i].len);
            u[tot] = '\0';
            *is_single = 1;
            return u;
        }
    }
    /* Fallback: function not found in slice table — copy full source */
    char *u = (char *)malloc(lz->src_len + 1u);
    if (!u) return NULL;
    memcpy(u, lz->src, lz->src_len + 1u);
    return u;
}

kont_gpu_device_t *kont_gpu_dev_create(void) {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev) return NULL;
    @autoreleasepool {
        kont_gpu_device_t *d = (kont_gpu_device_t *)calloc(1u, sizeof(*d));
        if (!d) return NULL;
        if (pthread_rwlock_init(&d->lock, NULL) != 0) {
            free(d);
            return NULL;
        }
        d->dev   = dev;
        d->queue = [d->dev newCommandQueue];
        d->dummy_buf = [d->dev newBufferWithLength:4096u options:MTLResourceStorageModeShared];
        if (!d->queue || !d->dummy_buf ||
            !dev_grow_mmaps_locked(d, KONT_INIT_MMAP_CAP) ||
            !dev_grow_chunks_locked(d, KONT_INIT_CHUNK_CAP) ||
            !dev_grow_bufs_locked(d, KONT_INIT_BUF_CAP) ||
            !dev_grow_weights_locked(d, KONT_INIT_WEIGHT_CAP) ||
            !dev_grow_psos_locked(d, KONT_INIT_PSO_CAP) ||
            !dev_grow_tickets_locked(d, KONT_INIT_TICKET_CAP)) {
            kont_gpu_dev_close(d);
            return NULL;
        }
        memset([d->dummy_buf contents], 0, 4096u);
        {
            Class rdesc_cls = NSClassFromString(@"MTLResidencySetDescriptor");
            if (rdesc_cls &&
                [d->dev respondsToSelector:@selector(newResidencySetWithDescriptor:error:)] &&
                [d->queue respondsToSelector:@selector(addResidencySet:)]) {
                int all_ok = 1;
                for (uint32_t sh = 0u; sh < KONT_RES_SHARDS; ++sh) {
                    id<KontMTLResidencySetDescProto> rdesc = (id<KontMTLResidencySetDescProto>)[rdesc_cls new];
                    rdesc.label = [NSString stringWithFormat:@"kont.weight_res_%u", sh];
                    rdesc.initialCapacity = 64u;
                    NSError *rerr = nil;
                    id<KontMTLResidencySetProto> rset = [(id)d->dev newResidencySetWithDescriptor:rdesc error:&rerr];
                    if (!rset) { all_ok = 0; break; }
                    [rset commit];
                    [(id)d->queue addResidencySet:rset];
                    d->weight_res_sets[sh]  = rset;
                    d->weight_res_dirty[sh] = 0;
                }
                if (all_ok) {
                    d->weight_res_enabled = 1;
                } else {
                    for (uint32_t sh = 0u; sh < KONT_RES_SHARDS; ++sh) {
                        if (d->weight_res_sets[sh]) {
                            id<KontMTLResidencySetProto> rset = (id<KontMTLResidencySetProto>)d->weight_res_sets[sh];
                            [(id)d->queue removeResidencySet:rset];
                            d->weight_res_sets[sh]  = nil;
                            d->weight_res_dirty[sh] = 0;
                        }
                    }
                    d->weight_res_enabled = 0;
                }
            }
        }
        dev_init_binary_archive(d);
        return d;
    }
}

void kont_gpu_dev_close(kont_gpu_device_t *d) {
    if (!d) return;
    @autoreleasepool {
        kont_gpu_dev_release_tickets(d);
        pthread_rwlock_wrlock(&d->lock);
        if (d->weight_res_enabled) {
            for (uint32_t sh = 0u; sh < KONT_RES_SHARDS; ++sh) {
                if (d->weight_res_sets[sh]) {
                    id<KontMTLResidencySetProto> rset = (id<KontMTLResidencySetProto>)d->weight_res_sets[sh];
                    if (d->queue && [d->queue respondsToSelector:@selector(removeResidencySet:)]) {
                        [(id)d->queue removeResidencySet:rset];
                    }
                    [rset removeAllAllocations];
                    [rset commit];
                    d->weight_res_sets[sh]  = nil;
                    d->weight_res_dirty[sh] = 0;
                }
            }
            d->weight_res_enabled = 0;
        }
        for (uint32_t i = 0u; i < d->n_chunks; ++i) {
            d->mmap_chunks[i] = nil;
        }
        free(d->mmap_chunks); free(d->chunk_starts); free(d->chunk_lens);
        free(d->chunk_states); free(d->chunk_dedicated); free(d->chunk_mmaps);
        for (uint32_t i = 0u; i < d->n_mmaps; ++i) {
            if (d->mmaps[i].mmap_base && d->mmaps[i].mmap_len > 0ULL) {
                munmap(d->mmaps[i].mmap_base, (size_t)d->mmaps[i].mmap_len);
            }
            free(d->mmaps[i].path);
        }
        free(d->mmaps);
        for (uint32_t i = 0u; i < d->n_bufs; ++i) {
            if (d->bufs[i]) [d->bufs[i] setPurgeableState:MTLPurgeableStateEmpty];
            d->bufs[i] = nil;
        }
        free(d->bufs); free(d->buf_states); free(d->buf_retire_epoch);
        free(d->weights); free(d->weight_states); free(d->weight_retire_epoch);
        for (uint32_t i = 0u; i < KONT_GPU_MAX_LIB_SLOTS; ++i) {
            d->libs[i] = nil;
            dev_free_lazy_lib(&d->lazy_libs[i]);
        }
        dev_flush_binary_archive_locked(d);
        d->bin_archive = nil;
        d->bin_archive_path = nil;
        for (uint32_t i = 0u; i < d->n_dyn_psos; ++i) {
            d->dyn_psos[i] = nil;
            free(d->pso_keys[i].fn_name);
        }
        free(d->dyn_psos); free(d->pso_keys);
        for (uint32_t i = 0u; i < d->cap_tickets; ++i) d->ticket_cbs[i] = nil;
        free(d->ticket_cbs); free(d->ticket_active); free(d->ticket_epochs);
        d->dummy_buf = nil;
        d->queue = nil;
        d->dev = nil;
        pthread_rwlock_unlock(&d->lock);
        pthread_rwlock_destroy(&d->lock);
        free(d);
    }
}

/* `n_bytes > 0`: allocate device buffer (`storage_kind`: 0=shared, 1=private),
 *                draining quiesced quarantine slots and recycling free slots first.
 * `n_bytes == 0`: epoch-quiesced buffer reclaim sentinel (`storage_kind` = `buf_id`
 *                 to retire). Returns 0 on success, -1 on invalid/already-freed id. */
int32_t kont_gpu_dev_alloc_buf(kont_gpu_device_t *d, uint64_t n_bytes, uint32_t storage_kind) {
    if (!d) return -1;
    if (n_bytes == 0ULL) {
        uint32_t bid = storage_kind;
        @autoreleasepool {
            pthread_rwlock_wrlock(&d->lock);
            dev_advance_epoch_and_drain_locked(d);
            if (bid >= d->n_bufs || d->buf_states[bid] != KONT_SLOT_LIVE) {
                pthread_rwlock_unlock(&d->lock);
                return -1;
            }
            if (d->n_active_tickets > 0u) {
                d->buf_states[bid] = KONT_SLOT_QUARANTINED;
                d->buf_retire_epoch[bid] = d->submit_epoch;
            } else {
                if (d->bufs[bid]) [d->bufs[bid] setPurgeableState:MTLPurgeableStateEmpty];
                d->bufs[bid] = nil;
                d->buf_states[bid] = KONT_SLOT_FREE;
                d->buf_retire_epoch[bid] = 0ULL;
            }
            pthread_rwlock_unlock(&d->lock);
            return 0;
        }
    }
    @autoreleasepool {
        /* storage_kind: 0 = shared zeroed, 1 = private, 2 = shared unzeroed (overwrite-before-read). */
        MTLResourceOptions opts = (storage_kind == 1u)
            ? MTLResourceStorageModePrivate : MTLResourceStorageModeShared;
        id<MTLBuffer> b = [d->dev newBufferWithLength:(NSUInteger)n_bytes options:opts];
        if (!b) return -1;
        if (storage_kind == 0u) memset([b contents], 0, (size_t)n_bytes);

        pthread_rwlock_wrlock(&d->lock);
        dev_advance_epoch_and_drain_locked(d);
        int32_t reuse_id = -1;
        for (uint32_t i = 0u; i < d->n_bufs; ++i) {
            if (d->buf_states[i] == KONT_SLOT_FREE) {
                reuse_id = (int32_t)i;
                break;
            }
        }
        uint32_t id = 0u;
        if (reuse_id >= 0) {
            id = (uint32_t)reuse_id;
        } else {
            if (!dev_grow_bufs_locked(d, d->n_bufs + 1u)) {
                pthread_rwlock_unlock(&d->lock);
                return -1;
            }
            id = d->n_bufs++;
        }
        d->bufs[id] = b;
        d->buf_states[id] = KONT_SLOT_LIVE;
        d->buf_retire_epoch[id] = 0ULL;
        pthread_rwlock_unlock(&d->lock);
        return (int32_t)id;
    }
}

static inline id<MTLBuffer> dev_resolve_handle_locked(kont_gpu_device_t *d, uint32_t handle, NSUInteger *out_off);

int32_t kont_gpu_dev_bind_file_range(kont_gpu_device_t *d,
                                     const char *file_path,
                                     uint64_t byte_off, uint64_t byte_len) {
    if (!d || byte_len == 0ULL) return -1;
    const uint64_t advise_flag    = (1ULL << 63);
    const uint64_t dedicated_flag = (1ULL << 62);
    const uint64_t unbind_flag    = (1ULL << 61);
    const uint64_t mmap_only_flag = (1ULL << 60);
    const uint64_t gpu_addr_flag  = (1ULL << 59);
    /* Write resolved 64-bit GPU virtual address into a UMA table slot (`bit 59`). */
    if ((byte_len & gpu_addr_flag) != 0ULL) {
        uint32_t dst_bid  = (uint32_t)(byte_off >> 32);
        uint32_t slot_idx = (uint32_t)(byte_off & 0xFFFFFFFFULL);
        uint32_t src_hdl  = (uint32_t)(byte_len & 0xFFFFFFFFULL);
        pthread_rwlock_rdlock(&d->lock);
        if (dst_bid >= d->n_bufs || d->buf_states[dst_bid] != KONT_SLOT_LIVE || !d->bufs[dst_bid]) {
            pthread_rwlock_unlock(&d->lock);
            return -1;
        }
        id<MTLBuffer> dst = d->bufs[dst_bid];
        void *ptr = [dst contents];
        if (!ptr || ((uint64_t)slot_idx + 1ULL) * 8ULL > (uint64_t)dst.length) {
            pthread_rwlock_unlock(&d->lock);
            return -2;
        }
        uint64_t gaddr = 0ULL;
        if (src_hdl != KONT_GPU_BUF_DUMMY) {
            NSUInteger bo = 0u;
            id<MTLBuffer> sb = dev_resolve_handle_locked(d, src_hdl, &bo);
            if (!sb) { pthread_rwlock_unlock(&d->lock); return -3; }
            gaddr = (uint64_t)[sb gpuAddress] + (uint64_t)bo;
        }
        ((uint64_t *)ptr)[slot_idx] = gaddr;
        pthread_rwlock_unlock(&d->lock);
        return 0;
    }
    /* Epoch-quiesced unbind of a dedicated zero-copy weight handle (`bit 61`). */
    if ((byte_len & unbind_flag) != 0ULL) {
        uint32_t wid = (uint32_t)byte_off;
        @autoreleasepool {
            pthread_rwlock_wrlock(&d->lock);
            dev_advance_epoch_and_drain_locked(d);
            if (wid >= d->n_weights || d->weight_states[wid] != KONT_SLOT_LIVE) {
                pthread_rwlock_unlock(&d->lock);
                return -1;
            }
            uint32_t ci = d->weights[wid].chunk;
            if (ci >= d->n_chunks) {
                pthread_rwlock_unlock(&d->lock);
                return -2;
            }
            if (!d->chunk_dedicated[ci]) {
                if (d->n_active_tickets > 0u) {
                    d->weight_states[wid]       = KONT_SLOT_QUARANTINED;
                    d->weight_retire_epoch[wid] = d->submit_epoch;
                } else {
                    d->weight_states[wid]       = KONT_SLOT_FREE;
                    d->weight_retire_epoch[wid] = 0ULL;
                    d->weights[wid].chunk       = 0u;
                    d->weights[wid].off         = 0ULL;
                    d->weights[wid].n_bytes     = 0ULL;
                }
                pthread_rwlock_unlock(&d->lock);
                return 0;
            }
            if (d->n_active_tickets > 0u) {
                d->weight_states[wid]       = KONT_SLOT_QUARANTINED;
                d->weight_retire_epoch[wid] = d->submit_epoch;
                d->chunk_states[ci]         = KONT_SLOT_QUARANTINED;
            } else {
                if (d->weight_res_enabled && d->mmap_chunks[ci]) {
                    uint32_t sh = ci & (KONT_RES_SHARDS - 1u);
                    if (d->weight_res_sets[sh]) {
                        [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] removeAllocation:d->mmap_chunks[ci]];
                        d->weight_res_dirty[sh] = 1;
                    }
                }
                d->mmap_chunks[ci]          = nil;
                d->chunk_states[ci]         = KONT_SLOT_FREE;
                d->chunk_dedicated[ci]      = 0u;
                d->chunk_starts[ci]         = 0ULL;
                d->chunk_lens[ci]           = 0ULL;
                d->chunk_mmaps[ci]          = 0u;
                d->weight_states[wid]       = KONT_SLOT_FREE;
                d->weight_retire_epoch[wid] = 0ULL;
                d->weights[wid].chunk       = 0u;
                d->weights[wid].off         = 0ULL;
                d->weights[wid].n_bytes     = 0ULL;
            }
            pthread_rwlock_unlock(&d->lock);
            return 0;
        }
    }
    if (!file_path || !file_path[0]) return -1;
    /* Lazily map read-only file without creating any MTLBuffer (`bit 60`), returning mmap_idx. */
    if ((byte_len & mmap_only_flag) != 0ULL) {
        pthread_rwlock_wrlock(&d->lock);
        int ri = dev_ensure_file_map_locked(d, file_path, 0);
        pthread_rwlock_unlock(&d->lock);
        return (ri >= 0) ? (int32_t)ri : -2;
    }
    if ((byte_len & advise_flag) != 0ULL) {
        uint64_t advise_len = byte_len & ~advise_flag;
        if (advise_len == 0ULL) return -1;
        pthread_rwlock_rdlock(&d->lock);
        int ri = -1;
        for (uint32_t i = 0u; i < d->n_mmaps; ++i) {
            if (d->mmaps[i].path && strcmp(d->mmaps[i].path, file_path) == 0) {
                ri = (int)i;
                break;
            }
        }
        if (ri < 0) { pthread_rwlock_unlock(&d->lock); return -2; }
        const kont_gpu_mmap_reg_t *reg = &d->mmaps[ri];
        if (!reg->mmap_base || byte_off > reg->mmap_len || advise_len > reg->mmap_len - byte_off) {
            pthread_rwlock_unlock(&d->lock);
            return -3;
        }
        size_t ps = (size_t)sysconf(_SC_PAGESIZE);
        uint64_t pmask = ~(uint64_t)(ps - 1u);
        uint64_t aoff = byte_off & pmask;
        uint64_t aend = ((byte_off + advise_len) + ps - 1u) & pmask;
        if (aend > reg->mmap_len) aend = reg->mmap_len;
        uint64_t alen = (aend > aoff) ? (aend - aoff) : 0ULL;
        int rc = (alen > 0ULL) ? madvise((uint8_t *)reg->mmap_base + aoff, (size_t)alen, MADV_WILLNEED) : 0;
        pthread_rwlock_unlock(&d->lock);
        return (rc == 0) ? 0 : -4;
    }
    int is_dedicated = ((byte_len & dedicated_flag) != 0ULL) ? 1 : 0;
    uint64_t real_len = is_dedicated ? (byte_len & ~dedicated_flag) : byte_len;
    if (real_len == 0ULL) return -1;
    @autoreleasepool {
        pthread_rwlock_wrlock(&d->lock);
        dev_advance_epoch_and_drain_locked(d);
        int ri = dev_ensure_file_map_locked(d, file_path, is_dedicated ? 0 : 1);
        if (ri < 0) { pthread_rwlock_unlock(&d->lock); return -2; }
        const kont_gpu_mmap_reg_t *reg = &d->mmaps[ri];
        if (byte_off > reg->mmap_len || real_len > reg->mmap_len - byte_off) {
            pthread_rwlock_unlock(&d->lock);
            return -3;
        }
        if (!is_dedicated) {
            for (uint32_t k = 0u; k < reg->n_chunks; ++k) {
                uint32_t ci = reg->chunk_base + k;
                if (d->chunk_states[ci] != KONT_SLOT_LIVE || d->chunk_dedicated[ci]) continue;
                uint64_t cs = d->chunk_starts[ci], cl = d->chunk_lens[ci];
                if (byte_off >= cs && byte_off + real_len <= cs + cl) {
                    uint64_t rel_off = byte_off - cs;
                    for (uint32_t w = 0u; w < d->n_weights; ++w) {
                        if (d->weight_states[w] == KONT_SLOT_LIVE &&
                            d->weights[w].chunk == ci &&
                            d->weights[w].off == rel_off &&
                            d->weights[w].n_bytes == real_len) {
                            pthread_rwlock_unlock(&d->lock);
                            return (int32_t)w;
                        }
                    }
                    int32_t reuse_w = -1;
                    for (uint32_t w = 0u; w < d->n_weights; ++w) {
                        if (d->weight_states[w] == KONT_SLOT_FREE) { reuse_w = (int32_t)w; break; }
                    }
                    uint32_t wid = 0u;
                    if (reuse_w >= 0) {
                        wid = (uint32_t)reuse_w;
                    } else {
                        if (!dev_grow_weights_locked(d, d->n_weights + 1u)) {
                            pthread_rwlock_unlock(&d->lock);
                            return -1;
                        }
                        wid = d->n_weights++;
                    }
                    d->weights[wid].chunk       = ci;
                    d->weights[wid].off         = rel_off;
                    d->weights[wid].n_bytes     = real_len;
                    d->weight_states[wid]       = KONT_SLOT_LIVE;
                    d->weight_retire_epoch[wid] = 0ULL;
                    pthread_rwlock_unlock(&d->lock);
                    return (int32_t)wid;
                }
            }
        }
        /* Dedicated page-aligned zero-copy MTLBuffer covering STRICTLY this byte span
         * (used for `bit 62` per-slice zero-copy residency and oversized spans). */
        size_t ps = (size_t)sysconf(_SC_PAGESIZE);
        uint64_t pmask = ~(uint64_t)(ps - 1u);
        uint64_t aligned_off = byte_off & pmask;
        uint64_t rel_off = byte_off - aligned_off;
        uint64_t span_end = byte_off + real_len;
        uint64_t aligned_end = (span_end + ps - 1u) & pmask;
        if (aligned_end > reg->mmap_len) aligned_end = reg->mmap_len;
        uint64_t aligned_len = aligned_end - aligned_off;
        /* Exact dedup across live chunks belonging to the same mapped file `ri` */
        for (uint32_t w = 0u; w < d->n_weights; ++w) {
            if (d->weight_states[w] != KONT_SLOT_LIVE) continue;
            uint32_t ci = d->weights[w].chunk;
            if (ci < d->n_chunks &&
                d->chunk_states[ci] == KONT_SLOT_LIVE &&
                d->chunk_dedicated[ci] == (uint8_t)is_dedicated &&
                d->chunk_mmaps[ci] == (uint32_t)ri &&
                d->mmap_chunks[ci] != nil &&
                d->chunk_starts[ci] == aligned_off &&
                d->chunk_lens[ci] == aligned_len &&
                d->weights[w].off == rel_off &&
                d->weights[w].n_bytes == real_len) {
                pthread_rwlock_unlock(&d->lock);
                return (int32_t)w;
            }
        }
        int32_t reuse_c = -1;
        for (uint32_t i = 0u; i < d->n_chunks; ++i) {
            if (d->chunk_states[i] == KONT_SLOT_FREE) { reuse_c = (int32_t)i; break; }
        }
        int32_t reuse_w = -1;
        for (uint32_t w = 0u; w < d->n_weights; ++w) {
            if (d->weight_states[w] == KONT_SLOT_FREE) { reuse_w = (int32_t)w; break; }
        }
        if ((reuse_c < 0 && !dev_grow_chunks_locked(d, d->n_chunks + 1u)) ||
            (reuse_w < 0 && !dev_grow_weights_locked(d, d->n_weights + 1u))) {
            pthread_rwlock_unlock(&d->lock);
            return -1;
        }
        id<MTLBuffer> tb = [d->dev newBufferWithBytesNoCopy:(uint8_t *)reg->mmap_base + aligned_off
                                                    length:(NSUInteger)aligned_len
                                                   options:MTLResourceStorageModeShared
                                               deallocator:nil];
        if (!tb) {
            pthread_rwlock_unlock(&d->lock);
            return -4;
        }
        uint32_t ci  = (reuse_c >= 0) ? (uint32_t)reuse_c : d->n_chunks++;
        uint32_t wid = (reuse_w >= 0) ? (uint32_t)reuse_w : d->n_weights++;
        d->chunk_starts[ci]         = aligned_off;
        d->chunk_lens[ci]           = aligned_len;
        d->mmap_chunks[ci]          = tb;
        d->chunk_states[ci]         = KONT_SLOT_LIVE;
        d->chunk_dedicated[ci]      = (uint8_t)is_dedicated;
        if (is_dedicated && d->weight_res_enabled) {
            uint32_t sh = ci & (KONT_RES_SHARDS - 1u);
            if (d->weight_res_sets[sh]) {
                [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] addAllocation:tb];
                d->weight_res_dirty[sh] = 1;
            }
        }
        d->chunk_mmaps[ci]          = (uint32_t)ri;
        d->weights[wid].chunk       = ci;
        d->weights[wid].off         = rel_off;
        d->weights[wid].n_bytes     = real_len;
        d->weight_states[wid]       = KONT_SLOT_LIVE;
        d->weight_retire_epoch[wid] = 0ULL;
        pthread_rwlock_unlock(&d->lock);
        return (int32_t)wid;
    }
}

int32_t kont_gpu_dev_write_buf(kont_gpu_device_t *d, uint32_t buf_id,
                               uint64_t off, const void *src, uint64_t nb) {
    if (!d || !src) return -1;
    pthread_rwlock_rdlock(&d->lock);
    if (buf_id >= d->n_bufs || d->buf_states[buf_id] != KONT_SLOT_LIVE || !d->bufs[buf_id]) {
        pthread_rwlock_unlock(&d->lock);
        return -1;
    }
    id<MTLBuffer> buf = d->bufs[buf_id];
    pthread_rwlock_unlock(&d->lock);
    if (off > (uint64_t)buf.length || nb > (uint64_t)buf.length - off) return -2;
    void *dst = [buf contents];
    if (!dst) return -3;
    memcpy((uint8_t *)dst + off, src, (size_t)nb);
    return 0;
}

int32_t kont_gpu_dev_read_buf(kont_gpu_device_t *d, uint32_t buf_id,
                              uint64_t off, void *dst, uint64_t nb) {
    if (!d || !dst) return -1;
    pthread_rwlock_rdlock(&d->lock);
    if (buf_id >= d->n_bufs || d->buf_states[buf_id] != KONT_SLOT_LIVE || !d->bufs[buf_id]) {
        pthread_rwlock_unlock(&d->lock);
        return -1;
    }
    id<MTLBuffer> buf = d->bufs[buf_id];
    pthread_rwlock_unlock(&d->lock);
    if (off > (uint64_t)buf.length || nb > (uint64_t)buf.length - off) return -2;
    const void *src = [buf contents];
    if (!src) return -3;
    memcpy(dst, (const uint8_t *)src + off, (size_t)nb);
    return 0;
}

int32_t kont_gpu_dev_copy_buf(kont_gpu_device_t *sd, uint32_t sb, uint64_t so,
                              kont_gpu_device_t *dd, uint32_t db, uint64_t doff,
                              uint64_t nb) {
    if (!sd || !dd) return -1;
    /* Blind read-only mmap-to-buffer copy sentinel (`bit 31` in `src_buf_id`;
     * optional `bit 30` evicts strictly interior aligned cold mmap pages via
     * `MADV_DONTNEED` after copy so over-RAM streaming never triggers swapouts). */
    if ((sb & 0x80000000u) != 0u) {
        uint32_t evict_cold = ((sb & 0x40000000u) != 0u) ? 1u : 0u;
        uint32_t mi = sb & 0x3FFFFFFFu;
        const uint8_t *mbase = NULL;
        uint64_t mlen = 0ULL;
        id<MTLBuffer> dbuf = nil;
        pthread_rwlock_rdlock(&sd->lock);
        if (mi < sd->n_mmaps && sd->mmaps[mi].mmap_base) {
            mbase = (const uint8_t *)sd->mmaps[mi].mmap_base;
            mlen  = sd->mmaps[mi].mmap_len;
        }
        pthread_rwlock_unlock(&sd->lock);
        pthread_rwlock_rdlock(&dd->lock);
        if (db < dd->n_bufs && dd->buf_states[db] == KONT_SLOT_LIVE) dbuf = dd->bufs[db];
        pthread_rwlock_unlock(&dd->lock);
        if (!mbase || !dbuf) return -2;
        if (so > mlen || nb > mlen - so ||
            doff > (uint64_t)dbuf.length || nb > (uint64_t)dbuf.length - doff) return -3;
        uint8_t *dp = (uint8_t *)[dbuf contents];
        if (!dp) return -4;
        if (nb >= (512ULL * 1024ULL)) {
            const size_t n_stripes = (nb >= (1024ULL * 1024ULL)) ? 4u : 2u;
            const size_t chunk = ((size_t)nb + n_stripes - 1u) / n_stripes;
            const uint8_t *src0 = mbase + so;
            uint8_t *dst0 = dp + doff;
            dispatch_apply(n_stripes, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(size_t k) {
                size_t off = k * chunk;
                if (off < (size_t)nb) {
                    size_t len = (off + chunk <= (size_t)nb) ? chunk : ((size_t)nb - off);
                    memcpy(dst0 + off, src0 + off, len);
                }
            });
        } else if (nb > 0ULL) {
            memcpy(dp + doff, mbase + so, (size_t)nb);
        }
        if (evict_cold && nb > 0ULL) {
            size_t ps = (size_t)sysconf(_SC_PAGESIZE);
            uint64_t pmask = ~(uint64_t)(ps - 1u);
            uint64_t aoff = (so + ps - 1u) & pmask;
            uint64_t aend = (so + nb) & pmask;
            if (aend > aoff) {
                (void)madvise((uint8_t *)mbase + aoff, (size_t)(aend - aoff), MADV_DONTNEED);
            }
        }
        return 0;
    }
    id<MTLBuffer> sbuf = nil, dbuf = nil;
    pthread_rwlock_rdlock(&sd->lock);
    if (sb < sd->n_bufs && sd->buf_states[sb] == KONT_SLOT_LIVE) sbuf = sd->bufs[sb];
    pthread_rwlock_unlock(&sd->lock);
    pthread_rwlock_rdlock(&dd->lock);
    if (db < dd->n_bufs && dd->buf_states[db] == KONT_SLOT_LIVE) dbuf = dd->bufs[db];
    pthread_rwlock_unlock(&dd->lock);
    if (!sbuf || !dbuf) return -2;
    if (so > (uint64_t)sbuf.length || nb > (uint64_t)sbuf.length - so ||
        doff > (uint64_t)dbuf.length || nb > (uint64_t)dbuf.length - doff) return -3;
    void *sp = [sbuf contents], *dp = [dbuf contents];
    if (sp && dp) {
        memcpy((uint8_t *)dp + doff, (const uint8_t *)sp + so, (size_t)nb);
        return 0;
    }
    @autoreleasepool {
        id<MTLCommandBuffer> cb = [dd->queue commandBuffer];
        id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
        [bl copyFromBuffer:sbuf sourceOffset:(NSUInteger)so
                  toBuffer:dbuf destinationOffset:(NSUInteger)doff size:(NSUInteger)nb];
        [bl endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (cb.status == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

int32_t kont_gpu_dev_load_library(kont_gpu_device_t *d, uint32_t lib_slot,
                                  const char *shader_src, int32_t fast_math) {
    if (!d || !shader_src || lib_slot >= KONT_GPU_MAX_LIB_SLOTS) return -1;
    size_t src_len = strlen(shader_src);
    /* Multi-kernel translation units (>16 KiB, including ~74 KiB base_msl and
     * ~3 MiB batch_msl) are indexed lazily into preamble + per-entry slices so
     * unused kernels pay zero Metal frontend cost and hit MTLBinaryArchive. */
    if (src_len > 16384u) {
        kont_gpu_lazy_lib_t lz;
        if (dev_parse_lazy_lib(shader_src, src_len, fast_math, &lz)) {
            pthread_rwlock_wrlock(&d->lock);
            dev_free_lazy_lib(&d->lazy_libs[lib_slot]);
            d->lazy_libs[lib_slot] = lz;
            d->libs[lib_slot] = nil;
            d->lib_gens[lib_slot]++;
            pthread_rwlock_unlock(&d->lock);
            return 0;
        }
    }
    @autoreleasepool {
        NSString *src = [NSString stringWithUTF8String:shader_src];
        if (!src) return -2;
        MTLCompileOptions *opts = dev_make_compile_options(fast_math);
        NSError *err = nil;
        /* Compile shader library outside lock to avoid blocking concurrent submissions */
        id<MTLLibrary> lib = [d->dev newLibraryWithSource:src options:opts error:&err];
        if (!lib) {
            fprintf(stderr, "[gpu-dev] shader library slot=%u compile failed: %s\n",
                    lib_slot, err ? err.localizedDescription.UTF8String : "unknown");
            return -3;
        }
        pthread_rwlock_wrlock(&d->lock);
        dev_free_lazy_lib(&d->lazy_libs[lib_slot]);
        d->libs[lib_slot] = lib;
        d->lib_gens[lib_slot]++;
        pthread_rwlock_unlock(&d->lock);
        return 0;
    }
}

static int32_t dev_find_pso_locked(const kont_gpu_device_t *d, uint32_t lib_slot,
                                   uint32_t lib_gen, const char *fn_name,
                                   int32_t has_c0, uint32_t c0,
                                   int32_t has_c1, uint32_t c1) {
    for (uint32_t i = 0u; i < d->n_dyn_psos; ++i) {
        const kont_gpu_pso_key_t *k = &d->pso_keys[i];
        if (k->lib_slot == lib_slot && k->lib_gen == lib_gen &&
            k->has_c0 == has_c0 && (!has_c0 || k->c0 == c0) &&
            k->has_c1 == has_c1 && (!has_c1 || k->c1 == c1) &&
            k->fn_name && strcmp(k->fn_name, fn_name) == 0 &&
            d->dyn_psos[i] != nil) {
            return (int32_t)i;
        }
    }
    return -1;
}

int32_t kont_gpu_dev_resolve_pso(kont_gpu_device_t *d, uint32_t lib_slot,
                                 const char *fn_name,
                                 int32_t has_c0, uint32_t c0,
                                 int32_t has_c1, uint32_t c1) {
    if (!d || !fn_name || lib_slot >= KONT_GPU_MAX_LIB_SLOTS) return -1;
    @autoreleasepool {
        pthread_rwlock_rdlock(&d->lock);
        id<MTLLibrary> lib = d->libs[lib_slot];
        uint32_t lgen = d->lib_gens[lib_slot];
        int has_lazy = (d->lazy_libs[lib_slot].n_slices > 0u);
        if (!lib && !has_lazy) { pthread_rwlock_unlock(&d->lock); return -1; }
        int32_t hit = dev_find_pso_locked(d, lib_slot, lgen, fn_name, has_c0, c0, has_c1, c1);
        if (hit >= 0) { pthread_rwlock_unlock(&d->lock); return hit; }
        char *unit_src = NULL;
        int32_t unit_fm = 1;
        int is_single = 0;
        if (!lib && has_lazy) {
            unit_fm = d->lazy_libs[lib_slot].fast_math;
            unit_src = dev_extract_lazy_unit_locked(&d->lazy_libs[lib_slot], fn_name, &is_single);
        }
        id<MTLBinaryArchive> arch = d->bin_archive;
        pthread_rwlock_unlock(&d->lock);

        /* Compile shader slice + pipeline state outside lock */
        NSError *err = nil;
        if (!lib) {
            if (!unit_src) return -2;
            NSString *usrc = [NSString stringWithUTF8String:unit_src];
            free(unit_src);
            if (!usrc) return -2;
            MTLCompileOptions *opts = dev_make_compile_options(unit_fm);
            lib = [d->dev newLibraryWithSource:usrc options:opts error:&err];
            if (!lib) {
                fprintf(stderr, "[gpu-dev] lazy compile fn=%s slot=%u failed: %s\n",
                        fn_name, lib_slot, err ? err.localizedDescription.UTF8String : "unknown");
                return -3;
            }
            if (!is_single) {
                pthread_rwlock_wrlock(&d->lock);
                if (d->lib_gens[lib_slot] == lgen && !d->libs[lib_slot]) {
                    d->libs[lib_slot] = lib;
                }
                pthread_rwlock_unlock(&d->lock);
            }
        }
        NSString *ns = [NSString stringWithUTF8String:fn_name];
        if (!ns) return -2;
        id<MTLFunction> fn = nil;
        if (has_c0 || has_c1) {
            MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
            if (has_c0) { [fc setConstantValue:&c0 type:MTLDataTypeUInt atIndex:0]; }
            if (has_c1) { bool vb = (c1 != 0u); [fc setConstantValue:&vb type:MTLDataTypeBool atIndex:1]; }
            fn = [lib newFunctionWithName:ns constantValues:fc error:&err];
        } else {
            fn = [lib newFunctionWithName:ns];
        }
        if (!fn) {
            fprintf(stderr, "[gpu-dev] resolve_pso fn=%s slot=%u c0=%u failed: %s\n",
                    fn_name, lib_slot, c0, err ? err.localizedDescription.UTF8String : "not found");
            return -3;
        }
        id<MTLComputePipelineState> pso = nil;
        int arch_miss = 0;
        MTLComputePipelineDescriptor *pdesc = nil;
        if (arch) {
            pdesc = [MTLComputePipelineDescriptor new];
            pdesc.computeFunction = fn;
            pdesc.binaryArchives = @[arch];
            pso = [d->dev newComputePipelineStateWithDescriptor:pdesc
                                                        options:MTLPipelineOptionFailOnBinaryArchiveMiss
                                                     reflection:nil
                                                          error:nil];
            if (!pso) {
                arch_miss = 1;
                pso = [d->dev newComputePipelineStateWithDescriptor:pdesc
                                                            options:0
                                                         reflection:nil
                                                              error:&err];
            }
        } else {
            pso = [d->dev newComputePipelineStateWithFunction:fn error:&err];
        }
        if (!pso) return -4;

        pthread_rwlock_wrlock(&d->lock);
        if (arch_miss && d->bin_archive && pdesc) {
            NSError *aerr = nil;
            if ([d->bin_archive addComputePipelineFunctionsWithDescriptor:pdesc error:&aerr]) {
                d->bin_archive_dirty++;
                if (d->bin_archive_dirty >= 16) {
                    dev_flush_binary_archive_locked(d);
                }
            }
        }
        /* Double-checked dedup under write lock */
        hit = dev_find_pso_locked(d, lib_slot, lgen, fn_name, has_c0, c0, has_c1, c1);
        if (hit >= 0) { pthread_rwlock_unlock(&d->lock); return hit; }
        if (!dev_grow_psos_locked(d, d->n_dyn_psos + 1u)) {
            pthread_rwlock_unlock(&d->lock);
            return -1;
        }
        size_t flen = strlen(fn_name);
        char *fdup = (char *)malloc(flen + 1u);
        if (!fdup) { pthread_rwlock_unlock(&d->lock); return -1; }
        memcpy(fdup, fn_name, flen + 1u);
        uint32_t id = d->n_dyn_psos++;
        d->dyn_psos[id] = pso;
        d->pso_keys[id].lib_slot = lib_slot;
        d->pso_keys[id].lib_gen  = lgen;
        d->pso_keys[id].has_c0   = has_c0;
        d->pso_keys[id].c0       = c0;
        d->pso_keys[id].has_c1   = has_c1;
        d->pso_keys[id].c1       = c1;
        d->pso_keys[id].fn_name  = fdup;
        pthread_rwlock_unlock(&d->lock);
        return (int32_t)id;
    }
}

/* Fail-closed handle resolution: ONLY explicit `KONT_GPU_BUF_DUMMY` resolves to
 * `dummy_buf`; any freed/quarantined/out-of-bounds handle returns `nil` (`-9`). */
static inline id<MTLBuffer> dev_resolve_handle_locked(kont_gpu_device_t *d, uint32_t h, NSUInteger *base_off) {
    *base_off = 0u;
    if (h == KONT_GPU_BUF_DUMMY) return d->dummy_buf;
    uint32_t tag = h & KONT_GPU_BUF_TAG_MASK;
    uint32_t idx = h & KONT_GPU_BUF_IDX_MASK;
    if (tag == KONT_GPU_BUF_WEIGHT) {
        if (idx < d->n_weights && d->weight_states[idx] == KONT_SLOT_LIVE) {
            const kont_gpu_wref_t *w = &d->weights[idx];
            if (w->chunk < d->n_chunks &&
                d->chunk_states[w->chunk] == KONT_SLOT_LIVE &&
                d->mmap_chunks[w->chunk]) {
                *base_off = (NSUInteger)w->off;
                return d->mmap_chunks[w->chunk];
            }
        }
        return nil;
    }
    if (idx < d->n_bufs && d->buf_states[idx] == KONT_SLOT_LIVE && d->bufs[idx]) {
        return d->bufs[idx];
    }
    return nil;
}

int32_t kont_gpu_dev_submit_tape(kont_gpu_device_t *d,
                                 const void *tape_bytes,
                                 uint32_t n_dispatches) {
    if (!d || (!tape_bytes && n_dispatches > 0u)) return -1;
    @autoreleasepool {
        pthread_rwlock_wrlock(&d->lock);
        int32_t slot = -1;
        for (uint32_t k = 0u; k < d->cap_tickets; ++k) {
            uint32_t cand = (d->ticket_next + k) % d->cap_tickets;
            if (!d->ticket_active[cand]) {
                slot = (int32_t)cand;
                d->ticket_next = (cand + 1u) % d->cap_tickets;
                break;
            }
        }
        if (slot < 0) {
            uint32_t old_cap = d->cap_tickets;
            if (dev_grow_tickets_locked(d, old_cap + 1u)) {
                slot = (int32_t)old_cap;
                d->ticket_next = (old_cap + 1u) % d->cap_tickets;
            } else {
                pthread_rwlock_unlock(&d->lock);
                return -6;
            }
        }

        if (n_dispatches == 0u) {
            d->ticket_cbs[slot]    = nil;
            d->ticket_active[slot] = 1u;
            d->ticket_epochs[slot] = d->submit_epoch;
            pthread_rwlock_unlock(&d->lock);
            return slot;
        }
        const kont_gpu_dispatch_t *ds = (const kont_gpu_dispatch_t *)tape_bytes;
        id<MTLCommandBuffer> cb = [d->queue commandBuffer];
        if (!cb) { pthread_rwlock_unlock(&d->lock); return -7; }
        id<MTLComputeCommandEncoder> enc = nil;
        for (uint32_t i = 0u; i < n_dispatches; ++i) {
            const kont_gpu_dispatch_t *c = &ds[i];
            if (c->kind == KONT_GPU_DISP_BLIT_COPY) {
                if (enc) { [enc endEncoding]; enc = nil; }
                NSUInteger so = 0u, doff = 0u;
                id<MTLBuffer> sb = dev_resolve_handle_locked(d, c->buf_ids[0], &so);
                id<MTLBuffer> db = dev_resolve_handle_locked(d, c->buf_ids[1], &doff);
                if (!sb || !db) { pthread_rwlock_unlock(&d->lock); return -9; }
                so += (NSUInteger)c->buf_off[0];
                doff += (NSUInteger)c->buf_off[1];
                NSUInteger max_sz = (so < sb.length && doff < db.length)
                    ? ((sb.length - so < db.length - doff) ? (sb.length - so) : (db.length - doff)) : 0u;
                NSUInteger sz = (c->grid[0] == 0u) ? max_sz : (NSUInteger)c->grid[0];
                if (sz > 0u && sz <= max_sz) {
                    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                    [bl copyFromBuffer:sb sourceOffset:so toBuffer:db destinationOffset:doff size:sz];
                    [bl endEncoding];
                }
                continue;
            }
            if (c->kind == KONT_GPU_DISP_BLIT_ZERO) {
                if (enc) { [enc endEncoding]; enc = nil; }
                NSUInteger doff = 0u;
                id<MTLBuffer> db = dev_resolve_handle_locked(d, c->buf_ids[0], &doff);
                if (!db) { pthread_rwlock_unlock(&d->lock); return -9; }
                doff += (NSUInteger)c->buf_off[0];
                NSUInteger max_sz = (doff < db.length) ? (db.length - doff) : 0u;
                NSUInteger sz = (c->grid[0] == 0u) ? max_sz : (NSUInteger)c->grid[0];
                if (sz > 0u && sz <= max_sz) {
                    id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
                    [bl fillBuffer:db range:NSMakeRange(doff, sz) value:0];
                    [bl endEncoding];
                }
                continue;
            }
            if (c->kind == KONT_GPU_DISP_USE_WEIGHTS) {
                if (d->weight_res_enabled) {
                    for (uint32_t sh = 0u; sh < KONT_RES_SHARDS; ++sh) {
                        if (d->weight_res_dirty[sh] && d->weight_res_sets[sh]) {
                            [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] commit];
                            d->weight_res_dirty[sh] = 0;
                        }
                    }
                    continue;
                }
                if (!enc) enc = [cb computeCommandEncoder];
                __unsafe_unretained id<MTLResource> batch[256];
                NSUInteger nb_use = 0u;
                for (uint32_t ci = 0u; ci < d->n_chunks; ++ci) {
                    if (d->chunk_states[ci] == KONT_SLOT_LIVE && d->mmap_chunks[ci]) {
                        batch[nb_use++] = d->mmap_chunks[ci];
                        if (nb_use == 256u) {
                            [enc useResources:batch count:nb_use usage:MTLResourceUsageRead];
                            nb_use = 0u;
                        }
                    }
                }
                if (nb_use > 0u) {
                    [enc useResources:batch count:nb_use usage:MTLResourceUsageRead];
                }
                continue;
            }
            if (c->pso_id >= d->n_dyn_psos || !d->dyn_psos[c->pso_id]) {
                if (enc) [enc endEncoding];
                pthread_rwlock_unlock(&d->lock);
                return -8;
            }
            if (!enc) enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:d->dyn_psos[c->pso_id]];
            uint32_t nb = (c->n_bufs <= KONT_GPU_DISP_MAX_BUFS) ? c->n_bufs : KONT_GPU_DISP_MAX_BUFS;
            for (uint32_t j = 0u; j < nb; ++j) {
                NSUInteger bo = 0u;
                id<MTLBuffer> buf = dev_resolve_handle_locked(d, c->buf_ids[j], &bo);
                if (!buf) {
                    [enc endEncoding];
                    pthread_rwlock_unlock(&d->lock);
                    return -9;
                }
                [enc setBuffer:buf offset:bo + (NSUInteger)c->buf_off[j] atIndex:(NSUInteger)c->buf_slot[j]];
            }
            uint32_t ni = (c->n_imms <= KONT_GPU_DISP_MAX_IMMS) ? c->n_imms : KONT_GPU_DISP_MAX_IMMS;
            for (uint32_t j = 0u; j < ni; ++j) {
                uint32_t io = c->imm_off[j], il = c->imm_len[j];
                if (io + il <= KONT_GPU_DISP_IMM_BYTES && il > 0u) {
                    [enc setBytes:c->imm_data + io length:(NSUInteger)il atIndex:(NSUInteger)c->imm_slot[j]];
                }
            }
            MTLSize blk = MTLSizeMake(c->block[0], c->block[1], c->block[2]);
            if (c->kind == KONT_GPU_DISP_THREADS) {
                [enc dispatchThreads:MTLSizeMake(c->grid[0], c->grid[1], c->grid[2]) threadsPerThreadgroup:blk];
            } else if (c->kind == KONT_GPU_DISP_INDIRECT) {
                NSUInteger io = 0u;
                id<MTLBuffer> ib = dev_resolve_handle_locked(d, c->indir_buf, &io);
                if (!ib) {
                    [enc endEncoding];
                    pthread_rwlock_unlock(&d->lock);
                    return -9;
                }
                [enc dispatchThreadgroupsWithIndirectBuffer:ib indirectBufferOffset:io + (NSUInteger)c->indir_off threadsPerThreadgroup:blk];
            } else {
                [enc dispatchThreadgroups:MTLSizeMake(c->grid[0], c->grid[1], c->grid[2]) threadsPerThreadgroup:blk];
            }
        }
        if (enc) [enc endEncoding];
        [cb commit];
        d->submit_epoch++;
        d->ticket_cbs[slot]    = cb;
        d->ticket_active[slot] = 1u;
        d->ticket_epochs[slot] = d->submit_epoch;
        d->n_active_tickets++;
        pthread_rwlock_unlock(&d->lock);
        return slot;
    }
}

int32_t kont_gpu_dev_poll_ticket(kont_gpu_device_t *d, int32_t ticket) {
    if (!d || ticket < 0) return -1;
    pthread_rwlock_rdlock(&d->lock);
    if ((uint32_t)ticket >= d->cap_tickets || !d->ticket_active[ticket]) {
        pthread_rwlock_unlock(&d->lock);
        return -1;
    }
    if (!d->ticket_cbs[ticket]) {
        pthread_rwlock_unlock(&d->lock);
        return 1;
    }
    MTLCommandBufferStatus st = d->ticket_cbs[ticket].status;
    pthread_rwlock_unlock(&d->lock);
    if (st == MTLCommandBufferStatusCompleted) return 1;
    if (st == MTLCommandBufferStatusError) return -3;
    return 0;
}

int32_t kont_gpu_dev_wait_ticket(kont_gpu_device_t *d, int32_t ticket) {
    if (!d || ticket < 0) return -1;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = nil;
        pthread_rwlock_rdlock(&d->lock);
        if ((uint32_t)ticket >= d->cap_tickets || !d->ticket_active[ticket]) {
            pthread_rwlock_unlock(&d->lock);
            return -1;
        }
        cb = d->ticket_cbs[ticket];
        pthread_rwlock_unlock(&d->lock);
        if (!cb) {
            pthread_rwlock_wrlock(&d->lock);
            if ((uint32_t)ticket < d->cap_tickets && d->ticket_active[ticket] && !d->ticket_cbs[ticket]) {
                d->ticket_active[ticket] = 0u;
                d->ticket_epochs[ticket] = 0ULL;
            }
            pthread_rwlock_unlock(&d->lock);
            return 0;
        }

        /* Wait strictly outside structural rwlock */
        if (cb.status < MTLCommandBufferStatusCompleted) [cb waitUntilCompleted];
        MTLCommandBufferStatus st = cb.status;

        pthread_rwlock_wrlock(&d->lock);
        if ((uint32_t)ticket < d->cap_tickets && d->ticket_cbs[ticket] == cb) {
            d->ticket_cbs[ticket]    = nil;
            d->ticket_active[ticket] = 0u;
            d->ticket_epochs[ticket] = 0ULL;
            dev_advance_epoch_and_drain_locked(d);
        }
        if (d->bin_archive_dirty && d->n_active_tickets == 0u) {
            dev_flush_binary_archive_locked(d);
        }
        pthread_rwlock_unlock(&d->lock);
        return (st == MTLCommandBufferStatusCompleted) ? 0 : -3;
    }
}

void kont_gpu_dev_release_tickets(kont_gpu_device_t *d) {
    if (!d) return;
    @autoreleasepool {
        for (;;) {
            id<MTLCommandBuffer> cb = nil;
            uint32_t found = 0u;
            int has_empty = 0;
            pthread_rwlock_rdlock(&d->lock);
            for (uint32_t k = 0u; k < d->cap_tickets; ++k) {
                if (d->ticket_active[k] && !d->ticket_cbs[k]) {
                    has_empty = 1;
                } else if (d->ticket_active[k] && d->ticket_cbs[k]) {
                    cb = d->ticket_cbs[k];
                    found = k;
                    break;
                }
            }
            pthread_rwlock_unlock(&d->lock);
            if (!cb) {
                if (has_empty) {
                    pthread_rwlock_wrlock(&d->lock);
                    for (uint32_t k = 0u; k < d->cap_tickets; ++k) {
                        if (d->ticket_active[k] && !d->ticket_cbs[k]) {
                            d->ticket_active[k] = 0u;
                            d->ticket_epochs[k] = 0ULL;
                        }
                    }
                    pthread_rwlock_unlock(&d->lock);
                }
                break;
            }
            if (cb.status < MTLCommandBufferStatusCompleted) [cb waitUntilCompleted];
            pthread_rwlock_wrlock(&d->lock);
            if (found < d->cap_tickets && d->ticket_cbs[found] == cb) {
                d->ticket_cbs[found]    = nil;
                d->ticket_active[found] = 0u;
                d->ticket_epochs[found] = 0ULL;
                dev_advance_epoch_and_drain_locked(d);
            }
            pthread_rwlock_unlock(&d->lock);
        }
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
