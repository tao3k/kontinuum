/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable POSIX C11 Tier-3 Content-Addressed Persistent NVMe/Disk KV Prefix
 * Slab Store (ADR-0017; Quint Spec #25; Lean 4 Theorems 83--86).
 *
 * Design:
 *   - Pure C11 FIPS 180-4 SHA-256 (zero external crypto dependencies).
 *   - Merkle prefix chain keying over (kv_dtype, state_kind, bytes_per_block,
 *     tokens_per_block, opaque domain_key, block_idx, exact block tokens).
 *   - Crash-safe atomic temp-file + optional fsync + POSIX rename().
 *   - Fail-closed full-payload SHA-256 verification directly into HBM slabs
 *     with immediate slab release (zero leak) on any corruption or mismatch.
 *   - Thread-safe bounded LRU disk byte budget with automatic startup scan
 *     and stale `.tmp.*` debris sweep.
 */

#include "kont_internal.h"
#include "kont_sha256.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifndef O_NOFOLLOW
#define O_NOFOLLOW 0
#endif

#define KONT_DISK_HDR_BYTES   64u
#define KONT_DISK_VERSION     1u
#define KONT_DISK_BUCKETS     4096u
#define KONT_DISK_PATH_MAX    1024u

void kont_sha256_hash_bytes(const uint8_t *buf, size_t len, uint8_t out_32[32]) {
    if (!out_32) return;
    kont_sha256_bytes(buf, len, out_32);
}

static inline void put_le32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static inline uint32_t get_le32(const uint8_t *p) {
    return ((uint32_t)p[0]) |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static void key_to_hex64(const uint8_t key[32], char hex[65]) {
    static const char H[17] = "0123456789abcdef";
    for (uint32_t i = 0u; i < 32u; ++i) {
        hex[i * 2u]      = H[(key[i] >> 4) & 0xfu];
        hex[i * 2u + 1u] = H[key[i] & 0xfu];
    }
    hex[64] = '\0';
}

static int hex64_to_key(const char *s, uint8_t key[32]) {
    for (uint32_t i = 0u; i < 32u; ++i) {
        uint8_t v[2];
        for (uint32_t j = 0u; j < 2u; ++j) {
            char c = s[i * 2u + j];
            if (c >= '0' && c <= '9')      v[j] = (uint8_t)(c - '0');
            else if (c >= 'a' && c <= 'f') v[j] = (uint8_t)(10 + (c - 'a'));
            else if (c >= 'A' && c <= 'F') v[j] = (uint8_t)(10 + (c - 'A'));
            else return 0;
        }
        key[i] = (uint8_t)((v[0] << 4) | v[1]);
    }
    return 1;
}

static uint32_t key_bucket(const uint8_t key[32]) {
    uint32_t h = get_le32(key) ^ get_le32(key + 4u);
    return h & (KONT_DISK_BUCKETS - 1u);
}

/* =========================================================================
 * 2. Tier-3 Disk Store Index & Bounded LRU State
 * ========================================================================= */

typedef struct kont_disk_entry {
    uint8_t                 key[32];
    uint8_t                 is_ssm;
    uint64_t                file_bytes;
    int64_t                 mtime_sec;
    struct kont_disk_entry *hash_next;
    struct kont_disk_entry *lru_prev;
    struct kont_disk_entry *lru_next;
} kont_disk_entry_t;

struct kont_disk_store {
    char                   root_dir[KONT_DISK_PATH_MAX - 128u];
    uint64_t               max_bytes;
    uint64_t               used_bytes;
    uint32_t               bytes_per_block;
    uint32_t               tokens_per_block;
    uint32_t               kv_dtype;
    uint32_t               state_kind;
    int32_t                do_fsync;
    uint32_t               entry_count;
    pthread_mutex_t        mu;
    kont_disk_entry_t     *buckets[KONT_DISK_BUCKETS];
    kont_disk_entry_t     *lru_head; /* MRU */
    kont_disk_entry_t     *lru_tail; /* LRU */
    KONT_ATOMIC(uint64_t)  tmp_seq;
    KONT_ATOMIC(uint64_t)  put_blocks;
    KONT_ATOMIC(uint64_t)  hit_blocks;
    KONT_ATOMIC(uint64_t)  miss_lookups;
    KONT_ATOMIC(uint64_t)  dedup_skips;
    KONT_ATOMIC(uint64_t)  evictions;
    KONT_ATOMIC(uint64_t)  corrupt_rejects;
};

static int make_dir_if_needed(const char *path) {
    if (mkdir(path, 0755) == 0) return 1;
    if (errno == EEXIST) {
        struct stat st;
        if (stat(path, &st) == 0 && S_ISDIR(st.st_mode)) return 1;
    }
    return 0;
}

static int make_dirs_recursive(const char *path) {
    char tmp[KONT_DISK_PATH_MAX];
    size_t len = strlen(path);
    if (len == 0u || len >= sizeof(tmp)) return 0;
    memcpy(tmp, path, len + 1u);
    while (len > 1u && tmp[len - 1u] == '/') tmp[--len] = '\0';
    for (char *p = tmp + 1; *p; ++p) {
        if (*p == '/') {
            *p = '\0';
            if (!make_dir_if_needed(tmp)) return 0;
            *p = '/';
        }
    }
    return make_dir_if_needed(tmp);
}

static void build_entry_path(const kont_disk_store_t *ds, const uint8_t key[32],
                             uint8_t is_ssm,
                             char out_dir[KONT_DISK_PATH_MAX],
                             char out_path[KONT_DISK_PATH_MAX]) {
    char hex[65];
    key_to_hex64(key, hex);
    if (out_dir) {
        snprintf(out_dir, KONT_DISK_PATH_MAX, "%s/%c%c", ds->root_dir, hex[0], hex[1]);
    }
    snprintf(out_path, KONT_DISK_PATH_MAX, "%s/%c%c/%s.%s",
             ds->root_dir, hex[0], hex[1], hex, is_ssm ? "kssm" : "kslab");
}

static void lru_unlink(kont_disk_store_t *ds, kont_disk_entry_t *e) {
    if (e->lru_prev) e->lru_prev->lru_next = e->lru_next;
    else ds->lru_head = e->lru_next;
    if (e->lru_next) e->lru_next->lru_prev = e->lru_prev;
    else ds->lru_tail = e->lru_prev;
    e->lru_prev = NULL;
    e->lru_next = NULL;
}

static void lru_push_front(kont_disk_store_t *ds, kont_disk_entry_t *e) {
    e->lru_prev = NULL;
    e->lru_next = ds->lru_head;
    if (ds->lru_head) ds->lru_head->lru_prev = e;
    else ds->lru_tail = e;
    ds->lru_head = e;
}

static kont_disk_entry_t *index_find_locked(kont_disk_store_t *ds, const uint8_t key[32],
                                            uint8_t is_ssm) {
    uint32_t b = key_bucket(key);
    for (kont_disk_entry_t *e = ds->buckets[b]; e; e = e->hash_next) {
        if (e->is_ssm == is_ssm && memcmp(e->key, key, 32u) == 0) return e;
    }
    return NULL;
}

static void index_remove_locked(kont_disk_store_t *ds, kont_disk_entry_t *target) {
    uint32_t b = key_bucket(target->key);
    kont_disk_entry_t **pp = &ds->buckets[b];
    while (*pp) {
        if (*pp == target) {
            *pp = target->hash_next;
            break;
        }
        pp = &(*pp)->hash_next;
    }
    lru_unlink(ds, target);
    if (ds->used_bytes >= target->file_bytes) ds->used_bytes -= target->file_bytes;
    else ds->used_bytes = 0ULL;
    if (ds->entry_count > 0u) ds->entry_count--;
    free(target);
}

static void evict_until_budget_locked(kont_disk_store_t *ds, uint64_t reserve_bytes) {
    while (ds->lru_tail && ds->used_bytes + reserve_bytes > ds->max_bytes) {
        kont_disk_entry_t *victim = ds->lru_tail;
        char path[KONT_DISK_PATH_MAX];
        build_entry_path(ds, victim->key, victim->is_ssm, NULL, path);
        (void)unlink(path);
        index_remove_locked(ds, victim);
        atomic_fetch_add_explicit(&ds->evictions, 1ULL, memory_order_relaxed);
    }
}

static int cmp_scan_entries(const void *a, const void *b) {
    const kont_disk_entry_t *ea = *(const kont_disk_entry_t *const *)a;
    const kont_disk_entry_t *eb = *(const kont_disk_entry_t *const *)b;
    if (ea->mtime_sec < eb->mtime_sec) return -1;
    if (ea->mtime_sec > eb->mtime_sec) return 1;
    return memcmp(ea->key, eb->key, 32u);
}

static void scan_existing_locked(kont_disk_store_t *ds) {
    DIR *root = opendir(ds->root_dir);
    if (!root) return;

    size_t cap = 64u, count = 0u;
    kont_disk_entry_t **found = (kont_disk_entry_t **)malloc(cap * sizeof(*found));

    struct dirent *de;
    while ((de = readdir(root)) != NULL) {
        const char *name = de->d_name;
        if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) continue;
        /* Sweep stale crash-leftover temporary files in root directory. */
        if (strncmp(name, ".tmp.", 5u) == 0) {
            char tpath[KONT_DISK_PATH_MAX];
            snprintf(tpath, sizeof(tpath), "%s/%s", ds->root_dir, name);
            (void)unlink(tpath);
            continue;
        }
        if (strlen(name) != 2u) continue;
        char sdir_path[KONT_DISK_PATH_MAX];
        snprintf(sdir_path, sizeof(sdir_path), "%s/%s", ds->root_dir, name);
        DIR *sdir = opendir(sdir_path);
        if (!sdir) continue;
        struct dirent *fe;
        while ((fe = readdir(sdir)) != NULL) {
            const char *fn = fe->d_name;
            size_t flen = strlen(fn);
            uint8_t is_ssm = 0u;
            if (flen == 70u && strcmp(fn + 64u, ".kslab") == 0) is_ssm = 0u;
            else if (flen == 69u && strcmp(fn + 64u, ".kssm") == 0) is_ssm = 1u;
            else continue;
            uint8_t key[32];
            if (!hex64_to_key(fn, key)) continue;
            char fpath[KONT_DISK_PATH_MAX];
            snprintf(fpath, sizeof(fpath), "%s/%s", sdir_path, fn);
            struct stat st;
            if (lstat(fpath, &st) != 0 || !S_ISREG(st.st_mode)) continue;
            if (!found) continue;
            if (count == cap) {
                size_t ncap = cap * 2u;
                kont_disk_entry_t **nf = (kont_disk_entry_t **)realloc(found, ncap * sizeof(*nf));
                if (!nf) continue;
                found = nf;
                cap = ncap;
            }
            kont_disk_entry_t *e = (kont_disk_entry_t *)calloc(1u, sizeof(*e));
            if (!e) continue;
            memcpy(e->key, key, 32u);
            e->is_ssm = is_ssm;
            e->file_bytes = (uint64_t)st.st_size;
            e->mtime_sec = (int64_t)st.st_mtime;
            found[count++] = e;
        }
        closedir(sdir);
    }
    closedir(root);

    if (found) {
        if (count > 1u) qsort(found, count, sizeof(*found), cmp_scan_entries);
        /* Insert oldest first at front so newest ends up at lru_head (MRU) and oldest at lru_tail (LRU). */
        for (size_t i = 0u; i < count; ++i) {
            kont_disk_entry_t *e = found[i];
            if (index_find_locked(ds, e->key, e->is_ssm)) {
                free(e);
                continue;
            }
            uint32_t b = key_bucket(e->key);
            e->hash_next = ds->buckets[b];
            ds->buckets[b] = e;
            lru_push_front(ds, e);
            ds->used_bytes += e->file_bytes;
            ds->entry_count++;
        }
        free(found);
        evict_until_budget_locked(ds, 0ULL);
    }
}

/* =========================================================================
 * 3. Merkle Prefix Chain Hashing & Atomic POSIX I/O Helpers
 * ========================================================================= */

static void compute_domain_root(const kont_disk_store_t *ds, const char *domain_key,
                                uint8_t h0[32]) {
    static const char TAG[] = "KONT_KV_DISK_V1";
    kont_sha256_ctx_t ctx;
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, (const uint8_t *)TAG, 15u);
    kont_sha256_update_le32(&ctx, ds->kv_dtype);
    kont_sha256_update_le32(&ctx, ds->state_kind);
    kont_sha256_update_le32(&ctx, ds->bytes_per_block);
    kont_sha256_update_le32(&ctx, ds->tokens_per_block);
    if (domain_key && domain_key[0] != '\0') {
        kont_sha256_update(&ctx, (const uint8_t *)domain_key, strlen(domain_key));
    }
    kont_sha256_final(&ctx, h0);
}

