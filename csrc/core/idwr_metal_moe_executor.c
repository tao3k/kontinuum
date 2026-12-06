/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 24–25: End-to-End Zero-Copy `F_NOCACHE` -> `MTLBuffer(bytesNoCopy)` ->
 * Real Apple Silicon Metal 3 AMX Sparse MoE Executor (`REQ-IDWR-21..22`, `< 700L`):
 *   - ZERO handwritten Metal shaders (`HANDWRITTEN_METAL_SHADERS == 0`):
 *     binds 3 open GPU VPT strata (`stratum 0/1` = 2x 32 MiB Ping-Pong DMA slots,
 *     `stratum 2` = bounded Unified-Memory L1 Slab Arena via `bytesNoCopy`).
 *   - ZERO `memcpy` on EVERY L1 Hit (`l1_hit_memcpy_bytes == 0`): GPU AMX kernels
 *     read hot experts directly out of Unified L1 Slab Stratum 2 via 64-bit `gpuAddress`.
 *   - Single-CommandBuffer Fused Multi-Layer Metal 3 AMX (`run_fused_wave`):
 *     dispatches contiguous 100%-L1-Slab layer runs in ONE Metal command buffer
 *     with ZERO inter-layer CPU-GPU sync; mixed drift layers stream ONLY missed
 *     experts into Ping-Pong Stratum 0/1 while hot experts stay zero-copy in Stratum 2.
 */

#include "kont_idwr_head.h"
#include "kont_idwr_mesh.h"
#include "kont_emmu_gpu_vpt.h"
#include "kont_metal_vpt_moe.h"

#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define EXEC_SLOT_BYTES   (32u * 1024u * 1024u)
#define EXEC_SLAB_MAX     512u
#define EXEC_MAX_TOPK     16u
#define EXEC_N_STRATA     3u
#define EXEC_L1_STRATUM   2u

typedef struct {
    uint32_t valid;
    uint32_t layer_idx;
    uint32_t expert_id;
    uint32_t freq;
    uint64_t last_tick;
    uint32_t slab_off;
    kont_idwr_expert_tensor_layout_t layout;
} slab_l1_entry_t;

typedef struct {
    uint32_t expert_id;
    uint32_t stratum_id;
    uint32_t base_off;
    kont_idwr_expert_tensor_layout_t layout;
} slot_expert_rec_t;

typedef struct {
    uint32_t          pending;
    uint32_t          done;
    uint32_t          ok;
    uint32_t          layer_idx;
    const uint32_t   *expert_ids;
    uint32_t          n_experts;
    uint32_t          promote_l1;
    uint32_t          filled_bytes;
    uint32_t          hits;
    uint32_t          misses;
    slot_expert_rec_t recs[EXEC_MAX_TOPK];
} exec_slot_job_t;

struct kont_idwr_metal_moe_exec {
    kont_idwr_sparse_pager_t *pager;
    size_t                    page_size;
    uint32_t                  n_layers;
    uint32_t                  n_experts;
    uint32_t                  hidden_dim;
    uint32_t                  ffn_dim;
    uint32_t                  act_kind;
    uint32_t                  dtype_flags_packed;
    uint32_t                  batch_tokens;
    uint32_t                  max_top_k;

    void                     *mtl_dev;
    void                     *mtl_queue;
    uint8_t                  *slot_mem[2];
    void                     *slot_mtl[2];
    uint64_t                  slot_gpu_addr[2];

    /* Phase 25: Zero-Copy Unified L1 Slab Arena (GPU VPT Stratum 2) */
    uint8_t                  *l1_slab_mem;
    void                     *l1_slab_mtl;
    uint64_t                  l1_slab_gpu_addr;
    size_t                    l1_cap_bytes;
    uint32_t                  l1_cap_mb;
    uint32_t                  slab_stride;
    uint32_t                  slab_cap_slots;
    uint32_t                  slab_used_slots;
    uint64_t                  tick;
    uint64_t                  l1_evictions;
    slab_l1_entry_t           slab[EXEC_SLAB_MAX];

    kont_emmu_gpu_vpt_t      *vpt;
    kont_metal_vpt_moe_ctx_t *moe_ctx;
    uint64_t                  gpu_epoch;
    uint32_t                  wt_cal_done;
    float                     layer_wt_scale[64];

    void                     *buf_x;
    float                    *ptr_x;
    void                     *buf_y;
    float                    *ptr_y;
    void                     *buf_ids;
    uint32_t                 *ptr_ids;
    void                     *buf_wts;
    float                    *ptr_wts;
    void                     *buf_mid;

    pthread_t                 worker;
    pthread_mutex_t           mu;
    pthread_cond_t            cv_req;
    pthread_cond_t            cv_done;
    int                       stop;
    int                       worker_started;
    exec_slot_job_t           jobs[2];
};

static double exec_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static kont_residency_cmd_t exec_make_cmd(uint32_t target_stratum) {
    kont_residency_cmd_t c;
    c.contract_version = KONT_RESIDENCY_CONTRACT_VER;
    c.plane_origin = KONT_PLANE_2_SCHEME_POLICY;
    c.open_strata_count = EXEC_N_STRATA;
    c.target_stratum_id = target_stratum;
    c.zero_hotpath_callback = 1u;
    c.lookahead_depth = 1u;
    c.cooldown_epochs = 0u;
    return c;
}

static int slab_find_idx(const kont_idwr_metal_moe_exec_t *ex, uint32_t layer_idx, uint32_t expert_id) {
    for (uint32_t i = 0u; i < ex->slab_cap_slots; ++i) {
        if (ex->slab[i].valid && ex->slab[i].layer_idx == layer_idx && ex->slab[i].expert_id == expert_id) {
            return (int)i;
        }
    }
    return -1;
}

