/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Same-Host Zero-Copy POSIX mmap/SHM Off-Heap Arena Slab Ring
 * (`csrc/include/kont_shm_slab_ring.h`).
 *
 * Grounded in `dev/proofs/lean/ActorFastRpcAndShmArenaSafety.lean` (Thms 5-9)
 * and verified with CBMC (`dev/proofs/cbmc/shm-slab-ring-c11/harness.c`).
 *
 * 64-bit C11 `_Atomic uint64_t` slot state word layout:
 *   bits [63:62] : state  (0=FREE, 1=WRITING, 2=SEALED_IMMUTABLE, 3=RETIRED)
 *   bits [61:48] : pins   (0..16383 concurrent cross-process reader pins)
 *   bits [47:0]  : epoch  (48-bit monotonic ABA-prevention generation)
 *
 * Data region is 4096-byte page aligned inside a `MAP_SHARED` backing file so
 * sibling OS processes can attach via `kont_shm_ring_open()`, pin off-heap KV
 * slabs with zero Gambit GC heap exposure and zero AES-GCM CPU cost, and wrap
 * raw pointers directly (e.g. Metal `MTLBuffer(bytesNoCopy:)` / C arena DMA).
 */

#ifndef KONT_SHM_SLAB_RING_H
#define KONT_SHM_SLAB_RING_H

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SHM_RING_MAGIC        0x4B53484D52494E47ULL /* "KSHMRING" */
#define KONT_SHM_RING_VERSION      2u /* v2: 4-lane hardware Castagnoli CRC32C-64 Audit0ULP digest */
#define KONT_SHM_PAGE_ALIGN        4096u
#define KONT_SHM_MAX_SLOTS         65536u
#define KONT_SHM_MAX_SLOT_BYTES    (16u * 1024u * 1024u) /* 16 MiB */

#define KONT_SHM_STATE_FREE        0u
#define KONT_SHM_STATE_WRITING     1u
#define KONT_SHM_STATE_SEALED      2u
#define KONT_SHM_STATE_RETIRED     3u

#define KONT_SHM_STATE_SHIFT       62u
#define KONT_SHM_PINS_SHIFT        48u
#define KONT_SHM_STATE_MASK        0x3ULL
#define KONT_SHM_PINS_MASK         0x3FFFULL
#define KONT_SHM_MAX_PINS          16383u /* (1u << 14) - 1u */
#define KONT_SHM_EPOCH_MASK        0x0000FFFFFFFFFFFFULL
#define KONT_SHM_EPOCH_MAX         0x0000FFFFFFFFFFFFULL

#define KONT_SHM_FLAG_HAS_DIGEST64 1u

#define KONT_SHM_UNPIN_ONLY        0
#define KONT_SHM_UNPIN_RETIRE      1
#define KONT_SHM_UNPIN_RECYCLE     2

/* 64-byte cacheline-aligned shared ring header at offset 0 of the mmap region. */
typedef struct kont_shm_header {
    uint64_t         magic;
    uint32_t         version;
    uint32_t         region_id;
    uint32_t         n_slots;
    uint32_t         slot_bytes;
    uint64_t         data_offset;
    uint64_t         total_bytes;
    _Atomic uint64_t next_alloc;
    _Atomic uint64_t published_count;
    _Atomic uint64_t recycled_count;
} kont_shm_header_t;

/* 64-byte cacheline-aligned per-slot descriptor (prevents cross-core false sharing). */
typedef struct kont_shm_slot {
    _Atomic uint64_t word;
    uint32_t         payload_len;
    uint32_t         stream_id;
    uint32_t         block_idx;
    uint32_t         flags;
    uint64_t         digest64;
    uint64_t         reserved[4];
} kont_shm_slot_t;

_Static_assert(sizeof(kont_shm_header_t) == 64u, "kont_shm_header_t must be 64 bytes");
_Static_assert(sizeof(kont_shm_slot_t) == 64u, "kont_shm_slot_t must be 64 bytes");

typedef struct kont_shm_ring kont_shm_ring_t;

