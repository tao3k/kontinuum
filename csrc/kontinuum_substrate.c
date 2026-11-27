/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 */

#include "kontinuum_substrate.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define KONT_CACHELINE 64

int kont_backend_kind(void) {
#if defined(KONT_ENABLE_CUDA)
    return KONT_BACKEND_CUDA_VMM;
#elif defined(KONT_ENABLE_METAL)
    return KONT_BACKEND_METAL;
#else
    return KONT_BACKEND_CPU_C11;
#endif
}

/* =========================================================================
 * 1. Off-Heap Linear KV/Tensor Slab Arena (C11 Atomic Refcounts)
 * ========================================================================= */

typedef struct {
    _Atomic uint32_t refcount;
    _Atomic int32_t  tier;
    uint32_t         slot_index;
    uint32_t         _pad;
} kont_slab_meta_t;

struct kont_arena {
    uint32_t          max_blocks;
    uint32_t          bytes_per_block;
    _Atomic uint32_t  live_blocks;
    uint32_t          scan_cursor;
    kont_slab_meta_t *meta;
    uint8_t          *slab_mem; /* Cache-line aligned off-heap memory (CUDA VMM hook point). */
};

kont_arena_t *kont_arena_create(uint32_t max_blocks, uint32_t bytes_per_block) {
    if (max_blocks == 0 || bytes_per_block == 0) return NULL;
    kont_arena_t *a = (kont_arena_t *)calloc(1, sizeof(kont_arena_t));
    if (!a) return NULL;
    a->max_blocks = max_blocks;
    a->bytes_per_block = bytes_per_block;
    atomic_init(&a->live_blocks, 0);
    a->scan_cursor = 0;
    a->meta = (kont_slab_meta_t *)calloc(max_blocks, sizeof(kont_slab_meta_t));
    if (!a->meta) {
        free(a);
        return NULL;
    }
    void *mem = NULL;
    size_t total_bytes = (size_t)max_blocks * (size_t)bytes_per_block;
    if (posix_memalign(&mem, KONT_CACHELINE, total_bytes) != 0 || !mem) {
        free(a->meta);
        free(a);
        return NULL;
    }
    memset(mem, 0, total_bytes);
    a->slab_mem = (uint8_t *)mem;
    for (uint32_t i = 0; i < max_blocks; ++i) {
        atomic_init(&a->meta[i].refcount, 0);
        atomic_init(&a->meta[i].tier, KONT_TIER_HBM);
        a->meta[i].slot_index = i;
    }
    return a;
}

void kont_arena_destroy(kont_arena_t *arena) {
    if (!arena) return;
    free(arena->slab_mem);
    free(arena->meta);
    free(arena);
}

int32_t kont_slab_alloc(kont_arena_t *arena) {
    if (!arena) return -1;
    uint32_t n = arena->max_blocks;
    for (uint32_t probe = 0; probe < n; ++probe) {
        uint32_t idx = (arena->scan_cursor + probe) % n;
        uint32_t expected = 0;
        if (atomic_compare_exchange_strong_explicit(
                &arena->meta[idx].refcount, &expected, 1,
                memory_order_acq_rel, memory_order_relaxed)) {
            atomic_store_explicit(&arena->meta[idx].tier, KONT_TIER_HBM, memory_order_release);
            atomic_fetch_add_explicit(&arena->live_blocks, 1, memory_order_relaxed);
            arena->scan_cursor = (idx + 1) % n;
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
        atomic_fetch_sub_explicit(&arena->live_blocks, 1, memory_order_relaxed);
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

uint32_t kont_arena_live_blocks(kont_arena_t *arena) {
    if (!arena) return 0;
    return atomic_load_explicit(&arena->live_blocks, memory_order_acquire);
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
 * 3. Batch-Invariant Deterministic FP32 RMSNorm (Fixed Pairwise Reduction)
 *    Guarantees bit-exact identical IEEE-754 output across batch=1 and batch=N.
 * ========================================================================= */

static float pairwise_sum_sq_f32(const float *x, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n == 0) return 0.0f;
    if (n == 1) return x[lo] * x[lo];
    if (n == 2) return (x[lo] * x[lo]) + (x[lo + 1] * x[lo + 1]);
    uint32_t mid = lo + (n / 2);
    return pairwise_sum_sq_f32(x, lo, mid) + pairwise_sum_sq_f32(x, mid, hi);
}

static void deterministic_rmsnorm_row_f32(const float *x, const float *w, float *out,
                                          uint32_t dim, float eps) {
    /* Fixed reduction topology independent of batch size or warp scheduling. */
    float sum_sq = pairwise_sum_sq_f32(x, 0, dim);
    float inv_rms = 1.0f / sqrtf((sum_sq / (float)dim) + eps);
    for (uint32_t i = 0; i < dim; ++i) {
        out[i] = (x[i] * inv_rms) * w[i];
    }
}

int32_t kont_verify_batch_invariance_f32(uint32_t hidden_dim, uint32_t batch_size) {
    if (hidden_dim == 0 || batch_size == 0) return 0;
    float *row0 = (float *)malloc((size_t)hidden_dim * sizeof(float));
    float *w    = (float *)malloc((size_t)hidden_dim * sizeof(float));
    float *out1 = (float *)malloc((size_t)hidden_dim * sizeof(float));
    float *batch_in  = (float *)malloc((size_t)batch_size * (size_t)hidden_dim * sizeof(float));
    float *batch_out = (float *)malloc((size_t)batch_size * (size_t)hidden_dim * sizeof(float));
    if (!row0 || !w || !out1 || !batch_in || !batch_out) {
        free(row0); free(w); free(out1); free(batch_in); free(batch_out);
        return 0;
    }

    for (uint32_t i = 0; i < hidden_dim; ++i) {
        row0[i] = sinf((float)(i + 1) * 0.137f) * 2.5f;
        w[i]    = 0.75f + 0.25f * cosf((float)(i + 3) * 0.091f);
    }
    for (uint32_t b = 0; b < batch_size; ++b) {
        for (uint32_t i = 0; i < hidden_dim; ++i) {
            batch_in[b * hidden_dim + i] = (b == 0 || b == batch_size - 1)
                ? row0[i]
                : (row0[i] * (float)(b + 1) * 0.37f);
        }
    }

    /* Run batch=1 reference vs batch=N execution and assert bit-for-bit equality (0 ULP). */
    deterministic_rmsnorm_row_f32(row0, w, out1, hidden_dim, 1e-6f);
    for (uint32_t b = 0; b < batch_size; ++b) {
        deterministic_rmsnorm_row_f32(&batch_in[b * hidden_dim], w,
                                      &batch_out[b * hidden_dim], hidden_dim, 1e-6f);
    }

    int eq_first = (memcmp(out1, &batch_out[0], (size_t)hidden_dim * sizeof(float)) == 0);
    int eq_last  = (memcmp(out1, &batch_out[(batch_size - 1) * hidden_dim],
                           (size_t)hidden_dim * sizeof(float)) == 0);

    free(row0); free(w); free(out1); free(batch_in); free(batch_out);
    return (eq_first && eq_last) ? 1 : 0;
}
