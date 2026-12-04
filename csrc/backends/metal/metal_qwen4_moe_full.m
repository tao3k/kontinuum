/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0073 Phase 3D: Full Multi-Layer Apple Silicon Metal Forward Execution &
 * Live 0-ULP Parity/Repeatability/COW-Rewind Verifier for `qwen4_moe`.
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

#include "kont_qwen4_engine.h"
#include "metal_qwen4_internal.h"

/* =========================================================================
 * Live Per-Kernel GPU Dispatch Telemetry (Proves All 6 C4-Tile PSOs Run)
 * ========================================================================= */

typedef struct {
    uint64_t rmsnorm_zc;
    uint64_t hc_pre_mix;
    uint64_t hc_post_inject;
    uint64_t qsa_compress;
    uint64_t qsa_score;
    uint64_t ple_gather;
} qwen4_metal_counts_t;

static qwen4_metal_counts_t g_qwen4_metal_counts;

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

/* =========================================================================
 * 6 C4-Tile Metal GPU Accelerator Callbacks for `kont_qwen4_accel_ops_t`
 * ========================================================================= */

static int32_t qwen4_metal_rmsnorm_zc_cb(const float *x, const float *w, float *out,
                                         uint32_t n_streams, uint32_t H, float eps) {
    if (!kont_metal_qwen4_rmsnorm_zc_f32(x, w, out, n_streams, H, eps)) return 0;
    qwen4_cnt_inc(&g_qwen4_metal_counts.rmsnorm_zc);
    return 1;
}

static int32_t qwen4_metal_hc_pre_mix_cb(const float *h_4H, const float *hc_norm_w,
                                         const float *w_down, const float *w_up,
                                         const float *w_inject, uint32_t H,
                                         uint32_t lowrank, float eps,
                                         float *out_x_H, float *out_alpha_4) {
    if (!kont_metal_qwen4_hc_pre_mix_f32(h_4H, hc_norm_w, w_down, w_up, w_inject,
                                         H, lowrank, eps, out_x_H, out_alpha_4)) return 0;
    qwen4_cnt_inc(&g_qwen4_metal_counts.hc_pre_mix);
    return 1;
}

static int32_t qwen4_metal_hc_post_inject_cb(float *h_4H, const float *y_H,
                                             const float *alpha_4, uint32_t H) {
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
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx) return 0;
        const size_t k_bytes = 4u * (size_t)D * sizeof(float);
        const size_t d_bytes = (size_t)D * sizeof(float);
        id<MTLBuffer> bk = qwen4_buf_from(ctx->device, k_4xD, k_bytes);
        id<MTLBuffer> bw = k_ln_w ? qwen4_buf_from(ctx->device, k_ln_w, d_bytes) : bk;
        id<MTLBuffer> bo = qwen4_buf_empty(ctx->device, d_bytes);
        if (!bk || !bw || !bo) return 0;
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
    if (!q_idx_HxD || !k_bars_GxD || !out_scores_G || n_q_heads == 0u || D == 0u || G == 0u)
        return 0;
    @autoreleasepool {
        const kont_qwen4_metal_ctx_t *ctx = kont_qwen4_metal_get_ctx();
        if (!ctx) return 0;
        const size_t q_bytes = (size_t)n_q_heads * (size_t)D * sizeof(float);
        const size_t k_bytes = (size_t)G * (size_t)D * sizeof(float);
        const size_t s_bytes = (size_t)G * sizeof(float);
        id<MTLBuffer> bq = qwen4_buf_from(ctx->device, q_idx_HxD, q_bytes);
        id<MTLBuffer> bk = qwen4_buf_from(ctx->device, k_bars_GxD, k_bytes);
        id<MTLBuffer> bs = qwen4_buf_empty(ctx->device, s_bytes);
        if (!bq || !bk || !bs) return 0;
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
    if (!kont_metal_qwen4_ple_gather_bf16_f32(table_bf16, n_rows, head_dim, row_idx_16, out_f32))
        return 0;
    qwen4_cnt_inc(&g_qwen4_metal_counts.ple_gather);
    return 1;
}

static const kont_qwen4_accel_ops_t k_metal_accel_ops = {
    .rmsnorm_zc         = qwen4_metal_rmsnorm_zc_cb,
    .hc_pre_mix         = qwen4_metal_hc_pre_mix_cb,
    .hc_post_inject     = qwen4_metal_hc_post_inject_cb,
    .qsa_compress_block = qwen4_metal_qsa_compress_single,
    .qsa_score_blocks   = qwen4_metal_qsa_score_blocks,
    .ple_gather_bf16    = qwen4_metal_ple_gather_cb,
};

