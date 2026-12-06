/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for EMMU Tier-3 Unified
 * Single-mmap Content-Addressed Epistemic Pack-Store (`REQ-EMMU-12`):
 *   - Eliminates per-restore open/fstat/mmap/munmap syscalls by serving all
 *     checkpoints from a single persistent 4 KiB-aligned memory-mapped file.
 *   - Open-addressed (weaver_domain_tag, h_spine[32]) manifest directory with
 *     write-once immutability and 2-bit DRed retraction tombstones.
 *   - Tenant-scoped content-addressed head-blob deduplication with exact byte
 *     verification (zero cross-tenant side channels, zero hash-collision drift).
 *   - Crash-atomic generational compaction dropping all DRed tombstones and
 *     unreachable blobs via fsync + rename.
 *   - Directly `#include`d by CBMC (`dev/proofs/cbmc/epistemic-mmu-packstore-c11`).
 */

#ifndef KONTINUUM_EMMU_PACKSTORE_H
#define KONTINUUM_EMMU_PACKSTORE_H

#include "kont_emmu_cartridge.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_PACK_VERSION         = 1u,
    KONT_EMMU_PACK_STATE_EMPTY     = 0u,
    KONT_EMMU_PACK_STATE_WRITING   = 1u,
    KONT_EMMU_PACK_STATE_LIVE      = 2u,
    KONT_EMMU_PACK_STATE_RETRACTED = 3u
};

typedef struct {
    uint8_t  magic[8];          /* "KEMMUP1\0" */
    uint32_t version;           /* KONT_EMMU_PACK_VERSION */
    uint32_t generation;        /* monotone compaction generation (>= 1) */
    uint32_t dir_cap;           /* power-of-two directory slot count */
    uint32_t blob_cap;          /* power-of-two blob dedup table slot count */
    uint32_t live_entries;
    uint32_t retracted_entries;
    uint64_t arena_used_bytes;
    uint64_t arena_cap_bytes;
    uint64_t dir_offset;        /* 4096 (page aligned) */
    uint64_t blob_offset;       /* page aligned */
    uint64_t arena_offset;      /* page aligned */
    uint64_t total_file_bytes;
    uint32_t header_crc32c;     /* CRC32C over bytes [0 .. offsetof(header_crc32c)) */
    uint32_t reserved;
} kont_emmu_pack_hdr_t;

typedef struct {
    uint64_t state_seq;         /* low 2 bits = KONT_EMMU_PACK_STATE_* */
    uint32_t weaver_domain_tag;
    uint32_t n_heads;
    uint32_t head_elems;
    uint32_t conv1d_elems;
    uint32_t cow_head_count;
    uint32_t manifest_crc32c;
    uint64_t manifest_off;      /* offset inside Pack Arena */
    uint64_t manifest_bytes;
    uint8_t  h_spine[32];
    uint8_t  parent_h_spine[32];
    uint8_t  ghost_sig[16];
} kont_emmu_pack_entry_t;

typedef struct {
    uint64_t content_hash64;    /* 0 => empty slot */
    uint64_t blob_off;          /* offset inside Pack Arena */
    uint32_t blob_len;
    uint32_t blob_crc32c;
    uint32_t weaver_domain_tag; /* strictly tenant-scoped deduplication */
    uint32_t tier;
} kont_emmu_pack_blob_slot_t;

typedef struct {
    uint64_t blob_off;
    uint64_t content_hash64;
    uint32_t blob_len;
    uint32_t blob_crc32c;
    uint32_t tier;
    uint32_t reserved;
} kont_emmu_pack_head_ref_t;

typedef struct {
    uint32_t generation;
    uint32_t live_entries;
    uint32_t retracted_entries;
    uint32_t dedup_hits;
    uint32_t unique_blobs;
    uint32_t restore_syscalls;  /* strictly 0 on hot restore */
    uint64_t dedup_saved_bytes;
    uint64_t unique_bytes;
    uint64_t arena_used_bytes;
    uint64_t total_file_bytes;
} kont_emmu_pack_stats_t;

typedef struct kont_emmu_packstore kont_emmu_packstore_t;

/* --- Single-Source Inline Contract Predicates (Verified by CBMC & Runtime) --- */

