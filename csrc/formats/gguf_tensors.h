/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * GGUF v2/v3 Binary Cursor, Bounded Value Skipper & Zero-Copy Tensor Binder
 * Helpers (`csrc/formats/gguf_tensors.h`).
 *
 * Extracted from `csrc/formats/gguf.c` to keep every format reader translation
 * unit compact and well below the 1,000-line structural ceiling.
 */

#ifndef KONT_GGUF_TENSORS_H
#define KONT_GGUF_TENSORS_H

typedef struct {
    const uint8_t *base;
    size_t         size;
    size_t         pos;
} gguf_cursor_t;

static int rd_bytes(gguf_cursor_t *c, void *dst, size_t n) {
    if (!c || !kont_gguf_cursor_can_advance(c->pos, c->size, (uint64_t)n)) return 0;
    if (n > 0u) memcpy(dst, c->base + c->pos, n);
    c->pos += n;
    return 1;
}

static int rd_u32(gguf_cursor_t *c, uint32_t *out) { return rd_bytes(c, out, 4u); }
static int rd_u64(gguf_cursor_t *c, uint64_t *out) { return rd_bytes(c, out, 8u); }
static int rd_f32(gguf_cursor_t *c, float *out)    { return rd_bytes(c, out, 4u); }

static int rd_str(gguf_cursor_t *c, char *out, size_t cap) {
    uint64_t len = 0;
    if (!rd_u64(c, &len) || !kont_gguf_cursor_can_advance(c->pos, c->size, len)) return 0;
    if (out && cap > 0u) {
        size_t max_copy = cap - 1u;
        size_t copy = ((size_t)len < max_copy) ? (size_t)len : max_copy;
        if (copy > 0u) memcpy(out, c->base + c->pos, copy);
        out[copy] = '\0';
    }
    c->pos += (size_t)len;
    return 1;
}

static char *rd_str_alloc(gguf_cursor_t *c) {
    uint64_t len = 0;
    if (!rd_u64(c, &len) || len > 1048576u || !kont_gguf_cursor_can_advance(c->pos, c->size, len)) return NULL;
    char *s = (char *)malloc((size_t)len + 1u);
    if (!s) return NULL;
    if (len > 0u) memcpy(s, c->base + c->pos, (size_t)len);
    s[len] = '\0';
    c->pos += (size_t)len;
    return s;
}

static size_t gguf_scalar_size(uint32_t vtype) {
    switch (vtype) {
        case GGUF_TYPE_UINT8:
        case GGUF_TYPE_INT8:
        case GGUF_TYPE_BOOL:    return 1u;
        case GGUF_TYPE_UINT16:
        case GGUF_TYPE_INT16:   return 2u;
        case GGUF_TYPE_UINT32:
        case GGUF_TYPE_INT32:
        case GGUF_TYPE_FLOAT32: return 4u;
        case GGUF_TYPE_UINT64:
        case GGUF_TYPE_INT64:
        case GGUF_TYPE_FLOAT64: return 8u;
        default:                return 0u;
    }
}

static int skip_gguf_value_depth(gguf_cursor_t *c, uint32_t vtype, uint32_t depth) {
    if (!c || depth > KONT_GGUF_MAX_ARRAY_DEPTH || c->pos > c->size) return 0;
    if (vtype == GGUF_TYPE_STRING) {
        uint64_t len = 0;
        if (!rd_u64(c, &len) || !kont_gguf_cursor_can_advance(c->pos, c->size, len)) return 0;
        c->pos += (size_t)len;
        return 1;
    }
    if (vtype == GGUF_TYPE_ARRAY) {
        uint32_t elem_type = 0;
        uint64_t count = 0;
        if (!rd_u32(c, &elem_type) || !rd_u64(c, &count)) return 0;
        size_t ssz = gguf_scalar_size(elem_type);
        if (ssz > 0u) {
            if (count > (uint64_t)((c->size - c->pos) / ssz)) return 0;
            c->pos += (size_t)count * ssz;
            return 1;
        }
        if (count > (uint64_t)(c->size - c->pos)) return 0;
        for (uint64_t i = 0; i < count; ++i) {
            if (!skip_gguf_value_depth(c, elem_type, depth + 1u)) return 0;
        }
        return 1;
    }
    size_t sz = gguf_scalar_size(vtype);
    if (sz == 0u || !kont_gguf_cursor_can_advance(c->pos, c->size, (uint64_t)sz)) return 0;
    c->pos += sz;
    return 1;
}

