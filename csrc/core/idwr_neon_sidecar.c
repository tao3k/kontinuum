/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Domain-4 Stateless ARM64 NEON Tensor-Math Sidecar
 * (`csrc/core/idwr_neon_sidecar.c`, `REQ-IDWR-114` Wave-9).
 *
 * Consolidates all pure ARM64 NEON tensor primitives into ONE stateless file
 * (`< 450L`, ZERO opaque component structs, ZERO persistent fds, ZERO heap state)
 * so Tier-0 Gerbil Scheme directly drives Spectral Manifold, Bit-Plane Paging,
 * Predictive Top-K Refinement, and Zero-Copy Dense Routing!
 */

#include "kont_idwr_neon_sidecar.h"
#include "idwr_zc_embd_head_internal.h"

#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#define NS4_HAS_NEON 1
#else
#define NS4_HAS_NEON 0
#endif

#define NS4_PAGE_ALIGN  16384ULL
#define NS4_MAX_THREADS 8u
#define NS4_KBP_MAGIC   0x3150424Bu /* "KBP1" */
#define NS4_KBP_VERSION 1u

static const float NS4_P0_LUT[4] = { -6.5f, -2.5f,  1.5f,  5.5f };
static const float NS4_P1_LUT[4] = { -1.5f, -0.5f,  0.5f,  1.5f };

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint64_t n_rows;
    uint64_t n_cols;
    uint64_t n_blocks_per_row;
    uint64_t src_q4_0_bytes;
    uint64_t plane0_off;
    uint64_t plane0_bytes;
    uint64_t plane1_off;
    uint64_t plane1_bytes;
    uint64_t os_page_size;
} ns4_kbp_header_t;

/* =========================================================================
 * Low-Level ARM64 NEON Dot Kernels (F32, Q4_0, Q8_0, 2-bit Bit-Plane LUT)
 * ========================================================================= */
static inline float ns4_dot_f32(const float *a, const float *b, uint32_t n) {
#if NS4_HAS_NEON
    float32x4_t acc0 = vdupq_n_f32(0.0f);
    float32x4_t acc1 = vdupq_n_f32(0.0f);
    uint32_t i = 0u;
    for (; i + 8u <= n; i += 8u) {
        acc0 = vfmaq_f32(acc0, vld1q_f32(a + i),      vld1q_f32(b + i));
        acc1 = vfmaq_f32(acc1, vld1q_f32(a + i + 4u), vld1q_f32(b + i + 4u));
    }
    float s = vaddvq_f32(vaddq_f32(acc0, acc1));
    for (; i < n; ++i) s += a[i] * b[i];
    return s;
#else
    float s = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) s += a[i] * b[i];
    return s;
#endif
}

static inline float ns4_dot_q4_0_row(const uint8_t *row, const float *x, uint64_t nb) {
    float sum = 0.0f;
    for (uint64_t b = 0ULL; b < nb; ++b) {
        const uint8_t *qb = row + b * 18ULL;
        uint16_t hd = (uint16_t)((uint16_t)qb[0] | ((uint16_t)qb[1] << 8));
        float d = zch_fp16_to_f32_inline(hd);
        const uint8_t *qs = qb + 2u;
        const float *xb = x + b * 32ULL;
        float bs = 0.0f;
        for (int k = 0; k < 16; ++k) {
            int q0 = (int)(qs[k] & 0x0Fu) - 8;
            int q1 = (int)(qs[k] >> 4u)   - 8;
            bs += (float)q0 * xb[k] + (float)q1 * xb[k + 16];
        }
        sum += d * bs;
    }
    return sum;
}

