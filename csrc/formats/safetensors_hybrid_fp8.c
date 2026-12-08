/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Orthogonal Composition of Parametric 2D Block-Scaled FP8 (`*.weight_scale_inv`)
 * with Hybrid Gated DeltaNet Linear-Attention SSM + GQA + Sparse MoE
 * (`KONT_STATE_SSM_SNAPSHOT = 2`, ADR-0029; Quint Spec #37; Lean Thms 132--135).
 *
 * Supports fused `in_proj_qkv` and split `in_proj_q/k/v` (via exact GCD row-block
 * refinement `g = gcd(gcd(D_k, D_v), br)`), 3D stacked and per-expert MoE scales
 * (via `kont_st_attach_moe_fp8_scales`), zero-edit serving, and speculative
 * Step-Snapshot Ring `w=4 == w=0 memcmp == 0` across CPU SIMD, Metal AMX & CUDA.
 */

#include "kont_container_bounds.h"
#include "kont_internal.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static uint32_t hfp8_gcd(uint32_t a, uint32_t b) {
    while (b != 0u) { uint32_t t = a % b; a = b; b = t; }
    return a;
}

/* =========================================================================
 * 1. Hybrid SSM Parametric 2D Block-Scale Attachment (Fused & Split QKV)
 * ========================================================================= */

static int attach_ssm_qkv_fp8_scales(const kont_hf_shards_t *hs, uint32_t layer,
                                     kont_weight_tensor_t *wt,
                                     uint32_t D_k, uint32_t D_v, uint32_t H,
                                     uint32_t br, uint32_t bc) {
    if (!wt || !wt->data || wt->dtype != KONT_DTYPE_FP8_E4M3) return 1;
    char tname[160];
    uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
    snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.in_proj_qkv.weight_scale_inv", layer);
    if (kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
        return kont_st_attach_single_fp8_scale(hs, tname, wt, 2u * D_k + D_v, H, br, bc);
    }
    /* Split `in_proj_q`, `in_proj_k`, `in_proj_v` companion scale tables */
    char nq[160], nk[160], nv[160];
    snprintf(nq, sizeof(nq), "model.layers.%u.linear_attn.in_proj_q.weight_scale_inv", layer);
    snprintf(nk, sizeof(nk), "model.layers.%u.linear_attn.in_proj_k.weight_scale_inv", layer);
    snprintf(nv, sizeof(nv), "model.layers.%u.linear_attn.in_proj_v.weight_scale_inv", layer);
    if (!kont_hf_shards_find(hs, nq, &sh, dstr, &s0, &s1)) return 1;

    uint32_t two_dk = 0u, tot_rows = 0u;
    if (!kont_mul_u32_checked(2u, D_k, &two_dk) ||
        !kont_add_u32_checked(two_dk, D_v, &tot_rows)) return 0;
    uint32_t g = hfp8_gcd(hfp8_gcd(D_k, D_v), br);
    if (g == 0u || br > KONT_FP8_MAX_BLOCK_DIM || bc == 0u || bc > KONT_FP8_MAX_BLOCK_DIM) return 0;
    uint32_t k_sub = br / g;
    uint32_t tot_dst_sr = 0u, scols = 0u;
    size_t dst_cnt = 0u, dst_bytes = 0u;
    if (!kont_st_validate_fp8_scale_dims(tot_rows, H, g, bc, &tot_dst_sr, &scols, &dst_cnt, &dst_bytes)) {
        return 0;
    }
    uint32_t parts_r[3] = { D_k, D_k, D_v };
    const char *pnames[3] = { nq, nk, nv };
    float *buf = (float *)malloc(dst_bytes);
    if (!buf) return 0;

    uint32_t dst_off = 0u;
    for (int pi = 0; pi < 3; ++pi) {
        uint32_t pr = parts_r[pi];
        uint32_t src_sr = 0u, src_sc = 0u;
        size_t   src_cnt = 0u, src_bytes = 0u;
        if (!kont_st_validate_fp8_scale_dims(pr, H, br, bc, &src_sr, &src_sc, &src_cnt, &src_bytes)) {
            free(buf);
            return 0;
        }
        uint32_t dst_sr = pr / g;
        float *tmp = (float *)malloc(src_bytes);
        if (!tmp ||
            !kont_hf_shards_find(hs, pnames[pi], &sh, dstr, &s0, &s1) ||
            s1 < s0 || s1 > hs->shards[sh].data_size ||
            !kont_st_decode_fp8_scale_f32(hs->shards[sh].data_base + s0, s1 - s0, dstr, tmp, src_cnt)) {
            free(tmp); free(buf);
            return 0;
        }
        for (uint32_t j = 0u; j < dst_sr; ++j) {
            uint32_t sb = j / k_sub;
            memcpy(buf + (size_t)(dst_off + j) * scols, tmp + (size_t)sb * scols, (size_t)scols * sizeof(float));
        }
        free(tmp);
        dst_off += dst_sr;
    }
    wt->scale_inv     = buf;
    wt->scale_block_r = g;
    wt->scale_block_c = bc;
    wt->scale_cols    = scols;
    wt->scale_owned   = 1u;
    return 1;
}

