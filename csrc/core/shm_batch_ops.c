/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H10a & Lever H5b-par: Single-FFI-crossing serial & persistent
 * multi-core parallel batch SHM slab operations + zero-GC raw address bridge
 * (`csrc/core/shm_batch_ops.c`).
 *
 * Zero stuck `WRITING` slots on partial acquire rollback
 * (`ActorOffheapBioAndShmBatchSafety.lean` Thm 3); exact contiguous zero-gap /
 * zero-overlap slice partitioning (`ActorOffheapSessionAndParallelAuditSafety.lean`
 * Thms 6-9, CBMC 7/7 mutants caught).
 */

#include "kont_merkle_kv.h"
#include "kont_silicon_concurrency.h"
#include "kont_single_host_barrier.h"

#include <pthread.h>
#include <stdatomic.h>
#include <string.h>

static void rollback_batch(kont_shm_ring_t *ring, const uint64_t *out_4n, uint32_t m) {
    for (uint32_t j = 0u; j < m; ++j) {
        uint64_t ep = out_4n[4u * j];
        uint32_t sl = (uint32_t)(out_4n[4u * j + 1u] >> 32);
        kont_shm_ring_abort_write(ring, sl, ep);
    }
}

int32_t kont_shm_ring_acquire_seal_raw_batch(kont_shm_ring_t *ring, uint32_t count,
                                             uint32_t byte_len, uint32_t stream_id,
                                             uint32_t base_block_idx, int32_t compute_digest,
                                             uint64_t *out_4n) {
    if (!ring || !out_4n || count == 0u || count > KONT_SHM_MAX_BATCH ||
        byte_len > kont_shm_ring_slot_bytes(ring)) {
        return 0;
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint32_t sl = 0u;
        uint64_t ep = 0ULL;
        if (!kont_shm_ring_acquire_write(ring, &sl, &ep)) {
            rollback_batch(ring, out_4n, i);
            return 0;
        }
        out_4n[4u * i] = ep;
        out_4n[4u * i + 1u] = (((uint64_t)sl) << 32) | (uint64_t)byte_len;
        out_4n[4u * i + 2u] = 0ULL;
        out_4n[4u * i + 3u] = (uint64_t)(base_block_idx + i);
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = out_4n[4u * i];
        uint32_t sl = (uint32_t)(out_4n[4u * i + 1u] >> 32);
        uint32_t bidx = (uint32_t)out_4n[4u * i + 3u];
        uint64_t dig = 0ULL;
        if (!kont_shm_ring_seal_raw(ring, sl, ep, byte_len, stream_id, bidx,
                                    compute_digest, &dig)) {
            for (uint32_t j = i; j < count; ++j) {
                kont_shm_ring_abort_write(ring, (uint32_t)(out_4n[4u * j + 1u] >> 32), out_4n[4u * j]);
            }
            return 0;
        }
        out_4n[4u * i + 2u] = dig;
    }
    return 1;
}

int32_t kont_shm_ring_fill_seal_batch(kont_shm_ring_t *ring, uint32_t count,
                                      uint32_t seed_base, uint32_t byte_len,
                                      uint32_t stream_id, uint32_t base_block_idx,
                                      int32_t compute_digest, uint64_t *out_4n) {
    if (!ring || !out_4n || count == 0u || count > KONT_SHM_MAX_BATCH ||
        byte_len > kont_shm_ring_slot_bytes(ring)) {
        return 0;
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint32_t sl = 0u;
        uint64_t ep = 0ULL;
        if (!kont_shm_ring_acquire_write(ring, &sl, &ep)) {
            rollback_batch(ring, out_4n, i);
            return 0;
        }
        out_4n[4u * i] = ep;
        out_4n[4u * i + 1u] = (((uint64_t)sl) << 32) | (uint64_t)byte_len;
        out_4n[4u * i + 3u] = (uint64_t)(base_block_idx + i);
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = out_4n[4u * i];
        uint32_t sl = (uint32_t)(out_4n[4u * i + 1u] >> 32);
        uint32_t bidx = (uint32_t)out_4n[4u * i + 3u];
        uint64_t dig = 0ULL;
        if (!kont_shm_ring_fill_pattern_and_seal(ring, sl, ep, (seed_base + i) & 0xFFu,
                                                 byte_len, stream_id, bidx,
                                                 compute_digest, &dig)) {
            for (uint32_t j = i; j < count; ++j) {
                kont_shm_ring_abort_write(ring, (uint32_t)(out_4n[4u * j + 1u] >> 32), out_4n[4u * j]);
            }
            return 0;
        }
        out_4n[4u * i + 2u] = dig;
    }
    return 1;
}

