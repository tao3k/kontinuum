/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 7 + Phase 8 (Track 3): Apple Silicon Metal Zero-Copy Session
 * State (`newBufferWithBytesNoCopy`), Single-CB Full GDN+MoE Layer & Multi-Layer
 * (3xGDN) Super-CB Fusion, Single-CB QSA Front-End Prep (`qsa_head_norm_rope`),
 * Live GPU 1L MTP Drafting, and Real `Qwen4-35B-A3B` Geometry Micro-Gate.
 *
 * Consumes ONLY the single-source C4-Tile certified PSOs compiled from
 * `kernel/tile-pipeline/qwen4-moe-layer-ast.ss` & `qwen4-moe-ast.ss`
 * (`fastMathEnabled = NO`, zero hand-written shaders, zero env lookups).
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

#include "kont_abi.h"
#include "kont_qwen4_engine.h"
#include "metal_qwen4_internal.h"

/* =========================================================================
 * 1. Session Lifecycle, Zero-Copy State Binding & Slice Resolution
 * ========================================================================= */

void kont_metal_qwen4_sess_init(kont_metal_qwen4_ext_t *ext, struct kont_qwen4_model *qm) {
    if (!ext || !ext->device || !qm) return;
    @autoreleasepool {
        const kont_qwen4_config_t *cfg = kont_qwen4_model_config(qm);
        if (!cfg) return;
        const size_t kvd_r = (size_t)cfg->n_kv_heads * (size_t)cfg->head_dim;
        const size_t iqk_r = (size_t)(cfg->qsa_idx_heads + 1u) * (size_t)cfg->qsa_idx_dim;
        const size_t kvd = (kvd_r > 16u) ? kvd_r : 16u, iqk = (iqk_r > 16u) ? iqk_r : 16u;
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_k_pos, &ext->cap_qsa_k_pos, kvd * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_v_pos, &ext->cap_qsa_v_pos, kvd * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_iq,    &ext->cap_qsa_iq,    iqk * sizeof(float), 0);
    }
}

void kont_metal_qwen4_sess_destroy(kont_metal_qwen4_ext_t *ext) {
    if (!ext) return;
    ext->buf_sess_state = nil; ext->sess_buf_ptr = NULL; ext->sess_buf_bytes = 0u;
    ext->buf_qsa_k_pos = nil; ext->cap_qsa_k_pos = 0u;
    ext->buf_qsa_v_pos = nil; ext->cap_qsa_v_pos = 0u;
    ext->buf_qsa_iq    = nil; ext->cap_qsa_iq    = 0u;
}

void kont_metal_qwen4_sess_bind_buf(kont_metal_qwen4_ext_t *ext, void *base, size_t bytes) {
    if (!ext) return;
    if (!base || bytes == 0u) { ext->buf_sess_state = nil; ext->sess_buf_ptr = NULL; ext->sess_buf_bytes = 0u; return; }
    if (ext->sess_buf_ptr == (uint8_t *)base && ext->sess_buf_bytes == bytes && ext->buf_sess_state != nil) return;
    ext->buf_sess_state = nil; ext->sess_buf_ptr = NULL; ext->sess_buf_bytes = 0u;
    if (!ext->device) return;
    @autoreleasepool {
        const long psz_l = sysconf(_SC_PAGESIZE);
        const size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
        if ((((uintptr_t)base) & (psz - 1u)) != 0u || (bytes & (psz - 1u)) != 0u) return;
        const size_t max_len = (size_t)[ext->device maxBufferLength];
        if (max_len > 0u && bytes > max_len) return;
        id<MTLBuffer> mb = [ext->device newBufferWithBytesNoCopy:base length:bytes
                                                         options:MTLResourceStorageModeShared deallocator:nil];
        if (!mb) return;
        ext->buf_sess_state = mb; ext->sess_buf_ptr = (uint8_t *)base; ext->sess_buf_bytes = bytes;
    }
}

int kont_metal_qwen4_resolve_sess_slice(kont_metal_qwen4_ext_t *ext, const void *ptr, size_t bytes,
                                        id<MTLBuffer> __strong *out_buf, NSUInteger *out_off) {
    if (!ext || !ext->buf_sess_state || !ext->sess_buf_ptr || !ptr || bytes == 0u || !out_buf || !out_off) return 0;
    const uintptr_t p = (uintptr_t)ptr, base = (uintptr_t)ext->sess_buf_ptr;
    if (p < base) return 0;
    const size_t off = (size_t)(p - base);
    if (off > ext->sess_buf_bytes || bytes > ext->sess_buf_bytes - off || (off & 15u) != 0u) return 0;
    *out_buf = ext->buf_sess_state;
    *out_off = (NSUInteger)off;
    (void)__atomic_add_fetch(&ext->gpu_sess_zero_copy_hits, 1ULL, __ATOMIC_RELAXED);
    return 1;
}

void kont_metal_qwen4_ext_sess_stats(const kont_metal_qwen4_ext_t *ext,
                                     uint64_t *out_sess_zc_hits, uint64_t *out_gdn_moe_full) {
    if (out_sess_zc_hits) *out_sess_zc_hits = ext ? __atomic_load_n(&ext->gpu_sess_zero_copy_hits, __ATOMIC_RELAXED) : 0ULL;
    if (out_gdn_moe_full) *out_gdn_moe_full = ext ? __atomic_load_n(&ext->gpu_gdn_moe_full_layer_dispatches, __ATOMIC_RELAXED) : 0ULL;
}

/* =========================================================================
 * 2. Single-CB Full GDN+MoE Layer & Multi-Layer (3xGDN) Super-CB Fusion
 * ========================================================================= */