int kont_st_attach_hybrid_ssm_fp8_scales(const kont_hf_shards_t *hs, kont_model_t *m,
                                         uint32_t br, uint32_t bc) {
    if (!hs || !m || br == 0u || bc == 0u || m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT) return 0;
    const uint32_t H   = m->hidden_dim;
    const uint32_t D_k = m->ssm_n_heads * m->ssm_head_k_dim;
    const uint32_t D_v = m->ssm_n_heads * m->ssm_head_v_dim;
    const int is_moe   = (m->n_routed_experts > 0u);

    if (!kont_st_attach_single_fp8_scale(hs, "model.embed_tokens.weight_scale_inv", &m->wt_tok_embed, m->vocab_size, H, br, bc)) return 0;
    if (m->tie_word_embeddings) {
        m->wt_lm_head.scale_inv     = m->wt_tok_embed.scale_inv;
        m->wt_lm_head.scale_block_r = m->wt_tok_embed.scale_block_r;
        m->wt_lm_head.scale_block_c = m->wt_tok_embed.scale_block_c;
        m->wt_lm_head.scale_cols    = m->wt_tok_embed.scale_cols;
        m->wt_lm_head.scale_owned   = 0u;
    } else {
        if (!kont_st_attach_single_fp8_scale(hs, "lm_head.weight_scale_inv", &m->wt_lm_head, m->vocab_size, H, br, bc)) return 0;
    }

    char tname[160];
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        if (m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            if (!attach_ssm_qkv_fp8_scales(hs, l, &lw->wt_ssm_qkv, D_k, D_v, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.in_proj_z.weight_scale_inv", l);
            if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_ssm_z, D_v, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.out_proj.weight_scale_inv", l);
            if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_o, H, D_v, br, bc)) return 0;
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight_scale_inv", l);
            if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_q, H, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.weight_scale_inv", l);
            if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_k, m->kv_dim, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.weight_scale_inv", l);
            if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_v, m->kv_dim, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.o_proj.weight_scale_inv", l);
            if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_o, H, H, br, bc)) return 0;
        }

        if (is_moe) {
            if (!kont_st_attach_moe_fp8_scales(hs, l, "gate", &lw->wt_moe_gate, m->n_routed_experts, m->moe_ffn_dim, H, br, bc) ||
                !kont_st_attach_moe_fp8_scales(hs, l, "up",   &lw->wt_moe_up,   m->n_routed_experts, m->moe_ffn_dim, H, br, bc) ||
                !kont_st_attach_moe_fp8_scales(hs, l, "down", &lw->wt_moe_down, m->n_routed_experts, H, m->moe_ffn_dim, br, bc)) {
                return 0;
            }
            if (m->shared_ffn_dim > 0u) {
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.gate_proj.weight_scale_inv", l);
                if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_moe_sh_gate, m->shared_ffn_dim, H, br, bc)) return 0;
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.up_proj.weight_scale_inv", l);
                if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_moe_sh_up,   m->shared_ffn_dim, H, br, bc)) return 0;
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.down_proj.weight_scale_inv", l);
                if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_moe_sh_down, H, m->shared_ffn_dim, br, bc)) return 0;
            }
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate_proj.weight_scale_inv", l);
            if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_gate, m->ffn_dim, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.up_proj.weight_scale_inv", l);
            if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_up,   m->ffn_dim, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.down_proj.weight_scale_inv", l);
            if (!kont_st_attach_single_fp8_scale(hs, tname, &lw->wt_down, H, m->ffn_dim, br, bc)) return 0;
        }
    }
    return 1;
}

