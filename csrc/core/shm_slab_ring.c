/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Same-Host Zero-Copy POSIX mmap/SHM Off-Heap Arena Slab Ring
 * (`csrc/core/shm_slab_ring.c`).
 *
 * Pure C11 + POSIX `mmap(MAP_SHARED)`. Zero mutexes on the data path; all slot
 * ownership transfers go through single-word `_Atomic uint64_t` CAS transitions
 * `[state:2 | pins:14 | epoch:48]`.
 */

#include "kont_shm_slab_ring.h"

#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define KONT_SHM_PATH_CAP 512u
#define KONT_FNV64_OFFSET 0xCBF29CE484222325ULL
#define KONT_FNV64_PRIME  0x00000100000001B3ULL

struct kont_shm_ring {
    uint8_t           *base;
    kont_shm_header_t *hdr;
    kont_shm_slot_t   *slots;
    uint8_t           *data;
    uint32_t           n_slots;
    uint32_t           slot_bytes;
    uint64_t           data_offset;
    uint64_t           total_bytes;
    char               path[KONT_SHM_PATH_CAP];
};

uint64_t kont_shm_fnv64_bytes(const uint8_t *data, size_t len) {
    uint64_t h = KONT_FNV64_OFFSET;
    if (!data || len == 0u) {
        return h;
    }
    for (size_t i = 0u; i < len; ++i) {
        h ^= (uint64_t)data[i];
        h *= KONT_FNV64_PRIME;
    }
    return h;
}

/* --- Low-level lock-free slot state machine (CBMC-verified core) --- */

int32_t kont_shm_slot_try_acquire_write(kont_shm_slot_t *slot, uint64_t *out_epoch) {
    if (!slot || !out_epoch) {
        return 0;
    }
    uint64_t w = atomic_load_explicit(&slot->word, memory_order_acquire);
    uint32_t st = kont_shm_unpack_state(w);
    uint32_t pins = kont_shm_unpack_pins(w);
    uint64_t ep = kont_shm_unpack_epoch(w);
    if (st != KONT_SHM_STATE_FREE || pins != 0u || ep >= KONT_SHM_EPOCH_MAX) {
        return 0;
    }
    uint64_t desired = kont_shm_pack_word(KONT_SHM_STATE_WRITING, 0u, ep);
    if (atomic_compare_exchange_strong_explicit(
            &slot->word, &w, desired,
            memory_order_acq_rel, memory_order_relaxed)) {
        *out_epoch = ep;
        return 1;
    }
    return 0;
}

int32_t kont_shm_slot_seal(kont_shm_slot_t *slot, uint64_t epoch,
                           uint32_t payload_len, uint32_t stream_id,
                           uint32_t block_idx, uint32_t has_fnv64, uint64_t fnv64) {
    if (!slot || epoch > KONT_SHM_EPOCH_MAX) {
        return 0;
    }
    uint64_t expected = kont_shm_pack_word(KONT_SHM_STATE_WRITING, 0u, epoch);
    if (atomic_load_explicit(&slot->word, memory_order_acquire) != expected) {
        return 0;
    }
    slot->payload_len = payload_len;
    slot->stream_id = stream_id;
    slot->block_idx = block_idx;
    slot->flags = has_fnv64 ? KONT_SHM_FLAG_HAS_FNV64 : 0u;
    slot->fnv64 = fnv64;
    uint64_t desired = kont_shm_pack_word(KONT_SHM_STATE_SEALED, 0u, epoch);
    return atomic_compare_exchange_strong_explicit(
               &slot->word, &expected, desired,
               memory_order_release, memory_order_relaxed)
               ? 1
               : 0;
}

int32_t kont_shm_slot_abort_write(kont_shm_slot_t *slot, uint64_t epoch) {
    if (!slot || epoch >= KONT_SHM_EPOCH_MAX) {
        return 0;
    }
    uint64_t expected = kont_shm_pack_word(KONT_SHM_STATE_WRITING, 0u, epoch);
    uint64_t desired = kont_shm_pack_word(KONT_SHM_STATE_FREE, 0u, epoch + 1ULL);
    return atomic_compare_exchange_strong_explicit(
               &slot->word, &expected, desired,
               memory_order_release, memory_order_relaxed)
               ? 1
               : 0;
}

