/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stateless C Mechanism Entrypoints for ARM64 I8MM (`SMMLA`) / `SDOT`
 * `Q4_K_M` Super-Block GEMM & Fused Single-Pass `Gate + Up + SwiGLU / GeGLU`
 * (`ADR-0091`). Zero policy (`policy_bits == 0`), fail-closed validation.
 */

#include "kont_simd_i8mm_q4k_glu.h"
#include "kont_substrate_framework.h"

#include <string.h>

static uint32_t kont_q4k_cached_isa_mask(void) {
    kont_substrate_framework_caps_t caps;
    kont_substrate_framework_query_caps(&caps);
    return kont_substrate_fw_caps_valid(&caps) ? caps.isa_caps_mask : 0u;
}

size_t kont_substrate_q8k_prepack_bytes(uint32_t B, uint32_t K) {
    if (B == 0u || K == 0u || (K & 255u) != 0u) return 0u;
    const size_t nb = (size_t)(K >> 5u);
    const size_t act_bytes  = (size_t)B * nb * sizeof(kont_q8k_act_block_t);
    const size_t pair_bytes = (size_t)(B >> 1u) * nb * sizeof(kont_q8k_act_pair_t);
    return act_bytes + pair_bytes;
}

int32_t kont_substrate_q8k_prepack_acts(const float *x, uint32_t B, uint32_t K,
                                        uint8_t *buf, size_t buf_bytes) {
    if (!x || !buf || B == 0u || K == 0u || (K & 255u) != 0u) return 0;
    const size_t need = kont_substrate_q8k_prepack_bytes(B, K);
    if (need == 0u || buf_bytes < need) return 0;
    const uint32_t nb = K >> 5u;
    kont_q8k_act_block_t *acts  = (kont_q8k_act_block_t *)buf;
    kont_q8k_act_pair_t  *pairs = (kont_q8k_act_pair_t *)(acts + (size_t)B * (size_t)nb);
    kont_q8k_quantize_acts(x, B, K, acts);
    if (B >= 2u) {
        kont_q8k_pack_act_pairs(acts, B, nb, pairs);
    }
    return 1;
}

int32_t kont_substrate_gemm_q4k_i8mm_prepacked_range(const kont_q8k_act_block_t *acts,
                                                     const kont_q8k_act_pair_t *pairs,
                                                     uint32_t B,
                                                     const uint8_t *w_q4k,
                                                     uint32_t M, uint32_t K,
                                                     uint32_t row_lo, uint32_t row_hi,
                                                     uint32_t mode, float *out) {
    if (!acts || !w_q4k || !out || B == 0u || M == 0u || K == 0u || (K & 255u) != 0u) return 0;
    (void)pairs;
    if (!kont_i8mm_row_range_valid(row_lo, row_hi, M)) return 0;
    const uint32_t isa = kont_q4k_cached_isa_mask();
    if (!kont_i8mm_mode_admissible(mode, isa, KONT_SUBSTRATE_CAP_ARM_SDOT, KONT_SUBSTRATE_CAP_ARM_I8MM)) {
        return 0;
    }
    if (row_lo == row_hi) return 1;
    if (mode == KONT_I8MM_MODE_SCALAR) {
        kont_i8mm_q4k_scalar_range(acts, B, w_q4k, M, K, row_lo, row_hi, out);
        return 1;
    }
#if defined(KONT_I8MM_ARCH_ARM64)
    if (mode == KONT_I8MM_MODE_SDOT) {
        kont_i8mm_q4k_sdot_range(acts, B, w_q4k, M, K, row_lo, row_hi, out);
        return 1;
    }
    if (mode == KONT_I8MM_MODE_SMMLA) {
        if (B >= 2u && !pairs) return 0;
        kont_i8mm_q4k_smmla_range(acts, pairs, B, w_q4k, M, K, row_lo, row_hi, out);
        return 1;
    }
#endif
    return 0;
}

int32_t kont_substrate_fused_glu_q4k_i8mm_prepacked_range(const kont_q8k_act_block_t *acts,
                                                          const kont_q8k_act_pair_t *pairs,
                                                          uint32_t B,
                                                          const uint8_t *w_gate,
                                                          const uint8_t *w_up,
                                                          uint32_t M, uint32_t K,
                                                          uint32_t row_lo, uint32_t row_hi,
                                                          uint32_t act_kind, uint32_t mode,
                                                          float *out) {
    if (!acts || !w_gate || !w_up || !out || B == 0u || M == 0u || K == 0u || (K & 255u) != 0u) return 0;
    (void)pairs;
    if (!kont_glu_act_kind_valid(act_kind)) return 0;
    if (!kont_i8mm_row_range_valid(row_lo, row_hi, M)) return 0;
    const uint32_t isa = kont_q4k_cached_isa_mask();
    if (!kont_i8mm_mode_admissible(mode, isa, KONT_SUBSTRATE_CAP_ARM_SDOT, KONT_SUBSTRATE_CAP_ARM_I8MM)) {
        return 0;
    }
    if (row_lo == row_hi) return 1;
    if (mode == KONT_I8MM_MODE_SCALAR) {
        kont_i8mm_q4k_fused_glu_scalar_range(acts, B, w_gate, w_up, M, K, row_lo, row_hi, act_kind, out);
        return 1;
    }
#if defined(KONT_I8MM_ARCH_ARM64)
    if (mode == KONT_I8MM_MODE_SDOT) {
        kont_i8mm_q4k_fused_glu_sdot_range(acts, B, w_gate, w_up, M, K, row_lo, row_hi, act_kind, out);
        return 1;
    }
    if (mode == KONT_I8MM_MODE_SMMLA) {
        if (B >= 2u && !pairs) return 0;
        kont_i8mm_q4k_fused_glu_smmla_range(acts, pairs, B, w_gate, w_up, M, K, row_lo, row_hi, act_kind, out);
        return 1;
    }
#endif
    return 0;
}