/* =========================================================================
 * 2. Parametric 2D Block-Scaled FP8 Hybrid SSM Directory Exporter
 * ========================================================================= */

typedef struct {
    char     name[160];
    char     dtype[16];
    uint32_t rank;
    size_t   shape[3];
    uint8_t *buf;
    size_t   nbytes;
} hfp8_entry_t;

static int hfp8_push_f32(hfp8_entry_t *arr, size_t *ne, const char *name,
                         const float *src, uint32_t rank, size_t d0, size_t d1) {
    if (!src) return 0;
    size_t cnt = (rank == 1u) ? d0 : (d0 * d1);
    hfp8_entry_t *e = &arr[*ne];
    snprintf(e->name, sizeof(e->name), "%s", name);
    snprintf(e->dtype, sizeof(e->dtype), "F32");
    e->rank = rank; e->shape[0] = d0; e->shape[1] = d1; e->shape[2] = 0u;
    e->nbytes = cnt * sizeof(float);
    e->buf = (uint8_t *)malloc(e->nbytes);
    if (!e->buf) return 0;
    memcpy(e->buf, src, e->nbytes);
    (*ne)++;
    return 1;
}

static int hfp8_push_block_mat(hfp8_entry_t *arr, size_t *ne,
                               const char *wname, const char *sname,
                               const float *src, uint32_t rows, uint32_t cols,
                               uint32_t br, uint32_t bc,
                               uint32_t is_3d, uint32_t d0_e, uint32_t d1_r) {
    if (!src) return 0;
    uint32_t srows = 0u, scols = 0u;
    size_t scnt = 0u, sbytes = 0u;
    uint64_t qbytes = 0ULL;
    if (!kont_st_validate_fp8_scale_dims(rows, cols, br, bc, &srows, &scols, &scnt, &sbytes) ||
        !kont_mul_u64_checked((uint64_t)rows, (uint64_t)cols, &qbytes) ||
        qbytes > (uint64_t)SIZE_MAX) {
        return 0;
    }
    uint8_t *qbuf = (uint8_t *)malloc((size_t)qbytes);
    float   *sbuf = (float *)malloc(sbytes);
    if (!qbuf || !sbuf) { free(qbuf); free(sbuf); return 0; }
    for (uint32_t bi = 0u; bi < srows; ++bi) {
        uint32_t r0 = bi * br, r1 = (r0 + br < rows) ? (r0 + br) : rows;
        for (uint32_t bj = 0u; bj < scols; ++bj) {
            uint32_t c0 = bj * bc, c1 = (c0 + bc < cols) ? (c0 + bc) : cols;
            float amax = 0.0f;
            for (uint32_t r = r0; r < r1; ++r)
                for (uint32_t c = c0; c < c1; ++c) {
                    float a = fabsf(src[(size_t)r * cols + c]);
                    if (a > amax) amax = a;
                }
            float sc = (amax > 0.0f) ? (amax / 448.0f) : 1.0f;
            float inv = 1.0f / sc;
            sbuf[(size_t)bi * scols + bj] = sc;
            for (uint32_t r = r0; r < r1; ++r)
                for (uint32_t c = c0; c < c1; ++c)
                    qbuf[(size_t)r * cols + c] = kont_pack_fp8_e4m3(src[(size_t)r * cols + c] * inv);
        }
    }
    hfp8_entry_t *ew = &arr[*ne];
    snprintf(ew->name, sizeof(ew->name), "%s", wname);
    snprintf(ew->dtype, sizeof(ew->dtype), "F8_E4M3");
    if (is_3d) { ew->rank = 3u; ew->shape[0] = d0_e; ew->shape[1] = d1_r; ew->shape[2] = cols; }
    else       { ew->rank = 2u; ew->shape[0] = rows; ew->shape[1] = cols; ew->shape[2] = 0u; }
    ew->buf = qbuf; ew->nbytes = (size_t)rows * cols;
    (*ne)++;

    hfp8_entry_t *es = &arr[*ne];
    snprintf(es->name, sizeof(es->name), "%s", sname);
    snprintf(es->dtype, sizeof(es->dtype), "F32");
    es->rank = 2u; es->shape[0] = srows; es->shape[1] = scols; es->shape[2] = 0u;
    es->buf = (uint8_t *)sbuf; es->nbytes = (size_t)srows * scols * sizeof(float);
    (*ne)++;
    return 1;
}

