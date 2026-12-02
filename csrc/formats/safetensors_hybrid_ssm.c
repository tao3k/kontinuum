/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0026 HuggingFace `safetensors` Hybrid Gated DeltaNet SSM + GQA + Sparse MoE
 * Orthogonal Metadata Loader, Fused/Split QKV & 3D/Per-Expert MoE Weight Adapter,
 * Directory Writer, and Safetensors == GGUF Bit-Exact Conformance Verifier
 * (Quint Spec #34; Lean 4 Theorem 123).
 *
 * Zero hardcoded model-family presets: layer topology (`layer_types[]`,
 * `ssm_layer_kinds`, or `full_attention_interval`) and SSM/GQA/MoE dimensions
 * are decoded strictly from orthogonal `config.json` capability keys.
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
 * 1. Orthogonal `config.json` Capability & Schedule Parser
 * ========================================================================= */

static int ssm_json_get_u32(const char *json, const char *key, uint32_t *out) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    *out = (uint32_t)strtoul(c + 1, NULL, 10);
    return 1;
}

static int ssm_json_get_f32(const char *json, const char *key, float *out) {
    char needle[96];
    snprintf(needle, sizeof(needle), "\"%s\"", key);
    const char *p = strstr(json, needle);
    if (!p) return 0;
    const char *c = strchr(p + strlen(needle), ':');
    if (!c) return 0;
    *out = (float)strtod(c + 1, NULL);
    return 1;
}

