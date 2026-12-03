/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Apple Silicon Metal Split-SoA Q2T Cache Lifecycle, Direct Upload & Mmap
 * Registration (`metal_q2t_cache.m`). Extracted from `metal_q2t.m` to keep
 * every Metal translation unit well below the 1,000-line structural ceiling.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_q2t_internal.h"

#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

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

#endif /* KONT_ENABLE_METAL && __APPLE__ */
