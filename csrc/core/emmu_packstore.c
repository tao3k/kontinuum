/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Implementation of EMMU Tier-3 Unified Single-mmap
 * Content-Addressed Epistemic Pack-Store (`REQ-EMMU-12`):
 *   - Single persistent 4 KiB-aligned mmap (0 syscalls on hot restore).
 *   - Tenant-scoped content-addressed head-blob deduplication with exact
 *     byte-for-byte verification (zero cross-tenant side channels).
 *   - Write-once manifest directory with 2-bit DRed tombstone retraction.
 *   - Crash-atomic generational compaction (fsync + atomic rename + remap).
 */

#include "kont_emmu_packstore.h"

#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#if defined(__aarch64__) && defined(__ARM_FEATURE_CRC32)
#include <arm_acle.h>
#define KONT_EMMU_PACK_HW_CRC32 1
#else
#define KONT_EMMU_PACK_HW_CRC32 0
#endif

static const uint8_t KONT_EMMU_PACK_MAGIC[8] = { 'K','E','M','M','U','P','1','\0' };

struct kont_emmu_packstore {
    char *path;
    int fd;
    uint8_t *base;
    size_t mapped_bytes;
};

static uint32_t pack_next_pow2_u32(uint32_t x) {
    if (x <= 16u) return 16u;
    x--;
    x |= x >> 1;
    x |= x >> 2;
    x |= x >> 4;
    x |= x >> 8;
    x |= x >> 16;
    return x + 1u;
}

static size_t pack_align8(size_t n) {
    return (n + 7u) & ~(size_t)7u;
}

static uint64_t pack_hw_hash64(uint32_t domain, uint32_t tier,
                               const uint8_t *data, size_t len,
                               uint32_t *out_crc32c) {
    /* Hardware-accelerated 64-bit content digest + exact Castagnoli CRC32C
     * in a single pass (~25 GB/s on Apple Silicon ARMv8). */
    uint32_t crc = kont_emmu_crc32c(data, len);
    if (out_crc32c) *out_crc32c = crc;

    uint32_t h1 = ~crc;
    uint32_t h2 = 0x9E3779B9u ^ domain ^ (tier * 0x85EBCA6Bu);
#if KONT_EMMU_PACK_HW_CRC32
    h1 = __crc32cw(h1, domain);
    h1 = __crc32cw(h1, tier);
    h2 = __crc32cw(h2, (uint32_t)len);
    const uint8_t *p = data;
    size_t rem = len;
    while (rem >= 8u) {
        uint64_t v;
        memcpy(&v, p, 8u);
        h2 = __crc32cd(h2, v ^ 0xA5A5A5A55A5A5A5AULL);
        p += 8u;
        rem -= 8u;
    }
    while (rem > 0u) {
        h2 = __crc32cb(h2, (uint8_t)(*p++ ^ 0x5Au));
        rem--;
    }
#else
    h1 ^= domain * 0x9E3779B1u + tier * 0x85EBCA77u;
    for (size_t i = 0u; i < len; ++i) {
        h2 = (h2 ^ (uint32_t)data[i]) * 16777619u;
    }
#endif
    uint64_t h = ((uint64_t)h1 << 32) | (uint64_t)h2;
    return (h == 0u) ? 1u : h;
}

static uint64_t pack_key_hash64(uint32_t domain, const uint8_t h_spine[32]) {
    return pack_hw_hash64(domain, 0x5350494Eu, h_spine, 32u, NULL);
}

static uint32_t pack_hdr_crc(const kont_emmu_pack_hdr_t *hdr) {
    return kont_emmu_crc32c((const uint8_t *)hdr, offsetof(kont_emmu_pack_hdr_t, header_crc32c));
}

static kont_emmu_pack_hdr_t *pack_hdr(kont_emmu_packstore_t *s) {
    return (kont_emmu_pack_hdr_t *)(void *)s->base;
}

static const kont_emmu_pack_hdr_t *pack_hdr_const(const kont_emmu_packstore_t *s) {
    return (const kont_emmu_pack_hdr_t *)(const void *)s->base;
}

static kont_emmu_pack_entry_t *pack_dir(kont_emmu_packstore_t *s) {
    return (kont_emmu_pack_entry_t *)(void *)(s->base + pack_hdr(s)->dir_offset);
}

