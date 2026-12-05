/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Frontier Parametric 2D Block-Scaled FP8 (`FP8_E4M3` + `*.weight_scale_inv`)
 * Safetensors Adaptation, Directory Exporter & Multi-Backend Oracle (ADR-0025;
 * Quint Spec #33; Lean Theorems 116--117).
 *
 * Zero hardcoded block dimensions: `[B_r, B_c]` is parsed parametrically from
 * `config.json` `quantization_config.weight_block_size` (e.g. `[64, 64]`,
 * `[128, 128]`, etc.) and validated fail-closed against every companion
 * `*.weight_scale_inv` (`F32` / `BF16` / `F16`) tensor.
 */

#include "kont_container_bounds.h"
#include "kont_internal.h"

#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* =========================================================================
 * 1. Parametric `quantization_config.weight_block_size` Parser & Scale Loader
 * ========================================================================= */

static inline uint32_t ceil_div_u32(uint32_t n, uint32_t d) {
    return kont_ceil_div_u32(n, d);
}

void kont_st_parse_fp8_block_size(const char *cfg_json, uint32_t *br_out, uint32_t *bc_out) {
    (void)kont_st_parse_fp8_block_size_checked(cfg_json, br_out, bc_out);
}

int32_t kont_container_check_fp8_block_size(const char *cfg_json,
                                            uint32_t *br_out,
                                            uint32_t *bc_out) {
    return kont_st_parse_fp8_block_size_checked(cfg_json, br_out, bc_out) ? 1 : 0;
}

int32_t kont_container_check_mxfp4_pair(uint64_t b0, uint64_t b1, uint64_t b_size,
                                        uint64_t s0, uint64_t s1, uint64_t s_size,
                                        uint32_t rows, uint32_t cols) {
    if (b0 > (uint64_t)SIZE_MAX || b1 > (uint64_t)SIZE_MAX || b_size > (uint64_t)SIZE_MAX ||
        s0 > (uint64_t)SIZE_MAX || s1 > (uint64_t)SIZE_MAX || s_size > (uint64_t)SIZE_MAX) {
        return 0;
    }
    return kont_st_validate_mxfp4_pair((size_t)b0, (size_t)b1, (size_t)b_size,
                                       (size_t)s0, (size_t)s1, (size_t)s_size,
                                       rows, cols) ? 1 : 0;
}

int kont_st_decode_fp8_scale_f32(const uint8_t *raw, size_t nbytes, const char *dstr,
                                 float *dst, size_t count) {
    if (!raw || !dstr || !dst || count == 0u) return 0;
    if (strcmp(dstr, "F32") == 0) {
        if (!kont_st_validate_tensor_span(0u, nbytes, nbytes, count, sizeof(float))) return 0;
        memcpy(dst, raw, nbytes);
        return 1;
    }
    if (strcmp(dstr, "BF16") == 0) {
        if (!kont_st_validate_tensor_span(0u, nbytes, nbytes, count, sizeof(uint16_t))) return 0;
        const uint16_t *u = (const uint16_t *)raw;
        for (size_t i = 0u; i < count; ++i) dst[i] = kont_bf16_to_f32(u[i]);
        return 1;
    }
    if (strcmp(dstr, "F16") == 0) {
        if (!kont_st_validate_tensor_span(0u, nbytes, nbytes, count, sizeof(uint16_t))) return 0;
        const uint16_t *u = (const uint16_t *)raw;
        for (size_t i = 0u; i < count; ++i) dst[i] = kont_f16_to_f32(u[i]);
        return 1;
    }
    return 0;
}

static inline int decode_scale_tensor_f32(const uint8_t *raw, size_t nbytes, const char *dstr,
                                          float *dst, size_t count) {
    return kont_st_decode_fp8_scale_f32(raw, nbytes, dstr, dst, count);
}

int kont_st_attach_single_fp8_scale(const kont_hf_shards_t *hs, const char *scale_tname,
                                    kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols,
                                    uint32_t br, uint32_t bc) {
    if (!wt || !wt->data || wt->dtype != KONT_DTYPE_FP8_E4M3) return 1;
    uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
    if (!kont_hf_shards_find(hs, scale_tname, &sh, dstr, &s0, &s1)) return 1;
    if (s1 < s0 || s1 > hs->shards[sh].data_size) return 0;
    uint32_t srows = 0u, scols = 0u;
    size_t count = 0u, f32_bytes = 0u;
    if (!kont_st_validate_fp8_scale_dims(rows, cols, br, bc, &srows, &scols, &count, &f32_bytes)) {
        return 0;
    }
    float *buf = (float *)malloc(f32_bytes);
    if (!buf) return 0;
    if (!decode_scale_tensor_f32(hs->shards[sh].data_base + s0, s1 - s0, dstr, buf, count)) {
        free(buf);
        return 0;
    }
    wt->scale_inv     = buf;
    wt->scale_block_r = br;
    wt->scale_block_c = bc;
    wt->scale_cols    = scols;
    wt->scale_owned   = 1u;
    return 1;
}

static inline int attach_single_scale(const kont_hf_shards_t *hs, const char *scale_tname,
                                      kont_weight_tensor_t *wt, uint32_t rows, uint32_t cols,
                                      uint32_t br, uint32_t bc) {
    return kont_st_attach_single_fp8_scale(hs, scale_tname, wt, rows, cols, br, bc);
}

int kont_st_attach_moe_fp8_scales(const kont_hf_shards_t *hs, uint32_t layer,
                                  const char *proj, kont_weight_tensor_t *wt,
                                  uint32_t E, uint32_t exp_rows, uint32_t cols,
                                  uint32_t br, uint32_t bc) {
    if (!wt || !wt->data || wt->dtype != KONT_DTYPE_FP8_E4M3) return 1;
    if (E == 0u || exp_rows == 0u || cols == 0u ||
        br == 0u || bc == 0u || br > KONT_FP8_MAX_BLOCK_DIM || bc > KONT_FP8_MAX_BLOCK_DIM) {
        return 0;
    }
    uint32_t total_rows = 0u;
    if (!kont_mul_u32_checked(E, exp_rows, &total_rows)) return 0;
    char tname[160];
    snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.%s_proj.weight_scale_inv", layer, proj);
    uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
    if (kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
        return attach_single_scale(hs, tname, wt, total_rows, cols, br, bc);
    }
    /* Per-expert `model.layers.{l}.mlp.experts.{e}.{proj}_proj.weight_scale_inv`.
     * When `exp_rows % br != 0`, use exact GCD refinement `g = gcd(exp_rows, br)`:
     * since `g | exp_rows` and `g | br` (`br = k * g`), repeating each expert's
     * scale row into `exp_rows / g` rows lets `(e * exp_rows + r) / g` index
     * `expert_e[(r / g) / k] == expert_e[r / br]` bit-exact with zero kernel edits! */
    snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.0.%s_proj.weight_scale_inv", layer, proj);
    if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) return 1;
    uint32_t g = exp_rows, b_tmp = br;
    while (b_tmp != 0u) { uint32_t t = g % b_tmp; g = b_tmp; b_tmp = t; }
    if (g == 0u) return 0;
    uint32_t k_sub    = br / g;
    uint32_t src_sr   = ceil_div_u32(exp_rows, br);
    uint32_t dst_sr   = exp_rows / g;
    uint32_t scols    = ceil_div_u32(cols, bc);
    uint64_t src_per64 = 0u, dst_per64 = 0u, tot_dst64 = 0u, tot_bytes64 = 0u, tmp_bytes64 = 0u;
    if (!kont_mul_u64_checked((uint64_t)src_sr, (uint64_t)scols, &src_per64) ||
        !kont_mul_u64_checked((uint64_t)dst_sr, (uint64_t)scols, &dst_per64) ||
        !kont_mul_u64_checked((uint64_t)E, dst_per64, &tot_dst64) ||
        !kont_mul_u64_checked(tot_dst64, (uint64_t)sizeof(float), &tot_bytes64) ||
        !kont_mul_u64_checked(src_per64, (uint64_t)sizeof(float), &tmp_bytes64) ||
        tot_bytes64 > (uint64_t)SIZE_MAX || tmp_bytes64 > (uint64_t)SIZE_MAX) {
        return 0;
    }
    size_t src_per = (size_t)src_per64;
    size_t dst_per = (size_t)dst_per64;
    float *buf = (float *)malloc((size_t)tot_bytes64);
    float *tmp = (k_sub > 1u) ? (float *)malloc((size_t)tmp_bytes64) : NULL;
    if (!buf || (k_sub > 1u && !tmp)) { free(buf); free(tmp); return 0; }
    for (uint32_t e = 0u; e < E; ++e) {
        snprintf(tname, sizeof(tname), "model.layers.%u.mlp.experts.%u.%s_proj.weight_scale_inv", layer, e, proj);
        float *dst_e = buf + (size_t)e * dst_per;
        float *dec_target = (k_sub > 1u) ? tmp : dst_e;
        if (!kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
            s1 < s0 || s1 > hs->shards[sh].data_size ||
            !decode_scale_tensor_f32(hs->shards[sh].data_base + s0, s1 - s0, dstr, dec_target, src_per)) {
            free(buf); free(tmp);
            return 0;
        }
        if (k_sub > 1u) {
            for (uint32_t j = 0u; j < dst_sr; ++j) {
                uint32_t sb = j / k_sub;
                memcpy(dst_e + (size_t)j * scols, tmp + (size_t)sb * scols, (size_t)scols * sizeof(float));
            }
        }
    }
    free(tmp);
    wt->scale_inv     = buf;
    wt->scale_block_r = g;
    wt->scale_block_c = bc;
    wt->scale_cols    = scols;
    wt->scale_owned   = 1u;
    return 1;
}

