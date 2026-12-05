/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Unified Model-Blind Table-Driven HuggingFace Safetensors Loader
 * (`csrc/formats/safetensors_profile.c`):
 *
 *   Single table-driven loader backed by `kont_weight_binding_table_t`
 *   (lowered from Scheme POO `ModelProfile.` configs). Replaces duplicated
 *   per-family Safetensors loaders across Dense GQA (+ QKV bias / QK-Norm),
 *   DeepSeek MLA / DSA Sparse-MLA, Hybrid Gated DeltaNet SSM + GQA, Dense
 *   SwiGLU, Sparse MoE (3D stacked or per-expert + shared experts), and
 *   parametric 2D block-scaled FP8 across all canonical Kontinuum dtypes.
 */

#include "kont_container_bounds.h"
#include "kont_weight_binding.h"
#include "safetensors_common.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern void kont_st_parse_scalar_controls(const char *cfg, uint32_t H, uint32_t wmf, float *e_out, float *a_out, float *f_out);
extern int  kont_st_load_fused_moe_gate_up(const kont_weight_binding_table_t *wb, const kont_hf_shards_t *hs, uint32_t lmask, uint32_t layer,
                                           kont_weight_tensor_t *wt_g, kont_weight_tensor_t *wt_u, uint32_t E, uint32_t moe_ffn, uint32_t H, kont_dtype_t dt);

/* =========================================================================
 * 1. Table-Driven Safetensors Tensor Resolution & Pure Layout Transforms
 * ========================================================================= */

static kont_dtype_t st_effective_target_dt(kont_dtype_t target_dt, uint32_t cols) {
    if ((target_dt == KONT_DTYPE_Q4_K_M || target_dt == KONT_DTYPE_Q6_K) && (cols & 255u) != 0u) {
        return KONT_DTYPE_Q8_0;
    }
    if (target_dt == KONT_DTYPE_PTQ1_0 && (cols & 127u) != 0u) {
        return KONT_DTYPE_Q8_0;
    }
    return target_dt;
}

static int st_resolve_role(const kont_weight_binding_table_t *wb,
                           const kont_hf_shards_t *hs,
                           uint16_t role_id,
                           uint32_t lmask,
                           uint32_t layer_idx,
                           uint32_t exp_idx,
                           uint32_t *sh_out,
                           char *dstr_out,
                           size_t *s0_out,
                           size_t *s1_out) {
    char tname[160];
    for (uint32_t k = 0u; ; ++k) {
        const kont_weight_binding_entry_t *e =
            kont_weight_binding_nth_match(wb, role_id, lmask, 1, k);
        if (!e) return 0;
        if (!kont_weight_binding_format2(e->st_pat, layer_idx, exp_idx, tname, sizeof(tname))) {
            continue;
        }
        if (kont_hf_shards_find(hs, tname, sh_out, dstr_out, s0_out, s1_out)) {
            return 1;
        }
    }
}

static int st_load_role_vec_f32(const kont_weight_binding_table_t *wb,
                                const kont_hf_shards_t *hs,
                                uint16_t role_id,
                                uint32_t lmask,
                                uint32_t layer_idx,
                                float *dst,
                                uint32_t len) {
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    if (!st_resolve_role(wb, hs, role_id, lmask, layer_idx, 0u, &sh, dstr, &s0, &s1)) return 0;
    return kont_load_tensor_f32_from_mmap(dst, len, hs->shards[sh].data_base,
                                          hs->shards[sh].data_size, dstr, s0, s1);
}

static int st_load_role_matrix_wt(const kont_weight_binding_table_t *wb,
                                  const kont_hf_shards_t *hs,
                                  uint16_t role_id,
                                  uint32_t lmask,
                                  uint32_t layer_idx,
                                  kont_weight_tensor_t *wt,
                                  uint32_t rows,
                                  uint32_t cols,
                                  kont_dtype_t target_dt) {
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    kont_dtype_t src_dt = KONT_DTYPE_F32;
    if (!st_resolve_role(wb, hs, role_id, lmask, layer_idx, 0u, &sh, dstr, &s0, &s1) ||
        !kont_st_dtype_str_to_kont(dstr, &src_dt) ||
        s1 < s0 || s1 > hs->shards[sh].data_size) {
        return 0;
    }
    kont_dtype_t eff_dt = st_effective_target_dt(target_dt, cols);
    return kont_st_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                          rows, cols, eff_dt);
}

