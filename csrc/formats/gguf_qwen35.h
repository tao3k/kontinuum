/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Qwen3.5 / Qwen3.8-27B (`qwen35`) & PrismML Bonsai Hadamard (`prism.hadamard.*`)
 * GGUF Metadata Parser Helpers (included by `csrc/formats/gguf.c`).
 */

#ifndef KONTINUUM_GGUF_QWEN35_H
#define KONTINUUM_GGUF_QWEN35_H

typedef struct {
    uint32_t block_size;
    uint32_t n_widths;
    uint32_t widths[8];
    int32_t *sign_values;
    size_t   n_sign_values;
    uint32_t inv_embed;
    uint32_t gdn_v_grouped;
} gguf_prism_hadamard_meta_t;

static void gguf_prism_meta_free(gguf_prism_hadamard_meta_t *hm) {
    if (!hm) return;
    free(hm->sign_values);
    memset(hm, 0, sizeof(*hm));
}

static int gguf_rd_i32_scalar(gguf_cursor_t *c, uint32_t vtype, int32_t *out) {
    if (vtype == GGUF_TYPE_INT32) {
        uint32_t u = 0; if (!rd_u32(c, &u)) return 0;
        *out = (int32_t)u; return 1;
    }
    if (vtype == GGUF_TYPE_UINT32) {
        uint32_t u = 0; if (!rd_u32(c, &u)) return 0;
        *out = (int32_t)u; return 1;
    }
    if (vtype == GGUF_TYPE_INT8) {
        if (!kont_gguf_cursor_can_advance(c->pos, c->size, 1u)) return 0;
        *out = (int32_t)(int8_t)c->base[c->pos++]; return 1;
    }
    if (vtype == GGUF_TYPE_INT16) {
        if (!kont_gguf_cursor_can_advance(c->pos, c->size, 2u)) return 0;
        int16_t s = 0; memcpy(&s, c->base + c->pos, 2u); c->pos += 2u;
        *out = (int32_t)s; return 1;
    }
    if (vtype == GGUF_TYPE_INT64) {
        uint64_t u = 0; if (!rd_u64(c, &u)) return 0;
        *out = (int32_t)(int64_t)u; return 1;
    }
    return 0;
}

/* Returns 1 if `key` was consumed (success), -1 on parse error, 0 if unrelated. */
static int gguf_try_parse_prism_hadamard_kv(gguf_cursor_t *cur, const char *key,
                                            uint32_t vtype, gguf_prism_hadamard_meta_t *hm) {
    if (strncmp(key, "prism.hadamard.", 15u) != 0) return 0;
    const char *suf = key + 15u;
    if (strcmp(suf, "block_size") == 0) {
        uint64_t v = 0;
        if (!rd_gguf_uint_scalar(cur, vtype, &v)) return -1;
        hm->block_size = (uint32_t)v;
        return 1;
    }
    if (strcmp(suf, "gdn_v_grouped") == 0 && vtype == GGUF_TYPE_BOOL) {
        if (!kont_gguf_cursor_can_advance(cur->pos, cur->size, 1u)) return -1;
        hm->gdn_v_grouped = cur->base[cur->pos++] ? 1u : 0u;
        return 1;
    }
    if (strcmp(suf, "sign_widths") == 0 && vtype == GGUF_TYPE_ARRAY) {
        uint32_t et = 0; uint64_t cnt = 0;
        if (!rd_u32(cur, &et) || !rd_u64(cur, &cnt) || cnt > 8u) return -1;
        hm->n_widths = (uint32_t)cnt;
        for (uint64_t j = 0u; j < cnt; ++j) {
            int32_t w = 0;
            if (!gguf_rd_i32_scalar(cur, et, &w) || w <= 0) return -1;
            hm->widths[j] = (uint32_t)w;
        }
        return 1;
    }
    if (strcmp(suf, "sign_values") == 0 && vtype == GGUF_TYPE_ARRAY) {
        uint32_t et = 0; uint64_t cnt = 0;
        if (!rd_u32(cur, &et) || !rd_u64(cur, &cnt) || cnt == 0u || cnt > (1ULL << 22)) return -1;
        free(hm->sign_values);
        hm->sign_values = (int32_t *)malloc((size_t)cnt * sizeof(int32_t));
        if (!hm->sign_values) return -1;
        hm->n_sign_values = (size_t)cnt;
        for (uint64_t j = 0u; j < cnt; ++j) {
            int32_t sv = 0;
            if (!gguf_rd_i32_scalar(cur, et, &sv)) return -1;
            hm->sign_values[j] = (sv < 0) ? -1 : 1;
        }
        return 1;
    }
    if (strcmp(suf, "inverse_weight_names") == 0 && vtype == GGUF_TYPE_ARRAY) {
        uint32_t et = 0; uint64_t cnt = 0;
        if (!rd_u32(cur, &et) || !rd_u64(cur, &cnt)) return -1;
        for (uint64_t j = 0u; j < cnt; ++j) {
            if (et == GGUF_TYPE_STRING) {
                char sbuf[128];
                if (!rd_str(cur, sbuf, sizeof(sbuf))) return -1;
                if (strcmp(sbuf, "token_embd.weight") == 0) hm->inv_embed = 1u;
            } else if (!skip_gguf_value(cur, et)) {
                return -1;
            }
        }
        return 1;
    }
    return 0;
}

static int gguf_install_prism_hadamard(kont_model_t *m, const gguf_prism_hadamard_meta_t *hm) {
    if (!m || !hm || hm->block_size == 0u || (hm->block_size & (hm->block_size - 1u)) != 0u) return 1;
    m->hadamard_block         = hm->block_size;
    m->hadamard_inv_embed     = hm->inv_embed;
    m->hadamard_gdn_v_grouped = hm->gdn_v_grouped;

    const uint32_t H    = m->hidden_dim;
    const uint32_t qd   = kont_model_q_dim(m);
    const uint32_t dv   = m->ssm_n_heads * m->ssm_head_v_dim;
    const uint32_t q_dv = (qd > dv) ? qd : dv;
    const uint32_t F    = m->ffn_dim;

    size_t off = 0u;
    for (uint32_t i = 0u; i < hm->n_widths; ++i) {
        uint32_t w = hm->widths[i];
        if (!hm->sign_values || off + (size_t)w > hm->n_sign_values) return 0;
        if (w == H && !m->hadamard_signs) {
            m->hadamard_signs = kont_alloc_aligned_f32(w);
            if (!m->hadamard_signs) return 0;
            for (uint32_t k = 0u; k < w; ++k) m->hadamard_signs[k] = (float)hm->sign_values[off + k];
        }
        if (w == q_dv && !m->hadamard_signs_qdim) {
            m->hadamard_signs_qdim = kont_alloc_aligned_f32(w);
            if (!m->hadamard_signs_qdim) return 0;
            for (uint32_t k = 0u; k < w; ++k) m->hadamard_signs_qdim[k] = (float)hm->sign_values[off + k];
        }
        if (w == F && !m->hadamard_signs_ffn) {
            m->hadamard_signs_ffn = kont_alloc_aligned_f32(w);
            if (!m->hadamard_signs_ffn) return 0;
            for (uint32_t k = 0u; k < w; ++k) m->hadamard_signs_ffn[k] = (float)hm->sign_values[off + k];
        }
        off += (size_t)w;
    }
    return 1;
}

#endif /* KONTINUUM_GGUF_QWEN35_H */
