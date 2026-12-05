/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H19 + M1 (`H19b`): Wait-Free Seqlock Bounded Flat C11 Algebraic
 * Speculative Memo-Tree Index with 128-Byte Apple Silicon Cacheline-Padded
 * Sharded Telemetry (`csrc/core/spec_memo_tree.c`).
 *
 * Upgrades Round 12's `pthread_rwlock_t` + contiguous shared atomic counters
 * (which suffered 128B cacheline ping-pong across M2 Pro's 2x16 MiB P-core L2
 * clusters: 10.80M/s 1T -> 2.35M/s 8T) to a strict C11 Boehm optimistic
 * seqlock (ZERO shared cacheline writes on the entire read path, all shared
 * slots `_Atomic` relaxed for 100% C11 data-race freedom, bounded retry cap
 * `64` -> wait-free safe miss) + 16 x `_Alignas(128)` thread-local stripes!
 */

#include "kont_spec_memo_tree.h"
#include "kont_silicon_concurrency.h"
#include "kont_single_host_barrier.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define KONT_SMT_MAX_TRACES      4096u
#define KONT_SMT_MAX_LEN         4096u
#define KONT_SMT_STAT_STRIPES    KONT_PLATFORM_STAT_STRIPES
#define KONT_SMT_MAX_SEQ_RETRIES 64u   /* bounded wait-free reader cap */

static inline void smt_cpu_pause(void) {
    kont_platform_cpu_pause();
}

static void *smt_alloc_aligned_zero(size_t align, size_t bytes) {
    size_t sz = (bytes == 0u) ? align : ((bytes + align - 1u) & ~(align - 1u));
    void *p = NULL;
    if (posix_memalign(&p, align, sz) != 0 || !p) {
        return NULL;
    }
    memset(p, 0, sz);
    return p;
}

typedef struct {
    _Atomic uint64_t model_digest;
    _Atomic uint64_t zone_mask;
    _Atomic uint64_t fact_kt;
    _Atomic uint64_t seq_gen;   /* strictly monotonic insertion sequence */
    _Atomic uint32_t quant_mode;
    _Atomic uint32_t len;
    _Atomic uint32_t valid;
    uint32_t         pad;
} kont_smt_trace_hdr_t;

typedef struct {
    _Atomic uint64_t hash;
    _Atomic uint64_t seq_gen;
    _Atomic uint32_t trace_slot;
    _Atomic uint32_t offset; /* offset right AFTER the 4-token anchor (`>= 4`) */
    _Atomic uint32_t occupied;
    uint32_t         pad;
} kont_smt_bucket_t;

/* Each reader stripe occupies one exclusive native cacheline (128 B on M-series). */
typedef struct {
    KONT_ALIGN_CACHELINE _Atomic uint64_t lookups;
    _Atomic uint64_t hits;
    _Atomic uint64_t tokens_grafted;
    _Atomic uint64_t seq_retries;
    uint8_t pad[KONT_PLATFORM_CACHELINE_BYTES - 4u * sizeof(uint64_t)];
} kont_smt_stat_stripe_t;

_Static_assert(sizeof(kont_smt_stat_stripe_t) == KONT_PLATFORM_CACHELINE_BYTES,
               "kont_smt_stat_stripe_t must be exactly one native platform cacheline");

struct kont_smt_index {
    /* Read-mostly seqlock word isolated on its own 128B cacheline! */
    _Alignas(KONT_SILICON_CACHELINE_BYTES) _Atomic uint64_t seq;
    uint32_t               cap_traces;
    uint32_t               max_trace_len;
    uint32_t               bucket_mask; /* bucket_count - 1 (power of 2) */
    uint32_t               pad0;
    kont_smt_trace_hdr_t  *hdrs;
    _Atomic uint32_t      *tok_pool;    /* cap_traces * max_trace_len */
    kont_smt_bucket_t     *buckets;
    _Atomic uint64_t       dirty_mask;
    _Atomic uint64_t       max_valid_kt;

