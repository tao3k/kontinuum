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

uint64_t kont_arena_bench_cow_ops(uint32_t ops) {
    kont_arena_t *a = kont_arena_create(256, 4096);
    if (!a) return 0;
    int32_t root = kont_slab_alloc(a);
    uint64_t acc = 0;
    for (uint32_t i = 0; i < ops; ++i) {
        acc += (uint64_t)kont_slab_retain(a, root);
        acc += (uint64_t)kont_slab_release(a, root);
    }
    kont_slab_release(a, root);
    uint32_t live = kont_arena_live_blocks(a);
    kont_arena_destroy(a);
    return (live == 0) ? acc : 0;
}

/* =========================================================================
 * 1b. Immutable Shared Prefix Page-Table Segments (`O(1)` Logical COW Fork)
 * ========================================================================= */

static void kont_pt_seg_retain(kont_pt_seg_t *seg) {
    if (seg) {
        atomic_fetch_add_explicit(&seg->refcount, 1u, memory_order_acq_rel);
    }
}

static int32_t kont_pt_seg_release(kont_pt_seg_t *seg) {
    int32_t released = 0;
    while (seg != NULL) {
        uint32_t prev = atomic_fetch_sub_explicit(&seg->refcount, 1u, memory_order_acq_rel);
        if (prev > 1u) {
            /* Non-final sibling discard: strict O(1)! */
            return released;
        }
        kont_pt_seg_t *parent = seg->parent_seg;
        kont_arena_t *arena = seg->arena;
        for (uint32_t i = seg->parent_blocks; i < seg->owned_blocks; ++i) {
            int32_t bid = seg->block_ids[i];
            if (bid >= 0 && kont_slab_release(arena, bid) >= 0) {
                released++;
            }
        }
        atomic_fetch_sub_explicit(&arena->live_prefix_segs, 1ULL, memory_order_acq_rel);
        free(seg->block_ids);
        free(seg);
        seg = parent;
    }
    return released;
}

static int kont_seq_materialize_pt(kont_seq_t *seq) {
    if (!seq) return 0;
    if (seq->block_ids_owned) return 1;
    uint32_t cap = seq->max_blocks;
    if (cap < seq->num_blocks) cap = seq->num_blocks;
    if (cap == 0u) cap = 1u;
    int32_t *nb = (int32_t *)calloc(cap, sizeof(int32_t));
    if (!nb) return 0;
    if (seq->num_blocks > 0u && seq->block_ids) {
        memcpy(nb, seq->block_ids, (size_t)seq->num_blocks * sizeof(int32_t));
    }
    seq->block_ids = nb;
    seq->max_blocks = cap;
    seq->block_ids_owned = 1u;
    return 1;
}

/* Detach `seq` from its shared prefix segment before mutating a historical
 * block `blk_idx < seq->prefix_blocks`. Retains slabs BEFORE releasing the
 * segment so no live slab ever transiently drops to refcount 0. */
static int kont_seq_detach_prefix_for_write(kont_seq_t *seq) {
    if (!seq || !seq->prefix_seg) return 1;
    if (!kont_seq_materialize_pt(seq)) return 0;
    for (uint32_t i = 0u; i < seq->prefix_blocks; ++i) {
        int32_t bid = seq->block_ids[i];
        if (bid >= 0) {
            kont_slab_retain(seq->arena, bid);
        }
    }
    kont_pt_seg_release(seq->prefix_seg);
    seq->prefix_seg = NULL;
    seq->prefix_blocks = 0u;
    return 1;
}

/* Freeze `seq->block_ids` into a new immutable `kont_pt_seg_t` in strict O(1)
 * by moving the `block_ids` pointer. The segment owns `[0 .. num_blocks - 2]`
 * (with `[0 .. old_prefix_blocks - 1]` delegated to `parent_seg`), leaving
 * `[num_blocks - 1]` as a single direct tail block so mid-block COW writes on
 * the partial last block never detach the immutable prefix body. */
