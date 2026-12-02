/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Universal Tensor, Dtype Traits, and Pluggable Weight Format Container ABI
 * for Kontinuum's full inference engine (ADR-0006).
 */

#ifndef KONT_TENSOR_H
#define KONT_TENSOR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct kont_model kont_model_t;

/* All first-class dtypes declared Day-1 so adding quantizers never churns the ABI.
 * Values 0/1/2 match F32/F16/Q4_0 kernel indices directly. */
typedef enum {
    KONT_DTYPE_F32      = 0,
    KONT_DTYPE_F16      = 1,
    KONT_DTYPE_Q4_0     = 2,
    KONT_DTYPE_BF16     = 3,
    KONT_DTYPE_FP8_E4M3 = 4,
    KONT_DTYPE_FP8_E5M2 = 5,
    KONT_DTYPE_Q8_0     = 6,
    KONT_DTYPE_Q4_K_M   = 7,
    KONT_DTYPE_Q6_K     = 8,
    KONT_DTYPE_AWQ_INT4 = 9,
    KONT_DTYPE_MXFP4    = 10,
    KONT_DTYPE_PTQ1_0   = 11, /* PrismML Bonsai 1.75 bpw ternary g128 (GGML_TYPE_PTQ1_0 = 143) */
    KONT_DTYPE_COUNT    = 12
} kont_dtype_t;

typedef enum {
    KONT_FORMAT_AUTO        = 0,
    KONT_FORMAT_SAFETENSORS = 1,
    KONT_FORMAT_GGUF        = 2,
    KONT_FORMAT_COUNT       = 3
} kont_format_kind_t;

typedef void (*kont_dequant_row_fn)(const void *src, float *dst, size_t n_elems);

typedef struct kont_dtype_traits {
    kont_dtype_t        dtype;
    const char         *name;
    uint32_t            block_elems;
    uint32_t            block_bytes;
    uint32_t            row_align_bytes;
    uint8_t             is_quantized;
    uint8_t             supports_0ulp_accum;
    kont_dequant_row_fn dequant_row_f32;
} kont_dtype_traits_t;

typedef struct kont_tensor_view {
    const char   *name;
    kont_dtype_t  dtype;
    uint32_t      rank;
    uint64_t      dims[4];
    uint64_t      strides[4];
    const void   *data_ptr;
    size_t        byte_len;
    void         *mmap_owner;
} kont_tensor_view_t;

typedef struct kont_model_load_opts {
    kont_format_kind_t format;
    kont_dtype_t       target_dtype;
    uint32_t           tokens_per_block;
    uint32_t           state_kind;
} kont_model_load_opts_t;

typedef struct kont_format_ops {
    kont_format_kind_t kind;
    const char        *name;
    int32_t          (*probe)(const char *path);
    kont_model_t    *(*load_model)(const char *path, const kont_model_load_opts_t *opts);
} kont_format_ops_t;

/* Dtype trait queries & name parsing. */
const kont_dtype_traits_t *kont_dtype_traits(kont_dtype_t dtype);
const char                *kont_dtype_name(kont_dtype_t dtype);
int32_t                    kont_dtype_parse(const char *name);
int32_t                    kont_dtype_is_quantized(kont_dtype_t dtype);
int32_t                    kont_dtype_supports_0ulp(kont_dtype_t dtype);

/* Pluggable format registry. */
int32_t            kont_format_register(const kont_format_ops_t *ops);
kont_format_kind_t kont_format_probe(const char *path);
int32_t            kont_format_parse(const char *name);
const char        *kont_format_name(kont_format_kind_t kind);

#ifdef __cplusplus
}
#endif

#endif /* KONT_TENSOR_H */
