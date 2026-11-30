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
    if (posix_memalign(&mem, page_sz, alloc_bytes) != 0 || !mem) {
        free(a->meta);
        free(a);
        return NULL;
    }
    memset(mem, 0, alloc_bytes);
    a->slab_alloc_bytes = alloc_bytes;
    a->slab_mem = (uint8_t *)mem;
    for (uint32_t i = 0; i < max_blocks; ++i) {
        atomic_init(&a->meta[i].refcount, 0);
        atomic_init(&a->meta[i].tier, KONT_TIER_HBM);
        atomic_init(&a->meta[i].state_kind, KONT_STATE_PAGED_KV);
        a->meta[i].slot_index = i;
    }
    pthread_mutex_init(&a->dram_pool_mu, NULL);
    a->dram_pool_enabled = 1;
    uint32_t def_cap = max_blocks * 4u;
    if (def_cap < 4096u) def_cap = 4096u;
    uint32_t max_cap = KONT_DRAM_POOL_MAX_CHUNKS * KONT_DRAM_POOL_CHUNK_SLABS;
    if (def_cap > max_cap) def_cap = max_cap;
    a->dram_pool_cap = def_cap;
    atomic_init(&a->dram_pool_hits, 0);
    atomic_init(&a->dram_pool_misses, 0);
    return a;
}

void kont_arena_destroy(kont_arena_t *arena) {
    if (!arena) return;
    pthread_mutex_lock(&arena->dram_pool_mu);
    for (uint32_t c = 0u; c < arena->dram_pool_num_chunks; ++c) {
        free(arena->dram_pool_chunks[c]);
        arena->dram_pool_chunks[c] = NULL;
    }
    arena->dram_pool_num_chunks = 0u;
    arena->dram_pool_alloc_blocks = 0u;
    arena->dram_pool_free_top = 0u;
    free(arena->dram_pool_free_stack);
    arena->dram_pool_free_stack = NULL;
    pthread_mutex_unlock(&arena->dram_pool_mu);
    pthread_mutex_destroy(&arena->dram_pool_mu);
    free(arena->slab_mem);
    free(arena->meta);
    free(arena);
}

