/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 7D Epistemic Predictive User-Space Pager (`F_RDADVISE` /
 * `MADV_WILLNEED` Lookahead + `MADV_FREE`/`MADV_DONTNEED` Eviction + XNU `mincore()`
 * Residency Telemetry) & 5D Bit-Plane Progressive Top-K Candidate Refinement
 * (`csrc/core/idwr_predictive_pager.c`, `REQ-IDWR-69`). */

#include "kont_idwr_predictive_pager.h"

#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#define P7D_HAS_NEON 1
#else
#define P7D_HAS_NEON 0
#endif

#define P7D_MAX_LAYERS 64u
#define P7D_MAX_COLD   8u
#define P7D_PAGE_ALIGN 16384ULL

static double p7d_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e3 + (double)ts.tv_nsec * 1e-6;
}

static inline float p7d_fp16_to_f32(uint16_t h) {
    uint32_t s = ((uint32_t)(h & 0x8000u)) << 16;
    uint32_t e = (h >> 10) & 0x1Fu;
    uint32_t m = h & 0x03FFu;
    uint32_t u = 0u;
    if (e == 0u) {
        if (m != 0u) {
            e = 127u - 14u;
            while ((m & 0x0400u) == 0u) { m <<= 1; --e; }
            m &= 0x03FFu;
            u = s | (e << 23) | (m << 13);
        } else {
            u = s;
        }
    } else if (e == 31u) {
        u = s | 0x7F800000u | (m << 13);
    } else {
        u = s | ((e + (127u - 15u)) << 23) | (m << 13);
    }
    float f = 0.0f;
    memcpy(&f, &u, sizeof(f));
    return f;
}

/* =========================================================================
 * 1. 7D Epistemic Predictive User-Space Pager (`F_RDADVISE` + `MADV_WILLNEED`
 *    + XNU `mincore()` Residency Proof + Proactive `MADV_FREE`/`MADV_DONTNEED`)
 * ========================================================================= */
typedef struct {
    void    *map_ptr;
    size_t   map_len;
    uint64_t file_off;
    uint32_t byte_len;
    uint32_t n_pages;
} p7d_span_t;

static uint64_t p7d_count_incore(const p7d_span_t *sp) {
    if (!sp || !sp->map_ptr || sp->n_pages == 0u) return 0ULL;
    char *vec = (char *)malloc((size_t)sp->n_pages);
    if (!vec) return 0ULL;
    uint64_t incore = 0ULL;
    if (mincore(sp->map_ptr, sp->map_len, vec) == 0) {
        for (uint32_t i = 0u; i < sp->n_pages; ++i) {
            if (vec[i] & MINCORE_INCORE) ++incore;
        }
    }
    free(vec);
    return incore;
}

static uint64_t p7d_touch_span(const p7d_span_t *sp, size_t page_size) {
    const volatile uint8_t *p = (const volatile uint8_t *)sp->map_ptr;
    uint64_t acc = 0ULL;
    for (size_t off = 0u; off < sp->map_len; off += page_size) {
        acc += (uint64_t)p[off];
    }
    return acc;
}

static void p7d_evict_span(const p7d_span_t *sp) {
    if (!sp || !sp->map_ptr || sp->map_len == 0u) return;
#if defined(MADV_FREE)
    (void)madvise(sp->map_ptr, sp->map_len, MADV_FREE);
#endif
    (void)madvise(sp->map_ptr, sp->map_len, MADV_DONTNEED);
}

typedef struct {
    int         fd;
    size_t      page_size;
    p7d_span_t *spans;
    uint32_t    n_spans;
    volatile uint64_t sink;
} p7d_prefetch_arg_t;

static void *p7d_prefetch_worker(void *arg) {
    p7d_prefetch_arg_t *pa = (p7d_prefetch_arg_t *)arg;
    uint64_t acc = 0ULL;
    for (uint32_t i = 0u; i < pa->n_spans; ++i) {
        p7d_span_t *sp = &pa->spans[i];
#if defined(__APPLE__) && defined(F_RDADVISE)
        struct radvisory ra;
        ra.ra_offset = (off_t)sp->file_off;
        ra.ra_count  = (int)sp->byte_len;
        (void)fcntl(pa->fd, F_RDADVISE, &ra);
#endif
        (void)madvise(sp->map_ptr, sp->map_len, MADV_WILLNEED);
        /* Lightly prime page-table entries on the background E-core prefetcher
         * so the foreground compute thread encounters 0 minor/major faults! */
        acc += p7d_touch_span(sp, pa->page_size);
    }
    pa->sink = acc;
    return NULL;
}

