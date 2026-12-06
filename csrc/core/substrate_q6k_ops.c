/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stateless C Mechanism Entrypoint for ARM64 I8MM (`SMMLA`) / `SDOT`
 * `Q6_K` Super-Block GEMM & Fused Down-Projection + Residual Add (`ADR-0092`).
 * Reuses `kont_q8_act_block_t` / `kont_q8_act_pair_t` from `ADR-0090`.
 * Strict zero-policy (`policy_bits == 0`), fail-closed bounds validation.
 */

#include "kont_simd_i8mm_q6k.h"
#include "kont_substrate_framework.h"

static uint32_t kont_q6k_cached_isa_mask(void) {
    kont_substrate_framework_caps_t caps;
    kont_substrate_framework_query_caps(&caps);
    return kont_substrate_fw_caps_valid(&caps) ? caps.isa_caps_mask : 0u;
}

int32_t kont_substrate_gemm_q6k_i8mm_prepacked_range(const kont_q8_act_block_t *acts,
                                                     const kont_q8_act_pair_t *pairs,
                                                     uint32_t B,
                                                     const uint8_t *w_q6k,
                                                     uint32_t M, uint32_t K,
                                                     uint32_t row_lo, uint32_t row_hi,
                                                     uint32_t mode,
                                                     const float *residual,
                                                     float *out) {
    if (!acts || !w_q6k || !out || B == 0u || M == 0u || K == 0u || (K & 255u) != 0u) return 0;
    (void)pairs;
    if (!kont_i8mm_row_range_valid(row_lo, row_hi, M)) return 0;
    const uint32_t isa = kont_q6k_cached_isa_mask();
    if (!kont_i8mm_mode_admissible(mode, isa, KONT_SUBSTRATE_CAP_ARM_SDOT, KONT_SUBSTRATE_CAP_ARM_I8MM)) {
        return 0;
    }
    if (row_lo == row_hi) return 1;
    if (mode == KONT_I8MM_MODE_SCALAR) {
        kont_i8mm_q6k_scalar_range(acts, B, w_q6k, M, K, row_lo, row_hi, residual, out);
        return 1;
    }
#if defined(KONT_I8MM_ARCH_ARM64)
    if (mode == KONT_I8MM_MODE_SDOT) {
        kont_i8mm_q6k_sdot_range(acts, B, w_q6k, M, K, row_lo, row_hi, residual, out);
        return 1;
    }
    if (mode == KONT_I8MM_MODE_SMMLA) {
        if (B >= 2u && !pairs) return 0;
        kont_i8mm_q6k_smmla_range(acts, pairs, B, w_q6k, M, K, row_lo, row_hi, residual, out);
        return 1;
    }
#endif
    return 0;
}