static int q4_sf_validate_gdn(const kont_qwen4_hc_desc_t *ahc, const kont_qwen4_gdn_desc_t *gdn,
                              const kont_qwen4_hc_desc_t *mhc, const kont_qwen4_moe_desc_t *moe,
                              uint32_t H, size_t *out_s_bytes, size_t *out_conv_bytes) {
    if (!ahc || !gdn || !mhc || !moe || gdn->H != H || moe->H != H) return 0;
    if (!ahc->hc_norm || !ahc->w_down || !ahc->w_up || !ahc->w_inject) return 0;
    if (!mhc->hc_norm || !mhc->w_down || !mhc->w_up || !mhc->w_inject) return 0;
    const uint32_t nk = gdn->nk, nv = gdn->nv, dk = gdn->dk, ck = gdn->ck;
    if (!nk || !nv || !dk || !ck || (nv % nk) != 0u) return 0;
    if ((uint64_t)(2u * nk + nv) * (uint64_t)dk > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qkv_d = (2u * nk + nv) * dk;
    if ((size_t)nv > (SIZE_MAX / sizeof(float)) / ((size_t)dk * (size_t)dk) ||
        (size_t)qkv_d > (SIZE_MAX / sizeof(float)) / (size_t)ck) return 0;
    *out_s_bytes    = (size_t)nv * (size_t)dk * (size_t)dk * sizeof(float);
    *out_conv_bytes = (size_t)qkv_d * (size_t)ck * sizeof(float);
    return 1;
}

static int q4_sf_encode_gdn_moe_layer(kont_metal_qwen4_ext_t *ext, const kont_qwen4_metal_ctx_t *ctx,
                                      id<MTLComputeCommandEncoder> enc,
                                      const kont_qwen4_hc_desc_t *ahc, const kont_qwen4_gdn_desc_t *gdn,
                                      const kont_qwen4_hc_desc_t *mhc, const kont_qwen4_moe_desc_t *moe,
                                      id<MTLBuffer> bh, id<MTLBuffer> bx, id<MTLBuffer> bo, id<MTLBuffer> ba,
                                      id<MTLBuffer> bS, NSUInteger off_S, id<MTLBuffer> bconv, NSUInteger off_conv,
                                      uint32_t H, uint32_t lowrank, float eps) {
    const size_t h4_bytes = 4u * (size_t)H * sizeof(float);
    const size_t wd_bytes = (size_t)lowrank * h4_bytes, wi_bytes = 4u * h4_bytes;
    id<MTLBuffer> a_nw = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, ahc->hc_norm,  h4_bytes);
    id<MTLBuffer> a_wd = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, ahc->w_down,   wd_bytes);
    id<MTLBuffer> a_wu = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, ahc->w_up,     wd_bytes);
    id<MTLBuffer> a_wi = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, ahc->w_inject, wi_bytes);
    id<MTLBuffer> m_nw = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, mhc->hc_norm,  h4_bytes);
    id<MTLBuffer> m_wd = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, mhc->w_down,   wd_bytes);
    id<MTLBuffer> m_wu = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, mhc->w_up,     wd_bytes);
    id<MTLBuffer> m_wi = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, mhc->w_inject, wi_bytes);
    if (!a_nw || !a_wd || !a_wu || !a_wi || !m_nw || !m_wd || !m_wu || !m_wi) return 0;

    const MTLSize post_grid = MTLSizeMake((4u * H + 255u) / 256u, 1, 1), post_tg = MTLSizeMake(256, 1, 1);
    kont_qwen4_hc_pre_mix_params_t p_pre      = { 1u, H, lowrank, 1u, eps, 0u, 0u, 0u };
    kont_qwen4_hc_post_inject_params_t p_post = { 1u, H, 0u, 0u };

    qwen4_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, a_nw, a_wd, a_wu, a_wi, bx, ba, &p_pre);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    if (!kont_metal_qwen4_encode_gdn_body(ext, ctx, enc, gdn, bx, bS, off_S, bconv, off_conv, bo)) return 0;
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    qwen4_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &p_post, sizeof(p_post), post_grid, post_tg);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    qwen4_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, m_nw, m_wd, m_wu, m_wi, bx, ba, &p_pre);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    if (!kont_metal_qwen4_encode_moe_body(ext, ctx, enc, moe, bx, bo)) return 0;
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    qwen4_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &p_post, sizeof(p_post), post_grid, post_tg);
    return 1;
}

