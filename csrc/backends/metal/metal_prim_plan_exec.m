/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Blind Apple Silicon Metal Plan-VM Primitive Executor:
 * - Executor lifecycle (resident weight pre-warm, zero-copy PLE table wrap,
 *   automatic GPU-resident MTP attach/detach),
 * - Single-CB multi-layer GDN+MoE super-run, single-CB QSA prep & 12-kernel
 *   QSA post-MoE fusion,
 * - Plan Bytecode driven `kont_metal_prim_submit_slot` invoking
 *   `kont_qwen4_forward_step_plan_f32(..., plan->plan_bytecode, ...)`.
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

#include "metal_internal.h"
#include "kont_qwen4_engine.h"
#include "metal_prim_internal.h"

/* =========================================================================
 * 1. Live Per-Kernel GPU Dispatch Telemetry & Executor Lifecycle
 * ========================================================================= */

static kont_prim_metal_counts_t g_prim_metal_counts;
static _Thread_local kont_metal_prim_exec_t *t_active_prim_exec        = NULL;
static _Thread_local kont_metal_prim_exec_t *t_last_attached_prim_exec = NULL;

static inline void prim_cnt_inc(uint64_t *slot) { (void)__atomic_add_fetch(slot, 1ULL, __ATOMIC_RELAXED); }

kont_prim_metal_counts_t kont_metal_prim_counts_snapshot(void) {
    return (kont_prim_metal_counts_t){
        __atomic_load_n(&g_prim_metal_counts.rmsnorm_zc, __ATOMIC_RELAXED),
        __atomic_load_n(&g_prim_metal_counts.hc_pre_mix, __ATOMIC_RELAXED),
        __atomic_load_n(&g_prim_metal_counts.hc_post_inject, __ATOMIC_RELAXED),
        __atomic_load_n(&g_prim_metal_counts.qsa_compress, __ATOMIC_RELAXED),
        __atomic_load_n(&g_prim_metal_counts.qsa_score, __ATOMIC_RELAXED),
        __atomic_load_n(&g_prim_metal_counts.ple_gather, __ATOMIC_RELAXED),
    };
}

kont_metal_prim_exec_t *kont_metal_prim_get_active_exec(void) { return t_active_prim_exec; }
void kont_metal_prim_set_active_exec(kont_metal_prim_exec_t *ex) { t_active_prim_exec = ex; }
kont_metal_prim_exec_t *kont_metal_prim_last_attached_exec(void) { return t_last_attached_prim_exec; }
void kont_metal_prim_clear_last_attached_exec(void) { t_last_attached_prim_exec = NULL; }

static int prim_name_is_gpu_resident_weight(const char *name) {
    return name && (strstr(name, ".hc_attn_") || strstr(name, ".hc_moe_") ||
                    strstr(name, "hyper_connection_mixer.") || strstr(name, ".q_norm.weight") ||
                    strstr(name, ".k_norm.weight") || strstr(name, ".index_q_ln.weight") ||
                    strstr(name, ".index_k_ln.weight") || strstr(name, "mtp.") ||
                    strstr(name, ".linear_attn.") || strstr(name, ".shared_expert_gate.weight") ||
                    strstr(name, "_proj.weight") || strstr(name, ".proj.weight") ||
                    strstr(name, ".router.weight") || strstr(name, "lm_head.weight"));
}

static int32_t prim_visit_upload_cb(void *ctx, const char *name, float *data, uint32_t rank, const uint32_t shape[3]) {
    kont_metal_prim_exec_t *ex = (kont_metal_prim_exec_t *)ctx;
    if (!ex || !data || rank < 1u || rank > 3u || !prim_name_is_gpu_resident_weight(name)) return 1;
    const size_t n = (size_t)shape[0] * (rank >= 2u ? (size_t)shape[1] : 1u) * (rank >= 3u ? (size_t)shape[2] : 1u);
    if (!n || n > (SIZE_MAX / sizeof(float))) return 0;
    id<MTLBuffer> b = kont_metal_prim_wrap_or_copy(ex->device, data, n * sizeof(float), NULL);
    return (b && kont_metal_prim_insert_weight(ex, data, n * sizeof(float), b)) ? 1 : 0;
}
static int32_t prim_resident_mtp_cb(void *accel_ctx, struct kont_qwen4_model *model,
                                    const struct kont_qwen4_session *sess, const float *last_hidden_H,
                                    int32_t last_tok, uint32_t K, int32_t *out_draft_toks, uint32_t *out_ple_prefetches) {
    kont_metal_prim_exec_t *ex = (kont_metal_prim_exec_t *)accel_ctx;
    if (!ex || !model || !sess || !last_hidden_H || !out_draft_toks || !K || !kont_metal_prim_get_ctx()) return -1;
    kont_metal_prim_exec_t *prev = t_active_prim_exec; t_active_prim_exec = ex;
    const int32_t r = kont_qwen4_mtp_draft_with_ple_prefetch_accel(
        model, sess, last_hidden_H, last_tok, K, kont_metal_prim_get_ops(), out_draft_toks, out_ple_prefetches);
    t_active_prim_exec = prev;
    if (r > 0) (void)__atomic_add_fetch(&ex->gpu_mtp_draft_dispatches, 1ULL, __ATOMIC_RELAXED);
    return r;
}

