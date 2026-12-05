/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3D + Phase 4 Track 2: Full Multi-Layer Apple Silicon Metal
 * Forward Execution, GPU-Resident Weight/Scratch Cache (`kont_metal_qwen4_ext_t`),
 * Direct Main-Engine Ticket Submission, and Live 0-ULP Verifier for `qwen4_moe`.
 *
 * Uses ONLY the single-source build-time generated C4-Tile certified PSOs
 * compiled in `metal_qwen4_moe_dispatch.m` (`fastMathEnabled = NO`), zero
 * hand-written shaders, zero env lookups.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "metal_internal.h"
#include "kont_qwen4_engine.h"
#include "metal_qwen4_internal.h"

/* ---- Live Per-Kernel GPU Dispatch Telemetry & Thread-Local Cache ---- */

typedef struct {
    uint64_t rmsnorm_zc, hc_pre_mix, hc_post_inject, qsa_compress, qsa_score, ple_gather;
} qwen4_metal_counts_t;

static qwen4_metal_counts_t g_qwen4_metal_counts;
static _Thread_local kont_metal_qwen4_ext_t *t_active_q4_ext = NULL;

static inline void qwen4_cnt_inc(uint64_t *slot) {
    (void)__atomic_add_fetch(slot, 1ULL, __ATOMIC_RELAXED);
}

static qwen4_metal_counts_t qwen4_cnt_snapshot(void) {
    qwen4_metal_counts_t c;
    c.rmsnorm_zc     = __atomic_load_n(&g_qwen4_metal_counts.rmsnorm_zc, __ATOMIC_RELAXED);
    c.hc_pre_mix     = __atomic_load_n(&g_qwen4_metal_counts.hc_pre_mix, __ATOMIC_RELAXED);
    c.hc_post_inject = __atomic_load_n(&g_qwen4_metal_counts.hc_post_inject, __ATOMIC_RELAXED);
    c.qsa_compress   = __atomic_load_n(&g_qwen4_metal_counts.qsa_compress, __ATOMIC_RELAXED);
    c.qsa_score      = __atomic_load_n(&g_qwen4_metal_counts.qsa_score, __ATOMIC_RELAXED);
    c.ple_gather     = __atomic_load_n(&g_qwen4_metal_counts.ple_gather, __ATOMIC_RELAXED);
    return c;
}

/* ---- GPU-Resident Weight Hash Table & Persistent Scratch Cache ---- */

static inline uint64_t q4_ptr_hash(const void *p) {
    uint64_t x = (uint64_t)(uintptr_t)p;
    x ^= x >> 33u; x *= 0xff51afd7ed558ccdULL;
    x ^= x >> 33u; x *= 0xc4ceb9fe1a85ec53ULL;
    return x ^ (x >> 33u);
}

static id<MTLBuffer> q4_wrap_or_copy(id<MTLDevice> dev, const void *src, size_t nbytes, uint8_t *out_zc) {
    if (out_zc) *out_zc = 0u;
    if (!dev || !src || nbytes == 0u) return nil;
    const long psz_l = sysconf(_SC_PAGESIZE);
    const size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
    if ((((uintptr_t)src) & (psz - 1u)) == 0u && nbytes <= SIZE_MAX - (psz - 1u)) {
        const size_t aligned_len = (nbytes + psz - 1u) & ~(psz - 1u);
        id<MTLBuffer> zc = [dev newBufferWithBytesNoCopy:(void *)src length:aligned_len
                                                 options:MTLResourceStorageModeShared deallocator:nil];
        if (zc) { if (out_zc) *out_zc = 1u; return zc; }
    }
    return [dev newBufferWithBytes:src length:nbytes options:MTLResourceStorageModeShared];
}

static int q4_ext_rehash(kont_metal_qwen4_ext_t *ext, uint32_t new_cap) {
    kont_qwen4_wbuf_entry_t *nt = (kont_qwen4_wbuf_entry_t *)calloc(new_cap, sizeof(*nt));
    if (!nt) return 0;
    const uint32_t mask = new_cap - 1u;
    for (uint32_t i = 0u; i < ext->w_tab_cap; ++i) {
        if (!ext->w_tab[i].key) continue;
        uint32_t s = (uint32_t)(q4_ptr_hash(ext->w_tab[i].key) & mask);
        while (nt[s].key) s = (s + 1u) & mask;
        nt[s] = ext->w_tab[i];
    }
    free(ext->w_tab);
    ext->w_tab = nt;
    ext->w_tab_cap = new_cap;
    return 1;
}

static int q4_ext_insert_weight(kont_metal_qwen4_ext_t *ext, const void *key, size_t bytes, id<MTLBuffer> buf) {
    if (!ext || !key || bytes == 0u || !buf) return 0;
    if (ext->w_tab_cap == 0u && !q4_ext_rehash(ext, 256u)) return 0;
    if ((ext->w_buf_count + 1u) * 2u > ext->w_tab_cap && !q4_ext_rehash(ext, ext->w_tab_cap * 2u)) return 0;
    const uint32_t mask = ext->w_tab_cap - 1u;
    uint32_t s = (uint32_t)(q4_ptr_hash(key) & mask);
    while (ext->w_tab[s].key) {
        if (ext->w_tab[s].key == key) {
            if (bytes > ext->w_tab[s].bytes && ext->w_tab[s].buf_idx < ext->w_buf_count) {
                ext->w_bufs[ext->w_tab[s].buf_idx] = buf;
                ext->w_tab[s].bytes = bytes;
            }
            return 1;
        }
        s = (s + 1u) & mask;
    }
    if (ext->w_buf_count >= ext->w_buf_cap) {
        const uint32_t nc = ext->w_buf_cap ? (ext->w_buf_cap * 2u) : 128u;
        id<MTLBuffer> __strong *nb = (id<MTLBuffer> __strong *)calloc(nc, sizeof(id<MTLBuffer>));
        if (!nb) return 0;
        for (uint32_t i = 0u; i < ext->w_buf_count; ++i) { nb[i] = ext->w_bufs[i]; ext->w_bufs[i] = nil; }
        free(ext->w_bufs);
        ext->w_bufs = nb;
        ext->w_buf_cap = nc;
    }
    const uint32_t idx = ext->w_buf_count++;
    ext->w_bufs[idx] = buf;
    ext->w_tab[s] = (kont_qwen4_wbuf_entry_t){ key, bytes, idx };
    return 1;
}

