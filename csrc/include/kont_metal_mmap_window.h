/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Single-Source-of-Truth Header for Windowed Multi-Buffer
 * Zero-Copy Metal `mmap` Pool (`REQ-EMMU-21`):
 *   - Dynamically partitions any file-backed `mmap` (even when `mmap_size`
 *     exceeds `[dev maxBufferLength]`, e.g. 19.11 GiB Qwen4 shard 1 / 29.84 GiB
 *     total on Apple M2 Pro `maxBufferLength = 18.72 GiB`) into OS-page-aligned
 *     zero-copy `MTLBuffer` windows strictly `<= maxBufferLength`.
 *   - Resolves straddling or arbitrary unaligned GGUF tensors via downward
 *     OS-page rounding (`page_lo = ptr & ~(page - 1)`) with exact byte offset
 *     `ptr - page_lo`, guaranteeing `0` anonymous GPU copy bytes.
 *   - Directly `#include`d by `csrc/backends/metal/metal_mmap_pool.m` and
 *     CBMC (`dev/proofs/cbmc/epistemic-mmu-metal-window-codec-c11`).
 */

#ifndef KONTINUUM_METAL_MMAP_WINDOW_H
#define KONTINUUM_METAL_MMAP_WINDOW_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KONT_METAL_MMAP_MAX_WINDOWS = 32u,
    KONT_METAL_WIN_MISS         = 0u,
    KONT_METAL_WIN_HIT          = 1u,
    KONT_METAL_WIN_STRADDLE     = 2u
};

/* Compute OS-page-aligned window stride strictly <= max_buf_len / 2 so no
 * single MTLBuffer ever approaches the driver maxBufferLength ceiling. */
static inline uint64_t kont_metal_window_stride(uint64_t max_buf_len,
                                                uint64_t os_page_bytes) {
    if (os_page_bytes == 0u || max_buf_len < os_page_bytes) return 0u;
#ifdef MUTANT_WIN_EXCEED_MAXBUF
    return max_buf_len + os_page_bytes; /* BUG: violates [dev maxBufferLength]! */
#elif defined(MUTANT_WIN_UNALIGNED_STRIDE)
    return (max_buf_len / 2u) | 1u; /* BUG: unaligned window stride! */
#else
    uint64_t half = max_buf_len / 2u;
    uint64_t target = (half >= os_page_bytes) ? half : max_buf_len;
    return (target / os_page_bytes) * os_page_bytes;
#endif
}

/* Compute required window count covering aligned_mmap_len; returns 0 on error/overflow. */
static inline uint32_t kont_metal_window_count(uint64_t aligned_mmap_len,
                                               uint64_t win_stride) {
    if (aligned_mmap_len == 0u || win_stride == 0u) return 0u;
    uint64_t cnt = (aligned_mmap_len + win_stride - 1u) / win_stride;
    if (cnt == 0u || cnt > (uint64_t)KONT_METAL_MMAP_MAX_WINDOWS) return 0u;
    return (uint32_t)cnt;
}

/* Resolve [off, off + nbytes) inside a windowed mmap pool. */
static inline uint32_t kont_metal_window_resolve(uint64_t off,
                                                 uint64_t nbytes,
                                                 uint64_t mmap_size,
                                                 uint64_t win_stride,
                                                 uint32_t n_windows,
                                                 uint32_t *out_win_idx,
                                                 uint64_t *out_rel_off) {
    if (out_win_idx) *out_win_idx = 0u;
    if (out_rel_off) *out_rel_off = 0u;
    if (nbytes == 0u || win_stride == 0u || n_windows == 0u) return KONT_METAL_WIN_MISS;
    if (off > mmap_size || nbytes > mmap_size - off) return KONT_METAL_WIN_MISS;
    if ((off & 3u) != 0u) return KONT_METAL_WIN_MISS;

    uint64_t w = off / win_stride;
    if (w >= (uint64_t)n_windows) return KONT_METAL_WIN_MISS;
    uint64_t win_start = w * win_stride;
    uint64_t win_end = win_start + win_stride;
    if (win_end > mmap_size) win_end = mmap_size;
    uint64_t rel = off - win_start;

#ifdef MUTANT_WIN_ALLOW_STRADDLE_OOB
    /* BUG: ignores window end boundary and returns OOB rel_off + nbytes > win_len! */
    if (out_win_idx) *out_win_idx = (uint32_t)w;
    if (out_rel_off) *out_rel_off = rel;
    return KONT_METAL_WIN_HIT;
#else
    if (nbytes <= (win_end - off)) {
        if (out_win_idx) *out_win_idx = (uint32_t)w;
        if (out_rel_off) *out_rel_off = rel;
        return KONT_METAL_WIN_HIT;
    }
    return KONT_METAL_WIN_STRADDLE;
#endif
}

/* Compute exact downward-page-rounded NoCopy MTLBuffer bounds for an arbitrary
 * unaligned or window-straddling tensor inside an mmap region. */
static inline int kont_metal_subpage_nocopy_bounds(uint64_t ptr_addr,
                                                   uint64_t nbytes,
                                                   uint64_t os_page_bytes,
                                                   uint64_t max_buf_len,
                                                   uint64_t *out_page_lo,
                                                   uint64_t *out_page_len,
                                                   uint64_t *out_sub_off) {
    if (nbytes == 0u || os_page_bytes == 0u || max_buf_len == 0u) return 0;
    if (ptr_addr > UINT64_MAX - nbytes) return 0;

    uint64_t page_lo = (ptr_addr / os_page_bytes) * os_page_bytes;
    uint64_t end_addr = ptr_addr + nbytes;
    if (end_addr > UINT64_MAX - (os_page_bytes - 1u)) return 0;
#ifdef MUTANT_SUBPAGE_TRUNCATE_END
    uint64_t page_hi = (end_addr / os_page_bytes) * os_page_bytes; /* BUG: drops tail bytes! */
#else
    uint64_t page_hi = ((end_addr + os_page_bytes - 1u) / os_page_bytes) * os_page_bytes;
#endif
    if (page_hi <= page_lo) return 0;
    uint64_t plen = page_hi - page_lo;
#ifdef MUTANT_SUBPAGE_SKIP_MAXBUF
    (void)max_buf_len;
#else
    if (plen > max_buf_len) return 0;
#endif
    uint64_t sub_off = ptr_addr - page_lo;
    if ((sub_off & 3u) != 0u) return 0;

    if (out_page_lo)  *out_page_lo  = page_lo;
    if (out_page_len) *out_page_len = plen;
    if (out_sub_off)  *out_sub_off  = sub_off;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONTINUUM_METAL_MMAP_WINDOW_H */