int32_t kont_shm_slot_try_pin(kont_shm_slot_t *slot, uint64_t want_epoch) {
    if (!slot || want_epoch > KONT_SHM_EPOCH_MAX) {
        return 0;
    }
    uint64_t w = atomic_load_explicit(&slot->word, memory_order_acquire);
    for (;;) {
        uint32_t st = kont_shm_unpack_state(w);
        uint32_t pins = kont_shm_unpack_pins(w);
        uint64_t ep = kont_shm_unpack_epoch(w);
#ifdef MUTANT_PIN_OVERFLOW
        if (st != KONT_SHM_STATE_SEALED || ep != want_epoch) {
            return 0;
        }
#else
        if (st != KONT_SHM_STATE_SEALED || ep != want_epoch || pins >= KONT_SHM_MAX_PINS) {
            return 0;
        }
#endif
        uint64_t desired = kont_shm_pack_word(KONT_SHM_STATE_SEALED, pins + 1u, ep);
        if (atomic_compare_exchange_weak_explicit(
                &slot->word, &w, desired,
                memory_order_acq_rel, memory_order_acquire)) {
            return 1;
        }
    }
}

int32_t kont_shm_slot_unpin(kont_shm_slot_t *slot, int32_t mode, int32_t *out_recycled) {
    if (out_recycled) {
        *out_recycled = 0;
    }
    if (!slot) {
        return 0;
    }
    uint64_t w = atomic_load_explicit(&slot->word, memory_order_acquire);
    for (;;) {
        uint32_t st = kont_shm_unpack_state(w);
        uint32_t pins = kont_shm_unpack_pins(w);
        uint64_t ep = kont_shm_unpack_epoch(w);
        if (pins == 0u || (st != KONT_SHM_STATE_SEALED && st != KONT_SHM_STATE_RETIRED)) {
            return 0;
        }
        uint32_t np = pins - 1u;
        uint64_t desired;
        int32_t recycled = 0;
        if (mode == KONT_SHM_UNPIN_RECYCLE && np == 0u && ep < KONT_SHM_EPOCH_MAX) {
#ifdef MUTANT_NO_EPOCH_BUMP
            desired = kont_shm_pack_word(KONT_SHM_STATE_FREE, 0u, ep);
#else
            desired = kont_shm_pack_word(KONT_SHM_STATE_FREE, 0u, ep + 1ULL);
#endif
            recycled = 1;
        } else if (mode == KONT_SHM_UNPIN_RETIRE && np == 0u) {
            desired = kont_shm_pack_word(KONT_SHM_STATE_RETIRED, 0u, ep);
        } else {
            desired = kont_shm_pack_word(st, np, ep);
        }
        if (atomic_compare_exchange_weak_explicit(
                &slot->word, &w, desired,
                memory_order_acq_rel, memory_order_acquire)) {
            if (out_recycled) {
                *out_recycled = recycled;
            }
            return 1;
        }
    }
}

int32_t kont_shm_slot_try_recycle(kont_shm_slot_t *slot) {
    if (!slot) {
        return 0;
    }
    uint64_t w = atomic_load_explicit(&slot->word, memory_order_acquire);
    for (;;) {
        uint32_t st = kont_shm_unpack_state(w);
        uint32_t pins = kont_shm_unpack_pins(w);
        uint64_t ep = kont_shm_unpack_epoch(w);
#ifdef MUTANT_RECYCLE_PINNED
        if ((st != KONT_SHM_STATE_SEALED && st != KONT_SHM_STATE_RETIRED) ||
            ep >= KONT_SHM_EPOCH_MAX) {
            return 0;
        }
#else
        if ((st != KONT_SHM_STATE_SEALED && st != KONT_SHM_STATE_RETIRED) ||
            pins != 0u || ep >= KONT_SHM_EPOCH_MAX) {
            return 0;
        }
#endif
#ifdef MUTANT_NO_EPOCH_BUMP
        uint64_t desired = kont_shm_pack_word(KONT_SHM_STATE_FREE, 0u, ep);
#else
        uint64_t desired = kont_shm_pack_word(KONT_SHM_STATE_FREE, 0u, ep + 1ULL);
#endif
        if (atomic_compare_exchange_weak_explicit(
                &slot->word, &w, desired,
                memory_order_acq_rel, memory_order_acquire)) {
            return 1;
        }
    }
}

