/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0074: 5 GiB Resident Baseline Floor, Unified-Memory Headroom Overclocking
 * & C4-Linearized 6-State Lazy Expert Loader / Dynamic Exporter
 * (`csrc/core/lazy_expert_overclock.c`).
 */

#include "kont_lazy_expert_overclock.h"

#include <stdlib.h>
#include <string.h>

#if (defined(__unix__) || defined(__APPLE__)) && !defined(CBMC)
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#endif

static void lazy_advise_prefetch(int mmap_fd, void *mmap_base, uint64_t off, uint64_t len) {
    if (len == 0ULL) return;
#if defined(__APPLE__) && !defined(CBMC)
    if (mmap_fd >= 0) {
        struct radvisory ra;
        ra.ra_offset = (off_t)off;
        ra.ra_count  = (len > (uint64_t)0x7FFFFFFFu) ? 0x7FFFFFFF : (int)len;
        (void)fcntl(mmap_fd, F_RDADVISE, &ra);
    }
#else
    (void)mmap_fd;
#endif
#if (defined(__unix__) || defined(__APPLE__)) && !defined(CBMC)
    if (mmap_base) {
        const long psz_l = sysconf(_SC_PAGESIZE);
        if (psz_l >= 4096L) {
            const uintptr_t psz = (uintptr_t)psz_l;
            const uintptr_t raw = (uintptr_t)((uint8_t *)mmap_base + off);
            const uintptr_t lo  = raw & ~(psz - 1u);
            const uintptr_t hi  = (raw + (uintptr_t)len + psz - 1u) & ~(psz - 1u);
            if (hi > lo) (void)madvise((void *)lo, (size_t)(hi - lo), MADV_WILLNEED);
        }
    }
#else
    (void)mmap_base; (void)off;
#endif
}

static uint64_t lazy_advise_dontneed(void *mmap_base, uint64_t off, uint64_t len) {
#if (defined(__unix__) || defined(__APPLE__)) && !defined(CBMC)
    if (!mmap_base || len == 0ULL) return 0ULL;
    const long psz_l = sysconf(_SC_PAGESIZE);
    if (psz_l < 4096L) return 0ULL;
    const uintptr_t psz = (uintptr_t)psz_l;
    const uintptr_t raw = (uintptr_t)((uint8_t *)mmap_base + off);
    const uintptr_t lo  = (raw + psz - 1u) & ~(psz - 1u);
    const uintptr_t hi  = (raw + (uintptr_t)len) & ~(psz - 1u);
    if (hi > lo && madvise((void *)lo, (size_t)(hi - lo), MADV_DONTNEED) == 0) {
        return (uint64_t)(hi - lo);
    }
    return 0ULL;
#else
    (void)mmap_base; (void)off; (void)len;
    return 0ULL;
#endif
}

void kont_lazy_advise_extents_prefetch(int mmap_fd, void *mmap_base, uint64_t mmap_size,
                                       const kont_lazy_expert_extents_t *ext) {
    if (!ext || ext->count == 0u || ext->count > KONT_LAZY_MAX_SEGMENTS) return;
    for (uint32_t i = 0u; i < ext->count; ++i) {
        if (kont_lazy_mmap_range_ok(ext->off[i], ext->len[i], mmap_size)) {
            lazy_advise_prefetch(mmap_fd, mmap_base, ext->off[i], ext->len[i]);
        }
    }
}

uint64_t kont_lazy_advise_extents_dontneed(void *mmap_base, uint64_t mmap_size,
                                           const kont_lazy_expert_extents_t *ext) {
    if (!mmap_base || !ext || ext->count == 0u || ext->count > KONT_LAZY_MAX_SEGMENTS) return 0ULL;
    uint64_t total = 0ULL;
    for (uint32_t i = 0u; i < ext->count; ++i) {
        if (kont_lazy_mmap_range_ok(ext->off[i], ext->len[i], mmap_size)) {
            total += lazy_advise_dontneed(mmap_base, ext->off[i], ext->len[i]);
        }
    }
    return total;
}

static inline uint64_t lazy_total_oc_bytes(const kont_lazy_overclock_t *ctx) {
    uint64_t sum = 0ULL;
    for (uint32_t i = 0u; i < KONT_OC_LANE_COUNT; ++i) {
        sum += KONT_ATOMIC_LOAD(&ctx->oc_lane_bytes[i], memory_order_acquire);
    }
    return sum;
}

static inline uint64_t lazy_used_headroom(const kont_lazy_overclock_t *ctx) {
    return KONT_ATOMIC_LOAD(&ctx->hot_expert_bytes, memory_order_acquire) +
           lazy_total_oc_bytes(ctx);
}

