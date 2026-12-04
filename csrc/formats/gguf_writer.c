/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * GGUF v3 Multi-Quant Serializer, Embedded Vocab Exporter (`kont_model_save_gguf_ex`),
 * Bit-Exact / Multi-Dtype Roundtrip Verifier, and Qwen3 QK-RMSNorm Parity Verifier
 * (ADR-0006 Step B & ADR-0013 Stage 4A).
 *
 * Extracted from `csrc/formats/gguf.c` (cutting it from 858L -> ~475L) so the
 * zero-copy read-only POSIX `mmap` loader stays decoupled from write/export
 * and roundtrip self-verification code.
 */

#include "gguf_internal.h"

#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int wr_u32(FILE *fp, uint32_t v) { return fwrite(&v, 4u, 1u, fp) == 1u; }
static int wr_u64(FILE *fp, uint64_t v) { return fwrite(&v, 8u, 1u, fp) == 1u; }
static int wr_f32(FILE *fp, float v)    { return fwrite(&v, 4u, 1u, fp) == 1u; }

static int wr_str(FILE *fp, const char *s) {
    uint64_t len = (uint64_t)strlen(s);
    return wr_u64(fp, len) && (len == 0u || fwrite(s, 1u, (size_t)len, fp) == (size_t)len);
}

static int wr_kv_str(FILE *fp, const char *k, const char *v) {
    return wr_str(fp, k) && wr_u32(fp, GGUF_TYPE_STRING) && wr_str(fp, v);
}

static int wr_kv_u32(FILE *fp, const char *k, uint32_t v) {
    return wr_str(fp, k) && wr_u32(fp, GGUF_TYPE_UINT32) && wr_u32(fp, v);
}

static int wr_kv_f32(FILE *fp, const char *k, float v) {
    return wr_str(fp, k) && wr_u32(fp, GGUF_TYPE_FLOAT32) && wr_f32(fp, v);
}

typedef struct {
    char     name[128];
    uint32_t n_dims;
    uint64_t dims[3];
    uint32_t ggml_type;
    uint8_t *buf;
    size_t   nbytes;
    uint64_t offset;
} gguf_write_entry_t;

static int push_gguf_vec(gguf_write_entry_t *arr, size_t *idx, const char *name, const float *src, uint32_t len) {
    gguf_write_entry_t *e = &arr[*idx];
    snprintf(e->name, sizeof(e->name), "%s", name);
    e->n_dims = 1u; e->dims[0] = len; e->dims[1] = 0u; e->dims[2] = 0u;
    e->ggml_type = GGML_TYPE_F32;
    e->nbytes = (size_t)len * sizeof(float);
    e->buf = (uint8_t *)malloc(e->nbytes);
    if (!e->buf) return 0;
    memcpy(e->buf, src, e->nbytes);
    (*idx)++;
    return 1;
}

static int quantize_f32_to_ggml_q4_0(const float *src, uint32_t rows, uint32_t cols, uint8_t *dst) {
    if (!src || !dst || (cols & 31u) != 0u) return 0;
    uint32_t nb = cols / 32u;
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            const float *x = src + (size_t)r * cols + (size_t)b * 32u;
            uint8_t *out = dst + ((size_t)r * nb + b) * 18u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(x[i]);
                if (a > amax) amax = a;
            }
            float d = amax / 7.0f;
            uint16_t d16 = kont_pack_f16(d);
            memcpy(out, &d16, 2u);
            float df = kont_f16_to_f32(d16);
            float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
            uint8_t q[32];
            for (uint32_t i = 0u; i < 32u; ++i) {
                int v = (int)lrintf(x[i] * inv) + 8;
                if (v < 0) v = 0;
                if (v > 15) v = 15;
                q[i] = (uint8_t)v;
            }
            for (uint32_t i = 0u; i < 16u; ++i) {
                out[2u + i] = (uint8_t)((q[i] & 0xFu) | ((q[i + 16u] & 0xFu) << 4u));
            }
        }
    }
    return 1;
}

static int push_gguf_mat(gguf_write_entry_t *arr, size_t *idx, const char *name,
                         const float *src, uint32_t rows, uint32_t cols, kont_dtype_t dt) {
    uint32_t gt = 0u;
    if (!src || !kont_dtype_to_ggml_type(dt, &gt)) return 0;
    size_t nb = (dt == KONT_DTYPE_Q4_0)
        ? (((cols & 31u) == 0u) ? ((size_t)rows * (size_t)(cols / 32u) * 18u) : 0u)
        : kont_dtype_matrix_bytes(dt, rows, cols);
    if (nb == 0u) return 0;
    gguf_write_entry_t *e = &arr[*idx];
    snprintf(e->name, sizeof(e->name), "%s", name);
    e->n_dims = 2u; e->dims[0] = cols; e->dims[1] = rows; e->dims[2] = 0u; /* GGML dims[0]=inner(K), dims[1]=outer(N) */
    e->ggml_type = gt;
    e->nbytes = nb;
    e->buf = (uint8_t *)malloc(nb);
    if (!e->buf) return 0;
    int qok = (dt == KONT_DTYPE_Q4_0)
        ? quantize_f32_to_ggml_q4_0(src, rows, cols, e->buf)
        : kont_quantize_f32_to_dtype(src, rows, cols, dt, e->buf);
    if (!qok) { free(e->buf); e->buf = NULL; return 0; }
    (*idx)++;
    return 1;
}

