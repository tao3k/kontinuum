/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0031: Frontier OCP Microscaling MXFP4 (`E2M1` + `UE8M0`, 32 elems / 17B)
 * Native Safetensors (`*.blocks` + `*.scales`) Loader, Exporter & Cross-Backend
 * 0-ULP Oracle across Dense GQA+QK-Norm, MLA/DSA+MoE, and Hybrid DeltaNet SSM.
 */

#include "kont_abi.h"
#include "kont_internal.h"

#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* =========================================================================
 * 1. Exact Bijection: HuggingFace Interleaved (`blocks`, `scales`) <->
 *    Canonical GGML Split-Half 17-Byte `block_mxfp4` (Lean Theorem 141)
 * ========================================================================= */

int kont_mxfp4_repack_hf_to_canonical(const uint8_t *blocks, const uint8_t *scales,
                                      uint32_t rows, uint32_t cols, uint8_t *dst) {
    if (!blocks || !scales || !dst || rows == 0u || cols == 0u || (cols & 31u) != 0u) return 0;
    const uint32_t nb = cols >> 5u;
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            const size_t bidx = (size_t)r * nb + b;
            const uint8_t *src16 = blocks + bidx * 16u;
            uint8_t *out17 = dst + bidx * 17u;
            uint8_t nib[32];
            for (uint32_t i = 0u; i < 16u; ++i) {
                uint8_t byte = src16[i];
                nib[2u * i]      = (uint8_t)(byte & 0xFu);
                nib[2u * i + 1u] = (uint8_t)(byte >> 4u);
            }
            out17[0] = scales[bidx];
            for (uint32_t j = 0u; j < 16u; ++j) {
                out17[1u + j] = (uint8_t)((nib[j] & 0xFu) | ((nib[j + 16u] & 0xFu) << 4u));
            }
        }
    }
    return 1;
}

int kont_mxfp4_unpack_canonical_to_hf(const uint8_t *src, uint32_t rows, uint32_t cols,
                                      uint8_t *blocks_out, uint8_t *scales_out) {
    if (!src || !blocks_out || !scales_out || rows == 0u || cols == 0u || (cols & 31u) != 0u) return 0;
    const uint32_t nb = cols >> 5u;
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            const size_t bidx = (size_t)r * nb + b;
            const uint8_t *in17 = src + bidx * 17u;
            uint8_t nib[32];
            scales_out[bidx] = in17[0];
            for (uint32_t j = 0u; j < 16u; ++j) {
                uint8_t byte = in17[1u + j];
                nib[j]       = (uint8_t)(byte & 0xFu);
                nib[j + 16u] = (uint8_t)(byte >> 4u);
            }
            uint8_t *dst16 = blocks_out + bidx * 16u;
            for (uint32_t i = 0u; i < 16u; ++i) {
                dst16[i] = (uint8_t)((nib[2u * i] & 0xFu) | ((nib[2u * i + 1u] & 0xFu) << 4u));
            }
        }
    }
    return 1;
}

/* =========================================================================
 * 2. JSON Config Scanner & Native OCP MXFP4 Detection (Zero Model Presets)
 * ========================================================================= */

static char *mxfp4_read_file_text(const char *path) {
    FILE *fp = fopen(path, "rb");
    if (!fp) return NULL;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
    long sz = ftell(fp);
    if (sz <= 0 || sz > (16L * 1024L * 1024L)) { fclose(fp); return NULL; }
    rewind(fp);
    char *buf = (char *)malloc((size_t)sz + 1u);
    if (!buf) { fclose(fp); return NULL; }
    if (fread(buf, 1u, (size_t)sz, fp) != (size_t)sz) { free(buf); fclose(fp); return NULL; }
    buf[sz] = '\0';
    fclose(fp);
    return buf;
}

static const char *mxfp4_json_find_key(const char *json, const char *key) {
    if (!json || !key) return NULL;
    char pat[128];
    snprintf(pat, sizeof(pat), "\"%s\"", key);
    const char *p = json;
    size_t plen = strlen(pat);
    while ((p = strstr(p, pat)) != NULL) {
        const char *q = p + plen;
        while (*q && isspace((unsigned char)*q)) ++q;
        if (*q == ':') {
            ++q;
            while (*q && isspace((unsigned char)*q)) ++q;
            return q;
        }
        p += plen;
    }
    return NULL;
}

