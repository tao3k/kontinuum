/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 9 (Track 2): Single-CommandBuffer QSA Post-Select + o_proj +
 * Attn HC Post-Inject + Full MoE + MLP HC Post-Inject Fusion (12-14 kernels in
 * 1 CB, zero KV memcpy via session NoCopy slices), Automatic GPU-Resident MTP
 * Registration on Metal Engine Creation/Teardown, and Hard-Gated Verifier.
 *
 * Consumes ONLY single-source C4-Tile certified PSOs (`fastMathEnabled = NO`,
 * zero hand-written shaders, zero env lookups).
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
#include "kont_abi_spec_frontier.h"
#include "kont_qwen4_engine.h"
#include "kont_qwen4_loader.h"
#include "metal_qwen4_internal.h"

/* =========================================================================
 * 1. Single-CommandBuffer QSA Post-Select + o_proj + HC + Full MoE Fusion
 * ========================================================================= */

int32_t kont_metal_qwen4_qsa_post_moe_exec(kont_metal_qwen4_ext_t *ext,
                                           const kont_qwen4_qsa_post_moe_desc_t *d,
                                           float *h_4H) {
    if (!ext || !d || !h_4H || !d->qg_2qd || !d->kc || !d->vc || !d->sel || !d->alpha_attn_4) return 0;
    if (!d->mlp_hc.hc_norm || !d->mlp_hc.w_down || !d->mlp_hc.w_up || !d->mlp_hc.w_inject) return 0;
    const uint32_t n_sel = d->n_sel, vlen = d->vlen, nq = d->nq, nkv = d->nkv, hd = d->hd;
    const uint32_t H = d->H, lowrank = d->lowrank;
    if (!n_sel || !vlen || !nq || !nkv || !hd || !H || !lowrank || lowrank > 512u ||
        (nq % nkv) != 0u || d->moe.H != H) return 0;
    if ((uint64_t)nq * (uint64_t)hd > (uint64_t)UINT32_MAX ||
        (uint64_t)nkv * (uint64_t)hd > (uint64_t)UINT32_MAX ||
        (size_t)H > SIZE_MAX / (16u * sizeof(float))) return 0;
    const uint32_t qd = nq * hd, kvd = nkv * hd;
    const size_t x_bytes = (size_t)H * sizeof(float), h4_bytes = 4u * x_bytes;
    if ((size_t)vlen > (SIZE_MAX / sizeof(float)) / (size_t)kvd ||
        (size_t)qd > (SIZE_MAX / sizeof(float)) / 2u ||
        (size_t)lowrank > SIZE_MAX / h4_bytes) return 0;
    for (uint32_t m = 0u; m < n_sel; ++m) {
        if (d->sel[m] >= vlen) return 0;
    }

    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx || ext->device != ctx->device || !ctx->pso_qsa_sparse_attn ||
            !ctx->pso_quant_matvec || !ctx->pso_hc_pre_mix || !ctx->pso_hc_post_inject) return 0;

        id<MTLBuffer> wo_buf = nil; uint64_t wo_off = 0ULL; uint32_t wo_dt = 0u, wo_rs = 0u;
        if (!kont_metal_qwen4_resolve_weight(ext, d->q_o, d->w_o, H, qd,
                                             &wo_buf, &wo_off, &wo_dt, &wo_rs)) return 0;

        const size_t wd_bytes = (size_t)lowrank * h4_bytes, wi_bytes = 4u * h4_bytes;
        id<MTLBuffer> m_nw = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->mlp_hc.hc_norm,  h4_bytes);
        id<MTLBuffer> m_wd = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->mlp_hc.w_down,   wd_bytes);
        id<MTLBuffer> m_wu = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->mlp_hc.w_up,     wd_bytes);
        id<MTLBuffer> m_wi = kont_metal_qwen4_ext_lookup_or_cache_weight(ext, d->mlp_hc.w_inject, wi_bytes);
        if (!m_nw || !m_wd || !m_wu || !m_wi) return 0;

        const size_t qg_bytes  = 2u * (size_t)qd * sizeof(float);
        const size_t kv_bytes  = (size_t)vlen * (size_t)kvd * sizeof(float);
        const size_t sel_bytes = (size_t)n_sel * sizeof(uint32_t);
        const size_t acc_bytes = (size_t)qd * sizeof(float);

        id<MTLBuffer> bkc = nil, bvc = nil;
        NSUInteger off_kc = 0u, off_vc = 0u;
        const int zc_kc = kont_metal_qwen4_resolve_sess_slice(ext, d->kc, kv_bytes, &bkc, &off_kc);
        const int zc_vc = kont_metal_qwen4_resolve_sess_slice(ext, d->vc, kv_bytes, &bvc, &off_vc);
        if (!zc_kc) bkc = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_kc, &ext->cap_qsa_kc, kv_bytes, 1);
        if (!zc_vc) bvc = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_vc, &ext->cap_qsa_vc, kv_bytes, 1);

        id<MTLBuffer> bh   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_h_4H,    &ext->cap_h_4H,    h4_bytes,  1);
        id<MTLBuffer> bx   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_x,   &ext->cap_lin_x,   x_bytes,   1);
        id<MTLBuffer> bo   = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_lin_out, &ext->cap_lin_out, x_bytes,   1);
        id<MTLBuffer> ba   = ext->buf_alpha_4;
        id<MTLBuffer> bqg  = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_qg,  &ext->cap_qsa_qg,  qg_bytes,  1);
        id<MTLBuffer> bsel = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_sel, &ext->cap_qsa_sel, sel_bytes, 1);
        id<MTLBuffer> bacc = kont_metal_qwen4_ensure_scratch(ext, &ext->buf_qsa_acc, &ext->cap_qsa_acc, acc_bytes, 1);
        if (!bh || !bx || !bo || !ba || !bqg || !bkc || !bvc || !bsel || !bacc) return 0;

        memcpy(bh.contents,   h_4H,            h4_bytes);
        memcpy(ba.contents,   d->alpha_attn_4, 4u * sizeof(float));
        memcpy(bqg.contents,  d->qg_2qd,       qg_bytes);
        if (!zc_kc) memcpy(bkc.contents, d->kc, kv_bytes);
        if (!zc_vc) memcpy(bvc.contents, d->vc, kv_bytes);
        memcpy(bsel.contents, d->sel,          sel_bytes);

        id<MTLCommandBuffer> cb = [ctx->queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = cb ? [cb computeCommandEncoder] : nil;
        if (!cb || !enc) return 0;

        /* 1. Sparse QSA attention over zero-copy session KV slices. */
        kont_qwen4_qsa_attn_params_t ap = { nq, nkv, hd, n_sel, 1.0f / sqrtf((float)hd), 0u, 0u, 0u };
        [enc setComputePipelineState:ctx->pso_qsa_sparse_attn];
        [enc setBuffer:bqg  offset:0      atIndex:0];
        [enc setBuffer:bkc  offset:off_kc atIndex:1];
        [enc setBuffer:bvc  offset:off_vc atIndex:2];
        [enc setBuffer:bsel offset:0      atIndex:3];
        [enc setBuffer:bacc offset:0      atIndex:4];
        [enc setBytes:&ap length:sizeof(ap) atIndex:5];
        [enc dispatchThreadgroups:MTLSizeMake(nq, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 2. QSA output projection (`o_proj`) -> `bo`. */
        kont_metal_qwen4_encode_quant_matvec(enc, ctx, wo_buf, wo_off, 0u, H, qd, wo_dt, wo_rs, bacc, bo);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 3. Attention 4-stream HC post-inject into `bh`. */
        const MTLSize post_grid = MTLSizeMake((4u * H + 255u) / 256u, 1, 1), post_tg = MTLSizeMake(256, 1, 1);
        kont_qwen4_hc_post_inject_params_t pip = { 1u, H, 0u, 0u };
        qwen4_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &pip, sizeof(pip), post_grid, post_tg);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 4. MLP 4-stream HC pre-mix (`bh` -> `bx`, `ba`). */
        kont_qwen4_hc_pre_mix_params_t p_pre = { 1u, H, lowrank, 1u, d->eps, 0u, 0u, 0u };
        qwen4_encode_hc_pre_mix(enc, ctx->pso_hc_pre_mix, bh, m_nw, m_wd, m_wu, m_wi, bx, ba, &p_pre);
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 5. Full routed + shared MoE (`bx` -> `bo`). */
        if (!kont_metal_qwen4_encode_moe_body(ext, ctx, enc, &d->moe, bx, bo)) {
            [enc endEncoding]; return 0;
        }
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];

        /* 6. MLP 4-stream HC post-inject into `bh`. */
        qwen4_encode_3buf(enc, ctx->pso_hc_post_inject, bh, bo, ba, &pip, sizeof(pip), post_grid, post_tg);
        [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
        if (cb.status != MTLCommandBufferStatusCompleted) return 0;

        memcpy(h_4H, bh.contents, h4_bytes);
        (void)__atomic_add_fetch(&ext->gpu_qsa_post_moe_dispatches,   1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_qsa_attn_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_moe_full_fused_dispatches, 1ULL, __ATOMIC_RELAXED);
        (void)__atomic_add_fetch(&ext->gpu_moe_fused_dispatches,      1ULL, __ATOMIC_RELAXED);
        return 1;
    }
}

