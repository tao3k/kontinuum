/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: Zero-Copy Direct-File Metal 3 AMX MoE Executor (`REQ-IDWR-57..58`).
 * Executes 30L/40L MoE weights straight from `PROT_READ | MAP_SHARED` `MTLBuffer(bytesNoCopy)`
 * slices over `.gguf` files (`0 B` `MAP_ANON`, `0 B` `pread`, `0 B` CPU `memcpy`, `0` custom shaders):
 *   - Mode 0 (`ZC_MICRO_STREAM`): synchronous per-layer 16 KiB-aligned sub-file streaming.
 *   - Mode 1 (`ZC_FULL_FILE_1CB`): 2 GiB + 16 MiB overlapping virtual file strata, 1 Metal 3 AMX CB + batched `F_RDADVISE`.
 *   - Mode 2 (`ZC_ASYNC_MICRO_RING`): E-Core double-buffered async zero-copy ping-pong (`Bank 0 || Bank 1`). */

#include "kont_idwr_head.h"
#include "kont_emmu_gpu_vpt.h"
#include "kont_metal_vpt_moe.h"

#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#define ZC_MAX_LAYERS     64u
#define ZC_MAX_TOPK       16u
#define ZC_MAX_STRATA     64u
#define ZC_BANK_STRATA    24u
#define ZC_WIN_STEP_BYTES (2048ULL * 1024ULL * 1024ULL) /* 2 GiB step (<= 10 strata for 20 GiB!) */
#define ZC_WIN_OVERLAP    (16ULL * 1024ULL * 1024ULL)   /* 16 MiB zero-split overlap */

typedef struct {
    void    *map_ptr;
    size_t   map_len;
    uint64_t file_off;
    void    *mtl_buf;
    uint64_t gpu_va;
    uint32_t active;
} zc_stratum_t;

typedef struct {
    uint32_t              pending;
    uint32_t              done;
    uint32_t              ok;
    uint32_t              unmap_only;
    uint32_t              layer_idx;
    uint32_t              top_k;
    uint32_t              drop_old_pages;
    const uint32_t       *eids;
    uint32_t              mapped_cnt;
    uint64_t              total_bytes;
    zc_stratum_t          host_strata[ZC_BANK_STRATA];
    kont_gpu_expert_pte_t ptes[ZC_MAX_TOPK];
} zc_async_bank_t;

struct kont_idwr_zerocopy_file_moe {
    kont_idwr_sparse_pager_t *pager;
    int                       fd;
    size_t                    file_bytes;
    size_t                    page_size;
    uint32_t                  total_layers;
    uint32_t                  n_experts;
    uint32_t                  hidden_dim;
    uint32_t                  ffn_dim;
    uint32_t                  act_kind;
    uint32_t                  batch_tokens;
    uint32_t                  max_top_k;
    uint32_t                  mode; /* 0 = ZC_MICRO_STREAM, 1 = ZC_FULL_FILE_1CB, 2 = ZC_ASYNC_MICRO_RING */

    void                     *mtl_dev;
    void                     *mtl_queue;
    kont_emmu_gpu_vpt_t      *vpt;
    kont_metal_vpt_moe_ctx_t *moe_ctx;
    uint64_t                  gpu_epoch;

    /* Stratum 0 in Mode 0/2 is a tiny 16 KiB sentinel for instant QSBR refcount drop. */
    void                     *sentinel_ptr;
    void                     *sentinel_mtl;
    uint64_t                  sentinel_va;

    uint32_t                  n_strata;
    zc_stratum_t              strata[ZC_MAX_STRATA];

    /* Mode 2 (`ZC_ASYNC_MICRO_RING`) E-Core double-buffered zero-copy pthread state */
    pthread_t                 async_thr;
    pthread_mutex_t           async_mu;
    pthread_cond_t            async_req_cv;
    pthread_cond_t            async_done_cv;
    int                       async_stop;
    int                       async_started;
    zc_async_bank_t           banks[2];

    void                     *buf_x;
    float                    *ptr_x;
    void                     *buf_y;
    float                    *ptr_y;
    void                     *buf_ids;
    uint32_t                 *ptr_ids;
    void                     *buf_wts;
    float                    *ptr_wts;
    void                     *buf_mid;
};

static double zc_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static kont_residency_cmd_t zc_cmd(uint32_t open_n, uint32_t sid) {
    kont_residency_cmd_t c;
    uint32_t cap = (open_n == 0u) ? 1u
                 : (open_n > KONT_RESIDENCY_MAX_OPEN_STRATA) ? KONT_RESIDENCY_MAX_OPEN_STRATA
                 : open_n;
    c.contract_version = KONT_RESIDENCY_CONTRACT_VER;
    c.plane_origin = KONT_PLANE_2_SCHEME_POLICY;
    c.open_strata_count = cap;
    c.target_stratum_id = (sid < cap) ? sid : (cap - 1u);
    c.zero_hotpath_callback = 1u;
    c.lookahead_depth = 1u;
    c.cooldown_epochs = 0u;
    return c;
}

static void zc_rdadvise_slice(int fd, uint64_t off, uint32_t len) {
#if defined(__APPLE__) && defined(F_RDADVISE)
    struct radvisory ra;
    ra.ra_offset = (off_t)off;
    ra.ra_count  = (int)len;
    (void)fcntl(fd, F_RDADVISE, &ra);
#else
    (void)fd; (void)off; (void)len;
#endif
}

static void zc_unmap_stratum_host(zc_stratum_t *st, int drop_pages);
static int zc_map_host_slice_raw(const kont_idwr_zerocopy_file_moe_t *zm,
                                 uint64_t file_off, uint64_t byte_len,
                                 zc_stratum_t *out_st, uint64_t *out_delta);