static int mxfp4_json_u32(const char *json, const char *key, uint32_t *out) {
    const char *v = mxfp4_json_find_key(json, key);
    if (!v || !isdigit((unsigned char)*v)) return 0;
    *out = (uint32_t)strtoul(v, NULL, 10);
    return 1;
}

static int mxfp4_json_f32(const char *json, const char *key, float *out) {
    const char *v = mxfp4_json_find_key(json, key);
    if (!v) return 0;
    char *end = NULL;
    float fv = strtof(v, &end);
    if (end == v) return 0;
    *out = fv;
    return 1;
}

static int mxfp4_json_bool(const char *json, const char *key, uint32_t *out) {
    const char *v = mxfp4_json_find_key(json, key);
    if (!v) return 0;
    if (strncmp(v, "true", 4u) == 0)  { *out = 1u; return 1; }
    if (strncmp(v, "false", 5u) == 0) { *out = 0u; return 1; }
    return 0;
}

static int mxfp4_json_str(const char *json, const char *key, char *out, size_t cap) {
    const char *v = mxfp4_json_find_key(json, key);
    if (!v || *v != '"' || !out || cap == 0u) return 0;
    ++v;
    size_t n = 0u;
    while (*v && *v != '"' && n + 1u < cap) out[n++] = *v++;
    out[n] = '\0';
    return (*v == '"') ? 1 : 0;
}

int kont_hf_dir_is_mxfp4(const char *model_dir) {
    if (!model_dir || model_dir[0] == '\0') return 0;
    char cfg_path[1024];
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", model_dir);
    char *cfg = mxfp4_read_file_text(cfg_path);
    if (!cfg) return 0;
    const char *qc = mxfp4_json_find_key(cfg, "quantization_config");
    char method[64] = {0};
    int ok = (qc != NULL && mxfp4_json_str(qc, "quant_method", method, sizeof(method)) &&
              strcmp(method, "mxfp4") == 0);
    free(cfg);
    return ok ? 1 : 0;
}

/* =========================================================================
 * 3. Native OCP MXFP4 Paired (`*.blocks` + `*.scales`) Loader
 * ========================================================================= */

static int mxfp4_load_vec_f32(const kont_hf_shards_t *hs, const char *tname,
                              float **dst_out, uint32_t count) {
    uint32_t sh = 0u;
    char dt[16] = {0};
    size_t s0 = 0u, s1 = 0u;
    if (!kont_hf_shards_find(hs, tname, &sh, dt, &s0, &s1)) return 0;
    float *buf = kont_alloc_aligned_f32(count);
    if (!buf) return 0;
    if (!kont_load_tensor_f32_from_mmap(buf, count, hs->shards[sh].data_base,
                                        hs->shards[sh].data_size, dt, s0, s1)) {
        free(buf);
        return 0;
    }
    *dst_out = buf;
    return 1;
}

static int mxfp4_load_mat_wt(const kont_hf_shards_t *hs, const char *prefix,
                             kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols) {
    char nb[256], ns[256], nw[256];
    snprintf(nb, sizeof(nb), "%s.blocks", prefix);
    snprintf(ns, sizeof(ns), "%s.scales", prefix);
    uint32_t shb = 0u, shs = 0u;
    char dtb[16] = {0}, dts[16] = {0};
    size_t b0 = 0u, b1 = 0u, s0 = 0u, s1 = 0u;

    if ((cols & 31u) == 0u &&
        kont_hf_shards_find(hs, nb, &shb, dtb, &b0, &b1) &&
        kont_hf_shards_find(hs, ns, &shs, dts, &s0, &s1) &&
        strcmp(dtb, "U8") == 0 && strcmp(dts, "U8") == 0) {
        size_t exp_b = (size_t)rows * (size_t)(cols >> 1u);
        size_t exp_s = (size_t)rows * (size_t)(cols >> 5u);
        if ((b1 - b0) != exp_b || (s1 - s0) != exp_s) return 0;
        size_t out_bytes = kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4, rows, cols);
        uint8_t *dst = kont_alloc_aligned_u8(out_bytes);
        if (!dst) return 0;
        if (!kont_mxfp4_repack_hf_to_canonical(hs->shards[shb].data_base + b0,
                                          hs->shards[shs].data_base + s0,
                                          rows, cols, dst)) {
            free(dst);
            return 0;
        }
        wt->data = dst; wt->byte_len = out_bytes;
        wt->rows = rows; wt->cols = cols;
        wt->dtype = KONT_DTYPE_MXFP4; wt->owned = 1u;
        return 1;
    }

    /* Fallback to high-precision `prefix.weight` (F32/F16/BF16) for norms/routers/embeddings. */
    snprintf(nw, sizeof(nw), "%s.weight", prefix);
    uint32_t shw = 0u;
    char dtw[16] = {0};
    size_t w0 = 0u, w1 = 0u;
    if (!kont_hf_shards_find(hs, nw, &shw, dtw, &w0, &w1)) return 0;
    size_t count = (size_t)rows * cols;
    float *buf = kont_alloc_aligned_f32(count);
    if (!buf) return 0;
    if (!kont_load_tensor_f32_from_mmap(buf, count, hs->shards[shw].data_base,
                                        hs->shards[shw].data_size, dtw, w0, w1)) {
        free(buf);
        return 0;
    }
    wt->data = (uint8_t *)buf; wt->byte_len = count * sizeof(float);
    wt->rows = rows; wt->cols = cols;
    wt->dtype = KONT_DTYPE_F32; wt->owned = 1u;
    return 1;
}

