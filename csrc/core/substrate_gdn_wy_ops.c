/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0094 C Mechanism Framework Exported Entrypoints:
 *   - `kont_substrate_gdn_wy_eval_heads_range`:
 *       Stateless read-only Chunked-WY GDN evaluation over disjoint head slice
 *       `[h_lo, h_hi)` (`S_all` immutable -> zero speculative COW snapshot/rollback).
 *   - `kont_substrate_gdn_wy_commit_heads_range`:
 *       Stateless single-sweep prefix commit (`commit_len in [0, T]`) over
 *       disjoint head slice `[h_lo, h_hi)`.
 *   - `kont_substrate_gdn_wy_fused_heads_range`:
 *       Stateless eval + prefix commit over disjoint head slice `[h_lo, h_hi)`.
 *
 * Strictly stateless (`policy_bits == 0`): zero heap allocation, zero thread
 * spawning, zero policy logic.
 */

#include "kont_simd_gdn_chunked_wy.h"

#include <stddef.h>
#include <stdint.h>

int32_t kont_substrate_gdn_wy_eval_heads_range(const float *S_all,
                                               const float *Q_all,
                                               const float *K_all,
                                               const float *V_all,
                                               const float *alpha_all,
                                               const float *beta_all,
                                               uint32_t n_heads,
                                               uint32_t h_lo, uint32_t h_hi,
                                               uint32_t T,
                                               uint32_t d_k, uint32_t d_v,
                                               float *out_delta_all,
                                               float *out_o_all) {
    if (!S_all || !Q_all || !K_all || !V_all || !alpha_all || !beta_all || !out_delta_all || !out_o_all) {
        return 0;
    }
    if (!kont_gdn_wy_head_slice_valid(h_lo, h_hi, n_heads)) return 0;
    if (!kont_gdn_wy_dims_valid(T, d_k, d_v)) return 0;

    const size_t s_stride = (size_t)d_k * (size_t)d_v;
    const size_t qk_stride = (size_t)T * (size_t)d_k;
    const size_t v_stride = (size_t)T * (size_t)d_v;
    for (uint32_t h = h_lo; h < h_hi; ++h) {
        kont_gdn_wy_eval_head(S_all + (size_t)h * s_stride,
                              Q_all + (size_t)h * qk_stride,
                              K_all + (size_t)h * qk_stride,
                              V_all + (size_t)h * v_stride,
                              alpha_all + (size_t)h * (size_t)T,
                              beta_all  + (size_t)h * (size_t)T,
                              T, d_k, d_v,
                              out_delta_all + (size_t)h * v_stride,
                              out_o_all     + (size_t)h * v_stride);
    }
    return 1;
}

int32_t kont_substrate_gdn_wy_commit_heads_range(float *S_all,
                                                 const float *K_all,
                                                 const float *delta_all,
                                                 const float *alpha_all,
                                                 uint32_t n_heads,
                                                 uint32_t h_lo, uint32_t h_hi,
                                                 uint32_t T,
                                                 uint32_t commit_len,
                                                 uint32_t d_k, uint32_t d_v) {
    if (!S_all || !K_all || !delta_all || !alpha_all) return 0;
    if (!kont_gdn_wy_head_slice_valid(h_lo, h_hi, n_heads)) return 0;
    if (!kont_gdn_wy_dims_valid(T, d_k, d_v)) return 0;
    if (!kont_gdn_wy_commit_valid(commit_len, T)) return 0;
    if (commit_len == 0u) return 1;

    const size_t s_stride = (size_t)d_k * (size_t)d_v;
    const size_t qk_stride = (size_t)T * (size_t)d_k;
    const size_t v_stride = (size_t)T * (size_t)d_v;
    for (uint32_t h = h_lo; h < h_hi; ++h) {
        kont_gdn_wy_commit_prefix_head(S_all + (size_t)h * s_stride,
                                       K_all + (size_t)h * qk_stride,
                                       delta_all + (size_t)h * v_stride,
                                       alpha_all + (size_t)h * (size_t)T,
                                       T, commit_len, d_k, d_v);
    }
    return 1;
}

int32_t kont_substrate_gdn_wy_fused_heads_range(float *S_all,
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
    if (!kont_substrate_gdn_wy_eval_heads_range(S_all, Q_all, K_all, V_all,
                                                alpha_all, beta_all,
                                                n_heads, h_lo, h_hi, T, d_k, d_v,
                                                out_delta_all, out_o_all)) {
        return 0;
    }
    return kont_substrate_gdn_wy_commit_heads_range(S_all, K_all, out_delta_all, alpha_all,
                                                    n_heads, h_lo, h_hi, T, commit_len, d_k, d_v);
}
