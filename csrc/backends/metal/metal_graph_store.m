/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Agnostic Multi-Shard Zero-Copy GGUF Store (`metal_graph_store.m`):
 *   - Discovers and mmaps primary + sibling `-NNNNN-of-MMMMM.gguf` shards
 *   - Indexes ALL GGUF KV metadata (u32/i32, f32, strings, u64 arrays)
 *   - Indexes ALL tensors in an O(1) FNV-1a hash table
 *   - Zero-copy Metal chunk maps GPU-bound shards on demand (keeping cold
 *     host-only lookup shards like PLE unwired from GPU memory)
 *   - Generic host N-gram PLE gatherer (IQ4_NL / BF16 / F16)
 */
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import "metal_graph_internal.h"
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

static uint64_t mg_fnv1a_str(const char *s) {
    uint64_t h = 14695981039346656037ULL;
    for (const unsigned char *p = (const unsigned char *)s; *p; ++p) {
        h ^= (uint64_t)(*p);
        h *= 1099511628211ULL;
    }
    return h ? h : 1ULL;
}

static char *mg_strdup(const char *s) {
    size_t n = strlen(s);
    char *p = (char *)malloc(n + 1u);
    if (p) memcpy(p, s, n + 1u);
    return p;
}

static void mg_meta_push(kont_mtl_store_t *st, const kont_mg_meta_kv_t *kv) {
    if (st->n_metas >= st->cap_metas) {
        uint32_t nc = st->cap_metas ? (st->cap_metas * 2u) : 128u;
        kont_mg_meta_kv_t *arr = (kont_mg_meta_kv_t *)realloc(st->metas, (size_t)nc * sizeof(*arr));
        if (!arr) return;
        st->metas = arr;
        st->cap_metas = nc;
    }
    st->metas[st->n_metas++] = *kv;
}

static void mg_tensor_push(kont_mtl_store_t *st, const kont_mg_tentry_t *te) {
    if (st->n_tensors >= st->cap_tensors) {
        uint32_t nc = st->cap_tensors ? (st->cap_tensors * 2u) : 1024u;
        kont_mg_tentry_t *arr = (kont_mg_tentry_t *)realloc(st->tensors, (size_t)nc * sizeof(*arr));
        if (!arr) return;
        st->tensors = arr;
        st->cap_tensors = nc;
    }
    st->tensors[st->n_tensors++] = *te;
}

static int mg_rebuild_tensor_ht(kont_mtl_store_t *st) {
    uint32_t sz = 2048u;
    while (sz < st->n_tensors * 2u + 16u) sz <<= 1u;
    uint32_t *ht = (uint32_t *)malloc((size_t)sz * sizeof(uint32_t));
    if (!ht) return 0;
    for (uint32_t i = 0; i < sz; ++i) ht[i] = 0xFFFFFFFFu;
    uint32_t mask = sz - 1u;
    for (uint32_t i = 0; i < st->n_tensors; ++i) {
        uint32_t idx = (uint32_t)mg_fnv1a_str(st->tensors[i].name) & mask;
        while (ht[idx] != 0xFFFFFFFFu) idx = (idx + 1u) & mask;
        ht[idx] = i;
    }
    free(st->ht_idx);
    st->ht_idx = ht;
    st->ht_mask = mask;
    return 1;
}

static int mg_map_shard_gpu_chunks(kont_mtl_store_t *st, uint32_t si) {
    kont_mg_shard_t *sh = &st->shards[si];
    if (sh->n_chunks > 0u) return 1;
    uint32_t rem = KONT_MG_MAX_CHUNKS - st->n_chunks;
    if (rem == 0u) return 0;
    uint32_t nc = 0u;
    uint64_t pref = 16ULL * 1024ULL * 1024ULL * 1024ULL;
    uint64_t ovlp = 512ULL * 1024ULL * 1024ULL;
    if (!kont_mtl_map_zc_chunks(st->dev, sh->mmap_base, sh->mmap_len, pref, ovlp, rem,
                                &st->chunk_starts[st->n_chunks],
                                &st->chunk_lens[st->n_chunks],
                                &st->chunks[st->n_chunks], &nc)) {
        return 0;
    }
    sh->chunk_base = st->n_chunks;
    sh->n_chunks = nc;
    st->n_chunks += nc;
    return 1;
}

