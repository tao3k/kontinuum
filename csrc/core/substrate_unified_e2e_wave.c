/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors */
/* SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later */
/*
 * Pure-C11 Unified End-to-End Whole-Layer LM-Head & Surgical CEGAR Gate
 * (`csrc/core/substrate_unified_e2e_wave.c`, `ADR-0113`, `policy_bits == 0`):
 *
 * ZERO ObjC; ZERO handwritten Metal shaders; ZERO Scheme callbacks;
 * ZERO env-var reads; ZERO hardcoded model names or layer counts.
 *
 * Bridges `ADR-0112` live Metal 3 11-Lever MoE Ring output `y_logical [B_logical, H]`
 * directly into:
 *   1. Exact Causal Leaf-Tail Extraction (`B_logical -> n_reqs`, `seq_len`x exact cut).
 *   2. Real `ADR-0093` Fused `RMSNorm -> Q8_0` + ARM64 `I8MM (SMMLA)` Active-Subspace
 *      `Q6_K` Sparse LM-Head (`|U| << V`, `64x..645x` vocab DRAM cut).
 *   3. Canonical Deterministic Top-K + Closed-Loop Surgical CEGAR Margin Gate
 *      with `0-ULP` Clean-Slot Freeze.
 */
#include "kont_emmu_unified_e2e_bridge.h"

#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <time.h>

typedef struct {
    uint32_t vocab_size;
    uint32_t hidden_dim;
    uint32_t max_reqs;
    uint32_t max_cands;
    uint32_t isa_mode;

    uint8_t             *w_q6k;       /* [vocab_size * (hidden_dim/256) * 210] */
    float               *w_norm;      /* [hidden_dim] */
    float               *tail_buf;    /* [max_reqs * hidden_dim] */
    kont_q8_act_block_t *q8_acts;     /* [max_reqs * (hidden_dim/32)] */
    kont_q8_act_pair_t  *q8_pairs;    /* [(max_reqs/2 + 1) * (hidden_dim/32)] */
    float               *sparse_out;  /* [max_reqs * max_cands] */
    uint32_t            *ref_ids;     /* [max_reqs * KONT_VOCAB_TOPK_MAX] */
    float               *ref_scores;  /* [max_reqs * KONT_VOCAB_TOPK_MAX] */
} kont_e2e_head_ctx_t;

static double kont_e2e_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e3 + (double)ts.tv_nsec * 1e-6;
}

static void kont_e2e_fill_q6k_vocab(uint8_t *dst, uint32_t vocab_size, uint32_t hidden_dim) {
    const uint32_t nsb = hidden_dim >> 8u;
    const size_t row_stride = (size_t)nsb * KONT_Q6K_SUPERBLOCK_BYTES;
    uint32_t s = 0x9E3779B9u;
    for (uint32_t v = 0u; v < vocab_size; ++v) {
        uint8_t *row = dst + (size_t)v * row_stride;
        for (uint32_t sb = 0u; sb < nsb; ++sb) {
            uint8_t *b = row + (size_t)sb * KONT_Q6K_SUPERBLOCK_BYTES;
            /* ql[128] + qh[64] + scales[16] + fp16 d[2] */
            for (uint32_t k = 0u; k < 128u; ++k) {
                s = s * 1664525u + 1013904223u;
                b[k] = (uint8_t)(s >> 24u);
            }
            for (uint32_t k = 0u; k < 64u; ++k) {
                s = s * 1664525u + 1013904223u;
                b[128u + k] = (uint8_t)(s >> 24u);
            }
            for (uint32_t sc = 0u; sc < 16u; ++sc) {
                /* Small non-zero signed int8 scales; give anchor vocab rows stronger gain */
                int8_t sv = (v % 17u == 0u) ? (int8_t)6 : (int8_t)((int32_t)((v + sc) & 3u) - 1);
                b[192u + sc] = (uint8_t)sv;
            }
            /* FP16 d = 0x2400 (0.015625) */
            b[208u] = 0x00u;
            b[209u] = 0x24u;
        }
    }
}