uint32_t kont_shm_ring_pin_verify_unpin_batch(kont_shm_ring_t *ring, uint32_t count,
                                              const uint64_t *in_4n, int32_t require_0ulp,
                                              int32_t unpin_mode) {
    if (!ring || !in_4n || count == 0u || count > KONT_SHM_MAX_BATCH) {
        return 0u;
    }
    uint32_t ok_n = 0u;
    for (uint32_t i = 0u; i < count; ++i) {
        uint64_t ep = in_4n[4u * i];
        uint32_t sl = (uint32_t)(in_4n[4u * i + 1u] >> 32);
        uint64_t dig = in_4n[4u * i + 2u];
        if (kont_shm_ring_try_pin(ring, sl, ep)) {
            int32_t good = require_0ulp
                               ? kont_shm_ring_verify_digest64(ring, sl, ep, dig, 1)
                               : 1;
            if (good) {
                ++ok_n;
            }
            kont_shm_ring_unpin(ring, sl, good ? unpin_mode : KONT_SHM_UNPIN_RECYCLE);
        }
    }
    return ok_n;
}

/* --- Lever H5b-par: Persistent Multi-Core Batch Worker Pool (zero spawn tax) --- */

#define KONT_PAR_POOL_THREADS (KONT_OH_PAR_MAX_WORKERS - 1u)

typedef enum {
    PAR_OP_FILL_SEAL = 1,
    PAR_OP_CONSUME   = 2
} par_op_kind_t;

typedef struct {
    pthread_mutex_t call_mu;
    pthread_mutex_t wake_mu;
    pthread_cond_t  wake_cv;
    pthread_cond_t  done_cv;
    pthread_t       threads[KONT_PAR_POOL_THREADS];
    uint32_t        spawned;
    uint64_t        gen;
    uint32_t        active_workers;
    uint32_t        pending_helpers;
    par_op_kind_t   op;
    kont_shm_ring_t *ring;
    uint32_t        count;
    uint32_t        seed_base;
    uint32_t        byte_len;
    uint32_t        stream_id;
    int32_t         flag_digest;
    int32_t         unpin_mode;
    uint64_t       *out_4n;
    const uint64_t *in_4n;
    uint32_t        res_ok[KONT_OH_PAR_MAX_WORKERS];
    int32_t         res_fail[KONT_OH_PAR_MAX_WORKERS];
    /* M4: Dekker zero-syscall adaptive spin-then-sleep barrier & dual L2 cursors. */
    KONT_ALIGN_CACHELINE _Atomic uint64_t a_gen;
    _Atomic uint32_t sleepers;
    _Atomic uint32_t pending;
    _Atomic uint32_t caller_sleeping;
    uint32_t        chunk;
    KONT_ALIGN_CACHELINE _Atomic uint32_t c0_next;
    uint32_t        c0_hi;
    KONT_ALIGN_CACHELINE _Atomic uint32_t c1_next;
    uint32_t        c1_hi;
    KONT_ALIGN_CACHELINE _Atomic uint64_t stat_dispatches;
    _Atomic uint64_t stat_claims;
    _Atomic uint64_t stat_helper_steals;
    _Atomic uint64_t stat_clamped_serial;
    _Atomic uint64_t stat_zero_syscall_wakes;
    _Atomic uint64_t stat_cond_wakes;
    _Atomic uint64_t stat_remote_steals;
} par_batch_pool_t;

