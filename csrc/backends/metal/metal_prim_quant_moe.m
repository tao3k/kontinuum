/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-blind Apple Silicon Metal Quantized Linear GEMV, GPU-Resident Weight
 * Hash Table, Zero-Copy Whole-File GGUF `mmap` & Page-Aligned Session `NoCopy`
 * State Binding, and Single-Encoder GDN / QSA / Routed+Shared MoE Primitives.
 *
 * Consumes ONLY single-source C4-Tile certified PSOs (`fastMathEnabled = NO`,
 * zero hand-written shaders, zero env lookups).
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "kont_qwen4_engine.h"
#include "metal_prim_internal.h"

static size_t prim_max_sz(size_t a, size_t b) { return (a > b) ? a : b; }

typedef struct { id<MTLBuffer> buf; uint64_t off; uint32_t dtype, stride; } prim_wref_t;

/* =========================================================================
 * 1. GPU-Resident Weight Hash Table, Zero-Copy Wrap & Scratch Allocator
 * ========================================================================= */

static inline uint64_t prim_ptr_hash(const void *p) {
    uint64_t x = (uint64_t)(uintptr_t)p;
    x ^= x >> 33u; x *= 0xff51afd7ed558ccdULL;
    x ^= x >> 33u; x *= 0xc4ceb9fe1a85ec53ULL;
    return x ^ (x >> 33u);
}