kont_lazy_overclock_t *kont_lazy_overclock_create(uint32_t n_layers,
                                                  uint32_t n_experts,
                                                  uint64_t expert_bytes,
                                                  uint64_t usable_bytes,
                                                  uint64_t floor_bytes,
                                                  uint64_t cooldown_epochs) {
    if (n_layers == 0u || n_experts == 0u || expert_bytes == 0ULL) return NULL;
    if (floor_bytes > usable_bytes) return NULL;
    const uint64_t total = (uint64_t)n_layers * (uint64_t)n_experts;
    if (total == 0ULL || total > 1048576ULL) return NULL;

    kont_lazy_overclock_t *ctx = (kont_lazy_overclock_t *)calloc(1u, sizeof(*ctx));
    if (!ctx) return NULL;
    ctx->entries = (KONT_ATOMIC(uint64_t) *)calloc((size_t)total, sizeof(KONT_ATOMIC(uint64_t)));
    ctx->hit_counts = (KONT_ATOMIC(uint64_t) *)calloc((size_t)total, sizeof(KONT_ATOMIC(uint64_t)));
    ctx->hot_pool_flags = (uint8_t *)calloc((size_t)total, sizeof(uint8_t));
    if (!ctx->entries || !ctx->hit_counts || !ctx->hot_pool_flags) {
        free(ctx->entries);
        free(ctx->hit_counts);
        free(ctx->hot_pool_flags);
        free(ctx);
        return NULL;
    }
    ctx->n_layers           = n_layers;
    ctx->n_experts          = n_experts;
    ctx->expert_bytes       = expert_bytes;
    ctx->usable_bytes       = usable_bytes;
    ctx->floor_bytes        = floor_bytes;
    ctx->headroom_cap_bytes = usable_bytes - floor_bytes;
    KONT_ATOMIC_INIT(&ctx->cooldown_epochs, cooldown_epochs);

    for (uint64_t i = 0ULL; i < total; ++i) {
        /* Default rank 255 (ephemeral unmanaged slot) in COLD_MMAP state so auto-touched
         * slots outside explicit prototype strata always shed before managed strata (1..254). */
        KONT_ATOMIC_INIT(&ctx->entries[i], kont_lazy_pack(KONT_LAZY_COLD_MMAP, 0u, 255u, 0ULL));
        KONT_ATOMIC_INIT(&ctx->hit_counts[i], 0ULL);
    }
    KONT_ATOMIC_INIT(&ctx->hot_expert_bytes, 0ULL);
    for (uint32_t l = 0u; l < KONT_OC_LANE_COUNT; ++l) {
        KONT_ATOMIC_INIT(&ctx->oc_lane_bytes[l], 0ULL);
    }
    KONT_ATOMIC_INIT(&ctx->hot_slots, 0u);
    KONT_ATOMIC_INIT(&ctx->pinned_slots, 0u);
    KONT_ATOMIC_INIT(&ctx->draining_slots, 0u);
    KONT_ATOMIC_INIT(&ctx->exported_warm_slots, 0u);
    KONT_ATOMIC_INIT(&ctx->epoch_clock, 1ULL);
    KONT_ATOMIC_INIT(&ctx->lazy_loads, 0ULL);
    KONT_ATOMIC_INIT(&ctx->warm_rehydrates, 0ULL);
    KONT_ATOMIC_INIT(&ctx->dynamic_unloads, 0ULL);
    KONT_ATOMIC_INIT(&ctx->exports_to_warm, 0ULL);
    KONT_ATOMIC_INIT(&ctx->hysteresis_skips, 0ULL);
    KONT_ATOMIC_INIT(&ctx->qsbr_deferred, 0ULL);
    KONT_ATOMIC_INIT(&ctx->oc_shed_events, 0ULL);
    KONT_ATOMIC_INIT(&ctx->oc_shed_bytes, 0ULL);
    KONT_ATOMIC_INIT(&ctx->advised_dontneed_bytes, 0ULL);
    KONT_ATOMIC_INIT(&ctx->reclaimable_mmap_bytes, 0ULL);
    KONT_ATOMIC_INIT(&ctx->peak_mincore_bytes, 0ULL);
    KONT_ATOMIC_INIT(&ctx->gpu_fence_epoch, 0ULL);
    KONT_ATOMIC_INIT(&ctx->gpu_zero_copy_moe_bytes, 0ULL);
    KONT_ATOMIC_INIT(&ctx->gpu_copied_moe_bytes, 0ULL);
    KONT_ATOMIC_INIT(&ctx->gpu_wave_retires, 0ULL);
    KONT_ATOMIC_INIT(&ctx->hot_pool_slots, 0u);
    KONT_ATOMIC_INIT(&ctx->hot_pool_bytes, 0ULL);
    KONT_ATOMIC_INIT(&ctx->hot_pool_promotions, 0ULL);
    KONT_ATOMIC_INIT(&ctx->hot_pool_evictions, 0ULL);
    return ctx;
}

void kont_lazy_overclock_destroy(kont_lazy_overclock_t *ctx) {
    if (!ctx) return;
    free(ctx->entries);
    free(ctx->hit_counts);
    free(ctx->hot_pool_flags);
    free(ctx);
}

uint64_t kont_lazy_record_gpu_fence(kont_lazy_overclock_t *ctx, uint64_t retired_epoch) {
    if (!ctx) return 0ULL;
    uint64_t cur = KONT_ATOMIC_LOAD(&ctx->gpu_fence_epoch, memory_order_acquire);
    while (retired_epoch > cur) {
        if (KONT_ATOMIC_CAS_WEAK(&ctx->gpu_fence_epoch, &cur, retired_epoch,
                                 memory_order_acq_rel, memory_order_acquire)) {
            return retired_epoch;
        }
    }
    return cur;
}

uint64_t kont_lazy_record_gpu_fence_wave(kont_lazy_overclock_t *ctx, uint64_t retired_epoch) {
    if (!ctx) return 0ULL;
    uint64_t cur = KONT_ATOMIC_LOAD(&ctx->gpu_fence_epoch, memory_order_acquire);
    for (;;) {
        const uint64_t next = (retired_epoch > cur) ? retired_epoch : (cur + 1ULL);
        if (KONT_ATOMIC_CAS_WEAK(&ctx->gpu_fence_epoch, &cur, next,
                                 memory_order_acq_rel, memory_order_acquire)) {
            return next;
        }
    }
}

uint64_t kont_lazy_record_slot_hits(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert, uint64_t delta) {
    if (!ctx || !ctx->hit_counts || layer >= ctx->n_layers || expert >= ctx->n_experts) return 0ULL;
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    if (delta == 0ULL) return KONT_ATOMIC_LOAD(&ctx->hit_counts[idx], memory_order_relaxed);
    return KONT_ATOMIC_FETCH_ADD(&ctx->hit_counts[idx], delta, memory_order_relaxed) + delta;
}