/* Allocate or LFU-evict a Zero-Copy L1 Slab slot and load directly via F_NOCACHE (0 heap copy!). */
static int slab_load_direct_nocache(kont_idwr_metal_moe_exec_t *ex,
                                    uint32_t layer_idx, uint32_t expert_id,
                                    int *out_slot_idx) {
    int cur = slab_find_idx(ex, layer_idx, expert_id);
    if (cur >= 0) {
        ++ex->slab[cur].freq;
        ex->slab[cur].last_tick = ++ex->tick;
        if (out_slot_idx) *out_slot_idx = cur;
        return 1;
    }
    int slot = -1;
    for (uint32_t i = 0u; i < ex->slab_cap_slots; ++i) {
        if (!ex->slab[i].valid) { slot = (int)i; break; }
    }
    int evicted = 0;
    if (slot < 0) {
        for (uint32_t i = 0u; i < ex->slab_cap_slots; ++i) {
            if (!ex->slab[i].valid) continue;
            if (slot < 0 ||
                ex->slab[i].freq < ex->slab[slot].freq ||
                (ex->slab[i].freq == ex->slab[slot].freq && ex->slab[i].last_tick < ex->slab[slot].last_tick)) {
                slot = (int)i;
            }
        }
        evicted = 1;
    }
    if (slot < 0) return 0;
    uint32_t soff = (uint32_t)slot * ex->slab_stride;
    kont_idwr_expert_tensor_layout_t lay;
    if (!kont_idwr_sparse_pager_copy_expert_tensors_nocache(
            ex->pager, layer_idx, expert_id, ex->l1_slab_mem + soff, ex->slab_stride, &lay)) {
        return 0;
    }
    if (evicted) ++ex->l1_evictions;
    else ++ex->slab_used_slots;
    ex->slab[slot].valid = 1u;
    ex->slab[slot].layer_idx = layer_idx;
    ex->slab[slot].expert_id = expert_id;
    ex->slab[slot].freq = 1u;
    ex->slab[slot].last_tick = ++ex->tick;
    ex->slab[slot].slab_off = soff;
    ex->slab[slot].layout = lay;
    if (out_slot_idx) *out_slot_idx = slot;
    return 1;
}

/* Fill layer experts with ZERO memcpy on L1 hits (hot -> Stratum 2, cold -> Ping-Pong or direct Slab). */
static int exec_stage_layer_experts(kont_idwr_metal_moe_exec_t *ex, uint32_t pingpong_slot,
                                    uint32_t layer_idx, const uint32_t *eids, uint32_t n_eids,
                                    uint32_t promote_l1, exec_slot_job_t *out_job) {
    if (n_eids == 0u || n_eids > EXEC_MAX_TOPK) return 0;
    uint8_t *dst = ex->slot_mem[pingpong_slot];
    size_t pp_off = 0u;
    uint32_t hits = 0u, misses = 0u;
    size_t total_expert_bytes = 0u;

    for (uint32_t j = 0u; j < n_eids; ++j) {
        uint32_t eid = eids[j];
        int sidx = slab_find_idx(ex, layer_idx, eid);
        if (sidx >= 0) {
            /* TRUE ZERO-COPY L1 HIT: 0 B memcpy! Point PTE straight at Stratum 2! */
            slab_l1_entry_t *ent = &ex->slab[sidx];
            ++ent->freq;
            ent->last_tick = ++ex->tick;
            out_job->recs[j].expert_id = eid;
            out_job->recs[j].stratum_id = EXEC_L1_STRATUM;
            out_job->recs[j].base_off = ent->slab_off;
            out_job->recs[j].layout = ent->layout;
            total_expert_bytes += (size_t)ent->layout.total_bytes;
            ++hits;
        } else if (promote_l1) {
            int new_idx = -1;
            if (!slab_load_direct_nocache(ex, layer_idx, eid, &new_idx)) return 0;
            slab_l1_entry_t *ent = &ex->slab[new_idx];
            out_job->recs[j].expert_id = eid;
            out_job->recs[j].stratum_id = EXEC_L1_STRATUM;
            out_job->recs[j].base_off = ent->slab_off;
            out_job->recs[j].layout = ent->layout;
            total_expert_bytes += (size_t)ent->layout.total_bytes;
            ++misses;
        } else {
            pp_off = (pp_off + 63u) & ~(size_t)63u;
            kont_idwr_expert_tensor_layout_t lay;
            if (!kont_idwr_sparse_pager_copy_expert_tensors_nocache(
                    ex->pager, layer_idx, eid, dst + pp_off, EXEC_SLOT_BYTES - pp_off, &lay)) {
                return 0;
            }
            out_job->recs[j].expert_id = eid;
            out_job->recs[j].stratum_id = pingpong_slot;
            out_job->recs[j].base_off = (uint32_t)pp_off;
            out_job->recs[j].layout = lay;
            pp_off += (size_t)lay.total_bytes;
            total_expert_bytes += (size_t)lay.total_bytes;
            ++misses;
        }
    }
    out_job->filled_bytes = (uint32_t)(pp_off > 0u ? pp_off : total_expert_bytes);
    out_job->hits = hits;
    out_job->misses = misses;
    return 1;
}

