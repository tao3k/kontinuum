/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Zero-Copy POSIX `mmap` GGUF v2/v3 Reader, Orthogonal Frontier Metadata
 * Decoder (GQA / QK-Norm / MLA / DSA Sparse-MLA / Sparse MoE 3D Stacked
 * `[K, N, E]` Experts & Merged `attn_kv_b.weight`), and Format Registry
 * Plugin (ADR-0006, ADR-0020 & ADR-0023).
 */

#include "gguf_internal.h"
#include "kont_container_bounds.h"

#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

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

#include "gguf_qwen35.h"

static kont_model_t *gguf_load_model(const char *path, const kont_model_load_opts_t *opts) {
    if (!path || !opts || opts->tokens_per_block == 0u) return NULL;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size < 32) { close(fd); return NULL; }
    size_t file_size = (size_t)st.st_size;
    void *mapped = mmap(NULL, file_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (mapped == MAP_FAILED) return NULL;

    gguf_cursor_t cur = { (const uint8_t *)mapped, file_size, 0u };
    uint32_t magic = 0, version = 0;
    uint64_t tensor_count = 0, kv_count = 0;
    if (!rd_u32(&cur, &magic) || magic != KONT_GGUF_MAGIC ||
        !rd_u32(&cur, &version) || (version != 2u && version != 3u) ||
        !rd_u64(&cur, &tensor_count) || !rd_u64(&cur, &kv_count) ||
        tensor_count == 0u || tensor_count > KONT_GGUF_MAX_TENSOR_COUNT ||
        kv_count > KONT_GGUF_MAX_KV_COUNT) {
        munmap(mapped, file_size);
        return NULL;
    }

    char arch[32] = "llama";
    char gname[128] = "";
    uint32_t n_layers = 0, hidden_dim = 0, n_heads = 0, n_kv_heads = 0, ffn_dim = 0, vocab_size = 0;
    uint32_t mla_kv_lora_rank = 0, mla_qk_nope_dim = 0, mla_qk_rope_dim = 0, mla_sparse_topk = 0;
    uint32_t ssm_n_heads = 0, ssm_n_k_heads = 0, ssm_head_k_dim = 0, ssm_head_v_dim = 0, ssm_conv_kernel = 0;
    uint32_t ssm_inner_size = 0, full_attn_interval = 0, explicit_head_dim = 0, rope_dim = 0;
    char    *ssm_layer_kinds_str = NULL;
    gguf_prism_hadamard_meta_t hadamard_meta;
    memset(&hadamard_meta, 0, sizeof(hadamard_meta));
    uint32_t n_routed_experts = 0, n_experts_per_tok = 0, moe_ffn_dim = 0, shared_ffn_dim = 0, moe_routing_kind = 0;
    int      has_rope_neox = 0;
    uint32_t rope_neox_val = 0;
    uint32_t alignment = 32u;
    float rms_eps = 1e-6f, rope_theta = 10000.0f;

    char key[160];
    for (uint64_t i = 0; i < kv_count; ++i) {
        uint32_t vtype = 0;
        if (!rd_str(&cur, key, sizeof(key)) || !rd_u32(&cur, &vtype)) {
            munmap(mapped, file_size);
            return NULL;
        }
        if (strcmp(key, "general.architecture") == 0 && vtype == GGUF_TYPE_STRING) {
            if (!rd_str(&cur, arch, sizeof(arch))) { munmap(mapped, file_size); return NULL; }
            continue;
        }
        if (strcmp(key, "general.name") == 0 && vtype == GGUF_TYPE_STRING) {
            if (!rd_str(&cur, gname, sizeof(gname))) { munmap(mapped, file_size); return NULL; }
            continue;
        }
        if (strcmp(key, "general.alignment") == 0) {
            uint64_t v = 32u;
            if (!rd_gguf_uint_scalar(&cur, vtype, &v) ||
                v == 0u || v > 4096u || (v & (v - 1u)) != 0u) {
                gguf_prism_meta_free(&hadamard_meta);
                free(ssm_layer_kinds_str);
                munmap(mapped, file_size);
                return NULL;
            }
            alignment = (uint32_t)v;
            continue;
        }
        if (strcmp(key, "tokenizer.ggml.tokens") == 0 && vtype == GGUF_TYPE_ARRAY) {
            uint32_t et = 0; uint64_t cnt = 0;
            if (!rd_u32(&cur, &et) || !rd_u64(&cur, &cnt)) { munmap(mapped, file_size); return NULL; }
            if (cnt > 0u) vocab_size = (uint32_t)cnt;
            for (uint64_t j = 0; j < cnt; ++j) {
                if (!skip_gguf_value(&cur, et)) { munmap(mapped, file_size); return NULL; }
            }
            continue;
        }
        const char *dot = strchr(key, '.');
        if (dot) {
            const char *suf = dot + 1;
            if (strcmp(suf, "block_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_layers = (uint32_t)v; continue;
            }
            if (strcmp(suf, "embedding_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                hidden_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.head_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.head_count_kv") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_kv_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "feed_forward_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                ffn_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "vocab_size") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                vocab_size = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.layer_norm_rms_epsilon") == 0 && vtype == GGUF_TYPE_FLOAT32) {
                if (!rd_f32(&cur, &rms_eps)) { munmap(mapped, file_size); return NULL; }
                continue;
            }
            if (strcmp(suf, "rope.freq_base") == 0 && vtype == GGUF_TYPE_FLOAT32) {
                if (!rd_f32(&cur, &rope_theta)) { munmap(mapped, file_size); return NULL; }
                continue;
            }
            if (strcmp(suf, "rope.neox") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                has_rope_neox = 1; rope_neox_val = v ? 1u : 0u; continue;
            }
            if (strcmp(suf, "attention.kv_lora_rank") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                mla_kv_lora_rank = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.qk_nope_head_dim") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                mla_qk_nope_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.qk_rope_head_dim") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                mla_qk_rope_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "attention.sparse_topk_blocks") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                mla_sparse_topk = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_routed_experts = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_used_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                n_experts_per_tok = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_feed_forward_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                moe_ffn_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_shared_feed_forward_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { munmap(mapped, file_size); return NULL; }
                shared_ffn_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "expert_routing_kind") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                moe_routing_kind = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.head_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_n_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.head_k_dim") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_head_k_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.head_v_dim") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_head_v_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.conv_kernel") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_conv_kernel = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.layer_kinds") == 0 && vtype == GGUF_TYPE_STRING) {
                free(ssm_layer_kinds_str);
                ssm_layer_kinds_str = rd_str_alloc(&cur);
                if (!ssm_layer_kinds_str) { gguf_prism_meta_free(&hadamard_meta); munmap(mapped, file_size); return NULL; }
                continue;
            }
            if (strcmp(suf, "attention.key_length") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                explicit_head_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "rope.dimension_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                rope_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "full_attention_interval") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                full_attn_interval = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.group_count") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_n_k_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.time_step_rank") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                if (ssm_n_heads == 0u) ssm_n_heads = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.state_size") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                if (ssm_head_k_dim == 0u) ssm_head_k_dim = (uint32_t)v; continue;
            }
            if (strcmp(suf, "ssm.inner_size") == 0) {
                uint64_t v = 0; if (!rd_gguf_uint_scalar(&cur, vtype, &v)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
                ssm_inner_size = (uint32_t)v; continue;
            }
        }
        int hm_rc = gguf_try_parse_prism_hadamard_kv(&cur, key, vtype, &hadamard_meta);
        if (hm_rc < 0) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
        if (hm_rc > 0) continue;
        if (!skip_gguf_value(&cur, vtype)) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
    }

    gguf_tensor_desc_t *ts = (gguf_tensor_desc_t *)calloc((size_t)tensor_count, sizeof(gguf_tensor_desc_t));
    if (!ts) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); munmap(mapped, file_size); return NULL; }
    for (uint64_t i = 0; i < tensor_count; ++i) {
        if (!rd_str(&cur, ts[i].name, sizeof(ts[i].name)) ||
            !rd_u32(&cur, &ts[i].n_dims) || ts[i].n_dims == 0u || ts[i].n_dims > 4u) {
            gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
        }
        for (uint32_t d = 0; d < ts[i].n_dims; ++d) {
            if (!rd_u64(&cur, &ts[i].dims[d])) {
                gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
            }
        }
        if (!rd_u32(&cur, &ts[i].ggml_type) || !rd_u64(&cur, &ts[i].offset) ||
            !ggml_type_to_kont_dtype(ts[i].ggml_type, &ts[i].kont_dtype)) {
            gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
        }
    }

    size_t data_off = 0u;
    if (!kont_gguf_align_data_offset(cur.pos, (uint64_t)alignment, file_size, &data_off)) {
        gguf_prism_meta_free(&hadamard_meta);
        free(ssm_layer_kinds_str);
        free(ts);
        munmap(mapped, file_size);
        return NULL;
    }
    const uint8_t *data_base = (const uint8_t *)mapped + data_off;
    size_t data_size = file_size - data_off;

    const gguf_tensor_desc_t *td_emb = find_gguf_tensor(ts, tensor_count, "token_embd.weight");
    if (vocab_size == 0u && td_emb && td_emb->n_dims >= 2u) vocab_size = (uint32_t)td_emb->dims[1];
    if (n_kv_heads == 0u) n_kv_heads = n_heads;

    if (ssm_n_heads > 0u && ssm_head_v_dim == 0u && ssm_inner_size > 0u && (ssm_inner_size % ssm_n_heads) == 0u) {
        ssm_head_v_dim = ssm_inner_size / ssm_n_heads;
    }
    if (ssm_n_heads > 0u && !ssm_layer_kinds_str && full_attn_interval > 0u && n_layers > 0u) {
        ssm_layer_kinds_str = (char *)malloc((size_t)n_layers + 1u);
        if (ssm_layer_kinds_str) {
            for (uint32_t l = 0u; l < n_layers; ++l) {
                ssm_layer_kinds_str[l] = (((l + 1u) % full_attn_interval) == 0u) ? 'A' : 'S';
            }
            ssm_layer_kinds_str[n_layers] = '\0';
        }
    }

    const int is_mla = (mla_kv_lora_rank > 0u);
    const int is_ssm = (ssm_n_heads > 0u);
    const int is_moe = (n_routed_experts > 0u);
    const int is_qwen35 = (strcmp(arch, "qwen35") == 0);
    /* Fail-closed metadata soundness checks (Lean Thms 99 & 111; Quint Specs #28 & #31) */
    if (is_mla && is_ssm) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL; }
    if (mla_sparse_topk == 1u) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL; }
    if (is_mla && (mla_qk_nope_dim == 0u || mla_qk_rope_dim == 0u || (mla_qk_rope_dim % 2u) != 0u)) {
        gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
    }
    if (is_ssm && (ssm_head_k_dim == 0u || ssm_head_v_dim == 0u || ssm_conv_kernel < 2u ||
                   !ssm_layer_kinds_str || strlen(ssm_layer_kinds_str) != (size_t)n_layers)) {
        gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
    }
    if (is_moe && (n_experts_per_tok == 0u || n_experts_per_tok > n_routed_experts ||
                   moe_ffn_dim == 0u || moe_routing_kind > (uint32_t)KONT_MOE_ROUTE_SIGMOID_BIAS)) {
        gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL;
    }
    if (ffn_dim == 0u && is_moe) ffn_dim = moe_ffn_dim;

    kont_model_t *m = kont_alloc_empty_model_ex(n_layers, hidden_dim, n_heads, n_kv_heads,
                                                explicit_head_dim,
                                                ffn_dim, vocab_size, opts->tokens_per_block);
    if (!m) { gguf_prism_meta_free(&hadamard_meta); free(ssm_layer_kinds_str); free(ts); munmap(mapped, file_size); return NULL; }
    m->mmap_base   = mapped;
    m->mmap_size   = file_size;
    if (path && path[0]) {
        size_t plen = strlen(path) + 1u;
        m->source_path = (char *)malloc(plen);
        if (m->source_path) memcpy(m->source_path, path, plen);
    }
    m->rms_eps    = rms_eps;
    m->rope_theta = rope_theta;
    m->rope_dim   = rope_dim;
    m->rope_neox  = has_rope_neox ? rope_neox_val
                                  : ((strcmp(arch, "qwen2") == 0 || strcmp(arch, "qwen3") == 0 || strcmp(arch, "qwen3next") == 0 || is_qwen35) ? 1u : 0u);
    snprintf(m->arch_name, sizeof(m->arch_name), "%s", arch);
    if (gname[0] != '\0') {
        snprintf(m->model_name, sizeof(m->model_name), "%s", gname);
    } else {
        snprintf(m->model_name, sizeof(m->model_name), "%s-%uL-%ud", arch, n_layers, hidden_dim);
    }
    if (is_mla) {
        m->state_kind             = (uint32_t)KONT_STATE_MLA_LATENT;
        m->mla_kv_lora_rank       = mla_kv_lora_rank;
        m->mla_qk_nope_dim        = mla_qk_nope_dim;
        m->mla_qk_rope_dim        = mla_qk_rope_dim;
        m->mla_v_head_dim         = hidden_dim / n_heads;
        m->mla_latent_dim         = mla_kv_lora_rank + mla_qk_rope_dim;
        m->mla_sparse_topk_blocks = mla_sparse_topk;
    }
    if (is_ssm) {
        m->state_kind           = (uint32_t)KONT_STATE_SSM_SNAPSHOT;
        m->ssm_n_heads          = ssm_n_heads;
        m->ssm_n_k_heads        = (ssm_n_k_heads > 0u) ? ssm_n_k_heads : ssm_n_heads;
        m->ssm_head_k_dim       = ssm_head_k_dim;
        m->ssm_head_v_dim       = ssm_head_v_dim;
        m->ssm_conv_kernel      = ssm_conv_kernel;
        m->ssm_q_scale_inv_sqrt = is_qwen35 ? 1u : 0u;
        m->layer_kinds     = (uint8_t *)calloc(n_layers, sizeof(uint8_t));
        uint32_t n_ssm_chk = 0u;
        int sched_ok = (m->layer_kinds != NULL);
        for (uint32_t l = 0u; sched_ok && l < n_layers; ++l) {
            char c = ssm_layer_kinds_str[l];
            if (c == 'S' || c == 's') {
                m->layer_kinds[l] = (uint8_t)KONT_LAYER_DELTANET_SSM;
                n_ssm_chk++;
            } else if (c == 'A' || c == 'a') {
                m->layer_kinds[l] = (uint8_t)KONT_LAYER_ATTN_GQA;
            } else {
                sched_ok = 0;
            }
        }
        free(ssm_layer_kinds_str);
        ssm_layer_kinds_str = NULL;
        if (!sched_ok || n_ssm_chk == 0u) {
            free(ts); kont_model_destroy(m); return NULL;
        }
    }
    free(ssm_layer_kinds_str);
    if (is_moe) {
        m->n_routed_experts   = n_routed_experts;
        m->n_experts_per_tok  = n_experts_per_tok;
        m->moe_ffn_dim        = moe_ffn_dim;
        m->shared_ffn_dim     = shared_ffn_dim;
        m->moe_norm_topk_prob = 1u;
        m->moe_routing_kind   = moe_routing_kind;
    }

    const gguf_tensor_desc_t *td_norm = find_gguf_tensor(ts, tensor_count, "output_norm.weight");
    const gguf_tensor_desc_t *td_out  = find_gguf_tensor(ts, tensor_count, "output.weight");
    m->rms_final = kont_alloc_aligned_f32(hidden_dim);

    int ok = (td_emb && td_norm && m->rms_final &&
              bind_gguf_matrix(&m->wt_tok_embed, td_emb, vocab_size, hidden_dim, data_base, data_size) &&
              load_gguf_vec_f32(m->rms_final, hidden_dim, td_norm, data_base, data_size));
    if (ok) {
        if (td_out) {
            ok = bind_gguf_matrix(&m->wt_lm_head, td_out, vocab_size, hidden_dim, data_base, data_size);
            m->tie_word_embeddings = 0u;
        } else {
            m->wt_lm_head = m->wt_tok_embed;
            m->wt_lm_head.owned = 0u;
            m->tie_word_embeddings = 1u;
        }
    }

    kont_dtype_t primary_dtype = KONT_DTYPE_F16;
    const uint32_t q_hd     = mla_qk_nope_dim + mla_qk_rope_dim;
    const uint32_t q_dim    = kont_model_q_dim(m);
    const uint32_t ssm_nk   = kont_model_ssm_n_k_heads(m);
    const uint32_t ssm_dk   = ssm_nk * ssm_head_k_dim;
    const uint32_t ssm_dv   = ssm_n_heads * ssm_head_v_dim;
    const uint32_t ssm_dqkv = 2u * ssm_dk + ssm_dv;
    char tname[128];
    for (uint32_t l = 0; ok && l < n_layers; ++l) {
        kont_layer_weights_t *lw = &m->layers[l];
        const int is_ssm_layer = (is_ssm && m->layer_kinds[l] == (uint8_t)KONT_LAYER_DELTANET_SSM);
        lw->rms_att = kont_alloc_aligned_f32(hidden_dim);
        lw->rms_ffn = kont_alloc_aligned_f32(hidden_dim);
        if (!lw->rms_att || !lw->rms_ffn) { ok = 0; break; }

        snprintf(tname, sizeof(tname), "blk.%u.attn_norm.weight", l);
        if (!load_gguf_vec_f32(lw->rms_att, hidden_dim, find_gguf_tensor(ts, tensor_count, tname), data_base, data_size)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "blk.%u.ffn_norm.weight", l);
        const gguf_tensor_desc_t *td_ffn_n = find_gguf_tensor(ts, tensor_count, tname);
        if (!td_ffn_n) {
            snprintf(tname, sizeof(tname), "blk.%u.post_attention_norm.weight", l);
            td_ffn_n = find_gguf_tensor(ts, tensor_count, tname);
        }
        if (!load_gguf_vec_f32(lw->rms_ffn, hidden_dim, td_ffn_n, data_base, data_size)) { ok = 0; break; }
        snprintf(tname, sizeof(tname), "blk.%u.attn_output.weight", l);
        const gguf_tensor_desc_t *td_wo = find_gguf_tensor(ts, tensor_count, tname);
        if (!td_wo && is_ssm_layer) {
            snprintf(tname, sizeof(tname), "blk.%u.ssm_out.weight", l);
            td_wo = find_gguf_tensor(ts, tensor_count, tname);
        }
        if (!bind_gguf_matrix(&lw->wt_o, td_wo, hidden_dim, is_ssm_layer ? ssm_dv : q_dim, data_base, data_size)) { ok = 0; break; }
        if (l == 0u) primary_dtype = lw->wt_o.dtype;

        if (is_ssm_layer) {
            lw->ssm_conv_w = kont_alloc_aligned_f32((size_t)ssm_dqkv * ssm_conv_kernel);
            lw->ssm_a_bias = kont_alloc_aligned_f32(ssm_n_heads);
            lw->ssm_norm_w = kont_alloc_aligned_f32(ssm_head_v_dim);
            if (!lw->ssm_conv_w || !lw->ssm_a_bias || !lw->ssm_norm_w) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ssm_qkv.weight", l);
            const gguf_tensor_desc_t *td_qkv = find_gguf_tensor(ts, tensor_count, tname);
            if (!td_qkv) { snprintf(tname, sizeof(tname), "blk.%u.attn_qkv.weight", l); td_qkv = find_gguf_tensor(ts, tensor_count, tname); }
            if (!bind_gguf_matrix(&lw->wt_ssm_qkv, td_qkv, ssm_dqkv, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ssm_z.weight", l);
            const gguf_tensor_desc_t *td_z = find_gguf_tensor(ts, tensor_count, tname);
            if (!td_z) { snprintf(tname, sizeof(tname), "blk.%u.attn_gate.weight", l); td_z = find_gguf_tensor(ts, tensor_count, tname); }
            if (!bind_gguf_matrix(&lw->wt_ssm_z, td_z, ssm_dv, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ssm_a.weight", l);
            const gguf_tensor_desc_t *td_a = find_gguf_tensor(ts, tensor_count, tname);
            if (!td_a) { snprintf(tname, sizeof(tname), "blk.%u.ssm_alpha.weight", l); td_a = find_gguf_tensor(ts, tensor_count, tname); }
            if (!bind_gguf_matrix(&lw->wt_ssm_a, td_a, ssm_n_heads, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ssm_b.weight", l);
            const gguf_tensor_desc_t *td_b = find_gguf_tensor(ts, tensor_count, tname);
            if (!td_b) { snprintf(tname, sizeof(tname), "blk.%u.ssm_beta.weight", l); td_b = find_gguf_tensor(ts, tensor_count, tname); }
            if (!bind_gguf_matrix(&lw->wt_ssm_b, td_b, ssm_n_heads, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ssm_conv1d.weight", l);
            if (!load_gguf_vec_f32(lw->ssm_conv_w, ssm_dqkv * ssm_conv_kernel, find_gguf_tensor(ts, tensor_count, tname), data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ssm_a.bias", l);
            const gguf_tensor_desc_t *td_ab = find_gguf_tensor(ts, tensor_count, tname);
            if (!td_ab) { snprintf(tname, sizeof(tname), "blk.%u.ssm_dt.bias", l); td_ab = find_gguf_tensor(ts, tensor_count, tname); }
            if (!load_gguf_vec_f32(lw->ssm_a_bias, ssm_n_heads, td_ab, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ssm_a", l);
            const gguf_tensor_desc_t *td_as = find_gguf_tensor(ts, tensor_count, tname);
            if (td_as) {
                lw->ssm_a_scale = kont_alloc_aligned_f32(ssm_n_heads);
                if (!lw->ssm_a_scale || !load_gguf_vec_f32(lw->ssm_a_scale, ssm_n_heads, td_as, data_base, data_size)) { ok = 0; break; }
            }
            snprintf(tname, sizeof(tname), "blk.%u.ssm_norm.weight", l);
            if (!load_gguf_vec_f32(lw->ssm_norm_w, ssm_head_v_dim, find_gguf_tensor(ts, tensor_count, tname), data_base, data_size)) { ok = 0; break; }
        } else if (is_mla) {
            lw->mla_kv_norm = kont_alloc_aligned_f32(mla_kv_lora_rank);
            if (!lw->mla_kv_norm) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.attn_q.weight", l);
            if (!bind_gguf_matrix(&lw->wt_mla_q, find_gguf_tensor(ts, tensor_count, tname), n_heads * q_hd, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.attn_kv_a_mqa.weight", l);
            if (!bind_gguf_matrix(&lw->wt_mla_dkv, find_gguf_tensor(ts, tensor_count, tname), mla_kv_lora_rank, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.attn_kv_a_layernorm.weight", l);
            if (!load_gguf_vec_f32(lw->mla_kv_norm, mla_kv_lora_rank, find_gguf_tensor(ts, tensor_count, tname), data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.attn_k_rope.weight", l);
            if (!bind_gguf_matrix(&lw->wt_mla_kr, find_gguf_tensor(ts, tensor_count, tname), mla_qk_rope_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.attn_k_b.weight", l);
            const gguf_tensor_desc_t *td_kb = find_gguf_tensor(ts, tensor_count, tname);
            snprintf(tname, sizeof(tname), "blk.%u.attn_v_b.weight", l);
            const gguf_tensor_desc_t *td_vb = find_gguf_tensor(ts, tensor_count, tname);
            if (td_kb && td_vb) {
                if (!bind_gguf_matrix(&lw->wt_mla_uk, td_kb, n_heads * mla_qk_nope_dim, mla_kv_lora_rank, data_base, data_size) ||
                    !bind_gguf_matrix(&lw->wt_mla_uv, td_vb, n_heads * m->mla_v_head_dim, mla_kv_lora_rank, data_base, data_size)) {
                    ok = 0; break;
                }
            } else {
                snprintf(tname, sizeof(tname), "blk.%u.attn_kv_b.weight", l);
                const gguf_tensor_desc_t *td_kvb = find_gguf_tensor(ts, tensor_count, tname);
                if (!split_merged_kv_b_tensor(&lw->wt_mla_uk, &lw->wt_mla_uv, td_kvb,
                                              n_heads, mla_qk_nope_dim, m->mla_v_head_dim,
                                              mla_kv_lora_rank, data_base, data_size)) {
                    ok = 0; break;
                }
            }
        } else {
            snprintf(tname, sizeof(tname), "blk.%u.attn_q.weight", l);
            const gguf_tensor_desc_t *td_q = find_gguf_tensor(ts, tensor_count, tname);
            uint32_t q_rows = q_dim;
            if (td_q && td_q->n_dims == 2u && (uint32_t)td_q->dims[1] == 2u * q_dim) {
                q_rows = 2u * q_dim;
                m->has_attn_q_gate = 1u;
            }
            if (!bind_gguf_matrix(&lw->wt_q, td_q, q_rows, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.attn_k.weight", l);
            if (!bind_gguf_matrix(&lw->wt_k, find_gguf_tensor(ts, tensor_count, tname), m->kv_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.attn_v.weight", l);
            if (!bind_gguf_matrix(&lw->wt_v, find_gguf_tensor(ts, tensor_count, tname), m->kv_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }

            /* Optional QKV bias */
            snprintf(tname, sizeof(tname), "blk.%u.attn_q.bias", l);
            const gguf_tensor_desc_t *tbq = find_gguf_tensor(ts, tensor_count, tname);
            if (tbq) {
                m->has_qkv_bias = 1u;
                lw->bq = kont_alloc_aligned_f32(hidden_dim);
                lw->bk = kont_alloc_aligned_f32(m->kv_dim);
                lw->bv = kont_alloc_aligned_f32(m->kv_dim);
                snprintf(tname, sizeof(tname), "blk.%u.attn_k.bias", l);
                const gguf_tensor_desc_t *tbk = find_gguf_tensor(ts, tensor_count, tname);
                snprintf(tname, sizeof(tname), "blk.%u.attn_v.bias", l);
                const gguf_tensor_desc_t *tbv = find_gguf_tensor(ts, tensor_count, tname);
                if (!lw->bq || !lw->bk || !lw->bv ||
                    !load_gguf_vec_f32(lw->bq, hidden_dim, tbq, data_base, data_size) ||
                    !load_gguf_vec_f32(lw->bk, m->kv_dim, tbk, data_base, data_size) ||
                    !load_gguf_vec_f32(lw->bv, m->kv_dim, tbv, data_base, data_size)) { ok = 0; break; }
            }
            /* Optional per-head QK-RMSNorm */
            snprintf(tname, sizeof(tname), "blk.%u.attn_q_norm.weight", l);
            const gguf_tensor_desc_t *tqn = find_gguf_tensor(ts, tensor_count, tname);
            if (tqn) {
                m->has_qk_norm = 1u;
                lw->q_norm = kont_alloc_aligned_f32(m->head_dim);
                lw->k_norm = kont_alloc_aligned_f32(m->head_dim);
                snprintf(tname, sizeof(tname), "blk.%u.attn_k_norm.weight", l);
                const gguf_tensor_desc_t *tkn = find_gguf_tensor(ts, tensor_count, tname);
                if (!lw->q_norm || !lw->k_norm ||
                    !load_gguf_vec_f32(lw->q_norm, m->head_dim, tqn, data_base, data_size) ||
                    !load_gguf_vec_f32(lw->k_norm, m->head_dim, tkn, data_base, data_size)) { ok = 0; break; }
            }
        }

        if (is_moe) {
            snprintf(tname, sizeof(tname), "blk.%u.ffn_gate_inp.weight", l);
            if (!bind_gguf_matrix(&lw->wt_moe_router, find_gguf_tensor(ts, tensor_count, tname), n_routed_experts, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.exp_probs_b.bias", l);
            const gguf_tensor_desc_t *tbias = find_gguf_tensor(ts, tensor_count, tname);
            if (tbias) {
                lw->moe_router_bias = kont_alloc_aligned_f32(n_routed_experts);
                if (!lw->moe_router_bias ||
                    !load_gguf_vec_f32(lw->moe_router_bias, n_routed_experts, tbias, data_base, data_size)) { ok = 0; break; }
            }
            snprintf(tname, sizeof(tname), "blk.%u.ffn_gate_exps.weight", l);
            if (!bind_gguf_expert_tensor(&lw->wt_moe_gate, find_gguf_tensor(ts, tensor_count, tname), n_routed_experts, moe_ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ffn_up_exps.weight", l);
            if (!bind_gguf_expert_tensor(&lw->wt_moe_up, find_gguf_tensor(ts, tensor_count, tname), n_routed_experts, moe_ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ffn_down_exps.weight", l);
            if (!bind_gguf_expert_tensor(&lw->wt_moe_down, find_gguf_tensor(ts, tensor_count, tname), n_routed_experts, hidden_dim, moe_ffn_dim, data_base, data_size)) { ok = 0; break; }
            if (shared_ffn_dim > 0u) {
                snprintf(tname, sizeof(tname), "blk.%u.ffn_gate_shexp.weight", l);
                if (!bind_gguf_matrix(&lw->wt_moe_sh_gate, find_gguf_tensor(ts, tensor_count, tname), shared_ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "blk.%u.ffn_up_shexp.weight", l);
                if (!bind_gguf_matrix(&lw->wt_moe_sh_up, find_gguf_tensor(ts, tensor_count, tname), shared_ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
                snprintf(tname, sizeof(tname), "blk.%u.ffn_down_shexp.weight", l);
                if (!bind_gguf_matrix(&lw->wt_moe_sh_down, find_gguf_tensor(ts, tensor_count, tname), hidden_dim, shared_ffn_dim, data_base, data_size)) { ok = 0; break; }
            }
        } else {
            snprintf(tname, sizeof(tname), "blk.%u.ffn_gate.weight", l);
            if (!bind_gguf_matrix(&lw->wt_gate, find_gguf_tensor(ts, tensor_count, tname), ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ffn_up.weight", l);
            if (!bind_gguf_matrix(&lw->wt_up, find_gguf_tensor(ts, tensor_count, tname), ffn_dim, hidden_dim, data_base, data_size)) { ok = 0; break; }
            snprintf(tname, sizeof(tname), "blk.%u.ffn_down.weight", l);
            if (!bind_gguf_matrix(&lw->wt_down, find_gguf_tensor(ts, tensor_count, tname), hidden_dim, ffn_dim, data_base, data_size)) { ok = 0; break; }
        }
    }

    m->weight_dtype = (uint32_t)primary_dtype;
    if (ok && hadamard_meta.block_size > 0u) {
        ok = gguf_install_prism_hadamard(m, &hadamard_meta);
        if (ok && is_ssm && m->layers[0].wt_ssm_a.dtype == KONT_DTYPE_F32) {
            m->hadamard_skip_ssm_ab = 1u;
        }
    }
    gguf_prism_meta_free(&hadamard_meta);
    if (ok) {
        /* Optional zero-copy Qwen3.5 / Bonsai MTP head detection (`mtp.fc.weight` etc.).
         * Leaves `m->mtp_head == NULL` cleanly when checkpoint carries no MTP tensors. */
        const gguf_tensor_desc_t *td_mtp_fc = find_gguf_tensor(ts, tensor_count, "mtp.fc.weight");
        if (td_mtp_fc) {
            struct kont_mtp_head *mh = (struct kont_mtp_head *)calloc(1, sizeof(struct kont_mtp_head));
            if (mh) {
                mh->n_mtp_layers = 1u;
                mh->hidden_dim   = hidden_dim;
                const gguf_tensor_desc_t *td_ne = find_gguf_tensor(ts, tensor_count, "mtp.pre_fc_norm_embedding.weight");
                const gguf_tensor_desc_t *td_nh = find_gguf_tensor(ts, tensor_count, "mtp.pre_fc_norm_hidden.weight");
                const gguf_tensor_desc_t *td_nf = find_gguf_tensor(ts, tensor_count, "mtp.norm.weight");
                int mtp_ok = bind_gguf_matrix(&mh->wt_fc, td_mtp_fc, hidden_dim, 2u * hidden_dim, data_base, data_size);
                if (mtp_ok && td_ne) {
                    mh->pre_fc_norm_emb = kont_alloc_aligned_f32(hidden_dim);
                    mtp_ok = (mh->pre_fc_norm_emb && load_gguf_vec_f32(mh->pre_fc_norm_emb, hidden_dim, td_ne, data_base, data_size));
                }
                if (mtp_ok && td_nh) {
                    mh->pre_fc_norm_hid = kont_alloc_aligned_f32(hidden_dim);
                    mtp_ok = (mh->pre_fc_norm_hid && load_gguf_vec_f32(mh->pre_fc_norm_hid, hidden_dim, td_nh, data_base, data_size));
                }
                if (mtp_ok && td_nf) {
                    mh->final_norm = kont_alloc_aligned_f32(hidden_dim);
                    mtp_ok = (mh->final_norm && load_gguf_vec_f32(mh->final_norm, hidden_dim, td_nf, data_base, data_size));
                }
                if (mtp_ok) m->mtp_head = mh;
                else kont_mtp_head_destroy(mh);
            }
        }
    }
    if (ok && is_ssm && !kont_hybrid_ssm_recompute_slab_layout(m)) {
        ok = 0;
    }
    free(ts);
    if (!ok) { kont_model_destroy(m); return NULL; }
    return m;
}

static int32_t gguf_probe(const char *path) {
    if (!path || path[0] == '\0') return 0;
    FILE *fp = fopen(path, "rb");
    if (!fp) return 0;
    uint32_t magic = 0;
    int got = (fread(&magic, 4u, 1u, fp) == 1u);
    fclose(fp);
    return (got && magic == KONT_GGUF_MAGIC) ? 120 : 0;
}

static const kont_format_ops_t g_gguf_format_ops = {
    .kind       = KONT_FORMAT_GGUF,
    .name       = "gguf",
    .probe      = gguf_probe,
    .load_model = gguf_load_model
};

void kont_gguf_format_register(void) {
    kont_format_register(&g_gguf_format_ops);
}
