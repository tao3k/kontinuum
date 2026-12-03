/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0024 / ADR-0030 Frontier HuggingFace `safetensors` MLA / DSA Sparse-MLA
 * & Sparse MoE Orthogonal Metadata Loader, Multi-Dtype Quantized Packing,
 * Directory Writer, and Safetensors == GGUF Bit-Exact Conformance Verifier.
 *
 * Delegates all JSON parsing, 4-dtype->F32 decode, 8-dtype canonical packing,
 * 3D/per-expert MoE loading, and `model.safetensors` serialization to the
 * unified `safetensors_common` substrate (ADR-0030 Lean Theorem 138).
 */

#include "kont_container_bounds.h"
#include "safetensors_common.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

int kont_hf_dir_is_mla_or_moe(const char *model_dir) {
    char *cfg = kont_st_read_config_json(model_dir);
    if (!cfg) return 0;
    uint32_t v = 0u;
    int yes = (kont_st_json_get_u32(cfg, "kv_lora_rank", &v) && v > 0u) ||
              (kont_st_json_get_u32(cfg, "n_routed_experts", &v) && v > 0u) ||
              (kont_st_json_get_u32(cfg, "num_experts", &v) && v > 0u) ||
              (kont_st_json_get_u32(cfg, "num_local_experts", &v) && v > 0u);
    uint32_t fp8_br = 0u, fp8_bc = 0u;
    kont_st_parse_fp8_block_size(cfg, &fp8_br, &fp8_bc);
    if (fp8_br > 0u && fp8_bc > 0u) yes = 1;
    free(cfg);
    return yes ? 1 : 0;
}

/* =========================================================================
 * 1. Frontier HuggingFace Safetensors MLA / DSA / Sparse MoE Loader
 *    Delegates strictly to unified table-driven `kont_load_hf_dir_profile`.
 * ========================================================================= */

kont_model_t *kont_load_hf_dir_mla_moe(const char *model_dir, kont_dtype_t target_dtype,
                                       uint32_t tokens_per_block) {
    return kont_load_hf_dir_profile(model_dir, target_dtype, tokens_per_block, 0u);
}

/* =========================================================================
 * 2. Frontier HuggingFace Safetensors Directory Exporter (`config.json` +
 *    `model.safetensors`, F32 / F16 / BF16 / FP8_E4M3)
 * ========================================================================= */

