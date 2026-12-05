/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage X-2 (ADR-0059 §6 / ADR-0062): Pure Declarative Layer-Slice Plan,
 * Table-Driven Page-Aligned OS Prefetch (`F_RDADVISE` / `MADV_WILLNEED`) &
 * Eviction (`MADV_DONTNEED`), and Live Metal 0-ULP Slice-Invariance Verifier.
 *
 * Strictly zero business control-flow heuristics or dtype guessing in C11:
 * Scheme SRFI-226 delimited continuations (`server/layer-slice-continuation.ss`
 * + `server/smp-executor.ss` Lanes B/C) own 100% of slice scheduling, GPU
 * yielding, 92% hard-watermark preemption, prefetch overlap, and eviction.
 */

#if defined(__APPLE__) && !defined(_DARWIN_C_SOURCE)
#define _DARWIN_C_SOURCE 1
#endif
#if defined(__linux__) && !defined(_DEFAULT_SOURCE)
#define _DEFAULT_SOURCE 1
#endif

#include "kont_internal.h"

#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

void kont_batch_set_layer_slice_plan(kont_batch_ctx_t *bc, uint32_t layer_start,
                                     uint32_t layer_end, uint32_t slice_flags) {
    if (!bc) return;
    if (layer_end > layer_start) {
        bc->layer_slice_start = layer_start;
        bc->layer_slice_end   = layer_end;
        bc->layer_slice_flags = slice_flags;
    } else {
        bc->layer_slice_start = 0u;
        bc->layer_slice_end   = 0u;
        bc->layer_slice_flags = 0u;
    }
}

void kont_batch_set_layer_slice(kont_batch_ctx_t *bc, uint32_t layer_start, uint32_t layer_end) {
    kont_batch_set_layer_slice_plan(bc, layer_start, layer_end, 0u);
}

static void span_accumulate(const void *ptr, size_t len,
                            uintptr_t mmap_lo, uintptr_t mmap_hi,
                            uintptr_t *lo_io, uintptr_t *hi_io) {
    if (!ptr || len == 0u) return;
    uintptr_t p = (uintptr_t)ptr;
    if (p < mmap_lo || p >= mmap_hi) return;
    uintptr_t e = p + len;
    if (e < p || e > mmap_hi) e = mmap_hi;
    if (p < *lo_io) *lo_io = p;
    if (e > *hi_io) *hi_io = e;
}

/* Pure table-driven layer mmap span: reads declared `wt->byte_len` fields and
 * strictly-typed F32/F16 pointers (zero dtype heuristic guessing). */
