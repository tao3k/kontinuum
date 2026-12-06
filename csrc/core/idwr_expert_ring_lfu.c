/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase 23: Double-Buffered Zero-Copy Metal `bytesNoCopy` Ping-Pong Ring +
 * Bounded LFU-Zipf L1 Hot-Expert Pool (`csrc/core/idwr_expert_ring_lfu.c`, `REQ-IDWR-20`, `< 340L`):
 *   - 2 x 32 MiB page-aligned Ping-Pong slots wrapped directly into Apple Silicon Unified
 *     Memory `MTLBuffer(bytesNoCopy)` (`0 B` CPU->GPU copy, `0 B` macOS page-cache bloat).
 *   - Dedicated background `pthread` E-core async I/O prefetcher overlapping Layer L+1
 *     `F_NOCACHE` DMA into `slot[(L+1)&1]` while consumer executes Layer L on `slot[L&1]`.
 *   - Strict LFU-Aging L1 Residency Pool (`l1_used_bytes <= l1_cap_bytes <= 1024 MiB`)
 *     pre-warmed by `IDWR` semantic regime signals.
 */

#include "kont_idwr_head.h"
#include "kont_idwr_mesh.h"

#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define PINGPONG_SLOT_BYTES (32u * 1024u * 1024u)
#define L1_MAX_SLOTS        512u

typedef struct {
    uint32_t valid;
    uint32_t layer_idx;
    uint32_t expert_id;
    uint32_t freq;
    uint64_t last_tick;
    uint8_t *data;
    size_t   bytes;
    uint64_t fnv64;
} l1_entry_t;

typedef struct {
    uint32_t        pending;
    uint32_t        done;
    uint32_t        ok;
    uint32_t        layer_idx;
    const uint32_t *expert_ids;
    uint32_t        n_experts;
    size_t          filled_bytes;
    uint32_t        hits;
    uint32_t        misses;
    uint64_t        cpu_fnv64;
} slot_job_t;

struct kont_idwr_pingpong_lfu {
    kont_idwr_sparse_pager_t *pager;
    size_t                    page_size;
    uint8_t                  *slot_mem[2];
    void                     *slot_mtl[2];
    uint64_t                  slot_gpu_addr[2];
    size_t                    l1_cap_bytes;
    size_t                    l1_used_bytes;
    uint32_t                  l1_cap_mb;
    uint64_t                  tick;
    uint64_t                  l1_evictions;
    l1_entry_t                l1[L1_MAX_SLOTS];

    pthread_t                 worker;
    pthread_mutex_t           mu;
    pthread_cond_t            cv_req;
    pthread_cond_t            cv_done;
    int                       stop;
    slot_job_t                jobs[2];
};

static double ring_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static uint64_t fnv64_stride4k(const uint8_t *p, size_t n) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0u; i < n; i += 4096u) {
        h = (h ^ (uint64_t)p[i]) * 1099511628211ULL;
    }
    return h;
}

static void spin_sim_compute_us(uint32_t us) {
    if (us == 0u) return;
    double end = ring_now_us() + (double)us;
    while (ring_now_us() < end) {
        /* Simulated GPU/AMX compute window on current consumer slot */
    }
}

static l1_entry_t *l1_find(kont_idwr_pingpong_lfu_t *r, uint32_t layer_idx, uint32_t expert_id) {
    for (uint32_t i = 0u; i < L1_MAX_SLOTS; ++i) {
        if (r->l1[i].valid && r->l1[i].layer_idx == layer_idx && r->l1[i].expert_id == expert_id) {
            return &r->l1[i];
        }
    }
    return NULL;
}

