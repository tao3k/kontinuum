/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Shared zero-copy GGUF v3 header cursor, bounded-chunk Metal buffer mapper,
 * PSO helper, and top-k temperature sampler used by Metal Gemma-4 & Qwen4 runtimes.
 */
#ifndef KONT_METAL_GGUF_ZC_CURSOR_H
#define KONT_METAL_GGUF_ZC_CURSOR_H

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef struct {
    uint32_t chunk;
    uint64_t off;
    uint32_t ggml_type;
    uint64_t n_elems;
} kont_mtl_tref_t;

typedef struct {
    const uint8_t *p;
    size_t         pos;
    size_t         len;
    int            err;
} kont_mtl_cur_t;

static inline double kont_mtl_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec * 1.0e-6;
}

static inline uint64_t kont_mtl_tensor_bytes(uint32_t tt, uint64_t ne) {
    switch (tt) {
        case 0:  return ne * 4ULL;
        case 1:  return ne * 2ULL;
        case 2:  return (ne / 32ULL) * 18ULL;
        case 8:  return (ne / 32ULL) * 34ULL;
        case 12: return (ne / 256ULL) * 144ULL;
        case 13: return (ne / 256ULL) * 176ULL;
        case 14: return (ne / 256ULL) * 210ULL;
        case 20: return (ne / 32ULL) * 18ULL;
        case 23: return (ne / 256ULL) * 136ULL;
        case 30: return ne * 2ULL;
        case 143: return (ne / 128ULL) * 28ULL;
        default: return ne * 2ULL;
    }
}

static inline int kont_cur_rb(kont_mtl_cur_t *c, void *dst, size_t n) {
    if (c->err || c->pos + n > c->len) { c->err = 1; return 0; }
    if (dst) memcpy(dst, c->p + c->pos, n);
    c->pos += n;
    return 1;
}
static inline uint32_t kont_cur_u32(kont_mtl_cur_t *c) { uint32_t v = 0; kont_cur_rb(c, &v, 4); return v; }
static inline uint64_t kont_cur_u64(kont_mtl_cur_t *c) { uint64_t v = 0; kont_cur_rb(c, &v, 8); return v; }
static inline float    kont_cur_f32(kont_mtl_cur_t *c) { float    v = 0; kont_cur_rb(c, &v, 4); return v; }
static inline uint8_t  kont_cur_u8 (kont_mtl_cur_t *c) { uint8_t  v = 0; kont_cur_rb(c, &v, 1); return v; }

static inline int kont_cur_str(kont_mtl_cur_t *c, char *buf, size_t cap) {
    uint64_t n = kont_cur_u64(c);
    if (c->err || c->pos + n > c->len) { c->err = 1; return 0; }
    if (buf && cap > 0) {
        size_t cp = (n < cap - 1) ? (size_t)n : (cap - 1);
        memcpy(buf, c->p + c->pos, cp);
        buf[cp] = '\0';
    }
    c->pos += (size_t)n;
    return 1;
}

static inline size_t kont_cur_scalar_sz(uint32_t vt) {
    switch (vt) {
        case 0: case 1: case 7: return 1;
        case 2: case 3: return 2;
        case 4: case 5: case 6: return 4;
        case 10: case 11: case 12: return 8;
        default: return 0;
    }
}

static inline void kont_cur_skip(kont_mtl_cur_t *c, uint32_t vt) {
    if (vt == 8u) { kont_cur_str(c, NULL, 0); return; }
    if (vt == 9u) {
        uint32_t et = kont_cur_u32(c); uint64_t cnt = kont_cur_u64(c);
        if (et == 8u) { for (uint64_t i = 0; i < cnt && !c->err; ++i) kont_cur_str(c, NULL, 0); }
        else {
            size_t sz = kont_cur_scalar_sz(et);
            if (!sz || cnt > (c->len - c->pos) / sz) { c->err = 1; return; }
            c->pos += (size_t)cnt * sz;
        }
        return;
    }
    size_t sz = kont_cur_scalar_sz(vt);
    if (!sz) { c->err = 1; return; }
    kont_cur_rb(c, NULL, sz);
}

