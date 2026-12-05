/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Live Apple Silicon Metal End-to-End Verifiers for the Model-Blind Primitive
 * Metal Accelerator:
 * - Multi-layer parity, 0-ULP repeatability, resident cache, PLE zero-copy, COW,
 * - Zero-copy `Q4_0`/`MXFP4` GGUF hard gate (`gguf_mmap_zero_copy == 1`),
 * - Zero-copy session + COW detach/rewind + 3xGDN super-CB + QSA prep + GPU MTP,
 * - 12-kernel QSA post-MoE + automatic resident GPU MTP via `kont_model_mtp_propose_tokens`,
 * - Real `Qwen4-35B-A3B` geometry micro-gate (`E=256 Top-8, nk=16/nv=32/dk=128, K=2048`).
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
#include "metal_prim_internal.h"

/* =========================================================================
 * 1. Shared Verifier Helpers
 * ========================================================================= */

static int prim_v_check_tol(const char *tag, uint32_t step, const float *got,
                            const float *ref, size_t n, float tol) {
    float md = 0.0f;
    for (size_t i = 0u; i < n; ++i) {
        if (!isfinite(got[i]) || !isfinite(ref[i])) {
            fprintf(stderr, "[metal_prim_verify] %s step=%u non-finite at %zu\n", tag, step, i);
            return 0;
        }
        const float d = fabsf(got[i] - ref[i]);
        if (d > md) md = d;
    }
    if (md > tol) {
        fprintf(stderr, "[metal_prim_verify] %s step=%u max_diff=%g > tol=%g\n", tag, step, (double)md, (double)tol);
        return 0;
    }
    return 1;
}

static void prim_v_fill(float *dst, size_t n, uint32_t seed, float scale) {
    for (size_t i = 0u; i < n; ++i) {
        uint32_t x = ((uint32_t)i + seed) * 0x9E3779B1u + 0x85EBCA77u;
        x ^= x >> 15u; x *= 0x2C1B3C6Du; x ^= x >> 12u;
        dst[i] = ((float)((int32_t)(x & 0xFFFFu) - 32768) / 32768.0f) * scale;
    }
}

/* =========================================================================
 * 2. Hard-Gated Zero-Copy `Q4_0` / `MXFP4` GGUF & Layer-Fusion Verifier
 * ========================================================================= */

static int prim_v_one_gguf(const kont_metal_prim_ctx_t *ctx, const char *path,
                           const kont_qwen4_config_t *cfg, kont_dtype_t dtype,
                           uint64_t seed, const char *tag) {
    if (!kont_qwen4_emit_synthetic_gguf(path, cfg, dtype, seed)) {
        fprintf(stderr, "[metal_prim_verify] %s emit_synthetic_gguf failed\n", tag);
        return 0;
    }
    kont_model_t *km = kont_model_load(path, "gguf", "auto", 16u);
    kont_qwen4_model_t *qm = kont_model_qwen4_handle(km);
    if (!km || !qm) {
        fprintf(stderr, "[metal_prim_verify] %s kont_model_load failed\n", tag);
        kont_model_destroy(km);
        return 0;
    }
    uint32_t qt = 0u; uint64_t qb = 0ULL, f32b = 0ULL;
    kont_qwen4_model_quant_stats(qm, &qt, &qb, &f32b);

    kont_metal_prim_exec_t *ex = kont_metal_prim_exec_create(ctx->device, qm);
    kont_qwen4_session_t *sc = kont_qwen4_session_create(qm, 32u);
    kont_qwen4_session_t *s1 = kont_qwen4_session_create(qm, 32u);
    kont_qwen4_session_t *s2 = kont_qwen4_session_create(qm, 32u);
    int ok = (qt > 0u && qb > 0ULL && f32b == 0ULL && ex && sc && s1 && s2);

    uint8_t gguf_zc = 0u;
    if (ok) {
        kont_metal_prim_quant_stats(ex, NULL, NULL, &gguf_zc);
        if (gguf_zc != 1u) {
            fprintf(stderr, "[metal_prim_verify] %s HARD-GATE FAIL: gguf_mmap_zero_copy=%u != 1\n", tag, (unsigned)gguf_zc);
            ok = 0;
        }
    }

    static const int32_t toks[6] = { 3, 17, 42, 9, 65, 11 };
    float hc[64], h1[64], h2[64], lc[128], l1[128], l2[128];
    for (uint32_t t = 0u; ok && t < 6u; ++t) {
        const int32_t tc = kont_qwen4_forward_step_f32(qm, sc, toks[t], hc, lc);
        const int32_t t1 = kont_metal_prim_forward_step_with_exec(ex, qm, s1, toks[t], h1, l1);
        const int32_t t2 = kont_metal_prim_forward_step_with_exec(ex, qm, s2, toks[t], h2, l2);
        if (tc < 0 || t1 != tc || t2 != tc ||
            !prim_v_check_tol(tag, t, h1, hc, 64u, 1e-4f) ||
            !prim_v_check_tol(tag, t, l1, lc, 128u, 1e-4f) ||
            memcmp(h1, h2, sizeof(h1)) != 0 || memcmp(l1, l2, sizeof(l1)) != 0) {
            fprintf(stderr, "[metal_prim_verify] %s step=%u parity/0ulp fail cpu=%d g1=%d g2=%d\n", tag, t, tc, t1, t2);
            ok = 0;
        }
    }

    if (ok) {
        uint64_t hits = 0ULL, allocs = 0ULL, gdn_f = 0ULL, qsa_f = 0ULL, moe_ff = 0ULL;
        kont_metal_prim_exec_stats(ex, &hits, &allocs, NULL);
        kont_metal_prim_quant_stats(ex, NULL, NULL, &gguf_zc);
        kont_metal_prim_layer_stats(ex, &gdn_f, &qsa_f, &moe_ff);
        if (gguf_zc != 1u || hits == 0ULL || allocs != 0ULL || !gdn_f || !qsa_f || !moe_ff) {
            fprintf(stderr, "[metal_prim_verify] %s telemetry fail: zc=%u hits=%llu allocs=%llu gdn=%llu qsa=%llu moe=%llu\n",
                    tag, (unsigned)gguf_zc, (unsigned long long)hits, (unsigned long long)allocs,
                    (unsigned long long)gdn_f, (unsigned long long)qsa_f, (unsigned long long)moe_ff);
            ok = 0;
        }
    }

    kont_qwen4_session_destroy(s2); kont_qwen4_session_destroy(s1); kont_qwen4_session_destroy(sc);
    kont_metal_prim_exec_destroy(ex); kont_model_destroy(km);
    return ok;
}

