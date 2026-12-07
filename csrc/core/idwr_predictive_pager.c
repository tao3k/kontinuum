/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 5D Bit-Plane Progressive Top-K Candidate Refinement SIMD Sidecar
 * (`csrc/core/idwr_predictive_pager.c`, `REQ-IDWR-69` -> `REQ-IDWR-107`).
 *   The 7D Epistemic Predictive Lookahead Pager orchestration & pthread worker have been
 *   excised completely (-245L C!) and moved natively onto the Scheme foundation with
 *   Gerbil Actors (`server/idwr-mesh/predictive-pager.ss` + `idwr_os_sidecar.c`).
 *   This file retains ONLY the ARM64 NEON Plane-1 sparse dot-product refinement kernel! */

#include "kont_idwr_predictive_pager.h"
#include "idwr_zc_embd_head_internal.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>

#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#define P7D_HAS_NEON 1
#else
#define P7D_HAS_NEON 0
#endif

#define P7D_PAGE_ALIGN  16384ULL
#define p7d_now_ms      idwr_now_ms
#define p7d_fp16_to_f32 zch_fp16_to_f32_inline

/* =========================================================================
 * 5D Bit-Plane Progressive Top-K Candidate Refinement (`Plane-0` Screen ->
 * Sparse `Plane-1` Zero-Recompute Residual ONLY on Top-K Winning Rows!)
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