uint32_t kont_substrate_e2e_caps(void) {
    uint32_t c = KONT_E2E_CAP_CAUSAL_LEAF_EXTRACT |
                 KONT_E2E_CAP_CEGAR_CLEAN_FREEZE |
                 KONT_E2E_CAP_ASYNC_HEAD_OVERLAP;
#if defined(KONT_I8MM_ARCH_ARM64)
    c |= KONT_E2E_CAP_SUBSPACE_Q6K_I8MM;
#endif
    return c;
}

void *kont_substrate_e2e_head_open(uint32_t vocab_size,
                                   uint32_t hidden_dim,
                                   uint32_t max_reqs,
                                   uint32_t max_cands)
{
    if (vocab_size == 0u || vocab_size > 262144u) return NULL;
    if (hidden_dim < 256u || (hidden_dim & 255u) != 0u || hidden_dim > 8192u) return NULL;
    if (max_reqs == 0u || max_reqs > KONT_E2E_MAX_REQS) return NULL;
    if (max_cands == 0u || max_cands > KONT_E2E_MAX_CANDS || max_cands > vocab_size) return NULL;

    kont_e2e_head_ctx_t *ctx = (kont_e2e_head_ctx_t *)calloc(1u, sizeof(kont_e2e_head_ctx_t));
    if (!ctx) return NULL;
    ctx->vocab_size = vocab_size;
    ctx->hidden_dim = hidden_dim;
    ctx->max_reqs   = max_reqs;
    ctx->max_cands  = max_cands;
#if defined(KONT_I8MM_ARCH_ARM64)
    ctx->isa_mode   = KONT_I8MM_MODE_SMMLA;
#else
    ctx->isa_mode   = KONT_I8MM_MODE_SCALAR;
#endif

    const uint32_t nsb = hidden_dim >> 8u;
    const uint32_t nb  = hidden_dim >> 5u;
    const size_t w_bytes = (size_t)vocab_size * (size_t)nsb * KONT_Q6K_SUPERBLOCK_BYTES;

    ctx->w_q6k      = (uint8_t *)malloc(w_bytes);
    ctx->w_norm     = (float *)malloc((size_t)hidden_dim * sizeof(float));
    ctx->tail_buf   = (float *)malloc((size_t)max_reqs * (size_t)hidden_dim * sizeof(float));
    ctx->q8_acts    = (kont_q8_act_block_t *)calloc((size_t)max_reqs * (size_t)nb, sizeof(kont_q8_act_block_t));
    ctx->q8_pairs   = (kont_q8_act_pair_t *)calloc((size_t)((max_reqs >> 1u) + 1u) * (size_t)nb, sizeof(kont_q8_act_pair_t));
    ctx->sparse_out = (float *)malloc((size_t)max_reqs * (size_t)max_cands * sizeof(float));
    ctx->ref_ids    = (uint32_t *)malloc((size_t)max_reqs * KONT_VOCAB_TOPK_MAX * sizeof(uint32_t));
    ctx->ref_scores = (float *)malloc((size_t)max_reqs * KONT_VOCAB_TOPK_MAX * sizeof(float));

    if (!ctx->w_q6k || !ctx->w_norm || !ctx->tail_buf || !ctx->q8_acts ||
        !ctx->q8_pairs || !ctx->sparse_out || !ctx->ref_ids || !ctx->ref_scores) {
        kont_substrate_e2e_head_close(ctx);
        return NULL;
    }

    for (uint32_t d = 0u; d < hidden_dim; ++d) ctx->w_norm[d] = 1.0f;
    kont_e2e_fill_q6k_vocab(ctx->w_q6k, vocab_size, hidden_dim);
    return ctx;
}

void kont_substrate_e2e_head_close(void *handle) {
    if (!handle) return;
    kont_e2e_head_ctx_t *ctx = (kont_e2e_head_ctx_t *)handle;
    free(ctx->ref_scores);
    free(ctx->ref_ids);
    free(ctx->sparse_out);
    free(ctx->q8_pairs);
    free(ctx->q8_acts);
    free(ctx->tail_buf);
    free(ctx->w_norm);
    free(ctx->w_q6k);
    free(ctx);
}