static inline float ns4_dot_q8_0_row(const uint8_t *row, const float *x, uint64_t nb) {
    float sum = 0.0f;
    for (uint64_t b = 0ULL; b < nb; ++b) {
        const uint8_t *qb = row + b * 34ULL;
        uint16_t hd = (uint16_t)((uint16_t)qb[0] | ((uint16_t)qb[1] << 8));
        float d = zch_fp16_to_f32_inline(hd);
        const int8_t *qs = (const int8_t *)(qb + 2u);
        const float *xb = x + b * 32ULL;
        float bs = 0.0f;
        for (uint32_t k = 0u; k < 32u; ++k) bs += (float)qs[k] * xb[k];
        sum += d * bs;
    }
    return sum;
}

static inline float ns4_dot_2bit_row(const uint8_t *p0_row, const uint8_t *p1_row_or_null,
                                     const float *x, uint64_t nb_row, const float lut[4]) {
    float sum = 0.0f;
    for (uint64_t blk = 0ULL; blk < nb_row; ++blk) {
        const uint8_t *b0 = p0_row + blk * 10ULL;
        uint16_t hd = (uint16_t)((uint16_t)b0[0] | ((uint16_t)b0[1] << 8));
        float d = zch_fp16_to_f32_inline(hd);
        const uint8_t *bits = p1_row_or_null ? (p1_row_or_null + blk * 8ULL) : (b0 + 2u);
        const float *xb = x + blk * 32ULL;
#if NS4_HAS_NEON
        float32x4_t acc0 = vdupq_n_f32(0.0f);
        float32x4_t acc1 = vdupq_n_f32(0.0f);
        for (int k = 0; k < 8; k += 2) {
            uint8_t c0 = bits[k];
            uint8_t c1 = bits[k + 1];
            float w0[4] = { lut[c0 & 3u], lut[(c0 >> 2) & 3u], lut[(c0 >> 4) & 3u], lut[(c0 >> 6) & 3u] };
            float w1[4] = { lut[c1 & 3u], lut[(c1 >> 2) & 3u], lut[(c1 >> 4) & 3u], lut[(c1 >> 6) & 3u] };
            acc0 = vfmaq_f32(acc0, vld1q_f32(w0), vld1q_f32(xb + (size_t)(4 * k)));
            acc1 = vfmaq_f32(acc1, vld1q_f32(w1), vld1q_f32(xb + (size_t)(4 * k + 4)));
        }
        sum += d * vaddvq_f32(vaddq_f32(acc0, acc1));
#else
        float bs = 0.0f;
        for (int k = 0; k < 8; ++k) {
            uint8_t c = bits[k];
            bs += lut[c & 3u]        * xb[4 * k + 0];
            bs += lut[(c >> 2) & 3u] * xb[4 * k + 1];
            bs += lut[(c >> 4) & 3u] * xb[4 * k + 2];
            bs += lut[(c >> 6) & 3u] * xb[4 * k + 3];
        }
        sum += d * bs;
#endif
    }
    return sum;
}

static void *ns4_mmap_span(int fd, uint64_t file_size, uint64_t off, uint64_t len,
                           size_t *out_mlen, uint64_t *out_delta) {
    if (len == 0ULL || off + len > file_size) return NULL;
    uint64_t moff  = (off / NS4_PAGE_ALIGN) * NS4_PAGE_ALIGN;
    uint64_t delta = off - moff;
    uint64_t mend  = ((off + len + NS4_PAGE_ALIGN - 1ULL) / NS4_PAGE_ALIGN) * NS4_PAGE_ALIGN;
    size_t   mlen  = (size_t)(mend - moff);
    void *p = mmap(NULL, mlen, PROT_READ, MAP_SHARED, fd, (off_t)moff);
    if (p == MAP_FAILED || !p) return NULL;
    *out_mlen  = mlen;
    *out_delta = delta;
    return p;
}

static void ns4_munmap_drop(void *p, size_t mlen) {
    if (!p || mlen == 0u) return;
    (void)madvise(p, mlen, MADV_DONTNEED);
    (void)munmap(p, mlen);
}

/* =========================================================================
 * 1. Stateless ARM64 NEON F32 GEMM
 * ========================================================================= */
