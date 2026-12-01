/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable C11 SIMD-Accelerated Runtime Engine for Orthogonal Frontier
 * Primitives (ADR-0019, ADR-0020 & ADR-0022; Quint #27--#28, #30;
 * Lean Thms 90--99, 104--107):
 *   - Multi-Head Latent Attention (MLA, `KONT_STATE_MLA_LATENT`) with Weight
 *     Absorption across `F32` / `F16` / Split-SoA `Q8_0` KV slabs.
 *   - Dynamic Sparse Attention (DSA) Top-K Latent Block Selection with
 *     deterministic sink-block (0) + active-tail retention.
 *   - 0-ULP Deterministic Expert-Grouped Multi-Thread NEON/AVX2 SIMD Sparse MoE
 *     (Softmax & Sigmoid + Aux-Free Bias, canonical tie-broken Top-K, batched
 *     per-expert `kont_cpu_gemm_nt_weight_slice` across ALL 8 dtypes, canonical
 *     ascending rank `k = 0..K-1` reduction + Shared Expert).
 *
 * Zero hardcoded expert/rank/block stack limits; fixture factories and
 * absorbed-vs-decompressed verifier live in `csrc/core/mla_moe_fixtures.c`.
 */

#include "kont_internal.h"

#include <float.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

void kont_mla_det_rmsnorm_f32(const float *x, const float *w, float *out, uint32_t n, float eps) {
    float ss = 0.0f;
    for (uint32_t i = 0u; i < n; ++i) ss += x[i] * x[i];
    float inv = 1.0f / sqrtf(ss / (float)n + eps);
    for (uint32_t i = 0u; i < n; ++i) out[i] = x[i] * inv * w[i];
}

void kont_mla_apply_rope_single_head(float *v, uint32_t dim, uint32_t pos, float theta, uint32_t neox) {
    uint32_t half = dim / 2u;
    for (uint32_t p = 0u; p < half; ++p) {
        float freq = 1.0f / powf(theta, (2.0f * (float)p) / (float)dim);
        float ang  = (float)pos * freq;
        float c = cosf(ang), s = sinf(ang);
        uint32_t i0 = neox ? p : (2u * p);
        uint32_t i1 = neox ? (p + half) : (2u * p + 1u);
        float x0 = v[i0], x1 = v[i1];
        v[i0] = x0 * c - x1 * s;
        v[i1] = x0 * s + x1 * c;
    }
}

/* =========================================================================
 * MLA Latent KV Slab Scatter & Read (`F32` / `F16` / Split-SoA `Q8_0`)
 * ========================================================================= */

static inline uint8_t *mla_slab_slot_ptr(const kont_model_t *m, const kont_arena_t *arena,
                                         int32_t block_id, uint32_t layer, uint32_t slot) {
    uint32_t kv_dt = kont_model_kv_dtype(m);
    size_t slot_b = (size_t)kont_mla_slot_bytes(m->mla_latent_dim, kv_dt);
    size_t layer_stride = (size_t)m->tokens_per_block * slot_b;
    return arena->slab_mem + (size_t)block_id * (size_t)arena->bytes_per_block
           + (size_t)layer * layer_stride + (size_t)slot * slot_b;
}

void kont_mla_store_latent_slot(const kont_model_t *m, const kont_arena_t *arena,
                                int32_t block_id, uint32_t layer, uint32_t slot,
                                const float *latent_vec) {
    uint32_t L = m->mla_latent_dim;
    uint32_t kv_dt = kont_model_kv_dtype(m);
    uint8_t *sp = mla_slab_slot_ptr(m, arena, block_id, layer, slot);
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        int8_t *qs = (int8_t *)sp;
        uint16_t *sc = (uint16_t *)(sp + (size_t)L);
        uint32_t ng = L >> 5u;
        for (uint32_t g = 0u; g < ng; ++g) {
            const float *src = latent_vec + (size_t)g * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(src[i]);
                if (a > amax) amax = a;
            }
            float d = amax / 127.0f;
            uint16_t dh = kont_pack_f16(d);
            sc[g] = dh;
            float df = kont_f16_to_f32(dh);
            float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                int q = (int)lrintf(src[i] * inv);
                if (q > 127) q = 127;
                if (q < -127) q = -127;
                qs[(size_t)g * 32u + i] = (int8_t)q;
            }
        }
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        uint16_t *dst = (uint16_t *)sp;
        for (uint32_t i = 0u; i < L; ++i) dst[i] = kont_pack_f16(latent_vec[i]);
    } else {
        memcpy(sp, latent_vec, (size_t)L * sizeof(float));
    }
}

