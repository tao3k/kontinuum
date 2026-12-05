/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 7 (Track 2): Apple Silicon Metal Zero-Copy Session State
 * (`newBufferWithBytesNoCopy`) + Single-CommandBuffer Full GDN+MoE Layer
 * Fusion (attn HC pre-mix -> GDN -> attn HC post-inject -> mlp HC pre-mix ->
 * Full MoE -> mlp HC post-inject in ONE encoder, zero state memcpy).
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
#include <string.h>
#include <unistd.h>

#include "kont_qwen4_engine.h"
#include "metal_qwen4_internal.h"

/* =========================================================================
 * 1. Zero-Copy Session State Buffer Binding & Slice Resolution
 * ========================================================================= */

void kont_metal_qwen4_sess_bind_buf(kont_metal_qwen4_ext_t *ext, void *base, size_t bytes) {
    if (!ext) return;
    if (!base || bytes == 0u) {
        ext->buf_sess_state = nil;
        ext->sess_buf_ptr   = NULL;
        ext->sess_buf_bytes = 0u;
        return;
    }
    if (ext->sess_buf_ptr == (uint8_t *)base &&
        ext->sess_buf_bytes == bytes &&
        ext->buf_sess_state != nil) {
        return;
    }
    ext->buf_sess_state = nil;
    ext->sess_buf_ptr   = NULL;
    ext->sess_buf_bytes = 0u;
    if (!ext->device) return;

    @autoreleasepool {
        const long psz_l = sysconf(_SC_PAGESIZE);
        const size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
        if ((((uintptr_t)base) & (psz - 1u)) != 0u || (bytes & (psz - 1u)) != 0u) return;
        const size_t max_len = (size_t)[ext->device maxBufferLength];
        if (max_len > 0u && bytes > max_len) return;
        id<MTLBuffer> mb = [ext->device newBufferWithBytesNoCopy:base
                                                          length:bytes
                                                         options:MTLResourceStorageModeShared
                                                     deallocator:nil];
        if (!mb) return;
        ext->buf_sess_state = mb;
        ext->sess_buf_ptr   = (uint8_t *)base;
        ext->sess_buf_bytes = bytes;
    }
}

int kont_metal_qwen4_resolve_sess_slice(kont_metal_qwen4_ext_t *ext, const void *ptr, size_t bytes,
                                        id<MTLBuffer> __strong *out_buf, NSUInteger *out_off) {
    if (!ext || !ext->buf_sess_state || !ext->sess_buf_ptr || !ptr || bytes == 0u || !out_buf || !out_off)
        return 0;
    const uintptr_t p    = (uintptr_t)ptr;
    const uintptr_t base = (uintptr_t)ext->sess_buf_ptr;
    if (p < base) return 0;
    const size_t off = (size_t)(p - base);
    if (off > ext->sess_buf_bytes || bytes > ext->sess_buf_bytes - off) return 0;
    if ((off & 15u) != 0u) return 0;
    *out_buf = ext->buf_sess_state;
    *out_off = (NSUInteger)off;
    (void)__atomic_add_fetch(&ext->gpu_sess_zero_copy_hits, 1ULL, __ATOMIC_RELAXED);
    return 1;
}

void kont_metal_qwen4_ext_sess_stats(const kont_metal_qwen4_ext_t *ext,
                                     uint64_t *out_sess_zc_hits, uint64_t *out_gdn_moe_full) {
    if (out_sess_zc_hits)
        *out_sess_zc_hits = ext ? __atomic_load_n(&ext->gpu_sess_zero_copy_hits, __ATOMIC_RELAXED) : 0ULL;
    if (out_gdn_moe_full)
        *out_gdn_moe_full = ext ? __atomic_load_n(&ext->gpu_gdn_moe_full_layer_dispatches, __ATOMIC_RELAXED) : 0ULL;
}