static void *exec_worker_main(void *arg) {
    kont_idwr_metal_moe_exec_t *ex = (kont_idwr_metal_moe_exec_t *)arg;
    pthread_mutex_lock(&ex->mu);
    for (;;) {
        while (!ex->stop && !ex->jobs[0].pending && !ex->jobs[1].pending) {
            pthread_cond_wait(&ex->cv_req, &ex->mu);
        }
        if (ex->stop) break;
        uint32_t s = ex->jobs[0].pending ? 0u : 1u;
        uint32_t layer_idx = ex->jobs[s].layer_idx;
        const uint32_t *eids = ex->jobs[s].expert_ids;
        uint32_t ne = ex->jobs[s].n_experts;
        uint32_t prom = ex->jobs[s].promote_l1;
        ex->jobs[s].pending = 0u;
        exec_slot_job_t tmp;
        memset(&tmp, 0, sizeof(tmp));
        int ok = exec_stage_layer_experts(ex, s, layer_idx, eids, ne, prom, &tmp);
        ex->jobs[s].ok = (uint32_t)ok;
        ex->jobs[s].filled_bytes = tmp.filled_bytes;
        ex->jobs[s].hits = tmp.hits;
        ex->jobs[s].misses = tmp.misses;
        memcpy(ex->jobs[s].recs, tmp.recs, sizeof(tmp.recs));
        ex->jobs[s].done = 1u;
        pthread_cond_broadcast(&ex->cv_done);
    }
    pthread_mutex_unlock(&ex->mu);
    return NULL;
}

kont_idwr_metal_moe_exec_t *kont_idwr_metal_moe_exec_open(kont_idwr_sparse_pager_t *pager,
                                                          uint32_t n_layers,
                                                          uint32_t l1_cap_mb,
                                                          uint32_t batch_tokens,
                                                          uint32_t top_k) {
    if (!pager || n_layers == 0u || l1_cap_mb < 64u || l1_cap_mb > 1024u ||
        batch_tokens == 0u || top_k == 0u || top_k > EXEC_MAX_TOPK) {
        return NULL;
    }
    kont_idwr_metal_moe_exec_t *ex = (kont_idwr_metal_moe_exec_t *)calloc(1u, sizeof(*ex));
    if (!ex) return NULL;
    long ps = sysconf(_SC_PAGESIZE);
    ex->pager = pager;
    ex->page_size = (ps > 0) ? (size_t)ps : 16384u;
    ex->n_layers = n_layers;
    ex->batch_tokens = batch_tokens;
    ex->max_top_k = top_k;
    ex->l1_cap_mb = l1_cap_mb;
    ex->l1_cap_bytes = (size_t)l1_cap_mb * 1024u * 1024u;
    pthread_mutex_init(&ex->mu, NULL);
    pthread_cond_init(&ex->cv_req, NULL);
    pthread_cond_init(&ex->cv_done, NULL);

    for (uint32_t s = 0u; s < 2u; ++s) {
        void *p = NULL;
        if (posix_memalign(&p, ex->page_size, EXEC_SLOT_BYTES) != 0 || !p) {
            kont_idwr_metal_moe_exec_close(ex); return NULL;
        }
        memset(p, 0, EXEC_SLOT_BYTES);
        ex->slot_mem[s] = (uint8_t *)p;
        ex->slot_mtl[s] = kont_metal_wrap_bytes_nocopy(p, EXEC_SLOT_BYTES);
        if (!ex->slot_mtl[s]) { kont_idwr_metal_moe_exec_close(ex); return NULL; }
        ex->slot_gpu_addr[s] = kont_metal_nocopy_gpu_addr(ex->slot_mtl[s]);
        if (ex->slot_gpu_addr[s] == 0ULL) { kont_idwr_metal_moe_exec_close(ex); return NULL; }
    }

    kont_idwr_expert_tensor_layout_t probe;
    if (!kont_idwr_sparse_pager_copy_expert_tensors_nocache(pager, 0u, 0u, ex->slot_mem[0], EXEC_SLOT_BYTES, &probe)) {
        kont_idwr_metal_moe_exec_close(ex); return NULL;
    }
    ex->hidden_dim = probe.hidden_dim;
    ex->ffn_dim = probe.ffn_dim;
    ex->act_kind = probe.act_kind;
    ex->n_experts = probe.n_experts_layer;
    ex->dtype_flags_packed = KONT_GPU_VPT_PACK_DTYPES(
        probe.gate_vpt_dtype, probe.up_vpt_dtype, probe.down_vpt_dtype);

    /* Allocate Zero-Copy Unified L1 Slab Arena (VPT Stratum 2) */
    ex->slab_stride = (probe.total_bytes + 4095u) & ~4095u;
    if (ex->slab_stride == 0u) { kont_idwr_metal_moe_exec_close(ex); return NULL; }
    uint32_t cap_slots = (uint32_t)(ex->l1_cap_bytes / (size_t)ex->slab_stride);
    if (cap_slots > EXEC_SLAB_MAX) cap_slots = EXEC_SLAB_MAX;
    if (cap_slots < 16u) { kont_idwr_metal_moe_exec_close(ex); return NULL; }
    ex->slab_cap_slots = cap_slots;

    void *slab_ptr = NULL;
    if (posix_memalign(&slab_ptr, ex->page_size, ex->l1_cap_bytes) != 0 || !slab_ptr) {
        kont_idwr_metal_moe_exec_close(ex); return NULL;
    }
    ex->l1_slab_mem = (uint8_t *)slab_ptr;
    ex->l1_slab_mtl = kont_metal_wrap_bytes_nocopy(slab_ptr, ex->l1_cap_bytes);
    if (!ex->l1_slab_mtl) { kont_idwr_metal_moe_exec_close(ex); return NULL; }
    ex->l1_slab_gpu_addr = kont_metal_nocopy_gpu_addr(ex->l1_slab_mtl);
    if (ex->l1_slab_gpu_addr == 0ULL) { kont_idwr_metal_moe_exec_close(ex); return NULL; }

    ex->mtl_dev = kont_metal_default_device();
    ex->mtl_queue = kont_metal_new_command_queue(ex->mtl_dev);
    if (!ex->mtl_dev || !ex->mtl_queue) { kont_idwr_metal_moe_exec_close(ex); return NULL; }

    kont_residency_cmd_t cmd0 = exec_make_cmd(0u);
    if (kont_emmu_gpu_vpt_create(&cmd0, n_layers, ex->n_experts, EXEC_N_STRATA, 2u,
                                 (uint64_t)ex->page_size, &ex->vpt) != 0) {
        kont_idwr_metal_moe_exec_close(ex); return NULL;
    }
    for (uint32_t s = 0u; s < 2u; ++s) {
        kont_residency_cmd_t cs = exec_make_cmd(s);
        if (kont_emmu_gpu_vpt_register_stratum(ex->vpt, &cs, s, ex->slot_gpu_addr[s],
                                               (uint64_t)EXEC_SLOT_BYTES, ex->slot_mem[s],
                                               ex->slot_mtl[s], KONT_RESIDENCY_STRATUM_NATIVE, 0u) != 0) {
            kont_idwr_metal_moe_exec_close(ex); return NULL;
        }
    }
    kont_residency_cmd_t c2 = exec_make_cmd(EXEC_L1_STRATUM);
    if (kont_emmu_gpu_vpt_register_stratum(ex->vpt, &c2, EXEC_L1_STRATUM, ex->l1_slab_gpu_addr,
                                           (uint64_t)ex->l1_cap_bytes, ex->l1_slab_mem,
                                           ex->l1_slab_mtl, KONT_RESIDENCY_STRATUM_NATIVE, 0u) != 0) {
        kont_idwr_metal_moe_exec_close(ex); return NULL;
    }
    if (kont_metal_vpt_moe_create(ex->mtl_dev, ex->vpt, 2u, &ex->moe_ctx) != 0) {
        kont_idwr_metal_moe_exec_close(ex); return NULL;
    }

    size_t act_bytes = (size_t)batch_tokens * (size_t)ex->hidden_dim * sizeof(float);
    size_t ids_bytes = (size_t)n_layers * (size_t)batch_tokens * (size_t)top_k * sizeof(uint32_t);
    size_t wts_bytes = (size_t)n_layers * (size_t)batch_tokens * (size_t)top_k * sizeof(float);
    size_t mid_bytes = (size_t)batch_tokens * (size_t)top_k * (size_t)ex->ffn_dim * sizeof(float);
    void *px = NULL, *py = NULL, *pi = NULL, *pw = NULL, *pm = NULL;
    ex->buf_x   = kont_metal_new_shared_buffer(ex->mtl_dev, act_bytes, &px);
    ex->buf_y   = kont_metal_new_shared_buffer(ex->mtl_dev, act_bytes, &py);
    ex->buf_ids = kont_metal_new_shared_buffer(ex->mtl_dev, ids_bytes, &pi);
    ex->buf_wts = kont_metal_new_shared_buffer(ex->mtl_dev, wts_bytes, &pw);
    ex->buf_mid = kont_metal_new_shared_buffer(ex->mtl_dev, mid_bytes, &pm);
    if (!ex->buf_x || !ex->buf_y || !ex->buf_ids || !ex->buf_wts || !ex->buf_mid) {
        kont_idwr_metal_moe_exec_close(ex); return NULL;
    }
    ex->ptr_x = (float *)px;
    ex->ptr_y = (float *)py;
    ex->ptr_ids = (uint32_t *)pi;
    ex->ptr_wts = (float *)pw;

    if (pthread_create(&ex->worker, NULL, exec_worker_main, ex) != 0) {
        kont_idwr_metal_moe_exec_close(ex); return NULL;
    }
    ex->worker_started = 1;
    return ex;
}

