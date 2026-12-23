/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Minimal Zero-Protocol Blind Interconnect Staging Actuator ABI (Header-Only C11)
 * (`csrc/include/kont_interconnect_actuator.h`, `48.02`, `48.05`-`48.07`).
 *
 * Symmetric sibling of `csrc/include/kont_gpu_device.h` (strictly enforced by
 * `dev/check-actuator-boundary.ss` and `just verify-portable-c11`):
 *   - ZERO `.c` files in `csrc/`, ZERO protocol/routing/gossip/Shannon/Law-3
 *     logic, ZERO OS mutexes, ZERO subprocess forks.
 *   - Exposes ONLY 7 blind interconnect hardware primitives:
 *       1. `kont_ic_open`        (POSIX mmap MAP_SHARED / shm_open / verbs / Ascend)
 *       2. `kont_ic_close`       (unmap + verbs/handle teardown)
 *       3. `kont_ic_post_tx`     (10-QP & bounds gate + C11 Vyukov MPMC / ibv_post_send)
 *       4. `kont_ic_harvest_cq`  (bounded <=32 lock-free C11 MPMC / ibv_poll_cq harvest)
 *       5. `kont_ic_write_slice` (bounds-checked zero-syscall memcpy into 32 MiB arena)
 *       6. `kont_ic_read_slice`  (bounds-checked zero-syscall memcpy from 32 MiB arena)
 *       7. `kont_ic_probe_caps`  (zero-fork getifaddrs + sysfs/dev interconnect probe)
 */
#ifndef KONT_INTERCONNECT_ACTUATOR_H
#define KONT_INTERCONNECT_ACTUATOR_H

#include <stdint.h>
#include <stddef.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#if defined(__APPLE__) || defined(__linux__) || defined(__unix__)
  #include <fcntl.h>
  #include <unistd.h>
  #include <sys/mman.h>
  #include <ifaddrs.h>
#endif

#if defined(KONTINUUM_HAVE_VERBS)
  /* macOS 26.2+ TB5 (-lrdma) and Linux RoCEv2/IB (-libverbs) standard header */
  #include <infiniband/verbs.h>
#endif

#ifndef MAP_ANON
  #ifdef MAP_ANONYMOUS
    #define MAP_ANON MAP_ANONYMOUS
  #endif
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_IC_ARENA_TOTAL_BYTES    (32u * 1024u * 1024u) /* 32 MiB (`0x2000000`) */
#define KONT_IC_CTRL_BYTES           (1u  * 1024u * 1024u) /* 1 MiB control partition */
#define KONT_IC_MAX_UC_QPS           10u
#define KONT_IC_MAX_HARVEST          32
#define KONT_IC_MAX_WR_BATCH         32u
#define KONT_IC_POST_DEFER_DOORBELL  (1u << 8)             /* stage WR in chained batch */
#define KONT_IC_RING_TELEM_OFF       384u                  /* offset of mmio_doorbells */
#define KONT_IC_RING_SLOTS           256u
#define KONT_IC_RING_MASK            (KONT_IC_RING_SLOTS - 1u)
#define KONT_IC_INIT_BUSY            0x4B494330u
#define KONT_IC_INIT_READY           0x4B494331u           /* 'KIC1' */

enum kont_ic_provider_kind {
    KONT_IC_PROV_STILL_LOOPBACK = 0,
    KONT_IC_PROV_FILE_SHM       = 1,
    KONT_IC_PROV_IBVERBS_UC     = 2,
    KONT_IC_PROV_ASCEND_P2P     = 3,
    KONT_IC_PROV_IP_ESCAPE      = 4
};

enum kont_ic_status_code {
    KONT_IC_OK               = 0,
    KONT_IC_ERR_RING_FULL    = 1,
    KONT_IC_ERR_UC_DROPPED   = 2,
    KONT_IC_ERR_QP_CAP_EVICT = 3,
    KONT_IC_ERR_INTEGRITY    = 4
};