int32_t kont_slab_alloc(kont_arena_t *arena) {
    if (!arena) return -1;
    uint32_t n = arena->max_blocks;
    uint32_t start = atomic_fetch_add_explicit(&arena->scan_cursor, 1, memory_order_relaxed);
    for (uint32_t probe = 0; probe < n; ++probe) {
        uint32_t idx = (start + probe) % n;
        uint32_t expected = 0;
        if (atomic_compare_exchange_strong_explicit(
                &arena->meta[idx].refcount, &expected, 1,
                memory_order_acq_rel, memory_order_relaxed)) {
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

int32_t kont_slab_release(kont_arena_t *arena, int32_t block_id) {
    if (!arena || block_id < 0 || (uint32_t)block_id >= arena->max_blocks) return -1;
    uint32_t prev = atomic_fetch_sub_explicit(
        &arena->meta[block_id].refcount, 1, memory_order_acq_rel);
    if (prev == 1) {
        atomic_fetch_sub_explicit(&arena->live_blocks, 1, memory_order_acq_rel);
        return 0;
    }
    return (int32_t)(prev - 1);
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
    seq->num_blocks = 0;
    return seq;
}

kont_seq_t *kont_seq_fork(kont_seq_t *parent) {
    if (!parent) return NULL;
    return kont_seq_fork_prefix(parent, parent->num_blocks);
}

kont_seq_t *kont_seq_fork_prefix(kont_seq_t *parent, uint32_t keep_blocks) {
    if (!parent) return NULL;
    kont_seq_t *child = kont_seq_create(parent->arena, parent->max_blocks);
    if (!child) return NULL;
    uint32_t n = (keep_blocks < parent->num_blocks) ? keep_blocks : parent->num_blocks;
    for (uint32_t i = 0; i < n; ++i) {
        int32_t bid = parent->block_ids[i];
        kont_slab_retain(parent->arena, bid);
        child->block_ids[i] = bid;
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
    return child;
}

int32_t kont_seq_append_new_block(kont_seq_t *seq) {
    if (!seq || seq->num_blocks >= seq->max_blocks) return -1;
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
    kont_arena_t *a = seq->arena;
    int32_t bid = seq->block_ids[blk_idx];
    uint32_t rc = atomic_load_explicit(&a->meta[bid].refcount, memory_order_acquire);
    if (rc <= 1u) {
        return bid;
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

int32_t kont_seq_release_all(kont_seq_t *seq) {
    if (!seq) return 0;
    int32_t released = 0;
    for (uint32_t i = 0; i < seq->num_blocks; ++i) {
        if (kont_slab_release(seq->arena, seq->block_ids[i]) >= 0) {
            released++;
        }
    }
    free(seq->block_ids);
    free(seq);
    return released;
}

static inline uint8_t *kont_dram_slot_ptr(const kont_arena_t *a, int32_t slot_id) {
    uint32_t uid = (uint32_t)slot_id;
    uint32_t cid = uid / KONT_DRAM_POOL_CHUNK_SLABS;
    uint32_t loc = uid % KONT_DRAM_POOL_CHUNK_SLABS;
    return a->dram_pool_chunks[cid] + (size_t)loc * (size_t)a->bytes_per_block;
}

static uint32_t kont_dram_pool_grow_locked(kont_arena_t *a, uint32_t need_free) {
    uint32_t grown = 0u;
    if (!a->dram_pool_free_stack) {
        a->dram_pool_free_stack = (int32_t *)malloc((size_t)a->dram_pool_cap * sizeof(int32_t));
        if (!a->dram_pool_free_stack) return 0u;
    }
    size_t page_sz = (size_t)sysconf(_SC_PAGESIZE);
    if (page_sz < KONT_CACHELINE) page_sz = KONT_CACHELINE;
    size_t bsz = (size_t)a->bytes_per_block;
    size_t chunk_bytes = (size_t)KONT_DRAM_POOL_CHUNK_SLABS * bsz;
    size_t aligned_bytes = (chunk_bytes + page_sz - 1u) & ~(page_sz - 1u);
    while (a->dram_pool_free_top < need_free &&
           a->dram_pool_num_chunks < KONT_DRAM_POOL_MAX_CHUNKS &&
           a->dram_pool_alloc_blocks + KONT_DRAM_POOL_CHUNK_SLABS <= a->dram_pool_cap) {
        void *cmem = NULL;
        if (posix_memalign(&cmem, page_sz, aligned_bytes) != 0 || !cmem) break;
        uint32_t cid = a->dram_pool_num_chunks++;
        a->dram_pool_chunks[cid] = (uint8_t *)cmem;
        uint32_t base_id = cid * KONT_DRAM_POOL_CHUNK_SLABS;
        for (uint32_t j = 0u; j < KONT_DRAM_POOL_CHUNK_SLABS; ++j) {
            a->dram_pool_free_stack[a->dram_pool_free_top++] = (int32_t)(base_id + j);
        }
        a->dram_pool_alloc_blocks += KONT_DRAM_POOL_CHUNK_SLABS;
        grown += KONT_DRAM_POOL_CHUNK_SLABS;
    }
    if (grown > 0u) {
        atomic_fetch_add_explicit(&a->dram_pool_misses, (uint64_t)grown, memory_order_relaxed);
    }
    return grown;
}

kont_offload_seq_t *kont_seq_offload_to_dram(kont_seq_t *seq) {
    if (!seq || !seq->arena || seq->num_blocks == 0u) return NULL;
    kont_arena_t *a = seq->arena;
    uint32_t nblks = seq->num_blocks;
    size_t bsz = (size_t)a->bytes_per_block;
    for (uint32_t i = 0u; i < nblks; ++i) {
        int32_t bid = seq->block_ids[i];
        if (bid < 0 || (uint32_t)bid >= a->max_blocks) return NULL;
    }
    kont_offload_seq_t *off = (kont_offload_seq_t *)calloc(1, sizeof(kont_offload_seq_t));
    if (!off) return NULL;

    /* Phase P1 fast path: pop pre-faulted reusable DRAM slots from chunked pool (< 2 us lock). */
    int used_pool = 0;
    if (a->dram_pool_enabled && nblks <= a->dram_pool_cap) {
        int32_t *sids = (int32_t *)malloc((size_t)nblks * sizeof(int32_t));
        if (sids) {
            pthread_mutex_lock(&a->dram_pool_mu);
            uint32_t free_before = a->dram_pool_free_top;
            if (a->dram_pool_free_top < nblks) {
                (void)kont_dram_pool_grow_locked(a, nblks);
            }
            if (a->dram_pool_free_top >= nblks) {
                for (uint32_t i = 0u; i < nblks; ++i) {
                    sids[i] = a->dram_pool_free_stack[--a->dram_pool_free_top];
                }
                used_pool = 1;
                uint32_t warm_hits = (free_before >= nblks) ? nblks : free_before;
                if (warm_hits > 0u) {
                    atomic_fetch_add_explicit(&a->dram_pool_hits, (uint64_t)warm_hits, memory_order_relaxed);
                }
            }
            pthread_mutex_unlock(&a->dram_pool_mu);
            if (used_pool) {
                off->pool_slot_ids = sids;
                off->from_pool = 1u;
                /* Mandatory 100% byte overwrite on every recycled slot (Quint #20 invFullOverwriteOnPoolReuse). */
                for (uint32_t i = 0u; i < nblks; ++i) {
                    int32_t bid = seq->block_ids[i];
                    memcpy(kont_dram_slot_ptr(a, sids[i]), a->slab_mem + (size_t)bid * bsz, bsz);
                }
            } else {
                free(sids);
            }
        }
    }

    /* Fallback path: unpooled malloc (when pooling disabled or burst exceeds dram_pool_cap). */
    if (!used_pool) {
        size_t total_bytes = (size_t)nblks * bsz;
        uint8_t *buf = (uint8_t *)malloc(total_bytes);
        if (!buf) {
            free(off);
            return NULL;
        }
        for (uint32_t i = 0u; i < nblks; ++i) {
            int32_t bid = seq->block_ids[i];
            memcpy(buf + (size_t)i * bsz, a->slab_mem + (size_t)bid * bsz, bsz);
        }
        off->dram_mem = buf;
        off->from_pool = 0u;
    }

    off->arena = a;
    off->num_blocks = nblks;
    off->bytes_per_block = a->bytes_per_block;
    atomic_fetch_add_explicit(&a->dram_live_blocks, nblks, memory_order_acq_rel);
    atomic_fetch_add_explicit(&a->offloaded_blocks, (uint64_t)nblks, memory_order_acq_rel);
    kont_seq_release_all(seq);
    return off;
}

kont_seq_t *kont_seq_reserve_for_restore(kont_arena_t *arena,
                                         const kont_offload_seq_t *off,
                                         uint32_t max_blocks) {
    if (!arena || !off || off->num_blocks == 0u) return NULL;
    if (off->from_pool ? !off->pool_slot_ids : !off->dram_mem) return NULL;
    if (off->bytes_per_block != arena->bytes_per_block || max_blocks < off->num_blocks) return NULL;
    kont_seq_t *seq = kont_seq_create(arena, max_blocks);
    if (!seq) return NULL;
    for (uint32_t i = 0u; i < off->num_blocks; ++i) {
        int32_t bid = kont_slab_alloc(arena);
        if (bid < 0) {
            kont_seq_release_all(seq);
            return NULL;
        }
        atomic_store_explicit(&arena->meta[bid].tier, KONT_TIER_HBM, memory_order_release);
        seq->block_ids[seq->num_blocks++] = bid;
    }
    return seq;
}

int32_t kont_seq_copy_dram_into_reserved(kont_seq_t *dst_seq,
                                         const kont_offload_seq_t *off) {
    if (!dst_seq || !dst_seq->arena || !off) return 0;
    if (off->from_pool ? !off->pool_slot_ids : !off->dram_mem) return 0;
    kont_arena_t *arena = dst_seq->arena;
    if (dst_seq->num_blocks != off->num_blocks || off->bytes_per_block != arena->bytes_per_block) return 0;
    size_t bsz = (size_t)arena->bytes_per_block;
    for (uint32_t i = 0u; i < off->num_blocks; ++i) {
        int32_t bid = dst_seq->block_ids[i];
        if (bid < 0 || (uint32_t)bid >= arena->max_blocks) return 0;
        const uint8_t *src = off->from_pool
            ? kont_dram_slot_ptr(arena, off->pool_slot_ids[i])
            : (off->dram_mem + (size_t)i * bsz);
        memcpy(arena->slab_mem + (size_t)bid * bsz, src, bsz);
    }
    atomic_fetch_add_explicit(&arena->restored_blocks, (uint64_t)off->num_blocks, memory_order_acq_rel);
    return 1;
}

kont_seq_t *kont_seq_restore_from_dram(kont_arena_t *arena,
                                       const kont_offload_seq_t *off,
                                       uint32_t max_blocks) {
    kont_seq_t *seq = kont_seq_reserve_for_restore(arena, off, max_blocks);
    if (!seq) return NULL;
    if (!kont_seq_copy_dram_into_reserved(seq, off)) {
        kont_seq_release_all(seq);
        return NULL;
    }
    return seq;
}

void kont_offload_seq_destroy(kont_offload_seq_t *off) {
    if (!off) return;
    kont_arena_t *a = off->arena;
    if (a && off->num_blocks > 0u) {
        if (off->from_pool && off->pool_slot_ids) {
            pthread_mutex_lock(&a->dram_pool_mu);
            for (uint32_t i = 0u; i < off->num_blocks; ++i) {
                if (a->dram_pool_free_stack && a->dram_pool_free_top < a->dram_pool_alloc_blocks) {
                    a->dram_pool_free_stack[a->dram_pool_free_top++] = off->pool_slot_ids[i];
                }
            }
            pthread_mutex_unlock(&a->dram_pool_mu);
        }
        atomic_fetch_sub_explicit(&a->dram_live_blocks, off->num_blocks, memory_order_acq_rel);
    }
    free(off->pool_slot_ids);
    free(off->dram_mem);
    free(off);
}

void kont_arena_set_dram_pool_config(kont_arena_t *arena, int32_t enabled, uint32_t cap_blocks) {
    if (!arena) return;
    uint32_t max_cap = KONT_DRAM_POOL_MAX_CHUNKS * KONT_DRAM_POOL_CHUNK_SLABS;
    pthread_mutex_lock(&arena->dram_pool_mu);
    arena->dram_pool_enabled = enabled ? 1 : 0;
    if (cap_blocks > 0u && arena->dram_pool_alloc_blocks == 0u) {
        uint32_t c = (cap_blocks > max_cap) ? max_cap : cap_blocks;
        /* Round up to chunk multiple without exceeding max_cap. */
        uint32_t rem = c % KONT_DRAM_POOL_CHUNK_SLABS;
        if (rem != 0u && c + (KONT_DRAM_POOL_CHUNK_SLABS - rem) <= max_cap) {
            c += (KONT_DRAM_POOL_CHUNK_SLABS - rem);
        }
        arena->dram_pool_cap = c;
    }
    pthread_mutex_unlock(&arena->dram_pool_mu);
}

uint32_t kont_arena_trim_dram_pool(kont_arena_t *arena) {
    if (!arena) return 0u;
    pthread_mutex_lock(&arena->dram_pool_mu);
    /* Quint Spec #20 invNoTrimWhileLiveOrCopying: strictly refuse trim if any DRAM block is live! */
    if (atomic_load_explicit(&arena->dram_live_blocks, memory_order_acquire) != 0u ||
        arena->dram_pool_free_top != arena->dram_pool_alloc_blocks) {
        pthread_mutex_unlock(&arena->dram_pool_mu);
        return 0u;
    }
    uint32_t freed = arena->dram_pool_alloc_blocks;
    for (uint32_t c = 0u; c < arena->dram_pool_num_chunks; ++c) {
        free(arena->dram_pool_chunks[c]);
        arena->dram_pool_chunks[c] = NULL;
    }
    arena->dram_pool_num_chunks = 0u;
    arena->dram_pool_alloc_blocks = 0u;
    arena->dram_pool_free_top = 0u;
    pthread_mutex_unlock(&arena->dram_pool_mu);
    return freed;
}

uint32_t kont_arena_dram_pool_alloc_blocks(kont_arena_t *arena) {
    if (!arena) return 0u;
    pthread_mutex_lock(&arena->dram_pool_mu);
    uint32_t v = arena->dram_pool_alloc_blocks;
    pthread_mutex_unlock(&arena->dram_pool_mu);
    return v;
}

uint32_t kont_arena_dram_pool_free_blocks(kont_arena_t *arena) {
    if (!arena) return 0u;
    pthread_mutex_lock(&arena->dram_pool_mu);
    uint32_t v = arena->dram_pool_free_top;
    pthread_mutex_unlock(&arena->dram_pool_mu);
    return v;
}

uint64_t kont_arena_dram_pool_hits(kont_arena_t *arena) {
    if (!arena) return 0ULL;
    return atomic_load_explicit(&arena->dram_pool_hits, memory_order_acquire);
}

uint64_t kont_arena_dram_pool_misses(kont_arena_t *arena) {
    if (!arena) return 0ULL;
    return atomic_load_explicit(&arena->dram_pool_misses, memory_order_acquire);
}

typedef struct {
    kont_seq_t              *dst_seq;
    const kont_offload_seq_t *off;
    int32_t                  rc;
} kont_pool_copy_args_t;

static void *kont_pool_copy_thread_fn(void *arg) {
    kont_pool_copy_args_t *a = (kont_pool_copy_args_t *)arg;
    a->rc = kont_seq_copy_dram_into_reserved(a->dst_seq, a->off);
    return NULL;
}

/* Portable C11 Phase P1 conformance oracle (Quint Spec #20 & Lean Thms 66--67):
 * Verifies multi-cycle warm pool reuse, cross-tenant full overwrite isolation,
 * concurrent POSIX pthread Stage-2 copy, bit-exact memcmp == 0, live trim refusal,
 * and zero-leak idle trim! */
int32_t kont_verify_dram_pool_reuse_0ulp(uint32_t n_blocks, uint32_t block_bytes, uint32_t cycles) {
    if (n_blocks == 0u || block_bytes < 64u || cycles < 2u) return 0;
    kont_arena_t *arena = kont_arena_create(n_blocks * 2u + 8u, block_bytes);
    if (!arena) return 0;
    kont_arena_set_dram_pool_config(arena, 1, n_blocks + KONT_DRAM_POOL_CHUNK_SLABS);
    int ok = 1;
    uint8_t *ref_buf = (uint8_t *)malloc((size_t)n_blocks * (size_t)block_bytes);
    if (!ref_buf) { kont_arena_destroy(arena); return 0; }
    for (uint32_t cyc = 0u; cyc < cycles && ok; ++cyc) {
        kont_seq_t *seq = kont_seq_create(arena, n_blocks);
        if (!seq) { ok = 0; break; }
        for (uint32_t i = 0u; i < n_blocks; ++i) {
            int32_t bid = kont_seq_append_new_block(seq);
            if (bid < 0) { ok = 0; break; }
            uint8_t pat = (uint8_t)((cyc * 73u + i * 19u + 7u) & 0xFFu);
            memset(arena->slab_mem + (size_t)bid * (size_t)block_bytes, pat, (size_t)block_bytes);
            memset(ref_buf + (size_t)i * (size_t)block_bytes, pat, (size_t)block_bytes);
        }
        if (!ok) { kont_seq_release_all(seq); break; }
        kont_offload_seq_t *off = kont_seq_offload_to_dram(seq);
        if (!off || !off->from_pool || kont_arena_dram_live_blocks(arena) != n_blocks) {
            if (off) kont_offload_seq_destroy(off);
            ok = 0;
            break;
        }
        /* Safety check: trim MUST be refused while offloaded blocks are live! */
        if (kont_arena_trim_dram_pool(arena) != 0u) {
            kont_offload_seq_destroy(off);
            ok = 0;
            break;
        }
        /* Concurrent POSIX pthread Stage-2 restore into freshly reserved disjoint HBM slabs. */
        kont_seq_t *dst = kont_seq_reserve_for_restore(arena, off, n_blocks);
        if (!dst) { kont_offload_seq_destroy(off); ok = 0; break; }
        kont_pool_copy_args_t args = { dst, off, 0 };
        pthread_t th;
        if (pthread_create(&th, NULL, kont_pool_copy_thread_fn, &args) != 0) {
            kont_seq_release_all(dst);
            kont_offload_seq_destroy(off);
            ok = 0;
            break;
        }
        pthread_join(th, NULL);
        kont_offload_seq_destroy(off);
        if (args.rc != 1) { kont_seq_release_all(dst); ok = 0; break; }
        for (uint32_t i = 0u; i < n_blocks; ++i) {
            int32_t bid = kont_seq_block_at(dst, i);
            if (bid < 0 || memcmp(arena->slab_mem + (size_t)bid * (size_t)block_bytes,
                                  ref_buf + (size_t)i * (size_t)block_bytes,
                                  (size_t)block_bytes) != 0) {
                ok = 0;
                break;
            }
        }
        kont_seq_release_all(dst);
    }
    if (ok) {
        if (kont_arena_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_dram_live_blocks(arena) != 0u) ok = 0;
        if (kont_arena_dram_pool_hits(arena) < (uint64_t)(cycles - 1u) * (uint64_t)n_blocks) ok = 0;
        uint32_t before_alloc = kont_arena_dram_pool_alloc_blocks(arena);
        uint32_t trimmed = kont_arena_trim_dram_pool(arena);
        if (trimmed != before_alloc || kont_arena_dram_pool_alloc_blocks(arena) != 0u ||
            kont_arena_dram_pool_free_blocks(arena) != 0u) {
            ok = 0;
        }
    }
    free(ref_buf);
    kont_arena_destroy(arena);
    return ok ? 1 : 0;
}

/* Portable C11 micro-benchmark helper for ABBA pooled vs unpooled offload+restore transfer bandwidth. */
uint64_t kont_bench_dram_pool_cycles(uint32_t n_blocks, uint32_t block_bytes, uint32_t cycles, int32_t pooled) {
    if (n_blocks == 0u || block_bytes == 0u || cycles == 0u) return 0ULL;
    kont_arena_t *arena = kont_arena_create(n_blocks + 8u, block_bytes);
    if (!arena) return 0ULL;
    kont_arena_set_dram_pool_config(arena, pooled ? 1 : 0, n_blocks + KONT_DRAM_POOL_CHUNK_SLABS);
    uint64_t checksum = 0ULL;
    kont_seq_t *seq = kont_seq_create(arena, n_blocks);
    if (!seq) { kont_arena_destroy(arena); return 0ULL; }
    for (uint32_t i = 0u; i < n_blocks; ++i) {
        int32_t bid = kont_seq_append_new_block(seq);
        if (bid < 0) { kont_seq_release_all(seq); kont_arena_destroy(arena); return 0ULL; }
        arena->slab_mem[(size_t)bid * (size_t)block_bytes] = (uint8_t)(i & 0xFFu);
    }
    for (uint32_t c = 0u; c < cycles; ++c) {
        kont_offload_seq_t *off = kont_seq_offload_to_dram(seq);
        if (!off) { kont_arena_destroy(arena); return 0ULL; }
        seq = kont_seq_restore_from_dram(arena, off, n_blocks);
        kont_offload_seq_destroy(off);
        if (!seq) { kont_arena_destroy(arena); return 0ULL; }
        int32_t b0 = kont_seq_block_at(seq, c % n_blocks);
        if (b0 >= 0) checksum += (uint64_t)arena->slab_mem[(size_t)b0 * (size_t)block_bytes] + 1ULL;
    }
    kont_seq_release_all(seq);
    kont_arena_destroy(arena);
    return checksum;
}

uint32_t kont_offload_seq_block_count(const kont_offload_seq_t *off) {
    return off ? off->num_blocks : 0u;
}

uint32_t kont_arena_dram_live_blocks(kont_arena_t *arena) {
    if (!arena) return 0u;
    return atomic_load_explicit(&arena->dram_live_blocks, memory_order_acquire);
}

uint64_t kont_arena_offloaded_blocks(kont_arena_t *arena) {
    if (!arena) return 0ULL;
    return atomic_load_explicit(&arena->offloaded_blocks, memory_order_acquire);
}

uint64_t kont_arena_restored_blocks(kont_arena_t *arena) {
    if (!arena) return 0ULL;
    return atomic_load_explicit(&arena->restored_blocks, memory_order_acquire);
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

int32_t kont_bitset_apply_and_argmax_f32(const kont_bitset_t *bs, float *logits, uint32_t vocab_size) {
    int32_t best_tok = -1;
    float best_val = -FLT_MAX;
    if (!bs) {
        for (uint32_t v = 0; v < vocab_size; ++v) {
            if (logits[v] > best_val) {
                best_val = logits[v];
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
            if (idx < vocab_size && logits[idx] > best_val) {
                best_val = logits[idx];
                best_tok = (int32_t)idx;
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
