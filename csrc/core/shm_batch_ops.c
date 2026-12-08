/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Single-FFI-crossing non-threaded SHM slab batch helpers, raw off-heap
 * address copy helpers, and native VM-page aligned buffer allocation
 * (`csrc/core/shm_batch_ops.c`, ADR-0187 Wave-8).
 *
 * Multi-core parallelism is owned 100% by Gerbil's unified native thread/Actor
 * runtime (`runtime/concurrency/nursery.ss` & `server/actor-protocol/shm-slab-lane.ss`).
 * ZERO C pthread worker pools, ZERO C spin-barriers.
 */

#include "kont_shm_slab_ring.h"
#include "kont_offheap_session.h"
#include "kont_silicon_concurrency.h"

#include <stdlib.h>
#include <string.h>

static void rollback_batch(kont_shm_ring_t *ring, const uint64_t *out_4n, uint32_t m) {
    for (uint32_t j = 0u; j < m; ++j) {
        uint64_t ep = out_4n[4u * j];
        uint32_t sl = (uint32_t)(out_4n[4u * j + 1u] >> 32);
        kont_shm_ring_abort_write(ring, sl, ep);
    }
}

int32_t kont_shm_ring_acquire_seal_raw_batch(kont_shm_ring_t *ring, uint32_t count,
                                             uint32_t byte_len, uint32_t stream_id,
                                             uint32_t base_block_idx, int32_t compute_digest,
                                             uint64_t *out_4n) {
    if (!ring || !out_4n || count == 0u || count > KONT_SHM_MAX_BATCH ||
        byte_len > kont_shm_ring_slot_bytes(ring)) {
        return 0;
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint32_t sl = 0u;
        uint64_t ep = 0ULL;
        if (!kont_shm_ring_acquire_write(ring, &sl, &ep)) {
            rollback_batch(ring, out_4n, i);
            return 0;
        }
        out_4n[4u * i] = ep;
        out_4n[4u * i + 1u] = (((uint64_t)sl) << 32) | (uint64_t)byte_len;
        out_4n[4u * i + 2u] = 0ULL;
        out_4n[4u * i + 3u] = (uint64_t)(base_block_idx + i);
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = out_4n[4u * i];
        uint32_t sl = (uint32_t)(out_4n[4u * i + 1u] >> 32);
        uint32_t bidx = (uint32_t)out_4n[4u * i + 3u];
        uint64_t dig = 0ULL;
        if (!kont_shm_ring_seal_raw(ring, sl, ep, byte_len, stream_id, bidx,
                                    compute_digest, &dig)) {
            for (uint32_t j = i; j < count; ++j) {
                kont_shm_ring_abort_write(ring, (uint32_t)(out_4n[4u * j + 1u] >> 32), out_4n[4u * j]);
            }
            return 0;
        }
        out_4n[4u * i + 2u] = dig;
    }
    return 1;
}

int32_t kont_shm_ring_fill_seal_batch(kont_shm_ring_t *ring, uint32_t count,
                                      uint32_t seed_base, uint32_t byte_len,
                                      uint32_t stream_id, uint32_t base_block_idx,
                                      int32_t compute_digest, uint64_t *out_4n) {
    if (!ring || !out_4n || count == 0u || count > KONT_SHM_MAX_BATCH ||
        byte_len > kont_shm_ring_slot_bytes(ring)) {
        return 0;
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint32_t sl = 0u;
        uint64_t ep = 0ULL;
        if (!kont_shm_ring_acquire_write(ring, &sl, &ep)) {
            rollback_batch(ring, out_4n, i);
            return 0;
        }
        out_4n[4u * i] = ep;
        out_4n[4u * i + 1u] = (((uint64_t)sl) << 32) | (uint64_t)byte_len;
        out_4n[4u * i + 3u] = (uint64_t)(base_block_idx + i);
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = out_4n[4u * i];
        uint32_t sl = (uint32_t)(out_4n[4u * i + 1u] >> 32);
        uint32_t bidx = (uint32_t)out_4n[4u * i + 3u];
        uint64_t dig = 0ULL;
        if (!kont_shm_ring_fill_pattern_and_seal(ring, sl, ep, (seed_base + i) & 0xFFu,
                                                 byte_len, stream_id, bidx,
                                                 compute_digest, &dig)) {
            for (uint32_t j = i; j < count; ++j) {
                kont_shm_ring_abort_write(ring, (uint32_t)(out_4n[4u * j + 1u] >> 32), out_4n[4u * j]);
            }
            return 0;
        }
        out_4n[4u * i + 2u] = dig;
    }
    return 1;
}

