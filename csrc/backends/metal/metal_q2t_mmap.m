/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Wave B3-A: Zero-Copy Single-Buffer File-Backed `.q2t` `mmap` Sidecar Cache
 * (`KQ2T0001`, `weight_mem_mode = 3` / `KONTINUUM_WEIGHT_MEM=q2t-mmap`).
 *
 * Eliminates anonymous Q2T weight RAM (`0 B` anonymous weight allocations) AND
 * avoids double-caching raw `.gguf` PTQ1_0 pages alongside `.q2t` pages:
 *   - One-time atomic GPU build streams every `PTQ1_0` tensor through a bounded
 *     `<= 32.5 MiB` Metal staging pair (`F_NOCACHE` + `MADV_DONTNEED`), `fsync`s,
 *     and atomically `rename()`s into `<source_path>.q2t.v1.cache` (or
 *     `KONTINUUM_Q2T_CACHE_PATH` / `KONTINUUM_Q2T_CACHE_DIR`).
 *   - Subsequent loads open `O_RDONLY`, strictly validate header/source/directory
 *     FNV-64 integrity + 4096B alignment + non-overlapping bounds (fail-closed),
 *     `mmap(PROT_READ, MAP_SHARED)` once, wrap via single `newBufferWithBytesNoCopy`,
 *     and register `(orig_buf, orig_off) -> (q2t_mmap_buf, q2t_off)` entries!
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "kont_dag_desc.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define KONT_Q2T_SIDECAR_MAGIC    0x313030305432514BULL /* "KQ2T0001" LE */
#define KONT_Q2T_SIDECAR_VERSION  1u
#define KONT_Q2T_SIDECAR_ALIGN    4096ULL
#define KONT_Q2T_MMAP_CHUNK_BLKS  524288u /* 14.68 MB in + 17.83 MB out = 32.51 MB peak */

typedef struct {
    uint64_t magic;
    uint32_t version;
    uint32_t tensor_count;
    uint64_t source_size;
    uint64_t source_fnv64;
    uint64_t data_offset;
    uint64_t total_file_bytes;
    uint64_t directory_fnv64;
    uint64_t header_fnv64;
} kont_q2t_sidecar_hdr_t;

typedef struct {
    uint64_t src_offset;
    uint64_t q2t_offset;
    uint64_t q2t_bytes;
    uint32_t rows;
    uint32_t cols;
} kont_q2t_sidecar_entry_t;

typedef struct {
    uint32_t n_blks_total;
    uint32_t blk_offset;
    uint32_t chunk_blks;
} q2t_mmap_repack_params_t;

typedef struct {
    id<MTLBuffer>  orig_buf;
    uint64_t       orig_off;
    const void    *raw_ptr;
    size_t         raw_bytes;
    uint32_t       rows;
    uint32_t       cols;
    uint64_t       q2t_bytes;
} q2t_mmap_item_t;

typedef struct {
    q2t_mmap_item_t *items;
    uint32_t         count;
    uint32_t         cap;
    int              oom;
} q2t_mmap_plan_t;

static inline uint64_t q2t_align_up(uint64_t v, uint64_t align) {
    return (v + align - 1ULL) & ~(align - 1ULL);
}

static uint64_t q2t_fnv64_update(uint64_t h, const void *data, size_t len) {
    const uint8_t *p = (const uint8_t *)data;
    for (size_t i = 0u; i < len; ++i) {
        h ^= (uint64_t)p[i];
        h *= 1099511628211ULL;
    }
    return h;
}

static uint64_t q2t_fnv64(const void *data, size_t len) {
    return q2t_fnv64_update(14695981039346656037ULL, data, len);
}

static void q2t_plan_destroy(q2t_mmap_plan_t *p) {
    if (!p) return;
    if (p->items) {
        for (uint32_t i = 0u; i < p->count; ++i) p->items[i].orig_buf = nil;
        free(p->items);
        p->items = NULL;
    }
    p->count = 0u;
    p->cap = 0u;
}

static void q2t_plan_add(q2t_mmap_plan_t *p, id<MTLBuffer> orig_buf, uint64_t orig_off,
                         const kont_weight_tensor_t *wt, kont_dtype_t dt,
                         uint32_t rows, uint32_t cols) {
    if (!p || p->oom || !orig_buf || dt != KONT_DTYPE_PTQ1_0 ||
        !wt || !wt->data || rows == 0u || cols == 0u || (cols & 127u) != 0u) return;
    const uint64_t n_blks = (uint64_t)rows * (uint64_t)(cols >> 7u);
    if (n_blks == 0ULL || n_blks > 0x1FFFFFFFULL) return;
    const size_t need_raw = (size_t)n_blks * 28u;
    if (wt->byte_len < need_raw) return;

    const void *key = (__bridge const void *)orig_buf;
    for (uint32_t i = 0u; i < p->count; ++i) {
        if ((__bridge const void *)p->items[i].orig_buf == key &&
            p->items[i].orig_off == orig_off) {
            return;
        }
    }
    if (p->count == p->cap) {
        uint32_t ncap = p->cap ? (p->cap * 2u) : 256u;
        q2t_mmap_item_t *ni = (q2t_mmap_item_t *)calloc(ncap, sizeof(q2t_mmap_item_t));
        if (!ni) { p->oom = 1; return; }
        for (uint32_t i = 0u; i < p->count; ++i) {
            ni[i] = p->items[i];
            p->items[i].orig_buf = nil;
        }
        free(p->items);
        p->items = ni;
        p->cap = ncap;
    }
    q2t_mmap_item_t *it = &p->items[p->count++];
    it->orig_buf  = orig_buf;
    it->orig_off  = orig_off;
    it->raw_ptr   = wt->data;
    it->raw_bytes = need_raw;
    it->rows      = rows;
    it->cols      = cols;
    it->q2t_bytes = n_blks * 34ULL;
}

static void q2t_plan_ssm_cb(void *user, id<MTLBuffer> orig, uint64_t orig_off,
                            const kont_weight_tensor_t *wt, kont_dtype_t dt,
                            uint32_t N, uint32_t K) {
    q2t_plan_add((q2t_mmap_plan_t *)user, orig, orig_off, wt, dt, N, K);
}