static kont_pt_seg_t *kont_seq_freeze_prefix_seg(kont_seq_t *seq) {
    if (!seq || !seq->block_ids_owned || seq->num_blocks < 2u) return NULL;
    uint32_t new_owned = seq->num_blocks - 1u;
    kont_pt_seg_t *seg = (kont_pt_seg_t *)calloc(1, sizeof(kont_pt_seg_t));
    if (!seg) return NULL;
    atomic_init(&seg->refcount, 1u);
    seg->arena = seq->arena;
    seg->parent_seg = seq->prefix_seg;
    seg->parent_blocks = seq->prefix_blocks;
    seg->owned_blocks = new_owned;
    seg->snap_blocks = seq->num_blocks;
    seg->capacity = seq->max_blocks;
    seg->block_ids = seq->block_ids;
    atomic_fetch_add_explicit(&seq->arena->live_prefix_segs, 1ULL, memory_order_acq_rel);
    seq->prefix_seg = seg;
    seq->prefix_blocks = new_owned;
    seq->block_ids_owned = 0u;
    return seg;
}

int kont_seq_block_is_shared(const kont_seq_t *seq, uint32_t idx) {
    if (!seq || !seq->arena || idx >= seq->num_blocks) return 0;
    int32_t bid = seq->block_ids[idx];
    if (bid < 0 || (uint32_t)bid >= seq->arena->max_blocks) return 0;
    if (atomic_load_explicit(&seq->arena->meta[bid].refcount, memory_order_acquire) > 1u) {
        return 1;
    }
    if (idx < seq->prefix_blocks && seq->prefix_seg != NULL) {
        const kont_pt_seg_t *seg = seq->prefix_seg;
        while (seg != NULL) {
            if (atomic_load_explicit(&seg->refcount, memory_order_acquire) > 1u) {
                return 1;
            }
            if (idx >= seg->parent_blocks) {
                break;
            }
            seg = seg->parent_seg;
        }
    }
    return 0;
}

kont_seq_t *kont_seq_create(kont_arena_t *arena, uint32_t max_blocks) {
    if (!arena || max_blocks == 0) return NULL;
    kont_seq_t *seq = (kont_seq_t *)calloc(1, sizeof(kont_seq_t));
    if (!seq) return NULL;
    seq->block_ids = (int32_t *)calloc(max_blocks, sizeof(int32_t));
    if (!seq->block_ids) {
        free(seq);
        return NULL;
    }
    seq->arena = arena;
    seq->max_blocks = max_blocks;
    seq->num_blocks = 0u;
    seq->prefix_seg = NULL;
    seq->prefix_blocks = 0u;
    seq->block_ids_owned = 1u;
    seq->ssm_slot_id = -1;
    return seq;
}

static inline void seq_inherit_ssm_slot(kont_seq_t *child, const kont_seq_t *parent, int full_prefix) {
    child->ssm_slot_id = -1;
    if (full_prefix && parent && parent->arena && parent->arena->ssm_pool && parent->ssm_slot_id >= 0) {
        if (kont_slab_retain(parent->arena->ssm_pool, parent->ssm_slot_id) > 0) {
            child->ssm_slot_id = parent->ssm_slot_id;
        }
    }
}

int32_t kont_seq_ensure_writable_ssm_slot(kont_seq_t *seq) {
    if (!seq || !seq->arena || !seq->arena->ssm_pool) return -1;
    kont_arena_t *sp = seq->arena->ssm_pool;
    if (seq->ssm_slot_id < 0) {
        int32_t sid = kont_slab_alloc(sp);
        if (sid < 0) return -1;
        seq->ssm_slot_id = sid;
        return sid;
    }
    if (kont_slab_refcount(sp, seq->ssm_slot_id) <= 1u) {
        return seq->ssm_slot_id;
    }
    int32_t old_sid = seq->ssm_slot_id;
    int32_t new_sid = kont_slab_alloc(sp);
    if (new_sid < 0) return -1;
    size_t bsz = (size_t)sp->bytes_per_block;
    memcpy(sp->slab_mem + (size_t)new_sid * bsz,
           sp->slab_mem + (size_t)old_sid * bsz,
           bsz);
    atomic_fetch_add_explicit(&sp->cow_copy_blocks, 1ULL, memory_order_relaxed);
    atomic_fetch_add_explicit(&sp->cow_copy_bytes, (uint64_t)bsz, memory_order_relaxed);
    seq->ssm_slot_id = new_sid;
    (void)kont_slab_release(sp, old_sid);
    return new_sid;
}

