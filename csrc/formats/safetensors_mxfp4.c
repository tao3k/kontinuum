/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0031 & ADR-0033: Frontier OCP Microscaling MXFP4 (`E2M1` + `UE8M0`,
 * 32 elems / 17B) & Zero-Inflation Per-Tensor Heterogeneous Mixed-Precision
 * Safetensors (`MXFP4` `*.blocks`+`*.scales` | 2D Block-Scaled `FP8_E4M3`
 * `*.weight`+`*.weight_scale_inv` | native `BF16` | native `F16` | `F32`)
 * Loader & Exporter across Dense GQA+QK-Norm, MLA/DSA+MoE, and Hybrid SSM.
 *
 * Reuses `safetensors_common.h` (ADR-0030) and `safetensors_fp8_block.c`
 * (ADR-0027/0029) with zero duplicated JSON parsers and zero hardcoded
 * layer-name quantization rules.
 */

#include "kont_abi.h"
#include "kont_internal.h"
#include "safetensors_common.h"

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
 * 2. OCP MXFP4 / Mixed-Precision Directory Detection (via safetensors_common)
 * ========================================================================= */

int kont_hf_dir_is_mxfp4(const char *model_dir) {
    char *cfg = kont_st_read_config_json(model_dir);
    if (!cfg) return 0;
    const char *qc = strstr(cfg, "\"quantization_config\"");
    char method[64] = {0};
    int ok = (qc != NULL && kont_st_json_get_str(qc, "quant_method", method, sizeof(method)) &&
              (strcmp(method, "mxfp4") == 0 || strcmp(method, "mixed") == 0));
    free(cfg);
    return ok ? 1 : 0;
}

/* =========================================================================
 * 3. Zero-Inflation Per-Tensor Mixed-Precision Loader (ADR-0033)
 *    Priority per tensor (zero hardcoded module-name rules, Lean Thm 149):
 *      1) `prefix.blocks` (U8) + `prefix.scales` (U8) -> native MXFP4 (4.25 bpw)
 *      2) `prefix.weight` (F8_E4M3) [+ `prefix.weight_scale_inv`] -> native FP8 (+ 2D scale)
 *      3) `prefix.weight` (BF16 / F16 / F32) -> native zero-inflation dtype
 * ========================================================================= */

static int mxfp4_load_vec_f32(const kont_hf_shards_t *hs, const char *tname,
                              float **dst_out, uint32_t count) {
    float *buf = kont_alloc_aligned_f32(count);
    if (!buf) return 0;
    if (!kont_st_load_vec_f32(hs, tname, buf, count)) {
        free(buf);
        return 0;
    }
    *dst_out = buf;
    return 1;
}

static size_t st_native_elem_bytes(kont_dtype_t dt) {
    if (dt == KONT_DTYPE_FP8_E4M3) return 1u;
    if (dt == KONT_DTYPE_BF16 || dt == KONT_DTYPE_F16) return 2u;
    if (dt == KONT_DTYPE_F32) return 4u;
    return 0u;
}

