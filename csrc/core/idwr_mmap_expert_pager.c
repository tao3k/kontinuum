/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 22: Zero-Cache-Pollution Sparse-MoE `mmap` + `F_RDADVISE` + `F_NOCACHE`
 * Expert & Cold-PLE Loader (`csrc/core/idwr_mmap_expert_pager.c`, `REQ-IDWR-19`, `< 560L`):
 *   1. Instant `< 0.1 ms` Binary `.kidx` Sidecar Index (FNV-1a sealed, bypasses 11-15 MB
 *      GGUF KV/vocab metadata parsing on every warm open).
 *   2. True Darwin Kernel `fcntl(fd, F_RDADVISE)` Async NVMe DMA Pre-Staging for exact
 *      predicted `(layer, expert_id)` slices while Layer L-1 executes on GPU.
 *   3. Zero-Cache-Pollution `F_NOCACHE` `pread` Cold Expert Streaming into a single
 *      reusable 16 KiB-aligned 16 MiB Scratch Ring (0 B macOS Unified File Cache bloat).
 *   4. Zero-Cache-Pollution `F_NOCACHE` Single-Row `PLE` Lookup (`256 B` directly out of
 *      `11.52 GB` `per_layer_token_embd.weight`).
 */

#include "kont_idwr_head.h"
#include "kont_idwr_scheme_abi.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <mach/mach.h>
#include <mach/task_info.h>
#endif

enum {
    PAGER_STRATUM_SPINE         = 0u,
    PAGER_STRATUM_SPARSE_EXPERT = 1u,
    PAGER_STRATUM_COLD_PLE      = 2u
};

#define KIDX_MAGIC "KIDX0002"
#define PAGER_SCRATCH_RING_BYTES (16u * 1024u * 1024u)

enum {
    PAGER_ROLE_OTHER   = 0u,
    PAGER_ROLE_GATE    = 1u,
    PAGER_ROLE_UP      = 2u,
    PAGER_ROLE_DOWN    = 3u,
    PAGER_ROLE_GATE_UP = 4u
};

typedef struct {
    int32_t  layer_idx;
    uint32_t stratum;
    uint32_t n_experts;
    uint32_t role;
    uint32_t ggml_type;
    uint32_t dim0;
    uint32_t dim1;
    uint32_t reserved;
    uint64_t byte_off;
    uint64_t byte_len;
} pager_tensor_t;

typedef struct {
    char     magic[8];
    uint64_t file_bytes;
    int64_t  mtime_sec;
    uint64_t spine_bytes;
    uint64_t expert_bytes;
    uint64_t ple_bytes;
    uint32_t n_tensors;
    uint32_t n_expert_tensors;
    uint32_t max_experts_per_layer;
    uint32_t reserved;
    uint64_t tensors_fnv64;
} kidx_hdr_t;

struct kont_idwr_sparse_pager {
    int             fd;
    int             nocache_fd;
    uint8_t        *base;
    uint8_t        *scratch_ring;
    size_t          scratch_cap;
    size_t          file_bytes;
    size_t          page_size;
    uint64_t        spine_bytes;
    uint64_t        expert_bytes;
    uint64_t        ple_bytes;
    uint32_t        n_tensors;
    uint32_t        n_expert_tensors;
    uint32_t        max_experts_per_layer;
    uint32_t        hot_expert_cap_mb;
    uint32_t        ple_cap_mb;
    uint64_t        prefetch_bytes_total;
    uint64_t        evict_bytes_total;
    pager_tensor_t *tensors;
};

static double pager_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static uint64_t fnv64_bytes(const void *data, size_t len) {
    const uint8_t *p = (const uint8_t *)data;
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0u; i < len; ++i) {
        h = (h ^ (uint64_t)p[i]) * 1099511628211ULL;
    }
    return h;
}

uint64_t kont_idwr_process_phys_footprint_kb(void) {
#if defined(__APPLE__)
    task_vm_info_data_t vm;
    mach_msg_type_number_t cnt = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &cnt) == KERN_SUCCESS) {
        return (uint64_t)(vm.phys_footprint / 1024ULL);
    }
    struct mach_task_basic_info bi;
    mach_msg_type_number_t bcnt = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&bi, &bcnt) == KERN_SUCCESS) {
        return (uint64_t)(bi.resident_size / 1024ULL);
    }
#endif
    return 0ULL;
}

static int rd_u32(const uint8_t *b, size_t sz, size_t *pos, uint32_t *out) {
    if (*pos + 4u > sz) return 0;
    memcpy(out, b + *pos, 4u);
    *pos += 4u;
    return 1;
}

static int rd_u64(const uint8_t *b, size_t sz, size_t *pos, uint64_t *out) {
    if (*pos + 8u > sz) return 0;
    memcpy(out, b + *pos, 8u);
    *pos += 8u;
    return 1;
}