static inline id<MTLComputePipelineState> kont_mtl_make_pso(id<MTLDevice> dev, id<MTLLibrary> lib,
                                                            const char *tag, const char *fn) {
    id<MTLFunction> f = [lib newFunctionWithName:[NSString stringWithUTF8String:fn]];
    if (!f) { fprintf(stderr, "[%s] missing MSL fn %s\n", tag, fn); return nil; }
    NSError *err = nil;
    id<MTLComputePipelineState> pso = [dev newComputePipelineStateWithFunction:f error:&err];
    if (!pso) fprintf(stderr, "[%s] PSO error %s: %s\n", tag, fn, err.localizedDescription.UTF8String);
    return pso;
}

static inline int kont_mtl_map_zc_chunks(id<MTLDevice> dev, void *mmap_base, size_t mlen,
                                         uint64_t pref_cap, uint64_t overlap, uint32_t max_chunks,
                                         uint64_t *chunk_start, uint64_t *chunk_len,
                                         id<MTLBuffer> __strong *chunks, uint32_t *out_n) {
    uint64_t max_buf = (uint64_t)[dev maxBufferLength];
    size_t ps = (size_t)sysconf(_SC_PAGESIZE);
    uint64_t pmask = ~(uint64_t)(ps - 1u);
    uint64_t cap = (pref_cap < max_buf) ? pref_cap : (max_buf & pmask);
    if (overlap >= cap / 2) overlap = (cap / 4) & pmask;
    uint64_t step = (cap - overlap) & pmask;
    uint64_t cur = 0;
    uint32_t nc = 0;
    while (cur < mlen && nc < max_chunks) {
        uint64_t rem = mlen - cur;
        uint64_t clen = (rem <= cap) ? rem : cap;
        clen = (clen + ps - 1u) & pmask;
        if (cur + clen > mlen) clen = mlen - cur;
        chunk_start[nc] = cur;
        chunk_len[nc] = clen;
        chunks[nc] = [dev newBufferWithBytesNoCopy:(uint8_t *)mmap_base + cur
                                            length:clen
                                           options:MTLResourceStorageModeShared
                                       deallocator:nil];
        if (!chunks[nc]) return 0;
        nc++;
        if (cur + clen >= mlen) break;
        cur += step;
    }
    *out_n = nc;
    return nc > 0;
}

static inline int kont_mtl_find_chunk(uint32_t n_chunks, const uint64_t *starts, const uint64_t *lens,
                                      uint64_t abs_off, uint64_t bytes, uint32_t *out_ci, uint64_t *out_rel) {
    for (uint32_t i = 0; i < n_chunks; ++i) {
        if (abs_off >= starts[i] && abs_off + bytes <= starts[i] + lens[i]) {
            *out_ci = i;
            *out_rel = abs_off - starts[i];
            return 1;
        }
    }
    return 0;
}

static inline int32_t kont_mtl_sample_topk_temp(const float *logits, uint32_t V, uint32_t topk,
                                                float temp, uint64_t seed) {
    if (topk > 64u) topk = 64u;
    float mx = logits[0];
    for (uint32_t i = 1; i < V; ++i) if (logits[i] > mx) mx = logits[i];
    uint32_t top_i[64];
    float top_v[64];
    for (uint32_t k = 0; k < topk; ++k) { top_i[k] = 0; top_v[k] = -1.0e30f; }
    for (uint32_t i = 0; i < V; ++i) {
        float v = logits[i];
        if (v > top_v[topk - 1u]) {
            uint32_t p = topk - 1u;
            while (p > 0u && v > top_v[p - 1u]) {
                top_v[p] = top_v[p - 1u]; top_i[p] = top_i[p - 1u]; p--;
            }
            top_v[p] = v; top_i[p] = i;
        }
    }
    float sum = 0.0f, inv_t = 1.0f / (temp > 1e-4f ? temp : 1e-4f);
    for (uint32_t k = 0; k < topk; ++k) { top_v[k] = expf((top_v[k] - mx) * inv_t); sum += top_v[k]; }
    seed ^= seed >> 33; seed *= 0xff51afd7ed558ccdULL;
    seed ^= seed >> 33; seed *= 0xc4ceb9fe1a85ec53ULL;
    seed ^= seed >> 33;
    float u = (float)((seed >> 40) & 0xFFFFFFu) / 16777216.0f * sum, acc = 0.0f;
    for (uint32_t k = 0; k < topk; ++k) { acc += top_v[k]; if (acc >= u) return (int32_t)top_i[k]; }
    return (int32_t)top_i[0];
}

#endif /* KONT_METAL_GGUF_ZC_CURSOR_H */