static id<MTLBuffer> q4_ext_lookup_weight(kont_metal_qwen4_ext_t *ext, const void *key, size_t need_bytes) {
    if (!ext || !key || !ext->w_tab || ext->w_tab_cap == 0u) return nil;
    const uint32_t mask = ext->w_tab_cap - 1u;
    uint32_t s = (uint32_t)(q4_ptr_hash(key) & mask);
    for (uint32_t p = 0u; p < ext->w_tab_cap; ++p) {
        const kont_qwen4_wbuf_entry_t *e = &ext->w_tab[s];
        if (!e->key) return nil;
        if (e->key == key) {
            if (e->bytes >= need_bytes && e->buf_idx < ext->w_buf_count) {
                (void)__atomic_add_fetch(&ext->resident_buf_hits, 1ULL, __ATOMIC_RELAXED);
                return ext->w_bufs[e->buf_idx];
            }
            return nil;
        }
        s = (s + 1u) & mask;
    }
    return nil;
}

id<MTLBuffer> kont_metal_qwen4_ext_lookup_or_cache_weight(kont_metal_qwen4_ext_t *ext,
                                                          const void *ptr, size_t bytes) {
    if (!ext || !ptr || bytes == 0u) return nil;
    id<MTLBuffer> b = q4_ext_lookup_weight(ext, ptr, bytes);
    if (b) return b;
    b = q4_wrap_or_copy(ext->device, ptr, bytes, NULL);
    if (b) {
        (void)q4_ext_insert_weight(ext, ptr, bytes, b);
        (void)__atomic_add_fetch(&ext->per_step_buf_allocs, 1ULL, __ATOMIC_RELAXED);
    }
    return b;
}

static id<MTLBuffer> q4_ext_get_weight(kont_metal_qwen4_ext_t *ext, const void *ptr, size_t bytes) {
    return kont_metal_qwen4_ext_lookup_or_cache_weight(ext, ptr, bytes);
}

static id<MTLBuffer> q4_ext_ensure_scratch(kont_metal_qwen4_ext_t *ext, id<MTLBuffer> __strong *slot,
                                           size_t *cap, size_t need_bytes, int count_alloc) {
    if (!ext || !slot || !cap || need_bytes == 0u) return nil;
    if (*slot && *cap >= need_bytes) return *slot;
    size_t nc = (*cap > 0u) ? *cap : 256u;
    while (nc < need_bytes) { if (nc > (SIZE_MAX / 2u)) { nc = need_bytes; break; } nc *= 2u; }
    id<MTLBuffer> nb = [ext->device newBufferWithLength:nc options:MTLResourceStorageModeShared];
    if (!nb) return nil;
    *slot = nb;
    *cap = nc;
    if (count_alloc) (void)__atomic_add_fetch(&ext->per_step_buf_allocs, 1ULL, __ATOMIC_RELAXED);
    return nb;
}

static int q4_name_is_gpu_resident_weight(const char *name) {
    return name && (strstr(name, ".hc_attn_") || strstr(name, ".hc_moe_") ||
                    strstr(name, "hyper_connection_mixer.") || strstr(name, ".q_norm.weight") ||
                    strstr(name, ".k_norm.weight") || strstr(name, ".index_q_ln.weight") ||
                    strstr(name, ".index_k_ln.weight") || strstr(name, "mtp.") ||
                    strstr(name, ".linear_attn.") || strstr(name, ".shared_expert_gate.weight") ||
                    strstr(name, "_proj.weight") || strstr(name, ".proj.weight") ||
                    strstr(name, ".router.weight") || strstr(name, "lm_head.weight"));
}

static int32_t q4_visit_upload_cb(void *ctx, const char *name, float *data,
                                  uint32_t rank, const uint32_t shape[3]) {
    kont_metal_qwen4_ext_t *ext = (kont_metal_qwen4_ext_t *)ctx;
    if (!ext || !data || rank < 1u || rank > 3u || !q4_name_is_gpu_resident_weight(name)) return 1;
    const size_t n = (size_t)shape[0] * (rank >= 2u ? (size_t)shape[1] : 1u) * (rank >= 3u ? (size_t)shape[2] : 1u);
    if (n == 0u || n > (SIZE_MAX / sizeof(float))) return 0;
    const size_t bytes = n * sizeof(float);
    id<MTLBuffer> b = q4_wrap_or_copy(ext->device, data, bytes, NULL);
    return (b && q4_ext_insert_weight(ext, data, bytes, b)) ? 1 : 0;
}

kont_metal_qwen4_ext_t *kont_metal_qwen4_ext_create(id<MTLDevice> dev, kont_qwen4_model_t *qm) {
    if (!qm) return NULL;
    const kont_qwen4_metal_ctx_t *qctx = kont_qwen4_metal_get_ctx();
    const kont_qwen4_config_t *cfg = kont_qwen4_model_config(qm);
    if (!qctx || !cfg) return NULL;
    id<MTLDevice> use_dev = dev ? dev : qctx->device;
    if (!use_dev) return NULL;

    @autoreleasepool {
        kont_metal_qwen4_ext_t *ext = (kont_metal_qwen4_ext_t *)calloc(1u, sizeof(*ext));
        if (!ext) return NULL;
        ext->device = use_dev;
        if (!kont_qwen4_model_visit_weights(qm, q4_visit_upload_cb, ext)) {
            kont_metal_qwen4_ext_destroy(ext);
            return NULL;
        }
        const uint16_t *ple_bf16 = NULL;
        uint64_t ple_rows = 0ULL;
        if (cfg->ple_layer_id >= 0 && kont_qwen4_model_ple_backing(qm, &ple_bf16, &ple_rows) &&
            ple_bf16 && ple_rows > 0ULL && cfg->ple_head_dim > 0u) {
            const size_t rb = (size_t)cfg->ple_head_dim * sizeof(uint16_t);
            if (ple_rows > (uint64_t)(SIZE_MAX / rb)) { kont_metal_qwen4_ext_destroy(ext); return NULL; }
            const size_t pb = (size_t)ple_rows * rb;
            ext->buf_ple_table = q4_wrap_or_copy(ext->device, ple_bf16, pb, &ext->ple_zero_copy);
            if (!ext->buf_ple_table) { kont_metal_qwen4_ext_destroy(ext); return NULL; }
            ext->ple_ptr = ple_bf16;
            ext->ple_bytes = pb;
        }

        const uint32_t H = cfg->hidden_dim;
        uint32_t max_norm = (cfg->head_dim > H) ? cfg->head_dim : H;
        if (cfg->qsa_idx_dim > max_norm) max_norm = cfg->qsa_idx_dim;
        const uint32_t h4_elems = (4u * H > max_norm) ? (4u * H) : max_norm;
        const uint32_t idx_d = cfg->qsa_idx_dim ? cfg->qsa_idx_dim : 16u;
        const uint32_t idx_h = cfg->qsa_idx_heads ? cfg->qsa_idx_heads : 1u;
        const uint32_t b_blks = cfg->qsa_budget / KONT_QWEN4_QSA_COMPRESS_RATIO;
        const uint32_t init_G = (b_blks * 2u > 256u) ? (b_blks * 2u) : 256u;
        const uint32_t ple_hd = cfg->ple_head_dim ? cfg->ple_head_dim : 8u;

        ext->buf_alpha_4  = qwen4_buf_empty(ext->device, 4u * sizeof(float));
        ext->buf_ple_rows = qwen4_buf_empty(ext->device, (size_t)KONT_QWEN4_PLE_TOTAL_HEADS * sizeof(uint64_t));
        if (!ext->buf_alpha_4 || !ext->buf_ple_rows ||
            !q4_ext_ensure_scratch(ext, &ext->buf_h_4H, &ext->cap_h_4H, (size_t)h4_elems * sizeof(float), 0) ||
            !q4_ext_ensure_scratch(ext, &ext->buf_x_H, &ext->cap_x_H, (size_t)H * sizeof(float), 0) ||
            !q4_ext_ensure_scratch(ext, &ext->buf_y_H, &ext->cap_y_H, (size_t)max_norm * sizeof(float), 0) ||
            !q4_ext_ensure_scratch(ext, &ext->buf_k4, &ext->cap_k4, 4u * (size_t)idx_d * sizeof(float), 0) ||
            !q4_ext_ensure_scratch(ext, &ext->buf_kbars, &ext->cap_kbars, (size_t)init_G * idx_d * sizeof(float), 0) ||
            !q4_ext_ensure_scratch(ext, &ext->buf_q_idx, &ext->cap_q_idx, (size_t)idx_h * idx_d * sizeof(float), 0) ||
            !q4_ext_ensure_scratch(ext, &ext->buf_scores, &ext->cap_scores, (size_t)init_G * sizeof(float), 0) ||
            !q4_ext_ensure_scratch(ext, &ext->buf_ple_out, &ext->cap_ple_out,
                                   (size_t)KONT_QWEN4_PLE_TOTAL_HEADS * ple_hd * sizeof(float), 0)) {
            kont_metal_qwen4_ext_destroy(ext);
            return NULL;
        }
        kont_metal_qwen4_quant_init(ext, qm); kont_metal_qwen4_layer_init(ext, qm); kont_metal_qwen4_sess_init(ext, qm);
        kont_metal_qwen4_resident_mtp_attach(ext, qm);
        return ext;
    }
}