int32_t kont_shm_slot_audit_check(const kont_shm_slot_t *slot, uint64_t want_epoch,
                                  uint64_t computed_fnv64, uint64_t want_fnv64,
                                  int32_t require_0ulp) {
    if (!slot) {
        return 0;
    }
    uint64_t w = atomic_load_explicit(&slot->word, memory_order_acquire);
    uint32_t st = kont_shm_unpack_state(w);
    uint32_t pins = kont_shm_unpack_pins(w);
    uint64_t ep = kont_shm_unpack_epoch(w);
    if (st != KONT_SHM_STATE_SEALED || pins == 0u || ep != want_epoch) {
        return 0;
    }
    if (!require_0ulp) {
        return 1;
    }
#ifdef MUTANT_SKIP_DIGEST
    (void)computed_fnv64;
    (void)want_fnv64;
    return 1;
#else
    if ((slot->flags & KONT_SHM_FLAG_HAS_FNV64) != 0u && slot->fnv64 != want_fnv64) {
        return 0;
    }
    return (computed_fnv64 == want_fnv64) ? 1 : 0;
#endif
}

/* --- POSIX mmap(MAP_SHARED) ring lifecycle & helpers --- */

static int compute_layout(uint32_t n_slots, uint32_t slot_bytes,
                          uint64_t *out_data_off, uint64_t *out_total) {
    if (n_slots == 0u || n_slots > KONT_SHM_MAX_SLOTS ||
        slot_bytes == 0u || slot_bytes > KONT_SHM_MAX_SLOT_BYTES) {
        return 0;
    }
    uint64_t meta = (uint64_t)sizeof(kont_shm_header_t) +
                    (uint64_t)n_slots * (uint64_t)sizeof(kont_shm_slot_t);
    uint64_t align = (uint64_t)KONT_SHM_PAGE_ALIGN;
    uint64_t data_off = (meta + (align - 1ULL)) & ~(align - 1ULL);
    uint64_t payload_tot = (uint64_t)n_slots * (uint64_t)slot_bytes;
    if (data_off > UINT64_MAX - payload_tot) {
        return 0;
    }
    *out_data_off = data_off;
    *out_total = data_off + payload_tot;
    return 1;
}

static kont_shm_ring_t *alloc_ring_handle(uint8_t *base, uint32_t n_slots,
                                          uint32_t slot_bytes, uint64_t data_off,
                                          uint64_t total_bytes, const char *path) {
    kont_shm_ring_t *r = (kont_shm_ring_t *)calloc(1u, sizeof(kont_shm_ring_t));
    if (!r) {
        return NULL;
    }
    r->base = base;
    r->hdr = (kont_shm_header_t *)base;
    r->slots = (kont_shm_slot_t *)(base + sizeof(kont_shm_header_t));
    r->data = base + data_off;
    r->n_slots = n_slots;
    r->slot_bytes = slot_bytes;
    r->data_offset = data_off;
    r->total_bytes = total_bytes;
    size_t plen = strlen(path);
    if (plen < KONT_SHM_PATH_CAP) {
        memcpy(r->path, path, plen + 1u);
    }
    return r;
}