uint64_t kont_lazy_slot_hits(const kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert) {
    if (!ctx || !ctx->hit_counts || layer >= ctx->n_layers || expert >= ctx->n_experts) return 0ULL;
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    return KONT_ATOMIC_LOAD(&ctx->hit_counts[idx], memory_order_relaxed);
}

uint32_t kont_lazy_slot_in_hot_pool(const kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert) {
    if (!ctx || !ctx->hot_pool_flags || layer >= ctx->n_layers || expert >= ctx->n_experts) return 0u;
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    return (uint32_t)ctx->hot_pool_flags[idx];
}

int32_t kont_lazy_hot_pool_evict_slot(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert) {
    if (!ctx || !ctx->hot_pool_flags || layer >= ctx->n_layers || expert >= ctx->n_experts) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    if (ctx->hot_pool_flags[idx] == 0u) return 0;
    ctx->hot_pool_flags[idx] = 0u;
    KONT_ATOMIC_FETCH_SUB(&ctx->hot_pool_slots, 1u, memory_order_acq_rel);
    KONT_ATOMIC_FETCH_SUB(&ctx->hot_pool_bytes, ctx->expert_bytes, memory_order_acq_rel);
    KONT_ATOMIC_FETCH_ADD(&ctx->hot_pool_evictions, 1ULL, memory_order_relaxed);
    return 1;
}

int32_t kont_lazy_hot_pool_sync_step(kont_lazy_overclock_t *ctx,
                                     int32_t *action_out,
                                     uint32_t *layer_out,
                                     uint32_t *expert_out) {
    if (action_out) *action_out = 0;
    if (!ctx || !ctx->hot_pool_flags || ctx->expert_bytes == 0ULL) return 0;
    const uint64_t total = (uint64_t)ctx->n_layers * (uint64_t)ctx->n_experts;
    const uint64_t oc_amx = KONT_ATOMIC_LOAD(&ctx->oc_lane_bytes[KONT_OC_AMX_PRETRANS], memory_order_acquire);
    uint64_t cap64 = oc_amx / ctx->expert_bytes;
    if (cap64 > total) cap64 = total;
    const uint32_t cap = (uint32_t)cap64;

    /* 1. Evict any promoted slot that is no longer HOT_RESIDENT / PINNED_ACTIVE. */
    for (uint64_t i = 0ULL; i < total; ++i) {
        if (ctx->hot_pool_flags[i] == 0u) continue;
        const uint32_t st = kont_lazy_state(KONT_ATOMIC_LOAD(&ctx->entries[i], memory_order_acquire));
        if (st != KONT_LAZY_HOT_RESIDENT && st != KONT_LAZY_PINNED_ACTIVE) {
            const uint32_t l = (uint32_t)(i / ctx->n_experts);
            const uint32_t e = (uint32_t)(i % ctx->n_experts);
            (void)kont_lazy_hot_pool_evict_slot(ctx, l, e);
            if (action_out) *action_out = -1;
            if (layer_out)  *layer_out  = l;
            if (expert_out) *expert_out = e;
            return 1;
        }
    }

    const uint32_t cur_slots = KONT_ATOMIC_LOAD(&ctx->hot_pool_slots, memory_order_acquire);
    /* 2. Shrink if `cur_slots > cap` in strict C4 reverse precedence order (highest rank, lowest hits). */
    if (cur_slots > cap) {
        int      found = 0;
        uint64_t best_i = 0ULL;
        uint32_t best_rank = 0u;
        uint64_t best_hits = UINT64_MAX;
        for (uint64_t i = 0ULL; i < total; ++i) {
            if (ctx->hot_pool_flags[i] == 0u) continue;
            const uint32_t rk = kont_lazy_c4_rank(KONT_ATOMIC_LOAD(&ctx->entries[i], memory_order_acquire));
            const uint64_t ht = KONT_ATOMIC_LOAD(&ctx->hit_counts[i], memory_order_relaxed);
            if (!found || rk > best_rank || (rk == best_rank && ht < best_hits) ||
                (rk == best_rank && ht == best_hits && i > best_i)) {
                found = 1; best_i = i; best_rank = rk; best_hits = ht;
            }
        }
        if (found) {
            const uint32_t l = (uint32_t)(best_i / ctx->n_experts);
            const uint32_t e = (uint32_t)(best_i % ctx->n_experts);
            (void)kont_lazy_hot_pool_evict_slot(ctx, l, e);
            if (action_out) *action_out = -1;
            if (layer_out)  *layer_out  = l;
            if (expert_out) *expert_out = e;
            return 1;
        }
    }

    /* 3. Promote hottest Zipfian `HOT_RESIDENT`/`PINNED_ACTIVE` expert within `cap` (tie-break: lowest C4 rank). */
    if (cur_slots < cap) {
        int      found = 0;
        uint64_t best_i = 0ULL;
        uint64_t best_hits = 0ULL;
        uint32_t best_rank = 256u;
        for (uint64_t i = 0ULL; i < total; ++i) {
            if (ctx->hot_pool_flags[i] != 0u) continue;
            const uint64_t w  = KONT_ATOMIC_LOAD(&ctx->entries[i], memory_order_acquire);
            const uint32_t st = kont_lazy_state(w);
            if (st != KONT_LAZY_HOT_RESIDENT && st != KONT_LAZY_PINNED_ACTIVE) continue;
            const uint64_t ht = KONT_ATOMIC_LOAD(&ctx->hit_counts[i], memory_order_relaxed);
            if (ht == 0ULL) continue;
            const uint32_t rk = kont_lazy_c4_rank(w);
            if (!found || ht > best_hits || (ht == best_hits && rk < best_rank)) {
                found = 1; best_i = i; best_hits = ht; best_rank = rk;
            }
        }
        if (found) {
            ctx->hot_pool_flags[best_i] = 1u;
            KONT_ATOMIC_FETCH_ADD(&ctx->hot_pool_slots, 1u, memory_order_acq_rel);
            KONT_ATOMIC_FETCH_ADD(&ctx->hot_pool_bytes, ctx->expert_bytes, memory_order_acq_rel);
            KONT_ATOMIC_FETCH_ADD(&ctx->hot_pool_promotions, 1ULL, memory_order_relaxed);
            if (action_out) *action_out = 1;
            if (layer_out)  *layer_out  = (uint32_t)(best_i / ctx->n_experts);
            if (expert_out) *expert_out = (uint32_t)(best_i % ctx->n_experts);
            return 1;
        }
    }
    return 0;
}