static int prim_verify_gguf_zerocopy_and_layer_fuse(const kont_metal_prim_ctx_t *ctx) {
    char dir_tmpl[] = "/tmp/kont_prim_gguf_XXXXXX";
    if (!mkdtemp(dir_tmpl)) return 0;
    char p_q4[256], p_mx[256];
    const int n1 = snprintf(p_q4, sizeof(p_q4), "%s/prim_q4_0.gguf", dir_tmpl);
    const int n2 = snprintf(p_mx, sizeof(p_mx), "%s/prim_mxfp4.gguf", dir_tmpl);
    int ok = (n1 > 0 && (size_t)n1 < sizeof(p_q4) && n2 > 0 && (size_t)n2 < sizeof(p_mx));
    const kont_qwen4_config_t cfg = {
        4u, 64u, KONT_QWEN4_HC_COUNT, 32u, 1, 16u, KONT_QWEN4_PLE_DEFAULT_SEED,
        4u, 2u, 32u, 16u, KONT_QWEN4_QSA_COMPRESS_RATIO, 4u, 32u, 8u, 1u, 0u,
        2u, 4u, 32u, 4u, 8u, 2u, 64u, 64u, 128u, 127LL, 1e-6f, 1e7f, 1u, { 0u, 0u, 0u, 1u }
    };
    if (ok) ok = prim_v_one_gguf(ctx, p_q4, &cfg, KONT_DTYPE_Q4_0,  0x600D4001ULL, "gguf_q4_0");
    if (ok) ok = prim_v_one_gguf(ctx, p_mx, &cfg, KONT_DTYPE_MXFP4, 0x600D4002ULL, "gguf_mxfp4");
    (void)unlink(p_q4); (void)unlink(p_mx); (void)rmdir(dir_tmpl);
    return ok;
}

/* =========================================================================
 * 3. Real `Qwen4-35B-A3B` Geometry Micro-Gate (E=256 Top-8, nk=16/nv=32/dk=128, K=2048)
 * ========================================================================= */