static uint64_t q2t_source_fingerprint(const kont_model_t *m, const q2t_mmap_plan_t *plan,
                                       uint64_t *size_out) {
    uint64_t h = 14695981039346656037ULL;
    if (m && m->mmap_base && m->mmap_size > 0u) {
        uint64_t sz = (uint64_t)m->mmap_size;
        *size_out = sz;
        h = q2t_fnv64_update(h, &sz, sizeof(sz));
        size_t head_n = (m->mmap_size < 65536u) ? m->mmap_size : 65536u;
        h = q2t_fnv64_update(h, m->mmap_base, head_n);
        if (m->mmap_size > head_n) {
            size_t tail_n = (m->mmap_size - head_n < 65536u) ? (m->mmap_size - head_n) : 65536u;
            h = q2t_fnv64_update(h, (const uint8_t *)m->mmap_base + (m->mmap_size - tail_n), tail_n);
        }
        return h;
    }
    uint64_t tot = 0ULL;
    for (uint32_t i = 0u; i < plan->count; ++i) {
        tot += (uint64_t)plan->items[i].raw_bytes;
        size_t sn = (plan->items[i].raw_bytes < 256u) ? plan->items[i].raw_bytes : 256u;
        h = q2t_fnv64_update(h, plan->items[i].raw_ptr, sn);
    }
    *size_out = tot;
    return q2t_fnv64_update(h, &tot, sizeof(tot));
}

static char g_q2t_explicit_cache_path[1024] = {0};
static char g_q2t_explicit_cache_dir[1024]  = {0};

void kont_metal_q2t_set_cache_paths(const char *explicit_path, const char *cache_dir) {
    if (explicit_path && explicit_path[0]) {
        snprintf(g_q2t_explicit_cache_path, sizeof(g_q2t_explicit_cache_path), "%s", explicit_path);
    } else {
        g_q2t_explicit_cache_path[0] = '\0';
    }
    if (cache_dir && cache_dir[0]) {
        snprintf(g_q2t_explicit_cache_dir, sizeof(g_q2t_explicit_cache_dir), "%s", cache_dir);
    } else {
        g_q2t_explicit_cache_dir[0] = '\0';
    }
}

static int q2t_resolve_cache_path(const kont_model_t *m, char *out, size_t cap) {
    if (g_q2t_explicit_cache_path[0]) {
        int n = snprintf(out, cap, "%s", g_q2t_explicit_cache_path);
        return (n > 0 && (size_t)n < cap) ? 1 : 0;
    }
    if (!m || !m->source_path || !m->source_path[0]) return 0;
    if (g_q2t_explicit_cache_dir[0]) {
        const char *slash = strrchr(m->source_path, '/');
        const char *base = slash ? (slash + 1) : m->source_path;
        if (!base[0]) return 0;
        int n = snprintf(out, cap, "%s/%s.q2t.v1.cache", g_q2t_explicit_cache_dir, base);
        return (n > 0 && (size_t)n < cap) ? 1 : 0;
    }
    int n = snprintf(out, cap, "%s.q2t.v1.cache", m->source_path);
    return (n > 0 && (size_t)n < cap) ? 1 : 0;
}

static int q2t_pwrite_all(int fd, const void *buf, size_t len, uint64_t off) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t done = 0u;
    while (done < len) {
        ssize_t w = pwrite(fd, p + done, len - done, (off_t)(off + done));
        if (w < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        if (w == 0) return 0;
        done += (size_t)w;
    }
    return 1;
}

static void q2t_mmap_drop_src_pages(const kont_model_t *m, const void *ptr, size_t len) {
    if (!m || !m->mmap_base || m->mmap_size == 0u || !ptr || len == 0u) return;
    const uintptr_t base = (uintptr_t)m->mmap_base;
    const uintptr_t end  = base + (uintptr_t)m->mmap_size;
    const uintptr_t p    = (uintptr_t)ptr;
    const size_t psz = (size_t)sysconf(_SC_PAGESIZE);
    if (p >= base && p + len <= end && psz >= 4096u) {
        uintptr_t a = (p + psz - 1u) & ~(psz - 1u);
        uintptr_t e = (p + len) & ~(psz - 1u);
        if (e > a) (void)madvise((void *)a, (size_t)(e - a), MADV_DONTNEED);
    }
}

static int q2t_sidecar_build_layout(const kont_model_t *m, const q2t_mmap_plan_t *plan,
                                    kont_q2t_sidecar_hdr_t *hdr, kont_q2t_sidecar_entry_t *dir) {
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz < 4096u) page_sz = 4096u;
    uint64_t src_size = 0ULL;
    uint64_t src_fnv  = q2t_source_fingerprint(m, plan, &src_size);
    uint64_t dir_bytes = (uint64_t)plan->count * (uint64_t)sizeof(kont_q2t_sidecar_entry_t);
    uint64_t data_off  = q2t_align_up((uint64_t)sizeof(kont_q2t_sidecar_hdr_t) + dir_bytes,
                                      KONT_Q2T_SIDECAR_ALIGN);
    uint64_t cur = data_off;
    for (uint32_t i = 0u; i < plan->count; ++i) {
        dir[i].src_offset = plan->items[i].orig_off;
        dir[i].q2t_offset = cur;
        dir[i].q2t_bytes  = plan->items[i].q2t_bytes;
        dir[i].rows       = plan->items[i].rows;
        dir[i].cols       = plan->items[i].cols;
        cur = q2t_align_up(cur + plan->items[i].q2t_bytes, KONT_Q2T_SIDECAR_ALIGN);
    }
    uint64_t total_b = q2t_align_up(cur, (uint64_t)page_sz);
    memset(hdr, 0, sizeof(*hdr));
    hdr->magic            = KONT_Q2T_SIDECAR_MAGIC;
    hdr->version          = KONT_Q2T_SIDECAR_VERSION;
    hdr->tensor_count     = plan->count;
    hdr->source_size      = src_size;
    hdr->source_fnv64     = src_fnv;
    hdr->data_offset      = data_off;
    hdr->total_file_bytes = total_b;
    hdr->directory_fnv64  = q2t_fnv64(dir, (size_t)dir_bytes);
    hdr->header_fnv64     = q2t_fnv64(hdr, sizeof(*hdr) - sizeof(uint64_t));
    return 1;
}

