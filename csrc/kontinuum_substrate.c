/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 */

#include "kontinuum_internal.h"

#include <fcntl.h>
#include <float.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#if defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
#define ACCELERATE_NEW_LAPACK
#include <Accelerate/Accelerate.h>
#endif

int kont_backend_kind(void) {
#if defined(KONT_ENABLE_CUDA)
    return KONT_BACKEND_CUDA_VMM;
#elif defined(KONT_ENABLE_METAL) && defined(__APPLE__)
    return KONT_BACKEND_METAL;
#elif defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
    return KONT_BACKEND_ACCELERATE;
#else
    return KONT_BACKEND_CPU_C11;
#endif
}

uint32_t kont_os_thread_bucket(void) {
    uintptr_t tid = (uintptr_t)pthread_self();
    uint64_t h = (uint64_t)tid * 11400714819323198485ULL;
    return (uint32_t)((h >> 58) & 63u);
}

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
    atomic_init(&a->scan_cursor, 0);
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
    uint32_t start = atomic_fetch_add_explicit(&arena->scan_cursor, 1, memory_order_relaxed);
    for (uint32_t probe = 0; probe < n; ++probe) {
        uint32_t idx = (start + probe) % n;
        uint32_t expected = 0;
        if (atomic_compare_exchange_strong_explicit(
                &arena->meta[idx].refcount, &expected, 1,
                memory_order_acq_rel, memory_order_relaxed)) {
            atomic_store_explicit(&arena->meta[idx].tier, KONT_TIER_HBM, memory_order_release);
            atomic_store_explicit(&arena->meta[idx].state_kind, KONT_STATE_PAGED_KV, memory_order_release);
            atomic_fetch_add_explicit(&arena->live_blocks, 1, memory_order_acq_rel);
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
    kont_seq_t *child = kont_seq_create(parent->arena, parent->max_blocks);
    if (!child) return NULL;
    for (uint32_t i = 0; i < parent->num_blocks; ++i) {
        int32_t bid = parent->block_ids[i];
        kont_slab_retain(parent->arena, bid);
        child->block_ids[i] = bid;
    }
    child->num_blocks = parent->num_blocks;
    return child;
}

int32_t kont_seq_append_new_block(kont_seq_t *seq) {
    if (!seq || seq->num_blocks >= seq->max_blocks) return -1;
    int32_t bid = kont_slab_alloc(seq->arena);
    if (bid < 0) return -1;
    seq->block_ids[seq->num_blocks++] = bid;
    return bid;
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
 * 3. 0-ULP Batch-Invariant Deterministic RMSNorm & Fixed-Tile GEMM Verifiers
 * ========================================================================= */

static float pairwise_sum_sq_f32(const float *x, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n == 0) return 0.0f;
    if (n == 1) return x[lo] * x[lo];
    if (n == 2) return (x[lo] * x[lo]) + (x[lo + 1] * x[lo + 1]);
    uint32_t mid = lo + (n / 2);
    return pairwise_sum_sq_f32(x, lo, mid) + pairwise_sum_sq_f32(x, mid, hi);
}

static float pairwise_dot_f32(const float *a, const float *b, uint32_t lo, uint32_t hi) {
    uint32_t n = hi - lo;
    if (n == 0) return 0.0f;
    if (n == 1) return a[lo] * b[lo];
    if (n == 2) return (a[lo] * b[lo]) + (a[lo + 1] * b[lo + 1]);
    uint32_t mid = lo + (n / 2);
    return pairwise_dot_f32(a, b, lo, mid) + pairwise_dot_f32(a, b, mid, hi);
}

static void deterministic_rmsnorm_row_f32(const float *x, const float *w, float *out,
                                          uint32_t dim, float eps) {
    float sum_sq = pairwise_sum_sq_f32(x, 0, dim);
    float inv_rms = 1.0f / sqrtf((sum_sq / (float)dim) + eps);
    for (uint32_t i = 0; i < dim; ++i) {
        out[i] = (x[i] * inv_rms) * w[i];
    }
}

/* Fixed reduction-tree Batched GEMM: Y[B x N] = X[B x K] * W[N x K]^T
 * Produces bit-identical IEEE-754 output independent of batch size B (0 ULP). */
static void deterministic_gemm_nt_f32(float *y, const float *x, const float *w,
                                      uint32_t B, uint32_t N, uint32_t K) {
    for (uint32_t b = 0; b < B; ++b) {
        const float *xb = x + (size_t)b * K;
        float *yb = y + (size_t)b * N;
        for (uint32_t n = 0; n < N; ++n) {
            const float *wn = w + (size_t)n * K;
            yb[n] = pairwise_dot_f32(xb, wn, 0, K);
        }
    }
}

/* High-throughput Batched GEMM: Y[B x N] = X[B x K] * W[N x K]^T
 * Uses Apple Accelerate AMX `cblas_sgemm` (or deterministic_gemm_nt_f32 when requested). */
static void kont_gemm_nt_f32(float *y, const float *x, const float *w,
                             uint32_t B, uint32_t N, uint32_t K,
                             int32_t deterministic) {
    if (deterministic) {
        deterministic_gemm_nt_f32(y, x, w, B, N, K);
        return;
    }
#if defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans,
                (int)B, (int)N, (int)K,
                1.0f, x, (int)K, w, (int)K, 0.0f, y, (int)N);
#else
    for (uint32_t b = 0; b < B; ++b) {
        const float *xb = x + (size_t)b * K;
        float *yb = y + (size_t)b * N;
        for (uint32_t n = 0; n < N; ++n) {
            const float *wn = w + (size_t)n * K;
            float acc = 0.0f;
            for (uint32_t k = 0; k < K; ++k) acc += xb[k] * wn[k];
            yb[n] = acc;
        }
    }
#endif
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

int32_t kont_verify_batch_gemm_invariance_f32(uint32_t dim, uint32_t batch_size) {
    if (dim == 0 || batch_size == 0) return 0;
    float *w = (float *)malloc((size_t)dim * dim * sizeof(float));
    float *x1 = (float *)malloc((size_t)dim * sizeof(float));
    float *y1 = (float *)malloc((size_t)dim * sizeof(float));
    float *xb = (float *)malloc((size_t)batch_size * dim * sizeof(float));
    float *yb = (float *)malloc((size_t)batch_size * dim * sizeof(float));
    if (!w || !x1 || !y1 || !xb || !yb) {
        free(w); free(x1); free(y1); free(xb); free(yb);
        return 0;
    }
    for (uint32_t i = 0; i < dim; ++i) {
        x1[i] = sinf((float)(i + 1) * 0.19f);
        for (uint32_t j = 0; j < dim; ++j) {
            w[(size_t)i * dim + j] = cosf((float)(i * 7 + j + 1) * 0.031f) * 0.25f;
        }
    }
    for (uint32_t b = 0; b < batch_size; ++b) {
        for (uint32_t i = 0; i < dim; ++i) {
            xb[(size_t)b * dim + i] = (b == 0 || b == batch_size - 1)
                ? x1[i]
                : x1[i] * (float)(b + 2) * 0.17f;
        }
    }
    deterministic_gemm_nt_f32(y1, x1, w, 1, dim, dim);
    deterministic_gemm_nt_f32(yb, xb, w, batch_size, dim, dim);
    int ok = (memcmp(y1, yb, (size_t)dim * sizeof(float)) == 0) &&
             (memcmp(y1, yb + (size_t)(batch_size - 1) * dim, (size_t)dim * sizeof(float)) == 0);
    free(w); free(x1); free(y1); free(xb); free(yb);
    return ok ? 1 : 0;
}

/* =========================================================================
 * 4. Arbitrary-Size (128k–256k) Vocab Bitset Masking (XGrammar-Aligned)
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

/* Word-skipping bitset logit masking + deterministic argmax (skips 64 disallowed tokens per cycle). */
static int32_t bitset_apply_and_argmax_f32(const kont_bitset_t *bs, float *logits, uint32_t vocab_size) {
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
        if (mask == 0ULL) continue; /* Fast-skip 64 disallowed tokens in 1 instruction */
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
    const uint32_t V = 151936u; /* Exact Qwen2.5 production vocabulary size */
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
    /* Simulate ~2,048 allowed structural tokens out of 151,936 */
    for (uint32_t i = 0; i < V; ++i) {
        logits[i] = sinf((float)(i + 1) * 0.013f);
        if ((i % 73u) == 0u) kont_bitset_allow(ci_cache, i);
        if ((i % 3u) != 0u)  kont_bitset_allow(cd_mask, i);
    }
    uint64_t acc = 0;
    for (uint32_t it = 0; it < iters; ++it) {
        kont_bitset_intersect(merged, ci_cache, cd_mask);
        int32_t tok = bitset_apply_and_argmax_f32(merged, logits, V);
        acc += (uint64_t)(tok >= 0 ? tok : 0);
    }
    free(logits);
    kont_bitset_destroy(ci_cache);
    kont_bitset_destroy(cd_mask);
    kont_bitset_destroy(merged);
    return acc;
}

/* =========================================================================
 * 5. Multi-Layer Transformer Decode Engine (Single-Step + Continuous Batching
 *    GEMM + C11 POSIX `mmap` `safetensors` v1 Loader & Writer)
 * ========================================================================= */

struct kont_decode_ctx {
    uint32_t max_seq_len;
    float   *x;
    float   *xb;
    float   *xb2;
    float   *q;
    float   *k;
    float   *v;
    float   *hb;
    float   *hb2;
    float   *att;
    float   *logits;
};

static uint64_t splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static float *alloc_aligned_f32(size_t count) {
    float *p = NULL;
    size_t bytes = count * sizeof(float);
    if (bytes < KONT_CACHELINE) bytes = KONT_CACHELINE;
    if (posix_memalign((void **)&p, KONT_CACHELINE, bytes) != 0 || !p) return NULL;
    memset(p, 0, bytes);
    return p;
}

static float *alloc_seeded_f32(size_t count, float scale, uint64_t *rng) {
    float *p = alloc_aligned_f32(count);
    if (!p) return NULL;
    for (size_t i = 0; i < count; ++i) {
        uint32_t r = (uint32_t)(splitmix64(rng) >> 40);
        float u = ((float)r / 16777216.0f) * 2.0f - 1.0f;
        p[i] = u * scale;
    }
    return p;
}

static float *alloc_ones_f32(size_t count) {
    float *p = alloc_aligned_f32(count);
    if (!p) return NULL;
    for (size_t i = 0; i < count; ++i) p[i] = 1.0f;
    return p;
}

static void kont_matvec_f32(float *y, const float *w, const float *x,
                            uint32_t out_dim, uint32_t in_dim) {
#if defined(KONT_ENABLE_ACCELERATE) && defined(__APPLE__)
    cblas_sgemv(CblasRowMajor, CblasNoTrans,
                (int)out_dim, (int)in_dim,
                1.0f, w, (int)in_dim, x, 1, 0.0f, y, 1);
#else
    for (uint32_t r = 0; r < out_dim; ++r) {
        const float *row = w + (size_t)r * in_dim;
        float acc = 0.0f;
        for (uint32_t c = 0; c < in_dim; ++c) acc += row[c] * x[c];
        y[r] = acc;
    }
#endif
}

static void apply_rope_f32(float *vec, uint32_t n_heads, uint32_t head_dim, uint32_t pos) {
    for (uint32_t h = 0; h < n_heads; ++h) {
        float *vh = vec + (size_t)h * head_dim;
        for (uint32_t i = 0; i + 1 < head_dim; i += 2) {
            float freq = 1.0f / powf(10000.0f, (float)i / (float)head_dim);
            float val = (float)pos * freq;
            float c = cosf(val);
            float s = sinf(val);
            float v0 = vh[i];
            float v1 = vh[i + 1];
            vh[i]     = v0 * c - v1 * s;
            vh[i + 1] = v0 * s + v1 * c;
        }
    }
}

uint32_t kont_model_kv_block_bytes(const kont_model_t *model) {
    if (!model) return 0;
    size_t floats_per_block = (size_t)model->n_layers
                            * (size_t)model->tokens_per_block
                            * 2u
                            * (size_t)model->kv_dim;
    size_t bytes = floats_per_block * sizeof(float);
    size_t aligned = (bytes + KONT_CACHELINE - 1u) & ~(size_t)(KONT_CACHELINE - 1u);
    return (uint32_t)aligned;
}

uint32_t kont_model_tokens_per_block(const kont_model_t *model) {
    return model ? model->tokens_per_block : 0;
}

uint32_t kont_model_n_layers(const kont_model_t *model) {
    return model ? model->n_layers : 0;
}

uint32_t kont_model_hidden_dim(const kont_model_t *model) {
    return model ? model->hidden_dim : 0;
}

uint32_t kont_model_vocab_size(const kont_model_t *model) {
    return model ? model->vocab_size : 0;
}

uint32_t kont_model_weight_dtype(const kont_model_t *model) {
    return model ? model->weight_dtype : 0;
}

static uint16_t *alloc_aligned_u16(size_t count) {
    uint16_t *p = NULL;
    size_t bytes = count * sizeof(uint16_t);
    if (bytes < KONT_CACHELINE) bytes = KONT_CACHELINE;
    if (posix_memalign((void **)&p, KONT_CACHELINE, bytes) != 0 || !p) return NULL;
    memset(p, 0, bytes);
    return p;
}

static kont_model_t *alloc_empty_model(uint32_t n_layers, uint32_t hidden_dim,
                                       uint32_t n_heads, uint32_t n_kv_heads,
                                       uint32_t ffn_dim, uint32_t vocab_size,
                                       uint32_t tokens_per_block) {
    if (n_layers == 0 || hidden_dim == 0 || n_heads == 0 || n_kv_heads == 0 ||
        ffn_dim == 0 || vocab_size == 0 || tokens_per_block == 0) {
        return NULL;
    }
    if ((hidden_dim % n_heads) != 0 || (n_heads % n_kv_heads) != 0) return NULL;
    uint32_t head_dim = hidden_dim / n_heads;
    if ((head_dim % 2) != 0) return NULL;

    kont_model_t *m = (kont_model_t *)calloc(1, sizeof(kont_model_t));
    if (!m) return NULL;
    m->n_layers = n_layers;
    m->hidden_dim = hidden_dim;
    m->n_heads = n_heads;
    m->n_kv_heads = n_kv_heads;
    m->head_dim = head_dim;
    m->kv_dim = n_kv_heads * head_dim;
    m->ffn_dim = ffn_dim;
    m->vocab_size = vocab_size;
    m->tokens_per_block = tokens_per_block;
    m->weight_dtype = 0u;
    m->tie_word_embeddings = 0u;
    m->has_qkv_bias = 0u;
    m->rope_neox = 0u;
    m->rms_eps = 1e-5f;
    m->rope_theta = 10000.0f;
    m->layers = (kont_layer_weights_t *)calloc(n_layers, sizeof(kont_layer_weights_t));
    if (!m->layers) {
        free(m);
        return NULL;
    }
    return m;
}

kont_model_t *kont_model_create(uint32_t n_layers, uint32_t hidden_dim,
                                uint32_t n_heads, uint32_t n_kv_heads,
                                uint32_t ffn_dim, uint32_t vocab_size,
                                uint32_t tokens_per_block, uint64_t seed) {
    kont_model_t *m = alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                        ffn_dim, vocab_size, tokens_per_block);
    if (!m) return NULL;

    uint64_t rng = seed ? seed : 0x517cc1b727220a95ULL;
    float s_h = 1.0f / sqrtf((float)hidden_dim);
    float s_f = 1.0f / sqrtf((float)ffn_dim);

    m->tok_embed = alloc_seeded_f32((size_t)vocab_size * hidden_dim, 0.25f, &rng);
    m->rms_final = alloc_ones_f32(hidden_dim);
    m->lm_head   = alloc_seeded_f32((size_t)vocab_size * hidden_dim, s_h, &rng);
    if (!m->tok_embed || !m->rms_final || !m->lm_head) {
        kont_model_destroy(m);
        return NULL;
    }
    for (uint32_t l = 0; l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att = alloc_ones_f32(hidden_dim);
        lw->wq      = alloc_seeded_f32((size_t)hidden_dim * hidden_dim, s_h, &rng);
        lw->wk      = alloc_seeded_f32((size_t)m->kv_dim * hidden_dim, s_h, &rng);
        lw->wv      = alloc_seeded_f32((size_t)m->kv_dim * hidden_dim, s_h, &rng);
        lw->wo      = alloc_seeded_f32((size_t)hidden_dim * hidden_dim, s_h, &rng);
        lw->rms_ffn = alloc_ones_f32(hidden_dim);
        lw->w_gate  = alloc_seeded_f32((size_t)ffn_dim * hidden_dim, s_h, &rng);
        lw->w_up    = alloc_seeded_f32((size_t)ffn_dim * hidden_dim, s_h, &rng);
        lw->w_down  = alloc_seeded_f32((size_t)hidden_dim * ffn_dim, s_f, &rng);
        if (!lw->rms_att || !lw->wq || !lw->wk || !lw->wv || !lw->wo ||
            !lw->rms_ffn || !lw->w_gate || !lw->w_up || !lw->w_down) {
            kont_model_destroy(m);
            return NULL;
        }
    }
    return m;
}

