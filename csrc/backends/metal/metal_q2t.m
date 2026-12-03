/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Split-SoA 2-Bit Ternary (`Q2T`) Runtime Cache,
 * Zero-Spill GPU Repacker, Dual-Regime Dispatch (`Audit0ULP` FP32-Exact
 * + `FastCommodity` 16 KB Direct-`A_f16` `8x64`/`64x64` HW-Transpose AMX),
 * and Hardware Self-Verifier (`kont_metal_verify_q2t_0ulp`).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_internal.h"
#include "kont_profile_dispatch.h"
#include "shaders_q2t_bm8.h"
#include "kont_dag_desc.h"
#include "shaders_q2t.h"
#include "shaders_ptq1_x3_fast.h"

#include <dispatch/dispatch.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

typedef struct {
    uint32_t B;
    uint32_t N;
    uint32_t K;
    uint32_t nb;
    uint64_t sc_off_h;
} host_q2t_params_t;

typedef struct {
    uint32_t B;
    uint32_t K;
    uint32_t nb;
    uint32_t n_outs;
    uint32_t n0;
    uint32_t n1;
    uint32_t n2;
    uint32_t n3;
    uint64_t sc0_h;
    uint64_t sc1_h;
    uint64_t sc2_h;
    uint64_t sc3_h;
} host_q2t_multi_params_t;

typedef struct {
    uint32_t B;
    uint32_t B_pad;
    uint32_t K;
} host_f32_to_f16_pad_params_t;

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

static id<MTLBuffer> q2t_cache_find_off(const kont_q2t_cache_t *c, id<MTLBuffer> orig,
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

static id<MTLBuffer> q2t_cache_find(const kont_q2t_cache_t *c, id<MTLBuffer> orig,
                                    uint32_t N, uint32_t K) {
    return q2t_cache_find_off(c, orig, 0ULL, N, K, NULL);
}

static id<MTLBuffer> q2t_cache_lookup_off(const kont_q2t_cache_t *c, id<MTLBuffer> orig,
                                          uint64_t orig_off, uint32_t N, uint32_t K,
                                          uint64_t *q2t_off_out) {
    if (q2t_off_out) *q2t_off_out = 0ULL;
    if (!c || !c->repacked) return nil;
    return q2t_cache_find_off(c, orig, orig_off, N, K, q2t_off_out);
}

static int q2t_cache_insert_ex(kont_q2t_cache_t *c, id<MTLBuffer> orig, uint64_t orig_off,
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
        if (e->orig_key == key && e->orig_off == orig_off) return 1; /* already registered */
    }
    return 0;
}

static int q2t_cache_insert(kont_q2t_cache_t *c, id<MTLBuffer> orig,
                            id<MTLBuffer> q2t_buf, uint32_t N, uint32_t K) {
    return q2t_cache_insert_ex(c, orig, 0ULL, q2t_buf, 0ULL, N, K, 0u, NULL, 0u);
}

void kont_metal_q2t_destroy(void *ext_ptr) {
    kont_q2t_cache_t *c = (kont_q2t_cache_t *)ext_ptr;
    if (!c) return;
    for (uint32_t i = 0u; i < KONT_Q2T_TABLE_CAP; ++i) {
        c->entries[i].q2t_buf      = nil;
        c->entries[i].raw_ptq1_buf = nil;
        c->entries[i].orig_key     = NULL;
    }
    c->staging_buf  = nil;
    c->q2t_mmap_buf = nil;
    if (c->q2t_mmap_base && c->q2t_mmap_size > 0u) {
        munmap(c->q2t_mmap_base, c->q2t_mmap_size);
        c->q2t_mmap_base = NULL;
        c->q2t_mmap_size = 0u;
    }
    free(c);
}

int kont_metal_q2t_register_mmap_backing(kont_metal_ctx_t *mc, void *mmap_base,
                                         size_t mmap_size, id<MTLBuffer> mmap_buf) {
    if (!mc || !mmap_base || mmap_size == 0u || !mmap_buf) return 0;
    kont_q2t_cache_t *c = (kont_q2t_cache_t *)mc->q2t_ext;
    if (!c) {
        c = (kont_q2t_cache_t *)calloc(1u, sizeof(kont_q2t_cache_t));
        if (!c) return 0;
        mc->q2t_ext = c;
    }
    c->q2t_mmap_base = mmap_base;
    c->q2t_mmap_size = mmap_size;
    c->q2t_mmap_buf  = mmap_buf;
    return 1;
}

int kont_metal_q2t_register_mmap_entry(kont_metal_ctx_t *mc, id<MTLBuffer> orig_buf, uint64_t orig_off,
                                       id<MTLBuffer> q2t_buf, uint64_t q2t_off, uint32_t N, uint32_t K) {
    if (!mc) return 0;
    if (!mc->q2t_ext) {
        mc->q2t_ext = calloc(1u, sizeof(kont_q2t_cache_t));
        if (!mc->q2t_ext) return 0;
    }
    return q2t_cache_insert_ex((kont_q2t_cache_t *)mc->q2t_ext, orig_buf, orig_off,
                               q2t_buf, q2t_off, N, K, 0u, NULL, 0u);
}

void kont_metal_q2t_mark_repacked(kont_metal_ctx_t *mc) {
    if (!mc || !mc->q2t_ext) return;
    kont_q2t_cache_t *c = (kont_q2t_cache_t *)mc->q2t_ext;
    if (c->count > 0u) c->repacked = 1;
}

uint64_t kont_metal_q2t_mmap_bytes(const void *bctx) {
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)bctx;
    if (!mc || !mc->q2t_ext) return 0ULL;
    const kont_q2t_cache_t *c = (const kont_q2t_cache_t *)mc->q2t_ext;
    return (c->q2t_mmap_buf != nil) ? (uint64_t)c->q2t_mmap_size : 0ULL;
}

int kont_metal_q2t_mmap_range(const void *bctx, void **base_out, size_t *size_out) {
    if (base_out) *base_out = NULL;
    if (size_out) *size_out = 0u;
    const kont_metal_ctx_t *mc = (const kont_metal_ctx_t *)bctx;
    if (!mc || !mc->q2t_ext) return 0;
    const kont_q2t_cache_t *c = (const kont_q2t_cache_t *)mc->q2t_ext;
    if (!c->q2t_mmap_buf || !c->q2t_mmap_base || c->q2t_mmap_size == 0u) return 0;
    if (base_out) *base_out = c->q2t_mmap_base;
    if (size_out) *size_out = c->q2t_mmap_size;
    return 1;
}

static void q2t_madvise_drop_mmap(const kont_model_t *m, const void *ptr, size_t len) {
    if (!m || !m->mmap_base || m->mmap_size == 0u || !ptr || len == 0u) return;
    const uintptr_t base = (uintptr_t)m->mmap_base;
    const uintptr_t end  = base + (uintptr_t)m->mmap_size;
    const uintptr_t p    = (uintptr_t)ptr;
    const size_t    psz  = (size_t)sysconf(_SC_PAGESIZE);
    if (p >= base && p + len <= end && psz >= 4096u) {
        uintptr_t a = (p + psz - 1u) & ~(psz - 1u);
        uintptr_t e = (p + len) & ~(psz - 1u);
        if (e > a) (void)madvise((void *)a, (size_t)(e - a), MADV_DONTNEED);
    }
}