static int prim_verify_35b_geometry_microgate(const kont_metal_prim_ctx_t *ctx) {
    if (!ctx || !ctx->pso_moe_router_topk || !ctx->pso_gdn_recurrence || !ctx->pso_quant_matvec) return 0;

    /* 1. MoE Router Top-K at E=256, K=8. */
    {
        const uint32_t E = 256u, K = 8u;
        id<MTLBuffer> bpr = prim_buf_empty(ctx->device, E * sizeof(float));
        id<MTLBuffer> bids = prim_buf_empty(ctx->device, K * sizeof(uint32_t));
        id<MTLBuffer> bw = prim_buf_empty(ctx->device, K * sizeof(float));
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
        kont_prim_moe_router_params_t prt = { E, K, 0u, 0u };
        if (!prim_dispatch_3buf(ctx, ctx->pso_moe_router_topk, bpr, bids, bw, &prt, sizeof(prt),
                                MTLSizeMake(1, 1, 1), MTLSizeMake(32, 1, 1)) ||
            memcmp(bids.contents, ids_ref, sizeof(ids_ref)) != 0 ||
            !prim_v_check_tol("35b_router_topw", 0u, (const float *)bw.contents, w_ref, K, 1e-6f)) return 0;
    }

    /* 2. GDN Recurrence at nk=16, nv=32, dk=128. */
    {
        const uint32_t nk = 16u, nv = 32u, dk = 128u, rep = nv / nk;
        const size_t qkv_n = (size_t)(2u * nk + nv) * dk, vd_n = (size_t)nv * dk, s_n = (size_t)nv * dk * dk;
        const float eps = 1e-6f;
        id<MTLBuffer> bqkv = prim_buf_empty(ctx->device, qkv_n * sizeof(float)), bz  = prim_buf_empty(ctx->device, vd_n * sizeof(float));
        id<MTLBuffer> ba   = prim_buf_empty(ctx->device, nv    * sizeof(float)), bb  = prim_buf_empty(ctx->device, nv   * sizeof(float));
        id<MTLBuffer> bal  = prim_buf_empty(ctx->device, nv    * sizeof(float)), bdt = prim_buf_empty(ctx->device, nv   * sizeof(float));
        id<MTLBuffer> bnw  = prim_buf_empty(ctx->device, dk    * sizeof(float)), bS  = prim_buf_empty(ctx->device, s_n  * sizeof(float));
        id<MTLBuffer> by   = prim_buf_empty(ctx->device, vd_n  * sizeof(float));
        float *S_ref = (float *)malloc(s_n * sizeof(float)), *y_ref = (float *)malloc(vd_n * sizeof(float));
        if (!bqkv || !bz || !ba || !bb || !bal || !bdt || !bnw || !bS || !by || !S_ref || !y_ref) { free(S_ref); free(y_ref); return 0; }
        prim_v_fill((float *)bqkv.contents, qkv_n, 101u, 0.20f); prim_v_fill((float *)bz.contents,  vd_n, 203u, 0.50f);
        prim_v_fill((float *)ba.contents,   nv,    307u, 0.40f); prim_v_fill((float *)bb.contents,  nv,   409u, 0.40f);
        prim_v_fill((float *)bal.contents,  nv,    503u, 0.30f); prim_v_fill((float *)bdt.contents, nv,   601u, 0.20f);
        prim_v_fill((float *)bnw.contents,  dk,    701u, 0.10f); prim_v_fill((float *)bS.contents,  s_n,  809u, 0.05f);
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

        kont_prim_gdn_rec_params_t pr = { nk, nv, dk, eps };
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
                   prim_v_check_tol("35b_gdn_rec_y", 0u, (const float *)by.contents, y_ref, vd_n, 1e-4f) &&
                   prim_v_check_tol("35b_gdn_rec_S", 0u, (const float *)bS.contents, S_ref, s_n,  1e-4f);
        }
        free(S_ref); free(y_ref);
        if (!ok_g) return 0;
    }

    /* 3. Quantized Matvec at N=64, K=2048 on Q4_0 & MXFP4. */
    {
        const uint32_t N = 64u, K = 2048u, nb = K >> 5u;
        id<MTLBuffer> bx = prim_buf_empty(ctx->device, K * sizeof(float)), bo = prim_buf_empty(ctx->device, N * sizeof(float));
        if (!bx || !bo) return 0;
        prim_v_fill((float *)bx.contents, K, 907u, 0.5f);
        static const uint32_t dts[2] = { (uint32_t)KONT_DTYPE_Q4_0, (uint32_t)KONT_DTYPE_MXFP4 }, bsz[2] = { 18u, 17u };
        static const char *tags[2] = { "35b_qmv_q4_0", "35b_qmv_mxfp4" };
        for (uint32_t di = 0u; di < 2u; ++di) {
            const uint32_t rs = nb * bsz[di];
            const size_t w_bytes = (size_t)N * (size_t)rs;
            id<MTLBuffer> bw = prim_buf_empty(ctx->device, w_bytes);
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
            kont_metal_prim_encode_quant_matvec(enc, ctx, bw, 0ULL, 0u, N, K, dts[di], rs, bx, bo);
            [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted ||
                !prim_v_check_tol(tags[di], 0u, (const float *)bo.contents, ref_out, N, 1e-4f)) return 0;
        }
    }
    return 1;
}