kont_shm_ring_t *kont_shm_ring_create(const char *path, uint32_t region_id,
                                      uint32_t n_slots, uint32_t slot_bytes) {
    if (!path || path[0] == '\0' || strlen(path) >= KONT_SHM_PATH_CAP) {
        return NULL;
    }
    uint64_t data_off = 0ULL;
    uint64_t total_bytes = 0ULL;
    if (!compute_layout(n_slots, slot_bytes, &data_off, &total_bytes)) {
        return NULL;
    }
    int fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) {
        return NULL;
    }
    if (ftruncate(fd, (off_t)total_bytes) != 0) {
        close(fd);
        unlink(path);
        return NULL;
    }
    void *mapped = mmap(NULL, (size_t)total_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) {
        unlink(path);
        return NULL;
    }
    uint8_t *base = (uint8_t *)mapped;
    memset(base, 0, (size_t)data_off);
    kont_shm_header_t *hdr = (kont_shm_header_t *)base;
    kont_shm_slot_t *slots = (kont_shm_slot_t *)(base + sizeof(kont_shm_header_t));
    for (uint32_t i = 0u; i < n_slots; ++i) {
        /* Start epoch at 1 so epoch 0 is strictly invalid/uninitialized. */
        atomic_init(&slots[i].word, kont_shm_pack_word(KONT_SHM_STATE_FREE, 0u, 1ULL));
    }
    hdr->version = KONT_SHM_RING_VERSION;
    hdr->region_id = region_id;
    hdr->n_slots = n_slots;
    hdr->slot_bytes = slot_bytes;
    hdr->data_offset = data_off;
    hdr->total_bytes = total_bytes;
    atomic_init(&hdr->next_alloc, 0ULL);
    atomic_init(&hdr->published_count, 0ULL);
    atomic_init(&hdr->recycled_count, 0ULL);
    atomic_thread_fence(memory_order_release);
    hdr->magic = KONT_SHM_RING_MAGIC;

    kont_shm_ring_t *r = alloc_ring_handle(base, n_slots, slot_bytes, data_off, total_bytes, path);
    if (!r) {
        munmap(mapped, (size_t)total_bytes);
        unlink(path);
    }
    return r;
}

kont_shm_ring_t *kont_shm_ring_open(const char *path) {
    if (!path || path[0] == '\0' || strlen(path) >= KONT_SHM_PATH_CAP) {
        return NULL;
    }
    int fd = open(path, O_RDWR, 0);
    if (fd < 0) {
        return NULL;
    }
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < (off_t)sizeof(kont_shm_header_t)) {
        close(fd);
        return NULL;
    }
    uint64_t fsz = (uint64_t)st.st_size;
    void *mapped = mmap(NULL, (size_t)fsz, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) {
        return NULL;
    }
    uint8_t *base = (uint8_t *)mapped;
    const kont_shm_header_t *hdr = (const kont_shm_header_t *)base;
    atomic_thread_fence(memory_order_acquire);
    uint64_t expect_off = 0ULL;
    uint64_t expect_tot = 0ULL;
    if (hdr->magic != KONT_SHM_RING_MAGIC ||
        hdr->version != KONT_SHM_RING_VERSION ||
        !compute_layout(hdr->n_slots, hdr->slot_bytes, &expect_off, &expect_tot) ||
        hdr->data_offset != expect_off ||
        hdr->total_bytes != expect_tot ||
        fsz < expect_tot) {
        munmap(mapped, (size_t)fsz);
        return NULL;
    }
    kont_shm_ring_t *r = alloc_ring_handle(base, hdr->n_slots, hdr->slot_bytes,
                                           expect_off, fsz, path);
    if (!r) {
        munmap(mapped, (size_t)fsz);
    }
    return r;
}

void kont_shm_ring_close(kont_shm_ring_t *ring, int32_t unlink_file) {
    if (!ring) {
        return;
    }
    if (ring->base && ring->total_bytes > 0ULL) {
        munmap(ring->base, (size_t)ring->total_bytes);
    }
    if (unlink_file && ring->path[0] != '\0') {
        unlink(ring->path);
    }
    free(ring);
}

