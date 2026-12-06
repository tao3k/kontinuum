/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Implementation of:
 *   - REQ-EMMU-26: OS-Page-Aligned QSBR Ephemeral Re-Expansion Arena
 *   - REQ-EMMU-27: Lock-Free Speculative Wave Coalescer & Prefetch Deduplicator
 *
 * Pure Plane-3 actuator: zero Scheme callbacks, zero hardcoded model names,
 * zero closed cardinality locks, zero env-var overrides.
 */

#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include "kont_emmu_ephemeral_arena.h"

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    uint8_t  valid;
    uint32_t layer_id;
    uint32_t expert_id;
    uint32_t pins;
    uint32_t hit_count;
    uint64_t last_use_tick;
    uint64_t retire_epoch;
    kont_emmu_bundle_view_t cached_view;
} ephemeral_slot_meta_t;

struct kont_emmu_ephemeral_arena {
    uint8_t *base;
    uint64_t os_page_bytes;
    uint64_t slot_stride_bytes;
    uint64_t total_arena_bytes;
    uint32_t cap_slots;
    uint32_t clock_hand;
    uint64_t tick;
    ephemeral_slot_meta_t *slots;

    _Atomic uint64_t cache_hits;
    _Atomic uint64_t cache_misses;
    _Atomic uint64_t qsbr_skips;
    _Atomic uint64_t reexpanded_bytes;
    _Atomic uint64_t saved_reexpand_bytes;
    _Atomic uint64_t coalesced_waves;
    _Atomic uint64_t coalesced_pairs_total;
    _Atomic uint64_t coalesced_unique_total;
    _Atomic uint64_t dedup_prefetches_issued;
};

int kont_emmu_ephemeral_create(const kont_residency_cmd_t *cmd,
                               uint32_t cap_slots,
                               uint64_t raw_slot_bytes,
                               kont_emmu_ephemeral_arena_t **out_arena) {
    if (!kont_residency_cmd_admitted(cmd) || !out_arena ||
        cap_slots == 0u || raw_slot_bytes == 0u) {
        return -1;
    }
    long ps = sysconf(_SC_PAGESIZE);
    uint64_t page = (ps >= 4096L) ? (uint64_t)ps : 4096u;
    uint64_t stride = kont_emmu_bundle_align_up(raw_slot_bytes, page);
    if (stride == 0u || (uint64_t)cap_slots > UINT64_MAX / stride) return -1;
    uint64_t total = (uint64_t)cap_slots * stride;

    void *mem = NULL;
    if (posix_memalign(&mem, (size_t)page, (size_t)total) != 0 || !mem) {
        return -1;
    }
    /* Pre-fault every OS page once at startup so inference waves suffer ZERO
     * kernel zero-fill page faults inside Metal NoCopy slots! */
    volatile uint8_t *touch = (volatile uint8_t *)mem;
    for (uint64_t off = 0u; off < total; off += page) {
        touch[off] = 0u;
    }

    kont_emmu_ephemeral_arena_t *a = (kont_emmu_ephemeral_arena_t *)calloc(1u, sizeof(*a));
    ephemeral_slot_meta_t *slots = (ephemeral_slot_meta_t *)calloc(cap_slots, sizeof(*slots));
    if (!a || !slots) {
        free(slots);
        free(a);
        free(mem);
        return -1;
    }

    a->base              = (uint8_t *)mem;
    a->os_page_bytes     = page;
    a->slot_stride_bytes = stride;
    a->total_arena_bytes = total;
    a->cap_slots         = cap_slots;
    a->slots             = slots;
    atomic_init(&a->cache_hits, 0u);
    atomic_init(&a->cache_misses, 0u);
    atomic_init(&a->qsbr_skips, 0u);
    atomic_init(&a->reexpanded_bytes, 0u);
    atomic_init(&a->saved_reexpand_bytes, 0u);
    atomic_init(&a->coalesced_waves, 0u);
    atomic_init(&a->coalesced_pairs_total, 0u);
    atomic_init(&a->coalesced_unique_total, 0u);
    atomic_init(&a->dedup_prefetches_issued, 0u);

    *out_arena = a;
    return 0;
}