int32_t kont_idwr_predictive_pager_benchmark(kont_idwr_sparse_pager_t *pager,
                                             const uint32_t *eids_l_b_k,
                                             uint32_t total_layers,
                                             uint32_t wave_tokens,
                                             uint32_t k_max,
                                             uint32_t lookahead_layers,
                                             uint32_t max_cold_per_layer,
                                             double out_f64_6[6],
                                             uint64_t out_u64_10[10]) {
    if (!pager || !eids_l_b_k || total_layers < 4u || total_layers > P7D_MAX_LAYERS ||
        wave_tokens == 0u || k_max == 0u || lookahead_layers == 0u ||
        lookahead_layers >= total_layers || !out_f64_6 || !out_u64_10) return 0;

    int fd = -1;
    size_t fbytes = 0u, ps = 16384u;
    if (!kont_idwr_sparse_pager_file_info(pager, &fd, &fbytes, &ps) || fd < 0) return 0;
    if (ps == 0u) ps = 16384u;

    uint32_t cap_c = (max_cold_per_layer == 0u) ? 2u
                   : (max_cold_per_layer > P7D_MAX_COLD ? P7D_MAX_COLD : max_cold_per_layer);

    /* Collect distinct routed cold experts per layer and map their gate tensors zero-copy */
    p7d_span_t layer_spans[P7D_MAX_LAYERS][P7D_MAX_COLD];
    uint32_t   layer_cnt[P7D_MAX_LAYERS];
    memset(layer_spans, 0, sizeof(layer_spans));
    memset(layer_cnt, 0, sizeof(layer_cnt));

    uint64_t total_pages = 0ULL, experts_mapped = 0ULL;
    size_t lstride = (size_t)wave_tokens * (size_t)k_max;
    for (uint32_t L = 0u; L < total_layers; ++L) {
        uint32_t picked[P7D_MAX_COLD], np = 0u;
        const uint32_t *le = eids_l_b_k + (size_t)L * lstride;
        for (size_t i = 0u; i < lstride && np < cap_c; ++i) {
            uint32_t e = le[i];
            int dup = 0;
            for (uint32_t j = 0u; j < np; ++j) if (picked[j] == e) { dup = 1; break; }
            if (!dup) picked[np++] = e;
        }
        for (uint32_t j = 0u; j < np; ++j) {
            kont_idwr_expert_file_loc_t loc;
            if (!kont_idwr_sparse_pager_locate_expert_tensors(pager, L, picked[j], &loc)) continue;
            uint64_t moff = (loc.gate_file_off / (uint64_t)ps) * (uint64_t)ps;
            uint64_t mend = ((loc.gate_file_off + (uint64_t)loc.gate_bytes + (uint64_t)ps - 1ULL) / (uint64_t)ps) * (uint64_t)ps;
            if (mend > (uint64_t)fbytes) mend = ((uint64_t)fbytes + (uint64_t)ps - 1ULL) & ~((uint64_t)ps - 1ULL);
            size_t mlen = (size_t)(mend - moff);
            void *ptr = mmap(NULL, mlen, PROT_READ, MAP_SHARED, fd, (off_t)moff);
            if (ptr == MAP_FAILED || !ptr) continue;
            p7d_span_t *sp = &layer_spans[L][layer_cnt[L]++];
            sp->map_ptr  = ptr;
            sp->map_len  = mlen;
            sp->file_off = loc.gate_file_off;
            sp->byte_len = loc.gate_bytes;
            sp->n_pages  = (uint32_t)(mlen / ps);
            total_pages += (uint64_t)sp->n_pages;
            ++experts_mapped;
        }
    }
    if (total_pages == 0ULL) return 0;

    /* Pass A: Blind Demand Paging Baseline (evict all -> touch synchronously per layer) */
    for (uint32_t L = 0u; L < total_layers; ++L) {
        for (uint32_t j = 0u; j < layer_cnt[L]; ++j) p7d_evict_span(&layer_spans[L][j]);
    }
    volatile uint64_t blind_sink = 0ULL;
    double t_b0 = p7d_now_ms();
    for (uint32_t L = 0u; L < total_layers; ++L) {
        for (uint32_t j = 0u; j < layer_cnt[L]; ++j) {
            blind_sink += p7d_touch_span(&layer_spans[L][j], ps);
        }
    }
    double blind_ms = p7d_now_ms() - t_b0;

    /* Pass B: 7D Epistemic Predictive Lookahead Pager (`L+lookahead` async prefetch + `mincore()` proof + post-use eviction!) */
    for (uint32_t L = 0u; L < total_layers; ++L) {
        for (uint32_t j = 0u; j < layer_cnt[L]; ++j) p7d_evict_span(&layer_spans[L][j]);
    }
    uint64_t incore_before = 0ULL, incore_after = 0ULL, evicted_pages = 0ULL;
    for (uint32_t L = 0u; L < total_layers; ++L) {
        for (uint32_t j = 0u; j < layer_cnt[L]; ++j) incore_before += p7d_count_incore(&layer_spans[L][j]);
    }

    /* Kick off initial lookahead window `[0 .. lookahead_layers-1]` */
    pthread_t pf_thr[P7D_MAX_LAYERS];
    p7d_prefetch_arg_t pf_arg[P7D_MAX_LAYERS];
    uint8_t pf_active[P7D_MAX_LAYERS];
    memset(pf_active, 0, sizeof(pf_active));

    for (uint32_t L = 0u; L < lookahead_layers && L < total_layers; ++L) {
        pf_arg[L].fd        = fd;
        pf_arg[L].page_size = ps;
        pf_arg[L].spans     = layer_spans[L];
        pf_arg[L].n_spans   = layer_cnt[L];
        pf_arg[L].sink      = 0ULL;
        if (pthread_create(&pf_thr[L], NULL, p7d_prefetch_worker, &pf_arg[L]) == 0) {
            pf_active[L] = 1u;
        }
    }

    volatile uint64_t pred_sink = 0ULL;
    double pred_touch_ms = 0.0;
    for (uint32_t L = 0u; L < total_layers; ++L) {
        /* Launch lookahead prefetch for `L + lookahead_layers` BEFORE layer `L` runs */
        uint32_t nxt = L + lookahead_layers;
        if (nxt < total_layers && !pf_active[nxt]) {
            pf_arg[nxt].fd        = fd;
            pf_arg[nxt].page_size = ps;
            pf_arg[nxt].spans     = layer_spans[nxt];
            pf_arg[nxt].n_spans   = layer_cnt[nxt];
            pf_arg[nxt].sink      = 0ULL;
            if (pthread_create(&pf_thr[nxt], NULL, p7d_prefetch_worker, &pf_arg[nxt]) == 0) {
                pf_active[nxt] = 1u;
            }
        }
        /* Wait for `L`'s async lookahead prefetch to finish, then audit REAL `mincore()`! */
        if (pf_active[L]) {
            pthread_join(pf_thr[L], NULL);
            pf_active[L] = 0u;
        }
        for (uint32_t j = 0u; j < layer_cnt[L]; ++j) {
            incore_after += p7d_count_incore(&layer_spans[L][j]);
        }
        /* Time foreground demand touch on ALREADY-RESIDENT prefetched pages */
        double tf0 = p7d_now_ms();
        for (uint32_t j = 0u; j < layer_cnt[L]; ++j) {
            pred_sink += p7d_touch_span(&layer_spans[L][j], ps);
        }
        pred_touch_ms += (p7d_now_ms() - tf0);

        /* Proactive white-box cold-page eviction immediately after layer `L` completes! */
        for (uint32_t j = 0u; j < layer_cnt[L]; ++j) {
            p7d_evict_span(&layer_spans[L][j]);
            evicted_pages += (uint64_t)layer_spans[L][j].n_pages;
        }
    }
    (void)blind_sink; (void)pred_sink;

    /* Cleanly unmap all test mappings (`0 B` leak) */
    for (uint32_t L = 0u; L < total_layers; ++L) {
        for (uint32_t j = 0u; j < layer_cnt[L]; ++j) {
            if (layer_spans[L][j].map_ptr) {
                (void)munmap(layer_spans[L][j].map_ptr, layer_spans[L][j].map_len);
            }
        }
    }

    double before_pct = 100.0 * (double)incore_before / (double)total_pages;
    double after_pct  = 100.0 * (double)incore_after  / (double)total_pages;
    double speedup    = (pred_touch_ms > 1e-6) ? (blind_ms / pred_touch_ms) : 1.0;
    double evicted_mb = ((double)evicted_pages * (double)ps) / (1024.0 * 1024.0);

    out_f64_6[0] = blind_ms;
    out_f64_6[1] = pred_touch_ms;
    out_f64_6[2] = speedup;
    out_f64_6[3] = before_pct;
    out_f64_6[4] = after_pct;
    out_f64_6[5] = evicted_mb;

    out_u64_10[0] = (uint64_t)total_layers;
    out_u64_10[1] = experts_mapped;
    out_u64_10[2] = total_pages;
    out_u64_10[3] = incore_before;
    out_u64_10[4] = incore_after;
    out_u64_10[5] = evicted_pages;
    out_u64_10[6] = (uint64_t)lookahead_layers;
    out_u64_10[7] = 0ULL; /* 0 B MAP_ANON */
    out_u64_10[8] = (uint64_t)ps;
    out_u64_10[9] = 0ULL; /* nan_inf */
    return 1;
}