void kont_metal_qwen4_ext_destroy(kont_metal_qwen4_ext_t *ext) {
    if (!ext) return;
    @autoreleasepool {
        kont_metal_qwen4_resident_mtp_detach(ext);
        kont_metal_qwen4_sess_bind_buf(ext, NULL, 0u); kont_metal_qwen4_sess_destroy(ext);
        kont_metal_qwen4_layer_destroy(ext); kont_metal_qwen4_quant_destroy(ext);
        if (ext->w_bufs) {
            for (uint32_t i = 0u; i < ext->w_buf_count; ++i) ext->w_bufs[i] = nil;
            free(ext->w_bufs);
        }
        free(ext->w_tab);
        ext->buf_ple_table = nil; ext->buf_h_4H = nil; ext->buf_x_H = nil; ext->buf_y_H = nil;
        ext->buf_alpha_4 = nil; ext->buf_k4 = nil; ext->buf_kbars = nil; ext->buf_q_idx = nil;
        ext->buf_scores = nil; ext->buf_ple_rows = nil; ext->buf_ple_out = nil; ext->device = nil;
        free(ext);
    }
}

void kont_metal_qwen4_ext_stats(const kont_metal_qwen4_ext_t *ext, uint64_t *out_hits,
                                uint64_t *out_allocs, uint8_t *out_ple_zero_copy) {
    if (out_hits) *out_hits = ext ? __atomic_load_n(&ext->resident_buf_hits, __ATOMIC_RELAXED) : 0ULL;
    if (out_allocs) *out_allocs = ext ? __atomic_load_n(&ext->per_step_buf_allocs, __ATOMIC_RELAXED) : 0ULL;
    if (out_ple_zero_copy) *out_ple_zero_copy = ext ? ext->ple_zero_copy : 0u;
}

/* ---- 6 C4-Tile Metal GPU Accelerator Callbacks (Resident + Standalone) ---- */

static int32_t qwen4_metal_rmsnorm_zc_cb(const float *x, const float *w, float *out,
                                         uint32_t n_streams, uint32_t H, float eps) {
    if (!x || !out || n_streams == 0u || H == 0u) return 0;
    kont_metal_qwen4_ext_t *ext = t_active_q4_ext;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (ctx && ext && ext->device == ctx->device) {
            const size_t bytes = (size_t)n_streams * (size_t)H * sizeof(float);
            id<MTLBuffer> bx = q4_ext_ensure_scratch(ext, &ext->buf_h_4H, &ext->cap_h_4H, bytes, 1);
            id<MTLBuffer> bo = q4_ext_ensure_scratch(ext, &ext->buf_y_H, &ext->cap_y_H, bytes, 1);
            id<MTLBuffer> bw = w ? q4_ext_get_weight(ext, w, bytes) : bx;
            if (!bx || !bw || !bo) return 0;
            memcpy(bx.contents, x, bytes);
            kont_qwen4_rmsnorm_zc_params_t p = { 1u, n_streams, H, w ? 1u : 0u, eps, 0u, 0u, 0u };
            if (!qwen4_dispatch_3buf(ctx, ctx->pso_rmsnorm_zc, bx, bw, bo, &p, sizeof(p),
                                     MTLSizeMake(n_streams, 1, 1), MTLSizeMake(256, 1, 1))) return 0;
            memcpy(out, bo.contents, bytes);
            qwen4_cnt_inc(&g_qwen4_metal_counts.rmsnorm_zc);
            return 1;
        }
    }
    if (!kont_metal_qwen4_rmsnorm_zc_f32(x, w, out, n_streams, H, eps)) return 0;
    qwen4_cnt_inc(&g_qwen4_metal_counts.rmsnorm_zc);
    return 1;
}