static int mxfp4_load_moe_mat_wt(const kont_hf_shards_t *hs, uint32_t layer, const char *proj,
                                 kont_weight_tensor_t *wt, uint32_t E, uint32_t exp_rows, uint32_t cols) {
    char pfx[256];
    snprintf(pfx, sizeof(pfx), "model.layers.%u.mlp.experts.%s", layer, proj);
    if (mxfp4_load_mat_wt(hs, pfx, wt, E * exp_rows, cols)) return 1;

    /* Per-expert paired `experts.e.PROJ.blocks` + `.scales`. */
    if ((cols & 31u) != 0u) return 0;
    size_t per_exp_bytes = kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4, exp_rows, cols);
    size_t total_bytes   = (size_t)E * per_exp_bytes;
    uint8_t *dst = kont_alloc_aligned_u8(total_bytes);
    if (!dst) return 0;
    for (uint32_t e = 0u; e < E; ++e) {
        char nb[256], ns[256];
        snprintf(nb, sizeof(nb), "model.layers.%u.mlp.experts.%u.%s.blocks", layer, e, proj);
        snprintf(ns, sizeof(ns), "model.layers.%u.mlp.experts.%u.%s.scales", layer, e, proj);
        uint32_t shb = 0u, shs = 0u;
        char dtb[16] = {0}, dts[16] = {0};
        size_t b0 = 0u, b1 = 0u, s0 = 0u, s1 = 0u;
        if (!kont_hf_shards_find(hs, nb, &shb, dtb, &b0, &b1) ||
            !kont_hf_shards_find(hs, ns, &shs, dts, &s0, &s1) ||
            strcmp(dtb, "U8") != 0 || strcmp(dts, "U8") != 0 ||
            (b1 - b0) != (size_t)exp_rows * (size_t)(cols >> 1u) ||
            (s1 - s0) != (size_t)exp_rows * (size_t)(cols >> 5u) ||
            !kont_mxfp4_repack_hf_to_canonical(hs->shards[shb].data_base + b0,
                                          hs->shards[shs].data_base + s0,
                                          exp_rows, cols, dst + (size_t)e * per_exp_bytes)) {
            free(dst);
            return 0;
        }
    }
    wt->data = dst; wt->byte_len = total_bytes;
    wt->rows = E * exp_rows; wt->cols = cols;
    wt->dtype = KONT_DTYPE_MXFP4; wt->owned = 1u;
    return 1;
}

static int mxfp4_parse_layer_types(const char *cfg, uint32_t n_layers, uint8_t *kinds) {
    const char *v = mxfp4_json_find_key(cfg, "layer_types");
    if (!v || *v != '[') return 0;
    ++v;
    uint32_t idx = 0u;
    while (*v && *v != ']' && idx < n_layers) {
        while (*v && (isspace((unsigned char)*v) || *v == ',')) ++v;
        if (*v != '"') break;
        ++v;
        const char *st = v;
        while (*v && *v != '"') ++v;
        size_t len = (size_t)(v - st);
        if (*v == '"') ++v;
        kinds[idx++] = (len == 16u && strncmp(st, "linear_attention", 16u) == 0)
                     ? (uint8_t)KONT_LAYER_DELTANET_SSM
                     : (uint8_t)KONT_LAYER_ATTN_GQA;
    }
    return (idx == n_layers) ? 1 : 0;
}

