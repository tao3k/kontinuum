/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Off-heap C11 atomic COW KV/MLA/SSM slab arena, sequence fork handles,
 * lock-free acquire/release SPSC Host<->GPU command ring buffer, and
 * arbitrary-size (128k-256k) XGrammar-aligned vocab bitset masking.
 */

#include "kont_internal.h"

#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#if defined(__APPLE__) || defined(__linux__)
#include <sys/mman.h>
#ifndef MAP_ANON
#define MAP_ANON MAP_ANONYMOUS
#endif
#endif

/* =========================================================================
 * 1. Off-Heap Linear KV/MLA/SSM Slab Arena (SMP-Safe C11 Atomic Refcounts)
 * ========================================================================= */

kont_arena_t *kont_arena_create(uint32_t max_blocks, uint32_t bytes_per_block) {
    if (max_blocks == 0 || bytes_per_block == 0) return NULL;
    kont_arena_t *a = (kont_arena_t *)calloc(1, sizeof(kont_arena_t));
    if (!a) return NULL;
    a->max_blocks = max_blocks;
    a->bytes_per_block = bytes_per_block;
    atomic_init(&a->live_blocks, 0);
    atomic_init(&a->peak_live_blocks, 0);
    atomic_init(&a->scan_cursor, 0);
    atomic_init(&a->cow_copy_blocks, 0);
    atomic_init(&a->cow_copy_bytes, 0);
    atomic_init(&a->dram_live_blocks, 0);
    atomic_init(&a->offloaded_blocks, 0);
    atomic_init(&a->restored_blocks, 0);
    atomic_init(&a->live_prefix_segs, 0);
    a->meta = (kont_slab_meta_t *)calloc(max_blocks, sizeof(kont_slab_meta_t));
    if (!a->meta) {
        free(a);
        return NULL;
    }
    void *mem = NULL;
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz < KONT_CACHELINE) page_sz = KONT_CACHELINE;
    size_t raw_bytes = (size_t)max_blocks * (size_t)bytes_per_block;
    size_t alloc_bytes = (raw_bytes + page_sz - 1u) & ~(page_sz - 1u);
    if (alloc_bytes == 0) alloc_bytes = page_sz;
#if defined(__APPLE__) || defined(__linux__)
    /* Lazy demand-zero anonymous mapping: unallocated slabs consume 0 physical RAM
     * until touched, and released large slabs can return pages via MADV_FREE. */
    mem = mmap(NULL, alloc_bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (mem != MAP_FAILED) {
        a->slab_mem_is_mmap = 1u;
    } else {
        mem = NULL;
    }
#endif
    if (!mem) {
        if (posix_memalign(&mem, page_sz, alloc_bytes) != 0 || !mem) {
            free(a->meta);
            free(a);
            return NULL;
        }
        memset(mem, 0, alloc_bytes);
        a->slab_mem_is_mmap = 0u;
    }
    a->slab_alloc_bytes = alloc_bytes;
    a->slab_mem = (uint8_t *)mem;
    for (uint32_t i = 0; i < max_blocks; ++i) {
        atomic_init(&a->meta[i].refcount, 0);
        atomic_init(&a->meta[i].tier, KONT_TIER_HBM);
        atomic_init(&a->meta[i].state_kind, KONT_STATE_PAGED_KV);
        a->meta[i].slot_index = i;
        atomic_init(&a->meta[i].gen, 1ULL);
        atomic_init(&a->meta[i].dram_slot, -1);
    }
    kont_arena_dram_init(a);
    return a;
}

int32_t kont_arena_attach_ssm_pool(kont_arena_t *arena, uint32_t max_ssm_slots, uint32_t ssm_slot_bytes) {
    if (!arena || max_ssm_slots == 0u || ssm_slot_bytes == 0u) return -1;
    if (arena->ssm_pool) {
        if (kont_arena_live_blocks(arena->ssm_pool) > 0u) return -1;
        kont_arena_destroy(arena->ssm_pool);
        arena->ssm_pool = NULL;
    }
    arena->ssm_pool = kont_arena_create(max_ssm_slots, ssm_slot_bytes);
    return arena->ssm_pool ? 0 : -1;
}

uint32_t kont_arena_ssm_live_slots(const kont_arena_t *arena) {
    if (!arena || !arena->ssm_pool) return 0u;
    return kont_arena_live_blocks(arena->ssm_pool);
}

uint32_t kont_arena_ssm_capacity(const kont_arena_t *arena) {
    if (!arena || !arena->ssm_pool) return 0u;
    return arena->ssm_pool->max_blocks;
}

