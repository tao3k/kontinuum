/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3C: Multi-Shard Safetensors Zero-Copy mmap Loader &
 * 0-ULP Self-Verifier for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`).
 */

#if defined(__APPLE__)
#define _DARWIN_C_SOURCE 1
#elif defined(__unix__) || defined(__linux__)
#define _DEFAULT_SOURCE 1
#endif

#include "kont_container_bounds.h"
#include "kont_qwen4_loader.h"
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define Q4_ST_MAX_TEXT_BYTES  (16u * 1024u * 1024u)
#define Q4_ST_MAX_SHARDS      256u
#define Q4_ST_DTYPE_F32       0u
#define Q4_ST_DTYPE_F16       1u
#define Q4_ST_DTYPE_BF16      2u

typedef struct {
    char    *name;
    int      fd;
    uint8_t *map;
    size_t   file_size;
    size_t   data_off;
    size_t   data_size;
} q4_st_shard_t;

typedef struct {
    q4_st_shard_t *shards;
    uint32_t       n_shards;
} q4_st_owner_t;

typedef struct {
    char     *name;
    uint32_t  shard_idx;
    uint8_t   dtype;
    uint32_t  rank;
    uint64_t  shape[4];
    size_t    off_start;
    size_t    off_end;
} q4_st_tensor_t;

typedef struct {
    q4_st_owner_t  *owner;
    q4_st_tensor_t *tensors;
    uint32_t        n_tensors;
    uint32_t        cap_tensors;
    uint32_t       *ht;
    uint32_t        ht_cap;
} q4_st_index_t;

/* ---- 1. Portable Helpers: Dtype Conversion, Hashing, Safe I/O ---- */

static uint64_t st_fnv1a(const char *s) {
    uint64_t h = 14695981039346656037ULL;
    for (const unsigned char *p = (const unsigned char *)s; *p; ++p) { h ^= (uint64_t)*p; h *= 1099511628211ULL; }
    return h;
}
static uint64_t st_read_u64_le(const uint8_t p[8]) {
    uint64_t v = 0ULL;
    for (uint32_t i = 0u; i < 8u; ++i) v |= ((uint64_t)p[i]) << (8u * i);
    return v;
}
static void st_write_u64_le(uint8_t p[8], uint64_t v) {
    for (uint32_t i = 0u; i < 8u; ++i) p[i] = (uint8_t)((v >> (8u * i)) & 0xFFu);
}
static float st_bf16_to_f32(uint16_t bits) {
    const uint32_t u = ((uint32_t)bits) << 16; float f; memcpy(&f, &u, sizeof(f)); return f;
}
static float st_f16_to_f32(uint16_t h) {
    const uint32_t sign = (uint32_t)(h & 0x8000u) << 16, exp = (h >> 10) & 0x1Fu, mant = h & 0x03FFu;
    uint32_t bits;
    if (exp == 0u) {
        if (mant == 0u) bits = sign;
        else {
            uint32_t m = mant, e = 127u - 14u;
            while ((m & 0x0400u) == 0u) { m <<= 1; e--; }
            bits = sign | (e << 23) | ((m & 0x03FFu) << 13);
        }
    } else if (exp == 31u) bits = sign | 0x7F800000u | (mant << 13);
    else bits = sign | ((exp + (127u - 15u)) << 23) | (mant << 13);
    float f; memcpy(&f, &bits, sizeof(f)); return f;
}
static size_t st_dtype_bytes(uint8_t dt) { return (dt == Q4_ST_DTYPE_F32) ? 4u : 2u; }

static int st_join_path(char *out, size_t cap, const char *dir, const char *file) {
    if (!out || !dir || !file || !dir[0] || !file[0]) return 0;
    const size_t dl = strlen(dir);
    const int n = snprintf(out, cap, (dir[dl - 1u] == '/') ? "%s%s" : "%s/%s", dir, file);
    return (n > 0 && (size_t)n < cap) ? 1 : 0;
}
static char *st_read_text(const char *path, size_t max_bytes) {
    const int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0 || (uint64_t)st.st_size > (uint64_t)max_bytes) {
        close(fd); return NULL;
    }
    const size_t sz = (size_t)st.st_size;
    char *buf = (char *)malloc(sz + 1u);
    if (!buf) { close(fd); return NULL; }
    size_t got = 0u;
    while (got < sz) {
        const ssize_t r = read(fd, buf + got, sz - got);
        if (r < 0) { if (errno == EINTR) continue; free(buf); close(fd); return NULL; }
        if (r == 0) { free(buf); close(fd); return NULL; }
        got += (size_t)r;
    }
    close(fd); buf[sz] = '\0'; return buf;
}
static int st_write_all(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t done = 0u;
    while (done < len) {
        const ssize_t w = write(fd, p + done, len - done);
        if (w < 0) { if (errno == EINTR) continue; return 0; }
        done += (size_t)w;
    }
    return 1;
}
static int st_write_file(const char *path, const void *buf, size_t len) {
    const int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return 0;
    const int ok = st_write_all(fd, buf, len);
    return (close(fd) == 0 && ok) ? 1 : 0;
}
static char *st_dup_slice(const char *s, size_t n) {
    char *p = (char *)malloc(n + 1u);
    if (p) { memcpy(p, s, n); p[n] = '\0'; }
    return p;
}

/* ---- 2. Minimal Fail-Closed JSON Scanner for Safetensors ---- */

static const char *sj_ws(const char *p, const char *e) { while (p < e && isspace((unsigned char)*p)) ++p; return p; }
static const char *sj_str(const char *p, const char *e) {
    if (p >= e || *p != '"') return NULL;
    for (++p; p < e; ++p) {
        if (*p == '\\') { if (++p >= e) return NULL; }
        else if (*p == '"') return p + 1;
    }
    return NULL;
}
static const char *sj_skip(const char *p, const char *e) {
    p = sj_ws(p, e); if (p >= e) return NULL;
    if (*p == '"') return sj_str(p, e);
    if (*p == '{' || *p == '[') {
        const char o = *p, cl = (*p == '{') ? '}' : ']';
        for (int d = 0; p < e; ++p) {
            if (*p == '"') { if (!(p = sj_str(p, e))) return NULL; --p; }
            else if (*p == o) ++d; else if (*p == cl && --d == 0) return p + 1;
        }
        return NULL;
    }
    const char *s = p;
    while (p < e && *p != ',' && *p != '}' && *p != ']' && !isspace((unsigned char)*p)) ++p;
    return (p > s) ? p : NULL;
}
static const char *sj_u64(const char *p, const char *e, uint64_t *out) {
    p = sj_ws(p, e);
    if (p >= e || *p < '0' || *p > '9') return NULL;
    uint64_t v = 0ULL;
    while (p < e && *p >= '0' && *p <= '9') {
        const uint64_t d = (uint64_t)(*p - '0');
        if (v > (UINT64_MAX - d) / 10ULL) return NULL;
        v = v * 10ULL + d; ++p;
    }
    *out = v; return p;
}
static int sj_str_eq(const char *s, size_t n, const char *lit) {
    return strlen(lit) == n && memcmp(s, lit, n) == 0;
}

/* ---- 3. Shard Lifecycle & Safetensors Header Parsing ---- */

static void st_close_shard(q4_st_shard_t *sh) {
    if (!sh) return;
    if (sh->map && sh->file_size > 0u) (void)munmap(sh->map, sh->file_size);
    if (sh->fd >= 0) (void)close(sh->fd);
    free(sh->name);
    sh->name = NULL; sh->map = NULL; sh->fd = -1; sh->file_size = 0u; sh->data_off = 0u; sh->data_size = 0u;
}
static void q4_st_owner_destroy(void *ptr) {
    q4_st_owner_t *own = (q4_st_owner_t *)ptr;
    if (!own) return;
    for (uint32_t i = 0u; i < own->n_shards; ++i) st_close_shard(&own->shards[i]);
    free(own->shards); free(own);
}
static void st_index_free_meta(q4_st_index_t *idx) {
    if (!idx) return;
    for (uint32_t i = 0u; i < idx->n_tensors; ++i) free(idx->tensors[i].name);
    free(idx->tensors); free(idx->ht);
    idx->tensors = NULL; idx->ht = NULL; idx->n_tensors = 0u; idx->cap_tensors = 0u; idx->ht_cap = 0u;
}
static int st_index_push_tensor(q4_st_index_t *idx, const q4_st_tensor_t *t) {
    if (idx->n_tensors >= idx->cap_tensors) {
        const uint32_t nc = idx->cap_tensors ? (idx->cap_tensors * 2u) : 128u;
        if (nc < idx->cap_tensors) return 0;
        q4_st_tensor_t *nt = (q4_st_tensor_t *)realloc(idx->tensors, (size_t)nc * sizeof(*nt));
        if (!nt) return 0;
        idx->tensors = nt; idx->cap_tensors = nc;
    }
    idx->tensors[idx->n_tensors++] = *t;
    return 1;
}
static int st_index_build_ht(q4_st_index_t *idx) {
    uint32_t cap = 64u;
    while ((uint64_t)cap < (uint64_t)idx->n_tensors * 2ULL) { if (cap > (UINT32_MAX >> 1)) return 0; cap <<= 1; }
    uint32_t *ht = (uint32_t *)malloc((size_t)cap * sizeof(uint32_t));
    if (!ht) return 0;
    for (uint32_t i = 0u; i < cap; ++i) ht[i] = UINT32_MAX;
    const uint32_t mask = cap - 1u;
    for (uint32_t i = 0u; i < idx->n_tensors; ++i) {
        uint32_t pos = (uint32_t)(st_fnv1a(idx->tensors[i].name) & (uint64_t)mask);
        while (ht[pos] != UINT32_MAX) {
            if (strcmp(idx->tensors[ht[pos]].name, idx->tensors[i].name) == 0) { free(ht); return 0; }
            pos = (pos + 1u) & mask;
        }
        ht[pos] = i;
    }
    free(idx->ht); idx->ht = ht; idx->ht_cap = cap;
    return 1;
}
static const q4_st_tensor_t *st_index_find(const q4_st_index_t *idx, const char *name) {
    if (!idx || !idx->ht || !idx->ht_cap || !name) return NULL;
    const uint32_t mask = idx->ht_cap - 1u;
    uint32_t pos = (uint32_t)(st_fnv1a(name) & (uint64_t)mask);
    for (uint32_t p = 0u; p < idx->ht_cap; ++p) {
        const uint32_t ti = idx->ht[pos];
        if (ti == UINT32_MAX) return NULL;
        if (strcmp(idx->tensors[ti].name, name) == 0) return &idx->tensors[ti];
        pos = (pos + 1u) & mask;
    }
    return NULL;
}

static int st_parse_tensor_obj(const char *s, const char *e, uint32_t shard_idx,
                               size_t data_size, const char *name, size_t nlen, q4_st_tensor_t *out) {
    memset(out, 0, sizeof(*out));
    const char *p = sj_ws(s, e);
    if (p >= e || *p != '{') return 0;
    int got_dt = 0, got_sh = 0, got_off = 0;
    uint64_t off0 = 0ULL, off1 = 0ULL;
    for (p = sj_ws(p + 1, e); p < e && *p != '}';) {
        const char *ks = p + 1, *ke = sj_str(p, e); if (!ke) return 0;
        const size_t kl = (size_t)(ke - 1 - ks);
        p = sj_ws(ke, e); if (p >= e || *p != ':') return 0;
        p = sj_ws(p + 1, e);
        if (sj_str_eq(ks, kl, "dtype")) {
            const char *ve = sj_str(p, e); if (!ve) return 0;
            const size_t vl = (size_t)(ve - 1 - (p + 1));
            if (sj_str_eq(p + 1, vl, "F32")) out->dtype = Q4_ST_DTYPE_F32;
            else if (sj_str_eq(p + 1, vl, "F16")) out->dtype = Q4_ST_DTYPE_F16;
            else if (sj_str_eq(p + 1, vl, "BF16")) out->dtype = Q4_ST_DTYPE_BF16;
            else return 0;
            got_dt = 1; p = ve;
        } else if (sj_str_eq(ks, kl, "shape")) {
            if (p >= e || *p != '[') return 0;
            p = sj_ws(p + 1, e); out->rank = 0u;
            while (p < e && *p != ']') {
                uint64_t dim = 0ULL;
                if (out->rank >= 4u || !(p = sj_u64(p, e, &dim)) || dim == 0ULL) return 0;
                out->shape[out->rank++] = dim;
                p = sj_ws(p, e); if (p < e && *p == ',') p = sj_ws(p + 1, e);
            }
            if (p >= e || *p != ']' || out->rank == 0u) return 0;
            got_sh = 1; ++p;
        } else if (sj_str_eq(ks, kl, "data_offsets")) {
            if (p >= e || *p != '[') return 0;
            if (!(p = sj_u64(p + 1, e, &off0))) return 0;
            p = sj_ws(p, e); if (p >= e || *p != ',') return 0;
            if (!(p = sj_u64(p + 1, e, &off1))) return 0;
            p = sj_ws(p, e); if (p >= e || *p != ']') return 0;
            got_off = 1; ++p;
        } else {
            if (!(p = sj_skip(p, e))) return 0;
        }
        p = sj_ws(p, e); if (p < e && *p == ',') p = sj_ws(p + 1, e);
    }
    if (p >= e || *p != '}' || !got_dt || !got_sh || !got_off) return 0;
    uint64_t cnt = 1ULL;
    for (uint32_t i = 0u; i < out->rank; ++i) if (!kont_mul_u64_checked(cnt, out->shape[i], &cnt)) return 0;
    if (off0 > (uint64_t)SIZE_MAX || off1 > (uint64_t)SIZE_MAX || cnt > (uint64_t)SIZE_MAX) return 0;
    if (!kont_st_validate_tensor_span((size_t)off0, (size_t)off1, data_size, (size_t)cnt, st_dtype_bytes(out->dtype))) return 0;
    out->name = st_dup_slice(name, nlen);
    if (!out->name) return 0;
    out->shard_idx = shard_idx; out->off_start = (size_t)off0; out->off_end = (size_t)off1;
    return 1;
}

static int st_open_and_parse_shard(const char *model_dir, const char *shard_name,
                                   uint32_t shard_idx, q4_st_shard_t *sh, q4_st_index_t *idx) {
    sh->fd = -1;
    if (!kont_st_is_safe_shard_filename(shard_name)) return 0;
    char path[1024];
    if (!st_join_path(path, sizeof(path), model_dir, shard_name)) return 0;
    const int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < 16) { close(fd); return 0; }
    const size_t fsz = (size_t)st.st_size;
    void *mp = mmap(NULL, fsz, PROT_READ, MAP_PRIVATE, fd, 0);
    if (mp == MAP_FAILED) { close(fd); return 0; }
    sh->fd = fd; sh->map = (uint8_t *)mp; sh->file_size = fsz;
    sh->name = st_dup_slice(shard_name, strlen(shard_name));
    if (!sh->name) return 0;
    const uint64_t hdr_len = st_read_u64_le(sh->map);
    if (!kont_st_validate_header_bounds(hdr_len, fsz)) return 0;
    sh->data_off = 8u + (size_t)hdr_len;
    sh->data_size = fsz - sh->data_off;
    const char *hs = (const char *)(sh->map + 8u), *he = hs + (size_t)hdr_len;
    const char *p = sj_ws(hs, he);
    if (p >= he || *p != '{') return 0;
    for (p = sj_ws(p + 1, he); p < he && *p != '}';) {
        const char *ks = p + 1, *ke = sj_str(p, he); if (!ke) return 0;
        const size_t kl = (size_t)(ke - 1 - ks);
        p = sj_ws(ke, he); if (p >= he || *p != ':') return 0;
        const char *v0 = sj_ws(p + 1, he), *v1 = sj_skip(v0, he);
        if (!v1) return 0;
        if (!sj_str_eq(ks, kl, "__metadata__")) {
            q4_st_tensor_t t;
            if (!st_parse_tensor_obj(v0, v1, shard_idx, sh->data_size, ks, kl, &t)) return 0;
            if (!st_index_push_tensor(idx, &t)) { free(t.name); return 0; }
        }
        p = sj_ws(v1, he); if (p < he && *p == ',') p = sj_ws(p + 1, he);
    }
    if (p >= he || *p != '}') return 0;
    return (sj_ws(p + 1, he) == he) ? 1 : 0;
}

static int st_collect_shard_names(const char *idx_json, char **names, uint32_t *out_n) {
    *out_n = 0u;
    const char *e = idx_json + strlen(idx_json), *p = sj_ws(idx_json, e);
    if (p >= e || *p != '{') return 0;
    const char *ws = NULL, *we = NULL;
    for (p = sj_ws(p + 1, e); p < e && *p != '}';) {
        const char *ks = p + 1, *ke = sj_str(p, e); if (!ke) return 0;
        const size_t kl = (size_t)(ke - 1 - ks);
        p = sj_ws(ke, e); if (p >= e || *p != ':') return 0;
        const char *v0 = sj_ws(p + 1, e), *v1 = sj_skip(v0, e); if (!v1) return 0;
        if (sj_str_eq(ks, kl, "weight_map")) { ws = v0; we = v1; }
        p = sj_ws(v1, e); if (p < e && *p == ',') p = sj_ws(p + 1, e);
    }
    if (!ws || *ws != '{') return 0;
    for (p = sj_ws(ws + 1, we); p < we && *p != '}';) {
        const char *ke = sj_str(p, we); if (!ke) return 0;
        p = sj_ws(ke, we); if (p >= we || *p != ':') return 0;
        p = sj_ws(p + 1, we);
        const char *ve = sj_str(p, we); if (!ve) return 0;
        const size_t vl = (size_t)(ve - 1 - (p + 1));
        char sname[256];
        if (vl == 0u || vl >= sizeof(sname)) return 0;
        memcpy(sname, p + 1, vl); sname[vl] = '\0';
        if (!kont_st_is_safe_shard_filename(sname)) return 0;
        int found = 0;
        for (uint32_t i = 0u; i < *out_n; ++i) if (strcmp(names[i], sname) == 0) { found = 1; break; }
        if (!found) {
            if (*out_n >= Q4_ST_MAX_SHARDS) return 0;
            if (!(names[*out_n] = st_dup_slice(sname, vl))) return 0;
            (*out_n)++;
        }
        p = sj_ws(ve, we); if (p < we && *p == ',') p = sj_ws(p + 1, we);
    }
    return (*out_n > 0u && p < we && *p == '}') ? 1 : 0;
}

static int32_t st_fill_weight(void *ctx, const char *name, float *dst, uint32_t rank, const uint32_t shape[3]) {
    const q4_st_index_t *idx = (const q4_st_index_t *)ctx;
    const q4_st_tensor_t *t = st_index_find(idx, name);
    if (!t || t->rank != rank) return 0;
    size_t cnt = 1u;
    for (uint32_t i = 0u; i < rank; ++i) {
        if (t->shape[i] != (uint64_t)shape[i]) return 0;
        cnt *= (size_t)shape[i];
    }
    const q4_st_shard_t *sh = &idx->owner->shards[t->shard_idx];
    const size_t eb = st_dtype_bytes(t->dtype);
    if (!kont_st_validate_tensor_span(t->off_start, t->off_end, sh->data_size, cnt, eb)) return 0;
    const uint8_t *src = sh->map + sh->data_off + t->off_start;
    if (t->dtype == Q4_ST_DTYPE_F32) {
        memcpy(dst, src, cnt * sizeof(float));
    } else if (t->dtype == Q4_ST_DTYPE_BF16) {
        for (size_t i = 0u; i < cnt; ++i) { uint16_t b; memcpy(&b, src + 2u * i, 2u); dst[i] = st_bf16_to_f32(b); }
    } else {
        for (size_t i = 0u; i < cnt; ++i) { uint16_t b; memcpy(&b, src + 2u * i, 2u); dst[i] = st_f16_to_f32(b); }
    }
    return 1;
}

kont_qwen4_model_t *kont_qwen4_model_load_safetensors_dir(const char *model_dir, uint64_t ple_hot_cap_bytes) {
    if (!model_dir || !model_dir[0]) return NULL;
    char cfg_path[1024], idx_path[1024];
    if (!st_join_path(cfg_path, sizeof(cfg_path), model_dir, "config.json")) return NULL;
    char *cfg_json = st_read_text(cfg_path, Q4_ST_MAX_TEXT_BYTES);
    kont_qwen4_config_t cfg;
    const int cfg_ok = cfg_json && kont_qwen4_parse_config_json(cfg_json, &cfg);
    free(cfg_json);
    if (!cfg_ok) return NULL;

    char *shard_names[Q4_ST_MAX_SHARDS] = {0};
    uint32_t n_shards = 0u;
    int names_ok = 0;
    struct stat st_idx;
    if (st_join_path(idx_path, sizeof(idx_path), model_dir, "model.safetensors.index.json") &&
        stat(idx_path, &st_idx) == 0) {
        char *ij = st_read_text(idx_path, Q4_ST_MAX_TEXT_BYTES);
        if (ij) { names_ok = st_collect_shard_names(ij, shard_names, &n_shards); free(ij); }
    } else {
        shard_names[0] = st_dup_slice("model.safetensors", 17u);
        n_shards = shard_names[0] ? 1u : 0u;
        names_ok = (n_shards == 1u);
    }
    if (!names_ok) {
        for (uint32_t i = 0u; i < n_shards; ++i) free(shard_names[i]);
        return NULL;
    }

    q4_st_owner_t *own = (q4_st_owner_t *)calloc(1u, sizeof(*own));
    if (!own || !(own->shards = (q4_st_shard_t *)calloc(n_shards, sizeof(*own->shards)))) {
        free(own);
        for (uint32_t i = 0u; i < n_shards; ++i) free(shard_names[i]);
        return NULL;
    }
    own->n_shards = n_shards;
    for (uint32_t i = 0u; i < n_shards; ++i) own->shards[i].fd = -1;

    q4_st_index_t idx;
    memset(&idx, 0, sizeof(idx));
    idx.owner = own;
    int ok = 1;
    for (uint32_t i = 0u; i < n_shards && ok; ++i)
        ok = st_open_and_parse_shard(model_dir, shard_names[i], i, &own->shards[i], &idx);
    for (uint32_t i = 0u; i < n_shards; ++i) free(shard_names[i]);
    if (ok) ok = st_index_build_ht(&idx);

    const void *ple_base = NULL;
    uint64_t ple_bytes = 0ULL, ple_rows = 0ULL;
    int ple_fd = -1;
    uint32_t ple_shard = UINT32_MAX;
    if (ok && cfg.ple_layer_id >= 0) {
        char pnm[96];
        snprintf(pnm, sizeof(pnm), "model.layers.%d.ple.table.weight", cfg.ple_layer_id);
        const q4_st_tensor_t *pt = st_index_find(&idx, pnm);
        if (!pt || pt->dtype != Q4_ST_DTYPE_BF16 || pt->rank != 2u ||
            pt->shape[0] == 0ULL || pt->shape[1] != (uint64_t)cfg.ple_head_dim) {
            ok = 0;
        } else {
            const q4_st_shard_t *psh = &own->shards[pt->shard_idx];
            if (!kont_st_validate_tensor_span(pt->off_start, pt->off_end, psh->data_size,
                                              (size_t)pt->shape[0], (size_t)cfg.ple_head_dim * sizeof(uint16_t))) {
                ok = 0;
            } else {
                ple_shard = pt->shard_idx;
                ple_base  = psh->map + psh->data_off + pt->off_start;
                ple_bytes = (uint64_t)(pt->off_end - pt->off_start);
                ple_rows  = pt->shape[0];
                ple_fd    = psh->fd;
            }
        }
    }

    kont_qwen4_model_t *m = ok ? kont_qwen4_model_create_from_loader(
        &cfg, st_fill_weight, &idx, ple_base, ple_bytes, ple_rows, ple_hot_cap_bytes,
        ple_fd, own, q4_st_owner_destroy) : NULL;
    st_index_free_meta(&idx);
    if (!m) { q4_st_owner_destroy(own); return NULL; }
    /* Release non-PLE shards immediately; keep PLE shard mmap + fd live until model_destroy. */
    for (uint32_t i = 0u; i < own->n_shards; ++i)
        if (i != ple_shard) st_close_shard(&own->shards[i]);
    return m;
}

/* ---- 4. Two-Shard Synthetic Safetensors Directory Emitter ---- */

typedef struct {
    char       *name;
    const char *dtype;
    uint32_t    rank;
    uint64_t    shape[3];
    const void *data;
    size_t      nbytes;
} st_wr_ent_t;

typedef struct { st_wr_ent_t *arr; uint32_t n, cap; } st_wr_vec_t;
typedef struct { char *buf; size_t len, cap; int ok; } st_sbuf_t;

static void sb_append(st_sbuf_t *sb, const char *s, size_t n) {
    if (!sb->ok) return;
    if (sb->len + n + 1u > sb->cap) {
        size_t nc = sb->cap ? (sb->cap * 2u) : 4096u;
        while (nc < sb->len + n + 1u) nc *= 2u;
        char *nb = (char *)realloc(sb->buf, nc);
        if (!nb) { sb->ok = 0; return; }
        sb->buf = nb; sb->cap = nc;
    }
    memcpy(sb->buf + sb->len, s, n); sb->len += n; sb->buf[sb->len] = '\0';
}
static void sb_str(st_sbuf_t *sb, const char *s) { sb_append(sb, s, strlen(s)); }

static int st_wr_push(st_wr_vec_t *v, const char *name, const char *dt, uint32_t rank,
                      const uint64_t sh[3], const void *data, size_t nbytes) {
    if (v->n >= v->cap) {
        const uint32_t nc = v->cap ? (v->cap * 2u) : 128u;
        st_wr_ent_t *na = (st_wr_ent_t *)realloc(v->arr, (size_t)nc * sizeof(*na));
        if (!na) return 0;
        v->arr = na; v->cap = nc;
    }
    char *nm = st_dup_slice(name, strlen(name));
    if (!nm) return 0;
    v->arr[v->n++] = (st_wr_ent_t){ nm, dt, rank, { sh[0], sh[1], sh[2] }, data, nbytes };
    return 1;
}
static void st_wr_free(st_wr_vec_t *v) {
    for (uint32_t i = 0u; i < v->n; ++i) free(v->arr[i].name);
    free(v->arr); v->arr = NULL; v->n = 0u; v->cap = 0u;
}
static int32_t st_collect_f32_cb(void *ctx, const char *name, float *data, uint32_t rank, const uint32_t shape[3]) {
    st_wr_vec_t *v = (st_wr_vec_t *)ctx;
    const uint64_t sh[3] = { shape[0], shape[1], shape[2] };
    size_t cnt = (size_t)shape[0] * (rank >= 2u ? (size_t)shape[1] : 1u) * (rank >= 3u ? (size_t)shape[2] : 1u);
    return st_wr_push(v, name, "F32", rank, sh, data, cnt * sizeof(float)) ? 1 : 0;
}
static int st_write_shard_file(const char *path, const st_wr_vec_t *v) {
    st_sbuf_t hdr = { NULL, 0u, 0u, 1 };
    sb_str(&hdr, "{");
    size_t off = 0u;
    for (uint32_t i = 0u; i < v->n; ++i) {
        const st_wr_ent_t *e = &v->arr[i];
        char tmp[320];
        const size_t end = off + e->nbytes;
        if (e->rank == 1u)
            snprintf(tmp, sizeof(tmp), "%s\"%s\":{\"dtype\":\"%s\",\"shape\":[%llu],\"data_offsets\":[%zu,%zu]}",
                     i ? "," : "", e->name, e->dtype, (unsigned long long)e->shape[0], off, end);
        else if (e->rank == 2u)
            snprintf(tmp, sizeof(tmp), "%s\"%s\":{\"dtype\":\"%s\",\"shape\":[%llu,%llu],\"data_offsets\":[%zu,%zu]}",
                     i ? "," : "", e->name, e->dtype, (unsigned long long)e->shape[0], (unsigned long long)e->shape[1], off, end);
        else
            snprintf(tmp, sizeof(tmp), "%s\"%s\":{\"dtype\":\"%s\",\"shape\":[%llu,%llu,%llu],\"data_offsets\":[%zu,%zu]}",
                     i ? "," : "", e->name, e->dtype, (unsigned long long)e->shape[0], (unsigned long long)e->shape[1], (unsigned long long)e->shape[2], off, end);
        sb_str(&hdr, tmp);
        off = end;
    }
    sb_str(&hdr, "}");
    if (!hdr.ok) { free(hdr.buf); return 0; }
    const int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) { free(hdr.buf); return 0; }
    uint8_t len_le[8]; st_write_u64_le(len_le, (uint64_t)hdr.len);
    int ok = st_write_all(fd, len_le, 8u) && st_write_all(fd, hdr.buf, hdr.len);
    for (uint32_t i = 0u; i < v->n && ok; ++i) ok = st_write_all(fd, v->arr[i].data, v->arr[i].nbytes);
    free(hdr.buf);
    return (close(fd) == 0 && ok) ? 1 : 0;
}
static int st_write_config_json(const char *path, const kont_qwen4_config_t *c) {
    st_sbuf_t sb = { NULL, 0u, 0u, 1 };
    char b[1024];
    snprintf(b, sizeof(b),
        "{\"model_type\":\"qwen4_moe\",\"num_hidden_layers\":%u,\"hidden_size\":%u,"
        "\"hc_count\":%u,\"hc_lowrank\":%u,\"ple_head_dim\":%u,\"seed\":%llu,"
        "\"num_attention_heads\":%u,\"num_key_value_heads\":%u,\"head_dim\":%u,\"rotary_dim\":%u,"
        "\"indexer_compress_ratio\":%u,\"indexer_n_heads\":%u,\"indexer_head_dim\":%u,\"indexer_budget\":%u,"
        "\"qsa_sink\":%u,\"qsa_local\":%u,\"linear_num_key_heads\":%u,\"linear_num_value_heads\":%u,"
        "\"linear_key_head_dim\":%u,\"linear_value_head_dim\":%u,\"linear_conv_kernel_dim\":%u,"
        "\"num_experts\":%u,\"num_experts_per_tok\":%u,\"moe_intermediate_size\":%u,"
        "\"shared_expert_intermediate_size\":%u,\"vocab_size\":%u,\"eos_token_id\":%lld,"
        "\"rms_norm_eps\":%.9g,\"rope_theta\":%.9g,\"mtp_num_hidden_layers\":%u,",
        c->n_layers, c->hidden_dim, c->hc_count, c->hc_lowrank, c->ple_head_dim, (unsigned long long)c->ple_seed,
        c->n_q_heads, c->n_kv_heads, c->head_dim, c->rotary_dim,
        c->qsa_compress_ratio, c->qsa_idx_heads, c->qsa_idx_dim, c->qsa_budget,
        c->qsa_sink, c->qsa_local, c->gdn_n_k_heads, c->gdn_n_v_heads,
        c->gdn_head_dim, c->gdn_head_dim, c->gdn_conv_kernel,
        c->n_routed_experts, c->n_experts_per_tok, c->moe_ffn_dim,
        c->shared_ffn_dim, c->vocab_size, (long long)c->eos_id,
        (double)c->rms_eps, (double)c->rope_theta, c->has_mtp ? 1u : 0u);
    sb_str(&sb, b);
    if (c->ple_layer_id >= 0) { snprintf(b, sizeof(b), "\"ple_layer_ids\":[%d],", c->ple_layer_id + 1); sb_str(&sb, b); }
    else sb_str(&sb, "\"ple_layer_ids\":[],");
    sb_str(&sb, "\"layer_types\":[");
    for (uint32_t l = 0u; l < c->n_layers; ++l) {
        if (l) sb_str(&sb, ",");
        sb_str(&sb, c->layer_is_qsa[l] ? "\"full_attention\"" : "\"linear_attention\"");
    }
    sb_str(&sb, "]}");
    const int ok = sb.ok && st_write_file(path, sb.buf, sb.len);
    free(sb.buf); return ok;
}

int32_t kont_qwen4_emit_synthetic_safetensors_dir(const char *model_dir, const kont_qwen4_config_t *cfg, uint64_t seed) {
    if (!model_dir || !model_dir[0] || !cfg) return 0;
    if (mkdir(model_dir, 0755) != 0 && errno != EEXIST) return 0;
    kont_qwen4_model_t *m = kont_qwen4_model_create_synthetic(cfg, seed);
    if (!m) return 0;
    st_wr_vec_t s1 = {0}, s2 = {0};
    int ok = kont_qwen4_model_visit_weights(m, st_collect_f32_cb, &s1);
    if (ok && cfg->ple_layer_id >= 0) {
        const uint16_t *bf16 = NULL; uint64_t rows = 0ULL;
        char pnm[96]; snprintf(pnm, sizeof(pnm), "model.layers.%d.ple.table.weight", cfg->ple_layer_id);
        if (!kont_qwen4_model_ple_backing(m, &bf16, &rows)) ok = 0;
        else {
            const uint64_t sh[3] = { rows, cfg->ple_head_dim, 0ULL };
            ok = st_wr_push(&s2, pnm, "BF16", 2u, sh, bf16, (size_t)rows * (size_t)cfg->ple_head_dim * sizeof(uint16_t));
        }
    } else if (ok && s1.n > 1u) {
        s2.arr = (st_wr_ent_t *)malloc(sizeof(st_wr_ent_t));
        if (!s2.arr) ok = 0;
        else { s2.arr[0] = s1.arr[--s1.n]; s2.n = 1u; s2.cap = 1u; }
    }
    char p_cfg[1024], p_idx[1024], p_s1[1024], p_s2[1024];
    static const char *f1 = "model-00001-of-00002.safetensors", *f2 = "model-00002-of-00002.safetensors";
    ok = ok && st_join_path(p_cfg, sizeof(p_cfg), model_dir, "config.json") &&
         st_join_path(p_idx, sizeof(p_idx), model_dir, "model.safetensors.index.json") &&
         st_join_path(p_s1, sizeof(p_s1), model_dir, f1) && st_join_path(p_s2, sizeof(p_s2), model_dir, f2) &&
         st_write_config_json(p_cfg, cfg) && st_write_shard_file(p_s1, &s1) && st_write_shard_file(p_s2, &s2);
    if (ok) {
        st_sbuf_t im = { NULL, 0u, 0u, 1 };
        sb_str(&im, "{\"metadata\":{\"format\":\"pt\"},\"weight_map\":{");
        for (uint32_t i = 0u; i < s1.n; ++i) {
            char b[256]; snprintf(b, sizeof(b), "%s\"%s\":\"%s\"", i ? "," : "", s1.arr[i].name, f1); sb_str(&im, b);
        }
        for (uint32_t i = 0u; i < s2.n; ++i) {
            char b[256]; snprintf(b, sizeof(b), ",\"%s\":\"%s\"", s2.arr[i].name, f2); sb_str(&im, b);
        }
        sb_str(&im, "}}");
        ok = im.ok && st_write_file(p_idx, im.buf, im.len);
        free(im.buf);
    }
    st_wr_free(&s1); st_wr_free(&s2); kont_qwen4_model_destroy(m);
    return ok ? 1 : 0;
}

/* ---- 5. Built-In 0-ULP Loader & Security Self-Verifier ---- */

static void st_rm_file(const char *dir, const char *f) {
    char p[1024]; if (st_join_path(p, sizeof(p), dir, f)) (void)unlink(p);
}

int32_t kont_verify_qwen4_moe_loader_0ulp(const char *tmp_dir) {
    if (!tmp_dir || !tmp_dir[0]) return 0;
    const int created_root = (mkdir(tmp_dir, 0755) == 0);
    if (!created_root && errno != EEXIST) return 0;
    char d_good[1024], d_trav[1024], d_trunc[1024], p_tmp[1024];
    if (!st_join_path(d_good, sizeof(d_good), tmp_dir, "good") ||
        !st_join_path(d_trav, sizeof(d_trav), tmp_dir, "bad_trav") ||
        !st_join_path(d_trunc, sizeof(d_trunc), tmp_dir, "bad_trunc")) return 0;

    const kont_qwen4_config_t cfg = { 4u, 64u, 4u, 16u, 1, 8u, 1234ULL, 4u, 2u, 16u, 8u, 4u, 4u, 16u, 8u, 1u, 0u,
                                      2u, 4u, 16u, 4u, 8u, 2u, 32u, 32u, 128u, 127LL, 1e-6f, 1e7f, 1u, {0, 0, 0, 1} };
    const uint64_t seed = 0x3C004E71ULL;
    int ok = kont_qwen4_emit_synthetic_safetensors_dir(d_good, &cfg, seed);
    kont_qwen4_model_t *ref_m  = ok ? kont_qwen4_model_create_synthetic(&cfg, seed) : NULL;
    kont_qwen4_model_t *disk_m = ok ? kont_qwen4_model_load_safetensors_dir(d_good, 4ULL * cfg.ple_head_dim * 2ULL) : NULL;
    if (!ref_m || !disk_m) ok = 0;

    if (ok) {
        /* Verify real mmap PLE shard wave prefetch (F_RDADVISE / MADV_WILLNEED) + throttle flag. */
        kont_qwen4_ple_strata_t *ps = kont_qwen4_model_ple_strata(disk_m);
        const uint64_t wrows[8] = { 10, 20, 10, 30, 40, 20, 50, 60 };
        int32_t thr = 0;
        const uint32_t w_iss = ps ? kont_qwen4_ple_strata_prefetch_wave(ps, wrows, 8u, 4u, &thr) : 0u;
        if (!ps || w_iss != 4u || thr != 1) ok = 0;

        /* 12-token full forward parity (0-ULP memcmp == 0) + real cold mmap reads. */
        kont_qwen4_session_t *rs = kont_qwen4_session_create(ref_m, 32u);
        kont_qwen4_session_t *ds = kont_qwen4_session_create(disk_m, 32u);
        float rh[64], dh[64], rl[128], dl[128];
        int32_t last_tok = 0;
        if (!rs || !ds) ok = 0;
        for (uint32_t t = 0u; t < 12u && ok; ++t) {
            const int32_t tok = (int32_t)((t * 11u + 5u) % 126u);
            const int32_t rn = kont_qwen4_forward_step_f32(ref_m, rs, tok, rh, rl);
            const int32_t dn = kont_qwen4_forward_step_f32(disk_m, ds, tok, dh, dl);
            if (rn < 0 || rn != dn || memcmp(rh, dh, sizeof(rh)) || memcmp(rl, dl, sizeof(rl))) ok = 0;
            last_tok = rn;
        }
        kont_qwen4_ple_stats_t pst;
        if (ok) {
            kont_qwen4_ple_strata_get_stats(ps, &pst);
            if (pst.cold_reads == 0ULL || pst.cold_prefetches < 4ULL) ok = 0;
        }
        /* 1L MTP draft + PLE prefetch + speculative verify wave (full & mismatch rollback) 0-ULP parity. */
        int32_t rd[4], dd[4], ra[5], da[5]; uint32_t rp = 0u, dp = 0u;
        if (ok && (kont_qwen4_mtp_draft_with_ple_prefetch(ref_m, rs, rh, last_tok, 4u, rd, &rp) != 4 ||
                   kont_qwen4_mtp_draft_with_ple_prefetch(disk_m, ds, dh, last_tok, 4u, dd, &dp) != 4 ||
                   memcmp(rd, dd, sizeof(rd)) != 0 || dp == 0u)) ok = 0;
        if (ok) {
            const int32_t nr = kont_qwen4_spec_verify_wave(ref_m, rs, last_tok, rd, 4u, ra, rl);
            const int32_t nd = kont_qwen4_spec_verify_wave(disk_m, ds, last_tok, dd, 4u, da, dl);
            if (nr < 1 || nr != nd || memcmp(ra, da, (size_t)nr * sizeof(int32_t)) || memcmp(rl, dl, sizeof(rl))) ok = 0;
        }
        kont_qwen4_session_destroy(rs); kont_qwen4_session_destroy(ds);
    }
    kont_qwen4_model_destroy(ref_m); kont_qwen4_model_destroy(disk_m);

    /* Adversarial Security Test 1: path-traversal shard (`../evil.safetensors`) must fail closed. */
    if (ok) {
        if ((mkdir(d_trav, 0755) != 0 && errno != EEXIST) ||
            !st_join_path(p_tmp, sizeof(p_tmp), d_trav, "config.json") || !st_write_config_json(p_tmp, &cfg) ||
            !st_join_path(p_tmp, sizeof(p_tmp), d_trav, "model.safetensors.index.json")) ok = 0;
        static const char *evil_idx = "{\"weight_map\":{\"model.embed_tokens.weight\":\"../evil.safetensors\"}}";
        if (ok && (!st_write_file(p_tmp, evil_idx, strlen(evil_idx)) ||
                   kont_qwen4_model_load_safetensors_dir(d_trav, 0ULL) != NULL)) ok = 0;
    }
    /* Adversarial Security Test 2: header wraparound, truncated header, and OOB tensor span must fail closed. */
    if (ok) {
        if ((mkdir(d_trunc, 0755) != 0 && errno != EEXIST) ||
            !st_join_path(p_tmp, sizeof(p_tmp), d_trunc, "config.json") || !st_write_config_json(p_tmp, &cfg) ||
            !st_join_path(p_tmp, sizeof(p_tmp), d_trunc, "model.safetensors")) ok = 0;
        uint8_t bad_wrap[32] = {0}; st_write_u64_le(bad_wrap, UINT64_MAX - 3ULL);
        if (ok && (!st_write_file(p_tmp, bad_wrap, sizeof(bad_wrap)) ||
                   kont_qwen4_model_load_safetensors_dir(d_trunc, 0ULL) != NULL)) ok = 0;
        uint8_t bad_trunc[24] = {0}; st_write_u64_le(bad_trunc, 4096ULL);
        if (ok && (!st_write_file(p_tmp, bad_trunc, sizeof(bad_trunc)) ||
                   kont_qwen4_model_load_safetensors_dir(d_trunc, 0ULL) != NULL)) ok = 0;
        static const char *oob_hdr = "{\"model.embed_tokens.weight\":{\"dtype\":\"F32\",\"shape\":[128,64],\"data_offsets\":[0,32768]}}";
        uint8_t bad_oob[160]; st_write_u64_le(bad_oob, (uint64_t)strlen(oob_hdr));
        memcpy(bad_oob + 8u, oob_hdr, strlen(oob_hdr)); memset(bad_oob + 8u + strlen(oob_hdr), 0, 16u);
        if (ok && (!st_write_file(p_tmp, bad_oob, 8u + strlen(oob_hdr) + 16u) ||
                   kont_qwen4_model_load_safetensors_dir(d_trunc, 0ULL) != NULL)) ok = 0;
    }

    st_rm_file(d_good, "config.json"); st_rm_file(d_good, "model.safetensors.index.json");
    st_rm_file(d_good, "model-00001-of-00002.safetensors"); st_rm_file(d_good, "model-00002-of-00002.safetensors");
    (void)rmdir(d_good);
    st_rm_file(d_trav, "config.json"); st_rm_file(d_trav, "model.safetensors.index.json"); (void)rmdir(d_trav);
    st_rm_file(d_trunc, "config.json"); st_rm_file(d_trunc, "model.safetensors"); (void)rmdir(d_trunc);
    if (created_root) (void)rmdir(tmp_dir);
    return ok ? 1 : 0;
}
