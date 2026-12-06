/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Implementation of EMMU OS-Page-Aligned Interleaved
 * Expert-Bundle Sidecar (`KEXB1`, `REQ-EMMU-19`) & Lock-Free Async Cross-Layer
 * Lookahead Prefetch Pipeline (`REQ-EMMU-20`).
 */

#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE
#endif
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include "kont_emmu_expert_bundle.h"

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#if defined(__aarch64__) && defined(__ARM_FEATURE_CRC32)
#include <arm_acle.h>
#endif

/* --- Hardware-Accelerated ARMv8 CRC32C 64-bit Dual-Lane Digest --- */

#if !(defined(__aarch64__) && defined(__ARM_FEATURE_CRC32))
static uint32_t emmu_bundle_crc32c_sw(uint32_t crc, const uint8_t *p, size_t n) {
    for (size_t i = 0; i < n; i++) {
        crc ^= (uint32_t)p[i];
        for (int b = 0; b < 8; b++) {
            crc = (crc >> 1) ^ (0x82F63B78u & (uint32_t)(-(int32_t)(crc & 1u)));
        }
    }
    return crc;
}
#endif

uint64_t kont_emmu_bundle_crc64(const void *data, size_t len) {
    const uint8_t *p = (const uint8_t *)data;
    uint32_t c1 = 0xFFFFFFFFu;
    uint32_t c2 = 0x9E3779B9u;
    size_t i = 0;
#if defined(__aarch64__) && defined(__ARM_FEATURE_CRC32)
    while (i + 8u <= len) {
        uint64_t w;
        memcpy(&w, p + i, 8u);
        c1 = __crc32cd(c1, w);
        c2 = __crc32cd(c2, w ^ UINT64_C(0xA5A5A5A55A5A5A5A));
        i += 8u;
    }
    while (i < len) {
        uint8_t b = p[i++];
        c1 = __crc32cb(c1, b);
        c2 = __crc32cb(c2, (uint8_t)(b ^ 0x5Au));
    }
#else
    c1 = emmu_bundle_crc32c_sw(c1, p, len);
    for (i = 0; i < len; i++) {
        uint8_t b = (uint8_t)(p[i] ^ 0x5Au);
        c2 = emmu_bundle_crc32c_sw(c2, &b, 1u);
    }
#endif
    return (((uint64_t)(~c2)) << 32) | (uint64_t)(~c1);
}

static uint64_t emmu_bundle_header_digest(const kont_emmu_bundle_header_t *hdr,
                                          const kont_emmu_bundle_entry_t *entries) {
    kont_emmu_bundle_header_t tmp = *hdr;
    tmp.header_crc64 = 0u;
    uint64_t h1 = kont_emmu_bundle_crc64(&tmp, sizeof(tmp));
    uint64_t h2 = kont_emmu_bundle_crc64(entries, (size_t)hdr->total_slots * sizeof(*entries));
    uint64_t pair[2] = { h1, h2 };
    return kont_emmu_bundle_crc64(pair, sizeof(pair));
}