int32_t kont_qwen4_forward_step_metal_f32(kont_qwen4_model_t *model,
                                          kont_qwen4_session_t *sess,
                                          int32_t token_id,
                                          float *out_hidden_H,
                                          float *out_logits_V) {
    if (!kont_qwen4_metal_get_ctx()) return -1;
    return kont_qwen4_forward_step_accel_f32(model, sess, token_id, &k_metal_accel_ops,
                                             out_hidden_H, out_logits_V);
}

/* =========================================================================
 * Live Full Multi-Layer Metal GPU Parity, 0-ULP Repeatability & COW Verifier
 * ========================================================================= */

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
        fprintf(stderr, "[qwen4_metal_full] %s step=%u max_diff=%g > tol=%g\n",
                tag, step, (double)md, (double)tol);
        return 0;
    }
    return 1;
}

int32_t kont_verify_qwen4_moe_full_metal_0ulp(void) {
    @autoreleasepool {
        if (!kont_qwen4_metal_get_ctx()) return 0;

        /* 4L = 3 GDN + 1 QSA, 4-stream HC, layers.1 PLE, Sparse MoE, 1L MTP. */
        const kont_qwen4_config_t cfg = {
            .n_layers           = 4u,
            .hidden_dim         = 64u,
            .hc_count           = KONT_QWEN4_HC_COUNT,
            .hc_lowrank         = 16u,
            .ple_layer_id       = 1,
            .ple_head_dim       = 8u,
            .ple_seed           = KONT_QWEN4_PLE_DEFAULT_SEED,
            .n_q_heads          = 4u,
            .n_kv_heads         = 2u,
            .head_dim           = 16u,
            .rotary_dim         = 8u,
            .qsa_compress_ratio = KONT_QWEN4_QSA_COMPRESS_RATIO,
            .qsa_idx_heads      = 2u,
            .qsa_idx_dim        = 16u,
            .qsa_budget         = 16u, /* 4 blocks of 4 tokens */
            .qsa_sink           = 1u,
            .qsa_local          = 1u,
            .gdn_n_k_heads      = 2u,
            .gdn_n_v_heads      = 4u,
            .gdn_head_dim       = 16u,
            .gdn_conv_kernel    = 4u,
            .n_routed_experts   = 8u,
            .n_experts_per_tok  = 2u,
            .moe_ffn_dim        = 32u,
            .shared_ffn_dim     = 32u,
            .vocab_size         = 64u,
            .eos_id             = 63LL,
            .rms_eps            = 1e-6f,
            .rope_theta         = 1e7f,
            .has_mtp            = 1u,
            .layer_is_qsa       = { 0u, 0u, 0u, 1u }
        };

        kont_qwen4_model_t *m = kont_qwen4_model_create_synthetic(&cfg, 0x3D4C0073ULL);
        if (!m) return 0;
        kont_qwen4_session_t *sess_cpu  = kont_qwen4_session_create(m, 32u);
        kont_qwen4_session_t *sess_gpu1 = kont_qwen4_session_create(m, 32u);
        kont_qwen4_session_t *sess_gpu2 = kont_qwen4_session_create(m, 32u);
        if (!sess_cpu || !sess_gpu1 || !sess_gpu2) {
            kont_qwen4_session_destroy(sess_cpu);
            kont_qwen4_session_destroy(sess_gpu1);
            kont_qwen4_session_destroy(sess_gpu2);
            kont_qwen4_model_destroy(m);
            return 0;
        }

        const qwen4_metal_counts_t c0 = qwen4_cnt_snapshot();
        float h_cpu[64], h_g1[64], h_g2[64];
        float l_cpu[64], l_g1[64], l_g2[64];
        int32_t last_gpu_tok = 0;
        int ok = 1;

        /* 20 decode steps -> valid_len up to 20 > qsa_budget=16 triggers real
         * sparse QSA block compression + GPU `qsa_index_score` selection. */
        for (uint32_t t = 0u; t < 20u && ok; ++t) {
            const int32_t tok = (int32_t)((t * 7u + 5u) % 63u);
            const int32_t tc  = kont_qwen4_forward_step_f32(m, sess_cpu, tok, h_cpu, l_cpu);
            const int32_t tg1 = kont_qwen4_forward_step_metal_f32(m, sess_gpu1, tok, h_g1, l_g1);
            const int32_t tg2 = kont_qwen4_forward_step_metal_f32(m, sess_gpu2, tok, h_g2, l_g2);
            if (tc < 0 || tg1 != tc || tg2 != tc) {
                fprintf(stderr, "[qwen4_metal_full] step=%u argmax mismatch cpu=%d gpu1=%d gpu2=%d\n",
                        t, tc, tg1, tg2);
                ok = 0;
                break;
            }
            last_gpu_tok = tg1;
            if (!qwen4_full_check_tol("hidden", t, h_g1, h_cpu, 64u, 1e-4f) ||
                !qwen4_full_check_tol("logits", t, l_g1, l_cpu, 64u, 1e-4f)) {
                ok = 0;
                break;
            }
            if (memcmp(h_g1, h_g2, sizeof(h_g1)) != 0 || memcmp(l_g1, l_g2, sizeof(l_g1)) != 0) {
                fprintf(stderr, "[qwen4_metal_full] step=%u GPU repeatability 0-ULP FAIL\n", t);
                ok = 0;
                break;
            }
        }

        /* Verify 1L MTP drafting + PLE lookahead prefetch over Metal hidden state. */
        if (ok) {
            int32_t mtp_draft[4];
            uint32_t mtp_pref = 0u;
            if (kont_qwen4_mtp_draft_with_ple_prefetch(m, sess_gpu1, h_g1, last_gpu_tok,
                                                       4u, mtp_draft, &mtp_pref) != 4 ||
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
                fprintf(stderr,
                        "[qwen4_metal_full] missing GPU kernel dispatch: rms=%llu pre=%llu post=%llu cmp=%llu scr=%llu ple=%llu\n",
                        (unsigned long long)(c1.rmsnorm_zc - c0.rmsnorm_zc),
                        (unsigned long long)(c1.hc_pre_mix - c0.hc_pre_mix),
                        (unsigned long long)(c1.hc_post_inject - c0.hc_post_inject),
                        (unsigned long long)(c1.qsa_compress - c0.qsa_compress),
                        (unsigned long long)(c1.qsa_score - c0.qsa_score),
                        (unsigned long long)(c1.ple_gather - c0.ple_gather));
                ok = 0;
            }
        }

        /* O(1) COW clone -> advance 4 steps -> rewind -> replay 4 steps: 0-ULP identical. */
        if (ok) {
            kont_qwen4_session_t *snap = kont_qwen4_session_clone(sess_gpu1);
            int32_t ta[4], tb[4];
            float ha[4][64], hb[4][64], la[4][64], lb[4][64];
            if (!snap) {
                ok = 0;
            } else {
                for (uint32_t k = 0u; k < 4u && ok; ++k) {
                    const int32_t tok = (int32_t)(((20u + k) * 11u + 3u) % 63u);
                    ta[k] = kont_qwen4_forward_step_metal_f32(m, sess_gpu1, tok, ha[k], la[k]);
                    if (ta[k] < 0) ok = 0;
                }
                if (ok && (!kont_qwen4_session_rewind(sess_gpu1, snap) ||
                           kont_qwen4_session_pos(sess_gpu1) != 20u)) {
                    fprintf(stderr, "[qwen4_metal_full] COW rewind failed\n");
                    ok = 0;
                }
                for (uint32_t k = 0u; k < 4u && ok; ++k) {
                    const int32_t tok = (int32_t)(((20u + k) * 11u + 3u) % 63u);
                    tb[k] = kont_qwen4_forward_step_metal_f32(m, sess_gpu1, tok, hb[k], lb[k]);
                    if (tb[k] != ta[k] ||
                        memcmp(hb[k], ha[k], sizeof(ha[k])) != 0 ||
                        memcmp(lb[k], la[k], sizeof(la[k])) != 0) {
                        fprintf(stderr, "[qwen4_metal_full] COW rewind replay step=%u 0-ULP FAIL\n", k);
                        ok = 0;
                    }
                }
                kont_qwen4_session_destroy(snap);
            }
        }

        kont_qwen4_session_destroy(sess_cpu);
        kont_qwen4_session_destroy(sess_gpu1);
        kont_qwen4_session_destroy(sess_gpu2);
        kont_qwen4_model_destroy(m);
        return ok ? 1 : 0;
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