void kont_model_destroy(kont_model_t *m) {
    if (!m) return;
    if (m->layers) {
        for (uint32_t l = 0; l < m->n_layers; ++l) {
            free(m->layers[l].rms_att);
            free(m->layers[l].rms_ffn);
            free(m->layers[l].bq);
            free(m->layers[l].bk);
            free(m->layers[l].bv);
            free(m->layers[l].wq);
            free(m->layers[l].wk);
            free(m->layers[l].wv);
            free(m->layers[l].wo);
            free(m->layers[l].w_gate);
            free(m->layers[l].w_up);
            free(m->layers[l].w_down);
            free(m->layers[l].wq_f16);
            free(m->layers[l].wk_f16);
            free(m->layers[l].wv_f16);
            free(m->layers[l].wo_f16);
            free(m->layers[l].w_gate_f16);
            free(m->layers[l].w_up_f16);
            free(m->layers[l].w_down_f16);
            free(m->layers[l].wq_q4);
            free(m->layers[l].wk_q4);
            free(m->layers[l].wv_q4);
            free(m->layers[l].wo_q4);
            free(m->layers[l].w_gate_q4);
            free(m->layers[l].w_up_q4);
            free(m->layers[l].w_down_q4);
        }
        free(m->layers);
    }
    free(m->tok_embed);
    free(m->rms_final);
    free(m->lm_head);
    if (m->lm_head_f16 && m->lm_head_f16 != m->tok_embed_f16) {
        free(m->lm_head_f16);
    }
    free(m->tok_embed_f16);
    if (m->lm_head_q4 && m->lm_head_q4 != m->tok_embed_q4) {
        free(m->lm_head_q4);
    }
    free(m->tok_embed_q4);
    free(m);
}

/* --- C11 POSIX `mmap` HuggingFace `safetensors` v1 Writer & Loader --- */

static float f16_to_f32(uint16_t h) {
    uint32_t sign = ((uint32_t)(h & 0x8000u)) << 16;
    uint32_t exp  = (h >> 10) & 0x1Fu;
    uint32_t mant = h & 0x03FFu;
    uint32_t bits;
    if (exp == 0) {
        if (mant == 0) {
            bits = sign;
        } else {
            exp = 127 - 14;
            while ((mant & 0x0400u) == 0) { mant <<= 1; exp--; }
            mant &= 0x03FFu;
            bits = sign | (exp << 23) | (mant << 13);
        }
    } else if (exp == 31) {
        bits = sign | 0x7F800000u | (mant << 13);
    } else {
        bits = sign | ((exp + (127 - 15)) << 23) | (mant << 13);
    }
    float out;
    memcpy(&out, &bits, sizeof(float));
    return out;
}

static float bf16_to_f32(uint16_t b) {
    uint32_t bits = ((uint32_t)b) << 16;
    float out;
    memcpy(&out, &bits, sizeof(float));
    return out;
}

#if !(defined(__aarch64__) && defined(__APPLE__))
static uint16_t f32_to_f16(float f) {
    uint32_t x;
    memcpy(&x, &f, sizeof(uint32_t));
    uint32_t sign = (x >> 16) & 0x8000u;
    int32_t  exp  = (int32_t)((x >> 23) & 0xFFu) - 127 + 15;
    uint32_t mant = x & 0x007FFFFFu;
    if (exp <= 0) {
        if (exp < -10) return (uint16_t)sign;
        mant = (mant | 0x00800000u) >> (1 - exp);
        return (uint16_t)(sign | ((mant + 0x00001000u) >> 13));
    } else if (exp >= 31) {
        if (((x >> 23) & 0xFFu) == 0xFFu && mant != 0) {
            return (uint16_t)(sign | 0x7E00u); /* NaN */
        }
        return (uint16_t)(sign | 0x7BFFu); /* clamp to max finite FP16 (65504) */
    }
    /* Round to nearest even */
    uint32_t round_bit = 0x00001000u;
    if ((mant & 0x00003FFFu) == 0x00001000u) round_bit = 0u;
    mant += round_bit;
    if (mant & 0x00800000u) {
        mant = 0u;
        exp++;
        if (exp >= 31) return (uint16_t)(sign | 0x7BFFu);
    }
    return (uint16_t)(sign | ((uint32_t)exp << 10) | (mant >> 13));
}
#endif

static int load_tensor_f16_from_mmap(uint16_t *dst, size_t count, const uint8_t *data_base,
                                     size_t data_size, const char *dtype,
                                     size_t off_start, size_t off_end) {
    if (off_end < off_start || off_end > data_size) return 0;
    size_t nbytes = off_end - off_start;
    const uint8_t *src = data_base + off_start;
    if (strcmp(dtype, "F16") == 0) {
        if (nbytes != count * sizeof(uint16_t)) return 0;
        memcpy(dst, src, nbytes);
        return 1;
    } else if (strcmp(dtype, "BF16") == 0) {
        if (nbytes != count * sizeof(uint16_t)) return 0;
        const uint16_t *b = (const uint16_t *)src;
#if defined(__aarch64__) && defined(__APPLE__)
        __fp16 *h = (__fp16 *)dst;
        for (size_t i = 0; i < count; ++i) {
            uint32_t bits = ((uint32_t)b[i]) << 16;
            float f;
            memcpy(&f, &bits, sizeof(float));
            h[i] = (__fp16)f;
        }
#else
        for (size_t i = 0; i < count; ++i) dst[i] = f32_to_f16(bf16_to_f32(b[i]));
#endif
        return 1;
    } else if (strcmp(dtype, "F32") == 0) {
        if (nbytes != count * sizeof(float)) return 0;
        const float *f = (const float *)src;
#if defined(__aarch64__) && defined(__APPLE__)
        __fp16 *h = (__fp16 *)dst;
        for (size_t i = 0; i < count; ++i) h[i] = (__fp16)f[i];
#else
        for (size_t i = 0; i < count; ++i) dst[i] = f32_to_f16(f[i]);
#endif
        return 1;
    }
    return 0;
}

static int json_get_u32(const char *json, const char *key, uint32_t *out) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    unsigned long v = strtoul(c + 1, NULL, 10);
    *out = (uint32_t)v;
    return 1;
}

static int json_get_f32(const char *json, const char *key, float *out) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    *out = (float)strtod(c + 1, NULL);
    return 1;
}

static int json_get_bool(const char *json, const char *key, uint32_t *out) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    ++c;
    while (*c == ' ' || *c == '\t' || *c == '\n' || *c == '\r') ++c;
    if (strncmp(c, "true", 4) == 0) { *out = 1u; return 1; }
    if (strncmp(c, "false", 5) == 0) { *out = 0u; return 1; }
    return 0;
}

typedef struct {
    char   name[128];
    float *ptr;
    size_t count;
    size_t d0;
    size_t d1;
} kont_tensor_entry_t;

