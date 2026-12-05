/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Pure C11 Single-Host Zero-Syscall Adaptive Spin-Barrier, L2-Cluster-First
 * Dual-Range Work Stealing, `16 KiB` Unified Memory `bytesNoCopy` Contract,
 * & Triple-Overlap Wave Algebra (`csrc/include/kont_single_host_barrier.h`).
 *
 * Levers M4, M5a, M8, M9a. Builds directly atop `csrc/include/platform/platform.h`.
 * Grounded in `SingleHostBarrierAndBatchGraftSafety.lean` (10/10 -> 100/100)
 * and CBMC `single-host-barrier-and-batch-graft-c11/harness.c` (8/8 mutants).
 */

#ifndef KONT_SINGLE_HOST_BARRIER_H
#define KONT_SINGLE_HOST_BARRIER_H

#include "platform/platform.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_M4_MAX_SPIN_CAP 4096u
#define KONT_M9_MAX_BATCH    256u
#define KONT_M9_MAX_DRAFT    63u

/* --- M4: Zero-Lost-Wakeup Dekker Decision & Bounded Spin Cap --- */

/* Dispatcher executes after publishing `seq_cst` new `gen`:
 * wakes condvar iff `sleepers > 0` (zero kernel syscall when workers are spinning!). */
static inline int32_t kont_m4_should_signal_cond(uint32_t sleepers_observed) {
#ifdef MUTANT_M4_SKIP_WAKE_WHEN_SLEEPERS
    (void)sleepers_observed;
    return 0;
#else
    return (sleepers_observed > 0u) ? 1 : 0;
#endif
}

/* Worker spin decision: returns 1 to keep spinning with `kont_platform_cpu_pause()`,
 * 0 to enter condvar sleep. Strictly bounded by `min(want_cap, KONT_M4_MAX_SPIN_CAP)`. */
static inline int32_t kont_m4_should_continue_spin(uint32_t spin_iter, uint32_t want_cap) {
#ifdef MUTANT_M4_INFINITE_SPIN_OVER_CAP
    (void)spin_iter; (void)want_cap;
    return 1;
#else
    uint32_t cap = (want_cap > KONT_M4_MAX_SPIN_CAP) ? KONT_M4_MAX_SPIN_CAP : want_cap;
    return (spin_iter < cap) ? 1 : 0;
#endif
}

/* --- M4: Dual L2-Cluster Exact Partition & Intra-Cluster-First Steal Order --- */

typedef struct {
    uint32_t c0_lo;
    uint32_t c0_hi; /* [c0_lo .. c0_hi) belongs to P-core L2 cluster 0 (P0..P3) */
    uint32_t c1_lo;
    uint32_t c1_hi; /* [c1_lo .. c1_hi) belongs to P-core L2 cluster 1 (P4..P7) */
} kont_m4_dual_cluster_t;

static inline kont_m4_dual_cluster_t kont_m4_partition_dual_cluster(uint32_t count,
                                                                    uint32_t workers,
                                                                    uint32_t cpus_per_l2) {
    kont_m4_dual_cluster_t p = {0u, 0u, 0u, 0u};
    if (count == 0u) return p;
    uint32_t l2 = (cpus_per_l2 == 0u) ? 4u : cpus_per_l2;
    if (workers <= l2) {
        /* Single L2 cluster wave: keep 100% of items in cluster 0! */
        p.c0_lo = 0u;
        p.c0_hi = count;
        p.c1_lo = count;
        p.c1_hi = count;
        return p;
    }
    uint32_t c0_w = l2;
    uint32_t mid = (uint32_t)(((uint64_t)count * (uint64_t)c0_w) / (uint64_t)workers);
    if (mid > count) mid = count;
    p.c0_lo = 0u;
    p.c0_hi = mid;
#ifdef MUTANT_M4_CLUSTER_DROP_ITEM
    p.c1_lo = (mid < count) ? (mid + 1u) : count;
#else
    p.c1_lo = mid;
#endif
    p.c1_hi = count;
    return p;
}

/* Returns which cluster cursor to claim from: 0 (c0), 1 (c1), or -1 (all empty).
 * Always exhausts the worker's OWN L2 cluster before stealing across fabric! */
static inline int32_t kont_m4_pick_cluster_cursor(uint32_t my_cluster,
                                                  uint32_t c0_rem,
                                                  uint32_t c1_rem) {
    uint32_t home = my_cluster & 1u;
    uint32_t home_rem = (home == 0u) ? c0_rem : c1_rem;
    uint32_t peer_rem = (home == 0u) ? c1_rem : c0_rem;
#ifdef MUTANT_M4_STEAL_REMOTE_BEFORE_LOCAL
    if (peer_rem > 0u) return (int32_t)(1u - home);
    if (home_rem > 0u) return (int32_t)home;
    return -1;
#else
    if (home_rem > 0u) return (int32_t)home;
    if (peer_rem > 0u) return (int32_t)(1u - home);
    return -1;
#endif
}

/* --- M9a: Batched Single-Seqlock-Bracket Pure Guards --- */

static inline uint32_t kont_m9_clamp_batch_w(uint32_t max_w) {
#ifdef MUTANT_M9_BATCH_ALLOW_W_OVER_63
    return max_w;
#else
    return (max_w > KONT_M9_MAX_DRAFT) ? KONT_M9_MAX_DRAFT : max_w;
#endif
}

static inline int32_t kont_m9_batch_seq_ok(uint64_t s0, uint64_t s1) {
#ifdef MUTANT_M9_BATCH_ACCEPT_TORN_SEQ
    (void)s0; (void)s1;
    return 1;
#else
    return (((s0 & 1ULL) == 0ULL) && (s0 == s1)) ? 1 : 0;
#endif
}

/* --- M5a & M8: Native VM-Page `bytesNoCopy` Eligibility & Triple-Overlap --- */

static inline int32_t kont_m5_bytes_nocopy_eligible(uint64_t addr,
                                                    uint64_t byte_len,
                                                    uint64_t hw_page_bytes) {
#ifndef MUTANT_M5_ALLOW_ZERO_LEN_NOCOPY
    if (byte_len == 0ULL) return 0;
#endif
    if (hw_page_bytes == 0ULL || (hw_page_bytes & (hw_page_bytes - 1ULL)) != 0ULL) {
        return 0;
    }
#ifdef MUTANT_M5_ALLOW_UNALIGNED_4K_NOCOPY
    uint64_t mask = 4095ULL;
#else
    uint64_t mask = hw_page_bytes - 1ULL;
#endif
    return (((addr & mask) == 0ULL) && ((byte_len & mask) == 0ULL)) ? 1 : 0;
}

static inline uint64_t kont_m8_triple_overlap_wave_ns(uint64_t gpu_ns,
                                                      uint64_t pcore_ns,
                                                      uint64_t ecore_ns) {
    uint64_t m = (gpu_ns >= pcore_ns) ? gpu_ns : pcore_ns;
    return (m >= ecore_ns) ? m : ecore_ns;
}

/* Runtime barrier telemetry from `csrc/core/shm_batch_ops.c`:
 * out4 = [zero_syscall_wakes, cond_wakes, remote_cluster_steals, dispatches]. */
int32_t kont_shm_par_barrier_stats(uint64_t out4[4]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SINGLE_HOST_BARRIER_H */