/* Transform `KONT_WTRANS_CONCAT_QKV_PARTS`: fused `SSM_QKV` OR split `SSM_Q/K/V` -> `[Q; K; V]`. */
static int st_load_role_ssm_qkv_wt(const kont_weight_binding_table_t *wb,
                                   const kont_hf_shards_t *hs,
                                   uint32_t lmask,
                                   uint32_t layer,
                                   kont_weight_tensor_t *wt,
                                   uint32_t d_k,
                                   uint32_t d_v,
                                   uint32_t H,
                                   kont_dtype_t target_dt) {
    uint32_t two_dk = 0u, d_qkv = 0u;
    if (!kont_mul_u32_checked(2u, d_k, &two_dk) ||
        !kont_add_u32_checked(two_dk, d_v, &d_qkv) || d_qkv == 0u || H == 0u) {
        return 0;
    }
    kont_dtype_t eff_dt = st_effective_target_dt(target_dt, H);
    uint32_t sh = 0u;
    char dstr[16];
    size_t s0 = 0u, s1 = 0u;
    if (st_resolve_role(wb, hs, KONT_WROLE_SSM_QKV, lmask, layer, 0u, &sh, dstr, &s0, &s1)) {
        kont_dtype_t src_dt = KONT_DTYPE_F32;
        if (!kont_st_dtype_str_to_kont(dstr, &src_dt)) return 0;
        size_t need_b = kont_dtype_matrix_bytes(src_dt, d_qkv, H);
        if (!kont_st_validate_tensor_span(s0, s1, hs->shards[sh].data_size, 1u, need_b)) return 0;
        return kont_st_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                              d_qkv, H, eff_dt);
    }

    const uint16_t part_roles[3] = { KONT_WROLE_SSM_Q, KONT_WROLE_SSM_K, KONT_WROLE_SSM_V };
    const uint32_t part_rows[3]  = { d_k, d_k, d_v };
    uint32_t shs[3];
    size_t offs0[3], offs1[3];
    kont_dtype_t dts[3];
    for (int p = 0; p < 3; ++p) {
        if (!st_resolve_role(wb, hs, part_roles[p], lmask, layer, 0u, &shs[p], dstr, &offs0[p], &offs1[p]) ||
            !kont_st_dtype_str_to_kont(dstr, &dts[p])) {
            return 0;
        }
        size_t pneed = kont_dtype_matrix_bytes(dts[p], part_rows[p], H);
        if (!kont_st_validate_tensor_span(offs0[p], offs1[p], hs->shards[shs[p]].data_size, 1u, pneed)) {
            return 0;
        }
    }
    if (dts[0] == eff_dt && dts[1] == eff_dt && dts[2] == eff_dt) {
        size_t need_q = kont_dtype_matrix_bytes(eff_dt, d_k, H);
        size_t need_v = kont_dtype_matrix_bytes(eff_dt, d_v, H);
        uint64_t two_q = 0ULL;
        if (need_q == 0u || need_v == 0u ||
            !kont_mul_u64_checked(2ULL, (uint64_t)need_q, &two_q) ||
            two_q > (uint64_t)SIZE_MAX - (uint64_t)need_v) {
            return 0;
        }
        size_t tot = (size_t)two_q + need_v;
        uint8_t *buf = kont_alloc_aligned_u8(tot);
        if (!buf) return 0;
        memcpy(buf,               hs->shards[shs[0]].data_base + offs0[0], need_q);
        memcpy(buf + need_q,      hs->shards[shs[1]].data_base + offs0[1], need_q);
        memcpy(buf + 2u * need_q, hs->shards[shs[2]].data_base + offs0[2], need_v);
        wt->data = buf; wt->byte_len = tot; wt->rows = d_qkv; wt->cols = H;
        wt->dtype = eff_dt; wt->owned = 1u;
        return 1;
    }

    uint64_t tot_elems = 0ULL, tot_f32_b = 0ULL;
    if (!kont_mul_u64_checked((uint64_t)d_qkv, (uint64_t)H, &tot_elems) ||
        !kont_mul_u64_checked(tot_elems, (uint64_t)sizeof(float), &tot_f32_b) ||
        tot_f32_b > (uint64_t)SIZE_MAX) {
        return 0;
    }
    float *tmp = (float *)malloc((size_t)tot_f32_b);
    if (!tmp) return 0;
    size_t row_off = 0u;
    int ok = 1;
    for (int p = 0; ok && p < 3; ++p) {
        size_t elems = (size_t)part_rows[p] * H;
        if (!kont_st_decode_slice_to_f32(tmp + row_off * H, elems,
                                         hs->shards[shs[p]].data_base + offs0[p],
                                         offs1[p] - offs0[p], dts[p])) {
            ok = 0;
        }
        row_off += part_rows[p];
    }
    if (ok) ok = kont_st_pack_f32_into_wt(wt, tmp, d_qkv, H, eff_dt);
    free(tmp);
    return ok;
}