kont_model_t *kont_load_hf_dir_mxfp4(const char *model_dir, uint32_t tokens_per_block) {
    if (!model_dir || tokens_per_block == 0u) return NULL;
    char cfg_path[1024];
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", model_dir);
    char *cfg = mxfp4_read_file_text(cfg_path);
    if (!cfg) return NULL;

    uint32_t n_layers = 0u, H = 0u, n_heads = 0u, n_kv_heads = 0u, ffn_dim = 0u, vocab = 0u;
    uint32_t tie_emb = 0u, head_dim = 0u, rope_neox = 1u;
    uint32_t kv_lora = 0u, qk_nope = 0u, qk_rope = 0u, v_hd = 0u, sparse_topk = 0u;
    uint32_t n_exp = 0u, exp_k = 0u, moe_ffn = 0u, sh_ffn = 0u, n_sh = 0u;
    uint32_t ssm_nh = 0u, ssm_dk = 0u, ssm_dv = 0u, ssm_ck = 0u;
    float rms_eps = 1e-6f, rope_theta = 1000000.0f;

    int cfg_ok = mxfp4_json_u32(cfg, "num_hidden_layers", &n_layers) &&
                 mxfp4_json_u32(cfg, "hidden_size", &H) &&
                 mxfp4_json_u32(cfg, "num_attention_heads", &n_heads) &&
                 mxfp4_json_u32(cfg, "vocab_size", &vocab);
    if (!cfg_ok || n_layers == 0u || H == 0u || n_heads == 0u || vocab == 0u) {
        free(cfg); return NULL;
    }
    if (!mxfp4_json_u32(cfg, "num_key_value_heads", &n_kv_heads)) n_kv_heads = n_heads;
    if (!mxfp4_json_u32(cfg, "intermediate_size", &ffn_dim)) ffn_dim = H * 2u;
    mxfp4_json_u32(cfg, "head_dim", &head_dim);
    mxfp4_json_bool(cfg, "tie_word_embeddings", &tie_emb);
    mxfp4_json_bool(cfg, "rope_neox", &rope_neox);
    mxfp4_json_f32(cfg, "rms_norm_eps", &rms_eps);
    mxfp4_json_f32(cfg, "rope_theta", &rope_theta);

    mxfp4_json_u32(cfg, "kv_lora_rank", &kv_lora);
    mxfp4_json_u32(cfg, "qk_nope_head_dim", &qk_nope);
    mxfp4_json_u32(cfg, "qk_rope_head_dim", &qk_rope);
    mxfp4_json_u32(cfg, "v_head_dim", &v_hd);
    mxfp4_json_u32(cfg, "mla_sparse_topk_blocks", &sparse_topk);

    if (!mxfp4_json_u32(cfg, "num_experts", &n_exp)) mxfp4_json_u32(cfg, "n_routed_experts", &n_exp);
    mxfp4_json_u32(cfg, "num_experts_per_tok", &exp_k);
    mxfp4_json_u32(cfg, "moe_intermediate_size", &moe_ffn);
    if (!mxfp4_json_u32(cfg, "shared_expert_intermediate_size", &sh_ffn)) {
        if (!mxfp4_json_u32(cfg, "shared_intermediate_size", &sh_ffn)) {
            if (mxfp4_json_u32(cfg, "n_shared_experts", &n_sh) && n_sh > 0u) sh_ffn = n_sh * moe_ffn;
        }
    }
    char scoring[32] = {0};
    uint32_t route_kind = (mxfp4_json_str(cfg, "scoring_func", scoring, sizeof(scoring)) &&
                           strcmp(scoring, "sigmoid") == 0)
                        ? (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS
                        : (uint32_t)KONT_MOE_ROUTE_SOFTMAX;

    if (!mxfp4_json_u32(cfg, "linear_num_value_heads", &ssm_nh)) mxfp4_json_u32(cfg, "linear_num_key_heads", &ssm_nh);
    mxfp4_json_u32(cfg, "linear_key_head_dim", &ssm_dk);
    mxfp4_json_u32(cfg, "linear_value_head_dim", &ssm_dv);
    mxfp4_json_u32(cfg, "linear_conv_kernel_dim", &ssm_ck);

    uint8_t *lkinds = (uint8_t *)calloc(n_layers, 1u);
    int has_ssm = (ssm_nh > 0u && ssm_dk > 0u && ssm_dv > 0u && ssm_ck > 0u &&
                   lkinds && mxfp4_parse_layer_types(cfg, n_layers, lkinds));
    int is_mla  = (!has_ssm && kv_lora > 0u && qk_nope > 0u && qk_rope > 0u);
    if (is_mla && v_hd == 0u) v_hd = qk_nope;

    kont_hf_shards_t hs;
    if (!kont_hf_shards_open(&hs, model_dir)) { free(lkinds); free(cfg); return NULL; }

    kont_model_t *m = kont_alloc_empty_model(n_layers, H, n_heads, n_kv_heads,
                                             (n_exp > 0u && moe_ffn > 0u) ? moe_ffn : ffn_dim,
                                             vocab, tokens_per_block);
    if (!m) { kont_hf_shards_close(&hs); free(lkinds); free(cfg); return NULL; }

    m->weight_dtype        = (uint32_t)KONT_DTYPE_MXFP4;
    m->tie_word_embeddings = tie_emb;
    m->rope_neox           = rope_neox;
    m->rms_eps             = rms_eps;
    m->rope_theta          = rope_theta;
    if (head_dim > 0u && !is_mla) {
        m->head_dim = head_dim;
        m->kv_dim   = n_kv_heads * head_dim;
    }
    kont_parse_hf_arch_name(model_dir, m->arch_name, sizeof(m->arch_name));
    kont_parse_hf_model_name(model_dir, m->arch_name, n_layers, H, m->model_name, sizeof(m->model_name));

    if (is_mla) {
        m->state_kind             = (uint32_t)KONT_STATE_MLA_LATENT;
        m->mla_kv_lora_rank       = kv_lora;
        m->mla_qk_nope_dim        = qk_nope;
        m->mla_qk_rope_dim        = qk_rope;
        m->mla_v_head_dim         = v_hd;
        m->mla_latent_dim         = kv_lora + qk_rope;
        m->mla_sparse_topk_blocks = sparse_topk;
    } else if (has_ssm) {
        m->state_kind       = (uint32_t)KONT_STATE_SSM_SNAPSHOT;
        m->ssm_n_heads      = ssm_nh;
        m->ssm_head_k_dim   = ssm_dk;
        m->ssm_head_v_dim   = ssm_dv;
        m->ssm_conv_kernel  = ssm_ck;
        m->layer_kinds      = lkinds;
        lkinds              = NULL;
        (void)kont_hybrid_ssm_recompute_slab_layout(m);
    }
    free(lkinds);
    free(cfg);

    if (n_exp > 0u && exp_k > 0u && moe_ffn > 0u) {
        m->n_routed_experts  = n_exp;
        m->n_experts_per_tok = exp_k;
        m->moe_ffn_dim       = moe_ffn;
        m->shared_ffn_dim    = sh_ffn;
        m->moe_norm_topk_prob = 1u;
        m->moe_routing_kind  = route_kind;
    }

    int ok = mxfp4_load_mat_wt(&hs, "model.embed_tokens", &m->wt_tok_embed, vocab, H) &&
             mxfp4_load_vec_f32(&hs, "model.norm.weight", &m->rms_final, H);
    if (ok) {
        if (tie_emb) {
            m->wt_lm_head = m->wt_tok_embed;
            m->wt_lm_head.owned = 0u;
        } else {
            ok = mxfp4_load_mat_wt(&hs, "lm_head", &m->wt_lm_head, vocab, H);
        }
    }

    for (uint32_t l = 0u; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        char nm[256];
        snprintf(nm, sizeof(nm), "model.layers.%u.input_layernorm.weight", l);
        ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->rms_att, H);
        snprintf(nm, sizeof(nm), "model.layers.%u.post_attention_layernorm.weight", l);
        ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->rms_ffn, H);

        const int is_ssm_l = (m->state_kind == (uint32_t)KONT_STATE_SSM_SNAPSHOT &&
                              m->layer_kinds && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        if (is_mla) {
            uint32_t q_hd = qk_nope + qk_rope;
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_q, n_heads * q_hd, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_proj_with_mqa", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_dkv, kv_lora, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_layernorm.weight", l);
            ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->mla_kv_norm, kv_lora);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_rope_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_kr, qk_rope, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_b_k_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_uk, n_heads * qk_nope, kv_lora);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_b_v_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_uv, n_heads * v_hd, kv_lora);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_o, H, n_heads * v_hd);
        } else if (is_ssm_l) {
            uint32_t d_k = ssm_nh * ssm_dk, d_v = ssm_nh * ssm_dv, d_qkv = 2u * d_k + d_v;
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_qkv", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_ssm_qkv, d_qkv, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_z", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_ssm_z, d_v, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_a", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_ssm_a, ssm_nh, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_b", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_ssm_b, ssm_nh, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.conv1d.weight", l);
            ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->ssm_conv_w, d_qkv * ssm_ck);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.A_log", l);
            ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->ssm_a_bias, ssm_nh);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.norm.weight", l);
            ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->ssm_norm_w, ssm_dv);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.out_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_o, H, d_v);
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_q, H, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_k, m->kv_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.v_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_v, m->kv_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_o, H, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_norm.weight", l);
            if (mxfp4_load_vec_f32(&hs, nm, &lw->q_norm, m->head_dim)) {
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_norm.weight", l);
                ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->k_norm, m->head_dim);
                m->has_qk_norm = 1u;
            }
        }

        if (m->n_routed_experts > 0u) {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_moe_router, n_exp, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
            (void)mxfp4_load_vec_f32(&hs, nm, &lw->moe_router_bias, n_exp);
            ok = ok && mxfp4_load_moe_mat_wt(&hs, l, "gate_proj", &lw->wt_moe_gate, n_exp, moe_ffn, H);
            ok = ok && mxfp4_load_moe_mat_wt(&hs, l, "up_proj",   &lw->wt_moe_up,   n_exp, moe_ffn, H);
            ok = ok && mxfp4_load_moe_mat_wt(&hs, l, "down_proj", &lw->wt_moe_down, n_exp, H, moe_ffn);
            if (sh_ffn > 0u) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_expert.gate_proj", l);
                ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_moe_sh_gate, sh_ffn, H);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_expert.up_proj", l);
                ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_moe_sh_up, sh_ffn, H);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_expert.down_proj", l);
                ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_moe_sh_down, H, sh_ffn);
            }
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_gate, m->ffn_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.up_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_up,   m->ffn_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.down_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_down, H, m->ffn_dim);
        }
    }

    kont_hf_shards_close(&hs);
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
}

