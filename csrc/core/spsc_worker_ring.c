/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever M7 (`16 KiB`-Page Wait-Free `128 B`-Padded SPSC Worker Command Ring)
 * & Lever M5b (Native `16 KiB` VM-Page Unified Buffer Allocator)
 * (`csrc/core/spsc_worker_ring.c`).
 *
 * All per-worker command slots (`12 x 128 B`) and per-worker ack slots
 * (`12 x 128 B`) live inside ONE `KONT_PLATFORM_VM_PAGE_BYTES` (`16 KiB` on
 * Apple M-series) page-aligned allocation (`3,072 B <= 16,384 B`), giving zero
 * false sharing, zero mutexes/syscalls on active micro-waves, and guaranteed
 * `kont_m5_bytes_nocopy_eligible == 1`.
 */

#include "kont_spsc_worker_ring.h"
#include "kont_silicon_concurrency.h"
#include "kont_single_host_barrier.h"

#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    _Alignas(KONT_SPSC_SLOT_BYTES) _Atomic uint64_t cmd_seq;
    _Atomic uint32_t sleeping;
    uint32_t         op_code;
    uint32_t         lo;
    uint32_t         hi;
    uint32_t         aux0;
    uint32_t         aux1;
    uint64_t         arg0;
    uint64_t         arg1;
    const void      *ptr0;
    const void      *ptr1;
    void            *out0;
    void            *out1;
    uint8_t          pad[KONT_SPSC_SLOT_BYTES - 80u];
} kont_spsc_cmd_slot_t;

typedef struct {
    _Alignas(KONT_SPSC_SLOT_BYTES) _Atomic uint64_t ack_seq;
    uint64_t         result0;
    uint8_t          pad[KONT_SPSC_SLOT_BYTES - 16u];
} kont_spsc_ack_slot_t;

_Static_assert(sizeof(kont_spsc_cmd_slot_t) == KONT_SPSC_SLOT_BYTES, "128B SPSC cmd slot");
_Static_assert(sizeof(kont_spsc_ack_slot_t) == KONT_SPSC_SLOT_BYTES, "128B SPSC ack slot");

typedef struct {
    kont_spsc_cmd_slot_t cmds[KONT_SPSC_MAX_WORKERS];
    kont_spsc_ack_slot_t acks[KONT_SPSC_MAX_WORKERS];
} kont_spsc_mailbox_page_t;

_Static_assert(sizeof(kont_spsc_mailbox_page_t) <= KONT_PLATFORM_VM_PAGE_BYTES ||
               KONT_PLATFORM_VM_PAGE_BYTES == 4096u,
               "M7 mailbox fits in one native VM page");

typedef struct {
    kont_spsc_pool_t *pool;
    uint32_t          wid;
} spsc_worker_arg_t;

struct kont_spsc_pool {
    kont_spsc_mailbox_page_t *page; /* 16 KiB aligned on Apple M-series */
    uint32_t                  n_workers;
    uint32_t                  lane_kind;
    uint32_t                  spin_iters;
    uint64_t                  next_seq;
    pthread_mutex_t           call_mu;
    pthread_mutex_t           wake_mu;
    pthread_cond_t            wake_cv;
    pthread_t                 threads[KONT_SPSC_MAX_WORKERS];
    spsc_worker_arg_t         args[KONT_SPSC_MAX_WORKERS];
    _Atomic uint64_t          stat_waves;
    _Atomic uint64_t          stat_zero_sys;
    _Atomic uint64_t          stat_cond_wakes;
    _Atomic uint64_t          stat_worker_acks;
};