static int emmu_bundle_pwrite_all(int fd, const void *buf, size_t len, uint64_t off) {
    const uint8_t *p = (const uint8_t *)buf;
    size_t done = 0;
    while (done < len) {
        ssize_t w = pwrite(fd, p + done, len - done, (off_t)(off + done));
        if (w < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (w == 0) return -1;
        done += (size_t)w;
    }
    return 0;
}

static uint64_t emmu_bundle_query_page_bytes(void) {
    long p = sysconf(_SC_PAGESIZE);
    return (p > 0) ? (uint64_t)p : 4096u;
}

/* --- Streaming KEXB1 Sidecar Writer --- */

struct kont_emmu_bundle_writer {
    int fd;
    uint64_t os_page_bytes;
    uint32_t n_layers;
    uint32_t n_experts_per_layer;
    uint32_t total_slots;
    uint64_t dir_off;
    uint64_t data_off;
    uint64_t cursor;
    kont_emmu_bundle_entry_t *entries;
    uint8_t *zero_page;
};

int kont_emmu_bundle_writer_create(const char *path,
                                   uint32_t n_layers,
                                   uint32_t n_experts_per_layer,
                                   kont_emmu_bundle_writer_t **out_writer) {
    if (!path || !out_writer || n_layers == 0u || n_experts_per_layer == 0u) return -1;
    uint64_t slots64 = (uint64_t)n_layers * (uint64_t)n_experts_per_layer;
    if (slots64 == 0u || slots64 > UINT32_MAX / 2u) return -1;

    uint64_t page_bytes = emmu_bundle_query_page_bytes();
    int fd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return -1;

    kont_emmu_bundle_writer_t *w = (kont_emmu_bundle_writer_t *)calloc(1u, sizeof(*w));
    if (!w) { close(fd); return -1; }

    w->fd = fd;
    w->os_page_bytes = page_bytes;
    w->n_layers = n_layers;
    w->n_experts_per_layer = n_experts_per_layer;
    w->total_slots = (uint32_t)slots64;
    w->dir_off = (uint64_t)sizeof(kont_emmu_bundle_header_t);
    uint64_t dir_bytes = (uint64_t)w->total_slots * (uint64_t)sizeof(kont_emmu_bundle_entry_t);
    w->data_off = kont_emmu_bundle_align_up(w->dir_off + dir_bytes, page_bytes);
    w->cursor = w->data_off;

    w->entries = (kont_emmu_bundle_entry_t *)calloc(w->total_slots, sizeof(*w->entries));
    w->zero_page = (uint8_t *)calloc(1u, (size_t)page_bytes);
    if (!w->entries || !w->zero_page) {
        free(w->entries);
        free(w->zero_page);
        close(fd);
        free(w);
        return -1;
    }

    *out_writer = w;
    return 0;
}

int kont_emmu_bundle_writer_add_expert(kont_emmu_bundle_writer_t *writer,
                                       uint32_t layer_id,
                                       uint32_t expert_id,
                                       const void *gate_ptr, uint32_t gate_bytes,
                                       const void *up_ptr,   uint32_t up_bytes,
                                       const void *down_ptr, uint32_t down_bytes,
                                       const void *aux_ptr,  uint32_t aux_bytes,
                                       uint32_t quant_tier,
                                       uint32_t quant_dtype) {
    if (!writer || layer_id >= writer->n_layers || expert_id >= writer->n_experts_per_layer) {
        return -1;
    }
    if ((gate_bytes > 0u && !gate_ptr) || (up_bytes > 0u && !up_ptr) ||
        (down_bytes > 0u && !down_ptr) || (aux_bytes > 0u && !aux_ptr)) {
        return -1;
    }
    uint32_t idx = layer_id * writer->n_experts_per_layer + expert_id;
    if (writer->entries[idx].aligned_len != 0u) return -1; /* write-once slot */

    uint64_t payload_len = (uint64_t)gate_bytes + (uint64_t)up_bytes +
                           (uint64_t)down_bytes + (uint64_t)aux_bytes;
    if (payload_len == 0u || payload_len > UINT32_MAX) return -1;

    uint64_t aligned_off = kont_emmu_bundle_align_up(writer->cursor, writer->os_page_bytes);
    uint64_t aligned_len = kont_emmu_bundle_align_up(payload_len, writer->os_page_bytes);

    uint8_t *staging = (uint8_t *)malloc((size_t)payload_len);
    if (!staging) return -1;

    uint32_t off = 0u;
    uint32_t gate_off = off;
    if (gate_bytes > 0u) { memcpy(staging + off, gate_ptr, gate_bytes); off += gate_bytes; }
    uint32_t up_off = off;
    if (up_bytes > 0u)   { memcpy(staging + off, up_ptr, up_bytes);     off += up_bytes; }
    uint32_t down_off = off;
    if (down_bytes > 0u) { memcpy(staging + off, down_ptr, down_bytes); off += down_bytes; }
    uint32_t aux_off = off;
    if (aux_bytes > 0u)  { memcpy(staging + off, aux_ptr, aux_bytes);   off += aux_bytes; }

    uint64_t crc = kont_emmu_bundle_crc64(staging, (size_t)payload_len);
    int rc = emmu_bundle_pwrite_all(writer->fd, staging, (size_t)payload_len, aligned_off);
    free(staging);
    if (rc != 0) return -1;

    uint64_t pad_len = aligned_len - payload_len;
    if (pad_len > 0u) {
        if (emmu_bundle_pwrite_all(writer->fd, writer->zero_page, (size_t)pad_len,
                                   aligned_off + payload_len) != 0) {
            return -1;
        }
    }

    kont_emmu_bundle_entry_t *e = &writer->entries[idx];
    e->aligned_off = aligned_off;
    e->aligned_len = aligned_len;
    e->payload_len = payload_len;
    e->gate_off    = gate_off;
    e->gate_bytes  = gate_bytes;
    e->up_off      = up_off;
    e->up_bytes    = up_bytes;
    e->down_off    = down_off;
    e->down_bytes  = down_bytes;
    e->aux_off     = aux_off;
    e->aux_bytes   = aux_bytes;
    e->quant_tier  = quant_tier;
    e->quant_dtype = quant_dtype;
    e->payload_crc64 = crc;

    writer->cursor = aligned_off + aligned_len;
    return 0;
}

int kont_emmu_bundle_writer_finalize(kont_emmu_bundle_writer_t *writer) {
    if (!writer) return -1;
    uint64_t file_bytes = kont_emmu_bundle_align_up(writer->cursor, writer->os_page_bytes);
    if (file_bytes < writer->data_off) file_bytes = writer->data_off;

    kont_emmu_bundle_header_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.magic = KONT_EMMU_BUNDLE_MAGIC;
    hdr.version = KONT_EMMU_BUNDLE_VERSION;
    hdr.os_page_bytes = (uint32_t)writer->os_page_bytes;
    hdr.n_layers = writer->n_layers;
    hdr.n_experts_per_layer = writer->n_experts_per_layer;
    hdr.total_slots = writer->total_slots;
    hdr.dir_off = writer->dir_off;
    hdr.data_off = writer->data_off;
    hdr.file_bytes = file_bytes;
    hdr.header_crc64 = emmu_bundle_header_digest(&hdr, writer->entries);

    int rc = 0;
    if (ftruncate(writer->fd, (off_t)file_bytes) != 0) rc = -1;
    if (rc == 0 && emmu_bundle_pwrite_all(writer->fd, &hdr, sizeof(hdr), 0u) != 0) rc = -1;
    if (rc == 0 && emmu_bundle_pwrite_all(writer->fd, writer->entries,
                                          (size_t)writer->total_slots * sizeof(*writer->entries),
                                          writer->dir_off) != 0) {
        rc = -1;
    }
    if (rc == 0) (void)fsync(writer->fd);

    close(writer->fd);
    free(writer->entries);
    free(writer->zero_page);
    free(writer);
    return rc;
}

/* --- Zero-Copy Reader + Lock-Free SPSC Async E-Core Prefetch Pipeline --- */

struct kont_emmu_bundle {
    int fd;
    uint8_t *base;
    uint64_t file_bytes;
    uint64_t os_page_bytes;
    kont_emmu_bundle_header_t hdr;
    const kont_emmu_bundle_entry_t *entries;
    uint32_t populated_slots;
    uint64_t total_payload_bytes;
    uint64_t total_aligned_bytes;

    /* Wait-free SPSC ring (power-of-two capacity) */
    uint32_t ring_cap;
    uint32_t ring_mask;
    uint32_t *ring_slots;
    _Atomic uint64_t ring_head;
    _Atomic uint64_t ring_tail;
    _Atomic uint32_t stop_flag;
    _Atomic uint32_t worker_running;
    pthread_t worker_thread;
    pthread_mutex_t wake_mu;
    pthread_cond_t wake_cv;
    pthread_cond_t drain_cv;

    /* Telemetry counters */
    _Atomic uint64_t prefetched_bytes;
    _Atomic uint64_t reclaimed_bytes;
    _Atomic uint64_t bursts_enqueued;
    _Atomic uint64_t bursts_completed;
    _Atomic uint64_t dropped_hints;
    _Atomic uint64_t exact_reclaims;
};

static int emmu_bundle_issue_dma_burst(kont_emmu_bundle_t *b, uint32_t slot_idx) {
    if (!b || slot_idx >= b->hdr.total_slots) return -1;
    const kont_emmu_bundle_entry_t *e = &b->entries[slot_idx];
    if (e->aligned_len == 0u) return -1;

#if defined(__APPLE__) && defined(F_RDADVISE)
    struct radvisory ra;
    ra.ra_offset = (off_t)e->aligned_off;
    ra.ra_count  = (int)(e->aligned_len > (uint64_t)INT32_MAX ? INT32_MAX : (int32_t)e->aligned_len);
    (void)fcntl(b->fd, F_RDADVISE, &ra);
#endif
    (void)madvise(b->base + e->aligned_off, (size_t)e->aligned_len, MADV_WILLNEED);
    atomic_fetch_add_explicit(&b->prefetched_bytes, e->aligned_len, memory_order_relaxed);
    atomic_fetch_add_explicit(&b->bursts_completed, 1u, memory_order_relaxed);
    return 0;
}

static void *emmu_bundle_prefetch_worker(void *arg) {
    kont_emmu_bundle_t *b = (kont_emmu_bundle_t *)arg;
#if defined(__APPLE__)
    /* Pin prefetch worker to Apple Silicon Efficiency Cores (QOS_CLASS_UTILITY) */
    (void)pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
#endif
    for (;;) {
        uint64_t tail = atomic_load_explicit(&b->ring_tail, memory_order_relaxed);
        uint64_t head = atomic_load_explicit(&b->ring_head, memory_order_acquire);
        if (tail < head) {
            uint32_t slot_idx = b->ring_slots[tail & b->ring_mask];
            (void)emmu_bundle_issue_dma_burst(b, slot_idx);
            uint64_t next_tail = tail + 1u;
            atomic_store_explicit(&b->ring_tail, next_tail, memory_order_release);
            if (next_tail == atomic_load_explicit(&b->ring_head, memory_order_acquire)) {
                pthread_mutex_lock(&b->wake_mu);
                pthread_cond_broadcast(&b->drain_cv);
                pthread_mutex_unlock(&b->wake_mu);
            }
            continue;
        }
        if (atomic_load_explicit(&b->stop_flag, memory_order_acquire) != 0u) {
            break;
        }
        pthread_mutex_lock(&b->wake_mu);
        if (atomic_load_explicit(&b->ring_tail, memory_order_relaxed) ==
                atomic_load_explicit(&b->ring_head, memory_order_acquire) &&
            atomic_load_explicit(&b->stop_flag, memory_order_acquire) == 0u) {
            pthread_cond_wait(&b->wake_cv, &b->wake_mu);
        }
        pthread_mutex_unlock(&b->wake_mu);
    }
    atomic_store_explicit(&b->worker_running, 0u, memory_order_release);
    return NULL;
}

static int emmu_bundle_is_pow2(uint32_t v) {
    return (v >= 2u) && ((v & (v - 1u)) == 0u);
}

int kont_emmu_bundle_open(const char *path,
                          uint32_t ring_capacity,
                          uint32_t start_async_worker,
                          kont_emmu_bundle_t **out_bundle) {
    if (!path || !out_bundle) return -1;
    uint32_t cap = (ring_capacity == 0u) ? 64u : ring_capacity;
    if (!emmu_bundle_is_pow2(cap)) return -1; /* fail-closed on non-power-of-two ring */

    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;

    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < (off_t)sizeof(kont_emmu_bundle_header_t)) {
        close(fd);
        return -1;
    }
    uint64_t file_bytes = (uint64_t)st.st_size;
    void *mapped = mmap(NULL, (size_t)file_bytes, PROT_READ, MAP_SHARED, fd, 0);
    if (mapped == MAP_FAILED) {
        close(fd);
        return -1;
    }
    (void)madvise(mapped, (size_t)file_bytes, MADV_RANDOM);

    const uint8_t *base = (const uint8_t *)mapped;
    kont_emmu_bundle_header_t hdr;
    memcpy(&hdr, base, sizeof(hdr));

    uint64_t host_page = emmu_bundle_query_page_bytes();
    if (hdr.magic != KONT_EMMU_BUNDLE_MAGIC ||
        hdr.version != KONT_EMMU_BUNDLE_VERSION ||
        hdr.os_page_bytes == 0u ||
        (hdr.os_page_bytes % host_page) != 0u ||
        hdr.file_bytes != file_bytes ||
        (file_bytes % host_page) != 0u ||
        hdr.n_layers == 0u || hdr.n_experts_per_layer == 0u ||
        (uint64_t)hdr.n_layers * (uint64_t)hdr.n_experts_per_layer != hdr.total_slots) {
        munmap(mapped, (size_t)file_bytes);
        close(fd);
        return -1;
    }

    uint64_t dir_bytes = (uint64_t)hdr.total_slots * (uint64_t)sizeof(kont_emmu_bundle_entry_t);
    if (hdr.dir_off + dir_bytes > hdr.data_off || hdr.data_off > file_bytes) {
        munmap(mapped, (size_t)file_bytes);
        close(fd);
        return -1;
    }

    const kont_emmu_bundle_entry_t *entries =
        (const kont_emmu_bundle_entry_t *)(base + hdr.dir_off);
    if (emmu_bundle_header_digest(&hdr, entries) != hdr.header_crc64) {
        munmap(mapped, (size_t)file_bytes);
        close(fd);
        return -1;
    }

    /* Fail-closed directory verification: Metal page alignment + strict disjointness */
    uint64_t prev_end = hdr.data_off;
    uint32_t populated = 0u;
    uint64_t tot_payload = 0u;
    uint64_t tot_aligned = 0u;
    for (uint32_t i = 0; i < hdr.total_slots; i++) {
        const kont_emmu_bundle_entry_t *e = &entries[i];
        if (e->aligned_len == 0u) continue;
        if (!kont_emmu_bundle_is_metal_nocopy_aligned(e->aligned_off, e->aligned_len, host_page) ||
            e->aligned_off < hdr.data_off ||
            e->aligned_len < e->payload_len ||
            e->aligned_off + e->aligned_len > file_bytes ||
            e->aligned_off < prev_end) {
            /* Note: slots may be written in any order, so check general pairwise disjointness if out-of-order */
            if (!kont_emmu_bundle_is_metal_nocopy_aligned(e->aligned_off, e->aligned_len, host_page) ||
                e->aligned_off < hdr.data_off ||
                e->aligned_len < e->payload_len ||
                e->aligned_off + e->aligned_len > file_bytes) {
                munmap(mapped, (size_t)file_bytes);
                close(fd);
                return -1;
            }
            for (uint32_t j = 0; j < i; j++) {
                if (entries[j].aligned_len > 0u &&
                    !kont_emmu_bundle_disjoint(entries[j].aligned_off, entries[j].aligned_len,
                                               e->aligned_off, e->aligned_len)) {
                    munmap(mapped, (size_t)file_bytes);
                    close(fd);
                    return -1;
                }
            }
        }
        if (e->aligned_off + e->aligned_len > prev_end) {
            prev_end = e->aligned_off + e->aligned_len;
        }
        populated++;
        tot_payload += e->payload_len;
        tot_aligned += e->aligned_len;
    }

    kont_emmu_bundle_t *b = (kont_emmu_bundle_t *)calloc(1u, sizeof(*b));
    if (!b) {
        munmap(mapped, (size_t)file_bytes);
        close(fd);
        return -1;
    }

    b->fd = fd;
    b->base = (uint8_t *)mapped;
    b->file_bytes = file_bytes;
    b->os_page_bytes = host_page;
    b->hdr = hdr;
    b->entries = entries;
    b->populated_slots = populated;
    b->total_payload_bytes = tot_payload;
    b->total_aligned_bytes = tot_aligned;
    b->ring_cap = cap;
    b->ring_mask = cap - 1u;
    b->ring_slots = (uint32_t *)calloc(cap, sizeof(uint32_t));
    if (!b->ring_slots) {
        munmap(mapped, (size_t)file_bytes);
        close(fd);
        free(b);
        return -1;
    }

    pthread_mutex_init(&b->wake_mu, NULL);
    pthread_cond_init(&b->wake_cv, NULL);
    pthread_cond_init(&b->drain_cv, NULL);
    atomic_init(&b->ring_head, 0u);
    atomic_init(&b->ring_tail, 0u);
    atomic_init(&b->stop_flag, 0u);
    atomic_init(&b->worker_running, 0u);
    atomic_init(&b->prefetched_bytes, 0u);
    atomic_init(&b->reclaimed_bytes, 0u);
    atomic_init(&b->bursts_enqueued, 0u);
    atomic_init(&b->bursts_completed, 0u);
    atomic_init(&b->dropped_hints, 0u);
    atomic_init(&b->exact_reclaims, 0u);

    if (start_async_worker != 0u) {
        atomic_store_explicit(&b->worker_running, 1u, memory_order_release);
        if (pthread_create(&b->worker_thread, NULL, emmu_bundle_prefetch_worker, b) != 0) {
            atomic_store_explicit(&b->worker_running, 0u, memory_order_release);
            pthread_cond_destroy(&b->drain_cv);
            pthread_cond_destroy(&b->wake_cv);
            pthread_mutex_destroy(&b->wake_mu);
            free(b->ring_slots);
            munmap(mapped, (size_t)file_bytes);
            close(fd);
            free(b);
            return -1;
        }
    }

    *out_bundle = b;
    return 0;
}