/* =========================================================================
 * 2. Single-CommandBuffer Full GDN + MoE Layer Fusion (Zero State Copy)
 * ========================================================================= */

int32_t kont_metal_qwen4_gdn_moe_full_layer_exec(kont_metal_qwen4_ext_t *ext,
                                                 const kont_qwen4_hc_desc_t *attn_hc,
                                                 const kont_qwen4_gdn_desc_t *gdn,
                                                 const kont_qwen4_hc_desc_t *mlp_hc,
                                                 const kont_qwen4_moe_desc_t *moe,
                                                 float *S_all, float *conv_buf, float *h_4H,
                                                 uint32_t H, uint32_t lowrank, float eps) {
    if (!ext || !attn_hc || !gdn || !mlp_hc || !moe || !S_all || !conv_buf || !h_4H) return 0;
    if (!H || !lowrank || lowrank > 512u || gdn->H != H || moe->H != H) return 0;
    if (!attn_hc->hc_norm || !attn_hc->w_down || !attn_hc->w_up || !attn_hc->w_inject) return 0;
    if (!mlp_hc->hc_norm  || !mlp_hc->w_down  || !mlp_hc->w_up  || !mlp_hc->w_inject)  return 0;

    const uint32_t nk = gdn->nk, nv = gdn->nv, dk = gdn->dk, ck = gdn->ck;
    if (!nk || !nv || !dk || !ck || (nv % nk) != 0u) return 0;
    if ((uint64_t)(2u * nk + nv) * (uint64_t)dk > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qkv_d = (2u * nk + nv) * dk;
    if ((size_t)H > SIZE_MAX / (16u * sizeof(float)) ||
        (size_t)nv > (SIZE_MAX / sizeof(float)) / ((size_t)dk * (size_t)dk) ||
        (size_t)qkv_d > (SIZE_MAX / sizeof(float)) / (size_t)ck) return 0;

    const size_t x_bytes    = (size_t)H * sizeof(float);
    const size_t h4_bytes   = 4u * x_bytes;
    if ((size_t)lowrank > SIZE_MAX / h4_bytes) return 0;
    const size_t wd_bytes   = (size_t)lowrank * h4_bytes;
    const size_t wi_bytes   = 4u * h4_bytes;
    const size_t s_bytes    = (size_t)nv * (size_t)dk * (size_t)dk * sizeof(float);
    const size_t conv_bytes = (size_t)qkv_d * (size_t)ck * sizeof(float);

    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || ext->device != ctx->device ||
            !ctx->pso_hc_pre_mix || !ctx->pso_hc_post_inject) return 0;

        id<MTLBuffer> a_nw = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, attn_hc->hc_norm,  h4_bytes);
        id<MTLBuffer> a_wd = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, attn_hc->w_down,   wd_bytes);
        id<MTLBuffer> a_wu = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, attn_hc->w_up,     wd_bytes);
        id<MTLBuffer> a_wi = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, attn_hc->w_inject, wi_bytes);
        id<MTLBuffer> m_nw = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, mlp_hc->hc_norm,   h4_bytes);
        id<MTLBuffer> m_wd = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, mlp_hc->w_down,    wd_bytes);
        id<MTLBuffer> m_wu = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, mlp_hc->w_up,      wd_bytes);
        id<MTLBuffer> m_wi = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, mlp_hc->w_inject,  wi_bytes);
        if (!a_nw || !a_wd || !a_wu || !a_wi || !m_nw || !m_wd || !m_wu || !m_wi) return 0;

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

        const uint32_t CH = 4u * H;
        const MTLSize post_grid = MTLSizeMake((CH + 255u) / 256u, 1, 1);
        const MTLSize post_tg   = MTLSizeMake(256, 1, 1);
        kont_qwen4_hc_pre_mix_params_t p_pre      = { 1u, H, lowrank, 1u, eps, 0u, 0u, 0u };
        kont_qwen4_hc_post_inject_params_t p_post = { 1u, H, 0u, 0u };

        /* 1. Attn HC pre-mix: buf_h_4H -> buf_lin_x, buf_alpha_4 */
        qwen4_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, a_nw, a_wd, a_wu, a_wi, bx, ba, &p_pre);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 2. GDN body: reads buf_lin_x, mutates S_all & conv_buf in-place (zero-copy), writes buf_lin_out */
        if (!kont_metal_qwen4_encode_gdn_body(ext, ctx, enc, gdn, bx, bS, off_S, bconv, off_conv, bo)) {
            [enc endEncoding]; return 0;
        }
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 3. Attn HC post-inject: buf_h_4H += buf_alpha_4 * buf_lin_out */
        qwen4_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &p_post, sizeof(p_post), post_grid, post_tg);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 4. MLP HC pre-mix: buf_h_4H -> buf_lin_x, buf_alpha_4 */
        qwen4_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, m_nw, m_wd, m_wu, m_wi, bx, ba, &p_pre);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 5. Full MoE body: reads buf_lin_x, writes buf_lin_out */
        if (!kont_metal_qwen4_encode_moe_body(ext, ctx, enc, moe, bx, bo)) {
            [enc endEncoding]; return 0;
        }
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 6. MLP HC post-inject: buf_h_4H += buf_alpha_4 * buf_lin_out */
        qwen4_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &p_post, sizeof(p_post), post_grid, post_tg);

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