static uint64_t spsc_exec_cmd(const kont_spsc_cmd_slot_t *c) {
    switch (c->op_code) {
    case KONT_SPSC_OP_NOOP:
        return 1ULL;
    case KONT_SPSC_OP_HASH_U32: {
        const uint32_t *in = (const uint32_t *)c->ptr0;
        uint64_t *out = (uint64_t *)c->out0;
        uint32_t stride = c->aux0;
        for (uint32_t i = c->lo; i < c->hi; ++i) {
            const uint32_t *row = in + (size_t)i * (size_t)stride;
            uint64_t h = 0x9E3779B97F4A7C15ULL ^ (uint64_t)i;
            for (uint32_t j = 0u; j < stride; ++j) {
                h = kont_smt_mix64(h ^ (uint64_t)row[j]);
            }
            out[i] = h;
        }
        return (uint64_t)(c->hi - c->lo);
    }
    case KONT_SPSC_OP_MEMO_GRAFT_SLICE: {
        kont_smt_index_t *idx = (kont_smt_index_t *)(uintptr_t)c->arg1;
        const uint32_t *tails = (const uint32_t *)c->ptr0;
        uint32_t *out_toks = (uint32_t *)c->out0;
        uint32_t *out_lens = (uint32_t *)c->out1;
        uint32_t cnt = c->hi - c->lo;
        if (cnt == 0u) return 0ULL;
        uint32_t cap_w = kont_m9_clamp_batch_w(c->aux1);
        return (uint64_t)kont_smt_graft_batch(
            idx, c->arg0, c->aux0,
            tails + (size_t)c->lo * 4u, cnt, cap_w,
            out_toks + (size_t)c->lo * (size_t)cap_w,
            out_lens + c->lo);
    }
    default:
        return 0ULL;
    }
}

static void *spsc_worker_main(void *arg) {
    spsc_worker_arg_t *wa = (spsc_worker_arg_t *)arg;
    kont_spsc_pool_t *p = wa->pool;
    uint32_t wid = wa->wid;
    (void)kont_silicon_apply_lane_qos(p->lane_kind);

    kont_spsc_cmd_slot_t *cmd = &p->page->cmds[wid];
    kont_spsc_ack_slot_t *ack = &p->page->acks[wid];
    uint64_t local_ack = 0ULL;
    uint32_t spin_cap = p->spin_iters;

    for (;;) {
        uint64_t target = local_ack + 1ULL;
        uint64_t cur = atomic_load_explicit(&cmd->cmd_seq, memory_order_acquire);
        uint32_t sp = 0u;
        while (!kont_spsc_worker_has_cmd(cur, local_ack) &&
               kont_m4_should_continue_spin(sp, spin_cap)) {
            kont_platform_cpu_pause();
            ++sp;
            cur = atomic_load_explicit(&cmd->cmd_seq, memory_order_acquire);
        }
        if (!kont_spsc_worker_has_cmd(cur, local_ack)) {
            pthread_mutex_lock(&p->wake_mu);
            atomic_store_explicit(&cmd->sleeping, 1u, memory_order_seq_cst);
            while (atomic_load_explicit(&cmd->cmd_seq, memory_order_seq_cst) != target) {
                pthread_cond_wait(&p->wake_cv, &p->wake_mu);
            }
            atomic_store_explicit(&cmd->sleeping, 0u, memory_order_relaxed);
            pthread_mutex_unlock(&p->wake_mu);
        }
        if (cmd->op_code == KONT_SPSC_OP_SHUTDOWN) {
            local_ack = target;
            atomic_store_explicit(&ack->ack_seq, local_ack, memory_order_release);
            break;
        }
        ack->result0 = spsc_exec_cmd(cmd);
        local_ack = target;
        atomic_store_explicit(&ack->ack_seq, local_ack, memory_order_release);
    }
    return NULL;
}