/* Fail-closed structural + integrity verification of a mapped `.q2t` sidecar file. */
static int q2t_sidecar_validate_mapped(const void *base, size_t fsize,
                                       const kont_q2t_sidecar_hdr_t *exp_hdr,
                                       const kont_q2t_sidecar_entry_t *exp_dir) {
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz < 4096u) page_sz = 4096u;
    if (!base || fsize < sizeof(kont_q2t_sidecar_hdr_t) || (fsize & (page_sz - 1u)) != 0u) return 0;
    const kont_q2t_sidecar_hdr_t *h = (const kont_q2t_sidecar_hdr_t *)base;
    if (h->magic != KONT_Q2T_SIDECAR_MAGIC || h->version != KONT_Q2T_SIDECAR_VERSION) return 0;
    if (q2t_fnv64(h, sizeof(*h) - sizeof(uint64_t)) != h->header_fnv64) return 0;
    if ((uint64_t)fsize != h->total_file_bytes ||
        h->tensor_count != exp_hdr->tensor_count ||
        h->source_size != exp_hdr->source_size ||
        h->source_fnv64 != exp_hdr->source_fnv64 ||
        h->data_offset != exp_hdr->data_offset ||
        h->total_file_bytes != exp_hdr->total_file_bytes ||
        h->directory_fnv64 != exp_hdr->directory_fnv64) {
        return 0;
    }
    size_t dir_bytes = (size_t)h->tensor_count * sizeof(kont_q2t_sidecar_entry_t);
    if (sizeof(*h) + dir_bytes > h->data_offset || h->data_offset > fsize) return 0;
    const kont_q2t_sidecar_entry_t *d =
        (const kont_q2t_sidecar_entry_t *)((const uint8_t *)base + sizeof(*h));
    if (q2t_fnv64(d, dir_bytes) != h->directory_fnv64) return 0;

    uint64_t prev_end = h->data_offset;
    for (uint32_t i = 0u; i < h->tensor_count; ++i) {
        if (d[i].src_offset != exp_dir[i].src_offset ||
            d[i].q2t_offset != exp_dir[i].q2t_offset ||
            d[i].q2t_bytes  != exp_dir[i].q2t_bytes  ||
            d[i].rows       != exp_dir[i].rows       ||
            d[i].cols       != exp_dir[i].cols) {
            return 0;
        }
        if ((d[i].q2t_offset & (KONT_Q2T_SIDECAR_ALIGN - 1ULL)) != 0ULL ||
            d[i].q2t_offset < prev_end ||
            d[i].q2t_bytes > h->total_file_bytes - d[i].q2t_offset) {
            return 0;
        }
        prev_end = d[i].q2t_offset + d[i].q2t_bytes;
    }
    return 1;
}

