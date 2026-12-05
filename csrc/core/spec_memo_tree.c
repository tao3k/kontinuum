/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H19: Bounded Flat C11 Algebraic Speculative Memo-Tree Index
 * (`csrc/core/spec_memo_tree.c`).
 *
 * Pre-allocates a ring of verified token traces + fixed open-addressed 4-gram
 * anchor table (`zero hot-path malloc`), supporting O(1) sub-microsecond
 * `W in [1..63]` continuation grafting with exact 4-token collision check,
 * `(model_digest, quant_mode)` domain separation, and bi-temporal zone/kt
 * retraction. Protected by an internal POSIX pthread rwlock (read-parallel!).
 */

#include "kont_spec_memo_tree.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define KONT_SMT_MAX_TRACES 4096u
#define KONT_SMT_MAX_LEN    4096u

typedef struct {
    uint64_t model_digest;
    uint32_t quant_mode;
    uint64_t zone_mask;
    uint64_t fact_kt;
    uint64_t seq_gen;   /* strictly monotonic insertion sequence */
    uint32_t len;
    uint32_t valid;
} kont_smt_trace_hdr_t;

typedef struct {
    uint64_t hash;
    uint64_t seq_gen;
    uint32_t trace_slot;
    uint32_t offset; /* offset right AFTER the 4-token anchor (`>= 4`) */
    uint32_t occupied;
} kont_smt_bucket_t;

struct kont_smt_index {
    pthread_rwlock_t      rw;
    uint32_t              cap_traces;
    uint32_t              max_trace_len;
    uint32_t              bucket_mask; /* bucket_count - 1 (power of 2) */
    uint32_t              write_cursor;
    uint64_t              next_seq;
    uint64_t              dirty_mask;
    uint64_t              max_valid_kt;
    kont_smt_trace_hdr_t *hdrs;
    uint32_t             *tok_pool; /* cap_traces * max_trace_len */
    kont_smt_bucket_t    *buckets;
    _Atomic uint64_t      live_traces;
    _Atomic uint64_t      recorded_total;
    _Atomic uint64_t      lookups;
    _Atomic uint64_t      hits;
    _Atomic uint64_t      tokens_grafted;
    _Atomic uint64_t      retracted_traces;
};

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
    kont_smt_index_t *idx = (kont_smt_index_t *)calloc(1u, sizeof(*idx));
    if (!idx) return NULL;
    uint64_t want_b = (uint64_t)cap_traces * (uint64_t)(max_trace_len / 2u + 1u);
    uint32_t nb = next_pow2_u32((want_b > (1ULL << 18)) ? (1u << 18) : (uint32_t)want_b);
    idx->hdrs = (kont_smt_trace_hdr_t *)calloc(cap_traces, sizeof(kont_smt_trace_hdr_t));
    idx->tok_pool = (uint32_t *)calloc((size_t)cap_traces * (size_t)max_trace_len, sizeof(uint32_t));
    idx->buckets = (kont_smt_bucket_t *)calloc(nb, sizeof(kont_smt_bucket_t));
    if (!idx->hdrs || !idx->tok_pool || !idx->buckets ||
        pthread_rwlock_init(&idx->rw, NULL) != 0) {
        free(idx->hdrs);
        free(idx->tok_pool);
        free(idx->buckets);
        free(idx);
        return NULL;
    }
    idx->cap_traces = cap_traces;
    idx->max_trace_len = max_trace_len;
    idx->bucket_mask = nb - 1u;
    idx->max_valid_kt = UINT64_MAX;
    return idx;
}