void kont_idwr_metal_moe_exec_close(kont_idwr_metal_moe_exec_t *ex) {
    if (!ex) return;
    if (ex->worker_started) {
        pthread_mutex_lock(&ex->mu);
        ex->stop = 1;
        pthread_cond_broadcast(&ex->cv_req);
        pthread_mutex_unlock(&ex->mu);
        pthread_join(ex->worker, NULL);
    }
    pthread_mutex_destroy(&ex->mu);
    pthread_cond_destroy(&ex->cv_req);
    pthread_cond_destroy(&ex->cv_done);
    if (ex->moe_ctx) kont_metal_vpt_moe_destroy(ex->moe_ctx);
    if (ex->vpt) kont_emmu_gpu_vpt_destroy(ex->vpt);
    if (ex->buf_x) kont_metal_release_obj(ex->buf_x);
    if (ex->buf_y) kont_metal_release_obj(ex->buf_y);
    if (ex->buf_ids) kont_metal_release_obj(ex->buf_ids);
    if (ex->buf_wts) kont_metal_release_obj(ex->buf_wts);
    if (ex->buf_mid) kont_metal_release_obj(ex->buf_mid);
    if (ex->l1_slab_mtl) kont_metal_release_nocopy(ex->l1_slab_mtl);
    free(ex->l1_slab_mem);
    for (uint32_t s = 0u; s < 2u; ++s) {
        if (ex->slot_mtl[s]) kont_metal_release_nocopy(ex->slot_mtl[s]);
        free(ex->slot_mem[s]);
    }
    if (ex->mtl_queue) kont_metal_release_obj(ex->mtl_queue);
    if (ex->mtl_dev) kont_metal_release_obj(ex->mtl_dev);
    free(ex);
}