void kont_emmu_bundle_close(kont_emmu_bundle_t *bundle) {
    if (!bundle) return;
    if (atomic_load_explicit(&bundle->worker_running, memory_order_acquire) != 0u) {
        pthread_mutex_lock(&bundle->wake_mu);
        atomic_store_explicit(&bundle->stop_flag, 1u, memory_order_release);
        pthread_cond_broadcast(&bundle->wake_cv);
        pthread_mutex_unlock(&bundle->wake_mu);
        (void)pthread_join(bundle->worker_thread, NULL);
    }
    /* Formally proven precondition: worker MUST be joined before munmap */
    if (kont_emmu_bundle_unmap_admitted(
            atomic_load_explicit(&bundle->worker_running, memory_order_acquire))) {
        if (bundle->base && bundle->file_bytes > 0u) {
            (void)munmap(bundle->base, (size_t)bundle->file_bytes);
        }
    }
    if (bundle->fd >= 0) close(bundle->fd);
    pthread_cond_destroy(&bundle->drain_cv);
    pthread_cond_destroy(&bundle->wake_cv);
    pthread_mutex_destroy(&bundle->wake_mu);
    free(bundle->ring_slots);
    free(bundle);
}

int kont_emmu_bundle_view_expert(const kont_emmu_bundle_t *bundle,
                                 uint32_t layer_id,
                                 uint32_t expert_id,
                                 uint32_t verify_crc,
                                 kont_emmu_bundle_view_t *out_view) {
    if (!bundle || !out_view || layer_id >= bundle->hdr.n_layers ||
        expert_id >= bundle->hdr.n_experts_per_layer) {
        return -1;
    }
    uint32_t idx = layer_id * bundle->hdr.n_experts_per_layer + expert_id;
    const kont_emmu_bundle_entry_t *e = &bundle->entries[idx];
    if (e->aligned_len == 0u) return -1;

    const uint8_t *ptr = bundle->base + e->aligned_off;
    if (verify_crc != 0u) {
        if (kont_emmu_bundle_crc64(ptr, (size_t)e->payload_len) != e->payload_crc64) {
            return -2; /* fail-closed CRC integrity violation */
        }
    }

    memset(out_view, 0, sizeof(*out_view));
    out_view->base_ptr     = ptr;
    out_view->gate_ptr     = e->gate_bytes ? (ptr + e->gate_off) : NULL;
    out_view->up_ptr       = e->up_bytes   ? (ptr + e->up_off)   : NULL;
    out_view->down_ptr     = e->down_bytes ? (ptr + e->down_off) : NULL;
    out_view->aux_ptr      = e->aux_bytes  ? (ptr + e->aux_off)  : NULL;
    out_view->aligned_off  = e->aligned_off;
    out_view->aligned_len  = e->aligned_len;
    out_view->payload_len  = e->payload_len;
    out_view->gate_bytes   = e->gate_bytes;
    out_view->up_bytes     = e->up_bytes;
    out_view->down_bytes   = e->down_bytes;
    out_view->aux_bytes    = e->aux_bytes;
    out_view->quant_tier   = e->quant_tier;
    out_view->quant_dtype  = e->quant_dtype;
    out_view->payload_crc64 = e->payload_crc64;
    out_view->metal_nocopy_aligned = (uint32_t)kont_emmu_bundle_is_metal_nocopy_aligned(
        (uint64_t)(uintptr_t)ptr, e->aligned_len, bundle->os_page_bytes);
    return 0;
}

