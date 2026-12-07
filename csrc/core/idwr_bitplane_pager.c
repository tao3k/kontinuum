/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Feature Namespace: 5D Precision Bit-Plane 16 KiB Physical OS Page Split (`.kbp`)
 * & Strict Bilinear Zero-Recompute Residual Upgrade (`csrc/core/idwr_bitplane_pager.c`,
 * `REQ-IDWR-68`).
 *
 * Uses multi-threaded ARM64 NEON (`vfmaq_f32`) with exact IEEE-754 dyadic LUTs:
 *   Plane-0 (`h in 0..3`): {-6.5f, -2.5f, +1.5f, +5.5f}
 *   Plane-1 (`l in 0..3`): {-1.5f, -0.5f, +0.5f, +1.5f}
 *   Exact sum: `P0[h] + P1[l] == (float)(4*h + l - 8)` with ZERO rounding error! */

#include "kont_idwr_bitplane.h"
#include "kont_idwr_scheme_abi.h"

#include <fcntl.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#if defined(__aarch64__) || defined(__ARM_NEON)
#include <arm_neon.h>
#define KBP_HAS_NEON 1
#else
#define KBP_HAS_NEON 0
#endif

#define KBP_MAGIC       0x3150424Bu /* "KBP1" */
#define KBP_VERSION     1u
#define KBP_PAGE_ALIGN  16384ULL
#define KBP_GGML_Q4_0   2u
#define KBP_MAX_THREADS 8u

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
} kbp_header_t;

struct kont_idwr_bitplane_pager {
    int            fd;
    size_t         file_bytes;
    kbp_header_t   hdr;
    const uint8_t *plane0_ptr; /* PROT_READ | MAP_SHARED ONLY */
    size_t         plane0_map_len;
};

static double kbp_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e3 + (double)ts.tv_nsec * 1e-6;
}

