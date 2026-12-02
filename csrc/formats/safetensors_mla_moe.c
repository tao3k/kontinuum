/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0024 Frontier HuggingFace `safetensors` MLA / DSA Sparse-MLA & Sparse MoE
 * Orthogonal Metadata Loader, Multi-Dtype Quantized Packing, Directory Writer,
 * and Safetensors == GGUF Bit-Exact Conformance Verifier.
 *
 * Zero hardcoded model-version presets: topology is decoded strictly from
 * orthogonal `config.json` capability keys (`kv_lora_rank`, `qk_nope_head_dim`,
 * `qk_rope_head_dim`, `mla_sparse_topk_blocks`, `n_routed_experts`/`num_experts`,
 * `num_experts_per_tok`, `moe_intermediate_size`, `scoring_func`).
 * Adapts directly to merged (`kv_a_proj_with_mqa`, `kv_b_proj`) or split MLA
 * projections and 3D stacked OR per-expert (`mlp.experts.{e}.*`) MoE tensors.
 */

#include "kont_internal.h"

#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* =========================================================================
 * 1. Orthogonal `config.json` Capability Parser (Zero Model-Name Switches)
 * ========================================================================= */

static int st_json_get_u32(const char *json, const char *key, uint32_t *out) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    *out = (uint32_t)strtoul(c + 1, NULL, 10);
    return 1;
}

static int st_json_get_f32(const char *json, const char *key, float *out) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    *out = (float)strtod(c + 1, NULL);
    return 1;
}

static int st_json_get_bool(const char *json, const char *key, uint32_t *out) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    ++c;
    while (*c == ' ' || *c == '\t' || *c == '\n' || *c == '\r') ++c;
    if (strncmp(c, "true", 4) == 0)  { *out = 1u; return 1; }
    if (strncmp(c, "false", 5) == 0) { *out = 0u; return 1; }
    return 0;
}

static int st_json_get_str(const char *json, const char *key, char *out, size_t cap) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    const char *q1 = strchr(c + 1, '"');
    if (!q1) return 0;
    const char *q2 = strchr(q1 + 1, '"');
    if (!q2) return 0;
    size_t len = (size_t)(q2 - (q1 + 1));
    if (len == 0u || len >= cap) return 0;
    memcpy(out, q1 + 1, len);
    out[len] = '\0';
    return 1;
}

static char *st_read_config_json(const char *model_dir) {
    if (!model_dir || !model_dir[0]) return NULL;
    char path[1024];
    snprintf(path, sizeof(path), "%s/config.json", model_dir);
    FILE *fp = fopen(path, "rb");
    if (!fp) return NULL;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return NULL; }
    long sz = ftell(fp);
    if (sz <= 0 || sz > 2 * 1024 * 1024) { fclose(fp); return NULL; }
    rewind(fp);
    char *buf = (char *)malloc((size_t)sz + 1u);
    if (!buf) { fclose(fp); return NULL; }
    if (fread(buf, 1u, (size_t)sz, fp) != (size_t)sz) { free(buf); fclose(fp); return NULL; }
    fclose(fp);
    buf[sz] = '\0';
    return buf;
}

int kont_hf_dir_is_mla_or_moe(const char *model_dir) {
    char *cfg = st_read_config_json(model_dir);
    if (!cfg) return 0;
    uint32_t v = 0u;
    int yes = (st_json_get_u32(cfg, "kv_lora_rank", &v) && v > 0u) ||
              (st_json_get_u32(cfg, "n_routed_experts", &v) && v > 0u) ||
              (st_json_get_u32(cfg, "num_experts", &v) && v > 0u) ||
              (st_json_get_u32(cfg, "num_local_experts", &v) && v > 0u);
    uint32_t fp8_br = 0u, fp8_bc = 0u;
    kont_st_parse_fp8_block_size(cfg, &fp8_br, &fp8_bc);
    if (fp8_br > 0u && fp8_bc > 0u) yes = 1;
    free(cfg);
    return yes ? 1 : 0;
}

/* =========================================================================
 * 2. Typed Safetensors Decode / Direct Raw Copy / On-the-Fly Quantizer
 * ========================================================================= */

static int st_dtype_str_to_kont(const char *s, kont_dtype_t *out) {
    if (strcmp(s, "F32") == 0)     { *out = KONT_DTYPE_F32;      return 1; }
    if (strcmp(s, "F16") == 0)     { *out = KONT_DTYPE_F16;      return 1; }
    if (strcmp(s, "BF16") == 0)    { *out = KONT_DTYPE_BF16;     return 1; }
    if (strcmp(s, "F8_E4M3") == 0) { *out = KONT_DTYPE_FP8_E4M3; return 1; }
    return 0;
}