void kont_mla_load_latent_slot(const kont_model_t *m, const kont_arena_t *arena,
                               int32_t block_id, uint32_t layer, uint32_t slot,
                               float *out_vec) {
    uint32_t L = m->mla_latent_dim;
    uint32_t kv_dt = kont_model_kv_dtype(m);
    const uint8_t *sp = mla_slab_slot_ptr(m, arena, block_id, layer, slot);
    if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
        const int8_t *qs = (const int8_t *)sp;
        const uint16_t *sc = (const uint16_t *)(sp + (size_t)L);
        uint32_t ng = L >> 5u;
        for (uint32_t g = 0u; g < ng; ++g) {
            float d = kont_f16_to_f32(sc[g]);
            for (uint32_t i = 0u; i < 32u; ++i) {
                out_vec[(size_t)g * 32u + i] = (float)qs[(size_t)g * 32u + i] * d;
            }
        }
    } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
        const uint16_t *src = (const uint16_t *)sp;
        for (uint32_t i = 0u; i < L; ++i) out_vec[i] = kont_f16_to_f32(src[i]);
    } else {
        memcpy(out_vec, sp, (size_t)L * sizeof(float));
    }
}

/* =========================================================================
 * Weight-Absorbed Dense & DSA Sparse-MLA Attention (SIMD Dot + All 8 Dtypes)
 * ========================================================================= */