id<MTLBuffer> kont_metal_q2t_upload_direct(id<MTLDevice> dev, kont_metal_ctx_t *mc,
                                           const kont_weight_tensor_t *wt,
                                           uint32_t rows, uint32_t cols) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!dev || !mc || !rt || !rt->ready || !rt->pso_ptq1_to_q2t_repack ||
        !wt || !wt->data || wt->dtype != KONT_DTYPE_PTQ1_0 ||
        rows == 0u || cols == 0u || (cols & 127u) != 0u) return nil;

    const uint32_t nb = cols >> 7u;
    const uint64_t n_blks64 = (uint64_t)rows * (uint64_t)nb;
    if (n_blks64 == 0ULL || n_blks64 > 0x1FFFFFFFULL) return nil;
    const size_t need_in = (size_t)n_blks64 * 28u;
    if (wt->byte_len < need_in) return nil;

    kont_q2t_cache_t *c = (kont_q2t_cache_t *)mc->q2t_ext;
    if (!c) {
        c = (kont_q2t_cache_t *)calloc(1u, sizeof(kont_q2t_cache_t));
        if (!c) return nil;
        mc->q2t_ext = c;
    }

    const uint32_t n_blks = (uint32_t)n_blks64;
    const size_t q2t_bytes = (size_t)n_blks64 * 34u;
    id<MTLBuffer> q2t_buf = [dev newBufferWithLength:q2t_bytes options:MTLResourceStorageModeShared];
    if (!q2t_buf) return nil;

    const uint32_t first_chunk = (n_blks < KONT_Q2T_STAGING_MAX_BLKS) ? n_blks : KONT_Q2T_STAGING_MAX_BLKS;
    const size_t need_stage = (size_t)first_chunk * 28u;
    if (!c->staging_buf || c->staging_buf.length < need_stage) {
        size_t alloc_stage = need_stage;
        const size_t cap_stage = (size_t)KONT_Q2T_STAGING_MAX_BLKS * 28u;
        if (alloc_stage < 24u * 1024u * 1024u && cap_stage >= 24u * 1024u * 1024u) {
            alloc_stage = (n_blks >= 65536u) ? cap_stage : need_stage;
        }
        c->staging_buf = [dev newBufferWithLength:alloc_stage options:MTLResourceStorageModeShared];
        if (!c->staging_buf) return nil;
    }

    @autoreleasepool {
        const uint8_t *src = (const uint8_t *)wt->data;
        for (uint32_t blk_off = 0u; blk_off < n_blks; ) {
            uint32_t chunk = n_blks - blk_off;
            if (chunk > KONT_Q2T_STAGING_MAX_BLKS) chunk = KONT_Q2T_STAGING_MAX_BLKS;
            size_t chunk_bytes = (size_t)chunk * 28u;
            memcpy(c->staging_buf.contents, src + (size_t)blk_off * 28u, chunk_bytes);

            id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            if (!cb || !enc) return nil;
            host_q2t_repack_params_t rp = { n_blks, blk_off, chunk };
            [enc setComputePipelineState:rt->pso_ptq1_to_q2t_repack];
            [enc setBuffer:c->staging_buf offset:0 atIndex:0];
            [enc setBuffer:q2t_buf        offset:0 atIndex:1];
            [enc setBytes:&rp length:sizeof(rp) atIndex:2];
            uint64_t total_words = (uint64_t)chunk * 8ULL;
            [enc dispatchThreadgroups:MTLSizeMake((NSUInteger)((total_words + 255ULL) / 256ULL), 1, 1)
                threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            if (cb.status == MTLCommandBufferStatusError) return nil;

            q2t_madvise_drop_mmap(mc->model, src + (size_t)blk_off * 28u, chunk_bytes);
            blk_off += chunk;
        }
    }

    if (!q2t_cache_insert_ex(c, q2t_buf, 0ULL, q2t_buf, 0ULL, rows, cols, 1u, wt->data, wt->byte_len)) {
        return nil;
    }
    return q2t_buf;
}

void kont_metal_q2t_finish_upload(kont_metal_ctx_t *mc) {
    if (!mc || !mc->q2t_ext) return;
    kont_q2t_cache_t *c = (kont_q2t_cache_t *)mc->q2t_ext;
    c->staging_buf = nil;
    const int has_tied_ptq1_lm = (mc->lm_head && mc->lm_head == mc->tok_embed &&
                                  mc->lm_head_dt == KONT_DTYPE_PTQ1_0);
    if (c->q2t_mmap_buf != nil || (c->count > 0u && !has_tied_ptq1_lm)) {
        c->repacked = 1;
    }
}

id<MTLBuffer> kont_metal_q2t_resolve_raw_ptq1(kont_metal_ctx_t *mc, id<MTLBuffer> bufW,
                                              uint32_t N, uint32_t K) {
    if (!mc || !mc->q2t_ext || !bufW) return bufW;
    kont_q2t_cache_t *c = (kont_q2t_cache_t *)mc->q2t_ext;
    const void *key = (__bridge const void *)bufW;
    uint32_t slot = q2t_key_hash(key, 0ULL);
    for (uint32_t probe = 0u; probe < KONT_Q2T_TABLE_CAP; ++probe) {
        kont_q2t_entry_t *e = &c->entries[(slot + probe) & (KONT_Q2T_TABLE_CAP - 1u)];
        if (!e->orig_key) return bufW;
        if (e->orig_key == key && e->orig_off == 0ULL) {
            if (!e->inplace || e->N != N || e->K != K) return bufW;
            if (!e->raw_ptq1_buf && e->host_ptq1_ptr && e->host_ptq1_bytes > 0u) {
                kont_metal_runtime_t *rt = kont_metal_rt_get();
                if (rt && rt->device) {
                    e->raw_ptq1_buf = [rt->device newBufferWithBytes:e->host_ptq1_ptr
                                                              length:e->host_ptq1_bytes
                                                             options:MTLResourceStorageModeShared];
                }
            }
            return e->raw_ptq1_buf ? e->raw_ptq1_buf : bufW;
        }
    }
    return bufW;
}

typedef struct {
    kont_metal_runtime_t        *rt;
    kont_metal_ctx_t            *mc;
    kont_q2t_cache_t            *cache;
    id<MTLComputeCommandEncoder> enc;
    int                          ok;
} q2t_repack_ctx_t;