uint64_t kont_lazy_advance_epoch(kont_lazy_overclock_t *ctx) {
    if (!ctx) return 0ULL;
    uint64_t prev = KONT_ATOMIC_FETCH_ADD(&ctx->epoch_clock, 1ULL, memory_order_acq_rel);
    return ((prev & KONT_LAZY_EPOCH_MASK) + 1ULL) & KONT_LAZY_EPOCH_MASK;
}

int32_t kont_lazy_set_c4_rank(kont_lazy_overclock_t *ctx,
                              uint32_t layer, uint32_t expert,
                              uint32_t c4_rank) {
    if (!ctx || layer >= ctx->n_layers || expert >= ctx->n_experts || c4_rank > 255u) {
        return -1;
    }
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    uint64_t w = KONT_ATOMIC_LOAD(&ctx->entries[idx], memory_order_acquire);
    for (uint32_t spin = 0u; spin < 16u; ++spin) {
        uint64_t nw = kont_lazy_pack(kont_lazy_state(w), kont_lazy_pins(w),
                                     c4_rank, kont_lazy_epoch(w));
        if (KONT_ATOMIC_CAS_STRONG(&ctx->entries[idx], &w, nw,
                                   memory_order_acq_rel, memory_order_acquire)) {
            return 0;
        }
    }
    return -1;
}

int32_t kont_lazy_alloc_overclock(kont_lazy_overclock_t *ctx,
                                  uint32_t lane, uint64_t delta_bytes) {
    if (!ctx || lane >= KONT_OC_LANE_COUNT) return 0;
    if (delta_bytes == 0ULL) return 1;
    const uint64_t used = lazy_used_headroom(ctx);
#ifndef MUTANT_HEADROOM_OVERFLOW
    if (delta_bytes > ctx->headroom_cap_bytes || used > ctx->headroom_cap_bytes - delta_bytes) {
        return 0;
    }
#endif
    KONT_ATOMIC_FETCH_ADD(&ctx->oc_lane_bytes[lane], delta_bytes, memory_order_acq_rel);
    return 1;
}

uint64_t kont_lazy_shed_overclock(kont_lazy_overclock_t *ctx, uint64_t target_bytes) {
    if (!ctx || target_bytes == 0ULL) return 0ULL;
    uint64_t freed = 0ULL;
    /* Strict C4 teardown order: LOOKAHEAD (3) -> COW_PREFIX (2) -> SPEC_TREE (1) -> AMX_PRETRANS (0).
     * AnchorFloor (`floor_bytes`) is structurally unreachable and NEVER shed. */
    for (int32_t lane = (int32_t)KONT_OC_LANE_COUNT - 1; lane >= 0 && freed < target_bytes; --lane) {
        uint64_t cur = KONT_ATOMIC_LOAD(&ctx->oc_lane_bytes[lane], memory_order_acquire);
        if (cur == 0ULL) continue;
        const uint64_t need = target_bytes - freed;
        const uint64_t take = (cur < need) ? cur : need;
        KONT_ATOMIC_FETCH_SUB(&ctx->oc_lane_bytes[lane], take, memory_order_acq_rel);
        freed += take;
    }
    if (freed > 0ULL) {
        KONT_ATOMIC_FETCH_ADD(&ctx->oc_shed_events, 1ULL, memory_order_relaxed);
        KONT_ATOMIC_FETCH_ADD(&ctx->oc_shed_bytes, freed, memory_order_relaxed);
    }
    return freed;
}

int32_t kont_lazy_load_expert(kont_lazy_overclock_t *ctx,
                              uint32_t layer, uint32_t expert,
                              int mmap_fd, void *mmap_base, uint64_t byte_offset) {
    if (!ctx || layer >= ctx->n_layers || expert >= ctx->n_experts) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    uint64_t w = KONT_ATOMIC_LOAD(&ctx->entries[idx], memory_order_acquire);
    const uint32_t st = kont_lazy_state(w);
    const uint32_t rank = kont_lazy_c4_rank(w);

    if (st == KONT_LAZY_HOT_RESIDENT || st == KONT_LAZY_PINNED_ACTIVE) {
        return 1;
    }
    if (st != KONT_LAZY_COLD_MMAP && st != KONT_LAZY_EXPORTED_WARM) {
        return 0; /* In-flight PREFETCHING or DRAINING: fail-closed until settled. */
    }

    /* Ensure headroom budget fits `expert_bytes`; shed C4 overclock lanes first if tight. */
    uint64_t used = lazy_used_headroom(ctx);
    if (ctx->expert_bytes > ctx->headroom_cap_bytes) return 0;
    if (used > ctx->headroom_cap_bytes - ctx->expert_bytes) {
        const uint64_t deficit = used - (ctx->headroom_cap_bytes - ctx->expert_bytes);
        (void)kont_lazy_shed_overclock(ctx, deficit);
        used = lazy_used_headroom(ctx);
        if (used > ctx->headroom_cap_bytes - ctx->expert_bytes) {
            return 0;
        }
    }

    const uint64_t ep = KONT_ATOMIC_LOAD(&ctx->epoch_clock, memory_order_acquire) & KONT_LAZY_EPOCH_MASK;
    uint64_t w_pref = kont_lazy_pack(KONT_LAZY_PREFETCHING, 0u, rank, ep);
    if (!KONT_ATOMIC_CAS_STRONG(&ctx->entries[idx], &w, w_pref,
                                memory_order_acq_rel, memory_order_acquire)) {
        return 0;
    }

    if (st == KONT_LAZY_COLD_MMAP) {
        lazy_advise_prefetch(mmap_fd, mmap_base, byte_offset, ctx->expert_bytes);
        KONT_ATOMIC_FETCH_ADD(&ctx->lazy_loads, 1ULL, memory_order_relaxed);
    } else {
        KONT_ATOMIC_FETCH_SUB(&ctx->exported_warm_slots, 1u, memory_order_acq_rel);
        KONT_ATOMIC_FETCH_ADD(&ctx->warm_rehydrates, 1ULL, memory_order_relaxed);
    }

    uint64_t w_hot = kont_lazy_pack(KONT_LAZY_HOT_RESIDENT, 0u, rank, ep);
    KONT_ATOMIC_STORE(&ctx->entries[idx], w_hot, memory_order_release);
    KONT_ATOMIC_FETCH_ADD(&ctx->hot_expert_bytes, ctx->expert_bytes, memory_order_acq_rel);
    KONT_ATOMIC_FETCH_ADD(&ctx->hot_slots, 1u, memory_order_acq_rel);
    return 1;
}

