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

#endif /* KONT_IDWR_ZC_EMBD_HEAD_INTERNAL_H */
