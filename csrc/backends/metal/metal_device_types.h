/* Modular blind Metal actuator — Device types, wait-free mmap snapshot & table helpers. */
#pragma once
#pragma clang diagnostic ignored "-Wnullability-completeness"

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
#include <stdatomic.h>
#import <os/lock.h>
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

#define KONT_TICKET_FREE      0u
#define KONT_TICKET_LIVE      1u
#define KONT_TICKET_ENCODING  2u

#define KONT_WAITFREE_TICKET_SLOTS 256u
#define KONT_TICKET_POLL_INVALID   0u
#define KONT_TICKET_POLL_PENDING   1u
#define KONT_TICKET_POLL_DONE_OK   2u
#define KONT_TICKET_POLL_DONE_ERR  3u

#define KONT_ASYNC_IO_SLOTS        256u
#define KONT_ASYNC_IO_TICKET_TAG   0x40000000u
#define KONT_ASYNC_IO_FREE         0u
#define KONT_ASYNC_IO_PENDING      1u
#define KONT_ASYNC_IO_DONE_OK      2u
#define KONT_ASYNC_IO_DONE_ERR     3u

typedef struct {
    _Atomic(uint32_t) refs;
    _Atomic(int)      wake_write_fd;
    _Atomic(uint8_t)  state[KONT_WAITFREE_TICKET_SLOTS];
    _Atomic(uint32_t) gen[KONT_WAITFREE_TICKET_SLOTS];
    _Atomic(uint8_t)  io_state[KONT_ASYNC_IO_SLOTS];
    _Atomic(uint32_t) io_cursor;
} kont_gpu_poll_state_t;

static inline void dev_poll_notify_wake(kont_gpu_poll_state_t *ps) {
    if (!ps) return;
    int wfd = atomic_load_explicit(&ps->wake_write_fd, memory_order_acquire);
    if (wfd >= 0) {
        uint8_t b = 1u;
        ssize_t wr = write(wfd, &b, 1u);
        (void)wr;
    }
}

#define KONT_SLOT_FREE        0u
#define KONT_SLOT_LIVE        1u
#define KONT_SLOT_QUARANTINED 2u

typedef struct {
    char     *path;
    void     *mmap_base;
    uint64_t  mmap_len;
    uint32_t  chunk_base;
    uint32_t  n_chunks;
    int       direct_fd;
} kont_gpu_mmap_reg_t;

typedef struct kont_gpu_mmap_snap {
    uint32_t                   n_mmaps;
    struct kont_gpu_mmap_snap *prev_retired;
    kont_gpu_mmap_reg_t        entries[];
} kont_gpu_mmap_snap_t;

typedef struct {
    void     *contents;
    uint64_t  length;
    uint64_t  gpu_address;
    uint8_t   live;
    uint8_t   in_res0;
} kont_gpu_buf_view_t;

typedef struct kont_gpu_buf_snap {
    uint32_t                  n_bufs;
    struct kont_gpu_buf_snap *prev_retired;
    kont_gpu_buf_view_t       entries[];
} kont_gpu_buf_snap_t;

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
    _Atomic(uint32_t)                     weight_res_dirty_mask;
    int                                   weight_res_enabled;

    kont_gpu_mmap_reg_t                  *mmaps;
    uint32_t                              n_mmaps;
    uint32_t                              cap_mmaps;
    _Atomic(kont_gpu_mmap_snap_t *)       mmap_snap;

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
    uint8_t                              *buf_in_res0;
    uint64_t                             *buf_retire_epoch;
    uint32_t                              n_bufs;
    uint32_t                              cap_bufs;
    _Atomic(kont_gpu_buf_snap_t *)        buf_snap;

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
    kont_gpu_poll_state_t                *poll_state;
    dispatch_queue_t __strong             async_io_queue;
    os_unfair_lock                        ticket_lock;
    uint32_t                              cap_tickets;
    uint32_t                              ticket_next;
    _Atomic(uint32_t)                     n_active_tickets;
    _Atomic(uint32_t)                     n_quarantined_slots;

    _Atomic(uint64_t)                     submit_epoch;
    uint64_t                              completed_epoch;
};

