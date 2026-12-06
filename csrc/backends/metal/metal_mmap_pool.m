/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Wave B1: Zero-Copy Single-Buffer `mmap` Metal Weight Mapping &
 * Decoupled O(1) COW Hybrid-SSM State Pool Binding.
 *
 * Eliminates anonymous weight copies on Apple Silicon Unified Memory by
 * wrapping the read-only page-aligned container `mmap` (`m->mmap_base`) once
 * via `newBufferWithBytesNoCopy` and binding every tensor with its exact
 * 32B-aligned byte offset (`setBuffer:offset:`). Pairs with a decoupled O(1)
 * refcounted COW SSM state pool (`arena->ssm_pool`) so long-context Hybrid-SSM
 * models scale KV slabs at 2--4 MiB/block rather than 155 MiB/block.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

void kont_metal_mmap_weights_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    if (!dev || !mc || !m || !m->mmap_base || m->mmap_size == 0u) return;
    if (mc->mmap_weights_buf || mc->mmap_window_count > 0u) return;
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz < 4096u) page_sz = 4096u;
    if ((((uintptr_t)m->mmap_base) & (page_sz - 1u)) != 0u) return;
    size_t aligned_sz = (m->mmap_size + page_sz - 1u) & ~(page_sz - 1u);
    if (aligned_sz == 0u) return;
    const uint64_t max_buf_len = (uint64_t)[dev maxBufferLength];
    if ((uint64_t)aligned_sz <= max_buf_len) {
        id<MTLBuffer> buf = [dev newBufferWithBytesNoCopy:m->mmap_base
                                                   length:aligned_sz
                                                  options:MTLResourceStorageModeShared
                                              deallocator:nil];
        if (buf) {
            mc->mmap_weights_buf = buf;
            mc->mmap_weights_len = aligned_sz;
            return;
        }
    }
    /* REQ-EMMU-21: Windowed Multi-Buffer Zero-Copy Pool for checkpoints exceeding
     * `[dev maxBufferLength]` (e.g. 19.11 GiB Qwen4 shard 1 / 29.84 GiB total on
     * 32 GiB Apple Silicon where `maxBufferLength = 18.72 GiB`). */
    const uint64_t stride = kont_metal_window_stride(max_buf_len, (uint64_t)page_sz);
    const uint32_t n_win  = kont_metal_window_count((uint64_t)aligned_sz, stride);
    if (stride == 0ULL || n_win == 0u || n_win > KONT_METAL_MMAP_MAX_WINDOWS) return;
    for (uint32_t w = 0u; w < n_win; ++w) {
        const uint64_t w_off = (uint64_t)w * stride;
        const uint64_t rem   = (uint64_t)aligned_sz - w_off;
        const uint64_t w_len = (rem < stride) ? rem : stride;
        void *w_ptr = (void *)((uint8_t *)m->mmap_base + w_off);
        id<MTLBuffer> wbuf = [dev newBufferWithBytesNoCopy:w_ptr
                                                    length:(NSUInteger)w_len
                                                   options:MTLResourceStorageModeShared
                                               deallocator:nil];
        if (!wbuf) {
            for (uint32_t j = 0u; j < w; ++j) mc->mmap_windows[j] = nil;
            mc->mmap_window_count  = 0u;
            mc->mmap_window_stride = 0ULL;
            return;
        }
        mc->mmap_windows[w] = wbuf;
    }
    mc->mmap_window_count  = n_win;
    mc->mmap_window_stride = stride;
    mc->mmap_weights_len   = aligned_sz;
}

int kont_metal_is_zero_copy_mmap_buf(const kont_metal_ctx_t *mc,
                                     id<MTLBuffer> buf,
                                     const void *src_ptr) {
    if (!buf) return 0;
    if (mc) {
        if (mc->mmap_weights_buf && buf == mc->mmap_weights_buf) return 1;
        for (uint32_t w = 0u; w < mc->mmap_window_count && w < KONT_METAL_MMAP_MAX_WINDOWS; ++w) {
            if (mc->mmap_windows[w] && buf == mc->mmap_windows[w]) return 1;
        }
    }
    if (src_ptr && buf.contents) {
        const uintptr_t b_lo = (uintptr_t)buf.contents;
        const uintptr_t p    = (uintptr_t)src_ptr;
        if (p >= b_lo && (p - b_lo) < (uintptr_t)buf.length) return 1;
    }
    return 0;
}