void kont_mla_attend_row_absorbed(const kont_model_t *m, const kont_layer_weights_t *lw,
                                  const kont_seq_t *seq, uint32_t layer, uint32_t pos,
                                  const float *q_row, float *out_row,
                                  float *tmp_qabs, float *tmp_lat, float *tmp_olat,
                                  float *row_buf, float *blk_scores, uint8_t *blk_sel) {
    const uint32_t n_h      = m->n_heads;
    const uint32_t r_kv     = m->mla_kv_lora_rank;
    const uint32_t d_np     = m->mla_qk_nope_dim;
    const uint32_t d_rp     = m->mla_qk_rope_dim;
    const uint32_t d_v      = m->mla_v_head_dim;
    const uint32_t q_hd     = d_np + d_rp;
    const uint32_t tpb      = m->tokens_per_block;
    const uint32_t n_blocks = (pos / tpb) + 1u;
    const uint32_t k_blk    = m->mla_sparse_topk_blocks;
    const int      sparse   = (k_blk >= 2u && n_blocks > k_blk) ? 1 : 0;
    const float    inv_sq   = 1.0f / sqrtf((float)q_hd);

    for (uint32_t h = 0u; h < n_h; ++h) {
        const float *q_nope = q_row + (size_t)h * q_hd;
        const float *q_pe   = q_nope + d_np;

        memset(tmp_qabs, 0, (size_t)r_kv * sizeof(float));
        memset(tmp_olat, 0, (size_t)r_kv * sizeof(float));
        for (uint32_t d = 0u; d < d_np; ++d) {
            const float qd = q_nope[d];
            if (lw->wt_mla_uk.data) {
                kont_cpu_dequant_wt_row(&lw->wt_mla_uk, h * d_np + d, row_buf, r_kv);
                for (uint32_t r = 0u; r < r_kv; ++r) tmp_qabs[r] += row_buf[r] * qd;
            } else {
                const float *wr = lw->mla_w_uk + (size_t)(h * d_np + d) * r_kv;
                for (uint32_t r = 0u; r < r_kv; ++r) tmp_qabs[r] += wr[r] * qd;
            }
        }

        if (sparse) {
            memset(blk_sel, 0, (size_t)n_blocks);
            blk_sel[0u] = 1u;
            blk_sel[n_blocks - 1u] = 1u;
            for (uint32_t blk = 1u; blk + 1u < n_blocks; ++blk) {
                kont_mla_load_latent_slot(m, seq->arena, seq->block_ids[blk], layer, 0u, tmp_lat);
                blk_scores[blk] = (kont_cpu_dot_f32_0ulp(tmp_qabs, tmp_lat, r_kv) +
                                   kont_cpu_dot_f32_0ulp(q_pe, tmp_lat + r_kv, d_rp)) * inv_sq;
            }
            for (uint32_t pick = 0u; pick < k_blk - 2u; ++pick) {
                uint32_t best_b = 1u;
                float best_s = -FLT_MAX;
                int found = 0;
                for (uint32_t blk = 1u; blk + 1u < n_blocks; ++blk) {
                    if (blk_sel[blk]) continue;
                    float sc = blk_scores[blk];
                    if (!found || sc > best_s || (sc == best_s && blk < best_b)) {
                        best_s = sc;
                        best_b = blk;
                        found = 1;
                    }
                }
                if (found) blk_sel[best_b] = 1u;
            }
        }

        float m_max = -FLT_MAX;
        float l_sum = 0.0f;
        int first = 1;
        for (uint32_t blk = 0u; blk < n_blocks; ++blk) {
            if (sparse && !blk_sel[blk]) continue;
            int32_t bid = seq->block_ids[blk];
            uint32_t sl_end = (blk + 1u == n_blocks) ? ((pos % tpb) + 1u) : tpb;
            for (uint32_t sl = 0u; sl < sl_end; ++sl) {
                kont_mla_load_latent_slot(m, seq->arena, bid, layer, sl, tmp_lat);
                float sc = (kont_cpu_dot_f32_0ulp(tmp_qabs, tmp_lat, r_kv) +
                            kont_cpu_dot_f32_0ulp(q_pe, tmp_lat + r_kv, d_rp)) * inv_sq;
                float new_m = first ? sc : ((sc > m_max) ? sc : m_max);
                float alpha = first ? 0.0f : expf(m_max - new_m);
                float beta  = expf(sc - new_m);
                l_sum = l_sum * alpha + beta;
                for (uint32_t r = 0u; r < r_kv; ++r) {
                    tmp_olat[r] = tmp_olat[r] * alpha + beta * tmp_lat[r];
                }
                m_max = new_m;
                first = 0;
            }
        }
        float inv_l = (l_sum > 0.0f) ? (1.0f / l_sum) : 0.0f;
        for (uint32_t r = 0u; r < r_kv; ++r) tmp_olat[r] *= inv_l;

        kont_cpu_gemm_nt_weight_slice(out_row + (size_t)h * d_v, tmp_olat,
                                      lw->mla_w_uv, &lw->wt_mla_uv, h * d_v, 1u, d_v, r_kv);
    }
}

/* =========================================================================
 * 0-ULP Expert-Grouped Multi-Thread SIMD Sparse MoE FFN (Lean Thms 104--105)
 * ========================================================================= */