static int compute_layer_range_mmap_span(const kont_model_t *m,
                                         uint32_t layer_start,
                                         uint32_t layer_end,
                                         uintptr_t *lo_out,
                                         uintptr_t *hi_out) {
    if (!m || !m->mmap_base || m->mmap_size == 0u || !m->layers ||
        layer_end <= layer_start || layer_start >= m->n_layers) {
        return 0;
    }
    if (layer_end > m->n_layers) layer_end = m->n_layers;
    const uintptr_t mmap_lo = (uintptr_t)m->mmap_base;
    const uintptr_t mmap_hi = mmap_lo + m->mmap_size;
    uintptr_t lo = mmap_hi, hi = mmap_lo;

    const size_t h_f32 = (size_t)m->hidden_dim * sizeof(float);
    const size_t qd    = (m->q_dim > 0u) ? (size_t)m->q_dim : (size_t)m->hidden_dim;
    const size_t kvd   = (size_t)m->kv_dim;
    const size_t fd    = (size_t)m->ffn_dim;
    const size_t h     = (size_t)m->hidden_dim;

    for (uint32_t l = layer_start; l < layer_end; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const kont_weight_tensor_t *wts[23] = {
            &lw->wt_q, &lw->wt_k, &lw->wt_v, &lw->wt_o,
            &lw->wt_gate, &lw->wt_up, &lw->wt_down,
            &lw->wt_ssm_qkv, &lw->wt_ssm_z, &lw->wt_ssm_a, &lw->wt_ssm_b,
            &lw->wt_mla_q, &lw->wt_mla_dkv, &lw->wt_mla_kr, &lw->wt_mla_uk, &lw->wt_mla_uv,
            &lw->wt_moe_router, &lw->wt_moe_gate, &lw->wt_moe_up, &lw->wt_moe_down,
            &lw->wt_moe_sh_gate, &lw->wt_moe_sh_up, &lw->wt_moe_sh_down
        };
        for (size_t i = 0u; i < 23u; ++i) {
            if (wts[i]->data && wts[i]->byte_len > 0u) {
                span_accumulate(wts[i]->data, wts[i]->byte_len, mmap_lo, mmap_hi, &lo, &hi);
            }
        }
        const struct { const void *ptr; size_t bytes; } typed_spans[16] = {
            { lw->rms_att,    h_f32 },
            { lw->rms_ffn,    h_f32 },
            { lw->wq_f16,     qd  * h * sizeof(uint16_t) },
            { lw->wk_f16,     kvd * h * sizeof(uint16_t) },
            { lw->wv_f16,     kvd * h * sizeof(uint16_t) },
            { lw->wo_f16,     h   * qd * sizeof(uint16_t) },
            { lw->w_gate_f16, fd  * h * sizeof(uint16_t) },
            { lw->w_up_f16,   fd  * h * sizeof(uint16_t) },
            { lw->w_down_f16, h   * fd * sizeof(uint16_t) },
            { lw->wq,         qd  * h * sizeof(float) },
            { lw->wk,         kvd * h * sizeof(float) },
            { lw->wv,         kvd * h * sizeof(float) },
            { lw->wo,         h   * qd * sizeof(float) },
            { lw->w_gate,     fd  * h * sizeof(float) },
            { lw->w_up,       fd  * h * sizeof(float) },
            { lw->w_down,     h   * fd * sizeof(float) }
        };
        for (size_t i = 0u; i < 16u; ++i) {
            span_accumulate(typed_spans[i].ptr, typed_spans[i].bytes, mmap_lo, mmap_hi, &lo, &hi);
        }
    }
    if (hi <= lo) return 0;
    *lo_out = lo;
    *hi_out = hi;
    return 1;
}

uint64_t kont_engine_prefetch_layer_range(kont_engine_t *eng, uint32_t layer_start, uint32_t layer_end) {
    const kont_model_t *m = kont_engine_model(eng);
    if (!m) return 0ULL;
    uintptr_t lo = 0u, hi = 0u;
    if (!compute_layer_range_mmap_span(m, layer_start, layer_end, &lo, &hi)) return 0ULL;

    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    const uintptr_t mmap_lo = (uintptr_t)m->mmap_base;
    const uintptr_t mmap_hi = mmap_lo + m->mmap_size;
    uintptr_t p_lo = 0u, p_hi = 0u;
    if (!kont_slice_align_prefetch_span(lo, hi, mmap_lo, mmap_hi, psz, &p_lo, &p_hi)) return 0ULL;
    size_t len = (size_t)(p_hi - p_lo);

#if defined(__APPLE__)
    /* On macOS XNU, calling `madvise(MADV_WILLNEED)` on a Metal `NoCopy` `MAP_PRIVATE`
     * mmap after `MADV_DONTNEED` causes XNU to charge the entire prefetched range into
     * the process's `ri_phys_footprint` ledger (+1.6--2.0 GiB bloat on 27B!). Using
     * `fcntl(fd, F_RDADVISE)` alone warms the clean UBC file cache with 0 MiB
     * `phys_footprint` overhead. */
    if (m->source_path && m->source_path[0] != '\0') {
        int fd = open(m->source_path, O_RDONLY);
        if (fd >= 0) {
            off_t off = (off_t)(p_lo - mmap_lo);
            size_t rem = len;
            while (rem > 0u) {
                size_t chunk = (rem > (size_t)(1u << 30u)) ? (size_t)(1u << 30u) : rem;
                struct radvisory ra;
                ra.ra_offset = off;
                ra.ra_count  = (int)chunk;
                (void)fcntl(fd, F_RDADVISE, &ra);
                off += (off_t)chunk;
                rem -= chunk;
            }
            close(fd);
            return (uint64_t)len;
        }
    }
    return 0ULL;
#else
    if (madvise((void *)p_lo, len, MADV_WILLNEED) == 0) {
        return (uint64_t)len;
    }
    return 0ULL;
#endif
}