static inline void dev_mark_res_dirty_locked(kont_gpu_device_t *d, uint32_t sh) {
    if (sh < KONT_RES_SHARDS) {
        d->weight_res_dirty[sh] = 1;
        atomic_fetch_or_explicit(&d->weight_res_dirty_mask, (1u << sh), memory_order_release);
    }
}

static inline void dev_poll_retire_slot(kont_gpu_device_t *d, uint32_t slot) {
    if (d->poll_state && slot < KONT_WAITFREE_TICKET_SLOTS) {
        atomic_fetch_add_explicit(&d->poll_state->gen[slot], 1u, memory_order_acq_rel);
        atomic_store_explicit(&d->poll_state->state[slot], KONT_TICKET_POLL_INVALID, memory_order_release);
    }
}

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
    uint8_t  *n_res0   = (uint8_t *)calloc(nc, sizeof(*n_res0));
    uint64_t *n_epochs = (uint64_t *)calloc(nc, sizeof(*n_epochs));
    if (!n_bufs || !n_states || !n_res0 || !n_epochs) {
        free(n_bufs); free(n_states); free(n_res0); free(n_epochs);
        return 0;
    }
    for (uint32_t i = 0u; i < d->n_bufs; ++i) {
        n_bufs[i] = d->bufs[i];
        d->bufs[i] = nil;
        n_states[i] = d->buf_states[i];
        n_res0[i]   = d->buf_in_res0[i];
        n_epochs[i] = d->buf_retire_epoch[i];
    }
    free(d->bufs); free(d->buf_states); free(d->buf_in_res0); free(d->buf_retire_epoch);
    d->bufs             = n_bufs;
    d->buf_states       = n_states;
    d->buf_in_res0      = n_res0;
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
    uint32_t nc = (d->cap_tickets == 0u) ? KONT_INIT_TICKET_CAP : d->cap_tickets;
    while (nc < need) {
        if (nc > (UINT32_MAX / 2u)) { nc = need; break; }
        nc *= 2u;
    }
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

static void dev_publish_buf_snap_locked(kont_gpu_device_t *d) {
    uint32_t n = d->n_bufs;
    kont_gpu_buf_snap_t *snap = (kont_gpu_buf_snap_t *)malloc(
        sizeof(kont_gpu_buf_snap_t) + (size_t)n * sizeof(kont_gpu_buf_view_t));
    if (!snap) return;
    snap->n_bufs = n;
    for (uint32_t i = 0u; i < n; ++i) {
        if (d->buf_states[i] == KONT_SLOT_LIVE && d->bufs[i]) {
            snap->entries[i].contents    = (d->bufs[i].storageMode == MTLStorageModePrivate)
                ? NULL : [d->bufs[i] contents];
            snap->entries[i].length      = (uint64_t)d->bufs[i].length;
            snap->entries[i].gpu_address = (uint64_t)[d->bufs[i] gpuAddress];
            snap->entries[i].live        = 1u;
            snap->entries[i].in_res0     = d->buf_in_res0[i];
        } else {
            snap->entries[i].contents    = NULL;
            snap->entries[i].length      = 0ULL;
            snap->entries[i].gpu_address = 0ULL;
            snap->entries[i].live        = 0u;
            snap->entries[i].in_res0     = 0u;
        }
    }
    kont_gpu_buf_snap_t *old = atomic_load_explicit(&d->buf_snap, memory_order_relaxed);
    snap->prev_retired = old;
    atomic_store_explicit(&d->buf_snap, snap, memory_order_release);
}

static void dev_free_buf_snaps(kont_gpu_device_t *d) {
    kont_gpu_buf_snap_t *cur = atomic_exchange_explicit(&d->buf_snap, NULL, memory_order_acq_rel);
    while (cur) {
        kont_gpu_buf_snap_t *prev = cur->prev_retired;
        free(cur);
        cur = prev;
    }
}

/* Interior-page MADV_DONTNEED reclamation queue (`DeviceActuatorLifecycleSafety.lean` Section 7):
 * captures strictly interior page-aligned spans of unbound dedicated Tier-1 slices while holding
 * `d->lock`, and flushes `madvise(..., MADV_DONTNEED)` ONLY AFTER `MTLBuffer` release + unlock. */
