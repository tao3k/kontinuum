/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever M7 (`16 KiB` Mach VM Page-Aligned, `128 B` Cacheline-Padded Wait-Free
 * Per-Worker SPSC Command Ring) & Lever M5b (Native `16 KiB` Page-Aligned
 * Unified Buffer for Apple Silicon `MTLBuffer(bytesNoCopy:)`)
 * (`csrc/include/kont_spsc_worker_ring.h`).
 *
 * Replaces mutex-guarded `msg-channel` / `pthread_cond_broadcast` dispatch
 * (~15-45 us) with per-worker SPSC atomic `cmd_seq`/`ack_seq` mailboxes packed
 * inside ONE native `16 KiB` VM page (zero mutexes, zero CAS loops, zero
 * Gambit GC allocations on active micro-waves!).
 *
 * Built atop `csrc/include/platform/platform.h`.
 * Grounded in `SingleHostSpscRingAndTripleOverlapSafety.lean` (10/10 -> 110/110)
 * and CBMC `spsc-worker-ring-and-overlap-c11/harness.c` (8/8 -> 75/75).
 */

#ifndef KONT_SPSC_WORKER_RING_H
#define KONT_SPSC_WORKER_RING_H

#include "platform/platform.h"
#include "kont_spec_memo_tree.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SPSC_MAX_WORKERS     12u /* matches M2 Pro 12 physical cores */
#define KONT_SPSC_SLOT_BYTES      KONT_PLATFORM_MAX_CACHELINE_BYTES /* 128 B */

/* Built-in zero-GC C11 micro-wave opcodes executed directly on P-core workers. */
#define KONT_SPSC_OP_NOOP            0u /* pure sub-us dispatch+join floor */
#define KONT_SPSC_OP_HASH_U32        1u /* parallel prefix-block SplitMix64 hash */
#define KONT_SPSC_OP_MEMO_GRAFT_SLICE 2u /* parallel M9a Boehm-seqlock batch graft */
#define KONT_SPSC_OP_CRC32C_SPAN     3u /* parallel 4-lane hardware CRC32C-64 */
#define KONT_SPSC_OP_SHUTDOWN        99u

/* --- M7 Pure Verified Helpers (Directly Model-Checked by CBMC `--z3`) --- */

/* Verify `n_workers` 128B-padded SPSC mailboxes fit inside ONE native VM page. */
static inline int32_t kont_spsc_slots_fit_single_page(uint32_t n_workers,
                                                      uint32_t slot_bytes,
                                                      uint32_t page_bytes) {
    if (n_workers == 0u || n_workers > KONT_SPSC_MAX_WORKERS) return 0;
#ifdef MUTANT_M7_ALLOW_64B_SLOT_ON_128B
    if (slot_bytes == 0u) return 0;
#else
    if (slot_bytes < KONT_PLATFORM_CACHELINE_BYTES ||
        (slot_bytes % KONT_PLATFORM_CACHELINE_BYTES) != 0u) {
        return 0;
    }
#endif
#ifdef MUTANT_M7_IGNORE_PAGE_OVERFLOW
    (void)page_bytes;
    return 1;
#else
    return ((uint64_t)n_workers * (uint64_t)slot_bytes <= (uint64_t)page_bytes) ? 1 : 0;
#endif
}

/* SPSC ownership predicate: dispatcher owns slot iff `cmd_seq == ack_seq`;
 * worker owns slot iff `cmd_seq == ack_seq + 1` (strict alternation, 0 race!). */
static inline int32_t kont_spsc_dispatcher_owns(uint64_t cmd_seq, uint64_t ack_seq) {
#ifdef MUTANT_M7_DISPATCH_BEFORE_ACK
    (void)cmd_seq; (void)ack_seq;
    return 1;
#else
    return (cmd_seq == ack_seq) ? 1 : 0;
#endif
}

static inline int32_t kont_spsc_worker_has_cmd(uint64_t cmd_seq, uint64_t ack_seq) {
#ifdef MUTANT_M7_WORKER_RUN_STALE_CMD
    return (cmd_seq >= ack_seq) ? 1 : 0;
#else
    return (cmd_seq == ack_seq + 1ULL) ? 1 : 0;
#endif
}