/* 16-Byte blind submission/completion descriptor. */
typedef struct {
    uint32_t arena_offset;
    uint32_t frame_bytes;
    uint16_t peer_slot;
    uint16_t status;
    uint32_t fiber_ticket;
} kont_ic_desc_t;

/* 128B cache-line isolated lock-free Vyukov MPMC ring header placed at arena[0..1MiB). */
typedef struct {
    _Alignas(128) _Atomic uint32_t init_magic;
    _Alignas(128) _Atomic uint64_t sq_head;
    _Alignas(128) _Atomic uint64_t sq_tail;
    _Alignas(128) _Atomic uint64_t mmio_doorbells;    /* offset 384 */
    _Atomic uint64_t               wrs_posted;        /* offset 392 */
    _Atomic uint64_t               coalesced_flushes; /* offset 400 */
    _Alignas(128) _Atomic uint64_t sq_seqs[KONT_IC_RING_SLOTS];
    _Alignas(128) kont_ic_desc_t   sq_ring[KONT_IC_RING_SLOTS];
} kont_ic_ring_t;

_Static_assert(sizeof(kont_ic_desc_t) == 16u, "16B blind interconnect descriptor");
_Static_assert(offsetof(kont_ic_ring_t, mmio_doorbells) == KONT_IC_RING_TELEM_OFF,
               "mmio_doorbells pinned at offset 384");
_Static_assert(offsetof(kont_ic_ring_t, wrs_posted) == KONT_IC_RING_TELEM_OFF + 8u,
               "wrs_posted pinned at offset 392");
_Static_assert(offsetof(kont_ic_ring_t, coalesced_flushes) == KONT_IC_RING_TELEM_OFF + 16u,
               "coalesced_flushes pinned at offset 400");
_Static_assert(sizeof(kont_ic_ring_t) <= KONT_IC_CTRL_BYTES, "ring fits inside 1 MiB control partition");

/* Per-process opaque endpoint handle pointing into the 32 MiB mmap arena. */
typedef struct kont_ic_handle {
    uint32_t        provider_kind;
    uint32_t        qp_limit;
    uint32_t        arena_bytes;
    uint32_t        is_shared;
    uint8_t        *base_ptr;
    kont_ic_ring_t *ring;
    _Atomic uint32_t pending_wrs[KONT_IC_MAX_UC_QPS];
#if defined(KONTINUUM_HAVE_VERBS)
    struct ibv_context *verbs_ctx;
    struct ibv_pd      *verbs_pd;
    struct ibv_mr      *staging_mr;
    struct ibv_cq      *tx_cq;
    struct ibv_qp      *uc_qps[KONT_IC_MAX_UC_QPS];
    struct ibv_sge      verb_sges[KONT_IC_MAX_UC_QPS][KONT_IC_MAX_WR_BATCH];
    struct ibv_send_wr  verb_wrs[KONT_IC_MAX_UC_QPS][KONT_IC_MAX_WR_BATCH];
    uint32_t            verb_pending[KONT_IC_MAX_UC_QPS];
#endif
} kont_ic_handle_t;

static inline int kont_ic_slice_valid(uint32_t off, uint32_t nbytes, uint32_t total) {
    return (off <= total) && (nbytes <= (total - off));
}