static par_batch_pool_t g_par = {
    .call_mu = PTHREAD_MUTEX_INITIALIZER,
    .wake_mu = PTHREAD_MUTEX_INITIALIZER,
    .wake_cv = PTHREAD_COND_INITIALIZER,
    .done_cv = PTHREAD_COND_INITIALIZER,
    .spawned = 0u,
    .gen = 0ULL
};

/* Claim one chunk preferring the worker's OWN P-core L2 cluster first (`M4`). */
static int32_t par_claim_chunk(uint32_t my_cluster, uint32_t ch,
                               uint32_t *out_lo, uint32_t *out_hi, int32_t *out_remote) {
    for (;;) {
        uint32_t n0 = atomic_load_explicit(&g_par.c0_next, memory_order_relaxed);
        uint32_t n1 = atomic_load_explicit(&g_par.c1_next, memory_order_relaxed);
        uint32_t r0 = (n0 < g_par.c0_hi) ? (g_par.c0_hi - n0) : 0u;
        uint32_t r1 = (n1 < g_par.c1_hi) ? (g_par.c1_hi - n1) : 0u;
        int32_t pick = kont_m4_pick_cluster_cursor(my_cluster, r0, r1);
        if (pick < 0) return 0;
        _Atomic uint32_t *cur = (pick == 0) ? &g_par.c0_next : &g_par.c1_next;
        uint32_t lim = (pick == 0) ? g_par.c0_hi : g_par.c1_hi;
        uint32_t lo = atomic_fetch_add_explicit(cur, ch, memory_order_relaxed);
        if (lo < lim) {
            *out_lo = lo;
            *out_hi = (lim - lo < ch) ? lim : (lo + ch);
            *out_remote = ((uint32_t)pick != (my_cluster & 1u)) ? 1 : 0;
            return 1;
        }
    }
}

static void par_exec_slice(uint32_t wid) {
    const uint32_t ch = g_par.chunk;
    const uint32_t my_c = kont_platform_l2_cluster_id(wid, KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2) & 1u;
    uint64_t local_claims = 0ULL;
    uint64_t local_slots = 0ULL;
    uint64_t remote_slots = 0ULL;
    if (g_par.op == PAR_OP_FILL_SEAL) {
        int32_t fail = 0;
        uint32_t lo = 0u, hi = 0u;
        int32_t is_rem = 0;
        while (par_claim_chunk(my_c, ch, &lo, &hi, &is_rem)) {
            ++local_claims;
            local_slots += (uint64_t)(hi - lo);
            if (is_rem) remote_slots += (uint64_t)(hi - lo);
            for (uint32_t i = lo; i < hi; ++i) {
                uint64_t ep = g_par.out_4n[4u * i];
                uint32_t sl = (uint32_t)(g_par.out_4n[4u * i + 1u] >> 32);
                uint32_t bidx = (uint32_t)g_par.out_4n[4u * i + 3u];
                uint64_t dig = 0ULL;
                if (!kont_shm_ring_fill_pattern_and_seal(
                        g_par.ring, sl, ep, (g_par.seed_base + i) & 0xFFu,
                        g_par.byte_len, g_par.stream_id, bidx, g_par.flag_digest, &dig)) {
                    kont_shm_ring_abort_write(g_par.ring, sl, ep);
                    fail = 1;
                } else {
                    g_par.out_4n[4u * i + 2u] = dig;
                }
            }
        }
        g_par.res_fail[wid] = fail;
    } else {
        uint32_t ok_n = 0u;
        uint32_t lo = 0u, hi = 0u;
        int32_t is_rem = 0;
        while (par_claim_chunk(my_c, ch, &lo, &hi, &is_rem)) {
            ++local_claims;
            local_slots += (uint64_t)(hi - lo);
            if (is_rem) remote_slots += (uint64_t)(hi - lo);
            for (uint32_t i = lo; i < hi; ++i) {
                uint64_t ep = g_par.in_4n[4u * i];
                uint32_t sl = (uint32_t)(g_par.in_4n[4u * i + 1u] >> 32);
                uint64_t dig = g_par.in_4n[4u * i + 2u];
                if (kont_shm_ring_try_pin(g_par.ring, sl, ep)) {
                    int32_t good = g_par.flag_digest
                                       ? kont_shm_ring_verify_digest64(g_par.ring, sl, ep, dig, 1)
                                       : 1;
                    if (good) {
                        ++ok_n;
                    }
                    kont_shm_ring_unpin(g_par.ring, sl,
                                        good ? g_par.unpin_mode : KONT_SHM_UNPIN_RECYCLE);
                }
            }
        }
        g_par.res_ok[wid] = ok_n;
    }
    if (local_claims > 0ULL) {
        atomic_fetch_add_explicit(&g_par.stat_claims, local_claims, memory_order_relaxed);
        if (wid > 0u) {
            atomic_fetch_add_explicit(&g_par.stat_helper_steals, local_slots, memory_order_relaxed);
        }
        if (remote_slots > 0ULL) {
            atomic_fetch_add_explicit(&g_par.stat_remote_steals, remote_slots, memory_order_relaxed);
        }
    }
}

