/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XVIII-2 (ADR-0070): Lock-Free C11 Atomic 3-Tier Speculative Router-Lookahead
 * MoE Strata Cache & Expert-Centric Route Coalescing (`csrc/core/moe_strata_cache.c`).
 */

#include "moe_strata_cache.h"
#include "kont_internal.h"

#include <stdlib.h>
#include <string.h>

#if defined(__unix__) || defined(__APPLE__)
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>
#endif

static void strata_advise_prefetch(int mmap_fd, void *mmap_base, uint64_t off, uint64_t len) {
    if (len == 0ULL) return;
#if defined(__APPLE__)
    if (mmap_fd >= 0) {
        struct radvisory ra;
        ra.ra_offset = (off_t)off;
        ra.ra_count  = (len > (uint64_t)0x7FFFFFFFu) ? 0x7FFFFFFF : (int)len;
        (void)fcntl(mmap_fd, F_RDADVISE, &ra);
    }
#else
    (void)mmap_fd;
#endif
#if defined(__unix__) || defined(__APPLE__)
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

static void strata_advise_evict(void *mmap_base, uint64_t off, uint64_t len) {
#if defined(__unix__) || defined(__APPLE__)
    if (!mmap_base || len == 0ULL) return;
    const long psz_l = sysconf(_SC_PAGESIZE);
    if (psz_l < 4096L) return;
    const uintptr_t psz = (uintptr_t)psz_l;
    const uintptr_t raw = (uintptr_t)((uint8_t *)mmap_base + off);
    const uintptr_t lo  = (raw + psz - 1u) & ~(psz - 1u);
    const uintptr_t hi  = (raw + (uintptr_t)len) & ~(psz - 1u);
    if (hi > lo) (void)madvise((void *)lo, (size_t)(hi - lo), MADV_DONTNEED);
#else
    (void)mmap_base; (void)off; (void)len;
#endif
}

kont_moe_strata_cache_t *kont_moe_strata_create(uint32_t n_layers, uint32_t n_experts,
                                                uint64_t expert_bytes,
                                                uint64_t hot_cap_bytes,
                                                uint64_t warm_cap_bytes) {
    if (n_layers == 0u || n_experts == 0u || expert_bytes == 0ULL) return NULL;
    const uint64_t total = (uint64_t)n_layers * (uint64_t)n_experts;
    if (total > (uint64_t)1048576u) return NULL;

    kont_moe_strata_cache_t *c = (kont_moe_strata_cache_t *)calloc(1, sizeof(*c));
    if (!c) return NULL;
    c->entries = (_Atomic uint64_t *)calloc((size_t)total, sizeof(_Atomic uint64_t));
    if (!c->entries) {
        free(c);
        return NULL;
    }
    c->n_layers       = n_layers;
    c->n_experts      = n_experts;
    c->expert_bytes   = expert_bytes;
    c->hot_cap_bytes  = hot_cap_bytes;
    c->warm_cap_bytes = warm_cap_bytes;
    c->hot_cap_slots  = (uint32_t)(hot_cap_bytes / expert_bytes);
    c->warm_cap_slots = (uint32_t)(warm_cap_bytes / expert_bytes);
    for (uint64_t i = 0ULL; i < total; ++i) {
        atomic_init(&c->entries[i], kont_strata_pack(KONT_STRATA_COLD_NVME, 0u, 0ULL));
    }
    atomic_init(&c->hot_count, 0u);
    atomic_init(&c->warm_count, 0u);
    atomic_init(&c->pinned_hot, 0u);
    atomic_init(&c->epoch_clock, 1ULL);
    atomic_init(&c->lookahead_pins, 0ULL);
    atomic_init(&c->lookahead_cold_prefetched, 0ULL);
    atomic_init(&c->lookahead_hits, 0ULL);
    atomic_init(&c->reactive_cold_stalls, 0ULL);
    atomic_init(&c->evictions_hot_to_warm, 0ULL);
    atomic_init(&c->evictions_to_cold, 0ULL);
    atomic_init(&c->cas_retries, 0ULL);
    atomic_init(&c->coalesced_waves, 0ULL);
    atomic_init(&c->coalesced_token_expert_pairs, 0ULL);
    atomic_init(&c->coalesced_unique_experts, 0ULL);
    atomic_init(&c->min_parked_epoch, KONT_STRATA_NO_PARKED_EPOCH);
    atomic_init(&c->reclaim_skipped_parked, 0ULL);
    return c;
}

void kont_moe_strata_destroy(kont_moe_strata_cache_t *c) {
    if (!c) return;
    free(c->entries);
    free(c);
}

/* Try to evict ONE strictly unpinned (pins == 0) HOT expert with oldest epoch.
 * Upholds Lean Theorem 2 (Use-After-Evict Impossibility): NEVER touches `pins > 0`. */
static int strata_evict_one_unpinned_hot(kont_moe_strata_cache_t *c, uint64_t skip_idx) {
    const uint64_t total = (uint64_t)c->n_layers * (uint64_t)c->n_experts;
    const uint64_t min_pk = atomic_load_explicit(&c->min_parked_epoch, memory_order_acquire);
    uint64_t victim = total;
    uint64_t best_ep = UINT64_MAX;
    uint64_t victim_word = 0ULL;

    for (uint64_t i = 0ULL; i < total; ++i) {
        if (i == skip_idx) continue;
        uint64_t w = atomic_load_explicit(&c->entries[i], memory_order_acquire);
        if (kont_strata_tier(w) == KONT_STRATA_HOT_VRAM && kont_strata_pins(w) == 0u) {
            uint64_t ep = kont_strata_epoch(w);
            if (ep >= min_pk) {
                atomic_fetch_add_explicit(&c->reclaim_skipped_parked, 1ULL, memory_order_relaxed);
                continue;
            }
            if (victim >= total || ep < best_ep) {
                best_ep = ep;
                victim = i;
                victim_word = w;
            }
        }
    }
    if (victim >= total) return 0;

    /* Reserve a Warm slot if below warm_cap_slots, otherwise drop directly to Cold-NVMe. */
    uint32_t cur_warm = atomic_load_explicit(&c->warm_count, memory_order_acquire);
    int to_warm = 0;
    while (cur_warm < c->warm_cap_slots) {
        if (atomic_compare_exchange_weak_explicit(&c->warm_count, &cur_warm, cur_warm + 1u,
                                                  memory_order_acq_rel, memory_order_acquire)) {
            to_warm = 1;
            break;
        }
        atomic_fetch_add_explicit(&c->cas_retries, 1ULL, memory_order_relaxed);
    }

    const uint32_t dst_tier = to_warm ? KONT_STRATA_WARM_RAM : KONT_STRATA_COLD_NVME;
    const uint64_t next_word = kont_strata_pack(dst_tier, 0u, kont_strata_epoch(victim_word));
    uint64_t exp_word = victim_word;
    if (atomic_compare_exchange_strong_explicit(&c->entries[victim], &exp_word, next_word,
                                                memory_order_acq_rel, memory_order_acquire)) {
        atomic_fetch_sub_explicit(&c->hot_count, 1u, memory_order_acq_rel);
        if (to_warm) atomic_fetch_add_explicit(&c->evictions_hot_to_warm, 1ULL, memory_order_relaxed);
        else         atomic_fetch_add_explicit(&c->evictions_to_cold, 1ULL, memory_order_relaxed);
        return 1;
    }
    /* CAS lost (concurrently pinned!) -> roll back reserved warm slot; zero use-after-evict! */
    if (to_warm) atomic_fetch_sub_explicit(&c->warm_count, 1u, memory_order_acq_rel);
    atomic_fetch_add_explicit(&c->cas_retries, 1ULL, memory_order_relaxed);
    return 0;
}

static int strata_try_reserve_hot_slot(kont_moe_strata_cache_t *c, uint64_t skip_idx) {
    if (c->hot_cap_slots == 0u) return 0;
    for (uint32_t attempt = 0u; attempt < 8u; ++attempt) {
        uint32_t cur_hot = atomic_load_explicit(&c->hot_count, memory_order_acquire);
        while (cur_hot < c->hot_cap_slots) {
            if (atomic_compare_exchange_weak_explicit(&c->hot_count, &cur_hot, cur_hot + 1u,
                                                      memory_order_acq_rel, memory_order_acquire)) {
                return 1;
            }
            atomic_fetch_add_explicit(&c->cas_retries, 1ULL, memory_order_relaxed);
        }
        if (!strata_evict_one_unpinned_hot(c, skip_idx)) return 0;
    }
    return 0;
}

uint32_t kont_moe_strata_pin_lookahead(kont_moe_strata_cache_t *c,
                                       uint32_t layer,
                                       const uint32_t *expert_ids,
                                       uint32_t n_ids,
                                       int mmap_fd,
                                       void *mmap_base,
                                       const uint64_t *expert_offsets) {
    if (!c || !expert_ids || n_ids == 0u || layer >= c->n_layers) return 0u;
    const uint64_t ep = atomic_fetch_add_explicit(&c->epoch_clock, 1ULL, memory_order_relaxed) & KONT_STRATA_EPOCH_MASK;
    uint32_t pinned_ok = 0u;

    for (uint32_t k = 0u; k < n_ids; ++k) {
        const uint32_t e = expert_ids[k];
        if (e >= c->n_experts) continue;
        const uint64_t idx = (uint64_t)layer * (uint64_t)c->n_experts + (uint64_t)e;

        for (uint32_t spin = 0u; spin < 16u; ++spin) {
            uint64_t w = atomic_load_explicit(&c->entries[idx], memory_order_acquire);
            const uint32_t tier = kont_strata_tier(w);
            const uint32_t pins = kont_strata_pins(w);
            if (pins >= 0x3FFEu) break;

            if (tier == KONT_STRATA_HOT_VRAM) {
                uint64_t nw = kont_strata_pack(KONT_STRATA_HOT_VRAM, pins + 1u, ep);
                if (atomic_compare_exchange_weak_explicit(&c->entries[idx], &w, nw,
                                                          memory_order_acq_rel, memory_order_acquire)) {
                    if (pins == 0u) atomic_fetch_add_explicit(&c->pinned_hot, 1u, memory_order_acq_rel);
                    atomic_fetch_add_explicit(&c->lookahead_pins, 1ULL, memory_order_relaxed);
                    pinned_ok++;
                    break;
                }
                atomic_fetch_add_explicit(&c->cas_retries, 1ULL, memory_order_relaxed);
                continue;
            }

            /* Promote Cold/Warm -> Hot under strict hot_cap_slots budget. */
            if (!strata_try_reserve_hot_slot(c, idx)) break;
            uint64_t nw = kont_strata_pack(KONT_STRATA_HOT_VRAM, 1u, ep);
            if (atomic_compare_exchange_strong_explicit(&c->entries[idx], &w, nw,
                                                        memory_order_acq_rel, memory_order_acquire)) {
                if (tier == KONT_STRATA_WARM_RAM) {
                    atomic_fetch_sub_explicit(&c->warm_count, 1u, memory_order_acq_rel);
                } else {
                    atomic_fetch_add_explicit(&c->lookahead_cold_prefetched, 1ULL, memory_order_relaxed);
                    if (expert_offsets) {
                        strata_advise_prefetch(mmap_fd, mmap_base, expert_offsets[e], c->expert_bytes);
                    }
                }
                atomic_fetch_add_explicit(&c->pinned_hot, 1u, memory_order_acq_rel);
                atomic_fetch_add_explicit(&c->lookahead_pins, 1ULL, memory_order_relaxed);
                pinned_ok++;
                break;
            }
            /* CAS lost: roll back reserved hot slot and retry cleanly. */
            atomic_fetch_sub_explicit(&c->hot_count, 1u, memory_order_acq_rel);
            atomic_fetch_add_explicit(&c->cas_retries, 1ULL, memory_order_relaxed);
        }
    }
    return pinned_ok;
}

void kont_moe_strata_record_wave_access(kont_moe_strata_cache_t *c,
                                        uint32_t layer,
                                        const uint32_t *active_experts,
                                        uint32_t n_active,
                                        uint32_t *out_lookahead_hits,
                                        uint32_t *out_cold_stalls) {
    uint32_t hits = 0u, stalls = 0u;
    if (c && active_experts && layer < c->n_layers) {
        for (uint32_t i = 0u; i < n_active; ++i) {
            const uint32_t e = active_experts[i];
            if (e >= c->n_experts) continue;
            const uint64_t idx = (uint64_t)layer * (uint64_t)c->n_experts + (uint64_t)e;
            uint64_t w = atomic_load_explicit(&c->entries[idx], memory_order_acquire);
            if (kont_strata_tier(w) == KONT_STRATA_HOT_VRAM) hits++;
            else stalls++;
        }
        atomic_fetch_add_explicit(&c->lookahead_hits, (uint64_t)hits, memory_order_relaxed);
        atomic_fetch_add_explicit(&c->reactive_cold_stalls, (uint64_t)stalls, memory_order_relaxed);
    }
    if (out_lookahead_hits) *out_lookahead_hits = hits;
    if (out_cold_stalls)    *out_cold_stalls    = stalls;
}

void kont_moe_strata_unpin_lookahead(kont_moe_strata_cache_t *c,
                                     uint32_t layer,
                                     const uint32_t *expert_ids,
                                     uint32_t n_ids) {
    if (!c || !expert_ids || layer >= c->n_layers) return;
    for (uint32_t k = 0u; k < n_ids; ++k) {
        const uint32_t e = expert_ids[k];
        if (e >= c->n_experts) continue;
        const uint64_t idx = (uint64_t)layer * (uint64_t)c->n_experts + (uint64_t)e;
        uint64_t w = atomic_load_explicit(&c->entries[idx], memory_order_acquire);
        while (kont_strata_pins(w) > 0u) {
            const uint32_t np = kont_strata_pins(w) - 1u;
            const uint64_t nw = kont_strata_pack(kont_strata_tier(w), np, kont_strata_epoch(w));
            if (atomic_compare_exchange_weak_explicit(&c->entries[idx], &w, nw,
                                                      memory_order_acq_rel, memory_order_acquire)) {
                if (np == 0u) atomic_fetch_sub_explicit(&c->pinned_hot, 1u, memory_order_acq_rel);
                break;
            }
            atomic_fetch_add_explicit(&c->cas_retries, 1ULL, memory_order_relaxed);
        }
    }
}

void kont_moe_strata_set_min_parked_epoch(kont_moe_strata_cache_t *c,
                                          uint64_t min_parked_epoch) {
    if (!c) return;
    atomic_store_explicit(&c->min_parked_epoch, min_parked_epoch, memory_order_release);
}

uint64_t kont_moe_strata_reclaim_skipped_parked(const kont_moe_strata_cache_t *c) {
    if (!c) return 0ULL;
    return atomic_load_explicit(&c->reclaim_skipped_parked, memory_order_acquire);
}

uint32_t kont_moe_strata_reclaim_unpinned_tri(kont_moe_strata_cache_t *c,
                                              void *mmap_base,
                                              const uint64_t *layer_expert_offsets,
                                              uint64_t min_parked_epoch) {
    if (!c) return 0u;
    const uint64_t total = (uint64_t)c->n_layers * (uint64_t)c->n_experts;
    uint32_t reclaimed = 0u;
    for (uint64_t i = 0ULL; i < total; ++i) {
        uint64_t w = atomic_load_explicit(&c->entries[i], memory_order_acquire);
        const uint32_t tier = kont_strata_tier(w);
        if (tier == KONT_STRATA_COLD_NVME || kont_strata_pins(w) > 0u) continue;
        const uint64_t ep = kont_strata_epoch(w);
        if (!(min_parked_epoch > ep)) {
            atomic_fetch_add_explicit(&c->reclaim_skipped_parked, 1ULL, memory_order_relaxed);
            continue;
        }
        const uint64_t nw = kont_strata_pack(KONT_STRATA_COLD_NVME, 0u, ep);
        if (atomic_compare_exchange_strong_explicit(&c->entries[i], &w, nw,
                                                    memory_order_acq_rel, memory_order_acquire)) {
            if (tier == KONT_STRATA_HOT_VRAM) atomic_fetch_sub_explicit(&c->hot_count, 1u, memory_order_acq_rel);
            else                              atomic_fetch_sub_explicit(&c->warm_count, 1u, memory_order_acq_rel);
            atomic_fetch_add_explicit(&c->evictions_to_cold, 1ULL, memory_order_relaxed);
            if (mmap_base && layer_expert_offsets) {
                strata_advise_evict(mmap_base, layer_expert_offsets[i], c->expert_bytes);
            }
            reclaimed++;
        }
    }
    return reclaimed;
}

uint32_t kont_moe_strata_reclaim_unpinned(kont_moe_strata_cache_t *c,
                                          void *mmap_base,
                                          const uint64_t *layer_expert_offsets) {
    if (!c) return 0u;
    const uint64_t min_pk = atomic_load_explicit(&c->min_parked_epoch, memory_order_acquire);
    return kont_moe_strata_reclaim_unpinned_tri(c, mmap_base, layer_expert_offsets, min_pk);
}

uint32_t kont_moe_strata_coalesce_routes(kont_moe_strata_cache_t *c,
                                         const uint32_t *top_ids,
                                         uint32_t B, uint32_t top_k, uint32_t n_experts,
                                         uint32_t *out_unique_experts,
                                         uint32_t *out_expert_offsets,
                                         uint32_t *out_sorted_tok,
                                         uint32_t *out_sorted_k) {
    if (!top_ids || B == 0u || top_k == 0u || n_experts == 0u ||
        !out_unique_experts || !out_expert_offsets || !out_sorted_tok || !out_sorted_k) {
        return 0u;
    }
    uint32_t *counts = (uint32_t *)calloc((size_t)n_experts, sizeof(uint32_t));
    uint32_t *e_to_u = (uint32_t *)malloc((size_t)n_experts * sizeof(uint32_t));
    if (!counts || !e_to_u) {
        free(counts);
        free(e_to_u);
        return 0u;
    }
    const uint32_t pairs = B * top_k;
    for (uint32_t i = 0u; i < pairs; ++i) {
        uint32_t e = top_ids[i];
        if (e < n_experts) counts[e]++;
    }
    uint32_t U = 0u;
    uint32_t run = 0u;
    for (uint32_t e = 0u; e < n_experts; ++e) {
        if (counts[e] > 0u) {
            e_to_u[e] = U;
            out_unique_experts[U] = e;
            out_expert_offsets[U] = run;
            run += counts[e];
            U++;
        } else {
            e_to_u[e] = UINT32_MAX;
        }
    }
    out_expert_offsets[U] = run;

    uint32_t *cursor = (uint32_t *)malloc(((size_t)U + 1u) * sizeof(uint32_t));
    if (!cursor) {
        free(counts);
        free(e_to_u);
        return 0u;
    }
    memcpy(cursor, out_expert_offsets, (size_t)U * sizeof(uint32_t));
    /* Ascending (b, k) pass guarantees canonical ascending token_idx order per expert! */
    for (uint32_t b = 0u; b < B; ++b) {
        for (uint32_t k = 0u; k < top_k; ++k) {
            uint32_t e = top_ids[(size_t)b * top_k + k];
            if (e < n_experts && e_to_u[e] < U) {
                uint32_t pos = cursor[e_to_u[e]]++;
                out_sorted_tok[pos] = b;
                out_sorted_k[pos]   = k;
            }
        }
    }
    free(cursor);
    free(counts);
    free(e_to_u);

    if (c && U > 0u) {
        atomic_fetch_add_explicit(&c->coalesced_waves, 1ULL, memory_order_relaxed);
        atomic_fetch_add_explicit(&c->coalesced_token_expert_pairs, (uint64_t)run, memory_order_relaxed);
        atomic_fetch_add_explicit(&c->coalesced_unique_experts, (uint64_t)U, memory_order_relaxed);
    }
    return U;
}

void kont_moe_strata_get_stats(const kont_moe_strata_cache_t *c,
                               kont_moe_strata_stats_t *out) {
    if (!c || !out) return;
    out->lookahead_pins               = atomic_load_explicit(&c->lookahead_pins, memory_order_acquire);
    out->lookahead_cold_prefetched    = atomic_load_explicit(&c->lookahead_cold_prefetched, memory_order_acquire);
    out->lookahead_hits               = atomic_load_explicit(&c->lookahead_hits, memory_order_acquire);
    out->reactive_cold_stalls         = atomic_load_explicit(&c->reactive_cold_stalls, memory_order_acquire);
    out->evictions_hot_to_warm        = atomic_load_explicit(&c->evictions_hot_to_warm, memory_order_acquire);
    out->evictions_to_cold            = atomic_load_explicit(&c->evictions_to_cold, memory_order_acquire);
    out->cas_retries                  = atomic_load_explicit(&c->cas_retries, memory_order_acquire);
    out->coalesced_waves              = atomic_load_explicit(&c->coalesced_waves, memory_order_acquire);
    out->coalesced_token_expert_pairs = atomic_load_explicit(&c->coalesced_token_expert_pairs, memory_order_acquire);
    out->coalesced_unique_experts     = atomic_load_explicit(&c->coalesced_unique_experts, memory_order_acquire);
    out->hot_count                    = atomic_load_explicit(&c->hot_count, memory_order_acquire);
    out->warm_count                   = atomic_load_explicit(&c->warm_count, memory_order_acquire);
    out->pinned_hot                   = atomic_load_explicit(&c->pinned_hot, memory_order_acquire);
    out->hot_bytes                    = (uint64_t)out->hot_count  * c->expert_bytes;
    out->warm_bytes                   = (uint64_t)out->warm_count * c->expert_bytes;
}

int32_t kont_model_attach_moe_strata(struct kont_model *m, uint64_t expert_bytes,
                                     uint64_t hot_cap_bytes, uint64_t warm_cap_bytes) {
    if (!m || m->n_layers == 0u || m->n_routed_experts == 0u || expert_bytes == 0ULL) return 0;
    kont_moe_strata_destroy(m->moe_strata);
    m->moe_strata = kont_moe_strata_create(m->n_layers, m->n_routed_experts,
                                           expert_bytes, hot_cap_bytes, warm_cap_bytes);
    return m->moe_strata ? 1 : 0;
}

uint32_t kont_model_moe_strata_pin_lookahead(struct kont_model *m, uint32_t layer,
                                             const uint32_t *expert_ids, uint32_t n_ids) {
    if (!m || !m->moe_strata) return 0u;
    return kont_moe_strata_pin_lookahead(m->moe_strata, layer, expert_ids, n_ids, -1, m->mmap_base, NULL);
}

void kont_model_moe_strata_unpin_lookahead(struct kont_model *m, uint32_t layer,
                                           const uint32_t *expert_ids, uint32_t n_ids) {
    if (!m || !m->moe_strata) return;
    kont_moe_strata_unpin_lookahead(m->moe_strata, layer, expert_ids, n_ids);
}

uint32_t kont_model_moe_strata_reclaim(struct kont_model *m) {
    if (!m || !m->moe_strata) return 0u;
    return kont_moe_strata_reclaim_unpinned(m->moe_strata, m->mmap_base, NULL);
}

uint32_t kont_model_moe_strata_reclaim_tri(struct kont_model *m, uint64_t min_parked_epoch) {
    if (!m || !m->moe_strata) return 0u;
    return kont_moe_strata_reclaim_unpinned_tri(m->moe_strata, m->mmap_base, NULL, min_parked_epoch);
}

void kont_model_moe_strata_set_min_parked_epoch(struct kont_model *m, uint64_t min_parked_epoch) {
    if (!m || !m->moe_strata) return;
    kont_moe_strata_set_min_parked_epoch(m->moe_strata, min_parked_epoch);
}

uint64_t kont_model_moe_strata_reclaim_skipped_parked(const struct kont_model *m) {
    if (!m || !m->moe_strata) return 0ULL;
    return kont_moe_strata_reclaim_skipped_parked(m->moe_strata);
}

int32_t kont_model_moe_strata_get_stats(const struct kont_model *m, kont_moe_strata_stats_t *out) {
    if (!m || !m->moe_strata || !out) return 0;
    kont_moe_strata_get_stats(m->moe_strata, out);
    return 1;
}

int32_t kont_model_moe_strata_stats_flat(const struct kont_model *m, uint64_t *out_u64_15) {
    if (!m || !m->moe_strata || !out_u64_15) return 0;
    kont_moe_strata_stats_t st;
    kont_moe_strata_get_stats(m->moe_strata, &st);
    out_u64_15[0]  = st.lookahead_pins;
    out_u64_15[1]  = st.lookahead_cold_prefetched;
    out_u64_15[2]  = st.lookahead_hits;
    out_u64_15[3]  = st.reactive_cold_stalls;
    out_u64_15[4]  = st.evictions_hot_to_warm;
    out_u64_15[5]  = st.evictions_to_cold;
    out_u64_15[6]  = st.cas_retries;
    out_u64_15[7]  = st.coalesced_waves;
    out_u64_15[8]  = st.coalesced_token_expert_pairs;
    out_u64_15[9]  = st.coalesced_unique_experts;
    out_u64_15[10] = (uint64_t)st.hot_count;
    out_u64_15[11] = (uint64_t)st.warm_count;
    out_u64_15[12] = (uint64_t)st.pinned_hot;
    out_u64_15[13] = st.hot_bytes;
    out_u64_15[14] = st.warm_bytes;
    return 1;
}