static void q2t_enqueue_one(q2t_repack_ctx_t *rc, id<MTLBuffer> orig,
                            kont_dtype_t dt, uint32_t N, uint32_t K) {
    if (!rc->ok || !orig || dt != KONT_DTYPE_PTQ1_0 || N == 0u || K == 0u || (K & 127u) != 0u) return;
    if (q2t_cache_find(rc->cache, orig, N, K) != nil) return;
    const uint32_t nb = K >> 7u;
    const uint64_t n_blks64 = (uint64_t)N * (uint64_t)nb;
    if (n_blks64 == 0ULL || n_blks64 > 0x1FFFFFFFULL) return;
    const uint32_t n_blks = (uint32_t)n_blks64;
    const size_t q2t_bytes = (size_t)n_blks64 * 34u;
    if (orig.length < (size_t)n_blks64 * 28u) return;

    id<MTLBuffer> q2t_buf = [rc->rt->device newBufferWithLength:q2t_bytes
                                                        options:MTLResourceStorageModeShared];
    if (!q2t_buf || !q2t_cache_insert(rc->cache, orig, q2t_buf, N, K)) {
        rc->ok = 0;
        return;
    }
    host_q2t_repack_params_t rp = { n_blks, 0u, n_blks };
    [rc->enc setComputePipelineState:rc->rt->pso_ptq1_to_q2t_repack];
    [rc->enc setBuffer:orig    offset:0 atIndex:0];
    [rc->enc setBuffer:q2t_buf offset:0 atIndex:1];
    [rc->enc setBytes:&rp length:sizeof(rp) atIndex:2];
    uint64_t total_words = n_blks64 * 8ULL;
    [rc->enc dispatchThreadgroups:MTLSizeMake((NSUInteger)((total_words + 255ULL) / 256ULL), 1, 1)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

static void q2t_ssm_visit_cb(void *user, id<MTLBuffer> orig, kont_dtype_t dt, uint32_t N, uint32_t K) {
    q2t_enqueue_one((q2t_repack_ctx_t *)user, orig, dt, N, K);
}

int kont_metal_q2t_ensure_repacked(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc) {
    if (!rt || !mc || !mc->model) return 0;
    if (!kont_dag_metal_ptq1_q2t_allowed(&mc->active_dag)) return 0;
    if (!rt->pso_ptq1_to_q2t_repack || !rt->pso_q2t_gemv_b1_nr2 || !rt->pso_q2t_gemv_b1_nr4) return 0;

    kont_q2t_cache_t *c = (kont_q2t_cache_t *)mc->q2t_ext;
    if (c && c->repacked) return (c->count > 0u) ? 1 : 0;

    const kont_model_t *m = mc->model;
    /* Quick scan: skip allocation completely for non-PTQ1_0 models (zero cost!). */
    int has_ptq1 = (mc->lm_head_dt == KONT_DTYPE_PTQ1_0);
    for (uint32_t l = 0u; !has_ptq1 && l < m->n_layers; ++l) {
        const kont_metal_layer_t *bl = &mc->layers[l];
        if (bl->wq_dt == KONT_DTYPE_PTQ1_0 || bl->wk_dt == KONT_DTYPE_PTQ1_0 ||
            bl->wv_dt == KONT_DTYPE_PTQ1_0 || bl->wo_dt == KONT_DTYPE_PTQ1_0 ||
            bl->w_gate_dt == KONT_DTYPE_PTQ1_0 || bl->w_up_dt == KONT_DTYPE_PTQ1_0 ||
            bl->w_down_dt == KONT_DTYPE_PTQ1_0) {
            has_ptq1 = 1;
        }
    }
    if (!has_ptq1) return 0;

    if (!c) {
        c = (kont_q2t_cache_t *)calloc(1u, sizeof(kont_q2t_cache_t));
        if (!c) return 0;
        mc->q2t_ext = c;
    }

    @autoreleasepool {
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        if (!cb || !enc) return 0;

        q2t_repack_ctx_t rc = { rt, mc, c, enc, 1 };
        const uint32_t H = m->hidden_dim, KV = m->kv_dim, F = m->ffn_dim;
        const uint32_t q_dim = kont_model_q_dim(m);
        const uint32_t D_v = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT)
                           ? (m->ssm_n_heads * m->ssm_head_v_dim) : q_dim;
        const uint32_t q_out = m->has_attn_q_gate ? (2u * q_dim) : q_dim;

        for (uint32_t l = 0u; l < m->n_layers; ++l) {
            const kont_metal_layer_t *bl = &mc->layers[l];
            const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
                                m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
            if (!is_ssm) {
                q2t_enqueue_one(&rc, bl->wq, bl->wq_dt, q_out, H);
                q2t_enqueue_one(&rc, bl->wk, bl->wk_dt, KV,    H);
                q2t_enqueue_one(&rc, bl->wv, bl->wv_dt, KV,    H);
                q2t_enqueue_one(&rc, bl->wo, bl->wo_dt, H,     q_dim);
            } else {
                q2t_enqueue_one(&rc, bl->wo, bl->wo_dt, H,     D_v);
            }
            q2t_enqueue_one(&rc, bl->w_gate, bl->w_gate_dt, F, H);
            q2t_enqueue_one(&rc, bl->w_up,   bl->w_up_dt,   F, H);
            q2t_enqueue_one(&rc, bl->w_down, bl->w_down_dt, H, F);
        }
        kont_metal_hybrid_ssm_for_each_ptq1(mc, &rc, q2t_ssm_visit_cb);
        /* Repack lm_head too (tok_embed itself stays original PTQ1_0 for 1-row gather). */
        if (mc->lm_head && mc->lm_head_dt == KONT_DTYPE_PTQ1_0) {
            q2t_enqueue_one(&rc, mc->lm_head, mc->lm_head_dt, m->vocab_size, H);
        }
        [enc endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        if (!rc.ok || cb.status == MTLCommandBufferStatusError) {
            kont_metal_q2t_destroy(c);
            mc->q2t_ext = NULL;
            return 0;
        }
        c->repacked = 1;

        /* Hint Darwin VM to drop clean read-only file-backed mmap pages so RSS stays
         * bounded on 27B. Pages transparently fault back if original PTQ1_0 is read. */
        if (m->mmap_base && m->mmap_size > 0u) {
            const size_t psz = (size_t)sysconf(_SC_PAGESIZE);
            if (psz >= 4096u) {
                uintptr_t base = (uintptr_t)m->mmap_base;
                uintptr_t a = (base + psz - 1u) & ~(psz - 1u);
                uintptr_t e = (base + (uintptr_t)m->mmap_size) & ~(psz - 1u);
                if (e > a) (void)madvise((void *)a, (size_t)(e - a), MADV_DONTNEED);
            }
        }
    }
    return (c->count > 0u) ? 1 : 0;
}

id<MTLBuffer> kont_metal_q2t_lookup_off(const kont_metal_ctx_t *mc, id<MTLBuffer> orig,
                                        uint64_t orig_off, uint32_t N, uint32_t K,
                                        uint64_t *q2t_off_out) {
    if (q2t_off_out) *q2t_off_out = 0ULL;
    if (!mc || !mc->q2t_ext) return nil;
    if (!kont_dag_metal_ptq1_q2t_allowed(&mc->active_dag)) return nil;
    return q2t_cache_lookup_off((const kont_q2t_cache_t *)mc->q2t_ext, orig, orig_off, N, K, q2t_off_out);
}

id<MTLBuffer> kont_metal_q2t_lookup(const kont_metal_ctx_t *mc, id<MTLBuffer> orig,
                                    uint32_t N, uint32_t K) {
    return kont_metal_q2t_lookup_off(mc, orig, 0ULL, N, K, NULL);
}

int kont_metal_q2t_f32_to_f16_pad(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                  id<MTLComputeCommandEncoder> enc,
                                  id<MTLBuffer> bufA, uint32_t B, uint32_t K,
                                  int32_t deterministic_gemm) {
    if (!rt || !mc || !enc || !bufA || !mc->buf_A_f16 || !rt->pso_f32_to_f16_pad) return 0;
    if (!kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) return 0;
    if (B < 2u || (K & 127u) != 0u) return 0;
    uint32_t align = (B >= 25u) ? 64u : ((B >= 9u) ? 16u : 8u);
    uint32_t B_pad = (B + align - 1u) & ~(align - 1u);
    if (mc->buf_A_f16.length < (size_t)B_pad * (size_t)K * sizeof(uint16_t)) return 0;

    host_f32_to_f16_pad_params_t pp = { B, B_pad, K };
    [enc setComputePipelineState:rt->pso_f32_to_f16_pad];
    [enc setBuffer:bufA          offset:0 atIndex:0];
    [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:1];
    [enc setBytes:&pp length:sizeof(pp) atIndex:2];
    [enc dispatchThreads:MTLSizeMake((NSUInteger)B_pad * (NSUInteger)K, 1, 1)
   threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    return (int)B_pad;
}

static inline int q2t_encode_f32_to_f16_rows(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                             id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> bufA, uint32_t B, uint32_t K) {
    if (!rt || !mc || !enc || !bufA || !mc->buf_A_f16 || !rt->pso_f32_to_f16) return 0;
    const size_t total = (size_t)B * (size_t)K;
    if (total == 0u || total > (size_t)UINT32_MAX || mc->buf_A_f16.length < total * sizeof(uint16_t)) return 0;
    uint32_t len = (uint32_t)total;
    [enc setComputePipelineState:rt->pso_f32_to_f16];
    [enc setBuffer:bufA          offset:0 atIndex:0];
    [enc setBuffer:mc->buf_A_f16 offset:0 atIndex:1];
    [enc setBytes:&len length:sizeof(len) atIndex:2];
    [enc dispatchThreads:MTLSizeMake((NSUInteger)len, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    return 1;
}

static inline int q2t_encode_f32_to_f16_b1(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                           id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> bufA, uint32_t K) {
    return q2t_encode_f32_to_f16_rows(rt, mc, enc, bufA, 1u, K);
}

static inline void q2t_dispatch_gemm(id<MTLComputeCommandEncoder> enc,
                                     id<MTLComputePipelineState> pso,
                                     id<MTLBuffer> bufA, id<MTLBuffer> bufW, uint64_t w_off,
                                     id<MTLBuffer> bufC, const host_q2t_params_t *p,
                                     uint32_t gx, uint32_t gy, uint32_t tgx) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufW offset:(NSUInteger)w_off atIndex:1];
    [enc setBuffer:bufC offset:0 atIndex:2];
    [enc setBytes:p length:sizeof(*p) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake(gx, gy, 1) threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
}

static inline void q2t_dispatch_swiglu(id<MTLComputeCommandEncoder> enc,
                                       id<MTLComputePipelineState> pso,
                                       id<MTLBuffer> bufA,
                                       id<MTLBuffer> bufG, uint64_t g_off,
                                       id<MTLBuffer> bufU, uint64_t u_off,
                                       id<MTLBuffer> bufC, const host_q2t_params_t *p,
                                       uint32_t gx, uint32_t gy, uint32_t tgx) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0 atIndex:0];
    [enc setBuffer:bufG offset:(NSUInteger)g_off atIndex:1];
    [enc setBuffer:bufU offset:(NSUInteger)u_off atIndex:2];
    [enc setBuffer:bufC offset:0 atIndex:3];
    [enc setBytes:p length:sizeof(*p) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(gx, gy, 1) threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
}

static inline void q2t_dispatch_multi(id<MTLComputeCommandEncoder> enc,
                                      id<MTLComputePipelineState> pso,
                                      id<MTLBuffer> bufA,
                                      id<MTLBuffer> const *ws, const uint64_t *woffs,
                                      id<MTLBuffer> const *cs, uint32_t n_outs,
                                      const host_q2t_multi_params_t *p,
                                      uint32_t gx, uint32_t tgx) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:bufA offset:0 atIndex:0];
    for (uint32_t i = 0u; i < 4u; ++i) {
        uint32_t j = (i < n_outs) ? i : 0u;
        [enc setBuffer:ws[j] offset:(NSUInteger)woffs[j] atIndex:(1u + i)];
        [enc setBuffer:cs[j] offset:0                    atIndex:(5u + i)];
    }
    [enc setBytes:p length:sizeof(*p) atIndex:9];
    [enc dispatchThreadgroups:MTLSizeMake(gx, 1, 1) threadsPerThreadgroup:MTLSizeMake(tgx, 1, 1)];
}

int kont_metal_q2t_encode_gemm_f16a_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                        id<MTLComputeCommandEncoder> enc,
                                        id<MTLBuffer> bufA, int b_pad_f16,
                                        id<MTLBuffer> bufW, uint64_t w_off, id<MTLBuffer> bufC,
                                        uint32_t B, uint32_t N, uint32_t K,
                                        int32_t deterministic_gemm) {
    if (!rt || !mc || !enc || !bufA || !bufW || !bufC || B == 0u || N == 0u || (K & 127u) != 0u) return 0;
    uint64_t q2t_off = 0ULL;
    id<MTLBuffer> q2t = kont_metal_q2t_lookup_off(mc, bufW, w_off, N, K, &q2t_off);
    const uint32_t nb = K >> 7u;
    host_q2t_params_t p = { B, N, K, nb, (uint64_t)N * (uint64_t)nb * 16ULL };

    /* Wave B4 FastCommodity B=1 TG-LUT roofline path (`KONT_DAG_METAL_FAST_B1_DECODE` bit 11). */
    if (B == 1u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm)) {
        if (q2t && rt->pso_q2t_gemv_b1_tglut_4sg_nr2 && rt->pso_q2t_gemv_b1_tglut_2sg_nr4 &&
            q2t_encode_f32_to_f16_b1(rt, mc, enc, bufA, K)) {
            const int use_2sg = (N >= 65536u);
            q2t_dispatch_gemm(enc, use_2sg ? rt->pso_q2t_gemv_b1_tglut_2sg_nr4 : rt->pso_q2t_gemv_b1_tglut_4sg_nr2,
                              mc->buf_A_f16, q2t, q2t_off, bufC, &p, (N + 7u) / 8u, 1u, use_2sg ? 64u : 128u);
            return 1;
        }
        if (!q2t && rt->pso_ptq1_gemv_b1_tglut_4sg_nr2 &&
            q2t_encode_f32_to_f16_b1(rt, mc, enc, bufA, K)) {
            id<MTLBuffer> rawW = (w_off == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufW, N, K) : bufW;
            q2t_dispatch_gemm(enc, rt->pso_ptq1_gemv_b1_tglut_4sg_nr2,
                              mc->buf_A_f16, rawW, w_off, bufC, &p, (N + 7u) / 8u, 1u, 128u);
            return 1;
        }
    }
    if (!q2t) {
        return kont_metal_ptq1_x3_encode_gemm_off(rt, mc, enc, bufA, b_pad_f16, bufW, w_off, bufC, B, N, K, deterministic_gemm);
    }

    /* POO-driven BM=4 NR=2 TG-LUT vs Direct-A AMX for B >= 2. */
    const uint32_t g_def = (B <= 8u) ? (uint32_t)KONT_KSLOT_M_Q2T_GEMM_BM4 : (uint32_t)KONT_KSLOT_M_Q2T_AMX_DIRA;
    const uint32_t g_sel = kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_LINEAR, (uint16_t)KONT_KDTYPE_Q2T,
                                                              (uint8_t)KONT_KREGIME_FAST, B, N, 0u, g_def);
    if (g_sel == (uint32_t)KONT_KSLOT_M_Q2T_GEMM_BM4 && B >= 2u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) &&
        rt->pso_q2t_gemm_bm4_tglut_4sg_nr2 &&
        (b_pad_f16 >= (int)B || q2t_encode_f32_to_f16_rows(rt, mc, enc, bufA, B, K))) {
        q2t_dispatch_gemm(enc, rt->pso_q2t_gemm_bm4_tglut_4sg_nr2,
                          mc->buf_A_f16, q2t, q2t_off, bufC, &p, (N + 7u) / 8u, (B + 3u) / 4u, 128u);
        return 1;
    }

    /* FastCommodity Direct-A_f16 HW-transpose AMX for B >= 2. */
    if (B >= 2u && kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm) &&
        rt->pso_q2t_amx_8x16_bk64_1sg && rt->pso_q2t_amx_16x16_bk64_1sg && rt->pso_q2t_amx_64x64_dirA) {
        id<MTLComputePipelineState> pso = (B >= 25u) ? rt->pso_q2t_amx_64x64_dirA
                                        : ((B >= 9u) ? rt->pso_q2t_amx_16x16_bk64_1sg : rt->pso_q2t_amx_8x16_bk64_1sg);
        uint32_t tile_m = (B >= 25u) ? 64u : ((B >= 9u) ? 16u : 8u);
        uint32_t tile_n = (B >= 25u) ? 64u : 16u;
        uint32_t tgx    = (B >= 25u) ? 128u : 32u;
        const uint32_t need_pad = (B + tile_m - 1u) & ~(tile_m - 1u);
        int pad_ready = (b_pad_f16 >= (int)need_pad && ((uint32_t)b_pad_f16 % tile_m) == 0u)
                      ? b_pad_f16 : kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, K, deterministic_gemm);
        if (pad_ready >= (int)need_pad) {
            q2t_dispatch_gemm(enc, pso, mc->buf_A_f16, q2t, q2t_off, bufC, &p,
                              (N + tile_n - 1u) / tile_n, (B + tile_m - 1u) / tile_m, tgx);
            return 1;
        }
    }

    /* Audit0ULP (and FastCommodity B=1 fallback): FP32-exact 0-ULP Q2T GEMV / BM=4 GEMM. */
    if (B == 1u) {
        const int use_nr2 = (N >= 16384u && K <= 8192u);
        uint32_t rtg = use_nr2 ? 4u : 8u;
        q2t_dispatch_gemm(enc, use_nr2 ? rt->pso_q2t_gemv_b1_nr2 : rt->pso_q2t_gemv_b1_nr4,
                          bufA, q2t, q2t_off, bufC, &p, (N + rtg - 1u) / rtg, 1u, 64u);
        return 1;
    }
    if (!rt->pso_q2t_gemm_0ulp_b4) return 0;
    q2t_dispatch_gemm(enc, rt->pso_q2t_gemm_0ulp_b4, bufA, q2t, q2t_off, bufC, &p, (N + 3u) / 4u, (B + 3u) / 4u, 64u);
    return 1;
}