/* =========================================================================
 * 4. Hard-Gated Zero-Copy Session, COW Detach/Rewind, 3xGDN Super-CB & QSA Prep
 * ========================================================================= */

static int prim_verify_sess_zerocopy_and_full_layer(const kont_metal_prim_ctx_t *ctx) {
    const kont_qwen4_config_t cfg = {
        4u, 64u, KONT_QWEN4_HC_COUNT, 16u, 1, 8u, KONT_QWEN4_PLE_DEFAULT_SEED,
        4u, 2u, 16u, 8u, KONT_QWEN4_QSA_COMPRESS_RATIO, 2u, 16u, 8u, 1u, 0u,
        2u, 4u, 16u, 4u, 8u, 2u, 32u, 32u, 64u, 63LL, 1e-6f, 1e7f, 1u, { 0u, 0u, 0u, 1u }
    };
    kont_qwen4_model_t *m = kont_qwen4_model_create_synthetic(&cfg, 0x700D0073ULL);
    if (!m) return 0;
    kont_metal_prim_exec_t *ex = kont_metal_prim_exec_create(ctx->device, m);
    kont_qwen4_session_t *s_cpu = kont_qwen4_session_create(m, 32u), *s_gpu = kont_qwen4_session_create(m, 32u);
    int ok = (ex && s_cpu && s_gpu);

    float hc[64], hg[64], lc[64], lg[64], last_hg[64];
    int32_t last_tg = 0;
    memset(last_hg, 0, sizeof(last_hg));

    for (uint32_t t = 0u; ok && t < 8u; ++t) {
        const int32_t tok = (int32_t)((t * 9u + 3u) % 63u);
        const int32_t tc  = kont_qwen4_forward_step_f32(m, s_cpu, tok, hc, lc);
        const int32_t tg  = kont_metal_prim_forward_step_with_exec(ex, m, s_gpu, tok, hg, lg);
        if (tc < 0 || tg != tc || !prim_v_check_tol("sess_hidden", t, hg, hc, 64u, 1e-4f) ||
            !prim_v_check_tol("sess_logits", t, lg, lc, 64u, 1e-4f) || ex->buf_sess_state != nil) {
            fprintf(stderr, "[metal_prim_verify] sess step=%u parity/unbind fail cpu=%d gpu=%d bound=%d\n",
                    t, tc, tg, ex->buf_sess_state != nil ? 1 : 0);
            ok = 0;
        }
    }

    if (ok) {
        kont_qwen4_session_t *snap = kont_qwen4_session_clone(s_gpu);
        void *b_snap = NULL, *b_det = NULL; size_t sz_snap = 0u, sz_det = 0u;
        int32_t ta[4], tb[4]; float ha[4][64], hb[4][64], la[4][64], lb[4][64];
        if (!snap || !kont_qwen4_session_state_backing(snap, &b_snap, &sz_snap) || !b_snap || !sz_snap) ok = 0;
        for (uint32_t k = 0u; ok && k < 4u; ++k) {
            const int32_t tok = (int32_t)(((8u + k) * 13u + 5u) % 63u);
            const int32_t tc  = kont_qwen4_forward_step_f32(m, s_cpu, tok, hc, lc);
            ta[k] = kont_metal_prim_forward_step_with_exec(ex, m, s_gpu, tok, ha[k], la[k]);
            if (tc < 0 || ta[k] != tc || !prim_v_check_tol("cow_hidden", 8u + k, ha[k], hc, 64u, 1e-4f) ||
                !prim_v_check_tol("cow_logits", 8u + k, la[k], lc, 64u, 1e-4f) || ex->buf_sess_state != nil) ok = 0;
        }
        if (ok && (!kont_qwen4_session_state_backing(s_gpu, &b_det, &sz_det) || !b_det || b_det == b_snap || sz_det != sz_snap)) ok = 0;
        if (ok && (!kont_qwen4_session_rewind(s_gpu, snap) || kont_qwen4_session_pos(s_gpu) != 8u)) ok = 0;
        for (uint32_t k = 0u; ok && k < 4u; ++k) {
            const int32_t tok = (int32_t)(((8u + k) * 13u + 5u) % 63u);
            tb[k] = kont_metal_prim_forward_step_with_exec(ex, m, s_gpu, tok, hb[k], lb[k]);
            if (tb[k] != ta[k] || ex->buf_sess_state != nil ||
                memcmp(hb[k], ha[k], sizeof(ha[k])) != 0 || memcmp(lb[k], la[k], sizeof(la[k])) != 0) ok = 0;
        }
        if (ok) { memcpy(last_hg, hb[3], sizeof(last_hg)); last_tg = tb[3]; }
        kont_qwen4_session_destroy(snap);
    }

    if (ok) {
        int32_t mtp_cpu[4], mtp_gpu[4]; uint32_t pref_cpu = 0u, pref_gpu = 0u;
        kont_metal_prim_exec_t *prev = kont_metal_prim_get_active_exec();
        kont_metal_prim_set_active_exec(ex);
        const int32_t nc = kont_qwen4_mtp_draft_with_ple_prefetch(m, s_cpu, last_hg, last_tg, 4u, mtp_cpu, &pref_cpu);
        const int32_t ng = kont_qwen4_mtp_draft_metal_with_ple_prefetch(m, s_gpu, last_hg, last_tg, 4u, mtp_gpu, &pref_gpu);
        kont_metal_prim_set_active_exec(prev);
        if (nc != 4 || ng != 4 || pref_cpu == 0u || pref_gpu != pref_cpu ||
            memcmp(mtp_gpu, mtp_cpu, sizeof(mtp_cpu)) != 0 || kont_qwen4_session_pos(s_gpu) != 12u) {
            fprintf(stderr, "[metal_prim_verify] GPU 1L MTP parity FAIL nc=%d ng=%d pref_c=%u pref_g=%u\n", nc, ng, pref_cpu, pref_gpu);
            ok = 0;
        }
    }

    if (ok) {
        uint64_t allocs = 0ULL, zc_hits = 0ULL, full_l = 0ULL;
        kont_metal_prim_exec_stats(ex, NULL, &allocs, NULL);
        kont_metal_prim_sess_stats(ex, &zc_hits, &full_l);
        const uint64_t super_cb = __atomic_load_n(&ex->gpu_gdn_run_super_cb_dispatches, __ATOMIC_RELAXED);
        const uint64_t qsa_prep = __atomic_load_n(&ex->gpu_qsa_prep_fused_dispatches,   __ATOMIC_RELAXED);
        const uint64_t mtp_gpu  = __atomic_load_n(&ex->gpu_mtp_draft_dispatches,        __ATOMIC_RELAXED);
        if (!zc_hits || !full_l || !super_cb || !qsa_prep || !mtp_gpu || allocs != 0ULL || ex->buf_sess_state != nil) {
            fprintf(stderr, "[metal_prim_verify] sess HARD-GATE FAIL: zc=%llu full=%llu super_cb=%llu qsa_prep=%llu mtp=%llu allocs=%llu bound=%d\n",
                    (unsigned long long)zc_hits, (unsigned long long)full_l, (unsigned long long)super_cb,
                    (unsigned long long)qsa_prep, (unsigned long long)mtp_gpu, (unsigned long long)allocs,
                    ex->buf_sess_state != nil ? 1 : 0);
            ok = 0;
        }
    }

    kont_qwen4_session_destroy(s_gpu); kont_qwen4_session_destroy(s_cpu);
    kont_metal_prim_exec_destroy(ex); kont_qwen4_model_destroy(m);
    if (ok && !prim_verify_35b_geometry_microgate(ctx)) ok = 0;
    return ok;
}

