/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Blind Declarative Weight Binding Table Validator, Safe Formatter &
 * Atomic Registry (`csrc/core/weight_binding.c`).
 *
 * Pure C11 with zero format/backend dependencies so `dev/proofs/cbmc/
 * weight-binding-table-c11/harness.c` verifies the exact production code.
 */

#include "kont_weight_binding.h"

#include <stdatomic.h>
#include <string.h>

static uint64_t wbt_fnv_byte(uint64_t h, uint8_t b) {
    return (h ^ (uint64_t)b) * 0x100000001B3ULL;
}

static uint64_t wbt_fnv_u16(uint64_t h, uint16_t v) {
    h = wbt_fnv_byte(h, (uint8_t)(v & 0xFFu));
    h = wbt_fnv_byte(h, (uint8_t)((v >> 8u) & 0xFFu));
    return h;
}

static uint64_t wbt_fnv_u32(uint64_t h, uint32_t v) {
    h = wbt_fnv_byte(h, (uint8_t)(v & 0xFFu));
    h = wbt_fnv_byte(h, (uint8_t)((v >> 8u) & 0xFFu));
    h = wbt_fnv_byte(h, (uint8_t)((v >> 16u) & 0xFFu));
    h = wbt_fnv_byte(h, (uint8_t)((v >> 24u) & 0xFFu));
    return h;
}

static uint64_t wbt_fnv_cstr_bounded(uint64_t h, const char *s, size_t max_len) {
    for (size_t i = 0u; i < max_len; ++i) {
        uint8_t ch = (uint8_t)s[i];
        h = wbt_fnv_byte(h, ch);
        if (ch == 0u) return h;
    }
    return wbt_fnv_byte(h, 0u);
}

static size_t wbt_strnlen(const char *s, size_t cap) {
    size_t n = 0u;
    while (n < cap && s[n] != '\0') ++n;
    return n;
}

int32_t kont_weight_binding_pattern_safe(const char *pat, uint32_t max_placeholders) {
    if (!pat) return 0;
    size_t len = wbt_strnlen(pat, KONT_WBT_PAT_MAX);
    if (len >= KONT_WBT_PAT_MAX) return 0; /* Missing NUL terminator */
    uint32_t n_ph = 0u;
    for (size_t i = 0u; i < len; ++i) {
        unsigned char c = (unsigned char)pat[i];
        if (c < 0x20u || c >= 0x7Fu) return 0;
        if (c == '/' || c == '\\') return 0;
        if (c == '.' && (i + 1u) < len && pat[i + 1u] == '.') return 0;
        if (c == '%') {
#ifdef MUTANT_ALLOW_UNSAFE_FORMAT_SPEC
            if ((i + 1u) < len) {
                ++n_ph;
                ++i;
            }
#else
            if ((i + 1u) >= len || pat[i + 1u] != 'u') return 0;
            ++n_ph;
            if (n_ph > max_placeholders) return 0;
            ++i;
#endif
        }
    }
    return 1;
}

static int32_t wbt_append_u32_dec(char *out, size_t cap, size_t *pos, uint32_t val) {
    char rev[12];
    size_t nd = 0u;
    do {
        rev[nd++] = (char)('0' + (val % 10u));
        val /= 10u;
    } while (val > 0u && nd < sizeof(rev));
    if (*pos + nd >= cap) return 0;
    for (size_t j = 0u; j < sizeof(rev) && j < nd; ++j) {
        out[(*pos)++] = rev[nd - 1u - j];
    }
    return 1;
}

int32_t kont_weight_binding_format2(const char *pat,
                                    uint32_t idx0,
                                    uint32_t idx1,
                                    char *out,
                                    size_t cap) {
    if (!pat || !out || cap == 0u) return 0;
    size_t len = wbt_strnlen(pat, KONT_WBT_PAT_MAX);
    if (len == 0u || len >= KONT_WBT_PAT_MAX) return 0;
    size_t pos = 0u;
    uint32_t which = 0u;
    for (size_t i = 0u; i < len; ++i) {
        char c = pat[i];
        if (c == '%') {
            if ((i + 1u) >= len || pat[i + 1u] != 'u' || which >= 2u) return 0;
            uint32_t v = (which == 0u) ? idx0 : idx1;
            if (!wbt_append_u32_dec(out, cap, &pos, v)) return 0;
            ++which;
            ++i;
        } else {
            if (pos + 1u >= cap) return 0;
            out[pos++] = c;
        }
    }
    out[pos] = '\0';
    return 1;
}