static int skip_gguf_val(const uint8_t *b, size_t sz, size_t *pos, uint32_t vt) {
    switch (vt) {
        case 0u: case 1u: case 7u:
            if (*pos + 1u > sz) return 0;
            *pos += 1u; return 1;
        case 2u: case 3u:
            if (*pos + 2u > sz) return 0;
            *pos += 2u; return 1;
        case 4u: case 5u: case 6u:
            if (*pos + 4u > sz) return 0;
            *pos += 4u; return 1;
        case 10u: case 11u: case 12u:
            if (*pos + 8u > sz) return 0;
            *pos += 8u; return 1;
        case 8u: {
            uint64_t sl = 0u;
            if (!rd_u64(b, sz, pos, &sl) || sl > sz - *pos) return 0;
            *pos += (size_t)sl; return 1;
        }
        case 9u: {
            uint32_t et = 0u; uint64_t cnt = 0u;
            if (!rd_u32(b, sz, pos, &et) || !rd_u64(b, sz, pos, &cnt)) return 0;
            if (et == 0u || et == 1u || et == 7u) { if (cnt > sz - *pos) return 0; *pos += (size_t)cnt; return 1; }
            if (et == 2u || et == 3u) { if (cnt > (sz - *pos) / 2u) return 0; *pos += (size_t)(cnt * 2u); return 1; }
            if (et == 4u || et == 5u || et == 6u) { if (cnt > (sz - *pos) / 4u) return 0; *pos += (size_t)(cnt * 4u); return 1; }
            if (et == 10u || et == 11u || et == 12u) { if (cnt > (sz - *pos) / 8u) return 0; *pos += (size_t)(cnt * 8u); return 1; }
            for (uint64_t i = 0u; i < cnt; ++i) { if (!skip_gguf_val(b, sz, pos, et)) return 0; }
            return 1;
        }
        default: return 0;
    }
}

typedef struct { uint32_t idx; uint64_t off; } off_pair_t;

static int cmp_off_pair(const void *a, const void *b) {
    uint64_t oa = ((const off_pair_t *)a)->off, ob = ((const off_pair_t *)b)->off;
    return (oa < ob) ? -1 : (oa > ob) ? 1 : 0;
}

static int32_t parse_blk_layer(const char *name) {
    if (strncmp(name, "blk.", 4u) != 0) return -1;
    const char *p = name + 4u;
    if (*p < '0' || *p > '9') return -1;
    int32_t v = 0;
    while (*p >= '0' && *p <= '9') { v = v * 10 + (*p - '0'); ++p; }
    return (*p == '.') ? v : -1;
}

static void pager_madvise_range(uint8_t *base, size_t file_bytes, size_t ps,
                                uint64_t off, uint64_t len, int advice) {
    if (!base || len == 0u || off >= (uint64_t)file_bytes) return;
    uint64_t end = off + len;
    if (end > (uint64_t)file_bytes) end = (uint64_t)file_bytes;
    uint64_t a_off = (off / (uint64_t)ps) * (uint64_t)ps;
    uint64_t a_end = ((end + (uint64_t)ps - 1u) / (uint64_t)ps) * (uint64_t)ps;
    if (a_end > (uint64_t)file_bytes) a_end = (uint64_t)file_bytes;
    if (a_end > a_off) (void)madvise(base + a_off, (size_t)(a_end - a_off), advice);
}

static void pager_attach_nocache_and_ring(kont_idwr_sparse_pager_t *pg, const char *gguf_path) {
    pg->nocache_fd = open(gguf_path, O_RDONLY);
#if defined(__APPLE__) && defined(F_NOCACHE)
    if (pg->nocache_fd >= 0) (void)fcntl(pg->nocache_fd, F_NOCACHE, 1);
#endif
    void *ring = NULL;
    if (posix_memalign(&ring, pg->page_size, PAGER_SCRATCH_RING_BYTES) == 0 && ring) {
        pg->scratch_ring = (uint8_t *)ring;
        pg->scratch_cap = PAGER_SCRATCH_RING_BYTES;
    }
}

static int pager_try_load_kidx(const char *kidx_path, uint64_t fsz, int64_t mtime_sec,
                               kont_idwr_sparse_pager_t *pg) {
    if (!kidx_path || !kidx_path[0]) return 0;
    int kfd = open(kidx_path, O_RDONLY);
    if (kfd < 0) return 0;
    kidx_hdr_t hdr;
    ssize_t nr = pread(kfd, &hdr, sizeof(hdr), 0);
    if (nr != (ssize_t)sizeof(hdr) || memcmp(hdr.magic, KIDX_MAGIC, 8u) != 0 ||
        hdr.file_bytes != fsz || hdr.mtime_sec != mtime_sec || hdr.n_tensors == 0u || hdr.n_tensors > 65536u) {
        close(kfd); return 0;
    }
    size_t tbytes = (size_t)hdr.n_tensors * sizeof(pager_tensor_t);
    pager_tensor_t *ts = (pager_tensor_t *)malloc(tbytes);
    if (!ts) { close(kfd); return 0; }
    ssize_t tr = pread(kfd, ts, tbytes, (off_t)sizeof(hdr));
    close(kfd);
    if (tr != (ssize_t)tbytes || fnv64_bytes(ts, tbytes) != hdr.tensors_fnv64) { free(ts); return 0; }
    pg->spine_bytes = hdr.spine_bytes; pg->expert_bytes = hdr.expert_bytes; pg->ple_bytes = hdr.ple_bytes;
    pg->n_tensors = hdr.n_tensors; pg->n_expert_tensors = hdr.n_expert_tensors;
    pg->max_experts_per_layer = hdr.max_experts_per_layer; pg->tensors = ts;
    return 1;
}