int32_t kont_lazy_pin_expert(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert) {
    if (!ctx || layer >= ctx->n_layers || expert >= ctx->n_experts) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    uint64_t w = KONT_ATOMIC_LOAD(&ctx->entries[idx], memory_order_acquire);
    for (uint32_t spin = 0u; spin < 16u; ++spin) {
        const uint32_t st   = kont_lazy_state(w);
        const uint32_t pins = kont_lazy_pins(w);
        if ((st != KONT_LAZY_HOT_RESIDENT && st != KONT_LAZY_PINNED_ACTIVE) ||
            pins >= KONT_LAZY_MAX_PINS) {
            return 0;
        }
        uint64_t nw = kont_lazy_pack(KONT_LAZY_PINNED_ACTIVE, pins + 1u,
                                     kont_lazy_c4_rank(w), kont_lazy_epoch(w));
        if (KONT_ATOMIC_CAS_STRONG(&ctx->entries[idx], &w, nw,
                                   memory_order_acq_rel, memory_order_acquire)) {
            if (pins == 0u) {
                KONT_ATOMIC_FETCH_ADD(&ctx->pinned_slots, 1u, memory_order_acq_rel);
            }
            return 1;
        }
    }
    return 0;
}

int32_t kont_lazy_unpin_expert(kont_lazy_overclock_t *ctx, uint32_t layer, uint32_t expert) {
    if (!ctx || layer >= ctx->n_layers || expert >= ctx->n_experts) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    uint64_t w = KONT_ATOMIC_LOAD(&ctx->entries[idx], memory_order_acquire);
    for (uint32_t spin = 0u; spin < 16u; ++spin) {
        const uint32_t st   = kont_lazy_state(w);
        const uint32_t pins = kont_lazy_pins(w);
        if (st != KONT_LAZY_PINNED_ACTIVE || pins == 0u) return 0;
        const uint32_t next_pins = pins - 1u;
        const uint32_t next_st   = (next_pins == 0u) ? KONT_LAZY_HOT_RESIDENT : KONT_LAZY_PINNED_ACTIVE;
        uint64_t nw = kont_lazy_pack(next_st, next_pins, kont_lazy_c4_rank(w), kont_lazy_epoch(w));
        if (KONT_ATOMIC_CAS_STRONG(&ctx->entries[idx], &w, nw,
                                   memory_order_acq_rel, memory_order_acquire)) {
            if (next_pins == 0u) {
                KONT_ATOMIC_FETCH_SUB(&ctx->pinned_slots, 1u, memory_order_acq_rel);
            }
            return 1;
        }
    }
    return 0;
}

int32_t kont_lazy_begin_drain_c4(kont_lazy_overclock_t *ctx,
                                 int32_t emergency_crit,
                                 uint32_t *out_layer,
                                 uint32_t *out_expert) {
    if (!ctx) return 0;
    const uint64_t total  = (uint64_t)ctx->n_layers * (uint64_t)ctx->n_experts;
    const uint64_t cur_ep = KONT_ATOMIC_LOAD(&ctx->epoch_clock, memory_order_acquire) & KONT_LAZY_EPOCH_MASK;

    uint64_t victim = total;
    uint32_t best_rank = 0u;
    uint64_t best_ep   = UINT64_MAX;
    uint64_t best_word = 0ULL;

    for (uint64_t i = 0ULL; i < total; ++i) {
        uint64_t w = KONT_ATOMIC_LOAD(&ctx->entries[i], memory_order_acquire);
        const uint32_t st   = kont_lazy_state(w);
        const uint32_t pins = kont_lazy_pins(w);
        const uint32_t rank = kont_lazy_c4_rank(w);
        const uint64_t ep   = kont_lazy_epoch(w);

#ifndef MUTANT_EVICT_PINNED
        if (st != KONT_LAZY_HOT_RESIDENT || pins != 0u) continue;
#else
        if (st != KONT_LAZY_HOT_RESIDENT && st != KONT_LAZY_PINNED_ACTIVE) continue;
#endif
#ifndef MUTANT_EVICT_ANCHOR_FLOOR
        if (rank == 0u) continue; /* AnchorFloor (`suffix: #t`) NEVER evicted! */
#endif
        const uint64_t cd_ep = KONT_ATOMIC_LOAD(&ctx->cooldown_epochs, memory_order_acquire);
        if (!kont_lazy_hysteresis_cooled(cur_ep, ep, cd_ep, emergency_crit)) {
            KONT_ATOMIC_FETCH_ADD(&ctx->hysteresis_skips, 1ULL, memory_order_relaxed);
            continue;
        }
        /* Highest C4 rank first (leaf child before shared parent); tie-break oldest epoch. */
        if (victim >= total || rank > best_rank || (rank == best_rank && ep < best_ep)) {
            victim    = i;
            best_rank = rank;
            best_ep   = ep;
            best_word = w;
        }
    }

    if (victim >= total) return 0;

    uint64_t exp_w = best_word;
    uint64_t nw    = kont_lazy_pack(KONT_LAZY_DRAINING, 0u, best_rank, cur_ep);
    if (!KONT_ATOMIC_CAS_STRONG(&ctx->entries[victim], &exp_w, nw,
                                memory_order_acq_rel, memory_order_acquire)) {
        return 0;
    }
    KONT_ATOMIC_FETCH_ADD(&ctx->draining_slots, 1u, memory_order_acq_rel);
    if (out_layer)  *out_layer  = (uint32_t)(victim / (uint64_t)ctx->n_experts);
    if (out_expert) *out_expert = (uint32_t)(victim % (uint64_t)ctx->n_experts);
    return 1;
}

