/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0095 C Mechanism Framework Exported Entrypoints (100% EMMU-Native):
 *   - `kont_substrate_emmu_super32_attn_range`:
 *       Stateless EMMU Super32-pruned sparse block attention over disjoint
 *       KV-head slice `[kvh_lo, kvh_hi)` (`0` Plane-B / KV reads on pruned blocks).
 *   - `kont_substrate_emmu_strat_gdn_wy_range`:
 *       Stateless EMMU 5-tier stratified Chunked-WY GDN executor over disjoint
 *       head slice `[h_lo, h_hi)` (`COW_PARENT` zero-copy read-only, `FAST_ELIDED`
 *       zero-state fast path, `FAST_Q4`/`MID_Q8`/`SLOW_FP16` EMMU codec bridge).
 *
 * Strictly stateless (`policy_bits == 0`): zero heap allocation, zero thread
 * spawning, zero policy logic.
 */

#include "kont_simd_emmu_exec.h"

#include <stddef.h>
#include <stdint.h>
#include <string.h>

int32_t kont_substrate_emmu_super32_attn_range(const float *q_all,
                                               const float *k_slab,
                                               const float *v_slab,
                                               uint32_t n_q_heads,
                                               uint32_t n_kv_heads,
                                               uint32_t kvh_lo, uint32_t kvh_hi,
                                               uint32_t n_blocks,
                                               uint32_t blk_tokens,
                                               uint32_t head_dim,
                                               const uint32_t *kept_blocks,
                                               uint32_t n_kept,
                                               float inv_sqrt_d,
                                               float *out_all) {
    if (!q_all || !k_slab || !v_slab || !kept_blocks || !out_all) return 0;
    if (n_kv_heads == 0u || n_q_heads == 0u || (n_q_heads % n_kv_heads) != 0u) return 0;
    if (kvh_lo > kvh_hi || kvh_hi > n_kv_heads) return 0;
    if (blk_tokens == 0u || head_dim == 0u || head_dim > KONT_EMMU_EXEC_MAX_HDIM || (head_dim & 15u) != 0u) return 0;
    if (!kont_emmu_s32_kept_valid(kept_blocks, n_kept, n_blocks)) return 0;

    const uint32_t kv_mul = n_q_heads / n_kv_heads;
    for (uint32_t kvh = kvh_lo; kvh < kvh_hi; ++kvh) {
        const uint32_t q_base = kvh * kv_mul;
        for (uint32_t off = 0u; off < kv_mul; off += 4u) {
            const uint32_t gsz = ((kv_mul - off) < 4u) ? (kv_mul - off) : 4u;
            const size_t q_off = (size_t)(q_base + off) * (size_t)head_dim;
            kont_emmu_super32_sparse_attn_group(q_all + q_off, gsz,
                                                k_slab, v_slab, kvh,
                                                n_blocks, blk_tokens, head_dim,
                                                kept_blocks, n_kept, inv_sqrt_d,
                                                out_all + q_off);
        }
    }
    return 1;
}

int32_t kont_substrate_emmu_strat_gdn_wy_range(const uint8_t *tiers,
                                               uint8_t *packed_slab,
                                               const uint32_t *packed_offs,
                                               const uint32_t *packed_caps,
                                               const float *parent_s_all,
                                               const float *Q_all,
                                               const float *K_all,
                                               const float *V_all,
                                               const float *alpha_all,
                                               const float *beta_all,
                                               uint32_t n_heads,
                                               uint32_t h_lo, uint32_t h_hi,
                                               uint32_t T,
                                               uint32_t commit_len,
                                               uint32_t d_k, uint32_t d_v,
                                               float *out_delta_all,
                                               float *out_o_all) {
    if (!tiers || !Q_all || !K_all || !V_all || !alpha_all || !beta_all || !out_delta_all || !out_o_all) {
        return 0;
    }
    if (!kont_gdn_wy_head_slice_valid(h_lo, h_hi, n_heads)) return 0;
    if (!kont_gdn_wy_dims_valid(T, d_k, d_v) || !kont_gdn_wy_commit_valid(commit_len, T)) return 0;
    if ((size_t)d_k * (size_t)d_v > (size_t)KONT_GDN_WY_MAX_DIM * (size_t)KONT_GDN_WY_MAX_DIM) return 0;

    const size_t s_elems   = (size_t)d_k * (size_t)d_v;
    const size_t qk_stride = (size_t)T * (size_t)d_k;
    const size_t v_stride  = (size_t)T * (size_t)d_v;
    /* Stack-resident L1 working matrix for compressed tier unpack/commit (<= 64 KiB for 128x128) */
    float s_work[128u * 128u];
    if (s_elems > (128u * 128u)) return 0;

    for (uint32_t h = h_lo; h < h_hi; ++h) {
        const uint32_t tier = (uint32_t)tiers[h];
        if (!kont_emmu_strat_tier_valid(tier)) return 0;

        const float *qh = Q_all + (size_t)h * qk_stride;
        const float *kh = K_all + (size_t)h * qk_stride;
        const float *vh = V_all + (size_t)h * v_stride;
        const float *ah = alpha_all + (size_t)h * (size_t)T;
        const float *bh = beta_all  + (size_t)h * (size_t)T;
        float *dh = out_delta_all + (size_t)h * v_stride;
        float *oh = out_o_all     + (size_t)h * v_stride;

        if (tier == KONT_EMMU_HEAD_FAST_ELIDED) {
            /* Zero-state fast path: 0 bytes of state matrix read! */
            kont_emmu_gdn_wy_eval_zero_state(qh, kh, vh, ah, bh, T, d_k, d_v, dh, oh);
        } else if (tier == KONT_EMMU_HEAD_COW_PARENT) {
            /* Immutable parent Scope-Header head: zero-copy read-only eval! */
            if (!parent_s_all) return 0;
            kont_gdn_wy_eval_head(parent_s_all + (size_t)h * s_elems,
                                  qh, kh, vh, ah, bh, T, d_k, d_v, dh, oh);
        } else {
            /* Compressed EMMU tier (`FAST_Q4`, `MID_Q8`, `SLOW_FP16`): unpack -> WY -> commit -> pack */
            if (!packed_slab || !packed_offs || !packed_caps) return 0;
            uint8_t *slot = packed_slab + packed_offs[h];
            const size_t cap = (size_t)packed_caps[h];
            if (!kont_emmu_gdn_unpack_head_f32(slot, cap, tier, NULL, s_work, (uint32_t)s_elems)) {
                return 0;
            }
            kont_gdn_wy_eval_head(s_work, qh, kh, vh, ah, bh, T, d_k, d_v, dh, oh);
            if (commit_len > 0u) {
                kont_gdn_wy_commit_prefix_head(s_work, kh, dh, ah, T, commit_len, d_k, d_v);
                if (kont_emmu_gdn_pack_head_f32(s_work, (uint32_t)s_elems, tier, slot, cap) == 0u) {
                    return 0;
                }
            }
        }
    }
    return 1;
}