static int q2t_sidecar_build_atomic(id<MTLDevice> dev, kont_metal_runtime_t *rt,
                                    const char *cache_path, const kont_model_t *m,
                                    const q2t_mmap_plan_t *plan,
                                    const kont_q2t_sidecar_hdr_t *hdr,
                                    const kont_q2t_sidecar_entry_t *dir) {
    char tmp_path[PATH_MAX];
    int tn = snprintf(tmp_path, sizeof(tmp_path), "%s.tmp.%ld", cache_path, (long)getpid());
    if (tn <= 0 || (size_t)tn >= sizeof(tmp_path)) return 0;

    int fd = open(tmp_path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return 0;
#ifdef F_NOCACHE
    (void)fcntl(fd, F_NOCACHE, 1);
#endif
    if (ftruncate(fd, (off_t)hdr->total_file_bytes) != 0) {
        close(fd);
        unlink(tmp_path);
        return 0;
    }

    uint32_t max_chunk = 0u;
    for (uint32_t i = 0u; i < plan->count; ++i) {
        uint32_t nb = (uint32_t)((uint64_t)plan->items[i].rows * (uint64_t)(plan->items[i].cols >> 7u));
        if (nb > KONT_Q2T_MMAP_CHUNK_BLKS) nb = KONT_Q2T_MMAP_CHUNK_BLKS;
        if (nb > max_chunk) max_chunk = nb;
    }
    if (max_chunk == 0u) { close(fd); unlink(tmp_path); return 0; }

    int ok = 1;
    @autoreleasepool {
        id<MTLBuffer> stage_in  = [dev newBufferWithLength:(size_t)max_chunk * 28u options:MTLResourceStorageModeShared];
        id<MTLBuffer> stage_out = [dev newBufferWithLength:(size_t)max_chunk * 34u options:MTLResourceStorageModeShared];
        if (!stage_in || !stage_out) { ok = 0; }

        for (uint32_t i = 0u; ok && i < plan->count; ++i) {
            const q2t_mmap_item_t *it = &plan->items[i];
            const uint32_t n_blks = (uint32_t)((uint64_t)it->rows * (uint64_t)(it->cols >> 7u));
            const uint8_t *src = (const uint8_t *)it->raw_ptr;
            const uint64_t base_off = dir[i].q2t_offset;
            const uint64_t sc_base  = base_off + (uint64_t)n_blks * 32ULL;

            for (uint32_t blk_off = 0u; ok && blk_off < n_blks; ) {
                uint32_t chunk = n_blks - blk_off;
                if (chunk > KONT_Q2T_MMAP_CHUNK_BLKS) chunk = KONT_Q2T_MMAP_CHUNK_BLKS;
                size_t in_b = (size_t)chunk * 28u;
                memcpy(stage_in.contents, src + (size_t)blk_off * 28u, in_b);

                id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
                if (!cb || !enc) { ok = 0; break; }
                q2t_mmap_repack_params_t rp = { chunk, 0u, chunk };
                [enc setComputePipelineState:rt->pso_ptq1_to_q2t_repack];
                [enc setBuffer:stage_in  offset:0 atIndex:0];
                [enc setBuffer:stage_out offset:0 atIndex:1];
                [enc setBytes:&rp length:sizeof(rp) atIndex:2];
                uint64_t total_words = (uint64_t)chunk * 8ULL;
                [enc dispatchThreadgroups:MTLSizeMake((NSUInteger)((total_words + 255ULL) / 256ULL), 1, 1)
                    threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [enc endEncoding];
                [cb commit];
                [cb waitUntilCompleted];
                if (cb.status == MTLCommandBufferStatusError) { ok = 0; break; }

                const uint8_t *out_p = (const uint8_t *)stage_out.contents;
                if (!q2t_pwrite_all(fd, out_p, (size_t)chunk * 32u, base_off + (uint64_t)blk_off * 32ULL) ||
                    !q2t_pwrite_all(fd, out_p + (size_t)chunk * 32u, (size_t)chunk * 2u,
                                    sc_base + (uint64_t)blk_off * 2ULL)) {
                    ok = 0;
                    break;
                }
                q2t_mmap_drop_src_pages(m, src + (size_t)blk_off * 28u, in_b);
                blk_off += chunk;
            }
        }
        stage_in = nil;
        stage_out = nil;
    }

    if (ok) {
        size_t dir_b = (size_t)plan->count * sizeof(kont_q2t_sidecar_entry_t);
        if (!q2t_pwrite_all(fd, hdr, sizeof(*hdr), 0ULL) ||
            !q2t_pwrite_all(fd, dir, dir_b, (uint64_t)sizeof(*hdr)) ||
            fsync(fd) != 0) {
            ok = 0;
        }
    }
    if (close(fd) != 0) ok = 0;
    if (!ok || rename(tmp_path, cache_path) != 0) {
        unlink(tmp_path);
        return 0;
    }
    return 1;
}

static void *q2t_sidecar_try_open_mmap(const char *cache_path,
                                       const kont_q2t_sidecar_hdr_t *exp_hdr,
                                       const kont_q2t_sidecar_entry_t *exp_dir,
                                       size_t *size_out) {
    *size_out = 0u;
    int fd = open(cache_path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0 || (uint64_t)st.st_size != exp_hdr->total_file_bytes) {
        close(fd);
        return NULL;
    }
    size_t fsize = (size_t)st.st_size;
    void *mapped = mmap(NULL, fsize, PROT_READ, MAP_SHARED, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) return NULL;
    if (!q2t_sidecar_validate_mapped(mapped, fsize, exp_hdr, exp_dir)) {
        munmap(mapped, fsize);
        return NULL;
    }
    *size_out = fsize;
    return mapped;
}

int kont_metal_q2t_mmap_init(id<MTLDevice> dev, kont_metal_ctx_t *mc, const kont_model_t *m) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!dev || !mc || !m || !rt || !rt->ready || !rt->pso_ptq1_to_q2t_repack) return 0;

    char cache_path[PATH_MAX];
    if (!q2t_resolve_cache_path(m, cache_path, sizeof(cache_path))) return 0;

    q2t_mmap_plan_t plan;
    memset(&plan, 0, sizeof(plan));
    const uint32_t H = m->hidden_dim, KV = m->kv_dim, F = m->ffn_dim;
    const uint32_t q_dim = kont_model_q_dim(m);
    const uint32_t wq_rows = m->has_attn_q_gate ? (2u * q_dim) : q_dim;
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const kont_metal_layer_t   *ml = &mc->layers[l];
        const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
                            m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        const uint32_t wo_cols = is_ssm ? (m->ssm_n_heads * m->ssm_head_v_dim) : q_dim;
        if (!is_ssm && m->state_kind != (uint32_t)KONT_STATE_MLA_LATENT) {
            q2t_plan_add(&plan, ml->wq, ml->wq_off, &lw->wt_q, ml->wq_dt, wq_rows, H);
            q2t_plan_add(&plan, ml->wk, ml->wk_off, &lw->wt_k, ml->wk_dt, KV,      H);
            q2t_plan_add(&plan, ml->wv, ml->wv_off, &lw->wt_v, ml->wv_dt, KV,      H);
        }
        q2t_plan_add(&plan, ml->wo, ml->wo_off, &lw->wt_o, ml->wo_dt, H, wo_cols);
        if (m->n_routed_experts == 0u) {
            q2t_plan_add(&plan, ml->w_gate, ml->w_gate_off, &lw->wt_gate, ml->w_gate_dt, F, H);
            q2t_plan_add(&plan, ml->w_up,   ml->w_up_off,   &lw->wt_up,   ml->w_up_dt,   F, H);
            q2t_plan_add(&plan, ml->w_down, ml->w_down_off, &lw->wt_down, ml->w_down_dt, H, F);
        }
    }
    kont_metal_hybrid_ssm_for_each_ptq1_off(mc, &plan, q2t_plan_ssm_cb);
    if (mc->lm_head && mc->lm_head_dt == KONT_DTYPE_PTQ1_0) {
        const kont_weight_tensor_t *lm_wt = m->wt_lm_head.data ? &m->wt_lm_head : &m->wt_tok_embed;
        q2t_plan_add(&plan, mc->lm_head, mc->lm_head_off, lm_wt, mc->lm_head_dt, m->vocab_size, H);
    }

    if (plan.oom || plan.count == 0u) {
        q2t_plan_destroy(&plan);
        return 0;
    }

    kont_q2t_sidecar_hdr_t hdr;
    kont_q2t_sidecar_entry_t *dir = (kont_q2t_sidecar_entry_t *)calloc(plan.count, sizeof(*dir));
    if (!dir) { q2t_plan_destroy(&plan); return 0; }
    q2t_sidecar_build_layout(m, &plan, &hdr, dir);

    if (hdr.total_file_bytes > (uint64_t)[dev maxBufferLength]) {
        free(dir);
        q2t_plan_destroy(&plan);
        return 0;
    }

    size_t mapped_sz = 0u;
    void *mapped = q2t_sidecar_try_open_mmap(cache_path, &hdr, dir, &mapped_sz);
    if (!mapped) {
        if (!q2t_sidecar_build_atomic(dev, rt, cache_path, m, &plan, &hdr, dir)) {
            free(dir);
            q2t_plan_destroy(&plan);
            return 0;
        }
        mapped = q2t_sidecar_try_open_mmap(cache_path, &hdr, dir, &mapped_sz);
        if (!mapped) {
            free(dir);
            q2t_plan_destroy(&plan);
            return 0;
        }
    }

    id<MTLBuffer> q2t_buf = [dev newBufferWithBytesNoCopy:mapped
                                                   length:mapped_sz
                                                  options:MTLResourceStorageModeShared
                                              deallocator:nil];
    if (!q2t_buf || !kont_metal_q2t_register_mmap_backing(mc, mapped, mapped_sz, q2t_buf)) {
        q2t_buf = nil;
        munmap(mapped, mapped_sz);
        free(dir);
        q2t_plan_destroy(&plan);
        return 0;
    }

    int reg_ok = 1;
    for (uint32_t i = 0u; reg_ok && i < plan.count; ++i) {
        if (!kont_metal_q2t_register_mmap_entry(mc, plan.items[i].orig_buf, plan.items[i].orig_off,
                                                q2t_buf, dir[i].q2t_offset,
                                                plan.items[i].rows, plan.items[i].cols)) {
            reg_ok = 0;
        }
    }
    if (reg_ok) {
        kont_metal_q2t_mark_repacked(mc);
        /* Drop clean raw `.gguf` PTQ1_0 pages so OS page cache holds ONLY `.q2t` + tiny non-PTQ1 tensors. */
        if (m->mmap_base && m->mmap_size > 0u) {
            q2t_mmap_drop_src_pages(m, m->mmap_base, m->mmap_size);
        }
    }

    free(dir);
    q2t_plan_destroy(&plan);
    return reg_ok ? 1 : 0;
}