uint32_t kont_arena_high_water_live_index(const kont_arena_t *arena) {
    if (!arena || !arena->meta) return 0u;
    for (uint32_t i = arena->max_blocks; i > 0u; --i) {
        if (atomic_load_explicit(&arena->meta[i - 1u].refcount, memory_order_acquire) > 0u) {
            return i;
        }
    }
    return 0u;
}

void kont_arena_destroy(kont_arena_t *arena) {
    if (!arena) return;
    if (arena->ssm_pool) {
        kont_arena_destroy(arena->ssm_pool);
        arena->ssm_pool = NULL;
    }
    kont_arena_dram_destroy(arena);
#if defined(__APPLE__) || defined(__linux__)
    if (arena->slab_mem_is_mmap && arena->slab_mem && arena->slab_alloc_bytes > 0u) {
        munmap(arena->slab_mem, arena->slab_alloc_bytes);
    } else
#endif
    {
        free(arena->slab_mem);
    }
    free(arena->meta);
    free(arena);
}

int32_t kont_slab_alloc(kont_arena_t *arena) {
    if (!arena) return -1;
    uint32_t n = arena->max_blocks;
    /* Pack large slabs (>= 16 MiB, e.g. decoupled SSM slots) at lowest indices so GPU
     * prefix buffer binding only wires active slots instead of the entire virtual pool. */
    uint32_t start = (arena->bytes_per_block >= (16u * 1024u * 1024u))
        ? 0u
        : atomic_fetch_add_explicit(&arena->scan_cursor, 1, memory_order_relaxed);
    for (uint32_t probe = 0; probe < n; ++probe) {
        uint32_t idx = (start + probe) % n;
        uint32_t expected = 0;
        if (atomic_compare_exchange_strong_explicit(
                &arena->meta[idx].refcount, &expected, 1,
                memory_order_acq_rel, memory_order_relaxed)) {
            atomic_fetch_add_explicit(&arena->meta[idx].gen, 1ULL, memory_order_acq_rel);
            atomic_store_explicit(&arena->meta[idx].dram_slot, -1, memory_order_release);
            atomic_store_explicit(&arena->meta[idx].tier, KONT_TIER_HBM, memory_order_release);
            atomic_store_explicit(&arena->meta[idx].state_kind, KONT_STATE_PAGED_KV, memory_order_release);
            uint32_t cur = atomic_fetch_add_explicit(&arena->live_blocks, 1, memory_order_acq_rel) + 1u;
            uint32_t peak = atomic_load_explicit(&arena->peak_live_blocks, memory_order_relaxed);
            while (cur > peak &&
                   !atomic_compare_exchange_weak_explicit(
                       &arena->peak_live_blocks, &peak, cur,
                       memory_order_relaxed, memory_order_relaxed)) {
            }
            return (int32_t)idx;
        }
    }
    return -1;
}

int32_t kont_slab_retain(kont_arena_t *arena, int32_t block_id) {
    if (!arena || block_id < 0 || (uint32_t)block_id >= arena->max_blocks) return -1;
    uint32_t prev = atomic_fetch_add_explicit(
        &arena->meta[block_id].refcount, 1, memory_order_acq_rel);
    return (int32_t)(prev + 1);
}

int32_t kont_slab_retain_if_live_gen(kont_arena_t *arena, int32_t block_id, uint64_t expected_gen) {
    if (!arena || block_id < 0 || (uint32_t)block_id >= arena->max_blocks) return 0;
    if (atomic_load_explicit(&arena->meta[block_id].gen, memory_order_seq_cst) != expected_gen) {
        return 0;
    }
    uint32_t rc = atomic_load_explicit(&arena->meta[block_id].refcount, memory_order_acquire);
    while (rc > 0u) {
        if (atomic_compare_exchange_weak_explicit(
                &arena->meta[block_id].refcount, &rc, rc + 1u,
                memory_order_seq_cst, memory_order_acquire)) {
            if (atomic_load_explicit(&arena->meta[block_id].gen, memory_order_seq_cst) == expected_gen) {
                return 1;
            }
            kont_slab_release(arena, block_id);
            return 0;
        }
    }
    return 0;
}

