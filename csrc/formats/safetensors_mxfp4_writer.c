/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Safetensors MXFP4 & Mixed-Precision Frontier Directory Writer
 * (extracted from `safetensors_mxfp4.c`).
 */

#include "kont_abi.h"
#include "kont_container_bounds.h"
#include "kont_internal.h"
#include "safetensors_common.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

/* =========================================================================
 * 4. Frontier MXFP4 & Mixed-Precision (`BF16 + 2D-FP8 + MXFP4`) Exporters
 *    (Unified onto `kont_st_wr_*` binary serializer in `safetensors_common.c`)
 * ========================================================================= */

typedef struct {
    kont_st_wr_entry_t *items;
    size_t              len;
    size_t              cap;
} mxfp4_st_list_t;

static int mxfp4_st_push(mxfp4_st_list_t *list, const char *name, const char *dtype,
                         uint32_t rank, const uint32_t shape[4], uint8_t *owned_data, size_t nbytes) {
    if (!owned_data || rank > 3u) { free(owned_data); return 0; }
    if (list->len == list->cap) {
        size_t ncap = list->cap ? (list->cap * 2u) : 64u;
        kont_st_wr_entry_t *ni = (kont_st_wr_entry_t *)realloc(list->items, ncap * sizeof(*ni));
        if (!ni) { free(owned_data); return 0; }
        list->items = ni; list->cap = ncap;
    }
    size_t sh3[3] = {
        (rank > 0u) ? (size_t)shape[0] : 0u,
        (rank > 1u) ? (size_t)shape[1] : 0u,
        (rank > 2u) ? (size_t)shape[2] : 0u
    };
    return kont_st_wr_push_raw(list->items, &list->len, name, dtype, rank, sh3, owned_data, nbytes);
}

static float *mxfp4_materialize_f32(const float *src, const kont_weight_tensor_t *wt,
                                    uint32_t rows, uint32_t cols) {
    size_t count = (size_t)rows * cols;
    float *buf = (float *)malloc(count * sizeof(float));
    if (!buf) return NULL;
    if (wt && wt->data && wt->byte_len > 0u) {
        const kont_dtype_traits_t *tr = kont_dtype_traits(wt->dtype);
        if (!tr || !tr->dequant_row_f32) { free(buf); return NULL; }
        size_t rb = kont_dtype_matrix_bytes(wt->dtype, 1u, cols);
        for (uint32_t r = 0u; r < rows; ++r)
            tr->dequant_row_f32(wt->data + (size_t)r * rb, buf + (size_t)r * cols, cols);
        if (wt->dtype == KONT_DTYPE_FP8_E4M3 && wt->scale_inv &&
            wt->scale_block_r > 0u && wt->scale_block_c > 0u && wt->scale_cols > 0u) {
            for (uint32_t r = 0u; r < rows; ++r)
                for (uint32_t c = 0u; c < cols; ++c)
                    buf[(size_t)r * cols + c] *= wt->scale_inv[(size_t)(r / wt->scale_block_r) * wt->scale_cols + (c / wt->scale_block_c)];
        }
        return buf;
    }
    if (src) { memcpy(buf, src, count * sizeof(float)); return buf; }
    free(buf);
    return NULL;
}

static int mxfp4_st_push_f32_vec(mxfp4_st_list_t *list, const char *name, const float *src, uint32_t n) {
    size_t nb = (size_t)n * sizeof(float);
    uint8_t *buf = (uint8_t *)malloc(nb);
    if (!buf) return 0;
    memcpy(buf, src, nb);
    uint32_t sh[4] = {n, 0u, 0u, 0u};
    return mxfp4_st_push(list, name, "F32", 1u, sh, buf, nb);
}

static int mxfp4_st_push_f32_mat(mxfp4_st_list_t *list, const char *prefix,
                                 const float *src, const kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols) {
    float *buf = mxfp4_materialize_f32(src, wt, rows, cols);
    if (!buf) return 0;
    char nm[256];
    snprintf(nm, sizeof(nm), "%s.weight", prefix);
    uint32_t sh[4] = {rows, cols, 0u, 0u};
    return mxfp4_st_push(list, nm, "F32", 2u, sh, (uint8_t *)buf, (size_t)rows * cols * sizeof(float));
}

