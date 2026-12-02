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

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define KONT_DISK_HDR_BYTES   64u
#define KONT_DISK_VERSION     1u
#define KONT_DISK_BUCKETS     4096u
#define KONT_DISK_PATH_MAX    1024u

/* =========================================================================
 * 1. Pure C11 FIPS 180-4 SHA-256 (Zero External Library Dependency)
 * ========================================================================= */

typedef struct {
    uint32_t state[8];
    uint64_t bitlen;
    uint8_t  data[64];
    size_t   datalen;
} kont_sha256_ctx_t;

static const uint32_t KONT_SHA256_K[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
    0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
    0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
    0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
    0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
    0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
    0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
    0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
    0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u
};

static inline uint32_t sha_rotr(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static void kont_sha256_transform(kont_sha256_ctx_t *ctx, const uint8_t data[64]) {
    uint32_t m[64];
    for (uint32_t i = 0u, j = 0u; i < 16u; ++i, j += 4u) {
        m[i] = ((uint32_t)data[j] << 24) |
               ((uint32_t)data[j + 1u] << 16) |
               ((uint32_t)data[j + 2u] << 8) |
               ((uint32_t)data[j + 3u]);
    }
    for (uint32_t i = 16u; i < 64u; ++i) {
        uint32_t s0 = sha_rotr(m[i - 15u], 7u) ^ sha_rotr(m[i - 15u], 18u) ^ (m[i - 15u] >> 3);
        uint32_t s1 = sha_rotr(m[i - 2u], 17u) ^ sha_rotr(m[i - 2u], 19u) ^ (m[i - 2u] >> 10);
        m[i] = m[i - 16u] + s0 + m[i - 7u] + s1;
    }
    uint32_t a = ctx->state[0], b = ctx->state[1], c = ctx->state[2], d = ctx->state[3];
    uint32_t e = ctx->state[4], f = ctx->state[5], g = ctx->state[6], h = ctx->state[7];
    for (uint32_t i = 0u; i < 64u; ++i) {
        uint32_t S1 = sha_rotr(e, 6u) ^ sha_rotr(e, 11u) ^ sha_rotr(e, 25u);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t t1 = h + S1 + ch + KONT_SHA256_K[i] + m[i];
        uint32_t S0 = sha_rotr(a, 2u) ^ sha_rotr(a, 13u) ^ sha_rotr(a, 22u);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t t2 = S0 + maj;
        h = g; g = f; f = e; e = d + t1;
        d = c; c = b; b = a; a = t1 + t2;
    }
    ctx->state[0] += a; ctx->state[1] += b; ctx->state[2] += c; ctx->state[3] += d;
    ctx->state[4] += e; ctx->state[5] += f; ctx->state[6] += g; ctx->state[7] += h;
}

static void kont_sha256_init(kont_sha256_ctx_t *ctx) {
    ctx->datalen = 0u;
    ctx->bitlen = 0u;
    ctx->state[0] = 0x6a09e667u; ctx->state[1] = 0xbb67ae85u;
    ctx->state[2] = 0x3c6ef372u; ctx->state[3] = 0xa54ff53au;
    ctx->state[4] = 0x510e527fu; ctx->state[5] = 0x9b05688cu;
    ctx->state[6] = 0x1f83d9abu; ctx->state[7] = 0x5be0cd19u;
}

static void kont_sha256_update(kont_sha256_ctx_t *ctx, const uint8_t *data, size_t len) {
    for (size_t i = 0u; i < len; ++i) {
        ctx->data[ctx->datalen++] = data[i];
        if (ctx->datalen == 64u) {
            kont_sha256_transform(ctx, ctx->data);
            ctx->bitlen += 512ULL;
            ctx->datalen = 0u;
        }
    }
}

static void kont_sha256_update_le32(kont_sha256_ctx_t *ctx, uint32_t v) {
    uint8_t b[4];
    b[0] = (uint8_t)(v & 0xffu);
    b[1] = (uint8_t)((v >> 8) & 0xffu);
    b[2] = (uint8_t)((v >> 16) & 0xffu);
    b[3] = (uint8_t)((v >> 24) & 0xffu);
    kont_sha256_update(ctx, b, 4u);
}

static void kont_sha256_final(kont_sha256_ctx_t *ctx, uint8_t hash[32]) {
    size_t i = ctx->datalen;
    if (ctx->datalen < 56u) {
        ctx->data[i++] = 0x80u;
        while (i < 56u) ctx->data[i++] = 0x00u;
    } else {
        ctx->data[i++] = 0x80u;
        while (i < 64u) ctx->data[i++] = 0x00u;
        kont_sha256_transform(ctx, ctx->data);
        memset(ctx->data, 0, 56u);
    }
    ctx->bitlen += (uint64_t)ctx->datalen * 8ULL;
    for (int k = 7; k >= 0; --k) {
        ctx->data[56 + (7 - k)] = (uint8_t)((ctx->bitlen >> (k * 8)) & 0xffu);
    }
    kont_sha256_transform(ctx, ctx->data);
    for (uint32_t w = 0u; w < 8u; ++w) {
        hash[w * 4u + 0u] = (uint8_t)((ctx->state[w] >> 24) & 0xffu);
        hash[w * 4u + 1u] = (uint8_t)((ctx->state[w] >> 16) & 0xffu);
        hash[w * 4u + 2u] = (uint8_t)((ctx->state[w] >> 8) & 0xffu);
        hash[w * 4u + 3u] = (uint8_t)(ctx->state[w] & 0xffu);
    }
}

static void kont_sha256_bytes(const uint8_t *buf, size_t len, uint8_t out[32]) {
    kont_sha256_ctx_t ctx;
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, buf, len);
    kont_sha256_final(&ctx, out);
}