int32_t kont_lazy_complete_drain_qsbr(kont_lazy_overclock_t *ctx,
                                      uint32_t layer, uint32_t expert,
                                      uint64_t cpu_safe_epoch,
                                      uint64_t gpu_fence_epoch,
                                      uint64_t min_parked_epoch,
                                      int32_t export_to_warm,
                                      void *mmap_base, uint64_t byte_offset) {
    if (!ctx || layer >= ctx->n_layers || expert >= ctx->n_experts) return 0;
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    uint64_t w = KONT_ATOMIC_LOAD(&ctx->entries[idx], memory_order_acquire);
    if (kont_lazy_state(w) != KONT_LAZY_DRAINING || kont_lazy_pins(w) != 0u) return 0;

    const uint64_t retire_ep = kont_lazy_epoch(w);
    if (!kont_lazy_qsbr_reclaimable(retire_ep, cpu_safe_epoch, gpu_fence_epoch, min_parked_epoch)) {
        KONT_ATOMIC_FETCH_ADD(&ctx->qsbr_deferred, 1ULL, memory_order_relaxed);
        return 0;
    }

    const uint32_t dst_st = (export_to_warm != 0) ? KONT_LAZY_EXPORTED_WARM : KONT_LAZY_COLD_MMAP;
    uint64_t nw = kont_lazy_pack(dst_st, 0u, kont_lazy_c4_rank(w), retire_ep);
    if (!KONT_ATOMIC_CAS_STRONG(&ctx->entries[idx], &w, nw,
                                memory_order_acq_rel, memory_order_acquire)) {
        return 0;
    }

    KONT_ATOMIC_FETCH_SUB(&ctx->draining_slots, 1u, memory_order_acq_rel);
    KONT_ATOMIC_FETCH_SUB(&ctx->hot_slots, 1u, memory_order_acq_rel);
    KONT_ATOMIC_FETCH_SUB(&ctx->hot_expert_bytes, ctx->expert_bytes, memory_order_acq_rel);
    if (export_to_warm != 0) {
        KONT_ATOMIC_FETCH_ADD(&ctx->exported_warm_slots, 1u, memory_order_acq_rel);
        KONT_ATOMIC_FETCH_ADD(&ctx->exports_to_warm, 1ULL, memory_order_relaxed);
    } else {
        lazy_advise_dontneed(mmap_base, byte_offset, ctx->expert_bytes);
        KONT_ATOMIC_FETCH_ADD(&ctx->dynamic_unloads, 1ULL, memory_order_relaxed);
    }
    return 1;
}

uint64_t kont_lazy_slot_word(const kont_lazy_overclock_t *ctx,
                             uint32_t layer, uint32_t expert) {
    if (!ctx || layer >= ctx->n_layers || expert >= ctx->n_experts) return 0ULL;
    const uint64_t idx = (uint64_t)layer * (uint64_t)ctx->n_experts + (uint64_t)expert;
    return KONT_ATOMIC_LOAD(&ctx->entries[idx], memory_order_acquire);
}

int64_t kont_lazy_begin_drain_c4_packed(kont_lazy_overclock_t *ctx, int32_t emergency_crit) {
    uint32_t layer = 0u, expert = 0u;
    if (!kont_lazy_begin_drain_c4(ctx, emergency_crit, &layer, &expert)) return -1LL;
    return (((int64_t)layer) << 32) | (int64_t)expert;
}

