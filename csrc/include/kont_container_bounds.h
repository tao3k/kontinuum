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

/* Overflow-proof checked unsigned multiplications. */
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

#ifdef __cplusplus
}
#endif

#endif /* KONT_CONTAINER_BOUNDS_H */