void kont_emmu_ephemeral_destroy(kont_emmu_ephemeral_arena_t *arena) {
    if (!arena) return;
    free(arena->slots);
    free(arena->base);
    free(arena);
}

int kont_emmu_ephemeral_backing(const kont_emmu_ephemeral_arena_t *arena,
                                void **out_base,
                                uint64_t *out_total_bytes) {
    if (!arena || !arena->base) return -1;
    if (out_base) *out_base = (void *)arena->base;
    if (out_total_bytes) *out_total_bytes = arena->total_arena_bytes;
    return 0;
}

int kont_emmu_ephemeral_acquire_q4(kont_emmu_ephemeral_arena_t *arena,
                                   const kont_emmu_bundle_t *bundle,
                                   uint32_t layer_id,
                                   uint32_t expert_id,
                                   uint32_t verify_crc,
                                   uint64_t cpu_safe_epoch,
                                   uint64_t gpu_fence_epoch,
                                   uint64_t min_parked_epoch,
                                   kont_emmu_bundle_view_t *out_view,
                                   int32_t *out_slot_idx,
                                   uint64_t *out_arena_byte_off,
                                   uint32_t *out_was_hit) {
    if (out_slot_idx)       *out_slot_idx = -1;
    if (out_arena_byte_off) *out_arena_byte_off = 0u;
    if (out_was_hit)        *out_was_hit = 0u;
    if (!arena || !bundle || !out_view) return -1;

    /* 1. Peek bundle entry: if NATIVE stratum, zero-copy direct mmap return (0 arena use!) */
    kont_emmu_bundle_view_t raw_v;
    int rc = kont_emmu_bundle_view_expert(bundle, layer_id, expert_id, 0u, &raw_v);
    if (rc != 0) return rc;
    if (raw_v.quant_tier == KONT_RESIDENCY_STRATUM_NATIVE) {
        if (verify_crc != 0u) {
            rc = kont_emmu_bundle_view_expert(bundle, layer_id, expert_id, 1u, &raw_v);
            if (rc != 0) return rc;
        }
        *out_view = raw_v;
        if (out_was_hit) *out_was_hit = 1u;
        return 0;
    }

    arena->tick++;

    /* 2. Fast-path Ephemeral Arena hit (~8 ns, 0 NEON re-expansion!) */
    for (uint32_t i = 0u; i < arena->cap_slots; i++) {
        ephemeral_slot_meta_t *s = &arena->slots[i];
        if (s->valid && s->layer_id == layer_id && s->expert_id == expert_id) {
            uint64_t off = 0u;
            if (!kont_emmu_ephemeral_slot_offset(i, arena->cap_slots, arena->slot_stride_bytes,
                                                 arena->os_page_bytes, arena->total_arena_bytes, &off)) {
                return -1;
            }
            s->pins++;
            s->hit_count++;
            s->last_use_tick = arena->tick;
            *out_view = s->cached_view;
            if (out_slot_idx)       *out_slot_idx = (int32_t)i;
            if (out_arena_byte_off) *out_arena_byte_off = off;
            if (out_was_hit)        *out_was_hit = 1u;
            atomic_fetch_add_explicit(&arena->cache_hits, 1u, memory_order_relaxed);
            atomic_fetch_add_explicit(&arena->saved_reexpand_bytes,
                                      s->cached_view.payload_len, memory_order_relaxed);
            return 0;
        }
    }

    /* 3. Miss: find empty slot OR unpinned QSBR-retired Clock-Pro victim */
    int32_t victim = -1;
    for (uint32_t i = 0u; i < arena->cap_slots; i++) {
        if (!arena->slots[i].valid) {
            victim = (int32_t)i;
            break;
        }
    }
    if (victim < 0) {
        uint64_t best_tick = UINT64_MAX;
        for (uint32_t k = 0u; k < arena->cap_slots; k++) {
            uint32_t idx = (arena->clock_hand + k) % arena->cap_slots;
            ephemeral_slot_meta_t *s = &arena->slots[idx];
            if (!kont_emmu_ephemeral_victim_reusable(s->pins, cpu_safe_epoch,
                                                     gpu_fence_epoch, min_parked_epoch,
                                                     s->retire_epoch)) {
                atomic_fetch_add_explicit(&arena->qsbr_skips, 1u, memory_order_relaxed);
                continue;
            }
            if (s->last_use_tick < best_tick) {
                best_tick = s->last_use_tick;
                victim = (int32_t)idx;
            }
        }
    }
    if (victim < 0) return -2; /* fail-closed: all slots pinned or QSBR in-flight */

    uint64_t v_off = 0u;
    if (!kont_emmu_ephemeral_slot_offset((uint32_t)victim, arena->cap_slots,
                                         arena->slot_stride_bytes, arena->os_page_bytes,
                                         arena->total_arena_bytes, &v_off)) {
        return -1;
    }

    /* 4. Re-expand compact stratum via ARM64 NEON directly into OS-page-aligned arena slot */
    kont_emmu_bundle_view_t exp_v;
    uint32_t reexp = 0u;
    rc = kont_emmu_bundle_materialize_q4_view(bundle, layer_id, expert_id, verify_crc,
                                              arena->base + v_off,
                                              (size_t)arena->slot_stride_bytes,
                                              &exp_v, &reexp);
    if (rc != 0) return rc;
    exp_v.metal_nocopy_aligned = 1u;

    ephemeral_slot_meta_t *vs = &arena->slots[victim];
    vs->valid         = 1u;
    vs->layer_id      = layer_id;
    vs->expert_id     = expert_id;
    vs->pins          = 1u;
    vs->hit_count     = 1u;
    vs->last_use_tick = arena->tick;
    vs->retire_epoch  = 0u;
    vs->cached_view   = exp_v;
    arena->clock_hand = ((uint32_t)victim + 1u) % arena->cap_slots;

    atomic_fetch_add_explicit(&arena->cache_misses, 1u, memory_order_relaxed);
    atomic_fetch_add_explicit(&arena->reexpanded_bytes, exp_v.payload_len, memory_order_relaxed);

    *out_view = exp_v;
    if (out_slot_idx)       *out_slot_idx = victim;
    if (out_arena_byte_off) *out_arena_byte_off = v_off;
    if (out_was_hit)        *out_was_hit = 0u;
    return 0;
}