static int push_gguf_mat_or_wt(gguf_write_entry_t *arr, size_t *idx, const char *name,
                               const float *src, const kont_weight_tensor_t *wt,
                               uint32_t rows, uint32_t cols, kont_dtype_t dt) {
    if (wt && wt->data && wt->byte_len > 0u && wt->dtype != KONT_DTYPE_Q4_0) {
        uint32_t gt = 0u;
        if (!kont_dtype_to_ggml_type(wt->dtype, &gt)) return 0;
        gguf_write_entry_t *e = &arr[*idx];
        snprintf(e->name, sizeof(e->name), "%s", name);
        e->n_dims = 2u; e->dims[0] = cols; e->dims[1] = rows; e->dims[2] = 0u;
        e->ggml_type = gt;
        e->nbytes = wt->byte_len;
        e->buf = (uint8_t *)malloc(wt->byte_len);
        if (!e->buf) return 0;
        memcpy(e->buf, wt->data, wt->byte_len);
        (*idx)++;
        return 1;
    }
    return push_gguf_mat(arr, idx, name, src, rows, cols, dt);
}

/* Frontier GGUF v3 3D stacked expert tensor writer: dims = [K, N, E] (ADR-0023). */
static int push_gguf_mat_or_wt_3d(gguf_write_entry_t *arr, size_t *idx, const char *name,
                                  const float *src, const kont_weight_tensor_t *wt,
                                  uint32_t n_experts, uint32_t rows_per_exp, uint32_t cols,
                                  kont_dtype_t dt) {
    if (n_experts == 0u || rows_per_exp == 0u || cols == 0u) return 0;
    size_t prev = *idx;
    if (!push_gguf_mat_or_wt(arr, idx, name, src, wt, n_experts * rows_per_exp, cols, dt)) return 0;
    arr[prev].n_dims  = 3u;
    arr[prev].dims[0] = cols;
    arr[prev].dims[1] = rows_per_exp;
    arr[prev].dims[2] = n_experts;
    return 1;
}

static int push_gguf_merged_kv_b_3d(gguf_write_entry_t *arr, size_t *idx, const char *name,
                                    const float *w_uk, const float *w_uv,
                                    uint32_t n_heads, uint32_t d_nope, uint32_t d_v, uint32_t r_kv,
                                    kont_dtype_t dt) {
    if (!w_uk || !w_uv || n_heads == 0u || d_nope == 0u || d_v == 0u || r_kv == 0u) return 0;
    uint32_t hd_tot = d_nope + d_v;
    size_t total_elems = (size_t)n_heads * hd_tot * r_kv;
    float *merged = (float *)malloc(total_elems * sizeof(float));
    if (!merged) return 0;
    for (uint32_t h = 0u; h < n_heads; ++h) {
        float *dst = merged + (size_t)h * hd_tot * r_kv;
        memcpy(dst, w_uk + (size_t)h * d_nope * r_kv, (size_t)d_nope * r_kv * sizeof(float));
        memcpy(dst + (size_t)d_nope * r_kv, w_uv + (size_t)h * d_v * r_kv, (size_t)d_v * r_kv * sizeof(float));
    }
    size_t prev = *idx;
    int ok = push_gguf_mat(arr, idx, name, merged, n_heads * hd_tot, r_kv, dt);
    free(merged);
    if (!ok) return 0;
    arr[prev].n_dims  = 3u;
    arr[prev].dims[0] = r_kv;
    arr[prev].dims[1] = hd_tot;
    arr[prev].dims[2] = n_heads;
    return 1;
}

