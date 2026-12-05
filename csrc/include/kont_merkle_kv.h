/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H13a (Dynamic Atomic Work-Stealing Batch Cursor & Contention-Aware
 * Adaptive Worker Governor) & Lever H14a (Bi-Temporal Causal Merkle KV-Prefix
 * DAG & O(log M) Binary-Search Divergence Finder)
 * (`csrc/include/kont_merkle_kv.h`).
 *
 * Pure POSIX C11 — zero `-lcrypto` link dependency (`verify-portable-c11`).
 * Grounded in `ActorWorkStealAndMerkleKvSafety.lean` (10/10) and CBMC
 * `dev/proofs/cbmc/merkle-kv-and-worksteal-c11/harness.c` (7/7 mutants).
 */

#ifndef KONT_MERKLE_KV_H
#define KONT_MERKLE_KV_H

#include "kont_offheap_session.h"

#include <stddef.h>
#include <stdint.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_OH_PRESSURE_MED_PCT    50u
#define KONT_OH_PRESSURE_HIGH_PCT   80u
#define KONT_MKV_HASH_BYTES         32u
#define KONT_MKV_PROBE_HDR_BYTES    48u
#define KONT_MKV_MIN_PROBE_TOKENS   512u
#define KONT_MKV_MAX_BLOCKS         65536u

/* --- Lever H13a: Contention-aware worker selection & dynamic cursor claim --- */

static inline uint32_t kont_oh_par_choose_workers(uint32_t count, uint32_t byte_len,
                                                  uint32_t pressure_pct, uint32_t max_workers) {
    if (count < 2u || max_workers < 2u) {
        return 1u;
    }
    if ((uint64_t)count * (uint64_t)byte_len < (uint64_t)KONT_OH_PAR_MIN_BYTES) {
        return 1u;
    }
#ifndef MUTANT_IGNORE_HIGH_PRESSURE
    if (pressure_pct >= KONT_OH_PRESSURE_HIGH_PCT) {
        return 1u;
    }
#endif
    uint32_t cap = max_workers;
    if (cap > KONT_OH_PAR_MAX_WORKERS) {
        cap = KONT_OH_PAR_MAX_WORKERS;
    }
    if (pressure_pct >= KONT_OH_PRESSURE_MED_PCT && cap > 4u) {
        cap = 4u;
    }
    uint32_t w = (count < cap) ? count : cap;
    return (w < 1u) ? 1u : w;
}

/* Pure deterministic model of claiming `[lo, hi)` from a monotonic cursor.
 * Returns `1` iff a non-empty subrange was claimed (`lo < hi <= count`). */
static inline int32_t kont_oh_par_claim_range(uint32_t *cursor, uint32_t count,
                                              uint32_t chunk, uint32_t *out_lo,
                                              uint32_t *out_hi) {
    if (!cursor || !out_lo || !out_hi || chunk == 0u) {
        if (out_lo) *out_lo = 0u;
        if (out_hi) *out_hi = 0u;
        return 0;
    }
    uint32_t cur = *cursor;
    if (cur >= count) {
        *out_lo = count;
        *out_hi = count;
        return 0;
    }
#ifdef MUTANT_CLAIM_SKIP_ONE
    uint32_t nxt = cur + chunk + 1u;
#else
    uint32_t rem = count - cur;
    uint32_t take = (chunk < rem) ? chunk : rem;
    uint32_t nxt = cur + take;
#endif
    *cursor = nxt;
    *out_lo = cur;
#ifdef MUTANT_CLAIM_OVERFLOW_COUNT
    *out_hi = cur + chunk;
#elif defined(MUTANT_CLAIM_SKIP_ONE)
    *out_hi = (cur + chunk < count) ? (cur + chunk) : count;
#else
    *out_hi = nxt;
#endif
    return (*out_lo < *out_hi) ? 1 : 0;
}

/* --- Lever H14a: Bi-Temporal Causal Merkle KV-Prefix pure helpers --- */

static inline int32_t kont_merkle_kv_should_probe(uint32_t prompt_tokens) {
#ifdef MUTANT_PROBE_TINY_PROMPT
    (void)prompt_tokens;
    return 1;
#else
    return (prompt_tokens >= KONT_MKV_MIN_PROBE_TOKENS) ? 1 : 0;
#endif
}