static size_t collect_model_tensors(const kont_model_t *m, kont_tensor_entry_t *entries) {
    size_t k = 0;
    snprintf(entries[k].name, 128, "model.embed_tokens.weight");
    entries[k].ptr = m->tok_embed; entries[k].count = (size_t)m->vocab_size * m->hidden_dim;
    entries[k].d0 = m->vocab_size; entries[k].d1 = m->hidden_dim; k++;

    snprintf(entries[k].name, 128, "model.norm.weight");
    entries[k].ptr = m->rms_final; entries[k].count = m->hidden_dim;
    entries[k].d0 = m->hidden_dim; entries[k].d1 = 0; k++;

    snprintf(entries[k].name, 128, "lm_head.weight");
    entries[k].ptr = m->lm_head; entries[k].count = (size_t)m->vocab_size * m->hidden_dim;
    entries[k].d0 = m->vocab_size; entries[k].d1 = m->hidden_dim; k++;

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        snprintf(entries[k].name, 128, "model.layers.%u.input_layernorm.weight", l);
        entries[k].ptr = lw->rms_att; entries[k].count = m->hidden_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = 0; k++;

        snprintf(entries[k].name, 128, "model.layers.%u.self_attn.q_proj.weight", l);
        entries[k].ptr = lw->wq; entries[k].count = (size_t)m->hidden_dim * m->hidden_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = m->hidden_dim; k++;

        snprintf(entries[k].name, 128, "model.layers.%u.self_attn.k_proj.weight", l);
        entries[k].ptr = lw->wk; entries[k].count = (size_t)m->kv_dim * m->hidden_dim; entries[k].d0 = m->kv_dim; entries[k].d1 = m->hidden_dim; k++;

        snprintf(entries[k].name, 128, "model.layers.%u.self_attn.v_proj.weight", l);
        entries[k].ptr = lw->wv; entries[k].count = (size_t)m->kv_dim * m->hidden_dim; entries[k].d0 = m->kv_dim; entries[k].d1 = m->hidden_dim; k++;

        snprintf(entries[k].name, 128, "model.layers.%u.self_attn.o_proj.weight", l);
        entries[k].ptr = lw->wo; entries[k].count = (size_t)m->hidden_dim * m->hidden_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = m->hidden_dim; k++;

        snprintf(entries[k].name, 128, "model.layers.%u.post_attention_layernorm.weight", l);
        entries[k].ptr = lw->rms_ffn; entries[k].count = m->hidden_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = 0; k++;

        snprintf(entries[k].name, 128, "model.layers.%u.mlp.gate_proj.weight", l);
        entries[k].ptr = lw->w_gate; entries[k].count = (size_t)m->ffn_dim * m->hidden_dim; entries[k].d0 = m->ffn_dim; entries[k].d1 = m->hidden_dim; k++;

        snprintf(entries[k].name, 128, "model.layers.%u.mlp.up_proj.weight", l);
        entries[k].ptr = lw->w_up; entries[k].count = (size_t)m->ffn_dim * m->hidden_dim; entries[k].d0 = m->ffn_dim; entries[k].d1 = m->hidden_dim; k++;

        snprintf(entries[k].name, 128, "model.layers.%u.mlp.down_proj.weight", l);
        entries[k].ptr = lw->w_down; entries[k].count = (size_t)m->hidden_dim * m->ffn_dim; entries[k].d0 = m->hidden_dim; entries[k].d1 = m->ffn_dim; k++;
    }
    return k;
}

int32_t kont_model_save_safetensors(const kont_model_t *m, const char *path) {
    if (!m || !path) return 0;
    size_t max_entries = 3u + (size_t)m->n_layers * 9u;
    kont_tensor_entry_t *entries = (kont_tensor_entry_t *)calloc(max_entries, sizeof(kont_tensor_entry_t));
    if (!entries) return 0;
    size_t n_entries = collect_model_tensors(m, entries);

    size_t hdr_cap = n_entries * 256u + 256u;
    char *hdr = (char *)malloc(hdr_cap);
    if (!hdr) { free(entries); return 0; }
    size_t pos = 0;
    pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, "{");
    size_t data_off = 0;
    for (size_t i = 0; i < n_entries; ++i) {
        size_t nbytes = entries[i].count * sizeof(float);
        if (i > 0) pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, ",");
        if (entries[i].d1 > 0) {
            pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                "\"%s\":{\"dtype\":\"F32\",\"shape\":[%zu,%zu],\"data_offsets\":[%zu,%zu]}",
                entries[i].name, entries[i].d0, entries[i].d1, data_off, data_off + nbytes);
        } else {
            pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                "\"%s\":{\"dtype\":\"F32\",\"shape\":[%zu],\"data_offsets\":[%zu,%zu]}",
                entries[i].name, entries[i].d0, data_off, data_off + nbytes);
        }
        data_off += nbytes;
    }
    pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, "}");
    uint64_t hdr_len = (uint64_t)pos;

    FILE *fp = fopen(path, "wb");
    if (!fp) { free(hdr); free(entries); return 0; }
    int ok = (fwrite(&hdr_len, sizeof(uint64_t), 1, fp) == 1) &&
             (fwrite(hdr, 1, pos, fp) == pos);
    for (size_t i = 0; ok && i < n_entries; ++i) {
        if (fwrite(entries[i].ptr, sizeof(float), entries[i].count, fp) != entries[i].count) {
            ok = 0;
        }
    }
    fclose(fp);
    free(hdr);
    free(entries);
    return ok ? 1 : 0;
}

static int parse_safetensors_tensor_meta(const char *json, size_t json_len,
                                         const char *tensor_name,
                                         char *dtype_out, size_t *off_start, size_t *off_end) {
    char needle[140];
    snprintf(needle, sizeof(needle), "\"%s\"", tensor_name);
    const char *p = strstr(json, needle);
    if (!p || (size_t)(p - json) >= json_len) return 0;
    const char *obj = strchr(p + strlen(needle), '{');
    if (!obj) return 0;
    const char *obj_end = strchr(obj, '}');
    if (!obj_end) return 0;

    const char *dt = strstr(obj, "\"dtype\"");
    if (!dt || dt > obj_end) return 0;
    const char *q1 = strchr(dt + 7, '"');
    if (!q1 || q1 > obj_end) return 0;
    const char *q2 = strchr(q1 + 1, '"');
    if (!q2 || q2 > obj_end) return 0;
    size_t dlen = (size_t)(q2 - (q1 + 1));
    if (dlen >= 15) return 0;
    memcpy(dtype_out, q1 + 1, dlen);
    dtype_out[dlen] = '\0';

    const char *offs = strstr(obj, "\"data_offsets\"");
    if (!offs || offs > obj_end) return 0;
    const char *lb = strchr(offs, '[');
    if (!lb || lb > obj_end) return 0;
    unsigned long long s0 = 0, s1 = 0;
    if (sscanf(lb + 1, " %llu , %llu", &s0, &s1) != 2) return 0;
    *off_start = (size_t)s0;
    *off_end   = (size_t)s1;
    return 1;
}

static int load_tensor_from_mmap(float *dst, size_t count, const uint8_t *data_base,
                                 size_t data_size, const char *dtype,
                                 size_t off_start, size_t off_end) {
    if (off_end < off_start || off_end > data_size) return 0;
    size_t nbytes = off_end - off_start;
    const uint8_t *src = data_base + off_start;
    if (strcmp(dtype, "F32") == 0) {
        if (nbytes != count * sizeof(float)) return 0;
        memcpy(dst, src, nbytes);
        return 1;
    } else if (strcmp(dtype, "F16") == 0) {
        if (nbytes != count * sizeof(uint16_t)) return 0;
        const uint16_t *h = (const uint16_t *)src;
        for (size_t i = 0; i < count; ++i) dst[i] = f16_to_f32(h[i]);
        return 1;
    } else if (strcmp(dtype, "BF16") == 0) {
        if (nbytes != count * sizeof(uint16_t)) return 0;
        const uint16_t *b = (const uint16_t *)src;
        for (size_t i = 0; i < count; ++i) dst[i] = bf16_to_f32(b[i]);
        return 1;
    }
    return 0;
}

kont_model_t *kont_model_load_safetensors(const char *path,
                                          uint32_t n_layers, uint32_t hidden_dim,
                                          uint32_t n_heads, uint32_t n_kv_heads,
                                          uint32_t ffn_dim, uint32_t vocab_size,
                                          uint32_t tokens_per_block) {
    if (!path) return NULL;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 16) {
        close(fd);
        return NULL;
    }
    size_t file_size = (size_t)st.st_size;
    void *mapped = mmap(NULL, file_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) return NULL;

    const uint8_t *bytes = (const uint8_t *)mapped;
    uint64_t hdr_len = 0;
    memcpy(&hdr_len, bytes, sizeof(uint64_t));
    if (hdr_len == 0 || 8u + hdr_len > file_size) {
        munmap(mapped, file_size);
        return NULL;
    }
    char *json = (char *)malloc((size_t)hdr_len + 1u);
    if (!json) {
        munmap(mapped, file_size);
        return NULL;
    }
    memcpy(json, bytes + 8u, (size_t)hdr_len);
    json[hdr_len] = '\0';

    const uint8_t *data_base = bytes + 8u + hdr_len;
    size_t data_size = file_size - (8u + (size_t)hdr_len);

    kont_model_t *m = alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                        ffn_dim, vocab_size, tokens_per_block);
    if (!m) {
        free(json);
        munmap(mapped, file_size);
        return NULL;
    }
    m->tok_embed = alloc_aligned_f32((size_t)vocab_size * hidden_dim);
    m->rms_final = alloc_aligned_f32(hidden_dim);
    m->lm_head   = alloc_aligned_f32((size_t)vocab_size * hidden_dim);
    for (uint32_t l = 0; l < n_layers; ++l) {
        m->layers[l].rms_att = alloc_aligned_f32(hidden_dim);
        m->layers[l].wq      = alloc_aligned_f32((size_t)hidden_dim * hidden_dim);
        m->layers[l].wk      = alloc_aligned_f32((size_t)m->kv_dim * hidden_dim);
        m->layers[l].wv      = alloc_aligned_f32((size_t)m->kv_dim * hidden_dim);
        m->layers[l].wo      = alloc_aligned_f32((size_t)hidden_dim * hidden_dim);
        m->layers[l].rms_ffn = alloc_aligned_f32(hidden_dim);
        m->layers[l].w_gate  = alloc_aligned_f32((size_t)ffn_dim * hidden_dim);
        m->layers[l].w_up    = alloc_aligned_f32((size_t)ffn_dim * hidden_dim);
        m->layers[l].w_down  = alloc_aligned_f32((size_t)hidden_dim * ffn_dim);
    }

    size_t max_entries = 3u + (size_t)n_layers * 9u;
    kont_tensor_entry_t *entries = (kont_tensor_entry_t *)calloc(max_entries, sizeof(kont_tensor_entry_t));
    int ok = (entries != NULL);
    if (ok) {
        size_t n_entries = collect_model_tensors(m, entries);
        for (size_t i = 0; ok && i < n_entries; ++i) {
            char dtype[16];
            size_t s0 = 0, s1 = 0;
            if (!parse_safetensors_tensor_meta(json, (size_t)hdr_len, entries[i].name, dtype, &s0, &s1)) {
                /* Support tied lm_head <-> embed_tokens (standard Qwen2.5/Llama convention) */
                if (strcmp(entries[i].name, "lm_head.weight") == 0) {
                    memcpy(m->lm_head, m->tok_embed, entries[i].count * sizeof(float));
                    continue;
                }
                ok = 0;
                break;
            }
            if (!load_tensor_from_mmap(entries[i].ptr, entries[i].count, data_base, data_size, dtype, s0, s1)) {
                ok = 0;
                break;
            }
        }
    }
    free(entries);
    free(json);
    munmap(mapped, file_size);
    if (!ok) {
        kont_model_destroy(m);
        return NULL;
    }
    return m;
}

static uint8_t *alloc_aligned_u8(size_t nbytes) {
    void *p = NULL;
    if (posix_memalign(&p, KONT_CACHELINE, nbytes > 0 ? nbytes : 64u) != 0) return NULL;
    memset(p, 0, nbytes > 0 ? nbytes : 64u);
    return (uint8_t *)p;
}

static inline uint16_t kont_pack_f16(float f) {
#if defined(__aarch64__) && defined(__APPLE__)
    __fp16 h = (__fp16)f;
    uint16_t u;
    memcpy(&u, &h, sizeof(uint16_t));
    return u;
#else
    return f32_to_f16(f);
#endif
}

typedef struct {
    void          *mapped;
    size_t         file_size;
    char          *json;
    size_t         hdr_len;
    const uint8_t *data_base;
    size_t         data_size;
} kont_st_shard_t;

#define KONT_MAX_SHARDS 32

typedef struct {
    uint32_t        n_shards;
    kont_st_shard_t shards[KONT_MAX_SHARDS];
} kont_hf_shards_t;