static int zc_map_file_stratum(kont_idwr_zerocopy_file_moe_t *zm,
                               uint32_t sid, uint64_t file_off, uint64_t byte_len,
                               uint64_t *out_in_page_delta) {
    if (sid >= ZC_MAX_STRATA) return 0;
    zc_stratum_t st;
    memset(&st, 0, sizeof(st));
    if (!zc_map_host_slice_raw(zm, file_off, byte_len, &st, out_in_page_delta)) return 0;
    kont_residency_cmd_t c = zc_cmd(sid + 1u, sid);
    if (kont_emmu_gpu_vpt_register_stratum(zm->vpt, &c, sid, st.gpu_va, (uint64_t)st.map_len,
                                           st.map_ptr, st.mtl_buf, KONT_RESIDENCY_STRATUM_NATIVE, 0u) != 0) {
        zc_unmap_stratum_host(&st, 0);
        return 0;
    }
    zm->strata[sid] = st;
    return 1;
}

static void zc_write_metrics(const kont_idwr_zerocopy_file_moe_t *zm,
                             const float *fy, size_t act_elems,
                             double wall_ms, double gpu_ms, double map_ms,
                             uint32_t cmd_buffers, uint64_t peak_phys, uint64_t peak_mtl,
                             uint64_t total_wbytes, uint32_t n_strata,
                             double out_f64_6[6], uint64_t out_u64_12[12]) {
    uint64_t nan_inf = 0ULL;
    double l2_sq = 0.0;
    for (size_t i = 0u; i < act_elems; ++i) {
        if (!isfinite(fy[i])) ++nan_inf; else l2_sq += (double)fy[i] * (double)fy[i];
    }
    out_f64_6[0] = wall_ms; out_f64_6[1] = gpu_ms; out_f64_6[2] = map_ms;
    out_f64_6[3] = sqrt(l2_sq);
    out_f64_6[4] = (wall_ms > 0.0) ? ((double)zm->batch_tokens / (wall_ms / 1000.0)) : 0.0;
    out_f64_6[5] = (wall_ms > 0.0) ? (((double)total_wbytes / 1e9) / (wall_ms / 1000.0)) : 0.0;
    out_u64_12[0] = zm->total_layers; out_u64_12[1] = cmd_buffers;
    out_u64_12[2] = peak_phys;        out_u64_12[3] = peak_mtl;
    out_u64_12[4] = 0ULL; out_u64_12[5] = 0ULL; out_u64_12[6] = 0ULL;
    out_u64_12[7] = total_wbytes;     out_u64_12[8] = nan_inf;
    out_u64_12[9] = n_strata;         out_u64_12[10] = zm->mode;
    out_u64_12[11] = kont_idwr_process_phys_footprint_kb() / 1024ULL;
}

static int zc_retire_layer_ptes_to_sentinel(kont_idwr_zerocopy_file_moe_t *zm,
                                            const uint32_t *eids, uint32_t top_k,
                                            uint32_t sid_start, uint32_t sid_end) {
    for (uint32_t j = 0u; j < top_k; ++j) {
        kont_gpu_expert_pte_t zpte;
        memset(&zpte, 0, sizeof(zpte));
        zpte.gate_gpu_va = zm->sentinel_va; zpte.gate_bytes = 16u;
        zpte.up_gpu_va   = zm->sentinel_va; zpte.up_bytes   = 16u;
        zpte.down_gpu_va = zm->sentinel_va; zpte.down_bytes = 16u;
        zpte.stratum_id  = 0u;
        kont_residency_cmd_t cs = zc_cmd(sid_end, 0u);
        if (kont_emmu_gpu_vpt_stage_pte(zm->vpt, &cs, 0u, eids[j], &zpte, zm->gpu_epoch) != 0) return 0;
    }
    kont_residency_cmd_t cp = zc_cmd(sid_end, 0u);
    uint32_t ab = 0u;
    if (kont_emmu_gpu_vpt_publish_bank(zm->vpt, &cp, zm->gpu_epoch, &ab) != 0) return 0;
    for (uint32_t s = sid_start; s < sid_end; ++s) {
        kont_residency_cmd_t cr = zc_cmd(s + 1u, s);
        if (kont_emmu_gpu_vpt_retire_stratum(zm->vpt, &cr, s, zm->gpu_epoch) != 0) return 0;
    }
    return 1;
}

static void zc_unmap_stratum_host(zc_stratum_t *st, int drop_pages) {
    if (!st || !st->active) return;
    if (drop_pages && st->map_ptr && st->map_len > 0u) {
        (void)madvise(st->map_ptr, st->map_len, MADV_DONTNEED);
    }
    if (st->mtl_buf) kont_metal_release_nocopy(st->mtl_buf);
    if (st->map_ptr) (void)munmap(st->map_ptr, st->map_len);
    memset(st, 0, sizeof(*st));
}

static int zc_map_host_slice_raw(const kont_idwr_zerocopy_file_moe_t *zm,
                                 uint64_t file_off,
                                 uint64_t byte_len,
                                 zc_stratum_t *out_st,
                                 uint64_t *out_delta) {
    if (byte_len == 0ULL || file_off + byte_len > (uint64_t)zm->file_bytes) return 0;
    uint64_t ps = (uint64_t)zm->page_size;
    uint64_t map_off = (file_off / ps) * ps;
    uint64_t delta = file_off - map_off;
    uint64_t map_end = ((file_off + byte_len + ps - 1ULL) / ps) * ps;
    if (map_end > (uint64_t)zm->file_bytes) {
        map_end = ((uint64_t)zm->file_bytes + ps - 1ULL) & ~(ps - 1ULL);
    }
    size_t map_len = (size_t)(map_end - map_off);
    void *ptr = mmap(NULL, map_len, PROT_READ, MAP_SHARED, zm->fd, (off_t)map_off);
    if (ptr == MAP_FAILED || !ptr) return 0;
    void *mtl = kont_metal_wrap_bytes_nocopy(ptr, map_len);
    if (!mtl) { (void)munmap(ptr, map_len); return 0; }
    uint64_t gva = kont_metal_nocopy_gpu_addr(mtl);
    if (gva == 0ULL) { kont_metal_release_nocopy(mtl); (void)munmap(ptr, map_len); return 0; }
    out_st->map_ptr  = ptr;
    out_st->map_len  = map_len;
    out_st->file_off = map_off;
    out_st->mtl_buf  = mtl;
    out_st->gpu_va   = gva;
    out_st->active   = 1u;
    if (out_delta) *out_delta = delta;
    return 1;
}