int kont_metal_q2t_encode_gemm_f16a(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                    id<MTLComputeCommandEncoder> enc,
                                    id<MTLBuffer> bufA, int b_pad_f16,
                                    id<MTLBuffer> bufW, id<MTLBuffer> bufC,
                                    uint32_t B, uint32_t N, uint32_t K,
                                    int32_t deterministic_gemm) {
    return kont_metal_q2t_encode_gemm_f16a_off(rt, mc, enc, bufA, b_pad_f16, bufW, 0ULL, bufC,
                                               B, N, K, deterministic_gemm);
}

static id<MTLComputePipelineState> q2t_get_amx_fused_swiglu_pso(kont_metal_runtime_t *rt) {
    static dispatch_once_t once;
    static id<MTLComputePipelineState> s_pso = nil;
    dispatch_once(&once, ^{
        @autoreleasepool {
            if (!rt || !rt->device) return;
            MTLCompileOptions *opts = [MTLCompileOptions new];
            opts.fastMathEnabled = YES;
            NSError *err = nil;
            NSString *src = [@"#include <metal_stdlib>\nusing namespace metal;\n"
                             stringByAppendingString:kKontinuumMslQ2tPart];
            id<MTLLibrary> lib = [rt->device newLibraryWithSource:src options:opts error:&err];
            if (!lib) return;
            id<MTLFunction> fn = [lib newFunctionWithName:@"kont_msl_q2t_amx_fused_swiglu_64x32_dirA"];
            if (fn) s_pso = [rt->device newComputePipelineStateWithFunction:fn error:&err];
        }
    });
    return s_pso;
}

