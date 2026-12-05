/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 6 (Track 3): Single-CommandBuffer Apple Silicon Metal Layer
 * Fusion (GDN, QSA Sparse Attention, and Full MoE) + Explicit GGUF Zero-Copy
 * (`gguf_mmap_zero_copy == 1`) Verifier for `Qwen/Qwen4-35B-A3B` (`qwen4_moe`).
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
#include "kont_qwen4_loader.h"
#include "metal_qwen4_internal.h"

static size_t q4_lf_max(size_t a, size_t b) { return (a > b) ? a : b; }

typedef struct {
    id<MTLBuffer> buf;
    uint64_t      off;
    uint32_t      dtype;
    uint32_t      stride;
} q4_wref_t;

static int q4_lf_res(kont_metal_qwen4_ext_t *ext, const kont_qwen4_quant_mat_t *qmat,
                     const float *f32_w, uint32_t rows, uint32_t K, q4_wref_t *out) {
    id<MTLBuffer> b = nil;
    uint64_t off = 0ULL;
    uint32_t dt = 0u, rs = 0u;
    if (!kont_metal_qwen4_resolve_weight(ext, qmat, f32_w, rows, K, &b, &off, &dt, &rs)) return 0;
    out->buf = b; out->off = off; out->dtype = dt; out->stride = rs;
    return 1;
}

/* =========================================================================
 * 1. Persistent Layer-Fusion Scratch Lifecycle & Telemetry
 * ========================================================================= */

void kont_metal_qwen4_layer_init(kont_metal_qwen4_ext_t *ext, kont_qwen4_model_t *qm) {
    if (!ext || !ext->device || !qm) return;
    @autoreleasepool {
        const kont_qwen4_config_t *cfg = kont_qwen4_model_config(qm);
        if (!cfg) return;
        const size_t H  = q4_lf_max((size_t)cfg->hidden_dim, 16u);
        const size_t E  = q4_lf_max((size_t)cfg->n_routed_experts, 16u);
        const size_t sf = q4_lf_max((size_t)cfg->shared_ffn_dim, 16u);
        const size_t nk = (size_t)cfg->gdn_n_k_heads;
        const size_t nv = (size_t)cfg->gdn_n_v_heads;
        const size_t dk = (size_t)cfg->gdn_head_dim;
        const size_t ck = (size_t)cfg->gdn_conv_kernel;
        const size_t qkv_d = q4_lf_max((2u * nk + nv) * dk, 16u);
        const size_t vd    = q4_lf_max(nv * dk, 16u);
        const size_t s_el  = q4_lf_max(nv * dk * dk, 16u);
        const size_t c_el  = q4_lf_max(qkv_d * ck, 16u);
        const size_t qd    = q4_lf_max((size_t)cfg->n_q_heads * (size_t)cfg->head_dim, 16u);
        const size_t kvd   = q4_lf_max((size_t)cfg->n_kv_heads * (size_t)cfg->head_dim, 16u);
        size_t init_toks   = q4_lf_max((size_t)cfg->qsa_budget, 256u);
        if (init_toks > 2048u) init_toks = 2048u;

        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_qkv,  &ext->cap_gdn_qkv,  qkv_d * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_z,    &ext->cap_gdn_z,    vd * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_a,    &ext->cap_gdn_a,    q4_lf_max(nv, 16u) * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_b,    &ext->cap_gdn_b,    q4_lf_max(nv, 16u) * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_S,    &ext->cap_gdn_S,    s_el * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_conv, &ext->cap_gdn_conv, c_el * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_y,    &ext->cap_gdn_y,    vd * sizeof(float), 0);

        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_qg,   &ext->cap_qsa_qg,   2u * qd * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_kc,   &ext->cap_qsa_kc,   init_toks * kvd * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_vc,   &ext->cap_qsa_vc,   init_toks * kvd * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_sel,  &ext->cap_qsa_sel,  init_toks * sizeof(uint32_t), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_acc,  &ext->cap_qsa_acc,  qd * sizeof(float), 0);

        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_pr,   &ext->cap_moe_pr,   E * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_sh_g,     &ext->cap_sh_g,     sf * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_sh_u,     &ext->cap_sh_u,     sf * sizeof(float), 0);
        (void)kont_metal_qwen4_ensure_scratch(ext, &ext->buf_sh_ey,    &ext->cap_sh_ey,    H * sizeof(float), 0);
    }
}