static inline int32_t kont_mkv_hash_eq(const uint8_t *a, const uint8_t *b) {
    uint32_t d = 0u;
    d |= (uint32_t)(a[0]  ^ b[0])  | (uint32_t)(a[1]  ^ b[1])
      |  (uint32_t)(a[2]  ^ b[2])  | (uint32_t)(a[3]  ^ b[3])
      |  (uint32_t)(a[4]  ^ b[4])  | (uint32_t)(a[5]  ^ b[5])
      |  (uint32_t)(a[6]  ^ b[6])  | (uint32_t)(a[7]  ^ b[7])
      |  (uint32_t)(a[8]  ^ b[8])  | (uint32_t)(a[9]  ^ b[9])
      |  (uint32_t)(a[10] ^ b[10]) | (uint32_t)(a[11] ^ b[11])
      |  (uint32_t)(a[12] ^ b[12]) | (uint32_t)(a[13] ^ b[13])
      |  (uint32_t)(a[14] ^ b[14]) | (uint32_t)(a[15] ^ b[15])
      |  (uint32_t)(a[16] ^ b[16]) | (uint32_t)(a[17] ^ b[17])
      |  (uint32_t)(a[18] ^ b[18]) | (uint32_t)(a[19] ^ b[19])
      |  (uint32_t)(a[20] ^ b[20]) | (uint32_t)(a[21] ^ b[21])
      |  (uint32_t)(a[22] ^ b[22]) | (uint32_t)(a[23] ^ b[23])
      |  (uint32_t)(a[24] ^ b[24]) | (uint32_t)(a[25] ^ b[25])
      |  (uint32_t)(a[26] ^ b[26]) | (uint32_t)(a[27] ^ b[27])
      |  (uint32_t)(a[28] ^ b[28]) | (uint32_t)(a[29] ^ b[29])
      |  (uint32_t)(a[30] ^ b[30]) | (uint32_t)(a[31] ^ b[31]);
    return (d == 0u) ? 1 : 0;
}

/* O(log M) exact binary search for first divergent block between two monotone
 * Merkle prefix chains `a_32n` and `b_32n` of length `count` (Lean 4 Thm 6-7). */
static inline uint32_t kont_merkle_kv_first_divergence(const uint8_t *a_32n,
                                                       const uint8_t *b_32n,
                                                       uint32_t count) {
    if (!a_32n || !b_32n || count == 0u) {
        return 0u;
    }
    uint32_t lo = 0u;
    uint32_t hi = count;
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2u;
        if (kont_mkv_hash_eq(a_32n + (size_t)mid * KONT_MKV_HASH_BYTES,
                             b_32n + (size_t)mid * KONT_MKV_HASH_BYTES)) {
            lo = mid + 1u;
        } else {
            hi = mid;
        }
    }
#ifdef MUTANT_DIV_OFF_BY_ONE
    return (lo < count) ? (lo + 1u) : lo;
#else
    return lo;
#endif
}

/* Longest contiguous valid causal prefix under bi-temporal retraction:
 * drops the earliest dirty/stale block and ALL downstream causal descendants
 * (zero fake 0-ULP suffix reuse, Lean 4 Thms 8-9).
 * `dirty_zone_mask` marks dirty zones `z < 64` via bit `(1ULL << z)`. */
static inline uint32_t kont_merkle_kv_valid_prefix_len(const uint64_t *fact_kts,
                                                       const uint32_t *zone_ids,
                                                       uint32_t count,
                                                       uint64_t max_valid_kt,
                                                       uint64_t dirty_zone_mask) {
    if (!fact_kts || !zone_ids || count == 0u) {
        return 0u;
    }
    for (uint32_t i = 0u; i < count; ++i) {
#ifndef MUTANT_KEEP_STALE_KT
        if (fact_kts[i] > max_valid_kt) {
            return i;
        }
#endif
        uint32_t z = zone_ids[i];
        int32_t is_dirty = (z < 64u && ((dirty_zone_mask & (1ULL << z)) != 0ULL)) ? 1 : 0;
        if (is_dirty) {
#ifdef MUTANT_KEEP_DIRTY_SUFFIX
            continue;
#else
            return i;
#endif
        }
    }
    return count;
}

/* --- C11 Runtime Implementations --- */

/* Compute content-addressed 32-byte Merkle prefix chain `out_32n[0..32*count-1]`
 * binding `"kont-mkv-v1"`, `model_digest`, `quant_mode`, per-block `zone_ids[i]`
 * (zone-isolated BPE), and 4-lane hardware `CRC32C-64` `block_digests[i]`. */
int32_t kont_merkle_kv_compute_chain(uint64_t model_digest, uint32_t quant_mode,
                                     uint32_t count, const uint32_t *zone_ids,
                                     const uint64_t *block_digests, uint8_t *out_32n);

/* Adaptive contention-aware dynamic work-stealing batch entrypoints (H13a). */
int32_t  kont_shm_ring_fill_seal_batch_adaptive(kont_shm_ring_t *ring, uint32_t count,
                                                uint32_t seed_base, uint32_t byte_len,
                                                uint32_t stream_id, uint32_t base_block_idx,
                                                int32_t compute_digest, uint32_t pressure_pct,
                                                uint32_t max_workers, uint64_t *out_4n);
uint32_t kont_shm_ring_consume_batch_adaptive(kont_shm_ring_t *ring, uint32_t count,
                                              const uint64_t *in_4n, int32_t require_0ulp,
                                              int32_t unpin_mode, uint32_t pressure_pct,
                                              uint32_t max_workers);
/* out4 = [dispatches, total_claims, helper_steals, clamped_serial_calls]. */
int32_t  kont_shm_par_pool_stats(uint64_t out4[4]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_MERKLE_KV_H */