int32_t kont_model_save_hybrid_ssm_fp8_block_dir(const kont_model_t *m, const char *out_dir,
                                                 uint32_t block_r, uint32_t block_c,
                                                 int32_t split_qkv, int32_t per_expert_moe) {
    if (!m || !out_dir || block_r == 0u || block_c == 0u ||
        m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT ||
        m->weight_dtype != (uint32_t)KONT_DTYPE_F32 || !m->layer_kinds) return 0;
    (void)mkdir(out_dir, 0755);

    const uint32_t H     = m->hidden_dim;
    const uint32_t n_h   = m->ssm_n_heads;
    const uint32_t D_k   = n_h * m->ssm_head_k_dim;
    const uint32_t D_v   = n_h * m->ssm_head_v_dim;
    const uint32_t D_qkv = 2u * D_k + D_v;
    const int is_moe     = (m->n_routed_experts > 0u);

    char cfg_path[512];
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", out_dir);
    FILE *cf = fopen(cfg_path, "wb");
    if (!cf) return 0;
    fprintf(cf,
            "{\n"
            "  \"_name_or_path\": \"%s\",\n"
            "  \"model_type\": \"hybrid-ssm\",\n",
            (m->model_name[0] != '\0') ? m->model_name : "hybrid-ssm-fp8-block");
    fprintf(cf,
            "  \"hidden_size\": %u,\n"
            "  \"num_hidden_layers\": %u,\n"
            "  \"num_attention_heads\": %u,\n"
            "  \"num_key_value_heads\": %u,\n"
            "  \"intermediate_size\": %u,\n"
            "  \"vocab_size\": %u,\n"
            "  \"rms_norm_eps\": %.9g,\n"
            "  \"rope_theta\": %.9g,\n"
            "  \"tie_word_embeddings\": %s,\n"
            "  \"qk_norm\": %s,\n"
            "  \"quantization_config\": {\"quant_method\": \"fp8\", \"fmt\": \"e4m3\", \"weight_block_size\": [%u, %u]},\n"
            "  \"linear_num_value_heads\": %u,\n"
            "  \"linear_key_head_dim\": %u,\n"
            "  \"linear_value_head_dim\": %u,\n"
            "  \"linear_conv_kernel_dim\": %u,\n"
            "  \"layer_types\": [",
            H, m->n_layers, m->n_heads, m->n_kv_heads, m->ffn_dim, m->vocab_size,
            (double)m->rms_eps, (double)m->rope_theta,
            m->tie_word_embeddings ? "true" : "false",
            m->has_qk_norm ? "true" : "false",
            block_r, block_c, n_h, m->ssm_head_k_dim, m->ssm_head_v_dim, m->ssm_conv_kernel);
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        fprintf(cf, "%s\"%s\"", (l > 0u) ? ", " : "",
                (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) ? "linear_attention" : "full_attention");
    }
    fprintf(cf, "]");
    if (is_moe) {
        fprintf(cf,
                ",\n"
                "  \"n_routed_experts\": %u,\n"
                "  \"num_experts_per_tok\": %u,\n"
                "  \"moe_intermediate_size\": %u,\n"
                "  \"shared_intermediate_size\": %u,\n"
                "  \"scoring_func\": \"%s\"\n",
                m->n_routed_experts, m->n_experts_per_tok, m->moe_ffn_dim, m->shared_ffn_dim,
                (m->moe_routing_kind == (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) ? "sigmoid" : "softmax");
    } else {
        fprintf(cf, "\n");
    }
    fprintf(cf, "}\n");
    fclose(cf);

    size_t max_entries = 16u + (size_t)m->n_layers * (40u + (size_t)m->n_routed_experts * 6u);
    hfp8_entry_t *entries = (hfp8_entry_t *)calloc(max_entries, sizeof(hfp8_entry_t));
    if (!entries) return 0;
    size_t ne = 0u;
    int ok = 1;

    ok = ok && hfp8_push_block_mat(entries, &ne, "model.embed_tokens.weight", "model.embed_tokens.weight_scale_inv",
                                   m->tok_embed, m->vocab_size, H, block_r, block_c, 0u, 0u, 0u);
    ok = ok && hfp8_push_f32(entries, &ne, "model.norm.weight", m->rms_final, 1u, H, 0u);
    if (!m->tie_word_embeddings) {
        ok = ok && hfp8_push_block_mat(entries, &ne, "lm_head.weight", "lm_head.weight_scale_inv",
                                       m->lm_head, m->vocab_size, H, block_r, block_c, 0u, 0u, 0u);
    }

    char wn[160], sn[160];
    for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        snprintf(wn, sizeof(wn), "model.layers.%u.input_layernorm.weight", l);
        ok = ok && hfp8_push_f32(entries, &ne, wn, lw->rms_att, 1u, H, 0u);
        snprintf(wn, sizeof(wn), "model.layers.%u.post_attention_layernorm.weight", l);
        ok = ok && hfp8_push_f32(entries, &ne, wn, lw->rms_ffn, 1u, H, 0u);

        if (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM) {
            if (split_qkv) {
                snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.in_proj_q.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.linear_attn.in_proj_q.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->ssm_w_qkv, D_k, H, block_r, block_c, 0u, 0u, 0u);
                snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.in_proj_k.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.linear_attn.in_proj_k.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->ssm_w_qkv + (size_t)D_k * H, D_k, H, block_r, block_c, 0u, 0u, 0u);
                snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.in_proj_v.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.linear_attn.in_proj_v.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->ssm_w_qkv + (size_t)(2u * D_k) * H, D_v, H, block_r, block_c, 0u, 0u, 0u);
            } else {
                snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.in_proj_qkv.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.linear_attn.in_proj_qkv.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->ssm_w_qkv, D_qkv, H, block_r, block_c, 0u, 0u, 0u);
            }
            snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.in_proj_z.weight", l);
            snprintf(sn, sizeof(sn), "model.layers.%u.linear_attn.in_proj_z.weight_scale_inv", l);
            ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->ssm_w_z, D_v, H, block_r, block_c, 0u, 0u, 0u);
            snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.in_proj_a.weight", l);
            ok = ok && hfp8_push_f32(entries, &ne, wn, lw->ssm_w_a, 2u, n_h, H);
            snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.in_proj_b.weight", l);
            ok = ok && hfp8_push_f32(entries, &ne, wn, lw->ssm_w_b, 2u, n_h, H);
            snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.conv1d.weight", l);
            ok = ok && hfp8_push_f32(entries, &ne, wn, lw->ssm_conv_w, 2u, D_qkv, m->ssm_conv_kernel);
            snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.A_log", l);
            ok = ok && hfp8_push_f32(entries, &ne, wn, lw->ssm_a_bias, 1u, n_h, 0u);
            snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.norm.weight", l);
            ok = ok && hfp8_push_f32(entries, &ne, wn, lw->ssm_norm_w, 1u, m->ssm_head_v_dim, 0u);
            snprintf(wn, sizeof(wn), "model.layers.%u.linear_attn.out_proj.weight", l);
            snprintf(sn, sizeof(sn), "model.layers.%u.linear_attn.out_proj.weight_scale_inv", l);
            ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->wo, H, D_v, block_r, block_c, 0u, 0u, 0u);
        } else {
            snprintf(wn, sizeof(wn), "model.layers.%u.self_attn.q_proj.weight", l);
            snprintf(sn, sizeof(sn), "model.layers.%u.self_attn.q_proj.weight_scale_inv", l);
            ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->wq, H, H, block_r, block_c, 0u, 0u, 0u);
            snprintf(wn, sizeof(wn), "model.layers.%u.self_attn.k_proj.weight", l);
            snprintf(sn, sizeof(sn), "model.layers.%u.self_attn.k_proj.weight_scale_inv", l);
            ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->wk, m->kv_dim, H, block_r, block_c, 0u, 0u, 0u);
            snprintf(wn, sizeof(wn), "model.layers.%u.self_attn.v_proj.weight", l);
            snprintf(sn, sizeof(sn), "model.layers.%u.self_attn.v_proj.weight_scale_inv", l);
            ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->wv, m->kv_dim, H, block_r, block_c, 0u, 0u, 0u);
            snprintf(wn, sizeof(wn), "model.layers.%u.self_attn.o_proj.weight", l);
            snprintf(sn, sizeof(sn), "model.layers.%u.self_attn.o_proj.weight_scale_inv", l);
            ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->wo, H, H, block_r, block_c, 0u, 0u, 0u);
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                snprintf(wn, sizeof(wn), "model.layers.%u.self_attn.q_norm.weight", l);
                ok = ok && hfp8_push_f32(entries, &ne, wn, lw->q_norm, 1u, m->head_dim, 0u);
                snprintf(wn, sizeof(wn), "model.layers.%u.self_attn.k_norm.weight", l);
                ok = ok && hfp8_push_f32(entries, &ne, wn, lw->k_norm, 1u, m->head_dim, 0u);
            }
        }

        if (is_moe) {
            snprintf(wn, sizeof(wn), "model.layers.%u.mlp.gate.weight", l);
            ok = ok && hfp8_push_f32(entries, &ne, wn, lw->moe_router, 2u, m->n_routed_experts, H);
            if (lw->moe_router_bias) {
                snprintf(wn, sizeof(wn), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
                ok = ok && hfp8_push_f32(entries, &ne, wn, lw->moe_router_bias, 1u, m->n_routed_experts, 0u);
            }
            if (per_expert_moe) {
                for (uint32_t e = 0u; ok && e < m->n_routed_experts; ++e) {
                    snprintf(wn, sizeof(wn), "model.layers.%u.mlp.experts.%u.gate_proj.weight", l, e);
                    snprintf(sn, sizeof(sn), "model.layers.%u.mlp.experts.%u.gate_proj.weight_scale_inv", l, e);
                    ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->moe_w_gate + (size_t)e * m->moe_ffn_dim * H, m->moe_ffn_dim, H, block_r, block_c, 0u, 0u, 0u);
                    snprintf(wn, sizeof(wn), "model.layers.%u.mlp.experts.%u.up_proj.weight", l, e);
                    snprintf(sn, sizeof(sn), "model.layers.%u.mlp.experts.%u.up_proj.weight_scale_inv", l, e);
                    ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->moe_w_up + (size_t)e * m->moe_ffn_dim * H, m->moe_ffn_dim, H, block_r, block_c, 0u, 0u, 0u);
                    snprintf(wn, sizeof(wn), "model.layers.%u.mlp.experts.%u.down_proj.weight", l, e);
                    snprintf(sn, sizeof(sn), "model.layers.%u.mlp.experts.%u.down_proj.weight_scale_inv", l, e);
                    ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->moe_w_down + (size_t)e * H * m->moe_ffn_dim, H, m->moe_ffn_dim, block_r, block_c, 0u, 0u, 0u);
                }
            } else {
                snprintf(wn, sizeof(wn), "model.layers.%u.mlp.experts.gate_proj.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.mlp.experts.gate_proj.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->moe_w_gate, m->n_routed_experts * m->moe_ffn_dim, H, block_r, block_c, 1u, m->n_routed_experts, m->moe_ffn_dim);
                snprintf(wn, sizeof(wn), "model.layers.%u.mlp.experts.up_proj.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.mlp.experts.up_proj.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->moe_w_up, m->n_routed_experts * m->moe_ffn_dim, H, block_r, block_c, 1u, m->n_routed_experts, m->moe_ffn_dim);
                snprintf(wn, sizeof(wn), "model.layers.%u.mlp.experts.down_proj.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.mlp.experts.down_proj.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->moe_w_down, m->n_routed_experts * H, m->moe_ffn_dim, block_r, block_c, 1u, m->n_routed_experts, H);
            }
            if (m->shared_ffn_dim > 0u) {
                snprintf(wn, sizeof(wn), "model.layers.%u.mlp.shared_experts.gate_proj.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.mlp.shared_experts.gate_proj.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->moe_sh_gate, m->shared_ffn_dim, H, block_r, block_c, 0u, 0u, 0u);
                snprintf(wn, sizeof(wn), "model.layers.%u.mlp.shared_experts.up_proj.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.mlp.shared_experts.up_proj.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->moe_sh_up, m->shared_ffn_dim, H, block_r, block_c, 0u, 0u, 0u);
                snprintf(wn, sizeof(wn), "model.layers.%u.mlp.shared_experts.down_proj.weight", l);
                snprintf(sn, sizeof(sn), "model.layers.%u.mlp.shared_experts.down_proj.weight_scale_inv", l);
                ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->moe_sh_down, H, m->shared_ffn_dim, block_r, block_c, 0u, 0u, 0u);
            }
        } else {
            snprintf(wn, sizeof(wn), "model.layers.%u.mlp.gate_proj.weight", l);
            snprintf(sn, sizeof(sn), "model.layers.%u.mlp.gate_proj.weight_scale_inv", l);
            ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->w_gate, m->ffn_dim, H, block_r, block_c, 0u, 0u, 0u);
            snprintf(wn, sizeof(wn), "model.layers.%u.mlp.up_proj.weight", l);
            snprintf(sn, sizeof(sn), "model.layers.%u.mlp.up_proj.weight_scale_inv", l);
            ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->w_up, m->ffn_dim, H, block_r, block_c, 0u, 0u, 0u);
            snprintf(wn, sizeof(wn), "model.layers.%u.mlp.down_proj.weight", l);
            snprintf(sn, sizeof(sn), "model.layers.%u.mlp.down_proj.weight_scale_inv", l);
            ok = ok && hfp8_push_block_mat(entries, &ne, wn, sn, lw->w_down, H, m->ffn_dim, block_r, block_c, 0u, 0u, 0u);
        }
    }

    if (ok) {
        size_t hdr_cap = 256u * ne + 512u;
        char *hdr = (char *)malloc(hdr_cap);
        if (!hdr) ok = 0;
        else {
            size_t pos = 0u, data_off = 0u;
            pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, "{");
            for (size_t i = 0u; i < ne; ++i) {
                hfp8_entry_t *e = &entries[i];
                if (i > 0u) pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, ",");
                if (e->rank == 1u) {
                    pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                        "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu],\"data_offsets\":[%zu,%zu]}",
                        e->name, e->dtype, e->shape[0], data_off, data_off + e->nbytes);
                } else if (e->rank == 3u) {
                    pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                        "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu,%zu,%zu],\"data_offsets\":[%zu,%zu]}",
                        e->name, e->dtype, e->shape[0], e->shape[1], e->shape[2], data_off, data_off + e->nbytes);
                } else {
                    pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                        "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu,%zu],\"data_offsets\":[%zu,%zu]}",
                        e->name, e->dtype, e->shape[0], e->shape[1], data_off, data_off + e->nbytes);
                }
                data_off += e->nbytes;
            }
            pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, "}");
            while ((pos & 7u) != 0u && pos + 1u < hdr_cap) hdr[pos++] = ' ';

            char bin_path[512];
            snprintf(bin_path, sizeof(bin_path), "%s/model.safetensors", out_dir);
            FILE *bf = fopen(bin_path, "wb");
            if (!bf) ok = 0;
            else {
                uint64_t hlen = (uint64_t)pos;
                if (fwrite(&hlen, sizeof(uint64_t), 1u, bf) != 1u || fwrite(hdr, 1u, pos, bf) != pos) ok = 0;
                for (size_t i = 0u; ok && i < ne; ++i) {
                    if (fwrite(entries[i].buf, 1u, entries[i].nbytes, bf) != entries[i].nbytes) ok = 0;
                }
                fclose(bf);
            }
            free(hdr);
        }
    }
    for (size_t i = 0u; i < ne; ++i) free(entries[i].buf);
    free(entries);
    return ok ? 1 : 0;
}

/* =========================================================================
 * 3. Multi-Backend Hybrid SSM Parametric Block-Scaled FP8 + Spec Ring Oracle
 * ========================================================================= */