uint64_t kont_engine_evict_layer_range(kont_engine_t *eng, uint32_t layer_start, uint32_t layer_end) {
    const kont_model_t *m = kont_engine_model(eng);
    if (!m) return 0ULL;
    uintptr_t lo = 0u, hi = 0u;
    if (!compute_layer_range_mmap_span(m, layer_start, layer_end, &lo, &hi)) return 0ULL;

    /* Guard: never evict pages overlapping global shared tensors (embed, rms_final, lm_head). */
    const uintptr_t globals[4] = {
        (uintptr_t)m->wt_tok_embed.data,
        (uintptr_t)m->wt_lm_head.data,
        (uintptr_t)m->rms_final,
        (uintptr_t)m->lm_head
    };
    const size_t glens[4]  = {
        m->wt_tok_embed.byte_len,
        m->wt_lm_head.byte_len,
        m->rms_final ? ((size_t)m->hidden_dim * sizeof(float)) : 0u,
        m->lm_head   ? ((size_t)m->vocab_size * (size_t)m->hidden_dim * sizeof(float)) : 0u
    };
    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    uintptr_t p_lo[8], p_hi[8];
    size_t n_spans = kont_slice_split_evict_spans(lo, hi, globals, glens, 4u, psz, p_lo, p_hi, 8u);
    uint64_t total_evicted = 0ULL;
    for (size_t s = 0u; s < n_spans; ++s) {
        total_evicted += kont_madvise_dontneed_range((const void *)p_lo[s], (size_t)(p_hi[s] - p_lo[s]));
    }
    return total_evicted;
}

/* Mark all backing pages overlapping `[ptr, ptr + len)` with `max(tag[pg], dist)`
 * (`UINT16_MAX` = global / non-evictable page; `1..n_layers` = max distance from end). */
static void mark_page_dist(const void *ptr, size_t len,
                           uintptr_t mmap_lo, uintptr_t mmap_hi,
                           size_t psz, size_t n_pages,
                           uint16_t *page_max_dist, uint16_t dist) {
    if (!ptr || len == 0u) return;
    uintptr_t p = (uintptr_t)ptr;
    if (p < mmap_lo || p >= mmap_hi) return;
    uintptr_t e = p + len;
    if (e < p || e > mmap_hi) e = mmap_hi;
    size_t pg0 = (size_t)((p - mmap_lo) / psz);
    size_t pg1 = (size_t)((e - mmap_lo + psz - 1u) / psz);
    if (pg1 > n_pages) pg1 = n_pages;
    for (size_t pg = pg0; pg < pg1; ++pg) {
        if (dist > page_max_dist[pg]) page_max_dist[pg] = dist;
    }
}

/* Exact distinct-page tail-depth index (`ActiveWeightProbe.lean::indexed_credit` &
 * `chosen_tail_minimum`): indexes every distinct backing page of `m->mmap_base` by the
 * largest distance `(n_layers - l)` of any of its layer users (`UINT16_MAX` for global
 * tensors), then prefix-sums buckets `1..max_tail` in O(n_pages). */