/* =========================================================================
 * 5. Hard Gate: 12-Kernel QSA Post-MoE + Automatic Resident GPU MTP
 * ========================================================================= */

static int prim_verify_qsa_post_and_resident_mtp(void) {
    char dir_tmpl[] = "/tmp/kont_prim_p9_XXXXXX";
    if (!mkdtemp(dir_tmpl)) return 0;
    char path[256];
    const int np = snprintf(path, sizeof(path), "%s/prim_p9_q4_0.gguf", dir_tmpl);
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
    kont_metal_prim_clear_last_attached_exec();
    kont_engine_t *eng = arena ? kont_engine_create("metal", m, arena, 4u, 32u) : NULL;
    kont_metal_prim_exec_t *ex = kont_metal_prim_last_attached_exec();
    kont_qwen4_session_t *s_cpu = (eng && ex) ? kont_qwen4_session_create(qm, 32u) : NULL;
    kont_qwen4_session_t *s_gpu = (eng && ex) ? kont_qwen4_session_create(qm, 32u) : NULL;
    ok = (ok && m && qm && arena && eng && ex && ex->owner_qm == qm && s_cpu && s_gpu);

    static const int32_t toks[6] = { 3, 17, 42, 9, 65, 11 };
    float hc[64], hg[64], lc[128], lg[128];
    int32_t last_tok = 0;
    memset(hg, 0, sizeof(hg));
    for (uint32_t t = 0u; ok && t < 6u; ++t) {
        const int32_t tc = kont_qwen4_forward_step_f32(qm, s_cpu, toks[t], hc, lc);
        const int32_t tg = kont_metal_prim_forward_step_with_exec(ex, qm, s_gpu, toks[t], hg, lg);
        if (tc < 0 || tg != tc ||
            !prim_v_check_tol("qsa_pm_hidden", t, hg, hc, 64u, 1e-4f) ||
            !prim_v_check_tol("qsa_pm_logits", t, lg, lc, 128u, 1e-4f)) {
            fprintf(stderr, "[metal_prim_verify] p9 step=%u parity FAIL cpu=%d gpu=%d\n", t, tc, tg);
            ok = 0;
        }
        last_tok = tg;
    }

    int32_t cpu_ref[4] = {0}, gpu_toks[4] = {0}, gpu_all[4] = {0};
    int32_t exp_n = 0;
    if (ok) {
        const int32_t nc = kont_qwen4_mtp_draft_with_ple_prefetch(qm, s_cpu, hg, last_tok, 4u, cpu_ref, NULL);
        if (nc != 4) ok = 0;
        for (int32_t i = 0; ok && i < nc; ++i) {
            if (cpu_ref[i] == (int32_t)cfg.eos_id) break;
            exp_n++;
        }
        kont_metal_prim_exec_t *saved = kont_metal_prim_get_active_exec();
        kont_metal_prim_set_active_exec(NULL);
        const int32_t ng     = ok ? kont_model_mtp_propose_tokens(m, hg, last_tok, 4u, (int32_t)cfg.eos_id, gpu_toks) : -1;
        const int32_t ng_all = ok ? kont_model_mtp_propose_tokens(m, hg, last_tok, 4u, -1,                  gpu_all)  : -1;
        kont_metal_prim_set_active_exec(saved);
        if (ok && (ng != exp_n || ng_all != 4 ||
                   (exp_n > 0 && memcmp(gpu_toks, cpu_ref, (size_t)exp_n * sizeof(int32_t)) != 0) ||
                   memcmp(gpu_all, cpu_ref, sizeof(cpu_ref)) != 0)) {
            fprintf(stderr, "[metal_prim_verify] resident GPU MTP parity FAIL ng=%d exp=%d ng_all=%d\n", ng, exp_n, ng_all);
            ok = 0;
        }
    }

    if (ok) {
        uint8_t gguf_zc = 0u; uint64_t allocs = 0ULL;
        kont_metal_prim_quant_stats(ex, NULL, NULL, &gguf_zc);
        kont_metal_prim_exec_stats(ex, NULL, &allocs, NULL);
        const uint64_t qsa_pm  = __atomic_load_n(&ex->gpu_qsa_post_moe_dispatches, __ATOMIC_RELAXED);
        const uint64_t mtp_gpu = __atomic_load_n(&ex->gpu_mtp_draft_dispatches,    __ATOMIC_RELAXED);
        if (gguf_zc != 1u || qsa_pm == 0ULL || mtp_gpu == 0ULL || allocs != 0ULL) {
            fprintf(stderr, "[metal_prim_verify] p9 HARD-GATE FAIL: zc=%u qsa_pm=%llu mtp=%llu allocs=%llu\n",
                    (unsigned)gguf_zc, (unsigned long long)qsa_pm, (unsigned long long)mtp_gpu, (unsigned long long)allocs);
            ok = 0;
        }
    }

    kont_engine_destroy(eng);
    if (ok && kont_metal_prim_last_attached_exec() != NULL) {
        fprintf(stderr, "[metal_prim_verify] resident MTP detach FAIL on engine_destroy\n");
        ok = 0;
    }
    if (ok) {
        int32_t post_toks[4] = {0}, post_all[4] = {0};
        const int32_t np1 = kont_model_mtp_propose_tokens(m, hg, last_tok, 4u, (int32_t)cfg.eos_id, post_toks);
        const int32_t np2 = kont_model_mtp_propose_tokens(m, hg, last_tok, 4u, -1,                  post_all);
        if (np1 != exp_n || np2 != 4 ||
            (exp_n > 0 && memcmp(post_toks, cpu_ref, (size_t)exp_n * sizeof(int32_t)) != 0) ||
            memcmp(post_all, cpu_ref, sizeof(cpu_ref)) != 0) {
            fprintf(stderr, "[metal_prim_verify] post-destroy CPU MTP fallback FAIL np1=%d np2=%d\n", np1, np2);
            ok = 0;
        }
    }

    kont_qwen4_session_destroy(s_gpu); kont_qwen4_session_destroy(s_cpu);
    kont_arena_destroy(arena); kont_model_destroy(m);
    (void)unlink(path); (void)rmdir(dir_tmpl);
    return ok;
}