/* Transform `KONT_WTRANS_EXPERT_3D_OR_PER_EXP`: 3D stacked OR per-expert `e = 0..E-1`. */
static int st_load_role_moe_expert_wt(const kont_weight_binding_table_t *wb,
                                      const kont_hf_shards_t *hs,
                                      uint16_t role_id,
                                      uint32_t lmask,
                                      uint32_t layer,
                                      kont_weight_tensor_t *wt,
                                      uint32_t n_experts,
                                      uint32_t rows_per_exp,
                                      uint32_t cols,
                                      kont_dtype_t target_dt) {
    kont_dtype_t eff_dt = st_effective_target_dt(target_dt, cols);
    char tname[160], dstr[16];
    uint32_t sh = 0u;
    size_t s0 = 0u, s1 = 0u;

    /* Pass 1: Look for any 1-placeholder 3D stacked pattern matching `(role_id, lmask)`. */
    for (uint32_t k = 0u; ; ++k) {
        const kont_weight_binding_entry_t *e = kont_weight_binding_nth_match(wb, role_id, lmask, 1, k);
        if (!e) break;
        const char *p1 = strstr(e->st_pat, "%u");
        const char *p2 = p1 ? strstr(p1 + 2, "%u") : NULL;
        if (p2) continue; /* Per-expert 2-placeholder pattern handled in Pass 2 */
        if (kont_weight_binding_format2(e->st_pat, layer, 0u, tname, sizeof(tname)) &&
            kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
            kont_dtype_t src_dt = KONT_DTYPE_F32;
            if (!kont_st_dtype_str_to_kont(dstr, &src_dt) || s1 < s0 || s1 > hs->shards[sh].data_size) return 0;
            return kont_st_load_raw_slice_into_wt(wt, hs->shards[sh].data_base + s0, s1 - s0, src_dt,
                                                  n_experts * rows_per_exp, cols, eff_dt);
        }
    }

    /* Pass 2: Look for a 2-placeholder per-expert pattern `(layer, expert)`. */
    const kont_weight_binding_entry_t *pe = NULL;
    kont_dtype_t first_dt = KONT_DTYPE_F32;
    for (uint32_t k = 0u; ; ++k) {
        const kont_weight_binding_entry_t *e = kont_weight_binding_nth_match(wb, role_id, lmask, 1, k);
        if (!e) break;
        const char *p1 = strstr(e->st_pat, "%u");
        const char *p2 = p1 ? strstr(p1 + 2, "%u") : NULL;
        if (!p2) continue;
        if (kont_weight_binding_format2(e->st_pat, layer, 0u, tname, sizeof(tname)) &&
            kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) &&
            kont_st_dtype_str_to_kont(dstr, &first_dt)) {
            pe = e;
            break;
        }
    }
    if (!pe) return 0;

    size_t exp_elems = (size_t)rows_per_exp * cols;
    size_t tot_rows  = (size_t)n_experts * rows_per_exp;
    if (first_dt == eff_dt) {
        size_t exp_bytes = kont_dtype_matrix_bytes(eff_dt, rows_per_exp, cols);
        if (exp_bytes == 0u) return 0;
        uint8_t *buf = kont_alloc_aligned_u8((size_t)n_experts * exp_bytes);
        if (!buf) return 0;
        for (uint32_t ei = 0u; ei < n_experts; ++ei) {
            kont_dtype_t edt = KONT_DTYPE_F32;
            if (!kont_weight_binding_format2(pe->st_pat, layer, ei, tname, sizeof(tname)) ||
                !kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
                !kont_st_dtype_str_to_kont(dstr, &edt) || edt != eff_dt ||
                s1 < s0 || s1 > hs->shards[sh].data_size || (s1 - s0) != exp_bytes) {
                free(buf);
                return 0;
            }
            memcpy(buf + (size_t)ei * exp_bytes, hs->shards[sh].data_base + s0, exp_bytes);
        }
        wt->data = buf; wt->byte_len = (size_t)n_experts * exp_bytes;
        wt->rows = (uint32_t)tot_rows; wt->cols = cols; wt->dtype = eff_dt; wt->owned = 1u;
        return 1;
    }

    float *tmp = (float *)malloc(tot_rows * cols * sizeof(float));
    if (!tmp) return 0;
    int ok = 1;
    for (uint32_t ei = 0u; ok && ei < n_experts; ++ei) {
        kont_dtype_t edt = KONT_DTYPE_F32;
        if (!kont_weight_binding_format2(pe->st_pat, layer, ei, tname, sizeof(tname)) ||
            !kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1) ||
            !kont_st_dtype_str_to_kont(dstr, &edt) || s1 < s0 || s1 > hs->shards[sh].data_size ||
            !kont_st_decode_slice_to_f32(tmp + (size_t)ei * exp_elems, exp_elems,
                                         hs->shards[sh].data_base + s0, s1 - s0, edt)) {
            ok = 0;
        }
    }
    if (ok) ok = kont_st_pack_f32_into_wt(wt, tmp, (uint32_t)tot_rows, cols, eff_dt);
    free(tmp);
    return ok;
}

static int st_parse_layer_types_array(const char *cfg, uint32_t n_layers, uint8_t *kinds) {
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
        if (!q2 || q2 >= rb || count >= n_layers) return 0;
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

static int st_parse_attn_layer_flags(const char *cfg, uint32_t n_layers,
                                     uint32_t swa_w, uint32_t g_hd, uint32_t k_eq_v,
                                     uint8_t *flags) {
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
        if (!q2 || q2 >= rb || count >= n_layers) return 0;
        size_t len = (size_t)(q2 - (q1 + 1));
        if (len == 17u && memcmp(q1 + 1, "sliding_attention", 17u) == 0) {
            flags[count++] = (swa_w > 0u) ? (uint8_t)KONT_ALAYER_SWA : 0u;
        } else if ((len == 14u && memcmp(q1 + 1, "full_attention", 14u) == 0) ||
                   (len == 9u  && memcmp(q1 + 1, "attention", 9u) == 0) ||
                   (len == 3u  && memcmp(q1 + 1, "gqa", 3u) == 0)) {
            uint8_t f = 0u;
            if (g_hd > 0u) f |= (uint8_t)KONT_ALAYER_GLOBAL;
            if (k_eq_v)    f |= (uint8_t)KONT_ALAYER_K_EQ_V;
            flags[count++] = f;
        } else {
            return 0;
        }
        cur = q2 + 1;
    }
    return (count == n_layers) ? 1 : 0;
}

/* =========================================================================
 * 2. Unified Model-Blind HuggingFace Safetensors Loader Entrypoint
 * ========================================================================= */