/* =========================================================================
 * 3. Hard-Gated Zero-Copy Session State & Full GDN+MoE Layer Verifier
 * ========================================================================= */

static int q4_sf_check_tol(const char *tag, uint32_t step, const float *got, const float *ref, size_t n, float tol) {
    float md = 0.0f;
    for (size_t i = 0u; i < n; ++i) {
        if (!isfinite(got[i]) || !isfinite(ref[i])) {
            fprintf(stderr, "[qwen4_metal_p7] %s step=%u non-finite at %zu\n", tag, step, i);
            return 0;
        }
        const float d = fabsf(got[i] - ref[i]);
        if (d > md) md = d;
    }
    if (md > tol) {
        fprintf(stderr, "[qwen4_metal_p7] %s step=%u max_diff=%g > tol=%g\n", tag, step, (double)md, (double)tol);
        return 0;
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
        kont_qwen4_session_t *s_cpu = kont_qwen4_session_create(m, 32u);
        kont_qwen4_session_t *s_gpu = kont_qwen4_session_create(m, 32u);
        int ok = (ext && s_cpu && s_gpu);

        float hc[64], hg[64], lc[64], lg[64];
        /* Phase A: 8 steps -> C11 parity + no dangling NoCopy mapping on exit. */
        for (uint32_t t = 0u; ok && t < 8u; ++t) {
            const int32_t tok = (int32_t)((t * 9u + 3u) % 63u);
            const int32_t tc  = kont_qwen4_forward_step_f32(m, s_cpu, tok, hc, lc);
            const int32_t tg  = kont_metal_qwen4_forward_step_with_ext(ext, m, s_gpu, tok, hg, lg);
            if (tc < 0 || tg != tc ||
                !q4_sf_check_tol("hidden", t, hg, hc, 64u, 1e-4f) ||
                !q4_sf_check_tol("logits", t, lg, lc, 64u, 1e-4f) ||
                ext->buf_sess_state != nil) {
                fprintf(stderr, "[qwen4_metal_p7] step=%u parity/unbind fail cpu=%d gpu=%d bound=%d\n",
                        t, tc, tg, ext->buf_sess_state != nil ? 1 : 0);
                ok = 0;
            }
        }

        /* Phase B: O(1) COW clone -> advance 4 steps (forces sess_detach -> new
         * page-aligned st->buf -> new zero-copy wrap) -> rewind -> replay 4 steps. */
        if (ok) {
            kont_qwen4_session_t *snap = kont_qwen4_session_clone(s_gpu);
            void *b_snap = NULL, *b_det = NULL;
            size_t sz_snap = 0u, sz_det = 0u;
            int32_t ta[4], tb[4];
            float ha[4][64], hb[4][64], la[4][64], lb[4][64];
            if (!snap || !kont_qwen4_session_state_backing(snap, &b_snap, &sz_snap) || !b_snap || sz_snap == 0u) {
                fprintf(stderr, "[qwen4_metal_p7] clone/backing fail\n");
                ok = 0;
            }
            for (uint32_t k = 0u; ok && k < 4u; ++k) {
                const int32_t tok = (int32_t)(((8u + k) * 13u + 5u) % 63u);
                const int32_t tc  = kont_qwen4_forward_step_f32(m, s_cpu, tok, hc, lc);
                ta[k] = kont_metal_qwen4_forward_step_with_ext(ext, m, s_gpu, tok, ha[k], la[k]);
                if (tc < 0 || ta[k] != tc ||
                    !q4_sf_check_tol("cow_hidden", 8u + k, ha[k], hc, 64u, 1e-4f) ||
                    !q4_sf_check_tol("cow_logits", 8u + k, la[k], lc, 64u, 1e-4f) ||
                    ext->buf_sess_state != nil) {
                    fprintf(stderr, "[qwen4_metal_p7] cow step=%u parity/unbind fail\n", k);
                    ok = 0;
                }
            }
            if (ok && (!kont_qwen4_session_state_backing(s_gpu, &b_det, &sz_det) ||
                       !b_det || b_det == b_snap || sz_det != sz_snap)) {
                fprintf(stderr, "[qwen4_metal_p7] COW detach backing check failed\n");
                ok = 0;
            }
            if (ok && (!kont_qwen4_session_rewind(s_gpu, snap) || kont_qwen4_session_pos(s_gpu) != 8u)) {
                fprintf(stderr, "[qwen4_metal_p7] COW rewind failed\n");
                ok = 0;
            }
            for (uint32_t k = 0u; ok && k < 4u; ++k) {
                const int32_t tok = (int32_t)(((8u + k) * 13u + 5u) % 63u);
                tb[k] = kont_metal_qwen4_forward_step_with_ext(ext, m, s_gpu, tok, hb[k], lb[k]);
                if (tb[k] != ta[k] || ext->buf_sess_state != nil ||
                    memcmp(hb[k], ha[k], sizeof(ha[k])) != 0 || memcmp(lb[k], la[k], sizeof(la[k])) != 0) {
                    fprintf(stderr, "[qwen4_metal_p7] COW replay step=%u 0-ULP FAIL\n", k);
                    ok = 0;
                }
            }
            kont_qwen4_session_destroy(snap);
        }

        /* Phase C: Hard-assert telemetry (zero-copy hits > 0, full-layer fusion > 0,
         * steady-state allocs == 0, and zero dangling NoCopy mapping). */
        if (ok) {
            uint64_t allocs = 0ULL, zc_hits = 0ULL, full_l = 0ULL;
            kont_metal_qwen4_ext_stats(ext, NULL, &allocs, NULL);
            kont_metal_qwen4_ext_sess_stats(ext, &zc_hits, &full_l);
            if (zc_hits == 0ULL || full_l == 0ULL || allocs != 0ULL || ext->buf_sess_state != nil) {
                fprintf(stderr, "[qwen4_metal_p7] HARD-GATE FAIL: zc_hits=%llu full_layer=%llu allocs=%llu bound=%d\n",
                        (unsigned long long)zc_hits, (unsigned long long)full_l, (unsigned long long)allocs,
                        ext->buf_sess_state != nil ? 1 : 0);
                ok = 0;
            }
        }

        kont_qwen4_session_destroy(s_gpu);
        kont_qwen4_session_destroy(s_cpu);
        kont_metal_qwen4_ext_destroy(ext);
        kont_qwen4_model_destroy(m);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