static int32_t save_gguf_impl(const kont_model_t *m, const char *path, int32_t target_dtype,
                              const char *const *vocab_tokens, const int32_t *token_types,
                              uint32_t n_vocab, int32_t eos_id, int merged_kv_b) {
    if (!m || !path || !m->rms_final) return 0;
    int has_f32 = (m->tok_embed != NULL && m->lm_head != NULL);
    int has_wt  = (m->wt_tok_embed.data != NULL);
    if (!has_f32 && !has_wt) return 0;
    kont_dtype_t dt = (kont_dtype_t)target_dtype;
    if ((uint32_t)dt >= (uint32_t)KONT_DTYPE_COUNT) return 0;

    const int is_mla = (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT);
    const int is_ssm = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT);
    const int is_moe = (m->n_routed_experts > 0u);
    const uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
    const uint32_t ssm_dk   = m->ssm_n_heads * m->ssm_head_k_dim;
    const uint32_t ssm_dv   = m->ssm_n_heads * m->ssm_head_v_dim;
    const uint32_t ssm_dqkv = 2u * ssm_dk + ssm_dv;

    if (is_ssm && (!m->layer_kinds || m->ssm_n_heads == 0u || m->ssm_head_k_dim == 0u ||
                   m->ssm_head_v_dim == 0u || m->ssm_conv_kernel < 2u)) {
        return 0;
    }

    size_t max_e = 3u + (size_t)m->n_layers * 24u;
    gguf_write_entry_t *entries = (gguf_write_entry_t *)calloc(max_e, sizeof(gguf_write_entry_t));
    if (!entries) return 0;
    size_t ne = 0u;
    int ok = 1;
    ok = ok && push_gguf_mat_or_wt(entries, &ne, "token_embd.weight", m->tok_embed, &m->wt_tok_embed, m->vocab_size, m->hidden_dim, dt);
    ok = ok && push_gguf_vec(entries, &ne, "output_norm.weight", m->rms_final, m->hidden_dim);
    if (!m->tie_word_embeddings || (has_f32 && m->lm_head != m->tok_embed) ||
        (has_wt && m->wt_lm_head.data && m->wt_lm_head.data != m->wt_tok_embed.data)) {
        ok = ok && push_gguf_mat_or_wt(entries, &ne, "output.weight", m->lm_head, &m->wt_lm_head, m->vocab_size, m->hidden_dim, dt);
    }

    char nm[128];
    for (uint32_t l = 0; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const int is_ssm_layer = (is_ssm && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        snprintf(nm, sizeof(nm), "blk.%u.attn_norm.weight", l);   ok = ok && push_gguf_vec(entries, &ne, nm, lw->rms_att, m->hidden_dim);
        snprintf(nm, sizeof(nm), "blk.%u.ffn_norm.weight", l);    ok = ok && push_gguf_vec(entries, &ne, nm, lw->rms_ffn, m->hidden_dim);
        snprintf(nm, sizeof(nm), "blk.%u.attn_output.weight", l);
        ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->wo, &lw->wt_o,
                                       m->hidden_dim, is_ssm_layer ? ssm_dv : m->hidden_dim, dt);

        if (is_ssm_layer) {
            snprintf(nm, sizeof(nm), "blk.%u.ssm_qkv.weight", l);
            ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->ssm_w_qkv, &lw->wt_ssm_qkv, ssm_dqkv, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "blk.%u.ssm_z.weight", l);
            ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->ssm_w_z, &lw->wt_ssm_z, ssm_dv, m->hidden_dim, dt);
            /* Keep tiny [n_h, H] recurrence gate projections FP32 for numerical stability */
            snprintf(nm, sizeof(nm), "blk.%u.ssm_a.weight", l);
            ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->ssm_w_a, &lw->wt_ssm_a, m->ssm_n_heads, m->hidden_dim, KONT_DTYPE_F32);
            snprintf(nm, sizeof(nm), "blk.%u.ssm_b.weight", l);
            ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->ssm_w_b, &lw->wt_ssm_b, m->ssm_n_heads, m->hidden_dim, KONT_DTYPE_F32);
            snprintf(nm, sizeof(nm), "blk.%u.ssm_conv1d.weight", l);
            ok = ok && push_gguf_vec(entries, &ne, nm, lw->ssm_conv_w, ssm_dqkv * m->ssm_conv_kernel);
            snprintf(nm, sizeof(nm), "blk.%u.ssm_a.bias", l);
            ok = ok && push_gguf_vec(entries, &ne, nm, lw->ssm_a_bias, m->ssm_n_heads);
            snprintf(nm, sizeof(nm), "blk.%u.ssm_norm.weight", l);
            ok = ok && push_gguf_vec(entries, &ne, nm, lw->ssm_norm_w, m->ssm_head_v_dim);
        } else if (is_mla) {
            snprintf(nm, sizeof(nm), "blk.%u.attn_q.weight", l);             ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->mla_w_q,   &lw->wt_mla_q,   m->n_heads * q_hd, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "blk.%u.attn_kv_a_mqa.weight", l);      ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->mla_w_dkv, &lw->wt_mla_dkv, m->mla_kv_lora_rank, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "blk.%u.attn_kv_a_layernorm.weight", l);ok = ok && push_gguf_vec(entries, &ne, nm, lw->mla_kv_norm, m->mla_kv_lora_rank);
            snprintf(nm, sizeof(nm), "blk.%u.attn_k_rope.weight", l);        ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->mla_w_kr,  &lw->wt_mla_kr,  m->mla_qk_rope_dim, m->hidden_dim, dt);
            if (merged_kv_b && lw->mla_w_uk && lw->mla_w_uv) {
                snprintf(nm, sizeof(nm), "blk.%u.attn_kv_b.weight", l);
                ok = ok && push_gguf_merged_kv_b_3d(entries, &ne, nm, lw->mla_w_uk, lw->mla_w_uv,
                                                    m->n_heads, m->mla_qk_nope_dim, m->mla_v_head_dim,
                                                    m->mla_kv_lora_rank, dt);
            } else {
                snprintf(nm, sizeof(nm), "blk.%u.attn_k_b.weight", l);
                ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->mla_w_uk, &lw->wt_mla_uk, m->n_heads * m->mla_qk_nope_dim, m->mla_kv_lora_rank, dt);
                snprintf(nm, sizeof(nm), "blk.%u.attn_v_b.weight", l);
                ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->mla_w_uv, &lw->wt_mla_uv, m->n_heads * m->mla_v_head_dim,  m->mla_kv_lora_rank, dt);
            }
        } else {
            snprintf(nm, sizeof(nm), "blk.%u.attn_q.weight", l); ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->wq, &lw->wt_q, m->hidden_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "blk.%u.attn_k.weight", l); ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->wk, &lw->wt_k, m->kv_dim,     m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "blk.%u.attn_v.weight", l); ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->wv, &lw->wt_v, m->kv_dim,     m->hidden_dim, dt);
            if (m->has_qkv_bias && lw->bq && lw->bk && lw->bv) {
                snprintf(nm, sizeof(nm), "blk.%u.attn_q.bias", l); ok = ok && push_gguf_vec(entries, &ne, nm, lw->bq, m->hidden_dim);
                snprintf(nm, sizeof(nm), "blk.%u.attn_k.bias", l); ok = ok && push_gguf_vec(entries, &ne, nm, lw->bk, m->kv_dim);
                snprintf(nm, sizeof(nm), "blk.%u.attn_v.bias", l); ok = ok && push_gguf_vec(entries, &ne, nm, lw->bv, m->kv_dim);
            }
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                snprintf(nm, sizeof(nm), "blk.%u.attn_q_norm.weight", l); ok = ok && push_gguf_vec(entries, &ne, nm, lw->q_norm, m->head_dim);
                snprintf(nm, sizeof(nm), "blk.%u.attn_k_norm.weight", l); ok = ok && push_gguf_vec(entries, &ne, nm, lw->k_norm, m->head_dim);
            }
        }

        if (is_moe) {
            /* Keep MoE router FP32 for exact routing stability while quantizing all experts */
            snprintf(nm, sizeof(nm), "blk.%u.ffn_gate_inp.weight", l);
            ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->moe_router, &lw->wt_moe_router, m->n_routed_experts, m->hidden_dim, KONT_DTYPE_F32);
            if (lw->moe_router_bias) {
                snprintf(nm, sizeof(nm), "blk.%u.exp_probs_b.bias", l);
                ok = ok && push_gguf_vec(entries, &ne, nm, lw->moe_router_bias, m->n_routed_experts);
            }
            snprintf(nm, sizeof(nm), "blk.%u.ffn_gate_exps.weight", l);
            ok = ok && push_gguf_mat_or_wt_3d(entries, &ne, nm, lw->moe_w_gate, &lw->wt_moe_gate, m->n_routed_experts, m->moe_ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "blk.%u.ffn_up_exps.weight", l);
            ok = ok && push_gguf_mat_or_wt_3d(entries, &ne, nm, lw->moe_w_up,   &lw->wt_moe_up,   m->n_routed_experts, m->moe_ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "blk.%u.ffn_down_exps.weight", l);
            ok = ok && push_gguf_mat_or_wt_3d(entries, &ne, nm, lw->moe_w_down, &lw->wt_moe_down, m->n_routed_experts, m->hidden_dim,  m->moe_ffn_dim, dt);
            if (m->shared_ffn_dim > 0u && (lw->moe_sh_gate || lw->wt_moe_sh_gate.data)) {
                snprintf(nm, sizeof(nm), "blk.%u.ffn_gate_shexp.weight", l);
                ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->moe_sh_gate, &lw->wt_moe_sh_gate, m->shared_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "blk.%u.ffn_up_shexp.weight", l);
                ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->moe_sh_up,   &lw->wt_moe_sh_up,   m->shared_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "blk.%u.ffn_down_shexp.weight", l);
                ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->moe_sh_down, &lw->wt_moe_sh_down, m->hidden_dim, m->shared_ffn_dim, dt);
            }
        } else {
            snprintf(nm, sizeof(nm), "blk.%u.ffn_gate.weight", l); ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->w_gate, &lw->wt_gate, m->ffn_dim,    m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "blk.%u.ffn_up.weight", l);   ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->w_up,   &lw->wt_up,   m->ffn_dim,    m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "blk.%u.ffn_down.weight", l); ok = ok && push_gguf_mat_or_wt(entries, &ne, nm, lw->w_down, &lw->wt_down, m->hidden_dim, m->ffn_dim,    dt);
        }
    }

    uint64_t off = 0u;
    for (size_t i = 0; i < ne; ++i) {
        entries[i].offset = off;
        off = (off + (uint64_t)entries[i].nbytes + 31u) & ~31ULL;
    }

    const int has_name   = (m->model_name[0] != '\0');
    const int has_vocab  = (vocab_tokens != NULL && n_vocab > 0u);
    const int has_ttypes = (has_vocab && token_types != NULL);
    const int has_eos    = (has_vocab && eos_id >= 0);
    uint64_t kv_count = 11u
        + (has_name ? 1u : 0u)
        + (is_mla ? 4u : 0u)
        + (is_ssm ? 5u : 0u)
        + (is_moe ? 5u : 0u)
        + (has_vocab ? 1u : 0u) + (has_ttypes ? 1u : 0u) + (has_eos ? 1u : 0u);

    const char *arch = m->arch_name[0] ? m->arch_name : "llama";
    FILE *fp = ok ? fopen(path, "wb") : NULL;
    if (!fp) ok = 0;
    if (ok) {
        char kbuf[96];
        ok = wr_u32(fp, KONT_GGUF_MAGIC) && wr_u32(fp, 3u) &&
             wr_u64(fp, (uint64_t)ne) && wr_u64(fp, kv_count) &&
             wr_kv_str(fp, "general.architecture", arch) &&
             wr_kv_u32(fp, "general.alignment", 32u);
        if (ok && has_name) {
            ok = wr_kv_str(fp, "general.name", m->model_name);
        }
        snprintf(kbuf, sizeof(kbuf), "%s.block_count", arch);                      ok = ok && wr_kv_u32(fp, kbuf, m->n_layers);
        snprintf(kbuf, sizeof(kbuf), "%s.embedding_length", arch);                 ok = ok && wr_kv_u32(fp, kbuf, m->hidden_dim);
        snprintf(kbuf, sizeof(kbuf), "%s.attention.head_count", arch);             ok = ok && wr_kv_u32(fp, kbuf, m->n_heads);
        snprintf(kbuf, sizeof(kbuf), "%s.attention.head_count_kv", arch);          ok = ok && wr_kv_u32(fp, kbuf, m->n_kv_heads);
        snprintf(kbuf, sizeof(kbuf), "%s.feed_forward_length", arch);              ok = ok && wr_kv_u32(fp, kbuf, m->ffn_dim);
        snprintf(kbuf, sizeof(kbuf), "%s.vocab_size", arch);                       ok = ok && wr_kv_u32(fp, kbuf, m->vocab_size);
        snprintf(kbuf, sizeof(kbuf), "%s.attention.layer_norm_rms_epsilon", arch); ok = ok && wr_kv_f32(fp, kbuf, m->rms_eps);
        snprintf(kbuf, sizeof(kbuf), "%s.rope.freq_base", arch);                   ok = ok && wr_kv_f32(fp, kbuf, m->rope_theta);
        snprintf(kbuf, sizeof(kbuf), "%s.rope.neox", arch);                        ok = ok && wr_kv_u32(fp, kbuf, m->rope_neox);
        if (ok && is_mla) {
            snprintf(kbuf, sizeof(kbuf), "%s.attention.kv_lora_rank", arch);       ok = ok && wr_kv_u32(fp, kbuf, m->mla_kv_lora_rank);
            snprintf(kbuf, sizeof(kbuf), "%s.attention.qk_nope_head_dim", arch);   ok = ok && wr_kv_u32(fp, kbuf, m->mla_qk_nope_dim);
            snprintf(kbuf, sizeof(kbuf), "%s.attention.qk_rope_head_dim", arch);   ok = ok && wr_kv_u32(fp, kbuf, m->mla_qk_rope_dim);
            snprintf(kbuf, sizeof(kbuf), "%s.attention.sparse_topk_blocks", arch); ok = ok && wr_kv_u32(fp, kbuf, m->mla_sparse_topk_blocks);
        }
        if (ok && is_ssm) {
            char *sched = (char *)malloc((size_t)m->n_layers + 1u);
            if (!sched) {
                ok = 0;
            } else {
                for (uint32_t l = 0u; l < m->n_layers; ++l) {
                    sched[l] = (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) ? 'S' : 'A';
                }
                sched[m->n_layers] = '\0';
                snprintf(kbuf, sizeof(kbuf), "%s.ssm.head_count", arch);   ok = ok && wr_kv_u32(fp, kbuf, m->ssm_n_heads);
                snprintf(kbuf, sizeof(kbuf), "%s.ssm.head_k_dim", arch);   ok = ok && wr_kv_u32(fp, kbuf, m->ssm_head_k_dim);
                snprintf(kbuf, sizeof(kbuf), "%s.ssm.head_v_dim", arch);   ok = ok && wr_kv_u32(fp, kbuf, m->ssm_head_v_dim);
                snprintf(kbuf, sizeof(kbuf), "%s.ssm.conv_kernel", arch);  ok = ok && wr_kv_u32(fp, kbuf, m->ssm_conv_kernel);
                snprintf(kbuf, sizeof(kbuf), "%s.ssm.layer_kinds", arch);  ok = ok && wr_kv_str(fp, kbuf, sched);
                free(sched);
            }
        }
        if (ok && is_moe) {
            snprintf(kbuf, sizeof(kbuf), "%s.expert_count", arch);                       ok = ok && wr_kv_u32(fp, kbuf, m->n_routed_experts);
            snprintf(kbuf, sizeof(kbuf), "%s.expert_used_count", arch);                  ok = ok && wr_kv_u32(fp, kbuf, m->n_experts_per_tok);
            snprintf(kbuf, sizeof(kbuf), "%s.expert_feed_forward_length", arch);         ok = ok && wr_kv_u32(fp, kbuf, m->moe_ffn_dim);
            snprintf(kbuf, sizeof(kbuf), "%s.expert_shared_feed_forward_length", arch);  ok = ok && wr_kv_u32(fp, kbuf, m->shared_ffn_dim);
            snprintf(kbuf, sizeof(kbuf), "%s.expert_routing_kind", arch);                ok = ok && wr_kv_u32(fp, kbuf, m->moe_routing_kind);
        }
        if (ok && has_vocab) {
            ok = wr_str(fp, "tokenizer.ggml.tokens") && wr_u32(fp, GGUF_TYPE_ARRAY) &&
                 wr_u32(fp, GGUF_TYPE_STRING) && wr_u64(fp, (uint64_t)n_vocab);
            for (uint32_t v = 0; ok && v < n_vocab; ++v) {
                ok = wr_str(fp, vocab_tokens[v] ? vocab_tokens[v] : "");
            }
        }
        if (ok && has_ttypes) {
            ok = wr_str(fp, "tokenizer.ggml.token_type") && wr_u32(fp, GGUF_TYPE_ARRAY) &&
                 wr_u32(fp, GGUF_TYPE_INT32) && wr_u64(fp, (uint64_t)n_vocab);
            for (uint32_t v = 0; ok && v < n_vocab; ++v) {
                uint32_t tt = (uint32_t)token_types[v];
                ok = wr_u32(fp, tt);
            }
        }
        if (ok && has_eos) {
            ok = wr_kv_u32(fp, "tokenizer.ggml.eos_token_id", (uint32_t)eos_id);
        }

        for (size_t i = 0; ok && i < ne; ++i) {
            ok = wr_str(fp, entries[i].name) && wr_u32(fp, entries[i].n_dims);
            for (uint32_t d = 0; ok && d < entries[i].n_dims; ++d) ok = wr_u64(fp, entries[i].dims[d]);
            ok = ok && wr_u32(fp, entries[i].ggml_type) && wr_u64(fp, entries[i].offset);
        }
        if (ok) {
            long cur_pos = ftell(fp);
            size_t pad = ((size_t)cur_pos + 31u) & ~(size_t)31u;
            uint8_t zeros[32] = {0};
            if (pad > (size_t)cur_pos) ok = fwrite(zeros, 1u, pad - (size_t)cur_pos, fp) == (pad - (size_t)cur_pos);
            for (size_t i = 0; ok && i < ne; ++i) {
                ok = fwrite(entries[i].buf, 1u, entries[i].nbytes, fp) == entries[i].nbytes;
                size_t rem = (32u - (entries[i].nbytes & 31u)) & 31u;
                if (ok && rem > 0u) ok = fwrite(zeros, 1u, rem, fp) == rem;
            }
        }
        fclose(fp);
    }
    for (size_t i = 0; i < ne; ++i) free(entries[i].buf);
    free(entries);
    return ok ? 1 : 0;
}

