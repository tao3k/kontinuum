/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable POSIX C11 Two-Tier HBM<->Host-DRAM Slab Pool & Phase Q1
 * COW-Preserving Deduplicated Offload / Re-Convergent Restore Engine
 * (ADR-0011 Part II & ADR-0012; Quint Specs #20--#21; Lean 4 Thms 66--70).
 */

#include "kont_internal.h"

#include <stdlib.h>
#include <string.h>
#include <unistd.h>

void kont_arena_dram_init(kont_arena_t *a) {
    pthread_mutex_init(&a->dram_pool_mu, NULL);
    a->dram_pool_enabled = 1;
    a->dram_cow_dedup_enabled = 1;
    uint32_t def_cap = a->max_blocks * 4u;
    if (def_cap < 4096u) def_cap = 4096u;
    uint32_t max_cap = KONT_DRAM_POOL_MAX_CHUNKS * KONT_DRAM_POOL_CHUNK_SLABS;
    if (def_cap > max_cap) def_cap = max_cap;
    a->dram_pool_cap = def_cap;
    atomic_init(&a->dram_pool_hits, 0);
    atomic_init(&a->dram_pool_misses, 0);
    atomic_init(&a->dram_dedup_offload_hits, 0);
    atomic_init(&a->dram_reconverge_restore_hits, 0);
}

void kont_arena_dram_destroy(kont_arena_t *arena) {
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
    free(arena->dram_slot_ref);
    arena->dram_slot_ref = NULL;
    free(arena->dram_to_hbm_bid);
    arena->dram_to_hbm_bid = NULL;
    free(arena->dram_to_hbm_gen);
    arena->dram_to_hbm_gen = NULL;
    pthread_mutex_unlock(&arena->dram_pool_mu);
    pthread_mutex_destroy(&arena->dram_pool_mu);
}

void kont_arena_clear_hbm_dram_link(kont_arena_t *a, int32_t bid) {
    if (!a || bid < 0 || (uint32_t)bid >= a->max_blocks) return;
    /* Lock-free fast path: skip mutex whenever HBM slab has no active DRAM mirror. */
    if (atomic_load_explicit(&a->meta[bid].dram_slot, memory_order_acquire) < 0) return;
    pthread_mutex_lock(&a->dram_pool_mu);
    int32_t sid = atomic_load_explicit(&a->meta[bid].dram_slot, memory_order_acquire);
    if (sid >= 0) {
        if (a->dram_to_hbm_bid && (uint32_t)sid < a->dram_pool_cap &&
            a->dram_to_hbm_bid[sid] == bid) {
            a->dram_to_hbm_bid[sid] = -1;
            a->dram_to_hbm_gen[sid] = 0ULL;
        }
        atomic_store_explicit(&a->meta[bid].dram_slot, -1, memory_order_release);
    }
    pthread_mutex_unlock(&a->dram_pool_mu);
}

static inline uint8_t *kont_dram_slot_ptr(const kont_arena_t *a, int32_t slot_id) {
    uint32_t uid = (uint32_t)slot_id;
    uint32_t cid = uid / KONT_DRAM_POOL_CHUNK_SLABS;
    uint32_t loc = uid % KONT_DRAM_POOL_CHUNK_SLABS;
    return a->dram_pool_chunks[cid] + (size_t)loc * (size_t)a->bytes_per_block;
}

static int kont_dram_ensure_meta_locked(kont_arena_t *a) {
    if (!a->dram_pool_free_stack) {
        a->dram_pool_free_stack = (int32_t *)malloc((size_t)a->dram_pool_cap * sizeof(int32_t));
        if (!a->dram_pool_free_stack) return 0;
    }
    if (!a->dram_slot_ref) {
        a->dram_slot_ref = (uint32_t *)calloc(a->dram_pool_cap, sizeof(uint32_t));
        if (!a->dram_slot_ref) return 0;
    }
    if (!a->dram_to_hbm_bid) {
        a->dram_to_hbm_bid = (int32_t *)malloc((size_t)a->dram_pool_cap * sizeof(int32_t));
        if (!a->dram_to_hbm_bid) return 0;
        for (uint32_t i = 0u; i < a->dram_pool_cap; ++i) a->dram_to_hbm_bid[i] = -1;
    }
    if (!a->dram_to_hbm_gen) {
        a->dram_to_hbm_gen = (uint64_t *)calloc(a->dram_pool_cap, sizeof(uint64_t));
        if (!a->dram_to_hbm_gen) return 0;
    }
    return 1;
}

static uint32_t kont_dram_pool_grow_locked(kont_arena_t *a, uint32_t need_free) {
    uint32_t grown = 0u;
    if (!kont_dram_ensure_meta_locked(a)) return 0u;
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
            uint32_t sid = base_id + j;
            a->dram_slot_ref[sid] = 0u;
            a->dram_to_hbm_bid[sid] = -1;
            a->dram_to_hbm_gen[sid] = 0ULL;
            a->dram_pool_free_stack[a->dram_pool_free_top++] = (int32_t)sid;
        }
        a->dram_pool_alloc_blocks += KONT_DRAM_POOL_CHUNK_SLABS;
        grown += KONT_DRAM_POOL_CHUNK_SLABS;
    }
    if (grown > 0u) {
        atomic_fetch_add_explicit(&a->dram_pool_misses, (uint64_t)grown, memory_order_relaxed);
    }
    return grown;
}