static int skip_gguf_value(gguf_cursor_t *c, uint32_t vtype) {
    return skip_gguf_value_depth(c, vtype, 0u);
}

static int rd_gguf_uint_scalar(gguf_cursor_t *c, uint32_t vtype, uint64_t *out) {
    if (vtype == GGUF_TYPE_UINT32 || vtype == GGUF_TYPE_INT32) {
        uint32_t v = 0;
        if (!rd_u32(c, &v)) return 0;
        *out = (uint64_t)v;
        return 1;
    }
    if (vtype == GGUF_TYPE_UINT64 || vtype == GGUF_TYPE_INT64) return rd_u64(c, out);
    if (vtype == GGUF_TYPE_UINT16 || vtype == GGUF_TYPE_INT16) {
        uint16_t v = 0;
        if (!rd_bytes(c, &v, 2u)) return 0;
        *out = (uint64_t)v;
        return 1;
    }
    if (vtype == GGUF_TYPE_UINT8 || vtype == GGUF_TYPE_INT8 || vtype == GGUF_TYPE_BOOL) {
        uint8_t v = 0;
        if (!rd_bytes(c, &v, 1u)) return 0;
        *out = (uint64_t)v;
        return 1;
    }
    return 0;
}

typedef struct {
    char         name[128];
    uint32_t     n_dims;
    uint64_t     dims[4];
    uint32_t     ggml_type;
    kont_dtype_t kont_dtype;
    uint64_t     offset;
} gguf_tensor_desc_t;

static const gguf_tensor_desc_t *find_gguf_tensor(const gguf_tensor_desc_t *ts, uint64_t n, const char *name) {
    for (uint64_t i = 0; i < n; ++i) {
        if (strcmp(ts[i].name, name) == 0) return &ts[i];
    }
    return NULL;
}

static int load_gguf_vec_f32(float *dst, uint32_t count, const gguf_tensor_desc_t *td,
                             const uint8_t *data_base, size_t data_size) {
    if (!dst || !td) return 0;
    if (td->offset >= data_size) return 0;
    const uint8_t *src = data_base + td->offset;
    size_t rem = data_size - (size_t)td->offset;
    if (td->kont_dtype == KONT_DTYPE_F32) {
        if (rem < (size_t)count * 4u) return 0;
        memcpy(dst, src, (size_t)count * 4u);
        return 1;
    }
    if (td->kont_dtype == KONT_DTYPE_F16) {
        if (rem < (size_t)count * 2u) return 0;
        const uint16_t *h = (const uint16_t *)src;
        for (uint32_t i = 0; i < count; ++i) dst[i] = kont_f16_to_f32(h[i]);
        return 1;
    }
    if (td->kont_dtype == KONT_DTYPE_BF16) {
        if (rem < (size_t)count * 2u) return 0;
        const uint16_t *b = (const uint16_t *)src;
        for (uint32_t i = 0; i < count; ++i) dst[i] = kont_bf16_to_f32(b[i]);
        return 1;
    }
    return 0;
}

/* Convert standard GGML interleaved Q4_0 (18B/32: f16 d + 16B lo/hi nibbles) into
 * Kontinuum's 16B-aligned split-SoA Q4_0 layout for Metal 5-tile 0-ULP GEMM. */
static uint8_t *unpack_ggml_q4_0_to_soa(const uint8_t *src, size_t avail, uint32_t rows, uint32_t cols) {
    if ((cols & 31u) != 0u) return NULL;
    uint32_t nb = cols / 32u;
    size_t need = (size_t)rows * nb * 18u;
    if (avail < need) return NULL;
    size_t out_bytes = kont_q4_matrix_bytes(rows, cols);
    uint8_t *dst = kont_alloc_aligned_u8(out_bytes);
    if (!dst) return NULL;
    size_t qs_off = kont_q4_qs_bytes(rows, cols);
    uint32_t *qs_u32 = (uint32_t *)dst;
    uint16_t *scales = (uint16_t *)(dst + qs_off);

    for (uint32_t r = 0; r < rows; ++r) {
        for (uint32_t b = 0; b < nb; ++b) {
            const uint8_t *blk = src + ((size_t)r * nb + b) * 18u;
            uint16_t d16 = 0;
            memcpy(&d16, blk, 2u);
            scales[(size_t)r * nb + b] = d16;
            const uint8_t *q = blk + 2u;
            uint8_t nibs[32];
            for (uint32_t i = 0; i < 16u; ++i) {
                nibs[i]       = q[i] & 0xFu;
                nibs[i + 16u] = q[i] >> 4u;
            }
            uint32_t *out4 = qs_u32 + ((size_t)r * nb + b) * 4u;
            for (uint32_t w = 0; w < 4u; ++w) {
                uint32_t packed = 0u;
                for (uint32_t j = 0; j < 8u; ++j) {
                    packed |= ((uint32_t)(nibs[w * 8u + j] & 0xFu)) << (j * 4u);
                }
                out4[w] = packed;
            }
        }
    }
    return dst;
}