static inline void kont_ic_ring_init_once(kont_ic_ring_t *r) {
    uint32_t expected = 0u;
    if (atomic_compare_exchange_strong_explicit(
            &r->init_magic, &expected, KONT_IC_INIT_BUSY,
            memory_order_acq_rel, memory_order_acquire)) {
        atomic_store_explicit(&r->sq_head, 0u, memory_order_relaxed);
        atomic_store_explicit(&r->sq_tail, 0u, memory_order_relaxed);
        atomic_store_explicit(&r->mmio_doorbells, 0u, memory_order_relaxed);
        atomic_store_explicit(&r->wrs_posted, 0u, memory_order_relaxed);
        atomic_store_explicit(&r->coalesced_flushes, 0u, memory_order_relaxed);
        for (uint32_t i = 0u; i < KONT_IC_RING_SLOTS; ++i) {
            atomic_store_explicit(&r->sq_seqs[i], (uint64_t)i, memory_order_relaxed);
        }
        atomic_store_explicit(&r->init_magic, KONT_IC_INIT_READY, memory_order_release);
    } else {
        /* Brief spin if peer process is mid-init; never overwrites an intact SIGKILL arena. */
        while (atomic_load_explicit(&r->init_magic, memory_order_acquire) == KONT_IC_INIT_BUSY) {
            /* wait for peer init_once */
        }
    }
}

