/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Internal shared struct for Zero-Copy Row `token_embd` & Tiled `output.weight`
 * LM-Head (`REQ-IDWR-63..64`). */

#ifndef KONT_IDWR_ZC_EMBD_HEAD_INTERNAL_H
#define KONT_IDWR_ZC_EMBD_HEAD_INTERNAL_H

#include "idwr_spine_lda_planner.h"
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static inline double idwr_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1e6 + (double)ts.tv_nsec * 1e-3;
}

static inline double idwr_now_ms(void) {
    return idwr_now_us() * 1e-3;
}

#define ZCH_GGML_F16    1u
#define ZCH_GGML_Q4_0   2u
#define ZCH_GGML_Q5_K   13u
#define ZCH_GGML_Q6_K   14u

typedef struct {
    uint64_t data_off;
    uint32_t hidden_dim;
    uint32_t vocab_size;
    uint32_t dtype;
    size_t   row_bytes;
    uint64_t total_bytes;
    uint32_t present;
} zch_tensor_t;

struct kont_idwr_zc_embd_head {
    int          fd;
    size_t       file_bytes;
    size_t       page_size;
    uint64_t     data_base;
    zch_tensor_t embd;
    zch_tensor_t head; /* Tied to `embd` if `output.weight` absent */
    uint32_t     head_is_tied;
};

static inline float zch_fp16_to_f32_inline(uint16_t h) {
    uint32_t sign = (uint32_t)(h >> 15) << 31;
    uint32_t exp  = (uint32_t)((h >> 10) & 0x1Fu);
    uint32_t mant = (uint32_t)(h & 0x3FFu);
    uint32_t bits = 0u;
    if (exp == 0u) {
        if (mant == 0u) { bits = sign; }
        else {
            exp = 127u - 14u;
            while ((mant & 0x400u) == 0u) { mant <<= 1; --exp; }
            mant &= 0x3FFu;
            bits = sign | (exp << 23) | (mant << 13);
        }
    } else if (exp == 31u) {
        bits = sign | 0x7F800000u | (mant << 13);
    } else {
        bits = sign | ((exp + (127u - 15u)) << 23) | (mant << 13);
    }
    float f = 0.0f;
    memcpy(&f, &bits, sizeof(f));
    return f;
}

/* Shared legacy C fallback GGUF v2/v3 header scanner (REQ-IDWR-103 deduplication).
 * All Scheme runtime paths bypass this 100% via AOT Scheme `scheme-gguf-index.ss`
 * -> pure-numeric `*_open_table` / `*_at_offset` C actuators. */
typedef void (*idwr_gguf_tensor_cb_t)(const char *name, uint32_t ndims,
                                      const uint64_t dims[4], uint32_t dtype,
                                      uint64_t rel_off, void *ctx);

static inline int idwr_gguf_pread(int fd, void *buf, size_t n, uint64_t *pos) {
    if (pread(fd, buf, n, (off_t)(*pos)) != (ssize_t)n) return 0;
    *pos += (uint64_t)n;
    return 1;
}

static inline int idwr_gguf_read_str(int fd, uint64_t *pos, char *out, size_t cap) {
    uint64_t len = 0ULL;
    if (!idwr_gguf_pread(fd, &len, 8u, pos)) return 0;
    if (out && cap > 0u) {
        size_t tk = (len < (uint64_t)(cap - 1u)) ? (size_t)len : (cap - 1u);
        if (tk > 0u && pread(fd, out, tk, (off_t)(*pos)) != (ssize_t)tk) return 0;
        out[tk] = '\0';
    }
    *pos += len;
    return 1;
}

static inline int idwr_gguf_skip_val(int fd, uint32_t vt, uint64_t *pos) {
    static const uint8_t sz[13] = {1,1,2,2,4,4,4,1,0,0,8,8,8};
    if (vt < 13u && sz[vt] > 0u) { *pos += (uint64_t)sz[vt]; return 1; }
    if (vt == 8u) return idwr_gguf_read_str(fd, pos, NULL, 0u);
    if (vt == 9u) {
        uint32_t et = 0u; uint64_t cnt = 0ULL;
        if (!idwr_gguf_pread(fd, &et, 4u, pos) || !idwr_gguf_pread(fd, &cnt, 8u, pos)) return 0;
        if (et < 13u && sz[et] > 0u) { *pos += cnt * (uint64_t)sz[et]; return 1; }
        for (uint64_t i = 0ULL; i < cnt; ++i) if (!idwr_gguf_skip_val(fd, et, pos)) return 0;
        return 1;
    }
    return 0;
}

static inline int idwr_gguf_legacy_scan_fd(int fd, idwr_gguf_tensor_cb_t cb,
                                           void *ctx, uint64_t *out_data_base) {
    uint64_t pos = 0ULL, nt = 0ULL, nkv = 0ULL, align = 32ULL;
    char magic[4]; uint32_t ver = 0u;
    if (!idwr_gguf_pread(fd, magic, 4u, &pos) || memcmp(magic, "GGUF", 4u) != 0 ||
        !idwr_gguf_pread(fd, &ver, 4u, &pos) || ver < 2u || ver > 3u ||
        !idwr_gguf_pread(fd, &nt, 8u, &pos) || !idwr_gguf_pread(fd, &nkv, 8u, &pos)) return 0;
    for (uint64_t i = 0ULL; i < nkv; ++i) {
        char kbuf[64]; uint32_t vt = 0u;
        if (!idwr_gguf_read_str(fd, &pos, kbuf, sizeof(kbuf)) ||
            !idwr_gguf_pread(fd, &vt, 4u, &pos)) return 0;
        if (strcmp(kbuf, "general.alignment") == 0 && vt == 4u) {
            uint32_t a32 = 32u;
            if (!idwr_gguf_pread(fd, &a32, 4u, &pos)) return 0;
            if (a32 > 0u) align = (uint64_t)a32;
        } else if (!idwr_gguf_skip_val(fd, vt, &pos)) return 0;
    }
    for (uint64_t i = 0ULL; i < nt; ++i) {
        char tname[128]; uint32_t nd = 0u, dt = 0u;
        uint64_t dims[4] = {1,1,1,1}, rel_off = 0ULL;
        if (!idwr_gguf_read_str(fd, &pos, tname, sizeof(tname)) ||
            !idwr_gguf_pread(fd, &nd, 4u, &pos) || nd == 0u || nd > 4u) return 0;
        for (uint32_t d = 0u; d < nd; ++d) {
            if (!idwr_gguf_pread(fd, &dims[d], 8u, &pos)) return 0;
        }
        if (!idwr_gguf_pread(fd, &dt, 4u, &pos) || !idwr_gguf_pread(fd, &rel_off, 8u, &pos)) return 0;
        if (cb) cb(tname, nd, dims, dt, rel_off, ctx);
    }
    if (out_data_base) *out_data_base = ((pos + align - 1ULL) / align) * align;
    return 1;
}

#endif /* KONT_IDWR_ZC_EMBD_HEAD_INTERNAL_H */