static void advance_merkle_block_key(const uint8_t prev_h[32], uint32_t blk_idx,
                                     const uint32_t *blk_tokens, uint32_t tpb,
                                     uint8_t next_h[32]) {
    kont_sha256_ctx_t ctx;
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, prev_h, 32u);
    kont_sha256_update_le32(&ctx, blk_idx);
    for (uint32_t i = 0u; i < tpb; ++i) {
        kont_sha256_update_le32(&ctx, blk_tokens[i]);
    }
    kont_sha256_final(&ctx, next_h);
}

static void compute_ssm_slot_key(const uint8_t kv_key[32], uint32_t ssm_slot_bytes,
                                 uint8_t out_key[32]) {
    static const char TAG[] = "KONT_SSM_SLOT_V1";
    kont_sha256_ctx_t ctx;
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, (const uint8_t *)TAG, 16u);
    kont_sha256_update(&ctx, kv_key, 32u);
    kont_sha256_update_le32(&ctx, ssm_slot_bytes);
    kont_sha256_final(&ctx, out_key);
}

static int write_all_fd(int fd, const uint8_t *buf, size_t len) {
    size_t off = 0u;
    while (off < len) {
        ssize_t n = write(fd, buf + off, len - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        off += (size_t)n;
    }
    return 1;
}

static int read_all_fd(int fd, uint8_t *buf, size_t len) {
    size_t off = 0u;
    while (off < len) {
        ssize_t n = read(fd, buf + off, len - off);
        if (n < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        if (n == 0) return 0;
        off += (size_t)n;
    }
    return 1;
}

/* =========================================================================
 * 4. Public C11 ABI Implementation
 * ========================================================================= */

kont_disk_store_t *kont_disk_store_create(const char *root_dir,
                                          uint64_t max_bytes,
                                          uint32_t bytes_per_block,
                                          uint32_t tokens_per_block,
                                          uint32_t kv_dtype,
                                          uint32_t state_kind,
                                          int32_t do_fsync) {
    if (!root_dir || root_dir[0] == '\0') return NULL;
    if (strlen(root_dir) >= sizeof(((kont_disk_store_t *)0)->root_dir)) return NULL;
    if (bytes_per_block == 0u || tokens_per_block == 0u || max_bytes < (uint64_t)bytes_per_block + KONT_DISK_HDR_BYTES) {
        return NULL;
    }
    if (!make_dirs_recursive(root_dir)) return NULL;

    kont_disk_store_t *ds = (kont_disk_store_t *)calloc(1u, sizeof(*ds));
    if (!ds) return NULL;
    snprintf(ds->root_dir, sizeof(ds->root_dir), "%s", root_dir);
    ds->max_bytes        = max_bytes;
    ds->bytes_per_block  = bytes_per_block;
    ds->tokens_per_block = tokens_per_block;
    ds->kv_dtype         = kv_dtype;
    ds->state_kind       = state_kind;
    ds->do_fsync         = do_fsync ? 1 : 0;
    pthread_mutex_init(&ds->mu, NULL);
    atomic_init(&ds->tmp_seq, 0ULL);
    atomic_init(&ds->put_blocks, 0ULL);
    atomic_init(&ds->hit_blocks, 0ULL);
    atomic_init(&ds->miss_lookups, 0ULL);
    atomic_init(&ds->dedup_skips, 0ULL);
    atomic_init(&ds->evictions, 0ULL);
    atomic_init(&ds->corrupt_rejects, 0ULL);

    pthread_mutex_lock(&ds->mu);
    scan_existing_locked(ds);
    pthread_mutex_unlock(&ds->mu);
    return ds;
}

void kont_disk_store_destroy(kont_disk_store_t *ds) {
    if (!ds) return;
    pthread_mutex_lock(&ds->mu);
    kont_disk_entry_t *e = ds->lru_head;
    while (e) {
        kont_disk_entry_t *nxt = e->lru_next;
        free(e);
        e = nxt;
    }
    ds->lru_head = NULL;
    ds->lru_tail = NULL;
    memset(ds->buckets, 0, sizeof(ds->buckets));
    ds->entry_count = 0u;
    ds->used_bytes = 0ULL;
    pthread_mutex_unlock(&ds->mu);
    pthread_mutex_destroy(&ds->mu);
    free(ds);
}

/* Single-blob lock-minimized persist (`.kslab` KV block or `.kssm` decoupled SSM slot).
 * Returns 1 if written, 0 on dedup skip or over-budget, -1 on I/O error. */
static int32_t disk_put_blob_keyed(kont_disk_store_t *ds, const uint8_t *blob_ptr,
                                   uint32_t blob_bytes, const uint8_t key[32],
                                   uint8_t is_ssm, const char magic8[8],
                                   uint32_t meta_word) {
    uint64_t file_bytes = (uint64_t)KONT_DISK_HDR_BYTES + (uint64_t)blob_bytes;
    if (blob_bytes == 0u || file_bytes > ds->max_bytes) return 0;

    pthread_mutex_lock(&ds->mu);
    kont_disk_entry_t *existing = index_find_locked(ds, key, is_ssm);
    if (existing) {
        lru_unlink(ds, existing);
        lru_push_front(ds, existing);
        pthread_mutex_unlock(&ds->mu);
        atomic_fetch_add_explicit(&ds->dedup_skips, 1ULL, memory_order_relaxed);
        return 0;
    }
    pthread_mutex_unlock(&ds->mu);

    uint8_t hdr[KONT_DISK_HDR_BYTES];
    memcpy(hdr, magic8, 8u);
    put_le32(hdr + 8u,  KONT_DISK_VERSION);
    put_le32(hdr + 12u, ds->kv_dtype);
    put_le32(hdr + 16u, ds->state_kind);
    put_le32(hdr + 20u, blob_bytes);
    put_le32(hdr + 24u, ds->tokens_per_block);
    put_le32(hdr + 28u, meta_word);
    kont_sha256_bytes(blob_ptr, (size_t)blob_bytes, hdr + 32u);

    char shard_dir[KONT_DISK_PATH_MAX];
    char final_path[KONT_DISK_PATH_MAX];
    char tmp_path[KONT_DISK_PATH_MAX];
    build_entry_path(ds, key, is_ssm, shard_dir, final_path);
    if (!make_dir_if_needed(shard_dir)) return -1;

    uint64_t tseq = atomic_fetch_add_explicit(&ds->tmp_seq, 1ULL, memory_order_relaxed);
    snprintf(tmp_path, sizeof(tmp_path), "%s/.tmp.%ld.%llu",
             ds->root_dir, (long)getpid(), (unsigned long long)tseq);

    int fd = open(tmp_path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0644);
    if (fd < 0) return -1;
    int ok = write_all_fd(fd, hdr, KONT_DISK_HDR_BYTES) &&
             write_all_fd(fd, blob_ptr, (size_t)blob_bytes);
    if (ok && ds->do_fsync) {
        if (fsync(fd) != 0) ok = 0;
    }
    if (close(fd) != 0) ok = 0;
    if (!ok) {
        (void)unlink(tmp_path);
        return -1;
    }
    if (rename(tmp_path, final_path) != 0) {
        (void)unlink(tmp_path);
        return -1;
    }

    pthread_mutex_lock(&ds->mu);
    kont_disk_entry_t *race = index_find_locked(ds, key, is_ssm);
    if (race) {
        lru_unlink(ds, race);
        lru_push_front(ds, race);
        pthread_mutex_unlock(&ds->mu);
        atomic_fetch_add_explicit(&ds->dedup_skips, 1ULL, memory_order_relaxed);
        return 0;
    }
    evict_until_budget_locked(ds, file_bytes);
    kont_disk_entry_t *ne = (kont_disk_entry_t *)calloc(1u, sizeof(*ne));
    if (ne) {
        memcpy(ne->key, key, 32u);
        ne->is_ssm = is_ssm;
        ne->file_bytes = file_bytes;
        uint32_t hbk = key_bucket(key);
        ne->hash_next = ds->buckets[hbk];
        ds->buckets[hbk] = ne;
        lru_push_front(ds, ne);
        ds->used_bytes += file_bytes;
        ds->entry_count++;
    } else {
        (void)unlink(final_path);
    }
    pthread_mutex_unlock(&ds->mu);
    atomic_fetch_add_explicit(&ds->put_blocks, 1ULL, memory_order_relaxed);
    return 1;
}

static int32_t disk_put_one_block_keyed(kont_disk_store_t *ds, const uint8_t *slab_ptr,
                                        const uint8_t key[32]) {
    return disk_put_blob_keyed(ds, slab_ptr, ds->bytes_per_block, key, 0u, "KONTSLB1", 0u);
}

/* Single-blob lock-minimized verified load: returns arena `bid >= 0` on hit,
 * `-1` on miss/OOM, `-2` on symlink/header/SHA-256 rejection (zero slab leak). */
static int32_t disk_load_blob_keyed(kont_disk_store_t *ds, kont_arena_t *target_arena,
                                    uint32_t blob_bytes, const uint8_t key[32],
                                    uint8_t is_ssm, const char magic8[8],
                                    uint32_t meta_word, int count_miss) {
    if (!target_arena || blob_bytes == 0u || target_arena->bytes_per_block != blob_bytes) return -1;
    uint64_t expected_fsize = (uint64_t)KONT_DISK_HDR_BYTES + (uint64_t)blob_bytes;

    pthread_mutex_lock(&ds->mu);
    kont_disk_entry_t *ent = index_find_locked(ds, key, is_ssm);
    int in_index = (ent != NULL);
    pthread_mutex_unlock(&ds->mu);

    char fpath[KONT_DISK_PATH_MAX];
    build_entry_path(ds, key, is_ssm, NULL, fpath);
    int fd = open(fpath, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) {
        int open_err = errno;
        if (in_index) {
            pthread_mutex_lock(&ds->mu);
            kont_disk_entry_t *stale = index_find_locked(ds, key, is_ssm);
            if (stale) index_remove_locked(ds, stale);
            pthread_mutex_unlock(&ds->mu);
        }
        if (open_err == ELOOP) {
            atomic_fetch_add_explicit(&ds->corrupt_rejects, 1ULL, memory_order_relaxed);
            return -2;
        }
        if (count_miss) atomic_fetch_add_explicit(&ds->miss_lookups, 1ULL, memory_order_relaxed);
        return -1;
    }

    struct stat st;
    uint8_t hdr[KONT_DISK_HDR_BYTES];
    int hdr_ok = (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) &&
                  (uint64_t)st.st_size == expected_fsize &&
                  read_all_fd(fd, hdr, KONT_DISK_HDR_BYTES) &&
                  memcmp(hdr, magic8, 8u) == 0 &&
                  get_le32(hdr + 8u)  == KONT_DISK_VERSION &&
                  get_le32(hdr + 12u) == ds->kv_dtype &&
                  get_le32(hdr + 16u) == ds->state_kind &&
                  get_le32(hdr + 20u) == blob_bytes &&
                  get_le32(hdr + 24u) == ds->tokens_per_block &&
                  get_le32(hdr + 28u) == meta_word);

    if (!hdr_ok) {
        close(fd);
        pthread_mutex_lock(&ds->mu);
        kont_disk_entry_t *bad = index_find_locked(ds, key, is_ssm);
        if (bad) index_remove_locked(ds, bad);
        pthread_mutex_unlock(&ds->mu);
        atomic_fetch_add_explicit(&ds->corrupt_rejects, 1ULL, memory_order_relaxed);
        return -2;
    }

    int32_t bid = kont_slab_alloc(target_arena);
    if (bid < 0) {
        close(fd);
        return -1;
    }
    uint8_t *dst = target_arena->slab_mem + (size_t)bid * (size_t)blob_bytes;
    int body_ok = read_all_fd(fd, dst, (size_t)blob_bytes);
    close(fd);

    uint8_t digest[32];
    if (body_ok) {
        kont_sha256_bytes(dst, (size_t)blob_bytes, digest);
        body_ok = kont_consttime_eq32(digest, hdr + 32u);
    }

    if (!body_ok) {
        /* Fail-closed: immediately release slab so corrupt reads never leak. */
        (void)kont_slab_release(target_arena, bid);
        pthread_mutex_lock(&ds->mu);
        kont_disk_entry_t *bad = index_find_locked(ds, key, is_ssm);
        if (bad) index_remove_locked(ds, bad);
        pthread_mutex_unlock(&ds->mu);
        atomic_fetch_add_explicit(&ds->corrupt_rejects, 1ULL, memory_order_relaxed);
        return -2;
    }

    pthread_mutex_lock(&ds->mu);
    kont_disk_entry_t *hit = index_find_locked(ds, key, is_ssm);
    if (hit) {
        lru_unlink(ds, hit);
        lru_push_front(ds, hit);
    } else if (expected_fsize <= ds->max_bytes) {
        /* Admit peer-written verified blob into local LRU index without unlinking it. */
        evict_until_budget_locked(ds, expected_fsize);
        kont_disk_entry_t *ne = (kont_disk_entry_t *)calloc(1u, sizeof(*ne));
        if (ne) {
            memcpy(ne->key, key, 32u);
            ne->is_ssm = is_ssm;
            ne->file_bytes = expected_fsize;
            uint32_t hbk = key_bucket(key);
            ne->hash_next = ds->buckets[hbk];
            ds->buckets[hbk] = ne;
            lru_push_front(ds, ne);
            ds->used_bytes += expected_fsize;
            ds->entry_count++;
        }
    }
    pthread_mutex_unlock(&ds->mu);
    atomic_fetch_add_explicit(&ds->hit_blocks, 1ULL, memory_order_relaxed);
    return bid;
}

static int32_t disk_load_one_block_keyed(kont_disk_store_t *ds, kont_arena_t *arena,
                                         const uint8_t key[32], int count_miss) {
    return disk_load_blob_keyed(ds, arena, ds->bytes_per_block, key, 0u, "KONTSLB1", 0u, count_miss);
}

int32_t kont_disk_store_derive_chain_keys(const kont_disk_store_t *ds,
                                          const uint32_t *tokens,
                                          uint32_t n_tokens,
                                          const char *domain_key,
                                          uint8_t *out_keys_32,
                                          uint32_t max_blocks) {
    if (!ds || !tokens || !out_keys_32 || max_blocks == 0u) return 0;
    uint32_t n_full = n_tokens / ds->tokens_per_block;
    if (n_full > max_blocks) n_full = max_blocks;
    if (n_full == 0u) return 0;
    uint8_t chain_h[32];
    compute_domain_root(ds, domain_key, chain_h);
    for (uint32_t b = 0u; b < n_full; ++b) {
        uint8_t next_h[32];
        advance_merkle_block_key(chain_h, b, tokens + (size_t)b * ds->tokens_per_block,
                                 ds->tokens_per_block, next_h);
        memcpy(chain_h, next_h, 32u);
        memcpy(out_keys_32 + (size_t)b * 32u, chain_h, 32u);
    }
    return (int32_t)n_full;
}

int32_t kont_disk_store_put_block_keyed(kont_disk_store_t *ds,
                                        const kont_seq_t *seq,
                                        uint32_t blk_idx,
                                        const uint8_t key[32]) {
    if (!ds || !seq || !seq->arena || !key) return -1;
    kont_arena_t *arena = seq->arena;
    if (arena->bytes_per_block != ds->bytes_per_block || blk_idx >= seq->num_blocks) return -1;
    int32_t bid = seq->block_ids[blk_idx];
    if (bid < 0 || (uint32_t)bid >= arena->max_blocks) return -1;
    const uint8_t *slab_ptr = arena->slab_mem + (size_t)bid * (size_t)ds->bytes_per_block;
    return disk_put_one_block_keyed(ds, slab_ptr, key);
}

int32_t kont_disk_store_load_block_keyed(kont_disk_store_t *ds,
                                         kont_arena_t *arena,
                                         const uint8_t key[32]) {
    if (!ds || !arena || !key) return -1;
    if (arena->bytes_per_block != ds->bytes_per_block) return -1;
    return disk_load_one_block_keyed(ds, arena, key, 0);
}

kont_seq_t *kont_seq_assemble_from_blocks(kont_arena_t *arena,
                                          uint32_t max_blocks,
                                          const int32_t *bids,
                                          uint32_t n_blocks) {
    if (!arena || !bids || max_blocks == 0u || n_blocks == 0u) return NULL;
    uint32_t prefix_len = 0u;
    while (prefix_len < n_blocks && prefix_len < max_blocks && bids[prefix_len] >= 0) {
        prefix_len++;
    }
    /* Release all speculative trailing blocks past the first miss/corrupt gap (zero leak). */
    for (uint32_t j = prefix_len; j < n_blocks; ++j) {
        if (bids[j] >= 0) (void)kont_slab_release(arena, bids[j]);
    }
    if (prefix_len == 0u) return NULL;
    kont_seq_t *seq = kont_seq_create(arena, max_blocks);
    if (!seq) {
        for (uint32_t i = 0u; i < prefix_len; ++i) (void)kont_slab_release(arena, bids[i]);
        return NULL;
    }
    for (uint32_t i = 0u; i < prefix_len; ++i) {
        seq->block_ids[seq->num_blocks++] = bids[i];
    }
    return seq;
}

int32_t kont_disk_store_put_seq_prefix(kont_disk_store_t *ds,
                                       const kont_seq_t *seq,
                                       const uint32_t *tokens,
                                       uint32_t n_tokens,
                                       const char *domain_key) {
    if (!ds || !seq || !seq->arena || !tokens) return -1;
    kont_arena_t *arena = seq->arena;
    if (arena->bytes_per_block != ds->bytes_per_block) return -1;

    uint32_t n_full = n_tokens / ds->tokens_per_block;
    if (n_full > seq->num_blocks) n_full = seq->num_blocks;
    if (n_full == 0u) return 0;

    uint64_t file_bytes = (uint64_t)KONT_DISK_HDR_BYTES + (uint64_t)ds->bytes_per_block;
    if (file_bytes > ds->max_bytes) return 0;

    uint8_t chain_h[32];
    compute_domain_root(ds, domain_key, chain_h);

    int32_t newly_written = 0;
    for (uint32_t b = 0u; b < n_full; ++b) {
        uint8_t next_h[32];
        advance_merkle_block_key(chain_h, b, tokens + (size_t)b * ds->tokens_per_block,
                                 ds->tokens_per_block, next_h);
        memcpy(chain_h, next_h, 32u);

        int32_t bid = seq->block_ids[b];
        if (bid < 0 || (uint32_t)bid >= arena->max_blocks) break;

        const uint8_t *slab_ptr = arena->slab_mem + (size_t)bid * (size_t)ds->bytes_per_block;
        int32_t rc = disk_put_one_block_keyed(ds, slab_ptr, chain_h);
        if (rc < 0) return -1;
        if (rc > 0) newly_written++;
    }
    /* Decoupled SSM snapshot cartridge (`.kssm`): strictly require exact block
     * alignment AND `seq->num_blocks == n_full` so an over-advanced recurrent
     * state can never be bound to an earlier KV block boundary. */
    if (arena->ssm_pool &&
        (n_tokens % ds->tokens_per_block) == 0u &&
        seq->num_blocks == n_full &&
        seq->ssm_slot_id >= 0 &&
        (uint32_t)seq->ssm_slot_id < arena->ssm_pool->max_blocks) {
        uint32_t ssm_bytes = arena->ssm_pool->bytes_per_block;
        const uint8_t *ssm_ptr = arena->ssm_pool->slab_mem +
                                 (size_t)seq->ssm_slot_id * (size_t)ssm_bytes;
        uint8_t ssm_key[32];
        compute_ssm_slot_key(chain_h, ssm_bytes, ssm_key);
        int32_t src = disk_put_blob_keyed(ds, ssm_ptr, ssm_bytes, ssm_key, 1u, "KONTSSM1", n_full);
        if (src < 0) return -1;
        if (src > 0) newly_written++;
    }
    return newly_written;
}

kont_seq_t *kont_disk_store_load_prefix(kont_disk_store_t *ds,
                                        kont_arena_t *arena,
                                        uint32_t max_blocks,
                                        const uint32_t *tokens,
                                        uint32_t n_tokens,
                                        const char *domain_key,
                                        uint32_t *out_loaded_blocks) {
    if (out_loaded_blocks) *out_loaded_blocks = 0u;
    if (!ds || !arena || !tokens || max_blocks == 0u) return NULL;
    if (arena->bytes_per_block != ds->bytes_per_block) return NULL;

    uint32_t n_full = n_tokens / ds->tokens_per_block;
    if (n_full == 0u) return NULL;
    if (n_full > max_blocks) n_full = max_blocks;

    uint8_t *chain_keys = NULL;
    if (arena->ssm_pool) {
        chain_keys = (uint8_t *)malloc((size_t)n_full * 32u);
        if (!chain_keys) return NULL;
    }

    uint8_t chain_h[32];
    compute_domain_root(ds, domain_key, chain_h);

    kont_seq_t *seq = NULL;
    for (uint32_t b = 0u; b < n_full; ++b) {
        uint8_t next_h[32];
        advance_merkle_block_key(chain_h, b, tokens + (size_t)b * ds->tokens_per_block,
                                 ds->tokens_per_block, next_h);
        memcpy(chain_h, next_h, 32u);
        if (chain_keys) memcpy(chain_keys + (size_t)b * 32u, chain_h, 32u);

        int32_t bid = disk_load_one_block_keyed(ds, arena, chain_h, (b == 0u) ? 1 : 0);
        if (bid < 0) break;

        if (!seq) {
            seq = kont_seq_create(arena, max_blocks);
            if (!seq) {
                (void)kont_slab_release(arena, bid);
                break;
            }
        }
        seq->block_ids[seq->num_blocks++] = bid;
    }

    if (!seq || seq->num_blocks == 0u) {
        if (seq) (void)kont_seq_release_all(seq);
        free(chain_keys);
        return NULL;
    }

    /* Decoupled SSM pool: require a verified `.kssm` snapshot matching the exact
     * terminal KV block; walk backward to the deepest verified boundary and release
     * any trailing KV slabs fail-closed with zero leak. */
    if (arena->ssm_pool) {
        uint32_t ssm_bytes = arena->ssm_pool->bytes_per_block;
        uint32_t matched_blks = 0u;
        int32_t matched_sid = -1;
        for (uint32_t j = seq->num_blocks; j > 0u; --j) {
            uint8_t ssm_key[32];
            compute_ssm_slot_key(chain_keys + (size_t)(j - 1u) * 32u, ssm_bytes, ssm_key);
            int32_t sid = disk_load_blob_keyed(ds, arena->ssm_pool, ssm_bytes,
                                               ssm_key, 1u, "KONTSSM1", j, 0);
            if (sid >= 0) {
                matched_blks = j;
                matched_sid = sid;
                break;
            }
        }
        free(chain_keys);
        if (matched_sid < 0 || matched_blks == 0u) {
            (void)kont_seq_release_all(seq);
            return NULL;
        }
        for (uint32_t t = matched_blks; t < seq->num_blocks; ++t) {
            if (seq->block_ids[t] >= 0) (void)kont_slab_release(arena, seq->block_ids[t]);
            seq->block_ids[t] = -1;
        }
        seq->num_blocks = matched_blks;
        seq->ssm_slot_id = matched_sid;
    }

    if (out_loaded_blocks) *out_loaded_blocks = seq->num_blocks;
    return seq;
}

uint64_t kont_disk_store_used_bytes(const kont_disk_store_t *ds) {
    if (!ds) return 0ULL;
    pthread_mutex_lock((pthread_mutex_t *)&ds->mu);
    uint64_t v = ds->used_bytes;
    pthread_mutex_unlock((pthread_mutex_t *)&ds->mu);
    return v;
}

uint64_t kont_disk_store_max_bytes(const kont_disk_store_t *ds) {
    return ds ? ds->max_bytes : 0ULL;
}

uint32_t kont_disk_store_entry_count(const kont_disk_store_t *ds) {
    if (!ds) return 0u;
    pthread_mutex_lock((pthread_mutex_t *)&ds->mu);
    uint32_t v = ds->entry_count;
    pthread_mutex_unlock((pthread_mutex_t *)&ds->mu);
    return v;
}

uint64_t kont_disk_store_put_blocks(const kont_disk_store_t *ds) {
    return ds ? atomic_load_explicit(&ds->put_blocks, memory_order_relaxed) : 0ULL;
}

uint64_t kont_disk_store_hit_blocks(const kont_disk_store_t *ds) {
    return ds ? atomic_load_explicit(&ds->hit_blocks, memory_order_relaxed) : 0ULL;
}

uint64_t kont_disk_store_miss_lookups(const kont_disk_store_t *ds) {
    return ds ? atomic_load_explicit(&ds->miss_lookups, memory_order_relaxed) : 0ULL;
}

uint64_t kont_disk_store_dedup_skips(const kont_disk_store_t *ds) {
    return ds ? atomic_load_explicit(&ds->dedup_skips, memory_order_relaxed) : 0ULL;
}

uint64_t kont_disk_store_evictions(const kont_disk_store_t *ds) {
    return ds ? atomic_load_explicit(&ds->evictions, memory_order_relaxed) : 0ULL;
}

uint64_t kont_disk_store_corrupt_rejects(const kont_disk_store_t *ds) {
    return ds ? atomic_load_explicit(&ds->corrupt_rejects, memory_order_relaxed) : 0ULL;
}