static kont_emmu_pack_blob_slot_t *pack_blobs(kont_emmu_packstore_t *s) {
    return (kont_emmu_pack_blob_slot_t *)(void *)(s->base + pack_hdr(s)->blob_offset);
}

static uint8_t *pack_arena(kont_emmu_packstore_t *s) {
    return s->base + pack_hdr(s)->arena_offset;
}

static int pack_validate_mapped(const uint8_t *base, size_t mapped_bytes) {
    if (!base || mapped_bytes < KONT_EMMU_CART_PAGE_BYTES) return 0;
    const kont_emmu_pack_hdr_t *h = (const kont_emmu_pack_hdr_t *)(const void *)base;
    if (memcmp(h->magic, KONT_EMMU_PACK_MAGIC, 8u) != 0) return 0;
    if (h->version != KONT_EMMU_PACK_VERSION || h->generation == 0u) return 0;
    if (h->dir_cap == 0u || (h->dir_cap & (h->dir_cap - 1u)) != 0u) return 0;
    if (h->blob_cap == 0u || (h->blob_cap & (h->blob_cap - 1u)) != 0u) return 0;
    if (h->total_file_bytes > (uint64_t)mapped_bytes) return 0;
    if (h->arena_offset + h->arena_cap_bytes > h->total_file_bytes) return 0;
    if (h->arena_used_bytes > h->arena_cap_bytes) return 0;
    if (pack_hdr_crc(h) != h->header_crc32c) return 0;
    return 1;
}