kont_seq_t *kont_seq_fork(kont_seq_t *parent) {
    if (!parent) return NULL;
    return kont_seq_fork_prefix(parent, parent->num_blocks);
}

kont_seq_t *kont_seq_fork_prefix(kont_seq_t *parent, uint32_t keep_blocks) {
    if (!parent || !parent->arena) return NULL;
    uint32_t n = (keep_blocks < parent->num_blocks) ? keep_blocks : parent->num_blocks;
    if (n == 0u) {
        return kont_seq_create(parent->arena, parent->max_blocks);
    }
    if (n == 1u) {
        kont_seq_t *child = kont_seq_create(parent->arena, parent->max_blocks);
        if (!child) return NULL;
        int32_t bid = parent->block_ids[0];
        if (bid >= 0) kont_slab_retain(parent->arena, bid);
        child->block_ids[0] = bid;
        child->num_blocks = 1u;
        seq_inherit_ssm_slot(child, parent, (n == parent->num_blocks));
        return child;
    }

    /* Full-prefix fork (`n == parent->num_blocks >= 2`): strict O(1)!
     * Freeze parent's page-table array once (moving pointer in O(1)), then
     * share the immutable segment via 1 atomic refcount increment + retain at
     * most 1 direct tail slab (`block_ids[n - 1]`). */
    if (n == parent->num_blocks) {
        if (parent->block_ids_owned) {
            if (!kont_seq_freeze_prefix_seg(parent)) return NULL;
        }
        kont_seq_t *child = (kont_seq_t *)calloc(1, sizeof(kont_seq_t));
        if (!child) return NULL;
        kont_pt_seg_retain(parent->prefix_seg);
        for (uint32_t i = parent->prefix_blocks; i < n; ++i) {
            int32_t bid = parent->block_ids[i];
            if (bid >= 0) kont_slab_retain(parent->arena, bid);
        }
        child->arena = parent->arena;
        child->max_blocks = parent->max_blocks;
        child->num_blocks = n;
        child->block_ids = parent->prefix_seg->block_ids;
        child->prefix_seg = parent->prefix_seg;
        child->prefix_blocks = parent->prefix_blocks;
        child->block_ids_owned = 0u;
        seq_inherit_ssm_slot(child, parent, 1);
        return child;
    }

    /* Partial-prefix fork (`1 < n < parent->num_blocks`):
     * Walk down to the deepest immutable ancestor segment whose `owned_blocks <= n`
     * so ZERO zombie tail slabs `>= n` can ever be pinned by `child`. */
    kont_pt_seg_t *seg = parent->prefix_seg;
    while (seg != NULL && seg->owned_blocks > n) {
        seg = seg->parent_seg;
    }
    uint32_t shared_n = seg ? seg->owned_blocks : 0u;

    /* Strict O(1) exact-segment boundary hit (`n == seg->owned_blocks`). */
    if (seg != NULL && n == shared_n) {
        kont_seq_t *child = (kont_seq_t *)calloc(1, sizeof(kont_seq_t));
        if (!child) return NULL;
        kont_pt_seg_retain(seg);
        child->arena = parent->arena;
        child->max_blocks = parent->max_blocks;
        child->num_blocks = n;
        child->block_ids = seg->block_ids;
        child->prefix_seg = seg;
        child->prefix_blocks = shared_n;
        child->block_ids_owned = 0u;
        child->ssm_slot_id = -1;
        return child;
    }

    /* Strict O(1) snapshot-boundary rewind (`n == seg->snap_blocks == shared_n + 1`
     * with unchanged tail block ID): zero `block_ids` allocation, 1 segment
     * retain + 1 tail slab retain. */
    if (seg != NULL && n == seg->snap_blocks && n == shared_n + 1u &&
        parent->block_ids[shared_n] == seg->block_ids[shared_n]) {
        kont_seq_t *child = (kont_seq_t *)calloc(1, sizeof(kont_seq_t));
        if (!child) return NULL;
        kont_pt_seg_retain(seg);
        if (seg->block_ids[shared_n] >= 0) {
            kont_slab_retain(parent->arena, seg->block_ids[shared_n]);
        }
        child->arena = parent->arena;
        child->max_blocks = parent->max_blocks;
        child->num_blocks = n;
        child->block_ids = seg->block_ids;
        child->prefix_seg = seg;
        child->prefix_blocks = shared_n;
        child->block_ids_owned = 0u;
        child->ssm_slot_id = -1;
        return child;
    }

    /* General partial-prefix fork: share `seg` (`[0 .. shared_n - 1]`) in O(1)
     * and retain only the unshared tail `[shared_n .. n - 1]`. */
    kont_seq_t *child = kont_seq_create(parent->arena, parent->max_blocks);
    if (!child) return NULL;
    memcpy(child->block_ids, parent->block_ids, (size_t)n * sizeof(int32_t));
    if (seg != NULL) {
        kont_pt_seg_retain(seg);
        child->prefix_seg = seg;
        child->prefix_blocks = shared_n;
    }
    for (uint32_t i = shared_n; i < n; ++i) {
        int32_t bid = child->block_ids[i];
        if (bid >= 0) kont_slab_retain(parent->arena, bid);
    }
    child->num_blocks = n;
    return child;
}