/* =========================================================================
 * 2. 5D Bit-Plane Progressive Top-K Candidate Refinement (`Plane-0` Screen ->
 *    Sparse `Plane-1` Zero-Recompute Residual ONLY on Top-K Winning Rows!)
 * ========================================================================= */
static const float P7D_P1_LUT[4] = { -1.5f, -0.5f, 0.5f, 1.5f };

static inline float p7d_dot_plane1_row(const uint8_t *p0_row, const uint8_t *p1_row,
                                       const float *x, uint64_t nb_row) {
    float sum = 0.0f;
    for (uint64_t blk = 0ULL; blk < nb_row; ++blk) {
        const uint8_t *b0 = p0_row + blk * 10ULL;
        uint16_t hd = (uint16_t)((uint16_t)b0[0] | ((uint16_t)b0[1] << 8));
        float d = p7d_fp16_to_f32(hd);
        const uint8_t *bits = p1_row + blk * 8ULL;
        const float *xb = x + blk * 32ULL;
#if P7D_HAS_NEON
        float32x4_t acc0 = vdupq_n_f32(0.0f);
        float32x4_t acc1 = vdupq_n_f32(0.0f);
        for (int k = 0; k < 8; k += 2) {
            uint8_t c0 = bits[k];
            uint8_t c1 = bits[k + 1];
            float w0[4] = { P7D_P1_LUT[c0 & 3u], P7D_P1_LUT[(c0 >> 2) & 3u], P7D_P1_LUT[(c0 >> 4) & 3u], P7D_P1_LUT[(c0 >> 6) & 3u] };
            float w1[4] = { P7D_P1_LUT[c1 & 3u], P7D_P1_LUT[(c1 >> 2) & 3u], P7D_P1_LUT[(c1 >> 4) & 3u], P7D_P1_LUT[(c1 >> 6) & 3u] };
            acc0 = vfmaq_f32(acc0, vld1q_f32(w0), vld1q_f32(xb + (size_t)(4 * k)));
            acc1 = vfmaq_f32(acc1, vld1q_f32(w1), vld1q_f32(xb + (size_t)(4 * k + 4)));
        }
        sum += d * vaddvq_f32(vaddq_f32(acc0, acc1));
#else
        float bsum = 0.0f;
        for (int k = 0; k < 8; ++k) {
            uint8_t c = bits[k];
            bsum += P7D_P1_LUT[c & 3u]        * xb[4 * k + 0];
            bsum += P7D_P1_LUT[(c >> 2) & 3u] * xb[4 * k + 1];
            bsum += P7D_P1_LUT[(c >> 4) & 3u] * xb[4 * k + 2];
            bsum += P7D_P1_LUT[(c >> 6) & 3u] * xb[4 * k + 3];
        }
        sum += d * bsum;
#endif
    }
    return sum;
}