int32_t kont_model_save_safetensors_dir(const kont_model_t *m, const char *out_dir, int32_t target_dtype) {
    if (!m || !out_dir || !m->tok_embed || !m->rms_final) return 0;
    kont_dtype_t dt = (kont_dtype_t)target_dtype;
    if (!kont_st_dtype_to_str(dt)) return 0;
    if (mkdir(out_dir, 0755) != 0 && errno != EEXIST) return 0;

    const int is_mla = (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT);
    const int is_moe = (m->n_routed_experts > 0u);
    const uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;

    /* 1. Write orthogonal `config.json` */
    char cpath[1024];
    snprintf(cpath, sizeof(cpath), "%s/config.json", out_dir);
    FILE *cfp = fopen(cpath, "wb");
    if (!cfp) return 0;
    const char *arch = m->arch_name[0] ? m->arch_name : (is_mla ? "mla-moe" : "gqa-moe");
    fprintf(cfp,
            "{\n"
            "  \"model_type\": \"%s\",\n"
            "  \"num_hidden_layers\": %u,\n"
            "  \"hidden_size\": %u,\n"
            "  \"num_attention_heads\": %u,\n"
            "  \"num_key_value_heads\": %u,\n"
            "  \"intermediate_size\": %u,\n"
            "  \"vocab_size\": %u,\n"
            "  \"rms_norm_eps\": %.9g,\n"
            "  \"rope_theta\": %.9g,\n"
            "  \"rope_neox\": %s,\n"
            "  \"tie_word_embeddings\": %s",
            arch, m->n_layers, m->hidden_dim, m->n_heads, m->n_kv_heads,
            m->ffn_dim, m->vocab_size, (double)m->rms_eps, (double)m->rope_theta,
            m->rope_neox ? "true" : "false", m->tie_word_embeddings ? "true" : "false");
    if (is_mla) {
        fprintf(cfp,
                ",\n  \"kv_lora_rank\": %u,\n"
                "  \"qk_nope_head_dim\": %u,\n"
                "  \"qk_rope_head_dim\": %u,\n"
                "  \"v_head_dim\": %u,\n"
                "  \"mla_sparse_topk_blocks\": %u",
                m->mla_kv_lora_rank, m->mla_qk_nope_dim, m->mla_qk_rope_dim,
                m->mla_v_head_dim, m->mla_sparse_topk_blocks);
    }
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

    /* 2. Collect tensors into `model.safetensors` */
    size_t max_e = 3u + (size_t)m->n_layers * (20u + (size_t)m->n_routed_experts * 3u);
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
        snprintf(nm, sizeof(nm), "model.layers.%u.input_layernorm.weight", l);          ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->rms_att, m->hidden_dim);
        snprintf(nm, sizeof(nm), "model.layers.%u.post_attention_layernorm.weight", l); ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->rms_ffn, m->hidden_dim);
        snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj.weight", l);         ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->wo, m->hidden_dim, m->hidden_dim, dt);

        if (is_mla) {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->mla_w_q, m->n_heads * q_hd, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_layernorm.weight", l);
            ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->mla_kv_norm, m->mla_kv_lora_rank);

            size_t kva_elems = (size_t)(m->mla_kv_lora_rank + m->mla_qk_rope_dim) * m->hidden_dim;
            float *kva = (float *)malloc(kva_elems * sizeof(float));
            if (!kva) { ok = 0; break; }
            memcpy(kva, lw->mla_w_dkv, (size_t)m->mla_kv_lora_rank * m->hidden_dim * sizeof(float));
            memcpy(kva + (size_t)m->mla_kv_lora_rank * m->hidden_dim, lw->mla_w_kr, (size_t)m->mla_qk_rope_dim * m->hidden_dim * sizeof(float));
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_proj_with_mqa.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, kva, m->mla_kv_lora_rank + m->mla_qk_rope_dim, m->hidden_dim, dt);
            free(kva);

            uint32_t hd_tot = m->mla_qk_nope_dim + m->mla_v_head_dim;
            float *kvb = (float *)malloc((size_t)m->n_heads * hd_tot * m->mla_kv_lora_rank * sizeof(float));
            if (!kvb) { ok = 0; break; }
            for (uint32_t h = 0u; h < m->n_heads; ++h) {
                float *dst = kvb + (size_t)h * hd_tot * m->mla_kv_lora_rank;
                memcpy(dst, lw->mla_w_uk + (size_t)h * m->mla_qk_nope_dim * m->mla_kv_lora_rank,
                       (size_t)m->mla_qk_nope_dim * m->mla_kv_lora_rank * sizeof(float));
                memcpy(dst + (size_t)m->mla_qk_nope_dim * m->mla_kv_lora_rank,
                       lw->mla_w_uv + (size_t)h * m->mla_v_head_dim * m->mla_kv_lora_rank,
                       (size_t)m->mla_v_head_dim * m->mla_kv_lora_rank * sizeof(float));
            }
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_b_proj.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, kvb, m->n_heads * hd_tot, m->mla_kv_lora_rank, dt);
            free(kvb);
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj.weight", l); ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->wq, m->hidden_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_proj.weight", l); ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->wk, m->kv_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.v_proj.weight", l); ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->wv, m->kv_dim, m->hidden_dim, dt);
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_norm.weight", l); ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->q_norm, m->head_dim);
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_norm.weight", l); ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->k_norm, m->head_dim);
            }
        }

        if (is_moe) {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.weight", l);
            ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_router, m->n_routed_experts, m->hidden_dim, KONT_DTYPE_F32);
            if (lw->moe_router_bias) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
                ok = ok && kont_st_wr_push_vec_f32(entries, &ne, nm, lw->moe_router_bias, m->n_routed_experts);
            }
            for (uint32_t e = 0u; ok && e < m->n_routed_experts; ++e) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.gate_proj.weight", l, e);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_w_gate + (size_t)e * m->moe_ffn_dim * m->hidden_dim, m->moe_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.up_proj.weight", l, e);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_w_up   + (size_t)e * m->moe_ffn_dim * m->hidden_dim, m->moe_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.down_proj.weight", l, e);
                ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->moe_w_down + (size_t)e * m->hidden_dim  * m->moe_ffn_dim, m->hidden_dim, m->moe_ffn_dim, dt);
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
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate_proj.weight", l); ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->w_gate, m->ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.up_proj.weight", l);   ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->w_up,   m->ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.down_proj.weight", l); ok = ok && kont_st_wr_push_mat(entries, &ne, nm, lw->w_down, m->hidden_dim, m->ffn_dim, dt);
        }
    }

    return kont_st_wr_flush_and_free(out_dir, entries, ne, ok);
}

/* =========================================================================
 * 3. Safetensors == GGUF Format-Invariant 0-ULP Verifier (CPU & Metal)
 * ========================================================================= */