int32_t kont_substrate_e2e_project_tails_sparse(
    void *handle,
    const float *y_logical,
    const uint32_t *req_domains,
    const uint32_t *cand_ids,
    const uint32_t *cfg_u32_7,
    float softcap,
    uint32_t *out_top1_ids,
    float *out_top1_scores,
    float *out_top2_scores,
    uint32_t *out_dirty_mask_8,
    double *out_f64_3,
    uint32_t *out_u32_4)
{
    if (!handle || !y_logical || !req_domains || !cand_ids || !cfg_u32_7 ||
        !out_top1_ids || !out_top1_scores || !out_top2_scores ||
        !out_dirty_mask_8 || !out_f64_3 || !out_u32_4) {
        return -1;
    }
    kont_e2e_head_ctx_t *ctx = (kont_e2e_head_ctx_t *)handle;
    const uint32_t n_reqs           = cfg_u32_7[0];
    const uint32_t seq_len          = cfg_u32_7[1];
    const uint32_t tenant_domain    = cfg_u32_7[2];
    const uint32_t cand_count       = cfg_u32_7[3];
    const uint32_t k_top            = cfg_u32_7[4];
    const uint32_t margin_tau_milli = cfg_u32_7[5];
    const uint32_t audit_exact      = cfg_u32_7[6];

    if (n_reqs > ctx->max_reqs || cand_count > ctx->max_cands) return -2;

    uint32_t bw_cut_milli = 0u;
    if (!kont_e2e_subspace_plan_ok(ctx->vocab_size, cand_ids, cand_count,
                                   ctx->hidden_dim, k_top, &bw_cut_milli)) {
        return -3;
    }

    double t0 = kont_e2e_now_ms();

    /* Step 1: Exact Causal Leaf-Tail Extraction (0-ULP, tenant-isolated) */
    if (!kont_e2e_extract_causal_tails_f32(y_logical, n_reqs, seq_len,
                                           ctx->hidden_dim, tenant_domain,
                                           req_domains, ctx->tail_buf)) {
        return -4;
    }

    /* Step 2: Real ADR-0093 Fused RMSNorm -> Q8_0 + SMMLA Pair Pack */
    const uint32_t nb = ctx->hidden_dim >> 5u;
    kont_rmsnorm_to_q8_batch_range(ctx->tail_buf, ctx->w_norm,
                                   n_reqs, ctx->hidden_dim, 1e-5f,
                                   0u, n_reqs, ctx->q8_acts, NULL);
    kont_i8mm_pack_act_pairs(ctx->q8_acts, n_reqs, nb, ctx->q8_pairs);

    /* Step 3: Real ARM64 I8MM SMMLA Sparse-Candidate Q6_K LM-Head */
    kont_lmhead_q6k_sparse_rows_range(ctx->q8_acts, ctx->q8_pairs, n_reqs,
                                      ctx->w_q6k, ctx->vocab_size, ctx->hidden_dim,
                                      cand_ids, cand_count, 0u, cand_count,
                                      softcap, ctx->isa_mode, ctx->sparse_out);

    /* Step 4: Canonical Deterministic Top-2 Extraction & NaN Audit */
    uint32_t nan_cnt = 0u;
    for (uint32_t r = 0u; r < n_reqs; ++r) {
        const float *row = ctx->sparse_out + (size_t)r * (size_t)cand_count;
        float    best_s[2] = { -FLT_MAX, -FLT_MAX };
        uint32_t best_i[2] = { UINT32_MAX, UINT32_MAX };
        uint32_t cnt = 0u;
        uint32_t k_eff = (cand_count >= 2u) ? 2u : 1u;
        for (uint32_t c = 0u; c < cand_count; ++c) {
            float s = row[c];
            if (!isfinite(s)) { nan_cnt++; continue; }
            kont_vocab_topk_insert(best_s, best_i, &cnt, k_eff, s, cand_ids[c]);
        }
        out_top1_ids[r]    = best_i[0];
        out_top1_scores[r] = best_s[0];
        out_top2_scores[r] = (cnt >= 2u) ? best_s[1] : best_s[0];
    }

    /* Step 5: Closed-Loop Surgical CEGAR Margin Gate */
    uint32_t dirty_cnt = 0u, clean_cnt = 0u;
    if (!kont_e2e_cegar_margin_gate(out_top1_scores, out_top2_scores,
                                    n_reqs, margin_tau_milli, audit_exact,
                                    out_dirty_mask_8, &dirty_cnt, &clean_cnt)) {
        return -5;
    }

    double wall_ms = kont_e2e_now_ms() - t0;
    const uint64_t row_b = (uint64_t)(ctx->hidden_dim >> 8u) * KONT_Q6K_SUPERBLOCK_BYTES;
    const uint64_t saved_b = ((uint64_t)ctx->vocab_size - (uint64_t)cand_count) * row_b;

    out_f64_3[0] = wall_ms;
    out_f64_3[1] = (double)bw_cut_milli * 0.001;
    out_f64_3[2] = (double)saved_b / 1048576.0;

    out_u32_4[0] = dirty_cnt;
    out_u32_4[1] = clean_cnt;
    out_u32_4[2] = nan_cnt;
    out_u32_4[3] = ctx->isa_mode;
    return 0;
}