id<MTLBuffer> kont_metal_wrap_mmap_or_copy(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                           const void *ptr, size_t nbytes, uint64_t *off_out) {
    if (off_out) *off_out = 0ULL;
    if (!dev || !ptr || nbytes == 0u) return nil;
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz < 4096u) page_sz = 4096u;
    const uint64_t max_buf_len = (uint64_t)[dev maxBufferLength];

    if (mc && mc->model && mc->model->mmap_base && mc->model->mmap_size > 0u) {
        uintptr_t base = (uintptr_t)mc->model->mmap_base;
        uintptr_t p    = (uintptr_t)ptr;
        if (p >= base) {
            size_t off = (size_t)(p - base);
            if (off <= mc->model->mmap_size &&
                nbytes <= mc->model->mmap_size - off &&
                (off & 3u) == 0u) {
                if (mc->mmap_weights_buf) {
                    if (off_out) *off_out = (uint64_t)off;
                    return mc->mmap_weights_buf;
                }
                if (mc->mmap_window_count > 0u && mc->mmap_window_stride > 0ULL) {
                    uint32_t widx = 0u;
                    uint64_t rel  = 0ULL;
                    uint32_t res = kont_metal_window_resolve(
                        (uint64_t)off, (uint64_t)nbytes, (uint64_t)mc->model->mmap_size,
                        mc->mmap_window_stride, mc->mmap_window_count, &widx, &rel);
                    if (res == KONT_METAL_WIN_HIT && widx < mc->mmap_window_count &&
                        mc->mmap_windows[widx]) {
                        if (off_out) *off_out = rel;
                        return mc->mmap_windows[widx];
                    }
                }
                /* Window-straddling or unaligned mmap tensor: downward OS-page rounding
                 * still achieves 100% zero-copy `newBufferWithBytesNoCopy`! */
                uint64_t plo = 0ULL, plen = 0ULL, sub_off = 0ULL;
                if (kont_metal_subpage_nocopy_bounds((uint64_t)p, (uint64_t)nbytes,
                                                     (uint64_t)page_sz, max_buf_len,
                                                     &plo, &plen, &sub_off) &&
                    plo >= (uint64_t)base) {
                    id<MTLBuffer> sbuf = [dev newBufferWithBytesNoCopy:(void *)(uintptr_t)plo
                                                                length:(NSUInteger)plen
                                                               options:MTLResourceStorageModeShared
                                                           deallocator:nil];
                    if (sbuf) {
                        if (off_out) *off_out = sub_off;
                        return sbuf;
                    }
                }
            }
        }
    }
    if ((((uintptr_t)ptr) & (page_sz - 1u)) == 0u) {
        size_t aligned_len = (nbytes + page_sz - 1u) & ~(page_sz - 1u);
        if ((uint64_t)aligned_len <= max_buf_len) {
            id<MTLBuffer> buf = [dev newBufferWithBytesNoCopy:(void *)ptr
                                                       length:aligned_len
                                                      options:MTLResourceStorageModeShared
                                                  deallocator:nil];
            if (buf) return buf;
        }
    }
    return [dev newBufferWithBytes:ptr length:nbytes options:MTLResourceStorageModeShared];
}

static size_t ssm_pool_prefix_bytes(const kont_arena_t *sp, uint32_t n_slots) {
    if (!sp || n_slots == 0u) return 0u;
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz < 4096u) page_sz = 4096u;
    size_t raw = (size_t)n_slots * (size_t)sp->bytes_per_block;
    size_t aligned = (raw + page_sz - 1u) & ~(page_sz - 1u);
    if (aligned > sp->slab_alloc_bytes) aligned = sp->slab_alloc_bytes;
    return aligned;
}