static int mxfp4_st_push_bf16_mat(mxfp4_st_list_t *list, const char *prefix,
                                  const float *src, const kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols) {
    float *fbuf = mxfp4_materialize_f32(src, wt, rows, cols);
    if (!fbuf) return 0;
    size_t nb = (size_t)rows * cols * sizeof(uint16_t);
    uint8_t *dst = (uint8_t *)malloc(nb);
    int ok = (dst != NULL && kont_quantize_f32_to_dtype(fbuf, rows, cols, KONT_DTYPE_BF16, dst));
    free(fbuf);
    if (!ok) { free(dst); return 0; }
    char nm[256];
    snprintf(nm, sizeof(nm), "%s.weight", prefix);
    uint32_t sh[4] = {rows, cols, 0u, 0u};
    return mxfp4_st_push(list, nm, "BF16", 2u, sh, dst, nb);
}

static int mxfp4_st_push_fp8_block_mat(mxfp4_st_list_t *list, const char *prefix,
                                       const float *src, const kont_weight_tensor_t *wt,
                                       uint32_t rows, uint32_t cols, uint32_t br, uint32_t bc) {
    if (br == 0u || bc == 0u) return mxfp4_st_push_bf16_mat(list, prefix, src, wt, rows, cols);
    float *fbuf = mxfp4_materialize_f32(src, wt, rows, cols);
    if (!fbuf) return 0;
    uint32_t srows = (rows + br - 1u) / br;
    uint32_t scols = (cols + bc - 1u) / bc;
    float *scales = (float *)malloc((size_t)srows * scols * sizeof(float));
    uint8_t *qbuf = (uint8_t *)malloc((size_t)rows * cols);
    if (!scales || !qbuf) { free(fbuf); free(scales); free(qbuf); return 0; }
    for (uint32_t sr = 0u; sr < srows; ++sr) {
        for (uint32_t sc = 0u; sc < scols; ++sc) {
            uint32_t r0 = sr * br, r1 = (r0 + br < rows) ? (r0 + br) : rows;
            uint32_t c0 = sc * bc, c1 = (c0 + bc < cols) ? (c0 + bc) : cols;
            float amax = 0.0f;
            for (uint32_t r = r0; r < r1; ++r)
                for (uint32_t c = c0; c < c1; ++c) {
                    float a = fabsf(fbuf[(size_t)r * cols + c]);
                    if (a > amax) amax = a;
                }
            float s = (amax > 0.0f) ? (amax / 448.0f) : 1.0f;
            if (s < 1e-6f) s = 1e-6f;
            scales[(size_t)sr * scols + sc] = s;
            float inv = 1.0f / s;
            for (uint32_t r = r0; r < r1; ++r)
                for (uint32_t c = c0; c < c1; ++c)
                    fbuf[(size_t)r * cols + c] *= inv;
        }
    }
    int ok = kont_quantize_f32_to_dtype(fbuf, rows, cols, KONT_DTYPE_FP8_E4M3, qbuf);
    free(fbuf);
    if (!ok) { free(scales); free(qbuf); return 0; }
    char nw[256], nsc[256];
    snprintf(nw, sizeof(nw), "%s.weight", prefix);
    snprintf(nsc, sizeof(nsc), "%s.weight_scale_inv", prefix);
    uint32_t sh_w[4] = {rows, cols, 0u, 0u};
    uint32_t sh_s[4] = {srows, scols, 0u, 0u};
    if (!mxfp4_st_push(list, nw, "F8_E4M3", 2u, sh_w, qbuf, (size_t)rows * cols)) { free(scales); return 0; }
    return mxfp4_st_push(list, nsc, "F32", 2u, sh_s, (uint8_t *)scales, (size_t)srows * scols * sizeof(float));
}