static int ssm_json_get_bool(const char *json, const char *key, uint32_t *out) {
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

static int ssm_json_get_str(const char *json, const char *key, char *out, size_t cap) {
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

static char *ssm_read_config_json(const char *model_dir) {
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

static int ssm_parse_layer_types_array(const char *cfg, uint32_t n_layers, uint8_t *kinds) {
    const char *p = strstr(cfg, "\"layer_types\"");
    if (!p) return 0;
    const char *lb = strchr(p, '[');
    const char *rb = lb ? strchr(lb, ']') : NULL;
    if (!lb || !rb) return 0;
    const char *cur = lb + 1;
    uint32_t count = 0u;
    while (cur < rb) {
        const char *q1 = strchr(cur, '"');
        if (!q1 || q1 >= rb) break;
        const char *q2 = strchr(q1 + 1, '"');
        if (!q2 || q2 >= rb) return 0;
        if (count >= n_layers) return 0;
        size_t len = (size_t)(q2 - (q1 + 1));
        if ((len == 16u && memcmp(q1 + 1, "linear_attention", 16u) == 0) ||
            (len == 3u  && memcmp(q1 + 1, "ssm", 3u) == 0) ||
            (len == 8u  && memcmp(q1 + 1, "deltanet", 8u) == 0)) {
            kinds[count++] = (uint8_t)KONT_LAYER_DELTANET_SSM;
        } else if ((len == 14u && memcmp(q1 + 1, "full_attention", 14u) == 0) ||
                   (len == 9u  && memcmp(q1 + 1, "attention", 9u) == 0) ||
                   (len == 3u  && memcmp(q1 + 1, "gqa", 3u) == 0)) {
            kinds[count++] = (uint8_t)KONT_LAYER_ATTN_GQA;
        } else {
            return 0;
        }
        cur = q2 + 1;
    }
    return (count == n_layers) ? 1 : 0;
}

int kont_hf_dir_is_hybrid_ssm(const char *model_dir) {
    char *cfg = ssm_read_config_json(model_dir);
    if (!cfg) return 0;
    uint32_t v = 0u;
    int yes = (ssm_json_get_u32(cfg, "linear_num_value_heads", &v) && v > 0u) ||
              (ssm_json_get_u32(cfg, "ssm_n_heads", &v) && v > 0u) ||
              (ssm_json_get_u32(cfg, "ssm_head_count", &v) && v > 0u) ||
              (strstr(cfg, "\"layer_types\"") != NULL &&
               (strstr(cfg, "\"linear_attention\"") != NULL || strstr(cfg, "\"ssm\"") != NULL));
    free(cfg);
    return yes ? 1 : 0;
}

/* =========================================================================
 * 2. Typed Tensor Decode, Direct Copy & Canonical 8-Dtype Packing
 * ========================================================================= */

static int ssm_dtype_str_to_kont(const char *s, kont_dtype_t *out) {
    if (strcmp(s, "F32") == 0)     { *out = KONT_DTYPE_F32;      return 1; }
    if (strcmp(s, "F16") == 0)     { *out = KONT_DTYPE_F16;      return 1; }
    if (strcmp(s, "BF16") == 0)    { *out = KONT_DTYPE_BF16;     return 1; }
    if (strcmp(s, "F8_E4M3") == 0) { *out = KONT_DTYPE_FP8_E4M3; return 1; }
    return 0;
}

static const char *ssm_kont_dtype_to_st_str(kont_dtype_t dt) {
    switch (dt) {
        case KONT_DTYPE_F32:      return "F32";
        case KONT_DTYPE_F16:      return "F16";
        case KONT_DTYPE_BF16:     return "BF16";
        case KONT_DTYPE_FP8_E4M3: return "F8_E4M3";
        default:                  return NULL;
    }
}

static float ssm_fp8_e4m3_to_f32(uint8_t bits) {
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

static int ssm_decode_slice_to_f32(float *dst, size_t count, const uint8_t *src,
                                   size_t nbytes, kont_dtype_t src_dt) {
    if (src_dt == KONT_DTYPE_F32) {
        if (nbytes != count * 4u) return 0;
        memcpy(dst, src, nbytes);
        return 1;
    }
    if (src_dt == KONT_DTYPE_F16) {
        if (nbytes != count * 2u) return 0;
        const uint16_t *h = (const uint16_t *)src;
        for (size_t i = 0u; i < count; ++i) dst[i] = kont_f16_to_f32(h[i]);
        return 1;
    }
    if (src_dt == KONT_DTYPE_BF16) {
        if (nbytes != count * 2u) return 0;
        const uint16_t *b = (const uint16_t *)src;
        for (size_t i = 0u; i < count; ++i) dst[i] = kont_bf16_to_f32(b[i]);
        return 1;
    }
    if (src_dt == KONT_DTYPE_FP8_E4M3) {
        if (nbytes != count) return 0;
        for (size_t i = 0u; i < count; ++i) dst[i] = ssm_fp8_e4m3_to_f32(src[i]);
        return 1;
    }
    return 0;
}

static int ssm_quantize_f32_to_split_soa_q4(const float *src, uint32_t rows, uint32_t cols, uint8_t *dst) {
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

static int ssm_pack_f32_into_wt(kont_weight_tensor_t *wt, const float *f32_src,
                                uint32_t rows, uint32_t cols, kont_dtype_t target_dt) {
    size_t nbytes = (target_dt == KONT_DTYPE_Q4_0)
        ? kont_q4_matrix_bytes(rows, cols)
        : kont_dtype_matrix_bytes(target_dt, rows, cols);
    if (nbytes == 0u) return 0;
    uint8_t *buf = kont_alloc_aligned_u8(nbytes);
    if (!buf) return 0;
    int ok = (target_dt == KONT_DTYPE_Q4_0)
        ? ssm_quantize_f32_to_split_soa_q4(f32_src, rows, cols, buf)
        : kont_quantize_f32_to_dtype(f32_src, rows, cols, target_dt, buf);
    if (!ok) { free(buf); return 0; }
    wt->data = buf; wt->byte_len = nbytes; wt->rows = rows; wt->cols = cols;
    wt->dtype = target_dt; wt->owned = 1u;
    return 1;
}

static int ssm_load_raw_slice_into_wt(kont_weight_tensor_t *wt,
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
    int ok = ssm_decode_slice_to_f32(tmp, elems, src, nbytes, src_dt) &&
             ssm_pack_f32_into_wt(wt, tmp, rows, cols, target_dt);
    free(tmp);
    return ok;
}

static int ssm_load_matrix_wt(const kont_hf_shards_t *hs, const char *tname,
                              kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols,
                              kont_dtype_t target_dt) {
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    kont_dtype_t src_dt = KONT_DTYPE_F32;
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
        !ssm_dtype_str_to_kont(dstr, &src_dt) ||
        s1 < s0 || s1 > hs->shards[sh].data_size) {
        return 0;
    }
    return ssm_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                      rows, cols, target_dt);
}

static int ssm_load_vec_f32(const kont_hf_shards_t *hs, const char *tname, float *dst, uint32_t len) {
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) return 0;
    return kont_load_tensor_f32_from_mmap(dst, len, hs->shards[sh].data_base,
                                          hs->shards[sh].data_size, dstr, s0, s1);
}

/* Load either fused `linear_attn.in_proj_qkv.weight` OR split
 * `linear_attn.in_proj_{q,k,v}.weight` into canonical `[Q; K; V]` order (Lean Thm 123). */
static int ssm_load_qkv_wt(const kont_hf_shards_t *hs, uint32_t layer,
                           kont_weight_tensor_t *wt, uint32_t d_k, uint32_t d_v,
                           uint32_t H, kont_dtype_t target_dt) {
    const uint32_t d_qkv = 2u * d_k + d_v;
    char tname[160];
    snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.in_proj_qkv.weight", layer);
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    if (kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
        kont_dtype_t src_dt = KONT_DTYPE_F32;
        if (!ssm_dtype_str_to_kont(dstr, &src_dt) || s1 < s0 || s1 > hs->shards[sh].data_size) return 0;
        return ssm_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                          d_qkv, H, target_dt);
    }

    static const char *const k_parts[3] = { "q", "k", "v" };
    const uint32_t part_rows[3] = { d_k, d_k, d_v };
    uint32_t shs[3];
    size_t   offs0[3], offs1[3];
    kont_dtype_t dts[3];
    for (int p = 0; p < 3; ++p) {
        snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.in_proj_%s.weight", layer, k_parts[p]);
        if (!kont_hf_shards_find(hs, tname, &shs[p], dstr, &offs0[p], &offs1[p]) ||
            !ssm_dtype_str_to_kont(dstr, &dts[p]) ||
            offs1[p] < offs0[p] || offs1[p] > hs->shards[shs[p]].data_size) {
            return 0;
        }
    }

    if (dts[0] == target_dt && dts[1] == target_dt && dts[2] == target_dt) {
        size_t need_q = kont_dtype_matrix_bytes(target_dt, d_k, H);
        size_t need_v = kont_dtype_matrix_bytes(target_dt, d_v, H);
        size_t tot    = 2u * need_q + need_v;
        if (need_q == 0u || need_v == 0u ||
            (offs1[0] - offs0[0]) != need_q || (offs1[1] - offs0[1]) != need_q ||
            (offs1[2] - offs0[2]) != need_v) {
            return 0;
        }
        uint8_t *buf = kont_alloc_aligned_u8(tot);
        if (!buf) return 0;
        memcpy(buf,                 hs->shards[shs[0]].data_base + offs0[0], need_q);
        memcpy(buf + need_q,        hs->shards[shs[1]].data_base + offs0[1], need_q);
        memcpy(buf + 2u * need_q,   hs->shards[shs[2]].data_base + offs0[2], need_v);
        wt->data = buf; wt->byte_len = tot; wt->rows = d_qkv; wt->cols = H;
        wt->dtype = target_dt; wt->owned = 1u;
        return 1;
    }

    float *tmp = (float *)malloc((size_t)d_qkv * H * sizeof(float));
    if (!tmp) return 0;
    size_t row_off = 0u;
    int ok = 1;
    for (int p = 0; ok && p < 3; ++p) {
        size_t elems = (size_t)part_rows[p] * H;
        if (!ssm_decode_slice_to_f32(tmp + row_off * H, elems,
                                     hs->shards[shs[p]].data_base + offs0[p],
                                     offs1[p] - offs0[p], dts[p])) {
            ok = 0;
        }
        row_off += part_rows[p];
    }
    if (ok) ok = ssm_pack_f32_into_wt(wt, tmp, d_qkv, H, target_dt);
    free(tmp);
    return ok;
}

static int ssm_load_moe_expert_wt(const kont_hf_shards_t *hs, uint32_t layer, const char *proj,
                                  kont_weight_tensor_t *wt, uint32_t n_experts,
                                  uint32_t rows_per_exp, uint32_t cols, kont_dtype_t target_dt) {
    char tname[160];
    snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.%s_proj.weight", layer, proj);
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    if (kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
        kont_dtype_t src_dt = KONT_DTYPE_F32;
        if (!ssm_dtype_str_to_kont(dstr, &src_dt) || s1 < s0 || s1 > hs->shards[sh].data_size) return 0;
        return ssm_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                          n_experts * rows_per_exp, cols, target_dt);
    }

    size_t exp_elems = (size_t)rows_per_exp * cols;
    size_t tot_rows  = (size_t)n_experts * rows_per_exp;
    snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.0.%s_proj.weight", layer, proj);
    kont_dtype_t first_dt = KONT_DTYPE_F32;
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
        !ssm_dtype_str_to_kont(dstr, &first_dt)) {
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
                !ssm_dtype_str_to_kont(dstr, &edt) || edt != target_dt ||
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
            !ssm_dtype_str_to_kont(dstr, &edt) || s1 < s0 || s1 > hs->shards[sh].data_size ||
            !ssm_decode_slice_to_f32(tmp + (size_t)e * exp_elems, exp_elems,
                                     hs->shards[sh].data_base + s0, s1 - s0, edt)) {
            ok = 0;
        }
    }
    if (ok) ok = ssm_pack_f32_into_wt(wt, tmp, (uint32_t)tot_rows, cols, target_dt);
    free(tmp);
    return ok;
}