static int kont_consttime_eq32(const uint8_t a[32], const uint8_t b[32]) {
    uint8_t diff = 0u;
    for (uint32_t i = 0u; i < 32u; ++i) diff |= (uint8_t)(a[i] ^ b[i]);
    return diff == 0u;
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

static void build_slab_path(const kont_disk_store_t *ds, const uint8_t key[32],
                            char out_dir[KONT_DISK_PATH_MAX],
                            char out_path[KONT_DISK_PATH_MAX]) {
    char hex[65];
    key_to_hex64(key, hex);
    if (out_dir) {
        snprintf(out_dir, KONT_DISK_PATH_MAX, "%s/%c%c", ds->root_dir, hex[0], hex[1]);
    }
    snprintf(out_path, KONT_DISK_PATH_MAX, "%s/%c%c/%s.kslab",
             ds->root_dir, hex[0], hex[1], hex);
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

static kont_disk_entry_t *index_find_locked(kont_disk_store_t *ds, const uint8_t key[32]) {
    uint32_t b = key_bucket(key);
    for (kont_disk_entry_t *e = ds->buckets[b]; e; e = e->hash_next) {
        if (memcmp(e->key, key, 32u) == 0) return e;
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
        build_slab_path(ds, victim->key, NULL, path);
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
            if (flen != 70u || strcmp(fn + 64u, ".kslab") != 0) continue;
            uint8_t key[32];
            if (!hex64_to_key(fn, key)) continue;
            char fpath[KONT_DISK_PATH_MAX];
            snprintf(fpath, sizeof(fpath), "%s/%s", sdir_path, fn);
            struct stat st;
            if (stat(fpath, &st) != 0 || !S_ISREG(st.st_mode)) continue;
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
            if (index_find_locked(ds, e->key)) {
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

        pthread_mutex_lock(&ds->mu);
        kont_disk_entry_t *existing = index_find_locked(ds, chain_h);
        if (existing) {
            lru_unlink(ds, existing);
            lru_push_front(ds, existing);
            pthread_mutex_unlock(&ds->mu);
            atomic_fetch_add_explicit(&ds->dedup_skips, 1ULL, memory_order_relaxed);
            continue;
        }
        pthread_mutex_unlock(&ds->mu);

        const uint8_t *slab_ptr = arena->slab_mem + (size_t)bid * (size_t)ds->bytes_per_block;
        uint8_t hdr[KONT_DISK_HDR_BYTES];
        memcpy(hdr, "KONTSLB1", 8u);
        put_le32(hdr + 8u,  KONT_DISK_VERSION);
        put_le32(hdr + 12u, ds->kv_dtype);
        put_le32(hdr + 16u, ds->state_kind);
        put_le32(hdr + 20u, ds->bytes_per_block);
        put_le32(hdr + 24u, ds->tokens_per_block);
        put_le32(hdr + 28u, 0u);
        kont_sha256_bytes(slab_ptr, (size_t)ds->bytes_per_block, hdr + 32u);

        char shard_dir[KONT_DISK_PATH_MAX];
        char final_path[KONT_DISK_PATH_MAX];
        char tmp_path[KONT_DISK_PATH_MAX];
        build_slab_path(ds, chain_h, shard_dir, final_path);
        if (!make_dir_if_needed(shard_dir)) return -1;

        uint64_t tseq = atomic_fetch_add_explicit(&ds->tmp_seq, 1ULL, memory_order_relaxed);
        snprintf(tmp_path, sizeof(tmp_path), "%s/.tmp.%ld.%llu",
                 ds->root_dir, (long)getpid(), (unsigned long long)tseq);

        int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (fd < 0) return -1;
        int ok = write_all_fd(fd, hdr, KONT_DISK_HDR_BYTES) &&
                 write_all_fd(fd, slab_ptr, (size_t)ds->bytes_per_block);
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
        kont_disk_entry_t *race = index_find_locked(ds, chain_h);
        if (race) {
            lru_unlink(ds, race);
            lru_push_front(ds, race);
            pthread_mutex_unlock(&ds->mu);
            atomic_fetch_add_explicit(&ds->dedup_skips, 1ULL, memory_order_relaxed);
            continue;
        }
        evict_until_budget_locked(ds, file_bytes);
        kont_disk_entry_t *ne = (kont_disk_entry_t *)calloc(1u, sizeof(*ne));
        if (ne) {
            memcpy(ne->key, chain_h, 32u);
            ne->file_bytes = file_bytes;
            uint32_t hbk = key_bucket(chain_h);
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
        newly_written++;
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

    uint8_t chain_h[32];
    compute_domain_root(ds, domain_key, chain_h);

    kont_seq_t *seq = NULL;
    uint64_t expected_fsize = (uint64_t)KONT_DISK_HDR_BYTES + (uint64_t)ds->bytes_per_block;

    for (uint32_t b = 0u; b < n_full; ++b) {
        uint8_t next_h[32];
        advance_merkle_block_key(chain_h, b, tokens + (size_t)b * ds->tokens_per_block,
                                 ds->tokens_per_block, next_h);
        memcpy(chain_h, next_h, 32u);

        pthread_mutex_lock(&ds->mu);
        kont_disk_entry_t *ent = index_find_locked(ds, chain_h);
        int in_index = (ent != NULL);
        pthread_mutex_unlock(&ds->mu);

        /* Cross-process peer discovery: even if `chain_h` is absent from our
         * in-memory index (written via atomic `rename()` by a peer shard after
         * boot), probe the content-addressed path and enforce full `"KONTSLB1"`
         * header + constant-time SHA-256 verification before admitting to HBM. */
        char fpath[KONT_DISK_PATH_MAX];
        build_slab_path(ds, chain_h, NULL, fpath);
        int fd = open(fpath, O_RDONLY);
        if (fd < 0) {
            if (in_index) {
                pthread_mutex_lock(&ds->mu);
                kont_disk_entry_t *stale = index_find_locked(ds, chain_h);
                if (stale) index_remove_locked(ds, stale);
                pthread_mutex_unlock(&ds->mu);
            }
            if (b == 0u) atomic_fetch_add_explicit(&ds->miss_lookups, 1ULL, memory_order_relaxed);
            break;
        }

        struct stat st;
        uint8_t hdr[KONT_DISK_HDR_BYTES];
        int hdr_ok = (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) &&
                      (uint64_t)st.st_size == expected_fsize &&
                      read_all_fd(fd, hdr, KONT_DISK_HDR_BYTES) &&
                      memcmp(hdr, "KONTSLB1", 8u) == 0 &&
                      get_le32(hdr + 8u)  == KONT_DISK_VERSION &&
                      get_le32(hdr + 12u) == ds->kv_dtype &&
                      get_le32(hdr + 16u) == ds->state_kind &&
                      get_le32(hdr + 20u) == ds->bytes_per_block &&
                      get_le32(hdr + 24u) == ds->tokens_per_block);

        if (!hdr_ok) {
            close(fd);
            pthread_mutex_lock(&ds->mu);
            kont_disk_entry_t *bad = index_find_locked(ds, chain_h);
            if (bad) index_remove_locked(ds, bad);
            pthread_mutex_unlock(&ds->mu);
            atomic_fetch_add_explicit(&ds->corrupt_rejects, 1ULL, memory_order_relaxed);
            break;
        }

        int32_t bid = kont_slab_alloc(arena);
        if (bid < 0) {
            close(fd);
            break;
        }
        uint8_t *dst = arena->slab_mem + (size_t)bid * (size_t)ds->bytes_per_block;
        int body_ok = read_all_fd(fd, dst, (size_t)ds->bytes_per_block);
        close(fd);

        uint8_t digest[32];
        if (body_ok) {
            kont_sha256_bytes(dst, (size_t)ds->bytes_per_block, digest);
            body_ok = kont_consttime_eq32(digest, hdr + 32u);
        }

        if (!body_ok) {
            /* Fail-closed: immediately release HBM slab so corrupt reads never leak. */
            (void)kont_slab_release(arena, bid);
            pthread_mutex_lock(&ds->mu);
            kont_disk_entry_t *bad = index_find_locked(ds, chain_h);
            if (bad) index_remove_locked(ds, bad);
            pthread_mutex_unlock(&ds->mu);
            atomic_fetch_add_explicit(&ds->corrupt_rejects, 1ULL, memory_order_relaxed);
            break;
        }

        if (!seq) {
            seq = kont_seq_create(arena, max_blocks);
            if (!seq) {
                (void)kont_slab_release(arena, bid);
                break;
            }
        }
        seq->block_ids[seq->num_blocks++] = bid;

        pthread_mutex_lock(&ds->mu);
        kont_disk_entry_t *hit = index_find_locked(ds, chain_h);
        if (hit) {
            lru_unlink(ds, hit);
            lru_push_front(ds, hit);
        } else if (expected_fsize <= ds->max_bytes) {
            /* Admit peer-written verified slab into local LRU index without unlinking it. */
            evict_until_budget_locked(ds, expected_fsize);
            kont_disk_entry_t *ne = (kont_disk_entry_t *)calloc(1u, sizeof(*ne));
            if (ne) {
                memcpy(ne->key, chain_h, 32u);
                ne->file_bytes = expected_fsize;
                uint32_t hbk = key_bucket(chain_h);
                ne->hash_next = ds->buckets[hbk];
                ds->buckets[hbk] = ne;
                lru_push_front(ds, ne);
                ds->used_bytes += expected_fsize;
                ds->entry_count++;
            }
        }
        pthread_mutex_unlock(&ds->mu);
        atomic_fetch_add_explicit(&ds->hit_blocks, 1ULL, memory_order_relaxed);
    }

    if (!seq || seq->num_blocks == 0u) {
        if (seq) (void)kont_seq_release_all(seq);
        return NULL;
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

/* =========================================================================
 * Crash-Safe POSIX Atomic Monotonic Coordinator Epoch Ledger
 * Format (24 bytes): "KONTEP01" (8B) || le64(epoch) (8B) || le64(~epoch) (8B)
 * ========================================================================= */

#define KONT_EPOCH_LEDGER_BYTES 24u
static _Atomic uint64_t g_epoch_tmp_seq = 0ULL;

static void put_le64(uint8_t *dst, uint64_t v) {
    for (int i = 0; i < 8; ++i) dst[i] = (uint8_t)((v >> (i * 8)) & 0xFFu);
}

static uint64_t get_le64(const uint8_t *src) {
    uint64_t v = 0ULL;
    for (int i = 0; i < 8; ++i) v |= ((uint64_t)src[i]) << (i * 8);
    return v;
}

static void fsync_parent_dir(const char *path) {
    const char *slash = strrchr(path, '/');
    char dir_buf[KONT_DISK_PATH_MAX];
    if (!slash) {
        dir_buf[0] = '.';
        dir_buf[1] = '\0';
    } else if (slash == path) {
        dir_buf[0] = '/';
        dir_buf[1] = '\0';
    } else {
        size_t len = (size_t)(slash - path);
        if (len >= sizeof(dir_buf)) return;
        memcpy(dir_buf, path, len);
        dir_buf[len] = '\0';
    }
    int dfd = open(dir_buf, O_RDONLY);
    if (dfd >= 0) {
        (void)fsync(dfd);
        close(dfd);
    }
}

int64_t kont_epoch_ledger_read(const char *path) {
    if (!path || path[0] == '\0') return -1;
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        return (errno == ENOENT) ? 0 : -1;
    }
    struct stat st;
    uint8_t buf[KONT_EPOCH_LEDGER_BYTES];
    int ok = (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) &&
              (uint64_t)st.st_size == (uint64_t)KONT_EPOCH_LEDGER_BYTES &&
              read_all_fd(fd, buf, KONT_EPOCH_LEDGER_BYTES));
    close(fd);
    if (!ok || memcmp(buf, "KONTEP01", 8u) != 0) return -1;
    uint64_t ep  = get_le64(buf + 8u);
    uint64_t inv = get_le64(buf + 16u);
    if (ep == 0ULL || inv != ~ep || ep > (uint64_t)INT64_MAX) return -1;
    return (int64_t)ep;
}

int64_t kont_epoch_ledger_persist(const char *path, uint64_t new_epoch) {
    if (!path || path[0] == '\0' || new_epoch == 0ULL || new_epoch > (uint64_t)INT64_MAX) {
        return -1;
    }
    int64_t cur = kont_epoch_ledger_read(path);
    if (cur < 0) return -1;                      /* Fail-closed on corrupt ledger */
    if (cur > 0 && new_epoch <= (uint64_t)cur) { /* Refuse monotonic regression */
        return -2;
    }
    char tmp_path[KONT_DISK_PATH_MAX];
    uint64_t seq = atomic_fetch_add_explicit(&g_epoch_tmp_seq, 1ULL, memory_order_relaxed);
    int n = snprintf(tmp_path, sizeof(tmp_path), "%s.tmp.%ld.%llu",
                     path, (long)getpid(), (unsigned long long)seq);
    if (n <= 0 || (size_t)n >= sizeof(tmp_path)) return -1;

    uint8_t buf[KONT_EPOCH_LEDGER_BYTES];
    memcpy(buf, "KONTEP01", 8u);
    put_le64(buf + 8u, new_epoch);
    put_le64(buf + 16u, ~new_epoch);

    int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return -1;
    int ok = write_all_fd(fd, buf, KONT_EPOCH_LEDGER_BYTES) && (fsync(fd) == 0);
    if (close(fd) != 0) ok = 0;
    if (!ok) {
        (void)unlink(tmp_path);
        return -1;
    }
    if (rename(tmp_path, path) != 0) {
        (void)unlink(tmp_path);
        return -1;
    }
    fsync_parent_dir(path);
    return (int64_t)new_epoch;
}