static int mxfp4_st_push_paired(mxfp4_st_list_t *list, const char *prefix,
                                const float *src, const kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols) {
    if ((cols & 31u) != 0u) return mxfp4_st_push_f32_mat(list, prefix, src, wt, rows, cols);
    size_t can_bytes = kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4, rows, cols);
    uint8_t *can = NULL;
    int free_can = 0;
    if (wt && wt->data && wt->dtype == KONT_DTYPE_MXFP4 && wt->byte_len == can_bytes) {
        can = (uint8_t *)wt->data;
    } else {
        float *fbuf = mxfp4_materialize_f32(src, wt, rows, cols);
        can = fbuf ? (uint8_t *)malloc(can_bytes) : NULL;
        free_can = 1;
        int qok = (fbuf && can && kont_quantize_f32_to_dtype(fbuf, rows, cols, KONT_DTYPE_MXFP4, can));
        free(fbuf);
        if (!qok) { free(can); return 0; }
    }
    size_t b_bytes = (size_t)rows * (size_t)(cols >> 1u);
    size_t s_bytes = (size_t)rows * (size_t)(cols >> 5u);
    uint8_t *b_buf = (uint8_t *)malloc(b_bytes);
    uint8_t *s_buf = (uint8_t *)malloc(s_bytes);
    int ok = (b_buf && s_buf && kont_mxfp4_unpack_canonical_to_hf(can, rows, cols, b_buf, s_buf));
    if (free_can) free(can);
    if (!ok) { free(b_buf); free(s_buf); return 0; }
    char nb[256], ns[256];
    snprintf(nb, sizeof(nb), "%s.blocks", prefix);
    snprintf(ns, sizeof(ns), "%s.scales", prefix);
    uint32_t sh_b[4] = {rows, cols >> 5u, 16u, 0u};
    uint32_t sh_s[4] = {rows, cols >> 5u, 0u, 0u};
    if (!mxfp4_st_push(list, nb, "U8", 3u, sh_b, b_buf, b_bytes)) { free(s_buf); return 0; }
    return mxfp4_st_push(list, ns, "U8", 2u, sh_s, s_buf, s_bytes);
}