static const char *kont_dtype_to_st_str(kont_dtype_t dt) {
    switch (dt) {
        case KONT_DTYPE_F32:      return "F32";
        case KONT_DTYPE_F16:      return "F16";
        case KONT_DTYPE_BF16:     return "BF16";
        case KONT_DTYPE_FP8_E4M3: return "F8_E4M3";
        default:                  return NULL;
    }
}

static float st_fp8_e4m3_to_f32(uint8_t bits) {
    uint32_t sign = ((uint32_t)(bits & 0x80u)) << 24u;
    uint32_t exp  = ((uint32_t)bits >> 3u) & 0xFu;
    uint32_t mant = (uint32_t)bits & 0x7u;
    if (exp == 0u) {
        if (mant == 0u) return 0.0f;
        float v = (float)mant * 0.001953125f;
        return sign ? -v : v;
    }
    if (exp == 15u && mant == 7u) return 0.0f;
    uint32_t fbits = sign | ((exp + 120u) << 23u) | (mant << 20u);
    float f = 0.0f;
    memcpy(&f, &fbits, sizeof(float));
    return f;
}

static int st_decode_slice_to_f32(float *dst, size_t count, const uint8_t *src,
                                  size_t nbytes, kont_dtype_t src_dt) {
    if (src_dt == KONT_DTYPE_F32) {
        if (nbytes != count * 4u) return 0;
        memcpy(dst, src, nbytes);
        return 1;
    }
    if (src_dt == KONT_DTYPE_F16) {
        if (nbytes != count * 2u) return 0;
        const uint16_t *h = (const uint16_t *)src;
        for (size_t i = 0; i < count; ++i) dst[i] = kont_f16_to_f32(h[i]);
        return 1;
    }
    if (src_dt == KONT_DTYPE_BF16) {
        if (nbytes != count * 2u) return 0;
        const uint16_t *b = (const uint16_t *)src;
        for (size_t i = 0; i < count; ++i) dst[i] = kont_bf16_to_f32(b[i]);
        return 1;
    }
    if (src_dt == KONT_DTYPE_FP8_E4M3) {
        if (nbytes != count) return 0;
        for (size_t i = 0; i < count; ++i) dst[i] = st_fp8_e4m3_to_f32(src[i]);
        return 1;
    }
    return 0;
}

static int st_quantize_f32_to_split_soa_q4(const float *src, uint32_t rows, uint32_t cols, uint8_t *dst) {
    if (!src || !dst || (cols & 31u) != 0u) return 0;
    uint32_t nb = cols / 32u;
    size_t qs_off = kont_q4_qs_bytes(rows, cols);
    uint32_t *qs_u32 = (uint32_t *)dst;
    uint16_t *scales = (uint16_t *)(dst + qs_off);
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t b = 0u; b < nb; ++b) {
            const float *x = src + (size_t)r * cols + (size_t)b * 32u;
            float amax = 0.0f;
            for (uint32_t i = 0u; i < 32u; ++i) {
                float a = fabsf(x[i]);
                if (a > amax) amax = a;
            }
            uint16_t d16 = kont_pack_f16(amax / 7.0f);
            scales[(size_t)r * nb + b] = d16;
            float df = kont_f16_to_f32(d16);
            float inv = (df > 0.0f) ? (1.0f / df) : 0.0f;
            uint32_t *out4 = qs_u32 + ((size_t)r * nb + b) * 4u;
            for (uint32_t w = 0u; w < 4u; ++w) {
                uint32_t packed = 0u;
                for (uint32_t j = 0u; j < 8u; ++j) {
                    int v = (int)lrintf(x[w * 8u + j] * inv) + 8;
                    if (v < 0) v = 0;
                    if (v > 15) v = 15;
                    packed |= ((uint32_t)(v & 0xFu)) << (j * 4u);
                }
                out4[w] = packed;
            }
        }
    }
    return 1;
}

static int st_pack_f32_into_wt(kont_weight_tensor_t *wt, const float *f32_src,
                               uint32_t rows, uint32_t cols, kont_dtype_t target_dt) {
    size_t nbytes = (target_dt == KONT_DTYPE_Q4_0)
        ? kont_q4_matrix_bytes(rows, cols)
        : kont_dtype_matrix_bytes(target_dt, rows, cols);
    if (nbytes == 0u) return 0;
    uint8_t *buf = kont_alloc_aligned_u8(nbytes);
    if (!buf) return 0;
    int ok = (target_dt == KONT_DTYPE_Q4_0)
        ? st_quantize_f32_to_split_soa_q4(f32_src, rows, cols, buf)
        : kont_quantize_f32_to_dtype(f32_src, rows, cols, target_dt, buf);
    if (!ok) { free(buf); return 0; }
    wt->data = buf; wt->byte_len = nbytes; wt->rows = rows; wt->cols = cols;
    wt->dtype = target_dt; wt->owned = 1u;
    return 1;
}