static void pager_save_kidx_atomic(const char *kidx_path, int64_t mtime_sec, const kont_idwr_sparse_pager_t *pg) {
    if (!kidx_path || !kidx_path[0] || !pg || !pg->tensors) return;
    char tmp[512];
    if (snprintf(tmp, sizeof(tmp), "%s.tmp", kidx_path) >= (int)sizeof(tmp)) return;
    int kfd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (kfd < 0) return;
    size_t tbytes = (size_t)pg->n_tensors * sizeof(pager_tensor_t);
    kidx_hdr_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    memcpy(hdr.magic, KIDX_MAGIC, 8u);
    hdr.file_bytes = (uint64_t)pg->file_bytes; hdr.mtime_sec = mtime_sec;
    hdr.spine_bytes = pg->spine_bytes; hdr.expert_bytes = pg->expert_bytes; hdr.ple_bytes = pg->ple_bytes;
    hdr.n_tensors = pg->n_tensors; hdr.n_expert_tensors = pg->n_expert_tensors;
    hdr.max_experts_per_layer = pg->max_experts_per_layer;
    hdr.tensors_fnv64 = fnv64_bytes(pg->tensors, tbytes);
    ssize_t w1 = write(kfd, &hdr, sizeof(hdr));
    ssize_t w2 = write(kfd, pg->tensors, tbytes);
    close(kfd);
    if (w1 == (ssize_t)sizeof(hdr) && w2 == (ssize_t)tbytes) (void)rename(tmp, kidx_path);
    else (void)unlink(tmp);
}

static kont_idwr_sparse_pager_t *pager_open_base(const char *gguf_path,
                                                 uint32_t hot_mb, uint32_t ple_mb,
                                                 int64_t *out_mtime) {
    if (!gguf_path) return NULL;
    int fd = open(gguf_path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 24) { close(fd); return NULL; }
    size_t fsz = (size_t)st.st_size;
    uint8_t *base = (uint8_t *)mmap(NULL, fsz, PROT_READ, MAP_PRIVATE, fd, 0);
    if (base == MAP_FAILED) { close(fd); return NULL; }
    kont_idwr_sparse_pager_t *pg = (kont_idwr_sparse_pager_t *)calloc(1u, sizeof(*pg));
    if (!pg) { munmap(base, fsz); close(fd); return NULL; }
    long ps = sysconf(_SC_PAGESIZE);
    pg->fd = fd; pg->nocache_fd = -1; pg->base = base; pg->file_bytes = fsz;
    pg->page_size = (ps > 0) ? (size_t)ps : 16384u;
    pg->hot_expert_cap_mb = hot_mb; pg->ple_cap_mb = ple_mb;
    if (out_mtime) *out_mtime = (int64_t)st.st_mtime;
    return pg;
}