/* Bind one 2D matrix (or 3D stacked view `[cols, d1, d2]` with `d1*d2 == rows`)
 * from zero-copy GGUF mmap into `kont_weight_tensor_t` with fail-closed shape check. */
static int bind_gguf_matrix(kont_weight_tensor_t *wt, const gguf_tensor_desc_t *td,
                            uint32_t rows, uint32_t cols,
                            const uint8_t *data_base, size_t data_size) {
    if (!wt || !td || td->offset >= data_size) return 0;
    if (td->n_dims == 2u) {
        if (td->dims[0] != (uint64_t)cols || td->dims[1] != (uint64_t)rows) return 0;
    } else if (td->n_dims == 3u) {
        uint64_t prod = 0u;
        if (td->dims[0] != (uint64_t)cols ||
            !kont_mul_u64_checked(td->dims[1], td->dims[2], &prod) ||
            prod != (uint64_t)rows) return 0;
    } else {
        return 0;
    }
    const uint8_t *src = data_base + td->offset;
    size_t rem = data_size - (size_t)td->offset;
    if (td->kont_dtype == KONT_DTYPE_Q4_0) {
        uint8_t *soa = unpack_ggml_q4_0_to_soa(src, rem, rows, cols);
        if (!soa) return 0;
        wt->data     = soa;
        wt->byte_len = kont_q4_matrix_bytes(rows, cols);
        wt->rows     = rows;
        wt->cols     = cols;
        wt->dtype    = KONT_DTYPE_Q4_0;
        wt->owned    = 1u;
        return 1;
    }
    size_t need = kont_dtype_matrix_bytes(td->kont_dtype, rows, cols);
    if (need == 0u || rem < need) return 0;
    /* True zero-copy view directly into POSIX mmap (ADR-0023, Lean Thm 108). */
    wt->data     = src;
    wt->byte_len = need;
    wt->rows     = rows;
    wt->cols     = cols;
    wt->dtype    = td->kont_dtype;
    wt->owned    = 0u;
    return 1;
}

/* Fail-closed 3D stacked `[cols, rows_per_exp, n_experts]` OR flat 2D
 * `[cols, n_experts * rows_per_exp]` expert tensor binder (ADR-0023). */
static int bind_gguf_expert_tensor(kont_weight_tensor_t *wt, const gguf_tensor_desc_t *td,
                                   uint32_t n_experts, uint32_t rows_per_exp, uint32_t cols,
                                   const uint8_t *data_base, size_t data_size) {
    if (!td || n_experts == 0u || rows_per_exp == 0u || cols == 0u) return 0;
    uint32_t total_rows = 0u;
    if (!kont_mul_u32_checked(n_experts, rows_per_exp, &total_rows)) return 0;
    if (td->n_dims == 3u) {
        if (td->dims[0] != (uint64_t)cols ||
            td->dims[1] != (uint64_t)rows_per_exp ||
            td->dims[2] != (uint64_t)n_experts) {
            return 0;
        }
    } else if (td->n_dims != 2u ||
               td->dims[0] != (uint64_t)cols ||
               td->dims[1] != (uint64_t)total_rows) {
        return 0;
    }
    return bind_gguf_matrix(wt, td, total_rows, cols, data_base, data_size);
}

/* Adapt merged frontier `blk.L.attn_kv_b.weight` (`[r_kv, n_heads*(d_nope + d_v)]`
 * or 3D `[r_kv, d_nope + d_v, n_heads]`) into quantized `wt_uk` & `wt_uv` with
 * zero dequantization loss (ADR-0023, Lean Thm 109). */