static void *par_worker_main(void *arg) {
    uint32_t wid = (uint32_t)(uintptr_t)arg;
    /* Keep sync memory/CRC32C workers on P-cores (QOS_CLASS_USER_INTERACTIVE on macOS). */
    (void)kont_silicon_apply_lane_qos(KONT_LANE_HOT_P_CORE);
    uint64_t seen_gen = 0ULL;
    for (;;) {
        uint64_t cur_g = atomic_load_explicit(&g_par.a_gen, memory_order_acquire);
        uint32_t sp = 0u;
        while (cur_g == seen_gen &&
               kont_m4_should_continue_spin(sp, KONT_PLATFORM_BARRIER_SPIN_ITERS)) {
            kont_platform_cpu_pause();
            ++sp;
            cur_g = atomic_load_explicit(&g_par.a_gen, memory_order_acquire);
        }
        if (cur_g == seen_gen) {
            pthread_mutex_lock(&g_par.wake_mu);
            atomic_fetch_add_explicit(&g_par.sleepers, 1u, memory_order_seq_cst);
            while ((cur_g = atomic_load_explicit(&g_par.a_gen, memory_order_seq_cst)) == seen_gen) {
                pthread_cond_wait(&g_par.wake_cv, &g_par.wake_mu);
            }
            atomic_fetch_sub_explicit(&g_par.sleepers, 1u, memory_order_relaxed);
            pthread_mutex_unlock(&g_par.wake_mu);
        }
        seen_gen = cur_g;
        if (wid < g_par.active_workers) {
            par_exec_slice(wid);
            /* seq_cst Dekker completion signal: zero mutex when caller is spinning! */
            if (atomic_fetch_sub_explicit(&g_par.pending, 1u, memory_order_seq_cst) == 1u) {
                if (atomic_load_explicit(&g_par.caller_sleeping, memory_order_seq_cst) != 0u) {
                    pthread_mutex_lock(&g_par.wake_mu);
                    pthread_cond_signal(&g_par.done_cv);
                    pthread_mutex_unlock(&g_par.wake_mu);
                }
            }
        }
    }
    return NULL;
}