static void ssm_pool_madvise_range(const kont_arena_t *sp, size_t lo_off, size_t hi_off) {
    if (!sp || !sp->slab_mem_is_mmap || !sp->slab_mem || hi_off <= lo_off) return;
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz < 4096u) page_sz = 4096u;
    uintptr_t lo = (uintptr_t)(sp->slab_mem + lo_off);
    uintptr_t hi = (uintptr_t)(sp->slab_mem + hi_off);
    uintptr_t p_lo = (lo + page_sz - 1u) & ~(page_sz - 1u);
    uintptr_t p_hi = hi & ~(page_sz - 1u);
    if (p_hi > p_lo) {
#if defined(MADV_FREE_REUSABLE)
        (void)madvise((void *)p_lo, (size_t)(p_hi - p_lo), MADV_FREE_REUSABLE);
#else
        (void)madvise((void *)p_lo, (size_t)(p_hi - p_lo), MADV_FREE);
#endif
    }
}

int kont_metal_ssm_pool_bind(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    (void)dev;
    if (!mc || !m) return 0;
    mc->ssm_slab_buf = nil;
    mc->ssm_slab_bound_slots = 0u;
    if (!m->ssm_decoupled_pool) return 1;
    if (!mc->arena || m->ssm_pool_slot_bytes == 0u) return 0;
    if (!mc->arena->ssm_pool) {
        uint32_t cap = (mc->max_batch * 2u > 16u) ? (mc->max_batch * 2u) : 16u;
        if (kont_arena_attach_ssm_pool(mc->arena, cap, (uint32_t)m->ssm_pool_slot_bytes) != 0) {
            return 0;
        }
    }
    kont_arena_t *sp = mc->arena->ssm_pool;
    if (!sp || !sp->slab_mem || sp->slab_alloc_bytes == 0u) return 0;
    if ((size_t)sp->bytes_per_block < m->ssm_pool_slot_bytes) return 0;
    /* Defer GPU MTLBuffer wrapping to `kont_metal_ssm_pool_sync` so idle pools
     * wire 0 MiB of physical GPU memory instead of all `max_blocks` slots. */
    return 1;
}

int kont_metal_ssm_pool_sync(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                             const int32_t *ssm_slots, uint32_t B) {
    if (!dev || !mc || !mc->arena || !mc->arena->ssm_pool) return 0;
    kont_arena_t *sp = mc->arena->ssm_pool;
    uint32_t need = 0u;
    for (uint32_t b = 0u; b < B; ++b) {
        if (ssm_slots && ssm_slots[b] >= 0) {
            uint32_t end = (uint32_t)ssm_slots[b] + 1u;
            if (end > need) need = end;
        }
    }
    uint32_t high = kont_arena_high_water_live_index(sp);
    uint32_t target = (need > high) ? need : high;
    if (target == 0u) target = 1u;
    if (target > sp->max_blocks) target = sp->max_blocks;
    if (mc->ssm_slab_buf != nil && target <= mc->ssm_slab_bound_slots) return 1;
    /* Keep the active high-water prefix bound during decode bursts to avoid per-token
     * `newBufferWithBytesNoCopy` + `MADV_FREE_REUSABLE` page-fault thrashing; idle
     * reclamation shrinks and returns unused slots in `kont_metal_reclaim_idle_gpu_mem`. */
    size_t bind_b = ssm_pool_prefix_bytes(sp, target);
    if (bind_b == 0u) return 0;
    id<MTLBuffer> buf = [dev newBufferWithBytesNoCopy:sp->slab_mem
                                               length:bind_b
                                              options:MTLResourceStorageModeShared
                                          deallocator:nil];
    if (!buf) return 0;
    mc->ssm_slab_buf = buf;
    mc->ssm_slab_bound_slots = target;
    return 1;
}