/* =========================================================================
 * 4. Frontier OCP MXFP4 Safetensors Directory Exporter (`*.blocks` + `*.scales`)
 * ========================================================================= */

typedef struct {
    char     name[256];
    char     dtype[16];
    uint32_t rank;
    uint32_t shape[4];
    uint8_t *data;
    size_t   nbytes;
} mxfp4_st_entry_t;

typedef struct {
    mxfp4_st_entry_t *items;
    uint32_t          len;
    uint32_t          cap;
} mxfp4_st_list_t;

static int mxfp4_st_push(mxfp4_st_list_t *list, const char *name, const char *dtype,
                         uint32_t rank, const uint32_t shape[4], uint8_t *owned_data, size_t nbytes) {
    if (!owned_data) return 0;
    if (list->len == list->cap) {
        uint32_t ncap = list->cap ? (list->cap * 2u) : 64u;
        mxfp4_st_entry_t *ni = (mxfp4_st_entry_t *)realloc(list->items, (size_t)ncap * sizeof(*ni));
        if (!ni) { free(owned_data); return 0; }
        list->items = ni; list->cap = ncap;
    }
    mxfp4_st_entry_t *e = &list->items[list->len++];
    snprintf(e->name, sizeof(e->name), "%s", name);
    snprintf(e->dtype, sizeof(e->dtype), "%s", dtype);
    e->rank = rank;
    for (uint32_t i = 0u; i < 4u; ++i) e->shape[i] = (i < rank) ? shape[i] : 0u;
    e->data = owned_data; e->nbytes = nbytes;
    return 1;
}