kont_seq_t *kont_seq_clone_eager(kont_seq_t *parent) {
    if (!parent || !parent->arena) return NULL;
    kont_arena_t *a = parent->arena;
    kont_seq_t *child = kont_seq_create(a, parent->max_blocks);
    if (!child) return NULL;
    size_t bsz = (size_t)a->bytes_per_block;
    for (uint32_t i = 0; i < parent->num_blocks; ++i) {
        int32_t src_bid = parent->block_ids[i];
        int32_t dst_bid = kont_slab_alloc(a);
        if (dst_bid < 0) {
            kont_seq_release_all(child);
            return NULL;
        }
        memcpy(a->slab_mem + (size_t)dst_bid * bsz,
               a->slab_mem + (size_t)src_bid * bsz,
               bsz);
        child->block_ids[child->num_blocks++] = dst_bid;
    }
    if (parent->ssm_slot_id >= 0 && a->ssm_pool) {
        int32_t dst_sid = kont_slab_alloc(a->ssm_pool);
        if (dst_sid < 0) {
            kont_seq_release_all(child);
            return NULL;
        }
        size_t sbsz = (size_t)a->ssm_pool->bytes_per_block;
        memcpy(a->ssm_pool->slab_mem + (size_t)dst_sid * sbsz,
               a->ssm_pool->slab_mem + (size_t)parent->ssm_slot_id * sbsz,
               sbsz);
        child->ssm_slot_id = dst_sid;
    }
    return child;
}

int32_t kont_seq_append_new_block(kont_seq_t *seq) {
    if (!seq || seq->num_blocks >= seq->max_blocks) return -1;
    if (!seq->block_ids_owned && !kont_seq_materialize_pt(seq)) return -1;
    int32_t bid = kont_slab_alloc(seq->arena);
    if (bid < 0) return -1;
    seq->block_ids[seq->num_blocks++] = bid;
    return bid;
}