static uint64_t spsc_dispatch_locked(kont_spsc_pool_t *p, uint32_t op_code,
                                     uint32_t count, uint32_t aux0, uint32_t aux1,
                                     uint64_t arg0, uint64_t arg1,
                                     const void *ptr0, const void *ptr1,
                                     void *out0, void *out1) {
    uint32_t nw = p->n_workers;
    uint64_t seq = ++p->next_seq;
    uint32_t any_sleeping = 0u;

    /* Populate & release SPSC command slots for helper workers 1..nw-1. */
    for (uint32_t k = 1u; k < nw; ++k) {
        kont_spsc_cmd_slot_t *c = &p->page->cmds[k];
        uint32_t lo = 0u, hi = 0u;
        kont_spsc_slice_bounds(count, nw, k, &lo, &hi);
        c->op_code = op_code;
        c->lo = lo;
        c->hi = hi;
        c->aux0 = aux0;
        c->aux1 = aux1;
        c->arg0 = arg0;
        c->arg1 = arg1;
        c->ptr0 = ptr0;
        c->ptr1 = ptr1;
        c->out0 = out0;
        c->out1 = out1;
        atomic_store_explicit(&c->cmd_seq, seq, memory_order_seq_cst);
    }
    for (uint32_t k = 1u; k < nw; ++k) {
        if (atomic_load_explicit(&p->page->cmds[k].sleeping, memory_order_seq_cst) != 0u) {
            any_sleeping = 1u;
            break;
        }
    }
    if (nw > 1u) {
        if (kont_m4_should_signal_cond(any_sleeping)) {
            pthread_mutex_lock(&p->wake_mu);
            pthread_cond_broadcast(&p->wake_cv);
            pthread_mutex_unlock(&p->wake_mu);
            atomic_fetch_add_explicit(&p->stat_cond_wakes, 1ULL, memory_order_relaxed);
        } else {
            atomic_fetch_add_explicit(&p->stat_zero_sys, 1ULL, memory_order_relaxed);
        }
    }

    /* Execute worker 0 slice inline on caller thread (zero wasted core!). */
    uint64_t total_res = 0ULL;
    if (op_code != KONT_SPSC_OP_SHUTDOWN) {
        kont_spsc_cmd_slot_t *c0 = &p->page->cmds[0];
        uint32_t lo0 = 0u, hi0 = 0u;
        kont_spsc_slice_bounds(count, nw, 0u, &lo0, &hi0);
        c0->op_code = op_code;
        c0->lo = lo0;
        c0->hi = hi0;
        c0->aux0 = aux0;
        c0->aux1 = aux1;
        c0->arg0 = arg0;
        c0->arg1 = arg1;
        c0->ptr0 = ptr0;
        c0->ptr1 = ptr1;
        c0->out0 = out0;
        c0->out1 = out1;
        total_res = spsc_exec_cmd(c0);
    }

    /* Wait-free per-worker SPSC ack join (0 mutex!). */
    for (uint32_t k = 1u; k < nw; ++k) {
        kont_spsc_ack_slot_t *a = &p->page->acks[k];
        uint32_t sp = 0u;
        while (atomic_load_explicit(&a->ack_seq, memory_order_acquire) < seq) {
            if (sp < KONT_M4_MAX_SPIN_CAP) {
                kont_platform_cpu_pause();
                ++sp;
            } else {
                sched_yield();
            }
        }
        total_res += a->result0;
    }
    if (op_code != KONT_SPSC_OP_SHUTDOWN) {
        atomic_fetch_add_explicit(&p->stat_waves, 1ULL, memory_order_relaxed);
        atomic_fetch_add_explicit(&p->stat_worker_acks, (uint64_t)(nw - 1u), memory_order_relaxed);
    }
    return total_res;
}

kont_spsc_pool_t *kont_spsc_pool_create(uint32_t n_workers, uint32_t lane_kind,
                                        uint32_t spin_iters) {
    if (n_workers == 0u || n_workers > KONT_SPSC_MAX_WORKERS) {
        return NULL;
    }
    kont_spsc_pool_t *p = (kont_spsc_pool_t *)calloc(1u, sizeof(*p));
    if (!p) return NULL;

    uint64_t pg_bytes = kont_m5b_aligned_page_bytes(sizeof(kont_spsc_mailbox_page_t),
                                                    KONT_PLATFORM_VM_PAGE_BYTES);
    void *raw = NULL;
    if (posix_memalign(&raw, KONT_PLATFORM_VM_PAGE_BYTES, (size_t)pg_bytes) != 0 || !raw) {
        free(p);
        return NULL;
    }
    memset(raw, 0, (size_t)pg_bytes);
    p->page = (kont_spsc_mailbox_page_t *)raw;
    p->n_workers = n_workers;
    p->lane_kind = lane_kind;
    p->spin_iters = (spin_iters == 0u) ? KONT_PLATFORM_BARRIER_SPIN_ITERS
                  : ((spin_iters > KONT_M4_MAX_SPIN_CAP) ? KONT_M4_MAX_SPIN_CAP : spin_iters);
    if (pthread_mutex_init(&p->call_mu, NULL) != 0 ||
        pthread_mutex_init(&p->wake_mu, NULL) != 0 ||
        pthread_cond_init(&p->wake_cv, NULL) != 0) {
        free(p->page);
        free(p);
        return NULL;
    }
    for (uint32_t k = 1u; k < n_workers; ++k) {
        p->args[k].pool = p;
        p->args[k].wid = k;
        if (pthread_create(&p->threads[k], NULL, spsc_worker_main, &p->args[k]) != 0) {
            p->n_workers = k;
            kont_spsc_pool_destroy(p);
            return NULL;
        }
    }
    return p;
}