static int st_load_raw_slice_into_wt(kont_weight_tensor_t *wt,
                                     const uint8_t *src, size_t nbytes, kont_dtype_t src_dt,
                                     uint32_t rows, uint32_t cols, kont_dtype_t target_dt) {
    if (src_dt == target_dt) {
        size_t need = kont_dtype_matrix_bytes(target_dt, rows, cols);
        if (need == 0u || nbytes != need) return 0;
        uint8_t *buf = kont_alloc_aligned_u8(need);
        if (!buf) return 0;
        memcpy(buf, src, need);
        wt->data = buf; wt->byte_len = need; wt->rows = rows; wt->cols = cols;
        wt->dtype = target_dt; wt->owned = 1u;
        return 1;
    }
    size_t elems = (size_t)rows * cols;
    float *tmp = (float *)malloc(elems * sizeof(float));
    if (!tmp) return 0;
    int ok = st_decode_slice_to_f32(tmp, elems, src, nbytes, src_dt) &&
             st_pack_f32_into_wt(wt, tmp, rows, cols, target_dt);
    free(tmp);
    return ok;
}

static int st_load_matrix_wt(const kont_hf_shards_t *hs, const char *tname,
                             kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols,
                             kont_dtype_t target_dt) {
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    kont_dtype_t src_dt = KONT_DTYPE_F32;
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
        !st_dtype_str_to_kont(dstr, &src_dt) ||
        s1 < s0 || s1 > hs->shards[sh].data_size) {
        return 0;
    }
    return st_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                     rows, cols, target_dt);
}

static int st_load_vec_f32(const kont_hf_shards_t *hs, const char *tname, float *dst, uint32_t len) {
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) return 0;
    return kont_load_tensor_f32_from_mmap(dst, len, hs->shards[sh].data_base,
                                          hs->shards[sh].data_size, dstr, s0, s1);
}

/* Load either 3D stacked `mlp.experts.<proj>_proj.weight` OR per-expert
 * `mlp.experts.{e}.<proj>_proj.weight` (`e = 0..E-1`) into `wt` (Lean Thm 112). */
static int st_load_moe_expert_wt(const kont_hf_shards_t *hs, uint32_t layer, const char *proj,
                                 kont_weight_tensor_t *wt, uint32_t n_experts,
                                 uint32_t rows_per_exp, uint32_t cols, kont_dtype_t target_dt) {
    char tname[160];
    snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.%s_proj.weight", layer, proj);
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    if (kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
        kont_dtype_t src_dt = KONT_DTYPE_F32;
        if (!st_dtype_str_to_kont(dstr, &src_dt) || s1 < s0 || s1 > hs->shards[sh].data_size) return 0;
        return st_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                         n_experts * rows_per_exp, cols, target_dt);
    }

    size_t exp_elems = (size_t)rows_per_exp * cols;
    size_t tot_rows  = (size_t)n_experts * rows_per_exp;
    /* Check first expert dtype for lossless raw-copy fast-path */
    snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.0.%s_proj.weight", layer, proj);
    kont_dtype_t first_dt = KONT_DTYPE_F32;
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
        !st_dtype_str_to_kont(dstr, &first_dt)) {
        return 0;
    }

    if (first_dt == target_dt) {
        size_t exp_bytes = kont_dtype_matrix_bytes(target_dt, rows_per_exp, cols);
        if (exp_bytes == 0u) return 0;
        uint8_t *buf = kont_alloc_aligned_u8((size_t)n_experts * exp_bytes);
        if (!buf) return 0;
        for (uint32_t e = 0u; e < n_experts; ++e) {
            kont_dtype_t edt = KONT_DTYPE_F32;
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.%u.%s_proj.weight", layer, e, proj);
            if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
                !st_dtype_str_to_kont(dstr, &edt) || edt != target_dt ||
                s1 < s0 || s1 > hs->shards[sh].data_size || (s1 - s0) != exp_bytes) {
                free(buf);
                return 0;
            }
            memcpy(buf + (size_t)e * exp_bytes, hs->shards[sh].data_base + s0, exp_bytes);
        }
        wt->data = buf; wt->byte_len = (size_t)n_experts * exp_bytes;
        wt->rows = (uint32_t)tot_rows; wt->cols = cols; wt->dtype = target_dt; wt->owned = 1u;
        return 1;
    }

    float *tmp = (float *)malloc(tot_rows * cols * sizeof(float));
    if (!tmp) return 0;
    int ok = 1;
    for (uint32_t e = 0u; ok && e < n_experts; ++e) {
        kont_dtype_t edt = KONT_DTYPE_F32;
        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.%u.%s_proj.weight", layer, e, proj);
        if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
            !st_dtype_str_to_kont(dstr, &edt) || s1 < s0 || s1 > hs->shards[sh].data_size ||
            !st_decode_slice_to_f32(tmp + (size_t)e * exp_elems, exp_elems,
                                    hs->shards[sh].data_base + s0, s1 - s0, edt)) {
            ok = 0;
        }
    }
    if (ok) ok = st_pack_f32_into_wt(wt, tmp, (uint32_t)tot_rows, cols, target_dt);
    free(tmp);
    return ok;
}

