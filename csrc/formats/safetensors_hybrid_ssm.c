/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0026 / ADR-0030 HuggingFace `safetensors` Hybrid Gated DeltaNet SSM +
 * GQA + Sparse MoE Orthogonal Metadata Loader, Fused/Split QKV & 3D/Per-Expert
 * MoE Weight Adapter, and Directory Writer (Quint Spec #34/#35; Lean Thms 123, 126).
 *
 * Delegates all JSON parsing, 4-dtype->F32 decode, 8-dtype canonical packing,
 * 3D/per-expert MoE loading, and `model.safetensors` serialization to the
 * unified `safetensors_common` substrate (zero duplicated plumbing).
 */

#include "kont_container_bounds.h"
#include "safetensors_common.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

/* =========================================================================
 * 1. Hybrid Layer Schedule Directory Probe
 * ========================================================================= */

int kont_hf_dir_is_hybrid_ssm(const char *model_dir) {
    char *cfg = kont_st_read_config_json(model_dir);
    if (!cfg) return 0;
    uint32_t v = 0u;
    int yes = (kont_st_json_get_u32(cfg, "linear_num_value_heads", &v) && v > 0u) ||
              (kont_st_json_get_u32(cfg, "ssm_n_heads", &v) && v > 0u) ||
              (kont_st_json_get_u32(cfg, "ssm_head_count", &v) && v > 0u) ||
              (strstr(cfg, "\"layer_types\"") != NULL &&
               (strstr(cfg, "\"linear_attention\"") != NULL || strstr(cfg, "\"ssm\"") != NULL));
    free(cfg);
    return yes ? 1 : 0;
}

/* =========================================================================
 * 2. HuggingFace Safetensors Hybrid Gated DeltaNet SSM Loader
 *    Delegates strictly to unified table-driven `kont_load_hf_dir_profile`.
 * ========================================================================= */

kont_model_t *kont_load_hf_dir_hybrid_ssm(const char *model_dir, kont_dtype_t target_dtype,
                                          uint32_t tokens_per_block) {
    return kont_load_hf_dir_profile(model_dir, target_dtype, tokens_per_block, KONT_ST_PROFILE_REQ_SSM);
}

/* =========================================================================
 * 3. HuggingFace Safetensors Hybrid SSM Directory Writer
 * ========================================================================= */

int32_t kont_model_save_hybrid_ssm_safetensors_dir(const kont_model_t *m,
                                                   const char *out_dir,
                                                   int32_t target_dtype,
                                                   int32_t split_qkv,
                                                   int32_t per_expert_moe) {
    if (!m || !out_dir || !m->tok_embed || !m->rms_final ||
        m->state_kind != (uint32_t)KONT_STATE_SSM_SNAPSHOT || !m->layer_kinds) {
        return 0;
    }
    kont_dtype_t dt = (kont_dtype_t)target_dtype;
    if (!kont_st_dtype_to_str(dt)) return 0;
    if (mkdir(out_dir, 0755) != 0 && errno != EEXIST) return 0;

    const int is_moe   = (m->n_routed_experts > 0u);
    const uint32_t D_k = m->ssm_n_heads * m->ssm_head_k_dim;
    const uint32_t D_v = m->ssm_n_heads * m->ssm_head_v_dim;
    const uint32_t D_qkv = 2u * D_k + D_v;

    /* 1. Write orthogonal `config.json` */
    char cpath[1024];
    snprintf(cpath, sizeof(cpath), "%s/config.json", out_dir);
    FILE *cfp = fopen(cpath, "wb");
    if (!cfp) return 0;
    const char *arch = m->arch_name[0] ? m->arch_name : "qwen3_next";
    fprintf(cfp,
            "{\n"
            "  \"model_type\": \"%s\",\n", arch);
    if (m->model_name[0] && m->model_name[0] != '/' && m->model_name[0] != '.') {
        fprintf(cfp, "  \"_name_or_path\": \"%s\",\n", m->model_name);
    }
    fprintf(cfp,
            "  \"num_hidden_layers\": %u,\n"
            "  \"hidden_size\": %u,\n"
            "  \"num_attention_heads\": %u,\n"
            "  \"num_key_value_heads\": %u,\n"
            "  \"intermediate_size\": %u,\n"
            "  \"vocab_size\": %u,\n"
            "  \"rms_norm_eps\": %.9g,\n"
            "  \"rope_theta\": %.9g,\n"
            "  \"rope_neox\": %s,\n"
            "  \"tie_word_embeddings\": %s,\n"
            "  \"qk_norm\": %s,\n"
            "  \"linear_num_value_heads\": %u,\n"
            "  \"linear_key_head_dim\": %u,\n"
            "  \"linear_value_head_dim\": %u,\n"
            "  \"linear_conv_kernel_dim\": %u,\n"
            "  \"layer_types\": [",
            m->n_layers, m->hidden_dim, m->n_heads, m->n_kv_heads,
            m->ffn_dim, m->vocab_size, (double)m->rms_eps, (double)m->rope_theta,
            m->rope_neox ? "true" : "false",
            m->tie_word_embeddings ? "true" : "false",
            m->has_qk_norm ? "true" : "false",
            m->ssm_n_heads, m->ssm_head_k_dim, m->ssm_head_v_dim, m->ssm_conv_kernel);
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        fprintf(cfp, "%s\"%s\"", (l > 0u) ? ", " : "",
                (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM)
                    ? "linear_attention" : "full_attention");
    }
    fprintf(cfp, "]");
    if (is_moe) {
        fprintf(cfp,
                ",\n  \"n_routed_experts\": %u,\n"
                "  \"num_experts_per_tok\": %u,\n"
                "  \"moe_intermediate_size\": %u,\n"
                "  \"shared_intermediate_size\": %u,\n"
                "  \"scoring_func\": \"%s\"",
                m->n_routed_experts, m->n_experts_per_tok, m->moe_ffn_dim, m->shared_ffn_dim,
                (m->moe_routing_kind == (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) ? "sigmoid" : "softmax");
    }
    fprintf(cfp, "\n}\n");
    fclose(cfp);

    /* 2. Serialize tensors into `model.safetensors` */
    size_t max_e = 3u + (size_t)m->n_layers * (24u + (size_t)m->n_routed_experts * 3u);
    kont_st_wr_entry_t *entries = (kont_st_wr_entry_t *)calloc(max_e, sizeof(kont_st_wr_entry_t));
    if (!entries) return 0;
    size_t ne = 0u;
    int ok = 1;
    ok = ok && kont_st_wr_push_mat(entries, &ne, "model.embed_tokens.weight", m->tok_embed, m->vocab_size, m->hidden_dim, dt);
    ok = ok && kont_st_wr_push_vec_f32(entries, &ne, "model.norm.weight", m->rms_final, m->hidden_dim);
    if (!m->tie_word_embeddings && m->lm_head && m->lm_head != m->tok_embed) {
        ok = ok && kont_st_wr_push_mat(entries, &ne, "lm_head.weight", m->lm_head, m->vocab_size, m->hidden_dim, dt);
    }

    char nm[160];
    for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const int is_ssm_layer = (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        snprintf(nm, sizeof(nm), "model.layers.%u.input_layernorm.weight", l);
        ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->rms_att, m->hidden_dim);
        snprintf(nm, sizeof(nm), "model.layers.%u.post_attention_layernorm.weight", l);
        ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->rms_ffn, m->hidden_dim);

        if (is_ssm_layer) {
            if (split_qkv) {
                snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_q.weight", l);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->ssm_w_qkv, D_k, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_k.weight", l);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->ssm_w_qkv + (size_t)D_k * m->hidden_dim, D_k, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_v.weight", l);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->ssm_w_qkv + (size_t)(2u * D_k) * m->hidden_dim, D_v, m->hidden_dim, dt);
            } else {
                snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_qkv.weight", l);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->ssm_w_qkv, D_qkv, m->hidden_dim, dt);
            }
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_z.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->ssm_w_z, D_v, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_a.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->ssm_w_a, m->ssm_n_heads, m->hidden_dim, KONT_DTYPE_F32);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_b.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->ssm_w_b, m->ssm_n_heads, m->hidden_dim, KONT_DTYPE_F32);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.conv1d.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->ssm_conv_w, D_qkv, m->ssm_conv_kernel, KONT_DTYPE_F32);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.A_log", l);
            ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->ssm_a_bias, m->ssm_n_heads);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.norm.weight", l);
            ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->ssm_norm_w, m->ssm_head_v_dim);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.out_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->wo, m->hidden_dim, D_v, dt);
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->wq, m->hidden_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->wk, m->kv_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.v_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->wv, m->kv_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->wo, m->hidden_dim, m->hidden_dim, dt);
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_norm.weight", l);
                ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->q_norm, m->head_dim);
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_norm.weight", l);
                ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->k_norm, m->head_dim);
            }
        }

        if (is_moe) {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_router, m->n_routed_experts, m->hidden_dim, KONT_DTYPE_F32);
            if (lw->moe_router_bias) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
                ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->moe_router_bias, m->n_routed_experts);
            }
            if (per_expert_moe) {
                for (uint32_t e = 0u; ok && e < m->n_routed_experts; ++e) {
                    snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.gate_proj.weight", l, e);
                    ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_w_gate + (size_t)e * m->moe_ffn_dim * m->hidden_dim, m->moe_ffn_dim, m->hidden_dim, dt);
                    snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.up_proj.weight", l, e);
                    ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_w_up   + (size_t)e * m->moe_ffn_dim * m->hidden_dim, m->moe_ffn_dim, m->hidden_dim, dt);
                    snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.down_proj.weight", l, e);
                    ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_w_down + (size_t)e * m->hidden_dim  * m->moe_ffn_dim, m->hidden_dim, m->moe_ffn_dim, dt);
                }
            } else {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.gate_proj.weight", l);
                ok = ok && kont_st_wr_push_mat3d(entries, &ne, nm, lw->moe_w_gate, m->n_routed_experts, m->moe_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.up_proj.weight", l);
                ok = ok && kont_st_wr_push_mat3d(entries, &ne, nm, lw->moe_w_up,   m->n_routed_experts, m->moe_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.down_proj.weight", l);
                ok = ok && kont_st_wr_push_mat3d(entries, &ne, nm, lw->moe_w_down, m->n_routed_experts, m->hidden_dim, m->moe_ffn_dim, dt);
            }
            if (m->shared_ffn_dim > 0u && lw->moe_sh_gate && lw->moe_sh_up && lw->moe_sh_down) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_experts.gate_proj.weight", l);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_sh_gate, m->shared_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_experts.up_proj.weight", l);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_sh_up,   m->shared_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_experts.down_proj.weight", l);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_sh_down, m->hidden_dim, m->shared_ffn_dim, dt);
            }
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->w_gate, m->ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.up_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->w_up,   m->ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.down_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->w_down, m->hidden_dim, m->ffn_dim, dt);
        }
    }

    return kont_st_wr_flush_and_free(out_dir, entries, ne, ok);
}