static uint32_t par_ensure_workers_locked(uint32_t want_workers) {
    if (want_workers > KONT_OH_PAR_MAX_WORKERS) {
        want_workers = KONT_OH_PAR_MAX_WORKERS;
    }
    uint32_t need_helpers = (want_workers > 1u) ? (want_workers - 1u) : 0u;
    while (g_par.spawned < need_helpers) {
        uint32_t wid = g_par.spawned + 1u;
        pthread_attr_t attr;
        pthread_attr_init(&attr);
        pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
        if (pthread_create(&g_par.threads[g_par.spawned], &attr,
                           par_worker_main, (void *)(uintptr_t)wid) != 0) {
            pthread_attr_destroy(&attr);
            break;
        }
        pthread_attr_destroy(&attr);
        ++g_par.spawned;
    }
    uint32_t avail = g_par.spawned + 1u;
    return (want_workers < avail) ? want_workers : avail;
}

static void par_dispatch_locked(uint32_t workers) {
    /* Partition across dual 4-P-core L2 clusters (intra-cluster-first stealing). */
    g_par.chunk = (g_par.count >= 64u) ? 2u : 1u;
    kont_m4_dual_cluster_t dc = kont_m4_partition_dual_cluster(
        g_par.count, workers, KONT_PLATFORM_DEFAULT_P_CPUS_PER_L2);
    g_par.c0_hi = dc.c0_hi;
    g_par.c1_hi = dc.c1_hi;
    atomic_store_explicit(&g_par.c0_next, dc.c0_lo, memory_order_relaxed);
    atomic_store_explicit(&g_par.c1_next, dc.c1_lo, memory_order_relaxed);
    g_par.active_workers = workers;
    atomic_store_explicit(&g_par.pending, workers - 1u, memory_order_relaxed);
    atomic_store_explicit(&g_par.caller_sleeping, 0u, memory_order_relaxed);
    atomic_fetch_add_explicit(&g_par.stat_dispatches, 1ULL, memory_order_relaxed);

    /* seq_cst Dekker wakeup: zero syscall when helpers are already spinning! */
    uint64_t next_g = ++g_par.gen;
    atomic_store_explicit(&g_par.a_gen, next_g, memory_order_seq_cst);
    uint32_t slp = atomic_load_explicit(&g_par.sleepers, memory_order_seq_cst);
    if (kont_m4_should_signal_cond(slp)) {
        pthread_mutex_lock(&g_par.wake_mu);
        pthread_cond_broadcast(&g_par.wake_cv);
        pthread_mutex_unlock(&g_par.wake_mu);
        atomic_fetch_add_explicit(&g_par.stat_cond_wakes, 1ULL, memory_order_relaxed);
    } else {
        atomic_fetch_add_explicit(&g_par.stat_zero_syscall_wakes, 1ULL, memory_order_relaxed);
    }

    par_exec_slice(0u);

    uint32_t sp = 0u;
    while (atomic_load_explicit(&g_par.pending, memory_order_acquire) > 0u &&
           kont_m4_should_continue_spin(sp, KONT_PLATFORM_BARRIER_SPIN_ITERS)) {
        kont_platform_cpu_pause();
        ++sp;
    }
    if (atomic_load_explicit(&g_par.pending, memory_order_acquire) > 0u) {
        pthread_mutex_lock(&g_par.wake_mu);
        atomic_store_explicit(&g_par.caller_sleeping, 1u, memory_order_seq_cst);
        while (atomic_load_explicit(&g_par.pending, memory_order_seq_cst) > 0u) {
            pthread_cond_wait(&g_par.done_cv, &g_par.wake_mu);
        }
        atomic_store_explicit(&g_par.caller_sleeping, 0u, memory_order_relaxed);
        pthread_mutex_unlock(&g_par.wake_mu);
    }
}