int32_t kont_seq_ensure_writable_block(kont_seq_t *seq, uint32_t blk_idx) {
    if (!seq || !seq->arena || blk_idx >= seq->max_blocks) return -1;
    while (seq->num_blocks <= blk_idx) {
        if (kont_seq_append_new_block(seq) < 0) return -1;
    }
    /* Writing into a historical block covered by an immutable prefix segment
     * detaches the segment first (retain-before-release) so slab refcounts are
     * exact for the sole-owner vs COW write-split decision below. Normal
     * autoregressive decode writes only to `blk_idx >= seq->prefix_blocks`
     * (tail block or freshly appended block) and never triggers detach. */
    if (blk_idx < seq->prefix_blocks) {
        if (!kont_seq_detach_prefix_for_write(seq)) return -1;
    } else if (!seq->block_ids_owned) {
        if (!kont_seq_materialize_pt(seq)) return -1;
    }
    kont_arena_t *a = seq->arena;
    int32_t bid = seq->block_ids[blk_idx];
    uint32_t rc = atomic_load_explicit(&a->meta[bid].refcount, memory_order_acquire);
    if (rc <= 1u) {
        /* Sole-owner in-place mutation (Quint Spec #21 `invWriteSplitBreaksStaleDramAlias`):
         * SeqCst gen bump + refcount recheck ensures mutual exclusion with concurrent
         * `kont_slab_retain_if_live_gen`, and unlinks any DRAM mirror before writing bytes. */
        atomic_fetch_add_explicit(&a->meta[bid].gen, 1ULL, memory_order_seq_cst);
        uint32_t rc2 = atomic_load_explicit(&a->meta[bid].refcount, memory_order_seq_cst);
        if (rc2 <= 1u) {
            kont_arena_clear_hbm_dram_link(a, bid);
            return bid;
        }
    }
    int32_t fresh = kont_slab_alloc(a);
    if (fresh < 0) return -1;
    size_t bsz = (size_t)a->bytes_per_block;
    memcpy(a->slab_mem + (size_t)fresh * bsz,
           a->slab_mem + (size_t)bid * bsz,
           bsz);
    atomic_store_explicit(&a->meta[fresh].tier,
                          atomic_load_explicit(&a->meta[bid].tier, memory_order_acquire),
                          memory_order_release);
    atomic_store_explicit(&a->meta[fresh].state_kind,
                          atomic_load_explicit(&a->meta[bid].state_kind, memory_order_acquire),
                          memory_order_release);
    seq->block_ids[blk_idx] = fresh;
    kont_slab_release(a, bid);
    atomic_fetch_add_explicit(&a->cow_copy_blocks, 1ULL, memory_order_acq_rel);
    atomic_fetch_add_explicit(&a->cow_copy_bytes, (uint64_t)bsz, memory_order_acq_rel);
    return fresh;
}

uint32_t kont_seq_block_count(const kont_seq_t *seq) {
    return seq ? seq->num_blocks : 0;
}

int32_t kont_seq_block_at(const kont_seq_t *seq, uint32_t idx) {
    if (!seq || idx >= seq->num_blocks) return -1;
    return seq->block_ids[idx];
}

uint32_t kont_seq_shared_prefix_blocks(const kont_seq_t *seq) {
    return seq ? seq->prefix_blocks : 0u;
}

uint32_t kont_seq_prefix_seg_refcount(const kont_seq_t *seq) {
    if (!seq || !seq->prefix_seg) return 0u;
    return atomic_load_explicit(&seq->prefix_seg->refcount, memory_order_acquire);
}

uint64_t kont_arena_prefix_seg_live(kont_arena_t *arena) {
    if (!arena) return 0ULL;
    return atomic_load_explicit(&arena->live_prefix_segs, memory_order_acquire);
}