static int save_frontier_dir_impl(const kont_model_t *m, const char *dir_path,
                                  int mixed_mode, uint32_t fp8_br, uint32_t fp8_bc) {
    if (!m || !dir_path || dir_path[0] == '\0') return 0;
    (void)mkdir(dir_path, 0755);

    mxfp4_st_list_t list = {0};
    int ok = (mixed_mode
              ? mxfp4_st_push_bf16_mat(&list, "model.embed_tokens", m->tok_embed, &m->wt_tok_embed, m->vocab_size, m->hidden_dim)
              : mxfp4_st_push_paired(&list, "model.embed_tokens", m->tok_embed, &m->wt_tok_embed, m->vocab_size, m->hidden_dim)) &&
             mxfp4_st_push_f32_vec(&list, "model.norm.weight", m->rms_final, m->hidden_dim);
    if (ok && !m->tie_word_embeddings) {
        ok = mixed_mode
           ? mxfp4_st_push_bf16_mat(&list, "lm_head", m->lm_head, &m->wt_lm_head, m->vocab_size, m->hidden_dim)
           : mxfp4_st_push_paired(&list, "lm_head", m->lm_head, &m->wt_lm_head, m->vocab_size, m->hidden_dim);
    }

    const int is_mla = (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT);
    const uint32_t H = m->hidden_dim;
    for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        char nm[256];
        snprintf(nm, sizeof(nm), "model.layers.%u.input_layernorm.weight", l);
        ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->rms_att, H);
        snprintf(nm, sizeof(nm), "model.layers.%u.post_attention_layernorm.weight", l);
        ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->rms_ffn, H);

        const int is_ssm_l = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
                              m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        #define PUSH_ATTN(pfx, f32p, wtp, r, c) \
            (mixed_mode ? mxfp4_st_push_fp8_block_mat(&list, (pfx), (f32p), (wtp), (r), (c), fp8_br, fp8_bc) \
                        : mxfp4_st_push_paired(&list, (pfx), (f32p), (wtp), (r), (c)))
        if (is_mla) {
            uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->mla_w_q, &lw->wt_mla_q, m->n_heads * q_hd, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_proj_with_mqa", l);
            ok = ok && PUSH_ATTN(nm, lw->mla_w_dkv, &lw->wt_mla_dkv, m->mla_kv_lora_rank, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_layernorm.weight", l);
            ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->mla_kv_norm, m->mla_kv_lora_rank);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_rope_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->mla_w_kr, &lw->wt_mla_kr, m->mla_qk_rope_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_b_k_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->mla_w_uk, &lw->wt_mla_uk, m->n_heads * m->mla_qk_nope_dim, m->mla_kv_lora_rank);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_b_v_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->mla_w_uv, &lw->wt_mla_uv, m->n_heads * m->mla_v_head_dim, m->mla_kv_lora_rank);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->wo, &lw->wt_o, H, m->n_heads * m->mla_v_head_dim);
        } else if (is_ssm_l) {
            uint32_t d_k = m->ssm_n_heads * m->ssm_head_k_dim;
            uint32_t d_v = m->ssm_n_heads * m->ssm_head_v_dim;
            uint32_t d_qkv = 2u * d_k + d_v;
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_qkv", l);
            ok = ok && PUSH_ATTN(nm, lw->ssm_w_qkv, &lw->wt_ssm_qkv, d_qkv, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_z", l);
            ok = ok && PUSH_ATTN(nm, lw->ssm_w_z, &lw->wt_ssm_z, d_v, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_a", l);
            ok = ok && (mixed_mode ? mxfp4_st_push_bf16_mat(&list, nm, lw->ssm_w_a, &lw->wt_ssm_a, m->ssm_n_heads, H)
                                   : mxfp4_st_push_f32_mat(&list, nm, lw->ssm_w_a, &lw->wt_ssm_a, m->ssm_n_heads, H));
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_b", l);
            ok = ok && (mixed_mode ? mxfp4_st_push_bf16_mat(&list, nm, lw->ssm_w_b, &lw->wt_ssm_b, m->ssm_n_heads, H)
                                   : mxfp4_st_push_f32_mat(&list, nm, lw->ssm_w_b, &lw->wt_ssm_b, m->ssm_n_heads, H));
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.conv1d.weight", l);
            ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->ssm_conv_w, d_qkv * m->ssm_conv_kernel);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.A_log", l);
            ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->ssm_a_bias, m->ssm_n_heads);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.norm.weight", l);
            ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->ssm_norm_w, m->ssm_head_v_dim);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.out_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->wo, &lw->wt_o, H, d_v);
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->wq, &lw->wt_q, H, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->wk, &lw->wt_k, m->kv_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.v_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->wv, &lw->wt_v, m->kv_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj", l);
            ok = ok && PUSH_ATTN(nm, lw->wo, &lw->wt_o, H, H);
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_norm.weight", l);
                ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->q_norm, m->head_dim);
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_norm.weight", l);
                ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->k_norm, m->head_dim);
            }
        }
        #undef PUSH_ATTN

        if (m->n_routed_experts > 0u) {
            uint32_t E = m->n_routed_experts, F = m->moe_ffn_dim;
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate", l);
            ok = ok && (mixed_mode ? mxfp4_st_push_bf16_mat(&list, nm, lw->moe_router, &lw->wt_moe_router, E, H)
                                   : mxfp4_st_push_f32_mat(&list, nm, lw->moe_router, &lw->wt_moe_router, E, H));
            if (lw->moe_router_bias) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
                ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->moe_router_bias, E);
            }
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.gate_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->moe_w_gate, &lw->wt_moe_gate, E * F, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.up_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->moe_w_up, &lw->wt_moe_up, E * F, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.down_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->moe_w_down, &lw->wt_moe_down, E * H, F);
            if (m->shared_ffn_dim > 0u) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_expert.gate_proj", l);
                ok = ok && mxfp4_st_push_paired(&list, nm, lw->moe_sh_gate, &lw->wt_moe_sh_gate, m->shared_ffn_dim, H);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_expert.up_proj", l);
                ok = ok && mxfp4_st_push_paired(&list, nm, lw->moe_sh_up, &lw->wt_moe_sh_up, m->shared_ffn_dim, H);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_expert.down_proj", l);
                ok = ok && mxfp4_st_push_paired(&list, nm, lw->moe_sh_down, &lw->wt_moe_sh_down, H, m->shared_ffn_dim);
            }
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->w_gate, &lw->wt_gate, m->ffn_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.up_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->w_up,   &lw->wt_up,   m->ffn_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.down_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->w_down, &lw->wt_down, H, m->ffn_dim);
        }
    }

    char cfg_path[1024];
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", dir_path);
    ok = kont_st_wr_flush_and_free(dir_path, list.items, list.len, ok);
    if (!ok) return 0;

    FILE *fp = fopen(cfg_path, "wb");
    if (!fp) return 0;
    fprintf(fp,
            "{\n"
            "  \"model_type\": \"%s\",\n"
            "  \"_name_or_path\": \"%s\",\n"
            "  \"num_hidden_layers\": %u,\n"
            "  \"hidden_size\": %u,\n"
            "  \"num_attention_heads\": %u,\n"
            "  \"num_key_value_heads\": %u,\n"
            "  \"head_dim\": %u,\n"
            "  \"intermediate_size\": %u,\n"
            "  \"vocab_size\": %u,\n"
            "  \"tie_word_embeddings\": %s,\n"
            "  \"rope_neox\": %s,\n"
            "  \"rms_norm_eps\": %.9g,\n"
            "  \"rope_theta\": %.9g,\n",
            m->arch_name[0] ? m->arch_name : "mxfp4",
            m->model_name[0] ? m->model_name : (mixed_mode ? "mixed-frontier" : "mxfp4-frontier"),
            m->n_layers, m->hidden_dim, m->n_heads, m->n_kv_heads, m->head_dim,
            m->ffn_dim, m->vocab_size, m->tie_word_embeddings ? "true" : "false",
            m->rope_neox ? "true" : "false", (double)m->rms_eps, (double)m->rope_theta);
    if (mixed_mode && fp8_br > 0u && fp8_bc > 0u) {
        fprintf(fp, "  \"quantization_config\": {\"quant_method\": \"mixed\", \"group_size\": 32, \"weight_block_size\": [%u, %u]}", fp8_br, fp8_bc);
    } else {
        fprintf(fp, "  \"quantization_config\": {\"quant_method\": \"mxfp4\", \"group_size\": 32}");
    }
    if (is_mla) {
        fprintf(fp,
                ",\n  \"kv_lora_rank\": %u,\n  \"qk_nope_head_dim\": %u,\n"
                "  \"qk_rope_head_dim\": %u,\n  \"v_head_dim\": %u,\n  \"mla_sparse_topk_blocks\": %u",
                m->mla_kv_lora_rank, m->mla_qk_nope_dim, m->mla_qk_rope_dim,
                m->mla_v_head_dim, m->mla_sparse_topk_blocks);
    } else if (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT && m->layer_kinds) {
        fprintf(fp,
                ",\n  \"linear_num_key_heads\": %u,\n  \"linear_num_value_heads\": %u,\n"
                "  \"linear_key_head_dim\": %u,\n  \"linear_value_head_dim\": %u,\n"
                "  \"linear_conv_kernel_dim\": %u,\n  \"layer_types\": [",
                m->ssm_n_heads, m->ssm_n_heads, m->ssm_head_k_dim,
                m->ssm_head_v_dim, m->ssm_conv_kernel);
        for (uint32_t l = 0u; l < m->n_layers; ++l) {
            fprintf(fp, "%s\"%s\"", l ? ", " : "",
                    m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM ? "linear_attention" : "full_attention");
        }
        fprintf(fp, "]");
    }
    if (m->n_routed_experts > 0u) {
        fprintf(fp,
                ",\n  \"num_experts\": %u,\n  \"num_experts_per_tok\": %u,\n"
                "  \"moe_intermediate_size\": %u,\n  \"shared_expert_intermediate_size\": %u,\n"
                "  \"scoring_func\": \"%s\"",
                m->n_routed_experts, m->n_experts_per_tok, m->moe_ffn_dim, m->shared_ffn_dim,
                m->moe_routing_kind == (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS ? "sigmoid" : "softmax");
    }
    fprintf(fp, "\n}\n");
    fclose(fp);
    return 1;
}

int32_t kont_model_save_mxfp4_safetensors_dir(const kont_model_t *m, const char *dir_path) {
    return save_frontier_dir_impl(m, dir_path, 0, 0u, 0u);
}

int32_t kont_model_save_mixed_frontier_safetensors_dir(const kont_model_t *m, const char *dir_path,
                                                       uint32_t fp8_br, uint32_t fp8_bc) {
    if (fp8_br == 0u || fp8_bc == 0u) return 0;
    return save_frontier_dir_impl(m, dir_path, 1, fp8_br, fp8_bc);
}