typedef struct {
    void  *addr;
    size_t len;
} kont_dontneed_span_t;

static inline void kont_collect_interior_dontneed_locked(
    kont_gpu_device_t *d, uint32_t ci,
    uint64_t raw_off, uint64_t raw_len,
    kont_dontneed_span_t *out, uint32_t max_out, uint32_t *out_n) {
    if (!out || !out_n || *out_n >= max_out || raw_len == 0ULL) return;
    uint32_t mi = d->chunk_mmaps[ci];
    if (mi >= d->n_mmaps || !d->mmaps[mi].mmap_base) return;
    uint64_t mlen = d->mmaps[mi].mmap_len;
    if (raw_off > mlen || raw_len > mlen - raw_off) return;
    size_t ps = (size_t)sysconf(_SC_PAGESIZE);
    uint64_t pmask = ~(uint64_t)(ps - 1u);
    uint64_t aoff = (raw_off + ps - 1u) & pmask;
    uint64_t aend = (raw_off + raw_len) & pmask;
    if (aend > aoff) {
        out[*out_n].addr = (uint8_t *)d->mmaps[mi].mmap_base + aoff;
        out[*out_n].len  = (size_t)(aend - aoff);
        (*out_n)++;
    }
}

static inline void kont_flush_dontneed_spans_unlocked(
    const kont_dontneed_span_t *spans, uint32_t n) {
    for (uint32_t i = 0u; i < n; ++i) {
        if (spans[i].addr && spans[i].len > 0u) {
            (void)madvise(spans[i].addr, spans[i].len, MADV_DONTNEED);
        }
    }
}

/* Advance `completed_epoch` strictly below the oldest remaining active ticket
 * (matches `advanceCompletedEpoch` in `DeviceActuatorLifecycleSafety.lean`),
 * then release any quarantined GPU buffers whose `retire_epoch <= completed_epoch`.
 * Lock ordering invariant: caller holds `d->lock` (wrlock); acquires `ticket_lock` briefly. */