int kont_emmu_bundle_prefetch_sync(kont_emmu_bundle_t *bundle,
                                   uint32_t layer_id,
                                   uint32_t expert_id) {
    if (!bundle || layer_id >= bundle->hdr.n_layers ||
        expert_id >= bundle->hdr.n_experts_per_layer) {
        return -1;
    }
    uint32_t idx = layer_id * bundle->hdr.n_experts_per_layer + expert_id;
    atomic_fetch_add_explicit(&bundle->bursts_enqueued, 1u, memory_order_relaxed);
    return emmu_bundle_issue_dma_burst(bundle, idx);
}

int kont_emmu_bundle_enqueue_prefetch(kont_emmu_bundle_t *bundle,
                                      uint32_t layer_id,
                                      uint32_t expert_id) {
    if (!bundle || layer_id >= bundle->hdr.n_layers ||
        expert_id >= bundle->hdr.n_experts_per_layer) {
        return -1;
    }
    uint32_t idx = layer_id * bundle->hdr.n_experts_per_layer + expert_id;
    if (bundle->entries[idx].aligned_len == 0u) return -1;

    if (atomic_load_explicit(&bundle->worker_running, memory_order_acquire) == 0u) {
        return kont_emmu_bundle_prefetch_sync(bundle, layer_id, expert_id);
    }

    uint64_t head = atomic_load_explicit(&bundle->ring_head, memory_order_relaxed);
    uint64_t tail = atomic_load_explicit(&bundle->ring_tail, memory_order_acquire);
    if (!kont_emmu_spsc_can_push(head, tail, bundle->ring_cap)) {
        atomic_fetch_add_explicit(&bundle->dropped_hints, 1u, memory_order_relaxed);
        return 1; /* non-blocking drop on ring saturation */
    }

    bundle->ring_slots[head & bundle->ring_mask] = idx;
    atomic_store_explicit(&bundle->ring_head, head + 1u, memory_order_release);
    atomic_fetch_add_explicit(&bundle->bursts_enqueued, 1u, memory_order_relaxed);

    if (head == tail) {
        pthread_mutex_lock(&bundle->wake_mu);
        pthread_cond_signal(&bundle->wake_cv);
        pthread_mutex_unlock(&bundle->wake_mu);
    }
    return 0;
}