static int zc_async_prepare_bank(kont_idwr_zerocopy_file_moe_t *zm, uint32_t b) {
    zc_async_bank_t *bk = &zm->banks[b & 1u];
    /* Step 1: Unmap old strata from this bank off the GPU critical path! */
    for (uint32_t i = 0u; i < ZC_BANK_STRATA; ++i) {
        if (bk->host_strata[i].active) {
            zc_unmap_stratum_host(&bk->host_strata[i], (int)bk->drop_old_pages);
        }
    }
    bk->mapped_cnt = 0u;
    bk->total_bytes = 0ULL;
    if (bk->unmap_only) return 1;

    uint32_t sid_base = 1u + (b & 1u) * ZC_BANK_STRATA;
    uint32_t local_idx = 0u;
    uint32_t L = bk->layer_idx;
    uint32_t tk = bk->top_k;
    for (uint32_t j = 0u; j < tk; ++j) {
        kont_idwr_expert_file_loc_t loc;
        if (!kont_idwr_sparse_pager_locate_expert_tensors(zm->pager, L, bk->eids[j], &loc)) return 0;
        zc_rdadvise_slice(zm->fd, loc.gate_file_off, loc.gate_bytes);
        if (loc.up_file_off != loc.gate_file_off + (uint64_t)loc.gate_bytes) {
            zc_rdadvise_slice(zm->fd, loc.up_file_off, loc.up_bytes);
        }
        zc_rdadvise_slice(zm->fd, loc.down_file_off, loc.down_bytes);

        uint32_t gi = 0u, ui = 0u, di = 0u;
        uint64_t gd = 0ULL, ud = 0ULL, dd = 0ULL;
        if (loc.up_file_off == loc.gate_file_off + (uint64_t)loc.gate_bytes) {
            if (local_idx + 2u > ZC_BANK_STRATA) return 0;
            gi = local_idx++; ui = gi;
            if (!zc_map_host_slice_raw(zm, loc.gate_file_off,
                                       (uint64_t)loc.gate_bytes + (uint64_t)loc.up_bytes,
                                       &bk->host_strata[gi], &gd)) return 0;
            ud = gd + (uint64_t)loc.gate_bytes;
        } else {
            if (local_idx + 3u > ZC_BANK_STRATA) return 0;
            gi = local_idx++;
            if (!zc_map_host_slice_raw(zm, loc.gate_file_off, loc.gate_bytes, &bk->host_strata[gi], &gd)) return 0;
            ui = local_idx++;
            if (!zc_map_host_slice_raw(zm, loc.up_file_off, loc.up_bytes, &bk->host_strata[ui], &ud)) return 0;
        }
        di = local_idx++;
        if (!zc_map_host_slice_raw(zm, loc.down_file_off, loc.down_bytes, &bk->host_strata[di], &dd)) return 0;

        kont_gpu_expert_pte_t *p = &bk->ptes[j];
        memset(p, 0, sizeof(*p));
        p->gate_gpu_va     = bk->host_strata[gi].gpu_va + gd;
        p->up_gpu_va       = bk->host_strata[ui].gpu_va + ud;
        p->down_gpu_va     = bk->host_strata[di].gpu_va + dd;
        p->gate_bytes      = loc.gate_bytes;
        p->up_bytes        = loc.up_bytes;
        p->down_bytes      = loc.down_bytes;
        p->stratum_id      = sid_base + gi;
        p->up_stratum_id   = sid_base + ui;
        p->down_stratum_id = sid_base + di;
        p->dtype_flags     = KONT_GPU_VPT_PER_TENSOR_STRATA_BIT |
                             KONT_GPU_VPT_PACK_DTYPES(loc.gate_vpt_dtype, loc.up_vpt_dtype, loc.down_vpt_dtype);
        bk->total_bytes += (uint64_t)loc.total_bytes;
    }
    bk->mapped_cnt = local_idx;
    return 1;
}

static void *zc_async_worker_main(void *arg) {
    kont_idwr_zerocopy_file_moe_t *zm = (kont_idwr_zerocopy_file_moe_t *)arg;
    pthread_mutex_lock(&zm->async_mu);
    for (;;) {
        while (!zm->async_stop && !zm->banks[0].pending && !zm->banks[1].pending) {
            pthread_cond_wait(&zm->async_req_cv, &zm->async_mu);
        }
        if (zm->async_stop) break;
        uint32_t b = zm->banks[0].pending ? 0u : 1u;
        zm->banks[b].pending = 0u;
        pthread_mutex_unlock(&zm->async_mu);

        int ok = zc_async_prepare_bank(zm, b);

        pthread_mutex_lock(&zm->async_mu);
        zm->banks[b].ok = (uint32_t)ok;
        zm->banks[b].done = 1u;
        pthread_cond_broadcast(&zm->async_done_cv);
    }
    pthread_mutex_unlock(&zm->async_mu);
    return NULL;
}

static void zc_async_submit(kont_idwr_zerocopy_file_moe_t *zm, uint32_t b,
                            uint32_t layer_idx, const uint32_t *eids,
                            uint32_t top_k, uint32_t drop_old, uint32_t unmap_only) {
    pthread_mutex_lock(&zm->async_mu);
    zc_async_bank_t *bk = &zm->banks[b & 1u];
    bk->layer_idx = layer_idx;
    bk->eids = eids;
    bk->top_k = top_k;
    bk->drop_old_pages = drop_old;
    bk->unmap_only = unmap_only;
    bk->done = 0u;
    bk->ok = 0u;
    bk->pending = 1u;
    pthread_cond_signal(&zm->async_req_cv);
    pthread_mutex_unlock(&zm->async_mu);
}

