/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 24: End-to-End Zero-Copy `F_NOCACHE` -> `MTLBuffer(bytesNoCopy)` ->
 * Real Apple Silicon Metal 3 AMX Sparse MoE Compute Executor (`REQ-IDWR-21`, `< 380L`):
 *   - ZERO handwritten Metal shaders (`HANDWRITTEN_METAL_SHADERS == 0`):
 *     reuses `kont_emmu_gpu_vpt_t` + `kont_metal_vpt_moe_dispatch_multilayer_amx`
 *     directly on our 2 x 32 MiB zero-copy `bytesNoCopy` Ping-Pong slots.
 *   - Supports ANY open-world GGUF MoE architecture data-driven from `.kidx`
 *     (Q4_0 fused `gate_up`, mixed IQ4_XS + Q4_K split `gate`/`up`/`down`, etc.).
 *   - Dedicated background `pthread` E-core prefetcher overlaps Layer L+1 `F_NOCACHE`
 *     / LFU-L1 staging into `slot[(L+1)&1]` with real Metal 3 AMX GPU execution
 *     of Layer L on `slot[L&1]`.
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

#define EXEC_SLOT_BYTES  (32u * 1024u * 1024u)
#define EXEC_L1_MAX      512u
#define EXEC_MAX_TOPK    16u

typedef struct {
    uint32_t valid;
    uint32_t layer_idx;
    uint32_t expert_id;
    uint32_t freq;
    uint64_t last_tick;
    uint8_t *data;
    kont_idwr_expert_tensor_layout_t layout;
} exec_l1_entry_t;

typedef struct {
    uint32_t expert_id;
    uint32_t base_off;
    kont_idwr_expert_tensor_layout_t layout;
} slot_expert_rec_t;

typedef struct {
    uint32_t        pending;
    uint32_t        done;
    uint32_t        ok;
    uint32_t        layer_idx;
    const uint32_t *expert_ids;
    uint32_t        n_experts;
    uint32_t        promote_l1;
    uint32_t        filled_bytes;
    uint32_t        hits;
    uint32_t        misses;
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

    kont_emmu_gpu_vpt_t      *vpt;
    kont_metal_vpt_moe_ctx_t *moe_ctx;
    uint64_t                  gpu_epoch;

    void                     *buf_x;
    float                    *ptr_x;
    void                     *buf_y;
    float                    *ptr_y;
    void                     *buf_ids;
    uint32_t                 *ptr_ids;
    void                     *buf_wts;
    float                    *ptr_wts;
    void                     *buf_mid;

    size_t                    l1_cap_bytes;
    size_t                    l1_used_bytes;
    uint32_t                  l1_cap_mb;
    uint64_t                  tick;
    uint64_t                  l1_evictions;
    exec_l1_entry_t           l1[EXEC_L1_MAX];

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
    c.open_strata_count = 2u;
    c.target_stratum_id = target_stratum;
    c.zero_hotpath_callback = 1u;
    c.lookahead_depth = 1u;
    c.cooldown_epochs = 0u;
    return c;
}

static exec_l1_entry_t *l1_find(kont_idwr_metal_moe_exec_t *ex, uint32_t layer_idx, uint32_t expert_id) {
    for (uint32_t i = 0u; i < EXEC_L1_MAX; ++i) {
        if (ex->l1[i].valid && ex->l1[i].layer_idx == layer_idx && ex->l1[i].expert_id == expert_id) {
            return &ex->l1[i];
        }
    }
    return NULL;
}

static int l1_evict_one(kont_idwr_metal_moe_exec_t *ex) {
    int best = -1;
    for (uint32_t i = 0u; i < EXEC_L1_MAX; ++i) {
        if (!ex->l1[i].valid) continue;
        if (best < 0 ||
            ex->l1[i].freq < ex->l1[best].freq ||
            (ex->l1[i].freq == ex->l1[best].freq && ex->l1[i].last_tick < ex->l1[best].last_tick)) {
            best = (int)i;
        }
    }
    if (best < 0) return 0;
    free(ex->l1[best].data);
    ex->l1_used_bytes -= (size_t)ex->l1[best].layout.total_bytes;
    memset(&ex->l1[best], 0, sizeof(ex->l1[best]));
    ++ex->l1_evictions;
    return 1;
}