uint32_t kont_emmu_bundle_prefetch_sketch_lookahead(kont_emmu_bundle_t *bundle,
                                                    uint32_t next_layer_id,
                                                    uint64_t moe_routing_sketch,
                                                    uint32_t max_experts) {
    if (!bundle || next_layer_id >= bundle->hdr.n_layers || moe_routing_sketch == 0u) {
        return 0u;
    }
    uint32_t limit = (max_experts == 0u) ? 64u : max_experts;
    uint32_t issued = 0u;
    for (uint32_t bit = 0u; bit < 64u && issued < limit; bit++) {
        if ((moe_routing_sketch & (UINT64_C(1) << bit)) == 0u) continue;
        uint32_t eid = bit % bundle->hdr.n_experts_per_layer;
        if (bundle->entries[next_layer_id * bundle->hdr.n_experts_per_layer + eid].aligned_len == 0u) {
            continue;
        }
        if (kont_emmu_bundle_enqueue_prefetch(bundle, next_layer_id, eid) == 0) {
            issued++;
        }
    }
    return issued;
}

int kont_emmu_bundle_drain_async(kont_emmu_bundle_t *bundle) {
    if (!bundle) return -1;
    if (atomic_load_explicit(&bundle->worker_running, memory_order_acquire) == 0u) {
        return 0;
    }
    pthread_mutex_lock(&bundle->wake_mu);
    while (atomic_load_explicit(&bundle->ring_tail, memory_order_acquire) <
           atomic_load_explicit(&bundle->ring_head, memory_order_acquire)) {
        pthread_cond_signal(&bundle->wake_cv);
        pthread_cond_wait(&bundle->drain_cv, &bundle->wake_mu);
    }
    pthread_mutex_unlock(&bundle->wake_mu);
    return 0;
}