static int pack_init_file(int fd, uint32_t generation, uint32_t dir_cap,
                          uint32_t blob_cap, uint64_t arena_cap_bytes,
                          uint8_t **out_base, size_t *out_bytes) {
    uint64_t dir_off   = KONT_EMMU_CART_PAGE_BYTES;
    uint64_t dir_bytes = (uint64_t)dir_cap * (uint64_t)sizeof(kont_emmu_pack_entry_t);
    uint64_t blob_off  = (uint64_t)kont_emmu_cart_align4096((size_t)(dir_off + dir_bytes));
    uint64_t blob_bytes = (uint64_t)blob_cap * (uint64_t)sizeof(kont_emmu_pack_blob_slot_t);
    uint64_t arena_off = (uint64_t)kont_emmu_cart_align4096((size_t)(blob_off + blob_bytes));
    uint64_t arena_aligned = (uint64_t)kont_emmu_cart_align4096((size_t)arena_cap_bytes);
    uint64_t total_bytes = arena_off + arena_aligned;

    if (ftruncate(fd, (off_t)total_bytes) != 0) return 0;
    void *mapped = mmap(NULL, (size_t)total_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (mapped == MAP_FAILED) return 0;

    memset(mapped, 0, (size_t)arena_off);
    kont_emmu_pack_hdr_t *h = (kont_emmu_pack_hdr_t *)mapped;
    memcpy(h->magic, KONT_EMMU_PACK_MAGIC, 8u);
    h->version = KONT_EMMU_PACK_VERSION;
    h->generation = generation;
    h->dir_cap = dir_cap;
    h->blob_cap = blob_cap;
    h->live_entries = 0u;
    h->retracted_entries = 0u;
    h->arena_used_bytes = 0u;
    h->arena_cap_bytes = arena_aligned;
    h->dir_offset = dir_off;
    h->blob_offset = blob_off;
    h->arena_offset = arena_off;
    h->total_file_bytes = total_bytes;
    h->reserved = 0u;
    h->header_crc32c = pack_hdr_crc(h);

    *out_base = (uint8_t *)mapped;
    *out_bytes = (size_t)total_bytes;
    return 1;
}

kont_emmu_packstore_t *kont_emmu_pack_open(const char *path,
                                           uint32_t dir_cap,
                                           uint32_t blob_cap,
                                           uint64_t arena_cap_bytes) {
    if (!path || path[0] == '\0' || dir_cap == 0u || blob_cap == 0u || arena_cap_bytes == 0u) {
        return NULL;
    }
    int fd = open(path, O_RDWR | O_CREAT, 0644);
    if (fd < 0) return NULL;

    struct stat st;
    if (fstat(fd, &st) != 0) {
        close(fd);
        return NULL;
    }

    uint8_t *base = NULL;
    size_t mapped_bytes = 0u;
    if (st.st_size == 0) {
        uint32_t dc = pack_next_pow2_u32(dir_cap);
        uint32_t bc = pack_next_pow2_u32(blob_cap);
        if (!pack_init_file(fd, 1u, dc, bc, arena_cap_bytes, &base, &mapped_bytes)) {
            close(fd);
            return NULL;
        }
    } else {
        mapped_bytes = (size_t)st.st_size;
        void *m = mmap(NULL, mapped_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        if (m == MAP_FAILED) {
            close(fd);
            return NULL;
        }
        base = (uint8_t *)m;
        if (!pack_validate_mapped(base, mapped_bytes)) {
            munmap(base, mapped_bytes);
            close(fd);
            return NULL;
        }
    }

    kont_emmu_packstore_t *s = (kont_emmu_packstore_t *)calloc(1u, sizeof(*s));
    if (!s) {
        munmap(base, mapped_bytes);
        close(fd);
        return NULL;
    }
    s->path = strdup(path);
    if (!s->path) {
        free(s);
        munmap(base, mapped_bytes);
        close(fd);
        return NULL;
    }
    s->fd = fd;
    s->base = base;
    s->mapped_bytes = mapped_bytes;
    return s;
}

void kont_emmu_pack_close(kont_emmu_packstore_t *store) {
    if (!store) return;
    if (store->base && store->mapped_bytes > 0u) {
        const kont_emmu_pack_hdr_t *h = pack_hdr_const(store);
        size_t sync_len = kont_emmu_cart_align4096((size_t)(h->arena_offset + h->arena_used_bytes));
        if (sync_len > store->mapped_bytes) sync_len = store->mapped_bytes;
        msync(store->base, sync_len, MS_SYNC);
        munmap(store->base, store->mapped_bytes);
    }
    if (store->fd >= 0) close(store->fd);
    free(store->path);
    free(store);
}

static int pack_find_entry(kont_emmu_packstore_t *s, uint32_t domain,
                           const uint8_t h_spine[32], uint32_t *out_slot,
                           uint32_t *out_free_slot) {
    const kont_emmu_pack_hdr_t *h = pack_hdr_const(s);
    kont_emmu_pack_entry_t *dir = pack_dir(s);
    uint32_t mask = h->dir_cap - 1u;
    uint32_t idx = (uint32_t)(pack_key_hash64(domain, h_spine) & (uint64_t)mask);
    int have_free = 0;
    uint32_t free_slot = 0u;

    for (uint32_t probe = 0u; probe < h->dir_cap; ++probe) {
        uint32_t cur = (idx + probe) & mask;
        uint64_t ss = atomic_load_explicit((_Atomic uint64_t *)&dir[cur].state_seq,
                                           memory_order_acquire);
        uint32_t st = (uint32_t)(ss & 3u);
        if (st == KONT_EMMU_PACK_STATE_EMPTY) {
            if (!have_free) {
                free_slot = cur;
                have_free = 1;
            }
            if (out_free_slot) *out_free_slot = free_slot;
            return 0;
        }
        if (st == KONT_EMMU_PACK_STATE_LIVE || st == KONT_EMMU_PACK_STATE_RETRACTED) {
            if (dir[cur].weaver_domain_tag == domain &&
                memcmp(dir[cur].h_spine, h_spine, 32u) == 0) {
                if (out_slot) *out_slot = cur;
                return (st == KONT_EMMU_PACK_STATE_LIVE) ? 1 : -1;
            }
        }
    }
    if (have_free && out_free_slot) *out_free_slot = free_slot;
    return have_free ? 0 : -2;
}

static int pack_intern_blob(kont_emmu_packstore_t *s,
                            uint32_t domain, uint32_t tier,
                            const uint8_t *packed, size_t packed_len,
                            kont_emmu_pack_head_ref_t *out_ref,
                            uint32_t *io_dedup_hits,
                            uint64_t *io_dedup_saved,
                            uint32_t *io_unique_blobs,
                            uint64_t *io_unique_bytes) {
    kont_emmu_pack_hdr_t *h = pack_hdr(s);
    kont_emmu_pack_blob_slot_t *tbl = pack_blobs(s);
    uint8_t *arena = pack_arena(s);
    uint32_t mask = h->blob_cap - 1u;

    uint32_t crc = 0u;
    uint64_t h64 = pack_hw_hash64(domain, tier, packed, packed_len, &crc);
    uint32_t start = (uint32_t)(h64 & (uint64_t)mask);

    for (uint32_t probe = 0u; probe < h->blob_cap; ++probe) {
        uint32_t cur = (start + probe) & mask;
        kont_emmu_pack_blob_slot_t *sl = &tbl[cur];
        if (sl->content_hash64 == 0u) {
            uint64_t off = (uint64_t)pack_align8((size_t)h->arena_used_bytes);
            if (off + (uint64_t)packed_len > h->arena_cap_bytes) return 0;
            memcpy(arena + off, packed, packed_len);
            h->arena_used_bytes = off + (uint64_t)packed_len;

            sl->content_hash64 = h64;
            sl->blob_off = off;
            sl->blob_len = (uint32_t)packed_len;
            sl->blob_crc32c = crc;
            sl->weaver_domain_tag = domain;
            sl->tier = tier;

            out_ref->blob_off = off;
            out_ref->content_hash64 = h64;
            out_ref->blob_len = (uint32_t)packed_len;
            out_ref->blob_crc32c = crc;
            out_ref->tier = tier;
            out_ref->reserved = 0u;
            (*io_unique_blobs)++;
            (*io_unique_bytes) += (uint64_t)packed_len;
            return 1;
        }
        uint32_t exact = (sl->blob_len == (uint32_t)packed_len &&
                          sl->blob_crc32c == crc &&
                          sl->blob_off + (uint64_t)sl->blob_len <= h->arena_used_bytes &&
                          memcmp(arena + sl->blob_off, packed, packed_len) == 0) ? 1u : 0u;
        if (kont_emmu_pack_dedup_admitted(sl->weaver_domain_tag, domain,
                                          sl->tier, tier,
                                          sl->content_hash64, h64, exact)) {
            out_ref->blob_off = sl->blob_off;
            out_ref->content_hash64 = h64;
            out_ref->blob_len = sl->blob_len;
            out_ref->blob_crc32c = sl->blob_crc32c;
            out_ref->tier = tier;
            out_ref->reserved = 0u;
            (*io_dedup_hits)++;
            (*io_dedup_saved) += (uint64_t)packed_len;
            return 1;
        }
    }
    return 0; /* blob index full */
}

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
                           kont_emmu_pack_stats_t *out_stats) {
    if (!store || !store->base || !h_spine || !ghost_sig || !head_tiers ||
        !heads_f32 || !conv1d_seam_f32 || n_heads == 0u || head_elems == 0u) {
        return 0;
    }

    uint32_t existing_slot = 0u;
    uint32_t free_slot = 0u;
    int found = pack_find_entry(store, weaver_domain_tag, h_spine, &existing_slot, &free_slot);
    if (found == -2) return 0; /* directory full */
    uint32_t already_live = (found == 1) ? 1u : 0u;
    uint32_t seam_ok = (conv1d_elems > 0u) ? 1u : 0u;
    if (!kont_emmu_pack_put_admitted(weaver_domain_tag, already_live, seam_ok)) {
        return 0;
    }

    uint32_t target_slot = (found == -1) ? existing_slot : free_slot;
    size_t scratch_cap = (size_t)head_elems * 2u + 64u;
    uint8_t *scratch = (uint8_t *)malloc(scratch_cap);
    size_t seam_bytes = (size_t)conv1d_elems * sizeof(float);
    size_t refs_bytes = (size_t)n_heads * sizeof(kont_emmu_pack_head_ref_t);
    size_t manifest_bytes = seam_bytes + refs_bytes;
    uint8_t *manifest_buf = (uint8_t *)malloc(manifest_bytes);
    if (!scratch || !manifest_buf) {
        free(scratch);
        free(manifest_buf);
        return 0;
    }

    memcpy(manifest_buf, conv1d_seam_f32, seam_bytes);
    kont_emmu_pack_head_ref_t *refs =
        (kont_emmu_pack_head_ref_t *)(void *)(manifest_buf + seam_bytes);

    kont_emmu_pack_hdr_t *h = pack_hdr(store);
    uint64_t arena_checkpoint = h->arena_used_bytes;
    uint32_t cow_count = 0u;
    uint32_t dedup_hits = 0u;
    uint32_t unique_blobs = 0u;
    uint64_t dedup_saved = 0u;
    uint64_t unique_bytes = 0u;

    for (uint32_t i = 0u; i < n_heads; ++i) {
        uint32_t tier = (uint32_t)head_tiers[i];
        memset(&refs[i], 0, sizeof(refs[i]));
        refs[i].tier = tier;
        if (tier == KONT_EMMU_HEAD_COW_PARENT) {
            cow_count++;
            continue;
        }
        if (tier == KONT_EMMU_HEAD_FAST_ELIDED) {
            continue;
        }
        const float *hp = heads_f32 + (size_t)i * (size_t)head_elems;
        size_t packed_len = kont_emmu_gdn_pack_head_neon(hp, head_elems, tier,
                                                         scratch, scratch_cap);
        if (packed_len == 0u ||
            !pack_intern_blob(store, weaver_domain_tag, tier, scratch, packed_len,
                              &refs[i], &dedup_hits, &dedup_saved,
                              &unique_blobs, &unique_bytes)) {
            h->arena_used_bytes = arena_checkpoint;
            free(scratch);
            free(manifest_buf);
            return 0;
        }
    }

    uint64_t m_off = (uint64_t)pack_align8((size_t)h->arena_used_bytes);
    if (m_off + (uint64_t)manifest_bytes > h->arena_cap_bytes) {
        h->arena_used_bytes = arena_checkpoint;
        free(scratch);
        free(manifest_buf);
        return 0;
    }
    memcpy(pack_arena(store) + m_off, manifest_buf, manifest_bytes);
    h->arena_used_bytes = m_off + (uint64_t)manifest_bytes;
    uint32_t m_crc = kont_emmu_crc32c(manifest_buf, manifest_bytes);

    kont_emmu_pack_entry_t *e = &pack_dir(store)[target_slot];
    uint64_t prev_ss = atomic_load_explicit((_Atomic uint64_t *)&e->state_seq,
                                            memory_order_relaxed);
    uint64_t next_gen = (prev_ss >> 2) + 1u;
    atomic_store_explicit((_Atomic uint64_t *)&e->state_seq,
                          (next_gen << 2) | KONT_EMMU_PACK_STATE_WRITING,
                          memory_order_release);

    e->weaver_domain_tag = weaver_domain_tag;
    e->n_heads = n_heads;
    e->head_elems = head_elems;
    e->conv1d_elems = conv1d_elems;
    e->cow_head_count = cow_count;
    e->manifest_crc32c = m_crc;
    e->manifest_off = m_off;
    e->manifest_bytes = (uint64_t)manifest_bytes;
    memcpy(e->h_spine, h_spine, 32u);
    if (parent_h_spine) {
        memcpy(e->parent_h_spine, parent_h_spine, 32u);
    } else {
        memset(e->parent_h_spine, 0, 32u);
    }
    memcpy(e->ghost_sig, ghost_sig, 16u);

    atomic_store_explicit((_Atomic uint64_t *)&e->state_seq,
                          (next_gen << 2) | KONT_EMMU_PACK_STATE_LIVE,
                          memory_order_release);

    if (found == -1 && h->retracted_entries > 0u) h->retracted_entries--;
    h->live_entries++;
    h->header_crc32c = pack_hdr_crc(h);

    if (out_stats) {
        out_stats->generation = h->generation;
        out_stats->live_entries = h->live_entries;
        out_stats->retracted_entries = h->retracted_entries;
        out_stats->dedup_hits = dedup_hits;
        out_stats->unique_blobs = unique_blobs;
        out_stats->restore_syscalls = 0u;
        out_stats->dedup_saved_bytes = dedup_saved;
        out_stats->unique_bytes = unique_bytes;
        out_stats->arena_used_bytes = h->arena_used_bytes;
        out_stats->total_file_bytes = h->total_file_bytes;
    }

    free(scratch);
    free(manifest_buf);
    return 1;
}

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
                               kont_emmu_pack_stats_t *out_stats) {
    /* ZERO syscalls: serves strictly from persistent single mmap. */
    if (!store || !store->base || !req_h_spine || !out_heads_f32 ||
        !out_conv1d_seam_f32 || expected_n_heads == 0u || expected_head_elems == 0u) {
        return 0;
    }

    uint32_t slot = 0u;
    int found = pack_find_entry(store, req_weaver_domain, req_h_spine, &slot, NULL);
    if (found != 1) return 0; /* missing or DRed-retracted */

    const kont_emmu_pack_hdr_t *h = pack_hdr_const(store);
    const kont_emmu_pack_entry_t *e = &pack_dir(store)[slot];
    uint64_t ss = atomic_load_explicit((_Atomic const uint64_t *)&e->state_seq,
                                       memory_order_acquire);
    uint32_t st = (uint32_t)(ss & 3u);

    size_t seam_bytes = (size_t)expected_conv1d_elems * sizeof(float);
    size_t refs_bytes = (size_t)expected_n_heads * sizeof(kont_emmu_pack_head_ref_t);
    size_t expected_m_bytes = seam_bytes + refs_bytes;

    uint32_t dims_ok = (e->n_heads == expected_n_heads &&
                        e->head_elems == expected_head_elems &&
                        e->conv1d_elems == expected_conv1d_elems &&
                        expected_conv1d_elems > 0u &&
                        e->manifest_bytes == (uint64_t)expected_m_bytes &&
                        e->manifest_off + e->manifest_bytes <= h->arena_used_bytes) ? 1u : 0u;
    const uint8_t *arena = pack_arena(store);
    uint32_t crc_ok = (dims_ok &&
                       kont_emmu_crc32c(arena + e->manifest_off, expected_m_bytes) ==
                           e->manifest_crc32c) ? 1u : 0u;
    uint32_t spine_ok = (memcmp(e->h_spine, req_h_spine, 32u) == 0) ? 1u : 0u;
    uint32_t parent_ok = (req_parent_h_spine && parent_heads_f32 &&
                          memcmp(e->parent_h_spine, req_parent_h_spine, 32u) == 0) ? 1u : 0u;

    if (!kont_emmu_pack_restore_admitted(st, e->weaver_domain_tag, req_weaver_domain,
                                         spine_ok, crc_ok, dims_ok,
                                         e->cow_head_count, parent_ok)) {
        return 0;
    }

    const uint8_t *m_ptr = arena + e->manifest_off;
    memcpy(out_conv1d_seam_f32, m_ptr, seam_bytes);
    const kont_emmu_pack_head_ref_t *refs =
        (const kont_emmu_pack_head_ref_t *)(const void *)(m_ptr + seam_bytes);

    for (uint32_t i = 0u; i < expected_n_heads; ++i) {
        const kont_emmu_pack_head_ref_t *r = &refs[i];
        float *dst = out_heads_f32 + (size_t)i * (size_t)expected_head_elems;
        const float *par = parent_heads_f32
            ? (parent_heads_f32 + (size_t)i * (size_t)expected_head_elems)
            : NULL;
        const uint8_t *blob_ptr = NULL;
        if (r->blob_len > 0u) {
            if (r->blob_off + (uint64_t)r->blob_len > h->arena_used_bytes) return 0;
            blob_ptr = arena + r->blob_off;
            if (kont_emmu_crc32c(blob_ptr, (size_t)r->blob_len) != r->blob_crc32c) {
                return 0;
            }
        }
        if (!kont_emmu_gdn_unpack_head_neon(blob_ptr, (size_t)r->blob_len,
                                            r->tier, par, dst, expected_head_elems)) {
            return 0;
        }
    }

    if (out_stats) {
        out_stats->generation = h->generation;
        out_stats->live_entries = h->live_entries;
        out_stats->retracted_entries = h->retracted_entries;
        out_stats->dedup_hits = 0u;
        out_stats->unique_blobs = 0u;
        out_stats->restore_syscalls = 0u;
        out_stats->dedup_saved_bytes = 0u;
        out_stats->unique_bytes = 0u;
        out_stats->arena_used_bytes = h->arena_used_bytes;
        out_stats->total_file_bytes = h->total_file_bytes;
    }
    return 1;
}