kont_idwr_sparse_pager_t *kont_idwr_sparse_pager_open_cached(const char *gguf_path,
                                                             const char *kidx_path,
                                                             uint32_t hot_expert_cap_mb,
                                                             uint32_t ple_cap_mb,
                                                             double *out_open_us,
                                                             uint32_t *out_kidx_hit) {
    double t0 = pager_now_us();
    if (out_kidx_hit) *out_kidx_hit = 0u;
    int64_t mtime_sec = 0;
    kont_idwr_sparse_pager_t *pg = pager_open_base(gguf_path, hot_expert_cap_mb, ple_cap_mb, &mtime_sec);
    if (!pg) return NULL;
    uint8_t *base = pg->base;
    size_t fsz = pg->file_bytes;

    if (pager_try_load_kidx(kidx_path, (uint64_t)fsz, mtime_sec, pg)) {
        (void)madvise(base, fsz, MADV_RANDOM);
        pager_attach_nocache_and_ring(pg, gguf_path);
        if (out_kidx_hit) *out_kidx_hit = 1u;
        if (out_open_us) *out_open_us = pager_now_us() - t0;
        return pg;
    }

    if (memcmp(base, "GGUF", 4u) != 0) { kont_idwr_sparse_pager_close(pg); return NULL; }
    size_t pos = 4u;
    uint32_t ver = 0u;
    uint64_t nt = 0u, nkv = 0u;
    if (!rd_u32(base, fsz, &pos, &ver) || ver < 2u ||
        !rd_u64(base, fsz, &pos, &nt) || nt == 0u || nt > 65536u ||
        !rd_u64(base, fsz, &pos, &nkv)) {
        kont_idwr_sparse_pager_close(pg); return NULL;
    }
    for (uint64_t i = 0u; i < nkv; ++i) {
        uint64_t kl = 0u; uint32_t vt = 0u;
        if (!rd_u64(base, fsz, &pos, &kl) || kl > fsz - pos) { kont_idwr_sparse_pager_close(pg); return NULL; }
        pos += (size_t)kl;
        if (!rd_u32(base, fsz, &pos, &vt) || !skip_gguf_val(base, fsz, &pos, vt)) {
            kont_idwr_sparse_pager_close(pg); return NULL;
        }
    }
    pager_tensor_t *ts = (pager_tensor_t *)calloc((size_t)nt, sizeof(*ts));
    off_pair_t *pairs = (off_pair_t *)calloc((size_t)nt, sizeof(*pairs));
    if (!ts || !pairs) { free(ts); free(pairs); kont_idwr_sparse_pager_close(pg); return NULL; }
    pg->n_tensors = (uint32_t)nt;
    pg->tensors = ts;

    char namebuf[256];
    for (uint32_t i = 0u; i < (uint32_t)nt; ++i) {
        uint64_t nl = 0u, dims[4] = {1u, 1u, 1u, 1u}, rel_off = 0u;
        uint32_t nd = 0u, tt = 0u;
        if (!rd_u64(base, fsz, &pos, &nl) || nl > fsz - pos) { free(pairs); kont_idwr_sparse_pager_close(pg); return NULL; }
        size_t cl = (nl < sizeof(namebuf) - 1u) ? (size_t)nl : (sizeof(namebuf) - 1u);
        memcpy(namebuf, base + pos, cl);
        namebuf[cl] = '\0';
        pos += (size_t)nl;
        if (!rd_u32(base, fsz, &pos, &nd) || nd > 4u) { free(pairs); kont_idwr_sparse_pager_close(pg); return NULL; }
        for (uint32_t d = 0u; d < nd; ++d) {
            if (!rd_u64(base, fsz, &pos, &dims[d])) { free(pairs); kont_idwr_sparse_pager_close(pg); return NULL; }
        }
        if (!rd_u32(base, fsz, &pos, &tt) || !rd_u64(base, fsz, &pos, &rel_off)) {
            free(pairs); kont_idwr_sparse_pager_close(pg); return NULL;
        }
        ts[i].layer_idx = parse_blk_layer(namebuf);
        ts[i].n_experts = 1u;
        ts[i].ggml_type = tt;
        ts[i].dim0 = (uint32_t)dims[0];
        ts[i].dim1 = (uint32_t)dims[1];
        if (strstr(namebuf, "gate_up_exps") != NULL) ts[i].role = PAGER_ROLE_GATE_UP;
        else if (strstr(namebuf, "gate_exps") != NULL) ts[i].role = PAGER_ROLE_GATE;
        else if (strstr(namebuf, "up_exps") != NULL) ts[i].role = PAGER_ROLE_UP;
        else if (strstr(namebuf, "down_exps") != NULL) ts[i].role = PAGER_ROLE_DOWN;
        else ts[i].role = PAGER_ROLE_OTHER;
        if (strstr(namebuf, "per_layer_token_embd") != NULL) {
            ts[i].stratum = PAGER_STRATUM_COLD_PLE;
        } else if ((strstr(namebuf, "exps") != NULL || strstr(namebuf, "experts") != NULL) &&
                   strstr(namebuf, "shexp") == NULL && nd >= 3u && dims[nd - 1u] >= 2u) {
            ts[i].stratum = PAGER_STRATUM_SPARSE_EXPERT;
            ts[i].n_experts = (uint32_t)dims[nd - 1u];
            ++pg->n_expert_tensors;
            if (ts[i].n_experts > pg->max_experts_per_layer) pg->max_experts_per_layer = ts[i].n_experts;
        } else {
            ts[i].stratum = PAGER_STRATUM_SPINE;
        }
        pairs[i].idx = i;
        pairs[i].off = rel_off;
    }

    uint64_t data_off = ((uint64_t)pos + 31ULL) & ~31ULL;
    qsort(pairs, (size_t)nt, sizeof(*pairs), cmp_off_pair);
    for (uint32_t k = 0u; k < (uint32_t)nt; ++k) {
        uint32_t idx = pairs[k].idx;
        uint64_t abs_off = data_off + pairs[k].off;
        uint64_t next_abs = (k + 1u < (uint32_t)nt) ? (data_off + pairs[k + 1u].off) : (uint64_t)fsz;
        uint64_t blen = (next_abs > abs_off) ? (next_abs - abs_off) : 0ULL;
        ts[idx].byte_off = abs_off;
        ts[idx].byte_len = blen;
        if (ts[idx].stratum == PAGER_STRATUM_SPARSE_EXPERT) pg->expert_bytes += blen;
        else if (ts[idx].stratum == PAGER_STRATUM_COLD_PLE) pg->ple_bytes += blen;
        else pg->spine_bytes += blen;
    }
    free(pairs);
    (void)madvise(base, fsz, MADV_RANDOM);
    pager_madvise_range(base, fsz, pg->page_size, 0u, (uint64_t)fsz, MADV_DONTNEED);
    pager_attach_nocache_and_ring(pg, gguf_path);
    pager_save_kidx_atomic(kidx_path, mtime_sec, pg);
    if (out_open_us) *out_open_us = pager_now_us() - t0;
    return pg;
}