int kont_seq_adopt(kont_seq_t *dst_seq, kont_seq_t *committed) {
    if (!dst_seq || !committed || dst_seq->arena != committed->arena) return 0;
    for (uint32_t i = dst_seq->prefix_blocks; i < dst_seq->num_blocks; ++i) {
        if (dst_seq->block_ids[i] >= 0) {
            kont_slab_release(dst_seq->arena, dst_seq->block_ids[i]);
        }
    }
    if (dst_seq->block_ids_owned) {
        free(dst_seq->block_ids);
    }
    if (dst_seq->prefix_seg) {
        (void)kont_pt_seg_release(dst_seq->prefix_seg);
    }
    if (dst_seq->ssm_slot_id >= 0 && dst_seq->arena && dst_seq->arena->ssm_pool) {
        (void)kont_slab_release(dst_seq->arena->ssm_pool, dst_seq->ssm_slot_id);
    }
    free(dst_seq->restore_reconverged);

    dst_seq->max_blocks          = committed->max_blocks;
    dst_seq->num_blocks          = committed->num_blocks;
    dst_seq->block_ids           = committed->block_ids;
    dst_seq->prefix_seg          = committed->prefix_seg;
    dst_seq->prefix_blocks       = committed->prefix_blocks;
    dst_seq->block_ids_owned     = committed->block_ids_owned;
    dst_seq->restore_reconverged = committed->restore_reconverged;
    dst_seq->ssm_slot_id         = committed->ssm_slot_id;

    free(committed);
    return 1;
}

int32_t kont_seq_release_all(kont_seq_t *seq) {
    if (!seq) return 0;
    int32_t released = 0;
    for (uint32_t i = seq->prefix_blocks; i < seq->num_blocks; ++i) {
        if (seq->block_ids[i] >= 0 && kont_slab_release(seq->arena, seq->block_ids[i]) >= 0) {
            released++;
        }
    }
    if (seq->ssm_slot_id >= 0 && seq->arena && seq->arena->ssm_pool) {
        (void)kont_slab_release(seq->arena->ssm_pool, seq->ssm_slot_id);
        seq->ssm_slot_id = -1;
    }
    if (seq->block_ids_owned) {
        free(seq->block_ids);
    }
    if (seq->prefix_seg) {
        released += kont_pt_seg_release(seq->prefix_seg);
    }
    free(seq->restore_reconverged);
    free(seq);
    return released;
}

/* =========================================================================
 * 2. Lock-Free C11 Atomic SPSC Host<->GPU Command RingBuffer
 * ========================================================================= */

typedef struct {
    uint64_t opcode;
    uint64_t epoch;
    uint64_t cont_id;
    uint64_t block_id;
} kont_cmd_slot_t;

struct kont_ring {
    uint32_t          capacity;
    uint32_t          mask;
    _Alignas(KONT_CACHELINE) _Atomic uint64_t head;
    _Alignas(KONT_CACHELINE) _Atomic uint64_t tail;
    _Alignas(KONT_CACHELINE) _Atomic uint64_t epoch;
    kont_cmd_slot_t  *slots;
};

kont_ring_t *kont_ring_create(uint32_t capacity_pow2) {
    if (capacity_pow2 == 0 || (capacity_pow2 & (capacity_pow2 - 1)) != 0) return NULL;
    kont_ring_t *r = NULL;
    if (posix_memalign((void **)&r, KONT_CACHELINE, sizeof(kont_ring_t)) != 0 || !r) return NULL;
    memset(r, 0, sizeof(kont_ring_t));
    r->capacity = capacity_pow2;
    r->mask = capacity_pow2 - 1;
    atomic_init(&r->head, 0);
    atomic_init(&r->tail, 0);
    atomic_init(&r->epoch, 1);
    void *s = NULL;
    if (posix_memalign(&s, KONT_CACHELINE, (size_t)capacity_pow2 * sizeof(kont_cmd_slot_t)) != 0 || !s) {
        free(r);
        return NULL;
    }
    memset(s, 0, (size_t)capacity_pow2 * sizeof(kont_cmd_slot_t));
    r->slots = (kont_cmd_slot_t *)s;
    return r;
}

void kont_ring_destroy(kont_ring_t *ring) {
    if (!ring) return;
    free(ring->slots);
    free(ring);
}