static void dev_advance_epoch_and_drain_collecting_locked(
    kont_gpu_device_t *d,
    kont_dontneed_span_t *out_dn, uint32_t max_dn, uint32_t *out_dn_n) {
    os_unfair_lock_lock(&d->ticket_lock);
    uint64_t sub_ep = atomic_load_explicit(&d->submit_epoch, memory_order_relaxed);
    uint64_t min_active = sub_ep + 1ULL;
    uint32_t active_cnt = 0u;
    for (uint32_t k = 0u; k < d->cap_tickets; ++k) {
        if (d->ticket_active[k]) {
            active_cnt++;
            if (d->ticket_epochs[k] < min_active) min_active = d->ticket_epochs[k];
        }
    }
    atomic_store_explicit(&d->n_active_tickets, active_cnt, memory_order_release);
    uint64_t target = (min_active > 0ULL) ? (min_active - 1ULL) : 0ULL;
    if (target > d->completed_epoch) d->completed_epoch = target;
    uint64_t comp_ep = d->completed_epoch;
    os_unfair_lock_unlock(&d->ticket_lock);

    if (atomic_load_explicit(&d->n_quarantined_slots, memory_order_acquire) == 0u) return;

    int buf_changed = 0;
    uint32_t rem_q = 0u;
    for (uint32_t i = 0u; i < d->n_bufs; ++i) {
        if (d->buf_states[i] == KONT_SLOT_QUARANTINED) {
            if (d->buf_retire_epoch[i] <= comp_ep) {
                if (d->bufs[i]) {
                    if (d->weight_res_enabled && d->weight_res_sets[0] && d->buf_in_res0[i]) {
                        [(id<KontMTLResidencySetProto>)d->weight_res_sets[0] removeAllocation:d->bufs[i]];
                        dev_mark_res_dirty_locked(d, 0u);
                    }
                    [d->bufs[i] setPurgeableState:MTLPurgeableStateEmpty];
                }
                d->bufs[i] = nil;
                d->buf_states[i] = KONT_SLOT_FREE;
                d->buf_in_res0[i] = 0u;
                d->buf_retire_epoch[i] = 0ULL;
                buf_changed = 1;
            } else {
                rem_q++;
            }
        }
    }
    if (buf_changed) dev_publish_buf_snap_locked(d);
    for (uint32_t w = 0u; w < d->n_weights; ++w) {
        if (d->weight_states[w] == KONT_SLOT_QUARANTINED) {
            if (d->weight_retire_epoch[w] <= comp_ep) {
                uint32_t ci = d->weights[w].chunk;
                if (ci < d->n_chunks && d->chunk_dedicated[ci]) {
                    kont_collect_interior_dontneed_locked(
                        d, ci,
                        d->chunk_starts[ci] + d->weights[w].off,
                        d->weights[w].n_bytes,
                        out_dn, max_dn, out_dn_n);
                    if (d->weight_res_enabled && d->mmap_chunks[ci]) {
                        uint32_t sh = ci & (KONT_RES_SHARDS - 1u);
                        if (d->weight_res_sets[sh]) {
                            [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] removeAllocation:d->mmap_chunks[ci]];
                            dev_mark_res_dirty_locked(d, sh);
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
            } else {
                rem_q++;
            }
        }
    }
    atomic_store_explicit(&d->n_quarantined_slots, rem_q, memory_order_release);
}

static inline void dev_advance_epoch_and_drain_locked(kont_gpu_device_t *d) {
    dev_advance_epoch_and_drain_collecting_locked(d, NULL, 0u, NULL);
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
                        dev_mark_res_dirty_locked(d, sh);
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
                        dev_mark_res_dirty_locked(d, sh);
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
                dev_mark_res_dirty_locked(d, sh);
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

static void dev_publish_mmap_snap_locked(kont_gpu_device_t *d) {
    uint32_t n = d->n_mmaps;
    kont_gpu_mmap_snap_t *snap = (kont_gpu_mmap_snap_t *)malloc(
        sizeof(kont_gpu_mmap_snap_t) + (size_t)n * sizeof(kont_gpu_mmap_reg_t));
    if (!snap) return;
    snap->n_mmaps = n;
    if (n > 0u && d->mmaps) {
        memcpy(snap->entries, d->mmaps, (size_t)n * sizeof(kont_gpu_mmap_reg_t));
    }
    kont_gpu_mmap_snap_t *old = atomic_load_explicit(&d->mmap_snap, memory_order_relaxed);
    snap->prev_retired = old;
    atomic_store_explicit(&d->mmap_snap, snap, memory_order_release);
}

static void dev_free_mmap_snaps(kont_gpu_device_t *d) {
    kont_gpu_mmap_snap_t *cur = atomic_exchange_explicit(&d->mmap_snap, NULL, memory_order_acq_rel);
    while (cur) {
        kont_gpu_mmap_snap_t *prev = cur->prev_retired;
        free(cur);
        cur = prev;
    }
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

    /* Dedicated read-only `F_NOCACHE` + `F_RDAHEAD=0` descriptor for zero-VM-fault
     * Deep Over-RAM cold staging (`DeviceActuatorLifecycleSafety.lean` Section 8). */
    int dfd = open(file_path, O_RDONLY);
    if (dfd >= 0) {
#ifdef F_NOCACHE
        (void)fcntl(dfd, F_NOCACHE, 1);
#endif
#ifdef F_RDAHEAD
        (void)fcntl(dfd, F_RDAHEAD, 0);
#endif
    }

    size_t plen = strlen(file_path);
    char *dup = (char *)malloc(plen + 1u);
    if (!dup) {
        if (dfd >= 0) close(dfd);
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
    d->mmaps[idx].direct_fd  = dfd;
    if (need_coarse_chunks) {
        uint32_t cbase = 0u, nc = 0u;
        if (!dev_map_zc_chunks_locked(d, idx, base, mlen, &cbase, &nc)) {
            d->n_mmaps--;
            if (dfd >= 0) close(dfd);
            free(dup);
            munmap(base, (size_t)mlen);
            return -1;
        }
        d->mmaps[idx].chunk_base = cbase;
        d->mmaps[idx].n_chunks   = nc;
        d->n_chunks += nc;
    }
    dev_publish_mmap_snap_locked(d);
    return (int)idx;
}