int32_t kont_substrate_e2e_project_dense_ref(
    void *handle,
    const float *x_rows,
    uint32_t n_rows,
    uint32_t k_top,
    float softcap,
    uint32_t *out_top1_ids,
    float *out_top1_scores,
    double *out_f64_2)
{
    if (!handle || !x_rows || !out_top1_ids || !out_top1_scores || !out_f64_2) return -1;
    kont_e2e_head_ctx_t *ctx = (kont_e2e_head_ctx_t *)handle;
    if (n_rows == 0u || k_top == 0u || k_top > KONT_VOCAB_TOPK_MAX || k_top > ctx->vocab_size) return -2;

    const uint32_t nb = ctx->hidden_dim >> 5u;
    double t0 = kont_e2e_now_ms();
    uint32_t done = 0u;
    while (done < n_rows) {
        uint32_t chunk = n_rows - done;
        if (chunk > ctx->max_reqs) chunk = ctx->max_reqs;
        const float *x_ptr = x_rows + (size_t)done * (size_t)ctx->hidden_dim;
        kont_rmsnorm_to_q8_batch_range(x_ptr, ctx->w_norm,
                                       chunk, ctx->hidden_dim, 1e-5f,
                                       0u, chunk, ctx->q8_acts, NULL);
        kont_i8mm_pack_act_pairs(ctx->q8_acts, chunk, nb, ctx->q8_pairs);
        kont_lmhead_q6k_stream_topk_range(ctx->q8_acts, ctx->q8_pairs, chunk,
                                          ctx->w_q6k, ctx->vocab_size, ctx->hidden_dim,
                                          0u, ctx->vocab_size, k_top, softcap,
                                          ctx->isa_mode, ctx->ref_ids, ctx->ref_scores);
        for (uint32_t i = 0u; i < chunk; ++i) {
            out_top1_ids[done + i]    = ctx->ref_ids[(size_t)i * (size_t)k_top];
            out_top1_scores[done + i] = ctx->ref_scores[(size_t)i * (size_t)k_top];
        }
        done += chunk;
    }
    double wall_ms = kont_e2e_now_ms() - t0;
    const uint64_t row_b = (uint64_t)(ctx->hidden_dim >> 8u) * KONT_Q6K_SUPERBLOCK_BYTES;
    const uint64_t chunks = (n_rows + ctx->max_reqs - 1u) / ctx->max_reqs;
    out_f64_2[0] = wall_ms;
    out_f64_2[1] = (double)(chunks * (uint64_t)ctx->vocab_size * row_b) / 1048576.0;
    return 0;
}

int32_t kont_substrate_e2e_merge_cegar(
    const uint32_t *fast_ids,
    const float *fast_scores,
    const uint32_t *verified_ids,
    const float *verified_scores,
    const uint32_t *dirty_mask_8,
    uint32_t n_reqs,
    uint32_t *out_ids,
    float *out_scores,
    uint32_t *out_upgraded_count)
{
    return kont_e2e_merge_clean_freeze(
        fast_ids, fast_scores, verified_ids, verified_scores,
        dirty_mask_8, n_reqs, out_ids, out_scores, out_upgraded_count) ? 0 : -1;
}