uint64_t kont_lazy_overclock_stat_field(const kont_lazy_overclock_t *ctx, uint32_t field_id) {
    kont_lazy_overclock_stats_t st;
    kont_lazy_overclock_get_stats(ctx, &st);
    switch (field_id) {
    case 0u:  return st.usable_bytes;
    case 1u:  return st.floor_bytes;
    case 2u:  return st.headroom_cap_bytes;
    case 3u:  return st.hot_expert_bytes;
    case 4u:  return st.overclock_total_bytes;
    case 5u:  return st.oc_lane_bytes[KONT_OC_AMX_PRETRANS];
    case 6u:  return st.oc_lane_bytes[KONT_OC_SPEC_TREE];
    case 7u:  return st.oc_lane_bytes[KONT_OC_COW_PREFIX];
    case 8u:  return st.oc_lane_bytes[KONT_OC_LOOKAHEAD];
    case 9u:  return st.free_headroom_bytes;
    case 10u: return (uint64_t)st.hot_slots;
    case 11u: return (uint64_t)st.pinned_slots;
    case 12u: return (uint64_t)st.draining_slots;
    case 13u: return (uint64_t)st.exported_warm_slots;
    case 14u: return st.epoch_clock;
    case 15u: return st.lazy_loads;
    case 16u: return st.warm_rehydrates;
    case 17u: return st.dynamic_unloads;
    case 18u: return st.exports_to_warm;
    case 19u: return st.hysteresis_skips;
    case 20u: return st.qsbr_deferred;
    case 21u: return st.oc_shed_events;
    case 22u: return st.oc_shed_bytes;
    case 23u: return st.advised_dontneed_bytes;
    case 24u: return st.reclaimable_mmap_bytes;
    case 25u: return st.gpu_fence_epoch;
    case 26u: return st.gpu_zero_copy_moe_bytes;
    case 27u: return st.gpu_copied_moe_bytes;
    case 28u: return st.gpu_wave_retires;
    case 29u: return (uint64_t)st.hot_pool_slots;
    case 30u: return st.hot_pool_bytes;
    case 31u: return st.hot_pool_promotions;
    case 32u: return st.hot_pool_evictions;
    case 33u: return (uint64_t)st.hot_pool_cap_slots;
    case 34u: return st.hot_pool_dispatch_hits;
    default:  return 0ULL;
    }
}

int32_t kont_lazy_compute_emergent_floor(uint64_t embed_and_head_bytes,
                                         uint64_t total_spine_bytes,
                                         uint64_t total_routed_expert_bytes,
                                         uint64_t active_scratch_bytes,
                                         uint32_t total_layers,
                                         uint32_t n_routed_experts,
                                         uint32_t rolling_window_layers,
                                         kont_physical_floor_report_t *out) {
    if (!out || total_layers == 0u) return -1;
    memset(out, 0, sizeof(*out));
    const uint64_t per_layer = (total_spine_bytes + (uint64_t)total_layers - 1ULL) / (uint64_t)total_layers;
    const uint32_t res_layers = (rolling_window_layers > 0u && rolling_window_layers < total_layers)
                                    ? rolling_window_layers : total_layers;
    const uint64_t res_spine = (res_layers == total_layers)
                                   ? total_spine_bytes
                                   : ((uint64_t)res_layers * per_layer);

    if (embed_and_head_bytes > UINT64_MAX - res_spine) return -1;
    uint64_t floor_b = embed_and_head_bytes + res_spine;
    if (floor_b > UINT64_MAX - active_scratch_bytes) return -1;
    floor_b += active_scratch_bytes;

    uint64_t per_exp = 0ULL;
    if (n_routed_experts > 0u && total_routed_expert_bytes > 0ULL) {
        const uint64_t total_slots = (uint64_t)total_layers * (uint64_t)n_routed_experts;
        if (total_slots > 0ULL) {
            per_exp = (total_routed_expert_bytes + total_slots - 1ULL) / total_slots;
        }
    }

    out->embed_and_head_bytes      = embed_and_head_bytes;
    out->per_layer_spine_bytes     = per_layer;
    out->total_spine_bytes         = total_spine_bytes;
    out->total_routed_expert_bytes = total_routed_expert_bytes;
    out->per_expert_bytes          = per_exp;
    out->active_scratch_bytes      = active_scratch_bytes;
    out->emergent_floor_bytes      = floor_b;
    out->total_layers              = total_layers;
    out->resident_spine_layers     = res_layers;
    out->n_routed_experts          = n_routed_experts;
    out->mmap_backed               = 0u;
    return 0;
}