int kont_metal_q2t_encode_fused_swiglu_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                           id<MTLComputeCommandEncoder> enc,
                                           id<MTLBuffer> bufA,
                                           id<MTLBuffer> bufWg, uint64_t wg_off,
                                           id<MTLBuffer> bufWu, uint64_t wu_off,
                                           id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H,
                                           int32_t deterministic_gemm) {
    if (!rt || !mc || !enc || !bufA || !bufWg || !bufWu || !bufC || B == 0u || F == 0u || (H & 127u) != 0u) return 0;
    uint64_t qg_off = 0ULL, qu_off = 0ULL;
    id<MTLBuffer> qg = kont_metal_q2t_lookup_off(mc, bufWg, wg_off, F, H, &qg_off);
    id<MTLBuffer> qu = kont_metal_q2t_lookup_off(mc, bufWu, wu_off, F, H, &qu_off);
    const uint32_t nb = H >> 7u;
    host_q2t_params_t p = { B, F, H, nb, (uint64_t)F * (uint64_t)nb * 16ULL };

    /* Coalesced BM=4 / BM=8 Fused SwiGLU TG-LUT driven by Scheme Kernel Dispatch Table:
     * 1x weight read AND literal B=1 == B=2..8 memcmp == 0. */
    if (B >= 2u && B <= 8u && qg && qu &&
        kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm) &&
        q2t_encode_f32_to_f16_rows(rt, mc, enc, bufA, B, H)) {
        const uint32_t def_slot = (B >= 5u) ? (uint32_t)KONT_KSLOT_M_Q2T_SWIGLU_BM8
                                            : (uint32_t)KONT_KSLOT_M_Q2T_SWIGLU_BM4;
        const uint32_t sel_slot = kont_kernel_dispatch_active_select(
            (uint16_t)KONT_KOP_FUSED_SWIGLU, (uint16_t)KONT_KDTYPE_Q2T,
            (uint8_t)KONT_KREGIME_FAST, B, F, 0u, def_slot);
        const kont_q2t_bm8_psos_t *bm8 = (sel_slot == (uint32_t)KONT_KSLOT_M_Q2T_SWIGLU_BM8)
            ? kont_metal_q2t_bm8_psos(rt->device) : NULL;
        id<MTLComputePipelineState> spso = (bm8 && bm8->pso_swiglu_bm8_fast) ? bm8->pso_swiglu_bm8_fast : rt->pso_q2t_fused_swiglu_bm4_tglut_4sg_nr1;
        if (spso) {
            const uint32_t sbm = (bm8 && bm8->pso_swiglu_bm8_fast) ? 8u : 4u;
            q2t_dispatch_swiglu(enc, spso, mc->buf_A_f16, qg, qg_off, qu, qu_off, bufC, &p,
                                (F + 3u) / 4u, (B + sbm - 1u) / sbm, 128u);
            return 1;
        }
    }
    /* ADR-0056/0061: POO-driven 64x32 Direct-A_f16 AMX Fused SwiGLU for Q2T. */
    if (qg && qu && kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) {
        const uint32_t sw_def = (B >= 25u && B <= 256u) ? (uint32_t)KONT_KSLOT_M_Q2T_AMX_SWIGLU_64X32 : 0u;
        if (kont_kernel_dispatch_active_select((uint16_t)KONT_KOP_FUSED_SWIGLU, (uint16_t)KONT_KDTYPE_Q2T,
                                               (uint8_t)KONT_KREGIME_FAST, B, F, 0u, sw_def)
            == (uint32_t)KONT_KSLOT_M_Q2T_AMX_SWIGLU_64X32) {
            id<MTLComputePipelineState> pso_sw = q2t_get_amx_fused_swiglu_pso(rt);
            const uint32_t need_pad = (B + 63u) & ~63u;
            int pad_ready = pso_sw ? kont_metal_q2t_f32_to_f16_pad(rt, mc, enc, bufA, B, H, deterministic_gemm) : 0;
            if (pso_sw && pad_ready >= (int)need_pad) {
                q2t_dispatch_swiglu(enc, pso_sw, mc->buf_A_f16, qg, qg_off, qu, qu_off, bufC, &p,
                                    (F + 31u) / 32u, (B + 63u) / 64u, 128u);
                return 1;
            }
        }
    }
    if (!qg && !qu && B >= 2u) {
        return kont_metal_ptq1_x3_encode_fused_swiglu_off(rt, mc, enc, bufA, bufWg, wg_off, bufWu, wu_off, bufC, B, F, H, deterministic_gemm);
    }
    if (B >= 2u && kont_dag_metal_ptq1_amx_allowed(&mc->active_dag, deterministic_gemm)) return 0;

    if (B == 1u && kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm)) {
        if (qg && qu && rt->pso_q2t_fused_swiglu_b1_tglut_4sg_nr4 &&
            q2t_encode_f32_to_f16_b1(rt, mc, enc, bufA, H)) {
            q2t_dispatch_swiglu(enc, rt->pso_q2t_fused_swiglu_b1_tglut_4sg_nr4,
                                mc->buf_A_f16, qg, qg_off, qu, qu_off, bufC, &p, (F + 15u) / 16u, 1u, 128u);
            return 1;
        }
        if (!qg && !qu && rt->pso_ptq1_fused_swiglu_b1_tglut_4sg_nr2 &&
            q2t_encode_f32_to_f16_b1(rt, mc, enc, bufA, H)) {
            id<MTLBuffer> rg = (wg_off == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufWg, F, H) : bufWg;
            id<MTLBuffer> ru = (wu_off == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufWu, F, H) : bufWu;
            q2t_dispatch_swiglu(enc, rt->pso_ptq1_fused_swiglu_b1_tglut_4sg_nr2,
                                mc->buf_A_f16, rg, wg_off, ru, wu_off, bufC, &p, (F + 7u) / 8u, 1u, 128u);
            return 1;
        }
    }
    if (!qg || !qu) return (!qg && !qu) ? kont_metal_ptq1_x3_encode_fused_swiglu_off(rt, mc, enc, bufA, bufWg, wg_off, bufWu, wu_off, bufC, B, F, H, deterministic_gemm) : 0;
    if (B == 1u && rt->pso_q2t_fused_swiglu_b1) {
        q2t_dispatch_swiglu(enc, rt->pso_q2t_fused_swiglu_b1, bufA, qg, qg_off, qu, qu_off, bufC, &p, (F + 7u) / 8u, 1u, 64u);
        return 1;
    }
    if (B > 1u) {
        const uint32_t def_aslot = (B >= 5u) ? (uint32_t)KONT_KSLOT_M_Q2T_SWIGLU_0ULP_B8
                                             : (uint32_t)KONT_KSLOT_M_Q2T_SWIGLU_0ULP_B4;
        const uint32_t sel_aslot = kont_kernel_dispatch_active_select(
            (uint16_t)KONT_KOP_FUSED_SWIGLU, (uint16_t)KONT_KDTYPE_Q2T,
            (uint8_t)KONT_KREGIME_AUDIT, B, F, 1u, def_aslot);
        const kont_q2t_bm8_psos_t *bm8s = (sel_aslot == (uint32_t)KONT_KSLOT_M_Q2T_SWIGLU_0ULP_B8)
            ? kont_metal_q2t_bm8_psos(rt->device) : NULL;
        id<MTLComputePipelineState> apso = (bm8s && bm8s->pso_swiglu_0ulp_b8) ? bm8s->pso_swiglu_0ulp_b8 : rt->pso_q2t_fused_swiglu_0ulp_b4;
        if (apso) {
            const uint32_t arn = (bm8s && bm8s->pso_swiglu_0ulp_b8) ? 4u : 2u;
            const uint32_t abm = (bm8s && bm8s->pso_swiglu_0ulp_b8) ? 8u : 4u;
            const uint32_t atg = (bm8s && bm8s->pso_swiglu_0ulp_b8) ? 128u : 64u;
            q2t_dispatch_swiglu(enc, apso, bufA, qg, qg_off, qu, qu_off, bufC, &p,
                                (F + arn - 1u) / arn, (B + abm - 1u) / abm, atg);
            return 1;
        }
    }
    return 0;
}