static inline int kont_emmu_pack_restore_admitted(uint32_t entry_state,
                                                  uint32_t entry_domain,
                                                  uint32_t req_domain,
                                                  uint32_t spine_matched,
                                                  uint32_t crc_ok,
                                                  uint32_t seam_ok,
                                                  uint32_t cow_head_count,
                                                  uint32_t parent_matched) {
#ifdef MUTANT_PACK_RESTORE_RETRACTED
    if (entry_state == KONT_EMMU_PACK_STATE_RETRACTED) {
        entry_state = KONT_EMMU_PACK_STATE_LIVE;
    }
#endif
#ifdef MUTANT_PACK_CROSS_TENANT_RESTORE
    (void)entry_domain;
    entry_domain = req_domain;
#endif
#ifdef MUTANT_PACK_SKIP_CRC
    (void)crc_ok;
    crc_ok = 1u;
#endif
#ifdef MUTANT_PACK_SKIP_SEAM
    (void)seam_ok;
    seam_ok = 1u;
#endif
    return (entry_state == KONT_EMMU_PACK_STATE_LIVE &&
            req_domain != 0u &&
            entry_domain == req_domain &&
            spine_matched != 0u &&
            crc_ok != 0u &&
            seam_ok != 0u &&
            (cow_head_count == 0u || parent_matched != 0u)) ? 1 : 0;
}

static inline int kont_emmu_pack_dedup_admitted(uint32_t blob_domain,
                                                uint32_t req_domain,
                                                uint32_t blob_tier,
                                                uint32_t req_tier,
                                                uint64_t blob_hash,
                                                uint64_t req_hash,
                                                uint32_t bytes_exact_match) {
#ifdef MUTANT_PACK_CROSS_TENANT_DEDUP
    (void)blob_domain;
    blob_domain = req_domain;
#endif
#ifdef MUTANT_PACK_SKIP_EXACT_BYTES
    (void)bytes_exact_match;
    bytes_exact_match = 1u;
#endif
    return (req_domain != 0u &&
            blob_domain == req_domain &&
            blob_tier == req_tier &&
            blob_hash != 0u &&
            blob_hash == req_hash &&
            bytes_exact_match != 0u) ? 1 : 0;
}

static inline int kont_emmu_pack_put_admitted(uint32_t req_domain,
                                              uint32_t already_live,
                                              uint32_t seam_ok) {
#ifdef MUTANT_PACK_OVERWRITE_LIVE
    (void)already_live;
    already_live = 0u;
#endif
    return (req_domain != 0u && already_live == 0u && seam_ok != 0u) ? 1 : 0;
}

static inline int kont_emmu_pack_compact_admitted(uint32_t old_gen,
                                                  uint32_t new_gen,
                                                  uint32_t live_before,
                                                  uint32_t live_after,
                                                  uint32_t retracted_after,
                                                  uint32_t atomic_rename_ok) {
#ifdef MUTANT_PACK_COMPACT_LEAKS_TOMBSTONE
    (void)retracted_after;
    retracted_after = 0u;
#endif
    return (new_gen == old_gen + 1u &&
            live_after == live_before &&
            retracted_after == 0u &&
            atomic_rename_ok != 0u) ? 1 : 0;
}

/* --- Runtime API --- */

kont_emmu_packstore_t *kont_emmu_pack_open(const char *path,
                                           uint32_t dir_cap,
                                           uint32_t blob_cap,
                                           uint64_t arena_cap_bytes);

void kont_emmu_pack_close(kont_emmu_packstore_t *store);

int32_t kont_emmu_pack_put(kont_emmu_packstore_t *store,
                           uint32_t weaver_domain_tag,
                           const uint8_t h_spine[32],
                           const uint8_t parent_h_spine[32],
                           const uint8_t ghost_sig[16],
                           const uint8_t *head_tiers,
                           const float *heads_f32,
                           uint32_t n_heads,
                           uint32_t head_elems,
                           const float *conv1d_seam_f32,
                           uint32_t conv1d_elems,
                           kont_emmu_pack_stats_t *out_stats);

int32_t kont_emmu_pack_restore(kont_emmu_packstore_t *store,
                               uint32_t req_weaver_domain,
                               const uint8_t req_h_spine[32],
                               const uint8_t req_parent_h_spine[32],
                               const float *parent_heads_f32,
                               float *out_heads_f32,
                               uint32_t expected_n_heads,
                               uint32_t expected_head_elems,
                               float *out_conv1d_seam_f32,
                               uint32_t expected_conv1d_elems,
                               kont_emmu_pack_stats_t *out_stats);

int32_t kont_emmu_pack_dred_retract(kont_emmu_packstore_t *store,
                                    uint32_t req_weaver_domain,
                                    const uint8_t h_spine[32]);

int32_t kont_emmu_pack_compact_atomic(kont_emmu_packstore_t *store,
                                      kont_emmu_pack_stats_t *out_stats);

int32_t kont_emmu_pack_get_stats(const kont_emmu_packstore_t *store,
                                 kont_emmu_pack_stats_t *out_stats);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_PACKSTORE_H */