static int32_t qwen4_metal_hc_pre_mix_cb(const float *h_4H, const float *hc_norm_w,
                                         const float *w_down, const float *w_up,
                                         const float *w_inject, uint32_t H,
                                         uint32_t lowrank, float eps,
                                         float *out_x_H, float *out_alpha_4) {
    if (!h_4H || !hc_norm_w || !w_down || !w_up || !out_x_H || H == 0u || lowrank == 0u || lowrank > 512u)
        return 0;
    kont_metal_qwen4_ext_t *ext = t_active_q4_ext;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (ctx && ext && ext->device == ctx->device) {
            const uint32_t has_inj = (w_inject && out_alpha_4) ? 1u : 0u;
            const size_t h_bytes = 4u * (size_t)H * sizeof(float), x_bytes = (size_t)H * sizeof(float);
            id<MTLBuffer> bh  = q4_ext_ensure_scratch(ext, &ext->buf_h_4H, &ext->cap_h_4H, h_bytes, 1);
            id<MTLBuffer> bx  = q4_ext_ensure_scratch(ext, &ext->buf_x_H, &ext->cap_x_H, x_bytes, 1);
            id<MTLBuffer> bnw = q4_ext_get_weight(ext, hc_norm_w, h_bytes);
            id<MTLBuffer> bwd = q4_ext_get_weight(ext, w_down, (size_t)lowrank * h_bytes);
            id<MTLBuffer> bwu = q4_ext_get_weight(ext, w_up, (size_t)lowrank * h_bytes);
            id<MTLBuffer> bwi = has_inj ? q4_ext_get_weight(ext, w_inject, 4u * h_bytes) : bh;
            id<MTLBuffer> ba  = has_inj ? ext->buf_alpha_4 : bx;
            if (!bh || !bnw || !bwd || !bwu || !bwi || !bx || !ba) return 0;
            memcpy(bh.contents, h_4H, h_bytes);
            kont_qwen4_hc_pre_mix_params_t p = { 1u, H, lowrank, has_inj, eps, 0u, 0u, 0u };
            id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
            if (!cb || !enc) return 0;
            qwen4_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, bnw, bwd, bwu, bwi, bx, ba, &p);
            [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted) return 0;
            memcpy(out_x_H, bx.contents, x_bytes);
            if (has_inj) memcpy(out_alpha_4, ba.contents, 4u * sizeof(float));
            qwen4_cnt_inc(&g_qwen4_metal_counts.hc_pre_mix);
            return 1;
        }
    }
    if (!kont_metal_qwen4_hc_pre_mix_f32(h_4H, hc_norm_w, w_down, w_up, w_inject,
                                         H, lowrank, eps, out_x_H, out_alpha_4)) return 0;
    qwen4_cnt_inc(&g_qwen4_metal_counts.hc_pre_mix);
    return 1;
}

static int32_t qwen4_metal_hc_post_inject_cb(float *h_4H, const float *y_H,
                                             const float *alpha_4, uint32_t H) {
    if (!h_4H || !y_H || !alpha_4 || H == 0u) return 0;
    kont_metal_qwen4_ext_t *ext = t_active_q4_ext;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (ctx && ext && ext->device == ctx->device) {
            const uint32_t CH = 4u * H;
            const size_t h_bytes = (size_t)CH * sizeof(float), y_bytes = (size_t)H * sizeof(float);
            id<MTLBuffer> bh = q4_ext_ensure_scratch(ext, &ext->buf_h_4H, &ext->cap_h_4H, h_bytes, 1);
            id<MTLBuffer> by = q4_ext_ensure_scratch(ext, &ext->buf_y_H, &ext->cap_y_H, y_bytes, 1);
            id<MTLBuffer> ba = ext->buf_alpha_4;
            if (!bh || !by || !ba) return 0;
            memcpy(bh.contents, h_4H, h_bytes);
            memcpy(by.contents, y_H, y_bytes);
            memcpy(ba.contents, alpha_4, 4u * sizeof(float));
            kont_qwen4_hc_post_inject_params_t p = { 1u, H, 0u, 0u };
            if (!qwen4_dispatch_3buf(ctx, ctx->pso_hc_post_inject, bh, by, ba, &p, sizeof(p),
                                     MTLSizeMake((CH + 255u) / 256u, 1, 1), MTLSizeMake(256, 1, 1))) return 0;
            memcpy(h_4H, bh.contents, h_bytes);
            qwen4_cnt_inc(&g_qwen4_metal_counts.hc_post_inject);
            return 1;
        }
    }
    if (!kont_metal_qwen4_hc_post_inject_f32(h_4H, y_H, alpha_4, H)) return 0;
    qwen4_cnt_inc(&g_qwen4_metal_counts.hc_post_inject);
    return 1;
}

static int32_t qwen4_metal_qsa_compress_single(const float *k_4xD, const float *k_ln_w,
                                               uint32_t D, uint32_t rotary_dim,
                                               uint32_t block_start_pos, float rope_theta,
                                               float eps, float *out_k_bar_D) {
    if (!k_4xD || !out_k_bar_D || D == 0u || (block_start_pos % KONT_QWEN4_QSA_COMPRESS_RATIO) != 0u)
        return 0;
    kont_metal_qwen4_ext_t *ext = t_active_q4_ext;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx) return 0;
        const size_t k_bytes = 4u * (size_t)D * sizeof(float), d_bytes = (size_t)D * sizeof(float);
        id<MTLBuffer> bk = nil, bw = nil, bo = nil;
        if (ext && ext->device == ctx->device) {
            bk = q4_ext_ensure_scratch(ext, &ext->buf_k4, &ext->cap_k4, k_bytes, 1);
            bo = q4_ext_ensure_scratch(ext, &ext->buf_kbars, &ext->cap_kbars, d_bytes, 1);
            bw = k_ln_w ? q4_ext_get_weight(ext, k_ln_w, d_bytes) : bk;
            if (!bk || !bw || !bo) return 0;
            memcpy(bk.contents, k_4xD, k_bytes);
        } else {
            bk = qwen4_buf_from(ctx->device, k_4xD, k_bytes);
            bw = k_ln_w ? qwen4_buf_from(ctx->device, k_ln_w, d_bytes) : bk;
            bo = qwen4_buf_empty(ctx->device, d_bytes);
            if (!bk || !bw || !bo) return 0;
        }
        kont_qwen4_qsa_compress_params_t p = {
            1u, D, rotary_dim, block_start_pos / KONT_QWEN4_QSA_COMPRESS_RATIO,
            k_ln_w ? 1u : 0u, rope_theta, eps, 0u
        };
        if (!qwen4_dispatch_3buf(ctx, ctx->pso_qsa_compress, bk, bw, bo, &p, sizeof(p),
                                 MTLSizeMake(1, 1, 1), MTLSizeMake(256, 1, 1))) return 0;
        memcpy(out_k_bar_D, bo.contents, d_bytes);
        qwen4_cnt_inc(&g_qwen4_metal_counts.qsa_compress);
        return 1;
    }
}