int32_t kont_ring_enqueue(kont_ring_t *ring, uint64_t opcode, uint64_t cont_id, uint64_t block_id) {
    uint64_t head = atomic_load_explicit(&ring->head, memory_order_relaxed);
    uint64_t tail = atomic_load_explicit(&ring->tail, memory_order_acquire);
    if ((head - tail) >= ring->capacity) return 0;
    kont_cmd_slot_t *slot = &ring->slots[head & ring->mask];
    slot->opcode = opcode;
    slot->epoch = atomic_load_explicit(&ring->epoch, memory_order_relaxed);
    slot->cont_id = cont_id;
    slot->block_id = block_id;
    atomic_store_explicit(&ring->head, head + 1, memory_order_release);
    return 1;
}

int64_t kont_ring_dequeue_checksum(kont_ring_t *ring) {
    uint64_t tail = atomic_load_explicit(&ring->tail, memory_order_relaxed);
    uint64_t head = atomic_load_explicit(&ring->head, memory_order_acquire);
    if (head == tail) return -1;
    kont_cmd_slot_t *slot = &ring->slots[tail & ring->mask];
    uint64_t sum = slot->opcode + slot->epoch + slot->cont_id + slot->block_id;
    atomic_store_explicit(&ring->tail, tail + 1, memory_order_release);
    return (int64_t)sum;
}

uint64_t kont_ring_fence_epoch(kont_ring_t *ring) {
    return atomic_fetch_add_explicit(&ring->epoch, 1, memory_order_acq_rel) + 1;
}

uint64_t kont_ring_current_epoch(kont_ring_t *ring) {
    return atomic_load_explicit(&ring->epoch, memory_order_acquire);
}

uint64_t kont_ring_bench_c(uint32_t ops) {
    kont_ring_t *r = kont_ring_create(1024);
    if (!r) return 0;
    uint64_t acc = 0;
    for (uint32_t i = 0; i < ops; ++i) {
        kont_ring_enqueue(r, 1, (uint64_t)i, (uint64_t)(i + 7));
        acc += (uint64_t)kont_ring_dequeue_checksum(r);
    }
    kont_ring_destroy(r);
    return acc;
}

/* =========================================================================
 * 3. Arbitrary-Size (128k-256k) Vocab Bitset Masking (XGrammar-Aligned)
 * ========================================================================= */

kont_bitset_t *kont_bitset_create(uint32_t vocab_size) {
    if (vocab_size == 0) return NULL;
    kont_bitset_t *bs = (kont_bitset_t *)calloc(1, sizeof(kont_bitset_t));
    if (!bs) return NULL;
    bs->vocab_size = vocab_size;
    bs->n_words = (vocab_size + 63u) / 64u;
    void *w = NULL;
    size_t bytes = (size_t)bs->n_words * sizeof(uint64_t);
    if (bytes < KONT_CACHELINE) bytes = KONT_CACHELINE;
    if (posix_memalign(&w, KONT_CACHELINE, bytes) != 0 || !w) {
        free(bs);
        return NULL;
    }
    memset(w, 0, bytes);
    bs->words = (uint64_t *)w;
    return bs;
}

void kont_bitset_destroy(kont_bitset_t *bs) {
    if (!bs) return;
    free(bs->words);
    free(bs);
}

void kont_bitset_clear_all(kont_bitset_t *bs) {
    if (!bs) return;
    memset(bs->words, 0, (size_t)bs->n_words * sizeof(uint64_t));
}

void kont_bitset_set_all(kont_bitset_t *bs) {
    if (!bs) return;
    memset(bs->words, 0xFF, (size_t)bs->n_words * sizeof(uint64_t));
    uint32_t rem = bs->vocab_size & 63u;
    if (rem != 0) {
        bs->words[bs->n_words - 1] = (1ULL << rem) - 1ULL;
    }
}

void kont_bitset_allow(kont_bitset_t *bs, uint32_t token_id) {
    if (!bs || token_id >= bs->vocab_size) return;
    bs->words[token_id >> 6] |= (1ULL << (token_id & 63u));
}

void kont_bitset_ban(kont_bitset_t *bs, uint32_t token_id) {
    if (!bs || token_id >= bs->vocab_size) return;
    bs->words[token_id >> 6] &= ~(1ULL << (token_id & 63u));
}

