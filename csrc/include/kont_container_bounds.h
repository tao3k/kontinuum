/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Fail-Closed Zero-Copy Container Bounds & Security Validators
 * (`csrc/include/kont_container_bounds.h`):
 *   Single source of truth for overflow-proof GGUF cursor/alignment/nesting
 *   checks and Safetensors header/span/shard-filename security guards.
 *   Included directly by `gguf.c`, `gguf_vocab.c`, `safetensors.c`,
 *   `safetensors_common.c`, and CBMC harness `container-format-safety-c11`.
 */

#ifndef KONT_CONTAINER_BOUNDS_H
#define KONT_CONTAINER_BOUNDS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_ST_MAX_HEADER_BYTES   (64u * 1024u * 1024u)
#define KONT_GGUF_MAX_KV_COUNT     65536u
#define KONT_GGUF_MAX_TENSOR_COUNT 65536u
#define KONT_GGUF_MAX_ARRAY_DEPTH  8u
#define KONT_FP8_MAX_BLOCK_DIM     65536u

/* Overflow-proof checked unsigned arithmetic helpers. */
static inline int kont_add_u32_checked(uint32_t a, uint32_t b, uint32_t *out) {
    if (!out) return 0;
    if (a > UINT32_MAX - b) return 0;
    *out = a + b;
    return 1;
}

static inline uint32_t kont_ceil_div_u32(uint32_t n, uint32_t d) {
    if (d == 0u || n == 0u) return 0u;
    return 1u + ((n - 1u) / d);
}
static inline int kont_mul_u64_checked(uint64_t a, uint64_t b, uint64_t *out) {
    if (!out) return 0;
    if (a != 0u && b > UINT64_MAX / a) return 0;
    *out = a * b;
    return 1;
}

static inline int kont_mul_u32_checked(uint32_t a, uint32_t b, uint32_t *out) {
    if (!out) return 0;
    uint64_t prod = (uint64_t)a * (uint64_t)b;
    if (prod > (uint64_t)UINT32_MAX) return 0;
    *out = (uint32_t)prod;
    return 1;
}

/* Overflow-proof GGUF cursor bounds check: guarantees `pos + need <= size`
 * without ever evaluating a wrapping addition `pos + need`. */
static inline int kont_gguf_cursor_can_advance(size_t pos, size_t size, uint64_t need) {
    if (pos > size) return 0;
    size_t rem = size - pos;
    if (need > (uint64_t)rem) return 0;
    return 1;
}

/* Strict power-of-2 GGUF `general.alignment` validator & overflow-proof
 * `data_off = align_up(pos, alignment)` computation bounded by `file_size`. */
static inline int kont_gguf_align_data_offset(size_t pos, uint64_t alignment,
                                              size_t file_size, size_t *out_off) {
    if (!out_off || pos > file_size) return 0;
    if (alignment < 1u || alignment > 4096u) return 0;
    if ((alignment & (alignment - 1u)) != 0u) return 0;
    size_t align = (size_t)alignment;
    size_t rem   = pos & (align - 1u);
    size_t pad   = (rem == 0u) ? 0u : (align - rem);
    if (pad > file_size - pos) return 0;
    *out_off = pos + pad;
    return 1;
}

/* Overflow-proof Safetensors v1 header length validation:
 * eliminates `8u + hdr_len` wraparound and `hdr_len + 1u` allocation wrap. */
static inline int kont_st_validate_header_bounds(uint64_t hdr_len, size_t file_size) {
    if (file_size < 16u) return 0;
    if (hdr_len == 0u || hdr_len > (uint64_t)KONT_ST_MAX_HEADER_BYTES) return 0;
    if (hdr_len > (uint64_t)(file_size - 8u)) return 0;
    return 1;
}

/* Overflow-proof Safetensors tensor byte-span validation:
 * verifies `off_start <= off_end <= data_size` and exact `count * elem_bytes`. */
static inline int kont_st_validate_tensor_span(size_t off_start, size_t off_end,
                                               size_t data_size, size_t count,
                                               size_t elem_bytes) {
    if (elem_bytes == 0u) return 0;
    if (off_end < off_start || off_end > data_size) return 0;
    if (count > SIZE_MAX / elem_bytes) return 0;
    size_t expected = count * elem_bytes;
    return ((off_end - off_start) == expected) ? 1 : 0;
}

/* Fail-closed shard filename guard preventing directory traversal from
 * untrusted `model.safetensors.index.json` weight_map values. */
static inline int kont_st_is_safe_shard_filename(const char *fname) {
    if (!fname || fname[0] == '\0' || fname[0] == '.') return 0;
    size_t len = 0u;
    for (size_t i = 0u; fname[i] != '\0'; ++i) {
        unsigned char c = (unsigned char)fname[i];
        if (c < 0x20u || c == 0x7Fu) return 0;
        if (c == '/' || c == '\\') return 0;
        if (c == '.' && fname[i + 1u] == '.') return 0;
        len++;
        if (len >= 250u) return 0;
    }
    return (len > 0u) ? 1 : 0;
}