static int l1_evict_victim(kont_idwr_pingpong_lfu_t *r) {
    int best = -1;
    for (uint32_t i = 0u; i < L1_MAX_SLOTS; ++i) {
        if (!r->l1[i].valid) continue;
        if (best < 0 ||
            r->l1[i].freq < r->l1[best].freq ||
            (r->l1[i].freq == r->l1[best].freq && r->l1[i].last_tick < r->l1[best].last_tick)) {
            best = (int)i;
        }
    }
    if (best < 0) return 0;
    free(r->l1[best].data);
    r->l1_used_bytes -= r->l1[best].bytes;
    memset(&r->l1[best], 0, sizeof(r->l1[best]));
    ++r->l1_evictions;
    return 1;
}

static int l1_insert(kont_idwr_pingpong_lfu_t *r, uint32_t layer_idx, uint32_t expert_id,
                     const uint8_t *src, size_t bytes, uint64_t fnv64) {
    if (bytes == 0u || bytes > r->l1_cap_bytes) return 0;
    l1_entry_t *existing = l1_find(r, layer_idx, expert_id);
    if (existing) {
        ++existing->freq;
        existing->last_tick = ++r->tick;
        return 1;
    }
    while (r->l1_used_bytes + bytes > r->l1_cap_bytes) {
        if (!l1_evict_victim(r)) return 0;
    }
    int free_idx = -1;
    for (uint32_t i = 0u; i < L1_MAX_SLOTS; ++i) {
        if (!r->l1[i].valid) { free_idx = (int)i; break; }
    }
    if (free_idx < 0) {
        if (!l1_evict_victim(r)) return 0;
        for (uint32_t i = 0u; i < L1_MAX_SLOTS; ++i) {
            if (!r->l1[i].valid) { free_idx = (int)i; break; }
        }
    }
    if (free_idx < 0) return 0;
    uint8_t *buf = (uint8_t *)malloc(bytes);
    if (!buf) return 0;
    memcpy(buf, src, bytes);
    r->l1[free_idx].valid = 1u;
    r->l1[free_idx].layer_idx = layer_idx;
    r->l1[free_idx].expert_id = expert_id;
    r->l1[free_idx].freq = 1u;
    r->l1[free_idx].last_tick = ++r->tick;
    r->l1[free_idx].data = buf;
    r->l1[free_idx].bytes = bytes;
    r->l1[free_idx].fnv64 = fnv64;
    r->l1_used_bytes += bytes;
    return 1;
}

static int fill_slot_experts(kont_idwr_pingpong_lfu_t *r, uint32_t slot_idx,
                             uint32_t layer_idx, const uint32_t *eids, uint32_t n_eids,
                             int use_l1, int promote_l1,
                             size_t *out_bytes, uint32_t *out_hits, uint32_t *out_misses,
                             uint64_t *out_fnv64) {
    uint8_t *dst = r->slot_mem[slot_idx];
    size_t off = 0u;
    uint32_t hits = 0u, misses = 0u;
    for (uint32_t j = 0u; j < n_eids; ++j) {
        uint32_t eid = eids[j];
        l1_entry_t *ent = use_l1 ? l1_find(r, layer_idx, eid) : NULL;
        if (ent) {
            if (off + ent->bytes > PINGPONG_SLOT_BYTES) return 0;
            memcpy(dst + off, ent->data, ent->bytes);
            ++ent->freq;
            ent->last_tick = ++r->tick;
            off += ent->bytes;
            ++hits;
        } else {
            size_t got = 0u;
            if (!kont_idwr_sparse_pager_copy_expert_nocache(
                    r->pager, layer_idx, eid, dst + off, PINGPONG_SLOT_BYTES - off, &got)) {
                return 0;
            }
            if (promote_l1) {
                (void)l1_insert(r, layer_idx, eid, dst + off, got, fnv64_stride4k(dst + off, got));
            }
            off += got;
            ++misses;
        }
    }
    if (out_bytes) *out_bytes = off;
    if (out_hits) *out_hits = hits;
    if (out_misses) *out_misses = misses;
    if (out_fnv64) *out_fnv64 = fnv64_stride4k(dst, off);
    return (off > 0u) ? 1 : 0;
}

