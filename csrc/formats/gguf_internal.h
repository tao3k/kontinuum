/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Shared GGUF v2/v3 binary constants and GGML<->Kontinuum dtype mappings
 * shared by `csrc/formats/gguf.c` (reader) and `csrc/formats/gguf_writer.c`
 * (writer & roundtrip/Qwen3 parity verifiers).
 */

#ifndef KONT_GGUF_INTERNAL_H
#define KONT_GGUF_INTERNAL_H

#include "kont_internal.h"

#define KONT_GGUF_MAGIC 0x46554747u /* "GGUF" LE */

enum {
    GGUF_TYPE_UINT8   = 0,
    GGUF_TYPE_INT8    = 1,
    GGUF_TYPE_UINT16  = 2,
    GGUF_TYPE_INT16   = 3,
    GGUF_TYPE_UINT32  = 4,
    GGUF_TYPE_INT32   = 5,
    GGUF_TYPE_FLOAT32 = 6,
    GGUF_TYPE_BOOL    = 7,
    GGUF_TYPE_STRING  = 8,
    GGUF_TYPE_ARRAY   = 9,
    GGUF_TYPE_UINT64  = 10,
    GGUF_TYPE_INT64   = 11,
    GGUF_TYPE_FLOAT64 = 12
};

enum {
    GGML_TYPE_F32      = 0,
    GGML_TYPE_F16      = 1,
    GGML_TYPE_Q4_0     = 2,
    GGML_TYPE_Q8_0     = 8,
    GGML_TYPE_Q4_K     = 12,
    GGML_TYPE_Q6_K     = 14,
    GGML_TYPE_BF16     = 30,
    GGML_TYPE_FP8_E4M3 = 35, /* Kontinuum OCP FP8 E4M3 extension */
    GGML_TYPE_MXFP4    = 39, /* Official GGML OCP MXFP4 (17B / 32 elems, E8M0 + E2M1) */
    GGML_TYPE_PTQ1_0   = 143 /* PrismML Bonsai 1.75 bpw ternary g128 (28B / 128 elems) */
};

static inline int ggml_type_to_kont_dtype(uint32_t ggml_t, kont_dtype_t *out) {
    switch (ggml_t) {
        case GGML_TYPE_F32:      *out = KONT_DTYPE_F32;      return 1;
        case GGML_TYPE_F16:      *out = KONT_DTYPE_F16;      return 1;
        case GGML_TYPE_Q4_0:     *out = KONT_DTYPE_Q4_0;     return 1;
        case GGML_TYPE_Q8_0:     *out = KONT_DTYPE_Q8_0;     return 1;
        case GGML_TYPE_Q4_K:     *out = KONT_DTYPE_Q4_K_M;   return 1;
        case GGML_TYPE_Q6_K:     *out = KONT_DTYPE_Q6_K;     return 1;
        case GGML_TYPE_BF16:     *out = KONT_DTYPE_BF16;     return 1;
        case GGML_TYPE_FP8_E4M3: *out = KONT_DTYPE_FP8_E4M3; return 1;
        case GGML_TYPE_MXFP4:    *out = KONT_DTYPE_MXFP4;    return 1;
        case GGML_TYPE_PTQ1_0:   *out = KONT_DTYPE_PTQ1_0;   return 1;
        default:                 return 0;
    }
}

static inline int kont_dtype_to_ggml_type(kont_dtype_t dt, uint32_t *out) {
    switch (dt) {
        case KONT_DTYPE_F32:      *out = GGML_TYPE_F32;      return 1;
        case KONT_DTYPE_F16:      *out = GGML_TYPE_F16;      return 1;
        case KONT_DTYPE_Q4_0:     *out = GGML_TYPE_Q4_0;     return 1;
        case KONT_DTYPE_Q8_0:     *out = GGML_TYPE_Q8_0;     return 1;
        case KONT_DTYPE_Q4_K_M:   *out = GGML_TYPE_Q4_K;     return 1;
        case KONT_DTYPE_Q6_K:     *out = GGML_TYPE_Q6_K;     return 1;
        case KONT_DTYPE_BF16:     *out = GGML_TYPE_BF16;     return 1;
        case KONT_DTYPE_FP8_E4M3: *out = GGML_TYPE_FP8_E4M3; return 1;
        case KONT_DTYPE_MXFP4:    *out = GGML_TYPE_MXFP4;    return 1;
        case KONT_DTYPE_PTQ1_0:   *out = GGML_TYPE_PTQ1_0;   return 1;
        default:                  return 0;
    }
}

/* Internal ADR-0023 verification helper: write MLA GGUF with merged 3D `blk.L.attn_kv_b.weight`. */
int32_t kont_model_save_gguf_merged_kv_b(const kont_model_t *m, const char *path, int32_t target_dtype);

#endif /* KONT_GGUF_INTERNAL_H */