uint32_t kont_shm_ring_pin_verify_unpin_batch(kont_shm_ring_t *ring, uint32_t count,
                                              const uint64_t *in_4n, int32_t require_0ulp,
                                              int32_t unpin_mode) {
    if (!ring || !in_4n || count == 0u || count > KONT_SHM_MAX_BATCH) {
        return 0u;
    }
    uint32_t ok_n = 0u;
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = in_4n[4u * i];
        uint32_t sl = (uint32_t)(in_4n[4u * i + 1u] >> 32);
        uint64_t dig = in_4n[4u * i + 2u];
        if (kont_shm_ring_try_pin(ring, sl, ep)) {
            int32_t good = require_0ulp
                               ? kont_shm_ring_verify_digest64(ring, sl, ep, dig, 1)
                               : 1;
            if (good) {
                ++ok_n;
            }
            kont_shm_ring_unpin(ring, sl, good ? unpin_mode : KONT_SHM_UNPIN_RECYCLE);
        }
    }
    return ok_n;
}

/* --- Direct Off-Heap Raw Address Copy Helpers (0 B Gambit GC heap!) --- */

int32_t kont_shm_ring_copy_from_addr_seal(kont_shm_ring_t *ring, uint32_t slot_idx,
                                          uint64_t epoch, uint64_t src_addr,
                                          uint32_t len, uint32_t stream_id,
                                          uint32_t block_idx, int32_t compute_digest,
                                          uint64_t *out_digest64) {
    if (!ring || (len > 0u && src_addr == 0ULL)) {
        return 0;
    }
    const uint8_t *sp = (len > 0u) ? (const uint8_t *)(uintptr_t)src_addr : NULL;
    return kont_shm_ring_write_and_seal(ring, slot_idx, epoch, sp, len,
                                        stream_id, block_idx, compute_digest, out_digest64);
}

int32_t kont_shm_ring_copy_to_addr(kont_shm_ring_t *ring, uint32_t slot_idx,
                                   uint64_t epoch, uint64_t dst_addr, uint32_t max_len) {
    if (!ring || (max_len > 0u && dst_addr == 0ULL)) {
        return -1;
    }
    uint8_t *dp = (max_len > 0u) ? (uint8_t *)(uintptr_t)dst_addr : NULL;
    uint32_t got = 0u;
    if (!kont_shm_ring_read_copy(ring, slot_idx, epoch, dp, max_len, &got)) {
        return -1;
    }
    return (int32_t)got;
}

/* --- Native VM-Page Aligned Off-Heap Buffer Allocator (16 KiB on Apple Silicon) --- */

void *kont_m5b_alloc_page_buf(uint64_t want_bytes, uint64_t *out_aligned_bytes) {
    uint64_t pg = (uint64_t)KONT_PLATFORM_VM_PAGE_BYTES;
    uint64_t sz = (want_bytes == 0ULL) ? pg : kont_platform_align_up(want_bytes, pg);
    if (sz == 0ULL) return NULL;
    void *ptr = NULL;
    if (posix_memalign(&ptr, (size_t)pg, (size_t)sz) != 0 || !ptr) {
        return NULL;
    }
    memset(ptr, 0, (size_t)sz);
    if (out_aligned_bytes) *out_aligned_bytes = sz;
    return ptr;
}

void kont_m5b_free_page_buf(void *ptr) {
    free(ptr);
}