id<MTLBuffer> kont_metal_prim_wrap_or_copy(id<MTLDevice> dev, const void *src,
                                           size_t nbytes, uint8_t *out_zc) {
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

static int prim_exec_rehash(kont_metal_prim_exec_t *ex, uint32_t new_cap) {
    kont_prim_wbuf_entry_t *nt = (kont_prim_wbuf_entry_t *)calloc(new_cap, sizeof(*nt));
    if (!nt) return 0;
    const uint32_t mask = new_cap - 1u;
    for (uint32_t i = 0u; i < ex->w_tab_cap; ++i) {
        if (!ex->w_tab[i].key) continue;
        uint32_t s = (uint32_t)(prim_ptr_hash(ex->w_tab[i].key) & mask);
        while (nt[s].key) s = (s + 1u) & mask;
        nt[s] = ex->w_tab[i];
    }
    free(ex->w_tab);
    ex->w_tab = nt;
    ex->w_tab_cap = new_cap;
    return 1;
}

int kont_metal_prim_insert_weight(kont_metal_prim_exec_t *ex, const void *key, size_t bytes, id<MTLBuffer> buf) {
    if (!ex || !key || bytes == 0u || !buf) return 0;
    if (ex->w_tab_cap == 0u && !prim_exec_rehash(ex, 256u)) return 0;
    if ((ex->w_buf_count + 1u) * 2u > ex->w_tab_cap && !prim_exec_rehash(ex, ex->w_tab_cap * 2u)) return 0;
    const uint32_t mask = ex->w_tab_cap - 1u;
    uint32_t s = (uint32_t)(prim_ptr_hash(key) & mask);
    while (ex->w_tab[s].key) {
        if (ex->w_tab[s].key == key) {
            if (bytes > ex->w_tab[s].bytes && ex->w_tab[s].buf_idx < ex->w_buf_count) {
                ex->w_bufs[ex->w_tab[s].buf_idx] = buf;
                ex->w_tab[s].bytes = bytes;
            }
            return 1;
        }
        s = (s + 1u) & mask;
    }
    if (ex->w_buf_count >= ex->w_buf_cap) {
        const uint32_t nc = ex->w_buf_cap ? (ex->w_buf_cap * 2u) : 128u;
        id<MTLBuffer> __strong *nb = (id<MTLBuffer> __strong *)calloc(nc, sizeof(id<MTLBuffer>));
        if (!nb) return 0;
        for (uint32_t i = 0u; i < ex->w_buf_count; ++i) { nb[i] = ex->w_bufs[i]; ex->w_bufs[i] = nil; }
        free(ex->w_bufs);
        ex->w_bufs = nb;
        ex->w_buf_cap = nc;
    }
    const uint32_t idx = ex->w_buf_count++;
    ex->w_bufs[idx] = buf;
    ex->w_tab[s] = (kont_prim_wbuf_entry_t){ key, bytes, idx };
    return 1;
}

id<MTLBuffer> kont_metal_prim_lookup_or_cache_weight(kont_metal_prim_exec_t *ex, const void *ptr, size_t bytes) {
    if (!ex || !ptr || bytes == 0u) return nil;
    if (ex->w_tab && ex->w_tab_cap > 0u) {
        const uint32_t mask = ex->w_tab_cap - 1u;
        uint32_t s = (uint32_t)(prim_ptr_hash(ptr) & mask);
        for (uint32_t p = 0u; p < ex->w_tab_cap; ++p) {
            const kont_prim_wbuf_entry_t *e = &ex->w_tab[s];
            if (!e->key) break;
            if (e->key == ptr) {
                if (e->bytes >= bytes && e->buf_idx < ex->w_buf_count) {
                    (void)__atomic_add_fetch(&ex->resident_buf_hits, 1ULL, __ATOMIC_RELAXED);
                    return ex->w_bufs[e->buf_idx];
                }
                break;
            }
            s = (s + 1u) & mask;
        }
    }
    id<MTLBuffer> b = kont_metal_prim_wrap_or_copy(ex->device, ptr, bytes, NULL);
    if (b) {
        (void)kont_metal_prim_insert_weight(ex, ptr, bytes, b);
        (void)__atomic_add_fetch(&ex->per_step_buf_allocs, 1ULL, __ATOMIC_RELAXED);
    }
    return b;
}

static uint32_t prim_row_stride_bytes(uint32_t dtype, uint32_t K) {
    if (K == 0u) return 0u;
    switch (dtype) {
        case 0u:  return (K <= UINT32_MAX / 4u) ? (K * 4u) : 0u;
        case 1u:
        case 3u:  return (K <= UINT32_MAX / 2u) ? (K * 2u) : 0u;
        case 2u:  return ((K & 31u) == 0u && (K >> 5u) <= UINT32_MAX / 18u) ? ((K >> 5u) * 18u) : 0u;
        case 10u: return ((K & 31u) == 0u && (K >> 5u) <= UINT32_MAX / 17u) ? ((K >> 5u) * 17u) : 0u;
        default:  return 0u;
    }
}

id<MTLBuffer> kont_metal_prim_ensure_scratch(kont_metal_prim_exec_t *ex, id<MTLBuffer> __strong *slot,
                                             size_t *cap, size_t need_bytes, int count_alloc) {
    if (!ex || !ex->device || !slot || !cap || need_bytes == 0u) return nil;
    if (*slot && *cap >= need_bytes) return *slot;
    size_t nc = (*cap > 0u) ? *cap : 256u;
    while (nc < need_bytes) { if (nc > (SIZE_MAX / 2u)) { nc = need_bytes; break; } nc *= 2u; }
    id<MTLBuffer> nb = [ex->device newBufferWithLength:nc options:MTLResourceStorageModeShared];
    if (!nb) return nil;
    *slot = nb; *cap = nc;
    if (count_alloc) (void)__atomic_add_fetch(&ex->per_step_buf_allocs, 1ULL, __ATOMIC_RELAXED);
    return nb;
}

/* =========================================================================
 * 2. Whole-File GGUF `mmap` Wrapping, Session `NoCopy` Binding & Telemetry
 * ========================================================================= */

void kont_metal_prim_quant_init(kont_metal_prim_exec_t *ex, kont_qwen4_model_t *qm) {
    if (!ex || !ex->device || !qm) return;
    @autoreleasepool {
        const void *base = NULL; size_t bytes = 0u;
        if (kont_qwen4_model_mmap_backing(qm, &base, &bytes) && base && bytes > 0u) {
            const long psz_l = sysconf(_SC_PAGESIZE);
            const size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
            if ((((uintptr_t)base) & (psz - 1u)) == 0u && bytes <= SIZE_MAX - (psz - 1u)) {
                const size_t aligned_len = (bytes + psz - 1u) & ~(psz - 1u);
                const size_t max_len = (size_t)[ex->device maxBufferLength];
                if (max_len == 0u || aligned_len <= max_len) {
                    id<MTLBuffer> mb = [ex->device newBufferWithBytesNoCopy:(void *)base length:aligned_len
                                                                    options:MTLResourceStorageModeShared deallocator:nil];
                    if (mb) {
                        ex->buf_gguf_mmap = mb; ex->mmap_base = (const uint8_t *)base;
                        ex->mmap_bytes = bytes; ex->gguf_mmap_zero_copy = 1u;
                    }
                } else {
                    /* REQ-EMMU-23: Windowed multi-buffer zero-copy Metal pool when checkpoint
                     * exceeds [ex->device maxBufferLength] (e.g. 19.11 GiB > 18.72 GiB). */
                    const uint64_t stride = kont_metal_window_stride((uint64_t)max_len, (uint64_t)psz);
                    const uint32_t n_win  = kont_metal_window_count((uint64_t)aligned_len, stride);
                    if (stride > 0ULL && n_win > 0u && n_win <= KONT_METAL_MMAP_MAX_WINDOWS) {
                        uint32_t ok_w = 1u;
                        for (uint32_t w = 0u; w < n_win; ++w) {
                            const uint64_t w_off = (uint64_t)w * stride;
                            const uint64_t rem   = (uint64_t)aligned_len - w_off;
                            const uint64_t w_len = (rem < stride) ? rem : stride;
                            id<MTLBuffer> wb = [ex->device newBufferWithBytesNoCopy:(void *)((const uint8_t *)base + w_off)
                                                                             length:(NSUInteger)w_len
                                                                            options:MTLResourceStorageModeShared
                                                                        deallocator:nil];
                            if (!wb) {
                                for (uint32_t j = 0u; j < w; ++j) ex->gguf_mmap_windows[j] = nil;
                                ok_w = 0u;
                                break;
                            }
                            ex->gguf_mmap_windows[w] = wb;
                        }
                        if (ok_w) {
                            ex->gguf_mmap_window_count  = n_win;
                            ex->gguf_mmap_window_stride = stride;
                            ex->mmap_base = (const uint8_t *)base;
                            ex->mmap_bytes = bytes;
                            ex->gguf_mmap_zero_copy = 1u;
                        }
                    }
                }
            }
        }
        const kont_qwen4_config_t *cfg = kont_qwen4_model_config(qm);
        if (!cfg) return;
        const size_t H = (size_t)cfg->hidden_dim, V = (size_t)cfg->vocab_size, E = (size_t)cfg->n_routed_experts;
        const size_t top_k = cfg->n_experts_per_tok ? (size_t)cfg->n_experts_per_tok : 1u;
        const size_t mf = (size_t)cfg->moe_ffn_dim, sf = (size_t)cfg->shared_ffn_dim;
        const size_t qd = (size_t)cfg->n_q_heads * (size_t)cfg->head_dim;
        const size_t kvd = (size_t)cfg->n_kv_heads * (size_t)cfg->head_dim;
        const size_t iqk = (size_t)(cfg->qsa_idx_heads + 1u) * (size_t)cfg->qsa_idx_dim;
        const size_t nk = (size_t)cfg->gdn_n_k_heads, nv = (size_t)cfg->gdn_n_v_heads;
        const size_t dk = (size_t)cfg->gdn_head_dim, ck = (size_t)cfg->gdn_conv_kernel;
        const size_t vd = nv * dk, qkv_d = (2u * nk + nv) * dk;
        const size_t ple_in = (cfg->ple_layer_id >= 0) ? ((size_t)KONT_QWEN4_PLE_TOTAL_HEADS * (size_t)cfg->ple_head_dim) : 0u;

        size_t max_k = prim_max_sz(prim_max_sz(2u * H, 64u), prim_max_sz(ple_in, qd));
        max_k = prim_max_sz(max_k, prim_max_sz(vd, prim_max_sz(mf, sf)));
        size_t max_n = prim_max_sz(prim_max_sz(V, prim_max_sz(H, 64u)), prim_max_sz(2u * qd, kvd));
        max_n = prim_max_sz(max_n, prim_max_sz(prim_max_sz(iqk, qkv_d), prim_max_sz(vd, prim_max_sz(E, prim_max_sz(mf, sf)))));
        size_t init_toks = prim_max_sz((size_t)cfg->qsa_budget, 256u);
        if (init_toks > 2048u) init_toks = 2048u;

        const size_t qkv_sz = prim_max_sz(qkv_d, 16u), qd_sz = prim_max_sz(qd, 16u);
        const size_t kvd_sz = prim_max_sz(kvd, 16u), iqk_sz = prim_max_sz(iqk, 16u);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_x,     &ex->cap_lin_x,     max_k * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_out,   &ex->cap_lin_out,   max_n * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_act,   &ex->cap_moe_act,   prim_max_sz(top_k * mf, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_ids,   &ex->cap_moe_ids,   prim_max_sz(top_k, 16u) * sizeof(uint32_t), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_w,     &ex->cap_moe_w,     prim_max_sz(top_k, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_qkv,   &ex->cap_gdn_qkv,   qkv_sz * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_z,     &ex->cap_gdn_z,     prim_max_sz(vd, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_a,     &ex->cap_gdn_a,     prim_max_sz(nv, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_b,     &ex->cap_gdn_b,     prim_max_sz(nv, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_S,     &ex->cap_gdn_S,     prim_max_sz(nv * dk * dk, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_conv,  &ex->cap_gdn_conv,  prim_max_sz(qkv_sz * ck, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_y,     &ex->cap_gdn_y,     prim_max_sz(vd, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_qg,    &ex->cap_qsa_qg,    2u * qd_sz * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_kc,    &ex->cap_qsa_kc,    init_toks * kvd_sz * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_vc,    &ex->cap_qsa_vc,    init_toks * kvd_sz * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_sel,   &ex->cap_qsa_sel,   init_toks * sizeof(uint32_t), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_acc,   &ex->cap_qsa_acc,   qd_sz * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_k_pos, &ex->cap_qsa_k_pos, kvd_sz * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_v_pos, &ex->cap_qsa_v_pos, kvd_sz * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_iq,    &ex->cap_qsa_iq,    iqk_sz * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_pr,    &ex->cap_moe_pr,    prim_max_sz(E, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_sh_g,      &ex->cap_sh_g,      prim_max_sz(sf, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_sh_u,      &ex->cap_sh_u,      prim_max_sz(sf, 16u) * sizeof(float), 0);
        (void)kont_metal_prim_ensure_scratch(ex, &ex->buf_sh_ey,     &ex->cap_sh_ey,     prim_max_sz(H, 16u) * sizeof(float), 0);
    }
}

void kont_metal_prim_quant_destroy(kont_metal_prim_exec_t *ex) {
    if (!ex) return;
    ex->buf_sess_state = nil; ex->sess_buf_ptr = NULL; ex->sess_buf_bytes = 0u;
    ex->buf_gguf_mmap = nil; ex->mmap_base = NULL; ex->mmap_bytes = 0u; ex->gguf_mmap_zero_copy = 0u;
    for (uint32_t w = 0u; w < ex->gguf_mmap_window_count && w < KONT_METAL_MMAP_MAX_WINDOWS; ++w) {
        ex->gguf_mmap_windows[w] = nil;
    }
    ex->gguf_mmap_window_count = 0u; ex->gguf_mmap_window_stride = 0ULL;
    ex->buf_lin_x = nil; ex->buf_lin_out = nil; ex->buf_moe_act = nil; ex->buf_moe_ids = nil; ex->buf_moe_w = nil;
    ex->buf_gdn_qkv = nil; ex->buf_gdn_z = nil; ex->buf_gdn_a = nil; ex->buf_gdn_b = nil;
    ex->buf_gdn_S = nil; ex->buf_gdn_conv = nil; ex->buf_gdn_y = nil;
    ex->buf_qsa_qg = nil; ex->buf_qsa_kc = nil; ex->buf_qsa_vc = nil; ex->buf_qsa_sel = nil; ex->buf_qsa_acc = nil;
    ex->buf_qsa_k_pos = nil; ex->buf_qsa_v_pos = nil; ex->buf_qsa_iq = nil;
    ex->buf_moe_pr = nil; ex->buf_sh_g = nil; ex->buf_sh_u = nil; ex->buf_sh_ey = nil;
    ex->cap_lin_x = ex->cap_lin_out = ex->cap_moe_act = ex->cap_moe_ids = ex->cap_moe_w = 0u;
    ex->cap_gdn_qkv = ex->cap_gdn_z = ex->cap_gdn_a = ex->cap_gdn_b = ex->cap_gdn_S = ex->cap_gdn_conv = ex->cap_gdn_y = 0u;
    ex->cap_qsa_qg = ex->cap_qsa_kc = ex->cap_qsa_vc = ex->cap_qsa_sel = ex->cap_qsa_acc = 0u;
    ex->cap_qsa_k_pos = ex->cap_qsa_v_pos = ex->cap_qsa_iq = ex->cap_moe_pr = ex->cap_sh_g = ex->cap_sh_u = ex->cap_sh_ey = 0u;
}

void kont_metal_prim_sess_bind_buf(kont_metal_prim_exec_t *ex, void *base, size_t bytes) {
    if (!ex) return;
    if (!base || bytes == 0u) { ex->buf_sess_state = nil; ex->sess_buf_ptr = NULL; ex->sess_buf_bytes = 0u; return; }
    if (ex->sess_buf_ptr == (uint8_t *)base && ex->sess_buf_bytes == bytes && ex->buf_sess_state != nil) return;
    ex->buf_sess_state = nil; ex->sess_buf_ptr = NULL; ex->sess_buf_bytes = 0u;
    if (!ex->device) return;
    @autoreleasepool {
        const long psz_l = sysconf(_SC_PAGESIZE);
        const size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
        if ((((uintptr_t)base) & (psz - 1u)) != 0u || (bytes & (psz - 1u)) != 0u) return;
        const size_t max_len = (size_t)[ex->device maxBufferLength];
        if (max_len > 0u && bytes > max_len) return;
        id<MTLBuffer> mb = [ex->device newBufferWithBytesNoCopy:base length:bytes
                                                        options:MTLResourceStorageModeShared deallocator:nil];
        if (!mb) return;
        ex->buf_sess_state = mb; ex->sess_buf_ptr = (uint8_t *)base; ex->sess_buf_bytes = bytes;
    }
}

int kont_metal_prim_resolve_sess_slice(kont_metal_prim_exec_t *ex, const void *ptr, size_t bytes,
                                       id<MTLBuffer> __strong *out_buf, NSUInteger *out_off) {
    if (!ex || !ex->buf_sess_state || !ex->sess_buf_ptr || !ptr || bytes == 0u || !out_buf || !out_off) return 0;
    const uintptr_t p = (uintptr_t)ptr, base = (uintptr_t)ex->sess_buf_ptr;
    if (p < base) return 0;
    const size_t off = (size_t)(p - base);
    if (off > ex->sess_buf_bytes || bytes > ex->sess_buf_bytes - off || (off & 15u) != 0u) return 0;
    *out_buf = ex->buf_sess_state;
    *out_off = (NSUInteger)off;
    (void)__atomic_add_fetch(&ex->gpu_sess_zero_copy_hits, 1ULL, __ATOMIC_RELAXED);
    return 1;
}

void kont_metal_prim_quant_stats(const kont_metal_prim_exec_t *ex, uint64_t *out_qmv,
                                 uint64_t *out_moe, uint8_t *out_zc) {
    if (out_qmv) *out_qmv = ex ? __atomic_load_n(&ex->gpu_quant_matvec_dispatches, __ATOMIC_RELAXED) : 0ULL;
    if (out_moe) *out_moe = ex ? __atomic_load_n(&ex->gpu_moe_fused_dispatches, __ATOMIC_RELAXED) : 0ULL;
    if (out_zc)  *out_zc  = ex ? ex->gguf_mmap_zero_copy : 0u;
}
void kont_metal_prim_layer_stats(const kont_metal_prim_exec_t *ex, uint64_t *out_gdn,
                                 uint64_t *out_qsa, uint64_t *out_moe_full) {
    if (out_gdn)      *out_gdn      = ex ? __atomic_load_n(&ex->gpu_gdn_fused_dispatches, __ATOMIC_RELAXED) : 0ULL;
    if (out_qsa)      *out_qsa      = ex ? __atomic_load_n(&ex->gpu_qsa_attn_fused_dispatches, __ATOMIC_RELAXED) : 0ULL;
    if (out_moe_full) *out_moe_full = ex ? __atomic_load_n(&ex->gpu_moe_full_fused_dispatches, __ATOMIC_RELAXED) : 0ULL;
}
void kont_metal_prim_sess_stats(const kont_metal_prim_exec_t *ex, uint64_t *out_zc, uint64_t *out_full) {
    if (out_zc)   *out_zc   = ex ? __atomic_load_n(&ex->gpu_sess_zero_copy_hits, __ATOMIC_RELAXED) : 0ULL;
    if (out_full) *out_full = ex ? __atomic_load_n(&ex->gpu_gdn_moe_full_layer_dispatches, __ATOMIC_RELAXED) : 0ULL;
}

/* =========================================================================
 * 3. O(1) Weight Resolver & Single-Encoder GPU Primitive Encoders
 * ========================================================================= */

int kont_metal_prim_resolve_weight(kont_metal_prim_exec_t *ex, const kont_qwen4_quant_mat_t *qmat,
                                   const float *f32_w, uint32_t min_rows, uint32_t K,
                                   id<MTLBuffer> __strong *out_buf, uint64_t *out_byte_off,
                                   uint32_t *out_dtype, uint32_t *out_row_stride) {
    if (!ex || !min_rows || !K || !out_buf || !out_byte_off || !out_dtype || !out_row_stride) return 0;
    const void *ptr = NULL; size_t bytes = 0u; uint32_t dtype = 0u, row_stride = 0u;
    if (qmat && qmat->data) {
        if (qmat->cols != K || min_rows > qmat->rows || qmat->byte_len == 0u) return 0;
        dtype = qmat->dtype; row_stride = prim_row_stride_bytes(dtype, K);
        if (!row_stride || (uint64_t)min_rows * (uint64_t)row_stride > (uint64_t)qmat->byte_len) return 0;
        ptr = qmat->data; bytes = qmat->byte_len;
    } else if (f32_w) {
        dtype = 0u; row_stride = prim_row_stride_bytes(0u, K);
        if (!row_stride || (size_t)min_rows > SIZE_MAX / (size_t)row_stride) return 0;
        ptr = f32_w; bytes = (size_t)min_rows * (size_t)row_stride;
    } else return 0;

    if (ex->mmap_base && (uintptr_t)ptr >= (uintptr_t)ex->mmap_base) {
        const size_t rel = (size_t)((const uint8_t *)ptr - ex->mmap_base);
        if (rel <= ex->mmap_bytes && bytes <= ex->mmap_bytes - rel) {
            if (ex->buf_gguf_mmap) {
                *out_buf = ex->buf_gguf_mmap; *out_byte_off = (uint64_t)rel;
                *out_dtype = dtype; *out_row_stride = row_stride;
                (void)__atomic_add_fetch(&ex->resident_buf_hits, 1ULL, __ATOMIC_RELAXED);
                return 1;
            }
            if (ex->gguf_mmap_window_count > 0u && ex->gguf_mmap_window_stride > 0ULL) {
                uint32_t widx = 0u; uint64_t wrel = 0ULL;
                if (kont_metal_window_resolve((uint64_t)rel, (uint64_t)bytes, (uint64_t)ex->mmap_bytes,
                                              ex->gguf_mmap_window_stride, ex->gguf_mmap_window_count,
                                              &widx, &wrel) == KONT_METAL_WIN_HIT &&
                    widx < ex->gguf_mmap_window_count && ex->gguf_mmap_windows[widx]) {
                    *out_buf = ex->gguf_mmap_windows[widx]; *out_byte_off = wrel;
                    *out_dtype = dtype; *out_row_stride = row_stride;
                    (void)__atomic_add_fetch(&ex->resident_buf_hits, 1ULL, __ATOMIC_RELAXED);
                    return 1;
                }
                /* Window-straddling tensor: downward OS-page rounding stays 100% zero-copy! */
                const long psz_l = sysconf(_SC_PAGESIZE);
                const uint64_t psz = (psz_l >= 4096L) ? (uint64_t)psz_l : 4096ULL;
                const uint64_t max_len = (uint64_t)[ex->device maxBufferLength];
                uint64_t plo = 0ULL, plen = 0ULL, sub_off = 0ULL;
                if (kont_metal_subpage_nocopy_bounds((uint64_t)(uintptr_t)ptr, (uint64_t)bytes,
                                                     psz, max_len, &plo, &plen, &sub_off) &&
                    plo >= (uint64_t)(uintptr_t)ex->mmap_base) {
                    id<MTLBuffer> sb = [ex->device newBufferWithBytesNoCopy:(void *)(uintptr_t)plo
                                                                     length:(NSUInteger)plen
                                                                    options:MTLResourceStorageModeShared
                                                                deallocator:nil];
                    if (sb) {
                        *out_buf = sb; *out_byte_off = sub_off;
                        *out_dtype = dtype; *out_row_stride = row_stride;
                        (void)__atomic_add_fetch(&ex->resident_buf_hits, 1ULL, __ATOMIC_RELAXED);
                        return 1;
                    }
                }
            }
        }
    }
    id<MTLBuffer> buf = kont_metal_prim_lookup_or_cache_weight(ex, ptr, bytes);
    if (!buf) return 0;
    *out_buf = buf; *out_byte_off = 0ULL; *out_dtype = dtype; *out_row_stride = row_stride;
    return 1;
}

static int prim_res_wref(kont_metal_prim_exec_t *ex, const kont_qwen4_quant_mat_t *qmat,
                         const float *f32_w, uint32_t rows, uint32_t K, prim_wref_t *out) {
    id<MTLBuffer> b = nil; uint64_t off = 0ULL; uint32_t dt = 0u, rs = 0u;
    if (!kont_metal_prim_resolve_weight(ex, qmat, f32_w, rows, K, &b, &off, &dt, &rs)) return 0;
    out->buf = b; out->off = off; out->dtype = dt; out->stride = rs;
    return 1;
}

void kont_metal_prim_encode_quant_matvec(id<MTLComputeCommandEncoder> enc, const kont_metal_prim_ctx_t *ctx,
                                         id<MTLBuffer> w_buf, uint64_t w_off, uint32_t row_off,
                                         uint32_t N, uint32_t K, uint32_t dtype, uint32_t row_stride,
                                         id<MTLBuffer> bx, id<MTLBuffer> bout) {
    kont_prim_quant_matvec_params_t p = { w_off, row_off, N, K, dtype, row_stride, 0u };
    prim_encode_3buf(enc, ctx->pso_quant_matvec, w_buf, bx, bout, &p, sizeof(p),
                     MTLSizeMake((N + 3u) / 4u, 1, 1), MTLSizeMake(128, 1, 1));
}

void kont_metal_prim_encode_moe_gate_up(id<MTLComputeCommandEncoder> enc, const kont_metal_prim_ctx_t *ctx,
                                        id<MTLBuffer> bg, uint64_t og, uint32_t dg, uint32_t sg,
                                        id<MTLBuffer> bu, uint64_t ou, uint32_t du, uint32_t su,
                                        id<MTLBuffer> bx, id<MTLBuffer> bids, id<MTLBuffer> bact,
                                        uint32_t H, uint32_t F_e, uint32_t top_k) {
    kont_prim_moe_gate_up_params_t p = { og, ou, H, F_e, top_k, dg, du, sg, su, 0u };
    [enc setComputePipelineState:ctx->pso_moe_gate_up_silu];
    [enc setBuffer:bg offset:0 atIndex:0]; [enc setBuffer:bu offset:0 atIndex:1];
    [enc setBuffer:bx offset:0 atIndex:2]; [enc setBuffer:bids offset:0 atIndex:3];
    [enc setBuffer:bact offset:0 atIndex:4]; [enc setBytes:&p length:sizeof(p) atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake((F_e + 3u) / 4u, top_k, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
}

void kont_metal_prim_encode_moe_down(id<MTLComputeCommandEncoder> enc, const kont_metal_prim_ctx_t *ctx,
                                     id<MTLBuffer> bd, uint64_t od, uint32_t dd, uint32_t sd,
                                     id<MTLBuffer> bact, id<MTLBuffer> bids, id<MTLBuffer> bw,
                                     id<MTLBuffer> bout, uint32_t H, uint32_t F_e, uint32_t top_k) {
    kont_prim_moe_down_params_t p = { od, H, F_e, top_k, dd, sd, 0u };
    [enc setComputePipelineState:ctx->pso_moe_down_accum];
    [enc setBuffer:bd offset:0 atIndex:0]; [enc setBuffer:bact offset:0 atIndex:1];
    [enc setBuffer:bids offset:0 atIndex:2]; [enc setBuffer:bw offset:0 atIndex:3];
    [enc setBuffer:bout offset:0 atIndex:4]; [enc setBytes:&p length:sizeof(p) atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake((H + 3u) / 4u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
}

int kont_metal_prim_encode_gdn_body(kont_metal_prim_exec_t *ex, const kont_metal_prim_ctx_t *ctx,
                                    id<MTLComputeCommandEncoder> enc, const kont_qwen4_gdn_desc_t *d,
                                    id<MTLBuffer> bx, id<MTLBuffer> bS, NSUInteger off_S,
                                    id<MTLBuffer> bconv, NSUInteger off_conv, id<MTLBuffer> bout) {
    if (!ex || !ctx || !enc || !d || !bx || !bS || !bconv || !bout) return 0;
    const uint32_t H = d->H, nk = d->nk, nv = d->nv, dk = d->dk, ck = d->ck;
    if (!H || !nk || !nv || !dk || !ck || (nv % nk) != 0u || !d->conv_w || !d->A_log || !d->dt_bias || !d->linear_norm_w) return 0;
    if ((uint64_t)(2u * nk + nv) * (uint64_t)dk > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qkv_d = (2u * nk + nv) * dk, vd = nv * dk;
    if ((size_t)qkv_d > (SIZE_MAX / sizeof(float)) / (size_t)ck) return 0;
    if (!ctx->pso_quant_matvec || !ctx->pso_gdn_conv_silu || !ctx->pso_gdn_l2norm || !ctx->pso_gdn_recurrence) return 0;

    prim_wref_t wqkv = {0}, wz = {0}, wa = {0}, wb = {0}, wo = {0};
    if (!prim_res_wref(ex, d->q_qkv, d->w_qkv, qkv_d, H, &wqkv) ||
        !prim_res_wref(ex, d->q_z,   d->w_z,   vd,    H, &wz) ||
        !prim_res_wref(ex, d->q_a,   d->w_a,   nv,    H, &wa) ||
        !prim_res_wref(ex, d->q_b,   d->w_b,   nv,    H, &wb) ||
        !prim_res_wref(ex, d->q_o,   d->w_o,   H,     vd, &wo)) return 0;

    const size_t qkv_b = (size_t)qkv_d * sizeof(float), vd_b = (size_t)vd * sizeof(float);
    const size_t nv_b = (size_t)nv * sizeof(float), dk_b = (size_t)dk * sizeof(float);
    id<MTLBuffer> bcw  = kont_metal_prim_lookup_or_cache_weight(ex, d->conv_w, qkv_b * (size_t)ck);
    id<MTLBuffer> bal  = kont_metal_prim_lookup_or_cache_weight(ex, d->A_log, nv_b);
    id<MTLBuffer> bdt  = kont_metal_prim_lookup_or_cache_weight(ex, d->dt_bias, nv_b);
    id<MTLBuffer> bnw  = kont_metal_prim_lookup_or_cache_weight(ex, d->linear_norm_w, dk_b);
    id<MTLBuffer> bqkv = kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_qkv, &ex->cap_gdn_qkv, qkv_b, 1);
    id<MTLBuffer> bz   = kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_z,   &ex->cap_gdn_z,   vd_b,  1);
    id<MTLBuffer> ba   = kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_a,   &ex->cap_gdn_a,   nv_b,  1);
    id<MTLBuffer> bb   = kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_b,   &ex->cap_gdn_b,   nv_b,  1);
    id<MTLBuffer> by   = kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_y,   &ex->cap_gdn_y,   vd_b,  1);
    if (!bcw || !bal || !bdt || !bnw || !bqkv || !bz || !ba || !bb || !by) return 0;

    kont_metal_prim_encode_quant_matvec(enc, ctx, wqkv.buf, wqkv.off, 0u, qkv_d, H, wqkv.dtype, wqkv.stride, bx, bqkv);
    kont_metal_prim_encode_quant_matvec(enc, ctx, wz.buf,   wz.off,   0u, vd,    H, wz.dtype,   wz.stride,   bx, bz);
    kont_metal_prim_encode_quant_matvec(enc, ctx, wa.buf,   wa.off,   0u, nv,    H, wa.dtype,   wa.stride,   bx, ba);
    kont_metal_prim_encode_quant_matvec(enc, ctx, wb.buf,   wb.off,   0u, nv,    H, wb.dtype,   wb.stride,   bx, bb);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_prim_gdn_conv_params_t pc = { qkv_d, ck, 0u, 0u };
    [enc setComputePipelineState:ctx->pso_gdn_conv_silu];
    [enc setBuffer:bqkv offset:0 atIndex:0]; [enc setBuffer:bconv offset:off_conv atIndex:1];
    [enc setBuffer:bcw offset:0 atIndex:2];  [enc setBytes:&pc length:sizeof(pc) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake((qkv_d + 63u) / 64u, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_prim_gdn_l2_params_t pl = { nk, dk, d->rms_eps, 0u };
    [enc setComputePipelineState:ctx->pso_gdn_l2norm];
    [enc setBuffer:bqkv offset:0 atIndex:0]; [enc setBytes:&pl length:sizeof(pl) atIndex:1];
    [enc dispatchThreadgroups:MTLSizeMake(nk, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_prim_gdn_rec_params_t pr = { nk, nv, dk, d->rms_eps };
    [enc setComputePipelineState:ctx->pso_gdn_recurrence];
    [enc setBuffer:bqkv offset:0 atIndex:0]; [enc setBuffer:bz  offset:0 atIndex:1];
    [enc setBuffer:ba   offset:0 atIndex:2]; [enc setBuffer:bb  offset:0 atIndex:3];
    [enc setBuffer:bal  offset:0 atIndex:4]; [enc setBuffer:bdt offset:0 atIndex:5];
    [enc setBuffer:bnw  offset:0 atIndex:6]; [enc setBuffer:bS  offset:off_S atIndex:7];
    [enc setBuffer:by   offset:0 atIndex:8]; [enc setBytes:&pr length:sizeof(pr) atIndex:9];
    [enc dispatchThreadgroups:MTLSizeMake(nv, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_metal_prim_encode_quant_matvec(enc, ctx, wo.buf, wo.off, 0u, H, vd, wo.dtype, wo.stride, by, bout);
    return 1;
}

int kont_metal_prim_encode_moe_body(kont_metal_prim_exec_t *ex, const kont_metal_prim_ctx_t *ctx,
                                    id<MTLComputeCommandEncoder> enc, const kont_qwen4_moe_desc_t *d,
                                    id<MTLBuffer> bx, id<MTLBuffer> bout) {
    if (!ex || !ctx || !enc || !d || !bx || !bout || !d->sh_gate_scalar) return 0;
    const uint32_t H = d->H, E = d->E, K = d->K, mf = d->mf, sf = d->sf;
    if (!H || !E || !K || K > E || !mf || !sf) return 0;
    if ((uint64_t)E * (uint64_t)mf > (uint64_t)UINT32_MAX || (uint64_t)E * (uint64_t)H > (uint64_t)UINT32_MAX ||
        (size_t)K > (SIZE_MAX / sizeof(float)) / (size_t)mf) return 0;
    if (!ctx->pso_quant_matvec || !ctx->pso_moe_router_topk || !ctx->pso_silu_mul ||
        !ctx->pso_moe_gate_up_silu || !ctx->pso_moe_down_accum || !ctx->pso_moe_shared_accum) return 0;

    prim_wref_t wr = {0}, wg = {0}, wu = {0}, wd = {0}, wsg = {0}, wsu = {0}, wsd = {0};
    if (!prim_res_wref(ex, d->q_router,  d->router,  E,      H,  &wr) ||
        !prim_res_wref(ex, d->q_w_gate,  d->w_gate,  E * mf, H,  &wg) ||
        !prim_res_wref(ex, d->q_w_up,    d->w_up,    E * mf, H,  &wu) ||
        !prim_res_wref(ex, d->q_w_down,  d->w_down,  E * H,  mf, &wd) ||
        !prim_res_wref(ex, d->q_sh_gate, d->sh_gate, sf,     H,  &wsg) ||
        !prim_res_wref(ex, d->q_sh_up,   d->sh_up,   sf,     H,  &wsu) ||
        !prim_res_wref(ex, d->q_sh_down, d->sh_down, H,      sf, &wsd)) return 0;

    const size_t h_b = (size_t)H * sizeof(float), e_b = (size_t)E * sizeof(float), sf_b = (size_t)sf * sizeof(float);
    id<MTLBuffer> bshs  = kont_metal_prim_lookup_or_cache_weight(ex, d->sh_gate_scalar, h_b);
    id<MTLBuffer> bpr   = kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_pr,  &ex->cap_moe_pr,  e_b, 1);
    id<MTLBuffer> bids  = kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_ids, &ex->cap_moe_ids, (size_t)K * sizeof(uint32_t), 1);
    id<MTLBuffer> bw    = kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_w,   &ex->cap_moe_w,   (size_t)K * sizeof(float), 1);
    id<MTLBuffer> bact  = kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_act, &ex->cap_moe_act, (size_t)K * (size_t)mf * sizeof(float), 1);
    id<MTLBuffer> bshg  = kont_metal_prim_ensure_scratch(ex, &ex->buf_sh_g,    &ex->cap_sh_g,    sf_b, 1);
    id<MTLBuffer> bshu  = kont_metal_prim_ensure_scratch(ex, &ex->buf_sh_u,    &ex->cap_sh_u,    sf_b, 1);
    id<MTLBuffer> bshey = kont_metal_prim_ensure_scratch(ex, &ex->buf_sh_ey,   &ex->cap_sh_ey,   h_b,  1);
    if (!bshs || !bpr || !bids || !bw || !bact || !bshg || !bshu || !bshey) return 0;

    kont_metal_prim_encode_quant_matvec(enc, ctx, wr.buf,  wr.off,  0u, E,  H, wr.dtype,  wr.stride,  bx, bpr);
    kont_metal_prim_encode_quant_matvec(enc, ctx, wsg.buf, wsg.off, 0u, sf, H, wsg.dtype, wsg.stride, bx, bshg);
    kont_metal_prim_encode_quant_matvec(enc, ctx, wsu.buf, wsu.off, 0u, sf, H, wsu.dtype, wsu.stride, bx, bshu);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_prim_moe_router_params_t prt = { E, K, 0u, 0u };
    prim_encode_3buf(enc, ctx->pso_moe_router_topk, bpr, bids, bw, &prt, sizeof(prt), MTLSizeMake(1, 1, 1), MTLSizeMake(32, 1, 1));
    kont_prim_silu_mul_params_t psm = { sf, 0u, 0u, 0u };
    [enc setComputePipelineState:ctx->pso_silu_mul];
    [enc setBuffer:bshg offset:0 atIndex:0]; [enc setBuffer:bshu offset:0 atIndex:1]; [enc setBytes:&psm length:sizeof(psm) atIndex:2];
    [enc dispatchThreadgroups:MTLSizeMake((sf + 127u) / 128u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_metal_prim_encode_moe_gate_up(enc, ctx, wg.buf, wg.off, wg.dtype, wg.stride, wu.buf, wu.off, wu.dtype, wu.stride, bx, bids, bact, H, mf, K);
    kont_metal_prim_encode_quant_matvec(enc, ctx, wsd.buf, wsd.off, 0u, H, sf, wsd.dtype, wsd.stride, bshg, bshey);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_metal_prim_encode_moe_down(enc, ctx, wd.buf, wd.off, wd.dtype, wd.stride, bact, bids, bw, bout, H, mf, K);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_prim_moe_shared_accum_params_t psa = { H, 0u, 0u, 0u };
    [enc setComputePipelineState:ctx->pso_moe_shared_accum];
    [enc setBuffer:bshs offset:0 atIndex:0]; [enc setBuffer:bx offset:0 atIndex:1];
    [enc setBuffer:bshey offset:0 atIndex:2]; [enc setBuffer:bout offset:0 atIndex:3]; [enc setBytes:&psa length:sizeof(psa) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    return 1;
}

/* =========================================================================
 * 4. Standalone Single-CommandBuffer Primitive Executors
 * ========================================================================= */

int32_t kont_metal_prim_quant_matvec_exec(kont_metal_prim_exec_t *ex, const kont_qwen4_quant_mat_t *qmat,
                                          const float *f32_w, uint32_t row_off,
                                          const float *x, float *out, uint32_t N, uint32_t K) {
    if (!ex || !x || !out || !N || !K || (uint64_t)row_off + (uint64_t)N > (uint64_t)UINT32_MAX ||
        (size_t)K > SIZE_MAX / sizeof(float) || (size_t)N > SIZE_MAX / sizeof(float)) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx || !ctx->pso_quant_matvec || ex->device != ctx->device) return 0;
        prim_wref_t w = {0};
        if (!prim_res_wref(ex, qmat, f32_w, row_off + N, K, &w)) return 0;
        const size_t x_b = (size_t)K * sizeof(float), o_b = (size_t)N * sizeof(float);
        id<MTLBuffer> bx = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_x,   &ex->cap_lin_x,   x_b, 1);
        id<MTLBuffer> bo = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_out, &ex->cap_lin_out, o_b, 1);
        if (!bx || !bo) return 0;
        memcpy(bx.contents, x, x_b);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        kont_metal_prim_encode_quant_matvec(enc, ctx, w.buf, w.off, row_off, N, K, w.dtype, w.stride, bx, bo);
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(out, bo.contents, o_b);
        (void)__atomic_add_fetch(&ex->gpu_quant_matvec_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

int32_t kont_metal_prim_moe_routed_exec(kont_metal_prim_exec_t *ex,
                                        const kont_qwen4_quant_mat_t *q_gate, const float *f_gate,
                                        const kont_qwen4_quant_mat_t *q_up, const float *f_up,
                                        const kont_qwen4_quant_mat_t *q_down, const float *f_down,
                                        const float *x_H, const uint32_t *top_ids, const float *top_w,
                                        uint32_t E, uint32_t top_k, uint32_t H, uint32_t F_e, float *out_H) {
    if (!ex || !x_H || !top_ids || !top_w || !out_H || !E || !top_k || !H || !F_e) return 0;
    if ((uint64_t)E * (uint64_t)F_e > (uint64_t)UINT32_MAX || (uint64_t)E * (uint64_t)H > (uint64_t)UINT32_MAX ||
        (size_t)H > SIZE_MAX / sizeof(float) || (size_t)top_k > SIZE_MAX / sizeof(float) ||
        (size_t)top_k > (SIZE_MAX / sizeof(float)) / (size_t)F_e) return 0;
    for (uint32_t k = 0u; k < top_k; ++k) if (top_ids[k] >= E) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx || !ctx->pso_moe_gate_up_silu || !ctx->pso_moe_down_accum || ex->device != ctx->device) return 0;
        prim_wref_t wg = {0}, wu = {0}, wd = {0};
        if (!prim_res_wref(ex, q_gate, f_gate, E * F_e, H, &wg) ||
            !prim_res_wref(ex, q_up,   f_up,   E * F_e, H, &wu) ||
            !prim_res_wref(ex, q_down, f_down, E * H, F_e, &wd)) return 0;
        const size_t h_b = (size_t)H * sizeof(float), act_b = (size_t)top_k * (size_t)F_e * sizeof(float);
        const size_t ids_b = (size_t)top_k * sizeof(uint32_t), w_b = (size_t)top_k * sizeof(float);
        id<MTLBuffer> bx     = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_x,   &ex->cap_lin_x,   h_b,   1);
        id<MTLBuffer> bo     = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_out, &ex->cap_lin_out, h_b,   1);
        id<MTLBuffer> bact   = kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_act, &ex->cap_moe_act, act_b, 1);
        id<MTLBuffer> bids   = kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_ids, &ex->cap_moe_ids, ids_b, 1);
        id<MTLBuffer> bw_top = kont_metal_prim_ensure_scratch(ex, &ex->buf_moe_w,   &ex->cap_moe_w,   w_b,   1);
        if (!bx || !bo || !bact || !bids || !bw_top) return 0;
        memcpy(bx.contents, x_H, h_b); memcpy(bids.contents, top_ids, ids_b); memcpy(bw_top.contents, top_w, w_b);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        kont_metal_prim_encode_moe_gate_up(enc, ctx, wg.buf, wg.off, wg.dtype, wg.stride, wu.buf, wu.off, wu.dtype, wu.stride, bx, bids, bact, H, F_e, top_k);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        kont_metal_prim_encode_moe_down(enc, ctx, wd.buf, wd.off, wd.dtype, wd.stride, bact, bids, bw_top, bo, H, F_e, top_k);
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(out_H, bo.contents, h_b);
        (void)__atomic_add_fetch(&ex->gpu_moe_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

int32_t kont_metal_prim_gdn_layer_exec(kont_metal_prim_exec_t *ex, const kont_qwen4_gdn_desc_t *desc,
                                       float *S_all, float *conv_buf, const float *x_H, float *out_H) {
    if (!ex || !desc || !S_all || !conv_buf || !x_H || !out_H) return 0;
    const uint32_t H = desc->H, nk = desc->nk, nv = desc->nv, dk = desc->dk, ck = desc->ck;
    if (!H || !nk || !nv || !dk || !ck || (nv % nk) != 0u || (uint64_t)(2u * nk + nv) * (uint64_t)dk > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qkv_d = (2u * nk + nv) * dk;
    if ((size_t)nv > (SIZE_MAX / sizeof(float)) / ((size_t)dk * (size_t)dk) || (size_t)qkv_d > (SIZE_MAX / sizeof(float)) / (size_t)ck) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx || ex->device != ctx->device) return 0;
        const size_t h_b = (size_t)H * sizeof(float), s_b = (size_t)nv * (size_t)dk * (size_t)dk * sizeof(float);
        const size_t conv_b = (size_t)qkv_d * (size_t)ck * sizeof(float);
        id<MTLBuffer> bS = nil, bconv = nil; NSUInteger off_S = 0u, off_conv = 0u;
        const int zc_S = kont_metal_prim_resolve_sess_slice(ex, S_all, s_b, &bS, &off_S);
        const int zc_c = kont_metal_prim_resolve_sess_slice(ex, conv_buf, conv_b, &bconv, &off_conv);
        if (!zc_S) bS    = kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_S,    &ex->cap_gdn_S,    s_b,    1);
        if (!zc_c) bconv = kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_conv, &ex->cap_gdn_conv, conv_b, 1);
        id<MTLBuffer> bx = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_x,    &ex->cap_lin_x,    h_b,    1);
        id<MTLBuffer> bo = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_out,  &ex->cap_lin_out,  h_b,    1);
        if (!bx || !bo || !bS || !bconv) return 0;
        memcpy(bx.contents, x_H, h_b);
        if (!zc_S) memcpy(bS.contents, S_all, s_b);
        if (!zc_c) memcpy(bconv.contents, conv_buf, conv_b);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        if (!kont_metal_prim_encode_gdn_body(ex, ctx, enc, desc, bx, bS, off_S, bconv, off_conv, bo)) { [enc endEncoding]; return 0; }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        if (!zc_S) memcpy(S_all, bS.contents, s_b);
        if (!zc_c) memcpy(conv_buf, bconv.contents, conv_b);
        memcpy(out_H, bo.contents, h_b);
        (void)__atomic_add_fetch(&ex->gpu_gdn_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

int32_t kont_metal_prim_qsa_sparse_attn_exec(kont_metal_prim_exec_t *ex,
                                             const float *qg_2qd, const float *kc, const float *vc,
                                             const uint32_t *sel, uint32_t n_sel, uint32_t vlen,
                                             uint32_t nq, uint32_t nkv, uint32_t hd,
                                             const kont_qwen4_quant_mat_t *q_o, const float *w_o,
                                             uint32_t H, float *out_H) {
    if (!ex || !qg_2qd || !kc || !vc || !sel || !out_H || !n_sel || !vlen || !nq || !nkv || !hd || !H || (nq % nkv) != 0u) return 0;
    if ((uint64_t)nq * (uint64_t)hd > (uint64_t)UINT32_MAX || (uint64_t)nkv * (uint64_t)hd > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qd = nq * hd, kvd = nkv * hd;
    if ((size_t)vlen > (SIZE_MAX / sizeof(float)) / (size_t)kvd || (size_t)qd > (SIZE_MAX / sizeof(float)) / 2u) return 0;
    for (uint32_t m = 0u; m < n_sel; ++m) if (sel[m] >= vlen) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx || ex->device != ctx->device || !ctx->pso_qsa_sparse_attn || !ctx->pso_quant_matvec) return 0;
        prim_wref_t wo = {0};
        if (!prim_res_wref(ex, q_o, w_o, H, qd, &wo)) return 0;
        const size_t qg_b = 2u * (size_t)qd * sizeof(float), kv_b = (size_t)vlen * (size_t)kvd * sizeof(float);
        const size_t sel_b = (size_t)n_sel * sizeof(uint32_t), acc_b = (size_t)qd * sizeof(float), h_b = (size_t)H * sizeof(float);
        id<MTLBuffer> bkc = nil, bvc = nil; NSUInteger off_kc = 0u, off_vc = 0u;
        const int zc_kc = kont_metal_prim_resolve_sess_slice(ex, kc, kv_b, &bkc, &off_kc);
        const int zc_vc = kont_metal_prim_resolve_sess_slice(ex, vc, kv_b, &bvc, &off_vc);
        if (!zc_kc) bkc = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_kc, &ex->cap_qsa_kc, kv_b, 1);
        if (!zc_vc) bvc = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_vc, &ex->cap_qsa_vc, kv_b, 1);
        id<MTLBuffer> bqg  = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_qg,  &ex->cap_qsa_qg,  qg_b,  1);
        id<MTLBuffer> bsel = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_sel, &ex->cap_qsa_sel, sel_b, 1);
        id<MTLBuffer> bacc = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_acc, &ex->cap_qsa_acc, acc_b, 1);
        id<MTLBuffer> bo   = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_out, &ex->cap_lin_out, h_b,   1);
        if (!bqg || !bkc || !bvc || !bsel || !bacc || !bo) return 0;
        memcpy(bqg.contents, qg_2qd, qg_b);
        if (!zc_kc) memcpy(bkc.contents, kc, kv_b);
        if (!zc_vc) memcpy(bvc.contents, vc, kv_b);
        memcpy(bsel.contents, sel, sel_b);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        kont_prim_qsa_attn_params_t pa = { nq, nkv, hd, n_sel, 1.0f / sqrtf((float)hd), 0u, 0u, 0u };
        [enc setComputePipelineState:ctx->pso_qsa_sparse_attn];
        [enc setBuffer:bqg offset:0 atIndex:0]; [enc setBuffer:bkc offset:off_kc atIndex:1];
        [enc setBuffer:bvc offset:off_vc atIndex:2]; [enc setBuffer:bsel offset:0 atIndex:3];
        [enc setBuffer:bacc offset:0 atIndex:4]; [enc setBytes:&pa length:sizeof(pa) atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(nq, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        kont_metal_prim_encode_quant_matvec(enc, ctx, wo.buf, wo.off, 0u, H, qd, wo.dtype, wo.stride, bacc, bo);
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(out_H, bo.contents, h_b);
        (void)__atomic_add_fetch(&ex->gpu_qsa_attn_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

int32_t kont_metal_prim_moe_full_exec(kont_metal_prim_exec_t *ex, const kont_qwen4_moe_desc_t *desc,
                                      const float *x_H, float *out_H) {
    if (!ex || !desc || !x_H || !out_H || !desc->H) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx || ex->device != ctx->device) return 0;
        const size_t h_b = (size_t)desc->H * sizeof(float);
        id<MTLBuffer> bx = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_x,   &ex->cap_lin_x,   h_b, 1);
        id<MTLBuffer> bo = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_out, &ex->cap_lin_out, h_b, 1);
        if (!bx || !bo) return 0;
        memcpy(bx.contents, x_H, h_b);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        if (!kont_metal_prim_encode_moe_body(ex, ctx, enc, desc, bx, bo)) { [enc endEncoding]; return 0; }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(out_H, bo.contents, h_b);
        (void)__atomic_add_fetch(&ex->gpu_moe_full_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ex->gpu_moe_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