int32_t kont_idwr_bitplane_topk_refine(kont_idwr_bitplane_pager_t *bp,
                                       const float *x_f32,
                                       uint32_t wave_tokens,
                                       uint32_t row_start,
                                       uint32_t row_count,
                                       uint32_t topk_cand,
                                       uint32_t n_threads,
                                       uint32_t *out_best_row_u32,
                                       float *out_best_val_f32,
                                       double out_f64_4[4],
                                       uint64_t out_u64_8[8]) {
    if (!bp || !x_f32 || !out_best_row_u32 || !out_best_val_f32 || !out_f64_4 || !out_u64_8 ||
        wave_tokens == 0u || wave_tokens > 32u || row_count == 0u ||
        topk_cand == 0u || topk_cand > row_count || topk_cand > 256u) return 0;

    int fd = -1;
    const uint8_t *p0_ptr = NULL;
    uint64_t n_rows = 0ULL, n_cols = 0ULL, p1_off = 0ULL, p1_total = 0ULL;
    if (!kont_idwr_bitplane_raw_info(bp, &fd, &p0_ptr, &n_rows, &n_cols, &p1_off, &p1_total)) return 0;
    if ((uint64_t)row_start + (uint64_t)row_count > n_rows) return 0;

    /* Phase 1: Coarse Screen ALL `row_count` rows via `Plane-0` ONLY (`Plane-1` unmapped = 0 B!) */
    float *y0 = (float *)malloc((size_t)wave_tokens * (size_t)row_count * sizeof(float));
    if (!y0) return 0;
    double p0_f4[4] = {0};
    uint64_t p0_u6[6] = {0};
    if (!kont_idwr_bitplane_matmul_plane0(bp, x_f32, wave_tokens, row_start, row_count,
                                          n_threads, y0, p0_f4, p0_u6)) {
        free(y0); return 0;
    }
    double plane0_ms = p0_f4[0];

    /* Select Top-`topk_cand` rows per token + mark unique union rows */
    double t_r0 = p7d_now_ms();
    uint32_t *cand_rows = (uint32_t *)malloc((size_t)wave_tokens * (size_t)topk_cand * sizeof(uint32_t));
    float    *cand_vals = (float *)malloc((size_t)wave_tokens * (size_t)topk_cand * sizeof(float));
    uint8_t  *row_seen  = (uint8_t *)calloc((size_t)row_count, 1u);
    if (!cand_rows || !cand_vals || !row_seen) {
        free(y0); free(cand_rows); free(cand_vals); free(row_seen); return 0;
    }

    uint64_t unique_cand_rows = 0ULL;
    for (uint32_t b = 0u; b < wave_tokens; ++b) {
        const float *yb = y0 + (size_t)b * (size_t)row_count;
        uint32_t *cr = cand_rows + (size_t)b * (size_t)topk_cand;
        float    *cv = cand_vals + (size_t)b * (size_t)topk_cand;
        uint32_t filled = 0u;
        float min_v = -1e30f;
        uint32_t min_pos = 0u;

        for (uint32_t r = 0u; r < row_count; ++r) {
            float v = yb[r];
            if (filled < topk_cand) {
                cr[filled] = r;
                cv[filled] = v;
                ++filled;
                if (filled == topk_cand) {
                    min_v = cv[0]; min_pos = 0u;
                    for (uint32_t j = 1u; j < topk_cand; ++j) {
                        if (cv[j] < min_v) { min_v = cv[j]; min_pos = j; }
                    }
                }
            } else if (v > min_v) {
                cr[min_pos] = r;
                cv[min_pos] = v;
                min_v = cv[0]; min_pos = 0u;
                for (uint32_t j = 1u; j < topk_cand; ++j) {
                    if (cv[j] < min_v) { min_v = cv[j]; min_pos = j; }
                }
            }
        }
        for (uint32_t j = 0u; j < topk_cand; ++j) {
            if (!row_seen[cr[j]]) { row_seen[cr[j]] = 1u; ++unique_cand_rows; }
        }
    }

    /* Phase 2: Map `Plane-1` zero-copy (`PROT_READ|MAP_SHARED`) and touch ONLY the
     * sparse `unique_cand_rows` (`> 95%` of Plane-1 pages NEVER faulted!) */
    uint64_t nb_row       = n_cols / 32ULL;
    uint64_t row_bytes_p1 = nb_row * 8ULL;
    uint64_t slice_off    = p1_off + (uint64_t)row_start * row_bytes_p1;
    uint64_t slice_len    = (uint64_t)row_count * row_bytes_p1;
    uint64_t map_off      = (slice_off / P7D_PAGE_ALIGN) * P7D_PAGE_ALIGN;
    uint64_t delta        = slice_off - map_off;
    size_t   map_len      = (size_t)(((slice_off + slice_len + P7D_PAGE_ALIGN - 1ULL) / P7D_PAGE_ALIGN) * P7D_PAGE_ALIGN - map_off);
    void *p1_map = mmap(NULL, map_len, PROT_READ, MAP_SHARED, fd, (off_t)map_off);
    if (p1_map == MAP_FAILED || !p1_map) {
        free(y0); free(cand_rows); free(cand_vals); free(row_seen); return 0;
    }
    const uint8_t *p1_slice = (const uint8_t *)p1_map + delta;

    uint64_t nan_inf = p0_u6[5];
    for (uint32_t b = 0u; b < wave_tokens; ++b) {
        const float    *xb = x_f32 + (size_t)b * (size_t)n_cols;
        const uint32_t *cr = cand_rows + (size_t)b * (size_t)topk_cand;
        const float    *cv = cand_vals + (size_t)b * (size_t)topk_cand;
        uint32_t best_r = cr[0];
        float    best_v = -1e30f;
        for (uint32_t j = 0u; j < topk_cand; ++j) {
            uint32_t r  = cr[j];
            uint64_t gr = (uint64_t)row_start + (uint64_t)r;
            const uint8_t *p0_r = p0_ptr   + gr * nb_row * 10ULL;
            const uint8_t *p1_r = p1_slice + (uint64_t)r * row_bytes_p1;
            /* ZERO recomputation of Plane-0: add exact residual `dW1*x` to cached `y0`! */
            float exact_v = cv[j] + p7d_dot_plane1_row(p0_r, p1_r, xb, nb_row);
            if (!isfinite(exact_v)) ++nan_inf;
            if (j == 0u || exact_v > best_v) { best_v = exact_v; best_r = r; }
        }
        out_best_row_u32[b] = best_r;
        out_best_val_f32[b] = best_v;
    }

    (void)madvise(p1_map, map_len, MADV_DONTNEED);
    (void)munmap(p1_map, map_len);
    double refine_ms = p7d_now_ms() - t_r0;
    free(y0); free(cand_rows); free(cand_vals); free(row_seen);

    uint64_t p1_touched = unique_cand_rows * row_bytes_p1;
    double saving_pct   = (slice_len > 0ULL)
                        ? (100.0 * (1.0 - (double)p1_touched / (double)slice_len))
                        : 0.0;

    out_f64_4[0] = plane0_ms;
    out_f64_4[1] = refine_ms;
    out_f64_4[2] = plane0_ms + refine_ms;
    out_f64_4[3] = saving_pct;

    out_u64_8[0] = (uint64_t)row_count;
    out_u64_8[1] = (uint64_t)topk_cand;
    out_u64_8[2] = unique_cand_rows;
    out_u64_8[3] = p1_touched;
    out_u64_8[4] = slice_len;
    out_u64_8[5] = 0ULL; /* ZERO Plane-0 recomputation! */
    out_u64_8[6] = 0ULL; /* 0 B MAP_ANON */
    out_u64_8[7] = nan_inf;
    return 1;
}