int32_t kont_idwr_neon_f32_gemm(const float *a_f32, uint32_t a_off,
                                const float *b_f32, uint32_t b_off,
                                uint32_t m, uint32_t n, uint32_t k,
                                uint32_t flags,
                                float *c_f32, uint32_t c_off) {
    if (!a_f32 || !b_f32 || !c_f32 || m == 0u || n == 0u || k == 0u) return 0;
    const float *A = a_f32 + a_off;
    const float *B = b_f32 + b_off;
    float       *C = c_f32 + c_off;
    if ((flags & KONT_NEON_GEMM_ROW_NORM2) != 0u) {
        for (uint32_t i = 0u; i < m; ++i) {
            const float *ai = A + (size_t)i * k;
            C[i] = ns4_dot_f32(ai, ai, k);
        }
        return 1;
    }
    int trans_b = (flags & KONT_NEON_GEMM_TRANS_B) != 0u;
    int accum   = (flags & KONT_NEON_GEMM_ACCUM)   != 0u;
    int sub     = (flags & KONT_NEON_GEMM_SUB)     != 0u;

    if (trans_b) {
        for (uint32_t i = 0u; i < m; ++i) {
            const float *ai = A + (size_t)i * k;
            float       *ci = C + (size_t)i * n;
            for (uint32_t j = 0u; j < n; ++j) {
                float v = ns4_dot_f32(ai, B + (size_t)j * k, k);
                if (sub)        ci[j] -= v;
                else if (accum) ci[j] += v;
                else            ci[j]  = v;
            }
        }
    } else {
        for (uint32_t i = 0u; i < m; ++i) {
            const float *ai = A + (size_t)i * k;
            float       *ci = C + (size_t)i * n;
            if (!accum && !sub) memset(ci, 0, (size_t)n * sizeof(float));
            for (uint32_t p = 0u; p < k; ++p) {
                float s = sub ? -ai[p] : ai[p];
                const float *bp = B + (size_t)p * n;
                uint32_t j = 0u;
#if NS4_HAS_NEON
                float32x4_t vs = vdupq_n_f32(s);
                for (; j + 8u <= n; j += 8u) {
                    vst1q_f32(ci + j,      vfmaq_f32(vld1q_f32(ci + j),      vs, vld1q_f32(bp + j)));
                    vst1q_f32(ci + j + 4u, vfmaq_f32(vld1q_f32(ci + j + 4u), vs, vld1q_f32(bp + j + 4u)));
                }
#endif
                for (; j < n; ++j) ci[j] += s * bp[j];
            }
        }
    }
    return 1;
}

/* =========================================================================
 * 2. Stateless Zero-Copy Multi-Threaded File Quant/F32 Matmul
 * ========================================================================= */
typedef struct {
    const uint8_t *w_base;
    const float   *x_f32;
    float         *y_f32;
    uint32_t       dtype;
    uint32_t       n_toks;
    uint64_t       n_cols;
    uint64_t       row_bytes;
    uint32_t       row_count;
    uint32_t       flags;
    uint32_t       r0;
    uint32_t       r1;
} ns4_qm_job_t;