uint32_t kont_shm_ring_region_id(const kont_shm_ring_t *ring) {
    return ring ? ring->hdr->region_id : 0u;
}
uint32_t kont_shm_ring_n_slots(const kont_shm_ring_t *ring) {
    return ring ? ring->n_slots : 0u;
}
uint32_t kont_shm_ring_slot_bytes(const kont_shm_ring_t *ring) {
    return ring ? ring->slot_bytes : 0u;
}
uint64_t kont_shm_ring_data_offset(const kont_shm_ring_t *ring) {
    return ring ? ring->data_offset : 0ULL;
}
uint64_t kont_shm_ring_slot_file_offset(const kont_shm_ring_t *ring, uint32_t slot_idx) {
    if (!ring || slot_idx >= ring->n_slots) {
        return 0ULL;
    }
    return ring->data_offset + (uint64_t)slot_idx * (uint64_t)ring->slot_bytes;
}
uint8_t *kont_shm_ring_slot_ptr(kont_shm_ring_t *ring, uint32_t slot_idx) {
    if (!ring || slot_idx >= ring->n_slots) {
        return NULL;
    }
    return ring->data + (size_t)slot_idx * (size_t)ring->slot_bytes;
}

int32_t kont_shm_ring_acquire_write(kont_shm_ring_t *ring,
                                    uint32_t *out_slot, uint64_t *out_epoch) {
    if (!ring || !out_slot || !out_epoch) {
        return 0;
    }
    uint32_t n = ring->n_slots;
    uint32_t start = (uint32_t)(atomic_fetch_add_explicit(
                                    &ring->hdr->next_alloc, 1ULL, memory_order_relaxed) %
                                (uint64_t)n);
    for (uint32_t i = 0u; i < n; ++i) {
        uint32_t idx = (start + i) % n;
        uint64_t ep = 0ULL;
        if (kont_shm_slot_try_acquire_write(&ring->slots[idx], &ep)) {
            *out_slot = idx;
            *out_epoch = ep;
            return 1;
        }
    }
    return 0;
}

int32_t kont_shm_ring_write_and_seal(kont_shm_ring_t *ring, uint32_t slot_idx,
                                     uint64_t epoch, const uint8_t *src,
                                     uint32_t len, uint32_t stream_id,
                                     uint32_t block_idx, int32_t compute_digest,
                                     uint64_t *out_fnv64) {
    if (!ring || slot_idx >= ring->n_slots || len > ring->slot_bytes || (len > 0u && !src)) {
        return 0;
    }
    uint64_t expected = kont_shm_pack_word(KONT_SHM_STATE_WRITING, 0u, epoch);
    if (atomic_load_explicit(&ring->slots[slot_idx].word, memory_order_acquire) != expected) {
        return 0;
    }
    uint8_t *dst = ring->data + (size_t)slot_idx * (size_t)ring->slot_bytes;
    if (len > 0u) {
        memcpy(dst, src, (size_t)len);
    }
    uint64_t dig = compute_digest ? kont_shm_fnv64_bytes(dst, (size_t)len) : 0ULL;
    if (!kont_shm_slot_seal(&ring->slots[slot_idx], epoch, len, stream_id,
                            block_idx, compute_digest ? 1u : 0u, dig)) {
        return 0;
    }
    atomic_fetch_add_explicit(&ring->hdr->published_count, 1ULL, memory_order_relaxed);
    if (out_fnv64) {
        *out_fnv64 = dig;
    }
    return 1;
}