int32_t kont_idwr_metal_moe_exec_prewarm_layer(kont_idwr_metal_moe_exec_t *ex,
                                               uint32_t layer_idx,
                                               const uint32_t *expert_ids,
                                               uint32_t n_experts,
                                               uint32_t *out_warmed,
                                               uint32_t *out_l1_used_mb) {
    if (!ex || !expert_ids || n_experts == 0u || layer_idx >= ex->n_layers) return 0;
    uint32_t warmed = 0u;
    pthread_mutex_lock(&ex->mu);
    for (uint32_t j = 0u; j < n_experts; ++j) {
        if (slab_load_direct_nocache(ex, layer_idx, expert_ids[j], NULL)) ++warmed;
    }
    uint32_t used_mb = (uint32_t)(((uint64_t)ex->slab_used_slots * (uint64_t)ex->slab_stride) / (1024ULL * 1024ULL));
    pthread_mutex_unlock(&ex->mu);
    if (out_warmed) *out_warmed = warmed;
    if (out_l1_used_mb) *out_l1_used_mb = used_mb;
    return 1;
}

static uint64_t exec_stratum_gpu_va(const kont_idwr_metal_moe_exec_t *ex, uint32_t sid) {
    if (sid == EXEC_L1_STRATUM) return ex->l1_slab_gpu_addr;
    return ex->slot_gpu_addr[sid & 1u];
}

static int exec_stage_pte_rec(kont_idwr_metal_moe_exec_t *ex, uint32_t layer,
                              const slot_expert_rec_t *rec) {
    uint64_t base_va = exec_stratum_gpu_va(ex, rec->stratum_id);
    kont_gpu_expert_pte_t pte;
    memset(&pte, 0, sizeof(pte));
    pte.gate_gpu_va = base_va + (uint64_t)rec->base_off + (uint64_t)rec->layout.gate_off;
    pte.up_gpu_va   = base_va + (uint64_t)rec->base_off + (uint64_t)rec->layout.up_off;
    pte.down_gpu_va = base_va + (uint64_t)rec->base_off + (uint64_t)rec->layout.down_off;
    pte.gate_bytes  = rec->layout.gate_bytes;
    pte.up_bytes    = rec->layout.up_bytes;
    pte.down_bytes  = rec->layout.down_bytes;
    pte.stratum_id  = rec->stratum_id;
    pte.dtype_flags = KONT_GPU_VPT_PACK_DTYPES(
        rec->layout.gate_vpt_dtype, rec->layout.up_vpt_dtype, rec->layout.down_vpt_dtype);
    kont_residency_cmd_t cs = exec_make_cmd(rec->stratum_id);
    return kont_emmu_gpu_vpt_stage_pte(ex->vpt, &cs, layer, rec->expert_id, &pte, ex->gpu_epoch) == 0 ? 1 : 0;
}

static void exec_submit_async(kont_idwr_metal_moe_exec_t *ex, uint32_t slot,
                              uint32_t layer, const uint32_t *eids, uint32_t top_k,
                              uint32_t promote_l1) {
    pthread_mutex_lock(&ex->mu);
    ex->jobs[slot].layer_idx = layer;
    ex->jobs[slot].expert_ids = eids;
    ex->jobs[slot].n_experts = top_k;
    ex->jobs[slot].promote_l1 = promote_l1;
    ex->jobs[slot].done = 0u;
    ex->jobs[slot].ok = 0u;
    ex->jobs[slot].pending = 1u;
    pthread_cond_signal(&ex->cv_req);
    pthread_mutex_unlock(&ex->mu);
}

static int exec_wait_async(kont_idwr_metal_moe_exec_t *ex, uint32_t slot, exec_slot_job_t *out_copy) {
    pthread_mutex_lock(&ex->mu);
    while (!ex->jobs[slot].done) {
        pthread_cond_wait(&ex->cv_done, &ex->mu);
    }
    *out_copy = ex->jobs[slot];
    pthread_mutex_unlock(&ex->mu);
    return (int)out_copy->ok;
}

static void exec_fill_ids_wts(kont_idwr_metal_moe_exec_t *ex, uint32_t layer_slot,
                              const uint32_t *eids, uint32_t top_k, float w_val) {
    size_t base = (size_t)layer_slot * (size_t)ex->batch_tokens * (size_t)top_k;
    for (uint32_t b = 0u; b < ex->batch_tokens; ++b) {
        for (uint32_t k = 0u; k < top_k; ++k) {
            ex->ptr_ids[base + (size_t)b * top_k + k] = eids[k];
            ex->ptr_wts[base + (size_t)b * top_k + k] = w_val;
        }
    }
}