static int mxfp4_load_mat_wt(const kont_hf_shards_t *hs, const char *prefix,
                             kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols,
                             uint32_t fp8_br, uint32_t fp8_bc) {
    char nb[256], ns[256], nw[256], nsc[256];
    snprintf(nb, sizeof(nb), "%s.blocks", prefix);
    snprintf(ns, sizeof(ns), "%s.scales", prefix);
    uint32_t shb = 0u, shs = 0u;
    char dtb[16] = {0}, dts[16] = {0};
    size_t b0 = 0u, b1 = 0u, s0 = 0u, s1 = 0u;

    /* Priority 1: Native OCP MXFP4 paired (`*.blocks` + `*.scales`). */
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

    /* Priority 2 & 3: Zero-inflation native `prefix.weight` (FP8+2D scale / BF16 / F16 / F32). */
    snprintf(nw, sizeof(nw), "%s.weight", prefix);
    uint32_t shw = 0u;
    char dtw[16] = {0};
    size_t w0 = 0u, w1 = 0u;
    if (!kont_hf_shards_find(hs, nw, &shw, dtw, &w0, &w1)) return 0;
    kont_dtype_t src_dt = KONT_DTYPE_F32;
    if (!kont_st_dtype_str_to_kont(dtw, &src_dt)) return 0;
    size_t eb = st_native_elem_bytes(src_dt);
    size_t expect = (size_t)rows * (size_t)cols * eb;
    if (eb == 0u || w1 < w0 || (w1 - w0) != expect || w1 > hs->shards[shw].data_size) return 0;

    uint8_t *dst = kont_alloc_aligned_u8(expect);
    if (!dst) return 0;
    memcpy(dst, hs->shards[shw].data_base + w0, expect);
    wt->data = dst; wt->byte_len = expect;
    wt->rows = rows; wt->cols = cols;
    wt->dtype = src_dt; wt->owned = 1u;

    if (src_dt == KONT_DTYPE_FP8_E4M3) {
        snprintf(nsc, sizeof(nsc), "%s.weight_scale_inv", prefix);
        uint32_t sh_sc = 0u; char dt_sc[16] = {0}; size_t c0 = 0u, c1 = 0u;
        if (kont_hf_shards_find(hs, nsc, &sh_sc, dt_sc, &c0, &c1)) {
            if (fp8_br == 0u || fp8_bc == 0u ||
                !kont_st_attach_single_fp8_scale(hs, nsc, wt, rows, cols, fp8_br, fp8_bc)) {
                free(dst);
                memset(wt, 0, sizeof(*wt));
                return 0;
            }
        }
    }
    return 1;
}