static int32_t verify_b1_tglut_fast(void);

/* Self-verifier: sidecar atomic build + mmap NoCopy + offset lookup + fail-closed corruption tests. */
int32_t kont_metal_q2t_mmap_verify_sidecar(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt || !rt->ready || !rt->pso_ptq1_to_q2t_repack) return 0;

    @autoreleasepool {
        const uint32_t N = 137u, K = 256u, nb = 2u;
        const size_t ptq_bytes = (size_t)N * nb * 28u;
        const size_t src_off   = 12640u; /* non-page-aligned 32B offset matching real 27B GGUF */
        const size_t page_sz   = (size_t)sysconf(_SC_PAGESIZE);
        const size_t map_len   = (size_t)q2t_align_up((uint64_t)(src_off + ptq_bytes), (uint64_t)page_sz);
        void *fake_gguf = mmap(NULL, map_len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (fake_gguf == MAP_FAILED) return 0;

        uint8_t *wraw = (uint8_t *)fake_gguf + src_off;
        for (uint32_t blk = 0u; blk < N * nb; ++blk) {
            for (uint32_t j = 0u; j < 26u; ++j) wraw[blk * 28u + j] = (uint8_t)((blk * 37u + j * 13u + 5u) & 0xFFu);
            wraw[blk * 28u + 26u] = 0x00u; wraw[blk * 28u + 27u] = 0x34u; /* 0.25h */
        }

        id<MTLBuffer> orig_buf = [rt->device newBufferWithBytesNoCopy:fake_gguf
                                                               length:map_len
                                                              options:MTLResourceStorageModeShared
                                                          deallocator:nil];
        if (!orig_buf) { munmap(fake_gguf, map_len); return 0; }

        kont_model_t fake_m;
        memset(&fake_m, 0, sizeof(fake_m));
        fake_m.mmap_base = fake_gguf;
        fake_m.mmap_size = map_len;

        kont_weight_tensor_t wt;
        memset(&wt, 0, sizeof(wt));
        wt.data = wraw;
        wt.byte_len = ptq_bytes;
        wt.dtype = KONT_DTYPE_PTQ1_0;

        q2t_mmap_plan_t plan;
        memset(&plan, 0, sizeof(plan));
        q2t_plan_add(&plan, orig_buf, (uint64_t)src_off, &wt, KONT_DTYPE_PTQ1_0, N, K);

        kont_q2t_sidecar_hdr_t hdr;
        kont_q2t_sidecar_entry_t dir[1];
        q2t_sidecar_build_layout(&fake_m, &plan, &hdr, dir);

        char path[PATH_MAX];
        snprintf(path, sizeof(path), "/tmp/kont_q2t_sidecar_verify_%ld.cache", (long)getpid());
        unlink(path);

        int ok = q2t_sidecar_build_atomic(rt->device, rt, path, &fake_m, &plan, &hdr, dir);
        size_t msz = 0u;
        void *mapped = ok ? q2t_sidecar_try_open_mmap(path, &hdr, dir, &msz) : NULL;
        if (!mapped || msz != (size_t)hdr.total_file_bytes) ok = 0;

        /* Verify negative fail-closed controls on corrupted copies of the header/directory! */
        if (ok) {
            void *bad = malloc(msz);
            if (!bad) {
                ok = 0;
            } else {
                memcpy(bad, mapped, msz);
                /* Mutant 1: flip 1 bit in magic -> MUST fail closed. */
                ((uint8_t *)bad)[0] ^= 0x01u;
                if (q2t_sidecar_validate_mapped(bad, msz, &hdr, dir) != 0) ok = 0;
                memcpy(bad, mapped, msz);
                /* Mutant 2: flip 1 bit in directory_fnv64 -> MUST fail closed. */
                ((kont_q2t_sidecar_hdr_t *)bad)->directory_fnv64 ^= 1ULL;
                if (q2t_sidecar_validate_mapped(bad, msz, &hdr, dir) != 0) ok = 0;
                memcpy(bad, mapped, msz);
                /* Mutant 3: truncated file size -> MUST fail closed. */
                if (q2t_sidecar_validate_mapped(bad, msz - page_sz, &hdr, dir) != 0) ok = 0;
                memcpy(bad, mapped, msz);
                /* Mutant 4: mismatched source GGUF fingerprint -> MUST fail closed. */
                kont_q2t_sidecar_hdr_t alt_hdr = hdr;
                alt_hdr.source_fnv64 ^= 0x8000000000000000ULL;
                if (q2t_sidecar_validate_mapped(bad, msz, &alt_hdr, dir) != 0) ok = 0;
                free(bad);
            }
        }

        /* Verify GPU execution from mapped NoCopy sidecar at non-zero offset (4096B)! */
        if (ok) {
            id<MTLBuffer> q2t_buf = [rt->device newBufferWithBytesNoCopy:mapped
                                                                  length:msz
                                                                 options:MTLResourceStorageModeShared
                                                             deallocator:nil];
            kont_metal_ctx_t *mc = (kont_metal_ctx_t *)calloc(1u, sizeof(kont_metal_ctx_t));
            id<MTLBuffer> bufA = [rt->device newBufferWithLength:(size_t)13u * K * sizeof(float) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufAf16 = [rt->device newBufferWithLength:(size_t)16u * K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufC1 = [rt->device newBufferWithLength:(size_t)13u * N * sizeof(float) options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufC2 = [rt->device newBufferWithLength:(size_t)13u * N * sizeof(float) options:MTLResourceStorageModeShared];
            if (!q2t_buf || !mc || !bufA || !bufAf16 || !bufC1 || !bufC2 ||
                !kont_metal_q2t_register_mmap_backing(mc, mapped, msz, q2t_buf) ||
                !kont_metal_q2t_register_mmap_entry(mc, orig_buf, (uint64_t)src_off, q2t_buf, dir[0].q2t_offset, N, K)) {
                ok = 0;
                if (mc && mc->q2t_ext) {
                    kont_metal_q2t_destroy(mc->q2t_ext);
                    mc->q2t_ext = NULL;
                    mapped = NULL;
                }
            } else {
                kont_metal_q2t_mark_repacked(mc);
                mc->buf_A_f16 = bufAf16;
                if (kont_metal_q2t_mmap_bytes(mc) != (uint64_t)msz) ok = 0;
                float *ap = (float *)bufA.contents;
                for (uint32_t i = 0u; i < 13u * K; ++i) ap[i] = sinf((float)i * 0.13f + 0.2f) * 0.5f;

                /* Audit0ULP B=1 vs B=13 row 0 literal memcmp == 0 through sidecar offset! */
                kont_dag_desc_init_default(&mc->active_dag, 1u);
                id<MTLCommandBuffer> cb0 = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> e0 = [cb0 computeCommandEncoder];
                if (!kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e0, bufA, 0, orig_buf, (uint64_t)src_off, bufC1, 1u,  N, K, 1) ||
                    !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e0, bufA, 0, orig_buf, (uint64_t)src_off, bufC2, 13u, N, K, 1)) {
                    ok = 0;
                }
                [e0 endEncoding]; [cb0 commit]; [cb0 waitUntilCompleted];
                if (ok && memcmp(bufC1.contents, bufC2.contents, N * sizeof(float)) != 0) ok = 0;

                /* FastCommodity 16x16_bk64_1sg (B=13) through sidecar offset matches Audit0ULP! */
                kont_dag_desc_init_default(&mc->active_dag, 0u);
                id<MTLCommandBuffer> cb1 = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> e1 = [cb1 computeCommandEncoder];
                if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e1, bufA, 0, orig_buf, (uint64_t)src_off, bufC1, 13u, N, K, 0)) {
                    ok = 0;
                }
                [e1 endEncoding]; [cb1 commit]; [cb1 waitUntilCompleted];
                if (ok) {
                    const float *r1 = (const float *)bufC1.contents, *r2 = (const float *)bufC2.contents;
                    for (uint32_t i = 0u; i < 13u * N; ++i) {
                        if (!(fabsf(r1[i] - r2[i]) < 5e-3f)) { ok = 0; break; }
                    }
                }
                mc->buf_A_f16 = nil;
                q2t_buf = nil;
                kont_metal_q2t_destroy(mc->q2t_ext); /* releases q2t_mmap_buf & munmaps mapped */
                mc->q2t_ext = NULL;
                mapped = NULL;
            }
            free(mc);
        }

        if (mapped) munmap(mapped, msz);
        unlink(path);
        q2t_plan_destroy(&plan);
        orig_buf = nil;
        munmap(fake_gguf, map_len);
        if (ok && !verify_b1_tglut_fast()) ok = 0;
        return ok ? 1 : 0;
    }
}