int32_t kont_shm_ring_fill_seal_batch_par(kont_shm_ring_t *ring, uint32_t count,
                                          uint32_t seed_base, uint32_t byte_len,
                                          uint32_t stream_id, uint32_t base_block_idx,
                                          int32_t compute_digest, uint32_t n_workers,
                                          uint64_t *out_4n) {
    if (!kont_oh_par_should_fanout(count, byte_len, n_workers)) {
        return kont_shm_ring_fill_seal_batch(ring, count, seed_base, byte_len,
                                             stream_id, base_block_idx, compute_digest, out_4n);
    }
    if (!ring || !out_4n || count == 0u || count > KONT_SHM_MAX_BATCH ||
        byte_len > kont_shm_ring_slot_bytes(ring)) {
        return 0;
    }
    for (uint32_t i = 0u; i < count; ++i) {
        uint32_t sl = 0u;
        uint64_t ep = 0ULL;
        if (!kont_shm_ring_acquire_write(ring, &sl, &ep)) {
            rollback_batch(ring, out_4n, i);
            return 0;
        }
        out_4n[4u * i] = ep;
        out_4n[4u * i + 1u] = (((uint64_t)sl) << 32) | (uint64_t)byte_len;
        out_4n[4u * i + 2u] = 0ULL;
        out_4n[4u * i + 3u] = (uint64_t)(base_block_idx + i);
    }
    uint32_t w = (n_workers > count) ? count : n_workers;
    pthread_mutex_lock(&g_par.call_mu);
    w = par_ensure_workers_locked(w);
    g_par.op = PAR_OP_FILL_SEAL;
    g_par.ring = ring;
    g_par.count = count;
    g_par.seed_base = seed_base;
    g_par.byte_len = byte_len;
    g_par.stream_id = stream_id;
    g_par.flag_digest = compute_digest;
    g_par.out_4n = out_4n;
    par_dispatch_locked(w);
    int32_t any_fail = 0;
    for (uint32_t i = 0u; i < w; ++i) {
        if (g_par.res_fail[i]) any_fail = 1;
    }
    pthread_mutex_unlock(&g_par.call_mu);
    return any_fail ? 0 : 1;
}

uint32_t kont_shm_ring_pin_verify_unpin_batch_par(kont_shm_ring_t *ring, uint32_t count,
                                                  const uint64_t *in_4n, int32_t require_0ulp,
                                                  int32_t unpin_mode, uint32_t n_workers) {
    if (!ring || !in_4n || count == 0u || count > KONT_SHM_MAX_BATCH) {
        return 0u;
    }
    uint32_t sample_len = (uint32_t)(in_4n[1] & 0xFFFFFFFFULL);
    if (!require_0ulp || !kont_oh_par_should_fanout(count, sample_len, n_workers)) {
        return kont_shm_ring_pin_verify_unpin_batch(ring, count, in_4n, require_0ulp, unpin_mode);
    }
    uint32_t w = (n_workers > count) ? count : n_workers;
    pthread_mutex_lock(&g_par.call_mu);
    w = par_ensure_workers_locked(w);
    g_par.op = PAR_OP_CONSUME;
    g_par.ring = ring;
    g_par.count = count;
    g_par.flag_digest = require_0ulp;
    g_par.unpin_mode = unpin_mode;
    g_par.in_4n = in_4n;
    par_dispatch_locked(w);
    uint32_t total = 0u;
    for (uint32_t i = 0u; i < w; ++i) {
        total += g_par.res_ok[i];
    }
    pthread_mutex_unlock(&g_par.call_mu);
    return total;
}

int32_t kont_shm_ring_fill_seal_batch_adaptive(kont_shm_ring_t *ring, uint32_t count,
                                               uint32_t seed_base, uint32_t byte_len,
                                               uint32_t stream_id, uint32_t base_block_idx,
                                               int32_t compute_digest, uint32_t pressure_pct,
                                               uint32_t max_workers, uint64_t *out_4n) {
    uint32_t w = kont_oh_par_choose_workers(count, byte_len, pressure_pct, max_workers);
    if (w == 1u && pressure_pct >= KONT_OH_PRESSURE_HIGH_PCT &&
        kont_oh_par_should_fanout(count, byte_len, max_workers)) {
        atomic_fetch_add_explicit(&g_par.stat_clamped_serial, 1ULL, memory_order_relaxed);
    }
    return kont_shm_ring_fill_seal_batch_par(ring, count, seed_base, byte_len,
                                             stream_id, base_block_idx, compute_digest, w, out_4n);
}