int32_t kont_idwr_metal_moe_exec_run_wave(kont_idwr_metal_moe_exec_t *ex,
                                          uint32_t n_layers_run,
                                          const uint32_t *layer_eids_flat,
                                          uint32_t top_k,
                                          uint32_t overlap_enabled,
                                          uint32_t promote_l1,
                                          double out_f64_6[6],
                                          uint64_t out_u64_10[10]) {
    if (!ex || !layer_eids_flat || n_layers_run == 0u || n_layers_run > ex->n_layers ||
        top_k == 0u || top_k > ex->max_top_k || !out_f64_6 || !out_u64_10) {
        return 0;
    }

    size_t act_elems = (size_t)ex->batch_tokens * (size_t)ex->hidden_dim;
    for (size_t i = 0u; i < act_elems; ++i) {
        ex->ptr_x[i] = 0.025f * sinf((float)(i + 1u) * 0.013f);
        ex->ptr_y[i] = 0.0f;
    }

    double t_wall0 = exec_now_us();
    double gpu_ms_sum = 0.0, io_wait_ms_sum = 0.0;
    uint64_t tot_hits = 0ULL, tot_misses = 0ULL, tot_bytes = 0ULL, nan_inf = 0ULL;
    uint32_t req21_all_ok = 1u;
    exec_slot_job_t cur_job;
    memset(&cur_job, 0, sizeof(cur_job));

    if (overlap_enabled) {
        exec_submit_async(ex, 0u, 0u, layer_eids_flat, top_k, promote_l1);
        double tw0 = exec_now_us();
        if (!exec_wait_async(ex, 0u, &cur_job)) return 0;
        io_wait_ms_sum += (exec_now_us() - tw0) / 1000.0;
    }

    for (uint32_t L = 0u; L < n_layers_run; ++L) {
        uint32_t gpu_slot = L & 1u;
        uint32_t io_slot  = gpu_slot ^ 1u;
        const uint32_t *cur_eids = layer_eids_flat + (size_t)L * (size_t)top_k;

        if (!overlap_enabled) {
            double tw0 = exec_now_us();
            pthread_mutex_lock(&ex->mu);
            int ok = exec_stage_layer_experts(ex, gpu_slot, L, cur_eids, top_k, promote_l1, &cur_job);
            pthread_mutex_unlock(&ex->mu);
            io_wait_ms_sum += (exec_now_us() - tw0) / 1000.0;
            if (!ok) return 0;
        } else if (L + 1u < n_layers_run) {
            exec_submit_async(ex, io_slot, L + 1u,
                              layer_eids_flat + (size_t)(L + 1u) * (size_t)top_k,
                              top_k, promote_l1);
        }

        tot_hits += cur_job.hits;
        tot_misses += cur_job.misses;
        tot_bytes += cur_job.filled_bytes;

        for (uint32_t j = 0u; j < top_k; ++j) {
            if (!exec_stage_pte_rec(ex, L, &cur_job.recs[j])) return 0;
        }
        kont_residency_cmd_t cp = exec_make_cmd(gpu_slot);
        uint32_t new_active = 0u;
        if (kont_emmu_gpu_vpt_publish_bank(ex->vpt, &cp, ex->gpu_epoch, &new_active) != 0) return 0;
        uint32_t vpt_staging = new_active ^ 1u;

        exec_fill_ids_wts(ex, 0u, cur_eids, top_k, 1.0f / (float)top_k);

        void *cur_in  = ((L & 1u) == 0u) ? ex->buf_x : ex->buf_y;
        void *cur_out = ((L & 1u) == 0u) ? ex->buf_y : ex->buf_x;
        float *out_f  = ((L & 1u) == 0u) ? ex->ptr_y : ex->ptr_x;
        ++ex->gpu_epoch;
        double layer_gpu_ms = 0.0;
        int rc = kont_metal_vpt_moe_dispatch_multilayer_amx(
            ex->moe_ctx, ex->mtl_queue, L, 1u, ex->batch_tokens, top_k,
            ex->hidden_dim, ex->ffn_dim, ex->act_kind,
            cur_in, cur_out, ex->buf_ids, ex->buf_wts, ex->buf_mid,
            ex->gpu_epoch, &layer_gpu_ms);
        if (rc != 0) return 0;
        gpu_ms_sum += layer_gpu_ms;

        double sum_sq = 0.0;
        for (size_t i = 0u; i < act_elems; ++i) {
            float v = out_f[i];
            if (!isfinite(v)) ++nan_inf;
            else sum_sq += (double)v * (double)v;
        }
        double rms = sqrt(sum_sq / (double)act_elems + 1e-12);
        if (rms > 1e-6 && L + 1u < n_layers_run) {
            float scale = (float)(0.05 / rms);
            for (size_t i = 0u; i < act_elems; ++i) out_f[i] *= scale;
        }

        uint32_t hit_pct_now = (tot_hits + tot_misses > 0ULL)
            ? (uint32_t)((tot_hits * 100ULL) / (tot_hits + tot_misses)) : 0u;
        if (!kont_idwr_metal_moe_markov_admitted(
                1u, gpu_slot, io_slot, new_active, vpt_staging,
                cur_job.filled_bytes, EXEC_SLOT_BYTES, hit_pct_now, (uint32_t)nan_inf)) {
            req21_all_ok = 0u;
        }

        if (overlap_enabled && L + 1u < n_layers_run) {
            double tw0 = exec_now_us();
            if (!exec_wait_async(ex, io_slot, &cur_job)) return 0;
            io_wait_ms_sum += (exec_now_us() - tw0) / 1000.0;
        }
    }

    double wall_ms = (exec_now_us() - t_wall0) / 1000.0;
    const float *final_y = (((n_layers_run - 1u) & 1u) == 0u) ? ex->ptr_y : ex->ptr_x;
    double l2_sq = 0.0;
    for (size_t i = 0u; i < act_elems; ++i) {
        if (isfinite(final_y[i])) l2_sq += (double)final_y[i] * (double)final_y[i];
    }
    double l2_norm = sqrt(l2_sq);
    double hit_pct = (tot_hits + tot_misses > 0ULL)
        ? (100.0 * (double)tot_hits / (double)(tot_hits + tot_misses)) : 0.0;
    double eff_gb_s = (wall_ms > 0.0) ? (((double)tot_bytes / 1e9) / (wall_ms / 1000.0)) : 0.0;
    uint64_t used_mb = ((uint64_t)ex->slab_used_slots * (uint64_t)ex->slab_stride) / (1024ULL * 1024ULL);

    out_f64_6[0] = wall_ms; out_f64_6[1] = gpu_ms_sum; out_f64_6[2] = io_wait_ms_sum;
    out_f64_6[3] = l2_norm; out_f64_6[4] = hit_pct; out_f64_6[5] = eff_gb_s;
    out_u64_10[0] = n_layers_run; out_u64_10[1] = tot_hits; out_u64_10[2] = tot_misses;
    out_u64_10[3] = used_mb; out_u64_10[4] = ex->l1_evictions; out_u64_10[5] = nan_inf;
    out_u64_10[6] = req21_all_ok; out_u64_10[7] = ex->hidden_dim;
    out_u64_10[8] = ex->ffn_dim; out_u64_10[9] = ex->dtype_flags_packed;
    return 1;
}