int kont_st_attach_model_fp8_scales(const kont_hf_shards_t *hs, kont_model_t *m,
                                    uint32_t br, uint32_t bc) {
    if (!hs || !m || br == 0u || bc == 0u) return 0;
    const uint32_t H = m->hidden_dim;
    const int is_mla = (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT);
    const int is_moe = (m->n_routed_experts > 0u);

    if (!attach_single_scale(hs, "model.embed_tokens.weight_scale_inv", &m->wt_tok_embed, m->vocab_size, H, br, bc)) return 0;
    if (m->tie_word_embeddings) {
        m->wt_lm_head.scale_inv     = m->wt_tok_embed.scale_inv;
        m->wt_lm_head.scale_block_r = m->wt_tok_embed.scale_block_r;
        m->wt_lm_head.scale_block_c = m->wt_tok_embed.scale_block_c;
        m->wt_lm_head.scale_cols    = m->wt_tok_embed.scale_cols;
        m->wt_lm_head.scale_owned   = 0u;
    } else {
        if (!attach_single_scale(hs, "lm_head.weight_scale_inv", &m->wt_lm_head, m->vocab_size, H, br, bc)) return 0;
    }

    char tname[160];
    for (uint32_t l = 0u; l < m->n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.o_proj.weight_scale_inv", l);
        if (!attach_single_scale(hs, tname, &lw->wt_o, H, H, br, bc)) return 0;

        if (is_mla) {
            uint32_t q_hd = 0u, q_rows = 0u;
            if (!kont_add_u32_checked(m->mla_qk_nope_dim, m->mla_qk_rope_dim, &q_hd) ||
                !kont_mul_u32_checked(m->n_heads, q_hd, &q_rows)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight_scale_inv", l);
            if (!attach_single_scale(hs, tname, &lw->wt_mla_q, q_rows, H, br, bc)) return 0;

            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_a_proj_with_mqa.weight_scale_inv", l);
            if (kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
                uint32_t kv_tot_r = 0u;
                uint32_t sr_tot = 0u, scols = 0u;
                size_t tot_cnt = 0u, tot_b = 0u;
                if (!kont_add_u32_checked(m->mla_kv_lora_rank, m->mla_qk_rope_dim, &kv_tot_r) ||
                    !kont_st_validate_fp8_scale_dims(kv_tot_r, H, br, bc, &sr_tot, &scols, &tot_cnt, &tot_b)) return 0;
                uint32_t sr_dkv = ceil_div_u32(m->mla_kv_lora_rank, br);
                uint32_t sr_kr  = ceil_div_u32(m->mla_qk_rope_dim, br);
                if ((m->mla_kv_lora_rank % br) != 0u || sr_dkv + sr_kr != sr_tot || s1 < s0 || s1 > hs->shards[sh].data_size) return 0;
                float *all = (float *)malloc(tot_b);
                float *s_dkv = (float *)malloc((size_t)sr_dkv * scols * sizeof(float));
                float *s_kr  = (float *)malloc((size_t)sr_kr  * scols * sizeof(float));
                if (!all || !s_dkv || !s_kr ||
                    !decode_scale_tensor_f32(hs->shards[sh].data_base + s0, s1 - s0, dstr, all, tot_cnt)) {
                    free(all); free(s_dkv); free(s_kr); return 0;
                }
                memcpy(s_dkv, all, (size_t)sr_dkv * scols * sizeof(float));
                memcpy(s_kr,  all + (size_t)sr_dkv * scols, (size_t)sr_kr * scols * sizeof(float));
                free(all);
                lw->wt_mla_dkv.scale_inv = s_dkv; lw->wt_mla_dkv.scale_block_r = br; lw->wt_mla_dkv.scale_block_c = bc; lw->wt_mla_dkv.scale_cols = scols; lw->wt_mla_dkv.scale_owned = 1u;
                lw->wt_mla_kr.scale_inv  = s_kr;  lw->wt_mla_kr.scale_block_r  = br; lw->wt_mla_kr.scale_block_c  = bc; lw->wt_mla_kr.scale_cols  = scols; lw->wt_mla_kr.scale_owned  = 1u;
            } else {
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_a_proj.weight_scale_inv", l);
                if (!attach_single_scale(hs, tname, &lw->wt_mla_dkv, m->mla_kv_lora_rank, H, br, bc)) return 0;
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_rope_proj.weight_scale_inv", l);
                if (!attach_single_scale(hs, tname, &lw->wt_mla_kr, m->mla_qk_rope_dim, H, br, bc)) return 0;
            }

            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.kv_b_proj.weight_scale_inv", l);
            if (kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
                uint32_t hd_tot = 0u, kvb_rows = 0u, sr_tot = 0u, scols = 0u;
                size_t tot_cnt = 0u, tot_b = 0u;
                if (!kont_add_u32_checked(m->mla_qk_nope_dim, m->mla_v_head_dim, &hd_tot) ||
                    !kont_mul_u32_checked(m->n_heads, hd_tot, &kvb_rows) ||
                    !kont_st_validate_fp8_scale_dims(kvb_rows, m->mla_kv_lora_rank, br, bc, &sr_tot, &scols, &tot_cnt, &tot_b)) return 0;
                if ((m->mla_qk_nope_dim % br) != 0u || (m->mla_v_head_dim % br) != 0u || s1 < s0 || s1 > hs->shards[sh].data_size) return 0;
                uint32_t sr_np = m->mla_qk_nope_dim / br, sr_dv = m->mla_v_head_dim / br;
                float *all  = (float *)malloc(tot_b);
                float *s_uk = (float *)malloc((size_t)m->n_heads * sr_np * scols * sizeof(float));
                float *s_uv = (float *)malloc((size_t)m->n_heads * sr_dv * scols * sizeof(float));
                if (!all || !s_uk || !s_uv ||
                    !decode_scale_tensor_f32(hs->shards[sh].data_base + s0, s1 - s0, dstr, all, tot_cnt)) {
                    free(all); free(s_uk); free(s_uv); return 0;
                }
                for (uint32_t h = 0u; h < m->n_heads; ++h) {
                    const float *hsr = all + (size_t)h * (sr_np + sr_dv) * scols;
                    memcpy(s_uk + (size_t)h * sr_np * scols, hsr, (size_t)sr_np * scols * sizeof(float));
                    memcpy(s_uv + (size_t)h * sr_dv * scols, hsr + (size_t)sr_np * scols, (size_t)sr_dv * scols * sizeof(float));
                }
                free(all);
                lw->wt_mla_uk.scale_inv = s_uk; lw->wt_mla_uk.scale_block_r = br; lw->wt_mla_uk.scale_block_c = bc; lw->wt_mla_uk.scale_cols = scols; lw->wt_mla_uk.scale_owned = 1u;
                lw->wt_mla_uv.scale_inv = s_uv; lw->wt_mla_uv.scale_block_r = br; lw->wt_mla_uv.scale_block_c = bc; lw->wt_mla_uv.scale_cols = scols; lw->wt_mla_uv.scale_owned = 1u;
            } else {
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_b_proj.weight_scale_inv", l);
                if (!attach_single_scale(hs, tname, &lw->wt_mla_uk, m->n_heads * m->mla_qk_nope_dim, m->mla_kv_lora_rank, br, bc)) return 0;
                snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_b_proj.weight_scale_inv", l);
                if (!attach_single_scale(hs, tname, &lw->wt_mla_uv, m->n_heads * m->mla_v_head_dim, m->mla_kv_lora_rank, br, bc)) return 0;
            }
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.q_proj.weight_scale_inv", l);
            if (!attach_single_scale(hs, tname, &lw->wt_q, H, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.k_proj.weight_scale_inv", l);
            if (!attach_single_scale(hs, tname, &lw->wt_k, m->kv_dim, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.self_attn.v_proj.weight_scale_inv", l);
            if (!attach_single_scale(hs, tname, &lw->wt_v, m->kv_dim, H, br, bc)) return 0;
        }

        if (is_moe) {
            if (!kont_st_attach_moe_fp8_scales(hs, l, "gate", &lw->wt_moe_gate, m->n_routed_experts, m->moe_ffn_dim, H, br, bc) ||
                !kont_st_attach_moe_fp8_scales(hs, l, "up",   &lw->wt_moe_up,   m->n_routed_experts, m->moe_ffn_dim, H, br, bc) ||
                !kont_st_attach_moe_fp8_scales(hs, l, "down", &lw->wt_moe_down, m->n_routed_experts, H, m->moe_ffn_dim, br, bc)) {
                return 0;
            }
            if (m->shared_ffn_dim > 0u) {
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.gate_proj.weight_scale_inv", l);
                if (!attach_single_scale(hs, tname, &lw->wt_moe_sh_gate, m->shared_ffn_dim, H, br, bc)) return 0;
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.up_proj.weight_scale_inv", l);
                if (!attach_single_scale(hs, tname, &lw->wt_moe_sh_up,   m->shared_ffn_dim, H, br, bc)) return 0;
                snprintf(tname, sizeof(tname), "model.layers.%u.mlp.shared_experts.down_proj.weight_scale_inv", l);
                if (!attach_single_scale(hs, tname, &lw->wt_moe_sh_down, H, m->shared_ffn_dim, br, bc)) return 0;
            }
        } else {
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.gate_proj.weight_scale_inv", l);
            if (!attach_single_scale(hs, tname, &lw->wt_gate, m->ffn_dim, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.up_proj.weight_scale_inv", l);
            if (!attach_single_scale(hs, tname, &lw->wt_up, m->ffn_dim, H, br, bc)) return 0;
            snprintf(tname, sizeof(tname), "model.layers.%u.mlp.down_proj.weight_scale_inv", l);
            if (!attach_single_scale(hs, tname, &lw->wt_down, H, m->ffn_dim, br, bc)) return 0;
        }
    }
    return 1;
}

/* =========================================================================
 * 2. Parametric 2D Block-Scaled FP8 Directory Exporter (`config.json` +
 *    `model.safetensors` with `*.weight` [F8_E4M3] & `*.weight_scale_inv` [F32])
 * ========================================================================= */

typedef struct {
    char     name[160];
    char     dtype[16];
    uint32_t rank;
    size_t   shape[3];
    uint8_t *buf;
    size_t   nbytes;
} fp8_wr_entry_t;

static int fp8_push_f32(fp8_wr_entry_t *arr, size_t *ne, const char *name,
                        const float *src, uint32_t rank, size_t d0, size_t d1) {
    if (!src) return 0;
    size_t count = (rank == 1u) ? d0 : (d0 * d1);
    fp8_wr_entry_t *e = &arr[*ne];
    snprintf(e->name, sizeof(e->name), "%s", name);
    snprintf(e->dtype, sizeof(e->dtype), "F32");
    e->rank = rank; e->shape[0] = d0; e->shape[1] = d1; e->shape[2] = 0u;
    e->nbytes = count * sizeof(float);
    e->buf = (uint8_t *)malloc(e->nbytes);
    if (!e->buf) return 0;
    memcpy(e->buf, src, e->nbytes);
    (*ne)++;
    return 1;
}

static int fp8_push_block_scaled_mat(fp8_wr_entry_t *arr, size_t *ne,
                                     const char *weight_name, const char *scale_name,
                                     const float *src, uint32_t rows, uint32_t cols,
                                     uint32_t br, uint32_t bc) {
    if (!src || rows == 0u || cols == 0u || br == 0u || bc == 0u) return 0;
    uint32_t srows = ceil_div_u32(rows, br);
    uint32_t scols = ceil_div_u32(cols, bc);
    uint8_t *qbuf = (uint8_t *)malloc((size_t)rows * cols);
    float   *sbuf = (float *)malloc((size_t)srows * scols * sizeof(float));
    if (!qbuf || !sbuf) { free(qbuf); free(sbuf); return 0; }

    for (uint32_t bi = 0u; bi < srows; ++bi) {
        uint32_t r0 = bi * br;
        uint32_t r1 = (r0 + br < rows) ? (r0 + br) : rows;
        for (uint32_t bj = 0u; bj < scols; ++bj) {
            uint32_t c0 = bj * bc;
            uint32_t c1 = (c0 + bc < cols) ? (c0 + bc) : cols;
            float amax = 0.0f;
            for (uint32_t r = r0; r < r1; ++r) {
                for (uint32_t c = c0; c < c1; ++c) {
                    float a = fabsf(src[(size_t)r * cols + c]);
                    if (a > amax) amax = a;
                }
            }
            /* Scale so max magnitude maps cleanly into FP8 E4M3FN max finite value (448.0). */
            float scale_inv = (amax > 0.0f) ? (amax / 448.0f) : 1.0f;
            float inv = 1.0f / scale_inv;
            sbuf[(size_t)bi * scols + bj] = scale_inv;
            for (uint32_t r = r0; r < r1; ++r) {
                for (uint32_t c = c0; c < c1; ++c) {
                    qbuf[(size_t)r * cols + c] = kont_pack_fp8_e4m3(src[(size_t)r * cols + c] * inv);
                }
            }
        }
    }

    fp8_wr_entry_t *ew = &arr[*ne];
    snprintf(ew->name, sizeof(ew->name), "%s", weight_name);
    snprintf(ew->dtype, sizeof(ew->dtype), "F8_E4M3");
    ew->rank = 2u; ew->shape[0] = rows; ew->shape[1] = cols; ew->shape[2] = 0u;
    ew->buf = qbuf; ew->nbytes = (size_t)rows * cols;
    (*ne)++;

    fp8_wr_entry_t *es = &arr[*ne];
    snprintf(es->name, sizeof(es->name), "%s", scale_name);
    snprintf(es->dtype, sizeof(es->dtype), "F32");
    es->rank = 2u; es->shape[0] = srows; es->shape[1] = scols; es->shape[2] = 0u;
    es->buf = (uint8_t *)sbuf; es->nbytes = (size_t)srows * scols * sizeof(float);
    (*ne)++;
    return 1;
}

int32_t kont_model_save_safetensors_fp8_block_dir(const kont_model_t *m, const char *out_dir,
                                                  uint32_t block_r, uint32_t block_c) {
    if (!m || !out_dir || block_r == 0u || block_c == 0u || m->weight_dtype != (uint32_t)KONT_DTYPE_F32) return 0;
    (void)mkdir(out_dir, 0755);

    const int is_mla = (m->state_kind == (uint32_t)KONT_STATE_MLA_LATENT);
    const int is_moe = (m->n_routed_experts > 0u);
    const uint32_t H = m->hidden_dim;

    char cfg_path[512];
    snprintf(cfg_path, sizeof(cfg_path), "%s/config.json", out_dir);
    FILE *cf = fopen(cfg_path, "wb");
    if (!cf) return 0;
    fprintf(cf, "{\n");
    fprintf(cf, "  \"model_type\": \"%s\",\n", m->arch_name[0] ? m->arch_name : (is_mla ? "mla_moe" : "gqa_moe"));
    fprintf(cf, "  \"hidden_size\": %u,\n", H);
    fprintf(cf, "  \"num_hidden_layers\": %u,\n", m->n_layers);
    fprintf(cf, "  \"num_attention_heads\": %u,\n", m->n_heads);
    fprintf(cf, "  \"num_key_value_heads\": %u,\n", m->n_kv_heads);
    fprintf(cf, "  \"intermediate_size\": %u,\n", m->ffn_dim);
    fprintf(cf, "  \"vocab_size\": %u,\n", m->vocab_size);
    fprintf(cf, "  \"rms_norm_eps\": %.9g,\n", (double)m->rms_eps);
    fprintf(cf, "  \"rope_theta\": %.9g,\n", (double)m->rope_theta);
    fprintf(cf, "  \"tie_word_embeddings\": %s,\n", m->tie_word_embeddings ? "true" : "false");
    fprintf(cf, "  \"quantization_config\": {\"quant_method\": \"fp8\", \"fmt\": \"e4m3\", \"weight_block_size\": [%u, %u]}", block_r, block_c);
    if (is_mla) {
        fprintf(cf, ",\n  \"kv_lora_rank\": %u,\n  \"qk_nope_head_dim\": %u,\n  \"qk_rope_head_dim\": %u,\n  \"v_head_dim\": %u,\n  \"mla_sparse_topk_blocks\": %u",
                m->mla_kv_lora_rank, m->mla_qk_nope_dim, m->mla_qk_rope_dim,
                m->mla_v_head_dim, m->mla_sparse_topk_blocks);
    }
    if (is_moe) {
        fprintf(cf, ",\n  \"n_routed_experts\": %u,\n  \"num_experts_per_tok\": %u,\n  \"moe_intermediate_size\": %u,\n  \"shared_intermediate_size\": %u,\n  \"scoring_func\": \"%s\"",
                m->n_routed_experts, m->n_experts_per_tok, m->moe_ffn_dim, m->shared_ffn_dim,
                m->moe_routing_kind == (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS ? "sigmoid" : "softmax");
    }
    fprintf(cf, "\n}\n");
    fclose(cf);

    size_t max_entries = 16u + (size_t)m->n_layers * (48u + (size_t)m->n_routed_experts * 6u);
    fp8_wr_entry_t *entries = (fp8_wr_entry_t *)calloc(max_entries, sizeof(fp8_wr_entry_t));
    if (!entries) return 0;
    size_t ne = 0u;
    int ok = 1;

    ok = ok && fp8_push_block_scaled_mat(entries, &ne, "model.embed_tokens.weight", "model.embed_tokens.weight_scale_inv",
                                         m->tok_embed, m->vocab_size, H, block_r, block_c);
    ok = ok && fp8_push_f32(entries, &ne, "model.norm.weight", m->rms_final, 1u, H, 0u);
    if (!m->tie_word_embeddings && m->lm_head) {
        ok = ok && fp8_push_block_scaled_mat(entries, &ne, "lm_head.weight", "lm_head.weight_scale_inv",
                                             m->lm_head, m->vocab_size, H, block_r, block_c);
    }

    char wname[160], sname[160];
    for (uint32_t l = 0u; ok && l < m->n_layers; ++l) {
        const kont_layer_weights_t *lw = &m->layers[l];
        snprintf(wname, sizeof(wname), "model.layers.%u.input_layernorm.weight", l);
        ok = ok && fp8_push_f32(entries, &ne, wname, lw->rms_att, 1u, H, 0u);
        snprintf(wname, sizeof(wname), "model.layers.%u.post_attention_layernorm.weight", l);
        ok = ok && fp8_push_f32(entries, &ne, wname, lw->rms_ffn, 1u, H, 0u);
        snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.o_proj.weight", l);
        snprintf(sname, sizeof(sname), "model.layers.%u.self_attn.o_proj.weight_scale_inv", l);
        ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->wo, H, H, block_r, block_c);

        if (is_mla) {
            uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
            snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.q_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.self_attn.q_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->mla_w_q, m->n_heads * q_hd, H, block_r, block_c);
            snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.kv_a_layernorm.weight", l);
            ok = ok && fp8_push_f32(entries, &ne, wname, lw->mla_kv_norm, 1u, m->mla_kv_lora_rank, 0u);
            snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.kv_a_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.self_attn.kv_a_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->mla_w_dkv, m->mla_kv_lora_rank, H, block_r, block_c);
            snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.k_rope_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.self_attn.k_rope_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->mla_w_kr, m->mla_qk_rope_dim, H, block_r, block_c);
            snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.k_b_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.self_attn.k_b_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->mla_w_uk, m->n_heads * m->mla_qk_nope_dim, m->mla_kv_lora_rank, block_r, block_c);
            snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.v_b_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.self_attn.v_b_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->mla_w_uv, m->n_heads * m->mla_v_head_dim, m->mla_kv_lora_rank, block_r, block_c);
        } else {
            snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.q_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.self_attn.q_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->wq, H, H, block_r, block_c);
            snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.k_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.self_attn.k_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->wk, m->kv_dim, H, block_r, block_c);
            snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.v_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.self_attn.v_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->wv, m->kv_dim, H, block_r, block_c);
            if (m->has_qk_norm && lw->q_norm && lw->k_norm) {
                snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.q_norm.weight", l);
                ok = ok && fp8_push_f32(entries, &ne, wname, lw->q_norm, 1u, m->head_dim, 0u);
                snprintf(wname, sizeof(wname), "model.layers.%u.self_attn.k_norm.weight", l);
                ok = ok && fp8_push_f32(entries, &ne, wname, lw->k_norm, 1u, m->head_dim, 0u);
            }
        }

        if (is_moe) {
            snprintf(wname, sizeof(wname), "model.layers.%u.mlp.gate.weight", l);
            ok = ok && fp8_push_f32(entries, &ne, wname, lw->moe_router, 2u, m->n_routed_experts, H);
            if (lw->moe_router_bias) {
                snprintf(wname, sizeof(wname), "model.layers.%u.mlp.gate.e_score_correction_bias", l);
                ok = ok && fp8_push_f32(entries, &ne, wname, lw->moe_router_bias, 1u, m->n_routed_experts, 0u);
            }
            for (uint32_t e = 0u; ok && e < m->n_routed_experts; ++e) {
                snprintf(wname, sizeof(wname), "model.layers.%u.mlp.experts.%u.gate_proj.weight", l, e);
                snprintf(sname, sizeof(sname), "model.layers.%u.mlp.experts.%u.gate_proj.weight_scale_inv", l, e);
                ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname,
                                                     lw->moe_w_gate + (size_t)e * m->moe_ffn_dim * H, m->moe_ffn_dim, H, block_r, block_c);
                snprintf(wname, sizeof(wname), "model.layers.%u.mlp.experts.%u.up_proj.weight", l, e);
                snprintf(sname, sizeof(sname), "model.layers.%u.mlp.experts.%u.up_proj.weight_scale_inv", l, e);
                ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname,
                                                     lw->moe_w_up + (size_t)e * m->moe_ffn_dim * H, m->moe_ffn_dim, H, block_r, block_c);
                snprintf(wname, sizeof(wname), "model.layers.%u.mlp.experts.%u.down_proj.weight", l, e);
                snprintf(sname, sizeof(sname), "model.layers.%u.mlp.experts.%u.down_proj.weight_scale_inv", l, e);
                ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname,
                                                     lw->moe_w_down + (size_t)e * H * m->moe_ffn_dim, H, m->moe_ffn_dim, block_r, block_c);
            }
            if (m->shared_ffn_dim > 0u) {
                snprintf(wname, sizeof(wname), "model.layers.%u.mlp.shared_experts.gate_proj.weight", l);
                snprintf(sname, sizeof(sname), "model.layers.%u.mlp.shared_experts.gate_proj.weight_scale_inv", l);
                ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->moe_sh_gate, m->shared_ffn_dim, H, block_r, block_c);
                snprintf(wname, sizeof(wname), "model.layers.%u.mlp.shared_experts.up_proj.weight", l);
                snprintf(sname, sizeof(sname), "model.layers.%u.mlp.shared_experts.up_proj.weight_scale_inv", l);
                ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->moe_sh_up, m->shared_ffn_dim, H, block_r, block_c);
                snprintf(wname, sizeof(wname), "model.layers.%u.mlp.shared_experts.down_proj.weight", l);
                snprintf(sname, sizeof(sname), "model.layers.%u.mlp.shared_experts.down_proj.weight_scale_inv", l);
                ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->moe_sh_down, H, m->shared_ffn_dim, block_r, block_c);
            }
        } else {
            snprintf(wname, sizeof(wname), "model.layers.%u.mlp.gate_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.mlp.gate_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->w_gate, m->ffn_dim, H, block_r, block_c);
            snprintf(wname, sizeof(wname), "model.layers.%u.mlp.up_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.mlp.up_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->w_up, m->ffn_dim, H, block_r, block_c);
            snprintf(wname, sizeof(wname), "model.layers.%u.mlp.down_proj.weight", l);
            snprintf(sname, sizeof(sname), "model.layers.%u.mlp.down_proj.weight_scale_inv", l);
            ok = ok && fp8_push_block_scaled_mat(entries, &ne, wname, sname, lw->w_down, H, m->ffn_dim, block_r, block_c);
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
                fp8_wr_entry_t *e = &entries[i];
                if (i > 0u) pos += (size_t)snprintf(hdr + pos, hdr_cap - pos, ",");
                if (e->rank == 1u) {
                    pos += (size_t)snprintf(hdr + pos, hdr_cap - pos,
                        "\"%s\":{\"dtype\":\"%s\",\"shape\":[%zu],\"data_offsets\":[%zu,%zu]}",
                        e->name, e->dtype, e->shape[0], data_off, data_off + e->nbytes);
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
 * 3. Live Multi-Backend Oracle: Block-Scaled FP8 vs Exact Dequantized F32
 *    Across Parametric `[64, 64]` & `[128, 128]` on DSA-MLA+MoE & GQA+QK-Norm+MoE
 * ========================================================================= */

static void amplify_block_dynamic_range(float *w, uint32_t rows, uint32_t cols, uint32_t br, uint32_t bc) {
    if (!w) return;
    for (uint32_t r = 0u; r < rows; ++r) {
        for (uint32_t c = 0u; c < cols; ++c) {
            uint32_t parity = ((r / br) + (c / bc)) & 1u;
            /* Alternating 0.25x and 6.0x per block ensures non-trivial block scales (24x ratio). */
            w[(size_t)r * cols + c] *= parity ? 6.0f : 0.25f;
        }
    }
}

static kont_model_t *materialize_f32_reference_from_fp8(const kont_model_t *m_fp8) {
    if (!m_fp8) return NULL;
    const int is_mla = (m_fp8->state_kind == (uint32_t)KONT_STATE_MLA_LATENT);
    kont_model_t *ref = is_mla
        ? kont_model_create_mla_moe(m_fp8->n_layers, m_fp8->hidden_dim, m_fp8->n_heads,
                                    m_fp8->mla_kv_lora_rank, m_fp8->mla_qk_nope_dim, m_fp8->mla_qk_rope_dim,
                                    m_fp8->n_routed_experts, m_fp8->n_experts_per_tok,
                                    m_fp8->moe_ffn_dim, m_fp8->shared_ffn_dim,
                                    m_fp8->vocab_size, m_fp8->tokens_per_block, 1ULL)
        : kont_model_create_gqa_moe(m_fp8->n_layers, m_fp8->hidden_dim, m_fp8->n_heads, m_fp8->n_kv_heads,
                                    m_fp8->has_qk_norm, m_fp8->n_routed_experts, m_fp8->n_experts_per_tok,
                                    m_fp8->moe_ffn_dim, m_fp8->shared_ffn_dim,
                                    m_fp8->vocab_size, m_fp8->tokens_per_block, 1ULL);
    if (!ref) return NULL;
    ref->mla_sparse_topk_blocks = m_fp8->mla_sparse_topk_blocks;
    ref->moe_routing_kind       = m_fp8->moe_routing_kind;
    ref->rms_eps                = m_fp8->rms_eps;
    ref->rope_theta             = m_fp8->rope_theta;
    ref->rope_neox              = m_fp8->rope_neox;
    (void)kont_model_set_kv_dtype(ref, (int32_t)kont_model_kv_dtype(m_fp8));

    const uint32_t H = m_fp8->hidden_dim;
    for (uint32_t r = 0u; r < m_fp8->vocab_size; ++r) {
        kont_cpu_dequant_wt_row(&m_fp8->wt_tok_embed, r, ref->tok_embed + (size_t)r * H, H);
        kont_cpu_dequant_wt_row(&m_fp8->wt_lm_head,   r, ref->lm_head   + (size_t)r * H, H);
    }
    memcpy(ref->rms_final, m_fp8->rms_final, (size_t)H * sizeof(float));

    for (uint32_t l = 0u; l < m_fp8->n_layers; ++l) {
        const kont_layer_weights_t *src = &m_fp8->layers[l];
        kont_layer_weights_t       *dst = &ref->layers[l];
        memcpy(dst->rms_att, src->rms_att, (size_t)H * sizeof(float));
        memcpy(dst->rms_ffn, src->rms_ffn, (size_t)H * sizeof(float));
        for (uint32_t r = 0u; r < H; ++r) kont_cpu_dequant_wt_row(&src->wt_o, r, dst->wo + (size_t)r * H, H);
        if (is_mla) {
            uint32_t q_hd = m_fp8->mla_qk_nope_dim + m_fp8->mla_qk_rope_dim;
            memcpy(dst->mla_kv_norm, src->mla_kv_norm, (size_t)m_fp8->mla_kv_lora_rank * sizeof(float));
            for (uint32_t r = 0u; r < m_fp8->n_heads * q_hd; ++r)
                kont_cpu_dequant_wt_row(&src->wt_mla_q, r, dst->mla_w_q + (size_t)r * H, H);
            for (uint32_t r = 0u; r < m_fp8->mla_kv_lora_rank; ++r)
                kont_cpu_dequant_wt_row(&src->wt_mla_dkv, r, dst->mla_w_dkv + (size_t)r * H, H);
            for (uint32_t r = 0u; r < m_fp8->mla_qk_rope_dim; ++r)
                kont_cpu_dequant_wt_row(&src->wt_mla_kr, r, dst->mla_w_kr + (size_t)r * H, H);
            for (uint32_t r = 0u; r < m_fp8->n_heads * m_fp8->mla_qk_nope_dim; ++r)
                kont_cpu_dequant_wt_row(&src->wt_mla_uk, r, dst->mla_w_uk + (size_t)r * m_fp8->mla_kv_lora_rank, m_fp8->mla_kv_lora_rank);
            for (uint32_t r = 0u; r < m_fp8->n_heads * m_fp8->mla_v_head_dim; ++r)
                kont_cpu_dequant_wt_row(&src->wt_mla_uv, r, dst->mla_w_uv + (size_t)r * m_fp8->mla_kv_lora_rank, m_fp8->mla_kv_lora_rank);
        } else {
            for (uint32_t r = 0u; r < H; ++r) kont_cpu_dequant_wt_row(&src->wt_q, r, dst->wq + (size_t)r * H, H);
            for (uint32_t r = 0u; r < m_fp8->kv_dim; ++r) {
                kont_cpu_dequant_wt_row(&src->wt_k, r, dst->wk + (size_t)r * H, H);
                kont_cpu_dequant_wt_row(&src->wt_v, r, dst->wv + (size_t)r * H, H);
            }
            if (m_fp8->has_qk_norm && src->q_norm && src->k_norm) {
                memcpy(dst->q_norm, src->q_norm, (size_t)m_fp8->head_dim * sizeof(float));
                memcpy(dst->k_norm, src->k_norm, (size_t)m_fp8->head_dim * sizeof(float));
            }
        }
        if (m_fp8->n_routed_experts > 0u) {
            for (uint32_t r = 0u; r < m_fp8->n_routed_experts; ++r)
                kont_cpu_dequant_wt_row(&src->wt_moe_router, r, dst->moe_router + (size_t)r * H, H);
            if (src->moe_router_bias && dst->moe_router_bias)
                memcpy(dst->moe_router_bias, src->moe_router_bias, (size_t)m_fp8->n_routed_experts * sizeof(float));
            for (uint32_t r = 0u; r < m_fp8->n_routed_experts * m_fp8->moe_ffn_dim; ++r) {
                kont_cpu_dequant_wt_row(&src->wt_moe_gate, r, dst->moe_w_gate + (size_t)r * H, H);
                kont_cpu_dequant_wt_row(&src->wt_moe_up,   r, dst->moe_w_up   + (size_t)r * H, H);
            }
            for (uint32_t r = 0u; r < m_fp8->n_routed_experts * H; ++r)
                kont_cpu_dequant_wt_row(&src->wt_moe_down, r, dst->moe_w_down + (size_t)r * m_fp8->moe_ffn_dim, m_fp8->moe_ffn_dim);
            if (m_fp8->shared_ffn_dim > 0u) {
                for (uint32_t r = 0u; r < m_fp8->shared_ffn_dim; ++r) {
                    kont_cpu_dequant_wt_row(&src->wt_moe_sh_gate, r, dst->moe_sh_gate + (size_t)r * H, H);
                    kont_cpu_dequant_wt_row(&src->wt_moe_sh_up,   r, dst->moe_sh_up   + (size_t)r * H, H);
                }
                for (uint32_t r = 0u; r < H; ++r)
                    kont_cpu_dequant_wt_row(&src->wt_moe_sh_down, r, dst->moe_sh_down + (size_t)r * m_fp8->shared_ffn_dim, m_fp8->shared_ffn_dim);
            }
        }
    }
    return ref;
}

int32_t kont_verify_fp8_block_scale_0ulp(const char *backend_name) {
    if (!backend_name) return 0;
    const uint32_t block_sizes[2] = { 64u, 128u };
    int all_ok = 1;

    for (int mode = 0; all_ok && mode < 2; ++mode) {
        const int is_mla = (mode == 0);
        for (int bi = 0; all_ok && bi < 2; ++bi) {
            uint32_t bs = block_sizes[bi];
            kont_model_t *m_src = is_mla
                ? kont_model_create_mla_moe(2u, 256u, 4u, 256u, 64u, 32u, 4u, 2u, 256u, 256u, 128u, 8u, 9600ULL + (uint64_t)(mode * 10 + bi))
                : kont_model_create_gqa_moe(2u, 256u, 4u, 2u, 1u, 4u, 2u, 256u, 256u, 128u, 8u, 9700ULL + (uint64_t)(mode * 10 + bi));
            if (!m_src) return 0;
            (void)kont_model_set_moe_routing_kind(m_src, (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS);
            if (is_mla) (void)kont_model_set_mla_sparse_topk_blocks(m_src, 3u);

            /* Amplify alternating blocks so scale_inv varies by 24x (catches any unscaled fallback). */
            amplify_block_dynamic_range(m_src->lm_head, m_src->vocab_size, m_src->hidden_dim, bs, bs);
            for (uint32_t l = 0u; l < m_src->n_layers; ++l) {
                amplify_block_dynamic_range(m_src->layers[l].wo, m_src->hidden_dim, m_src->hidden_dim, bs, bs);
                amplify_block_dynamic_range(m_src->layers[l].moe_w_gate, m_src->n_routed_experts * m_src->moe_ffn_dim, m_src->hidden_dim, bs, bs);
                if (is_mla) amplify_block_dynamic_range(m_src->layers[l].mla_w_uk, m_src->n_heads * m_src->mla_qk_nope_dim, m_src->mla_kv_lora_rank, bs, bs);
                else        amplify_block_dynamic_range(m_src->layers[l].wq, m_src->hidden_dim, m_src->hidden_dim, bs, bs);
            }

            char st_dir[256], cfg_p[300], bin_p[300];
            snprintf(st_dir, sizeof(st_dir), "/tmp/kont-fp8blk-%ld-%d-%u", (long)getpid(), mode, bs);
            snprintf(cfg_p,  sizeof(cfg_p),  "%s/config.json", st_dir);
            snprintf(bin_p,  sizeof(bin_p),  "%s/model.safetensors", st_dir);
            int saved = kont_model_save_safetensors_fp8_block_dir(m_src, st_dir, bs, bs);
            kont_model_destroy(m_src);
            if (!saved) return 0;

            kont_model_t *m_fp8 = kont_model_load(st_dir, "safetensors", "fp8_e4m3", 8u);
            unlink(cfg_p); unlink(bin_p); rmdir(st_dir);
            if (!m_fp8 || m_fp8->fp8_block_r != bs || m_fp8->fp8_block_c != bs || !m_fp8->layers[0].wt_o.scale_inv) {
                kont_model_destroy(m_fp8);
                return 0;
            }
            (void)kont_model_set_kv_dtype(m_fp8, (int32_t)KONT_DTYPE_Q8_0);
            kont_model_t *m_ref = materialize_f32_reference_from_fp8(m_fp8);
            if (!m_ref) { kont_model_destroy(m_fp8); return 0; }

            kont_arena_t  *a_fp8 = kont_arena_create(64u, kont_model_kv_block_bytes(m_fp8));
            kont_arena_t  *a_ref = kont_arena_create(64u, kont_model_kv_block_bytes(m_ref));
            kont_engine_t *e_fp8 = a_fp8 ? kont_engine_create(backend_name, m_fp8, a_fp8, 4u, 64u) : NULL;
            kont_engine_t *e_ref = a_ref ? kont_engine_create(backend_name, m_ref, a_ref, 1u, 64u) : NULL;
            kont_batch_ctx_t *bc = kont_batch_ctx_create(m_fp8, 4u, 64u);
            if (!a_fp8 || !a_ref || !e_fp8 || !e_ref || !bc) {
                all_ok = 0;
            } else {
                const uint32_t prefill_n = is_mla ? 26u : 10u;
                kont_seq_t *s_fp8 = kont_seq_create(a_fp8, 8u);
                kont_seq_t *s_ref = kont_seq_create(a_ref, 8u);
                for (uint32_t p = 0u; all_ok && p < prefill_n; ++p) {
                    int32_t tok = (int32_t)((p * 13u + 3u) % 128u);
                    int32_t lg  = (p + 1u == prefill_n) ? 1 : 0;
                    kont_batch_reset(bc); kont_batch_push(bc, s_fp8, p, tok, NULL);
                    if (kont_engine_batch_exec(e_fp8, bc, 1, lg) != 1) all_ok = 0;
                    kont_batch_reset(bc); kont_batch_push(bc, s_ref, p, tok, NULL);
                    if (kont_engine_batch_exec(e_ref, bc, 1, lg) != 1) all_ok = 0;
                }
                if (all_ok) {
                    const float *l_fp8 = kont_engine_batch_logits_ptr(e_fp8, 0u);
                    const float *l_ref = kont_engine_batch_logits_ptr(e_ref, 0u);
                    if (!l_fp8 || !l_ref) all_ok = 0;
                    else {
                        float max_diff = 0.0f;
                        int32_t t_fp8 = 0, t_ref = 0;
                        float bv_fp8 = -1e30f, bv_ref = -1e30f;
                        for (uint32_t v = 0u; v < m_fp8->vocab_size; ++v) {
                            if (l_fp8[v] > bv_fp8) { bv_fp8 = l_fp8[v]; t_fp8 = (int32_t)v; }
                            if (l_ref[v] > bv_ref) { bv_ref = l_ref[v]; t_ref = (int32_t)v; }
                            float d = fabsf(l_fp8[v] - l_ref[v]);
                            if (d > max_diff) max_diff = d;
                        }
                        if (t_fp8 != t_ref || !(max_diff < 5e-3f)) all_ok = 0;

                        /* B=1 == B=4 memcmp==0 invariance check on block-scaled FP8! */
                        kont_seq_t *s_b1 = kont_seq_fork(s_fp8);
                        kont_seq_t *s_b4[4];
                        for (uint32_t b = 0u; b < 4u; ++b) s_b4[b] = kont_seq_fork(s_fp8);
                        kont_batch_reset(bc); kont_batch_push(bc, s_b1, prefill_n, t_fp8, NULL);
                        if (kont_engine_batch_exec(e_fp8, bc, 1, 1) != 1) all_ok = 0;
                        float *b1_copy = (float *)malloc((size_t)m_fp8->vocab_size * sizeof(float));
                        if (!b1_copy) all_ok = 0;
                        else {
                            memcpy(b1_copy, kont_engine_batch_logits_ptr(e_fp8, 0u), (size_t)m_fp8->vocab_size * sizeof(float));
                            kont_batch_reset(bc);
                            for (uint32_t b = 0u; b < 4u; ++b) {
                                kont_batch_push(bc, s_b4[b], prefill_n, (b == 0u) ? t_fp8 : (int32_t)((t_fp8 + b * 5u) % 128u), NULL);
                            }
                            if (kont_engine_batch_exec(e_fp8, bc, 1, 1) != 4 ||
                                memcmp(b1_copy, kont_engine_batch_logits_ptr(e_fp8, 0u), (size_t)m_fp8->vocab_size * sizeof(float)) != 0) {
                                all_ok = 0;
                            }
                            free(b1_copy);
                        }
                        for (uint32_t b = 0u; b < 4u; ++b) (void)kont_seq_release_all(s_b4[b]);
                        (void)kont_seq_release_all(s_b1);
                    }
                }
                (void)kont_seq_release_all(s_fp8);
                (void)kont_seq_release_all(s_ref);
            }
            kont_batch_ctx_destroy(bc);
            kont_engine_destroy(e_fp8);
            kont_engine_destroy(e_ref);
            if (a_fp8 && kont_arena_live_blocks(a_fp8) != 0u) all_ok = 0;
            if (a_ref && kont_arena_live_blocks(a_ref) != 0u) all_ok = 0;
            kont_arena_destroy(a_fp8);
            kont_arena_destroy(a_ref);
            kont_model_destroy(m_fp8);
            kont_model_destroy(m_ref);
        }
    }
    return all_ok ? 1 : 0;
}