void kont_smt_destroy(kont_smt_index_t *idx) {
    if (!idx) return;
    pthread_rwlock_destroy(&idx->rw);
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
    pthread_rwlock_wrlock(&idx->rw);
    if (!kont_smt_trace_valid(model_digest, quant_mode, zone_mask, fact_kt,
                              model_digest, quant_mode, idx->dirty_mask, idx->max_valid_kt)) {
        pthread_rwlock_unlock(&idx->rw);
        return 0;
    }
    uint32_t sl = idx->write_cursor;
    idx->write_cursor = (sl + 1u) % idx->cap_traces;
    kont_smt_trace_hdr_t *h = &idx->hdrs[sl];
    int32_t was_valid = (int32_t)h->valid;
    uint64_t sg = ++idx->next_seq;
    h->model_digest = model_digest;
    h->quant_mode = quant_mode;
    h->zone_mask = zone_mask;
    h->fact_kt = fact_kt;
    h->seq_gen = sg;
    h->len = copy_len;
    h->valid = 1u;

    uint32_t *dst = idx->tok_pool + (size_t)sl * (size_t)idx->max_trace_len;
    memcpy(dst, toks, (size_t)copy_len * sizeof(uint32_t));

    /* Index every 4-token anchor that has at least 1 continuation token (`i + 4 < copy_len`). */
    uint32_t mask = idx->bucket_mask;
    for (uint32_t i = 0u; i + KONT_SMT_ANCHOR_K < copy_len; ++i) {
        uint64_t ah = kont_smt_anchor_hash(model_digest, quant_mode, dst + i);
        uint32_t bi = (uint32_t)ah & mask;
        /* Direct-mapped 2-way probe preferring fresher entry on collision (zero O(N) probe!). */
        kont_smt_bucket_t *b0 = &idx->buckets[bi];
        kont_smt_bucket_t *b1 = &idx->buckets[(bi + 1u) & mask];
        kont_smt_bucket_t *tgt = (!b0->occupied || b0->hash == ah) ? b0
                               : (!b1->occupied || b1->hash == ah) ? b1
                               : (b0->seq_gen <= b1->seq_gen) ? b0 : b1;
        tgt->hash = ah;
        tgt->seq_gen = sg;
        tgt->trace_slot = sl;
        tgt->offset = i + KONT_SMT_ANCHOR_K;
        tgt->occupied = 1u;
    }
    if (!was_valid) {
        atomic_fetch_add_explicit(&idx->live_traces, 1ULL, memory_order_relaxed);
    }
    atomic_fetch_add_explicit(&idx->recorded_total, 1ULL, memory_order_relaxed);
    pthread_rwlock_unlock(&idx->rw);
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
    atomic_fetch_add_explicit(&idx->lookups, 1ULL, memory_order_relaxed);

    pthread_rwlock_rdlock(&idx->rw);
    uint32_t mask = idx->bucket_mask;
    uint32_t bi = (uint32_t)ah & mask;
    uint32_t best_got = 0u;
    uint64_t best_seq = 0ULL;
    const uint32_t *best_ptr = NULL;

    for (uint32_t probe = 0u; probe < 2u; ++probe) {
        const kont_smt_bucket_t *b = &idx->buckets[(bi + probe) & mask];
        if (!b->occupied || b->hash != ah) {
            continue;
        }
        const kont_smt_trace_hdr_t *h = &idx->hdrs[b->trace_slot];
        if (!h->valid || h->seq_gen != b->seq_gen || b->offset >= h->len) {
            continue;
        }
        if (!kont_smt_trace_valid(h->model_digest, h->quant_mode, h->zone_mask, h->fact_kt,
                                  model_digest, quant_mode, idx->dirty_mask, idx->max_valid_kt)) {
            continue;
        }
        const uint32_t *tp = idx->tok_pool + (size_t)b->trace_slot * (size_t)idx->max_trace_len;
        const uint32_t *anc = tp + (b->offset - KONT_SMT_ANCHOR_K);
        if (anc[0] != tail4[0] || anc[1] != tail4[1] ||
            anc[2] != tail4[2] || anc[3] != tail4[3]) {
            continue; /* exact collision guard */
        }
        uint32_t avail = h->len - b->offset;
        uint32_t take = (avail < cap_w) ? avail : cap_w;
        if (take > best_got || (take == best_got && h->seq_gen > best_seq)) {
            best_got = take;
            best_seq = h->seq_gen;
            best_ptr = tp + b->offset;
        }
    }
    if (best_got > 0u && best_ptr) {
        memcpy(out_toks, best_ptr, (size_t)best_got * sizeof(uint32_t));
        atomic_fetch_add_explicit(&idx->hits, 1ULL, memory_order_relaxed);
        atomic_fetch_add_explicit(&idx->tokens_grafted, (uint64_t)best_got, memory_order_relaxed);
    }
    pthread_rwlock_unlock(&idx->rw);
    return best_got;
}

uint32_t kont_smt_retract_zones(kont_smt_index_t *idx, uint64_t dirty_mask, uint64_t max_valid_kt) {
    if (!idx) return 0u;
    pthread_rwlock_wrlock(&idx->rw);
    idx->dirty_mask |= dirty_mask;
    if (max_valid_kt < idx->max_valid_kt) {
        idx->max_valid_kt = max_valid_kt;
    }
    uint32_t dropped = 0u;
    for (uint32_t i = 0u; i < idx->cap_traces; ++i) {
        kont_smt_trace_hdr_t *h = &idx->hdrs[i];
        if (!h->valid) continue;
        if (!kont_smt_trace_valid(h->model_digest, h->quant_mode, h->zone_mask, h->fact_kt,
                                  h->model_digest, h->quant_mode,
                                  idx->dirty_mask, idx->max_valid_kt)) {
            h->valid = 0u;
            ++dropped;
        }
    }
    if (dropped > 0u) {
        atomic_fetch_sub_explicit(&idx->live_traces, (uint64_t)dropped, memory_order_relaxed);
        atomic_fetch_add_explicit(&idx->retracted_traces, (uint64_t)dropped, memory_order_relaxed);
    }
    pthread_rwlock_unlock(&idx->rw);
    return dropped;
}

int32_t kont_smt_stats(const kont_smt_index_t *idx, uint64_t out6[6]) {
    if (!idx || !out6) return 0;
    out6[0] = atomic_load_explicit(&idx->live_traces, memory_order_relaxed);
    out6[1] = atomic_load_explicit(&idx->recorded_total, memory_order_relaxed);
    out6[2] = atomic_load_explicit(&idx->lookups, memory_order_relaxed);
    out6[3] = atomic_load_explicit(&idx->hits, memory_order_relaxed);
    out6[4] = atomic_load_explicit(&idx->tokens_grafted, memory_order_relaxed);
    out6[5] = atomic_load_explicit(&idx->retracted_traces, memory_order_relaxed);
    return 1;
}