static int mg_parse_gguf_shard(kont_mtl_store_t *st, uint32_t si, int parse_meta) {
    kont_mg_shard_t *sh = &st->shards[si];
    kont_mtl_cur_t c = { (const uint8_t *)sh->mmap_base, 0, sh->mmap_len, 0 };
    uint32_t magic = kont_cur_u32(&c), ver = kont_cur_u32(&c);
    uint64_t nt = kont_cur_u64(&c), nkv = kont_cur_u64(&c);
    if (c.err || magic != 0x46554747u || ver < 2u || nt == 0ULL) return 0;

    uint32_t alignment = 32u;
    char key[256], sbuf[512];
    for (uint64_t i = 0; i < nkv && !c.err; ++i) {
        kont_cur_str(&c, key, sizeof(key));
        uint32_t vt = kont_cur_u32(&c);
        if (strcmp(key, "general.alignment") == 0 && (vt == 4u || vt == 5u)) {
            alignment = kont_cur_u32(&c);
            if (!parse_meta) continue;
            kont_mg_meta_kv_t kv; memset(&kv, 0, sizeof(kv));
            kv.key = mg_strdup(key); kv.kind = KONT_MG_META_U32; kv.u32_val = alignment;
            if (kv.key) mg_meta_push(st, &kv);
            continue;
        }
        if (!parse_meta) { kont_cur_skip(&c, vt); continue; }
        /* Skip giant tokenizer vocabulary arrays; keep all compact model metadata. */
        if (strncmp(key, "tokenizer.ggml.tokens", 21) == 0 ||
            strncmp(key, "tokenizer.ggml.merges", 21) == 0 ||
            strncmp(key, "tokenizer.ggml.scores", 21) == 0 ||
            strncmp(key, "tokenizer.ggml.token_type", 25) == 0) {
            kont_cur_skip(&c, vt);
            continue;
        }
        if (vt == 4u || vt == 5u) {
            uint32_t v = kont_cur_u32(&c);
            kont_mg_meta_kv_t kv; memset(&kv, 0, sizeof(kv));
            kv.key = mg_strdup(key); kv.kind = KONT_MG_META_U32; kv.u32_val = v;
            if (kv.key) mg_meta_push(st, &kv);
        } else if (vt == 7u) {
            uint32_t v = kont_cur_u8(&c);
            kont_mg_meta_kv_t kv; memset(&kv, 0, sizeof(kv));
            kv.key = mg_strdup(key); kv.kind = KONT_MG_META_U32; kv.u32_val = v;
            if (kv.key) mg_meta_push(st, &kv);
        } else if (vt == 6u) {
            float v = kont_cur_f32(&c);
            kont_mg_meta_kv_t kv; memset(&kv, 0, sizeof(kv));
            kv.key = mg_strdup(key); kv.kind = KONT_MG_META_F32; kv.f32_val = v;
            if (kv.key) mg_meta_push(st, &kv);
        } else if (vt == 8u) {
            kont_cur_str(&c, sbuf, sizeof(sbuf));
            kont_mg_meta_kv_t kv; memset(&kv, 0, sizeof(kv));
            kv.key = mg_strdup(key); kv.kind = KONT_MG_META_STR; kv.str_val = mg_strdup(sbuf);
            if (kv.key && kv.str_val) mg_meta_push(st, &kv);
            else { free(kv.key); free(kv.str_val); }
        } else if (vt == 9u) {
            uint32_t et = kont_cur_u32(&c);
            uint64_t cnt = kont_cur_u64(&c);
            if ((et == 4u || et == 5u || et == 7u || et == 10u || et == 11u) && cnt > 0ULL && cnt <= 64ULL) {
                uint64_t *arr = (uint64_t *)calloc((size_t)cnt, sizeof(uint64_t));
                for (uint64_t j = 0; j < cnt && !c.err; ++j) {
                    uint64_t v = (et == 10u || et == 11u) ? kont_cur_u64(&c)
                               : (et == 7u) ? (uint64_t)kont_cur_u8(&c)
                               : (uint64_t)kont_cur_u32(&c);
                    if (arr) arr[j] = v;
                }
                if (arr) {
                    kont_mg_meta_kv_t kv; memset(&kv, 0, sizeof(kv));
                    kv.key = mg_strdup(key); kv.kind = KONT_MG_META_U64_ARR;
                    kv.u64_arr = arr; kv.u64_len = (uint32_t)cnt;
                    if (kv.key) mg_meta_push(st, &kv);
                    else { free(arr); }
                }
            } else if (et == 8u) {
                for (uint64_t j = 0; j < cnt && !c.err; ++j) kont_cur_str(&c, NULL, 0);
            } else {
                size_t sz = kont_cur_scalar_sz(et);
                if (!sz || cnt > (c.len - c.pos) / sz) { c.err = 1; break; }
                c.pos += (size_t)cnt * sz;
            }
        } else {
            kont_cur_skip(&c, vt);
        }
    }

    uint32_t start_t = st->n_tensors;
    for (uint64_t i = 0; i < nt && !c.err; ++i) {
        kont_cur_str(&c, key, sizeof(key));
        uint32_t nd = kont_cur_u32(&c);
        uint64_t dims[4] = { 1, 1, 1, 1 }, ne = 1;
        for (uint32_t d = 0; d < nd; ++d) {
            uint64_t v = kont_cur_u64(&c);
            if (d < 4u) dims[d] = v;
            ne *= v;
        }
        uint32_t tt = kont_cur_u32(&c);
        uint64_t off = kont_cur_u64(&c);
        kont_mg_tentry_t te; memset(&te, 0, sizeof(te));
        te.name = mg_strdup(key);
        te.shard = si;
        te.chunk = 0xFFFFFFFFu;
        te.abs_off = off;
        te.ggml_type = tt;
        te.n_dims = nd;
        memcpy(te.dims, dims, sizeof(dims));
        te.n_elems = ne;
        te.n_bytes = kont_mtl_tensor_bytes(tt, ne);
        if (te.name) mg_tensor_push(st, &te);
    }
    if (c.err) return 0;

    uint64_t mask = (uint64_t)(alignment > 0u ? alignment : 32u) - 1ULL;
    uint64_t data_off = ((uint64_t)c.pos + mask) & ~mask;
    for (uint32_t i = start_t; i < st->n_tensors; ++i) {
        st->tensors[i].abs_off += data_off;
    }
    return 1;
}

