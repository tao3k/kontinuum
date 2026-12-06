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
#include "kont_dfa.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SPSC_MAX_WORKERS     12u /* matches M2 Pro 12 physical cores */
#define KONT_SPSC_SLOT_BYTES      KONT_PLATFORM_MAX_CACHELINE_BYTES /* 128 B */

/* Built-in zero-GC C11 micro-wave opcodes executed directly on P-core workers. */
#define KONT_SPSC_OP_NOOP             0u /* pure sub-us dispatch+join floor */
#define KONT_SPSC_OP_HASH_U32         1u /* parallel prefix-block SplitMix64 hash */
#define KONT_SPSC_OP_MEMO_GRAFT_SLICE 2u /* parallel M9a Boehm-seqlock batch graft */
#define KONT_SPSC_OP_CRC32C_SPAN      3u /* parallel 4-lane hardware CRC32C-64 */
#define KONT_SPSC_OP_PREFIX_HASH_FNV64 4u /* M7b: canonical chained FNV-64 batch prefix hash */
#define KONT_SPSC_OP_H21_COMPACT_SLICE 5u /* M7b: fused H19 Boehm-seqlock + H21 DFA wave */
#define KONT_SPSC_OP_SAMPLE_LOGITS_BATCH 6u /* M13: parallel 0-ULP NEON batch logits sampling */
#define KONT_SPSC_OP_SAMPLE_PENALIZED_BATCH 7u /* M14c: parallel 0-ULP sparse-NEON penalized/biased sampling */
#define KONT_SPSC_OP_DFA_COMPILE_STATES 8u /* M15c: parallel First-Byte CSR cold Byte-DFA compilation */
#define KONT_SPSC_OP_BPE_ENCODE_BATCH   9u /* M16b: parallel O(N log N) packed UTF-8 BPE tokenization */
#define KONT_SPSC_OP_SHUTDOWN          99u

/* M10 silicon thresholds (Apple M2 Pro empirically calibrated in R15):
 *   < 2,000 ns  -> active_w = 1 (inline caller, 0 helper wakes)
 *   < 40,000 ns -> active_w = min(p_cpus_per_l2, max_workers) (1 P-L2 cluster = 4!)
 *  >= 40,000 ns -> active_w = max_workers (dual P-L2 clusters = 8!) */
#define KONT_M10_INLINE_NS_CAP        2000ULL
#define KONT_M10_SINGLE_L2_NS_CAP     40000ULL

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

/* --- M10 & M11 Pure Verified Helpers (CBMC `--z3` & Lean 4 120/120) --- */

/* M10: Silicon-aware dynamic active-worker sub-wake selector.
 * Selects `active_w in [1 .. max_workers]` without cross-L2 oversubscription. */
static inline uint32_t kont_m10_select_active_workers(uint32_t work_units,
                                                      uint32_t est_ns_per_unit,
                                                      uint32_t p_cpus_per_l2,
                                                      uint32_t max_workers) {
    if (max_workers <= 1u || work_units <= 1u) {
#ifdef MUTANT_M10_ALLOW_ZERO_WORKERS
        return 0u;
#else
        return 1u;
#endif
    }
    uint32_t cap = (max_workers > KONT_SPSC_MAX_WORKERS) ? KONT_SPSC_MAX_WORKERS : max_workers;
    uint32_t l2_w = (p_cpus_per_l2 == 0u) ? 4u : p_cpus_per_l2;
    if (l2_w > cap) l2_w = cap;
    uint64_t est_ns = (uint64_t)work_units * (uint64_t)est_ns_per_unit;
    uint32_t want = cap;
    if (est_ns < KONT_M10_INLINE_NS_CAP) {
        want = 1u;
    } else if (est_ns < KONT_M10_SINGLE_L2_NS_CAP) {
#ifdef MUTANT_M10_IGNORE_L2_CLUSTER_CAP
        want = cap;
#else
        want = l2_w;
#endif
    }
    if (work_units < want) {
#ifdef MUTANT_M10_EXCEED_MAX_WORKERS
        want = cap + 1u;
#else
        want = work_units;
#endif
    }
    return (want == 0u) ? 1u : want;
}