/* =========================================================================
 * 6. Top-Level Live End-to-End Metal Verifier (`kont_verify_qwen4_moe_full_metal_0ulp`)
 * ========================================================================= */

int32_t kont_verify_qwen4_moe_full_metal_0ulp(void) {
    @autoreleasepool {
        const kont_metal_prim_ctx_t *ctx = kont_metal_prim_get_ctx();
        if (!ctx) return 0;

        const kont_qwen4_config_t cfg = {
            4u, 64u, KONT_QWEN4_HC_COUNT, 16u, 1, 8u, KONT_QWEN4_PLE_DEFAULT_SEED,
            4u, 2u, 16u, 8u, KONT_QWEN4_QSA_COMPRESS_RATIO, 2u, 16u, 16u, 1u, 1u,
            2u, 4u, 16u, 4u, 8u, 2u, 32u, 32u, 64u, 63LL, 1e-6f, 1e7f, 1u, { 0u, 0u, 0u, 1u }
        };
        kont_qwen4_model_t *m = kont_qwen4_model_create_synthetic(&cfg, 0x3D4C0073ULL);
        if (!m) return 0;
        kont_metal_prim_exec_t *ex = kont_metal_prim_exec_create(ctx->device, m);
        kont_qwen4_session_t *sess_cpu  = kont_qwen4_session_create(m, 32u);
        kont_qwen4_session_t *sess_gpu1 = kont_qwen4_session_create(m, 32u);
        kont_qwen4_session_t *sess_gpu2 = kont_qwen4_session_create(m, 32u);
        if (!ex || !sess_cpu || !sess_gpu1 || !sess_gpu2) {
            kont_metal_prim_exec_destroy(ex); kont_qwen4_session_destroy(sess_cpu);
            kont_qwen4_session_destroy(sess_gpu1); kont_qwen4_session_destroy(sess_gpu2);
            kont_qwen4_model_destroy(m);
            return 0;
        }

        kont_metal_prim_exec_t *prev_ex = kont_metal_prim_get_active_exec();
        kont_metal_prim_set_active_exec(ex);
        const kont_prim_metal_counts_t c0 = kont_metal_prim_counts_snapshot();
        float h_cpu[64], h_g1[64], h_g2[64], l_cpu[64], l_g1[64], l_g2[64];
        int32_t last_gpu_tok = 0;
        int ok = 1;

        for (uint32_t t = 0u; t < 20u && ok; ++t) {
            const int32_t tok = (int32_t)((t * 7u + 5u) % 63u);
            const int32_t tc  = kont_qwen4_forward_step_f32(m, sess_cpu, tok, h_cpu, l_cpu);
            const int32_t tg1 = kont_qwen4_forward_step_metal_f32(m, sess_gpu1, tok, h_g1, l_g1);
            const int32_t tg2 = kont_qwen4_forward_step_metal_f32(m, sess_gpu2, tok, h_g2, l_g2);
            if (tc < 0 || tg1 != tc || tg2 != tc ||
                !prim_v_check_tol("full_hidden", t, h_g1, h_cpu, 64u, 1e-4f) ||
                !prim_v_check_tol("full_logits", t, l_g1, l_cpu, 64u, 1e-4f) ||
                memcmp(h_g1, h_g2, sizeof(h_g1)) != 0 || memcmp(l_g1, l_g2, sizeof(l_g1)) != 0) {
                fprintf(stderr, "[metal_prim_verify] step=%u parity/0ulp fail cpu=%d g1=%d g2=%d\n", t, tc, tg1, tg2);
                ok = 0;
            }
            last_gpu_tok = tg1;
        }

        if (ok) {
            uint64_t hits = 0ULL, allocs = 0ULL, qmv = 0ULL, moe_f = 0ULL, gdn_f = 0ULL, qsa_f = 0ULL, moe_ff = 0ULL;
            kont_metal_prim_exec_stats(ex, &hits, &allocs, NULL);
            kont_metal_prim_quant_stats(ex, &qmv, &moe_f, NULL);
            kont_metal_prim_layer_stats(ex, &gdn_f, &qsa_f, &moe_ff);
            if (!hits || allocs != 0ULL || !qmv || !moe_f || !gdn_f || !qsa_f || !moe_ff) {
                fprintf(stderr, "[metal_prim_verify] cache/fuse fail: hits=%llu allocs=%llu qmv=%llu moe=%llu gdn=%llu qsa=%llu mff=%llu\n",
                        (unsigned long long)hits, (unsigned long long)allocs, (unsigned long long)qmv,
                        (unsigned long long)moe_f, (unsigned long long)gdn_f, (unsigned long long)qsa_f, (unsigned long long)moe_ff);
                ok = 0;
            }
        }

        if (ok) {
            const long psz_l = sysconf(_SC_PAGESIZE);
            const size_t psz = (psz_l >= 4096L) ? (size_t)psz_l : 4096u;
            void *aligned_ple = NULL;
            if (posix_memalign(&aligned_ple, psz, psz) == 0 && aligned_ple) {
                memset(aligned_ple, 0, psz);
                uint8_t is_zc = 0u;
                id<MTLBuffer> zc_buf = kont_metal_prim_wrap_or_copy(ctx->device, aligned_ple, psz, &is_zc);
                if (!zc_buf || !is_zc) { fprintf(stderr, "[metal_prim_verify] zero-copy PLE wrap failed\n"); ok = 0; }
                zc_buf = nil;
                free(aligned_ple);
            } else ok = 0;
        }

        if (ok) {
            int32_t mtp_draft[4]; uint32_t mtp_pref = 0u;
            if (kont_qwen4_mtp_draft_metal_with_ple_prefetch(m, sess_gpu1, h_g1, last_gpu_tok, 4u, mtp_draft, &mtp_pref) != 4 ||
                mtp_pref == 0u || kont_qwen4_session_pos(sess_gpu1) != 20u) {
                fprintf(stderr, "[metal_prim_verify] 1L MTP draft + PLE prefetch check failed\n");
                ok = 0;
            }
        }

        if (ok) {
            const kont_prim_metal_counts_t c1 = kont_metal_prim_counts_snapshot();
            if (c1.rmsnorm_zc <= c0.rmsnorm_zc || c1.hc_pre_mix <= c0.hc_pre_mix ||
                c1.hc_post_inject <= c0.hc_post_inject || c1.qsa_compress <= c0.qsa_compress ||
                c1.qsa_score <= c0.qsa_score || c1.ple_gather <= c0.ple_gather) {
                fprintf(stderr, "[metal_prim_verify] missing GPU kernel dispatch\n");
                ok = 0;
            }
        }

        if (ok) {
            kont_qwen4_session_t *snap = kont_qwen4_session_clone(sess_gpu1);
            int32_t ta[4], tb[4]; float ha[4][64], hb[4][64], la[4][64], lb[4][64];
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
                        fprintf(stderr, "[metal_prim_verify] COW rewind replay step=%u 0-ULP FAIL\n", k);
                        ok = 0;
                    }
                }
                kont_qwen4_session_destroy(snap);
            }
        }

        if (ok) {
            uint64_t allocs = 0ULL;
            kont_metal_prim_exec_stats(ex, NULL, &allocs, NULL);
            if (allocs != 0ULL) { fprintf(stderr, "[metal_prim_verify] post-rewind allocs=%llu != 0\n", (unsigned long long)allocs); ok = 0; }
        }

        kont_metal_prim_set_active_exec(prev_ex);
        kont_metal_prim_exec_destroy(ex); kont_qwen4_session_destroy(sess_cpu);
        kont_qwen4_session_destroy(sess_gpu1); kont_qwen4_session_destroy(sess_gpu2);
        kont_qwen4_model_destroy(m);

        if (ok && !prim_verify_gguf_zerocopy_and_layer_fuse(ctx)) ok = 0;
        if (ok && !prim_verify_sess_zerocopy_and_full_layer(ctx)) ok = 0;
        if (ok && !prim_verify_qsa_post_and_resident_mtp()) ok = 0;
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