static void exec_calibrate_fused_weights(kont_idwr_metal_moe_exec_t *ex, uint32_t n_layers_run,
                                         const uint32_t *layer_eids_flat, uint32_t top_k) {
    if (ex->wt_cal_done) return;
    size_t act_elems = (size_t)ex->batch_tokens * (size_t)ex->hidden_dim;
    float inv_k = 1.0f / (float)top_k;
    for (uint32_t L = 0u; L < 64u; ++L) ex->layer_wt_scale[L] = 1.0f;
    for (size_t i = 0u; i < act_elems; ++i) {
        ex->ptr_x[i] = 0.5f * sinf((float)(i + 1u) * 0.013f);
        ex->ptr_y[i] = 0.0f;
    }
    for (uint32_t L = 0u; L < n_layers_run && L < 64u; ++L) {
        const uint32_t *ce = layer_eids_flat + (size_t)L * (size_t)top_k;
        exec_slot_job_t cj;
        memset(&cj, 0, sizeof(cj));
        pthread_mutex_lock(&ex->mu);
        int cok = exec_stage_layer_experts(ex, 0u, L, ce, top_k, 0u, &cj);
        pthread_mutex_unlock(&ex->mu);
        if (!cok) break;
        int pok = 1;
        for (uint32_t j = 0u; j < top_k && pok; ++j) pok = exec_stage_pte_rec(ex, L, &cj.recs[j]);
        kont_residency_cmd_t cc = exec_make_cmd(0u);
        uint32_t ab = 0u;
        if (!pok || kont_emmu_gpu_vpt_publish_bank(ex->vpt, &cc, ex->gpu_epoch, &ab) != 0) break;
        exec_fill_ids_wts(ex, 0u, ce, top_k, inv_k);
        void *cin = ((L & 1u) == 0u) ? ex->buf_x : ex->buf_y;
        void *cout = ((L & 1u) == 0u) ? ex->buf_y : ex->buf_x;
        float *of = ((L & 1u) == 0u) ? ex->ptr_y : ex->ptr_x;
        ++ex->gpu_epoch;
        double cms = 0.0;
        if (kont_metal_vpt_moe_dispatch_multilayer_amx(
                ex->moe_ctx, ex->mtl_queue, L, 1u, ex->batch_tokens, top_k,
                ex->hidden_dim, ex->ffn_dim, ex->act_kind,
                cin, cout, ex->buf_ids, ex->buf_wts, ex->buf_mid,
                ex->gpu_epoch, &cms) != 0) break;
        double s2 = 0.0;
        for (size_t i = 0u; i < act_elems; ++i) {
            if (isfinite(of[i])) s2 += (double)of[i] * (double)of[i];
        }
        double rl = sqrt(s2 / (double)act_elems);
        if (rl > 1e-6) {
            double sc = 0.3535 / rl;
            sc = (sc < 0.01) ? 0.01 : (sc > 250.0 ? 250.0 : sc);
            ex->layer_wt_scale[L] = (float)sc;
            for (size_t i = 0u; i < act_elems; ++i) of[i] *= (float)sc;
        }
    }
    ex->wt_cal_done = 1u;
}

/* Phase 25: Single-CommandBuffer Fused Multi-Layer Metal 3 AMX Dispatch
 * over Zero-Copy Unified L1 Slab (Stratum 2) + Heterogeneous Miss Fusion. */