int kont_emmu_bundle_reclaim_expert(kont_emmu_bundle_t *bundle,
                                    uint32_t layer_id,
                                    uint32_t expert_id) {
    if (!bundle || layer_id >= bundle->hdr.n_layers ||
        expert_id >= bundle->hdr.n_experts_per_layer) {
        return -1;
    }
    uint32_t idx = layer_id * bundle->hdr.n_experts_per_layer + expert_id;
    const kont_emmu_bundle_entry_t *e = &bundle->entries[idx];
    if (e->aligned_len == 0u) return -1;
    if (!kont_emmu_bundle_is_metal_nocopy_aligned(e->aligned_off, e->aligned_len,
                                                  bundle->os_page_bytes)) {
        return -1;
    }
    /* 100.0% exact page reclamation: inwardLo == aligned_off, inwardHi == aligned_off + aligned_len */
    (void)madvise(bundle->base + e->aligned_off, (size_t)e->aligned_len, MADV_DONTNEED);
    atomic_fetch_add_explicit(&bundle->reclaimed_bytes, e->aligned_len, memory_order_relaxed);
    atomic_fetch_add_explicit(&bundle->exact_reclaims, 1u, memory_order_relaxed);
    return 0;
}

int kont_emmu_bundle_bind_vm(const kont_emmu_bundle_t *bundle,
                             const char *bundle_path,
                             kont_emmu_expert_vm_t *vm,
                             uint32_t *out_shard_idx) {
    if (!bundle || !bundle_path || !vm) return -1;
    int32_t shard_idx = kont_emmu_vm_attach_shard(vm, bundle_path);
    if (shard_idx < 0) return -1;
    for (uint32_t l = 0u; l < bundle->hdr.n_layers; l++) {
        for (uint32_t e = 0u; e < bundle->hdr.n_experts_per_layer; e++) {
            const kont_emmu_bundle_entry_t *ent =
                &bundle->entries[l * bundle->hdr.n_experts_per_layer + e];
            if (ent->aligned_len == 0u) continue;
            if (kont_emmu_vm_register_slot(vm, (uint32_t)shard_idx, ent->aligned_off,
                                           ent->aligned_len, l, e, 0u) < 0) {
                return -1;
            }
        }
    }
    if (out_shard_idx) *out_shard_idx = (uint32_t)shard_idx;
    return 0;
}