/* =========================================================================
 * 2. GPU-Resident MTP Auto-Registration & Resident Callback
 * ========================================================================= */

static _Thread_local kont_metal_qwen4_ext_t *t_last_attached_q4_ext = NULL;

int32_t kont_metal_qwen4_resident_mtp_cb(void *accel_ctx, struct kont_qwen4_model *model,
                                         const struct kont_qwen4_session *sess,
                                         const float *last_hidden_H, int32_t last_tok,
                                         uint32_t K, int32_t *out_draft_toks,
                                         uint32_t *out_ple_prefetches) {
    kont_metal_qwen4_ext_t *ext = (kont_metal_qwen4_ext_t *)accel_ctx;
    if (!ext || !model || !sess || !last_hidden_H || !out_draft_toks || K == 0u) return -1;
    if (!kont_qwen4_metal_get_ctx()) return -1;
    kont_metal_qwen4_ext_t *prev = kont_metal_qwen4_get_active_ext();
    kont_metal_qwen4_set_active_ext(ext);
    const int32_t r = kont_qwen4_mtp_draft_with_ple_prefetch_accel(
        model, sess, last_hidden_H, last_tok, K, kont_metal_qwen4_get_ops(),
        out_draft_toks, out_ple_prefetches);
    kont_metal_qwen4_set_active_ext(prev);
    if (r > 0) (void)__atomic_add_fetch(&ext->gpu_mtp_draft_dispatches, 1ULL, __ATOMIC_RELAXED);
    return r;
}

