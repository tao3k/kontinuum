/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stateless C Mechanism Entrypoints for ARM64 I8MM (`SMMLA`) / `SDOT`
 * Quantized Matrix Microkernels and CSR MoE Bucket Execution (`ADR-0090`).
 *
 * Strict Boundary Contract (`policy_bits == 0`):
 *   - Caller (Gerbil-Scheme Dynamic Concurrency Framework) explicitly selects
 *     `mode`, `[row_lo, row_hi)`, and CSR MoE expert bucket slices.
 *   - C verifies hardware capability admissibility (fail-closed) and executes
 *     bounded, deterministic, zero-policy hardware microkernels.
 */

#include "kont_simd_i8mm.h"
#include "kont_substrate_framework.h"

#include <stdlib.h>
#include <string.h>

static uint32_t kont_i8mm_cached_isa_mask(void) {
    kont_substrate_framework_caps_t caps;
    kont_substrate_framework_query_caps(&caps);
    return kont_substrate_fw_caps_valid(&caps) ? caps.isa_caps_mask : 0u;
}

size_t kont_substrate_q8_prepack_bytes(uint32_t B, uint32_t K) {
    if (B == 0u || K == 0u || (K & 31u) != 0u) return 0u;
    const size_t nb = (size_t)(K >> 5u);
    const size_t act_bytes  = (size_t)B * nb * sizeof(kont_q8_act_block_t);
    const size_t pair_bytes = (size_t)(B >> 1u) * nb * sizeof(kont_q8_act_pair_t);
    return act_bytes + pair_bytes;
}

int32_t kont_substrate_q8_prepack_acts(const float *x, uint32_t B, uint32_t K,
                                       int32_t even_odd_for_q4,
                                       uint8_t *buf, size_t buf_bytes) {
    if (!x || !buf || B == 0u || K == 0u || (K & 31u) != 0u) return 0;
    const size_t need = kont_substrate_q8_prepack_bytes(B, K);
    if (need == 0u || buf_bytes < need) return 0;
    const uint32_t nb = K >> 5u;
    kont_q8_act_block_t *acts  = (kont_q8_act_block_t *)buf;
    kont_q8_act_pair_t  *pairs = (kont_q8_act_pair_t *)(acts + (size_t)B * (size_t)nb);
    kont_i8mm_quantize_acts(x, B, K, even_odd_for_q4, acts);
    if (B >= 2u) {
        kont_i8mm_pack_act_pairs(acts, B, nb, pairs);
    }
    return 1;
}

int32_t kont_substrate_gemm_q4_i8mm_prepacked_range(const kont_q8_act_block_t *acts,
                                                    const kont_q8_act_pair_t *pairs,
                                                    uint32_t B,
                                                    const uint8_t *w_q4, size_t qs_off,
                                                    uint32_t M, uint32_t K,
                                                    uint32_t row_lo, uint32_t row_hi,
                                                    uint32_t mode, float *out) {
    if (!acts || !w_q4 || !out || B == 0u || M == 0u || K == 0u || (K & 31u) != 0u) return 0;
    (void)pairs;
    if (!kont_i8mm_row_range_valid(row_lo, row_hi, M)) return 0;
    const uint32_t isa = kont_i8mm_cached_isa_mask();
    if (!kont_i8mm_mode_admissible(mode, isa, KONT_SUBSTRATE_CAP_ARM_SDOT, KONT_SUBSTRATE_CAP_ARM_I8MM)) {
        return 0;
    }
    if (row_lo == row_hi) return 1;
    if (mode == KONT_I8MM_MODE_SCALAR) {
        kont_i8mm_q4_scalar_range(acts, B, w_q4, qs_off, M, K, row_lo, row_hi, out);
        return 1;
    }
#if defined(KONT_I8MM_ARCH_ARM64)
    if (mode == KONT_I8MM_MODE_SDOT) {
        kont_i8mm_q4_sdot_range(acts, B, w_q4, qs_off, M, K, row_lo, row_hi, out);
        return 1;
    }
    if (mode == KONT_I8MM_MODE_SMMLA) {
        if (B >= 2u && !pairs) return 0;
        kont_i8mm_q4_smmla_range(acts, pairs, B, w_q4, qs_off, M, K, row_lo, row_hi, out);
        return 1;
    }
#endif
    return 0;
}