/* M10: Per-worker independent sequence advancement across sub-wake waves.
 * Idle workers `wid >= active_w` keep `prev_seq` untouched (0 cacheline writes!). */
static inline uint64_t kont_m10_worker_next_seq(uint64_t prev_seq, uint32_t wid,
                                                uint32_t active_w) {
#ifdef MUTANT_M10_ADVANCE_IDLE_WORKER_SEQ
    (void)wid; (void)active_w;
    return prev_seq + 1ULL;
#elif defined(MUTANT_M10_SKIP_ACTIVE_SEQ)
    return (wid < active_w) ? (prev_seq + 2ULL) : prev_seq;
#else
    return (wid < active_w) ? (prev_seq + 1ULL) : prev_seq;
#endif
}

/* M7b: Effective clamped token count for prefix hashing (guarantees `n_blks <= blk_stride`). */
static inline uint32_t kont_m7b_clamped_prefix_blocks(uint32_t n_toks, uint32_t tpb,
                                                      uint32_t blk_stride) {
    if (tpb == 0u || blk_stride == 0u) return 0u;
    uint32_t nb = n_toks / tpb;
#ifdef MUTANT_M7B_UNBOUNDED_PREFIX_BLOCKS
    return nb;
#else
    return (nb > blk_stride) ? blk_stride : nb;
#endif
}

/* M11: `16 KiB` double-buffered unified staging ring slot selection (`wave & 1`). */
static inline uint32_t kont_m11_staging_slot(uint64_t wave_id) {
#ifdef MUTANT_M11_ALIAS_STAGING_SLOTS
    (void)wave_id;
    return 0u;
#else
    return (uint32_t)(wave_id & 1ULL);
#endif
}