void kont_bitset_intersect(kont_bitset_t *dst, const kont_bitset_t *a, const kont_bitset_t *b) {
    if (!dst || !a || !b) return;
    uint32_t n = dst->n_words;
    if (a->n_words < n) n = a->n_words;
    if (b->n_words < n) n = b->n_words;
    for (uint32_t i = 0; i < n; ++i) {
        dst->words[i] = a->words[i] & b->words[i];
    }
}

uint32_t kont_bitset_popcount(const kont_bitset_t *bs) {
    if (!bs) return 0;
    uint32_t total = 0;
    for (uint32_t i = 0; i < bs->n_words; ++i) {
        total += (uint32_t)__builtin_popcountll(bs->words[i]);
    }
    return total;
}

int32_t kont_bitset_allows(const kont_bitset_t *bs, int32_t token_id) {
    if (!bs) return 1;
    if (token_id < 0 || (uint32_t)token_id >= bs->vocab_size) return 0;
    uint32_t w = (uint32_t)token_id >> 6u;
    if (w >= bs->n_words) return 0;
    return (int32_t)((bs->words[w] >> ((uint32_t)token_id & 63u)) & 1ULL);
}

int32_t kont_bitset_apply_and_argmax_f32(const kont_bitset_t *bs, float *logits, uint32_t vocab_size) {
    if (!logits || vocab_size == 0u) return -1;
    int32_t best_tok = -1;
    float best_val = 0.0f;
    if (!bs) {
        for (uint32_t v = 0; v < vocab_size; ++v) {
            float lv = logits[v];
            if (!isfinite(lv)) continue;
            if (best_tok < 0 || lv > best_val) {
                best_val = lv;
                best_tok = (int32_t)v;
            }
        }
        return best_tok;
    }
    uint32_t n_words = bs->n_words;
    for (uint32_t w = 0; w < n_words; ++w) {
        uint64_t mask = bs->words[w];
        uint32_t base = w << 6;
        if (mask == 0ULL) continue;
        while (mask != 0ULL) {
            uint32_t tz = (uint32_t)__builtin_ctzll(mask);
            uint32_t idx = base + tz;
            if (idx < vocab_size) {
                float lv = logits[idx];
                if (isfinite(lv) && (best_tok < 0 || lv > best_val)) {
                    best_val = lv;
                    best_tok = (int32_t)idx;
                }
            }
            mask &= (mask - 1ULL);
        }
    }
    return best_tok;
}

uint64_t kont_bitset_bench_152k(uint32_t iters) {
    const uint32_t V = 151936u;
    kont_bitset_t *ci_cache = kont_bitset_create(V);
    kont_bitset_t *cd_mask  = kont_bitset_create(V);
    kont_bitset_t *merged   = kont_bitset_create(V);
    float *logits = (float *)malloc((size_t)V * sizeof(float));
    if (!ci_cache || !cd_mask || !merged || !logits) {
        kont_bitset_destroy(ci_cache);
        kont_bitset_destroy(cd_mask);
        kont_bitset_destroy(merged);
        free(logits);
        return 0;
    }
    for (uint32_t i = 0; i < V; ++i) {
        logits[i] = sinf((float)(i + 1) * 0.013f);
        if ((i % 73u) == 0u) kont_bitset_allow(ci_cache, i);
        if ((i % 3u) != 0u)  kont_bitset_allow(cd_mask, i);
    }
    uint64_t acc = 0;
    for (uint32_t it = 0; it < iters; ++it) {
        kont_bitset_intersect(merged, ci_cache, cd_mask);
        int32_t tok = kont_bitset_apply_and_argmax_f32(merged, logits, V);
        acc += (uint64_t)(tok >= 0 ? tok : 0);
    }
    free(logits);
    kont_bitset_destroy(ci_cache);
    kont_bitset_destroy(cd_mask);
    kont_bitset_destroy(merged);
    return acc;
}