static int32_t qwen4_metal_qsa_score_blocks(const float *q_idx_HxD, const float *k_bars_GxD,
                                            uint32_t n_q_heads, uint32_t D, uint32_t G,
                                            float *out_scores_G) {
    if (!q_idx_HxD || !k_bars_GxD || !out_scores_G || n_q_heads == 0u || D == 0u || G == 0u) return 0;
    kont_metal_qwen4_ext_t *ext = t_active_q4_ext;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx) return 0;
        const size_t q_bytes = (size_t)n_q_heads * (size_t)D * sizeof(float);
        const size_t k_bytes = (size_t)G * (size_t)D * sizeof(float), s_bytes = (size_t)G * sizeof(float);
        id<MTLBuffer> bq = nil, bk = nil, bs = nil;
        if (ext && ext->device == ctx->device) {
            bq = q4_ext_ensure_scratch(ext, &ext->buf_q_idx, &ext->cap_q_idx, q_bytes, 1);
            bk = q4_ext_ensure_scratch(ext, &ext->buf_kbars, &ext->cap_kbars, k_bytes, 1);
            bs = q4_ext_ensure_scratch(ext, &ext->buf_scores, &ext->cap_scores, s_bytes, 1);
            if (!bq || !bk || !bs) return 0;
            memcpy(bq.contents, q_idx_HxD, q_bytes);
            memcpy(bk.contents, k_bars_GxD, k_bytes);
        } else {
            bq = qwen4_buf_from(ctx->device, q_idx_HxD, q_bytes);
            bk = qwen4_buf_from(ctx->device, k_bars_GxD, k_bytes);
            bs = qwen4_buf_empty(ctx->device, s_bytes);
            if (!bq || !bk || !bs) return 0;
        }
        kont_qwen4_qsa_score_params_t p = { G, n_q_heads, D, 0u };
        if (!qwen4_dispatch_3buf(ctx, ctx->pso_qsa_score, bq, bk, bs, &p, sizeof(p),
                                 MTLSizeMake((G + 3u) / 4u, 1, 1), MTLSizeMake(128, 1, 1))) return 0;
        memcpy(out_scores_G, bs.contents, s_bytes);
        qwen4_cnt_inc(&g_qwen4_metal_counts.qsa_score);
        return 1;
    }
}

static int32_t qwen4_metal_ple_gather_cb(const uint16_t *table_bf16, uint64_t n_rows,
                                         uint32_t head_dim, const uint64_t *row_idx_16,
                                         float *out_f32) {
    if (!table_bf16 || !row_idx_16 || !out_f32 || n_rows == 0ULL || head_dim == 0u) return 0;
    kont_metal_qwen4_ext_t *ext = t_active_q4_ext;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (ctx && ext && ext->device == ctx->device) {
            const uint32_t nh = KONT_QWEN4_PLE_TOTAL_HEADS;
            const size_t rb = (size_t)head_dim * sizeof(uint16_t);
            if (n_rows > (uint64_t)(SIZE_MAX / rb)) return 0;
            const size_t tbl_bytes = (size_t)n_rows * rb;
            const size_t out_bytes = (size_t)nh * (size_t)head_dim * sizeof(float);
            id<MTLBuffer> bi = ext->buf_ple_rows;
            id<MTLBuffer> bo = q4_ext_ensure_scratch(ext, &ext->buf_ple_out, &ext->cap_ple_out, out_bytes, 1);
            id<MTLBuffer> bt = nil;
            if (table_bf16 == ext->ple_ptr && ext->buf_ple_table && tbl_bytes <= ext->ple_bytes) {
                bt = ext->buf_ple_table;
                (void)__atomic_add_fetch(&ext->resident_buf_hits, 1ULL, __ATOMIC_RELAXED);
            } else {
                bt = qwen4_buf_from(ext->device, table_bf16, tbl_bytes);
                if (bt) (void)__atomic_add_fetch(&ext->per_step_buf_allocs, 1ULL, __ATOMIC_RELAXED);
            }
            if (!bi || !bt || !bo) return 0;
            memcpy(bi.contents, row_idx_16, (size_t)nh * sizeof(uint64_t));
            kont_qwen4_ple_gather_params_t p = { n_rows, 1u, nh, head_dim, 0u };
            if (!qwen4_dispatch_3buf(ctx, ctx->pso_ple_gather, bi, bt, bo, &p, sizeof(p),
                                     MTLSizeMake((head_dim + 63u) / 64u, nh, 1), MTLSizeMake(64, 1, 1))) return 0;
            memcpy(out_f32, bo.contents, out_bytes);
            qwen4_cnt_inc(&g_qwen4_metal_counts.ple_gather);
            return 1;
        }
    }
    if (!kont_metal_qwen4_ple_gather_bf16_f32(table_bf16, n_rows, head_dim, row_idx_16, out_f32)) return 0;
    qwen4_cnt_inc(&g_qwen4_metal_counts.ple_gather);
    return 1;
}