int kont_metal_q2t_encode_fused_swiglu(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                       id<MTLComputeCommandEncoder> enc,
                                       id<MTLBuffer> bufA, id<MTLBuffer> bufWg, id<MTLBuffer> bufWu,
                                       id<MTLBuffer> bufC, uint32_t B, uint32_t F, uint32_t H,
                                       int32_t deterministic_gemm) {
    return kont_metal_q2t_encode_fused_swiglu_off(rt, mc, enc, bufA, bufWg, 0ULL, bufWu, 0ULL,
                                                  bufC, B, F, H, deterministic_gemm);
}

int kont_metal_q2t_encode_fused_multi_b1_off(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                             id<MTLComputeCommandEncoder> enc,
                                             id<MTLBuffer> bufA, uint32_t n_outs,
                                             id<MTLBuffer> const *bufWs, const uint64_t *w_offs,
                                             id<MTLBuffer> const *bufCs,
                                             const kont_dtype_t *dts,
                                             const uint32_t *Ns, uint32_t B, uint32_t K,
                                             int32_t deterministic_gemm) {
    if (!rt || !mc || !enc || !bufA || B != 1u || n_outs < 2u || n_outs > 4u || (K & 127u) != 0u) return 0;
    id<MTLBuffer> qs[4] = { nil, nil, nil, nil }, rws[4] = { nil, nil, nil, nil };
    uint64_t qoffs[4] = { 0ULL, 0ULL, 0ULL, 0ULL }, roffs[4] = { 0ULL, 0ULL, 0ULL, 0ULL };
    uint32_t ns[4] = { 0u, 0u, 0u, 0u };
    uint64_t scs[4] = { 0ULL, 0ULL, 0ULL, 0ULL };
    uint32_t total_n = 0u;
    const uint32_t nb = K >> 7u;
    int all_q2t = 1, all_ptq1 = (dts != NULL);
    for (uint32_t i = 0u; i < n_outs; ++i) {
        if (Ns[i] == 0u || (Ns[i] & 7u) != 0u) return 0;
        if (dts && dts[i] != KONT_DTYPE_PTQ1_0) all_ptq1 = 0;
        uint64_t woff = w_offs ? w_offs[i] : 0ULL;
        qs[i]    = kont_metal_q2t_lookup_off(mc, bufWs[i], woff, Ns[i], K, &qoffs[i]);
        roffs[i] = woff;
        if (!qs[i]) all_q2t = 0;
        ns[i]  = Ns[i];
        scs[i] = (uint64_t)Ns[i] * (uint64_t)nb * 16ULL;
        total_n += Ns[i];
    }
    host_q2t_multi_params_t p = {
        B, K, nb, n_outs, ns[0], ns[1], ns[2], ns[3], scs[0], scs[1], scs[2], scs[3]
    };
    const int fast_b1 = kont_dag_metal_fast_b1_allowed(&mc->active_dag, deterministic_gemm);
    if (all_q2t && fast_b1 && rt->pso_q2t_fused_multi_b1_tglut_4sg_nr2 &&
        q2t_encode_f32_to_f16_b1(rt, mc, enc, bufA, K)) {
        q2t_dispatch_multi(enc, rt->pso_q2t_fused_multi_b1_tglut_4sg_nr2,
                           mc->buf_A_f16, qs, qoffs, bufCs, n_outs, &p, (total_n + 7u) / 8u, 128u);
        return 1;
    }
    if (!all_q2t && all_ptq1 && fast_b1 && rt->pso_ptq1_fused_multi_b1_tglut_4sg_nr2 &&
        q2t_encode_f32_to_f16_b1(rt, mc, enc, bufA, K)) {
        for (uint32_t i = 0u; i < n_outs; ++i) {
            rws[i] = (roffs[i] == 0ULL) ? kont_metal_q2t_resolve_raw_ptq1(mc, bufWs[i], Ns[i], K) : bufWs[i];
        }
        q2t_dispatch_multi(enc, rt->pso_ptq1_fused_multi_b1_tglut_4sg_nr2,
                           mc->buf_A_f16, rws, roffs, bufCs, n_outs, &p, (total_n + 7u) / 8u, 128u);
        return 1;
    }
    if (!all_q2t || !rt->pso_q2t_fused_multi_b1) return 0;
    q2t_dispatch_multi(enc, rt->pso_q2t_fused_multi_b1, bufA, qs, qoffs, bufCs, n_outs, &p, (total_n + 7u) / 8u, 64u);
    return 1;
}