static int mxfp4_st_push_f32_vec(mxfp4_st_list_t *list, const char *name,
                                 const float *src, uint32_t n) {
    size_t nb = (size_t)n * sizeof(float);
    uint8_t *buf = (uint8_t *)malloc(nb);
    if (!buf) return 0;
    memcpy(buf, src, nb);
    uint32_t sh[4] = {n, 0u, 0u, 0u};
    return mxfp4_st_push(list, name, "F32", 1u, sh, buf, nb);
}

static int mxfp4_st_push_f32_mat(mxfp4_st_list_t *list, const char *prefix,
                                 const float *src, const kont_weight_tensor_t *wt,
                                 uint32_t rows, uint32_t cols) {
    char nm[256];
    snprintf(nm, sizeof(nm), "%s.weight", prefix);
    size_t nb = (size_t)rows * cols * sizeof(float);
    float *buf = (float *)malloc(nb);
    if (!buf) return 0;
    if (wt && wt->data && wt->byte_len > 0u) {
        const kont_dtype_traits_t *tr = kont_dtype_traits(wt->dtype);
        if (!tr || !tr->dequant_row_f32) { free(buf); return 0; }
        size_t rb = kont_dtype_matrix_bytes(wt->dtype, 1u, cols);
        for (uint32_t r = 0u; r < rows; ++r)
            tr->dequant_row_f32(wt->data + (size_t)r * rb, buf + (size_t)r * cols, cols);
    } else if (src) {
        memcpy(buf, src, nb);
    } else {
        free(buf); return 0;
    }
    uint32_t sh[4] = {rows, cols, 0u, 0u};
    return mxfp4_st_push(list, nm, "F32", 2u, sh, (uint8_t *)buf, nb);
}