kont_metal_prim_exec_t *kont_metal_prim_exec_create(id<MTLDevice> dev, kont_qwen4_model_t *qm) {
    if (!qm) return NULL;
    const kont_metal_prim_ctx_t *pctx = kont_metal_prim_get_ctx();
    const kont_qwen4_config_t *cfg = kont_qwen4_model_config(qm);
    if (!pctx || !cfg) return NULL;
    id<MTLDevice> use_dev = dev ? dev : pctx->device;
    if (!use_dev) return NULL;

    @autoreleasepool {
        kont_metal_prim_exec_t *ex = (kont_metal_prim_exec_t *)calloc(1u, sizeof(*ex));
        if (!ex) return NULL;
        ex->device = use_dev;
        if (!kont_qwen4_model_visit_weights(qm, prim_visit_upload_cb, ex)) { kont_metal_prim_exec_destroy(ex); return NULL; }

        const uint16_t *ple_bf16 = NULL; uint64_t ple_rows = 0ULL;
        if (cfg->ple_layer_id >= 0 && kont_qwen4_model_ple_backing(qm, &ple_bf16, &ple_rows) &&
            ple_bf16 && ple_rows > 0ULL && cfg->ple_head_dim > 0u) {
            const size_t rb = (size_t)cfg->ple_head_dim * sizeof(uint16_t);
            if (ple_rows > (uint64_t)(SIZE_MAX / rb)) { kont_metal_prim_exec_destroy(ex); return NULL; }
            const size_t pb = (size_t)ple_rows * rb;
            ex->buf_ple_table = kont_metal_prim_wrap_or_copy(ex->device, ple_bf16, pb, &ex->ple_zero_copy);
            if (!ex->buf_ple_table) { kont_metal_prim_exec_destroy(ex); return NULL; }
            ex->ple_ptr = ple_bf16; ex->ple_bytes = pb;
        }

        const uint32_t H = cfg->hidden_dim, idx_d = cfg->qsa_idx_dim ? cfg->qsa_idx_dim : 16u;
        const uint32_t idx_h = cfg->qsa_idx_heads ? cfg->qsa_idx_heads : 1u, ple_hd = cfg->ple_head_dim ? cfg->ple_head_dim : 8u;
        uint32_t max_norm = (cfg->head_dim > H) ? cfg->head_dim : H;
        if (cfg->qsa_idx_dim > max_norm) max_norm = cfg->qsa_idx_dim;
        const uint32_t h4_el = (4u * H > max_norm) ? (4u * H) : max_norm;
        const uint32_t b_blks = cfg->qsa_budget / KONT_QWEN4_QSA_COMPRESS_RATIO;
        const uint32_t init_G = (b_blks * 2u > 256u) ? (b_blks * 2u) : 256u;

        ex->buf_alpha_4  = prim_buf_empty(ex->device, 4u * sizeof(float));
        ex->buf_ple_rows = prim_buf_empty(ex->device, (size_t)KONT_QWEN4_PLE_TOTAL_HEADS * sizeof(uint64_t));
        if (!ex->buf_alpha_4 || !ex->buf_ple_rows ||
            !kont_metal_prim_ensure_scratch(ex, &ex->buf_h_4H,    &ex->cap_h_4H,    (size_t)h4_el * sizeof(float), 0) ||
            !kont_metal_prim_ensure_scratch(ex, &ex->buf_x_H,     &ex->cap_x_H,     (size_t)H * sizeof(float), 0) ||
            !kont_metal_prim_ensure_scratch(ex, &ex->buf_y_H,     &ex->cap_y_H,     (size_t)max_norm * sizeof(float), 0) ||
            !kont_metal_prim_ensure_scratch(ex, &ex->buf_k4,      &ex->cap_k4,      4u * (size_t)idx_d * sizeof(float), 0) ||
            !kont_metal_prim_ensure_scratch(ex, &ex->buf_kbars,   &ex->cap_kbars,   (size_t)init_G * idx_d * sizeof(float), 0) ||
            !kont_metal_prim_ensure_scratch(ex, &ex->buf_q_idx,   &ex->cap_q_idx,   (size_t)idx_h * idx_d * sizeof(float), 0) ||
            !kont_metal_prim_ensure_scratch(ex, &ex->buf_scores,  &ex->cap_scores,  (size_t)init_G * sizeof(float), 0) ||
            !kont_metal_prim_ensure_scratch(ex, &ex->buf_ple_out, &ex->cap_ple_out, (size_t)KONT_QWEN4_PLE_TOTAL_HEADS * ple_hd * sizeof(float), 0)) {
            kont_metal_prim_exec_destroy(ex);
            return NULL;
        }
        kont_metal_prim_quant_init(ex, qm);
        ex->owner_qm = qm;
        kont_qwen4_model_set_resident_mtp(qm, ex, prim_resident_mtp_cb);
        t_last_attached_prim_exec = ex;
        return ex;
    }
}

void kont_metal_prim_exec_destroy(kont_metal_prim_exec_t *ex) {
    if (!ex) return;
    @autoreleasepool {
        if (ex->owner_qm) { kont_qwen4_model_set_resident_mtp(ex->owner_qm, NULL, NULL); ex->owner_qm = NULL; }
        if (t_last_attached_prim_exec == ex) t_last_attached_prim_exec = NULL;
        kont_metal_prim_sess_bind_buf(ex, NULL, 0u);
        kont_metal_prim_quant_destroy(ex);
        if (ex->w_bufs) { for (uint32_t i = 0u; i < ex->w_buf_count; ++i) ex->w_bufs[i] = nil; free(ex->w_bufs); }
        free(ex->w_tab);
        ex->buf_ple_table = nil; ex->buf_h_4H = nil; ex->buf_x_H = nil; ex->buf_y_H = nil;
        ex->buf_alpha_4 = nil; ex->buf_k4 = nil; ex->buf_kbars = nil; ex->buf_q_idx = nil;
        ex->buf_scores = nil; ex->buf_ple_rows = nil; ex->buf_ple_out = nil; ex->device = nil;
        free(ex);
    }
}

void kont_metal_prim_exec_stats(const kont_metal_prim_exec_t *ex, uint64_t *out_hits,
                                uint64_t *out_allocs, uint8_t *out_ple_zc) {
    if (out_hits)   *out_hits   = ex ? __atomic_load_n(&ex->resident_buf_hits, __ATOMIC_RELAXED) : 0ULL;
    if (out_allocs) *out_allocs = ex ? __atomic_load_n(&ex->per_step_buf_allocs, __ATOMIC_RELAXED) : 0ULL;
    if (out_ple_zc) *out_ple_zc = ex ? ex->ple_zero_copy : 0u;
}

/* =========================================================================
 * 2. Single-CB Multi-Layer GDN+MoE Super-Run, QSA Prep & QSA Post-MoE Fusion
 * ========================================================================= */

typedef struct { id<MTLBuffer> nw, wd, wu, wi; } prim_hc_bufs_t;

static int prim_lookup_hc_bufs(kont_metal_prim_exec_t *ex, const kont_qwen4_hc_desc_t *hc,
                               uint32_t H, uint32_t lowrank, prim_hc_bufs_t *out) {
    const size_t h4_b = 4u * (size_t)H * sizeof(float), wd_b = (size_t)lowrank * h4_b;
    out->nw = kont_metal_prim_lookup_or_cache_weight(ex, hc->hc_norm,  h4_b);
    out->wd = kont_metal_prim_lookup_or_cache_weight(ex, hc->w_down,   wd_b);
    out->wu = kont_metal_prim_lookup_or_cache_weight(ex, hc->w_up,     wd_b);
    out->wi = kont_metal_prim_lookup_or_cache_weight(ex, hc->w_inject, 4u * h4_b);
    return (out->nw && out->wd && out->wu && out->wi) ? 1 : 0;
}