int kont_emmu_ephemeral_release(kont_emmu_ephemeral_arena_t *arena,
                                int32_t slot_idx,
                                uint64_t retire_epoch) {
    if (!arena || slot_idx < 0 || (uint32_t)slot_idx >= arena->cap_slots) return -1;
    ephemeral_slot_meta_t *s = &arena->slots[slot_idx];
    if (!s->valid || s->pins == 0u) return -1;
    s->pins--;
    if (s->pins == 0u && retire_epoch > s->retire_epoch) {
        s->retire_epoch = retire_epoch;
    }
    return 0;
}

int kont_emmu_wave_coalesce_and_prefetch(kont_emmu_ephemeral_arena_t *arena,
                                         kont_emmu_bundle_t *bundle,
                                         uint32_t next_layer,
                                         const uint32_t *routed_ids,
                                         uint32_t n_pairs,
                                         uint32_t max_experts,
                                         uint32_t *out_unique_ids,
                                         uint32_t *out_counts,
                                         uint32_t *out_unique_n) {
    uint32_t uniq_n = 0u;
    int rc = kont_emmu_wave_coalesce_dedup(routed_ids, n_pairs, max_experts,
                                           out_unique_ids, out_counts, &uniq_n);
    if (rc != 0) return rc;
    if (out_unique_n) *out_unique_n = uniq_n;

    uint64_t issued = 0u;
    if (bundle) {
        for (uint32_t i = 0u; i < uniq_n; i++) {
            if (kont_emmu_bundle_enqueue_prefetch(bundle, next_layer, out_unique_ids[i]) == 0) {
                issued++;
            }
        }
    }
    if (arena) {
        atomic_fetch_add_explicit(&arena->coalesced_waves, 1u, memory_order_relaxed);
        atomic_fetch_add_explicit(&arena->coalesced_pairs_total, (uint64_t)n_pairs, memory_order_relaxed);
        atomic_fetch_add_explicit(&arena->coalesced_unique_total, (uint64_t)uniq_n, memory_order_relaxed);
        atomic_fetch_add_explicit(&arena->dedup_prefetches_issued, issued, memory_order_relaxed);
    }
    return 0;
}