static int mxfp4_load_moe_mat_wt(const kont_hf_shards_t *hs, uint32_t layer, const char *proj_stem,
                                 kont_weight_tensor_t *wt, uint32_t E, uint32_t exp_rows, uint32_t cols,
                                 uint32_t fp8_br, uint32_t fp8_bc) {
    char pfx[256];
    snprintf(pfx, sizeof(pfx), "model.layers.%u.mlp.experts.%s_proj", layer, proj_stem);
    if (mxfp4_load_mat_wt(hs, pfx, wt, E * exp_rows, cols, fp8_br, fp8_bc)) return 1;

    /* Per-expert `model.layers.{l}.mlp.experts.{e}.{proj_stem}_proj.{blocks+scales | weight}` */
    char nb0[256], ns0[256], nw0[256];
    snprintf(nb0, sizeof(nb0), "model.layers.%u.mlp.experts.0.%s_proj.blocks", layer, proj_stem);
    snprintf(ns0, sizeof(ns0), "model.layers.%u.mlp.experts.0.%s_proj.scales", layer, proj_stem);
    uint32_t shb = 0u, shs = 0u;
    char dtb[16] = {0}, dts[16] = {0};
    size_t b0 = 0u, b1 = 0u, s0 = 0u, s1 = 0u;

    if ((cols & 31u) == 0u &&
        kont_hf_shards_find(hs, nb0, &shb, dtb, &b0, &b1) &&
        kont_hf_shards_find(hs, ns0, &shs, dts, &s0, &s1)) {
        size_t per_exp_bytes = kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4, exp_rows, cols);
        size_t total_bytes   = (size_t)E * per_exp_bytes;
        uint8_t *dst = kont_alloc_aligned_u8(total_bytes);
        if (!dst) return 0;
        for (uint32_t e = 0u; e < E; ++e) {
            char nb[256], ns[256];
            snprintf(nb, sizeof(nb), "model.layers.%u.mlp.experts.%u.%s_proj.blocks", layer, e, proj_stem);
            snprintf(ns, sizeof(ns), "model.layers.%u.mlp.experts.%u.%s_proj.scales", layer, e, proj_stem);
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

    /* Per-expert native FP8(+2D scale with GCD refinement) / BF16 / F16 / F32 stack. */
    snprintf(nw0, sizeof(nw0), "model.layers.%u.mlp.experts.0.%s_proj.weight", layer, proj_stem);
    if (!kont_hf_shards_find(hs, nw0, &shb, dtb, &b0, &b1)) return 0;
    kont_dtype_t src_dt = KONT_DTYPE_F32;
    if (!kont_st_dtype_str_to_kont(dtb, &src_dt)) return 0;
    size_t eb = st_native_elem_bytes(src_dt);
    size_t per_exp = (size_t)exp_rows * (size_t)cols * eb;
    if (eb == 0u || per_exp == 0u) return 0;
    uint8_t *dst = kont_alloc_aligned_u8((size_t)E * per_exp);
    if (!dst) return 0;
    for (uint32_t e = 0u; e < E; ++e) {
        char nw[256];
        snprintf(nw, sizeof(nw), "model.layers.%u.mlp.experts.%u.%s_proj.weight", layer, e, proj_stem);
        if (!kont_hf_shards_find(hs, nw, &shb, dts, &b0, &b1) ||
            strcmp(dts, dtb) != 0 || b1 < b0 || (b1 - b0) != per_exp || b1 > hs->shards[shb].data_size) {
            free(dst);
            return 0;
        }
        memcpy(dst + (size_t)e * per_exp, hs->shards[shb].data_base + b0, per_exp);
    }
    wt->data = dst; wt->byte_len = (size_t)E * per_exp;
    wt->rows = E * exp_rows; wt->cols = cols;
    wt->dtype = src_dt; wt->owned = 1u;

    if (src_dt == KONT_DTYPE_FP8_E4M3) {
        char nsc0[256];
        snprintf(nsc0, sizeof(nsc0), "model.layers.%u.mlp.experts.0.%s_proj.weight_scale_inv", layer, proj_stem);
        if (kont_hf_shards_find(hs, nsc0, &shs, dts, &s0, &s1)) {
            if (fp8_br == 0u || fp8_bc == 0u ||
                !kont_st_attach_moe_fp8_scales(hs, layer, proj_stem, wt, E, exp_rows, cols, fp8_br, fp8_bc)) {
                free(dst);
                memset(wt, 0, sizeof(*wt));
                return 0;
            }
        }
    }
    return 1;
}

static int mxfp4_parse_layer_types(const char *cfg, uint32_t n_layers, uint8_t *kinds) {
    const char *p = strstr(cfg, "\"layer_types\"");
    if (!p) return 0;
    const char *v = strchr(p, '[');
    if (!v) return 0;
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
    char *cfg = kont_st_read_config_json(model_dir);
    if (!cfg) return NULL;

    uint32_t n_layers = 0u, H = 0u, n_heads = 0u, n_kv_heads = 0u, ffn_dim = 0u, vocab = 0u;
    uint32_t tie_emb = 0u, head_dim = 0u, rope_neox = 1u;
    uint32_t kv_lora = 0u, qk_nope = 0u, qk_rope = 0u, v_hd = 0u, sparse_topk = 0u;
    uint32_t n_exp = 0u, exp_k = 0u, moe_ffn = 0u, sh_ffn = 0u, n_sh = 0u;
    uint32_t ssm_nh = 0u, ssm_dk = 0u, ssm_dv = 0u, ssm_ck = 0u;
    uint32_t fp8_br = 0u, fp8_bc = 0u;
    float rms_eps = 1e-6f, rope_theta = 1000000.0f;

    int cfg_ok = kont_st_json_get_u32(cfg, "num_hidden_layers", &n_layers) &&
                 kont_st_json_get_u32(cfg, "hidden_size", &H) &&
                 kont_st_json_get_u32(cfg, "num_attention_heads", &n_heads) &&
                 kont_st_json_get_u32(cfg, "vocab_size", &vocab);
    if (!cfg_ok || n_layers == 0u || H == 0u || n_heads == 0u || vocab == 0u) {
        free(cfg); return NULL;
    }
    if (!kont_st_json_get_u32(cfg, "num_key_value_heads", &n_kv_heads)) n_kv_heads = n_heads;
    if (!kont_st_json_get_u32(cfg, "intermediate_size", &ffn_dim)) ffn_dim = H * 2u;
    kont_st_json_get_u32(cfg, "head_dim", &head_dim);
    kont_st_json_get_bool(cfg, "tie_word_embeddings", &tie_emb);
    kont_st_json_get_bool(cfg, "rope_neox", &rope_neox);
    kont_st_json_get_f32(cfg, "rms_norm_eps", &rms_eps);
    kont_st_json_get_f32(cfg, "rope_theta", &rope_theta);
    kont_st_parse_fp8_block_size(cfg, &fp8_br, &fp8_bc);

    kont_st_json_get_u32(cfg, "kv_lora_rank", &kv_lora);
    kont_st_json_get_u32(cfg, "qk_nope_head_dim", &qk_nope);
    kont_st_json_get_u32(cfg, "qk_rope_head_dim", &qk_rope);
    kont_st_json_get_u32(cfg, "v_head_dim", &v_hd);
    kont_st_json_get_u32(cfg, "mla_sparse_topk_blocks", &sparse_topk);

    if (!kont_st_json_get_u32(cfg, "num_experts", &n_exp)) kont_st_json_get_u32(cfg, "n_routed_experts", &n_exp);
    kont_st_json_get_u32(cfg, "num_experts_per_tok", &exp_k);
    kont_st_json_get_u32(cfg, "moe_intermediate_size", &moe_ffn);
    if (!kont_st_json_get_u32(cfg, "shared_expert_intermediate_size", &sh_ffn)) {
        if (!kont_st_json_get_u32(cfg, "shared_intermediate_size", &sh_ffn)) {
            if (kont_st_json_get_u32(cfg, "n_shared_experts", &n_sh) && n_sh > 0u) sh_ffn = n_sh * moe_ffn;
        }
    }
    char scoring[32] = {0};
    uint32_t route_kind = (kont_st_json_get_str(cfg, "scoring_func", scoring, sizeof(scoring)) &&
                           strcmp(scoring, "sigmoid") == 0)
                        ? (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS
                        : (uint32_t)KONT_MOE_ROUTE_SOFTMAX;

    if (!kont_st_json_get_u32(cfg, "linear_num_value_heads", &ssm_nh)) kont_st_json_get_u32(cfg, "linear_num_key_heads", &ssm_nh);
    kont_st_json_get_u32(cfg, "linear_key_head_dim", &ssm_dk);
    kont_st_json_get_u32(cfg, "linear_value_head_dim", &ssm_dv);
    kont_st_json_get_u32(cfg, "linear_conv_kernel_dim", &ssm_ck);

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
        m->n_routed_experts   = n_exp;
        m->n_experts_per_tok  = exp_k;
        m->moe_ffn_dim        = moe_ffn;
        m->shared_ffn_dim     = sh_ffn;
        m->moe_norm_topk_prob = 1u;
        m->moe_routing_kind   = route_kind;
    }

    int ok = mxfp4_load_mat_wt(&hs, "model.embed_tokens", &m->wt_tok_embed, vocab, H, fp8_br, fp8_bc) &&
             mxfp4_load_vec_f32(&hs, "model.norm.weight", &m->rms_final, H);
    if (ok) {
        if (tie_emb) {
            m->wt_lm_head = m->wt_tok_embed;
            m->wt_lm_head.owned = 0u;
            m->wt_lm_head.scale_owned = 0u;
        } else {
            ok = mxfp4_load_mat_wt(&hs, "lm_head", &m->wt_lm_head, vocab, H, fp8_br, fp8_bc);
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
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_q, n_heads * q_hd, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_proj_with_mqa", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_dkv, kv_lora, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_layernorm.weight", l);
            ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->mla_kv_norm, kv_lora);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_rope_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_kr, qk_rope, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_b_k_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_uk, n_heads * qk_nope, kv_lora, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_b_v_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_mla_uv, n_heads * v_hd, kv_lora, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_o, H, n_heads * v_hd, fp8_br, fp8_bc);
        } else if (is_ssm_l) {
            uint32_t d_k = ssm_nh * ssm_dk, d_v = ssm_nh * ssm_dv, d_qkv = 2u * d_k + d_v;
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_qkv", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_ssm_qkv, d_qkv, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_z", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_ssm_z, d_v, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_a", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_ssm_a, ssm_nh, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_b", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_ssm_b, ssm_nh, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.conv1d.weight", l);
            ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->ssm_conv_w, d_qkv * ssm_ck);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.A_log", l);
            ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->ssm_a_bias, ssm_nh);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.norm.weight", l);
            ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->ssm_norm_w, ssm_dv);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.out_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_o, H, d_v, fp8_br, fp8_bc);
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_q, H, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_k, m->kv_dim, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.v_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_v, m->kv_dim, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_o, H, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_norm.weight", l);
            if (mxfp4_load_vec_f32(&hs, nm, &lw->q_norm, m->head_dim)) {
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_norm.weight", l);
                ok = ok && mxfp4_load_vec_f32(&hs, nm, &lw->k_norm, m->head_dim);
                m->has_qk_norm = 1u;
            }
        }

        if (m->n_routed_experts > 0u) {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_moe_router, n_exp, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
            (void)mxfp4_load_vec_f32(&hs, nm, &lw->moe_router_bias, n_exp);
            ok = ok && mxfp4_load_moe_mat_wt(&hs, l, "gate", &lw->wt_moe_gate, n_exp, moe_ffn, H, fp8_br, fp8_bc);
            ok = ok && mxfp4_load_moe_mat_wt(&hs, l, "up",   &lw->wt_moe_up,   n_exp, moe_ffn, H, fp8_br, fp8_bc);
            ok = ok && mxfp4_load_moe_mat_wt(&hs, l, "down", &lw->wt_moe_down, n_exp, H, moe_ffn, fp8_br, fp8_bc);
            if (sh_ffn > 0u) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_expert.gate_proj", l);
                ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_moe_sh_gate, sh_ffn, H, fp8_br, fp8_bc);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_expert.up_proj", l);
                ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_moe_sh_up, sh_ffn, H, fp8_br, fp8_bc);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_expert.down_proj", l);
                ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_moe_sh_down, H, sh_ffn, fp8_br, fp8_bc);
            }
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_gate, m->ffn_dim, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.up_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_up,   m->ffn_dim, H, fp8_br, fp8_bc);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.down_proj", l);
            ok = ok && mxfp4_load_mat_wt(&hs, nm, &lw->wt_down, H, m->ffn_dim, fp8_br, fp8_bc);
        }
    }

    kont_hf_shards_close(&hs);
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
}

/* =========================================================================
 * 4. Frontier MXFP4 & Mixed-Precision (`BF16 + 2D-FP8 + MXFP4`) Exporters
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
        for (uint32_t r = 0u; r < e->rank; ++r)
            pos += (size_t)snprintf(hdr + pos, cap - pos, "%s%u", r ? "," : "", e->shape[r]);
        pos += (size_t)snprintf(hdr + pos, cap - pos, "],\"data_offsets\":[%zu,%zu]}", off, off + e->nbytes);
        off += e->nbytes;
    }
    hdr[pos++] = '}';
    while ((pos & 7u) != 0u) hdr[pos++] = ' ';
    FILE *fp = fopen(path, "wb");
    if (!fp) { free(hdr); return 0; }
    uint64_t hlen = (uint64_t)pos;
    int ok = (fwrite(&hlen, sizeof(uint64_t), 1u, fp) == 1u) && (fwrite(hdr, 1u, pos, fp) == pos);
    for (uint32_t i = 0u; ok && i < list->len; ++i)
        ok = (fwrite(list->items[i].data, 1u, list->items[i].nbytes, fp) == list->items[i].nbytes);
    fclose(fp);
    free(hdr);
    return ok ? 1 : 0;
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