static int prim_validate_gdn_moe(const kont_qwen4_hc_desc_t *ahc, const kont_qwen4_gdn_desc_t *gdn,
                                 const kont_qwen4_hc_desc_t *mhc, const kont_qwen4_moe_desc_t *moe,
                                 uint32_t H, size_t *out_s_b, size_t *out_conv_b) {
    if (!ahc || !gdn || !mhc || !moe || gdn->H != H || moe->H != H) return 0;
    if (!ahc->hc_norm || !ahc->w_down || !ahc->w_up || !ahc->w_inject ||
        !mhc->hc_norm || !mhc->w_down || !mhc->w_up || !mhc->w_inject) return 0;
    const uint32_t nk = gdn->nk, nv = gdn->nv, dk = gdn->dk, ck = gdn->ck;
    if (!nk || !nv || !dk || !ck || (nv % nk) != 0u || (uint64_t)(2u * nk + nv) * (uint64_t)dk > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qkv_d = (2u * nk + nv) * dk;
    if ((size_t)nv > (SIZE_MAX / sizeof(float)) / ((size_t)dk * (size_t)dk) ||
        (size_t)qkv_d > (SIZE_MAX / sizeof(float)) / (size_t)ck) return 0;
    *out_s_b    = (size_t)nv * (size_t)dk * (size_t)dk * sizeof(float);
    *out_conv_b = (size_t)qkv_d * (size_t)ck * sizeof(float);
    return 1;
}

static int prim_encode_gdn_moe_layer(kont_metal_prim_exec_t *ex, const kont_metal_prim_ctx_t *ctx,
                                     id<MTLComputeCommandEncoder> enc,
                                     const kont_qwen4_hc_desc_t *ahc, const kont_qwen4_gdn_desc_t *gdn,
                                     const kont_qwen4_hc_desc_t *mhc, const kont_qwen4_moe_desc_t *moe,
                                     id<MTLBuffer> bh, id<MTLBuffer> bx, id<MTLBuffer> bo, id<MTLBuffer> ba,
                                     id<MTLBuffer> bS, NSUInteger off_S, id<MTLBuffer> bconv, NSUInteger off_conv,
                                     uint32_t H, uint32_t lowrank, float eps) {
    prim_hc_bufs_t a = {0}, m = {0};
    if (!prim_lookup_hc_bufs(ex, ahc, H, lowrank, &a) || !prim_lookup_hc_bufs(ex, mhc, H, lowrank, &m)) return 0;
    const MTLSize post_grid = MTLSizeMake((4u * H + 255u) / 256u, 1, 1), post_tg = MTLSizeMake(256, 1, 1);
    kont_prim_hc_pre_mix_params_t p_pre      = { 1u, H, lowrank, 1u, eps, 0u, 0u, 0u };
    kont_prim_hc_post_inject_params_t p_post = { 1u, H, 0u, 0u };

    prim_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, a.nw, a.wd, a.wu, a.wi, bx, ba, &p_pre);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    if (!kont_metal_prim_encode_gdn_body(ex, ctx, enc, gdn, bx, bS, off_S, bconv, off_conv, bo)) return 0;
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    prim_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &p_post, sizeof(p_post), post_grid, post_tg);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    prim_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, m.nw, m.wd, m.wu, m.wi, bx, ba, &p_pre);
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    if (!kont_metal_prim_encode_moe_body(ex, ctx, enc, moe, bx, bo)) return 0;
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    prim_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &p_post, sizeof(p_post), post_grid, post_tg);
    return 1;
}

static int32_t prim_gdn_moe_run_impl(kont_metal_prim_exec_t *ex, const kont_qwen4_gdn_moe_layer_item_t *items,
                                     uint32_t n_layers, float *h_4H, uint32_t H, uint32_t lowrank, float eps, int is_run) {
    if (!ex || !items || !h_4H || !n_layers || n_layers > KONT_QWEN4_MAX_LAYERS || !H || !lowrank || lowrank > 512u) return 0;
    if ((size_t)H > SIZE_MAX / (16u * sizeof(float))) return 0;
    const size_t x_b = (size_t)H * sizeof(float), h4_b = 4u * x_b;
    if ((size_t)lowrank > SIZE_MAX / h4_b) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx || ex->device != ctx->device || !ctx->pso_hc_pre_mix || !ctx->pso_hc_post_inject) return 0;
        if (is_run && !ex->buf_sess_state) return 0;
        NSUInteger off_S[KONT_QWEN4_MAX_LAYERS], off_conv[KONT_QWEN4_MAX_LAYERS];
        id<MTLBuffer> bS_single = nil, bconv_single = nil;
        int zc_S0 = 1, zc_c0 = 1;
        size_t s0_b = 0u, c0_b = 0u;
        for (uint32_t li = 0u; li < n_layers; ++li) {
            const kont_qwen4_gdn_moe_layer_item_t *it = &items[li];
            size_t s_b = 0u, conv_b = 0u;
            if (!it->S_all || !it->conv_buf ||
                !prim_validate_gdn_moe(&it->attn_hc, &it->gdn, &it->mlp_hc, &it->moe, H, &s_b, &conv_b)) return 0;
            id<MTLBuffer> bs_t = nil, bc_t = nil;
            const int ok_s = kont_metal_prim_resolve_sess_slice(ex, it->S_all, s_b, &bs_t, &off_S[li]);
            const int ok_c = kont_metal_prim_resolve_sess_slice(ex, it->conv_buf, conv_b, &bc_t, &off_conv[li]);
            if (is_run) {
                if (!ok_s || !ok_c || bs_t != ex->buf_sess_state || bc_t != ex->buf_sess_state) return 0;
            } else {
                s0_b = s_b; c0_b = conv_b; zc_S0 = ok_s; zc_c0 = ok_c;
                bS_single    = ok_s ? bs_t : kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_S,    &ex->cap_gdn_S,    s_b,    1);
                bconv_single = ok_c ? bc_t : kont_metal_prim_ensure_scratch(ex, &ex->buf_gdn_conv, &ex->cap_gdn_conv, conv_b, 1);
                if (!ok_s) off_S[0] = 0u;
                if (!ok_c) off_conv[0] = 0u;
            }
        }
        id<MTLBuffer> bh = kont_metal_prim_ensure_scratch(ex, &ex->buf_h_4H,    &ex->cap_h_4H,    h4_b, 1);
        id<MTLBuffer> bx = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_x,   &ex->cap_lin_x,   x_b,  1);
        id<MTLBuffer> bo = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_out, &ex->cap_lin_out, x_b,  1);
        if (!bh || !bx || !bo || !ex->buf_alpha_4 || (!is_run && (!bS_single || !bconv_single))) return 0;
        memcpy(bh.contents, h_4H, h4_b);
        if (!is_run && !zc_S0) memcpy(bS_single.contents, items[0].S_all, s0_b);
        if (!is_run && !zc_c0) memcpy(bconv_single.contents, items[0].conv_buf, c0_b);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        for (uint32_t li = 0u; li < n_layers; ++li) {
            if (li > 0u) [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            const kont_qwen4_gdn_moe_layer_item_t *it = &items[li];
            id<MTLBuffer> bS_use = is_run ? ex->buf_sess_state : bS_single;
            id<MTLBuffer> bc_use = is_run ? ex->buf_sess_state : bconv_single;
            if (!prim_encode_gdn_moe_layer(ex, ctx, enc, &it->attn_hc, &it->gdn, &it->mlp_hc, &it->moe,
                                           bh, bx, bo, ex->buf_alpha_4, bS_use, off_S[li], bc_use, off_conv[li],
                                           H, lowrank, eps)) { [enc endEncoding]; return 0; }
        }
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(h_4H, bh.contents, h4_b);
        if (!is_run && !zc_S0) memcpy(items[0].S_all, bS_single.contents, s0_b);
        if (!is_run && !zc_c0) memcpy(items[0].conv_buf, bconv_single.contents, c0_b);
        if (is_run) (void)__atomic_add_fetch(&ex->gpu_gdn_run_super_cb_dispatches, 1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ex->gpu_gdn_moe_full_layer_dispatches, (uint64_t)n_layers, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ex->gpu_gdn_fused_dispatches,          (uint64_t)n_layers, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ex->gpu_moe_full_fused_dispatches,     (uint64_t)n_layers, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ex->gpu_moe_fused_dispatches,          (uint64_t)n_layers, __ATOMIC_RELAXED);
        return 1;
    }
}

