/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Shared internal types and inline open-addressing cache helpers for Apple
 * Silicon Metal Split-SoA Q2T runtime (`metal_q2t_cache.m` and `metal_q2t.m`).
 */
#ifndef KONTINUUM_METAL_Q2T_INTERNAL_H
#define KONTINUUM_METAL_Q2T_INTERNAL_H

#include "metal_internal.h"

typedef struct {
    uint32_t n_blks_total;
    uint32_t blk_offset;
    uint32_t chunk_blks;
} host_q2t_repack_params_t;

#define KONT_Q2T_TABLE_CAP 2048u /* power-of-2 open-addressing table (> 2x 27B's ~770 matrices) */
#define KONT_Q2T_STAGING_MAX_BLKS 1198372u /* ~32.0 MB bounded staging (1198372 * 28 = 33,554,416 B) */

typedef struct {
    const void    *orig_key; /* (__bridge const void *)orig_or_inplace_buf */
    uint64_t       orig_off; /* byte offset inside orig_buf (0 standalone, >0 mmap_weights_buf) */
    id<MTLBuffer>  q2t_buf;
    uint64_t       q2t_off;  /* byte offset inside q2t_buf (0 standalone, 4096B-aligned q2t_mmap_buf) */
    id<MTLBuffer>  raw_ptq1_buf; /* lazy fallback ONLY if KONT_DAG_METAL_PTQ1_Q2T is toggled OFF */
    const void    *host_ptq1_ptr;
    size_t         host_ptq1_bytes;
    uint32_t       N;
    uint32_t       K;
    uint8_t        inplace;
} kont_q2t_entry_t;

typedef struct {
    kont_q2t_entry_t entries[KONT_Q2T_TABLE_CAP];
    id<MTLBuffer>    staging_buf;
    void            *q2t_mmap_base;
    size_t           q2t_mmap_size;
    id<MTLBuffer>    q2t_mmap_buf;
    uint32_t         count;
    int              repacked;
    uint64_t         total_q2t_bytes;
} kont_q2t_cache_t;

static inline uint32_t q2t_key_hash(const void *p, uint64_t off) {
    uint64_t x = (uint64_t)(uintptr_t)p ^ (off * 0x9e3779b97f4a7c15ULL);
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccdULL;
    x ^= x >> 33;
    return (uint32_t)(x & (KONT_Q2T_TABLE_CAP - 1u));
}

static inline id<MTLBuffer> q2t_cache_find_off(const kont_q2t_cache_t *c, id<MTLBuffer> orig,
                                               uint64_t orig_off, uint32_t N, uint32_t K,
                                               uint64_t *q2t_off_out) {
    if (q2t_off_out) *q2t_off_out = 0ULL;
    if (!c || !orig) return nil;
    const void *key = (__bridge const void *)orig;
    uint32_t slot = q2t_key_hash(key, orig_off);
    for (uint32_t probe = 0u; probe < KONT_Q2T_TABLE_CAP; ++probe) {
        const kont_q2t_entry_t *e = &c->entries[(slot + probe) & (KONT_Q2T_TABLE_CAP - 1u)];
        if (!e->orig_key) return nil;
        if (e->orig_key == key && e->orig_off == orig_off) {
            if (e->N == N && e->K == K) {
                if (q2t_off_out) *q2t_off_out = e->q2t_off;
                return e->q2t_buf;
            }
            return nil;
        }
    }
    return nil;
}

static inline id<MTLBuffer> q2t_cache_find(const kont_q2t_cache_t *c, id<MTLBuffer> orig,
                                           uint32_t N, uint32_t K) {
    return q2t_cache_find_off(c, orig, 0ULL, N, K, NULL);
}

static inline id<MTLBuffer> q2t_cache_lookup_off(const kont_q2t_cache_t *c, id<MTLBuffer> orig,
                                                 uint64_t orig_off, uint32_t N, uint32_t K,
                                                 uint64_t *q2t_off_out) {
    if (q2t_off_out) *q2t_off_out = 0ULL;
    if (!c || !c->repacked) return nil;
    return q2t_cache_find_off(c, orig, orig_off, N, K, q2t_off_out);
}

static inline int q2t_cache_insert_ex(kont_q2t_cache_t *c, id<MTLBuffer> orig, uint64_t orig_off,
                                      id<MTLBuffer> q2t_buf, uint64_t q2t_off, uint32_t N, uint32_t K,
                                      uint8_t inplace, const void *host_ptr, size_t host_bytes) {
    if (!c || !orig || !q2t_buf) return 0;
    const void *key = (__bridge const void *)orig;
    uint32_t slot = q2t_key_hash(key, orig_off);
    for (uint32_t probe = 0u; probe < KONT_Q2T_TABLE_CAP; ++probe) {
        kont_q2t_entry_t *e = &c->entries[(slot + probe) & (KONT_Q2T_TABLE_CAP - 1u)];
        if (!e->orig_key) {
            e->orig_key        = key;
            e->orig_off        = orig_off;
            e->q2t_buf         = q2t_buf;
            e->q2t_off         = q2t_off;
            e->raw_ptq1_buf    = nil;
            e->host_ptq1_ptr   = host_ptr;
            e->host_ptq1_bytes = host_bytes;
            e->N               = N;
            e->K               = K;
            e->inplace         = inplace;
            c->count++;
            if (q2t_buf != c->q2t_mmap_buf) c->total_q2t_bytes += (uint64_t)q2t_buf.length;
            return 1;
        }
        if (e->orig_key == key && e->orig_off == orig_off) return 1;
    }
    return 0;
}

static inline int q2t_cache_insert(kont_q2t_cache_t *c, id<MTLBuffer> orig,
                                   id<MTLBuffer> q2t_buf, uint32_t N, uint32_t K) {
    return q2t_cache_insert_ex(c, orig, 0ULL, q2t_buf, 0ULL, N, K, 0u, NULL, 0u);
}

/* Stage XVIII-1 (ADR-0069): Fast B=1 NR=4 half2 Raw PTQ1_0 PSO getters (metal_ptq1_x3_dispatch.m). */
id<MTLComputePipelineState> kont_metal_ptq1_s18_b1_gemv_pso(id<MTLDevice> dev);
id<MTLComputePipelineState> kont_metal_ptq1_s18_b1_swiglu_pso(id<MTLDevice> dev);
id<MTLComputePipelineState> kont_metal_ptq1_s18_b1_multi_pso(id<MTLDevice> dev);

#endif /* KONTINUUM_METAL_Q2T_INTERNAL_H */