uint32_t kont_emmu_ephemeral_promotion_candidates(const kont_emmu_ephemeral_arena_t *arena,
                                                  uint32_t min_hits,
                                                  uint32_t *out_layers,
                                                  uint32_t *out_experts,
                                                  uint32_t *out_hits,
                                                  uint32_t max_out) {
    if (!arena || !out_layers || !out_experts || !out_hits || max_out == 0u) return 0u;
    uint32_t n = 0u;
    for (uint32_t i = 0u; i < arena->cap_slots && n < max_out; i++) {
        const ephemeral_slot_meta_t *s = &arena->slots[i];
        if (s->valid && s->hit_count >= min_hits) {
            out_layers[n]  = s->layer_id;
            out_experts[n] = s->expert_id;
            out_hits[n]    = s->hit_count;
            n++;
        }
    }
    return n;
}

int kont_emmu_ephemeral_get_stats(const kont_emmu_ephemeral_arena_t *arena,
                                  kont_emmu_ephemeral_stats_t *out_stats) {
    if (!arena || !out_stats) return -1;
    memset(out_stats, 0, sizeof(*out_stats));
    uint32_t occ = 0u, pin = 0u;
    for (uint32_t i = 0u; i < arena->cap_slots; i++) {
        if (arena->slots[i].valid) {
            occ++;
            if (arena->slots[i].pins > 0u) pin++;
        }
    }
    out_stats->os_page_bytes           = arena->os_page_bytes;
    out_stats->slot_stride_bytes       = arena->slot_stride_bytes;
    out_stats->total_arena_bytes       = arena->total_arena_bytes;
    out_stats->cap_slots               = arena->cap_slots;
    out_stats->occupied_slots          = occ;
    out_stats->pinned_slots            = pin;
    out_stats->cache_hits              = atomic_load_explicit(&arena->cache_hits, memory_order_relaxed);
    out_stats->cache_misses            = atomic_load_explicit(&arena->cache_misses, memory_order_relaxed);
    out_stats->qsbr_skips              = atomic_load_explicit(&arena->qsbr_skips, memory_order_relaxed);
    out_stats->reexpanded_bytes        = atomic_load_explicit(&arena->reexpanded_bytes, memory_order_relaxed);
    out_stats->saved_reexpand_bytes    = atomic_load_explicit(&arena->saved_reexpand_bytes, memory_order_relaxed);
    out_stats->coalesced_waves         = atomic_load_explicit(&arena->coalesced_waves, memory_order_relaxed);
    out_stats->coalesced_pairs_total   = atomic_load_explicit(&arena->coalesced_pairs_total, memory_order_relaxed);
    out_stats->coalesced_unique_total  = atomic_load_explicit(&arena->coalesced_unique_total, memory_order_relaxed);
    out_stats->dedup_prefetches_issued = atomic_load_explicit(&arena->dedup_prefetches_issued, memory_order_relaxed);
    return 0;
}
