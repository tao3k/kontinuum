/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal Tier-3 Disk KV-Cartridge Index, LRU, Merkle & POSIX File-IO Helpers
 * (included by `arena_disk.c`).
 */

#ifndef KONT_ARENA_DISK_INDEX_H
#define KONT_ARENA_DISK_INDEX_H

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


#endif /* KONT_ARENA_DISK_INDEX_H */