static int zc_async_wait(kont_idwr_zerocopy_file_moe_t *zm, uint32_t b) {
    pthread_mutex_lock(&zm->async_mu);
    zc_async_bank_t *bk = &zm->banks[b & 1u];
    while (!bk->done) pthread_cond_wait(&zm->async_done_cv, &zm->async_mu);
    int ok = (int)bk->ok;
    pthread_mutex_unlock(&zm->async_mu);
    return ok;
}

kont_idwr_zerocopy_file_moe_t *kont_idwr_zerocopy_file_moe_open(kont_idwr_sparse_pager_t *pager,
                                                                uint32_t total_layers,
                                                                uint32_t batch_tokens,
                                                                uint32_t top_k,
                                                                uint32_t mode) {
    if (!pager || total_layers < 1u || total_layers > ZC_MAX_LAYERS ||
        batch_tokens == 0u || top_k == 0u || top_k > ZC_MAX_TOPK || mode > 2u) {
        return NULL;
    }
    kont_idwr_expert_file_loc_t probe;
    if (!kont_idwr_sparse_pager_locate_expert_tensors(pager, 0u, 0u, &probe)) return NULL;
    int fd = -1;
    size_t fbytes = 0u, ps = 16384u;
    if (!kont_idwr_sparse_pager_file_info(pager, &fd, &fbytes, &ps) || fd < 0 || fbytes == 0u) {
        return NULL;
    }

    kont_idwr_zerocopy_file_moe_t *zm = (kont_idwr_zerocopy_file_moe_t *)calloc(1u, sizeof(*zm));
    if (!zm) return NULL;
    zm->pager        = pager;
    zm->fd           = fd;
    zm->file_bytes   = fbytes;
    zm->page_size    = (ps > 0u) ? ps : 16384u;
    zm->total_layers = total_layers;
    zm->n_experts    = probe.n_experts_layer;
    zm->hidden_dim   = probe.hidden_dim;
    zm->ffn_dim      = probe.ffn_dim;
    zm->act_kind     = probe.act_kind;
    zm->batch_tokens = batch_tokens;
    zm->max_top_k    = top_k;
    zm->mode         = mode;

    zm->mtl_dev   = kont_metal_default_device();
    zm->mtl_queue = kont_metal_new_command_queue(zm->mtl_dev);
    if (!zm->mtl_dev || !zm->mtl_queue) { kont_idwr_zerocopy_file_moe_close(zm); return NULL; }

    uint32_t vpt_layers = (mode == 1u) ? total_layers : 1u;
    uint32_t cap_strata = (mode == 0u) ? (1u + top_k * 3u)
                        : (mode == 2u) ? (1u + 2u * ZC_BANK_STRATA)
                                       : ZC_MAX_STRATA;
    if (cap_strata > ZC_MAX_STRATA) { kont_idwr_zerocopy_file_moe_close(zm); return NULL; }

    kont_residency_cmd_t c0 = zc_cmd(cap_strata, 0u);
    if (kont_emmu_gpu_vpt_create(&c0, vpt_layers, zm->n_experts, cap_strata, 2u,
                                 (uint64_t)zm->page_size, &zm->vpt) != 0) {
        kont_idwr_zerocopy_file_moe_close(zm); return NULL;
    }

    if (mode == 0u || mode == 2u) {
        /* Tiny 16 KiB sentinel at Stratum 0 allows instant QSBR unreference of previous layer strata. */
        zm->sentinel_ptr = mmap(NULL, zm->page_size, PROT_READ | PROT_WRITE,
                                MAP_PRIVATE | MAP_ANON, -1, 0);
        if (zm->sentinel_ptr == MAP_FAILED || !zm->sentinel_ptr) {
            zm->sentinel_ptr = NULL;
            kont_idwr_zerocopy_file_moe_close(zm); return NULL;
        }
        zm->sentinel_mtl = kont_metal_wrap_bytes_nocopy(zm->sentinel_ptr, zm->page_size);
        zm->sentinel_va  = zm->sentinel_mtl ? kont_metal_nocopy_gpu_addr(zm->sentinel_mtl) : 0ULL;
        if (!zm->sentinel_mtl || zm->sentinel_va == 0ULL) {
            kont_idwr_zerocopy_file_moe_close(zm); return NULL;
        }
        kont_residency_cmd_t cs = zc_cmd(1u, 0u);
        if (kont_emmu_gpu_vpt_register_stratum(zm->vpt, &cs, 0u, zm->sentinel_va,
                                               (uint64_t)zm->page_size, zm->sentinel_ptr,
                                               zm->sentinel_mtl, KONT_RESIDENCY_STRATUM_NATIVE, 0u) != 0) {
            kont_idwr_zerocopy_file_moe_close(zm); return NULL;
        }
        zm->n_strata = 1u;
        if (mode == 2u) {
            pthread_mutex_init(&zm->async_mu, NULL);
            pthread_cond_init(&zm->async_req_cv, NULL);
            pthread_cond_init(&zm->async_done_cv, NULL);
            if (pthread_create(&zm->async_thr, NULL, zc_async_worker_main, zm) != 0) {
                pthread_mutex_destroy(&zm->async_mu);
                pthread_cond_destroy(&zm->async_req_cv);
                pthread_cond_destroy(&zm->async_done_cv);
                kont_idwr_zerocopy_file_moe_close(zm); return NULL;
            }
            zm->async_started = 1;
        }
    } else {
        /* Mode 1: Map ENTIRE `.gguf` file ONCE as 1 GiB + 16 MiB overlapping PROT_READ|MAP_SHARED strata. */
        uint32_t sid = 0u;
        for (uint64_t off = 0ULL; off < (uint64_t)zm->file_bytes; off += ZC_WIN_STEP_BYTES) {
            if (sid >= ZC_MAX_STRATA) { kont_idwr_zerocopy_file_moe_close(zm); return NULL; }
            uint64_t end = off + ZC_WIN_STEP_BYTES + ZC_WIN_OVERLAP;
            if (end > (uint64_t)zm->file_bytes) end = (uint64_t)zm->file_bytes;
            if (!zc_map_file_stratum(zm, sid, off, end - off, NULL)) {
                kont_idwr_zerocopy_file_moe_close(zm); return NULL;
            }
            ++sid;
        }
        zm->n_strata = sid;
    }

    if (kont_metal_vpt_moe_create(zm->mtl_dev, zm->vpt, 2u, &zm->moe_ctx) != 0) {
        kont_idwr_zerocopy_file_moe_close(zm); return NULL;
    }

    size_t act_b = (size_t)batch_tokens * (size_t)zm->hidden_dim * sizeof(float);
    size_t ids_b = (size_t)vpt_layers * (size_t)batch_tokens * (size_t)top_k * sizeof(uint32_t);
    size_t wts_b = (size_t)vpt_layers * (size_t)batch_tokens * (size_t)top_k * sizeof(float);
    size_t mid_b = (size_t)batch_tokens * (size_t)top_k * (size_t)zm->ffn_dim * sizeof(float);
    void *px = NULL, *py = NULL, *pi = NULL, *pw = NULL, *pm = NULL;
    zm->buf_x   = kont_metal_new_shared_buffer(zm->mtl_dev, act_b, &px);
    zm->buf_y   = kont_metal_new_shared_buffer(zm->mtl_dev, act_b, &py);
    zm->buf_ids = kont_metal_new_shared_buffer(zm->mtl_dev, ids_b, &pi);
    zm->buf_wts = kont_metal_new_shared_buffer(zm->mtl_dev, wts_b, &pw);
    zm->buf_mid = kont_metal_new_shared_buffer(zm->mtl_dev, mid_b, &pm);
    if (!zm->buf_x || !zm->buf_y || !zm->buf_ids || !zm->buf_wts || !zm->buf_mid) {
        kont_idwr_zerocopy_file_moe_close(zm); return NULL;
    }
    zm->ptr_x = (float *)px; zm->ptr_y = (float *)py;
    zm->ptr_ids = (uint32_t *)pi; zm->ptr_wts = (float *)pw;
    return zm;
}