kont_idwr_sparse_pager_t *kont_idwr_sparse_pager_open_table(const char *gguf_path, const char *kidx_path,
    uint32_t hot_mb, uint32_t ple_mb, const uint64_t *rows_u64, uint32_t n_tensors,
    double *out_open_us, uint32_t *out_kidx_hit) {
    double t0 = pager_now_us();
    if (out_kidx_hit) *out_kidx_hit = 0u;
    if (!rows_u64 || n_tensors == 0u || n_tensors > 65536u) return NULL;
    int64_t mtime_sec = 0;
    kont_idwr_sparse_pager_t *pg = pager_open_base(gguf_path, hot_mb, ple_mb, &mtime_sec);
    if (!pg) return NULL;
    pager_tensor_t *ts = (pager_tensor_t *)calloc((size_t)n_tensors, sizeof(*ts));
    if (!ts) { kont_idwr_sparse_pager_close(pg); return NULL; }
    pg->n_tensors = n_tensors; pg->tensors = ts;
    for (uint32_t i = 0u; i < n_tensors; ++i) {
        const uint64_t *r = rows_u64 + (size_t)i * KONT_IDWR_GGUF_ROW_U64_WORDS;
        ts[i].layer_idx = (int32_t)(uint32_t)(r[0] & 0xFFFFFFFFULL); ts[i].stratum = (uint32_t)(r[0] >> 32u);
        ts[i].n_experts = (uint32_t)(r[1] & 0xFFFFFFFFULL);          ts[i].role    = (uint32_t)(r[1] >> 32u);
        ts[i].ggml_type = (uint32_t)(r[2] & 0xFFFFFFFFULL);          ts[i].dim0    = (uint32_t)(r[2] >> 32u);
        ts[i].dim1 = (uint32_t)(r[3] & 0xFFFFFFFFULL); ts[i].byte_off = r[4]; ts[i].byte_len = r[5];
        if (ts[i].byte_off > (uint64_t)pg->file_bytes || ts[i].byte_len > (uint64_t)pg->file_bytes - ts[i].byte_off) {
            kont_idwr_sparse_pager_close(pg); return NULL;
        }
        if (ts[i].stratum == PAGER_STRATUM_SPARSE_EXPERT) {
            pg->expert_bytes += ts[i].byte_len; ++pg->n_expert_tensors;
            if (ts[i].n_experts > pg->max_experts_per_layer) pg->max_experts_per_layer = ts[i].n_experts;
        } else if (ts[i].stratum == PAGER_STRATUM_COLD_PLE) pg->ple_bytes += ts[i].byte_len;
        else pg->spine_bytes += ts[i].byte_len;
    }
    (void)madvise(pg->base, pg->file_bytes, MADV_RANDOM);
    pager_madvise_range(pg->base, pg->file_bytes, pg->page_size, 0u, (uint64_t)pg->file_bytes, MADV_DONTNEED);
    pager_attach_nocache_and_ring(pg, gguf_path);
    pager_save_kidx_atomic(kidx_path, mtime_sec, pg);
    if (out_open_us) *out_open_us = pager_now_us() - t0;
    return pg;
}

kont_idwr_sparse_pager_t *kont_idwr_sparse_pager_open(const char *gguf_path,
                                                      uint32_t hot_expert_cap_mb,
                                                      uint32_t ple_cap_mb) {
    return kont_idwr_sparse_pager_open_cached(gguf_path, NULL, hot_expert_cap_mb, ple_cap_mb, NULL, NULL);
}

void kont_idwr_sparse_pager_close(kont_idwr_sparse_pager_t *p) {
    if (!p) return;
    if (p->base && p->file_bytes > 0u) (void)munmap(p->base, p->file_bytes);
    if (p->nocache_fd >= 0) close(p->nocache_fd);
    if (p->fd >= 0) close(p->fd);
    free(p->scratch_ring);
    free(p->tensors);
    free(p);
}

int32_t kont_idwr_sparse_pager_get_stats(const kont_idwr_sparse_pager_t *p, uint64_t out10[10]) {
    if (!p || !out10) return 0;
    out10[0] = (uint64_t)p->file_bytes;
    out10[1] = p->spine_bytes;
    out10[2] = p->expert_bytes;
    out10[3] = p->ple_bytes;
    out10[4] = (uint64_t)p->n_tensors;
    out10[5] = (uint64_t)p->n_expert_tensors;
    out10[6] = (uint64_t)p->max_experts_per_layer;
    out10[7] = p->prefetch_bytes_total;
    out10[8] = p->evict_bytes_total;
    out10[9] = kont_idwr_process_phys_footprint_kb();
    return 1;
}

int32_t kont_idwr_sparse_pager_prefetch_experts(kont_idwr_sparse_pager_t *p,
                                                uint32_t layer_idx,
                                                const uint32_t *expert_ids,
                                                uint32_t n_ids) {
    if (!p || !expert_ids || n_ids == 0u) return 0;
    uint32_t issued = 0u;
    for (uint32_t i = 0u; i < p->n_tensors; ++i) {
        const pager_tensor_t *t = &p->tensors[i];
        if (t->stratum != PAGER_STRATUM_SPARSE_EXPERT || t->layer_idx != (int32_t)layer_idx) continue;
        uint64_t slice = t->byte_len / (uint64_t)t->n_experts;
        if (slice == 0u) continue;
        for (uint32_t j = 0u; j < n_ids; ++j) {
            uint32_t eid = expert_ids[j];
            if (eid >= t->n_experts) continue;
            uint64_t eoff = t->byte_off + (uint64_t)eid * slice;
            pager_madvise_range(p->base, p->file_bytes, p->page_size, eoff, slice, MADV_WILLNEED);
            p->prefetch_bytes_total += slice;
            ++issued;
        }
    }
    return (issued > 0u) ? 1 : 0;
}