static int32_t qwen4_metal_quant_matvec_cb(const kont_qwen4_quant_mat_t *qmat, const float *f32_w, uint32_t row_off, const float *x, float *out, uint32_t N, uint32_t K) {
    return kont_metal_qwen4_quant_matvec_exec(t_active_q4_ext, qmat, f32_w, row_off, x, out, N, K);
}
static int32_t qwen4_metal_moe_routed_cb(const kont_qwen4_quant_mat_t *qg, const float *fg, const kont_qwen4_quant_mat_t *qu, const float *fu, const kont_qwen4_quant_mat_t *qd, const float *fd, const float *x, const uint32_t *ids, const float *w, uint32_t E, uint32_t k, uint32_t H, uint32_t F, float *o) {
    return kont_metal_qwen4_moe_routed_exec(t_active_q4_ext, qg, fg, qu, fu, qd, fd, x, ids, w, E, k, H, F, o);
}
static int32_t qwen4_metal_gdn_layer_cb(const kont_qwen4_gdn_desc_t *d, float *S, float *c, const float *x, float *o) { return kont_metal_qwen4_gdn_layer_exec(t_active_q4_ext, d, S, c, x, o); }
static int32_t qwen4_metal_qsa_attn_cb(const float *qg, const float *kc, const float *vc, const uint32_t *sel, uint32_t n_sel, uint32_t vlen, uint32_t nq, uint32_t nkv, uint32_t hd, const kont_qwen4_quant_mat_t *q_o, const float *w_o, uint32_t H, float *o) {
    return kont_metal_qwen4_qsa_sparse_attn_exec(t_active_q4_ext, qg, kc, vc, sel, n_sel, vlen, nq, nkv, hd, q_o, w_o, H, o);
}
static int32_t qwen4_metal_moe_full_cb(const kont_qwen4_moe_desc_t *d, const float *x, float *o) { return kont_metal_qwen4_moe_full_exec(t_active_q4_ext, d, x, o); }
static void qwen4_metal_bind_sess_cb(void *base, size_t bytes) { kont_metal_qwen4_sess_bind_buf(t_active_q4_ext, base, bytes); }
static inline int32_t qwen4_note_fused_hc(int32_t r) {
    if (r == 1) { qwen4_cnt_inc(&g_qwen4_metal_counts.hc_pre_mix); qwen4_cnt_inc(&g_qwen4_metal_counts.hc_post_inject); }
    return r;
}
static int32_t qwen4_metal_gdn_moe_layer_cb(const kont_qwen4_hc_desc_t *ah, const kont_qwen4_gdn_desc_t *g, const kont_qwen4_hc_desc_t *mh, const kont_qwen4_moe_desc_t *m, float *S, float *c, float *h, uint32_t H, uint32_t lr, float eps) {
    return qwen4_note_fused_hc(kont_metal_qwen4_gdn_moe_full_layer_exec(t_active_q4_ext, ah, g, mh, m, S, c, h, H, lr, eps));
}
static int32_t qwen4_metal_gdn_run_cb(const kont_qwen4_gdn_moe_layer_item_t *it, uint32_t n, float *h, uint32_t H, uint32_t lr, float eps) { return qwen4_note_fused_hc(kont_metal_qwen4_gdn_moe_layer_run_exec(t_active_q4_ext, it, n, h, H, lr, eps)); }
static int32_t qwen4_metal_qsa_prep_cb(const kont_qwen4_qsa_prep_desc_t *d, const float *x, float *qg, float *kc, float *vc, float *iq, float *kt) { return kont_metal_qwen4_qsa_prep_exec(t_active_q4_ext, d, x, qg, kc, vc, iq, kt); }
static int32_t qwen4_metal_qsa_post_moe_cb(const kont_qwen4_qsa_post_moe_desc_t *d, float *h) { return qwen4_note_fused_hc(kont_metal_qwen4_qsa_post_moe_exec(t_active_q4_ext, d, h)); }

static const kont_qwen4_accel_ops_t k_q4_metal_ops = {
    .rmsnorm_zc         = qwen4_metal_rmsnorm_zc_cb,
    .hc_pre_mix         = qwen4_metal_hc_pre_mix_cb,
    .hc_post_inject     = qwen4_metal_hc_post_inject_cb,
    .qsa_compress_block = qwen4_metal_qsa_compress_single,
    .qsa_score_blocks   = qwen4_metal_qsa_score_blocks,
    .ple_gather_bf16    = qwen4_metal_ple_gather_cb,
    .quant_matvec_slice = qwen4_metal_quant_matvec_cb,
    .moe_routed_experts = qwen4_metal_moe_routed_cb,
    .gdn_layer_fused    = qwen4_metal_gdn_layer_cb,
    .qsa_sparse_attn    = qwen4_metal_qsa_attn_cb,
    .moe_full_fused     = qwen4_metal_moe_full_cb,
    .bind_session_state = qwen4_metal_bind_sess_cb,
    .gdn_moe_full_layer = qwen4_metal_gdn_moe_layer_cb,
    .gdn_moe_layer_run  = qwen4_metal_gdn_run_cb,
    .qsa_prep_fused     = qwen4_metal_qsa_prep_cb,
    .qsa_post_moe_fused = qwen4_metal_qsa_post_moe_cb,
};

const kont_qwen4_accel_ops_t *kont_metal_qwen4_get_ops(void) { return &k_q4_metal_ops; }
kont_metal_qwen4_ext_t *kont_metal_qwen4_get_active_ext(void) { return t_active_q4_ext; }
void kont_metal_qwen4_set_active_ext(kont_metal_qwen4_ext_t *ext) { t_active_q4_ext = ext; }

int32_t kont_qwen4_forward_step_metal_f32(kont_qwen4_model_t *model, kont_qwen4_session_t *sess,
                                          int32_t token_id, float *out_hidden_H, float *out_logits_V) {
    if (!kont_qwen4_metal_get_ctx()) return -1;
    return kont_qwen4_forward_step_accel_f32(model, sess, token_id, &k_q4_metal_ops, out_hidden_H, out_logits_V);
}
int32_t kont_metal_qwen4_forward_step_with_ext(kont_metal_qwen4_ext_t *ext, kont_qwen4_model_t *m,
                                               kont_qwen4_session_t *s, int32_t tok, float *hid, float *logits) {
    kont_metal_qwen4_ext_t *prev = t_active_q4_ext; t_active_q4_ext = ext;
    const int32_t r = kont_qwen4_forward_step_metal_f32(m, s, tok, hid, logits);
    t_active_q4_ext = prev; return r;
}

/* ---- Direct Main-Engine Metal Slot Submission for `qwen4_moe` ---- */

