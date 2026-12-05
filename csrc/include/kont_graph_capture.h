/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0037: Portable C11 Shape-Bucketed Piecewise Graph Capture & Replay Cache
 * (`kont_graph_cache_t`, Lean 4 Theorems 164--167; Quint Spec #45).
 *
 * Captures vLLM's Piecewise CUDAGraph / Bucketed Compilation Cache compiler
 * dividend directly in pure C11 (zero Python, zero PyTorch, zero LLVM):
 *   - Canonical power-of-two capture buckets `{1, 2, 4, 8, 16, 32}` (`0` =
 *     eager bypass for `B > 32` prefill waves).
 *   - Exact 7-tuple custody key `(plan_id, producer_digest, batch_bucket,
 *     compute_logits, deterministic_mode, kv_dtype, state_kind)` guaranteeing
 *     `Audit0ULP` NEVER aliases `FastCommodity` and plan hot-swaps invalidate
 *     stale captured graphs fail-closed.
 *   - Bounded LRU capacity (`KONT_GRAPH_CACHE_CAP = 16`) with mandatory
 *     destructor callback on eviction/invalidation/clear (`live_handles == 0`).
 */

#ifndef KONT_GRAPH_CAPTURE_H
#define KONT_GRAPH_CAPTURE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#ifndef KONT_GRAPH_CACHE_CAP
#define KONT_GRAPH_CACHE_CAP        16u
#endif
#define KONT_GRAPH_CAPTURE_MAX_B    32u

typedef struct {
    uint64_t plan_id;
    uint64_t producer_digest;
    uint32_t batch_bucket;
    uint32_t compute_logits;
    uint32_t deterministic_mode;
    uint32_t kv_dtype;
    uint32_t state_kind;
} kont_graph_capture_key_t;

typedef void (*kont_graph_handle_destroy_fn)(void *handle);

typedef struct {
    kont_graph_capture_key_t key;
    void                    *handle;
    uint64_t                 last_use_tick;
    uint32_t                 occupied;
} kont_graph_cache_entry_t;

typedef struct {
    kont_graph_cache_entry_t     entries[KONT_GRAPH_CACHE_CAP];
    kont_graph_handle_destroy_fn destroy_fn;
    uint64_t                     tick;
    uint64_t                     hits;
    uint64_t                     misses;
    uint64_t                     evictions;
    uint64_t                     invalidations;
    uint32_t                     live_count;
} kont_graph_cache_t;

/* Canonical shape-bucket mapper:
 *   B == 0 or B > 32 -> 0 (eager bypass, no capture)
 *   B in [1..32]     -> smallest power-of-two bucket in {1, 2, 4, 8, 16, 32} >= B. */
uint32_t kont_graph_capture_bucket(uint32_t B);

/* Exact 7-tuple custody key equality. */
int kont_graph_key_equal(const kont_graph_capture_key_t *a, const kont_graph_capture_key_t *b);

/* Initialize bounded LRU capture cache with backend handle destructor callback. */
void kont_graph_cache_init(kont_graph_cache_t *c, kont_graph_handle_destroy_fn destroy_fn);

/* Lookup captured handle by exact 7-tuple key; updates LRU tick & hit/miss counters. */
void *kont_graph_cache_lookup(kont_graph_cache_t *c, const kont_graph_capture_key_t *key);

/* Insert or replace captured handle; evicts LRU entry via `destroy_fn` when full.
 * Returns 1 on success, 0 fail-closed (destroying `handle` via `destroy_fn` if non-NULL). */
int kont_graph_cache_insert(kont_graph_cache_t *c, const kont_graph_capture_key_t *key, void *handle);

/* Fail-closed invalidation of all entries not matching `active_plan_id` or `active_digest`. */
uint32_t kont_graph_cache_invalidate_stale(kont_graph_cache_t *c,
                                           uint64_t active_plan_id,
                                           uint64_t active_digest);

/* Clear all live entries, invoking `destroy_fn` on every handle (`live_count == 0`). */
void kont_graph_cache_clear(kont_graph_cache_t *c);

/* Portable C11 verifier (runs automatically in `just verify-portable-c11`). */
int32_t kont_verify_graph_capture_cache_c11(void);

#ifdef __cplusplus
}
#endif

#endif /* KONT_GRAPH_CAPTURE_H */