/* =========================================================================
 * 3. HuggingFace Safetensors Hybrid Gated DeltaNet SSM Loader
 * ========================================================================= */

kont_model_t *kont_load_hf_dir_hybrid_ssm(const char *model_dir, kont_dtype_t target_dtype,
                                          uint32_t tokens_per_block) {
    if (!model_dir || tokens_per_block == 0u || (uint32_t)target_dtype >= (uint32_t)KONT_DTYPE_COUNT) {
        return NULL;
    }
    char *cfg = ssm_read_config_json(model_dir);
    if (!cfg) return NULL;

    uint32_t n_layers = 0u, H = 0u, n_heads = 0u, n_kv_heads = 0u, ffn_dim = 0u, vocab = 0u;
    uint32_t tie_emb = 0u, rope_neox = 1u, qk_norm_cfg = 0u;
    float rms_eps = 1e-6f, rope_theta = 1000000.0f;
    uint32_t ssm_nh = 0u, ssm_dk = 0u, ssm_dv = 0u, ssm_ck = 0u, full_interval = 0u;
    uint32_t n_exp = 0u, k_tok = 0u, moe_ffn = 0u, sh_ffn = 0u, n_sh = 0u, routing_kind = 0u;
    char sfunc[32] = "";
    char sched_str[256] = "";

    int ok = ssm_json_get_u32(cfg, "num_hidden_layers", &n_layers) &&
             ssm_json_get_u32(cfg, "hidden_size", &H) &&
             ssm_json_get_u32(cfg, "num_attention_heads", &n_heads) &&
             ssm_json_get_u32(cfg, "vocab_size", &vocab);
    if (!ssm_json_get_u32(cfg, "num_key_value_heads", &n_kv_heads)) n_kv_heads = n_heads;
    (void)ssm_json_get_u32(cfg, "intermediate_size", &ffn_dim);
    (void)ssm_json_get_f32(cfg, "rms_norm_eps", &rms_eps);
    (void)ssm_json_get_f32(cfg, "rope_theta", &rope_theta);
    (void)ssm_json_get_bool(cfg, "tie_word_embeddings", &tie_emb);
    (void)ssm_json_get_bool(cfg, "rope_neox", &rope_neox);
    (void)ssm_json_get_bool(cfg, "qk_norm", &qk_norm_cfg);

    if (!ssm_json_get_u32(cfg, "linear_num_value_heads", &ssm_nh)) {
        if (!ssm_json_get_u32(cfg, "ssm_n_heads", &ssm_nh)) {
            (void)ssm_json_get_u32(cfg, "ssm_head_count", &ssm_nh);
        }
    }
    if (!ssm_json_get_u32(cfg, "linear_key_head_dim", &ssm_dk)) {
        (void)ssm_json_get_u32(cfg, "ssm_head_k_dim", &ssm_dk);
    }
    if (!ssm_json_get_u32(cfg, "linear_value_head_dim", &ssm_dv)) {
        (void)ssm_json_get_u32(cfg, "ssm_head_v_dim", &ssm_dv);
    }
    if (!ssm_json_get_u32(cfg, "linear_conv_kernel_dim", &ssm_ck)) {
        (void)ssm_json_get_u32(cfg, "ssm_conv_kernel", &ssm_ck);
    }
    (void)ssm_json_get_u32(cfg, "full_attention_interval", &full_interval);

    if (!ssm_json_get_u32(cfg, "n_routed_experts", &n_exp)) {
        if (!ssm_json_get_u32(cfg, "num_experts", &n_exp)) {
            (void)ssm_json_get_u32(cfg, "num_local_experts", &n_exp);
        }
    }
    (void)ssm_json_get_u32(cfg, "num_experts_per_tok", &k_tok);
    (void)ssm_json_get_u32(cfg, "moe_intermediate_size", &moe_ffn);
    if (!ssm_json_get_u32(cfg, "shared_intermediate_size", &sh_ffn)) {
        if (ssm_json_get_u32(cfg, "n_shared_experts", &n_sh) && n_sh > 0u) sh_ffn = n_sh * moe_ffn;
    }
    if (ssm_json_get_str(cfg, "scoring_func", sfunc, sizeof(sfunc))) {
        if (strcmp(sfunc, "sigmoid") == 0)      routing_kind = (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS;
        else if (strcmp(sfunc, "softmax") == 0) routing_kind = (uint32_t)KONT_MOE_ROUTE_SOFTMAX;
        else ok = 0;
    }

    uint8_t *kinds = (ok && n_layers > 0u) ? (uint8_t *)calloc(n_layers, sizeof(uint8_t)) : NULL;
    if (!kinds) ok = 0;
    if (ok) {
        if (ssm_parse_layer_types_array(cfg, n_layers, kinds)) {
            /* parsed from explicit `layer_types[]` */
        } else if (ssm_json_get_str(cfg, "ssm_layer_kinds", sched_str, sizeof(sched_str)) &&
                   strlen(sched_str) == (size_t)n_layers) {
            for (uint32_t l = 0u; l < n_layers; ++l) {
                if (sched_str[l] == 'S' || sched_str[l] == 's') kinds[l] = (uint8_t)KONT_LAYER_DELTANET_SSM;
                else if (sched_str[l] == 'A' || sched_str[l] == 'a') kinds[l] = (uint8_t)KONT_LAYER_ATTN_GQA;
                else { ok = 0; break; }
            }
        } else if (full_interval > 0u) {
            for (uint32_t l = 0u; l < n_layers; ++l) {
                kinds[l] = (((l + 1u) % full_interval) == 0u)
                    ? (uint8_t)KONT_LAYER_ATTN_GQA : (uint8_t)KONT_LAYER_DELTANET_SSM;
            }
        } else {
            ok = 0;
        }
    }
    uint32_t fp8_br = 0u, fp8_bc = 0u;
    kont_st_parse_fp8_block_size(cfg, &fp8_br, &fp8_bc);
    free(cfg);

    const int is_moe = (n_exp > 0u);
    if (!ok || ssm_nh == 0u || ssm_dk == 0u || ssm_dv == 0u || ssm_ck < 2u ||
        (H % n_heads) != 0u || (n_heads % n_kv_heads) != 0u) {
        free(kinds);
        return NULL;
    }
    if (is_moe && (k_tok == 0u || k_tok > n_exp || moe_ffn == 0u)) {
        free(kinds);
        return NULL;
    }
    if (ffn_dim == 0u && is_moe) ffn_dim = moe_ffn;

    kont_hf_shards_t hs;
    if (!kont_hf_shards_open(&hs, model_dir)) { free(kinds); return NULL; }

    kont_model_t *m = kont_alloc_empty_model(n_layers, H, n_heads, n_kv_heads, ffn_dim, vocab, tokens_per_block);
    if (!m) { free(kinds); kont_hf_shards_close(&hs); return NULL; }

    m->state_kind          = (uint32_t)KONT_STATE_SSM_SNAPSHOT;
    m->weight_dtype        = (uint32_t)target_dtype;
    m->rms_eps             = rms_eps;
    m->rope_theta          = rope_theta;
    m->rope_neox           = rope_neox;
    m->tie_word_embeddings = tie_emb;
    m->has_qk_norm         = qk_norm_cfg;
    m->ssm_n_heads         = ssm_nh;
    m->ssm_head_k_dim      = ssm_dk;
    m->ssm_head_v_dim      = ssm_dv;
    m->ssm_conv_kernel     = ssm_ck;
    m->layer_kinds         = kinds;
    if (is_moe) {
        m->n_routed_experts   = n_exp;
        m->n_experts_per_tok  = k_tok;
        m->moe_ffn_dim        = moe_ffn;
        m->shared_ffn_dim     = sh_ffn;
        m->moe_norm_topk_prob = 1u;
        m->moe_routing_kind   = routing_kind;
    }
    kont_parse_hf_arch_name(model_dir, m->arch_name, sizeof(m->arch_name));
    kont_parse_hf_model_name(model_dir, m->arch_name, m->n_layers, m->hidden_dim,
                             m->model_name, sizeof(m->model_name));

    const uint32_t D_k   = ssm_nh * ssm_dk;
    const uint32_t D_v   = ssm_nh * ssm_dv;
    const uint32_t D_qkv = 2u * D_k + D_v;

    m->rms_final = kont_alloc_aligned_f32(H);
    ok = (m->rms_final != NULL) &&
         ssm_load_matrix_wt(&hs, "model.embed_tokens.weight", &m->wt_tok_embed, vocab, H, target_dtype) &&
         ssm_load_vec_f32(&hs, "model.norm.weight", m->rms_final, H);
    if (ok) {
        uint32_t sh = 0u; char ds[16]; size_t s0 = 0u, s1 = 0u;
        if (!tie_emb && kont_hf_shards_find(&hs, "lm_head.weight", &sh, ds, &s0, &s1)) {
            ok = ssm_load_matrix_wt(&hs, "lm_head.weight", &m->wt_lm_head, vocab, H, target_dtype);
        } else {
            m->wt_lm_head = m->wt_tok_embed;
            m->wt_lm_head.owned = 0u;
        }
    }

    char tname[160];
    for (uint32_t l = 0u; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        const int is_ssm_layer = (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        lw->rms_att = kont_alloc_aligned_f32(H);
        lw->rms_ffn = kont_alloc_aligned_f32(H);
        if (!lw->rms_att || !lw->rms_ffn) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "model.layers.%u.input_layernorm.weight", l);
        ok = ok && ssm_load_vec_f32(&hs, tname, lw->rms_att, H);
        snprintf(tname, sizeof(tname), "model.layers.%u.post_attention_layernorm.weight", l);
        ok = ok && ssm_load_vec_f32(&hs, tname, lw->rms_ffn, H);

        if (is_ssm_layer) {
            lw->ssm_conv_w = kont_alloc_aligned_f32((size_t)D_qkv * ssm_ck);
            lw->ssm_a_bias = kont_alloc_aligned_f32(ssm_nh);
            lw->ssm_norm_w = kont_alloc_aligned_f32(ssm_dv);
            if (!lw->ssm_conv_w || !lw->ssm_a_bias || !lw->ssm_norm_w) { ok = 0; break; }
            ok = ok && ssm_load_qkv_wt(&hs, l, &lw->wt_ssm_qkv, D_k, D_v, H, target_dtype);
            snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.in_proj_z.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_ssm_z, D_v, H, target_dtype);
            snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.in_proj_a.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_ssm_a, ssm_nh, H, KONT_DTYPE_F32);
            snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.in_proj_b.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_ssm_b, ssm_nh, H, KONT_DTYPE_F32);
            snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.conv1d.weight", l);
            ok = ok && ssm_load_vec_f32(&hs, tname, lw->ssm_conv_w, D_qkv * ssm_ck);
            snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.A_log", l);
            if (ok && !ssm_load_vec_f32(&hs, tname, lw->ssm_a_bias, ssm_nh)) {
                snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.a_bias", l);
                ok = ssm_load_vec_f32(&hs, tname, lw->ssm_a_bias, ssm_nh);
            }
            snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.norm.weight", l);
            ok = ok && ssm_load_vec_f32(&hs, tname, lw->ssm_norm_w, ssm_dv);
            snprintf(tname, sizeof(tname), "model.layers.%u.linear_attn.out_proj.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_o, H, D_v, target_dtype);
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_q, H, H, target_dtype);
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_k, m->kv_dim, H, target_dtype);
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_v, m->kv_dim, H, target_dtype);
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.o_proj.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_o, H, H, target_dtype);

            uint32_t sh = 0u; char ds[16]; size_t s0 = 0u, s1 = 0u;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_norm.weight", l);
            if (ok && kont_hf_shards_find(&hs, tname, &sh, ds, &s0, &s1)) {
                m->has_qk_norm = 1u;
                lw->q_norm = kont_alloc_aligned_f32(m->head_dim);
                lw->k_norm = kont_alloc_aligned_f32(m->head_dim);
                if (!lw->q_norm || !lw->k_norm) { ok = 0; break; }
                ok = ok && ssm_load_vec_f32(&hs, tname, lw->q_norm, m->head_dim);
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_norm.weight", l);
                ok = ok && ssm_load_vec_f32(&hs, tname, lw->k_norm, m->head_dim);
            }
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.bias", l);
            if (ok && kont_hf_shards_find(&hs, tname, &sh, ds, &s0, &s1)) {
                m->has_qkv_bias = 1u;
                lw->bq = kont_alloc_aligned_f32(H);
                lw->bk = kont_alloc_aligned_f32(m->kv_dim);
                lw->bv = kont_alloc_aligned_f32(m->kv_dim);
                if (!lw->bq || !lw->bk || !lw->bv) { ok = 0; break; }
                ok = ok && ssm_load_vec_f32(&hs, tname, lw->bq, H);
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.bias", l);
                ok = ok && ssm_load_vec_f32(&hs, tname, lw->bk, m->kv_dim);
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.bias", l);
                ok = ok && ssm_load_vec_f32(&hs, tname, lw->bv, m->kv_dim);
            }
        }

        if (is_moe) {
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_moe_router, n_exp, H, KONT_DTYPE_F32);
            uint32_t sh = 0u; char ds[16]; size_t s0 = 0u, s1 = 0u;
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
            if (ok && kont_hf_shards_find(&hs, tname, &sh, ds, &s0, &s1)) {
                lw->moe_router_bias = kont_alloc_aligned_f32(n_exp);
                if (!lw->moe_router_bias || !ssm_load_vec_f32(&hs, tname, lw->moe_router_bias, n_exp)) { ok = 0; break; }
            }
            ok = ok && ssm_load_moe_expert_wt(&hs, l, "gate", &lw->wt_moe_gate, n_exp, moe_ffn, H, target_dtype);
            ok = ok && ssm_load_moe_expert_wt(&hs, l, "up",   &lw->wt_moe_up,   n_exp, moe_ffn, H, target_dtype);
            ok = ok && ssm_load_moe_expert_wt(&hs, l, "down", &lw->wt_moe_down, n_exp, H, moe_ffn, target_dtype);
            if (ok && sh_ffn > 0u) {
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.gate_proj.weight", l);
                ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_moe_sh_gate, sh_ffn, H, target_dtype);
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.up_proj.weight", l);
                ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_moe_sh_up,   sh_ffn, H, target_dtype);
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.down_proj.weight", l);
                ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_moe_sh_down, H, sh_ffn, target_dtype);
            }
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate_proj.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_gate, ffn_dim, H, target_dtype);
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.up_proj.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_up,   ffn_dim, H, target_dtype);
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.down_proj.weight", l);
            ok = ok && ssm_load_matrix_wt(&hs, tname, &lw->wt_down, H, ffn_dim, target_dtype);
        }
    }

    if (ok && target_dtype == KONT_DTYPE_FP8_E4M3 && fp8_br > 0u && fp8_bc > 0u) {
        m->fp8_block_r = fp8_br;
        m->fp8_block_c = fp8_bc;
        if (!kont_st_attach_hybrid_ssm_fp8_scales(&hs, m, fp8_br, fp8_bc)) ok = 0;
    }
    kont_hf_shards_close(&hs);
    if (ok && !kont_hybrid_ssm_recompute_slab_layout(m)) ok = 0;
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
}