int32_t kont_idwr_sparse_pager_radvise_experts(kont_idwr_sparse_pager_t *p,
                                               uint32_t layer_idx,
                                               const uint32_t *expert_ids,
                                               uint32_t n_ids,
                                               double *out_submit_us) {
    if (!p || !expert_ids || n_ids == 0u) return 0;
    double t0 = pager_now_us();
    uint32_t issued = 0u;
    for (uint32_t i = 0u; i < p->n_tensors; ++i) {
        const pager_tensor_t *t = &p->tensors[i];
        if (t->stratum != PAGER_STRATUM_SPARSE_EXPERT || t->layer_idx != (int32_t)layer_idx) continue;
        uint64_t slice = t->byte_len / (uint64_t)t->n_experts;
        if (slice == 0u || slice > 0x7fffffffULL) continue;
        for (uint32_t j = 0u; j < n_ids; ++j) {
            uint32_t eid = expert_ids[j];
            if (eid >= t->n_experts) continue;
            uint64_t eoff = t->byte_off + (uint64_t)eid * slice;
#if defined(__APPLE__) && defined(F_RDADVISE)
            struct radvisory ra;
            ra.ra_offset = (off_t)eoff;
            ra.ra_count = (int)slice;
            (void)fcntl(p->fd, F_RDADVISE, &ra);
#else
            pager_madvise_range(p->base, p->file_bytes, p->page_size, eoff, slice, MADV_WILLNEED);
#endif
            p->prefetch_bytes_total += slice;
            ++issued;
        }
    }
    if (out_submit_us) *out_submit_us = pager_now_us() - t0;
    return (issued > 0u) ? 1 : 0;
}

int32_t kont_idwr_sparse_pager_touch_expert(kont_idwr_sparse_pager_t *p,
                                            uint32_t layer_idx,
                                            uint32_t expert_id,
                                            uint64_t *out_checksum,
                                            uint64_t *out_bytes,
                                            double *out_us) {
    if (!p) return 0;
    double t0 = pager_now_us();
    uint64_t csum = 14695981039346656037ULL, tot_b = 0ULL;
    for (uint32_t i = 0u; i < p->n_tensors; ++i) {
        const pager_tensor_t *t = &p->tensors[i];
        if (t->stratum != PAGER_STRATUM_SPARSE_EXPERT || t->layer_idx != (int32_t)layer_idx) continue;
        if (expert_id >= t->n_experts) continue;
        uint64_t slice = t->byte_len / (uint64_t)t->n_experts;
        uint64_t eoff = t->byte_off + (uint64_t)expert_id * slice;
        if (eoff + slice > (uint64_t)p->file_bytes) continue;
        const volatile uint8_t *ptr = (const volatile uint8_t *)(p->base + eoff);
        for (uint64_t k = 0u; k < slice; k += 4096u) {
            csum = (csum ^ (uint64_t)ptr[k]) * 1099511628211ULL;
        }
        tot_b += slice;
    }
    double dt = pager_now_us() - t0;
    if (out_checksum) *out_checksum = csum;
    if (out_bytes) *out_bytes = tot_b;
    if (out_us) *out_us = dt;
    return (tot_b > 0ULL) ? 1 : 0;
}

int32_t kont_idwr_sparse_pager_stream_cold_expert(kont_idwr_sparse_pager_t *p,
                                                  uint32_t layer_idx,
                                                  uint32_t expert_id,
                                                  uint64_t *out_checksum,
                                                  uint64_t *out_bytes,
                                                  double *out_us) {
    if (!p || p->nocache_fd < 0 || !p->scratch_ring) return 0;
    double t0 = pager_now_us();
    uint64_t csum = 14695981039346656037ULL, tot_b = 0ULL;
    for (uint32_t i = 0u; i < p->n_tensors; ++i) {
        const pager_tensor_t *t = &p->tensors[i];
        if (t->stratum != PAGER_STRATUM_SPARSE_EXPERT || t->layer_idx != (int32_t)layer_idx) continue;
        if (expert_id >= t->n_experts) continue;
        uint64_t slice = t->byte_len / (uint64_t)t->n_experts;
        uint64_t eoff = t->byte_off + (uint64_t)expert_id * slice;
        if (eoff + slice > (uint64_t)p->file_bytes) continue;
        uint64_t rem = slice, cur = eoff;
        while (rem > 0u) {
            size_t chunk = (rem > (uint64_t)p->scratch_cap) ? p->scratch_cap : (size_t)rem;
            ssize_t nr = pread(p->nocache_fd, p->scratch_ring, chunk, (off_t)cur);
            if (nr <= 0) return 0;
            for (size_t k = 0u; k < (size_t)nr; k += 4096u) {
                csum = (csum ^ (uint64_t)p->scratch_ring[k]) * 1099511628211ULL;
            }
            cur += (uint64_t)nr;
            rem -= (uint64_t)nr;
            tot_b += (uint64_t)nr;
        }
    }
    double dt = pager_now_us() - t0;
    if (out_checksum) *out_checksum = csum;
    if (out_bytes) *out_bytes = tot_b;
    if (out_us) *out_us = dt;
    return (tot_b > 0ULL) ? 1 : 0;
}

int32_t kont_idwr_sparse_pager_lookup_ple_row(kont_idwr_sparse_pager_t *p,
                                              uint64_t row_idx,
                                              uint32_t row_bytes,
                                              uint64_t *out_checksum,
                                              double *out_us) {
    if (!p || p->nocache_fd < 0 || row_bytes == 0u || row_bytes > 65536u) return 0;
    double t0 = pager_now_us();
    for (uint32_t i = 0u; i < p->n_tensors; ++i) {
        const pager_tensor_t *t = &p->tensors[i];
        if (t->stratum != PAGER_STRATUM_COLD_PLE) continue;
        uint64_t roff = t->byte_off + row_idx * (uint64_t)row_bytes;
        if (roff + (uint64_t)row_bytes > t->byte_off + t->byte_len) return 0;
        uint8_t buf[4096];
        size_t want = (row_bytes <= sizeof(buf)) ? (size_t)row_bytes : sizeof(buf);
        ssize_t nr = pread(p->nocache_fd, buf, want, (off_t)roff);
        if (nr != (ssize_t)want) return 0;
        if (out_checksum) *out_checksum = fnv64_bytes(buf, want);
        if (out_us) *out_us = pager_now_us() - t0;
        return 1;
    }
    return 0;
}