static int mg_open_shard_file(kont_mtl_store_t *st, const char *path, int parse_meta) {
    if (st->n_shards >= KONT_MG_MAX_SHARDS) return 0;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat sb;
    if (fstat(fd, &sb) != 0 || sb.st_size < 128) { close(fd); return 0; }
    void *mm = mmap(NULL, (size_t)sb.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (mm == MAP_FAILED) { close(fd); return 0; }
    uint32_t si = st->n_shards++;
    st->shards[si].fd = fd;
    st->shards[si].mmap_base = mm;
    st->shards[si].mmap_len = (size_t)sb.st_size;
    st->shards[si].chunk_base = 0u;
    st->shards[si].n_chunks = 0u;
    uint32_t t0 = st->n_tensors;
    if (!mg_parse_gguf_shard(st, si, parse_meta)) {
        munmap(mm, (size_t)sb.st_size);
        close(fd);
        st->n_shards--;
        return 0;
    }
    /* ADR-0160: Pure OS VM hint (zero model semantics) — suppress sequential
     * kernel read-ahead on multi-GiB sparse shards & >=512 MiB lookup tables
     * so random sparse accesses (e.g. n-gram embeddings) stop amplifying SSD page faults. */
    if ((uint64_t)sb.st_size >= (8ULL << 30)) {
#ifdef F_RDAHEAD
        (void)fcntl(fd, F_RDAHEAD, 0);
#endif
        long pgl = sysconf(_SC_PAGESIZE);
        uint64_t pg = (pgl > 0) ? (uint64_t)pgl : 16384ULL;
        uint64_t pmask = pg - 1ULL;
        for (uint32_t ti = t0; ti < st->n_tensors; ++ti) {
            const kont_mg_tentry_t *te = &st->tensors[ti];
            if (te->shard == si && te->n_bytes >= (512ULL << 20)) {
                uint64_t lo = te->abs_off & ~pmask;
                uint64_t hi = (te->abs_off + te->n_bytes + pmask) & ~pmask;
                if (hi > (uint64_t)sb.st_size) hi = (uint64_t)sb.st_size;
                if (hi > lo) (void)madvise((uint8_t *)mm + lo, (size_t)(hi - lo), MADV_RANDOM);
            }
        }
    }
    return 1;
}

kont_mtl_store_t *kont_mtl_store_open(const char *primary_gguf_path) {
    if (!primary_gguf_path) return NULL;
    @autoreleasepool {
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (!dev) return NULL;
        kont_mtl_store_t *st = (kont_mtl_store_t *)calloc(1u, sizeof(*st));
        if (!st) return NULL;
        st->dev = dev;
        for (uint32_t i = 0; i < KONT_MG_MAX_SHARDS; ++i) st->shards[i].fd = -1;

        if (!mg_open_shard_file(st, primary_gguf_path, 1)) {
            kont_mtl_store_close(st);
            return NULL;
        }
        /* Discover sibling shards if filename matches `-00001-of-NNNNN.gguf` */
        const char *tag = strstr(primary_gguf_path, "-00001-of-");
        if (tag) {
            unsigned int total = 0u;
            if (sscanf(tag + 10, "%5u.gguf", &total) == 1 && total >= 2u && total <= KONT_MG_MAX_SHARDS) {
                char spath[1024];
                size_t pre = (size_t)(tag - primary_gguf_path);
                if (pre + 32u < sizeof(spath)) {
                    memcpy(spath, primary_gguf_path, pre);
                    for (unsigned int k = 2u; k <= total; ++k) {
                        snprintf(spath + pre, sizeof(spath) - pre, "-%05u-of-%05u.gguf", k, total);
                        (void)mg_open_shard_file(st, spath, 0);
                    }
                }
            }
        }
        if (!mg_rebuild_tensor_ht(st)) { kont_mtl_store_close(st); return NULL; }
        /* Map primary shard (shard 0) zero-copy into Metal immediately. */
        if (!mg_map_shard_gpu_chunks(st, 0u)) { kont_mtl_store_close(st); return NULL; }
        return st;
    }
}

void kont_mtl_store_close(kont_mtl_store_t *st) {
    if (!st) return;
    @autoreleasepool {
        for (uint32_t i = 0; i < KONT_MG_MAX_CHUNKS; ++i) st->chunks[i] = nil;
        for (uint32_t i = 0; i < st->n_shards; ++i) {
            if (st->shards[i].mmap_base) munmap(st->shards[i].mmap_base, st->shards[i].mmap_len);
            if (st->shards[i].fd >= 0) close(st->shards[i].fd);
        }
        for (uint32_t i = 0; i < st->n_metas; ++i) {
            free(st->metas[i].key);
            free(st->metas[i].str_val);
            free(st->metas[i].u64_arr);
        }
        free(st->metas);
        for (uint32_t i = 0; i < st->n_tensors; ++i) free(st->tensors[i].name);
        free(st->tensors);
        free(st->ht_idx);
        st->dev = nil;
        free(st);
    }
}

const kont_mg_tentry_t *kont_mg_store_find_tensor(const kont_mtl_store_t *st, const char *name) {
    if (!st || !name || !st->ht_idx) return NULL;
    uint32_t mask = st->ht_mask;
    uint32_t idx = (uint32_t)mg_fnv1a_str(name) & mask;
    for (uint32_t p = 0; p <= mask; ++p) {
        uint32_t ti = st->ht_idx[idx];
        if (ti == 0xFFFFFFFFu) return NULL;
        if (strcmp(st->tensors[ti].name, name) == 0) return &st->tensors[ti];
        idx = (idx + 1u) & mask;
    }
    return NULL;
}

int kont_mg_store_ensure_gpu_tensor(kont_mtl_store_t *st, const char *name, kont_mg_wref_t *out) {
    const kont_mg_tentry_t *te = kont_mg_store_find_tensor(st, name);
    if (!te || !out) return 0;
    uint32_t si = te->shard;
    if (st->shards[si].n_chunks == 0u && !mg_map_shard_gpu_chunks(st, si)) return 0;
    kont_mg_shard_t *sh = &st->shards[si];
    uint32_t ci = 0u; uint64_t rel = 0ULL;
    if (!kont_mtl_find_chunk(sh->n_chunks,
                             &st->chunk_starts[sh->chunk_base],
                             &st->chunk_lens[sh->chunk_base],
                             te->abs_off, te->n_bytes, &ci, &rel)) {
        return 0;
    }
    out->chunk = sh->chunk_base + ci;
    out->off = rel;
    out->ggml_type = te->ggml_type;
    out->n_elems = te->n_elems;
    memcpy(out->dims, te->dims, sizeof(out->dims));
    return 1;
}

static const kont_mg_meta_kv_t *mg_find_meta(const kont_mtl_store_t *st, const char *key) {
    if (!st || !key) return NULL;
    for (uint32_t i = 0; i < st->n_metas; ++i) {
        if (strcmp(st->metas[i].key, key) == 0) return &st->metas[i];
    }
    return NULL;
}

int32_t kont_mtl_store_meta_str(const kont_mtl_store_t *st, const char *key,
                                char *out_buf, uint32_t out_cap) {
    const kont_mg_meta_kv_t *kv = mg_find_meta(st, key);
    if (!kv || kv->kind != KONT_MG_META_STR || !kv->str_val) return -1;
    size_t n = strlen(kv->str_val);
    if (out_buf && out_cap > 0u) {
        size_t cp = (n < (size_t)out_cap - 1u) ? n : ((size_t)out_cap - 1u);
        memcpy(out_buf, kv->str_val, cp);
        out_buf[cp] = '\0';
    }
    return (int32_t)n;
}

uint32_t kont_mtl_store_meta_u32(const kont_mtl_store_t *st, const char *key, uint32_t def) {
    const kont_mg_meta_kv_t *kv = mg_find_meta(st, key);
    if (!kv || kv->kind != KONT_MG_META_U32) return def;
    return kv->u32_val;
}

float kont_mtl_store_meta_f32(const kont_mtl_store_t *st, const char *key, float def) {
    const kont_mg_meta_kv_t *kv = mg_find_meta(st, key);
    if (!kv) return def;
    if (kv->kind == KONT_MG_META_F32) return kv->f32_val;
    if (kv->kind == KONT_MG_META_U32) return (float)kv->u32_val;
    return def;
}

int32_t kont_mtl_store_meta_u64_array(const kont_mtl_store_t *st, const char *key,
                                      uint64_t *out_vals, uint32_t max_vals) {
    const kont_mg_meta_kv_t *kv = mg_find_meta(st, key);
    if (!kv || kv->kind != KONT_MG_META_U64_ARR || !kv->u64_arr) return 0;
    uint32_t n = (kv->u64_len < max_vals) ? kv->u64_len : max_vals;
    if (out_vals && n > 0u) memcpy(out_vals, kv->u64_arr, (size_t)n * sizeof(uint64_t));
    return (int32_t)n;
}

int32_t kont_mtl_store_has_tensor(const kont_mtl_store_t *st, const char *name) {
    return kont_mg_store_find_tensor(st, name) != NULL ? 1 : 0;
}

int32_t kont_mtl_store_tensor_info(const kont_mtl_store_t *st, const char *name,
                                   uint64_t out_info_5[5]) {
    const kont_mg_tentry_t *te = kont_mg_store_find_tensor(st, name);
    if (!te) return 0;
    if (out_info_5) {
        out_info_5[0] = te->ggml_type;
        out_info_5[1] = te->dims[0];
        out_info_5[2] = te->dims[1];
        out_info_5[3] = te->dims[2];
        out_info_5[4] = te->n_elems;
    }
    return 1;
}

/* Generic host-side N-gram PLE dequant gather (IQ4_NL / BF16 / F16) */
static const int8_t kMgHostIq4Nl[16] = {
    -127, -104, -83, -65, -49, -35, -22, -10,
       1,   13,  25,  38,  53,  69,  89, 113
};

static inline float mg_host_f16_to_f32(uint16_t h) {
    __fp16 v; memcpy(&v, &h, 2); return (float)v;
}

void kont_mg_ple_gather_host(const kont_mg_ple_host_t *ple, int32_t tok, float *dst) {
    if (!ple || !ple->active || !ple->base || !dst) return;
    uint32_t H = ple->n_heads * ple->head_dim;
    if (ple->vocab_rows == 0ULL) { memset(dst, 0, (size_t)H * sizeof(float)); return; }
    int64_t s0 = (tok < 0) ? (int64_t)ple->eos_id : (int64_t)tok;
    int64_t s1 = (ple->x_tm1 < 0 || ple->x_tm1 == ple->eos_id) ? (int64_t)ple->eos_id : ple->x_tm1;
    int64_t s2 = (s1 == ple->eos_id || ple->x_tm2 < 0 || ple->x_tm2 == ple->eos_id) ? (int64_t)ple->eos_id : ple->x_tm2;
    uint64_t mix2 = ((uint64_t)s0 * ple->multipliers[0]) ^ ((uint64_t)s1 * ple->multipliers[1]);
    uint64_t mix3 = mix2 ^ ((uint64_t)s2 * ple->multipliers[2]);
    uint32_t half_h = ple->n_heads >> 1u;
    for (uint32_t h = 0u; h < ple->n_heads; ++h) {
        uint64_t m = (h < half_h) ? mix2 : mix3;
        uint64_t hsz = ple->head_vocab_sizes[h];
        uint64_t r = (hsz > 0ULL) ? ((m % hsz) + ple->head_offsets[h]) : 0ULL;
        if (r >= ple->vocab_rows) r %= ple->vocab_rows;
        const uint8_t *rp = ple->base + r * ple->row_bytes;
        float *out = dst + h * ple->head_dim;
        if (ple->ggml_type == 20u) {
            uint32_t nb = ple->head_dim >> 5u;
            for (uint32_t b = 0u; b < nb; ++b) {
                const uint8_t *bp = rp + b * 18u;
                float d = mg_host_f16_to_f32((uint16_t)bp[0] | ((uint16_t)bp[1] << 8));
                const uint8_t *qs = bp + 2;
                float *ob = out + b * 32u;
                for (uint32_t j = 0u; j < 16u; ++j) {
                    uint8_t q = qs[j];
                    ob[j]       = d * (float)kMgHostIq4Nl[q & 0xFu];
                    ob[j + 16u] = d * (float)kMgHostIq4Nl[q >> 4u];
                }
            }
        } else if (ple->ggml_type == 30u) {
            for (uint32_t j = 0u; j < ple->head_dim; ++j) {
                uint32_t u = ((uint32_t)rp[2u * j] | ((uint32_t)rp[2u * j + 1u] << 8)) << 16;
                float fv; memcpy(&fv, &u, 4); out[j] = fv;
            }
        } else {
            for (uint32_t j = 0u; j < ple->head_dim; ++j) {
                out[j] = mg_host_f16_to_f32((uint16_t)rp[2u * j] | ((uint16_t)rp[2u * j + 1u] << 8));
            }
        }
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