static int build_cold_tail_buckets(const kont_model_t *m, uint32_t max_tail,
                                   uint64_t *prefix_bytes, size_t *out_psz) {
    if (!m || !m->mmap_base || m->mmap_size == 0u || !m->layers ||
        m->n_layers == 0u || m->n_layers >= 65534u || max_tail == 0u) {
        return 0;
    }
    if (max_tail > m->n_layers) max_tail = m->n_layers;
    long psz_l = sysconf(_SC_PAGESIZE);
    size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    size_t n_pages = (m->mmap_size + psz - 1u) / psz;
    if (n_pages == 0u || n_pages > (size_t)(16u * 1024u * 1024u)) return 0;

    uint16_t *page_dist = (uint16_t *)calloc(n_pages, sizeof(uint16_t));
    if (!page_dist) return 0;

    const uintptr_t mmap_lo = (uintptr_t)m->mmap_base;
    const uintptr_t mmap_hi = mmap_lo + m->mmap_size;
    const size_t h_f32 = (size_t)m->hidden_dim * sizeof(float);
    const size_t qd    = (m->q_dim > 0u) ? (size_t)m->q_dim : (size_t)m->hidden_dim;
    const size_t kvd   = (size_t)m->kv_dim;
    const size_t fd    = (size_t)m->ffn_dim;
    const size_t h     = (size_t)m->hidden_dim;

    /* 1. Mark global tensors as permanently ineligible (`UINT16_MAX`). */
    mark_page_dist(m->wt_tok_embed.data, m->wt_tok_embed.byte_len, mmap_lo, mmap_hi, psz, n_pages, page_dist, UINT16_MAX);
    mark_page_dist(m->wt_lm_head.data,   m->wt_lm_head.byte_len,   mmap_lo, mmap_hi, psz, n_pages, page_dist, UINT16_MAX);
    mark_page_dist(m->rms_final,         h_f32,                    mmap_lo, mmap_hi, psz, n_pages, page_dist, UINT16_MAX);
    mark_page_dist(m->lm_head,           m->lm_head ? ((size_t)m->vocab_size * h_f32) : 0u,
                   mmap_lo, mmap_hi, psz, n_pages, page_dist, UINT16_MAX);

    /* 2. Mark every layer's tensor pages with `dist = n_layers - l` (1 = last layer). */
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        const uint16_t dist = (uint16_t)(m->n_layers - l);
        const kont_layer_weights_t *lw = &m->layers[l];
        const kont_weight_tensor_t *wts[23] = {
            &lw->wt_q, &lw->wt_k, &lw->wt_v, &lw->wt_o,
            &lw->wt_gate, &lw->wt_up, &lw->wt_down,
            &lw->wt_ssm_qkv, &lw->wt_ssm_z, &lw->wt_ssm_a, &lw->wt_ssm_b,
            &lw->wt_mla_q, &lw->wt_mla_dkv, &lw->wt_mla_kr, &lw->wt_mla_uk, &lw->wt_mla_uv,
            &lw->wt_moe_router, &lw->wt_moe_gate, &lw->wt_moe_up, &lw->wt_moe_down,
            &lw->wt_moe_sh_gate, &lw->wt_moe_sh_up, &lw->wt_moe_sh_down
        };
        for (size_t i = 0u; i < 23u; ++i) {
            if (wts[i]->data && wts[i]->byte_len > 0u) {
                mark_page_dist(wts[i]->data, wts[i]->byte_len, mmap_lo, mmap_hi, psz, n_pages, page_dist, dist);
            }
        }
        const struct { const void *ptr; size_t bytes; } typed_spans[16] = {
            { lw->rms_att,    h_f32 }, { lw->rms_ffn,    h_f32 },
            { lw->wq_f16,     qd  * h * sizeof(uint16_t) }, { lw->wk_f16, kvd * h * sizeof(uint16_t) },
            { lw->wv_f16,     kvd * h * sizeof(uint16_t) }, { lw->wo_f16, h   * qd * sizeof(uint16_t) },
            { lw->w_gate_f16, fd  * h * sizeof(uint16_t) }, { lw->w_up_f16, fd * h * sizeof(uint16_t) },
            { lw->w_down_f16, h   * fd * sizeof(uint16_t) },
            { lw->wq, qd * h_f32 }, { lw->wk, kvd * h_f32 }, { lw->wv, kvd * h_f32 }, { lw->wo, h * qd * sizeof(float) },
            { lw->w_gate, fd * h_f32 }, { lw->w_up, fd * h_f32 }, { lw->w_down, h * fd * sizeof(float) }
        };
        for (size_t i = 0u; i < 16u; ++i) {
            mark_page_dist(typed_spans[i].ptr, typed_spans[i].bytes, mmap_lo, mmap_hi, psz, n_pages, page_dist, dist);
        }
    }

    /* 3. Bucket & prefix-sum: page with `page_dist[pg] = d` (1 <= d <= max_tail) becomes
     *    exclusively cold at tail depth `>= d`. */
    memset(prefix_bytes, 0, (size_t)(max_tail + 1u) * sizeof(uint64_t));
    for (size_t pg = 0u; pg < n_pages; ++pg) {
        uint16_t d = page_dist[pg];
        if (d >= 1u && (uint32_t)d <= max_tail) {
            prefix_bytes[d] += (uint64_t)psz;
        }
    }
    for (uint32_t d = 1u; d <= max_tail; ++d) {
        prefix_bytes[d] += prefix_bytes[d - 1u];
    }
    free(page_dist);
    if (out_psz) *out_psz = psz;
    return 1;
}