int kont_emmu_bundle_get_stats(const kont_emmu_bundle_t *bundle,
                               kont_emmu_bundle_stats_t *out_stats) {
    if (!bundle || !out_stats) return -1;
    memset(out_stats, 0, sizeof(*out_stats));
    out_stats->file_bytes          = bundle->file_bytes;
    out_stats->os_page_bytes       = bundle->os_page_bytes;
    out_stats->total_payload_bytes = bundle->total_payload_bytes;
    out_stats->total_aligned_bytes = bundle->total_aligned_bytes;
    out_stats->prefetched_bytes    = atomic_load_explicit(&bundle->prefetched_bytes, memory_order_relaxed);
    out_stats->reclaimed_bytes     = atomic_load_explicit(&bundle->reclaimed_bytes, memory_order_relaxed);
    out_stats->n_layers            = bundle->hdr.n_layers;
    out_stats->n_experts_per_layer = bundle->hdr.n_experts_per_layer;
    out_stats->populated_slots     = bundle->populated_slots;
    out_stats->ring_capacity       = bundle->ring_cap;
    out_stats->async_worker_active = atomic_load_explicit(&bundle->worker_running, memory_order_acquire);
    out_stats->bursts_enqueued     = atomic_load_explicit(&bundle->bursts_enqueued, memory_order_relaxed);
    out_stats->bursts_completed    = atomic_load_explicit(&bundle->bursts_completed, memory_order_relaxed);
    out_stats->dropped_hints       = atomic_load_explicit(&bundle->dropped_hints, memory_order_relaxed);
    out_stats->exact_reclaims      = atomic_load_explicit(&bundle->exact_reclaims, memory_order_relaxed);
    return 0;
}
