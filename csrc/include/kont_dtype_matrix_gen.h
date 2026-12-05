/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * AUTO-GENERATED via S-expr C-AST (`dev/codegen/spec-gen.ss`) — DO NOT HAND-EDIT.
 * Single-source Frontier / Quantized Weight Dtype Capability Matrix (POO/MOP Plane-1 -> Plane-3).
 * Eliminates all hardcoded `[7]`, `ext_names[7]`, `dtypes[7]`, `switch (w_dt)`, and hand-typed MSL lists.
 */

#ifndef KONT_DTYPE_MATRIX_GEN_H
#define KONT_DTYPE_MATRIX_GEN_H

#include "kont_tensor.h"
#include <stdint.h>

#define KONT_EXT_DTYPE_COUNT 8u /* Total frontier/quantized weight dtypes in matrix */

#define KONT_DCAP_TILED_AMX (1u << 0) /* Tiled AMX GEMM family */
#define KONT_DCAP_FUSED_SWIGLU (1u << 1) /* Fused Gate+Up+SwiGLU AMX family */
#define KONT_DCAP_FUSED_MULTI (1u << 2) /* Fused Multi-Proj (2..4) AMX family */
#define KONT_DCAP_FAST_B1_GEMV (1u << 3) /* FastCommodity B=1 zero-SRAM GEMV */
#define KONT_DCAP_FAST_B1_SWIGLU (1u << 4) /* FastCommodity B=1 zero-SRAM Fused SwiGLU */
#define KONT_DCAP_FAST_B1_MULTI (1u << 5) /* FastCommodity B=1 zero-SRAM Fused Multi-Proj */
#define KONT_DCAP_AUDIT_0ULP (1u << 6) /* Certified Audit0ULP baseline */

#define KONT_DCAP_ALL_FRONTIER \
    (KONT_DCAP_TILED_AMX | \
     KONT_DCAP_FUSED_SWIGLU | \
     KONT_DCAP_FUSED_MULTI | \
     KONT_DCAP_FAST_B1_GEMV | \
     KONT_DCAP_FAST_B1_SWIGLU | \
     KONT_DCAP_FAST_B1_MULTI | \
     KONT_DCAP_AUDIT_0ULP)

/* X(slot, c_enum, msl_name, tiled_loader, fast_loader, block_elems, max_sram, cap_mask) */
#define KONT_FOR_EACH_EXT_DTYPE(X) \
    X(0, KONT_DTYPE_BF16, "bf16", KontBf16Loader, KontFastBf16, 16u, 16384u, 127u) \
    X(1, KONT_DTYPE_FP8_E4M3, "fp8_e4m3", KontFp8E4m3Loader, KontFastFp8E4m3, 16u, 16384u, 127u) \
    X(2, KONT_DTYPE_Q8_0, "q8_0", KontQ80Loader, KontFastQ80, 32u, 16384u, 127u) \
    X(3, KONT_DTYPE_Q4_K_M, "q4_k", KontQ4KMLoader, KontFastQ4KM, 256u, 16384u, 127u) \
    X(4, KONT_DTYPE_Q6_K, "q6_k", KontQ6KLoader, KontFastQ6K, 256u, 16384u, 127u) \
    X(5, KONT_DTYPE_MXFP4, "mxfp4", KontMxfp4Loader, KontFastMxfp4, 32u, 16384u, 127u) \
    X(6, KONT_DTYPE_PTQ1_0, "ptq1_0", KontPtq1Loader, KontFastPtq1, 128u, 16384u, 127u) \
    X(7, KONT_DTYPE_Q4_0, "q4_0", KontQ40Loader, KontFastQ40, 32u, 16384u, 127u)

/* Generated MSL kernel instantiation strings (zero hand-typed dtype lists in shaders). */
#define KONT_MSL_EXT_TILED_INSTANTIATIONS \
    "KONT_DEFINE_EXT_TILED_KERNELS(bf16, KontBf16Loader)\n" \
    "KONT_DEFINE_EXT_TILED_KERNELS(fp8_e4m3, KontFp8E4m3Loader)\n" \
    "KONT_DEFINE_EXT_TILED_KERNELS(q8_0, KontQ80Loader)\n" \
    "KONT_DEFINE_EXT_TILED_KERNELS(q4_k, KontQ4KMLoader)\n" \
    "KONT_DEFINE_EXT_TILED_KERNELS(q6_k, KontQ6KLoader)\n" \
    "KONT_DEFINE_EXT_TILED_KERNELS(mxfp4, KontMxfp4Loader)\n" \
    "KONT_DEFINE_EXT_TILED_KERNELS(ptq1_0, KontPtq1Loader)\n" \
    "KONT_DEFINE_EXT_TILED_KERNELS(q4_0, KontQ40Loader)\n"

#define KONT_MSL_EXT_FUSED_INSTANTIATIONS \
    "KONT_DEFINE_EXT_FUSED_KERNELS(bf16, KontBf16Loader)\n" \
    "KONT_DEFINE_EXT_FUSED_KERNELS(fp8_e4m3, KontFp8E4m3Loader)\n" \
    "KONT_DEFINE_EXT_FUSED_KERNELS(q8_0, KontQ80Loader)\n" \
    "KONT_DEFINE_EXT_FUSED_KERNELS(q4_k, KontQ4KMLoader)\n" \
    "KONT_DEFINE_EXT_FUSED_KERNELS(q6_k, KontQ6KLoader)\n" \
    "KONT_DEFINE_EXT_FUSED_KERNELS(mxfp4, KontMxfp4Loader)\n" \
    "KONT_DEFINE_EXT_FUSED_KERNELS(ptq1_0, KontPtq1Loader)\n" \
    "KONT_DEFINE_EXT_FUSED_KERNELS(q4_0, KontQ40Loader)\n"