static inline int kont_hbm_has_live_dram_mirror_locked(const kont_arena_t *a, int32_t bid,
                                                       uint64_t cur_gen, int32_t *out_sid) {
    int32_t sid = atomic_load_explicit(&a->meta[bid].dram_slot, memory_order_acquire);
    if (sid >= 0 && (uint32_t)sid < a->dram_pool_cap &&
        a->dram_slot_ref && a->dram_slot_ref[sid] > 0u &&
        a->dram_to_hbm_bid && a->dram_to_hbm_bid[sid] == bid &&
        a->dram_to_hbm_gen && a->dram_to_hbm_gen[sid] == cur_gen) {
        *out_sid = sid;
        return 1;
    }
    return 0;
}

kont_offload_seq_t *kont_seq_offload_begin(kont_seq_t *seq) {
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

    int used_pool = 0;
    uint32_t physical_new_dram = 0u;
    uint32_t dedup_hits = 0u;

    /* Phase P1 + Q1 + ADR-0013 Stage 3A fast path: O(1) COW-slab deduplication & slot reservation
     * with ZERO memcpy on the scheduler thread and ZERO premature mirror link publication! */
    if (a->dram_pool_enabled && nblks <= a->dram_pool_cap) {
        int32_t *sids = (int32_t *)malloc((size_t)nblks * sizeof(int32_t));
        uint8_t *need_copy = (uint8_t *)calloc(nblks, sizeof(uint8_t));
        uint64_t *saved_gen = (uint64_t *)malloc((size_t)nblks * sizeof(uint64_t));
        if (sids && need_copy && saved_gen) {
            int dedup_on = a->dram_cow_dedup_enabled ? 1 : 0;
            pthread_mutex_lock(&a->dram_pool_mu);
            uint32_t free_before = a->dram_pool_free_top;
            uint32_t fresh_needed = 0u;
            for (uint32_t i = 0u; i < nblks; ++i) {
                int32_t bid = seq->block_ids[i];
                uint64_t g = atomic_load_explicit(&a->meta[bid].gen, memory_order_acquire);
                saved_gen[i] = g;
                int32_t existing = -1;
                if (dedup_on && kont_hbm_has_live_dram_mirror_locked(a, bid, g, &existing)) {
                    sids[i] = existing;
                    need_copy[i] = 0u;
                } else {
                    sids[i] = -1;
                    need_copy[i] = 1u;
                    fresh_needed++;
                }
            }
            if (fresh_needed > 0u && a->dram_pool_free_top < fresh_needed) {
                (void)kont_dram_pool_grow_locked(a, fresh_needed);
            }
            if (a->dram_pool_free_top >= fresh_needed &&
                (fresh_needed == 0u || kont_dram_ensure_meta_locked(a))) {
                for (uint32_t i = 0u; i < nblks; ++i) {
                    if (need_copy[i] == 0u) {
                        a->dram_slot_ref[sids[i]]++;
                        dedup_hits++;
                    } else {
                        int32_t sid = a->dram_pool_free_stack[--a->dram_pool_free_top];
                        a->dram_slot_ref[sid] = 1u;
                        a->dram_to_hbm_bid[sid] = -1;
                        a->dram_to_hbm_gen[sid] = 0ULL;
                        sids[i] = sid;
                    }
                }
                used_pool = 1;
                physical_new_dram = fresh_needed;
                uint32_t warm_hits = (free_before >= fresh_needed) ? fresh_needed : free_before;
                if (warm_hits > 0u) {
                    atomic_fetch_add_explicit(&a->dram_pool_hits, (uint64_t)warm_hits, memory_order_relaxed);
                }
                if (dedup_hits > 0u) {
                    atomic_fetch_add_explicit(&a->dram_dedup_offload_hits, (uint64_t)dedup_hits, memory_order_acq_rel);
                }
                if (physical_new_dram > 0u) {
                    atomic_fetch_add_explicit(&a->dram_live_blocks, physical_new_dram, memory_order_acq_rel);
                }
            }
            pthread_mutex_unlock(&a->dram_pool_mu);

            if (used_pool) {
                off->pool_slot_ids = sids;
                off->from_pool = 1u;
                off->need_copy = need_copy;
                off->saved_gen = saved_gen;
                off->physical_new_dram = physical_new_dram;
            } else {
                free(sids);
                free(need_copy);
                free(saved_gen);
            }
        } else {
            free(sids);
            free(need_copy);
            free(saved_gen);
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
        off->dram_mem = buf;
        off->from_pool = 0u;
        off->physical_new_dram = nblks;
        atomic_fetch_add_explicit(&a->dram_live_blocks, nblks, memory_order_acq_rel);
    }

    off->arena = a;
    off->num_blocks = nblks;
    off->bytes_per_block = a->bytes_per_block;
    off->copied_cursor = 0u;
    off->staging = 1u;
    return off;
}

int32_t kont_seq_offload_copy_slice(kont_offload_seq_t *off, const kont_seq_t *seq,
                                    uint32_t start_blk, uint32_t count) {
    if (!off || !off->arena || !seq || !off->staging) return -1;
    if (seq->arena != off->arena || seq->num_blocks != off->num_blocks) return -1;
    if (start_blk > off->num_blocks) return -1;
    kont_arena_t *a = off->arena;
    size_t bsz = (size_t)a->bytes_per_block;
    uint32_t end_blk = start_blk + count;
    if (end_blk < start_blk || end_blk > off->num_blocks) end_blk = off->num_blocks;
    int32_t copied = 0;
    for (uint32_t i = start_blk; i < end_blk; ++i) {
        int32_t bid = seq->block_ids[i];
        if (bid < 0 || (uint32_t)bid >= a->max_blocks) return -1;
        if (off->from_pool) {
            if (off->need_copy && off->need_copy[i]) {
                memcpy(kont_dram_slot_ptr(a, off->pool_slot_ids[i]),
                       a->slab_mem + (size_t)bid * bsz, bsz);
                copied++;
            }
        } else {
            memcpy(off->dram_mem + (size_t)i * bsz,
                   a->slab_mem + (size_t)bid * bsz, bsz);
            copied++;
        }
    }
    if (end_blk > off->copied_cursor) {
        off->copied_cursor = end_blk;
    }
    return copied;
}

int32_t kont_seq_offload_commit(kont_offload_seq_t *off, kont_seq_t *seq) {
    if (!off || !off->arena || !seq || !off->staging) return 0;
    if (seq->arena != off->arena || seq->num_blocks != off->num_blocks) return 0;
    /* Quint Spec #23 `invNoUseBeforeSliceComplete`: refuse commit before all slices finish! */
    if (off->copied_cursor < off->num_blocks) return 0;
    kont_arena_t *a = off->arena;
    uint32_t nblks = off->num_blocks;

    /* Publish HBM<->DRAM mirror link AFTER all slices complete, ONLY for slabs still held
     * by another sibling in HBM (`refcount > 1`) with unchanged generation! */
    if (off->from_pool && a->dram_cow_dedup_enabled && off->physical_new_dram > 0u &&
        off->need_copy && off->saved_gen && off->pool_slot_ids) {
        atomic_thread_fence(memory_order_release);
        pthread_mutex_lock(&a->dram_pool_mu);
        for (uint32_t i = 0u; i < nblks; ++i) {
            if (!off->need_copy[i]) continue;
            int32_t bid = seq->block_ids[i];
            int32_t sid = off->pool_slot_ids[i];
            if (bid >= 0 && (uint32_t)bid < a->max_blocks &&
                sid >= 0 && (uint32_t)sid < a->dram_pool_cap &&
                kont_seq_block_is_shared(seq, i) &&
                atomic_load_explicit(&a->meta[bid].gen, memory_order_acquire) == off->saved_gen[i] &&
                atomic_load_explicit(&a->meta[bid].dram_slot, memory_order_acquire) < 0) {
                a->dram_to_hbm_bid[sid] = bid;
                a->dram_to_hbm_gen[sid] = off->saved_gen[i];
                atomic_store_explicit(&a->meta[bid].dram_slot, sid, memory_order_release);
            }
        }
        pthread_mutex_unlock(&a->dram_pool_mu);
    }
    if (off->physical_new_dram > 0u) {
        atomic_fetch_add_explicit(&a->offloaded_blocks, (uint64_t)off->physical_new_dram, memory_order_acq_rel);
    }
    free(off->need_copy);
    off->need_copy = NULL;
    free(off->saved_gen);
    off->saved_gen = NULL;
    off->staging = 0u;
    kont_seq_release_all(seq);
    return 1;
}

kont_offload_seq_t *kont_seq_offload_to_dram(kont_seq_t *seq) {
    kont_offload_seq_t *off = kont_seq_offload_begin(seq);
    if (!off) return NULL;
    if (kont_seq_offload_copy_slice(off, seq, 0u, off->num_blocks) < 0 ||
        !kont_seq_offload_commit(off, seq)) {
        kont_offload_seq_destroy(off);
        return NULL;
    }
    return off;
}

uint32_t kont_offload_seq_restore_new_hbm_blocks(kont_arena_t *arena, const kont_offload_seq_t *off) {
    if (!arena || !off || off->num_blocks == 0u) return 0u;
    if (!off->from_pool || !off->pool_slot_ids || !arena->dram_cow_dedup_enabled) {
        return off->num_blocks;
    }
    uint32_t need_new = 0u;
    pthread_mutex_lock(&arena->dram_pool_mu);
    for (uint32_t i = 0u; i < off->num_blocks; ++i) {
        int32_t sid = off->pool_slot_ids[i];
        int reconv = 0;
        if (sid >= 0 && (uint32_t)sid < arena->dram_pool_cap &&
            arena->dram_to_hbm_bid && arena->dram_to_hbm_gen) {
            int32_t bid = arena->dram_to_hbm_bid[sid];
            uint64_t g = arena->dram_to_hbm_gen[sid];
            if (bid >= 0 && (uint32_t)bid < arena->max_blocks &&
                atomic_load_explicit(&arena->meta[bid].refcount, memory_order_acquire) > 0u &&
                atomic_load_explicit(&arena->meta[bid].gen, memory_order_acquire) == g) {
                reconv = 1;
            }
        }
        if (!reconv) need_new++;
    }
    pthread_mutex_unlock(&arena->dram_pool_mu);
    return need_new;
}

kont_seq_t *kont_seq_reserve_for_restore(kont_arena_t *arena,
                                         const kont_offload_seq_t *off,
                                         uint32_t max_blocks) {
    if (!arena || !off || off->num_blocks == 0u) return NULL;
    if (off->from_pool ? !off->pool_slot_ids : !off->dram_mem) return NULL;
    if (off->bytes_per_block != arena->bytes_per_block || max_blocks < off->num_blocks) return NULL;
    kont_seq_t *seq = kont_seq_create(arena, max_blocks);
    if (!seq) return NULL;

    uint32_t nblks = off->num_blocks;
    int try_reconverge = (off->from_pool && arena->dram_cow_dedup_enabled) ? 1 : 0;
    if (try_reconverge) {
        seq->restore_reconverged = (uint8_t *)calloc(nblks, sizeof(uint8_t));
        if (!seq->restore_reconverged) {
            kont_seq_release_all(seq);
            return NULL;
        }
    }

    uint32_t reconv_hits = 0u;
    if (try_reconverge) {
        /* ADR-0044 deadlock fix (CBMC #12 `MUTANT_HOLD_MU_ACROSS_RETAIN`):
         * Snapshot `(dram_to_hbm_bid, dram_to_hbm_gen)` under `dram_pool_mu`,
         * release `dram_pool_mu`, and THEN execute lock-free
         * `kont_slab_retain_if_live_gen`. Holding non-recursive `dram_pool_mu`
         * across `retain_if_live_gen` could self-deadlock if post-CAS gen
         * mismatch triggers `kont_slab_release -> kont_arena_clear_hbm_dram_link`. */
        uint64_t *cand_gens = (uint64_t *)malloc((size_t)nblks * sizeof(uint64_t));
        if (!cand_gens) {
            kont_seq_release_all(seq);
            return NULL;
        }
        pthread_mutex_lock(&arena->dram_pool_mu);
        for (uint32_t i = 0u; i < nblks; ++i) {
            int32_t sid = off->pool_slot_ids[i];
            int32_t cand = -1;
            uint64_t expected_gen = 0ULL;
            if (sid >= 0 && (uint32_t)sid < arena->dram_pool_cap &&
                arena->dram_to_hbm_bid && arena->dram_to_hbm_gen) {
                cand = arena->dram_to_hbm_bid[sid];
                expected_gen = arena->dram_to_hbm_gen[sid];
            }
            seq->block_ids[i] = cand;
            cand_gens[i] = expected_gen;
        }
        pthread_mutex_unlock(&arena->dram_pool_mu);

        for (uint32_t i = 0u; i < nblks; ++i) {
            int32_t cand = seq->block_ids[i];
            if (cand >= 0 && kont_slab_retain_if_live_gen(arena, cand, cand_gens[i])) {
                seq->block_ids[i] = cand;
                seq->restore_reconverged[i] = 1u;
                reconv_hits++;
            } else {
                seq->block_ids[i] = -1;
                seq->restore_reconverged[i] = 0u;
            }
        }
        free(cand_gens);
    } else {
        for (uint32_t i = 0u; i < nblks; ++i) {
            seq->block_ids[i] = -1;
        }
    }

    /* Allocate fresh HBM slabs ONLY for non-reconverged blocks; roll back cleanly on OOM. */
    for (uint32_t i = 0u; i < nblks; ++i) {
        if (seq->block_ids[i] >= 0) continue;
        int32_t bid = kont_slab_alloc(arena);
        if (bid < 0) {
            for (uint32_t j = 0u; j < nblks; ++j) {
                if (seq->block_ids[j] >= 0) {
                    kont_slab_release(arena, seq->block_ids[j]);
                    seq->block_ids[j] = -1;
                }
            }
            seq->num_blocks = 0u;
            kont_seq_release_all(seq);
            return NULL;
        }
        atomic_store_explicit(&arena->meta[bid].tier, KONT_TIER_HBM, memory_order_release);
        seq->block_ids[i] = bid;
    }
    seq->num_blocks = nblks;
    if (reconv_hits > 0u) {
        atomic_fetch_add_explicit(&arena->dram_reconverge_restore_hits,
                                  (uint64_t)reconv_hits, memory_order_acq_rel);
    }
    return seq;
}

int32_t kont_seq_copy_dram_slice(kont_seq_t *dst_seq,
                                 const kont_offload_seq_t *off,
                                 uint32_t start_blk,
                                 uint32_t count) {
    if (!dst_seq || !dst_seq->arena || !off) return 0;
    if (off->from_pool ? !off->pool_slot_ids : !off->dram_mem) return 0;
    kont_arena_t *arena = dst_seq->arena;
    if (dst_seq->num_blocks != off->num_blocks || off->bytes_per_block != arena->bytes_per_block) return 0;
    if (start_blk > off->num_blocks) return 0;
    size_t bsz = (size_t)arena->bytes_per_block;
    uint32_t end_blk = start_blk + count;
    if (end_blk < start_blk || end_blk > off->num_blocks) end_blk = off->num_blocks;
    uint32_t copied = 0u;
    for (uint32_t i = start_blk; i < end_blk; ++i) {
        int32_t bid = dst_seq->block_ids[i];
        if (bid < 0 || (uint32_t)bid >= arena->max_blocks) return 0;
        if (dst_seq->restore_reconverged && dst_seq->restore_reconverged[i]) {
            /* Phase Q1: O(1) COW-reconverged HBM slab already holds identical immutable bytes! */
            continue;
        }
        const uint8_t *src = off->from_pool
            ? kont_dram_slot_ptr(arena, off->pool_slot_ids[i])
            : (off->dram_mem + (size_t)i * bsz);
        memcpy(arena->slab_mem + (size_t)bid * bsz, src, bsz);
        copied++;
    }
    if (copied > 0u) {
        atomic_fetch_add_explicit(&arena->restored_blocks, (uint64_t)copied, memory_order_acq_rel);
    }
    /* Quint Specs #21 & #23 (`invNoPrematureMirrorPublish`):
     * Publish `dram_to_hbm` links ONLY when the FINAL slice (`end_blk == off->num_blocks`)
     * finishes, and ONLY for DRAM slots still shared with another sibling (`dram_slot_ref > 1`)! */
    if (end_blk == off->num_blocks && off->from_pool && arena->dram_cow_dedup_enabled) {
        atomic_thread_fence(memory_order_release);
        pthread_mutex_lock(&arena->dram_pool_mu);
        for (uint32_t i = 0u; i < off->num_blocks; ++i) {
            if (dst_seq->restore_reconverged && dst_seq->restore_reconverged[i]) continue;
            int32_t sid = off->pool_slot_ids[i];
            int32_t bid = dst_seq->block_ids[i];
            if (sid >= 0 && (uint32_t)sid < arena->dram_pool_cap &&
                arena->dram_slot_ref && arena->dram_slot_ref[sid] > 1u &&
                arena->dram_to_hbm_bid && arena->dram_to_hbm_bid[sid] < 0 &&
                atomic_load_explicit(&arena->meta[bid].refcount, memory_order_acquire) > 0u &&
                atomic_load_explicit(&arena->meta[bid].dram_slot, memory_order_acquire) < 0) {
                arena->dram_to_hbm_bid[sid] = bid;
                arena->dram_to_hbm_gen[sid] = atomic_load_explicit(&arena->meta[bid].gen, memory_order_acquire);
                atomic_store_explicit(&arena->meta[bid].dram_slot, sid, memory_order_release);
            }
        }
        pthread_mutex_unlock(&arena->dram_pool_mu);
    }
    return 1;
}

int32_t kont_seq_copy_dram_into_reserved(kont_seq_t *dst_seq,
                                         const kont_offload_seq_t *off) {
    if (!off) return 0;
    return kont_seq_copy_dram_slice(dst_seq, off, 0u, off->num_blocks);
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
            uint32_t freed_slots = 0u;
            pthread_mutex_lock(&a->dram_pool_mu);
            for (uint32_t i = 0u; i < off->num_blocks; ++i) {
                int32_t sid = off->pool_slot_ids[i];
                if (sid < 0 || (uint32_t)sid >= a->dram_pool_cap) continue;
                if (a->dram_slot_ref && a->dram_slot_ref[sid] > 0u) {
                    a->dram_slot_ref[sid]--;
                    if (a->dram_slot_ref[sid] == 0u) {
                        /* Last offloaded holder released: break mirror link & recycle slot! */
                        if (a->dram_to_hbm_bid) {
                            int32_t bid = a->dram_to_hbm_bid[sid];
                            if (bid >= 0 && (uint32_t)bid < a->max_blocks &&
                                atomic_load_explicit(&a->meta[bid].dram_slot, memory_order_acquire) == sid) {
                                atomic_store_explicit(&a->meta[bid].dram_slot, -1, memory_order_release);
                            }
                            a->dram_to_hbm_bid[sid] = -1;
                            a->dram_to_hbm_gen[sid] = 0ULL;
                        }
                        if (a->dram_pool_free_stack && a->dram_pool_free_top < a->dram_pool_alloc_blocks) {
                            a->dram_pool_free_stack[a->dram_pool_free_top++] = sid;
                        }
                        freed_slots++;
                    }
                }
            }
            if (freed_slots > 0u) {
                atomic_fetch_sub_explicit(&a->dram_live_blocks, freed_slots, memory_order_acq_rel);
            }
            pthread_mutex_unlock(&a->dram_pool_mu);
        } else {
            atomic_fetch_sub_explicit(&a->dram_live_blocks, off->num_blocks, memory_order_acq_rel);
        }
    }
    free(off->need_copy);
    free(off->saved_gen);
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
        uint32_t rem = c % KONT_DRAM_POOL_CHUNK_SLABS;
        if (rem != 0u && c + (KONT_DRAM_POOL_CHUNK_SLABS - rem) <= max_cap) {
            c += (KONT_DRAM_POOL_CHUNK_SLABS - rem);
        }
        if (c != arena->dram_pool_cap) {
            free(arena->dram_pool_free_stack);
            arena->dram_pool_free_stack = NULL;
            free(arena->dram_slot_ref);
            arena->dram_slot_ref = NULL;
            free(arena->dram_to_hbm_bid);
            arena->dram_to_hbm_bid = NULL;
            free(arena->dram_to_hbm_gen);
            arena->dram_to_hbm_gen = NULL;
            arena->dram_pool_cap = c;
        }
    }
    pthread_mutex_unlock(&arena->dram_pool_mu);
}

void kont_arena_set_dram_cow_dedup(kont_arena_t *arena, int32_t enabled) {
    if (!arena) return;
    pthread_mutex_lock(&arena->dram_pool_mu);
    arena->dram_cow_dedup_enabled = enabled ? 1 : 0;
    pthread_mutex_unlock(&arena->dram_pool_mu);
}

uint32_t kont_arena_trim_dram_pool(kont_arena_t *arena) {
    if (!arena) return 0u;
    pthread_mutex_lock(&arena->dram_pool_mu);
    /* Quint Specs #20--#21: strictly refuse trim if any DRAM block is live! */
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
    for (uint32_t i = 0u; i < arena->max_blocks; ++i) {
        atomic_store_explicit(&arena->meta[i].dram_slot, -1, memory_order_release);
    }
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

uint64_t kont_arena_dram_dedup_offload_hits(kont_arena_t *arena) {
    if (!arena) return 0ULL;
    return atomic_load_explicit(&arena->dram_dedup_offload_hits, memory_order_acquire);
}

uint64_t kont_arena_dram_reconverge_restore_hits(kont_arena_t *arena) {
    if (!arena) return 0ULL;
    return atomic_load_explicit(&arena->dram_reconverge_restore_hits, memory_order_acquire);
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

