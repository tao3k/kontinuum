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
#include "kont_container_bounds.h"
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
        if (!kont_st_validate_mxfp4_pair(b0, b1, hs->shards[shb].data_size,
                                         s0, s1, hs->shards[shs].data_size, rows, cols)) {
            return 0;
        }
        size_t out_bytes = kont_dtype_matrix_bytes(KONT_DTYPE_MXFP4, rows, cols);
        if (out_bytes == 0u) return 0;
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
    uint64_t nelems64 = 0u;
    if (eb == 0u || !kont_mul_u64_checked((uint64_t)rows, (uint64_t)cols, &nelems64) ||
        nelems64 == 0u || nelems64 > (uint64_t)SIZE_MAX ||
        !kont_st_validate_tensor_span(w0, w1, hs->shards[shw].data_size, (size_t)nelems64, eb)) {
        return 0;
    }
    size_t expect = w1 - w0;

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
    uint32_t total_rows = 0u;
    if (E == 0u || exp_rows == 0u || cols == 0u ||
        !kont_mul_u32_checked(E, exp_rows, &total_rows)) return 0;
    char pfx[256];
    snprintf(pfx, sizeof(pfx), "model.layers.%u.mlp.experts.%s_proj", layer, proj_stem);
    if (mxfp4_load_mat_wt(hs, pfx, wt, total_rows, cols, fp8_br, fp8_bc)) return 1;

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
        uint64_t total_u64 = 0u;
        if (per_exp_bytes == 0u ||
            !kont_mul_u64_checked((uint64_t)E, (uint64_t)per_exp_bytes, &total_u64) ||
            total_u64 > (uint64_t)SIZE_MAX) return 0;
        size_t total_bytes = (size_t)total_u64;
        uint8_t *dst = kont_alloc_aligned_u8(total_bytes);
        if (!dst) return 0;
        for (uint32_t e = 0u; e < E; ++e) {
            char nb[256], ns[256];
            snprintf(nb, sizeof(nb), "model.layers.%u.mlp.experts.%u.%s_proj.blocks", layer, e, proj_stem);
            snprintf(ns, sizeof(ns), "model.layers.%u.mlp.experts.%u.%s_proj.scales", layer, e, proj_stem);
            if (!kont_hf_shards_find(hs, nb, &shb, dtb, &b0, &b1) ||
                !kont_hf_shards_find(hs, ns, &shs, dts, &s0, &s1) ||
                strcmp(dtb, "U8") != 0 || strcmp(dts, "U8") != 0 ||
                !kont_st_validate_mxfp4_pair(b0, b1, hs->shards[shb].data_size,
                                             s0, s1, hs->shards[shs].data_size, exp_rows, cols) ||
                !kont_mxfp4_repack_hf_to_canonical(hs->shards[shb].data_base + b0,
                                                   hs->shards[shs].data_base + s0,
                                                   exp_rows, cols, dst + (size_t)e * per_exp_bytes)) {
                free(dst);
                return 0;
            }
        }
        wt->data = dst; wt->byte_len = total_bytes;
        wt->rows = total_rows; wt->cols = cols;
        wt->dtype = KONT_DTYPE_MXFP4; wt->owned = 1u;
        return 1;
    }

    /* Per-expert native FP8(+2D scale with GCD refinement) / BF16 / F16 / F32 stack. */
    snprintf(nw0, sizeof(nw0), "model.layers.%u.mlp.experts.0.%s_proj.weight", layer, proj_stem);
    if (!kont_hf_shards_find(hs, nw0, &shb, dtb, &b0, &b1)) return 0;
    kont_dtype_t src_dt = KONT_DTYPE_F32;
    if (!kont_st_dtype_str_to_kont(dtb, &src_dt)) return 0;
    size_t eb = st_native_elem_bytes(src_dt);
    uint64_t exp_elems = 0u, per_exp64 = 0u, tot_bytes64 = 0u;
    if (eb == 0u ||
        !kont_mul_u64_checked((uint64_t)exp_rows, (uint64_t)cols, &exp_elems) ||
        !kont_mul_u64_checked(exp_elems, (uint64_t)eb, &per_exp64) || per_exp64 == 0u ||
        !kont_mul_u64_checked((uint64_t)E, per_exp64, &tot_bytes64) ||
        tot_bytes64 > (uint64_t)SIZE_MAX) return 0;
    size_t per_exp = (size_t)per_exp64;
    uint8_t *dst = kont_alloc_aligned_u8((size_t)tot_bytes64);
    if (!dst) return 0;
    for (uint32_t e = 0u; e < E; ++e) {
        char nw[256];
        snprintf(nw, sizeof(nw), "model.layers.%u.mlp.experts.%u.%s_proj.weight", layer, e, proj_stem);
        if (!kont_hf_shards_find(hs, nw, &shb, dts, &b0, &b1) ||
            strcmp(dts, dtb) != 0 ||
            !kont_st_validate_tensor_span(b0, b1, hs->shards[shb].data_size, (size_t)exp_elems, eb)) {
            free(dst);
            return 0;
        }
        memcpy(dst + (size_t)e * per_exp, hs->shards[shb].data_base + b0, per_exp);
    }
    wt->data = dst; wt->byte_len = (size_t)tot_bytes64;
    wt->rows = total_rows; wt->cols = cols;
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