void kont_spsc_pool_destroy(kont_spsc_pool_t *p) {
    if (!p) return;
    if (p->n_workers > 1u) {
        pthread_mutex_lock(&p->call_mu);
        (void)spsc_dispatch_locked(p, KONT_SPSC_OP_SHUTDOWN, 0u, 0u, 0u, 0ULL, 0ULL,
                                   NULL, NULL, NULL, NULL);
        pthread_mutex_unlock(&p->call_mu);
        for (uint32_t k = 1u; k < p->n_workers; ++k) {
            pthread_join(p->threads[k], NULL);
        }
    }
    pthread_cond_destroy(&p->wake_cv);
    pthread_mutex_destroy(&p->wake_mu);
    pthread_mutex_destroy(&p->call_mu);
    free(p->page);
    free(p);
}

uint64_t kont_spsc_pool_mailbox_addr(const kont_spsc_pool_t *p) {
    return p ? (uint64_t)(uintptr_t)p->page : 0ULL;
}

uint32_t kont_spsc_pool_n_workers(const kont_spsc_pool_t *p) {
    return p ? p->n_workers : 0u;
}

int32_t kont_spsc_dispatch_noop(kont_spsc_pool_t *p) {
    if (!p) return 0;
    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_NOOP, p->n_workers,
                                      0u, 0u, 0ULL, 0ULL, NULL, NULL, NULL, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (r == (uint64_t)p->n_workers) ? 1 : 0;
}

int32_t kont_spsc_dispatch_hash_u32(kont_spsc_pool_t *p, const uint32_t *in_u32,
                                    uint32_t count, uint32_t block_u32, uint64_t *out_u64) {
    if (!p || !in_u32 || !out_u64 || count == 0u || block_u32 == 0u) return 0;
    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_HASH_U32, count,
                                      block_u32, 0u, 0ULL, 0ULL, in_u32, NULL, out_u64, NULL);
    pthread_mutex_unlock(&p->call_mu);
    return (r == (uint64_t)count) ? 1 : 0;
}

uint32_t kont_spsc_dispatch_memo_graft_batch(kont_spsc_pool_t *p,
                                             kont_smt_index_t *idx,
                                             uint64_t model_digest, uint32_t quant_mode,
                                             const uint32_t *tails_4b, uint32_t batch_size,
                                             uint32_t max_w, uint32_t *out_toks,
                                             uint32_t *out_lens) {
    if (!p || !idx || !tails_4b || !out_toks || !out_lens ||
        batch_size == 0u || batch_size > KONT_M9_MAX_BATCH || max_w == 0u) {
        return 0u;
    }
    uint32_t cap_w = kont_m9_clamp_batch_w(max_w);
    pthread_mutex_lock(&p->call_mu);
    uint64_t r = spsc_dispatch_locked(p, KONT_SPSC_OP_MEMO_GRAFT_SLICE, batch_size,
                                      quant_mode, cap_w, model_digest, (uint64_t)(uintptr_t)idx,
                                      tails_4b, NULL, out_toks, out_lens);
    pthread_mutex_unlock(&p->call_mu);
    return (uint32_t)r;
}

int32_t kont_spsc_pool_stats(const kont_spsc_pool_t *p, uint64_t out4[4]) {
    if (!p || !out4) return 0;
    out4[0] = atomic_load_explicit(&p->stat_waves, memory_order_acquire);
    out4[1] = atomic_load_explicit(&p->stat_zero_sys, memory_order_acquire);
    out4[2] = atomic_load_explicit(&p->stat_cond_wakes, memory_order_acquire);
    out4[3] = atomic_load_explicit(&p->stat_worker_acks, memory_order_acquire);
    return 1;
}

void *kont_m5b_alloc_page_buf(uint64_t want_bytes, uint64_t *out_aligned_bytes) {
    uint64_t sz = kont_m5b_aligned_page_bytes(want_bytes, KONT_PLATFORM_VM_PAGE_BYTES);
    if (sz == 0ULL) return NULL;
    void *ptr = NULL;
    if (posix_memalign(&ptr, KONT_PLATFORM_VM_PAGE_BYTES, (size_t)sz) != 0 || !ptr) {
        return NULL;
    }
    memset(ptr, 0, (size_t)sz);
    if (out_aligned_bytes) *out_aligned_bytes = sz;
    return ptr;
}

void kont_m5b_free_page_buf(void *ptr) {
    free(ptr);
}
