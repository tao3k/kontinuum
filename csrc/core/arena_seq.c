/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * O(1) Copy-on-Write Sequence & Shared Prefix-Segment Lifecycle
 * (extracted from `arena.c`).
 */

#include "kont_internal.h"

#include <stdlib.h>
#include <string.h>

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

static inline int seq_inherit_qwen4_sess(kont_seq_t *child, const kont_seq_t *parent) {
    child->qwen4_sess = NULL;
    if (parent && parent->qwen4_sess) {
        child->qwen4_sess = kont_qwen4_session_clone(parent->qwen4_sess);
        if (!child->qwen4_sess) return 0;
    }
    return 1;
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

static _Atomic uint64_t g_ssm_inplace_borrows = 0ULL;

uint64_t kont_arena_ssm_inplace_borrows(void) {
    return atomic_load_explicit(&g_ssm_inplace_borrows, memory_order_relaxed);
}

int32_t kont_seq_ssm_is_sole_owner(const kont_seq_t *seq) {
    if (!seq || !seq->arena || !seq->arena->ssm_pool || seq->ssm_slot_id < 0) return 0;
    return (kont_slab_refcount(seq->arena->ssm_pool, seq->ssm_slot_id) == 1u) ? 1 : 0;
}

/* Stage XVIII: Move a sole-owner (`refcount == 1` pre-fork, hence `== 2` right after
 * `kont_seq_fork(parent)`) decoupled SSM slot from `parent` onto speculative scratch
 * `child` in O(1) — zero extra SSM slab allocation and zero 74.8 MiB CPU memcpy! */
int32_t kont_seq_take_sole_ssm_slot(kont_seq_t *child, kont_seq_t *parent) {
    if (!child || !parent || child == parent || !parent->arena || child->arena != parent->arena) return 0;
    kont_arena_t *sp = parent->arena->ssm_pool;
    if (!sp || parent->ssm_slot_id < 0 || child->ssm_slot_id != parent->ssm_slot_id) return 0;
    if (kont_slab_refcount(sp, parent->ssm_slot_id) != 2u) return 0;
    (void)kont_slab_release(sp, parent->ssm_slot_id);
    parent->ssm_slot_id = -1;
    atomic_fetch_add_explicit(&g_ssm_inplace_borrows, 1ULL, memory_order_relaxed);
    return 1;
}

/* Stage XVIII: O(1) ownership move of a decoupled SSM slot (`dst` must hold no slot). */
int32_t kont_seq_restore_ssm_slot(kont_seq_t *dst, kont_seq_t *src) {
    if (!dst || !src || dst == src || !src->arena || dst->arena != src->arena) return 0;
    if (!src->arena->ssm_pool || dst->ssm_slot_id >= 0 || src->ssm_slot_id < 0) return 0;
    dst->ssm_slot_id = src->ssm_slot_id;
    src->ssm_slot_id = -1;
    return 1;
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
        if (!seq_inherit_qwen4_sess(child, parent)) { kont_seq_release_all(child); return NULL; }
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
        if (!seq_inherit_qwen4_sess(child, parent)) { kont_seq_release_all(child); return NULL; }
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
        if (!seq_inherit_qwen4_sess(child, parent)) { kont_seq_release_all(child); return NULL; }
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
        if (!seq_inherit_qwen4_sess(child, parent)) { kont_seq_release_all(child); return NULL; }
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
    if (!seq_inherit_qwen4_sess(child, parent)) { kont_seq_release_all(child); return NULL; }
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
    if (!seq_inherit_qwen4_sess(child, parent)) {
        kont_seq_release_all(child);
        return NULL;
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
    if (dst_seq->qwen4_sess) {
        kont_qwen4_session_destroy(dst_seq->qwen4_sess);
        dst_seq->qwen4_sess = NULL;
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
    dst_seq->qwen4_sess          = committed->qwen4_sess;
    committed->qwen4_sess        = NULL;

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
    if (seq->qwen4_sess) {
        kont_qwen4_session_destroy(seq->qwen4_sess);
        seq->qwen4_sess = NULL;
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