static int hf_shards_add_file(kont_hf_shards_t *hs, const char *path) {
    if (hs->n_shards >= KONT_MAX_SHARDS) return 0;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 16) { close(fd); return 0; }
    size_t file_size = (size_t)st.st_size;
    void *mapped = mmap(NULL, file_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) return 0;
    const uint8_t *bytes = (const uint8_t *)mapped;
    uint64_t hdr_len = 0;
    memcpy(&hdr_len, bytes, sizeof(uint64_t));
    if (hdr_len == 0 || 8u + hdr_len > file_size) { munmap(mapped, file_size); return 0; }
    char *json = (char *)malloc((size_t)hdr_len + 1u);
    if (!json) { munmap(mapped, file_size); return 0; }
    memcpy(json, bytes + 8u, (size_t)hdr_len);
    json[hdr_len] = '\0';
    kont_st_shard_t *s = &hs->shards[hs->n_shards++];
    s->mapped    = mapped;
    s->file_size = file_size;
    s->json      = json;
    s->hdr_len   = (size_t)hdr_len;
    s->data_base = bytes + 8u + hdr_len;
    s->data_size = file_size - (8u + (size_t)hdr_len);
    return 1;
}

static void hf_shards_close(kont_hf_shards_t *hs) {
    for (uint32_t i = 0; i < hs->n_shards; ++i) {
        free(hs->shards[i].json);
        if (hs->shards[i].mapped) munmap(hs->shards[i].mapped, hs->shards[i].file_size);
    }
    hs->n_shards = 0;
}

static int hf_shards_open(kont_hf_shards_t *hs, const char *model_dir) {
    memset(hs, 0, sizeof(*hs));
    char path[1024];
    snprintf(path, sizeof(path), "%s/model.safetensors", model_dir);
    if (access(path, R_OK) == 0) {
        return hf_shards_add_file(hs, path);
    }
    snprintf(path, sizeof(path), "%s/model.safetensors.index.json", model_dir);
    FILE *fp = fopen(path, "rb");
    if (!fp) return 0;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return 0; }
    long sz = ftell(fp);
    if (sz <= 0 || sz > 16 * 1024 * 1024) { fclose(fp); return 0; }
    rewind(fp);
    char *idx_json = (char *)malloc((size_t)sz + 1u);
    if (!idx_json) { fclose(fp); return 0; }
    if (fread(idx_json, 1, (size_t)sz, fp) != (size_t)sz) { free(idx_json); fclose(fp); return 0; }
    fclose(fp);
    idx_json[sz] = '\0';

    char seen[KONT_MAX_SHARDS][256];
    uint32_t n_seen = 0;
    const char *p = idx_json;
    while ((p = strstr(p, ".safetensors\"")) != NULL) {
        const char *q = p;
        while (q > idx_json && *q != '"') --q;
        if (*q == '"') {
            size_t len = (size_t)((p + 12) - (q + 1));
            if (len > 0 && len < 250) {
                char fname[256];
                memcpy(fname, q + 1, len);
                fname[len] = '\0';
                int dup = 0;
                for (uint32_t i = 0; i < n_seen; ++i) {
                    if (strcmp(seen[i], fname) == 0) { dup = 1; break; }
                }
                if (!dup && n_seen < KONT_MAX_SHARDS) {
                    snprintf(seen[n_seen++], sizeof(seen[0]), "%s", fname);
                    snprintf(path, sizeof(path), "%s/%s", model_dir, fname);
                    if (!hf_shards_add_file(hs, path)) {
                        free(idx_json);
                        hf_shards_close(hs);
                        return 0;
                    }
                }
            }
        }
        p += 13;
    }
    free(idx_json);
    return hs->n_shards > 0 ? 1 : 0;
}

static int hf_shards_find(const kont_hf_shards_t *hs, const char *tname,
                          uint32_t *shard_idx, char *dtype_out, size_t *s0, size_t *s1) {
    for (uint32_t i = 0; i < hs->n_shards; ++i) {
        if (parse_safetensors_tensor_meta(hs->shards[i].json, hs->shards[i].hdr_len,
                                          tname, dtype_out, s0, s1)) {
            *shard_idx = i;
            return 1;
        }
    }
    return 0;
}

typedef struct {
    uint8_t       *dst_q4;
    const uint8_t *src;
    uint32_t       N;
    uint32_t       K;
    uint32_t       r0;
    uint32_t       r1;
    int            src_kind; /* 0 = BF16, 1 = F16, 2 = F32 */
} kont_q4_job_t;

static void *q4_quantize_worker(void *arg) {
    kont_q4_job_t *job = (kont_q4_job_t *)arg;
    const uint32_t nb = job->K / 32u;
    const size_t qs_off = kont_q4_qs_bytes(job->N, job->K);
    uint32_t *qs_u32 = (uint32_t *)job->dst_q4;
    uint16_t *scales = (uint16_t *)(job->dst_q4 + qs_off);

    float vals[32];
    for (uint32_t r = job->r0; r < job->r1; ++r) {
        const size_t row_elem_off = (size_t)r * job->K;
        for (uint32_t b = 0; b < nb; ++b) {
            const size_t base = row_elem_off + (size_t)b * 32u;
            float amax = 0.0f;
            if (job->src_kind == 0) {
                const uint16_t *s16 = (const uint16_t *)job->src + base;
                for (uint32_t i = 0; i < 32u; ++i) {
                    uint32_t bits = ((uint32_t)s16[i]) << 16;
                    float v;
                    memcpy(&v, &bits, sizeof(float));
                    vals[i] = v;
                    float av = fabsf(v);
                    if (av > amax) amax = av;
                }
            } else if (job->src_kind == 1) {
                const uint16_t *s16 = (const uint16_t *)job->src + base;
                for (uint32_t i = 0; i < 32u; ++i) {
                    float v = f16_to_f32(s16[i]);
                    vals[i] = v;
                    float av = fabsf(v);
                    if (av > amax) amax = av;
                }
            } else {
                const float *sf = (const float *)job->src + base;
                for (uint32_t i = 0; i < 32u; ++i) {
                    float v = sf[i];
                    vals[i] = v;
                    float av = fabsf(v);
                    if (av > amax) amax = av;
                }
            }

            float d = amax / 7.0f;
            float inv_d = (d > 0.0f) ? (1.0f / d) : 0.0f;
            scales[(size_t)r * nb + b] = kont_pack_f16(d);

            uint32_t *out4 = qs_u32 + ((size_t)r * nb + b) * 4u;
            for (uint32_t w = 0; w < 4u; ++w) {
                uint32_t packed = 0u;
                for (uint32_t j = 0; j < 8u; ++j) {
                    float qf = vals[w * 8u + j] * inv_d + 8.5f;
                    int qi = (int)floorf(qf);
                    if (qi < 0) qi = 0;
                    if (qi > 15) qi = 15;
                    packed |= ((uint32_t)qi) << (j * 4u);
                }
                out4[w] = packed;
            }
        }
    }
    return NULL;
}

static int load_tensor_q4_from_mmap(uint8_t *dst_q4, uint32_t N, uint32_t K,
                                    const uint8_t *data_base, size_t data_size,
                                    const char *dtype, size_t s0, size_t s1) {
    if ((K & 31u) != 0u || s1 < s0 || s1 > data_size) return 0;
    size_t nbytes = s1 - s0;
    size_t count = (size_t)N * K;
    int src_kind = -1;
    if (strcmp(dtype, "BF16") == 0) {
        if (nbytes != count * sizeof(uint16_t)) return 0;
        src_kind = 0;
    } else if (strcmp(dtype, "F16") == 0) {
        if (nbytes != count * sizeof(uint16_t)) return 0;
        src_kind = 1;
    } else if (strcmp(dtype, "F32") == 0) {
        if (nbytes != count * sizeof(float)) return 0;
        src_kind = 2;
    } else {
        return 0;
    }

    const uint8_t *src = data_base + s0;
    uint32_t n_threads = (N >= 1024u) ? 8u : ((N >= 256u) ? 4u : 1u);
    if (n_threads == 1u) {
        kont_q4_job_t job = {dst_q4, src, N, K, 0, N, src_kind};
        q4_quantize_worker(&job);
        return 1;
    }
    pthread_t tids[8];
    kont_q4_job_t jobs[8];
    uint32_t chunk = (N + n_threads - 1u) / n_threads;
    uint32_t launched = 0;
    for (uint32_t t = 0; t < n_threads; ++t) {
        uint32_t r0 = t * chunk;
        uint32_t r1 = r0 + chunk;
        if (r0 >= N) break;
        if (r1 > N) r1 = N;
        jobs[launched] = (kont_q4_job_t){dst_q4, src, N, K, r0, r1, src_kind};
        pthread_create(&tids[launched], NULL, q4_quantize_worker, &jobs[launched]);
        launched++;
    }
    for (uint32_t t = 0; t < launched; ++t) pthread_join(tids[t], NULL);
    return 1;
}

static int parse_hf_config(const char *model_dir,
                           uint32_t *n_layers, uint32_t *hidden_dim,
                           uint32_t *n_heads, uint32_t *n_kv_heads,
                           uint32_t *ffn_dim, uint32_t *vocab_size,
                           uint32_t *tie_emb, float *rms_eps, float *rope_theta) {
    char cfg_path[1024];
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", model_dir);
    FILE *fp = fopen(cfg_path, "rb");
    if (!fp) return 0;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return 0; }
    long cfg_sz = ftell(fp);
    if (cfg_sz <= 0 || cfg_sz > 1048576) { fclose(fp); return 0; }
    rewind(fp);
    char *cfg = (char *)malloc((size_t)cfg_sz + 1u);
    if (!cfg) { fclose(fp); return 0; }
    if (fread(cfg, 1, (size_t)cfg_sz, fp) != (size_t)cfg_sz) { free(cfg); fclose(fp); return 0; }
    fclose(fp);
    cfg[cfg_sz] = '\0';

    *tie_emb = 0u;
    *rms_eps = 1e-6f;
    *rope_theta = 1000000.0f;
    int ok = json_get_u32(cfg, "num_hidden_layers", n_layers) &&
             json_get_u32(cfg, "hidden_size", hidden_dim) &&
             json_get_u32(cfg, "num_attention_heads", n_heads) &&
             json_get_u32(cfg, "intermediate_size", ffn_dim) &&
             json_get_u32(cfg, "vocab_size", vocab_size);
    if (ok) {
        if (!json_get_u32(cfg, "num_key_value_heads", n_kv_heads)) *n_kv_heads = *n_heads;
        json_get_f32(cfg, "rms_norm_eps", rms_eps);
        json_get_f32(cfg, "rope_theta", rope_theta);
        json_get_bool(cfg, "tie_word_embeddings", tie_emb);
    }
    free(cfg);
    return ok;
}