int32_t kont_model_save_gguf_ex(const kont_model_t *m, const char *path, int32_t target_dtype,
                                const char *const *vocab_tokens, const int32_t *token_types,
                                uint32_t n_vocab, int32_t eos_id) {
    return save_gguf_impl(m, path, target_dtype, vocab_tokens, token_types, n_vocab, eos_id, 0);
}

int32_t kont_model_save_gguf_merged_kv_b(const kont_model_t *m, const char *path, int32_t target_dtype) {
    return save_gguf_impl(m, path, target_dtype, NULL, NULL, 0u, -1, 1);
}

int32_t kont_model_save_gguf(const kont_model_t *m, const char *path, int32_t target_dtype) {
    return kont_model_save_gguf_ex(m, path, target_dtype, NULL, NULL, 0u, -1);
}

int32_t kont_verify_gguf_roundtrip(const char *path, int32_t target_dtype) {
    if (!path) return 0;
    /* Use 256 hidden / 512 ffn so Q4_K_M / Q6_K (256-elem superblocks) and all other dtypes work identically! */
    kont_model_t *m_ref = kont_model_create(2, 256, 4, 2, 512, 64, 16, 4242ULL);
    if (!m_ref) return 0;
    snprintf(m_ref->arch_name, sizeof(m_ref->arch_name), "llama");
    if (!kont_model_save_gguf(m_ref, path, target_dtype)) {
        kont_model_destroy(m_ref);
        return 0;
    }
    kont_model_t *m_gguf = kont_model_load(path, "auto", "auto", 16);
    unlink(path);
    if (!m_gguf) {
        kont_model_destroy(m_ref);
        return 0;
    }
    int ok = (m_gguf->n_layers == 2u && m_gguf->hidden_dim == 256u &&
              m_gguf->weight_dtype == (uint32_t)target_dtype &&
              m_gguf->mmap_base != NULL && m_gguf->layers[0].wt_q.owned == 0u);
    if (ok) {
        /* Execute 4 tokens on CPU and verify B=1 vs B=4 0-ULP invariance! */
        kont_arena_t *a = kont_arena_create(16, kont_model_kv_block_bytes(m_gguf));
        kont_engine_t *cpu_eng = kont_engine_create("cpu", m_gguf, a, 4, 32);
        kont_batch_ctx_t *bc = kont_batch_ctx_create(m_gguf, 4, 32);
        kont_seq_t *s0 = kont_seq_create(a, 4);
        kont_seq_t *s1 = kont_seq_create(a, 4);
        kont_seq_t *s2 = kont_seq_create(a, 4);
        if (cpu_eng && bc && s0 && s1 && s2) {
            kont_batch_reset(bc);
            kont_batch_push(bc, s0, 0, 5, NULL);
            int32_t r1 = kont_engine_batch_exec(cpu_eng, bc, 1, 1);
            int32_t tok_cpu1 = kont_batch_result_token(bc, 0);
            uint64_t h_cpu1 = kont_engine_batch_logits_fnv64(cpu_eng, 0);

            kont_batch_reset(bc);
            kont_batch_push(bc, s1, 0, 5, NULL);
            kont_batch_push(bc, s2, 0, 17, NULL);
            int32_t r2 = kont_engine_batch_exec(cpu_eng, bc, 1, 1);
            int32_t tok_cpu2 = kont_batch_result_token(bc, 0);
            uint64_t h_cpu2 = kont_engine_batch_logits_fnv64(cpu_eng, 0);

            if (r1 != 1 || r2 != 2 || tok_cpu1 < 0 || tok_cpu1 != tok_cpu2 || h_cpu1 != h_cpu2) ok = 0;

            /* If Metal GPU is available, also verify Metal B=1 vs B=4 0-ULP AND argmax parity with CPU! */
            if (ok && kont_backend_available("metal")) {
                kont_engine_t *m_eng = kont_engine_create("metal", m_gguf, a, 4, 32);
                kont_seq_t *m0 = kont_seq_create(a, 4);
                kont_seq_t *m1 = kont_seq_create(a, 4);
                kont_seq_t *m2 = kont_seq_create(a, 4);
                if (!m_eng || !m0 || !m1 || !m2) {
                    ok = 0;
                } else {
                    kont_batch_reset(bc);
                    kont_batch_push(bc, m0, 0, 5, NULL);
                    int32_t mr1 = kont_engine_batch_exec(m_eng, bc, 1, 1);
                    int32_t tok_m1 = kont_batch_result_token(bc, 0);
                    uint64_t h_m1 = kont_engine_batch_logits_fnv64(m_eng, 0);

                    kont_batch_reset(bc);
                    kont_batch_push(bc, m1, 0, 5, NULL);
                    kont_batch_push(bc, m2, 0, 17, NULL);
                    int32_t mr2 = kont_engine_batch_exec(m_eng, bc, 1, 1);
                    int32_t tok_m2 = kont_batch_result_token(bc, 0);
                    uint64_t h_m2 = kont_engine_batch_logits_fnv64(m_eng, 0);

                    if (mr1 != 1 || mr2 != 2 || tok_m1 != tok_m2 || h_m1 != h_m2 || tok_m1 != tok_cpu1) {
                        ok = 0;
                    }
                }
                kont_seq_release_all(m0); kont_seq_release_all(m1); kont_seq_release_all(m2);
                kont_engine_destroy(m_eng);
            }
        } else {
            ok = 0;
        }
        kont_seq_release_all(s0); kont_seq_release_all(s1); kont_seq_release_all(s2);
        kont_batch_ctx_destroy(bc);
        kont_engine_destroy(cpu_eng);
        if (ok && kont_arena_live_blocks(a) != 0u) ok = 0;
        kont_arena_destroy(a);
    }
    kont_model_destroy(m_gguf);
    kont_model_destroy(m_ref);
    return ok ? 1 : 0;
}