/* =========================================================================
 * 3. Frontier HuggingFace Safetensors MLA / DSA / Sparse MoE Loader
 * ========================================================================= */

kont_model_t *kont_load_hf_dir_mla_moe(const char *model_dir, kont_dtype_t target_dtype,
                                       uint32_t tokens_per_block) {
    if (!model_dir || tokens_per_block == 0u) return NULL;
    char *cfg = st_read_config_json(model_dir);
    if (!cfg) return NULL;

    uint32_t n_layers = 0u, H = 0u, n_heads = 0u, n_kv_heads = 0u, ffn_dim = 0u, vocab = 0u;
    uint32_t tie_emb = 0u, rope_neox = 1u;
    float rms_eps = 1e-6f, rope_theta = 10000.0f;
    uint32_t r_kv = 0u, d_nope = 0u, d_rope = 0u, d_v = 0u, sparse_topk = 0u;
    uint32_t n_exp = 0u, k_tok = 0u, moe_ffn = 0u, sh_ffn = 0u, n_sh = 0u, routing_kind = 0u;
    char sfunc[32] = "";

    int ok = st_json_get_u32(cfg, "num_hidden_layers", &n_layers) &&
             st_json_get_u32(cfg, "hidden_size", &H) &&
             st_json_get_u32(cfg, "num_attention_heads", &n_heads) &&
             st_json_get_u32(cfg, "vocab_size", &vocab);
    if (!st_json_get_u32(cfg, "num_key_value_heads", &n_kv_heads)) n_kv_heads = n_heads;
    (void)st_json_get_u32(cfg, "intermediate_size", &ffn_dim);
    (void)st_json_get_f32(cfg, "rms_norm_eps", &rms_eps);
    (void)st_json_get_f32(cfg, "rope_theta", &rope_theta);
    (void)st_json_get_bool(cfg, "tie_word_embeddings", &tie_emb);
    (void)st_json_get_bool(cfg, "rope_neox", &rope_neox);

    (void)st_json_get_u32(cfg, "kv_lora_rank", &r_kv);
    (void)st_json_get_u32(cfg, "qk_nope_head_dim", &d_nope);
    (void)st_json_get_u32(cfg, "qk_rope_head_dim", &d_rope);
    (void)st_json_get_u32(cfg, "v_head_dim", &d_v);
    (void)st_json_get_u32(cfg, "mla_sparse_topk_blocks", &sparse_topk);

    if (!st_json_get_u32(cfg, "n_routed_experts", &n_exp)) {
        if (!st_json_get_u32(cfg, "num_experts", &n_exp)) {
            (void)st_json_get_u32(cfg, "num_local_experts", &n_exp);
        }
    }
    (void)st_json_get_u32(cfg, "num_experts_per_tok", &k_tok);
    (void)st_json_get_u32(cfg, "moe_intermediate_size", &moe_ffn);
    if (!st_json_get_u32(cfg, "shared_intermediate_size", &sh_ffn)) {
        if (st_json_get_u32(cfg, "n_shared_experts", &n_sh) && n_sh > 0u) sh_ffn = n_sh * moe_ffn;
    }
    if (st_json_get_str(cfg, "scoring_func", sfunc, sizeof(sfunc))) {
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

    /* If target_dtype is AUTO/F32 or unsupported, inspect first tensor dtype cleanly */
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
          st_load_matrix_wt(&hs, "model.embed_tokens.weight", &m->wt_tok_embed, vocab, H, dt) &&
          st_load_vec_f32(&hs, "model.norm.weight", m->rms_final, H));
    if (ok) {
        uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
        if (kont_hf_shards_find(&hs, "lm_head.weight", &sh, dstr, &s0, &s1)) {
            ok = st_load_matrix_wt(&hs, "lm_head.weight", &m->wt_lm_head, vocab, H, dt);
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
        if (!st_load_vec_f32(&hs, tname, lw->rms_att, H)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "model.layers.%u.post_attention_layernorm.weight", l);
        if (!st_load_vec_f32(&hs, tname, lw->rms_ffn, H)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.o_proj.weight", l);
        if (!st_load_matrix_wt(&hs, tname, &lw->wt_o, H, H, dt)) { ok = 0; break; }

        if (is_mla) {
            lw->mla_kv_norm = kont_alloc_aligned_f32(r_kv);
            if (!lw->mla_kv_norm) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight", l);
            if (!st_load_matrix_wt(&hs, tname, &lw->wt_mla_q, n_heads * q_hd, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_a_layernorm.weight", l);
            if (!st_load_vec_f32(&hs, tname, lw->mla_kv_norm, r_kv)) { ok = 0; break; }

            /* Merged `kv_a_proj_with_mqa` ([r_kv + d_rope, H]) OR split `kv_a_proj` + `k_rope_proj` */
            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_a_proj_with_mqa.weight", l);
            if (kont_hf_shards_find(&hs, tname, &sh, dstr, &s0, &s1)) {
                kont_dtype_t sdt = KONT_DTYPE_F32;
                if (!st_dtype_str_to_kont(dstr, &sdt) || s1 < s0 || s1 > hs.shards[sh].data_size) { ok = 0; break; }
                size_t row_b = kont_dtype_matrix_bytes(sdt, 1u, H);
                if (row_b == 0u || (s1 - s0) != (size_t)(r_kv + d_rope) * row_b) { ok = 0; break; }
                const uint8_t *base = hs.shards[sh].data_base + s0;
                if (!st_load_raw_slice_into_wt(&lw->wt_mla_dkv, base, (size_t)r_kv * row_b, sdt, r_kv, H, dt) ||
                    !st_load_raw_slice_into_wt(&lw->wt_mla_kr, base + (size_t)r_kv * row_b, (size_t)d_rope * row_b, sdt, d_rope, H, dt)) {
                    ok = 0; break;
                }
            } else {
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_a_proj.weight", l);
                if (!st_load_matrix_wt(&hs, tname, &lw->wt_mla_dkv, r_kv, H, dt)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_rope_proj.weight", l);
                if (!st_load_matrix_wt(&hs, tname, &lw->wt_mla_kr, d_rope, H, dt)) { ok = 0; break; }
            }

            /* Merged `kv_b_proj` ([n_heads * (d_nope + d_v), r_kv]) OR split `k_b_proj` + `v_b_proj` */
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_b_proj.weight", l);
            if (kont_hf_shards_find(&hs, tname, &sh, dstr, &s0, &s1)) {
                kont_dtype_t sdt = KONT_DTYPE_F32;
                if (!st_dtype_str_to_kont(dstr, &sdt) || s1 < s0 || s1 > hs.shards[sh].data_size) { ok = 0; break; }
                uint32_t hd_tot = d_nope + d_v;
                size_t row_b = kont_dtype_matrix_bytes(sdt, 1u, r_kv);
                if (row_b == 0u || (s1 - s0) != (size_t)n_heads * hd_tot * row_b) { ok = 0; break; }
                const uint8_t *base = hs.shards[sh].data_base + s0;
                uint8_t *raw_uk = (uint8_t *)malloc((size_t)n_heads * d_nope * row_b);
                uint8_t *raw_uv = (uint8_t *)malloc((size_t)n_heads * d_v    * row_b);
                if (!raw_uk || !raw_uv) { free(raw_uk); free(raw_uv); ok = 0; break; }
                for (uint32_t h = 0u; h < n_heads; ++h) {
                    const uint8_t *hsrc = base + (size_t)h * hd_tot * row_b;
                    memcpy(raw_uk + (size_t)h * d_nope * row_b, hsrc, (size_t)d_nope * row_b);
                    memcpy(raw_uv + (size_t)h * d_v    * row_b, hsrc + (size_t)d_nope * row_b, (size_t)d_v * row_b);
                }
                int sp_ok = st_load_raw_slice_into_wt(&lw->wt_mla_uk, raw_uk, (size_t)n_heads * d_nope * row_b, sdt, n_heads * d_nope, r_kv, dt) &&
                            st_load_raw_slice_into_wt(&lw->wt_mla_uv, raw_uv, (size_t)n_heads * d_v    * row_b, sdt, n_heads * d_v,    r_kv, dt);
                free(raw_uk);
                free(raw_uv);
                if (!sp_ok) { ok = 0; break; }
            } else {
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_b_proj.weight", l);
                if (!st_load_matrix_wt(&hs, tname, &lw->wt_mla_uk, n_heads * d_nope, r_kv, dt)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_b_proj.weight", l);
                if (!st_load_matrix_wt(&hs, tname, &lw->wt_mla_uv, n_heads * d_v, r_kv, dt)) { ok = 0; break; }
            }
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight", l);
            if (!st_load_matrix_wt(&hs, tname, &lw->wt_q, H, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.weight", l);
            if (!st_load_matrix_wt(&hs, tname, &lw->wt_k, m->kv_dim, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.weight", l);
            if (!st_load_matrix_wt(&hs, tname, &lw->wt_v, m->kv_dim, H, dt)) { ok = 0; break; }

            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_norm.weight", l);
            if (kont_hf_shards_find(&hs, tname, &sh, dstr, &s0, &s1)) {
                m->has_qk_norm = 1u;
                lw->q_norm = kont_alloc_aligned_f32(m->head_dim);
                lw->k_norm = kont_alloc_aligned_f32(m->head_dim);
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_norm.weight", l);
                int qok = lw->q_norm && st_load_vec_f32(&hs, tname, lw->q_norm, m->head_dim);
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_norm.weight", l);
                int kok = lw->k_norm && st_load_vec_f32(&hs, tname, lw->k_norm, m->head_dim);
                if (!qok || !kok) { ok = 0; break; }
            }
        }

        if (is_moe) {
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate.weight", l);
            if (!st_load_matrix_wt(&hs, tname, &lw->wt_moe_router, n_exp, H, KONT_DTYPE_F32)) { ok = 0; break; }
            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
            if (kont_hf_shards_find(&hs, tname, &sh, dstr, &s0, &s1)) {
                lw->moe_router_bias = kont_alloc_aligned_f32(n_exp);
                if (!lw->moe_router_bias || !st_load_vec_f32(&hs, tname, lw->moe_router_bias, n_exp)) { ok = 0; break; }
            }
            if (!st_load_moe_expert_wt(&hs, l, "gate", &lw->wt_moe_gate, n_exp, moe_ffn, H, dt) ||
                !st_load_moe_expert_wt(&hs, l, "up",   &lw->wt_moe_up,   n_exp, moe_ffn, H, dt) ||
                !st_load_moe_expert_wt(&hs, l, "down", &lw->wt_moe_down, n_exp, H, moe_ffn, dt)) {
                ok = 0; break;
            }
            if (sh_ffn > 0u) {
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.gate_proj.weight", l);
                if (!st_load_matrix_wt(&hs, tname, &lw->wt_moe_sh_gate, sh_ffn, H, dt)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.up_proj.weight", l);
                if (!st_load_matrix_wt(&hs, tname, &lw->wt_moe_sh_up,   sh_ffn, H, dt)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.down_proj.weight", l);
                if (!st_load_matrix_wt(&hs, tname, &lw->wt_moe_sh_down, H, sh_ffn, dt)) { ok = 0; break; }
            }
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate_proj.weight", l);
            if (!st_load_matrix_wt(&hs, tname, &lw->wt_gate, ffn_dim, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.up_proj.weight", l);
            if (!st_load_matrix_wt(&hs, tname, &lw->wt_up, ffn_dim, H, dt)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.down_proj.weight", l);
            if (!st_load_matrix_wt(&hs, tname, &lw->wt_down, H, ffn_dim, dt)) { ok = 0; break; }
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
 * 4. Frontier HuggingFace Safetensors Directory Exporter (`config.json` +
 *    `model.safetensors`, F32 / F16 / BF16 / FP8_E4M3)
 * ========================================================================= */

typedef struct {
    char     name[160];
    char     dtype[16];
    uint32_t rank;
    size_t   shape[3];
    uint8_t *buf;
    size_t   nbytes;
} st_wr_entry_t;

static int st_push_vec_f32(st_wr_entry_t *arr, size_t *ne, const char *name, const float *src, uint32_t len) {
    if (!src) return 0;
    st_wr_entry_t *e = &arr[*ne];
    snprintf(e->name, sizeof(e->name), "%s", name);
    snprintf(e->dtype, sizeof(e->dtype), "F32");
    e->rank = 1u; e->shape[0] = len; e->nbytes = (size_t)len * sizeof(float);
    e->buf = (uint8_t *)malloc(e->nbytes);
    if (!e->buf) return 0;
    memcpy(e->buf, src, e->nbytes);
    (*ne)++;
    return 1;
}

static int st_push_mat(st_wr_entry_t *arr, size_t *ne, const char *name,
                       const float *src, uint32_t rows, uint32_t cols, kont_dtype_t dt) {
    const char *ds = kont_dtype_to_st_str(dt);
    if (!src || !ds) return 0;
    size_t nb = kont_dtype_matrix_bytes(dt, rows, cols);
    if (nb == 0u) return 0;
    st_wr_entry_t *e = &arr[*ne];
    snprintf(e->name, sizeof(e->name), "%s", name);
    snprintf(e->dtype, sizeof(e->dtype), "%s", ds);
    e->rank = 2u; e->shape[0] = rows; e->shape[1] = cols; e->nbytes = nb;
    e->buf = (uint8_t *)malloc(nb);
    if (!e->buf) return 0;
    if (!kont_quantize_f32_to_dtype(src, rows, cols, dt, e->buf)) {
        free(e->buf); e->buf = NULL; return 0;
    }
    (*ne)++;
    return 1;
}

int32_t kont_model_save_safetensors_dir(const kont_model_t *m, const char *out_dir, int32_t target_dtype) {
    if (!m || !out_dir || !m->tok_embed || !m->rms_final) return 0;
    kont_dtype_t dt = (kont_dtype_t)target_dtype;
    if (!kont_dtype_to_st_str(dt)) return 0;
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
    st_wr_entry_t *entries = (st_wr_entry_t *)calloc(max_e, sizeof(st_wr_entry_t));
    if (!entries) return 0;
    size_t ne = 0u;
    int ok = 1;
    ok = ok && st_push_mat(entries, &ne, "model.embed_tokens.weight", m->tok_embed, m->vocab_size, m->hidden_dim, dt);
    ok = ok && st_push_vec_f32(entries, &ne, "model.norm.weight", m->rms_final, m->hidden_dim);
    if (!m->tie_word_embeddings && m->lm_head && m->lm_head != m->tok_embed) {
        ok = ok && st_push_mat(entries, &ne, "lm_head.weight", m->lm_head, m->vocab_size, m->hidden_dim, dt);
    }

    char nm[160];
    for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        snprintf(nm, sizeof(nm), "model.layers.%u.input_layernorm.weight", l);          ok = ok && st_push_vec_f32(entries, &ne, nm, lw->rms_att, m->hidden_dim);
        snprintf(nm, sizeof(nm), "model.layers.%u.post_attention_layernorm.weight", l); ok = ok && st_push_vec_f32(entries, &ne, nm, lw->rms_ffn, m->hidden_dim);
        snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj.weight", l);         ok = ok && st_push_mat(entries, &ne, nm, lw->wo, m->hidden_dim, m->hidden_dim, dt);

        if (is_mla) {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj.weight", l);
            ok = ok && st_push_mat(entries, &ne, nm, lw->mla_w_q, m->n_heads * q_hd, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_layernorm.weight", l);
            ok = ok && st_push_vec_f32(entries, &ne, nm, lw->mla_kv_norm, m->mla_kv_lora_rank);

            /* Emit frontier merged `kv_a_proj_with_mqa` ([r_kv + d_rope, H]) */
            size_t kva_elems = (size_t)(m->mla_kv_lora_rank + m->mla_qk_rope_dim) * m->hidden_dim;
            float *kva = (float *)malloc(kva_elems * sizeof(float));
            if (!kva) { ok = 0; break; }
            memcpy(kva, lw->mla_w_dkv, (size_t)m->mla_kv_lora_rank * m->hidden_dim * sizeof(float));
            memcpy(kva + (size_t)m->mla_kv_lora_rank * m->hidden_dim, lw->mla_w_kr, (size_t)m->mla_qk_rope_dim * m->hidden_dim * sizeof(float));
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.kv_a_proj_with_mqa.weight", l);
            ok = ok && st_push_mat(entries, &ne, nm, kva, m->mla_kv_lora_rank + m->mla_qk_rope_dim, m->hidden_dim, dt);
            free(kva);

            /* Emit frontier merged `kv_b_proj` ([n_heads * (d_nope + d_v), r_kv]) */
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
            ok = ok && st_push_mat(entries, &ne, nm, kvb, m->n_heads * hd_tot, m->mla_kv_lora_rank, dt);
            free(kvb);
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj.weight", l); ok = ok && st_push_mat(entries, &ne, nm, lw->wq, m->hidden_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_proj.weight", l); ok = ok && st_push_mat(entries, &ne, nm, lw->wk, m->kv_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.v_proj.weight", l); ok = ok && st_push_mat(entries, &ne, nm, lw->wv, m->kv_dim, m->hidden_dim, dt);
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_norm.weight", l); ok = ok && st_push_vec_f32(entries, &ne, nm, lw->q_norm, m->head_dim);
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_norm.weight", l); ok = ok && st_push_vec_f32(entries, &ne, nm, lw->k_norm, m->head_dim);
            }
        }

        if (is_moe) {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.weight", l);
            ok = ok && st_push_mat(entries, &ne, nm, lw->moe_router, m->n_routed_experts, m->hidden_dim, KONT_DTYPE_F32);
            if (lw->moe_router_bias) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
                ok = ok && st_push_vec_f32(entries, &ne, nm, lw->moe_router_bias, m->n_routed_experts);
            }
            for (uint32_t e = 0u; ok && e < m->n_routed_experts; ++e) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.gate_proj.weight", l, e);
                ok = ok && st_push_mat(entries, &ne, nm, lw->moe_w_gate + (size_t)e * m->moe_ffn_dim * m->hidden_dim, m->moe_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.up_proj.weight", l, e);
                ok = ok && st_push_mat(entries, &ne, nm, lw->moe_w_up   + (size_t)e * m->moe_ffn_dim * m->hidden_dim, m->moe_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.down_proj.weight", l, e);
                ok = ok && st_push_mat(entries, &ne, nm, lw->moe_w_down + (size_t)e * m->hidden_dim  * m->moe_ffn_dim, m->hidden_dim, m->moe_ffn_dim, dt);
            }
            if (m->shared_ffn_dim > 0u && lw->moe_sh_gate && lw->moe_sh_up && lw->moe_sh_down) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_experts.gate_proj.weight", l);
                ok = ok && st_push_mat(entries, &ne, nm, lw->moe_sh_gate, m->shared_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_experts.up_proj.weight", l);
                ok = ok && st_push_mat(entries, &ne, nm, lw->moe_sh_up,   m->shared_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_experts.down_proj.weight", l);
                ok = ok && st_push_mat(entries, &ne, nm, lw->moe_sh_down, m->hidden_dim, m->shared_ffn_dim, dt);
            }
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate_proj.weight", l); ok = ok && st_push_mat(entries, &ne, nm, lw->w_gate, m->ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.up_proj.weight", l);   ok = ok && st_push_mat(entries, &ne, nm, lw->w_up,   m->ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.down_proj.weight", l); ok = ok && st_push_mat(entries, &ne, nm, lw->w_down, m->hidden_dim, m->ffn_dim, dt);
        }
    }

    size_t hdr_cap = ne * 256u + 512u;
    char *hdr = ok ? (char *)malloc(hdr_cap) : NULL;
    if (!hdr) ok = 0;
    size_t pos = 0u;
    if (ok) {
        pos = (size_t)snprintf(hdr, hdr_cap, "{");
        size_t off = 0u;
        for (size_t i = 0u; i < ne; ++i) {
            if (i > 0u) pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, ",");
            if (entries[i].rank == 2u) {
                pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                    "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu,%zu],\"data_offsets\":[%zu,%zu]}",
                    entries[i].name, entries[i].dtype, entries[i].shape[0], entries[i].shape[1],
                    off, off + entries[i].nbytes);
            } else {
                pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                    "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu],\"data_offsets\":[%zu,%zu]}",
                    entries[i].name, entries[i].dtype, entries[i].shape[0],
                    off, off + entries[i].nbytes);
            }
            off += entries[i].nbytes;
        }
        pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, "}");
    }

    char spath[1024];
    snprintf(spath, sizeof(spath), "%s/model.safetensors", out_dir);
    FILE *fp = ok ? fopen(spath, "wb") : NULL;
    if (!fp) ok = 0;
    if (ok) {
        uint64_t hdr_len = (uint64_t)pos;
        ok = (fwrite(&hdr_len, sizeof(uint64_t), 1u, fp) == 1u) &&
             (fwrite(hdr, 1u, pos, fp) == pos);
        for (size_t i = 0u; ok && i < ne; ++i) {
            if (fwrite(entries[i].buf, 1u, entries[i].nbytes, fp) != entries[i].nbytes) ok = 0;
        }
        fclose(fp);
    }

    free(hdr);
    for (size_t i = 0u; i < ne; ++i) free(entries[i].buf);
    free(entries);
    return ok ? 1 : 0;
}

/* =========================================================================
 * 5. Safetensors == GGUF Format-Invariant 0-ULP Verifier (CPU & Metal)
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

    kont_dtype_t save_st_dt = kont_dtype_to_st_str(dt) ? dt : KONT_DTYPE_F32;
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
    /* Verify both native HF formats (F32/F16/BF16/FP8_E4M3) and on-the-fly
     * quantized loading (Q8_0/Q4_0/Q4_K_M/Q6_K) match GGUF bit-for-bit! */
    static const kont_dtype_t dtypes[] = {
        KONT_DTYPE_F32,
        KONT_DTYPE_F16,
        KONT_DTYPE_BF16,
        KONT_DTYPE_FP8_E4M3,
        KONT_DTYPE_Q8_0,
        KONT_DTYPE_Q4_0,
        KONT_DTYPE_Q4_K_M,
        KONT_DTYPE_Q6_K
    };
    const size_t nd = sizeof(dtypes) / sizeof(dtypes[0]);
    for (size_t i = 0u; i < nd; ++i) {
        if (!verify_st_vs_gguf_exact(backend_name, 1, dtypes[i], (uint32_t)(i * 2u + 1u))) return 0;
        if (!verify_st_vs_gguf_exact(backend_name, 0, dtypes[i], (uint32_t)(i * 2u + 2u))) return 0;
    }
    return 1;
}