/* Pure 64-bit slot word pack/unpack bijection (matches Lean 4 Thm 6). */
static inline uint64_t kont_shm_pack_word(uint32_t state, uint32_t pins, uint64_t epoch) {
    return (((uint64_t)(state & 0x3u)) << KONT_SHM_STATE_SHIFT) |
           (((uint64_t)(pins & KONT_SHM_MAX_PINS)) << KONT_SHM_PINS_SHIFT) |
           (epoch & KONT_SHM_EPOCH_MASK);
}

static inline uint32_t kont_shm_unpack_state(uint64_t word) {
    return (uint32_t)((word >> KONT_SHM_STATE_SHIFT) & KONT_SHM_STATE_MASK);
}

static inline uint32_t kont_shm_unpack_pins(uint64_t word) {
    return (uint32_t)((word >> KONT_SHM_PINS_SHIFT) & KONT_SHM_PINS_MASK);
}

static inline uint64_t kont_shm_unpack_epoch(uint64_t word) {
    return word & KONT_SHM_EPOCH_MASK;
}

/* Unified 4-domain QSBR reclaim guard (fuses CPU safepoint, Phase 18 hardware
 * Metal `gpu_fence_epoch`, parked `BranchActor` `min_parked_epoch`, and
 * cross-process SHM reader `pins == 0`; matches Lean 4 Thm 8). */
static inline int32_t kont_shm_four_domain_reclaimable(uint64_t retire_epoch,
                                                       uint64_t cpu_safe_epoch,
                                                       uint64_t gpu_fence_epoch,
                                                       uint64_t min_parked_epoch,
                                                       uint64_t slot_word) {
#ifdef MUTANT_FOUR_DOMAIN_OFF_BY_ONE
    return (cpu_safe_epoch >= retire_epoch &&
            gpu_fence_epoch >= retire_epoch &&
            min_parked_epoch >= retire_epoch &&
            kont_shm_unpack_pins(slot_word) == 0u) ? 1 : 0;
#else
    return (cpu_safe_epoch > retire_epoch &&
            gpu_fence_epoch > retire_epoch &&
            min_parked_epoch > retire_epoch &&
            kont_shm_unpack_pins(slot_word) == 0u) ? 1 : 0;
#endif
}

/* 4-lane interleaved Castagnoli CRC32C-64 + SplitMix64 finalizer for `Audit0ULP`.
 * Hardware-accelerated on ARMv8 (`__crc32cd`) & x86-64 SSE4.2 (`_mm_crc32_u64`),
 * bit-for-bit identical to `kont_shm_digest64_scalar_ref()` across all CPUs. */
uint64_t kont_shm_digest64_bytes(const uint8_t *data, size_t len);
uint64_t kont_shm_digest64_scalar_ref(const uint8_t *data, size_t len);
int32_t  kont_shm_digest_is_hw(void);

/* Low-level lock-free single-slot state transitions (directly verified by CBMC). */
int32_t kont_shm_slot_try_acquire_write(kont_shm_slot_t *slot, uint64_t *out_epoch);
int32_t kont_shm_slot_seal(kont_shm_slot_t *slot, uint64_t epoch,
                           uint32_t payload_len, uint32_t stream_id,
                           uint32_t block_idx, uint32_t has_digest64, uint64_t digest64);
int32_t kont_shm_slot_abort_write(kont_shm_slot_t *slot, uint64_t epoch);
int32_t kont_shm_slot_try_pin(kont_shm_slot_t *slot, uint64_t want_epoch);
int32_t kont_shm_slot_unpin(kont_shm_slot_t *slot, int32_t mode, int32_t *out_recycled);
int32_t kont_shm_slot_try_recycle(kont_shm_slot_t *slot);
int32_t kont_shm_slot_audit_check(const kont_shm_slot_t *slot, uint64_t want_epoch,
                                  uint64_t computed_digest64, uint64_t want_digest64,
                                  int32_t require_0ulp);