static int l1_insert(kont_idwr_metal_moe_exec_t *ex, uint32_t layer_idx, uint32_t expert_id,
                     const uint8_t *src, const kont_idwr_expert_tensor_layout_t *lay) {
    size_t bytes = (size_t)lay->total_bytes;
    if (bytes == 0u || bytes > ex->l1_cap_bytes) return 0;
    exec_l1_entry_t *cur = l1_find(ex, layer_idx, expert_id);
    if (cur) {
        ++cur->freq;
        cur->last_tick = ++ex->tick;
        return 1;
    }
    while (ex->l1_used_bytes + bytes > ex->l1_cap_bytes) {
        if (!l1_evict_one(ex)) return 0;
    }
    int slot = -1;
    for (uint32_t i = 0u; i < EXEC_L1_MAX; ++i) {
        if (!ex->l1[i].valid) { slot = (int)i; break; }
    }
    if (slot < 0) {
        if (!l1_evict_one(ex)) return 0;
        for (uint32_t i = 0u; i < EXEC_L1_MAX; ++i) {
            if (!ex->l1[i].valid) { slot = (int)i; break; }
        }
    }
    if (slot < 0) return 0;
    uint8_t *copy = (uint8_t *)malloc(bytes);
    if (!copy) return 0;
    memcpy(copy, src, bytes);
    ex->l1[slot].valid = 1u;
    ex->l1[slot].layer_idx = layer_idx;
    ex->l1[slot].expert_id = expert_id;
    ex->l1[slot].freq = 1u;
    ex->l1[slot].last_tick = ++ex->tick;
    ex->l1[slot].data = copy;
    ex->l1[slot].layout = *lay;
    ex->l1_used_bytes += bytes;
    return 1;
}