void kont_lazy_overclock_get_stats(const kont_lazy_overclock_t *ctx,
                                   kont_lazy_overclock_stats_t *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    if (!ctx) return;
    out->usable_bytes       = ctx->usable_bytes;
    out->floor_bytes        = ctx->floor_bytes;
    out->headroom_cap_bytes = ctx->headroom_cap_bytes;
    out->hot_expert_bytes   = KONT_ATOMIC_LOAD(&ctx->hot_expert_bytes, memory_order_acquire);
    uint64_t oc_sum = 0ULL;
    for (uint32_t i = 0u; i < KONT_OC_LANE_COUNT; ++i) {
        uint64_t lb = KONT_ATOMIC_LOAD(&ctx->oc_lane_bytes[i], memory_order_acquire);
        out->oc_lane_bytes[i] = lb;
        oc_sum += lb;
    }
    out->overclock_total_bytes = oc_sum;
    const uint64_t used = out->hot_expert_bytes + oc_sum;
    out->free_headroom_bytes = (used <= ctx->headroom_cap_bytes) ? (ctx->headroom_cap_bytes - used) : 0ULL;
    out->hot_slots           = KONT_ATOMIC_LOAD(&ctx->hot_slots, memory_order_acquire);
    out->pinned_slots        = KONT_ATOMIC_LOAD(&ctx->pinned_slots, memory_order_acquire);
    out->draining_slots      = KONT_ATOMIC_LOAD(&ctx->draining_slots, memory_order_acquire);
    out->exported_warm_slots = KONT_ATOMIC_LOAD(&ctx->exported_warm_slots, memory_order_acquire);
    out->epoch_clock         = KONT_ATOMIC_LOAD(&ctx->epoch_clock, memory_order_acquire);
    out->lazy_loads          = KONT_ATOMIC_LOAD(&ctx->lazy_loads, memory_order_relaxed);
    out->warm_rehydrates     = KONT_ATOMIC_LOAD(&ctx->warm_rehydrates, memory_order_relaxed);
    out->dynamic_unloads     = KONT_ATOMIC_LOAD(&ctx->dynamic_unloads, memory_order_relaxed);
    out->exports_to_warm     = KONT_ATOMIC_LOAD(&ctx->exports_to_warm, memory_order_relaxed);
    out->hysteresis_skips    = KONT_ATOMIC_LOAD(&ctx->hysteresis_skips, memory_order_relaxed);
    out->qsbr_deferred       = KONT_ATOMIC_LOAD(&ctx->qsbr_deferred, memory_order_relaxed);
    out->oc_shed_events      = KONT_ATOMIC_LOAD(&ctx->oc_shed_events, memory_order_relaxed);
    out->oc_shed_bytes       = KONT_ATOMIC_LOAD(&ctx->oc_shed_bytes, memory_order_relaxed);
    out->advised_dontneed_bytes = KONT_ATOMIC_LOAD(&ctx->advised_dontneed_bytes, memory_order_relaxed);
    out->reclaimable_mmap_bytes = KONT_ATOMIC_LOAD(&ctx->reclaimable_mmap_bytes, memory_order_acquire);
    out->gpu_fence_epoch        = KONT_ATOMIC_LOAD(&ctx->gpu_fence_epoch, memory_order_acquire);
    out->gpu_zero_copy_moe_bytes = KONT_ATOMIC_LOAD(&ctx->gpu_zero_copy_moe_bytes, memory_order_acquire);
    out->gpu_copied_moe_bytes    = KONT_ATOMIC_LOAD(&ctx->gpu_copied_moe_bytes, memory_order_acquire);
    out->gpu_wave_retires        = KONT_ATOMIC_LOAD(&ctx->gpu_wave_retires, memory_order_relaxed);
    out->hot_pool_slots          = KONT_ATOMIC_LOAD(&ctx->hot_pool_slots, memory_order_acquire);
    out->hot_pool_bytes          = KONT_ATOMIC_LOAD(&ctx->hot_pool_bytes, memory_order_acquire);
    out->hot_pool_promotions     = KONT_ATOMIC_LOAD(&ctx->hot_pool_promotions, memory_order_relaxed);
    out->hot_pool_evictions      = KONT_ATOMIC_LOAD(&ctx->hot_pool_evictions, memory_order_relaxed);
    out->hot_pool_dispatch_hits  = KONT_ATOMIC_LOAD(&ctx->hot_pool_dispatch_hits, memory_order_relaxed);
    const uint64_t cap64 = (ctx->expert_bytes > 0ULL)
                               ? (out->oc_lane_bytes[KONT_OC_AMX_PRETRANS] / ctx->expert_bytes)
                               : 0ULL;
    const uint64_t tot64 = (uint64_t)ctx->n_layers * (uint64_t)ctx->n_experts;
    out->hot_pool_cap_slots = (uint32_t)((cap64 < tot64) ? cap64 : tot64);
}

uint64_t kont_lazy_host_safe_headroom(uint64_t usable_bytes,
                                      uint64_t floor_bytes,
                                      uint64_t host_avail_bytes,
                                      uint64_t host_reserve_bytes,
                                      uint32_t vm_pressure_level) {
    return kont_lazy_compute_host_safe_headroom(
        usable_bytes, floor_bytes, host_avail_bytes, host_reserve_bytes, vm_pressure_level);
}

int32_t kont_lazy_cluster_peer_can_accept_offload(uint64_t peer_safe_headroom,
                                                  uint32_t peer_vm_pressure,
                                                  uint64_t expert_bytes) {
    return kont_lazy_peer_can_accept_offload(peer_safe_headroom, peer_vm_pressure, expert_bytes);
}

uint64_t kont_lazy_cluster_total_safe_headroom(uint64_t local_safe_headroom,
                                               uint64_t peer_safe_headroom) {
    return kont_lazy_cluster_safe_headroom(local_safe_headroom, peer_safe_headroom);
}

int32_t kont_lazy_cluster_peer_heartbeat_fresh(uint64_t now_epoch,
                                               uint64_t peer_epoch,
                                               uint64_t max_stale_epochs) {
    return kont_lazy_peer_heartbeat_fresh(now_epoch, peer_epoch, max_stale_epochs);
}

uint64_t kont_lazy_cluster_effective_peer_safe_headroom(uint64_t peer_safe_headroom,
                                                        uint32_t peer_vm_pressure,
                                                        uint64_t now_epoch,
                                                        uint64_t peer_epoch,
                                                        uint64_t max_stale_epochs) {
    return kont_lazy_effective_peer_safe_headroom(
        peer_safe_headroom, peer_vm_pressure, now_epoch, peer_epoch, max_stale_epochs);
}

int32_t kont_lazy_cluster_slab_transfer_admissible(uint64_t slab_bytes,
                                                   uint64_t oc_amx_bytes,
                                                   uint64_t hot_pool_bytes,
                                                   uint64_t src_digest,
                                                   uint64_t dst_digest) {
    return kont_lazy_slab_transfer_admissible(
        slab_bytes, oc_amx_bytes, hot_pool_bytes, src_digest, dst_digest);
}

uint32_t kont_lazy_cluster_select_transport(uint32_t same_host_shm_ok,
                                            uint64_t shm_cost_ns,
                                            uint32_t cross_host_roi_ok,
                                            uint64_t net_cost_ns,
                                            uint64_t nvme_cost_ns) {
    return kont_lazy_select_expert_transport(
        same_host_shm_ok, shm_cost_ns, cross_host_roi_ok, net_cost_ns, nvme_cost_ns);
}

uint64_t kont_lazy_set_cooldown_epochs(kont_lazy_overclock_t *ctx, uint64_t new_cooldown) {
    if (!ctx) return 0ULL;
    const uint64_t eff = (new_cooldown > 0ULL) ? new_cooldown : 1ULL;
    KONT_ATOMIC_STORE(&ctx->cooldown_epochs, eff, memory_order_release);
    return eff;
}

uint64_t kont_lazy_get_cooldown_epochs(const kont_lazy_overclock_t *ctx) {
    if (!ctx) return 0ULL;
    return KONT_ATOMIC_LOAD(&ctx->cooldown_epochs, memory_order_acquire);
}