uint64_t kont_weight_binding_digest_fnv64(const kont_weight_binding_table_t *tbl) {
    if (!tbl || tbl->entry_count > KONT_WBT_MAX_ENTRIES) return 0ULL;
    uint64_t h = 0xCBF29CE484222325ULL;
    h = wbt_fnv_u32(h, tbl->magic);
    h = wbt_fnv_u32(h, tbl->version);
    h = wbt_fnv_u32(h, tbl->entry_count);
    h = wbt_fnv_u32(h, tbl->meta_flags);
    for (uint32_t i = 0u; i < tbl->entry_count; ++i) {
        const kont_weight_binding_entry_t *e = &tbl->entries[i];
        h = wbt_fnv_u16(h, e->role_id);
        h = wbt_fnv_byte(h, e->layer_filter);
        h = wbt_fnv_byte(h, e->transform_id);
        h = wbt_fnv_byte(h, e->flags);
        h = wbt_fnv_cstr_bounded(h, e->gguf_pat, KONT_WBT_PAT_MAX);
        h = wbt_fnv_cstr_bounded(h, e->st_pat, KONT_WBT_PAT_MAX);
    }
    return (h == 0ULL) ? 1ULL : h;
}

int32_t kont_weight_binding_validate(const kont_weight_binding_table_t *tbl) {
    if (!tbl) return 0;
    if (tbl->magic != KONT_WBT_MAGIC || tbl->version != KONT_WBT_VERSION) return 0;
    if (tbl->entry_count == 0u || tbl->entry_count > KONT_WBT_MAX_ENTRIES) return 0;
    if (tbl->digest_fnv64 == 0ULL) return 0;
#ifndef MUTANT_ACCEPT_FORGED_WB_DIGEST
    if (kont_weight_binding_digest_fnv64(tbl) != tbl->digest_fnv64) return 0;
#endif
    for (uint32_t i = 0u; i < tbl->entry_count; ++i) {
        const kont_weight_binding_entry_t *e = &tbl->entries[i];
        if (e->role_id >= (uint16_t)KONT_WROLE_COUNT) return 0;
        if (e->layer_filter >= (uint8_t)KONT_WFILTER_COUNT) return 0;
#ifndef MUTANT_ALLOW_UNKNOWN_TRANSFORM
        if (e->transform_id >= (uint8_t)KONT_WTRANS_COUNT) return 0;
#endif
        const uint32_t max_ph =
            (e->layer_filter == (uint8_t)KONT_WFILTER_GLOBAL)
                ? 0u
                : ((e->transform_id == (uint8_t)KONT_WTRANS_EXPERT_3D_OR_PER_EXP) ? 2u : 1u);
        if (!kont_weight_binding_pattern_safe(e->gguf_pat, max_ph)) return 0;
        if (!kont_weight_binding_pattern_safe(e->st_pat, max_ph)) return 0;
        if (e->gguf_pat[0] == '\0' && e->st_pat[0] == '\0') return 0;
    }
    return 1;
}

int32_t kont_weight_binding_entry_matches_layer(uint8_t filter, uint32_t layer_mask) {
#ifdef MUTANT_SKIP_LAYER_FILTER_CHECK
    (void)filter;
    (void)layer_mask;
    return 1;
#else
    switch (filter) {
        case KONT_WFILTER_GLOBAL:
            return (layer_mask & KONT_WLMASK_GLOBAL) != 0u ? 1 : 0;
        case KONT_WFILTER_ALL_LAYERS:
            return (layer_mask & (KONT_WLMASK_GQA | KONT_WLMASK_MLA | KONT_WLMASK_SSM)) != 0u ? 1 : 0;
        case KONT_WFILTER_GQA_ONLY:
            return (layer_mask & KONT_WLMASK_GQA) != 0u ? 1 : 0;
        case KONT_WFILTER_MLA_ONLY:
            return (layer_mask & KONT_WLMASK_MLA) != 0u ? 1 : 0;
        case KONT_WFILTER_SSM_ONLY:
            return (layer_mask & KONT_WLMASK_SSM) != 0u ? 1 : 0;
        case KONT_WFILTER_MOE_ONLY:
            return (layer_mask & KONT_WLMASK_MOE) != 0u ? 1 : 0;
        case KONT_WFILTER_DENSE_FFN_ONLY:
            return (layer_mask & KONT_WLMASK_DENSE_FFN) != 0u ? 1 : 0;
        default:
            return 0;
    }
#endif
}