static void *pingpong_worker_main(void *arg) {
    kont_idwr_pingpong_lfu_t *r = (kont_idwr_pingpong_lfu_t *)arg;
    pthread_mutex_lock(&r->mu);
    for (;;) {
        int s = -1;
        if (r->jobs[0].pending) s = 0;
        else if (r->jobs[1].pending) s = 1;
        if (s < 0) {
            if (r->stop) break;
            pthread_cond_wait(&r->cv_req, &r->mu);
            continue;
        }
        uint32_t ly = r->jobs[s].layer_idx;
        const uint32_t *eids = r->jobs[s].expert_ids;
        uint32_t ne = r->jobs[s].n_experts;
        r->jobs[s].pending = 0u;
        pthread_mutex_unlock(&r->mu);

        size_t nb = 0u; uint32_t hi = 0u, mi = 0u; uint64_t fh = 0ULL;
        int ok = fill_slot_experts(r, (uint32_t)s, ly, eids, ne, 0, 0, &nb, &hi, &mi, &fh);

        pthread_mutex_lock(&r->mu);
        r->jobs[s].ok = (uint32_t)(ok ? 1u : 0u);
        r->jobs[s].filled_bytes = nb;
        r->jobs[s].hits = hi;
        r->jobs[s].misses = mi;
        r->jobs[s].cpu_fnv64 = fh;
        r->jobs[s].done = 1u;
        pthread_cond_broadcast(&r->cv_done);
    }
    pthread_mutex_unlock(&r->mu);
    return NULL;
}

kont_idwr_pingpong_lfu_t *kont_idwr_pingpong_lfu_open(kont_idwr_sparse_pager_t *pager,
                                                      uint32_t l1_cap_mb) {
    if (!pager || l1_cap_mb < 64u || l1_cap_mb > 1024u) return NULL;
    kont_idwr_pingpong_lfu_t *r = (kont_idwr_pingpong_lfu_t *)calloc(1u, sizeof(*r));
    if (!r) return NULL;
    long ps = sysconf(_SC_PAGESIZE);
    r->pager = pager;
    r->page_size = (ps > 0) ? (size_t)ps : 16384u;
    r->l1_cap_mb = l1_cap_mb;
    r->l1_cap_bytes = (size_t)l1_cap_mb * 1024u * 1024u;
    for (int s = 0; s < 2; ++s) {
        void *mem = NULL;
        if (posix_memalign(&mem, r->page_size, PINGPONG_SLOT_BYTES) != 0 || !mem) {
            kont_idwr_pingpong_lfu_close(r); return NULL;
        }
        r->slot_mem[s] = (uint8_t *)mem;
        r->slot_mtl[s] = kont_metal_wrap_bytes_nocopy(mem, PINGPONG_SLOT_BYTES);
        if (!r->slot_mtl[s]) { kont_idwr_pingpong_lfu_close(r); return NULL; }
        r->slot_gpu_addr[s] = kont_metal_nocopy_gpu_addr(r->slot_mtl[s]);
    }
    pthread_mutex_init(&r->mu, NULL);
    pthread_cond_init(&r->cv_req, NULL);
    pthread_cond_init(&r->cv_done, NULL);
    if (pthread_create(&r->worker, NULL, pingpong_worker_main, r) != 0) {
        kont_idwr_pingpong_lfu_close(r); return NULL;
    }
    return r;
}