void kont_idwr_zerocopy_file_moe_close(kont_idwr_zerocopy_file_moe_t *zm) {
    if (!zm) return;
    if (zm->async_started) {
        pthread_mutex_lock(&zm->async_mu);
        zm->async_stop = 1;
        pthread_cond_broadcast(&zm->async_req_cv);
        pthread_mutex_unlock(&zm->async_mu);
        pthread_join(zm->async_thr, NULL);
        pthread_mutex_destroy(&zm->async_mu);
        pthread_cond_destroy(&zm->async_req_cv);
        pthread_cond_destroy(&zm->async_done_cv);
    }
    if (zm->moe_ctx) kont_metal_vpt_moe_destroy(zm->moe_ctx);
    if (zm->vpt) kont_emmu_gpu_vpt_destroy(zm->vpt);
    if (zm->buf_x) kont_metal_release_obj(zm->buf_x);
    if (zm->buf_y) kont_metal_release_obj(zm->buf_y);
    if (zm->buf_ids) kont_metal_release_obj(zm->buf_ids);
    if (zm->buf_wts) kont_metal_release_obj(zm->buf_wts);
    if (zm->buf_mid) kont_metal_release_obj(zm->buf_mid);
    for (uint32_t b = 0u; b < 2u; ++b) {
        for (uint32_t i = 0u; i < ZC_BANK_STRATA; ++i) {
            zc_unmap_stratum_host(&zm->banks[b].host_strata[i], 0);
        }
    }
    for (uint32_t s = 0u; s < ZC_MAX_STRATA; ++s) {
        zc_unmap_stratum_host(&zm->strata[s], 0);
    }
    if (zm->sentinel_mtl) kont_metal_release_nocopy(zm->sentinel_mtl);
    if (zm->sentinel_ptr) (void)munmap(zm->sentinel_ptr, zm->page_size);
    if (zm->mtl_queue) kont_metal_release_obj(zm->mtl_queue);
    if (zm->mtl_dev) kont_metal_release_obj(zm->mtl_dev);
    free(zm);
}

static void zc_init_acts(kont_idwr_zerocopy_file_moe_t *zm, float amp) {
    for (uint32_t b = 0u; b < zm->batch_tokens; ++b) {
        float *xr = zm->ptr_x + (size_t)b * (size_t)zm->hidden_dim;
        float *yr = zm->ptr_y + (size_t)b * (size_t)zm->hidden_dim;
        for (uint32_t d = 0u; d < zm->hidden_dim; ++d) {
            xr[d] = amp * sinf((float)(d + 1u) * 0.013f + (float)b * 0.002f);
            yr[d] = 0.0f;
        }
    }
}

static void zc_fill_ids_wts(kont_idwr_zerocopy_file_moe_t *zm, uint32_t slot_li,
                            const uint32_t *eids, uint32_t top_k, float wv) {
    size_t base = (size_t)slot_li * (size_t)zm->batch_tokens * (size_t)top_k;
    for (uint32_t b = 0u; b < zm->batch_tokens; ++b) {
        for (uint32_t k = 0u; k < top_k; ++k) {
            zm->ptr_ids[base + (size_t)b * top_k + k] = eids[k];
            zm->ptr_wts[base + (size_t)b * top_k + k] = wv;
        }
    }
}