kont_model_t *kont_load_hf_dir_profile(const char *model_dir,
                                       kont_dtype_t target_dtype,
                                       uint32_t tokens_per_block,
                                       uint32_t require_flags) {
    if (!model_dir || tokens_per_block == 0u || (uint32_t)target_dtype >= (uint32_t)KONT_DTYPE_COUNT) {
        return NULL;
    }
    const kont_weight_binding_table_t *wb = kont_weight_binding_active_get();
    const uint32_t wmf = wb ? wb->meta_flags : 0u;
    char *cfg = kont_st_read_config_json(model_dir);
    if (!cfg) return NULL;

    uint32_t n_layers = 0u, H = 0u, n_heads = 0u, n_kv_heads = 0u, ffn_dim = 0u, vocab = 0u;
    uint32_t explicit_head_dim = 0u, sliding_window = 0u, global_head_dim = 0u;
    uint32_t attn_k_eq_v = (wmf & KONT_WBT_META_ATTN_K_EQ_V) ? 1u : 0u;
    uint32_t ffn_act_kind = (wmf & KONT_WBT_META_FFN_GEGLU) ? KONT_ACT_GEGLU_TANH : KONT_ACT_SWIGLU;
    uint32_t tie_emb = 0u, qk_norm_cfg = 0u;
    uint32_t rope_neox = (wmf & KONT_WBT_META_EXPLICIT_ROPE)
        ? ((wmf & KONT_WBT_META_ROPE_NEOX) ? 1u : 0u) : 1u;
    float rms_eps = 1e-6f, rope_theta = 1000000.0f;
    float global_rope_theta = 0.0f, rope_local_freq = 0.0f, partial_rotary = 0.0f;
    uint32_t rope_dim = 0u, global_rope_dim = 0u;
    uint32_t r_kv = 0u, d_nope = 0u, d_rope = 0u, d_v = 0u, sparse_topk = 0u;
    uint32_t ssm_nh = 0u, ssm_dk = 0u, ssm_dv = 0u, ssm_ck = 0u, full_interval = 0u;
    uint32_t n_exp = 0u, k_tok = 0u, moe_ffn = 0u, sh_ffn = 0u, n_sh = 0u, routing_kind = 0u;
    char sfunc[32] = "";
    char act_str[32] = "";
    char sched_str[256] = "";

    int ok = kont_st_json_get_u32(cfg, "num_hidden_layers", &n_layers) &&
             kont_st_json_get_u32(cfg, "hidden_size", &H) &&
             kont_st_json_get_u32(cfg, "num_attention_heads", &n_heads) &&
             kont_st_json_get_u32(cfg, "vocab_size", &vocab);
    if (!kont_st_json_get_u32(cfg, "num_key_value_heads", &n_kv_heads)) n_kv_heads = n_heads;
    (void)kont_st_json_get_u32(cfg, "head_dim", &explicit_head_dim);
    (void)kont_st_json_get_u32(cfg, "sliding_window", &sliding_window);
    (void)kont_st_json_get_u32(cfg, "global_head_dim", &global_head_dim);
    (void)kont_st_json_get_bool(cfg, "attention_k_eq_v", &attn_k_eq_v);
    (void)kont_st_json_get_u32(cfg, "intermediate_size", &ffn_dim);
    (void)kont_st_json_get_f32(cfg, "rms_norm_eps", &rms_eps);
    (void)kont_st_json_get_f32(cfg, "rope_theta", &rope_theta);
    if (kont_st_json_get_f32(cfg, "rope_local_base_freq", &rope_local_freq) && rope_local_freq > 0.0f) {
        global_rope_theta = rope_theta;
        rope_theta = rope_local_freq;
    }
    if (kont_st_json_get_f32(cfg, "partial_rotary_factor", &partial_rotary) &&
        partial_rotary > 0.0f && partial_rotary < 1.0f) {
        if (global_head_dim > 0u) {
            global_rope_dim = ((uint32_t)((float)global_head_dim * partial_rotary + 0.5f)) & ~1u;
        } else {
            uint32_t eff_hd = (explicit_head_dim > 0u) ? explicit_head_dim : (n_heads > 0u ? H / n_heads : 0u);
            rope_dim = ((uint32_t)((float)eff_hd * partial_rotary + 0.5f)) & ~1u;
        }
    }
    if (!kont_st_json_get_str(cfg, "hidden_activation", act_str, sizeof(act_str))) {
        (void)kont_st_json_get_str(cfg, "hidden_act", act_str, sizeof(act_str));
    }
    if (act_str[0] != '\0') {
        if (strcmp(act_str, "gelu_pytorch_tanh") == 0 || strcmp(act_str, "gelu") == 0) {
            ffn_act_kind = KONT_ACT_GEGLU_TANH;
        } else if (strcmp(act_str, "silu") == 0 || strcmp(act_str, "swiglu") == 0) {
            ffn_act_kind = KONT_ACT_SWIGLU;
        }
    }
    (void)kont_st_json_get_bool(cfg, "tie_word_embeddings", &tie_emb);
    (void)kont_st_json_get_bool(cfg, "rope_neox", &rope_neox);
    (void)kont_st_json_get_bool(cfg, "qk_norm", &qk_norm_cfg);

    (void)kont_st_json_get_u32(cfg, "kv_lora_rank", &r_kv);
    (void)kont_st_json_get_u32(cfg, "qk_nope_head_dim", &d_nope);
    (void)kont_st_json_get_u32(cfg, "qk_rope_head_dim", &d_rope);
    (void)kont_st_json_get_u32(cfg, "v_head_dim", &d_v);
    (void)kont_st_json_get_u32(cfg, "mla_sparse_topk_blocks", &sparse_topk);

    if (!kont_st_json_get_u32(cfg, "linear_num_value_heads", &ssm_nh)) {
        if (!kont_st_json_get_u32(cfg, "ssm_n_heads", &ssm_nh)) {
            (void)kont_st_json_get_u32(cfg, "ssm_head_count", &ssm_nh);
        }
    }
    if (!kont_st_json_get_u32(cfg, "linear_key_head_dim", &ssm_dk)) {
        (void)kont_st_json_get_u32(cfg, "ssm_head_k_dim", &ssm_dk);
    }
    if (!kont_st_json_get_u32(cfg, "linear_value_head_dim", &ssm_dv)) {
        (void)kont_st_json_get_u32(cfg, "ssm_head_v_dim", &ssm_dv);
    }
    if (!kont_st_json_get_u32(cfg, "linear_conv_kernel_dim", &ssm_ck)) {
        (void)kont_st_json_get_u32(cfg, "ssm_conv_kernel", &ssm_ck);
    }
    (void)kont_st_json_get_u32(cfg, "full_attention_interval", &full_interval);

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
        if (strcmp(sfunc, "sigmoid") == 0)      routing_kind = (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS;
        else if (strcmp(sfunc, "softmax") == 0) routing_kind = (uint32_t)KONT_MOE_ROUTE_SOFTMAX;
        else ok = 0;
    }

    const int is_mla = (r_kv > 0u);
    const int is_ssm = (ssm_nh > 0u) || ((require_flags & KONT_ST_PROFILE_REQ_SSM) != 0u);
    const int is_moe = (n_exp > 0u);

    uint8_t *kinds = NULL;
    uint8_t *attn_flags = NULL;
    if (is_ssm) {
        kinds = (ok && n_layers > 0u) ? (uint8_t *)calloc(n_layers, sizeof(uint8_t)) : NULL;
        if (!kinds) ok = 0;
        if (ok) {
            if (st_parse_layer_types_array(cfg, n_layers, kinds)) {
                /* parsed from explicit `layer_types[]` */
            } else if (kont_st_json_get_str(cfg, "ssm_layer_kinds", sched_str, sizeof(sched_str)) &&
                       strlen(sched_str) == (size_t)n_layers) {
                for (uint32_t l = 0u; l < n_layers; ++l) {
                    if (sched_str[l] == 'S' || sched_str[l] == 's')      kinds[l] = (uint8_t)KONT_LAYER_DELTANET_SSM;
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
    } else if (!is_mla && ok && n_layers > 0u &&
               (strstr(cfg, "\"layer_types\"") != NULL || sliding_window > 0u ||
                global_head_dim > 0u || attn_k_eq_v > 0u)) {
        attn_flags = (uint8_t *)calloc(n_layers, sizeof(uint8_t));
        if (!attn_flags) {
            ok = 0;
        } else if (!st_parse_attn_layer_flags(cfg, n_layers, sliding_window, global_head_dim, attn_k_eq_v, attn_flags)) {
            for (uint32_t l = 0u; l < n_layers; ++l) {
                uint8_t f = 0u;
                if (full_interval > 0u) {
                    if (((l + 1u) % full_interval) == 0u) {
                        if (global_head_dim > 0u) f |= (uint8_t)KONT_ALAYER_GLOBAL;
                        if (attn_k_eq_v)          f |= (uint8_t)KONT_ALAYER_K_EQ_V;
                    } else if (sliding_window > 0u) {
                        f |= (uint8_t)KONT_ALAYER_SWA;
                    }
                } else {
                    if (sliding_window > 0u)  f |= (uint8_t)KONT_ALAYER_SWA;
                    if (global_head_dim > 0u) f |= (uint8_t)KONT_ALAYER_GLOBAL;
                    if (attn_k_eq_v)          f |= (uint8_t)KONT_ALAYER_K_EQ_V;
                }
                attn_flags[l] = f;
            }
        }
    }
    uint32_t fp8_br = 0u, fp8_bc = 0u;
    float embed_scale = 0.0f, attn_softcap = 0.0f, final_softcap = 0.0f;
    kont_st_parse_fp8_block_size(cfg, &fp8_br, &fp8_bc);
    kont_st_parse_scalar_controls(cfg, H, wmf, &embed_scale, &attn_softcap, &final_softcap);
    free(cfg);

    if (!ok || (is_mla && is_ssm) || sparse_topk == 1u ||
        n_layers == 0u || H == 0u || n_heads == 0u || n_kv_heads == 0u ||
        (explicit_head_dim == 0u && (H % n_heads) != 0u) ||
        (explicit_head_dim > 0u && ((explicit_head_dim & 1u) != 0u || explicit_head_dim > 512u)) ||
        (global_head_dim > 512u || (global_head_dim > 0u && (global_head_dim & 31u) != 0u)) ||
        (n_heads % n_kv_heads) != 0u) {
        free(kinds); free(attn_flags);
        return NULL;
    }
    if (is_mla && (d_nope == 0u || d_rope == 0u || (d_rope & 1u) != 0u)) { free(kinds); free(attn_flags); return NULL; }
    if (is_ssm && (ssm_nh == 0u || ssm_dk == 0u || ssm_dv == 0u || ssm_ck < 2u)) { free(kinds); free(attn_flags); return NULL; }
    if (is_moe && (k_tok == 0u || k_tok > n_exp || moe_ffn == 0u)) { free(kinds); free(attn_flags); return NULL; }
    if (ffn_dim == 0u && is_moe) ffn_dim = moe_ffn;
    if (d_v == 0u && is_mla && n_heads > 0u) d_v = H / n_heads;

    kont_hf_shards_t hs;
    if (!kont_hf_shards_open(&hs, model_dir)) { free(kinds); free(attn_flags); return NULL; }

    kont_model_t *m = kont_alloc_empty_model_ex(n_layers, H, n_heads, n_kv_heads, explicit_head_dim,
                                                ffn_dim, vocab, tokens_per_block);
    if (!m) { free(kinds); free(attn_flags); kont_hf_shards_close(&hs); return NULL; }

    m->weight_dtype        = (uint32_t)target_dtype;
    m->rms_eps             = rms_eps;
    m->rope_theta          = rope_theta;
    m->rope_neox           = rope_neox;
    m->tie_word_embeddings = tie_emb;
    m->has_qk_norm         = qk_norm_cfg;
    m->ffn_act_kind        = ffn_act_kind;
    m->sliding_window      = sliding_window;
    m->global_head_dim     = global_head_dim;
    m->attention_k_eq_v    = attn_k_eq_v ? 1u : 0u;
    m->global_rope_theta   = global_rope_theta;
    m->rope_dim            = rope_dim;
    m->global_rope_dim     = global_rope_dim;
    m->layer_attn_flags    = attn_flags;
    attn_flags             = NULL;
    m->embed_scale         = embed_scale;
    m->attn_logit_softcap  = attn_softcap;
    m->final_logit_softcap = final_softcap;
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
    if (is_ssm) {
        m->state_kind           = (uint32_t)KONT_STATE_SSM_SNAPSHOT;
        m->ssm_n_heads          = ssm_nh;
        m->ssm_head_k_dim       = ssm_dk;
        m->ssm_head_v_dim       = ssm_dv;
        m->ssm_conv_kernel      = ssm_ck;
        m->ssm_q_scale_inv_sqrt = (wmf & KONT_WBT_META_EXPLICIT_SSM_QS)
            ? ((wmf & KONT_WBT_META_SSM_Q_INV_SQRT) ? 1u : 0u) : 0u;
        m->layer_kinds          = kinds;
        kinds = NULL;
    }
    free(kinds);
    if (is_moe) {
        m->n_routed_experts   = n_exp;
        m->n_experts_per_tok  = k_tok;
        m->moe_ffn_dim        = moe_ffn;
        m->shared_ffn_dim     = sh_ffn;
        m->moe_norm_topk_prob = 1u;
        m->moe_routing_kind   = routing_kind;
    }

    m->rms_final = kont_alloc_aligned_f32(H);
    ok = (m->rms_final != NULL) &&
         st_load_role_matrix_wt(wb, &hs, KONT_WROLE_TOK_EMBED, KONT_WLMASK_GLOBAL, 0u, &m->wt_tok_embed, vocab, H, target_dtype) &&
         st_load_role_vec_f32(wb, &hs, KONT_WROLE_RMS_FINAL, KONT_WLMASK_GLOBAL, 0u, m->rms_final, H);
    if (ok) {
        uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
        if (!tie_emb && st_resolve_role(wb, &hs, KONT_WROLE_LM_HEAD, KONT_WLMASK_GLOBAL, 0u, 0u, &sh, dstr, &s0, &s1)) {
            ok = st_load_role_matrix_wt(wb, &hs, KONT_WROLE_LM_HEAD, KONT_WLMASK_GLOBAL, 0u, &m->wt_lm_head, vocab, H, target_dtype);
            m->tie_word_embeddings = 0u;
        } else {
            m->wt_lm_head = m->wt_tok_embed;
            m->wt_lm_head.owned = 0u;
            m->tie_word_embeddings = 1u;
        }
    }

    const uint32_t q_hd  = d_nope + d_rope;
    const uint32_t D_k   = ssm_nh * ssm_dk;
    const uint32_t D_v   = ssm_nh * ssm_dv;
    const uint32_t D_qkv = 2u * D_k + D_v;

    for (uint32_t l = 0u; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        const int is_ssm_layer = (is_ssm && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        const uint32_t lmask = (is_ssm_layer ? KONT_WLMASK_SSM : (is_mla ? KONT_WLMASK_MLA : KONT_WLMASK_GQA))
                             | (is_moe ? KONT_WLMASK_MOE : KONT_WLMASK_DENSE_FFN);
        lw->rms_att = kont_alloc_aligned_f32(H);
        lw->rms_ffn = kont_alloc_aligned_f32(H);
        if (!lw->rms_att || !lw->rms_ffn) { ok = 0; break; }
        ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_RMS_ATT, lmask, l, lw->rms_att, H);
        ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_RMS_FFN, lmask, l, lw->rms_ffn, H);
        {
            uint32_t shn = 0u; char dstrn[16]; size_t sn0 = 0u, sn1 = 0u;
            if (ok && st_resolve_role(wb, &hs, KONT_WROLE_POST_ATTN_NORM, lmask, l, 0u, &shn, dstrn, &sn0, &sn1)) {
                lw->post_att_norm = kont_alloc_aligned_f32(H);
                ok = (lw->post_att_norm != NULL) &&
                     st_load_role_vec_f32(wb, &hs, KONT_WROLE_POST_ATTN_NORM, lmask, l, lw->post_att_norm, H);
            }
            if (ok && st_resolve_role(wb, &hs, KONT_WROLE_POST_FFN_NORM, lmask, l, 0u, &shn, dstrn, &sn0, &sn1)) {
                lw->post_ffn_norm = kont_alloc_aligned_f32(H);
                ok = (lw->post_ffn_norm != NULL) &&
                     st_load_role_vec_f32(wb, &hs, KONT_WROLE_POST_FFN_NORM, lmask, l, lw->post_ffn_norm, H);
            }
        }

        if (is_ssm_layer) {
            lw->ssm_conv_w = kont_alloc_aligned_f32((size_t)D_qkv * ssm_ck);
            lw->ssm_a_bias = kont_alloc_aligned_f32(ssm_nh);
            lw->ssm_norm_w = kont_alloc_aligned_f32(ssm_dv);
            if (!lw->ssm_conv_w || !lw->ssm_a_bias || !lw->ssm_norm_w) { ok = 0; break; }
            ok = ok && st_load_role_ssm_qkv_wt(wb, &hs, lmask, l, &lw->wt_ssm_qkv, D_k, D_v, H, target_dtype);
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_SSM_Z, lmask, l, &lw->wt_ssm_z, D_v, H, target_dtype);
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_SSM_A, lmask, l, &lw->wt_ssm_a, ssm_nh, H, KONT_DTYPE_F32);
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_SSM_B, lmask, l, &lw->wt_ssm_b, ssm_nh, H, KONT_DTYPE_F32);
            ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_SSM_CONV1D, lmask, l, lw->ssm_conv_w, D_qkv * ssm_ck);
            ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_SSM_A_BIAS, lmask, l, lw->ssm_a_bias, ssm_nh);
            ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_SSM_NORM,   lmask, l, lw->ssm_norm_w, ssm_dv);
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_SSM_OUT,  lmask, l, &lw->wt_o, H, D_v, target_dtype);
        } else if (is_mla) {
            lw->mla_kv_norm = kont_alloc_aligned_f32(r_kv);
            if (!lw->mla_kv_norm) { ok = 0; break; }
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_ATTN_O, lmask, l, &lw->wt_o, H, H, target_dtype);
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_MLA_Q,  lmask, l, &lw->wt_mla_q, n_heads * q_hd, H, target_dtype);
            ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_MLA_KV_A_NORM, lmask, l, lw->mla_kv_norm, r_kv);

            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            if (ok && st_resolve_role(wb, &hs, KONT_WROLE_MLA_KV_A_MERGED, lmask, l, 0u, &sh, dstr, &s0, &s1)) {
                kont_dtype_t sdt = KONT_DTYPE_F32;
                uint32_t kva_rows = 0u;
                uint64_t rkv_bytes = 0ULL, rope_bytes = 0ULL;
                if (!kont_st_dtype_str_to_kont(dstr, &sdt) || !kont_add_u32_checked(r_kv, d_rope, &kva_rows)) { ok = 0; break; }
                size_t row_b = kont_dtype_matrix_bytes(sdt, 1u, H);
                if (!kont_st_validate_tensor_span(s0, s1, hs.shards[sh].data_size, (size_t)kva_rows, row_b) ||
                    !kont_mul_u64_checked((uint64_t)r_kv, (uint64_t)row_b, &rkv_bytes) ||
                    !kont_mul_u64_checked((uint64_t)d_rope, (uint64_t)row_b, &rope_bytes)) { ok = 0; break; }
                const uint8_t *base = hs.shards[sh].data_base + s0;
                kont_dtype_t eff_dt = st_effective_target_dt(target_dtype, H);
                if (!kont_st_load_raw_slice_into_wt(&lw->wt_mla_dkv, base, (size_t)rkv_bytes, sdt, r_kv, H, eff_dt) ||
                    !kont_st_load_raw_slice_into_wt(&lw->wt_mla_kr, base + (size_t)rkv_bytes, (size_t)rope_bytes, sdt, d_rope, H, eff_dt)) {
                    ok = 0; break;
                }
            } else if (ok) {
                ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_MLA_KV_A,   lmask, l, &lw->wt_mla_dkv, r_kv, H, target_dtype);
                ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_MLA_K_ROPE, lmask, l, &lw->wt_mla_kr, d_rope, H, target_dtype);
            }

            if (ok && st_resolve_role(wb, &hs, KONT_WROLE_MLA_KV_B_MERGED, lmask, l, 0u, &sh, dstr, &s0, &s1)) {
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
                    uk_bytes > (uint64_t)SIZE_MAX || uv_bytes > (uint64_t)SIZE_MAX) { ok = 0; break; }
                const uint8_t *base = hs.shards[sh].data_base + s0;
                uint8_t *raw_uk = (uint8_t *)malloc((size_t)uk_bytes);
                uint8_t *raw_uv = (uint8_t *)malloc((size_t)uv_bytes);
                if (!raw_uk || !raw_uv) { free(raw_uk); free(raw_uv); ok = 0; break; }
                for (uint32_t h = 0u; h < n_heads; ++h) {
                    const uint8_t *hsrc = base + (size_t)h * hd_tot * row_b;
                    memcpy(raw_uk + (size_t)h * d_nope * row_b, hsrc, (size_t)d_nope * row_b);
                    memcpy(raw_uv + (size_t)h * d_v    * row_b, hsrc + (size_t)d_nope * row_b, (size_t)d_v * row_b);
                }
                kont_dtype_t eff_rkv = st_effective_target_dt(target_dtype, r_kv);
                int sp_ok = kont_st_load_raw_slice_into_wt(&lw->wt_mla_uk, raw_uk, (size_t)uk_bytes, sdt, uk_rows, r_kv, eff_rkv) &&
                            kont_st_load_raw_slice_into_wt(&lw->wt_mla_uv, raw_uv, (size_t)uv_bytes, sdt, uv_rows, r_kv, eff_rkv);
                free(raw_uk);
                free(raw_uv);
                if (!sp_ok) { ok = 0; break; }
            } else if (ok) {
                ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_MLA_K_B, lmask, l, &lw->wt_mla_uk, n_heads * d_nope, r_kv, target_dtype);
                ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_MLA_V_B, lmask, l, &lw->wt_mla_uv, n_heads * d_v, r_kv, target_dtype);
            }
        } else {
            const uint32_t hd_l     = kont_model_layer_head_dim(m, l);
            const uint32_t q_dim_l  = kont_model_layer_q_dim(m, l);
            const uint32_t kv_dim_l = kont_model_layer_kv_dim(m, l);
            const uint32_t k_eq_v_l = kont_model_layer_k_eq_v(m, l);
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_ATTN_Q, lmask, l, &lw->wt_q, q_dim_l, H, target_dtype);
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_ATTN_K, lmask, l, &lw->wt_k, kv_dim_l, H, target_dtype);
            if (ok) {
                uint32_t shv = 0u; char dstrv[16]; size_t sv0 = 0u, sv1 = 0u;
                if (!k_eq_v_l || st_resolve_role(wb, &hs, KONT_WROLE_ATTN_V, lmask, l, 0u, &shv, dstrv, &sv0, &sv1)) {
                    ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_ATTN_V, lmask, l, &lw->wt_v, kv_dim_l, H, target_dtype);
                }
            }
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_ATTN_O, lmask, l, &lw->wt_o, H, q_dim_l, target_dtype);

            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            if (ok && st_resolve_role(wb, &hs, KONT_WROLE_ATTN_Q_NORM, lmask, l, 0u, &sh, dstr, &s0, &s1)) {
                m->has_qk_norm = 1u;
                if (!m->arch_name[0] || strcmp(m->arch_name, "transformer") == 0) {
                    snprintf(m->arch_name, sizeof(m->arch_name), "qwen3");
                }
                lw->q_norm = kont_alloc_aligned_f32(hd_l);
                lw->k_norm = kont_alloc_aligned_f32(hd_l);
                if (!lw->q_norm || !lw->k_norm) { ok = 0; break; }
                ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_ATTN_Q_NORM, lmask, l, lw->q_norm, hd_l);
                ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_ATTN_K_NORM, lmask, l, lw->k_norm, hd_l);
            }
            if (ok && st_resolve_role(wb, &hs, KONT_WROLE_ATTN_V_NORM, lmask, l, 0u, &sh, dstr, &s0, &s1)) {
                m->has_qk_norm = 1u;
                lw->v_norm = kont_alloc_aligned_f32(hd_l);
                if (!lw->v_norm) { ok = 0; break; }
                ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_ATTN_V_NORM, lmask, l, lw->v_norm, hd_l);
            }
            if (ok && st_resolve_role(wb, &hs, KONT_WROLE_ATTN_BQ, lmask, l, 0u, &sh, dstr, &s0, &s1)) {
                m->has_qkv_bias = 1u;
                lw->bq = kont_alloc_aligned_f32(q_dim_l);
                lw->bk = kont_alloc_aligned_f32(kv_dim_l);
                lw->bv = kont_alloc_aligned_f32(kv_dim_l);
                if (!lw->bq || !lw->bk || !lw->bv) { ok = 0; break; }
                ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_ATTN_BQ, lmask, l, lw->bq, q_dim_l);
                ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_ATTN_BK, lmask, l, lw->bk, kv_dim_l);
                if (!k_eq_v_l || st_resolve_role(wb, &hs, KONT_WROLE_ATTN_BV, lmask, l, 0u, &sh, dstr, &s0, &s1)) {
                    ok = ok && st_load_role_vec_f32(wb, &hs, KONT_WROLE_ATTN_BV, lmask, l, lw->bv, kv_dim_l);
                }
            }
        }

        if (is_moe) {
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_MOE_ROUTER, lmask, l, &lw->wt_moe_router, n_exp, H, KONT_DTYPE_F32);
            uint32_t sh = 0u; char dstr[16]; size_t s0 = 0u, s1 = 0u;
            if (ok && st_resolve_role(wb, &hs, KONT_WROLE_MOE_ROUTER_BIAS, lmask, l, 0u, &sh, dstr, &s0, &s1)) {
                lw->moe_router_bias = kont_alloc_aligned_f32(n_exp);
                if (!lw->moe_router_bias || !st_load_role_vec_f32(wb, &hs, KONT_WROLE_MOE_ROUTER_BIAS, lmask, l, lw->moe_router_bias, n_exp)) {
                    ok = 0; break;
                }
            }
            if (ok && !(st_load_role_moe_expert_wt(wb, &hs, KONT_WROLE_MOE_GATE, lmask, l, &lw->wt_moe_gate, n_exp, moe_ffn, H, target_dtype) &&
                        st_load_role_moe_expert_wt(wb, &hs, KONT_WROLE_MOE_UP,   lmask, l, &lw->wt_moe_up,   n_exp, moe_ffn, H, target_dtype))) {
                ok = kont_st_load_fused_moe_gate_up(wb, &hs, lmask, l, &lw->wt_moe_gate, &lw->wt_moe_up, n_exp, moe_ffn, H, target_dtype);
            }
            ok = ok && st_load_role_moe_expert_wt(wb, &hs, KONT_WROLE_MOE_DOWN, lmask, l, &lw->wt_moe_down, n_exp, H, moe_ffn, target_dtype);
            if (ok && sh_ffn > 0u) {
                ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_MOE_SH_GATE, lmask, l, &lw->wt_moe_sh_gate, sh_ffn, H, target_dtype);
                ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_MOE_SH_UP,   lmask, l, &lw->wt_moe_sh_up,   sh_ffn, H, target_dtype);
                ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_MOE_SH_DOWN, lmask, l, &lw->wt_moe_sh_down, H, sh_ffn, target_dtype);
            }
        } else {
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_FFN_GATE, lmask, l, &lw->wt_gate, ffn_dim, H, target_dtype);
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_FFN_UP,   lmask, l, &lw->wt_up,   ffn_dim, H, target_dtype);
            ok = ok && st_load_role_matrix_wt(wb, &hs, KONT_WROLE_FFN_DOWN, lmask, l, &lw->wt_down, H, ffn_dim, target_dtype);
        }
    }

    if (ok && target_dtype == KONT_DTYPE_FP8_E4M3 && fp8_br > 0u && fp8_bc > 0u) {
        m->fp8_block_r = fp8_br;
        m->fp8_block_c = fp8_bc;
        ok = is_ssm
            ? kont_st_attach_hybrid_ssm_fp8_scales(&hs, m, fp8_br, fp8_bc)
            : kont_st_attach_model_fp8_scales(&hs, m, fp8_br, fp8_bc);
    }
    kont_hf_shards_close(&hs);
    if (ok && is_ssm && !kont_hybrid_ssm_recompute_slab_layout(m)) ok = 0;
    if (ok && !is_ssm && !is_mla && m->global_head_dim > 0u &&
        !kont_model_recompute_gqa_slab_layout(m)) ok = 0;
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
}