void kont_metal_qwen4_resident_mtp_attach(kont_metal_qwen4_ext_t *ext, struct kont_qwen4_model *qm) {
    if (!ext || !qm) return;
    ext->owner_qm = qm;
    kont_qwen4_model_set_resident_mtp(qm, ext, kont_metal_qwen4_resident_mtp_cb);
    t_last_attached_q4_ext = ext;
}

void kont_metal_qwen4_resident_mtp_detach(kont_metal_qwen4_ext_t *ext) {
    if (!ext) return;
    if (ext->owner_qm) {
        kont_qwen4_model_set_resident_mtp(ext->owner_qm, NULL, NULL);
        ext->owner_qm = NULL;
    }
    if (t_last_attached_q4_ext == ext) t_last_attached_q4_ext = NULL;
}

/* =========================================================================
 * 3. Phase 9 Hard Gate: QSA+MoE Single-CB + Resident GPU MTP Auto-Dispatch
 * ========================================================================= */

static int q4_qf_check_tol(const char *tag, uint32_t step, const float *got, const float *ref, size_t n, float tol) {
    float md = 0.0f;
    for (size_t i = 0u; i < n; ++i) {
        if (!isfinite(got[i]) || !isfinite(ref[i])) {
            fprintf(stderr, "[qwen4_metal_p9] %s step=%u non-finite at %zu\n", tag, step, i);
            return 0;
        }
        const float d = fabsf(got[i] - ref[i]);
        if (d > md) md = d;
    }
    if (md > tol) {
        fprintf(stderr, "[qwen4_metal_p9] %s step=%u max_diff=%g > tol=%g\n", tag, step, (double)md, (double)tol);
        return 0;
    }
    return 1;
}