int32_t kont_idwr_sparse_pager_evict_cold(kont_idwr_sparse_pager_t *p) {
    if (!p) return 0;
    for (uint32_t i = 0u; i < p->n_tensors; ++i) {
        const pager_tensor_t *t = &p->tensors[i];
        if (t->stratum == PAGER_STRATUM_SPARSE_EXPERT || t->stratum == PAGER_STRATUM_COLD_PLE) {
            pager_madvise_range(p->base, p->file_bytes, p->page_size, t->byte_off, t->byte_len, MADV_DONTNEED);
            p->evict_bytes_total += t->byte_len;
        }
    }
    return 1;
}

int32_t kont_idwr_sparse_pager_copy_expert_nocache(const kont_idwr_sparse_pager_t *p,
                                                   uint32_t layer_idx,
                                                   uint32_t expert_id,
                                                   uint8_t *dst_buf,
                                                   size_t dst_cap,
                                                   size_t *out_bytes) {
    if (!p || p->nocache_fd < 0 || !dst_buf || !out_bytes) return 0;
    *out_bytes = 0u;
    size_t wrote = 0u;
    for (uint32_t i = 0u; i < p->n_tensors; ++i) {
        const pager_tensor_t *t = &p->tensors[i];
        if (t->stratum != PAGER_STRATUM_SPARSE_EXPERT || t->layer_idx != (int32_t)layer_idx) continue;
        if (expert_id >= t->n_experts) continue;
        uint64_t slice = t->byte_len / (uint64_t)t->n_experts;
        uint64_t eoff = t->byte_off + (uint64_t)expert_id * slice;
        if (eoff + slice > (uint64_t)p->file_bytes || wrote + (size_t)slice > dst_cap) return 0;
        uint64_t rem = slice, cur = eoff;
        while (rem > 0u) {
            ssize_t nr = pread(p->nocache_fd, dst_buf + wrote, (size_t)rem, (off_t)cur);
            if (nr <= 0) return 0;
            wrote += (size_t)nr;
            cur += (uint64_t)nr;
            rem -= (uint64_t)nr;
        }
    }
    *out_bytes = wrote;
    return (wrote > 0u) ? 1 : 0;
}

static uint32_t pager_ggml_to_vpt_dtype(uint32_t ggml_type) {
    if (ggml_type == 2u)  return 0u; /* KONT_GPU_VPT_DTYPE_Q4_0 */
    if (ggml_type == 23u) return 2u; /* KONT_GPU_VPT_DTYPE_IQ4_XS */
    if (ggml_type == 12u) return 3u; /* KONT_GPU_VPT_DTYPE_Q4_K */
    return 0xFFFFFFFFu;
}

static int32_t pager_pread_exact(int fd, uint8_t *dst, size_t len, uint64_t file_off) {
    size_t done = 0u;
    while (done < len) {
        ssize_t nr = pread(fd, dst + done, len - done, (off_t)(file_off + done));
        if (nr <= 0) return 0;
        done += (size_t)nr;
    }
    return 1;
}

int32_t kont_idwr_sparse_pager_copy_expert_tensors_nocache(const kont_idwr_sparse_pager_t *p,
                                                           uint32_t layer_idx,
                                                           uint32_t expert_id,
                                                           uint8_t *dst_buf,
                                                           size_t dst_cap,
                                                           kont_idwr_expert_tensor_layout_t *out_layout) {
    if (!p || p->nocache_fd < 0 || !dst_buf || !out_layout) return 0;
    memset(out_layout, 0, sizeof(*out_layout));
    size_t wrote = 0u;
    int got_g = 0, got_u = 0, got_d = 0;
    for (uint32_t i = 0u; i < p->n_tensors; ++i) {
        const pager_tensor_t *t = &p->tensors[i];
        if (t->stratum != PAGER_STRATUM_SPARSE_EXPERT || t->layer_idx != (int32_t)layer_idx) continue;
        if (expert_id >= t->n_experts || t->role == PAGER_ROLE_OTHER) continue;
        uint32_t vdt = pager_ggml_to_vpt_dtype(t->ggml_type);
        if (vdt == 0xFFFFFFFFu) return 0;
        uint64_t slice = t->byte_len / (uint64_t)t->n_experts;
        uint64_t eoff = t->byte_off + (uint64_t)expert_id * slice;
        if (eoff + slice > (uint64_t)p->file_bytes) return 0;
        wrote = (wrote + 63u) & ~(size_t)63u;
        if (wrote + (size_t)slice > dst_cap) return 0;
        if (!pager_pread_exact(p->nocache_fd, dst_buf + wrote, (size_t)slice, eoff)) return 0;
        out_layout->n_experts_layer = t->n_experts;
        if (t->role == PAGER_ROLE_GATE_UP) {
            uint32_t half = (uint32_t)(slice / 2u);
            out_layout->gate_off = (uint32_t)wrote;
            out_layout->gate_bytes = half;
            out_layout->gate_vpt_dtype = vdt;
            out_layout->up_off = (uint32_t)wrote + half;
            out_layout->up_bytes = half;
            out_layout->up_vpt_dtype = vdt;
            out_layout->hidden_dim = t->dim0;
            out_layout->ffn_dim = t->dim1 / 2u;
            out_layout->act_kind = 1u; /* GEGLU */
            got_g = 1; got_u = 1;
        } else if (t->role == PAGER_ROLE_GATE) {
            out_layout->gate_off = (uint32_t)wrote;
            out_layout->gate_bytes = (uint32_t)slice;
            out_layout->gate_vpt_dtype = vdt;
            out_layout->hidden_dim = t->dim0;
            out_layout->ffn_dim = t->dim1;
            out_layout->act_kind = 0u; /* SiLU */
            got_g = 1;
        } else if (t->role == PAGER_ROLE_UP) {
            out_layout->up_off = (uint32_t)wrote;
            out_layout->up_bytes = (uint32_t)slice;
            out_layout->up_vpt_dtype = vdt;
            got_u = 1;
        } else if (t->role == PAGER_ROLE_DOWN) {
            out_layout->down_off = (uint32_t)wrote;
            out_layout->down_bytes = (uint32_t)slice;
            out_layout->down_vpt_dtype = vdt;
            if (out_layout->hidden_dim == 0u) out_layout->hidden_dim = t->dim1;
            if (out_layout->ffn_dim == 0u) out_layout->ffn_dim = t->dim0;
            got_d = 1;
        }
        wrote += (size_t)slice;
    }
    out_layout->total_bytes = (uint32_t)wrote;
    return (got_g && got_u && got_d && out_layout->hidden_dim > 0u && out_layout->ffn_dim > 0u) ? 1 : 0;
}

