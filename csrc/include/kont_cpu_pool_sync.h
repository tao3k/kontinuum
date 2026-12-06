/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lock-Free Atomic Generation Dispatch & Bounded Adaptive Spin-Then-Park
 * Synchronization Primitives for the Shared Persistent CPU Thread Pool
 * (`csrc/include/kont_cpu_pool_sync.h`, ADR-0086).
 *
 *   - Eliminates macOS `pthread_cond_wait` wakeup overhead (~1.3 ms) between
 *     consecutive inference layers while guaranteeing zero idle CPU burn once
 *     bursts finish (bounded spin -> Dekker `seq_cst` condvar park).
 *   - Zero lost wakeups under ARM64 / PSO weak memory ordering (proved in
 *     Lean 4 `SingleHostLockFreePoolNeonGqaKvAndRopeSafety.lean` & CBMC).
 */

#ifndef KONT_CPU_POOL_SYNC_H
#define KONT_CPU_POOL_SYNC_H

#include "kont_hotpath_kernels.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>

#define KONT_CPU_POOL_SPIN_ITERS 512u

static inline void kont_cpu_spin_pause(void) {
#if defined(__aarch64__) || defined(_M_ARM64)
    __asm__ volatile("isb" ::: "memory");
#elif defined(__x86_64__) || defined(__i386__)
    __builtin_ia32_pause();
#else
    atomic_signal_fence(memory_order_seq_cst);
#endif
}

typedef struct {
    pthread_mutex_t               mu;
    pthread_cond_t                cv_work;
    pthread_cond_t                cv_done;
    _Alignas(64) atomic_uint_fast64_t generation;
    _Alignas(64) atomic_uint_fast32_t pending_workers;
    _Alignas(64) atomic_uint_fast32_t sleeping_workers;
    _Alignas(64) atomic_uint_fast32_t main_sleeping;
} kont_cpu_pool_sync_t;

static inline void kont_cpu_pool_sync_init(kont_cpu_pool_sync_t *s) {
    pthread_mutex_init(&s->mu, NULL);
    pthread_cond_init(&s->cv_work, NULL);
    pthread_cond_init(&s->cv_done, NULL);
    atomic_init(&s->generation, 0ULL);
    atomic_init(&s->pending_workers, 0u);
    atomic_init(&s->sleeping_workers, 0u);
    atomic_init(&s->main_sleeping, 0u);
}

static inline uint64_t kont_cpu_pool_sync_wait_gen(kont_cpu_pool_sync_t *s, uint64_t seen_gen) {
    for (uint32_t iter = 0u; !kont_pool_spin_should_park(iter, KONT_CPU_POOL_SPIN_ITERS); ++iter) {
        uint64_t g = (uint64_t)atomic_load_explicit(&s->generation, memory_order_acquire);
        if (g != seen_gen) return g;
        kont_cpu_spin_pause();
    }
    atomic_fetch_add_explicit(&s->sleeping_workers, 1u, memory_order_seq_cst);
    uint64_t g = (uint64_t)atomic_load_explicit(&s->generation, memory_order_seq_cst);
    if (g == seen_gen) {
        pthread_mutex_lock(&s->mu);
        while ((g = (uint64_t)atomic_load_explicit(&s->generation, memory_order_acquire)) == seen_gen) {
            pthread_cond_wait(&s->cv_work, &s->mu);
        }
        pthread_mutex_unlock(&s->mu);
    }
    atomic_fetch_sub_explicit(&s->sleeping_workers, 1u, memory_order_relaxed);
    return g;
}

static inline void kont_cpu_pool_sync_publish(kont_cpu_pool_sync_t *s, uint32_t num_threads) {
    uint32_t pending = kont_pool_pending_count(num_threads);
    atomic_store_explicit(&s->pending_workers, pending, memory_order_relaxed);
    uint64_t next_gen = (uint64_t)atomic_load_explicit(&s->generation, memory_order_relaxed) + 1ULL;
    atomic_store_explicit(&s->generation, next_gen, memory_order_seq_cst);
    if (kont_pool_needs_wakeup((uint32_t)atomic_load_explicit(&s->sleeping_workers, memory_order_seq_cst))) {
        pthread_mutex_lock(&s->mu);
        pthread_cond_broadcast(&s->cv_work);
        pthread_mutex_unlock(&s->mu);
    }
}

static inline void kont_cpu_pool_sync_worker_done(kont_cpu_pool_sync_t *s) {
    uint32_t prev = (uint32_t)atomic_fetch_sub_explicit(&s->pending_workers, 1u, memory_order_seq_cst);
    if (prev == 1u && atomic_load_explicit(&s->main_sleeping, memory_order_seq_cst) > 0u) {
        pthread_mutex_lock(&s->mu);
        pthread_cond_signal(&s->cv_done);
        pthread_mutex_unlock(&s->mu);
    }
}

static inline void kont_cpu_pool_sync_wait_done(kont_cpu_pool_sync_t *s) {
    for (uint32_t iter = 0u; !kont_pool_spin_should_park(iter, KONT_CPU_POOL_SPIN_ITERS); ++iter) {
        if (atomic_load_explicit(&s->pending_workers, memory_order_acquire) == 0u) return;
        kont_cpu_spin_pause();
    }
    atomic_store_explicit(&s->main_sleeping, 1u, memory_order_seq_cst);
    if (atomic_load_explicit(&s->pending_workers, memory_order_seq_cst) > 0u) {
        pthread_mutex_lock(&s->mu);
        while (atomic_load_explicit(&s->pending_workers, memory_order_acquire) > 0u) {
            pthread_cond_wait(&s->cv_done, &s->mu);
        }
        pthread_mutex_unlock(&s->mu);
    }
    atomic_store_explicit(&s->main_sleeping, 0u, memory_order_relaxed);
}

#endif /* KONT_CPU_POOL_SYNC_H */
