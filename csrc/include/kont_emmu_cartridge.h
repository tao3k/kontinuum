/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for EMMU Tier-3 Zero-Copy
 * Epistemic Cartridge & ARM64 NEON Stratified GDN Codec (`REQ-EMMU-8..9`):
 *   - 4 KiB-aligned crash-atomic binary cartridge persisting head-stratified
 *     CoW GDN checkpoints + causal conv1d (k=4) boundary seams with hardware
 *     CRC32C integrity, Weaver tenant binding, and immutable CoW parent hashes.
 *   - Vectorized ARM64 NEON FP16/Q8/Q4 head pack/unpack matching scalar
 *     contracts while keeping slow memory heads lossless FP16.
 *   - Directly `#include`d by CBMC (`dev/proofs/cbmc/epistemic-mmu-cartridge-c11`).
 */

#ifndef KONTINUUM_EMMU_CARTRIDGE_H
#define KONTINUUM_EMMU_CARTRIDGE_H

#include "kont_emmu_strat.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_EMMU_CART_VERSION         = 1u,
    KONT_EMMU_CART_PAGE_BYTES      = 4096u,
    KONT_EMMU_CART_FLAG_CONV1D_OK  = 1u << 0,
    KONT_EMMU_CART_FLAG_HAS_COW    = 1u << 1
};

typedef struct {
    uint8_t  magic[8];          /* "KEMMUC1\0" */
    uint32_t version;           /* KONT_EMMU_CART_VERSION */
    uint32_t weaver_domain_tag; /* non-zero tenant isolation domain */
    uint32_t n_heads;
    uint32_t head_elems;        /* elements per head (e.g. 128*128 = 16384) */
    uint32_t conv1d_elems;      /* causal conv1d (k=4) seam floats (> 0) */
    uint32_t cow_head_count;    /* number of COW_PARENT heads */
    uint32_t payload_offset;    /* 4096 (4 KiB mmap page boundary) */
    uint32_t flags;             /* KONT_EMMU_CART_FLAG_* */
    uint64_t payload_bytes;     /* exact byte length of tier_table + seam + heads */
    uint32_t payload_crc32c;    /* hardware Castagnoli CRC32C over payload */
    uint32_t reserved;
    uint8_t  h_spine[32];
    uint8_t  parent_h_spine[32];
    uint8_t  ghost_sig[16];
} kont_emmu_cart_hdr_t;

typedef struct {
    uint64_t file_bytes;
    uint64_t payload_bytes;
    uint32_t n_heads;
    uint32_t cow_head_count;
    uint32_t conv1d_elems;
    uint32_t payload_crc32c;
} kont_emmu_cart_stats_t;

/* --- Single-Source Inline Contract Predicates (Verified by CBMC & Runtime) --- */

static inline size_t kont_emmu_cart_align4096(size_t n) {
    return ((n + (size_t)(KONT_EMMU_CART_PAGE_BYTES - 1u)) /
            (size_t)KONT_EMMU_CART_PAGE_BYTES) *
           (size_t)KONT_EMMU_CART_PAGE_BYTES;
}

static inline int kont_emmu_cart_restore_admitted(uint32_t magic_ok,
                                                  uint32_t crc_ok,
                                                  uint32_t cart_domain,
                                                  uint32_t req_domain,
                                                  uint32_t spine_matched,
                                                  uint32_t conv1d_seam_valid,
                                                  uint32_t cow_head_count,
                                                  uint32_t parent_hash_matched) {
#ifdef MUTANT_CART_SKIP_MAGIC
    (void)magic_ok;
    magic_ok = 1u;
#endif
#ifdef MUTANT_CART_SKIP_CRC
    (void)crc_ok;
    crc_ok = 1u;
#endif
#ifdef MUTANT_CART_CROSS_TENANT
    (void)cart_domain;
    cart_domain = req_domain;
#endif
#ifdef MUTANT_CART_SKIP_SPINE
    (void)spine_matched;
    spine_matched = 1u;
#endif
#ifdef MUTANT_CART_DROP_CONV1D_SEAM
    (void)conv1d_seam_valid;
    conv1d_seam_valid = 1u;
#endif
#ifdef MUTANT_CART_COW_PARENT_MISMATCH
    (void)parent_hash_matched;
    parent_hash_matched = 1u;
#endif
    return (magic_ok != 0u &&
            crc_ok != 0u &&
            req_domain != 0u &&
            cart_domain == req_domain &&
            spine_matched != 0u &&
            conv1d_seam_valid != 0u &&
            (cow_head_count == 0u || parent_hash_matched != 0u)) ? 1 : 0;
}

static inline int kont_emmu_neon_pack_admitted(size_t required_bytes,
                                               size_t out_cap,
                                               uint32_t parent_read_only) {
#ifdef MUTANT_NEON_SKIP_CAP_CHECK
    (void)required_bytes;
    (void)out_cap;
    return (parent_read_only != 0u) ? 1 : 0;
#elif defined(MUTANT_NEON_MUTATE_PARENT)
    (void)parent_read_only;
    return (required_bytes <= out_cap) ? 1 : 0;
#else
    return (parent_read_only != 0u && required_bytes <= out_cap) ? 1 : 0;
#endif
}

/* --- Runtime Hardware CRC32C, ARM64 NEON Codec & Zero-Copy mmap Cartridge --- */

uint32_t kont_emmu_crc32c(const uint8_t *data, size_t len);

/* ARM64 NEON vectorized FP16 / Q8_0 / Q4_0 stratified head pack & unpack. */
size_t kont_emmu_gdn_pack_head_neon(const float *head_f32, uint32_t n_elems,
                                    uint32_t tier, uint8_t *out_buf, size_t out_cap);
int32_t kont_emmu_gdn_unpack_head_neon(const uint8_t *in_buf, size_t in_len,
                                       uint32_t tier, const float *parent_head_f32,
                                       float *out_f32, uint32_t n_elems);

/* Crash-atomic sealed cartridge write (write-once tmp + rename, 4 KiB page aligned). */
int32_t kont_emmu_cart_save_atomic(const char *path,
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
                                   kont_emmu_cart_stats_t *out_stats);

/* Zero-copy mmap cartridge restore (fail-closed on CRC / tenant / spine / seam / CoW parent). */
int32_t kont_emmu_cart_restore_mmap(const char *path,
                                    uint32_t req_weaver_domain,
                                    const uint8_t req_h_spine[32],
                                    const uint8_t req_parent_h_spine[32],
                                    const float *parent_heads_f32,
                                    float *out_heads_f32,
                                    uint32_t expected_n_heads,
                                    uint32_t expected_head_elems,
                                    float *out_conv1d_seam_f32,
                                    uint32_t expected_conv1d_elems,
                                    kont_emmu_cart_stats_t *out_stats);

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_EMMU_CARTRIDGE_H */