uint32_t kont_shm_ring_consume_batch_adaptive(kont_shm_ring_t *ring, uint32_t count,
                                              const uint64_t *in_4n, int32_t require_0ulp,
                                              int32_t unpin_mode, uint32_t pressure_pct,
                                              uint32_t max_workers) {
    if (!ring || !in_4n || count == 0u || count > KONT_SHM_MAX_BATCH) {
        return 0u;
    }
    uint32_t sample_len = (uint32_t)(in_4n[1] & 0xFFFFFFFFULL);
    uint32_t w = kont_oh_par_choose_workers(count, sample_len, pressure_pct, max_workers);
    if (w == 1u && require_0ulp && pressure_pct >= KONT_OH_PRESSURE_HIGH_PCT &&
        kont_oh_par_should_fanout(count, sample_len, max_workers)) {
        atomic_fetch_add_explicit(&g_par.stat_clamped_serial, 1ULL, memory_order_relaxed);
    }
    return kont_shm_ring_pin_verify_unpin_batch_par(ring, count, in_4n, require_0ulp, unpin_mode, w);
}

int32_t kont_shm_par_pool_stats(uint64_t out4[4]) {
    if (!out4) {
        return 0;
    }
    out4[0] = atomic_load_explicit(&g_par.stat_dispatches, memory_order_acquire);
    out4[1] = atomic_load_explicit(&g_par.stat_claims, memory_order_acquire);
    out4[2] = atomic_load_explicit(&g_par.stat_helper_steals, memory_order_acquire);
    out4[3] = atomic_load_explicit(&g_par.stat_clamped_serial, memory_order_acquire);
    return 1;
}

int32_t kont_shm_par_barrier_stats(uint64_t out4[4]) {
    if (!out4) {
        return 0;
    }
    out4[0] = atomic_load_explicit(&g_par.stat_zero_syscall_wakes, memory_order_acquire);
    out4[1] = atomic_load_explicit(&g_par.stat_cond_wakes, memory_order_acquire);
    out4[2] = atomic_load_explicit(&g_par.stat_remote_steals, memory_order_acquire);
    out4[3] = atomic_load_explicit(&g_par.stat_dispatches, memory_order_acquire);
    return 1;
}

/* --- Direct Off-Heap Raw Address Copy Helpers (0 B Gambit GC heap!) --- */

int32_t kont_shm_ring_copy_from_addr_seal(kont_shm_ring_t *ring, uint32_t slot_idx,
                                          uint64_t epoch, uint64_t src_addr,
                                          uint32_t len, uint32_t stream_id,
                                          uint32_t block_idx, int32_t compute_digest,
                                          uint64_t *out_digest64) {
    if (!ring || (len > 0u && src_addr == 0ULL)) {
        return 0;
    }
    const uint8_t *sp = (len > 0u) ? (const uint8_t *)(uintptr_t)src_addr : NULL;
    return kont_shm_ring_write_and_seal(ring, slot_idx, epoch, sp, len,
                                        stream_id, block_idx, compute_digest, out_digest64);
}

int32_t kont_shm_ring_copy_to_addr(kont_shm_ring_t *ring, uint32_t slot_idx,
                                   uint64_t epoch, uint64_t dst_addr, uint32_t max_len) {
    if (!ring || (max_len > 0u && dst_addr == 0ULL)) {
        return -1;
    }
    uint8_t *dp = (max_len > 0u) ? (uint8_t *)(uintptr_t)dst_addr : NULL;
    uint32_t got = 0u;
    if (!kont_shm_ring_read_copy(ring, slot_idx, epoch, dp, max_len, &got)) {
        return -1;
    }
    return (int32_t)got;
}