void kont_idwr_pingpong_lfu_close(kont_idwr_pingpong_lfu_t *r) {
    if (!r) return;
    if (r->worker) {
        pthread_mutex_lock(&r->mu);
        r->stop = 1;
        pthread_cond_broadcast(&r->cv_req);
        pthread_mutex_unlock(&r->mu);
        pthread_join(r->worker, NULL);
        pthread_cond_destroy(&r->cv_done);
        pthread_cond_destroy(&r->cv_req);
        pthread_mutex_destroy(&r->mu);
    }
    for (uint32_t i = 0u; i < L1_MAX_SLOTS; ++i) {
        if (r->l1[i].valid) free(r->l1[i].data);
    }
    for (int s = 0; s < 2; ++s) {
        if (r->slot_mtl[s]) kont_metal_release_nocopy(r->slot_mtl[s]);
        free(r->slot_mem[s]);
    }
    free(r);
}

int32_t kont_idwr_pingpong_lfu_prewarm(kont_idwr_pingpong_lfu_t *r,
                                       uint32_t n_layers,
                                       const uint32_t *expert_ids,
                                       uint32_t n_experts_per_layer,
                                       uint32_t *out_warmed_count,
                                       uint32_t *out_l1_used_mb) {
    if (!r || n_layers == 0u || !expert_ids || n_experts_per_layer == 0u) return 0;
    uint32_t warmed = 0u;
    for (uint32_t ly = 0u; ly < n_layers; ++ly) {
        size_t nb = 0u; uint32_t hi = 0u, mi = 0u; uint64_t fh = 0ULL;
        if (!fill_slot_experts(r, 0u, ly, expert_ids, n_experts_per_layer, 1, 1, &nb, &hi, &mi, &fh)) {
            return 0;
        }
        warmed += (hi + mi);
    }
    if (out_warmed_count) *out_warmed_count = warmed;
    if (out_l1_used_mb) *out_l1_used_mb = (uint32_t)(r->l1_used_bytes / (1024u * 1024u));
    return 1;
}