kont_exec_ticket_t kont_metal_qwen4_submit_slot(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                                kont_metal_cmd_slot_t *slot, int32_t slot_id,
                                                kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                                kont_exec_ticket_t ticket, KontMetalFence *fence,
                                                id<MTLCommandBuffer> cb, int32_t deterministic_gemm,
                                                int eff_logits) {
    (void)rt;
    (void)deterministic_gemm;
    static const kont_exec_ticket_t bad_ticket = { .backend_id = (int32_t)KONT_BACKEND_METAL, .slot_id = -1 };
    if (!mc || !mc->model || !mc->model->qwen4_model || !mc->qwen4_ext ||
        !slot || !plan || !bc || !fence || !cb) return bad_ticket;

    const kont_model_t *m = mc->model;
    const uint32_t B = bc->cur_batch, H = m->hidden_dim, V = m->vocab_size;
    bc->last_layer_op_count       = mc->spec.layer_op_count;
    bc->last_spec_topology_digest = mc->spec.topology_digest_fnv64;

    if (eff_logits == 2 && slot->logits_row_map) {
        for (uint32_t b = 0u; b < B && b < mc->max_batch; ++b) slot->logits_row_map[b] = -1;
        for (uint32_t k = 0u; k < slot->sel_count; ++k) {
            const uint32_t sb = slot->sel_src_rows[k];
            if (sb < B && sb < mc->max_batch) slot->logits_row_map[sb] = (int32_t)k;
        }
    }

    int32_t *slot_out_toks = (int32_t *)slot->buf_out_tokens.contents;
    float   *slot_logits   = eff_logits ? (float *)slot->buf_logits.contents : NULL;
    if (!slot_out_toks || (eff_logits && !slot_logits)) return bad_ticket;

    kont_metal_qwen4_ext_t *prev_ext = t_active_q4_ext;
    t_active_q4_ext = mc->qwen4_ext;
    int ok = 1;
    for (uint32_t b = 0u; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        const uint32_t pos = bc->positions[b];
        if (!seq || pos >= mc->max_seq_len) { ok = 0; break; }
        if (!seq->qwen4_sess && !(seq->qwen4_sess = kont_qwen4_session_create(m->qwen4_model, mc->max_seq_len))) {
            ok = 0; break;
        }
        if (pos < kont_qwen4_session_pos(seq->qwen4_sess) &&
            !kont_qwen4_session_rewind_pos(seq->qwen4_sess, pos)) { ok = 0; break; }

        int32_t row_idx = -1;
        if (eff_logits == 1) row_idx = (int32_t)b;
        else if (eff_logits == 2 && slot->logits_row_map && b < mc->max_batch) row_idx = slot->logits_row_map[b];
        const int want_row = (row_idx >= 0);
        float *logits_out = want_row ? (slot_logits + (size_t)row_idx * (size_t)V) : NULL;
        float *hidden_out = bc->X ? (bc->X + (size_t)b * (size_t)H) : NULL;

        if (kont_qwen4_forward_step_accel_f32(m->qwen4_model, seq->qwen4_sess, bc->in_tokens[b],
                                              &k_q4_metal_ops, hidden_out, logits_out) < 0) {
            ok = 0; break;
        }
        if (want_row) {
            const int32_t out_tok = kont_bitset_apply_and_argmax_f32(bc->masks ? bc->masks[b] : NULL, logits_out, V);
            slot_out_toks[row_idx] = out_tok;
            if (bc->out_tokens) bc->out_tokens[b] = out_tok;
        } else {
            if (eff_logits == 0) slot_out_toks[b] = 0;
            if (bc->out_tokens) bc->out_tokens[b] = (eff_logits == 2) ? -1 : 0;
        }
    }
    t_active_q4_ext = prev_ext;
    if (!ok) return bad_ticket;

    if (mc->shared_event && mc->event_listener) {
        [cb encodeSignalEvent:mc->shared_event value:ticket.submit_epoch];
        [mc->shared_event notifyListener:mc->event_listener atValue:ticket.submit_epoch
                                   block:^(id<MTLSharedEvent> ev, uint64_t val) {
            (void)ev; (void)val; [fence signalDoneOnce];
        }];
    }
    [cb addCompletedHandler:^(id<MTLCommandBuffer> completedCb) {
        (void)completedCb; [fence signalDoneOnce];
    }];

    kont_exec_plan_retain(plan);
    slot->pinned_plan = plan; slot->cb = cb; slot->fence = fence;
    slot->batch_len = (int32_t)B; slot->compute_logits = eff_logits; slot->logits_batch = (eff_logits == 2) ? B : 0u;
    slot->looped_stage_mode = 0u; slot->retiring = 0; slot->in_flight = 1;
    mc->submitted_epoch = ticket.submit_epoch;
    if (eff_logits) mc->last_logits_slot = slot_id;
    [cb commit];
    return ticket;
}

/* ---- Live Full Multi-Layer Metal Parity, Resident Cache & COW Verifier ---- */

static int qwen4_full_check_tol(const char *tag, uint32_t step,
                                const float *got, const float *ref, size_t n, float tol) {
    float md = 0.0f;
    for (size_t i = 0u; i < n; ++i) {
        if (!isfinite(got[i]) || !isfinite(ref[i])) {
            fprintf(stderr, "[qwen4_metal_full] %s step=%u non-finite at %zu\n", tag, step, i);
            return 0;
        }
        const float d = fabsf(got[i] - ref[i]);
        if (d > md) md = d;
    }
    if (md > tol) {
        fprintf(stderr, "[qwen4_metal_full] %s step=%u max_diff=%g > tol=%g\n", tag, step, (double)md, (double)tol);
        return 0;
    }
    return 1;
}

