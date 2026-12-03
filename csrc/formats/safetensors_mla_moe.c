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
 * ========================================================================= */

kont_model_t *kont_load_hf_dir_mla_moe(const char *model_dir, kont_dtype_t target_dtype,
                                       uint32_t tokens_per_block) {
    if (!model_dir || tokens_per_block == 0u) return NULL;
    char *cfg = kont_st_read_config_json(model_dir);
    if (!cfg) return NULL;

    uint32_t n_layers = 0u, H = 0u, n_heads = 0u, n_kv_heads = 0u, ffn_dim = 0u, vocab = 0u;
    uint32_t tie_emb = 0u, rope_neox = 1u;
    float rms_eps = 1e-6f, rope_theta = 10000.0f;
    uint32_t r_kv = 0u, d_nope = 0u, d_rope = 0u, d_v = 0u, sparse_topk = 0u;
    uint32_t n_exp = 0u, k_tok = 0u, moe_ffn = 0u, sh_ffn = 0u, n_sh = 0u, routing_kind = 0u;
    char sfunc[32] = "";

    int ok = kont_st_json_get_u32(cfg, "num_hidden_layers", &n_layers) &&
             kont_st_json_get_u32(cfg, "hidden_size", &H) &&
             kont_st_json_get_u32(cfg, "num_attention_heads", &n_heads) &&
             kont_st_json_get_u32(cfg, "vocab_size", &vocab);
    if (!kont_st_json_get_u32(cfg, "num_key_value_heads", &n_kv_heads)) n_kv_heads = n_heads;
    (void)kont_st_json_get_u32(cfg, "intermediate_size", &ffn_dim);
    (void)kont_st_json_get_f32(cfg, "rms_norm_eps", &rms_eps);
    (void)kont_st_json_get_f32(cfg, "rope_theta", &rope_theta);
    (void)kont_st_json_get_bool(cfg, "tie_word_embeddings", &tie_emb);
    (void)kont_st_json_get_bool(cfg, "rope_neox", &rope_neox);

    (void)kont_st_json_get_u32(cfg, "kv_lora_rank", &r_kv);
    (void)kont_st_json_get_u32(cfg, "qk_nope_head_dim", &d_nope);
    (void)kont_st_json_get_u32(cfg, "qk_rope_head_dim", &d_rope);
    (void)kont_st_json_get_u32(cfg, "v_head_dim", &d_v);
    (void)kont_st_json_get_u32(cfg, "mla_sparse_topk_blocks", &sparse_topk);

    if (!kont_st_json_get_u32(cfg, "n_routed_experts", &n_exp)) {
        if (!kont_st_json_get_u32(cfg, "num_experts", &n_exp)) {
            (void)kont_st_json_get_u32(cfg, "num_local_experts", &n_exp);
        }
    }
    (void)kont_st_json_get_u32(cfg, "num_experts_per_tok", &k_tok);
    (void)kont_st_json_get_u32(cfg, "moe_intermediate_size", &moe_ffn);
    if (!kont_st_json_get_u32(cfg, "shared_intermediate_size", &sh_ffn)) {
        if (kont_st_json_get_u32(cfg, "n_shared_experts", &n_sh) && n_sh > 0u) sh_ffn = n_sh * moe_ffn;
    }
    if (kont_st_json_get_str(cfg, "scoring_func", sfunc, sizeof(sfunc))) {
        if (strcmp(sfunc, "sigmoid") == 0) routing_kind = (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS;
        else if (strcmp(sfunc, "softmax") == 0) routing_kind = (uint32_t)KONT_MOE_ROUTE_SOFTMAX;
        else ok = 0;
    }
    uint32_t fp8_br = 0u, fp8_bc = 0u;
    kont_st_parse_fp8_block_size(cfg, &fp8_br, &fp8_bc);
    free(cfg);

    const int is_mla = (r_kv > 0u);
    const int is_moe = (n_exp > 0u);
    if (!ok || sparse_topk == 1u) return NULL;
    if (is_mla && (d_nope == 0u || d_rope == 0u || (d_rope & 1u) != 0u)) return NULL;
    if (is_moe && (k_tok == 0u || k_tok > n_exp || moe_ffn == 0u)) return NULL;
    if (ffn_dim == 0u && is_moe) ffn_dim = moe_ffn;
    if (d_v == 0u && is_mla && n_heads > 0u) d_v = H / n_heads;

    kont_hf_shards_t hs;
    if (!kont_hf_shards_open(&hs, model_dir)) return NULL;

    kont_dtype_t dt = target_dtype;
    if ((uint32_t)dt >= (uint32_t)KONT_DTYPE_COUNT) { kont_hf_shards_close(&hs); return NULL; }

    kont_model_t *m = kont_alloc_empty_model(n_layers, H, n_heads, n_kv_heads, ffn_dim, vocab, tokens_per_block);
    if (!m) { kont_hf_shards_close(&hs); return NULL; }
    m->weight_dtype = (uint32_t)dt;
    m->rms_eps = rms_eps;
    m->rope_theta = rope_theta;
    m->rope_neox = rope_neox;
    m->tie_word_embeddings = tie_emb;
    kont_parse_hf_arch_name(model_dir, m->arch_name, sizeof(m->arch_name));
    kont_parse_hf_model_name(model_dir, m->arch_name, m->n_layers, m->hidden_dim,
                             m->model_name, sizeof(m->model_name));

    if (is_mla) {
        m->state_kind             = (uint32_t)KONT_STATE_MLA_LATENT;
        m->mla_kv_lora_rank       = r_kv;
        m->mla_qk_nope_dim        = d_nope;
        m->mla_qk_rope_dim        = d_rope;
        m->mla_v_head_dim         = d_v;
        m->mla_latent_dim         = r_kv + d_rope;
        m->mla_sparse_topk_blocks = sparse_topk;
    }
    if (is_moe) {
        m->n_routed_experts   = n_exp;
        m->n_experts_per_tok  = k_tok;
        m->moe_ffn_dim        = moe_ffn;
        m->shared_ffn_dim     = sh_ffn;
        m->moe_norm_topk_prob = 1u;
        m->moe_routing_kind   = routing_kind;
    }

    m->rms_final = kont_alloc_aligned_f32(H);
    ok = (m->rms_final != NULL &&
          kont_st_load_matrix_wt(&hs, "model.embed_tokens.weight", &m->wt_tok_embed, vocab, H, dt) &&
          kont_st_load_vec_f32(&hs, "model.norm.weight", m->rms_final, H));
    if (ok) {
        uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
        if (kont_hf_shards_find(&hs, "lm_head.weight", &sh, dstr, &s0, &s1)) {
            ok = kont_st_load_matrix_wt(&hs, "lm_head.weight", &m->wt_lm_head, vocab, H, dt);
            m->tie_word_embeddings = 0u;
        } else {
            m->wt_lm_head = m->wt_tok_embed;
            m->wt_lm_head.owned = 0u;
            m->tie_word_embeddings = 1u;
        }
    }

    const uint32_t q_hd = d_nope + d_rope;
    char tname[160];
    for (uint32_t l = 0u; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        lw->rms_att = kont_alloc_aligned_f32(H);
        lw->rms_ffn = kont_alloc_aligned_f32(H);
        if (!lw->rms_att || !lw->rms_ffn) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "model.layers.%u.input_layernorm.weight", l);
        if (!kont_st_load_vec_f32(&hs, tname, lw->rms_att, H)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "model.layers.%u.post_attention_layernorm.weight", l);
        if (!kont_st_load_vec_f32(&hs, tname, lw->rms_ffn, H)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.o_proj.weight", l);
        if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_o, H, H, dt)) { ok = 0; break; }

        if (is_mla) {
            lw->mla_kv_norm = kont_alloc_aligned_f32(r_kv);
            if (!lw->mla_kv_norm) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight", l);
            if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_mla_q, n_heads * q_hd, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_a_layernorm.weight", l);
            if (!kont_st_load_vec_f32(&hs, tname, lw->mla_kv_norm, r_kv)) { ok = 0; break; }

            /* Merged `kv_a_proj_with_mqa` ([r_kv + d_rope, H]) OR split `kv_a_proj` + `k_rope_proj` */
            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_a_proj_with_mqa.weight", l);
            if (kont_hf_shards_find(&hs, tname, &sh, dstr, &s0, &s1)) {
                kont_dtype_t sdt = KONT_DTYPE_F32;
                uint32_t kva_rows = 0u;
                uint64_t rkv_bytes = 0ULL, rope_bytes = 0ULL;
                size_t row_b = 0u;
                if (!kont_st_dtype_str_to_kont(dstr, &sdt) ||
                    !kont_add_u32_checked(r_kv, d_rope, &kva_rows)) { ok = 0; break; }
                row_b = kont_dtype_matrix_bytes(sdt, 1u, H);
                if (!kont_st_validate_tensor_span(s0, s1, hs.shards[sh].data_size, (size_t)kva_rows, row_b) ||
                    !kont_mul_u64_checked((uint64_t)r_kv, (uint64_t)row_b, &rkv_bytes) ||
                    !kont_mul_u64_checked((uint64_t)d_rope, (uint64_t)row_b, &rope_bytes)) {
                    ok = 0; break;
                }
                const uint8_t *base = hs.shards[sh].data_base + s0;
                if (!kont_st_load_raw_slice_into_wt(&lw->wt_mla_dkv, base, (size_t)rkv_bytes, sdt, r_kv, H, dt) ||
                    !kont_st_load_raw_slice_into_wt(&lw->wt_mla_kr, base + (size_t)rkv_bytes, (size_t)rope_bytes, sdt, d_rope, H, dt)) {
                    ok = 0; break;
                }
            } else {
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_a_proj.weight", l);
                if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_mla_dkv, r_kv, H, dt)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_rope_proj.weight", l);
                if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_mla_kr, d_rope, H, dt)) { ok = 0; break; }
            }

            /* Merged `kv_b_proj` ([n_heads * (d_nope + d_v), r_kv]) OR split `k_b_proj` + `v_b_proj` */
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_b_proj.weight", l);
            if (kont_hf_shards_find(&hs, tname, &sh, dstr, &s0, &s1)) {
                kont_dtype_t sdt = KONT_DTYPE_F32;
                uint32_t hd_tot = 0u, tot_rows = 0u, uk_rows = 0u, uv_rows = 0u;
                uint64_t uk_bytes = 0ULL, uv_bytes = 0ULL;
                if (!kont_st_dtype_str_to_kont(dstr, &sdt) ||
                    !kont_add_u32_checked(d_nope, d_v, &hd_tot) ||
                    !kont_mul_u32_checked(n_heads, hd_tot, &tot_rows) ||
                    !kont_mul_u32_checked(n_heads, d_nope, &uk_rows) ||
                    !kont_mul_u32_checked(n_heads, d_v, &uv_rows)) { ok = 0; break; }
                size_t row_b = kont_dtype_matrix_bytes(sdt, 1u, r_kv);
                if (!kont_st_validate_tensor_span(s0, s1, hs.shards[sh].data_size, (size_t)tot_rows, row_b) ||
                    !kont_mul_u64_checked((uint64_t)uk_rows, (uint64_t)row_b, &uk_bytes) ||
                    !kont_mul_u64_checked((uint64_t)uv_rows, (uint64_t)row_b, &uv_bytes) ||
                    uk_bytes > (uint64_t)SIZE_MAX || uv_bytes > (uint64_t)SIZE_MAX) {
                    ok = 0; break;
                }
                const uint8_t *base = hs.shards[sh].data_base + s0;
                uint8_t *raw_uk = (uint8_t *)malloc((size_t)uk_bytes);
                uint8_t *raw_uv = (uint8_t *)malloc((size_t)uv_bytes);
                if (!raw_uk || !raw_uv) { free(raw_uk); free(raw_uv); ok = 0; break; }
                for (uint32_t h = 0u; h < n_heads; ++h) {
                    const uint8_t *hsrc = base + (size_t)h * hd_tot * row_b;
                    memcpy(raw_uk + (size_t)h * d_nope * row_b, hsrc, (size_t)d_nope * row_b);
                    memcpy(raw_uv + (size_t)h * d_v    * row_b, hsrc + (size_t)d_nope * row_b, (size_t)d_v * row_b);
                }
                int sp_ok = kont_st_load_raw_slice_into_wt(&lw->wt_mla_uk, raw_uk, (size_t)uk_bytes, sdt, uk_rows, r_kv, dt) &&
                            kont_st_load_raw_slice_into_wt(&lw->wt_mla_uv, raw_uv, (size_t)uv_bytes, sdt, uv_rows, r_kv, dt);
                free(raw_uk);
                free(raw_uv);
                if (!sp_ok) { ok = 0; break; }
            } else {
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_b_proj.weight", l);
                if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_mla_uk, n_heads * d_nope, r_kv, dt)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_b_proj.weight", l);
                if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_mla_uv, n_heads * d_v, r_kv, dt)) { ok = 0; break; }
            }
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight", l);
            if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_q, H, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.weight", l);
            if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_k, m->kv_dim, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.weight", l);
            if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_v, m->kv_dim, H, dt)) { ok = 0; break; }

            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_norm.weight", l);
            if (kont_hf_shards_find(&hs, tname, &sh, dstr, &s0, &s1)) {
                m->has_qk_norm = 1u;
                lw->q_norm = kont_alloc_aligned_f32(m->head_dim);
                lw->k_norm = kont_alloc_aligned_f32(m->head_dim);
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_norm.weight", l);
                int qok = lw->q_norm && kont_st_load_vec_f32(&hs, tname, lw->q_norm, m->head_dim);
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_norm.weight", l);
                int kok = lw->k_norm && kont_st_load_vec_f32(&hs, tname, lw->k_norm, m->head_dim);
                if (!qok || !kok) { ok = 0; break; }
            }
        }

        if (is_moe) {
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate.weight", l);
            if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_moe_router, n_exp, H, KONT_DTYPE_F32)) { ok = 0; break; }
            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
            if (kont_hf_shards_find(&hs, tname, &sh, dstr, &s0, &s1)) {
                lw->moe_router_bias = kont_alloc_aligned_f32(n_exp);
                if (!lw->moe_router_bias || !kont_st_load_vec_f32(&hs, tname, lw->moe_router_bias, n_exp)) { ok = 0; break; }
            }
            if (!kont_st_load_moe_expert_wt(&hs, l, "gate", &lw->wt_moe_gate, n_exp, moe_ffn, H, dt) ||
                !kont_st_load_moe_expert_wt(&hs, l, "up",   &lw->wt_moe_up,   n_exp, moe_ffn, H, dt) ||
                !kont_st_load_moe_expert_wt(&hs, l, "down", &lw->wt_moe_down, n_exp, H, moe_ffn, dt)) {
                ok = 0; break;
            }
            if (sh_ffn > 0u) {
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.gate_proj.weight", l);
                if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_moe_sh_gate, sh_ffn, H, dt)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.up_proj.weight", l);
                if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_moe_sh_up,   sh_ffn, H, dt)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.down_proj.weight", l);
                if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_moe_sh_down, H, sh_ffn, dt)) { ok = 0; break; }
            }
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate_proj.weight", l);
            if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_gate, ffn_dim, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.up_proj.weight", l);
            if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_up, ffn_dim, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.down_proj.weight", l);
            if (!kont_st_load_matrix_wt(&hs, tname, &lw->wt_down, H, ffn_dim, dt)) { ok = 0; break; }
        }
    }

    m->fp8_block_r = fp8_br;
    m->fp8_block_c = fp8_bc;
    if (ok && dt == KONT_DTYPE_FP8_E4M3 && fp8_br > 0u && fp8_bc > 0u) {
        ok = kont_st_attach_model_fp8_scales(&hs, m, fp8_br, fp8_bc);
    }

    kont_hf_shards_close(&hs);
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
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