int32_t kont_idwr_sparse_pager_locate_expert_tensors(const kont_idwr_sparse_pager_t *p,
                                                     uint32_t layer_idx,
                                                     uint32_t expert_id,
                                                     kont_idwr_expert_file_loc_t *out_loc) {
    if (!p || !out_loc) return 0;
    memset(out_loc, 0, sizeof(*out_loc));
    int got_g = 0, got_u = 0, got_d = 0;
    uint32_t tot = 0u;
    for (uint32_t i = 0u; i < p->n_tensors; ++i) {
        const pager_tensor_t *t = &p->tensors[i];
        if (t->stratum != PAGER_STRATUM_SPARSE_EXPERT || t->layer_idx != (int32_t)layer_idx) continue;
        if (expert_id >= t->n_experts || t->role == PAGER_ROLE_OTHER) continue;
        uint32_t vdt = pager_ggml_to_vpt_dtype(t->ggml_type);
        if (vdt == 0xFFFFFFFFu) return 0;
        uint64_t slice = t->byte_len / (uint64_t)t->n_experts;
        uint64_t eoff = t->byte_off + (uint64_t)expert_id * slice;
        if (eoff + slice > (uint64_t)p->file_bytes) return 0;
        out_loc->n_experts_layer = t->n_experts;
        if (t->role == PAGER_ROLE_GATE_UP) {
            uint32_t half = (uint32_t)(slice / 2u);
            out_loc->gate_file_off  = eoff;
            out_loc->gate_bytes     = half;
            out_loc->gate_vpt_dtype = vdt;
            out_loc->up_file_off    = eoff + (uint64_t)half;
            out_loc->up_bytes       = half;
            out_loc->up_vpt_dtype   = vdt;
            out_loc->hidden_dim     = t->dim0;
            out_loc->ffn_dim        = t->dim1 / 2u;
            out_loc->act_kind       = 1u; /* GEGLU */
            got_g = 1; got_u = 1;
        } else if (t->role == PAGER_ROLE_GATE) {
            out_loc->gate_file_off  = eoff;
            out_loc->gate_bytes     = (uint32_t)slice;
            out_loc->gate_vpt_dtype = vdt;
            out_loc->hidden_dim     = t->dim0;
            out_loc->ffn_dim        = t->dim1;
            out_loc->act_kind       = 0u; /* SiLU */
            got_g = 1;
        } else if (t->role == PAGER_ROLE_UP) {
            out_loc->up_file_off    = eoff;
            out_loc->up_bytes       = (uint32_t)slice;
            out_loc->up_vpt_dtype   = vdt;
            got_u = 1;
        } else if (t->role == PAGER_ROLE_DOWN) {
            out_loc->down_file_off  = eoff;
            out_loc->down_bytes     = (uint32_t)slice;
            out_loc->down_vpt_dtype = vdt;
            if (out_loc->hidden_dim == 0u) out_loc->hidden_dim = t->dim1;
            if (out_loc->ffn_dim == 0u) out_loc->ffn_dim = t->dim0;
            got_d = 1;
        }
        tot += (uint32_t)slice;
    }
    out_loc->total_bytes = tot;
    return (got_g && got_u && got_d && out_loc->hidden_dim > 0u && out_loc->ffn_dim > 0u) ? 1 : 0;
}

int32_t kont_idwr_sparse_pager_file_info(const kont_idwr_sparse_pager_t *p,
                                         int *out_fd,
                                         size_t *out_file_bytes,
                                         size_t *out_page_size) {
    if (!p || p->fd < 0) return 0;
    if (out_fd) *out_fd = p->fd;
    if (out_file_bytes) *out_file_bytes = p->file_bytes;
    if (out_page_size) *out_page_size = p->page_size;
    return 1;
}