/* =========================================================================
 * 4. HuggingFace Safetensors Hybrid SSM Directory Writer
 * ========================================================================= */

typedef struct {
    char     name[160];
    char     dtype[12];
    uint32_t rank;
    size_t   shape[3];
    uint8_t *buf;
    size_t   nbytes;
} ssm_st_wr_t;

static int ssm_push_vec_f32(ssm_st_wr_t *arr, size_t *ne, const char *name,
                            const float *src, uint32_t len) {
    if (!src) return 0;
    ssm_st_wr_t *e = &arr[*ne];
    snprintf(e->name, sizeof(e->name), "%s", name);
    snprintf(e->dtype, sizeof(e->dtype), "F32");
    e->rank = 1u; e->shape[0] = len; e->nbytes = (size_t)len * sizeof(float);
    e->buf = (uint8_t *)malloc(e->nbytes);
    if (!e->buf) return 0;
    memcpy(e->buf, src, e->nbytes);
    (*ne)++;
    return 1;
}

static int ssm_push_mat(ssm_st_wr_t *arr, size_t *ne, const char *name,
                        const float *src, uint32_t rows, uint32_t cols, kont_dtype_t dt) {
    const char *ds = ssm_kont_dtype_to_st_str(dt);
    if (!src || !ds) return 0;
    size_t nb = kont_dtype_matrix_bytes(dt, rows, cols);
    if (nb == 0u) return 0;
    ssm_st_wr_t *e = &arr[*ne];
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

static int ssm_push_mat3d(ssm_st_wr_t *arr, size_t *ne, const char *name,
                          const float *src, uint32_t d0, uint32_t d1, uint32_t d2, kont_dtype_t dt) {
    if (!ssm_push_mat(arr, ne, name, src, d0 * d1, d2, dt)) return 0;
    ssm_st_wr_t *e = &arr[*ne - 1u];
    e->rank = 3u; e->shape[0] = d0; e->shape[1] = d1; e->shape[2] = d2;
    return 1;
}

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
    if (!ssm_kont_dtype_to_st_str(dt)) return 0;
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
    ssm_st_wr_t *entries = (ssm_st_wr_t *)calloc(max_e, sizeof(ssm_st_wr_t));
    if (!entries) return 0;
    size_t ne = 0u;
    int ok = 1;
    ok = ok && ssm_push_mat(entries, &ne, "model.embed_tokens.weight", m->tok_embed, m->vocab_size, m->hidden_dim, dt);
    ok = ok && ssm_push_vec_f32(entries, &ne, "model.norm.weight", m->rms_final, m->hidden_dim);
    if (!m->tie_word_embeddings && m->lm_head && m->lm_head != m->tok_embed) {
        ok = ok && ssm_push_mat(entries, &ne, "lm_head.weight", m->lm_head, m->vocab_size, m->hidden_dim, dt);
    }

    char nm[160];
    for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        const int is_ssm_layer = (m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        snprintf(nm, sizeof(nm), "model.layers.%u.input_layernorm.weight", l);
        ok = ok && ssm_push_vec_f32(entries, &ne, nm, lw->rms_att, m->hidden_dim);
        snprintf(nm, sizeof(nm), "model.layers.%u.post_attention_layernorm.weight", l);
        ok = ok && ssm_push_vec_f32(entries, &ne, nm, lw->rms_ffn, m->hidden_dim);

        if (is_ssm_layer) {
            if (split_qkv) {
                snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_q.weight", l);
                ok = ok && ssm_push_mat(entries, &ne, nm, lw->ssm_w_qkv, D_k, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_k.weight", l);
                ok = ok && ssm_push_mat(entries, &ne, nm, lw->ssm_w_qkv + (size_t)D_k * m->hidden_dim, D_k, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_v.weight", l);
                ok = ok && ssm_push_mat(entries, &ne, nm, lw->ssm_w_qkv + (size_t)(2u * D_k) * m->hidden_dim, D_v, m->hidden_dim, dt);
            } else {
                snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_qkv.weight", l);
                ok = ok && ssm_push_mat(entries, &ne, nm, lw->ssm_w_qkv, D_qkv, m->hidden_dim, dt);
            }
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_z.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->ssm_w_z, D_v, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_a.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->ssm_w_a, m->ssm_n_heads, m->hidden_dim, KONT_DTYPE_F32);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.in_proj_b.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->ssm_w_b, m->ssm_n_heads, m->hidden_dim, KONT_DTYPE_F32);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.conv1d.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->ssm_conv_w, D_qkv, m->ssm_conv_kernel, KONT_DTYPE_F32);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.A_log", l);
            ok = ok && ssm_push_vec_f32(entries, &ne, nm, lw->ssm_a_bias, m->ssm_n_heads);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.norm.weight", l);
            ok = ok && ssm_push_vec_f32(entries, &ne, nm, lw->ssm_norm_w, m->ssm_head_v_dim);
            snprintf(nm, sizeof(nm), "model.layers.%u.linear_attn.out_proj.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->wo, m->hidden_dim, D_v, dt);
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_proj.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->wq, m->hidden_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_proj.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->wk, m->kv_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.v_proj.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->wv, m->kv_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.o_proj.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->wo, m->hidden_dim, m->hidden_dim, dt);
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.q_norm.weight", l);
                ok = ok && ssm_push_vec_f32(entries, &ne, nm, lw->q_norm, m->head_dim);
                snprintf(nm, sizeof(nm), "model.layers.%u.self_attn.k_norm.weight", l);
                ok = ok && ssm_push_vec_f32(entries, &ne, nm, lw->k_norm, m->head_dim);
            }
        }

        if (is_moe) {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->moe_router, m->n_routed_experts, m->hidden_dim, KONT_DTYPE_F32);
            if (lw->moe_router_bias) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
                ok = ok && ssm_push_vec_f32(entries, &ne, nm, lw->moe_router_bias, m->n_routed_experts);
            }
            if (per_expert_moe) {
                for (uint32_t e = 0u; ok && e < m->n_routed_experts; ++e) {
                    snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.gate_proj.weight", l, e);
                    ok = ok && ssm_push_mat(entries, &ne, nm, lw->moe_w_gate + (size_t)e * m->moe_ffn_dim * m->hidden_dim, m->moe_ffn_dim, m->hidden_dim, dt);
                    snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.up_proj.weight", l, e);
                    ok = ok && ssm_push_mat(entries, &ne, nm, lw->moe_w_up   + (size_t)e * m->moe_ffn_dim * m->hidden_dim, m->moe_ffn_dim, m->hidden_dim, dt);
                    snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.%u.down_proj.weight", l, e);
                    ok = ok && ssm_push_mat(entries, &ne, nm, lw->moe_w_down + (size_t)e * m->hidden_dim  * m->moe_ffn_dim, m->hidden_dim, m->moe_ffn_dim, dt);
                }
            } else {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.gate_proj.weight", l);
                ok = ok && ssm_push_mat3d(entries, &ne, nm, lw->moe_w_gate, m->n_routed_experts, m->moe_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.up_proj.weight", l);
                ok = ok && ssm_push_mat3d(entries, &ne, nm, lw->moe_w_up,   m->n_routed_experts, m->moe_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.experts.down_proj.weight", l);
                ok = ok && ssm_push_mat3d(entries, &ne, nm, lw->moe_w_down, m->n_routed_experts, m->hidden_dim, m->moe_ffn_dim, dt);
            }
            if (m->shared_ffn_dim > 0u && lw->moe_sh_gate && lw->moe_sh_up && lw->moe_sh_down) {
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_experts.gate_proj.weight", l);
                ok = ok && ssm_push_mat(entries, &ne, nm, lw->moe_sh_gate, m->shared_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_experts.up_proj.weight", l);
                ok = ok && ssm_push_mat(entries, &ne, nm, lw->moe_sh_up,   m->shared_ffn_dim, m->hidden_dim, dt);
                snprintf(nm, sizeof(nm), "model.layers.%u.mlp.shared_experts.down_proj.weight", l);
                ok = ok && ssm_push_mat(entries, &ne, nm, lw->moe_sh_down, m->hidden_dim, m->shared_ffn_dim, dt);
            }
        } else {
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.gate_proj.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->w_gate, m->ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.up_proj.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->w_up,   m->ffn_dim, m->hidden_dim, dt);
            snprintf(nm, sizeof(nm), "model.layers.%u.mlp.down_proj.weight", l);
            ok = ok && ssm_push_mat(entries, &ne, nm, lw->w_down, m->hidden_dim, m->ffn_dim, dt);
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
            if (entries[i].rank == 3u) {
                pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                    "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu,%zu,%zu],\"data_offsets\":[%zu,%zu]}",
                    entries[i].name, entries[i].dtype,
                    entries[i].shape[0], entries[i].shape[1], entries[i].shape[2],
                    off, off + entries[i].nbytes);
            } else if (entries[i].rank == 2u) {
                pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                    "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu,%zu],\"data_offsets\":[%zu,%zu]}",
                    entries[i].name, entries[i].dtype,
                    entries[i].shape[0], entries[i].shape[1],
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