int32_t kont_verify_qwen3_qk_norm_parity(const char *backend_name) {
    kont_model_t *m = kont_model_create(2, 256, 4, 2, 512, 64, 16, 7777ULL);
    if (!m) return 0;
    snprintf(m->arch_name, sizeof(m->arch_name), "qwen3");
    m->has_qk_norm = 1u;
    m->rope_neox   = 1u;
    for (uint32_t l = 0; l < m->n_layers; ++l) {
        m->layers[l].q_norm = kont_alloc_aligned_f32(m->head_dim);
        m->layers[l].k_norm = kont_alloc_aligned_f32(m->head_dim);
        if (!m->layers[l].q_norm || !m->layers[l].k_norm) { kont_model_destroy(m); return 0; }
        for (uint32_t d = 0; d < m->head_dim; ++d) {
            m->layers[l].q_norm[d] = 0.85f + 0.01f * (float)(d % 13u);
            m->layers[l].k_norm[d] = 1.15f - 0.01f * (float)(d % 11u);
        }
    }
    static _Atomic uint64_t s_qknorm_tmp_seq = 0u;
    uint64_t seq = atomic_fetch_add_explicit(&s_qknorm_tmp_seq, 1u, memory_order_relaxed);
    char tmp[160];
    snprintf(tmp, sizeof(tmp), "/tmp/kontinuum_qwen3_qknorm_verify_%ld_%llu.gguf",
             (long)getpid(), (unsigned long long)seq);
    if (!kont_model_save_gguf(m, tmp, (int32_t)KONT_DTYPE_BF16)) { kont_model_destroy(m); return 0; }
    kont_model_t *mg = kont_model_load(tmp, "gguf", "auto", 16);
    unlink(tmp);
    kont_model_destroy(m);
    if (!mg || !mg->has_qk_norm || strcmp(mg->arch_name, "qwen3") != 0) {
        kont_model_destroy(mg);
        return 0;
    }

    kont_arena_t *a = kont_arena_create(16, kont_model_kv_block_bytes(mg));
    kont_engine_t *cpu = kont_engine_create("cpu", mg, a, 2, 32);
    kont_engine_t *tgt = kont_engine_create(backend_name ? backend_name : "auto", mg, a, 2, 32);
    kont_batch_ctx_t *bc = kont_batch_ctx_create(mg, 2, 32);
    kont_seq_t *sc = kont_seq_create(a, 4);
    kont_seq_t *st = kont_seq_create(a, 4);
    int ok = (a && cpu && tgt && bc && sc && st);
    int32_t tok_c = 3, tok_t = 3;
    for (uint32_t p = 0; ok && p < 4u; ++p) {
        kont_batch_reset(bc); kont_batch_push(bc, sc, p, tok_c, NULL);
        if (kont_engine_batch_exec(cpu, bc, 1, 1) != 1) { ok = 0; break; }
        tok_c = kont_batch_result_token(bc, 0);

        kont_batch_reset(bc); kont_batch_push(bc, st, p, tok_t, NULL);
        if (kont_engine_batch_exec(tgt, bc, 1, 1) != 1) { ok = 0; break; }
        tok_t = kont_batch_result_token(bc, 0);
        if (tok_c < 0 || tok_c != tok_t) ok = 0;
    }
    kont_seq_release_all(sc); kont_seq_release_all(st);
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(cpu); kont_engine_destroy(tgt);
    if (ok && kont_arena_live_blocks(a) != 0u) ok = 0;
    kont_arena_destroy(a);
    kont_model_destroy(mg);
    return ok ? 1 : 0;
}