static int verify_st_vs_gguf_exact(const char *backend_name, int is_mla,
                                   kont_dtype_t dt, uint32_t salt) {
    kont_model_t *m_src = is_mla
        ? kont_model_create_mla_moe(2u, 256u, 4u, 256u, 64u, 32u, 8u, 2u, 256u, 256u, 256u, 8u, 8100ULL + salt)
        : kont_model_create_gqa_moe(2u, 256u, 4u, 2u, 1u, 8u, 2u, 256u, 256u, 256u, 8u, 8200ULL + salt);
    if (!m_src) return 0;
    if (kont_model_set_moe_routing_kind(m_src, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS) != 0 ||
        (is_mla && kont_model_set_mla_sparse_topk_blocks(m_src, 3u) != 0)) {
        kont_model_destroy(m_src);
        return 0;
    }

    char st_dir[256], g_path[256], st_cfg[300], st_bin[300];
    snprintf(st_dir, sizeof(st_dir), "/tmp/kont-st-mla-moe-%ld-%d-%u", (long)getpid(), is_mla, salt);
    snprintf(g_path, sizeof(g_path), "/tmp/kont-st-ref-%ld-%d-%u.gguf", (long)getpid(), is_mla, salt);
    snprintf(st_cfg, sizeof(st_cfg), "%s/config.json", st_dir);
    snprintf(st_bin, sizeof(st_bin), "%s/model.safetensors", st_dir);

    kont_dtype_t save_st_dt = kont_st_dtype_to_str(dt) ? dt : KONT_DTYPE_F32;
    int saved = kont_model_save_safetensors_dir(m_src, st_dir, (int32_t)save_st_dt) &&
                kont_model_save_gguf(m_src, g_path, (int32_t)dt);
    kont_model_destroy(m_src);
    if (!saved) { unlink(st_cfg); unlink(st_bin); rmdir(st_dir); unlink(g_path); return 0; }

    kont_model_t *m_st   = kont_model_load(st_dir, "safetensors", kont_dtype_name(dt), 8u);
    kont_model_t *m_gguf = kont_model_load(g_path, "gguf", "auto", 8u);
    unlink(st_cfg); unlink(st_bin); rmdir(st_dir); unlink(g_path);
    if (!m_st || !m_gguf) { kont_model_destroy(m_st); kont_model_destroy(m_gguf); return 0; }

    int ok = (kont_model_set_kv_dtype(m_st, (int32_t)KONT_DTYPE_Q8_0) == 0 &&
              kont_model_set_kv_dtype(m_gguf, (int32_t)KONT_DTYPE_Q8_0) == 0);
    if (ok) {
        const uint32_t prefill_n = is_mla ? 28u : 12u;
        kont_arena_t *a = kont_arena_create(128u, kont_model_kv_block_bytes(m_st));
        kont_engine_t *e_st = a ? kont_engine_create(backend_name, m_st,   a, 4u, 64u) : NULL;
        kont_engine_t *e_gg = a ? kont_engine_create(backend_name, m_gguf, a, 1u, 64u) : NULL;
        kont_batch_ctx_t *bc = kont_batch_ctx_create(m_st, 4u, 64u);
        kont_seq_t *s_st = a ? kont_seq_create(a, 8u) : NULL;
        kont_seq_t *s_gg = a ? kont_seq_create(a, 8u) : NULL;
        if (!a || !e_st || !e_gg || !bc || !s_st || !s_gg) {
            ok = 0;
        } else {
            for (uint32_t p = 0u; ok && p < prefill_n; ++p) {
                int32_t tok = (int32_t)((p * 17u + 5u + salt) % 256u);
                int32_t lg  = (p + 1u == prefill_n) ? 1 : 0;
                kont_batch_reset(bc); kont_batch_push(bc, s_st, p, tok, NULL);
                if (kont_engine_batch_exec(e_st, bc, 1, lg) != 1) { ok = 0; break; }
                kont_batch_reset(bc); kont_batch_push(bc, s_gg, p, tok, NULL);
                if (kont_engine_batch_exec(e_gg, bc, 1, lg) != 1) { ok = 0; break; }
            }
            if (ok) {
                const float *l_st = kont_engine_batch_logits_ptr(e_st, 0u);
                const float *l_gg = kont_engine_batch_logits_ptr(e_gg, 0u);
                if (!l_st || !l_gg || memcmp(l_st, l_gg, (size_t)m_st->vocab_size * sizeof(float)) != 0) {
                    ok = 0;
                }
            }
        }
        if (s_st) (void)kont_seq_release_all(s_st);
        if (s_gg) (void)kont_seq_release_all(s_gg);
        if (bc) kont_batch_ctx_destroy(bc);
        if (e_st) kont_engine_destroy(e_st);
        if (e_gg) kont_engine_destroy(e_gg);
        if (a) {
            if (kont_arena_live_blocks(a) != 0u) ok = 0;
            kont_arena_destroy(a);
        }
    }
    kont_model_destroy(m_st);
    kont_model_destroy(m_gguf);
    return ok;
}

int32_t kont_verify_mla_moe_safetensors_0ulp(const char *backend_name) {
    if (!backend_name) return 0;
    static const kont_dtype_t dtypes[] = {
        KONT_DTYPE_F32, KONT_DTYPE_F16, KONT_DTYPE_BF16, KONT_DTYPE_FP8_E4M3,
        KONT_DTYPE_Q8_0, KONT_DTYPE_Q4_0, KONT_DTYPE_Q4_K_M, KONT_DTYPE_Q6_K
    };
    const size_t nd = sizeof(dtypes) / sizeof(dtypes[0]);
    for (size_t i = 0u; i < nd; ++i) {
        if (!verify_st_vs_gguf_exact(backend_name, 1, dtypes[i], (uint32_t)(i * 2u + 1u))) return 0;
        if (!verify_st_vs_gguf_exact(backend_name, 0, dtypes[i], (uint32_t)(i * 2u + 2u))) return 0;
    }
    return 1;
}