uint64_t kont_model_cold_tail_bytes(const kont_model_t *m, uint32_t tail_layers) {
    if (!m || tail_layers == 0u || tail_layers > m->n_layers) return 0ULL;
    uint64_t *pref = (uint64_t *)calloc((size_t)tail_layers + 1u, sizeof(uint64_t));
    if (!pref) return 0ULL;
    uint64_t res = build_cold_tail_buckets(m, tail_layers, pref, NULL) ? pref[tail_layers] : 0ULL;
    free(pref);
    return res;
}

uint32_t kont_model_min_cold_tail_layers(const kont_model_t *m, uint64_t deficit_bytes,
                                         uint32_t max_tail_layers) {
    if (!m || deficit_bytes == 0ULL || max_tail_layers == 0u || m->n_layers == 0u) return 0u;
    if (max_tail_layers > m->n_layers) max_tail_layers = m->n_layers;
    uint64_t *pref = (uint64_t *)calloc((size_t)max_tail_layers + 1u, sizeof(uint64_t));
    if (!pref) return 0u;
    uint32_t chosen = 0u;
    if (build_cold_tail_buckets(m, max_tail_layers, pref, NULL)) {
        for (uint32_t d = 1u; d <= max_tail_layers; ++d) {
            if (pref[d] >= deficit_bytes) {
                chosen = d;
                break;
            }
        }
    }
    free(pref);
    return chosen;
}