/* POSIX `MAP_SHARED` ring lifecycle (cross-process safe). */
kont_shm_ring_t *kont_shm_ring_create(const char *path, uint32_t region_id,
                                      uint32_t n_slots, uint32_t slot_bytes);
kont_shm_ring_t *kont_shm_ring_open(const char *path);
void             kont_shm_ring_close(kont_shm_ring_t *ring, int32_t unlink_file);

/* Geometry queries. */
uint32_t kont_shm_ring_region_id(const kont_shm_ring_t *ring);
uint32_t kont_shm_ring_n_slots(const kont_shm_ring_t *ring);
uint32_t kont_shm_ring_slot_bytes(const kont_shm_ring_t *ring);
uint64_t kont_shm_ring_data_offset(const kont_shm_ring_t *ring);
uint64_t kont_shm_ring_slot_file_offset(const kont_shm_ring_t *ring, uint32_t slot_idx);
uint8_t *kont_shm_ring_slot_ptr(kont_shm_ring_t *ring, uint32_t slot_idx);

/* Producer API (zero-lock CAS allocation + release-ordered seal). */
int32_t kont_shm_ring_acquire_write(kont_shm_ring_t *ring,
                                    uint32_t *out_slot, uint64_t *out_epoch);
int32_t kont_shm_ring_write_and_seal(kont_shm_ring_t *ring, uint32_t slot_idx,
                                     uint64_t epoch, const uint8_t *src,
                                     uint32_t len, uint32_t stream_id,
                                     uint32_t block_idx, int32_t compute_digest,
                                     uint64_t *out_digest64);
int32_t kont_shm_ring_fill_pattern_and_seal(kont_shm_ring_t *ring, uint32_t slot_idx,
                                            uint64_t epoch, uint32_t seed_byte,
                                            uint32_t len, uint32_t stream_id,
                                            uint32_t block_idx, int32_t compute_digest,
                                            uint64_t *out_digest64);
int32_t kont_shm_ring_seal_raw(kont_shm_ring_t *ring, uint32_t slot_idx,
                               uint64_t epoch, uint32_t len, uint32_t stream_id,
                               uint32_t block_idx, int32_t compute_digest,
                               uint64_t *out_digest64);
int32_t kont_shm_ring_abort_write(kont_shm_ring_t *ring, uint32_t slot_idx, uint64_t epoch);

/* Consumer API (acquire-ordered pin, in-place off-heap digest verify, release unpin). */
int32_t kont_shm_ring_try_pin(kont_shm_ring_t *ring, uint32_t slot_idx, uint64_t want_epoch);
int32_t kont_shm_ring_unpin(kont_shm_ring_t *ring, uint32_t slot_idx, int32_t mode);
int32_t kont_shm_ring_try_recycle(kont_shm_ring_t *ring, uint32_t slot_idx);
uint32_t kont_shm_ring_reclaim_unpinned(kont_shm_ring_t *ring);

int32_t kont_shm_ring_read_copy(const kont_shm_ring_t *ring, uint32_t slot_idx,
                                uint64_t want_epoch, uint8_t *dst,
                                uint32_t max_len, uint32_t *out_len);
int32_t kont_shm_ring_verify_digest64(const kont_shm_ring_t *ring, uint32_t slot_idx,
                                      uint64_t want_epoch, uint64_t want_digest64,
                                      int32_t require_0ulp);
uint32_t kont_shm_ring_slot_payload_len(const kont_shm_ring_t *ring, uint32_t slot_idx);
uint64_t kont_shm_ring_slot_word(const kont_shm_ring_t *ring, uint32_t slot_idx);

/* Telemetry: out6 = [n_slots, slot_bytes, published, recycled, active_sealed, total_pins]. */
int32_t kont_shm_ring_stats(const kont_shm_ring_t *ring, uint64_t out6[6]);

/* Native VM-page aligned off-heap staging buffer (`16 KiB` on Apple Silicon). */
void *kont_m5b_alloc_page_buf(uint64_t want_bytes, uint64_t *out_aligned_bytes);
void  kont_m5b_free_page_buf(void *ptr);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SHM_SLAB_RING_H */