void kont_metal_qwen4_layer_destroy(kont_metal_qwen4_ext_t *ext) {
    if (!ext) return;
    ext->buf_gdn_qkv = nil; ext->buf_gdn_z = nil; ext->buf_gdn_a = nil; ext->buf_gdn_b = nil;
    ext->buf_gdn_S = nil; ext->buf_gdn_conv = nil; ext->buf_gdn_y = nil;
    ext->buf_qsa_qg = nil; ext->buf_qsa_kc = nil; ext->buf_qsa_vc = nil; ext->buf_qsa_sel = nil; ext->buf_qsa_acc = nil;
    ext->buf_moe_pr = nil; ext->buf_sh_g = nil; ext->buf_sh_u = nil; ext->buf_sh_ey = nil;
    ext->cap_gdn_qkv = ext->cap_gdn_z = ext->cap_gdn_a = ext->cap_gdn_b = 0u;
    ext->cap_gdn_S = ext->cap_gdn_conv = ext->cap_gdn_y = 0u;
    ext->cap_qsa_qg = ext->cap_qsa_kc = ext->cap_qsa_vc = ext->cap_qsa_sel = ext->cap_qsa_acc = 0u;
    ext->cap_moe_pr = ext->cap_sh_g = ext->cap_sh_u = ext->cap_sh_ey = 0u;
}

void kont_metal_qwen4_ext_layer_stats(const kont_metal_qwen4_ext_t *ext,
                                      uint64_t *out_gdn, uint64_t *out_qsa,
                                      uint64_t *out_moe_full) {
    if (out_gdn)      *out_gdn      = ext ? __atomic_load_n(&ext->gpu_gdn_fused_dispatches, __ATOMIC_RELAXED) : 0ULL;
    if (out_qsa)      *out_qsa      = ext ? __atomic_load_n(&ext->gpu_qsa_attn_fused_dispatches, __ATOMIC_RELAXED) : 0ULL;
    if (out_moe_full) *out_moe_full = ext ? __atomic_load_n(&ext->gpu_moe_full_fused_dispatches, __ATOMIC_RELAXED) : 0ULL;
}

/* =========================================================================
 * 2. Single-CommandBuffer Fused GDN Layer (qkv/z/a/b -> conv -> l2 -> rec -> o)
 * ========================================================================= */

