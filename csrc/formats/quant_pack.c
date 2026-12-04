/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Parallel multi-threaded Q4_0 (4.5 bits/weight, group_size=32, 16B split-SoA)
 * quantizer, atomic binary `.bin` weight cache, and multi-shard HF Q4 loader.
 */

#include "kont_internal.h"
#include "safetensors_common.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static inline const uint8_t *q4_wt_bytes(const kont_weight_tensor_t *wt, const uint8_t *legacy) {
    return (wt && wt->data) ? (const uint8_t *)wt->data : legacy;
}

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t n_layers;
    uint32_t hidden_dim;
    uint32_t n_heads;
    uint32_t n_kv_heads;
    uint32_t ffn_dim;
    uint32_t vocab_size;
    uint32_t tie_emb;
    uint32_t has_qkv_bias;
    float    rms_eps;
    float    rope_theta;
} kont_q4_cache_hdr_t;

#define KONT_Q4_CACHE_MAGIC 0x4B4E5451u

static int q4_cache_try_load(kont_model_t *m, const char *cache_path) {
    FILE *fp = fopen(cache_path, "rb");
    if (!fp) return 0;
    kont_q4_cache_hdr_t h;
    if (fread(&h, sizeof(h), 1, fp) != 1 ||
        h.magic != KONT_Q4_CACHE_MAGIC || (h.version != 1u && h.version != 2u) ||
        h.n_layers != m->n_layers || h.hidden_dim != m->hidden_dim ||
        h.ffn_dim != m->ffn_dim || h.vocab_size != m->vocab_size) {
        fclose(fp);
        return 0;
    }
    uint32_t has_qk_norm = 0u;
    if (h.version == 2u) {
        if (fread(&has_qk_norm, sizeof(uint32_t), 1, fp) != 1) {
            fclose(fp);
            return 0;
        }
    } else if (strcmp(m->arch_name, "qwen3") == 0) {
        /* Reject legacy v1 Q4 cache for Qwen3 so QK-RMSNorm weights are never skipped. */
        fclose(fp);
        return 0;
    }
    m->tie_word_embeddings = h.tie_emb;
    m->has_qkv_bias = h.has_qkv_bias;
    m->has_qk_norm = has_qk_norm;
    m->rms_eps = h.rms_eps;
    m->rope_theta = h.rope_theta;

    size_t emb_b  = kont_q4_matrix_bytes(m->vocab_size, m->hidden_dim);
    size_t wq_b   = kont_q4_matrix_bytes(m->hidden_dim, m->hidden_dim);
    size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, m->hidden_dim);
    size_t wffn_b = kont_q4_matrix_bytes(m->ffn_dim, m->hidden_dim);
    size_t wdn_b  = kont_q4_matrix_bytes(m->hidden_dim, m->ffn_dim);

    m->tok_embed_q4 = kont_alloc_aligned_u8(emb_b);
    m->rms_final    = kont_alloc_aligned_f32(m->hidden_dim);
    int ok = m->tok_embed_q4 && m->rms_final &&
             fread(m->tok_embed_q4, 1, emb_b, fp) == emb_b &&
             fread(m->rms_final, sizeof(float), m->hidden_dim, fp) == m->hidden_dim;
    if (ok) {
        if (m->tie_word_embeddings) {
            m->lm_head_q4 = m->tok_embed_q4;
        } else {
            m->lm_head_q4 = kont_alloc_aligned_u8(emb_b);
            ok = m->lm_head_q4 && fread(m->lm_head_q4, 1, emb_b, fp) == emb_b;
        }
    }
    for (uint32_t l = 0; ok && l < m->n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att   = kont_alloc_aligned_f32(m->hidden_dim);
        lw->rms_ffn   = kont_alloc_aligned_f32(m->hidden_dim);
        lw->wq_q4     = kont_alloc_aligned_u8(wq_b);
        lw->wk_q4     = kont_alloc_aligned_u8(wkv_b);
        lw->wv_q4     = kont_alloc_aligned_u8(wkv_b);
        lw->wo_q4     = kont_alloc_aligned_u8(wq_b);
        lw->w_gate_q4 = kont_alloc_aligned_u8(wffn_b);
        lw->w_up_q4   = kont_alloc_aligned_u8(wffn_b);
        lw->w_down_q4 = kont_alloc_aligned_u8(wdn_b);
        if (!lw->rms_att || !lw->rms_ffn || !lw->wq_q4 || !lw->wk_q4 || !lw->wv_q4 ||
            !lw->wo_q4 || !lw->w_gate_q4 || !lw->w_up_q4 || !lw->w_down_q4) { ok = 0; break; }
        ok = fread(lw->rms_att, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fread(lw->rms_ffn, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fread(lw->wq_q4, 1, wq_b, fp) == wq_b &&
             fread(lw->wk_q4, 1, wkv_b, fp) == wkv_b &&
             fread(lw->wv_q4, 1, wkv_b, fp) == wkv_b &&
             fread(lw->wo_q4, 1, wq_b, fp) == wq_b &&
             fread(lw->w_gate_q4, 1, wffn_b, fp) == wffn_b &&
             fread(lw->w_up_q4, 1, wffn_b, fp) == wffn_b &&
             fread(lw->w_down_q4, 1, wdn_b, fp) == wdn_b;
        if (ok && m->has_qkv_bias) {
            lw->bq = kont_alloc_aligned_f32(m->hidden_dim);
            lw->bk = kont_alloc_aligned_f32(m->kv_dim);
            lw->bv = kont_alloc_aligned_f32(m->kv_dim);
            ok = lw->bq && lw->bk && lw->bv &&
                 fread(lw->bq, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
                 fread(lw->bk, sizeof(float), m->kv_dim, fp) == m->kv_dim &&
                 fread(lw->bv, sizeof(float), m->kv_dim, fp) == m->kv_dim;
        }
        if (ok && m->has_qk_norm) {
            lw->q_norm = kont_alloc_aligned_f32(m->head_dim);
            lw->k_norm = kont_alloc_aligned_f32(m->head_dim);
            ok = lw->q_norm && lw->k_norm &&
                 fread(lw->q_norm, sizeof(float), m->head_dim, fp) == m->head_dim &&
                 fread(lw->k_norm, sizeof(float), m->head_dim, fp) == m->head_dim;
        }
    }
    fclose(fp);
    return ok;
}

static void q4_cache_save(const kont_model_t *m, const char *cache_path) {
    char tmp_path[1100];
    snprintf(tmp_path, sizeof(tmp_path), "%s.tmp", cache_path);
    FILE *fp = fopen(tmp_path, "wb");
    if (!fp) return;
    kont_q4_cache_hdr_t h = {
        KONT_Q4_CACHE_MAGIC, 2u, m->n_layers, m->hidden_dim, m->n_heads,
        m->n_kv_heads, m->ffn_dim, m->vocab_size, m->tie_word_embeddings,
        m->has_qkv_bias, m->rms_eps, m->rope_theta
    };
    uint32_t has_qk_norm = m->has_qk_norm ? 1u : 0u;
    size_t emb_b  = kont_q4_matrix_bytes(m->vocab_size, m->hidden_dim);
    size_t wq_b   = kont_q4_matrix_bytes(m->hidden_dim, m->hidden_dim);
    size_t wkv_b  = kont_q4_matrix_bytes(m->kv_dim, m->hidden_dim);
    size_t wffn_b = kont_q4_matrix_bytes(m->ffn_dim, m->hidden_dim);
    size_t wdn_b  = kont_q4_matrix_bytes(m->hidden_dim, m->ffn_dim);
    const uint8_t *emb_p = q4_wt_bytes(&m->wt_tok_embed, m->tok_embed_q4);
    const uint8_t *lm_p  = q4_wt_bytes(&m->wt_lm_head, m->lm_head_q4);
    int ok = emb_p != NULL &&
             fwrite(&h, sizeof(h), 1, fp) == 1 &&
             fwrite(&has_qk_norm, sizeof(uint32_t), 1, fp) == 1 &&
             fwrite(emb_p, 1, emb_b, fp) == emb_b &&
             fwrite(m->rms_final, sizeof(float), m->hidden_dim, fp) == m->hidden_dim;
    if (ok && !m->tie_word_embeddings) {
        ok = lm_p != NULL && fwrite(lm_p, 1, emb_b, fp) == emb_b;
    }
    for (uint32_t l = 0; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const uint8_t *pq = q4_wt_bytes(&lw->wt_q, lw->wq_q4);
        const uint8_t *pk = q4_wt_bytes(&lw->wt_k, lw->wk_q4);
        const uint8_t *pv = q4_wt_bytes(&lw->wt_v, lw->wv_q4);
        const uint8_t *po = q4_wt_bytes(&lw->wt_o, lw->wo_q4);
        const uint8_t *pg = q4_wt_bytes(&lw->wt_gate, lw->w_gate_q4);
        const uint8_t *pu = q4_wt_bytes(&lw->wt_up, lw->w_up_q4);
        const uint8_t *pd = q4_wt_bytes(&lw->wt_down, lw->w_down_q4);
        ok = pq && pk && pv && po && pg && pu && pd &&
             fwrite(lw->rms_att, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fwrite(lw->rms_ffn, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
             fwrite(pq, 1, wq_b, fp) == wq_b &&
             fwrite(pk, 1, wkv_b, fp) == wkv_b &&
             fwrite(pv, 1, wkv_b, fp) == wkv_b &&
             fwrite(po, 1, wq_b, fp) == wq_b &&
             fwrite(pg, 1, wffn_b, fp) == wffn_b &&
             fwrite(pu, 1, wffn_b, fp) == wffn_b &&
             fwrite(pd, 1, wdn_b, fp) == wdn_b;
        if (ok && m->has_qkv_bias) {
            ok = fwrite(lw->bq, sizeof(float), m->hidden_dim, fp) == m->hidden_dim &&
                 fwrite(lw->bk, sizeof(float), m->kv_dim, fp) == m->kv_dim &&
                 fwrite(lw->bv, sizeof(float), m->kv_dim, fp) == m->kv_dim;
        }
        if (ok && m->has_qk_norm) {
            ok = lw->q_norm && lw->k_norm &&
                 fwrite(lw->q_norm, sizeof(float), m->head_dim, fp) == m->head_dim &&
                 fwrite(lw->k_norm, sizeof(float), m->head_dim, fp) == m->head_dim;
        }
    }
    fclose(fp);
    if (ok) rename(tmp_path, cache_path);
    else unlink(tmp_path);
}

kont_model_t *kont_load_hf_dir_q4(const char *model_dir, uint32_t tokens_per_block) {
    if (!model_dir || tokens_per_block == 0) return NULL;
    uint32_t n_layers = 0, hidden_dim = 0, n_heads = 0, n_kv_heads = 0, ffn_dim = 0, vocab_size = 0, tie_emb = 0;
    float rms_eps = 1e-6f, rope_theta = 1000000.0f;
    if (!kont_parse_hf_config(model_dir, &n_layers, &hidden_dim, &n_heads, &n_kv_heads,
                              &ffn_dim, &vocab_size, &tie_emb, &rms_eps, &rope_theta)) return NULL;
    if ((hidden_dim & 31u) != 0u || (ffn_dim & 31u) != 0u) return NULL;

    char cache_path[1024];
    snprintf(cache_path, sizeof(cache_path), "%s/kontinuum_q4_0.bin", model_dir);
    kont_model_t *cached = kont_alloc_empty_model(n_layers, hidden_dim, n_heads, n_kv_heads,
                                                  ffn_dim, vocab_size, tokens_per_block);
    if (cached) {
        cached->weight_dtype = (uint32_t)KONT_DTYPE_Q4_0;
        cached->tie_word_embeddings = tie_emb;
        cached->rope_neox = 1u;
        cached->rms_eps = rms_eps;
        cached->rope_theta = rope_theta;
        kont_parse_hf_arch_name(model_dir, cached->arch_name, sizeof(cached->arch_name));
        kont_parse_hf_model_name(model_dir, cached->arch_name, cached->n_layers, cached->hidden_dim,
                                 cached->model_name, sizeof(cached->model_name));
        if (q4_cache_try_load(cached, cache_path)) return cached;
        kont_model_destroy(cached);
    }

    kont_model_t *m = kont_load_hf_dir_profile(model_dir, KONT_DTYPE_Q4_0, tokens_per_block, 0u);
    if (!m) return NULL;
    if (m->state_kind == (uint32_t)KONT_STATE_PAGED_KV && m->n_routed_experts == 0u) {
        q4_cache_save(m, cache_path);
    }
    return m;
}

/* =========================================================================
 * Multi-Quant Packer (`BF16`, `FP8_E4M3`, `Q8_0`, `Q4_K_M`, `Q6_K`) &
 * Typed HuggingFace Safetensors Loader (ADR-0006 Step B)
 * ========================================================================= */

int kont_quantize_f32_to_dtype(const float *src, uint32_t rows, uint32_t cols,
                               kont_dtype_t dtype, uint8_t *dst_buf) {
    if (!src || !dst_buf || rows == 0u || cols == 0u) return 0;
    size_t total = (size_t)rows * (size_t)cols;
    if (dtype == KONT_DTYPE_F32) {
        memcpy(dst_buf, src, total * sizeof(float));
        return 1;
    }
    if (dtype == KONT_DTYPE_F16) {
        uint16_t *out = (uint16_t *)dst_buf;
        for (size_t i = 0; i < total; ++i) out[i] = kont_pack_f16(src[i]);
        return 1;
    }
    if (dtype == KONT_DTYPE_BF16) {
        uint16_t *out = (uint16_t *)dst_buf;
        for (size_t i = 0; i < total; ++i) out[i] = kont_pack_bf16(src[i]);
        return 1;
    }
    if (dtype == KONT_DTYPE_FP8_E4M3) {
        for (size_t i = 0; i < total; ++i) dst_buf[i] = kont_pack_fp8_e4m3(src[i]);
        return 1;
    }
    if (dtype == KONT_DTYPE_Q4_0) {
        return kont_st_quantize_f32_to_split_soa_q4(src, rows, cols, dst_buf);
    }
    if (dtype == KONT_DTYPE_Q8_0) {
        if ((cols & 31u) != 0u) return 0;
        uint32_t nb = cols / 32u;
        uint8_t *p = dst_buf;
        for (uint32_t r = 0; r < rows; ++r) {
            for (uint32_t b = 0; b < nb; ++b) {
                const float *x = src + (size_t)r * cols + (size_t)b * 32u;
                float amax = 0.0f;
                for (uint32_t i = 0; i < 32u; ++i) {
                    float a = fabsf(x[i]);
                    if (a > amax) amax = a;
                }
                float d = amax / 127.0f;
                float inv = (d > 0.0f) ? (1.0f / d) : 0.0f;
                uint16_t d16 = kont_pack_f16(d);
                memcpy(p, &d16, 2u);
                int8_t *qs = (int8_t *)(p + 2u);
                for (uint32_t i = 0; i < 32u; ++i) {
                    int q = (int)lrintf(x[i] * inv);
                    if (q < -127) q = -127;
                    if (q >  127) q =  127;
                    qs[i] = (int8_t)q;
                }
                p += 34u;
            }
        }
        return 1;
    }
    if (dtype == KONT_DTYPE_Q4_K_M) {
        if ((cols & 255u) != 0u) return 0;
        uint32_t nb = cols / 256u;
        uint8_t *p = dst_buf;
        for (uint32_t r = 0; r < rows; ++r) {
            for (uint32_t b = 0; b < nb; ++b) {
                const float *xb = src + (size_t)r * cols + (size_t)b * 256u;
                float scales_f[8], mins_f[8];
                float max_scale = 0.0f, max_min = 0.0f;
                for (uint32_t j = 0; j < 8u; ++j) {
                    const float *sub = xb + j * 32u;
                    float lo = sub[0], hi = sub[0];
                    for (uint32_t i = 1; i < 32u; ++i) {
                        if (sub[i] < lo) lo = sub[i];
                        if (sub[i] > hi) hi = sub[i];
                    }
                    float m = (lo < 0.0f) ? -lo : 0.0f;
                    float s = (hi + m) / 15.0f;
                    scales_f[j] = s; mins_f[j] = m;
                    if (s > max_scale) max_scale = s;
                    if (m > max_min)   max_min   = m;
                }
                float d = max_scale / 63.0f, dmin = max_min / 63.0f;
                uint16_t d16 = kont_pack_f16(d), dmin16 = kont_pack_f16(dmin);
                float d_eff = kont_f16_to_f32(d16), dmin_eff = kont_f16_to_f32(dmin16);
                memcpy(p, &d16, 2u); memcpy(p + 2u, &dmin16, 2u);

                uint8_t sc[8], mn[8];
                for (uint32_t j = 0; j < 8u; ++j) {
                    int qsc = (d_eff > 0.0f) ? (int)lrintf(scales_f[j] / d_eff) : 0;
                    int qmn = (dmin_eff > 0.0f) ? (int)lrintf(mins_f[j] / dmin_eff) : 0;
                    if (qsc < 0) qsc = 0; else if (qsc > 63) qsc = 63;
                    if (qmn < 0) qmn = 0; else if (qmn > 63) qmn = 63;
                    sc[j] = (uint8_t)qsc; mn[j] = (uint8_t)qmn;
                }
                uint8_t *sb = p + 4u;
                memset(sb, 0, 12u);
                for (uint32_t j = 0; j < 4u; ++j) {
                    sb[j]      = (uint8_t)((sc[j] & 63u) | ((sc[j + 4u] >> 4u) << 6u));
                    sb[j + 4u] = (uint8_t)((mn[j] & 63u) | ((mn[j + 4u] >> 4u) << 6u));
                    sb[j + 8u] = (uint8_t)((sc[j + 4u] & 0xFu) | ((mn[j + 4u] & 0xFu) << 4u));
                }
                uint8_t *qs = p + 16u;
                for (uint32_t g = 0; g < 4u; ++g) {
                    float s1 = d_eff * (float)sc[2u * g],      m1 = dmin_eff * (float)mn[2u * g];
                    float s2 = d_eff * (float)sc[2u * g + 1u], m2 = dmin_eff * (float)mn[2u * g + 1u];
                    float inv1 = (s1 > 0.0f) ? (1.0f / s1) : 0.0f;
                    float inv2 = (s2 > 0.0f) ? (1.0f / s2) : 0.0f;
                    const float *xg = xb + g * 64u;
                    uint8_t *qg = qs + g * 32u;
                    for (uint32_t l = 0; l < 32u; ++l) {
                        int q1 = (int)lrintf((xg[l] + m1) * inv1);
                        int q2 = (int)lrintf((xg[l + 32u] + m2) * inv2);
                        if (q1 < 0) q1 = 0; else if (q1 > 15) q1 = 15;
                        if (q2 < 0) q2 = 0; else if (q2 > 15) q2 = 15;
                        qg[l] = (uint8_t)((q1 & 0xFu) | ((q2 & 0xFu) << 4u));
                    }
                }
                p += 144u;
            }
        }
        return 1;
    }
    if (dtype == KONT_DTYPE_Q6_K) {
        if ((cols & 255u) != 0u) return 0;
        uint32_t nb = cols / 256u;
        uint8_t *p = dst_buf;
        for (uint32_t r = 0; r < rows; ++r) {
            for (uint32_t b = 0; b < nb; ++b) {
                const float *xb = src + (size_t)r * cols + (size_t)b * 256u;
                float sub_scales[16], max_abs = 0.0f;
                for (uint32_t is = 0; is < 16u; ++is) {
                    float amax = 0.0f;
                    for (uint32_t i = 0; i < 16u; ++i) {
                        float a = fabsf(xb[is * 16u + i]);
                        if (a > amax) amax = a;
                    }
                    sub_scales[is] = amax / 31.0f;
                    if (sub_scales[is] > max_abs) max_abs = sub_scales[is];
                }
                float d = max_abs / 127.0f;
                uint16_t d16 = kont_pack_f16(d);
                float d_eff = kont_f16_to_f32(d16);
                uint8_t *ql = p, *qh = p + 128u;
                int8_t  *sc = (int8_t *)(p + 192u);
                memset(p, 0, 210u);
                memcpy(p + 208u, &d16, 2u);
                for (uint32_t is = 0; is < 16u; ++is) {
                    int qs_i = (d_eff > 0.0f) ? (int)lrintf(sub_scales[is] / d_eff) : 0;
                    if (qs_i < 0) qs_i = 0; else if (qs_i > 127) qs_i = 127;
                    sc[is] = (int8_t)qs_i;
                }
                for (uint32_t half = 0; half < 2u; ++half) {
                    uint8_t *qlh = ql + half * 64u, *qhh = qh + half * 32u;
                    const int8_t *sch = sc + half * 8u;
                    const float *xh = xb + half * 128u;
                    for (uint32_t l = 0; l < 32u; ++l) {
                        uint32_t is = l >> 4u;
                        float s0 = d_eff * (float)sch[is + 0u], s1 = d_eff * (float)sch[is + 2u];
                        float s2 = d_eff * (float)sch[is + 4u], s3 = d_eff * (float)sch[is + 6u];
                        int q1 = (s0 > 0.0f ? (int)lrintf(xh[l +  0u] / s0) : 0) + 32;
                        int q2 = (s1 > 0.0f ? (int)lrintf(xh[l + 32u] / s1) : 0) + 32;
                        int q3 = (s2 > 0.0f ? (int)lrintf(xh[l + 64u] / s2) : 0) + 32;
                        int q4 = (s3 > 0.0f ? (int)lrintf(xh[l + 96u] / s3) : 0) + 32;
                        if (q1 < 0) q1 = 0; else if (q1 > 63) q1 = 63;
                        if (q2 < 0) q2 = 0; else if (q2 > 63) q2 = 63;
                        if (q3 < 0) q3 = 0; else if (q3 > 63) q3 = 63;
                        if (q4 < 0) q4 = 0; else if (q4 > 63) q4 = 63;
                        qlh[l]       = (uint8_t)((q1 & 0xFu) | ((q3 & 0xFu) << 4u));
                        qlh[l + 32u] = (uint8_t)((q2 & 0xFu) | ((q4 & 0xFu) << 4u));
                        qhh[l]       = (uint8_t)(((q1 >> 4u) & 3u) | (((q2 >> 4u) & 3u) << 2u) |
                                                 (((q3 >> 4u) & 3u) << 4u) | (((q4 >> 4u) & 3u) << 6u));
                    }
                }
                p += 210u;
            }
        }
        return 1;
    }
    if (dtype == KONT_DTYPE_MXFP4) {
        if ((cols & 31u) != 0u) return 0;
        uint32_t nb = cols / 32u;
        uint8_t *p = dst_buf;
        for (uint32_t r = 0u; r < rows; ++r) {
            for (uint32_t b = 0u; b < nb; ++b) {
                kont_quantize_f32_to_mxfp4_block(src + (size_t)r * cols + (size_t)b * 32u, p);
                p += 17u;
            }
        }
        return 1;
    }
    if (dtype == KONT_DTYPE_PTQ1_0) {
        if ((cols & 127u) != 0u) return 0;
        uint32_t nb = cols / 128u;
        uint8_t *p = dst_buf;
        for (uint32_t r = 0u; r < rows; ++r) {
            for (uint32_t b = 0u; b < nb; ++b) {
                kont_quantize_f32_to_ptq1_0_block(src + (size_t)r * cols + (size_t)b * 128u, p);
                p += 28u;
            }
        }
        return 1;
    }
    return 0;
}

kont_model_t *kont_load_hf_dir_typed(const char *model_dir, kont_dtype_t target_dtype, uint32_t tokens_per_block) {
    return kont_load_hf_dir_profile(model_dir, target_dtype, tokens_per_block, 0u);
}