#define KONT_MSL_EXT_FAST_DECODE_INSTANTIATIONS \
    "KONT_DEFINE_FAST_DECODE_KERNELS(fp8_e4m3, KontFastFp8E4m3)\n" \
    "KONT_DEFINE_FAST_DECODE_KERNELS(q8_0, KontFastQ80)\n" \
    "KONT_DEFINE_FAST_DECODE_KERNELS(q4_k, KontFastQ4KM)\n" \
    "KONT_DEFINE_FAST_DECODE_KERNELS(q6_k, KontFastQ6K)\n" \
    "KONT_DEFINE_FAST_DECODE_KERNELS(mxfp4, KontFastMxfp4)\n" \
    "KONT_DEFINE_FAST_DECODE_KERNELS(ptq1_0, KontFastPtq1)\n" \
    "KONT_DEFINE_FAST_DECODE_KERNELS(q4_0, KontFastQ40)\n"

static inline int kont_dtype_matrix_ext_slot(kont_dtype_t w_dt) {
    if (w_dt == KONT_DTYPE_BF16) {
        return 0;
    }
    if (w_dt == KONT_DTYPE_FP8_E4M3) {
        return 1;
    }
    if (w_dt == KONT_DTYPE_Q8_0) {
        return 2;
    }
    if (w_dt == KONT_DTYPE_Q4_K_M) {
        return 3;
    }
    if (w_dt == KONT_DTYPE_Q6_K) {
        return 4;
    }
    if (w_dt == KONT_DTYPE_MXFP4) {
        return 5;
    }
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        return 6;
    }
    if (w_dt == KONT_DTYPE_Q4_0) {
        return 7;
    }
    return- 1;
}

static inline uint32_t kont_dtype_matrix_caps(kont_dtype_t w_dt) {
    if (w_dt == KONT_DTYPE_BF16) {
        return 127u;
    }
    if (w_dt == KONT_DTYPE_FP8_E4M3) {
        return 127u;
    }
    if (w_dt == KONT_DTYPE_Q8_0) {
        return 127u;
    }
    if (w_dt == KONT_DTYPE_Q4_K_M) {
        return 127u;
    }
    if (w_dt == KONT_DTYPE_Q6_K) {
        return 127u;
    }
    if (w_dt == KONT_DTYPE_MXFP4) {
        return 127u;
    }
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        return 127u;
    }
    if (w_dt == KONT_DTYPE_Q4_0) {
        return 127u;
    }
    return 0u;
}

static inline uint32_t kont_dtype_fast_rows_per_tg(kont_dtype_t w_dt) {
    if (w_dt == KONT_DTYPE_BF16) {
        return 4u;
    }
    if (w_dt == KONT_DTYPE_FP8_E4M3) {
        return 4u;
    }
    if (w_dt == KONT_DTYPE_Q8_0) {
        return 4u;
    }
    if (w_dt == KONT_DTYPE_Q4_K_M) {
        return 4u;
    }
    if (w_dt == KONT_DTYPE_Q6_K) {
        return 4u;
    }
    if (w_dt == KONT_DTYPE_MXFP4) {
        return 4u;
    }
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        return 4u;
    }
    if (w_dt == KONT_DTYPE_Q4_0) {
        return 8u;
    }
    return 4u;
}

static inline uint32_t kont_dtype_fast_tg_threads(kont_dtype_t w_dt) {
    if (w_dt == KONT_DTYPE_BF16) {
        return 32u;
    }
    if (w_dt == KONT_DTYPE_FP8_E4M3) {
        return 32u;
    }
    if (w_dt == KONT_DTYPE_Q8_0) {
        return 32u;
    }
    if (w_dt == KONT_DTYPE_Q4_K_M) {
        return 32u;
    }
    if (w_dt == KONT_DTYPE_Q6_K) {
        return 32u;
    }
    if (w_dt == KONT_DTYPE_MXFP4) {
        return 32u;
    }
    if (w_dt == KONT_DTYPE_PTQ1_0) {
        return 32u;
    }
    if (w_dt == KONT_DTYPE_Q4_0) {
        return 128u;
    }
    return 32u;
}

static inline uint64_t kont_dtype_effective_scale_off(kont_dtype_t w_dt, uint64_t scale_off, uint32_t N, uint32_t K) {
    if (w_dt == KONT_DTYPE_Q4_0 && scale_off == 0u) {
        return(uint64_t)N * (uint64_t)K >> 1u;
    }
    return scale_off;
}

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert((KONT_EXT_DTYPE_COUNT == 8u), "KONT_EXT_DTYPE_COUNT must match single-source +dtype-capability-specs+");
_Static_assert(((KONT_DCAP_ALL_FRONTIER & KONT_DCAP_AUDIT_0ULP) != 0u), "All frontier dtypes must certify Audit0ULP baseline");
#endif

#endif /* KONT_DTYPE_MATRIX_GEN_H */