int32_t kont_metal_qwen4_gdn_moe_full_layer_exec(kont_metal_qwen4_ext_t *ext,
                                                 const kont_qwen4_hc_desc_t *attn_hc,
                                                 const kont_qwen4_gdn_desc_t *gdn,
                                                 const kont_qwen4_hc_desc_t *mlp_hc,
                                                 const kont_qwen4_moe_desc_t *moe,
                                                 float *S_all, float *conv_buf, float *h_4H,
                                                 uint32_t H, uint32_t lowrank, float eps) {
    size_t s_bytes = 0u, conv_bytes = 0u;
    if (!ext || !S_all || !conv_buf || !h_4H || !H || !lowrank || lowrank > 512u ||
        (size_t)H > SIZE_MAX / (16u * sizeof(float)) ||
        !q4_sf_validate_gdn(attn_hc, gdn, mlp_hc, moe, H, &s_bytes, &conv_bytes)) return 0;
    const size_t x_bytes = (size_t)H * sizeof(float), h4_bytes = 4u * x_bytes;
    if ((size_t)lowrank > SIZE_MAX / h4_bytes) return 0;

    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || ext->device != ctx->device || !ctx->pso_hc_pre_mix || !ctx->pso_hc_post_inject) return 0;

        id<MTLBuffer> bS = nil, bconv = nil;
        NSUInteger off_S = 0u, off_conv = 0u;
        const int zc_S = kont_metal_qwen4_resolve_sess_slice(ext, S_all, s_bytes, &bS, &off_S);
        const int zc_c = kont_metal_qwen4_resolve_sess_slice(ext, conv_buf, conv_bytes, &bconv, &off_conv);
        if (!zc_S) bS    = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_S,    &ext->cap_gdn_S,    s_bytes, 1);
        if (!zc_c) bconv = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_conv, &ext->cap_gdn_conv, conv_bytes, 1);
        id<MTLBuffer> bh = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_h_4H,    &ext->cap_h_4H,    h4_bytes, 1);
        id<MTLBuffer> bx = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_x,   &ext->cap_lin_x,   x_bytes,  1);
        id<MTLBuffer> bo = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_out, &ext->cap_lin_out, x_bytes,  1);
        id<MTLBuffer> ba = ext->buf_alpha_4;
        if (!bh || !bx || !bo || !ba || !bS || !bconv) return 0;

        memcpy(bh.contents, h_4H, h4_bytes);
        if (!zc_S) memcpy(bS.contents, S_all, s_bytes);
        if (!zc_c) memcpy(bconv.contents, conv_buf, conv_bytes);

        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        if (!q4_sf_encode_gdn_moe_layer(ext, ctx, enc, attn_hc, gdn, mlp_hc, moe,
                                        bh, bx, bo, ba, bS, off_S, bconv, off_conv, H, lowrank, eps)) {
            [enc endEncoding]; return 0;
        }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        memcpy(h_4H, bh.contents, h4_bytes);
        if (!zc_S) memcpy(S_all, bS.contents, s_bytes);
        if (!zc_c) memcpy(conv_buf, bconv.contents, conv_bytes);
        (void)__atomic_add_fetch(&ext->gpu_gdn_moe_full_layer_dispatches, 1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_gdn_fused_dispatches,          1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_moe_full_fused_dispatches,     1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_moe_fused_dispatches,          1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

int32_t kont_metal_qwen4_gdn_moe_layer_run_exec(kont_metal_qwen4_ext_t *ext,
                                                const kont_qwen4_gdn_moe_layer_item_t *items,
                                                uint32_t n_layers, float *h_4H,
                                                uint32_t H, uint32_t lowrank, float eps) {
    if (!ext || !items || !h_4H || !n_layers || n_layers > KONT_QWEN4_MAX_LAYERS) return 0;
    if (!H || !lowrank || lowrank > 512u || (size_t)H > SIZE_MAX / (16u * sizeof(float))) return 0;
    const size_t x_bytes = (size_t)H * sizeof(float), h4_bytes = 4u * x_bytes;
    if ((size_t)lowrank > SIZE_MAX / h4_bytes) return 0;

    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || ext->device != ctx->device || !ext->buf_sess_state ||
            !ctx->pso_hc_pre_mix || !ctx->pso_hc_post_inject) return 0;

        NSUInteger off_S[KONT_QWEN4_MAX_LAYERS], off_conv[KONT_QWEN4_MAX_LAYERS];
        id<MTLBuffer> b_sess = ext->buf_sess_state;
        for (uint32_t li = 0u; li < n_layers; ++li) {
            const kont_qwen4_gdn_moe_layer_item_t *it = &items[li];
            size_t s_bytes = 0u, conv_bytes = 0u;
            if (!it->S_all || !it->conv_buf ||
                !q4_sf_validate_gdn(&it->attn_hc, &it->gdn, &it->mlp_hc, &it->moe, H, &s_bytes, &conv_bytes)) return 0;
            id<MTLBuffer> bs_tmp = nil, bc_tmp = nil;
            if (!kont_metal_qwen4_resolve_sess_slice(ext, it->S_all,    s_bytes,    &bs_tmp, &off_S[li]) ||
                !kont_metal_qwen4_resolve_sess_slice(ext, it->conv_buf, conv_bytes, &bc_tmp, &off_conv[li]) ||
                bs_tmp != b_sess || bc_tmp != b_sess) return 0;
        }

        id<MTLBuffer> bh = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_h_4H,    &ext->cap_h_4H,    h4_bytes, 1);
        id<MTLBuffer> bx = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_x,   &ext->cap_lin_x,   x_bytes,  1);
        id<MTLBuffer> bo = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_out, &ext->cap_lin_out, x_bytes,  1);
        id<MTLBuffer> ba = ext->buf_alpha_4;
        if (!bh || !bx || !bo || !ba) return 0;

        memcpy(bh.contents, h_4H, h4_bytes);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;

        for (uint32_t li = 0u; li < n_layers; ++li) {
            if (li > 0u) [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            const kont_qwen4_gdn_moe_layer_item_t *it = &items[li];
            if (!q4_sf_encode_gdn_moe_layer(ext, ctx, enc, &it->attn_hc, &it->gdn, &it->mlp_hc, &it->moe,
                                            bh, bx, bo, ba, b_sess, off_S[li], b_sess, off_conv[li],
                                            H, lowrank, eps)) {
                [enc endEncoding]; return 0;
            }
        }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        memcpy(h_4H, bh.contents, h4_bytes);
        (void)__atomic_add_fetch(&ext->gpu_gdn_run_super_cb_dispatches,   1ULL,               __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_gdn_moe_full_layer_dispatches, (uint64_t)n_layers, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_gdn_fused_dispatches,          (uint64_t)n_layers, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_moe_full_fused_dispatches,     (uint64_t)n_layers, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_moe_fused_dispatches,          (uint64_t)n_layers, __ATOMIC_RELAXED);
        return 1;
    }
}

/* =========================================================================
 * 3. Single-CommandBuffer QSA Front-End Prep & Live GPU 1L MTP Drafting
 * ========================================================================= */

typedef struct { id<MTLBuffer> buf; uint64_t off; uint32_t dtype, stride; } q4_sf_wref_t;

static int q4_sf_res_w(kont_metal_qwen4_ext_t *ext, const kont_qwen4_quant_mat_t *qmat,
                       const float *f32_w, uint32_t rows, uint32_t K, q4_sf_wref_t *out) {
    id<MTLBuffer> b = nil; uint64_t off = 0ULL; uint32_t dt = 0u, rs = 0u;
    if (!kont_metal_qwen4_resolve_weight(ext, qmat, f32_w, rows, K, &b, &off, &dt, &rs)) return 0;
    out->buf = b; out->off = off; out->dtype = dt; out->stride = rs;
    return 1;
}