int32_t kont_cpu_moe_ffn_batch(const kont_model_t *m, const kont_layer_weights_t *lw,
                               const float *X_in, float *Y_out, uint32_t B) {
    if (!m || !lw || !X_in || !Y_out || B == 0u || m->n_routed_experts == 0u) return 0;
    const uint32_t H     = m->hidden_dim;
    const uint32_t E     = m->n_routed_experts;
    const uint32_t K     = m->n_experts_per_tok;
    const uint32_t F     = m->moe_ffn_dim;
    const uint32_t SF    = m->shared_ffn_dim;
    const uint32_t slots = B * K;

    float    *probs    = (float    *)calloc((size_t)B * E, sizeof(float));
    float    *sels     = (float    *)calloc(E, sizeof(float));
    uint8_t  *used     = (uint8_t  *)calloc(E, sizeof(uint8_t));
    uint32_t *top_e    = (uint32_t *)calloc(slots, sizeof(uint32_t));
    float    *top_w    = (float    *)calloc(slots, sizeof(float));
    uint32_t *counts   = (uint32_t *)calloc(E, sizeof(uint32_t));
    uint32_t *offsets  = (uint32_t *)calloc(E, sizeof(uint32_t));
    uint32_t *cursors  = (uint32_t *)calloc(E, sizeof(uint32_t));
    uint32_t *sorted_b = (uint32_t *)calloc(slots, sizeof(uint32_t));
    uint32_t *sorted_k = (uint32_t *)calloc(slots, sizeof(uint32_t));
    float    *x_grp    = (float    *)calloc((size_t)B * H, sizeof(float));
    float    *h1       = (float    *)calloc((size_t)B * ((F > SF) ? F : (SF > 0u ? SF : 1u)), sizeof(float));
    float    *h2       = (float    *)calloc((size_t)B * ((F > SF) ? F : (SF > 0u ? SF : 1u)), sizeof(float));
    float    *exp_y    = (float    *)calloc((size_t)B * H, sizeof(float));
    float    *out_bk   = (float    *)calloc((size_t)slots * H, sizeof(float));
    if (!probs || !sels || !used || !top_e || !top_w || !counts || !offsets || !cursors ||
        !sorted_b || !sorted_k || !x_grp || !h1 || !h2 || !exp_y || !out_bk) {
        free(probs); free(sels); free(used); free(top_e); free(top_w);
        free(counts); free(offsets); free(cursors); free(sorted_b); free(sorted_k);
        free(x_grp); free(h1); free(h2); free(exp_y); free(out_bk);
        return 0;
    }

    /* 1. Batched SIMD router logits [B, E] */
    kont_cpu_gemm_nt_weight_slice(probs, X_in, lw->moe_router, &lw->wt_moe_router, 0u, B, E, H);

    /* 2. Per-token activation + canonical tie-broken Top-K */
    for (uint32_t b = 0u; b < B; ++b) {
        float *pb = probs + (size_t)b * E;
        if (m->moe_routing_kind == (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) {
            for (uint32_t e = 0u; e < E; ++e) {
                float pr = 1.0f / (1.0f + expf(-pb[e]));
                float bias = lw->moe_router_bias ? lw->moe_router_bias[e] : 0.0f;
                pb[e]   = pr;
                sels[e] = pr + bias;
            }
        } else {
            float max_r = -FLT_MAX;
            for (uint32_t e = 0u; e < E; ++e) if (pb[e] > max_r) max_r = pb[e];
            float sum_r = 0.0f;
            for (uint32_t e = 0u; e < E; ++e) { pb[e] = expf(pb[e] - max_r); sum_r += pb[e]; }
            float inv_r = 1.0f / sum_r;
            for (uint32_t e = 0u; e < E; ++e) { pb[e] *= inv_r; sels[e] = pb[e]; }
        }
        memset(used, 0, (size_t)E);
        float top_sum = 0.0f;
        for (uint32_t k = 0u; k < K; ++k) {
            uint32_t best_e = 0u;
            float best_s = -FLT_MAX;
            int found = 0;
            for (uint32_t e = 0u; e < E; ++e) {
                if (used[e]) continue;
                float s = sels[e];
                if (!found || s > best_s || (s == best_s && e < best_e)) {
                    best_s = s; best_e = e; found = 1;
                }
            }
            used[best_e] = 1u;
            top_e[(size_t)b * K + k] = best_e;
            top_w[(size_t)b * K + k] = pb[best_e];
            counts[best_e]++;
            top_sum += pb[best_e];
        }
        if (m->moe_norm_topk_prob && top_sum > 0.0f) {
            float inv_t = 1.0f / top_sum;
            for (uint32_t k = 0u; k < K; ++k) top_w[(size_t)b * K + k] *= inv_t;
        }
    }

    /* 3. Group routed (b, k) slots by active expert e -> batched 4-row L1-tiled SIMD */
    uint32_t off = 0u;
    for (uint32_t e = 0u; e < E; ++e) {
        offsets[e] = off;
        cursors[e] = off;
        off += counts[e];
    }
    for (uint32_t s = 0u; s < slots; ++s) {
        uint32_t e = top_e[s];
        uint32_t dst = cursors[e]++;
        sorted_b[dst] = s / K;
        sorted_k[dst] = s % K;
    }

    for (uint32_t e = 0u; e < E; ++e) {
        uint32_t cnt = counts[e];
        if (cnt == 0u) continue;
        uint32_t st = offsets[e];
        for (uint32_t i = 0u; i < cnt; ++i) {
            memcpy(x_grp + (size_t)i * H, X_in + (size_t)sorted_b[st + i] * H, (size_t)H * sizeof(float));
        }
        kont_cpu_gemm_nt_weight_slice(h1, x_grp, lw->moe_w_gate, &lw->wt_moe_gate, e * F, cnt, F, H);
        kont_cpu_gemm_nt_weight_slice(h2, x_grp, lw->moe_w_up,   &lw->wt_moe_up,   e * F, cnt, F, H);
        size_t total_f = (size_t)cnt * F;
        for (size_t i = 0u; i < total_f; ++i) {
            float g = h1[i];
            h1[i] = (g / (1.0f + expf(-g))) * h2[i];
        }
        kont_cpu_gemm_nt_weight_slice(exp_y, h1, lw->moe_w_down, &lw->wt_moe_down, e * H, cnt, H, F);
        for (uint32_t i = 0u; i < cnt; ++i) {
            size_t bk = (size_t)sorted_b[st + i] * K + sorted_k[st + i];
            memcpy(out_bk + bk * H, exp_y + (size_t)i * H, (size_t)H * sizeof(float));
        }
    }

    /* 4. Canonical ascending rank-order reduction k = 0..K-1 (0-ULP batch invariance) */
    for (uint32_t b = 0u; b < B; ++b) {
        float *yb = Y_out + (size_t)b * H;
        memset(yb, 0, (size_t)H * sizeof(float));
        for (uint32_t k = 0u; k < K; ++k) {
            float w = top_w[(size_t)b * K + k];
            const float *src = out_bk + ((size_t)b * K + k) * H;
            for (uint32_t i = 0u; i < H; ++i) yb[i] += w * src[i];
        }
    }

    /* 5. Optional always-on Shared Expert (batched SIMD across all B tokens) */
    if (SF > 0u &&
        ((lw->moe_sh_gate && lw->moe_sh_up && lw->moe_sh_down) ||
         (lw->wt_moe_sh_gate.data && lw->wt_moe_sh_up.data && lw->wt_moe_sh_down.data))) {
        kont_cpu_gemm_nt_weight_slice(h1, X_in, lw->moe_sh_gate, &lw->wt_moe_sh_gate, 0u, B, SF, H);
        kont_cpu_gemm_nt_weight_slice(h2, X_in, lw->moe_sh_up,   &lw->wt_moe_sh_up,   0u, B, SF, H);
        size_t total_sf = (size_t)B * SF;
        for (size_t i = 0u; i < total_sf; ++i) {
            float g = h1[i];
            h1[i] = (g / (1.0f + expf(-g))) * h2[i];
        }
        kont_cpu_gemm_nt_weight_slice(exp_y, h1, lw->moe_sh_down, &lw->wt_moe_sh_down, 0u, B, H, SF);
        size_t total_bh = (size_t)B * H;
        for (size_t i = 0u; i < total_bh; ++i) Y_out[i] += exp_y[i];
    }

    free(probs); free(sels); free(used); free(top_e); free(top_w);
    free(counts); free(offsets); free(cursors); free(sorted_b); free(sorted_k);
    free(x_grp); free(h1); free(h2); free(exp_y); free(out_bk);
    return 1;
}

/* =========================================================================
 * Complete 0-ULP SIMD CPU Batch Forward Pass for MLA / Sparse-MLA Models
 * ========================================================================= */

int32_t kont_cpu_mla_moe_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc,
                                    int32_t deterministic_gemm, int32_t compute_logits) {
    (void)deterministic_gemm;
    if (!m || !bc || bc->cur_batch == 0u || bc->cur_batch > bc->max_batch) return 0;
    if (!kont_batch_ctx_ensure_cpu_scratch(bc, m, compute_logits != 0)) return 0;

    const uint32_t B    = bc->cur_batch;
    const uint32_t H    = m->hidden_dim;
    const uint32_t V    = m->vocab_size;
    const uint32_t n_h  = m->n_heads;
    const uint32_t r_kv = m->mla_kv_lora_rank;
    const uint32_t d_np = m->mla_qk_nope_dim;
    const uint32_t d_rp = m->mla_qk_rope_dim;
    const uint32_t q_hd = d_np + d_rp;
    const uint32_t L    = m->mla_latent_dim;
    const uint32_t F    = m->ffn_dim;
    uint32_t rbuf_sz = (H > r_kv) ? H : r_kv;

    uint32_t max_blocks = 1u;
    for (uint32_t b = 0u; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (blk_idx + 1u > max_blocks) max_blocks = blk_idx + 1u;
        if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        float *xrow = bc->X + (size_t)b * H;
        if (m->wt_tok_embed.data) {
            kont_cpu_dequant_wt_row(&m->wt_tok_embed, (uint32_t)tid, xrow, H);
        } else {
            memcpy(xrow, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
        }
    }

    float   *q_all    = (float   *)calloc((size_t)B * n_h * q_hd, sizeof(float));
    float   *ckv_all  = (float   *)calloc((size_t)B * (r_kv > 0u ? r_kv : 1u), sizeof(float));
    float   *kpe_all  = (float   *)calloc((size_t)B * (d_rp > 0u ? d_rp : 1u), sizeof(float));
    float   *tmp_qabs = (float   *)calloc((r_kv > 0u ? r_kv : 1u), sizeof(float));
    float   *tmp_lat  = (float   *)calloc((L > 0u ? L : 1u), sizeof(float));
    float   *tmp_olat = (float   *)calloc((r_kv > 0u ? r_kv : 1u), sizeof(float));
    float   *row_buf  = (float   *)calloc(rbuf_sz, sizeof(float));
    float   *blk_sc   = (float   *)calloc(max_blocks, sizeof(float));
    uint8_t *blk_sel  = (uint8_t *)calloc(max_blocks, sizeof(uint8_t));
    if (!q_all || !ckv_all || !kpe_all || !tmp_qabs || !tmp_lat ||
        !tmp_olat || !row_buf || !blk_sc || !blk_sel) {
        free(q_all); free(ckv_all); free(kpe_all); free(tmp_qabs);
        free(tmp_lat); free(tmp_olat); free(row_buf); free(blk_sc); free(blk_sel);
        return 0;
    }

    int ok = 1;
    for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];

        /* 1. Attention RMSNorm + Batched SIMD W_q, W_dkv, W_kr */
        for (uint32_t b = 0u; b < B; ++b) {
            kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, lw->rms_att,
                                     bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        kont_cpu_gemm_nt_weight_slice(q_all,   bc->XB, lw->mla_w_q,   &lw->wt_mla_q,   0u, B, n_h * q_hd, H);
        kont_cpu_gemm_nt_weight_slice(ckv_all, bc->XB, lw->mla_w_dkv, &lw->wt_mla_dkv, 0u, B, r_kv,       H);
        kont_cpu_gemm_nt_weight_slice(kpe_all, bc->XB, lw->mla_w_kr,  &lw->wt_mla_kr,  0u, B, d_rp,       H);

        for (uint32_t b = 0u; b < B; ++b) {
            uint32_t pos = bc->positions[b];
            kont_seq_t *seq = bc->seqs[b];
            float *qb = q_all + (size_t)b * n_h * q_hd;
            for (uint32_t h = 0u; h < n_h; ++h) {
                kont_mla_apply_rope_single_head(qb + (size_t)h * q_hd + d_np, d_rp, pos, m->rope_theta, m->rope_neox);
            }
            kont_mla_det_rmsnorm_f32(ckv_all + (size_t)b * r_kv, lw->mla_kv_norm, tmp_lat, r_kv, m->rms_eps);
            memcpy(tmp_lat + r_kv, kpe_all + (size_t)b * d_rp, (size_t)d_rp * sizeof(float));
            kont_mla_apply_rope_single_head(tmp_lat + r_kv, d_rp, pos, m->rope_theta, m->rope_neox);

            int32_t dst_blk = seq->block_ids[pos / m->tokens_per_block];
            uint32_t blk_sl = pos % m->tokens_per_block;
            kont_mla_store_latent_slot(m, seq->arena, dst_blk, l, blk_sl, tmp_lat);
        }
        if (!compute_logits && l + 1u == m->n_layers) break;

        /* 2. Weight-Absorbed MLA / DSA Sparse-MLA Attention + Batched SIMD O-Proj + Residual */
        for (uint32_t b = 0u; b < B; ++b) {
            kont_mla_attend_row_absorbed(m, lw, bc->seqs[b], l, bc->positions[b],
                                         q_all + (size_t)b * n_h * q_hd,
                                         bc->XB + (size_t)b * H,
                                         tmp_qabs, tmp_lat, tmp_olat, row_buf, blk_sc, blk_sel);
        }
        kont_cpu_gemm_nt_weight_slice(bc->XB2, bc->XB, lw->wo, &lw->wt_o, 0u, B, H, H);
        for (size_t i = 0u; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];

        /* 3. FFN RMSNorm + Expert-Grouped SIMD Sparse MoE (or Batched Dense SwiGLU) + Residual */
        for (uint32_t b = 0u; b < B; ++b) {
            kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, lw->rms_ffn,
                                     bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        if (m->n_routed_experts > 0u && (lw->moe_router || lw->wt_moe_router.data)) {
            if (!kont_cpu_moe_ffn_batch(m, lw, bc->XB, bc->XB2, B)) { ok = 0; break; }
        } else {
            kont_cpu_gemm_nt_weight_slice(bc->HB,  bc->XB, lw->w_gate, &lw->wt_gate, 0u, B, F, H);
            kont_cpu_gemm_nt_weight_slice(bc->HB2, bc->XB, lw->w_up,   &lw->wt_up,   0u, B, F, H);
            for (size_t i = 0u; i < (size_t)B * F; ++i) {
                float g = bc->HB[i];
                bc->HB[i] = (g / (1.0f + expf(-g))) * bc->HB2[i];
            }
            kont_cpu_gemm_nt_weight_slice(bc->XB2, bc->HB, lw->w_down, &lw->wt_down, 0u, B, H, F);
        }
        for (size_t i = 0u; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
    }

    if (ok && compute_logits == 2) {
        for (uint32_t b = 0u; b < B; ++b) {
            if (bc->want_logits && bc->want_logits[b]) {
                kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, m->rms_final, bc->XB + (size_t)b * H, H, m->rms_eps);
                kont_cpu_gemm_nt_weight_slice(bc->logits + (size_t)b * V, bc->XB + (size_t)b * H,
                                              m->lm_head, &m->wt_lm_head, 0u, 1u, V, H);
                bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
            } else {
                bc->out_tokens[b] = -1;
            }
        }
    } else if (ok && compute_logits) {
        for (uint32_t b = 0u; b < B; ++b) {
            kont_mla_det_rmsnorm_f32(bc->X + (size_t)b * H, m->rms_final, bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        kont_cpu_gemm_nt_weight_slice(bc->logits, bc->XB, m->lm_head, &m->wt_lm_head, 0u, B, V, H);
        for (uint32_t b = 0u; b < B; ++b) {
            bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
        }
    } else if (ok) {
        memset(bc->out_tokens, 0, (size_t)B * sizeof(int32_t));
    }

    free(q_all); free(ckv_all); free(kpe_all); free(tmp_qabs);
    free(tmp_lat); free(tmp_olat); free(row_buf); free(blk_sc); free(blk_sel);
    return ok ? (int32_t)B : 0;
}