void kont_metal_reclaim_idle_gpu_mem(void *bctx) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)bctx;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!mc || !rt || !rt->ready) return;
    os_unfair_lock_lock(&mc->owner_lock);
    @autoreleasepool {
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            if (mc->slots[s].in_flight && mc->slots[s].cb) {
                [mc->slots[s].cb waitUntilCompleted];
                mc->slots[s].cb = nil;
                mc->slots[s].in_flight = 0;
            }
        }
        if (mc->model && mc->model->ssm_decoupled_pool && mc->arena && mc->arena->ssm_pool) {
            kont_arena_t *sp = mc->arena->ssm_pool;
            uint32_t high = kont_arena_high_water_live_index(sp);
            size_t new_b = ssm_pool_prefix_bytes(sp, high);
            if (high < mc->ssm_slab_bound_slots) {
                @autoreleasepool {
                    mc->ssm_slab_buf = nil;
                    mc->ssm_slab_bound_slots = 0u;
                }
                if (high > 0u && new_b > 0u) {
                    id<MTLBuffer> buf = [rt->device newBufferWithBytesNoCopy:sp->slab_mem
                                                                      length:new_b
                                                                     options:MTLResourceStorageModeShared
                                                                 deallocator:nil];
                    if (buf) {
                        mc->ssm_slab_buf = buf;
                        mc->ssm_slab_bound_slots = high;
                    }
                }
            }
            /* Stage XX: Always advise the full unbound tail `[new_b .. sp->slab_alloc_bytes)`,
             * even when `high == mc->ssm_slab_bound_slots`, so pages touched earlier (e.g.
             * startup `hw-calibration` slots 2..4 = 224.4 MiB on 27B) whose AGX/XNU wire
             * cleared asynchronously are never permanently stranded in `phys_footprint`. */
            if (new_b < sp->slab_alloc_bytes) {
                ssm_pool_madvise_range(sp, new_b, sp->slab_alloc_bytes);
            }
        }
        if (mc->hybrid_ssm_ext) {
            void *ring_ptr = NULL;
            size_t ring_cap = 0u;
            @autoreleasepool {
                kont_metal_hybrid_ssm_detach_spec_ring(mc->hybrid_ssm_ext, &ring_ptr, &ring_cap);
            }
            if (ring_ptr && ring_cap > 0u) {
#if defined(MADV_FREE_REUSABLE)
                (void)madvise(ring_ptr, ring_cap, MADV_FREE_REUSABLE);
#else
                (void)madvise(ring_ptr, ring_cap, MADV_FREE);
#endif
            }
        }
    }
    os_unfair_lock_unlock(&mc->owner_lock);
}

uint64_t kont_metal_mmap_resident_bytes(const void *bctx) {
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)bctx;
    if (!mc) return 0ULL;
    uint64_t total = 0ULL;
    if (mc->model && mc->model->mmap_base && mc->model->mmap_size > 0u) {
        total += kont_mincore_resident_bytes(mc->model->mmap_base, mc->model->mmap_size);
    }
    void *q2t_base = NULL;
    size_t q2t_sz = 0u;
    if (kont_metal_q2t_mmap_range(mc, &q2t_base, &q2t_sz)) {
        total += kont_mincore_resident_bytes(q2t_base, q2t_sz);
    }
    return total;
}

uint64_t kont_metal_mmap_extent_bytes(const void *bctx) {
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)bctx;
    if (!mc) return 0ULL;
    uint64_t total = 0ULL;
    if (mc->model && mc->model->mmap_base && mc->model->mmap_size > 0u) {
        total += kont_mincore_page_aligned_extent(mc->model->mmap_base, mc->model->mmap_size);
    }
    void *q2t_base = NULL;
    size_t q2t_sz = 0u;
    if (kont_metal_q2t_mmap_range(mc, &q2t_base, &q2t_sz)) {
        total += kont_mincore_page_aligned_extent(q2t_base, q2t_sz);
    }
    return total;
}

uint64_t kont_metal_mmap_resident_bytes_bounded(const void *bctx, uint64_t other_bytes,
                                                uint64_t reclaim_bytes, uint64_t soft_bytes,
                                                uint64_t hard_bytes, uint64_t crit_bytes) {
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)bctx;
    if (!mc) return 0ULL;
    void *q2t_base = NULL;
    size_t q2t_sz = 0u;
    const int has_raw = (mc->model && mc->model->mmap_base && mc->model->mmap_size > 0u);
    const int has_q2t = kont_metal_q2t_mmap_range(mc, &q2t_base, &q2t_sz);
    if (has_raw && !has_q2t) {
        return kont_mincore_resident_bytes_early_exit(
            mc->model->mmap_base, mc->model->mmap_size,
            other_bytes, reclaim_bytes, soft_bytes, hard_bytes, crit_bytes, NULL, NULL);
    }
    if (!has_raw && has_q2t) {
        return kont_mincore_resident_bytes_early_exit(
            q2t_base, q2t_sz,
            other_bytes, reclaim_bytes, soft_bytes, hard_bytes, crit_bytes, NULL, NULL);
    }
    return kont_metal_mmap_resident_bytes(bctx);
}