static void *ns4_qm_worker(void *arg) {
    ns4_qm_job_t *j = (ns4_qm_job_t *)arg;
    uint64_t nb     = j->n_cols / 32ULL;
    int accum       = (j->flags & KONT_NEON_QM_ACCUM)     != 0u;
    int trans_out   = (j->flags & KONT_NEON_QM_TRANS_OUT) != 0u;

    for (uint32_t r = j->r0; r < j->r1; ++r) {
        const uint8_t *row_p = j->w_base + (uint64_t)r * j->row_bytes;
        for (uint32_t b = 0u; b < j->n_toks; ++b) {
            const float *xb = j->x_f32 + (size_t)b * (size_t)j->n_cols;
            float v = 0.0f;
            if (j->dtype == KONT_NEON_DTYPE_F32) {
                v = ns4_dot_f32((const float *)row_p, xb, (uint32_t)j->n_cols);
            } else if (j->dtype == KONT_NEON_DTYPE_Q4_0) {
                v = ns4_dot_q4_0_row(row_p, xb, nb);
            } else if (j->dtype == KONT_NEON_DTYPE_Q8_0) {
                v = ns4_dot_q8_0_row(row_p, xb, nb);
            }
            size_t oi = trans_out
                ? ((size_t)r * (size_t)j->n_toks + (size_t)b)
                : ((size_t)b * (size_t)j->row_count + (size_t)r);
            if (accum) j->y_f32[oi] += v;
            else       j->y_f32[oi]  = v;
        }
    }
    return NULL;
}

int32_t kont_idwr_neon_file_quant_matmul(const char *path,
                                         uint64_t file_off,
                                         uint32_t dtype,
                                         uint64_t n_rows,
                                         uint64_t n_cols,
                                         const float *x_f32,
                                         uint32_t n_toks,
                                         uint32_t row_start,
                                         uint32_t row_count,
                                         uint32_t n_threads,
                                         uint32_t flags,
                                         float *y_f32,
                                         uint32_t y_off) {
    if (!path || !x_f32 || !y_f32 || n_rows == 0ULL || n_cols == 0ULL ||
        n_toks == 0u || row_count == 0u ||
        (uint64_t)row_start + (uint64_t)row_count > n_rows) return 0;

    uint64_t row_bytes = 0ULL;
    if (dtype == KONT_NEON_DTYPE_F32) {
        row_bytes = n_cols * 4ULL;
    } else if (dtype == KONT_NEON_DTYPE_Q4_0) {
        if ((n_cols % 32ULL) != 0ULL) return 0;
        row_bytes = (n_cols / 32ULL) * 18ULL;
    } else if (dtype == KONT_NEON_DTYPE_Q8_0) {
        if ((n_cols % 32ULL) != 0ULL) return 0;
        row_bytes = (n_cols / 32ULL) * 34ULL;
    } else {
        return 0;
    }

    int fd = open(path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0) { close(fd); return 0; }

    uint64_t slice_off = file_off + (uint64_t)row_start * row_bytes;
    uint64_t slice_len = (uint64_t)row_count * row_bytes;
    size_t   mlen = 0u;
    uint64_t delta = 0ULL;
    void *mp = ns4_mmap_span(fd, (uint64_t)st.st_size, slice_off, slice_len, &mlen, &delta);
    if (!mp) { close(fd); return 0; }

    uint32_t nt = (n_threads < 1u) ? 1u : (n_threads > NS4_MAX_THREADS ? NS4_MAX_THREADS : n_threads);
    if (nt > row_count) nt = row_count;
    pthread_t thrs[NS4_MAX_THREADS];
    ns4_qm_job_t jobs[NS4_MAX_THREADS];
    uint32_t per = (row_count + nt - 1u) / nt;
    uint32_t launched = 0u;

    for (uint32_t t = 0u; t < nt; ++t) {
        uint32_t r0 = t * per;
        if (r0 >= row_count) break;
        uint32_t r1 = (r0 + per < row_count) ? (r0 + per) : row_count;
        jobs[t].w_base    = (const uint8_t *)mp + delta;
        jobs[t].x_f32     = x_f32;
        jobs[t].y_f32     = y_f32 + y_off;
        jobs[t].dtype     = dtype;
        jobs[t].n_toks    = n_toks;
        jobs[t].n_cols    = n_cols;
        jobs[t].row_bytes = row_bytes;
        jobs[t].row_count = row_count;
        jobs[t].flags     = flags;
        jobs[t].r0        = r0;
        jobs[t].r1        = r1;
        if (t + 1u < nt && r1 < row_count) {
            pthread_create(&thrs[t], NULL, ns4_qm_worker, &jobs[t]);
            ++launched;
        } else {
            ns4_qm_worker(&jobs[t]);
        }
    }
    for (uint32_t t = 0u; t < launched; ++t) pthread_join(thrs[t], NULL);

    ns4_munmap_drop(mp, mlen);
    close(fd);
    return 1;
}

