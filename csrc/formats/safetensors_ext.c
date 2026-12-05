/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Model-Blind Safetensors Extension Helpers (`csrc/formats/safetensors_ext.c`):
 *   1. Scalar control parsing (`embed_scale`, `attn_logit_softcap`,
 *      `final_logit_softcap`) with `KONT_WBT_META_EMBED_SQRT_H` fallback.
 *   2. Fused 3D stacked MoE `KONT_WROLE_MOE_GATE_UP` (`[E, 2*F_exp, H]`)
 *      expert-by-expert splitting into `wt_moe_gate` and `wt_moe_up`.
 */

#include "kont_container_bounds.h"
#include "kont_weight_binding.h"
#include "safetensors_common.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

static kont_dtype_t st_ext_effective_target_dt(kont_dtype_t target_dt, uint32_t cols) {
    if ((target_dt == KONT_DTYPE_Q4_K_M || target_dt == KONT_DTYPE_Q6_K) && (cols & 255u) != 0u) {
        return KONT_DTYPE_Q8_0;
    }
    if (target_dt == KONT_DTYPE_PTQ1_0 && (cols & 127u) != 0u) {
        return KONT_DTYPE_Q8_0;
    }
    return target_dt;
}

void kont_st_parse_scalar_controls(const char *cfg,
                                   uint32_t H,
                                   uint32_t wmf,
                                   float *embed_scale_out,
                                   float *attn_cap_out,
                                   float *final_cap_out) {
    float esc = 0.0f, acap = 0.0f, fcap = 0.0f;
    if (cfg) {
        float tmp = 0.0f;
        if (kont_st_json_get_f32(cfg, "final_logit_softcapping", &tmp) && isfinite(tmp) && tmp > 0.0f) {
            fcap = tmp;
        }
        tmp = 0.0f;
        if (kont_st_json_get_f32(cfg, "attn_logit_softcapping", &tmp) && isfinite(tmp) && tmp > 0.0f) {
            acap = tmp;
        }
        tmp = 0.0f;
        if ((kont_st_json_get_f32(cfg, "embed_scale", &tmp) ||
             kont_st_json_get_f32(cfg, "embedding_scale", &tmp)) &&
            isfinite(tmp) && tmp > 0.0f) {
            esc = tmp;
        }
    }
    if (esc == 0.0f && (wmf & KONT_WBT_META_EMBED_SQRT_H) != 0u && H > 0u) {
        esc = sqrtf((float)H);
    }
    if (embed_scale_out) *embed_scale_out = esc;
    if (attn_cap_out)    *attn_cap_out    = acap;
    if (final_cap_out)   *final_cap_out   = fcap;
}