int32_t kont_shm_ring_fill_pattern_and_seal(kont_shm_ring_t *ring, uint32_t slot_idx,
                                            uint64_t epoch, uint32_t seed_byte,
                                            uint32_t len, uint32_t stream_id,
                                            uint32_t block_idx, int32_t compute_digest,
                                            uint64_t *out_fnv64) {
    if (!ring || slot_idx >= ring->n_slots || len > ring->slot_bytes) {
        return 0;
    }
    uint64_t expected = kont_shm_pack_word(KONT_SHM_STATE_WRITING, 0u, epoch);
    if (atomic_load_explicit(&ring->slots[slot_idx].word, memory_order_acquire) != expected) {
        return 0;
    }
    uint8_t *dst = ring->data + (size_t)slot_idx * (size_t)ring->slot_bytes;
    if (len > 0u) {
        memset(dst, (int)(seed_byte & 0xFFu), (size_t)len);
        dst[0] = (uint8_t)((seed_byte ^ block_idx) & 0xFFu);
        if (len > 1u) {
            dst[len - 1u] = (uint8_t)((seed_byte + stream_id + block_idx) & 0xFFu);
        }
    }
    uint64_t dig = compute_digest ? kont_shm_fnv64_bytes(dst, (size_t)len) : 0ULL;
    if (!kont_shm_slot_seal(&ring->slots[slot_idx], epoch, len, stream_id,
                            block_idx, compute_digest ? 1u : 0u, dig)) {
        return 0;
    }
    atomic_fetch_add_explicit(&ring->hdr->published_count, 1ULL, memory_order_relaxed);
    if (out_fnv64) {
        *out_fnv64 = dig;
    }
    return 1;
}

int32_t kont_shm_ring_seal_raw(kont_shm_ring_t *ring, uint32_t slot_idx,
                               uint64_t epoch, uint32_t len, uint32_t stream_id,
                               uint32_t block_idx, int32_t compute_digest,
                               uint64_t *out_fnv64) {
    if (!ring || slot_idx >= ring->n_slots || len > ring->slot_bytes) {
        return 0;
    }
    const uint8_t *dst = ring->data + (size_t)slot_idx * (size_t)ring->slot_bytes;
    uint64_t dig = compute_digest ? kont_shm_fnv64_bytes(dst, (size_t)len) : 0ULL;
    if (!kont_shm_slot_seal(&ring->slots[slot_idx], epoch, len, stream_id,
                            block_idx, compute_digest ? 1u : 0u, dig)) {
        return 0;
    }
    atomic_fetch_add_explicit(&ring->hdr->published_count, 1ULL, memory_order_relaxed);
    if (out_fnv64) {
        *out_fnv64 = dig;
    }
    return 1;
}

int32_t kont_shm_ring_abort_write(kont_shm_ring_t *ring, uint32_t slot_idx, uint64_t epoch) {
    if (!ring || slot_idx >= ring->n_slots) {
        return 0;
    }
    return kont_shm_slot_abort_write(&ring->slots[slot_idx], epoch);
}

int32_t kont_shm_ring_try_pin(kont_shm_ring_t *ring, uint32_t slot_idx, uint64_t want_epoch) {
    if (!ring || slot_idx >= ring->n_slots) {
        return 0;
    }
    return kont_shm_slot_try_pin(&ring->slots[slot_idx], want_epoch);
}

int32_t kont_shm_ring_unpin(kont_shm_ring_t *ring, uint32_t slot_idx, int32_t mode) {
    if (!ring || slot_idx >= ring->n_slots) {
        return 0;
    }
    int32_t recycled = 0;
    int32_t ok = kont_shm_slot_unpin(&ring->slots[slot_idx], mode, &recycled);
    if (ok && recycled) {
        atomic_fetch_add_explicit(&ring->hdr->recycled_count, 1ULL, memory_order_relaxed);
    }
    return ok;
}

int32_t kont_shm_ring_try_recycle(kont_shm_ring_t *ring, uint32_t slot_idx) {
    if (!ring || slot_idx >= ring->n_slots) {
        return 0;
    }
    int32_t ok = kont_shm_slot_try_recycle(&ring->slots[slot_idx]);
    if (ok) {
        atomic_fetch_add_explicit(&ring->hdr->recycled_count, 1ULL, memory_order_relaxed);
    }
    return ok;
}

uint32_t kont_shm_ring_reclaim_unpinned(kont_shm_ring_t *ring) {
    if (!ring) {
        return 0u;
    }
    uint32_t count = 0u;
    for (uint32_t i = 0u; i < ring->n_slots; ++i) {
        if (kont_shm_ring_try_recycle(ring, i)) {
            ++count;
        }
    }
    return count;
}