int32_t kont_slab_release(kont_arena_t *arena, int32_t block_id) {
    if (!arena || block_id < 0 || (uint32_t)block_id >= arena->max_blocks) return -1;
    uint32_t rc = atomic_load_explicit(&arena->meta[block_id].refcount, memory_order_acquire);
    while (rc > 0u) {
        if (rc == 1u) {
            /* Bump monotone generation BEFORE refcount hits 0 (Quint Spec #21 & Lean Thm 69). */
            atomic_fetch_add_explicit(&arena->meta[block_id].gen, 1ULL, memory_order_seq_cst);
#if defined(__APPLE__) || defined(__linux__)
            /* Race-free physical page release while refcount == 1 (sole owner after gen bump). */
            if (arena->slab_mem_is_mmap && arena->bytes_per_block >= (16u * 1024u * 1024u) &&
                atomic_load_explicit(&arena->meta[block_id].refcount, memory_order_seq_cst) == 1u) {
                size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
                if (page_sz >= 4096u) {
                    uintptr_t lo = (uintptr_t)(arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block);
                    uintptr_t hi = lo + (size_t)arena->bytes_per_block;
                    uintptr_t p_lo = (lo + page_sz - 1u) & ~(page_sz - 1u);
                    uintptr_t p_hi = hi & ~(page_sz - 1u);
                    if (p_hi > p_lo) {
#if defined(__APPLE__) && defined(MADV_FREE_REUSABLE)
                        (void)madvise((void *)p_lo, (size_t)(p_hi - p_lo), MADV_FREE_REUSABLE);
#elif defined(__APPLE__)
                        (void)madvise((void *)p_lo, (size_t)(p_hi - p_lo), MADV_FREE);
#else
                        (void)madvise((void *)p_lo, (size_t)(p_hi - p_lo), MADV_DONTNEED);
#endif
                    }
                }
            }
#endif
        }
        if (atomic_compare_exchange_weak_explicit(
                &arena->meta[block_id].refcount, &rc, rc - 1u,
                memory_order_seq_cst, memory_order_acquire)) {
            if (rc == 1u) {
                atomic_fetch_sub_explicit(&arena->live_blocks, 1u, memory_order_acq_rel);
                kont_arena_clear_hbm_dram_link(arena, block_id);
            }
            return (int32_t)(rc - 1u);
        }
    }
    return -1;
}

int32_t kont_slab_set_tier(kont_arena_t *arena, int32_t block_id, int32_t tier) {
    if (!arena || block_id < 0 || (uint32_t)block_id >= arena->max_blocks) return -1;
    atomic_store_explicit(&arena->meta[block_id].tier, tier, memory_order_release);
    return tier;
}

int32_t kont_slab_get_tier(kont_arena_t *arena, int32_t block_id) {
    if (!arena || block_id < 0 || (uint32_t)block_id >= arena->max_blocks) return -1;
    return atomic_load_explicit(&arena->meta[block_id].tier, memory_order_acquire);
}

int32_t kont_slab_set_state_kind(kont_arena_t *arena, int32_t block_id, int32_t state_kind) {
    if (!arena || block_id < 0 || (uint32_t)block_id >= arena->max_blocks) return -1;
    atomic_store_explicit(&arena->meta[block_id].state_kind, state_kind, memory_order_release);
    return state_kind;
}

int32_t kont_slab_get_state_kind(kont_arena_t *arena, int32_t block_id) {
    if (!arena || block_id < 0 || (uint32_t)block_id >= arena->max_blocks) return -1;
    return atomic_load_explicit(&arena->meta[block_id].state_kind, memory_order_acquire);
}

uint32_t kont_slab_refcount(kont_arena_t *arena, int32_t block_id) {
    if (!arena || block_id < 0 || (uint32_t)block_id >= arena->max_blocks) return 0;
    return atomic_load_explicit(&arena->meta[block_id].refcount, memory_order_acquire);
}

uint32_t kont_arena_live_blocks(kont_arena_t *arena) {
    if (!arena) return 0;
    return atomic_load_explicit(&arena->live_blocks, memory_order_acquire);
}

uint32_t kont_arena_peak_live_blocks(kont_arena_t *arena) {
    if (!arena) return 0;
    return atomic_load_explicit(&arena->peak_live_blocks, memory_order_acquire);
}

uint64_t kont_arena_cow_copy_blocks(kont_arena_t *arena) {
    if (!arena) return 0;
    return atomic_load_explicit(&arena->cow_copy_blocks, memory_order_acquire);
}

uint64_t kont_arena_cow_copy_bytes(kont_arena_t *arena) {
    if (!arena) return 0;
    return atomic_load_explicit(&arena->cow_copy_bytes, memory_order_acquire);
}

void kont_arena_reset_stats(kont_arena_t *arena) {
    if (!arena) return;
    uint32_t cur = atomic_load_explicit(&arena->live_blocks, memory_order_acquire);
    atomic_store_explicit(&arena->peak_live_blocks, cur, memory_order_release);
    atomic_store_explicit(&arena->cow_copy_blocks, 0, memory_order_release);
    atomic_store_explicit(&arena->cow_copy_bytes, 0, memory_order_release);
}