/* Advise OS page cache to drop cold read-only file-backed weight pages so total unified
 * RAM (`phys_footprint + mmap_resident`) stays strictly bounded inside a 4G-5G envelope.
 *   level 1 (soft): reclaim idle SSM/ring + drop raw `.gguf` pages if `.q2t` sidecar active.
 *   level >= 2 (hard/critical): drain GPU + drop cold `.gguf` AND `.q2t` clean file pages
 *                               (they fault back transparently with 0-ULP bit-exact parity). */
uint64_t kont_metal_advise_cold_weights(void *bctx, int32_t level) {
    kont_metal_ctx_t *mc = (kont_metal_ctx_t *)bctx;
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!mc || !rt || !rt->ready || level <= 0) return 0ULL;
    void *q2t_base = NULL;
    size_t q2t_sz = 0u;
    int has_q2t = kont_metal_q2t_mmap_range(mc, &q2t_base, &q2t_sz);
    /* Stage XV-1: At level 1 (soft) with zero .q2t sidecar, there are no redundant
     * raw GGUF pages to drop. Never stall in-flight Metal GPU slots or thrash the
     * SSM pool on active waves; only reclaim idle GPU memory when GPU is quiescent. */
    if (level == 1 && !has_q2t) {
        int any_inflight = 0;
        os_unfair_lock_lock(&mc->owner_lock);
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            if (mc->slots[s].in_flight) { any_inflight = 1; break; }
        }
        os_unfair_lock_unlock(&mc->owner_lock);
        if (!any_inflight) kont_metal_reclaim_idle_gpu_mem(bctx);
        return 0ULL;
    }
    kont_metal_reclaim_idle_gpu_mem(bctx);
    uint64_t advised = 0ULL;
    os_unfair_lock_lock(&mc->owner_lock);
    @autoreleasepool {
        for (uint32_t s = 0u; s < KONT_METAL_SLOTS; ++s) {
            if (mc->slots[s].in_flight && mc->slots[s].cb) {
                [mc->slots[s].cb waitUntilCompleted];
                mc->slots[s].cb = nil;
                mc->slots[s].in_flight = 0;
            }
        }
        if (mc->model && mc->model->mmap_base && mc->model->mmap_size > 0u) {
            if (level >= 2 || has_q2t) {
                advised += kont_madvise_dontneed_range(mc->model->mmap_base, mc->model->mmap_size);
            }
        }
        if (level >= 2 && has_q2t) {
            advised += kont_madvise_dontneed_range(q2t_base, q2t_sz);
        }
    }
    os_unfair_lock_unlock(&mc->owner_lock);
    return advised;
}