int32_t kont_idwr_metal_moe_exec_run_fused_wave(kont_idwr_metal_moe_exec_t *ex,
                                                uint32_t n_layers_run,
                                                const uint32_t *layer_eids_flat,
                                                uint32_t top_k,
                                                uint32_t promote_l1,
                                                uint32_t journal_domain_match,
                                                uint32_t journal_seal_ok,
                                                double out_f64_6[6],
                                                uint64_t out_u64_12[12]) {
    if (!ex || !layer_eids_flat || n_layers_run == 0u || n_layers_run > ex->n_layers ||
        top_k == 0u || top_k > ex->max_top_k || !out_f64_6 || !out_u64_12) {
        return 0;
    }

    int all_in_slab = 1;
    pthread_mutex_lock(&ex->mu);
    for (uint32_t L = 0u; L < n_layers_run && all_in_slab; ++L) {
        const uint32_t *eids = layer_eids_flat + (size_t)L * (size_t)top_k;
        for (uint32_t j = 0u; j < top_k; ++j) {
            if (slab_find_idx(ex, L, eids[j]) < 0) { all_in_slab = 0; break; }
        }
    }
    pthread_mutex_unlock(&ex->mu);

    if (!all_in_slab) {
        /* Heterogeneous hybrid path: 0 B memcpy for hot Stratum-2 experts + F_NOCACHE
         * Ping-Pong overlap ONLY for missed experts. */
        uint64_t u10[10];
        if (!kont_idwr_metal_moe_exec_run_wave(ex, n_layers_run, layer_eids_flat, top_k,
                                               1u, promote_l1, out_f64_6, u10)) return 0;
        uint32_t req22_ok = (uint32_t)kont_idwr_slab_fused_multilayer_admitted(
            1u, EXEC_N_STRATA, EXEC_L1_STRATUM, n_layers_run, n_layers_run,
            0u, ex->slab_used_slots, ex->slab_cap_slots, journal_domain_match, journal_seal_ok);
        if (u10[5] != 0ULL) req22_ok = 0u;
        out_u64_12[0] = u10[0]; out_u64_12[1] = u10[1]; out_u64_12[2] = u10[2];
        out_u64_12[3] = u10[3]; out_u64_12[4] = u10[4]; out_u64_12[5] = u10[5];
        out_u64_12[6] = req22_ok; out_u64_12[7] = n_layers_run; out_u64_12[8] = 0ULL;
        out_u64_12[9] = ex->slab_used_slots; out_u64_12[10] = ex->slab_cap_slots;
        out_u64_12[11] = n_layers_run;
        return 1;
    }

    exec_calibrate_fused_weights(ex, n_layers_run, layer_eids_flat, top_k);
    size_t act_elems = (size_t)ex->batch_tokens * (size_t)ex->hidden_dim;
    const float inv_k = 1.0f / (float)top_k;
    for (size_t i = 0u; i < act_elems; ++i) {
        ex->ptr_x[i] = 0.5f * sinf((float)(i + 1u) * 0.013f);
        ex->ptr_y[i] = 0.0f;
    }

    double t_wall0 = exec_now_us();
    uint64_t tot_hits = 0ULL, tot_bytes = 0ULL, nan_inf = 0ULL;

    /* FAST PATH: 0 B memcpy, 0 disk syscalls, ONE SINGLE Metal 3 AMX CommandBuffer! */
    pthread_mutex_lock(&ex->mu);
    for (uint32_t L = 0u; L < n_layers_run; ++L) {
        const uint32_t *eids = layer_eids_flat + (size_t)L * (size_t)top_k;
        for (uint32_t j = 0u; j < top_k; ++j) {
            int sidx = slab_find_idx(ex, L, eids[j]);
            if (sidx < 0) { pthread_mutex_unlock(&ex->mu); return 0; }
            slab_l1_entry_t *ent = &ex->slab[sidx];
            ++ent->freq;
            ent->last_tick = ++ex->tick;
            slot_expert_rec_t rec = { eids[j], EXEC_L1_STRATUM, ent->slab_off, ent->layout };
            if (!exec_stage_pte_rec(ex, L, &rec)) { pthread_mutex_unlock(&ex->mu); return 0; }
            tot_bytes += (uint64_t)ent->layout.total_bytes;
            ++tot_hits;
        }
        exec_fill_ids_wts(ex, L, eids, top_k, inv_k * ex->layer_wt_scale[L < 64u ? L : 0u]);
    }
    pthread_mutex_unlock(&ex->mu);

    kont_residency_cmd_t cp = exec_make_cmd(EXEC_L1_STRATUM);
    uint32_t active_b = 0u;
    if (kont_emmu_gpu_vpt_publish_bank(ex->vpt, &cp, ex->gpu_epoch, &active_b) != 0) return 0;
    ++ex->gpu_epoch;
    double fused_gpu_ms = 0.0;
    if (kont_metal_vpt_moe_dispatch_multilayer_amx(
            ex->moe_ctx, ex->mtl_queue, 0u, n_layers_run, ex->batch_tokens, top_k,
            ex->hidden_dim, ex->ffn_dim, ex->act_kind,
            ex->buf_x, ex->buf_y, ex->buf_ids, ex->buf_wts, ex->buf_mid,
            ex->gpu_epoch, &fused_gpu_ms) != 0) return 0;

    double wall_ms = (exec_now_us() - t_wall0) / 1000.0;
    const float *final_y = (((n_layers_run - 1u) & 1u) == 0u) ? ex->ptr_y : ex->ptr_x;
    double l2_sq = 0.0;
    for (size_t i = 0u; i < act_elems; ++i) {
        if (!isfinite(final_y[i])) ++nan_inf;
        else l2_sq += (double)final_y[i] * (double)final_y[i];
    }
    uint64_t used_mb = ((uint64_t)ex->slab_used_slots * (uint64_t)ex->slab_stride) / (1024ULL * 1024ULL);
    uint32_t req22_ok = (uint32_t)kont_idwr_slab_fused_multilayer_admitted(
        1u, EXEC_N_STRATA, EXEC_L1_STRATUM, n_layers_run, 1u,
        0u, ex->slab_used_slots, ex->slab_cap_slots, journal_domain_match, journal_seal_ok);
    if (nan_inf != 0ULL) req22_ok = 0u;

    out_f64_6[0] = wall_ms; out_f64_6[1] = fused_gpu_ms; out_f64_6[2] = 0.0;
    out_f64_6[3] = sqrt(l2_sq); out_f64_6[4] = 100.0;
    out_f64_6[5] = (wall_ms > 0.0) ? (((double)tot_bytes / 1e9) / (wall_ms / 1000.0)) : 0.0;
    out_u64_12[0] = n_layers_run; out_u64_12[1] = tot_hits; out_u64_12[2] = 0ULL;
    out_u64_12[3] = used_mb; out_u64_12[4] = ex->l1_evictions; out_u64_12[5] = nan_inf;
    out_u64_12[6] = req22_ok; out_u64_12[7] = 1u; out_u64_12[8] = 0ULL;
    out_u64_12[9] = ex->slab_used_slots; out_u64_12[10] = ex->slab_cap_slots;
    out_u64_12[11] = n_layers_run;
    return 1;
}