int32_t kont_verify_layer_slice_backend_0ulp(const char *backend_name, uint32_t n_layers,
                                             uint32_t split_k, uint32_t model_kind) {
    if (!backend_name || n_layers < 2u || split_k == 0u || split_k >= n_layers) return 0;
    kont_backend_info_t binfo;
    if (!kont_backend_probe(backend_name, &binfo) || !binfo.available) return -2;

    const uint32_t H = 128u, V = 256u, tpb = 16u;
    kont_model_t *m = NULL;
    if (model_kind == 1u) {
        char sched[65];
        uint32_t lim = (n_layers <= 64u) ? n_layers : 64u;
        for (uint32_t i = 0u; i < lim; ++i) sched[i] = ((i % 2u) == 0u) ? 'S' : 'A';
        sched[lim] = '\0';
        m = kont_model_create_hybrid_ssm(lim, H, 4u, 2u, 1u, 4u, 32u, 32u, 4u,
                                         sched, 0u, 0u, 0u, H * 2u, V, tpb, 0x51C3ULL);
    } else if (model_kind == 2u) {
        m = kont_model_create_mla_moe(n_layers, H, 4u, 32u, 16u, 16u, 4u, 2u, 128u, 64u, V, tpb, 0x51C3ULL);
    } else {
        m = kont_model_create(n_layers, H, 4u, 2u, H * 2u, V, tpb, 0x51C3ULL);
    }
    if (!m) return 0;

    kont_arena_t *arena = kont_arena_create(64u, kont_model_kv_block_bytes(m));
    kont_engine_t *eng  = arena ? kont_engine_create(backend_name, m, arena, 4u, 64u) : NULL;
    kont_batch_ctx_t *bc_ref = kont_batch_ctx_create(m, 4u, 64u);
    kont_batch_ctx_t *bc_slc = kont_batch_ctx_create(m, 4u, 64u);
    kont_batch_ctx_t *bc_hot = kont_batch_ctx_create(m, 4u, 64u);
    kont_seq_t *seq_ref = arena ? kont_seq_create(arena, 8u) : NULL;
    kont_seq_t *seq_slc = arena ? kont_seq_create(arena, 8u) : NULL;
    kont_seq_t *seq_hot = arena ? kont_seq_create(arena, 8u) : NULL;
    float *logits_ref = (float *)malloc((size_t)V * sizeof(float));
    float *logits_slc = (float *)malloc((size_t)V * sizeof(float));

    int32_t ok = 0;
    if (arena && eng && bc_ref && bc_slc && bc_hot && seq_ref && seq_slc && seq_hot && logits_ref && logits_slc) {
        ok = 1;
        int32_t toks[2] = { 7, 19 };
        for (uint32_t step = 0u; step < 2u && ok; ++step) {
            if (kont_seq_block_count(seq_ref) <= (step / tpb)) kont_seq_append_new_block(seq_ref);
            if (kont_seq_block_count(seq_slc) <= (step / tpb)) kont_seq_append_new_block(seq_slc);
            if (kont_seq_block_count(seq_hot) <= (step / tpb)) kont_seq_append_new_block(seq_hot);

            /* 1. Reference unsliced [0, n_layers). */
            kont_batch_reset(bc_ref);
            kont_batch_push(bc_ref, seq_ref, step, toks[step], NULL);
            if (kont_engine_batch_exec(eng, bc_ref, 1, 1) != 1) { ok = 0; break; }
            int32_t tok_r = kont_batch_result_token(bc_ref, 0u);
            const float *p_ref = kont_engine_batch_logits_ptr(eng, 0u);
            if (!p_ref) { ok = 0; break; }
            memcpy(logits_ref, p_ref, (size_t)V * sizeof(float));

            /* 2. Declarative Slice 1 [0, split_k): EMBED -> layers -> SAVE_X. */
            kont_batch_reset(bc_slc);
            kont_batch_push(bc_slc, seq_slc, step, toks[step], NULL);
            kont_batch_set_layer_slice_plan(bc_slc, 0u, split_k,
                                            KONT_SLICE_ENTRY_EMBED | KONT_SLICE_EXIT_SAVE_X);
            if (kont_engine_batch_exec(eng, bc_slc, 1, 0) != 1) { ok = 0; break; }

            /* Interleaved hot request overwrites GPU mc->buf_X completely! */
            kont_batch_reset(bc_hot);
            kont_batch_push(bc_hot, seq_hot, step, 42 + (int32_t)step, NULL);
            if (kont_engine_batch_exec(eng, bc_hot, 1, 1) != 1) { ok = 0; break; }

            /* 3. Declarative Slice 2 [split_k, n_layers): LOAD_X -> layers -> LOGITS. */
            kont_batch_set_layer_slice_plan(bc_slc, split_k, n_layers,
                                            KONT_SLICE_ENTRY_LOAD_X | KONT_SLICE_EXIT_LOGITS);
            if (kont_engine_batch_exec(eng, bc_slc, 1, 1) != 1) { ok = 0; break; }
            int32_t tok_s = kont_batch_result_token(bc_slc, 0u);
            const float *p_slc = kont_engine_batch_logits_ptr(eng, 0u);
            if (!p_slc) { ok = 0; break; }
            memcpy(logits_slc, p_slc, (size_t)V * sizeof(float));

            if (tok_r != tok_s || memcmp(logits_ref, logits_slc, (size_t)V * sizeof(float)) != 0) {
                ok = 0;
            }
        }
    }

    free(logits_ref);
    free(logits_slc);
    if (seq_ref) kont_seq_release_all(seq_ref);
    if (seq_slc) kont_seq_release_all(seq_slc);
    if (seq_hot) kont_seq_release_all(seq_hot);
    kont_batch_ctx_destroy(bc_ref);
    kont_batch_ctx_destroy(bc_slc);
    kont_batch_ctx_destroy(bc_hot);
    kont_engine_destroy(eng);
    if (arena && kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    return ok;
}

int32_t kont_verify_layer_slice_0ulp(uint32_t n_layers, uint32_t split_k, uint32_t hybrid_ssm) {
    return kont_verify_layer_slice_backend_0ulp("metal", n_layers, split_k, hybrid_ssm ? 1u : 0u);
}