static inline void prim_encode_head_norm_rope(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pso,
                                              id<MTLBuffer> bx, id<MTLBuffer> bw, const kont_prim_qsa_head_norm_rope_params_t *p) {
    [enc setComputePipelineState:pso];
    [enc setBuffer:bx offset:0 atIndex:0]; [enc setBuffer:bw offset:0 atIndex:1]; [enc setBytes:p length:sizeof(*p) atIndex:2];
    [enc dispatchThreadgroups:MTLSizeMake(p->n_heads, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
}

static int32_t prim_qsa_prep_exec(kont_metal_prim_exec_t *ex, const kont_qwen4_qsa_prep_desc_t *d,
                                  const float *x_H, float *qg_2qd, float *kc_pos, float *vc_pos,
                                  float *iq_out, float *kt_pos) {
    if (!ex || !d || !x_H || !qg_2qd || !kc_pos || !vc_pos || !iq_out || !kt_pos || !d->q_norm || !d->k_norm || !d->index_q_ln) return 0;
    const uint32_t H = d->H, nq = d->nq, nkv = d->nkv, hd = d->hd, ih = d->idx_heads, idim = d->idx_dim;
    if (!H || !nq || !nkv || !hd || !ih || !idim ||
        (uint64_t)nq * (uint64_t)hd > (uint64_t)(UINT32_MAX / 2u) ||
        (uint64_t)nkv * (uint64_t)hd > (uint64_t)UINT32_MAX ||
        (uint64_t)(ih + 1u) * (uint64_t)idim > (uint64_t)UINT32_MAX) return 0;
    const uint32_t qd = nq * hd, kvd = nkv * hd, iqk = (ih + 1u) * idim;
    if ((size_t)H > SIZE_MAX / sizeof(float) || (size_t)(2u * qd) > SIZE_MAX / sizeof(float) ||
        (size_t)kvd > SIZE_MAX / sizeof(float) || (size_t)iqk > SIZE_MAX / sizeof(float)) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx || ex->device != ctx->device || !ctx->pso_quant_matvec || !ctx->pso_qsa_head_norm_rope) return 0;
        const kont_qwen4_quant_mat_t *qm[4] = { d->q_q, d->q_k, d->q_v, d->q_iqk };
        const float *fw[4] = { d->w_q, d->w_k, d->w_v, d->w_iqk };
        const uint32_t rn[4] = { 2u * qd, kvd, kvd, iqk };
        id<MTLBuffer> wb[4] = { nil, nil, nil, nil }; uint64_t wo[4] = {0}; uint32_t wd[4] = {0}, ws[4] = {0};
        for (int i = 0; i < 4; ++i)
            if (!kont_metal_prim_resolve_weight(ex, qm[i], fw[i], rn[i], H, &wb[i], &wo[i], &wd[i], &ws[i])) return 0;
        id<MTLBuffer> bqn  = kont_metal_prim_lookup_or_cache_weight(ex, d->q_norm,     (size_t)hd   * sizeof(float));
        id<MTLBuffer> bkn  = kont_metal_prim_lookup_or_cache_weight(ex, d->k_norm,     (size_t)hd   * sizeof(float));
        id<MTLBuffer> biqn = kont_metal_prim_lookup_or_cache_weight(ex, d->index_q_ln, (size_t)idim * sizeof(float));
        const size_t x_b = (size_t)H * sizeof(float), qg_b = 2u * (size_t)qd * sizeof(float);
        const size_t kv_b = (size_t)kvd * sizeof(float), iqk_b = (size_t)iqk * sizeof(float);
        id<MTLBuffer> bx  = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_x,     &ex->cap_lin_x,     x_b,   1);
        id<MTLBuffer> out[4] = {
            kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_qg,    &ex->cap_qsa_qg,    qg_b,  1),
            kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_k_pos, &ex->cap_qsa_k_pos, kv_b,  1),
            kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_v_pos, &ex->cap_qsa_v_pos, kv_b,  1),
            kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_iq,    &ex->cap_qsa_iq,    iqk_b, 1),
        };
        if (!bqn || !bkn || !biqn || !bx || !out[0] || !out[1] || !out[2] || !out[3]) return 0;
        memcpy(bx.contents, x_H, x_b);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        for (int i = 0; i < 4; ++i) kont_metal_prim_encode_quant_matvec(enc, ctx, wb[i], wo[i], 0u, rn[i], H, wd[i], ws[i], bx, out[i]);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        const kont_prim_qsa_head_norm_rope_params_t pq  = { nq,  hd,   2u * hd, d->rotary_dim, d->pos, d->rope_theta, d->rms_eps, 0u };
        const kont_prim_qsa_head_norm_rope_params_t pk  = { nkv, hd,   hd,      d->rotary_dim, d->pos, d->rope_theta, d->rms_eps, 0u };
        const kont_prim_qsa_head_norm_rope_params_t piq = { ih,  idim, idim,    d->rotary_dim, d->pos, d->rope_theta, d->rms_eps, 0u };
        prim_encode_head_norm_rope(enc, ctx->pso_qsa_head_norm_rope, out[0], bqn,  &pq);
        prim_encode_head_norm_rope(enc, ctx->pso_qsa_head_norm_rope, out[1], bkn,  &pk);
        prim_encode_head_norm_rope(enc, ctx->pso_qsa_head_norm_rope, out[3], biqn, &piq);
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(qg_2qd, out[0].contents, qg_b); memcpy(kc_pos, out[1].contents, kv_b);
        memcpy(vc_pos, out[2].contents, kv_b); memcpy(iq_out, out[3].contents, iqk_b);
        memcpy(kt_pos, iq_out + (size_t)ih * (size_t)idim, (size_t)idim * sizeof(float));
        (void)__atomic_add_fetch(&ex->gpu_qsa_prep_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

static int32_t prim_qsa_post_moe_exec(kont_metal_prim_exec_t *ex, const kont_qwen4_qsa_post_moe_desc_t *d, float *h_4H) {
    if (!ex || !d || !h_4H || !d->qg_2qd || !d->kc || !d->vc || !d->sel || !d->alpha_attn_4) return 0;
    if (!d->mlp_hc.hc_norm || !d->mlp_hc.w_down || !d->mlp_hc.w_up || !d->mlp_hc.w_inject) return 0;
    const uint32_t n_sel = d->n_sel, vlen = d->vlen, nq = d->nq, nkv = d->nkv, hd = d->hd, H = d->H, lowrank = d->lowrank;
    if (!n_sel || !vlen || !nq || !nkv || !hd || !H || !lowrank || lowrank > 512u || (nq % nkv) != 0u || d->moe.H != H) return 0;
    if ((uint64_t)nq * (uint64_t)hd > (uint64_t)UINT32_MAX || (uint64_t)nkv * (uint64_t)hd > (uint64_t)UINT32_MAX ||
        (size_t)H > SIZE_MAX / (16u * sizeof(float))) return 0;
    const uint32_t qd = nq * hd, kvd = nkv * hd;
    const size_t x_b = (size_t)H * sizeof(float), h4_b = 4u * x_b;
    if ((size_t)vlen > (SIZE_MAX / sizeof(float)) / (size_t)kvd || (size_t)qd > (SIZE_MAX / sizeof(float)) / 2u ||
        (size_t)lowrank > SIZE_MAX / h4_b) return 0;
    for (uint32_t m = 0u; m < n_sel; ++m) if (d->sel[m] >= vlen) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx || ex->device != ctx->device || !ctx->pso_qsa_sparse_attn ||
            !ctx->pso_quant_matvec || !ctx->pso_hc_pre_mix || !ctx->pso_hc_post_inject) return 0;
        id<MTLBuffer> wo_buf = nil; uint64_t wo_off = 0ULL; uint32_t wo_dt = 0u, wo_rs = 0u;
        prim_hc_bufs_t mhc = {0};
        if (!kont_metal_prim_resolve_weight(ex, d->q_o, d->w_o, H, qd, &wo_buf, &wo_off, &wo_dt, &wo_rs) ||
            !prim_lookup_hc_bufs(ex, &d->mlp_hc, H, lowrank, &mhc)) return 0;
        const size_t qg_b = 2u * (size_t)qd * sizeof(float), kv_b = (size_t)vlen * (size_t)kvd * sizeof(float);
        const size_t sel_b = (size_t)n_sel * sizeof(uint32_t), acc_b = (size_t)qd * sizeof(float);
        id<MTLBuffer> bkc = nil, bvc = nil; NSUInteger off_kc = 0u, off_vc = 0u;
        const int zc_kc = kont_metal_prim_resolve_sess_slice(ex, d->kc, kv_b, &bkc, &off_kc);
        const int zc_vc = kont_metal_prim_resolve_sess_slice(ex, d->vc, kv_b, &bvc, &off_vc);
        if (!zc_kc) bkc = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_kc, &ex->cap_qsa_kc, kv_b, 1);
        if (!zc_vc) bvc = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_vc, &ex->cap_qsa_vc, kv_b, 1);
        id<MTLBuffer> bh   = kont_metal_prim_ensure_scratch(ex, &ex->buf_h_4H,    &ex->cap_h_4H,    h4_b,  1);
        id<MTLBuffer> bx   = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_x,   &ex->cap_lin_x,   x_b,   1);
        id<MTLBuffer> bo   = kont_metal_prim_ensure_scratch(ex, &ex->buf_lin_out, &ex->cap_lin_out, x_b,   1);
        id<MTLBuffer> bqg  = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_qg,  &ex->cap_qsa_qg,  qg_b,  1);
        id<MTLBuffer> bsel = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_sel, &ex->cap_qsa_sel, sel_b, 1);
        id<MTLBuffer> bacc = kont_metal_prim_ensure_scratch(ex, &ex->buf_qsa_acc, &ex->cap_qsa_acc, acc_b, 1);
        id<MTLBuffer> ba   = ex->buf_alpha_4;
        if (!bh || !bx || !bo || !ba || !bqg || !bkc || !bvc || !bsel || !bacc) return 0;
        memcpy(bh.contents, h_4H, h4_b); memcpy(ba.contents, d->alpha_attn_4, 4u * sizeof(float));
        memcpy(bqg.contents, d->qg_2qd, qg_b); memcpy(bsel.contents, d->sel, sel_b);
        if (!zc_kc) memcpy(bkc.contents, d->kc, kv_b);
        if (!zc_vc) memcpy(bvc.contents, d->vc, kv_b);
        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;
        kont_prim_qsa_attn_params_t ap = { nq, nkv, hd, n_sel, 1.0f / sqrtf((float)hd), 0u, 0u, 0u };
        [enc setComputePipelineState:ctx->pso_qsa_sparse_attn];
        [enc setBuffer:bqg offset:0 atIndex:0]; [enc setBuffer:bkc offset:off_kc atIndex:1];
        [enc setBuffer:bvc offset:off_vc atIndex:2]; [enc setBuffer:bsel offset:0 atIndex:3];
        [enc setBuffer:bacc offset:0 atIndex:4]; [enc setBytes:&ap length:sizeof(ap) atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(nq, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        kont_metal_prim_encode_quant_matvec(enc, ctx, wo_buf, wo_off, 0u, H, qd, wo_dt, wo_rs, bacc, bo);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        const MTLSize post_grid = MTLSizeMake((4u * H + 255u) / 256u, 1, 1), post_tg = MTLSizeMake(256, 1, 1);
        kont_prim_hc_post_inject_params_t pip = { 1u, H, 0u, 0u };
        prim_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &pip, sizeof(pip), post_grid, post_tg);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        kont_prim_hc_pre_mix_params_t p_pre = { 1u, H, lowrank, 1u, d->eps, 0u, 0u, 0u };
        prim_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, mhc.nw, mhc.wd, mhc.wu, mhc.wi, bx, ba, &p_pre);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        if (!kont_metal_prim_encode_moe_body(ex, ctx, enc, &d->moe, bx, bo)) { [enc endEncoding]; return 0; }
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        prim_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &pip, sizeof(pip), post_grid, post_tg);
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(h_4H, bh.contents, h4_b);
        (void)__atomic_add_fetch(&ex->gpu_qsa_post_moe_dispatches,   1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ex->gpu_qsa_attn_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ex->gpu_moe_full_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ex->gpu_moe_fused_dispatches,      1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

/* =========================================================================
 * 3. Model-Blind Primitive Metal Accelerator Table (`k_prim_metal_ops`)
 * ========================================================================= */

static int32_t prim_rmsnorm_zc_cb(const float *x, const float *w, float *out, uint32_t n_streams, uint32_t H, float eps) {
    if (!x || !out || !n_streams || !H) return 0;
    kont_metal_prim_exec_t *ex = t_active_prim_exec;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (ctx && ex && ex->device == ctx->device) {
            const size_t bytes = (size_t)n_streams * (size_t)H * sizeof(float);
            id<MTLBuffer> bx = kont_metal_prim_ensure_scratch(ex, &ex->buf_h_4H, &ex->cap_h_4H, bytes, 1);
            id<MTLBuffer> bo = kont_metal_prim_ensure_scratch(ex, &ex->buf_y_H,  &ex->cap_y_H,  bytes, 1);
            id<MTLBuffer> bw = w ? kont_metal_prim_lookup_or_cache_weight(ex, w, bytes) : bx;
            kont_prim_rmsnorm_zc_params_t p = { 1u, n_streams, H, w ? 1u : 0u, eps, 0u, 0u, 0u };
            if (!bx || !bw || !bo) return 0;
            memcpy(bx.contents, x, bytes);
            if (!prim_dispatch_3buf(ctx, ctx->pso_rmsnorm_zc, bx, bw, bo, &p, sizeof(p), MTLSizeMake(n_streams, 1, 1), MTLSizeMake(256, 1, 1))) return 0;
            memcpy(out, bo.contents, bytes); prim_cnt_inc(&g_prim_metal_counts.rmsnorm_zc); return 1;
        }
    }
    return kont_metal_qwen4_rmsnorm_zc_f32(x, w, out, n_streams, H, eps) ? (prim_cnt_inc(&g_prim_metal_counts.rmsnorm_zc), 1) : 0;
}