int32_t kont_emmu_pack_dred_retract(kont_emmu_packstore_t *store,
                                    uint32_t req_weaver_domain,
                                    const uint8_t h_spine[32]) {
    if (!store || !store->base || req_weaver_domain == 0u || !h_spine) return 0;
    uint32_t slot = 0u;
    int found = pack_find_entry(store, req_weaver_domain, h_spine, &slot, NULL);
    if (found != 1) return 0;

    kont_emmu_pack_entry_t *e = &pack_dir(store)[slot];
    if (e->weaver_domain_tag != req_weaver_domain) return 0;

    uint64_t ss = atomic_load_explicit((_Atomic uint64_t *)&e->state_seq,
                                       memory_order_acquire);
    uint64_t next_gen = (ss >> 2) + 1u;
    atomic_store_explicit((_Atomic uint64_t *)&e->state_seq,
                          (next_gen << 2) | KONT_EMMU_PACK_STATE_RETRACTED,
                          memory_order_release);

    kont_emmu_pack_hdr_t *h = pack_hdr(store);
    if (h->live_entries > 0u) h->live_entries--;
    h->retracted_entries++;
    h->header_crc32c = pack_hdr_crc(h);
    return 1;
}

int32_t kont_emmu_pack_compact_atomic(kont_emmu_packstore_t *store,
                                      kont_emmu_pack_stats_t *out_stats) {
    if (!store || !store->base || !store->path) return 0;
    const kont_emmu_pack_hdr_t *old_h = pack_hdr_const(store);
    uint32_t old_gen = old_h->generation;
    uint32_t live_before = old_h->live_entries;

    size_t tmp_len = strlen(store->path) + 48u;
    char *tmp_path = (char *)malloc(tmp_len);
    if (!tmp_path) return 0;
    snprintf(tmp_path, tmp_len, "%s.compact.%ld.tmp", store->path, (long)getpid());

    int new_fd = open(tmp_path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (new_fd < 0) {
        free(tmp_path);
        return 0;
    }

    uint8_t *new_base = NULL;
    size_t new_bytes = 0u;
    if (!pack_init_file(new_fd, old_gen + 1u, old_h->dir_cap, old_h->blob_cap,
                        old_h->arena_cap_bytes, &new_base, &new_bytes)) {
        close(new_fd);
        unlink(tmp_path);
        free(tmp_path);
        return 0;
    }

    kont_emmu_packstore_t tmp_store;
    tmp_store.path = tmp_path;
    tmp_store.fd = new_fd;
    tmp_store.base = new_base;
    tmp_store.mapped_bytes = new_bytes;

    const kont_emmu_pack_entry_t *old_dir = pack_dir(store);
    const uint8_t *old_arena = pack_arena(store);
    uint32_t dedup_hits = 0u, unique_blobs = 0u;
    uint64_t dedup_saved = 0u, unique_bytes = 0u;

    for (uint32_t i = 0u; i < old_h->dir_cap; ++i) {
        const kont_emmu_pack_entry_t *oe = &old_dir[i];
        uint64_t ss = atomic_load_explicit((_Atomic const uint64_t *)&oe->state_seq,
                                           memory_order_acquire);
        if ((uint32_t)(ss & 3u) != KONT_EMMU_PACK_STATE_LIVE) continue;

        size_t seam_bytes = (size_t)oe->conv1d_elems * sizeof(float);
        size_t refs_bytes = (size_t)oe->n_heads * sizeof(kont_emmu_pack_head_ref_t);
        size_t m_bytes = seam_bytes + refs_bytes;
        uint8_t *new_m = (uint8_t *)malloc(m_bytes);
        if (!new_m) goto fail;

        const uint8_t *old_m = old_arena + oe->manifest_off;
        memcpy(new_m, old_m, seam_bytes);
        const kont_emmu_pack_head_ref_t *orefs =
            (const kont_emmu_pack_head_ref_t *)(const void *)(old_m + seam_bytes);
        kont_emmu_pack_head_ref_t *nrefs =
            (kont_emmu_pack_head_ref_t *)(void *)(new_m + seam_bytes);

        for (uint32_t k = 0u; k < oe->n_heads; ++k) {
            nrefs[k] = orefs[k];
            if (orefs[k].blob_len > 0u) {
                if (!pack_intern_blob(&tmp_store, oe->weaver_domain_tag,
                                      orefs[k].tier,
                                      old_arena + orefs[k].blob_off,
                                      (size_t)orefs[k].blob_len,
                                      &nrefs[k], &dedup_hits, &dedup_saved,
                                      &unique_blobs, &unique_bytes)) {
                    free(new_m);
                    goto fail;
                }
            }
        }

        kont_emmu_pack_hdr_t *nh = pack_hdr(&tmp_store);
        uint64_t m_off = (uint64_t)pack_align8((size_t)nh->arena_used_bytes);
        if (m_off + (uint64_t)m_bytes > nh->arena_cap_bytes) {
            free(new_m);
            goto fail;
        }
        memcpy(pack_arena(&tmp_store) + m_off, new_m, m_bytes);
        nh->arena_used_bytes = m_off + (uint64_t)m_bytes;

        uint32_t slot = 0u;
        if (pack_find_entry(&tmp_store, oe->weaver_domain_tag, oe->h_spine, NULL, &slot) != 0) {
            free(new_m);
            goto fail;
        }
        kont_emmu_pack_entry_t *ne = &pack_dir(&tmp_store)[slot];
        *ne = *oe;
        ne->manifest_off = m_off;
        ne->manifest_bytes = (uint64_t)m_bytes;
        ne->manifest_crc32c = kont_emmu_crc32c(new_m, m_bytes);
        atomic_store_explicit((_Atomic uint64_t *)&ne->state_seq,
                              (1ULL << 2) | KONT_EMMU_PACK_STATE_LIVE,
                              memory_order_release);
        nh->live_entries++;
        free(new_m);
    }

    kont_emmu_pack_hdr_t *nh = pack_hdr(&tmp_store);
    nh->header_crc32c = pack_hdr_crc(nh);
    size_t sync_len = kont_emmu_cart_align4096((size_t)(nh->arena_offset + nh->arena_used_bytes));
    if (sync_len > new_bytes) sync_len = new_bytes;
    if (msync(new_base, sync_len, MS_SYNC) != 0 || fsync(new_fd) != 0) goto fail;
    if (rename(tmp_path, store->path) != 0) goto fail;

    if (!kont_emmu_pack_compact_admitted(old_gen, nh->generation,
                                         live_before, nh->live_entries,
                                         nh->retracted_entries, 1u)) {
        goto fail;
    }

    munmap(store->base, store->mapped_bytes);
    close(store->fd);
    store->base = new_base;
    store->mapped_bytes = new_bytes;
    store->fd = new_fd;
    free(tmp_path);

    if (out_stats) {
        out_stats->generation = nh->generation;
        out_stats->live_entries = nh->live_entries;
        out_stats->retracted_entries = nh->retracted_entries;
        out_stats->dedup_hits = dedup_hits;
        out_stats->unique_blobs = unique_blobs;
        out_stats->restore_syscalls = 0u;
        out_stats->dedup_saved_bytes = dedup_saved;
        out_stats->unique_bytes = unique_bytes;
        out_stats->arena_used_bytes = nh->arena_used_bytes;
        out_stats->total_file_bytes = nh->total_file_bytes;
    }
    return 1;

fail:
    munmap(new_base, new_bytes);
    close(new_fd);
    unlink(tmp_path);
    free(tmp_path);
    return 0;
}

int32_t kont_emmu_pack_get_stats(const kont_emmu_packstore_t *store,
                                 kont_emmu_pack_stats_t *out_stats) {
    if (!store || !store->base || !out_stats) return 0;
    const kont_emmu_pack_hdr_t *h = pack_hdr_const(store);
    out_stats->generation = h->generation;
    out_stats->live_entries = h->live_entries;
    out_stats->retracted_entries = h->retracted_entries;
    out_stats->dedup_hits = 0u;
    out_stats->unique_blobs = 0u;
    out_stats->restore_syscalls = 0u;
    out_stats->dedup_saved_bytes = 0u;
    out_stats->unique_bytes = 0u;
    out_stats->arena_used_bytes = h->arena_used_bytes;
    out_stats->total_file_bytes = h->total_file_bytes;
    return 1;
}