const kont_weight_binding_entry_t *kont_weight_binding_nth_match(
    const kont_weight_binding_table_t *tbl,
    uint16_t role_id,
    uint32_t layer_mask,
    int is_st,
    uint32_t k) {
    if (!tbl || tbl->entry_count > KONT_WBT_MAX_ENTRIES) return NULL;
    uint32_t seen = 0u;
    for (uint32_t i = 0u; i < tbl->entry_count; ++i) {
        const kont_weight_binding_entry_t *e = &tbl->entries[i];
        if (e->role_id != role_id) continue;
        if (!kont_weight_binding_entry_matches_layer(e->layer_filter, layer_mask)) continue;
        const char *pat = is_st ? e->st_pat : e->gguf_pat;
        if (!pat || pat[0] == '\0') continue;
        if (seen == k) return e;
        ++seen;
    }
    return NULL;
}

/* Built-in canonical table covering all Kontinuum model families & aliases. */
#define WBE(r, f, t, fl, gp, sp) \
    { (uint16_t)(r), (uint8_t)(f), (uint8_t)(t), (uint8_t)(fl), { 0u, 0u, 0u }, (gp), (sp) }

static kont_weight_binding_table_t g_default_wbt;
static _Atomic int g_default_wbt_ready = 0;

static void wbt_init_default_once(void) {
    if (atomic_load_explicit(&g_default_wbt_ready, memory_order_acquire) == 2) return;
    int expected = 0;
    if (!atomic_compare_exchange_strong(&g_default_wbt_ready, &expected, 1)) {
        while (atomic_load_explicit(&g_default_wbt_ready, memory_order_acquire) != 2) {
        }
        return;
    }
    static const kont_weight_binding_entry_t k_entries[] = {
        /* Global */
        WBE(KONT_WROLE_TOK_EMBED,      KONT_WFILTER_GLOBAL, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "token_embd.weight", "model.embed_tokens.weight"),
        WBE(KONT_WROLE_RMS_FINAL,      KONT_WFILTER_GLOBAL, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_VECTOR,
            "output_norm.weight", "model.norm.weight"),
        WBE(KONT_WROLE_LM_HEAD,        KONT_WFILTER_GLOBAL, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_TIE_EMBED,
            "output.weight", "lm_head.weight"),
        WBE(KONT_WROLE_MTP_FC,         KONT_WFILTER_GLOBAL, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL,
            "mtp.fc.weight", "mtp.fc.weight"),
        WBE(KONT_WROLE_MTP_NORM_EMB,   KONT_WFILTER_GLOBAL, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "mtp.pre_fc_norm_embedding.weight", "mtp.pre_fc_norm_embedding.weight"),
        WBE(KONT_WROLE_MTP_NORM_HID,   KONT_WFILTER_GLOBAL, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "mtp.pre_fc_norm_hidden.weight", "mtp.pre_fc_norm_hidden.weight"),
        WBE(KONT_WROLE_MTP_NORM_FINAL, KONT_WFILTER_GLOBAL, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "mtp.norm.weight", "mtp.norm.weight"),
        /* Layer norms & shared output projection */
        WBE(KONT_WROLE_RMS_ATT,        KONT_WFILTER_ALL_LAYERS, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_VECTOR,
            "blk.%u.attn_norm.weight", "model.layers.%u.input_layernorm.weight"),
        WBE(KONT_WROLE_RMS_FFN,        KONT_WFILTER_ALL_LAYERS, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_VECTOR,
            "blk.%u.ffn_norm.weight", "model.layers.%u.post_attention_layernorm.weight"),
        WBE(KONT_WROLE_RMS_FFN,        KONT_WFILTER_ALL_LAYERS, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR | KONT_WFLAG_ALIAS,
            "blk.%u.post_attention_norm.weight", ""),
        WBE(KONT_WROLE_ATTN_O,         KONT_WFILTER_ALL_LAYERS, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.attn_output.weight", "model.layers.%u.self_attn.o_proj.weight"),
        /* GQA attention + optional QKV bias & QK-RMSNorm */
        WBE(KONT_WROLE_ATTN_Q,         KONT_WFILTER_GQA_ONLY, KONT_WTRANS_SPLIT_Q_GATE, KONT_WFLAG_REQUIRED,
            "blk.%u.attn_q.weight", "model.layers.%u.self_attn.q_proj.weight"),
        WBE(KONT_WROLE_ATTN_K,         KONT_WFILTER_GQA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.attn_k.weight", "model.layers.%u.self_attn.k_proj.weight"),
        WBE(KONT_WROLE_ATTN_V,         KONT_WFILTER_GQA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.attn_v.weight", "model.layers.%u.self_attn.v_proj.weight"),
        WBE(KONT_WROLE_ATTN_BQ,        KONT_WFILTER_GQA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "blk.%u.attn_q.bias", "model.layers.%u.self_attn.q_proj.bias"),
        WBE(KONT_WROLE_ATTN_BK,        KONT_WFILTER_GQA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "blk.%u.attn_k.bias", "model.layers.%u.self_attn.k_proj.bias"),
        WBE(KONT_WROLE_ATTN_BV,        KONT_WFILTER_GQA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "blk.%u.attn_v.bias", "model.layers.%u.self_attn.v_proj.bias"),
        WBE(KONT_WROLE_ATTN_Q_NORM,    KONT_WFILTER_GQA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "blk.%u.attn_q_norm.weight", "model.layers.%u.self_attn.q_norm.weight"),
        WBE(KONT_WROLE_ATTN_K_NORM,    KONT_WFILTER_GQA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "blk.%u.attn_k_norm.weight", "model.layers.%u.self_attn.k_norm.weight"),
        /* MLA / DSA latent attention */
        WBE(KONT_WROLE_MLA_Q,          KONT_WFILTER_MLA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.attn_q.weight", "model.layers.%u.self_attn.q_proj.weight"),
        WBE(KONT_WROLE_MLA_KV_A,       KONT_WFILTER_MLA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.attn_kv_a_mqa.weight", "model.layers.%u.self_attn.kv_a_proj.weight"),
        WBE(KONT_WROLE_MLA_KV_A_MERGED,KONT_WFILTER_MLA_ONLY, KONT_WTRANS_MERGED_KVA_SPLIT, KONT_WFLAG_OPTIONAL,
            "", "model.layers.%u.self_attn.kv_a_proj_with_mqa.weight"),
        WBE(KONT_WROLE_MLA_KV_A_NORM,  KONT_WFILTER_MLA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_VECTOR,
            "blk.%u.attn_kv_a_layernorm.weight", "model.layers.%u.self_attn.kv_a_layernorm.weight"),
        WBE(KONT_WROLE_MLA_K_ROPE,     KONT_WFILTER_MLA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.attn_k_rope.weight", "model.layers.%u.self_attn.k_rope_proj.weight"),
        WBE(KONT_WROLE_MLA_K_B,        KONT_WFILTER_MLA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL,
            "blk.%u.attn_k_b.weight", "model.layers.%u.self_attn.k_b_proj.weight"),
        WBE(KONT_WROLE_MLA_V_B,        KONT_WFILTER_MLA_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL,
            "blk.%u.attn_v_b.weight", "model.layers.%u.self_attn.v_b_proj.weight"),
        WBE(KONT_WROLE_MLA_KV_B_MERGED,KONT_WFILTER_MLA_ONLY, KONT_WTRANS_MERGED_KVB_SPLIT, KONT_WFLAG_OPTIONAL,
            "blk.%u.attn_kv_b.weight", "model.layers.%u.self_attn.kv_b_proj.weight"),
        /* Hybrid Gated DeltaNet SSM (primary + Qwen3.5/Bonsai aliases) */
        WBE(KONT_WROLE_SSM_OUT,        KONT_WFILTER_SSM_ONLY, KONT_WTRANS_GDN_V_GROUPED_TO_TILED, KONT_WFLAG_REQUIRED,
            "blk.%u.attn_output.weight", "model.layers.%u.linear_attn.out_proj.weight"),
        WBE(KONT_WROLE_SSM_OUT,        KONT_WFILTER_SSM_ONLY, KONT_WTRANS_GDN_V_GROUPED_TO_TILED, KONT_WFLAG_OPTIONAL | KONT_WFLAG_ALIAS,
            "blk.%u.ssm_out.weight", ""),
        WBE(KONT_WROLE_SSM_QKV,        KONT_WFILTER_SSM_ONLY, KONT_WTRANS_GDN_V_GROUPED_TO_TILED, KONT_WFLAG_REQUIRED,
            "blk.%u.ssm_qkv.weight", "model.layers.%u.linear_attn.in_proj_qkv.weight"),
        WBE(KONT_WROLE_SSM_QKV,        KONT_WFILTER_SSM_ONLY, KONT_WTRANS_GDN_V_GROUPED_TO_TILED, KONT_WFLAG_OPTIONAL | KONT_WFLAG_ALIAS,
            "blk.%u.attn_qkv.weight", ""),
        WBE(KONT_WROLE_SSM_Q,          KONT_WFILTER_SSM_ONLY, KONT_WTRANS_CONCAT_QKV_PARTS, KONT_WFLAG_OPTIONAL,
            "", "model.layers.%u.linear_attn.in_proj_q.weight"),
        WBE(KONT_WROLE_SSM_K,          KONT_WFILTER_SSM_ONLY, KONT_WTRANS_CONCAT_QKV_PARTS, KONT_WFLAG_OPTIONAL,
            "", "model.layers.%u.linear_attn.in_proj_k.weight"),
        WBE(KONT_WROLE_SSM_V,          KONT_WFILTER_SSM_ONLY, KONT_WTRANS_CONCAT_QKV_PARTS, KONT_WFLAG_OPTIONAL,
            "", "model.layers.%u.linear_attn.in_proj_v.weight"),
        WBE(KONT_WROLE_SSM_Z,          KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.ssm_z.weight", "model.layers.%u.linear_attn.in_proj_z.weight"),
        WBE(KONT_WROLE_SSM_Z,          KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_ALIAS,
            "blk.%u.attn_gate.weight", ""),
        WBE(KONT_WROLE_SSM_A,          KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_FORCE_F32,
            "blk.%u.ssm_a.weight", "model.layers.%u.linear_attn.in_proj_a.weight"),
        WBE(KONT_WROLE_SSM_A,          KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_FORCE_F32 | KONT_WFLAG_ALIAS,
            "blk.%u.ssm_alpha.weight", ""),
        WBE(KONT_WROLE_SSM_B,          KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_FORCE_F32,
            "blk.%u.ssm_b.weight", "model.layers.%u.linear_attn.in_proj_b.weight"),
        WBE(KONT_WROLE_SSM_B,          KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_FORCE_F32 | KONT_WFLAG_ALIAS,
            "blk.%u.ssm_beta.weight", ""),
        WBE(KONT_WROLE_SSM_CONV1D,     KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_VECTOR,
            "blk.%u.ssm_conv1d.weight", "model.layers.%u.linear_attn.conv1d.weight"),
        WBE(KONT_WROLE_SSM_A_BIAS,     KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_VECTOR,
            "blk.%u.ssm_a.bias", "model.layers.%u.linear_attn.A_log"),
        WBE(KONT_WROLE_SSM_A_BIAS,     KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR | KONT_WFLAG_ALIAS,
            "blk.%u.ssm_dt.bias", "model.layers.%u.linear_attn.a_bias"),
        WBE(KONT_WROLE_SSM_A_SCALE,    KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "blk.%u.ssm_a", ""),
        WBE(KONT_WROLE_SSM_NORM,       KONT_WFILTER_SSM_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_VECTOR,
            "blk.%u.ssm_norm.weight", "model.layers.%u.linear_attn.norm.weight"),
        /* Dense SwiGLU FFN */
        WBE(KONT_WROLE_FFN_GATE,       KONT_WFILTER_DENSE_FFN_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.ffn_gate.weight", "model.layers.%u.mlp.gate_proj.weight"),
        WBE(KONT_WROLE_FFN_UP,         KONT_WFILTER_DENSE_FFN_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.ffn_up.weight", "model.layers.%u.mlp.up_proj.weight"),
        WBE(KONT_WROLE_FFN_DOWN,       KONT_WFILTER_DENSE_FFN_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED,
            "blk.%u.ffn_down.weight", "model.layers.%u.mlp.down_proj.weight"),
        /* Sparse MoE FFN (3D stacked + per-expert aliases + shared experts) */
        WBE(KONT_WROLE_MOE_ROUTER,     KONT_WFILTER_MOE_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_REQUIRED | KONT_WFLAG_FORCE_F32,
            "blk.%u.ffn_gate_inp.weight", "model.layers.%u.mlp.gate.weight"),
        WBE(KONT_WROLE_MOE_ROUTER_BIAS,KONT_WFILTER_MOE_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL | KONT_WFLAG_VECTOR,
            "blk.%u.exp_probs_b.bias", "model.layers.%u.mlp.gate.e_score_correction_bias"),
        WBE(KONT_WROLE_MOE_GATE,       KONT_WFILTER_MOE_ONLY, KONT_WTRANS_EXPERT_3D_OR_PER_EXP, KONT_WFLAG_REQUIRED,
            "blk.%u.ffn_gate_exps.weight", "model.layers.%u.mlp.experts.gate_proj.weight"),
        WBE(KONT_WROLE_MOE_GATE,       KONT_WFILTER_MOE_ONLY, KONT_WTRANS_EXPERT_3D_OR_PER_EXP, KONT_WFLAG_OPTIONAL | KONT_WFLAG_ALIAS,
            "", "model.layers.%u.mlp.experts.%u.gate_proj.weight"),
        WBE(KONT_WROLE_MOE_UP,         KONT_WFILTER_MOE_ONLY, KONT_WTRANS_EXPERT_3D_OR_PER_EXP, KONT_WFLAG_REQUIRED,
            "blk.%u.ffn_up_exps.weight", "model.layers.%u.mlp.experts.up_proj.weight"),
        WBE(KONT_WROLE_MOE_UP,         KONT_WFILTER_MOE_ONLY, KONT_WTRANS_EXPERT_3D_OR_PER_EXP, KONT_WFLAG_OPTIONAL | KONT_WFLAG_ALIAS,
            "", "model.layers.%u.mlp.experts.%u.up_proj.weight"),
        WBE(KONT_WROLE_MOE_DOWN,       KONT_WFILTER_MOE_ONLY, KONT_WTRANS_EXPERT_3D_OR_PER_EXP, KONT_WFLAG_REQUIRED,
            "blk.%u.ffn_down_exps.weight", "model.layers.%u.mlp.experts.down_proj.weight"),
        WBE(KONT_WROLE_MOE_DOWN,       KONT_WFILTER_MOE_ONLY, KONT_WTRANS_EXPERT_3D_OR_PER_EXP, KONT_WFLAG_OPTIONAL | KONT_WFLAG_ALIAS,
            "", "model.layers.%u.mlp.experts.%u.down_proj.weight"),
        WBE(KONT_WROLE_MOE_SH_GATE,    KONT_WFILTER_MOE_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL,
            "blk.%u.ffn_gate_shexp.weight", "model.layers.%u.mlp.shared_experts.gate_proj.weight"),
        WBE(KONT_WROLE_MOE_SH_UP,      KONT_WFILTER_MOE_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL,
            "blk.%u.ffn_up_shexp.weight", "model.layers.%u.mlp.shared_experts.up_proj.weight"),
        WBE(KONT_WROLE_MOE_SH_DOWN,    KONT_WFILTER_MOE_ONLY, KONT_WTRANS_IDENTITY, KONT_WFLAG_OPTIONAL,
            "blk.%u.ffn_down_shexp.weight", "model.layers.%u.mlp.shared_experts.down_proj.weight")
    };
    const uint32_t n = (uint32_t)(sizeof(k_entries) / sizeof(k_entries[0]));
    memset(&g_default_wbt, 0, sizeof(g_default_wbt));
    g_default_wbt.magic       = KONT_WBT_MAGIC;
    g_default_wbt.version     = KONT_WBT_VERSION;
    g_default_wbt.entry_count = n;
    g_default_wbt.generation  = 0u;
    g_default_wbt.meta_flags  = 0u;
    memcpy(g_default_wbt.entries, k_entries, (size_t)n * sizeof(kont_weight_binding_entry_t));
    g_default_wbt.digest_fnv64 = kont_weight_binding_digest_fnv64(&g_default_wbt);
    atomic_store_explicit(&g_default_wbt_ready, 2, memory_order_release);
}

const kont_weight_binding_table_t *kont_weight_binding_default_table(void) {
    wbt_init_default_once();
    return &g_default_wbt;
}

/* Lock-free double-buffered ping-pong active weight-binding table registry. */
static kont_weight_binding_table_t g_active_wbt_slots[2];
static _Atomic int g_active_wbt_idx = -1;

int32_t kont_weight_binding_install_u8(const uint8_t *buf,
                                       size_t buf_len,
                                       uint32_t entry_count,
                                       uint32_t meta_flags,
                                       uint32_t generation,
                                       uint64_t expected_digest) {
    if (!buf || entry_count == 0u || entry_count > KONT_WBT_MAX_ENTRIES) return 0;
    size_t need = (size_t)entry_count * (size_t)KONT_WBT_WIRE_ENTRY_SIZE;
    if (buf_len < need) return 0;

    int cur  = atomic_load_explicit(&g_active_wbt_idx, memory_order_acquire);
    int next = (cur == 0) ? 1 : 0;
    kont_weight_binding_table_t *dst = &g_active_wbt_slots[next];
    memset(dst, 0, sizeof(*dst));
    dst->magic        = KONT_WBT_MAGIC;
    dst->version      = KONT_WBT_VERSION;
    dst->entry_count  = entry_count;
    dst->generation   = generation;
    dst->meta_flags   = meta_flags;
    dst->digest_fnv64 = expected_digest;

    for (uint32_t i = 0u; i < entry_count; ++i) {
        const uint8_t *p = buf + (size_t)i * (size_t)KONT_WBT_WIRE_ENTRY_SIZE;
        kont_weight_binding_entry_t *e = &dst->entries[i];
        e->role_id      = (uint16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8u));
        e->layer_filter = p[2];
        e->transform_id = p[3];
        e->flags        = p[4];
        memcpy(e->gguf_pat, p + 8u, KONT_WBT_PAT_MAX);
        memcpy(e->st_pat,   p + 8u + KONT_WBT_PAT_MAX, KONT_WBT_PAT_MAX);
        e->gguf_pat[KONT_WBT_PAT_MAX - 1u] = '\0';
        e->st_pat[KONT_WBT_PAT_MAX - 1u]   = '\0';
    }
    if (!kont_weight_binding_validate(dst)) return 0;
    atomic_store_explicit(&g_active_wbt_idx, next, memory_order_release);
    return 1;
}

const kont_weight_binding_table_t *kont_weight_binding_active_get(void) {
    int idx = atomic_load_explicit(&g_active_wbt_idx, memory_order_acquire);
    if (idx == 0 || idx == 1) return &g_active_wbt_slots[idx];
    return kont_weight_binding_default_table();
}

uint64_t kont_weight_binding_active_digest(void) {
    const kont_weight_binding_table_t *t = kont_weight_binding_active_get();
    return t ? t->digest_fnv64 : 0ULL;
}

uint32_t kont_weight_binding_active_generation(void) {
    const kont_weight_binding_table_t *t = kont_weight_binding_active_get();
    return t ? t->generation : 0u;
}

uint32_t kont_weight_binding_active_entry_count(void) {
    const kont_weight_binding_table_t *t = kont_weight_binding_active_get();
    return t ? t->entry_count : 0u;
}

uint32_t kont_weight_binding_active_meta_flags(void) {
    const kont_weight_binding_table_t *t = kont_weight_binding_active_get();
    return t ? t->meta_flags : 0u;
}

void kont_weight_binding_reset(void) {
    atomic_store_explicit(&g_active_wbt_idx, -1, memory_order_release);
}