static int32_t prim_hc_pre_mix_cb(const float *h_4H, const float *hc_norm_w, const float *w_down, const float *w_up,
                                  const float *w_inject, uint32_t H, uint32_t lowrank, float eps,
                                  float *out_x_H, float *out_alpha_4) {
    if (!h_4H || !hc_norm_w || !w_down || !w_up || !out_x_H || !H || !lowrank || lowrank > 512u) return 0;
    kont_metal_prim_exec_t *ex = t_active_prim_exec;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (ctx && ex && ex->device == ctx->device) {
            const uint32_t has_inj = (w_inject && out_alpha_4) ? 1u : 0u;
            const size_t h_b = 4u * (size_t)H * sizeof(float), x_b = (size_t)H * sizeof(float);
            id<MTLBuffer> bh  = kont_metal_prim_ensure_scratch(ex, &ex->buf_h_4H, &ex->cap_h_4H, h_b, 1);
            id<MTLBuffer> bx  = kont_metal_prim_ensure_scratch(ex, &ex->buf_x_H,  &ex->cap_x_H,  x_b, 1);
            id<MTLBuffer> bnw = kont_metal_prim_lookup_or_cache_weight(ex, hc_norm_w, h_b);
            id<MTLBuffer> bwd = kont_metal_prim_lookup_or_cache_weight(ex, w_down, (size_t)lowrank * h_b);
            id<MTLBuffer> bwu = kont_metal_prim_lookup_or_cache_weight(ex, w_up,   (size_t)lowrank * h_b);
            id<MTLBuffer> bwi = has_inj ? kont_metal_prim_lookup_or_cache_weight(ex, w_inject, 4u * h_b) : bh;
            id<MTLBuffer> ba  = has_inj ? ex->buf_alpha_4 : bx;
            if (!bh || !bnw || !bwd || !bwu || !bwi || !bx || !ba) return 0;
            memcpy(bh.contents, h_4H, h_b);
            kont_prim_hc_pre_mix_params_t p = { 1u, H, lowrank, has_inj, eps, 0u, 0u, 0u };
            id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
            if (!cb || !enc) return 0;
            prim_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, bnw, bwd, bwu, bwi, bx, ba, &p);
            [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted) return 0;
            memcpy(out_x_H, bx.contents, x_b);
            if (has_inj) memcpy(out_alpha_4, ba.contents, 4u * sizeof(float));
            prim_cnt_inc(&g_prim_metal_counts.hc_pre_mix); return 1;
        }
    }
    return kont_metal_qwen4_hc_pre_mix_f32(h_4H, hc_norm_w, w_down, w_up, w_inject, H, lowrank, eps, out_x_H, out_alpha_4)
        ? (prim_cnt_inc(&g_prim_metal_counts.hc_pre_mix), 1) : 0;
}