/* 1. Open/attach 32 MiB zero-syscall mmap staging arena (MAP_SHARED or MAP_ANON). */
static inline kont_ic_handle_t *kont_ic_open(
    int32_t prov_kind, const char *path, int32_t qp_limit)
{
#if defined(__APPLE__) || defined(__linux__) || defined(__unix__)
    void *mem = MAP_FAILED;
    uint32_t shared = 0u;
    if (prov_kind == KONT_IC_PROV_FILE_SHM && path != NULL && path[0] != '\0') {
        int fd = -1;
        if (strncmp(path, "shm:", 4) == 0 && path[4] != '\0') {
            fd = shm_open(path + 4, O_CREAT | O_RDWR, 0600);
        } else {
            fd = open(path, O_CREAT | O_RDWR, 0600);
        }
        if (fd < 0) return NULL;
        if (ftruncate(fd, (off_t)KONT_IC_ARENA_TOTAL_BYTES) != 0) {
            close(fd);
            return NULL;
        }
        mem = mmap(NULL, (size_t)KONT_IC_ARENA_TOTAL_BYTES,
                   PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        close(fd);
        shared = 1u;
    } else {
        mem = mmap(NULL, (size_t)KONT_IC_ARENA_TOTAL_BYTES,
                   PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    }
    if (mem == MAP_FAILED) return NULL;
    kont_ic_handle_t *h = (kont_ic_handle_t *)calloc(1u, sizeof(kont_ic_handle_t));
    if (h == NULL) {
        munmap(mem, (size_t)KONT_IC_ARENA_TOTAL_BYTES);
        return NULL;
    }
    h->provider_kind = (prov_kind >= 0) ? (uint32_t)prov_kind : (uint32_t)KONT_IC_PROV_STILL_LOOPBACK;
    h->qp_limit      = (qp_limit > 0) ? (uint32_t)qp_limit : KONT_IC_MAX_UC_QPS;
    h->arena_bytes   = KONT_IC_ARENA_TOTAL_BYTES;
    h->is_shared     = shared;
    h->base_ptr      = (uint8_t *)mem;
    h->ring          = (kont_ic_ring_t *)mem;
    kont_ic_ring_init_once(h->ring);
#if defined(KONTINUUM_HAVE_VERBS)
    if (h->provider_kind == (uint32_t)KONT_IC_PROV_IBVERBS_UC) {
        int num_devs = 0;
        struct ibv_device **dev_list = ibv_get_device_list(&num_devs);
        if (dev_list != NULL && num_devs > 0) {
            h->verbs_ctx = ibv_open_device(dev_list[0]);
            if (h->verbs_ctx != NULL) {
                h->verbs_pd = ibv_alloc_pd(h->verbs_ctx);
                if (h->verbs_pd != NULL) {
                    /* Strictly 1 static 32 MiB MR (`mrCount == 1`); EMUU main KV pools 0-pinned. */
                    h->staging_mr = ibv_reg_mr(
                        h->verbs_pd, mem, (size_t)KONT_IC_ARENA_TOTAL_BYTES,
                        IBV_ACCESS_LOCAL_WRITE);
                    h->tx_cq = ibv_create_cq(h->verbs_ctx, (int)KONT_IC_RING_SLOTS, NULL, NULL, 0);
                    if (h->staging_mr != NULL && h->tx_cq != NULL) {
                        uint32_t nq = (h->qp_limit < KONT_IC_MAX_UC_QPS)
                            ? h->qp_limit : KONT_IC_MAX_UC_QPS;
                        for (uint32_t qi = 0u; qi < nq; ++qi) {
                            struct ibv_qp_init_attr qattr;
                            memset(&qattr, 0, sizeof(qattr));
                            qattr.send_cq             = h->tx_cq;
                            qattr.recv_cq             = h->tx_cq;
                            qattr.qp_type             = IBV_QPT_UC;
                            qattr.cap.max_send_wr     = KONT_IC_RING_SLOTS;
                            qattr.cap.max_recv_wr     = KONT_IC_RING_SLOTS;
                            qattr.cap.max_send_sge    = 1u;
                            qattr.cap.max_recv_sge    = 1u;
                            h->uc_qps[qi] = ibv_create_qp(h->verbs_pd, &qattr);
                        }
                    }
                }
            }
        }
        if (dev_list != NULL) ibv_free_device_list(dev_list);
    }
#endif
    return h;
#else
    (void)prov_kind; (void)path; (void)qp_limit;
    return NULL;
#endif
}

/* 2. Close & unmap blind interconnect endpoint. */
static inline void kont_ic_close(kont_ic_handle_t *h) {
    if (h == NULL) return;
#if defined(KONTINUUM_HAVE_VERBS)
    for (uint32_t i = 0u; i < KONT_IC_MAX_UC_QPS; ++i) {
        if (h->uc_qps[i] != NULL) ibv_destroy_qp(h->uc_qps[i]);
    }
    if (h->tx_cq != NULL)      ibv_destroy_cq(h->tx_cq);
    if (h->staging_mr != NULL) ibv_dereg_mr(h->staging_mr);
    if (h->verbs_pd != NULL)   ibv_dealloc_pd(h->verbs_pd);
    if (h->verbs_ctx != NULL)  ibv_close_device(h->verbs_ctx);
#endif
#if defined(__APPLE__) || defined(__linux__) || defined(__unix__)
    if (h->base_ptr != NULL) {
        munmap(h->base_ptr, (size_t)h->arena_bytes);
    }
#endif
    free(h);
}

/* 3. Blind lock-free doorbell post (10-QP, 512B Ascend, bounds, & 1..32 chained-WR coalescing). */
static inline int32_t kont_ic_post_tx(
    kont_ic_handle_t *h, uint32_t bucket_cls, uint32_t peer_slot,
    uint32_t off, uint32_t frame_bytes, uint32_t ticket)
{
    uint32_t defer = (bucket_cls & KONT_IC_POST_DEFER_DOORBELL) ? 1u : 0u;
    if (h == NULL || h->ring == NULL) return KONT_IC_ERR_INTEGRITY;
    if (peer_slot >= h->qp_limit && h->provider_kind != (uint32_t)KONT_IC_PROV_IP_ESCAPE) {
        return KONT_IC_ERR_QP_CAP_EVICT;
    }
    if (!kont_ic_slice_valid(off, frame_bytes, h->arena_bytes)) {
        return KONT_IC_ERR_INTEGRITY;
    }
    if (h->provider_kind == (uint32_t)KONT_IC_PROV_ASCEND_P2P &&
        (frame_bytes < 512u || (off & 511u) != 0u)) {
        return KONT_IC_ERR_INTEGRITY;
    }
    kont_ic_ring_t *r = h->ring;
#if defined(KONTINUUM_HAVE_VERBS)
    if (h->provider_kind == (uint32_t)KONT_IC_PROV_IBVERBS_UC &&
        h->staging_mr != NULL && peer_slot < KONT_IC_MAX_UC_QPS && h->uc_qps[peer_slot] != NULL) {
        uint32_t idx = h->verb_pending[peer_slot];
        if (idx >= KONT_IC_MAX_WR_BATCH) idx = 0u;
        struct ibv_sge *sge = &h->verb_sges[peer_slot][idx];
        sge->addr   = (uintptr_t)(h->base_ptr + off);
        sge->length = frame_bytes;
        sge->lkey   = h->staging_mr->lkey;
        struct ibv_send_wr *wr = &h->verb_wrs[peer_slot][idx];
        memset(wr, 0, sizeof(*wr));
        wr->wr_id      = (uint64_t)ticket;
        wr->sg_list    = sge;
        wr->num_sge    = 1;
        wr->opcode     = IBV_WR_SEND;
        wr->send_flags = IBV_SEND_SIGNALED;
        wr->next       = NULL;
        if (idx > 0u) h->verb_wrs[peer_slot][idx - 1u].next = wr;
        uint32_t count = idx + 1u;
        if (defer && count < KONT_IC_MAX_WR_BATCH) {
            h->verb_pending[peer_slot] = count;
            atomic_fetch_add_explicit(&r->wrs_posted, 1u, memory_order_relaxed);
            return KONT_IC_OK;
        }
        h->verb_pending[peer_slot] = 0u;
        struct ibv_send_wr *bad_wr = NULL;
        int rc = ibv_post_send(h->uc_qps[peer_slot], &h->verb_wrs[peer_slot][0], &bad_wr);
        if (rc != 0) return KONT_IC_ERR_UC_DROPPED;
        atomic_fetch_add_explicit(&r->wrs_posted, 1u, memory_order_relaxed);
        atomic_fetch_add_explicit(&r->mmio_doorbells, 1u, memory_order_relaxed);
        if (count >= 2u) {
            atomic_fetch_add_explicit(&r->coalesced_flushes, 1u, memory_order_relaxed);
        }
        return KONT_IC_OK;
    }
#endif
    for (;;) {
        uint64_t pos  = atomic_load_explicit(&r->sq_tail, memory_order_relaxed);
        uint32_t slot = (uint32_t)(pos & KONT_IC_RING_MASK);
        uint64_t seq  = atomic_load_explicit(&r->sq_seqs[slot], memory_order_acquire);
        int64_t  diff = (int64_t)seq - (int64_t)pos;
        if (diff == 0) {
            if (atomic_compare_exchange_weak_explicit(
                    &r->sq_tail, &pos, pos + 1u,
                    memory_order_acq_rel, memory_order_relaxed)) {
                r->sq_ring[slot].arena_offset = off;
                r->sq_ring[slot].frame_bytes  = frame_bytes;
                r->sq_ring[slot].peer_slot    = (uint16_t)(peer_slot & 0xFFFFu);
                r->sq_ring[slot].status       = (uint16_t)KONT_IC_OK;
                r->sq_ring[slot].fiber_ticket = ticket;
                atomic_store_explicit(&r->sq_seqs[slot], pos + 1u, memory_order_release);
                atomic_fetch_add_explicit(&r->wrs_posted, 1u, memory_order_relaxed);
                uint32_t pslot = (peer_slot < KONT_IC_MAX_UC_QPS) ? peer_slot : 0u;
                if (defer) {
                    uint32_t prev  = atomic_fetch_add_explicit(&h->pending_wrs[pslot], 1u, memory_order_acq_rel);
                    uint32_t cur   = prev + 1u;
                    while (cur >= KONT_IC_MAX_WR_BATCH) {
                        if (atomic_compare_exchange_weak_explicit(
                                &h->pending_wrs[pslot], &cur, cur - KONT_IC_MAX_WR_BATCH,
                                memory_order_acq_rel, memory_order_relaxed)) {
                            atomic_fetch_add_explicit(&r->mmio_doorbells, 1u, memory_order_relaxed);
                            atomic_fetch_add_explicit(&r->coalesced_flushes, 1u, memory_order_relaxed);
                            break;
                        }
                    }
                } else {
                    uint32_t drained = atomic_exchange_explicit(&h->pending_wrs[pslot], 0u, memory_order_acq_rel);
                    atomic_fetch_add_explicit(&r->mmio_doorbells, 1u, memory_order_relaxed);
                    if (drained >= 1u) {
                        atomic_fetch_add_explicit(&r->coalesced_flushes, 1u, memory_order_relaxed);
                    }
                }
                return KONT_IC_OK;
            }
        } else if (diff < 0) {
            return KONT_IC_ERR_RING_FULL;
        }
    }
}

/* 4. Blind bounded non-blocking completion harvest (<=32 CQEs, 0 alloc, 0 syscalls). */
static inline int32_t kont_ic_harvest_cq(
    kont_ic_handle_t *h, int32_t budget,
    uint32_t *out_tickets, uint32_t *out_statuses)
{
    if (h == NULL || h->ring == NULL || out_tickets == NULL || out_statuses == NULL) {
        return -1;
    }
    int32_t lim = budget;
    if (lim <= 0) return 0;
    if (lim > KONT_IC_MAX_HARVEST) lim = KONT_IC_MAX_HARVEST;
#if defined(KONTINUUM_HAVE_VERBS)
    if (h->provider_kind == (uint32_t)KONT_IC_PROV_IBVERBS_UC && h->tx_cq != NULL) {
        struct ibv_wc wcs[KONT_IC_MAX_HARVEST];
        int n = ibv_poll_cq(h->tx_cq, lim, wcs);
        if (n < 0) return -1;
        for (int i = 0; i < n; ++i) {
            out_tickets[i]  = (uint32_t)wcs[i].wr_id;
            out_statuses[i] = (wcs[i].status == IBV_WC_SUCCESS)
                ? (uint32_t)KONT_IC_OK : (uint32_t)KONT_IC_ERR_UC_DROPPED;
        }
        return (int32_t)n;
    }
#endif
    kont_ic_ring_t *r = h->ring;
    int32_t cnt = 0;
    while (cnt < lim) {
        uint64_t pos  = atomic_load_explicit(&r->sq_head, memory_order_relaxed);
        uint32_t slot = (uint32_t)(pos & KONT_IC_RING_MASK);
        uint64_t seq  = atomic_load_explicit(&r->sq_seqs[slot], memory_order_acquire);
        int64_t  diff = (int64_t)seq - (int64_t)(pos + 1u);
        if (diff == 0) {
            if (atomic_compare_exchange_weak_explicit(
                    &r->sq_head, &pos, pos + 1u,
                    memory_order_acq_rel, memory_order_relaxed)) {
                out_tickets[cnt]  = r->sq_ring[slot].fiber_ticket;
                out_statuses[cnt] = (uint32_t)r->sq_ring[slot].status;
                atomic_store_explicit(&r->sq_seqs[slot], pos + (uint64_t)KONT_IC_RING_SLOTS,
                                      memory_order_release);
                cnt++;
            }
        } else if (diff < 0) {
            break;
        }
    }
    return cnt;
}

/* 5. Zero-syscall bounds-checked write into 32 MiB mmap staging arena. */
static inline int32_t kont_ic_write_slice(
    kont_ic_handle_t *h, uint32_t off, const uint8_t *src, uint32_t nbytes)
{
    if (h == NULL || h->base_ptr == NULL || (nbytes > 0u && src == NULL)) return -1;
    if (!kont_ic_slice_valid(off, nbytes, h->arena_bytes)) return -1;
    if (nbytes > 0u) memcpy(h->base_ptr + off, src, (size_t)nbytes);
    return 0;
}

/* 6. Zero-syscall bounds-checked read from 32 MiB mmap staging arena. */
static inline int32_t kont_ic_read_slice(
    kont_ic_handle_t *h, uint32_t off, uint8_t *dst, uint32_t nbytes)
{
    if (h == NULL || h->base_ptr == NULL || (nbytes > 0u && dst == NULL)) return -1;
    if (!kont_ic_slice_valid(off, nbytes, h->arena_bytes)) return -1;
    if (nbytes > 0u) memcpy(dst, h->base_ptr + off, (size_t)nbytes);
    return 0;
}

/* 7. Zero-fork OS hardware interconnect capability & interface CSV probe.
 * Layout: [0..3]="KIP1", [4]=os(1=macOS,2=Linux,0=other), [5]=flags
 * (bit0=HAVE_VERBS, bit1=HAVE_ASCEND, bit2=sysfs_ib, bit3=davinci_dev),
 * [6..7]=u16 LE csv_len, [8..8+csv_len)=deduplicated live interface names. */
static inline int32_t kont_ic_probe_caps(uint8_t *out_buf, uint32_t cap) {
    if (out_buf == NULL || cap < 8u) return -1;
    out_buf[0] = 'K'; out_buf[1] = 'I'; out_buf[2] = 'P'; out_buf[3] = '1';
#if defined(__APPLE__)
    out_buf[4] = 1u;
#elif defined(__linux__)
    out_buf[4] = 2u;
#else
    out_buf[4] = 0u;
#endif
    uint8_t flags = 0u;
#if defined(KONTINUUM_HAVE_VERBS)
    flags |= 1u;
#endif
#if defined(KONTINUUM_HAVE_ASCEND_P2P)
    flags |= 2u;
#endif
#if defined(__APPLE__) || defined(__linux__) || defined(__unix__)
    if (access("/sys/class/infiniband", R_OK) == 0) flags |= 4u;
    if (access("/dev/davinci0", F_OK) == 0)         flags |= 8u;
#endif
    out_buf[5] = flags;
    uint32_t pos = 8u;
#if defined(__APPLE__) || defined(__linux__) || defined(__unix__)
    struct ifaddrs *ifap = NULL;
    if (getifaddrs(&ifap) == 0 && ifap != NULL) {
        for (struct ifaddrs *cur = ifap; cur != NULL; cur = cur->ifa_next) {
            if (cur->ifa_name == NULL || cur->ifa_name[0] == '\0') continue;
            if (strcmp(cur->ifa_name, "lo") == 0 || strcmp(cur->ifa_name, "lo0") == 0) continue;
            size_t nlen = strlen(cur->ifa_name);
            /* Deduplicate repeated address families for the same interface name. */
            int dup = 0;
            uint32_t scan = 8u;
            while (scan < pos) {
                uint32_t tok_end = scan;
                while (tok_end < pos && out_buf[tok_end] != ',') tok_end++;
                if ((size_t)(tok_end - scan) == nlen &&
                    memcmp(out_buf + scan, cur->ifa_name, nlen) == 0) {
                    dup = 1;
                    break;
                }
                scan = (tok_end < pos) ? (tok_end + 1u) : pos;
            }
            if (dup) continue;
            uint32_t need = (uint32_t)nlen + ((pos > 8u) ? 1u : 0u);
            if (pos + need > cap) break;
            if (pos > 8u) out_buf[pos++] = ',';
            memcpy(out_buf + pos, cur->ifa_name, nlen);
            pos += (uint32_t)nlen;
        }
        freeifaddrs(ifap);
    }
#endif
    uint32_t csv_len = pos - 8u;
    out_buf[6] = (uint8_t)(csv_len & 0xFFu);
    out_buf[7] = (uint8_t)((csv_len >> 8) & 0xFFu);
    return (int32_t)pos;
}

#ifdef __cplusplus
}
#endif
#endif /* KONT_INTERCONNECT_ACTUATOR_H */