int32_t kont_shm_ring_read_copy(const kont_shm_ring_t *ring, uint32_t slot_idx,
                                uint64_t want_epoch, uint8_t *dst,
                                uint32_t max_len, uint32_t *out_len) {
    if (!ring || slot_idx >= ring->n_slots || !out_len) {
        return 0;
    }
    const kont_shm_slot_t *sl = &ring->slots[slot_idx];
    uint64_t w = atomic_load_explicit(&sl->word, memory_order_acquire);
    if (kont_shm_unpack_state(w) != KONT_SHM_STATE_SEALED ||
        kont_shm_unpack_pins(w) == 0u ||
        kont_shm_unpack_epoch(w) != want_epoch) {
        return 0;
    }
    uint32_t plen = sl->payload_len;
    if (plen > ring->slot_bytes || plen > max_len || (plen > 0u && !dst)) {
        return 0;
    }
    if (plen > 0u) {
        const uint8_t *src = ring->data + (size_t)slot_idx * (size_t)ring->slot_bytes;
        memcpy(dst, src, (size_t)plen);
    }
    *out_len = plen;
    return 1;
}

int32_t kont_shm_ring_verify_fnv64(const kont_shm_ring_t *ring, uint32_t slot_idx,
                                   uint64_t want_epoch, uint64_t want_fnv64,
                                   int32_t require_0ulp) {
    if (!ring || slot_idx >= ring->n_slots) {
        return 0;
    }
    const kont_shm_slot_t *sl = &ring->slots[slot_idx];
    uint64_t w = atomic_load_explicit(&sl->word, memory_order_acquire);
    if (kont_shm_unpack_state(w) != KONT_SHM_STATE_SEALED ||
        kont_shm_unpack_pins(w) == 0u ||
        kont_shm_unpack_epoch(w) != want_epoch) {
        return 0;
    }
    uint32_t plen = sl->payload_len;
    if (plen > ring->slot_bytes) {
        return 0;
    }
    uint64_t computed = 0ULL;
    if (require_0ulp) {
        const uint8_t *src = ring->data + (size_t)slot_idx * (size_t)ring->slot_bytes;
        computed = kont_shm_fnv64_bytes(src, (size_t)plen);
    }
    return kont_shm_slot_audit_check(sl, want_epoch, computed, want_fnv64, require_0ulp);
}

uint32_t kont_shm_ring_slot_payload_len(const kont_shm_ring_t *ring, uint32_t slot_idx) {
    if (!ring || slot_idx >= ring->n_slots) {
        return 0u;
    }
    return ring->slots[slot_idx].payload_len;
}

uint64_t kont_shm_ring_slot_word(const kont_shm_ring_t *ring, uint32_t slot_idx) {
    if (!ring || slot_idx >= ring->n_slots) {
        return 0ULL;
    }
    return atomic_load_explicit(&ring->slots[slot_idx].word, memory_order_acquire);
}

int32_t kont_shm_ring_stats(const kont_shm_ring_t *ring, uint64_t out6[6]) {
    if (!ring || !out6) {
        return 0;
    }
    uint64_t sealed = 0ULL;
    uint64_t total_pins = 0ULL;
    for (uint32_t i = 0u; i < ring->n_slots; ++i) {
        uint64_t w = atomic_load_explicit(&ring->slots[i].word, memory_order_acquire);
        uint32_t st = kont_shm_unpack_state(w);
        if (st == KONT_SHM_STATE_SEALED) {
            ++sealed;
        }
        total_pins += (uint64_t)kont_shm_unpack_pins(w);
    }
    out6[0] = (uint64_t)ring->n_slots;
    out6[1] = (uint64_t)ring->slot_bytes;
    out6[2] = atomic_load_explicit(&ring->hdr->published_count, memory_order_acquire);
    out6[3] = atomic_load_explicit(&ring->hdr->recycled_count, memory_order_acquire);
    out6[4] = sealed;
    out6[5] = total_pins;
    return 1;
}