static int32_t prim_hc_post_inject_cb(float *h_4H, const float *y_H, const float *alpha_4, uint32_t H) {
    if (!h_4H || !y_H || !alpha_4 || !H) return 0;
    kont_metal_prim_exec_t *ex = t_active_prim_exec;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (ctx && ex && ex->device == ctx->device) {
            const uint32_t CH = 4u * H;
            const size_t h_b = (size_t)CH * sizeof(float), y_b = (size_t)H * sizeof(float);
            id<MTLBuffer> bh = kont_metal_prim_ensure_scratch(ex, &ex->buf_h_4H, &ex->cap_h_4H, h_b, 1);
            id<MTLBuffer> by = kont_metal_prim_ensure_scratch(ex, &ex->buf_y_H,  &ex->cap_y_H,  y_b, 1);
            id<MTLBuffer> ba = ex->buf_alpha_4;
            if (!bh || !by || !ba) return 0;
            memcpy(bh.contents, h_4H, h_b); memcpy(by.contents, y_H, y_b); memcpy(ba.contents, alpha_4, 4u * sizeof(float));
            kont_prim_hc_post_inject_params_t p = { 1u, H, 0u, 0u };
            if (!prim_dispatch_3buf(ctx, ctx->pso_hc_post_inject, bh, by, ba, &p, sizeof(p), MTLSizeMake((CH + 255u) / 256u, 1, 1), MTLSizeMake(256, 1, 1))) return 0;
            memcpy(h_4H, bh.contents, h_b); prim_cnt_inc(&g_prim_metal_counts.hc_post_inject); return 1;
        }
    }
    return kont_metal_qwen4_hc_post_inject_f32(h_4H, y_H, alpha_4, H) ? (prim_cnt_inc(&g_prim_metal_counts.hc_post_inject), 1) : 0;
}

static int32_t prim_qsa_compress_cb(const float *k_4xD, const float *k_ln_w, uint32_t D, uint32_t rotary_dim,
                                    uint32_t block_start_pos, float rope_theta, float eps, float *out_k_bar_D) {
    if (!k_4xD || !out_k_bar_D || !D || (block_start_pos % KONT_QWEN4_QSA_COMPRESS_RATIO) != 0u) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx) return 0;
        kont_metal_prim_exec_t *ex = t_active_prim_exec;
        const size_t k_b = 4u * (size_t)D * sizeof(float), d_b = (size_t)D * sizeof(float);
        id<MTLBuffer> bk = nil, bw = nil, bo = nil;
        if (ex && ex->device == ctx->device) {
            bk = kont_metal_prim_ensure_scratch(ex, &ex->buf_k4, &ex->cap_k4, k_b, 1);
            bo = kont_metal_prim_ensure_scratch(ex, &ex->buf_kbars, &ex->cap_kbars, d_b, 1);
            bw = k_ln_w ? kont_metal_prim_lookup_or_cache_weight(ex, k_ln_w, d_b) : bk;
            if (bk) memcpy(bk.contents, k_4xD, k_b);
        } else {
            bk = prim_buf_from(ctx->device, k_4xD, k_b); bw = k_ln_w ? prim_buf_from(ctx->device, k_ln_w, d_b) : bk; bo = prim_buf_empty(ctx->device, d_b);
        }
        kont_prim_qsa_compress_params_t p = { 1u, D, rotary_dim, block_start_pos / KONT_QWEN4_QSA_COMPRESS_RATIO, k_ln_w ? 1u : 0u, rope_theta, eps, 0u };
        if (!bk || !bw || !bo || !prim_dispatch_3buf(ctx, ctx->pso_qsa_compress, bk, bw, bo, &p, sizeof(p), MTLSizeMake(1, 1, 1), MTLSizeMake(256, 1, 1))) return 0;
        memcpy(out_k_bar_D, bo.contents, d_b); prim_cnt_inc(&g_prim_metal_counts.qsa_compress); return 1;
    }
}