static int32_t verify_b1_tglut_fast(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt || !rt->ready || !rt->pso_q2t_gemv_b1_tglut_4sg_nr2 ||
        !rt->pso_q2t_gemv_b1_tglut_2sg_nr4 || !rt->pso_q2t_fused_swiglu_b1_tglut_4sg_nr4 ||
        !rt->pso_q2t_fused_multi_b1_tglut_4sg_nr2 || !rt->pso_ptq1_gemv_b1_tglut_4sg_nr2 ||
        !rt->pso_ptq1_fused_swiglu_b1_tglut_4sg_nr2 || !rt->pso_ptq1_fused_multi_b1_tglut_4sg_nr2 ||
        !rt->pso_q2t_gemm_bm4_tglut_4sg_nr2 || !rt->pso_q2t_fused_swiglu_bm4_tglut_4sg_nr1) {
        return 0;
    }
    @autoreleasepool {
        const uint32_t N = 273u, N8 = 272u, K = 256u, nb = 2u, sent = 16u, B_bm = 5u;
        const size_t ptq_b = (size_t)N * nb * 28u;
        const size_t q2t_b = (size_t)N * nb * 34u;
        id<MTLBuffer> bufA   = [rt->device newBufferWithLength:(size_t)B_bm * K * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufAf  = [rt->device newBufferWithLength:(size_t)B_bm * K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufP1  = [rt->device newBufferWithLength:ptq_b options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufP2  = [rt->device newBufferWithLength:ptq_b options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ1  = [rt->device newBufferWithLength:q2t_b options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ2  = [rt->device newBufferWithLength:q2t_b options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufRef = [rt->device newBufferWithLength:(size_t)(B_bm * N + sent) * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufOut = [rt->device newBufferWithLength:(size_t)(B_bm * N + sent) * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufO2  = [rt->device newBufferWithLength:(size_t)(B_bm * N + sent) * sizeof(float) options:MTLResourceStorageModeShared];
        if (!bufA || !bufAf || !bufP1 || !bufP2 || !bufQ1 || !bufQ2 || !bufRef || !bufOut || !bufO2) return 0;

        float *ap = (float *)bufA.contents;
        for (uint32_t b = 0u; b < B_bm; ++b) {
            for (uint32_t i = 0u; i < K; ++i) ap[b * K + i] = sinf((float)(b * K + i) * 0.19f + 0.4f) * 0.75f;
        }
        uint8_t *w1 = (uint8_t *)bufP1.contents, *w2 = (uint8_t *)bufP2.contents;
        for (uint32_t blk = 0u; blk < N * nb; ++blk) {
            for (uint32_t j = 0u; j < 26u; ++j) {
                w1[blk * 28u + j] = (uint8_t)((blk * 37u + j * 13u + 5u) & 0xFFu);
                w2[blk * 28u + j] = (uint8_t)((blk * 53u + j * 9u  + 1u) & 0xFFu);
            }
            w1[blk * 28u + 26u] = 0x00u; w1[blk * 28u + 27u] = 0x34u; /* 0.25 */
            w2[blk * 28u + 26u] = 0x00u; w2[blk * 28u + 27u] = 0x38u; /* 0.50 */
        }
        /* GPU repack P1->Q1, P2->Q2 */
        struct { uint32_t n_blks_total, blk_offset, chunk_blks; } rp = { N * nb, 0u, N * nb };
        id<MTLCommandBuffer> cb0 = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> e0 = [cb0 computeCommandEncoder];
        [e0 setComputePipelineState:rt->pso_ptq1_to_q2t_repack];
        [e0 setBuffer:bufP1 offset:0 atIndex:0]; [e0 setBuffer:bufQ1 offset:0 atIndex:1];
        [e0 setBytes:&rp length:sizeof(rp) atIndex:2];
        [e0 dispatchThreadgroups:MTLSizeMake((N * nb * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [e0 setBuffer:bufP2 offset:0 atIndex:0]; [e0 setBuffer:bufQ2 offset:0 atIndex:1];
        [e0 setBytes:&rp length:sizeof(rp) atIndex:2];
        [e0 dispatchThreadgroups:MTLSizeMake((N * nb * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [e0 endEncoding]; [cb0 commit]; [cb0 waitUntilCompleted];
        if (cb0.status == MTLCommandBufferStatusError) return 0;

        kont_metal_ctx_t *mc = (kont_metal_ctx_t *)calloc(1u, sizeof(kont_metal_ctx_t));
        if (!mc) return 0;
        mc->buf_A_f16 = bufAf;
        int ok = 1;
        uint32_t *ou = (uint32_t *)bufOut.contents, *o2u = (uint32_t *)bufO2.contents;
        const float *rf = (const float *)bufRef.contents, *of = (const float *)bufOut.contents, *o2f = (const float *)bufO2.contents;

        /* Part A: Q2T TG-LUT (GEMV 4SG_NR2, GEMV 2SG_NR4, Fused SwiGLU, Fused Multi) vs Audit0ULP */
        if (!kont_metal_q2t_register_mmap_entry(mc, bufP1, 0ULL, bufQ1, 0ULL, N, K) ||
            !kont_metal_q2t_register_mmap_entry(mc, bufP2, 0ULL, bufQ2, 0ULL, N, K)) {
            ok = 0;
        }
        if (ok) {
            kont_metal_q2t_mark_repacked(mc);
            /* 1. GEMV: Audit0ULP ref vs FastCommodity 4SG_NR2 + direct 2SG_NR4 + fail-closed Audit0ULP */
            for (uint32_t s = 0u; s < sent; ++s) ou[N + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 1u);
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            if (!kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufRef, 1u, N, K, 1)) ok = 0;
            /* Audit0ULP with fast_b1 bit force-injected MUST STILL stay bit-exact! */
            mc->active_dag.flags |= KONT_DAG_METAL_FAST_B1_DECODE;
            if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 1)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (ok && memcmp(bufRef.contents, bufOut.contents, N * sizeof(float)) != 0) ok = 0;

            kont_dag_desc_init_default(&mc->active_dag, 0u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            /* Also explicitly test 2SG_NR4 kernel on unaligned N=273 */
            struct { uint32_t B, N, K, nb; uint64_t sc_off_h; } qp = { 1u, N, K, nb, (uint64_t)N * nb * 16ULL };
            for (uint32_t s = 0u; s < sent; ++s) o2u[N + s] = 0xDEADBEEFu;
            [e setComputePipelineState:rt->pso_q2t_gemv_b1_tglut_2sg_nr4];
            [e setBuffer:bufAf offset:0 atIndex:0]; [e setBuffer:bufQ1 offset:0 atIndex:1];
            [e setBuffer:bufO2 offset:0 atIndex:2]; [e setBytes:&qp length:sizeof(qp) atIndex:3];
            [e dispatchThreadgroups:MTLSizeMake((N + 7u) / 8u, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) {
                if (ou[N + s] != 0xDEADBEEFu || o2u[N + s] != 0xDEADBEEFu) ok = 0;
            }
            for (uint32_t i = 0u; ok && i < N; ++i) {
                if (!(fabsf(rf[i] - of[i]) < 5e-3f) || !(fabsf(rf[i] - o2f[i]) < 5e-3f)) ok = 0;
            }

            /* 2. Q2T Fused SwiGLU FastCommodity vs Audit0ULP */
            for (uint32_t s = 0u; s < sent; ++s) ou[N + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 1u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufRef, 1u, N, K, 1)) ok = 0;
            kont_dag_desc_init_default(&mc->active_dag, 0u);
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N; ++i) if (!(fabsf(rf[i] - of[i]) < 1.5e-2f)) ok = 0;

            /* 2b. Wave B4-D Coalesced BM=4 TG-LUT: LITERAL B=1 == B=5 memcmp == 0 on GEMM & Fused SwiGLU! */
            for (uint32_t s = 0u; s < sent; ++s) o2u[B_bm * N + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 0u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            if (ok && !kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufO2, B_bm, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (o2u[B_bm * N + s] != 0xDEADBEEFu) ok = 0;
            if (ok && memcmp(bufOut.contents, bufO2.contents, N * sizeof(float)) != 0) ok = 0;

            for (uint32_t s = 0u; s < sent; ++s) o2u[B_bm * N + s] = 0xDEADBEEFu;
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufO2, B_bm, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (o2u[B_bm * N + s] != 0xDEADBEEFu) ok = 0;
            if (ok && memcmp(bufOut.contents, bufO2.contents, N * sizeof(float)) != 0) ok = 0;

            /* 3. Q2T Fused Multi (2 outs, N8=272; distinct Q2T repack for exact sc_off_h!) */
            id<MTLBuffer> bufQ1_8 = [rt->device newBufferWithLength:(size_t)N8 * nb * 34u options:MTLResourceStorageModeShared];
            id<MTLBuffer> bufQ2_8 = [rt->device newBufferWithLength:(size_t)N8 * nb * 34u options:MTLResourceStorageModeShared];
            if (!bufQ1_8 || !bufQ2_8) {
                ok = 0;
            } else {
                struct { uint32_t n_blks_total, blk_offset, chunk_blks; } rp8 = { N8 * nb, 0u, N8 * nb };
                cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
                [e setComputePipelineState:rt->pso_ptq1_to_q2t_repack];
                [e setBuffer:bufP1 offset:0 atIndex:0]; [e setBuffer:bufQ1_8 offset:0 atIndex:1];
                [e setBytes:&rp8 length:sizeof(rp8) atIndex:2];
                [e dispatchThreadgroups:MTLSizeMake((N8 * nb * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [e setBuffer:bufP2 offset:0 atIndex:0]; [e setBuffer:bufQ2_8 offset:0 atIndex:1];
                [e setBytes:&rp8 length:sizeof(rp8) atIndex:2];
                [e dispatchThreadgroups:MTLSizeMake((N8 * nb * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
                kont_metal_q2t_destroy(mc->q2t_ext); mc->q2t_ext = NULL;
                if (!kont_metal_q2t_register_mmap_entry(mc, bufP1, 0ULL, bufQ1_8, 0ULL, N8, K) ||
                    !kont_metal_q2t_register_mmap_entry(mc, bufP2, 0ULL, bufQ2_8, 0ULL, N8, K)) ok = 0;
                kont_metal_q2t_mark_repacked(mc);
            }
            id<MTLBuffer> ws2[2] = { bufP1, bufP2 }, cs_r[2] = { bufRef, bufO2 }, cs_f[2] = { bufOut, bufO2 };
            kont_dtype_t dts2[2] = { KONT_DTYPE_PTQ1_0, KONT_DTYPE_PTQ1_0 };
            uint32_t ns2[2] = { N8, N8 };
            for (uint32_t s = 0u; s < sent; ++s) ou[N8 + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 1u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, e, bufA, 2u, ws2, NULL, cs_r, dts2, ns2, 1u, K, 1)) ok = 0;
            kont_dag_desc_init_default(&mc->active_dag, 0u);
            if (ok && !kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, e, bufA, 2u, ws2, NULL, cs_f, dts2, ns2, 1u, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N8 + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N8; ++i) if (!(fabsf(rf[i] - of[i]) < 5e-3f)) ok = 0;
        }

        /* Part B: Raw PTQ1_0 (zero Q2T cache!) Direct 2.5 KB TG-LUT (GEMV, Fused SwiGLU, Fused Multi) */
        if (mc->q2t_ext) { kont_metal_q2t_destroy(mc->q2t_ext); mc->q2t_ext = NULL; }
        if (ok) {
            /* Ref from CPU exact PTQ1_0 dot on P1, P2 */
            float *ref_p1 = (float *)bufRef.contents;
            float row_w[256];
            for (uint32_t r = 0u; r < N; ++r) {
                kont_dequant_ptq1_0_row(w1 + (size_t)r * nb * 28u, row_w, K);
                float acc = 0.0f;
                for (uint32_t k = 0u; k < K; ++k) acc += row_w[k] * ap[k];
                ref_p1[r] = acc;
            }
            for (uint32_t s = 0u; s < sent; ++s) ou[N + s] = 0xDEADBEEFu;
            kont_dag_desc_init_default(&mc->active_dag, 0u);
            id<MTLCommandBuffer> cb = [rt->queue commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            if (!kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N; ++i) if (!(fabsf(ref_p1[i] - of[i]) < 1.5e-2f)) ok = 0;

            /* Raw PTQ1_0 Fused SwiGLU */
            for (uint32_t r = 0u; r < N; ++r) {
                kont_dequant_ptq1_0_row(w2 + (size_t)r * nb * 28u, row_w, K);
                float au = 0.0f;
                for (uint32_t k = 0u; k < K; ++k) au += row_w[k] * ap[k];
                float g = ref_p1[r];
                ref_p1[r] = (g / (1.0f + expf(-g))) * au;
            }
            for (uint32_t s = 0u; s < sent; ++s) ou[N + s] = 0xDEADBEEFu;
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufOut, 1u, N, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N; ++i) if (!(fabsf(ref_p1[i] - of[i]) < 1.5e-2f)) ok = 0;

            /* Raw PTQ1_0 Fused Multi (2 outs, N8=272) */
            for (uint32_t r = 0u; r < N8; ++r) {
                kont_dequant_ptq1_0_row(w1 + (size_t)r * nb * 28u, row_w, K);
                float ag = 0.0f;
                for (uint32_t k = 0u; k < K; ++k) ag += row_w[k] * ap[k];
                ref_p1[r] = ag;
            }
            id<MTLBuffer> ws2[2] = { bufP1, bufP2 }, cs_f[2] = { bufOut, bufO2 };
            kont_dtype_t dts2[2] = { KONT_DTYPE_PTQ1_0, KONT_DTYPE_PTQ1_0 };
            uint32_t ns2[2] = { N8, N8 };
            for (uint32_t s = 0u; s < sent; ++s) ou[N8 + s] = 0xDEADBEEFu;
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (ok && !kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, e, bufA, 2u, ws2, NULL, cs_f, dts2, ns2, 1u, K, 0)) ok = 0;
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            for (uint32_t s = 0u; ok && s < sent; ++s) if (ou[N8 + s] != 0xDEADBEEFu) ok = 0;
            for (uint32_t i = 0u; ok && i < N8; ++i) if (!(fabsf(ref_p1[i] - of[i]) < 5e-3f)) ok = 0;

            /* Fail-closed: Audit0ULP MUST reject raw PTQ1_0 TG-LUT (returns 0)! */
            kont_dag_desc_init_default(&mc->active_dag, 1u);
            cb = [rt->queue commandBuffer]; e = [cb computeCommandEncoder];
            if (kont_metal_q2t_encode_gemm_f16a_off(rt, mc, e, bufA, 0, bufP1, 0ULL, bufOut, 1u, N, K, 1) != 0 ||
                kont_metal_q2t_encode_fused_swiglu_off(rt, mc, e, bufA, bufP1, 0ULL, bufP2, 0ULL, bufOut, 1u, N, K, 1) != 0 ||
                kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, e, bufA, 2u, ws2, NULL, cs_f, dts2, ns2, 1u, K, 1) != 0) {
                ok = 0;
            }
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
        }
        mc->buf_A_f16 = nil;
        free(mc);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