static int exec_fill_slot(kont_idwr_metal_moe_exec_t *ex, uint32_t slot_idx,
                          uint32_t layer_idx, const uint32_t *eids, uint32_t n_eids,
                          uint32_t promote_l1, exec_slot_job_t *out_job) {
    if (n_eids == 0u || n_eids > EXEC_MAX_TOPK) return 0;
    uint8_t *dst = ex->slot_mem[slot_idx];
    size_t off = 0u;
    uint32_t hits = 0u, misses = 0u;
    for (uint32_t j = 0u; j < n_eids; ++j) {
        off = (off + 63u) & ~(size_t)63u;
        uint32_t eid = eids[j];
        exec_l1_entry_t *ent = l1_find(ex, layer_idx, eid);
        if (ent) {
            size_t nb = (size_t)ent->layout.total_bytes;
            if (off + nb > EXEC_SLOT_BYTES) return 0;
            memcpy(dst + off, ent->data, nb);
            ++ent->freq;
            ent->last_tick = ++ex->tick;
            out_job->recs[j].expert_id = eid;
            out_job->recs[j].base_off = (uint32_t)off;
            out_job->recs[j].layout = ent->layout;
            off += nb;
            ++hits;
        } else {
            kont_idwr_expert_tensor_layout_t lay;
            if (!kont_idwr_sparse_pager_copy_expert_tensors_nocache(
                    ex->pager, layer_idx, eid, dst + off, EXEC_SLOT_BYTES - off, &lay)) {
                return 0;
            }
            out_job->recs[j].expert_id = eid;
            out_job->recs[j].base_off = (uint32_t)off;
            out_job->recs[j].layout = lay;
            if (promote_l1) (void)l1_insert(ex, layer_idx, eid, dst + off, &lay);
            off += (size_t)lay.total_bytes;
            ++misses;
        }
    }
    out_job->filled_bytes = (uint32_t)off;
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
        int ok = exec_fill_slot(ex, s, layer_idx, eids, ne, prom, &tmp);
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

    ex->mtl_dev = kont_metal_default_device();
    ex->mtl_queue = kont_metal_new_command_queue(ex->mtl_dev);
    if (!ex->mtl_dev || !ex->mtl_queue) { kont_idwr_metal_moe_exec_close(ex); return NULL; }

    kont_residency_cmd_t cmd0 = exec_make_cmd(0u);
    if (kont_emmu_gpu_vpt_create(&cmd0, n_layers, ex->n_experts, 2u, 2u,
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
    if (kont_metal_vpt_moe_create(ex->mtl_dev, ex->vpt, 2u, &ex->moe_ctx) != 0) {
        kont_idwr_metal_moe_exec_close(ex); return NULL;
    }

    size_t act_bytes = (size_t)batch_tokens * (size_t)ex->hidden_dim * sizeof(float);
    size_t ids_bytes = (size_t)batch_tokens * (size_t)top_k * sizeof(uint32_t);
    size_t wts_bytes = (size_t)batch_tokens * (size_t)top_k * sizeof(float);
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
    for (uint32_t i = 0u; i < EXEC_L1_MAX; ++i) {
        if (ex->l1[i].valid) free(ex->l1[i].data);
    }
    if (ex->moe_ctx) kont_metal_vpt_moe_destroy(ex->moe_ctx);
    if (ex->vpt) kont_emmu_gpu_vpt_destroy(ex->vpt);
    if (ex->buf_x) kont_metal_release_obj(ex->buf_x);
    if (ex->buf_y) kont_metal_release_obj(ex->buf_y);
    if (ex->buf_ids) kont_metal_release_obj(ex->buf_ids);
    if (ex->buf_wts) kont_metal_release_obj(ex->buf_wts);
    if (ex->buf_mid) kont_metal_release_obj(ex->buf_mid);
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
        uint32_t eid = expert_ids[j];
        if (l1_find(ex, layer_idx, eid)) { ++warmed; continue; }
        kont_idwr_expert_tensor_layout_t lay;
        if (kont_idwr_sparse_pager_copy_expert_tensors_nocache(
                ex->pager, layer_idx, eid, ex->slot_mem[0], EXEC_SLOT_BYTES, &lay)) {
            if (l1_insert(ex, layer_idx, eid, ex->slot_mem[0], &lay)) ++warmed;
        }
    }
    uint32_t used_mb = (uint32_t)(ex->l1_used_bytes / (1024u * 1024u));
    pthread_mutex_unlock(&ex->mu);
    if (out_warmed) *out_warmed = warmed;
    if (out_l1_used_mb) *out_l1_used_mb = used_mb;
    return 1;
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
            int ok = exec_fill_slot(ex, gpu_slot, L, cur_eids, top_k, promote_l1, &cur_job);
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

        /* Stage real zero-copy GPU VPT PTEs pointing straight into `slot_mtl[gpu_slot]` */
        kont_residency_cmd_t cmd_s = exec_make_cmd(gpu_slot);
        uint64_t slot_va = ex->slot_gpu_addr[gpu_slot];
        for (uint32_t j = 0u; j < top_k; ++j) {
            const slot_expert_rec_t *rec = &cur_job.recs[j];
            kont_gpu_expert_pte_t pte;
            memset(&pte, 0, sizeof(pte));
            pte.gate_gpu_va = slot_va + (uint64_t)rec->base_off + (uint64_t)rec->layout.gate_off;
            pte.up_gpu_va   = slot_va + (uint64_t)rec->base_off + (uint64_t)rec->layout.up_off;
            pte.down_gpu_va = slot_va + (uint64_t)rec->base_off + (uint64_t)rec->layout.down_off;
            pte.gate_bytes  = rec->layout.gate_bytes;
            pte.up_bytes    = rec->layout.up_bytes;
            pte.down_bytes  = rec->layout.down_bytes;
            pte.stratum_id  = gpu_slot;
            pte.dtype_flags = KONT_GPU_VPT_PACK_DTYPES(
                rec->layout.gate_vpt_dtype, rec->layout.up_vpt_dtype, rec->layout.down_vpt_dtype);
            if (kont_emmu_gpu_vpt_stage_pte(ex->vpt, &cmd_s, L, rec->expert_id, &pte, ex->gpu_epoch) != 0) {
                return 0;
            }
        }
        uint32_t prev_active = 0u, new_active = 0u;
        const kont_gpu_expert_pte_t *dummy_p = NULL;
        size_t dummy_b = 0u;
        (void)kont_emmu_gpu_vpt_active_bank(ex->vpt, &prev_active, &dummy_p, &dummy_b);
        if (kont_emmu_gpu_vpt_publish_bank(ex->vpt, &cmd_s, ex->gpu_epoch, &new_active) != 0) {
            return 0;
        }
        uint32_t vpt_staging = new_active ^ 1u;

        /* Populate routed IDs & normalized weights for all batch tokens */
        float inv_k = 1.0f / (float)top_k;
        for (uint32_t b = 0u; b < ex->batch_tokens; ++b) {
            for (uint32_t k = 0u; k < top_k; ++k) {
                ex->ptr_ids[b * top_k + k] = cur_eids[k];
                ex->ptr_wts[b * top_k + k] = inv_k;
            }
        }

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

        /* Verify finite GPU AMX activations & RMS-norm for next layer */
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

    out_f64_6[0] = wall_ms;
    out_f64_6[1] = gpu_ms_sum;
    out_f64_6[2] = io_wait_ms_sum;
    out_f64_6[3] = l2_norm;
    out_f64_6[4] = hit_pct;
    out_f64_6[5] = eff_gb_s;

    out_u64_10[0] = n_layers_run;
    out_u64_10[1] = tot_hits;
    out_u64_10[2] = tot_misses;
    out_u64_10[3] = (uint64_t)(ex->l1_used_bytes / (1024u * 1024u));
    out_u64_10[4] = ex->l1_evictions;
    out_u64_10[5] = nan_inf;
    out_u64_10[6] = req21_all_ok;
    out_u64_10[7] = ex->hidden_dim;
    out_u64_10[8] = ex->ffn_dim;
    out_u64_10[9] = ex->dtype_flags_packed;
    return 1;
}