static int32_t prim_qsa_score_cb(const float *q_idx_HxD, const float *k_bars_GxD, uint32_t n_q_heads,
                                 uint32_t D, uint32_t G, float *out_scores_G) {
    if (!q_idx_HxD || !k_bars_GxD || !out_scores_G || !n_q_heads || !D || !G) return 0;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx) return 0;
        kont_metal_prim_exec_t *ex = t_active_prim_exec;
        const size_t q_b = (size_t)n_q_heads * (size_t)D * sizeof(float), k_b = (size_t)G * (size_t)D * sizeof(float), s_b = (size_t)G * sizeof(float);
        id<MTLBuffer> bq = nil, bk = nil, bs = nil;
        if (ex && ex->device == ctx->device) {
            bq = kont_metal_prim_ensure_scratch(ex, &ex->buf_q_idx, &ex->cap_q_idx, q_b, 1);
            bk = kont_metal_prim_ensure_scratch(ex, &ex->buf_kbars, &ex->cap_kbars, k_b, 1);
            bs = kont_metal_prim_ensure_scratch(ex, &ex->buf_scores, &ex->cap_scores, s_b, 1);
            if (bq && bk) { memcpy(bq.contents, q_idx_HxD, q_b); memcpy(bk.contents, k_bars_GxD, k_b); }
        } else {
            bq = prim_buf_from(ctx->device, q_idx_HxD, q_b); bk = prim_buf_from(ctx->device, k_bars_GxD, k_b); bs = prim_buf_empty(ctx->device, s_b);
        }
        kont_prim_qsa_score_params_t p = { G, n_q_heads, D, 0u };
        if (!bq || !bk || !bs || !prim_dispatch_3buf(ctx, ctx->pso_qsa_score, bq, bk, bs, &p, sizeof(p), MTLSizeMake((G + 3u) / 4u, 1, 1), MTLSizeMake(128, 1, 1))) return 0;
        memcpy(out_scores_G, bs.contents, s_b); prim_cnt_inc(&g_prim_metal_counts.qsa_score); return 1;
    }
}

static int32_t prim_ple_gather_cb(const uint16_t *table_bf16, uint64_t n_rows, uint32_t head_dim,
                                  const uint64_t *row_idx_16, float *out_f32) {
    if (!table_bf16 || !row_idx_16 || !out_f32 || n_rows == 0ULL || !head_dim) return 0;
    kont_metal_prim_exec_t *ex = t_active_prim_exec;
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (ctx && ex && ex->device == ctx->device) {
            const uint32_t nh = KONT_QWEN4_PLE_TOTAL_HEADS;
            const size_t rb = (size_t)head_dim * sizeof(uint16_t);
            if (n_rows > (uint64_t)(SIZE_MAX / rb)) return 0;
            const size_t tbl_b = (size_t)n_rows * rb, out_b = (size_t)nh * (size_t)head_dim * sizeof(float);
            id<MTLBuffer> bi = ex->buf_ple_rows, bo = kont_metal_prim_ensure_scratch(ex, &ex->buf_ple_out, &ex->cap_ple_out, out_b, 1), bt = nil;
            if (table_bf16 == ex->ple_ptr && ex->buf_ple_table && tbl_b <= ex->ple_bytes) {
                bt = ex->buf_ple_table; (void)__atomic_add_fetch(&ex->resident_buf_hits, 1ULL, __ATOMIC_RELAXED);
            } else if ((bt = prim_buf_from(ex->device, table_bf16, tbl_b)) != nil) {
                (void)__atomic_add_fetch(&ex->per_step_buf_allocs, 1ULL, __ATOMIC_RELAXED);
            }
            kont_prim_ple_gather_params_t p = { n_rows, 1u, nh, head_dim, 0u };
            if (!bi || !bt || !bo) return 0;
            memcpy(bi.contents, row_idx_16, (size_t)nh * sizeof(uint64_t));
            if (!prim_dispatch_3buf(ctx, ctx->pso_ple_gather, bi, bt, bo, &p, sizeof(p), MTLSizeMake((head_dim + 63u) / 64u, nh, 1), MTLSizeMake(64, 1, 1))) return 0;
            memcpy(out_f32, bo.contents, out_b); prim_cnt_inc(&g_prim_metal_counts.ple_gather); return 1;
        }
    }
    return kont_metal_qwen4_ple_gather_bf16_f32(table_bf16, n_rows, head_dim, row_idx_16, out_f32)
        ? (prim_cnt_inc(&g_prim_metal_counts.ple_gather), 1) : 0;
}

static inline int32_t prim_note_fused_hc(int32_t r) {
    if (r == 1) { prim_cnt_inc(&g_prim_metal_counts.hc_pre_mix); prim_cnt_inc(&g_prim_metal_counts.hc_post_inject); }
    return r;
}
static int32_t prim_quant_matvec_cb(const kont_qwen4_quant_mat_t *q, const float *f, uint32_t ro, const float *x, float *o, uint32_t N, uint32_t K) { return kont_metal_prim_quant_matvec_exec(t_active_prim_exec, q, f, ro, x, o, N, K); }
static int32_t prim_moe_routed_cb(const kont_qwen4_quant_mat_t *qg, const float *fg, const kont_qwen4_quant_mat_t *qu, const float *fu, const kont_qwen4_quant_mat_t *qd, const float *fd, const float *x, const uint32_t *ids, const float *w, uint32_t E, uint32_t k, uint32_t H, uint32_t F, float *o) { return kont_metal_prim_moe_routed_exec(t_active_prim_exec, qg, fg, qu, fu, qd, fd, x, ids, w, E, k, H, F, o); }
static int32_t prim_gdn_layer_cb(const kont_qwen4_gdn_desc_t *d, float *S, float *c, const float *x, float *o) { return kont_metal_prim_gdn_layer_exec(t_active_prim_exec, d, S, c, x, o); }
static int32_t prim_qsa_attn_cb(const float *qg, const float *kc, const float *vc, const uint32_t *sel, uint32_t n_sel, uint32_t vlen, uint32_t nq, uint32_t nkv, uint32_t hd, const kont_qwen4_quant_mat_t *q_o, const float *w_o, uint32_t H, float *o) { return kont_metal_prim_qsa_sparse_attn_exec(t_active_prim_exec, qg, kc, vc, sel, n_sel, vlen, nq, nkv, hd, q_o, w_o, H, o); }
static int32_t prim_moe_full_cb(const kont_qwen4_moe_desc_t *d, const float *x, float *o) { return kont_metal_prim_moe_full_exec(t_active_prim_exec, d, x, o); }
static void    prim_bind_sess_cb(void *base, size_t bytes) { kont_metal_prim_sess_bind_buf(t_active_prim_exec, base, bytes); }
static int32_t prim_gdn_moe_layer_cb(const kont_qwen4_hc_desc_t *ah, const kont_qwen4_gdn_desc_t *g, const kont_qwen4_hc_desc_t *mh, const kont_qwen4_moe_desc_t *m, float *S, float *c, float *h, uint32_t H, uint32_t lr, float eps) {
    if (!ah || !g || !mh || !m) return 0;
    kont_qwen4_gdn_moe_layer_item_t it = { *ah, *g, *mh, *m, S, c };
    return prim_note_fused_hc(prim_gdn_moe_run_impl(t_active_prim_exec, &it, 1u, h, H, lr, eps, 0));
}
static int32_t prim_gdn_run_cb(const kont_qwen4_gdn_moe_layer_item_t *it, uint32_t n, float *h, uint32_t H, uint32_t lr, float eps) { return prim_note_fused_hc(prim_gdn_moe_run_impl(t_active_prim_exec, it, n, h, H, lr, eps, 1)); }
static int32_t prim_qsa_prep_cb(const kont_qwen4_qsa_prep_desc_t *d, const float *x, float *qg, float *kc, float *vc, float *iq, float *kt) { return prim_qsa_prep_exec(t_active_prim_exec, d, x, qg, kc, vc, iq, kt); }
static int32_t prim_qsa_post_moe_cb(const kont_qwen4_qsa_post_moe_desc_t *d, float *h) { return prim_note_fused_hc(prim_qsa_post_moe_exec(t_active_prim_exec, d, h)); }

