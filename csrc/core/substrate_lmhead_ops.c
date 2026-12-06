/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * ADR-0093 C Mechanism Framework Exported Entrypoints:
 *   - `kont_substrate_rmsnorm_to_q8_prepack_range`:
 *       Stateless fused `RMSNorm -> Q8_0` + `kont_q8_act_pair_t` pack over
 *       disjoint batch slice `[b_lo, b_hi)` (zero FP32 intermediate write-back).
 *   - `kont_substrate_lmhead_q6k_stream_topk_range`:
 *       Stateless zero-logit-DRAM streaming `Q6_K` `I8MM` vocab-head Top-K
 *       over disjoint vocab shard `[v_lo, v_hi)` with monotone epilogue softcap.
 *   - `kont_substrate_lmhead_q6k_sparse_rows_range`:
 *       Stateless sparse-candidate indexed-row `Q6_K` `I8MM` vocab-head over
 *       sorted unique `cand_ids[c_lo..c_hi)` (0-ULP exact vs dense slice).
 *
 * Strictly stateless (`policy_bits == 0`): zero heap allocation, zero thread
 * spawning, zero policy logic.
 */

#include "kont_simd_i8mm_lmhead.h"
#include "kont_substrate_framework.h"

#include <stddef.h>
#include <stdint.h>

extern size_t kont_substrate_q8_prepack_bytes(uint32_t B, uint32_t K);

static uint32_t kont_lmhead_cached_isa_mask(void) {
    kont_substrate_framework_caps_t caps;
    kont_substrate_framework_query_caps(&caps);
    return kont_substrate_fw_caps_valid(&caps) ? caps.isa_caps_mask : 0u;
}

int32_t kont_substrate_rmsnorm_to_q8_prepack_range(const float *x,
                                                   const float *w_norm,
                                                   uint32_t B, uint32_t K,
                                                   float eps,
                                                   uint32_t b_lo, uint32_t b_hi,
                                                   uint8_t *buf, size_t buf_bytes) {
    if (!x || !w_norm || !buf) return 0;
    if (!kont_rmsnorm_q8_batch_slice_valid(b_lo, b_hi, B, K)) return 0;
    const size_t need = kont_substrate_q8_prepack_bytes(B, K);
    if (need == 0u || buf_bytes < need) return 0;
    if (b_lo == b_hi) return 1;

    const uint32_t nb = K >> 5u;
    kont_q8_act_block_t *acts = (kont_q8_act_block_t *)buf;
    kont_rmsnorm_to_q8_batch_range(x, w_norm, B, K, eps, b_lo, b_hi, acts, NULL);

    /* Pack `kont_q8_act_pair_t` directly for even-aligned batch pairs in L1 cache */
    if (B >= 2u && ((b_lo & 1u) == 0u)) {
        const uint32_t p_lo = b_lo >> 1u;
        const uint32_t p_hi = b_hi >> 1u;
        kont_q8_act_pair_t *pairs = (kont_q8_act_pair_t *)(acts + (size_t)B * (size_t)nb);
        for (uint32_t p = p_lo; p < p_hi; ++p) {
            const kont_q8_act_block_t *a0 = acts + (size_t)(2u * p) * (size_t)nb;
            const kont_q8_act_block_t *a1 = acts + (size_t)(2u * p + 1u) * (size_t)nb;
            kont_q8_act_pair_t *dst = pairs + (size_t)p * (size_t)nb;
            for (uint32_t blk = 0u; blk < nb; ++blk) {
                dst[blk].d0 = a0[blk].d;
                dst[blk].d1 = a1[blk].d;
                for (uint32_t g = 0u; g < 4u; ++g) {
                    memcpy(dst[blk].b01 + g * 16u + 0u, a0[blk].qs + g * 8u, 8u);
                    memcpy(dst[blk].b01 + g * 16u + 8u, a1[blk].qs + g * 8u, 8u);
                }
            }
        }
    }
    return 1;
}

int32_t kont_substrate_lmhead_q6k_stream_topk_range(const kont_q8_act_block_t *acts,
                                                    const kont_q8_act_pair_t *pairs,
                                                    uint32_t B,
                                                    const uint8_t *w_q6k,
                                                    uint32_t V, uint32_t K,
                                                    uint32_t v_lo, uint32_t v_hi,
                                                    uint32_t k_top,
                                                    float softcap,
                                                    uint32_t mode,
                                                    uint32_t *out_ids,
                                                    float *out_scores) {
    if (!acts || !w_q6k || !out_ids || !out_scores) return 0;
    if (!kont_vocab_shard_valid(v_lo, v_hi, V) || !kont_vocab_topk_valid(B, V, k_top)) return 0;
    if (K == 0u || (K & 255u) != 0u) return 0;
    if (!kont_i8mm_mode_admissible(mode, kont_lmhead_cached_isa_mask(),
                                   KONT_SUBSTRATE_CAP_ARM_SDOT, KONT_SUBSTRATE_CAP_ARM_I8MM)) {
        return 0;
    }
    kont_lmhead_q6k_stream_topk_range(acts, pairs, B, w_q6k, V, K,
                                      v_lo, v_hi, k_top, softcap, mode,
                                      out_ids, out_scores);
    return 1;
}

int32_t kont_substrate_lmhead_q6k_sparse_rows_range(const kont_q8_act_block_t *acts,
                                                    const kont_q8_act_pair_t *pairs,
                                                    uint32_t B,
                                                    const uint8_t *w_q6k,
                                                    uint32_t V, uint32_t K,
                                                    const uint32_t *cand_ids,
                                                    uint32_t cand_count,
                                                    uint32_t c_lo, uint32_t c_hi,
                                                    float softcap,
                                                    uint32_t mode,
                                                    float *out) {
    if (!acts || !w_q6k || !cand_ids || !out) return 0;
    if (B == 0u || V == 0u || K == 0u || (K & 255u) != 0u) return 0;
    if (cand_count == 0u || c_lo > c_hi || c_hi > cand_count) return 0;
    if (!kont_i8mm_mode_admissible(mode, kont_lmhead_cached_isa_mask(),
                                   KONT_SUBSTRATE_CAP_ARM_SDOT, KONT_SUBSTRATE_CAP_ARM_I8MM)) {
        return 0;
    }
    for (uint32_t c = c_lo; c < c_hi; ++c) {
        if (cand_ids[c] >= V) return 0;
    }
    kont_lmhead_q6k_sparse_rows_range(acts, pairs, B, w_q6k, V, K,
                                      cand_ids, cand_count, c_lo, c_hi,
                                      softcap, mode, out);
    return 1;
}