int kont_st_load_fused_moe_gate_up(const kont_weight_binding_table_t *wb,
                                   const kont_hf_shards_t *hs,
                                   uint32_t lmask,
                                   uint32_t layer,
                                   kont_weight_tensor_t *wt_gate,
                                   kont_weight_tensor_t *wt_up,
                                   uint32_t n_experts,
                                   uint32_t moe_ffn,
                                   uint32_t H,
                                   kont_dtype_t target_dt) {
    if (!wb || !hs || !wt_gate || !wt_up || n_experts == 0u || moe_ffn == 0u || H == 0u) {
        return 0;
    }
    if (wt_gate->owned && wt_gate->data) free((void *)wt_gate->data);
    if (wt_up->owned   && wt_up->data)   free((void *)wt_up->data);
    memset(wt_gate, 0, sizeof(*wt_gate));
    memset(wt_up,   0, sizeof(*wt_up));

    uint32_t two_ffn = 0u, total_rows = 0u, fused_rows = 0u;
    if (!kont_mul_u32_checked(2u, moe_ffn, &two_ffn) ||
        !kont_mul_u32_checked(n_experts, moe_ffn, &total_rows) ||
        !kont_mul_u32_checked(n_experts, two_ffn, &fused_rows)) {
        return 0;
    }

    char tname[160], dstr[16];
    uint32_t sh = 0u;
    size_t s0 = 0u, s1 = 0u;
    int found = 0;
    for (uint32_t k = 0u; ; ++k) {
        const kont_weight_binding_entry_t *e =
            kont_weight_binding_nth_match(wb, KONT_WROLE_MOE_GATE_UP, lmask, 1, k);
        if (!e) break;
        const char *p1 = strstr(e->st_pat, "%u");
        const char *p2 = p1 ? strstr(p1 + 2, "%u") : NULL;
        if (p2) continue;
        if (kont_weight_binding_format2(e->st_pat, layer, 0u, tname, sizeof(tname)) &&
            kont_hf_shards_find(hs, tname, &sh, dstr, &s0, &s1)) {
            found = 1;
            break;
        }
    }
    if (!found) return 0;

    kont_dtype_t src_dt = KONT_DTYPE_F32;
    if (!kont_st_dtype_str_to_kont(dstr, &src_dt)) return 0;
    size_t row_bytes = kont_dtype_matrix_bytes(src_dt, 1u, H);
    if (!kont_st_validate_tensor_span(s0, s1, hs->shards[sh].data_size, (size_t)fused_rows, row_bytes)) {
        return 0;
    }

    const uint8_t *base = hs->shards[sh].data_base + s0;
    const size_t exp_half_bytes = (size_t)moe_ffn * row_bytes;
    const size_t exp_full_bytes = 2u * exp_half_bytes;
    const size_t tot_half_bytes = (size_t)total_rows * row_bytes;
    const kont_dtype_t eff_dt = st_ext_effective_target_dt(target_dt, H);

    if (src_dt == eff_dt) {
        uint8_t *buf_g = kont_alloc_aligned_u8(tot_half_bytes);
        uint8_t *buf_u = kont_alloc_aligned_u8(tot_half_bytes);
        if (!buf_g || !buf_u) {
            free(buf_g);
            free(buf_u);
            return 0;
        }
        for (uint32_t e = 0u; e < n_experts; ++e) {
            const uint8_t *esrc = base + (size_t)e * exp_full_bytes;
            memcpy(buf_g + (size_t)e * exp_half_bytes, esrc,                  exp_half_bytes);
            memcpy(buf_u + (size_t)e * exp_half_bytes, esrc + exp_half_bytes, exp_half_bytes);
        }
        wt_gate->data = buf_g; wt_gate->byte_len = tot_half_bytes;
        wt_gate->rows = total_rows; wt_gate->cols = H; wt_gate->dtype = eff_dt; wt_gate->owned = 1u;
        wt_up->data   = buf_u; wt_up->byte_len   = tot_half_bytes;
        wt_up->rows   = total_rows; wt_up->cols   = H; wt_up->dtype   = eff_dt; wt_up->owned   = 1u;
        return 1;
    }

    uint64_t tot_elems = 0ULL, tot_f32_bytes = 0ULL;
    if (!kont_mul_u64_checked((uint64_t)total_rows, (uint64_t)H, &tot_elems) ||
        !kont_mul_u64_checked(tot_elems, (uint64_t)sizeof(float), &tot_f32_bytes) ||
        tot_f32_bytes > (uint64_t)SIZE_MAX) {
        return 0;
    }
    float *tmp_g = (float *)malloc((size_t)tot_f32_bytes);
    float *tmp_u = (float *)malloc((size_t)tot_f32_bytes);
    if (!tmp_g || !tmp_u) {
        free(tmp_g);
        free(tmp_u);
        return 0;
    }

    const size_t exp_elems = (size_t)moe_ffn * (size_t)H;
    int ok = 1;
    for (uint32_t e = 0u; ok && e < n_experts; ++e) {
        const uint8_t *esrc = base + (size_t)e * exp_full_bytes;
        if (!kont_st_decode_slice_to_f32(tmp_g + (size_t)e * exp_elems, exp_elems,
                                         esrc, exp_half_bytes, src_dt) ||
            !kont_st_decode_slice_to_f32(tmp_u + (size_t)e * exp_elems, exp_elems,
                                         esrc + exp_half_bytes, exp_half_bytes, src_dt)) {
            ok = 0;
        }
    }
    if (ok) {
        ok = kont_st_pack_f32_into_wt(wt_gate, tmp_g, total_rows, H, eff_dt) &&
             kont_st_pack_f32_into_wt(wt_up,   tmp_u, total_rows, H, eff_dt);
    }
    free(tmp_g);
    free(tmp_u);
    if (!ok) {
        if (wt_gate->owned && wt_gate->data) free((void *)wt_gate->data);
        if (wt_up->owned   && wt_up->data)   free((void *)wt_up->data);
        memset(wt_gate, 0, sizeof(*wt_gate));
        memset(wt_up,   0, sizeof(*wt_up));
    }
    return ok;
}
