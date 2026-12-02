/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0037: Portable C11 Shape-Bucketed Piecewise Graph Capture & Replay Cache
 * (Lean 4 Theorems 164--167; Quint Spec #45).
 */

#include "kont_graph_capture.h"

#include <stdlib.h>
#include <string.h>

uint32_t kont_graph_capture_bucket(uint32_t B) {
    if (B == 0u || B > KONT_GRAPH_CAPTURE_MAX_B) return 0u;
    if (B <= 1u)  return 1u;
    if (B <= 2u)  return 2u;
    if (B <= 4u)  return 4u;
    if (B <= 8u)  return 8u;
    if (B <= 16u) return 16u;
    return 32u;
}

int kont_graph_key_equal(const kont_graph_capture_key_t *a, const kont_graph_capture_key_t *b) {
    if (!a || !b) return 0;
    return (a->plan_id            == b->plan_id &&
            a->producer_digest    == b->producer_digest &&
            a->batch_bucket       == b->batch_bucket &&
            a->compute_logits     == b->compute_logits &&
            a->deterministic_mode == b->deterministic_mode &&
            a->kv_dtype           == b->kv_dtype &&
            a->state_kind         == b->state_kind) ? 1 : 0;
}

void kont_graph_cache_init(kont_graph_cache_t *c, kont_graph_handle_destroy_fn destroy_fn) {
    if (!c) return;
    memset(c, 0, sizeof(*c));
    c->destroy_fn = destroy_fn;
}

void *kont_graph_cache_lookup(kont_graph_cache_t *c, const kont_graph_capture_key_t *key) {
    if (!c || !key || key->batch_bucket == 0u) return NULL;
    for (uint32_t i = 0u; i < KONT_GRAPH_CACHE_CAP; ++i) {
        if (c->entries[i].occupied && kont_graph_key_equal(&c->entries[i].key, key)) {
            c->entries[i].last_use_tick = ++c->tick;
            c->hits++;
            return c->entries[i].handle;
        }
    }
    c->misses++;
    return NULL;
}

int kont_graph_cache_insert(kont_graph_cache_t *c, const kont_graph_capture_key_t *key, void *handle) {
    if (!c || !key || !handle || key->batch_bucket == 0u ||
        kont_graph_capture_bucket(key->batch_bucket) != key->batch_bucket) {
        if (c && c->destroy_fn && handle) c->destroy_fn(handle);
        return 0;
    }
    /* Replace existing entry on identical 7-tuple key */
    for (uint32_t i = 0u; i < KONT_GRAPH_CACHE_CAP; ++i) {
        if (c->entries[i].occupied && kont_graph_key_equal(&c->entries[i].key, key)) {
            if (c->destroy_fn && c->entries[i].handle && c->entries[i].handle != handle) {
                c->destroy_fn(c->entries[i].handle);
            }
            c->entries[i].handle        = handle;
            c->entries[i].last_use_tick = ++c->tick;
            return 1;
        }
    }
    /* Find free slot or LRU victim */
    uint32_t slot = KONT_GRAPH_CACHE_CAP;
    for (uint32_t i = 0u; i < KONT_GRAPH_CACHE_CAP; ++i) {
        if (!c->entries[i].occupied) { slot = i; break; }
    }
    if (slot == KONT_GRAPH_CACHE_CAP) {
        uint64_t best_tick = UINT64_MAX;
        slot = 0u;
        for (uint32_t i = 0u; i < KONT_GRAPH_CACHE_CAP; ++i) {
            if (c->entries[i].last_use_tick < best_tick) {
                best_tick = c->entries[i].last_use_tick;
                slot = i;
            }
        }
        if (c->destroy_fn && c->entries[slot].handle) {
            c->destroy_fn(c->entries[slot].handle);
        }
        c->entries[slot].occupied = 0u;
        c->entries[slot].handle   = NULL;
        if (c->live_count > 0u) c->live_count--;
        c->evictions++;
    }
    c->entries[slot].key           = *key;
    c->entries[slot].handle        = handle;
    c->entries[slot].last_use_tick = ++c->tick;
    c->entries[slot].occupied      = 1u;
    c->live_count++;
    return 1;
}

uint32_t kont_graph_cache_invalidate_stale(kont_graph_cache_t *c,
                                           uint64_t active_plan_id,
                                           uint64_t active_digest) {
    if (!c) return 0u;
    uint32_t dropped = 0u;
    for (uint32_t i = 0u; i < KONT_GRAPH_CACHE_CAP; ++i) {
        if (!c->entries[i].occupied) continue;
        if (c->entries[i].key.plan_id != active_plan_id ||
            c->entries[i].key.producer_digest != active_digest) {
            if (c->destroy_fn && c->entries[i].handle) {
                c->destroy_fn(c->entries[i].handle);
            }
            c->entries[i].occupied = 0u;
            c->entries[i].handle   = NULL;
            if (c->live_count > 0u) c->live_count--;
            c->invalidations++;
            dropped++;
        }
    }
    return dropped;
}

void kont_graph_cache_clear(kont_graph_cache_t *c) {
    if (!c) return;
    for (uint32_t i = 0u; i < KONT_GRAPH_CACHE_CAP; ++i) {
        if (c->entries[i].occupied) {
            if (c->destroy_fn && c->entries[i].handle) {
                c->destroy_fn(c->entries[i].handle);
            }
            c->entries[i].occupied = 0u;
            c->entries[i].handle   = NULL;
        }
    }
    c->live_count = 0u;
}

/* Self-contained C11 unit verifier (zero external dependencies) */
static uint32_t g_test_live_handles = 0u;
static void test_destroy_handle(void *h) {
    if (h) {
        free(h);
        if (g_test_live_handles > 0u) g_test_live_handles--;
    }
}
static void *test_alloc_handle(uint32_t tag) {
    uint32_t *p = (uint32_t *)malloc(sizeof(uint32_t));
    if (p) { *p = tag; g_test_live_handles++; }
    return p;
}

int32_t kont_verify_graph_capture_cache_c11(void) {
    /* 1. Canonical power-of-two bucket coverage & eager bypass */
    if (kont_graph_capture_bucket(0u)  != 0u)  return 0;
    if (kont_graph_capture_bucket(1u)  != 1u)  return 0;
    if (kont_graph_capture_bucket(2u)  != 2u)  return 0;
    if (kont_graph_capture_bucket(3u)  != 4u)  return 0;
    if (kont_graph_capture_bucket(5u)  != 8u)  return 0;
    if (kont_graph_capture_bucket(13u) != 16u) return 0;
    if (kont_graph_capture_bucket(32u) != 32u) return 0;
    if (kont_graph_capture_bucket(33u) != 0u)  return 0;

    /* 2. Exact 7-tuple custody isolation (Audit0ULP NEVER aliases FastCommodity) */
    g_test_live_handles = 0u;
    kont_graph_cache_t cache;
    kont_graph_cache_init(&cache, test_destroy_handle);

    kont_graph_capture_key_t k_fast  = { 1ULL, 0xABCDULL, 8u, 1u, 0u, 1u, 0u };
    kont_graph_capture_key_t k_audit = { 1ULL, 0xABCDULL, 8u, 1u, 1u, 1u, 0u };
    if (!kont_graph_cache_insert(&cache, &k_fast, test_alloc_handle(101u))) return 0;
    if (kont_graph_cache_lookup(&cache, &k_audit) != NULL) return 0; /* MUST NOT alias! */
    if (!kont_graph_cache_insert(&cache, &k_audit, test_alloc_handle(202u))) return 0;
    uint32_t *h_fast  = (uint32_t *)kont_graph_cache_lookup(&cache, &k_fast);
    uint32_t *h_audit = (uint32_t *)kont_graph_cache_lookup(&cache, &k_audit);
    if (!h_fast || *h_fast != 101u || !h_audit || *h_audit != 202u) return 0;
    if (cache.live_count != 2u || g_test_live_handles != 2u) return 0;

    /* 3. Non-canonical bucket insert fails closed and frees passed handle */
    kont_graph_capture_key_t k_bad = { 1ULL, 0xABCDULL, 7u, 1u, 1u, 1u, 0u };
    if (kont_graph_cache_insert(&cache, &k_bad, test_alloc_handle(999u)) != 0) return 0;
    if (g_test_live_handles != 2u) return 0;

    /* 4. LRU eviction bounded at KONT_GRAPH_CACHE_CAP with zero handle leaks */
    for (uint32_t i = 0u; i < KONT_GRAPH_CACHE_CAP + 6u; ++i) {
        kont_graph_capture_key_t ki = { 2ULL, 0xBEEFULL, 4u, i, 1u, 1u, 0u };
        if (!kont_graph_cache_insert(&cache, &ki, test_alloc_handle(300u + i))) return 0;
    }
    if (cache.live_count != KONT_GRAPH_CACHE_CAP || g_test_live_handles != KONT_GRAPH_CACHE_CAP) return 0;
    if (cache.evictions < 6u) return 0;

    /* 5. Plan hot-swap invalidation drops stale entries & preserves active plan entries */
    kont_graph_capture_key_t k_new = { 3ULL, 0xCAFEULL, 8u, 1u, 1u, 1u, 0u };
    if (!kont_graph_cache_insert(&cache, &k_new, test_alloc_handle(777u))) return 0;
    uint32_t dropped = kont_graph_cache_invalidate_stale(&cache, 3ULL, 0xCAFEULL);
    if (dropped != KONT_GRAPH_CACHE_CAP - 1u || cache.live_count != 1u || g_test_live_handles != 1u) return 0;

    /* 6. Clear drains to exact zero live handles */
    kont_graph_cache_clear(&cache);
    if (cache.live_count != 0u || g_test_live_handles != 0u) return 0;
    return 1;
}