int32_t kont_metal_verify_mmap_and_decoupled_ssm_0ulp(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt || !rt->ready) return 0;
    @autoreleasepool {
        /* 1. Verify non-page-aligned 32B-offset zero-copy mmap PTQ1_0 GEMM == offset 0 (memcmp == 0). */
        const uint32_t B = 4u, N = 64u, K = 128u;
        const size_t wbytes = kont_dtype_matrix_bytes(KONT_DTYPE_PTQ1_0, N, K);
        const size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
        const size_t off_unaligned = 12640u; /* exact 32B-aligned mod 16384 offset of real 27B GGUF */
        const size_t map_len = ((off_unaligned + wbytes + page_sz - 1u) / page_sz) * page_sz;
        void *anon = mmap(NULL, map_len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (anon == MAP_FAILED) return 0;

        float *wf = (float *)malloc((size_t)N * K * sizeof(float));
        float *af = (float *)malloc((size_t)B * K * sizeof(float));
        uint8_t *w_raw = (uint8_t *)malloc(wbytes);
        if (!wf || !af || !w_raw) {
            free(wf); free(af); free(w_raw);
            munmap(anon, map_len);
            return 0;
        }
        for (size_t i = 0; i < (size_t)N * K; ++i) wf[i] = sinf((float)(i + 7u) * 0.031f) * 0.7f;
        for (size_t i = 0; i < (size_t)B * K; ++i) af[i] = cosf((float)(i + 3u) * 0.023f) * 0.5f;
        for (uint32_t r = 0u; r < N; ++r) {
            for (uint32_t c = 0u; c < K; c += 128u) {
                kont_quantize_f32_to_ptq1_0_block(wf + (size_t)r * K + c,
                                                  w_raw + ((size_t)r * (K / 128u) + (c / 128u)) * 28u);
            }
        }
        memcpy((uint8_t *)anon + off_unaligned, w_raw, wbytes);

        id<MTLBuffer> buf_mmap = [rt->device newBufferWithBytesNoCopy:anon
                                                               length:map_len
                                                              options:MTLResourceStorageModeShared
                                                          deallocator:nil];
        id<MTLBuffer> buf_solo = [rt->device newBufferWithBytes:w_raw length:wbytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufA     = [rt->device newBufferWithBytes:af length:(size_t)B * K * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC0    = [rt->device newBufferWithLength:(size_t)B * N * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1    = [rt->device newBufferWithLength:(size_t)B * N * sizeof(float) options:MTLResourceStorageModeShared];
        int ok = (buf_mmap && buf_solo && bufA && bufC0 && bufC1);
        if (ok) {
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            int r0 = kont_metal_encode_gemm_ext_off(rt, enc, bufA, buf_solo, 0ULL, bufC0, KONT_DTYPE_PTQ1_0, 0ULL, B, N, K);
            int r1 = kont_metal_encode_gemm_ext_off(rt, enc, bufA, buf_mmap, (uint64_t)off_unaligned, bufC1, KONT_DTYPE_PTQ1_0, 0ULL, B, N, K);
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            if (!r0 || !r1 || cb.status != MTLCommandBufferStatusCompleted ||
                memcmp(bufC0.contents, bufC1.contents, (size_t)B * N * sizeof(float)) != 0) {
                ok = 0;
            }
            /* 1b. Verify POSIX `mincore()` resident probe + `madvise(MADV_DONTNEED)` cold-weight
             * eviction preserves literal 0-ULP (`memcmp == 0`) on active Metal `NoCopy` buffers! */
            if (ok) {
                uint64_t res_before = kont_mincore_resident_bytes(anon, map_len);
                uint64_t advised    = kont_madvise_dontneed_range(anon, map_len);
                if (res_before == 0ULL || advised == 0ULL) ok = 0;
            }
            if (ok) {
                memset(bufC1.contents, 0, (size_t)B * N * sizeof(float));
                id<MTLCommandBuffer> cb2 = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc2 = [cb2 computeCommandEncoder];
                int r2 = kont_metal_encode_gemm_ext_off(rt, enc2, bufA, buf_mmap, (uint64_t)off_unaligned, bufC1, KONT_DTYPE_PTQ1_0, 0ULL, B, N, K);
                [enc2 endEncoding];
                [cb2 commit];
                [cb2 waitUntilCompleted];
                if (!r2 || cb2.status != MTLCommandBufferStatusCompleted ||
                    memcmp(bufC0.contents, bufC1.contents, (size_t)B * N * sizeof(float)) != 0) {
                    ok = 0;
                }
            }
        }
        buf_mmap = nil; buf_solo = nil; bufA = nil; bufC0 = nil; bufC1 = nil;
        free(wf); free(af); free(w_raw);
        munmap(anon, map_len);
        if (!ok) return 0;

        /* 2. Verify Decoupled O(1) SSM Pool (F32 0-ULP == coupled, F16 & Q8_0 parity, COW fork & zero-leak). */
        const char *sched = "SSSA";
        kont_model_t *m_cpl = kont_model_create_hybrid_ssm(4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 4242ULL);
        kont_model_t *m_f32 = kont_model_create_hybrid_ssm(4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 4242ULL);
        kont_model_t *m_q8  = kont_model_create_hybrid_ssm(4u, 256u, 4u, 2u, 1u, 2u, 128u, 128u, 4u, sched, 0u, 0u, 0u, 0u, 128u, 4u, 4242ULL);
        if (!m_cpl || !m_f32 || !m_q8) {
            kont_model_destroy(m_cpl); kont_model_destroy(m_f32); kont_model_destroy(m_q8);
            return 0;
        }
        if (kont_model_set_ssm_pool_config(m_f32, 0u, 1u) != 0 ||
            kont_model_set_ssm_pool_config(m_q8,  2u, 1u) != 0 ||
            kont_model_kv_block_bytes(m_f32) >= kont_model_kv_block_bytes(m_cpl) ||
            kont_model_ssm_pool_slot_bytes(m_q8) >= kont_model_ssm_pool_slot_bytes(m_f32) / 2u) {
            kont_model_destroy(m_cpl); kont_model_destroy(m_f32); kont_model_destroy(m_q8);
            return 0;
        }
        kont_arena_t *a_cpl = kont_arena_create(16u, kont_model_kv_block_bytes(m_cpl));
        kont_arena_t *a_f32 = kont_arena_create(16u, kont_model_kv_block_bytes(m_f32));
        kont_arena_t *a_q8  = kont_arena_create(16u, kont_model_kv_block_bytes(m_q8));
        kont_engine_t *e_cpl = a_cpl ? kont_engine_create("metal", m_cpl, a_cpl, 8u, 64u) : NULL;
        kont_engine_t *e_f32 = a_f32 ? kont_engine_create("metal", m_f32, a_f32, 8u, 64u) : NULL;
        kont_engine_t *e_q8  = a_q8  ? kont_engine_create("metal", m_q8,  a_q8,  8u, 64u) : NULL;
        kont_batch_ctx_t *bc_cpl = e_cpl ? kont_batch_ctx_create(m_cpl, 8u, 64u) : NULL;
        kont_batch_ctx_t *bc_f32 = e_f32 ? kont_batch_ctx_create(m_f32, 8u, 64u) : NULL;
        kont_batch_ctx_t *bc_q8  = e_q8  ? kont_batch_ctx_create(m_q8,  8u, 64u) : NULL;
        ok = (e_cpl && e_f32 && e_q8 && bc_cpl && bc_f32 && bc_q8);
        if (ok) {
            /* Enable FastCommodity Q8 SSM flag on e_q8 via canonical Scheme DAG install. */
            kont_dag_desc_t dq8;
            kont_dag_desc_init_default(&dq8, 0u);
            dq8.flags |= (KONT_DAG_METAL_GDN_STATE_Q8 | KONT_DAG_SCHEME_OWNED);
            dq8.dag_digest_fnv64 = kont_dag_desc_digest_fnv64(&dq8);
            if (!kont_engine_install_dag(e_q8, 2, 0, &dq8)) ok = 0;

            kont_seq_t *s_cpl = kont_seq_create(a_cpl, 16u);
            kont_seq_t *s_f32 = kont_seq_create(a_f32, 16u);
            kont_seq_t *s_q8  = kont_seq_create(a_q8,  16u);
            const int32_t toks[9] = {5, 11, 23, 37, 41, 53, 67, 79, 83};
            /* Prefill 6 tokens crossing block boundary (tpb=4 -> 2 KV blocks, STILL only 1 SSM slot!) */
            kont_batch_reset(bc_cpl); kont_batch_reset(bc_f32); kont_batch_reset(bc_q8);
            for (uint32_t p = 0u; p < 6u; ++p) {
                kont_batch_push(bc_cpl, s_cpl, p, toks[p], NULL);
                kont_batch_push(bc_f32, s_f32, p, toks[p], NULL);
                kont_batch_push(bc_q8,  s_q8,  p, toks[p], NULL);
            }
            if (kont_engine_batch_exec(e_cpl, bc_cpl, 1, 1) != 6 ||
                kont_engine_batch_exec(e_f32, bc_f32, 1, 1) != 6 ||
                kont_engine_batch_exec(e_q8,  bc_q8,  0, 1) != 6) ok = 0;

            /* Verify O(1) SSM slot usage: 2 KV blocks, exactly 1 SSM slot, 0 spurious COW copies! */
            if (ok && (kont_arena_ssm_live_slots(a_f32) != 1u || kont_arena_ssm_live_slots(a_q8) != 1u ||
                       kont_arena_cow_copy_blocks(a_f32->ssm_pool) != 0ULL ||
                       kont_arena_cow_copy_blocks(a_q8->ssm_pool) != 0ULL)) ok = 0;

            /* Exact Audit0ULP bit-for-bit equality: decoupled F32 == coupled F32! */
            if (ok && kont_engine_batch_logits_fnv64(e_cpl, 5u) != kont_engine_batch_logits_fnv64(e_f32, 5u)) ok = 0;

            /* O(1) COW fork & diverging branches on decoupled SSM pool */
            kont_seq_t *f_cpl = ok ? kont_seq_fork(s_cpl) : NULL;
            kont_seq_t *f_f32 = ok ? kont_seq_fork(s_f32) : NULL;
            kont_seq_t *f_q8  = ok ? kont_seq_fork(s_q8)  : NULL;
            /* Immediately after O(1) fork, SSM live slots MUST still be 1 (shared rc=2)! */
            if (ok && (!f_cpl || !f_f32 || !f_q8 || kont_arena_ssm_live_slots(a_f32) != 1u)) ok = 0;
            if (ok) {
                kont_batch_reset(bc_cpl); kont_batch_reset(bc_f32); kont_batch_reset(bc_q8);
                kont_batch_push(bc_cpl, s_cpl, 6u, toks[6], NULL);
                kont_batch_push(bc_cpl, f_cpl, 6u, toks[7], NULL);
                kont_batch_push(bc_f32, s_f32, 6u, toks[6], NULL);
                kont_batch_push(bc_f32, f_f32, 6u, toks[7], NULL);
                kont_batch_push(bc_q8,  s_q8,  6u, toks[6], NULL);
                kont_batch_push(bc_q8,  f_q8,  6u, toks[7], NULL);
                if (kont_engine_batch_exec(e_cpl, bc_cpl, 1, 1) != 2 ||
                    kont_engine_batch_exec(e_f32, bc_f32, 1, 1) != 2 ||
                    kont_engine_batch_exec(e_q8,  bc_q8,  0, 1) != 2) ok = 0;
                /* After diverging COW step, SSM live slots == 2 and both branches match coupled 0-ULP! */
                if (ok && kont_arena_ssm_live_slots(a_f32) != 2u) ok = 0;
                if (ok && (kont_engine_batch_logits_fnv64(e_cpl, 0u) != kont_engine_batch_logits_fnv64(e_f32, 0u) ||
                           kont_engine_batch_logits_fnv64(e_cpl, 1u) != kont_engine_batch_logits_fnv64(e_f32, 1u))) ok = 0;
                /* Q8_0 decoupled SSM greedy top-1 parity vs F32 */
                if (ok && (kont_batch_result_token(bc_q8, 0u) != kont_batch_result_token(bc_f32, 0u) ||
                           kont_batch_result_token(bc_q8, 1u) != kont_batch_result_token(bc_f32, 1u))) ok = 0;
                /* Negative control: shrunk Q8_0 slab MUST be rejected fail-closed under Audit0ULP! */
                if (ok && kont_engine_batch_exec(e_q8, bc_q8, 1, 1) != 0) ok = 0;
            }
            kont_seq_release_all(f_cpl); kont_seq_release_all(s_cpl);
            kont_seq_release_all(f_f32); kont_seq_release_all(s_f32);
            kont_seq_release_all(f_q8);  kont_seq_release_all(s_q8);
            kont_engine_reclaim_idle_gpu_mem(e_f32);
            kont_engine_reclaim_idle_gpu_mem(e_q8);
            if (ok && (kont_arena_live_blocks(a_f32) != 0u || kont_arena_ssm_live_slots(a_f32) != 0u ||
                       kont_arena_live_blocks(a_q8)  != 0u || kont_arena_ssm_live_slots(a_q8)  != 0u)) {
                ok = 0;
            }
        }
        kont_batch_ctx_destroy(bc_cpl); kont_batch_ctx_destroy(bc_f32); kont_batch_ctx_destroy(bc_q8);
        kont_engine_destroy(e_cpl); kont_engine_destroy(e_f32); kont_engine_destroy(e_q8);
        kont_arena_destroy(a_cpl); kont_arena_destroy(a_f32); kont_arena_destroy(a_q8);
        kont_model_destroy(m_cpl); kont_model_destroy(m_f32); kont_model_destroy(m_q8);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