    /* Writer-only state isolated onto a separate 128B cacheline! */
    _Alignas(KONT_SILICON_CACHELINE_BYTES) pthread_mutex_t wr_mu;
    uint32_t               write_cursor;
    uint64_t               next_seq;
    _Atomic uint64_t       live_traces;
    _Atomic uint64_t       recorded_total;
    _Atomic uint64_t       retracted_traces;

    /* 16 x 128B = 2 KiB per-thread read telemetry stripes (0 cross-core bounce!). */
    _Alignas(KONT_SILICON_CACHELINE_BYTES) kont_smt_stat_stripe_t stripes[KONT_SMT_STAT_STRIPES];
};

static _Atomic uint32_t g_smt_next_stripe = 0u;
static _Thread_local uint32_t tl_smt_stripe = 0u;
static _Thread_local int32_t  tl_smt_stripe_init = 0;

static inline uint32_t smt_my_stripe(void) {
    if (!tl_smt_stripe_init) {
        tl_smt_stripe = atomic_fetch_add_explicit(&g_smt_next_stripe, 1u, memory_order_relaxed)
                        & (KONT_SMT_STAT_STRIPES - 1u);
        tl_smt_stripe_init = 1;
    }
    return tl_smt_stripe;
}

static inline uint64_t smt_wr_begin(kont_smt_index_t *idx) {
    pthread_mutex_lock(&idx->wr_mu);
    uint64_t s = atomic_load_explicit(&idx->seq, memory_order_relaxed);
    /* Boehm C11 seqlock writer begin: publish odd seq, then release fence
     * before any subsequent relaxed atomic data stores. */
    atomic_store_explicit(&idx->seq, s + 1ULL, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    return s;
}

static inline void smt_wr_end(kont_smt_index_t *idx, uint64_t prev_even_seq) {
    /* Publish even seq with release ordering after all relaxed data stores. */
    atomic_store_explicit(&idx->seq, prev_even_seq + 2ULL, memory_order_release);
    pthread_mutex_unlock(&idx->wr_mu);
}

static uint32_t next_pow2_u32(uint32_t x) {
    uint32_t p = 64u;
    while (p < x && p < (1u << 20)) {
        p <<= 1;
    }
    return p;
}

kont_smt_index_t *kont_smt_create(uint32_t cap_traces, uint32_t max_trace_len) {
    if (cap_traces == 0u || cap_traces > KONT_SMT_MAX_TRACES ||
        max_trace_len <= KONT_SMT_ANCHOR_K || max_trace_len > KONT_SMT_MAX_LEN) {
        return NULL;
    }
    kont_smt_index_t *idx = (kont_smt_index_t *)smt_alloc_aligned_zero(
        KONT_SILICON_CACHELINE_BYTES, sizeof(*idx));
    if (!idx) return NULL;
    uint64_t want_b = (uint64_t)cap_traces * (uint64_t)(max_trace_len / 2u + 1u);
    uint32_t nb = next_pow2_u32((want_b > (1ULL << 18)) ? (1u << 18) : (uint32_t)want_b);
    idx->hdrs = (kont_smt_trace_hdr_t *)smt_alloc_aligned_zero(
        KONT_SILICON_CACHELINE_BYTES, (size_t)cap_traces * sizeof(kont_smt_trace_hdr_t));
    idx->tok_pool = (_Atomic uint32_t *)smt_alloc_aligned_zero(
        KONT_SILICON_CACHELINE_BYTES,
        (size_t)cap_traces * (size_t)max_trace_len * sizeof(_Atomic uint32_t));
    idx->buckets = (kont_smt_bucket_t *)smt_alloc_aligned_zero(
        KONT_SILICON_CACHELINE_BYTES, (size_t)nb * sizeof(kont_smt_bucket_t));
    if (!idx->hdrs || !idx->tok_pool || !idx->buckets ||
        pthread_mutex_init(&idx->wr_mu, NULL) != 0) {
        free(idx->hdrs);
        free(idx->tok_pool);
        free(idx->buckets);
        free(idx);
        return NULL;
    }
    idx->cap_traces = cap_traces;
    idx->max_trace_len = max_trace_len;
    idx->bucket_mask = nb - 1u;
    atomic_store_explicit(&idx->seq, 0ULL, memory_order_relaxed);
    atomic_store_explicit(&idx->dirty_mask, 0ULL, memory_order_relaxed);
    atomic_store_explicit(&idx->max_valid_kt, UINT64_MAX, memory_order_relaxed);
    return idx;
}

void kont_smt_destroy(kont_smt_index_t *idx) {
    if (!idx) return;
    pthread_mutex_destroy(&idx->wr_mu);
    free(idx->hdrs);
    free(idx->tok_pool);
    free(idx->buckets);
    free(idx);
}

int32_t kont_smt_record_trace(kont_smt_index_t *idx, uint64_t model_digest,
                              uint32_t quant_mode, uint64_t zone_mask, uint64_t fact_kt,
                              const uint32_t *toks, uint32_t len) {
    if (!idx || !toks || len <= KONT_SMT_ANCHOR_K) {
        return 0;
    }
    uint32_t copy_len = (len < idx->max_trace_len) ? len : idx->max_trace_len;
    pthread_mutex_lock(&idx->wr_mu);
    uint64_t dm = atomic_load_explicit(&idx->dirty_mask, memory_order_relaxed);
    uint64_t mkt = atomic_load_explicit(&idx->max_valid_kt, memory_order_relaxed);
    if (!kont_smt_trace_valid(model_digest, quant_mode, zone_mask, fact_kt,
                              model_digest, quant_mode, dm, mkt)) {
        pthread_mutex_unlock(&idx->wr_mu);
        return 0;
    }
    uint64_t prev_seq = atomic_load_explicit(&idx->seq, memory_order_relaxed);
    atomic_store_explicit(&idx->seq, prev_seq + 1ULL, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);

    uint32_t sl = idx->write_cursor;
    idx->write_cursor = (sl + 1u) % idx->cap_traces;
    kont_smt_trace_hdr_t *h = &idx->hdrs[sl];
    int32_t was_valid = (int32_t)atomic_load_explicit(&h->valid, memory_order_relaxed);
    uint64_t sg = ++idx->next_seq;
    atomic_store_explicit(&h->model_digest, model_digest, memory_order_relaxed);
    atomic_store_explicit(&h->quant_mode, quant_mode, memory_order_relaxed);
    atomic_store_explicit(&h->zone_mask, zone_mask, memory_order_relaxed);
    atomic_store_explicit(&h->fact_kt, fact_kt, memory_order_relaxed);
    atomic_store_explicit(&h->seq_gen, sg, memory_order_relaxed);
    atomic_store_explicit(&h->len, copy_len, memory_order_relaxed);
    atomic_store_explicit(&h->valid, 1u, memory_order_relaxed);

    _Atomic uint32_t *dst = idx->tok_pool + (size_t)sl * (size_t)idx->max_trace_len;
    for (uint32_t i = 0u; i < copy_len; ++i) {
        atomic_store_explicit(&dst[i], toks[i], memory_order_relaxed);
    }

    uint32_t mask = idx->bucket_mask;
    for (uint32_t i = 0u; i + KONT_SMT_ANCHOR_K < copy_len; ++i) {
        uint64_t ah = kont_smt_anchor_hash(model_digest, quant_mode, toks + i);
        uint32_t bi = (uint32_t)ah & mask;
        kont_smt_bucket_t *b0 = &idx->buckets[bi];
        kont_smt_bucket_t *b1 = &idx->buckets[(bi + 1u) & mask];
        uint32_t o0 = atomic_load_explicit(&b0->occupied, memory_order_relaxed);
        uint64_t h0 = atomic_load_explicit(&b0->hash, memory_order_relaxed);
        uint32_t o1 = atomic_load_explicit(&b1->occupied, memory_order_relaxed);
        uint64_t h1 = atomic_load_explicit(&b1->hash, memory_order_relaxed);
        kont_smt_bucket_t *tgt = (!o0 || h0 == ah) ? b0
                               : (!o1 || h1 == ah) ? b1
                               : (atomic_load_explicit(&b0->seq_gen, memory_order_relaxed) <=
                                  atomic_load_explicit(&b1->seq_gen, memory_order_relaxed)) ? b0 : b1;
        atomic_store_explicit(&tgt->hash, ah, memory_order_relaxed);
        atomic_store_explicit(&tgt->seq_gen, sg, memory_order_relaxed);
        atomic_store_explicit(&tgt->trace_slot, sl, memory_order_relaxed);
        atomic_store_explicit(&tgt->offset, i + KONT_SMT_ANCHOR_K, memory_order_relaxed);
        atomic_store_explicit(&tgt->occupied, 1u, memory_order_relaxed);
    }
    if (!was_valid) {
        atomic_fetch_add_explicit(&idx->live_traces, 1ULL, memory_order_relaxed);
    }
    atomic_fetch_add_explicit(&idx->recorded_total, 1ULL, memory_order_relaxed);
    smt_wr_end(idx, prev_seq);
    return 1;
}

uint32_t kont_smt_graft_draft(kont_smt_index_t *idx, uint64_t model_digest,
                              uint32_t quant_mode, const uint32_t tail4[4],
                              uint32_t max_w, uint32_t *out_toks) {
    if (!idx || !tail4 || !out_toks || max_w == 0u) {
        return 0u;
    }
    uint32_t cap_w = (max_w > KONT_SMT_MAX_DRAFT) ? KONT_SMT_MAX_DRAFT : max_w;
    uint64_t ah = kont_smt_anchor_hash(model_digest, quant_mode, tail4);
    uint32_t mask = idx->bucket_mask;
    uint32_t cap_tr = idx->cap_traces;
    uint32_t max_len = idx->max_trace_len;
    uint32_t bi = (uint32_t)ah & mask;

    kont_smt_stat_stripe_t *st = &idx->stripes[smt_my_stripe()];
    uint32_t tmp[KONT_SMT_MAX_DRAFT];

    for (uint32_t attempt = 0u; attempt < KONT_SMT_MAX_SEQ_RETRIES; ++attempt) {
        uint64_t s0 = atomic_load_explicit(&idx->seq, memory_order_acquire);
        if ((s0 & 1ULL) != 0ULL) {
            smt_cpu_pause();
            continue;
        }
        uint64_t dm = atomic_load_explicit(&idx->dirty_mask, memory_order_relaxed);
        uint64_t mkt = atomic_load_explicit(&idx->max_valid_kt, memory_order_relaxed);
        uint32_t best_got = 0u;
        uint64_t best_seq = 0ULL;
        uint32_t best_sl = 0u;
        uint32_t best_off = 0u;

        for (uint32_t probe = 0u; probe < 2u; ++probe) {
            const kont_smt_bucket_t *b = &idx->buckets[(bi + probe) & mask];
            if (!atomic_load_explicit(&b->occupied, memory_order_relaxed) ||
                atomic_load_explicit(&b->hash, memory_order_relaxed) != ah) {
                continue;
            }
            uint32_t sl = atomic_load_explicit(&b->trace_slot, memory_order_relaxed);
            uint32_t off = atomic_load_explicit(&b->offset, memory_order_relaxed);
            uint64_t bsg = atomic_load_explicit(&b->seq_gen, memory_order_relaxed);
            if (sl >= cap_tr || off < KONT_SMT_ANCHOR_K || off >= max_len) {
                continue;
            }
            const kont_smt_trace_hdr_t *h = &idx->hdrs[sl];
            uint32_t hval = atomic_load_explicit(&h->valid, memory_order_relaxed);
            uint64_t hsg = atomic_load_explicit(&h->seq_gen, memory_order_relaxed);
            uint32_t hlen = atomic_load_explicit(&h->len, memory_order_relaxed);
            if (!hval || hsg != bsg || hlen > max_len || off >= hlen) {
                continue;
            }
            uint64_t hmd = atomic_load_explicit(&h->model_digest, memory_order_relaxed);
            uint32_t hqm = atomic_load_explicit(&h->quant_mode, memory_order_relaxed);
            uint64_t hzm = atomic_load_explicit(&h->zone_mask, memory_order_relaxed);
            uint64_t hkt = atomic_load_explicit(&h->fact_kt, memory_order_relaxed);
            if (!kont_smt_trace_valid(hmd, hqm, hzm, hkt, model_digest, quant_mode, dm, mkt)) {
                continue;
            }
            const _Atomic uint32_t *tp = idx->tok_pool + (size_t)sl * (size_t)max_len;
            const _Atomic uint32_t *anc = tp + (off - KONT_SMT_ANCHOR_K);
            if (atomic_load_explicit(&anc[0], memory_order_relaxed) != tail4[0] ||
                atomic_load_explicit(&anc[1], memory_order_relaxed) != tail4[1] ||
                atomic_load_explicit(&anc[2], memory_order_relaxed) != tail4[2] ||
                atomic_load_explicit(&anc[3], memory_order_relaxed) != tail4[3]) {
                continue;
            }
            uint32_t avail = hlen - off;
            uint32_t take = (avail < cap_w) ? avail : cap_w;
            if (take > best_got || (take == best_got && hsg > best_seq)) {
                best_got = take;
                best_seq = hsg;
                best_sl = sl;
                best_off = off;
            }
        }
        if (best_got > 0u) {
            const _Atomic uint32_t *src = idx->tok_pool + (size_t)best_sl * (size_t)max_len + best_off;
            for (uint32_t k = 0u; k < best_got; ++k) {
                tmp[k] = atomic_load_explicit(&src[k], memory_order_relaxed);
            }
        }
        /* Boehm C11 seqlock reader fence: confirm zero concurrent writer tore snapshot. */
        atomic_thread_fence(memory_order_acquire);
        uint64_t s1 = atomic_load_explicit(&idx->seq, memory_order_relaxed);
        if (kont_seqlock_snapshot_valid(s0, s1)) {
            if (best_got > 0u) {
                memcpy(out_toks, tmp, (size_t)best_got * sizeof(uint32_t));
                atomic_fetch_add_explicit(&st->hits, 1ULL, memory_order_relaxed);
                atomic_fetch_add_explicit(&st->tokens_grafted, (uint64_t)best_got, memory_order_relaxed);
            }
            atomic_fetch_add_explicit(&st->lookups, 1ULL, memory_order_relaxed);
            if (attempt > 0u) {
                atomic_fetch_add_explicit(&st->seq_retries, (uint64_t)attempt, memory_order_relaxed);
            }
            return best_got;
        }
        smt_cpu_pause();
    }
    /* Bounded wait-free cap exhausted under continuous writer storm -> safe 0-ULP miss. */
    atomic_fetch_add_explicit(&st->lookups, 1ULL, memory_order_relaxed);
    atomic_fetch_add_explicit(&st->seq_retries, (uint64_t)KONT_SMT_MAX_SEQ_RETRIES, memory_order_relaxed);
    return 0u;
}

uint32_t kont_smt_retract_zones(kont_smt_index_t *idx, uint64_t dirty_mask, uint64_t max_valid_kt) {
    if (!idx) return 0u;
    uint64_t prev_seq = smt_wr_begin(idx);
    uint64_t dm = atomic_load_explicit(&idx->dirty_mask, memory_order_relaxed) | dirty_mask;
    uint64_t mkt = atomic_load_explicit(&idx->max_valid_kt, memory_order_relaxed);
    if (max_valid_kt < mkt) {
        mkt = max_valid_kt;
    }
    atomic_store_explicit(&idx->dirty_mask, dm, memory_order_relaxed);
    atomic_store_explicit(&idx->max_valid_kt, mkt, memory_order_relaxed);
    uint32_t dropped = 0u;
    for (uint32_t i = 0u; i < idx->cap_traces; ++i) {
        kont_smt_trace_hdr_t *h = &idx->hdrs[i];
        if (!atomic_load_explicit(&h->valid, memory_order_relaxed)) continue;
        uint64_t hmd = atomic_load_explicit(&h->model_digest, memory_order_relaxed);
        uint32_t hqm = atomic_load_explicit(&h->quant_mode, memory_order_relaxed);
        uint64_t hzm = atomic_load_explicit(&h->zone_mask, memory_order_relaxed);
        uint64_t hkt = atomic_load_explicit(&h->fact_kt, memory_order_relaxed);
        if (!kont_smt_trace_valid(hmd, hqm, hzm, hkt, hmd, hqm, dm, mkt)) {
            atomic_store_explicit(&h->valid, 0u, memory_order_relaxed);
            ++dropped;
        }
    }
    if (dropped > 0u) {
        atomic_fetch_sub_explicit(&idx->live_traces, (uint64_t)dropped, memory_order_relaxed);
        atomic_fetch_add_explicit(&idx->retracted_traces, (uint64_t)dropped, memory_order_relaxed);
    }
    smt_wr_end(idx, prev_seq);
    return dropped;
}

int32_t kont_smt_stats(const kont_smt_index_t *idx, uint64_t out6[6]) {
    if (!idx || !out6) return 0;
    uint64_t lookups = 0ULL, hits = 0ULL, toks = 0ULL;
    for (uint32_t i = 0u; i < KONT_SMT_STAT_STRIPES; ++i) {
        lookups += atomic_load_explicit(&idx->stripes[i].lookups, memory_order_relaxed);
        hits += atomic_load_explicit(&idx->stripes[i].hits, memory_order_relaxed);
        toks += atomic_load_explicit(&idx->stripes[i].tokens_grafted, memory_order_relaxed);
    }
    out6[0] = atomic_load_explicit(&idx->live_traces, memory_order_relaxed);
    out6[1] = atomic_load_explicit(&idx->recorded_total, memory_order_relaxed);
    out6[2] = lookups;
    out6[3] = hits;
    out6[4] = toks;
    out6[5] = atomic_load_explicit(&idx->retracted_traces, memory_order_relaxed);
    return 1;
}

uint32_t kont_smt_graft_batch(kont_smt_index_t *idx, uint64_t model_digest,
                              uint32_t quant_mode, const uint32_t *tails_4b,
                              uint32_t batch_size, uint32_t max_w,
                              uint32_t *out_toks, uint32_t *out_lens) {
    if (!idx || !tails_4b || !out_toks || !out_lens ||
        batch_size == 0u || batch_size > KONT_M9_MAX_BATCH || max_w == 0u) {
        return 0u;
    }
    uint32_t cap_w = kont_m9_clamp_batch_w(max_w);
    uint32_t mask = idx->bucket_mask;
    uint32_t cap_tr = idx->cap_traces;
    uint32_t max_len = idx->max_trace_len;
    kont_smt_stat_stripe_t *st = &idx->stripes[smt_my_stripe()];

    for (uint32_t attempt = 0u; attempt < KONT_SMT_MAX_SEQ_RETRIES; ++attempt) {
        uint64_t s0 = atomic_load_explicit(&idx->seq, memory_order_acquire);
        if ((s0 & 1ULL) != 0ULL) {
            smt_cpu_pause();
            continue;
        }
        uint64_t dm = atomic_load_explicit(&idx->dirty_mask, memory_order_relaxed);
        uint64_t mkt = atomic_load_explicit(&idx->max_valid_kt, memory_order_relaxed);
        uint32_t tot_toks = 0u;
        uint32_t tot_hits = 0u;

        for (uint32_t item = 0u; item < batch_size; ++item) {
            const uint32_t *tail4 = tails_4b + (size_t)item * 4u;
            uint64_t ah = kont_smt_anchor_hash(model_digest, quant_mode, tail4);
            uint32_t bi = (uint32_t)ah & mask;
            uint32_t best_got = 0u;
            uint64_t best_seq = 0ULL;
            uint32_t best_sl = 0u;
            uint32_t best_off = 0u;

            for (uint32_t probe = 0u; probe < 2u; ++probe) {
                const kont_smt_bucket_t *b = &idx->buckets[(bi + probe) & mask];
                if (!atomic_load_explicit(&b->occupied, memory_order_relaxed) ||
                    atomic_load_explicit(&b->hash, memory_order_relaxed) != ah) {
                    continue;
                }
                uint32_t sl = atomic_load_explicit(&b->trace_slot, memory_order_relaxed);
                uint32_t off = atomic_load_explicit(&b->offset, memory_order_relaxed);
                uint64_t bsg = atomic_load_explicit(&b->seq_gen, memory_order_relaxed);
                if (sl >= cap_tr || off < KONT_SMT_ANCHOR_K || off >= max_len) {
                    continue;
                }
                const kont_smt_trace_hdr_t *h = &idx->hdrs[sl];
                uint32_t hval = atomic_load_explicit(&h->valid, memory_order_relaxed);
                uint64_t hsg = atomic_load_explicit(&h->seq_gen, memory_order_relaxed);
                uint32_t hlen = atomic_load_explicit(&h->len, memory_order_relaxed);
                if (!hval || hsg != bsg || hlen > max_len || off >= hlen) {
                    continue;
                }
                uint64_t hmd = atomic_load_explicit(&h->model_digest, memory_order_relaxed);
                uint32_t hqm = atomic_load_explicit(&h->quant_mode, memory_order_relaxed);
                uint64_t hzm = atomic_load_explicit(&h->zone_mask, memory_order_relaxed);
                uint64_t hkt = atomic_load_explicit(&h->fact_kt, memory_order_relaxed);
                if (!kont_smt_trace_valid(hmd, hqm, hzm, hkt, model_digest, quant_mode, dm, mkt)) {
                    continue;
                }
                const _Atomic uint32_t *tp = idx->tok_pool + (size_t)sl * (size_t)max_len;
                const _Atomic uint32_t *anc = tp + (off - KONT_SMT_ANCHOR_K);
                if (atomic_load_explicit(&anc[0], memory_order_relaxed) != tail4[0] ||
                    atomic_load_explicit(&anc[1], memory_order_relaxed) != tail4[1] ||
                    atomic_load_explicit(&anc[2], memory_order_relaxed) != tail4[2] ||
                    atomic_load_explicit(&anc[3], memory_order_relaxed) != tail4[3]) {
                    continue;
                }
                uint32_t avail = hlen - off;
                uint32_t take = (avail < cap_w) ? avail : cap_w;
                if (take > best_got || (take == best_got && hsg > best_seq)) {
                    best_got = take;
                    best_seq = hsg;
                    best_sl = sl;
                    best_off = off;
                }
            }
            out_lens[item] = best_got;
            if (best_got > 0u) {
                uint32_t *dst = out_toks + (size_t)item * (size_t)cap_w;
                const _Atomic uint32_t *src = idx->tok_pool + (size_t)best_sl * (size_t)max_len + best_off;
                for (uint32_t k = 0u; k < best_got; ++k) {
                    dst[k] = atomic_load_explicit(&src[k], memory_order_relaxed);
                }
                tot_toks += best_got;
                ++tot_hits;
            }
        }
        /* Single acquire fence validates ALL `batch_size` items atomically! */
        atomic_thread_fence(memory_order_acquire);
        uint64_t s1 = atomic_load_explicit(&idx->seq, memory_order_relaxed);
        if (kont_m9_batch_seq_ok(s0, s1)) {
            atomic_fetch_add_explicit(&st->lookups, (uint64_t)batch_size, memory_order_relaxed);
            if (tot_hits > 0u) {
                atomic_fetch_add_explicit(&st->hits, (uint64_t)tot_hits, memory_order_relaxed);
                atomic_fetch_add_explicit(&st->tokens_grafted, (uint64_t)tot_toks, memory_order_relaxed);
            }
            if (attempt > 0u) {
                atomic_fetch_add_explicit(&st->seq_retries, (uint64_t)attempt, memory_order_relaxed);
            }
            return tot_toks;
        }
        smt_cpu_pause();
    }
    /* Bounded wait-free cap exhausted -> fail-closed safe zero-token batch. */
    memset(out_lens, 0, (size_t)batch_size * sizeof(uint32_t));
    atomic_fetch_add_explicit(&st->lookups, (uint64_t)batch_size, memory_order_relaxed);
    atomic_fetch_add_explicit(&st->seq_retries, (uint64_t)KONT_SMT_MAX_SEQ_RETRIES, memory_order_relaxed);
    return 0u;
}