int32_t kont_verify_qwen4_moe_full_metal_0ulp(void) {
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx) return 0;

        /* 4L = 3 GDN + 1 QSA, 4-stream HC, layers.1 PLE, Sparse MoE, 1L MTP. */
        const kont_qwen4_config_t cfg = {
            4u, 64u, KONT_QWEN4_HC_COUNT, 16u, 1, 8u, KONT_QWEN4_PLE_DEFAULT_SEED,
            4u, 2u, 16u, 8u, KONT_QWEN4_QSA_COMPRESS_RATIO, 2u, 16u, 16u, 1u, 1u,
            2u, 4u, 16u, 4u, 8u, 2u, 32u, 32u, 64u, 63LL, 1e-6f, 1e7f, 1u, { 0u, 0u, 0u, 1u }
        };
        kont_qwen4_model_t *m = kont_qwen4_model_create_synthetic(&cfg, 0x3D4C0073ULL);
        if (!m) return 0;
        kont_metal_qwen4_ext_t *ext = kont_metal_qwen4_ext_create(ctx->device, m);
        kont_qwen4_session_t *sess_cpu  = kont_qwen4_session_create(m, 32u);
        kont_qwen4_session_t *sess_gpu1 = kont_qwen4_session_create(m, 32u);
        kont_qwen4_session_t *sess_gpu2 = kont_qwen4_session_create(m, 32u);
        if (!ext || !sess_cpu || !sess_gpu1 || !sess_gpu2) {
            kont_metal_qwen4_ext_destroy(ext); kont_qwen4_session_destroy(sess_cpu);
            kont_qwen4_session_destroy(sess_gpu1); kont_qwen4_session_destroy(sess_gpu2);
            kont_qwen4_model_destroy(m);
            return 0;
        }

        kont_metal_qwen4_ext_t *prev_ext = t_active_q4_ext;
        t_active_q4_ext = ext;
        const qwen4_metal_counts_t c0 = qwen4_cnt_snapshot();
        float h_cpu[64], h_g1[64], h_g2[64], l_cpu[64], l_g1[64], l_g2[64];
        int32_t last_gpu_tok = 0;
        int ok = 1;

        /* 20 decode steps -> valid_len up to 20 > qsa_budget=16 triggers real
         * sparse QSA block compression + GPU `qsa_index_score` selection. */
        for (uint32_t t = 0u; t < 20u && ok; ++t) {
            const int32_t tok = (int32_t)((t * 7u + 5u) % 63u);
            const int32_t tc  = kont_qwen4_forward_step_f32(m, sess_cpu, tok, h_cpu, l_cpu);
            const int32_t tg1 = kont_qwen4_forward_step_metal_f32(m, sess_gpu1, tok, h_g1, l_g1);
            const int32_t tg2 = kont_qwen4_forward_step_metal_f32(m, sess_gpu2, tok, h_g2, l_g2);
            if (tc < 0 || tg1 != tc || tg2 != tc ||
                !qwen4_full_check_tol("hidden", t, h_g1, h_cpu, 64u, 1e-4f) ||
                !qwen4_full_check_tol("logits", t, l_g1, l_cpu, 64u, 1e-4f) ||
                memcmp(h_g1, h_g2, sizeof(h_g1)) != 0 || memcmp(l_g1, l_g2, sizeof(l_g1)) != 0) {
                fprintf(stderr, "[qwen4_metal_full] step=%u parity/0ulp fail cpu=%d g1=%d g2=%d\n", t, tc, tg1, tg2);
                ok = 0;
            }
            last_gpu_tok = tg1;
        }

        /* Prove resident GPU buffer hits > 0, quantized GEMV + fused MoE dispatches > 0,
         * and steady-state per-step allocs == 0. */
        if (ok) {
            uint64_t hits = 0ULL, allocs = 0ULL, qmv = 0ULL, moe_f = 0ULL, gdn_f = 0ULL, qsa_f = 0ULL, moe_ff = 0ULL;
            kont_metal_qwen4_ext_stats(ext, &hits, &allocs, NULL);
            kont_metal_qwen4_ext_quant_stats(ext, &qmv, &moe_f, NULL);
            kont_metal_qwen4_ext_layer_stats(ext, &gdn_f, &qsa_f, &moe_ff);
            if (hits == 0ULL || allocs != 0ULL || qmv == 0ULL || moe_f == 0ULL || !gdn_f || !qsa_f || !moe_ff) {
                fprintf(stderr, "[qwen4_metal_full] cache/fuse fail: hits=%llu allocs=%llu qmv=%llu moe=%llu gdn=%llu qsa=%llu mff=%llu\n",
                        (unsigned long long)hits, (unsigned long long)allocs, (unsigned long long)qmv,
                        (unsigned long long)moe_f, (unsigned long long)gdn_f, (unsigned long long)qsa_f, (unsigned long long)moe_ff);
                ok = 0;
            }
        }

        /* Prove page-aligned zero-copy `newBufferWithBytesNoCopy` PLE wrap on Apple Silicon. */
        if (ok) {
            const long psz_l = sysconf(_SC_PAGESIZE);
            const size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
            void *aligned_ple = NULL;
            if (posix_memalign(&aligned_ple, psz, psz) == 0 && aligned_ple) {
                memset(aligned_ple, 0, psz);
                uint8_t is_zc = 0u;
                id<MTLBuffer> zc_buf = q4_wrap_or_copy(ctx->device, aligned_ple, psz, &is_zc);
                if (!zc_buf || !is_zc) { fprintf(stderr, "[qwen4_metal_full] zero-copy PLE wrap failed\n"); ok = 0; }
                zc_buf = nil;
                free(aligned_ple);
            } else ok = 0;
        }

        /* Verify 1L MTP drafting + PLE lookahead prefetch over Metal hidden state. */
        if (ok) {
            int32_t mtp_draft[4];
            uint32_t mtp_pref = 0u;
            if (kont_qwen4_mtp_draft_metal_with_ple_prefetch(m, sess_gpu1, h_g1, last_gpu_tok, 4u, mtp_draft, &mtp_pref) != 4 ||
                mtp_pref == 0u || kont_qwen4_session_pos(sess_gpu1) != 20u) {
                fprintf(stderr, "[qwen4_metal_full] 1L MTP draft + PLE prefetch check failed\n");
                ok = 0;
            }
        }

        /* Prove ALL 6 C4-Tile Metal GPU kernels executed live on Apple Silicon. */
        if (ok) {
            const qwen4_metal_counts_t c1 = qwen4_cnt_snapshot();
            if (c1.rmsnorm_zc <= c0.rmsnorm_zc || c1.hc_pre_mix <= c0.hc_pre_mix ||
                c1.hc_post_inject <= c0.hc_post_inject || c1.qsa_compress <= c0.qsa_compress ||
                c1.qsa_score <= c0.qsa_score || c1.ple_gather <= c0.ple_gather) {
                fprintf(stderr, "[qwen4_metal_full] missing GPU kernel dispatch\n");
                ok = 0;
            }
        }

        /* O(1) COW clone -> advance 4 steps -> rewind -> replay 4 steps: 0-ULP identical. */
        if (ok) {
            kont_qwen4_session_t *snap = kont_qwen4_session_clone(sess_gpu1);
            int32_t ta[4], tb[4];
            float ha[4][64], hb[4][64], la[4][64], lb[4][64];
            if (!snap) ok = 0;
            else {
                for (uint32_t k = 0u; k < 4u && ok; ++k) {
                    const int32_t tok = (int32_t)(((20u + k) * 11u + 3u) % 63u);
                    if ((ta[k] = kont_qwen4_forward_step_metal_f32(m, sess_gpu1, tok, ha[k], la[k])) < 0) ok = 0;
                }
                if (ok && (!kont_qwen4_session_rewind(sess_gpu1, snap) || kont_qwen4_session_pos(sess_gpu1) != 20u)) ok = 0;
                for (uint32_t k = 0u; k < 4u && ok; ++k) {
                    const int32_t tok = (int32_t)(((20u + k) * 11u + 3u) % 63u);
                    tb[k] = kont_qwen4_forward_step_metal_f32(m, sess_gpu1, tok, hb[k], lb[k]);
                    if (tb[k] != ta[k] || memcmp(hb[k], ha[k], sizeof(ha[k])) || memcmp(lb[k], la[k], sizeof(la[k]))) {
                        fprintf(stderr, "[qwen4_metal_full] COW rewind replay step=%u 0-ULP FAIL\n", k);
                        ok = 0;
                    }
                }
                kont_qwen4_session_destroy(snap);
            }
        }

        if (ok) {
            uint64_t allocs = 0ULL;
            kont_metal_qwen4_ext_stats(ext, NULL, &allocs, NULL);
            if (allocs != 0ULL) { fprintf(stderr, "[qwen4_metal_full] post-rewind allocs=%llu != 0\n", (unsigned long long)allocs); ok = 0; }
        }
        t_active_q4_ext = prev_ext;
        kont_metal_qwen4_ext_destroy(ext); kont_qwen4_session_destroy(sess_cpu);
        kont_qwen4_session_destroy(sess_gpu1); kont_qwen4_session_destroy(sess_gpu2);
        kont_qwen4_model_destroy(m);
        if (ok && !kont_metal_qwen4_verify_gguf_zerocopy_and_layer_fuse()) ok = 0;
        if (ok && !kont_metal_qwen4_verify_sess_zerocopy_and_full_layer()) ok = 0;
        if (ok && !kont_metal_qwen4_verify_phase9_qsa_and_resident_mtp()) ok = 0;
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