/* Overflow-proof OCP MXFP4 paired (`*.blocks` + `*.scales`) span validator:
 * verifies `cols % 32 == 0`, checked byte sizes, `b0 <= b1 <= b_data_size`,
 * and `s0 <= s1 <= s_data_size` with exact byte lengths before any mmap read. */
static inline int kont_st_validate_mxfp4_pair(size_t b0, size_t b1, size_t b_data_size,
                                              size_t s0, size_t s1, size_t s_data_size,
                                              uint32_t rows, uint32_t cols) {
    if (rows == 0u || cols == 0u || (cols & 31u) != 0u) return 0;
    if (!kont_st_validate_tensor_span(b0, b1, b_data_size, (size_t)rows, (size_t)(cols >> 1u))) return 0;
    if (!kont_st_validate_tensor_span(s0, s1, s_data_size, (size_t)rows, (size_t)(cols >> 5u))) return 0;
    return 1;
}

/* Overflow-proof 2D block-scaled FP8 scale-grid dimension validator:
 * enforces `1 <= br, bc <= KONT_FP8_MAX_BLOCK_DIM`, wrap-free `ceil_div_u32`,
 * and checked `srows * scols * sizeof(float)` byte capacity. */
static inline int kont_st_validate_fp8_scale_dims(uint32_t rows, uint32_t cols,
                                                  uint32_t br, uint32_t bc,
                                                  uint32_t *out_srows, uint32_t *out_scols,
                                                  size_t *out_count, size_t *out_f32_bytes) {
    if (rows == 0u || cols == 0u) return 0;
    if (br == 0u || bc == 0u || br > KONT_FP8_MAX_BLOCK_DIM || bc > KONT_FP8_MAX_BLOCK_DIM) return 0;
    uint32_t sr = kont_ceil_div_u32(rows, br);
    uint32_t sc = kont_ceil_div_u32(cols, bc);
    uint64_t cnt64 = 0u, bytes64 = 0u;
    if (!kont_mul_u64_checked((uint64_t)sr, (uint64_t)sc, &cnt64) || cnt64 == 0u) return 0;
    if (!kont_mul_u64_checked(cnt64, (uint64_t)sizeof(float), &bytes64)) return 0;
    if (bytes64 > (uint64_t)SIZE_MAX) return 0;
    if (out_srows) *out_srows = sr;
    if (out_scols) *out_scols = sc;
    if (out_count) *out_count = (size_t)cnt64;
    if (out_f32_bytes) *out_f32_bytes = (size_t)bytes64;
    return 1;
}

static inline int kont_parse_pos_u32_bounded(const char *p, const char **end_out,
                                             uint32_t max_val, uint32_t *val_out) {
    if (!p || !val_out) return 0;
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') ++p;
    if (*p < '0' || *p > '9') return 0;
    uint64_t acc = 0u;
    while (*p >= '0' && *p <= '9') {
        acc = acc * 10u + (uint64_t)(*p - '0');
        if (acc > (uint64_t)max_val) return 0;
        ++p;
    }
    if (acc == 0u) return 0;
    *val_out = (uint32_t)acc;
    if (end_out) *end_out = p;
    return 1;
}

/* Fail-closed parser for `config.json` `"weight_block_size": [br, bc]`.
 * Rejects negative values, zeros, values > KONT_FP8_MAX_BLOCK_DIM, and
 * malformed trailing tokens (eliminating `strtoul` negative wraparound). */
static inline int kont_st_parse_fp8_block_size_checked(const char *cfg_json,
                                                       uint32_t *br_out,
                                                       uint32_t *bc_out) {
    if (br_out) *br_out = 0u;
    if (bc_out) *bc_out = 0u;
    if (!cfg_json) return 0;
    const char *key = "\"weight_block_size\"";
    const char *p = cfg_json;
    const char *found = NULL;
    while (*p != '\0') {
        size_t k = 0u;
        while (key[k] != '\0' && p[k] == key[k]) ++k;
        if (key[k] == '\0') { found = p + k; break; }
        ++p;
    }
    if (!found) return 0;
    p = found;
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') ++p;
    if (*p != ':') return 0;
    ++p;
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') ++p;
    if (*p != '[') return 0;
    ++p;
    uint32_t br = 0u, bc = 0u;
    const char *end1 = NULL, *end2 = NULL;
    if (!kont_parse_pos_u32_bounded(p, &end1, KONT_FP8_MAX_BLOCK_DIM, &br)) return 0;
    p = end1;
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') ++p;
    if (*p != ',') return 0;
    ++p;
    if (!kont_parse_pos_u32_bounded(p, &end2, KONT_FP8_MAX_BLOCK_DIM, &bc)) return 0;
    p = end2;
    while (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r') ++p;
    if (*p != ']') return 0;
    if (br_out) *br_out = br;
    if (bc_out) *bc_out = bc;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif /* KONT_CONTAINER_BOUNDS_H */