int32_t kont_substrate_gemm_q8_i8mm_prepacked_range(const kont_q8_act_block_t *acts,
                                                    const kont_q8_act_pair_t *pairs,
                                                    uint32_t B,
                                                    const uint8_t *w_q8,
                                                    uint32_t M, uint32_t K,
                                                    uint32_t row_lo, uint32_t row_hi,
                                                    uint32_t mode, float *out) {
    if (!acts || !w_q8 || !out || B == 0u || M == 0u || K == 0u || (K & 31u) != 0u) return 0;
    (void)pairs;
    if (!kont_i8mm_row_range_valid(row_lo, row_hi, M)) return 0;
    const uint32_t isa = kont_i8mm_cached_isa_mask();
    if (!kont_i8mm_mode_admissible(mode, isa, KONT_SUBSTRATE_CAP_ARM_SDOT, KONT_SUBSTRATE_CAP_ARM_I8MM)) {
        return 0;
    }
    if (row_lo == row_hi) return 1;
    if (mode == KONT_I8MM_MODE_SCALAR) {
        kont_i8mm_q8_scalar_range(acts, B, w_q8, M, K, row_lo, row_hi, out);
        return 1;
    }
#if defined(KONT_I8MM_ARCH_ARM64)
    if (mode == KONT_I8MM_MODE_SDOT) {
        kont_i8mm_q8_sdot_range(acts, B, w_q8, M, K, row_lo, row_hi, out);
        return 1;
    }
    if (mode == KONT_I8MM_MODE_SMMLA) {
        if (B >= 2u && !pairs) return 0;
        kont_i8mm_q8_smmla_range(acts, pairs, B, w_q8, M, K, row_lo, row_hi, out);
        return 1;
    }
#endif
    return 0;
}

int32_t kont_substrate_gemm_q4_i8mm_range(const float *x, uint32_t B,
                                          const uint8_t *w_q4, size_t qs_off,
                                          uint32_t M, uint32_t K,
                                          uint32_t row_lo, uint32_t row_hi,
                                          uint32_t mode, float *out) {
    const size_t need = kont_substrate_q8_prepack_bytes(B, K);
    if (need == 0u) return 0;
    uint8_t *buf = (uint8_t *)malloc(need);
    if (!buf) return 0;
    int32_t ok = kont_substrate_q8_prepack_acts(x, B, K, 1, buf, need);
    if (ok) {
        const uint32_t nb = K >> 5u;
        const kont_q8_act_block_t *acts  = (const kont_q8_act_block_t *)buf;
        const kont_q8_act_pair_t  *pairs = (const kont_q8_act_pair_t *)(acts + (size_t)B * (size_t)nb);
        ok = kont_substrate_gemm_q4_i8mm_prepacked_range(
            acts, (B >= 2u) ? pairs : NULL, B, w_q4, qs_off, M, K, row_lo, row_hi, mode, out);
    }
    free(buf);
    return ok;
}

int32_t kont_substrate_gemm_q8_i8mm_range(const float *x, uint32_t B,
                                          const uint8_t *w_q8,
                                          uint32_t M, uint32_t K,
                                          uint32_t row_lo, uint32_t row_hi,
                                          uint32_t mode, float *out) {
    const size_t need = kont_substrate_q8_prepack_bytes(B, K);
    if (need == 0u) return 0;
    uint8_t *buf = (uint8_t *)malloc(need);
    if (!buf) return 0;
    int32_t ok = kont_substrate_q8_prepack_acts(x, B, K, 0, buf, need);
    if (ok) {
        const uint32_t nb = K >> 5u;
        const kont_q8_act_block_t *acts  = (const kont_q8_act_block_t *)buf;
        const kont_q8_act_pair_t  *pairs = (const kont_q8_act_pair_t *)(acts + (size_t)B * (size_t)nb);
        ok = kont_substrate_gemm_q8_i8mm_prepacked_range(
            acts, (B >= 2u) ? pairs : NULL, B, w_q8, M, K, row_lo, row_hi, mode, out);
    }
    free(buf);
    return ok;
}

/* Stateless CSR MoE Bucket Executor:
 * Executes ONE Scheme-compiled expert bucket `[tok_lo, tok_hi)` on pre-quantized
 * Q4_0 weights (`w_expert`, `M x K`), gathering only the `cnt = tok_hi - tok_lo`
 * tokens belonging to this expert and writing `cnt x M` outputs at `out_base`. */
int32_t kont_substrate_moe_bucket_q4_i8mm(const float *x_all, uint32_t B_total,
                                          const int32_t *tok_indices,
                                          uint32_t tok_lo, uint32_t tok_hi,
                                          const uint8_t *w_expert_q4, size_t qs_off,
                                          uint32_t M, uint32_t K,
                                          uint32_t mode, float *out_bucket) {
    if (!x_all || !tok_indices || !w_expert_q4 || !out_bucket) return 0;
    if (tok_lo > tok_hi || M == 0u || K == 0u || (K & 31u) != 0u) return 0;
    const uint32_t cnt = tok_hi - tok_lo;
    if (cnt == 0u) return 1;
    const size_t need_x = (size_t)cnt * (size_t)K * sizeof(float);
    float *gx = (float *)malloc(need_x);
    if (!gx) return 0;
    for (uint32_t i = 0u; i < cnt; ++i) {
        int32_t tid = tok_indices[tok_lo + i];
        if (tid < 0 || (uint32_t)tid >= B_total) {
            free(gx);
            return 0;
        }
        memcpy(gx + (size_t)i * (size_t)K, x_all + (size_t)(uint32_t)tid * (size_t)K, (size_t)K * sizeof(float));
    }
    int32_t ok = kont_substrate_gemm_q4_i8mm_range(gx, cnt, w_expert_q4, qs_off, M, K, 0u, M, mode, out_bucket);
    free(gx);
    return ok;
}