/* =========================================================================
 * 3. Stateless 16 KiB OS-Page-Aligned Bit-Plane Splitter (`.gguf` -> `.kbp`)
 * ========================================================================= */
static int ns4_write_all(int fd, const void *buf, size_t n) {
    const uint8_t *p = (const uint8_t *)buf;
    while (n > 0u) {
        ssize_t w = write(fd, p, n);
        if (w <= 0) return 0;
        p += (size_t)w;
        n -= (size_t)w;
    }
    return 1;
}

static int32_t ns4_bitplane_split(const char *gguf_path,
                                      uint64_t file_off,
                                      uint64_t n_rows,
                                      uint64_t n_cols,
                                      const char *kbp_path,
                                      uint64_t out_u64_8[8]) {
    if (!gguf_path || !kbp_path || !out_u64_8 ||
        n_rows == 0ULL || n_cols == 0ULL || (n_cols % 32ULL) != 0ULL) return 0;

    uint64_t nb_row    = n_cols / 32ULL;
    uint64_t tot_blks  = n_rows * nb_row;
    uint64_t src_bytes = tot_blks * 18ULL;
    int gfd = open(gguf_path, O_RDONLY);
    if (gfd < 0) return 0;
    struct stat st;
    if (fstat(gfd, &st) != 0 || st.st_size <= 0) { close(gfd); return 0; }

    size_t gmlen = 0u; uint64_t gdelta = 0ULL;
    void *gmap = ns4_mmap_span(gfd, (uint64_t)st.st_size, file_off, src_bytes, &gmlen, &gdelta);
    if (!gmap) { close(gfd); return 0; }
    const uint8_t *src = (const uint8_t *)gmap + gdelta;

    uint64_t ps       = NS4_PAGE_ALIGN;
    uint64_t p0_bytes = tot_blks * 10ULL;
    uint64_t p1_bytes = tot_blks * 8ULL;
    uint64_t p0_off   = ps;
    uint64_t p1_off   = ((p0_off + p0_bytes + ps - 1ULL) / ps) * ps;
    uint64_t p0_pad   = p1_off - (p0_off + p0_bytes);

    int ofd = open(kbp_path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (ofd < 0) { ns4_munmap_drop(gmap, gmlen); close(gfd); return 0; }

    uint8_t *hdr_page = (uint8_t *)calloc(1u, (size_t)ps);
    if (!hdr_page) { close(ofd); ns4_munmap_drop(gmap, gmlen); close(gfd); return 0; }
    ns4_kbp_header_t hdr = {
        NS4_KBP_MAGIC, NS4_KBP_VERSION, n_rows, n_cols, nb_row,
        src_bytes, p0_off, p0_bytes, p1_off, p1_bytes, ps
    };
    memcpy(hdr_page, &hdr, sizeof(hdr));
    int ok = ns4_write_all(ofd, hdr_page, (size_t)ps);
    free(hdr_page);

    const size_t CHUNK_BLKS = 4096u;
    uint8_t *p0_buf = (uint8_t *)malloc(CHUNK_BLKS * 10u);
    uint8_t *p1_buf = (uint8_t *)malloc(CHUNK_BLKS * 8u);
    if (!ok || !p0_buf || !p1_buf) {
        free(p0_buf); free(p1_buf); close(ofd);
        ns4_munmap_drop(gmap, gmlen); close(gfd); return 0;
    }

    for (uint64_t b0 = 0ULL; b0 < tot_blks && ok; b0 += CHUNK_BLKS) {
        uint64_t cnt = (tot_blks - b0 < CHUNK_BLKS) ? (tot_blks - b0) : CHUNK_BLKS;
        for (uint64_t i = 0ULL; i < cnt; ++i) {
            const uint8_t *qb = src + (b0 + i) * 18ULL;
            uint8_t *d0 = p0_buf + i * 10u;
            d0[0] = qb[0]; d0[1] = qb[1];
            const uint8_t *qs = qb + 2u;
            uint8_t q32[32];
            for (int j = 0; j < 16; ++j) { q32[j] = (uint8_t)(qs[j] & 0x0Fu); q32[j + 16] = (uint8_t)(qs[j] >> 4u); }
            for (int k = 0; k < 8; ++k) {
                d0[2 + k] = (uint8_t)((q32[4*k] >> 2) | ((q32[4*k+1] >> 2) << 2) |
                                      ((q32[4*k+2] >> 2) << 4) | ((q32[4*k+3] >> 2) << 6));
            }
        }
        ok = ns4_write_all(ofd, p0_buf, (size_t)(cnt * 10ULL));
    }

    if (ok && p0_pad > 0ULL) {
        uint8_t *zp = (uint8_t *)calloc(1u, (size_t)p0_pad);
        if (!zp || !ns4_write_all(ofd, zp, (size_t)p0_pad)) ok = 0;
        free(zp);
    }

    for (uint64_t b0 = 0ULL; b0 < tot_blks && ok; b0 += CHUNK_BLKS) {
        uint64_t cnt = (tot_blks - b0 < CHUNK_BLKS) ? (tot_blks - b0) : CHUNK_BLKS;
        for (uint64_t i = 0ULL; i < cnt; ++i) {
            const uint8_t *qs = src + (b0 + i) * 18ULL + 2u;
            uint8_t q32[32];
            for (int j = 0; j < 16; ++j) { q32[j] = (uint8_t)(qs[j] & 0x0Fu); q32[j + 16] = (uint8_t)(qs[j] >> 4u); }
            uint8_t *d1 = p1_buf + i * 8u;
            for (int k = 0; k < 8; ++k) {
                d1[k] = (uint8_t)((q32[4*k] & 3u) | ((q32[4*k+1] & 3u) << 2) |
                                  ((q32[4*k+2] & 3u) << 4) | ((q32[4*k+3] & 3u) << 6));
            }
        }
        ok = ns4_write_all(ofd, p1_buf, (size_t)(cnt * 8ULL));
    }

    free(p0_buf); free(p1_buf);
    ns4_munmap_drop(gmap, gmlen);
    close(gfd);
    close(ofd);
    if (!ok) return 0;

    out_u64_8[0] = n_rows;    out_u64_8[1] = n_cols;
    out_u64_8[2] = src_bytes; out_u64_8[3] = p0_off;
    out_u64_8[4] = p0_bytes;  out_u64_8[5] = p1_off;
    out_u64_8[6] = p1_bytes;  out_u64_8[7] = ps;
    return 1;
}

/* =========================================================================
 * 4. Stateless Multi-Threaded ARM64 NEON 2-Bit Dyadic Bit-Plane Kernel
 * ========================================================================= */
typedef struct {
    const uint8_t  *p0_slice;
    const uint8_t  *p1_slice; /* NULL in Mode 0 */
    const float    *x_f32;
    float          *y_f32;
    uint32_t        n_toks;
    const uint32_t *tok_idx;
    uint64_t        n_cols;
    uint64_t        nb_row;
    uint32_t        row_count;
    uint32_t        r0;
    uint32_t        r1;
} ns4_bp_job_t;

static void *ns4_bp_worker(void *arg) {
    ns4_bp_job_t *j = (ns4_bp_job_t *)arg;
    const float *lut = j->p1_slice ? NS4_P1_LUT : NS4_P0_LUT;
    for (uint32_t r = j->r0; r < j->r1; ++r) {
        const uint8_t *p0_r = j->p0_slice + (uint64_t)r * j->nb_row * 10ULL;
        const uint8_t *p1_r = j->p1_slice ? (j->p1_slice + (uint64_t)r * j->nb_row * 8ULL) : NULL;
        for (uint32_t t = 0u; t < j->n_toks; ++t) {
            uint32_t b = j->tok_idx ? j->tok_idx[t] : t;
            const float *xb = j->x_f32 + (size_t)b * (size_t)j->n_cols;
            float v = ns4_dot_2bit_row(p0_r, p1_r, xb, j->nb_row, lut);
            size_t oi = (size_t)b * (size_t)j->row_count + (size_t)r;
            if (j->p1_slice) j->y_f32[oi] += v;
            else             j->y_f32[oi]  = v;
        }
    }
    return NULL;
}

static int32_t ns4_bitplane_matmul(const char *kbp_path,
                                       const uint64_t hdr_u64_6[6],
                                       uint32_t mode,
                                       const float *x_f32,
                                       uint32_t wave_tokens,
                                       uint32_t row_start,
                                       uint32_t row_count,
                                       uint32_t mask_or_topk,
                                       const uint32_t *cand_rows_u32,
                                       uint32_t n_threads,
                                       float *io_y_f32) {
    if (!kbp_path || !hdr_u64_6 || !x_f32 || !io_y_f32 ||
        wave_tokens == 0u || wave_tokens > 32u || row_count == 0u) return 0;

    uint64_t n_rows = hdr_u64_6[0], n_cols = hdr_u64_6[1];
    uint64_t p0_off = hdr_u64_6[2], p1_off = hdr_u64_6[4];
    if (n_rows == 0ULL || n_cols == 0ULL || (n_cols % 32ULL) != 0ULL ||
        (uint64_t)row_start + (uint64_t)row_count > n_rows) return 0;

    int fd = open(kbp_path, O_RDONLY);
    if (fd < 0) return 0;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0) { close(fd); return 0; }

    uint64_t nb_row = n_cols / 32ULL;
    uint64_t p0_soff = p0_off + (uint64_t)row_start * nb_row * 10ULL;
    uint64_t p0_slen = (uint64_t)row_count * nb_row * 10ULL;
    size_t p0_mlen = 0u; uint64_t p0_delta = 0ULL;
    void *p0_mp = ns4_mmap_span(fd, (uint64_t)st.st_size, p0_soff, p0_slen, &p0_mlen, &p0_delta);
    if (!p0_mp) { close(fd); return 0; }
    const uint8_t *p0_slice = (const uint8_t *)p0_mp + p0_delta;

    void *p1_mp = NULL; size_t p1_mlen = 0u; uint64_t p1_delta = 0ULL;
    const uint8_t *p1_slice = NULL;
    if (mode != KONT_NEON_BP_MODE_PLANE0) {
        uint64_t p1_soff = p1_off + (uint64_t)row_start * nb_row * 8ULL;
        uint64_t p1_slen = (uint64_t)row_count * nb_row * 8ULL;
        p1_mp = ns4_mmap_span(fd, (uint64_t)st.st_size, p1_soff, p1_slen, &p1_mlen, &p1_delta);
        if (!p1_mp) { ns4_munmap_drop(p0_mp, p0_mlen); close(fd); return 0; }
        p1_slice = (const uint8_t *)p1_mp + p1_delta;
    }

    int ok = 1;
    if (mode == KONT_NEON_BP_MODE_PLANE1_CAND) {
        uint32_t topk = mask_or_topk;
        if (!cand_rows_u32 || topk == 0u || topk > row_count || topk > 256u) {
            ok = 0;
        } else {
            for (uint32_t b = 0u; b < wave_tokens; ++b) {
                const float    *xb = x_f32 + (size_t)b * (size_t)n_cols;
                const uint32_t *cr = cand_rows_u32 + (size_t)b * (size_t)topk;
                float          *yv = io_y_f32 + (size_t)b * (size_t)topk;
                for (uint32_t j = 0u; j < topk; ++j) {
                    uint32_t r = cr[j];
                    if (r >= row_count) { ok = 0; break; }
                    const uint8_t *p0_r = p0_slice + (uint64_t)r * nb_row * 10ULL;
                    const uint8_t *p1_r = p1_slice + (uint64_t)r * nb_row * 8ULL;
                    yv[j] += ns4_dot_2bit_row(p0_r, p1_r, xb, nb_row, NS4_P1_LUT);
                }
                if (!ok) break;
            }
        }
    } else {
        uint32_t dirty_idx[32], n_toks = wave_tokens;
        const uint32_t *tptr = NULL;
        if (mode == KONT_NEON_BP_MODE_PLANE1_MASK) {
            uint32_t nd = 0u;
            for (uint32_t b = 0u; b < wave_tokens; ++b) {
                if ((mask_or_topk >> b) & 1u) dirty_idx[nd++] = b;
            }
            if (nd == 0u) ok = 0;
            n_toks = nd;
            tptr   = dirty_idx;
        }
        if (ok) {
            uint32_t nt = (n_threads < 1u) ? 1u : (n_threads > NS4_MAX_THREADS ? NS4_MAX_THREADS : n_threads);
            if (nt > row_count) nt = row_count;
            pthread_t thrs[NS4_MAX_THREADS];
            ns4_bp_job_t jobs[NS4_MAX_THREADS];
            uint32_t per = (row_count + nt - 1u) / nt;
            uint32_t launched = 0u;
            for (uint32_t t = 0u; t < nt; ++t) {
                uint32_t r0 = t * per;
                if (r0 >= row_count) break;
                uint32_t r1 = (r0 + per < row_count) ? (r0 + per) : row_count;
                jobs[t].p0_slice  = p0_slice;
                jobs[t].p1_slice  = p1_slice;
                jobs[t].x_f32     = x_f32;
                jobs[t].y_f32     = io_y_f32;
                jobs[t].n_toks    = n_toks;
                jobs[t].tok_idx   = tptr;
                jobs[t].n_cols    = n_cols;
                jobs[t].nb_row    = nb_row;
                jobs[t].row_count = row_count;
                jobs[t].r0        = r0;
                jobs[t].r1        = r1;
                if (t + 1u < nt && r1 < row_count) {
                    pthread_create(&thrs[t], NULL, ns4_bp_worker, &jobs[t]);
                    ++launched;
                } else {
                    ns4_bp_worker(&jobs[t]);
                }
            }
            for (uint32_t t = 0u; t < launched; ++t) pthread_join(thrs[t], NULL);
        }
    }

    if (p1_mp) ns4_munmap_drop(p1_mp, p1_mlen);
    ns4_munmap_drop(p0_mp, p0_mlen);
    close(fd);
    return ok;
}

int32_t kont_idwr_neon_bitplane_op(uint32_t mode,
                                   const char *path0,
                                   const char *path1,
                                   const uint64_t *meta_u64,
                                   const float *x_f32,
                                   uint32_t wave_tokens,
                                   uint32_t row_start,
                                   uint32_t row_count,
                                   uint32_t mask_or_topk,
                                   const uint32_t *cand_rows_u32,
                                   uint32_t n_threads,
                                   float *io_y_f32,
                                   uint64_t *out_u64_8) {
    if (!meta_u64) return 0;
    if (mode == KONT_NEON_BP_MODE_SPLIT) {
        return ns4_bitplane_split(path0, meta_u64[0], meta_u64[1], meta_u64[2], path1, out_u64_8);
    }
    return ns4_bitplane_matmul(path1, meta_u64, mode, x_f32, wave_tokens,
                               row_start, row_count, mask_or_topk, cand_rows_u32,
                               n_threads, io_y_f32);
}