static int split_merged_kv_b_tensor(kont_weight_tensor_t *wt_uk, kont_weight_tensor_t *wt_uv,
                                    const gguf_tensor_desc_t *td,
                                    uint32_t n_heads, uint32_t d_nope, uint32_t d_v, uint32_t r_kv,
                                    const uint8_t *data_base, size_t data_size) {
    if (!wt_uk || !wt_uv || !td || td->offset >= data_size) return 0;
    uint32_t hd_tot = d_nope + d_v;
    int shape_ok =
        (td->n_dims == 2u && td->dims[0] == (uint64_t)r_kv && td->dims[1] == (uint64_t)n_heads * hd_tot) ||
        (td->n_dims == 3u && td->dims[0] == (uint64_t)r_kv && td->dims[1] == (uint64_t)hd_tot && td->dims[2] == (uint64_t)n_heads);
    if (!shape_ok) return 0;

    const uint8_t *src = data_base + td->offset;
    size_t rem = data_size - (size_t)td->offset;
    uint32_t uk_rows = n_heads * d_nope;
    uint32_t uv_rows = n_heads * d_v;

    if (td->kont_dtype == KONT_DTYPE_Q4_0) {
        if ((r_kv & 31u) != 0u) return 0;
        size_t row_b = (size_t)(r_kv / 32u) * 18u;
        size_t tot_b = (size_t)n_heads * hd_tot * row_b;
        if (rem < tot_b) return 0;
        uint8_t *raw_uk = (uint8_t *)malloc((size_t)uk_rows * row_b);
        uint8_t *raw_uv = (uint8_t *)malloc((size_t)uv_rows * row_b);
        if (!raw_uk || !raw_uv) { free(raw_uk); free(raw_uv); return 0; }
        for (uint32_t h = 0u; h < n_heads; ++h) {
            const uint8_t *hsrc = src + (size_t)h * hd_tot * row_b;
            memcpy(raw_uk + (size_t)h * d_nope * row_b, hsrc, (size_t)d_nope * row_b);
            memcpy(raw_uv + (size_t)h * d_v    * row_b, hsrc + (size_t)d_nope * row_b, (size_t)d_v * row_b);
        }
        uint8_t *soa_uk = unpack_ggml_q4_0_to_soa(raw_uk, (size_t)uk_rows * row_b, uk_rows, r_kv);
        uint8_t *soa_uv = unpack_ggml_q4_0_to_soa(raw_uv, (size_t)uv_rows * row_b, uv_rows, r_kv);
        free(raw_uk);
        free(raw_uv);
        if (!soa_uk || !soa_uv) { free(soa_uk); free(soa_uv); return 0; }
        wt_uk->data = soa_uk; wt_uk->byte_len = kont_q4_matrix_bytes(uk_rows, r_kv);
        wt_uk->rows = uk_rows; wt_uk->cols = r_kv; wt_uk->dtype = KONT_DTYPE_Q4_0; wt_uk->owned = 1u;
        wt_uv->data = soa_uv; wt_uv->byte_len = kont_q4_matrix_bytes(uv_rows, r_kv);
        wt_uv->rows = uv_rows; wt_uv->cols = r_kv; wt_uv->dtype = KONT_DTYPE_Q4_0; wt_uv->owned = 1u;
        return 1;
    }

    size_t row_b = kont_dtype_matrix_bytes(td->kont_dtype, 1u, r_kv);
    size_t tot_b = (size_t)n_heads * hd_tot * row_b;
    if (row_b == 0u || rem < tot_b) return 0;
    uint8_t *dst_uk = kont_alloc_aligned_u8((size_t)uk_rows * row_b);
    uint8_t *dst_uv = kont_alloc_aligned_u8((size_t)uv_rows * row_b);
    if (!dst_uk || !dst_uv) { free(dst_uk); free(dst_uv); return 0; }
    for (uint32_t h = 0u; h < n_heads; ++h) {
        const uint8_t *hsrc = src + (size_t)h * hd_tot * row_b;
        memcpy(dst_uk + (size_t)h * d_nope * row_b, hsrc, (size_t)d_nope * row_b);
        memcpy(dst_uv + (size_t)h * d_v    * row_b, hsrc + (size_t)d_nope * row_b, (size_t)d_v * row_b);
    }
    wt_uk->data = dst_uk; wt_uk->byte_len = (size_t)uk_rows * row_b;
    wt_uk->rows = uk_rows; wt_uk->cols = r_kv; wt_uk->dtype = td->kont_dtype; wt_uk->owned = 1u;
    wt_uv->data = dst_uv; wt_uv->byte_len = (size_t)uv_rows * row_b;
    wt_uv->rows = uv_rows; wt_uv->cols = r_kv; wt_uv->dtype = td->kont_dtype; wt_uv->owned = 1u;
    return 1;
}

#endif /* KONT_GGUF_TENSORS_H */