kont_model_t *kont_model_load_hf_dir(const char *model_dir, uint32_t tokens_per_block) {
    if (!model_dir || tokens_per_block == 0) return NULL;
    uint32_t n_layers = 0, hidden_dim = 0, n_heads = 0, n_kv_heads = 0, ffn_dim = 0, vocab_size = 0, tie_emb = 0;
    float rms_eps = 1e-6f, rope_theta = 1000000.0f;
    if (!parse_hf_config(model_dir, &n_layers, &hidden_dim, &n_heads, &n_kv_heads,
                         &ffn_dim, &vocab_size, &tie_emb, &rms_eps, &rope_theta)) return NULL;

    kont_hf_shards_t hs;
    if (!hf_shards_open(&hs, model_dir)) return NULL;

    kont_model_t *m = alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                        ffn_dim, vocab_size, tokens_per_block);
    if (!m) { hf_shards_close(&hs); return NULL; }
    m->weight_dtype = 1u; /* packed FP16 2D weights */
    m->tie_word_embeddings = tie_emb;
    m->rope_neox = 1u;
    m->rms_eps = rms_eps;
    m->rope_theta = rope_theta;

    int ok = 1;
    uint32_t sh = 0;
    char dtype[16], tname[128];
    size_t s0 = 0, s1 = 0;

    m->tok_embed_f16 = alloc_aligned_u16((size_t)vocab_size * hidden_dim);
    m->rms_final     = alloc_aligned_f32(hidden_dim);
    if (!m->tok_embed_f16 || !m->rms_final) ok = 0;

    if (ok && (!hf_shards_find(&hs, "model.embed_tokens.weight", &sh, dtype, &s0, &s1) ||
               !load_tensor_f16_from_mmap(m->tok_embed_f16, (size_t)vocab_size * hidden_dim,
                                          hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1))) ok = 0;
    if (ok && (!hf_shards_find(&hs, "model.norm.weight", &sh, dtype, &s0, &s1) ||
               !load_tensor_from_mmap(m->rms_final, hidden_dim,
                                      hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1))) ok = 0;
    if (ok) {
        if (hf_shards_find(&hs, "lm_head.weight", &sh, dtype, &s0, &s1)) {
            m->lm_head_f16 = alloc_aligned_u16((size_t)vocab_size * hidden_dim);
            if (!m->lm_head_f16 ||
                !load_tensor_f16_from_mmap(m->lm_head_f16, (size_t)vocab_size * hidden_dim,
                                           hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) ok = 0;
            m->tie_word_embeddings = 0u;
        } else {
            m->lm_head_f16 = m->tok_embed_f16;
            m->tie_word_embeddings = 1u;
        }
    }

    for (uint32_t l = 0; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att    = alloc_aligned_f32(hidden_dim);
        lw->rms_ffn    = alloc_aligned_f32(hidden_dim);
        lw->wq_f16     = alloc_aligned_u16((size_t)hidden_dim * hidden_dim);
        lw->wk_f16     = alloc_aligned_u16((size_t)m->kv_dim * hidden_dim);
        lw->wv_f16     = alloc_aligned_u16((size_t)m->kv_dim * hidden_dim);
        lw->wo_f16     = alloc_aligned_u16((size_t)hidden_dim * hidden_dim);
        lw->w_gate_f16 = alloc_aligned_u16((size_t)ffn_dim * hidden_dim);
        lw->w_up_f16   = alloc_aligned_u16((size_t)ffn_dim * hidden_dim);
        lw->w_down_f16 = alloc_aligned_u16((size_t)hidden_dim * ffn_dim);
        if (!lw->rms_att || !lw->rms_ffn || !lw->wq_f16 || !lw->wk_f16 || !lw->wv_f16 ||
            !lw->wo_f16 || !lw->w_gate_f16 || !lw->w_up_f16 || !lw->w_down_f16) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.input_layernorm.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_from_mmap(lw->rms_att, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.post_attention_layernorm.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_from_mmap(lw->rms_ffn, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_f16_from_mmap(lw->wq_f16, (size_t)hidden_dim * hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_f16_from_mmap(lw->wk_f16, (size_t)m->kv_dim * hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_f16_from_mmap(lw->wv_f16, (size_t)m->kv_dim * hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.o_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_f16_from_mmap(lw->wo_f16, (size_t)hidden_dim * hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_f16_from_mmap(lw->w_gate_f16, (size_t)ffn_dim * hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.up_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_f16_from_mmap(lw->w_up_f16, (size_t)ffn_dim * hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.down_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_f16_from_mmap(lw->w_down_f16, (size_t)hidden_dim * ffn_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.bias", l);
        if (hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1)) {
            m->has_qkv_bias = 1u;
            lw->bq = alloc_aligned_f32(hidden_dim);
            lw->bk = alloc_aligned_f32(m->kv_dim);
            lw->bv = alloc_aligned_f32(m->kv_dim);
            if (!lw->bq || !lw->bk || !lw->bv ||
                !load_tensor_from_mmap(lw->bq, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.bias", l);
            if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
                !load_tensor_from_mmap(lw->bk, m->kv_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.bias", l);
            if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
                !load_tensor_from_mmap(lw->bv, m->kv_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }
        }
    }

    hf_shards_close(&hs);
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
}

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t n_layers;
    uint32_t hidden_dim;
    uint32_t n_heads;
    uint32_t n_kv_heads;
    uint32_t ffn_dim;
    uint32_t vocab_size;
    uint32_t tie_emb;
    uint32_t has_qkv_bias;
    float    rms_eps;
    float    rope_theta;
} kont_q4_cache_hdr_t;

#define KONT_Q4_CACHE_MAGIC 0x4B4E5451u

static int q4_cache_try_load(kont_model_t *m, const char *cache_path) {
    FILE *fp = fopen(cache_path, "rb");
    if (!fp) return 0;
    kont_q4_cache_hdr_t h;
    if (fread(&h, sizeof(h), 1, fp) != 1 ||
        h.magic != KONT_Q4_CACHE_MAGIC || h.version != 1u ||
        h.n_layers != m->n_layers || h.hidden_dim != m->hidden_dim ||
        h.ffn_dim != m->ffn_dim || h.vocab_size != m->vocab_size) {
        fclose(fp);
        return 0;
    }
    m->tie_word_embeddings = h.tie_emb;
    m->has_qkv_bias = h.has_qkv_bias;
    m->rms_eps = h.rms_eps;
    m->rope_theta = h.rope_theta;

    size_t emb_b  = kont_q4_matrix_bytes(m->vocab_size, m->hidden_dim);
    size_t wq_b   = kont_q4_matrix_bytes(m->hidden_dim, m->hidden_dim);
    size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, m->hidden_dim);
    size_t wffn_b = kont_q4_matrix_bytes(m->ffn_dim, m->hidden_dim);
    size_t wdn_b  = kont_q4_matrix_bytes(m->hidden_dim, m->ffn_dim);

    m->tok_embed_q4 = alloc_aligned_u8(emb_b);
    m->rms_final    = alloc_aligned_f32(m->hidden_dim);
    int ok = m->tok_embed_q4 && m->rms_final &&
             fread(m->tok_embed_q4, 1, emb_b, fp) == emb_b &&
             fread(m->rms_final, sizeof(float), m->hidden_dim, fp) == m->hidden_dim;
    if (ok) {
        if (m->tie_word_embeddings) {
            m->lm_head_q4 = m->tok_embed_q4;
        } else {
            m->lm_head_q4 = alloc_aligned_u8(emb_b);
            ok = m->lm_head_q4 && fread(m->lm_head_q4, 1, emb_b, fp) == emb_b;
        }
    }
    for (uint32_t l = 0; ok && l < m->n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att   = alloc_aligned_f32(m->hidden_dim);
        lw->rms_ffn   = alloc_aligned_f32(m->hidden_dim);
        lw->wq_q4     = alloc_aligned_u8(wq_b);
        lw->wk_q4     = alloc_aligned_u8(wkv_b);
        lw->wv_q4     = alloc_aligned_u8(wkv_b);
        lw->wo_q4     = alloc_aligned_u8(wq_b);
        lw->w_gate_q4 = alloc_aligned_u8(wffn_b);
        lw->w_up_q4   = alloc_aligned_u8(wffn_b);
        lw->w_down_q4 = alloc_aligned_u8(wdn_b);
        if (!lw->rms_att || !lw->rms_ffn || !lw->wq_q4 || !lw->wk_q4 || !lw->wv_q4 ||
            !lw->wo_q4 || !lw->w_gate_q4 || !lw->w_up_q4 || !lw->w_down_q4) { ok = 0; break; }
        ok = fread(lw->rms_att, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fread(lw->rms_ffn, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fread(lw->wq_q4, 1, wq_b, fp) == wq_b &&
             fread(lw->wk_q4, 1, wkv_b, fp) == wkv_b &&
             fread(lw->wv_q4, 1, wkv_b, fp) == wkv_b &&
             fread(lw->wo_q4, 1, wq_b, fp) == wq_b &&
             fread(lw->w_gate_q4, 1, wffn_b, fp) == wffn_b &&
             fread(lw->w_up_q4, 1, wffn_b, fp) == wffn_b &&
             fread(lw->w_down_q4, 1, wdn_b, fp) == wdn_b;
        if (ok && m->has_qkv_bias) {
            lw->bq = alloc_aligned_f32(m->hidden_dim);
            lw->bk = alloc_aligned_f32(m->kv_dim);
            lw->bv = alloc_aligned_f32(m->kv_dim);
            ok = lw->bq && lw->bk && lw->bv &&
                 fread(lw->bq, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
                 fread(lw->bk, sizeof(float), m->kv_dim, fp) == m->kv_dim &&
                 fread(lw->bv, sizeof(float), m->kv_dim, fp) == m->kv_dim;
        }
    }
    fclose(fp);
    return ok;
}

static void q4_cache_save(const kont_model_t *m, const char *cache_path) {
    char tmp_path[1100];
    snprintf(tmp_path, sizeof(tmp_path), "%s.tmp", cache_path);
    FILE *fp = fopen(tmp_path, "wb");
    if (!fp) return;
    kont_q4_cache_hdr_t h = {
        KONT_Q4_CACHE_MAGIC, 1u, m->n_layers, m->hidden_dim, m->n_heads,
        m->n_kv_heads, m->ffn_dim, m->vocab_size, m->tie_word_embeddings,
        m->has_qkv_bias, m->rms_eps, m->rope_theta
    };
    size_t emb_b  = kont_q4_matrix_bytes(m->vocab_size, m->hidden_dim);
    size_t wq_b   = kont_q4_matrix_bytes(m->hidden_dim, m->hidden_dim);
    size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, m->hidden_dim);
    size_t wffn_b = kont_q4_matrix_bytes(m->ffn_dim, m->hidden_dim);
    size_t wdn_b  = kont_q4_matrix_bytes(m->hidden_dim, m->ffn_dim);
    int ok = fwrite(&h, sizeof(h), 1, fp) == 1 &&
             fwrite(m->tok_embed_q4, 1, emb_b, fp) == emb_b &&
             fwrite(m->rms_final, sizeof(float), m->hidden_dim, fp) == m->hidden_dim;
    if (ok && !m->tie_word_embeddings) {
        ok = fwrite(m->lm_head_q4, 1, emb_b, fp) == emb_b;
    }
    for (uint32_t l = 0; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        ok = fwrite(lw->rms_att, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fwrite(lw->rms_ffn, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fwrite(lw->wq_q4, 1, wq_b, fp) == wq_b &&
             fwrite(lw->wk_q4, 1, wkv_b, fp) == wkv_b &&
             fwrite(lw->wv_q4, 1, wkv_b, fp) == wkv_b &&
             fwrite(lw->wo_q4, 1, wq_b, fp) == wq_b &&
             fwrite(lw->w_gate_q4, 1, wffn_b, fp) == wffn_b &&
             fwrite(lw->w_up_q4, 1, wffn_b, fp) == wffn_b &&
             fwrite(lw->w_down_q4, 1, wdn_b, fp) == wdn_b;
        if (ok && m->has_qkv_bias) {
            ok = fwrite(lw->bq, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
                 fwrite(lw->bk, sizeof(float), m->kv_dim, fp) == m->kv_dim &&
                 fwrite(lw->bv, sizeof(float), m->kv_dim, fp) == m->kv_dim;
        }
    }
    fclose(fp);
    if (ok) rename(tmp_path, cache_path);
    else unlink(tmp_path);
}

kont_model_t *kont_model_load_hf_dir_q4(const char *model_dir, uint32_t tokens_per_block) {
    if (!model_dir || tokens_per_block == 0) return NULL;
    uint32_t n_layers = 0, hidden_dim = 0, n_heads = 0, n_kv_heads = 0, ffn_dim = 0, vocab_size = 0, tie_emb = 0;
    float rms_eps = 1e-6f, rope_theta = 1000000.0f;
    if (!parse_hf_config(model_dir, &n_layers, &hidden_dim, &n_heads, &n_kv_heads,
                         &ffn_dim, &vocab_size, &tie_emb, &rms_eps, &rope_theta)) return NULL;
    if ((hidden_dim & 31u) != 0u || (ffn_dim & 31u) != 0u) return NULL;

    kont_model_t *m = alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                        ffn_dim, vocab_size, tokens_per_block);
    if (!m) return NULL;
    m->weight_dtype = 2u; /* 16B-aligned Q4_0 */
    m->tie_word_embeddings = tie_emb;
    m->rope_neox = 1u;
    m->rms_eps = rms_eps;
    m->rope_theta = rope_theta;

    char cache_path[1024];
    snprintf(cache_path, sizeof(cache_path), "%s/kontinuum_q4_0.bin", model_dir);
    if (q4_cache_try_load(m, cache_path)) {
        return m;
    }

    /* Clean partial state if cache missed/corrupt */
    kont_model_destroy(m);
    m = alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads, ffn_dim, vocab_size, tokens_per_block);
    if (!m) return NULL;
    m->weight_dtype = 2u;
    m->tie_word_embeddings = tie_emb;
    m->rope_neox = 1u;
    m->rms_eps = rms_eps;
    m->rope_theta = rope_theta;

    kont_hf_shards_t hs;
    if (!hf_shards_open(&hs, model_dir)) { kont_model_destroy(m); return NULL; }

    int ok = 1;
    uint32_t sh = 0;
    char dtype[16], tname[128];
    size_t s0 = 0, s1 = 0;

    size_t emb_b  = kont_q4_matrix_bytes(vocab_size, hidden_dim);
    size_t wq_b   = kont_q4_matrix_bytes(hidden_dim, hidden_dim);
    size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, hidden_dim);
    size_t wffn_b = kont_q4_matrix_bytes(ffn_dim, hidden_dim);
    size_t wdn_b  = kont_q4_matrix_bytes(hidden_dim, ffn_dim);

    m->tok_embed_q4 = alloc_aligned_u8(emb_b);
    m->rms_final    = alloc_aligned_f32(hidden_dim);
    if (!m->tok_embed_q4 || !m->rms_final) ok = 0;

    if (ok && (!hf_shards_find(&hs, "model.embed_tokens.weight", &sh, dtype, &s0, &s1) ||
               !load_tensor_q4_from_mmap(m->tok_embed_q4, vocab_size, hidden_dim,
                                         hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1))) ok = 0;
    if (ok && (!hf_shards_find(&hs, "model.norm.weight", &sh, dtype, &s0, &s1) ||
               !load_tensor_from_mmap(m->rms_final, hidden_dim,
                                      hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1))) ok = 0;
    if (ok) {
        if (hf_shards_find(&hs, "lm_head.weight", &sh, dtype, &s0, &s1)) {
            m->lm_head_q4 = alloc_aligned_u8(emb_b);
            if (!m->lm_head_q4 ||
                !load_tensor_q4_from_mmap(m->lm_head_q4, vocab_size, hidden_dim,
                                          hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) ok = 0;
            m->tie_word_embeddings = 0u;
        } else {
            m->lm_head_q4 = m->tok_embed_q4;
            m->tie_word_embeddings = 1u;
        }
    }

    for (uint32_t l = 0; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att   = alloc_aligned_f32(hidden_dim);
        lw->rms_ffn   = alloc_aligned_f32(hidden_dim);
        lw->wq_q4     = alloc_aligned_u8(wq_b);
        lw->wk_q4     = alloc_aligned_u8(wkv_b);
        lw->wv_q4     = alloc_aligned_u8(wkv_b);
        lw->wo_q4     = alloc_aligned_u8(wq_b);
        lw->w_gate_q4 = alloc_aligned_u8(wffn_b);
        lw->w_up_q4   = alloc_aligned_u8(wffn_b);
        lw->w_down_q4 = alloc_aligned_u8(wdn_b);
        if (!lw->rms_att || !lw->rms_ffn || !lw->wq_q4 || !lw->wk_q4 || !lw->wv_q4 ||
            !lw->wo_q4 || !lw->w_gate_q4 || !lw->w_up_q4 || !lw->w_down_q4) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.input_layernorm.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_from_mmap(lw->rms_att, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.post_attention_layernorm.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_from_mmap(lw->rms_ffn, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->wq_q4, hidden_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->wk_q4, m->kv_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->wv_q4, m->kv_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.o_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->wo_q4, hidden_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->w_gate_q4, ffn_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.up_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->w_up_q4, ffn_dim, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.down_proj.weight", l);
        if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
            !load_tensor_q4_from_mmap(lw->w_down_q4, hidden_dim, ffn_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.bias", l);
        if (hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1)) {
            m->has_qkv_bias = 1u;
            lw->bq = alloc_aligned_f32(hidden_dim);
            lw->bk = alloc_aligned_f32(m->kv_dim);
            lw->bv = alloc_aligned_f32(m->kv_dim);
            if (!lw->bq || !lw->bk || !lw->bv ||
                !load_tensor_from_mmap(lw->bq, hidden_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.bias", l);
            if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
                !load_tensor_from_mmap(lw->bk, m->kv_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.bias", l);
            if (!hf_shards_find(&hs, tname, &sh, dtype, &s0, &s1) ||
                !load_tensor_from_mmap(lw->bv, m->kv_dim, hs.shards[sh].data_base, hs.shards[sh].data_size, dtype, s0, s1)) { ok = 0; break; }
        }
    }

    hf_shards_close(&hs);
    if (!ok) { kont_model_destroy(m); return NULL; }
    q4_cache_save(m, cache_path);
    return m;
}

int32_t kont_verify_safetensors_roundtrip(const char *path) {
    if (!path) return 0;
    kont_model_t *m1 = kont_model_create(2, 64, 4, 2, 128, 64, 4, 9001ULL);
    if (!m1) return 0;
    if (!kont_model_save_safetensors(m1, path)) {
        kont_model_destroy(m1);
        return 0;
    }
    kont_model_t *m2 = kont_model_load_safetensors(path, 2, 64, 4, 2, 128, 64, 4);
    unlink(path);
    if (!m2) {
        kont_model_destroy(m1);
        return 0;
    }
    kont_arena_t *a1 = kont_arena_create(16, kont_model_kv_block_bytes(m1));
    kont_arena_t *a2 = kont_arena_create(16, kont_model_kv_block_bytes(m2));
    kont_decode_ctx_t *c1 = kont_decode_ctx_create(m1, 32);
    kont_decode_ctx_t *c2 = kont_decode_ctx_create(m2, 32);
    kont_seq_t *s1 = kont_seq_create(a1, 8);
    kont_seq_t *s2 = kont_seq_create(a2, 8);

    int ok = 1;
    int32_t t1 = 1, t2 = 1;
    for (uint32_t p = 0; p < 6; ++p) {
        t1 = kont_model_decode_step(m1, c1, s1, p, t1, 0ULL);
        t2 = kont_model_decode_step(m2, c2, s2, p, t2, 0ULL);
        if (t1 < 0 || t1 != t2) { ok = 0; break; }
    }
    if (ok && memcmp(c1->logits, c2->logits, 64u * sizeof(float)) != 0) ok = 0;

    kont_seq_release_all(s1);
    kont_seq_release_all(s2);
    kont_decode_ctx_destroy(c1);
    kont_decode_ctx_destroy(c2);
    kont_arena_destroy(a1);
    kont_arena_destroy(a2);
    kont_model_destroy(m1);
    kont_model_destroy(m2);
    return ok;
}

/* --- Single-Step & Continuous Batching GEMM Transformer Execution --- */

kont_decode_ctx_t *kont_decode_ctx_create(const kont_model_t *m, uint32_t max_seq_len) {
    if (!m || max_seq_len == 0) return NULL;
    kont_decode_ctx_t *ctx = (kont_decode_ctx_t *)calloc(1, sizeof(kont_decode_ctx_t));
    if (!ctx) return NULL;
    ctx->max_seq_len = max_seq_len;
    ctx->x      = alloc_aligned_f32(m->hidden_dim);
    ctx->xb     = alloc_aligned_f32(m->hidden_dim);
    ctx->xb2    = alloc_aligned_f32(m->hidden_dim);
    ctx->q      = alloc_aligned_f32(m->hidden_dim);
    ctx->k      = alloc_aligned_f32(m->kv_dim);
    ctx->v      = alloc_aligned_f32(m->kv_dim);
    ctx->hb     = alloc_aligned_f32(m->ffn_dim);
    ctx->hb2    = alloc_aligned_f32(m->ffn_dim);
    ctx->att    = alloc_aligned_f32(max_seq_len);
    ctx->logits = alloc_aligned_f32(m->vocab_size);
    if (!ctx->x || !ctx->xb || !ctx->xb2 || !ctx->q || !ctx->k || !ctx->v ||
        !ctx->hb || !ctx->hb2 || !ctx->att || !ctx->logits) {
        kont_decode_ctx_destroy(ctx);
        return NULL;
    }
    return ctx;
}

void kont_decode_ctx_destroy(kont_decode_ctx_t *ctx) {
    if (!ctx) return;
    free(ctx->x); free(ctx->xb); free(ctx->xb2);
    free(ctx->q); free(ctx->k);  free(ctx->v);
    free(ctx->hb); free(ctx->hb2);
    free(ctx->att); free(ctx->logits);
    free(ctx);
}

static inline float *slab_kv_ptr(const kont_model_t *m, const kont_arena_t *arena,
                                 int32_t block_id, uint32_t layer, uint32_t slot, uint32_t is_v) {
    float *base = (float *)(arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block);
    size_t per_layer = (size_t)m->tokens_per_block * 2u * (size_t)m->kv_dim;
    size_t per_slot  = 2u * (size_t)m->kv_dim;
    return base + (size_t)layer * per_layer + (size_t)slot * per_slot + (size_t)is_v * (size_t)m->kv_dim;
}

static void gqa_cow_attention_row(const kont_model_t *m, kont_seq_t *seq, uint32_t layer,
                                  uint32_t pos, const float *q_row, float *att_buf, float *out_row) {
    const uint32_t kv_mul = m->n_heads / m->n_kv_heads;
    const float inv_sqrt_hd = 1.0f / sqrtf((float)m->head_dim);
    memset(out_row, 0, (size_t)m->hidden_dim * sizeof(float));

    for (uint32_t h = 0; h < m->n_heads; ++h) {
        const float *qh = q_row + (size_t)h * m->head_dim;
        const uint32_t kvh = h / kv_mul;
        float max_score = -FLT_MAX;

        for (uint32_t t = 0; t <= pos; ++t) {
            int32_t t_bid = seq->block_ids[t / m->tokens_per_block];
            uint32_t t_slot = t % m->tokens_per_block;
            const float *kt = slab_kv_ptr(m, seq->arena, t_bid, layer, t_slot, 0)
                            + (size_t)kvh * m->head_dim;
            float score = pairwise_dot_f32(qh, kt, 0, m->head_dim) * inv_sqrt_hd;
            att_buf[t] = score;
            if (score > max_score) max_score = score;
        }
        float sum_exp = 0.0f;
        for (uint32_t t = 0; t <= pos; ++t) {
            float e = expf(att_buf[t] - max_score);
            att_buf[t] = e;
            sum_exp += e;
        }
        float inv_sum = 1.0f / sum_exp;
        float *out_h = out_row + (size_t)h * m->head_dim;
        for (uint32_t t = 0; t <= pos; ++t) {
            float p = att_buf[t] * inv_sum;
            int32_t t_bid = seq->block_ids[t / m->tokens_per_block];
            uint32_t t_slot = t % m->tokens_per_block;
            const float *vt = slab_kv_ptr(m, seq->arena, t_bid, layer, t_slot, 1)
                            + (size_t)kvh * m->head_dim;
            for (uint32_t d = 0; d < m->head_dim; ++d) {
                out_h[d] += p * vt[d];
            }
        }
    }
}

int32_t kont_model_decode_step(const kont_model_t *m, kont_decode_ctx_t *ctx,
                               kont_seq_t *seq, uint32_t pos, int32_t token_id,
                               uint64_t allowed_mask_lo) {
    if (!m || !ctx || !seq || !seq->arena) return -1;
    if (token_id < 0 || (uint32_t)token_id >= m->vocab_size) return -1;
    if (pos >= ctx->max_seq_len) return -1;
    if (seq->arena->bytes_per_block < kont_model_kv_block_bytes(m)) return -1;

    uint32_t blk_idx = pos / m->tokens_per_block;
    uint32_t blk_slot = pos % m->tokens_per_block;
    while (seq->num_blocks <= blk_idx) {
        if (kont_seq_append_new_block(seq) < 0) return -1;
    }

    memcpy(ctx->x, m->tok_embed + (size_t)token_id * m->hidden_dim,
           (size_t)m->hidden_dim * sizeof(float));
    const int32_t dst_block = seq->block_ids[blk_idx];

    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        deterministic_rmsnorm_row_f32(ctx->x, lw->rms_att, ctx->xb, m->hidden_dim, 1e-6f);
        kont_matvec_f32(ctx->q, lw->wq, ctx->xb, m->hidden_dim, m->hidden_dim);
        kont_matvec_f32(ctx->k, lw->wk, ctx->xb, m->kv_dim, m->hidden_dim);
        kont_matvec_f32(ctx->v, lw->wv, ctx->xb, m->kv_dim, m->hidden_dim);
        apply_rope_f32(ctx->q, m->n_heads, m->head_dim, pos);
        apply_rope_f32(ctx->k, m->n_kv_heads, m->head_dim, pos);

        memcpy(slab_kv_ptr(m, seq->arena, dst_block, l, blk_slot, 0), ctx->k, (size_t)m->kv_dim * sizeof(float));
        memcpy(slab_kv_ptr(m, seq->arena, dst_block, l, blk_slot, 1), ctx->v, (size_t)m->kv_dim * sizeof(float));

        gqa_cow_attention_row(m, seq, l, pos, ctx->q, ctx->att, ctx->xb);

        kont_matvec_f32(ctx->xb2, lw->wo, ctx->xb, m->hidden_dim, m->hidden_dim);
        for (uint32_t i = 0; i < m->hidden_dim; ++i) ctx->x[i] += ctx->xb2[i];

        deterministic_rmsnorm_row_f32(ctx->x, lw->rms_ffn, ctx->xb, m->hidden_dim, 1e-6f);
        kont_matvec_f32(ctx->hb,  lw->w_gate, ctx->xb, m->ffn_dim, m->hidden_dim);
        kont_matvec_f32(ctx->hb2, lw->w_up,   ctx->xb, m->ffn_dim, m->hidden_dim);
        for (uint32_t i = 0; i < m->ffn_dim; ++i) {
            float g = ctx->hb[i];
            ctx->hb[i] = (g / (1.0f + expf(-g))) * ctx->hb2[i];
        }
        kont_matvec_f32(ctx->xb, lw->w_down, ctx->hb, m->hidden_dim, m->ffn_dim);
        for (uint32_t i = 0; i < m->hidden_dim; ++i) ctx->x[i] += ctx->xb[i];
    }

    deterministic_rmsnorm_row_f32(ctx->x, m->rms_final, ctx->xb, m->hidden_dim, 1e-6f);
    kont_matvec_f32(ctx->logits, m->lm_head, ctx->xb, m->vocab_size, m->hidden_dim);

    int32_t best_tok = -1;
    float best_val = -FLT_MAX;
    for (uint32_t v = 0; v < m->vocab_size; ++v) {
        if (allowed_mask_lo != 0ULL && v < 64u) {
            if (((allowed_mask_lo >> v) & 1ULL) == 0ULL) {
                ctx->logits[v] = -INFINITY;
                continue;
            }
        }
        if (ctx->logits[v] > best_val) {
            best_val = ctx->logits[v];
            best_tok = (int32_t)v;
        }
    }
    return best_tok;
}

/* Continuous Batching Micro-Batch Coalescer (`cblas_sgemm` across batch B) */

kont_batch_ctx_t *kont_batch_ctx_create(const kont_model_t *m, uint32_t max_batch, uint32_t max_seq_len) {
    if (!m || max_batch == 0 || max_seq_len == 0) return NULL;
    kont_batch_ctx_t *bc = (kont_batch_ctx_t *)calloc(1, sizeof(kont_batch_ctx_t));
    if (!bc) return NULL;
    bc->max_batch   = max_batch;
    bc->max_seq_len = max_seq_len;
    bc->seqs        = (kont_seq_t **)calloc(max_batch, sizeof(kont_seq_t *));
    bc->positions   = (uint32_t *)calloc(max_batch, sizeof(uint32_t));
    bc->in_tokens   = (int32_t *)calloc(max_batch, sizeof(int32_t));
    bc->masks       = (const kont_bitset_t **)calloc(max_batch, sizeof(const kont_bitset_t *));
    bc->out_tokens  = (int32_t *)calloc(max_batch, sizeof(int32_t));
    bc->X           = alloc_aligned_f32((size_t)max_batch * m->hidden_dim);
    bc->XB          = alloc_aligned_f32((size_t)max_batch * m->hidden_dim);
    bc->XB2         = alloc_aligned_f32((size_t)max_batch * m->hidden_dim);
    bc->Q           = alloc_aligned_f32((size_t)max_batch * m->hidden_dim);
    bc->K           = alloc_aligned_f32((size_t)max_batch * m->kv_dim);
    bc->V           = alloc_aligned_f32((size_t)max_batch * m->kv_dim);
    bc->HB          = alloc_aligned_f32((size_t)max_batch * m->ffn_dim);
    bc->HB2         = alloc_aligned_f32((size_t)max_batch * m->ffn_dim);
    bc->att         = alloc_aligned_f32(max_seq_len);
    bc->logits      = alloc_aligned_f32((size_t)max_batch * m->vocab_size);
    if (!bc->seqs || !bc->positions || !bc->in_tokens || !bc->masks || !bc->out_tokens ||
        !bc->X || !bc->XB || !bc->XB2 || !bc->Q || !bc->K || !bc->V ||
        !bc->HB || !bc->HB2 || !bc->att || !bc->logits) {
        kont_batch_ctx_destroy(bc);
        return NULL;
    }
    return bc;
}

void kont_batch_ctx_destroy(kont_batch_ctx_t *bc) {
    if (!bc) return;
    free(bc->seqs); free(bc->positions); free(bc->in_tokens);
    free(bc->masks); free(bc->out_tokens);
    free(bc->X); free(bc->XB); free(bc->XB2);
    free(bc->Q); free(bc->K);  free(bc->V);
    free(bc->HB); free(bc->HB2);
    free(bc->att); free(bc->logits);
    free(bc);
}

void kont_batch_reset(kont_batch_ctx_t *bc) {
    if (bc) bc->cur_batch = 0;
}

int32_t kont_batch_push(kont_batch_ctx_t *bc, kont_seq_t *seq, uint32_t pos,
                        int32_t token_id, const kont_bitset_t *mask) {
    if (!bc || !seq || bc->cur_batch >= bc->max_batch || pos >= bc->max_seq_len) return -1;
    uint32_t idx = bc->cur_batch++;
    bc->seqs[idx]      = seq;
    bc->positions[idx] = pos;
    bc->in_tokens[idx] = token_id;
    bc->masks[idx]     = mask;
    bc->out_tokens[idx] = -1;
    return (int32_t)idx;
}

int32_t kont_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc, int32_t deterministic_gemm) {
    if (!m || !bc || bc->cur_batch == 0) return 0;
    const uint32_t B = bc->cur_batch;
    const uint32_t H = m->hidden_dim;
    const uint32_t KV = m->kv_dim;
    const uint32_t F = m->ffn_dim;
    const uint32_t V = m->vocab_size;

    /* 1. Ensure KV slab blocks & gather batch embeddings into X[B x H] */
    for (uint32_t b = 0; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        while (seq->num_blocks <= blk_idx) {
            if (kont_seq_append_new_block(seq) < 0) return 0;
        }
        memcpy(bc->X + (size_t)b * H, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
    }

    /* 2. Layer-by-layer Batched GEMM + COW KV Tree Attention */
    for (uint32_t l = 0; l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];

        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_att,
                                          bc->XB + (size_t)b * H, H, 1e-6f);
        }

        /* Single Batched GEMM across all B concurrent Fibers (reads weights ONCE!) */
        kont_gemm_nt_f32(bc->Q, bc->XB, lw->wq, B, H,  H, deterministic_gemm);
        kont_gemm_nt_f32(bc->K, bc->XB, lw->wk, B, KV, H, deterministic_gemm);
        kont_gemm_nt_f32(bc->V, bc->XB, lw->wv, B, KV, H, deterministic_gemm);

        for (uint32_t b = 0; b < B; ++b) {
            uint32_t pos = bc->positions[b];
            kont_seq_t *seq = bc->seqs[b];
            float *qb = bc->Q + (size_t)b * H;
            float *kb = bc->K + (size_t)b * KV;
            float *vb = bc->V + (size_t)b * KV;
            apply_rope_f32(qb, m->n_heads, m->head_dim, pos);
            apply_rope_f32(kb, m->n_kv_heads, m->head_dim, pos);

            int32_t dst_block = seq->block_ids[pos / m->tokens_per_block];
            uint32_t blk_slot = pos % m->tokens_per_block;
            memcpy(slab_kv_ptr(m, seq->arena, dst_block, l, blk_slot, 0), kb, (size_t)KV * sizeof(float));
            memcpy(slab_kv_ptr(m, seq->arena, dst_block, l, blk_slot, 1), vb, (size_t)KV * sizeof(float));

            gqa_cow_attention_row(m, seq, l, pos, qb, bc->att, bc->XB + (size_t)b * H);
        }

        kont_gemm_nt_f32(bc->XB2, bc->XB, lw->wo, B, H, H, deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];

        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_ffn,
                                          bc->XB + (size_t)b * H, H, 1e-6f);
        }

        kont_gemm_nt_f32(bc->HB,  bc->XB, lw->w_gate, B, F, H, deterministic_gemm);
        kont_gemm_nt_f32(bc->HB2, bc->XB, lw->w_up,   B, F, H, deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * F; ++i) {
            float g = bc->HB[i];
            bc->HB[i] = (g / (1.0f + expf(-g))) * bc->HB2[i];
        }
        kont_gemm_nt_f32(bc->XB, bc->HB, lw->w_down, B, H, F, deterministic_gemm);
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB[i];
    }

    /* 3. Final RMSNorm + Batched LM Head GEMM + Per-Sequence Vocab Bitset Masking */
    for (uint32_t b = 0; b < B; ++b) {
        deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, m->rms_final,
                                      bc->XB + (size_t)b * H, H, 1e-6f);
    }
    kont_gemm_nt_f32(bc->logits, bc->XB, m->lm_head, B, V, H, deterministic_gemm);

    for (uint32_t b = 0; b < B; ++b) {
        bc->out_tokens[b] = bitset_apply_and_argmax_f32(
            bc->masks[b], bc->logits + (size_t)b * V, V);
    }
    return (int32_t)B;
}

int32_t kont_batch_result_token(const kont_batch_ctx_t *bc, uint32_t idx) {
    if (!bc || idx >= bc->cur_batch) return -1;
    return bc->out_tokens[idx];
}

uint32_t kont_batch_size(const kont_batch_ctx_t *bc) {
    return bc ? bc->cur_batch : 0;
}

int32_t kont_verify_cow_tree_decode(uint32_t n_layers, uint32_t hidden_dim, uint32_t vocab_size) {
    kont_model_t *m = kont_model_create(n_layers, hidden_dim, 4, 2,
                                        hidden_dim * 2, vocab_size, 4, 42ULL);
    if (!m) return 0;
    kont_arena_t *arena = kont_arena_create(32, kont_model_kv_block_bytes(m));
    kont_decode_ctx_t *ctx = kont_decode_ctx_create(m, 64);
    if (!arena || !ctx) {
        kont_decode_ctx_destroy(ctx); kont_arena_destroy(arena); kont_model_destroy(m);
        return 0;
    }

    kont_seq_t *root = kont_seq_create(arena, 16);
    int32_t tok = 1;
    for (uint32_t p = 0; p < 4; ++p) {
        tok = kont_model_decode_step(m, ctx, root, p, tok, 0ULL);
        if (tok < 0) goto fail;
    }
    if (kont_seq_block_count(root) != 1 || kont_arena_live_blocks(arena) != 1) goto fail;

    kont_seq_t *b1 = kont_seq_fork(root);
    kont_seq_t *b2 = kont_seq_fork(root);
    if (!b1 || !b2 || kont_arena_live_blocks(arena) != 1) goto fail;

    uint64_t mask1 = (1ULL << 2) | (1ULL << 3);
    uint64_t mask2 = (1ULL << 4) | (1ULL << 5);
    int32_t t1 = kont_model_decode_step(m, ctx, b1, 4, tok, mask1);
    int32_t t2 = kont_model_decode_step(m, ctx, b2, 4, tok, mask2);
    if (!((t1 == 2 || t1 == 3) && (t2 == 4 || t2 == 5))) goto fail;
    if (kont_arena_live_blocks(arena) != 3) goto fail;

    kont_seq_release_all(b1);
    kont_seq_release_all(b2);
    kont_seq_release_all(root);
    int ok = (kont_arena_live_blocks(arena) == 0);
    kont_decode_ctx_destroy(ctx); kont_arena_destroy(arena); kont_model_destroy(m);
    return ok ? 1 : 0;

fail:
    kont_decode_ctx_destroy(ctx); kont_arena_destroy(arena); kont_model_destroy(m);
    return 0;
}

/* =========================================================================
 * 6. Fast-Path C11 RadixTree Prefix Cache + Continuum Tool-Aware TTL Pinning
 *    & Autellix PLAS (Program-Level Attained Service) Scheduler
 * ========================================================================= */

typedef struct {
    int      occupied;
    uint64_t prefix_hash;
    int32_t  block_id;
    uint64_t last_access_ms;
    uint64_t ttl_expire_ms;
} kont_radix_entry_t;

struct kont_radix {
    kont_arena_t       *arena;
    uint32_t            capacity;
    uint32_t            live_entries;
    kont_radix_entry_t *entries;
};

kont_radix_t *kont_radix_create(kont_arena_t *arena, uint32_t capacity) {
    if (!arena || capacity == 0) return NULL;
    kont_radix_t *r = (kont_radix_t *)calloc(1, sizeof(kont_radix_t));
    if (!r) return NULL;
    r->entries = (kont_radix_entry_t *)calloc(capacity, sizeof(kont_radix_entry_t));
    if (!r->entries) { free(r); return NULL; }
    r->arena = arena;
    r->capacity = capacity;
    r->live_entries = 0;
    return r;
}

void kont_radix_destroy(kont_radix_t *r) {
    if (!r) return;
    for (uint32_t i = 0; i < r->capacity; ++i) {
        if (r->entries[i].occupied) {
            kont_slab_release(r->arena, r->entries[i].block_id);
        }
    }
    free(r->entries);
    free(r);
}

int32_t kont_radix_insert(kont_radix_t *r, uint64_t prefix_hash, int32_t block_id, uint64_t now_ms) {
    if (!r || block_id < 0) return 0;
    int32_t free_slot = -1;
    for (uint32_t i = 0; i < r->capacity; ++i) {
        if (r->entries[i].occupied) {
            if (r->entries[i].prefix_hash == prefix_hash) {
                r->entries[i].last_access_ms = now_ms;
                return 1;
            }
        } else if (free_slot < 0) {
            free_slot = (int32_t)i;
        }
    }
    if (free_slot < 0) return 0;
    if (kont_slab_retain(r->arena, block_id) < 0) return 0;
    kont_radix_entry_t *e = &r->entries[free_slot];
    e->occupied = 1;
    e->prefix_hash = prefix_hash;
    e->block_id = block_id;
    e->last_access_ms = now_ms;
    e->ttl_expire_ms = 0;
    r->live_entries++;
    return 1;
}

int32_t kont_radix_lookup(kont_radix_t *r, uint64_t prefix_hash, uint64_t now_ms) {
    if (!r) return -1;
    for (uint32_t i = 0; i < r->capacity; ++i) {
        if (r->entries[i].occupied && r->entries[i].prefix_hash == prefix_hash) {
            r->entries[i].last_access_ms = now_ms;
            return r->entries[i].block_id;
        }
    }
    return -1;
}

int32_t kont_radix_pin_ttl(kont_radix_t *r, uint64_t prefix_hash, uint64_t now_ms, uint64_t ttl_ms) {
    if (!r) return 0;
    for (uint32_t i = 0; i < r->capacity; ++i) {
        if (r->entries[i].occupied && r->entries[i].prefix_hash == prefix_hash) {
            uint64_t exp = now_ms + ttl_ms;
            if (exp > r->entries[i].ttl_expire_ms) r->entries[i].ttl_expire_ms = exp;
            r->entries[i].last_access_ms = now_ms;
            return 1;
        }
    }
    return 0;
}

uint32_t kont_radix_evict_lru(kont_radix_t *r, uint64_t now_ms, uint32_t max_evict) {
    if (!r || max_evict == 0) return 0;
    uint32_t evicted = 0;
    while (evicted < max_evict) {
        int32_t victim = -1;
        uint64_t oldest = UINT64_MAX;
        for (uint32_t i = 0; i < r->capacity; ++i) {
            kont_radix_entry_t *e = &r->entries[i];
            if (!e->occupied) continue;
            /* Continuum TTL Guard: NEVER evict a block pinned for an active tool call! */
            if (now_ms < e->ttl_expire_ms) continue;
            if (e->last_access_ms < oldest) {
                oldest = e->last_access_ms;
                victim = (int32_t)i;
            }
        }
        if (victim < 0) break;
        kont_slab_release(r->arena, r->entries[victim].block_id);
        r->entries[victim].occupied = 0;
        r->live_entries--;
        evicted++;
    }
    return evicted;
}

uint32_t kont_radix_live_entries(const kont_radix_t *r) {
    return r ? r->live_entries : 0;
}

/* Autellix PLAS (Program-Level Attained Service) Fast-Path Scheduler */

typedef struct {
    int      active;
    uint32_t prog_id;
    uint32_t attained_tokens;
    uint32_t remaining_tokens;
    uint64_t arrival_step;
} kont_prog_entry_t;

struct kont_plas {
    uint32_t           max_programs;
    uint32_t           last_picked_count;
    uint32_t          *last_picked;
    kont_prog_entry_t *progs;
};

kont_plas_t *kont_plas_create(uint32_t max_programs) {
    if (max_programs == 0) return NULL;
    kont_plas_t *s = (kont_plas_t *)calloc(1, sizeof(kont_plas_t));
    if (!s) return NULL;
    s->progs = (kont_prog_entry_t *)calloc(max_programs, sizeof(kont_prog_entry_t));
    s->last_picked = (uint32_t *)calloc(max_programs, sizeof(uint32_t));
    if (!s->progs || !s->last_picked) {
        free(s->progs); free(s->last_picked); free(s);
        return NULL;
    }
    s->max_programs = max_programs;
    return s;
}

void kont_plas_destroy(kont_plas_t *s) {
    if (!s) return;
    free(s->progs);
    free(s->last_picked);
    free(s);
}

int32_t kont_plas_submit(kont_plas_t *s, uint32_t prog_id, uint32_t remaining_tokens, uint64_t arrival_step) {
    if (!s || remaining_tokens == 0) return 0;
    for (uint32_t i = 0; i < s->max_programs; ++i) {
        if (!s->progs[i].active) {
            s->progs[i].active = 1;
            s->progs[i].prog_id = prog_id;
            s->progs[i].attained_tokens = 0;
            s->progs[i].remaining_tokens = remaining_tokens;
            s->progs[i].arrival_step = arrival_step;
            return 1;
        }
    }
    return 0;
}

int32_t kont_plas_step(kont_plas_t *s, uint32_t token_budget, int32_t use_plas) {
    if (!s || token_budget == 0) return 0;
    s->last_picked_count = 0;
    uint8_t *chosen = (uint8_t *)calloc(s->max_programs, 1);
    if (!chosen) return 0;

    for (uint32_t slot = 0; slot < token_budget; ++slot) {
        int32_t best = -1;
        for (uint32_t i = 0; i < s->max_programs; ++i) {
            if (!s->progs[i].active || chosen[i]) continue;
            if (best < 0) {
                best = (int32_t)i;
            } else if (use_plas) {
                /* Autellix PLAS: lowest attained service first; FIFO tie-break */
                if (s->progs[i].attained_tokens < s->progs[best].attained_tokens ||
                    (s->progs[i].attained_tokens == s->progs[best].attained_tokens &&
                     s->progs[i].arrival_step < s->progs[best].arrival_step)) {
                    best = (int32_t)i;
                }
            } else {
                /* FIFO baseline: earliest arrival first */
                if (s->progs[i].arrival_step < s->progs[best].arrival_step) {
                    best = (int32_t)i;
                }
            }
        }
        if (best < 0) break;
        chosen[best] = 1;
        s->last_picked[s->last_picked_count++] = s->progs[best].prog_id;
        s->progs[best].attained_tokens++;
        s->progs[best].remaining_tokens--;
        if (s->progs[best].remaining_tokens == 0) {
            s->progs[best].active = 0;
        }
    }
    free(chosen);
    return (int32_t)s->last_picked_count;
}

uint32_t kont_plas_last_picked_count(const kont_plas_t *s) {
    return s ? s->last_picked_count : 0;
}

uint32_t kont_plas_last_picked_at(const kont_plas_t *s, uint32_t idx) {
    if (!s || idx >= s->last_picked_count) return 0;
    return s->last_picked[idx];
}

static int cmp_u32(const void *a, const void *b) {
    uint32_t va = *(const uint32_t *)a;
    uint32_t vb = *(const uint32_t *)b;
    return (va > vb) - (va < vb);
}

static uint32_t run_plas_sim_p95(uint32_t n_monoliths, uint32_t n_short_agents,
                                 uint32_t budget, int32_t use_plas) {
    uint32_t total = n_monoliths + n_short_agents;
    kont_plas_t *sched = kont_plas_create(total + 8);
    uint32_t *short_lat = (uint32_t *)calloc(n_short_agents, sizeof(uint32_t));
    uint32_t *short_done = (uint32_t *)calloc(n_short_agents, sizeof(uint32_t));
    if (!sched || !short_lat || !short_done) {
        kont_plas_destroy(sched); free(short_lat); free(short_done);
        return 1;
    }
    /* Long monolithic requests (256 tokens each) arrive at step 0 */
    for (uint32_t i = 0; i < n_monoliths; ++i) {
        kont_plas_submit(sched, 1000u + i, 256u, 0);
    }
    /* Short agent calls (12 tokens each) arrive shortly after (step 20..20+n_short) */
    uint32_t short_submitted = 0;
    uint32_t short_completed = 0;
    uint32_t step = 0;
    while (short_completed < n_short_agents && step < 100000u) {
        while (short_submitted < n_short_agents && step >= 20u + short_submitted) {
            kont_plas_submit(sched, short_submitted, 12u, step);
            short_submitted++;
        }
        int32_t picked = kont_plas_step(sched, budget, use_plas);
        if (picked == 0 && short_submitted == n_short_agents) break;
        step++;
        for (uint32_t k = 0; k < (uint32_t)picked; ++k) {
            uint32_t pid = kont_plas_last_picked_at(sched, k);
            if (pid < n_short_agents) {
                short_done[pid]++;
                if (short_done[pid] == 12u) {
                    short_lat[pid] = step - (20u + pid);
                    short_completed++;
                }
            }
        }
    }
    qsort(short_lat, n_short_agents, sizeof(uint32_t), cmp_u32);
    uint32_t p95_idx = (uint32_t)((n_short_agents * 95u) / 100u);
    if (p95_idx >= n_short_agents) p95_idx = n_short_agents - 1u;
    uint32_t p95 = short_lat[p95_idx];
    kont_plas_destroy(sched);
    free(short_lat);
    free(short_done);
    return p95 > 0 ? p95 : 1u;
}

uint32_t kont_plas_bench_vs_fifo_x100(uint32_t n_monoliths, uint32_t n_short_agents, uint32_t budget) {
    if (n_monoliths == 0 || n_short_agents == 0 || budget == 0) return 100;
    uint32_t p95_fifo = run_plas_sim_p95(n_monoliths, n_short_agents, budget, 0);
    uint32_t p95_plas = run_plas_sim_p95(n_monoliths, n_short_agents, budget, 1);
    return (uint32_t)(((uint64_t)p95_fifo * 100ULL) / (uint64_t)p95_plas);
}

#if !defined(KONT_ENABLE_METAL) || !defined(__APPLE__)
int32_t kont_metal_available(void) { return 0; }
const char *kont_metal_device_name(void) { return "unavailable"; }
int32_t kont_metal_has_unified_memory(void) { return 0; }
uint32_t kont_metal_working_set_mb(void) { return 0; }
int32_t kont_metal_verify_0ulp_gemm_f32(uint32_t dim, uint32_t batch_size) { (void)dim; (void)batch_size; return 0; }
int32_t kont_metal_verify_0ulp_gemm_f16(uint32_t dim, uint32_t batch_size) { (void)dim; (void)batch_size; return 0; }
int32_t kont_metal_verify_0ulp_gemm_q4(uint32_t dim, uint32_t batch_size) { (void)dim; (void)batch_size; return 0; }
int32_t kont_metal_verify_0ulp_rmsnorm_f32(uint32_t dim, uint32_t batch_size) { (void)dim; (void)batch_size; return 0; }
uint64_t kont_metal_bench_bitset_152k(uint32_t batch_size, uint32_t iters) { (void)batch_size; (void)iters; return 0; }
kont_metal_ctx_t *kont_metal_ctx_create(const kont_model_t *m, kont_arena_t *a, uint32_t mb, uint32_t ms) { (void)m; (void)a; (void)mb; (void)ms; return NULL; }
void kont_metal_ctx_destroy(kont_metal_ctx_t *mc) { (void)mc; }
int32_t kont_metal_ctx_zero_copy_arena(const kont_metal_ctx_t *mc) { (void)mc; return 0; }
int32_t kont_metal_batch_exec(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc, int32_t det) { (void)mc; (void)bc; (void)det; return 0; }
int32_t kont_metal_batch_exec_ex(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc, int32_t det, int32_t cl) { (void)mc; (void)bc; (void)det; (void)cl; return 0; }
#endif