static inline float kbp_fp16_to_f32(uint16_t h) {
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
 * Lightweight Zero-Copy GGUF Tensor Locator (finds any Q4_0 tensor offset)
 * ========================================================================= */
typedef struct {
    FILE *fp;
    int   ok;
} kbp_gguf_r_t;

static void kbp_rd(kbp_gguf_r_t *r, void *buf, size_t n) {
    if (!r->ok) return;
    if (fread(buf, 1u, n, r->fp) != n) r->ok = 0;
}
static uint32_t kbp_u32(kbp_gguf_r_t *r) { uint32_t v = 0u; kbp_rd(r, &v, 4u); return v; }
static uint64_t kbp_u64(kbp_gguf_r_t *r) { uint64_t v = 0ULL; kbp_rd(r, &v, 8u); return v; }

static void kbp_skip_str(kbp_gguf_r_t *r) {
    uint64_t n = kbp_u64(r);
    if (r->ok && fseeko(r->fp, (off_t)n, SEEK_CUR) != 0) r->ok = 0;
}

static size_t kbp_scalar_sz(uint32_t t) {
    switch (t) {
        case 0u: case 1u: case 7u: return 1u;
        case 2u: case 3u: return 2u;
        case 4u: case 5u: case 6u: return 4u;
        case 10u: case 11u: case 12u: return 8u;
        default: return 0u;
    }
}

static void kbp_skip_val(kbp_gguf_r_t *r, uint32_t t) {
    size_t s = kbp_scalar_sz(t);
    if (s > 0u) {
        if (r->ok && fseeko(r->fp, (off_t)s, SEEK_CUR) != 0) r->ok = 0;
    } else if (t == 8u) {
        kbp_skip_str(r);
    } else if (t == 9u) {
        uint32_t et = kbp_u32(r);
        uint64_t ln = kbp_u64(r);
        size_t es = kbp_scalar_sz(et);
        if (es > 0u) {
            if (r->ok && fseeko(r->fp, (off_t)(ln * (uint64_t)es), SEEK_CUR) != 0) r->ok = 0;
        } else {
            for (uint64_t i = 0ULL; i < ln && r->ok; ++i) kbp_skip_val(r, et);
        }
    } else {
        r->ok = 0;
    }
}

static int kbp_locate_gguf_q4_0(const char *gguf_path, const char *tensor_name,
                                uint64_t *out_file_off, uint64_t *out_n_rows,
                                uint64_t *out_n_cols, uint64_t *out_bytes) {
    FILE *fp = fopen(gguf_path, "rb");
    if (!fp) return 0;
    kbp_gguf_r_t r = {fp, 1};
    uint32_t magic = kbp_u32(&r);
    uint32_t ver   = kbp_u32(&r);
    if (!r.ok || magic != 0x46554747u || ver < 2u || ver > 3u) { fclose(fp); return 0; }
    uint64_t n_tensors = kbp_u64(&r);
    uint64_t n_kv      = kbp_u64(&r);
    uint64_t align     = 32ULL;

    for (uint64_t i = 0ULL; i < n_kv && r.ok; ++i) {
        uint64_t klen = kbp_u64(&r);
        char kbuf[64];
        int is_align = 0;
        if (klen < sizeof(kbuf)) {
            kbp_rd(&r, kbuf, (size_t)klen);
            kbuf[klen] = '\0';
            if (strcmp(kbuf, "general.alignment") == 0) is_align = 1;
        } else {
            if (fseeko(fp, (off_t)klen, SEEK_CUR) != 0) r.ok = 0;
        }
        uint32_t vt = kbp_u32(&r);
        if (is_align && vt == 4u) {
            uint32_t a = kbp_u32(&r);
            if (a >= 32u) align = (uint64_t)a;
        } else {
            kbp_skip_val(&r, vt);
        }
    }

    int found = 0;
    uint64_t t_rel_off = 0ULL, t_cols = 0ULL, t_rows = 0ULL;
    uint32_t t_type = 0u;
    size_t want_len = strlen(tensor_name);
    for (uint64_t i = 0ULL; i < n_tensors && r.ok; ++i) {
        uint64_t nlen = kbp_u64(&r);
        int match = 0;
        if (nlen == (uint64_t)want_len && nlen < 128ULL) {
            char nbuf[128];
            kbp_rd(&r, nbuf, (size_t)nlen);
            nbuf[nlen] = '\0';
            if (strcmp(nbuf, tensor_name) == 0) match = 1;
        } else {
            if (fseeko(fp, (off_t)nlen, SEEK_CUR) != 0) r.ok = 0;
        }
        uint32_t nd = kbp_u32(&r);
        uint64_t d0 = 1ULL, prod_rest = 1ULL;
        for (uint32_t d = 0u; d < nd && r.ok; ++d) {
            uint64_t dv = kbp_u64(&r);
            if (d == 0u) d0 = dv; else prod_rest *= dv;
        }
        uint32_t tt = kbp_u32(&r);
        uint64_t off = kbp_u64(&r);
        if (match) {
            found = 1; t_cols = d0; t_rows = prod_rest; t_type = tt; t_rel_off = off;
        }
    }
    off_t hdr_end = ftello(fp);
    fclose(fp);
    if (!r.ok || !found || t_type != KBP_GGML_Q4_0 || (t_cols % 32ULL) != 0ULL) return 0;

    uint64_t data_base = (((uint64_t)hdr_end + align - 1ULL) / align) * align;
    *out_file_off = data_base + t_rel_off;
    *out_n_rows   = t_rows;
    *out_n_cols   = t_cols;
    *out_bytes    = t_rows * (t_cols / 32ULL) * 18ULL;
    return 1;
}

/* =========================================================================
 * 1. Lossless 16 KiB OS-Page-Aligned Bit-Plane Splitter (`.gguf` -> `.kbp`)
 * ========================================================================= */
static int kbp_write_all(int fd, const void *buf, size_t n) {
    const uint8_t *p = (const uint8_t *)buf;
    while (n > 0u) {
        ssize_t w = write(fd, p, n);
        if (w <= 0) return 0;
        p += (size_t)w;
        n -= (size_t)w;
    }
    return 1;
}

int32_t kont_idwr_bitplane_split_at_offset(const char *gguf_path,
                                           uint64_t file_off,
                                           uint64_t n_rows,
                                           uint64_t n_cols,
                                           const char *kbp_path,
                                           uint64_t out_u64_8[8]) {
    if (!gguf_path || !kbp_path || !out_u64_8 || n_rows == 0ULL || n_cols == 0ULL || (n_cols % 32ULL) != 0ULL) return 0;
    uint64_t src_bytes = n_rows * (n_cols / 32ULL) * 18ULL;

    int gfd = open(gguf_path, O_RDONLY);
    if (gfd < 0) return 0;
    struct stat st;
    if (fstat(gfd, &st) != 0 || file_off + src_bytes > (uint64_t)st.st_size) {
        close(gfd); return 0;
    }
    uint64_t ps = KBP_PAGE_ALIGN;
    uint64_t map_off = (file_off / ps) * ps;
    uint64_t delta   = file_off - map_off;
    size_t   map_len = (size_t)((((file_off + src_bytes) + ps - 1ULL) / ps) * ps - map_off);
    void *gmap = mmap(NULL, map_len, PROT_READ, MAP_SHARED, gfd, (off_t)map_off);
    if (gmap == MAP_FAILED || !gmap) { close(gfd); return 0; }
    const uint8_t *src = (const uint8_t *)gmap + delta;

    uint64_t nb_row = n_cols / 32ULL;
    uint64_t tot_blks = n_rows * nb_row;
    uint64_t p0_bytes = tot_blks * 10ULL; /* 2B FP16 scale + 8B high 2-bit plane */
    uint64_t p1_bytes = tot_blks * 8ULL;  /* 8B low 2-bit residual plane */
    uint64_t p0_off   = ps;
    uint64_t p1_off   = ((p0_off + p0_bytes + ps - 1ULL) / ps) * ps;
    uint64_t p0_pad   = p1_off - (p0_off + p0_bytes);

    int ofd = open(kbp_path, O_RDWR | O_CREAT | O_TRUNC, 0644);
    if (ofd < 0) { munmap(gmap, map_len); close(gfd); return 0; }

    /* Write 16 KiB page-aligned header */
    uint8_t *hdr_page = (uint8_t *)calloc(1u, (size_t)ps);
    if (!hdr_page) { close(ofd); munmap(gmap, map_len); close(gfd); return 0; }
    kbp_header_t hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.magic            = KBP_MAGIC;
    hdr.version          = KBP_VERSION;
    hdr.n_rows           = n_rows;
    hdr.n_cols           = n_cols;
    hdr.n_blocks_per_row = nb_row;
    hdr.src_q4_0_bytes   = src_bytes;
    hdr.plane0_off       = p0_off;
    hdr.plane0_bytes     = p0_bytes;
    hdr.plane1_off       = p1_off;
    hdr.plane1_bytes     = p1_bytes;
    hdr.os_page_size     = ps;
    memcpy(hdr_page, &hdr, sizeof(hdr));
    int ok = kbp_write_all(ofd, hdr_page, (size_t)ps);
    free(hdr_page);

    /* Stream Plane-0 (`10B/block`) in chunks of 4096 blocks (40 KiB stack/heap chunk) */
    const size_t CHUNK_BLKS = 4096u;
    uint8_t *p0_buf = (uint8_t *)malloc(CHUNK_BLKS * 10u);
    uint8_t *p1_buf = (uint8_t *)malloc(CHUNK_BLKS * 8u);
    if (!ok || !p0_buf || !p1_buf) {
        free(p0_buf); free(p1_buf); close(ofd); munmap(gmap, map_len); close(gfd); return 0;
    }

    /* Pass A: Write Plane-0 (`d` + high 2-bit `h[0..31]`) */
    for (uint64_t b0 = 0ULL; b0 < tot_blks && ok; b0 += CHUNK_BLKS) {
        uint64_t cnt = (tot_blks - b0 < CHUNK_BLKS) ? (tot_blks - b0) : CHUNK_BLKS;
        for (uint64_t i = 0ULL; i < cnt; ++i) {
            const uint8_t *qb = src + (b0 + i) * 18ULL;
            uint8_t *dst0 = p0_buf + i * 10u;
            dst0[0] = qb[0]; dst0[1] = qb[1]; /* exact FP16 scale `d` */
            const uint8_t *qs = qb + 2u;
            uint8_t q32[32];
            for (int j = 0; j < 16; ++j) {
                q32[j]      = (uint8_t)(qs[j] & 0x0Fu);
                q32[j + 16] = (uint8_t)(qs[j] >> 4);
            }
            for (int k = 0; k < 8; ++k) {
                uint8_t h0 = (uint8_t)(q32[4 * k + 0] >> 2);
                uint8_t h1 = (uint8_t)(q32[4 * k + 1] >> 2);
                uint8_t h2 = (uint8_t)(q32[4 * k + 2] >> 2);
                uint8_t h3 = (uint8_t)(q32[4 * k + 3] >> 2);
                dst0[2 + k] = (uint8_t)(h0 | (h1 << 2) | (h2 << 4) | (h3 << 6));
            }
        }
        ok = kbp_write_all(ofd, p0_buf, (size_t)(cnt * 10ULL));
    }

    /* Pad to exact 16 KiB OS page boundary before Plane-1 */
    if (ok && p0_pad > 0ULL) {
        uint8_t *zpad = (uint8_t *)calloc(1u, (size_t)p0_pad);
        if (!zpad || !kbp_write_all(ofd, zpad, (size_t)p0_pad)) ok = 0;
        free(zpad);
    }

    /* Pass B: Write Plane-1 (low 2-bit residual `l[0..31]`) into separate 16 KiB pages! */
    for (uint64_t b0 = 0ULL; b0 < tot_blks && ok; b0 += CHUNK_BLKS) {
        uint64_t cnt = (tot_blks - b0 < CHUNK_BLKS) ? (tot_blks - b0) : CHUNK_BLKS;
        for (uint64_t i = 0ULL; i < cnt; ++i) {
            const uint8_t *qb = src + (b0 + i) * 18ULL;
            const uint8_t *qs = qb + 2u;
            uint8_t q32[32];
            for (int j = 0; j < 16; ++j) {
                q32[j]      = (uint8_t)(qs[j] & 0x0Fu);
                q32[j + 16] = (uint8_t)(qs[j] >> 4);
            }
            uint8_t *dst1 = p1_buf + i * 8u;
            for (int k = 0; k < 8; ++k) {
                uint8_t l0 = (uint8_t)(q32[4 * k + 0] & 0x03u);
                uint8_t l1 = (uint8_t)(q32[4 * k + 1] & 0x03u);
                uint8_t l2 = (uint8_t)(q32[4 * k + 2] & 0x03u);
                uint8_t l3 = (uint8_t)(q32[4 * k + 3] & 0x03u);
                dst1[k] = (uint8_t)(l0 | (l1 << 2) | (l2 << 4) | (l3 << 6));
            }
        }
        ok = kbp_write_all(ofd, p1_buf, (size_t)(cnt * 8ULL));
    }

    free(p0_buf); free(p1_buf);
    (void)madvise(gmap, map_len, MADV_DONTNEED);
    (void)munmap(gmap, map_len);
    close(gfd);
    close(ofd);
    if (!ok) return 0;

    out_u64_8[0] = n_rows;
    out_u64_8[1] = n_cols;
    out_u64_8[2] = src_bytes;
    out_u64_8[3] = p0_off;
    out_u64_8[4] = p0_bytes;
    out_u64_8[5] = p1_off;
    out_u64_8[6] = p1_bytes;
    out_u64_8[7] = ps;
    return 1;
}

int32_t kont_idwr_bitplane_split_gguf_tensor(const char *gguf_path,
                                             const char *tensor_name,
                                             const char *kbp_path,
                                             uint64_t out_u64_8[8]) {
    if (!gguf_path || !tensor_name || !kbp_path || !out_u64_8) return 0;
    uint64_t file_off = 0ULL, n_rows = 0ULL, n_cols = 0ULL, src_bytes = 0ULL;
    if (!kbp_locate_gguf_q4_0(gguf_path, tensor_name, &file_off, &n_rows, &n_cols, &src_bytes)) return 0;
    return kont_idwr_bitplane_split_at_offset(gguf_path, file_off, n_rows, n_cols, kbp_path, out_u64_8);
}

/* =========================================================================
 * 2. Open / Close (Maps ONLY Plane-0 zero-copy; Plane-1 = 0 bytes mapped!)
 * ========================================================================= */
kont_idwr_bitplane_pager_t *kont_idwr_bitplane_open(const char *kbp_path) {
    if (!kbp_path) return NULL;
    int fd = open(kbp_path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < (off_t)KBP_PAGE_ALIGN) { close(fd); return NULL; }
    kbp_header_t hdr;
    if (pread(fd, &hdr, sizeof(hdr), 0) != (ssize_t)sizeof(hdr) ||
        hdr.magic != KBP_MAGIC || hdr.version != KBP_VERSION ||
        (hdr.plane0_off % KBP_PAGE_ALIGN) != 0ULL ||
        (hdr.plane1_off % KBP_PAGE_ALIGN) != 0ULL ||
        hdr.plane1_off + hdr.plane1_bytes > (uint64_t)st.st_size) {
        close(fd); return NULL;
    }

    size_t p0_map_len = (size_t)(((hdr.plane0_bytes + KBP_PAGE_ALIGN - 1ULL) / KBP_PAGE_ALIGN) * KBP_PAGE_ALIGN);
    void *p0 = mmap(NULL, p0_map_len, PROT_READ, MAP_SHARED, fd, (off_t)hdr.plane0_off);
    if (p0 == MAP_FAILED || !p0) { close(fd); return NULL; }

    kont_idwr_bitplane_pager_t *bp = (kont_idwr_bitplane_pager_t *)calloc(1u, sizeof(*bp));
    if (!bp) { munmap(p0, p0_map_len); close(fd); return NULL; }
    bp->fd             = fd;
    bp->file_bytes     = (size_t)st.st_size;
    bp->hdr            = hdr;
    bp->plane0_ptr     = (const uint8_t *)p0;
    bp->plane0_map_len = p0_map_len;
    return bp;
}

void kont_idwr_bitplane_close(kont_idwr_bitplane_pager_t *bp) {
    if (!bp) return;
    if (bp->plane0_ptr) {
        (void)madvise((void *)bp->plane0_ptr, bp->plane0_map_len, MADV_DONTNEED);
        (void)munmap((void *)bp->plane0_ptr, bp->plane0_map_len);
    }
    if (bp->fd >= 0) close(bp->fd);
    free(bp);
}

int32_t kont_idwr_bitplane_raw_info(const kont_idwr_bitplane_pager_t *bp,
                                    int *out_fd,
                                    const uint8_t **out_plane0_ptr,
                                    uint64_t *out_n_rows,
                                    uint64_t *out_n_cols,
                                    uint64_t *out_plane1_off,
                                    uint64_t *out_plane1_bytes) {
    if (!bp || !bp->plane0_ptr) return 0;
    if (out_fd)           *out_fd           = bp->fd;
    if (out_plane0_ptr)   *out_plane0_ptr   = bp->plane0_ptr;
    if (out_n_rows)       *out_n_rows       = bp->hdr.n_rows;
    if (out_n_cols)       *out_n_cols       = bp->hdr.n_cols;
    if (out_plane1_off)   *out_plane1_off   = bp->hdr.plane1_off;
    if (out_plane1_bytes) *out_plane1_bytes = bp->hdr.plane1_bytes;
    return 1;
}

/* =========================================================================
 * 3. ARM64 NEON Multi-Threaded Plane-0 Coarse Matmul & Plane-1 Residual Upgrade
 * ========================================================================= */
static const float KBP_P0_LUT[4] = { -6.5f, -2.5f,  1.5f,  5.5f };
static const float KBP_P1_LUT[4] = { -1.5f, -0.5f,  0.5f,  1.5f };

static inline float kbp_dot_2bit_row(const uint8_t *p0_row, const uint8_t *p1_row_or_null,
                                     const float *x, uint64_t nb_row, const float lut[4]) {
    float sum = 0.0f;
    for (uint64_t blk = 0ULL; blk < nb_row; ++blk) {
        const uint8_t *b0 = p0_row + blk * 10ULL;
        uint16_t hd = (uint16_t)((uint16_t)b0[0] | ((uint16_t)b0[1] << 8));
        float d = kbp_fp16_to_f32(hd);
        const uint8_t *bits = p1_row_or_null ? (p1_row_or_null + blk * 8ULL) : (b0 + 2u);
        const float *xb = x + blk * 32ULL;
#if KBP_HAS_NEON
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
        float bsum = 0.0f;
        for (int k = 0; k < 8; ++k) {
            uint8_t c = bits[k];
            bsum += lut[c & 3u]        * xb[4 * k + 0];
            bsum += lut[(c >> 2) & 3u] * xb[4 * k + 1];
            bsum += lut[(c >> 4) & 3u] * xb[4 * k + 2];
            bsum += lut[(c >> 6) & 3u] * xb[4 * k + 3];
        }
        sum += d * bsum;
#endif
    }
    return sum;
}

typedef struct {
    const uint8_t *plane0_ptr;
    const uint8_t *plane1_ptr; /* NULL for Plane-0 pass; non-NULL for Plane-1 residual */
    const float   *x_f32;
    float         *y_f32;
    uint32_t       n_toks;
    const uint32_t *tok_idx;   /* NULL = 0..n_toks-1; non-NULL = dirty slot indices */
    uint64_t       n_cols;
    uint64_t       nb_row;
    uint32_t       row_start;
    uint32_t       row_count;
    uint32_t       r0;
    uint32_t       r1;
} kbp_job_t;

static void *kbp_worker(void *arg) {
    kbp_job_t *j = (kbp_job_t *)arg;
    const float *lut = j->plane1_ptr ? KBP_P1_LUT : KBP_P0_LUT;
    for (uint32_t r = j->r0; r < j->r1; ++r) {
        uint64_t gr = (uint64_t)j->row_start + (uint64_t)r;
        const uint8_t *p0_row = j->plane0_ptr + gr * j->nb_row * 10ULL;
        const uint8_t *p1_row = j->plane1_ptr ? (j->plane1_ptr + gr * j->nb_row * 8ULL) : NULL;
        for (uint32_t t = 0u; t < j->n_toks; ++t) {
            uint32_t b = j->tok_idx ? j->tok_idx[t] : t;
            const float *xb = j->x_f32 + (size_t)b * (size_t)j->n_cols;
            float val = kbp_dot_2bit_row(p0_row, p1_row, xb, j->nb_row, lut);
            size_t out_i = (size_t)b * (size_t)j->row_count + (size_t)r;
            if (j->plane1_ptr) j->y_f32[out_i] += val;
            else               j->y_f32[out_i]  = val;
        }
    }
    return NULL;
}

static void kbp_run_parallel(const kbp_job_t *proto, uint32_t n_threads) {
    uint32_t nt = (n_threads < 1u) ? 1u : (n_threads > KBP_MAX_THREADS ? KBP_MAX_THREADS : n_threads);
    if (nt > proto->row_count) nt = proto->row_count;
    pthread_t thrs[KBP_MAX_THREADS];
    kbp_job_t jobs[KBP_MAX_THREADS];
    uint32_t per = (proto->row_count + nt - 1u) / nt;
    uint32_t launched = 0u;
    for (uint32_t t = 0u; t < nt; ++t) {
        uint32_t r0 = t * per;
        if (r0 >= proto->row_count) break;
        uint32_t r1 = (r0 + per < proto->row_count) ? (r0 + per) : proto->row_count;
        jobs[t] = *proto;
        jobs[t].r0 = r0;
        jobs[t].r1 = r1;
        if (t + 1u < nt && r1 < proto->row_count) {
            pthread_create(&thrs[t], NULL, kbp_worker, &jobs[t]);
            ++launched;
        } else {
            kbp_worker(&jobs[t]);
        }
    }
    for (uint32_t t = 0u; t < launched; ++t) pthread_join(thrs[t], NULL);
}

int32_t kont_idwr_bitplane_matmul_plane0(kont_idwr_bitplane_pager_t *bp,
                                         const float *x_f32,
                                         uint32_t wave_tokens,
                                         uint32_t row_start,
                                         uint32_t row_count,
                                         uint32_t n_threads,
                                         float *out_y0_f32,
                                         double out_f64_4[4],
                                         uint64_t out_u64_6[6]) {
    if (!bp || !x_f32 || !out_y0_f32 || !out_f64_4 || !out_u64_6 ||
        wave_tokens == 0u || row_count == 0u ||
        (uint64_t)row_start + (uint64_t)row_count > bp->hdr.n_rows) return 0;

    double t0 = kbp_now_ms();
    kbp_job_t proto;
    memset(&proto, 0, sizeof(proto));
    proto.plane0_ptr = bp->plane0_ptr;
    proto.plane1_ptr = NULL; /* Plane-1 strictly UNMAPPED */
    proto.x_f32      = x_f32;
    proto.y_f32      = out_y0_f32;
    proto.n_toks     = wave_tokens;
    proto.n_cols     = bp->hdr.n_cols;
    proto.nb_row     = bp->hdr.n_blocks_per_row;
    proto.row_start  = row_start;
    proto.row_count  = row_count;
    kbp_run_parallel(&proto, n_threads);
    double wall_ms = kbp_now_ms() - t0;

    uint64_t nan_inf = 0ULL;
    double l2sq = 0.0;
    size_t n_out = (size_t)wave_tokens * (size_t)row_count;
    for (size_t i = 0u; i < n_out; ++i) {
        float v = out_y0_f32[i];
        if (!isfinite(v)) ++nan_inf; else l2sq += (double)v * (double)v;
    }
    double flops = 2.0 * (double)wave_tokens * (double)row_count * (double)bp->hdr.n_cols;
    double bytes_rd = (double)row_count * (double)bp->hdr.n_blocks_per_row * 10.0;
    out_f64_4[0] = wall_ms;
    out_f64_4[1] = (wall_ms > 0.0) ? (flops / (wall_ms * 1e6)) : 0.0;
    out_f64_4[2] = (wall_ms > 0.0) ? (bytes_rd / (wall_ms * 1e6)) : 0.0;
    out_f64_4[3] = sqrt(l2sq);

    out_u64_6[0] = (uint64_t)row_count;
    out_u64_6[1] = (uint64_t)wave_tokens;
    out_u64_6[2] = bp->hdr.plane0_bytes;
    out_u64_6[3] = 0ULL; /* Plane-1 strictly unmapped! */
    out_u64_6[4] = 0ULL; /* 0 B MAP_ANON */
    out_u64_6[5] = nan_inf;
    return 1;
}

int32_t kont_idwr_bitplane_upgrade_plane1(kont_idwr_bitplane_pager_t *bp,
                                          const float *x_f32,
                                          uint32_t dirty_mask_u32,
                                          uint32_t wave_tokens,
                                          uint32_t row_start,
                                          uint32_t row_count,
                                          uint32_t n_threads,
                                          float *io_y_f32,
                                          double out_f64_4[4],
                                          uint64_t out_u64_6[6]) {
    if (!bp || !x_f32 || !io_y_f32 || !out_f64_4 || !out_u64_6 ||
        wave_tokens == 0u || wave_tokens > 32u || row_count == 0u ||
        (uint64_t)row_start + (uint64_t)row_count > bp->hdr.n_rows) return 0;

    uint32_t dirty_idx[32], n_dirty = 0u;
    for (uint32_t b = 0u; b < wave_tokens; ++b) {
        if ((dirty_mask_u32 >> b) & 1u) dirty_idx[n_dirty++] = b;
    }
    if (n_dirty == 0u) return 0;

    /* On-demand zero-copy `mmap` of ONLY the required Plane-1 16 KiB window! */
    uint64_t row_bytes_p1 = bp->hdr.n_blocks_per_row * 8ULL;
    uint64_t slice_off    = bp->hdr.plane1_off + (uint64_t)row_start * row_bytes_p1;
    uint64_t slice_len    = (uint64_t)row_count * row_bytes_p1;
    uint64_t map_off      = (slice_off / KBP_PAGE_ALIGN) * KBP_PAGE_ALIGN;
    uint64_t delta        = slice_off - map_off;
    size_t   map_len      = (size_t)(((slice_off + slice_len + KBP_PAGE_ALIGN - 1ULL) / KBP_PAGE_ALIGN) * KBP_PAGE_ALIGN - map_off);

    double t0 = kbp_now_ms();
    void *p1_map = mmap(NULL, map_len, PROT_READ, MAP_SHARED, bp->fd, (off_t)map_off);
    if (p1_map == MAP_FAILED || !p1_map) return 0;
    const uint8_t *p1_slice = (const uint8_t *)p1_map + delta;

    /* Adjust base pointer so `gr * row_bytes_p1` indexes cleanly into `p1_slice` */
    kbp_job_t proto;
    memset(&proto, 0, sizeof(proto));
    proto.plane0_ptr = bp->plane0_ptr;
    proto.plane1_ptr = p1_slice - (size_t)((uint64_t)row_start * row_bytes_p1);
    proto.x_f32      = x_f32;
    proto.y_f32      = io_y_f32;
    proto.n_toks     = n_dirty;
    proto.tok_idx    = dirty_idx;
    proto.n_cols     = bp->hdr.n_cols;
    proto.nb_row     = bp->hdr.n_blocks_per_row;
    proto.row_start  = row_start;
    proto.row_count  = row_count;
    kbp_run_parallel(&proto, n_threads);

    /* Immediately drop cold Plane-1 physical pages after surgical upgrade! */
    (void)madvise(p1_map, map_len, MADV_DONTNEED);
    (void)munmap(p1_map, map_len);
    double wall_ms = kbp_now_ms() - t0;

    uint64_t nan_inf = 0ULL;
    double l2sq = 0.0;
    for (uint32_t t = 0u; t < n_dirty; ++t) {
        const float *yr = io_y_f32 + (size_t)dirty_idx[t] * (size_t)row_count;
        for (uint32_t r = 0u; r < row_count; ++r) {
            float v = yr[r];
            if (!isfinite(v)) ++nan_inf; else l2sq += (double)v * (double)v;
        }
    }
    double flops = 2.0 * (double)n_dirty * (double)row_count * (double)bp->hdr.n_cols;
    out_f64_4[0] = wall_ms;
    out_f64_4[1] = (wall_ms > 0.0) ? (flops / (wall_ms * 1e6)) : 0.0;
    out_f64_4[2] = (wall_ms > 0.0) ? ((double)slice_len / (wall_ms * 1e6)) : 0.0;
    out_f64_4[3] = sqrt(l2sq);

    out_u64_6[0] = (uint64_t)n_dirty;
    out_u64_6[1] = (uint64_t)(wave_tokens - n_dirty);
    out_u64_6[2] = slice_len;
    out_u64_6[3] = 0ULL; /* ZERO Plane-0 recomputation! */
    out_u64_6[4] = 0ULL; /* 0 B MAP_ANON */
    out_u64_6[5] = nan_inf;
    return 1;
}

/* =========================================================================
 * 4. Monolithic Q4_0 Ground-Truth Reference Matmul (Directly on `.gguf`)
 * ========================================================================= */
typedef struct {
    const uint8_t *q4_base;
    const float   *x_f32;
    float         *y_f32;
    uint32_t       wave_tokens;
    uint64_t       n_cols;
    uint64_t       nb_row;
    uint32_t       row_start;
    uint32_t       row_count;
    uint32_t       r0;
    uint32_t       r1;
} kbp_ref_job_t;

static void *kbp_ref_worker(void *arg) {
    kbp_ref_job_t *j = (kbp_ref_job_t *)arg;
    for (uint32_t r = j->r0; r < j->r1; ++r) {
        uint64_t gr = (uint64_t)j->row_start + (uint64_t)r;
        const uint8_t *row_ptr = j->q4_base + gr * j->nb_row * 18ULL;
        for (uint32_t b = 0u; b < j->wave_tokens; ++b) {
            const float *xb = j->x_f32 + (size_t)b * (size_t)j->n_cols;
            float sum = 0.0f;
            for (uint64_t blk = 0ULL; blk < j->nb_row; ++blk) {
                const uint8_t *qb = row_ptr + blk * 18ULL;
                uint16_t hd = (uint16_t)((uint16_t)qb[0] | ((uint16_t)qb[1] << 8));
                float d = kbp_fp16_to_f32(hd);
                const uint8_t *qs = qb + 2u;
                const float *xblk = xb + blk * 32ULL;
                float bsum = 0.0f;
                for (int k = 0; k < 16; ++k) {
                    int q0 = (int)(qs[k] & 0x0Fu) - 8;
                    int q1 = (int)(qs[k] >> 4)    - 8;
                    bsum += (float)q0 * xblk[k] + (float)q1 * xblk[k + 16];
                }
                sum += d * bsum;
            }
            j->y_f32[(size_t)b * (size_t)j->row_count + (size_t)r] = sum;
        }
    }
    return NULL;
}

int32_t kont_idwr_bitplane_ref_q4_0_matmul(const char *gguf_path,
                                           const char *tensor_name,
                                           const float *x_f32,
                                           uint32_t wave_tokens,
                                           uint32_t row_start,
                                           uint32_t row_count,
                                           uint32_t n_threads,
                                           float *out_yref_f32,
                                           double out_f64_2[2]) {
    if (!gguf_path || !tensor_name || !x_f32 || !out_yref_f32 || !out_f64_2 ||
        wave_tokens == 0u || row_count == 0u) return 0;
    uint64_t file_off = 0ULL, n_rows = 0ULL, n_cols = 0ULL, src_bytes = 0ULL;
    if (!kbp_locate_gguf_q4_0(gguf_path, tensor_name, &file_off, &n_rows, &n_cols, &src_bytes)) {
        return 0;
    }
    if ((uint64_t)row_start + (uint64_t)row_count > n_rows) return 0;

    int gfd = open(gguf_path, O_RDONLY);
    if (gfd < 0) return 0;
    uint64_t map_off = (file_off / KBP_PAGE_ALIGN) * KBP_PAGE_ALIGN;
    uint64_t delta   = file_off - map_off;
    size_t   map_len = (size_t)(((file_off + src_bytes + KBP_PAGE_ALIGN - 1ULL) / KBP_PAGE_ALIGN) * KBP_PAGE_ALIGN - map_off);
    void *gmap = mmap(NULL, map_len, PROT_READ, MAP_SHARED, gfd, (off_t)map_off);
    if (gmap == MAP_FAILED || !gmap) { close(gfd); return 0; }

    double t0 = kbp_now_ms();
    uint32_t nt = (n_threads < 1u) ? 1u : (n_threads > KBP_MAX_THREADS ? KBP_MAX_THREADS : n_threads);
    if (nt > row_count) nt = row_count;
    pthread_t thrs[KBP_MAX_THREADS];
    kbp_ref_job_t jobs[KBP_MAX_THREADS];
    uint32_t per = (row_count + nt - 1u) / nt;
    uint32_t launched = 0u;
    for (uint32_t t = 0u; t < nt; ++t) {
        uint32_t r0 = t * per;
        if (r0 >= row_count) break;
        uint32_t r1 = (r0 + per < row_count) ? (r0 + per) : row_count;
        jobs[t].q4_base     = (const uint8_t *)gmap + delta;
        jobs[t].x_f32       = x_f32;
        jobs[t].y_f32       = out_yref_f32;
        jobs[t].wave_tokens = wave_tokens;
        jobs[t].n_cols      = n_cols;
        jobs[t].nb_row      = n_cols / 32ULL;
        jobs[t].row_start   = row_start;
        jobs[t].row_count   = row_count;
        jobs[t].r0          = r0;
        jobs[t].r1          = r1;
        if (t + 1u < nt && r1 < row_count) {
            pthread_create(&thrs[t], NULL, kbp_ref_worker, &jobs[t]);
            ++launched;
        } else {
            kbp_ref_worker(&jobs[t]);
        }
    }
    for (uint32_t t = 0u; t < launched; ++t) pthread_join(thrs[t], NULL);
    double wall_ms = kbp_now_ms() - t0;

    (void)madvise(gmap, map_len, MADV_DONTNEED);
    (void)munmap(gmap, map_len);
    close(gfd);

    double l2sq = 0.0;
    size_t n_out = (size_t)wave_tokens * (size_t)row_count;
    for (size_t i = 0u; i < n_out; ++i) l2sq += (double)out_yref_f32[i] * (double)out_yref_f32[i];
    out_f64_2[0] = wall_ms;
    out_f64_2[1] = sqrt(l2sq);
    return 1;
}