int kont_metal_q2t_encode_fused_multi_b1(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                         id<MTLComputeCommandEncoder> enc,
                                         id<MTLBuffer> bufA, uint32_t n_outs,
                                         id<MTLBuffer> const *bufWs, id<MTLBuffer> const *bufCs,
                                         const uint32_t *Ns, uint32_t B, uint32_t K) {
    return kont_metal_q2t_encode_fused_multi_b1_off(rt, mc, enc, bufA, n_outs, bufWs, NULL, bufCs, NULL, Ns, B, K, 1);
}

/* =========================================================================
 * Hardware Conformance Verifier: `kont_metal_verify_q2t_0ulp`
 *   1. GPU `PTQ1_0 -> Q2T` repack bijection vs C11 `PTQ1_0` dequant across all 256 byte values.
 *   2. Audit0ULP literal `memcmp == 0` across `B=1 == B=4 == B=13` on GEMM & Fused SwiGLU.
 *   3. FastCommodity 16 KB Direct-A_f16 `8x64` (`B=5, 8`) & `64x64` (`B=33, 64`) on unaligned
 *      `N=273` with `0xDEADBEEF` OOB sentinels + fail-closed Audit0ULP rejection!
 * ========================================================================= */
int32_t kont_metal_verify_q2t_0ulp(void) {
    kont_metal_runtime_t *rt = kont_metal_rt_get();
    if (!rt || !rt->ready || !rt->pso_ptq1_to_q2t_repack ||
        !rt->pso_q2t_amx_8x16_bk64_1sg || !rt->pso_q2t_amx_16x16_bk64_1sg ||
        !rt->pso_q2t_amx_8x64_dirA || !rt->pso_q2t_amx_64x64_dirA) {
        return 0;
    }
    @autoreleasepool {
        const uint32_t N = 273u, K = 256u, nb = 2u, B_max = 65u, B_pad_cap = 128u;
        const size_t ptq_bytes = (size_t)N * nb * 28u;
        const size_t q2t_bytes = (size_t)N * nb * 34u;
        const size_t sent_elems = 16u;
        id<MTLBuffer> bufA    = [rt->device newBufferWithLength:(size_t)B_max * K * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufAf16 = [rt->device newBufferWithLength:(size_t)B_pad_cap * K * sizeof(uint16_t) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPtq  = [rt->device newBufferWithLength:ptq_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufPtq2 = [rt->device newBufferWithLength:ptq_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ2t  = [rt->device newBufferWithLength:q2t_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufQ2t2 = [rt->device newBufferWithLength:q2t_bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC1   = [rt->device newBufferWithLength:(size_t)(B_max * N + sent_elems) * sizeof(float) options:MTLResourceStorageModeShared];
        id<MTLBuffer> bufC2   = [rt->device newBufferWithLength:(size_t)(B_max * N + sent_elems) * sizeof(float) options:MTLResourceStorageModeShared];
        if (!bufA || !bufAf16 || !bufPtq || !bufPtq2 || !bufQ2t || !bufQ2t2 || !bufC1 || !bufC2) return 0;

        float *ap = (float *)bufA.contents;
        for (uint32_t i = 0u; i < B_max * K; ++i) ap[i] = sinf((float)i * 0.17f + 0.3f) * 0.5f;
        uint8_t *w1 = (uint8_t *)bufPtq.contents, *w2 = (uint8_t *)bufPtq2.contents;
        for (uint32_t blk = 0u; blk < N * nb; ++blk) {
            for (uint32_t j = 0u; j < 26u; ++j) {
                w1[blk * 28u + j] = (uint8_t)((blk * 29u + j * 11u) & 0xFFu);
                w2[blk * 28u + j] = (uint8_t)((blk * 41u + j * 7u + 3u) & 0xFFu);
            }
            /* Non-power-of-2 realistic PTQ1_0 FP16 scales so FP16 cancellation regressions cannot hide. */
            __fp16 s1 = (__fp16)(0.023f + 0.007f * (float)(blk % 9u));
            __fp16 s2 = (__fp16)(0.031f + 0.009f * (float)(blk % 7u));
            uint16_t u1 = 0u, u2 = 0u;
            memcpy(&u1, &s1, sizeof(u1));
            memcpy(&u2, &s2, sizeof(u2));
            w1[blk * 28u + 26u] = (uint8_t)(u1 & 0xFFu); w1[blk * 28u + 27u] = (uint8_t)(u1 >> 8u);
            w2[blk * 28u + 26u] = (uint8_t)(u2 & 0xFFu); w2[blk * 28u + 27u] = (uint8_t)(u2 >> 8u);
        }

        /* 1. GPU repack + exact CPU bijection check on every single trit & scale! */
        uint32_t n_blks = N * nb;
        host_q2t_repack_params_t rp = { n_blks, 0u, n_blks };
        id<MTLCommandBuffer> cb = [rt->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:rt->pso_ptq1_to_q2t_repack];
        [enc setBuffer:bufPtq offset:0 atIndex:0]; [enc setBuffer:bufQ2t offset:0 atIndex:1];
        [enc setBytes:&rp length:sizeof(rp) atIndex:2];
        [enc dispatchThreadgroups:MTLSizeMake((n_blks * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc setBuffer:bufPtq2 offset:0 atIndex:0]; [enc setBuffer:bufQ2t2 offset:0 atIndex:1];
        [enc setBytes:&rp length:sizeof(rp) atIndex:2];
        [enc dispatchThreadgroups:MTLSizeMake((n_blks * 8u + 255u) / 256u, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status == MTLCommandBufferStatusError) return 0;

        const uint32_t *qwords = (const uint32_t *)bufQ2t.contents;
        const uint16_t *qscs   = (const uint16_t *)((const uint8_t *)bufQ2t.contents + (size_t)n_blks * 32u);
        float ref_deq[128];
        for (uint32_t blk = 0u; blk < n_blks; ++blk) {
            const uint8_t *bp = w1 + blk * 28u;
            uint16_t ref_sc = (uint16_t)bp[26] | ((uint16_t)bp[27] << 8u);
            if (qscs[blk] != ref_sc) return 0;
            kont_dequant_ptq1_0_row(bp, ref_deq, 128u);
            float sc_f = kont_f16_to_f32(ref_sc);
            for (uint32_t idx = 0u; idx < 128u; ++idx) {
                uint32_t word = qwords[blk * 8u + (idx >> 4u)];
                int got_t = (int)((word >> ((idx & 15u) * 2u)) & 3u) - 1;
                if ((float)got_t * sc_f != ref_deq[idx]) return 0;
            }
        }

        kont_metal_ctx_t *mc = (kont_metal_ctx_t *)calloc(1u, sizeof(kont_metal_ctx_t));
        kont_q2t_cache_t *cache = (kont_q2t_cache_t *)calloc(1u, sizeof(kont_q2t_cache_t));
        if (!mc || !cache) { free(mc); free(cache); return 0; }
        mc->buf_A_f16 = bufAf16;
        cache->repacked = 1;
        q2t_cache_insert(cache, bufPtq, bufQ2t, N, K);
        q2t_cache_insert(cache, bufPtq2, bufQ2t2, N, K);
        mc->q2t_ext = cache;
        int ok = 1;

        /* 2. Audit0ULP literal memcmp == 0: B=1 == B=13 row 0 on GEMM and Fused SwiGLU. */
        kont_dag_desc_init_default(&mc->active_dag, 1u);
        for (int pass = 0; ok && pass < 2; ++pass) {
            id<MTLCommandBuffer> cb0 = [rt->queue commandBuffer];
            id<MTLComputeCommandEncoder> e0 = [cb0 computeCommandEncoder];
            if (pass == 0) {
                if (kont_metal_q2t_f32_to_f16_pad(rt, mc, e0, bufA, 8u, K, 1) != 0 ||
                    kont_metal_q2t_f32_to_f16_pad(rt, mc, e0, bufA, 8u, K, 0) != 0 ||
                    !kont_metal_q2t_encode_gemm_f16a(rt, mc, e0, bufA, 0, bufPtq, bufC1, 1u,  N, K, 1) ||
                    !kont_metal_q2t_encode_gemm_f16a(rt, mc, e0, bufA, 0, bufPtq, bufC2, 13u, N, K, 1)) ok = 0;
            } else {
                if (!kont_metal_q2t_encode_fused_swiglu(rt, mc, e0, bufA, bufPtq, bufPtq2, bufC1, 1u,  N, K, 1) ||
                    !kont_metal_q2t_encode_fused_swiglu(rt, mc, e0, bufA, bufPtq, bufPtq2, bufC2, 13u, N, K, 1)) ok = 0;
            }
            [e0 endEncoding]; [cb0 commit]; [cb0 waitUntilCompleted];
            if (ok && memcmp(bufC1.contents, bufC2.contents, N * sizeof(float)) != 0) ok = 0;
        }

        /* 3. FastCommodity 8x16_bk64_1sg (B=5), 16x16_bk64_1sg (B=13), 64x64 GEMM & 64x32 Fused SwiGLU (B=65) + OOB sentinels! */
        const uint32_t bs[4] = { 5u, 13u, 65u, 65u };
        for (int bi = 0; ok && bi < 4; ++bi) {
            uint32_t B = bs[bi];
            const int is_sw = (bi == 3);
            uint32_t *c2u = (uint32_t *)bufC2.contents;
            for (uint32_t s = 0u; s < sent_elems; ++s) c2u[B * N + s] = 0xDEADBEEFu;
            for (int det = 1; ok && det >= 0; --det) {
                kont_dag_desc_init_default(&mc->active_dag, (uint32_t)det);
                id<MTLCommandBuffer> cbx = [rt->queue commandBuffer];
                id<MTLComputeCommandEncoder> ex = [cbx computeCommandEncoder];
                id<MTLBuffer> dst = det ? bufC1 : bufC2;
                int enc_ok = is_sw ? kont_metal_q2t_encode_fused_swiglu(rt, mc, ex, bufA, bufPtq, bufPtq2, dst, B, N, K, det)
                                   : kont_metal_q2t_encode_gemm_f16a(rt, mc, ex, bufA, 0, bufPtq, dst, B, N, K, det);
                if (!enc_ok) ok = 0;
                [ex endEncoding]; [cbx commit]; [cbx waitUntilCompleted];
                if (cbx.status == MTLCommandBufferStatusError) ok = 0;
            }
            for (uint32_t s = 0u; ok && s < sent_elems; ++s) if (c2u[B * N + s] != 0xDEADBEEFu) ok = 0;
            const float *r1 = (const float *)bufC1.contents, *r2 = (const float *)bufC2.contents;
            for (uint32_t i = 0u; ok && i < B * N; ++i) if (!(fabsf(r1[i] - r2[i]) < 5e-3f)) ok = 0;
        }
        mc->buf_A_f16 = nil;
        kont_metal_q2t_destroy(cache);
        free(mc);
        if (ok && !kont_metal_q2t_mmap_verify_sidecar()) ok = 0;
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