static int mxfp4_st_push_paired(mxfp4_st_list_t *list, const char *prefix,
                                const float *src, const kont_weight_tensor_t *wt,
                                uint32_t rows, uint32_t cols) {
    if ((cols & 31u) != 0u) return mxfp4_st_push_f32_mat(list, prefix, src, wt, rows, cols);
    size_t can_bytes = kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4, rows, cols);
    uint8_t *can = NULL;
    int free_can = 0;
    if (wt && wt->data && wt->dtype == KONT_DTYPE_MXFP4 && wt->byte_len == can_bytes) {
        can = (uint8_t *)wt->data;
    } else {
        can = (uint8_t *)malloc(can_bytes);
        if (!can) return 0;
        free_can = 1;
        if (src) {
            if (!kont_quantize_f32_to_dtype(src, rows, cols, KONT_DTYPE_MXFP4, can)) { free(can); return 0; }
        } else if (wt && wt->data) {
            const kont_dtype_traits_t *tr = kont_dtype_traits(wt->dtype);
            size_t rb = kont_dtype_matrix_bytes(wt->dtype, 1u, cols);
            float *tmp = (float *)malloc((size_t)rows * cols * sizeof(float));
            if (!tr || !tr->dequant_row_f32 || !tmp) { free(tmp); free(can); return 0; }
            for (uint32_t r = 0u; r < rows; ++r)
                tr->dequant_row_f32(wt->data + (size_t)r * rb, tmp + (size_t)r * cols, cols);
            int qok = kont_quantize_f32_to_dtype(tmp, rows, cols, KONT_DTYPE_MXFP4, can);
            free(tmp);
            if (!qok) { free(can); return 0; }
        } else {
            free(can); return 0;
        }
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
    if (!mxfp4_st_push(list, ns, "U8", 2u, sh_s, s_buf, s_bytes)) return 0;
    return 1;
}

static int mxfp4_write_safetensors_file(const char *path, const mxfp4_st_list_t *list) {
    size_t cap = 4096u + (size_t)list->len * 256u;
    char *hdr = (char *)malloc(cap);
    if (!hdr) return 0;
    size_t pos = 0u, off = 0u;
    hdr[pos++] = '{';
    for (uint32_t i = 0u; i < list->len; ++i) {
        const mxfp4_st_entry_t *e = &list->items[i];
        if (pos + 384u > cap) {
            cap *= 2u;
            char *nh = (char *)realloc(hdr, cap);
            if (!nh) { free(hdr); return 0; }
            hdr = nh;
        }
        pos += (size_t)snprintf(hdr + pos, cap - pos, "%s\"%s\":{\"dtype\":\"%s\",\"shape\":[",
                                i ? "," : "", e->name, e->dtype);
        for (uint32_t r = 0u; r < e->rank; ++r) {
            pos += (size_t)snprintf(hdr + pos, cap - pos, "%s%u", r ? "," : "", e->shape[r]);
        }
        pos += (size_t)snprintf(hdr + pos, cap - pos, "],\"data_offsets\":[%zu,%zu]}", off, off + e->nbytes);
        off += e->nbytes;
    }
    hdr[pos++] = '}';
    while ((pos & 7u) != 0u) hdr[pos++] = ' ';

    FILE *fp = fopen(path, "wb");
    if (!fp) { free(hdr); return 0; }
    uint64_t hlen = (uint64_t)pos;
    int ok = (fwrite(&hlen, sizeof(uint64_t), 1u, fp) == 1u) && (fwrite(hdr, 1u, pos, fp) == pos);
    for (uint32_t i = 0u; ok && i < list->len; ++i) {
        ok = (fwrite(list->items[i].data, 1u, list->items[i].nbytes, fp) == list->items[i].nbytes);
    }
    fclose(fp);
    free(hdr);
    return ok ? 1 : 0;
}