/* Exact gap-free / overlap-free range slice `[lo, hi)` for worker `wid` of `w`. */
static inline void kont_spsc_slice_bounds(uint32_t count, uint32_t workers,
                                          uint32_t wid, uint32_t *out_lo,
                                          uint32_t *out_hi) {
    if (workers == 0u || wid >= workers) {
        *out_lo = count;
        *out_hi = count;
        return;
    }
    uint32_t base = count / workers;
    uint32_t rem  = count % workers;
    uint32_t lo   = wid * base + ((wid < rem) ? wid : rem);
#ifdef MUTANT_M7_SLICE_OVERLAP
    uint32_t hi   = lo + base + ((wid < rem) ? 1u : 0u) + ((wid + 1u < workers) ? 1u : 0u);
    if (hi > count) hi = count;
#elif defined(MUTANT_M7_SLICE_DROP_TAIL)
    uint32_t hi   = lo + base;
#else
    uint32_t hi   = lo + base + ((wid < rem) ? 1u : 0u);
#endif
    *out_lo = lo;
    *out_hi = hi;
}

/* M5b: Native VM-page alignment guard for `kont_spsc_alloc_page_buf`. */
static inline uint64_t kont_m5b_aligned_page_bytes(uint64_t want_bytes, uint64_t hw_page_bytes) {
    if (hw_page_bytes == 0ULL || (hw_page_bytes & (hw_page_bytes - 1ULL)) != 0ULL) {
        return 0ULL;
    }
#ifdef MUTANT_M5B_ALLOW_ZERO_ALLOC
    if (want_bytes == 0ULL) return 0ULL;
#else
    if (want_bytes == 0ULL) return hw_page_bytes;
#endif
    uint64_t mask = hw_page_bytes - 1ULL;
    if (want_bytes > UINT64_MAX - mask) return 0ULL;
    return (want_bytes + mask) & ~mask;
}

/* M8: Compute hidden CPU latency saved by triple overlap vs serial execution. */
static inline uint64_t kont_m8_overlap_saved_ns(uint64_t gpu_ns,
                                                uint64_t pcore_ns,
                                                uint64_t ecore_ns) {
    uint64_t serial = gpu_ns + pcore_ns + ecore_ns;
    uint64_t mx = (gpu_ns >= pcore_ns) ? gpu_ns : pcore_ns;
    if (ecore_ns > mx) mx = ecore_ns;
#ifdef MUTANT_M8_WRONG_SAVED_SUM
    return serial;
#else
    return serial - mx;
#endif
}

/* --- Runtime Wait-Free SPSC P-Core Pool API (`csrc/core/spsc_worker_ring.c`) --- */

typedef struct kont_spsc_pool kont_spsc_pool_t;

/* Create pool with `n_workers` (`1..12`), lane `KONT_LANE_HOT_P_CORE` or `BG_E_CORE`,
 * and adaptive bounded spin iterations (`0` -> platform default `256`). */
kont_spsc_pool_t *kont_spsc_pool_create(uint32_t n_workers, uint32_t lane_kind,
                                        uint32_t spin_iters);
void              kont_spsc_pool_destroy(kont_spsc_pool_t *pool);

/* Base address & byte length of the `16 KiB`-aligned SPSC mailbox page (for audit). */
uint64_t kont_spsc_pool_mailbox_addr(const kont_spsc_pool_t *pool);
uint32_t kont_spsc_pool_n_workers(const kont_spsc_pool_t *pool);

/* Pure sub-us dispatch+join roundtrip across all `n_workers` (0 B heap alloc). */
int32_t  kont_spsc_dispatch_noop(kont_spsc_pool_t *pool);

/* Parallel SplitMix64 hashing of `count` u32 blocks (stride `block_u32`) into `out_u64[count]`. */
int32_t  kont_spsc_dispatch_hash_u32(kont_spsc_pool_t *pool, const uint32_t *in_u32,
                                     uint32_t count, uint32_t block_u32, uint64_t *out_u64);

/* Parallel M9a Boehm-seqlock batch grafting across `n_workers` P-cores in 1 FFI call!
 * Returns total tokens grafted summed across all `batch_size` anchors. */
uint32_t kont_spsc_dispatch_memo_graft_batch(kont_spsc_pool_t *pool,
                                             kont_smt_index_t *idx,
                                             uint64_t model_digest, uint32_t quant_mode,
                                             const uint32_t *tails_4b, uint32_t batch_size,
                                             uint32_t max_w, uint32_t *out_toks,
                                             uint32_t *out_lens);

/* out4 = [waves_dispatched, zero_syscall_wakes, cond_wakes, total_worker_acks]. */
int32_t  kont_spsc_pool_stats(const kont_spsc_pool_t *pool, uint64_t out4[4]);

/* M5b: Native `KONT_PLATFORM_VM_PAGE_BYTES` (`16 KiB`) aligned unified buffer. */
void    *kont_m5b_alloc_page_buf(uint64_t want_bytes, uint64_t *out_aligned_bytes);
void     kont_m5b_free_page_buf(void *ptr);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SPSC_WORKER_RING_H */