int32_t kont_metal_qwen4_verify_phase9_qsa_and_resident_mtp(void) {
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx) return 0;

        char dir_tmpl[] = "/tmp/kont_q4_p9_XXXXXX";
        if (!mkdtemp(dir_tmpl)) return 0;
        char path[256];
        const int np = snprintf(path, sizeof(path), "%s/qwen4_p9_q4_0.gguf", dir_tmpl);
        if (np <= 0 || (size_t)np >= sizeof(path)) { (void)rmdir(dir_tmpl); return 0; }

        const kont_qwen4_config_t cfg = {
            4u, 64u, KONT_QWEN4_HC_COUNT, 32u, 1, 16u, KONT_QWEN4_PLE_DEFAULT_SEED,
            4u, 2u, 32u, 16u, KONT_QWEN4_QSA_COMPRESS_RATIO, 4u, 32u, 8u, 1u, 0u,
            2u, 4u, 32u, 4u, 8u, 2u, 64u, 64u, 128u, 127LL, 1e-6f, 1e7f, 1u, { 0u, 0u, 0u, 1u }
        };
        int ok = kont_qwen4_emit_synthetic_gguf(path, &cfg, KONT_DTYPE_Q4_0, 0x900D4009ULL) ? 1 : 0;
        kont_model_t *m = ok ? kont_model_load(path, "gguf", "auto", 16u) : NULL;
        kont_qwen4_model_t *qm = m ? kont_model_qwen4_handle(m) : NULL;
        kont_arena_t *arena = (m && qm) ? kont_arena_create(32u, kont_model_kv_block_bytes(m)) : NULL;
        t_last_attached_q4_ext = NULL;
        kont_engine_t *eng = arena ? kont_engine_create("metal", m, arena, 4u, 32u) : NULL;
        kont_metal_qwen4_ext_t *ext = t_last_attached_q4_ext;
        kont_qwen4_session_t *s_cpu = (eng && ext) ? kont_qwen4_session_create(qm, 32u) : NULL;
        kont_qwen4_session_t *s_gpu = (eng && ext) ? kont_qwen4_session_create(qm, 32u) : NULL;
        ok = (ok && m && qm && arena && eng && ext && ext->owner_qm == qm && s_cpu && s_gpu);

        /* 1. Run 6 decode steps via engine-resident Metal ext vs pure C11. */
        static const int32_t toks[6] = { 3, 17, 42, 9, 65, 11 };
        float hc[64], hg[64], lc[128], lg[128];
        int32_t last_tok = 0;
        memset(hg, 0, sizeof(hg));
        for (uint32_t t = 0u; ok && t < 6u; ++t) {
            const int32_t tc = kont_qwen4_forward_step_f32(qm, s_cpu, toks[t], hc, lc);
            const int32_t tg = kont_metal_qwen4_forward_step_with_ext(ext, qm, s_gpu, toks[t], hg, lg);
            if (tc < 0 || tg != tc ||
                !q4_qf_check_tol("hidden", t, hg, hc, 64u, 1e-4f) ||
                !q4_qf_check_tol("logits", t, lg, lc, 128u, 1e-4f)) {
                fprintf(stderr, "[qwen4_metal_p9] step=%u parity FAIL cpu=%d gpu=%d\n", t, tc, tg);
                ok = 0;
            }
            last_tok = tg;
        }

        /* 2. Call `kont_model_mtp_propose_tokens` with NO thread-local ext set;
         *    verify automatic resident GPU MTP hit and 100% parity vs C11. */
        int32_t cpu_ref[4] = {0}, gpu_toks[4] = {0}, gpu_all[4] = {0};
        int32_t exp_n = 0;
        if (ok) {
            const int32_t nc = kont_qwen4_mtp_draft_with_ple_prefetch(qm, s_cpu, hg, last_tok, 4u, cpu_ref, NULL);
            if (nc != 4) ok = 0;
            for (int32_t i = 0; ok && i < nc; ++i) {
                if (cpu_ref[i] == (int32_t)cfg.eos_id) break;
                exp_n++;
            }
            kont_metal_qwen4_ext_t *saved_ext = kont_metal_qwen4_get_active_ext();
            kont_metal_qwen4_set_active_ext(NULL);
            const int32_t ng     = ok ? kont_model_mtp_propose_tokens(m, hg, last_tok, 4u, (int32_t)cfg.eos_id, gpu_toks) : -1;
            const int32_t ng_all = ok ? kont_model_mtp_propose_tokens(m, hg, last_tok, 4u, -1,                  gpu_all)  : -1;
            kont_metal_qwen4_set_active_ext(saved_ext);
            if (ok && (ng != exp_n || ng_all != 4 ||
                       (exp_n > 0 && memcmp(gpu_toks, cpu_ref, (size_t)exp_n * sizeof(int32_t)) != 0) ||
                       memcmp(gpu_all, cpu_ref, sizeof(cpu_ref)) != 0)) {
                fprintf(stderr, "[qwen4_metal_p9] resident GPU MTP parity FAIL ng=%d exp=%d ng_all=%d\n",
                        ng, exp_n, ng_all);
                ok = 0;
            }
        }

        /* 3. Hard-assert zero-copy GGUF, single-CB QSA+MoE, resident GPU MTP, and 0 allocs. */
        if (ok) {
            uint8_t gguf_zc = 0u; uint64_t allocs = 0ULL;
            kont_metal_qwen4_ext_quant_stats(ext, NULL, NULL, &gguf_zc);
            kont_metal_qwen4_ext_stats(ext, NULL, &allocs, NULL);
            const uint64_t qsa_pm  = __atomic_load_n(&ext->gpu_qsa_post_moe_dispatches, __ATOMIC_RELAXED);
            const uint64_t mtp_gpu = __atomic_load_n(&ext->gpu_mtp_draft_dispatches,    __ATOMIC_RELAXED);
            if (gguf_zc != 1u || qsa_pm == 0ULL || mtp_gpu == 0ULL || allocs != 0ULL) {
                fprintf(stderr, "[qwen4_metal_p9] HARD-GATE FAIL: zc=%u qsa_pm=%llu mtp=%llu allocs=%llu\n",
                        (unsigned)gguf_zc, (unsigned long long)qsa_pm,
                        (unsigned long long)mtp_gpu, (unsigned long long)allocs);
                ok = 0;
            }
        }

        /* 4. Destroy engine -> verify clean unregistration & CPU fallback with 0 dangling ptrs. */
        kont_engine_destroy(eng);
        eng = NULL;
        if (ok && t_last_attached_q4_ext != NULL) {
            fprintf(stderr, "[qwen4_metal_p9] resident MTP detach FAIL on engine_destroy\n");
            ok = 0;
        }
        if (ok) {
            int32_t post_toks[4] = {0}, post_all[4] = {0};
            const int32_t np1 = kont_model_mtp_propose_tokens(m, hg, last_tok, 4u, (int32_t)cfg.eos_id, post_toks);
            const int32_t np2 = kont_model_mtp_propose_tokens(m, hg, last_tok, 4u, -1,                  post_all);
            if (np1 != exp_n || np2 != 4 ||
                (exp_n > 0 && memcmp(post_toks, cpu_ref, (size_t)exp_n * sizeof(int32_t)) != 0) ||
                memcmp(post_all, cpu_ref, sizeof(cpu_ref)) != 0) {
                fprintf(stderr, "[qwen4_metal_p9] post-destroy CPU MTP fallback FAIL np1=%d np2=%d\n", np1, np2);
                ok = 0;
            }
        }

        kont_qwen4_session_destroy(s_gpu);
        kont_qwen4_session_destroy(s_cpu);
        kont_arena_destroy(arena);
        kont_model_destroy(m);
        (void)unlink(path);
        (void)rmdir(dir_tmpl);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