static const kont_qwen4_accel_ops_t k_prim_metal_ops = {
    .rmsnorm_zc = prim_rmsnorm_zc_cb,       .hc_pre_mix = prim_hc_pre_mix_cb,
    .hc_post_inject = prim_hc_post_inject_cb, .qsa_compress_block = prim_qsa_compress_cb,
    .qsa_score_blocks = prim_qsa_score_cb,  .ple_gather_bf16 = prim_ple_gather_cb,
    .quant_matvec_slice = prim_quant_matvec_cb, .moe_routed_experts = prim_moe_routed_cb,
    .gdn_layer_fused = prim_gdn_layer_cb,   .qsa_sparse_attn = prim_qsa_attn_cb,
    .moe_full_fused = prim_moe_full_cb,     .bind_session_state = prim_bind_sess_cb,
    .gdn_moe_full_layer = prim_gdn_moe_layer_cb, .gdn_moe_layer_run = prim_gdn_run_cb,
    .qsa_prep_fused = prim_qsa_prep_cb,     .qsa_post_moe_fused = prim_qsa_post_moe_cb,
};

const kont_qwen4_accel_ops_t *kont_metal_prim_get_ops(void) { return &k_prim_metal_ops; }

/* =========================================================================
 * 4. Public Metal Forward / MTP Entry Points & Plan-Bytecode Slot Submit
 * ========================================================================= */

int32_t kont_qwen4_forward_step_metal_f32(kont_qwen4_model_t *m, kont_qwen4_session_t *s, int32_t tok, float *hid, float *logits) {
    return kont_metal_prim_get_ctx() ? kont_qwen4_forward_step_accel_f32(m, s, tok, &k_prim_metal_ops, hid, logits) : -1;
}
int32_t kont_metal_prim_forward_step_with_exec(kont_metal_prim_exec_t *ex, kont_qwen4_model_t *m, kont_qwen4_session_t *s, int32_t tok, float *hid, float *logits) {
    kont_metal_prim_exec_t *prev = t_active_prim_exec; t_active_prim_exec = ex;
    const int32_t r = kont_qwen4_forward_step_metal_f32(m, s, tok, hid, logits);
    t_active_prim_exec = prev; return r;
}
int32_t kont_qwen4_mtp_draft_metal_with_ple_prefetch(kont_qwen4_model_t *model, const kont_qwen4_session_t *sess,
                                                     const float *last_hidden_H, int32_t last_tok, uint32_t K,
                                                     int32_t *out_draft_toks, uint32_t *out_ple_prefetches) {
    if (!model || !sess || !last_hidden_H || !out_draft_toks || !K) return -1;
    const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
    if (!ctx) return -1;
    kont_metal_prim_exec_t *prev = t_active_prim_exec, *ex = prev;
    int owned = 0;
    if (!ex) { if (!(ex = kont_metal_prim_exec_create(ctx->device, model))) return -1; owned = 1; t_active_prim_exec = ex; }
    const int32_t r = kont_qwen4_mtp_draft_with_ple_prefetch_accel(model, sess, last_hidden_H, last_tok, K, &k_prim_metal_ops, out_draft_toks, out_ple_prefetches);
    if (r == (int32_t)K) (void)__atomic_add_fetch(&ex->gpu_mtp_draft_dispatches, 1ULL, __ATOMIC_RELAXED);
    if (owned) { t_active_prim_exec = prev; kont_metal_prim_exec_destroy(ex); }
    return r;
}

kont_exec_ticket_t kont_metal_prim_submit_slot(kont_metal_runtime_t *rt, kont_metal_ctx_t *mc,
                                               kont_metal_cmd_slot_t *slot, int32_t slot_id,
                                               kont_exec_plan_t *plan, kont_batch_ctx_t *bc,
                                               kont_exec_ticket_t ticket, KontMetalFence *fence,
                                               id<MTLCommandBuffer> cb, int32_t deterministic_gemm,
                                               int eff_logits) {
    (void)rt; (void)deterministic_gemm;
    static const kont_exec_ticket_t bad_ticket = { .backend_id = (int32_t)KONT_BACKEND_METAL, .slot_id = -1 };
    if (!mc || !mc->model || !mc->model->qwen4_model || !mc->prim_exec ||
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

    kont_metal_prim_exec_t *prev_ex = t_active_prim_exec;
    t_active_prim_exec = mc->prim_exec;
    int ok = 1;
    for (uint32_t b = 0u; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        const uint32_t pos = bc->positions[b];
        if (!seq || pos >= mc->max_seq_len) { ok = 0; break; }
        if (!seq->qwen4_sess && !(seq->qwen4_sess = kont_qwen4_session_create(m->qwen4_model, mc->max_seq_len))) { ok = 0; break; }
        if (pos < kont_qwen4_session_pos(seq->qwen4_sess) && !kont_qwen4_session_rewind_pos(seq->qwen4_sess, pos)) { ok = 0; break; }
        int32_t row_idx = -1;
        if (eff_logits == 1) row_idx = (int32_t)b;
        else if (eff_logits == 2 && slot->logits_row_map && b < mc->max_batch) row_idx = slot->logits_row_map[b];
        const int want_row = (row_idx >= 0);
        float *logits_out = want_row ? (slot_logits + (size_t)row_idx * (size_t)V) : NULL;
        float *hidden_out = bc->X ? (bc->X + (size_t)b * (size_t)H) : NULL;
        if (kont_qwen4_forward_step_plan_f32(m->qwen4_model, seq->qwen4_sess, bc->in_tokens[b],
                                             &k_prim_metal_ops, plan->plan_bytecode, hidden_out, logits_out) < 0) { ok = 0; break; }
        if (want_row) {
            const int32_t out_tok = kont_bitset_apply_and_argmax_f32(bc->masks ? bc->masks[b] : NULL, logits_out, V);
            slot_out_toks[row_idx] = out_tok;
            if (bc->out_tokens) bc->out_tokens[b] = out_tok;
        } else {
            if (eff_logits == 0) slot_out_toks[b] = 0;
            if (bc->out_tokens) bc->out_tokens[b] = (eff_logits == 2) ? -1 : 0;
        }
    }
    t_active_prim_exec = prev_ex;
    if (!ok) return bad_ticket;

    if (mc->shared_event && mc->event_listener) {
        [cb encodeSignalEvent:mc->shared_event value:ticket.submit_epoch];
        [mc->shared_event notifyListener:mc->event_listener atValue:ticket.submit_epoch
                                   block:^(id<MTLSharedEvent> ev, uint64_t val) { (void)ev; (void)val; [fence signalDoneOnce]; }];
    }
    [cb addCompletedHandler:^(id<MTLCommandBuffer> completedCb) { (void)completedCb; [fence signalDoneOnce]; }];
    kont_exec_plan_retain(plan);
    slot->pinned_plan = plan; slot->cb = cb; slot->fence = fence;
    slot->batch_len = (int32_t)B; slot->compute_logits = eff_logits; slot->logits_batch = (eff_logits == 2) ? B : 0u;
    slot->looped_stage_mode = 0u; slot->retiring = 0; slot->in_flight = 1;
    mc->submitted_epoch = ticket.submit_epoch;
    if (eff_logits) mc->last_logits_slot = slot_id;
    [cb commit];
    return ticket;
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