int32_t kont_model_save_mxfp4_safetensors_dir(const kont_model_t *m, const char *dir_path) {
    if (!m || !dir_path || dir_path[0] == '\0') return 0;
    (void)mkdir(dir_path, 0755);

    mxfp4_st_list_t list = {0};
    int ok = mxfp4_st_push_paired(&list, "model.embed_tokens", m->tok_embed, &m->wt_tok_embed, m->vocab_size, m->hidden_dim) &&
             mxfp4_st_push_f32_vec(&list, "model.norm.weight", m->rms_final, m->hidden_dim);
    if (ok && !m->tie_word_embeddings) {
        ok = mxfp4_st_push_paired(&list, "lm_head", m->lm_head, &m->wt_lm_head, m->vocab_size, m->hidden_dim);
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
        if (is_mla) {
            uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->mla_w_q, &lw->wt_mla_q, m->n_heads * q_hd, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_proj_with_mqa", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->mla_w_dkv, &lw->wt_mla_dkv, m->mla_kv_lora_rank, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_layernorm.weight", l);
            ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->mla_kv_norm, m->mla_kv_lora_rank);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_rope_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->mla_w_kr, &lw->wt_mla_kr, m->mla_qk_rope_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_b_k_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->mla_w_uk, &lw->wt_mla_uk, m->n_heads * m->mla_qk_nope_dim, m->mla_kv_lora_rank);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_b_v_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->mla_w_uv, &lw->wt_mla_uv, m->n_heads * m->mla_v_head_dim, m->mla_kv_lora_rank);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->wo, &lw->wt_o, H, m->n_heads * m->mla_v_head_dim);
        } else if (is_ssm_l) {
            uint32_t d_k = m->ssm_n_heads * m->ssm_head_k_dim;
            uint32_t d_v = m->ssm_n_heads * m->ssm_head_v_dim;
            uint32_t d_qkv = 2u * d_k + d_v;
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_qkv", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->ssm_w_qkv, &lw->wt_ssm_qkv, d_qkv, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_z", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->ssm_w_z, &lw->wt_ssm_z, d_v, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_a", l);
            ok = ok && mxfp4_st_push_f32_mat(&list, nm, lw->ssm_w_a, &lw->wt_ssm_a, m->ssm_n_heads, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_b", l);
            ok = ok && mxfp4_st_push_f32_mat(&list, nm, lw->ssm_w_b, &lw->wt_ssm_b, m->ssm_n_heads, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.conv1d.weight", l);
            ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->ssm_conv_w, d_qkv * m->ssm_conv_kernel);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.A_log", l);
            ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->ssm_a_bias, m->ssm_n_heads);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.norm.weight", l);
            ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->ssm_norm_w, m->ssm_head_v_dim);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.out_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->wo, &lw->wt_o, H, d_v);
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->wq, &lw->wt_q, H, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->wk, &lw->wt_k, m->kv_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.v_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->wv, &lw->wt_v, m->kv_dim, H);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj", l);
            ok = ok && mxfp4_st_push_paired(&list, nm, lw->wo, &lw->wt_o, H, H);
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_norm.weight", l);
                ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->q_norm, m->head_dim);
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_norm.weight", l);
                ok = ok && mxfp4_st_push_f32_vec(&list, nm, lw->k_norm, m->head_dim);
            }
        }

        if (m->n_routed_experts > 0u) {
            uint32_t E = m->n_routed_experts, F = m->moe_ffn_dim;
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate", l);
            ok = ok && mxfp4_st_push_f32_mat(&list, nm, lw->moe_router, &lw->wt_moe_router, E, H);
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

    char st_path[1024], cfg_path[1024];
    snprintf(st_path, sizeof(st_path), "%s/model.safetensors", dir_path);
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", dir_path);
    ok = ok && mxfp4_write_safetensors_file(st_path, &list);
    for (uint32_t i = 0u; i < list.len; ++i) free(list.items[i].data);
    free(list.items);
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
            "  \"rope_theta\": %.9g,\n"
            "  \"quantization_config\": {\"quant_method\": \"mxfp4\", \"group_size\": 32}",
            m->arch_name[0] ? m->arch_name : "mxfp4",
            m->model_name[0] ? m->model_name : "mxfp4-frontier",
            m->n_layers, m->hidden_dim, m->n_heads, m->n_kv_heads, m->head_dim,
            m->ffn_dim, m->vocab_size, m->tie_word_embeddings ? "true" : "false",
            m->rope_neox ? "true" : "false",
            (double)m->rms_eps, (double)m->rope_theta);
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