int kont_metal_qwen4_encode_gdn_body(kont_metal_qwen4_ext_t *ext, const kont_qwen4_metal_ctx_t *ctx,
                                     id<MTLComputeCommandEncoder> enc, const kont_qwen4_gdn_desc_t *d,
                                     id<MTLBuffer> bx, id<MTLBuffer> bS, NSUInteger off_S,
                                     id<MTLBuffer> bconv, NSUInteger off_conv, id<MTLBuffer> bout) {
    if (!ext || !ctx || !enc || !d || !bx || !bS || !bconv || !bout) return 0;
    const uint32_t H = d->H, nk = d->nk, nv = d->nv, dk = d->dk, ck = d->ck;
    if (!H || !nk || !nv || !dk || !ck || (nv % nk) != 0u) return 0;
    if (!d->conv_w || !d->A_log || !d->dt_bias || !d->linear_norm_w) return 0;
    if ((uint64_t)(2u * nk + nv) * (uint64_t)dk > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qkv_d = (2u * nk + nv) * dk, vd = nv * dk;
    if ((size_t)qkv_d > (SIZE_MAX / sizeof(float)) / (size_t)ck) return 0;
    if (!ctx->pso_quant_matvec || !ctx->pso_gdn_conv_silu ||
        !ctx->pso_gdn_l2norm || !ctx->pso_gdn_recurrence) return 0;

    q4_wref_t wqkv = {0}, wz = {0}, wa = {0}, wb = {0}, wo = {0};
    if (!q4_lf_res(ext, d->q_qkv, d->w_qkv, qkv_d, H, &wqkv) ||
        !q4_lf_res(ext, d->q_z,   d->w_z,   vd,    H, &wz) ||
        !q4_lf_res(ext, d->q_a,   d->w_a,   nv,    H, &wa) ||
        !q4_lf_res(ext, d->q_b,   d->w_b,   nv,    H, &wb) ||
        !q4_lf_res(ext, d->q_o,   d->w_o,   H,     vd, &wo)) return 0;

    const size_t qkv_bytes  = (size_t)qkv_d * sizeof(float);
    const size_t vd_bytes   = (size_t)vd * sizeof(float);
    const size_t nv_bytes   = (size_t)nv * sizeof(float);
    const size_t dk_bytes   = (size_t)dk * sizeof(float);
    const size_t conv_bytes = (size_t)qkv_d * (size_t)ck * sizeof(float);

    id<MTLBuffer> bcw = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->conv_w, conv_bytes);
    id<MTLBuffer> bal = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->A_log, nv_bytes);
    id<MTLBuffer> bdt = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->dt_bias, nv_bytes);
    id<MTLBuffer> bnw = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->linear_norm_w, dk_bytes);
    if (!bcw || !bal || !bdt || !bnw) return 0;

    id<MTLBuffer> bqkv = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_qkv, &ext->cap_gdn_qkv, qkv_bytes, 1);
    id<MTLBuffer> bz   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_z,   &ext->cap_gdn_z,   vd_bytes, 1);
    id<MTLBuffer> ba   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_a,   &ext->cap_gdn_a,   nv_bytes, 1);
    id<MTLBuffer> bb   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_b,   &ext->cap_gdn_b,   nv_bytes, 1);
    id<MTLBuffer> by   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_y,   &ext->cap_gdn_y,   vd_bytes, 1);
    if (!bqkv || !bz || !ba || !bb || !by) return 0;

    kont_metal_qwen4_encode_quant_matvec(enc, ctx, wqkv.buf, wqkv.off, 0u, qkv_d, H, wqkv.dtype, wqkv.stride, bx, bqkv);
    kont_metal_qwen4_encode_quant_matvec(enc, ctx, wz.buf,   wz.off,   0u, vd,    H, wz.dtype,   wz.stride,   bx, bz);
    kont_metal_qwen4_encode_quant_matvec(enc, ctx, wa.buf,   wa.off,   0u, nv,    H, wa.dtype,   wa.stride,   bx, ba);
    kont_metal_qwen4_encode_quant_matvec(enc, ctx, wb.buf,   wb.off,   0u, nv,    H, wb.dtype,   wb.stride,   bx, bb);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_qwen4_gdn_conv_params_t pc = { qkv_d, ck, 0u, 0u };
    [enc setComputePipelineState:ctx->pso_gdn_conv_silu];
    [enc setBuffer:bqkv  offset:0        atIndex:0];
    [enc setBuffer:bconv offset:off_conv atIndex:1];
    [enc setBuffer:bcw   offset:0        atIndex:2];
    [enc setBytes:&pc length:sizeof(pc) atIndex:3];
    [enc dispatchThreadgroups:MTLSizeMake((qkv_d + 63u) / 64u, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_qwen4_gdn_l2_params_t pl = { nk, dk, d->rms_eps, 0u };
    [enc setComputePipelineState:ctx->pso_gdn_l2norm];
    [enc setBuffer:bqkv offset:0 atIndex:0];
    [enc setBytes:&pl length:sizeof(pl) atIndex:1];
    [enc dispatchThreadgroups:MTLSizeMake(nk, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_qwen4_gdn_rec_params_t pr = { nk, nv, dk, d->rms_eps };
    [enc setComputePipelineState:ctx->pso_gdn_recurrence];
    [enc setBuffer:bqkv offset:0     atIndex:0]; [enc setBuffer:bz  offset:0 atIndex:1];
    [enc setBuffer:ba   offset:0     atIndex:2]; [enc setBuffer:bb  offset:0 atIndex:3];
    [enc setBuffer:bal  offset:0     atIndex:4]; [enc setBuffer:bdt offset:0 atIndex:5];
    [enc setBuffer:bnw  offset:0     atIndex:6]; [enc setBuffer:bS  offset:off_S atIndex:7];
    [enc setBuffer:by   offset:0     atIndex:8]; [enc setBytes:&pr length:sizeof(pr) atIndex:9];
    [enc dispatchThreadgroups:MTLSizeMake(nv, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_metal_qwen4_encode_quant_matvec(enc, ctx, wo.buf, wo.off, 0u, H, vd, wo.dtype, wo.stride, by, bout);
    return 1;
}

int32_t kont_metal_qwen4_gdn_layer_exec(kont_metal_qwen4_ext_t *ext,
                                        const kont_qwen4_gdn_desc_t *desc,
                                        float *S_all, float *conv_buf,
                                        const float *x_H, float *out_H) {
    if (!ext || !desc || !S_all || !conv_buf || !x_H || !out_H) return 0;
    const uint32_t H = desc->H, nk = desc->nk, nv = desc->nv, dk = desc->dk, ck = desc->ck;
    if (!H || !nk || !nv || !dk || !ck || (nv % nk) != 0u) return 0;
    if ((uint64_t)(2u * nk + nv) * (uint64_t)dk > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qkv_d = (2u * nk + nv) * dk;
    if ((size_t)nv > (SIZE_MAX / sizeof(float)) / ((size_t)dk * (size_t)dk) ||
        (size_t)qkv_d > (SIZE_MAX / sizeof(float)) / (size_t)ck) return 0;

    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || ext->device != ctx->device) return 0;

        const size_t h_bytes    = (size_t)H * sizeof(float);
        const size_t s_bytes    = (size_t)nv * (size_t)dk * (size_t)dk * sizeof(float);
        const size_t conv_bytes = (size_t)qkv_d * (size_t)ck * sizeof(float);

        id<MTLBuffer> bS = nil, bconv = nil;
        NSUInteger off_S = 0u, off_conv = 0u;
        const int zc_S = kont_metal_qwen4_resolve_sess_slice(ext, S_all, s_bytes, &bS, &off_S);
        const int zc_c = kont_metal_qwen4_resolve_sess_slice(ext, conv_buf, conv_bytes, &bconv, &off_conv);
        if (!zc_S) bS    = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_S,    &ext->cap_gdn_S,    s_bytes, 1);
        if (!zc_c) bconv = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_gdn_conv, &ext->cap_gdn_conv, conv_bytes, 1);
        id<MTLBuffer> bx = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_x,    &ext->cap_lin_x,    h_bytes, 1);
        id<MTLBuffer> bo = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_out,  &ext->cap_lin_out,  h_bytes, 1);
        if (!bx || !bo || !bS || !bconv) return 0;

        memcpy(bx.contents, x_H, h_bytes);
        if (!zc_S) memcpy(bS.contents, S_all, s_bytes);
        if (!zc_c) memcpy(bconv.contents, conv_buf, conv_bytes);

        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        if (!kont_metal_qwen4_encode_gdn_body(ext, ctx, enc, desc, bx, bS, off_S, bconv, off_conv, bo)) {
            [enc endEncoding]; return 0;
        }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        if (!zc_S) memcpy(S_all, bS.contents, s_bytes);
        if (!zc_c) memcpy(conv_buf, bconv.contents, conv_bytes);
        memcpy(out_H, bo.contents, h_bytes);
        (void)__atomic_add_fetch(&ext->gpu_gdn_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

/* =========================================================================
 * 3. Single-CommandBuffer Fused QSA Sparse Attention + Output Projection
 * ========================================================================= */

int32_t kont_metal_qwen4_qsa_sparse_attn_exec(kont_metal_qwen4_ext_t *ext,
                                              const float *qg_2qd, const float *kc, const float *vc,
                                              const uint32_t *sel, uint32_t n_sel, uint32_t vlen,
                                              uint32_t nq, uint32_t nkv, uint32_t hd,
                                              const kont_qwen4_quant_mat_t *q_o, const float *w_o,
                                              uint32_t H, float *out_H) {
    if (!ext || !qg_2qd || !kc || !vc || !sel || !out_H ||
        !n_sel || !vlen || !nq || !nkv || !hd || !H || (nq % nkv) != 0u) return 0;
    if ((uint64_t)nq * (uint64_t)hd > (uint64_t)UINT32_MAX ||
        (uint64_t)nkv * (uint64_t)hd > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qd = nq * hd, kvd = nkv * hd;
    if ((size_t)vlen > (SIZE_MAX / sizeof(float)) / (size_t)kvd ||
        (size_t)qd > (SIZE_MAX / sizeof(float)) / 2u) return 0;
    for (uint32_t m = 0u; m < n_sel; ++m) {
        if (sel[m] >= vlen) return 0;
    }

    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || ext->device != ctx->device || !ctx->pso_qsa_sparse_attn || !ctx->pso_quant_matvec) return 0;

        q4_wref_t wo = {0};
        if (!q4_lf_res(ext, q_o, w_o, H, qd, &wo)) return 0;

        const size_t qg_bytes  = 2u * (size_t)qd * sizeof(float);
        const size_t kv_bytes  = (size_t)vlen * (size_t)kvd * sizeof(float);
        const size_t sel_bytes = (size_t)n_sel * sizeof(uint32_t);
        const size_t acc_bytes = (size_t)qd * sizeof(float);
        const size_t h_bytes   = (size_t)H * sizeof(float);

        id<MTLBuffer> bkc = nil, bvc = nil;
        NSUInteger off_kc = 0u, off_vc = 0u;
        const int zc_kc = kont_metal_qwen4_resolve_sess_slice(ext, kc, kv_bytes, &bkc, &off_kc);
        const int zc_vc = kont_metal_qwen4_resolve_sess_slice(ext, vc, kv_bytes, &bvc, &off_vc);
        if (!zc_kc) bkc = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_kc, &ext->cap_qsa_kc, kv_bytes, 1);
        if (!zc_vc) bvc = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_vc, &ext->cap_qsa_vc, kv_bytes, 1);
        id<MTLBuffer> bqg  = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_qg,  &ext->cap_qsa_qg,  qg_bytes, 1);
        id<MTLBuffer> bsel = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_sel, &ext->cap_qsa_sel, sel_bytes, 1);
        id<MTLBuffer> bacc = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_acc, &ext->cap_qsa_acc, acc_bytes, 1);
        id<MTLBuffer> bo   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_out, &ext->cap_lin_out, h_bytes, 1);
        if (!bqg || !bkc || !bvc || !bsel || !bacc || !bo) return 0;

        memcpy(bqg.contents, qg_2qd, qg_bytes);
        if (!zc_kc) memcpy(bkc.contents, kc, kv_bytes);
        if (!zc_vc) memcpy(bvc.contents, vc, kv_bytes);
        memcpy(bsel.contents, sel, sel_bytes);

        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;

        kont_qwen4_qsa_attn_params_t pa = { nq, nkv, hd, n_sel, 1.0f / sqrtf((float)hd), 0u, 0u, 0u };
        [enc setComputePipelineState:ctx->pso_qsa_sparse_attn];
        [enc setBuffer:bqg  offset:0      atIndex:0];
        [enc setBuffer:bkc  offset:off_kc atIndex:1];
        [enc setBuffer:bvc  offset:off_vc atIndex:2];
        [enc setBuffer:bsel offset:0      atIndex:3];
        [enc setBuffer:bacc offset:0      atIndex:4];
        [enc setBytes:&pa length:sizeof(pa) atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(nq, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        kont_metal_qwen4_encode_quant_matvec(enc, ctx, wo.buf, wo.off, 0u, H, qd, wo.dtype, wo.stride, bacc, bo);
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        memcpy(out_H, bo.contents, h_bytes);
        (void)__atomic_add_fetch(&ext->gpu_qsa_attn_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

/* =========================================================================
 * 4. Single-CommandBuffer Fused Full MoE (Router + Top-K + Routed + Shared)
 * ========================================================================= */

int kont_metal_qwen4_encode_moe_body(kont_metal_qwen4_ext_t *ext, const kont_qwen4_metal_ctx_t *ctx,
                                     id<MTLComputeCommandEncoder> enc, const kont_qwen4_moe_desc_t *d,
                                     id<MTLBuffer> bx, id<MTLBuffer> bout) {
    if (!ext || !ctx || !enc || !d || !bx || !bout || !d->sh_gate_scalar) return 0;
    const uint32_t H = d->H, E = d->E, K = d->K, mf = d->mf, sf = d->sf;
    if (!H || !E || !K || K > E || !mf || !sf) return 0;
    if ((uint64_t)E * (uint64_t)mf > (uint64_t)UINT32_MAX ||
        (uint64_t)E * (uint64_t)H  > (uint64_t)UINT32_MAX ||
        (size_t)K > (SIZE_MAX / sizeof(float)) / (size_t)mf) return 0;
    if (!ctx->pso_quant_matvec || !ctx->pso_moe_router_topk || !ctx->pso_silu_mul ||
        !ctx->pso_moe_gate_up_silu || !ctx->pso_moe_down_accum || !ctx->pso_moe_shared_accum) return 0;

    q4_wref_t wr = {0}, wg = {0}, wu = {0}, wd = {0}, wsg = {0}, wsu = {0}, wsd = {0};
    if (!q4_lf_res(ext, d->q_router,  d->router,  E,      H,  &wr) ||
        !q4_lf_res(ext, d->q_w_gate,  d->w_gate,  E * mf, H,  &wg) ||
        !q4_lf_res(ext, d->q_w_up,    d->w_up,    E * mf, H,  &wu) ||
        !q4_lf_res(ext, d->q_w_down,  d->w_down,  E * H,  mf, &wd) ||
        !q4_lf_res(ext, d->q_sh_gate, d->sh_gate, sf,     H,  &wsg) ||
        !q4_lf_res(ext, d->q_sh_up,   d->sh_up,   sf,     H,  &wsu) ||
        !q4_lf_res(ext, d->q_sh_down, d->sh_down, H,      sf, &wsd)) return 0;

    const size_t h_bytes   = (size_t)H * sizeof(float);
    const size_t e_bytes   = (size_t)E * sizeof(float);
    const size_t ids_bytes = (size_t)K * sizeof(uint32_t);
    const size_t w_bytes   = (size_t)K * sizeof(float);
    const size_t act_bytes = (size_t)K * (size_t)mf * sizeof(float);
    const size_t sf_bytes  = (size_t)sf * sizeof(float);

    id<MTLBuffer> bshs  = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->sh_gate_scalar, h_bytes);
    id<MTLBuffer> bpr   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_pr,  &ext->cap_moe_pr,  e_bytes, 1);
    id<MTLBuffer> bids  = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_ids, &ext->cap_moe_ids, ids_bytes, 1);
    id<MTLBuffer> bw    = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_w,   &ext->cap_moe_w,   w_bytes, 1);
    id<MTLBuffer> bact  = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_moe_act, &ext->cap_moe_act, act_bytes, 1);
    id<MTLBuffer> bshg  = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_sh_g,    &ext->cap_sh_g,    sf_bytes, 1);
    id<MTLBuffer> bshu  = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_sh_u,    &ext->cap_sh_u,    sf_bytes, 1);
    id<MTLBuffer> bshey = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_sh_ey,   &ext->cap_sh_ey,   h_bytes, 1);
    if (!bshs || !bpr || !bids || !bw || !bact || !bshg || !bshu || !bshey) return 0;

    kont_metal_qwen4_encode_quant_matvec(enc, ctx, wr.buf,  wr.off,  0u, E,  H, wr.dtype,  wr.stride,  bx, bpr);
    kont_metal_qwen4_encode_quant_matvec(enc, ctx, wsg.buf, wsg.off, 0u, sf, H, wsg.dtype, wsg.stride, bx, bshg);
    kont_metal_qwen4_encode_quant_matvec(enc, ctx, wsu.buf, wsu.off, 0u, sf, H, wsu.dtype, wsu.stride, bx, bshu);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_qwen4_moe_router_params_t prt = { E, K, 0u, 0u };
    qwen4_encode_3buf(enc, ctx->pso_moe_router_topk, bpr, bids, bw, &prt, sizeof(prt),
                      MTLSizeMake(1, 1, 1), MTLSizeMake(32, 1, 1));
    kont_qwen4_silu_mul_params_t psm = { sf, 0u, 0u, 0u };
    [enc setComputePipelineState:ctx->pso_silu_mul];
    [enc setBuffer:bshg offset:0 atIndex:0]; [enc setBuffer:bshu offset:0 atIndex:1];
    [enc setBytes:&psm length:sizeof(psm) atIndex:2];
    [enc dispatchThreadgroups:MTLSizeMake((sf + 127u) / 128u, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_metal_qwen4_encode_moe_gate_up(enc, ctx, wg.buf, wg.off, wg.dtype, wg.stride,
                                        wu.buf, wu.off, wu.dtype, wu.stride, bx, bids, bact, H, mf, K);
    kont_metal_qwen4_encode_quant_matvec(enc, ctx, wsd.buf, wsd.off, 0u, H, sf, wsd.dtype, wsd.stride, bshg, bshey);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_metal_qwen4_encode_moe_down(enc, ctx, wd.buf, wd.off, wd.dtype, wd.stride,
                                     bact, bids, bw, bout, H, mf, K);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

    kont_qwen4_moe_shared_accum_params_t psa = { H, 0u, 0u, 0u };
    [enc setComputePipelineState:ctx->pso_moe_shared_accum];
    [enc setBuffer:bshs  offset:0 atIndex:0]; [enc setBuffer:bx   offset:0 atIndex:1];
    [enc setBuffer:bshey offset:0 atIndex:2]; [enc setBuffer:bout offset:0 atIndex:3];
    [enc setBytes:&psa length:sizeof(psa) atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    return 1;
}

int32_t kont_metal_qwen4_moe_full_exec(kont_metal_qwen4_ext_t *ext,
                                       const kont_qwen4_moe_desc_t *desc,
                                       const float *x_H, float *out_H) {
    if (!ext || !desc || !x_H || !out_H || !desc->H) return 0;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || ext->device != ctx->device) return 0;
        const size_t h_bytes = (size_t)desc->H * sizeof(float);
        id<MTLBuffer> bx = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_x,   &ext->cap_lin_x,   h_bytes, 1);
        id<MTLBuffer> bo = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_out, &ext->cap_lin_out, h_bytes, 1);
        if (!bx || !bo) return 0;
        memcpy(bx.contents, x_H, h_bytes);

        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        if (!kont_metal_qwen4_encode_moe_body(ext, ctx, enc, desc, bx, bo)) { [enc endEncoding]; return 0; }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        memcpy(out_H, bo.contents, h_bytes);
        (void)__atomic_add_fetch(&ext->gpu_moe_full_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_moe_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

/* =========================================================================
 * 5. Hard-Gated GGUF Zero-Copy (`gguf_mmap_zero_copy == 1`) & Layer-Fusion Gate
 * ========================================================================= */

static int q4_lf_check_tol(const char *tag, uint32_t step, const float *got, const float *ref, size_t n, float tol) {
    float md = 0.0f;
    for (size_t i = 0u; i < n; ++i) {
        if (!isfinite(got[i]) || !isfinite(ref[i])) {
            fprintf(stderr, "[qwen4_metal_p6] %s step=%u non-finite at %zu\n", tag, step, i);
            return 0;
        }
        const float d = fabsf(got[i] - ref[i]);
        if (d > md) md = d;
    }
    if (md > tol) {
        fprintf(stderr, "[qwen4_metal_p6] %s step=%u max_diff=%g > tol=%g\n", tag, step, (double)md, (double)tol);
        return 0;
    }
    return 1;
}

static int q4_lf_verify_one_gguf(const kont_qwen4_metal_ctx_t *ctx, const char *path,
                                 const kont_qwen4_config_t *cfg, kont_dtype_t dtype,
                                 uint64_t seed, const char *tag) {
    if (!kont_qwen4_emit_synthetic_gguf(path, cfg, dtype, seed)) {
        fprintf(stderr, "[qwen4_metal_p6] %s emit_synthetic_gguf failed\n", tag);
        return 0;
    }
    kont_model_t *km = kont_model_load(path, "gguf", "auto", 16u);
    kont_qwen4_model_t *qm = kont_model_qwen4_handle(km);
    if (!km || !qm) {
        fprintf(stderr, "[qwen4_metal_p6] %s kont_model_load failed\n", tag);
        kont_model_destroy(km);
        return 0;
    }
    uint32_t qt = 0u; uint64_t qb = 0ULL, f32b = 0ULL;
    kont_qwen4_model_quant_stats(qm, &qt, &qb, &f32b);

    kont_metal_qwen4_ext_t *ext = kont_metal_qwen4_ext_create(ctx->device, qm);
    kont_qwen4_session_t *sc = kont_qwen4_session_create(qm, 32u);
    kont_qwen4_session_t *s1 = kont_qwen4_session_create(qm, 32u);
    kont_qwen4_session_t *s2 = kont_qwen4_session_create(qm, 32u);
    int ok = (qt > 0u && qb > 0ULL && f32b == 0ULL && ext && sc && s1 && s2);

    uint8_t gguf_zc = 0u;
    if (ok) {
        kont_metal_qwen4_ext_quant_stats(ext, NULL, NULL, &gguf_zc);
        if (gguf_zc != 1u) {
            fprintf(stderr, "[qwen4_metal_p6] %s HARD-GATE FAIL: gguf_mmap_zero_copy=%u != 1\n", tag, (unsigned)gguf_zc);
            ok = 0;
        }
    }

    static const int32_t toks[6] = { 3, 17, 42, 9, 65, 11 };
    float hc[64], h1[64], h2[64], lc[128], l1[128], l2[128];
    for (uint32_t t = 0u; ok && t < 6u; ++t) {
        const int32_t tc = kont_qwen4_forward_step_f32(qm, sc, toks[t], hc, lc);
        const int32_t t1 = kont_metal_qwen4_forward_step_with_ext(ext, qm, s1, toks[t], h1, l1);
        const int32_t t2 = kont_metal_qwen4_forward_step_with_ext(ext, qm, s2, toks[t], h2, l2);
        if (tc < 0 || t1 != tc || t2 != tc ||
            !q4_lf_check_tol(tag, t, h1, hc, 64u, 1e-4f) ||
            !q4_lf_check_tol(tag, t, l1, lc, 128u, 1e-4f) ||
            memcmp(h1, h2, sizeof(h1)) != 0 || memcmp(l1, l2, sizeof(l1)) != 0) {
            fprintf(stderr, "[qwen4_metal_p6] %s step=%u parity/0ulp fail cpu=%d g1=%d g2=%d\n", tag, t, tc, t1, t2);
            ok = 0;
        }
    }

    if (ok) {
        uint64_t hits = 0ULL, allocs = 0ULL, gdn_f = 0ULL, qsa_f = 0ULL, moe_ff = 0ULL;
        kont_metal_qwen4_ext_stats(ext, &hits, &allocs, NULL);
        kont_metal_qwen4_ext_quant_stats(ext, NULL, NULL, &gguf_zc);
        kont_metal_qwen4_ext_layer_stats(ext, &gdn_f, &qsa_f, &moe_ff);
        if (gguf_zc != 1u || hits == 0ULL || allocs != 0ULL ||
            gdn_f == 0ULL || qsa_f == 0ULL || moe_ff == 0ULL) {
            fprintf(stderr, "[qwen4_metal_p6] %s telemetry fail: zc=%u hits=%llu allocs=%llu gdn=%llu qsa=%llu moe=%llu\n",
                    tag, (unsigned)gguf_zc, (unsigned long long)hits, (unsigned long long)allocs,
                    (unsigned long long)gdn_f, (unsigned long long)qsa_f, (unsigned long long)moe_ff);
            ok = 0;
        }
    }

    kont_qwen4_session_destroy(s2);
    kont_qwen4_session_destroy(s1);
    kont_qwen4_session_destroy(sc);
    kont_metal_qwen4_ext_destroy(ext);
    kont_model_destroy(km);
    return ok;
}

int32_t kont_metal_qwen4_verify_gguf_zerocopy_and_layer_fuse(void) {
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx) return 0;

        char dir_tmpl[] = "/tmp/kont_q4_p6_XXXXXX";
        if (!mkdtemp(dir_tmpl)) return 0;

        char p_q4[256], p_mx[256];
        const int n1 = snprintf(p_q4, sizeof(p_q4), "%s/qwen4_p6_q4_0.gguf", dir_tmpl);
        const int n2 = snprintf(p_mx, sizeof(p_mx), "%s/qwen4_p6_mxfp4.gguf", dir_tmpl);
        int ok = (n1 > 0 && (size_t)n1 < sizeof(p_q4) && n2 > 0 && (size_t)n2 < sizeof(p_mx));

        const kont_qwen4_config_t cfg = {
            4u, 64u, KONT_QWEN4_HC_COUNT, 32u, 1, 16u, KONT_QWEN4_PLE_DEFAULT_SEED,
            4u, 2u, 32u, 16u, KONT_QWEN4_QSA_COMPRESS_RATIO, 4u, 32u, 8u, 1u, 0u,
            2u, 4u, 32u, 4u, 8u, 2u, 64u, 64u, 128u, 127LL, 1e-6f, 1e7f, 1u, { 0u, 0u, 0u, 1u }
        };
        if (ok) ok = q4_lf_verify_one_gguf(ctx, p_q4, &cfg, KONT_DTYPE_Q4_0,  0x600D4001ULL, "gguf_q4_0");
        if (ok) ok = q4_lf_verify_one_gguf(ctx, p_mx, &cfg, KONT_DTYPE_MXFP4, 0x600D4002ULL, "gguf_mxfp4");

        (void)unlink(p_q4);
        (void)unlink(p_mx);
        (void)rmdir(dir_tmpl);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