int32_t kont_idwr_pingpong_lfu_bench_overlap(kont_idwr_pingpong_lfu_t *r,
                                             uint32_t n_layers,
                                             const uint32_t *expert_ids,
                                             uint32_t n_experts_per_layer,
                                             uint32_t sim_compute_us,
                                             double out_f64_6[6],
                                             uint64_t out_u64_8[8]) {
    if (!r || n_layers < 2u || !expert_ids || n_experts_per_layer == 0u || !out_f64_6 || !out_u64_8) {
        return 0;
    }

    /* 1. Baseline: Sequential cold F_NOCACHE + compute (NO overlap) */
    uint64_t seq_xor = 0ULL;
    double t0 = ring_now_us();
    for (uint32_t ly = 0u; ly < n_layers; ++ly) {
        size_t nb = 0u; uint32_t hi = 0u, mi = 0u; uint64_t fh = 0ULL;
        if (!fill_slot_experts(r, 0u, ly, expert_ids, n_experts_per_layer, 0, 0, &nb, &hi, &mi, &fh)) return 0;
        uint64_t mtl_h = kont_metal_nocopy_verify_fnv64(r->slot_mtl[0], nb);
        if (mtl_h != fh) return 0;
        seq_xor ^= mtl_h;
        spin_sim_compute_us(sim_compute_us);
    }
    double seq_ms = (ring_now_us() - t0) / 1000.0;

    /* 2. Double-Buffered Ping-Pong Overlap (E-core F_NOCACHE DMA into Ping while Compute consumes Pong) */
    uint64_t ov_xor = 0ULL;
    double t1 = ring_now_us();
    pthread_mutex_lock(&r->mu);
    r->jobs[0].layer_idx = 0u; r->jobs[0].expert_ids = expert_ids;
    r->jobs[0].n_experts = n_experts_per_layer; r->jobs[0].done = 0u; r->jobs[0].pending = 1u;
    pthread_cond_signal(&r->cv_req);
    pthread_mutex_unlock(&r->mu);

    for (uint32_t ly = 0u; ly < n_layers; ++ly) {
        uint32_t c_slot = ly & 1u;
        uint32_t p_slot = 1u - c_slot;
        /* Wait for current consumer slot */
        pthread_mutex_lock(&r->mu);
        while (!r->jobs[c_slot].done) pthread_cond_wait(&r->cv_done, &r->mu);
        uint32_t cok = r->jobs[c_slot].ok;
        size_t cbytes = r->jobs[c_slot].filled_bytes;
        uint64_t cfnv = r->jobs[c_slot].cpu_fnv64;
        /* Immediately kick off NEXT layer into disjoint producer slot! */
        if (ly + 1u < n_layers) {
            if (!kont_idwr_pingpong_lfu_overlap_admitted(
                    1u, 2u, p_slot, c_slot, 1u,
                    (uint32_t)(r->l1_used_bytes / (1024u * 1024u)), r->l1_cap_mb)) {
                pthread_mutex_unlock(&r->mu);
                return 0;
            }
            r->jobs[p_slot].layer_idx = ly + 1u;
            r->jobs[p_slot].expert_ids = expert_ids;
            r->jobs[p_slot].n_experts = n_experts_per_layer;
            r->jobs[p_slot].done = 0u;
            r->jobs[p_slot].pending = 1u;
            pthread_cond_signal(&r->cv_req);
        }
        pthread_mutex_unlock(&r->mu);
        if (!cok) return 0;
        /* Zero-copy Metal MTLBuffer(bytesNoCopy) readback checksum MUST match bit-exactly! */
        uint64_t mtl_h = kont_metal_nocopy_verify_fnv64(r->slot_mtl[c_slot], cbytes);
        if (mtl_h != cfnv) return 0;
        ov_xor ^= mtl_h;
        spin_sim_compute_us(sim_compute_us);
    }
    double ov_ms = (ring_now_us() - t1) / 1000.0;
    if (ov_xor != seq_xor) return 0;

    /* 3. LFU-Zipf Warm Pass (bounded <= l1_cap_mb L1 Pool!) */
    uint64_t lfu_xor = 0ULL;
    uint64_t tot_hits = 0ULL, tot_misses = 0ULL;
    double t2 = ring_now_us();
    for (uint32_t ly = 0u; ly < n_layers; ++ly) {
        size_t nb = 0u; uint32_t hi = 0u, mi = 0u; uint64_t fh = 0ULL;
        if (!fill_slot_experts(r, 0u, ly, expert_ids, n_experts_per_layer, 1, 1, &nb, &hi, &mi, &fh)) return 0;
        uint64_t mtl_h = kont_metal_nocopy_verify_fnv64(r->slot_mtl[0], nb);
        if (mtl_h != fh) return 0;
        lfu_xor ^= mtl_h;
        tot_hits += hi;
        tot_misses += mi;
        spin_sim_compute_us(sim_compute_us);
    }
    double lfu_ms = (ring_now_us() - t2) / 1000.0;
    if (lfu_xor != seq_xor) return 0;

    out_f64_6[0] = seq_ms;
    out_f64_6[1] = ov_ms;
    out_f64_6[2] = lfu_ms;
    out_f64_6[3] = (ov_ms > 0.0) ? (seq_ms / ov_ms) : 1.0;
    out_f64_6[4] = (lfu_ms > 0.0) ? (seq_ms / lfu_ms) : 1.0;
    out_f64_6[5] = (double)(tot_hits * 100ULL) / (double)((tot_hits + tot_misses) ? (tot_hits + tot_misses) : 1ULL);

    out_u64_8[0] = tot_hits;
    out_u64_8[1] = tot_misses;
    out_u64_8[2] = (uint64_t)(r->l1_used_bytes / (1024u * 1024u));
    out_u64_8[3] = (uint64_t)r->l1_cap_mb;
    out_u64_8[4] = r->l1_evictions;
    out_u64_8[5] = r->slot_gpu_addr[0];
    out_u64_8[6] = r->slot_gpu_addr[1];
    out_u64_8[7] = (uint64_t)kont_idwr_process_phys_footprint_kb() / 1024ULL;
    return 1;
}