int32_t kont_idwr_zerocopy_file_moe_run(kont_idwr_zerocopy_file_moe_t *zm,
                                        const uint32_t *layer_eids_flat,
                                        uint32_t top_k,
                                        uint32_t release_pages_after,
                                        double out_f64_6[6],
                                        uint64_t out_u64_12[12]) {
    if (!zm || !layer_eids_flat || top_k == 0u || top_k > zm->max_top_k ||
        !out_f64_6 || !out_u64_12) {
        return 0;
    }
    size_t act_elems = (size_t)zm->batch_tokens * (size_t)zm->hidden_dim;
    float inv_k = 1.0f / (float)top_k;
    double gpu_ms_sum = 0.0, map_ms_sum = 0.0;
    uint64_t total_weight_bytes = 0ULL;
    uint64_t peak_phys_mb = 0ULL, peak_mtl_mb = 0ULL;
    uint32_t cmd_buffers = 0u;

    if (zm->mode == 1u) {
        /* Mode 1 (ZC_FULL_FILE_1CB): ALL 30L/40L in ONE Metal 3 AMX CommandBuffer, 0 copies! */
        zc_init_acts(zm, 0.5f);
        double t0 = zc_now_us();
        for (uint32_t L = 0u; L < zm->total_layers; ++L) {
            const uint32_t *eids = layer_eids_flat + (size_t)L * (size_t)top_k;
            for (uint32_t j = 0u; j < top_k; ++j) {
                kont_idwr_expert_file_loc_t loc;
                if (!kont_idwr_sparse_pager_locate_expert_tensors(zm->pager, L, eids[j], &loc)) return 0;
                uint32_t gs = (uint32_t)(loc.gate_file_off / ZC_WIN_STEP_BYTES);
                uint32_t us = (uint32_t)(loc.up_file_off   / ZC_WIN_STEP_BYTES);
                uint32_t ds = (uint32_t)(loc.down_file_off / ZC_WIN_STEP_BYTES);
                if (gs >= zm->n_strata || us >= zm->n_strata || ds >= zm->n_strata) return 0;
                kont_gpu_expert_pte_t pte;
                memset(&pte, 0, sizeof(pte));
                pte.gate_gpu_va     = zm->strata[gs].gpu_va + (loc.gate_file_off - zm->strata[gs].file_off);
                pte.up_gpu_va       = zm->strata[us].gpu_va + (loc.up_file_off   - zm->strata[us].file_off);
                pte.down_gpu_va     = zm->strata[ds].gpu_va + (loc.down_file_off - zm->strata[ds].file_off);
                pte.gate_bytes      = loc.gate_bytes;
                pte.up_bytes        = loc.up_bytes;
                pte.down_bytes      = loc.down_bytes;
                pte.stratum_id      = gs;
                pte.up_stratum_id   = us;
                pte.down_stratum_id = ds;
                pte.dtype_flags     = KONT_GPU_VPT_PER_TENSOR_STRATA_BIT |
                                      KONT_GPU_VPT_PACK_DTYPES(loc.gate_vpt_dtype, loc.up_vpt_dtype, loc.down_vpt_dtype);
                kont_residency_cmd_t c = zc_cmd(zm->n_strata, gs);
                if (kont_emmu_gpu_vpt_stage_pte(zm->vpt, &c, L, eids[j], &pte, zm->gpu_epoch) != 0) return 0;
                total_weight_bytes += (uint64_t)loc.total_bytes;
            }
            zc_fill_ids_wts(zm, L, eids, top_k, inv_k);
        }
        kont_residency_cmd_t cp = zc_cmd(zm->n_strata, 0u);
        uint32_t ab = 0u;
        if (kont_emmu_gpu_vpt_publish_bank(zm->vpt, &cp, zm->gpu_epoch, &ab) != 0) return 0;
        ++zm->gpu_epoch;
        if (kont_metal_vpt_moe_dispatch_multilayer_amx(
                zm->moe_ctx, zm->mtl_queue, 0u, zm->total_layers, zm->batch_tokens, top_k,
                zm->hidden_dim, zm->ffn_dim, zm->act_kind,
                zm->buf_x, zm->buf_y, zm->buf_ids, zm->buf_wts, zm->buf_mid,
                zm->gpu_epoch, &gpu_ms_sum) != 0) return 0;
        cmd_buffers = 1u;
        double wall_ms = (zc_now_us() - t0) / 1000.0;
        peak_phys_mb = kont_idwr_process_phys_footprint_kb() / 1024ULL;
        peak_mtl_mb  = kont_metal_device_allocated_bytes(zm->mtl_dev) / (1024ULL * 1024ULL);
        if (release_pages_after) {
            for (uint32_t s = 0u; s < zm->n_strata; ++s) {
                if (zm->strata[s].active) {
                    (void)madvise(zm->strata[s].map_ptr, zm->strata[s].map_len, MADV_DONTNEED);
                }
            }
        }
        const float *fy = (((zm->total_layers - 1u) & 1u) == 0u) ? zm->ptr_y : zm->ptr_x;
        zc_write_metrics(zm, fy, act_elems, wall_ms, gpu_ms_sum, 0.0, cmd_buffers,
                         peak_phys_mb, peak_mtl_mb, total_weight_bytes, zm->n_strata,
                         out_f64_6, out_u64_12);
        return 1;
    }

    if (zm->mode == 2u) {
        /* Mode 2 (ZC_ASYNC_MICRO_RING): True E-Core Double-Buffered Async Zero-Copy Direct-File
         * Ping-Pong (`Bank 0: strata 1..24` || `Bank 1: strata 25..48`):
         *   GPU runs Layer L out of `gpu_bank` WHILE E-Core pthread concurrently unmaps old
         *   Layer L-1 in `io_bank` AND maps + `F_RDADVISE`s Layer L+1 into `io_bank`! */
        zc_init_acts(zm, 0.5f);
        double t_wall0 = zc_now_us();
        uint32_t parity = 0u;
        zc_async_submit(zm, 0u, 0u, layer_eids_flat, top_k, release_pages_after, 0u);
        double tw0 = zc_now_us();
        if (!zc_async_wait(zm, 0u)) return 0;
        map_ms_sum += (zc_now_us() - tw0) / 1000.0;

        for (uint32_t L = 0u; L < zm->total_layers; ++L) {
            uint32_t gb = L & 1u;
            uint32_t ib = gb ^ 1u;
            uint32_t sid_base = 1u + gb * ZC_BANK_STRATA;
            const uint32_t *eids = layer_eids_flat + (size_t)L * (size_t)top_k;

            /* Overlap: submit Layer L+1 (or final unmap) onto `io_bank` BEFORE launching GPU! */
            if (L + 1u < zm->total_layers) {
                zc_async_submit(zm, ib, L + 1u,
                                layer_eids_flat + (size_t)(L + 1u) * (size_t)top_k,
                                top_k, release_pages_after, 0u);
            } else {
                zc_async_submit(zm, ib, 0u, NULL, 0u, release_pages_after, 1u);
            }

            zc_async_bank_t *bk = &zm->banks[gb];
            total_weight_bytes += bk->total_bytes;
            for (uint32_t i = 0u; i < bk->mapped_cnt; ++i) {
                uint32_t sid = sid_base + i;
                kont_residency_cmd_t cr = zc_cmd(sid + 1u, sid);
                if (kont_emmu_gpu_vpt_register_stratum(zm->vpt, &cr, sid, bk->host_strata[i].gpu_va,
                                                       (uint64_t)bk->host_strata[i].map_len,
                                                       bk->host_strata[i].map_ptr, bk->host_strata[i].mtl_buf,
                                                       KONT_RESIDENCY_STRATUM_NATIVE, 0u) != 0) return 0;
            }
            for (uint32_t j = 0u; j < top_k; ++j) {
                kont_residency_cmd_t cs = zc_cmd(sid_base + bk->mapped_cnt, bk->ptes[j].stratum_id);
                if (kont_emmu_gpu_vpt_stage_pte(zm->vpt, &cs, 0u, eids[j], &bk->ptes[j], zm->gpu_epoch) != 0) return 0;
            }
            zc_fill_ids_wts(zm, 0u, eids, top_k, inv_k);
            kont_residency_cmd_t cp = zc_cmd(sid_base + bk->mapped_cnt, 0u);
            uint32_t ab = 0u;
            if (kont_emmu_gpu_vpt_publish_bank(zm->vpt, &cp, zm->gpu_epoch, &ab) != 0) return 0;

            void *w_in  = (parity == 0u) ? zm->buf_x : zm->buf_y;
            void *w_out = (parity == 0u) ? zm->buf_y : zm->buf_x;
            ++zm->gpu_epoch;
            double lgpu = 0.0;
            if (kont_metal_vpt_moe_dispatch_multilayer_amx(
                    zm->moe_ctx, zm->mtl_queue, 0u, 1u, zm->batch_tokens, top_k,
                    zm->hidden_dim, zm->ffn_dim, zm->act_kind,
                    w_in, w_out, zm->buf_ids, zm->buf_wts, zm->buf_mid,
                    zm->gpu_epoch, &lgpu) != 0) return 0;
            gpu_ms_sum += lgpu;
            ++cmd_buffers;
            parity ^= 1u;

            uint64_t cur_phys = kont_idwr_process_phys_footprint_kb() / 1024ULL;
            uint64_t cur_mtl  = kont_metal_device_allocated_bytes(zm->mtl_dev) / (1024ULL * 1024ULL);
            if (cur_phys > peak_phys_mb) peak_phys_mb = cur_phys;
            if (cur_mtl  > peak_mtl_mb)  peak_mtl_mb  = cur_mtl;

            /* Instant VPT metadata retire ONLY; actual slow `munmap`/`release` runs on E-Core thread! */
            if (!zc_retire_layer_ptes_to_sentinel(zm, eids, top_k, sid_base, sid_base + bk->mapped_cnt)) return 0;

            double tw1 = zc_now_us();
            if (!zc_async_wait(zm, ib)) return 0;
            map_ms_sum += (zc_now_us() - tw1) / 1000.0;
        }
        /* Final cleanup of last active bank's host strata */
        uint32_t last_b = (zm->total_layers - 1u) & 1u;
        zc_async_submit(zm, last_b, 0u, NULL, 0u, release_pages_after, 1u);
        (void)zc_async_wait(zm, last_b);

        double wall_ms = (zc_now_us() - t_wall0) / 1000.0;
        const float *fy = (parity == 0u) ? zm->ptr_x : zm->ptr_y;
        zc_write_metrics(zm, fy, act_elems, wall_ms, gpu_ms_sum, map_ms_sum, cmd_buffers,
                         peak_phys_mb, peak_mtl_mb, total_weight_bytes, 1u + 2u * ZC_BANK_STRATA,
                         out_f64_6, out_u64_12);
        return 1;
    }

    /* Mode 0 (ZC_MICRO_STREAM): Per-layer exact sub-file 16 KiB-aligned bytesNoCopy streaming!
     * Keeps BOTH phys_footprint AND MTLDevice.currentAllocatedSize ultra-low (< 64 MiB)! */
    zc_init_acts(zm, 0.5f);
    double t_wall0 = zc_now_us();
    uint32_t parity = 0u;
    for (uint32_t L = 0u; L < zm->total_layers; ++L) {
        const uint32_t *eids = layer_eids_flat + (size_t)L * (size_t)top_k;
        /* Async NVMe F_RDADVISE lookahead for Layer L+1 while GPU prepares Layer L */
        if (L + 1u < zm->total_layers) {
            const uint32_t *neids = layer_eids_flat + (size_t)(L + 1u) * (size_t)top_k;
            for (uint32_t j = 0u; j < top_k; ++j) {
                kont_idwr_expert_file_loc_t nloc;
                if (kont_idwr_sparse_pager_locate_expert_tensors(zm->pager, L + 1u, neids[j], &nloc)) {
                    zc_rdadvise_slice(zm->fd, nloc.gate_file_off, nloc.gate_bytes);
                    if (nloc.up_file_off != nloc.gate_file_off + nloc.gate_bytes) {
                        zc_rdadvise_slice(zm->fd, nloc.up_file_off, nloc.up_bytes);
                    }
                    zc_rdadvise_slice(zm->fd, nloc.down_file_off, nloc.down_bytes);
                }
            }
        }

        double tm0 = zc_now_us();
        uint32_t next_sid = 1u;
        for (uint32_t j = 0u; j < top_k; ++j) {
            kont_idwr_expert_file_loc_t loc;
            if (!kont_idwr_sparse_pager_locate_expert_tensors(zm->pager, L, eids[j], &loc)) return 0;
            uint32_t gs = 0u, us = 0u, ds = 0u;
            uint64_t gd = 0ULL, ud = 0ULL, dd = 0ULL;
            /* If gate & up are contiguous (e.g. Gemma gate_up), map ONE combined stratum! */
            if (loc.up_file_off == loc.gate_file_off + (uint64_t)loc.gate_bytes) {
                gs = next_sid++;
                us = gs;
                if (!zc_map_file_stratum(zm, gs, loc.gate_file_off,
                                         (uint64_t)loc.gate_bytes + (uint64_t)loc.up_bytes, &gd)) return 0;
                ud = gd + (uint64_t)loc.gate_bytes;
            } else {
                gs = next_sid++;
                if (!zc_map_file_stratum(zm, gs, loc.gate_file_off, loc.gate_bytes, &gd)) return 0;
                us = next_sid++;
                if (!zc_map_file_stratum(zm, us, loc.up_file_off, loc.up_bytes, &ud)) return 0;
            }
            ds = next_sid++;
            if (!zc_map_file_stratum(zm, ds, loc.down_file_off, loc.down_bytes, &dd)) return 0;

            kont_gpu_expert_pte_t pte;
            memset(&pte, 0, sizeof(pte));
            pte.gate_gpu_va     = zm->strata[gs].gpu_va + gd;
            pte.up_gpu_va       = zm->strata[us].gpu_va + ud;
            pte.down_gpu_va     = zm->strata[ds].gpu_va + dd;
            pte.gate_bytes      = loc.gate_bytes;
            pte.up_bytes        = loc.up_bytes;
            pte.down_bytes      = loc.down_bytes;
            pte.stratum_id      = gs;
            pte.up_stratum_id   = us;
            pte.down_stratum_id = ds;
            pte.dtype_flags     = KONT_GPU_VPT_PER_TENSOR_STRATA_BIT |
                                  KONT_GPU_VPT_PACK_DTYPES(loc.gate_vpt_dtype, loc.up_vpt_dtype, loc.down_vpt_dtype);
            kont_residency_cmd_t c = zc_cmd(next_sid, gs);
            if (kont_emmu_gpu_vpt_stage_pte(zm->vpt, &c, 0u, eids[j], &pte, zm->gpu_epoch) != 0) return 0;
            total_weight_bytes += (uint64_t)loc.total_bytes;
        }
        map_ms_sum += (zc_now_us() - tm0) / 1000.0;

        zc_fill_ids_wts(zm, 0u, eids, top_k, inv_k);
        kont_residency_cmd_t cp = zc_cmd(next_sid, 0u);
        uint32_t ab = 0u;
        if (kont_emmu_gpu_vpt_publish_bank(zm->vpt, &cp, zm->gpu_epoch, &ab) != 0) return 0;

        void *w_in  = (parity == 0u) ? zm->buf_x : zm->buf_y;
        void *w_out = (parity == 0u) ? zm->buf_y : zm->buf_x;
        ++zm->gpu_epoch;
        double lgpu = 0.0;
        if (kont_metal_vpt_moe_dispatch_multilayer_amx(
                zm->moe_ctx, zm->mtl_queue, 0u, 1u, zm->batch_tokens, top_k,
                zm->hidden_dim, zm->ffn_dim, zm->act_kind,
                w_in, w_out, zm->buf_ids, zm->buf_wts, zm->buf_mid,
                zm->gpu_epoch, &lgpu) != 0) return 0;
        gpu_ms_sum += lgpu;
        ++cmd_buffers;
        parity ^= 1u;

        uint64_t cur_phys = kont_idwr_process_phys_footprint_kb() / 1024ULL;
        uint64_t cur_mtl  = kont_metal_device_allocated_bytes(zm->mtl_dev) / (1024ULL * 1024ULL);
        if (cur_phys > peak_phys_mb) peak_phys_mb = cur_phys;
        if (cur_mtl  > peak_mtl_mb)  peak_mtl_mb  = cur_mtl;

        /* Instant QSBR unreference -> retire -> release bytesNoCopy + munmap! */
        if (!zc_retire_layer_ptes_to_sentinel(zm, eids, top_k, 1u, next_sid)) return 0;
        for (uint32_t s = 1u; s < next_sid; ++s) {
            zc_unmap_stratum_host(&zm->strata[s], (int)release_pages_after);
        }
    }

    double wall_ms = (zc_now_us() - t_wall0) / 1000.0;
    const float *fy = (parity == 0u) ? zm->ptr_x : zm->ptr_y;
    zc_write_metrics(zm, fy, act_elems, wall_ms, gpu_ms_sum, map_ms_sum, cmd_buffers,
                     peak_phys_mb, peak_mtl_mb, total_weight_bytes, 1u + top_k * 3u,
                     out_f64_6, out_u64_12);
    return 1;
}