static inline void q4_sf_encode_head_norm_rope(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pso,
                                               id<MTLBuffer> bx, id<MTLBuffer> bw,
                                               const kont_qwen4_qsa_head_norm_rope_params_t *p) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:bx offset:0 atIndex:0]; [enc setBuffer:bw offset:0 atIndex:1];
    [enc setBytes:p length:sizeof(*p) atIndex:2];
    [enc dispatchThreadgroups:MTLSizeMake(p->n_heads, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
}

int32_t kont_metal_qwen4_qsa_prep_exec(kont_metal_qwen4_ext_t *ext, const kont_qwen4_qsa_prep_desc_t *d,
                                       const float *x_H, float *qg_2qd, float *kc_pos, float *vc_pos,
                                       float *iq_out, float *kt_pos) {
    if (!ext || !d || !x_H || !qg_2qd || !kc_pos || !vc_pos || !iq_out || !kt_pos) return 0;
    if (!d->q_norm || !d->k_norm || !d->index_q_ln) return 0;
    const uint32_t H = d->H, nq = d->nq, nkv = d->nkv, hd = d->hd, ih = d->idx_heads, idim = d->idx_dim;
    if (!H || !nq || !nkv || !hd || !ih || !idim) return 0;
    if ((uint64_t)nq * (uint64_t)hd > (uint64_t)(UINT32_MAX / 2u) ||
        (uint64_t)nkv * (uint64_t)hd > (uint64_t)UINT32_MAX ||
        (uint64_t)(ih + 1u) * (uint64_t)idim > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qd = nq * hd, kvd = nkv * hd, iqk = (ih + 1u) * idim;
    if ((size_t)H > SIZE_MAX / sizeof(float) || (size_t)(2u * qd) > SIZE_MAX / sizeof(float) ||
        (size_t)kvd > SIZE_MAX / sizeof(float) || (size_t)iqk > SIZE_MAX / sizeof(float)) return 0;

    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || ext->device != ctx->device || !ctx->pso_quant_matvec || !ctx->pso_qsa_head_norm_rope) return 0;

        q4_sf_wref_t wq = {0}, wk = {0}, wv = {0}, wiqk = {0};
        if (!q4_sf_res_w(ext, d->q_q,   d->w_q,   2u * qd, H, &wq) ||
            !q4_sf_res_w(ext, d->q_k,   d->w_k,   kvd,     H, &wk) ||
            !q4_sf_res_w(ext, d->q_v,   d->w_v,   kvd,     H, &wv) ||
            !q4_sf_res_w(ext, d->q_iqk, d->w_iqk, iqk,     H, &wiqk)) return 0;

        id<MTLBuffer> bqn  = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->q_norm,     (size_t)hd   * sizeof(float));
        id<MTLBuffer> bkn  = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->k_norm,     (size_t)hd   * sizeof(float));
        id<MTLBuffer> biqn = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->index_q_ln, (size_t)idim * sizeof(float));
        if (!bqn || !bkn || !biqn) return 0;

        const size_t x_b = (size_t)H * sizeof(float), qg_b = 2u * (size_t)qd * sizeof(float);
        const size_t kv_b = (size_t)kvd * sizeof(float), iqk_b = (size_t)iqk * sizeof(float);
        id<MTLBuffer> bx  = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_x,     &ext->cap_lin_x,     x_b,   1);
        id<MTLBuffer> bqg = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_qg,    &ext->cap_qsa_qg,    qg_b,  1);
        id<MTLBuffer> bkp = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_k_pos, &ext->cap_qsa_k_pos, kv_b,  1);
        id<MTLBuffer> bvp = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_v_pos, &ext->cap_qsa_v_pos, kv_b,  1);
        id<MTLBuffer> biq = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_iq,    &ext->cap_qsa_iq,    iqk_b, 1);
        if (!bx || !bqg || !bkp || !bvp || !biq) return 0;

        memcpy(bx.contents, x_H, x_b);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;

        kont_metal_qwen4_encode_quant_matvec(enc, ctx, wq.buf,   wq.off,   0u, 2u * qd, H, wq.dtype,   wq.stride,   bx, bqg);
        kont_metal_qwen4_encode_quant_matvec(enc, ctx, wk.buf,   wk.off,   0u, kvd,     H, wk.dtype,   wk.stride,   bx, bkp);
        kont_metal_qwen4_encode_quant_matvec(enc, ctx, wv.buf,   wv.off,   0u, kvd,     H, wv.dtype,   wv.stride,   bx, bvp);
        kont_metal_qwen4_encode_quant_matvec(enc, ctx, wiqk.buf, wiqk.off, 0u, iqk,     H, wiqk.dtype, wiqk.stride, bx, biq);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        const kont_qwen4_qsa_head_norm_rope_params_t pq  = { nq,  hd,   2u * hd, d->rotary_dim, d->pos, d->rope_theta, d->rms_eps, 0u };
        const kont_qwen4_qsa_head_norm_rope_params_t pk  = { nkv, hd,   hd,      d->rotary_dim, d->pos, d->rope_theta, d->rms_eps, 0u };
        const kont_qwen4_qsa_head_norm_rope_params_t piq = { ih,  idim, idim,    d->rotary_dim, d->pos, d->rope_theta, d->rms_eps, 0u };
        q4_sf_encode_head_norm_rope(enc, ctx->pso_qsa_head_norm_rope, bqg, bqn,  &pq);
        q4_sf_encode_head_norm_rope(enc, ctx->pso_qsa_head_norm_rope, bkp, bkn,  &pk);
        q4_sf_encode_head_norm_rope(enc, ctx->pso_qsa_head_norm_rope, biq, biqn, &piq);
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        memcpy(qg_2qd, bqg.contents, qg_b);
        memcpy(kc_pos, bkp.contents, kv_b);
        memcpy(vc_pos, bvp.contents, kv_b);
        memcpy(iq_out, biq.contents, iqk_b);
        memcpy(kt_pos, iq_out + (size_t)ih * (size_t)idim, (size_t)idim * sizeof(float));
        (void)__atomic_add_fetch(&ext->gpu_qsa_prep_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

int32_t kont_qwen4_mtp_draft_metal_with_ple_prefetch(kont_qwen4_model_t *model, const kont_qwen4_session_t *sess,
                                                     const float *last_hidden_H, int32_t last_tok, uint32_t K,
                                                     int32_t *out_draft_toks, uint32_t *out_ple_prefetches) {
    if (!model || !sess || !last_hidden_H || !out_draft_toks || K == 0u) return -1;
    const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
    if (!ctx) return -1;
    kont_metal_qwen4_ext_t *prev = kont_metal_qwen4_get_active_ext(), *ext = prev;
    int owned = 0;
    if (!ext) {
        ext = kont_metal_qwen4_ext_create(ctx->device, model);
        if (!ext) return -1;
        owned = 1;
        kont_metal_qwen4_set_active_ext(ext);
    }
    const int32_t r = kont_qwen4_mtp_draft_with_ple_prefetch_accel(
        model, sess, last_hidden_H, last_tok, K, kont_metal_qwen4_get_ops(), out_draft_toks, out_ple_prefetches);
    if (r == (int32_t)K) (void)__atomic_add_fetch(&ext->gpu_mtp_draft_dispatches, 1ULL, __ATOMIC_RELAXED);
    if (owned) { kont_metal_qwen4_set_active_ext(prev); kont_metal_qwen4_ext_destroy(ext); }
    return r;
}

/* =========================================================================
 * 4. Hard-Gated Zero-Copy, 3xGDN Super-CB, QSA Prep, GPU MTP & 35B Micro-Gate
 * ========================================================================= */

static int q4_sf_check_tol(const char *tag, uint32_t step, const float *got, const float *ref, size_t n, float tol) {
    float md = 0.0f;
    for (size_t i = 0u; i < n; ++i) {
        if (!isfinite(got[i]) || !isfinite(ref[i])) {
            fprintf(stderr, "[qwen4_metal_p8] %s step=%u non-finite at %zu\n", tag, step, i);
            return 0;
        }
        const float d = fabsf(got[i] - ref[i]);
        if (d > md) md = d;
    }
    if (md > tol) {
        fprintf(stderr, "[qwen4_metal_p8] %s step=%u max_diff=%g > tol=%g\n", tag, step, (double)md, (double)tol);
        return 0;
    }
    return 1;
}

static void q4_sf_fill(float *dst, size_t n, uint32_t seed, float scale) {
    for (size_t i = 0u; i < n; ++i) {
        uint32_t x = ((uint32_t)i + seed) * 0x9E3779B1u + 0x85EBCA77u;
        x ^= x >> 15u; x *= 0x2C1B3C6Du; x ^= x >> 12u;
        dst[i] = ((float)((int32_t)(x & 0xFFFFu) - 32768) / 32768.0f) * scale;
    }
}

static int q4_verify_35b_geometry_microgate(const kont_qwen4_metal_ctx_t *ctx) {
    /* Real Qwen4-35B-A3B geometry: H=2048, E=256, K=8, dk=128, nv=32, nk=16. */
    if (!ctx || !ctx->pso_moe_router_topk || !ctx->pso_gdn_recurrence || !ctx->pso_quant_matvec) return 0;

    /* 1. MoE Router Top-K at E=256, K=8: 100% top_ids + top_w < 1e-6f vs C11. */
    {
        const uint32_t E = 256u, K = 8u;
        id<MTLBuffer> bpr = qwen4_buf_empty(ctx->device, E * sizeof(float));
        id<MTLBuffer> bids = qwen4_buf_empty(ctx->device, K * sizeof(uint32_t));
        id<MTLBuffer> bw = qwen4_buf_empty(ctx->device, K * sizeof(float));
        if (!bpr || !bids || !bw) return 0;
        float pr_ref[256], w_ref[8]; uint32_t ids_ref[8]; uint8_t used[256] = {0};
        for (uint32_t e = 0u; e < E; ++e) {
            const float v = ((float)((int32_t)((e * 73u + 19u) % 256u) - 128) * 0.03125f) + (float)e * 1e-4f;
            ((float *)bpr.contents)[e] = pr_ref[e] = v;
        }
        float mx = pr_ref[0], ps = 0.0f, ks = 0.0f;
        for (uint32_t e = 1u; e < E; ++e) if (pr_ref[e] > mx) mx = pr_ref[e];
        for (uint32_t e = 0u; e < E; ++e) { pr_ref[e] = expf(pr_ref[e] - mx); ps += pr_ref[e]; }
        for (uint32_t e = 0u; e < E; ++e) pr_ref[e] /= ps;
        for (uint32_t k = 0u; k < K; ++k) {
            uint32_t best = 0u; float bv = -1.0f;
            for (uint32_t e = 0u; e < E; ++e) if (!used[e] && pr_ref[e] > bv) { bv = pr_ref[e]; best = e; }
            used[best] = 1u; ids_ref[k] = best; ks += bv;
        }
        for (uint32_t k = 0u; k < K; ++k) w_ref[k] = (ks > 0.0f) ? (pr_ref[ids_ref[k]] / ks) : (1.0f / (float)K);
        kont_qwen4_moe_router_params_t prt = { E, K, 0u, 0u };
        if (!qwen4_dispatch_3buf(ctx, ctx->pso_moe_router_topk, bpr, bids, bw, &prt, sizeof(prt),
                                 MTLSizeMake(1, 1, 1), MTLSizeMake(32, 1, 1)) ||
            memcmp(bids.contents, ids_ref, sizeof(ids_ref)) != 0 ||
            !q4_sf_check_tol("35b_router_topw", 0u, (const float *)bw.contents, w_ref, K, 1e-6f)) return 0;
    }

    /* 2. GDN Recurrence at real 35B head geometry: nk=16, nv=32, dk=128. */
    {
        const uint32_t nk = 16u, nv = 32u, dk = 128u, rep = nv / nk;
        const size_t qkv_n = (size_t)(2u * nk + nv) * dk, vd_n = (size_t)nv * dk, s_n = (size_t)nv * dk * dk;
        const float eps = 1e-6f;
        id<MTLBuffer> bqkv = qwen4_buf_empty(ctx->device, qkv_n * sizeof(float)), bz  = qwen4_buf_empty(ctx->device, vd_n * sizeof(float));
        id<MTLBuffer> ba   = qwen4_buf_empty(ctx->device, nv    * sizeof(float)), bb  = qwen4_buf_empty(ctx->device, nv   * sizeof(float));
        id<MTLBuffer> bal  = qwen4_buf_empty(ctx->device, nv    * sizeof(float)), bdt = qwen4_buf_empty(ctx->device, nv   * sizeof(float));
        id<MTLBuffer> bnw  = qwen4_buf_empty(ctx->device, dk    * sizeof(float)), bS  = qwen4_buf_empty(ctx->device, s_n  * sizeof(float));
        id<MTLBuffer> by   = qwen4_buf_empty(ctx->device, vd_n  * sizeof(float));
        float *S_ref = (float *)malloc(s_n * sizeof(float)), *y_ref = (float *)malloc(vd_n * sizeof(float));
        if (!bqkv || !bz || !ba || !bb || !bal || !bdt || !bnw || !bS || !by || !S_ref || !y_ref) { free(S_ref); free(y_ref); return 0; }
        q4_sf_fill((float *)bqkv.contents, qkv_n, 101u, 0.20f); q4_sf_fill((float *)bz.contents,  vd_n, 203u, 0.50f);
        q4_sf_fill((float *)ba.contents,   nv,    307u, 0.40f); q4_sf_fill((float *)bb.contents,  nv,   409u, 0.40f);
        q4_sf_fill((float *)bal.contents,  nv,    503u, 0.30f); q4_sf_fill((float *)bdt.contents, nv,   601u, 0.20f);
        q4_sf_fill((float *)bnw.contents,  dk,    701u, 0.10f); q4_sf_fill((float *)bS.contents,  s_n,  809u, 0.05f);
        for (uint32_t hv = 0u; hv < nv; ++hv) ((float *)bal.contents)[hv] -= 1.0f;
        for (uint32_t d  = 0u; d  < dk; ++d)  ((float *)bnw.contents)[d]  += 1.0f;
        memcpy(S_ref, bS.contents, s_n * sizeof(float));

        const float *qkv_p = (const float *)bqkv.contents, *z_p = (const float *)bz.contents;
        const float *a_p = (const float *)ba.contents, *b_p = (const float *)bb.contents;
        const float *al_p = (const float *)bal.contents, *dt_p = (const float *)bdt.contents, *nw_p = (const float *)bnw.contents;
        float pred[128];
        for (uint32_t hv = 0u; hv < nv; ++hv) {
            const uint32_t hk = hv / rep;
            const float *qh = qkv_p + (size_t)hk * dk, *kh = qkv_p + (size_t)(nk + hk) * dk;
            const float *vh = qkv_p + (size_t)(2u * nk + hv) * dk, *zh = z_p + (size_t)hv * dk;
            float *S = S_ref + (size_t)hv * dk * dk, *yh = y_ref + (size_t)hv * dk;
            const float av = a_p[hv] + dt_p[hv], sp = (av > 20.0f) ? av : log1pf(expf(av));
            const float g = expf(-expf(al_p[hv]) * sp), beta = 1.0f / (1.0f + expf(-b_p[hv]));
            memset(pred, 0, sizeof(pred)); memset(yh, 0, (size_t)dk * sizeof(float));
            for (uint32_t i = 0u; i < dk; ++i) {
                float *Si = S + (size_t)i * dk; const float ki = kh[i];
                for (uint32_t j = 0u; j < dk; ++j) { Si[j] *= g; pred[j] += Si[j] * ki; }
            }
            for (uint32_t i = 0u; i < dk; ++i) {
                float *Si = S + (size_t)i * dk; const float ki = kh[i], qi = qh[i];
                for (uint32_t j = 0u; j < dk; ++j) { Si[j] += ki * beta * (vh[j] - pred[j]); yh[j] += Si[j] * qi; }
            }
            float ss = 0.0f;
            for (uint32_t j = 0u; j < dk; ++j) ss += yh[j] * yh[j];
            const float ir = 1.0f / sqrtf(ss / (float)dk + eps);
            for (uint32_t j = 0u; j < dk; ++j) yh[j] = yh[j] * ir * nw_p[j] * (zh[j] / (1.0f + expf(-zh[j])));
        }

        kont_qwen4_gdn_rec_params_t pr = { nk, nv, dk, eps };
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        int ok_g = (cb && enc);
        if (ok_g) {
            [enc setComputePipelineState:ctx->pso_gdn_recurrence];
            [enc setBuffer:bqkv offset:0 atIndex:0]; [enc setBuffer:bz  offset:0 atIndex:1];
            [enc setBuffer:ba   offset:0 atIndex:2]; [enc setBuffer:bb  offset:0 atIndex:3];
            [enc setBuffer:bal  offset:0 atIndex:4]; [enc setBuffer:bdt offset:0 atIndex:5];
            [enc setBuffer:bnw  offset:0 atIndex:6]; [enc setBuffer:bS  offset:0 atIndex:7];
            [enc setBuffer:by   offset:0 atIndex:8]; [enc setBytes:&pr length:sizeof(pr) atIndex:9];
            [enc dispatchThreadgroups:MTLSizeMake(nv, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            ok_g = (cb.status == MTLCommandBufferStatusCompleted) &&
                   q4_sf_check_tol("35b_gdn_rec_y", 0u, (const float *)by.contents, y_ref, vd_n, 1e-4f) &&
                   q4_sf_check_tol("35b_gdn_rec_S", 0u, (const float *)bS.contents, S_ref, s_n,  1e-4f);
        }
        free(S_ref); free(y_ref);
        if (!ok_g) return 0;
    }

    /* 3. Quantized Matvec at real 35B inner dim: N=64, K=2048 on Q4_0 & MXFP4. */
    {
        const uint32_t N = 64u, K = 2048u, nb = K >> 5u;
        id<MTLBuffer> bx = qwen4_buf_empty(ctx->device, K * sizeof(float)), bo = qwen4_buf_empty(ctx->device, N * sizeof(float));
        if (!bx || !bo) return 0;
        q4_sf_fill((float *)bx.contents, K, 907u, 0.5f);
        static const uint32_t dts[2] = { (uint32_t)KONT_DTYPE_Q4_0, (uint32_t)KONT_DTYPE_MXFP4 }, bsz[2] = { 18u, 17u };
        static const char *tags[2] = { "35b_qmv_q4_0", "35b_qmv_mxfp4" };
        for (uint32_t di = 0u; di < 2u; ++di) {
            const uint32_t rs = nb * bsz[di];
            const size_t w_bytes = (size_t)N * (size_t)rs;
            id<MTLBuffer> bw = qwen4_buf_empty(ctx->device, w_bytes);
            if (!bw) return 0;
            uint8_t *wp = (uint8_t *)bw.contents;
            for (uint32_t r = 0u; r < N; ++r) {
                for (uint32_t b = 0u; b < nb; ++b) {
                    uint8_t *blk = wp + (size_t)r * rs + (size_t)b * bsz[di];
                    if (dts[di] == (uint32_t)KONT_DTYPE_Q4_0) {
                        const uint16_t sc = (uint16_t)(0x2800u + (((r + b) & 3u) << 10u));
                        memcpy(blk, &sc, 2u);
                        for (uint32_t j = 0u; j < 16u; ++j) blk[2u + j] = (uint8_t)((r * 31u + b * 17u + j * 13u + 5u) & 0xFFu);
                    } else {
                        blk[0] = (uint8_t)(121u + ((r + b) % 5u));
                        for (uint32_t j = 0u; j < 16u; ++j) blk[1u + j] = (uint8_t)((r * 29u + b * 19u + j * 11u + 7u) & 0xFFu);
                    }
                }
            }
            const kont_qwen4_quant_mat_t qmat = { wp, w_bytes, N, K, dts[di], 0u };
            float ref_out[64];
            kont_qwen4_quant_matvec_slice(&qmat, 0u, (const float *)bx.contents, ref_out, N, K);
            id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
            if (!cb || !enc) return 0;
            kont_metal_qwen4_encode_quant_matvec(enc, ctx, bw, 0ULL, 0u, N, K, dts[di], rs, bx, bo);
            [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted ||
                !q4_sf_check_tol(tags[di], 0u, (const float *)bo.contents, ref_out, N, 1e-4f)) return 0;
        }
    }
    return 1;
}

int32_t kont_metal_qwen4_verify_sess_zerocopy_and_full_layer(void) {
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx) return 0;

        /* 4L = 3 GDN + 1 QSA, 4-stream HC, layers.1 PLE, Sparse MoE, 1L MTP. */
        const kont_qwen4_config_t cfg = {
            4u, 64u, KONT_QWEN4_HC_COUNT, 16u, 1, 8u, KONT_QWEN4_PLE_DEFAULT_SEED,
            4u, 2u, 16u, 8u, KONT_QWEN4_QSA_COMPRESS_RATIO, 2u, 16u, 8u, 1u, 0u,
            2u, 4u, 16u, 4u, 8u, 2u, 32u, 32u, 64u, 63LL, 1e-6f, 1e7f, 1u, { 0u, 0u, 0u, 1u }
        };
        kont_qwen4_model_t *m = kont_qwen4_model_create_synthetic(&cfg, 0x700D0073ULL);
        if (!m) return 0;
        kont_metal_qwen4_ext_t *ext = kont_metal_qwen4_ext_create(ctx->device, m);
        kont_qwen4_session_t *s_cpu = kont_qwen4_session_create(m, 32u), *s_gpu = kont_qwen4_session_create(m, 32u);
        int ok = (ext && s_cpu && s_gpu);

        float hc[64], hg[64], lc[64], lg[64], last_hg[64];
        int32_t last_tg = 0;
        memset(last_hg, 0, sizeof(last_hg));

        /* Phase A: 8 steps -> C11 parity + no dangling NoCopy mapping on exit. */
        for (uint32_t t = 0u; ok && t < 8u; ++t) {
            const int32_t tok = (int32_t)((t * 9u + 3u) % 63u);
            const int32_t tc  = kont_qwen4_forward_step_f32(m, s_cpu, tok, hc, lc);
            const int32_t tg  = kont_metal_qwen4_forward_step_with_ext(ext, m, s_gpu, tok, hg, lg);
            if (tc < 0 || tg != tc || !q4_sf_check_tol("hidden", t, hg, hc, 64u, 1e-4f) ||
                !q4_sf_check_tol("logits", t, lg, lc, 64u, 1e-4f) || ext->buf_sess_state != nil) {
                fprintf(stderr, "[qwen4_metal_p8] step=%u parity/unbind fail cpu=%d gpu=%d bound=%d\n",
                        t, tc, tg, ext->buf_sess_state != nil ? 1 : 0);
                ok = 0;
            }
        }

        /* Phase B: O(1) COW clone -> detach (4 steps) -> rewind -> replay (4 steps). */
        if (ok) {
            kont_qwen4_session_t *snap = kont_qwen4_session_clone(s_gpu);
            void *b_snap = NULL, *b_det = NULL; size_t sz_snap = 0u, sz_det = 0u;
            int32_t ta[4], tb[4]; float ha[4][64], hb[4][64], la[4][64], lb[4][64];
            if (!snap || !kont_qwen4_session_state_backing(snap, &b_snap, &sz_snap) || !b_snap || !sz_snap) ok = 0;
            for (uint32_t k = 0u; ok && k < 4u; ++k) {
                const int32_t tok = (int32_t)(((8u + k) * 13u + 5u) % 63u);
                const int32_t tc  = kont_qwen4_forward_step_f32(m, s_cpu, tok, hc, lc);
                ta[k] = kont_metal_qwen4_forward_step_with_ext(ext, m, s_gpu, tok, ha[k], la[k]);
                if (tc < 0 || ta[k] != tc || !q4_sf_check_tol("cow_hidden", 8u + k, ha[k], hc, 64u, 1e-4f) ||
                    !q4_sf_check_tol("cow_logits", 8u + k, la[k], lc, 64u, 1e-4f) || ext->buf_sess_state != nil) ok = 0;
            }
            if (ok && (!kont_qwen4_session_state_backing(s_gpu, &b_det, &sz_det) || !b_det || b_det == b_snap || sz_det != sz_snap)) ok = 0;
            if (ok && (!kont_qwen4_session_rewind(s_gpu, snap) || kont_qwen4_session_pos(s_gpu) != 8u)) ok = 0;
            for (uint32_t k = 0u; ok && k < 4u; ++k) {
                const int32_t tok = (int32_t)(((8u + k) * 13u + 5u) % 63u);
                tb[k] = kont_metal_qwen4_forward_step_with_ext(ext, m, s_gpu, tok, hb[k], lb[k]);
                if (tb[k] != ta[k] || ext->buf_sess_state != nil ||
                    memcmp(hb[k], ha[k], sizeof(ha[k])) != 0 || memcmp(lb[k], la[k], sizeof(la[k])) != 0) ok = 0;
            }
            if (ok) { memcpy(last_hg, hb[3], sizeof(last_hg)); last_tg = tb[3]; }
            kont_qwen4_session_destroy(snap);
        }

        /* Phase B2: Live Metal GPU 1L MTP drafting + PLE lookahead prefetch vs C11. */
        if (ok) {
            int32_t mtp_cpu[4], mtp_gpu[4]; uint32_t pref_cpu = 0u, pref_gpu = 0u;
            kont_metal_qwen4_ext_t *prev = kont_metal_qwen4_get_active_ext();
            kont_metal_qwen4_set_active_ext(ext);
            const int32_t nc = kont_qwen4_mtp_draft_with_ple_prefetch(m, s_cpu, last_hg, last_tg, 4u, mtp_cpu, &pref_cpu);
            const int32_t ng = kont_qwen4_mtp_draft_metal_with_ple_prefetch(m, s_gpu, last_hg, last_tg, 4u, mtp_gpu, &pref_gpu);
            kont_metal_qwen4_set_active_ext(prev);
            if (nc != 4 || ng != 4 || pref_cpu == 0u || pref_gpu != pref_cpu ||
                memcmp(mtp_gpu, mtp_cpu, sizeof(mtp_cpu)) != 0 || kont_qwen4_session_pos(s_gpu) != 12u) {
                fprintf(stderr, "[qwen4_metal_p8] GPU 1L MTP parity FAIL nc=%d ng=%d pref_c=%u pref_g=%u\n", nc, ng, pref_cpu, pref_gpu);
                ok = 0;
            }
        }

        /* Phase C: Hard-assert telemetry (zero-copy > 0, full-layer + 3xGDN super-CB > 0,
         * QSA prep > 0, GPU MTP > 0, steady-state allocs == 0, and unbound). */
        if (ok) {
            uint64_t allocs = 0ULL, zc_hits = 0ULL, full_l = 0ULL;
            kont_metal_qwen4_ext_stats(ext, NULL, &allocs, NULL);
            kont_metal_qwen4_ext_sess_stats(ext, &zc_hits, &full_l);
            const uint64_t super_cb = __atomic_load_n(&ext->gpu_gdn_run_super_cb_dispatches, __ATOMIC_RELAXED);
            const uint64_t qsa_prep = __atomic_load_n(&ext->gpu_qsa_prep_fused_dispatches,   __ATOMIC_RELAXED);
            const uint64_t mtp_gpu  = __atomic_load_n(&ext->gpu_mtp_draft_dispatches,        __ATOMIC_RELAXED);
            if (!zc_hits || !full_l || !super_cb || !qsa_prep || !mtp_gpu || allocs != 0ULL || ext->buf_sess_state != nil) {
                fprintf(stderr, "[qwen4_metal_p8] HARD-GATE FAIL: zc=%llu full=%llu super_cb=%llu qsa_prep=%llu mtp=%llu allocs=%llu bound=%d\n",
                        (unsigned long long)zc_hits, (unsigned long long)full_l, (unsigned long long)super_cb,
                        (unsigned long long)qsa_prep, (unsigned long long)mtp_gpu, (unsigned long long)allocs,
                        ext->buf_sess_state != nil ? 1 : 0);
                ok = 0;
            }
        }

        kont_qwen4_session_destroy(s_gpu); kont_qwen4_session_destroy(s_cpu);
        kont_metal_qwen4_ext_destroy(ext); kont_qwen4_model_destroy(m);

        /* Phase D: Real Qwen4-35B-A3B geometry micro-gate (H=2048,E=256,K=8,dk=128,nv=32,nk=16). */
        if (ok && !q4_verify_35b_geometry_microgate(ctx)) ok = 0;
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