static inline int32_t kont_m11_slots_disjoint(uint64_t gpu_wave, uint64_t pcore_wave) {
#ifdef MUTANT_M11_ALLOW_SAME_SLOT
    (void)gpu_wave; (void)pcore_wave;
    return 1;
#else
    return (kont_m11_staging_slot(gpu_wave) != kont_m11_staging_slot(pcore_wave)) ? 1 : 0;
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

/* M10 extended stats: out6 = [waves, zero_sys, cond_wakes, worker_acks, subwake_waves, saved_wakes]. */
int32_t  kont_spsc_pool_stats_ex(const kont_spsc_pool_t *pool, uint64_t out6[6]);

/* M10: Sub-wake NOOP dispatch using explicit `active_w` (`1..n_workers`, `0` -> all). */
int32_t  kont_spsc_dispatch_noop_subwake(kont_spsc_pool_t *pool, uint32_t active_w);

/* M10: Sub-wake parallel M9a Boehm-seqlock batch graft (`active_w == 0` -> auto M10!). */
uint32_t kont_spsc_dispatch_memo_graft_batch_ex(kont_spsc_pool_t *pool,
                                                kont_smt_index_t *idx,
                                                uint64_t model_digest, uint32_t quant_mode,
                                                const uint32_t *tails_4b, uint32_t batch_size,
                                                uint32_t max_w, uint32_t active_w,
                                                uint32_t *out_toks, uint32_t *out_lens);

/* M7b: Parallel canonical chained FNV-64 prefix-block hashing across `n_reqs`
 * packed requests (`0 B` GC, bit-exact with `kont_prefix_block_hashes_s32`).
 * `active_w == 0` invokes `kont_m10_select_active_workers` automatically! */
int32_t  kont_spsc_dispatch_prefix_hash_s32(kont_spsc_pool_t *pool,
                                            const int32_t *all_toks,
                                            const uint32_t *req_offsets,
                                            const uint32_t *req_lens,
                                            const uint64_t *req_salts,
                                            uint32_t n_reqs, uint32_t tpb,
                                            uint32_t blk_stride, uint32_t active_w,
                                            uint64_t *out_hashes, int32_t *out_counts);

/* M7b: Fused parallel `H19` Boehm-seqlock + `H21` Byte-DFA singleton wave compaction
 * across `batch_size <= 256` requests in ONE wait-free SPSC FFI call (`0 B` GC)!
 * `forced_toks[B * forced_stride]`, `forced_lens[B]`, outputs `out_toks[B * cap_w]`,
 * `out_lens[B]`, `out_forced_masks[B]`. Returns total compacted tokens summed over B. */
uint32_t kont_spsc_dispatch_h21_compact_batch(kont_spsc_pool_t *pool,
                                              kont_smt_index_t *idx,
                                              uint64_t model_digest, uint32_t quant_mode,
                                              const uint32_t *tails_4b,
                                              const uint32_t *forced_toks,
                                              const uint32_t *forced_lens,
                                              uint32_t forced_stride,
                                              uint32_t batch_size, uint32_t max_w,
                                              uint32_t active_w,
                                              uint32_t *out_toks, uint32_t *out_lens,
                                              uint64_t *out_forced_masks);

/* M13: Parallel 0-ULP NEON-accelerated batch logits sampling over packed
 * `[n_reqs x vocab_size]` FP32 slab in ONE wait-free SPSC FFI call (`0 B` GC). */
int32_t  kont_spsc_dispatch_sample_logits_f32(kont_spsc_pool_t *pool,
                                              const float *all_logits,
                                              uint32_t n_reqs, uint32_t vocab_size,
                                              const double *temps, const double *top_ps,
                                              const double *min_ps, const int32_t *top_ks,
                                              const uint64_t *seeds, const uint32_t *steps,
                                              uint32_t active_w, int32_t *out_toks);

/* M14c: Parallel 0-ULP sparse-NEON penalized & logit-biased batch sampling over
 * packed `[n_reqs x vocab_size]` FP32 slab (`params_f64` stride 6 =
 * `[temp, top_p, min_p, rep_pen, pres_pen, freq_pen]`, `spans_u32` stride 4 =
 * `[hist_off, hist_len, bias_off, bias_len]`, `0 B` GC, 0 Pass-2 `exp()`). */
int32_t  kont_spsc_dispatch_sample_penalized_f32(kont_spsc_pool_t *pool,
                                                 const float *all_logits,
                                                 uint32_t n_reqs, uint32_t vocab_size,
                                                 const double *params_f64,
                                                 const int32_t *top_ks,
                                                 const uint64_t *seeds,
                                                 const uint32_t *steps,
                                                 const int32_t *hist_ids,
                                                 const int32_t *bias_ids,
                                                 const double *bias_vals,
                                                 const uint32_t *spans_u32,
                                                 uint32_t active_w,
                                                 int32_t *out_toks);

/* M15c: Parallel cold Byte-DFA state mask compilation atop M15a First-Byte CSR
 * across `n_states` states in ONE wait-free 16 KiB SPSC FFI call (`0 B` GC).
 * Writes each state's allowed popcount into `out_pop[i]` (0 on invalid state). */
int32_t  kont_spsc_dispatch_dfa_compile_states(kont_spsc_pool_t *pool,
                                               kont_dfa_t *dfa,
                                               const kont_tokenizer_t *tok,
                                               uint32_t vocab_size,
                                               const int32_t *states,
                                               uint32_t n_states,
                                               uint32_t active_w,
                                               uint32_t *out_pop);

/* M16b: Parallel O(N log N) Byte-Level BPE tokenization over packed UTF-8 buffer
 * in ONE wait-free 16 KiB SPSC FFI call (`0 B` GC, overflow-safe span validation).
 * Writes request `i` into `out_ids[i * tok_stride ..]` and emitted length into `out_lens[i]`. */
int32_t  kont_spsc_dispatch_bpe_encode_batch(kont_spsc_pool_t *pool,
                                             const kont_tokenizer_t *tok,
                                             const uint8_t *utf8_buf,
                                             uint64_t buf_len,
                                             const uint32_t *src_offs,
                                             const uint32_t *src_lens,
                                             uint32_t n_reqs,
                                             uint32_t tok_stride,
                                             uint32_t active_w,
                                             int32_t *out_ids,
                                             int32_t *out_lens);

/* M5b: Native `KONT_PLATFORM_VM_PAGE_BYTES` (`16 KiB`) aligned unified buffer. */
void    *kont_m5b_alloc_page_buf(uint64_t want_bytes, uint64_t *out_aligned_bytes);
void     kont_m5b_free_page_buf(void *ptr);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SPSC_WORKER_RING_H */
